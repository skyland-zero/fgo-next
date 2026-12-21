//! 后端引擎：状态快照 + 设备连接（D1 ADB + D2 MuMu 高速通道）+ 预览帧缓存。
//!
//! /api/devices：MuMu 实例条目在前（mumu:<index>，高速通道）、ADB 设备在后；
//! connect：空 serial 自动选优先级最高的可用设备（运行中 MuMu > 就绪 ADB），
//! warmup 截图一帧定尺寸并编码 JPEG 缓存；GET /api/screenshot 在无任务运行时
//! 现抓一帧刷新缓存后返回（保证预览实时，任务循环落地后改为发缓存帧）。

const std = @import("std");
const api = @import("../protocol/api.zig");
const device = @import("../device/device.zig");
const device_adb = @import("../device/device_adb.zig");
const device_mumu = @import("../device/device_mumu.zig");
const jpeg_mod = @import("../vision/jpeg.zig");
const templates_mod = @import("../vision/templates.zig");
const ocr_mod = @import("../vision/ocr.zig");
const ort_mod = @import("../vision/ort.zig");
const vision_mod = @import("../vision/vision.zig");
const opencv_shim = @import("../vision/opencv_shim.zig");
const context_mod = @import("context.zig");
const perf_monitor_mod = @import("perf_monitor.zig");
const perf_store_mod = @import("perf_store.zig");
const scheduler_mod = @import("scheduler.zig");
const ui_settings_mod = @import("ui_settings.zig");
const app_paths = @import("../app_paths.zig");
const task_registry = @import("task_registry.zig");
const notify_mod = @import("../notify/notify.zig");
const flow_runner = @import("../flow/runner.zig");
const flow_registry_mod = @import("../flow/registry.zig");
const flow_vm_mod = @import("../flow/vm.zig");
const native_registry_mod = @import("../flow/native_registry.zig");
const ext_registry = @import("../extension/registry.zig");

/// SSE 环形缓冲中的一条事件（data 由 engine 持有）。
pub const StoredEvent = struct {
    id: u64,
    event: []const u8,
    data: []const u8,
};

/// eventAfter 的返回副本（data 归调用方按传入 allocator 释放）。
pub const EventCopy = struct {
    id: u64,
    event: []const u8,
    data: []const u8,
};

fn logHookLastId(ptr: *anyopaque) u64 {
    const eng: *Engine = @ptrCast(@alignCast(ptr));
    return eng.lastEventId();
}

fn logHookFetchAfter(
    ptr: *anyopaque,
    alloc: std.mem.Allocator,
    cursor: u64,
    max: usize,
    next_cursor: *u64,
) anyerror![]notify_mod.LogEntry {
    const eng: *Engine = @ptrCast(@alignCast(ptr));
    return eng.uiLogsAfter(alloc, cursor, max, next_cursor);
}

/// 普通业务线程栈 1 MB 足够（Zig 默认 16 MB，Windows 上整段提交每线程占 16 MB）。
const worker_spawn: std.Thread.SpawnConfig = .{ .stack_size = 1024 * 1024 };

const FlowReloadCtl = struct {
    engine: *Engine,
    flow_id: []const u8,
    snapshot_generation: u64,
};

fn flowReloadCheck(ptr: ?*anyopaque, state_json: []const u8) bool {
    _ = state_json;
    const raw = ptr orelse return false;
    const ctl: *const FlowReloadCtl = @ptrCast(@alignCast(raw));
    ctl.engine.flow_registry_mutex.lockUncancelable(ctl.engine.io);
    defer ctl.engine.flow_registry_mutex.unlock(ctl.engine.io);
    const reg = ctl.engine.flow_registry orelse return false;
    return reg.generation() > ctl.snapshot_generation and reg.contains(ctl.flow_id);
}

const max_events: usize = 512;
/// UI 日志环容量（供 set_log 拉取最新 200 条，留余量避免边界）。
const max_ui_logs: usize = 256;
/// 日志文件单文件上限与保留的历史份数（按大小轮转）。
const log_rotate_bytes: u64 = 10 * 1024 * 1024;
const log_rotate_keep: usize = 3;

/// UI 通道日志条目（只存进度/成功/失败等用户日志，技术日志直接落盘）。
const UiLogEntry = struct {
    id: u64,
    /// 产生该日志的任务执行批次（0=任务外日志）。
    run_id: u64 = 0,
    time: [32]u8 = undefined,
    time_len: u8 = 0,
    level: [8]u8 = undefined,
    level_len: u8 = 0,
    message: []u8,
};

/// 任务执行批次元信息（供通知渠道按任务分组实时日志卡片标题）。
const TaskRunInfo = struct {
    id: u64,
    name: []u8,
};

pub const Engine = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    adb_path: []const u8 = "adb",
    mutex: std.Io.Mutex = .init,
    capture_mutex: std.Io.Mutex = .init,
    /// captureLocked 专用复用缓冲（仅在持有 capture_mutex 时访问）。
    capture_buf: vision_mod.RgbaImage = .{ .width = 0, .height = 0, .pix = &.{} },
    capture_fit_buf: vision_mod.RgbaImage = .{ .width = 0, .height = 0, .pix = &.{} },
    capture_jpeg_enc: ?jpeg_mod.Encoder = null,
    mumu_extras_cache_path: []u8 = &.{},
    mumu_extras_cache_ok: bool = false,
    connected: bool = false,
    running: bool = false,
    device_obj: ?device.Device = null,
    adb_device: ?*device_adb.AdbDevice = null,
    mumu_device: ?*device_mumu.MuMuDevice = null,
    /// 已连接设备序列号（归 engine 持有，替换/断开时释放）。
    device: []const u8 = "",
    task_id: []const u8 = "",
    task_name: []const u8 = "",
    last_finished_task_id: [64]u8 = @splat(0),
    last_finished_task_id_len: u8 = 0,
    stage: []const u8 = "未连接",
    turn: i64 = 0,
    progress: []const u8 = "",
    /// 通用后台 worker 门控（由游戏扩展的后台线程使用，框架不关心其业务含义）。
    bg_running: std.atomic.Value(bool) = .init(false),
    /// 设备切换/任务启动期间阻止启动新的后台 worker。
    bg_blocked: std.atomic.Value(bool) = .init(false),
    /// 引擎收尾中：不再启动新的后台 worker。
    shutting_down: std.atomic.Value(bool) = .init(false),
    /// 最新一帧的序号，截图端点标注在 X-Frame-Seq 响应头。
    frame_seq: u64 = 0,
    latest_jpeg: []u8 = &.{},
    /// 最近一次写入 latest_jpeg 的时间（ms）；无消费者时任务帧不编码，截图端点据此判断缓存是否过期。
    latest_frame_ms: i64 = 0,
    jpeg_quality: i32 = 70,
    /// 上一次入队预览帧的时间（ms，单调时钟）；用于预览间隔节流。
    last_task_frame_ms: std.atomic.Value(i64) = .init(0),
    /// 实时画面观看者数（WS 显式订阅 set_preview，SSE 显式 ?frames=1）。
    /// 为 0 时不抓预览、不编码、不复制、不发 frame 事件。
    frame_consumers: std.atomic.Value(u32) = .init(0),
    /// 实时画面预览间隔（ms），默认 5000（约 0.2fps）；手动抓帧不受限制。
    preview_interval_ms: std.atomic.Value(u64) = .init(5000),
    /// 预览编码线程：pending/spare 双缓冲 + 复用 Encoder，latest-wins 不排队。
    preview_mutex: std.Io.Mutex = .init,
    preview_cond: std.Io.Condition = .init,
    preview_wait_mutex: std.Io.Mutex = .init,
    preview_wait_cond: std.Io.Condition = .init,
    preview_thread: ?std.Thread = null,
    preview_shutdown: bool = false,
    preview_pending: ?vision_mod.RgbaImage = null,
    preview_spare: ?vision_mod.RgbaImage = null,
    preview_has_last: bool = false,
    /// 空闲实时画面抓帧线程（有观看者且无任务运行时按预览间隔抓帧；消费 bg_running 门控）。
    preview_idle_mutex: std.Io.Mutex = .init,
    preview_idle_thread: ?std.Thread = null,
    last_error: []const u8 = "",

    /// 任务线程（当前仅 preview）。
    task_thread: ?std.Thread = null,
    stop_requested: std.atomic.Value(bool) = .init(false),
    /// 当前任务的取消令牌（startTask 复位、stopTask 置位；任务 Context 共享此令牌）。
    task_token: context_mod.CancelToken = .{},

    /// 当前任务原始 JSON 选项（引擎持有，任务运行期稳定；下次 start/deinit 释放）。
    task_opts_json: []u8 = &.{},
    /// 通用任务注册表（游戏包启动时注册；引擎不直接依赖任何游戏任务实现）。
    task_entries: std.ArrayList(task_registry.TaskEntry) = .empty,
    /// 攻略/策略库校验重载回调（游戏包注册）。
    strategy_loader: ?task_registry.StrategyLoaderFn = null,
    templates_reload_hook: ?*const fn (std.Io) void = null,
    /// flow 任务 id（含 flow: 前缀，引擎持有；任务运行期稳定，下次 start/deinit 释放）。
    task_flow_id: []u8 = &.{},
    /// flow 任务目录（由入口/游戏包通过 setFlowDir 设置）。
    flow_dir: []const u8 = "",
    flow_registry: ?*flow_registry_mod.Registry = null,
    flow_registry_mutex: std.Io.Mutex = .init,
    /// 游戏 native 任务/操作注册表（TSX ctx.runNative 白名单后派发）。
    native_tasks: native_registry_mod.NativeRegistry,
    /// 任务运行中收到模板 reload 请求时先挂起，任务结束后在任务边界清缓存生效。
    templates_reload_pending: bool = false,

    /// SSE 事件环形缓冲（最近 512 条，data 为整行 JSON 负荷）。
    events: std.ArrayList(StoredEvent) = .empty,
    events_head: usize = 0,
    /// 最近 UI 通道日志（最新 256 供隐藏后重新显示时拉取）。
    ui_logs: std.ArrayList(UiLogEntry) = .empty,
    ui_logs_head: usize = 0,
    /// 当前任务执行批次（每次 startTask 递增，任务结束不回退，使收尾日志仍归属该批次）。
    task_run_id: u64 = 0,
    /// 最近任务批次 id → 任务名（环形保留，供日志卡片标题）。
    task_runs: std.ArrayList(TaskRunInfo) = .empty,
    next_event_id: u64 = 1,
    /// 事件到达唤醒（SSE/WebSocket 等待新事件，避免固定轮询延迟）。
    event_cond: std.Io.Condition = .init,
    /// 日志文件 sink：全部日志（UI + 技术/perf/debug）按大小轮转写入。
    log_mutex: std.Io.Mutex = .init,
    log_file: ?std.Io.File = null,
    log_path: []u8 = &.{},
    log_size: u64 = 0,
    log_max_bytes: u64 = log_rotate_bytes,

    templates: templates_mod.TemplateStore,

    /// OCR：initOcr 只记录模型目录，首次真正 OCR 时才懒加载 OrtOcr（空闲进程不占 ORT 内存）。
    ocr_null: ocr_mod.NullOcr = .{},
    ocr_ort: ?*ort_mod.OrtOcr = null,
    ocr_dir: []u8 = &.{},
    ocr_disabled: bool = false,
    ocr_mutex: std.Io.Mutex = .init,
    perf_counters: context_mod.PerfCounters = .{},
    /// 性能监控（任务执行期间 1 秒采样；finishTask 停止并保留最后结果）。
    perf_monitor: perf_monitor_mod.Monitor,
    /// 监控历史落盘（采样线程独占 I/O；任务线程不碰磁盘）。
    perf_store: perf_store_mod.Store,

    /// 引擎级定时排程器（scheduler.json 持久化；工作线程按到期时间启动任务）。
    scheduler: scheduler_mod.Scheduler,
    /// 便携式 UI 设置（<安装目录>\ui_settings.json）。
    ui_settings: ui_settings_mod.Store,
    scheduler_thread: ?std.Thread = null,
    scheduler_mutex: std.Io.Mutex = .init,
    scheduler_cond: std.Io.Condition = .init,
    scheduler_shutdown: std.atomic.Value(bool) = .init(false),

    /// 通知中枢（由 host 注入；通知与命令层共享 Engine，但通知线程不跑任务）。
    notify_hub: ?*notify_mod.Hub = null,

    /// 游戏扩展注册表 / 通用回调（框架只做分派与序列化）。
    capabilities: ext_registry.CapabilityRegistry,
    event_kinds: ext_registry.EventRegistry,
    status_provider: ?ext_registry.StatusProvider = null,
    lifecycle: ?ext_registry.Lifecycle = null,
    context_init: ?ext_registry.ContextInit = null,
    log_observer: ?ext_registry.LogObserver = null,
    game_data: ?*anyopaque = null,
    game_id: []u8 = &.{},
    game_display_name: []u8 = &.{},
    preload_templates: [][]u8 = &.{},

    pub fn init(allocator: std.mem.Allocator, io: std.Io, adb_path: []const u8, templates_dir: []const u8) Engine {
        const templates = templates_mod.TemplateStore.init(allocator, io, templates_dir);
        const scheduler_path = app_paths.dataPathAlloc(io, allocator, "scheduler.json") catch null;
        const scheduler = scheduler_mod.Scheduler.init(allocator, io, scheduler_path);
        if (scheduler_path) |p| allocator.free(p);
        const ui_settings_path = app_paths.dataPathAlloc(io, allocator, "ui_settings.json") catch null;
        const ui_settings = ui_settings_mod.Store.init(allocator, io, ui_settings_path orelse "ui_settings.json");
        if (ui_settings_path) |p| allocator.free(p);
        const perf_dir_path = app_paths.dataPathAlloc(io, allocator, "logs/perf") catch null;
        const perf_store = perf_store_mod.Store.init(allocator, io, perf_dir_path orelse perf_store_mod.default_dir);
        if (perf_dir_path) |p| allocator.free(p);
        var eng: Engine = .{
            .allocator = allocator,
            .io = io,
            .adb_path = adb_path,
            .templates = templates,
            .perf_monitor = perf_monitor_mod.Monitor.init(allocator, io),
            .perf_store = perf_store,
            .scheduler = scheduler,
            .ui_settings = ui_settings,
            .native_tasks = native_registry_mod.NativeRegistry.init(allocator),
            .capabilities = ext_registry.CapabilityRegistry.init(allocator),
            .event_kinds = ext_registry.EventRegistry.init(allocator),
        };
        _ = eng.event_kinds.register(.{ .kind = "start", .label = "开始", .default_enabled = true });
        _ = eng.event_kinds.register(.{ .kind = "stop", .label = "结束", .default_enabled = true });
        _ = eng.event_kinds.register(.{ .kind = "error", .label = "异常", .default_enabled = true });
        _ = eng.event_kinds.register(.{ .kind = "progress", .label = "进度", .default_enabled = true });
        // preview 是通用引擎内置任务（不依赖任何游戏包）。
        eng.registerTask(.{ .def = preview_task_def, .phase = "done", .run = null });
        return eng;
    }

    pub fn setTemplatesRegion(self: *Engine, region: []const u8) void {
        self.templates.region = region;
    }

    pub fn setGameIdentity(self: *Engine, id: []const u8, display_name: []const u8) void {
        if (self.game_id.len > 0) self.allocator.free(self.game_id);
        if (self.game_display_name.len > 0) self.allocator.free(self.game_display_name);
        self.game_id = self.allocator.dupe(u8, id) catch &.{};
        self.game_display_name = self.allocator.dupe(u8, display_name) catch &.{};
    }

    pub fn setPreloadTemplates(self: *Engine, names: []const []const u8) void {
        for (self.preload_templates) |s| self.allocator.free(s);
        if (self.preload_templates.len > 0) self.allocator.free(self.preload_templates);
        var list: std.ArrayList([]u8) = .empty;
        for (names) |name| {
            const dup = self.allocator.dupe(u8, name) catch continue;
            list.append(self.allocator, dup) catch {
                self.allocator.free(dup);
                continue;
            };
        }
        self.preload_templates = list.toOwnedSlice(self.allocator) catch &.{};
    }

    const preview_task_def: api.TaskDef = .{
        .id = "preview",
        .name = "实时预览",
        .description = "只连接设备并持续采样画面，用于确认坐标与模板是否对齐。",
        .options = &.{
            .{ .key = "interval", .label = "采样间隔(ms)", .type = "number", .default = "300" },
        },
        .group = "基础流程",
    };

    /// 设置模板回退目录（空串=清除）。
    pub fn setTemplatesFallback(self: *Engine, dir: []const u8) void {
        self.templates.setFallback(dir);
    }

    /// 注册游戏 native 任务/操作（由游戏模块在启动时调用）。
    pub fn registerNativeTask(self: *Engine, def: native_registry_mod.TaskDef) void {
        self.native_tasks.register(def);
    }

    /// 注册游戏任务元数据与运行回调（由游戏模块在启动时调用）。
    pub fn registerTask(self: *Engine, entry: task_registry.TaskEntry) void {
        for (self.task_entries.items) |*existing| {
            if (std.mem.eql(u8, existing.def.id, entry.def.id)) {
                existing.* = entry;
                return;
            }
        }
        self.task_entries.append(self.allocator, entry) catch {};
    }

    /// 注册攻略/策略库校验重载回调。
    pub fn setStrategyLoader(self: *Engine, f: task_registry.StrategyLoaderFn) void {
        self.strategy_loader = f;
    }

    pub fn setTemplatesReloadHook(self: *Engine, f: *const fn (std.Io) void) void {
        self.templates_reload_hook = f;
    }

    fn nativeRunAdapter(ptr: *anyopaque, ctx: *context_mod.Context, task_id: []const u8, args_json: []const u8) bool {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        const def = eng.native_tasks.find(task_id) orelse {
            ctx.logf("warn", "native 任务不可用: {s}", .{task_id});
            return false;
        };
        const run = def.run orelse {
            ctx.logf("warn", "native 任务没有执行体: {s}", .{task_id});
            return false;
        };
        return run(ctx, args_json);
    }

    fn nativeQueryAdapter(ptr: *anyopaque, ctx: *context_mod.Context, task_id: []const u8, args_json: []const u8, out: *std.ArrayList(u8)) bool {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        const def = eng.native_tasks.find(task_id) orelse {
            ctx.logf("warn", "native 查询不可用: {s}", .{task_id});
            return false;
        };
        const query = def.query orelse {
            ctx.logf("warn", "native 任务不支持查询: {s}", .{task_id});
            return false;
        };
        return query(ctx, args_json, out);
    }

    /// 设置 TS 流程源码/产物目录。仅应在启动任务前调用。
    pub fn setFlowDir(self: *Engine, dir: []const u8) void {
        self.flow_registry_mutex.lockUncancelable(self.io);
        if (self.flow_registry) |reg| {
            reg.deinit();
            self.allocator.destroy(reg);
            self.flow_registry = null;
        }
        self.flow_dir = dir;
        self.flow_registry_mutex.unlock(self.io);
    }

    /// 扫描/校验流程目录并原子替换注册表；失败保留旧版本并写入 lastError。
    pub fn reloadFlows(self: *Engine) !struct { count: usize, generation: u64 } {
        self.flow_registry_mutex.lockUncancelable(self.io);
        defer self.flow_registry_mutex.unlock(self.io);
        if (self.flow_registry == null) {
            const reg = self.allocator.create(flow_registry_mod.Registry) catch {
                self.setLastErrorCopy("流程注册表分配失败");
                return error.FlowReloadFailed;
            };
            reg.* = flow_registry_mod.Registry.init(self.allocator, self.io, self.flow_dir) catch {
                self.allocator.destroy(reg);
                self.setLastErrorCopy("流程注册表初始化失败");
                return error.FlowReloadFailed;
            };
            self.flow_registry = reg;
        }
        const reg = self.flow_registry.?;
        const n = reg.reload() catch |err| {
            if (reg.lastError().len > 0) {
                self.setLastErrorOwned(self.allocator.dupe(u8, reg.lastError()) catch &.{});
            } else {
                self.setLastErrorCopy("流程重载失败");
            }
            return err;
        };
        return .{ .count = n, .generation = reg.generation() };
    }

    /// 调用方须已持有 flow_registry_mutex。
    fn ensureFlowRegistryLocked(self: *Engine) !*flow_registry_mod.Registry {
        if (self.flow_registry == null) {
            const reg = self.allocator.create(flow_registry_mod.Registry) catch {
                self.setLastErrorCopy("流程注册表分配失败");
                return error.FlowReloadFailed;
            };
            reg.* = flow_registry_mod.Registry.init(self.allocator, self.io, self.flow_dir) catch {
                self.allocator.destroy(reg);
                self.setLastErrorCopy("流程注册表初始化失败");
                return error.FlowReloadFailed;
            };
            // reload 成功后才挂入 self.flow_registry，防止首次失败永久缓存空注册表。
            _ = reg.reload() catch {
                if (reg.lastError().len > 0) {
                    self.setLastErrorOwned(self.allocator.dupe(u8, reg.lastError()) catch &.{});
                } else {
                    self.setLastErrorCopy("流程注册表加载失败");
                }
                reg.deinit();
                self.allocator.destroy(reg);
                return error.FlowReloadFailed;
            };
            self.flow_registry = reg;
        }
        return self.flow_registry.?;
    }

    fn flowContains(self: *Engine, flow_id: []const u8) !bool {
        self.flow_registry_mutex.lockUncancelable(self.io);
        defer self.flow_registry_mutex.unlock(self.io);
        const reg = try self.ensureFlowRegistryLocked();
        return reg.contains(flow_id);
    }

    fn flowSnapshot(self: *Engine, flow_id: []const u8, alloc: std.mem.Allocator) !flow_registry_mod.Snapshot {
        self.flow_registry_mutex.lockUncancelable(self.io);
        defer self.flow_registry_mutex.unlock(self.io);
        const reg = try self.ensureFlowRegistryLocked();
        return reg.snapshot(flow_id, alloc);
    }

    /// 列出已注册流程（JSON 数组，供 MCP list_flows / UI）。
    pub fn flowsJson(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        self.flow_registry_mutex.lockUncancelable(self.io);
        defer self.flow_registry_mutex.unlock(self.io);
        const reg = self.ensureFlowRegistryLocked() catch return error.FlowReloadFailed;
        return reg.listJson(alloc);
    }

    pub fn flowGeneration(self: *Engine) u64 {
        self.flow_registry_mutex.lockUncancelable(self.io);
        defer self.flow_registry_mutex.unlock(self.io);
        if (self.flow_registry) |reg| return reg.generation();
        return 0;
    }

    /// 释放引擎持有的设备与字符串（进程级单例可不调，测试须调）。
    pub fn deinit(self: *Engine) void {
        _ = self.shutting_down.store(true, .release);
        self.wakePreviewLoop();
        self.stopScheduler();
        self.stopTask();
        self.stopIdlePreviewThread();
        self.scheduler.deinit();
        self.ui_settings.deinit();
        self.perf_monitor.deinit();
        self.perf_store.deinit();
        self.shutdownPreview();
        // 先通知游戏扩展停止/回收后台 worker（如 HUD 探测线程），再等待通用门控空闲。
        if (self.lifecycle) |lc| {
            if (lc.on_shutdown) |f| f(lc.ptr);
        }
        self.lifecycle = null;
        self.status_provider = null;
        self.log_observer = null;
        self.context_init = null;
        self.game_data = null;
        // 在途后台 worker 可能持有设备指针；未等它退出就释放设备会 UAF。
        self.waitBackgroundIdle();
        if (self.adb_device) |d| d.deinit();
        if (self.mumu_device) |d| d.deinit();
        if (self.device.len > 0) self.allocator.free(self.device);
        if (self.latest_jpeg.len > 0) self.allocator.free(self.latest_jpeg);
        self.capture_buf.deinit(self.allocator);
        self.capture_fit_buf.deinit(self.allocator);
        if (self.capture_jpeg_enc) |*enc| {
            enc.deinit();
            self.capture_jpeg_enc = null;
        }
        if (self.mumu_extras_cache_path.len > 0) self.allocator.free(self.mumu_extras_cache_path);
        self.mumu_extras_cache_path = &.{};
        if (self.last_error.len > 0) self.allocator.free(self.last_error);
        for (self.events.items[self.events_head..]) |e| {
            if (e.data.len > 0) self.allocator.free(e.data);
        }
        self.events.deinit(self.allocator);
        for (self.ui_logs.items[self.ui_logs_head..]) |e| self.allocator.free(e.message);
        self.ui_logs.deinit(self.allocator);
        for (self.task_runs.items) |r| self.allocator.free(r.name);
        self.task_runs.deinit(self.allocator);
        if (self.log_file) |f| f.close(self.io);
        self.log_file = null;
        if (self.log_path.len > 0) self.allocator.free(self.log_path);
        self.log_path = &.{};
        self.templates.deinit();
        if (self.ocr_ort) |o| o.deinit();
        if (self.ocr_dir.len > 0) self.allocator.free(self.ocr_dir);
        if (self.task_opts_json.len > 0) self.allocator.free(self.task_opts_json);
        self.task_entries.deinit(self.allocator);
        if (self.task_flow_id.len > 0) self.allocator.free(self.task_flow_id);
        if (self.flow_registry) |reg| {
            reg.deinit();
            self.allocator.destroy(reg);
            self.flow_registry = null;
        }
        self.native_tasks.deinit();
        self.capabilities.deinit();
        self.event_kinds.deinit();
        if (self.game_id.len > 0) self.allocator.free(self.game_id);
        if (self.game_display_name.len > 0) self.allocator.free(self.game_display_name);
        for (self.preload_templates) |s| self.allocator.free(s);
        if (self.preload_templates.len > 0) self.allocator.free(self.preload_templates);
        self.* = undefined;
    }

    pub fn isConnected(self: *Engine) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.connected;
    }

    pub fn isShuttingDown(self: *Engine) bool {
        return self.shutting_down.load(.acquire);
    }

    fn schedulerNowMs(io: std.Io) i64 {
        return @intCast(@divTrunc(std.Io.Timestamp.now(io, .real).toNanoseconds(), std.time.ns_per_ms));
    }

    fn schedulerDeviceReady(self: *Engine) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.connected and self.device_obj != null;
    }

    fn schedulerTick(self: *Engine) void {
        if (self.isTaskRunning() or !self.schedulerDeviceReady()) return;
        const now_ms = schedulerNowMs(self.io);
        const due = self.scheduler.takeDueJob(self.allocator, now_ms) catch return;
        const job = due orelse return;
        defer job.free(self.allocator);
        if (self.isShuttingDown()) return;
        self.startTaskJson(job.task_id, 800, job.opts_json) catch |err| {
            const err_msg = self.lastErrorDup(self.allocator) catch self.allocator.dupe(u8, @errorName(err)) catch &.{};
            defer if (err_msg.len > 0) self.allocator.free(err_msg);
            const text: []const u8 = if (err_msg.len > 0) err_msg else @errorName(err);
            self.scheduler.markFailed(job.id, now_ms, text);
            if (std.fmt.allocPrint(self.allocator, "scheduler: 启动任务 {s} 失败: {s}", .{ job.task_id, text })) |m| {
                defer self.allocator.free(m);
                self.publishLog("warn", m);
            } else |_| {}
            return;
        };
        const run_id = self.currentTaskRunId();
        self.scheduler.markStarted(job.id, now_ms, run_id);
        if (std.fmt.allocPrint(self.allocator, "scheduler: 已启动定时任务 {s} (job={s} run_id={d})", .{ job.task_id, job.id, run_id })) |m| {
            defer self.allocator.free(m);
            self.publishLog("info", m);
        } else |_| {}
    }

    fn wakeScheduler(self: *Engine) void {
        self.scheduler_mutex.lockUncancelable(self.io);
        self.scheduler_cond.signal(self.io);
        self.scheduler_mutex.unlock(self.io);
    }

    fn wakePreviewLoop(self: *Engine) void {
        self.preview_wait_mutex.lockUncancelable(self.io);
        self.preview_wait_cond.broadcast(self.io);
        self.preview_wait_mutex.unlock(self.io);
    }

    /// 确保空闲实时画面抓帧线程已启动（线程常驻至引擎退出；无观看者时只休眠不抓帧）。
    fn ensureIdlePreviewThread(self: *Engine) void {
        if (self.shutting_down.load(.acquire)) return;
        if (self.frame_consumers.load(.acquire) == 0) return;
        self.preview_idle_mutex.lockUncancelable(self.io);
        if (self.preview_idle_thread != null) {
            self.preview_idle_mutex.unlock(self.io);
            return;
        }
        const th = std.Thread.spawn(worker_spawn, idlePreviewLoop, .{self}) catch {
            self.preview_idle_mutex.unlock(self.io);
            return;
        };
        self.preview_idle_thread = th;
        self.preview_idle_mutex.unlock(self.io);
    }

    fn stopIdlePreviewThread(self: *Engine) void {
        self.wakePreviewLoop();
        self.preview_idle_mutex.lockUncancelable(self.io);
        const th = self.preview_idle_thread;
        self.preview_idle_thread = null;
        self.preview_idle_mutex.unlock(self.io);
        if (th) |t| t.join();
    }

    fn waitIdlePreview(self: *Engine, timeout_ms: u64) void {
        if (timeout_ms == 0) return;
        const capped = @min(timeout_ms, 1000);
        self.preview_wait_mutex.lockUncancelable(self.io);
        const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(@intCast(capped)), .clock = .awake } };
        self.preview_wait_cond.waitTimeout(self.io, &self.preview_wait_mutex, timeout) catch {};
        self.preview_wait_mutex.unlock(self.io);
    }

    /// 空闲（无任务运行）时按预览间隔自主抓帧并发布 frame 事件，供监控视图订阅驱动取帧。
    /// 每次抓帧先抢占 bg_running，与连接切换/任务启动/后台探测串行；退订后只休眠不抓帧。
    fn idlePreviewLoop(self: *Engine) void {
        var had_activity = false;
        defer self.releaseCaptureBuffers(false);
        while (!self.shutting_down.load(.acquire)) {
            const active = self.frame_consumers.load(.acquire) > 0 and
                !self.bg_blocked.load(.acquire) and
                !self.isTaskRunning() and
                self.isConnected();
            if (!active) {
                if (had_activity) {
                    had_activity = false;
                    self.releaseCaptureBuffers(false);
                }
                self.waitIdlePreview(250);
                continue;
            }
            const due = self.previewDueInMs();
            if (due > 0) {
                self.waitIdlePreview(@intCast(due));
                continue;
            }
            if (!self.tryStartBackground()) {
                self.waitIdlePreview(100);
                continue;
            }
            if (self.frame_consumers.load(.acquire) == 0 or
                self.shutting_down.load(.acquire) or
                !self.isConnected())
            {
                self.endBackground();
                continue;
            }
            var seq: u64 = 0;
            const captured = self.captureLocked(&seq);
            self.endBackground();
            if (captured) |jpg| {
                self.allocator.free(jpg);
                self.last_task_frame_ms.store(self.previewNowMs(), .monotonic);
                had_activity = true;
                if (self.frame_consumers.load(.acquire) > 0 and !self.shutting_down.load(.acquire)) {
                    self.publishFrame(seq);
                }
            } else |_| {
                // 失败后短暂节流重试，避免设备暂时不可用时忙等；退订/停止会唤醒检查。
                const interval: i64 = @intCast(self.preview_interval_ms.load(.monotonic));
                const wait_ms: i64 = @min(interval, 1000);
                self.last_task_frame_ms.store(self.previewNowMs() - interval + wait_ms, .monotonic);
                self.waitIdlePreview(@intCast(wait_ms));
            }
        }
    }

    /// 释放预览抓帧复用缓冲；trim_device 仅在无任务/无后台并发时（退出或空闲）调用。
    fn releaseCaptureBuffers(self: *Engine, trim_device: bool) void {
        self.capture_mutex.lockUncancelable(self.io);
        self.capture_buf.deinit(self.allocator);
        self.capture_buf = .{ .width = 0, .height = 0, .pix = &.{} };
        self.capture_fit_buf.deinit(self.allocator);
        self.capture_fit_buf = .{ .width = 0, .height = 0, .pix = &.{} };
        if (trim_device) {
            const dev_opt = blk: {
                self.mutex.lockUncancelable(self.io);
                defer self.mutex.unlock(self.io);
                break :blk self.device_obj;
            };
            if (dev_opt) |d| d.trimBuffers();
        }
        self.capture_mutex.unlock(self.io);
        if (trim_device) opencv_shim.trimThreadScratch();
    }

    fn publishLatestFrame(self: *Engine) void {
        const seq = blk: {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            break :blk if (self.latest_jpeg.len > 0 and self.frame_seq > 0) self.frame_seq else 0;
        };
        if (seq > 0 and self.frame_consumers.load(.acquire) > 0) self.publishFrame(seq);
    }

    fn schedulerLoop(self: *Engine) void {
        while (!self.scheduler_shutdown.load(.acquire) and !self.isShuttingDown()) {
            self.schedulerTick();
            if (self.scheduler_shutdown.load(.acquire) or self.isShuttingDown()) break;
            const now_ms = schedulerNowMs(self.io);
            const wait_opt = self.scheduler.nextWaitMs(now_ms);
            self.scheduler_mutex.lockUncancelable(self.io);
            if (!self.scheduler_shutdown.load(.acquire) and !self.isShuttingDown()) {
                if (wait_opt) |wait_ms| {
                    // 任务运行中/设备未连时到期任务需周期重试，限上限 2000ms。
                    const capped: u64 = if (wait_ms == 0) 1000 else @min(wait_ms, 60_000);
                    const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(@intCast(capped)), .clock = .awake } };
                    self.scheduler_cond.waitTimeout(self.io, &self.scheduler_mutex, timeout) catch {};
                } else {
                    // 无启用排程任务：彻底休眠（0 Hz），等待 upsert/enable/runNow/stop 唤醒。
                    self.scheduler_cond.waitUncancelable(self.io, &self.scheduler_mutex);
                }
            }
            self.scheduler_mutex.unlock(self.io);
        }
    }

    /// 启动引擎级排程工作线程（由 host 入口在任务/游戏包注册完成后调用）。
    pub fn startScheduler(self: *Engine) void {
        if (self.scheduler_thread != null) return;
        self.scheduler_shutdown.store(false, .release);
        const th = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, schedulerLoop, .{self}) catch return;
        self.scheduler_thread = th;
    }

    pub fn stopScheduler(self: *Engine) void {
        self.scheduler_shutdown.store(true, .release);
        self.wakeScheduler();
        const th = self.scheduler_thread;
        self.scheduler_thread = null;
        if (th) |t| t.join();
    }

    pub fn schedulerJson(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        return self.scheduler.stateJson(alloc, self.isTaskRunning());
    }

    pub fn schedulerUpsert(self: *Engine, body: []const u8) !void {
        try self.scheduler.upsertJson(body, schedulerNowMs(self.io));
        self.wakeScheduler();
    }

    pub fn schedulerDelete(self: *Engine, id: []const u8) !bool {
        const ok = try self.scheduler.deleteById(id);
        if (ok) self.wakeScheduler();
        return ok;
    }

    pub fn schedulerSetEnabled(self: *Engine, id: []const u8, enabled: bool) !bool {
        const ok = try self.scheduler.setEnabled(id, enabled, schedulerNowMs(self.io));
        if (ok) self.wakeScheduler();
        return ok;
    }

    pub fn schedulerRunNow(self: *Engine, id: []const u8) !bool {
        if (!(try self.scheduler.requestRunNow(id))) return false;
        self.wakeScheduler();
        // automation-mcp 等未启动排程线程的进程：立刻尝试一次（设备未连接/已有任务时保持排队）。
        if (self.scheduler_thread == null) self.schedulerTick();
        return true;
    }

    /// 尝试启动一个游戏后台 worker（如 HUD 探测）。成功返回 true，调用方退出时必须 endBackground()。
    pub fn tryStartBackground(self: *Engine) bool {
        if (self.shutting_down.load(.acquire) or self.bg_blocked.load(.acquire)) return false;
        if (self.isTaskRunning()) return false;
        if (self.bg_running.swap(true, .acq_rel)) return false;
        if (self.shutting_down.load(.acquire) or self.bg_blocked.load(.acquire) or self.isTaskRunning()) {
            _ = self.bg_running.store(false, .release);
            return false;
        }
        return true;
    }

    pub fn endBackground(self: *Engine) void {
        _ = self.bg_running.store(false, .release);
    }

    /// 等待在途后台 worker 收尾（设备切换/任务启动/引擎释放前调用）。
    pub fn waitBackgroundIdle(self: *Engine) void {
        var waited_ms: usize = 0;
        while (self.bg_running.load(.acquire)) {
            if (waited_ms >= 30_000) break;
            self.io.sleep(.fromMilliseconds(50), .awake) catch break;
            waited_ms += 50;
        }
    }

    /// 配置 OCR 模型目录（main 启动时调用）：只记录路径，首次真正调用 OCR 时才加载
    /// onnxruntime.dll + rec 模型；缺失时首次 OCR 打印告警并降级 NullOcr 路径。
    pub fn initOcr(self: *Engine, ocr_dir: []const u8) void {
        self.ocr_mutex.lockUncancelable(self.io);
        defer self.ocr_mutex.unlock(self.io);
        if (self.ocr_dir.len > 0) self.allocator.free(self.ocr_dir);
        self.ocr_dir = self.allocator.dupe(u8, ocr_dir) catch &.{};
        self.ocr_disabled = self.ocr_dir.len == 0;
    }

    fn ensureOcr(self: *Engine) ?ocr_mod.Ocr {
        self.ocr_mutex.lockUncancelable(self.io);
        if (self.ocr_ort) |o| {
            const iface = o.asOcr();
            self.ocr_mutex.unlock(self.io);
            return iface;
        }
        if (self.ocr_disabled or self.ocr_dir.len == 0) {
            self.ocr_mutex.unlock(self.io);
            return null;
        }
        const impl = ort_mod.OrtOcr.init(self.allocator, self.io, self.ocr_dir) catch |err| {
            self.ocr_disabled = true;
            self.ocr_mutex.unlock(self.io);
            std.debug.print("[warn] OCR 未启用: {s}（任务走降级路径）\n", .{@errorName(err)});
            self.publishLog("warn", "OCR 未启用（onnxruntime.dll 或模型缺失），任务将走降级路径");
            return null;
        };
        self.ocr_ort = impl;
        self.ocr_mutex.unlock(self.io);
        var buf: [160]u8 = undefined;
        const m = std.fmt.bufPrint(&buf, "OCR 已加载 (onnxruntime {s})", .{impl.version}) catch "OCR 已加载";
        self.publishLog("info", m);
        std.debug.print("[info] {s}\n", .{m});
        return impl.asOcr();
    }

    fn trimOcrBuffers(self: *Engine) void {
        self.ocr_mutex.lockUncancelable(self.io);
        defer self.ocr_mutex.unlock(self.io);
        if (self.ocr_ort) |o| o.trimBuffers();
    }

    fn lazyOcrText(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision_mod.RgbaImage, r: vision_mod.Rect) ocr_mod.OcrError!ocr_mod.TextResult {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        const o = eng.ensureOcr() orelse return error.OcrUnavailable;
        return o.text(alloc, img, r);
    }

    fn lazyOcrInt(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision_mod.RgbaImage, r: vision_mod.Rect) ocr_mod.OcrError!i64 {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        const o = eng.ensureOcr() orelse return error.OcrUnavailable;
        return o.int(alloc, img, r);
    }

    fn lazyOcrArea(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision_mod.RgbaImage) ocr_mod.OcrError![][]const u8 {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        const o = eng.ensureOcr() orelse return error.OcrUnavailable;
        return o.area(alloc, img);
    }

    fn lazyOcrAreaFiltered(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision_mod.RgbaImage, filter: ocr_mod.AreaFilter) ocr_mod.OcrError![][]const u8 {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        const o = eng.ensureOcr() orelse return error.OcrUnavailable;
        return o.areaFiltered(alloc, img, filter);
    }

    fn lazyOcrAreaLines(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision_mod.RgbaImage, filter: ocr_mod.AreaFilter) ocr_mod.OcrError![]ocr_mod.TextLine {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        const o = eng.ensureOcr() orelse return error.OcrUnavailable;
        return o.areaLines(alloc, img, filter);
    }

    fn lazyOcrTextBatch(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision_mod.RgbaImage, rois: []const vision_mod.Rect) ocr_mod.OcrError![]ocr_mod.TextResult {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        const o = eng.ensureOcr() orelse return error.OcrUnavailable;
        return o.textBatch(alloc, img, rois);
    }

    const lazy_ocr_vtable: ocr_mod.VTable = .{
        .text = lazyOcrText,
        .int = lazyOcrInt,
        .area = lazyOcrArea,
        .text_batch = lazyOcrTextBatch,
        .area_filtered = lazyOcrAreaFiltered,
        .area_lines = lazyOcrAreaLines,
    };

    /// 当前 OCR 接口（Phase 3 起任务层经 Context 使用）：懒加载代理，首次实际 OCR 才初始化。
    pub fn ocr(self: *Engine) ocr_mod.Ocr {
        return .{ .ptr = self, .vtable = &lazy_ocr_vtable };
    }

    /// 为一次任务执行构造 Context（设备/模板/OCR/日志/帧回调/取消令牌全注入）。
    /// 调用方（任务线程）负责 deinit；未连设备时 device 为 null（动作返回 DeviceUnavailable）。
    pub fn createContext(self: *Engine) context_mod.Context {
        self.mutex.lockUncancelable(self.io);
        const dev: ?device.Device = self.device_obj;
        self.mutex.unlock(self.io);
        var ctx = context_mod.Context.init(.{
            .allocator = self.allocator,
            .io = self.io,
            .device = dev,
            .templates = &self.templates,
            .ocr = self.ocr(),
            .token = &self.task_token,
            .log_fn = logAdapter,
            .log_ptr = self,
            .tech_log_fn = techLogAdapter,
            .tech_log_ptr = self,
            .on_frame_fn = frameAdapter,
            .on_frame_ptr = self,
            .perf = &self.perf_counters,
            .native_run_fn = nativeRunAdapter,
            .native_run_ptr = self,
            .native_query_fn = nativeQueryAdapter,
            .native_query_ptr = self,
        });
        if (self.context_init) |ci| ci.init_fn(ci.ptr, &ctx);
        return ctx;
    }

    fn logAdapter(ptr: *anyopaque, level: []const u8, message: []const u8) void {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        // debug/性能日志属于技术通道，只写日志文件，不进 UI 事件环。
        if (std.mem.eql(u8, level, "debug") or
            std.mem.eql(u8, level, "trace") or
            std.mem.eql(u8, level, "perf"))
        {
            eng.publishTechLog(level, message);
        } else {
            eng.publishLog(level, message);
        }
    }

    fn techLogAdapter(ptr: *anyopaque, level: []const u8, message: []const u8) void {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        eng.publishTechLog(level, message);
    }

    fn frameAdapter(ptr: *anyopaque, img: *const vision_mod.RgbaImage) void {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        eng.tryQueuePreviewFrame(img);
    }

    fn previewNowMs(self: *Engine) i64 {
        return @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .awake).toNanoseconds(), 1_000_000));
    }

    /// 有观看者且到达预览间隔时，把当前帧复制进 pending 缓冲并唤醒编码线程；
    /// 无观看者/未到期时只有原子读，不做复制与编码。
    fn tryQueuePreviewFrame(self: *Engine, img: *const vision_mod.RgbaImage) void {
        if (self.frame_consumers.load(.acquire) == 0) return;
        if (img.width == 0 or img.height == 0 or img.pix.len == 0) return;
        const interval: i64 = @intCast(self.preview_interval_ms.load(.monotonic));
        const now_ms = self.previewNowMs();
        var prev = self.last_task_frame_ms.load(.monotonic);
        while (true) {
            if (prev != 0 and now_ms - prev < interval) return;
            if (self.last_task_frame_ms.cmpxchgWeak(prev, now_ms, .monotonic, .monotonic)) |actual| {
                prev = actual;
                continue;
            }
            break;
        }
        self.enqueuePreviewFrame(img);
    }

    fn previewBufferLocked(self: *Engine, need: usize) ?struct { dst: *vision_mod.RgbaImage, has_prev_bytes: bool } {
        var from_prev = false;
        if (self.preview_pending == null) {
            if (self.preview_spare) |sp| {
                self.preview_pending = sp;
                self.preview_spare = null;
                from_prev = self.preview_has_last;
            }
        } else {
            from_prev = self.preview_has_last;
        }
        var p: *vision_mod.RgbaImage = undefined;
        if (self.preview_pending) |*existing| {
            p = existing;
        } else {
            const fresh = self.allocator.alloc(u8, need) catch return null;
            self.preview_pending = .{ .width = 0, .height = 0, .pix = fresh };
            p = &self.preview_pending.?;
            from_prev = false;
        }
        if (p.pix.len != need) {
            const fresh = self.allocator.alloc(u8, need) catch return null;
            if (p.pix.len > 0) self.allocator.free(p.pix);
            p.pix = fresh;
            from_prev = false;
        }
        return .{ .dst = p, .has_prev_bytes = from_prev };
    }

    fn enqueuePreviewFrame(self: *Engine, img: *const vision_mod.RgbaImage) void {
        const need = img.pix.len;
        self.preview_mutex.lockUncancelable(self.io);
        if (self.preview_shutdown) {
            self.preview_mutex.unlock(self.io);
            return;
        }
        if (self.preview_thread == null) {
            self.preview_thread = std.Thread.spawn(worker_spawn, previewWorkerMain, .{self}) catch null;
        }
        if (self.preview_thread == null) {
            self.preview_mutex.unlock(self.io);
            // 极端情况下线程启动失败：回退同步编码，保持旧语义。
            const jpg = jpeg_mod.encodeJpeg(self.allocator, img, self.jpeg_quality) catch {
                self.publishTechLog("warn", "预览帧编码失败");
                return;
            };
            self.commitPreviewFrame(jpg);
            return;
        }
        const buf_info = self.previewBufferLocked(need) orelse {
            self.preview_mutex.unlock(self.io);
            return;
        };
        const dst = buf_info.dst;
        // 画面与上次已编码的帧完全一致且 latest_jpeg 非空：跳过 3.7MB 拷贝与 JPEG 重编。
        if (buf_info.has_prev_bytes and dst.width == img.width and dst.height == img.height and dst.pix.len == need and std.mem.eql(u8, dst.pix[0..need], img.pix[0..need])) {
            self.preview_mutex.unlock(self.io);
            self.mutex.lockUncancelable(self.io);
            const has_jpg = self.latest_jpeg.len > 0;
            if (has_jpg) self.latest_frame_ms = self.previewNowMs();
            self.mutex.unlock(self.io);
            if (has_jpg) {
                self.preview_mutex.lockUncancelable(self.io);
                if (self.preview_spare == null and self.preview_pending != null) {
                    self.preview_spare = self.preview_pending;
                    self.preview_pending = null;
                }
                self.preview_mutex.unlock(self.io);
                return;
            }
            // 若 latest_jpeg 已被清空，仍重新入队编码。
            self.preview_mutex.lockUncancelable(self.io);
            if (self.preview_shutdown or self.preview_pending == null) {
                self.preview_mutex.unlock(self.io);
                return;
            }
            self.preview_cond.broadcast(self.io);
            self.preview_mutex.unlock(self.io);
            return;
        }
        dst.width = img.width;
        dst.height = img.height;
        @memcpy(dst.pix[0..need], img.pix[0..need]);
        self.preview_has_last = true;
        self.preview_cond.broadcast(self.io);
        self.preview_mutex.unlock(self.io);
    }

    fn previewWorkerMain(self: *Engine) void {
        var enc = jpeg_mod.Encoder.init(self.allocator);
        defer enc.deinit();
        while (true) {
            self.preview_mutex.lockUncancelable(self.io);
            while (!self.preview_shutdown and self.preview_pending == null) {
                self.preview_cond.waitUncancelable(self.io, &self.preview_mutex);
            }
            if (self.preview_shutdown) {
                self.preview_mutex.unlock(self.io);
                return;
            }
            var job = self.preview_pending.?;
            self.preview_pending = null;
            self.preview_mutex.unlock(self.io);

            const jpg_opt: ?[]u8 = enc.encode(&job, self.jpeg_quality) catch null;
            if (jpg_opt == null) self.publishTechLog("warn", "预览帧编码失败");

            self.preview_mutex.lockUncancelable(self.io);
            const active = !self.preview_shutdown and self.frame_consumers.load(.acquire) > 0;
            if (active and self.preview_spare == null) {
                self.preview_spare = job;
            } else if (job.pix.len > 0) {
                self.allocator.free(job.pix);
                if (!active) self.preview_has_last = false;
            }
            self.preview_mutex.unlock(self.io);
            if (jpg_opt) |jpg| {
                if (active) {
                    self.commitPreviewFrame(jpg);
                } else {
                    self.allocator.free(jpg);
                }
            }
        }
    }

    fn releaseIdlePreview(self: *Engine) void {
        self.preview_mutex.lockUncancelable(self.io);
        if (self.frame_consumers.load(.acquire) > 0) {
            self.preview_mutex.unlock(self.io);
            return;
        }
        self.preview_shutdown = true;
        self.preview_has_last = false;
        self.preview_cond.broadcast(self.io);
        const th = self.preview_thread;
        self.preview_thread = null;
        self.preview_mutex.unlock(self.io);
        if (th) |t| t.join();
        self.preview_mutex.lockUncancelable(self.io);
        if (self.preview_pending) |*p| {
            if (p.pix.len > 0) self.allocator.free(p.pix);
            self.preview_pending = null;
        }
        if (self.preview_spare) |*p| {
            if (p.pix.len > 0) self.allocator.free(p.pix);
            self.preview_spare = null;
        }
        // 允许后续重新订阅时按需再拉起 preview 线程。
        if (!self.shutting_down.load(.acquire)) self.preview_shutdown = false;
        self.preview_mutex.unlock(self.io);
    }

    fn shutdownPreview(self: *Engine) void {
        self.preview_mutex.lockUncancelable(self.io);
        self.preview_shutdown = true;
        self.preview_has_last = false;
        self.preview_cond.broadcast(self.io);
        const th = self.preview_thread;
        self.preview_thread = null;
        self.preview_mutex.unlock(self.io);
        if (th) |t| t.join();
        if (self.preview_pending) |*p| {
            if (p.pix.len > 0) self.allocator.free(p.pix);
            self.preview_pending = null;
        }
        if (self.preview_spare) |*p| {
            if (p.pix.len > 0) self.allocator.free(p.pix);
            self.preview_spare = null;
        }
    }

    /// 预览编码完成：写 latest_jpeg / frame_seq，并在仍有观看者时广播 frame 事件。
    fn commitPreviewFrame(self: *Engine, jpg: []u8) void {
        var seq: u64 = 0;
        {
            self.mutex.lockUncancelable(self.io);
            if (self.latest_jpeg.len > 0) self.allocator.free(self.latest_jpeg);
            self.latest_jpeg = jpg;
            self.latest_frame_ms = self.previewNowMs();
            self.frame_seq += 1;
            seq = self.frame_seq;
            if (self.running) self.stage = "运行中";
            self.mutex.unlock(self.io);
        }
        if (self.frame_consumers.load(.acquire) > 0) self.publishFrame(seq);
    }

    /// 旧同步入口（兼容/回退）：编码 JPEG → 刷帧缓存 → 发 frame 事件。
    fn storeTaskFrame(self: *Engine, img: *const vision_mod.RgbaImage) void {
        const jpg = jpeg_mod.encodeJpeg(self.allocator, img, self.jpeg_quality) catch {
            self.publishTechLog("warn", "预览帧编码失败");
            return;
        };
        self.commitPreviewFrame(jpg);
    }

    /// 实时画面观看者订阅/退订；0→1 时重置到期时间并尽快出帧，1→0 时唤醒抓帧线程停止取帧。
    pub fn addFrameConsumer(self: *Engine) void {
        const prev = self.frame_consumers.fetchAdd(1, .monotonic);
        if (prev == 0) {
            self.last_task_frame_ms.store(0, .monotonic);
            self.wakePreviewLoop();
            self.ensureIdlePreviewThread();
        }
        self.publishLatestFrame();
    }

    pub fn removeFrameConsumer(self: *Engine) void {
        var cur = self.frame_consumers.load(.monotonic);
        while (cur > 0) {
            if (self.frame_consumers.cmpxchgWeak(cur, cur - 1, .monotonic, .monotonic)) |actual| {
                cur = actual;
            } else {
                if (cur == 1) {
                    self.releaseIdlePreview();
                    self.wakePreviewLoop();
                }
                return;
            }
        }
    }

    /// 设置实时画面预览间隔（ms，限制 500..60000，默认 5000）。
    pub fn setPreviewIntervalMs(self: *Engine, ms: u64) void {
        const clamped = @min(@max(ms, 500), 60_000);
        _ = self.preview_interval_ms.swap(clamped, .monotonic);
        self.last_task_frame_ms.store(0, .monotonic);
        self.wakePreviewLoop();
    }

    pub fn previewIntervalMs(self: *Engine) u64 {
        return self.preview_interval_ms.load(.monotonic);
    }

    fn previewDueInMs(self: *Engine) i64 {
        const interval: i64 = @intCast(self.preview_interval_ms.load(.monotonic));
        const prev = self.last_task_frame_ms.load(.monotonic);
        if (prev == 0) return 0;
        const elapsed = self.previewNowMs() - prev;
        if (elapsed >= interval) return 0;
        return interval - elapsed;
    }

    /// 读取并清零自上次调用以来的识别/截图性能计数（MCP perf 工具用）。
    pub fn takePerf(self: *Engine) context_mod.PerfSnapshot {
        return self.perf_counters.take();
    }

    /// 性能监控快照 JSON（`api.PerfSnapshot`，调用方 free）。非破坏性读取，不影响 takePerf。
    pub fn perfSnapshotJson(self: *Engine, alloc: std.mem.Allocator, since: u64, run_id: u64, limit: usize) ![]u8 {
        self.mutex.lockUncancelable(self.io);
        const running = self.running;
        self.mutex.unlock(self.io);
        return self.perf_monitor.snapshotJson(alloc, running, since, run_id, limit);
    }

    /// 读取便携式 UI 配置 JSON（文件缺失/损坏回退 {"version":1}；调用方 free）。
    pub fn uiSettingsJson(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        return self.ui_settings.readJson(alloc);
    }

    /// 保存便携式 UI 配置 JSON（校验对象 + 原子落盘）。
    pub fn setUiSettingsJson(self: *Engine, body: []const u8) !void {
        self.ui_settings.writeJson(body) catch |err| return err;
    }

    /// 设置监控历史落盘目录（host 用 -perf-dir 注入）。任务运行中调用不生效。
    pub fn setPerfDir(self: *Engine, dir: []const u8) void {
        self.mutex.lockUncancelable(self.io);
        const is_running = self.running;
        self.mutex.unlock(self.io);
        if (is_running) return;
        self.perf_monitor.end();
        self.perf_store.deinit();
        self.perf_store = perf_store_mod.Store.init(self.allocator, self.io, dir);
    }

    /// 性能监控关停开关（-no-perf-monitor / AUTOMATION_PERF_MONITOR=0）。
    /// 关闭后不建采样线程、不落盘；任务行为与未加监控时一致。
    pub fn setPerfMonitorEnabled(self: *Engine, enabled: bool) void {
        self.perf_monitor.setEnabled(enabled);
        self.perf_store.setEnabled(enabled);
    }

    /// 列出已落盘的历史任务运行（JSON，调用方 free）。
    pub fn perfRunsJson(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        return self.perf_store.listRunsJson(alloc);
    }

    /// 读取某次历史运行的样本（JSON，调用方 free）。
    pub fn perfHistoryJson(self: *Engine, alloc: std.mem.Allocator, run_id: u64, since: u64, limit: usize) ![]u8 {
        return self.perf_store.historyJson(alloc, run_id, since, limit);
    }

    /// 当前/最近任务执行批次 id（供 MCP run_id 与通知日志卡片复用）。
    pub fn currentTaskRunId(self: *Engine) u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.task_run_id;
    }

    /// 当前是否有任务线程在运行（供 MCP run 状态判定终态）。
    pub fn isTaskRunning(self: *Engine) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.running;
    }

    pub fn snapshot(self: *Engine) api.Status {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return .{
            .connected = self.connected,
            .device = self.device,
            .task_id = self.task_id,
            .task_name = self.task_name,
            .stage = self.stage,
            .turn = self.turn,
            .progress = self.progress,
        };
    }

    /// 持锁复制一份拥有独立内存的 Status 快照，避免调用方在锁外读到已释放切片。
    pub fn snapshotDup(self: *Engine, alloc: std.mem.Allocator) !api.Status {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        var out = api.Status{
            .connected = self.connected,
            .turn = self.turn,
        };
        errdefer freeStatus(alloc, &out);
        out.device = try alloc.dupe(u8, self.device);
        out.task_id = try alloc.dupe(u8, self.task_id);
        out.task_name = try alloc.dupe(u8, self.task_name);
        out.stage = try alloc.dupe(u8, self.stage);
        out.progress = try alloc.dupe(u8, self.progress);
        return out;
    }

    pub fn freeStatus(alloc: std.mem.Allocator, st: *api.Status) void {
        if (st.device.len > 0) alloc.free(st.device);
        if (st.task_id.len > 0) alloc.free(st.task_id);
        if (st.task_name.len > 0) alloc.free(st.task_name);
        if (st.stage.len > 0) alloc.free(st.stage);
        if (st.progress.len > 0) alloc.free(st.progress);
        st.device = "";
        st.task_id = "";
        st.task_name = "";
        st.stage = "";
        st.progress = "";
    }

    /// 生成 GET /api/status 的 JSON 响应体（调用方负责 free）。
    pub fn statusJson(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        var aw = std.Io.Writer.Allocating.init(alloc);
        errdefer aw.deinit();
        const w = &aw.writer;

        var buf: [32]u8 = undefined;
        const now = formatRfc3339(&buf, epochSeconds(self));
        var sp_opt: ?ext_registry.StatusProvider = null;
        {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            try w.writeAll("{\"connected\":");
            try w.writeAll(if (self.connected) "true" else "false");
            try w.writeAll(",\"device\":\"");
            try api.writeJsonStringContent(w, self.device);
            try w.writeAll("\",\"task_id\":\"");
            try api.writeJsonStringContent(w, self.task_id);
            try w.writeAll("\",\"task_name\":\"");
            try api.writeJsonStringContent(w, self.task_name);
            try w.writeAll("\",\"stage\":\"");
            try api.writeJsonStringContent(w, self.stage);
            try w.print("\",\"turn\":{d},\"progress\":\"", .{self.turn});
            try api.writeJsonStringContent(w, self.progress);
            try w.writeAll("\",\"updated_at\":\"");
            try w.writeAll(now);
            try w.writeAll("\",\"game\":{\"id\":\"");
            try api.writeJsonStringContent(w, self.game_id);
            try w.writeAll("\",\"state\":");
            sp_opt = self.status_provider;
        }
        // 在 Engine.mutex 外调用扩展回调，避免回调内取自身锁引发锁序反转或阻塞状态机。
        if (sp_opt) |sp| {
            sp.write(sp.ptr, alloc, w) catch {
                try w.writeAll("{}");
            };
        } else {
            try w.writeAll("{}");
        }
        try w.writeAll("}}");
        return aw.toOwnedSlice();
    }

    /// GET /api/game：游戏标识、能力与事件目录（供 UI / MCP 发现）。
    pub fn gameJson(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        var aw = std.Io.Writer.Allocating.init(alloc);
        errdefer aw.deinit();
        const w = &aw.writer;
        try w.writeAll("{\"id\":\"");
        try api.writeJsonStringContent(w, self.game_id);
        try w.writeAll("\",\"displayName\":\"");
        try api.writeJsonStringContent(w, self.game_display_name);
        try w.writeAll("\",\"capabilities\":");
        try self.capabilities.writeListJson(w);
        try w.writeAll(",\"events\":");
        try self.event_kinds.writeListJson(w);
        try w.writeAll("}");
        return aw.toOwnedSlice();
    }

    /// 调用命名能力；返回 false 表示未找到。错误向上返回由传输层映射。
    pub fn invokeCapability(self: *Engine, alloc: std.mem.Allocator, cap_id: []const u8, args_json: []const u8, out: *std.Io.Writer) !bool {
        const cap = self.capabilities.find(cap_id) orelse return false;
        const ctx_ptr: *anyopaque = if (self.game_data) |p| p else @ptrCast(self);
        try cap.handler(ctx_ptr, alloc, args_json, out);
        return true;
    }

    /// SSE 首帧的 status 事件 data。
    pub fn statusEventJson(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        const inner = try self.statusJson(alloc);
        defer alloc.free(inner);
        var buf: [32]u8 = undefined;
        const now = formatRfc3339(&buf, epochSeconds(self));
        return std.fmt.allocPrint(alloc, "{{\"kind\":\"status\",\"time\":\"{s}\",\"status\":{s}}}", .{ now, inner });
    }

    fn setLastErrorOwned(self: *Engine, msg: []u8) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.last_error.len > 0) self.allocator.free(self.last_error);
        self.last_error = msg;
    }

    fn setLastErrorCopy(self: *Engine, msg: []const u8) void {
        const owned = self.allocator.dupe(u8, msg) catch return;
        self.setLastErrorOwned(owned);
    }

    /// 最近一次引擎级错误信息副本（调用方 free；空表示无）。
    pub fn lastErrorDup(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return alloc.dupe(u8, self.last_error);
    }

    // ------------------------------------------------------------ 事件枢纽

    /// 须已持 mutex：追加一条事件（data 所有权转入），超限淘汰最旧；返回分配的事件 id。
    fn appendEventLocked(self: *Engine, event: []const u8, data: []const u8) u64 {
        const id = self.next_event_id;
        self.next_event_id += 1;
        self.events.append(self.allocator, .{ .id = id, .event = event, .data = data }) catch {
            self.allocator.free(data);
            return id;
        };
        while (self.events.items.len - self.events_head > max_events) {
            const old = self.events.items[self.events_head];
            self.events_head += 1;
            self.allocator.free(old.data);
        }
        if (self.events_head >= max_events) {
            const rem = self.events.items.len - self.events_head;
            std.mem.copyForwards(StoredEvent, self.events.items[0..rem], self.events.items[self.events_head..]);
            self.events.items.len = rem;
            self.events_head = 0;
        }
        self.event_cond.broadcast(self.io);
        return id;
    }

    /// 须已持 mutex：记录一条 UI 日志（供隐藏后重新显示时拉取最新 N 条）。
    fn appendUiLogLocked(self: *Engine, id: u64, run_id: u64, time: []const u8, level: []const u8, message: []const u8) void {
        const msg = self.allocator.dupe(u8, message) catch return;
        var entry = UiLogEntry{ .id = id, .run_id = run_id, .message = msg };
        const tl: usize = @min(time.len, entry.time.len);
        @memcpy(entry.time[0..tl], time[0..tl]);
        entry.time_len = @intCast(tl);
        const ll: usize = @min(level.len, entry.level.len);
        @memcpy(entry.level[0..ll], level[0..ll]);
        entry.level_len = @intCast(ll);
        self.ui_logs.append(self.allocator, entry) catch {
            self.allocator.free(msg);
            return;
        };
        while (self.ui_logs.items.len - self.ui_logs_head > max_ui_logs) {
            const old = self.ui_logs.items[self.ui_logs_head];
            self.ui_logs_head += 1;
            self.allocator.free(old.message);
        }
        if (self.ui_logs_head >= max_ui_logs) {
            const rem = self.ui_logs.items.len - self.ui_logs_head;
            std.mem.copyForwards(UiLogEntry, self.ui_logs.items[0..rem], self.ui_logs.items[self.ui_logs_head..]);
            self.ui_logs.items.len = rem;
            self.ui_logs_head = 0;
        }
    }

    fn nowRfc(self: *Engine, buf: []u8) []const u8 {
        return formatRfc3339(buf, epochSeconds(self));
    }

    /// 须已持 mutex：登记一个任务执行批次（保留最近 64 个批次名）。
    fn recordTaskRunLocked(self: *Engine, id: u64, name: []const u8) void {
        const owned = self.allocator.dupe(u8, name) catch return;
        self.task_runs.append(self.allocator, .{ .id = id, .name = owned }) catch {
            self.allocator.free(owned);
            return;
        };
        while (self.task_runs.items.len > 64) {
            const old = self.task_runs.orderedRemove(0);
            self.allocator.free(old.name);
        }
    }

    fn taskRunNameLocked(self: *Engine, run_id: u64) []const u8 {
        for (self.task_runs.items) |r| {
            if (r.id == run_id) return r.name;
        }
        return "";
    }

    // ------------------------------------------------------------ 日志文件 sink

    /// 设置日志文件路径（空串=关闭文件日志）；启动时调用一次。
    pub fn setLogFile(self: *Engine, path: []const u8) void {
        self.log_mutex.lockUncancelable(self.io);
        defer self.log_mutex.unlock(self.io);
        if (self.log_file) |f| f.close(self.io);
        self.log_file = null;
        self.log_size = 0;
        if (self.log_path.len > 0) self.allocator.free(self.log_path);
        self.log_path = &.{};
        if (path.len == 0) return;
        self.log_path = self.allocator.dupe(u8, path) catch return;
        self.openLogFileLocked(false);
    }

    fn openLogFileLocked(self: *Engine, truncate: bool) void {
        if (self.log_path.len == 0) return;
        if (std.mem.lastIndexOfAny(u8, self.log_path, "/\\")) |dir_end| {
            if (dir_end > 0) std.Io.Dir.cwd().createDirPath(self.io, self.log_path[0..dir_end]) catch {};
        }
        const f = std.Io.Dir.cwd().createFile(self.io, self.log_path, .{ .truncate = truncate, .read = true }) catch return;
        if (truncate) {
            self.log_file = f;
            self.log_size = 0;
            return;
        }
        const st = f.stat(self.io) catch {
            f.close(self.io);
            return;
        };
        self.log_file = f;
        self.log_size = st.size;
        if (self.log_size >= self.log_max_bytes) self.rotateLogLocked();
    }

    /// 须已持 log_mutex：base -> .1，.1 -> .2 ...，删除最旧备份并新建空 base。
    fn rotateLogLocked(self: *Engine) void {
        if (self.log_file) |f| f.close(self.io);
        self.log_file = null;
        self.log_size = 0;
        const path = self.log_path;
        const io = self.io;

        if (std.fmt.allocPrint(self.allocator, "{s}.{d}", .{ path, log_rotate_keep })) |p| {
            defer self.allocator.free(p);
            std.Io.Dir.cwd().deleteFile(io, p) catch {};
        } else |_| {}

        var k: usize = log_rotate_keep;
        while (k > 1) : (k -= 1) {
            const src = std.fmt.allocPrint(self.allocator, "{s}.{d}", .{ path, k - 1 }) catch break;
            defer self.allocator.free(src);
            const dst = std.fmt.allocPrint(self.allocator, "{s}.{d}", .{ path, k }) catch continue;
            defer self.allocator.free(dst);
            std.Io.Dir.cwd().rename(src, .cwd(), dst, io) catch {};
        }
        if (std.fmt.allocPrint(self.allocator, "{s}.1", .{path})) |p1| {
            defer self.allocator.free(p1);
            std.Io.Dir.cwd().deleteFile(io, p1) catch {};
            std.Io.Dir.cwd().rename(path, .cwd(), p1, io) catch {};
        } else |_| {}
        self.openLogFileLocked(true);
    }

    fn writeLogFile(self: *Engine, level: []const u8, time: []const u8, message: []const u8) void {
        if (self.log_path.len == 0) return;
        self.log_mutex.lockUncancelable(self.io);
        defer self.log_mutex.unlock(self.io);
        if (self.log_file == null) self.openLogFileLocked(false);
        if (self.log_file == null) return;

        var line_buf: [1024]u8 = undefined;
        var heap_line: ?[]u8 = null;
        defer if (heap_line) |h| self.allocator.free(h);
        const line = std.fmt.bufPrint(&line_buf, "{s} [{s}] {s}\n", .{ time, level, message }) catch blk: {
            const h = std.fmt.allocPrint(self.allocator, "{s} [{s}] {s}\n", .{ time, level, message }) catch return;
            heap_line = h;
            break :blk h;
        };
        if (self.log_size > 0 and self.log_size + line.len > self.log_max_bytes) self.rotateLogLocked();
        const file = self.log_file orelse return;
        file.writePositionalAll(self.io, line, self.log_size) catch return;
        self.log_size += line.len;
    }

    /// UI 通道日志：写日志文件 + 事件环 + UI 日志环，触发通知；仅进度/成功/失败等用户日志。
    pub fn publishLog(self: *Engine, level: []const u8, message: []const u8) void {
        var tbuf: [32]u8 = undefined;
        const now = self.nowRfc(&tbuf);
        self.writeLogFile(level, now, message);

        // 通知投递在持锁之前，避免通知中枢回调 Engine 时死锁。
        if (std.mem.eql(u8, level, "error")) self.notifyEvent("error", message);
        if (self.log_observer) |obs| obs.on_log(obs.ptr, level, message);

        var aw = std.Io.Writer.Allocating.init(self.allocator);
        var moved = false;
        defer if (!moved) aw.deinit();
        const w = &aw.writer;
        w.writeAll("{\"kind\":\"log\",\"time\":\"") catch return;
        w.writeAll(now) catch return;
        w.writeAll("\",\"level\":\"") catch return;
        api.writeJsonStringContent(w, level) catch return;
        w.writeAll("\",\"message\":\"") catch return;
        api.writeJsonStringContent(w, message) catch return;
        w.writeAll("\"}") catch return;
        const data = aw.toOwnedSlice() catch return;
        moved = true;

        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const id = self.appendEventLocked("log", data);
        self.appendUiLogLocked(id, self.task_run_id, now, level, message);
    }

    /// 技术/性能日志：只写日志文件（供 agent 读取优化），不进事件环/UI/通知。
    pub fn publishTechLog(self: *Engine, level: []const u8, message: []const u8) void {
        if (self.log_path.len == 0) return;
        var tbuf: [32]u8 = undefined;
        const now = self.nowRfc(&tbuf);
        self.writeLogFile(level, now, message);
    }

    /// 最近 limit 条 UI 日志的 JSON 数组（供 WS set_log 补发）；调用方 free。
    pub fn uiLogsJson(self: *Engine, alloc: std.mem.Allocator, limit: usize) ![]u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        var aw = std.Io.Writer.Allocating.init(alloc);
        errdefer aw.deinit();
        const w = &aw.writer;
        try w.writeAll("[");
        const live = self.ui_logs.items[self.ui_logs_head..];
        const total = live.len;
        const n = @min(total, limit);
        for (live[total - n ..], 0..) |e, i| {
            if (i > 0) try w.writeAll(",");
            try w.print("{{\"id\":{d},\"time\":\"{s}\",\"level\":\"{s}\",\"message\":\"", .{
                e.id,
                e.time[0..e.time_len],
                e.level[0..e.level_len],
            });
            try api.writeJsonStringContent(w, e.message);
            try w.writeAll("\"}");
        }
        try w.writeAll("]");
        return aw.toOwnedSlice();
    }

    /// 取 id 大于 cursor 的最新 max 条 UI 日志副本（按时间正序）；next_cursor 写回快照时最新事件 id。
    /// 供渠道定时日志推送使用（只读 ui_logs 环，最多保留 256 条）。
    pub fn uiLogsAfter(self: *Engine, alloc: std.mem.Allocator, cursor: u64, max: usize, next_cursor: *u64) ![]notify_mod.LogEntry {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        next_cursor.* = self.next_event_id - 1;
        var out: std.ArrayList(notify_mod.LogEntry) = .empty;
        errdefer {
            for (out.items) |e| {
                if (e.time.len > 0) alloc.free(e.time);
                if (e.level.len > 0) alloc.free(e.level);
                if (e.message.len > 0) alloc.free(e.message);
            }
            out.deinit(alloc);
        }
        const live = self.ui_logs.items[self.ui_logs_head..];
        var start: usize = 0;
        while (start < live.len and live[start].id <= cursor) : (start += 1) {}
        const avail = live.len - start;
        const take = @min(avail, max);
        if (take == 0) return out.toOwnedSlice(alloc);
        for (live[start + avail - take ..]) |e| {
            const name_src = self.taskRunNameLocked(e.run_id);
            const task_name = try alloc.dupe(u8, name_src);
            errdefer alloc.free(task_name);
            const time = try alloc.dupe(u8, e.time[0..e.time_len]);
            errdefer alloc.free(time);
            const level = try alloc.dupe(u8, e.level[0..e.level_len]);
            errdefer alloc.free(level);
            const msg = try alloc.dupe(u8, e.message);
            errdefer alloc.free(msg);
            try out.append(alloc, .{
                .id = e.id,
                .run_id = e.run_id,
                .task_name = task_name,
                .time = time,
                .level = level,
                .message = msg,
            });
        }
        return out.toOwnedSlice(alloc);
    }

    /// 把 Engine 的 UI 日志源接到通知中枢（供渠道按间隔推送新日志卡片）。
    pub fn attachLogSource(self: *Engine, hub: *notify_mod.Hub) void {
        hub.log_hooks = .{
            .ptr = self,
            .last_id = logHookLastId,
            .fetch_after = logHookFetchAfter,
        };
    }

    pub fn publishFrame(self: *Engine, seq: u64) void {
        var tbuf: [32]u8 = undefined;
        const now = self.nowRfc(&tbuf);
        const data = std.fmt.allocPrint(self.allocator, "{{\"kind\":\"frame\",\"time\":\"{s}\",\"seq\":{d}}}", .{ now, seq }) catch return;
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        _ = self.appendEventLocked("frame", data);
    }

    pub fn publishStatus(self: *Engine) void {
        const data = self.statusEventJson(self.allocator) catch return;
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        _ = self.appendEventLocked("status", data);
    }

    /// 把任务事件投递给通知中枢（空指针=未配置，零开销）。
    fn notifyEvent(self: *Engine, kind: []const u8, text: []const u8) void {
        const hub = self.notify_hub orelse return;
        var buf: [32]u8 = undefined;
        hub.publish(.{
            .kind = kind,
            .label = self.event_kinds.labelFor(kind),
            .title = if (self.task_name.len > 0) self.task_name else "automation",
            .text = text,
            .time = self.nowRfc(&buf),
        });
    }

    /// 游戏扩展主动发出命名事件（例如从日志观察器派发）。
    pub fn emitGameEvent(self: *Engine, kind: []const u8, text: []const u8) void {
        self.notifyEvent(kind, text);
    }

    fn eventMatchesFilter(ev: []const u8, want_frames: bool, want_logs: bool) bool {
        if (!want_frames and std.mem.eql(u8, ev, "frame")) return false;
        if (!want_logs and std.mem.eql(u8, ev, "log")) return false;
        return true;
    }

    fn eventAfterFilteredLocked(self: *Engine, cursor: u64, alloc: std.mem.Allocator, want_frames: bool, want_logs: bool) !?EventCopy {
        for (self.events.items[self.events_head..]) |e| {
            if (e.id <= cursor) continue;
            if (!eventMatchesFilter(e.event, want_frames, want_logs)) continue;
            return .{ .id = e.id, .event = e.event, .data = try alloc.dupe(u8, e.data) };
        }
        return null;
    }

    /// 动态过滤版本：每次检查都读取订阅原子量，订阅切换后无需重启等待即可命中新事件。
    fn eventAfterFilteredDynamicLocked(
        self: *Engine,
        cursor: u64,
        alloc: std.mem.Allocator,
        frames_enabled: *const std.atomic.Value(bool),
        logs_enabled: *const std.atomic.Value(bool),
    ) !?EventCopy {
        for (self.events.items[self.events_head..]) |e| {
            if (e.id <= cursor) continue;
            if (std.mem.eql(u8, e.event, "frame")) {
                if (!frames_enabled.load(.acquire)) continue;
            } else if (std.mem.eql(u8, e.event, "log")) {
                if (!logs_enabled.load(.acquire)) continue;
            }
            return .{ .id = e.id, .event = e.event, .data = try alloc.dupe(u8, e.data) };
        }
        return null;
    }

    fn eventAfterLocked(self: *Engine, cursor: u64, alloc: std.mem.Allocator) !?EventCopy {
        return self.eventAfterFilteredLocked(cursor, alloc, true, true);
    }

    /// 取 id 大于 cursor 的最早一条事件副本；无则 null。
    pub fn eventAfter(self: *Engine, cursor: u64, alloc: std.mem.Allocator) !?EventCopy {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.eventAfterLocked(cursor, alloc);
    }

    /// 等待 id 大于 cursor 的下一条事件；timeout_ms 内没有则返回 null。
    /// 事件到达会立即唤醒；供 SSE / WebSocket 实时推送使用。
    pub fn waitEventAfter(self: *Engine, cursor: u64, alloc: std.mem.Allocator, timeout_ms: u64) !?EventCopy {
        return self.waitEventAfterFiltered(cursor, alloc, timeout_ms, true, true);
    }

    /// 同 waitEventAfter，但在持锁期间先按事件类型过滤再复制 data，避免无订阅者时白分配。
    pub fn waitEventAfterFiltered(self: *Engine, cursor: u64, alloc: std.mem.Allocator, timeout_ms: u64, want_frames: bool, want_logs: bool) !?EventCopy {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (try self.eventAfterFilteredLocked(cursor, alloc, want_frames, want_logs)) |ev| return ev;
        if (timeout_ms == 0) return null;
        const deadline_ns = std.Io.Timestamp.now(self.io, .awake).toNanoseconds() + @as(i96, @intCast(timeout_ms)) * std.time.ns_per_ms;
        while (true) {
            const now_ns = std.Io.Timestamp.now(self.io, .awake).toNanoseconds();
            if (now_ns >= deadline_ns) break;
            const rem_ns: i96 = deadline_ns - now_ns;
            const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromNanoseconds(rem_ns), .clock = .awake } };
            self.event_cond.waitTimeout(self.io, &self.mutex, timeout) catch |err| switch (err) {
                error.Timeout => break,
                else => return err,
            };
            if (try self.eventAfterFilteredLocked(cursor, alloc, want_frames, want_logs)) |ev| return ev;
        }
        return self.eventAfterFilteredLocked(cursor, alloc, want_frames, want_logs);
    }

    /// 同 waitEventAfterFiltered，但订阅开关由调用方原子量动态提供：
    /// set_preview/set_log 切换后，等待中的线程被新事件唤醒即可按新状态放行。
    pub fn waitEventAfterFilteredDynamic(
        self: *Engine,
        cursor: u64,
        alloc: std.mem.Allocator,
        timeout_ms: u64,
        frames_enabled: *const std.atomic.Value(bool),
        logs_enabled: *const std.atomic.Value(bool),
    ) !?EventCopy {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (try self.eventAfterFilteredDynamicLocked(cursor, alloc, frames_enabled, logs_enabled)) |ev| return ev;
        if (timeout_ms == 0) return null;
        const deadline_ns = std.Io.Timestamp.now(self.io, .awake).toNanoseconds() + @as(i96, @intCast(timeout_ms)) * std.time.ns_per_ms;
        while (true) {
            const now_ns = std.Io.Timestamp.now(self.io, .awake).toNanoseconds();
            if (now_ns >= deadline_ns) break;
            const rem_ns: i96 = deadline_ns - now_ns;
            const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromNanoseconds(rem_ns), .clock = .awake } };
            self.event_cond.waitTimeout(self.io, &self.mutex, timeout) catch |err| switch (err) {
                error.Timeout => break,
                else => return err,
            };
            if (try self.eventAfterFilteredDynamicLocked(cursor, alloc, frames_enabled, logs_enabled)) |ev| return ev;
        }
        return self.eventAfterFilteredDynamicLocked(cursor, alloc, frames_enabled, logs_enabled);
    }

    /// 无分配读取当前最新 frame seq（WS 发送前去重）。
    pub fn latestFrameSeq(self: *Engine) u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return if (self.latest_jpeg.len == 0) 0 else self.frame_seq;
    }

    /// 复制最新 JPEG 帧（任务运行时为缓存帧）；返回内存归调用方，seq_out 为帧序号。
    pub fn latestFrameCopy(self: *Engine, seq_out: *u64) ?[]u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.latest_jpeg.len == 0) return null;
        const jpg = self.allocator.dupe(u8, self.latest_jpeg) catch return null;
        seq_out.* = self.frame_seq;
        return jpg;
    }

    pub fn lastEventId(self: *Engine) u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.next_event_id - 1;
    }

    pub fn oldestEventId(self: *Engine) u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const live = self.events.items[self.events_head..];
        if (live.len == 0) return self.next_event_id;
        return live[0].id;
    }

    /// POST /api/admin/reload：清空模板缓存并重数目录，返回文件数。
    pub fn reloadTemplates(self: *Engine) !usize {
        // 运行中的任务可能持有已加载模板指针；reload 清缓存会使其失效。
        // 因此运行中只挂起请求，由 finishTask 在任务边界执行。
        self.mutex.lockUncancelable(self.io);
        if (self.running) {
            self.templates_reload_pending = true;
            self.mutex.unlock(self.io);
            self.publishLog("info", "模板重载已排队：当前任务结束后生效");
            return self.templates.fileCount();
        }
        self.mutex.unlock(self.io);
        const count = try self.templates.reload();
        if (self.templates_reload_hook) |hook| hook(self.io);
        return count;
    }

    /// 校验并重载特殊关卡攻略库 JSON（支持自定义路径或由游戏加载器自动探测默认库）。
    pub fn reloadStrategies(self: *Engine, alloc: std.mem.Allocator, custom_path: []const u8) !task_registry.StrategyReload {
        const loader = self.strategy_loader orelse return error.StrategyLoaderUnavailable;
        const res = try loader(alloc, self.io, custom_path, self.templates.dir);
        var buf: [128]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "关卡攻略 JSON 重载校验通过: {d} 条", .{res.count}) catch "关卡攻略 JSON 重载校验通过";
        self.publishLog("info", msg);
        return res;
    }

    /// 把底层设备错误翻译成给用户看的原因（友好化 unauthorized/offline 等）。
    fn translateFailure(self: *Engine, serial: []const u8, adb_dev: ?*device_adb.AdbDevice, mumu_dev: ?*device_mumu.MuMuDevice, call_err: device.CallError) ![]u8 {
        if (!std.mem.startsWith(u8, serial, "mumu:")) {
            if (device_adb.listDevices(self.allocator, self.io, self.adb_path)) |list| {
                defer device_adb.freeRawDevices(self.allocator, list);
                for (list) |d| {
                    if (!std.mem.eql(u8, d.serial, serial)) continue;
                    if (std.mem.eql(u8, d.state, "unauthorized")) {
                        return std.fmt.allocPrint(self.allocator, "设备 {s} 未授权：请在手机上确认 USB 调试授权弹窗后重试", .{serial});
                    }
                    if (std.mem.eql(u8, d.state, "offline")) {
                        return std.fmt.allocPrint(self.allocator, "设备 {s} 离线：请检查 USB/WiFi 连接后重试", .{serial});
                    }
                }
            } else |_| {}
        }
        if (mumu_dev) |d| {
            const le = d.lastErrorDup(self.allocator) catch return std.fmt.allocPrint(self.allocator, "设备 {s} 操作失败: {s}", .{ serial, @errorName(call_err) });
            defer self.allocator.free(le);
            if (le.len > 0) {
                return std.fmt.allocPrint(self.allocator, "设备 {s} 操作失败: {s}", .{ serial, le });
            }
        }
        if (adb_dev) |d| {
            const le = d.lastErrorDup(self.allocator) catch return std.fmt.allocPrint(self.allocator, "设备 {s} 操作失败: {s}", .{ serial, @errorName(call_err) });
            defer self.allocator.free(le);
            if (le.len > 0) {
                return std.fmt.allocPrint(self.allocator, "设备 {s} 操作失败: {s}", .{ serial, le });
            }
        }
        return std.fmt.allocPrint(self.allocator, "设备 {s} 操作失败: {s}", .{ serial, @errorName(call_err) });
    }

    fn writeDeviceEntry(w: *std.Io.Writer, serial: []const u8, name: []const u8, state: []const u8, kind: []const u8, is_emu: bool, current: bool) !void {
        try w.writeAll("{\"serial\":\"");
        try api.writeJsonStringContent(w, serial);
        if (name.len > 0) {
            try w.writeAll("\",\"name\":\"");
            try api.writeJsonStringContent(w, name);
        }
        if (state.len > 0) {
            try w.writeAll("\",\"state\":\"");
            try api.writeJsonStringContent(w, state);
        }
        try w.writeAll("\",\"kind\":\"");
        try api.writeJsonStringContent(w, kind);
        try w.writeAll("\",\"is_emulator\":");
        try w.writeAll(if (is_emu) "true" else "false");
        try w.print(",\"current\":{s}}}", .{if (current) "true" else "false"});
    }

    /// GET /api/devices：MuMu 实例条目在前（高速通道）、ADB 设备在后。
    /// 任一路枚举失败时只要另一路有结果就正常返回。
    /// MuMuManager 版本 < 6.3.2.0 的实例仍展示，但在 name 上标注高速通道不可用。
    pub fn devicesJson(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        var mumu_paths: ?device_mumu.Paths = null;
        var mumu_insts: []device_mumu.Instance = &.{};
        if (device_mumu.findMuMuPaths(self.allocator, self.io)) |maybe| {
            if (maybe) |found| {
                mumu_paths = found;
                mumu_insts = device_mumu.listInstances(self.allocator, self.io, &mumu_paths.?) catch &.{};
            }
        } else |_| {}
        defer {
            if (mumu_insts.len > 0) device_mumu.freeInstances(self.allocator, mumu_insts);
            if (mumu_paths) |*p| p.deinit(self.allocator);
        }
        const extras_ok: bool = if (mumu_paths) |*p| blk: {
            {
                self.mutex.lockUncancelable(self.io);
                defer self.mutex.unlock(self.io);
                if (self.mumu_extras_cache_path.len > 0 and std.mem.eql(u8, self.mumu_extras_cache_path, p.manager_exe)) {
                    break :blk self.mumu_extras_cache_ok;
                }
            }
            const ok = device_mumu.managerSupportsExtrasInput(self.allocator, self.io, p.manager_exe);
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            if (self.allocator.dupe(u8, p.manager_exe)) |dup| {
                if (self.mumu_extras_cache_path.len > 0) self.allocator.free(self.mumu_extras_cache_path);
                self.mumu_extras_cache_path = dup;
                self.mumu_extras_cache_ok = ok;
            } else |_| {}
            break :blk ok;
        } else false;

        var has_running_mumu = false;
        for (mumu_insts) |inst| {
            if (inst.running) {
                has_running_mumu = true;
                break;
            }
        }

        var adb_list: []device_adb.RawDevice = &.{};
        var adb_ok = false;
        if (device_adb.listDevices(self.allocator, self.io, self.adb_path)) |list| {
            adb_list = list;
            adb_ok = true;
        } else |err| {
            if (!has_running_mumu) {
                var buf: [96]u8 = undefined;
                const msg = std.fmt.bufPrint(&buf, "adb devices 失败: {s}", .{@errorName(err)}) catch "adb devices 失败";
                self.setLastErrorCopy(msg);
                return err;
            }
        }
        defer if (adb_ok) device_adb.freeRawDevices(self.allocator, adb_list);

        var aw = std.Io.Writer.Allocating.init(alloc);
        errdefer aw.deinit();
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const w = &aw.writer;
        try w.writeAll("[");
        var first = true;
        for (mumu_insts) |inst| {
            if (!inst.running) continue;
            if (!first) try w.writeAll(",");
            first = false;
            var serial_buf: [32]u8 = undefined;
            const serial_str = std.fmt.bufPrint(&serial_buf, "mumu:{d}", .{inst.index}) catch "mumu:?";
            var name_buf: [256]u8 = undefined;
            const base_name: []const u8 = if (inst.name.len > 0) inst.name else "MuMu 设备";
            const suffix: []const u8 = if (extras_ok) "" else " ·高速通道不可用";
            const nm = std.fmt.bufPrint(&name_buf, "{s} #{d}{s}", .{ base_name, inst.index, suffix }) catch base_name;
            const current = self.device.len > 0 and std.mem.eql(u8, serial_str, self.device);
            try writeDeviceEntry(w, serial_str, nm, "device", "mumu", true, current);
        }
        for (adb_list) |d| {
            if (!first) try w.writeAll(",");
            first = false;
            const current = self.device.len > 0 and std.mem.eql(u8, d.serial, self.device);
            try writeDeviceEntry(w, d.serial, "", d.state, "adb", device_adb.isEmulator(d.serial), current);
        }
        try w.writeAll("]\n");
        return aw.toOwnedSlice();
    }

    /// POST /api/device/connect：空 serial 自动选第一个就绪设备；warmup 截图成功才算连上。
    pub fn connect(self: *Engine, serial_req: []const u8) device.CallError!void {
        {
            self.mutex.lockUncancelable(self.io);
            const is_running = self.running;
            self.mutex.unlock(self.io);
            if (is_running) {
                self.setLastErrorCopy("已有任务在运行，先停任务再切换设备");
                return error.DeviceUnavailable;
            }
        }
        if (self.bg_blocked.swap(true, .acq_rel)) {
            self.setLastErrorCopy("正在进行设备切换或任务启动，稍后再试");
            return error.DeviceUnavailable;
        }
        errdefer {
            _ = self.bg_blocked.store(false, .release);
            self.wakePreviewLoop();
        }
        self.waitBackgroundIdle();
        // 获取 bg_blocked 后再次校验 running，封住 connect 与 startTaskJson 的 TOCTOU 窗口。
        {
            self.mutex.lockUncancelable(self.io);
            const is_running = self.running;
            self.mutex.unlock(self.io);
            if (is_running) {
                self.setLastErrorCopy("已有任务在运行，先停任务再切换设备");
                return error.DeviceUnavailable;
            }
        }

        var serial: []u8 = undefined;
        if (serial_req.len == 0) {
            // 自动选：优先运行中的 MuMu 实例，其次第一个就绪 ADB 设备。
            var picked_mumu: ?[]u8 = null;
            if (device_mumu.findMuMuPaths(self.allocator, self.io)) |maybe| {
                if (maybe) |found| {
                    var paths = found;
                    defer paths.deinit(self.allocator);
                    if (device_mumu.listInstances(self.allocator, self.io, &paths)) |insts| {
                        defer device_mumu.freeInstances(self.allocator, insts);
                        for (insts) |inst| {
                            if (inst.running) {
                                picked_mumu = std.fmt.allocPrint(self.allocator, "mumu:{d}", .{inst.index}) catch null;
                                break;
                            }
                        }
                    } else |_| {}
                }
            } else |_| {}

            if (picked_mumu) |pm| {
                serial = pm;
            } else {
                const list = device_adb.listDevices(self.allocator, self.io, self.adb_path) catch |err| {
                    var buf: [96]u8 = undefined;
                    const msg = std.fmt.bufPrint(&buf, "adb devices 失败: {s}", .{@errorName(err)}) catch "adb devices 失败";
                    self.setLastErrorCopy(msg);
                    return err;
                };
                defer device_adb.freeRawDevices(self.allocator, list);
                var picked: ?[]const u8 = null;
                for (list) |d| {
                    if (std.mem.eql(u8, d.state, "device")) {
                        picked = d.serial;
                        break;
                    }
                }
                const p = picked orelse {
                    self.setLastErrorCopy("没有可用设备（adb 为空且 MuMu 无运行实例，或设备未授权）");
                    return error.DeviceUnavailable;
                };
                serial = self.allocator.dupe(u8, p) catch return error.OutOfMemory;
            }
        } else {
            serial = self.allocator.dupe(u8, serial_req) catch return error.OutOfMemory;
        }

        var committed = false;
        errdefer if (!committed) self.allocator.free(serial);

        var adb_dev_opt: ?*device_adb.AdbDevice = null;
        var mumu_dev_opt: ?*device_mumu.MuMuDevice = null;
        var dev_obj: device.Device = undefined;
        if (std.mem.startsWith(u8, serial, "mumu:")) {
            const idx = device_mumu.parseInstanceSerial(serial) orelse {
                self.setLastErrorCopy("MuMu 序列号无效（应为 mumu:<实例序号>）");
                return error.DeviceUnavailable;
            };
            var paths = (device_mumu.findMuMuPaths(self.allocator, self.io) catch null) orelse {
                self.setLastErrorCopy("未找到 MuMu 安装（可设置环境变量 AUTOMATION_MUMU_PATH 指向安装目录）");
                return error.DeviceUnavailable;
            };
            defer paths.deinit(self.allocator);
            if (!device_mumu.managerSupportsExtrasInput(self.allocator, self.io, paths.manager_exe)) {
                self.setLastErrorCopy("MuMuManager 版本过低（高速通道需 >= 6.3.2.0），请改选 ADB 设备（127.0.0.1:<端口>）");
                return error.DeviceUnavailable;
            }
            const mdev = device_mumu.MuMuDevice.init(self.allocator, self.io, &paths, idx) catch |err| {
                var buf: [160]u8 = undefined;
                if (std.fmt.bufPrint(&buf, "连接 MuMu 实例 {d} 失败: {s}", .{ idx, @errorName(err) })) |m| self.setLastErrorCopy(m) else |_| {}
                return err;
            };
            mumu_dev_opt = mdev;
            dev_obj = mdev.asDevice();
        } else {
            const adb_dev = device_adb.AdbDevice.init(self.allocator, self.io, self.adb_path, serial) catch return error.OutOfMemory;
            adb_dev_opt = adb_dev;
            dev_obj = adb_dev.asDevice();
        }
        errdefer if (!committed) {
            if (adb_dev_opt) |d| d.deinit();
            if (mumu_dev_opt) |d| d.deinit();
        };

        var cap = vision_mod.RgbaImage{ .width = 0, .height = 0, .pix = &.{} };
        defer cap.deinit(self.allocator);
        var fit = vision_mod.RgbaImage{ .width = 0, .height = 0, .pix = &.{} };
        defer fit.deinit(self.allocator);
        const img = self.captureFrameInto(dev_obj, &cap, &fit) catch |err| {
            if (self.translateFailure(serial, adb_dev_opt, mumu_dev_opt, err)) |msg| {
                self.setLastErrorOwned(msg);
            } else |_| {
                var buf: [128]u8 = undefined;
                if (std.fmt.bufPrint(&buf, "连接 {s} 失败: {s}", .{ serial, @errorName(err) })) |m| {
                    self.setLastErrorCopy(m);
                } else |_| {}
            }
            return err;
        };

        if (self.capture_jpeg_enc == null) {
            self.capture_jpeg_enc = jpeg_mod.Encoder.init(self.allocator);
        }
        const jpg = self.capture_jpeg_enc.?.encode(img, self.jpeg_quality) catch |err| {
            self.setLastErrorCopy("预览帧编码失败");
            return err;
        };

        // 锁序固定 capture_mutex -> mutex，与 captureLocked 一致：
        // 阻止在途 screenshot/translateFailure 读取刚被释放的 old_adb/old_mumu。
        self.capture_mutex.lockUncancelable(self.io);
        self.mutex.lockUncancelable(self.io);
        const old_adb = self.adb_device;
        const old_mumu = self.mumu_device;
        const old_serial = self.device;
        const old_jpeg = self.latest_jpeg;
        self.adb_device = adb_dev_opt;
        self.mumu_device = mumu_dev_opt;
        self.device_obj = dev_obj;
        self.device = serial;
        self.latest_jpeg = jpg;
        const now_ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .awake).toNanoseconds(), 1_000_000));
        self.latest_frame_ms = now_ms;
        self.connected = true;
        self.stage = "已连接";
        self.frame_seq += 1;
        committed = true;
        self.mutex.unlock(self.io);

        if (old_adb) |o| o.deinit();
        if (old_mumu) |o| o.deinit();
        if (old_serial.len > 0) self.allocator.free(old_serial);
        if (old_jpeg.len > 0) self.allocator.free(old_jpeg);
        self.capture_mutex.unlock(self.io);

        // 新设备 warmup 已产出最新帧：若监控正在观看，直接补发缓存并让空闲预览按新间隔续帧。
        self.last_task_frame_ms.store(now_ms, .monotonic);
        _ = self.bg_blocked.store(false, .release);
        std.debug.print("[info] 已连接设备 {s} ({d}x{d})\n", .{ serial, img.width, img.height });
        if (self.lifecycle) |lc| {
            if (lc.on_connected) |f| f(lc.ptr);
        }
        self.publishLatestFrame();
        self.wakePreviewLoop();
        self.ensureIdlePreviewThread();
    }

    // ------------------------------------------------------------ 任务循环

    /// GET /api/tasks：游戏包注册的 native 任务 + 已加载的 TS flow 任务定义全量 JSON。
    /// flow 条目映射为 id="flow:<id>"、name=title；注册表尚未加载/无流程目录时退化只返回 native。
    pub fn tasksJson(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        var aw = std.Io.Writer.Allocating.init(alloc);
        errdefer aw.deinit();
        const w = &aw.writer;
        try w.writeAll("[");
        var first = true;
        for (self.task_entries.items) |*e| {
            if (!first) try w.writeAll(",");
            first = false;
            try task_registry.writeEntry(w, e.def, e.phase);
        }
        {
            self.flow_registry_mutex.lockUncancelable(self.io);
            defer self.flow_registry_mutex.unlock(self.io);
            if (self.flow_registry == null) {
                _ = self.ensureFlowRegistryLocked() catch {};
            }
            if (self.flow_registry) |reg| {
                try reg.writeTaskEntriesLocked(w, &first);
            }
        }
        try w.writeAll("]\n");
        return aw.toOwnedSlice();
    }

    /// 启动任务（兼容入口：无选项）。
    pub fn startTask(self: *Engine, task_id: []const u8, interval_ms: i64) device.CallError!void {
        try self.startTaskJson(task_id, interval_ms, "{}");
    }

    /// 启动任务（通用入口）：opts_json 原样保存在引擎并由任务线程内的游戏 runner 解析。
    pub fn startTaskJson(self: *Engine, task_id: []const u8, interval_ms: i64, opts_json: []const u8) device.CallError!void {
        const is_flow = std.mem.startsWith(u8, task_id, "flow:");
        var flow_def: api.TaskDef = undefined;
        if (is_flow) {
            const flow_id = task_id["flow:".len..];
            if (!flow_runner.isValidFlowId(flow_id)) {
                const msg = std.fmt.allocPrint(self.allocator, "流程 id 非法: {s}", .{flow_id}) catch {
                    self.setLastErrorCopy("流程 id 非法");
                    return error.DeviceUnavailable;
                };
                self.setLastErrorOwned(msg);
                return error.DeviceUnavailable;
            }
            const exists = self.flowContains(flow_id) catch return error.DeviceUnavailable;
            if (!exists) {
                const msg = std.fmt.allocPrint(self.allocator, "未知流程: {s}（检查 -flows 目录或先 reload_flows）", .{flow_id}) catch {
                    self.setLastErrorCopy("未知流程");
                    return error.DeviceUnavailable;
                };
                self.setLastErrorOwned(msg);
                return error.DeviceUnavailable;
            }
            flow_def = .{
                .id = task_id,
                .name = "TS 流程",
                .description = "进程内 QuickJS 执行的 TS/JS 流程任务",
                .options = &.{},
                .group = "流程",
            };
        }
        var def: api.TaskDef = undefined;
        var run_fn: ?task_registry.TaskRunFn = null;
        var task_phase: []const u8 = "Phase 4";
        if (is_flow) {
            def = flow_def;
        } else {
            const entry: ?task_registry.TaskEntry = blk: {
                for (self.task_entries.items) |*e| {
                    if (std.mem.eql(u8, e.def.id, task_id)) break :blk e.*;
                }
                break :blk null;
            };
            const found = entry orelse {
                const msg = std.fmt.allocPrint(self.allocator, "未知任务: {s}", .{task_id}) catch {
                    self.setLastErrorCopy("未知任务");
                    return error.DeviceUnavailable;
                };
                self.setLastErrorOwned(msg);
                return error.DeviceUnavailable;
            };
            def = found.def;
            run_fn = found.run;
            task_phase = found.phase;
        }
        {
            self.mutex.lockUncancelable(self.io);
            const is_running = self.running;
            self.mutex.unlock(self.io);
            if (is_running) {
                self.setLastErrorCopy("已有任务在运行");
                return error.DeviceUnavailable;
            }
        }
        {
            self.mutex.lockUncancelable(self.io);
            const is_connected = self.connected;
            self.mutex.unlock(self.io);
            if (!is_connected) self.connect("") catch |err| return err;
        }

        // 任务启动前预热游戏包声明的常用模板（共享 TemplateStore 只解码一次）。
        for (self.preload_templates) |nm| {
            _ = self.templates.load(nm) catch continue;
        }

        // 等在途后台 worker 退出再启动任务线程，避免两者并发抓帧/共用设备。
        if (self.bg_blocked.swap(true, .acq_rel)) {
            self.setLastErrorCopy("正在进行设备切换，稍后再启动任务");
            return error.DeviceUnavailable;
        }
        errdefer {
            _ = self.bg_blocked.store(false, .release);
            self.wakePreviewLoop();
        }
        self.waitBackgroundIdle();
        // 获取 bg_blocked 后重新校验 running 与 connected，防止双任务并发或设备被并发断开。
        {
            self.mutex.lockUncancelable(self.io);
            const is_running = self.running;
            const is_connected = self.connected;
            self.mutex.unlock(self.io);
            if (is_running) {
                self.setLastErrorCopy("已有任务在运行");
                return error.DeviceUnavailable;
            }
            if (!is_connected) {
                self.setLastErrorCopy("设备未连接");
                return error.DeviceUnavailable;
            }
        }

        // 上一轮采样线程必须先退出，再清零计数（避免采样读到被重置的原子计数）。
        self.perf_monitor.end();
        self.perf_counters = .{};
        var owned_flow_id: []u8 = &.{};
        if (is_flow) {
            owned_flow_id = self.allocator.dupe(u8, task_id) catch {
                _ = self.bg_blocked.store(false, .release);
                self.setLastErrorCopy("流程任务 id 复制失败");
                return error.DeviceUnavailable;
            };
        }
        const opts_owned = self.allocator.dupe(u8, if (opts_json.len > 0) opts_json else "{}") catch {
            if (owned_flow_id.len > 0) self.allocator.free(owned_flow_id);
            _ = self.bg_blocked.store(false, .release);
            self.setLastErrorCopy("任务选项复制失败");
            return error.DeviceUnavailable;
        };
        self.mutex.lockUncancelable(self.io);
        if (is_flow) {
            if (self.task_flow_id.len > 0) self.allocator.free(self.task_flow_id);
            self.task_flow_id = owned_flow_id;
        }
        if (self.task_opts_json.len > 0) self.allocator.free(self.task_opts_json);
        self.task_opts_json = opts_owned;
        self.running = true;
        self.task_id = if (is_flow) self.task_flow_id else def.id;
        self.task_name = def.name;
        self.task_run_id += 1;
        self.recordTaskRunLocked(self.task_run_id, def.name);
        self.stage = "启动中";
        self.stop_requested.store(false, .release);
        self.task_token.reset(self.io);
        const monitor_run_id = self.task_run_id;
        self.mutex.unlock(self.io);
        self.perf_monitor.begin(&self.perf_counters, monitor_run_id, &self.perf_store, def.name);

        self.publishStatus();
        if (std.fmt.allocPrint(self.allocator, "开始任务 {s}", .{def.name})) |m| {
            defer self.allocator.free(m);
            self.publishLog("info", m);
            self.notifyEvent("start", m);
        } else |_| {}

        const th = (if (is_flow)
            std.Thread.spawn(worker_spawn, flowLoop, .{self})
        else if (std.mem.eql(u8, def.id, "preview"))
            std.Thread.spawn(worker_spawn, previewLoop, .{ self, interval_ms })
        else if (run_fn) |run|
            std.Thread.spawn(worker_spawn, gameTaskLoop, .{ self, def, run, opts_owned })
        else
            std.Thread.spawn(worker_spawn, stubLoop, .{ self, def, task_phase })) catch {
            self.mutex.lockUncancelable(self.io);
            self.running = false;
            self.task_id = "";
            self.task_name = "";
            self.stage = "已停止";
            self.mutex.unlock(self.io);
            self.perf_monitor.end();
            self.setLastErrorCopy("启动任务线程失败");
            self.publishStatus();
            return error.DeviceUnavailable;
        };
        self.mutex.lockUncancelable(self.io);
        self.task_thread = th;
        self.mutex.unlock(self.io);
        _ = self.bg_blocked.store(false, .release);
    }

    /// 停止当前任务并等线程退出（无任务时无操作）。
    pub fn stopTask(self: *Engine) void {
        self.stop_requested.store(true, .release);
        self.task_token.cancel(self.io);
        self.wakePreviewLoop();
        const th = blk: {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            const t = self.task_thread;
            self.task_thread = null;
            break :blk t;
        };
        if (th) |t| t.join();
    }

    /// 返回最近一次结束的任务 id（供 Lifecycle.on_task_finished 判断是否跳过无关后置探测）。
    pub fn lastFinishedTaskId(self: *Engine) []const u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.last_finished_task_id[0..self.last_finished_task_id_len];
    }

    /// 任务进度回调（供游戏任务 runner 报告 stage/count，推状态/SSE/通知里程碑）。
    /// 具体阶段过滤与文案格式由游戏包 Lifecycle.format_progress 决定，内核不含游戏专属词。
    pub fn setTaskProgress(self: *Engine, stage: []const u8, turn_count: i64) void {
        self.mutex.lockUncancelable(self.io);
        self.stage = stage;
        self.turn = turn_count;
        self.mutex.unlock(self.io);
        self.publishStatus();
        if (turn_count <= 0) return;
        var pbuf: [256]u8 = undefined;
        const msg: ?[]const u8 = if (self.lifecycle) |lc|
            if (lc.format_progress) |f| f(lc.ptr, stage, turn_count, &pbuf) else std.fmt.bufPrint(&pbuf, "{s} · {d}", .{ stage, turn_count }) catch null
        else
            std.fmt.bufPrint(&pbuf, "{s} · {d}", .{ stage, turn_count }) catch null;
        if (msg) |m| self.notifyEvent("progress", m);
    }

    /// 通用游戏任务线程体：创建 Context 后调注册的 runner，返回后统一 finishTask 收尾。
    fn gameTaskLoop(self: *Engine, def: api.TaskDef, run: task_registry.TaskRunFn, opts_json: []const u8) void {
        defer finishTask(self, def.name);
        var ctx = self.createContext();
        defer ctx.deinit();
        run(@ptrCast(self), &ctx, def.id, opts_json);
    }

    /// TS/JS 流程任务体：取启动时快照（脚本 + manifest），在独立 QuickJS VM 中执行。
    fn flowLoop(self: *Engine) void {
        defer finishTask(self, "TS 流程");
        var ctx = self.createContext();
        defer ctx.deinit();
        const full_id = blk: {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            break :blk self.allocator.dupe(u8, self.task_flow_id) catch {
                ctx.log("error", "流程任务 id 复制失败");
                return;
            };
        };
        defer self.allocator.free(full_id);
        const flow_id = if (std.mem.startsWith(u8, full_id, "flow:")) full_id["flow:".len..] else full_id;
        var resume_state: ?[]u8 = null;
        defer if (resume_state) |s| self.allocator.free(s);
        const run_id = self.currentTaskRunId();
        var opts_owned: ?[]u8 = null;
        defer if (opts_owned) |o| self.allocator.free(o);
        const flow_opts: []const u8 = blk: {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            const raw = if (self.task_opts_json.len > 0) self.task_opts_json else "{}";
            if (self.allocator.dupe(u8, raw)) |copy| {
                opts_owned = copy;
                break :blk copy;
            } else |_| break :blk "{}";
        };

        var attempts: usize = 0;
        while (true) : (attempts += 1) {
            if (attempts >= 16) {
                ctx.log("error", "流程热重载迁移次数超过上限，停止运行");
                return;
            }
            var snap = self.flowSnapshot(flow_id, self.allocator) catch |err| {
                if (err == error.FlowReloadFailed) {
                    ctx.log("error", "流程注册表不可用");
                    return;
                }
                var buf: [200]u8 = undefined;
                const m = std.fmt.bufPrint(&buf, "流程 {s} 快照失败（注册表已变化？）", .{flow_id}) catch "流程快照失败";
                ctx.log("error", m);
                return;
            };
            defer snap.deinit(self.allocator);
            const limits = flow_vm_mod.Limits{
                .memory_bytes = snap.manifest.limits.memoryBytes(),
                .stack_bytes = snap.manifest.limits.stackBytes(),
                .run_timeout_ms = snap.manifest.limits.max_run_ms,
                .checkpoint_bytes = snap.manifest.limits.checkpoint_bytes,
            };
            const label = if (snap.manifest.title.len > 0) snap.manifest.title else flow_id;
            var ctl = FlowReloadCtl{
                .engine = self,
                .flow_id = flow_id,
                .snapshot_generation = snap.generation,
            };
            const res = flow_runner.runScript(
                self.allocator,
                self.io,
                &ctx,
                run_id,
                label,
                snap.source,
                snap.bytecode,
                snap.path,
                limits,
                snap.manifest.templates,
                snap.manifest.native_tasks,
                snap.manifest.data,
                snap.manifest.ocr,
                flow_opts,
                resume_state,
                flowReloadCheck,
                &ctl,
            );
            if (res.status == .reload) {
                const new_state = res.state orelse {
                    ctx.log("error", "流程热重载失败：未取得 checkpoint 状态");
                    return;
                };
                if (resume_state) |old| self.allocator.free(old);
                resume_state = new_state;
                ctx.log("info", "流程热重载：从 checkpoint 迁移到新版本");
                continue;
            }
            return;
        }
    }

    /// preview 任务体：周期截图 → 编码 JPEG → 存缓存 → 发 frame 事件。
    /// 行为：interval 默认 300ms、截图失败告警继续。
    /// 任务线程收尾（preview 与桩共用）：复位状态并发结束日志与状态事件。
    fn finishTask(self: *Engine, name: []const u8) void {
        // 先停采样并保留结果；采样线程不持 engine.mutex，join 不会死锁。
        self.perf_monitor.end();
        self.mutex.lockUncancelable(self.io);
        const fid_len: usize = @min(self.task_id.len, self.last_finished_task_id.len);
        if (fid_len > 0) @memcpy(self.last_finished_task_id[0..fid_len], self.task_id[0..fid_len]);
        self.last_finished_task_id_len = @intCast(fid_len);
        self.running = false;
        self.task_id = "";
        self.task_name = "";
        self.stage = "已停止";
        self.task_thread = null;
        const was_connected = self.connected;
        const dev_opt = self.device_obj;
        const pending_reload = self.templates_reload_pending;
        self.templates_reload_pending = false;
        self.mutex.unlock(self.io);
        // 任务结束后释放抓取复用缓冲、设备内部大缓冲与当前线程 OpenCV scratch。
        self.capture_mutex.lockUncancelable(self.io);
        self.capture_buf.deinit(self.allocator);
        self.capture_buf = .{ .width = 0, .height = 0, .pix = &.{} };
        self.capture_fit_buf.deinit(self.allocator);
        self.capture_fit_buf = .{ .width = 0, .height = 0, .pix = &.{} };
        if (dev_opt) |d| d.trimBuffers();
        self.capture_mutex.unlock(self.io);
        opencv_shim.trimThreadScratch();
        // 运行中排队的模板重载在任务边界生效（此时任务 Context 已释放）。
        if (pending_reload) {
            if (self.templates.reload()) |n| {
                if (self.templates_reload_hook) |hook| hook(self.io);
                var tbuf: [96]u8 = undefined;
                const m = std.fmt.bufPrint(&tbuf, "模板重载完成（任务边界生效，文件数 {d}）", .{n}) catch "模板重载完成";
                self.publishLog("info", m);
            } else |_| {
                self.publishLog("warn", "模板重载失败，保留旧缓存");
            }
        }
        // 任务结束后释放 OCR 临时缓冲/det 会话并收缩模板缓存；下次按需懒加载。
        self.trimOcrBuffers();
        self.templates.trimIdle();
        if (std.fmt.allocPrint(self.allocator, "任务 {s} 结束", .{name})) |m| {
            defer self.allocator.free(m);
            self.publishLog("info", m);
            self.notifyEvent("stop", m);
        } else |_| {}
        self.publishStatus();
        self.wakeScheduler();
        if (was_connected) {
            if (self.lifecycle) |lc| {
                if (lc.on_task_finished) |f| f(lc.ptr);
            }
        }
        // 任务结束后若监控仍可见，恢复空闲预览抓帧（立即抓一帧，不等上一轮节流）。
        self.last_task_frame_ms.store(0, .monotonic);
        self.ensureIdlePreviewThread();
        self.wakePreviewLoop();
    }

    /// 骨架桩任务体：告警尚未实现后立即收尾（任务位已在注册表与 core 模块中定好）。
    fn stubLoop(self: *Engine, def: api.TaskDef, phase: []const u8) void {
        defer finishTask(self, def.name);
        if (std.fmt.allocPrint(self.allocator, "任务 {s} 尚未实现（骨架占位，计划 {s}，见 docs/feature-matrix.md）", .{ def.name, phase })) |m| {
            defer self.allocator.free(m);
            self.publishLog("warn", m);
        } else |_| {}
    }

    fn previewLoop(self: *Engine, interval_ms: i64) void {
        defer finishTask(self, "实时预览");

        const dev_obj: device.Device = blk: {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            break :blk self.device_obj.?;
        };
        const adb_dev: ?*device_adb.AdbDevice = blk: {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            break :blk self.adb_device;
        };
        const mumu_dev: ?*device_mumu.MuMuDevice = blk: {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            break :blk self.mumu_device;
        };
        const serial_copy: []const u8 = blk: {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            break :blk self.allocator.dupe(u8, self.device) catch "";
        };
        defer if (serial_copy.len > 0) self.allocator.free(serial_copy);

        var last_err: []const u8 = "";
        defer if (last_err.len > 0) self.allocator.free(last_err);

        var cap = vision_mod.RgbaImage{ .width = 0, .height = 0, .pix = &.{} };
        defer cap.deinit(self.allocator);
        var fit = vision_mod.RgbaImage{ .width = 0, .height = 0, .pix = &.{} };
        defer fit.deinit(self.allocator);
        const err_ms: i64 = @max(@as(i64, 100), interval_ms);
        while (!self.stop_requested.load(.acquire)) {
            // 独立 preview 任务也受实时画面订阅门控：无人观看时彻底休眠等待订阅/停止。
            if (self.frame_consumers.load(.acquire) == 0) {
                self.preview_wait_mutex.lockUncancelable(self.io);
                if (!self.stop_requested.load(.acquire) and self.frame_consumers.load(.acquire) == 0) {
                    self.preview_wait_cond.waitUncancelable(self.io, &self.preview_wait_mutex);
                }
                self.preview_wait_mutex.unlock(self.io);
                continue;
            }
            const due = self.previewDueInMs();
            if (due > 0) {
                self.preview_wait_mutex.lockUncancelable(self.io);
                if (!self.stop_requested.load(.acquire)) {
                    const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(@intCast(due)), .clock = .awake } };
                    self.preview_wait_cond.waitTimeout(self.io, &self.preview_wait_mutex, timeout) catch {};
                }
                self.preview_wait_mutex.unlock(self.io);
                continue;
            }
            const img = self.captureFrameInto(dev_obj, &cap, &fit) catch |err| {
                if (self.translateFailure(serial_copy, adb_dev, mumu_dev, err)) |msg| {
                    if (!std.mem.eql(u8, msg, last_err)) {
                        self.publishLog("warn", msg);
                        if (last_err.len > 0) self.allocator.free(last_err);
                        last_err = msg;
                    } else {
                        self.allocator.free(msg);
                    }
                } else |_| {}
                self.io.sleep(.fromMilliseconds(err_ms), .awake) catch break;
                continue;
            };
            self.tryQueuePreviewFrame(img);
        }
    }

    /// GET /api/screenshot：无任务运行时现抓一帧刷新缓存并返回 JPEG 副本。
    /// 返回值归调用方（用 engine.allocator 分配）；seq_out 为新帧序号。
    pub fn captureFresh(self: *Engine, seq_out: *u64) device.CallError![]u8 {
        self.capture_mutex.lockUncancelable(self.io);
        defer self.capture_mutex.unlock(self.io);

        // 任务运行中且缓存足够新时直接发缓存；无消费者时任务帧不编码，过期则现场抓一帧。
        // HTTP /api/screenshot 保留此语义；MCP 走 captureNow，绝不使用缓存。
        {
            self.mutex.lockUncancelable(self.io);
            const now_ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .awake).toNanoseconds(), 1_000_000));
            // 时间戳为 0 视为旧代码/测试手动注入的缓存；真实帧写入都会带时间戳。
            const fresh = self.latest_frame_ms == 0 or now_ms - self.latest_frame_ms <= 800;
            const cached: ?[]u8 = if (self.running and self.latest_jpeg.len > 0 and fresh)
                self.allocator.dupe(u8, self.latest_jpeg) catch null
            else
                null;
            const seq0 = self.frame_seq;
            self.mutex.unlock(self.io);
            if (cached) |c| {
                seq_out.* = seq0;
                return c;
            }
        }
        return self.captureLocked(seq_out);
    }

    /// MCP screenshot：无条件现抓一帧，绝不使用缓存帧。
    /// 调试要求「所见即当前屏幕」：即便任务在跑、缓存很新，也重新从设备取图。
    pub fn captureNow(self: *Engine, seq_out: *u64) device.CallError![]u8 {
        self.capture_mutex.lockUncancelable(self.io);
        defer self.capture_mutex.unlock(self.io);
        return self.captureLocked(seq_out);
    }

    /// 优先走 screenshotRawInto + ocv_resize_flipped（同尺寸行逆序拷贝，消除
    /// MuMu 锁内逐像素翻转与每帧整帧分配），否则复用 screenshotInto，最后才回退 owning screenshot。
    fn captureFrameInto(
        self: *Engine,
        dev_obj: device.Device,
        cap: *vision_mod.RgbaImage,
        fit: *vision_mod.RgbaImage,
    ) device.CallError!*vision_mod.RgbaImage {
        const raw_api: ?*const opencv_shim.Api = if (dev_obj.supportsRawScreenshot())
            (opencv_shim.load(self.io, self.allocator, null) catch null)
        else
            null;
        const use_raw_flip = raw_api != null and raw_api.?.resize_flipped != null;
        var captured_raw = false;
        if (use_raw_flip) {
            captured_raw = try dev_obj.screenshotRawInto(self.allocator, cap);
        }
        if (captured_raw) {
            opencv_shim.resizeRgbaFlippedInto(raw_api.?, self.allocator, cap, cap.width, cap.height, fit) catch return error.BadFrame;
            return fit;
        }
        if (try dev_obj.screenshotInto(self.allocator, cap)) return cap;
        const raw = try dev_obj.screenshot(self.allocator);
        if (cap.pix.len > 0) self.allocator.free(cap.pix);
        cap.* = raw;
        return cap;
    }

    /// 现抓一帧：取设备截图 → 编码 → 刷新缓存/seq → 返回副本。
    /// 调用方必须持有 capture_mutex。
    fn captureLocked(self: *Engine, seq_out: *u64) device.CallError![]u8 {
        self.mutex.lockUncancelable(self.io);
        const dev_obj = self.device_obj;
        const adb_dev = self.adb_device;
        const mumu_dev = self.mumu_device;
        const cur_seq = self.frame_seq;
        self.mutex.unlock(self.io);
        const dev = dev_obj orelse {
            seq_out.* = cur_seq;
            self.setLastErrorCopy("还没有截图（未连接设备）");
            return error.DeviceUnavailable;
        };

        const img = self.captureFrameInto(dev, &self.capture_buf, &self.capture_fit_buf) catch |err| {
            const serial_copy = blk: {
                self.mutex.lockUncancelable(self.io);
                defer self.mutex.unlock(self.io);
                break :blk self.allocator.dupe(u8, self.device) catch "";
            };
            defer if (serial_copy.len > 0) self.allocator.free(serial_copy);
            if (self.translateFailure(serial_copy, adb_dev, mumu_dev, err)) |msg| {
                self.setLastErrorOwned(msg);
            } else |_| {}
            return err;
        };

        if (self.capture_jpeg_enc == null) {
            self.capture_jpeg_enc = jpeg_mod.Encoder.init(self.allocator);
        }
        const jpg = self.capture_jpeg_enc.?.encode(img, self.jpeg_quality) catch |err| {
            self.setLastErrorCopy("预览帧编码失败");
            return err;
        };

        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.latest_jpeg.len > 0) self.allocator.free(self.latest_jpeg);
        self.latest_jpeg = jpg;
        self.latest_frame_ms = @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .awake).toNanoseconds(), 1_000_000));
        self.frame_seq += 1;
        seq_out.* = self.frame_seq;
        return self.allocator.dupe(u8, jpg) catch return error.OutOfMemory;
    }
};

/// 当前 Unix 秒（Io 时钟 .real）。
pub fn epochSeconds(self: *Engine) i64 {
    return std.Io.Timestamp.now(self.io, .real).toSeconds();
}

/// epoch 秒 -> RFC3339 UTC 字符串，写入 buf 后返回切片。
/// 民用日期换算用 Howard Hinnant 的 civil_from_days 算法。
pub fn formatRfc3339(buf: []u8, epoch_secs: i64) []const u8 {
    const days = @divFloor(epoch_secs, 86400);
    const tod = @rem(epoch_secs, 86400);
    const hh: u64 = @intCast(@divFloor(tod, 3600));
    const mm: u64 = @intCast(@divFloor(@rem(tod, 3600), 60));
    const ss: u64 = @intCast(@rem(tod, 60));

    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe: u64 = @intCast(z - era * 146097);
    const yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    const y = @as(i64, @intCast(yoe)) + era * 400;
    const doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    const mp = (5 * doy + 2) / 153;
    const m = if (mp < 10) mp + 3 else mp - 9;
    const d = doy - @divTrunc(153 * mp + 2, 5) + 1;

    const year = if (m <= 2) y + 1 else y;

    const year_u: u64 = @intCast(@max(year, 0));
    const out = std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}Z", .{
        year_u, m, d, hh, mm, ss,
    }) catch buf[0..0];
    return out;
}

test "时间格式化" {
    var buf: [32]u8 = undefined;
    // 2026-07-15 00:00:00 UTC 的 epoch 秒，用生日当天做锚点防手滑。
    try std.testing.expectEqualStrings("2026-07-15T08:00:00Z", formatRfc3339(&buf, 1784102400));
    try std.testing.expectEqualStrings("1970-01-01T00:00:00Z", formatRfc3339(&buf, 0));
}

test "未连设备时 captureFresh 报 DeviceUnavailable 并留错误信息" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();
    var seq: u64 = 0;
    try testing.expectError(error.DeviceUnavailable, eng.captureFresh(&seq));
    const msg = try eng.lastErrorDup(testing.allocator);
    defer testing.allocator.free(msg);
    try testing.expect(std.mem.indexOf(u8, msg, "还没有截图") != null);
}

test "连不存在的序列号给出可读错误" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();
    // 该序列号不存在，连接必然失败（adb 缺失时亦然）；不强求具体错误码，只断言错误信息可读。
    eng.connect("127.0.0.1:1") catch {};
    try testing.expect(!eng.snapshot().connected);
    const msg = try eng.lastErrorDup(testing.allocator);
    defer testing.allocator.free(msg);
    try testing.expect(msg.len > 0);
}

test "连不存在的 MuMu 实例给出可读错误" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();
    // 实例 9999 不存在（本机无 MuMu 时为未找到安装），必然失败但错误须可读。
    eng.connect("mumu:9999") catch {};
    try testing.expect(!eng.snapshot().connected);
    const msg = try eng.lastErrorDup(testing.allocator);
    defer testing.allocator.free(msg);
    try testing.expect(std.mem.indexOf(u8, msg, "MuMu") != null);
}

test "MuMu 序列号格式错误被拒" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();
    eng.connect("mumu:abc") catch {};
    try testing.expect(!eng.snapshot().connected);
    const msg = try eng.lastErrorDup(testing.allocator);
    defer testing.allocator.free(msg);
    try testing.expect(std.mem.indexOf(u8, msg, "MuMu") != null);
}

test "事件枢纽序号递增与补发游标" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();

    eng.publishLog("info", "hello");
    eng.publishFrame(42);
    eng.publishStatus();

    try testing.expectEqual(@as(u64, 3), eng.lastEventId());
    try testing.expectEqual(@as(u64, 1), eng.oldestEventId());

    const e1 = (try eng.eventAfter(0, testing.allocator)).?;
    defer testing.allocator.free(e1.data);
    try testing.expectEqual(@as(u64, 1), e1.id);
    try testing.expectEqualStrings("log", e1.event);
    try testing.expect(std.mem.indexOf(u8, e1.data, "hello") != null);

    const e2 = (try eng.eventAfter(1, testing.allocator)).?;
    defer testing.allocator.free(e2.data);
    try testing.expectEqual(@as(u64, 2), e2.id);
    try testing.expectEqualStrings("frame", e2.event);
    try testing.expect(std.mem.indexOf(u8, e2.data, "\"seq\":42") != null);

    try testing.expect((try eng.eventAfter(3, testing.allocator)) == null);
}

test "事件环形缓冲淘汰最旧（512 条上限）" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();
    for (0..520) |_| eng.publishLog("info", "x");
    try testing.expectEqual(@as(u64, 520), eng.lastEventId());
    try testing.expectEqual(@as(u64, 9), eng.oldestEventId());
    const first = (try eng.eventAfter(0, testing.allocator)).?;
    defer testing.allocator.free(first.data);
    try testing.expectEqual(@as(u64, 9), first.id);
}

test "captureNow 不复用缓存帧（未连设备时也不返回注入的假帧）" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();
    eng.latest_jpeg = try testing.allocator.dupe(u8, "\xFF\xD8fakejpeg");
    eng.frame_seq = 7;
    eng.running = true;
    var seq: u64 = 0;
    try testing.expectError(error.DeviceUnavailable, eng.captureNow(&seq));
    try testing.expectEqual(@as(u64, 7), seq);
}

test "运行中 captureFresh 直接发缓存帧" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();
    eng.latest_jpeg = try testing.allocator.dupe(u8, "\xFF\xD8fakejpeg");
    eng.frame_seq = 7;
    eng.running = true;
    var seq: u64 = 0;
    const jpg = try eng.captureFresh(&seq);
    defer testing.allocator.free(jpg);
    try testing.expectEqual(@as(u64, 7), seq);
    try testing.expectEqualStrings("\xFF\xD8fakejpeg", jpg);
}

test "未知任务与重复启动被拒" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();

    try testing.expectError(error.DeviceUnavailable, eng.startTask("nope", 300));
    {
        const msg = try eng.lastErrorDup(testing.allocator);
        defer testing.allocator.free(msg);
        try testing.expect(std.mem.indexOf(u8, msg, "未知任务") != null);
    }

    eng.running = true;
    try testing.expectError(error.DeviceUnavailable, eng.startTask("preview", 300));
    {
        const msg = try eng.lastErrorDup(testing.allocator);
        defer testing.allocator.free(msg);
        try testing.expect(std.mem.indexOf(u8, msg, "已有任务在运行") != null);
    }
    eng.running = false;

    eng.stopTask(); // 空闲停止应无操作不崩溃
}

test "tasksJson 含注册表条目" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();
    eng.registerTask(.{ .def = .{ .id = "demo-a", .name = "示例A", .group = "测试" } });
    eng.registerTask(.{ .def = .{ .id = "demo-b", .name = "示例B", .group = "测试" } });
    const s = try eng.tasksJson(testing.allocator);
    defer testing.allocator.free(s);
    try testing.expect(std.mem.indexOf(u8, s, "\"id\":\"preview\"") != null);
    try testing.expect(std.mem.indexOf(u8, s, "\"id\":\"demo-a\"") != null);
    try testing.expect(std.mem.indexOf(u8, s, "\"id\":\"demo-b\"") != null);
}

test "createContext 接线取消令牌与日志适配" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();

    var ctx = eng.createContext();
    defer ctx.deinit();

    try testing.expect(!ctx.isCancelled());
    // 未连设备：refresh 报 DeviceUnavailable（不崩、不虚构帧）。
    try testing.expectError(error.DeviceUnavailable, ctx.refresh());
    // Context 取消与引擎令牌共享同一位。
    ctx.cancel();
    try testing.expect(eng.task_token.isCancelled());
    // 日志适配器把消息写进事件枢纽。
    ctx.log("info", "hello-context");
    const ev = (try eng.eventAfter(0, testing.allocator)).?;
    defer testing.allocator.free(ev.data);
    try testing.expect(std.mem.indexOf(u8, ev.data, "hello-context") != null);
    // 空闲 stopTask 只置位不崩溃（且令牌已置位）。
    eng.stopTask();
    try testing.expect(eng.task_token.isCancelled());
}

test "snapshotDup 返回独立拥有内存的快照" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();

    const dev_owned = try testing.allocator.dupe(u8, "127.0.0.1:16384");
    eng.mutex.lockUncancelable(testing.io);
    eng.device = dev_owned;
    eng.connected = true;
    eng.stage = "已连接";
    eng.progress = "1/3";
    eng.mutex.unlock(testing.io);

    var snap = try eng.snapshotDup(testing.allocator);
    defer Engine.freeStatus(testing.allocator, &snap);

    // 释放并替换引擎原切片后，快照仍保持原值不 UAF。
    eng.mutex.lockUncancelable(testing.io);
    testing.allocator.free(eng.device);
    eng.device = "";
    eng.stage = "已停止";
    eng.progress = "";
    eng.mutex.unlock(testing.io);

    try testing.expect(snap.connected);
    try testing.expectEqualStrings("127.0.0.1:16384", snap.device);
    try testing.expectEqualStrings("已连接", snap.stage);
    try testing.expectEqualStrings("1/3", snap.progress);
}

test "captureFrameInto 优先 raw+resize_flipped 并复用缓冲" {
    const testing = std.testing;
    if (!opencv_shim.supported) return error.SkipZigTest;
    _ = opencv_shim.load(testing.io, testing.allocator, null) catch return error.SkipZigTest;

    const RawFake = struct {
        raw_calls: usize = 0,
        into_calls: usize = 0,
        own_calls: usize = 0,

        fn asDevice(self: *@This()) device.Device {
            return .{ .ptr = self, .vtable = &vtable };
        }
        const vtable = device.VTable{
            .screenshot = shotFn,
            .screenshot_into = intoFn,
            .screenshot_raw_into = rawIntoFn,
            .tap = noopTap,
            .swipe = noopSwipe,
            .key = noopKey,
            .text = noopText,
            .launch_app = noopApp,
            .stop_app = noopApp,
        };
        fn fillBottomUp(alloc: std.mem.Allocator, dst: *vision_mod.RgbaImage) device.CallError!void {
            const w: u32 = 4;
            const h: u32 = 2;
            const total: usize = w * h * 4;
            if (dst.width != w or dst.height != h or dst.pix.len != total) {
                const fresh = alloc.alloc(u8, total) catch return error.OutOfMemory;
                if (dst.pix.len > 0) alloc.free(dst.pix);
                dst.pix = fresh;
                dst.width = w;
                dst.height = h;
            }
            // bottom row (y=0 in bottom-up raw) = green, top row (y=1) = red
            for (0..w) |x| {
                const b = x * 4;
                dst.pix[b + 0] = 0;
                dst.pix[b + 1] = 255;
                dst.pix[b + 2] = 0;
                dst.pix[b + 3] = 255;
                const t = (w + x) * 4;
                dst.pix[t + 0] = 255;
                dst.pix[t + 1] = 0;
                dst.pix[t + 2] = 0;
                dst.pix[t + 3] = 255;
            }
        }
        fn rawIntoFn(ptr: *anyopaque, alloc: std.mem.Allocator, dst: *vision_mod.RgbaImage) device.CallError!void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            self.raw_calls += 1;
            try fillBottomUp(alloc, dst);
        }
        fn intoFn(ptr: *anyopaque, _: std.mem.Allocator, _: *vision_mod.RgbaImage) device.CallError!void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            self.into_calls += 1;
            return error.NotImplemented;
        }
        fn shotFn(ptr: *anyopaque, _: std.mem.Allocator) device.CallError!vision_mod.RgbaImage {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            self.own_calls += 1;
            return error.NotImplemented;
        }
        fn noopTap(_: *anyopaque, _: f64, _: f64) device.CallError!void {}
        fn noopSwipe(_: *anyopaque, _: f64, _: f64, _: f64, _: f64, _: i32) device.CallError!void {}
        fn noopKey(_: *anyopaque, _: i32) device.CallError!void {}
        fn noopText(_: *anyopaque, _: []const u8) device.CallError!void {}
        fn noopApp(_: *anyopaque, _: []const u8) device.CallError!void {}
    };

    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();
    var fake = RawFake{};
    var cap = vision_mod.RgbaImage{ .width = 0, .height = 0, .pix = &.{} };
    defer cap.deinit(testing.allocator);
    var fit = vision_mod.RgbaImage{ .width = 0, .height = 0, .pix = &.{} };
    defer fit.deinit(testing.allocator);

    const img1 = try eng.captureFrameInto(fake.asDevice(), &cap, &fit);
    try testing.expectEqual(@as(usize, 1), fake.raw_calls);
    try testing.expectEqual(@as(usize, 0), fake.into_calls);
    try testing.expectEqual(@as(usize, 0), fake.own_calls);
    // 翻转后顶行应为红 (255,0,0)，底行应为绿 (0,255,0)
    try testing.expectEqual(@as(u8, 255), img1.pix[0]);
    try testing.expectEqual(@as(u8, 0), img1.pix[1]);
    try testing.expectEqual(@as(u8, 0), img1.pix[16]);
    try testing.expectEqual(@as(u8, 255), img1.pix[17]);

    const cap_ptr = cap.pix.ptr;
    const fit_ptr = fit.pix.ptr;
    _ = try eng.captureFrameInto(fake.asDevice(), &cap, &fit);
    try testing.expectEqual(@as(usize, 2), fake.raw_calls);
    try testing.expectEqual(cap_ptr, cap.pix.ptr);
    try testing.expectEqual(fit_ptr, fit.pix.ptr);
}

test "statusJson 调用扩展回调时不持有 Engine.mutex" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();

    const Probe = struct {
        eng: *Engine,
        saw_unlocked: bool = false,
        fn write(ptr: *anyopaque, _: std.mem.Allocator, w: *std.Io.Writer) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ptr));
            if (self.eng.mutex.tryLock()) {
                self.saw_unlocked = true;
                self.eng.mutex.unlock(self.eng.io);
            }
            try w.writeAll("{\"ok\":true}");
        }
    };
    var probe = Probe{ .eng = &eng };
    eng.status_provider = .{ .ptr = &probe, .write = Probe.write };
    const json = try eng.statusJson(testing.allocator);
    defer testing.allocator.free(json);
    try testing.expect(probe.saw_unlocked);
    try testing.expect(std.mem.indexOf(u8, json, "\"state\":{\"ok\":true}") != null);
}

test "removeFrameConsumer 防下溢且 commitPreviewFrame 不覆盖已停止状态" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();

    eng.removeFrameConsumer();
    try testing.expectEqual(@as(u32, 0), eng.frame_consumers.load(.monotonic));
    eng.addFrameConsumer();
    eng.removeFrameConsumer();
    eng.removeFrameConsumer();
    try testing.expectEqual(@as(u32, 0), eng.frame_consumers.load(.monotonic));

    eng.mutex.lockUncancelable(testing.io);
    eng.running = false;
    eng.stage = "已停止";
    eng.mutex.unlock(testing.io);
    const jpg = try testing.allocator.dupe(u8, "\xFF\xD8ok");
    eng.commitPreviewFrame(jpg);
    eng.mutex.lockUncancelable(testing.io);
    const st = eng.stage;
    eng.mutex.unlock(testing.io);
    try testing.expectEqualStrings("已停止", st);

    eng.publishLog("info", "hello-log");
    const ev = (try eng.eventAfter(0, testing.allocator)).?;
    defer testing.allocator.free(ev.data);
    try testing.expect(std.mem.indexOf(u8, ev.data, "hello-log") != null);
}

test "setTaskProgress 使用通用格式并支持 Lifecycle.format_progress 覆写或抑制" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "test-fixtures/templates");
    defer eng.deinit();

    var dummy: u8 = 0;
    const Hooks = struct {
        fn fmt(_: *anyopaque, stage: []const u8, count: i64, buf: []u8) ?[]const u8 {
            if (std.mem.eql(u8, stage, "quiet")) return null;
            return std.fmt.bufPrint(buf, "{s} #{d}", .{ stage, count }) catch null;
        }
    };
    eng.lifecycle = .{ .ptr = &dummy, .format_progress = Hooks.fmt };

    eng.setTaskProgress("quiet", 3);
    try testing.expectEqual(@as(i64, 3), eng.turn);
    try testing.expectEqualStrings("quiet", eng.stage);

    eng.setTaskProgress("clear", 4);
    try testing.expectEqual(@as(i64, 4), eng.turn);
    try testing.expectEqualStrings("clear", eng.stage);

    var buf: [64]u8 = undefined;
    try testing.expect(Hooks.fmt(&dummy, "quiet", 3, &buf) == null);
    try testing.expectEqualStrings("clear #4", Hooks.fmt(&dummy, "clear", 4, &buf).?);
}
