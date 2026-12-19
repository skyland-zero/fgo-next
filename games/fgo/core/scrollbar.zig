//! FGO 右侧列表滚动条操作（游戏专属，禁止移入 framework/）。
//!
//! 适用界面：强化任务、幕间物语、迦勒底之门等使用同一套右侧金白六边形滚动条的列表
//! （1280×720 基准坐标系）。滑块长度随条目数变化，只匹配自采上下尖端模板：
//!   - `games/fgo/templates/scrollbar/thumb_top.png`（25×20，bright-rim mask）
//!   - `games/fgo/templates/scrollbar/thumb_bottom.png`（25×20，bright-rim mask）
//! 若某列表轨道位置不同（如从者/礼装选择列表），通过 Options 覆盖 ROI 后再复用。

const fgo = @import("fgo_next");
const context = fgo.context;
const vision = fgo.vision;

const Rect = vision.Rect;

pub const top_template = "scrollbar/thumb_top";
pub const bottom_template = "scrollbar/thumb_bottom";
pub const default_threshold: f64 = 0.02;

pub const default_track_roi = Rect{ .x = 1235, .y = 84, .w = 44, .h = 520 };
/// 模板高 20px：真顶部 tl.y=94..98（y+20=114..118），收紧 h=34 排除 y>=99 的欠拖态。
pub const default_top_tip_roi = Rect{ .x = 1235, .y = 84, .w = 44, .h = 34 };
/// 实测底部 thumb_bottom tl.y=559（迦勒底之门）~570（强化任务），h=54 覆盖到底沿 604。
pub const default_bottom_tip_roi = Rect{ .x = 1235, .y = 550, .w = 44, .h = 54 };

pub const GuardFn = *const fn (opaque_ptr: ?*anyopaque) bool;

pub const Options = struct {
    track_roi: Rect = default_track_roi,
    top_tip_roi: Rect = default_top_tip_roi,
    bottom_tip_roi: Rect = default_bottom_tip_roi,
    threshold: f64 = default_threshold,
    max_drags: usize = 4,
    swipe_ms: i32 = 500,
    hold_ms: i32 = 120,
    settle_ms: u64 = 500,
    /// 可选页面守卫：返回 false 时立即返回 .left_page（不继续拖动）。
    guard_fn: ?GuardFn = null,
    guard_ptr: ?*anyopaque = null,
};

pub const Thumb = struct {
    name: []const u8,
    x: i32,
    y: i32,
    score: f64,
};

pub const Result = enum {
    /// 已通过尖端模板确认到达顶部/底部。
    reached,
    /// 调用方 guard_fn 返回 false（已离开目标页）或刷新帧失败。
    left_page,
    /// 未识别到滑块、拖动失败或达到 max_drags 仍未确认到位；调用方应回退内容滑动。
    fallback,
};

pub fn isAtTop(ctx: *const context.Context, opts: Options) bool {
    return ctx.matchInfoQuiet(top_template, opts.top_tip_roi, opts.threshold).hit.found;
}

pub fn isAtBottom(ctx: *const context.Context, opts: Options) bool {
    return ctx.matchInfoQuiet(bottom_template, opts.bottom_tip_roi, opts.threshold).hit.found;
}

/// 在滚动条轨道内定位滑块尖端：prefer_bottom=false 先找上尖端（用于回顶），反之先找下尖端（用于到底）。
pub fn findThumb(ctx: *const context.Context, opts: Options, prefer_bottom: bool) ?Thumb {
    const first_name = if (prefer_bottom) bottom_template else top_template;
    const second_name = if (prefer_bottom) top_template else bottom_template;
    const first = ctx.matchInfoQuiet(first_name, opts.track_roi, opts.threshold);
    if (first.hit.found) {
        return .{ .name = first_name, .x = first.hit.x, .y = first.hit.y, .score = first.score };
    }
    const second = ctx.matchInfoQuiet(second_name, opts.track_roi, opts.threshold);
    if (second.hit.found) {
        return .{ .name = second_name, .x = second.hit.x, .y = second.hit.y, .score = second.score };
    }
    return null;
}

fn dragTo(ctx: *context.Context, thumb: Thumb, target_y: i32, opts: Options) bool {
    const from = vision.toNormalized(thumb.x, thumb.y);
    const to = vision.toNormalized(thumb.x, target_y);
    ctx.swipeHold(from.x, from.y, to.x, to.y, opts.swipe_ms, opts.hold_ms) catch return false;
    return !ctx.sleepMs(opts.settle_ms);
}

fn checkGuard(opts: Options) bool {
    if (opts.guard_fn) |f| return f(opts.guard_ptr);
    return true;
}

/// 拖动右侧滚动条回顶部：已在顶部时零滑动直接返回 .reached；
/// 未到位时按尖端位置拖动到 top_tip_roi 顶沿并复核，避免欠拖。
pub fn scrollToTop(ctx: *context.Context, opts: Options) Result {
    _ = ctx.refresh() catch return .left_page;
    if (!checkGuard(opts)) return .left_page;
    if (isAtTop(ctx, opts)) return .reached;

    const target_y = opts.top_tip_roi.y;
    for (0..opts.max_drags) |_| {
        if (ctx.isCancelled()) return .left_page;
        const thumb = findThumb(ctx, opts, false) orelse {
            ctx.techLog("info", "未识别到 FGO 右侧滚动条滑块，回退内容滑动回顶");
            return .fallback;
        };
        ctx.techLogf("info", "识别到滚动条滑块 {s}=({d},{d}) score={d:.4}，拖动回顶", .{ thumb.name, thumb.x, thumb.y, thumb.score });
        if (!dragTo(ctx, thumb, target_y, opts)) return .left_page;
        _ = ctx.refresh() catch return .left_page;
        if (!checkGuard(opts)) return .left_page;
        if (isAtTop(ctx, opts)) return .reached;
    }
    return if (isAtTop(ctx, opts)) .reached else .fallback;
}

/// 拖动右侧滚动条到底部：已在底部时零滑动直接返回 .reached；
/// 未到位时优先拖下尖端至 bottom_tip_roi 底沿内侧并复核。
pub fn scrollToBottom(ctx: *context.Context, opts: Options) Result {
    _ = ctx.refresh() catch return .left_page;
    if (!checkGuard(opts)) return .left_page;
    if (isAtBottom(ctx, opts)) return .reached;

    const target_y = opts.bottom_tip_roi.y + opts.bottom_tip_roi.h - 10;
    for (0..opts.max_drags) |_| {
        if (ctx.isCancelled()) return .left_page;
        const thumb = findThumb(ctx, opts, true) orelse {
            ctx.techLog("info", "未识别到 FGO 右侧滚动条滑块，回退内容滑动到底部");
            return .fallback;
        };
        ctx.techLogf("info", "识别到滚动条滑块 {s}=({d},{d}) score={d:.4}，拖动到底部", .{ thumb.name, thumb.x, thumb.y, thumb.score });
        if (!dragTo(ctx, thumb, target_y, opts)) return .left_page;
        _ = ctx.refresh() catch return .left_page;
        if (!checkGuard(opts)) return .left_page;
        if (isAtBottom(ctx, opts)) return .reached;
    }
    return if (isAtBottom(ctx, opts)) .reached else .fallback;
}
