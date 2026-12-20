//! 自动刷本（Phase 3 切片 4）：主循环移植 FGO-py `Main` 的编排骨架，
//! 战斗环在 battle.zig。策略映射：auto/smart → Turn 状态感知打法（全自动最优）；
//! classic → ClassicTurn 固定序列（skills JSON 配置）；cards → Classic 空配置（只打牌+宝具）。
//!
//! 点击纪律：内容型选择（助战条目、编队开始）一律模板识别定位后点命中中心，
//! 不写死坐标；固定 UI 按钮（技能/卡牌/攻击/开始任务键）只在屏幕已被模板
//! 确认后走 keys.KEYMAP（与 FGO-py/MaaFgo 的确定性按钮面同义）。
//! 未实现项（关卡导航 quest、plan 文件执行、高级助战筛选、自动编队）只告警一次后
//! 按当前界面路径继续/停机，分别归 Phase 4 与 plan 数据层扩展。

const std = @import("std");
const team_mod = @import("team.zig");
const context = @import("fgo_next").context;
const detect_mod = @import("detect.zig");
const turn = @import("turn.zig");
const battle_mod = @import("battle.zig");
const keys = @import("keys.zig");
const vision = @import("fgo_next").vision;
const plan_mod = @import("plan.zig");
const presets_mod = @import("presets.zig");
const support_mod = @import("support.zig");
const strategy_types = @import("strategy_types.zig");
const strategy_runtime = @import("strategy_runtime.zig");
const formation_mod = @import("formation.zig");
const formation_presets = @import("formation_presets.zig");
const formations_mod = @import("formations.zig");
const quest_list = @import("quest_list.zig");

/// 战斗/关卡核心选项（历史非战斗跨任务字段已随 TS 迁移清理）。
pub const FarmOptions = struct {
    times: i64 = 1, // 0=无限（直到取消/AP 空无苹果）
    max_turn: i64 = 40,
    settle_ms: i64 = 60000,
    quest: []const u8 = "",
    /// 剧情/自由/强化任务自动带入或手工指定的关卡标题（用于匹配特殊攻略，不触发路径导航告警）。
    quest_title: []const u8 = "",
    /// 关卡二级标题（兼容旧 farm preset）。
    chapter: []const u8 = "",
    team: i64 = 0,
    strategy: []const u8 = "auto",
    battle_profile: []const u8 = "fast",
    support_json: []const u8 = "",
    /// 助战定向模板名（空=通用旗标定位首行）。
    support_template: []const u8 = "",
    skills_json: []const u8 = "",
    plan_file: []const u8 = "",
    /// 内置打法预设 id（burst/np-loop/charge/safe 等；与 plan_file 二选一，plan_file 优先）。
    preset: []const u8 = "",
    apples: i64 = 0,
    apple_kind: i64 = 0,
    auto_formation: bool = false,
    /// 新编队设置："":沿用旧 team/当前编队；"specified":指定编队；"auto":自动编队；"smart":攻略智能编队。
    formation_mode: []const u8 = "",
    /// 指定编队槽位号（1..9 字符串）或编队名称对应的 slot 字符串。
    formation_id: []const u8 = "",
    /// 智能编队回退开关：前序编队失败后是否尝试程序自动编队。
    formation_fallback_auto: bool = false,
    /// 智能/自动编队回退开关：前序编队失败后是否使用游戏内置自动编队（第 10 栏）。
    formation_fallback_builtin: bool = false,
    /// 策略包目录（空=默认热加载 games/fgo/strategies/dist）。
    config: []const u8 = "",
    timeout_ms: i64 = 90_000,
    // 幕间任务复用（farm 自身忽略）：完成上限/纯剧情跳过/限制编队自动处理。
    max_challenges: i64 = 10,
    skip_story: bool = true,
    auto_handle_restrictions: bool = true,
};

fn tapTmpl(ctx: *context.Context, name: []const u8, roi: vision.Rect, threshold: f64) bool {
    const hit = ctx.match(name, roi, threshold);
    if (!hit.found) return false;
    keys.tapCenter(ctx, .{ .x = hit.x, .y = hit.y, .w = 1, .h = 1 });
    return true;
}

/// 是否处于胜利结算流程（模板识别，供主循环与导航共同判定）。
pub fn isSettling(ctx: *const context.Context) bool {
    const items = [_]struct { name: []const u8, roi: vision.Rect, th: f64 }{
        .{ .name = "settle/result_title_text", .roi = .{ .x = 500, .y = 20, .w = 300, .h = 100 }, .th = 0.10 },
        .{ .name = "settle/tap_hint_core", .roi = .{ .x = 350, .y = 580, .w = 580, .h = 120 }, .th = 0.10 },
        .{ .name = "settle/loot_title", .roi = .{ .x = 0, .y = 20, .w = 900, .h = 100 }, .th = 0.15 },
        .{ .name = "settle/continue_title", .roi = .{ .x = 200, .y = 60, .w = 900, .h = 120 }, .th = 0.15 },
    };
    for (items) |it| {
        if (ctx.match(it.name, it.roi, it.th).found) return true;
    }
    if (ctx.match("popup/friend_end_text", .{ .x = 160, .y = 570, .w = 345, .h = 95 }, 0.10).found) return true;
    return false;
}

/// 胜利结算：模板识别逐屏推进（请点击游戏界面 → 战利品「下一步」→
/// 详情弹窗「关闭」→ 连续出击对话框「关闭」→ 非好友支援「结束」），回到地图/主界面后交回主循环。
/// 模板均从国服截图裁剪，来源见 PLAN.md；不写死裸坐标点击。
pub fn settleBattle(ctx: *context.Context) void {
    var ticks: usize = 0;
    var saw_settle = false;
    var idle_ticks: usize = 0;
    while (ticks < 80 and !ctx.isCancelled()) : (ticks += 1) {
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(120);
            continue;
        };

        // 1) 战后「是否连续进行同一关卡？」→ 点左侧「关闭」回地图，不连续出击。
        if (ctx.match("settle/continue_title", .{ .x = 0, .y = 0, .w = 1280, .h = 200 }, 0.15).found) {
            saw_settle = true;
            idle_ticks = 0;
            if (tapTmpl(ctx, "settle/continue_close", .{ .x = 250, .y = 530, .w = 350, .h = 120 }, 0.15)) {
                _ = ctx.sleepMs(160);
                continue;
            }
        }
        // 2) 战后好友申请弹窗 → 左下「结束」字芯模板命中即点，拒绝发好友申请。
        const friend_btn = vision.Rect{ .x = 160, .y = 570, .w = 345, .h = 95 };
        const end_hit = ctx.match("popup/friend_end_text", friend_btn, 0.10);
        if (end_hit.found) {
            saw_settle = true;
            idle_ticks = 0;
            keys.tapCenter(ctx, .{ .x = end_hit.x, .y = end_hit.y, .w = 1, .h = 1 });
            _ = ctx.sleepMs(160);
            continue;
        }
        // 3) 战利品详情弹窗 → 点弹窗「关闭」。
        if (tapTmpl(ctx, "settle/dialog_close", .{ .x = 450, .y = 500, .w = 400, .h = 150 }, 0.15)) {
            saw_settle = true;
            idle_ticks = 0;
            _ = ctx.sleepMs(130);
            continue;
        }
        // 4) 「请点击游戏界面」字芯 mask 模板（正样本 <=0.03，动画帧 >=0.22）→ 点提示中心推进。
        // 固定出现区域（命中中心 x=642，y=649~674）窄 ROI，排除白屏/公告/地图同色块误命中。
        const tap_roi = vision.Rect{ .x = 489, .y = 600, .w = 306, .h = 110 };
        if (tapTmpl(ctx, "settle/tap_hint_core", tap_roi, 0.10)) {
            saw_settle = true;
            idle_ticks = 0;
            _ = ctx.sleepMs(120);
            continue;
        }
        // 4b) 「牵绊等级提升 / 等级提升」：金色横幅标题字芯 mask 模板（立绘遮挡底部提示时兜底）。
        // 实拍正样本 <=0.004、负样本最低 0.023，阈值收紧到 0.02。
        const up_roi = vision.Rect{ .x = 470, .y = 50, .w = 570, .h = 160 };
        if (ctx.match("settle/bond_level_up_title", up_roi, 0.02).found or
            ctx.match("settle/level_up_title", up_roi, 0.02).found)
        {
            saw_settle = true;
            idle_ticks = 0;
            keys.tapCenter(ctx, tap_roi);
            _ = ctx.sleepMs(120);
            continue;
        }
        // 5) 「获得的战利品」→ 点右下「下一步」（字芯 mask 模板；正样本 0.000，动画帧 >=0.28）。
        if (ctx.match("settle/loot_title", .{ .x = 0, .y = 20, .w = 900, .h = 100 }, 0.15).found) {
            saw_settle = true;
            idle_ticks = 0;
            const next_roi = vision.Rect{ .x = 950, .y = 580, .w = 300, .h = 120 };
            if (tapTmpl(ctx, "settle/next_step_text", next_roi, 0.10) or
                tapTmpl(ctx, "settle/next_step_text2", next_roi, 0.10) or
                tapTmpl(ctx, "settle/next_step", next_roi, 0.18))
            {
                _ = ctx.sleepMs(140);
                continue;
            }
        }
        if (isSettling(ctx)) {
            saw_settle = true;
            // 仍停留在结算界面且上面所有可行动作都没命中：计入空转，
            // 有界退出让上层 finishSettlement 的 OCR 分支接管，避免 80 轮空转。
            idle_ticks += 1;
            if (idle_ticks >= 30) break;
        } else if (saw_settle) {
            idle_ticks += 1;
            // 「战斗结果 -> 获得的战利品」等界面切换黑屏/淡入约 1.0-1.3s，22 轮(~1.6s)防止切屏中途早退。
            if (idle_ticks >= 22) break;
        }
        _ = ctx.sleepMs(70);
    }
}

/// 进度回调（引擎注入：写 stage/turn 并发布 status 事件）。
pub const Progress = struct {
    ptr: *anyopaque,
    set: *const fn (*anyopaque, []const u8, i64) void,
};

/// 读取 plan 文件文本（绝对/相对路径均可；失败告警返回 null；幕间任务复用）。
pub fn readPlanFile(ctx: *const context.Context, path: []const u8) ?[]u8 {
    const io = ctx.deps.io;
    const alloc = ctx.deps.allocator;
    const text = blk: {
        if (std.Io.Dir.path.isAbsolute(path)) {
            var dir = std.Io.Dir.openDirAbsolute(io, std.Io.Dir.path.dirname(path) orelse "/", .{}) catch {
                ctx.logf("warn", "plan 文件目录不可访问: {s}", .{path});
                return null;
            };
            defer dir.close(io);
            const base = std.Io.Dir.path.basename(path);
            break :blk dir.readFileAlloc(io, base, alloc, .limited(1 << 20)) catch {
                ctx.logf("warn", "plan 文件读取失败: {s}", .{path});
                return null;
            };
        }
        break :blk std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(1 << 20)) catch {
            ctx.logf("warn", "plan 文件读取失败: {s}", .{path});
            return null;
        };
    };
    return text;
}

fn nowMs(ctx: *const context.Context) i64 {
    const t = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds();
    return @intCast(@divTrunc(t, 1_000_000));
}

fn refreshOrLog(ctx: *context.Context) bool {
    _ = ctx.refresh() catch |err| {
        ctx.logf("warn", "截图失败: {s}", .{@errorName(err)});
        return false;
    };
    return true;
}

/// 吃苹果（幕间任务复用，行为不变）；left==0 时点「无苹果」确认并返回 false。
fn firstIntIn(text: []const u8) ?i64 {
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (text[i] >= '0' and text[i] <= '9') {
            var v: i64 = 0;
            while (i < text.len and text[i] >= '0' and text[i] <= '9') : (i += 1) {
                v = v * 10 + @as(i64, @intCast(text[i] - '0'));
                if (v > 99999) return null;
            }
            return v;
        }
    }
    return null;
}

pub fn eatApple(ctx: *context.Context, left: *i64, kind: i64) bool {
    if (left.* <= 0) {
        // 源语义：无苹果额度时点确认钮（弹 AP 恢复窗）后由调用方停机。
        keys.tapCenter(ctx, keys.appleNoneRect());
        return false;
    }
    const kind_clamped: usize = @intCast(std.math.clamp(kind, 0, 4));
    if (kind_clamped == 3) {
        keys.tapCenter(ctx, keys.appleBlueRect());
        _ = ctx.sleepMs(200);
    }
    keys.tapCenter(ctx, keys.appleRect(kind_clamped));
    _ = ctx.sleepMs(200);
    // 顺读选中道具持有数量存引擎缓存（区域借自 MaaFgo 苹果接续弹窗，待真机校准）。
    if (ctx.ocrText(.{ .x = 775, .y = 120, .w = 200, .h = 47 })) |txt| {
        defer ctx.deps.allocator.free(txt);
        if (firstIntIn(txt)) |n| team_mod.noteAppleCount(ctx, kind_clamped, n);
    } else |_| {}
    keys.tapCenter(ctx, keys.appleConfirmRect());
    _ = ctx.sleepMs(450);
    left.* -= 1;
    ctx.log("warn", "已吃苹果");
    return true;
}

fn smartSpecFromRule(rule: strategy_types.QuestRule) ?formation_mod.SmartSpec {
    const f = rule.formation;
    if (f.servants.len == 0 and !rule.formation_skip) return null;
    return .{ .servants = f.servants, .equips = f.equips, .skip = rule.formation_skip, .no_support = f.no_support };
}

/// 在队伍确认页按任务新编队设置（formation_mode）准备编队；空模式直接返回 true（旧行为）。
fn prepareFormationForBattle(
    ctx: *context.Context,
    detect: *detect_mod.Detect,
    strategies: *strategy_runtime.Runtime,
    opts: FarmOptions,
) bool {
    if (opts.formation_mode.len == 0) return true;
    var smart: ?formation_mod.SmartSpec = null;
    const primary = if (opts.quest_title.len > 0) opts.quest_title else opts.quest;
    const secondary = if (opts.chapter.len > 0) opts.chapter else opts.quest;
    if (strategies.matchQuest(primary, secondary)) |rule| smart = smartSpecFromRule(rule);
    return formation_mod.prepareAtFormationPage(ctx, detect, opts.formation_mode, opts.formation_id, smart, opts.formation_fallback_auto, opts.formation_fallback_builtin);
}

fn waitFormation(ctx: *context.Context, detect: *detect_mod.Detect, settle_ms: i64) bool {
    const start = nowMs(ctx);
    while (!ctx.isCancelled()) {
        if (refreshOrLog(ctx) and detect.isBattleFormation()) return true;
        _ = ctx.sleepMs(90);
        if (settle_ms > 0 and nowMs(ctx) - start > settle_ms) {
            ctx.log("error", "等待编队界面超时，停机");
            return false;
        }
    }
    return false;
}

pub const FightResult = struct {
    won: bool = false,
    turns: i64 = 0,
    exceeded: bool = false,
    aborted: bool = false,
};

pub fn battleProfile(raw: []const u8) battle_mod.BattleProfile {
    return if (std.mem.eql(u8, raw, "safe")) .safe else .fast;
}

/// 单场战斗（farm 与 interlude 共用）；plan 由调用方持有至返回。
/// 行为取自原 run 的 Battle.init/setPlan/run/deinit + 超限判定，farm 语义不变。
pub fn fightOnce(
    ctx: *context.Context,
    mode: battle_mod.Strategy,
    cfg: turn.ClassicConfig,
    plan: *const plan_mod.Plan,
    max_turn: i64,
    profile: battle_mod.BattleProfile,
    progress: Progress,
) FightResult {
    return fightOnceWithDirective(ctx, mode, cfg, plan, max_turn, profile, .{}, progress);
}

pub fn fightOnceWithDirective(
    ctx: *context.Context,
    mode: battle_mod.Strategy,
    cfg: turn.ClassicConfig,
    plan: *const plan_mod.Plan,
    max_turn: i64,
    profile: battle_mod.BattleProfile,
    directive: strategy_types.BattleDirective,
    progress: Progress,
) FightResult {
    return fightOnceFull(ctx, mode, cfg, plan, max_turn, profile, directive, null, true, progress);
}

fn reportBattleTurn(ptr: *anyopaque, turns: i64) void {
    const progress: *const Progress = @ptrCast(@alignCast(ptr));
    progress.set(progress.ptr, "战斗中", turns);
}

pub fn fightOnceFull(
    ctx: *context.Context,
    mode: battle_mod.Strategy,
    cfg: turn.ClassicConfig,
    plan: *const plan_mod.Plan,
    max_turn: i64,
    profile: battle_mod.BattleProfile,
    directive: strategy_types.BattleDirective,
    strategy: ?*strategy_runtime.Runtime,
    skip_story: bool,
    progress: Progress,
) FightResult {
    progress.set(progress.ptr, "战斗中", 0);
    if (mode != .smart and directive.guide_name.len > 0) {
        ctx.logf("warn", "战斗策略 {s} 不消费攻略指令（仅 force_safe 经 profile 生效），攻略[{s}] 未实际套用", .{ @tagName(mode), directive.guide_name });
    }
    var prog = progress;
    var battle = battle_mod.Battle.init(ctx, mode, cfg, .{
        .max_turns = max_turn,
        .profile = profile,
        .skip_story = skip_story,
        .directive = directive,
        .strategy = strategy,
        .turn_hook = .{ .ptr = &prog, .cb = reportBattleTurn },
    });
    if (mode == .plan) battle.setPlan(plan);
    const result = battle.run();
    battle.deinit();
    if (result.exceeded) {
        progress.set(progress.ptr, "已停止", result.turns);
        ctx.log("error", "单场回合数超限，停止刷本");
    }
    return .{ .won = result.won, .turns = result.turns, .exceeded = result.exceeded, .aborted = result.aborted };
}

pub fn run(ctx: *context.Context, opts_in: FarmOptions, progress: Progress) void {
    const opts = opts_in;
    const alloc = ctx.deps.allocator;
    var detect = detect_mod.Detect.init(ctx);
    defer detect.deinit();

    var mode: battle_mod.Strategy = if (std.mem.eql(u8, opts.strategy, "classic") or std.mem.eql(u8, opts.strategy, "cards"))
        .classic
    else
        .smart;
    // plan 文件：读盘解析，加载成功即切 plan 策略（手动技能/宝具/选卡序列）。
    var plan: plan_mod.Plan = .{};
    var plan_owned = false;
    defer if (plan_owned) plan.deinit(alloc);
    if (opts.plan_file.len > 0) {
        if (readPlanFile(ctx, opts.plan_file)) |t| {
            defer alloc.free(t);
            plan = plan_mod.parsePlanJson(alloc, t) catch |err| blk: {
                ctx.logf("error", "plan 文件解析失败（{s}）: {s}", .{ @errorName(err), opts.plan_file });
                break :blk plan_mod.Plan{};
            };
            if (plan.turns.len > 0) {
                plan_owned = true;
                mode = .plan;
                ctx.logf("info", "已加载 plan（{d} 回合）: {s}", .{ plan.turns.len, opts.plan_file });
            }
        }
    }
    // 内置预设：plan_file 未用时按 id 取机制模板（预设列表须存活至整轮结束）。
    var presets: presets_mod.PresetList = .{};
    var presets_loaded = false;
    defer if (presets_loaded) presets.deinit(alloc);
    if (!plan_owned and opts.preset.len > 0) {
        presets = presets_mod.loadBuiltin(alloc) catch presets_mod.PresetList{};
        if (presets.items.len > 0) {
            presets_loaded = true;
            if (presets.find(opts.preset)) |p| {
                if (p.plan.turns.len > 0) {
                    plan = p.plan;
                    mode = .plan;
                } else {
                    mode = .smart;
                }
                ctx.logf("info", "已启用打法预设 {s}（{s}）", .{ p.id, p.name });
            } else {
                ctx.logf("warn", "未找到打法预设 {s}，回落全自动评分", .{opts.preset});
            }
        }
    }
    var cfg = turn.ClassicConfig{};
    if (std.mem.eql(u8, opts.strategy, "classic") and opts.skills_json.len > 0) {
        cfg = turn.parseClassicConfig(alloc, opts.skills_json);
    }
    var strategies = strategy_runtime.Runtime.init(alloc, ctx.deps.io);
    defer strategies.deinit();
    strategies.refreshCtx(ctx, opts.config);
    if (opts.quest.len > 0 and opts.quest_title.len == 0 and std.ascii.isDigit(opts.quest[0])) {
        ctx.log("warn", "关卡导航(quest)未接线，按当前界面路径进本（导航见 Phase 4）");
    }
    if (opts.auto_formation) ctx.log("warn", "自动编队未接线，跳过（见 Phase 4）");
    // 助战筛选配置：servant_id/template（礼装与技能等级筛选待模板资产齐备后扩展）。
    var support_cfg = support_mod.parseConfig(alloc, opts.support_json) catch support_mod.Config{};
    defer support_cfg.deinit(alloc);
    if (opts.support_template.len > 0) {
        if (support_cfg.template.len > 0) alloc.free(support_cfg.template);
        support_cfg.template = alloc.dupe(u8, opts.support_template) catch &.{};
    }
    if (support_cfg.servant_id == 0 and support_cfg.equip_id.len == 0 and support_cfg.template.len == 0 and !support_cfg.force_npc and opts.formation_mode.len > 0) {
        const spec = formations_mod.resolveSupportSpecForOptions(alloc, ctx.deps.io, opts.formation_mode, opts.formation_id, null);
        if (spec.servant_id > 0) support_cfg.servant_id = spec.servant_id;
        if (spec.equip_len > 0) support_cfg.equip_id = alloc.dupe(u8, spec.equip()) catch &.{};
    }
    if (support_cfg.servant_id > 0) ctx.logf("info", "助战定向从者 {d}", .{support_cfg.servant_id});
    if (support_cfg.equip_id.len > 0) ctx.logf("info", "助战定向礼装 {s}", .{support_cfg.equip_id});
    if (support_cfg.template.len > 0) ctx.logf("info", "助战定向模板 {s}", .{support_cfg.template});

    var battles_done: i64 = 0;
    var defeated: i64 = 0;
    var apples_left: i64 = opts.apples;

    outer: while (!ctx.isCancelled()) {
        // ---- 进本阶段：走到「可开战」为止 ----
        var entered = false;
        var saw_support = false;
        var saw_formation = false;
        var already_in_battle = false;
        team_mod.cache(ctx).forced_npc = false;
        while (!ctx.isCancelled()) {
            if (!refreshOrLog(ctx)) {
                _ = ctx.sleepMs(120);
                continue;
            }
            // 任务从结算页恢复时先推进结算（模板识别，不盲点）。
            if (isSettling(ctx)) {
                ctx.log("info", "检测到胜利结算，推进中");
                settleBattle(ctx);
                continue;
            }
            // 导航已把界面带到助战选择时直接接管（isChooseFriend 已用「助战选择」标题模板确认）。
            const at_support = detect.isChooseFriend();
            if (at_support) {
                if (opts.times > 0 and battles_done >= opts.times) {
                    ctx.log("info", "刷本完成（次数达成）");
                    break :outer;
                }
                ctx.log("info", "已在助战选择，直接选助战");
                saw_support = true;
                if (!support_mod.choose(ctx, &detect, &support_cfg, opts.settle_ms)) break :outer;
                if (!waitFormation(ctx, &detect, opts.settle_ms)) break :outer;
                saw_formation = true;
                _ = refreshOrLog(ctx);
                if (!prepareFormationForBattle(ctx, &detect, &strategies, opts)) break :outer;
                support_mod.cacheFormation(ctx, &detect);
                if (detect.find("battlebegin", vision.Rect{ .x = 1070, .y = 632, .w = 200, .h = 78 }, 0.05)) |p| {
                    const n = vision.toNormalized(p.x, p.y);
                    ctx.tap(n.x, n.y) catch {};
                } else {
                    keys.tapCenter(ctx, keys.attackRect());
                }
                _ = ctx.sleepMs(400);
                entered = true;
                break;
            }
            // 自由关卡列表：默认选当前可视最上方完整可见行（绝不滑动列表）。
            // 必须在 isMainInterface 之前处理：列表页右下同样有「菜单」，旧逻辑会误点固定开始位。
            var entered_via_quest_list = false;
            if (!detect.isBattleContinue() and !detect.isBattleFormation() and
                !detect.isTurnBegin() and !detect.isSkillCastFailed() and
                !detect.isAddFriend() and !detect.isSpecialDropSuspended())
            {
                switch (quest_list.selectStable(ctx)) {
                    .selected => |row| {
                        if (opts.times > 0 and battles_done >= opts.times) {
                            ctx.log("info", "刷本完成（次数达成）");
                            break :outer;
                        }
                        ctx.logf("info", "关卡列表选最上方完整可见关卡 y={d}（score={d:.4}，不滑动列表）", .{ row.y, row.score });
                        keys.tapCenter(ctx, .{ .x = row.x, .y = row.y, .w = 1, .h = 1 });
                        _ = ctx.sleepMs(1200);
                        _ = refreshOrLog(ctx);
                        entered_via_quest_list = true;
                    },
                    .none => {},
                    .cancelled => break :outer,
                    .no_visible_row => |hits| {
                        ctx.logf("error", "关卡列表命中 {d} 行但无完整可见关卡，停机保留现场（不滑动列表）", .{hits});
                        break :outer;
                    },
                    .unstable => |hits| {
                        ctx.logf("error", "关卡列表 {d} 行布局连续帧不稳定，停机保留现场（不滑动列表）", .{hits});
                        break :outer;
                    },
                    .unavailable => {
                        ctx.log("error", "关卡列表识别不可用（map/quest_enter 模板缺失或 OpenCV matchAll 不可用），fail-closed");
                        break :outer;
                    },
                }
            }
            if (entered_via_quest_list or detect.isMainInterface()) {
                if (entered_via_quest_list) {
                    if (detect.isSkillCastFailed()) {
                        keys.tapCenter(ctx, keys.cancelRect());
                        ctx.log("warn", "体力罐不足，停止刷本");
                        break :outer;
                    }
                } else {
                    if (opts.times > 0 and battles_done >= opts.times) {
                        ctx.log("info", "刷本完成（次数达成）");
                        break :outer;
                    }
                    keys.tapCenter(ctx, keys.mainStartRect());
                    _ = ctx.sleepMs(500);
                    _ = refreshOrLog(ctx);
                    if (detect.isBattleContinue()) {
                        keys.tapCenter(ctx, keys.continueRect());
                        _ = ctx.sleepMs(220);
                    } else if (detect.isSkillCastFailed()) {
                        keys.tapCenter(ctx, keys.cancelRect());
                        ctx.log("warn", "体力罐不足，停止刷本");
                        break :outer;
                    }
                }
                if (detect.isApEmpty() and !eatApple(ctx, &apples_left, opts.apple_kind)) {
                    ctx.log("info", "AP 不足且无苹果，停止刷本");
                    break :outer;
                }
                saw_support = true;
                if (!support_mod.choose(ctx, &detect, &support_cfg, opts.settle_ms)) break :outer;
                if (!waitFormation(ctx, &detect, opts.settle_ms)) break :outer;
                saw_formation = true;
                if (opts.formation_mode.len == 0 and opts.team > 0) {
                    const cur = detect.getTeamIndex() orelse -1;
                    if (cur + 1 != opts.team) {
                        keys.tapCenter(ctx, keys.teamTabRect(@intCast(@max(0, @min(14, opts.team - 1)))));
                        _ = ctx.sleepMs(350);
                    }
                }
                // 编队开始：模板命中中心点击（battlebegin 即开始战斗按钮），无命中回落空格键位。
                _ = refreshOrLog(ctx);
                if (!prepareFormationForBattle(ctx, &detect, &strategies, opts)) break :outer;
                support_mod.cacheFormation(ctx, &detect);
                if (detect.find("battlebegin", vision.Rect{ .x = 1070, .y = 632, .w = 200, .h = 78 }, 0.05)) |p| {
                    const n = vision.toNormalized(p.x, p.y);
                    ctx.tap(n.x, n.y) catch {};
                } else {
                    keys.tapCenter(ctx, keys.attackRect());
                }
                _ = ctx.sleepMs(400);
                entered = true;
                break;
            } else if (detect.isBattleContinue()) {
                if (opts.times > 0 and battles_done >= opts.times) {
                    keys.tapCenter(ctx, keys.quitContinueRect());
                    ctx.log("info", "刷本完成（次数达成，退出连续战斗）");
                    break :outer;
                }
                keys.tapCenter(ctx, keys.continueRect());
                _ = ctx.sleepMs(220);
                _ = refreshOrLog(ctx);
                if (detect.isApEmpty() and !eatApple(ctx, &apples_left, opts.apple_kind)) {
                    ctx.log("info", "AP 不足且无苹果，停止刷本");
                    break :outer;
                }
                if (!support_mod.choose(ctx, &detect, &support_cfg, opts.settle_ms)) break :outer;
                saw_support = true;
                _ = ctx.sleepMs(800);
                entered = true;
                break;
            } else if (detect.isBattleFormation()) {
                if (opts.times > 0 and battles_done >= opts.times) {
                    ctx.log("info", "刷本完成（次数达成）");
                    break :outer;
                }
                saw_formation = true;
                _ = refreshOrLog(ctx);
                if (!prepareFormationForBattle(ctx, &detect, &strategies, opts)) break :outer;
                support_mod.cacheFormation(ctx, &detect);
                if (detect.find("battlebegin", vision.Rect{ .x = 1070, .y = 632, .w = 200, .h = 78 }, 0.05)) |p| {
                    const n = vision.toNormalized(p.x, p.y);
                    ctx.tap(n.x, n.y) catch {};
                } else {
                    keys.tapCenter(ctx, keys.attackRect());
                }
                _ = ctx.sleepMs(400);
                entered = true;
                break;
            } else if (detect.isSkillCastFailed()) {
                keys.tapCenter(ctx, keys.cancelRect());
                ctx.log("warn", "体力罐不足，停止刷本");
                break :outer;
            } else if (detect.isTurnBegin()) {
                already_in_battle = true;
                entered = true;
                break;
            } else if (detect.isAddFriend()) {
                keys.tapCenter(ctx, keys.addFriendRect());
                _ = ctx.sleepMs(180);
            } else if (detect.isSpecialDropSuspended()) {
                keys.tapCenter(ctx, keys.escRect());
                _ = ctx.sleepMs(180);
            } else {
                _ = ctx.sleepMs(120);
            }
        }
        if (!entered) break;

        // ---- 单场战斗（按当前关卡标题/限编NPC 自动匹配攻略或回落默认策略） ----
        strategies.refreshCtx(ctx, opts.config);
        const title_primary = if (opts.quest_title.len > 0) opts.quest_title else opts.quest;
        const title_secondary = if (opts.chapter.len > 0) opts.chapter else opts.quest;
        const is_forced_npc = team_mod.cache(ctx).forced_npc or (!already_in_battle and saw_formation and !saw_support);
        const rule = strategies.matchQuest(title_primary, title_secondary);
        if (rule) |r| {
            if (r.formation.servants.len > 0 and (already_in_battle or !std.mem.eql(u8, opts.formation_mode, "smart"))) {
                ctx.techLogf("info", "攻略提供编队建议（{d} 人）但本场未经智能编队接管，当前队伍可能不满足推荐编队", .{r.formation.servants.len});
            }
        }
        var directive = strategy_types.directiveFor(rule, is_forced_npc);
        if (directive.guide_name.len > 0) {
            ctx.techLogf("info", "套用关卡攻略[{s}/{s}/{s}]: {s} (npc={} source={s}{s}{s})", .{
                directive.guide_category,
                @tagName(directive.target_mode),
                if (directive.guide_status.len > 0) directive.guide_status else "auto",
                directive.guide_name,
                is_forced_npc,
                directive.guide_source,
                if (directive.guide_notes.len > 0) " notes=" else "",
                directive.guide_notes,
            });
        } else {
            ctx.techLogf("info", "未匹配到关卡攻略，使用默认策略 (primary='{s}' secondary='{s}' npc={})", .{
                title_primary, title_secondary, is_forced_npc,
            });
        }
        const preset_ovr = if (mode == .smart)
            formation_presets.applyActiveFormationPreset(ctx, opts.formation_id, rule != null, is_forced_npc, &directive)
        else
            formation_presets.ActiveBattleOverride{};
        const eff_profile = if (directive.force_safe)
            battle_mod.BattleProfile.safe
        else if (preset_ovr.profile) |p|
            p
        else
            battleProfile(opts.battle_profile);
        battles_done += 1;
        ctx.logf("info", "第 {d} 场战斗", .{battles_done});
        const result = fightOnceFull(ctx, mode, cfg, &plan, opts.max_turn, eff_profile, directive, &strategies, opts.skip_story, progress);
        if (result.aborted or ctx.isCancelled()) {
            ctx.log("warn", "本场战斗被中止或取消，跳过败北/结算操作并停止刷本");
            break;
        }
        if (result.exceeded) {
            ctx.log("error", "单场回合数超限，停止刷本");
            break;
        }
        if (result.won) {
            progress.set(progress.ptr, "结算中", result.turns);
            ctx.log("info", "胜利，识别驱动推进结算");
            settleBattle(ctx);
        } else {
            var det = detect_mod.Detect.init(ctx);
            defer det.deinit();
            _ = ctx.refresh() catch {
                ctx.log("error", "败北分支刷新画面失败，停机保留现场");
                break;
            };
            if (!det.isBattleDefeated()) {
                ctx.log("error", "战斗未获胜且当前画面未识别到败北提示，停机保留现场（不盲点续关）");
                break;
            }
            defeated += 1;
            ctx.log("warn", "本场败北，执行败北画面操作");
            keys.tapCenter(ctx, keys.defeatedRects()[0]);
            _ = ctx.sleepMs(500);
            keys.tapCenter(ctx, keys.defeatedRects()[1]);
            _ = ctx.sleepMs(500);
            keys.tapCenter(ctx, keys.continueRect());
            _ = ctx.sleepMs(500);
        }
        if (opts.times > 0 and battles_done >= opts.times) {
            ctx.log("info", "刷本完成（次数达成）");
            break;
        }
    }
    progress.set(progress.ptr, "已停止", 0);
    ctx.logf("info", "刷本结束（完成 {d} 场，败北 {d} 场）", .{ battles_done, defeated });
}
