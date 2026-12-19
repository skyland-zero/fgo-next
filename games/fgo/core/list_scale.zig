//! FGO 选择列表图标缩放切换辅助（从 framework/engine/context.zig 迁出，保持内核游戏无关）。
//!
//! 左下角缩放按钮三档状态：large(2x2) / dense(3x3 中图标) / small(4x4 最大密度)。
//! 仅用于从者/礼装/礼物盒等 FGO 选择列表界面。

const fgo = @import("fgo_next");
const context = fgo.context;
const vision = fgo.vision;

const zoom_roi = vision.Rect{ .x = 2, .y = 598, .w = 110, .h = 122 };
const zoom_btn = vision.Rect{ .x = 25, .y = 668, .w = 16, .h = 16 };

/// 确保当前选择列表处于密排（4x4 小图标或 3x3 密排）模式。
/// 调用方须已确认停留在选择列表页；按钮状态无法确认时返回 false（不盲点）。
pub fn ensureDenseList(ctx: *context.Context) bool {
    var neither_streak: usize = 0;
    for (0..8) |_| {
        if (ctx.isCancelled()) return false;
        _ = ctx.refresh() catch return false;
        const dense = ctx.matchInfoQuiet("bond_fill/icon_scale_dense", zoom_roi, 0.14).hit.found or
            ctx.matchInfoQuiet("inventory/icon_scale_small", zoom_roi, 0.14).hit.found;
        if (dense) return true;
        const large = ctx.matchInfoQuiet("bond_fill/icon_scale_large", zoom_roi, 0.14);
        if (!large.hit.found) {
            neither_streak += 1;
            if (neither_streak >= 2) {
                ctx.log("warn", "列表图标大小按钮状态无法确认（密排/大图模板均未命中），按非密排继续");
                return false;
            }
            _ = ctx.sleepMs(500);
            continue;
        }
        neither_streak = 0;
        const fallback = zoom_btn.center();
        const cx = if (large.hit.x > 0 or large.hit.y > 0) large.hit.x else fallback.x;
        const cy = if (large.hit.x > 0 or large.hit.y > 0) large.hit.y else fallback.y;
        const n = vision.toNormalized(cx, cy);
        ctx.tap(n.x, n.y) catch return false;
        _ = ctx.sleepMs(900);
    }
    return ctx.matchInfoQuiet("bond_fill/icon_scale_dense", zoom_roi, 0.14).hit.found or
        ctx.matchInfoQuiet("inventory/icon_scale_small", zoom_roi, 0.14).hit.found;
}

/// 确保当前选择列表处于最大密度（左下角 4x4 图标 / 每行 8 张）。
/// 只有 exact 命中 inventory/icon_scale_small 才返回 true，其它状态点匹配到的按钮中心继续切换；
/// 三档都无法确认时 fail-closed 返回 false。
pub fn ensureFinestList(ctx: *context.Context) bool {
    var unknown_streak: usize = 0;
    for (0..6) |_| {
        if (ctx.isCancelled()) return false;
        _ = ctx.refresh() catch return false;
        const small = ctx.matchInfoQuiet("inventory/icon_scale_small", zoom_roi, 0.14);
        if (small.hit.found) return true;
        var btn: ?context.MatchInfo = null;
        const large = ctx.matchInfoQuiet("bond_fill/icon_scale_large", zoom_roi, 0.14);
        if (large.hit.found) {
            btn = large;
        } else {
            const medium = ctx.matchInfoQuiet("bond_fill/icon_scale_dense", zoom_roi, 0.14);
            if (medium.hit.found) btn = medium;
        }
        if (btn) |b| {
            unknown_streak = 0;
            const n = vision.toNormalized(b.hit.x, b.hit.y);
            ctx.logf("debug", "列表图标缩放按钮命中 ({d},{d})，切换最大密度", .{ b.hit.x, b.hit.y });
            ctx.tap(n.x, n.y) catch return false;
            _ = ctx.sleepMs(900);
            continue;
        }
        unknown_streak += 1;
        if (unknown_streak >= 2) {
            ctx.log("warn", "列表图标缩放按钮三档模板均未命中，保持当前布局");
            return false;
        }
        _ = ctx.sleepMs(500);
    }
    return false;
}
