//! Flow 任务运行器：执行已校验的脚本快照，创建隔离 QuickJS VM，运行 run(ctx) 或 resume(ctx, state)。

const std = @import("std");
const core = @import("../engine/context.zig");
const vm_mod = @import("vm.zig");

pub fn isValidFlowId(id: []const u8) bool {
    if (id.len == 0 or id.len > 64) return false;
    for (id) |ch| {
        const ok = (ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z') or
            (ch >= '0' and ch <= '9') or ch == '_' or ch == '-';
        if (!ok) return false;
    }
    return true;
}

fn invokeHookAdapter(ptr: *anyopaque, hook_name: []const u8, args_json: []const u8, out_buf: []u8) core.FlowHookResult {
    const vm: *vm_mod.Vm = @ptrCast(@alignCast(ptr));
    vm.callHook(hook_name, args_json, out_buf) catch |err| switch (err) {
        error.HookNotFound => return .not_present,
        else => {
            const detail = if (vm.lastError().len > 0) vm.lastError() else @errorName(err);
            var buf: [2048]u8 = undefined;
            const m = std.fmt.bufPrint(&buf, "流程 hook {s} 调用失败: {s}", .{ hook_name, detail }) catch "流程 hook 调用失败";
            vm.ctx.log("error", m);
            return .failed;
        },
    };
    return .ok;
}

pub const RunStatus = enum { done, failed, reload };

pub const RunResult = struct {
    status: RunStatus,
    /// status == .reload 时由调用方释放：checkpoint 序列化状态。
    state: ?[]u8 = null,
};

/// 执行一份流程快照（源码来自 FlowRegistry，运行中不受 reload 影响）。
/// resume_state 非空时调用 export resume(ctx, state)（热重载迁移恢复）。
/// 成功/失败/取消现场已写入任务日志；reload 时返回状态供 Engine 加载新版本继续。
pub fn runScript(
    allocator: std.mem.Allocator,
    io: std.Io,
    ctx: *core.Context,
    run_id: u64,
    flow_label: []const u8,
    source: []const u8,
    bytecode: ?[]const u8,
    source_path: []const u8,
    limits: vm_mod.Limits,
    allowed_templates: []const []const u8,
    allowed_native_tasks: []const []const u8,
    allowed_data: []const []const u8,
    allowed_ocr: bool,
    options_json: []const u8,
    resume_state: ?[]const u8,
    reload_check: ?vm_mod.ReloadCheckFn,
    reload_ptr: ?*anyopaque,
) RunResult {
    var vm: vm_mod.Vm = undefined;
    vm.init(
        allocator,
        io,
        ctx,
        run_id,
        limits,
        allowed_templates,
        allowed_native_tasks,
        allowed_data,
        allowed_ocr,
        options_json,
        reload_check,
        reload_ptr,
    ) catch |err| {
        var buf: [220]u8 = undefined;
        const m = std.fmt.bufPrint(&buf, "流程 VM 初始化失败: {s}（检查 flow_quickjs.dll 是否存在且 ABI 匹配）", .{@errorName(err)}) catch "流程 VM 初始化失败";
        ctx.log("error", m);
        return .{ .status = .failed };
    };
    defer vm.deinit();
    // 原生循环（runNative 内部）可在安全点反向调用本 VM 的命名 hooks。
    ctx.deps.flow_hook_fn = invokeHookAdapter;
    ctx.deps.flow_hook_ptr = &vm;
    defer {
        ctx.deps.flow_hook_fn = null;
        ctx.deps.flow_hook_ptr = null;
    }

    if (resume_state) |state| {
        // 新版本仍必须先加载自身脚本（顶层函数/辅助定义），再由 resume 恢复状态。
        evalSnapshot(&vm, bytecode, source, source_path) catch {
            logEvalFailure(&vm, ctx, limits.run_timeout_ms);
            return .{ .status = .failed };
        };
        vm.callResume(state) catch |err| {
            if (err == error.ReloadRequested) {
                return .{ .status = .reload, .state = vm.takeCheckpointState() };
            }
            if (vm.interruptReason() == .cancelled) {
                ctx.log("warn", "流程已取消");
            } else if (vm.interruptReason() == .timeout) {
                logTimeout(ctx, limits.run_timeout_ms);
            } else if (err == error.MissingResumeFunction) {
                var buf: [512]u8 = undefined;
                const m = std.fmt.bufPrint(&buf, "热重载迁移失败: {s}", .{vm.lastError()}) catch "热重载迁移失败: 新版本缺少 resume(ctx, state)";
                ctx.log("error", m);
            } else {
                var buf: [2200]u8 = undefined;
                const m = std.fmt.bufPrint(&buf, "流程恢复失败（新版本 resume 出错）: {s}", .{vm.lastError()}) catch "流程恢复失败";
                ctx.log("error", m);
            }
            return .{ .status = .failed };
        };
    } else {
        evalSnapshot(&vm, bytecode, source, source_path) catch {
            logEvalFailure(&vm, ctx, limits.run_timeout_ms);
            return .{ .status = .failed };
        };
        vm.callRun() catch |err| {
            if (err == error.ReloadRequested) {
                return .{ .status = .reload, .state = vm.takeCheckpointState() };
            }
            if (vm.interruptReason() == .cancelled) {
                ctx.log("warn", "流程已取消");
            } else if (vm.interruptReason() == .timeout) {
                logTimeout(ctx, limits.run_timeout_ms);
            } else if (err == error.MissingRunFunction) {
                ctx.log("error", vm.lastError());
            } else {
                var buf: [2200]u8 = undefined;
                const m = std.fmt.bufPrint(&buf, "流程执行失败: {s}", .{vm.lastError()}) catch "流程执行失败";
                ctx.log("error", m);
            }
            return .{ .status = .failed };
        };
    }

    var msg_buf: [192]u8 = undefined;
    if (std.fmt.bufPrint(&msg_buf, "流程 {s} 执行完成", .{flow_label})) |m| {
        ctx.log("info", m);
    } else |_| {}
    return .{ .status = .done };
}

fn evalSnapshot(vm: *vm_mod.Vm, bytecode: ?[]const u8, source: []const u8, source_path: []const u8) !void {
    if (bytecode) |bc| return vm.evalBytecode(bc);
    return vm.eval(source, source_path);
}

fn logEvalFailure(vm: *const vm_mod.Vm, ctx: *core.Context, max_run_ms: u64) void {
    if (vm.interruptReason() == .cancelled) {
        ctx.log("warn", "流程已取消");
    } else if (vm.interruptReason() == .timeout) {
        logTimeout(ctx, max_run_ms);
    } else {
        var buf: [2200]u8 = undefined;
        const m = std.fmt.bufPrint(&buf, "流程脚本错误: {s}", .{vm.lastError()}) catch "流程脚本错误";
        ctx.log("error", m);
    }
}

fn logTimeout(ctx: *core.Context, max_run_ms: u64) void {
    var buf: [128]u8 = undefined;
    const m = std.fmt.bufPrint(&buf, "流程执行超时（max_run_ms={d}）", .{max_run_ms}) catch "流程执行超时";
    ctx.log("error", m);
}
