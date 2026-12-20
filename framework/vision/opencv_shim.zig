//! OpenCV 模板匹配 shim 的动态加载绑定（生产模板匹配/缩放/裁剪后端）。
//!
//! 裁剪静态构建的 OpenCV shim DLL 只有 5.4 MB 且性能与官方全量一致：
//!   - 构建：默认 `zig build` 把预编译 DLL 装进 zig-out/bin（`-Dopencv=false` 仅用于无识别构建）；
//!   - 运行：经 LoadLibraryExW 动态加载（不进链接期），加载失败时识别/缩放/裁剪
//!     fail-closed，不再回退纯 Zig 实现（exe 本身不链接该 DLL）；
//!   - 重建 DLL：third_party/opencv-shim/build_opencv_shim.ps1。
//! Zig 0.16 的 std.DynLib 在 Windows 上是 compileError，
//! 故 LoadLibraryExW / GetProcAddress 自声明 extern（同 device_mumu.zig 模式）。
//!
//! DLL ABI（third_party/opencv-shim/shim.cpp）：
//!   ocv_create(rgba, w, h, threads) -> handle   // 内部转 RGB 并持有副本
//!   ocv_match(handle, templRgba, tw, th, rx, ry, rw, rh, *score, *x, *y) -> 0
//!   ocv_destroy(handle)                          // alpha>127 为模板掩膜
//!   ABI v3: ocv_update / ocv_tmpl_create / ocv_tmpl_destroy / ocv_match_tmpl
//!   ABI v4: ocv_count_components(handle, tmpl, rx, ry, rw, rh, threshold, *count) -> 0
//!   ABI v6: ocv_set_threads(threads)；load 后立即设全局 OpenCV 线程数=1，
//!           避免首次 resize 以默认 12 线程建出常驻空闲线程池

const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const vision = @import("vision.zig");

/// 构建开关（默认 true）：开启时打包安装 shim DLL；动态加载代码本身
/// 恒编译，DLL 缺失时 load 返回 DllNotFound，由调用方 fail-closed。
pub const enabled = build_options.opencv;

pub const supported = builtin.os.tag == .windows;

const HANDLE = std.os.windows.HANDLE;

extern "kernel32" fn LoadLibraryExW(lpLibFileName: [*:0]const u16, hFile: ?HANDLE, dwFlags: u32) ?HANDLE;
extern "kernel32" fn GetProcAddress(hModule: HANDLE, lpProcName: [*:0]const u8) usize;
extern "kernel32" fn GetModuleFileNameW(hModule: ?HANDLE, lpFilename: [*]u16, nSize: u32) u32;

const LOAD_WITH_ALTERED_SEARCH_PATH: u32 = 0x0000_0008;

pub const ShimError = error{ DllNotFound, CreateFailed, OutOfMemory };

const FnCreate = *const fn ([*]const u8, i32, i32, i32) callconv(.c) ?*anyopaque;
const FnMatch = *const fn (*anyopaque, [*]const u8, i32, i32, i32, i32, i32, i32, *f64, *i32, *i32) callconv(.c) i32;
const FnResize = *const fn ([*]const u8, i32, i32, i32, i32, [*]u8) callconv(.c) i32;
const FnResizeFlipped = *const fn ([*]const u8, i32, i32, i32, i32, [*]u8) callconv(.c) i32;
const FnCrop = *const fn ([*]const u8, i32, i32, i32, i32, i32, i32, [*]u8) callconv(.c) i32;
const FnDestroy = *const fn (*anyopaque) callconv(.c) void;
const FnUpdate = *const fn (*anyopaque, [*]const u8, i32, i32) callconv(.c) i32;
const FnTmplCreate = *const fn ([*]const u8, [*]const u8, i32, i32) callconv(.c) ?*anyopaque;
const FnTmplDestroy = *const fn (*anyopaque) callconv(.c) void;
const FnMatchTmpl = *const fn (*anyopaque, *anyopaque, i32, i32, i32, i32, *f64, *i32, *i32) callconv(.c) i32;
const FnCountComponents = *const fn (*anyopaque, *anyopaque, i32, i32, i32, i32, f64, *i32) callconv(.c) i32;
const FnMatchAll = *const fn (*anyopaque, *anyopaque, i32, i32, i32, i32, f64, i32, [*]f64, [*]i32, [*]i32, *i32) callconv(.c) i32;
const FnSetThreads = *const fn (i32) callconv(.c) i32;
const FnTrimThreadScratch = *const fn () callconv(.c) void;

pub const Api = struct {
    create: FnCreate,
    match: FnMatch,
    destroy: FnDestroy,
    /// ABI v2 新增；旧 DLL 为空，调用方返回不可用/失败。
    resize: ?FnResize = null,
    /// ABI v5 新增：倒置源帧缩放+翻转目标；旧 DLL 为空，回退翻转后再 resize。
    resize_flipped: ?FnResizeFlipped = null,
    crop: ?FnCrop = null,
    /// ABI v3 新增；旧 DLL 为空，回退旧 ocv_create/ocv_match 路径。
    update: ?FnUpdate = null,
    tmpl_create: ?FnTmplCreate = null,
    tmpl_destroy: ?FnTmplDestroy = null,
    match_tmpl: ?FnMatchTmpl = null,
    /// ABI v4 新增；旧 DLL 为空，调用方回退逐点匹配路径。
    count_components: ?FnCountComponents = null,
    /// ABI v7 新增：多目标模板匹配（带 NMS）；旧 DLL 为空。
    match_all: ?FnMatchAll = null,
    /// ABI v6 新增；旧 DLL 为空，保持旧行为。
    set_threads: ?FnSetThreads = null,
    /// 可选：释放当前线程的 thread_local 匹配/泛洪/NMS 临时缓冲。
    trim_thread_scratch: ?FnTrimThreadScratch = null,
};

// DLL 句柄进程内只加载一次（库永不卸载，与 device_mumu.zig 的 nemu 加载一致）。
var cached_api: ?Api = null;
var api_mutex: std.Io.Mutex = .init;

fn bindFn(T: type, addr: usize) T {
    const p: *const anyopaque = @ptrFromInt(addr);
    return @ptrCast(@alignCast(p));
}

fn tryLoad(allocator: std.mem.Allocator, lib_path: []const u8) ?Api {
    const path16 = std.unicode.utf8ToUtf16LeAllocZ(allocator, lib_path) catch return null;
    defer allocator.free(path16);
    const lib = LoadLibraryExW(path16.ptr, null, LOAD_WITH_ALTERED_SEARCH_PATH) orelse return null;
    const hexec: HANDLE = lib;
    inline for (.{ "ocv_create", "ocv_match", "ocv_destroy" }) |name| {
        if (GetProcAddress(hexec, name) == 0) return null;
    }
    const resize_addr = GetProcAddress(hexec, "ocv_resize");
    const resize_flipped_addr = GetProcAddress(hexec, "ocv_resize_flipped");
    const crop_addr = GetProcAddress(hexec, "ocv_crop");
    const update_addr = GetProcAddress(hexec, "ocv_update");
    const tmpl_create_addr = GetProcAddress(hexec, "ocv_tmpl_create");
    const tmpl_destroy_addr = GetProcAddress(hexec, "ocv_tmpl_destroy");
    const match_tmpl_addr = GetProcAddress(hexec, "ocv_match_tmpl");
    const count_components_addr = GetProcAddress(hexec, "ocv_count_components");
    const match_all_addr = GetProcAddress(hexec, "ocv_match_all");
    const set_threads_addr = GetProcAddress(hexec, "ocv_set_threads");
    const trim_scratch_addr = GetProcAddress(hexec, "ocv_trim_thread_scratch");
    var api: Api = .{
        .create = bindFn(FnCreate, GetProcAddress(hexec, "ocv_create")),
        .match = bindFn(FnMatch, GetProcAddress(hexec, "ocv_match")),
        .destroy = bindFn(FnDestroy, GetProcAddress(hexec, "ocv_destroy")),
        .resize = if (resize_addr != 0) bindFn(FnResize, resize_addr) else null,
        .resize_flipped = if (resize_flipped_addr != 0) bindFn(FnResizeFlipped, resize_flipped_addr) else null,
        .crop = if (crop_addr != 0) bindFn(FnCrop, crop_addr) else null,
        .update = if (update_addr != 0) bindFn(FnUpdate, update_addr) else null,
        .tmpl_create = if (tmpl_create_addr != 0) bindFn(FnTmplCreate, tmpl_create_addr) else null,
        .tmpl_destroy = if (tmpl_destroy_addr != 0) bindFn(FnTmplDestroy, tmpl_destroy_addr) else null,
        .match_tmpl = if (match_tmpl_addr != 0) bindFn(FnMatchTmpl, match_tmpl_addr) else null,
        .count_components = if (count_components_addr != 0) bindFn(FnCountComponents, count_components_addr) else null,
        .match_all = if (match_all_addr != 0) bindFn(FnMatchAll, match_all_addr) else null,
        .trim_thread_scratch = if (trim_scratch_addr != 0) bindFn(FnTrimThreadScratch, trim_scratch_addr) else null,
    };
    if (set_threads_addr != 0) {
        api.set_threads = bindFn(FnSetThreads, set_threads_addr);
        // 首次 resize 发生在 Matcher 创建（ocv_create 设线程数）之前；这里先设为 1，
        // 防止 OpenCV 默认按逻辑核数建出 12 个工作线程的常驻池。
        _ = api.set_threads.?(1);
    }
    return api;
}

fn exeDirAlloc(allocator: std.mem.Allocator) ?[]u8 {
    var buf: [1024]u16 = undefined;
    const len = GetModuleFileNameW(null, &buf, buf.len);
    if (len == 0 or len >= buf.len) return null;
    const utf8 = std.unicode.utf16LeToUtf8Alloc(allocator, buf[0..len]) catch return null;
    const dir = std.fs.path.dirname(utf8) orelse {
        allocator.free(utf8);
        return null;
    };
    const owned = allocator.dupe(u8, dir) catch {
        allocator.free(utf8);
        return null;
    };
    allocator.free(utf8);
    return owned;
}

var cached_api_ready = std.atomic.Value(bool).init(false);

/// 释放当前线程的 OpenCV shim thread_local 临时缓冲（任务结束/空闲时调用）。
pub fn trimThreadScratch() void {
    if (!cached_api_ready.load(.acquire)) return;
    const api: *const Api = if (cached_api) |*a| a else return;
    if (api.trim_thread_scratch) |f| f();
}

/// 给 `vision.resize` 注入的 OpenCV 实现（运行时无纯 Zig 回退）。
fn resizeCached(allocator: std.mem.Allocator, src: *const vision.RgbaImage, w: u32, h: u32) anyerror!vision.RgbaImage {
    if (!cached_api_ready.load(.acquire)) return error.DllNotFound;
    const api: *const Api = if (cached_api) |*a| a else return error.DllNotFound;
    return resizeRgba(api, allocator, src, w, h);
}

/// 释放模板的预处理句柄（vision.deinitTemplate 回调）。
fn releasePrepared(ptr: *anyopaque) void {
    if (!cached_api_ready.load(.acquire)) return;
    if (cached_api) |*a| {
        if (a.tmpl_destroy) |f| f(ptr);
    }
}

fn install(api: Api) void {
    cached_api = api;
    vision.resize_impl = resizeCached;
    vision.template_release_impl = releasePrepared;
    cached_api_ready.store(true, .release);
}

/// 加载 shim DLL 并缓存（进程级一次）。dll_path 非空时只尝试该路径
/// （不走缓存，失败返回 DllNotFound）；为空时依次尝试：exe 同目录、
/// 相对 cwd 的 third_party 预编译路径、裸文件名（系统搜索）。
pub fn load(io: std.Io, allocator: std.mem.Allocator, dll_path: ?[]const u8) ShimError!*const Api {
    if (!supported) return error.DllNotFound;
    api_mutex.lockUncancelable(io);
    defer api_mutex.unlock(io);

    if (dll_path) |p| {
        const api = tryLoad(allocator, p) orelse return error.DllNotFound;
        install(api);
        return &cached_api.?;
    }
    if (cached_api) |*a| return a;

    if (exeDirAlloc(allocator)) |dir| {
        defer allocator.free(dir);
        if (std.fs.path.join(allocator, &.{ dir, "automation_opencv_shim.dll" })) |joined| {
            defer allocator.free(joined);
            if (tryLoad(allocator, joined)) |api| {
                install(api);
                return &cached_api.?;
            }
        } else |_| {}
    }
    if (tryLoad(allocator, "third_party/opencv-shim/prebuilt/automation_opencv_shim.dll")) |api| {
        install(api);
        return &cached_api.?;
    }
    if (tryLoad(allocator, "automation_opencv_shim.dll")) |api| {
        install(api);
        return &cached_api.?;
    }
    return error.DllNotFound;
}

/// 与 haystack 绑定的匹配器：创建时由 shim 持有转存的 RGB 帧副本，
/// 之后可反复 match 任意模板（模板 RGBA 转换用内部 scratch 复用缓冲）。
pub const Matcher = struct {
    api: *const Api,
    handle: *anyopaque,
    allocator: std.mem.Allocator,
    hay_w: i32,
    hay_h: i32,
    scratch: []u8 = &.{},
    /// worker 克隆共享 handle（shim 侧只读取 hay，线程安全），不负责销毁。
    owns_handle: bool = true,

    pub fn init(allocator: std.mem.Allocator, api: *const Api, hay: *const vision.RgbaImage, threads: i32) ShimError!Matcher {
        const handle = api.create(hay.pix.ptr, @intCast(hay.width), @intCast(hay.height), threads) orelse return error.CreateFailed;
        return .{
            .api = api,
            .handle = handle,
            .allocator = allocator,
            .hay_w = @intCast(hay.width),
            .hay_h = @intCast(hay.height),
        };
    }

    /// 为并发批量匹配克隆一个轻量 worker：共享只读 hay handle，独享 scratch 缓冲。
    /// 生命周期不得超过原 Matcher；由调用方销毁（deinit 不会 destroy 共享 handle）。
    pub fn cloneForWorker(self: *const Matcher, allocator: std.mem.Allocator) ShimError!*Matcher {
        const w = allocator.create(Matcher) catch return error.OutOfMemory;
        w.* = .{
            .api = self.api,
            .handle = self.handle,
            .allocator = allocator,
            .hay_w = self.hay_w,
            .hay_h = self.hay_h,
            .owns_handle = false,
        };
        return w;
    }

    pub fn deinit(self: *Matcher) void {
        if (self.owns_handle) self.api.destroy(self.handle);
        if (self.scratch.len > 0) self.allocator.free(self.scratch);
        self.* = undefined;
    }

    /// 复用 Hay 的 RGB 缓冲写入新帧（ABI v3）；旧 DLL 返回 false，由调用方重建。
    pub fn updateHay(self: *Matcher, hay: *const vision.RgbaImage) bool {
        const f = self.api.update orelse return false;
        if (f(self.handle, hay.pix.ptr, @intCast(hay.width), @intCast(hay.height)) != 0) return false;
        self.hay_w = @intCast(hay.width);
        self.hay_h = @intCast(hay.height);
        return true;
    }

    /// 模板预处理（ABI v3）：RGB + alpha mask 只构造一次，挂在 Template.prepared 上。
    /// 并发批量匹配前由调用线程先统一调用；worker 只读该句柄。
    pub fn prepareTemplate(self: *const Matcher, tmpl: *const vision.Template) void {
        const mutable: *vision.Template = @constCast(tmpl);
        if (@atomicLoad(?*anyopaque, &mutable.prepared, .acquire) != null) return;
        const create_f = self.api.tmpl_create orelse return;
        mutable.lockPrepare();
        defer mutable.unlockPrepare();
        if (mutable.prepared != null) return;
        if (mutable.width == 0 or mutable.height == 0) return;
        const n: usize = @as(usize, mutable.width) * mutable.height;
        if (mutable.rgb.len < n * 3 or mutable.mask.len < n) return;
        const handle = create_f(mutable.rgb.ptr, mutable.mask.ptr, @intCast(mutable.width), @intCast(mutable.height)) orelse return;
        @atomicStore(?*anyopaque, &mutable.prepared, handle, .release);
        // prepared 已持有 RGB+mask 副本；仅在明确记录 raw_owner 且未 pin 时用原分配器释放，
        // 避免跨分配器 free 破坏堆。旧 DLL 若无 match_tmpl 则保留 raw 走回退路径。
        if (self.api.match_tmpl != null and !mutable.raw_pinned and mutable.rgb.len > 0) {
            if (mutable.raw_owner) |owner| {
                vision.dropTemplateRaw(owner, mutable);
            }
        }
    }

    /// 整区匹配 + 阈值 4-连通域计数（ABI v4）：一次 matchTemplate 得结果矩阵后统计
    /// finite(score) < threshold 的连通域数；旧 DLL 或参数越界返回 null 由调用方回退。
    pub fn countComponents(self: *Matcher, tmpl: *const vision.Template, region: vision.Rect, threshold: f64) ?usize {
        if (tmpl.width == 0 or tmpl.height == 0) return null;
        const f = self.api.count_components orelse return null;
        if (region.x < 0 or region.y < 0 or region.w < @as(i32, @intCast(tmpl.width)) or
            region.h < @as(i32, @intCast(tmpl.height))) return null;
        if (@as(i64, region.x) + region.w > self.hay_w or @as(i64, region.y) + region.h > self.hay_h) return null;
        self.prepareTemplate(tmpl);
        const ph = tmpl.prepared orelse return null;
        var count: i32 = 0;
        const rc = f(self.handle, ph, region.x, region.y, region.w, region.h, threshold, &count);
        if (rc != 0 or count < 0) return null;
        return @intCast(count);
    }

    /// 多目标匹配（ABI v7）：返回阈值内按 y/x 排序的命中，同模板尺寸范围内做 NMS。
    /// 旧 DLL 无 match_all 或参数越界返回 null。
    pub fn matchAll(self: *Matcher, tmpl: *const vision.Template, region: vision.Rect, threshold: f64, out: []vision.MatchBox) ?usize {
        if (tmpl.width == 0 or tmpl.height == 0) return null;
        const f = self.api.match_all orelse return null;
        if (!(threshold > 0) or !std.math.isFinite(threshold)) return null;
        if (region.w <= 0 or region.h <= 0) return 0;
        const x0: i32 = @max(region.x, 0);
        const y0: i32 = @max(region.y, 0);
        const x1_64: i64 = @min(@as(i64, region.x) + region.w, @as(i64, self.hay_w));
        const y1_64: i64 = @min(@as(i64, region.y) + region.h, @as(i64, self.hay_h));
        if (x1_64 <= x0 or y1_64 <= y0) return 0;
        const x1: i32 = @intCast(x1_64);
        const y1: i32 = @intCast(y1_64);
        const rw: i32 = x1 - x0;
        const rh: i32 = y1 - y0;
        if (rw < @as(i32, @intCast(tmpl.width)) or rh < @as(i32, @intCast(tmpl.height))) return 0;
        if (out.len == 0) return 0;
        const cap: usize = @min(out.len, 256);
        var scores: [256]f64 = undefined;
        var xs: [256]i32 = undefined;
        var ys: [256]i32 = undefined;
        var count: i32 = 0;
        self.prepareTemplate(tmpl);
        const ph = tmpl.prepared orelse return null;
        const rc = f(self.handle, ph, x0, y0, rw, rh, threshold, @intCast(cap), &scores, &xs, &ys, &count);
        if (rc != 0 or count < 0) return null;
        const n: usize = @min(@as(usize, @intCast(count)), cap);
        var i: usize = 0;
        while (i < n) : (i += 1) {
            out[i] = .{ .score = scores[i], .x = xs[i], .y = ys[i] };
        }
        return n;
    }

    fn ensureScratch(self: *Matcher, needed: usize) ShimError!void {
        if (self.scratch.len >= needed) return;
        if (self.scratch.len > 0) self.allocator.free(self.scratch);
        self.scratch = self.allocator.alloc(u8, needed) catch return error.OutOfMemory;
    }

    /// 单点分数：把搜索区收缩为模板大小的单窗口，直接取该位置分数。
    /// 供需要结果矩阵的判定（连通域计数）使用；转换/调用失败返回最差分数。
    pub fn scoreAt(self: *Matcher, tmpl: *const vision.Template, x: i32, y: i32) f64 {
        if (tmpl.width == 0 or tmpl.height == 0) return 1.0;
        const n: usize = @as(usize, tmpl.width) * tmpl.height;
        self.prepareTemplate(tmpl);
        if (tmpl.prepared) |ph| {
            if (self.api.match_tmpl) |f| {
                var score: f64 = 0;
                var ox: i32 = 0;
                var oy: i32 = 0;
                const rc = f(self.handle, ph, x, y, @intCast(tmpl.width), @intCast(tmpl.height), &score, &ox, &oy);
                if (rc != 0 or !std.math.isFinite(score) or score >= 1e299) return 1.0;
                return score;
            }
        }
        if (tmpl.rgb.len < n * 3 or tmpl.mask.len < n) return 1.0;
        self.fillScratch(tmpl, n) catch return 1.0;
        var score: f64 = 0;
        var ox: i32 = 0;
        var oy: i32 = 0;
        const rc = self.api.match(self.handle, self.scratch.ptr, @intCast(tmpl.width), @intCast(tmpl.height), x, y, @intCast(tmpl.width), @intCast(tmpl.height), &score, &ox, &oy);
        if (rc != 0 or !std.math.isFinite(score) or score >= 1e299) return 1.0;
        return score;
    }

    fn fillScratch(self: *Matcher, tmpl: *const vision.Template, n: usize) ShimError!void {
        try self.ensureScratch(n * 4);
        var i: usize = 0;
        while (i < n) : (i += 1) {
            self.scratch[i * 4] = tmpl.rgb[i * 3];
            self.scratch[i * 4 + 1] = tmpl.rgb[i * 3 + 1];
            self.scratch[i * 4 + 2] = tmpl.rgb[i * 3 + 2];
            self.scratch[i * 4 + 3] = if (tmpl.mask[i] != 0) 255 else 0;
        }
    }

    /// 与 OpenCV 同语义（SQDIFF_NORMED + mask）；OpenCV 内部
    /// 结果矩阵扫描已跳过 NaN/Inf（见 shim.cpp 注记）。转换/调用失败时
    /// 返回最差分数（score=1.0），调用方据此判未命中。
    pub fn match(self: *Matcher, tmpl: *const vision.Template, region: vision.Rect) vision.MatchResult {
        if (tmpl.width == 0 or tmpl.height == 0) return .{};
        if (region.w <= 0 or region.h <= 0) return .{};
        // 区域裁剪（与 vision.clampRegion 同语义，在全图坐标系内）
        const x0: i32 = @max(region.x, 0);
        const y0: i32 = @max(region.y, 0);
        const x1_64: i64 = @min(@as(i64, region.x) + region.w, @as(i64, self.hay_w));
        const y1_64: i64 = @min(@as(i64, region.y) + region.h, @as(i64, self.hay_h));
        if (x1_64 <= x0 or y1_64 <= y0) return .{};
        const x1: i32 = @intCast(x1_64);
        const y1: i32 = @intCast(y1_64);
        const rw: i32 = x1 - x0;
        const rh: i32 = y1 - y0;
        if (rw < @as(i32, @intCast(tmpl.width)) or rh < @as(i32, @intCast(tmpl.height))) return .{};

        const n: usize = @as(usize, tmpl.width) * tmpl.height;
        self.prepareTemplate(tmpl);
        if (tmpl.prepared) |ph| {
            if (self.api.match_tmpl) |f| {
                var score: f64 = 0;
                var x: i32 = 0;
                var y: i32 = 0;
                const rc = f(self.handle, ph, x0, y0, rw, rh, &score, &x, &y);
                if (rc != 0 or !std.math.isFinite(score) or score >= 1e299) return .{};
                return .{ .score = score, .x = x, .y = y };
            }
        }
        if (tmpl.rgb.len < n * 3 or tmpl.mask.len < n) return .{};
        self.ensureScratch(n * 4) catch return .{};
        var i: usize = 0;
        while (i < n) : (i += 1) {
            self.scratch[i * 4] = tmpl.rgb[i * 3];
            self.scratch[i * 4 + 1] = tmpl.rgb[i * 3 + 1];
            self.scratch[i * 4 + 2] = tmpl.rgb[i * 3 + 2];
            self.scratch[i * 4 + 3] = if (tmpl.mask[i] != 0) 255 else 0;
        }
        var score: f64 = 0;
        var x: i32 = 0;
        var y: i32 = 0;
        const rc = self.api.match(self.handle, self.scratch.ptr, @intCast(tmpl.width), @intCast(tmpl.height), x0, y0, rw, rh, &score, &x, &y);
        if (rc != 0 or !std.math.isFinite(score) or score >= 1e299) return .{};
        return .{ .score = score, .x = x, .y = y };
    }
};

pub const ImageError = error{ Unsupported, OpFailed, OutOfMemory };

/// OpenCV INTER_CUBIC 缩放 RGBA（ABI v2）；旧 DLL 返回 Unsupported，调用方回退。
pub fn resizeRgba(
    api: *const Api,
    allocator: std.mem.Allocator,
    src: *const vision.RgbaImage,
    nw: u32,
    nh: u32,
) ImageError!vision.RgbaImage {
    if (api.resize == null) return error.Unsupported;
    if (nw == 0 or nh == 0) return .{ .width = 0, .height = 0, .pix = try allocator.alloc(u8, 0) };
    var dst = vision.RgbaImage{ .width = 0, .height = 0, .pix = &.{} };
    errdefer if (dst.pix.len > 0) allocator.free(dst.pix);
    try resizeRgbaInto(api, allocator, src, nw, nh, &dst);
    return dst;
}

/// 同 resizeRgba，但复用 dst 已有输出缓冲（尺寸变化时才重分配），
/// 供帧缓冲复用路径避免逐帧分配；失败时 dst 仍可安全释放。
pub fn resizeRgbaInto(
    api: *const Api,
    allocator: std.mem.Allocator,
    src: *const vision.RgbaImage,
    nw: u32,
    nh: u32,
    dst: *vision.RgbaImage,
) ImageError!void {
    const f = api.resize orelse return error.Unsupported;
    if (nw == 0 or nh == 0) {
        if (dst.pix.len > 0) allocator.free(dst.pix);
        dst.* = .{ .width = 0, .height = 0, .pix = &.{} };
        return;
    }
    const need: usize = @as(usize, nw) * nh * 4;
    if (dst.width != nw or dst.height != nh or dst.pix.len != need) {
        const fresh = allocator.alloc(u8, need) catch return error.OutOfMemory;
        if (dst.pix.len > 0) allocator.free(dst.pix);
        dst.pix = fresh;
        dst.width = nw;
        dst.height = nh;
    }
    if (f(src.pix.ptr, @intCast(src.width), @intCast(src.height), @intCast(nw), @intCast(nh), dst.pix.ptr) != 0)
        return error.OpFailed;
}

/// 倒置源帧直接缩放并翻转目标（ABI v5）；输出等价于先逐行翻转源再 resize。
pub fn resizeRgbaFlippedInto(
    api: *const Api,
    allocator: std.mem.Allocator,
    src: *const vision.RgbaImage,
    nw: u32,
    nh: u32,
    dst: *vision.RgbaImage,
) ImageError!void {
    const f = api.resize_flipped orelse return error.Unsupported;
    if (nw == 0 or nh == 0) {
        if (dst.pix.len > 0) allocator.free(dst.pix);
        dst.* = .{ .width = 0, .height = 0, .pix = &.{} };
        return;
    }
    const need: usize = @as(usize, nw) * nh * 4;
    if (dst.width != nw or dst.height != nh or dst.pix.len != need) {
        const fresh = allocator.alloc(u8, need) catch return error.OutOfMemory;
        if (dst.pix.len > 0) allocator.free(dst.pix);
        dst.pix = fresh;
        dst.width = nw;
        dst.height = nh;
    }
    if (f(src.pix.ptr, @intCast(src.width), @intCast(src.height), @intCast(nw), @intCast(nh), dst.pix.ptr) != 0)
        return error.OpFailed;
}

/// OpenCV 矩形裁剪 RGBA（ABI v2）；调用方保证区域在界内。
pub fn cropRgba(
    api: *const Api,
    allocator: std.mem.Allocator,
    src: *const vision.RgbaImage,
    region: vision.Rect,
) ImageError!vision.RgbaImage {
    const f = api.crop orelse return error.Unsupported;
    if (region.w <= 0 or region.h <= 0) return .{ .width = 0, .height = 0, .pix = try allocator.alloc(u8, 0) };
    const out = allocator.alloc(u8, @as(usize, @intCast(region.w)) * @as(usize, @intCast(region.h)) * 4) catch
        return error.OutOfMemory;
    errdefer allocator.free(out);
    if (f(src.pix.ptr, @intCast(src.width), @intCast(src.height), region.x, region.y, region.w, region.h, out.ptr) != 0)
        return error.OpFailed;
    return .{ .width = @intCast(region.w), .height = @intCast(region.h), .pix = out };
}

// ---- 测试 ----

test "load 不存在的 dll 路径返回 DllNotFound" {
    try std.testing.expectError(error.DllNotFound, load(std.testing.io, std.testing.allocator, "nope/no_such_shim.dll"));
}

test "opencv shim 匹配植入模板" {
    if (!supported) return error.SkipZigTest;
    const alloc = std.testing.allocator;
    const api = load(std.testing.io, alloc, null) catch |err| {
        if (err == error.DllNotFound) return error.SkipZigTest;
        return err;
    };
    // 确定性底纹 120x100 + 贴入 24x18 图案于 (40,30)（构造方式与 vision 测试一致）
    const hay_pix = try alloc.alloc(u8, 120 * 100 * 4);
    defer alloc.free(hay_pix);
    var y: u32 = 0;
    while (y < 100) : (y += 1) {
        var x: u32 = 0;
        while (x < 120) : (x += 1) {
            const i = (@as(usize, y) * 120 + x) * 4;
            hay_pix[i] = @intCast((x * 37 + y * 91) % 251);
            hay_pix[i + 1] = @intCast(x % 256);
            hay_pix[i + 2] = @intCast(y % 256);
            hay_pix[i + 3] = 255;
        }
    }
    const tmpl_rgb = try alloc.alloc(u8, 24 * 18 * 3);
    defer alloc.free(tmpl_rgb);
    const tmpl_mask = try alloc.alloc(u8, 24 * 18);
    defer alloc.free(tmpl_mask);
    var py: u32 = 0;
    while (py < 18) : (py += 1) {
        var px: u32 = 0;
        while (px < 24) : (px += 1) {
            const r: u8 = @intCast(200 - px);
            const g: u8 = @intCast(60 + py);
            const b: u8 = @intCast((px * py) % 256);
            const ti = (@as(usize, py) * 24 + px) * 3;
            tmpl_rgb[ti] = r;
            tmpl_rgb[ti + 1] = g;
            tmpl_rgb[ti + 2] = b;
            tmpl_mask[ti / 3] = 255;
            const di = (@as(usize, 30 + py) * 120 + (40 + px)) * 4;
            hay_pix[di] = r;
            hay_pix[di + 1] = g;
            hay_pix[di + 2] = b;
            hay_pix[di + 3] = 255;
        }
    }
    const tmpl = vision.Template{ .name = "test", .width = 24, .height = 18, .rgb = tmpl_rgb, .mask = tmpl_mask };
    var hay = vision.RgbaImage{ .width = 120, .height = 100, .pix = hay_pix };

    var matcher = try Matcher.init(alloc, api, &hay, 1);
    defer matcher.deinit();
    const r = matcher.match(&tmpl, vision.default_rect);
    try std.testing.expect(r.score < 0.01);
    try std.testing.expectEqual(@as(i32, 40), r.x);
    try std.testing.expectEqual(@as(i32, 30), r.y);
    // 子区域搜索复用同一 matcher（scratch 复用路径）
    const r2 = matcher.match(&tmpl, .{ .x = 30, .y = 20, .w = 60, .h = 50 });
    try std.testing.expect(r2.score < 0.01);
    try std.testing.expectEqual(@as(i32, 40), r2.x);
    try std.testing.expectEqual(@as(i32, 30), r2.y);
}
