//! 任务上下文：任务层唯一看世界的方式（能力面形状对齐 MaaFramework 的
//! TaskerContext 一族——控制器动作 + 截图 + 区域识别；语义对齐 FGO-py 的
//! Detect：一帧多问、TM_SQDIFF_NORMED + alpha mask、默认阈值 0.05、
//! 识别前把截图归一化到 1280x720）。
//!
//! 旧 Go 版 core.Context 是同形状的先行实现，本文件以其接口为对照、按
//! FGO-py/Maa 语义落地（见 PLAN.md 进度记录的来源纠正注记）；引擎侧的
//! 帧缓存回写（OnFrame 等价回调）按旧 Go 引擎束对接。
//!
//! 线程约定：Context 由单个任务线程持有使用（无内部锁）；引擎的取消令牌
//! 是唯一的跨线程同步点。Refresh 替换当前帧后，之前返回的帧指针失效。

const std = @import("std");
const device = @import("../device.zig");
const vision = @import("../vision.zig");
const templates_mod = @import("../templates.zig");
const ocr_mod = @import("../ocr.zig");
const opencv_shim = @import("../opencv_shim.zig");

/// 可取消令牌：任务线程在每个等待点检查；引擎 Stop 时置位。
pub const CancelToken = struct {
    cancelled: std.atomic.Value(bool) = .init(false),

    pub fn cancel(self: *CancelToken) void {
        self.cancelled.store(true, .monotonic);
    }

    pub fn isCancelled(self: *const CancelToken) bool {
        return self.cancelled.load(.monotonic);
    }

    /// 可中断睡眠：ms 毫秒内被 cancel 则提前返回 true。
    pub fn sleepMs(self: *const CancelToken, io: std.Io, ms: u64) bool {
        var remaining = ms;
        while (remaining > 0) {
            if (self.isCancelled()) return true;
            const step = @min(remaining, 20);
            io.sleep(.fromMilliseconds(@intCast(step)), .awake) catch return true;
            remaining -= step;
        }
        return self.isCancelled();
    }
};

/// 日志回调：引擎注入（扇出到 SSE 日志面板与 stdout）。
pub const LogFn = *const fn (*anyopaque, []const u8, []const u8) void;
/// 每帧回调：引擎注入（编码预览帧、刷新缓存、发 frame 事件）。
pub const FrameFn = *const fn (*anyopaque, *const vision.RgbaImage) void;

pub const TeamNeed = enum(u8) {
    auto = 0,
    buster_support = 1,
    arts_support = 2,
    quick_support = 3,
    dps = 4,
};

/// 跨界面/跨局共享的编队画像（由队伍确认页或战斗首回合感知写入，供智能助战直选）。
pub const TeamProfile = struct {
    valid: bool = false,
    from_battle: bool = false,
    team_index: i32 = -1,
    primary_color: i8 = -1, // 0=Q, 1=A, 2=B, -1=未知
    servant_ids: [6]i32 = .{ 0, 0, 0, 0, 0, 0 },
    servant_classes: [6]i32 = .{ -1, -1, -1, -1, -1, -1 },
    support_slot: i8 = -1,
    dps_count: u8 = 0,
    meta_support_count: u8 = 0,
    buster_weight: u16 = 0,
    arts_weight: u16 = 0,
    quick_weight: u16 = 0,
    enemy_class: i32 = -1,
    need: TeamNeed = .auto,
    /// 是否已在当前会话内核对过国服「战斗菜单」加速选项（技能确认关/宝具匀速关/缩短消失开）。
    battle_settings_ok: bool = false,
    /// 本场助战是否检测到剧情固定 NPC/客将从者（供全任务触发限编安全策略）。
    forced_npc: bool = false,
    /// 编队确认页识别到的己方从者宝具等级（1..5，0=未读到）与主动技能等级（1..10，0=未知）。
    servant_np_lvs: [6]u8 = .{ 0, 0, 0, 0, 0, 0 },
    servant_skill_lvs: [6][3]u8 = @splat(.{ 0, 0, 0 }),
    /// 已选好友助战的宝具等级与满级技能数（供战斗估算宝具倍率与技能效果）。
    support_np_lv: u8 = 0,
    support_skills_ten: u8 = 0,
};

pub const TeamFn = *const fn (*anyopaque, *const TeamProfile) void;

fn noopLog(_: *anyopaque, _: []const u8, _: []const u8) void {}
fn noopFrame(_: *anyopaque, _: *const vision.RgbaImage) void {}
fn noopTeam(_: *anyopaque, _: *const TeamProfile) void {}

/// 构造 Context 需要的依赖（设备/模板/OCR 可缺，缺失走与旧版一致的错误语义）。
pub const Deps = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    device: ?device.Device = null,
    templates: ?*templates_mod.TemplateStore = null,
    ocr: ?ocr_mod.Ocr = null,
    token: *CancelToken,
    log_fn: LogFn = noopLog,
    log_ptr: *anyopaque = undefined,
    on_frame_fn: FrameFn = noopFrame,
    on_frame_ptr: *anyopaque = undefined,
    initial_team: TeamProfile = .{},
    on_team_fn: TeamFn = noopTeam,
    on_team_ptr: *anyopaque = undefined,
    perf: ?*PerfCounters = null,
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
};

pub const PerfCounters = struct {
    refresh_count: std.atomic.Value(u32) = .init(0),
    refresh_ns: std.atomic.Value(u64) = .init(0),
    ocr_count: std.atomic.Value(u32) = .init(0),
    ocr_ns: std.atomic.Value(u64) = .init(0),
    tap_count: std.atomic.Value(u32) = .init(0),

    pub fn take(self: *PerfCounters) PerfSnapshot {
        return .{
            .refresh_count = self.refresh_count.swap(0, .monotonic),
            .refresh_ns = self.refresh_ns.swap(0, .monotonic),
            .ocr_count = self.ocr_count.swap(0, .monotonic),
            .ocr_ns = self.ocr_ns.swap(0, .monotonic),
            .tap_count = self.tap_count.swap(0, .monotonic),
        };
    }
};

pub const Context = struct {
    deps: Deps,
    frame_img: ?vision.RgbaImage = null,
    /// 裁剪 OpenCV shim 的按帧匹配器（refresh 后重建；缺失时识别 fail-closed）。
    ocv: ?*opencv_shim.Matcher = null,
    team_cache: TeamProfile = .{},

    pub fn monoMs(self: *const Context) i64 {
        return @intCast(@divTrunc(nowNs(self.deps.io), 1_000_000));
    }

    pub fn takePerf(self: *const Context) PerfSnapshot {
        if (self.deps.perf) |p| return p.take();
        return .{};
    }

    pub fn init(deps: Deps) Context {
        var d = deps;
        if (d.interval_ms == 0) d.interval_ms = 300;
        return .{ .deps = d, .team_cache = d.initial_team };
    }

    pub fn updateTeamProfile(self: *Context, profile: TeamProfile) void {
        self.team_cache = profile;
        self.deps.on_team_fn(self.deps.on_team_ptr, &self.team_cache);
    }

    pub fn deinit(self: *Context) void {
        if (self.ocv) |m| {
            m.deinit();
            self.deps.allocator.destroy(m);
        }
        if (self.frame_img) |*f| f.deinit(self.deps.allocator);
        self.* = undefined;
    }

    /// refresh 后重建 matcher：shim 内部持有当前帧的 RGB 副本，一帧多问复用。
    fn rebuildOcv(self: *Context) void {
        if (self.ocv) |m| {
            m.deinit();
            self.deps.allocator.destroy(m);
            self.ocv = null;
        }
        if (!opencv_shim.supported) return;
        const api = opencv_shim.load(self.deps.io, self.deps.allocator, null) catch {
            self.log("error", "OpenCV shim 不可用：识别/缩放/裁剪均 fail-closed（不再回退纯 Zig）");
            return;
        };
        const m = self.deps.allocator.create(opencv_shim.Matcher) catch return;
        m.* = opencv_shim.Matcher.init(self.deps.allocator, api, &self.frame_img.?, 4) catch {
            self.deps.allocator.destroy(m);
            self.log("error", "OpenCV Matcher 初始化失败：识别 fail-closed");
            return;
        };
        self.ocv = m;
    }

    /// 当前帧（未 Refresh 时为 null）。
    pub fn frame(self: *const Context) ?*const vision.RgbaImage {
        if (self.frame_img) |*f| return f;
        return null;
    }

    /// 抓取新一帧、归一化到 1280x720 后设为当前帧（并回调引擎刷新预览）。
    /// 返回值指向 Context 内部帧，下一次 Refresh 后失效。
    pub fn refresh(self: *Context) device.CallError!*const vision.RgbaImage {
        const t0 = nowNs(self.deps.io);
        const dev = self.deps.device orelse return error.DeviceUnavailable;
        var raw = try dev.screenshot(self.deps.allocator);
        var raw_owned = true;
        defer if (raw_owned) raw.deinit(self.deps.allocator);
        var fitted: vision.RgbaImage = undefined;
        if (raw.width == vision.standard_width and raw.height == vision.standard_height) {
            fitted = raw;
            raw_owned = false;
        } else {
            // 归一化也走 OpenCV，不再回退 vision.fit 的纯 Zig 插值。
            const api = opencv_shim.load(self.deps.io, self.deps.allocator, null) catch return error.BadFrame;
            fitted = opencv_shim.resizeRgba(
                api,
                self.deps.allocator,
                &raw,
                vision.standard_width,
                vision.standard_height,
            ) catch return error.BadFrame;
        }
        if (self.frame_img) |*old| old.deinit(self.deps.allocator);
        self.frame_img = fitted;
        self.deps.on_frame_fn(self.deps.on_frame_ptr, &self.frame_img.?);
        self.rebuildOcv();
        const dt: u64 = @intCast(@max(0, nowNs(self.deps.io) - t0));
        if (self.deps.perf) |p| {
            _ = p.refresh_count.fetchAdd(1, .monotonic);
            _ = p.refresh_ns.fetchAdd(dt, .monotonic);
        }
        return &self.frame_img.?;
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

    /// 用命名模板在区域内匹配（SQDIFF_NORMED + alpha mask）；threshold<=0 用 0.05。
    /// 模板不可用只告警并返回未命中（不让识别失败拖垮任务循环）。
    pub fn match(self: *const Context, name: []const u8, region: vision.Rect, threshold: f64) MatchHit {
        _ = self.frame() orelse return .{};
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        const store = self.deps.templates orelse {
            self.log("warn", "模板库未配置");
            return .{};
        };
        const tmpl = store.load(name) catch {
            self.logf("warn", "模板 {s} 不可用", .{name});
            return .{};
        };
        const m = self.ocv orelse {
            self.log("error", "OpenCV shim 不可用，识别 fail-closed");
            return .{};
        };
        const r = m.match(tmpl, region);
        if (r.score >= thr) return .{};
        return .{
            .found = true,
            .x = r.x + @as(i32, @intCast(tmpl.width / 2)),
            .y = r.y + @as(i32, @intCast(tmpl.height / 2)),
        };
    }

    /// 在多个模板里选分数最小的一个（低于阈值才算命中）；返回的名字是入参切片的借用。
    pub fn matchAny(self: *const Context, names: []const []const u8, region: vision.Rect, threshold: f64) ?[]const u8 {
        _ = self.frame() orelse return null;
        if (names.len == 0) return null;
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        const store = self.deps.templates orelse return null;
        const m = self.ocv orelse {
            self.log("error", "OpenCV shim 不可用，识别 fail-closed");
            return null;
        };
        var best: f64 = 2.0;
        var best_name: ?[]const u8 = null;
        for (names) |n| {
            const tmpl = store.load(n) catch continue;
            const score = m.match(tmpl, region).score;
            if (score < best) {
                best = score;
                best_name = n;
            }
        }
        if (best_name == null or best >= thr) return null;
        return best_name;
    }

    /// OpenCV 缩放（运行时不回退纯 Zig）；shim 未加载或旧 ABI 时返回错误。
    pub fn resizeImage(self: *const Context, src: *const vision.RgbaImage, w: u32, h: u32) CtxError!vision.RgbaImage {
        const m = self.ocv orelse return error.OpenCvUnavailable;
        return opencv_shim.resizeRgba(m.api, self.deps.allocator, src, w, h) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.OpenCvFailed,
        };
    }

    /// OpenCV 矩形裁剪（运行时不回退纯 Zig）。
    pub fn cropImage(self: *const Context, src: *const vision.RgbaImage, region: vision.Rect) CtxError!vision.RgbaImage {
        const m = self.ocv orelse return error.OpenCvUnavailable;
        return opencv_shim.cropRgba(m.api, self.deps.allocator, src, region) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.OpenCvFailed,
        };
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
        var img = self.templateImage(name) catch return .{};
        defer img.deinit(self.deps.allocator);
        var small = self.resizeImage(&img, w, h) catch return .{};
        defer small.deinit(self.deps.allocator);
        var tmpl = vision.makeTemplate(self.deps.allocator, &small, name) catch return .{};
        defer {
            self.deps.allocator.free(tmpl.rgb);
            self.deps.allocator.free(tmpl.mask);
        }
        const m = self.ocv orelse return .{};
        const r = m.match(&tmpl, region);
        const thr: f64 = if (threshold <= 0) 0.05 else threshold;
        if (r.score >= thr) return .{};
        return .{
            .found = true,
            .x = r.x + @as(i32, @intCast(tmpl.width / 2)),
            .y = r.y + @as(i32, @intCast(tmpl.height / 2)),
        };
    }

    pub fn ocrInt(self: *const Context, r: vision.Rect) CtxError!i64 {
        const img = self.frame() orelse return error.NoFrame;
        const o = self.deps.ocr orelse return error.OcrUnavailable;
        const t0 = nowNs(self.deps.io);
        defer {
            const dt: u64 = @intCast(@max(0, nowNs(self.deps.io) - t0));
            if (self.deps.perf) |p| {
                _ = p.ocr_count.fetchAdd(1, .monotonic);
                _ = p.ocr_ns.fetchAdd(dt, .monotonic);
            }
        }
        return o.int(self.deps.allocator, img, r) catch |e| return @errorCast(e);
    }

    /// 返回的文本由调用方用 deps.allocator 释放。
    pub fn ocrText(self: *const Context, r: vision.Rect) CtxError![]u8 {
        const img = self.frame() orelse return error.NoFrame;
        const o = self.deps.ocr orelse return error.OcrUnavailable;
        const t0 = nowNs(self.deps.io);
        defer {
            const dt: u64 = @intCast(@max(0, nowNs(self.deps.io) - t0));
            if (self.deps.perf) |p| {
                _ = p.ocr_count.fetchAdd(1, .monotonic);
                _ = p.ocr_ns.fetchAdd(dt, .monotonic);
            }
        }
        const res = o.text(self.deps.allocator, img, r) catch |e| return @errorCast(e);
        return @constCast(res.text);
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

    // ---- 日志与等待 ----

    pub fn log(self: *const Context, level: []const u8, message: []const u8) void {
        self.deps.log_fn(self.deps.log_ptr, level, message);
    }

    pub fn logf(self: *const Context, level: []const u8, comptime fmt: []const u8, args: anytype) void {
        const msg = std.fmt.allocPrint(self.deps.allocator, fmt, args) catch return;
        defer self.deps.allocator.free(msg);
        self.log(level, msg);
    }

    pub fn isCancelled(self: *const Context) bool {
        return self.deps.token.isCancelled();
    }

    pub fn cancel(self: *const Context) void {
        self.deps.token.cancel();
    }

    /// 等待 ms 毫秒；返回 true 表示被取消（提前返回）。
    pub fn sleepMs(self: *const Context, ms: u64) bool {
        return self.deps.token.sleepMs(self.deps.io, ms);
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
        const deadline: i128 = nowNs(self.deps.io) + @as(i128, @intCast(timeout_ms)) * 1_000_000;
        while (true) {
            if (self.sleepMs(interval_ms)) return error.Cancelled;
            _ = self.refresh() catch continue;
            if (cond(cond_ptr, self)) return;
            if (nowNs(self.deps.io) > deadline) return error.Timeout;
        }
    }
};

fn nowNs(io: std.Io) i128 {
    return std.Io.Timestamp.now(io, .awake).toNanoseconds();
}

// ---- 测试（对照旧 context_test.go 用例语义，语义来源见文件头注记） ----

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

/// 判定区（FGO-py isTurnBegin 同款）：右下角攻击按钮区。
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
    token.cancel();
    try std.testing.expectEqual(true, token.sleepMs(io, 1000));
}

test "Match 找到 attack 并点击中心 (TestContextMatchThenTap)" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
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
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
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
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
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
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
    defer store.deinit();
    var fake = FakeDevice{ .alloc = alloc, .frame_pix = &.{} };
    defer fake.taps.deinit(alloc);
    var token: CancelToken = .{};
    token.cancel();
    var ctx = makeTestContext(alloc, std.testing.io, &fake, &store, &token);
    defer ctx.deinit();
    try std.testing.expectError(error.Cancelled, ctx.waitUntil(@ptrCast(&ctx), condNever, 1000, 10));
}

test "OCR 无帧与未启用分别报错" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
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
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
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
