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
    if (std.mem.eql(u8, id, "story-push")) return runStoryPush;
    if (std.mem.eql(u8, id, "free-quest")) return runFreeQuest;
    if (std.mem.eql(u8, id, "map-nav")) return runMapNav;
    if (std.mem.eql(u8, id, "mail")) return runMail;
    if (std.mem.eql(u8, id, "lottery")) return runLottery;
    if (std.mem.eql(u8, id, "infinity-pool")) return runInfinityPool;
    if (std.mem.eql(u8, id, "inventory-scan")) return runInventoryScan;
    if (std.mem.eql(u8, id, "roster-scan")) return runRosterScan;
    if (std.mem.eql(u8, id, "enhance")) return runEnhance;
    if (std.mem.eql(u8, id, "skill-up")) return runSkillUp;
    if (std.mem.eql(u8, id, "append-skill")) return runAppendSkill;
    if (std.mem.eql(u8, id, "bond-fill")) return runBondFill;
    if (std.mem.eql(u8, id, "formation-import")) return runFormationImport;
    if (std.mem.eql(u8, id, "daily")) return runDaily;
    if (std.mem.eql(u8, id, "login")) return runLogin;
    if (std.mem.eql(u8, id, "daily-fp") or
        std.mem.eql(u8, id, "daily-story") or
        std.mem.eql(u8, id, "daily-permanent") or
        std.mem.eql(u8, id, "fp") or
        std.mem.eql(u8, id, "talisman")) return runDailyTask;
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
    const mode_s = oStr(o, "mode", "");
    const mail_mode_s = oStr(o, "mail_mode", "");
    const eff_mail_mode = if (mail_mode_s.len > 0) mail_mode_s else mode_s;
    const servant_id = oStr(o, "servant_id", "");
    const servant_mode_s = oStr(o, "servant_mode", "");
    const enhance_servant_mode: core.task_farm.ServantMode = if (servant_mode_s.len == 0)
        (if (servant_id.len > 0) .all else .current)
    else if (std.mem.eql(u8, servant_mode_s, "current"))
        .current
    else if (std.mem.eql(u8, servant_mode_s, "all"))
        .all
    else
        .link;
    const slot_mode: core.task_farm.SlotMode = if (std.mem.eql(u8, mode_s, "custom")) .custom else .all;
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
        .output = oStr(o, "output", ""),
        .pkg = oStr(o, "pkg", ""),
        .config = oStr(o, "config", ""),
        .steps = oStr(o, "steps", ""),
        .paid_story = if (oHas(o, "paid_story")) oBool(o, "paid_story", false) else oBool(o, "paid", false),
        .battle_times = oInt(o, "battle_times", 0),
        .timeout_ms = oInt(o, "timeout_ms", 90000),
        .max_challenges = oInt(o, "max_challenges", 10),
        .skip_story = oBool(o, "skip_story", true),
        .auto_handle_restrictions = oBool(o, "auto_handle_restrictions", true),
        .mail_all = std.mem.eql(u8, eff_mail_mode, "all"),
        .mail_max_stack = oInt(o, "max_stack", 10),
        .mail_max_select = oInt(o, "max_select", 99),
        .mail_star3 = oBool(o, "star3", true),
        .mail_star4 = oBool(o, "star4", true),
        .mail_star5 = oBool(o, "star5", true),
        .mail_scrolls_per_batch = oInt(o, "scrolls_per_batch", 10),
        .mail_max_batches = oInt(o, "max_batches", 20),
        .lottery_max_taps = oInt(o, "max_taps", 20000),
        .infinity_max_rounds = oInt(o, "max_rounds", 0),
        .inventory_max_pages = oInt(o, "max_pages", 400),
        .inventory_scope = if (oHas(o, "scope")) oStr(o, "scope", "both") else "both",
        .inventory_equip_filter = if (oHas(o, "equip_filter")) oStr(o, "equip_filter", "all") else "all",
        .enhance_servant_id = servant_id,
        .enhance_target_level = oInt(o, "target_level", 0),
        .enhance_max_rounds = oInt(o, "max_upgrades", 120),
        .enhance_unlock_skills = oBool(o, "unlock_skills", false),
        .enhance_servant_mode = enhance_servant_mode,
        .enhance_exp_bonus = oBool(o, "exp_bonus", false),
        .enhance_tidy_giftbox = oBool(o, "tidy_giftbox", false),
        .enhance_stop_at_cap = oBool(o, "stop_at_cap", false),
        .enhance_material_mode = if (std.mem.eql(u8, oStr(o, "material_mode", ""), "manual")) .manual else .auto,
        .enhance_use_star1 = oBool(o, "use_star1", false),
        .enhance_use_star2 = oBool(o, "use_star2", false),
        .enhance_use_star3 = oBool(o, "use_star3", true),
        .enhance_use_star4 = oBool(o, "use_star4", true),
        .enhance_use_star5 = oBool(o, "use_star5", true),
        .enhance_include_fou = oBool(o, "include_fou", false),
        .skill_mode = slot_mode,
        .append_mode = slot_mode,
        .skill_targets = .{
            oInt(o, "skill1_level", 10),
            oInt(o, "skill2_level", 10),
            oInt(o, "skill3_level", 10),
        },
        .append_targets = .{
            oInt(o, "append1_level", 10),
            oInt(o, "append2_level", 10),
            oInt(o, "append3_level", 10),
            oInt(o, "append4_level", 10),
            oInt(o, "append5_level", 10),
        },
        .enhance_check_only = oBool(o, "check_only", false),
        .bond_fill_replace_existing = oBool(o, "replace_existing", false),
        .bond_fill_max_fills = oInt(o, "max_fills", 5),
    };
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

fn runStory(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8, mode: core.task_story.Mode) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    if (!core.task_story.run(ctx, opts, progressFor(eng), mode)) {
        eng.publishLog("error", "剧情推进未完成（已 fail-closed 保留现场）");
    }
}

fn runStoryPush(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    runStory(engine, ctx, task_id, opts_json, .story_push);
}

fn runFreeQuest(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    runStory(engine, ctx, task_id, opts_json, .free_quest);
}

fn runMapNav(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    if (!core.navigate.run(ctx, .{ .chapter = opts.chapter, .quest = opts.quest })) {
        eng.publishLog("error", "地图导航未完成（未知界面已保持现场）");
    }
}

fn runMail(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    if (!core.task_mail.run(ctx, opts, progressFor(eng))) {
        eng.publishLog("error", "整理礼物盒未完成（见上条日志，现场已保留）");
    }
}

fn runLottery(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    if (!core.task_lottery.run(ctx, opts, progressFor(eng))) {
        eng.publishLog("error", "搓丸子未完成（见上条日志，现场已保留）");
    }
}

fn runInfinityPool(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    if (!core.task_infinity_pool.run(ctx, opts, progressFor(eng))) {
        eng.publishLog("error", "无限池未完成（见上条日志，现场已保留）");
    }
}

fn runInventoryScan(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    if (!core.task_scan.run(ctx, opts, progressFor(eng))) {
        eng.publishLog("error", "构建从者库未完成（见上条日志）");
    }
}

fn runRosterScan(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    if (!core.task_scan.runRoster(ctx, opts, progressFor(eng))) {
        eng.publishLog("error", "构建从者库未完成（见上条日志）");
    }
}

fn runEnhanceMode(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8, mode: core.task_enhance.Mode) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    if (!core.task_enhance.run(ctx, opts, progressFor(eng), mode)) {
        eng.publishLog("error", "强化任务未完成（见上条日志，现场已保留）");
    }
}

fn runEnhance(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    runEnhanceMode(engine, ctx, task_id, opts_json, .enhance);
}

fn runSkillUp(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    runEnhanceMode(engine, ctx, task_id, opts_json, .skill_up);
}

fn runAppendSkill(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    runEnhanceMode(engine, ctx, task_id, opts_json, .append_skill);
}

fn runBondFill(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    if (!core.task_bond_fill.run(ctx, opts, progressFor(eng))) {
        eng.publishLog("error", "自动补齐礼装未完成（未提交的羁绊礼装已放弃）");
    }
}

fn runFormationImport(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    _ = task_id;
    _ = opts_json;
    const eng = engOf(engine);
    var cfg = core.formations.Config.initDefault();
    if (!core.formation_ui.importFromGame(ctx, &cfg)) {
        eng.publishLog("error", "读取游戏编队失败（未覆盖本地编队配置，详见日志）");
        return;
    }
    core.formations.saveConfig(eng.allocator, eng.io, null, &cfg) catch |err| {
        const m = std.fmt.allocPrint(eng.allocator, "保存编队配置失败: {s}", .{@errorName(err)}) catch "保存编队配置失败";
        defer eng.allocator.free(m);
        eng.publishLog("error", m);
        return;
    };
    eng.publishLog("info", "游戏内编队已读取并保存到本地编队配置");
}

fn runDaily(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    const ok = core.task_daily.runDaily(ctx, .{
        .config_path = opts.config,
        .steps = opts.steps,
        .paid_story = opts.paid_story,
        .battle_times = opts.battle_times,
        .max_turn = opts.max_turn,
        .pkg = opts.pkg,
        .timeout_ms = opts.timeout_ms,
        .formation_mode = opts.formation_mode,
        .formation_id = opts.formation_id,
        .formation_fallback_auto = opts.formation_fallback_auto,
        .formation_fallback_builtin = opts.formation_fallback_builtin,
    });
    if (!ok) eng.publishLog("error", "一键日常失败（见上条日志）");
}

fn runDailyTask(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    _ = opts_json;
    const eng = engOf(engine);
    const ok = if (std.mem.eql(u8, task_id, "daily-fp"))
        core.task_daily.runDailyFp(ctx)
    else if (std.mem.eql(u8, task_id, "daily-story"))
        core.task_daily.runDailyStory(ctx)
    else if (std.mem.eql(u8, task_id, "daily-permanent"))
        core.task_daily.runDailyPermanent(ctx)
    else if (std.mem.eql(u8, task_id, "fp"))
        core.task_daily.runFp(ctx)
    else
        core.task_daily.runTalisman(ctx);
    if (!ok) eng.publishLog("error", "日常任务未完成（见上条日志）");
}

fn runLogin(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    if (!core.task_login.run(ctx, .{ .pkg = opts.pkg, .timeout_ms = opts.timeout_ms })) {
        eng.publishLog("error", "登录未完成（见上条日志）");
    }
}

fn runScreenshot(engine: *anyopaque, ctx: *fgo.context.Context, task_id: []const u8, opts_json: []const u8) void {
    const eng = engOf(engine);
    var arena = std.heap.ArenaAllocator.init(eng.allocator);
    defer arena.deinit();
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    const path = core.task_misc.run(ctx, opts.output) catch |err| {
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
    const opts = parseFarmOptions(arena.allocator(), opts_json) catch {
        parseFailure(eng, task_id);
        return;
    };
    const package = if (opts.pkg.len > 0) opts.pkg else "com.bilibili.fatego";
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
