//! 幕间物语列表/专属地图识别（MaaFgo `auto_interlude` 链路移植）。
//!
//! 常量与判定逐字平移 `agent/custom/interlude_recognition.py` 与
//! `assets/resource/base/pipeline/自动幕间副本.json`（见 docs/interlude-plan.md 第 1/4 节）。
//! 纪律：本模块只读当前帧与 OCR，不抓屏、不点击；点击点由识别矩形派生。
//! 腐蚀失败（OCR 不可用/无法确认行状态）一律 uncertain → 由任务层 fail-closed 停机。

const std = @import("std");
const context = @import("fgo_next").context;
const detect_mod = @import("detect.zig");
const vision = @import("fgo_next").vision;

pub const Rect = vision.Rect;

// ---- 1280×720 基准矩形（MaaFgo `[x,y,w,h]` 逐字平移） ----
pub const gate_tab = Rect{ .x = 620, .y = 90, .w = 615, .h = 620 };
pub const gate_title = Rect{ .x = 940, .y = 0, .w = 340, .h = 90 };
pub const interlude_tab = Rect{ .x = 650, .y = 95, .w = 585, .h = 605 };
pub const list_title = Rect{ .x = 1000, .y = 0, .w = 280, .h = 90 };
pub const list_close = Rect{ .x = 0, .y = 0, .w = 175, .h = 90 };
pub const row = Rect{ .x = 624, .y = 95, .w = 610, .h = 615 };
pub const back = Rect{ .x = 0, .y = 0, .w = 230, .h = 100 };
/// 活动/公告类弹窗右上角关闭叉号搜索区（cross 模板：弹窗实测 0.075，非弹窗画面 >=0.31）。
pub const top_close = Rect{ .x = 1130, .y = 0, .w = 150, .h = 120 };
/// 弹窗底部居中的「关闭/退出」胶囊按钮搜索区（活动公告、支援角色不存在等提示）。
pub const center_close_btn = Rect{ .x = 450, .y = 480, .w = 380, .h = 200 };
/// 教学说明遮罩右下角的「前进/下一步」按钮搜索区。
pub const tutorial_advance_roi = Rect{ .x = 950, .y = 600, .w = 330, .h = 120 };
/// 地图顶层左上角「管理室」按钮（关闭任务抽屉后显示，点回主界面）。
pub const terminal_btn = Rect{ .x = 10, .y = 12, .w = 165, .h = 58 };
pub const restriction = Rect{ .x = 360, .y = 55, .w = 620, .h = 110 };
pub const popup_close = Rect{ .x = 490, .y = 520, .w = 300, .h = 120 };
/// 双按钮弹窗左侧「关闭」按钮（如「从者资料更新！」「羁绊解锁」的 [关闭] | [确认简介]）。
pub const popup_left_close = Rect{ .x = 290, .y = 515, .w = 290, .h = 100 };
/// 战后「是否向提供支援的玩家发送好友申请？」标题第二行、右侧「申请好友」与左侧「结束」拒绝按钮（2026-12-14 实机校准）。
pub const friend_req_title = Rect{ .x = 340, .y = 190, .w = 600, .h = 75 };
pub const friend_req_decline = Rect{ .x = 160, .y = 570, .w = 345, .h = 95 };
pub const friend_req_accept = Rect{ .x = 775, .y = 570, .w = 345, .h = 95 };
/// 奖励/活动弹窗底部居中「关闭」按钮（实测 OCR 位于 y=580..650）。
pub const center_close = Rect{ .x = 540, .y = 580, .w = 200, .h = 70 };
pub const auto_formation = Rect{ .x = 260, .y = 640, .w = 85, .h = 75 };
pub const third_slot = Rect{ .x = 440, .y = 263, .w = 187, .h = 77 };
pub const skip = Rect{ .x = 1143, .y = 24, .w = 80, .h = 35 };
/// 剧情「跳过 ▶」按钮的模板搜索区（94×28，实测正样本左上角固定 (1160,26)，四周留余量）。
pub const skip_search = Rect{ .x = 1148, .y = 16, .w = 118, .h = 48 };
pub const title_wide = Rect{ .x = 900, .y = 0, .w = 380, .h = 95 };
pub const confirm_yes = Rect{ .x = 756, .y = 535, .w = 144, .h = 49 };
/// 专属地图左上角「前往幕间物语」按钮搜索区（含按钮本体 160×66 + 余量）。
pub const return_list = Rect{ .x = 0, .y = 90, .w = 195, .h = 95 };
/// 点击幕间条目后的「该关卡将在战斗前进行编队。是否开始关卡？」确认框按钮区。
pub const start_confirm = Rect{ .x = 680, .y = 500, .w = 300, .h = 120 };
/// 队伍确认页「编制限制：限制对象从者不可作为候补队员出击」弹窗（国服实测）。
pub const restriction_title = Rect{ .x = 540, .y = 70, .w = 250, .h = 55 };
pub const restriction_close = Rect{ .x = 590, .y = 570, .w = 110, .h = 45 };
/// 「自动编成执行确认」弹窗（关掉编制限制后出现），点「自动编成」按钮。
pub const auto_formation_title = Rect{ .x = 500, .y = 70, .w = 290, .h = 50 };
pub const auto_formation_button = Rect{ .x = 830, .y = 575, .w = 190, .h = 45 };
/// 剧情「跳过」置灰等待强制选项展开时，点对白框中心推进一句（对标 MaaFgo `[420,570,340,85]`）。
pub const story_dialogue_box = Rect{ .x = 420, .y = 570, .w = 340, .h = 85 };
/// 通关奖励/解锁结算「请点击游戏界面」横幅与顶部标题（「任务完成 获得报酬」/「从者强化」等）。
pub const tap_hint = Rect{ .x = 350, .y = 580, .w = 580, .h = 120 };
/// 「请点击游戏界面」字芯模板的固定出现区域（实拍命中中心 x=642，y 在 649~674 间变化）；
/// 窄 ROI + 对比度门控排除白屏/公告/地图等以同色块误命中同模板。
pub const tap_hint_search = Rect{ .x = 489, .y = 600, .w = 306, .h = 110 };
/// 底部收紧文字带（宝具/技能强化亮背景横幅避开上方立绘边缘干扰，2026-12-14 实机校准）。
pub const tap_hint_low = Rect{ .x = 440, .y = 635, .w = 400, .h = 85 };
pub const reward_title = Rect{ .x = 120, .y = 45, .w = 1040, .h = 140 };
pub const power_up_title = Rect{ .x = 540, .y = 95, .w = 600, .h = 120 };
pub const power_up_subtitle = Rect{ .x = 520, .y = 210, .w = 620, .h = 55 };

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
    title_buf: [128]u8 = @splat(0),
    title_len: usize = 0,

    pub fn title(self: *const Judgment) []const u8 {
        return self.title_buf[0..self.title_len];
    }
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

/// 小幅滑动端点：逐屏扫描入口时每次只挪约一行，避免整屏滑动跳过目标。
/// 端点同样由识别 ROI 派生，不写死坐标。
pub fn swipeStepEnds(roi: Rect, to_bottom: bool) SwipeEnds {
    const x = roi.x + roi.w - 254;
    const mid = roi.y + @divTrunc(roi.h, 2);
    const span: i32 = 90;
    return if (to_bottom) .{ .x = x, .y_from = mid - span, .y_to = mid + span } else .{ .x = x, .y_from = mid + span, .y_to = mid - span };
}

/// 条目点击点由行矩形派生（源 x950 = row.x+326；远离任务/奖励/底部菜单）。
pub fn tapPoint(r: Rect) struct { x: i32, y: i32 } {
    return .{
        .x = r.x + @min(326, r.w - 5),
        .y = r.y + @min(74, r.h - 5),
    };
}

// ---- OCR 小工具（ocrText 是 rec-only 裁剪识别，返回文本由调用方释放） ----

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

/// rec-only OCR 会把整行 144px 压扁成空串（实测）；分 4 条 36px 窄带识别后拼接，
/// 恢复「前往故事 / 任务进行进度 / AP0 / 锁定文案」等分类证据，同时带回首带关卡标题供跳过记录。
fn rowText(ctx: *const context.Context, c: Candidate, title_buf: *[128]u8, title_len: *usize) ?[]u8 {
    const alloc = ctx.deps.allocator;
    var out = std.Io.Writer.Allocating.init(alloc);
    errdefer out.deinit();
    const w = &out.writer;
    const band: i32 = 36;
    title_len.* = 0;
    var rois: [4]Rect = undefined;
    var roi_n: usize = 0;
    var i: usize = 0;
    while (i < 4) : (i += 1) {
        const y = c.row.y + 16 + @as(i32, @intCast(i)) * band;
        if (y >= c.row.y + c.row.h) break;
        const h = @min(band, c.row.y + c.row.h - y);
        if (h < 12) break;
        rois[roi_n] = .{ .x = row_ocr_dx, .y = y, .w = row_ocr_w, .h = h };
        roi_n += 1;
    }
    if (roi_n == 0) return out.toOwnedSlice() catch null;
    // 4 条窄带一次批 OCR（同宽度自然成组），失败退回逐带。
    var texts: [4]?[]u8 = .{ null, null, null, null };
    if (ctx.ocrTextBatch(rois[0..roi_n])) |batch| {
        for (batch, 0..) |t, k| texts[k] = t;
        alloc.free(batch);
    } else |_| {
        for (rois[0..roi_n], 0..) |roi, k| texts[k] = textOf(ctx, roi);
    }
    defer {
        for (texts[0..roi_n]) |mt| {
            if (mt) |t| {
                if (t.len > 0) alloc.free(t);
            }
        }
    }
    i = 0;
    var wrote_band = false;
    while (i < roi_n) : (i += 1) {
        const t = texts[i] orelse continue;
        if (i == 0) {
            if (compact(alloc, t)) |comp| {
                defer alloc.free(comp);
                const n = @min(comp.len, title_buf.len);
                @memcpy(title_buf[0..n], comp[0..n]);
                title_len.* = n;
            } else |_| {}
        }
        // 保留分带边界：完成判定只看标题带以下，避免标题含「完成」误判已通关。
        if (wrote_band) w.writeAll("｜") catch return null;
        w.writeAll(t) catch return null;
        wrote_band = true;
    }
    return out.toOwnedSlice() catch null;
}

/// 去空白 + 全角 ASCII 归一化 + ASCII 小写（容忍 PP-OCR 对「Interlude」输出全角 `ｌ` 等字形）。
fn compact(alloc: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var i: usize = 0;
    while (i < raw.len) {
        const c = raw[i];
        if (c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 0x0b or c == 0x0c) {
            i += 1;
            continue;
        }
        if (i + 2 < raw.len and c == 0xef) {
            const b1 = raw[i + 1];
            const b2 = raw[i + 2];
            if ((b1 == 0xbc and b2 >= 0x81 and b2 <= 0xbf) or
                (b1 == 0xbd and b2 >= 0x80 and b2 <= 0x9e))
            {
                const cp: u21 = (@as(u21, c & 0x0f) << 12) | (@as(u21, b1 & 0x3f) << 6) | @as(u21, b2 & 0x3f);
                var ascii: u8 = @intCast(cp - 0xfee0);
                if (ascii >= 'A' and ascii <= 'Z') ascii += 32;
                try out.append(alloc, ascii);
                i += 3;
                continue;
            }
        }
        try out.append(alloc, if (c >= 'A' and c <= 'Z') c + 32 else c);
        i += 1;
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
    if (containsAny(s, &.{ "clear", "完成", "クリア", "已通关", "已通过" })) return true;
    var pos: usize = 0;
    while (std.mem.indexOfPos(u8, s, pos, "通关")) |k| {
        const before = s[0..k];
        if (!std.mem.endsWith(u8, before, "未") and
            !std.mem.endsWith(u8, before, "尚") and
            !std.mem.endsWith(u8, before, "不")) return true;
        pos = k + "通关".len;
    }
    return false;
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
    _ = alloc;
    var hist: [256]u32 = @splat(0);
    var total: usize = 0;
    const y_end = @min(bottom, @as(i32, @intCast(img.height)));
    const x_end = @min(header_right, @as(i32, @intCast(img.width)));
    var y = top;
    while (y < y_end) : (y += 1) {
        var x = header_left;
        while (x < x_end) : (x += 1) {
            const p = pixel(img, x, y);
            const v: u8 = @max(p[0], @max(p[1], p[2]));
            hist[v] += 1;
            total += 1;
        }
    }
    if (total == 0) return 0;
    const mid = total / 2;
    var acc: usize = 0;
    for (hist, 0..) |c, bin| {
        acc += c;
        if (acc > mid) return @as(f64, @floatFromInt(bin)) / 255.0;
    }
    return 1.0;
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

/// 单行标题紧框：放在主标题中心带 (row.y + 4, h = 34)，避开下方 "Interlude" 行导致 rec-only 吞字。
pub fn rowTitleBox(c: Candidate) Rect {
    return .{
        .x = @max(0, row_ocr_dx - 15),
        .y = c.row.y + 4,
        .w = row_ocr_w + 25,
        .h = @min(34, @max(12, c.row.h - 4)),
    };
}

/// 行 OCR 分类（源 `scan_entries` 的判定式逐字平移，无 bbox 时用整行文本）。
pub fn classify(ctx: *const context.Context, c: Candidate, map_mode: bool) Judgment {
    const alloc = ctx.deps.allocator;
    var j = Judgment{};
    const raw = rowText(ctx, c, &j.title_buf, &j.title_len) orelse return .{ .uncertain = true };
    defer alloc.free(raw);
    const text = compact(alloc, raw) catch return .{ .uncertain = true };
    defer alloc.free(text);
    if (!map_mode) {
        const clear_score = ctx.matchScore("free_quest/clear", c.row);
        ctx.techLogf("debug", "行OCR y={d} bright={d:.0} clear_score={d:.3}: {s}", .{
            c.row.y, c.brightness, clear_score, text,
        });
    }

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
    // PP-OCR 会把「任务进行度」的「度」识别成「庭」等形近字；接受前缀「任务进行」，
    // 避免可挑战行因单字误识别落 uncertain 触发 fail-closed 停机。
    const progress = containsAny(text, &.{ "任务进行", "任务进度", "クエスト進行度" });
    const locked_text = isLockedText(text);
    const task_evidence = stage or interlude or ap or progress or locked_text;
    const dark = c.brightness < min_brightness;

    // 地图背景棕色候选既无任务标记也无锁定说明时忽略（不计 uncertain）。
    if (map_mode and dark and !task_evidence) return j;
    if (dark and !task_evidence) {
        j.uncertain = true;
        return j;
    }
    if (dark or locked_text) {
        j.locked = true;
        return j;
    }

    // 完成标记只查标题带以下，标题（如「终将完成的故事」）里的「完成」不能算通关。
    var completed = false;
    var bands = std.mem.splitSequence(u8, text, "｜");
    var band_i: usize = 0;
    while (bands.next()) |band_text| : (band_i += 1) {
        if (band_i == 0) continue;
        if (isCompletedText(band_text)) {
            completed = true;
            break;
        }
    }
    if (map_mode) {
        // 完成角标在卡片左下，只查当前行下沿（源 ROI [624, y+100, 200, 75]）。
        const clear_roi = Rect{ .x = row.x, .y = c.row.y + 100, .w = 200, .h = @min(75, @max(1, 720 - c.row.y - 100)) };
        if (ctx.match("free_quest/clear", clear_roi, 0.1).found) completed = true;
    }
    if (completed) {
        ctx.techLogf("info", "跳过已通关幕间条目 y={d}: {s}", .{ c.row.y, text });
        j.completed = true;
        return j;
    }

    const accepted = if (map_mode) (interlude_evidence and ap) else (stage or (ap and (interlude or progress)));
    if (!accepted) {
        j.uncertain = true;
        return j;
    }
    j.accepted = if (map_mode or !stage) .battle else .story;
    // 仅对最终可接条目补扫紧框单行标题，避免对锁定/已完成行增加额外 OCR 开销。
    if (textOf(ctx, rowTitleBox(c))) |title_raw| {
        defer alloc.free(title_raw);
        if (compact(alloc, title_raw)) |comp| {
            defer alloc.free(comp);
            if (comp.len >= 4) {
                const n = @min(comp.len, j.title_buf.len);
                @memcpy(j.title_buf[0..n], comp[0..n]);
                j.title_len = n;
            }
        } else |_| {}
    }
    return j;
}

// ---- 界面判定 ----

pub fn hasGateTab(ctx: *const context.Context) bool {
    // SQDIFF_NORMED：分数越低越像（真匹配约 0.003，误匹配 >=0.1）。
    return ctx.match("chaldea_gate/主界面页签-迦勒底之门", gate_tab, 0.08).found;
}

/// 识别左上角「后退/关闭」按钮（静态 UI 全走模板）：后退按钮模板（关闭页）→
/// 助战页「返回」文字模板 → 详情页「关闭」胶囊模板；阈值拒绝主界面「通知」误匹配（约 0.077）。
pub fn findBack(ctx: *const context.Context) context.MatchHit {
    const hit = ctx.match("后退按钮", back, 0.04);
    if (hit.found) return hit;
    const ret = ctx.match("support/back_text", back, 0.10);
    if (ret.found) return ret;
    const det = ctx.match("enhance/detail_close", back, 0.08);
    if (det.found) return det;
    return hit;
}

pub fn hasBack(ctx: *const context.Context) bool {
    return findBack(ctx).found;
}

/// 战后好友申请弹窗左下「结束」按钮（字芯 mask 模板；ROI 仅在好友弹窗左下）。
pub fn findFriendRequestDecline(ctx: *const context.Context) ?context.MatchHit {
    const hit = ctx.match("popup/friend_end_text", friend_req_decline, 0.10);
    if (hit.found) return hit;
    return null;
}

/// 地图/主界面左上角「管理室」按钮（字芯 mask 模板：正样本 0.000，其余页面 >=0.18）。
pub fn findManageRoom(ctx: *const context.Context) ?context.MatchHit {
    const hit = ctx.match("popup/manage_room_text", terminal_btn, 0.10);
    if (hit.found) return hit;
    return null;
}

/// 活动/公告类弹窗的右上角关闭叉号（cross 模板命中中心，1280×720 坐标）。
/// 仅命中时返回；无命中返回 null，调用方不点击。
pub fn findTopRightClose(ctx: *const context.Context) ?context.MatchHit {
    // 帮助/教程弹窗右上角关闭叉号（实拍 0.002；非弹窗画面 >=0.14）。
    const help_hit = ctx.match("lottery/draw100_help_close_cn", top_close, 0.08);
    if (help_hit.found) return help_hit;
    const hit = ctx.match("cross", top_close, 0.10);
    if (!hit.found) return null;
    return hit;
}

/// 通用弹窗「关闭/退出/取消」按钮（活动弹窗/支援角色不存在/提示等）：模板命中中心，未命中不点。
pub fn findCenterClose(ctx: *const context.Context) ?context.MatchHit {
    const hit = ctx.match("enhance/close_btn", center_close_btn, 0.08);
    if (hit.found) return hit;
    const hit2 = ctx.match("settle/continue_close", center_close_btn, 0.08);
    if (hit2.found) return hit2;
    const wide = Rect{ .x = 290, .y = 480, .w = 700, .h = 200 };
    const hit3 = ctx.match("popup/close_text", wide, 0.15);
    if (hit3.found) return hit3;
    const hit4 = ctx.match("popup/exit_text", wide, 0.10);
    if (hit4.found) return hit4;
    const hit5 = ctx.match("popup/cancel_text2", wide, 0.10);
    if (hit5.found) return hit5;
    return null;
}

/// 教学/说明遮罩右下角「前进」按钮：实拍按钮模板 + 字芯 mask 模板（无 OCR）。
pub fn findTutorialAdvance(ctx: *const context.Context) ?context.MatchHit {
    const hit = ctx.match("tutorial_advance", tutorial_advance_roi, 0.08);
    if (hit.found) return hit;
    const txt = ctx.match("tutorial_advance_text", tutorial_advance_roi, 0.10);
    if (txt.found) return txt;
    return null;
}

/// 迦勒底之门页：标题模板 +（后退按钮或主界面页签）双证据。
/// 标题模板用透明 mask 只匹配文字核心与深色描边，换主界面背景不掉分；不再走 OCR。
pub fn isGatePage(ctx: *const context.Context) bool {
    return ctx.match("chaldea_gate/标题-迦勒底之门", gate_title, 0.08).found and
        (hasBack(ctx) or hasGateTab(ctx));
}

pub fn isInterludeList(ctx: *const context.Context) bool {
    // 左上角「关闭」按钮带菱形图标，rec-only OCR 会读成「《翔」而非「关闭」（实测），
    // 故用「后退按钮」模板 + 标题透明 mask 模板双证据，避开标题 OCR。
    return ctx.match("chaldea_gate/标题-幕间物语", list_title, 0.08).found and hasBack(ctx);
}

/// 专属地图：严格以左上「前往幕间物语」按钮模板命中为唯一证据（不再用行/绿卡宽松判定）。
pub fn isOnMap(ctx: *const context.Context, detect: *const detect_mod.Detect) bool {
    _ = detect;
    return hasReturnToList(ctx);
}

/// 「先发成员不足」等队伍限制弹窗的关闭/取消按钮命中（实拍字芯 mask 模板）。
/// 双按钮变体点左侧「取消」；单按钮变体点居中「关闭」。未命中时不点击。
pub fn findRestrictionClose(ctx: *const context.Context) ?context.MatchHit {
    const btn_row = Rect{ .x = 290, .y = 540, .w = 700, .h = 110 };
    const cancel = ctx.match("popup/cancel_text2", btn_row, 0.10);
    if (cancel.found) return cancel;
    const c1 = ctx.match("popup/close_text", center_close_btn, 0.15);
    if (c1.found) return c1;
    const c2 = ctx.match("enhance/close_btn", center_close_btn, 0.08);
    if (c2.found) return c2;
    const c3 = ctx.match("settle/continue_close", center_close_btn, 0.08);
    if (c3.found) return c3;
    const confirm = ctx.match("popup/confirm_text2", btn_row, 0.10);
    if (confirm.found) return confirm;
    return null;
}

pub fn hasRestriction(ctx: *const context.Context) bool {
    // 静态标题 + 按钮均走 mask 模板（先发成员不足；白芯+暗描边 mask，正样本 0.000，亮底负样本 >=0.136）。
    if (!ctx.match("battle/restriction_members", restriction, 0.08).found) return false;
    return findRestrictionClose(ctx) != null;
}

/// 无编队栏的固定编队确认页（如「双人战」固定 NPC 助战）：
/// OCR 标题/卡片徽标有明确文字证据，或结构上「战斗开始」在场而正常蓝色「变更配置」按钮不可用。
/// 这类关卡没有可写入的编队栏，必须跳过编队写入并沿用当前 NPC 编队直接开战。
pub fn isFixedSupportFormationPage(ctx: *const context.Context) bool {
    // 实机卡位「出击成员固定」徽标模板（透明 mask；双人战 0.000，普通确认页 >=0.089）。
    const fixed_roi = Rect{ .x = 40, .y = 325, .w = 420, .h = 45 };
    if (ctx.match("battle/fixed_badge_members", fixed_roi, 0.06).found) return true;
    // 无编队栏特殊页（双人战/仅限先发/受限队伍确认）没有 1..9 栏号页签：
    // 正常确认页 teamindex 命中约 0.013，特殊页 miss 0.14~0.15。OCR 偶发读空时，
    // 用「战斗开始在场但栏号模板缺失」兜底，避免误入 switchTabVerified 报 TabSwitchFailed。
    const start_roi = Rect{ .x = 1070, .y = 632, .w = 200, .h = 78 };
    if (!ctx.match("battlebegin", start_roi, 0.06).found) return false;
    const tab_roi = Rect{ .x = 452, .y = 34, .w = 376, .h = 28 };
    if (!ctx.match("teamindex", tab_roi, 0.05).found) return true;
    const confirm_roi = Rect{ .x = 160, .y = 640, .w = 125, .h = 75 };
    return !ctx.match("bond_fill/config_change", confirm_roi, 0.15).found;
}

/// 受限关卡的在编队/队伍确认页标记（如「单骑出击」标题、卡位上的「编队限制」徽标、
/// 「双人战/出击成员固定」等无编队栏固定编队页）。
/// 这类关卡不能用常规攻略编队写入（没有编队栏号，开关切栏会失败）。
pub fn hasRestrictedFormationBanner(ctx: *const context.Context) bool {
    const title_roi = Rect{ .x = 500, .y = 18, .w = 440, .h = 125 };
    // 限制说明页（如「请将阿维斯布隆设置为首发队员」）的金/暗标题与卡片「编队限制」
    // 徽标 OCR 实测读空，两侧均以透明 mask 文字模板为主证据（实机 0.006 / 0.000）。
    if (ctx.match("bond_fill/编成限制", title_roi, 0.08).found) return true;
    const badge_roi = Rect{ .x = 40, .y = 310, .w = 200, .h = 80 };
    if (ctx.match("bond_fill/编队限制", badge_roi, 0.08).found) return true;
    return isFixedSupportFormationPage(ctx);
}

/// 队伍确认页「编制限制」弹窗：标题模板 + 关闭按钮模板（均不用 OCR）。
/// 返回关闭按钮实际命中中心（识别驱动点击），并把命中范围约束在实测按钮邻域内，
/// 避免队伍确认页普通元素（卡面/自动编队等）误命中关闭模板后反复点空白处。
pub fn findFormationRestrictionPopupClose(ctx: *const context.Context) ?context.MatchHit {
    if (!ctx.match("bond_fill/编成限制", restriction_title, 0.10).found) return null;
    const close_roi = Rect{ .x = 500, .y = 530, .w = 290, .h = 140 };
    const near = struct {
        rect: Rect,
        fn ok(h: context.MatchHit) bool {
            return h.x >= 565 and h.x <= 725 and h.y >= 545 and h.y <= 640;
        }
    };
    const candidates = [_]struct { name: []const u8, thr: f64 }{
        .{ .name = "popup/close_text", .thr = 0.15 },
        .{ .name = "enhance/close_btn", .thr = 0.08 },
        .{ .name = "settle/continue_close", .thr = 0.08 },
    };
    for (candidates) |c| {
        const h = ctx.match(c.name, close_roi, c.thr);
        if (h.found and near.ok(h)) return h;
    }
    return null;
}

pub fn hasFormationRestrictionPopup(ctx: *const context.Context) bool {
    return findFormationRestrictionPopupClose(ctx) != null;
}

/// 「自动编成执行确认」：右侧「自动编成」按钮模板（静态 UI 不用 OCR 兜底）。
pub fn hasAutoFormationConfirm(ctx: *const context.Context) bool {
    return findAutoFormationConfirmBtn(ctx).hit.found;
}

pub fn hasThirdSlotSelect(ctx: *const context.Context) bool {
    // 空助战位在队伍编制页显示「支援」，部分确认页显示「选择」；均为字芯 mask 模板。
    return ctx.match("formation/support_slot_text", third_slot, 0.10).found or
        ctx.match("battle/slot_select_text", third_slot, 0.08).found;
}

pub fn hasAutoFormation(ctx: *const context.Context) bool {
    return findAutoFormationBtn(ctx).hit.found;
}

/// 队伍确认页左下「自动编队」按钮的搜索区（OCR 对该页失效，只能用模板）。
pub const auto_formation_btn_roi = Rect{ .x = 230, .y = 630, .w = 120, .h = 85 };

/// 模板命中「自动编队」按钮：MatchInfo.hit.x/y 为绝对屏幕坐标的按钮中心。
pub fn findAutoFormationBtn(ctx: *const context.Context) context.MatchInfo {
    return ctx.matchInfo("settle/auto_formation_btn", auto_formation_btn_roi, 0.10);
}

/// 「自动编成执行确认」弹窗的「自动编成」按钮搜索区（OCR 对该弹窗失效）。
/// 国服实测有两种弹窗变体：两按钮版按钮在 y≈530..586，三按钮版下移到 y≈568..630。
pub const auto_formation_confirm_roi = Rect{ .x = 780, .y = 510, .w = 300, .h = 140 };

pub fn findAutoFormationConfirmBtn(ctx: *const context.Context) context.MatchInfo {
    const first = ctx.matchInfo("settle/auto_formation_confirm_btn", auto_formation_confirm_roi, 0.10);
    if (first.hit.found) return first;
    return ctx.matchInfo("settle/auto_formation_confirm_btn2", auto_formation_confirm_roi, 0.10);
}

pub fn hasSupportHeader(ctx: *const context.Context) bool {
    // 负样本（编制/队伍编制页）最低约 0.071，正样本 0.000；取 0.05。
    return ctx.match("support/header_select", title_wide, 0.05).found;
}

fn hasSkipContrast(img: *const vision.RgbaImage, cx: i32, cy: i32) bool {
    // 真实「跳过 ▶」按钮为深灰半透明底 + 白字；纯白过场闪屏（实测 dark=0, bright=1）
    // 会以 0.001 分命中纯白字芯蒙版，必须确认按钮框内同时存在暗底与白字笔划。
    // 实测（94×28）：黑底剧情 dark=0.67/bright=0.25，亮云剧情 dark=0.29/bright=0.55，
    // 菜单/编制头 dark<=0.05/bright>=0.72，纯白加载 dark=0.00/bright=1.00，战斗 dark=0.87/bright=0.02。
    const box = Rect{ .x = cx - 47, .y = cy - 14, .w = 94, .h = 28 };
    const x0 = @max(@as(i32, 0), box.x);
    const y0 = @max(@as(i32, 0), box.y);
    const x1 = @min(@as(i32, @intCast(img.width)), box.x + box.w);
    const y1 = @min(@as(i32, @intCast(img.height)), box.y + box.h);
    if (x0 >= x1 or y0 >= y1) return false;
    var dark: usize = 0;
    var bright: usize = 0;
    var tot: usize = 0;
    var y: i32 = y0;
    while (y < y1) : (y += 1) {
        var x: i32 = x0;
        while (x < x1) : (x += 1) {
            const p = pixel(img, x, y);
            const l = (@as(u32, p[0]) + @as(u32, p[1]) + @as(u32, p[2])) / 3;
            if (l < 130) dark += 1;
            if (l > 185) bright += 1;
            tot += 1;
        }
    }
    if (tot == 0) return false;
    const dr = @as(f64, @floatFromInt(dark)) / @as(f64, @floatFromInt(tot));
    const br = @as(f64, @floatFromInt(bright)) / @as(f64, @floatFromInt(tot));
    return dr >= 0.20 and br >= 0.08 and br <= 0.65;
}

/// 识别剧情右上「跳过 ▶」可用态（白字字芯 mask，94×28，threshold=0.015）：
/// 实测黑底剧情 0.0000、亮云剧情 0.0011、非白屏负样本 ≥0.0397；纯白闪屏由对比度门控拒绝。
pub fn findSkip(ctx: *const context.Context) ?context.MatchHit {
    if (ctx.match("lottery/draw100_help_close_cn", top_close, 0.08).found) return null;
    const hit = ctx.match("battle/跳过文字", skip_search, 0.015);
    if (!hit.found) return null;
    const img = ctx.frame() orelse return null;
    if (!hasSkipContrast(img, hit.x, hit.y)) return null;
    if (hasBack(ctx)) return null;
    if (isInterludeList(ctx) or isGatePage(ctx) or ctx.match("support/header_select", title_wide, 0.05).found) return null;
    return hit;
}

pub fn hasSkip(ctx: *const context.Context) bool {
    return findSkip(ctx) != null;
}

pub fn findConfirmYes(ctx: *const context.Context) ?context.MatchHit {
    const hit = ctx.match("battle/是", confirm_yes, 0.08);
    return if (hit.found) hit else null;
}

pub fn hasConfirmYes(ctx: *const context.Context) bool {
    return findConfirmYes(ctx) != null;
}

/// 关卡中断确认框的「是」按钮（字芯 mask 模板；正样本 0.000，列表/动画/结算页 >=0.27）。
/// 旧整块白胶囊模板会在胜利结算等白按钮画面误命中，故不再用整块矩形。
pub fn findQuestAbortConfirm(ctx: *const context.Context) ?context.MatchHit {
    const hit = ctx.match("settle/quest_abort_yes_text", .{ .x = 700, .y = 500, .w = 300, .h = 100 }, 0.10);
    return if (hit.found) hit else null;
}

pub fn hasQuestAbortConfirm(ctx: *const context.Context) bool {
    return findQuestAbortConfirm(ctx) != null;
}

/// 队伍确认页在场（底部「变更配置」按钮模板；编辑页无此按钮）。
pub fn isFormationConfirmPage(ctx: *const context.Context) bool {
    const confirm_roi = Rect{ .x = 160, .y = 640, .w = 125, .h = 75 };
    return ctx.match("bond_fill/config_change", confirm_roi, 0.06).found;
}

/// 队伍编制（编辑）页右下「决定」按钮：确认页以「变更配置」按钮为准，避免误命中「战斗开始」。
pub fn findFormationEditDecide(ctx: *const context.Context) ?context.MatchHit {
    if (isFormationConfirmPage(ctx)) return null;
    const decide_roi = Rect{ .x = 1070, .y = 620, .w = 200, .h = 95 };
    const hit = ctx.match("bond_fill/formation_confirm", decide_roi, 0.06);
    return if (hit.found) hit else null;
}

/// 右上「跳过」文字与箭头置灰禁用（实测可用白字 luma>200，置灰 max<=140），
/// FGO 在强制剧情选项前/展开中会锁死「跳过」直至推进对话并选中选项。
pub fn isSkipDisabled(ctx: *const context.Context) bool {
    const img = ctx.frame() orelse return false;
    const x1 = @min(@as(i32, @intCast(img.width)), 1248);
    const y1 = @min(@as(i32, @intCast(img.height)), 52);
    var bright: usize = 0;
    var y: i32 = 26;
    while (y < y1) : (y += 2) {
        var x: i32 = 1162;
        while (x < x1) : (x += 2) {
            const p = pixel(img, x, y);
            const l = (@as(u32, p[0]) + @as(u32, p[1]) + @as(u32, p[2])) / 3;
            if (l >= 195) bright += 1;
        }
    }
    return bright <= 5;
}

/// 右下角剧情继续菱形标记 `◇`（实测待点击时 `{1195,640,60,60}` 亮像素约 198，选项展开后为 0）。
pub fn hasStoryContinueMark(ctx: *const context.Context) bool {
    const img = ctx.frame() orelse return false;
    const x1 = @min(@as(i32, @intCast(img.width)), 1255);
    const y1 = @min(@as(i32, @intCast(img.height)), 700);
    var bright: usize = 0;
    var y: i32 = 640;
    while (y < y1) : (y += 2) {
        var x: i32 = 1195;
        while (x < x1) : (x += 2) {
            const p = pixel(img, x, y);
            const l = (@as(u32, p[0]) + @as(u32, p[1]) + @as(u32, p[2])) / 3;
            if (l >= 220) bright += 1;
        }
    }
    return bright >= 15;
}

pub fn hasDialogueBoxText(ctx: *const context.Context) bool {
    const txt = textOf(ctx, .{ .x = 80, .y = 520, .w = 960, .h = 170 }) orelse return false;
    defer ctx.deps.allocator.free(txt);
    return std.mem.trim(u8, txt, " \t\r\n").len >= 2;
}

fn isChoiceBorderRow(img: *const vision.RgbaImage, y: i32) bool {
    if (y < 0 or y >= @as(i32, @intCast(img.height))) return false;
    const x1 = @min(@as(i32, @intCast(img.width)), 1030);
    var hits: usize = 0;
    var tot: usize = 0;
    var x: i32 = 250;
    while (x < x1) : (x += 8) {
        const p = pixel(img, x, y);
        if (p[2] > 130 and @as(i32, p[2]) - @as(i32, p[0]) > 35) hits += 1;
        tot += 1;
    }
    return tot > 0 and hits * 10 >= tot * 6;
}

fn isChoiceDarkRow(img: *const vision.RgbaImage, y: i32) bool {
    if (y < 0 or y >= @as(i32, @intCast(img.height))) return false;
    const x1 = @min(@as(i32, @intCast(img.width)), 1030);
    var dark: usize = 0;
    var tot: usize = 0;
    var x: i32 = 250;
    while (x < x1) : (x += 8) {
        const p = pixel(img, x, y);
        const l = (@as(u32, p[0]) + @as(u32, p[1]) + @as(u32, p[2])) / 3;
        if (l < 45) dark += 1;
        tot += 1;
    }
    return tot > 0 and dark * 10 >= tot * 5;
}

/// 扫描展开的剧情强制选项条（上下蓝色斜边 + 内部暗底 + OCR 有文字），返回首条中心可点矩形。
pub fn findStoryChoiceRect(ctx: *const context.Context) ?Rect {
    const img = ctx.frame() orelse return null;
    var y_top: i32 = 100;
    while (y_top <= 420) : (y_top += 2) {
        if (!isChoiceBorderRow(img, y_top)) continue;
        var y_bot: i32 = y_top + 54;
        const max_bot = @min(@as(i32, 495), y_top + 135);
        var found_bot: ?i32 = null;
        while (y_bot <= max_bot) : (y_bot += 2) {
            if (isChoiceBorderRow(img, y_bot)) {
                found_bot = y_bot;
                break;
            }
        }
        const bot = found_bot orelse continue;
        // 核验内部暗底，排除非选项蓝条干扰。
        const mid = @divTrunc(y_top + bot, 2);
        if (!isChoiceDarkRow(img, y_top + 12) or !isChoiceDarkRow(img, mid) or !isChoiceDarkRow(img, bot - 12)) continue;
        const text_roi = Rect{ .x = 180, .y = y_top, .w = 920, .h = bot - y_top };
        const txt = textOf(ctx, text_roi) orelse continue;
        defer ctx.deps.allocator.free(txt);
        if (std.mem.trim(u8, txt, " \t\r\n").len >= 2) {
            return .{ .x = 240, .y = y_top + 6, .w = 800, .h = bot - y_top - 12 };
        }
    }
    return null;
}

/// 地图左上「前往幕间物语」按钮（透明 mask 模板，IO / 地图判定入口；不再走 OCR）。
pub fn findReturnToList(ctx: *const context.Context) context.MatchHit {
    return ctx.match("chaldea_gate/前往幕间物语", return_list, 0.08);
}

pub fn hasReturnToList(ctx: *const context.Context) bool {
    return findReturnToList(ctx).found;
}

/// 出击拦截弹窗：礼装/从者仓库已满（国服实测 1008/1000 概念礼装）。
pub const inventory_full_roi = Rect{ .x = 120, .y = 110, .w = 1040, .h = 220 };
pub fn hasInventoryFull(ctx: *const context.Context) bool {
    return hasAnyText(ctx, inventory_full_roi, &.{ "概念礼装数已超上限", "从者数已超上限", "无法执行任务出击", "否则无法执行任务" });
}

/// 奖励/强化/解锁全屏横幅底部「请点击游戏界面」：字芯 mask 模板，不再用 OCR。
/// 拆分出来供战斗动画帧低频探测（只查底部提示，不做标题模板）。
pub fn hasTapHintBottom(ctx: *const context.Context) bool {
    const hit = ctx.match("settle/tap_hint_core", tap_hint_search, 0.10);
    if (!hit.found) return false;
    return hasTapHintContrast(ctx, hit.x, hit.y);
}

/// 真提示为青色描边白字（实测暗底 3%~22%、亮字 38%~88%、青像素 45%~69%）；
/// 白屏/纯色公告页命中时暗底≈0 或整块高亮，直接拒绝。
fn hasTapHintContrast(ctx: *const context.Context, cx: i32, cy: i32) bool {
    const img = ctx.frame() orelse return false;
    const box = Rect{ .x = cx - 140, .y = cy - 24, .w = 280, .h = 48 };
    const x0 = @max(@as(i32, 0), box.x);
    const y0 = @max(@as(i32, 0), box.y);
    const x1 = @min(@as(i32, @intCast(img.width)), box.x + box.w);
    const y1 = @min(@as(i32, @intCast(img.height)), box.y + box.h);
    if (x0 >= x1 or y0 >= y1) return false;
    var dark: usize = 0;
    var bright: usize = 0;
    var cyan: usize = 0;
    var tot: usize = 0;
    var y: i32 = y0;
    while (y < y1) : (y += 1) {
        var x: i32 = x0;
        while (x < x1) : (x += 1) {
            const p = pixel(img, x, y);
            const r = @as(u32, p[0]);
            const g = @as(u32, p[1]);
            const b = @as(u32, p[2]);
            const l = (r + g + b) / 3;
            if (l < 110) dark += 1;
            if (l > 180) bright += 1;
            if (b > r + 20 and g > r + 10 and l > 140) cyan += 1;
            tot += 1;
        }
    }
    if (tot == 0) return false;
    const dark_r = @as(f64, @floatFromInt(dark)) / @as(f64, @floatFromInt(tot));
    const bright_r = @as(f64, @floatFromInt(bright)) / @as(f64, @floatFromInt(tot));
    const cyan_r = @as(f64, @floatFromInt(cyan)) / @as(f64, @floatFromInt(tot));
    return dark_r >= 0.008 and bright_r >= 0.20 and bright_r <= 0.95 and cyan_r >= 0.30;
}

/// 奖励/强化/解锁全屏横幅「请点击游戏界面」（底部提示 + 标题字芯模板，双证据，无 OCR）。
/// 标题模板只在静止帧或常规等待循环中走全量路径（战斗动画帧用 hasTapHintBottom）。
pub fn hasTapHint(ctx: *const context.Context) bool {
    // 全屏奖励/强化提示页没有左上角「返回」按钮，也不在幕间列表；编队确认页底部
    // 操作提示文案「请点击想要替换的从者、概念礼装」与 tap_hint_core 字芯模板
    // 同为青色描边「请点击…」会误命中，导致 clearDialogs 连点 (640,640) 30+ 次。
    if (hasBack(ctx) or isInterludeList(ctx)) return false;
    if (ctx.match("battlebegin", .{ .x = 1070, .y = 632, .w = 200, .h = 78 }, 0.05).found) return false;
    if (hasTapHintBottom(ctx)) return true;
    // 战斗界面（含进场动画/遮罩）绝不能用标题兜底：实测 settle/level_up_title 在普通战斗帧
    // 可误命中 0.089（旧阈值 0.10），触发点击 (640,640) 从者 HUD 打开状态弹窗并卡死。
    if (ctx.match("attack", .{ .x = 1155, .y = 635, .w = 55, .h = 47 }, 0.05).found) return false;
    if (ctx.match("battle/menu_btn", .{ .x = 1130, .y = 150, .w = 125, .h = 100 }, 0.12).found) return false;
    const left_roi = Rect{ .x = 150, .y = 40, .w = 450, .h = 150 };
    const right_roi = Rect{ .x = 680, .y = 40, .w = 470, .h = 150 };
    const center_roi = Rect{ .x = 470, .y = 50, .w = 570, .h = 160 };
    // 标题模板实拍正样本 <=0.004（任务完成/获得报酬 0.000，牵绊提升 0.002~0.004）；
    // 非结算负样本最低 0.023（地图天空/公告白底），故收紧到 0.02。
    const title_hit = ctx.match("settle/quest_done_title", left_roi, 0.02).found or
        ctx.match("settle/reward_got_title", right_roi, 0.02).found or
        ctx.match("settle/bond_level_up_title", center_roi, 0.02).found or
        ctx.match("settle/level_up_title", center_roi, 0.02).found;
    return title_hit and !isInterludeList(ctx) and !hasBack(ctx);
}

/// 黑/白过场过渡帧（确认跳过后短暂淡入淡出）。
pub fn isFadeScreen(ctx: *const context.Context) bool {
    const img = ctx.frame() orelse return false;
    const mean = rectMeanLuma(img, 80, 80, 1200, 640, 16, 16);
    return mean < 14.0 or mean > 246.0;
}

/// 过场右下角「加载中..」（静态提示字芯模板，不再用 OCR）。
pub fn isLoading(ctx: *const context.Context) bool {
    return ctx.match("battle/loading_text", .{ .x = 850, .y = 620, .w = 350, .h = 100 }, 0.10).found;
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

// ---- 迦勒底之门滚动位置判定（轨槽滑块亮度 + 列表视口签名） ----

pub const GateSig = struct {
    bands: [12]f64 = @splat(0),
    top_avg: f64 = 0,
    bot_avg: f64 = 0,
};

fn rectMeanLuma(img: *const vision.RgbaImage, x0: i32, y0: i32, x1: i32, y1: i32, step_x: i32, step_y: i32) f64 {
    const cx0 = @max(@as(i32, 0), x0);
    const cy0 = @max(@as(i32, 0), y0);
    const cx1 = @min(@as(i32, @intCast(img.width)), x1);
    const cy1 = @min(@as(i32, @intCast(img.height)), y1);
    if (cx0 >= cx1 or cy0 >= cy1) return 0;
    var sum: f64 = 0;
    var n: usize = 0;
    var y: i32 = cy0;
    while (y < cy1) : (y += step_y) {
        var x: i32 = cx0;
        while (x < cx1) : (x += step_x) {
            const p = pixel(img, x, y);
            sum += @as(f64, @floatFromInt(@as(u32, p[0]) + @as(u32, p[1]) + @as(u32, p[2]))) / 3.0;
            n += 1;
        }
    }
    return if (n == 0) 0 else sum / @as(f64, @floatFromInt(n));
}

/// 右侧列表滚动条是否已到顶（实测轨槽 x=1253..1259, y=105..140：迦门/地图在顶 ~244，幕间列表在顶 ~206，下滚后 80..110）。
pub fn isScrollAtTop(ctx: *const context.Context) bool {
    const img = ctx.frame() orelse return false;
    return rectMeanLuma(img, 1253, 105, 1260, 140, 1, 1) >= 185.0;
}

pub fn isGateAtTop(ctx: *const context.Context) bool {
    return isScrollAtTop(ctx);
}

pub const ScrollThumb = struct {
    x: i32,
    top: i32,
    bottom: i32,
    center: i32,
    at_top: bool,
};

/// 扫描右侧滚动条轨道，找连续高亮段（滑块）。
/// 实测：轨道 x=1253..1259；滑块亮度 206..244，轨槽 80..110。
/// 用「连续段 + 长度下限」过滤单帧亮度误判，同时给出滑块中心供拖动。
pub fn scrollThumb(ctx: *const context.Context) ?ScrollThumb {
    const img = ctx.frame() orelse return null;
    const x0: i32 = 1253;
    const x1: i32 = 1260;
    const y0: i32 = 90;
    const y1: i32 = 660;
    var best_top: i32 = 0;
    var best_bottom: i32 = 0;
    var best_len: i32 = 0;
    var cur_top: i32 = 0;
    var cur_len: i32 = 0;
    var y = y0;
    while (y < y1) : (y += 1) {
        const lum = rectMeanLuma(img, x0, y, x1, y + 1, 1, 1);
        if (lum >= 190.0) {
            if (cur_len == 0) cur_top = y;
            cur_len += 1;
        } else {
            if (cur_len > best_len) {
                best_len = cur_len;
                best_top = cur_top;
                best_bottom = y;
            }
            cur_len = 0;
        }
    }
    if (cur_len > best_len) {
        best_len = cur_len;
        best_top = cur_top;
        best_bottom = y1;
    }
    if (best_len < 20) return null; // 没找到滑块 → 交给内容滑动兜底
    return .{
        .x = x0 + @divTrunc(x1 - x0, 2),
        .top = best_top,
        .bottom = best_bottom,
        .center = @divTrunc(best_top + best_bottom, 2),
        .at_top = best_top <= 110,
    };
}

/// 迦勒底之门滚动条是否已到底（实测轨槽 x=1253..1259, y=560..590 滑块在底约 211..225 / 未在底 128..143）。
pub fn isGateAtBottom(ctx: *const context.Context) bool {
    const img = ctx.frame() orelse return false;
    return rectMeanLuma(img, 1253, 560, 1260, 590, 1, 1) >= 195.0;
}

/// 迦勒底之门右侧列表 12 带亮度签名，辅助确认滑屏是否到达端点或无滚动条。
pub fn gateSignature(ctx: *const context.Context) ?GateSig {
    const img = ctx.frame() orelse return null;
    var sig = GateSig{
        .top_avg = rectMeanLuma(img, 1253, 105, 1260, 140, 1, 1),
        .bot_avg = rectMeanLuma(img, 1253, 560, 1260, 590, 1, 1),
    };
    const band_h = @divTrunc(interlude_tab.h, 12);
    for (0..12) |i| {
        const y0 = interlude_tab.y + @as(i32, @intCast(i)) * band_h;
        sig.bands[i] = rectMeanLuma(img, interlude_tab.x + 80, y0, interlude_tab.x + interlude_tab.w - 40, y0 + band_h, 8, 4);
    }
    return sig;
}

pub fn gateSame(a: GateSig, b: GateSig) bool {
    if (@abs(a.top_avg - b.top_avg) >= 3.0) return false;
    if (@abs(a.bot_avg - b.bot_avg) >= 3.0) return false;
    for (0..a.bands.len) |i| {
        if (@abs(a.bands[i] - b.bands[i]) >= 2.0) return false;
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
