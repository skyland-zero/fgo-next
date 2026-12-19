//! FGO 选择列表图标缩放切换辅助（从 framework/engine/context.zig 迁出，保持内核游戏无关）。
//!
//! 左下角缩放按钮三档状态：large(2x2) / dense(3x3 中图标) / finest(4x4 最大密度)。
//! 仅用于从者/礼装/礼物盒等 FGO 选择列表界面。
//!
//! 2026-12-19：从者头像识别统一按最密 4x4 档标定，选人路径必须用 ensureFinestList；
//! ensureDenseList 只给礼物盒/素材页等确实只需“密排”的场景（会停在 3x3 档）。

const fgo = @import("fgo_next");
const context = fgo.context;
const vision = fgo.vision;

const zoom_roi = vision.Rect{ .x = 2, .y = 598, .w = 110, .h = 122 };
const zoom_btn = vision.Rect{ .x = 25, .y = 668, .w = 16, .h = 16 };

pub const Scale = enum { unknown, large, dense, finest };

pub const ScaleHit = struct {
    scale: Scale = .unknown,
    x: i32 = 0,
    y: i32 = 0,
};

/// 三档模板各量一次，取分数最低（最像）的一档；都不命中返回 unknown（fail-closed）。
pub fn detectScaleHit(ctx: *context.Context) ScaleHit {
    var out = ScaleHit{};
    var best: f64 = 1.0e9;
    const small = ctx.matchInfoQuiet("inventory/icon_scale_small", zoom_roi, 0.14);
    if (small.hit.found and small.score < best) {
        best = small.score;
        out = .{ .scale = .finest, .x = small.hit.x, .y = small.hit.y };
    }
    const dense = ctx.matchInfoQuiet("bond_fill/icon_scale_dense", zoom_roi, 0.14);
    if (dense.hit.found and dense.score < best) {
        best = dense.score;
        out = .{ .scale = .dense, .x = dense.hit.x, .y = dense.hit.y };
    }
    const large = ctx.matchInfoQuiet("bond_fill/icon_scale_large", zoom_roi, 0.14);
    if (large.hit.found and large.score < best) {
        best = large.score;
        out = .{ .scale = .large, .x = large.hit.x, .y = large.hit.y };
    }
    return out;
}

pub fn detectScale(ctx: *context.Context) Scale {
    return detectScaleHit(ctx).scale;
}

/// 确保当前选择列表处于密排（4x4 最密档或 3x3 中图标档）模式。
/// 调用方须已确认停留在选择列表页；按钮状态无法确认时返回 false（不盲点）。
pub fn ensureDenseList(ctx: *context.Context) bool {
    var neither_streak: usize = 0;
    for (0..8) |_| {
        if (ctx.isCancelled()) return false;
        _ = ctx.refresh() catch return false;
        const hit = detectScaleHit(ctx);
        if (hit.scale == .dense or hit.scale == .finest) return true;
        if (hit.scale == .unknown) {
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
        const cx = if (hit.x > 0 or hit.y > 0) hit.x else fallback.x;
        const cy = if (hit.x > 0 or hit.y > 0) hit.y else fallback.y;
        const n = vision.toNormalized(cx, cy);
        ctx.tap(n.x, n.y) catch return false;
        _ = ctx.sleepMs(900);
    }
    const last = detectScale(ctx);
    return last == .dense or last == .finest;
}

/// 确保当前选择列表处于最大密度（左下角 4x4 图标 / 最密档）。
/// 只有精确命中 inventory/icon_scale_small 才返回 true，其它状态点匹配到的按钮中心继续切换；
/// 三档都无法确认时 fail-closed 返回 false。
pub fn ensureFinestList(ctx: *context.Context) bool {
    var unknown_streak: usize = 0;
    for (0..6) |_| {
        if (ctx.isCancelled()) return false;
        _ = ctx.refresh() catch return false;
        const hit = detectScaleHit(ctx);
        if (hit.scale == .finest) return true;
        if (hit.scale != .unknown) {
            unknown_streak = 0;
            const fallback = zoom_btn.center();
            const cx = if (hit.x > 0 or hit.y > 0) hit.x else fallback.x;
            const cy = if (hit.x > 0 or hit.y > 0) hit.y else fallback.y;
            const n = vision.toNormalized(cx, cy);
            ctx.logf("debug", "列表图标缩放按钮命中 {s} ({d},{d})，切换最大密度", .{ @tagName(hit.scale), cx, cy });
            ctx.tap(n.x, n.y) catch return false;
            _ = ctx.sleepMs(900);
            continue;
        }
        unknown_streak += 1;
        if (unknown_streak >= 2) {
            ctx.log("warn", "列表图标缩放按钮三档模板均未命中，保持当前布局（fail-closed）");
            return false;
        }
        _ = ctx.sleepMs(500);
    }
    return detectScale(ctx) == .finest;
}
