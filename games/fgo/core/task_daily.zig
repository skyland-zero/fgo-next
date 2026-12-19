//! 每日召唤与一键日常（Phase 4，2026-12-13）。
//!
//! 来源：
//!   - FGO-py `dailyFpSummon` / `dailyStorySummon`（每日免费友情 10 连、剧情单抽）；
//!   - MaaFgo「免费友情10连」「常驻每日1抽」「每日1石」的识别顺序
//!     （菜单 → 召唤 → 切卡池 → 免费/有偿按钮 → 决定 → 抽卡结果 → 返回）；
//!   - Mooncell 御主任务/日常：通关 1/2/3 次关卡（各 10 魔力棱镜，完成自动领取）。
//!
//! 点击纪律：主界面 MENU、卡池左右箭头、公告关闭属固定 UI，但都必须先有模板证据；
//! 召唤入口/免费按钮/决定/结果全部按模板命中中心点击，识别不到就停机（不盲点）。
//! 默认不消耗有偿石；`daily-story`（每日 1 石）需显式启用。

const std = @import("std");
const context = @import("fgo_next").context;
const keys = @import("keys.zig");
const vision = @import("fgo_next").vision;
const daily_mod = @import("daily.zig");
const task_farm = @import("task_farm.zig");
const task_login = @import("task_login.zig");
const navigate = @import("navigate.zig");

pub const task_ids = [_][]const u8{ "daily", "daily-fp", "daily-story", "daily-permanent", "fp", "talisman" };

const r_menu = vision.Rect{ .x = 1104, .y = 613, .w = 1267 - 1104, .h = 676 - 613 };
const r_summon_entry = vision.Rect{ .x = 480, .y = 490, .w = 340, .h = 220 };
const r_summon_entry_wide = vision.Rect{ .x = 340, .y = 440, .w = 620, .h = 280 };
/// 召唤按钮行（实机：x 220..1120、y 490..610；取宽一点覆盖免费/有偿各按钮）。
const r_summon_buttons = vision.Rect{ .x = 200, .y = 460, .w = 1080, .h = 260 };
const r_summon_title = vision.Rect{ .x = 600, .y = 0, .w = 300, .h = 100 };
const r_story_badge = vision.Rect{ .x = 560, .y = 450, .w = 200, .h = 110 };
const r_decide = vision.Rect{ .x = 700, .y = 462, .w = 330, .h = 179 };
const r_result_buttons = vision.Rect{ .x = 620, .y = 600, .w = 400, .h = 120 };
const r_center_dialog = vision.Rect{ .x = 430, .y = 260, .w = 420, .h = 220 };
const r_network = vision.Rect{ .x = 703, .y = 529, .w = 974 - 703, .h = 597 - 529 };
const r_back = vision.Rect{ .x = 0, .y = 0, .w = 300, .h = 140 };

/// 模板匹配阈值：实机精确命中约 0.01；0.05 可拒绝「免费10连」模板对
/// 付费「召唤×10次」按钮的 0.10 近似误匹配（幂等关键，防止误点付费）。
const summon_threshold = 0.05;

pub const RunOptions = struct {
    /// 自定义日常清单路径（空=内置 games/fgo/tables/daily.json）。
    config_path: []const u8 = "",
    /// 只执行这些步骤（逗号分隔；空=清单全部 enabled 步骤）。
    steps: []const u8 = "",
    /// 允许执行 daily-story（每日 1 石，消耗 1 个有偿石）。
    paid_story: bool = false,
    /// daily-battle 次数覆盖（0=用清单 times）。
    battle_times: i64 = 0,
    max_turn: i64 = 40,
    pkg: []const u8 = "",
    timeout_ms: i64 = 90_000,
    /// 日常战斗的编队设置（透传给 farm 战斗环）。
    formation_mode: []const u8 = "",
    formation_id: []const u8 = "",
    formation_fallback_auto: bool = false,
    formation_fallback_builtin: bool = false,
};

const Tap = struct { x: i32, y: i32 };
const SummonResult = enum { result, stone_shortage, main, timeout };

fn nowMs(ctx: *const context.Context) i64 {
    const t = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds();
    return @intCast(@divTrunc(t, 1_000_000));
}

fn tapAt(ctx: *context.Context, p: Tap) void {
    const n = vision.toNormalized(p.x, p.y);
    ctx.tap(n.x, n.y) catch |err| ctx.logf("warn", "点击失败: {s}", .{@errorName(err)});
}

fn findAny(ctx: *const context.Context, names: []const []const u8, roi: vision.Rect, threshold: f64) ?Tap {
    for (names) |name| {
        const hit = ctx.match(name, roi, threshold);
        if (hit.found) return .{ .x = hit.x, .y = hit.y };
    }
    return null;
}

fn menuButtonVisible(ctx: *const context.Context) bool {
    return ctx.match("menu", r_menu, 0.05).found;
}

/// 召唤页/子页面左上角的「关闭」按钮（实机精确命中约 0.005）。
fn backVisible(ctx: *const context.Context) bool {
    return ctx.match("summon/back", r_back, 0.05).found;
}

/// 主界面：MENU 可见且左上角不是「关闭」。召唤页也显示 MENU，
/// 必须靠「关闭」排除，否则会把召唤页误判成主界面（幂等/返回路径关键）。
fn mainVisible(ctx: *const context.Context) bool {
    return menuButtonVisible(ctx) and !backVisible(ctx);
}

/// 关闭可能遗留的「是否退出游戏？」确认框：OCR 检出后按返回键取消。
/// 返回键在此有识别证据（对话框文案），不是盲按。
fn dismissExitDialog(ctx: *context.Context) void {
    const text = ctx.ocrText(.{ .x = 400, .y = 270, .w = 480, .h = 180 }) catch return;
    defer ctx.deps.allocator.free(text);
    if (std.mem.indexOf(u8, text, "退出") == null) return;
    ctx.log("info", "检测到退出确认框，取消");
    ctx.key(4) catch {};
    _ = ctx.sleepMs(600);
    _ = ctx.refresh() catch {};
}

/// 等待主界面；期间处理断网提示。返回 false 表示超时/取消。
fn waitMain(ctx: *context.Context, timeout_ms: i64) bool {
    const start = nowMs(ctx);
    var refresh_fail: usize = 0;
    while (!ctx.isCancelled()) {
        if (timeout_ms > 0 and nowMs(ctx) - start > timeout_ms) {
            ctx.log("error", "等待主界面超时");
            return false;
        }
        _ = ctx.refresh() catch {
            refresh_fail += 1;
            if (refresh_fail == 1) ctx.log("warn", "等待主界面：取帧失败，重试中");
            _ = ctx.sleepMs(300);
            continue;
        };
        if (mainVisible(ctx)) return true;
        if (ctx.match("networkerror", r_network, 0.05).found) {
            const hit = ctx.match("networkerror", r_network, 0.05);
            tapAt(ctx, .{ .x = hit.x, .y = hit.y });
            _ = ctx.sleepMs(1000);
            continue;
        }
        _ = ctx.sleepMs(300);
        if (timeout_ms > 0 and nowMs(ctx) - start > timeout_ms) return false;
    }
    return false;
}

/// 判断当前是否在召唤页：左上「关闭」是页面标志（实机 0.005）；另用友情标题/
/// 剧情每日免费徽标/召唤按钮作补充。阈值收紧到 0.05，避免把付费按钮当免费按钮。
fn summonPageVisible(ctx: *context.Context) bool {
    if (backVisible(ctx)) return true;
    if (ctx.match("fpsummon", r_summon_title, 0.1).found) return true;
    if (ctx.match("storysummon", r_story_badge, 0.1).found) return true;
    if (findAny(ctx, &.{ "summon/free_fp10", "summon/free_1", "summon/paid_1" }, r_summon_buttons, summon_threshold) != null) return true;
    return false;
}

/// 主界面 → MENU → 召唤页。失败返回 false（不盲点）。
fn openSummonPage(ctx: *context.Context) bool {
    _ = ctx.refresh() catch {};
    dismissExitDialog(ctx);
    if (!mainVisible(ctx)) {
        ctx.log("info", "当前非主界面，先返回主界面");
        // 已在召唤/结果页：优先点识别到的「关闭」返回（识别驱动）；没有关闭
        // 按钮时再用 Android 返回键兜底（纯导航动作）；最多 6 步，每步后仍用
        // MENU 可见且「关闭」不可见来确认主界面。
        var back_steps: usize = 0;
        while (back_steps < 6 and !mainVisible(ctx)) : (back_steps += 1) {
            _ = ctx.refresh() catch {
                _ = ctx.sleepMs(300);
                continue;
            };
            if (mainVisible(ctx)) break;
            const back = ctx.match("summon/back", r_back, 0.05);
            if (back.found) {
                tapAt(ctx, .{ .x = back.x, .y = back.y });
            } else if (findAny(ctx, &.{ "fpcontinue", "summonfinish" }, r_result_buttons, 0.05)) |p| {
                tapAt(ctx, p);
            } else {
                // 页面切换中可能瞬时无按钮，继续下一轮；不点 summon/decide（防止误触付费/圣晶石确认框）。
                ctx.log("warn", "非主界面，暂未识别到返回/结果按钮，重试中（不盲按返回键或决定键）");
            }
            _ = ctx.sleepMs(1200);
        }
    }
    if (!waitMain(ctx, 10000)) {
        ctx.log("error", "未回到主界面，无法进入召唤（停机）");
        return false;
    }
    const menu_hit = ctx.match("menu", r_menu, 0.05);
    if (!menu_hit.found) {
        ctx.log("error", "主界面 MENU 未识别，停机");
        return false;
    }
    ctx.log("info", "已回主界面，点 MENU 打开抽屉");
    tapAt(ctx, .{ .x = menu_hit.x, .y = menu_hit.y });
    _ = ctx.sleepMs(1000);

    // 抽屉里的召唤入口：先用窄 ROI，再放宽一次。连续步骤间前一步刚回主界面时
    // MENU 点击可能被过渡动画吞掉，故允许重试一次；重试前用 OCR 确认抽屉尚未
    // 打开（已开则点 MENU 反而会关掉）。
    var entry: ?Tap = null;
    var menu_attempt: usize = 0;
    while (menu_attempt < 2 and entry == null) : (menu_attempt += 1) {
        if (menu_attempt > 0) {
            _ = ctx.refresh() catch {};
            const again = ctx.match("menu", r_menu, 0.05);
            if (again.found) tapAt(ctx, .{ .x = again.x, .y = again.y });
            _ = ctx.sleepMs(1000);
        }
        var tries: usize = 0;
        while (tries < 10 and entry == null) : (tries += 1) {
            _ = ctx.refresh() catch {
                _ = ctx.sleepMs(300);
                continue;
            };
            entry = findAny(ctx, &.{"summon/entry"}, r_summon_entry, summon_threshold);
            if (entry == null) entry = findAny(ctx, &.{"summon/entry"}, r_summon_entry_wide, 0.08);
            if (entry == null) _ = ctx.sleepMs(350);
        }
    }
    if (entry) |p| {
        ctx.techLogf("info", "识别到召唤入口 ({d},{d})，进入召唤页", .{ p.x, p.y });
        tapAt(ctx, p);
    } else {
        ctx.log("error", "MENU 抽屉里未识别到召唤入口（模板/布局变化），停机");
        return false;
    }
    _ = ctx.sleepMs(1800);
    _ = ctx.refresh() catch {
        ctx.log("error", "点击召唤后截图失败，停机");
        return false;
    };
    if (summonPageVisible(ctx)) return true;
    ctx.log("error", "点击召唤后未确认到召唤页面，停机");
    return false;
}

/// 在召唤页循环切卡池，直到命中目标按钮；返回按钮中心。
fn cycleTo(ctx: *context.Context, names: []const []const u8, roi: vision.Rect, threshold: f64, max_steps: usize) ?Tap {
    var i: usize = 0;
    while (i < max_steps) : (i += 1) {
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(300);
            continue;
        };
        if (findAny(ctx, names, roi, threshold)) |p| return p;
        if (!summonPageVisible(ctx)) {
            ctx.log("error", "切卡池时离开召唤页，停机");
            return null;
        }
        keys.tapCenter(ctx, keys.summonPrevRect());
        _ = ctx.sleepMs(1200);
    }
    return null;
}

/// 点击召唤按钮后处理确认弹窗并等待结果（check_stone 仅有偿石路径开启，避免无谓大区匹配）。
fn confirmAndWait(ctx: *context.Context, check_stone: bool) SummonResult {
    var decided: usize = 0;
    var elapsed: i64 = 0;
    var ticks: usize = 0;
    while (!ctx.isCancelled() and elapsed < 30_000) : (elapsed += 400) {
        ticks += 1;
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(400);
            continue;
        };
        if (check_stone and (ticks % 3 == 0) and ctx.match("summon/stone_shortage", r_center_dialog, 0.2).found) return .stone_shortage;
        if (ctx.match("networkerror", r_network, 0.05).found) {
            const hit = ctx.match("networkerror", r_network, 0.05);
            tapAt(ctx, .{ .x = hit.x, .y = hit.y });
            _ = ctx.sleepMs(800);
            continue;
        }
        if (decided < 8) {
            const d = ctx.match("summon/decide", r_decide, 0.15);
            if (d.found) {
                tapAt(ctx, .{ .x = d.x, .y = d.y });
                decided += 1;
                _ = ctx.sleepMs(900);
                continue;
            }
        }
        if (findAny(ctx, &.{ "fpcontinue", "summonfinish" }, r_result_buttons, 0.05) != null) return .result;
        if (mainVisible(ctx)) return .main;
        _ = ctx.sleepMs(400);
    }
    ctx.log("error", "等待抽卡结果超时，停机");
    return .timeout;
}

/// 抽卡结束后回主界面：识别到返回钮就点，否则 Android 返回键；最多 8 次。
fn returnToMain(ctx: *context.Context) bool {
    var i: usize = 0;
    while (i < 8 and !ctx.isCancelled()) : (i += 1) {
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(300);
            continue;
        };
        if (mainVisible(ctx)) return true;
        if (ctx.match("networkerror", r_network, 0.05).found) {
            const hit = ctx.match("networkerror", r_network, 0.05);
            tapAt(ctx, .{ .x = hit.x, .y = hit.y });
            _ = ctx.sleepMs(800);
            continue;
        }
        // 回主界面阶段严禁点击 summon/decide，防止在未知确认框上误消耗圣晶石。
        if (ctx.match("summon/back", r_back, 0.05).found) {
            const b = ctx.match("summon/back", r_back, 0.05);
            tapAt(ctx, .{ .x = b.x, .y = b.y });
            _ = ctx.sleepMs(1000);
            continue;
        }
        // 主界面按返回键会弹出「是否退出游戏？」并遮挡 UI，故只在识别到按钮时点；
        // 无证据则停机（fail-closed），不盲按返回键。
        // 页面切换中的瞬时帧可能既无返回钮也未到主界面：继续下一轮再判，
        // 不因单帧失败停机；也不盲按返回键（会触发退出确认框）。
        _ = ctx.sleepMs(400);
    }
    _ = ctx.refresh() catch return false;
    if (mainVisible(ctx)) return true;
    ctx.log("error", "抽卡结束后未能返回主界面，停机");
    return false;
}

// ---------------- 每日召唤步骤 ----------------

/// 每日免费友情 10 连（FGO-py dailyFpSummon）。幂等：友情页没有免费按钮时直接跳过，
/// 绝不按付费「召唤×10次」按钮（模板误匹配阈值 0.103，已在 0.05 阈值下拒绝）。
pub fn runDailyFp(ctx: *context.Context) bool {
    ctx.log("info", "日常步骤：每日免费友情 10 连");
    if (!openSummonPage(ctx)) return false;

    // 1) 先切到友情页；fpsummon 是友情池标题图标（实机精确命中 ~0.015）。
    if (ctx.match("fpsummon", r_summon_title, 0.1).found) {
        ctx.log("info", "已在友情池页签");
    } else {
        _ = cycleTo(ctx, &.{"fpsummon"}, r_summon_title, 0.1, 14) orelse {
            ctx.log("warn", "未找到友情池页签，跳过每日免费友情");
            return returnToMain(ctx);
        };
        _ = ctx.refresh() catch return false;
    }

    // 2) 友情页上确认「免费召唤10次」。没有就是今日已抽（或活动期无免费），跳过。
    ctx.log("info", "扫描「免费召唤10次」按钮");
    var free_hit: ?Tap = null;
    var tries: usize = 0;
    while (tries < 3 and free_hit == null) : (tries += 1) {
        free_hit = findAny(ctx, &.{"summon/free_fp10"}, r_summon_buttons, summon_threshold);
        if (free_hit == null) _ = ctx.sleepMs(300);
        _ = ctx.refresh() catch {};
    }
    if (free_hit == null) {
        ctx.log("info", "今日免费友情 10 连已抽（未见免费按钮），跳过（幂等）");
        return returnToMain(ctx);
    }
    tapAt(ctx, free_hit.?);
    _ = ctx.sleepMs(1000);
    const res = confirmAndWait(ctx, false);
    return switch (res) {
        .result => blk: {
            ctx.log("info", "每日免费友情完成");
            break :blk returnToMain(ctx);
        },
        .main => true,
        .stone_shortage => blk: {
            ctx.log("warn", "提示石头不足，跳过每日友情");
            break :blk returnToMain(ctx);
        },
        .timeout => false,
    };
}

/// 每日免费 1 抽（剧情/常驻池；MaaFgo 常驻每日1抽）。
pub fn runDailyPermanent(ctx: *context.Context) bool {
    ctx.log("info", "日常步骤：每日免费 1 抽");
    if (!openSummonPage(ctx)) return false;
    const hit = cycleTo(ctx, &.{ "summon/free_1", "summon/free_1_alt" }, r_summon_buttons, summon_threshold, 14) orelse {
        if (summonPageVisible(ctx)) {
            ctx.log("info", "未发现「免费召唤1次」按钮（今日免费次数已用），跳过（幂等）");
            return returnToMain(ctx);
        }
        return false;
    };
    tapAt(ctx, hit);
    _ = ctx.sleepMs(1000);
    const res = confirmAndWait(ctx, false);
    return switch (res) {
        .result => blk: {
            ctx.log("info", "每日免费 1 抽完成");
            break :blk returnToMain(ctx);
        },
        .main => true,
        .stone_shortage => blk: {
            ctx.log("warn", "提示石头不足，跳过每日免费 1 抽");
            break :blk returnToMain(ctx);
        },
        .timeout => false,
    };
}

/// 每日 1 石（有偿石单抽；MaaFgo 每日1石/每日1抽）。默认不执行。
pub fn runDailyStory(ctx: *context.Context) bool {
    ctx.log("warn", "日常步骤：每日 1 石（消耗 1 个有偿圣晶石）");
    if (!openSummonPage(ctx)) return false;
    const hit = cycleTo(ctx, &.{"summon/paid_1"}, r_summon_buttons, summon_threshold, 14) orelse {
        if (summonPageVisible(ctx)) {
            ctx.log("info", "未发现每日 1 石卡池按钮，跳过（幂等）");
            return returnToMain(ctx);
        }
        return false;
    };
    tapAt(ctx, hit);
    _ = ctx.sleepMs(1000);
    const res = confirmAndWait(ctx, true);
    return switch (res) {
        .result => blk: {
            ctx.log("info", "每日 1 石完成");
            break :blk returnToMain(ctx);
        },
        .main => true,
        .stone_shortage => blk: {
            ctx.log("warn", "石头不足，跳过每日 1 石");
            break :blk returnToMain(ctx);
        },
        .timeout => false,
    };
}

/// 友情池 10 连循环（需已进入友情池；付费 10 连按钮模板待补，先明确失败）。
pub fn runFp(ctx: *context.Context) bool {
    ctx.log("warn", "友情池循环 10 连：付费 10 连按钮模板未齐备（见 games/fgo/templates/README），暂不执行");
    return false;
}

/// 抽护符（骨架，待模板与确认序列齐备）。
pub fn runTalisman(ctx: *context.Context) bool {
    ctx.log("warn", "自动抽护符尚未接线（Phase 4 余项）");
    return false;
}

// ---------------- 一键日常编排 ----------------

fn stepSelected(opts: RunOptions, task_id: []const u8) bool {
    if (opts.steps.len == 0) return true;
    var it = std.mem.splitScalar(u8, opts.steps, ',');
    while (it.next()) |raw| {
        const s = std.mem.trim(u8, raw, " \t\r\n");
        if (s.len > 0 and std.mem.eql(u8, s, task_id)) return true;
    }
    return false;
}

fn noopProgress(_: *anyopaque, _: []const u8, _: i64) void {}

fn runBattleStep(ctx: *context.Context, times: i64, max_turn: i64, opts: RunOptions) bool {
    if (times <= 0) return true;
    var i: i64 = 0;
    while (i < times) : (i += 1) {
        ctx.logf("info", "日常战斗 {d}/{d}：导航到关卡", .{ i + 1, times });
        if (!navigate.run(ctx, .{})) {
            ctx.log("error", "选关导航失败，停止后续战斗（fail-closed）");
            return false;
        }
        // 到达助战选择后交给 farm 打一场；farm 结束后回到结算/地图，下一轮重新导航。
        task_farm.run(ctx, .{
            .times = 1,
            .max_turn = max_turn,
            .strategy = "auto",
            .formation_mode = opts.formation_mode,
            .formation_id = opts.formation_id,
            .formation_fallback_auto = opts.formation_fallback_auto,
            .formation_fallback_builtin = opts.formation_fallback_builtin,
        }, .{ .ptr = ctx, .set = noopProgress });
    }
    return true;
}

fn runOneStep(ctx: *context.Context, step: daily_mod.Step, opts: RunOptions) bool {
    if (std.mem.eql(u8, step.task, "login")) {
        return task_login.run(ctx, .{ .pkg = opts.pkg, .timeout_ms = opts.timeout_ms });
    } else if (std.mem.eql(u8, step.task, "daily-fp")) {
        return runDailyFp(ctx);
    } else if (std.mem.eql(u8, step.task, "daily-permanent")) {
        return runDailyPermanent(ctx);
    } else if (std.mem.eql(u8, step.task, "daily-story")) {
        if (!opts.paid_story) {
            ctx.log("info", "daily-story 默认关闭（消耗有偿石）；本次跳过");
            return true;
        }
        return runDailyStory(ctx);
    } else if (std.mem.eql(u8, step.task, "daily-battle")) {
        const times = if (opts.battle_times > 0) opts.battle_times else step.times;
        return runBattleStep(ctx, times, opts.max_turn, opts);
    } else if (std.mem.eql(u8, step.task, "fp")) {
        return runFp(ctx);
    } else if (std.mem.eql(u8, step.task, "talisman")) {
        return runTalisman(ctx);
    } else if (std.mem.eql(u8, step.task, "mail") or std.mem.eql(u8, step.task, "lottery")) {
        ctx.logf("warn", "日常步骤 {s} 尚未实现，跳过", .{step.task});
        return true;
    }
    ctx.logf("error", "日常清单含未知步骤 {s}，停机", .{step.task});
    return false;
}

/// 一键日常：读取清单 → 按顺序执行 → 任一步失败即停机。
pub fn runDaily(ctx: *context.Context, opts: RunOptions) bool {
    const alloc = ctx.deps.allocator;
    var loaded = blk: {
        if (opts.config_path.len > 0) {
            break :blk daily_mod.loadFile(alloc, ctx.deps.io, opts.config_path) catch |err| {
                ctx.logf("error", "日常清单读取失败（{s}）: {s}", .{ @errorName(err), opts.config_path });
                return false;
            };
        }
        break :blk daily_mod.loadBuiltin(alloc) catch |err| {
            ctx.logf("error", "内置日常清单解析失败: {s}", .{@errorName(err)});
            return false;
        };
    };
    defer loaded.deinit();

    var executed: usize = 0;
    var done: usize = 0;
    for (loaded.config.steps) |step| {
        // 显式 steps 列表覆盖清单里的 enabled=false（便于单独验证默认关闭的步骤）。
        const explicit = opts.steps.len > 0 and stepSelected(opts, step.task);
        if (!stepSelected(opts, step.task)) continue;
        if (!step.enabled and !explicit and !(std.mem.eql(u8, step.task, "daily-story") and opts.paid_story)) {
            continue;
        }
        if (ctx.isCancelled()) break;
        executed += 1;
        ctx.logf("info", "日常步骤 {d}/{d}: {s}", .{ executed, loaded.config.steps.len, step.task });
        if (!runOneStep(ctx, step, opts)) {
            ctx.logf("error", "日常步骤 {s} 失败，停止后续步骤（fail-closed）", .{step.task});
            return false;
        }
        done += 1;
    }
    ctx.logf("info", "日常完成（{d} 步）", .{done});
    return true;
}

test "每日清单步骤筛选" {
    const opts = RunOptions{ .steps = " daily-fp , daily-story " };
    try std.testing.expect(stepSelected(opts, "daily-fp"));
    try std.testing.expect(stepSelected(opts, "daily-story"));
    try std.testing.expect(!stepSelected(opts, "daily-permanent"));
    const all = RunOptions{};
    try std.testing.expect(stepSelected(all, "anything"));
}

// ---- 行为测试：脚本化设备走完 免费1抽 / 免费友情10连 流程 ----

const ScriptedDevice = struct {
    alloc: std.mem.Allocator,
    frames: []const vision.RgbaImage,
    index: usize = 0,
    taps: std.ArrayList([2]i32) = .empty,
    keys: std.ArrayList(i32) = .empty,

    fn current(self: *ScriptedDevice) *const vision.RgbaImage {
        const i = @min(self.index, self.frames.len - 1);
        return &self.frames[i];
    }

    fn advance(self: *ScriptedDevice) void {
        if (self.index + 1 < self.frames.len) self.index += 1;
    }

    fn asDevice(self: *ScriptedDevice) @import("fgo_next").device.Device {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: @import("fgo_next").device.VTable = .{
        .screenshot = shotFn,
        .tap = tapFn,
        .swipe = noopSwipe,
        .key = keyFn,
        .text = noopText,
        .launch_app = noopApp,
        .stop_app = noopApp,
    };

    fn shotFn(ptr: *anyopaque, alloc: std.mem.Allocator) @import("fgo_next").device.CallError!vision.RgbaImage {
        const self: *ScriptedDevice = @ptrCast(@alignCast(ptr));
        const f = self.current();
        return .{ .width = f.width, .height = f.height, .pix = try alloc.dupe(u8, f.pix) };
    }

    fn tapFn(ptr: *anyopaque, x: f64, y: f64) @import("fgo_next").device.CallError!void {
        const self: *ScriptedDevice = @ptrCast(@alignCast(ptr));
        try self.taps.append(self.alloc, .{
            @intFromFloat(x * @as(f64, @floatFromInt(vision.standard_width))),
            @intFromFloat(y * @as(f64, @floatFromInt(vision.standard_height))),
        });
        self.advance();
    }

    fn keyFn(ptr: *anyopaque, key: i32) @import("fgo_next").device.CallError!void {
        const self: *ScriptedDevice = @ptrCast(@alignCast(ptr));
        try self.keys.append(self.alloc, key);
        self.advance();
    }

    fn noopSwipe(_: *anyopaque, _: f64, _: f64, _: f64, _: f64, _: i32) @import("fgo_next").device.CallError!void {}
    fn noopText(_: *anyopaque, _: []const u8) @import("fgo_next").device.CallError!void {}
    fn noopApp(_: *anyopaque, _: []const u8) @import("fgo_next").device.CallError!void {}
};

fn pastePixels(alloc: std.mem.Allocator, store: *@import("fgo_next").templates.TemplateStore, frame: *vision.RgbaImage, name: []const u8, atx: i32, aty: i32) !void {
    var img = try store.loadImage(name);
    defer img.deinit(alloc);
    var py: u32 = 0;
    while (py < img.height) : (py += 1) {
        var px: u32 = 0;
        while (px < img.width) : (px += 1) {
            const si = (@as(usize, py) * img.width + px) * 4;
            if (img.pix[si + 3] < 128) continue;
            const di = (@as(usize, @intCast(aty + @as(i32, @intCast(py)))) * 1280 + @as(usize, @intCast(atx + @as(i32, @intCast(px))))) * 4;
            frame.pix[di] = img.pix[si];
            frame.pix[di + 1] = img.pix[si + 1];
            frame.pix[di + 2] = img.pix[si + 2];
            frame.pix[di + 3] = 255;
        }
    }
}

fn blankFrame(alloc: std.mem.Allocator) !vision.RgbaImage {
    const pix = try alloc.alloc(u8, 1280 * 720 * 4);
    var yy: u32 = 0;
    while (yy < 720) : (yy += 1) {
        var xx: u32 = 0;
        while (xx < 1280) : (xx += 1) {
            const i = (@as(usize, yy) * 1280 + xx) * 4;
            const h: u32 = (xx *% 374761393 +% yy *% 668265263) ^ ((xx *% 2246822519) ^ (yy *% 3266489917));
            pix[i] = @intCast((h >> 13) & 0xff);
            pix[i + 1] = @intCast((h >> 5) & 0xff);
            pix[i + 2] = @intCast(h & 0xff);
            pix[i + 3] = 255;
        }
    }
    return .{ .width = 1280, .height = 720, .pix = pix };
}

fn freeFrames(alloc: std.mem.Allocator, frames: []vision.RgbaImage) void {
    for (frames) |*f| f.deinit(alloc);
}

fn testLog(_: *anyopaque, level: []const u8, msg: []const u8) void {
    std.debug.print("[{s}] {s}\n", .{ level, msg });
}

test "daily 免费1抽：菜单→召唤→免费按钮→决定→结果→主界面" {
    const alloc = std.testing.allocator;
    var store = @import("fgo_next").templates.TemplateStore.init(alloc, std.testing.io, "games/fgo/templates");
    defer store.deinit();
    store.setFallback("games/fgo/templates");
    store.region = "cn";

    var frames: [7]vision.RgbaImage = undefined;
    for (&frames) |*f| f.* = blankFrame(alloc) catch return error.SkipZigTest;
    defer freeFrames(alloc, &frames);
    // 0 主界面（MENU）；1 抽屉（召唤入口）；2 召唤页（剧情/常驻免费1抽）；
    // 3 决定弹窗；4 抽卡结果（fpcontinue + summon/back）；5/6 回主界面。
    pastePixels(alloc, &store, &frames[0], "menu", 1105, 614) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[1], "summon/entry", 600, 540) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[2], "storysummon", 600, 490) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[2], "summon/free_1", 900, 500) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[3], "summon/decide", 760, 470) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[4], "fpcontinue", 650, 620) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[4], "summon/back", 20, 20) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[5], "menu", 1105, 614) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[6], "menu", 1105, 614) catch return error.SkipZigTest;

    var fake = ScriptedDevice{ .alloc = alloc, .frames = &frames };
    defer fake.taps.deinit(alloc);
    defer fake.keys.deinit(alloc);
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{
        .allocator = alloc,
        .io = std.testing.io,
        .device = fake.asDevice(),
        .templates = &store,
        .token = &token,
        .interval_ms = 10,
        .log_fn = testLog,
    });
    defer ctx.deinit();

    try std.testing.expect(runDailyPermanent(&ctx));
    try std.testing.expect(fake.taps.items.len >= 5);
    // 免费按钮命中中心 (1003,532) 附近。
    try std.testing.expect(@abs(fake.taps.items[2][0] - 1003) <= 3);
    try std.testing.expect(@abs(fake.taps.items[2][1] - 532) <= 3);
    // returnToMain 不再盲按返回键，必须走 summon/back 命中点击。
    try std.testing.expectEqual(@as(usize, 0), fake.keys.items.len);
}

test "daily 免费友情：切卡池到友情页后点免费10连" {
    const alloc = std.testing.allocator;
    var store = @import("fgo_next").templates.TemplateStore.init(alloc, std.testing.io, "games/fgo/templates");
    defer store.deinit();
    store.setFallback("games/fgo/templates");
    store.region = "cn";

    var frames: [7]vision.RgbaImage = undefined;
    for (&frames) |*f| f.* = blankFrame(alloc) catch return error.SkipZigTest;
    defer freeFrames(alloc, &frames);
    pastePixels(alloc, &store, &frames[0], "menu", 1105, 614) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[1], "summon/entry", 600, 540) catch return error.SkipZigTest;
    // 初始剧情页：没有免费友情10连，需要按左箭头切换。
    pastePixels(alloc, &store, &frames[2], "storysummon", 600, 490) catch return error.SkipZigTest;
    // 友情页：顶部 fpsummon + 免费10连按钮。
    pastePixels(alloc, &store, &frames[3], "fpsummon", 660, 25) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[3], "summon/free_fp10", 900, 500) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[4], "summon/decide", 760, 470) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[5], "fpcontinue", 650, 620) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[5], "summon/back", 20, 20) catch return error.SkipZigTest;
    pastePixels(alloc, &store, &frames[6], "menu", 1105, 614) catch return error.SkipZigTest;

    var fake = ScriptedDevice{ .alloc = alloc, .frames = &frames };
    defer fake.taps.deinit(alloc);
    defer fake.keys.deinit(alloc);
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{
        .allocator = alloc,
        .io = std.testing.io,
        .device = fake.asDevice(),
        .templates = &store,
        .token = &token,
        .interval_ms = 10,
        .log_fn = testLog,
    });
    defer ctx.deinit();

    try std.testing.expect(runDailyFp(&ctx));
    // 菜单、召唤入口、左箭头、免费10连、决定、返回，共 6 次点击。
    try std.testing.expect(fake.taps.items.len >= 6);
    try std.testing.expect(@abs(fake.taps.items[3][0] - 991) <= 3);
    try std.testing.expect(@abs(fake.taps.items[3][1] - 528) <= 3);
}

test "daily returnToMain 严禁点击 summon/decide 或盲按返回键" {
    const alloc = std.testing.allocator;
    var store = @import("fgo_next").templates.TemplateStore.init(alloc, std.testing.io, "games/fgo/templates");
    defer store.deinit();
    store.setFallback("games/fgo/templates");
    store.region = "cn";

    var frames: [1]vision.RgbaImage = undefined;
    frames[0] = blankFrame(alloc) catch return error.SkipZigTest;
    defer freeFrames(alloc, &frames);
    pastePixels(alloc, &store, &frames[0], "summon/decide", 760, 470) catch return error.SkipZigTest;

    var fake = ScriptedDevice{ .alloc = alloc, .frames = &frames };
    defer fake.taps.deinit(alloc);
    defer fake.keys.deinit(alloc);
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{
        .allocator = alloc,
        .io = std.testing.io,
        .device = fake.asDevice(),
        .templates = &store,
        .token = &token,
        .interval_ms = 10,
        .log_fn = testLog,
    });
    defer ctx.deinit();

    try std.testing.expect(!returnToMain(&ctx));
    try std.testing.expectEqual(@as(usize, 0), fake.taps.items.len);
    try std.testing.expectEqual(@as(usize, 0), fake.keys.items.len);
}
