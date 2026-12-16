//! 识别矩形表（原 FGO-py KEYMAP 点位改制，2026-12-13 纪律定版）：
//! **全项目禁止写死坐标点击**——一切点击必须由识别结果驱动：
//!   - 模板命中 → 点命中中心（findCenter）；
//!   - 区域判定（颜色/暴击/冷却/OCR 已读）→ 点该识别矩形的中心；
//!   - 固定 UI 按钮（技能/卡牌/宝具/返回）→ 点其布局矩形中心，
//!     且必须先有对应屏幕/按钮的识别证据（isTurnBegin/isSkillReady/isHouguReady 等）。
//! 本文件只提供矩形定义（源 KEYMAP 点 ± 半宽高平移）与 tapCenter 落点，
//! 不再提供按名点位 tapKey。

const std = @import("std");
const context = @import("context.zig");
const vision = @import("../vision.zig");

pub const Rect = vision.Rect;

fn around(cx: i32, cy: i32, hw: i32, hh: i32) Rect {
    return .{ .x = cx - hw, .y = cy - hh, .w = hw * 2, .h = hh * 2 };
}

/// 点击矩形中心（归一化后走 Context.tap）。
pub fn tapCenter(ctx: *context.Context, rect: Rect) void {
    const cx = rect.x + @divTrunc(rect.w, 2);
    const cy = rect.y + @divTrunc(rect.h, 2);
    const n = vision.toNormalized(cx, cy);
    ctx.tap(n.x, n.y) catch |err| ctx.logf("warn", "点击失败: {s}", .{@errorName(err)});
}

/// 攻击按钮矩形（源 KEYMAP 空格键 (1231,687)；attack 模板判定区间同域，优先用命中中心，此为回落）。
pub fn attackRect() Rect {
    return around(1231, 687, 44, 30);
}
/// 返回按钮矩形（源 \x08 (1253,46)）。
pub fn backRect() Rect {
    return around(1253, 46, 30, 30);
}
/// ESC/关闭按钮矩形（源 \x1B (40,40)；close 模板命中时优先点命中中心）。
pub fn escRect() Rect {
    return around(40, 40, 34, 34);
}
/// 手牌矩形（卡面全域：头像/颜色区所在卡片本体；颜色识别矩形 (80+257i,537,51x44) 为其子域）。
pub fn cardRect(i: usize) Rect {
    const x = 76 + 257 * @as(i32, @intCast(i));
    return .{ .x = x, .y = 431, .w = 149, .h = 150 };
}
/// 宝具按钮矩形（源 '6'/'7'/'8' 点 (431,203)(651,203)(845,203)）。
pub fn npRect(slot: usize) Rect {
    const xs = [_]i32{ 431, 651, 845 };
    return around(xs[@min(2, slot)], 203, 90, 70);
}
/// 从者技能按钮矩形（源 'ASD'/'FGH'/'JKL' 点阵；still 冷却图标小矩形 (35+318p+88s,598,20x20) 在其内）。
pub fn servantSkillRect(pos: usize, skill: usize) Rect {
    const cx = 73 + 318 * @as(i32, @intCast(pos)) + 90 * @as(i32, @intCast(skill));
    return around(cx, 573, 44, 45);
}
/// 御主技能按钮矩形（源 Q/W/E/R 点 (1200,317)(907,317)(995,317)(1084,317)；idx 0=Q 1=W 2=E 3=R）。
pub fn masterSkillRect(idx: usize) Rect {
    const xs = [_]i32{ 1190, 907, 995, 1084 };
    const ys = [_]i32{ 315, 317, 317, 317 };
    const i = @min(3, idx);
    return around(xs[i], ys[i], 44, 44);
}
/// 换人对话框槽位矩形（源 T/Y/U/I/O/P 点 (140/340/540/740/940/1140,360)）。
pub fn orderSlotRect(i: usize) Rect {
    const cx = 140 + 200 * @as(i32, @intCast(@min(5, i)));
    return around(cx, 360, 80, 60);
}
/// 敌方槽位矩形（3 敌横排 HP 条区域，与 getEnemyHp 的 OCR 矩形同域，经 OCR 识别后点其中心）。
pub fn enemyRectGrid0(pos: usize) Rect {
    const x = 100 + 250 * @as(i32, @intCast(pos));
    return .{ .x = x, .y = 40, .w = 122, .h = 25 };
}
/// 敌方槽位矩形（6 敌两行）。
pub fn enemyRectGrid2(pos: usize) Rect {
    const x: i32 = 190 + @as(i32, @intCast(pos % 3)) * 200 - @as(i32, @intCast(pos / 3)) * 100;
    const y: i32 = 28 + @as(i32, @intCast(pos / 3)) * 99;
    return .{ .x = x, .y = y, .w = 97, .h = 25 };
}
/// 敌方职阶图标点击矩形（3 敌横排）。点位取自 MaaFgo ENEMY_POINT（职阶框中心附近），
/// 仅在蓝框选中态检测确认未选中后由 ensureEnemyTargeted 点击一次。
pub fn enemyClickRectGrid0(pos: usize) Rect {
    const pts = [_][2]i32{ .{ 58, 48 }, .{ 292, 46 }, .{ 541, 42 } };
    const p = pts[@min(2, pos)];
    return around(p[0], p[1], 8, 8);
}
/// 敌方职阶图标点击矩形（6 敌两行；MaaFgo 双排选择敌人N 点位）。
/// 顺序必须与 getEnemyClass/getEnemyHp/HP 矩形一致：0..2 上排，3..5 下排。
pub fn enemyClickRectGrid2(pos: usize) Rect {
    const pts = [_][2]i32{
        .{ 142, 31 },  .{ 342, 31 },  .{ 542, 31 },
        .{ 42, 130 }, .{ 242, 130 }, .{ 442, 130 },
    };
    const p = pts[@min(5, pos)];
    return around(p[0], p[1], 8, 8);
}
/// 队伍页签矩形（F1.. 序：(465+25k,50)，±12 半宽）。
pub fn teamTabRect(index: usize) Rect {
    return around(465 + 25 * @as(i32, @intCast(@min(14, index))), 50, 12, 20);
}
/// 主界面开始任务按钮矩形（源 '8' 键 (845,203)；menu 模板确认主界面后点击）。
pub fn mainStartRect() Rect {
    return around(845, 203, 90, 60);
}
/// 主界面抽屉里的「剧情/终端」按钮（源 'S' 键 (163,573)）。
/// 仅在 `menu` 模板确认主界面、且 `isTerminal()` 为假时使用（FGO-py goto 同序）。
pub fn storyDrawerRect() Rect {
    return around(163, 573, 60, 44);
}
/// 章节地图的「地图」开关（源 VK_OEM_2 (1048,652)；FGO-py Map.__call__）。
/// 仅在本轮已点击章节入口、且 `menu` 模板确认章节地图在场时使用；
/// 不用于未知界面盲点。
pub fn mapModeRect() Rect {
    return around(1048, 652, 60, 50);
}
/// 米克特兰（LB7 竖井）电梯：FGO-py `Mictlan.elevator` =
/// (1215, 560-54*i)，i=0 为第一层、i=8 为第九层。固定点（用户 2026-12-13 明确放开）。
pub fn elevatorRect(index: usize) Rect {
    const i: i32 = @intCast(@min(8, index));
    return around(1215, 560 - 54 * i, 26, 26);
}
/// 奥尔加玛丽（Ordeal Call）地标：FGO-py `OrdaelCall.landmark`
/// = (1142,230)/(1142,175)/(1142,120)。固定点（用户 2026-12-13 明确放开）。
pub fn ordaelLandmarkRect(index: usize) Rect {
    const pts = [_][2]i32{ .{ 1142, 230 }, .{ 1142, 175 }, .{ 1142, 120 } };
    const p = pts[@min(2, index)];
    return around(p[0], p[1], 30, 30);
}
/// 小地图开关：FGO-py KEYMAP '\x67' = (142,40)。固定点。
pub fn mapOverlayRect() Rect {
    return around(142, 40, 30, 30);
}
/// 小地图方向键：FGO-py KEYMAP '\x25'/'\x26'/'\x27'/'\x28'
/// = 左/上/右/下：(1145,509)/(1185,471)/(1224,509)/(1185,545)。固定点。
pub fn mapArrowRect(index: usize) Rect {
    const pts = [_][2]i32{ .{ 1145, 509 }, .{ 1185, 471 }, .{ 1224, 509 }, .{ 1185, 545 } };
    const p = pts[@min(3, index)];
    return around(p[0], p[1], 20, 20);
}
/// 地点关卡列表的三行快捷点击矩形（源 '8'/'4'/'L' 键：
/// (845,203)/(875,440)/(891,573)）。点击前必须由 `map/<chapter>` 图标
/// 确认目标行已滚到列表首项（FGO-py goto 同序）。
pub fn questRowRect(index: usize) Rect {
    const pts = [_][2]i32{
        .{ 845, 203 }, // '8'
        .{ 875, 440 }, // '4'
        .{ 891, 573 }, // 'L'
    };
    const p = pts[@min(2, index)];
    return around(p[0], p[1], 90, 60);
}
/// 继续战斗按钮矩形（源 'K' 键 (801,573)；battlecontinue 模板确认后点击）。
pub fn continueRect() Rect {
    return around(801, 573, 80, 50);
}
/// 退出连续战斗按钮矩形（源 'F' 键 (388,573)）。
pub fn quitContinueRect() Rect {
    return around(388, 573, 80, 50);
}
/// 取消/失败弹窗按钮矩形（源 'J' 键 (704,573)；skillerror 模板确认后点击）。
pub fn cancelRect() Rect {
    return around(704, 573, 60, 44);
}
/// 好友申请通过按钮矩形（源 'X' 键 (173,621)；addfriend 模板确认后点击）。
pub fn addFriendRect() Rect {
    return around(173, 621, 60, 44);
}
/// AP 恢复弹窗钮组矩形（源 Z/W/4/K/8/V/L 键点；apempty 模板确认后按种类点对应矩形）。
pub fn appleRect(kind_index: usize) Rect {
    // kind_index 0..4 对应源 "W4K48"[kind] 五钮，另有 Z(无苹果确认)/V(蓝果)/L(确认使用)。
    const pts = [_][2]i32{
        .{ 907, 317 }, // W 位（弹窗内首钮近似源点，veify 于真机）
        .{ 875, 440 }, // '4'
        .{ 801, 573 }, // K
        .{ 875, 440 }, // '4'（kind3 第二步）
        .{ 845, 203 }, // '8'
    };
    const p = pts[@min(4, kind_index)];
    return around(p[0], p[1], 70, 44);
}
pub fn appleConfirmRect() Rect {
    return around(891, 573, 80, 50); // L
}
pub fn appleBlueRect() Rect {
    return around(1014, 500, 70, 44); // V
}
pub fn appleNoneRect() Rect {
    return around(640, 629, 90, 50); // Z
}
/// 助战刷新按钮矩形（源 ';' 键 (927,131)；nofriend 模板确认后点击）。
pub fn supportRefreshRect() Rect {
    return around(927, 131, 60, 40);
}
/// 登录公告关闭按钮矩形（源 MaaFgo noticeClose (1245,37)；login/notice 模板确认后点击）。
pub fn noticeCloseRect() Rect {
    return around(1245, 37, 30, 30);
}
/// 召唤池左右切换箭头（源 FGO-py '\xBC'(45,360) / '\xBE'(1235,360)；
/// MaaFgo「下一个卡池」(5,329,33,66) 与 (1215,328,38,64) 同域）。
pub fn summonPrevRect() Rect {
    return .{ .x = 5, .y = 329, .w = 33, .h = 66 };
}
pub fn summonNextRect() Rect {
    return .{ .x = 1215, .y = 328, .w = 38, .h = 64 };
}
/// 败北画面操作钮矩形组（源 'CIK' 键点 (330,320)(740,360)(801,573)；defeated 模板确认后依序点）。
pub fn defeatedRects() [3]Rect {
    return .{ around(330, 320, 70, 50), around(740, 360, 70, 50), around(801, 573, 80, 50) };
}
/// 换人确认按钮矩形（源 'Z' 键 (640,629)；换人对话框出现后点击）。
pub fn orderConfirmRect() Rect {
    return around(640, 629, 90, 50);
}
/// 技能选人对话框纵带矩形（目标列计数域同源；列中心由 detect.getSkillTargetColumns 给出）。
pub fn skillTargetBandRect() Rect {
    return .{ .x = 306, .y = 320, .w = 667, .h = 227 };
}

test "识别矩形与源 KEYMAP 点位中心一致" {
    try std.testing.expectEqual(@as(i32, 1231), attackRect().x + @divTrunc(attackRect().w, 2));
    try std.testing.expectEqual(@as(i32, 687), attackRect().y + @divTrunc(attackRect().h, 2));
    // 卡牌矩形覆盖颜色识别子域。
    const c0 = cardRect(0);
    try std.testing.expect(c0.x <= 80 and c0.y <= 537 and c0.x + c0.w >= 131 and c0.y + c0.h >= 581);
    // 从者技能矩形含 still 冷却图标子域 (35,598,20x20)。
    const s = servantSkillRect(0, 0);
    try std.testing.expect(s.x <= 35 and s.y <= 598 and s.x + s.w >= 55 and s.y + s.h >= 618);
    try std.testing.expectEqual(@as(i32, 465), teamTabRect(0).x + @divTrunc(teamTabRect(0).w, 2));
}
