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
const context = @import("context.zig");
const detect_mod = @import("detect.zig");
const turn = @import("turn.zig");
const battle_mod = @import("battle.zig");
const keys = @import("keys.zig");
const vision = @import("../vision.zig");
const plan_mod = @import("plan.zig");
const presets_mod = @import("presets.zig");
const support_mod = @import("support.zig");
const interlude_strategy = @import("interlude_strategy.zig");
const formation_mod = @import("formation.zig");

/// 强化从者选人方式（对齐 MaaFgo）：link=星级/职介/名联动，all=全表搜索，current=当前已选。
pub const ServantMode = enum { link, all, current };
/// 强化素材选择方式：auto=游戏自动填充，manual=手动筛选种火（可选芙芙）。
pub const MaterialMode = enum { auto, manual };
/// 技能/追加技能强化模式：all=全部到目标等级，custom=逐槽位目标。
pub const SlotMode = enum { all, custom };

pub const FarmOptions = struct {
    times: i64 = 1, // 0=无限（直到取消/AP 空无苹果）
    max_turn: i64 = 40,
    settle_ms: i64 = 60000,
    quest: []const u8 = "",
    /// 剧情/自由/强化任务自动带入或手工指定的关卡标题（用于匹配特殊攻略，不触发路径导航告警）。
    quest_title: []const u8 = "",
    /// 地图导航任务复用：章节/篇章路径（如 "1-0"）或地点（"1-0-0"）。
    chapter: []const u8 = "",
    team: i64 = 0,
    strategy: []const u8 = "auto",
    battle_profile: []const u8 = "fast",
    support_json: []const u8 = "",
    /// 助战定向模板名（空=通用旗标定位首行；高级筛选 Phase 4）。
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
    // 通用任务选项（截图任务输出目录 / 关闭游戏包名 / 一键日常）。
    output: []const u8 = "",
    pkg: []const u8 = "",
    config: []const u8 = "",
    steps: []const u8 = "",
    paid_story: bool = false,
    battle_times: i64 = 0,
    timeout_ms: i64 = 90_000,
    // 幕间任务复用（farm 自身忽略）：完成上限/纯剧情跳过/限制编队自动处理。
    max_challenges: i64 = 10,
    skip_story: bool = true,
    auto_handle_restrictions: bool = true,
    // 整理礼物盒任务复用（farm 等任务忽略；语义与 tasks.zig 的 mail 选项一致）。
    mail_all: bool = false,
    mail_max_stack: i64 = 10,
    mail_max_select: i64 = 99,
    mail_star3: bool = true,
    mail_star4: bool = true,
    mail_star5: bool = true,
    mail_scrolls_per_batch: i64 = 10,
    mail_max_batches: i64 = 20,
    // 搓丸子任务复用（farm 等任务忽略）。
    lottery_max_taps: i64 = 20000,
    infinity_max_rounds: i64 = 0,
    // 构建从者库任务复用（farm 等任务忽略）：扫描页数上限。
    inventory_max_pages: i64 = 400,
    /// 库存扫描范围：servants / equips / both（对应 MaaFgo 的「构建范围」选项）。
    inventory_scope: []const u8 = "both",
    /// 礼装扫描模式：all=全部四五星 / bond=仅羁绊礼装。
    inventory_equip_filter: []const u8 = "all",
    // 强化类三任务复用（farm 等任务忽略）：目标从者/目标等级/轮次上限/追加技能解锁。
    enhance_servant_id: []const u8 = "",
    /// 0=按所选从者稀有度满级（无从者时 90），>=1=显式目标等级。
    enhance_target_level: i64 = 0,
    enhance_max_rounds: i64 = 120,
    enhance_unlock_skills: bool = false,
    enhance_servant_mode: ServantMode = .link,
    enhance_exp_bonus: bool = false,
    enhance_tidy_giftbox: bool = false,
    enhance_stop_at_cap: bool = false,
    enhance_material_mode: MaterialMode = .auto,
    enhance_use_star1: bool = false,
    enhance_use_star2: bool = false,
    enhance_use_star3: bool = true,
    enhance_use_star4: bool = true,
    enhance_use_star5: bool = true,
    enhance_include_fou: bool = false,
    skill_mode: SlotMode = .all,
    append_mode: SlotMode = .all,
    skill_targets: [3]i64 = .{ 10, 10, 10 },
    append_targets: [5]i64 = .{ 10, 10, 10, 10, 10 },
    enhance_check_only: bool = false,
    // 羁绊补齐任务复用（farm 等任务忽略）：是否重配已有礼装 / 最多填空数。
    bond_fill_replace_existing: bool = false,
    bond_fill_max_fills: i64 = 5,
};

fn hasOcr(ctx: *const context.Context, roi: vision.Rect, needle: []const u8) bool {
    const txt = ctx.ocrText(roi) catch return false;
    defer ctx.deps.allocator.free(txt);
    return std.mem.indexOf(u8, txt, needle) != null;
}

fn tapTmpl(ctx: *context.Context, name: []const u8, roi: vision.Rect, threshold: f64) bool {
    const hit = ctx.match(name, roi, threshold);
    if (!hit.found) return false;
    keys.tapCenter(ctx, .{ .x = hit.x, .y = hit.y, .w = 1, .h = 1 });
    return true;
}

/// 是否处于胜利结算流程（模板识别，供主循环与导航共同判定）。
pub fn isSettling(ctx: *const context.Context) bool {
    const items = [_]struct { name: []const u8, roi: vision.Rect }{
        .{ .name = "settle/result_title", .roi = .{ .x = 400, .y = 0, .w = 480, .h = 120 } },
        .{ .name = "settle/tap_hint", .roi = .{ .x = 350, .y = 580, .w = 580, .h = 120 } },
        .{ .name = "settle/loot_title", .roi = .{ .x = 0, .y = 20, .w = 900, .h = 100 } },
        .{ .name = "settle/continue_title", .roi = .{ .x = 200, .y = 60, .w = 900, .h = 120 } },
    };
    for (items) |it| {
        if (ctx.match(it.name, it.roi, 0.15).found) return true;
    }
    if (ctx.match("addfriend", .{ .x = 160, .y = 570, .w = 345, .h = 95 }, 0.08).found and
        (hasOcr(ctx, .{ .x = 340, .y = 190, .w = 600, .h = 75 }, "好友") or
            hasOcr(ctx, .{ .x = 775, .y = 570, .w = 345, .h = 95 }, "申请好友")))
    {
        return true;
    }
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
        // 2) 战后「是否向提供支援的玩家发送好友申请？」→ 先用 <0.5ms addfriend 模板初筛，再 OCR 确认后点左侧「结束」。
        const friend_btn = vision.Rect{ .x = 160, .y = 570, .w = 345, .h = 95 };
        const add_hit = ctx.match("addfriend", friend_btn, 0.12);
        if (add_hit.found or ticks % 8 == 7) {
            if (hasOcr(ctx, .{ .x = 340, .y = 190, .w = 600, .h = 75 }, "好友") or
                hasOcr(ctx, .{ .x = 775, .y = 570, .w = 345, .h = 95 }, "申请好友"))
            {
                saw_settle = true;
                idle_ticks = 0;
                if (add_hit.found) {
                    keys.tapCenter(ctx, .{ .x = add_hit.x, .y = add_hit.y, .w = 1, .h = 1 });
                } else {
                    keys.tapCenter(ctx, friend_btn);
                }
                _ = ctx.sleepMs(160);
                continue;
            }
        }
        // 3) 战利品详情弹窗 → 点弹窗「关闭」。
        if (tapTmpl(ctx, "settle/dialog_close", .{ .x = 450, .y = 500, .w = 400, .h = 150 }, 0.15)) {
            saw_settle = true;
            idle_ticks = 0;
            _ = ctx.sleepMs(130);
            continue;
        }
        // 4) 「请点击游戏界面」→ 点提示中心推进。
        //    模板只覆盖带蓝色箭头条的旧版样式；国服部分结算页是纯文字（暗底白字），
        //    模板分数 > 0.15 不匹配。必须 OCR 兜底，否则 isSettling 一直为真、
        //    idle_ticks 被反复清零，空转满 80 轮（实测每关多耗约 40s）。
        const tap_roi = vision.Rect{ .x = 350, .y = 580, .w = 580, .h = 120 };
        if (tapTmpl(ctx, "settle/tap_hint", tap_roi, 0.15)) {
            saw_settle = true;
            idle_ticks = 0;
            _ = ctx.sleepMs(120);
            continue;
        }
        if (hasOcr(ctx, tap_roi, "请点击游戏界面") or
            hasOcr(ctx, tap_roi, "点击游戏界面") or
            hasOcr(ctx, tap_roi, "点击屏幕"))
        {
            saw_settle = true;
            idle_ticks = 0;
            keys.tapCenter(ctx, tap_roi);
            _ = ctx.sleepMs(120);
            continue;
        }
        // 4b) 「牵绊等级提升」：大立绘+经验条压住底部提示，OCR 读不到「请点击游戏界面」，
        //     而旧箭头模板也不匹配；改用金色横幅标题兜底，点提示中心推进，避免空转 30 轮。
        if (hasOcr(ctx, .{ .x = 540, .y = 95, .w = 600, .h = 120 }, "牵绊等级提升") or
            hasOcr(ctx, .{ .x = 120, .y = 45, .w = 1040, .h = 140 }, "牵绊等级提升"))
        {
            saw_settle = true;
            idle_ticks = 0;
            keys.tapCenter(ctx, tap_roi);
            _ = ctx.sleepMs(120);
            continue;
        }
        // 5) 「获得的战利品」→ 点右下「下一步」。
        //    实测 next_step 模板左上含暗色边框（动态图 score~0.143 紧贴 0.15），放宽至 0.18 并附 OCR 兜底。
        if (ctx.match("settle/loot_title", .{ .x = 0, .y = 20, .w = 900, .h = 100 }, 0.15).found) {
            saw_settle = true;
            idle_ticks = 0;
            const next_roi = vision.Rect{ .x = 950, .y = 580, .w = 300, .h = 120 };
            if (tapTmpl(ctx, "settle/next_step", next_roi, 0.18)) {
                _ = ctx.sleepMs(140);
                continue;
            }
            if (hasOcr(ctx, .{ .x = 980, .y = 600, .w = 260, .h = 90 }, "下一步")) {
                keys.tapCenter(ctx, .{ .x = 980, .y = 600, .w = 260, .h = 90 });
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
    if (left.* == 0) {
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
        if (firstIntIn(txt)) |n| ctx.noteAppleCount(kind_clamped, n);
    } else |_| {}
    keys.tapCenter(ctx, keys.appleConfirmRect());
    _ = ctx.sleepMs(450);
    left.* -= 1;
    ctx.log("warn", "已吃苹果");
    return true;
}

fn smartSpecFromRule(rule: interlude_strategy.QuestRule) ?formation_mod.SmartSpec {
    const f = rule.formation;
    if (f.servants.len == 0 and !rule.formation_skip) return null;
    return .{ .servants = f.servants, .equips = f.equips, .skip = rule.formation_skip };
}

/// 在队伍确认页按任务新编队设置（formation_mode）准备编队；空模式直接返回 true（旧行为）。
fn prepareFormationForBattle(
    ctx: *context.Context,
    detect: *detect_mod.Detect,
    strategies: *?interlude_strategy.Loaded,
    opts: FarmOptions,
) bool {
    if (opts.formation_mode.len == 0) return true;
    var smart: ?formation_mod.SmartSpec = null;
    const primary = if (opts.quest_title.len > 0) opts.quest_title else opts.quest;
    const secondary = if (opts.chapter.len > 0) opts.chapter else opts.quest;
    if (strategies.*) |*s| {
        if (s.matchQuest(primary, secondary)) |rule| smart = smartSpecFromRule(rule);
    }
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
    directive: interlude_strategy.BattleDirective,
    progress: Progress,
) FightResult {
    return fightOnceFull(ctx, mode, cfg, plan, max_turn, profile, directive, true, progress);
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
    directive: interlude_strategy.BattleDirective,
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
        .turn_hook = .{ .ptr = &prog, .cb = reportBattleTurn },
    });
    if (mode == .plan) battle.setPlan(plan);
    const result = battle.run();
    battle.deinit();
    if (result.exceeded) {
        progress.set(progress.ptr, "已停止", result.turns);
        ctx.log("error", "单场回合数超限，停止刷本");
    }
    return .{ .won = result.won, .turns = result.turns, .exceeded = result.exceeded };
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
    var strategies: ?interlude_strategy.Loaded = null;
    defer if (strategies) |*s| s.deinit();
    interlude_strategy.refreshCtx(&strategies, ctx, opts.config);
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
    if (support_cfg.servant_id > 0) ctx.logf("info", "助战定向从者 {d}", .{support_cfg.servant_id});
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
        ctx.team_cache.forced_npc = false;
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
            // 导航已把界面带到助战选择时直接接管（不再回主界面点开始任务）。
            // choosefriend 模板在章节地图会误命中，必须用右上角标题 OCR 二次确认。
            var at_support = false;
            if (detect.isChooseFriend()) {
                const title = ctx.ocrText(.{ .x = 950, .y = 0, .w = 330, .h = 100 }) catch "";
                defer if (title.len > 0) ctx.deps.allocator.free(title);
                at_support = std.mem.indexOf(u8, title, "助战") != null;
            }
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
            if (detect.isMainInterface()) {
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
        interlude_strategy.refreshCtx(&strategies, ctx, opts.config);
        const title_primary = if (opts.quest_title.len > 0) opts.quest_title else opts.quest;
        const title_secondary = if (opts.chapter.len > 0) opts.chapter else opts.quest;
        const is_forced_npc = ctx.team_cache.forced_npc or (!already_in_battle and saw_formation and !saw_support);
        const rule = if (strategies) |*s| s.matchQuest(title_primary, title_secondary) else null;
        const directive = interlude_strategy.directiveFor(rule, is_forced_npc);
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
        const eff_profile = if (directive.force_safe) battle_mod.BattleProfile.safe else battleProfile(opts.battle_profile);
        battles_done += 1;
        ctx.logf("info", "第 {d} 场战斗", .{battles_done});
        const result = fightOnceFull(ctx, mode, cfg, &plan, opts.max_turn, eff_profile, directive, opts.skip_story, progress);
        if (result.exceeded) {
            ctx.log("error", "单场回合数超限，停止刷本");
            break;
        }
        if (result.won) {
            progress.set(progress.ptr, "结算中", result.turns);
            ctx.log("info", "胜利，识别驱动推进结算");
            settleBattle(ctx);
        } else {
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
