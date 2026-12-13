//! 幕间物语列表/专属地图识别（MaaFgo `auto_interlude` 链路移植）。
//!
//! 常量与判定逐字平移 `agent/custom/interlude_recognition.py` 与
//! `assets/resource/base/pipeline/自动幕间副本.json`（见 docs/interlude-plan.md 第 1/4 节）。
//! 纪律：本模块只读当前帧与 OCR，不抓屏、不点击；点击点由识别矩形派生。
//! 腐蚀失败（OCR 不可用/无法确认行状态）一律 uncertain → 由任务层 fail-closed 停机。

const std = @import("std");
const context = @import("context.zig");
const detect_mod = @import("detect.zig");
const vision = @import("../vision.zig");

pub const Rect = vision.Rect;

// ---- 1280×720 基准矩形（MaaFgo `[x,y,w,h]` 逐字平移） ----
pub const gate_tab = Rect{ .x = 620, .y = 90, .w = 615, .h = 620 };
pub const gate_title = Rect{ .x = 940, .y = 0, .w = 340, .h = 90 };
pub const interlude_tab = Rect{ .x = 650, .y = 95, .w = 585, .h = 605 };
pub const list_title = Rect{ .x = 1000, .y = 0, .w = 280, .h = 90 };
pub const list_close = Rect{ .x = 0, .y = 0, .w = 175, .h = 90 };
pub const row = Rect{ .x = 624, .y = 95, .w = 610, .h = 615 };
pub const back = Rect{ .x = 0, .y = 0, .w = 230, .h = 100 };
pub const restriction = Rect{ .x = 360, .y = 55, .w = 620, .h = 110 };
pub const popup_close = Rect{ .x = 490, .y = 520, .w = 300, .h = 120 };
pub const auto_formation = Rect{ .x = 260, .y = 640, .w = 85, .h = 75 };
pub const third_slot = Rect{ .x = 440, .y = 263, .w = 187, .h = 77 };
pub const skip = Rect{ .x = 1143, .y = 24, .w = 80, .h = 35 };
pub const confirm_yes = Rect{ .x = 756, .y = 535, .w = 144, .h = 49 };
pub const return_list = Rect{ .x = 0, .y = 90, .w = 190, .h = 90 };

const row_ocr_dx: i32 = 765;
const row_ocr_w: i32 = 335;
const sample_left: i32 = 790;
const sample_right: i32 = 1085;
const header_left: i32 = 800;
const header_right: i32 = 1080;
const min_brightness: f64 = 135;
const warm_row_ratio: f64 = 0.40;
const min_row_height: i32 = 28;
const max_row_height: i32 = 170;
const min_visible_height: i32 = 45;
const card_height: i32 = 144;
const bright_header_height: i32 = 44;
const dark_card_gap: i32 = 144;

pub const Candidate = struct {
    row: Rect,
    brightness: f64,
    warm_ratio: f64,
};

pub const Kind = enum { battle, story };

pub const Judgment = struct {
    accepted: ?Kind = null,
    uncertain: bool = false,
    locked: bool = false,
    completed: bool = false,
};

pub const Signature = struct {
    tops: [16]i32 = @splat(0),
    grays: [16]f64 = @splat(0),
    count: usize = 0,
};

pub const SwipeEnds = struct {
    x: i32,
    y_from: i32,
    y_to: i32,

    pub fn normalized(self: SwipeEnds) struct { x1: f64, y1: f64, x2: f64, y2: f64 } {
        const a = vision.toNormalized(self.x, self.y_from);
        const b = vision.toNormalized(self.x, self.y_to);
        return .{ .x1 = a.x, .y1 = a.y, .x2 = b.x, .y2 = b.y };
    }
};

/// 列表滑动端点由识别 ROI 派生（源字面 [980,190]→[980,550]，不写死点击坐标）。
pub fn swipeEnds(roi: Rect, to_bottom: bool) SwipeEnds {
    const x = roi.x + roi.w - 254;
    const top = roi.y + 95;
    const bottom = roi.y + roi.h - 155;
    return if (to_bottom) .{ .x = x, .y_from = top, .y_to = bottom } else .{ .x = x, .y_from = bottom, .y_to = top };
}

/// 条目点击点由行矩形派生（源 x950 = row.x+326；远离任务/奖励/底部菜单）。
pub fn tapPoint(r: Rect) struct { x: i32, y: i32 } {
    return .{
        .x = r.x + @min(326, r.w - 5),
        .y = r.y + @min(74, r.h - 5),
    };
}

// ---- OCR 小工具（ocrText 是 rec-only 裁剪识别，返回文本由调用方释放） ----

pub fn hasText(ctx: *const context.Context, roi: Rect, needle: []const u8) bool {
    const text = ctx.ocrText(roi) catch return false;
    defer ctx.deps.allocator.free(text);
    return std.mem.indexOf(u8, text, needle) != null;
}

pub fn hasAnyText(ctx: *const context.Context, roi: Rect, needles: []const []const u8) bool {
    const text = ctx.ocrText(roi) catch return false;
    defer ctx.deps.allocator.free(text);
    for (needles) |n| {
        if (std.mem.indexOf(u8, text, n) != null) return true;
    }
    return false;
}

fn textOf(ctx: *const context.Context, roi: Rect) ?[]u8 {
    return ctx.ocrText(roi) catch null;
}

/// 去空白 + ASCII 小写（对应 Python `re.sub(r"\s+", "", ...).lower()`）。
fn compact(alloc: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    for (raw) |c| {
        if (c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 0x0b or c == 0x0c) continue;
        try out.append(alloc, if (c >= 'A' and c <= 'Z') c + 32 else c);
    }
    return out.toOwnedSlice(alloc);
}

/// `[il1]nterlu(?:d)?e?`：容忍国服字距拆成 lnterlu/e、I 读成小写 l。
pub fn hasInterludePattern(s: []const u8) bool {
    if (s.len < 7) return false;
    var i: usize = 0;
    while (i + 7 <= s.len) : (i += 1) {
        const c = s[i];
        if (c != 'i' and c != 'l' and c != '1') continue;
        if (std.mem.eql(u8, s[i + 1 .. i + 7], "nterlu")) return true;
    }
    return false;
}

fn hasAp(s: []const u8) bool {
    var pos: usize = 0;
    while (std.mem.indexOfPos(u8, s, pos, "ap")) |k| {
        if (k + 2 < s.len) {
            const c = s[k + 2];
            if ((c >= '0' and c <= '9') or c == 'o') return true;
        }
        pos = k + 1;
    }
    return false;
}

fn containsAny(s: []const u8, needles: []const []const u8) bool {
    for (needles) |n| {
        if (std.mem.indexOf(u8, s, n) != null) return true;
    }
    return false;
}

/// 锁定文案；负向排除「済/中」（如「开放済」「开放中」不是锁定）。
fn isLockedText(s: []const u8) bool {
    const tokens = [_][]const u8{ "后开放", "後開放", "後に開放", "未开放", "未開放", "未解锁", "未开启", "後解放", "後に解放", "で開放", "に解放" };
    for (tokens) |t| {
        var pos: usize = 0;
        while (std.mem.indexOfPos(u8, s, pos, t)) |k| {
            const tail = s[k + t.len ..];
            if (!std.mem.startsWith(u8, tail, "済") and !std.mem.startsWith(u8, tail, "中")) return true;
            pos = k + t.len;
        }
    }
    return false;
}

fn isCompletedText(s: []const u8) bool {
    return containsAny(s, &.{ "clear", "完成", "クリア済み" });
}

// ---- 颜色筛选（OpenCV BGR2HSV 的整数语义，用 f64 等价实现） ----

const Hsv = struct { h: f64, s: f64, v: f64 };

fn toHsv(r: u8, g: u8, b: u8) Hsv {
    const rf: f64 = @floatFromInt(r);
    const gf: f64 = @floatFromInt(g);
    const bf: f64 = @floatFromInt(b);
    const mx = @max(rf, @max(gf, bf));
    const mn = @min(rf, @min(gf, bf));
    const delta = mx - mn;
    var h: f64 = 0;
    if (delta != 0) {
        if (mx == rf) {
            h = 60.0 * @mod((gf - bf) / delta, 6.0);
        } else if (mx == gf) {
            h = 60.0 * ((bf - rf) / delta + 2.0);
        } else {
            h = 60.0 * ((rf - gf) / delta + 4.0);
        }
        h /= 2.0; // OpenCV 8-bit HSV 的 H 为 0..179
    }
    const sat: f64 = if (mx == 0) 0 else delta / mx * 255.0;
    return .{ .h = h, .s = sat, .v = mx };
}

fn isWarm(c: Hsv) bool {
    return c.h >= 3 and c.h <= 35 and c.s >= 55 and c.v >= 40;
}

fn isBrightWarm(c: Hsv) bool {
    return isWarm(c) and c.v >= min_brightness;
}

fn isGreen(c: Hsv) bool {
    return c.h >= 36 and c.h <= 96 and c.s >= 65 and c.v >= 55;
}

fn pixel(img: *const vision.RgbaImage, x: i32, y: i32) [3]u8 {
    const i = (@as(usize, @intCast(y)) * @as(usize, img.width) + @as(usize, @intCast(x))) * 4;
    return .{ img.pix[i], img.pix[i + 1], img.pix[i + 2] };
}

const Run = struct { a: usize, b: usize };

fn runHeight(r: Run) usize {
    return r.b - r.a + 1;
}

/// `_runs(indices, gap=5)`：密度达标的连续行按 >5 的行间隙切段（含端点）。
fn findRuns(alloc: std.mem.Allocator, density: []const f64, ratio: f64, strict: bool) ![]Run {
    var out: std.ArrayList(Run) = .empty;
    errdefer out.deinit(alloc);
    var start: ?usize = null;
    var last: usize = 0;
    for (density, 0..) |d, i| {
        const hit = if (strict) d > ratio else d >= ratio;
        if (!hit) continue;
        if (start) |s| {
            if (i - last > 5) {
                try out.append(alloc, .{ .a = s, .b = last });
                start = i;
            }
        } else start = i;
        last = i;
    }
    if (start) |s| try out.append(alloc, .{ .a = s, .b = last });
    return out.toOwnedSlice(alloc);
}

fn sortRuns(runs: []Run) void {
    var i: usize = 1;
    while (i < runs.len) : (i += 1) {
        const cur = runs[i];
        var j = i;
        while (j > 0 and runs[j - 1].a > cur.a) : (j -= 1) runs[j] = runs[j - 1];
        runs[j] = cur;
    }
}

fn f64Less(_: void, a: f64, b: f64) bool {
    return a < b;
}

fn medianV(alloc: std.mem.Allocator, img: *const vision.RgbaImage, top: i32, bottom: i32) !f64 {
    var vals: std.ArrayList(f64) = .empty;
    defer vals.deinit(alloc);
    const y_end = @min(bottom, @as(i32, @intCast(img.height)));
    const x_end = @min(header_right, @as(i32, @intCast(img.width)));
    var y = top;
    while (y < y_end) : (y += 1) {
        var x = header_left;
        while (x < x_end) : (x += 1) {
            const p = pixel(img, x, y);
            const c = toHsv(p[0], p[1], p[2]);
            try vals.append(alloc, c.v);
        }
    }
    if (vals.items.len == 0) return 0;
    std.sort.block(f64, vals.items, {}, f64Less);
    return vals.items[vals.items.len / 2];
}

/// 返回棕色卡片行候选：先亮卡定位，再补不与亮卡重叠的暗卡（地图背景不当卡片起点）。
pub fn rowCandidates(alloc: std.mem.Allocator, img: *const vision.RgbaImage) ![]Candidate {
    var out: std.ArrayList(Candidate) = .empty;
    errdefer out.deinit(alloc);
    const x0 = row.x;
    const y0 = row.y;
    const x1 = @min(@as(i32, @intCast(img.width)), row.x + row.w);
    const y1 = @min(@as(i32, @intCast(img.height)), row.y + row.h);
    const sx1 = @min(x1, sample_right);
    if (x0 >= x1 or y0 >= y1 or sample_left >= sx1) return out.toOwnedSlice(alloc);

    const n: usize = @intCast(y1 - y0);
    const density = try alloc.alloc(f64, n);
    defer alloc.free(density);
    const bright_density = try alloc.alloc(f64, n);
    defer alloc.free(bright_density);
    const denom: f64 = @floatFromInt(sx1 - sample_left);

    var y = y0;
    while (y < y1) : (y += 1) {
        var count: usize = 0;
        var bright_count: usize = 0;
        var x = sample_left;
        while (x < sx1) : (x += 1) {
            const p = pixel(img, x, y);
            const c = toHsv(p[0], p[1], p[2]);
            if (isWarm(c)) {
                count += 1;
                if (isBrightWarm(c)) bright_count += 1;
            }
        }
        const idx: usize = @intCast(y - y0);
        density[idx] = @as(f64, @floatFromInt(count)) / denom;
        bright_density[idx] = @as(f64, @floatFromInt(bright_count)) / denom;
    }

    const bright_runs_all = try findRuns(alloc, bright_density, warm_row_ratio, false);
    defer alloc.free(bright_runs_all);
    var bright_runs: std.ArrayList(Run) = .empty;
    defer bright_runs.deinit(alloc);
    for (bright_runs_all) |r| {
        const h = runHeight(r);
        if (h >= min_row_height and h <= max_row_height) try bright_runs.append(alloc, r);
    }

    const dark_runs_all = try findRuns(alloc, density, warm_row_ratio, false);
    defer alloc.free(dark_runs_all);
    var all: std.ArrayList(Run) = .empty;
    defer all.deinit(alloc);
    try all.appendSlice(alloc, bright_runs.items);
    for (dark_runs_all) |r| {
        var overlaps = false;
        for (bright_runs.items) |br| {
            const diff: i32 = @intCast(@abs(@as(i32, @intCast(r.a)) - @as(i32, @intCast(br.a))));
            if (diff < dark_card_gap) {
                overlaps = true;
                break;
            }
        }
        if (!overlaps) try all.append(alloc, r);
    }
    sortRuns(all.items);

    for (all.items) |r| {
        const h: i32 = @intCast(runHeight(r));
        if (h < min_row_height or h > max_row_height) continue;
        const top = y0 + @as(i32, @intCast(r.a));
        const row_h = @min(card_height, y1 - top);
        if (row_h < min_visible_height) continue;
        const bottom = @min(y1, top + bright_header_height);
        const brightness = try medianV(alloc, img, top, bottom);
        var warm_count: usize = 0;
        var total: usize = 0;
        var y2 = top;
        while (y2 < bottom) : (y2 += 1) {
            var x2 = sample_left;
            while (x2 < sx1) : (x2 += 1) {
                const p = pixel(img, x2, y2);
                if (isWarm(toHsv(p[0], p[1], p[2]))) warm_count += 1;
                total += 1;
            }
        }
        const warm_ratio: f64 = if (total == 0) 0 else @as(f64, @floatFromInt(warm_count)) / @as(f64, @floatFromInt(total));
        try out.append(alloc, .{
            .row = .{ .x = x0, .y = top, .w = x1 - x0, .h = row_h },
            .brightness = brightness,
            .warm_ratio = warm_ratio,
        });
    }
    return out.toOwnedSlice(alloc);
}

/// 绿色 Free 卡色带顶部（地图空态确认用）。
pub fn greenRowTops(alloc: std.mem.Allocator, img: *const vision.RgbaImage) ![]i32 {
    var out: std.ArrayList(i32) = .empty;
    errdefer out.deinit(alloc);
    const y0: i32 = 95;
    const y1 = @min(@as(i32, @intCast(img.height)), 710);
    const x1 = @min(@as(i32, @intCast(img.width)), sample_right);
    if (y0 >= y1 or sample_left >= x1) return out.toOwnedSlice(alloc);
    const density = try alloc.alloc(f64, @intCast(y1 - y0));
    defer alloc.free(density);
    const denom: f64 = @floatFromInt(x1 - sample_left);
    var y = y0;
    while (y < y1) : (y += 1) {
        var count: usize = 0;
        var x = sample_left;
        while (x < x1) : (x += 1) {
            const p = pixel(img, x, y);
            if (isGreen(toHsv(p[0], p[1], p[2]))) count += 1;
        }
        density[@intCast(y - y0)] = @as(f64, @floatFromInt(count)) / denom;
    }
    const runs = try findRuns(alloc, density, 0.45, true);
    defer alloc.free(runs);
    for (runs) |r| {
        const h = runHeight(r);
        if (h >= min_row_height and h <= max_row_height) try out.append(alloc, y0 + @as(i32, @intCast(r.a)));
    }
    return out.toOwnedSlice(alloc);
}

/// 行 OCR 分类（源 `scan_entries` 的判定式逐字平移，无 bbox 时用整行文本）。
pub fn classify(ctx: *const context.Context, c: Candidate, map_mode: bool) Judgment {
    const alloc = ctx.deps.allocator;
    const raw = textOf(ctx, .{ .x = row_ocr_dx, .y = c.row.y, .w = row_ocr_w, .h = c.row.h }) orelse return .{ .uncertain = true };
    defer alloc.free(raw);
    const text = compact(alloc, raw) catch return .{ .uncertain = true };
    defer alloc.free(text);

    const stage = std.mem.indexOf(u8, text, "前往故事") != null or std.mem.indexOf(u8, text, "物語の舞台") != null;
    var interlude = hasInterludePattern(text) or containsAny(text, &.{ "幕间物语", "幕間の物語" });
    const ap = hasAp(text);
    if (map_mode and ap and !interlude) {
        // 地图行二次确认：`幕间-幕间标记` ROI [780, y+44, 170, 24]，只认 Interlude 英文条。
        const marker = textOf(ctx, .{ .x = 780, .y = c.row.y + bright_header_height, .w = 170, .h = 24 }) orelse return .{ .uncertain = true };
        defer alloc.free(marker);
        const marker_text = compact(alloc, marker) catch return .{ .uncertain = true };
        defer alloc.free(marker_text);
        interlude = hasInterludePattern(marker_text);
    }
    const interlude_evidence = interlude and ap;
    const progress = containsAny(text, &.{ "任务进行度", "任务进度", "クエスト進行度" });
    const locked_text = isLockedText(text);
    const task_evidence = stage or interlude or ap or progress or locked_text;
    const dark = c.brightness < min_brightness;

    // 地图背景棕色候选既无任务标记也无锁定说明时忽略（不计 uncertain）。
    if (map_mode and dark and !task_evidence) return .{};
    if (dark and !task_evidence) return .{ .uncertain = true };
    if (dark or locked_text) return .{ .locked = true };

    var completed = isCompletedText(text);
    if (map_mode) {
        // 完成角标在卡片左下，只查当前行下沿（源 ROI [624, y+100, 200, 75]）。
        const clear_roi = Rect{ .x = row.x, .y = c.row.y + 100, .w = 200, .h = @min(75, @max(1, 720 - c.row.y - 100)) };
        if (ctx.match("free_quest/clear", clear_roi, 0.1).found) completed = true;
    }
    if (completed) return .{ .completed = true };

    const accepted = if (map_mode) (interlude_evidence and ap) else (stage or (ap and (interlude or progress)));
    if (!accepted) return .{ .uncertain = true };
    return .{ .accepted = if (map_mode or !stage) .battle else .story };
}

// ---- 界面判定 ----

pub fn hasGateTab(ctx: *const context.Context) bool {
    return ctx.match("chaldea_gate/主界面页签-迦勒底之门", gate_tab, 0.8).found;
}

/// 迦勒底之门页：标题 OCR +（后退按钮或主界面页签）双证据。
pub fn isGatePage(ctx: *const context.Context) bool {
    return hasText(ctx, gate_title, "迦勒底之门") and
        (ctx.match("后退按钮", back, 0.8).found or hasGateTab(ctx));
}

pub fn isInterludeList(ctx: *const context.Context) bool {
    return hasText(ctx, list_title, "幕间物语") and hasText(ctx, list_close, "关闭");
}

/// 专属地图：后退按钮 + 非总列表 + 行/绿卡证据（fail-closed，不把列表误判地图）。
pub fn isOnMap(ctx: *const context.Context, detect: *const detect_mod.Detect) bool {
    _ = detect;
    if (!ctx.match("后退按钮", back, 0.8).found) return false;
    if (isInterludeList(ctx)) return false;
    const img = ctx.frame() orelse return false;
    const alloc = ctx.deps.allocator;
    const candidates = rowCandidates(alloc, img) catch return false;
    defer alloc.free(candidates);
    for (candidates) |c| {
        const j = classify(ctx, c, true);
        if (j.accepted != null or j.locked or j.completed) return true;
    }
    const greens = greenRowTops(alloc, img) catch return false;
    defer alloc.free(greens);
    return greens.len > 0;
}

pub fn hasRestriction(ctx: *const context.Context) bool {
    return hasText(ctx, restriction, "先发成员不足") and hasText(ctx, popup_close, "关闭");
}

pub fn hasThirdSlotSelect(ctx: *const context.Context) bool {
    return hasText(ctx, third_slot, "选择");
}

pub fn hasAutoFormation(ctx: *const context.Context) bool {
    const text = textOf(ctx, auto_formation) orelse return false;
    defer ctx.deps.allocator.free(text);
    const t = std.mem.trim(u8, text, " \t\r\n");
    return std.mem.eql(u8, t, "自") or containsAny(t, &.{ "自动编队", "自动编成", "自動編成" });
}

pub fn hasSkip(ctx: *const context.Context) bool {
    return hasAnyText(ctx, skip, &.{ "跳过", "SKIP" });
}

pub fn hasConfirmYes(ctx: *const context.Context) bool {
    return ctx.match("battle/是", confirm_yes, 0.8).found;
}

pub fn hasReturnToList(ctx: *const context.Context) bool {
    return hasText(ctx, return_list, "前往幕间物语");
}

// ---- 列表位移签名（same_list：标题色带 y 坐标 + 灰度均值双证据） ----

pub fn signature(alloc: std.mem.Allocator, ctx: *const context.Context) !?Signature {
    const img = ctx.frame() orelse return null;
    const x0: i32 = 777;
    const x1: i32 = @min(@as(i32, @intCast(img.width)), 1085);
    const y0: i32 = row.y;
    const y1: i32 = @min(@as(i32, @intCast(img.height)), row.y + row.h);
    if (x0 >= x1 or y0 >= y1) return null;
    const density = try alloc.alloc(f64, @intCast(y1 - y0));
    defer alloc.free(density);
    const denom: f64 = @floatFromInt(x1 - x0);
    var y = y0;
    while (y < y1) : (y += 1) {
        var count: usize = 0;
        var x = x0;
        while (x < x1) : (x += 1) {
            const p = pixel(img, x, y);
            if (isWarm(toHsv(p[0], p[1], p[2]))) count += 1;
        }
        density[@intCast(y - y0)] = @as(f64, @floatFromInt(count)) / denom;
    }
    const runs = try findRuns(alloc, density, warm_row_ratio, false);
    defer alloc.free(runs);
    var sig = Signature{};
    for (runs) |r| {
        const h = runHeight(r);
        if (h < min_row_height or h > max_row_height) continue;
        if (sig.count >= sig.tops.len) break;
        const idx = sig.count;
        sig.tops[idx] = y0 + @as(i32, @intCast(r.a));
        var sum: f64 = 0;
        var samples: usize = 0;
        var yy: usize = r.a;
        while (yy <= r.b) : (yy += 1) {
            var xx = x0;
            while (xx < x1) : (xx += 1) {
                const p = pixel(img, xx, y0 + @as(i32, @intCast(yy)));
                sum += @as(f64, @floatFromInt(@as(u32, p[0]) + @as(u32, p[1]) + @as(u32, p[2]))) / 3.0;
                samples += 1;
            }
        }
        sig.grays[idx] = if (samples == 0) 0 else sum / @as(f64, @floatFromInt(samples));
        sig.count += 1;
    }
    return sig;
}

pub fn same(a: Signature, b: Signature) bool {
    if (a.count != b.count) return false;
    for (0..a.count) |i| {
        if (@abs(a.tops[i] - b.tops[i]) > 2) return false;
        if (@abs(a.grays[i] - b.grays[i]) >= 1.5) return false;
    }
    return true;
}

// ---- 纯识别单测（不跑设备/OCR；用户指定跑单测时才执行） ----

fn solidFrame(alloc: std.mem.Allocator, warm_rows: []const [2]i32) !vision.RgbaImage {
    const pix = try alloc.alloc(u8, @as(usize, vision.standard_width) * vision.standard_height * 4);
    @memset(pix, 0);
    for (warm_rows) |seg| {
        var y = seg[0];
        while (y < seg[1]) : (y += 1) {
            var x = sample_left;
            while (x < sample_right) : (x += 1) {
                const i = (@as(usize, @intCast(y)) * vision.standard_width + @as(usize, @intCast(x))) * 4;
                pix[i] = 180;
                pix[i + 1] = 120;
                pix[i + 2] = 60;
                pix[i + 3] = 255;
            }
        }
    }
    return .{ .width = vision.standard_width, .height = vision.standard_height, .pix = pix };
}

test "rowCandidates 亮卡行与点击点派生" {
    const alloc = std.testing.allocator;
    var img = try solidFrame(alloc, &.{.{ 150, 250 }});
    defer img.deinit(alloc);
    const list = try rowCandidates(alloc, &img);
    defer alloc.free(list);
    try std.testing.expect(list.len > 0);
    const p = tapPoint(list[0].row);
    try std.testing.expectEqual(@as(i32, 950), p.x);
    try std.testing.expectEqual(list[0].row.y + 74, p.y);
}

test "same 列表签名：相同为真，位移为假" {
    var tops = std.mem.zeroes([16]i32);
    tops[0] = 150;
    tops[1] = 300;
    const a = Signature{ .tops = tops, .count = 2 };
    var b = a;
    b.tops[1] = 303;
    try std.testing.expect(same(a, a));
    try std.testing.expect(!same(a, b));
}

test "幕间文字判定模式" {
    try std.testing.expect(hasInterludePattern("lnterlu"));
    try std.testing.expect(hasInterludePattern("interlude"));
    try std.testing.expect(!hasInterludePattern("freequest"));
    try std.testing.expect(hasAp("ap0"));
    try std.testing.expect(isLockedText("后开放"));
    try std.testing.expect(!isLockedText("开放済"));
}
