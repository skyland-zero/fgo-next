//! flow_quickjs.dll 动态加载（与 stb.zig 相同的 LoadLibraryExW 模式）。
//!
//! DLL 内是 quickjs-ng 引擎 + quickjs_bridge.c；DLL 缺失/ABI 不匹配返回 null，
//! 由 flow runner fail-closed（原生任务不依赖它）。

const std = @import("std");
const builtin = @import("builtin");
const env = @import("../env.zig");

pub const supported = builtin.os.tag == .windows;

const HANDLE = std.os.windows.HANDLE;

extern "kernel32" fn LoadLibraryExW(lpLibFileName: [*:0]const u16, hFile: ?HANDLE, dwFlags: u32) ?HANDLE;
extern "kernel32" fn GetProcAddress(hModule: HANDLE, lpProcName: [*:0]const u8) usize;
extern "kernel32" fn GetModuleFileNameW(hModule: ?HANDLE, lpFilename: [*]u16, nSize: u32) u32;

const LOAD_WITH_ALTERED_SEARCH_PATH: u32 = 0x0000_0008;
pub const expected_abi_version: u32 = 9;

pub const FlowVm = opaque {};
pub const FlowValidator = opaque {};

/// 与 quickjs_bridge.c 中 FlowBridgeHost 布局严格一致（字段顺序/类型不可改）。
pub const Host = extern struct {
    opaque_ptr: ?*anyopaque,
    log_fn: ?*const fn (?*anyopaque, [*c]const u8, usize, [*c]const u8, usize) callconv(.c) void,
    sleep_fn: ?*const fn (?*anyopaque, u64) callconv(.c) c_int,
    refresh_fn: ?*const fn (?*anyopaque, *u64, *u32, *u32) callconv(.c) c_int,
    match_fn: ?*const fn (?*anyopaque, [*c]const u8, usize, f64, i32, i32, i32, i32, *u64, *f64, *i32, *i32, *i32, *i32) callconv(.c) c_int,
    tap_hit_fn: ?*const fn (?*anyopaque, u64) callconv(.c) c_int,
    cancelled_fn: ?*const fn (?*anyopaque) callconv(.c) c_int,
    now_ms_fn: ?*const fn (?*anyopaque) callconv(.c) u64,
    run_native_fn: ?*const fn (?*anyopaque, [*c]const u8, usize, [*c]const u8, usize) callconv(.c) c_int,
    checkpoint_fn: ?*const fn (?*anyopaque, [*c]const u8, usize) callconv(.c) c_int,
    match_all_fn: ?*const fn (?*anyopaque, [*c]const u8, usize, f64, i32, i32, i32, i32, i32, [*]u64, [*]f64, [*]i32, [*]i32, [*]i32, [*]i32, *i32) callconv(.c) c_int,
    ocr_fn: ?*const fn (?*anyopaque, i32, i32, i32, i32, [*]u8, usize, *usize) callconv(.c) c_int,
    image_stats_fn: ?*const fn (?*anyopaque, i32, i32, i32, i32, *f64, *f64, *f64, *f64, *f64, *f64) callconv(.c) c_int,
    image_fingerprint_fn: ?*const fn (?*anyopaque, i32, i32, i32, i32, *u64) callconv(.c) c_int,
    swipe_fn: ?*const fn (?*anyopaque, f64, f64, f64, f64, i32, i32) callconv(.c) c_int,
    drag_hold_fn: ?*const fn (?*anyopaque, f64, f64, f64, f64, i32, i32) callconv(.c) c_int,
    touch_down_fn: ?*const fn (?*anyopaque, f64, f64) callconv(.c) c_int,
    touch_move_fn: ?*const fn (?*anyopaque, f64, f64) callconv(.c) c_int,
    touch_up_fn: ?*const fn (?*anyopaque) callconv(.c) c_int,
    call_native_fn: ?*const fn (?*anyopaque, [*c]const u8, usize, [*c]const u8, usize, [*]u8, usize, *usize) callconv(.c) c_int,
    tap_roi_fn: ?*const fn (?*anyopaque, i32, i32, i32, i32) callconv(.c) c_int,
    avg_color_fn: ?*const fn (?*anyopaque, i32, i32, i32, i32, *f64, *f64, *f64) callconv(.c) c_int,
    snapshot_fn: ?*const fn (?*anyopaque, i32, i32, i32, i32, *u64) callconv(.c) c_int,
    diff_ratio_fn: ?*const fn (?*anyopaque, u64, i32, i32, i32, i32, *f64) callconv(.c) c_int,
    read_data_fn: ?*const fn (?*anyopaque, [*c]const u8, usize, [*]u8, usize, *usize) callconv(.c) c_int,
    write_data_fn: ?*const fn (?*anyopaque, [*c]const u8, usize, [*c]const u8, usize) callconv(.c) c_int,
    ocr_lines_fn: ?*const fn (?*anyopaque, i32, i32, i32, i32, [*]u8, usize, *usize) callconv(.c) c_int,
    count_pixels_fn: ?*const fn (?*anyopaque, i32, i32, i32, i32, i32, i32, i32, *u64) callconv(.c) c_int,
};

pub const FnAbiVersion = *const fn () callconv(.c) u32;
pub const FnVmNew = *const fn (*const Host, u64, usize, usize, u64, usize, [*]const u8, usize) callconv(.c) ?*FlowVm;
pub const FnVmFree = *const fn (?*FlowVm) callconv(.c) void;
pub const FnVmResetDeadline = *const fn (*FlowVm) callconv(.c) void;
pub const FnVmEval = *const fn (*FlowVm, [*]const u8, usize, [*:0]const u8) callconv(.c) c_int;
pub const FnVmEvalBytecode = *const fn (*FlowVm, [*]const u8, usize) callconv(.c) c_int;
pub const FnVmCallRun = *const fn (*FlowVm) callconv(.c) c_int;
pub const FnVmCallResume = *const fn (*FlowVm, [*]const u8, usize) callconv(.c) c_int;
pub const FnVmInterrupted = *const fn (*FlowVm) callconv(.c) c_int;
pub const FnVmLastError = *const fn (*FlowVm) callconv(.c) [*:0]const u8;
pub const FnValidateScript = *const fn ([*]const u8, usize, [*:0]const u8, [*]u8, usize) callconv(.c) c_int;
pub const FnVmCallHook = *const fn (*FlowVm, [*]const u8, usize, [*]const u8, usize, [*]u8, usize) callconv(.c) c_int;
pub const FnValidatorNew = *const fn () callconv(.c) ?*FlowValidator;
pub const FnValidatorCheck = *const fn (*FlowValidator, [*]const u8, usize, [*:0]const u8, [*]u8, usize) callconv(.c) c_int;
pub const FnValidatorCompile = *const fn (*FlowValidator, [*]const u8, usize, [*:0]const u8, *?[*]u8, *usize, [*]u8, usize) callconv(.c) c_int;
pub const FnBytesFree = *const fn (?[*]u8) callconv(.c) void;
pub const FnValidatorFree = *const fn (?*FlowValidator) callconv(.c) void;
pub const FnVmRunGc = *const fn (?*FlowVm) callconv(.c) void;

pub const Api = struct {
    abi_version: FnAbiVersion,
    vm_new: FnVmNew,
    vm_free: FnVmFree,
    vm_reset_deadline: FnVmResetDeadline,
    vm_eval: FnVmEval,
    vm_eval_bytecode: FnVmEvalBytecode,
    vm_call_run: FnVmCallRun,
    vm_call_resume: FnVmCallResume,
    vm_interrupted: FnVmInterrupted,
    vm_last_error: FnVmLastError,
    validate_script: FnValidateScript,
    vm_call_hook: FnVmCallHook,
    validator_new: FnValidatorNew,
    validator_check: FnValidatorCheck,
    validator_compile: FnValidatorCompile,
    bytes_free: FnBytesFree,
    validator_free: FnValidatorFree,
    vm_run_gc: ?FnVmRunGc = null,
};

var spin_lock: std.atomic.Value(u8) = .init(0);
var cached_api: ?Api = null;
var load_failed: bool = false;

fn bindFn(T: type, addr: usize) T {
    const p: *const anyopaque = @ptrFromInt(addr);
    return @ptrCast(@alignCast(p));
}

fn tryLoad(allocator: std.mem.Allocator, lib_path: []const u8) ?Api {
    const path16 = std.unicode.utf8ToUtf16LeAllocZ(allocator, lib_path) catch return null;
    defer allocator.free(path16);
    const lib = LoadLibraryExW(path16.ptr, null, LOAD_WITH_ALTERED_SEARCH_PATH) orelse return null;
    const p_abi = GetProcAddress(lib, "flow_bridge_abi_version");
    const p_new = GetProcAddress(lib, "flow_bridge_vm_new");
    const p_free = GetProcAddress(lib, "flow_bridge_vm_free");
    const p_reset = GetProcAddress(lib, "flow_bridge_vm_reset_deadline");
    const p_eval = GetProcAddress(lib, "flow_bridge_vm_eval");
    const p_eval_bc = GetProcAddress(lib, "flow_bridge_vm_eval_bytecode");
    const p_run = GetProcAddress(lib, "flow_bridge_vm_call_run");
    const p_resume = GetProcAddress(lib, "flow_bridge_vm_call_resume");
    const p_int = GetProcAddress(lib, "flow_bridge_vm_interrupted");
    const p_err = GetProcAddress(lib, "flow_bridge_vm_last_error");
    const p_validate = GetProcAddress(lib, "flow_bridge_validate_script");
    const p_hook = GetProcAddress(lib, "flow_bridge_vm_call_hook");
    const p_vnew = GetProcAddress(lib, "flow_bridge_validator_new");
    const p_vcheck = GetProcAddress(lib, "flow_bridge_validator_check");
    const p_vcompile = GetProcAddress(lib, "flow_bridge_validator_compile");
    const p_bfree = GetProcAddress(lib, "flow_bridge_bytes_free");
    const p_vfree = GetProcAddress(lib, "flow_bridge_validator_free");
    const p_gc = GetProcAddress(lib, "flow_bridge_vm_run_gc");
    if (p_abi == 0 or p_new == 0 or p_free == 0 or p_reset == 0 or p_eval == 0 or
        p_eval_bc == 0 or p_run == 0 or p_resume == 0 or p_int == 0 or p_err == 0 or
        p_validate == 0 or p_hook == 0 or p_vnew == 0 or p_vcheck == 0 or
        p_vcompile == 0 or p_bfree == 0 or p_vfree == 0) return null;
    const api = Api{
        .abi_version = bindFn(FnAbiVersion, p_abi),
        .vm_new = bindFn(FnVmNew, p_new),
        .vm_free = bindFn(FnVmFree, p_free),
        .vm_reset_deadline = bindFn(FnVmResetDeadline, p_reset),
        .vm_eval = bindFn(FnVmEval, p_eval),
        .vm_eval_bytecode = bindFn(FnVmEvalBytecode, p_eval_bc),
        .vm_call_run = bindFn(FnVmCallRun, p_run),
        .vm_call_resume = bindFn(FnVmCallResume, p_resume),
        .vm_interrupted = bindFn(FnVmInterrupted, p_int),
        .vm_last_error = bindFn(FnVmLastError, p_err),
        .validate_script = bindFn(FnValidateScript, p_validate),
        .vm_call_hook = bindFn(FnVmCallHook, p_hook),
        .validator_new = bindFn(FnValidatorNew, p_vnew),
        .validator_check = bindFn(FnValidatorCheck, p_vcheck),
        .validator_compile = bindFn(FnValidatorCompile, p_vcompile),
        .bytes_free = bindFn(FnBytesFree, p_bfree),
        .validator_free = bindFn(FnValidatorFree, p_vfree),
        .vm_run_gc = if (p_gc != 0) bindFn(FnVmRunGc, p_gc) else null,
    };
    if (api.abi_version() != expected_abi_version) return null;
    return api;
}

fn exeDirAlloc(allocator: std.mem.Allocator) ?[]u8 {
    var buf: [1024]u16 = undefined;
    const len = GetModuleFileNameW(null, &buf, buf.len);
    if (len == 0 or len >= buf.len) return null;
    const utf8 = std.unicode.utf16LeToUtf8Alloc(allocator, buf[0..len]) catch return null;
    defer allocator.free(utf8);
    const dir = std.fs.path.dirname(utf8) orelse return null;
    return allocator.dupe(u8, dir) catch null;
}

/// 加载并缓存 flow_quickjs.dll（进程级一次）。
/// 查找顺序：FLOW_QUICKJS_DLL -> exe 同目录 -> zig-out/bin/flow_quickjs.dll -> 当前目录。
pub fn get(allocator: std.mem.Allocator) ?*const Api {
    if (!supported) return null;
    while (spin_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        std.atomic.spinLoopHint();
    }
    defer spin_lock.store(0, .release);

    if (cached_api) |*a| return a;
    if (load_failed) return null;

    if (env.getAlloc(allocator, "FLOW_QUICKJS_DLL")) |p| {
        defer allocator.free(p);
        if (tryLoad(allocator, p)) |api| {
            cached_api = api;
            return &cached_api.?;
        }
    }
    if (exeDirAlloc(allocator)) |dir| {
        defer allocator.free(dir);
        if (std.fs.path.join(allocator, &.{ dir, "flow_quickjs.dll" })) |joined| {
            defer allocator.free(joined);
            if (tryLoad(allocator, joined)) |api| {
                cached_api = api;
                return &cached_api.?;
            }
        } else |_| {}
    }
    if (tryLoad(allocator, "zig-out/bin/flow_quickjs.dll")) |api| {
        cached_api = api;
        return &cached_api.?;
    }
    if (tryLoad(allocator, "flow_quickjs.dll")) |api| {
        cached_api = api;
        return &cached_api.?;
    }
    load_failed = true;
    return null;
}
