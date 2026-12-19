//! 强化类三任务（Phase 4，2026-12-13）：
//!   enhance      — 强化从者（喂狗粮 + 突破），MaaFgo `强化从者.json` +
//!                  `servant_up_action.py` 的状态机语义
//!   skill-up     — 从者技能升级（3 技能），MaaFgo `自动升级技能.json`
//!   append-skill — 追加技能升级（5 技能 + 解放分支），MaaFgo `自动升级追加技能.json`
//!
//! 纪律：MaaFgo 的判定/流程语义照搬，但其硬编码 Click 坐标不移植；点击取
//! 模板命中中心或已识别 ROI 的派生点（派生偏移见 SKILL_* 常量注释）。
//! 所有消耗性动作都有轮次上限 + 素材不足/等级已满/全部完成停机证据，
//! 未知界面即 fail-closed，不盲点。

const std = @import("std");
const context = @import("fgo_next").context;
const list_scale = @import("list_scale.zig");
const vision = @import("fgo_next").vision;
const tables = @import("tables.zig");
const servant_face = @import("servant_face.zig");
const servant_engine = @import("servant_engine.zig");
const task_farm = @import("task_farm.zig");
const task_mail = @import("task_mail.zig");

pub const Mode = enum { enhance, skill_up, append_skill };
pub const task_ids = [_][]const u8{ "enhance", "skill-up", "append-skill" };

const Rect = vision.Rect;
const th: f64 = 0.14;
const face_th: f64 = 0.22; // 旧整格 SQDIFF 阈值（仅 fallback/调试）

// 从者选择列表最密 4x4 档统一匹配（2026-12-19）：7 列、格约 113x116、列距 133.4、
// 行距 142.5；行相位/列位置自动拟合 + 眼带 48x38 彩色余弦（阈值 0.88 + margin 0.12），
// 边界样本用窄带/上带子区域救助，空背景用亮度梯度门控拒绝。布局常量见 servant_engine。
const eye_feat_th: f32 = servant_engine.default_threshold;
const eye_feat_margin: f32 = servant_engine.default_margin;

// 经验加成（获得EXP 2倍等）头像会闪烁叠字，字样覆盖眼部特征区时单帧会漏识别。
// 参考 MaaFgo `EXP_BONUS_SAMPLE_DELAYS`：每页在不同闪烁相位多取几帧（累计约 2s），
// 任一帧命中目标即选中（字样亮/灭两种相位都视为同一从者，不按字样过滤），5 帧都没中才翻页。
const exp_sample_delays_ms = [_]u64{ 0, 420, 570, 430, 580 };

const menu_roi = Rect{ .x = 1089, .y = 599, .w = 191, .h = 86 };
const list_roi = Rect{ .x = 70, .y = 165, .w = 1160, .h = 530 };
const enhance_mark_roi = Rect{ .x = 77, .y = 293, .w = 240, .h = 216 };
const level_roi = Rect{ .x = 396, .y = 450, .w = 200, .h = 47 };
const level_number_roi = Rect{ .x = 442, .y = 451, .w = 152, .h = 46 };
const slot_roi = Rect{ .x = 394, .y = 194, .w = 80, .h = 84 };
const result_touch_roi = Rect{ .x = 390, .y = 640, .w = 525, .h = 65 };
/// 右下「强化」按钮区：全屏搜 upgrade_btn 会在顶部渐变/标题误命中（实测 0.099@464,61）。
const upgrade_btn_roi = Rect{ .x = 1000, .y = 600, .w = 260, .h = 100 };
const full = Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 };
const goto_roi = Rect{ .x = 900, .y = 280, .w = 340, .h = 120 };
const backmenu_roi = Rect{ .x = 0, .y = 0, .w = 260, .h = 110 };
const skill_title_roi = Rect{ .x = 900, .y = 0, .w = 380, .h = 120 };
const tap_hint_roi = Rect{ .x = 340, .y = 610, .w = 600, .h = 110 };
/// 素材选择页（密排 4x4，7 列）：已选中计数 OCR 区、清除全部选择按钮区（源自真机截图比例，待校准）。
const selected_count_roi = Rect{ .x = 405, .y = 100, .w = 275, .h = 50 };
const clear_all_roi = Rect{ .x = 1040, .y = 170, .w = 240, .h = 80 };
/// 密排网格几何（7 列 × 4 行可见）：列心 x/行心 y 与步长，源自截图比例，待真机校准。
const grid_col0_x: i32 = 132;
const grid_col_pitch: i32 = 120;
const grid_row0_y: i32 = 253;
const grid_row_pitch: i32 = 130;
const grid_cols: usize = 7;
const grid_rows: usize = 4;

/// 技能等级 OCR ROI（MaaFgo `自动升级技能.json` 的 `等级识别{n}-2`）。
const skill_level_rois = [3]Rect{
    .{ .x = 535, .y = 291, .w = 138, .h = 34 },
    .{ .x = 822, .y = 293, .w = 135, .h = 30 },
    .{ .x = 1113, .y = 294, .w = 142, .h = 30 },
};
/// 从等级 ROI 中心推回技能头像中心的偏移（MaaFgo Click target 中心 - 本 ROI 中心）。
const skill_click_offsets = [3][2]i32{ .{ -130, -50 }, .{ -125, -48 }, .{ -142, -50 } };

const append_level_rois = [5]Rect{
    .{ .x = 453, .y = 293, .w = 75, .h = 21 },
    .{ .x = 646, .y = 292, .w = 58, .h = 22 },
    .{ .x = 826, .y = 293, .w = 56, .h = 21 },
    .{ .x = 999, .y = 293, .w = 60, .h = 20 },
    .{ .x = 1178, .y = 294, .w = 59, .h = 20 },
};
const append_click_offsets = [5][2]i32{
    .{ -17, -45 }, .{ -29, -42 }, .{ -29, -44 }, .{ -26, -39 }, .{ -20, -40 },
};

const StopReason = enum { none, reached, material_short, level_full, all_done, no_dogfood, stopped, failed };

fn hit(ctx: *context.Context, name: []const u8, roi: Rect) bool {
    return ctx.match(name, roi, th).found;
}

fn tapHit(ctx: *context.Context, name: []const u8, roi: Rect, label: []const u8) bool {
    const h = ctx.match(name, roi, th);
    if (!h.found) return false;
    const n = vision.toNormalized(h.x, h.y);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, h.x, h.y });
    ctx.tap(n.x, n.y) catch return false;
    return true;
}

/// 严格阈值命中并直接点命中中心（避免判定与点击用两套阈值：notice_close 这类小模板会被白色字芯误吸）。
fn tapHitStrict(ctx: *context.Context, name: []const u8, roi: Rect, threshold: f64, label: []const u8) bool {
    const m = ctx.matchInfoQuiet(name, roi, threshold);
    if (!m.hit.found) return false;
    const n = vision.toNormalized(m.hit.x, m.hit.y);
    ctx.logf("debug", "点击 {s} ({d},{d}) score={d:.3}", .{ label, m.hit.x, m.hit.y, m.score });
    ctx.tap(n.x, n.y) catch return false;
    return true;
}

fn tapRect(ctx: *context.Context, r: Rect, label: []const u8) void {
    const c = r.center();
    const n = vision.toNormalized(c.x, c.y);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, c.x, c.y });
    ctx.tap(n.x, n.y) catch {};
}

fn tapDerived(ctx: *context.Context, r: Rect, dx: i32, dy: i32, label: []const u8) void {
    const c = r.center();
    const n = vision.toNormalized(c.x + dx, c.y + dy);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, c.x + dx, c.y + dy });
    ctx.tap(n.x, n.y) catch {};
}

fn refreshOk(ctx: *context.Context) bool {
    _ = ctx.refresh() catch return false;
    return true;
}

/// 数字串子串容一位误读匹配（OCR 个别数字误读时仍可核验身份，如 4817 读成 4758 不算、读成 4811 算）。
fn digitsContainFuzzy(digits: []const u8, needle: []const u8) bool {
    if (needle.len == 0 or digits.len < needle.len) return false;
    var start: usize = 0;
    while (start + needle.len <= digits.len) : (start += 1) {
        var diff: usize = 0;
        for (digits[start .. start + needle.len], needle) |a, b| {
            if (a != b) diff += 1;
            if (diff > 1) break;
        }
        if (diff <= 1) return true;
    }
    return false;
}

fn parseFirstInt(text: []const u8) ?i64 {
    var value: i64 = -1;
    var digits_seen = false;
    for (text) |c| {
        if (c >= '0' and c <= '9') {
            if (value < 0) value = 0;
            value = value * 10 + (c - '0');
            digits_seen = true;
            if (value > 1_000_000) return null;
        } else if (digits_seen and c != ',' and c != '.') {
            break;
        }
    }
    if (!digits_seen) return null;
    return value;
}

fn ocrLevel(ctx: *context.Context, roi: Rect) ?i64 {
    const text = ctx.ocrText(roi) catch return null;
    defer ctx.deps.allocator.free(text);
    // OCR 原文形如「1/50」「等级1/50」：取第一段整数（跳过千分位逗号），整串转整数会失败。
    const v = parseFirstInt(text) orelse return null;
    if (v < 1 or v > 120) return null;
    return v;
}

fn anyHit(ctx: *context.Context, names: []const []const u8) bool {
    for (names) |n| {
        if (hit(ctx, n, full)) return true;
    }
    return false;
}

/// 模板与实际头像尺寸不一致时先缩放到目标尺寸再单点匹配（返回命中中心）。
const Point = struct { x: i32, y: i32 };

fn matchResized(ctx: *context.Context, name: []const u8, w: u32, h: u32, roi: Rect, threshold: f64) ?Point {
    const matched = ctx.matchResized(name, w, h, roi, threshold);
    if (!matched.found) return null;
    return .{ .x = matched.x, .y = matched.y };
}

fn onEnhancePage(ctx: *context.Context) bool {
    // 覆盖三种页面：顶层菜单（judge）、未选人强化页（mark/+）、已选人强化页（标题模板）。
    return hit(ctx, "enhance/interface_mark", enhance_mark_roi) or
        ctx.matchInfoQuiet("enhance/interface_judge", full, 0.08).hit.found or
        ctx.matchInfoQuiet("enhance/page_title_servant", full, 0.02).hit.found;
}

/// 再临页判据（2026-12-17 真机实测）：只认「返回强化菜单」固体白按钮（分数 ~0.001，
/// 无动画干扰）。发光横幅「前往强化从者」旧整图模板真身 0.059 与结果页假命中重叠、
/// 字芯 mask 模板（goto_enhance_text，真身 ~0.003）在再临动画立绘卡上也会假命中，
/// 都不配做页面判据；字芯模板仅在 navigateToEnhance 里作返回按钮点不到时的兜底点击。
fn onAscendPage(ctx: *context.Context) bool {
    return ctx.matchInfoQuiet("enhance/back_menu_btn", backmenu_roi, 0.05).hit.found;
}

/// 结果页「请点击游戏界面」判据：强化结果页字芯模板 + 通用结算提示字芯模板，无 OCR。
fn onTapHint(ctx: *context.Context) bool {
    if (ctx.matchInfoQuiet("enhance/tap_hint", tap_hint_roi, 0.05).hit.found) return true;
    return ctx.match("settle/tap_hint_core", result_touch_roi, 0.10).found;
}

/// 从主界面导航到从者强化界面（MaaFgo `强化从者-导航到强化界面`）。
fn navigateToEnhance(ctx: *context.Context) bool {
    const deadline_ms: i64 = 20_000;
    const start = std.Io.Timestamp.now(ctx.deps.io, .awake).toMilliseconds();
    while (!ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        // deadline 检查必须在 tapHit 分支之前：命中分支会 continue，绕过则永不超时。
        {
            const now = std.Io.Timestamp.now(ctx.deps.io, .awake).toMilliseconds();
            if (now - start > deadline_ms) {
                ctx.log("error", "未能进入从者强化界面，停机保留现场");
                return false;
            }
        }
        if (ctx.matchInfoQuiet("enhance/overflow_close", Rect{ .x = 480, .y = 520, .w = 360, .h = 140 }, 0.05).hit.found) {
            _ = tapHit(ctx, "enhance/overflow_close", Rect{ .x = 480, .y = 520, .w = 360, .h = 140 }, "关闭溢出提示");
            _ = ctx.sleepMs(800);
            continue;
        }
        // 残留素材选择页：先点左上「关闭」退回强化页（clear_all 模板命中为据）。
        if (ctx.matchInfoQuiet("enhance/clear_all", clear_all_roi, 0.30).hit.found) {
            _ = tapHit(ctx, "enhance/close_btn", Rect{ .x = 0, .y = 0, .w = 220, .h = 110 }, "关闭素材页");
            _ = ctx.sleepMs(1000);
            continue;
        }
        // 误入技能强化页（2026-12-17 实测：合成页两条 bar 都像「从者强化条」）：
        // 技能页标题限右上 ROI + 紧阈值（合成页同 ROI 误匹配 0.053，技能页真身应 <0.02），
        // 点左上「关闭」回菜单。须在 onEnhancePage 前判（两页标题模板相似会假阳性）。
        if (ctx.matchInfoQuiet("enhance/skill_interface", skill_title_roi, 0.02).hit.found) {
            _ = tapHit(ctx, "enhance/close_btn", Rect{ .x = 0, .y = 0, .w = 260, .h = 110 }, "关闭技能页");
            _ = ctx.sleepMs(1200);
            continue;
        }
        // 残留在结果页：点掉「请点击游戏界面」区回到强化页（字芯模板优先，OCR 兜底）。
        if (onTapHint(ctx)) {
            if (!tapHit(ctx, "enhance/tap_hint", tap_hint_roi, "跳过结果演出")) {
                tapRect(ctx, result_touch_roi, "跳过结果演出");
            }
            _ = ctx.sleepMs(800);
            continue;
        }
        if (onEnhancePage(ctx)) return true;
        // 再临页回强化页：横幅点不动，走左上「返回强化菜单」回顶层菜单（下一轮迭代再进强化页）。
        if (onAscendPage(ctx)) {
            if (!tapHit(ctx, "enhance/back_menu_btn", backmenu_roi, "返回强化菜单")) {
                _ = tapHit(ctx, "enhance/goto_enhance_text", goto_roi, "前往强化从者");
            }
            _ = ctx.sleepMs(1200);
            continue;
        }
        // 图标行菜单浮层打开时先点「强化」入口（浮层会吞条目点击；菜单按钮分支必须让位，2026-12-17 实测横跳）。
        if (tapHit(ctx, "enhance/menu_enhance_icon", Rect{ .x = 300, .y = 500, .w = 400, .h = 220 }, "打开强化菜单")) {
            _ = ctx.sleepMs(1200);
            continue;
        }
        // 合成页（标题「强化」字芯模板为据）才点条目：真身实测 0.0009、其它 bar >=0.037，紧阈值门控防误点技能条。
        if (ctx.matchInfoQuiet("enhance/synth_title", Rect{ .x = 1100, .y = 0, .w = 180, .h = 110 }, 0.05).hit.found) {
            if (ctx.matchInfoQuiet("enhance/servant_up_bar", full, 0.02).hit.found and
                tapHit(ctx, "enhance/servant_up_bar", full, "从者强化条"))
            {
                _ = ctx.sleepMs(1200);
                continue;
            }
            const bs = vision.toNormalized(950, 240);
            const be = vision.toNormalized(950, 520);
            ctx.swipe(bs.x, bs.y, be.x, be.y, 800) catch {};
            _ = ctx.sleepMs(600);
            continue;
        }
        // 公告弹窗（右上 X 字芯模板；必须在已知页面分支之后、且用紧阈值+命中中心点击，
        // 否则「从者强化」标题白色字芯会被误判成 X 并在原地死循环）。
        if (tapHitStrict(ctx, "enhance/notice_close", Rect{ .x = 1180, .y = 0, .w = 100, .h = 110 }, 0.02, "关闭公告弹窗")) {
            _ = ctx.sleepMs(1000);
            continue;
        }
        if (tapHit(ctx, "inventory/menu", menu_roi, "打开 MENU")) {
            _ = ctx.sleepMs(800);
            continue;
        }
        const now = std.Io.Timestamp.now(ctx.deps.io, .awake).toMilliseconds();
        if (now - start > deadline_ms) {
            ctx.log("error", "未能进入从者强化界面，停机保留现场");
            return false;
        }
        _ = ctx.sleepMs(500);
    }
    return false;
}

/// 在强化从者列表里按头像模板定位目标从者（找不到则有界翻页）。
/// 技能/追加页身份核验（2026-12-17）：技能页左下角只有攻击力/生命值数字、无等级显示，
/// 用 HP+ATK 配对指纹（任意等级 1..120 同时模糊命中数值表同一级）确认从者身份。
/// 无数值表行时 fail-closed 返回 false，避免在身份无法核验时误强化目标。
fn statsPairMatches(ctx: *context.Context, row: *const tables.ServantListRow, stats_rows: []const tables.ServantStatsRow) bool {
    const srow = tables.findServantStats(stats_rows, row.id) orelse return false;
    var attempt: usize = 0;
    while (attempt < 3) : (attempt += 1) {
        if (attempt > 0) {
            _ = ctx.sleepMs(500);
            if (!refreshOk(ctx)) return false;
        }
        // 普通 OCR（放大版在技能页左下角立绘底纹上检不出文本框，2026-12-17 实测读空；普通版可读出数值串）。
        const t = ctx.ocrText(Rect{ .x = 15, .y = 650, .w = 370, .h = 62 }) catch return false;
        defer ctx.deps.allocator.free(t);
        const digits = ctx.deps.allocator.alloc(u8, t.len) catch return false;
        defer ctx.deps.allocator.free(digits);
        var dn: usize = 0;
        for (t) |ch| {
            if (ch >= '0' and ch <= '9') {
                digits[dn] = ch;
                dn += 1;
            }
        }
        const dview = digits[0..dn];
        ctx.logf("debug", "skill verify pair digits=[{s}]", .{dview});
        var hp_it = std.mem.splitScalar(u8, srow.hp_raw, ',');
        var atk_it = std.mem.splitScalar(u8, srow.atk_raw, ',');
        var lv: i64 = 1;
        while (lv <= 120) : (lv += 1) {
            const hp_part = hp_it.next() orelse break;
            const atk_part = atk_it.next() orelse break;
            const hp_exp = std.fmt.parseInt(i64, hp_part, 10) catch continue;
            const atk_exp = std.fmt.parseInt(i64, atk_part, 10) catch continue;
            var hp_buf: [32]u8 = undefined;
            var atk_buf: [32]u8 = undefined;
            const hp_need = std.fmt.bufPrint(&hp_buf, "{d}", .{hp_exp}) catch continue;
            const atk_need = std.fmt.bufPrint(&atk_buf, "{d}", .{atk_exp}) catch continue;
            if (digitsContainFuzzy(dview, hp_need) and digitsContainFuzzy(dview, atk_need)) return true;
        }
    }
    return false;
}

/// 导航到技能强化/追加技能界面（2026-12-17 新增：此前 runSkillLike 不负责导航、须手动切页选人）。
/// 合成页条目用字芯模板（enhance/skill_bar、enhance/append_bar：仅深色字芯像素、原色保留）限条目区搜索；
/// 技能条在列表上部、追加条在下部，不在屏时先滚条目区（技能向顶滚、追加向下滚）。
fn navigateToSkillLike(ctx: *context.Context, mode: Mode) bool {
    const deadline_ms: i64 = 25_000;
    const start = std.Io.Timestamp.now(ctx.deps.io, .awake).toMilliseconds();
    const bar_name = if (mode == .skill_up) "enhance/skill_bar" else "enhance/append_bar";
    const bar_label = if (mode == .skill_up) "从者技能强化条" else "追加技能强化条";
    const bars_roi = Rect{ .x = 650, .y = 60, .w = 630, .h = 640 };
    while (!ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        {
            const now = std.Io.Timestamp.now(ctx.deps.io, .awake).toMilliseconds();
            if (now - start > deadline_ms) {
                ctx.log("error", "未能进入技能/追加技能界面，停机保留现场");
                return false;
            }
        }
        if (mode == .skill_up) {
            if (ctx.matchInfoQuiet("enhance/skill_interface", skill_title_roi, 0.02).hit.found) return true;
        } else {
            if (ctx.matchInfoQuiet("enhance/append_interface", skill_title_roi, 0.02).hit.found) return true;
        }
        if (ctx.matchInfoQuiet("enhance/overflow_close", Rect{ .x = 480, .y = 520, .w = 360, .h = 140 }, 0.05).hit.found) {
            _ = tapHit(ctx, "enhance/overflow_close", Rect{ .x = 480, .y = 520, .w = 360, .h = 140 }, "关闭溢出提示");
            _ = ctx.sleepMs(800);
            continue;
        }
        if (ctx.matchInfoQuiet("enhance/clear_all", clear_all_roi, 0.30).hit.found) {
            _ = tapHit(ctx, "enhance/close_btn", Rect{ .x = 0, .y = 0, .w = 220, .h = 110 }, "关闭素材页");
            _ = ctx.sleepMs(1000);
            continue;
        }
        if (onTapHint(ctx)) {
            if (!tapHit(ctx, "enhance/tap_hint", tap_hint_roi, "跳过结果演出")) {
                tapRect(ctx, result_touch_roi, "跳过结果演出");
            }
            _ = ctx.sleepMs(800);
            continue;
        }
        if (onAscendPage(ctx)) {
            if (!tapHit(ctx, "enhance/back_menu_btn", backmenu_roi, "返回强化菜单")) {
                _ = tapHit(ctx, "enhance/goto_enhance_text", goto_roi, "前往强化从者");
            }
            _ = ctx.sleepMs(1200);
            continue;
        }
        // 已在强化页（选错页）时走左上返回按钮回合成页。技能标题全帧判据在合成页会假阳性(0.043<0.08)，不用。
        if (onEnhancePage(ctx)) {
            if (tapHit(ctx, "enhance/back_menu_btn", backmenu_roi, "返回强化菜单")) {
                _ = ctx.sleepMs(1200);
                continue;
            }
        }
        // 图标行菜单浮层打开时先点「强化」入口（浮层会吞条目点击，菜单按钮分支必须让位，2026-12-17 实测横跳）。
        if (tapHit(ctx, "enhance/menu_enhance_icon", Rect{ .x = 300, .y = 500, .w = 400, .h = 220 }, "打开强化菜单")) {
            _ = ctx.sleepMs(1200);
            continue;
        }
        // 合成页（标题字芯模板为据）才找条目：不在屏时按模式滚条目区（技能向顶、追加向下）。
        if (ctx.matchInfoQuiet("enhance/synth_title", Rect{ .x = 1100, .y = 0, .w = 180, .h = 110 }, 0.05).hit.found) {
            if (ctx.matchInfoQuiet(bar_name, bars_roi, 0.05).hit.found and tapHit(ctx, bar_name, bars_roi, bar_label)) {
                _ = ctx.sleepMs(1500);
                continue;
            }
            if (mode == .append_skill) {
                const s = vision.toNormalized(950, 520);
                const e = vision.toNormalized(950, 240);
                ctx.swipe(s.x, s.y, e.x, e.y, 800) catch {};
            } else {
                const s = vision.toNormalized(950, 240);
                const e = vision.toNormalized(950, 520);
                ctx.swipe(s.x, s.y, e.x, e.y, 800) catch {};
            }
            _ = ctx.sleepMs(600);
            continue;
        }
        // 公告弹窗：等已知页面分支（技能页/合成页/强化页）都判完再用紧阈值判，
        // 避免列表页右上「从者强化」白色标题被字芯模板假命中导致反复点空白。
        if (tapHitStrict(ctx, "enhance/notice_close", Rect{ .x = 1180, .y = 0, .w = 100, .h = 110 }, 0.02, "关闭公告弹窗")) {
            _ = ctx.sleepMs(1000);
            continue;
        }
        if (tapHit(ctx, "inventory/menu", menu_roi, "打开 MENU")) {
            _ = ctx.sleepMs(800);
            continue;
        }
        _ = ctx.sleepMs(500);
    }
    return false;
}

fn selectServant(ctx: *context.Context, catalog: []const tables.ServantListRow, id: []const u8, exp_bonus: bool, mode: Mode) bool {
    const row = tables.findServantListById(catalog, id) orelse {
        ctx.logf("error", "图鉴表中没有从者 id {s}，停机", .{id});
        return false;
    };
    const stats_rows = tables.loadServantStats(ctx.deps.allocator) catch {
        ctx.log("error", "从者数值表加载失败，身份核验 fail-closed 停机");
        return false;
    };
    defer ctx.deps.allocator.free(stats_rows);
    // 残留在素材选择页时先退出回强化页。
    if (ctx.matchInfoQuiet("enhance/clear_all", clear_all_roi, 0.30).hit.found) {
        _ = tapHit(ctx, "enhance/close_btn", Rect{ .x = 0, .y = 0, .w = 220, .h = 110 }, "关闭素材页");
        _ = ctx.sleepMs(1200);
        if (!refreshOk(ctx)) return false;
    }
    // 打开从者选择列表（模板优先，OCR 仅兜底）：强化页选择框「+」模板 → 顶层菜单「从者强化」条 → OCR 面板证据。
    {
        const zoom_roi = Rect{ .x = 2, .y = 598, .w = 110, .h = 122 };
        const panel_roi = Rect{ .x = 0, .y = 80, .w = 430, .h = 630 };
        _ = refreshOk(ctx);
        const list_open = ctx.matchInfoQuiet("bond_fill/icon_scale_dense", zoom_roi, 0.14).hit.found or
            ctx.matchInfoQuiet("bond_fill/icon_scale_large", zoom_roi, 0.14).hit.found or
            ctx.matchInfoQuiet("inventory/icon_scale_small", zoom_roi, 0.14).hit.found;
        if (!list_open) {
            var opened = false;
            // 技能/追加页已选人：点「重新选择从者」开列表（未选人时下方 OCR「点击选择」兜底处理）。
            if (!opened and mode != .enhance) {
                const reselect_roi = Rect{ .x = 170, .y = 8, .w = 170, .h = 80 };
                if (hit(ctx, "enhance/reselect_btn", reselect_roi)) {
                    opened = tapHit(ctx, "enhance/reselect_btn", reselect_roi, "重新选择从者");
                }
            }
            // 第一优先：强化页左侧选择框「+」模板。
            if (hit(ctx, "enhance/servant_select_plus", panel_roi)) {
                opened = tapHit(ctx, "enhance/servant_select_plus", panel_roi, "打开从者选择列表");
            }
            // 顶层菜单：先点「从者强化」条进强化页，再点「+」。仅当顶层菜单判据命中时才点条目（防强化页页眉误匹配）。
            if (!opened and ctx.matchInfoQuiet("enhance/servant_up_bar", full, 0.02).hit.found) {
                _ = tapHit(ctx, "enhance/servant_up_bar", full, "进入从者强化页");
                _ = ctx.sleepMs(1500);
                if (!refreshOk(ctx)) return false;
                if (hit(ctx, "enhance/servant_select_plus", panel_roi)) {
                    opened = tapHit(ctx, "enhance/servant_select_plus", panel_roi, "打开从者选择列表");
                }
            }
            // 已选人页：点「重新选择从者」按钮（模板唯一证据，未命中不猜）。
            if (!opened) {
                const reselect_roi = Rect{ .x = 170, .y = 8, .w = 170, .h = 80 };
                if (hit(ctx, "enhance/reselect_btn", reselect_roi)) {
                    opened = tapHit(ctx, "enhance/reselect_btn", reselect_roi, "重新选择从者");
                }
            }
            if (!opened) {
                ctx.log("error", "未能打开从者选择列表（「+」模板/从者强化条均未命中，停机保留现场）");
                return false;
            }
            _ = ctx.sleepMs(1500);
            if (!refreshOk(ctx)) return false;
        }
    } // 重置筛选为初始（全部）：游戏会记住上次筛选（如仅术阶），不重置会选不到目标职阶的从者。
    {
        const filter_roi = Rect{ .x = 860, .y = 90, .w = 170, .h = 70 };
        if (hit(ctx, "enhance/filter_btn", filter_roi)) {
            _ = tapHit(ctx, "enhance/filter_btn", filter_roi, "打开筛选");
            _ = ctx.sleepMs(1200);
            if (!refreshOk(ctx)) return false;
            const reset_roi = Rect{ .x = 80, .y = 590, .w = 300, .h = 90 };
            if (hit(ctx, "enhance/filter_reset", reset_roi)) {
                _ = tapHit(ctx, "enhance/filter_reset", reset_roi, "回到初始设定");
                _ = ctx.sleepMs(600);
                if (!refreshOk(ctx)) return false;
            }
            const decide_roi = Rect{ .x = 900, .y = 590, .w = 300, .h = 90 };
            if (hit(ctx, "enhance/filter_decide", decide_roi)) {
                _ = tapHit(ctx, "enhance/filter_decide", decide_roi, "筛选决定");
                _ = ctx.sleepMs(1500);
                if (!refreshOk(ctx)) return false;
            }
        }
    }
    if (!list_scale.ensureFinestList(ctx)) {
        ctx.log("error", "从者选择列表未能切到最密档（4x4），停机保留现场（请确认停留在从者选择列表后重试）");
        return false;
    }
    // 全 stem 每轮同扫取全局最优（只按 stem 顺序耗尽轮次会让错误灵基图标先空转数分钟）。
    var stem_names: [32][]u8 = undefined;
    var stem_count: usize = 0;
    {
        var images = std.mem.splitScalar(u8, row.images_raw, ',');
        while (images.next()) |stem| {
            if (stem.len == 0 or stem_count >= stem_names.len) continue;
            stem_names[stem_count] = std.fmt.allocPrint(ctx.deps.allocator, "servant_face_cn/{s}", .{stem}) catch continue;
            stem_count += 1;
        }
    }
    defer {
        for (stem_names[0..stem_count]) |nm| ctx.deps.allocator.free(nm);
    }
    var name_slices: [32][]const u8 = undefined;
    var name_count: usize = 0;
    for (stem_names[0..stem_count]) |nm| {
        name_slices[name_count] = nm;
        name_count += 1;
    }
    const stems = servant_engine.loadTemplateStems(ctx, ctx.deps.allocator, name_slices[0..name_count]);
    defer servant_engine.deinitTemplateStems(ctx.deps.allocator, stems);
    var any_feat = false;
    for (stems) |s| {
        if (s.valid) {
            any_feat = true;
            break;
        }
    }
    if (!any_feat) {
        ctx.logf("error", "目标从者 {s} 无可用的眼部特征模板（servant_face_cn/{s}），停机", .{ row.name, row.images_raw });
        return false;
    }
    const feat_scratch = ctx.deps.allocator.alloc(f32, servant_face.color_feature_len) catch return false;
    defer ctx.deps.allocator.free(feat_scratch);
    var banned: [32]servant_engine.BanPoint = undefined;
    for (&banned) |*b| b.* = .{ .x = -9999, .y = -9999 };
    var banned_count: usize = 0;
    // 列表滚动位置会被游戏记住（可能停在底部）：先滚回顶部再从头搜索（2026-12-17 实测：
    // 停在底部时向上翻页零移动，80 轮也找不到排在顶部的目标从者）。
    {
        var top_try: usize = 0;
        while (top_try < 8 and !ctx.isCancelled()) : (top_try += 1) {
            const ts = vision.toNormalized(600, 200);
            const te = vision.toNormalized(600, 560);
            ctx.swipe(ts.x, ts.y, te.x, te.y, 800) catch {};
            _ = ctx.sleepMs(350);
        }
        if (!refreshOk(ctx)) return false;
    }
    var round: usize = 0;
    var exp_phase: usize = 0;
    const max_rounds: usize = if (exp_bonus) 80 * exp_sample_delays_ms.len else 80;
    while (round < max_rounds and !ctx.isCancelled()) : (round += 1) {
        if (!refreshOk(ctx)) return false;
        const fimg = ctx.frame() orelse {
            ctx.log("error", "取帧失败，停机保留现场");
            return false;
        };
        var hit_point: ?Point = null;
        var hit_stem: usize = 0;
        var best_score: f64 = -2.0;
        var second_score: f32 = -2.0;
        {
            const r = servant_engine.locateOnGrid(fimg, stems, .{
                .layout = servant_engine.enhance_finest,
                .threshold = eye_feat_th,
                .margin = eye_feat_margin,
                .require_margin = true,
                .banned = banned[0..banned_count],
            }, feat_scratch);
            best_score = r.score;
            second_score = r.second;
            hit_stem = r.stem_idx;
            if (r.found) {
                hit_point = .{ .x = r.center_x, .y = r.center_y };
                ctx.logf("debug", "eye-feature candidate stem={s} score={d:.3} base={d:.3} second={d:.3} region={d} rect=({d:.0},{d:.0},{d:.0},{d:.0}) center=({d},{d}) rows={d}", .{
                    stem_names[hit_stem], r.score, r.base_score, r.second, r.region, r.rect.x, r.rect.y, r.rect.w, r.rect.h, r.center_x, r.center_y, r.rows_detected,
                });
            } else if (r.score > -1.5) {
                ctx.logf("debug", "eye-feature miss best={d:.3} base={d:.3} second={d:.3} region={d} center=({d},{d}) rows={d}", .{
                    r.score, r.base_score, r.second, r.region, r.center_x, r.center_y, r.rows_detected,
                });
            }
        }
        if (hit_point) |c| {
            const stem = stem_names[hit_stem];
            ctx.logf("debug", "face candidate stem={s} score={d:.3} at ({d},{d})", .{ stem, best_score, c.x, c.y });
            {
                tapDerived(ctx, .{ .x = c.x, .y = c.y, .w = 1, .h = 1 }, 0, 0, "选中目标从者");
                _ = ctx.sleepMs(1200);
                if (!refreshOk(ctx)) return false;
                const level_ok = if (mode == .enhance)
                    (ocrLevel(ctx, level_number_roi) != null or hit(ctx, "enhance/complete_mark", full))
                else
                    true; // 技能/追加页无等级显示，身份由 stats_ok 配对指纹把关
                // 已选中页无「+」选择框；未选人页有。点格子若把已选中的目标卸掉，等级区仍可能假阳性，须两者一起判。
                const plus_present = hit(ctx, "enhance/servant_select_plus", Rect{ .x = 0, .y = 80, .w = 430, .h = 630 });
                // 身份核验：选中页 HP/攻击力（宽区域放大 OCR、只保留数字后双子串匹配）与数值表比对；无表行则回落等级证据。
                const lvl_now = ocrLevel(ctx, level_number_roi) orelse 0;
                const stats_ok = if (mode != .enhance)
                    statsPairMatches(ctx, row, stats_rows)
                else blk: {
                    if (lvl_now < 1) break :blk false;
                    const srow = tables.findServantStats(stats_rows, row.id) orelse break :blk false;
                    const hp_exp = tables.statAtLevel(srow.hp_raw, lvl_now) orelse break :blk false;
                    const atk_exp = tables.statAtLevel(srow.atk_raw, lvl_now) orelse break :blk false;
                    var hp_buf: [32]u8 = undefined;
                    var atk_buf: [32]u8 = undefined;
                    const hp_need = std.fmt.bufPrint(&hp_buf, "{d}", .{hp_exp}) catch break :blk false;
                    const atk_need = std.fmt.bufPrint(&atk_buf, "{d}", .{atk_exp}) catch break :blk false;
                    var ok = false;
                    var attempt: usize = 0;
                    while (attempt < 3 and !ok) : (attempt += 1) {
                        if (attempt > 0) {
                            _ = ctx.sleepMs(500);
                            if (!refreshOk(ctx)) break;
                        }
                        const t = ctx.ocrTextUpscaled(Rect{ .x = 400, .y = 530, .w = 400, .h = 50 }, 3) catch break;
                        defer ctx.deps.allocator.free(t);
                        const digits = ctx.deps.allocator.alloc(u8, t.len) catch break;
                        defer ctx.deps.allocator.free(digits);
                        var dn: usize = 0;
                        for (t) |ch| {
                            if (ch >= '0' and ch <= '9') {
                                digits[dn] = ch;
                                dn += 1;
                            }
                        }
                        const dview = digits[0..dn];
                        ctx.logf("debug", "verify stats lv={d} hp_exp={d} atk_exp={d} ocr=[{s}] digits=[{s}]", .{ lvl_now, hp_exp, atk_exp, t, dview });
                        ok = digitsContainFuzzy(dview, hp_need) and digitsContainFuzzy(dview, atk_need);
                    }
                    break :blk ok;
                };
                if (level_ok and !plus_present and stats_ok) {
                    ctx.logf("info", "已选中目标从者 {s}（模板 {s}，分数 {d:.3}）", .{ row.name, stem, best_score });
                    return true;
                }
                // 核验失败：记下该候选坐标避免重复误点，回列表继续下一轮。
                if (banned_count < banned.len) {
                    banned[banned_count] = .{ .x = c.x, .y = c.y };
                    banned_count += 1;
                }
                const on_select_page = blk: {
                    if (mode == .enhance) break :blk hit(ctx, "enhance/page_title_servant", full);
                    const iname = if (mode == .skill_up) "enhance/skill_interface" else "enhance/append_interface";
                    break :blk ctx.matchInfoQuiet(iname, full, 0.08).hit.found;
                };
                if (on_select_page) {
                    var reopened = false;
                    const reselect_roi = Rect{ .x = 170, .y = 8, .w = 170, .h = 80 };
                    if (hit(ctx, "enhance/reselect_btn", reselect_roi)) {
                        _ = tapHit(ctx, "enhance/reselect_btn", reselect_roi, "重新选择从者");
                        _ = ctx.sleepMs(1200);
                        if (!refreshOk(ctx)) return false;
                        reopened = true;
                    }
                    if (!reopened and plus_present and tapHit(ctx, "enhance/servant_select_plus", Rect{ .x = 0, .y = 80, .w = 430, .h = 630 }, "打开从者选择列表")) {
                        _ = ctx.sleepMs(1200);
                        if (!refreshOk(ctx)) return false;
                        reopened = true;
                    }
                    if (!reopened) {
                        if (mode == .enhance) {
                            ctx.log("error", "无法重新打开列表，停机保留现场");
                            return false;
                        }
                        // 技能/追加页：候选已记黑名单，若仍在列表页下一轮继续搜索即可，不因一次重开失败停机。
                        ctx.log("warn", "重新打开列表未命中（可能仍在列表页），继续下一轮搜索");
                    }
                }
            }
        }
        if (exp_bonus) {
            exp_phase += 1;
            if (exp_phase < exp_sample_delays_ms.len) {
                // 同一页换闪烁相位再取一帧，不翻页。
                _ = ctx.sleepMs(exp_sample_delays_ms[exp_phase]);
                continue;
            }
            exp_phase = 0;
        }
        const s = vision.toNormalized(600, 560);
        const e = vision.toNormalized(600, 200);
        ctx.swipe(s.x, s.y, e.x, e.y, 800) catch {};
        _ = ctx.sleepMs(400);
    }
    ctx.log("error", "列表翻页 80 轮仍未定位到目标从者，停机保留现场");
    return false;
}

fn skipResult(ctx: *context.Context) void {
    // 结果动画期间先等回强化页（空槽 slot_mark 命中 = 已落回），期间见「请点击」就点掉（含溢出提示弹窗）。
    var i: usize = 0;
    while (i < 90 and !ctx.isCancelled()) : (i += 1) {
        _ = ctx.sleepMs(500);
        if (ctx.isCancelled()) return;
        if (!refreshOk(ctx)) return;
        if (ctx.matchInfoQuiet("enhance/overflow_close", Rect{ .x = 480, .y = 520, .w = 360, .h = 140 }, 0.05).hit.found) {
            _ = tapHit(ctx, "enhance/overflow_close", Rect{ .x = 480, .y = 520, .w = 360, .h = 140 }, "关闭溢出提示");
            continue;
        }
        if (ctx.matchInfoQuiet("enhance/detail_close", Rect{ .x = 180, .y = 520, .w = 700, .h = 140 }, 0.05).hit.found) {
            _ = tapHit(ctx, "enhance/detail_close", Rect{ .x = 180, .y = 520, .w = 700, .h = 140 }, "关闭详情更新提示");
            continue;
        }
        if (i >= 8 and hit(ctx, "enhance/slot_mark", slot_roi) and hit(ctx, "enhance/page_title_servant", full) and
            !onTapHint(ctx)) return;
        if (i >= 8 and onAscendPage(ctx)) return; // 再临结果页/再临页（下一步走「返回强化菜单」回顶层菜单）
        if (i >= 8 and ctx.matchInfoQuiet("enhance/skill_interface", skill_title_roi, 0.02).hit.found and
            !onTapHint(ctx)) return; // 已落回技能页（标题 ROI 紧阈值：再临动画页全帧误匹配 0.047、ROI 内 0.13）
        // 结果动画/结果页无「请点击」文字时也每轮轻点结果区推进（动画可跳过、结果页点任意处继续）。
        tapRect(ctx, result_touch_roi, "跳过结果演出");
    }
}

fn materialStop(ctx: *context.Context, mode: Mode) ?StopReason {
    // no_material = 置灰态「强化」按钮本身：限按钮区（2026-12-17 实测灰态 0.001、可用态 0.45）。
    if (hit(ctx, "enhance/no_material", upgrade_btn_roi)) return .material_short;
    if (hit(ctx, "enhance/item_short", Rect{ .x = 330, .y = 60, .w = 400, .h = 100 })) return .material_short;
    if (hit(ctx, "enhance/level_full", full)) return .level_full;
    if (mode == .append_skill and hit(ctx, "enhance/coin_short", full)) return .material_short;
    return null;
}

fn ascendCaps(rarity: i32) [5]i64 {
    return switch (rarity) {
        5 => .{ 50, 60, 70, 80, 90 },
        4 => .{ 40, 50, 60, 70, 80 },
        3 => .{ 30, 40, 50, 60, 70 },
        2 => .{ 25, 35, 45, 55, 65 },
        1 => .{ 20, 30, 40, 50, 60 },
        else => .{ 60, 60, 60, 60, 60 },
    };
}
fn rarityCap(rarity: i32) i64 {
    return switch (rarity) {
        0 => 60,
        1 => 65,
        2 => 70,
        3, 4 => 80,
        5 => 90,
        else => 90,
    };
}

/// 目标等级：显式配置优先，留空（0）时按所选从者稀有度满级，无从者默认 90。
fn resolveTargetLevel(opts: task_farm.FarmOptions, row: ?*const tables.ServantListRow) i64 {
    if (opts.enhance_target_level >= 1) return @min(120, opts.enhance_target_level);
    if (row) |r| return rarityCap(r.rarity);
    return 90;
}

fn parseSelectedCountText(text: []const u8) ?i64 {
    const slash = std.mem.indexOfScalar(u8, text, '/') orelse return null;
    const head = std.mem.trim(u8, text[0..slash], " \t:");
    // 形如「0/20」「已选中 3/20」：取斜杠前最后一段数字。
    var begin: usize = head.len;
    while (begin > 0 and head[begin - 1] >= '0' and head[begin - 1] <= '9') begin -= 1;
    if (begin == head.len) return null;
    const v = std.fmt.parseInt(i64, head[begin..], 10) catch return null;
    if (v < 0 or v > 20) return null;
    return v;
}

fn selectedCount(ctx: *context.Context) ?i64 {
    const text = ctx.ocrText(selected_count_roi) catch return null;
    defer ctx.deps.allocator.free(text);
    return parseSelectedCountText(text);
}

fn emberStarFromName(text: []const u8) ?i64 {
    if (std.mem.indexOf(u8, text, "业火") != null) return 5;
    if (std.mem.indexOf(u8, text, "猛火") != null) return 4;
    if (std.mem.indexOf(u8, text, "大火") != null) return 3;
    if (std.mem.indexOf(u8, text, "灯火") != null) return 2;
    if (std.mem.indexOf(u8, text, "种火") != null) return 1;
    return null;
}

fn isFouName(text: []const u8) bool {
    return std.mem.indexOf(u8, text, "英灵结晶") != null or std.mem.indexOf(u8, text, "芙芙") != null;
}

fn starEnabled(opts: task_farm.FarmOptions, star: i64) bool {
    return switch (star) {
        1 => opts.enhance_use_star1,
        2 => opts.enhance_use_star2,
        3 => opts.enhance_use_star3,
        4 => opts.enhance_use_star4,
        5 => opts.enhance_use_star5,
        else => false,
    };
}

/// 打开素材选择页并确认已进入（已选计数可读或清除按钮可见）。
fn openMaterialScreen(ctx: *context.Context) bool {
    if (!refreshOk(ctx)) return false;
    if (hit(ctx, "enhance/slot_mark", slot_roi)) {
        _ = tapHit(ctx, "enhance/slot_mark", slot_roi, "打开素材选择");
    } else {
        tapRect(ctx, slot_roi, "打开素材选择(空槽)");
    }
    // 页面打开有动画过渡：轮询等待「清除全部选择」模板命中（优先）或已选计数可读（兜底）。
    var attempt: usize = 0;
    while (attempt < 7) : (attempt += 1) {
        _ = ctx.sleepMs(800);
        if (!refreshOk(ctx)) return false;
        if (hit(ctx, "enhance/clear_all", clear_all_roi)) return true;
        if (selectedCount(ctx) != null) return true;
    }
    return false;
}

/// 清空预选素材并确认槽位为空（对齐 MaaFgo：清不掉就停机让用户手动清）。
fn clearPreselected(ctx: *context.Context) bool {
    if (!refreshOk(ctx)) return false;
    // enhance/slot_mark 匹配的是空槽位「+」：命中说明已为空，未命中说明有预选素材待清除。
    if (hit(ctx, "enhance/slot_mark", slot_roi)) return true;
    if (!openMaterialScreen(ctx)) {
        ctx.log("error", "未能进入素材选择页确认预选素材，停机；请在游戏中点「清除全部选择」后重试");
        return false;
    }
    _ = list_scale.ensureDenseList(ctx);
    if (tapHit(ctx, "enhance/clear_all", clear_all_roi, "清除全部选择")) {
        _ = ctx.sleepMs(700);
        _ = refreshOk(ctx);
        if (selectedCount(ctx)) |n| {
            if (n != 0) {
                ctx.log("error", "清除预选素材后仍有已选素材，停机；请在游戏中手动清除后重试");
                return false;
            }
        }
    }
    if (!tapHit(ctx, "enhance/confirm_btn", full, "清除后决定")) {
        // 无预选时「决定」置灰不命中模板：点左上「关闭」退出素材页。
        _ = tapHit(ctx, "enhance/close_btn", Rect{ .x = 0, .y = 0, .w = 220, .h = 110 }, "关闭素材页");
    }
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx)) return false;
    if (hit(ctx, "enhance/clear_all", clear_all_roi)) {
        ctx.log("error", "清除后仍停留在素材选择页，停机保留现场");
        return false;
    }
    // slot_mark 匹配的是空槽位「+」，回到强化页必然命中，不能用作已清空判据；以强化页标题命中为准。
    return hit(ctx, "enhance/page_title_servant", full);
}

const FeedOutcome = enum { ok, empty, failed };

/// 手动筛选选材：密排网格逐格 OCR 名字，只点允许星级种火（芙芙需显式开启），点「决定」返回。
fn selectMaterialsManual(ctx: *context.Context, opts: task_farm.FarmOptions) FeedOutcome {
    if (!openMaterialScreen(ctx)) {
        ctx.log("error", "手动选材未能进入素材选择页，停机");
        return .failed;
    }
    if (!list_scale.ensureDenseList(ctx)) {
        ctx.log("error", "手动选材未能切到密排列表，停机");
        return .failed;
    }
    if (tapHit(ctx, "enhance/clear_all", clear_all_roi, "清除全部选择")) {
        _ = ctx.sleepMs(700);
        _ = refreshOk(ctx);
    }
    var selected: i64 = selectedCount(ctx) orelse 0;
    if (selectedCount(ctx)) |n| {
        if (n != 0) {
            ctx.log("error", "手动选材前未能清空预选素材，停机");
            return .failed;
        }
        selected = n;
    }
    var swipes: usize = 0;
    var empty_rounds: usize = 0;
    while (selected < 20 and swipes <= 30 and !ctx.isCancelled()) {
        var progressed = false;
        for (0..grid_rows) |row| {
            if (selected >= 20) break;
            for (0..grid_cols) |col| {
                if (selected >= 20) break;
                const cx = grid_col0_x + @as(i32, @intCast(col)) * grid_col_pitch;
                const cy = grid_row0_y + @as(i32, @intCast(row)) * grid_row_pitch;
                const name_roi = Rect{ .x = cx - 52, .y = cy + 32, .w = 104, .h = 28 };
                const text = ctx.ocrText(name_roi) catch continue;
                const star = emberStarFromName(text);
                const fou = isFouName(text);
                ctx.deps.allocator.free(text);
                const allowed = (star != null and starEnabled(opts, star.?)) or
                    (fou and opts.enhance_include_fou);
                if (!allowed) continue;
                const n = vision.toNormalized(cx, cy);
                ctx.tap(n.x, n.y) catch continue;
                _ = ctx.sleepMs(350);
                if (!refreshOk(ctx)) return .failed;
                if (selectedCount(ctx)) |nc| {
                    if (nc > selected) {
                        selected = nc;
                        progressed = true;
                    }
                } else {
                    selected += 1;
                    progressed = true;
                }
            }
        }
        if (selected >= 20) break;
        if (!progressed) {
            empty_rounds += 1;
            if (empty_rounds >= 3) break;
        } else {
            empty_rounds = 0;
        }
        const s = vision.toNormalized(600, 560);
        const e = vision.toNormalized(600, 200);
        ctx.swipe(s.x, s.y, e.x, e.y, 800) catch {};
        _ = ctx.sleepMs(500);
        if (!refreshOk(ctx)) return .failed;
        swipes += 1;
    }
    if (selected == 0) return .empty;
    ctx.logf("info", "手动选材完成：已选 {d} 张，点决定", .{selected});
    if (!tapHit(ctx, "enhance/confirm_btn", full, "素材选择决定")) {
        ctx.log("error", "手动选材后未找到决定按钮，停机保留现场");
        return .failed;
    }
    _ = ctx.sleepMs(1000);
    _ = refreshOk(ctx);
    return .ok;
}

/// 一次「点升级按钮 → 二次确认 → 等结果」，返回停机原因。
fn upgradeOnce(ctx: *context.Context, mode: Mode) StopReason {
    if (!tapHit(ctx, "enhance/upgrade_btn", upgrade_btn_roi, "强化按钮") and
        !tapHit(ctx, "enhance/upgrade_btn2", upgrade_btn_roi, "强化按钮2"))
    {
        // 「强化」置灰（no_material）：素材不足，属预期停点而非失败。
        if (hit(ctx, "enhance/no_material", upgrade_btn_roi)) return .material_short;
        return .failed;
    }
    _ = ctx.sleepMs(1000);
    var confirmed = false;
    var confirm_try: usize = 0;
    while (confirm_try < 6 and !confirmed) : (confirm_try += 1) {
        if (!refreshOk(ctx)) return .failed;
        confirmed = tapHit(ctx, "enhance/confirm_btn", full, "强化决定");
        if (!confirmed) _ = ctx.sleepMs(700);
    }
    if (!confirmed) confirmed = ctx.matchInfoQuiet("enhance/confirm_btn_wide", full, 0.08).hit.found and tapHit(ctx, "enhance/confirm_btn_wide", full, "强化决定宽");
    if (!confirmed) return .failed;
    _ = ctx.sleepMs(1200);
    // 限时从者等二次确认框（仅 enhance 有）：先刷新画面避免匹配旧帧。
    if (mode == .enhance) {
        if (!refreshOk(ctx)) return .failed;
        _ = tapHit(ctx, "enhance/execute_btn", full, "实行确认");
    }
    skipResult(ctx);
    if (!refreshOk(ctx)) return .failed;
    if (ctx.matchInfoQuiet("enhance/all_done", full, 0.08).hit.found) return .all_done;
    if (anyHit(ctx, &.{ "enhance/complete_mark", "enhance/breakthrough_done" })) return .reached;
    if (materialStop(ctx, mode)) |why| return why;
    if (ctx.matchInfoQuiet("summon/network_error", full, 0.03).hit.found) {
        ctx.log("warn", "疑似断网弹窗（严格阈值命中），停机保留现场");
        return .failed;
    }
    return .none;
}

fn runSkillLike(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress, mode: Mode) bool {
    const interface_name = if (mode == .skill_up) "enhance/skill_interface" else "enhance/append_interface";
    if (!refreshOk(ctx)) return false;
    const use_id = opts.enhance_servant_mode != .current and opts.enhance_servant_id.len > 0;
    if (use_id) {
        // 指定从者时全自动（2026-12-17）：导航到技能/追加页 -> 已选目标直接核验通过、
        // 未选时走 selectServant（内含筛选重置+密排切换+脸图搜索，技能页用数值配对核验）。
        const catalog: []tables.ServantListRow = tables.loadServantList(ctx.deps.allocator) catch {
            ctx.log("error", "从者图鉴表加载失败，停机");
            return false;
        };
        defer ctx.deps.allocator.free(catalog);
        const row = tables.findServantListById(catalog, opts.enhance_servant_id) orelse {
            ctx.logf("error", "图鉴表中没有从者 id {s}，停机", .{opts.enhance_servant_id});
            return false;
        };
        if (!navigateToSkillLike(ctx, mode)) return false;
        const stats_rows = tables.loadServantStats(ctx.deps.allocator) catch {
            ctx.log("error", "从者数值表加载失败，身份核验 fail-closed 停机");
            return false;
        };
        defer ctx.deps.allocator.free(stats_rows);
        if (statsPairMatches(ctx, row, stats_rows)) {
            ctx.logf("info", "已在{s}页选中目标从者 {s}（数值配对核验通过）", .{ if (mode == .skill_up) "技能强化" else "追加技能", row.name });
        } else if (!selectServant(ctx, catalog, opts.enhance_servant_id, false, mode)) {
            return false;
        }
        if (!refreshOk(ctx)) return false;
    } else if (!hit(ctx, interface_name, full)) {
        ctx.log("error", "当前不在技能强化界面且未指定 servant_id（无 id 时不负责选人），停机保留现场");
        return false;
    }
    const level_rois: []const Rect = if (mode == .skill_up) &skill_level_rois else &append_level_rois;
    const offsets: []const [2]i32 = if (mode == .skill_up) &skill_click_offsets else &append_click_offsets;
    const custom = if (mode == .skill_up) opts.skill_mode == .custom else opts.append_mode == .custom;
    const all_target: i64 = blk: {
        const t = opts.enhance_target_level;
        break :blk @intCast(@max(1, @min(10, if (t >= 1) t else 10)));
    };
    const slot_count: usize = if (mode == .skill_up) 3 else 5;
    var targets: [5]i64 = .{ 0, 0, 0, 0, 0 };
    for (0..slot_count) |i| {
        targets[i] = if (!custom) all_target else blk: {
            const raw = if (mode == .skill_up) opts.skill_targets[i] else opts.append_targets[i];
            break :blk @max(0, @min(10, raw));
        };
    }
    const slot_label: []const u8 = if (mode == .skill_up) "技能" else "追加技能";
    if (opts.enhance_check_only) {
        for (level_rois, 0..) |roi, i| {
            if (!refreshOk(ctx)) return false;
            const lv = ocrLevel(ctx, roi);
            if (lv) |v| {
                ctx.logf("info", "只读检查：{s}{d} 当前 Lv.{d}（目标 {d}）", .{ slot_label, i + 1, v, targets[i] });
            } else {
                ctx.logf("warn", "只读检查：{s}{d} 等级未读出（目标 {d}）", .{ slot_label, i + 1, targets[i] });
            }
        }
        progress.set(progress.ptr, "已停止", 0);
        ctx.log("info", "技能只读检查结束（未强化、未消耗材料）");
        return true;
    }
    var any_target = false;
    for (targets[0..slot_count]) |t| {
        if (t > 0) any_target = true;
    }
    if (!any_target) {
        ctx.log("error", "所有槽位目标均为 0（关闭/不解锁），没有可强化的技能，停机");
        progress.set(progress.ptr, "已停止", 0);
        return false;
    }
    const cap: i64 = @max(1, opts.enhance_max_rounds);
    const unlock_allowed = custom or opts.enhance_unlock_skills;
    var actions: i64 = 0;
    ctx.logf("info", "开始{s}：模式={s}，最多 {d} 次操作", .{
        if (mode == .skill_up) "技能升级" else "追加技能升级",
        if (custom) "custom" else "all",
        cap,
    });

    var stop_all = false;
    for (level_rois, offsets, 0..) |roi, off, slot_i| {
        if (stop_all or actions >= cap or ctx.isCancelled()) break;
        const target = targets[slot_i];
        if (target == 0) {
            ctx.logf("info", "{s}{d} 目标 0（关闭/不解锁），跳过", .{ slot_label, slot_i + 1 });
            continue;
        }
        var start_level: ?i64 = null;
        var last_level: ?i64 = null;
        var reason: []const u8 = "done";
        var miss: usize = 0;
        while (actions < cap and !ctx.isCancelled()) {
            if (!refreshOk(ctx)) return false;
            if (ctx.matchInfoQuiet("enhance/all_done", full, 0.08).hit.found) {
                reason = "all_done";
                stop_all = true;
                break;
            }
            // 注：不在循环开头查 materialStop——no_material 模板匹配置灰按钮本身，开头查必然误判；缺素材由升级后判定处理。
            const level_opt = ocrLevel(ctx, roi);
            const level = level_opt orelse {
                miss += 1;
                if (miss >= 10) {
                    reason = "unread";
                    break;
                }
                _ = ctx.sleepMs(600);
                continue;
            };
            miss = 0;
            if (start_level == null) start_level = level;
            last_level = level;
            if (level >= target) {
                reason = "target";
                break;
            }

            // 由已识别的等级 ROI 中心派生技能头像点击点（不写死全屏坐标）。
            tapDerived(ctx, roi, off[0], off[1], "选择技能");
            // 选中渲染未完成时点「强化」会误命中别处：等页面刷新出已选状态。
            _ = ctx.sleepMs(900);
            if (!refreshOk(ctx)) return false;
            // 「强化」置灰（enhance/no_material，2026-12-17 实测灰态 0.001）：当前所选技能素材不足，
            // 记下原因并转下一个技能（其它技能可能仍可继续升到素材上限）。
            if (hit(ctx, "enhance/no_material", upgrade_btn_roi)) {
                ctx.logf("info", "{s}{d} 所需道具不足，停在该槽（当前 Lv.{d}，目标 {d}），继续下一{s}", .{ slot_label, slot_i + 1, level, target, slot_label });
                reason = "item_short";
                break;
            }

            if (mode == .append_skill and hit(ctx, "enhance/unlock_btn", full)) {
                if (unlock_allowed) {
                    _ = tapHit(ctx, "enhance/unlock_btn", full, "解放追加技能");
                    _ = ctx.sleepMs(500);
                    if (!refreshOk(ctx)) return false;
                    _ = tapHit(ctx, "enhance/confirm_btn", full, "解放确认");
                    _ = ctx.sleepMs(800);
                    if (!refreshOk(ctx)) return false;
                } else {
                    ctx.log("info", "追加技能未解锁且未开启解放，跳过该技能");
                    reason = "locked_skip";
                    break;
                }
            }
            const before = level;
            actions += 1;
            progress.set(progress.ptr, "强化技能中", actions);
            switch (upgradeOnce(ctx, mode)) {
                .none, .reached => {
                    // 每升一级必须恰好 +1（FGA-Modified 式校验），否则停该槽不再猜。complete_mark 在技能页假命中，不得当作完成。
                    if (ocrLevel(ctx, roi)) |after| {
                        last_level = after;
                        // 动画未稳时可能读到旧等级：值未变则复读几次再判（真未升级时循环顶部会再升一级）。
                        var stable = after;
                        var retry: usize = 0;
                        while (stable == before and retry < 5) : (retry += 1) {
                            _ = ctx.sleepMs(600);
                            if (!refreshOk(ctx)) break;
                            if (ocrLevel(ctx, roi)) |v| stable = v;
                        }
                        last_level = stable;
                        if (stable - before != 1) {
                            ctx.logf("warn", "{s}{d} 升级后等级 {d}→{d} 非恰好 +1，停该槽", .{ slot_label, slot_i + 1, before, stable });
                            reason = "no_plus1";
                            break;
                        }
                    } else {
                        ctx.logf("warn", "{s}{d} 升级后等级未读出，继续下一轮复读", .{ slot_label, slot_i + 1 });
                    }
                    continue;
                },
                .all_done => {
                    reason = "all_done";
                    stop_all = true;
                    break;
                },
                .material_short, .level_full => {
                    // 技能页素材不足：只停当前技能槽，继续尝试下一个技能。
                    reason = "material_stop";
                    break;
                },
                .failed => {
                    ctx.log("error", "技能强化步骤未得到预期证据，停机保留现场");
                    const s0: i64 = if (start_level) |v| v else -1;
                    const s1: i64 = if (last_level) |v| v else -1;
                    ctx.logf("info", "{s}{d} 小结：Lv.{d}→Lv.{d}（目标 {d}）原因=failed", .{ slot_label, slot_i + 1, s0, s1, target });
                    progress.set(progress.ptr, "已停止", actions);
                    return false;
                },
                .no_dogfood, .stopped => {
                    reason = "stopped";
                    break;
                },
            }
        }
        const s0: i64 = if (start_level) |v| v else -1;
        const s1: i64 = if (last_level) |v| v else -1;
        ctx.logf("info", "{s}{d} 小结：Lv.{d}→Lv.{d}（目标 {d}）原因={s}", .{ slot_label, slot_i + 1, s0, s1, target, reason });
    }
    progress.set(progress.ptr, "已停止", actions);
    ctx.logf("info", "技能升级结束（操作 {d} 次；原因=item_short 表示所需道具不足）", .{actions});
    return true;
}

fn runEnhance(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    var catalog: []const tables.ServantListRow = &.{};
    var row: ?*const tables.ServantListRow = null;
    const need_catalog = opts.enhance_servant_id.len > 0 or opts.enhance_servant_mode != .current;
    if (need_catalog) {
        catalog = tables.getServantList();
        if (catalog.len == 0) {
            ctx.log("error", "从者图鉴表加载失败，停机");
            return false;
        }
        if (opts.enhance_servant_id.len > 0) row = tables.lookupServantListById(opts.enhance_servant_id);
    }
    const use_id = opts.enhance_servant_mode != .current and opts.enhance_servant_id.len > 0;
    if (!refreshOk(ctx)) return false;
    if (!navigateToEnhance(ctx)) return false;
    if (use_id and !selectServant(ctx, catalog, opts.enhance_servant_id, opts.enhance_exp_bonus, .enhance)) return false;
    if (!clearPreselected(ctx)) return false;

    const target: i64 = resolveTargetLevel(opts, row);
    const cap: i64 = @max(1, opts.enhance_max_rounds);
    var actions: i64 = 0;
    var refill_cycles: usize = 0;
    var level_misses: usize = 0;
    ctx.logf("info", "开始强化从者：目标 Lv.{d}，最多 {d} 次强化，素材模式={s}，选人模式={s}", .{
        target,
        cap,
        @tagName(opts.enhance_material_mode),
        @tagName(opts.enhance_servant_mode),
    });

    while (actions < cap and !ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        // 注：不在循环开头查 materialStop——no_material 模板匹配的是未选素材时置灰的「强化」按钮本身，开头查必然误判；缺素材由升级后判定与狗粮耗尽流程处理。
        const level_opt = ocrLevel(ctx, level_number_roi) orelse ocrLevel(ctx, level_roi);
        const level = level_opt orelse {
            level_misses += 1;
            if (level_misses >= 10) {
                ctx.log("error", "等级 OCR 多次未能读出，停机保留现场");
                return false;
            }
            ctx.log("warn", "等级 OCR 未读出，等待画面稳定");
            _ = ctx.sleepMs(600);
            continue;
        };
        level_misses = 0;
        if (level >= target) {
            ctx.logf("info", "当前 Lv.{d} 已达到目标 Lv.{d}", .{ level, target });
            break;
        }

        // 满级未达目标：走灵基再临（强化页「前往灵基再临」按钮仅在等级上限时出现）。
        const at_cap = blk: {
            if (row == null) break :blk false;
            const caps = ascendCaps(row.?.rarity);
            break :blk std.mem.indexOfScalar(i64, &caps, level) != null and level < target;
        };
        if (at_cap and hit(ctx, "enhance/ascend_btn", full)) {
            if (opts.enhance_stop_at_cap) {
                ctx.log("info", "已达当前再临阶段上限，按设置停机（stop_at_cap）");
                break;
            }
            if (!tapHit(ctx, "enhance/ascend_btn", full, "前往灵基再临")) break;
            _ = ctx.sleepMs(1500);
            if (!refreshOk(ctx)) return false;
            if (!tapHit(ctx, "enhance/upgrade_btn", upgrade_btn_roi, "再临强化") and
                !tapHit(ctx, "enhance/upgrade_btn2", upgrade_btn_roi, "再临强化2"))
            {
                ctx.log("error", "再临页未找到「强化」按钮（素材不足？），停机保留现场");
                return false;
            }
            _ = ctx.sleepMs(1000);
            var asc_confirmed = false;
            var asc_try: usize = 0;
            while (asc_try < 6 and !asc_confirmed) : (asc_try += 1) {
                if (!refreshOk(ctx)) return false;
                asc_confirmed = tapHit(ctx, "enhance/confirm_btn", full, "再临决定");
                if (!asc_confirmed) _ = ctx.sleepMs(700);
            }
            if (!asc_confirmed) asc_confirmed = ctx.matchInfoQuiet("enhance/confirm_btn_wide", full, 0.08).hit.found and tapHit(ctx, "enhance/confirm_btn_wide", full, "再临决定宽");
            if (!asc_confirmed) {
                ctx.log("error", "再临确认未命中「决定」，停机保留现场");
                return false;
            }
            _ = ctx.sleepMs(1500);
            skipResult(ctx);
            if (onAscendPage(ctx)) {
                // 「前往强化从者」横幅点不动（装饰）：走左上「返回强化菜单」回顶层菜单，再由导航进强化页。
                if (!tapHit(ctx, "enhance/back_menu_btn", backmenu_roi, "返回强化菜单")) {
                    _ = tapHit(ctx, "enhance/goto_enhance_text", goto_roi, "前往强化从者");
                }
                _ = ctx.sleepMs(1500);
                if (!refreshOk(ctx)) return false;
                if (!navigateToEnhance(ctx)) return false;
            }
            continue;
        }
        var dogfood_empty = false;
        if (opts.enhance_material_mode == .manual) {
            switch (selectMaterialsManual(ctx, opts)) {
                .ok => {},
                .empty => dogfood_empty = true,
                .failed => return false,
            }
        } else {
            // 自动填充：空槽（slot_mark「+」）时走「推荐选择」对话框：开自动配置（关→开）→执行填充（模板优先，实机校准）。
            if (hit(ctx, "enhance/slot_mark", slot_roi)) {
                const recommend_roi = Rect{ .x = 1000, .y = 110, .w = 170, .h = 70 };
                if (tapHit(ctx, "enhance/recommend_btn", recommend_roi, "打开推荐选择")) {
                    _ = ctx.sleepMs(1200);
                    if (!refreshOk(ctx)) return false;
                    const toggle_roi = Rect{ .x = 750, .y = 390, .w = 110, .h = 100 };
                    if (hit(ctx, "enhance/auto_toggle_off", toggle_roi)) {
                        _ = tapHit(ctx, "enhance/auto_toggle_off", toggle_roi, "开启自动配置");
                        _ = ctx.sleepMs(700);
                        if (!refreshOk(ctx)) return false;
                    }
                    if (hit(ctx, "enhance/recommend_execute", full)) {
                        _ = tapHit(ctx, "enhance/recommend_execute", full, "执行推荐填充");
                        _ = ctx.sleepMs(1200);
                        if (!refreshOk(ctx)) return false;
                    }
                }
            }
            if (!refreshOk(ctx)) return false;
            if (hit(ctx, "enhance/slot_mark", slot_roi)) {
                dogfood_empty = true;
            }
        }
        if (dogfood_empty) {
            if (opts.enhance_tidy_giftbox and refill_cycles < 10) {
                refill_cycles += 1;
                ctx.logf("info", "狗粮已用完，去礼物盒补领（第 {d} 轮）", .{refill_cycles});
                if (!task_mail.run(ctx, opts, progress)) {
                    ctx.log("warn", "礼物盒补领未成功，强化停止");
                    break;
                }
                if (!refreshOk(ctx)) return false;
                if (!onEnhancePage(ctx) and !navigateToEnhance(ctx)) {
                    ctx.log("error", "礼物盒补领后未能返回从者强化页，停机");
                    break;
                }
                if (use_id and !selectServant(ctx, catalog, opts.enhance_servant_id, opts.enhance_exp_bonus, .enhance)) break;
                if (!clearPreselected(ctx)) return false;
                continue;
            }
            ctx.log("info", "狗粮/素材已耗尽，强化停止");
            break;
        }

        actions += 1;
        progress.set(progress.ptr, "强化从者中", actions);
        switch (upgradeOnce(ctx, .enhance)) {
            .none => continue,
            .reached => {
                // 突破完成不代表达标：继续喂下一阶段（除非用户开了满级停机）。
                if (opts.enhance_stop_at_cap) {
                    ctx.log("info", "已达当前再临阶段上限，按设置停机（stop_at_cap）");
                    break;
                }
                continue;
            },
            .all_done, .material_short, .level_full => break,
            .failed => {
                ctx.log("error", "强化步骤未得到预期证据，停机保留现场");
                return false;
            },
            .no_dogfood, .stopped => break,
        }
    }
    progress.set(progress.ptr, "已停止", actions);
    ctx.logf("info", "强化从者结束（强化 {d} 次）", .{actions});
    return true;
}

pub fn run(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress, mode: Mode) bool {
    return switch (mode) {
        .enhance => runEnhance(ctx, opts, progress),
        .skill_up, .append_skill => runSkillLike(ctx, opts, progress, mode),
    };
}

// ---------------------------------------------------------------------------
// TS 流程（flow:servant_enhance）调用的只读查询：只做识别/数据查询，不点击、不改状态。
// 头像特征模板按 servant_id 缓存（进程内，切换目标时释放旧缓存），避免翻页时反复解码 PNG。
// ---------------------------------------------------------------------------

const LocateStemCache = struct {
    id_buf: [32]u8 = undefined,
    id_len: usize = 0,
    stem_names: [32][]u8 = undefined,
    stem_count: usize = 0,
    stems: []servant_engine.TemplateStem = &.{},
    loaded: bool = false,
};

var locate_cache: LocateStemCache = .{};

fn ensureLocateCache(ctx: *context.Context, row: *const tables.ServantListRow) ?*LocateStemCache {
    if (locate_cache.loaded and std.mem.eql(u8, locate_cache.id_buf[0..locate_cache.id_len], row.id)) {
        return &locate_cache;
    }
    const alloc = ctx.deps.allocator;
    for (locate_cache.stem_names[0..locate_cache.stem_count]) |nm| alloc.free(nm);
    locate_cache.stem_count = 0;
    if (locate_cache.loaded) {
        servant_engine.deinitTemplateStems(alloc, locate_cache.stems);
        locate_cache.stems = &.{};
    }
    locate_cache.loaded = false;
    if (row.id.len == 0 or row.id.len > locate_cache.id_buf.len) return null;
    @memcpy(locate_cache.id_buf[0..row.id.len], row.id);
    locate_cache.id_len = row.id.len;
    var images = std.mem.splitScalar(u8, row.images_raw, ',');
    while (images.next()) |stem| {
        if (stem.len == 0 or locate_cache.stem_count >= locate_cache.stem_names.len) continue;
        locate_cache.stem_names[locate_cache.stem_count] = std.fmt.allocPrint(alloc, "servant_face_cn/{s}", .{stem}) catch continue;
        locate_cache.stem_count += 1;
    }
    var name_slices: [32][]const u8 = undefined;
    for (locate_cache.stem_names[0..locate_cache.stem_count], 0..) |nm, i| name_slices[i] = nm;
    locate_cache.stems = servant_engine.loadTemplateStems(ctx, alloc, name_slices[0..locate_cache.stem_count]);
    locate_cache.loaded = true;
    return &locate_cache;
}

fn appendQuery(ctx: *context.Context, out: *std.ArrayList(u8), text: []const u8) bool {
    out.appendSlice(ctx.deps.allocator, text) catch return false;
    return true;
}

fn appendQueryFmt(ctx: *context.Context, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) bool {
    const s = std.fmt.allocPrint(ctx.deps.allocator, fmt, args) catch return false;
    defer ctx.deps.allocator.free(s);
    return appendQuery(ctx, out, s);
}

/// 头像定位（单帧、只读）：args {servant_id, banned?:[{x,y}], layout?: "enhance"|"formation"}
/// 输出 JSON {found, score, second, margin, stem, region, center:{x,y}, rect:{x,y,w,h}, rows_detected, hitId?}
pub fn servantLocateQuery(ctx: *context.Context, servant_id: []const u8, banned: []const servant_engine.BanPoint, layout_name: []const u8, out: *std.ArrayList(u8)) bool {
    _ = tables.getServantList();
    const row = tables.lookupServantListById(servant_id) orelse {
        ctx.logf("error", "图鉴表中没有从者 id {s}", .{servant_id});
        return false;
    };
    const alloc = ctx.deps.allocator;
    const cache = ensureLocateCache(ctx, row) orelse return false;
    const stems = cache.stems;
    const stem_names = cache.stem_names;
    var any_feat = false;
    for (stems) |s| {
        if (s.valid) {
            any_feat = true;
            break;
        }
    }
    if (!any_feat) {
        ctx.logf("error", "目标从者 {s} 无可用的眼部特征模板（servant_face_cn/{s}）", .{ row.name, row.images_raw });
        return false;
    }
    const scratch = alloc.alloc(f32, servant_face.color_feature_len) catch return false;
    defer alloc.free(scratch);
    if (!refreshOk(ctx)) return false;
    const fimg = ctx.frame() orelse return false;
    const layout = if (std.mem.eql(u8, layout_name, "formation")) servant_engine.formation_finest else servant_engine.enhance_finest;
    const r = servant_engine.locateOnGrid(fimg, stems, .{
        .layout = layout,
        .threshold = eye_feat_th,
        .margin = eye_feat_margin,
        .require_margin = true,
        .banned = banned,
    }, scratch);
    const margin = r.score - r.second;
    if (r.found) {
        ctx.logf("info", "从者定位命中 {s} stem={s} score={d:.3} second={d:.3} at ({d},{d})", .{
            row.name, stem_names[r.stem_idx], r.score, r.second, r.center_x, r.center_y,
        });
    }
    if (!appendQueryFmt(ctx, out, "{{\"found\":{},\"score\":{d:.6},\"second\":{d:.6},\"margin\":{d:.6},\"stem\":{d},\"region\":{d},\"center\":{{\"x\":{d},\"y\":{d}}},\"rect\":{{\"x\":{d:.2},\"y\":{d:.2},\"w\":{d:.2},\"h\":{d:.2}}},\"rows_detected\":{d}", .{
        r.found, r.score, r.second, margin, r.stem_idx, r.region, r.center_x, r.center_y, r.rect.x, r.rect.y, r.rect.w, r.rect.h, r.rows_detected,
    })) return false;
    if (r.found) {
        const cw: i32 = @intFromFloat(@round(r.rect.w));
        const ch: i32 = @intFromFloat(@round(r.rect.h));
        const hit_id = ctx.registerFlowHit(stem_names[r.stem_idx], @floatCast(r.score), r.center_x, r.center_y, cw, ch);
        if (hit_id) |id| {
            if (!appendQueryFmt(ctx, out, ",\"hitId\":{d}", .{id})) return false;
        }
    }
    return appendQuery(ctx, out, "}");
}

/// 身份核验（只读）：args {servant_id}
/// 输出 JSON {ok, level, level_ok, plus_present, stats_ok, expected_hp?, expected_atk?}
pub fn servantVerifyQuery(ctx: *context.Context, servant_id: []const u8, out: *std.ArrayList(u8)) bool {
    _ = tables.getServantList();
    const row = tables.lookupServantListById(servant_id) orelse {
        ctx.logf("error", "图鉴表中没有从者 id {s}", .{servant_id});
        return false;
    };
    const alloc = ctx.deps.allocator;
    const stats_rows = tables.loadServantStats(alloc) catch {
        ctx.log("error", "从者数值表加载失败，身份核验 fail-closed");
        return false;
    };
    defer alloc.free(stats_rows);
    if (!refreshOk(ctx)) return false;
    const lvl_now = ocrLevel(ctx, level_number_roi) orelse 0;
    const level_ok = lvl_now >= 1 or hit(ctx, "enhance/complete_mark", full);
    const plus_present = hit(ctx, "enhance/servant_select_plus", Rect{ .x = 0, .y = 80, .w = 430, .h = 630 });
    var stats_ok = false;
    var expected_hp: ?i64 = null;
    var expected_atk: ?i64 = null;
    if (lvl_now >= 1) {
        if (tables.findServantStats(stats_rows, row.id)) |srow| {
            const hp_exp = tables.statAtLevel(srow.hp_raw, lvl_now);
            const atk_exp = tables.statAtLevel(srow.atk_raw, lvl_now);
            if (hp_exp != null and atk_exp != null) {
                expected_hp = hp_exp;
                expected_atk = atk_exp;
                var hp_buf: [32]u8 = undefined;
                var atk_buf: [32]u8 = undefined;
                const hp_need = std.fmt.bufPrint(&hp_buf, "{d}", .{hp_exp.?}) catch "";
                const atk_need = std.fmt.bufPrint(&atk_buf, "{d}", .{atk_exp.?}) catch "";
                var attempt: usize = 0;
                while (attempt < 3 and !stats_ok and hp_need.len > 0 and atk_need.len > 0) : (attempt += 1) {
                    if (attempt > 0) {
                        _ = ctx.sleepMs(500);
                        if (!refreshOk(ctx)) break;
                    }
                    const t = ctx.ocrTextUpscaled(Rect{ .x = 400, .y = 530, .w = 400, .h = 50 }, 3) catch break;
                    defer alloc.free(t);
                    const digits = alloc.alloc(u8, t.len) catch break;
                    defer alloc.free(digits);
                    var dn: usize = 0;
                    for (t) |ch| {
                        if (ch >= '0' and ch <= '9') {
                            digits[dn] = ch;
                            dn += 1;
                        }
                    }
                    const dview = digits[0..dn];
                    ctx.logf("debug", "verify stats lv={d} hp_exp={d} atk_exp={d} digits=[{s}]", .{ lvl_now, hp_exp.?, atk_exp.?, dview });
                    stats_ok = digitsContainFuzzy(dview, hp_need) and digitsContainFuzzy(dview, atk_need);
                }
            }
        }
    }
    const ok = level_ok and !plus_present and stats_ok;
    if (ok) {
        ctx.logf("info", "已选中目标从者 {s}（Lv.{d}，数值核验通过）", .{ row.name, lvl_now });
    } else {
        ctx.logf("warn", "从者核验未通过 {s}: level_ok={} plus_present={} stats_ok={}（Lv.{d}）", .{ row.name, level_ok, plus_present, stats_ok, lvl_now });
    }
    if (!appendQueryFmt(ctx, out, "{{\"ok\":{},\"level\":{d},\"level_ok\":{},\"plus_present\":{},\"stats_ok\":{}", .{ ok, lvl_now, level_ok, plus_present, stats_ok })) return false;
    if (expected_hp) |v| {
        if (!appendQueryFmt(ctx, out, ",\"expected_hp\":{d}", .{v})) return false;
    }
    if (expected_atk) |v| {
        if (!appendQueryFmt(ctx, out, ",\"expected_atk\":{d}", .{v})) return false;
    }
    return appendQuery(ctx, out, "}");
}

/// 只读数据查询：args {servant_id} -> {id, name, class, rarity}
pub fn servantInfoQuery(ctx: *context.Context, servant_id: []const u8, out: *std.ArrayList(u8)) bool {
    _ = tables.getServantList();
    const row = tables.lookupServantListById(servant_id) orelse {
        ctx.logf("error", "图鉴表中没有从者 id {s}", .{servant_id});
        return false;
    };
    return appendQueryFmt(ctx, out, "{{\"id\":\"{s}\",\"name\":\"{s}\",\"class\":\"{s}\",\"rarity\":{d}}}", .{ row.id, row.name, row.class, row.rarity });
}

test "task_enhance 任务 id" {
    try std.testing.expectEqual(@as(usize, 3), task_ids.len);
}
