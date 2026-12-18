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
    score: f64 = 2.0,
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
            .reload_check_fn = reload_check_fn,
            .reload_check_ptr = reload_check_ptr,
        };
        self.host = bindings.hostVtable(self);
        const handle = api.vm_new(&self.host, run_id, limits.memory_bytes, limits.stack_bytes, limits.run_timeout_ms, limits.checkpoint_bytes);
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

    /// 原生任务在安全边界反向调用流程 hook（如 onTurn）；结果 JSON 写入 out_buf。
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
        if (name.len == 0) return false;
        for (self.allowed_templates) |prefix| {
            if (prefix.len == 0) return true;
            if (std.mem.startsWith(u8, name, prefix)) return true;
        }
        return false;
    }

    pub fn hostMatch(self: *Vm, name: []const u8, threshold: f64) !?Hit {
        if (name.len == 0 or name.len > 127) return error.InvalidTemplateName;
        if (!self.templateAllowed(name)) return error.TemplateNotAllowed;
        const store = self.ctx.deps.templates orelse return error.TemplateStoreUnavailable;
        // 流程 API 阈值优先级：调用参数 > 模板 meta.json > fail-closed（不隐式回退 0.05）。
        const thr: f64 = if (threshold > 0) threshold else blk: {
            const meta_thr = store.metaThreshold(name) catch |err| switch (err) {
                error.InvalidMeta => return error.InvalidTemplateMeta,
                error.OutOfMemory => return error.OutOfMemory,
            };
            break :blk meta_thr orelse return error.MissingTemplateThreshold;
        };
        // 模板缺失/解码失败/空 mask 一律 fail-closed（不当作未命中）。
        _ = store.load(name) catch return error.TemplateUnavailable;
        const info = self.ctx.matchInfo(name, vision.default_rect, thr);
        if (!info.hit.found) return null;
        const slot = &self.hits[self.hit_next];
        self.hit_next = (self.hit_next + 1) % self.hits.len;
        const id = self.hit_seq;
        self.hit_seq += 1;
        slot.* = .{
            .id = id,
            .x = info.hit.x,
            .y = info.hit.y,
            .score = info.score,
            .name_len = @intCast(name.len),
            .valid = true,
        };
        @memcpy(slot.name_buf[0..name.len], name);
        return .{ .id = id, .score = info.score, .x = info.hit.x, .y = info.hit.y };
    }

    fn lookupHit(self: *Vm, id: u64) ?*HitSlot {
        for (&self.hits) |*h| {
            if (h.valid and h.id == id) return h;
        }
        return null;
    }

    pub fn hostTapHit(self: *Vm, id: u64) !void {
        const h = self.lookupHit(id) orelse return error.InvalidHitToken;
        self.ctx.tap(@floatFromInt(h.x), @floatFromInt(h.y)) catch return error.TapFailed;
        h.valid = false;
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
