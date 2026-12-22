//! FGO 任务运行器：注册原生薄能力（preview/close-game/screenshot）并扫描
//! `<game_dir>/<task>/dist/<task>.json` 注册全部 Lua 任务；通用引擎只负责任务生命周期、
//! 线程与状态，具体游戏编排在 Lua 任务中完成。

const std = @import("std");
const fgo = @import("neo_fgo");
const core = @import("../core/root.zig");
const task_defs = @import("task_defs.zig");

const Map = std.json.ObjectMap;
const TaskRunFn = *const fn (engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void;

pub fn register(host: *fgo.GameHost) void {
    for (task_defs.defs) |d| {
        host.registerTask(.{
            .def = d.def,
            .phase = d.phase,
            .run = runnerFor(d.def.id),
        });
    }
    host.setStrategyLoader(reloadStrategies);
    registerLuaTasks(host);
}

/// 扫描 `<game_dir>/<task>/dist/<task>.json` 注册 Lua 任务（meta.lua 构建产物）。
fn registerLuaTasks(host: *fgo.GameHost) void {
    const root = host.luaTasksDir();
    if (root.len == 0) return;
    const defs = core.lua_engine.scanTaskDefs(host.allocator(), host.io(), root) catch return;
    for (defs) |def| {
        host.registerTask(.{
            .def = def,
            .phase = if (def.phase.len > 0) def.phase else "Lua",
            .run = runLuaTask,
        });
    }
}

fn runLuaTask(engine_ptr: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine_ptr);
    const outcome = core.lua_engine.runTask(ctx, eng.luaTasksDir(), task_id, opts_json);
    switch (outcome) {
        .done, .cancelled => {},
        .failed, .fault => {
            var buf: [160]u8 = undefined;
            const msg = std.fmt.bufPrint(&buf, "Lua 任务未完成: {s}（{s}）", .{ task_id, @tagName(outcome) }) catch "Lua 任务未完成";
            eng.publishLog("error", msg);
        },
    }
}

pub fn reloadStrategies(
    allocator: std.mem.Allocator,
    io: std.Io,
    custom_path: []const u8,
    templates_dir: []const u8,
) anyerror!fgo.task_registry.StrategyReload {
    _ = io;
    _ = custom_path;
    _ = templates_dir;
    // Lua 战斗策略随 battle/dist/battle.lua 构建并在每场 battle-once 时加载；此处为兼容壳。
    const extra = try allocator.dupe(u8, "{\"lua_strategies\":0,\"interlude_strategies\":0,\"quest_strategies\":0,\"strategies\":0}");
    return .{ .count = 0, .extra_json = extra };
}

fn runnerFor(id: []const u8) ?TaskRunFn {
    if (std.mem.eql(u8, id, "screenshot")) return runScreenshot;
    if (std.mem.eql(u8, id, "close-game")) return runCloseGame;
    return null;
}

fn engOf(ptr: *anyopaque) *fgo.engine.Engine {
    return @ptrCast(@alignCast(ptr));
}

fn parseFailure(eng: *fgo.engine.Engine, task_id: []const u8) void {
    var buf: [160]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "{s}: 任务参数不是合法 JSON 对象", .{task_id}) catch "任务参数不是合法 JSON 对象";
    eng.publishLog("error", msg);
}

fn valString(v: std.json.Value, fallback: []const u8) []const u8 {
    return if (v == .string) v.string else fallback;
}

fn oStr(o: *const Map, key: []const u8, fallback: []const u8) []const u8 {
    return if (o.get(key)) |v| valString(v, fallback) else fallback;
}

fn parseOptString(arena: std.mem.Allocator, opts_json: []const u8, key: []const u8) ![]const u8 {
    const text = if (std.mem.trim(u8, opts_json, " \t\r\n").len == 0) "{}" else opts_json;
    const parsed = std.json.parseFromSlice(std.json.Value, arena, text, .{}) catch return error.InvalidTaskOptions;
    if (parsed.value != .object) return error.InvalidTaskOptions;
    var obj = parsed.value.object;
    if (obj.get("opts")) |ov| {
        if (ov == .object) obj = ov.object;
    }
    return oStr(&obj, key, "");
}

fn runScreenshot(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const out_dir = parseOptString(arena.allocator(), opts_json, "output") catch {
        parseFailure(eng, task_id);
        return;
    };
    const path = core.task_misc.run(ctx, out_dir) catch |err| {
        var buf: [96]u8 = undefined;
        const m = std.fmt.bufPrint(&buf, "截图任务失败: {s}", .{@errorName(err)}) catch "截图任务失败";
        eng.publishLog("error", m);
        return;
    };
    defer eng.allocator.free(path);
}

fn runCloseGame(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const raw_pkg = parseOptString(arena.allocator(), opts_json, "pkg") catch {
        parseFailure(eng, task_id);
        return;
    };
    const package = if (raw_pkg.len > 0) raw_pkg else "com.bilibili.fatego";
    ctx.stopApp(package) catch |err| {
        var buf: [96]u8 = undefined;
        const m = std.fmt.bufPrint(&buf, "关闭游戏失败: {s}", .{@errorName(err)}) catch "关闭游戏失败";
        eng.publishLog("error", m);
        return;
    };
    if (std.fmt.allocPrint(eng.allocator, "已请求关闭游戏 {s}", .{package})) |m| {
        defer eng.allocator.free(m);
        eng.publishLog("info", m);
    } else |_| {}
}
