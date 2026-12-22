//! 任务上下文：任务层唯一看世界的方式（能力面形状对齐 MaaFramework 的
//! TaskerContext 一族——控制器动作 + 截图 + 区域识别：一帧多问、
//! TM_SQDIFF_NORMED + alpha mask、默认阈值 0.05、
//! 识别前把截图归一化到 1280x720）。
//!
//! //! 通用能力面语义参考主流自动化框架；引擎侧的
//! 帧缓存回写（OnFrame 等价回调）按事件束对接。
//!
//! 线程约定：Context 由单个任务线程持有使用（无内部锁）；引擎的取消令牌
//! 是唯一的跨线程同步点。Refresh 替换当前帧后，之前返回的帧指针失效。

const std = @import("std");
const api_mod = @import("../protocol/api.zig");
const env = @import("../env.zig");
const device = @import("../device/device.zig");
const vision = @import("../vision/vision.zig");
const templates_mod = @import("../vision/templates.zig");
const ocr_mod = @import("../vision/ocr.zig");
const opencv_shim = @import("../vision/opencv_shim.zig");

/// 可取消令牌：任务线程在每个等待点检查；引擎 Stop 时置位。
pub const CancelToken = struct {
    cancelled: std.atomic.Value(bool) = .init(false),
    /// 保护 cancelled 的置位/复位与条件变量等待，避免 cancel 丢失唤醒。
    mutex: std.Io.Mutex = .init,
    cond: std.Io.Condition = .init,

    pub fn cancel(self: *CancelToken, io: std.Io) void {
        self.mutex.lockUncancelable(io);
        self.cancelled.store(true, .release);
        self.cond.broadcast(io);
        self.mutex.unlock(io);
    }

    pub fn isCancelled(self: *const CancelToken) bool {
        return self.cancelled.load(.acquire);
    }

    /// 复位取消位（任务启动前调用；调用时不应有等待者）。
    pub fn reset(self: *CancelToken, io: std.Io) void {
        self.mutex.lockUncancelable(io);
        self.cancelled.store(false, .release);
        self.mutex.unlock(io);
    }

    /// 可中断睡眠：一次等满 ms 毫秒（按绝对截止时间），被 cancel 时立即返回 true。
    pub fn sleepMs(self: *CancelToken, io: std.Io, ms: u64) bool {
        if (self.isCancelled()) return true;
        if (ms == 0) return false;
        const deadline = std.Io.Timestamp.now(io, .awake).toNanoseconds() +
            @as(i128, @intCast(ms)) * std.time.ns_per_ms;
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        while (!self.isCancelled()) {
            const remaining_ns = deadline - std.Io.Timestamp.now(io, .awake).toNanoseconds();
            if (remaining_ns <= 0) return false;
            const remaining_ms_i128 = @max(
                @as(i128, 1),
                @divTrunc(remaining_ns + std.time.ns_per_ms - 1, std.time.ns_per_ms),
            );
            const remaining_ms: i64 = @intCast(@min(remaining_ms_i128, @as(i128, std.math.maxInt(i64))));
            self.cond.waitTimeout(io, &self.mutex, .{ .duration = .{
                .raw = .fromMilliseconds(remaining_ms),
                .clock = .awake,
            } }) catch |err| switch (err) {
                error.Timeout => {},
                // Io 层面的取消同样按任务取消处理（与原 io.sleep catch 语义一致）。
                error.Canceled => return true,
            };
        }
        return true;
    }
};

/// 日志回调：引擎注入（扇出到 SSE 日志面板与 stdout）。
pub const LogFn = *const fn (*anyopaque, []const u8, []const u8) void;
/// native 任务/操作回调（Engine 注入）：ptr, ctx, task_id, args_json -> 成功与否。
pub const NativeRunFn = *const fn (*anyopaque, *Context, []const u8, []const u8) bool;
/// 带 JSON 返回值的只读 native 查询（流程 ctx.callNative）：ptr, ctx, task_id, args_json, out -> 成功否。
pub const NativeQueryFn = *const fn (*anyopaque, *Context, []const u8, []const u8, *std.ArrayList(u8)) bool;
/// 流程识别命中注册回调（native 查询把识别中心注册为帧绑定 Hit token）：ptr, name, score, cx, cy, w, h -> hit_id（失败 null）。
pub const FlowHitFn = *const fn (*anyopaque, []const u8, f64, i32, i32, i32, i32) ?u64;
/// 流程 hook 调用结果：原生循环据此区分“流程未定义 hook”和“hook 执行失败”。
pub const FlowHookResult = enum(u8) { ok = 0, not_present = 1, failed = 2 };
/// 流程 hook 回调（FlowRunner 注入）：ptr, hook_name, args_json, out_buf -> 调用结果。
pub const FlowHookFn = *const fn (ptr: *anyopaque, hook_name: []const u8, args_json: []const u8, out_buf: []u8) FlowHookResult;
/// 每帧回调：引擎注入（编码预览帧、刷新缓存、发 frame 事件）。
pub const FrameFn = *const fn (*anyopaque, *const vision.RgbaImage) void;

/// Context 游戏扩展数据析构回调（框架不解释 user_data 内容）。
pub const UserDataDeinitFn = *const fn (allocator: std.mem.Allocator, data: *anyopaque) void;

fn noopLog(_: *anyopaque, _: []const u8, _: []const u8) void {}
fn noopFrame(_: *anyopaque, _: *const vision.RgbaImage) void {}

/// 构造 Context 需要的依赖（设备/模板/OCR 可缺，缺失走与旧版一致的错误语义）。
pub const Deps = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    device: ?device.Device = null,
    templates: ?*templates_mod.TemplateStore = null,
    ocr: ?ocr_mod.Ocr = null,
    token: *CancelToken,
    /// UI 通道日志回调（进度/成功/失败等）；debug 级别由引擎自动转入技术通道。
    log_fn: LogFn = noopLog,
    log_ptr: *anyopaque = undefined,
    /// 技术/性能日志回调（只落日志文件，不进 UI/事件环）。
    tech_log_fn: LogFn = noopLog,
    tech_log_ptr: *anyopaque = undefined,
    on_frame_fn: FrameFn = noopFrame,
    on_frame_ptr: *anyopaque = undefined,
    perf: ?*PerfCounters = null,
    /// flow runNative 桥接（Engine.createContext 注入）。
    native_run_fn: ?NativeRunFn = null,
    native_run_ptr: ?*anyopaque = null,
    /// flow callNative 查询桥接（Engine.createContext 注入）。
    native_query_fn: ?NativeQueryFn = null,
    native_query_ptr: ?*anyopaque = null,
    /// flow callNative 期间由 FlowVm 注入：把 native 识别结果注册为可 tapHit 的帧绑定 token。
    native_hit_fn: ?FlowHitFn = null,
    native_hit_ptr: ?*anyopaque = null,
    /// 原生循环反向调用 TSX hook（仅 flow 任务设置；原生任务为 null）。
    flow_hook_fn: ?FlowHookFn = null,
    flow_hook_ptr: ?*anyopaque = null,
    /// Lua 任务根目录（Engine 注入；battle-once 等原生入口据此加载 battle/ 产物）。
    lua_tasks_dir: []const u8 = "",
    /// 采样节拍下限（识别太密没意义，也浪费电），0 时用默认 300ms。
    interval_ms: u64 = 0,
};

pub const CtxError = error{ NoFrame, OcrUnavailable, NotImplemented, EmptyCrop, OrtFailed, OutOfMemory, OpenCvUnavailable, OpenCvFailed };
pub const WaitError = error{ Cancelled, Timeout };

/// Match 命中结果（与旧版 (bool, Point) 对应：Point 为全图中心点）。
pub const MatchHit = struct {
    found: bool = false,
    x: i32 = 0,
    y: i32 = 0,
};

pub const PerfSnapshot = struct {
    refresh_count: u32 = 0,
    refresh_ns: u64 = 0,
    ocr_count: u32 = 0,
    ocr_ns: u64 = 0,
    tap_count: u32 = 0,
    /// 新增：模板匹配调用数/耗时，批量派发次数/其中真正并发的次数，OCR 帧内缓存命中数。
    match_count: u32 = 0,
    match_ns: u64 = 0,
    batch_count: u32 = 0,
    batch_parallel_count: u32 = 0,
    ocr_cache_hit: u32 = 0,
    frame_skip_count: u32 = 0,
    match_cache_hit: u32 = 0,
    /// 粗筛预过滤直接判定不可能命中、跳过精确模板匹配的次数。
    prefilter_skip_count: u32 = 0,
    ocr_batch_count: u32 = 0,
    ocr_batch_rois: u32 = 0,
};

/// 双轨计数器：`live` 供 `take()` 清零读取（战斗 `[perf]` 日志 / MCP perf 工具），
/// `total` 只增不减供性能监控非破坏性差分；`fetchAdd` 同时累加两轨，调用点无需改动。
pub fn PerfCounter(comptime T: type) type {
    return struct {
        live: std.atomic.Value(T) = .init(0),
        total: std.atomic.Value(u64) = .init(0),

        const Self = @This();

        pub fn fetchAdd(self: *Self, n: T, comptime order: std.builtin.AtomicOrder) T {
            _ = self.total.fetchAdd(@intCast(n), order);
            return self.live.fetchAdd(n, order);
        }

        /// 只清 live（take 语义）；total 保持累计。
        pub fn swap(self: *Self, v: T, comptime order: std.builtin.AtomicOrder) T {
            return self.live.swap(v, order);
        }

        pub fn totalLoad(self: *const Self) u64 {
            return self.total.load(.monotonic);
        }
    };
}

/// 性能监控读取的全程累计值（自任务启动重置计数起，只增不减）。
pub const PerfTotals = struct {
    /// 换帧次数（refresh_count 语义）与画面未变的跳过次数；二者之和 = refresh 调用总数。
    new_frame_count: u64 = 0,
    skip_count: u64 = 0,
    /// 全部 refresh 调用（含跳过路径）总耗时 / 其中设备抓帧耗时。
    refresh_all_ns: u64 = 0,
    capture_ns: u64 = 0,
    match_count: u64 = 0,
    match_ns: u64 = 0,
    ocr_count: u64 = 0,
    ocr_ns: u64 = 0,
    ocr_batch_rois: u64 = 0,
    match_cache_hit: u64 = 0,
    ocr_cache_hit: u64 = 0,
    prefilter_skip_count: u64 = 0,
    tap_count: u64 = 0,
    batch_count: u64 = 0,
    batch_parallel_count: u64 = 0,
    ocr_batch_count: u64 = 0,
    /// 通用周期/阶段分段（每个周期累加一次；单位 ns，槽位语义由游戏包约定）。
    cycle_ns: u64 = 0,
    cycle_phase_ns: [api_mod.max_perf_phases]u64 = @splat(0),
    cycle_count: u64 = 0,
    cycle_counters: [api_mod.max_perf_counters]u64 = @splat(0),
};

pub const PerfCounters = struct {
    refresh_count: PerfCounter(u32) = .{},
    refresh_ns: PerfCounter(u64) = .{},
    ocr_count: PerfCounter(u32) = .{},
    ocr_ns: PerfCounter(u64) = .{},
    tap_count: PerfCounter(u32) = .{},
    match_count: PerfCounter(u32) = .{},
    match_ns: PerfCounter(u64) = .{},
    batch_count: PerfCounter(u32) = .{},
    batch_parallel_count: PerfCounter(u32) = .{},
    ocr_cache_hit: PerfCounter(u32) = .{},
    frame_skip_count: PerfCounter(u32) = .{},
    match_cache_hit: PerfCounter(u32) = .{},
    prefilter_skip_count: PerfCounter(u32) = .{},
    ocr_batch_count: PerfCounter(u32) = .{},
    ocr_batch_rois: PerfCounter(u32) = .{},
    /// 仅监控使用：refresh 全部调用（含跳过路径）总耗时、其中设备抓帧耗时。
    refresh_all_ns: PerfCounter(u64) = .{},
    capture_ns: PerfCounter(u64) = .{},
    /// 通用周期/阶段分段（每周期累加一次；单位 ns，槽位语义由游戏包约定）。
    cycle_ns: PerfCounter(u64) = .{},
    cycle_phase_ns: [api_mod.max_perf_phases]PerfCounter(u64) = @splat(.{}),
    cycle_count: PerfCounter(u32) = .{},
    cycle_counters: [api_mod.max_perf_counters]PerfCounter(u32) = @splat(.{}),

    /// 非破坏性读取全程累计（不影响 take 的 live 清零语义）。
    pub fn totals(self: *const PerfCounters) PerfTotals {
        var phase_ns: [api_mod.max_perf_phases]u64 = @splat(0);
        for (0..api_mod.max_perf_phases) |i| phase_ns[i] = self.cycle_phase_ns[i].totalLoad();
        var counters: [api_mod.max_perf_counters]u64 = @splat(0);
        for (0..api_mod.max_perf_counters) |i| counters[i] = self.cycle_counters[i].totalLoad();
        return .{
            .new_frame_count = self.refresh_count.totalLoad(),
            .skip_count = self.frame_skip_count.totalLoad(),
            .refresh_all_ns = self.refresh_all_ns.totalLoad(),
            .capture_ns = self.capture_ns.totalLoad(),
            .match_count = self.match_count.totalLoad(),
            .match_ns = self.match_ns.totalLoad(),
            .ocr_count = self.ocr_count.totalLoad(),
            .ocr_ns = self.ocr_ns.totalLoad(),
            .ocr_batch_rois = self.ocr_batch_rois.totalLoad(),
            .match_cache_hit = self.match_cache_hit.totalLoad(),
            .ocr_cache_hit = self.ocr_cache_hit.totalLoad(),
            .prefilter_skip_count = self.prefilter_skip_count.totalLoad(),
            .tap_count = self.tap_count.totalLoad(),
            .batch_count = self.batch_count.totalLoad(),
            .batch_parallel_count = self.batch_parallel_count.totalLoad(),
            .ocr_batch_count = self.ocr_batch_count.totalLoad(),
            .cycle_ns = self.cycle_ns.totalLoad(),
            .cycle_phase_ns = phase_ns,
            .cycle_count = self.cycle_count.totalLoad(),
            .cycle_counters = counters,
        };
    }

    pub fn take(self: *PerfCounters) PerfSnapshot {
        _ = self.refresh_all_ns.swap(0, .monotonic);
        _ = self.capture_ns.swap(0, .monotonic);
        return .{
            .refresh_count = self.refresh_count.swap(0, .monotonic),
            .refresh_ns = self.refresh_ns.swap(0, .monotonic),
            .ocr_count = self.ocr_count.swap(0, .monotonic),
            .ocr_ns = self.ocr_ns.swap(0, .monotonic),
            .tap_count = self.tap_count.swap(0, .monotonic),
            .match_count = self.match_count.swap(0, .monotonic),
            .match_ns = self.match_ns.swap(0, .monotonic),
            .batch_count = self.batch_count.swap(0, .monotonic),
            .batch_parallel_count = self.batch_parallel_count.swap(0, .monotonic),
            .ocr_cache_hit = self.ocr_cache_hit.swap(0, .monotonic),
            .frame_skip_count = self.frame_skip_count.swap(0, .monotonic),
            .match_cache_hit = self.match_cache_hit.swap(0, .monotonic),
            .prefilter_skip_count = self.prefilter_skip_count.swap(0, .monotonic),
            .ocr_batch_count = self.ocr_batch_count.swap(0, .monotonic),
            .ocr_batch_rois = self.ocr_batch_rois.swap(0, .monotonic),
        };
    }
};

// ---- 帧内识别缓存（MaaFramework InferenceCache / ok-script scene memo 的同款思路） ----
// 生命周期只到下一次 refresh：同一帧内重复问同一个模板/ROI 直接复用结果，
// 换帧即清，避免跨帧陈旧。模板按指针缓存（TemplateStore 热重载时任务必须停机）。
// 缓存的是与阈值无关的原始分数和左上角坐标，查询时再比较阈值，
// 因此同一模板同 ROI 换阈值不会重跑 matchTemplate。
const CachedMatch = struct {
    tmpl: ?*const vision.Template = null,
    region: vision.Rect = .{},
    score: f64 = 2.0,
    x: i32 = 0,
    y: i32 = 0,
};
const CachedOcrText = struct {
    region: vision.Rect = .{},
    text: []u8 = &.{},
};

/// 跨帧 OCR 备忘录：ROI 像素指纹相同即复用（场景其余部分动画不干扰静态 UI 区域的识别）。
const OcrMemoEntry = struct {
    region: vision.Rect = .{},
    fp: u64 = 0,
    text: []u8 = &.{},
};

/// 同帧 ROI 像素指纹缓存项：同帧同区域只算一次指纹，供模板/OCR 备忘录复用。
const RoiFpEntry = struct {
    region: vision.Rect,
    fp: u64,
};

/// 跨帧模板匹配备忘录：同一模板与 ROI 且 ROI 像素指纹未变时复用分数/坐标。
const MatchMemoEntry = struct {
    tmpl: ?*const vision.Template = null,
    region: vision.Rect = .{},
    fp: u64 = 0,
    score: f64 = 2.0,
    x: i32 = 0,
    y: i32 = 0,
};

const RecoCache = struct {
    matches: [128]CachedMatch = undefined,
    match_count: usize = 0,
    texts: [64]CachedOcrText = undefined,
    text_count: usize = 0,

    fn clear(self: *RecoCache, allocator: std.mem.Allocator) void {
        var i: usize = 0;
        while (i < self.text_count) : (i += 1) {
            if (self.texts[i].text.len > 0) allocator.free(self.texts[i].text);
            self.texts[i] = .{};
        }
        self.match_count = 0;
        self.text_count = 0;
    }

    fn clearMatches(self: *RecoCache) void {
        self.match_count = 0;
    }

    fn deinit(self: *RecoCache, allocator: std.mem.Allocator) void {
        self.clear(allocator);
    }

    fn findMatch(self: *const RecoCache, tmpl: *const vision.Template, region: vision.Rect) ?CachedMatch {
        var i: usize = 0;
        while (i < self.match_count) : (i += 1) {
            const e = self.matches[i];
            if (e.tmpl == tmpl and
                e.region.x == region.x and e.region.y == region.y and
                e.region.w == region.w and e.region.h == region.h) return e;
        }
        return null;
    }

    fn putMatch(self: *RecoCache, tmpl: *const vision.Template, region: vision.Rect, score: f64, x: i32, y: i32) void {
        if (self.match_count >= self.matches.len) return;
        self.matches[self.match_count] = .{ .tmpl = tmpl, .region = region, .score = score, .x = x, .y = y };
        self.match_count += 1;
    }

    fn findText(self: *const RecoCache, region: vision.Rect) ?[]const u8 {
        var i: usize = 0;
        while (i < self.text_count) : (i += 1) {
            const e = self.texts[i];
            if (e.region.x == region.x and e.region.y == region.y and
                e.region.w == region.w and e.region.h == region.h) return e.text;
        }
        return null;
    }

    fn putText(self: *RecoCache, allocator: std.mem.Allocator, region: vision.Rect, text: []const u8) void {
        if (self.text_count >= self.texts.len) return;
        self.texts[self.text_count] = .{ .region = region, .text = allocator.dupe(u8, text) catch return };
        self.text_count += 1;
    }
};

/// 同帧匹配结果：score 与阈值无关，hit 已按调用阈值计算。
pub const MatchInfo = struct {
    score: f64 = 2.0,
    x: i32 = 0,
    y: i32 = 0,
    hit: MatchHit = .{},
};

/// 区域图像统计（0..255 标度）：供流程侧做置灰/亮度判定，不依赖 OCR。
pub const ImageStats = struct {
    pixels: usize = 0,
    mean_luma: f64 = 0,
    median_luma: f64 = 0,
    mean_sat: f64 = 0,
    median_sat: f64 = 0,
    mean_val: f64 = 0,
    median_val: f64 = 0,
};

pub const MatchAllError = error{
    NoFrame,
    TemplateUnavailable,
    OpenCvUnavailable,
    MatchAllUnavailable,
};

fn hitFromTopLeft(tmpl: *const vision.Template, score: f64, x: i32, y: i32, thr: f64) MatchHit {
    if (score >= thr) return .{};
    return .{
        .found = true,
        .x = x + @as(i32, @intCast(tmpl.width / 2)),
        .y = y + @as(i32, @intCast(tmpl.height / 2)),
    };
}

/// 批量匹配任务：worker 通过原子游标领取下标，结果写回原下标；
/// 调用线程（base matcher）也参与领取，总并发 = 1 + worker_count <= 4。
const MatchTask = struct {
    templates: []const ?*const vision.Template,
    indices: []const usize,
    scores: []f64,
    xs: []i32,
    ys: []i32,
    region: vision.Rect,
    next: std.atomic.Value(usize) = .init(0),

    fn run(self: *MatchTask, matcher: *opencv_shim.Matcher) void {
        while (true) {
            const j = self.next.fetchAdd(1, .monotonic);
            if (j >= self.indices.len) break;
            const i = self.indices[j];
            const tmpl = self.templates[i] orelse continue;
            const r = matcher.match(tmpl, self.region);
            self.scores[i] = if (std.math.isFinite(r.score)) r.score else 2.0;
            self.xs[i] = r.x;
            self.ys[i] = r.y;
        }
    }
};

/// 常驻有界 worker 池（ok-script ThreadPoolExecutor(max_workers=4) 同款形状）。
/// 调用线程算 1 个，因此最多启动 match_workers-1 个线程；worker 的 Matcher 克隆
/// 共享只读 hay handle、各自保留 scratch 跨调用复用，不再每次 matchAny 新建线程。
const MatchPool = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    cond_work: std.Io.Condition = .init,
    cond_done: std.Io.Condition = .init,
    shutdown: bool = false,
    job: ?*MatchTask = null,
    generation: u64 = 0,
    pending: usize = 0,
    want_workers: usize = 0,
    worker_count: usize = 0,
    started: bool = false,
    workers: [3]WorkerSlot = undefined,

    const WorkerSlot = struct {
        thread: std.Thread = undefined,
        matcher: ?*opencv_shim.Matcher = null,
    };

    fn init(allocator: std.mem.Allocator, io: std.Io, want_workers: usize) *MatchPool {
        const p = allocator.create(MatchPool) catch @panic("Context: 匹配 worker 池分配失败");
        p.* = .{ .allocator = allocator, .io = io, .want_workers = @min(want_workers, 3) };
        for (&p.workers) |*w| w.* = .{};
        return p;
    }

    fn start(self: *MatchPool, base: *opencv_shim.Matcher) void {
        self.started = true;
        var n: usize = 0;
        while (n < self.want_workers) : (n += 1) {
            const wm = base.cloneForWorker(self.allocator) catch break;
            self.workers[n].matcher = wm;
            self.workers[n].thread = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, workerMain, .{ self, n }) catch {
                wm.deinit();
                self.allocator.destroy(wm);
                self.workers[n].matcher = null;
                break;
            };
        }
        self.worker_count = n;
    }

    fn syncWorkers(self: *MatchPool, base: *opencv_shim.Matcher) void {
        var i: usize = 0;
        while (i < self.worker_count) : (i += 1) {
            if (self.workers[i].matcher) |wm| {
                wm.api = base.api;
                wm.handle = base.handle;
                wm.hay_w = base.hay_w;
                wm.hay_h = base.hay_h;
            }
        }
    }

    fn workerMain(self: *MatchPool, slot: usize) void {
        const wm = self.workers[slot].matcher.?;
        var seen_gen: u64 = 0;
        while (true) {
            self.mutex.lockUncancelable(self.io);
            while (!self.shutdown and (self.job == null or self.generation == seen_gen)) {
                self.cond_work.waitUncancelable(self.io, &self.mutex);
            }
            if (self.shutdown) {
                self.mutex.unlock(self.io);
                return;
            }
            seen_gen = self.generation;
            const task = self.job.?;
            self.mutex.unlock(self.io);
            task.run(wm);
            self.mutex.lockUncancelable(self.io);
            self.pending -= 1;
            if (self.pending == 0) self.cond_done.broadcast(self.io);
            self.mutex.unlock(self.io);
        }
    }

    /// fork-join：分派给常驻 worker，调用线程同时承担一部分工作。
    pub fn run(self: *MatchPool, base: *opencv_shim.Matcher, task: *MatchTask) void {
        if (self.want_workers == 0 or task.indices.len < 2) {
            task.run(base);
            return;
        }
        if (!self.started) self.start(base);
        if (self.worker_count == 0) {
            task.run(base);
            return;
        }
        self.syncWorkers(base);
        self.mutex.lockUncancelable(self.io);
        self.generation += 1;
        self.job = task;
        self.pending = self.worker_count;
        self.cond_work.broadcast(self.io);
        self.mutex.unlock(self.io);
        task.run(base);
        self.mutex.lockUncancelable(self.io);
        while (self.pending != 0) self.cond_done.waitUncancelable(self.io, &self.mutex);
        self.job = null;
        self.mutex.unlock(self.io);
    }

    pub fn deinit(self: *MatchPool) void {
        self.mutex.lockUncancelable(self.io);
        self.shutdown = true;
        self.cond_work.broadcast(self.io);
        self.mutex.unlock(self.io);
        var i: usize = 0;
        while (i < self.worker_count) : (i += 1) {
            self.workers[i].thread.join();
            if (self.workers[i].matcher) |wm| {
                wm.deinit();
                self.allocator.destroy(wm);
            }
        }
        self.allocator.destroy(self);
    }
};

/// 缩放模板缓存：matchResized 按 (模板名, w, h) 跨帧复用，避免每次重新
/// 解码 PNG + OpenCV 缩放 + 重建 mask。按字节预算（32 MB）+ 512 项上限做 LRU；
/// 不常驻基础模板原图（未命中只解码一次 RGBA），缓存项建立 prepared 后释放 raw。
const ResizedEntry = struct {
    key: u64,
    /// 归属名（Template.name 指向它），缓存项释放时一起 free。
    name: []u8,
    w: u32,
    h: u32,
    bytes: usize,
    last_used: u64,
    /// 独立堆分配保证指针稳定：帧缓存与 worker 共享都按模板指针识别。
    tmpl: *vision.Template,
};

const ResizedCache = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(ResizedEntry) = .empty,
    index: std.AutoHashMapUnmanaged(u64, usize) = .empty,
    total_bytes: usize = 0,
    clock: u64 = 0,
    const max_entries: usize = 512;
    const max_bytes: usize = 32 << 20;

    fn init(allocator: std.mem.Allocator) *ResizedCache {
        const p = allocator.create(ResizedCache) catch @panic("Context: 缩放模板缓存分配失败");
        p.* = .{ .allocator = allocator };
        return p;
    }

    fn hashKey(name: []const u8, w: u32, h: u32) u64 {
        var hsh = std.hash.Wyhash.init(0);
        hsh.update(name);
        hsh.update(std.mem.asBytes(&w));
        hsh.update(std.mem.asBytes(&h));
        return hsh.final();
    }

    fn freeEntry(self: *ResizedCache, e: ResizedEntry) void {
        vision.deinitTemplate(self.allocator, e.tmpl);
        self.allocator.destroy(e.tmpl);
        self.allocator.free(e.name);
    }

    fn deinit(self: *ResizedCache) void {
        for (self.items.items) |e| self.freeEntry(e);
        self.items.deinit(self.allocator);
        self.index.deinit(self.allocator);
        self.allocator.destroy(self);
    }

    fn find(self: *ResizedCache, key: u64, w: u32, h: u32) ?*vision.Template {
        const idx = self.index.get(key) orelse return null;
        if (idx >= self.items.items.len) return null;
        const e = &self.items.items[idx];
        if (e.key != key or e.w != w or e.h != h) return null;
        self.clock += 1;
        e.last_used = self.clock;
        return e.tmpl;
    }

    fn wouldExceed(self: *const ResizedCache, bytes: usize) bool {
        return self.items.items.len + 1 > max_entries or self.total_bytes + bytes > max_bytes;
    }

    fn evictOldest(self: *ResizedCache) ?ResizedEntry {
        if (self.items.items.len == 0) return null;
        var oldest: usize = 0;
        var i: usize = 1;
        while (i < self.items.items.len) : (i += 1) {
            if (self.items.items[i].last_used < self.items.items[oldest].last_used) oldest = i;
        }
        const e = self.items.swapRemove(oldest);
        _ = self.index.remove(e.key);
        if (oldest < self.items.items.len) {
            self.index.put(self.allocator, self.items.items[oldest].key, oldest) catch {};
        }
        self.total_bytes -= e.bytes;
        return e;
    }

    fn put(self: *ResizedCache, key: u64, name: []const u8, w: u32, h: u32, bytes: usize, tmpl: vision.Template) ?*vision.Template {
        const owned = self.allocator.create(vision.Template) catch {
            var tmp = tmpl;
            vision.deinitTemplate(self.allocator, &tmp);
            return null;
        };
        owned.* = tmpl;
        const owned_name = self.allocator.dupe(u8, name) catch {
            vision.deinitTemplate(self.allocator, owned);
            self.allocator.destroy(owned);
            return null;
        };
        self.clock += 1;
        self.items.append(self.allocator, .{
            .key = key,
            .name = owned_name,
            .w = w,
            .h = h,
            .bytes = bytes,
            .last_used = self.clock,
            .tmpl = owned,
        }) catch {
            self.allocator.free(owned_name);
            vision.deinitTemplate(self.allocator, owned);
            self.allocator.destroy(owned);
            return null;
        };
        const idx = self.items.items.len - 1;
        self.index.put(self.allocator, key, idx) catch {
            _ = self.items.pop();
            self.allocator.free(owned_name);
            vision.deinitTemplate(self.allocator, owned);
            self.allocator.destroy(owned);
            return null;
        };
        owned.name = owned_name;
        self.total_bytes += bytes;
        return owned;
    }
};

pub const Context = struct {
    deps: Deps,
    frame_img: ?vision.RgbaImage = null,
    /// 复用抓帧缓冲（screenshot_into 目标）与缩放暂存缓冲；与 frame_img 双缓冲交换。
    capture_buf: ?vision.RgbaImage = null,
    fit_buf: ?vision.RgbaImage = null,
    /// 帧序号：每次换帧递增，用于同帧 ROI 指纹缓存失效判定。
    frame_gen: u64 = 0,
    /// 同帧 ROI 像素指纹缓存（按 region 复用，换帧失效）。
    roi_fp_cache: [128]RoiFpEntry = undefined,
    roi_fp_count: usize = 0,
    roi_fp_gen: u64 = 0,
    roi_fp_ptr: usize = 0,
    roi_fp_len: usize = 0,
    /// 裁剪 OpenCV shim 的按帧匹配器（首次识别时按需建立/更新；缺失时 fail-closed）。
    ocv: ?*opencv_shim.Matcher = null,
    /// 新帧已到但 matcher 的 RGB 缓冲尚未更新（OCR-only/预览不触发整帧转换）。
    ocv_dirty: bool = true,
    /// 游戏包通过 context init hook 挂载的不透明任务扩展数据。
    user_data: ?*anyopaque = null,
    user_data_deinit_fn: ?UserDataDeinitFn = null,
    /// 帧内识别缓存（以指针持有，便于 *const Context 的识别方法复用）。
    cache: *RecoCache,
    /// 常驻有界匹配 worker 池（线程数 = match_workers - 1，调用线程也算一路）。
    pool: *MatchPool,
    /// matchResized 的跨帧缩放模板缓存。
    resized: *ResizedCache,
    /// 批量匹配的并发上限（默认 2；ok-script ok-match 同款，最多可调 4 个 score map）。
    /// 默认 2 兼顾内存与吞吐；AUTOMATION_MATCH_WORKERS=4 可恢复旧的全并发，0/1 退化为串行。
    /// AUTOMATION_MATCH_MIN_PIXELS 调整派发门槛。
    match_workers: usize = 2,
    match_min_pixels: u64 = 32768,
    /// 单次 cv::matchTemplate 的 OpenCV 内部线程数。实测 1 与 4 匹配耗时/CPU 持平，
    /// 但 1 少 OpenCV 线程池 5 个线程（小 ROI 匹配无需内部并行）。
    ocv_threads: i32 = 1,
    /// 归一化帧的采样哈希：像素未变则复用上一帧与其 matcher/缓存。
    frame_hash: u64 = 0,
    frame_hash_valid: bool = false,
    /// 新帧相对上一帧的采样运动量（16×9 网格中变化格数，0=静止；
    /// 供战斗 unknown 分支只在静止/低频画面做全量提示页探测）。
    frame_motion: u16 = 0,
    /// 逐次 [match]/[ocr] 技术日志开关（AUTOMATION_RECOG_LOG=1 开启；默认关，只保留任务汇总）。
    recog_log: bool = false,
    /// 跨帧 OCR 备忘录（固定容量，满时淘汰最旧项）。
    ocr_memo: [48]OcrMemoEntry = undefined,
    ocr_memo_count: usize = 0,
    /// 跨帧模板匹配备忘录（环形淘汰；缩放模板被淘汰时整体清空）。
    match_memo: [128]MatchMemoEntry = undefined,
    match_memo_count: usize = 0,
    match_memo_next: usize = 0,
    /// 与 TemplateStore 淘汰/reload 世代对拍：发现淘汰时清空引用模板指针的缓存。
    tmpl_epoch: u64 = 0,

    pub fn monoMs(self: *const Context) i64 {
        return @intCast(@divTrunc(nowNs(self.deps.io), 1_000_000));
    }

    /// 当前帧相对上一帧的采样运动格数（16×9，0=画面静止）。
    pub fn frameMotionCells(self: *const Context) u16 {
        return self.frame_motion;
    }

    /// 帧序号（换帧递增；画面未变时不递增）。
    pub fn frameGeneration(self: *const Context) u64 {
        return self.frame_gen;
    }

    pub fn recogLogEnabled(self: *const Context) bool {
        return self.recog_log;
    }

    pub fn takePerf(self: *const Context) PerfSnapshot {
        if (self.deps.perf) |p| return p.take();
        return .{};
    }

    /// 记录一个通用任务周期的各阶段耗时（ms）与自定义计数器。
    /// 仅做原子累加，无分配/无 I/O；各槽位语义由游戏包约定。
    pub fn recordCycle(
        self: *const Context,
        total_ms: i64,
        phase_ms: []const i64,
        counters: []const u32,
    ) void {
        const p = self.deps.perf orelse return;
        const ns = struct {
            fn conv(ms: i64) u64 {
                return @intCast(@as(u128, @intCast(@max(0, ms))) * std.time.ns_per_ms);
            }
        }.conv;
        _ = p.cycle_ns.fetchAdd(ns(total_ms), .monotonic);
        const np = @min(phase_ms.len, api_mod.max_perf_phases);
        for (0..np) |i| {
            _ = p.cycle_phase_ns[i].fetchAdd(ns(phase_ms[i]), .monotonic);
        }
        const nc = @min(counters.len, api_mod.max_perf_counters);
        for (0..nc) |i| {
            _ = p.cycle_counters[i].fetchAdd(counters[i], .monotonic);
        }
        _ = p.cycle_count.fetchAdd(1, .monotonic);
    }

    pub fn init(deps: Deps) Context {
        var d = deps;
        if (d.interval_ms == 0) d.interval_ms = 300;
        const cache = d.allocator.create(RecoCache) catch @panic("Context: 帧内识别缓存分配失败");
        cache.* = .{};
        var workers: usize = 2;
        if (env.getAlloc(d.allocator, "AUTOMATION_MATCH_WORKERS")) |v| {
            defer d.allocator.free(v);
            workers = std.fmt.parseInt(usize, v, 10) catch 2;
        }
        workers = @min(@max(workers, 1), 4);
        var min_pixels: u64 = 32768;
        if (env.getAlloc(d.allocator, "AUTOMATION_MATCH_MIN_PIXELS")) |v| {
            defer d.allocator.free(v);
            min_pixels = std.fmt.parseInt(u64, v, 10) catch 32768;
        }
        var ocv_threads: i32 = 1;
        if (env.getAlloc(d.allocator, "AUTOMATION_OCV_THREADS")) |v| {
            defer d.allocator.free(v);
            ocv_threads = std.fmt.parseInt(i32, v, 10) catch 1;
        }
        var recog_log = false;
        if (env.getAlloc(d.allocator, "AUTOMATION_RECOG_LOG")) |v| {
            defer d.allocator.free(v);
            recog_log = std.mem.eql(u8, v, "1") or
                std.ascii.eqlIgnoreCase(v, "true") or
                std.ascii.eqlIgnoreCase(v, "on");
        }
        return .{
            .deps = d,
            .cache = cache,
            .recog_log = recog_log,
            .pool = MatchPool.init(d.allocator, d.io, if (workers > 1) workers - 1 else 0),
            .resized = ResizedCache.init(d.allocator),
            .match_workers = workers,
            .match_min_pixels = min_pixels,
            .ocv_threads = ocv_threads,
        };
    }

    pub fn deinit(self: *Context) void {
        if (self.user_data) |ud| {
            if (self.user_data_deinit_fn) |f| f(self.deps.allocator, ud);
            self.user_data = null;
            self.user_data_deinit_fn = null;
        }
        self.pool.deinit();
        self.resized.deinit();
        if (self.ocv) |m| {
            m.deinit();
            self.deps.allocator.destroy(m);
        }
        self.cache.deinit(self.deps.allocator);
        self.deps.allocator.destroy(self.cache);
        var mi: usize = 0;
        while (mi < self.ocr_memo_count) : (mi += 1) {
            if (self.ocr_memo[mi].text.len > 0) self.deps.allocator.free(self.ocr_memo[mi].text);
            self.ocr_memo[mi] = .{};
        }
        self.ocr_memo_count = 0;
        if (self.frame_img) |*f| {
            if (f.pix.len > 0) self.deps.allocator.free(f.pix);
        }
        if (self.capture_buf) |*b| {
            if (b.pix.len > 0) self.deps.allocator.free(b.pix);
        }
        if (self.fit_buf) |*b| {
            if (b.pix.len > 0) self.deps.allocator.free(b.pix);
        }
        self.* = undefined;
    }

    /// 按需取得当前帧 matcher：新帧第一次需要模板匹配时才做整帧 RGBA→RGB；
    /// ABI v3 优先复用 shim 的 Hay 缓冲（ocv_update），旧 DLL 回退重建。
    pub fn ocvReady(self: *const Context) ?*opencv_shim.Matcher {
        const ctx = @constCast(self);
        const hay = if (ctx.frame_img) |*f| f else return null;
        if (ctx.ocv) |m| {
            if (!ctx.ocv_dirty) return m;
            if (m.updateHay(hay)) {
                ctx.ocv_dirty = false;
                return m;
            }
            m.deinit();
            ctx.deps.allocator.destroy(m);
            ctx.ocv = null;
        } else if (!ctx.ocv_dirty) {
            return null;
        }
        ctx.ocv_dirty = false;
        if (!opencv_shim.supported) return null;
        const api = opencv_shim.load(ctx.deps.io, ctx.deps.allocator, null) catch {
            ctx.log("error", "OpenCV shim 不可用：识别/缩放/裁剪均 fail-closed（不再回退纯 Zig）");
            return null;
        };
        const m = ctx.deps.allocator.create(opencv_shim.Matcher) catch return null;
        m.* = opencv_shim.Matcher.init(ctx.deps.allocator, api, hay, ctx.ocv_threads) catch {
            ctx.deps.allocator.destroy(m);
            ctx.log("error", "OpenCV Matcher 初始化失败：识别 fail-closed");
            return null;
        };
        ctx.ocv = m;
        return m;
    }

    /// 当前帧（未 Refresh 时为 null）。
    pub fn frame(self: *const Context) ?*const vision.RgbaImage {
        if (self.frame_img) |*f| return f;
        return null;
    }

    /// 抓取新一帧、归一化到 1280x720 后设为当前帧（并回调引擎刷新预览）。
    /// 返回值指向 Context 内部帧，下一次 Refresh 后失效。
    /// 帧缓冲双缓冲复用：capture_buf（原始采集）/ fit_buf（非标准分辨率缩放暂存）
    /// 与 frame_img 在换帧时交换，稳态下不再逐帧分配整帧像素缓冲。
    pub fn refresh(self: *Context) device.CallError!*const vision.RgbaImage {
        const t0 = nowNs(self.deps.io);
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        const alloc = self.deps.allocator;
        if (self.capture_buf == null) self.capture_buf = .{ .width = 0, .height = 0, .pix = &.{} };
        const cap: *vision.RgbaImage = &self.capture_buf.?;
        // MuMu 原始帧是 bottom-up；若设备提供 raw 抓帧且 shim 支持 resize_flipped，
        // 直接在缩放后翻转 1280x720 目标，省掉每帧 14.7 MB 全分辨率翻转拷贝。
        const raw_api: ?*const opencv_shim.Api = if (dev.supportsRawScreenshot())
            (opencv_shim.load(self.deps.io, alloc, null) catch null)
        else
            null;
        const use_raw_flip = raw_api != null and raw_api.?.resize_flipped != null;
        var captured_raw = false;
        const tc0 = nowNs(self.deps.io);
        if (use_raw_flip) {
            captured_raw = try dev.screenshotRawInto(alloc, cap);
        }
        if (!captured_raw and !(try dev.screenshotInto(alloc, cap))) {
            const raw = try dev.screenshot(alloc);
            if (cap.pix.len > 0) alloc.free(cap.pix);
            cap.* = raw;
        }
        // 设备抓帧耗时（监控拆分口径）：其余（缩放/哈希/换帧）归入后处理。
        const capture_dt: u64 = @intCast(@max(0, nowNs(self.deps.io) - tc0));
        var candidate: *vision.RgbaImage = undefined;
        if (captured_raw) {
            if (self.fit_buf == null) self.fit_buf = .{ .width = 0, .height = 0, .pix = &.{} };
            const fit = &self.fit_buf.?;
            opencv_shim.resizeRgbaFlippedInto(raw_api.?, alloc, cap, vision.standard_width, vision.standard_height, fit) catch return error.BadFrame;
            candidate = fit;
        } else if (cap.width == vision.standard_width and cap.height == vision.standard_height) {
            candidate = cap;
        } else {
            // 归一化也走 OpenCV，不再回退 vision.fit 的纯 Zig 插值；输出复用 fit_buf。
            if (self.fit_buf == null) self.fit_buf = .{ .width = 0, .height = 0, .pix = &.{} };
            const fit = &self.fit_buf.?;
            const api = opencv_shim.load(self.deps.io, alloc, null) catch return error.BadFrame;
            opencv_shim.resizeRgbaInto(api, alloc, cap, vision.standard_width, vision.standard_height, fit) catch return error.BadFrame;
            candidate = fit;
        }
        const cand = candidate;
        const h = frameHash(cand);
        if (self.frame_hash_valid and h == self.frame_hash and self.frame_img != null and
            self.frame_img.?.width == cand.width and self.frame_img.?.height == cand.height and
            std.mem.eql(u8, self.frame_img.?.pix, cand.pix))
        {
            // 采样哈希先筛，整帧 memcmp 确认（避免小改动落在采样间隔外误跳过）。
            // 像素未变：保留旧帧、matcher 与帧内缓存；候选缓冲留作下次复写。
            self.frame_motion = 0;
            // 预览调度需要按时间节拍取当前帧（即使画面静止），回调内部先做零成本门控。
            self.deps.on_frame_fn(self.deps.on_frame_ptr, &self.frame_img.?);
            if (self.deps.perf) |p| {
                _ = p.frame_skip_count.fetchAdd(1, .monotonic);
                _ = p.refresh_all_ns.fetchAdd(@intCast(@max(0, nowNs(self.deps.io) - t0)), .monotonic);
                _ = p.capture_ns.fetchAdd(capture_dt, .monotonic);
            }
            return &self.frame_img.?;
        }
        const next_motion: u16 = if (self.frame_img) |*old| motionCellsBetween(old, cand) else 0;
        self.frame_hash = h;
        self.frame_hash_valid = true;
        // 双缓冲交换：候选帧进 frame_img，旧帧缓冲留作下一次抓帧/缩放暂存。
        if (self.frame_img) |*old| {
            const tmp = old.*;
            old.* = cand.*;
            cand.* = tmp;
        } else {
            self.frame_img = cand.*;
            cand.* = .{ .width = 0, .height = 0, .pix = &.{} };
        }
        self.frame_gen += 1;
        self.frame_motion = next_motion;
        // 换帧：帧内识别缓存与同帧 ROI 指纹缓存立即失效（Maa InferenceCache 同款语义）。
        self.cache.clear(alloc);
        self.clearRoiFpCache();
        self.deps.on_frame_fn(self.deps.on_frame_ptr, &self.frame_img.?);
        // 延迟到首次模板匹配再更新 RGB 缓冲（OCR-only/预览不白做整帧转换）。
        self.ocv_dirty = true;
        const dt: u64 = @intCast(@max(0, nowNs(self.deps.io) - t0));
        if (self.deps.perf) |p| {
            _ = p.refresh_count.fetchAdd(1, .monotonic);
            _ = p.refresh_ns.fetchAdd(dt, .monotonic);
            _ = p.refresh_all_ns.fetchAdd(dt, .monotonic);
            _ = p.capture_ns.fetchAdd(capture_dt, .monotonic);
        }
        return &self.frame_img.?;
    }

    fn clearRoiFpCache(self: *Context) void {
        self.roi_fp_count = 0;
    }

    /// 当前帧 ROI 像素指纹（同帧同区域只算一次，换帧/换缓冲自动失效）；
    /// 供模板匹配与 OCR 跨帧备忘录复用，区域越界返回 null（不缓存）。
    fn roiFpCached(self: *Context, img: *const vision.RgbaImage, r: vision.Rect) ?u64 {
        const ptr = @intFromPtr(img.pix.ptr);
        if (self.roi_fp_gen != self.frame_gen or self.roi_fp_ptr != ptr or self.roi_fp_len != img.pix.len) {
            self.roi_fp_count = 0;
            self.roi_fp_gen = self.frame_gen;
            self.roi_fp_ptr = ptr;
            self.roi_fp_len = img.pix.len;
        }
        var i: usize = 0;
        while (i < self.roi_fp_count) : (i += 1) {
            const e = self.roi_fp_cache[i];
            if (e.region.x == r.x and e.region.y == r.y and e.region.w == r.w and e.region.h == r.h) return e.fp;
        }
        const fp = roiFingerprint(img, r) orelse return null;
        if (self.roi_fp_count < self.roi_fp_cache.len) {
            self.roi_fp_cache[self.roi_fp_count] = .{ .region = r, .fp = fp };
            self.roi_fp_count += 1;
        }
        return fp;
    }

    // ---- 设备动作（坐标为 1280x720 空间下的归一化值 0..1） ----

    pub fn tap(self: *const Context, x: f64, y: f64) device.CallError!void {
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        if (self.deps.perf) |p| _ = p.tap_count.fetchAdd(1, .monotonic);
        return dev.tap(x, y);
    }

    pub fn swipe(self: *const Context, x1: f64, y1: f64, x2: f64, y2: f64, ms: i32) device.CallError!void {
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        return dev.swipe(x1, y1, x2, y2, ms);
    }

    /// 滑动到终点后保持按住 hold_ms 毫秒再抬手（无 end_hold 能力的设备回退为 swipe + 等待）。
    pub fn swipeHold(self: *const Context, x1: f64, y1: f64, x2: f64, y2: f64, ms: i32, hold_ms: i32) device.CallError!void {
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        if (try dev.swipeHold(x1, y1, x2, y2, ms, hold_ms)) return;
        try dev.swipe(x1, y1, x2, y2, ms);
        if (hold_ms > 0) _ = self.sleepMs(@intCast(hold_ms));
    }

    /// 先按住 hold_ms 再拖动到终点；不支持该能力的设备回退普通 swipe。
    pub fn dragHold(self: *const Context, x1: f64, y1: f64, x2: f64, y2: f64, hold_ms: i32, ms: i32) device.CallError!void {
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        if (try dev.dragHold(x1, y1, x2, y2, hold_ms, ms)) return;
        try dev.swipe(x1, y1, x2, y2, ms);
    }

    pub fn touchDown(self: *const Context, x: f64, y: f64) device.CallError!void {
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        if (try dev.touchDown(x, y)) return;
        return error.NotImplemented;
    }
    pub fn touchMove(self: *const Context, x: f64, y: f64) device.CallError!void {
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        if (try dev.touchMove(x, y)) return;
        return error.NotImplemented;
    }
    pub fn touchUp(self: *const Context) device.CallError!void {
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        if (try dev.touchUp()) return;
        return error.NotImplemented;
    }

    pub fn key(self: *const Context, android_key: i32) device.CallError!void {
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        return dev.key(android_key);
    }

    pub fn text(self: *const Context, s: []const u8) device.CallError!void {
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        return dev.text(s);
    }

    pub fn launchApp(self: *const Context, pkg: []const u8) device.CallError!void {
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        return dev.launchApp(pkg);
    }

    pub fn stopApp(self: *const Context, pkg: []const u8) device.CallError!void {
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        return dev.stopApp(pkg);
    }

    // ---- 识别（基于当前帧，一帧多问） ----

    /// 用模板对象取同帧原始匹配（与阈值无关）；cacheable=false 用于临时模板
    /// （指针生命周期只到本次调用，不能进帧缓存）。
    fn matchMemoFind(self: *const Context, tmpl: *const vision.Template, region: vision.Rect, fp: u64) ?CachedMatch {
        var i: usize = 0;
        while (i < self.match_memo_count) : (i += 1) {
            const e = self.match_memo[i];
            if (e.tmpl == tmpl and e.fp == fp and e.region.x == region.x and e.region.y == region.y and
                e.region.w == region.w and e.region.h == region.h)
            {
                return .{ .tmpl = tmpl, .region = region, .score = e.score, .x = e.x, .y = e.y };
            }
        }
        return null;
    }

    fn matchMemoPut(self: *Context, tmpl: *const vision.Template, region: vision.Rect, fp: u64, score: f64, x: i32, y: i32) void {
        var i: usize = 0;
        while (i < self.match_memo_count) : (i += 1) {
            const e = &self.match_memo[i];
            if (e.tmpl == tmpl and e.region.x == region.x and e.region.y == region.y and
                e.region.w == region.w and e.region.h == region.h)
            {
                e.fp = fp;
                e.score = score;
                e.x = x;
                e.y = y;
                return;
            }
        }
        const idx = if (self.match_memo_count < self.match_memo.len) blk: {
            const k = self.match_memo_count;
            self.match_memo_count += 1;
            break :blk k;
        } else blk: {
            const k = self.match_memo_next;
            self.match_memo_next = (self.match_memo_next + 1) % self.match_memo.len;
            break :blk k;
        };
        self.match_memo[idx] = .{ .tmpl = tmpl, .region = region, .fp = fp, .score = score, .x = x, .y = y };
    }

    fn clearMatchMemo(self: *Context) void {
        self.match_memo_count = 0;
        self.match_memo_next = 0;
    }

    fn syncTemplateEpoch(self: *const Context) void {
        const store = self.deps.templates orelse return;
        const ep = store.evictionEpoch();
        if (ep == self.tmpl_epoch) return;
        const me = @constCast(self);
        me.cache.clearMatches();
        me.clearMatchMemo();
        me.tmpl_epoch = ep;
    }

    /// 缩放模板淘汰前局部失效：仅移除引用该模板的帧匹配缓存与跨帧 memo，
    /// 不再清空全场缓存而误伤其他模板。
    fn forgetTemplate(self: *Context, tmpl: *const vision.Template) void {
        var i: usize = 0;
        while (i < self.cache.match_count) {
            if (self.cache.matches[i].tmpl == tmpl) {
                var j = i;
                while (j + 1 < self.cache.match_count) : (j += 1) {
                    self.cache.matches[j] = self.cache.matches[j + 1];
                }
                self.cache.match_count -= 1;
            } else {
                i += 1;
            }
        }
        i = 0;
        while (i < self.match_memo_count) : (i += 1) {
            if (self.match_memo[i].tmpl == tmpl) self.match_memo[i] = .{};
        }
    }

    /// 图像识别日志（仅技术文件）：记录查询区域、实际命中位置/分数与耗时，供后续收缩识别区域分析。
    fn logMatchEvent(
        self: *const Context,
        op: []const u8,
        name: []const u8,
        region: vision.Rect,
        thr: f64,
        score: f64,
        x: i32,
        y: i32,
        tw: u32,
        th: u32,
        hit_flag: u8,
        calc: usize,
        total: usize,
        ms: f64,
    ) void {
        if (!self.recog_log) return;
        const area: i64 = @as(i64, @max(region.w, 0)) * @as(i64, @max(region.h, 0));
        const full: u8 = if (region.x == 0 and region.y == 0 and
            region.w >= @as(i32, @intCast(vision.standard_width)) and
            region.h >= @as(i32, @intCast(vision.standard_height))) 1 else 0;
        const cx = x + @divTrunc(@as(i32, @intCast(tw)), 2);
        const cy = y + @divTrunc(@as(i32, @intCast(th)), 2);
        const nm = if (name.len > 0) name else "-";
        self.techLogf(
            "info",
            "[match] op={s} fg={d} name={s} r={d},{d},{d},{d} ra={d} full={d} thr={d:.3} sc={d:.4} hit={d} tl={d},{d} ts={d},{d} ctr={d},{d} calc={d} n={d} ms={d:.2}",
            .{ op, self.frame_gen, nm, region.x, region.y, region.w, region.h, area, full, thr, score, hit_flag, x, y, tw, th, cx, cy, calc, total, ms },
        );
    }

    /// OCR 识别日志（仅技术文件）：记录 ROI、识别文本与耗时。
    fn logOcrEvent(self: *const Context, op: []const u8, region: vision.Rect, raw_text: []const u8, src: []const u8, ms: f64) void {
        if (!self.recog_log) return;
        var clean: [120]u8 = undefined;
        var n: usize = 0;
        for (raw_text) |ch| {
            if (n >= clean.len) break;
            clean[n] = switch (ch) {
                '\n', '\r', '\t' => ' ',
                '"' => '\'',
                else => if (ch < 0x20) ' ' else ch,
            };
            n += 1;
        }
        const area: i64 = @as(i64, @max(region.w, 0)) * @as(i64, @max(region.h, 0));
        const full: u8 = if (region.x == 0 and region.y == 0 and
            region.w >= @as(i32, @intCast(vision.standard_width)) and
            region.h >= @as(i32, @intCast(vision.standard_height))) 1 else 0;
        self.techLogf(
            "info",
            "[ocr] op={s} fg={d} r={d},{d},{d},{d} ra={d} full={d} src={s} len={d} ms={d:.2} text=\"{s}\"",
            .{ op, self.frame_gen, region.x, region.y, region.w, region.h, area, full, src, raw_text.len, ms, clean[0..n] },
        );
    }

    fn rawTemplate(self: *const Context, tmpl: *const vision.Template, region: vision.Rect, cacheable: bool, log_op: []const u8, log_thr: f64) CachedMatch {
        const ctx = @constCast(self);
        var fp: ?u64 = null;
        if (cacheable) {
            self.syncTemplateEpoch();
            if (self.cache.findMatch(tmpl, region)) |c| {
                if (self.deps.perf) |p| _ = p.match_cache_hit.fetchAdd(1, .monotonic);
                return c;
            }
            if (self.frame()) |img| {
                fp = ctx.roiFpCached(img, region);
                if (fp) |h| {
                    if (self.matchMemoFind(tmpl, region, h)) |c| {
                        if (self.deps.perf) |p| _ = p.match_cache_hit.fetchAdd(1, .monotonic);
                        self.cache.putMatch(tmpl, region, c.score, c.x, c.y);
                        return c;
                    }
                }
            }
        }
        const m = self.ocvReady() orelse return .{ .tmpl = tmpl, .region = region };
        const t0 = nowNs(self.deps.io);
        m.prepareTemplate(tmpl);
        const r = m.match(tmpl, region);
        const ms: f64 = @as(f64, @floatFromInt(@max(0, nowNs(self.deps.io) - t0))) / 1_000_000.0;
        const score = if (std.math.isFinite(r.score)) r.score else 2.0;
        if (cacheable) {
            self.cache.putMatch(tmpl, region, score, r.x, r.y);
            if (fp) |h| ctx.matchMemoPut(tmpl, region, h, score, r.x, r.y);
        }
        const hit_flag: u8 = if (log_thr > 0) (if (score < log_thr) 1 else 0) else 2;
        self.logMatchEvent(log_op, tmpl.name, region, log_thr, score, r.x, r.y, tmpl.width, tmpl.height, hit_flag, 1, 1, ms);
        return .{ .tmpl = tmpl, .region = region, .score = score, .x = r.x, .y = r.y };
    }

    fn infoFromCached(tmpl: *const vision.Template, c: CachedMatch, thr: f64) MatchInfo {
        return .{
            .score = c.score,
            .x = c.x,
            .y = c.y,
            .hit = hitFromTopLeft(tmpl, c.score, c.x, c.y, thr),
        };
    }

    /// 内部：按名字匹配；帧内缓存命中时不再调用 OpenCV；统计与日志语义保持不变。
    fn matchInfoInnerEx(self: *const Context, name: []const u8, region: vision.Rect, threshold: f64, log_missing: bool) MatchInfo {
        const t0 = nowNs(self.deps.io);
        defer {
            const dt: u64 = @intCast(@max(0, nowNs(self.deps.io) - t0));
            if (self.deps.perf) |p| {
                _ = p.match_count.fetchAdd(1, .monotonic);
                _ = p.match_ns.fetchAdd(dt, .monotonic);
            }
        }
        _ = self.frame() orelse return .{};
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        const store = self.deps.templates orelse {
            if (log_missing) self.log("warn", "模板库未配置");
            return .{};
        };
        const tmpl = store.load(name) catch {
            if (log_missing) self.logf("warn", "模板 {s} 不可用", .{name});
            return .{};
        };
        const c = self.rawTemplate(tmpl, region, true, "m", thr);
        return infoFromCached(tmpl, c, thr);
    }

    fn matchInfoInner(self: *const Context, name: []const u8, region: vision.Rect, threshold: f64) MatchInfo {
        return self.matchInfoInnerEx(name, region, threshold, true);
    }

    /// 静默版：模板缺失不告警（Detect 等批量探测避免逐帧刷日志）。
    pub fn matchInfoQuiet(self: *const Context, name: []const u8, region: vision.Rect, threshold: f64) MatchInfo {
        return self.matchInfoInnerEx(name, region, threshold, false);
    }

    /// 单模板匹配详情：分数与命中中心（hit 仅在 score < threshold 时 found）。
    pub fn matchInfo(self: *const Context, name: []const u8, region: vision.Rect, threshold: f64) MatchInfo {
        return self.matchInfoInner(name, region, threshold);
    }

    /// 单模板分数（阈值无关，走同帧缓存）。
    pub fn matchScore(self: *const Context, name: []const u8, region: vision.Rect) f64 {
        return self.matchInfoInnerEx(name, region, 0.05, false).score;
    }

    /// 已持有稳定模板指针的匹配（如 Detect 的从者切片/职阶缓存），走同帧缓存。
    pub fn matchInfoTemplate(self: *const Context, tmpl: *const vision.Template, region: vision.Rect, threshold: f64) MatchInfo {
        const t0 = nowNs(self.deps.io);
        defer {
            const dt: u64 = @intCast(@max(0, nowNs(self.deps.io) - t0));
            if (self.deps.perf) |p| {
                _ = p.match_count.fetchAdd(1, .monotonic);
                _ = p.match_ns.fetchAdd(dt, .monotonic);
            }
        }
        _ = self.frame() orelse return .{};
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        if (tmpl.prepared == null) {
            if (self.ocvReady()) |m| m.prepareTemplate(tmpl);
        }
        const c = self.rawTemplate(tmpl, region, true, "mt", thr);
        return infoFromCached(tmpl, c, thr);
    }

    /// 只取分数，模板指针必须稳定（调用方缓存持有）。
    pub fn matchScoreTemplate(self: *const Context, tmpl: *const vision.Template, region: vision.Rect) f64 {
        return self.matchInfoTemplate(tmpl, region, 0.05).score;
    }

    /// 临时模板（本帧裁剪生成后立即释放）匹配：不进帧缓存，避免指针复用串值。
    pub fn matchEphemeralTemplate(self: *const Context, tmpl: *const vision.Template, region: vision.Rect) f64 {
        _ = self.frame() orelse return 2.0;
        const c = self.rawTemplate(tmpl, region, false, "me", 0.0);
        return c.score;
    }

    /// 用命名模板在区域内匹配（SQDIFF_NORMED + alpha mask）；threshold<=0 用 0.05。
    /// 模板不可用只告警并返回未命中（不让识别失败拖垮任务循环）。
    pub fn match(self: *const Context, name: []const u8, region: vision.Rect, threshold: f64) MatchHit {
        return self.matchInfoInner(name, region, threshold).hit;
    }

    /// 多目标模板匹配（需要 OpenCV shim ABI v7 的 ocv_match_all）；返回阈值内命中数。
    /// out 每项 x/y 为模板左上角、score 为 SQDIFF_NORMED；结果按 y/x 排序。
    pub fn matchAll(self: *const Context, name: []const u8, region: vision.Rect, threshold: f64, out: []vision.MatchBox) MatchAllError!usize {
        _ = self.frame() orelse return error.NoFrame;
        const store = self.deps.templates orelse return error.TemplateUnavailable;
        const tmpl = store.load(name) catch return error.TemplateUnavailable;
        const m = self.ocvReady() orelse return error.OpenCvUnavailable;
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        const t0 = nowNs(self.deps.io);
        m.prepareTemplate(tmpl);
        const n = m.matchAll(tmpl, region, thr, out) orelse return error.MatchAllUnavailable;
        const dt: u64 = @intCast(@max(0, nowNs(self.deps.io) - t0));
        if (self.deps.perf) |p| {
            _ = p.match_count.fetchAdd(1, .monotonic);
            _ = p.match_ns.fetchAdd(dt, .monotonic);
        }
        return n;
    }

    /// 当前帧指定区域亮度/饱和度均值与中位数（0..255）；越界或无效返回 null。
    pub fn imageStats(self: *const Context, region: vision.Rect) ?ImageStats {
        const img = self.frame() orelse return null;
        const x0: i32 = @max(region.x, 0);
        const y0: i32 = @max(region.y, 0);
        const x1: i32 = @intCast(@min(@as(i64, region.x) + region.w, @as(i64, img.width)));
        const y1: i32 = @intCast(@min(@as(i64, region.y) + region.h, @as(i64, img.height)));
        if (x1 <= x0 or y1 <= y0) return null;
        var hist_l: [256]u32 = @splat(0);
        var hist_s: [256]u32 = @splat(0);
        var hist_v: [256]u32 = @splat(0);
        var sum_l: u64 = 0;
        var sum_s: u64 = 0;
        var sum_v: u64 = 0;
        var count: usize = 0;
        var y: i32 = y0;
        while (y < y1) : (y += 1) {
            var x: i32 = x0;
            while (x < x1) : (x += 1) {
                const idx = (@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4;
                const r: u32 = img.pix[idx];
                const g: u32 = img.pix[idx + 1];
                const b: u32 = img.pix[idx + 2];
                const maxv: u32 = @max(r, @max(g, b));
                const minv: u32 = @min(r, @min(g, b));
                const luma: u32 = @min(255, (299 * r + 587 * g + 114 * b + 500) / 1000);
                const sat: u32 = if (maxv == 0) 0 else ((maxv - minv) * 255 + maxv / 2) / maxv;
                const val: u32 = maxv;
                hist_l[luma] += 1;
                hist_s[sat] += 1;
                hist_v[val] += 1;
                sum_l += luma;
                sum_s += sat;
                sum_v += val;
                count += 1;
            }
        }
        if (count == 0) return null;
        return .{
            .pixels = count,
            .mean_luma = @as(f64, @floatFromInt(sum_l)) / @as(f64, @floatFromInt(count)),
            .median_luma = histMedian(&hist_l, count),
            .mean_sat = @as(f64, @floatFromInt(sum_s)) / @as(f64, @floatFromInt(count)),
            .median_sat = histMedian(&hist_s, count),
            .mean_val = @as(f64, @floatFromInt(sum_v)) / @as(f64, @floatFromInt(count)),
            .median_val = histMedian(&hist_v, count),
        };
    }

    fn histMedian(hist: *const [256]u32, count: usize) f64 {
        const target: u64 = (@as(u64, count) + 1) / 2;
        var acc: u64 = 0;
        var i: usize = 0;
        while (i < hist.len) : (i += 1) {
            acc += hist[i];
            if (acc >= target) return @floatFromInt(i);
        }
        return 255;
    }

    /// 当前帧 ROI 指纹（FNV-1a 64，8 字节步进）；用于列表/画面稳定判定，越界返回 null。
    pub fn imageFingerprint(self: *const Context, region: vision.Rect) ?u64 {
        const img = self.frame() orelse return null;
        return roiFingerprint(img, region);
    }

    /// 有界批量执行：调用线程准备模板并派发给常驻池（默认总并发 2，可调至 4）。
    /// 每个模板结果写回原始下标；只有搜索像素总量达到门槛才并发（ok-script 32768）。
    fn runBatch(
        self: *const Context,
        m: *opencv_shim.Matcher,
        tmpls: []const ?*const vision.Template,
        indices: []const usize,
        scores: []f64,
        xs: []i32,
        ys: []i32,
        region: vision.Rect,
    ) void {
        if (indices.len == 0) return;
        for (indices) |i| {
            if (tmpls[i]) |t| m.prepareTemplate(t);
        }
        const rw: u64 = @intCast(@max(region.w, 0));
        const rh: u64 = @intCast(@max(region.h, 0));
        const total_pixels = rw * rh * @as(u64, @intCast(indices.len));
        if (self.match_workers > 1 and indices.len > 1 and total_pixels >= self.match_min_pixels) {
            var task = MatchTask{
                .templates = tmpls,
                .indices = indices,
                .scores = scores,
                .xs = xs,
                .ys = ys,
                .region = region,
            };
            self.pool.run(m, &task);
            if (self.deps.perf) |p| _ = p.batch_parallel_count.fetchAdd(1, .monotonic);
        } else {
            var task = MatchTask{
                .templates = tmpls,
                .indices = indices,
                .scores = scores,
                .xs = xs,
                .ys = ys,
                .region = region,
            };
            task.run(m);
        }
    }

    /// 多模板 best-score：返回分数最小的命名下标（低于阈值才算命中）。
    /// 语义与串行逐模板 argmin 完全一致；只对未命中帧缓存的模板做有界并发。
    pub fn bestMatchIndex(self: *const Context, names: []const []const u8, region: vision.Rect, threshold: f64) ?usize {
        const n = names.len;
        if (n == 0) return null;
        _ = self.frame() orelse return null;
        const t_start = nowNs(self.deps.io);
        if (self.deps.perf) |p| _ = p.batch_count.fetchAdd(1, .monotonic);
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        const store = self.deps.templates orelse return null;
        const m = self.ocvReady() orelse {
            self.log("error", "OpenCV shim 不可用，识别 fail-closed");
            return null;
        };

        if (n > 64) {
            var best: f64 = 2.0;
            var best_idx: ?usize = null;
            for (names, 0..) |name, i| {
                const d = self.matchInfoInner(name, region, thr);
                if (d.score < best) {
                    best = d.score;
                    best_idx = i;
                }
            }
            if (best_idx == null or best >= thr) return null;
            return best_idx;
        }

        var scores: [64]f64 = @splat(2.0);
        var xs: [64]i32 = @splat(0);
        var ys: [64]i32 = @splat(0);
        var tmpls: [64]?*const vision.Template = @splat(null);
        defer for (tmpls[0..n]) |ot| {
            if (ot) |t| store.releaseLease(t);
        };
        var need: [64]usize = undefined;
        var need_count: usize = 0;
        for (names[0..n], 0..) |name, i| {
            tmpls[i] = store.loadLease(name) catch null;
        }
        self.syncTemplateEpoch();
        for (0..n) |i| {
            if (tmpls[i]) |t| {
                if (self.cache.findMatch(t, region)) |c| {
                    if (self.deps.perf) |p| _ = p.match_cache_hit.fetchAdd(1, .monotonic);
                    scores[i] = c.score;
                    xs[i] = c.x;
                    ys[i] = c.y;
                } else {
                    need[need_count] = i;
                    need_count += 1;
                }
            }
        }
        if (need_count > 0) {
            self.runBatch(m, tmpls[0..n], need[0..need_count], scores[0..n], xs[0..n], ys[0..n], region);
            var k: usize = 0;
            while (k < need_count) : (k += 1) {
                const i = need[k];
                self.cache.putMatch(tmpls[i].?, region, scores[i], xs[i], ys[i]);
            }
        }

        var best: f64 = 2.0;
        var best_idx: ?usize = null;
        for (0..n) |i| {
            if (scores[i] < best) {
                best = scores[i];
                best_idx = i;
            }
        }
        const ms: f64 = @as(f64, @floatFromInt(@max(0, nowNs(self.deps.io) - t_start))) / 1_000_000.0;
        if (best_idx) |bi| {
            var tw: u32 = 0;
            var th: u32 = 0;
            if (tmpls[bi]) |t| {
                tw = t.width;
                th = t.height;
            }
            self.logMatchEvent("mb", names[bi], region, thr, best, xs[bi], ys[bi], tw, th, if (best < thr) 1 else 0, need_count, n, ms);
        } else {
            self.logMatchEvent("mb", "-", region, thr, 2.0, 0, 0, 0, 0, 0, need_count, n, ms);
        }
        if (best_idx == null or best >= thr) return null;
        return best_idx;
    }

    pub const EarlyBest = struct { index: ?usize = null, score: f64 = std.math.inf(f64), x: i32 = 0, y: i32 = 0 };

    fn foldEarly(scores: []const f64, early_stop: f64) EarlyBest {
        var best_idx: ?usize = null;
        var best: f64 = std.math.inf(f64);
        for (scores, 0..) |s, i| {
            if (s < best) {
                best = s;
                best_idx = i;
                if (early_stop > 0 and best < early_stop) break;
            }
        }
        return .{ .index = best_idx, .score = best };
    }

    /// Detect.selectBestEarly 的并发版：先批量算出所有候选分数（帧缓存 + 有界并发），
    /// 再严格按输入顺序折叠 early_stop，结果与原串行提前退出逐字一致。
    /// 返回 argmin 下标与分数（未命中阈值也返回 score，调用方判定阈值）。
    pub fn selectBestEarly(self: *const Context, names: []const []const u8, region: vision.Rect, threshold: f64, early_stop: f64) EarlyBest {
        const n = names.len;
        if (n == 0) return .{};
        _ = self.frame() orelse return .{};
        const t_start = nowNs(self.deps.io);
        if (self.deps.perf) |p| _ = p.batch_count.fetchAdd(1, .monotonic);
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        const store = self.deps.templates orelse return .{};
        const m = self.ocvReady() orelse {
            self.log("error", "OpenCV shim 不可用，识别 fail-closed");
            return .{};
        };
        if (n > 64) {
            var best: f64 = std.math.inf(f64);
            var best_idx: ?usize = null;
            var best_x: i32 = 0;
            var best_y: i32 = 0;
            for (names, 0..) |name, i| {
                const d = self.matchInfoInnerEx(name, region, thr, false);
                if (d.score < best) {
                    best = d.score;
                    best_idx = i;
                    best_x = d.x;
                    best_y = d.y;
                    if (early_stop > 0 and best < early_stop) break;
                }
            }
            return .{ .index = best_idx, .score = best, .x = best_x, .y = best_y };
        }
        var scores: [64]f64 = @splat(2.0);
        var xs: [64]i32 = @splat(0);
        var ys: [64]i32 = @splat(0);
        var tmpls: [64]?*const vision.Template = @splat(null);
        defer for (tmpls[0..n]) |ot| {
            if (ot) |t| store.releaseLease(t);
        };
        var need: [64]usize = undefined;
        var need_count: usize = 0;
        for (names[0..n], 0..) |name, i| {
            tmpls[i] = store.loadLease(name) catch null;
        }
        self.syncTemplateEpoch();
        for (0..n) |i| {
            if (tmpls[i]) |t| {
                if (self.cache.findMatch(t, region)) |c| {
                    if (self.deps.perf) |p| _ = p.match_cache_hit.fetchAdd(1, .monotonic);
                    scores[i] = c.score;
                    xs[i] = c.x;
                    ys[i] = c.y;
                } else {
                    need[need_count] = i;
                    need_count += 1;
                }
            }
        }
        if (need_count > 0) {
            self.runBatch(m, tmpls[0..n], need[0..need_count], scores[0..n], xs[0..n], ys[0..n], region);
            var k: usize = 0;
            while (k < need_count) : (k += 1) {
                const i = need[k];
                self.cache.putMatch(tmpls[i].?, region, scores[i], xs[i], ys[i]);
            }
        }
        var res = foldEarly(scores[0..n], early_stop);
        const ms: f64 = @as(f64, @floatFromInt(@max(0, nowNs(self.deps.io) - t_start))) / 1_000_000.0;
        if (res.index) |idx| {
            res.x = xs[idx];
            res.y = ys[idx];
            var tw: u32 = 0;
            var th: u32 = 0;
            if (tmpls[idx]) |t| {
                tw = t.width;
                th = t.height;
            }
            self.logMatchEvent("sbe", names[idx], region, thr, res.score, res.x, res.y, tw, th, if (res.score < thr) 1 else 0, need_count, n, ms);
        } else {
            self.logMatchEvent("sbe", "-", region, thr, 2.0, 0, 0, 0, 0, 0, need_count, n, ms);
        }
        return res;
    }

    /// 已持有稳定模板指针数组时的 selectBestEarly（如 Detect 职阶缓存 75%/95%/100%/125%）。
    pub fn selectBestTemplateEarly(self: *const Context, tmpls: []const ?*const vision.Template, region: vision.Rect, threshold: f64, early_stop: f64) EarlyBest {
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        const n = tmpls.len;
        if (n == 0) return .{};
        _ = self.frame() orelse return .{};
        const t_start = nowNs(self.deps.io);
        if (self.deps.perf) |p| _ = p.batch_count.fetchAdd(1, .monotonic);
        const m = self.ocvReady() orelse return .{};
        if (n > 64) {
            var best: f64 = std.math.inf(f64);
            var best_idx: ?usize = null;
            var best_x: i32 = 0;
            var best_y: i32 = 0;
            for (tmpls, 0..) |ot, i| {
                const t = ot orelse continue;
                const d = self.matchInfoTemplate(t, region, thr);
                if (d.score < best) {
                    best = d.score;
                    best_idx = i;
                    best_x = d.x;
                    best_y = d.y;
                    if (early_stop > 0 and best < early_stop) break;
                }
            }
            return .{ .index = best_idx, .score = best, .x = best_x, .y = best_y };
        }
        var scores: [64]f64 = @splat(2.0);
        var xs: [64]i32 = @splat(0);
        var ys: [64]i32 = @splat(0);
        var local: [64]?*const vision.Template = @splat(null);
        var need: [64]usize = undefined;
        var need_count: usize = 0;
        self.syncTemplateEpoch();
        for (tmpls, 0..) |ot, i| {
            local[i] = ot;
            if (ot) |t| {
                if (self.cache.findMatch(t, region)) |c| {
                    if (self.deps.perf) |p| _ = p.match_cache_hit.fetchAdd(1, .monotonic);
                    scores[i] = c.score;
                    xs[i] = c.x;
                    ys[i] = c.y;
                } else {
                    need[need_count] = i;
                    need_count += 1;
                }
            }
        }
        if (need_count > 0) {
            self.runBatch(m, local[0..n], need[0..need_count], scores[0..n], xs[0..n], ys[0..n], region);
            var k: usize = 0;
            while (k < need_count) : (k += 1) {
                const i = need[k];
                self.cache.putMatch(local[i].?, region, scores[i], xs[i], ys[i]);
            }
        }
        var res = foldEarly(scores[0..n], early_stop);
        const ms: f64 = @as(f64, @floatFromInt(@max(0, nowNs(self.deps.io) - t_start))) / 1_000_000.0;
        if (res.index) |idx| {
            res.x = xs[idx];
            res.y = ys[idx];
            const name = if (local[idx]) |t| (if (t.name.len > 0) t.name else "-") else "-";
            const tw: u32 = if (local[idx]) |t| t.width else 0;
            const th: u32 = if (local[idx]) |t| t.height else 0;
            self.logMatchEvent("sbt", name, region, thr, res.score, res.x, res.y, tw, th, if (res.score < thr) 1 else 0, need_count, n, ms);
        } else {
            self.logMatchEvent("sbt", "-", region, thr, 2.0, 0, 0, 0, 0, 0, need_count, n, ms);
        }
        return res;
    }

    /// 在多个模板里选分数最小的一个（低于阈值才算命中）；返回的名字是入参切片的借用。
    pub fn matchAny(self: *const Context, names: []const []const u8, region: vision.Rect, threshold: f64) ?[]const u8 {
        const idx = self.bestMatchIndex(names, region, threshold) orelse return null;
        return names[idx];
    }

    /// MaaFramework recognize_list 同款语义：按入参顺序判定，首个命中即返回。
    /// 使用按输入顺序的 4 槽窗口并发：命中后不再派发后续窗口；窗口内仍按下标
    /// 从小到大判定，结果与串行逐模板 firstHit 完全一致（优先级由顺序决定）。
    pub fn firstHit(self: *const Context, names: []const []const u8, region: vision.Rect, threshold: f64) ?[]const u8 {
        const n = names.len;
        if (n == 0) return null;
        _ = self.frame() orelse return null;
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        const rw: u64 = @intCast(@max(region.w, 0));
        const rh: u64 = @intCast(@max(region.h, 0));
        if (n == 1 or self.match_workers <= 1 or rw * rh * @as(u64, @intCast(n)) < self.match_min_pixels) {
            for (names) |name| {
                if (self.match(name, region, thr).found) return name;
            }
            return null;
        }
        const store = self.deps.templates orelse return null;
        const m = self.ocvReady() orelse {
            self.log("error", "OpenCV shim 不可用，识别 fail-closed");
            return null;
        };
        const t_start = nowNs(self.deps.io);
        var calc_total: usize = 0;
        var off: usize = 0;
        while (off < n) {
            const end = @min(off + self.match_workers, n);
            const len = end - off;
            if (self.deps.perf) |p| _ = p.batch_count.fetchAdd(1, .monotonic);
            var scores: [4]f64 = @splat(2.0);
            var xs: [4]i32 = @splat(0);
            var ys: [4]i32 = @splat(0);
            var tmpls: [4]?*const vision.Template = @splat(null);
            defer for (tmpls[0..len]) |ot| {
                if (ot) |t| store.releaseLease(t);
            };
            var need: [4]usize = undefined;
            var need_count: usize = 0;
            for (0..len) |i| {
                tmpls[i] = store.loadLease(names[off + i]) catch null;
            }
            self.syncTemplateEpoch();
            for (0..len) |i| {
                if (tmpls[i]) |t| {
                    if (self.cache.findMatch(t, region)) |c| {
                        if (self.deps.perf) |p| _ = p.match_cache_hit.fetchAdd(1, .monotonic);
                        scores[i] = c.score;
                        xs[i] = c.x;
                        ys[i] = c.y;
                    } else {
                        need[need_count] = i;
                        need_count += 1;
                    }
                }
            }
            calc_total += need_count;
            if (need_count > 0) {
                self.runBatch(m, tmpls[0..len], need[0..need_count], scores[0..len], xs[0..len], ys[0..len], region);
                var k: usize = 0;
                while (k < need_count) : (k += 1) {
                    const i = need[k];
                    self.cache.putMatch(tmpls[i].?, region, scores[i], xs[i], ys[i]);
                }
            }
            for (0..len) |i| {
                if (tmpls[i] != null and scores[i] < thr) {
                    const tm = tmpls[i].?;
                    const ms: f64 = @as(f64, @floatFromInt(@max(0, nowNs(self.deps.io) - t_start))) / 1_000_000.0;
                    self.logMatchEvent("fh", names[off + i], region, thr, scores[i], xs[i], ys[i], tm.width, tm.height, 1, calc_total, n, ms);
                    return names[off + i];
                }
            }
            off = end;
        }
        const ms: f64 = @as(f64, @floatFromInt(@max(0, nowNs(self.deps.io) - t_start))) / 1_000_000.0;
        self.logMatchEvent("fh", "-", region, thr, 2.0, 0, 0, 0, 0, 0, calc_total, n, ms);
        return null;
    }

    /// ok-ww warm_up_char_features 同款：进热循环前预热常用模板，避免首次匹配抖动。
    pub fn preloadTemplates(self: *const Context, names: []const []const u8) void {
        const store = self.deps.templates orelse return;
        const m = self.ocvReady();
        for (names) |name| {
            if (store.load(name)) |t| {
                if (m) |matcher| matcher.prepareTemplate(t);
            } else |_| {}
        }
    }

    /// OpenCV 缩放（运行时不回退纯 Zig）；直接加载 shim API，不触发整帧 RGB 转换。
    pub fn resizeImage(self: *const Context, src: *const vision.RgbaImage, w: u32, h: u32) CtxError!vision.RgbaImage {
        return self.resizeImageAlloc(self.deps.allocator, src, w, h);
    }

    /// 同 resizeImage，但输出像素缓冲由 out_alloc 分配（适合批量处理复用 scratch arena）。
    pub fn resizeImageAlloc(self: *const Context, out_alloc: std.mem.Allocator, src: *const vision.RgbaImage, w: u32, h: u32) CtxError!vision.RgbaImage {
        const api = opencv_shim.load(self.deps.io, self.deps.allocator, null) catch return error.OpenCvUnavailable;
        return opencv_shim.resizeRgba(api, out_alloc, src, w, h) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.OpenCvFailed,
        };
    }

    /// OpenCV 矩形裁剪（运行时不回退纯 Zig）；直接加载 shim API，不触发整帧 RGB 转换。
    pub fn cropImage(self: *const Context, src: *const vision.RgbaImage, region: vision.Rect) CtxError!vision.RgbaImage {
        return self.cropImageAlloc(self.deps.allocator, src, region);
    }

    /// 同 cropImage，但输出像素缓冲由 out_alloc 分配（适合批量处理复用 scratch arena）。
    pub fn cropImageAlloc(self: *const Context, out_alloc: std.mem.Allocator, src: *const vision.RgbaImage, region: vision.Rect) CtxError!vision.RgbaImage {
        const api = opencv_shim.load(self.deps.io, self.deps.allocator, null) catch return error.OpenCvUnavailable;
        return opencv_shim.cropRgba(api, out_alloc, src, region) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.OpenCvFailed,
        };
    }

    /// 取得 matchResized 的缩放模板：按 (模板名, w, h) 跨帧缓存（字节预算 LRU），
    /// 未命中只解码一次 PNG → OpenCV 缩放 → 重建 mask，且不把基础模板常驻进 TemplateStore。
    fn resizedTemplate(self: *const Context, name: []const u8, w: u32, h: u32) ?*vision.Template {
        const store = self.deps.templates orelse return null;
        const cache_key = ResizedCache.hashKey(name, w, h);
        if (self.resized.find(cache_key, w, h)) |t| return t;
        const bytes = @as(usize, w) * @as(usize, h) * 4 + 256;
        if (bytes > ResizedCache.max_bytes) return null;
        const api = opencv_shim.load(self.deps.io, self.deps.allocator, null) catch return null;
        var img = store.loadImage(name) catch return null;
        defer img.deinit(self.deps.allocator);
        var small = opencv_shim.resizeRgba(api, self.deps.allocator, &img, w, h) catch return null;
        defer small.deinit(self.deps.allocator);
        const tmpl = vision.makeTemplate(self.deps.allocator, &small, name) catch return null;
        while (self.resized.wouldExceed(bytes)) {
            const ev = self.resized.evictOldest() orelse break;
            @constCast(self).forgetTemplate(ev.tmpl);
            self.resized.freeEntry(ev);
        }
        if (self.resized.put(cache_key, name, w, h, bytes, tmpl)) |t| {
            if (self.ocvReady()) |m| {
                m.prepareTemplate(t);
                if (t.prepared != null) vision.dropTemplateRaw(self.deps.allocator, t);
            }
            return t;
        }
        return null;
    }

    /// 模板先经 OpenCV 缩放到目标尺寸，再用 OpenCV 在当前帧匹配；无纯 Zig 回退。
    pub fn matchResized(
        self: *const Context,
        name: []const u8,
        w: u32,
        h: u32,
        region: vision.Rect,
        threshold: f64,
    ) MatchHit {
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        const tmpl = self.resizedTemplate(name, w, h) orelse return .{};
        return self.matchInfoTemplate(tmpl, region, thr).hit;
    }

    /// matchResized 的详情版：返回分数与命中中心（命中判定仍按 threshold）。
    pub fn matchResizedInfo(
        self: *const Context,
        name: []const u8,
        w: u32,
        h: u32,
        region: vision.Rect,
        threshold: f64,
    ) MatchInfo {
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        const tmpl = self.resizedTemplate(name, w, h) orelse return .{};
        return self.matchInfoTemplate(tmpl, region, thr);
    }

    fn recordOcr(self: *const Context, t0: i128, count: usize) void {
        const dt: u64 = @intCast(@max(0, nowNs(self.deps.io) - t0));
        if (self.deps.perf) |p| {
            _ = p.ocr_count.fetchAdd(@intCast(count), .monotonic);
            _ = p.ocr_ns.fetchAdd(dt, .monotonic);
        }
    }

    /// 数字 OCR：统一复用 ocrText 的文本缓存（int 由文本提取数字，同 ROI 不重跑 rec）。
    pub fn ocrInt(self: *const Context, r: vision.Rect) CtxError!i64 {
        const raw_text = try self.ocrText(r);
        defer if (raw_text.len > 0) self.deps.allocator.free(raw_text);
        return ocr_mod.parseDigits(raw_text);
    }

    fn ocrMemoFind(self: *const Context, r: vision.Rect, fp: u64) ?[]const u8 {
        var i: usize = 0;
        while (i < self.ocr_memo_count) : (i += 1) {
            const e = self.ocr_memo[i];
            if (e.fp == fp and e.region.x == r.x and e.region.y == r.y and
                e.region.w == r.w and e.region.h == r.h) return e.text;
        }
        return null;
    }

    fn ocrMemoPut(self: *Context, r: vision.Rect, fp: u64, txt: []const u8) void {
        if (self.ocr_memo_count >= self.ocr_memo.len) {
            if (self.ocr_memo[0].text.len > 0) self.deps.allocator.free(self.ocr_memo[0].text);
            var i: usize = 1;
            while (i < self.ocr_memo.len) : (i += 1) self.ocr_memo[i - 1] = self.ocr_memo[i];
            self.ocr_memo_count = self.ocr_memo.len - 1;
        }
        const dup = self.deps.allocator.dupe(u8, txt) catch return;
        self.ocr_memo[self.ocr_memo_count] = .{ .region = r, .fp = fp, .text = dup };
        self.ocr_memo_count += 1;
    }

    /// 返回的文本由调用方用 deps.allocator 释放（帧内缓存命中时返回副本）。
    pub fn ocrText(self: *const Context, r: vision.Rect) CtxError![]u8 {
        if (self.cache.findText(r)) |cached| {
            if (self.deps.perf) |p| _ = p.ocr_cache_hit.fetchAdd(1, .monotonic);
            return self.deps.allocator.dupe(u8, cached) catch error.OutOfMemory;
        }
        const img = self.frame() orelse return error.NoFrame;
        const fp = @constCast(self).roiFpCached(img, r);
        if (fp) |h| {
            if (self.ocrMemoFind(r, h)) |cached| {
                if (self.deps.perf) |p| _ = p.ocr_cache_hit.fetchAdd(1, .monotonic);
                self.cache.putText(self.deps.allocator, r, cached);
                return self.deps.allocator.dupe(u8, cached) catch error.OutOfMemory;
            }
        }
        const o = self.deps.ocr orelse return error.OcrUnavailable;
        const t0 = nowNs(self.deps.io);
        defer self.recordOcr(t0, 1);
        const res = o.text(self.deps.allocator, img, r) catch |e| return @errorCast(e);
        const dt_ms: f64 = @as(f64, @floatFromInt(@max(0, nowNs(self.deps.io) - t0))) / 1_000_000.0;
        self.logOcrEvent("single", r, res.text, "ocr", dt_ms);
        self.cache.putText(self.deps.allocator, r, res.text);
        if (fp) |h| @constCast(self).ocrMemoPut(r, h, res.text);
        return @constCast(res.text);
    }

    /// 批量文本 OCR（MaaFramework OCRBatcher 同款成组思路）：
    /// 先逐 ROI 查帧缓存，只把未命中的 ROI 一次交给 OCR 后端批推理（OrtOcr
    /// 按相近宽度分组、每组最多 4 个一次 rec）；返回数组与入参等长，
    /// 每个字符串和返回的外层切片都由调用方用 deps.allocator 释放。
    /// 裁剪区域放大后 OCR（小字检测不稳时用，如从者名；返回内存归调用方释放）。
    pub fn ocrTextUpscaled(self: *const Context, r: vision.Rect, scale: u32) CtxError![]const u8 {
        const alloc = self.deps.allocator;
        const img = self.frame() orelse return error.NoFrame;
        const o = self.deps.ocr orelse return error.OcrUnavailable;
        var cropped = vision.crop(alloc, img, r) catch return error.OutOfMemory;
        defer cropped.deinit(alloc);
        var big = vision.resize(alloc, &cropped, cropped.width * scale, cropped.height * scale) catch return error.OutOfMemory;
        defer big.deinit(alloc);
        const res = o.text(alloc, &big, .{ .x = 0, .y = 0, .w = @intCast(big.width), .h = @intCast(big.height) }) catch |e| return @errorCast(e);
        return res.text;
    }

    /// 区域检测 + 识别，返回每行文本、置信度与帧内标准坐标矩形（1280×720）。
    /// 返回切片与行内 text 均归调用方用 ocr.freeLines(ctx.deps.allocator, lines) 释放。
    pub fn ocrLines(self: *const Context, r: vision.Rect) CtxError![]ocr_mod.TextLine {
        return self.ocrLinesFiltered(r, .{});
    }

    pub fn ocrLinesFiltered(self: *const Context, r: vision.Rect, filter: ocr_mod.AreaFilter) CtxError![]ocr_mod.TextLine {
        const alloc = self.deps.allocator;
        const img = self.frame() orelse return error.NoFrame;
        const o = self.deps.ocr orelse return error.OcrUnavailable;
        const img_w: i32 = @intCast(img.width);
        const img_h: i32 = @intCast(img.height);
        const x0 = std.math.clamp(r.x, 0, img_w);
        const y0 = std.math.clamp(r.y, 0, img_h);
        const x1 = std.math.clamp(r.x + r.w, x0, img_w);
        const y1 = std.math.clamp(r.y + r.h, y0, img_h);
        if (x1 <= x0 or y1 <= y0) return alloc.alloc(ocr_mod.TextLine, 0) catch return error.OutOfMemory;
        const clipped = vision.Rect{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
        var cropped = vision.crop(alloc, img, clipped) catch return error.OutOfMemory;
        defer cropped.deinit(alloc);
        const t0 = nowNs(self.deps.io);
        const lines = o.areaLines(alloc, &cropped, filter) catch |e| return @errorCast(e);
        self.recordOcr(t0, lines.len);
        for (lines) |*ln| {
            ln.rect.x += clipped.x;
            ln.rect.y += clipped.y;
        }
        return lines;
    }

    pub fn ocrTextBatch(self: *const Context, rois: []const vision.Rect) CtxError![][]u8 {
        const alloc = self.deps.allocator;
        const out = alloc.alloc([]u8, rois.len) catch return error.OutOfMemory;
        var done = alloc.alloc(bool, rois.len) catch {
            alloc.free(out);
            return error.OutOfMemory;
        };
        defer alloc.free(done);
        @memset(done, false);
        errdefer {
            for (out, 0..) |t, i| {
                if (done[i]) alloc.free(t);
            }
            alloc.free(out);
        }
        if (rois.len == 0) return out;

        var miss_rois = std.ArrayList(vision.Rect).empty;
        defer miss_rois.deinit(alloc);
        var miss_pos = std.ArrayList(usize).empty;
        defer miss_pos.deinit(alloc);
        var miss_fps = std.ArrayList(?u64).empty;
        defer miss_fps.deinit(alloc);
        var hits: u32 = 0;
        const maybe_img = self.frame();
        for (rois, 0..) |r, i| {
            if (self.cache.findText(r)) |cached| {
                out[i] = alloc.dupe(u8, cached) catch return error.OutOfMemory;
                done[i] = true;
                hits += 1;
                continue;
            }
            var fp: ?u64 = null;
            if (maybe_img) |img| {
                fp = @constCast(self).roiFpCached(img, r);
                if (fp) |h| {
                    if (self.ocrMemoFind(r, h)) |cached| {
                        self.cache.putText(alloc, r, cached);
                        out[i] = alloc.dupe(u8, cached) catch return error.OutOfMemory;
                        done[i] = true;
                        hits += 1;
                        continue;
                    }
                }
            }
            miss_rois.append(alloc, r) catch return error.OutOfMemory;
            miss_pos.append(alloc, i) catch return error.OutOfMemory;
            miss_fps.append(alloc, fp) catch return error.OutOfMemory;
        }
        if (hits > 0) {
            if (self.deps.perf) |p| _ = p.ocr_cache_hit.fetchAdd(hits, .monotonic);
        }
        const miss_n = miss_rois.items.len;
        if (miss_n == 0) return out;

        const img = maybe_img orelse return error.NoFrame;
        const o = self.deps.ocr orelse return error.OcrUnavailable;
        const t0 = nowNs(self.deps.io);
        defer self.recordOcr(t0, miss_n);

        if (miss_n == 1) {
            const r0 = miss_rois.items[0];
            const res = o.text(alloc, img, r0) catch |e| return @errorCast(e);
            const dt_ms: f64 = @as(f64, @floatFromInt(@max(0, nowNs(self.deps.io) - t0))) / 1_000_000.0;
            self.logOcrEvent("single", r0, res.text, "batch", dt_ms);
            self.cache.putText(alloc, r0, res.text);
            if (miss_fps.items[0]) |fp| @constCast(self).ocrMemoPut(r0, fp, res.text);
            out[miss_pos.items[0]] = @constCast(res.text);
            done[miss_pos.items[0]] = true;
            return out;
        }
        if (self.deps.perf) |p| {
            _ = p.ocr_batch_count.fetchAdd(1, .monotonic);
            _ = p.ocr_batch_rois.fetchAdd(@intCast(miss_n), .monotonic);
        }
        const results = o.textBatch(alloc, img, miss_rois.items) catch |e| return @errorCast(e);
        const dt_ms: f64 = @as(f64, @floatFromInt(@max(0, nowNs(self.deps.io) - t0))) / 1_000_000.0;
        // results 与 miss_rois 等长；把每个 text 所有权转交 out，并在缓存中保存副本。
        for (results, 0..) |res, k| {
            const r = miss_rois.items[k];
            self.logOcrEvent("batch", r, res.text, "batch", dt_ms);
            self.cache.putText(alloc, r, res.text);
            if (miss_fps.items[k]) |fp| @constCast(self).ocrMemoPut(r, fp, res.text);
            out[miss_pos.items[k]] = @constCast(res.text);
            done[miss_pos.items[k]] = true;
        }
        alloc.free(results);
        return out;
    }

    /// 列出模板子目录下的名字（material/class/map…）；失败返回空列表。
    /// 所有权归调用方（freeTemplateNames 释放）。
    pub fn templateNames(self: *const Context, prefix: []const u8) [][]u8 {
        const store = self.deps.templates orelse return &.{};
        return store.names(prefix) catch return &.{};
    }

    pub fn freeTemplateNames(self: *const Context, list: [][]u8) void {
        templates_mod.freeNames(self.deps.allocator, list);
    }

    /// 加载模板原图（含 alpha），供需要自定义缩放的识别使用；所有权归调用方。
    pub fn templateImage(self: *const Context, name: []const u8) !vision.RgbaImage {
        const store = self.deps.templates orelse return error.FileNotFound;
        return store.loadImage(name);
    }

    /// 把 native 识别结果注册为当前流程帧绑定 Hit token（仅 flow callNative 期间可用）。
    pub fn registerFlowHit(self: *const Context, name: []const u8, score: f64, x: i32, y: i32, w: i32, h: i32) ?u64 {
        const f = self.deps.native_hit_fn orelse return null;
        const p = self.deps.native_hit_ptr orelse return null;
        return f(p, name, score, x, y, w, h);
    }

    // ---- 日志与等待 ----

    pub fn log(self: *const Context, level: []const u8, message: []const u8) void {
        self.deps.log_fn(self.deps.log_ptr, level, message);
    }

    pub fn logf(self: *const Context, level: []const u8, comptime fmt: []const u8, args: anytype) void {
        var buf: [512]u8 = undefined;
        if (std.fmt.bufPrint(&buf, fmt, args)) |msg| {
            self.log(level, msg);
            return;
        } else |_| {}
        const msg = std.fmt.allocPrint(self.deps.allocator, fmt, args) catch return;
        defer self.deps.allocator.free(msg);
        self.log(level, msg);
    }

    /// 技术通道日志（info/warn/error 里不适合给 UI 的细节走这里，只落日志文件）。
    pub fn techLog(self: *const Context, level: []const u8, message: []const u8) void {
        self.deps.tech_log_fn(self.deps.tech_log_ptr, level, message);
    }

    pub fn techLogf(self: *const Context, level: []const u8, comptime fmt: []const u8, args: anytype) void {
        var buf: [512]u8 = undefined;
        if (std.fmt.bufPrint(&buf, fmt, args)) |msg| {
            self.techLog(level, msg);
            return;
        } else |_| {}
        const msg = std.fmt.allocPrint(self.deps.allocator, fmt, args) catch return;
        defer self.deps.allocator.free(msg);
        self.techLog(level, msg);
    }

    pub fn isCancelled(self: *const Context) bool {
        return self.deps.token.isCancelled();
    }

    pub fn cancel(self: *const Context) void {
        self.deps.token.cancel(self.deps.io);
    }

    /// 等待 ms 毫秒；返回 true 表示被取消（提前返回）。
    pub fn sleepMs(self: *const Context, ms: u64) bool {
        return self.deps.token.sleepMs(self.deps.io, ms);
    }

    /// 调用当前流程的命名 hook；无流程上下文或 hook 缺失返回 .not_present。
    pub fn invokeFlowHook(self: *const Context, hook_name: []const u8, args_json: []const u8, out_buf: []u8) FlowHookResult {
        if (out_buf.len > 0) out_buf[0] = 0;
        const f = self.deps.flow_hook_fn orelse return .not_present;
        const ptr = self.deps.flow_hook_ptr orelse return .not_present;
        return f(ptr, hook_name, args_json, out_buf);
    }

    /// 轮询直到 cond 为真；每轮自动 Refresh（截图失败算这一轮没看见）。
    /// cond 的第一个参数是调用方自带上下文（传给 waitUntil 的 cond_ptr）。
    pub fn waitUntil(
        self: *Context,
        cond_ptr: *anyopaque,
        cond: *const fn (*anyopaque, *Context) bool,
        timeout_ms: u64,
        interval_ms: u64,
    ) WaitError!void {
        return self.waitUntilStable(cond_ptr, cond, timeout_ms, interval_ms, 0);
    }

    /// ok-script wait_condition 同款稳定窗：条件需连续满足 settle_ms 才返回，
    /// 避免动画过渡帧的瞬时命中把流程推到错误分支。
    pub fn waitUntilStable(
        self: *Context,
        cond_ptr: *anyopaque,
        cond: *const fn (*anyopaque, *Context) bool,
        timeout_ms: u64,
        interval_ms: u64,
        settle_ms: u64,
    ) WaitError!void {
        const deadline: i128 = nowNs(self.deps.io) + @as(i128, @intCast(timeout_ms)) * 1_000_000;
        var settled_at: ?i128 = null;
        while (true) {
            if (self.sleepMs(interval_ms)) return error.Cancelled;
            if (nowNs(self.deps.io) > deadline) return error.Timeout;
            _ = self.refresh() catch continue;
            if (cond(cond_ptr, self)) {
                const now = nowNs(self.deps.io);
                if (settle_ms == 0) return;
                if (settled_at == null) {
                    settled_at = now;
                } else if (now - settled_at.? >= @as(i128, @intCast(settle_ms)) * 1_000_000) {
                    return;
                }
            } else {
                settled_at = null;
            }
            if (nowNs(self.deps.io) > deadline) return error.Timeout;
        }
    }
};

/// 廉价采样哈希：每 97 字节取一个字节做 FNV-1a。
/// 只用于判断"像素是否变化"；哈希相同则识别结果必然相同，哈希不同一定重算。
/// 两帧采样运动格数：16×9 网格每格取 4 个四分位采样点，任一采样点 RGB 绝对差
/// 之和 >36 即视为该格变化（0..144）。共 576 次采样，成本可忽略；用于区分
/// 战斗动画帧与静止的结算/提示插页（多点采样避免 65ms 快轮询下慢速移动漏检）。
fn motionCellsBetween(a: *const vision.RgbaImage, b: *const vision.RgbaImage) u16 {
    if (a.width != b.width or a.height != b.height or a.width == 0 or a.height == 0) return 9999;
    const cols: u32 = 16;
    const rows: u32 = 9;
    var changed: u16 = 0;
    var gy: u32 = 0;
    while (gy < rows) : (gy += 1) {
        const y0: u32 = (gy * b.height) / rows;
        const y1: u32 = @min(b.height - 1, ((gy + 1) * b.height) / rows);
        const ys = [2]u32{
            @min(b.height - 1, y0 + (y1 - y0) / 4),
            @min(b.height - 1, y0 + ((y1 - y0) * 3) / 4),
        };
        var gx: u32 = 0;
        while (gx < cols) : (gx += 1) {
            const x0: u32 = (gx * b.width) / cols;
            const x1: u32 = @min(b.width - 1, ((gx + 1) * b.width) / cols);
            const xs = [2]u32{
                @min(b.width - 1, x0 + (x1 - x0) / 4),
                @min(b.width - 1, x0 + ((x1 - x0) * 3) / 4),
            };
            var is_changed = false;
            for (ys) |cy| {
                for (xs) |cx| {
                    const ia = (@as(usize, cy) * a.width + cx) * 4;
                    const ib = (@as(usize, cy) * b.width + cx) * 4;
                    const dr = @abs(@as(i32, a.pix[ia]) - @as(i32, b.pix[ib]));
                    const dg = @abs(@as(i32, a.pix[ia + 1]) - @as(i32, b.pix[ib + 1]));
                    const db = @abs(@as(i32, a.pix[ia + 2]) - @as(i32, b.pix[ib + 2]));
                    if (dr + dg + db > 36) {
                        is_changed = true;
                        break;
                    }
                }
                if (is_changed) break;
            }
            if (is_changed) changed += 1;
        }
    }
    return changed;
}

fn frameHash(img: *const vision.RgbaImage) u64 {
    var h: u64 = 14695981039346656037;
    var i: usize = 0;
    while (i < img.pix.len) : (i += 97) {
        h ^= img.pix[i];
        h = h *% 1099511628211;
    }
    return h;
}

/// ROI 像素指纹（FNV-1a 64，8 字节步进 + 尾部逐字节）：用于跨帧 OCR 备忘录，
/// 边界不完整返回 null（不做缓存）。
fn roiFingerprint(img: *const vision.RgbaImage, r: vision.Rect) ?u64 {
    if (r.w <= 0 or r.h <= 0) return null;
    const x0: i32 = r.x;
    const y0: i32 = r.y;
    const x1: i32 = r.x + r.w;
    const y1: i32 = r.y + r.h;
    if (x0 < 0 or y0 < 0 or x1 > @as(i32, @intCast(img.width)) or y1 > @as(i32, @intCast(img.height))) return null;
    var h: u64 = 14695981039346656037;
    var y: i32 = y0;
    while (y < y1) : (y += 1) {
        const start = (@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x0))) * 4;
        const len = @as(usize, @intCast(x1 - x0)) * 4;
        const row = img.pix[start..][0..len];
        var i: usize = 0;
        while (i + 8 <= row.len) : (i += 8) {
            const v = std.mem.readInt(u64, row[i..][0..8], .little);
            h = (h ^ v) *% 0x9e3779b97f4a7c15;
            h ^= h >> 31;
        }
        while (i < row.len) : (i += 1) h = (h ^ row[i]) *% 0x100000001b3;
    }
    return h;
}

fn nowNs(io: std.Io) i128 {
    return std.Io.Timestamp.now(io, .awake).toNanoseconds();
}

// ---- 测试（语义来源见文件头注记） ----

const FakeDevice = struct {
    alloc: std.mem.Allocator,
    frame_pix: []const u8, // 借用（测试持有）
    taps: std.ArrayList([2]i32) = .empty,

    fn asDevice(self: *FakeDevice) device.Device {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: device.VTable = .{
        .screenshot = shotFn,
        .tap = tapFn,
        .swipe = noopSwipe,
        .key = noopKey,
        .text = noopText,
        .launch_app = noopApp,
        .stop_app = noopApp,
    };

    fn shotFn(ptr: *anyopaque, alloc: std.mem.Allocator) device.CallError!vision.RgbaImage {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        return .{
            .width = vision.standard_width,
            .height = vision.standard_height,
            .pix = try alloc.dupe(u8, self.frame_pix),
        };
    }

    fn tapFn(ptr: *anyopaque, x: f64, y: f64) device.CallError!void {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        try self.taps.append(self.alloc, .{
            @intFromFloat(x * @as(f64, @floatFromInt(vision.standard_width))),
            @intFromFloat(y * @as(f64, @floatFromInt(vision.standard_height))),
        });
    }

    fn noopSwipe(_: *anyopaque, _: f64, _: f64, _: f64, _: f64, _: i32) device.CallError!void {}
    fn noopKey(_: *anyopaque, _: i32) device.CallError!void {}
    fn noopText(_: *anyopaque, _: []const u8) device.CallError!void {}
    fn noopApp(_: *anyopaque, _: []const u8) device.CallError!void {}
};

/// 测试用判定区：右下角矩形。
const r_attack = vision.Rect{ .x = 1155, .y = 635, .w = 1210 - 1155, .h = 682 - 635 };

/// 造一张 1280x720 确定性底图，把 attack 模板（alpha>=128 的像素）贴到 (atx, aty)。
fn battleFrame(alloc: std.mem.Allocator, store: *templates_mod.TemplateStore, atx: i32, aty: i32) !vision.RgbaImage {
    const pix = try alloc.alloc(u8, 1280 * 720 * 4);
    var y: u32 = 0;
    while (y < 720) : (y += 1) {
        var x: u32 = 0;
        while (x < 1280) : (x += 1) {
            const i = (@as(usize, y) * 1280 + x) * 4;
            pix[i] = @intCast(x % 251);
            pix[i + 1] = @intCast(y % 241);
            pix[i + 2] = @intCast((x + y) % 239);
            pix[i + 3] = 255;
        }
    }
    var tmpl_img = store.loadImage("attack") catch |err| {
        alloc.free(pix);
        return err;
    };
    defer tmpl_img.deinit(alloc);
    var py: u32 = 0;
    while (py < tmpl_img.height) : (py += 1) {
        var px: u32 = 0;
        while (px < tmpl_img.width) : (px += 1) {
            const si = (@as(usize, py) * tmpl_img.width + px) * 4;
            if (tmpl_img.pix[si + 3] < 128) continue;
            const di = (@as(usize, @intCast(aty + @as(i32, @intCast(py)))) * 1280 + @as(usize, @intCast(atx + @as(i32, @intCast(px))))) * 4;
            pix[di] = tmpl_img.pix[si];
            pix[di + 1] = tmpl_img.pix[si + 1];
            pix[di + 2] = tmpl_img.pix[si + 2];
            pix[di + 3] = 255;
        }
    }
    return .{ .width = 1280, .height = 720, .pix = pix };
}

fn makeTestContext(alloc: std.mem.Allocator, io: std.Io, dev: *FakeDevice, store: *templates_mod.TemplateStore, token: *CancelToken) Context {
    return Context.init(.{
        .allocator = alloc,
        .io = io,
        .device = dev.asDevice(),
        .templates = store,
        .token = token,
        .interval_ms = 10,
    });
}

test "取消令牌" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var token: CancelToken = .{};
    try std.testing.expectEqual(false, token.sleepMs(io, 1));
    token.cancel(io);
    try std.testing.expectEqual(true, token.sleepMs(io, 1000));
}

test "Match 找到 attack 并点击中心 (TestContextMatchThenTap)" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "test-fixtures/templates");
    defer store.deinit();
    var frame_img = battleFrame(alloc, &store, 1157, 637) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    defer frame_img.deinit(alloc);

    var fake = FakeDevice{ .alloc = alloc, .frame_pix = frame_img.pix };
    defer fake.taps.deinit(alloc);
    var token: CancelToken = .{};
    var ctx = makeTestContext(alloc, std.testing.io, &fake, &store, &token);
    defer ctx.deinit();

    _ = try ctx.refresh();
    const hit = ctx.match("attack", r_attack, 0.05);
    try std.testing.expect(hit.found);
    // 模板 51x43 贴在 (1157,637) → 中心应落在 (1182,658) 附近
    try std.testing.expect(@abs(hit.x - 1182) <= 3 and @abs(hit.y - 658) <= 3);

    const n = vision.toNormalized(hit.x, hit.y);
    try ctx.tap(n.x, n.y);
    try std.testing.expectEqual(@as(usize, 1), fake.taps.items.len);
    try std.testing.expect(@abs(fake.taps.items[0][0] - 1182) <= 3);
    try std.testing.expect(@abs(fake.taps.items[0][1] - 658) <= 3);
}

test "Match 未命中时不误报 (TestContextMatchMiss)" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "test-fixtures/templates");
    defer store.deinit();
    var frame_img = battleFrame(alloc, &store, 10, 10) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    defer frame_img.deinit(alloc);

    var fake = FakeDevice{ .alloc = alloc, .frame_pix = frame_img.pix };
    defer fake.taps.deinit(alloc);
    var token: CancelToken = .{};
    var ctx = makeTestContext(alloc, std.testing.io, &fake, &store, &token);
    defer ctx.deinit();

    _ = try ctx.refresh();
    try std.testing.expect(!ctx.match("attack", r_attack, 0.05).found);
}

fn condAttack(_: *anyopaque, ctx: *Context) bool {
    return ctx.match("attack", r_attack, 0.05).found;
}

test "WaitUntil 条件满足返回、超时报错 (TestWaitUntil)" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "test-fixtures/templates");
    defer store.deinit();
    var frame_img = battleFrame(alloc, &store, 1157, 637) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    defer frame_img.deinit(alloc);

    var fake = FakeDevice{ .alloc = alloc, .frame_pix = frame_img.pix };
    defer fake.taps.deinit(alloc);
    var token: CancelToken = .{};
    var ctx = makeTestContext(alloc, std.testing.io, &fake, &store, &token);
    defer ctx.deinit();

    try ctx.waitUntil(@ptrCast(&ctx), condAttack, 1000, 10);
    try std.testing.expectError(error.Timeout, ctx.waitUntil(@ptrCast(&ctx), condNever, 100, 10));
}

fn condNever(_: *anyopaque, _: *Context) bool {
    return false;
}

test "WaitUntil 被取消立即返回" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "test-fixtures/templates");
    defer store.deinit();
    var fake = FakeDevice{ .alloc = alloc, .frame_pix = &.{} };
    defer fake.taps.deinit(alloc);
    var token: CancelToken = .{};
    token.cancel(std.testing.io);
    var ctx = makeTestContext(alloc, std.testing.io, &fake, &store, &token);
    defer ctx.deinit();
    try std.testing.expectError(error.Cancelled, ctx.waitUntil(@ptrCast(&ctx), condNever, 1000, 10));
}

test "OCR 无帧与未启用分别报错" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "test-fixtures/templates");
    defer store.deinit();
    var frame_img = battleFrame(alloc, &store, 1157, 637) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    defer frame_img.deinit(alloc);

    var fake = FakeDevice{ .alloc = alloc, .frame_pix = frame_img.pix };
    defer fake.taps.deinit(alloc);
    var token: CancelToken = .{};
    var ctx = makeTestContext(alloc, std.testing.io, &fake, &store, &token);
    defer ctx.deinit();

    try std.testing.expectError(error.NoFrame, ctx.ocrInt(r_attack));
    _ = try ctx.refresh();
    try std.testing.expectError(error.OcrUnavailable, ctx.ocrInt(r_attack));
}

test "MatchAny 跳过缺失模板并选最优" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "test-fixtures/templates");
    defer store.deinit();
    var frame_img = battleFrame(alloc, &store, 1157, 637) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    defer frame_img.deinit(alloc);

    var fake = FakeDevice{ .alloc = alloc, .frame_pix = frame_img.pix };
    defer fake.taps.deinit(alloc);
    var token: CancelToken = .{};
    var ctx = makeTestContext(alloc, std.testing.io, &fake, &store, &token);
    defer ctx.deinit();

    _ = try ctx.refresh();
    const got = ctx.matchAny(&.{ "definitely_missing_xyz", "attack" }, r_attack, 0.05);
    try std.testing.expect(got != null);
    try std.testing.expectEqualStrings("attack", got.?);
    try std.testing.expect(ctx.matchAny(&.{"attack"}, .{ .x = 0, .y = 0, .w = 10, .h = 10 }, 0.05) == null);
}
