//! FlowVm 原生能力到 C bridge 的回调表。
//!
//! 所有 JS 值/生命周期处理在 quickjs_bridge.c；这里只做 Zig 侧类型与返回值映射。

const std = @import("std");
const vm_mod = @import("vm.zig");
const Vm = vm_mod.Vm;

fn asVm(ptr: ?*anyopaque) ?*Vm {
    const raw = ptr orelse return null;
    return @ptrCast(@alignCast(raw));
}

pub fn hostVtable(vm: *Vm) vm_mod.Host {
    return .{
        .opaque_ptr = vm,
        .log_fn = cbLog,
        .sleep_fn = cbSleep,
        .refresh_fn = cbRefresh,
        .match_fn = cbMatch,
        .tap_hit_fn = cbTapHit,
        .cancelled_fn = cbCancelled,
        .now_ms_fn = cbNowMs,
        .run_native_fn = cbRunNative,
        .checkpoint_fn = cbCheckpoint,
    };
}

fn normalizeLevel(raw: []const u8) []const u8 {
    if (std.mem.eql(u8, raw, "debug") or std.mem.eql(u8, raw, "trace") or std.mem.eql(u8, raw, "perf")) return "debug";
    if (std.mem.eql(u8, raw, "warn") or std.mem.eql(u8, raw, "warning")) return "warn";
    if (std.mem.eql(u8, raw, "error")) return "error";
    return "info";
}

fn cbLog(
    ptr: ?*anyopaque,
    level: [*c]const u8,
    level_len: usize,
    msg: [*c]const u8,
    msg_len: usize,
) callconv(.c) void {
    const vm = asVm(ptr) orelse return;
    if (msg == null or msg_len == 0) return;
    const lv: []const u8 = if (level != null) level[0..level_len] else "info";
    vm.hostLog(normalizeLevel(lv), msg[0..msg_len]);
}

fn cbSleep(ptr: ?*anyopaque, ms: u64) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return 0;
    return if (vm.hostSleep(ms)) 1 else 0;
}

fn cbRefresh(ptr: ?*anyopaque, seq: *u64, w: *u32, h: *u32) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return -1;
    const frame = vm.hostRefresh() catch return -1;
    seq.* = frame.seq;
    w.* = frame.width;
    h.* = frame.height;
    return 0;
}

fn cbMatch(
    ptr: ?*anyopaque,
    name: [*c]const u8,
    name_len: usize,
    threshold: f64,
    hit_id: *u64,
    score: *f64,
    x: *i32,
    y: *i32,
) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return -4;
    if (name == null) return -1;
    const hit = vm.hostMatch(name[0..name_len], threshold) catch |err| return switch (err) {
        error.InvalidTemplateName => -1,
        error.MissingTemplateThreshold, error.InvalidTemplateMeta => -2,
        error.TemplateUnavailable => -3,
        error.TemplateStoreUnavailable => -4,
        error.TemplateNotAllowed => -6,
        error.OutOfMemory => -5,
    };
    const h = hit orelse return 0;
    hit_id.* = h.id;
    score.* = h.score;
    x.* = h.x;
    y.* = h.y;
    return 1;
}

fn cbTapHit(ptr: ?*anyopaque, hit_id: u64) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return -2;
    vm.hostTapHit(hit_id) catch |err| return switch (err) {
        error.InvalidHitToken => -1,
        error.TapFailed => -2,
    };
    return 0;
}

fn cbCancelled(ptr: ?*anyopaque) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return 1;
    return if (vm.ctx.isCancelled()) 1 else 0;
}

fn cbNowMs(ptr: ?*anyopaque) callconv(.c) u64 {
    const vm = asVm(ptr) orelse return 0;
    return vm.nowMs();
}

fn cbCheckpoint(ptr: ?*anyopaque, state: [*c]const u8, state_len: usize) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return -1;
    if (state == null) return -1;
    return vm.hostCheckpoint(state[0..state_len]);
}

fn cbRunNative(ptr: ?*anyopaque, task_id: [*c]const u8, task_id_len: usize, args: [*c]const u8, args_len: usize) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return -2;
    if (task_id == null) return -2;
    const args_slice: []const u8 = if (args != null) args[0..args_len] else "{}";
    vm.hostRunNative(task_id[0..task_id_len], args_slice) catch |err| return switch (err) {
        error.NativeTaskNotAllowed => -1,
        error.NativeRunnerUnavailable => -2,
        error.NativeTaskFailed => -3,
    };
    return 0;
}
