//! flow_lua.dll 动态加载（LoadLibraryExW 模式）。
//!
//! DLL 内是 LuaJIT 2.1（ziglua 从源码编译）+ lua_bridge.c。DLL 缺失/ABI 不匹配
//! 返回 null，由调用方 fail-closed。
//!
//! 协议要点：
//! - 数据面走共享内存 lane（`LanesView` 由宿主分配/填写，lightuserdata 传指针），
//!   Lua 侧通过预绑定 cdata 指针 `S_I/S_F/S_B/A_I/A_F/A_N/Q_I/Q_F/Q_B` 直接读写，
//!   零 JSON、零逐字段建表；动态宿主调用走可扩容 `call_buf`（`-10` 重试）。
//! - 内置 C 原生 JSON 编解码：`host.json_encode` / `host.json_decode` /
//!   `host.json_decode_typed` 与 `json_null` / `json_array_mt` / `json_object_mt`。
//! - 热路径热重载：`vm_reload` 编译并执行新模块，成功后原子替换模块引用与入口
//!   缓存；编译/运行失败保留旧模块。`STATE` 全局表跨重载保留。
//! - 超时/取消：LuaJIT 打开 `LUAJIT_ENABLE_CHECKHOOK`，由独立看门狗线程在超时或
//!   收到 `vm_cancel` 时异步置 hook，让 JIT trace 退回解释器并中断。
//! - 内存上限：`lua_newstate` 自定义 allocator 计数，超限返回 OOM 状态。
//! - 沙箱：脚本只见 base/table/string/math/bit/coroutine、`host` 表、lane 全局、
//!   `text_slice` 与 `STATE`；`require/package/debug/io/os/load/ffi` 等已移除。

const std = @import("std");
const builtin = @import("builtin");
const env = @import("../env.zig");

pub const supported = builtin.os.tag == .windows;

const HANDLE = std.os.windows.HANDLE;

extern "kernel32" fn LoadLibraryExW(lpLibFileName: [*:0]const u16, hFile: ?HANDLE, dwFlags: u32) ?HANDLE;
extern "kernel32" fn GetProcAddress(hModule: HANDLE, lpProcName: [*:0]const u8) usize;
extern "kernel32" fn GetModuleFileNameW(hModule: ?HANDLE, lpFilename: [*]u16, nSize: u32) u32;

const LOAD_WITH_ALTERED_SEARCH_PATH: u32 = 0x0000_0008;
pub const expected_abi_version: u32 = 3;

pub const FlowVm = opaque {};

/// 状态码（与 lua_bridge.c 一致）。
pub const status = struct {
    pub const ok: c_int = 0;
    pub const err: c_int = -1;
    pub const timeout: c_int = -2;
    pub const cancelled: c_int = -3;
    pub const invalid: c_int = -4;
    pub const oom: c_int = -5;
    /// `host.call_fn` 输出缓冲不足；桥接层会自动扩容 `call_buf` 后重试。
    pub const call_too_small: c_int = -10;
};

/// 中断原因（`flow_lua_vm_interrupted` 返回值）。
pub const Interrupt = enum(c_int) {
    none = 0,
    cancelled = 1,
    timeout = 2,
};

/// 宿主回调动表（与 lua_bridge.c 的 FlowLuaHost 布局严格一致，字段顺序不可改）。
/// 任一回调可为 null，桥接层只为非 null 项生成 `host.*` 方法。
pub const Host = extern struct {
    @"opaque": ?*anyopaque = null,
    log_fn: ?*const fn (?*anyopaque, i32, [*]const u8, usize) callconv(.c) void = null,
    sleep_fn: ?*const fn (?*anyopaque, i32) callconv(.c) i32 = null,
    now_ms_fn: ?*const fn (?*anyopaque) callconv(.c) f64 = null,
    cancelled_fn: ?*const fn (?*anyopaque) callconv(.c) i32 = null,
    tap_hit_fn: ?*const fn (?*anyopaque, u64) callconv(.c) i32 = null,
    tap_roi_fn: ?*const fn (?*anyopaque, i32, i32, i32, i32) callconv(.c) i32 = null,
    swipe_fn: ?*const fn (?*anyopaque, f64, f64, f64, f64, i32, i32) callconv(.c) i32 = null,
    call_fn: ?*const fn (?*anyopaque, [*]const u8, usize, [*]const u8, usize, [*]u8, usize, *usize) callconv(.c) i32 = null,
};

/// 零拷贝 lane 视图（与 lua_bridge.c 的 FlowLuaLanesView 布局严格一致）。
/// 宿主拥有所有缓冲区；`vm_bind` 只保存指针，不复制数据，也不分配。
pub const LanesView = extern struct {
    /// 输入 i32 lane（宿主写，脚本读）。
    in_i: ?[*]const i32 = null,
    /// 输入 f64 lane（宿主写，脚本读）。
    in_f: ?[*]const f64 = null,
    /// 输入字节区（如 OCR 文本；宿主写，脚本通过 `text_slice(off, len)` 读）。
    in_b: ?[*]const u8 = null,
    /// 输出 i32 lane（脚本写，宿主读）。
    out_i: ?[*]i32 = null,
    /// 输出 f64 lane（脚本写，宿主读）。
    out_f: ?[*]f64 = null,
    /// 动作计数（宿主每次 call 前清零，脚本写回；=0 表示本 tick 无动作）。
    out_count: ?*i32 = null,
    /// 脚本本次 `call/call_str` 的整数返回值（缺省或非数字时写 0）。
    out_ret: ?*i32 = null,
    /// 通用共享结果区（宿主回调写入、脚本经 `Q_I/Q_F/Q_B` 读取）。
    q_i: ?[*]i32 = null,
    q_f: ?[*]f64 = null,
    q_b: ?[*]u8 = null,
    in_i_cap: u32 = 0,
    in_f_cap: u32 = 0,
    in_b_cap: u32 = 0,
    out_i_cap: u32 = 0,
    out_f_cap: u32 = 0,
    q_i_cap: u32 = 0,
    q_f_cap: u32 = 0,
    q_b_cap: u32 = 0,
};

pub const FnAbiVersion = *const fn () callconv(.c) u32;
pub const FnVmNew = *const fn (*const Host, u64, u64, ?[*]const u8, usize) callconv(.c) ?*FlowVm;
pub const FnVmFree = *const fn (?*FlowVm) callconv(.c) void;
pub const FnVmBind = *const fn (*FlowVm, *const LanesView) callconv(.c) c_int;
pub const FnVmEval = *const fn (*FlowVm, [*]const u8, usize, [*:0]const u8) callconv(.c) c_int;
pub const FnVmReload = *const fn (*FlowVm, [*]const u8, usize, [*:0]const u8) callconv(.c) c_int;
pub const FnVmCall = *const fn (*FlowVm, ?[*]const u8, usize) callconv(.c) c_int;
pub const FnVmCallStr = *const fn (*FlowVm, ?[*]const u8, usize, ?[*]const u8, usize) callconv(.c) c_int;
pub const FnVmResetDeadline = *const fn (*FlowVm) callconv(.c) void;
pub const FnVmCancel = *const fn (*FlowVm) callconv(.c) c_int;
pub const FnVmInterrupted = *const fn (*FlowVm) callconv(.c) c_int;
pub const FnVmLastError = *const fn (*FlowVm) callconv(.c) [*:0]const u8;
pub const FnVmMemoryUsed = *const fn (*FlowVm) callconv(.c) u64;
pub const FnValidate = *const fn (?[*]const u8, usize, [*:0]const u8, ?[*]u8, usize) callconv(.c) c_int;

pub const Api = struct {
    abi_version: FnAbiVersion,
    vm_new: FnVmNew,
    vm_free: FnVmFree,
    vm_bind: FnVmBind,
    vm_eval: FnVmEval,
    vm_reload: FnVmReload,
    vm_call: FnVmCall,
    vm_call_str: FnVmCallStr,
    vm_reset_deadline: FnVmResetDeadline,
    vm_cancel: FnVmCancel,
    vm_interrupted: FnVmInterrupted,
    vm_last_error: FnVmLastError,
    vm_memory_used: FnVmMemoryUsed,
    validate: FnValidate,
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

    const p_abi = GetProcAddress(lib, "flow_lua_abi_version");
    const p_new = GetProcAddress(lib, "flow_lua_vm_new");
    const p_free = GetProcAddress(lib, "flow_lua_vm_free");
    const p_bind = GetProcAddress(lib, "flow_lua_vm_bind");
    const p_eval = GetProcAddress(lib, "flow_lua_vm_eval");
    const p_reload = GetProcAddress(lib, "flow_lua_vm_reload");
    const p_call = GetProcAddress(lib, "flow_lua_vm_call");
    const p_call_str = GetProcAddress(lib, "flow_lua_vm_call_str");
    const p_reset = GetProcAddress(lib, "flow_lua_vm_reset_deadline");
    const p_cancel = GetProcAddress(lib, "flow_lua_vm_cancel");
    const p_int = GetProcAddress(lib, "flow_lua_vm_interrupted");
    const p_err = GetProcAddress(lib, "flow_lua_vm_last_error");
    const p_mem = GetProcAddress(lib, "flow_lua_vm_memory_used");
    const p_validate = GetProcAddress(lib, "flow_lua_validate");
    if (p_abi == 0 or p_new == 0 or p_free == 0 or p_bind == 0 or p_eval == 0 or
        p_reload == 0 or p_call == 0 or p_call_str == 0 or p_reset == 0 or p_cancel == 0 or
        p_int == 0 or p_err == 0 or p_mem == 0 or p_validate == 0)
    {
        return null;
    }

    const api = Api{
        .abi_version = bindFn(FnAbiVersion, p_abi),
        .vm_new = bindFn(FnVmNew, p_new),
        .vm_free = bindFn(FnVmFree, p_free),
        .vm_bind = bindFn(FnVmBind, p_bind),
        .vm_eval = bindFn(FnVmEval, p_eval),
        .vm_reload = bindFn(FnVmReload, p_reload),
        .vm_call = bindFn(FnVmCall, p_call),
        .vm_call_str = bindFn(FnVmCallStr, p_call_str),
        .vm_reset_deadline = bindFn(FnVmResetDeadline, p_reset),
        .vm_cancel = bindFn(FnVmCancel, p_cancel),
        .vm_interrupted = bindFn(FnVmInterrupted, p_int),
        .vm_last_error = bindFn(FnVmLastError, p_err),
        .vm_memory_used = bindFn(FnVmMemoryUsed, p_mem),
        .validate = bindFn(FnValidate, p_validate),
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

/// 加载并缓存 flow_lua.dll（进程级一次）。
/// 查找顺序：FLOW_LUA_DLL -> exe 同目录 -> zig-out/bin/flow_lua.dll -> 当前目录。
pub fn get(allocator: std.mem.Allocator) ?*const Api {
    if (!supported) return null;
    while (spin_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        std.atomic.spinLoopHint();
    }
    defer spin_lock.store(0, .release);

    if (cached_api) |*a| return a;
    if (load_failed) return null;

    if (env.getAlloc(allocator, "FLOW_LUA_DLL")) |p| {
        defer allocator.free(p);
        if (tryLoad(allocator, p)) |api| {
            cached_api = api;
            return &cached_api.?;
        }
    }
    if (exeDirAlloc(allocator)) |dir| {
        defer allocator.free(dir);
        if (std.fs.path.join(allocator, &.{ dir, "flow_lua.dll" })) |joined| {
            defer allocator.free(joined);
            if (tryLoad(allocator, joined)) |api| {
                cached_api = api;
                return &cached_api.?;
            }
        } else |_| {}
    }
    if (tryLoad(allocator, "zig-out/bin/flow_lua.dll")) |api| {
        cached_api = api;
        return &cached_api.?;
    }
    if (tryLoad(allocator, "flow_lua.dll")) |api| {
        cached_api = api;
        return &cached_api.?;
    }
    load_failed = true;
    return null;
}
