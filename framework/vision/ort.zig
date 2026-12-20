//! ONNX Runtime 真实现（PP-OCRv4 det/rec）。
//!
//! 集成路线（2026-12-13 定版，基准实测见 dev/bench_ocr.zig）：
//! - 运行时动态加载 onnxruntime.dll：LoadLibraryExW -> OrtGetApiBase -> GetApi(17)，
//!   与 MuMu nemu 加载同一模式（Zig 0.16 的 std.DynLib 在 Windows 不可用）；
//!   类型经 @cImport vendored 的 onnxruntime_c_api.h（v1.17.1，与随包 dll 同版本）。
//! - dll/模型缺失时 init 返回 OrtUnavailable，engine 降级 NullOcr。
//! - rec 会话用默认 intra-op 线程数（实测 intra=1 比默认慢 2.7 倍）；
//!   det 会话 intra=4（实测最优）。会话创建约 160~240ms，一次性成本。
//! - 预处理/CTC/DB 后处理语义逐项对齐 ingot：
//!   rec 高 48、宽按长宽比 round 且 >=4、放大 >1.5x 走最近邻否则双线性、
//!   归一化 v/255*2-1；det 最长边 960、边长 round 到 32 倍数、ImageNet 归一；
//!   DB 二值 0.3 / box 0.6 / unclip 1.5 / minsize 3。
//!
//! 说明：构建开关 -Dort 是旧占位（build.zig 保留兼容），本实现不再看它，
//! 是否启用完全由运行时 dll+模型是否存在决定。

const std = @import("std");
const builtin = @import("builtin");
const c = @import("ort_c_api.zig");
const env = @import("../env.zig");
const ocr_mod = @import("ocr.zig");
const vision = @import("vision.zig");

pub const supported = builtin.os.tag == .windows;

const HANDLE = std.os.windows.HANDLE;
extern "kernel32" fn LoadLibraryExW(lpLibFileName: [*:0]const u16, hFile: ?HANDLE, dwFlags: u32) ?HANDLE;
extern "kernel32" fn GetProcAddress(hModule: HANDLE, lpProcName: [*:0]const u8) usize;
const LOAD_WITH_ALTERED_SEARCH_PATH: u32 = 0x0000_0008;

const ApiBase = struct {
    getApi: *const fn (u32) callconv(.c) ?*const c.OrtApi,
    getVersionString: *const fn () callconv(.c) [*:0]const u8,
};

const rec_height: usize = 48;
const det_limit: f64 = 960;
const api_version: u32 = 17;

pub const InitError = error{ OrtUnavailable, OutOfMemory };

const SessionImpl = struct {
    sess: *c.OrtSession,
    in_name: [*:0]const u8,
    out_name: [*:0]const u8,
    /// 每次 Run 后回收未使用的 CPU arena chunk（动态宽度 OCR 的 arena 按历史峰值保留内存）。
    run_options: ?*c.OrtRunOptions = null,
};

pub const OrtOcr = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    api: *const c.OrtApi,
    version: [*:0]const u8,
    env: *c.OrtEnv,
    meminfo: *c.OrtMemoryInfo,
    ort_alloc: *c.OrtAllocator,

    rec: ?*SessionImpl = null,
    det: ?*SessionImpl = null,
    /// det 模型路径：首次 area() 才建会话（当前任务链只用 rec）。
    det_path: []u8 = &.{},
    det_checked: bool = false,
    dict_buf: []u8 = &.{},
    dict: [][]const u8 = &.{},

    mutex: std.Io.Mutex = .init,
    box_debug: bool = false,
    rec_batch_buf: []f32 = &.{},
    det_buf: []f32 = &.{},
    det_bin: []u8 = &.{},
    det_seen: []u8 = &.{},
    det_stack: []i32 = &.{},
    det_comp: []i32 = &.{},
    det_pts: []PtF = &.{},
    det_hull: []PtF = &.{},

    /// 加载 dll + rec 模型 + 字典（det 存在才加载，失败不阻断 rec）。
    /// 失败统一映射 OrtUnavailable（细节写 stderr 日志），OutOfMemory 直传。
    pub fn init(allocator: std.mem.Allocator, io: std.Io, ocr_dir: []const u8) InitError!*OrtOcr {
        if (!supported) return error.OrtUnavailable;
        const self = allocator.create(OrtOcr) catch return error.OutOfMemory;
        errdefer allocator.destroy(self);
        self.* = .{
            .allocator = allocator,
            .io = io,
            .api = undefined,
            .version = "",
            .env = undefined,
            .meminfo = undefined,
            .ort_alloc = undefined,
        };

        const lib = loadDll(allocator, ocr_dir) catch |err| {
            std.debug.print("[warn] ocr: onnxruntime.dll 加载失败 ({s})\n", .{@errorName(err)});
            return error.OrtUnavailable;
        };
        const addr = GetProcAddress(lib, "OrtGetApiBase");
        if (addr == 0) {
            std.debug.print("[warn] ocr: OrtGetApiBase 导出缺失\n", .{});
            return error.OrtUnavailable;
        }
        const get_base: *const fn () callconv(.c) *const ApiBase = @ptrFromInt(addr);
        const base = get_base();
        self.version = base.getVersionString();
        const api_any = base.getApi(api_version) orelse {
            std.debug.print("[warn] ocr: GetApi({d}) 失败（dll 版本 {s}）\n", .{ api_version, self.version });
            return error.OrtUnavailable;
        };
        self.api = @ptrCast(@constCast(api_any));

        {
            var tmp: ?*c.OrtEnv = null;
            self.check(self.api.CreateEnv.?(c.ORT_LOGGING_LEVEL_FATAL, "automation", &tmp)) catch return error.OrtUnavailable;
            self.env = tmp.?;
        }
        errdefer self.api.ReleaseEnv.?(self.env);
        {
            var tmp: ?*c.OrtMemoryInfo = null;
            self.check(self.api.CreateCpuMemoryInfo.?(c.OrtArenaAllocator, c.OrtMemTypeDefault, &tmp)) catch return error.OrtUnavailable;
            self.meminfo = tmp.?;
        }
        errdefer self.api.ReleaseMemoryInfo.?(self.meminfo);
        {
            var tmp: ?*c.OrtAllocator = null;
            self.check(self.api.GetAllocatorWithDefaultOptions.?(&tmp)) catch return error.OrtUnavailable;
            self.ort_alloc = tmp.?;
        }

        // 字典
        const dict_path = std.fs.path.join(allocator, &.{ ocr_dir, "ppocr_keys_v1.txt" }) catch return error.OutOfMemory;
        defer allocator.free(dict_path);
        self.dict_buf = std.Io.Dir.cwd().readFileAlloc(io, dict_path, allocator, .limited(16 << 20)) catch {
            std.debug.print("[warn] ocr: 字典不存在 {s}\n", .{dict_path});
            return error.OrtUnavailable;
        };
        errdefer allocator.free(self.dict_buf);
        self.dict = parseDict(allocator, self.dict_buf) catch return error.OutOfMemory;
        errdefer allocator.free(self.dict);
        if (self.dict.len == 0) return error.OrtUnavailable;

        // rec（必需）
        const rec_path = std.fs.path.join(allocator, &.{ ocr_dir, "ch_PP-OCRv4_rec_mobile.onnx" }) catch return error.OutOfMemory;
        defer allocator.free(rec_path);
        // 默认 2 线程：OCR 密集窗口实测 CPU 15.4→10.1s，任务墙钟不慢；
        // 1 线程仅再省 ~0.5s CPU 却让剧情跳过慢 2.5s，0=ORT 默认线程数。
        var rec_threads: i32 = 2;
        if (env.getAlloc(allocator, "AUTOMATION_OCR_THREADS")) |v| {
            defer allocator.free(v);
            rec_threads = std.fmt.parseInt(i32, v, 10) catch 2;
        }
        self.rec = self.createSession(rec_path, rec_threads, false) catch |err| {
            std.debug.print("[warn] ocr: rec 会话创建失败 {s} ({s})\n", .{ rec_path, @errorName(err) });
            return error.OrtUnavailable;
        };
        errdefer self.releaseSession(self.rec.?);

        // det（可选）：只记录路径，首次 area() 时再建会话。
        // 当前任务链只用 rec（text/text_batch）；不加载 det 可省约 10MB 工作集、
        // 12MB 私有内存和 2~3 个线程，同时保留 Area 能力。
        self.det_path = std.fs.path.join(allocator, &.{ ocr_dir, "ch_PP-OCRv4_det_mobile.onnx" }) catch return error.OutOfMemory;
        self.box_debug = env.isSet(allocator, "AUTOMATION_OCR_BOX_DEBUG");
        return self;
    }

    pub fn deinit(self: *OrtOcr) void {
        if (self.det) |d| self.releaseSession(d);
        if (self.rec) |r| self.releaseSession(r);
        if (self.det_path.len > 0) self.allocator.free(self.det_path);
        if (self.rec_batch_buf.len > 0) self.allocator.free(self.rec_batch_buf);
        if (self.det_buf.len > 0) self.allocator.free(self.det_buf);
        self.freeDetPostScratch();
        if (self.dict.len > 0) self.allocator.free(self.dict);
        if (self.dict_buf.len > 0) self.allocator.free(self.dict_buf);
        self.api.ReleaseMemoryInfo.?(self.meminfo);
        self.api.ReleaseEnv.?(self.env);
        self.allocator.destroy(self);
    }

    pub fn asOcr(self: *OrtOcr) ocr_mod.Ocr {
        return .{ .ptr = self, .vtable = &vtable };
    }

    // ---- ORT 基础封装 ----

    fn check(self: *OrtOcr, st: ?*c.OrtStatus) ocr_mod.OcrError!void {
        if (st) |s| {
            const msg = self.api.GetErrorMessage.?(s);
            std.debug.print("[warn] ocr ort: {s}\n", .{msg});
            self.api.ReleaseStatus.?(s);
            return error.OrtFailed;
        }
    }

    fn createSession(self: *OrtOcr, model_path: []const u8, intra_threads: i32, disable_arena: bool) InitError!*SessionImpl {
        var opts: ?*c.OrtSessionOptions = null;
        self.check(self.api.CreateSessionOptions.?(&opts)) catch return error.OrtUnavailable;
        defer self.api.ReleaseSessionOptions.?(opts.?);
        self.check(self.api.SetSessionGraphOptimizationLevel.?(opts.?, c.ORT_ENABLE_ALL)) catch return error.OrtUnavailable;
        // ONNX Runtime 默认允许 intra/inter-op 线程自旋等活；任务高频 OCR（约 10 次/秒）时
        // 5 个 OCR 线程会持续占 ~1.5 核（实测幕间战斗 773s CPU / 465s 挂钟，主任务线程仅 ~100s）。
        // 关闭自旋让空闲线程睡在事件上；批 OCR 的唤醒延迟远小于推理本身。
        if (self.api.AddSessionConfigEntry) |add_cfg| {
            const spin_keys = [_][*:0]const u8{
                "session.intra_op.allow_spinning",
                "session.inter_op.allow_spinning",
            };
            for (spin_keys) |key| {
                if (add_cfg(opts.?, key, "0")) |st| {
                    std.debug.print("[warn] ocr ort config {s}=0 失败: {s}\n", .{ key, self.api.GetErrorMessage.?(st) });
                    self.api.ReleaseStatus.?(st);
                }
            }
        }
        // OCR 输入宽度随文本行宽度/批大小变化（rowText 4×335×36 即可把默认 BFC arena 从 ~40MB 推到 ~92MB），
        // 且 arena 默认不归还系统。用 ORT 1.17 RunOption 在每次 Run 后回收未用 chunk：真实幕间场景
        // OCR 内存 93MB→42~49MB，总耗时基本不变（实测 2311ms vs 2298ms）。失败仅告警、不阻断 OCR。
        var run_options: ?*c.OrtRunOptions = null;
        if (!disable_arena) {
            if (self.api.CreateRunOptions) |create_ro| {
                if (self.api.ReleaseRunOptions != null) {
                    self.check(create_ro(&run_options)) catch {
                        std.debug.print("[warn] ocr ort: CreateRunOptions 失败，跳过 arena shrinkage\n", .{});
                        run_options = null;
                    };
                }
            }
            if (run_options) |ro| {
                if (self.api.AddRunConfigEntry) |add_cfg| {
                    if (add_cfg(ro, "memory.enable_memory_arena_shrinkage", "cpu:0")) |st| {
                        std.debug.print("[warn] ocr ort: arena shrinkage 配置失败: {s}\n", .{self.api.GetErrorMessage.?(st)});
                        self.api.ReleaseStatus.?(st);
                        self.api.ReleaseRunOptions.?(ro);
                        run_options = null;
                    }
                } else {
                    self.api.ReleaseRunOptions.?(ro);
                    run_options = null;
                }
            }
        }
        errdefer if (run_options) |ro| {
            if (self.api.ReleaseRunOptions) |rel| rel(ro);
        };
        if (intra_threads > 0) {
            self.check(self.api.SetIntraOpNumThreads.?(opts.?, intra_threads)) catch return error.OrtUnavailable;
            self.check(self.api.SetInterOpNumThreads.?(opts.?, 1)) catch return error.OrtUnavailable;
        }
        if (disable_arena) {
            if (self.api.DisableCpuMemArena) |dis_arena| {
                self.check(dis_arena(opts.?)) catch {};
            }
        }
        const path16 = std.unicode.utf8ToUtf16LeAllocZ(self.allocator, model_path) catch return error.OutOfMemory;
        defer self.allocator.free(path16);
        var sess: ?*c.OrtSession = null;
        self.check(self.api.CreateSession.?(self.env, path16.ptr, opts.?, &sess)) catch return error.OrtUnavailable;
        errdefer self.api.ReleaseSession.?(sess.?);

        var in_name: [*c]u8 = null;
        var out_name: [*c]u8 = null;
        self.check(self.api.SessionGetInputName.?(sess.?, 0, self.ort_alloc, &in_name)) catch return error.OrtUnavailable;
        errdefer _ = self.api.AllocatorFree.?(self.ort_alloc, in_name);
        self.check(self.api.SessionGetOutputName.?(sess.?, 0, self.ort_alloc, &out_name)) catch return error.OrtUnavailable;
        errdefer _ = self.api.AllocatorFree.?(self.ort_alloc, out_name);

        const impl = self.allocator.create(SessionImpl) catch return error.OutOfMemory;
        impl.* = .{
            .sess = sess.?,
            .in_name = @ptrCast(in_name),
            .out_name = @ptrCast(out_name),
            .run_options = run_options,
        };
        return impl;
    }

    /// 首次 area() 时懒建 det 会话；失败只告警一次，避免每个任务重复尝试。
    fn ensureDetLocked(self: *OrtOcr) void {
        if (self.det != null or self.det_checked) return;
        self.det_checked = true;
        if (self.det_path.len == 0 or !fileExists(self.io, self.det_path)) {
            std.debug.print("[warn] ocr: det 模型缺失，Area 将不可用\n", .{});
            return;
        }
        self.det = self.createSession(self.det_path, 4, true) catch |err| {
            std.debug.print("[warn] ocr: det 会话创建失败 ({s})，Area 将不可用\n", .{@errorName(err)});
            return;
        };
    }

    fn freeDetPostScratch(self: *OrtOcr) void {
        if (self.det_bin.len > 0) {
            self.allocator.free(self.det_bin);
            self.det_bin = &.{};
        }
        if (self.det_seen.len > 0) {
            self.allocator.free(self.det_seen);
            self.det_seen = &.{};
        }
        if (self.det_stack.len > 0) {
            self.allocator.free(self.det_stack);
            self.det_stack = &.{};
        }
        if (self.det_comp.len > 0) {
            self.allocator.free(self.det_comp);
            self.det_comp = &.{};
        }
        if (self.det_pts.len > 0) {
            self.allocator.free(self.det_pts);
            self.det_pts = &.{};
        }
        if (self.det_hull.len > 0) {
            self.allocator.free(self.det_hull);
            self.det_hull = &.{};
        }
    }

    /// 任务结束后释放 OCR 临时缓冲与低频 det 会话（下次 area()/OCR 按需懒重建，降低空闲常驻内存）。
    pub fn trimBuffers(self: *OrtOcr) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.rec_batch_buf.len > 0) {
            self.allocator.free(self.rec_batch_buf);
            self.rec_batch_buf = &.{};
        }
        if (self.det_buf.len > 0) {
            self.allocator.free(self.det_buf);
            self.det_buf = &.{};
        }
        self.freeDetPostScratch();
        if (self.det) |d| {
            self.releaseSession(d);
            self.det = null;
            self.det_checked = false;
        }
    }

    fn releaseSession(self: *OrtOcr, s: *SessionImpl) void {
        _ = self.api.AllocatorFree.?(self.ort_alloc, @constCast(s.in_name));
        _ = self.api.AllocatorFree.?(self.ort_alloc, @constCast(s.out_name));
        if (s.run_options) |ro| {
            if (self.api.ReleaseRunOptions) |rel| rel(ro);
        }
        self.api.ReleaseSession.?(s.sess);
        self.allocator.destroy(s);
    }

    fn runBatch(self: *OrtOcr, sess: *SessionImpl, data: []f32, shape: []const i64) ocr_mod.OcrError!*c.OrtValue {
        var in_val: ?*c.OrtValue = null;
        try self.check(self.api.CreateTensorWithDataAsOrtValue.?(self.meminfo, data.ptr, data.len * @sizeOf(f32), shape.ptr, shape.len, c.ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &in_val));
        defer self.api.ReleaseValue.?(in_val.?);
        const in_names = [_][*:0]const u8{sess.in_name};
        const out_names = [_][*:0]const u8{sess.out_name};
        const inputs = [_]*c.OrtValue{in_val.?};
        var out: ?*c.OrtValue = null;
        try self.check(self.api.Run.?(sess.sess, sess.run_options, &in_names, &inputs, 1, &out_names, 1, &out));
        return out.?;
    }

    fn tensorData(self: *OrtOcr, val: *c.OrtValue, dims_out: *[4]i64) ocr_mod.OcrError!struct { data: []f32, ndims: usize } {
        var info: ?*c.OrtTensorTypeAndShapeInfo = null;
        try self.check(self.api.GetTensorTypeAndShape.?(val, &info));
        defer self.api.ReleaseTensorTypeAndShapeInfo.?(info.?);
        var nd: usize = 0;
        try self.check(self.api.GetDimensionsCount.?(info.?, &nd));
        const n = @min(nd, 4);
        if (n > 0) try self.check(self.api.GetDimensions.?(info.?, dims_out, n));
        var elem_type: c.enum_ONNXTensorElementDataType = c.ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED;
        try self.check(self.api.GetTensorElementType.?(info.?, &elem_type));
        if (elem_type != c.ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) return error.OrtFailed;
        var total: usize = 1;
        for (dims_out[0..n]) |d| {
            if (d <= 0) return error.OrtFailed;
            const ud = std.math.cast(usize, d) orelse return error.OrtFailed;
            total = std.math.mul(usize, total, ud) catch return error.OrtFailed;
        }
        var ptr: ?*anyopaque = null;
        try self.check(self.api.GetTensorMutableData.?(val, &ptr));
        const fp: [*]f32 = @ptrCast(@alignCast(ptr orelse return error.OrtFailed));
        return .{ .data = fp[0..total], .ndims = n };
    }

    fn ensureRecBatchBuf(self: *OrtOcr, n: usize) ocr_mod.OcrError!void {
        if (self.rec_batch_buf.len < n) {
            const nb = self.allocator.alloc(f32, n) catch return error.OutOfMemory;
            if (self.rec_batch_buf.len > 0) self.allocator.free(self.rec_batch_buf);
            self.rec_batch_buf = nb;
        }
    }

    fn ensureDetBuf(self: *OrtOcr, n: usize) ocr_mod.OcrError!void {
        if (self.det_buf.len < n) {
            const nb = self.allocator.alloc(f32, n) catch return error.OutOfMemory;
            if (self.det_buf.len > 0) self.allocator.free(self.det_buf);
            self.det_buf = nb;
        }
    }

    fn ensureSliceCap(comptime T: type, allocator: std.mem.Allocator, buf: *[]T, needed: usize, preserve: bool) !void {
        if (buf.*.len >= needed) return;
        const cap = @max(needed, buf.*.len *| 2);
        const fresh = allocator.alloc(T, cap) catch return error.OutOfMemory;
        if (buf.*.len > 0) {
            if (preserve) @memcpy(fresh[0..buf.*.len], buf.*);
            allocator.free(buf.*);
        }
        buf.* = fresh;
    }

    fn ensureDetPostGrid(self: *OrtOcr, n: usize) !void {
        const bit_bytes = (n + 7) / 8;
        try ensureSliceCap(u8, self.allocator, &self.det_bin, bit_bytes, false);
        try ensureSliceCap(u8, self.allocator, &self.det_seen, bit_bytes, false);
        const init_comp = @min(n, 4096);
        try ensureSliceCap(i32, self.allocator, &self.det_stack, init_comp, false);
        try ensureSliceCap(i32, self.allocator, &self.det_comp, init_comp, false);
        try ensureSliceCap(PtF, self.allocator, &self.det_pts, init_comp, false);
        try ensureSliceCap(PtF, self.allocator, &self.det_hull, init_comp + 1, false);
    }

    // ---- ocr.Ocr 实现 ----

    const vtable: ocr_mod.VTable = .{
        .text = textFn,
        .int = intFn,
        .area = areaFn,
        .area_filtered = areaFilteredFn,
        .area_lines = areaLinesFn,
        .text_batch = textBatchFn,
    };

    fn selfOf(ptr: *anyopaque) *OrtOcr {
        return @ptrCast(@alignCast(ptr));
    }

    fn textFn(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision.RgbaImage, r: vision.Rect) ocr_mod.OcrError!ocr_mod.TextResult {
        const self = selfOf(ptr);
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.textLocked(alloc, img, r);
    }

    fn decodeCtcOwned(self: *OrtOcr, alloc: std.mem.Allocator, data: []const f32, T: usize, C: usize) ocr_mod.OcrError!struct { text: []const u8, conf: f64 } {
        var stack_buf: [256]u8 = undefined;
        var fw = std.Io.Writer.fixed(&stack_buf);
        if (ctcGreedy(data, T, C, self.dict, &fw)) |conf| {
            const owned = alloc.dupe(u8, fw.buffered()) catch return error.OutOfMemory;
            return .{ .text = owned, .conf = conf };
        } else |err| switch (err) {
            error.OutOfMemory => {
                var aw = std.Io.Writer.Allocating.init(alloc);
                errdefer aw.deinit();
                const conf = try ctcGreedy(data, T, C, self.dict, &aw.writer);
                const owned = aw.toOwnedSlice() catch return error.OutOfMemory;
                return .{ .text = owned, .conf = conf };
            },
            else => return err,
        }
    }

    fn textLocked(self: *OrtOcr, alloc: std.mem.Allocator, img: *const vision.RgbaImage, r: vision.Rect) ocr_mod.OcrError!ocr_mod.TextResult {
        const rec = self.rec orelse return error.OcrUnavailable;
        const rect = clampRect(img, r) orelse return error.EmptyCrop;
        const pts = rectPts(rect);
        const W = cropWidth(pts);
        try self.ensureRecBatchBuf(3 * rec_height * W);
        fillQuad(img, pts, rect, self.rec_batch_buf, 0, W, W);
        const shape = [_]i64{ 1, 3, rec_height, @intCast(W) };
        const out_val = try self.runBatch(rec, self.rec_batch_buf[0 .. 3 * rec_height * W], &shape);
        defer self.api.ReleaseValue.?(out_val);
        var dims: [4]i64 = .{ 0, 0, 0, 0 };
        const td = try self.tensorData(out_val, &dims);
        if (td.ndims != 3 or dims[0] != 1) return error.OrtFailed;
        const dec = try self.decodeCtcOwned(alloc, td.data, @intCast(dims[1]), @intCast(dims[2]));
        return .{ .text = dec.text, .confidence = dec.conf };
    }

    fn textBatchFn(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision.RgbaImage, rois: []const vision.Rect) ocr_mod.OcrError![]ocr_mod.TextResult {
        const self = selfOf(ptr);
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.textBatchLocked(alloc, img, rois);
    }

    /// 批 rec：按宽度排序，相同宽度的 ROI 每 4 个一组（Maa OCRBatcher 的
    /// batch 4 / 同 shape 分组），一次 ORT 推理后按行解码，结果顺序与入参一致。
    fn textBatchLocked(self: *OrtOcr, alloc: std.mem.Allocator, img: *const vision.RgbaImage, rois: []const vision.Rect) ocr_mod.OcrError![]ocr_mod.TextResult {
        const rec = self.rec orelse return error.OcrUnavailable;
        const n = rois.len;
        const out = alloc.alloc(ocr_mod.TextResult, n) catch return error.OutOfMemory;
        if (n == 0) return out;

        const stack_cap: usize = 16;
        var done_stack: [stack_cap]bool = undefined;
        var rects_stack: [stack_cap]vision.Rect = undefined;
        var widths_stack: [stack_cap]usize = undefined;
        var order_stack: [stack_cap]usize = undefined;

        const use_stack = n <= stack_cap;
        const done = if (use_stack) done_stack[0..n] else (alloc.alloc(bool, n) catch {
            alloc.free(out);
            return error.OutOfMemory;
        });
        defer if (!use_stack) alloc.free(done);
        @memset(done, false);
        errdefer {
            for (out, 0..) |res, i| {
                if (done[i]) alloc.free(res.text);
            }
            alloc.free(out);
        }

        const rects = if (use_stack) rects_stack[0..n] else (alloc.alloc(vision.Rect, n) catch return error.OutOfMemory);
        defer if (!use_stack) alloc.free(rects);
        const widths = if (use_stack) widths_stack[0..n] else (alloc.alloc(usize, n) catch return error.OutOfMemory);
        defer if (!use_stack) alloc.free(widths);
        const order = if (use_stack) order_stack[0..n] else (alloc.alloc(usize, n) catch return error.OutOfMemory);
        defer if (!use_stack) alloc.free(order);
        for (rois, 0..) |r, i| {
            const rect = clampRect(img, r) orelse return error.EmptyCrop;
            rects[i] = rect;
            widths[i] = cropWidth(rectPts(rect));
            order[i] = i;
        }
        // 按宽度升序插入排序（n 通常 <= 8，手写避免分配）。
        var si: usize = 1;
        while (si < n) : (si += 1) {
            const v = order[si];
            var sj = si;
            while (sj > 0 and widths[order[sj - 1]] > widths[v]) : (sj -= 1) {
                order[sj] = order[sj - 1];
            }
            order[sj] = v;
        }

        const max_batch: usize = 4;
        var lo: usize = 0;
        while (lo < n) {
            // 只合并相同宽度：rec 输入宽度即 shape，不同宽补零会改变末尾字符的上下文，
            // 不能保证与单 ROI rec 文本逐字一致（Maa 同样按相同 shape 分组）。
            const w0 = widths[order[lo]];
            var hi = lo + 1;
            while (hi < n and hi - lo < max_batch and widths[order[hi]] == w0) hi += 1;
            const batch_n = hi - lo;
            const wmax = widths[order[hi - 1]];
            const plane = rec_height * wmax;
            try self.ensureRecBatchBuf(batch_n * 3 * plane);
            // 同宽度分组后每个 ROI 的 W 都等于 wmax，fillQuad 会写满 batch_n*3*plane
            // 的每个元素，无需先整块清零。
            for (lo..hi) |k| {
                const bi = order[k];
                fillQuad(img, rectPts(rects[bi]), rects[bi], self.rec_batch_buf, (k - lo) * 3 * plane, widths[bi], wmax);
            }
            const shape = [_]i64{ @intCast(batch_n), 3, rec_height, @intCast(wmax) };
            const out_val = try self.runBatch(rec, self.rec_batch_buf[0 .. batch_n * 3 * plane], &shape);
            defer self.api.ReleaseValue.?(out_val);
            var dims: [4]i64 = .{ 0, 0, 0, 0 };
            const td = try self.tensorData(out_val, &dims);
            if (td.ndims != 3 or dims[0] != @as(i64, @intCast(batch_n))) return error.OrtFailed;
            const T: usize = @intCast(dims[1]);
            const C: usize = @intCast(dims[2]);
            if (C == 0 or td.data.len < batch_n * T * C) return error.OrtFailed;
            for (lo..hi) |k| {
                const bi = order[k];
                const dec = try self.decodeCtcOwned(alloc, td.data[(k - lo) * T * C .. (k - lo + 1) * T * C], T, C);
                out[bi] = .{ .text = dec.text, .confidence = dec.conf };
                done[bi] = true;
            }
            lo = hi;
        }
        return out;
    }

    fn intFn(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision.RgbaImage, r: vision.Rect) ocr_mod.OcrError!i64 {
        const self = selfOf(ptr);
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const res = try self.textLocked(alloc, img, r);
        defer alloc.free(res.text);
        return parseDigits(res.text);
    }

    fn areaFn(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision.RgbaImage) ocr_mod.OcrError![][]const u8 {
        const self = selfOf(ptr);
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.areaLocked(alloc, img, .{});
    }

    fn areaFilteredFn(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision.RgbaImage, filter: ocr_mod.AreaFilter) ocr_mod.OcrError![][]const u8 {
        const self = selfOf(ptr);
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.areaLocked(alloc, img, filter);
    }

    fn areaLinesFn(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision.RgbaImage, filter: ocr_mod.AreaFilter) ocr_mod.OcrError![]ocr_mod.TextLine {
        const self = selfOf(ptr);
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.areaLinesLocked(alloc, img, filter);
    }

    fn boxToClampedRect(b: Box, full_rect: vision.Rect) vision.Rect {
        var minx: f64 = b.pts[0].x;
        var maxx: f64 = b.pts[0].x;
        var miny: f64 = b.pts[0].y;
        var maxy: f64 = b.pts[0].y;
        for (b.pts[1..]) |p| {
            minx = @min(minx, p.x);
            maxx = @max(maxx, p.x);
            miny = @min(miny, p.y);
            maxy = @max(maxy, p.y);
        }
        const x0 = std.math.clamp(@as(i32, @intFromFloat(@floor(minx))), full_rect.x, full_rect.x + full_rect.w);
        const y0 = std.math.clamp(@as(i32, @intFromFloat(@floor(miny))), full_rect.y, full_rect.y + full_rect.h);
        const x1 = std.math.clamp(@as(i32, @intFromFloat(@ceil(maxx))), x0, full_rect.x + full_rect.w);
        const y1 = std.math.clamp(@as(i32, @intFromFloat(@ceil(maxy))), y0, full_rect.y + full_rect.h);
        return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
    }

    fn areaLocked(self: *OrtOcr, alloc: std.mem.Allocator, img: *const vision.RgbaImage, filter: ocr_mod.AreaFilter) ocr_mod.OcrError![][]const u8 {
        const lines = try self.areaLinesLocked(alloc, img, filter);
        const texts = alloc.alloc([]const u8, lines.len) catch {
            ocr_mod.freeLines(alloc, lines);
            return error.OutOfMemory;
        };
        for (lines, 0..) |ln, i| texts[i] = ln.text;
        alloc.free(lines);
        return texts;
    }

    fn areaLinesLocked(self: *OrtOcr, alloc: std.mem.Allocator, img: *const vision.RgbaImage, filter: ocr_mod.AreaFilter) ocr_mod.OcrError![]ocr_mod.TextLine {
        const dbg = self.box_debug;
        const t0: i64 = if (dbg) @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .awake).toNanoseconds(), 1_000_000)) else 0;
        self.ensureDetLocked();
        const det = self.det orelse return error.OcrUnavailable;
        const rec = self.rec orelse return error.OcrUnavailable;
        if (img.width == 0 or img.height == 0) return error.OcrUnavailable;
        const full_rect = vision.Rect{ .x = 0, .y = 0, .w = @intCast(img.width), .h = @intCast(img.height) };
        // area() 结束后立即归还 det 输入与后处理临时缓冲（~7-15MB）。
        defer {
            self.freeDetPostScratch();
            if (self.det_buf.len > 0) {
                self.allocator.free(self.det_buf);
                self.det_buf = &.{};
            }
        }

        // det 推理 -> boxes（先算缩放后尺寸再分配 det_buf，防止 det_max_side > 960 越界写）。
        const det_limit_eff: f64 = if (filter.det_max_side > 0) @floatFromInt(filter.det_max_side) else det_limit;
        const dd = computeDetDims(img.width, img.height, det_limit_eff);
        try self.ensureDetBuf(3 * dd.nw * dd.nh);
        preprocessDet(img, self.det_buf, dd);
        const det_data = self.det_buf[0 .. 3 * dd.nw * dd.nh];
        const det_shape = [_]i64{ 1, 3, @intCast(dd.nh), @intCast(dd.nw) };
        const det_out = try self.runBatch(det, det_data, &det_shape);
        var boxes: std.ArrayList(Box) = .empty;
        defer boxes.deinit(alloc);
        {
            defer self.api.ReleaseValue.?(det_out);
            var dims: [4]i64 = .{ 0, 0, 0, 0 };
            const td = try self.tensorData(det_out, &dims);
            if (td.ndims != 4 or dims[0] != 1 or dims[1] != 1 or
                dims[2] != @as(i64, @intCast(dd.nh)) or dims[3] != @as(i64, @intCast(dd.nw)) or
                td.data.len < dd.nh * dd.nw) return error.OrtFailed;
            boxesFromProb(self, alloc, td.data, dd.nh, dd.nw, dd.sx, dd.sy, &boxes) catch return error.OutOfMemory;
        }
        if (boxes.items.len == 0) {
            return alloc.alloc(ocr_mod.TextLine, 0) catch return error.OutOfMemory;
        }

        sortReadingOrder(boxes.items);

        if (filter.skip_wide_short) {
            var kept: usize = 0;
            for (boxes.items) |b| {
                const br = boxToClampedRect(b, full_rect);
                const bw: f64 = @floatFromInt(br.w);
                const bh: f64 = @floatFromInt(@max(1, br.h));
                // 详情面板只需要标题/标签/数值行：左侧小字（充能时间等）与右侧正文描述
                // （小字号 h<=21 且中等宽度）跳过 rec，标题行字号更大（h>=22）保留。
                // 宽高比决定 rec 输入宽度 W=48*w/h：长正文行 W 常达 950~1100，
                // 跳过 W>=900 的昂贵行；标题/标签行宽度通常 W<=820，全部保留。
                // 左侧小框全部保留（避免漏掉「技能N」标签等短行）。
                if (br.x >= 150 and bw * 48 >= 900 * bh) continue;
                boxes.items[kept] = b;
                kept += 1;
            }
            boxes.shrinkRetainingCapacity(kept);
        }
        const t_det_done: i64 = if (dbg) @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .awake).toNanoseconds(), 1_000_000)) else 0;

        const n = boxes.items.len;
        var widths_stack: [128]usize = undefined;
        var done_stack: [128]bool = undefined;
        const use_stack = n <= widths_stack.len;
        const widths = if (use_stack) widths_stack[0..n] else (alloc.alloc(usize, n) catch return error.OutOfMemory);
        defer if (!use_stack) alloc.free(widths);
        for (boxes.items, 0..) |b, i| widths[i] = cropWidth(b.pts);

        const results = alloc.alloc(ocr_mod.TextLine, n) catch return error.OutOfMemory;
        const done = if (use_stack) done_stack[0..n] else (alloc.alloc(bool, n) catch {
            alloc.free(results);
            return error.OutOfMemory;
        });
        defer if (!use_stack) alloc.free(done);
        @memset(done, false);
        errdefer {
            for (results, 0..) |ln, i| {
                if (done[i] and ln.text.len > 0) alloc.free(ln.text);
            }
            alloc.free(results);
        }

        // 按宽分组批量 rec（ingot Pipeline 策略：batch<=8、宽比<=1.25）
        var order: [1024]usize = undefined;
        const nn = @min(n, order.len);
        for (0..nn) |i| order[i] = i;
        insertionSortByWidth(order[0..nn], widths);

        var lo: usize = 0;
        while (lo < nn) {
            const w0 = @as(f64, @floatFromInt(widths[order[lo]]));
            var hi = lo + 1;
            while (hi < nn and hi - lo < 8 and @as(f64, @floatFromInt(widths[order[hi]])) <= w0 * 1.25) hi += 1;
            const batch_n = hi - lo;
            const wmax = widths[order[hi - 1]];
            const plane = rec_height * wmax;
            const tensor_len = batch_n * 3 * plane;
            try self.ensureRecBatchBuf(tensor_len);
            const tensor = self.rec_batch_buf[0..tensor_len];
            for (order[lo..hi], 0..) |bi, k| {
                const w_bi = widths[bi];
                const base_off = k * 3 * plane;
                fillQuad(img, boxes.items[bi].pts, full_rect, tensor, base_off, w_bi, wmax);
                // 仅清零右侧补零尾列 [w_bi..wmax]，替代整批清零 4-4.8MB。
                if (w_bi < wmax) {
                    const tail = wmax - w_bi;
                    for (0..3) |ch| {
                        const ch_off = base_off + ch * plane;
                        for (0..rec_height) |oy| {
                            const row_start = ch_off + oy * wmax + w_bi;
                            @memset(tensor[row_start .. row_start + tail], 0);
                        }
                    }
                }
            }
            const shape = [_]i64{ @intCast(batch_n), 3, rec_height, @intCast(wmax) };
            const out_val = try self.runBatch(rec, tensor, &shape);
            defer self.api.ReleaseValue.?(out_val);
            var dims: [4]i64 = .{ 0, 0, 0, 0 };
            const td = try self.tensorData(out_val, &dims);
            if (td.ndims != 3 or dims[0] != @as(i64, @intCast(batch_n))) return error.OrtFailed;
            const T: usize = @intCast(dims[1]);
            const C: usize = @intCast(dims[2]);
            if (C == 0 or td.data.len < batch_n * T * C) return error.OrtFailed;
            for (order[lo..hi], 0..) |bi, k| {
                const dec = try self.decodeCtcOwned(alloc, td.data[k * T * C .. (k + 1) * T * C], T, C);
                results[bi] = .{
                    .text = dec.text,
                    .confidence = dec.conf,
                    .rect = boxToClampedRect(boxes.items[bi], full_rect),
                };
                done[bi] = true;
            }
            lo = hi;
        }
        // 超过 order 容量的 boxes（n>1024）以空串占位并保留 bbox（实际界面不会超）
        if (n > nn) {
            for (nn..n) |i| {
                results[i] = .{
                    .text = "",
                    .confidence = 0,
                    .rect = boxToClampedRect(boxes.items[i], full_rect),
                };
                done[i] = true;
            }
        }
        if (dbg) {
            const t1: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .awake).toNanoseconds(), 1_000_000));
            std.debug.print("[ocrtime] total={d}ms det={d}ms rec={d}ms boxes={d}\n", .{ t1 - t0, t_det_done - t0, t1 - t_det_done, n });
        }
        if (dbg) {
            for (results, 0..) |ln, i| {
                std.debug.print("[ocrbox] #{d} x={d} y={d} w={d} h={d} W={d} conf={d:.2} text={s}\n", .{
                    i, ln.rect.x, ln.rect.y, ln.rect.w, ln.rect.h, widths[i], ln.confidence, ln.text,
                });
            }
        }
        return results;
    }
};

// ---- dll 加载 ----

fn tryLoad(allocator: std.mem.Allocator, path: []const u8) ?HANDLE {
    const path16 = std.unicode.utf8ToUtf16LeAllocZ(allocator, path) catch return null;
    defer allocator.free(path16);
    return LoadLibraryExW(path16.ptr, null, LOAD_WITH_ALTERED_SEARCH_PATH);
}

fn loadDll(allocator: std.mem.Allocator, ocr_dir: []const u8) InitError!HANDLE {
    if (env.getAlloc(allocator, "AUTOMATION_ORT_DLL")) |s| {
        defer allocator.free(s);
        if (tryLoad(allocator, s)) |h| return h;
        std.debug.print("[warn] ocr: AUTOMATION_ORT_DLL 加载失败: {s}\n", .{s});
    }
    if (tryLoad(allocator, "onnxruntime.dll")) |h| return h;
    const joined = std.fs.path.join(allocator, &.{ ocr_dir, "onnxruntime.dll" }) catch return error.OutOfMemory;
    defer allocator.free(joined);
    if (tryLoad(allocator, joined)) |h| return h;
    return error.OrtUnavailable;
}

fn fileExists(io: std.Io, path: []const u8) bool {
    std.Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

fn parseDict(allocator: std.mem.Allocator, buf: []const u8) ![][]const u8 {
    var lines: std.ArrayList([]const u8) = .empty;
    errdefer lines.deinit(allocator);
    var it = std.mem.splitScalar(u8, buf, '\n');
    while (it.next()) |line| {
        const t = std.mem.trimEnd(u8, line, "\r");
        if (t.len > 0) try lines.append(allocator, t);
    }
    return lines.toOwnedSlice(allocator);
}

// ---- 纯逻辑（预处理/解码，与 ORT 无关，可单测） ----

pub const PtF = struct { x: f64, y: f64 };

fn dist(a: PtF, b: PtF) f64 {
    const dx = a.x - b.x;
    const dy = a.y - b.y;
    return @sqrt(dx * dx + dy * dy);
}

fn clampRect(img: *const vision.RgbaImage, r: vision.Rect) ?vision.Rect {
    const iw: i32 = @intCast(img.width);
    const ih: i32 = @intCast(img.height);
    const x0 = std.math.clamp(r.x, 0, iw);
    const y0 = std.math.clamp(r.y, 0, ih);
    const x1 = std.math.clamp(r.x + r.w, x0, iw);
    const y1 = std.math.clamp(r.y + r.h, y0, ih);
    if (x1 <= x0 or y1 <= y0) return null;
    return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
}

fn rectPts(r: vision.Rect) [4]PtF {
    const x0: f64 = @floatFromInt(r.x);
    const y0: f64 = @floatFromInt(r.y);
    const x1: f64 = @floatFromInt(r.x + r.w);
    const y1: f64 = @floatFromInt(r.y + r.h);
    return .{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 } };
}

/// 模型输入宽（ingot cropWidth：高 48、宽按长宽比 round、至少 4）。
fn cropWidth(pts: [4]PtF) usize {
    const cw = @max(dist(pts[0], pts[1]), dist(pts[3], pts[2]));
    const ch = @max(dist(pts[0], pts[3]), dist(pts[1], pts[2]));
    const wf = @floor(48.0 * cw / @max(ch, 1) + 0.5);
    return @intFromFloat(@max(@as(f64, 4), wf));
}

fn samplePx(img: *const vision.RgbaImage, clamp_r: vision.Rect, gx: f64, gy: f64) [3]f64 {
    return sampleAt(img, clamp_r, gx, gy);
}

fn sampleAt(img: *const vision.RgbaImage, clamp_r: vision.Rect, gx: f64, gy: f64) [3]f64 {
    const fw: i32 = @intCast(img.width);
    const fh: i32 = @intCast(img.height);
    _ = fw;
    _ = fh;
    const xi = std.math.clamp(@as(i32, @intFromFloat(@floor(gx))), clamp_r.x, clamp_r.x + clamp_r.w - 1);
    const yi = std.math.clamp(@as(i32, @intFromFloat(@floor(gy))), clamp_r.y, clamp_r.y + clamp_r.h - 1);
    const o = (@as(usize, @intCast(yi)) * img.width + @as(usize, @intCast(xi))) * 4;
    return .{ @floatFromInt(img.pix[o]), @floatFromInt(img.pix[o + 1]), @floatFromInt(img.pix[o + 2]) };
}

/// 把四边形 pts 裁剪采样进 rec 张量（ingot cropInto 语义，归一化 v/255*2-1）。
/// dst 为批量张量 [N,3,48,Wstride]，offset 为本行在张量中的元素偏移。
fn fillQuad(img: *const vision.RgbaImage, pts: [4]PtF, clamp_r: vision.Rect, dst: []f32, offset: usize, W: usize, Wstride: usize) void {
    const src_h = @max(dist(pts[0], pts[3]), dist(pts[1], pts[2]));
    const nearest = !(@as(f64, 48) <= 1.5 * @max(src_h, 1));
    const plane = rec_height * Wstride;
    const inv_W = 1.0 / @as(f64, @floatFromInt(W));
    const axis_aligned = (pts[0].y == pts[1].y and pts[2].y == pts[3].y and pts[0].x == pts[3].x and pts[1].x == pts[2].x);
    if (axis_aligned) {
        const x0 = pts[0].x;
        const dx = pts[1].x - x0;
        const y0 = pts[0].y;
        const dy = pts[3].y - y0;
        const inv_255_2: f64 = 2.0 / 255.0;
        for (0..rec_height) |oy| {
            const v = (@as(f64, @floatFromInt(oy)) + 0.5) / 48.0;
            const sy = y0 + dy * v;
            const row_off = offset + oy * Wstride;
            if (nearest) {
                const yi_f = @floor(sy + 0.5);
                for (0..W) |ox| {
                    const u = (@as(f64, @floatFromInt(ox)) + 0.5) * inv_W;
                    const sx = x0 + dx * u;
                    const rgb = sampleAtNearest(img, clamp_r, @floor(sx + 0.5), yi_f);
                    const o = row_off + ox;
                    dst[o] = @floatCast(rgb[0] * inv_255_2 - 1.0);
                    dst[plane + o] = @floatCast(rgb[1] * inv_255_2 - 1.0);
                    dst[2 * plane + o] = @floatCast(rgb[2] * inv_255_2 - 1.0);
                }
            } else {
                const y0f = @floor(sy);
                const fy = sy - y0f;
                const inv_fy = 1.0 - fy;
                for (0..W) |ox| {
                    const u = (@as(f64, @floatFromInt(ox)) + 0.5) * inv_W;
                    const sx = x0 + dx * u;
                    const x0f = @floor(sx);
                    const fx = sx - x0f;
                    const inv_fx = 1.0 - fx;
                    const c00 = sampleAt(img, clamp_r, x0f, y0f);
                    const c10 = sampleAt(img, clamp_r, x0f + 1, y0f);
                    const c01 = sampleAt(img, clamp_r, x0f, y0f + 1);
                    const c11 = sampleAt(img, clamp_r, x0f + 1, y0f + 1);
                    const w00 = inv_fx * inv_fy;
                    const w10 = fx * inv_fy;
                    const w01 = inv_fx * fy;
                    const w11 = fx * fy;
                    const o = row_off + ox;
                    dst[o] = @floatCast((c00[0] * w00 + c10[0] * w10 + c01[0] * w01 + c11[0] * w11) * inv_255_2 - 1.0);
                    dst[plane + o] = @floatCast((c00[1] * w00 + c10[1] * w10 + c01[1] * w01 + c11[1] * w11) * inv_255_2 - 1.0);
                    dst[2 * plane + o] = @floatCast((c00[2] * w00 + c10[2] * w10 + c01[2] * w01 + c11[2] * w11) * inv_255_2 - 1.0);
                }
            }
        }
        return;
    }
    for (0..rec_height) |oy| {
        const v = (@as(f64, @floatFromInt(oy)) + 0.5) / 48.0;
        var ox: usize = 0;
        while (ox < W) : (ox += 1) {
            const u = (@as(f64, @floatFromInt(ox)) + 0.5) * inv_W;
            const topx = pts[0].x * (1 - u) + pts[1].x * u;
            const topy = pts[0].y * (1 - u) + pts[1].y * u;
            const botx = pts[3].x * (1 - u) + pts[2].x * u;
            const boty = pts[3].y * (1 - u) + pts[2].y * u;
            const sx = topx * (1 - v) + botx * v;
            const sy = topy * (1 - v) + boty * v;
            var rgb: [3]f64 = undefined;
            if (nearest) {
                const xi_f = @floor(sx + 0.5);
                const yi_f = @floor(sy + 0.5);
                rgb = sampleAtNearest(img, clamp_r, xi_f, yi_f);
            } else {
                const x0f = @floor(sx);
                const y0f = @floor(sy);
                const fx = sx - x0f;
                const fy = sy - y0f;
                const c00 = sampleAt(img, clamp_r, x0f, y0f);
                const c10 = sampleAt(img, clamp_r, x0f + 1, y0f);
                const c01 = sampleAt(img, clamp_r, x0f, y0f + 1);
                const c11 = sampleAt(img, clamp_r, x0f + 1, y0f + 1);
                const w00 = (1 - fx) * (1 - fy);
                const w10 = fx * (1 - fy);
                const w01 = (1 - fx) * fy;
                const w11 = fx * fy;
                for (0..3) |k| rgb[k] = c00[k] * w00 + c10[k] * w10 + c01[k] * w01 + c11[k] * w11;
            }
            const o = offset + oy * Wstride + ox;
            dst[o] = @floatCast(rgb[0] / 255.0 * 2.0 - 1.0);
            dst[plane + o] = @floatCast(rgb[1] / 255.0 * 2.0 - 1.0);
            dst[2 * plane + o] = @floatCast(rgb[2] / 255.0 * 2.0 - 1.0);
        }
    }
}

fn sampleAtNearest(img: *const vision.RgbaImage, clamp_r: vision.Rect, gx: f64, gy: f64) [3]f64 {
    const xi = std.math.clamp(@as(i32, @intFromFloat(gx)), clamp_r.x, clamp_r.x + clamp_r.w - 1);
    const yi = std.math.clamp(@as(i32, @intFromFloat(gy)), clamp_r.y, clamp_r.y + clamp_r.h - 1);
    const o = (@as(usize, @intCast(yi)) * img.width + @as(usize, @intCast(xi))) * 4;
    return .{ @floatFromInt(img.pix[o]), @floatFromInt(img.pix[o + 1]), @floatFromInt(img.pix[o + 2]) };
}

/// CTC 贪心解码：class 0 是 blank，class i>=1 查 dict[i-1]，末尾类为人工空格。
fn ctcGreedy(data: []const f32, T: usize, C: usize, dict: []const []const u8, w: *std.Io.Writer) ocr_mod.OcrError!f64 {
    if (C == 0 or data.len < T * C) return error.OrtFailed;
    var prev: i32 = -1;
    var conf_sum: f64 = 0;
    var conf_n: usize = 0;
    for (0..T) |t| {
        const row = data[t * C .. (t + 1) * C];
        var best: usize = 0;
        var best_p: f32 = row[0];
        for (row[1..], 1..) |p, idx| {
            if (p > best_p) {
                best_p = p;
                best = idx;
            }
        }
        const bi: i32 = @intCast(best);
        if (bi != 0 and bi != prev) {
            if (best - 1 < dict.len) {
                w.writeAll(dict[best - 1]) catch return error.OutOfMemory;
            } else {
                w.writeByte(' ') catch return error.OutOfMemory;
            }
            conf_sum += best_p;
            conf_n += 1;
        }
        prev = bi;
    }
    if (conf_n == 0) return 0;
    return conf_sum / @as(f64, @floatFromInt(conf_n));
}

/// 从文本中提取数字（溢出饱和，空结果为 0）。
fn parseDigits(text: []const u8) i64 {
    var v: i64 = 0;
    var any = false;
    for (text) |ch| {
        if (ch >= '0' and ch <= '9') {
            any = true;
            const d: i64 = ch - '0';
            if (v > @divTrunc(std.math.maxInt(i64) - d, 10)) {
                v = std.math.maxInt(i64);
            } else {
                v = v * 10 + d;
            }
        }
    }
    if (!any) return 0;
    return v;
}

// ---- det 预处理 ----

pub const DetDims = struct { nw: usize, nh: usize, sx: f64, sy: f64 };

pub fn computeDetDims(fw: u32, fh: u32, limit: f64) DetDims {
    const scale = @min(limit / @max(@as(f64, @floatFromInt(fw)), @as(f64, @floatFromInt(fh))), 1.0);
    const nw_f = @floor(@as(f64, @floatFromInt(fw)) * scale / 32.0 + 0.5) * 32.0;
    const nh_f = @floor(@as(f64, @floatFromInt(fh)) * scale / 32.0 + 0.5) * 32.0;
    const nw: usize = @intFromFloat(@max(@as(f64, 32), nw_f));
    const nh: usize = @intFromFloat(@max(@as(f64, 32), nh_f));
    return .{
        .nw = nw,
        .nh = nh,
        .sx = @as(f64, @floatFromInt(nw)) / @as(f64, @floatFromInt(fw)),
        .sy = @as(f64, @floatFromInt(nh)) / @as(f64, @floatFromInt(fh)),
    };
}

fn preprocessDet(img: *const vision.RgbaImage, out: []f32, dd: DetDims) void {
    const fw = img.width;
    const fh = img.height;
    const nw = dd.nw;
    const nh = dd.nh;
    if (fw == 0 or fh == 0 or nw == 0 or nh == 0) return;
    const sample_sx = @as(f64, @floatFromInt(fw)) / @as(f64, @floatFromInt(nw));
    const sample_sy = @as(f64, @floatFromInt(fh)) / @as(f64, @floatFromInt(nh));
    const inv_sd = [_]f32{ 1.0 / (0.229 * 255.0), 1.0 / (0.224 * 255.0), 1.0 / (0.225 * 255.0) };
    const bias = [_]f32{
        -(0.485 * 255.0) / (0.229 * 255.0),
        -(0.456 * 255.0) / (0.224 * 255.0),
        -(0.406 * 255.0) / (0.225 * 255.0),
    };
    const max_x: i32 = @as(i32, @intCast(fw)) - 1;
    const max_y: i32 = @as(i32, @intCast(fh)) - 1;
    const row_bytes: usize = @as(usize, fw) * 4;
    const plane = nw * nh;
    // 分块预计算 X 采样偏移与权重（仅 ~5 KB 栈），消除内层 4× sampleAt / @floor / clamp。
    const block_w: usize = 256;
    var x0_off: [block_w]usize = undefined;
    var x1_off: [block_w]usize = undefined;
    var x_wx: [block_w]f32 = undefined;

    var bx: usize = 0;
    while (bx < nw) : (bx += block_w) {
        const blen = @min(block_w, nw - bx);
        for (0..blen) |i| {
            const ox = bx + i;
            const gx = (@as(f64, @floatFromInt(ox)) + 0.5) * sample_sx - 0.5;
            const x0f = @floor(gx);
            const x0i: i32 = @intFromFloat(x0f);
            const c0: usize = @intCast(std.math.clamp(x0i, 0, max_x));
            const c1: usize = @intCast(std.math.clamp(x0i + 1, 0, max_x));
            x0_off[i] = c0 * 4;
            x1_off[i] = c1 * 4;
            x_wx[i] = @floatCast(gx - x0f);
        }
        for (0..nh) |oy| {
            const gy = (@as(f64, @floatFromInt(oy)) + 0.5) * sample_sy - 0.5;
            const y0f = @floor(gy);
            const y0i: i32 = @intFromFloat(y0f);
            const ry0: usize = @intCast(std.math.clamp(y0i, 0, max_y));
            const ry1: usize = @intCast(std.math.clamp(y0i + 1, 0, max_y));
            const wy: f32 = @floatCast(gy - y0f);
            const inv_wy: f32 = 1.0 - wy;
            const row0 = img.pix[ry0 * row_bytes ..];
            const row1 = img.pix[ry1 * row_bytes ..];
            const row_out = oy * nw + bx;
            for (0..blen) |i| {
                const o0 = x0_off[i];
                const o1 = x1_off[i];
                const wx = x_wx[i];
                const inv_wx: f32 = 1.0 - wx;
                const o = row_out + i;
                inline for (0..3) |k| {
                    const c00: f32 = @floatFromInt(row0[o0 + k]);
                    const c10: f32 = @floatFromInt(row0[o1 + k]);
                    const c01: f32 = @floatFromInt(row1[o0 + k]);
                    const c11: f32 = @floatFromInt(row1[o1 + k]);
                    const top = c00 * inv_wx + c10 * wx;
                    const bot = c01 * inv_wx + c11 * wx;
                    const vv = top * inv_wy + bot * wy;
                    out[k * plane + o] = vv * inv_sd[k] + bias[k];
                }
            }
        }
    }
}

// ---- DB 后处理（移植 ingot DB 后处理，阈值见文件头） ----

pub const Box = struct { pts: [4]PtF, score: f64 };

const RectD = struct {
    cx: f64,
    cy: f64,
    w: f64,
    h: f64,
    angle: f64,

    fn corners(r: RectD) [4]PtF {
        const cs = @cos(r.angle);
        const sn = @sin(r.angle);
        const hw = r.w / 2;
        const hh = r.h / 2;
        const local = [_][2]f64{ .{ -hw, -hh }, .{ hw, -hh }, .{ hw, hh }, .{ -hw, hh } };
        var out: [4]PtF = undefined;
        for (local, 0..) |l, i| out[i] = .{ .x = r.cx + l[0] * cs - l[1] * sn, .y = r.cy + l[0] * sn + l[1] * cs };
        return out;
    }

    fn unclip(r: *RectD, ratio: f64) void {
        const area = r.w * r.h;
        const peri = 2 * (r.w + r.h);
        if (peri == 0) return;
        const d = area * ratio / peri;
        r.w += 2 * d;
        r.h += 2 * d;
    }
};

fn crossPt(o: PtF, a: PtF, b: PtF) f64 {
    return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
}

fn ptLess(_: void, a: PtF, b: PtF) bool {
    if (a.x != b.x) return a.x < b.x;
    return a.y < b.y;
}

fn convexHull(pts: []PtF, hull: []PtF) usize {
    std.sort.block(PtF, pts, {}, ptLess);
    const n = pts.len;
    if (n < 3) {
        @memcpy(hull[0..n], pts);
        return n;
    }
    var k: usize = 0;
    for (pts) |p| {
        while (k >= 2 and crossPt(hull[k - 2], hull[k - 1], p) <= 0) k -= 1;
        hull[k] = p;
        k += 1;
    }
    const t = k + 1;
    var i = n - 1;
    while (true) {
        const p = pts[i];
        while (k >= t and crossPt(hull[k - 2], hull[k - 1], p) <= 0) k -= 1;
        hull[k] = p;
        k += 1;
        if (i == 0) break;
        i -= 1;
    }
    return k - 1;
}

fn minAreaRect(pts: []PtF, hull_buf: []PtF) RectD {
    const hn = convexHull(pts, hull_buf);
    const hull = hull_buf[0..hn];
    if (hn < 3) {
        var minx: f64 = std.math.inf(f64);
        var maxx: f64 = -std.math.inf(f64);
        var miny: f64 = std.math.inf(f64);
        var maxy: f64 = -std.math.inf(f64);
        for (pts) |p| {
            minx = @min(minx, p.x);
            maxx = @max(maxx, p.x);
            miny = @min(miny, p.y);
            maxy = @max(maxy, p.y);
        }
        return .{ .cx = (minx + maxx) / 2, .cy = (miny + maxy) / 2, .w = maxx - minx, .h = maxy - miny, .angle = 0 };
    }
    var best: f64 = std.math.inf(f64);
    var br: RectD = undefined;
    for (0..hn) |i| {
        const a = hull[i];
        const b = hull[(i + 1) % hn];
        const ex = b.x - a.x;
        const ey = b.y - a.y;
        const l = @sqrt(ex * ex + ey * ey);
        if (l < 1e-9) continue;
        const ux = ex / l;
        const uy = ey / l;
        const vx = -uy;
        const vy = ux;
        var min_u: f64 = std.math.inf(f64);
        var max_u: f64 = -std.math.inf(f64);
        var min_v: f64 = std.math.inf(f64);
        var max_v: f64 = -std.math.inf(f64);
        for (hull) |p| {
            const du = (p.x - a.x) * ux + (p.y - a.y) * uy;
            const dv = (p.x - a.x) * vx + (p.y - a.y) * vy;
            min_u = @min(min_u, du);
            max_u = @max(max_u, du);
            min_v = @min(min_v, dv);
            max_v = @max(max_v, dv);
        }
        const w = max_u - min_u;
        const h = max_v - min_v;
        if (w * h < best) {
            best = w * h;
            const cu = (min_u + max_u) / 2;
            const cv = (min_v + max_v) / 2;
            br = .{ .cx = a.x + cu * ux + cv * vx, .cy = a.y + cu * uy + cv * vy, .w = w, .h = h, .angle = std.math.atan2(uy, ux) };
        }
    }
    return br;
}

fn orderCorners(c_in: [4]PtF) [4]PtF {
    var pts = c_in;
    std.sort.block(PtF, &pts, {}, ptLess);
    var left = [2]PtF{ pts[0], pts[1] };
    var right = [2]PtF{ pts[2], pts[3] };
    if (left[0].y > left[1].y) std.mem.swap(PtF, &left[0], &left[1]);
    if (right[0].y > right[1].y) std.mem.swap(PtF, &right[0], &right[1]);
    return [4]PtF{ left[0], right[0], right[1], left[1] };
}

inline fn bitGet(bits: []const u8, idx: usize) bool {
    return (bits[idx >> 3] & (@as(u8, 1) << @intCast(idx & 7))) != 0;
}

inline fn bitSet(bits: []u8, idx: usize) void {
    bits[idx >> 3] |= @as(u8, 1) << @intCast(idx & 7);
}

fn boxesFromProb(
    self: *OrtOcr,
    alloc: std.mem.Allocator,
    prob: []const f32,
    H: usize,
    W: usize,
    sx: f64,
    sy: f64,
    out: *std.ArrayList(Box),
) !void {
    const cell_n = H * W;
    try self.ensureDetPostGrid(cell_n);
    const bit_bytes = (cell_n + 7) / 8;
    const bin = self.det_bin[0..bit_bytes];
    @memset(bin, 0);
    for (prob[0..cell_n], 0..) |p, i| {
        if (p > 0.3) bitSet(bin, i);
    }
    const seen = self.det_seen[0..bit_bytes];
    @memset(seen, 0);

    const total: i32 = @intCast(cell_n);
    const Wi: i32 = @intCast(W);
    const Hi: i32 = @intCast(H);
    var start: i32 = 0;
    while (start < total) : (start += 1) {
        const su: usize = @intCast(start);
        if (!bitGet(bin, su) or bitGet(seen, su)) continue;
        var sp: usize = 0;
        var cn: usize = 0;
        var score_sum: f64 = 0;
        if (sp >= self.det_stack.len) try OrtOcr.ensureSliceCap(i32, self.allocator, &self.det_stack, @min(cell_n, sp + 1), true);
        self.det_stack[sp] = start;
        sp += 1;
        bitSet(seen, su);
        while (sp > 0) {
            sp -= 1;
            const p = self.det_stack[sp];
            const pu: usize = @intCast(p);
            if (cn >= self.det_comp.len) try OrtOcr.ensureSliceCap(i32, self.allocator, &self.det_comp, @min(cell_n, cn + 1), true);
            self.det_comp[cn] = p;
            cn += 1;
            score_sum += prob[pu];
            const y = @divTrunc(p, Wi);
            const x = p - y * Wi;
            const neighbors = [_]i32{
                if (x > 0) p - 1 else -1,
                if (x < Wi - 1) p + 1 else -1,
                if (y > 0) p - Wi else -1,
                if (y < Hi - 1) p + Wi else -1,
            };
            for (neighbors) |nb| {
                if (nb < 0) continue;
                const u: usize = @intCast(nb);
                if (bitGet(bin, u) and !bitGet(seen, u)) {
                    bitSet(seen, u);
                    if (sp >= self.det_stack.len) try OrtOcr.ensureSliceCap(i32, self.allocator, &self.det_stack, @min(cell_n, sp + 1), true);
                    self.det_stack[sp] = nb;
                    sp += 1;
                }
            }
        }
        if (cn < 4) continue;
        // 先按均值分过滤低分连通域，避免白跑 sort/convexHull/minAreaRect。
        const score = score_sum / @as(f64, @floatFromInt(cn));
        if (score < 0.6) continue;
        try OrtOcr.ensureSliceCap(PtF, self.allocator, &self.det_pts, cn, false);
        try OrtOcr.ensureSliceCap(PtF, self.allocator, &self.det_hull, cn + 1, false);
        const comp_s = self.det_comp[0..cn];
        const pts = self.det_pts[0..cn];
        for (comp_s, 0..) |idx, i| {
            pts[i] = .{ .x = @floatFromInt(@mod(idx, Wi)), .y = @floatFromInt(@divTrunc(idx, Wi)) };
        }
        var rect = minAreaRect(pts, self.det_hull);
        if (@min(rect.w, rect.h) < 3) continue;
        rect.unclip(1.5);
        const corners = orderCorners(rect.corners());
        if (@min(rect.w / sx, rect.h / sy) < 3) continue;
        var b: Box = .{ .pts = undefined, .score = score };
        for (corners, 0..) |cp, i| b.pts[i] = .{ .x = cp.x / sx, .y = cp.y / sy };
        try out.append(alloc, b);
    }
}

/// 阅读顺序：y 中心差 >10px 按 y，否则按左 x（ingot Pipeline.Run 语义）。
fn sortReadingOrder(boxes: []Box) void {
    var i: usize = 1;
    while (i < boxes.len) : (i += 1) {
        var j = i;
        while (j > 0 and boxBefore(boxes[j], boxes[j - 1])) : (j -= 1) {
            std.mem.swap(Box, &boxes[j], &boxes[j - 1]);
        }
    }
}

fn boxBefore(a: Box, b: Box) bool {
    const ya = (a.pts[0].y + a.pts[1].y) / 2;
    const yb = (b.pts[0].y + b.pts[1].y) / 2;
    if (ya - yb > 10 or yb - ya > 10) return ya < yb;
    return a.pts[0].x < b.pts[0].x;
}

fn insertionSortByWidth(order: []usize, widths: []const usize) void {
    var i: usize = 1;
    while (i < order.len) : (i += 1) {
        var j = i;
        while (j > 0 and widths[order[j]] < widths[order[j - 1]]) : (j -= 1) {
            std.mem.swap(usize, &order[j], &order[j - 1]);
        }
    }
}

// ---- 测试 ----

test "ctc 贪心解码折叠与置信度" {
    const testing = std.testing;
    // classes: 0=blank 1='a' 2='b'；序列 a a blank b -> "ab"
    const probs = [_]f32{
        0.1, 0.8,  0.1,
        0.2, 0.7,  0.1,
        0.9, 0.05, 0.05,
        0.1, 0.1,  0.8,
    };
    const dict = [_][]const u8{ "a", "b" };
    var aw = std.Io.Writer.Allocating.init(testing.allocator);
    defer aw.deinit();
    const conf = try ctcGreedy(&probs, 4, 3, &dict, &aw.writer);
    const s = try aw.toOwnedSlice();
    defer testing.allocator.free(s);
    try testing.expectEqualStrings("ab", s);
    // 置信度只统计发出字符的 max prob：(0.8 + 0.8) / 2
    try testing.expectApproxEqAbs(@as(f64, 0.8), conf, 1e-6);
}

test "数字提取" {
    const testing = std.testing;
    try testing.expectEqual(@as(i64, 123), parseDigits("a12b3"));
    try testing.expectEqual(@as(i64, 0), parseDigits(""));
    try testing.expectEqual(@as(i64, 0), parseDigits("abc"));
    try testing.expectEqual(@as(i64, std.math.maxInt(i64)), parseDigits("99999999999999999999999"));
}

test "裁剪宽计算" {
    const testing = std.testing;
    const pts = rectPts(.{ .x = 0, .y = 0, .w = 90, .h = 25 });
    try testing.expectEqual(@as(usize, 173), cropWidth(pts));
    const wide = rectPts(.{ .x = 0, .y = 0, .w = 600, .h = 40 });
    try testing.expectEqual(@as(usize, 720), cropWidth(wide));
}

test "computeDetDims 与 preprocessDet 在 det_max_side > 960 时按实际尺寸分配不越界" {
    const testing = std.testing;
    const d960 = computeDetDims(1280, 720, 960);
    try testing.expectEqual(@as(usize, 960), d960.nw);
    try testing.expectEqual(@as(usize, 544), d960.nh);
    try testing.expectApproxEqAbs(@as(f64, 960.0 / 1280.0), d960.sx, 1e-12);
    try testing.expectApproxEqAbs(@as(f64, 544.0 / 720.0), d960.sy, 1e-12);

    const d1280 = computeDetDims(1280, 720, 1280);
    try testing.expectEqual(@as(usize, 1280), d1280.nw);
    try testing.expectEqual(@as(usize, 736), d1280.nh);
    try testing.expect(3 * d1280.nw * d1280.nh > 3 * 960 * 960);

    // 精确按 3 * nw * nh 分配缓冲，验证 preprocessDet 不越界写且与参考双线性一致。
    const pix = try testing.allocator.alloc(u8, 1280 * 720 * 4);
    defer testing.allocator.free(pix);
    for (0..720) |y| {
        for (0..1280) |x| {
            const o = (y * 1280 + x) * 4;
            pix[o] = @intCast((x * 37 + y * 91) % 256);
            pix[o + 1] = @intCast((x * 13 + y * 53) % 256);
            pix[o + 2] = @intCast((x * 29 + y * 17) % 256);
            pix[o + 3] = 255;
        }
    }
    const img = vision.RgbaImage{ .width = 1280, .height = 720, .pix = pix };
    const out = try testing.allocator.alloc(f32, 3 * d1280.nw * d1280.nh);
    defer testing.allocator.free(out);
    preprocessDet(&img, out, d1280);
    try testing.expect(std.math.isFinite(out[0]));
    try testing.expect(std.math.isFinite(out[out.len - 1]));

    const mean = [_]f32{ 0.485 * 255, 0.456 * 255, 0.406 * 255 };
    const sd = [_]f32{ 0.229 * 255, 0.224 * 255, 0.225 * 255 };
    const full = vision.Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 };
    const out960 = out[0 .. 3 * d960.nw * d960.nh];
    preprocessDet(&img, out960, d960);
    const sx = 1280.0 / @as(f64, @floatFromInt(d960.nw));
    const sy = 720.0 / @as(f64, @floatFromInt(d960.nh));
    const plane = d960.nw * d960.nh;
    var max_diff: f32 = 0;
    const sample_xs = [_]usize{ 0, 1, 127, 255, 256, 511, 512, d960.nw - 1 };
    const sample_ys = [_]usize{ 0, 1, 100, 271, d960.nh - 2, d960.nh - 1 };
    for (sample_ys) |oy| {
        const gy = (@as(f64, @floatFromInt(oy)) + 0.5) * sy - 0.5;
        const y0f = @floor(gy);
        const wy = gy - y0f;
        for (sample_xs) |ox| {
            const gx = (@as(f64, @floatFromInt(ox)) + 0.5) * sx - 0.5;
            const x0f = @floor(gx);
            const wx = gx - x0f;
            const c00 = sampleAt(&img, full, x0f, y0f);
            const c10 = sampleAt(&img, full, x0f + 1, y0f);
            const c01 = sampleAt(&img, full, x0f, y0f + 1);
            const c11 = sampleAt(&img, full, x0f + 1, y0f + 1);
            const o = oy * d960.nw + ox;
            for (0..3) |k| {
                const top = c00[k] * (1 - wx) + c10[k] * wx;
                const bot = c01[k] * (1 - wx) + c11[k] * wx;
                const vv = top * (1 - wy) + bot * wy;
                const ref: f32 = @floatCast((@as(f32, @floatCast(vv)) - mean[k]) / sd[k]);
                max_diff = @max(max_diff, @abs(out960[k * plane + o] - ref));
            }
        }
    }
    try testing.expect(max_diff < 1e-5);
}

test "ort 门控实测 rec" {
    const testing = std.testing;
    if (!env.isSet(testing.allocator, "AUTOMATION_OCR_TEST")) return error.SkipZigTest;
    const dir_env = env.getAlloc(testing.allocator, "AUTOMATION_OCR_DIR");
    defer if (dir_env) |d| testing.allocator.free(d);
    const dir: []const u8 = dir_env orelse "assets/ocr";
    const impl = try OrtOcr.init(testing.allocator, testing.io, dir);
    defer impl.deinit();
    try testing.expect(std.mem.span(impl.version).len > 0);

    // 合成 1280x720 渐变帧：text/int 应可运行（内容无意义，只验管线不报错）
    const pix = try testing.allocator.alloc(u8, 1280 * 720 * 4);
    defer testing.allocator.free(pix);
    for (0..720) |y| {
        for (0..1280) |x| {
            const o = (y * 1280 + x) * 4;
            pix[o] = @intCast((x * 37 + y * 91) % 251);
            pix[o + 1] = @intCast(x % 256);
            pix[o + 2] = @intCast(y % 256);
            pix[o + 3] = 255;
        }
    }
    const img = vision.RgbaImage{ .width = 1280, .height = 720, .pix = pix };
    const iface = impl.asOcr();
    const res = try iface.text(testing.allocator, &img, .{ .x = 100, .y = 100, .w = 90, .h = 25 });
    defer testing.allocator.free(res.text);
    const n = try iface.int(testing.allocator, &img, .{ .x = 100, .y = 100, .w = 90, .h = 25 });
    try testing.expect(n >= 0);
    // 空矩形应报 EmptyCrop 而非崩溃
    try testing.expectError(error.EmptyCrop, iface.text(testing.allocator, &img, .{ .x = 10, .y = 10, .w = 0, .h = 10 }));
}
