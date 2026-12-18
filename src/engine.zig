//! 后端引擎：状态快照 + 设备连接（D1 ADB + D2 MuMu 高速通道）+ 预览帧缓存。
//!
//! /api/devices：MuMu 实例条目在前（mumu:<index>，高速通道）、ADB 设备在后；
//! connect：空 serial 自动选优先级最高的可用设备（运行中 MuMu > 就绪 ADB），
//! warmup 截图一帧定尺寸并编码 JPEG 缓存；GET /api/screenshot 在无任务运行时
//! 现抓一帧刷新缓存后返回（保证预览实时，任务循环落地后改为发缓存帧）。

const std = @import("std");
const api = @import("api.zig");
const device = @import("device.zig");
const device_adb = @import("device_adb.zig");
const device_mumu = @import("device_mumu.zig");
const jpeg_mod = @import("jpeg.zig");
const templates_mod = @import("templates.zig");
const tasks_mod = @import("core/tasks.zig");
const ocr_mod = @import("ocr.zig");
const ort_mod = @import("ort.zig");
const vision_mod = @import("vision.zig");
const opencv_shim = @import("opencv_shim.zig");
const core_context = @import("core/context.zig");
const task_farm = @import("core/task_farm.zig");
const task_interlude = @import("core/task_interlude.zig");
const task_mail = @import("core/task_mail.zig");
const task_scan = @import("core/task_scan.zig");
const task_enhance = @import("core/task_enhance.zig");
const task_bond_fill = @import("core/task_bond_fill.zig");
const task_lottery = @import("core/task_lottery.zig");
const task_infinity_pool = @import("core/task_infinity_pool.zig");
const task_misc = @import("core/task_misc.zig");
const task_daily = @import("core/task_daily.zig");
const task_login = @import("core/task_login.zig");
const task_story = @import("core/task_story.zig");
const navigate = @import("core/navigate.zig");
const interlude_strategy = @import("core/interlude_strategy.zig");
const formation_ui = @import("core/formation_ui.zig");
const formations_mod = @import("formations.zig");
const notify_mod = @import("notify.zig");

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

/// 任务执行批次元信息（供飞书每任务一张实时日志卡片取标题）。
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
    connected: bool = false,
    running: bool = false,
    device_obj: ?device.Device = null,
    adb_device: ?*device_adb.AdbDevice = null,
    mumu_device: ?*device_mumu.MuMuDevice = null,
    /// 已连接设备序列号（归 engine 持有，替换/断开时释放）。
    device: []const u8 = "",
    task_id: []const u8 = "",
    task_name: []const u8 = "",
    stage: []const u8 = "未连接",
    turn: i64 = 0,
    progress: []const u8 = "",
    /// 终端 HUD 探测缓存（-1=未知；apples 下标 0金 1银 2铜 3蓝 4彩）。
    ap_current: i64 = -1,
    ap_max: i64 = -1,
    master_level: i64 = -1,
    apples: [5]i64 = .{ -1, -1, -1, -1, -1 },
    hud_probe_running: std.atomic.Value(bool) = .init(false),
    /// 设备切换/任务启动期间阻止启动新的 HUD 探测（在途探测会持有设备指针与截图通道）。
    hud_probe_blocked: std.atomic.Value(bool) = .init(false),
    /// 引擎收尾中：不再启动新的 HUD 探测。
    engine_shutting_down: std.atomic.Value(bool) = .init(false),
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
    preview_thread: ?std.Thread = null,
    preview_shutdown: bool = false,
    preview_pending: ?vision_mod.RgbaImage = null,
    preview_spare: ?vision_mod.RgbaImage = null,
    last_error: []const u8 = "",

    /// 任务线程（当前仅 preview）。
    task_thread: ?std.Thread = null,
    stop_requested: std.atomic.Value(bool) = .init(false),
    /// 当前任务的取消令牌（startTask 复位、stopTask 置位；任务 Context 共享此令牌）。
    task_token: core_context.CancelToken = .{},

    /// farm 字符串选项（引擎持有：startTaskOpts 时复制替换，任务运行期稳定，deinit 释放）。
    farm_quest: []u8 = &.{},
    farm_chapter: []u8 = &.{},
    farm_skills: []u8 = &.{},
    farm_support: []u8 = &.{},
    farm_support_template: []u8 = &.{},
    farm_plan: []u8 = &.{},
    farm_preset: []u8 = &.{},
    farm_strategy: []u8 = &.{},
    farm_battle_profile: []u8 = &.{},
    farm_formation_mode: []u8 = &.{},
    farm_formation_id: []u8 = &.{},
    task_output: []u8 = &.{},
    task_inventory_scope: []u8 = &.{},
    task_inventory_equip_filter: []u8 = &.{},
    task_enhance_servant: []u8 = &.{},
    task_pkg: []u8 = &.{},
    task_config: []u8 = &.{},
    task_steps: []u8 = &.{},
    task_paid: bool = false,
    task_battle_times: i64 = 0,
    task_max_turn: i64 = 40,
    task_timeout_ms: i64 = 90_000,

    /// SSE 事件环形缓冲（最近 512 条，data 为整行 JSON 负荷）。
    events: std.ArrayList(StoredEvent) = .empty,
    /// 最近 UI 通道日志（最新 200 供隐藏后重新显示时拉取）。
    ui_logs: std.ArrayList(UiLogEntry) = .empty,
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
    /// 最近一次任务/编队感知到的己方编队画像（供续跑与跨关助战智能直选）。
    last_team: core_context.TeamProfile = .{},
    perf_counters: core_context.PerfCounters = .{},

    /// 通知中枢（由 main 注入；通知与命令层共享 Engine，但通知线程不跑任务）。
    notify_hub: ?*notify_mod.Hub = null,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, adb_path: []const u8, templates_dir: []const u8) Engine {
        var templates = templates_mod.TemplateStore.init(allocator, io, templates_dir);
        templates.region = "cn";
        return .{
            .allocator = allocator,
            .io = io,
            .adb_path = adb_path,
            .templates = templates,
        };
    }

    /// 设置模板回退目录（空串=清除）。
    pub fn setTemplatesFallback(self: *Engine, dir: []const u8) void {
        self.templates.setFallback(dir);
    }

    /// 释放引擎持有的设备与字符串（进程级单例可不调，测试须调）。
    pub fn deinit(self: *Engine) void {
        _ = self.engine_shutting_down.store(true, .release);
        self.stopTask();
        self.shutdownPreview();
        // 在途 HUD 探测线程持有设备指针；未等它退出就释放设备会 UAF（2026-12-17 实测退出时崩溃）。
        self.waitHudProbeIdle();
        if (self.adb_device) |d| d.deinit();
        if (self.mumu_device) |d| d.deinit();
        if (self.device.len > 0) self.allocator.free(self.device);
        if (self.latest_jpeg.len > 0) self.allocator.free(self.latest_jpeg);
        if (self.last_error.len > 0) self.allocator.free(self.last_error);
        for (self.events.items) |e| {
            if (e.data.len > 0) self.allocator.free(e.data);
        }
        self.events.deinit(self.allocator);
        for (self.ui_logs.items) |e| self.allocator.free(e.message);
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
        if (self.farm_quest.len > 0) self.allocator.free(self.farm_quest);
        if (self.farm_chapter.len > 0) self.allocator.free(self.farm_chapter);
        if (self.farm_skills.len > 0) self.allocator.free(self.farm_skills);
        if (self.farm_support.len > 0) self.allocator.free(self.farm_support);
        if (self.farm_support_template.len > 0) self.allocator.free(self.farm_support_template);
        if (self.farm_plan.len > 0) self.allocator.free(self.farm_plan);
        if (self.farm_preset.len > 0) self.allocator.free(self.farm_preset);
        if (self.farm_strategy.len > 0) self.allocator.free(self.farm_strategy);
        if (self.farm_battle_profile.len > 0) self.allocator.free(self.farm_battle_profile);
        if (self.farm_formation_mode.len > 0) self.allocator.free(self.farm_formation_mode);
        if (self.farm_formation_id.len > 0) self.allocator.free(self.farm_formation_id);
        if (self.task_output.len > 0) self.allocator.free(self.task_output);
        if (self.task_inventory_scope.len > 0) self.allocator.free(self.task_inventory_scope);
        if (self.task_inventory_equip_filter.len > 0) self.allocator.free(self.task_inventory_equip_filter);
        if (self.task_enhance_servant.len > 0) self.allocator.free(self.task_enhance_servant);
        if (self.task_pkg.len > 0) self.allocator.free(self.task_pkg);
        if (self.task_config.len > 0) self.allocator.free(self.task_config);
        if (self.task_steps.len > 0) self.allocator.free(self.task_steps);
        self.* = undefined;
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
    };

    /// 当前 OCR 接口（Phase 3 起任务层经 Context 使用）：懒加载代理，首次实际 OCR 才初始化。
    pub fn ocr(self: *Engine) ocr_mod.Ocr {
        return .{ .ptr = self, .vtable = &lazy_ocr_vtable };
    }

    /// 为一次任务执行构造 Context（设备/模板/OCR/日志/帧回调/取消令牌全注入）。
    /// 调用方（任务线程）负责 deinit；未连设备时 device 为 null（动作返回 DeviceUnavailable）。
    pub fn createContext(self: *Engine) core_context.Context {
        self.mutex.lockUncancelable(self.io);
        const dev: ?device.Device = self.device_obj;
        const init_team = self.last_team;
        self.mutex.unlock(self.io);
        return core_context.Context.init(.{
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
            .initial_team = init_team,
            .on_team_fn = teamAdapter,
            .on_team_ptr = self,
            .on_apple_fn = appleAdapter,
            .on_apple_ptr = self,
            .perf = &self.perf_counters,
        });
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

    fn appleAdapter(ptr: *anyopaque, kind: usize, count: i64) void {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        eng.setAppleCount(kind, count);
    }

    pub fn setAppleCount(self: *Engine, kind: usize, count: i64) void {
        if (kind >= self.apples.len) return;
        self.mutex.lockUncancelable(self.io);
        self.apples[kind] = count;
        self.mutex.unlock(self.io);
        self.publishStatus();
    }

    fn fractionAfter(text: []const u8, start: usize) ?struct { a: i64, b: i64, end: usize } {
        var i: usize = start;
        while (i < text.len) : (i += 1) {
            if (text[i] < '0' or text[i] > '9') continue;
            var a: i64 = 0;
            var da: usize = 0;
            while (i < text.len and text[i] >= '0' and text[i] <= '9' and da < 5) : (i += 1) {
                a = a * 10 + @as(i64, @intCast(text[i] - '0'));
                da += 1;
            }
            var j = i;
            while (j < text.len and text[j] == ' ') : (j += 1) {}
            if (j >= text.len or text[j] != '/') continue;
            j += 1;
            while (j < text.len and text[j] == ' ') : (j += 1) {}
            if (j >= text.len or text[j] < '0' or text[j] > '9') continue;
            var b: i64 = 0;
            var db: usize = 0;
            while (j < text.len and text[j] >= '0' and text[j] <= '9' and db < 4) : (j += 1) {
                b = b * 10 + @as(i64, @intCast(text[j] - '0'));
                db += 1;
            }
            if (da > 0 and db > 0) return .{ .a = a, .b = b, .end = j };
        }
        return null;
    }

    /// 体力分数解析（区域与口径借鉴达芬奇工房终端 HUD，MIT）：优先带标签的分数，
    /// 上限 20..400 过滤掉同条上的风暴罐分数（上限 <=9）。
    /// 无斜杠数字串拆分回退（如 OCR 把 21/140 粘成 22140）：收集标签后数字，
    /// 按 cur<=cap 与 cap 范围找拆分点，唯一解才采用。
    fn digitSplit(text: []const u8, start: usize, cap_min: i64, cap_max: i64) ?[2]i64 {
        var buf: [10]u8 = undefined;
        var n: usize = 0;
        var i: usize = start;
        while (i < text.len and n < buf.len) : (i += 1) {
            const c = text[i];
            if (c >= '0' and c <= '9') {
                buf[n] = c;
                n += 1;
            } else if (n > 0 and c >= 0x80) {
                break;
            }
        }
        if (n < 4) return null;
        var found: ?[2]i64 = null;
        var count: usize = 0;
        var split: usize = 1;
        while (split < n) : (split += 1) {
            var cur: i64 = 0;
            for (buf[0..split]) |c| cur = cur * 10 + @as(i64, @intCast(c - '0'));
            var cap: i64 = 0;
            for (buf[split..n]) |c| cap = cap * 10 + @as(i64, @intCast(c - '0'));
            if (cap < cap_min or cap > cap_max) continue;
            if (cur > cap) continue;
            found = .{ cur, cap };
            count += 1;
        }
        if (count == 1) return found;
        return null;
    }

    fn parseApFraction(text: []const u8) ?[2]i64 {
        const labels = [_][]const u8{ "行动力", "AP", "ap", "体力" };
        for (labels) |lab| {
            var from: usize = 0;
            while (std.mem.indexOf(u8, text[from..], lab)) |hit| {
                const at = from + hit + lab.len;
                if (fractionAfter(text, at)) |f| {
                    if (f.b >= 20 and f.b <= 400) return .{ f.a, f.b };
                }
                from = at;
            }
        }
        var from: usize = 0;
        while (fractionAfter(text, from)) |f| {
            if (f.b >= 20 and f.b <= 400) return .{ f.a, f.b };
            from = f.end;
        }
        for ([_][]const u8{ "行动力", "AP", "ap", "体力" }) |lab| {
            var f2: usize = 0;
            while (std.mem.indexOf(u8, text[f2..], lab)) |hit| {
                const at = f2 + hit + lab.len;
                if (digitSplit(text, at, 20, 400)) |f| return f;
                f2 = at;
            }
        }
        return null;
    }

    fn levelFractionOk(f: [2]i64) bool {
        return f[1] >= 100 and f[1] <= 300 and f[0] >= 1 and f[0] <= f[1];
    }

    fn parseLevelFraction(text: []const u8) ?[2]i64 {
        const labels = [_][]const u8{ "等级", "Lv", "LV" };
        for (labels) |lab| {
            var from: usize = 0;
            while (std.mem.indexOf(u8, text[from..], lab)) |hit| {
                const at = from + hit + lab.len;
                if (fractionAfter(text, at)) |f| {
                    const pair = [2]i64{ f.a, f.b };
                    if (levelFractionOk(pair)) return pair;
                }
                from = at;
            }
        }
        var from: usize = 0;
        while (fractionAfter(text, from)) |f| {
            const pair = [2]i64{ f.a, f.b };
            if (levelFractionOk(pair)) return pair;
            from = f.end;
        }
        for ([_][]const u8{ "等级", "Lv", "LV" }) |lab| {
            var f2: usize = 0;
            while (std.mem.indexOf(u8, text[f2..], lab)) |hit| {
                const at = f2 + hit + lab.len;
                if (digitSplit(text, at, 100, 300)) |f| {
                    if (f[0] >= 1) return f;
                }
                f2 = at;
            }
        }
        return null;
    }

    fn ocrUpscaled(ctx: *core_context.Context, frame: *const vision_mod.RgbaImage, r: vision_mod.Rect, scale: u32) ?[]const u8 {
        const alloc = ctx.deps.allocator;
        const verbose = ctx.recogLogEnabled();
        var cropped = vision_mod.crop(alloc, frame, r) catch |e| {
            if (verbose) {
                var bbuf: [128]u8 = undefined;
                const m = std.fmt.bufPrint(&bbuf, "HUD crop fail {s}", .{@errorName(e)}) catch "HUD crop fail";
                ctx.log("debug", m);
            }
            return null;
        };
        defer cropped.deinit(alloc);
        const shim_api = opencv_shim.load(ctx.deps.io, alloc, null) catch |e| {
            if (verbose) {
                var bbuf: [128]u8 = undefined;
                const m = std.fmt.bufPrint(&bbuf, "HUD shim load fail {s}", .{@errorName(e)}) catch "HUD shim load fail";
                ctx.log("debug", m);
            }
            return null;
        };
        var big = vision_mod.RgbaImage{ .width = 0, .height = 0, .pix = &.{} };
        opencv_shim.resizeRgbaInto(shim_api, alloc, &cropped, cropped.width * scale, cropped.height * scale, &big) catch |e| {
            if (verbose) {
                var bbuf: [128]u8 = undefined;
                const m = std.fmt.bufPrint(&bbuf, "HUD resize fail {s}", .{@errorName(e)}) catch "HUD resize fail";
                ctx.log("debug", m);
            }
            return null;
        };
        defer big.deinit(alloc);
        const ocr_iface = ctx.deps.ocr orelse {
            if (verbose) ctx.log("debug", "HUD ocr unavailable");
            return null;
        };
        const res = ocr_iface.text(alloc, &big, .{ .x = 0, .y = 0, .w = @intCast(big.width), .h = @intCast(big.height) }) catch |e| {
            if (verbose) {
                var bbuf: [128]u8 = undefined;
                const m = std.fmt.bufPrint(&bbuf, "HUD ocr fail {s}", .{@errorName(e)}) catch "HUD ocr fail";
                ctx.log("debug", m);
            }
            return null;
        };
        return res.text;
    }
    fn logHudDebug(self: *Engine, tag: []const u8, txt: []const u8) void {
        if (std.fmt.allocPrint(self.allocator, "{s}: {s}", .{ tag, txt })) |m| {
            defer self.allocator.free(m);
            self.publishTechLog("debug", m);
        } else |_| {}
    }

    /// 终端 HUD 探测：左下角体力条读「当前/上限」、上方读御主等级分数（区域按达芬奇工房
    /// cn_terminal_hud 比例换算并收窄至体力段；小字区域裁剪后放大再 OCR，达芬奇同法）。
    /// 仅当读到合法分数才更新缓存（fail-closed）。
    /// 等待在途 HUD 探测线程收尾（设备切换/任务启动/引擎释放前调用，防探测线程使用已释放的旧设备指针）。
    fn waitHudProbeIdle(self: *Engine) void {
        var waited_ms: usize = 0;
        while (self.hud_probe_running.load(.acquire)) {
            if (waited_ms >= 30_000) break;
            self.io.sleep(.fromMilliseconds(50), .awake) catch break;
            waited_ms += 50;
        }
    }

    /// 手动/前端主动探测：保留 3 轮补缺重试。
    pub fn probeTerminalHud(self: *Engine) void {
        self.probeTerminalHudRounds(3);
    }

    fn probeTerminalHudRounds(self: *Engine, max_rounds: usize) void {
        {
            self.mutex.lockUncancelable(self.io);
            const has_dev = self.device_obj != null;
            self.mutex.unlock(self.io);
            if (!has_dev) return;
        }
        var ctx = self.createContext();
        defer ctx.deinit();
        const verbose = ctx.recogLogEnabled();
        ctx.log("debug", "HUD probe start");
        var frame = ctx.refresh() catch |e| {
            var bbuf: [128]u8 = undefined;
            const m = std.fmt.bufPrint(&bbuf, "HUD refresh fail {s}", .{@errorName(e)}) catch "HUD refresh fail";
            ctx.log("debug", m);
            return;
        };
        var ap_cur: i64 = -1;
        var ap_max: i64 = -1;
        var lvl: i64 = -1;
        // 小字 OCR 单次检测有波动：手动探测可多轮补缺（每轮重取帧，只重试未命中的那段）；
        // 自动探测（连接/任务结束）只跑 1 轮，避免非终端页重复 24 次无效 OCR。
        var round: usize = 0;
        while (round < max_rounds and (ap_cur < 0 or lvl < 0)) : (round += 1) {
            {
                // 任务已启动则立即放弃本轮探测，避免与任务线程并发抓帧互踩。
                self.mutex.lockUncancelable(self.io);
                const busy = self.task_id.len > 0;
                self.mutex.unlock(self.io);
                if (busy) return;
            }
            if (round > 0) frame = ctx.refresh() catch break;
            if (ap_cur < 0) {
                const bar_rects = [_]struct { r: vision_mod.Rect, scale: u32 }{
                    .{ .r = .{ .x = 88, .y = 648, .w = 262, .h = 44 }, .scale = 3 },
                    .{ .r = .{ .x = 88, .y = 648, .w = 262, .h = 44 }, .scale = 2 },
                    .{ .r = .{ .x = 88, .y = 648, .w = 262, .h = 44 }, .scale = 4 },
                    .{ .r = .{ .x = 166, .y = 644, .w = 256, .h = 54 }, .scale = 1 },
                };
                for (bar_rects) |att| {
                    if (ap_cur >= 0) break;
                    const txt: ?[]const u8 = if (att.scale == 1)
                        (ctx.ocrText(att.r) catch null)
                    else
                        ocrUpscaled(&ctx, frame, att.r, att.scale);
                    if (txt) |t| {
                        defer ctx.deps.allocator.free(t);
                        if (parseApFraction(t)) |f| {
                            ap_cur = f[0];
                            ap_max = f[1];
                        } else if (verbose) {
                            self.logHudDebug("HUD bar ocr 未解析", t);
                        }
                    }
                }
            }            if (lvl < 0) {
                const lvl_rects = [_]struct { r: vision_mod.Rect, scale: u32 }{
                    .{ .r = .{ .x = 205, .y = 601, .w = 192, .h = 49 }, .scale = 1 },
                    .{ .r = .{ .x = 140, .y = 602, .w = 190, .h = 44 }, .scale = 2 },
                    .{ .r = .{ .x = 120, .y = 595, .w = 230, .h = 56 }, .scale = 3 },
                    .{ .r = .{ .x = 80, .y = 590, .w = 340, .h = 110 }, .scale = 2 },
                };
                for (lvl_rects) |att| {
                    if (lvl >= 0) break;
                    const txt: ?[]const u8 = if (att.scale == 1)
                        (ctx.ocrText(att.r) catch null)
                    else
                        ocrUpscaled(&ctx, frame, att.r, att.scale);
                    if (txt) |t| {
                        defer ctx.deps.allocator.free(t);
                        if (parseLevelFraction(t)) |f| {
                            lvl = f[0];
                        } else if (verbose) {
                            self.logHudDebug("HUD level ocr 未解析", t);
                        }
                    }
                }
            }
        }        if (ap_cur < 0 and lvl < 0) return;
        {
            self.mutex.lockUncancelable(self.io);
            if (ap_cur >= 0) {
                self.ap_current = ap_cur;
                self.ap_max = ap_max;
            }
            if (lvl >= 0) self.master_level = lvl;
            self.mutex.unlock(self.io);
        }
        if (ap_cur >= 0) {
            if (std.fmt.allocPrint(self.allocator, "终端体力 AP {d}/{d}", .{ ap_cur, ap_max })) |m| {
                defer self.allocator.free(m);
                self.publishLog("info", m);
            } else |_| {}
        }
        if (lvl >= 0) {
            if (std.fmt.allocPrint(self.allocator, "御主等级 {d}", .{lvl})) |m| {
                defer self.allocator.free(m);
                self.publishLog("info", m);
            } else |_| {}
        }
        self.publishStatus();
    }

    fn spawnHudProbe(self: *Engine) void {
        if (self.engine_shutting_down.load(.acquire) or self.hud_probe_blocked.load(.acquire)) return;
        // 任务运行中不启动 HUD 探测：探测线程与任务线程并发抓帧/OCR 会互相踩共享帧缓冲。
        self.mutex.lockUncancelable(self.io);
        const busy = self.task_id.len > 0 or self.running;
        self.mutex.unlock(self.io);
        if (busy) return;
        if (self.hud_probe_running.swap(true, .acq_rel)) return;
        const th = std.Thread.spawn(worker_spawn, probeHudThread, .{self}) catch {
            _ = self.hud_probe_running.store(false, .release);
            return;
        };
        th.detach();
    }

    fn probeHudThread(self: *Engine) void {
        defer _ = self.hud_probe_running.store(false, .release);
        self.probeTerminalHudRounds(1);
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

    fn previewBufferLocked(self: *Engine, need: usize) ?*vision_mod.RgbaImage {
        if (self.preview_pending == null) {
            if (self.preview_spare) |sp| {
                self.preview_pending = sp;
                self.preview_spare = null;
            }
        }
        var p: *vision_mod.RgbaImage = undefined;
        if (self.preview_pending) |*existing| {
            p = existing;
        } else {
            const fresh = self.allocator.alloc(u8, need) catch return null;
            self.preview_pending = .{ .width = 0, .height = 0, .pix = fresh };
            p = &self.preview_pending.?;
        }
        if (p.pix.len != need) {
            const fresh = self.allocator.alloc(u8, need) catch return null;
            if (p.pix.len > 0) self.allocator.free(p.pix);
            p.pix = fresh;
        }
        return p;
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
        const dst = self.previewBufferLocked(need) orelse {
            self.preview_mutex.unlock(self.io);
            return;
        };
        dst.width = img.width;
        dst.height = img.height;
        @memcpy(dst.pix[0..need], img.pix[0..need]);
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
            if (self.preview_spare == null) {
                self.preview_spare = job;
            } else if (job.pix.len > 0) {
                self.allocator.free(job.pix);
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

    fn shutdownPreview(self: *Engine) void {
        self.preview_mutex.lockUncancelable(self.io);
        self.preview_shutdown = true;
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
            self.stage = "运行中";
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

    fn teamAdapter(ptr: *anyopaque, profile: *const core_context.TeamProfile) void {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        eng.mutex.lockUncancelable(eng.io);
        defer eng.mutex.unlock(eng.io);
        eng.last_team = profile.*;
    }

    /// 实时画面观看者订阅/退订；0→1 时重置到期时间，让首帧尽快到达。
    pub fn addFrameConsumer(self: *Engine) void {
        const prev = self.frame_consumers.fetchAdd(1, .monotonic);
        if (prev == 0) self.last_task_frame_ms.store(0, .monotonic);
    }

    pub fn removeFrameConsumer(self: *Engine) void {
        _ = self.frame_consumers.fetchSub(1, .monotonic);
    }

    /// 设置实时画面预览间隔（ms，限制 500..60000，默认 5000）。
    pub fn setPreviewIntervalMs(self: *Engine, ms: u64) void {
        const clamped = @min(@max(ms, 500), 60_000);
        _ = self.preview_interval_ms.swap(clamped, .monotonic);
        self.last_task_frame_ms.store(0, .monotonic);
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
    pub fn takePerf(self: *Engine) core_context.PerfSnapshot {
        return self.perf_counters.take();
    }

    /// 当前/最近任务执行批次 id（供 MCP run_id 与飞书日志卡片复用）。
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
            .ap_current = self.ap_current,
            .ap_max = self.ap_max,
            .master_level = self.master_level,
            .apples_gold = self.apples[0],
            .apples_silver = self.apples[1],
            .apples_copper = self.apples[2],
            .apples_blue = self.apples[3],
        };
    }

    /// 生成 GET /api/status 的 JSON 响应体（调用方负责 free）。
    pub fn statusJson(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        var aw = std.Io.Writer.Allocating.init(alloc);
        errdefer aw.deinit();
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);

        var buf: [32]u8 = undefined;
        const now = formatRfc3339(&buf, epochSeconds(self));
        const w = &aw.writer;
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
try w.print("\",\"ap_current\":{d},\"ap_max\":{d},\"master_level\":{d},\"apples_gold\":{d},\"apples_silver\":{d},\"apples_copper\":{d},\"apples_blue\":{d}", .{ self.ap_current, self.ap_max, self.master_level, self.apples[0], self.apples[1], self.apples[2], self.apples[3] });
        try w.writeAll(",\"updated_at\":\"");
        try w.writeAll(now);
        try w.writeAll("\"}");
        return aw.toOwnedSlice();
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
        while (self.events.items.len > max_events) {
            const old = self.events.orderedRemove(0);
            self.allocator.free(old.data);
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
        while (self.ui_logs.items.len > max_ui_logs) {
            const old = self.ui_logs.orderedRemove(0);
            self.allocator.free(old.message);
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
        if (std.mem.eql(u8, level, "error")) self.notifyEvent(.failure, message);
        if (std.mem.indexOf(u8, message, "AP") != null or std.mem.indexOf(u8, message, "体力") != null) {
            self.notifyEvent(.ap, message);
        }

        var aw = std.Io.Writer.Allocating.init(self.allocator);
        errdefer aw.deinit();
        const w = &aw.writer;
        w.writeAll("{\"kind\":\"log\",\"time\":\"") catch return;
        w.writeAll(now) catch return;
        w.writeAll("\",\"level\":\"") catch return;
        api.writeJsonStringContent(w, level) catch return;
        w.writeAll("\",\"message\":\"") catch return;
        api.writeJsonStringContent(w, message) catch return;
        w.writeAll("\"}") catch return;
        const data = aw.toOwnedSlice() catch return;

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
        const total = self.ui_logs.items.len;
        const n = @min(total, limit);
        for (self.ui_logs.items[total - n ..], 0..) |e, i| {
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
        var start: usize = 0;
        while (start < self.ui_logs.items.len and self.ui_logs.items[start].id <= cursor) : (start += 1) {}
        const avail = self.ui_logs.items.len - start;
        const take = @min(avail, max);
        if (take == 0) return out.toOwnedSlice(alloc);
        for (self.ui_logs.items[start + avail - take ..]) |e| {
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
    fn notifyEvent(self: *Engine, kind: notify_mod.EventKind, text: []const u8) void {
        const hub = self.notify_hub orelse return;
        var buf: [32]u8 = undefined;
        hub.publish(.{
            .kind = kind,
            .title = if (self.task_name.len > 0) self.task_name else "fgo-next",
            .text = text,
            .time = self.nowRfc(&buf),
        });
    }

    fn eventAfterLocked(self: *Engine, cursor: u64, alloc: std.mem.Allocator) !?EventCopy {
        for (self.events.items) |e| {
            if (e.id > cursor) {
                return .{ .id = e.id, .event = e.event, .data = try alloc.dupe(u8, e.data) };
            }
        }
        return null;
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
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (try self.eventAfterLocked(cursor, alloc)) |ev| return ev;
        if (timeout_ms == 0) return null;
        const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(@intCast(timeout_ms)), .clock = .awake } };
        self.event_cond.waitTimeout(self.io, &self.mutex, timeout) catch |err| switch (err) {
            error.Timeout => {},
            else => return err,
        };
        return self.eventAfterLocked(cursor, alloc);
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
        if (self.events.items.len == 0) return self.next_event_id;
        return self.events.items[0].id;
    }

    /// POST /api/admin/reload：清空模板缓存并重数目录，返回文件数。
    pub fn reloadTemplates(self: *Engine) !usize {
        return self.templates.reload();
    }

    /// 校验并重载特殊关卡攻略库 JSON（支持自定义路径或自动探测 tables/quest_strategies.json）。
    pub fn reloadStrategies(self: *Engine, custom_path: []const u8) !usize {
        var loaded = try interlude_strategy.loadBest(self.allocator, self.io, custom_path, self.templates.dir);
        defer loaded.deinit();
        var buf: [256]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "关卡攻略 JSON 重载校验通过: {d} 条 ({s})", .{ loaded.rules.len, loaded.source_path }) catch "关卡攻略 JSON 重载校验通过";
        self.publishLog("info", msg);
        return loaded.rules.len;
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
        const extras_ok: bool = if (mumu_paths) |*p| device_mumu.managerSupportsExtrasInput(self.allocator, self.io, p.manager_exe) else false;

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
        if (self.hud_probe_blocked.swap(true, .acq_rel)) {
            self.setLastErrorCopy("正在进行设备切换或任务启动，稍后再试");
            return error.DeviceUnavailable;
        }
        errdefer _ = self.hud_probe_blocked.store(false, .release);
        self.waitHudProbeIdle();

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
                self.setLastErrorCopy("未找到 MuMu 安装（可设置环境变量 FGO_MUMU_PATH 指向安装目录）");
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

        var img = dev_obj.screenshot(self.allocator) catch |err| {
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
        defer img.deinit(self.allocator);

        const jpg = jpeg_mod.encodeJpeg(self.allocator, &img, self.jpeg_quality) catch |err| {
            self.setLastErrorCopy("预览帧编码失败");
            return err;
        };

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
        self.latest_frame_ms = @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .awake).toNanoseconds(), 1_000_000));
        self.connected = true;
        self.stage = "已连接";
        self.frame_seq += 1;
        // 切换设备/账号后重置战斗菜单校验标记，确保新设备首战自动核对加速配置。
        self.last_team.battle_settings_ok = false;
        committed = true;
        self.mutex.unlock(self.io);

        if (old_adb) |o| o.deinit();
        if (old_mumu) |o| o.deinit();
        if (old_serial.len > 0) self.allocator.free(old_serial);
        if (old_jpeg.len > 0) self.allocator.free(old_jpeg);

        _ = self.hud_probe_blocked.store(false, .release);
        std.debug.print("[info] 已连接设备 {s} ({d}x{d})\n", .{ serial, img.width, img.height });
        self.spawnHudProbe();
    }

    // ------------------------------------------------------------ 任务循环

    /// GET /api/tasks：注册表全量定义（core/tasks.zig）。
    pub fn tasksJson(self: *Engine, alloc: std.mem.Allocator) ![]u8 {
        _ = self; // 注册表为静态数据，无需实例状态
        var aw = std.Io.Writer.Allocating.init(alloc);
        errdefer aw.deinit();
        try tasks_mod.writeAllJson(&aw.writer);
        return aw.toOwnedSlice();
    }

    /// 启动任务（兼容入口：无 farm 选项）。
    pub fn startTask(self: *Engine, task_id: []const u8, interval_ms: i64) device.CallError!void {
        try self.startTaskOpts(task_id, interval_ms, .{});
    }

    /// 启动任务（注册表分发；preview 与 farm（Phase 3）已接真循环，其余为骨架桩）。
    /// 未连设备时先自动连接。
    pub fn startTaskOpts(self: *Engine, task_id: []const u8, interval_ms: i64, farm: task_farm.FarmOptions) device.CallError!void {
        const def = tasks_mod.find(task_id) orelse {
            const msg = std.fmt.allocPrint(self.allocator, "未知任务: {s}", .{task_id}) catch {
                self.setLastErrorCopy("未知任务");
                return error.DeviceUnavailable;
            };
            self.setLastErrorOwned(msg);
            return error.DeviceUnavailable;
        };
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

        // 任务启动前预热常用模板（ok-ww warm_up 思路，共享 TemplateStore 只解码一次）。
        const preload_names = [_][]const u8{
            "attack",        "menu",         "summon/back", "battle/speed_2",
            "battle/menu_btn", "still",      "support",     "weak",
            "resist",        "arts",         "quick",       "buster",
        };
        for (preload_names) |nm| {
            _ = self.templates.load(nm) catch continue;
        }

        // 等在途 HUD 探测退出再启动任务线程，避免两者并发抓帧/共用设备（探测线程可能仍持旧设备指针）。
        if (self.hud_probe_blocked.swap(true, .acq_rel)) {
            self.setLastErrorCopy("正在进行设备切换，稍后再启动任务");
            return error.DeviceUnavailable;
        }
        errdefer _ = self.hud_probe_blocked.store(false, .release);
        self.waitHudProbeIdle();

        self.perf_counters = .{};
        self.mutex.lockUncancelable(self.io);
        self.running = true;
        self.task_id = def.def.id;
        self.task_name = def.def.name;
        self.task_run_id += 1;
        self.recordTaskRunLocked(self.task_run_id, def.def.name);
        self.stage = "启动中";
        self.stop_requested.store(false, .release);
        self.task_token.reset(self.io);
        self.mutex.unlock(self.io);

        self.publishStatus();
        if (std.fmt.allocPrint(self.allocator, "开始任务 {s}", .{def.def.name})) |m| {
            defer self.allocator.free(m);
            self.publishLog("info", m);
            self.notifyEvent(.start, m);
        } else |_| {}

        // farm/interlude/story 字符串选项转入引擎持有（任务线程异步，调用方缓冲不得悬垂）。
        var farm_opts = farm;
        if (std.mem.eql(u8, def.def.id, "farm") or
            std.mem.eql(u8, def.def.id, "interlude") or
            std.mem.eql(u8, def.def.id, "story-push") or
            std.mem.eql(u8, def.def.id, "free-quest"))
        {
            farm_opts.quest = self.replaceOwned(&self.farm_quest, farm.quest);
            farm_opts.chapter = self.replaceOwned(&self.farm_chapter, farm.chapter);
            farm_opts.strategy = self.replaceOwned(&self.farm_strategy, if (farm.strategy.len > 0) farm.strategy else "auto");
            farm_opts.skills_json = self.replaceOwned(&self.farm_skills, farm.skills_json);
            farm_opts.support_json = self.replaceOwned(&self.farm_support, farm.support_json);
            farm_opts.support_template = self.replaceOwned(&self.farm_support_template, farm.support_template);
            farm_opts.plan_file = self.replaceOwned(&self.farm_plan, farm.plan_file);
            farm_opts.preset = self.replaceOwned(&self.farm_preset, farm.preset);
            farm_opts.config = self.replaceOwned(&self.task_config, farm.config);
            farm_opts.battle_profile = self.replaceOwned(&self.farm_battle_profile, if (farm.battle_profile.len > 0) farm.battle_profile else "fast");
            farm_opts.formation_mode = self.replaceOwned(&self.farm_formation_mode, farm.formation_mode);
            farm_opts.formation_id = self.replaceOwned(&self.farm_formation_id, farm.formation_id);
        } else if (std.mem.eql(u8, def.def.id, "map-nav")) {
            // 地图导航目标：chapter/quest 两条字符串都要活到任务线程结束。
            farm_opts.chapter = self.replaceOwned(&self.farm_chapter, farm.chapter);
            farm_opts.quest = self.replaceOwned(&self.farm_quest, farm.quest);
        }
        // 通用小任务选项。
        if (std.mem.eql(u8, def.def.id, "screenshot") or std.mem.eql(u8, def.def.id, "inventory-scan") or
            std.mem.eql(u8, def.def.id, "roster-scan") or std.mem.eql(u8, def.def.id, "bond-fill"))
        {
            farm_opts.output = self.replaceOwned(&self.task_output, farm.output);
            farm_opts.inventory_scope = self.replaceOwned(&self.task_inventory_scope, farm.inventory_scope);
            farm_opts.inventory_equip_filter = self.replaceOwned(&self.task_inventory_equip_filter, farm.inventory_equip_filter);
        } else if (std.mem.eql(u8, def.def.id, "enhance") or std.mem.eql(u8, def.def.id, "skill-up") or std.mem.eql(u8, def.def.id, "append-skill")) {
            // 三个强化任务共用 servant_id：必须拷贝持有，否则 MCP/HTTP 调用方的借用字符串释放后变乱码（2026-12-17 实测）。
            farm_opts.enhance_servant_id = self.replaceOwned(&self.task_enhance_servant, farm.enhance_servant_id);
        } else if (std.mem.eql(u8, def.def.id, "close-game")) {
            farm_opts.pkg = self.replaceOwned(&self.task_pkg, farm.pkg);
        } else if (std.mem.eql(u8, def.def.id, "daily")) {
            farm_opts.config = self.replaceOwned(&self.task_config, farm.config);
            farm_opts.steps = self.replaceOwned(&self.task_steps, farm.steps);
            farm_opts.paid_story = farm.paid_story;
            farm_opts.battle_times = farm.battle_times;
            farm_opts.max_turn = farm.max_turn;
            farm_opts.timeout_ms = farm.timeout_ms;
            farm_opts.pkg = self.replaceOwned(&self.task_pkg, farm.pkg);
            farm_opts.formation_mode = self.replaceOwned(&self.farm_formation_mode, farm.formation_mode);
            farm_opts.formation_id = self.replaceOwned(&self.farm_formation_id, farm.formation_id);
        } else if (std.mem.eql(u8, def.def.id, "login")) {
            farm_opts.pkg = self.replaceOwned(&self.task_pkg, farm.pkg);
            farm_opts.timeout_ms = farm.timeout_ms;
        }

        const th = (if (std.mem.eql(u8, def.def.id, "preview"))
            std.Thread.spawn(worker_spawn, previewLoop, .{ self, interval_ms })
        else if (std.mem.eql(u8, def.def.id, "farm"))
            std.Thread.spawn(worker_spawn, farmLoop, .{ self, farm_opts })
        else if (std.mem.eql(u8, def.def.id, "interlude"))
            std.Thread.spawn(worker_spawn, interludeLoop, .{ self, farm_opts })
        else if (std.mem.eql(u8, def.def.id, "story-push"))
            std.Thread.spawn(worker_spawn, storyLoop, .{ self, farm_opts, task_story.Mode.story_push })
        else if (std.mem.eql(u8, def.def.id, "free-quest"))
            std.Thread.spawn(worker_spawn, storyLoop, .{ self, farm_opts, task_story.Mode.free_quest })
        else if (std.mem.eql(u8, def.def.id, "map-nav"))
            std.Thread.spawn(worker_spawn, mapNavLoop, .{ self, farm_opts })
        else if (std.mem.eql(u8, def.def.id, "mail"))
            std.Thread.spawn(worker_spawn, mailLoop, .{ self, farm_opts })
        else if (std.mem.eql(u8, def.def.id, "lottery"))
            std.Thread.spawn(worker_spawn, lotteryLoop, .{ self, farm_opts })
        else if (std.mem.eql(u8, def.def.id, "infinity-pool"))
            std.Thread.spawn(worker_spawn, infinityPoolLoop, .{ self, farm_opts })
        else if (std.mem.eql(u8, def.def.id, "inventory-scan"))
            std.Thread.spawn(worker_spawn, inventoryScanLoop, .{ self, farm_opts })
        else if (std.mem.eql(u8, def.def.id, "roster-scan"))
            std.Thread.spawn(worker_spawn, rosterScanLoop, .{ self, farm_opts })
        else if (std.mem.eql(u8, def.def.id, "enhance"))
            std.Thread.spawn(worker_spawn, enhanceLoop, .{ self, farm_opts, task_enhance.Mode.enhance })
        else if (std.mem.eql(u8, def.def.id, "skill-up"))
            std.Thread.spawn(worker_spawn, enhanceLoop, .{ self, farm_opts, task_enhance.Mode.skill_up })
        else if (std.mem.eql(u8, def.def.id, "append-skill"))
            std.Thread.spawn(worker_spawn, enhanceLoop, .{ self, farm_opts, task_enhance.Mode.append_skill })
        else if (std.mem.eql(u8, def.def.id, "bond-fill"))
            std.Thread.spawn(worker_spawn, bondFillLoop, .{ self, farm_opts })
        else if (std.mem.eql(u8, def.def.id, "formation-import"))
            std.Thread.spawn(worker_spawn, formationImportLoop, .{ self })
        else if (std.mem.eql(u8, def.def.id, "daily"))
            std.Thread.spawn(worker_spawn, dailyLoop, .{ self, farm_opts })
        else if (std.mem.eql(u8, def.def.id, "login"))
            std.Thread.spawn(worker_spawn, loginLoop, .{ self, farm_opts.pkg, farm_opts.timeout_ms })
        else if (std.mem.eql(u8, def.def.id, "daily-fp") or
            std.mem.eql(u8, def.def.id, "daily-story") or
            std.mem.eql(u8, def.def.id, "daily-permanent") or
            std.mem.eql(u8, def.def.id, "fp") or
            std.mem.eql(u8, def.def.id, "talisman"))
            std.Thread.spawn(worker_spawn, dailyTaskLoop, .{ self, def.def.id })
        else if (std.mem.eql(u8, def.def.id, "screenshot"))
            std.Thread.spawn(worker_spawn, screenshotLoop, .{ self, farm_opts.output })
        else if (std.mem.eql(u8, def.def.id, "close-game"))
            std.Thread.spawn(worker_spawn, closeGameLoop, .{ self, farm_opts.pkg })
        else
            std.Thread.spawn(worker_spawn, stubLoop, .{ self, def })) catch {
            self.mutex.lockUncancelable(self.io);
            self.running = false;
            self.task_id = "";
            self.task_name = "";
            self.stage = "已停止";
            self.mutex.unlock(self.io);
            self.setLastErrorCopy("启动任务线程失败");
            self.publishStatus();
            return error.DeviceUnavailable;
        };
        self.mutex.lockUncancelable(self.io);
        self.task_thread = th;
        self.mutex.unlock(self.io);
        _ = self.hud_probe_blocked.store(false, .release);
    }

    /// 停止当前任务并等线程退出（无任务时无操作）。
    pub fn stopTask(self: *Engine) void {
        self.stop_requested.store(true, .release);
        self.task_token.cancel(self.io);
        const th = blk: {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            const t = self.task_thread;
            self.task_thread = null;
            break :blk t;
        };
        if (th) |t| t.join();
    }

    fn replaceOwned(self: *Engine, slot: *[]u8, src: []const u8) []const u8 {
        if (slot.*.len > 0) self.allocator.free(slot.*);
        const dup = self.allocator.dupe(u8, src) catch {
            slot.* = &.{};
            return "";
        };
        slot.* = dup;
        return dup;
    }

    fn farmProgressSet(ptr: *anyopaque, stage: []const u8, turn_count: i64) void {
        const eng: *Engine = @ptrCast(@alignCast(ptr));
        eng.mutex.lockUncancelable(eng.io);
        eng.stage = stage;
        eng.turn = turn_count;
        eng.mutex.unlock(eng.io);
        eng.publishStatus();
        // 0 计数只是阶段切换（如进战瞬间的“战斗中”），不推飞书，避免刷出“第 0 回合”。
        if (turn_count <= 0) return;
        // “战斗中”的逐回合更新只刷新状态/SSE；飞书进度按里程碑推送（结算、完成数），
        // 否则 60s 合并窗口会被开战消息占掉，真正的“结算中 · 第 N 回合”永远被丢弃。
        if (std.mem.eql(u8, stage, "战斗中")) return;
        const is_turn_stage = std.mem.eql(u8, stage, "结算中");
        const msg = if (is_turn_stage)
            std.fmt.allocPrint(eng.allocator, "{s} · 第 {d} 回合", .{ stage, turn_count })
        else
            std.fmt.allocPrint(eng.allocator, "{s} · {d}", .{ stage, turn_count });
        if (msg) |m| {
            defer eng.allocator.free(m);
            eng.notifyEvent(.progress, m);
        } else |_| {}
    }

    /// farm 任务体：构造 Context 后进 task_farm 主循环（Phase 3 切片 4）。
    fn farmLoop(self: *Engine, opts: task_farm.FarmOptions) void {
        defer finishTask(self, "自动刷本");
        var ctx = self.createContext();
        defer ctx.deinit();
        task_farm.run(&ctx, opts, .{ .ptr = self, .set = farmProgressSet });
    }

    /// 自动幕间副本任务体（Phase 4）：列表逐行识别 + 战斗复用 farm 单场环。
    fn interludeLoop(self: *Engine, opts: task_farm.FarmOptions) void {
        defer finishTask(self, "自动幕间副本");
        var ctx = self.createContext();
        defer ctx.deinit();
        if (!task_interlude.run(&ctx, opts, .{ .ptr = self, .set = farmProgressSet })) {
            self.publishLog("error", "自动幕间副本未完成（见上条日志，现场已保留）");
        }
    }

    /// 剧情推进任务体（第一步）：当前 0 AP 列表逐关推进，战斗复用 farm 单场环。
    fn storyLoop(self: *Engine, opts: task_farm.FarmOptions, mode: task_story.Mode) void {
        const name = if (mode == .story_push) "自动推主线" else "自动清free本";
        defer finishTask(self, name);
        var ctx = self.createContext();
        defer ctx.deinit();
        if (!task_story.run(&ctx, opts, .{ .ptr = self, .set = farmProgressSet }, mode)) {
            self.publishLog("error", "剧情推进未完成（已 fail-closed 保留现场）");
        }
    }

    /// 地图导航任务体（第二步）：chapter/quest 走数据驱动选关，空目标保留旧路径。
    fn mapNavLoop(self: *Engine, opts: task_farm.FarmOptions) void {
        defer finishTask(self, "地图导航");
        var ctx = self.createContext();
        defer ctx.deinit();
        if (!navigate.run(&ctx, .{ .chapter = opts.chapter, .quest = opts.quest })) {
            self.publishLog("error", "地图导航未完成（未知界面已保留现场）");
        }
    }

    /// 整理礼物盒任务体（Phase 4）：筛选狗粮 → 按堆叠领取/一键领取。
    fn mailLoop(self: *Engine, opts: task_farm.FarmOptions) void {
        defer finishTask(self, "整理礼物盒(狗粮)");
        var ctx = self.createContext();
        defer ctx.deinit();
        if (!task_mail.run(&ctx, opts, .{ .ptr = self, .set = farmProgressSet })) {
            self.publishLog("error", "整理礼物盒未完成（见上条日志，现场已保留）");
        }
    }

    /// 搓丸子任务体（Phase 4）：奖池页连抽至抽空/满盒/无变化。
    fn lotteryLoop(self: *Engine, opts: task_farm.FarmOptions) void {
        defer finishTask(self, "搓丸子");
        var ctx = self.createContext();
        defer ctx.deinit();
        if (!task_lottery.run(&ctx, opts, .{ .ptr = self, .set = farmProgressSet })) {
            self.publishLog("error", "搓丸子未完成（见上条日志，现场已保留）");
        }
    }

    /// 无限池任务体（Phase 4）：自动进池 → 连抽 → 抽空重置 → 多箱循环。
    fn infinityPoolLoop(self: *Engine, opts: task_farm.FarmOptions) void {
        defer finishTask(self, "无限池");
        var ctx = self.createContext();
        defer ctx.deinit();
        if (!task_infinity_pool.run(&ctx, opts, .{ .ptr = self, .set = farmProgressSet })) {
            self.publishLog("error", "无限池未完成（见上条日志，现场已保留）");
        }
    }

    /// 构建从者库任务体（Phase 4）：灵基一览逐页扫描，原子替换库存 JSON。
    fn inventoryScanLoop(self: *Engine, opts: task_farm.FarmOptions) void {
        defer finishTask(self, "构建从者库");
        var ctx = self.createContext();
        defer ctx.deinit();
        if (!task_scan.run(&ctx, opts, .{ .ptr = self, .set = farmProgressSet })) {
            self.publishLog("error", "从者库扫描未完成（已有库存文件保持不变）");
        }
    }

    /// 整理 4/5 星从者详情（灵基一览头像定位 + 详情页 OCR）。
    fn rosterScanLoop(self: *Engine, opts: task_farm.FarmOptions) void {
        defer finishTask(self, "整理从者详情");
        var ctx = self.createContext();
        defer ctx.deinit();
        if (!task_scan.runRoster(&ctx, opts, .{ .ptr = self, .set = farmProgressSet })) {
            self.publishLog("error", "整理从者详情未完成（见上条日志，现场已保留）");
        }
    }

    /// 强化类三任务体（Phase 4）：强化从者 / 技能升级 / 追加技能升级。
    fn enhanceLoop(self: *Engine, opts: task_farm.FarmOptions, mode: task_enhance.Mode) void {
        const name = switch (mode) {
            .enhance => "强化从者",
            .skill_up => "技能升级",
            .append_skill => "被动升级",
        };
        defer finishTask(self, name);
        var ctx = self.createContext();
        defer ctx.deinit();
        if (!task_enhance.run(&ctx, opts, .{ .ptr = self, .set = farmProgressSet }, mode)) {
            self.publishLog("error", "强化任务未完成（见上条日志，现场已保留）");
        }
    }

    /// 羁绊补齐任务体（Phase 4）：从编队确认页填空从者/礼装位，复核 COST 后提交。
    fn bondFillLoop(self: *Engine, opts: task_farm.FarmOptions) void {
        defer finishTask(self, "自动补齐礼装");
        var ctx = self.createContext();
        defer ctx.deinit();
        if (!task_bond_fill.run(&ctx, opts, .{ .ptr = self, .set = farmProgressSet })) {
            self.publishLog("error", "羁绊补齐未完成（未提交编队变更，现场已放弃）");
        }
    }

    /// 读取游戏内已有编队（只读）并保存到本地编队配置。
    fn formationImportLoop(self: *Engine) void {
        defer finishTask(self, "读取游戏编队");
        var ctx = self.createContext();
        defer ctx.deinit();
        var cfg = formations_mod.Config.initDefault();
        if (!formation_ui.importFromGame(&ctx, &cfg)) {
            self.publishLog("error", "读取游戏编队失败（未覆盖本地编队配置，见上条日志）");
            return;
        }
        formations_mod.saveConfig(self.allocator, self.io, null, &cfg) catch |err| {
            const m = std.fmt.allocPrint(self.allocator, "保存编队配置失败: {s}", .{@errorName(err)}) catch "保存编队配置失败";
            defer self.allocator.free(m);
            self.publishLog("error", m);
            return;
        };
        self.publishLog("info", "游戏内编队已读取并保存到本地编队配置");
    }

    /// 一键日常任务体（Phase 4）：读取 daily.json，按清单执行登录/召唤/日常战斗。
    fn dailyLoop(self: *Engine, opts: task_farm.FarmOptions) void {
        defer finishTask(self, "一键日常");
        var ctx = self.createContext();
        defer ctx.deinit();
        const ok = task_daily.runDaily(&ctx, .{
            .config_path = opts.config,
            .steps = opts.steps,
            .paid_story = opts.paid_story,
            .battle_times = opts.battle_times,
            .max_turn = opts.max_turn,
            .pkg = opts.pkg,
            .timeout_ms = opts.timeout_ms,
            .formation_mode = opts.formation_mode,
            .formation_id = opts.formation_id,
            .formation_fallback_auto = opts.formation_fallback_auto,
            .formation_fallback_builtin = opts.formation_fallback_builtin,
        });
        if (!ok) self.publishLog("error", "一键日常失败（见上条日志）");
    }

    /// 单个日常步骤任务体（daily-fp / daily-story / daily-permanent / fp / talisman）。
    fn dailyTaskLoop(self: *Engine, task_id: []const u8) void {
        defer finishTask(self, "日常");
        var ctx = self.createContext();
        defer ctx.deinit();
        const ok = if (std.mem.eql(u8, task_id, "daily-fp"))
            task_daily.runDailyFp(&ctx)
        else if (std.mem.eql(u8, task_id, "daily-story"))
            task_daily.runDailyStory(&ctx)
        else if (std.mem.eql(u8, task_id, "daily-permanent"))
            task_daily.runDailyPermanent(&ctx)
        else if (std.mem.eql(u8, task_id, "fp"))
            task_daily.runFp(&ctx)
        else
            task_daily.runTalisman(&ctx);
        if (!ok) self.publishLog("error", "日常步骤未完成（见上条日志）");
    }

    /// 登录任务体（Phase 4）：启动游戏并处理公告/开始/更新到主界面。
    fn loginLoop(self: *Engine, pkg: []const u8, timeout_ms: i64) void {
        defer finishTask(self, "登录");
        var ctx = self.createContext();
        defer ctx.deinit();
        if (!task_login.run(&ctx, .{ .pkg = pkg, .timeout_ms = timeout_ms })) {
            self.publishLog("error", "登录未完成（见上条日志）");
        }
    }

    /// 截图任务体（Phase 4）：抓一帧编码 PNG 落盘。
    fn screenshotLoop(self: *Engine, output_dir: []const u8) void {
        defer finishTask(self, "截图");
        var ctx = self.createContext();
        defer ctx.deinit();
        const path = task_misc.run(&ctx, output_dir) catch |err| {
            var buf: [96]u8 = undefined;
            const m = std.fmt.bufPrint(&buf, "截图任务失败: {s}", .{@errorName(err)}) catch "截图任务失败";
            self.publishLog("error", m);
            return;
        };
        defer self.allocator.free(path);
    }

    /// 关闭游戏任务体（Phase 4）：强停游戏进程（仅 ADB 设备支持）。
    fn closeGameLoop(self: *Engine, pkg: []const u8) void {
        defer finishTask(self, "关闭游戏");
        var ctx = self.createContext();
        defer ctx.deinit();
        const package = if (pkg.len > 0) pkg else "com.bilibili.fatego";
        ctx.stopApp(package) catch |err| {
            var buf: [96]u8 = undefined;
            const m = std.fmt.bufPrint(&buf, "关闭游戏失败: {s}", .{@errorName(err)}) catch "关闭游戏失败";
            self.publishLog("error", m);
            return;
        };
        if (std.fmt.allocPrint(self.allocator, "已请求关闭游戏 {s}", .{package})) |m| {
            defer self.allocator.free(m);
            self.publishLog("info", m);
        } else |_| {}
    }

    /// preview 任务体：周期截图 → 编码 JPEG → 存缓存 → 发 frame 事件。
    /// 行为：interval 默认 300ms、截图失败告警继续。
    /// 任务线程收尾（preview 与桩共用）：复位状态并发结束日志与状态事件。
    fn finishTask(self: *Engine, name: []const u8) void {
        self.mutex.lockUncancelable(self.io);
        self.running = false;
        self.task_id = "";
        self.task_name = "";
        self.stage = "已停止";
        self.task_thread = null;
        const was_connected = self.connected;
        self.mutex.unlock(self.io);
        // 任务结束后释放 OCR 临时缓冲；下次首次 OCR 按需重建，不影响任务内速度。
        self.trimOcrBuffers();
        if (std.fmt.allocPrint(self.allocator, "任务 {s} 结束", .{name})) |m| {
            defer self.allocator.free(m);
            self.publishLog("info", m);
            self.notifyEvent(.stop, m);
        } else |_| {}
        self.publishStatus();
        if (was_connected) self.spawnHudProbe();
    }

    /// 骨架桩任务体：告警尚未实现后立即收尾（任务位已在注册表与 core 模块中定好）。
    fn stubLoop(self: *Engine, def: *const tasks_mod.Def) void {
        defer finishTask(self, def.def.name);
        if (std.fmt.allocPrint(self.allocator, "任务 {s} 尚未实现（骨架占位，计划 {s}，见 docs/feature-matrix.md）", .{ def.def.name, def.phase })) |m| {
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

        const idle_ms: i64 = @max(@as(i64, 100), @min(interval_ms, 250));
        const err_ms: i64 = @max(@as(i64, 100), interval_ms);
        while (!self.stop_requested.load(.acquire)) {
            // 独立 preview 任务也受实时画面订阅门控：无人观看时暂停抓屏，不耗设备/CPU。
            if (self.frame_consumers.load(.acquire) == 0) {
                self.io.sleep(.fromMilliseconds(idle_ms), .awake) catch break;
                continue;
            }
            const due = self.previewDueInMs();
            if (due > 0) {
                self.io.sleep(.fromMilliseconds(@min(due, 250)), .awake) catch break;
                continue;
            }
            var img = dev_obj.screenshot(self.allocator) catch |err| {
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
            self.tryQueuePreviewFrame(&img);
            img.deinit(self.allocator);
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

    /// fgo-mcp screenshot：无条件现抓一帧，绝不使用缓存帧。
    /// 调试要求「所见即当前屏幕」：即便任务在跑、缓存很新，也重新从设备取图。
    pub fn captureNow(self: *Engine, seq_out: *u64) device.CallError![]u8 {
        self.capture_mutex.lockUncancelable(self.io);
        defer self.capture_mutex.unlock(self.io);
        return self.captureLocked(seq_out);
    }

    /// 现抓一帧：取设备截图 → 编码 → 刷新缓存/seq → 返回副本。
    /// 调用方必须持有 capture_mutex。
    fn captureLocked(self: *Engine, seq_out: *u64) device.CallError![]u8 {

        const dev_obj: ?device.Device = blk: {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            break :blk self.device_obj;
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
        const dev = dev_obj orelse {
            self.setLastErrorCopy("还没有截图（未连接设备）");
            return error.DeviceUnavailable;
        };

        var img = dev.screenshot(self.allocator) catch |err| {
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
        defer img.deinit(self.allocator);

        const jpg = jpeg_mod.encodeJpeg(self.allocator, &img, self.jpeg_quality) catch |err| {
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
    var eng = Engine.init(testing.allocator, testing.io, "adb", "assets/templates");
    defer eng.deinit();
    var seq: u64 = 0;
    try testing.expectError(error.DeviceUnavailable, eng.captureFresh(&seq));
    const msg = try eng.lastErrorDup(testing.allocator);
    defer testing.allocator.free(msg);
    try testing.expect(std.mem.indexOf(u8, msg, "还没有截图") != null);
}

test "连不存在的序列号给出可读错误" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "assets/templates");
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
    var eng = Engine.init(testing.allocator, testing.io, "adb", "assets/templates");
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
    var eng = Engine.init(testing.allocator, testing.io, "adb", "assets/templates");
    defer eng.deinit();
    eng.connect("mumu:abc") catch {};
    try testing.expect(!eng.snapshot().connected);
    const msg = try eng.lastErrorDup(testing.allocator);
    defer testing.allocator.free(msg);
    try testing.expect(std.mem.indexOf(u8, msg, "MuMu") != null);
}

test "事件枢纽序号递增与补发游标" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "assets/templates");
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
    var eng = Engine.init(testing.allocator, testing.io, "adb", "assets/templates");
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
    var eng = Engine.init(testing.allocator, testing.io, "adb", "assets/templates");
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
    var eng = Engine.init(testing.allocator, testing.io, "adb", "assets/templates");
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
    var eng = Engine.init(testing.allocator, testing.io, "adb", "assets/templates");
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
    var eng = Engine.init(testing.allocator, testing.io, "adb", "assets/templates");
    defer eng.deinit();
    const s = try eng.tasksJson(testing.allocator);
    defer testing.allocator.free(s);
    try testing.expect(std.mem.indexOf(u8, s, "\"id\":\"preview\"") != null);
    try testing.expect(std.mem.indexOf(u8, s, "\"id\":\"lottery\"") != null);
    try testing.expect(std.mem.indexOf(u8, s, "\"id\":\"infinity-pool\"") != null);
}

test "createContext 接线取消令牌与日志适配" {
    const testing = std.testing;
    var eng = Engine.init(testing.allocator, testing.io, "adb", "assets/templates");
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
