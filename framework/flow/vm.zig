//! 进程内 QuickJS 运行时封装（quickjs-ng，经 flow_quickjs.dll + quickjs_bridge.c）。
//!
//! 设计约束：
//! - 每个任务运行创建独立 JSRuntime/JSContext，任务线程独占，不跨线程共享。
//! - 资源限制：内存上限、JS 栈上限、取消/超时中断。
//! - 点击纪律：match 返回的命中对象带一次性 token，tapHit 只接受仍有效的 token，
//!   JS 不能伪造坐标绕过识别。

const std = @import("std");
const core = @import("../engine/context.zig");
const vision = @import("../vision/vision.zig");
const bindings = @import("bindings.zig");
const lib = @import("quickjs_lib.zig");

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
    /// 当前流程 manifest 是否允许 ctx.ocr（动态文本才允许）。
    allowed_ocr: bool = false,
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
