//! 通用 QuickJS 纯 JSON 决策 VM（策略/规则脚本用）。
//!
//! 复用现有 flow_quickjs.dll（quickjs-ng + quickjs_bridge.c）：
//! - 不新增 C ABI：经 vm_eval 加载"调度 prelude + 类别 bundle"，再经 vm_call_hook("__strategy", ...)
//!   调用 globalThis.__flowHooks.__strategy(ctx, request)，返回值 JSON 写入 out_buf。
//! - host 回调全部为拒绝/空实现，不暴露设备/点击/原生任务能力；策略只接收 JSON 请求、返回 JSON patch。
//! - 每次 callJson 前显式调用 vm_reset_deadline 重置桥接层的调用计时起点与中断标志，保证单次调用超时独立生效。

const std = @import("std");
const lib = @import("quickjs_lib.zig");

pub const Limits = struct {
    memory_bytes: usize = 8 * 1024 * 1024,
    stack_bytes: usize = 256 * 1024,
    timeout_ms: u64 = 500,
};

const ClockState = struct {
    io: std.Io,
};

fn hostNowMs(raw: ?*anyopaque) callconv(.c) u64 {
    const st: *const ClockState = @ptrCast(@alignCast(raw orelse return 0));
    const ns = std.Io.Timestamp.now(st.io, .awake).toNanoseconds();
    if (ns <= 0) return 0;
    return @intCast(@divTrunc(ns, 1_000_000));
}

fn stubLog(_: ?*anyopaque, _: [*c]const u8, _: usize, _: [*c]const u8, _: usize) callconv(.c) void {}
fn stubSleep(_: ?*anyopaque, _: u64) callconv(.c) c_int {
    return 0;
}
fn stubRefresh(_: ?*anyopaque, _: *u64, _: *u32, _: *u32) callconv(.c) c_int {
    return -1;
}
fn stubMatch(_: ?*anyopaque, _: [*c]const u8, _: usize, _: f64, _: i32, _: i32, _: i32, _: i32, _: *u64, _: *f64, _: *i32, _: *i32, _: *i32, _: *i32) callconv(.c) c_int {
    return -1;
}
fn stubTapHit(_: ?*anyopaque, _: u64) callconv(.c) c_int {
    return -1;
}
fn stubCancelled(_: ?*anyopaque) callconv(.c) c_int {
    return 0;
}
fn stubRunNative(_: ?*anyopaque, _: [*c]const u8, _: usize, _: [*c]const u8, _: usize) callconv(.c) c_int {
    return -1;
}
fn stubCheckpoint(_: ?*anyopaque, _: [*c]const u8, _: usize) callconv(.c) c_int {
    return 0;
}

pub const Vm = struct {
    allocator: std.mem.Allocator,
    api: *const lib.Api,
    handle: *lib.FlowVm,
    clock: *ClockState,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, limits: Limits) !Vm {
        const api = lib.get(allocator) orelse return error.QuickJsDllUnavailable;
        const clock = try allocator.create(ClockState);
        errdefer allocator.destroy(clock);
        clock.* = .{ .io = io };
        var host = lib.Host{
            .opaque_ptr = clock,
            .log_fn = &stubLog,
            .sleep_fn = &stubSleep,
            .refresh_fn = &stubRefresh,
            .match_fn = &stubMatch,
            .tap_hit_fn = &stubTapHit,
            .cancelled_fn = &stubCancelled,
            .now_ms_fn = &hostNowMs,
            .run_native_fn = &stubRunNative,
            .checkpoint_fn = &stubCheckpoint,
            .match_all_fn = null,
            .ocr_fn = null,
            .image_stats_fn = null,
            .image_fingerprint_fn = null,
            .swipe_fn = null,
            .drag_hold_fn = null,
            .touch_down_fn = null,
            .touch_move_fn = null,
            .touch_up_fn = null,
            .call_native_fn = null,
            .tap_roi_fn = null,
            .avg_color_fn = null,
            .snapshot_fn = null,
            .diff_ratio_fn = null,
            .read_data_fn = null,
            .write_data_fn = null,
            .ocr_lines_fn = null,
            .count_pixels_fn = null,
        };
        const opts = "{}";
        const h = api.vm_new(&host, 1, limits.memory_bytes, limits.stack_bytes, limits.timeout_ms, 0, opts.ptr, opts.len) orelse return error.QuickJsInitFailed;
        return .{ .allocator = allocator, .api = api, .handle = h, .clock = clock };
    }

    pub fn deinit(self: *Vm) void {
        self.api.vm_free(self.handle);
        self.allocator.destroy(self.clock);
        self.* = undefined;
    }

    pub fn eval(self: *Vm, source: []const u8, filename: []const u8) !void {
        const fname = try self.allocator.allocSentinel(u8, filename.len, 0);
        defer self.allocator.free(fname);
        @memcpy(fname[0..filename.len], filename);
        if (self.api.vm_eval(self.handle, source.ptr, source.len, fname.ptr) != 0) return error.ScriptException;
    }

    pub fn lastError(self: *const Vm) []const u8 {
        return std.mem.span(self.api.vm_last_error(self.handle));
    }

    /// 调用 globalThis.__flowHooks.__strategy(ctx, JSON.parse(request_json))，返回值序列化为 JSON 写入 out_buf。
    pub fn callJson(self: *Vm, request_json: []const u8, out_buf: []u8) !void {
        if (out_buf.len == 0) return error.ResultTooLarge;
        self.api.vm_reset_deadline(self.handle);
        const rc = self.api.vm_call_hook(
            self.handle,
            "__strategy",
            "__strategy".len,
            request_json.ptr,
            request_json.len,
            out_buf.ptr,
            out_buf.len,
        );
        return switch (rc) {
            0 => {},
            -2 => error.MissingDispatch,
            -3 => error.ResultTooLarge,
            -4 => error.CheckpointNotAllowed,
            else => error.ScriptException,
        };
    }
};

/// 复用单一 JSRuntime/JSContext 对多个脚本做 compile-only 语法校验。
pub const SyntaxValidator = struct {
    allocator: std.mem.Allocator,
    api: *const lib.Api,
    handle: *lib.FlowValidator,

    pub fn init(allocator: std.mem.Allocator) !SyntaxValidator {
        const api = lib.get(allocator) orelse return error.QuickJsDllUnavailable;
        const h = api.validator_new() orelse return error.QuickJsInitFailed;
        return .{ .allocator = allocator, .api = api, .handle = h };
    }

    pub fn deinit(self: *SyntaxValidator) void {
        self.api.validator_free(self.handle);
        self.* = undefined;
    }

    pub fn check(self: *SyntaxValidator, source: []const u8, filename: []const u8, err_out: []u8) bool {
        if (err_out.len > 0) err_out[0] = 0;
        const fname = self.allocator.allocSentinel(u8, filename.len, 0) catch return false;
        defer self.allocator.free(fname);
        @memcpy(fname[0..filename.len], filename);
        const dummy: [1]u8 = .{0};
        const err_ptr: [*]u8 = if (err_out.len > 0) err_out.ptr else @constCast(&dummy).ptr;
        return self.api.validator_check(self.handle, source.ptr, source.len, fname.ptr, err_ptr, err_out.len) == 0;
    }
};

/// compile-only 语法校验（JS_EVAL_FLAG_COMPILE_ONLY，不执行顶层代码）。
pub fn validateSyntax(allocator: std.mem.Allocator, source: []const u8, filename: []const u8, err_out: []u8) bool {
    if (err_out.len > 0) err_out[0] = 0;
    const api = lib.get(allocator) orelse {
        copyText(err_out, "flow_quickjs.dll unavailable");
        return false;
    };
    const fname = allocator.allocSentinel(u8, filename.len, 0) catch return false;
    defer allocator.free(fname);
    @memcpy(fname[0..filename.len], filename);
    const dummy: [1]u8 = .{0};
    const err_ptr: [*]u8 = if (err_out.len > 0) err_out.ptr else @constCast(&dummy).ptr;
    const rc = api.validate_script(source.ptr, source.len, fname.ptr, err_ptr, err_out.len);
    return rc == 0;
}

fn copyText(dst: []u8, text: []const u8) void {
    if (dst.len == 0) return;
    const n = @min(dst.len - 1, text.len);
    @memcpy(dst[0..n], text[0..n]);
    dst[n] = 0;
}
