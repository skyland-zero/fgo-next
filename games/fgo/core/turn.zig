//! 回合策略（Phase 3 切片 4）：ClassicTurn（固定技能序列）与 Turn（状态感知评分）。
//!
//! 公式与分派逐字平移 FGO-py 的 fgoKernel（ClassicTurn/Turn 两类）；
//! 点击一律识别驱动（命中中心/识别矩形中心/目标列中心，禁写死点位，见 keys.zig），
//! 延时按源 perform 的 delays 表近似复刻（逐键 tap + sleepMs）。
//! Classic 的技能/宝具表来自 farm 的 skills JSON（parseClassicConfig，
//! 结构对齐 FGO-py skillInfo/houguInfo/masterSkill 表，见该函数注记）。

const std = @import("std");
const team_mod = @import("team.zig");
const context = @import("fgo_next").context;
const device = @import("fgo_next").device;
const detect_mod = @import("detect.zig");
const keys = @import("keys.zig");
const card = @import("card.zig");
const tables = @import("tables.zig");
const vision = @import("fgo_next").vision;
const plan_mod = @import("plan.zig");
const support_mod = @import("support.zig");
const strategy_types = @import("strategy_types.zig");
const strategy_runtime = @import("strategy_runtime.zig");
const battle_belief = @import("battle_belief.zig");
const battle_planner = @import("battle_planner.zig");
const battlemeta = @import("battlemeta.zig");
const mystic_code = @import("mystic_code.zig");

// ---- 通用动作小工具 ----

/// 序列字符 → 点击矩形（识别门控口径：卡牌/宝具点各自识别矩形中心，见 keys.zig）。
fn charRect(c: u8) vision.Rect {
    return switch (c) {
        '1'...'5' => keys.cardRect(c - '1'),
        '6'...'8' => keys.npRect(c - '6'),
        ' ' => keys.attackRect(),
        0x08 => keys.backRect(),
        0x1B => keys.escRect(),
        else => keys.backRect(),
    };
}

/// 攻击按钮点击：优先 attack 模板命中中心，无命中回落攻击矩形中心（状态已由判定确认）。
fn tapAttack(ctx: *context.Context, detect: *detect_mod.Detect) void {
    if (detect.find("attack", keys.attackRect(), 0.05)) |p| {
        const n = vision.toNormalized(p.x, p.y);
        ctx.tap(n.x, n.y) catch {};
    } else {
        keys.tapCenter(ctx, keys.attackRect());
    }
}

/// 关闭状态弹窗（敌方「状态变化详细」/ 从者「状态数值·状态变化」，OCR 标题确认 + 右上叉号模板中心）。返回是否实际关闭。
fn closeEnemyStatusPopup(ctx: *context.Context, detect: *detect_mod.Detect) bool {
    if (detect.findEnemyStatusClose()) |xp| {
        ctx.techLog("warn", "检测到状态弹窗（敌方状态变化/从者状态），点击识别叉号关闭");
        tapPoint(ctx, xp);
        _ = ctx.sleepMs(120);
        return true;
    }
    return false;
}

/// 幂等选择敌方目标（识别驱动）：
/// - 当前帧已带蓝框选中标识（职阶框上尖+左尖亮蓝描边）时禁止再点：
///   FGO 再点已选中的敌人会弹出「状态变化详细」而非切换目标（参考 MaaFgo enemy.targeted 纪律）；
/// - 未选中才点一次职阶图标（MaaFgo ENEMY_POINT），随后轮询蓝框出现作为确认；
/// - 过程中误触状态详情弹窗立即关闭，绝不盲目二次点击。
fn ensureEnemyTargeted(ctx: *context.Context, detect: *detect_mod.Detect, pos: usize) bool {
    if (detect.enemy_grid == 2) {
        if (pos >= 6) return false;
    } else if (pos > 2) return false;

    if (closeEnemyStatusPopup(ctx, detect)) {
        refreshOrLog(ctx);
        if (detect.isEnemyTargeted(pos)) {
            ctx.logf("debug", "敌位{d}已在选中态（蓝框），跳过点击", .{pos + 1});
            return true;
        }
    }
    if (detect.isEnemyTargeted(pos)) {
        ctx.logf("debug", "敌位{d}已选中（蓝框），跳过点击", .{pos + 1});
        return true;
    }

    keys.tapCenter(ctx, if (detect.enemy_grid == 2) keys.enemyClickRectGrid2(pos) else keys.enemyClickRectGrid0(pos));
    var polls: usize = 0;
    while (polls < 6 and !ctx.isCancelled()) : (polls += 1) {
        _ = ctx.sleepMs(if (polls == 0) 90 else 55);
        refreshOrLog(ctx);
        if (detect.isEnemyTargeted(pos)) {
            ctx.logf("debug", "敌位{d}选中已确认（蓝框）", .{pos + 1});
            return true;
        }
        if (polls == 0 or polls == 2) {
            if (detect.findEnemyStatusClose()) |xp| {
                ctx.techLogf("warn", "选择敌位{d}时误触状态变化详细弹窗，已关闭（不重复点击）", .{pos + 1});
                tapPoint(ctx, xp);
                _ = ctx.sleepMs(100);
                refreshOrLog(ctx);
                return detect.isEnemyTargeted(pos);
            }
        }
    }
    ctx.techLogf("warn", "点击敌位{d}后未确认蓝框选中态，沿用当前目标（不重复点击）", .{pos + 1});
    return false;
}

/// 技能选人目标点击：按识别列组中心点纵带中心行；无列返回 false 不点。
fn tapSkillTarget(ctx: *context.Context, detect: *detect_mod.Detect, col_idx: usize) bool {
    if (!detect.hasSkillSelectionOverlay()) {
        ctx.techLog("warn", "技能选目标未检测到「请选择对象」覆盖层，放弃点击（fail-closed）");
        return false;
    }
    var centers: [16]i32 = undefined;
    const n = detect.getSkillTargetColumns(&centers);
    if (n == 0) return false;
    const band = keys.skillTargetBandRect();
    const cx = centers[@min(n - 1, col_idx)];
    const cy = band.y + @divTrunc(band.h, 2);
    const p = vision.toNormalized(cx, cy);
    ctx.techLogf("debug", "技能选目标点击 列{d}/{d} 屏幕({d},{d})", .{ col_idx + 1, n, cx, cy });
    ctx.tap(p.x, p.y) catch {};
    return true;
}

/// 只点击实际选中的牌/宝具（最多 3 张），不点废卡、不尾部死睡（交由 battle 轮询接管）。
fn tapSelectedOnly(ctx: *context.Context, seq: []const u8, profile: card.BattleProfile) void {
    const pick_delay: u64 = if (profile == .fast) 85 else 180;
    const tail_delay: u64 = if (profile == .fast) 30 else 90;
    for (seq, 0..) |c, i| {
        keys.tapCenter(ctx, charRect(c));
        if (i + 1 < seq.len) {
            _ = ctx.sleepMs(pick_delay);
        } else if (tail_delay > 0) {
            _ = ctx.sleepMs(tail_delay);
        }
    }
}

/// 技能点击/选目标后连点右上角加速动画（对齐 MaaFgo 战斗_技能末步加速 / 达芬奇 skip_after_confirmed_skill）。
fn accelerateSkillAnim(ctx: *context.Context, profile: card.BattleProfile) void {
    const gap: u64 = if (profile == .fast) 30 else 60;
    keys.tapCenter(ctx, keys.backRect());
    _ = ctx.sleepMs(gap);
    keys.tapCenter(ctx, keys.backRect());
}

fn tapPoint(ctx: *context.Context, pt: detect_mod.HitPoint) void {
    const n = vision.toNormalized(pt.x, pt.y);
    ctx.tap(n.x, n.y) catch {};
}

const BattleMenuRule = struct {
    name: []const u8,
    label_tmpl: []const u8,
    label_roi: vision.Rect,
    btn_roi: vision.Rect,
    want_on: bool,
};

const battle_menu_rules = [_]BattleMenuRule{
    .{
        .name = "技能使用确认",
        .label_tmpl = "battle/setting_skill",
        .label_roi = .{ .x = 650, .y = 340, .w = 240, .h = 80 },
        .btn_roi = .{ .x = 875, .y = 360, .w = 46, .h = 40 },
        .want_on = false,
    },
    .{
        .name = "宝具动画匀速",
        .label_tmpl = "battle/setting_np",
        .label_roi = .{ .x = 900, .y = 340, .w = 220, .h = 80 },
        .btn_roi = .{ .x = 1105, .y = 360, .w = 46, .h = 40 },
        .want_on = false,
    },
    .{
        .name = "缩短敌人消失时间",
        .label_tmpl = "battle/setting_shorten",
        .label_roi = .{ .x = 620, .y = 405, .w = 270, .h = 80 },
        .btn_roi = .{ .x = 875, .y = 425, .w = 46, .h = 40 },
        .want_on = true,
    },
};

fn containsAny(hay: []const u8, needles: []const []const u8) bool {
    for (needles) |k| {
        if (std.mem.indexOf(u8, hay, k) != null) return true;
    }
    return false;
}

/// 若本会话尚未核对（或刚检测到 1x 触发复查），在回合开始界面打开「战斗菜单」校验并应用最优加速配置。
fn ensureBattleSettingsOptimal(ctx: *context.Context, detect: *detect_mod.Detect) void {
    if (team_mod.cache(ctx).battle_settings_ok) return;
    const menu_btn = detect.findBattleMenuBtn() orelse return;
    tapPoint(ctx, menu_btn);
    _ = ctx.sleepMs(240);
    var close_pt: ?detect_mod.HitPoint = null;
    // 模板匹配很快；给足菜单开启动画时间（旧 OCR 路径每轮耗时长掩盖了 780ms 上限）。
    var tries: usize = 0;
    while (tries < 14 and !ctx.isCancelled()) : (tries += 1) {
        refreshOrLog(ctx);
        if (detect.findBattleMenuClose()) |xp| {
            close_pt = xp;
            break;
        }
        _ = ctx.sleepMs(150);
    }
    const xp = close_pt orelse {
        // 未确认标题时不盲点设置项；若只是标题漏识别，用关闭叉号模板把菜单收掉，避免菜单残留挡住选卡。
        if (detect.findTopRightCross()) |cross_pt| {
            ctx.log("warn", "未能确认「战斗菜单」标题，但检测到关闭叉号，尝试关闭菜单");
            tapPoint(ctx, cross_pt);
            var ct: usize = 0;
            while (ct < 8 and !ctx.isCancelled()) : (ct += 1) {
                _ = ctx.sleepMs(120);
                refreshOrLog(ctx);
                if (detect.findTopRightCross() == null) break;
                if (ct == 2) tapPoint(ctx, cross_pt);
            }
        } else {
            ctx.log("warn", "未能确认打开「战斗菜单」，跳过本次战斗设置调整");
        }
        team_mod.cache(ctx).battle_settings_ok = true;
        team_mod.updateProfile(ctx, team_mod.cache(ctx).*);
        return;
    };

    var changed = false;
    var verified_any = false;
    for (battle_menu_rules) |rule| {
        // 标签字芯 mask 模板（正样本 0.000，动画/技能页 >=0.22），不再用 OCR。
        if (!ctx.match(rule.label_tmpl, rule.label_roi, 0.10).found) continue;
        verified_any = true;
        const cur_on = detect.isBattleToggleOn(rule.btn_roi);
        if (cur_on != rule.want_on) {
            keys.tapCenter(ctx, rule.btn_roi);
            _ = ctx.sleepMs(180);
            changed = true;
            ctx.logf("info", "战斗设置已调整：{s} -> {s}", .{ rule.name, if (rule.want_on) "开" else "关" });
        }
    }
    if (changed) {
        refreshOrLog(ctx);
    }
    if (verified_any) {
        ctx.log("info", "战斗设置核对完成（技能使用确认=关, 宝具动画匀速=关, 缩短敌人消失时间=开）");
    } else {
        ctx.log("warn", "战斗菜单已打开但三行设置标签模板均未命中（保留原设置）");
    }

    tapPoint(ctx, xp);
    _ = ctx.sleepMs(160);
    var close_tries: usize = 0;
    while (close_tries < 10 and !ctx.isCancelled()) : (close_tries += 1) {
        refreshOrLog(ctx);
        if (detect.findBattleMenuClose() == null and detect.isTurnBegin()) break;
        if (close_tries == 2) tapPoint(ctx, xp);
        _ = ctx.sleepMs(120);
    }
    team_mod.cache(ctx).battle_settings_ok = true;
    team_mod.updateProfile(ctx, team_mod.cache(ctx).*);
}

/// 选卡界面检查并确保 2x 战斗倍速。
/// 关键：只有确认看到 1x 单三角才点一次；认不出就不点（fail-closed）。
/// 切换动画落定后只读回校验，绝不再补点第二次——旧逻辑的「复查到 1x 就再点」
/// 会把本来 2x 的状态反向切回 1x（单三角模板在 2x 的双三角图标上也会命中）。
fn ensureBattleSpeed2x(ctx: *context.Context, detect: *detect_mod.Detect, speed_checked: *bool) void {
    if (speed_checked.*) return;
    speed_checked.* = true;
    if (detect.isBattleSpeed2x()) return; // 本来就是 2x：不动
    const sp = detect.findBattleSpeed1x() orelse return; // 没确认 1x：不猜、不点
    tapPoint(ctx, sp);
    ctx.log("info", "检测到 1x 战斗倍速，切换为 2x");
    _ = ctx.sleepMs(400); // 等图标切换动画落定
    refreshOrLog(ctx);
    if (!detect.isBattleSpeed2x()) {
        ctx.techLog("warn", "倍速切换后仍未确认 2x，本回合不再补点（避免把 2x 反向切回 1x）");
        return;
    }
    ctx.log("info", "倍速已确认为 2x，标记下一回合复查战斗设置");
    if (team_mod.cache(ctx).battle_settings_ok) {
        team_mod.cache(ctx).battle_settings_ok = false;
        team_mod.updateProfile(ctx, team_mod.cache(ctx).*);
    }
}

/// 统一处理点完技能后的确认弹窗/禁用叉号/施放失败弹窗；若技能被拦截且已关闭遮罩返回 true。
fn handleSkillModalOrFailure(
    ctx: *context.Context,
    detect: *detect_mod.Detect,
    profile: card.BattleProfile,
    pos: usize,
    skill: usize,
    cd_row: ?*[3]i32,
) bool {
    const dlg = detect.checkSkillConfirmDialog();
    if (dlg.state == .confirm) {
        if (dlg.confirm_pt) |pt| {
            tapPoint(ctx, pt);
            _ = ctx.sleepMs(if (profile == .fast) 120 else 200);
            refreshOrLog(ctx);
        }
    } else if (dlg.state == .already_used) {
        if (dlg.close_pt) |pt| {
            tapPoint(ctx, pt);
            _ = ctx.sleepMs(120);
        }
        if (cd_row) |row| {
            if (dlg.cannot_act) {
                row.* = .{ 1, 1, 1 };
                ctx.techLogf("warn", "从者{}处于无法行动状态，本回合跳过其余技能", .{pos + 1});
            } else {
                row[skill] = 1;
            }
        }
        return true;
    }
    if (detect.findSkillModalClose()) |xp| {
        ctx.techLogf("warn", "从者{}技能{}不可用(X)，关闭弹窗", .{ pos + 1, skill + 1 });
        tapPoint(ctx, xp);
        _ = ctx.sleepMs(120);
        if (cd_row) |row| row[skill] = 1;
        return true;
    }
    if (detect.isSkillCastFailed()) {
        ctx.techLogf("warn", "从者{}技能{}施放失败", .{ pos + 1, skill + 1 });
        if (cd_row) |row| row[skill] = 1;
        keys.tapCenter(ctx, keys.cancelRect());
        _ = ctx.sleepMs(120);
        return true;
    }
    return false;
}

/// 等待攻击按钮回到视野，并处理可能延迟弹出的「技能使用」或详情叉号遮罩（绝不带弹窗退出）。
fn waitTurnBeginFast(ctx: *context.Context, detect: *detect_mod.Detect, profile: card.BattleProfile) void {
    const poll: u64 = if (profile == .fast) 55 else 110;
    const settle: u64 = if (profile == .fast) 0 else 80;
    _ = ctx.sleepMs(if (profile == .fast) 55 else 200);
    var ticks: usize = 0;
    while (ticks < 300 and !ctx.isCancelled()) : (ticks += 1) {
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(poll);
            continue;
        };
        const dlg = detect.checkSkillConfirmDialog();
        if (dlg.state == .confirm) {
            if (dlg.confirm_pt) |pt| {
                tapPoint(ctx, pt);
                _ = ctx.sleepMs(95);
                accelerateSkillAnim(ctx, profile);
                continue;
            }
        } else if (dlg.state == .already_used) {
            if (dlg.close_pt) |pt| {
                tapPoint(ctx, pt);
                _ = ctx.sleepMs(110);
                continue;
            }
        }
        if (detect.findSkillModalClose()) |xp| {
            tapPoint(ctx, xp);
            _ = ctx.sleepMs(110);
            continue;
        }
        if (detect.findEnemyStatusClose()) |xp| {
            ctx.techLog("warn", "等待回合界面期间检测到状态弹窗（敌方状态变化/从者状态），点击叉号关闭");
            tapPoint(ctx, xp);
            _ = ctx.sleepMs(110);
            continue;
        }
        if (detect.isTurnBegin()) break;
        if (ticks > 0 and ticks % 3 == 0) {
            keys.tapCenter(ctx, keys.backRect());
        }
        _ = ctx.sleepMs(poll);
    }
    if (settle > 0) _ = ctx.sleepMs(settle);
}

/// 点完 Attack 后动态等待指令卡入场，返回是否真正见到指令卡（可选回传等待轮询次数用于性能分析）。
fn waitCommandCardsWithTries(ctx: *context.Context, detect: *detect_mod.Detect, profile: card.BattleProfile, tries_out: ?*usize) bool {
    _ = ctx.sleepMs(if (profile == .fast) 420 else 950);
    const poll: u64 = if (profile == .fast) 55 else 110;
    var tries: usize = 0;
    var visible = false;
    var attack_retaps: usize = 0;
    while (tries < 24 and !ctx.isCancelled()) : (tries += 1) {
        refreshOrLog(ctx);
        if (detect.areCommandCardsVisible()) {
            visible = true;
            break;
        }
        // 攻击点击偶尔被动画吞掉：仍停在回合开始界面时重点，避免干等 20s。
        if (tries >= 6 and tries % 6 == 0 and attack_retaps < 2 and detect.isTurnBegin()) {
            ctx.techLog("warn", "等待选卡期间仍在回合开始界面，重点攻击");
            tapAttack(ctx, detect);
            attack_retaps += 1;
        }
        // 选目标时误触敌人详情按钮会弹「状态变化详细」，挡住选卡界面；
        // 每隔几次轮询检查并关闭，避免白等约 20s。
        if (tries % 4 == 0) {
            if (detect.findEnemyStatusClose()) |xp| {
                ctx.techLog("warn", "检测到状态弹窗（敌方状态变化/从者状态），关闭后继续等选卡");
                tapPoint(ctx, xp);
                _ = ctx.sleepMs(120);
                continue;
            }
        }
        _ = ctx.sleepMs(poll);
    }
    if (tries_out) |p| p.* = tries + 1;
    if (!visible) return false;
    // 等顶部宝具卡与「宝具封印 / 角色封印」遮罩落定并重采最新帧，避免读取滑入半帧。
    _ = ctx.sleepMs(if (profile == .fast) 130 else 220);
    refreshOrLog(ctx);
    return detect.areCommandCardsVisible();
}

/// 点击攻击按钮并确认已进入选卡界面；若被延迟弹窗拦截则先关弹窗重试一次（严禁未进选卡就点卡位）。
fn enterCommandCardsWithTries(ctx: *context.Context, detect: *detect_mod.Detect, profile: card.BattleProfile, tries_out: ?*usize) bool {
    tapAttack(ctx, detect);
    if (waitCommandCardsWithTries(ctx, detect, profile, tries_out)) return true;
    refreshOrLog(ctx);
    const dlg = detect.checkSkillConfirmDialog();
    if (dlg.state == .already_used) {
        if (dlg.close_pt) |pt| {
            tapPoint(ctx, pt);
            _ = ctx.sleepMs(140);
            refreshOrLog(ctx);
        }
    } else if (detect.findSkillModalClose()) |xp| {
        tapPoint(ctx, xp);
        _ = ctx.sleepMs(140);
        refreshOrLog(ctx);
    }
    if (detect.isTurnBegin()) {
        tapAttack(ctx, detect);
        if (waitCommandCardsWithTries(ctx, detect, profile, tries_out)) return true;
    }
    ctx.techLog("warn", "未能进入选卡界面，跳过本拍选卡交由主循环恢复");
    return false;
}

fn enterCommandCards(ctx: *context.Context, detect: *detect_mod.Detect, profile: card.BattleProfile) bool {
    return enterCommandCardsWithTries(ctx, detect, profile, null);
}

/// 等待回到回合开始界面（兼容保留），内部走加速等待。
fn waitTurnBegin(ctx: *context.Context, detect: *detect_mod.Detect) void {
    waitTurnBeginFast(ctx, detect, .safe);
}

fn refreshOrLog(ctx: *context.Context) void {
    _ = ctx.refresh() catch |err| ctx.techLogf("warn", "截图失败: {s}", .{@errorName(err)});
}

fn stageGate(skill_stage: i32, stage_total: i64, stage: i64, stage_turn_of_skill: i32, stage_turn: i64) bool {
    const left: i64 = (@min(@as(i64, skill_stage), stage_total) << 8) | @as(i64, @intCast(@max(0, stage_turn_of_skill)));
    const right: i64 = (stage << 8) | stage_turn;
    return left <= right;
}

// ---- Classic 配置表 ----

pub const SkillInfo = struct { stage: i32 = 0, turn: i32 = 0, target: i32 = 0, prio: i32 = 7 };
pub const HouguInfo = struct { stage: i32 = 1, prio: i32 = 7 };
pub const MasterSkillInfo = struct {
    stage: i32 = 0,
    turn: i32 = 0,
    target: i32 = 0,
    prio: i32 = 7,
    /// 换人服字段（仅第 3 技能有意义）：from/to 为 1 起槽位号，0=不换。
    swap_from: i32 = 0,
    swap_to: i32 = 0,
};

pub const ClassicConfig = struct {
    skill_info: [6][3]SkillInfo = .{
        .{ .{}, .{}, .{} }, .{ .{}, .{}, .{} }, .{ .{}, .{}, .{} },
        .{ .{}, .{}, .{} }, .{ .{}, .{}, .{} }, .{ .{}, .{}, .{} },
    },
    master_skill: [3]MasterSkillInfo = .{ .{}, .{}, .{} },
    hougu_info: [6]HouguInfo = .{ .{}, .{}, .{}, .{}, .{}, .{} },
    /// 助战从者技能覆盖（friendInfo[0]，-1=用本体表）。
    friend_skill: [3][4]i32 = .{
        .{ -1, -1, -1, -1 }, .{ -1, -1, -1, -1 }, .{ -1, -1, -1, -1 },
    },
    friend_hougu: [2]i32 = .{ -1, -1 },
};

/// 解析 farm 的 skills JSON（分节整数扫描，键序固定为 skillInfo/masterSkill/houguInfo/friendSkill/friendHougu）。
/// 结构对齐 FGO-py 表：skillInfo[6][3][stage,turn,target,prio]、
/// masterSkill 每项 4 元 [stage,turn,target,prio] 或第 3 项 5 元 [stage,turn,from,to,prio]、
/// houguInfo[6][stage,prio]、friendSkill[3][4]、friendHougu[2]。缺节保持默认。
pub fn parseClassicConfig(alloc: std.mem.Allocator, json: []const u8) ClassicConfig {
    var cfg = ClassicConfig{};
    const sections = [_][]const u8{ "skillInfo", "masterSkill", "houguInfo", "friendSkill", "friendHougu" };
    var spans: [sections.len]?[]const u8 = @splat(null);
    for (sections, 0..) |key, si| {
        const pat = std.fmt.allocPrint(alloc, "\"{s}\"", .{key}) catch continue;
        defer alloc.free(pat);
        const start = std.mem.indexOf(u8, json, pat) orelse continue;
        var end: usize = json.len;
        for (sections[si + 1 ..]) |next_key| {
            const np = std.fmt.allocPrint(alloc, "\"{s}\"", .{next_key}) catch continue;
            defer alloc.free(np);
            if (std.mem.indexOf(u8, json[start + pat.len ..], np)) |rel| {
                end = @min(end, start + pat.len + rel);
            }
        }
        spans[si] = json[start + pat.len .. end];
    }
    const intsOf = struct {
        fn call(a: std.mem.Allocator, text: []const u8) []i32 {
            var list: std.ArrayList(i32) = .empty;
            var i: usize = 0;
            while (i < text.len) {
                const c = text[i];
                if (c == '-' or (c >= '0' and c <= '9')) {
                    const begin = i;
                    i += 1;
                    while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
                    if (std.fmt.parseInt(i32, text[begin..i], 10)) |v| {
                        list.append(a, v) catch break;
                    } else |_| {}
                } else {
                    i += 1;
                }
            }
            return list.toOwnedSlice(a) catch &.{};
        }
    };
    if (spans[0]) |text| {
        const ints = intsOf.call(alloc, text);
        defer alloc.free(ints);
        var k: usize = 0;
        for (&cfg.skill_info) |*row| {
            for (row) |*s| {
                if (k + 3 < ints.len) {
                    s.* = .{ .stage = ints[k], .turn = ints[k + 1], .target = ints[k + 2], .prio = ints[k + 3] };
                    k += 4;
                }
            }
        }
    }
    if (spans[1]) |text| {
        // 项内分组解析（每项 4 或 5 元）：按一层子数组切分。
        const groups = splitGroups(alloc, text);
        defer {
            for (groups) |g| alloc.free(g);
            alloc.free(groups);
        }
        for (groups, 0..) |g, mi| {
            if (mi >= 3) break;
            if (g.len >= 5) {
                cfg.master_skill[mi] = .{
                    .stage = g[0],
                    .turn = g[1],
                    .target = 0,
                    .swap_from = g[2],
                    .swap_to = g[3],
                    .prio = g[4],
                };
            } else if (g.len >= 4) {
                cfg.master_skill[mi] = .{ .stage = g[0], .turn = g[1], .target = g[2], .prio = g[3] };
            }
        }
    }
    if (spans[2]) |text| {
        const ints = intsOf.call(alloc, text);
        defer alloc.free(ints);
        var k: usize = 0;
        for (&cfg.hougu_info) |*h| {
            if (k + 1 < ints.len) {
                h.* = .{ .stage = ints[k], .prio = ints[k + 1] };
                k += 2;
            }
        }
    }
    if (spans[3]) |text| {
        const ints = intsOf.call(alloc, text);
        defer alloc.free(ints);
        var k: usize = 0;
        for (&cfg.friend_skill) |*row| {
            for (row) |*v| {
                if (k < ints.len) {
                    v.* = ints[k];
                    k += 1;
                }
            }
        }
    }
    if (spans[4]) |text| {
        const ints = intsOf.call(alloc, text);
        defer alloc.free(ints);
        if (ints.len >= 2) cfg.friend_hougu = .{ ints[0], ints[1] };
    }
    return cfg;
}

/// 顶层数组内的子数组分组（返回每组整数列表；所有权归调用方）。
fn splitGroups(alloc: std.mem.Allocator, text: []const u8) [][]i32 {
    var groups: std.ArrayList([]i32) = .empty;
    errdefer {
        for (groups.items) |g| alloc.free(g);
        groups.deinit(alloc);
    }
    var depth: i32 = 0;
    var cur: std.ArrayList(i32) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if (c == '[') {
            depth += 1;
            if (depth == 2) {
                cur = .empty;
            }
            i += 1;
        } else if (c == ']') {
            if (depth == 2) {
                groups.append(alloc, cur.toOwnedSlice(alloc) catch return groups.toOwnedSlice(alloc) catch &.{}) catch return groups.toOwnedSlice(alloc) catch &.{};
            }
            depth -= 1;
            i += 1;
        } else if (c == '-' or (c >= '0' and c <= '9')) {
            const begin = i;
            i += 1;
            while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
            if (depth >= 2) {
                if (std.fmt.parseInt(i32, text[begin..i], 10)) |v| cur.append(alloc, v) catch {} else |_| {}
            }
        } else {
            i += 1;
        }
    }
    cur.deinit(alloc);
    return groups.toOwnedSlice(alloc) catch &.{};
}

// ---- ClassicTurn ----

pub const ClassicTurn = struct {
    cfg: ClassicConfig = .{},
    detect: detect_mod.Detect,
    profile: card.BattleProfile = .fast,
    stage: i64 = 0,
    stage_turn: i64 = 0,
    stage_total: i64 = 0,
    /// 逻辑槽位内容（配置表下标序）：0..5 为配置槽，>=6 视为已阵亡。
    servant: [3]i32 = .{ 0, 1, 2 },
    order_change: [6]usize = .{ 0, 1, 2, 3, 4, 5 },
    friend: [3]bool = .{ false, false, false },
    countdown_s: [3][3]i32 = .{ .{ 0, 0, 0 }, .{ 0, 0, 0 }, .{ 0, 0, 0 } },
    countdown_m: [3]i32 = .{ 0, 0, 0 },
    speed_checked: bool = false,

    pub fn init(ctx: *context.Context, cfg: ClassicConfig) ClassicTurn {
        return .{ .cfg = cfg, .detect = detect_mod.Detect.init(ctx) };
    }

    pub fn deinit(self: *ClassicTurn) void {
        self.detect.deinit();
    }

    fn getSkillInfo(self: *const ClassicTurn, pos: usize, skill: usize, arg: usize) i32 {
        if (self.friend[pos]) {
            const fv = self.cfg.friend_skill[skill][arg];
            if (fv >= 0) return fv;
        }
        const s = self.cfg.skill_info[self.order_change[@intCast(self.servant[pos])]][skill];
        return switch (arg) {
            0 => s.stage,
            1 => s.turn,
            2 => s.target,
            else => s.prio,
        };
    }
    fn getHouguInfo(self: *const ClassicTurn, pos: usize, arg: usize) i32 {
        if (self.friend[pos]) {
            const fv = self.cfg.friend_hougu[arg];
            if (fv >= 0) return fv;
        }
        const h = self.cfg.hougu_info[self.order_change[@intCast(self.servant[pos])]];
        return if (arg == 0) h.stage else h.prio;
    }

    /// 一回合（源 __call__）：更新波次/回合计数与阵亡，再技能→攻击→选卡。
    pub fn runTurn(self: *ClassicTurn, turn_no: i64) void {
        const ctx = self.detect.ctx;
        if (ctx.frame() == null) refreshOrLog(ctx);
        const stage_new = self.detect.getStage();
        if (stage_new >= 0 and stage_new != self.stage) {
            self.stage_turn = 0;
        }
        if (stage_new >= 0) self.stage = stage_new;
        self.stage_turn = 1 + self.stage_turn;
        for (&self.friend, 0..) |*f, i| f.* = self.detect.isServantFriend(i);
        if (turn_no == 1) {
            self.detect.setupServantDead(self.friend);
            const total = self.detect.getStageTotal();
            if (total >= 0) self.stage_total = total;
            for (&self.servant, 0..3) |*sv, i| {
                if (sv.* >= 6 or self.detect.getFieldServantClassRank(i) == null) sv.* = 6;
            }
        } else {
            for (0..3) |i| {
                if (self.servant[i] < 6 and self.detect.isServantDead(i, self.friend[i])) {
                    const mx = @max(self.servant[0], @max(self.servant[1], self.servant[2]));
                    self.servant[i] = mx + 1;
                    self.countdown_s[i] = .{ 0, 0, 0 };
                    self.detect.updateServantWatch(i, self.friend[i]);
                }
            }
        }
        ctx.techLogf("info", "回合 {d} 波次 {d}-{d} 槽位 {},{},{}", .{ turn_no, self.stage, self.stage_turn, self.servant[0], self.servant[1], self.servant[2] });
        if (self.stage_turn == 1) _ = self.detect.setupEnemyGrid();
        ensureBattleSettingsOptimal(ctx, &self.detect);
        self.dispatchSkill();
        if (enterCommandCards(ctx, &self.detect, self.profile)) {
            self.selectCard();
        }
    }

    fn dispatchSkill(self: *ClassicTurn) void {
        const ctx = self.detect.ctx;
        for (&self.countdown_s) |*row| {
            for (row) |*v| v.* = @max(0, v.* - 1);
        }
        for (&self.countdown_m) |*v| v.* = @max(0, v.* - 1);
        while (!ctx.isCancelled()) {
            // 收集候选并取优先级最小者（源 min 按 prio；并列取先遇到的从者技能）。
            var best_prio: i32 = std.math.maxInt(i32);
            var best_kind: ?enum { servant, master } = null;
            var best_pos: usize = 0;
            var best_skill: usize = 0;
            for (0..3) |pos| {
                if (self.servant[pos] >= 6) continue;
                for (0..3) |skill| {
                    if (self.countdown_s[pos][skill] != 0) continue;
                    const t = self.getSkillInfo(pos, skill, 0);
                    if (t == 0) continue;
                    if (!stageGate(t, self.stage_total, self.stage, self.getSkillInfo(pos, skill, 1), self.stage_turn)) continue;
                    if (!self.detect.isSkillReady(pos, skill)) continue;
                    const prio = self.getSkillInfo(pos, skill, 3);
                    if (prio < best_prio) {
                        best_prio = prio;
                        best_kind = .servant;
                        best_pos = pos;
                        best_skill = skill;
                    }
                }
            }
            for (0..3) |mi| {
                if (self.countdown_m[mi] != 0) continue;
                const m = self.cfg.master_skill[mi];
                if (m.stage == 0) continue;
                if (!stageGate(m.stage, self.stage_total, self.stage, m.turn, self.stage_turn)) continue;
                if (m.prio < best_prio) {
                    best_prio = m.prio;
                    best_kind = .master;
                    best_pos = mi;
                }
            }
            const kind = best_kind orelse break;
            switch (kind) {
                .servant => self.castServantSkill(best_pos, best_skill),
                .master => self.castMasterSkill(best_pos),
            }
            accelerateSkillAnim(ctx, self.profile);
            waitTurnBeginFast(ctx, &self.detect, self.profile);
        }
    }

    fn castServantSkill(self: *ClassicTurn, pos: usize, skill: usize) void {
        const ctx = self.detect.ctx;
        keys.tapCenter(ctx, keys.servantSkillRect(pos, skill));
        _ = ctx.sleepMs(if (self.profile == .fast) 140 else 300);
        refreshOrLog(ctx);
        if (handleSkillModalOrFailure(ctx, &self.detect, self.profile, pos, skill, &self.countdown_s[pos])) return;
        if (self.detect.getSkillTargetCount() > 0) {
            const tgt: usize = @intCast(@max(0, @min(3, self.getSkillInfo(pos, skill, 2))));
            _ = tapSkillTarget(ctx, &self.detect, tgt);
            _ = ctx.sleepMs(if (self.profile == .fast) 80 else 150);
        }
    }

    fn castMasterSkill(self: *ClassicTurn, skill: usize) void {
        const ctx = self.detect.ctx;
        const m = self.cfg.master_skill[skill];
        self.countdown_m[skill] = 15;
        keys.tapCenter(ctx, keys.masterSkillRect(0));
        _ = ctx.sleepMs(300);
        keys.tapCenter(ctx, keys.masterSkillRect(skill + 1));
        _ = ctx.sleepMs(300);
        if (skill == 2 and m.swap_to != 0) {
            refreshOrLog(ctx);
            const from_slot = m.swap_from - 1;
            const to_slot = m.swap_to - 1;
            if (from_slot < 0 or from_slot > 5 or to_slot < 0 or to_slot > 5) {
                keys.tapCenter(ctx, keys.backRect());
                _ = ctx.sleepMs(300);
                return;
            }
            const in_servant = self.servant[0] == from_slot or self.servant[1] == from_slot or self.servant[2] == from_slot;
            const to_in = self.servant[0] == to_slot or self.servant[1] == to_slot or self.servant[2] == to_slot;
            if (!in_servant or to_in) {
                keys.tapCenter(ctx, keys.backRect());
                _ = ctx.sleepMs(300);
                return;
            }
            const p: usize = for (self.servant, 0..) |sv, i| {
                if (sv == from_slot) break i;
            } else 0;
            keys.tapCenter(ctx, keys.orderSlotRect(p));
            _ = ctx.sleepMs(300);
            // to_slot 为 0..5 物理编队槽位（后排 3..5），不再减 mx 避免错位或减员后钳位到 0。
            const second_idx: usize = @intCast(to_slot);
            keys.tapCenter(ctx, keys.orderSlotRect(second_idx));
            _ = ctx.sleepMs(300);
            keys.tapCenter(ctx, keys.orderConfirmRect());
            _ = ctx.sleepMs(2600);
            std.mem.swap(usize, &self.order_change[@intCast(@as(usize, @intCast(@max(0, from_slot))))], &self.order_change[@intCast(@as(usize, @intCast(@max(0, to_slot))))]);
            keys.tapCenter(ctx, keys.backRect());
            _ = ctx.sleepMs(2300);
            waitTurnBegin(ctx, &self.detect);
            for (&self.friend, 0..) |*f, i| f.* = self.detect.isServantFriend(i);
            self.detect.setupServantDead(self.friend);
        } else {
            // 必须先取点完御主技能后的新帧，再判是否弹出选人框；旧帧仍是回合开始界面，
            // 会把需要选目标的御主技能当成无目标技能而漏点目标（画面已变但后端停在旧帧）。
            refreshOrLog(ctx);
            if (self.detect.getSkillTargetCount() > 0) {
                const tgt: usize = @intCast(@max(0, @min(3, m.target)));
                _ = tapSkillTarget(ctx, &self.detect, tgt);
                _ = ctx.sleepMs(300);
            }
        }
    }

    /// 选卡执行（源 ClassicTurn.selectCard）：宝具就绪走 NP 优先填位；
    /// 否则 card.chooseCards 后逐键点击（序列含剩余卡，源 perform 全序列）。
    pub fn selectCard(self: *ClassicTurn) void {
        const ctx = self.detect.ctx;
        ensureBattleSpeed2x(ctx, &self.detect, &self.speed_checked);
        const ready_flags = self.detect.isHouguReadyAtCards();
        var np_ready = [_]bool{ false, false, false };
        for (0..3) |i| {
            if (self.servant[i] >= 6 or !ready_flags[i]) continue;
            const t = self.getHouguInfo(i, 0);
            if (t != 0 and self.stage >= @min(@as(i64, t), self.stage_total)) np_ready[i] = true;
        }
        const any_np = np_ready[0] or np_ready[1] or np_ready[2];
        if (any_np or self.stage_turn == 1) {
            var target: usize = 0;
            var best_hp: i64 = std.math.minInt(i64);
            const hps = self.detect.getEnemyHpAll();
            for (hps, 0..) |hp, i| {
                if (hp > best_hp) {
                    best_hp = hp;
                    target = i;
                }
            }
            _ = ensureEnemyTargeted(ctx, &self.detect, target);
            _ = ctx.sleepMs(if (self.profile == .fast) 60 else 120);
        }
        var seq_buf: [8]u8 = undefined;
        var seq_len: usize = 0;
        if (any_np) {
            // NP 位按 prio 升序（稳定排序：插入排序，同 prio 保槽位序）。
            var order = [_]usize{ 0, 1, 2 };
            var a: usize = 1;
            while (a < 3) : (a += 1) {
                var b: usize = a;
                while (b > 0 and np_ready[order[b]] and (!np_ready[order[b - 1]] or self.getHouguInfo(order[b], 1) < self.getHouguInfo(order[b - 1], 1))) : (b -= 1) {
                    std.mem.swap(usize, &order[b - 1], &order[b]);
                }
            }
            for (order) |pos| {
                if (!np_ready[pos]) continue;
                seq_buf[seq_len] = '6' + @as(u8, @intCast(pos));
                seq_len += 1;
            }
            // 手卡按单卡分降序（稳定）。
            const colors = self.detect.getCardColor();
            const resists = self.detect.getCardResist();
            const crits = self.detect.getCardCriticalRate();
            const sealed = self.detect.isCardSealed();
            var card_order = [_]usize{ 0, 1, 2, 3, 4 };
            var x: usize = 1;
            while (x < 5) : (x += 1) {
                var y: usize = x;
                while (y > 0 and singleScore(colors, resists, crits, sealed, card_order[y]) > singleScore(colors, resists, crits, sealed, card_order[y - 1])) : (y -= 1) {
                    std.mem.swap(usize, &card_order[y - 1], &card_order[y]);
                }
            }
            for (card_order) |idx| {
                if (seq_len >= 3) break;
                seq_buf[seq_len] = '1' + @as(u8, @intCast(idx));
                seq_len += 1;
            }
        } else {
            scoreAndTapCards(ctx, &self.detect, self.profile);
            return;
        }
        tapSelectedOnly(ctx, seq_buf[0..@min(3, seq_len)], self.profile);
    }
};

/// 评分选卡（Classic 无宝具分支与 Plan 回落共用）：读卡色/相性/暴击/封印/分组，
/// 60 排列打分后按序点卡牌矩形中心。
fn scoreAndTapCards(ctx: *context.Context, detect: *detect_mod.Detect, profile: card.BattleProfile) void {
    const colors = detect.getCardColor();
    const resists = detect.getCardResist();
    const crits = detect.getCardCriticalRate();
    const sealed = detect.isCardSealed();
    const groups = detect.getCardGroup();
    var inputs: [5]card.CardScoreInput = undefined;
    for (&inputs, 0..) |*inp, i| {
        inp.* = .{
            .color = @fromBackingInt(@intCast(colors[i])),
            .resist = @fromBackingInt(@intCast(resists[i])),
            .crit_stars = crits[i],
            .sealed = sealed[i],
            .group = groups[i],
        };
    }
    const combo = card.chooseCards(inputs);
    ctx.techLogf("info", "选卡 {d}{d}{d}", .{ combo[0] + 1, combo[1] + 1, combo[2] + 1 });
    const pick_delay: u64 = if (profile == .fast) 110 else 180;
    for (combo, 0..) |idx, i| {
        keys.tapCenter(ctx, keys.cardRect(idx));
        if (i + 1 < combo.len) _ = ctx.sleepMs(pick_delay);
    }
    _ = ctx.sleepMs(if (profile == .fast) 40 else 90);
}

/// 选卡停滞兜底恢复：只点普通指令卡（绝不点宝具）。首轮按评分补前三张，后续逐张补全其余卡。
pub fn recoverCardSelection(ctx: *context.Context, detect: *detect_mod.Detect, profile: card.BattleProfile, attempt: usize) void {
    const combo = blk: {
        const colors = detect.getCardColor();
        const resists = detect.getCardResist();
        const crits = detect.getCardCriticalRate();
        const sealed = detect.isCardSealed();
        const groups = detect.getCardGroup();
        var inputs: [5]card.CardScoreInput = undefined;
        for (&inputs, 0..) |*inp, i| {
            inp.* = .{
                .color = @fromBackingInt(@intCast(colors[i])),
                .resist = @fromBackingInt(@intCast(resists[i])),
                .crit_stars = crits[i],
                .sealed = sealed[i],
                .group = groups[i],
            };
        }
        break :blk card.chooseCards(inputs);
    };
    const gap: u64 = if (profile == .fast) 110 else 180;
    if (attempt == 0) {
        ctx.techLogf("info", "选卡兜底补选 {d}{d}{d}", .{ combo[0] + 1, combo[1] + 1, combo[2] + 1 });
        for (combo, 0..) |idx, i| {
            keys.tapCenter(ctx, keys.cardRect(idx));
            if (i + 1 < combo.len) _ = ctx.sleepMs(gap);
        }
    } else {
        ctx.techLog("info", "选卡兜底补全剩余普通卡");
        var used = [_]bool{ false, false, false, false, false };
        for (combo) |idx| used[idx] = true;
        for (0..5) |idx| {
            if (!used[idx]) {
                keys.tapCenter(ctx, keys.cardRect(idx));
                _ = ctx.sleepMs(gap);
            }
        }
        for (combo) |idx| {
            keys.tapCenter(ctx, keys.cardRect(idx));
            _ = ctx.sleepMs(gap);
        }
    }
    _ = ctx.sleepMs(if (profile == .fast) 60 else 100);
}

// ---- PlanTurn（显式技能/宝具/选卡序列，手动顺序扩展） ----

pub const PlanTurn = struct {
    detect: detect_mod.Detect,
    plan: *const plan_mod.Plan,
    profile: card.BattleProfile = .fast,
    speed_checked: bool = false,

    pub fn init(ctx: *context.Context, p: *const plan_mod.Plan) PlanTurn {
        return .{ .detect = detect_mod.Detect.init(ctx), .plan = p };
    }

    pub fn deinit(self: *PlanTurn) void {
        self.detect.deinit();
    }

    fn tapSkillTargetFor(ctx: *context.Context, detect: *detect_mod.Detect, target: i32, fallback_col: usize) void {
        const col: usize = if (target >= 6 and target <= 8) @intCast(target - 6) else fallback_col;
        _ = tapSkillTarget(ctx, detect, col);
    }

    fn castOneSkill(self: *PlanTurn, pos: usize, skill: usize, target: i32) void {
        const ctx = self.detect.ctx;
        keys.tapCenter(ctx, keys.servantSkillRect(pos, skill));
        _ = ctx.sleepMs(if (self.profile == .fast) 260 else 420);
        refreshOrLog(ctx);
        if (handleSkillModalOrFailure(ctx, &self.detect, self.profile, pos, skill, null)) return;
        if (self.detect.getSkillTargetCount() > 0) {
            tapSkillTargetFor(ctx, &self.detect, target, pos);
            _ = ctx.sleepMs(160);
        }
        accelerateSkillAnim(ctx, self.profile);
        waitTurnBeginFast(ctx, &self.detect, self.profile);
    }

    fn runServantSkills(self: *PlanTurn, spec: []const u8, target: i32) void {
        var it = std.mem.splitScalar(u8, spec, ',');
        while (it.next()) |tok_raw| {
            const tok = std.mem.trim(u8, tok_raw, " \t");
            if (tok.len == 0) continue;
            if (std.mem.eql(u8, tok, "all")) {
                // 通配：前排三位依次施放三个技能（不可用的由 X 判定自动跳过）。
                for (0..3) |p| {
                    for (0..3) |s| self.castOneSkill(p, s, target);
                }
                continue;
            }
            const dash = std.mem.indexOfScalar(u8, tok, '-') orelse continue;
            const p = std.fmt.parseInt(i32, tok[0..dash], 10) catch continue;
            const s = std.fmt.parseInt(i32, tok[dash + 1 ..], 10) catch continue;
            if (p < 1 or p > 3 or s < 1 or s > 3) {
                self.detect.ctx.logf("warn", "计划项非法（从者/技能越界）: {s}", .{tok});
                continue;
            }
            self.castOneSkill(@intCast(p - 1), @intCast(s - 1), target);
        }
    }

    fn runMasterSkills(self: *PlanTurn, spec: []const u8) void {
        const ctx = self.detect.ctx;
        var it = std.mem.splitScalar(u8, spec, ',');
        while (it.next()) |tok_raw| {
            const tok = std.mem.trim(u8, tok_raw, " \t");
            if (tok.len == 0) continue;
            const idx = std.fmt.parseInt(i32, tok, 10) catch continue;
            if (idx < 1 or idx > 3) {
                ctx.logf("warn", "计划御主技能越界: {s}", .{tok});
                continue;
            }
            keys.tapCenter(ctx, keys.masterSkillRect(0));
            _ = ctx.sleepMs(300);
            keys.tapCenter(ctx, keys.masterSkillRect(@intCast(idx)));
            _ = ctx.sleepMs(300);
            refreshOrLog(ctx);
            if (self.detect.getSkillTargetCount() > 0) _ = tapSkillTarget(ctx, &self.detect, 0);
            _ = ctx.sleepMs(300);
            accelerateSkillAnim(ctx, self.profile);
            waitTurnBeginFast(ctx, &self.detect, self.profile);
        }
    }

    fn runSwap(self: *PlanTurn, spec: []const u8) void {
        const ctx = self.detect.ctx;
        const tok = std.mem.trim(u8, spec, " \t");
        const dash = std.mem.indexOfScalar(u8, tok, '-') orelse {
            ctx.logf("warn", "计划换人格式非法: {s}", .{tok});
            return;
        };
        const from = std.fmt.parseInt(i32, tok[0..dash], 10) catch return;
        const to = std.fmt.parseInt(i32, tok[dash + 1 ..], 10) catch return;
        if (from < 1 or from > 6 or to < 1 or to > 6) {
            ctx.logf("warn", "计划换人越界: {s}", .{tok});
            return;
        }
        keys.tapCenter(ctx, keys.masterSkillRect(0));
        _ = ctx.sleepMs(240);
        keys.tapCenter(ctx, keys.masterSkillRect(3));
        _ = ctx.sleepMs(240);
        keys.tapCenter(ctx, keys.orderSlotRect(@intCast(from - 1)));
        _ = ctx.sleepMs(200);
        keys.tapCenter(ctx, keys.orderSlotRect(@intCast(to - 1)));
        _ = ctx.sleepMs(200);
        keys.tapCenter(ctx, keys.orderConfirmRect());
        _ = ctx.sleepMs(1800);
        accelerateSkillAnim(ctx, self.profile);
        waitTurnBeginFast(ctx, &self.detect, self.profile);
    }

    pub fn runTurn(self: *PlanTurn, turn_no: i64) void {
        const ctx = self.detect.ctx;
        if (ctx.frame() == null) refreshOrLog(ctx);
        const tp = self.plan.turnFor(turn_no) orelse {
            ctx.techLogf("info", "回合 {d} 无计划，回落评分打法", .{turn_no});
            ensureBattleSettingsOptimal(ctx, &self.detect);
            if (enterCommandCards(ctx, &self.detect, self.profile)) {
                ensureBattleSpeed2x(ctx, &self.detect, &self.speed_checked);
                scoreAndTapCards(ctx, &self.detect, self.profile);
            }
            return;
        };
        ctx.techLogf("info", "回合 {d} 执行计划（技能 {s}，宝具 {d}，卡 {s}）", .{ turn_no, tp.servant_skills, tp.noble_phantasm, tp.cards });
        ensureBattleSettingsOptimal(ctx, &self.detect);
        self.runServantSkills(tp.servant_skills, tp.target);
        self.runMasterSkills(tp.master_skills);
        if (tp.swap_skill.len > 0) self.runSwap(tp.swap_skill);
        if (tp.noble_phantasm > 0) {
            refreshOrLog(ctx);
            const ready = self.detect.isHouguReady();
            const slot: usize = @intCast(tp.noble_phantasm - 1);
            if (ready[slot]) {
                const tgt: usize = if (tp.target >= 6 and tp.target <= 8) @intCast(tp.target - 6) else blk: {
                    var best: usize = 0;
                    var hp: i64 = -1;
                    const hps = self.detect.getEnemyHpAll();
                    for (hps, 0..) |v, i| {
                        if (v > hp) {
                            hp = v;
                            best = i;
                        }
                    }
                    break :blk best;
                };
                _ = ensureEnemyTargeted(ctx, &self.detect, tgt);
                _ = ctx.sleepMs(if (self.profile == .fast) 70 else 160);
                keys.tapCenter(ctx, keys.npRect(slot));
                _ = ctx.sleepMs(if (self.profile == .fast) 100 else 180);
            } else {
                ctx.logf("warn", "计划宝具 {d} 未就绪，跳过（不猜）", .{tp.noble_phantasm});
            }
        }
        if (!enterCommandCards(ctx, &self.detect, self.profile)) return;
        refreshOrLog(ctx);
        ensureBattleSpeed2x(ctx, &self.detect, &self.speed_checked);
        if (tp.cards.len > 0) {
            var it = std.mem.splitScalar(u8, tp.cards, ',');
            var tapped: usize = 0;
            const pick_delay: u64 = if (self.profile == .fast) 110 else 180;
            while (it.next()) |tok_raw| {
                const tok = std.mem.trim(u8, tok_raw, " \t");
                if (tok.len == 0) continue;
                const idx = std.fmt.parseInt(i32, tok, 10) catch continue;
                if (idx < 1 or idx > 5) {
                    ctx.logf("warn", "计划卡下标越界: {s}", .{tok});
                    continue;
                }
                keys.tapCenter(ctx, keys.cardRect(@intCast(idx - 1)));
                tapped += 1;
                if (tapped == 3) break;
                _ = ctx.sleepMs(pick_delay);
            }
            _ = ctx.sleepMs(if (self.profile == .fast) 40 else 90);
        } else {
            scoreAndTapCards(ctx, &self.detect, self.profile);
        }
    }
};

fn singleScore(colors: [5]u8, resists: [8]u8, crits: [5]u8, sealed: [5]bool, idx: usize) f64 {
    // 源：-color*resist*(not sealed)*(1+critical) 的 key（越大越优，排序取负后升序即降序）。
    const cw = card.color_weight[colors[idx]];
    const rw = card.resist_weight[resists[idx]];
    return cw * rw * @as(f64, @floatFromInt(@intFromBool(!sealed[idx]))) * (1.0 + @as(f64, @floatFromInt(crits[idx])) / 10.0);
}

// ---- Turn（状态感知评分） ----

pub const Turn = struct {
    detect: detect_mod.Detect,
    profile: card.BattleProfile = .fast,
    rows: []const tables.ServantRow = &.{},
    meta_rows: []const tables.ServantMetaRow = &.{},
    servant_id: [3]i32 = .{ 0, 0, 0 },
    servant_class: [3]i32 = .{ -1, -1, -1 },
    servant_np_lv: [3]u8 = .{ 1, 1, 1 },
    servant_skill_lv: [3][3]u8 = @splat(.{ 0, 0, 0 }),
    enemy_class: [6]i32 = @splat(-1),
    stage: i64 = 0,
    stage_turn: i64 = 0,
    stage_total: i64 = 0,
    enemy_hp: [6]i64 = @splat(0),
    enemy_name_buf: [6][64]u8 = @splat(@splat(0)),
    enemy_name_len: [6]usize = @splat(0),
    target: usize = 2,
    countdown_s: [3][3]i32 = .{ .{ 0, 0, 0 }, .{ 0, 0, 0 }, .{ 0, 0, 0 } },
    main_carry: usize = 0,
    speed_checked: bool = false,
    /// 全场回合数（runTurn 的 turn_no），不随波次重置；用于「前 N 回合」类机制。
    total_turn: i64 = 0,
    /// 已套用波次覆盖的 stage（0=未套用），避免每回合重复打日志。
    override_applied_stage: i64 = 0,
    directive: strategy_types.BattleDirective = .{},
    prev_enemy_hp: [6]i64 = @splat(0),
    immortal_mask: [6]bool = @splat(false),
    immortal_zero_streak: [6]u8 = @splat(0),
    last_target_damage_check: ?usize = null,
    /// 基础攻略指令（阶段覆盖前）；波次切换时从它恢复，避免覆盖字段跨波次泄漏。
    base_directive: strategy_types.BattleDirective = .{},
    directive_initialized: bool = false,
    variant_resolved: bool = false,
    /// TS 策略运行时（仅命中策略时设置；无 hook 的策略不会触发 JS 调用）。
    strategy: ?*strategy_runtime.Runtime = null,
    /// 当前波次 onWaveStart 返回的 patch（重放到本波次结束；切片由 Runtime arena 持有）。
    wave_patch: ?strategy_types.DirectivePatch = null,
    wave_patch_stage: i64 = -1,
    /// 单/双骑限编自适应：需跨回合保留，不能被波次覆盖重置丢失。
    limited_adaptive: bool = false,
    belief: battle_belief.BattleBelief = .{},
    battle_rows: []const battlemeta.ServantBattleMeta = &.{},
    mc_rows: []const battlemeta.MysticCodeMeta = &.{},
    master_used_turn: [3]i64 = .{ -1, -1, -1 },
    order_changed: bool = false,

    const TurnState = struct {
        np: [3]i64 = .{ 0, 0, 0 },
        hp: [3]i64 = .{ 999999, 999999, 999999 },
        hp_scanned: bool = false,
        enemy_hp_max: i64 = 0,
        enemy_hp_sum: i64 = 0,
        enemy_alive: usize = 0,
        hp_readable: bool = false,
        enemy_np_full: bool = false,
        enemy_np_scanned: bool = false,
        waves_left: i64 = 0,
        is_final_wave: bool = false,
    };

    const SkillDecision = struct {
        target_slot: usize = 0,
        prio: i32 = 999,
        untargeted_known: bool = false,
        is_control: bool = false,
        /// 敌方单体技能（target_kind==2）的目标敌位；null 表示不是选敌技能。
        enemy_target: ?usize = null,
    };

    const EvalContext = struct {
        multi_kill: bool = false,
        prefers_np_recharge: bool = false,
        first_buster: bool = false,
        /// 同色三连携优先（邪龙小姐测验逐色解除耐性）。
        prefer_same_color_chain: bool = false,
        /// 指定三卡色序（如 .{2,0,2} = Buster-Arts-Buster Brave 链）。
        preferred_combo: ?[3]u8 = null,
        servant_atk: [3]i32 = .{ 10000, 10000, 10000 },
        /// 终波/残血低血收尾：提高 Buster/暴击权重。
        finish_low_hp: bool = false,
    };

    fn parseCardCombo(raw: []const u8) ?[3]u8 {
        if (raw.len != 3) return null;
        var out: [3]u8 = .{ 0, 0, 0 };
        for (raw, 0..) |c, i| {
            if (c < '0' or c > '2') return null;
            out[i] = c - '0';
        }
        return out;
    }

    pub fn init(ctx: *context.Context) Turn {
        return .{ .detect = detect_mod.Detect.init(ctx) };
    }

    pub fn deinit(self: *Turn) void {
        self.detect.deinit();
    }

    fn ensureRows(self: *Turn) void {
        if (self.rows.len == 0) self.rows = tables.getServantData();
        if (self.meta_rows.len == 0) self.meta_rows = tables.getServantMeta();
        if (self.battle_rows.len == 0) self.battle_rows = battlemeta.getBattleMeta();
        if (self.mc_rows.len == 0) self.mc_rows = battlemeta.getMysticCodes();
    }

    fn rowOf(self: *const Turn, pos: usize) ?*const tables.ServantRow {
        if (self.servant_id[pos] == 0) return null;
        return tables.lookupServant(self.servant_id[pos]);
    }

    fn metaOf(self: *const Turn, pos: usize) ?*const tables.ServantMetaRow {
        if (self.servant_id[pos] == 0) return null;
        return tables.lookupServantMeta(self.servant_id[pos]);
    }

    fn battleMetaOf(self: *const Turn, pos: usize) ?*const battlemeta.ServantBattleMeta {
        if (self.servant_id[pos] == 0 or self.battle_rows.len == 0) return null;
        return battlemeta.lookupBattleMeta(self.servant_id[pos]);
    }

    fn currentMysticCode(self: *const Turn) ?*const battlemeta.MysticCodeMeta {
        if (std.mem.eql(u8, self.directive.limited_mystic_code, "ares")) return &battlemeta.ares_mystic_code;
        const mc_id = team_mod.cache(self.detect.ctx).mystic_code_id;
        if (mc_id <= 0 or self.mc_rows.len == 0) return null;
        return battlemeta.lookupMysticCode(mc_id);
    }

    /// 把逻辑槽位（0..2）映射为当前实际可点击的友方目标列下标。
    /// 前排减员/单双骑时目标列只包含存活/在场槽位，不能直接用槽位号当列号。
    fn allyTargetColumn(self: *const Turn, slot: usize) usize {
        const active = [3]bool{ self.slotActive(0), self.slotActive(1), self.slotActive(2) };
        return battle_planner.targetColumnForActive(active, slot);
    }

    fn activeFrontCount(self: *const Turn) usize {
        var n: usize = 0;
        for (0..3) |i| {
            if (self.slotActive(i)) n += 1;
        }
        return n;
    }

    fn npTypeOf(self: *const Turn, pos: usize) u8 {
        if (self.metaOf(pos)) |m| return m.np_type;
        if (self.rowOf(pos)) |r| return @intCast(std.math.clamp(r.np[0], 0, 2));
        return 1;
    }

    fn atkOf(self: *const Turn, pos: usize) i32 {
        if (self.metaOf(pos)) |m| return m.atk;
        return 10000;
    }

    fn slotActive(self: *const Turn, pos: usize) bool {
        return self.servant_id[pos] != 0 or self.servant_class[pos] >= 0;
    }

    /// 按当前波次应用指令覆盖（同一标题下不同波机制不同，如阎魔帐 2/3 与 3/3）。
    /// 每次从基础指令恢复再套用覆盖，禁止覆盖字段跨波次累计污染。
    fn applyStageDirective(self: *Turn) void {
        if (!self.directive_initialized) {
            self.base_directive = self.directive;
            self.directive_initialized = true;
        }
        self.directive = self.base_directive;
        if (self.limited_adaptive) {
            self.directive.force_safe = true;
            self.directive.prefer_arts_charge = true;
            self.directive.no_wave_hold = true;
            self.directive.focus_danger_np = true;
        }
        var applied = false;
        for (self.directive.stage_overrides) |o| {
            if (o.stage != self.stage) continue;
            self.directive.target_mode = o.target_mode;
            if (o.force_safe) |v| self.directive.force_safe = v;
            if (o.prefer_arts_charge) |v| self.directive.prefer_arts_charge = v;
            if (o.no_wave_hold) |v| self.directive.no_wave_hold = v;
            if (o.allow_support_np) |v| self.directive.allow_support_np = v;
            if (o.detect_immortal_boss) |v| self.directive.detect_immortal_boss = v;
            if (o.focus_danger_np) |v| self.directive.focus_danger_np = v;
            if (o.avoid_aoe_when_adds) |v| self.directive.avoid_aoe_when_adds = v;
            if (o.focus_immortal_for_guts) |v| self.directive.focus_immortal_for_guts = v;
            if (o.prefer_same_color_chain) |v| self.directive.prefer_same_color_chain = v;
            if (o.protect_support) |v| self.directive.protect_support = v;
            if (o.max_skills_per_turn) |v| self.directive.max_skills_per_turn = v;
            if (o.hold_np_turns) |v| self.directive.hold_np_turns = v;
            if (o.avoid_buff_skills) |v| self.directive.avoid_buff_skills = v;
            if (o.disable_master_skills) |v| self.directive.disable_master_skills = v;
            if (o.buff_remove_on_boss) |v| self.directive.buff_remove_on_boss = v;
            if (o.sync_buff_with_np) |v| self.directive.sync_buff_with_np = v;
            if (o.card_combo) |v| self.directive.card_combo = v;
            applied = true;
            break;
        }
        if (self.limited_adaptive) {
            // 限编自适应优先级高于普通关卡基础值（覆盖项显式关闭时仍尊重覆盖）
            if (!applied) {
                self.directive.force_safe = true;
                self.directive.prefer_arts_charge = true;
                self.directive.no_wave_hold = true;
                self.directive.focus_danger_np = true;
            }
        }
        // TS 波次 hook 覆盖静态规则/阶段覆盖，重放到本波次结束。
        if (self.wave_patch) |wp| {
            if (self.wave_patch_stage == self.stage) _ = strategy_types.applyPatch(&self.directive, wp);
        }
        if (self.override_applied_stage != self.stage) {
            self.override_applied_stage = self.stage;
            if (applied) {
                self.detect.ctx.techLogf("info", "波次 {d} 套用攻略波次覆盖: {s} / {s}", .{
                    self.stage, @tagName(self.directive.target_mode), self.directive.guide_name,
                });
            }
        }
    }

    fn applyVariantOverrides(self: *Turn, v: strategy_types.RuleVariant) void {
        if (v.target_mode) |x| self.base_directive.target_mode = x;
        if (v.force_safe) |x| self.base_directive.force_safe = x;
        if (v.prefer_arts_charge) |x| self.base_directive.prefer_arts_charge = x;
        if (v.no_wave_hold) |x| self.base_directive.no_wave_hold = x;
        if (v.allow_support_np) |x| self.base_directive.allow_support_np = x;
        if (v.detect_immortal_boss) |x| self.base_directive.detect_immortal_boss = x;
        if (v.focus_danger_np) |x| self.base_directive.focus_danger_np = x;
        if (v.avoid_aoe_when_adds) |x| self.base_directive.avoid_aoe_when_adds = x;
        if (v.focus_immortal_for_guts) |x| self.base_directive.focus_immortal_for_guts = x;
        if (v.prefer_same_color_chain) |x| self.base_directive.prefer_same_color_chain = x;
        if (v.protect_support) |x| self.base_directive.protect_support = x;
        if (v.max_skills_per_turn) |x| self.base_directive.max_skills_per_turn = x;
        if (v.hold_np_turns) |x| self.base_directive.hold_np_turns = x;
        if (v.avoid_buff_skills) |x| self.base_directive.avoid_buff_skills = x;
        if (v.disable_master_skills) |x| self.base_directive.disable_master_skills = x;
        if (v.buff_remove_on_boss) |x| self.base_directive.buff_remove_on_boss = x;
        if (v.sync_buff_with_np) |x| self.base_directive.sync_buff_with_np = x;
        if (v.card_combo) |x| self.base_directive.card_combo = x;
        if (v.limited_mystic_code) |x| self.base_directive.limited_mystic_code = x;
    }

    fn enemyNameSlotRoi(self: *const Turn, pos: usize) vision.Rect {
        if (self.detect.enemy_grid == 2) {
            // 双排 6 敌：名字位于血条上方、职阶图标右侧；与 HP ROI (x=190.., y=28..) 对齐推导，待真机双排截图复核。
            const col: i32 = @intCast(pos % 3);
            const row: i32 = @intCast(pos / 3);
            const x = 162 + col * 200 - row * 100;
            const y = 2 + row * 99;
            return .{ .x = x, .y = y, .w = 170, .h = 26 };
        }
        // 单排 3 敌：真机 1280x720 校准（backend_now4 / live_now），名字区 x≈70..512 / 320..512 / 570..700, y≈12..42。
        const x = 70 + @as(i32, @intCast(@min(pos, 2))) * 250;
        return .{ .x = x, .y = 10, .w = 200, .h = 34 };
    }

    fn refreshEnemyNames(self: *Turn) void {
        const ctx = self.detect.ctx;
        if (self.directive.name_priority.len == 0) {
            self.enemy_name_len = @splat(0);
            return;
        }
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        var rois: [6]vision.Rect = undefined;
        var slots: [6]usize = undefined;
        var count: usize = 0;
        for (0..max_slots) |pos| {
            if (self.enemy_hp[pos] <= 0) {
                self.enemy_name_len[pos] = 0;
                continue;
            }
            rois[count] = self.enemyNameSlotRoi(pos);
            slots[count] = pos;
            count += 1;
        }
        if (count == 0) return;
        const alloc = ctx.deps.allocator;
        const texts = ctx.ocrTextBatch(rois[0..count]) catch {
            for (slots[0..count]) |pos| self.enemy_name_len[pos] = 0;
            return;
        };
        defer {
            for (texts) |t| alloc.free(t);
            alloc.free(texts);
        }
        for (slots[0..count], 0..) |pos, k| {
            const trimmed = std.mem.trim(u8, texts[k], " \t\r\n");
            if (trimmed.len == 0) {
                self.enemy_name_len[pos] = 0;
                continue;
            }
            const n = @min(trimmed.len, self.enemy_name_buf[pos].len);
            const changed = self.enemy_name_len[pos] != n or
                !std.mem.eql(u8, self.enemy_name_buf[pos][0..self.enemy_name_len[pos]], trimmed[0..n]);
            if (changed) {
                @memcpy(self.enemy_name_buf[pos][0..n], trimmed[0..n]);
                self.enemy_name_len[pos] = n;
                const roi = rois[k];
                ctx.techLogf("info", "敌方名字: 位{d} '{s}' (roi={d},{d},{d},{d})", .{ pos + 1, self.enemy_name_buf[pos][0..n], roi.x, roi.y, roi.w, roi.h });
            }
        }
    }

    fn enemyNamePriorityBonus(self: *const Turn, pos: usize) f64 {
        if (self.directive.name_priority.len == 0 or self.enemy_name_len[pos] == 0) return 0;
        const nm = self.enemy_name_buf[pos][0..self.enemy_name_len[pos]];
        for (self.directive.name_priority, 0..) |key, i| {
            if (key.len == 0) continue;
            if (std.mem.indexOf(u8, nm, key) != null) {
                return 120.0 - @as(f64, @floatFromInt(@min(i, 8))) * 10.0;
            }
        }
        return 0;
    }

    fn resolveVariant(self: *Turn) void {
        if (self.variant_resolved) return;
        if (self.base_directive.variants.len == 0) {
            self.variant_resolved = true;
            return;
        }
        var alive: usize = 0;
        var max_hp: i64 = 0;
        for (self.enemy_hp) |hp| {
            if (hp > 0) {
                alive += 1;
                max_hp = @max(max_hp, hp);
            }
        }
        if (alive == 0) return; // 开场 HP 尚未读到，下回合再试
        self.variant_resolved = true;
        for (self.base_directive.variants) |v| {
            if (v.min_enemy_hp > 0 and max_hp < v.min_enemy_hp) continue;
            if (v.max_enemy_hp > 0 and max_hp > v.max_enemy_hp) continue;
            if (v.min_enemies > 0 and alive < v.min_enemies) continue;
            if (v.max_enemies > 0 and alive > v.max_enemies) continue;
            self.applyVariantOverrides(v);
            self.applyStageDirective();
            const nm = if (v.name.len > 0) v.name else (if (self.base_directive.guide_name.len > 0) self.base_directive.guide_name else "-");
            self.detect.ctx.techLogf("info", "战斗变体命中: {s} (hp_max={d} alive={d} mode={s} mc={s})", .{
                nm, max_hp, alive, @tagName(self.base_directive.target_mode), if (self.base_directive.limited_mystic_code.len > 0) self.base_directive.limited_mystic_code else "-",
            });
            return;
        }
    }

    fn buildHookStateJson(self: *Turn, st: *const TurnState, a: std.mem.Allocator) ![]u8 {
        var obj: std.json.ObjectMap = .empty;
        try obj.put(a, "turn", .{ .integer = self.total_turn });
        try obj.put(a, "stage", .{ .integer = self.stage });
        try obj.put(a, "stage_turn", .{ .integer = self.stage_turn });
        if (self.stage_total > 0) try obj.put(a, "stage_total", .{ .integer = self.stage_total });
        try obj.put(a, "is_final_wave", .{ .bool = st.is_final_wave });
        var party: std.json.Array = .init(a);
        for (0..3) |i| {
            var po: std.json.ObjectMap = .empty;
            try po.put(a, "slot", .{ .integer = @intCast(i + 1) });
            try po.put(a, "alive", .{ .bool = self.slotActive(i) });
            try po.put(a, "np", .{ .integer = st.np[i] });
            if (st.hp_scanned) try po.put(a, "hp", .{ .integer = st.hp[i] });
            try party.append(.{ .object = po });
        }
        try obj.put(a, "party", .{ .array = party });
        var enemies: std.json.Array = .init(a);
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        for (0..max_slots) |i| {
            var eo: std.json.ObjectMap = .empty;
            try eo.put(a, "slot", .{ .integer = @intCast(i + 1) });
            try eo.put(a, "hp", .{ .integer = self.enemy_hp[i] });
            try eo.put(a, "alive", .{ .bool = self.enemy_hp[i] > 0 });
            if (self.enemy_class[i] >= 0) try eo.put(a, "cls", .{ .integer = self.enemy_class[i] });
            if (self.enemy_name_len[i] > 0) {
                try eo.put(a, "name", .{ .string = self.enemy_name_buf[i][0..self.enemy_name_len[i]] });
            }
            try enemies.append(.{ .object = eo });
        }
        try obj.put(a, "enemies", .{ .array = enemies });
        return std.json.Stringify.valueAlloc(a, std.json.Value{ .object = obj }, .{});
    }

    fn anyAliveEnemyNamed(self: *const Turn) bool {
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        for (0..max_slots) |i| {
            if (self.enemy_hp[i] > 0 and self.enemy_name_len[i] > 0) return true;
        }
        return false;
    }

    /// TS 策略 hook：波次开始/回合开始（仅命中带对应 hook 的策略时构建状态并调用 JS）。
    fn runStrategyHooks(self: *Turn, st: *const TurnState) void {
        const rt = self.strategy orelse return;
        if (!rt.hasOnWaveStart() and !rt.hasOnTurn()) return;
        const ctx = self.detect.ctx;
        var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
        defer arena.deinit();
        const state_json = self.buildHookStateJson(st, arena.allocator()) catch |err| {
            ctx.techLogf("error", "[TS] 构建策略 hook 状态失败: {s}", .{@errorName(err)});
            return;
        };
        if (self.stage_turn == 1) {
            self.wave_patch = null;
            self.wave_patch_stage = self.stage;
            if (rt.hasOnWaveStart()) {
                if (rt.invokeWaveStart(ctx, state_json, &self.directive)) |patch| {
                    self.wave_patch = patch;
                    self.wave_patch_stage = self.stage;
                }
            }
        }
        if (rt.hasOnTurn()) rt.applyTurn(ctx, state_json, &self.directive);
        // onTurn patch 可能首次设置 name_priority（如机关人偶阵型按回合集火）：补一次敌方名字 OCR。
        if (self.directive.name_priority.len > 0 and !self.anyAliveEnemyNamed()) self.refreshEnemyNames();
    }

    pub fn runTurn(self: *Turn, turn_no: i64) void {
        const ctx = self.detect.ctx;
        const t_turn0 = ctx.monoMs();
        self.ensureRows();
        // 回合开始的职阶图标有入场动画；立刻识别会拿到动画帧（实测 6-0 从 0.15 恶化到 0.79）。
        // 先等动画落定再抓一帧（跳过刚进 runTurn 时的重复刷新），身份识别失败时 resolveServantId 还会重试。
        if (turn_no == 1) {
            _ = ctx.sleepMs(if (self.profile == .fast) 260 else 500);
            refreshOrLog(ctx);
        } else {
            // 回合切换时 Attack 先于底部状态栏淡入：稍候一帧再检测阵亡与血量，避免瞬态闪光误判换人。
            _ = ctx.sleepMs(if (self.profile == .fast) 55 else 140);
            refreshOrLog(ctx);
        }
        const t_settle1 = ctx.monoMs();
        const stage_new = self.detect.getStage();
        if (stage_new >= 0 and stage_new != self.stage) {
            self.stage_turn = 0;
            self.prev_enemy_hp = @splat(0);
            self.immortal_mask = @splat(false);
            self.immortal_zero_streak = @splat(0);
            self.last_target_damage_check = null;
        }
        if (stage_new >= 0) self.stage = stage_new;
        self.stage_turn = 1 + self.stage_turn;
        self.total_turn = turn_no;
        if (turn_no == 1) self.belief.resetStage(self.stage);
        self.applyStageDirective();
        if (turn_no == 1) {
            var friend = [_]bool{ false, false, false };
            for (&friend, 0..) |*f, i| f.* = self.detect.isServantFriend(i);
            self.detect.setupServantDead(friend);
            const total = self.detect.getStageTotal();
            if (total >= 0) self.stage_total = total;
            for (0..3) |i| self.resolveServantSlot(i);
            self.syncServantStatsFromTeam(&friend);
        } else {
            for (0..3) |i| {
                const friend_now = self.detect.isServantFriend(i);
                if (self.slotActive(i) and self.detect.isServantDead(i, friend_now)) {
                    _ = ctx.sleepMs(220);
                    refreshOrLog(ctx);
                    const friend_chk = self.detect.isServantFriend(i);
                    if (self.detect.isServantDead(i, friend_chk)) {
                        self.resolveServantSlot(i);
                        self.countdown_s[i] = .{ 0, 0, 0 };
                        self.servant_np_lv[i] = 1;
                        self.servant_skill_lv[i] = .{ 0, 0, 0 };
                        self.syncSubstituteStats(i, friend_chk);
                        self.detect.updateServantWatch(i, friend_chk);
                    }
                }
            }
        }
        if (self.stage_turn == 1) {
            const grid = self.detect.setupEnemyGrid();
            self.target = if (grid == 2) 5 else 2;
            self.enemy_class = @splat(-1);
            const max_slots: usize = if (grid == 2) 6 else 3;
            for (0..max_slots) |i| {
                self.enemy_class[i] = self.detect.getEnemyClass(i) orelse -1;
            }
        }
        self.enemy_hp = self.detect.getEnemyHpAll();
        self.resolveVariant();
        // 敌方后补/替换会改变同槽位名字（伊凡幕间 5 敌依次入场），每回合刷新名字缓存；不改则静默复用日志。
        self.refreshEnemyNames();
        if (turn_no == 1) {
            var friend_b = [_]bool{ false, false, false };
            for (&friend_b, 0..) |*f, i| f.* = self.detect.isServantFriend(i);
            support_mod.updateFromBattle(ctx, self.rows, self.meta_rows, self.servant_id, self.servant_class, friend_b, self.enemy_class[0]);
            var active_front: usize = 0;
            for (0..3) |i| {
                if (self.slotActive(i)) active_front += 1;
            }
            if (active_front > 0 and active_front < 3 and !self.directive.force_safe) {
                self.profile = .safe;
                self.limited_adaptive = true;
                self.base_directive.force_safe = true;
                self.base_directive.prefer_arts_charge = true;
                self.base_directive.no_wave_hold = true;
                self.base_directive.focus_danger_np = true;
                self.directive.force_safe = true;
                self.directive.prefer_arts_charge = true;
                self.directive.no_wave_hold = true;
                self.directive.focus_danger_np = true;
                if (self.directive.guide_name.len == 0) self.directive.guide_name = "单/双骑限编自适应";
                ctx.techLogf("info", "检测到前排仅 {d} 名从者，自动切换稳健续航", .{active_front});
            }
        }
        // 无限战续启发式：仅显式规则启用；连续 2 回合对同一目标攻击后 HP 未下降才标记，
        // 排除 Break 后新血条满血造成的单次 cur_hp >= prev_hp 误判。HP 一下降立即清除。
        if (self.directive.detect_immortal_boss and self.stage_turn > 1) {
            if (self.last_target_damage_check) |prev_tgt| {
                const prev_hp = self.prev_enemy_hp[prev_tgt];
                const cur_hp = self.enemy_hp[prev_tgt];
                const obs = battle_planner.observeImmortal(prev_hp, cur_hp, countAlive(self.enemy_hp) >= 2, self.immortal_zero_streak[prev_tgt]);
                self.immortal_zero_streak[prev_tgt] = obs.streak;
                if (obs.clear) self.immortal_mask[prev_tgt] = false;
                if (obs.mark and !self.immortal_mask[prev_tgt]) {
                    self.immortal_mask[prev_tgt] = true;
                    ctx.techLogf("info", "目标 {d} 连续 {d} 回合受击 HP 未下降({d}->{d})，判定疑似无限战续，优先清理其余目标", .{ prev_tgt + 1, obs.streak, prev_hp, cur_hp });
                }
            }
        }
        var st = self.captureTurnState();
        self.updateTeamPlan(&st);
        self.runStrategyHooks(&st);
        const t_perceive1 = ctx.monoMs();
        ctx.techLogf(
            "info",
            "回合 {d} 波次 {d}/{d}(T{d}) [{s}] 从者 {},{},{} 主C=位{d} 敌HP={d}",
            .{ turn_no, self.stage, self.stage_total, self.stage_turn, @tagName(self.profile), self.servant_id[0], self.servant_id[1], self.servant_id[2], self.main_carry + 1, st.enemy_hp_sum },
        );
        var trace_buf: [160]u8 = undefined;
        ctx.log("debug", self.belief.formatSummary(&trace_buf, self.main_carry, turn_no));
        ensureBattleSettingsOptimal(ctx, &self.detect);
        const t_skill0 = ctx.monoMs();
        const skills_cast = self.dispatchSkill(&st);
        const master_cast = self.dispatchMasterSkills(&st, turn_no);
        _ = master_cast;
        const t_skill1 = ctx.monoMs();
        self.chooseTacticalTarget(&st, skills_cast > 0);
        var card_tries: usize = 0;
        const entered = enterCommandCardsWithTries(ctx, &self.detect, self.profile, &card_tries);
        const t_cards1 = ctx.monoMs();
        if (entered) {
            self.selectCard();
        }
        self.prev_enemy_hp = self.enemy_hp;
        self.last_target_damage_check = self.target;
        const t_end = ctx.monoMs();
        // FGO 周期指标槽位约定（协议 v3）：
        // phase_ms: [0]=settle, [1]=perceive, [2]=skill, [3]=card_wait, [4]=card_select
        // counters: [0]=card_tries, [1]=skills_cast
        ctx.recordCycle(
            t_end - t_turn0,
            &.{
                t_settle1 - t_turn0,
                t_perceive1 - t_settle1,
                t_skill1 - t_skill0,
                t_cards1 - t_skill1,
                t_end - t_cards1,
            },
            &.{
                @intCast(@min(card_tries, std.math.maxInt(u32))),
                @intCast(@min(skills_cast, std.math.maxInt(u32))),
            },
        );
        ctx.logf(
            "debug",
            "[perf] T{d} 决策={d}ms (落定={d} 感知={d} 技能={d}[{d}] 等卡={d}[{d}轮] 选卡={d})",
            .{ turn_no, t_end - t_turn0, t_settle1 - t_turn0, t_perceive1 - t_settle1, t_skill1 - t_skill0, skills_cast, t_cards1 - t_skill1, card_tries, t_end - t_cards1 },
        );
    }

    fn npDmgScale(np_lv: u8) f64 {
        return switch (np_lv) {
            2 => 1.33,
            3 => 1.50,
            4 => 1.58,
            5 => 1.67,
            else => 1.00,
        };
    }

    fn skillDmgScale(sk: [3]u8) f64 {
        const sum: u16 = @as(u16, sk[0]) + sk[1] + sk[2];
        if (sum == 0) return 1.0;
        const avg = @as(f64, @floatFromInt(sum)) / 3.0;
        return std.math.clamp(0.78 + 0.022 * avg, 0.78, 1.0);
    }

    fn effectiveChargeAmt(self: *const Turn, pos: usize, skill: usize, base_np: i32) i32 {
        var amount = base_np;
        if (self.battleMetaOf(pos)) |bm| {
            const bp = bm.skills[skill].charge_np;
            if (bp > 0) amount = bp;
        }
        if (amount <= 0) return 0;
        const lv = self.servant_skill_lv[pos][skill];
        if (lv >= 1 and lv < 10) {
            return @divTrunc(amount * (@as(i32, lv) + 8), 18);
        }
        return amount;
    }

    fn syncServantStatsFromTeam(self: *Turn, friend: *const [3]bool) void {
        const tc = team_mod.cache(self.detect.ctx);
        if (!tc.valid) return;
        for (0..3) |i| {
            if (friend[i]) {
                if (tc.support_np_lv > 0) self.servant_np_lv[i] = tc.support_np_lv;
                if (tc.support_skills_ten == 3) {
                    self.servant_skill_lv[i] = .{ 10, 10, 10 };
                } else if (tc.support_skills_ten > 0) {
                    self.servant_skill_lv[i] = .{ 8, 8, 8 };
                }
                continue;
            }
            if (tc.servant_classes[i] == self.servant_class[i] or (tc.servant_ids[i] != 0 and tc.servant_ids[i] == self.servant_id[i])) {
                if (tc.servant_np_lvs[i] > 0) self.servant_np_lv[i] = tc.servant_np_lvs[i];
                if (tc.servant_skill_lvs[i][0] > 0 or tc.servant_skill_lvs[i][1] > 0 or tc.servant_skill_lvs[i][2] > 0) {
                    self.servant_skill_lv[i] = tc.servant_skill_lvs[i];
                }
            }
        }
        self.detect.ctx.logf("debug", "前排宝具/技能感知：宝具={d},{d},{d} 技能=[{d}/{d}/{d} | {d}/{d}/{d} | {d}/{d}/{d}]", .{
            self.servant_np_lv[0],       self.servant_np_lv[1],       self.servant_np_lv[2],
            self.servant_skill_lv[0][0], self.servant_skill_lv[0][1], self.servant_skill_lv[0][2],
            self.servant_skill_lv[1][0], self.servant_skill_lv[1][1], self.servant_skill_lv[1][2],
            self.servant_skill_lv[2][0], self.servant_skill_lv[2][1], self.servant_skill_lv[2][2],
        });
    }

    fn syncSubstituteStats(self: *Turn, pos: usize, is_friend: bool) void {
        const tc = team_mod.cache(self.detect.ctx);
        if (!tc.valid) return;
        if (is_friend) {
            if (tc.support_np_lv > 0) self.servant_np_lv[pos] = tc.support_np_lv;
            return;
        }
        for (3..6) |k| {
            if ((self.servant_id[pos] != 0 and tc.servant_ids[k] == self.servant_id[pos]) or
                (tc.servant_classes[k] >= 0 and tc.servant_classes[k] == self.servant_class[pos] and tc.servant_np_lvs[k] > 0))
            {
                if (tc.servant_np_lvs[k] > 0) self.servant_np_lv[pos] = tc.servant_np_lvs[k];
                if (tc.servant_skill_lvs[k][0] > 0) self.servant_skill_lv[pos] = tc.servant_skill_lvs[k];
                break;
            }
        }
    }

    fn resolveServantSlot(self: *Turn, pos: usize) void {
        const ctx = self.detect.ctx;
        var tries: usize = 0;
        var cls: i32 = -1;
        while (tries < 3 and !ctx.isCancelled()) : (tries += 1) {
            if (self.detect.getFieldServantClassRank(pos)) |c| cls = c;
            if (cls >= 0) {
                const id = self.detect.getFieldServantIdWithClass(pos, cls, self.rows);
                if (id != 0) {
                    self.servant_id[pos] = id;
                    self.servant_class[pos] = cls;
                    return;
                }
                if (tries >= 1) break;
            } else if (tries >= 1) {
                break;
            }
            _ = ctx.sleepMs(if (self.profile == .fast) 100 else 160);
            refreshOrLog(ctx);
        }
        self.servant_id[pos] = 0;
        self.servant_class[pos] = cls;
        if (cls >= 0 and self.rowOf(pos) != null) {
            self.servant_class[pos] = self.rowOf(pos).?.class;
        }
    }

    fn captureTurnState(self: *const Turn) TurnState {
        var st = TurnState{};
        var np_pos: [3]usize = undefined;
        var np_n: usize = 0;
        for (0..3) |i| {
            if (self.slotActive(i)) {
                np_pos[np_n] = i;
                np_n += 1;
            }
        }
        const np_all = self.detect.getFieldServantNpList(np_pos[0..np_n]);
        for (np_pos[0..np_n]) |i| st.np[i] = np_all[i];
        for (self.enemy_hp) |hp| {
            st.enemy_hp_sum += hp;
            if (hp > 0) st.enemy_alive += 1;
            st.enemy_hp_max = @max(st.enemy_hp_max, hp);
        }
        st.hp_readable = st.enemy_hp_sum > 0;
        if (!st.hp_readable) {
            var alive_cls: usize = 0;
            for (self.enemy_class) |c| {
                if (c >= 0) alive_cls += 1;
            }
            if (alive_cls > 0) st.enemy_alive = alive_cls;
        }
        st.is_final_wave = self.stage_total > 0 and self.stage >= self.stage_total;
        st.waves_left = if (self.stage_total > 0) @max(0, self.stage_total - self.stage) else 1;
        return st;
    }

    fn ensureServantHp(self: *const Turn, st: *TurnState) void {
        if (st.hp_scanned) return;
        st.hp_scanned = true;
        var hp_pos: [3]usize = undefined;
        var hp_n: usize = 0;
        for (0..3) |i| {
            if (self.slotActive(i)) {
                hp_pos[hp_n] = i;
                hp_n += 1;
            }
        }
        const hp_all = self.detect.getFieldServantHpList(hp_pos[0..hp_n]);
        for (hp_pos[0..hp_n]) |i| st.hp[i] = hp_all[i];
    }

    fn ensureEnemyNpFull(self: *Turn, st: *TurnState) void {
        if (st.enemy_np_scanned) return;
        st.enemy_np_scanned = true;
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        for (0..max_slots) |i| {
            if (st.hp_readable and self.enemy_hp[i] <= 0) continue;
            const en = self.detect.getEnemyNp(i);
            if (en[1] > 0 and en[0] == en[1]) {
                st.enemy_np_full = true;
                return;
            }
        }
    }

    fn bestAdvantageForServant(self: *const Turn, pos: usize, st: *const TurnState) f64 {
        const atk_cls = self.servant_class[pos];
        if (atk_cls < 0) return 1.0;
        var sum_adv: f64 = 0;
        var count: usize = 0;
        var max_hp: i64 = -1;
        var boss_adv: f64 = 1.0;
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        for (0..max_slots) |e| {
            if (st.hp_readable and self.enemy_hp[e] <= 0) continue;
            const ec = self.enemy_class[e];
            if (ec < 0) continue;
            const adv = detect_mod.Detect.classAdvantage(atk_cls, ec);
            sum_adv += adv;
            count += 1;
            if (self.enemy_hp[e] > max_hp) {
                max_hp = self.enemy_hp[e];
                boss_adv = adv;
            }
        }
        if (count == 0) return 1.0;
        if (self.npTypeOf(pos) == 0) return boss_adv;
        return sum_adv / @as(f64, @floatFromInt(count));
    }

    /// 结合从者 ATK、职阶克制、宝具定位与当前 NP 就绪度计算本波主 C。
    fn updateTeamPlan(self: *Turn, st: *const TurnState) void {
        var best_pos: usize = 0;
        var best_score: f64 = -1000.0;
        for (0..3) |i| {
            if (!self.slotActive(i)) continue;
            const atk_f = @as(f64, @floatFromInt(@max(1000, self.atkOf(i)))) / 10000.0;
            const adv = self.bestAdvantageForServant(i, st);
            const np_t = self.npTypeOf(i);
            const is_meta_sup = self.servant_id[i] != 0 and support_mod.isMetaSupportId(self.servant_id[i], self.rows, self.meta_rows);
            const role_fit: f64 = if (is_meta_sup) @as(f64, 0.45) else switch (np_t) {
                2 => 0.35,
                0 => if (st.enemy_alive <= 1 or (st.enemy_hp_max >= 55000 and st.is_final_wave)) 1.35 else 0.95,
                else => if (st.enemy_alive >= 2) 1.35 else 1.05,
            };
            const np_ready_bonus: f64 = if (st.np[i] >= 100) 0.65 else if (st.np[i] >= 50) 0.25 else 0.0;
            const np_s: f64 = if (self.metaOf(i)) |m| @as(f64, @floatFromInt(m.np_score)) / 40.0 else 0.0;
            const np_mult = npDmgScale(self.servant_np_lv[i]);
            const sk_mult = skillDmgScale(self.servant_skill_lv[i]);
            const score = atk_f * adv * role_fit * np_mult * sk_mult + np_ready_bonus + np_s;
            if (score > best_score) {
                best_score = score;
                best_pos = i;
            }
        }
        self.main_carry = best_pos;
    }

    fn dispatchSkill(self: *Turn, st: *TurnState) usize {
        for (&self.countdown_s) |*row| {
            for (row) |*v| v.* = @max(0, v.* - 1);
        }
        var cast_count: usize = 0;
        const skill_cap: usize = self.directive.max_skills_per_turn;
        while (!self.detect.ctx.isCancelled()) {
            // 机制关：同回合技能数上限（如卡玛佐兹 ≥3 技能会给敌即死），到顶即停手。
            if (skill_cap > 0 and cast_count >= skill_cap) break;
            var best_pos: usize = 0;
            var best_skill: usize = 0;
            var best_dec: ?SkillDecision = null;
            for (0..3) |pos| {
                if (!self.slotActive(pos)) continue;
                for (0..3) |skill| {
                    if (self.countdown_s[pos][skill] != 0) continue;
                    if (!self.detect.isSkillReady(pos, skill)) continue;
                    const dec = self.decideSkillCastSmart(pos, skill, st) orelse continue;
                    if (best_dec == null or dec.prio < best_dec.?.prio) {
                        best_dec = dec;
                        best_pos = pos;
                        best_skill = skill;
                    }
                }
            }
            const chosen = best_dec orelse break;
            self.detect.ctx.logf("debug", "决策trace: 从者{}技能{} target_slot={} prio={} enemy_tgt={}", .{
                best_pos + 1, best_skill + 1, chosen.target_slot + 1, chosen.prio, chosen.enemy_target != null,
            });
            if (self.castServantSkillFast(best_pos, best_skill, chosen.target_slot, chosen.untargeted_known)) {
                cast_count += 1;
                const bm = self.battleMetaOf(best_pos);
                const tags: u32 = if (bm) |b| b.skills[best_skill].tags else 0;
                const offense_buff = (tags & 0x0F) != 0;
                const dur: u8 = if (bm) |b| b.skills[best_skill].turns else 0;
                const rec_target: usize = if (bm) |b| (if (b.skills[best_skill].target_kind == 1) chosen.target_slot else best_pos) else chosen.target_slot;
                self.belief.recordCast(self.total_turn, best_pos, best_skill, rec_target, offense_buff, dur);
            }
            var has_more_ready = false;
            for (0..3) |p| {
                if (!self.slotActive(p)) continue;
                for (0..3) |s| {
                    if (self.countdown_s[p][s] == 0 and self.detect.isSkillReady(p, s)) {
                        has_more_ready = true;
                        break;
                    }
                }
                if (has_more_ready) break;
            }
            if (!has_more_ready) break;
            // 仍有冷却已就绪技能时才重扫 NP 与主 C（节省本回合末技后的 3 次 NP OCR）。
            const prev_enemy_np_scanned = st.enemy_np_scanned;
            const prev_enemy_np_full = st.enemy_np_full;
            st.* = self.captureTurnState();
            if (!chosen.is_control and prev_enemy_np_scanned) {
                st.enemy_np_scanned = true;
                st.enemy_np_full = prev_enemy_np_full;
            }
            self.updateTeamPlan(st);
        }
        return cast_count;
    }

    fn minAllyHpSlot(self: *const Turn, st: *const TurnState) struct { slot: usize, hp: i64 } {
        var best_slot: usize = self.main_carry;
        var best_hp: i64 = 999999;
        for (0..3) |j| {
            if (!self.slotActive(j)) continue;
            if (st.hp[j] < best_hp) {
                best_hp = st.hp[j];
                best_slot = j;
            }
        }
        return .{ .slot = best_slot, .hp = best_hp };
    }

    const master_menu_sig_gw: usize = 16;
    const master_menu_sig_gh: usize = 9;

    /// 采集御主技能菜单展开时三枚技能按钮所在区域（1280x720: x=840..1136, y=260..368）的亮度缩略签名。
    fn captureMasterMenuSig(self: *const Turn, out: *[master_menu_sig_gw * master_menu_sig_gh]f32) bool {
        const img = self.detect.ctx.frame() orelse return false;
        const w: usize = img.width;
        const h: usize = img.height;
        if (w < 1140 or h < 372) return false;
        const rx: usize = 840;
        const ry: usize = 260;
        const rw: usize = 296;
        const rh: usize = 108;
        for (0..master_menu_sig_gh) |j| {
            const y0 = ry + j * rh / master_menu_sig_gh;
            const y1 = ry + (j + 1) * rh / master_menu_sig_gh;
            for (0..master_menu_sig_gw) |i| {
                const x0 = rx + i * rw / master_menu_sig_gw;
                const x1 = rx + (i + 1) * rw / master_menu_sig_gw;
                var sum: f32 = 0;
                var n: usize = 0;
                var y = y0;
                while (y < y1 and y < h) : (y += 1) {
                    var x = x0;
                    while (x < x1 and x < w) : (x += 1) {
                        const p = (y * w + x) * 4;
                        const r: f32 = @floatFromInt(img.pix[p]);
                        const g: f32 = @floatFromInt(img.pix[p + 1]);
                        const b: f32 = @floatFromInt(img.pix[p + 2]);
                        sum += 0.299 * r + 0.587 * g + 0.114 * b;
                        n += 1;
                    }
                }
                out[j * master_menu_sig_gw + i] = if (n > 0) sum / @as(f32, @floatFromInt(n)) else 0;
            }
        }
        return true;
    }

    fn openMasterMenu(self: *Turn) bool {
        const ctx = self.detect.ctx;
        // 点击主界面御主技能按钮展开菜单：
        // 1) CN 高亮模板适用于常规「御主技能」按钮；
        // 2) 凯妮斯幕间后半的限定礼装 ARES 会把按钮文字/图标换成「アレススキル/阿瑞斯技能」，
        //    master_skill_open 模板不命中但展开后同样出现三枚技能按钮，所以再用点击前后
        //    技能按钮区域的画面亮度差兜底（实测展开约 30，静止背景动画 <4，阈值 10）。
        var before: [master_menu_sig_gw * master_menu_sig_gh]f32 = undefined;
        const have_before = self.captureMasterMenuSig(&before);
        keys.tapCenter(ctx, keys.masterSkillRect(0));
        _ = ctx.sleepMs(if (self.profile == .fast) 220 else 320);
        refreshOrLog(ctx);
        if (mystic_code.detectMasterMenuOpen(ctx)) |open| {
            if (open) return true;
        }
        if (have_before) {
            var after: [master_menu_sig_gw * master_menu_sig_gh]f32 = undefined;
            if (self.captureMasterMenuSig(&after)) {
                var diff_sum: f32 = 0;
                for (0..before.len) |i| diff_sum += @abs(after[i] - before[i]);
                const diff = diff_sum / @as(f32, @floatFromInt(before.len));
                if (diff >= 10.0) {
                    ctx.techLogf("info", "御主技能菜单已展开（画面变化 diff={d:.1}）", .{diff});
                    return true;
                }
                ctx.techLogf("debug", "御主技能菜单未展开（画面变化 diff={d:.1}）", .{diff});
            }
        }
        return false;
    }

    fn supportSwapScore(self: *const Turn, sid: i32, st: *const TurnState, prefer_id: i32) i32 {
        if (!support_mod.isMetaSupportId(sid, self.rows, self.meta_rows)) return 0;
        var score: i32 = 0;
        if (prefer_id > 0 and sid == prefer_id) score += 200;
        // 奥伯龙（316）优先留在终波/最后阶段换入，避免提前沉睡主 C。
        if (sid == 316) {
            if (!st.is_final_wave and st.waves_left >= 2) return 0;
            score += 140;
        } else {
            // 按主 C 色卡匹配高价值体系拐
            const color = self.npColorOf(self.main_carry);
            score += switch (sid) {
                314 => if (color == 2) @as(i32, 120) else 65, // 光之高扬斯卡娅
                284 => if (color == 0) @as(i32, 125) else 80, // 阿尔托莉雅·卡斯特
                357 => if (color == 1) @as(i32, 120) else 60, // 斯卡哈·斯卡蒂(Ruler)
                215 => if (color == 1) @as(i32, 110) else 55, // 斯卡哈·斯卡蒂(Caster)
                353 => if (color == 0) @as(i32, 100) else 50, // 阿瓦隆女士
                150 => if (color == 2) @as(i32, 100) else 50, // 梅林
                426 => if (color == 1) @as(i32, 95) else 45, // Kazuradrop
                37, 241, 371 => 85, // 孔明 / 莱妮丝 / 烟雾镜
                62, 404 => if (color == 0) @as(i32, 80) else 40,
                else => 40,
            };
        }
        return score;
    }

    fn npColorOf(self: *const Turn, pos: usize) u8 {
        if (self.metaOf(pos)) |m| return m.np_color;
        if (self.rowOf(pos)) |r| return @intCast(std.math.clamp(r.np[1], 0, 2));
        return 2;
    }

    fn orderChangeCandidate(self: *const Turn, st: *const TurnState) ?struct { front: usize, back: usize } {
        const mc = self.currentMysticCode() orelse return null;
        if (!mc.order_change or self.order_changed) return null;
        const no_hold = self.directive.no_wave_hold or self.directive.target_mode == .rush_break;
        // 速刷模式：换人服动画+加载约 5~10s，低血波或终波光炮已稳杀时跳过换人。
        if (self.profile == .fast and !no_hold and !self.directive.force_safe and st.hp_readable) {
            if (!st.is_final_wave and st.enemy_hp_sum <= 28000 and st.enemy_hp_max <= 18000) return null;
            if (st.is_final_wave and st.enemy_hp_sum <= 15000 and st.enemy_hp_max <= 10000) return null;
            if (st.is_final_wave and self.canReadyAoeClearWave(st)) return null;
        }
        const tc = team_mod.cache(self.detect.ctx);
        if (!tc.valid) return null;
        if (tc.swap_min_stage > 0 and self.stage > 0 and self.stage < tc.swap_min_stage) return null;

        // 1) 后排高价值拐换入（双杀狐奥 / 双C呆奥 / 双RBA奥等热门 3T 换人体系）
        var best_sup_back: ?usize = null;
        var best_sup_score: i32 = 0;
        for (3..6) |k| {
            const sid = tc.servant_ids[k];
            if (sid == 0) continue;
            const sc = self.supportSwapScore(sid, st, tc.swap_prefer_support_id);
            if (sc > best_sup_score) {
                best_sup_score = sc;
                best_sup_back = k;
            }
        }
        if (best_sup_back) |bk| {
            var front_sup: ?usize = null;
            var max_spent: usize = 0;
            for (0..3) |i| {
                if (!self.slotActive(i) or i == self.main_carry) continue;
                const fsid = self.servant_id[i];
                if (fsid == 0 or !support_mod.isMetaSupportId(fsid, self.rows, self.meta_rows)) continue;
                // 不把奥伯龙自己提前换下去
                if (fsid == 316 and st.is_final_wave) continue;
                var spent: usize = 0;
                for (0..3) |s| {
                    if (self.countdown_s[i][s] > 0) spent += 1;
                }
                const need_spent: usize = if (st.is_final_wave) 1 else 2;
                if (spent >= need_spent and (front_sup == null or spent > max_spent)) {
                    max_spent = spent;
                    front_sup = i;
                }
            }
            if (front_sup) |fi| {
                return .{ .front = fi, .back = bk };
            }
        }

        // 2) 后排强力输出换入（原有逻辑）
        var front_worst: usize = 0;
        var front_worst_score: f64 = 1e9;
        var back_best: ?usize = null;
        var back_best_score: f64 = -1.0;
        for (0..3) |i| {
            if (!self.slotActive(i)) continue;
            const atk_f = @as(f64, @floatFromInt(@max(1000, self.atkOf(i)))) / 10000.0;
            const adv = self.bestAdvantageForServant(i, st);
            const role: f64 = switch (self.npTypeOf(i)) {
                2 => 0.45,
                0 => 1.25,
                else => 1.1,
            };
            const sc = atk_f * adv * role * @as(f64, @floatFromInt(self.servant_np_lv[i]));
            if (sc < front_worst_score) {
                front_worst_score = sc;
                front_worst = i;
            }
        }
        for (3..6) |k| {
            const sid = tc.servant_ids[k];
            if (sid == 0) continue;
            const m = tables.findServantMeta(self.meta_rows, sid) orelse continue;
            if (m.np_type == 2) continue; // 输出位比较跳过辅助
            var adv: f64 = 1.0;
            const cls = tc.servant_classes[k];
            if (cls >= 0) {
                const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
                var sum: f64 = 0;
                var cnt: usize = 0;
                for (0..max_slots) |e| {
                    const ec = self.enemy_class[e];
                    if (ec < 0 or (st.hp_readable and self.enemy_hp[e] <= 0)) continue;
                    sum += detect_mod.Detect.classAdvantage(cls, ec);
                    cnt += 1;
                }
                if (cnt > 0) adv = sum / @as(f64, @floatFromInt(cnt));
            }
            const atk_f2 = @as(f64, @floatFromInt(@max(1000, m.atk))) / 10000.0;
            const role2: f64 = if (m.np_type == 0) 1.25 else 1.1;
            const np_lv: f64 = @floatFromInt(@max(1, tc.servant_np_lvs[k]));
            const sc2 = atk_f2 * adv * role2 * np_lv;
            if (sc2 > back_best_score) {
                back_best_score = sc2;
                back_best = k;
            }
        }
        const bk = back_best orelse return null;
        // 只有后排输出显著强于前排最弱位才换，避免无意义消耗换人服。
        if (back_best_score < front_worst_score * 1.15) return null;
        return .{ .front = front_worst, .back = bk };
    }

    fn performOrderChange(self: *Turn, front_slot: usize, back_slot: usize) bool {
        const ctx = self.detect.ctx;
        const tc = team_mod.cache(ctx);
        ctx.techLogf("info", "Order Change：前排位{d} -> 后排位{d}（换人服技能3）", .{ front_slot + 1, back_slot + 1 });
        keys.tapCenter(ctx, keys.masterSkillRect(3));
        _ = ctx.sleepMs(if (self.profile == .fast) 220 else 320);
        refreshOrLog(ctx);
        keys.tapCenter(ctx, keys.orderSlotRect(front_slot));
        _ = ctx.sleepMs(180);
        keys.tapCenter(ctx, keys.orderSlotRect(back_slot));
        _ = ctx.sleepMs(180);
        keys.tapCenter(ctx, keys.orderConfirmRect());
        _ = ctx.sleepMs(if (self.profile == .fast) 1400 else 1900);
        refreshOrLog(ctx);
        accelerateSkillAnim(ctx, self.profile);
        waitTurnBeginFast(ctx, &self.detect, self.profile);
        refreshOrLog(ctx);
        // 交换本地缓存并重新识别前排位；即使识别失败也把交换后的预期槽位写入缓存。
        std.mem.swap(i32, &tc.servant_ids[front_slot], &tc.servant_ids[back_slot]);
        std.mem.swap(i32, &tc.servant_classes[front_slot], &tc.servant_classes[back_slot]);
        std.mem.swap(u8, &tc.servant_np_lvs[front_slot], &tc.servant_np_lvs[back_slot]);
        std.mem.swap([3]u8, &tc.servant_skill_lvs[front_slot], &tc.servant_skill_lvs[back_slot]);
        if (tc.support_slot == @as(i32, @intCast(front_slot))) {
            tc.support_slot = @intCast(back_slot);
        } else if (tc.support_slot == @as(i32, @intCast(back_slot))) {
            tc.support_slot = @intCast(front_slot);
        }
        self.servant_id[front_slot] = tc.servant_ids[front_slot];
        self.servant_class[front_slot] = tc.servant_classes[front_slot];
        self.servant_np_lv[front_slot] = @max(1, tc.servant_np_lvs[front_slot]);
        self.servant_skill_lv[front_slot] = tc.servant_skill_lvs[front_slot];
        self.countdown_s[front_slot] = .{ 0, 0, 0 };
        self.detect.updateServantWatch(front_slot, self.detect.isServantFriend(front_slot));
        self.order_changed = true;
        ctx.techLogf("info", "Order Change 完成，前排位{d} 预计从者 {d}", .{ front_slot + 1, self.servant_id[front_slot] });
        return true;
    }

    /// 限定礼装 ARES：同回合最多 3 个技能；技3 解强化+加攻+充NP，技1 降防+切换部件，技2 满充能时压充能。
    fn dispatchAresMasterSkills(self: *Turn, st: *TurnState) usize {
        const ctx = self.detect.ctx;
        const mc = &battlemeta.ares_mystic_code;
        var casts: usize = 0;
        while (casts < 3 and !ctx.isCancelled()) {
            if (!self.openMasterMenu()) break;
            var ready = [_]bool{ false, false, false };
            for (0..3) |idx| {
                if (self.master_used_turn[idx] == self.total_turn) continue;
                if (mystic_code.isMasterSkillOnCooldown(ctx, idx)) |is_cd| ready[idx] = !is_cd;
            }
            var pick: ?usize = null;
            if (ready[2]) {
                pick = 2;
            } else if (ready[0]) {
                pick = 0;
            } else if (ready[1]) {
                self.ensureEnemyNpFull(st);
                if (st.enemy_np_full) pick = 1;
            }
            const idx = pick orelse {
                keys.tapCenter(ctx, keys.masterSkillRect(0));
                _ = ctx.sleepMs(80);
                break;
            };
            const sm = mc.skills[idx];
            ctx.techLogf("info", "ARES 御主技能：技能{d} -> 目标敌位{d} (CD{d})", .{ idx + 1, self.target + 1, sm.cd });
            keys.tapCenter(ctx, keys.masterSkillRect(idx + 1));
            _ = ctx.sleepMs(if (self.profile == .fast) 110 else 200);
            refreshOrLog(ctx);
            if (handleSkillModalOrFailure(ctx, &self.detect, self.profile, 9, idx, null)) {
                keys.tapCenter(ctx, keys.masterSkillRect(0));
                _ = ctx.sleepMs(80);
                break;
            }
            if (sm.target_kind == 2) {
                const danger = self.enemyDangerRatings(self.enemy_hp);
                const desired = self.bestTargetSlot(self.enemy_hp, null, danger);
                if (closeEnemyStatusPopup(ctx, &self.detect)) refreshOrLog(ctx);
                if (self.detect.hasSkillSelectionOverlay()) {
                    _ = ensureEnemyTargeted(ctx, &self.detect, desired);
                    _ = ctx.sleepMs(if (self.profile == .fast) 80 else 160);
                }
            }
            self.master_used_turn[idx] = self.total_turn;
            self.belief.recordCast(self.total_turn, 7, 20 + idx, self.target, idx == 2 or idx == 0, sm.turns);
            accelerateSkillAnim(ctx, self.profile);
            waitTurnBeginFast(ctx, &self.detect, self.profile);
            casts += 1;
            // ARES 技1/2 会切换高亮部件：刷新敌方 HP/目标与回合态，避免继续按旧目标。
            refreshOrLog(ctx);
            self.enemy_hp = self.detect.getEnemyHpAll();
            st.* = self.captureTurnState();
            self.updateTeamPlan(st);
        }
        return casts;
    }

    /// 御主技能与自动换人（Smart 模式）。返回本回合御主侧动作次数。
    fn dispatchMasterSkills(self: *Turn, st: *TurnState, turn_no: i64) usize {
        _ = turn_no;
        if (self.directive.disable_master_skills) return 0;
        if (std.mem.eql(u8, self.directive.limited_mystic_code, "ares")) {
            return self.dispatchAresMasterSkills(st);
        }
        const mc = self.currentMysticCode() orelse return 0;
        if (self.belief.castsOnTurn(self.total_turn) >= 24) return 0;
        if (!self.openMasterMenu()) return 0;

        // 读取 3 个御主技能 CD/可用状态
        var ready = [_]bool{ false, false, false };
        for (0..3) |idx| {
            if (mystic_code.isMasterSkillOnCooldown(self.detect.ctx, idx)) |is_cd| {
                ready[idx] = !is_cd;
            }
        }
        var did_any = false;

        // 1) 自动 Order Change（换人服技能3）
        if (mc.order_change and ready[2] and !self.order_changed) {
            if (self.orderChangeCandidate(st)) |cand| {
                if (self.performOrderChange(cand.front, cand.back)) {
                    ready[2] = false;
                    did_any = true;
                    st.* = self.captureTurnState();
                    self.updateTeamPlan(st);
                    return 1;
                }
            }
        }

        // 2) 普通御主技能择一施放
        const cap: usize = self.directive.max_skills_per_turn;
        if (cap > 0 and self.belief.castsOnTurn(self.total_turn) >= cap) {
            if (!did_any) keys.tapCenter(self.detect.ctx, keys.masterSkillRect(0));
            return 0;
        }
        const final_sweep_easy = st.is_final_wave and st.hp_readable and
            (((self.profile == .fast) and st.enemy_hp_sum <= 15000 and st.enemy_hp_max <= 10000) or
                (self.profile == .safe and st.enemy_hp_sum <= 6000 and st.enemy_hp_max <= 5000));
        const enemy_easy = (!st.is_final_wave) and st.hp_readable and st.enemy_hp_sum <= (if (self.profile == .fast) @as(i64, 28000) else 18000) and st.enemy_hp_max <= (if (self.profile == .fast) @as(i64, 18000) else 12000);

        var best_idx: ?usize = null;
        var best_prio: i32 = 999;
        var best_target: usize = self.main_carry;
        var best_offense = false;
        var best_turns: u8 = 0;

        for (0..3) |idx| {
            if (!ready[idx]) continue;
            if (self.master_used_turn[idx] == self.total_turn) continue;
            if (mc.order_change and idx == 2) continue; // 换人技不按普通增益处理
            const sm = mc.skills[idx];
            const tags = sm.tags;
            if (self.directive.avoid_buff_skills and (tags & 0x0F) != 0) continue;

            var prio: i32 = 999;
            var target: usize = self.main_carry;
            var offense = false;
            // 治疗
            if ((tags & 256) != 0) {
                self.ensureServantHp(st);
                const mh = self.minAllyHpSlot(st);
                const thresh: i64 = if (self.directive.force_safe) 7500 else if (self.profile == .fast) 2800 else 6600;
                if (mh.hp < thresh) {
                    prio = 55;
                    target = mh.slot;
                }
            }
            // 生存/回避类
            if ((tags & 128) != 0) {
                self.ensureServantHp(st);
                self.ensureEnemyNpFull(st);
                const mh = self.minAllyHpSlot(st);
                const low: i64 = if (self.directive.force_safe) 5800 else if (self.profile == .fast) 3000 else 4200;
                if (st.enemy_np_full or mh.hp < low) {
                    if (50 < prio) {
                        prio = 50;
                        target = mh.slot;
                    }
                }
            }
            // 充能
            if ((tags & 16) != 0 and sm.charge_np > 0 and !final_sweep_easy) {
                const amount = self.effectiveChargeAmtForMc(sm.charge_np);
                if (self.pickAllyForBattery(9, amount, st, false)) |tgt| {
                    if (10 < prio) {
                        prio = 10;
                        target = tgt;
                    }
                }
            }
            // 增伤
            if ((tags & 0x0F) != 0) {
                if (!(final_sweep_easy or (self.profile == .fast and enemy_easy))) {
                    if (20 < prio) {
                        prio = if ((tags & 2048) != 0) 30 else 20;
                        target = if (sm.target_kind == 1) self.main_carry else self.main_carry;
                        offense = true;
                    }
                }
            }
            // 解弱
            if ((tags & 16384) != 0 and !final_sweep_easy and (st.is_final_wave or self.profile == .safe)) {
                if (35 < prio) {
                    prio = 35;
                    target = self.main_carry;
                }
            }
            // NP 回收/产星辅助
            if ((tags & (32 | 64)) != 0 and !enemy_easy and !final_sweep_easy and (st.is_final_wave or self.profile == .safe)) {
                if (36 < prio) {
                    prio = 36;
                    target = self.main_carry;
                }
            }
            if (prio < best_prio) {
                best_prio = prio;
                best_idx = idx;
                best_target = target;
                best_offense = offense;
                best_turns = sm.turns;
            }
        }

        const idx = best_idx orelse {
            if (!did_any) {
                keys.tapCenter(self.detect.ctx, keys.masterSkillRect(0));
                _ = self.detect.ctx.sleepMs(80);
            }
            return 0;
        };
        const ctx = self.detect.ctx;
        const sm = mc.skills[idx];
        ctx.techLogf("info", "御主技能：{s} 技能{d} -> 位{d} (礼装 {d}:{s})", .{ @tagName(self.profile), idx + 1, best_target + 1, mc.id, mc.name });
        keys.tapCenter(ctx, keys.masterSkillRect(idx + 1));
        _ = ctx.sleepMs(if (self.profile == .fast) 110 else 200);
        refreshOrLog(ctx);
        if (handleSkillModalOrFailure(ctx, &self.detect, self.profile, 9, idx, null)) {
            return 0;
        }
        if (sm.target_kind == 1) {
            var centers: [16]i32 = undefined;
            const n = self.detect.getSkillTargetColumns(&centers);
            if (n > 0) {
                const col = @min(n - 1, self.allyTargetColumn(best_target));
                _ = tapSkillTarget(ctx, &self.detect, col);
                _ = ctx.sleepMs(if (self.profile == .fast) 70 else 150);
            }
        } else if (sm.target_kind == 2) {
            const danger = self.enemyDangerRatings(self.enemy_hp);
            const desired = self.bestTargetSlot(self.enemy_hp, null, danger);
            if (closeEnemyStatusPopup(ctx, &self.detect)) refreshOrLog(ctx);
            if (self.detect.hasSkillSelectionOverlay()) {
                _ = ensureEnemyTargeted(ctx, &self.detect, desired);
                _ = ctx.sleepMs(if (self.profile == .fast) 80 else 160);
            }
        }
        self.master_used_turn[idx] = self.total_turn;
        self.belief.recordCast(self.total_turn, 7, 20 + idx, best_target, best_offense, best_turns);
        accelerateSkillAnim(ctx, self.profile);
        waitTurnBeginFast(ctx, &self.detect, self.profile);
        return 1;
    }

    fn effectiveChargeAmtForMc(self: *const Turn, base: i32) i32 {
        _ = self;
        return base;
    }

    fn pickAllyForBattery(self: *const Turn, caster: usize, charge_amt: i32, st: *const TurnState, allow_full_if_boss: bool) ?usize {
        var best_j: ?usize = null;
        var best_score: f64 = -9999.0;
        const charge_f: i64 = @max(10, charge_amt);
        for (0..3) |j| {
            if (!self.slotActive(j)) continue;
            const np_t = self.npTypeOf(j);
            var sc: f64 = 0;
            if (st.np[j] >= 100) {
                if (!allow_full_if_boss) continue;
                sc -= 60.0;
            } else if (st.np[j] + charge_f >= 100) {
                sc += 60.0;
            } else {
                sc += @as(f64, @floatFromInt(st.np[j])) * 0.35;
            }
            if (j == self.main_carry) sc += 45.0;
            if (np_t == 2) {
                if (self.profile == .fast and (!st.is_final_wave or charge_amt >= 30)) sc -= 120.0 else sc -= 40.0;
            } else if (np_t == 1 and st.enemy_alive >= 2) {
                sc += 25.0;
            } else if (np_t == 0 and (st.enemy_alive <= 1 or st.enemy_hp_max >= 55000)) {
                sc += 25.0;
            }
            if (j == caster) sc -= 2.0;
            if (sc > best_score) {
                best_score = sc;
                best_j = j;
            }
        }
        return best_j;
    }

    fn hasReadyAttackNp(self: *const Turn, st: *const TurnState) bool {
        for (0..3) |i| {
            if (!self.slotActive(i)) continue;
            if (st.np[i] >= 100 and self.npTypeOf(i) != 2) return true;
        }
        return false;
    }

    fn anyDpsNeedsNp(self: *const Turn, st: *const TurnState) bool {
        for (0..3) |i| {
            if (!self.slotActive(i)) continue;
            if (self.npTypeOf(i) != 2 and st.np[i] < 100) return true;
        }
        return false;
    }

    /// 保守判断（0.9 乱数下限）当前已有 100% NP 的光炮是否已足够稳杀本波最高血敌人。
    fn canReadyAoeClearWave(self: *const Turn, st: *const TurnState) bool {
        if (!st.hp_readable or st.enemy_hp_max <= 0) return false;
        for (0..3) |i| {
            if (!self.slotActive(i) or st.np[i] < 100) continue;
            if (self.npTypeOf(i) != 1) continue;
            if (self.estAoeNpDmg(i, true) >= st.enemy_hp_max) return true;
        }
        return false;
    }

    fn decideSkillCastSmart(self: *Turn, pos: usize, skill: usize, st: *TurnState) ?SkillDecision {
        // 最低 NP 门槛前置检查（如 U-奥尔加玛丽 S3 需 100% NP、岸波白野 S1 需 10% NP）：
        // 能量不足或 NP 不可读（-1）时直接不点击，避免弹出「由于能量不足，无法使用技能」。
        if (self.battleMetaOf(pos)) |bm| {
            const min_np = bm.skills[skill].min_np;
            if (min_np > 0 and st.np[pos] < min_np) {
                self.detect.ctx.logf("debug", "跳过从者{}技能{}：当前NP={}% < 最低需求{}%", .{
                    pos + 1, skill + 1, st.np[pos], min_np,
                });
                return null;
            }
        }
        const no_hold = self.directive.no_wave_hold or self.directive.target_mode == .rush_break;
        const final_sweep_easy = st.is_final_wave and st.hp_readable and if (no_hold)
            (st.enemy_hp_sum <= 4000 and st.enemy_hp_max <= 3000)
        else
            (st.enemy_hp_sum <= (if (self.profile == .fast) @as(i64, 15000) else 6000) and
                st.enemy_hp_max <= (if (self.profile == .fast) @as(i64, 10000) else 5000));
        const enemy_easy = if (no_hold) false else (final_sweep_easy or ((!st.is_final_wave) and st.hp_readable and
            st.enemy_hp_sum <= (if (self.profile == .fast) @as(i64, 28000) else 18000) and
            st.enemy_hp_max <= (if (self.profile == .fast) @as(i64, 18000) else 12000)));
        const is_boss_wave = (!final_sweep_easy) and (no_hold or st.is_final_wave or (!st.hp_readable) or
            st.enemy_hp_max >= (if (self.profile == .fast) @as(i64, 55000) else 35000));

        const m = self.metaOf(pos) orelse {
            if (self.rowOf(pos)) |r| {
                const typ = r.skills[skill][0];
                const par = r.skills[skill][1];
                if (typ == 0) return null;
                if ((final_sweep_easy or self.directive.avoid_buff_skills) and typ != 7 and typ != 8 and typ != 9) return null;
                if (self.decideSkillCastLegacy(pos, typ, par, st, enemy_easy, is_boss_wave)) |tgt| {
                    return .{
                        .target_slot = if (tgt <= 0) 0 else @intCast(@min(2, tgt - 1)),
                        .prio = if (typ == 2) 10 else if (typ == 1 or typ == 3) 20 else 40,
                        .untargeted_known = false,
                    };
                }
                return null;
            }
            // 未收录新从者保守兜底：仅在终波或中高血量波释放，优先选主 C 为目标。
            if (st.is_final_wave or (!enemy_easy and st.enemy_hp_max >= 40000)) {
                return .{ .target_slot = self.main_carry, .prio = 45, .untargeted_known = false };
            }
            return null;
        };

        const smeta = m.skills[skill];
        if (smeta.tags == 0) {
            if (self.rowOf(pos)) |r| {
                const typ = r.skills[skill][0];
                const par = r.skills[skill][1];
                if (typ != 0) {
                    if ((final_sweep_easy or self.directive.avoid_buff_skills) and typ != 7 and typ != 8 and typ != 9) return null;
                    if (self.decideSkillCastLegacy(pos, typ, par, st, enemy_easy, is_boss_wave)) |tgt| {
                        return .{
                            .target_slot = if (tgt <= 0) 0 else @intCast(@min(2, tgt - 1)),
                            .prio = if (typ == 2) 10 else 25,
                            .untargeted_known = smeta.target_kind == 0,
                        };
                    }
                    return null;
                }
            }
            if (is_boss_wave) {
                return .{ .target_slot = self.main_carry, .prio = 45, .untargeted_known = smeta.target_kind == 0 };
            }
            return null;
        }

        const untargeted = smeta.target_kind == 0 or smeta.target_kind == 2;
        const opt_slot: usize = @intCast(std.math.clamp(m.np_color, 0, 2));
        const extra_tags: u32 = if (self.battleMetaOf(pos)) |bm| bm.skills[skill].tags else 0;

        // 1T 增伤/充能类技能与伤害宝具同步：规则要求时，无可用攻击宝具的回合先留手。
        if (self.directive.sync_buff_with_np and !final_sweep_easy and !self.hasReadyAttackNp(st) and
            smeta.has(tables.SkillTag.short_1t) and
            (smeta.has(tables.SkillTag.offense) or smeta.has(tables.SkillTag.np_charge)))
        {
            return null;
        }

        // 伊凡类 Boss：规则要求时先对 Boss 施放敌方强化解除技能（削魔导书结界/可解除 Buff）。
        if (self.directive.buff_remove_on_boss and
            (extra_tags & battlemeta.SkillBits.enemy_buff_remove) != 0 and
            smeta.target_kind == 2 and !final_sweep_easy and
            (st.is_final_wave or is_boss_wave or st.enemy_hp_max >= 30000))
        {
            return .{ .target_slot = self.main_carry, .prio = 8, .untargeted_known = false, .enemy_target = self.main_carry };
        }

        // 法规之城类：主动增益会触发惩罚，避免使用纯增伤/产星回收类 Buff 技能。
        if (self.directive.avoid_buff_skills and smeta.has(tables.SkillTag.offense)) return null;

        // 无敌贯通/必中/无视防御：终波或 Boss 波值得提前挂上（如烟雾镜每回合多次无敌）。
        if (!self.directive.avoid_buff_skills and (extra_tags & (4096 | 8192 | 131072)) != 0 and
            !final_sweep_easy and (st.is_final_wave or is_boss_wave))
        {
            return .{
                .target_slot = if (smeta.target_kind == 1) self.main_carry else pos,
                .prio = 28,
                .untargeted_known = untargeted,
            };
        }

        // 1. 纯生存 / 治疗类
        if (smeta.isPureDefensiveOrHeal()) {
            if (smeta.has(tables.SkillTag.heal)) {
                self.ensureServantHp(st);
                var min_hp: i64 = 999999;
                var min_pos: usize = pos;
                for (0..3) |j| {
                    if (!self.slotActive(j)) continue;
                    // 护尼莫：助战/NPC 位视为更低血，治疗优先指向它
                    const key_hp = st.hp[j] - (if (self.directive.protect_support and self.detect.isServantFriend(j)) @as(i64, 6000) else 0);
                    if (key_hp < min_hp) {
                        min_hp = key_hp;
                        min_pos = j;
                    }
                }
                const thresh: i64 = if (self.directive.force_safe) 7500 else if (self.profile == .fast) 2800 else 6600;
                if (min_hp < thresh) {
                    return .{
                        .target_slot = if (smeta.target_kind == 1) min_pos else self.main_carry,
                        .prio = 55,
                        .untargeted_known = untargeted,
                    };
                }
            }
            if (smeta.has(tables.SkillTag.survive)) {
                self.ensureServantHp(st);
                self.ensureEnemyNpFull(st);
                const protect_bonus: i64 = if (self.directive.protect_support and self.detect.isServantFriend(pos)) 4000 else 0;
                const low_hp = st.hp[pos] < ((if (self.directive.force_safe) @as(i64, 5800) else if (self.profile == .fast) @as(i64, 3000) else 4200) + protect_bonus);
                const urgent = st.enemy_np_full and (self.profile == .safe or (st.is_final_wave and st.enemy_hp_max >= 60000));
                const stall_rotate = self.directive.target_mode == .stall_survive and (self.stage_turn >= 2 or st.enemy_alive >= 1) and st.hp[pos] < 9500;
                if (low_hp or urgent or stall_rotate) {
                    return .{
                        .target_slot = if (smeta.target_kind == 1) self.main_carry else pos,
                        .prio = 52,
                        .untargeted_known = untargeted,
                    };
                }
            }
            return null;
        }

        // 2. 纯控场类
        if (smeta.has(tables.SkillTag.control) and !smeta.has(tables.SkillTag.offense | tables.SkillTag.np_charge)) {
            self.ensureEnemyNpFull(st);
            if (st.enemy_np_full and (self.profile == .safe or is_boss_wave)) {
                return .{ .target_slot = pos, .prio = 50, .untargeted_known = untargeted, .is_control = true };
            }
            return null;
        }

        // 速刷终波：若已就绪的光炮在 0.9 乱数下限下已稳杀最高血敌人，不再释放多余增伤/充能/产星技能。
        const final_wave_np_guaranteed = self.profile == .fast and !no_hold and !self.directive.force_safe and
            st.is_final_wave and self.canReadyAoeClearWave(st);

        // 3. 充能类（最高优先级先抬 NP，便于后续判断）
        if (smeta.has(tables.SkillTag.np_charge)) {
            if (final_sweep_easy or final_wave_np_guaranteed) return null;
            if (self.profile == .fast and self.directive.avoid_buff_skills and enemy_easy) return null;
            const has_offense = smeta.has(tables.SkillTag.offense);
            if (smeta.target_kind == 1) {
                if (self.profile == .fast and enemy_easy and self.hasReadyAttackNp(st)) return null;
                const allow_full = has_offense and st.is_final_wave and st.enemy_hp_max >= 50000;
                const charge_est = self.effectiveChargeAmt(pos, skill, smeta.charge_np);
                if (self.pickAllyForBattery(pos, charge_est, st, allow_full)) |tgt| {
                    return .{ .target_slot = tgt, .prio = 10, .untargeted_known = false };
                }
                return null;
            }
            if (smeta.has(tables.SkillTag.team_ally)) {
                if (final_sweep_easy) return null;
                if (self.profile == .fast and enemy_easy and self.hasReadyAttackNp(st) and !has_offense) return null;
                if (self.anyDpsNeedsNp(st) or (has_offense and (st.is_final_wave or !enemy_easy))) {
                    const tgt = if (smeta.target_kind == 3) opt_slot else self.main_carry;
                    return .{ .target_slot = tgt, .prio = 12, .untargeted_known = untargeted };
                }
                return null;
            }
            // 自充
            if (st.np[pos] >= 100) {
                if (!(has_offense and (st.is_final_wave or is_boss_wave) and pos == self.main_carry)) return null;
            }
            if (self.profile == .fast and enemy_easy and self.hasReadyAttackNp(st)) return null;
            if (smeta.has(tables.SkillTag.short_1t) and !st.is_final_wave and enemy_easy and self.main_carry != pos) return null;
            const tgt = if (smeta.target_kind == 3) opt_slot else pos;
            return .{ .target_slot = tgt, .prio = 14, .untargeted_known = untargeted };
        }

        // 4. 增伤/攻防混合类
        if (smeta.has(tables.SkillTag.offense)) {
            if (self.directive.avoid_buff_skills) return null;
            if (final_sweep_easy or final_wave_np_guaranteed) return null;
            const is_1t = smeta.has(tables.SkillTag.short_1t);
            if (self.directive.sync_buff_with_np and is_1t and !self.hasReadyAttackNp(st)) return null;
            if (is_1t) {
                if (no_hold) {
                    // 限编/竞速破条不留 1T 爆发技能
                } else if (self.profile == .fast and !st.is_final_wave) {
                    const high_wave = (!st.hp_readable) or st.enemy_hp_max >= 32000 or st.enemy_hp_sum >= 45000;
                    const carrying_np = st.hp_readable and st.enemy_hp_max >= 26000 and
                        ((smeta.target_kind == 1 and st.np[self.main_carry] >= 100) or (smeta.target_kind != 1 and st.np[pos] >= 100));
                    if (!high_wave and !carrying_np) return null;
                } else if (enemy_easy and !st.is_final_wave) {
                    return null;
                }
            } else if (!no_hold and self.profile == .fast and enemy_easy and st.waves_left >= 2) {
                // 超简单 1T 杂鱼波省动画保留 3T Buff 给第 2~3 波
                return null;
            }
            if (smeta.target_kind == 1) {
                // 单体增伤给主 C（非辅助）
                const tgt = self.main_carry;
                if (self.profile == .fast and self.npTypeOf(tgt) == 2 and !is_boss_wave) return null;
                return .{ .target_slot = tgt, .prio = if (is_1t) 30 else 20, .untargeted_known = false };
            }
            const tgt = if (smeta.target_kind == 3) opt_slot else pos;
            return .{ .target_slot = tgt, .prio = if (is_1t) 32 else 22, .untargeted_known = untargeted };
        }

        // 5. NP 回收率 / 产星辅助类（不无脑点）
        if (smeta.has(tables.SkillTag.np_gain | tables.SkillTag.star)) {
            if (self.directive.avoid_buff_skills) return null;
            if (enemy_easy or final_wave_np_guaranteed) return null;
            if (smeta.target_kind == 1) {
                if (st.np[self.main_carry] < 100 or is_boss_wave) {
                    return .{ .target_slot = self.main_carry, .prio = 36, .untargeted_known = false };
                }
                return null;
            }
            if (st.np[pos] < 100 or is_boss_wave) {
                const tgt = if (smeta.target_kind == 3) opt_slot else pos;
                return .{ .target_slot = tgt, .prio = 38, .untargeted_known = untargeted };
            }
            return null;
        }

        // 6. 剩余携带 survive 混合类（例如无敌产星等）：仅终波或高压启用
        if (smeta.has(tables.SkillTag.survive)) {
            self.ensureServantHp(st);
            self.ensureEnemyNpFull(st);
            if (st.enemy_np_full or (self.profile == .safe and st.hp[pos] < 4500)) {
                return .{ .target_slot = if (smeta.target_kind == 1) self.main_carry else pos, .prio = 52, .untargeted_known = untargeted };
            }
            return null;
        }
        return null;
    }

    fn decideSkillCastLegacy(self: *Turn, pos: usize, typ: i32, par: i32, st: *TurnState, enemy_easy: bool, is_boss_wave: bool) ?i32 {
        switch (typ) {
            1 => {
                if (self.profile == .fast and enemy_easy and st.waves_left >= 2) return null;
                return @intCast(pos + 1);
            },
            2 => {
                var np = st.np;
                switch (par) {
                    0 => {
                        if (self.anyDpsNeedsNp(st)) return 0;
                    },
                    1 => {
                        if (self.profile == .fast and enemy_easy and self.hasReadyAttackNp(st)) return null;
                        if (self.pickAllyForBattery(pos, 30, st, false)) |tgt| return @intCast(tgt + 1);
                    },
                    2 => {
                        np[pos] = 100;
                        if (np[0] < 100 or np[1] < 100 or np[2] < 100) return 0;
                    },
                    3, 4 => {
                        if (self.stage_turn <= 1 and !enemy_easy) return 0;
                    },
                    5 => {
                        if (np[pos] < 100 and !(self.profile == .fast and enemy_easy and self.hasReadyAttackNp(st))) {
                            return @intCast(pos + 1);
                        }
                    },
                    else => return 0,
                }
                return null;
            },
            3 => {
                switch (par) {
                    0, 3, 4 => {
                        if (st.np[0] >= 100 or st.np[1] >= 100 or st.np[2] >= 100) return 0;
                    },
                    1 => {
                        if (st.np[self.main_carry] >= 100) return @intCast(self.main_carry + 1);
                        var tgt: usize = 0;
                        for (st.np, 0..) |v, i| {
                            if (v > st.np[tgt]) tgt = i;
                        }
                        if (st.np[tgt] >= 100) return @intCast(tgt + 1);
                    },
                    2 => {
                        for (0..3) |i| {
                            if (i != pos and st.np[i] >= 100) return 0;
                        }
                    },
                    5 => {
                        if (st.np[pos] >= 100) return @intCast(pos + 1);
                    },
                    else => return 0,
                }
                return null;
            },
            4, 5, 6 => {
                if (self.profile == .fast and enemy_easy and !st.is_final_wave) return null;
                return @intCast(self.main_carry + 1);
            },
            7 => {
                self.ensureServantHp(st);
                const thresh: i64 = if (self.profile == .fast) 2800 else 6600;
                switch (par) {
                    0 => {
                        if (st.hp[0] < thresh or st.hp[1] < thresh or st.hp[2] < thresh) return 0;
                    },
                    1 => {
                        var tgt: usize = 0;
                        for (st.hp, 0..) |v, i| {
                            if (v < st.hp[tgt]) tgt = i;
                        }
                        if (st.hp[tgt] < thresh) return @intCast(tgt + 1);
                    },
                    2 => {
                        for (0..3) |i| {
                            if (i != pos and st.hp[i] < thresh) return 0;
                        }
                    },
                    5 => {
                        if (st.hp[pos] < thresh) return @intCast(pos + 1);
                    },
                    else => {},
                }
                return null;
            },
            8 => {
                self.ensureEnemyNpFull(st);
                if (st.enemy_np_full and (self.profile == .safe or is_boss_wave)) return @intCast(pos + 1);
                return null;
            },
            9 => {
                self.ensureServantHp(st);
                self.ensureEnemyNpFull(st);
                if (st.hp[pos] < (if (self.profile == .fast) @as(i64, 2800) else 3500)) return @intCast(pos + 1);
                if (st.enemy_np_full and (self.profile == .safe or is_boss_wave)) return @intCast(pos + 1);
                return null;
            },
            else => return null,
        }
    }

    /// 安全关闭未知/未支持的技能选项菜单（避免卡在选择界面）。
    fn cancelSkillOptionMenu(self: *Turn) void {
        const ctx = self.detect.ctx;
        keys.tapCenter(ctx, keys.backRect());
        _ = ctx.sleepMs(140);
        refreshOrLog(ctx);
        if (mystic_code.isSkillOptionMenuOpen(ctx)) {
            keys.tapCenter(ctx, keys.backRect());
            _ = ctx.sleepMs(160);
            refreshOrLog(ctx);
        }
    }

    fn castServantSkillFast(self: *Turn, pos: usize, skill: usize, target_slot: usize, untargeted_known: bool) bool {
        const ctx = self.detect.ctx;
        keys.tapCenter(ctx, keys.servantSkillRect(pos, skill));
        _ = ctx.sleepMs(if (self.profile == .fast) 95 else 260);
        refreshOrLog(ctx);

        if (handleSkillModalOrFailure(ctx, &self.detect, self.profile, pos, skill, &self.countdown_s[pos])) return false;

        const target_kind: u8 = if (self.battleMetaOf(pos)) |b|
            b.skills[skill].target_kind
        else if (self.metaOf(pos)) |m|
            m.skills[skill].target_kind
        else
            0;

        // 多选分支技能：检测到选项菜单先安全取消并跳过本技能（避免误点/卡界面）；
        // 具体选项自动选择留待模板/偏好接入。
        if (target_kind == 3 and mystic_code.isSkillOptionMenuOpen(ctx)) {
            ctx.techLogf("warn", "从者{}技能{}出现选项菜单，当前安全取消本回合该技能", .{ pos + 1, skill + 1 });
            self.cancelSkillOptionMenu();
            self.countdown_s[pos][skill] = 1;
            waitTurnBeginFast(ctx, &self.detect, self.profile);
            return false;
        }

        // 敌方单体技能：识别选中覆盖层后由 ensureEnemyTargeted 幂等选敌
        // （已带蓝框则跳过，绝不因覆盖层仍在而盲点第二次，避免弹出状态详情）。
        if (target_kind == 2) {
            const danger = self.enemyDangerRatings(self.enemy_hp);
            const desired = self.bestTargetSlot(self.enemy_hp, null, danger);
            if (closeEnemyStatusPopup(ctx, &self.detect)) refreshOrLog(ctx);
            if (self.detect.hasSkillSelectionOverlay()) {
                _ = ensureEnemyTargeted(ctx, &self.detect, desired);
                _ = ctx.sleepMs(if (self.profile == .fast) 80 else 160);
                refreshOrLog(ctx);
                ctx.logf("debug", "敌方目标技能 {d}-{d} -> 敌位 {d}", .{ pos + 1, skill + 1, desired + 1 });
            }
            self.countdown_s[pos][skill] = 1;
            accelerateSkillAnim(ctx, self.profile);
            waitTurnBeginFast(ctx, &self.detect, self.profile);
            return true;
        }

        // 友方单体技能：把逻辑槽位映射为当前实际目标列（前排减员/限编不错位）。
        if (target_kind == 1) {
            var centers: [16]i32 = undefined;
            const n = self.detect.getSkillTargetColumns(&centers);
            if (n > 0) {
                const col = @min(n - 1, self.allyTargetColumn(target_slot));
                _ = tapSkillTarget(ctx, &self.detect, col);
                _ = ctx.sleepMs(if (self.profile == .fast) 60 else 150);
                ctx.logf("debug", "友方目标技能 {d}-{d} 槽位{d} -> 目标列{d}/{d}", .{ pos + 1, skill + 1, target_slot + 1, col + 1, n });
            } else {
                ctx.techLogf("debug", "友方目标技能 {d}-{d} 未检测到选人覆盖层，跳过目标点击（fail-closed）", .{ pos + 1, skill + 1 });
            }
        } else {
            const n_targets = self.detect.getSkillTargetCount();
            if (n_targets > 0) {
                const col = @min(n_targets - 1, self.allyTargetColumn(target_slot));
                _ = tapSkillTarget(ctx, &self.detect, col);
                _ = ctx.sleepMs(if (self.profile == .fast) 60 else 150);
                ctx.logf("debug", "技能 {d}-{d} 出现选人覆盖层 -> 目标列{d}/{d}", .{ pos + 1, skill + 1, col + 1, n_targets });
            } else if (!untargeted_known) {
                // 仅在未知是否无选人框时留短缓冲防止动画还没进
            }
        }
        self.countdown_s[pos][skill] = 1;
        accelerateSkillAnim(ctx, self.profile);
        waitTurnBeginFast(ctx, &self.detect, self.profile);
        return true;
    }

    /// Turn 选卡评分（修正首卡色 bug、加入 Mighty Chain/多怪切目标/高血连携与 ATK 权重）。
    fn evaluate(
        picks: []const usize,
        color8: [8]u8,
        sealed5: [5]bool,
        resist8: [8]f64,
        crit5: [5]f64,
        group8: [8]u8,
        np_not_ready: [3]bool,
        eval_ctx: EvalContext,
    ) f64 {
        var chain_error = false;
        for (picks) |p| {
            if (p < 5 and sealed5[p]) chain_error = true;
        }
        var seen = [_]bool{ false, false, false };
        var distinct: usize = 0;
        var only_color: u8 = 0;
        for (picks) |p| {
            const c = color8[p];
            if (!seen[c]) {
                seen[c] = true;
                distinct += 1;
                only_color = c;
            }
        }
        const code: i32 = if (distinct == 1) @intCast(only_color) else if (distinct == 3) 3 else -1;
        // 修正：首卡染色看 picks[0]，三色 Mighty Chain 视为三首卡同时生效 (fb = 7)
        const fb: u32 = if (code == 3) 7 else (@as(u32, 1) << @intCast(color8[picks[0]]));
        // 对齐 Mooncell 指令卡伤害倍率比例（Arts 1.0 / Quick 0.8 / Buster 1.5；首位红 +0.5）
        const turn_color_w = [_]f64{ 1.0, 0.8, 1.5 };
        var score: f64 = 0;
        for (picks, 0..) |p, i| {
            if (p >= 5) continue;
            const bonus: f64 = (if ((fb & 4) != 0) @as(f64, 0.5) else 0) + (if ((fb & 1) != 0) @as(f64, 0.1) else 0);
            var crit_boost = crit5[p];
            if ((fb & 2) != 0) crit_boost += 0.2;
            const g = group8[p];
            const atk_w: f64 = if (g < 3)
                0.85 + 0.15 * @min(1.6, @as(f64, @floatFromInt(@max(1000, eval_ctx.servant_atk[g]))) / 10000.0)
            else
                1.0;
            var term = (bonus + card.position_weight[i] * turn_color_w[color8[p]]) *
                (1.0 + @min(1.0, crit_boost)) +
                @as(f64, @floatFromInt(@intFromBool(code == 2)));
            // Mighty Chain (code == 3) 已享受首红 +0.5，此时将红卡放第 3 位吃 2.1 倍率 (Q-A-B) 伤害更高，不再强行拉首红。
            if (eval_ctx.first_buster and code != 3 and i == 0 and color8[p] == 2) term += 0.45;
            if (eval_ctx.finish_low_hp and color8[p] == 2) term += 0.28;
            score += term * resist8[p] * atk_w * @as(f64, @floatFromInt(@intFromBool(!sealed5[p])));
        }
        if (code == 3) score += 2.6;
        // 同色三连携优先（邪龙小姐测验类逐色解除耐性机制）。
        if (eval_ctx.prefer_same_color_chain and code >= 0 and code <= 2) score += 3.5;
        if (eval_ctx.preferred_combo) |pat| {
            if (picks[0] < 5 and picks[1] < 5 and picks[2] < 5 and
                color8[picks[0]] == pat[0] and color8[picks[1]] == pat[1] and color8[picks[2]] == pat[2])
            {
                score += 8.0;
            }
            // 宝具回合：仅当指定色序含 Buster 时才奖励宝具 + 两张 Buster（避免误偏蓝/绿卡队）。
            if (pat[0] == 2 or pat[1] == 2 or pat[2] == 2) {
                var has_np = false;
                var card_colors: [2]u8 = undefined;
                var card_n: usize = 0;
                for (picks) |p| {
                    if (p >= 5) {
                        has_np = true;
                    } else if (card_n < 2) {
                        card_colors[card_n] = color8[p];
                        card_n += 1;
                    }
                }
                if (has_np and card_n == 2 and card_colors[0] == 2 and card_colors[1] == 2) score += 6.0;
            }
        }

        var same_group = true;
        for (picks[1..]) |p| {
            if (group8[p] != group8[picks[0]]) same_group = false;
        }
        if (eval_ctx.multi_kill) {
            var switches: usize = 0;
            var prev: ?u8 = null;
            for (picks) |p| {
                if (p >= 5) continue;
                if (prev) |pv| {
                    if (group8[p] != pv) switches += 1;
                }
                prev = group8[p];
            }
            score += 5.5 * @as(f64, @floatFromInt(switches));
            if (same_group) score -= 4.5;
        } else if (!chain_error and same_group) {
            // 极致 Brave Chain (same_group + B/A/Q 三色) 额外加分，对齐冠位战连携收益。
            const grp_bonus: f64 = if (code == -1) 2.4 else if (code == 3) 4.4 else 3.8;
            score += grp_bonus * resist8[picks[0]];
        }

        if (code == 0) {
            var seen_groups = [_]bool{ false, false, false };
            var count: usize = 0;
            for (picks) |p| {
                if (p >= 5) continue;
                const g = group8[p];
                if (g < 3 and np_not_ready[g] and !seen_groups[g]) {
                    seen_groups[g] = true;
                    count += 1;
                }
            }
            const arts_w: f64 = if (eval_ctx.prefers_np_recharge) 3.2 else 2.1;
            score += arts_w * @as(f64, @floatFromInt(count));
        } else if (eval_ctx.prefers_np_recharge) {
            if (color8[picks[0]] == 0) score += 0.9;
            for (picks) |p| {
                if (p < 5 and color8[p] == 0) {
                    const g = group8[p];
                    if (g < 3 and np_not_ready[g]) score += 0.55;
                }
            }
        }
        if (code == 1) score += 3.0;
        if (eval_ctx.prefers_np_recharge) {
            const first_np = picks.len > 0 and picks[0] >= 5;
            score += battle_planner.handNpGain(&color8, picks, first_np) * 0.18;
        }
        return score;
    }

    fn hasNonImmortalAlive(self: *const Turn, hp: [6]i64) bool {
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        for (0..max_slots) |e| {
            if (hp[e] > 0 and !self.immortal_mask[e]) return true;
        }
        return false;
    }

    fn enemyDangerRatings(self: *Turn, hp: [6]i64) [6]u8 {
        var danger: [6]u8 = @splat(0);
        if (countAlive(hp) < 2) return danger;
        if (!(self.directive.focus_danger_np or self.directive.force_safe or self.profile == .safe)) return danger;
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        for (0..max_slots) |e| {
            if (hp[e] <= 0) continue;
            const en = self.detect.getEnemyNp(e);
            if (en[1] > 0) {
                if (en[0] >= en[1]) {
                    danger[e] = 2;
                } else if (en[0] + 1 == en[1]) {
                    danger[e] = 1;
                }
            }
        }
        return danger;
    }

    fn bestSingleNpTarget(self: *const Turn, pos: usize, hp: [6]i64, danger: [6]u8) ?usize {
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        const skip_immortal = self.hasNonImmortalAlive(hp);
        var best_e: ?usize = null;
        var best_score: i64 = -1;
        for (0..max_slots) |e| {
            if (hp[e] <= 0 or (skip_immortal and self.immortal_mask[e])) continue;
            const dmg = self.estSingleNpDmg(pos, e, false);
            var sc = dmg;
            if (dmg * 11 >= hp[e] * 10) {
                sc += 24000 + @divTrunc(hp[e], 20);
            }
            sc += if (danger[e] >= 2) @as(i64, 12000) else if (danger[e] == 1) 4000 else 0;
            if (sc > best_score) {
                best_score = sc;
                best_e = e;
            }
        }
        return best_e;
    }

    fn bestTargetSlot(self: *const Turn, hp: [6]i64, st_carrier: ?usize, danger: [6]u8) usize {
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        const skip_immortal = self.hasNonImmortalAlive(hp) and !self.directive.focus_immortal_for_guts;
        const max_hp = @max(@as(i64, 1), maxAliveHp(hp));
        if (st_carrier) |sc_pos| {
            if (self.directive.target_mode != .adds_first and self.directive.target_mode != .focus_boss_first) {
                if (self.bestSingleNpTarget(sc_pos, hp, danger)) |e| return e;
            }
        }
        var best_tgt: usize = 0;
        var best_sc: f64 = -1e9;
        for (0..max_slots) |e| {
            if (hp[e] <= 0 or (skip_immortal and self.immortal_mask[e])) continue;
            const ec = self.enemy_class[e];
            var carry_adv: f64 = 1.0;
            var team_adv: f64 = 0.0;
            var team_n: usize = 0;
            for (0..3) |p| {
                if (!self.slotActive(p) or self.servant_class[p] < 0 or ec < 0) continue;
                const adv = detect_mod.Detect.classAdvantage(self.servant_class[p], ec);
                if (p == self.main_carry) carry_adv = adv;
                team_adv += adv;
                team_n += 1;
            }
            const avg_adv = if (team_n > 0) team_adv / @as(f64, @floatFromInt(team_n)) else 1.0;
            const hp_ratio = @as(f64, @floatFromInt(hp[e])) / @as(f64, @floatFromInt(max_hp));
            const danger_bonus: f64 = if (danger[e] >= 2) 42.0 else if (danger[e] == 1) 16.0 else 0.0;
            var sc: f64 = switch (self.directive.target_mode) {
                .adds_first => (1.0 - hp_ratio) * 60.0 + carry_adv * 16.0 + danger_bonus * 0.4,
                .focus_boss_first => hp_ratio * 55.0 + carry_adv * 22.0 + danger_bonus * 0.5,
                // 多职阶混编：严选主C克制、打高血目标，弱化收残，避免 AoE 均摊。
                .multi_class_sweep => 88.0 * carry_adv + 10.0 * avg_adv + hp_ratio * 20.0 + danger_bonus * 0.9,
                // 限时破条：集中高血本体 + 主C克制，不收残血小怪。
                .rush_break => 46.0 * carry_adv + hp_ratio * 42.0 + danger_bonus * 0.7,
                else => 35.0 * carry_adv + 12.0 * avg_adv + 24.0 * (1.0 - hp_ratio) + danger_bonus,
            };
            sc += self.enemyNamePriorityBonus(e);
            // 帕里斯类关卡：通关条件是触发敌方战续，优先打疑似无限战续目标直到触发。
            if (self.directive.focus_immortal_for_guts and self.immortal_mask[e]) sc += 120.0;
            if (sc > best_sc) {
                best_sc = sc;
                best_tgt = e;
            }
        }
        return if (best_sc > -1e8) best_tgt else (highestAlive(hp) orelse 0);
    }

    /// 战术阶段选敌：结合幕间攻略目标规则、敌方满充能危险度、主 C 职阶克制与单体宝具伤害预选目标。
    fn chooseTacticalTarget(self: *Turn, st: *TurnState, skills_cast: bool) void {
        if (!st.hp_readable or st.enemy_alive == 0) return;
        if (skills_cast) {
            var np_pos: [3]usize = undefined;
            var np_n: usize = 0;
            for (0..3) |i| {
                if (self.slotActive(i) and st.np[i] < 100 and self.npTypeOf(i) == 0) {
                    np_pos[np_n] = i;
                    np_n += 1;
                }
            }
            const np_all = self.detect.getFieldServantNpList(np_pos[0..np_n]);
            for (np_pos[0..np_n]) |i| st.np[i] = np_all[i];
        }
        var st_carrier: ?usize = null;
        var st_atk: i64 = -1;
        for (0..3) |i| {
            if (!self.slotActive(i) or st.np[i] < 100 or self.npTypeOf(i) != 0) continue;
            const atk = self.atkOf(i);
            if (st_carrier == null or atk > st_atk) {
                st_carrier = i;
                st_atk = atk;
            }
        }
        const danger = self.enemyDangerRatings(self.enemy_hp);
        const best_tgt = self.bestTargetSlot(self.enemy_hp, st_carrier, danger);
        const prev = self.target;
        self.target = best_tgt;
        if (self.stage_turn == 1 or self.target != prev or self.enemy_hp[prev] <= 0 or self.immortal_mask[prev]) {
            const ctx = self.detect.ctx;
            if (closeEnemyStatusPopup(ctx, &self.detect)) refreshOrLog(ctx);
            if (self.detect.isTurnBegin() or self.detect.areCommandCardsVisible() or self.detect.hasSkillSelectionOverlay()) {
                _ = ensureEnemyTargeted(ctx, &self.detect, self.target);
                _ = ctx.sleepMs(if (self.profile == .fast) 60 else 120);
            } else {
                ctx.techLog("warn", "当前未确认可点击敌位的战斗界面，跳过敌位预选");
            }
        }
    }

    fn npMultiplierPct(self: *const Turn, pos: usize) i32 {
        const bm = self.battleMetaOf(pos) orelse return 0;
        const m1 = bm.np_mult1;
        const m5 = bm.np_mult5;
        if (m1 <= 0) return 0;
        const lv = std.math.clamp(self.servant_np_lv[pos], 1, 5);
        if (lv <= 1 or m5 <= m1) return m1;
        if (lv >= 5) return m5;
        // NP2..4 按常规宝具成长曲线插值
        const ratio: f64 = (npDmgScale(lv) - 1.0) / (npDmgScale(5) - 1.0);
        return @intFromFloat(@round(@as(f64, @floatFromInt(m1)) +
            @as(f64, @floatFromInt(m5 - m1)) * std.math.clamp(ratio, 0.0, 1.0)));
    }

    fn estAoeNpDmg(self: *const Turn, pos: usize, conservative: bool) i64 {
        const atk_f = @as(f64, @floatFromInt(@max(6000, self.atkOf(pos)))) / 10000.0;
        var adv_sum: f64 = 0.0;
        var count: usize = 0;
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        for (0..max_slots) |e| {
            if (self.enemy_hp[e] <= 0) continue;
            const ec = self.enemy_class[e];
            if (ec >= 0) {
                adv_sum += detect_mod.Detect.classAdvantage(self.servant_class[pos], ec);
                count += 1;
            }
        }
        const avg_adv = if (count > 0) adv_sum / @as(f64, @floatFromInt(count)) else 1.0;
        const sk_m = skillDmgScale(self.servant_skill_lv[pos]);
        const mult = self.npMultiplierPct(pos);
        if (mult > 0) {
            return battle_planner.estimateNpDamageDetailed(
                self.atkOf(pos),
                mult,
                self.npColorOf(pos),
                self.servant_class[pos],
                avg_adv,
                sk_m,
                self.belief.offenseBuffBonus(pos, self.total_turn),
                conservative,
            );
        }
        const base: f64 = if (conservative) 16000.0 else 22000.0;
        const np_m = npDmgScale(self.servant_np_lv[pos]);
        return @intFromFloat(@round(base * avg_adv * atk_f * np_m * sk_m));
    }

    fn estSingleNpDmg(self: *const Turn, pos: usize, target_pos: usize, conservative: bool) i64 {
        const atk_f = @as(f64, @floatFromInt(@max(6000, self.atkOf(pos)))) / 10000.0;
        const adv = detect_mod.Detect.classAdvantage(self.servant_class[pos], self.enemy_class[target_pos]);
        const sk_m = skillDmgScale(self.servant_skill_lv[pos]);
        const mult = self.npMultiplierPct(pos);
        if (mult > 0) {
            return battle_planner.estimateNpDamageDetailed(
                self.atkOf(pos),
                mult,
                self.npColorOf(pos),
                self.servant_class[pos],
                adv,
                sk_m,
                self.belief.offenseBuffBonus(pos, self.total_turn),
                conservative,
            );
        }
        const base: f64 = if (conservative) 34000.0 else 46000.0;
        const np_m = npDmgScale(self.servant_np_lv[pos]);
        return @intFromFloat(@round(base * adv * atk_f * np_m * sk_m));
    }

    pub fn selectCard(self: *Turn) void {
        const ctx = self.detect.ctx;
        self.ensureRows();
        ensureBattleSpeed2x(ctx, &self.detect, &self.speed_checked);

        const ready = self.detect.isHouguReadyAtCards();

        // 修正：0=单体(ST), 1=光炮(AoE), 2=辅助(Support)
        var support_buf: [3]usize = undefined;
        var area_buf: [3]usize = undefined;
        var targeted_buf: [3]usize = undefined;
        var support_n: usize = 0;
        var area_n: usize = 0;
        var targeted_n: usize = 0;
        // 机制关：前 N 个全场回合不交宝具（如盖提亚前 3 回合宝具耐性极高），不随波次重置。
        const np_hold = self.directive.hold_np_turns > 0 and
            self.total_turn <= @as(i64, self.directive.hold_np_turns);
        for (0..3) |j| {
            if (np_hold) break;
            if (!ready[j] or !self.slotActive(j)) continue;
            if (self.servant_id[j] == 0) {
                // 未知新从者已满 NP：在末波或非低血波按 AoE 保守出牌
                area_buf[area_n] = j;
                area_n += 1;
                continue;
            }
            const cat = self.npTypeOf(j);
            if (cat == 0) {
                targeted_buf[targeted_n] = j;
                targeted_n += 1;
            } else if (cat == 1) {
                area_buf[area_n] = j;
                area_n += 1;
            } else {
                support_buf[support_n] = j;
                support_n += 1;
            }
        }

        var sum_hp: i64 = 0;
        var alive: usize = 0;
        var max_hp: i64 = 0;
        for (self.enemy_hp) |hp| {
            sum_hp += hp;
            if (hp > 0) alive += 1;
            max_hp = @max(max_hp, hp);
        }
        const hp_readable = sum_hp > 0;
        const is_final = self.stage_total > 0 and self.stage >= self.stage_total;
        const conservative = self.profile == .safe or is_final;
        // 多血条/Break 不确定（主线/高难 Boss 规则）：保守保留后续宝具，不用“已击杀”盲目截断。
        const break_uncertain = self.directive.target_mode == .focus_boss_first or
            self.directive.target_mode == .rush_break or self.directive.detect_immortal_boss;

        // 光炮排序：预估高伤光炮排前面，尽量 1 发清场省动画
        if (area_n > 1) {
            var a: usize = 0;
            while (a < area_n) : (a += 1) {
                var b: usize = a + 1;
                while (b < area_n) : (b += 1) {
                    if (self.estAoeNpDmg(area_buf[b], conservative) > self.estAoeNpDmg(area_buf[a], conservative)) {
                        const tmp = area_buf[a];
                        area_buf[a] = area_buf[b];
                        area_buf[b] = tmp;
                    }
                }
            }
        }

        // 光炮门控 + 防多余动画溢杀（残血收尾直接平砍省宝具动画；终波覆盖至 3 只低血杂兵）
        const final_easy_kill = is_final and hp_readable and
            ((alive == 1 and max_hp <= (if (self.profile == .fast) @as(i64, 12000) else 5000)) or
                (alive <= 3 and sum_hp <= (if (self.profile == .fast) @as(i64, 15000) else 6000)));
        const area_sum_thresh: i64 = if (self.profile == .fast) 10000 else 14000;
        const area_solo_thresh: i64 = if (self.profile == .fast) 24000 else 28000;
        const block_aoe_adds = self.directive.avoid_aoe_when_adds and hp_readable and alive >= 2;
        const keep_area = (!final_easy_kill) and (!block_aoe_adds) and (is_final or !hp_readable or (alive >= 2 and sum_hp > area_sum_thresh) or (alive == 1 and max_hp > area_solo_thresh));
        var sim_hp = self.enemy_hp;
        var kept_area_n: usize = 0;
        if (keep_area) {
            for (area_buf[0..area_n]) |j| {
                if (hp_readable and kept_area_n > 0 and !break_uncertain) {
                    const left_hp = maxAliveHp(sim_hp);
                    if (self.profile == .fast and left_hp <= 4000) break;
                    if (is_final and self.profile == .safe) {
                        // 高难稳健终波可多补光炮
                    } else if (left_hp <= 2500) {
                        break;
                    }
                }
                area_buf[kept_area_n] = j;
                kept_area_n += 1;
                if (hp_readable) {
                    const dmg = self.estAoeNpDmg(j, conservative);
                    for (&sim_hp) |*hp| hp.* = @max(0, hp.* - dmg);
                }
            }
        }
        area_n = kept_area_n;

        // 单体门控
        const st_base: i64 = if (self.profile == .fast) 18000 else 22000;
        const keep_targeted = (!final_easy_kill) and (is_final or !hp_readable or max_hp > st_base + 12000 * @as(i64, @intCast(area_n)));
        if (!keep_targeted) targeted_n = 0;

        // 辅助宝具门控：速刷非高压/非终波绝不放动画，终波低血杂鱼也跳过；攻略允许辅助/耐久宝具时始终释放
        const keep_support = if (final_easy_kill)
            false
        else if (self.directive.allow_support_np or self.directive.target_mode == .stall_survive)
            true
        else if (self.profile == .fast)
            (is_final and (!hp_readable or max_hp >= 45000)) or (hp_readable and max_hp >= 85000)
        else
            (is_final and (!hp_readable or max_hp >= 22000)) or (!hp_readable) or (alive >= 2 and sum_hp >= 50000) or (max_hp >= 55000);
        if (!keep_support) support_n = 0;

        // 确定本回合首选目标（复用攻略目标规则、敌方危充能与无限战续规避）
        const danger = self.enemyDangerRatings(self.enemy_hp);
        const prev_target = self.target;
        var tgt_before = prev_target;
        if (hp_readable) {
            if (targeted_n > 0 or self.enemy_hp[prev_target] <= 0 or self.immortal_mask[prev_target] or
                self.directive.target_mode == .adds_first or self.directive.target_mode == .focus_boss_first)
            {
                const hp_ref = if (anyAlive(sim_hp)) sim_hp else self.enemy_hp;
                const sc_pos: ?usize = if (targeted_n > 0) targeted_buf[0] else null;
                tgt_before = self.bestTargetSlot(hp_ref, sc_pos, danger);
            }
        }
        self.target = tgt_before;
        if (hp_readable and (self.target != prev_target or self.enemy_hp[prev_target] <= 0)) {
            _ = ensureEnemyTargeted(ctx, &self.detect, self.target);
            _ = ctx.sleepMs(if (self.profile == .fast) 70 else 150);
            refreshOrLog(ctx);
        }

        // 模拟单体宝具减伤并截断溢出单体宝具
        var kept_st_n: usize = 0;
        var sim_tgt = self.target;
        for (targeted_buf[0..targeted_n]) |j| {
            if (hp_readable and kept_st_n > 0 and !break_uncertain) {
                if (!anyAlive(sim_hp)) break;
                if (sim_hp[sim_tgt] <= 0 or (self.hasNonImmortalAlive(sim_hp) and self.immortal_mask[sim_tgt])) {
                    sim_tgt = self.bestTargetSlot(sim_hp, j, danger);
                }
                if (self.profile == .fast and sim_hp[sim_tgt] <= 4000) break;
            }
            if (hp_readable and sim_hp[sim_tgt] <= 0 and !is_final) continue;
            targeted_buf[kept_st_n] = j;
            kept_st_n += 1;
            if (hp_readable) {
                const dmg = self.estSingleNpDmg(j, sim_tgt, conservative);
                sim_hp[sim_tgt] = @max(0, sim_hp[sim_tgt] - dmg);
                if (anyAlive(sim_hp) and sim_hp[sim_tgt] == 0) {
                    sim_tgt = self.bestTargetSlot(sim_hp, null, danger);
                }
            }
        }
        targeted_n = kept_st_n;
        self.target = sim_tgt;

        // 最多 3 张牌：先辅助宝具，再光炮，再单体
        var hougu_picks: [3]usize = undefined;
        var hougu_len: usize = 0;
        for (support_buf[0..support_n]) |j| {
            if (hougu_len < 3) {
                hougu_picks[hougu_len] = j + 5;
                hougu_len += 1;
            }
        }
        for (area_buf[0..area_n]) |j| {
            if (hougu_len < 3) {
                hougu_picks[hougu_len] = j + 5;
                hougu_len += 1;
            }
        }
        for (targeted_buf[0..targeted_n]) |j| {
            if (hougu_len < 3) {
                hougu_picks[hougu_len] = j + 5;
                hougu_len += 1;
            }
        }

        const need: usize = 3 - hougu_len;
        var best_picks: [3]usize = .{ 0, 1, 2 };
        if (need > 0) {
            const colors5 = self.detect.getCardColor();
            var color8: [8]u8 = @splat(0);
            @memcpy(color8[0..5], &colors5);
            for (0..3) |i| {
                color8[5 + i] = if (self.metaOf(i)) |m| m.np_color else if (self.rowOf(i)) |r| @intCast(@max(0, @min(2, r.np[1]))) else 0;
            }
            const sealed5 = self.detect.isCardSealed();
            var np_not_ready = [_]bool{ false, false, false };
            for (&np_not_ready, 0..) |*v, i| v.* = !ready[i];
            const resist_raw = self.detect.getCardResist();
            var resist8: [8]f64 = @splat(0);
            for (&resist8, 0..) |*v, i| v.* = card.resist_weight[resist_raw[i]];
            const crit_raw = self.detect.getCardCriticalRate();
            var crit5: [5]f64 = @splat(0);
            for (&crit5, 0..) |*v, i| v.* = @as(f64, @floatFromInt(crit_raw[i])) / 10.0;
            var group8: [8]u8 = @splat(0);
            @memcpy(group8[0..5], &self.detect.getCardServantSlot(self.servant_id));
            group8[5] = 0;
            group8[6] = 1;
            group8[7] = 2;

            const sim_alive_post = if (hp_readable) countAlive(sim_hp) else 1;
            const post_min_hp: i64 = if (hp_readable) blk: {
                if (lowestAlive(sim_hp)) |lp| break :blk sim_hp[lp];
                break :blk 0;
            } else 999999;
            const kill_thresh: i64 = if (self.profile == .fast) 24000 else 18000;
            const multi_kill = hp_readable and sim_alive_post >= 2 and post_min_hp > 0 and post_min_hp < kill_thresh;
            const eval_ctx = EvalContext{
                .multi_kill = multi_kill,
                .prefers_np_recharge = (self.directive.prefer_arts_charge or (!is_final) or (hp_readable and max_hp >= 75000)) and self.anyDpsStillCharging(&ready),
                .first_buster = self.profile == .fast and multi_kill,
                .prefer_same_color_chain = self.directive.prefer_same_color_chain,
                .preferred_combo = parseCardCombo(self.directive.card_combo),
                .servant_atk = .{ self.atkOf(0), self.atkOf(1), self.atkOf(2) },
                .finish_low_hp = is_final and hp_readable and max_hp <= 18000,
            };

            var best_score: f64 = -std.math.inf(f64);
            var iter = Permutations{ .need = need };
            while (iter.next()) |perm| {
                var all: [3]usize = undefined;
                @memcpy(all[0..hougu_len], hougu_picks[0..hougu_len]);
                @memcpy(all[hougu_len..3], perm[0..need]);
                const s = evaluate(all[0..3], color8, sealed5, resist8, crit5, group8, np_not_ready, eval_ctx);
                if (s > best_score) {
                    best_score = s;
                    best_picks = perm;
                }
            }
        }

        var pick_names: [3]u8 = .{ 0, 0, 0 };
        for (hougu_picks[0..hougu_len], 0..) |p, k| pick_names[k] = '6' + @as(u8, @intCast(p - 5));
        for (best_picks[0..need], 0..) |idx, k| {
            if (hougu_len + k < 3) pick_names[hougu_len + k] = '1' + @as(u8, @intCast(idx));
        }
        ctx.logf("debug", "决策trace: 选卡 宝具={d} 目标敌位={d} 卡序={s} 规则={s}", .{
            hougu_len, self.target + 1, pick_names[0..@min(3, hougu_len + need)], self.directive.guide_name,
        });
        var seq_buf: [3]u8 = undefined;
        var seq_len: usize = 0;
        for (hougu_picks[0..hougu_len]) |p| {
            seq_buf[seq_len] = '1' + @as(u8, @intCast(p - 5)) + 5; // '6'..'8'
            seq_len += 1;
        }
        for (best_picks[0..need]) |idx| {
            seq_buf[seq_len] = '1' + @as(u8, @intCast(idx));
            seq_len += 1;
        }
        tapSelectedOnly(ctx, seq_buf[0..seq_len], self.profile);
    }

    fn anyDpsStillCharging(self: *const Turn, ready: *const [3]bool) bool {
        for (0..3) |i| {
            if (self.slotActive(i) and self.npTypeOf(i) != 2 and !ready[i]) return true;
        }
        return false;
    }
};

fn anyAlive(hp: [6]i64) bool {
    for (hp) |v| {
        if (v > 0) return true;
    }
    return false;
}
fn countAlive(hp: [6]i64) usize {
    var c: usize = 0;
    for (hp) |v| {
        if (v > 0) c += 1;
    }
    return c;
}
fn maxAliveHp(hp: [6]i64) i64 {
    var mx: i64 = 0;
    for (hp) |v| mx = @max(mx, v);
    return mx;
}
fn highestAlive(hp: [6]i64) ?usize {
    var best: ?usize = null;
    var best_hp: i64 = 0;
    for (hp, 0..) |v, i| {
        if (v > best_hp) {
            best_hp = v;
            best = i;
        }
    }
    return best;
}
fn lowestAlive(hp: [6]i64) ?usize {
    var best: ?usize = null;
    var best_hp: i64 = std.math.maxInt(i64);
    for (hp, 0..) |v, i| {
        if (v > 0 and v < best_hp) {
            best_hp = v;
            best = i;
        }
    }
    return best;
}

/// 5 选 need 的有序排列迭代器（里程表步进 + 合法性过滤，need<=3）。
const Permutations = struct {
    need: usize,
    cur: [3]usize = .{ 0, 0, 0 },
    started: bool = false,
    done: bool = false,

    fn next(self: *Permutations) ?[3]usize {
        if (self.done) return null;
        if (!self.started) {
            self.started = true;
            if (self.need == 0 or validPerm(self.cur, self.need)) {
                if (self.need == 0) self.done = true;
                return self.cur;
            }
            // need>0 且 (0,0,0) 不合法时从步进入手。
        }
        while (!self.done) {
            if (!advance(self)) return null;
            if (validPerm(self.cur, self.need)) return self.cur;
        }
        return null;
    }

    fn advance(self: *Permutations) bool {
        var pos: usize = self.need;
        while (pos > 0) {
            pos -= 1;
            self.cur[pos] += 1;
            if (self.cur[pos] < 5) return true;
            self.cur[pos] = 0;
        }
        self.done = true;
        return false;
    }

    fn validPerm(cur: [3]usize, need: usize) bool {
        for (cur[0..need], 0..) |v, i| {
            if (v >= 5) return false;
            for (cur[i + 1 .. need]) |w| {
                if (w == v) return false;
            }
        }
        return true;
    }
};

// ---- 测试 ----

test "parseClassicConfig 解析三节表" {
    const alloc = std.testing.allocator;
    const json = "{\"skillInfo\":[[[2,1,0,5],[0,0,0,7],[0,0,0,7]],[[0,0,0,7],[3,2,1,4],[0,0,0,7]]],\"houguInfo\":[[2,1],[1,7]]}";
    const cfg = parseClassicConfig(alloc, json);
    try std.testing.expectEqual(@as(i32, 2), cfg.skill_info[0][0].stage);
    try std.testing.expectEqual(@as(i32, 5), cfg.skill_info[0][0].prio);
    try std.testing.expectEqual(@as(i32, 3), cfg.skill_info[1][1].stage);
    try std.testing.expectEqual(@as(i32, 1), cfg.skill_info[1][1].target);
    try std.testing.expectEqual(@as(i32, 2), cfg.hougu_info[0].stage);
    try std.testing.expectEqual(@as(i32, 7), cfg.hougu_info[5].prio); // 缺行保持默认
    try std.testing.expectEqual(@as(i32, -1), cfg.friend_skill[0][0]);
}

test "Permutations 枚举 5P3=60 且不重复" {
    var it = Permutations{ .need = 3 };
    var seen: [125]bool = @splat(false);
    var count: usize = 0;
    while (it.next()) |p| {
        count += 1;
        const key = (p[0] * 5 + p[1]) * 5 + p[2];
        try std.testing.expect(!seen[key]);
        seen[key] = true;
    }
    try std.testing.expectEqual(@as(usize, 60), count);
}

// ---- ClassicTurn.selectCard 宝具分支测试（合成帧 + 假设备） ----

const FakeDevice = struct {
    alloc: std.mem.Allocator,
    frame_pix: []const u8,
    taps: std.ArrayList([2]i32) = .empty,

    fn asDevice(self: *FakeDevice) device.Device {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: device.VTable = .{
        .screenshot = shotFn,
        .tap = tapFn,
        .swipe = noopSwipe,
        .key = noopKey,
        .text = noopText,
        .launch_app = noopApp,
        .stop_app = noopApp,
    };

    fn shotFn(ptr: *anyopaque, alloc: std.mem.Allocator) device.CallError!vision.RgbaImage {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        return .{
            .width = vision.standard_width,
            .height = vision.standard_height,
            .pix = try alloc.dupe(u8, self.frame_pix),
        };
    }

    fn tapFn(ptr: *anyopaque, x: f64, y: f64) device.CallError!void {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        try self.taps.append(self.alloc, .{
            @intFromFloat(x * @as(f64, @floatFromInt(vision.standard_width))),
            @intFromFloat(y * @as(f64, @floatFromInt(vision.standard_height))),
        });
    }

    fn noopSwipe(_: *anyopaque, _: f64, _: f64, _: f64, _: f64, _: i32) device.CallError!void {}
    fn noopKey(_: *anyopaque, _: i32) device.CallError!void {}
    fn noopText(_: *anyopaque, _: []const u8) device.CallError!void {}
    fn noopApp(_: *anyopaque, _: []const u8) device.CallError!void {}
};

test "ClassicTurn 宝具就绪时先点一号宝具" {
    const alloc = std.testing.allocator;
    var store = @import("fgo_next").templates.TemplateStore.init(alloc, std.testing.io, "games/fgo/templates");
    defer store.deinit();
    store.region = "cn";

    // 噪声底帧 + 一号位宝具充能条刷白。
    const pix = try alloc.alloc(u8, 1280 * 720 * 4);
    defer alloc.free(pix);
    var yy: u32 = 0;
    while (yy < 720) : (yy += 1) {
        var xx: u32 = 0;
        while (xx < 1280) : (xx += 1) {
            const i = (@as(usize, yy) * 1280 + xx) * 4;
            const h1: u32 = (xx *% 374761393 +% yy *% 668265263) ^ ((xx *% 2246822519) ^ (yy *% 3266489917));
            pix[i] = @intCast((h1 >> 13) & 0xff);
            pix[i + 1] = @intCast((h1 >> 5) & 0xff);
            pix[i + 2] = @intCast(h1 & 0xff);
            pix[i + 3] = 255;
        }
    }
    var y2: i32 = 679;
    while (y2 < 684) : (y2 += 1) {
        var x2: i32 = 144;
        while (x2 < 156) : (x2 += 1) {
            const i = (@as(usize, @intCast(y2)) * 1280 + @as(usize, @intCast(x2))) * 4;
            pix[i] = 255;
            pix[i + 1] = 255;
            pix[i + 2] = 255;
        }
    }

    var fake = FakeDevice{ .alloc = alloc, .frame_pix = pix };
    defer fake.taps.deinit(alloc);
    var token: context.CancelToken = .{};
    token.cancel(std.testing.io); // 跳过全部延时睡眠，测试只验点击序列。
    var ctx = context.Context.init(.{
        .allocator = alloc,
        .io = std.testing.io,
        .device = fake.asDevice(),
        .templates = &store,
        .token = &token,
    });
    defer ctx.deinit();
    ctx.frame_img = .{ .width = 1280, .height = 720, .pix = try alloc.dupe(u8, pix) };

    var turn = ClassicTurn.init(&ctx, .{});
    defer turn.deinit();
    turn.stage = 1;
    turn.stage_turn = 1;
    turn.stage_total = 3;
    turn.selectCard();

    try std.testing.expect(fake.taps.items.len >= 2);
    // 敌方目标 HP 矩形中心（stageTurn==1；归一化往返容忍 1px）。
    try std.testing.expect(@abs(fake.taps.items[0][0] - 161) <= 1 and @abs(fake.taps.items[0][1] - 52) <= 1);
    var saw_np = false;
    for (fake.taps.items) |t| {
        if (t[0] == 431 and t[1] == 203) saw_np = true; // '6' 一号宝具位
    }
    try std.testing.expect(saw_np);
}

test "PlanTurn 按计划点卡（1,3,5）并跳过技能" {
    const alloc = std.testing.allocator;
    var store = @import("fgo_next").templates.TemplateStore.init(alloc, std.testing.io, "games/fgo/templates");
    defer store.deinit();
    store.region = "cn";

    const pix = try alloc.alloc(u8, 1280 * 720 * 4);
    defer alloc.free(pix);
    @memset(pix, 120);

    var fake = FakeDevice{ .alloc = alloc, .frame_pix = pix };
    defer fake.taps.deinit(alloc);
    var token: context.CancelToken = .{};
    token.cancel(std.testing.io);
    var ctx = context.Context.init(.{
        .allocator = alloc,
        .io = std.testing.io,
        .device = fake.asDevice(),
        .templates = &store,
        .token = &token,
    });
    defer ctx.deinit();

    var plan = try plan_mod.parsePlanJson(alloc, "{\"turns\":[{\"cards\":\"1,3,5\"}]}");
    defer plan.deinit(alloc);
    var pt = PlanTurn.init(&ctx, &plan);
    defer pt.deinit();
    pt.runTurn(1);

    // 点击序列：攻击按钮 + 三张计划卡（1/3/5）中心。
    try std.testing.expectEqual(@as(usize, 4), fake.taps.items.len);
    try std.testing.expect(@abs(fake.taps.items[0][0] - 1231) <= 1 and @abs(fake.taps.items[0][1] - 687) <= 1);
    const want_x = [_]i32{ 150, 664, 1178 };
    for (want_x, 0..) |wx, i| {
        try std.testing.expect(@abs(fake.taps.items[i + 1][0] - wx) <= 1);
        try std.testing.expect(@abs(fake.taps.items[i + 1][1] - 506) <= 1);
    }
}
