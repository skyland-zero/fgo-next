//! 通用 LuaJIT 脚本 VM 封装（flow_lua.dll，零拷贝 lane 桥接）。
//!
//! 这是游戏无关层：不认识任何 FGO 字段或动作；schema/常量/动作语义由游戏包
//! 在宿主侧生成并填充/解析 lane。脚本入口约定：
//! - `eval/reload` 执行一个模块 chunk，必须返回函数或表（表入口默认 `decide`）。
//! - 入口函数无参数、读全局 cdata 指针 `S_I/S_F/S_B`，动作写入 `A_I/A_F`
//!   并把动作数写入 `A_N[0]`（宿主在每次 call 前清零）。
//! - `STATE` 表跨热重载保留；模块顶层局部变量随新版本替换。
//! - 超时/取消由 DLL 内置看门狗 + LuaJIT CHECKHOOK 中断，错误状态见 `lib.status`。

const std = @import("std");
const lib = @import("lua_lib.zig");

pub const Host = lib.Host;
pub const LanesView = lib.LanesView;
pub const Status = lib.status;
pub const Interrupt = lib.Interrupt;

pub const Limits = struct {
    /// LuaJIT state 堆内存上限（含库/字节码/表）；超限返回 OOM。
    memory_bytes: u64 = 16 * 1024 * 1024,
    /// 单次 eval/reload/call 墙钟上限（毫秒）；0 表示仅依赖协作式取消。
    run_timeout_ms: u64 = 60_000,
};

pub const InitError = error{
    LuaDllUnavailable,
    LuaVmInitFailed,
};

pub const Vm = struct {
    api: *const lib.Api,
    handle: *lib.FlowVm,
    limits: Limits,

    /// 创建独立 LuaJIT state（任务线程独占，不跨线程共享）。
    pub fn init(allocator: std.mem.Allocator, host: *const Host, limits: Limits) InitError!Vm {
        return initWithOptions(allocator, host, limits, "");
    }

    /// 带受信任 bootstrap 源码（沙箱建立前执行，由宿主生成 H/Act/Svc 等表）。
    pub fn initWithOptions(allocator: std.mem.Allocator, host: *const Host, limits: Limits, options: []const u8) InitError!Vm {
        const api = lib.get(allocator) orelse return error.LuaDllUnavailable;
        const opt_ptr: ?[*]const u8 = if (options.len > 0) options.ptr else null;
        const handle = api.vm_new(host, limits.memory_bytes, limits.run_timeout_ms, opt_ptr, options.len) orelse
            return error.LuaVmInitFailed;
        return .{ .api = api, .handle = handle, .limits = limits };
    }

    pub fn deinit(self: *Vm) void {
        self.api.vm_free(self.handle);
        self.handle = undefined;
    }

    /// 绑定零拷贝 lane 视图（只保存指针；宿主保证缓冲区在生命周期内有效）。
    /// 返回 `Status.ok` 或负状态码。
    pub fn bind(self: *Vm, lanes: *const LanesView) c_int {
        return self.api.vm_bind(self.handle, lanes);
    }

    /// 首次加载模块（编译并执行，返回函数或表）。
    pub fn eval(self: *Vm, src: []const u8, chunk_name: [:0]const u8) c_int {
        return self.api.vm_eval(self.handle, src.ptr, src.len, chunk_name.ptr);
    }

    /// 同 VM 热重载：编译/执行失败时保留旧模块与 `STATE`，成功后原子换入口。
    pub fn reload(self: *Vm, src: []const u8, chunk_name: [:0]const u8) c_int {
        return self.api.vm_reload(self.handle, src.ptr, src.len, chunk_name.ptr);
    }

    /// 调用模块入口（无参数）。`entry` 为空时默认 `decide`；模块为函数时忽略入口名。
    /// 动作数写入绑定视图的 `out_count`（宿主在 call 前清零，桥接层再次清零）。
    pub fn call(self: *Vm, entry: []const u8) c_int {
        const ptr: ?[*]const u8 = if (entry.len == 0) null else entry.ptr;
        return self.api.vm_call(self.handle, ptr, entry.len);
    }

    /// 带一个字符串参数的入口调用（通常用于 `start(cfg_json)`；返回值写入 lanes.out_ret）。
    pub fn callStr(self: *Vm, entry: []const u8, arg: []const u8) c_int {
        const ptr: ?[*]const u8 = if (entry.len == 0) null else entry.ptr;
        const aptr: ?[*]const u8 = if (arg.len == 0) null else arg.ptr;
        return self.api.vm_call_str(self.handle, ptr, entry.len, aptr, arg.len);
    }

    pub fn callDefault(self: *Vm) c_int {
        return self.api.vm_call(self.handle, null, 0);
    }

    /// 重新开始单次执行超时计时（宿主可在安全点延长期限）。
    pub fn resetDeadline(self: *Vm) void {
        self.api.vm_reset_deadline(self.handle);
    }

    /// 从任意线程请求取消当前/下一次调用（看门狗异步中断 JIT trace）。
    pub fn cancel(self: *Vm) void {
        _ = self.api.vm_cancel(self.handle);
    }

    pub fn interrupted(self: *const Vm) Interrupt {
        return switch (self.api.vm_interrupted(self.handle)) {
            1 => .cancelled,
            2 => .timeout,
            else => .none,
        };
    }

    pub fn lastError(self: *const Vm) []const u8 {
        return std.mem.span(self.api.vm_last_error(self.handle));
    }

    pub fn memoryUsed(self: *const Vm) u64 {
        return self.api.vm_memory_used(self.handle);
    }
};

/// 只编译校验（独立临时 Lua state，无副作用）。`err_buf` 写入编译错误详情。
pub fn validate(
    allocator: std.mem.Allocator,
    src: []const u8,
    chunk_name: [:0]const u8,
    err_buf: []u8,
) c_int {
    const api = lib.get(allocator) orelse return lib.status.invalid;
    const err_ptr: ?[*]u8 = if (err_buf.len > 0) err_buf.ptr else null;
    return api.validate(src.ptr, src.len, chunk_name.ptr, err_ptr, err_buf.len);
}
