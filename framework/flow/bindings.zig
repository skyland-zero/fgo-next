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
        .match_all_fn = cbMatchAll,
        .ocr_fn = cbOcr,
        .image_stats_fn = cbImageStats,
        .image_fingerprint_fn = cbImageFingerprint,
        .swipe_fn = cbSwipe,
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

fn matchErrorCode(err: anyerror) c_int {
    return switch (err) {
        error.InvalidTemplateName => -1,
        error.MissingTemplateThreshold, error.InvalidTemplateMeta => -2,
        error.TemplateUnavailable => -3,
        error.TemplateStoreUnavailable => -4,
        error.OutOfMemory => -5,
        error.TemplateNotAllowed => -6,
        error.MatchAllUnavailable => -7,
        error.InvalidRoi, error.NoFrame => -8,
        else => -3,
    };
}

fn cbMatch(
    ptr: ?*anyopaque,
    name: [*c]const u8,
    name_len: usize,
    threshold: f64,
    rx: i32,
    ry: i32,
    rw: i32,
    rh: i32,
    hit_id: *u64,
    score: *f64,
    x: *i32,
    y: *i32,
    w: *i32,
    h: *i32,
) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return -4;
    if (name == null) return -1;
    const hit = vm.hostMatch(name[0..name_len], threshold, rx, ry, rw, rh) catch |err| return matchErrorCode(err);
    const v = hit orelse return 0;
    hit_id.* = v.id;
    score.* = v.score;
    x.* = v.x;
    y.* = v.y;
    w.* = v.w;
    h.* = v.h;
    return 1;
}

fn cbMatchAll(
    ptr: ?*anyopaque,
    name: [*c]const u8,
    name_len: usize,
    threshold: f64,
    rx: i32,
    ry: i32,
    rw: i32,
    rh: i32,
    max_count: i32,
    out_ids: [*]u64,
    out_scores: [*]f64,
    out_x: [*]i32,
    out_y: [*]i32,
    out_w: [*]i32,
    out_h: [*]i32,
    out_count: *i32,
) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return -4;
    if (name == null) return -1;
    if (max_count < 0) return -1;
    var hits: [64]vm_mod.Hit = undefined;
    const cap: usize = @min(@as(usize, @intCast(max_count)), hits.len);
    const n = vm.hostMatchAll(name[0..name_len], threshold, rx, ry, rw, rh, cap, hits[0..cap]) catch |err| return matchErrorCode(err);
    var i: usize = 0;
    while (i < n) : (i += 1) {
        out_ids[i] = hits[i].id;
        out_scores[i] = hits[i].score;
        out_x[i] = hits[i].x;
        out_y[i] = hits[i].y;
        out_w[i] = hits[i].w;
        out_h[i] = hits[i].h;
    }
    out_count.* = @intCast(n);
    return if (n > 0) 1 else 0;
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

fn cbOcr(ptr: ?*anyopaque, rx: i32, ry: i32, rw: i32, rh: i32, out_buf: [*]u8, out_cap: usize, out_len: *usize) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return -3;
    if (out_cap == 0) return -3;
    const n = vm.hostOcr(rx, ry, rw, rh, out_buf[0..out_cap]) catch |err| return switch (err) {
        error.OcrNotAllowed => -4,
        error.InvalidRoi => -1,
        error.NoFrame => -2,
        error.OcrTooLarge => -5,
        else => -3,
    };
    out_len.* = n;
    return 0;
}

fn cbImageStats(ptr: ?*anyopaque, rx: i32, ry: i32, rw: i32, rh: i32, mean_luma: *f64, median_luma: *f64, mean_sat: *f64, median_sat: *f64, mean_val: *f64, median_val: *f64) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return -2;
    const st = vm.hostImageStats(rx, ry, rw, rh) catch |err| return switch (err) {
        error.InvalidRoi => -1,
        else => -2,
    };
    mean_luma.* = st.mean_luma;
    median_luma.* = st.median_luma;
    mean_sat.* = st.mean_sat;
    median_sat.* = st.median_sat;
    mean_val.* = st.mean_val;
    median_val.* = st.median_val;
    return 0;
}

fn cbImageFingerprint(ptr: ?*anyopaque, rx: i32, ry: i32, rw: i32, rh: i32, out_hash: *u64) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return -2;
    const h = vm.hostImageFingerprint(rx, ry, rw, rh) catch |err| return switch (err) {
        error.InvalidRoi => -1,
        else => -2,
    };
    out_hash.* = h;
    return 0;
}

fn cbSwipe(ptr: ?*anyopaque, x1: f64, y1: f64, x2: f64, y2: f64, ms: i32, hold_ms: i32) callconv(.c) c_int {
    const vm = asVm(ptr) orelse return -2;
    vm.hostSwipe(x1, y1, x2, y2, ms, hold_ms) catch |err| return switch (err) {
        error.InvalidSwipeArgs => -1,
        else => -2,
    };
    return 0;
}
