//! 自由关卡列表「默认选当前可视最上方完整行」识别（禁止滑动列表）。
//! 与 TS _shared/quest_list_select.ts 保持同一几何/阈值；识别证据为静态模板
//! map/quest_enter.png（「任务进行度 >> ∞」），实拍正样本 0.000002~0.0218。
//! 模板 115x60；卡片几何：命中中心约在卡片顶部下方 99px、底部上方 42px；
//! 列表可视区 y=88..650（避开顶部标题栏与底部菜单）。只选完整可见且连续两帧稳定
//! 的最上方一行；只有裁切行/布局不稳/模板缺失一律 fail-closed，不滑动、不盲点。

const std = @import("std");
const context = @import("fgo_next").context;
const vision = @import("fgo_next").vision;

pub const TEMPLATE = "map/quest_enter";
pub const THRESHOLD: f64 = 0.04;
pub const VIEWPORT = vision.Rect{ .x = 600, .y = 88, .w = 640, .h = 562 };
pub const ROW_TOP_OFFSET: i32 = 99;
pub const ROW_BOTTOM_OFFSET: i32 = 42;
pub const STABLE_TOLERANCE: i32 = 12;
pub const MAX_HITS: usize = 16;
const STABLE_ATTEMPTS: usize = 3;
const STABLE_INTERVAL_MS: u64 = 120;

pub const Row = struct {
    /// 模板命中中心（1280x720 全图坐标）。
    x: i32,
    y: i32,
    score: f64,
    top: i32,
    bottom: i32,
};

pub const Scan = struct {
    total: usize = 0,
    top: ?Row = null,
};

pub const ScanError = error{
    NoFrame,
    TemplateUnavailable,
    OpenCvUnavailable,
    MatchAllUnavailable,
};

pub const SelectResult = union(enum) {
    selected: Row,
    none,
    no_visible_row: usize,
    unstable: usize,
    unavailable,
    cancelled,
};

fn rowFromBox(box: vision.MatchBox, tw: i32, th: i32) ?Row {
    const cx = box.x + @divTrunc(tw, 2);
    const cy = box.y + @divTrunc(th, 2);
    const top = cy - ROW_TOP_OFFSET;
    const bottom = cy + ROW_BOTTOM_OFFSET;
    if (top < VIEWPORT.y or bottom > VIEWPORT.y + VIEWPORT.h) return null;
    if (cx < VIEWPORT.x or cx > VIEWPORT.x + VIEWPORT.w) return null;
    return .{ .x = cx, .y = cy, .score = box.score, .top = top, .bottom = bottom };
}

fn betterRow(a: Row, b: Row) Row {
    if (a.y < b.y) return a;
    if (a.y > b.y) return b;
    return if (a.score <= b.score) a else b;
}

/// 扫描当前帧：total=全部模板命中数；top=最上方完整可见行（同 y 去重后）。
pub fn scan(ctx: *const context.Context) ScanError!Scan {
    _ = ctx.frame() orelse return error.NoFrame;
    const store = ctx.deps.templates orelse return error.TemplateUnavailable;
    const tmpl = store.loadLease(TEMPLATE) catch return error.TemplateUnavailable;
    defer store.releaseLease(tmpl);
    const tw: i32 = @intCast(tmpl.width);
    const th: i32 = @intCast(tmpl.height);

    var boxes: [MAX_HITS]vision.MatchBox = undefined;
    const n = ctx.matchAll(TEMPLATE, VIEWPORT, THRESHOLD, boxes[0..MAX_HITS]) catch |err| switch (err) {
        error.NoFrame => return error.NoFrame,
        error.TemplateUnavailable => return error.TemplateUnavailable,
        error.OpenCvUnavailable => return error.OpenCvUnavailable,
        error.MatchAllUnavailable => return error.MatchAllUnavailable,
    };

    var result = Scan{ .total = n };
    for (boxes[0..n]) |box| {
        const row = rowFromBox(box, tw, th) orelse continue;
        if (result.top) |cur| {
            result.top = betterRow(cur, row);
        } else {
            result.top = row;
        }
    }
    return result;
}

/// 连续扫描要求最上方完整行连续两帧坐标稳定；返回的 Row 对应最新帧坐标。
pub fn selectStable(ctx: *context.Context) SelectResult {
    var last_y: ?i32 = null;
    var total: usize = 0;
    var saw_clipped = false;
    var attempt: usize = 0;
    while (attempt < STABLE_ATTEMPTS) : (attempt += 1) {
        if (ctx.isCancelled()) return .cancelled;
        const sc = scan(ctx) catch return .unavailable;
        total = sc.total;
        if (total == 0) return .none;
        if (sc.top) |row| {
            if (last_y) |prev| {
                if (@abs(row.y - prev) <= STABLE_TOLERANCE) return .{ .selected = row };
            }
            last_y = row.y;
            saw_clipped = false;
        } else {
            last_y = null;
            saw_clipped = true;
        }
        if (attempt + 1 >= STABLE_ATTEMPTS) break;
        if (ctx.sleepMs(STABLE_INTERVAL_MS)) return .cancelled;
        _ = ctx.refresh() catch return .unavailable;
    }
    if (saw_clipped) return .{ .no_visible_row = total };
    return .{ .unstable = total };
}
