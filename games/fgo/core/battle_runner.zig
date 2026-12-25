//! Lua 战斗引擎运行器：在独立 LuaJIT VM 中加载 `battle/dist/battle.lua` 并执行 `run_code(args_json)`。
//!
//! 保留 `fgo.battle-once` 的外部契约：从当前战斗画面打完一场，到达结算页立即返回；
//! 返回 1 表示获胜（且未超回合/未中止），否则 0。失败/取消/无产物一律 fail-closed。
//! 同一 runner 也提供只读策略匹配查询（MCP `strategy_match`）。

const std = @import("std");
const fgo = @import("neo_fgo");
const context = fgo.context;
const lua_vm = fgo.flow_lua;
const lua_host = @import("lua_host.zig");

pub const Outcome = enum { won, not_won, cancelled, fault };

pub const runtime = struct {
    pub const memory_bytes: u64 = 32 * 1024 * 1024;
    pub const call_timeout_ms: u64 = 24 * 60 * 60 * 1000;
    pub const max_chunk_bytes: usize = 4 * 1024 * 1024;
};

fn readFileAny(io: std.Io, allocator: std.mem.Allocator, path: []const u8, limit: usize) ![]u8 {
    if (std.Io.Dir.path.isAbsolute(path)) {
        const dir_path = std.Io.Dir.path.dirname(path) orelse return error.FileNotFound;
        const base = std.Io.Dir.path.basename(path);
        var dir = try std.Io.Dir.openDirAbsolute(io, dir_path, .{});
        defer dir.close(io);
        return dir.readFileAlloc(io, base, allocator, .limited(limit));
    }
    return std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(limit));
}

fn logStatus(ctx: *context.Context, what: []const u8, rc: c_int, vm: *const lua_vm.Vm) void {
    switch (rc) {
        lua_vm.Status.timeout => ctx.logf("error", "Lua {s}超时（{d}ms）", .{ what, runtime.call_timeout_ms }),
        lua_vm.Status.cancelled => ctx.logf("info", "Lua {s}已取消", .{what}),
        lua_vm.Status.oom => ctx.logf("error", "Lua {s}内存超限（{d} 字节）", .{ what, runtime.memory_bytes }),
        lua_vm.Status.invalid => ctx.logf("error", "Lua {s}模块无效: {s}", .{ what, vm.lastError() }),
        else => ctx.logf("error", "Lua {s}执行失败: {s}", .{ what, vm.lastError() }),
    }
}

const Session = struct {
    host: *lua_host.Host,
    vm: lua_vm.Vm,
    lanes: lua_vm.LanesView = undefined,
    in_i: [16]i32 = @splat(0),
    in_f: [16]f64 = @splat(0),
    in_b: [1024]u8 = @splat(0),
    out_i: [16]i32 = @splat(0),
    out_f: [16]f64 = @splat(0),
    out_count: i32 = 0,
    out_ret: i32 = 0,
    q_i: [16]i32 = @splat(0),
    q_f: [16]f64 = @splat(0),
    q_b: [1024]u8 = @splat(0),

    fn deinit(self: *Session) void {
        self.vm.deinit();
        self.host.deinit();
    }

    fn bindLanes(self: *Session) bool {
        self.lanes = .{
            .in_i = &self.in_i,
            .in_f = &self.in_f,
            .in_b = &self.in_b,
            .out_i = &self.out_i,
            .out_f = &self.out_f,
            .out_count = &self.out_count,
            .out_ret = &self.out_ret,
            .q_i = &self.q_i,
            .q_f = &self.q_f,
            .q_b = &self.q_b,
            .in_i_cap = self.in_i.len,
            .in_f_cap = self.in_f.len,
            .in_b_cap = self.in_b.len,
            .out_i_cap = self.out_i.len,
            .out_f_cap = self.out_f.len,
            .q_i_cap = self.q_i.len,
            .q_f_cap = self.q_f.len,
            .q_b_cap = self.q_b.len,
        };
        return self.vm.bind(&self.lanes) == lua_vm.Status.ok;
    }
};

/// 创建 Lua 战斗宿主/VM 并加载 battle chunk；任何失败都记录日志并返回 null（fail-closed）。
fn openSession(ctx: *context.Context, lua_root: []const u8, what: []const u8) ?Session {
    if (lua_root.len == 0) {
        ctx.logf("error", "Lua {s}根目录未配置", .{what});
        return null;
    }
    const allocator = ctx.deps.allocator;
    const io = ctx.deps.io;
    const chunk_path = std.fmt.allocPrint(allocator, "{s}/battle/dist/battle.lua", .{lua_root}) catch {
        ctx.logf("error", "Lua {s}路径分配失败", .{what});
        return null;
    };
    defer allocator.free(chunk_path);

    const src = readFileAny(io, allocator, chunk_path, runtime.max_chunk_bytes) catch |err| {
        ctx.logf("error", "Lua {s}脚本读取失败: {s} ({s})", .{ what, chunk_path, @errorName(err) });
        return null;
    };
    defer allocator.free(src);

    const host = lua_host.Host.init(allocator, io, ctx, .{
        .data = &.{},
        .templates = &.{""},
        .native_tasks = &.{},
        .ocr = false,
    }) catch |err| {
        ctx.logf("error", "Lua {s}宿主初始化失败: {s}", .{ what, @errorName(err) });
        return null;
    };

    var lib_host = lua_vm.Host{
        .@"opaque" = @ptrCast(host),
        .cancelled_fn = lua_host.svcCancelled,
        .call_fn = lua_host.hostCall,
    };
    const limits = lua_vm.Limits{
        .memory_bytes = runtime.memory_bytes,
        .run_timeout_ms = runtime.call_timeout_ms,
    };
    var vm = lua_vm.Vm.initWithOptions(allocator, &lib_host, limits, host.bootstrap()) catch |err| {
        ctx.logf("error", "Lua {s} VM 初始化失败: {s}", .{ what, @errorName(err) });
        host.deinit();
        return null;
    };

    const chunk_name = std.fmt.allocPrintSentinel(allocator, "lua_battle_battle", .{}, 0) catch {
        ctx.logf("error", "Lua {s} chunk 名称分配失败", .{what});
        vm.deinit();
        host.deinit();
        return null;
    };
    defer allocator.free(chunk_name);

    if (vm.eval(src, chunk_name) != lua_vm.Status.ok) {
        ctx.logf("error", "Lua {s}脚本加载失败: {s}", .{ what, vm.lastError() });
        vm.deinit();
        host.deinit();
        return null;
    }
    return .{ .host = host, .vm = vm };
}

pub const BattleRunResult = struct {
    outcome: Outcome,
    telemetry_json: ?[]u8 = null,
};

/// 执行单场战斗并可选返回 Lua 战斗引擎经 `__result` 发布的遥测 JSON（调用方负责释放 telemetry_json）。
pub fn runBattleWithTelemetry(
    ctx: *context.Context,
    lua_root: []const u8,
    opts_json: []const u8,
    allocator: ?std.mem.Allocator,
) BattleRunResult {
    var session = openSession(ctx, lua_root, "战斗") orelse return .{ .outcome = .fault };
    defer session.deinit();
    if (!session.bindLanes()) {
        ctx.logf("error", "Lua 战斗 lane 绑定失败: {s}", .{session.vm.lastError()});
        return .{ .outcome = .fault };
    }
    ctx.log("info", "Lua 战斗开始");

    session.out_ret = 0;
    const rc = session.vm.callStr("run_code", opts_json);
    if (rc != lua_vm.Status.ok) {
        if (rc == lua_vm.Status.cancelled or ctx.isCancelled()) {
            ctx.log("info", "Lua 战斗已取消");
            return .{ .outcome = .cancelled };
        }
        logStatus(ctx, "战斗", rc, &session.vm);
        return .{ .outcome = .fault };
    }
    if (ctx.isCancelled()) {
        ctx.log("info", "Lua 战斗已取消");
        return .{ .outcome = .cancelled };
    }
    const won = session.out_ret != 0;
    ctx.logf("info", "Lua 战斗结束: won={}", .{won});
    var tel_copy: ?[]u8 = null;
    if (allocator) |alloc| {
        if (session.host.publishedResult()) |published| {
            tel_copy = alloc.dupe(u8, published) catch null;
        }
    }
    return .{
        .outcome = if (won) .won else .not_won,
        .telemetry_json = tel_copy,
    };
}

/// 执行单场战斗。失败/缺失 battle 产物返回 `.fault`（调用方按失败处理）。
pub fn runBattle(ctx: *context.Context, lua_root: []const u8, opts_json: []const u8) Outcome {
    return runBattleWithTelemetry(ctx, lua_root, opts_json, null).outcome;
}

/// 只读策略匹配查询：执行 `strategy_match_publish(query_json)` 并返回其经 `__result` 发布的 JSON。
pub fn queryStrategyMatch(
    ctx: *context.Context,
    lua_root: []const u8,
    allocator: std.mem.Allocator,
    query_json: []const u8,
) ![]u8 {
    var session = openSession(ctx, lua_root, "策略查询") orelse return error.BattleRunnerUnavailable;
    defer session.deinit();
    if (!session.bindLanes()) {
        ctx.logf("error", "Lua 策略查询 lane 绑定失败: {s}", .{session.vm.lastError()});
        return error.BattleRunnerUnavailable;
    }
    session.out_ret = 0;
    const rc = session.vm.callStr("strategy_match_publish", query_json);
    if (rc != lua_vm.Status.ok) {
        logStatus(ctx, "策略查询", rc, &session.vm);
        return error.BattleRunnerUnavailable;
    }
    if (session.out_ret == 0) return error.BattleRunnerUnavailable;
    const published = session.host.publishedResult() orelse return error.BattleRunnerUnavailable;
    return allocator.dupe(u8, published);
}
