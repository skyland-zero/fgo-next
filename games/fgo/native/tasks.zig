//! FGO 任务运行器（从 engine.zig 抽离的 FGO 专属 dispatch / 选项解析 / 游戏任务循环）。
//!
//! 通用引擎只负责任务生命周期、线程与状态；这里在启动时注册任务元数据与 runner，
//! 并负责把 HTTP/MCP/UI 传入的原始 opts JSON 解析为 FarmOptions。

const std = @import("std");
const fgo = @import("fgo_next");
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
}

pub fn reloadStrategies(
    allocator: std.mem.Allocator,
    io: std.Io,
    custom_path: []const u8,
    templates_dir: []const u8,
) anyerror!fgo.task_registry.StrategyReload {
    var loaded = try core.strategy_runtime.loadFresh(allocator, io, custom_path, templates_dir);
    const n = loaded.count();
    loaded.deinit();
    const extra = try std.fmt.allocPrint(allocator, "{{\"interlude_strategies\":{d},\"quest_strategies\":{d},\"strategies\":{d}}}", .{ n, n, n });
    return .{ .count = n, .extra_json = extra };
}

fn runnerFor(id: []const u8) ?TaskRunFn {
    if (std.mem.eql(u8, id, "farm")) return runFarm;
    if (std.mem.eql(u8, id, "interlude")) return runInterlude;
    if (std.mem.eql(u8, id, "screenshot")) return runScreenshot;
    if (std.mem.eql(u8, id, "close-game")) return runCloseGame;
    return null;
}

fn progressSet(ptr: *anyopaque, stage: []const u8, turn_count: i64) void {
    const eng: *fgo.engine.Engine = @ptrCast(@alignCast(ptr));
    eng.setTaskProgress(stage, turn_count);
}

fn progressFor(eng: *fgo.engine.Engine) core.task_farm.Progress {
    return .{ .ptr = @ptrCast(eng), .set = progressSet };
}

fn engOf(ptr: *anyopaque) *fgo.engine.Engine {
    return @ptrCast(@alignCast(ptr));
}

fn parseFailure(eng: *fgo.engine.Engine, task_id: []const u8) void {
    var buf: [160]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "{s}: 任务参数不是合法 JSON 对象", .{task_id}) catch "任务参数不是合法 JSON 对象";
    eng.publishLog("error", msg);
}

// ------------------------------------------------------------ 选项解析

fn valInt(v: std.json.Value, fallback: i64) i64 {
    return switch (v) {
        .integer => |n| n,
        .float => |f| @intFromFloat(f),
        .string => |s| std.fmt.parseInt(i64, s, 10) catch fallback,
        else => fallback,
    };
}

fn valBool(v: std.json.Value, fallback: bool) bool {
    return switch (v) {
        .bool => |b| b,
        .string => |s| if (std.mem.eql(u8, s, "true") or std.mem.eql(u8, s, "1") or std.mem.eql(u8, s, "yes")) true else if (std.mem.eql(u8, s, "false") or std.mem.eql(u8, s, "0") or std.mem.eql(u8, s, "no")) false else fallback,
        .integer => |n| n != 0,
        else => fallback,
    };
}

fn valString(v: std.json.Value, fallback: []const u8) []const u8 {
    return if (v == .string) v.string else fallback;
}

fn oHas(o: *const Map, key: []const u8) bool {
    return o.get(key) != null;
}

fn oInt(o: *const Map, key: []const u8, fallback: i64) i64 {
    return if (o.get(key)) |v| valInt(v, fallback) else fallback;
}

fn oBool(o: *const Map, key: []const u8, fallback: bool) bool {
    return if (o.get(key)) |v| valBool(v, fallback) else fallback;
}

fn oStr(o: *const Map, key: []const u8, fallback: []const u8) []const u8 {
    return if (o.get(key)) |v| valString(v, fallback) else fallback;
}

pub fn parseFarmOptions(arena: std.mem.Allocator, opts_json: []const u8) !core.task_farm.FarmOptions {
    const text = if (std.mem.trim(u8, opts_json, " \t\r\n").len == 0) "{}" else opts_json;
    const parsed = std.json.parseFromSlice(std.json.Value, arena, text, .{}) catch return error.InvalidTaskOptions;
    if (parsed.value != .object) return error.InvalidTaskOptions;
    var obj = parsed.value.object;
    if (obj.get("opts")) |ov| {
        if (ov == .object) obj = ov.object;
    }
    const o = &obj;
    return .{
        .times = oInt(o, "times", 1),
        .max_turn = oInt(o, "max_turn", 40),
        .settle_ms = oInt(o, "settle_ms", 60000),
        .quest = oStr(o, "quest", ""),
        .quest_title = oStr(o, "quest_title", ""),
        .chapter = oStr(o, "chapter", ""),
        .team = oInt(o, "team", 0),
        .strategy = oStr(o, "strategy", "auto"),
        .battle_profile = oStr(o, "battle_profile", "fast"),
        .support_json = oStr(o, "support", ""),
        .support_template = oStr(o, "support_template", ""),
        .skills_json = oStr(o, "skills", ""),
        .plan_file = oStr(o, "plan", ""),
        .preset = oStr(o, "preset", ""),
        .apples = oInt(o, "apples", 0),
        .apple_kind = oInt(o, "apple_kind", 0),
        .auto_formation = oBool(o, "auto_formation", false),
        .formation_mode = if (oHas(o, "formation_mode")) oStr(o, "formation_mode", "") else "smart",
        .formation_id = if (oHas(o, "formation_id")) oStr(o, "formation_id", "") else "1",
        .formation_fallback_auto = oBool(o, "formation_fallback_auto", false),
        .formation_fallback_builtin = oBool(o, "formation_fallback_builtin", false),
        .config = oStr(o, "config", ""),
        .timeout_ms = oInt(o, "timeout_ms", 90000),
        .max_challenges = oInt(o, "max_challenges", 10),
        .skip_story = oBool(o, "skip_story", true),
        .auto_handle_restrictions = oBool(o, "auto_handle_restrictions", true),
    };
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

// ------------------------------------------------------------ 游戏任务循环

fn runFarm(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    core.task_farm.run(ctx, opts, progressFor(eng));
}

fn runInterlude(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    if (!core.task_interlude.run(ctx, opts, progressFor(eng))) {
        eng.publishLog("error", "自动幕间副本未完成（见上条日志，现场已保留）");
    }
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
