//! 进程内 QuickJS 运行时封装（quickjs-ng，经 flow_quickjs.dll + quickjs_bridge.c）。
//!
//! 设计约束：
//! - 每个任务运行创建独立 JSRuntime/JSContext，任务线程独占，不跨线程共享。
//! - 资源限制：内存上限、JS 栈上限、取消/超时中断。
//! - 点击纪律：match 返回的命中对象带一次性 token，tapHit 只接受仍有效的 token，
//!   JS 不能伪造坐标绕过识别。

const std = @import("std");
const core = @import("../engine/context.zig");
const ocr_mod = @import("../vision/ocr.zig");
const proto_api = @import("../protocol/api.zig");
const vision = @import("../vision/vision.zig");
const bindings = @import("bindings.zig");
const lib = @import("quickjs_lib.zig");
const app_paths = @import("../app_paths.zig");

pub const Host = lib.Host;
pub const FlowVm = lib.FlowVm;

pub const Limits = struct {
    memory_bytes: usize = 16 * 1024 * 1024,
    stack_bytes: usize = 256 * 1024,
    run_timeout_ms: u64 = 60_000,
    checkpoint_bytes: usize = 16_384,
};

/// 检查点回调：返回 true 表示注册表已有新版本，请求在检查点迁移。
pub const ReloadCheckFn = *const fn (ptr: ?*anyopaque, state_json: []const u8) bool;

pub const Interrupt = enum(u8) { none = 0, cancelled = 1, timeout = 2 };

pub const HitSlot = struct {
    id: u64 = 0,
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,
    score: f64 = 2.0,
    frame_gen: u64 = 0,
    name_buf: [128]u8 = undefined,
    name_len: u16 = 0,
    valid: bool = false,

    pub fn name(self: *const HitSlot) []const u8 {
        return self.name_buf[0..self.name_len];
    }
};

pub const Hit = struct {
    id: u64,
    score: f64,
    x: i32,
    y: i32,
    w: i32,
    h: i32,
};

pub const SnapshotSlot = struct {
    id: u64 = 0,
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,
    pix: ?[]u8 = null,
};

pub const Vm = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    ctx: *core.Context,
    run_id: u64,
    limits: Limits,
    api: *const lib.Api,
    handle: *FlowVm = undefined,
    hits: [64]HitSlot = @splat(.{}),
    hit_next: usize = 0,
    hit_seq: u64 = 1,
    host: Host = undefined,
    /// 当前流程 manifest 允许的模板前缀；"" 表示全部；空数组 fail-closed。
    allowed_templates: []const []const u8 = &.{},
    /// 当前流程 manifest 允许调用的 native 任务/操作（精确匹配）。
    allowed_native_tasks: []const []const u8 = &.{},
    /// 当前流程 manifest 允许读写的流程数据文件名（精确匹配）。
    allowed_data: []const []const u8 = &.{},
    /// 当前流程 manifest 是否允许 ctx.ocr（动态文本才允许）。
    allowed_ocr: bool = false,
    /// ctx.snapshot 区域快照环（供 ctx.diffRatio 比较滚动/面板是否变化）。
    snapshots: [8]SnapshotSlot = @splat(.{}),
    snap_next: usize = 0,
    snap_seq: u64 = 1,
    reload_check_fn: ?ReloadCheckFn = null,
    reload_check_ptr: ?*anyopaque = null,
    pending_checkpoint: ?[]u8 = null,

    /// 注意：调用方必须保证 Vm 地址稳定（栈变量 var vm 后调用 vm.init，不可返回副本）。
    pub fn init(
        self: *Vm,
        allocator: std.mem.Allocator,
        io: std.Io,
        ctx: *core.Context,
        run_id: u64,
        limits: Limits,
        allowed_templates: []const []const u8,
        allowed_native_tasks: []const []const u8,
        allowed_data: []const []const u8,
        allowed_ocr: bool,
        options_json: []const u8,
        reload_check_fn: ?ReloadCheckFn,
        reload_check_ptr: ?*anyopaque,
    ) !void {
        const api = lib.get(allocator) orelse return error.QuickJsDllUnavailable;
        self.* = .{
            .allocator = allocator,
            .io = io,
            .ctx = ctx,
            .run_id = run_id,
            .limits = limits,
            .api = api,
            .allowed_templates = allowed_templates,
            .allowed_native_tasks = allowed_native_tasks,
            .allowed_data = allowed_data,
            .allowed_ocr = allowed_ocr,
            .reload_check_fn = reload_check_fn,
            .reload_check_ptr = reload_check_ptr,
        };
        self.host = bindings.hostVtable(self);
        const opts: []const u8 = if (options_json.len > 0) options_json else "{}";
        const handle = api.vm_new(&self.host, run_id, limits.memory_bytes, limits.stack_bytes, limits.run_timeout_ms, limits.checkpoint_bytes, opts.ptr, opts.len);
        if (handle == null) return error.QuickJsInitFailed;
        self.handle = handle.?;
    }

    pub fn deinit(self: *Vm) void {
        self.api.vm_free(self.handle);
        self.handle = undefined;
        if (self.pending_checkpoint) |s| self.allocator.free(s);
        self.pending_checkpoint = null;
        for (&self.snapshots) |*slot| {
            if (slot.pix) |p| self.allocator.free(p);
            slot.* = .{};
        }
    }

    pub fn takeCheckpointState(self: *Vm) ?[]u8 {
        const s = self.pending_checkpoint;
        self.pending_checkpoint = null;
        return s;
    }

    pub fn lastError(self: *const Vm) []const u8 {
        return std.mem.span(self.api.vm_last_error(self.handle));
    }

    pub fn interruptReason(self: *const Vm) Interrupt {
        return @fromBackingInt(@as(u8, @intCast(self.api.vm_interrupted(self.handle))));
    }

    /// 执行脚本顶层代码（需定义 run(ctx)）。成功后不自动调用 run。
    pub fn eval(self: *Vm, source: []const u8, filename: []const u8) !void {
        const fname = try self.allocator.allocSentinel(u8, filename.len, 0);
        defer self.allocator.free(fname);
        @memcpy(fname[0..filename.len], filename);
        if (self.api.vm_eval(self.handle, source.ptr, source.len, fname.ptr) != 0) {
            return error.ScriptException;
        }
    }

    /// 执行 reload 阶段预编译的内存字节码（与 eval 等价，跳过重复语法解析）。
    pub fn evalBytecode(self: *Vm, bytecode: []const u8) !void {
        if (bytecode.len == 0) return error.ScriptException;
        if (self.api.vm_eval_bytecode(self.handle, bytecode.ptr, bytecode.len) != 0) {
            return error.ScriptException;
        }
    }

    /// 调用脚本导出的 run(ctx)。
    pub fn callRun(self: *Vm) !void {
        return switch (self.api.vm_call_run(self.handle)) {
            0 => {},
            -2 => error.MissingRunFunction,
            -3 => error.ReloadRequested,
            else => error.ScriptException,
        };
    }

    /// 调用脚本导出的 resume(ctx, state)（checkpoint 迁移后恢复）。
    pub fn callResume(self: *Vm, state_json: []const u8) !void {
        return switch (self.api.vm_call_resume(self.handle, state_json.ptr, state_json.len)) {
            0 => {},
            -2 => error.MissingResumeFunction,
            -3 => error.ReloadRequested,
            else => error.ScriptException,
        };
    }

    /// 原生任务在安全边界反向调用流程命名 hook；结果 JSON 写入 out_buf。
    pub fn callHook(self: *Vm, hook_name: []const u8, args_json: []const u8, out_buf: []u8) !void {
        if (hook_name.len == 0 or hook_name.len >= 128) return error.InvalidHookName;
        const rc = self.api.vm_call_hook(
            self.handle,
            hook_name.ptr,
            hook_name.len,
            args_json.ptr,
            args_json.len,
            out_buf.ptr,
            out_buf.len,
        );
        return switch (rc) {
            0 => {},
            -2 => error.HookNotFound,
            -3 => error.HookResultTooLarge,
            -4 => error.HookCheckpointNotAllowed,
            else => error.HookFailed,
        };
    }

    // ------------------------------------------------------------ 原生能力（供 bindings 回调）

    pub fn hostLog(self: *Vm, level: []const u8, message: []const u8) void {
        self.ctx.log(level, message);
    }

    pub fn hostSleep(self: *Vm, ms: u64) bool {
        if (self.ctx.isCancelled()) return false;
        // Context.sleepMs 返回 true 表示被取消；这里统一为 true=完成、false=取消。
        return !self.ctx.sleepMs(@min(ms, 3_600_000));
    }

    pub fn hostRefresh(self: *Vm) !struct { seq: u64, width: u32, height: u32 } {
        const img = self.ctx.refresh() catch return error.RefreshFailed;
        return .{ .seq = self.ctx.frameGeneration(), .width = img.width, .height = img.height };
    }

    fn templateAllowed(self: *const Vm, name: []const u8) bool {
        if (!@import("../vision/templates.zig").TemplateStore.isSafeTemplateName(name)) return false;
        for (self.allowed_templates) |prefix| {
            if (prefix.len == 0) return true;
            if (std.mem.startsWith(u8, name, prefix)) return true;
        }
        return false;
    }

    fn resolveThreshold(name: []const u8, threshold: f64, store: *@import("../vision/templates.zig").TemplateStore) !f64 {
        // 流程 API 阈值优先级：调用参数 > 模板 meta.json > fail-closed（不隐式回退 0.05）。
        if (threshold > 0) return threshold;
        const meta_thr = store.metaThreshold(name) catch |err| switch (err) {
            error.InvalidMeta => return error.InvalidTemplateMeta,
            error.OutOfMemory => return error.OutOfMemory,
        };
        return meta_thr orelse error.MissingTemplateThreshold;
    }

    fn resolveRegion(rx: i32, ry: i32, rw: i32, rh: i32, allow_default: bool) !vision.Rect {
        if (rw == 0 and rh == 0) {
            if (allow_default) return vision.default_rect;
            return error.InvalidRoi;
        }
        if (rx < 0 or ry < 0 or rw <= 0 or rh <= 0) return error.InvalidRoi;
        const x1 = @as(i64, rx) + rw;
        const y1 = @as(i64, ry) + rh;
        if (x1 > @as(i64, vision.standard_width) or y1 > @as(i64, vision.standard_height)) return error.InvalidRoi;
        return .{ .x = rx, .y = ry, .w = rw, .h = rh };
    }

    fn storeHit(self: *Vm, name: []const u8, id: u64, score: f64, x: i32, y: i32, w: i32, h: i32) void {
        const slot = &self.hits[self.hit_next];
        self.hit_next = (self.hit_next + 1) % self.hits.len;
        slot.* = .{
            .id = id,
            .x = x,
            .y = y,
            .w = w,
            .h = h,
            .score = score,
            .frame_gen = self.ctx.frameGeneration(),
            .name_len = @intCast(name.len),
            .valid = true,
        };
        @memcpy(slot.name_buf[0..name.len], name);
    }

    pub fn hostMatch(self: *Vm, name: []const u8, threshold: f64, rx: i32, ry: i32, rw: i32, rh: i32) !?Hit {
        if (name.len == 0 or name.len > 127) return error.InvalidTemplateName;
        if (!self.templateAllowed(name)) return error.TemplateNotAllowed;
        const store = self.ctx.deps.templates orelse return error.TemplateStoreUnavailable;
        const thr = try resolveThreshold(name, threshold, store);
        const region = resolveRegion(rx, ry, rw, rh, true) catch return error.InvalidRoi;
        // 模板缺失/解码失败/空 mask 一律 fail-closed（不当作未命中）。
        const tmpl = store.load(name) catch return error.TemplateUnavailable;
        const info = self.ctx.matchInfo(name, region, thr);
        if (!info.hit.found) return null;
        const id = self.hit_seq;
        self.hit_seq += 1;
        const tw: i32 = @intCast(tmpl.width);
        const th: i32 = @intCast(tmpl.height);
        self.storeHit(name, id, info.score, info.hit.x, info.hit.y, tw, th);
        return .{ .id = id, .score = info.score, .x = info.hit.x, .y = info.hit.y, .w = tw, .h = th };
    }

    pub fn hostMatchAll(self: *Vm, name: []const u8, threshold: f64, rx: i32, ry: i32, rw: i32, rh: i32, max_count: usize, out: []Hit) !usize {
        if (name.len == 0 or name.len > 127) return error.InvalidTemplateName;
        if (!self.templateAllowed(name)) return error.TemplateNotAllowed;
        const store = self.ctx.deps.templates orelse return error.TemplateStoreUnavailable;
        const thr = try resolveThreshold(name, threshold, store);
        const region = resolveRegion(rx, ry, rw, rh, true) catch return error.InvalidRoi;
        const tmpl = store.load(name) catch return error.TemplateUnavailable;
        var boxes: [64]vision.MatchBox = undefined;
        const cap = @min(@min(max_count, out.len), boxes.len);
        if (cap == 0) return 0;
        const n = self.ctx.matchAll(name, region, thr, boxes[0..cap]) catch |err| switch (err) {
            error.NoFrame => return error.NoFrame,
            error.TemplateUnavailable => return error.TemplateUnavailable,
            error.OpenCvUnavailable, error.MatchAllUnavailable => return error.MatchAllUnavailable,
        };
        const tw: i32 = @intCast(tmpl.width);
        const th: i32 = @intCast(tmpl.height);
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const box = boxes[i];
            const id = self.hit_seq;
            self.hit_seq += 1;
            const cx = box.x + @divTrunc(tw, 2);
            const cy = box.y + @divTrunc(th, 2);
            self.storeHit(name, id, box.score, cx, cy, tw, th);
            out[i] = .{ .id = id, .score = box.score, .x = cx, .y = cy, .w = tw, .h = th };
        }
        return n;
    }

    fn lookupHit(self: *Vm, id: u64) ?*HitSlot {
        for (&self.hits) |*h| {
            if (h.valid and h.id == id) return h;
        }
        return null;
    }

    pub fn hostTapHit(self: *Vm, id: u64) !void {
        const h = self.lookupHit(id) orelse return error.InvalidHitToken;
        if (h.frame_gen != self.ctx.frameGeneration()) {
            h.valid = false;
            return error.InvalidHitToken;
        }
        const n = vision.toNormalized(h.x, h.y);
        self.ctx.tap(n.x, n.y) catch return error.TapFailed;
        h.valid = false;
    }

    pub fn hostOcr(self: *Vm, rx: i32, ry: i32, rw: i32, rh: i32, out_buf: []u8) !usize {
        if (!self.allowed_ocr) return error.OcrNotAllowed;
        const region = resolveRegion(rx, ry, rw, rh, false) catch return error.InvalidRoi;
        _ = self.ctx.frame() orelse return error.NoFrame;
        const text = self.ctx.ocrText(region) catch return error.OcrUnavailable;
        defer self.allocator.free(text);
        if (text.len > out_buf.len) return error.OcrTooLarge;
        @memcpy(out_buf[0..text.len], text);
        return text.len;
    }

    pub fn hostOcrLines(self: *Vm, rx: i32, ry: i32, rw: i32, rh: i32, out_buf: []u8) !usize {
        if (!self.allowed_ocr) return error.OcrNotAllowed;
        const region = resolveRegion(rx, ry, rw, rh, false) catch return error.InvalidRoi;
        _ = self.ctx.frame() orelse return error.NoFrame;
        const lines = self.ctx.ocrLines(region) catch return error.OcrUnavailable;
        defer ocr_mod.freeLines(self.ctx.deps.allocator, lines);
        var aw = std.Io.Writer.Allocating.init(self.allocator);
        defer aw.deinit();
        const w = &aw.writer;
        try w.writeByte('[');
        for (lines, 0..) |ln, i| {
            if (i > 0) try w.writeByte(',');
            const conf: f64 = if (std.math.isFinite(ln.confidence)) ln.confidence else 0;
            try w.writeAll("{\"text\":\"");
            try proto_api.writeJsonStringContent(w, ln.text);
            try w.print("\",\"confidence\":{d:.4},\"x\":{d},\"y\":{d},\"w\":{d},\"h\":{d}}}", .{
                conf, ln.rect.x, ln.rect.y, ln.rect.w, ln.rect.h,
            });
        }
        try w.writeByte(']');
        const json = aw.written();
        if (json.len >= out_buf.len) return error.OcrTooLarge;
        @memcpy(out_buf[0..json.len], json);
        return json.len;
    }

    pub fn hostImageStats(self: *Vm, rx: i32, ry: i32, rw: i32, rh: i32) !core.ImageStats {
        const region = resolveRegion(rx, ry, rw, rh, false) catch return error.InvalidRoi;
        return self.ctx.imageStats(region) orelse error.NoFrame;
    }

    pub fn hostImageFingerprint(self: *Vm, rx: i32, ry: i32, rw: i32, rh: i32) !u64 {
        const region = resolveRegion(rx, ry, rw, rh, false) catch return error.InvalidRoi;
        return self.ctx.imageFingerprint(region) orelse error.NoFrame;
    }

    pub fn hostSwipe(self: *Vm, x1: f64, y1: f64, x2: f64, y2: f64, ms: i32, hold_ms: i32) !void {
        const vals = [_]f64{ x1, y1, x2, y2 };
        for (vals) |v| {
            if (!std.math.isFinite(v) or v < 0 or v > 1) return error.InvalidSwipeArgs;
        }
        if (ms < 1 or ms > 60_000 or hold_ms < 0 or hold_ms > 60_000) return error.InvalidSwipeArgs;
        if (hold_ms > 0) {
            self.ctx.swipeHold(x1, y1, x2, y2, ms, hold_ms) catch return error.SwipeFailed;
        } else {
            self.ctx.swipe(x1, y1, x2, y2, ms) catch return error.SwipeFailed;
        }
    }

    pub fn hostDragHold(self: *Vm, x1: f64, y1: f64, x2: f64, y2: f64, hold_ms: i32, ms: i32) !void {
        const vals = [_]f64{ x1, y1, x2, y2 };
        for (vals) |v| {
            if (!std.math.isFinite(v) or v < 0 or v > 1) return error.InvalidSwipeArgs;
        }
        if (hold_ms < 0 or hold_ms > 60_000 or ms < 1 or ms > 60_000) return error.InvalidSwipeArgs;
        self.ctx.dragHold(x1, y1, x2, y2, hold_ms, ms) catch return error.SwipeFailed;
    }

    pub fn hostTouchDown(self: *Vm, x: f64, y: f64) !void {
        if (!std.math.isFinite(x) or !std.math.isFinite(y) or x < 0 or x > 1 or y < 0 or y > 1) return error.InvalidSwipeArgs;
        self.ctx.touchDown(x, y) catch return error.SwipeFailed;
    }
    pub fn hostTouchMove(self: *Vm, x: f64, y: f64) !void {
        if (!std.math.isFinite(x) or !std.math.isFinite(y) or x < 0 or x > 1 or y < 0 or y > 1) return error.InvalidSwipeArgs;
        self.ctx.touchMove(x, y) catch return error.SwipeFailed;
    }
    pub fn hostTouchUp(self: *Vm) !void {
        self.ctx.touchUp() catch return error.SwipeFailed;
    }

    fn nativeTaskAllowed(self: *const Vm, task_id: []const u8) bool {
        for (self.allowed_native_tasks) |allowed| {
            if (std.mem.eql(u8, allowed, task_id)) return true;
        }
        return false;
    }

    pub fn hostRunNative(self: *Vm, task_id: []const u8, args_json: []const u8) !void {
        if (!self.nativeTaskAllowed(task_id)) return error.NativeTaskNotAllowed;
        const run_fn = self.ctx.deps.native_run_fn orelse return error.NativeRunnerUnavailable;
        const ptr = self.ctx.deps.native_run_ptr orelse return error.NativeRunnerUnavailable;
        if (!run_fn(ptr, self.ctx, task_id, args_json)) return error.NativeTaskFailed;
    }

    pub fn hostCallNative(self: *Vm, task_id: []const u8, args_json: []const u8) ![]u8 {
        if (!self.nativeTaskAllowed(task_id)) return error.NativeTaskNotAllowed;
        const query_fn = self.ctx.deps.native_query_fn orelse return error.NativeRunnerUnavailable;
        const ptr = self.ctx.deps.native_query_ptr orelse return error.NativeRunnerUnavailable;
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(self.allocator);
        const prev_fn = self.ctx.deps.native_hit_fn;
        const prev_ptr = self.ctx.deps.native_hit_ptr;
        self.ctx.deps.native_hit_fn = flowHitAdapter;
        self.ctx.deps.native_hit_ptr = self;
        defer {
            self.ctx.deps.native_hit_fn = prev_fn;
            self.ctx.deps.native_hit_ptr = prev_ptr;
        }
        if (!query_fn(ptr, self.ctx, task_id, args_json, &out)) return error.NativeQueryFailed;
        return out.toOwnedSlice(self.allocator);
    }

    fn flowHitAdapter(ptr: *anyopaque, name: []const u8, score: f64, x: i32, y: i32, w: i32, h: i32) ?u64 {
        const vm: *Vm = @ptrCast(@alignCast(ptr));
        return vm.registerNativeHit(name, score, x, y, w, h);
    }

    /// 把 native 识别结果注册为帧绑定 Hit token（与 match 同一套 frameGeneration 校验）。
    pub fn registerNativeHit(self: *Vm, name: []const u8, score: f64, x: i32, y: i32, w: i32, h: i32) ?u64 {
        if (name.len == 0 or name.len > 127) return null;
        const id = self.hit_seq;
        self.hit_seq += 1;
        self.storeHit(name, id, score, x, y, w, h);
        return id;
    }

    pub fn hostTapRoi(self: *Vm, rx: i32, ry: i32, rw: i32, rh: i32) !void {
        const region = resolveRegion(rx, ry, rw, rh, false) catch return error.InvalidRoi;
        const cx = region.x + @divTrunc(region.w, 2);
        const cy = region.y + @divTrunc(region.h, 2);
        const n = vision.toNormalized(cx, cy);
        self.ctx.tap(n.x, n.y) catch return error.TapFailed;
    }

    pub fn hostAvgColor(self: *Vm, rx: i32, ry: i32, rw: i32, rh: i32) !struct { r: f64, g: f64, b: f64 } {
        const region = resolveRegion(rx, ry, rw, rh, false) catch return error.InvalidRoi;
        const img = self.ctx.frame() orelse return error.NoFrame;
        const x0 = @max(0, region.x);
        const y0 = @max(0, region.y);
        const x1 = @min(@as(i32, @intCast(img.width)), region.x + region.w);
        const y1 = @min(@as(i32, @intCast(img.height)), region.y + region.h);
        if (x1 <= x0 or y1 <= y0) return .{ .r = 0, .g = 0, .b = 0 };
        var sum = [3]u64{ 0, 0, 0 };
        const count: u64 = @as(u64, @intCast(x1 - x0)) * @as(u64, @intCast(y1 - y0));
        var y: i32 = y0;
        while (y < y1) : (y += 1) {
            const row = @as(usize, @intCast(y)) * @as(usize, img.width);
            var x: i32 = x0;
            while (x < x1) : (x += 1) {
                const i = (row + @as(usize, @intCast(x))) * 4;
                sum[0] += img.pix[i];
                sum[1] += img.pix[i + 1];
                sum[2] += img.pix[i + 2];
            }
        }
        return .{
            .r = @floatFromInt(sum[0] / count),
            .g = @floatFromInt(sum[1] / count),
            .b = @floatFromInt(sum[2] / count),
        };
    }

    pub fn hostCountPixels(self: *Vm, rx: i32, ry: i32, rw: i32, rh: i32, min_r: i32, min_g: i32, min_b: i32) !u64 {
        if (min_r < 0 or min_r > 255 or min_g < 0 or min_g > 255 or min_b < 0 or min_b > 255) {
            return error.InvalidColorThreshold;
        }
        const region = resolveRegion(rx, ry, rw, rh, false) catch return error.InvalidRoi;
        const img = self.ctx.frame() orelse return error.NoFrame;
        const mr: u8 = @intCast(min_r);
        const mg: u8 = @intCast(min_g);
        const mb: u8 = @intCast(min_b);
        const x0 = @max(0, region.x);
        const y0 = @max(0, region.y);
        const x1 = @min(@as(i32, @intCast(img.width)), region.x + region.w);
        const y1 = @min(@as(i32, @intCast(img.height)), region.y + region.h);
        var count: u64 = 0;
        var y: i32 = y0;
        while (y < y1) : (y += 1) {
            const row = @as(usize, @intCast(y)) * @as(usize, img.width);
            var x: i32 = x0;
            while (x < x1) : (x += 1) {
                const i = (row + @as(usize, @intCast(x))) * 4;
                if (img.pix[i] >= mr and img.pix[i + 1] >= mg and img.pix[i + 2] >= mb) count += 1;
            }
        }
        return count;
    }

    pub fn hostSnapshot(self: *Vm, rx: i32, ry: i32, rw: i32, rh: i32) !u64 {
        const region = resolveRegion(rx, ry, rw, rh, false) catch return error.InvalidRoi;
        const img = self.ctx.frame() orelse return error.NoFrame;
        if (region.x + region.w > @as(i32, @intCast(img.width)) or region.y + region.h > @as(i32, @intCast(img.height))) return error.InvalidRoi;
        const w: usize = @intCast(region.w);
        const h: usize = @intCast(region.h);
        const need = w * h * 3;
        const slot = &self.snapshots[self.snap_next];
        self.snap_next = (self.snap_next + 1) % self.snapshots.len;
        // 仅存 RGB（diffRatio 只比 RGB），省 25% 且复用同尺寸槽缓冲。
        var buf: []u8 = undefined;
        if (slot.pix) |old| {
            if (old.len == need) {
                buf = old;
            } else {
                const fresh = try self.allocator.alloc(u8, need);
                self.allocator.free(old);
                buf = fresh;
            }
        } else {
            buf = try self.allocator.alloc(u8, need);
        }
        var y: usize = 0;
        while (y < h) : (y += 1) {
            const src_row = ((@as(usize, @intCast(region.y)) + y) * @as(usize, img.width) + @as(usize, @intCast(region.x))) * 4;
            const dst_row = y * w * 3;
            var x: usize = 0;
            while (x < w) : (x += 1) {
                const si = src_row + x * 4;
                const di = dst_row + x * 3;
                buf[di] = img.pix[si];
                buf[di + 1] = img.pix[si + 1];
                buf[di + 2] = img.pix[si + 2];
            }
        }
        const id = self.snap_seq;
        self.snap_seq += 1;
        slot.* = .{ .id = id, .x = region.x, .y = region.y, .w = region.w, .h = region.h, .pix = buf };
        return id;
    }

    pub fn hostDiffRatio(self: *Vm, snap_id: u64, rx: i32, ry: i32, rw: i32, rh: i32) !f64 {
        var found: ?*SnapshotSlot = null;
        for (&self.snapshots) |*slot| {
            if (slot.pix != null and slot.id == snap_id) {
                found = slot;
                break;
            }
        }
        const slot = found orelse return error.InvalidSnapshot;
        const region = resolveRegion(rx, ry, rw, rh, false) catch return error.InvalidRoi;
        if (region.w != slot.w or region.h != slot.h) return error.InvalidRoi;
        const img = self.ctx.frame() orelse return error.NoFrame;
        if (region.x + region.w > @as(i32, @intCast(img.width)) or region.y + region.h > @as(i32, @intCast(img.height))) return error.InvalidRoi;
        const snap_pix = slot.pix.?;
        const w: usize = @intCast(region.w);
        const h: usize = @intCast(region.h);
        var diff: u64 = 0;
        var y: usize = 0;
        while (y < h) : (y += 1) {
            const cur_row = ((@as(usize, @intCast(region.y)) + y) * @as(usize, img.width) + @as(usize, @intCast(region.x))) * 4;
            const snap_row = y * w * 3;
            var x: usize = 0;
            while (x < w) : (x += 1) {
                const ci = cur_row + x * 4;
                const si = snap_row + x * 3;
                const dr = absDiff(img.pix[ci], snap_pix[si]);
                const dg = absDiff(img.pix[ci + 1], snap_pix[si + 1]);
                const db = absDiff(img.pix[ci + 2], snap_pix[si + 2]);
                if (@max(dr, @max(dg, db)) > 24) diff += 1;
            }
        }
        const total = w * h;
        if (total == 0) return 0;
        return @as(f64, @floatFromInt(diff)) / @as(f64, @floatFromInt(total));
    }

    fn absDiff(a: u8, b: u8) u32 {
        return if (a >= b) @as(u32, a - b) else @as(u32, b - a);
    }

    fn dataAllowed(self: *const Vm, name: []const u8) bool {
        if (name.len == 0 or name.len > 128) return false;
        for (self.allowed_data) |d| {
            if (std.mem.eql(u8, d, name)) return true;
        }
        return false;
    }

    pub fn hostReadData(self: *Vm, name: []const u8) !?[]u8 {
        if (!self.dataAllowed(name)) return error.DataNotAllowed;
        const path = app_paths.dataPathAlloc(self.io, self.allocator, name) catch return error.DataReadFailed;
        defer self.allocator.free(path);
        const data = std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, .limited(1_048_576)) catch |err| switch (err) {
            error.FileNotFound => return null,
            else => return error.DataReadFailed,
        };
        return data;
    }

    pub fn hostWriteData(self: *Vm, name: []const u8, content: []const u8) !void {
        if (!self.dataAllowed(name)) return error.DataNotAllowed;
        if (content.len > 1_048_576) return error.DataWriteFailed;
        const path = app_paths.dataPathAlloc(self.io, self.allocator, name) catch return error.DataWriteFailed;
        defer self.allocator.free(path);
        if (std.fs.path.dirname(path)) |dir_path| {
            std.Io.Dir.cwd().createDirPath(self.io, dir_path) catch {};
        }
        const tmp = std.fmt.allocPrint(self.allocator, "{s}.tmp", .{path}) catch return error.DataWriteFailed;
        defer self.allocator.free(tmp);
        var file = std.Io.Dir.cwd().createFile(self.io, tmp, .{}) catch return error.DataWriteFailed;
        file.writeStreamingAll(self.io, content) catch {
            file.close(self.io);
            return error.DataWriteFailed;
        };
        file.close(self.io);
        const cwd = std.Io.Dir.cwd();
        cwd.rename(tmp, cwd, path, self.io) catch return error.DataWriteFailed;
    }

    pub fn hostCheckpoint(self: *Vm, state_json: []const u8) c_int {
        if (state_json.len > self.limits.checkpoint_bytes) return -1;
        const want_reload = if (self.reload_check_fn) |f| f(self.reload_check_ptr, state_json) else false;
        if (!want_reload) return 0;
        const copy = self.allocator.dupe(u8, state_json) catch return -1;
        if (self.pending_checkpoint) |old| self.allocator.free(old);
        self.pending_checkpoint = copy;
        return 1;
    }

    pub fn nowMs(self: *Vm) u64 {
        const ns = std.Io.Timestamp.now(self.io, .awake).toNanoseconds();
        if (ns <= 0) return 0;
        return @intCast(@divTrunc(ns, std.time.ns_per_ms));
    }
};
