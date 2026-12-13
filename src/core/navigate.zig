//! 地图导航（Phase 4，2026-12-13）：从主界面走到助战选择（farm 接管点）。
//!
//! 识别驱动纪律：所有点击都来自模板命中中心，或 FGO-py KEYMAP 固定矩形
//! （且必须先用主界面模板确认当前在主界面）——不写死裸坐标点击。
//! 模板来源：
//!   - `map/chapter_entry`（终端地图右侧章节条目，国服截图裁剪）
//!   - `map/quest_node_mark`（章节地图节点的可点菱形，截图裁剪）
//!   - `map/quest_node`（节点本体，截图裁剪）
//!   - `map/quest_enter`（关卡面板「>>」，截图裁剪）
//!   - `choosefriend`（旧工程模板，助战选择确认）
//! 这些模板取自当前国服界面，换版本/换章节需重裁（fail-closed 不会误点）。

const std = @import("std");
const context = @import("context.zig");
const vision = @import("../vision.zig");
const keys = @import("keys.zig");

const r_menu = vision.Rect{ .x = 1104, .y = 613, .w = 163, .h = 63 };
const r_back = vision.Rect{ .x = 0, .y = 0, .w = 300, .h = 140 };
const r_chapter = vision.Rect{ .x = 1000, .y = 100, .w = 280, .h = 360 };
const r_node = vision.Rect{ .x = 0, .y = 80, .w = 1000, .h = 620 };
const r_enter = vision.Rect{ .x = 850, .y = 120, .w = 420, .h = 180 };
const r_friend = vision.Rect{ .x = 0, .y = 150, .w = 1280, .h = 570 };
const r_attack = vision.Rect{ .x = 1155, .y = 635, .w = 55, .h = 47 };
const r_drop = vision.Rect{ .x = 110, .y = 30, .w = 154, .h = 46 };
const r_continue = vision.Rect{ .x = 704, .y = 530, .w = 272, .h = 88 };

/// FGO-py KEYMAP 空格键 (1231,687)：主界面/抽屉的「开始/确认」按钮矩形。
fn spaceRect() keys.Rect {
    return keys.Rect{ .x = 1231 - 25, .y = 687 - 20, .w = 50, .h = 40 };
}

fn nowMs(ctx: *const context.Context) i64 {
    const t = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds();
    return @intCast(@divTrunc(t, 1_000_000));
}

fn tapHit(ctx: *context.Context, h: context.MatchHit) void {
    keys.tapCenter(ctx, .{ .x = h.x, .y = h.y, .w = 1, .h = 1 });
}

fn onMain(ctx: *const context.Context) bool {
    return ctx.match("menu", r_menu, 0.05).found and
        !ctx.match("summon/back", r_back, 0.05).found;
}

/// 助战选择：模板命中 + 右上角「助战选择」OCR 二次确认，避免章节地图误判。
fn atSupport(ctx: *const context.Context) bool {
    if (!ctx.match("choosefriend", r_friend, 0.1).found) return false;
    const text = ctx.ocrText(.{ .x = 950, .y = 0, .w = 330, .h = 100 }) catch return false;
    defer ctx.deps.allocator.free(text);
    return std.mem.indexOf(u8, text, "助战") != null;
}

/// 胜利结算态（模板识别）：交回 farm 的 settleBattle 统一推进。
fn atSettle(ctx: *const context.Context) bool {
    const items = [_]struct { name: []const u8, roi: vision.Rect }{
        .{ .name = "settle/result_title", .roi = .{ .x = 400, .y = 0, .w = 480, .h = 120 } },
        .{ .name = "settle/tap_hint", .roi = .{ .x = 350, .y = 580, .w = 580, .h = 120 } },
        .{ .name = "settle/loot_title", .roi = .{ .x = 0, .y = 20, .w = 900, .h = 100 } },
        .{ .name = "settle/continue_title", .roi = .{ .x = 200, .y = 60, .w = 900, .h = 120 } },
    };
    for (items) |it| {
        if (ctx.match(it.name, it.roi, 0.15).found) return true;
    }
    return false;
}

/// 从当前界面导航到助战选择；到达返回 true，超时/识别失败返回 false。
pub fn run(ctx: *context.Context) bool {
    const start = nowMs(ctx);
    const timeout_ms: i64 = 180_000;
    var mark_pos: ?context.MatchHit = null;
    var last_step: []const u8 = "init";

    while (!ctx.isCancelled()) {
        if (nowMs(ctx) - start > timeout_ms) {
            ctx.logf("error", "地图导航超时（最后步骤 {s}）", .{last_step});
            return false;
        }
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(400);
            continue;
        };

        // 胜利结算流程：交回 farm 的 settleBattle 统一推进（模板识别）
        if (atSettle(ctx)) {
            ctx.log("info", "处于胜利结算流程，交回 farm 推进");
            return true;
        }

        // 已在战斗中，或战后「连续出击」对话框：交给 farm 处理
        if (ctx.match("attack", r_attack, 0.05).found or
            ctx.match("battlecontinue", r_continue, 0.05).found)
        {
            ctx.log("info", "已在战斗/连续出击对话框，无需导航，交给 farm");
            return true;
        }

        // 终点：助战选择（farm 接管）
        if (atSupport(ctx)) {
            ctx.log("info", "地图导航完成：已到助战选择");
            return true;
        }

        // 关卡面板「>>」→ 助战
        const enter = ctx.match("map/quest_enter", r_enter, 0.25);
        if (enter.found) {
            last_step = "quest_enter";
            tapHit(ctx, enter);
            _ = ctx.sleepMs(1800);
            continue;
        }

        // 章节地图：先点节点菱形激活，再点菱形上方的节点本体弹关卡面板。
        // 节点本体模板随章节变化，故用菱形命中点 + 偏移（识别驱动，非裸坐标）。
        if (mark_pos) |mp| {
            const pn = vision.toNormalized(mp.x + 13, mp.y - 27);
            ctx.tap(pn.x, pn.y) catch {};
            last_step = "quest_node";
            mark_pos = null;
            _ = ctx.sleepMs(1500);
            continue;
        }
        const mark = ctx.match("map/quest_node_mark", r_node, 0.25);
        if (mark.found) {
            last_step = "quest_node_mark";
            tapHit(ctx, mark);
            mark_pos = mark;
            _ = ctx.sleepMs(900);
            continue;
        }

        // 终端地球地图：点右侧章节条目进入章节地图
        const chapter = ctx.match("map/chapter_entry", r_chapter, 0.25);
        if (chapter.found) {
            last_step = "chapter_entry";
            tapHit(ctx, chapter);
            mark_pos = null;
            _ = ctx.sleepMs(3500); // 章节加载较慢
            continue;
        }

        // 主界面：空格两次（开抽屉 → 进终端地图），点位来自 KEYMAP 矩形
        if (onMain(ctx)) {
            last_step = "main_space";
            keys.tapCenter(ctx, spaceRect());
            _ = ctx.sleepMs(900);
            keys.tapCenter(ctx, spaceRect());
            _ = ctx.sleepMs(2200);
            continue;
        }

        _ = ctx.sleepMs(500);
    }
    return false;
}
