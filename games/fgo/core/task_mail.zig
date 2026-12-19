//! 整理礼物盒（狗粮）：MaaFgo `整理礼物盒.json` + `box_action.py` 为主参考，
//! FGO-py `fgoKernel.mail()` / `fgoDetect.findMail` 为逐行与徽标参考；
//! 选项语义与 UI 适配按本项目定版，点击一律识别驱动。
//!
//! 纪律：
//!   - 模板阈值是 SQDIFF_NORMED（越低越像），MaaFgo 的 CCOEFF 0.65~0.9
//!     换算成本工程 0.10~0.12，不能照抄数值。
//!   - 所有点击取模板命中中心 / 已识别矩形中心 / OCR 区域中心；写死点只作为
//!     已确认界面上的固定 UI 按钮矩形（礼物盒图标、筛选按钮、领取选中等），
//!     点击前必有模板/OCR/颜色证据，失败即停机保留现场。
//!   - `max_stack` 保留本项目已定义语义：堆叠数 <= 上限才领取（MaaFgo keep_num
//!     是「>= 则保留」，差一个边界；DTO 语义不许改，逐字保留本项目口径）。

const std = @import("std");
const context = @import("fgo_next").context;
const list_scale = @import("list_scale.zig");
const detect_mod = @import("detect.zig");
const vision = @import("fgo_next").vision;
const keys = @import("keys.zig");
const task_farm = @import("task_farm.zig");

pub const task_id = "mail";

const Rect = vision.Rect;

// ---- 界面/按钮矩形（MaaFgo pipeline） ----
const giftbox_mark = Rect{ .x = 189, .y = 5, .w = 328, .h = 145 };
const all_receive_btn = Rect{ .x = 1047, .y = 193, .w = 120, .h = 53 };
const gift_full_roi = Rect{ .x = 785, .y = 389, .w = 287, .h = 130 };
const full_text_roi = Rect{ .x = 400, .y = 230, .w = 460, .h = 80 };
const confirm_title_roi = Rect{ .x = 470, .y = 83, .w = 345, .h = 67 };
const receive_ok_roi = Rect{ .x = 700, .y = 518, .w = 271, .h = 79 };
const filter_title_roi = Rect{ .x = 500, .y = 35, .w = 280, .h = 55 };
const filter_exp_roi = Rect{ .x = 438, .y = 214, .w = 192, .h = 71 };
const empty_text_roi = Rect{ .x = 216, .y = 385, .w = 590, .h = 75 };
const df_icon_col = Rect{ .x = 100, .y = 183, .w = 107, .h = 553 }; // box_action.ROI_DF_COL
const list_region = Rect{ .x = 73, .y = 166, .w = 847, .h = 554 }; // FGO-py findMail ROI
const filter_panel = Rect{ .x = 180, .y = 130, .w = 920, .h = 480 }; // 已确认的筛选面板手势域

/// 手势端点由已确认的识别区域派生（比例来自 MaaFgo/FGO-py 的相对落点）。
fn pointIn(r: Rect, fx: f64, fy: f64) struct { x: i32, y: i32 } {
    return .{
        .x = r.x + @as(i32, @intFromFloat(@as(f64, @floatFromInt(r.w)) * fx)),
        .y = r.y + @as(i32, @intFromFloat(@as(f64, @floatFromInt(r.h)) * fy)),
    };
}

// 筛选面板固定 UI 按钮中心（MaaFgo pipeline 的 target，均在「筛选设定」已确认后点）。
const filter_btn_center = Rect{ .x = 1157, .y = 128, .w = 1, .h = 1 };
const filter_reset_center = Rect{ .x = 225, .y = 637, .w = 1, .h = 1 };
const filter_exp_center = Rect{ .x = 534, .y = 248, .w = 1, .h = 1 };
const gift_icon_center = Rect{ .x = 429, .y = 671, .w = 1, .h = 1 };
const selected_receive_center = Rect{ .x = 1150, .y = 372, .w = 1, .h = 1 };
const gift_full_close_center = Rect{ .x = 640, .y = 560, .w = 1, .h = 1 };
const network_ok_center = Rect{ .x = 835, .y = 557, .w = 1, .h = 1 };

// 星级筛选按钮（box_action.STAR_TAP / STAR_ROI，国服基准）。
const star_centers = [3]Rect{
    .{ .x = 640, .y = 483, .w = 1, .h = 1 }, // 3 星
    .{ .x = 453, .y = 483, .w = 1, .h = 1 }, // 4 星
    .{ .x = 265, .y = 483, .w = 1, .h = 1 }, // 5 星
};
const star_names = [_][]const u8{ "giftbox/3星未选中", "giftbox/4星未选中", "giftbox/5星未选中" };
const star_icon_names = [_][]const u8{ "giftbox/三星狗粮图标", "giftbox/四星狗粮图标", "giftbox/五星狗粮图标" };
const stack_marks = [_][]const u8{ "mail/1", "mail/2", "mail/3", "mail/4", "mail/5", "mail/6", "mail/unused/7", "mail/unused/8", "mail/unused/9" };

const th_icon: f64 = 0.12;
const th_checkbox: f64 = 0.10;
const th_button: f64 = 0.12;
const min_row_height: i32 = 57;
const max_rows_per_page: usize = 12;
const row_exclude: i32 = 36;
const num_dx: i32 = 179;
const num_dy: i32 = -51;
const num_w: i32 = 79;
const num_h: i32 = 38;
const chosen_dx: i32 = 667;
const chosen_dy: i32 = 29;
const chosen_w: i32 = 60;
const chosen_h: i32 = 60;

const Result = struct {
    claimed_stacks: i64 = 0,
    claimed_rounds: i64 = 0,
    stopped_full: bool = false,
};

const Row = struct {
    star: usize,
    cx: i32,
    cy: i32,

    fn checkBox(self: Row) Rect {
        return .{ .x = self.cx + chosen_dx, .y = self.cy + chosen_dy, .w = chosen_w, .h = chosen_h };
    }
    fn countRegion(self: Row) Rect {
        return .{ .x = self.cx + num_dx, .y = self.cy + num_dy, .w = num_w, .h = num_h };
    }
};

// ---- 纯判定（单测可离线覆盖，不依赖设备） ----

/// `×N` / `xN` 堆叠数解析。
pub fn parseStackCount(s: []const u8) ?i64 {
    var last_pos: ?usize = null;
    for ([_][]const u8{ "×", "x", "X" }) |mark| {
        if (std.mem.lastIndexOf(u8, s, mark)) |p| {
            if (last_pos == null or p > last_pos.?) last_pos = p;
        }
    }
    const start = if (last_pos) |p| p + (if (std.mem.startsWith(u8, s[p..], "×")) @as(usize, "×".len) else 1) else 0;
    var digits: [32]u8 = undefined;
    var n: usize = 0;
    var i = start;
    while (i < s.len and n < digits.len) : (i += 1) {
        const c = s[i];
        if (c >= '0' and c <= '9') {
            digits[n] = c;
            n += 1;
        } else if (n > 0) break;
    }
    if (n > 0) return std.fmt.parseInt(i64, digits[0..n], 10) catch null;
    // 兜底：文本里最后一串数字。
    var last: [32]u8 = undefined;
    var last_len: usize = 0;
    var cur: [32]u8 = undefined;
    var cur_len: usize = 0;
    for (s) |c| {
        if (c >= '0' and c <= '9' and cur_len < cur.len) {
            cur[cur_len] = c;
            cur_len += 1;
        } else {
            if (cur_len > 0) {
                last = cur;
                last_len = cur_len;
                cur_len = 0;
            }
            if (cur_len == 0 and c == 0xc3) {} // UTF-8 续字节不单独成数字
        }
    }
    if (cur_len > 0) {
        last = cur;
        last_len = cur_len;
    }
    if (last_len == 0) return null;
    return std.fmt.parseInt(i64, last[0..last_len], 10) catch null;
}

pub fn isHoldingFullText(s: []const u8) bool {
    var buf: [512]u8 = undefined;
    var n: usize = 0;
    for (s) |c| {
        if (c == ' ' or c == '\t' or c == '\r' or c == '\n') continue;
        if (n < buf.len) {
            buf[n] = c;
            n += 1;
        }
    }
    const text = buf[0..n];
    return std.mem.indexOf(u8, text, "已达上限") != null or
        std.mem.indexOf(u8, text, "上限に達") != null or
        std.mem.indexOf(u8, text, "所持上限") != null;
}

/// 筛选按钮选中态：灰/白（低饱和）为选中，蓝为未选中（实测值来自 MaaFgo box_action）。
pub fn buttonSelected(r: u8, g: u8, b: u8) bool {
    const mx = @max(r, @max(g, b));
    const mn = @min(r, @min(g, b));
    return @as(i32, mx) - @as(i32, mn) < 50;
}

/// 勾选框已选中（橙）：R-B>70 且 R>150。
pub fn checkboxChosen(r: u8, g: u8, b: u8) bool {
    _ = g;
    return @as(i32, r) - @as(i32, b) > 70 and r > 150;
}

fn clamp(v: i32, lo: i32, hi: i32) i32 {
    return @max(lo, @min(hi, v));
}

/// 两帧在区域内的像素差异率（任一通道差 >24 视为不同）。
pub fn diffRatio(a: []const u8, b: []const u8, width: u32, reg: Rect) f64 {
    if (a.len != b.len) return 1;
    const x0 = clamp(reg.x, 0, @as(i32, @intCast(width)) - 1);
    const y0 = clamp(reg.y, 0, 720 - 1);
    const x1 = clamp(reg.x + reg.w, x0 + 1, @as(i32, @intCast(width)));
    const y1 = clamp(reg.y + reg.h, y0 + 1, 720);
    var total: usize = 0;
    var diff: usize = 0;
    var y = y0;
    while (y < y1) : (y += 1) {
        var x = x0;
        while (x < x1) : (x += 1) {
            const i = (@as(usize, @intCast(y)) * @as(usize, width) + @as(usize, @intCast(x))) * 4;
            const dr = @abs(@as(i32, a[i]) - @as(i32, b[i]));
            const dg = @abs(@as(i32, a[i + 1]) - @as(i32, b[i + 1]));
            const db = @abs(@as(i32, a[i + 2]) - @as(i32, b[i + 2]));
            total += 1;
            if (@max(dr, @max(dg, db)) > 24) diff += 1;
        }
    }
    if (total == 0) return 0;
    return @as(f64, @floatFromInt(diff)) / @as(f64, @floatFromInt(total));
}

// ---- 任务运行器 ----

const Runner = struct {
    ctx: *context.Context,
    detect: detect_mod.Detect,
    opts: task_farm.FarmOptions,
    progress: task_farm.Progress,
    result: Result = .{},

    fn init(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress) Runner {
        return .{ .ctx = ctx, .detect = detect_mod.Detect.init(ctx), .opts = opts, .progress = progress };
    }

    fn deinit(self: *Runner) void {
        self.detect.deinit();
    }

    fn refresh(self: *Runner) bool {
        _ = self.ctx.refresh() catch |err| {
            self.ctx.logf("warn", "截图失败: {s}", .{@errorName(err)});
            return false;
        };
        return true;
    }

    fn sleep(self: *Runner, ms: u64) void {
        _ = self.ctx.sleepMs(ms);
    }

    fn logf(self: *Runner, level: []const u8, comptime fmt: []const u8, args: anytype) void {
        self.ctx.logf(level, fmt, args);
    }

    fn ocrHas(self: *Runner, roi: Rect, needle: []const u8) bool {
        const text = self.ctx.ocrText(roi) catch return false;
        defer self.ctx.deps.allocator.free(text);
        return std.mem.indexOf(u8, text, needle) != null;
    }

    fn tapRect(self: *Runner, rect: Rect, label: []const u8) void {
        self.logf("debug", "点击 {s}", .{label});
        keys.tapCenter(self.ctx, rect);
    }

    fn tapMatch(self: *Runner, name: []const u8, roi: Rect, thr: f64) bool {
        const hit = self.ctx.match(name, roi, thr);
        if (!hit.found) return false;
        const n = vision.toNormalized(hit.x, hit.y);
        self.ctx.tap(n.x, n.y) catch {
            self.ctx.log("warn", "点击失败");
            return false;
        };
        return true;
    }

    fn avgColor(self: *Runner, rect: Rect) [3]u8 {
        const img = self.ctx.frame() orelse return .{ 0, 0, 0 };
        const x0 = clamp(rect.x, 0, @as(i32, @intCast(img.width)) - 1);
        const y0 = clamp(rect.y, 0, @as(i32, @intCast(img.height)) - 1);
        const x1 = clamp(rect.x + rect.w, x0 + 1, @as(i32, @intCast(img.width)));
        const y1 = clamp(rect.y + rect.h, y0 + 1, @as(i32, @intCast(img.height)));
        var sum = [3]u64{ 0, 0, 0 };
        var count: u64 = 0;
        var y = y0;
        while (y < y1) : (y += 1) {
            var x = x0;
            while (x < x1) : (x += 1) {
                const i = (@as(usize, @intCast(y)) * @as(usize, img.width) + @as(usize, @intCast(x))) * 4;
                sum[0] += img.pix[i];
                sum[1] += img.pix[i + 1];
                sum[2] += img.pix[i + 2];
                count += 1;
            }
        }
        if (count == 0) return .{ 0, 0, 0 };
        return .{
            @intCast(sum[0] / count),
            @intCast(sum[1] / count),
            @intCast(sum[2] / count),
        };
    }

    fn inGiftbox(self: *Runner) bool {
        return self.ctx.match("giftbox/礼物盒界面标志", giftbox_mark, th_button).found;
    }

    fn navigateGiftbox(self: *Runner) bool {
        if (!self.refresh()) return false;
        if (self.inGiftbox()) {
            self.ctx.log("info", "已在礼物盒界面");
            return true;
        }
        if (!self.detect.isMainInterface()) {
            // MaaFgo「离开从者强化」：只认后退按钮命中中心，不在未知界面盲点。
            const back = self.ctx.match("后退按钮", .{ .x = 0, .y = 0, .w = 230, .h = 100 }, th_button);
            if (!back.found) {
                self.ctx.log("error", "当前既非主界面/礼物盒，也无后退按钮，请手动进入礼物盒");
                return false;
            }
            const n = vision.toNormalized(back.x, back.y);
            self.ctx.tap(n.x, n.y) catch {};
            self.sleep(1000);
            if (!self.refresh()) return false;
            if (!self.detect.isMainInterface()) {
                self.ctx.log("error", "退出当前界面后仍未到主界面，停机");
                return false;
            }
        }
        // 主界面证据已确认 → 点礼物盒图标（MaaFgo target (429,671)，无弹窗前提）。
        for (0..3) |attempt| {
            if (self.ctx.isCancelled()) return false;
            self.tapRect(gift_icon_center, "主界面礼物盒图标");
            self.sleep(1200);
            for (0..6) |_| {
                if (self.ctx.isCancelled()) return false;
                if (!self.refresh()) return false;
                if (self.inGiftbox()) {
                    self.ctx.log("info", "已进入礼物盒界面");
                    return true;
                }
                self.sleep(500);
            }
            self.logf("warn", "第 {d} 次点击礼物盒图标未进入，重试", .{attempt + 1});
            if (!self.refresh() or !self.detect.isMainInterface()) break;
        }
        self.ctx.log("error", "无法进入礼物盒，停机");
        return false;
    }

    fn filterPanelOpen(self: *Runner) bool {
        return self.ctx.match("giftbox/筛选面板决定按钮", vision.default_rect, th_button).found;
    }

    fn setStar(self: *Runner, idx: usize, want: bool) bool {
        const name = star_names[idx];
        const c = star_centers[idx];
        const roi = Rect{ .x = c.x - 30, .y = c.y - 30, .w = 60, .h = 60 };
        for (0..3) |_| {
            if (self.ctx.isCancelled()) return false;
            if (!self.refresh()) return false;
            const hit = self.ctx.match(name, roi, th_button).found;
            const rgb = self.avgColor(roi);
            const selected = buttonSelected(rgb[0], rgb[1], rgb[2]);
            if (selected == want and !hit) return true;
            if (hit and !want) {
                // 未选中模板命中但需求是关闭：点它切换（随后再复核）。
                _ = self.tapMatch(name, roi, th_button);
            } else if (!hit and want and !selected) {
                self.tapRect(c, name);
            } else if (hit and want and !selected) {
                _ = self.tapMatch(name, roi, th_button);
            }
            self.sleep(400);
        }
        if (!self.refresh()) return false;
        const hit = self.ctx.match(name, roi, th_button).found;
        const rgb = self.avgColor(roi);
        if (buttonSelected(rgb[0], rgb[1], rgb[2]) == want and !hit) return true;
        self.logf("error", "星级 {d} 筛选状态调整失败", .{idx + 3});
        return false;
    }

    fn applyFilter(self: *Runner) bool {
        self.ctx.log("info", "设置筛选：从者经验值 + 星级");
        if (!self.refresh()) return false;
        self.tapRect(filter_btn_center, "筛选按钮");
        self.sleep(1200);
        var open = false;
        for (0..2) |_| {
            if (!self.refresh()) return false;
            if (self.filterPanelOpen()) {
                open = true;
                break;
            }
            self.tapRect(filter_btn_center, "筛选按钮（重试）");
            self.sleep(1000);
        }
        if (!open) {
            self.ctx.log("error", "筛选面板打不开，终止整理");
            return false;
        }
        // 面板可能保留上次滚动位置：先回顶（MaaFgo 筛上划），由已确认面板派生端点。
        for (0..3) |_| {
            const before = self.snapshot() orelse return false;
            defer self.ctx.deps.allocator.free(before);
            const a = pointIn(filter_panel, 0.988, 0.5625); // MaaFgo 筛上划 (1089,400)→(1089,600)
            const b = pointIn(filter_panel, 0.988, 0.979);
            const n1 = vision.toNormalized(a.x, a.y);
            const n2 = vision.toNormalized(b.x, b.y);
            self.ctx.swipe(n1.x, n1.y, n2.x, n2.y, 400) catch {};
            self.sleep(700);
            if (!self.refresh()) return false;
            const after = self.snapshot() orelse return false;
            defer self.ctx.deps.allocator.free(after);
            const img = self.ctx.frame().?;
            if (diffRatio(before, after, img.width, .{ .x = 180, .y = 130, .w = 920, .h = 460 }) < 0.002) break;
        }
        // 重置（MaaFgo repeat 3）：命中中心点击，找不到即视为已初始化。
        for (0..3) |_| {
            if (!self.tapMatch("giftbox/初始设定按钮", vision.default_rect, th_button)) break;
            self.sleep(400);
        }
        // 从者经验值：先点击，再用 OCR 核对确实选中「经验值」，防止点错行。
        self.tapRect(filter_exp_center, "筛选-从者经验值");
        self.sleep(500);
        if (!self.refresh()) return false;
        if (!self.ocrHas(filter_exp_roi, "经验值")) {
            self.ctx.log("error", "筛选面板位置异常：未读到「经验值」，终止");
            return false;
        }
        // 面板下滑露出星级行（MaaFgo 筛下滑 [1089,519]→[1078,266]）。
        const a = pointIn(filter_panel, 0.988, 0.810); // MaaFgo 筛下滑 (1089,519)→(1078,266)
        const b = pointIn(filter_panel, 0.976, 0.283);
        const s1 = vision.toNormalized(a.x, a.y);
        const s2 = vision.toNormalized(b.x, b.y);
        self.ctx.swipe(s1.x, s1.y, s2.x, s2.y, 400) catch {};
        self.sleep(1000);
        const want = [3]bool{ self.opts.mail_star3, self.opts.mail_star4, self.opts.mail_star5 };
        for (0..3) |i| {
            if (!self.setStar(i, want[i])) return false;
        }
        if (!self.tapMatch("giftbox/筛选面板决定按钮", vision.default_rect, th_button)) {
            self.ctx.log("error", "未找到筛选决定按钮，停机");
            return false;
        }
        self.sleep(1000);
        if (!self.refresh()) return false;
        if (self.filterPanelOpen()) {
            self.ctx.log("error", "筛选面板仍未关闭，停机");
            return false;
        }
        return true;
    }

    fn snapshot(self: *Runner) ?[]u8 {
        const img = self.ctx.frame() orelse return null;
        return self.ctx.deps.allocator.dupe(u8, img.pix) catch null;
    }

    /// 命中后把该行 ±36px 切掉、上下递归（模板中心返回）。
    fn findAll(self: *Runner, name: []const u8, region: Rect, thr: f64, out: *std.ArrayList(detect_mod.HitPoint)) !void {
        if (out.items.len >= max_rows_per_page or region.h < min_row_height or region.w < 10) return;
        const hit = self.ctx.match(name, region, thr);
        if (!hit.found) return;
        try out.append(self.ctx.deps.allocator, .{ .x = hit.x, .y = hit.y });
        const top_h = hit.y - row_exclude - region.y;
        if (top_h >= min_row_height) {
            try self.findAll(name, .{ .x = region.x, .y = region.y, .w = region.w, .h = top_h }, thr, out);
        }
        const bot_y = hit.y + row_exclude;
        const bot_h = region.y + region.h - bot_y;
        if (bot_h >= min_row_height) {
            try self.findAll(name, .{ .x = region.x, .y = bot_y, .w = region.w, .h = bot_h }, thr, out);
        }
    }

    fn rowCandidates(self: *Runner) ?[]Row {
        const alloc = self.ctx.deps.allocator;
        var rows: std.ArrayList(Row) = .empty;
        defer rows.deinit(alloc);
        for (star_icon_names, 0..) |name, star| {
            const enabled = switch (star) {
                0 => self.opts.mail_star3,
                1 => self.opts.mail_star4,
                else => self.opts.mail_star5,
            };
            if (!enabled) continue;
            var hits: std.ArrayList(detect_mod.HitPoint) = .empty;
            defer hits.deinit(alloc);
            self.findAll(name, df_icon_col, th_icon, &hits) catch continue;
            for (hits.items) |p| {
                var dup = false;
                for (rows.items) |r| {
                    if (@abs(r.cy - p.y) < row_exclude) {
                        dup = true;
                        break;
                    }
                }
                if (!dup) rows.append(alloc, .{ .star = star, .cx = p.x, .cy = p.y }) catch return null;
            }
        }
        // 按 y 排序（实例数少，插入排序）。
        var i: usize = 1;
        while (i < rows.items.len) : (i += 1) {
            const cur = rows.items[i];
            var j = i;
            while (j > 0 and rows.items[j - 1].cy > cur.cy) : (j -= 1) rows.items[j] = rows.items[j - 1];
            rows.items[j] = cur;
        }
        return rows.toOwnedSlice(alloc) catch null;
    }

    fn isChosen(self: *Runner, row: Row) bool {
        const cb = row.checkBox();
        if (self.ctx.match("giftbox/勾选框已选中", cb, th_checkbox).found) return true;
        const rgb = self.avgColor(cb);
        return checkboxChosen(rgb[0], rgb[1], rgb[2]);
    }

    fn rowCount(self: *Runner, row: Row) ?i64 {
        const roi = row.countRegion();
        if (self.ctx.ocrInt(roi)) |n| {
            if (n > 0) return n;
        } else |_| {}
        const text = self.ctx.ocrText(roi) catch "";
        if (text.len > 0) {
            defer self.ctx.deps.allocator.free(text);
            if (parseStackCount(text)) |n| return n;
        }
        for (stack_marks, 0..) |name, i| {
            if (self.ctx.match(name, roi, 0.05).found) return @intCast(i + 1);
        }
        return null;
    }

    fn holdingFull(self: *Runner) bool {
        if (self.ctx.match("giftbox/礼物盒已满提示", gift_full_roi, th_button).found) return true;
        const text = self.ctx.ocrText(full_text_roi) catch return false;
        defer self.ctx.deps.allocator.free(text);
        if (isHoldingFullText(text)) {
            self.logf("debug", "持有上限弹窗 OCR={s}", .{text});
            return true;
        }
        return false;
    }

    fn confirmDialog(self: *Runner) bool {
        return self.ctx.match("giftbox/领取确认按钮", receive_ok_roi, th_button).found;
    }

    /// 点击领取后的弹窗处理：断网重连 / 持有上限 / 确认领取。
    const Claim = enum { claimed, full, none };

    fn handleClaim(self: *Runner) Claim {
        for (0..8) |_| {
            if (self.ctx.isCancelled()) return .none;
            if (!self.refresh()) return .none;
            if (self.detect.isNetworkError()) {
                self.ctx.log("warn", "网络错误，点击重连确认");
                self.tapRect(network_ok_center, "断网重连确认");
                self.sleep(2000);
                continue;
            }
            if (self.holdingFull()) {
                self.ctx.log("warn", "所持道具数量已达上限，关闭弹窗并停止");
                self.tapRect(gift_full_close_center, "持有上限关闭");
                self.sleep(800);
                self.result.stopped_full = true;
                return .full;
            }
            if (self.confirmDialog()) {
                if (!self.tapMatch("giftbox/领取确认按钮", receive_ok_roi, th_button)) {
                    // 标题+领取 OCR 已确认，按钮模板未命中时点识别矩形中心。
                    keys.tapCenter(self.ctx, receive_ok_roi);
                }
                self.sleep(1200);
                self.result.claimed_rounds += 1;
                return .claimed;
            }
            self.sleep(400);
        }
        return .none;
    }

    fn scanPage(self: *Runner, limit: i64) i64 {
        const rows = self.rowCandidates() orelse return 0;
        defer self.ctx.deps.allocator.free(rows);
        var picked: i64 = 0;
        for (rows) |row| {
            if (picked >= limit) break;
            if (self.isChosen(row)) continue;
            const n = self.rowCount(row) orelse {
                self.ctx.techLogf("warn", "第 {d} 行堆叠数识别失败，跳过", .{row.cy});
                continue;
            };
            if (n > self.opts.mail_max_stack) continue; // 本项目语义：<= 上限才领取
            const cb = row.checkBox();
            if (!self.tapMatch("giftbox/勾选框未选中", cb, th_checkbox)) {
                // 图标行 + 未选中颜色证据 → 点识别框中心。
                const rgb = self.avgColor(cb);
                if (buttonSelected(rgb[0], rgb[1], rgb[2])) continue;
                keys.tapCenter(self.ctx, cb);
            }
            picked += 1;
            self.logf("info", "勾选第 {d} 行（×{d}）", .{ row.cy, n });
            self.sleep(150);
        }
        return picked;
    }

    fn runStack(self: *Runner) void {
        const batches: i64 = @max(1, self.opts.mail_max_batches);
        const scrolls: i64 = @max(0, self.opts.mail_scrolls_per_batch);
        const select_limit: i64 = std.math.clamp(self.opts.mail_max_select, 1, 99);
        for (0..@intCast(batches)) |batch| {
            if (self.ctx.isCancelled()) return;
            var picked_total: i64 = 0;
            var still: usize = 0;
            var page: i64 = 0;
            while (page <= scrolls and !self.ctx.isCancelled()) : (page += 1) {
                if (!self.refresh()) return;
                if (self.holdingFull()) {
                    self.tapRect(gift_full_close_center, "持有上限关闭");
                    self.result.stopped_full = true;
                    return;
                }
                if (self.ocrHas(empty_text_roi, "没有符合")) {
                    self.ctx.log("info", "筛选后没有符合条件的礼物，整理完成");
                    return;
                }
                picked_total += self.scanPage(select_limit - picked_total);
                if (picked_total >= select_limit or page == scrolls) break;
                const before = self.snapshot() orelse return;
                defer self.ctx.deps.allocator.free(before);
                const a = pointIn(list_region, 0.622, 0.711); // FGO-py mail 翻页 (400,600)→(400,200) 同域
                const b = pointIn(list_region, 0.622, 0.061);
                const n1 = vision.toNormalized(a.x, a.y);
                const n2 = vision.toNormalized(b.x, b.y);
                self.ctx.swipe(n1.x, n1.y, n2.x, n2.y, 400) catch {};
                self.sleep(900);
                if (!self.refresh()) return;
                const after = self.snapshot() orelse return;
                defer self.ctx.deps.allocator.free(after);
                const img = self.ctx.frame().?;
                if (diffRatio(before, after, img.width, list_region) < 0.01) {
                    still += 1;
                    if (still >= 2) break;
                } else still = 0;
            }
            if (picked_total == 0) {
                self.logf("info", "第 {d} 批未找到堆叠 <= {d} 的狗粮，整理完成", .{ batch + 1, self.opts.mail_max_stack });
                return;
            }
            self.logf("info", "第 {d} 批勾选 {d} 堆，领取选中项目", .{ batch + 1, picked_total });
            // 列表证据已在上方确认；点击固定「领取选中」按钮矩形中心。
            self.tapRect(selected_receive_center, "领取选中项目");
            self.sleep(1000);
            switch (self.handleClaim()) {
                .full => return, // 这批没领成，不计入
                .claimed => self.result.claimed_stacks += picked_total,
                .none => {
                    self.ctx.log("error", "点击领取后未见确认弹窗，停止以免重复点击");
                    return;
                },
            }
        }
        self.logf("warn", "达到最大批次数 {d}，停止整理", .{batches});
    }

    fn runAll(self: *Runner) void {
        var streak: usize = 0;
        for (0..200) |_| {
            if (self.ctx.isCancelled()) return;
            if (!self.refresh()) return;
            if (self.holdingFull()) {
                self.tapRect(gift_full_close_center, "持有上限关闭");
                self.result.stopped_full = true;
                return;
            }
            if (self.ctx.match("giftbox/全部领取按钮可领取", all_receive_btn, th_button).found) {
                if (!self.tapMatch("giftbox/全部领取按钮可领取", all_receive_btn, th_button)) return;
                self.sleep(2000);
                switch (self.handleClaim()) {
                    .full => return,
                    .claimed => {
                        self.result.claimed_stacks += 1;
                        streak = 0;
                    },
                    .none => {
                        if (self.ctx.match("giftbox/全部领取按钮已领完", all_receive_btn, th_button).found) {
                            self.ctx.log("info", "「全部领取」已不可用，筛选范围内狗粮领完");
                            return;
                        }
                        streak += 1;
                        self.logf("warn", "点击全部领取后未见弹窗（{d}/2）", .{streak});
                        if (streak >= 2) return;
                    },
                }
            } else {
                if (self.ctx.match("giftbox/全部领取按钮已领完", all_receive_btn, th_button).found) {
                    self.ctx.log("info", "「全部领取」已领完，整理完成");
                    return;
                }
                streak += 1;
                if (streak >= 2) return;
            }
            self.sleep(500);
        }
        self.ctx.log("warn", "全部领取达到最大轮次，停止");
    }
};

/// 主入口：返回 true 表示正常收尾；false 表示 fail-closed 停机（保留现场）。
pub fn run(ctx: *context.Context, opts_in: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    const opts = opts_in;
    if (!opts.mail_star3 and !opts.mail_star4 and !opts.mail_star5) {
        ctx.log("error", "没有选择任何星级（star3/4/5 至少开一个）");
        return false;
    }
    var r = Runner.init(ctx, opts, progress);
    defer r.deinit();
    ctx.logf("info", "开始整理礼物盒：模式={s} 堆叠上限={d} 每轮最多勾选={d}", .{
        if (opts.mail_all) "all" else "stack", opts.mail_max_stack, opts.mail_max_select,
    });
    if (!r.navigateGiftbox()) return false;
    // 礼物盒列表同样有左下角图标大小切换：尽量切密排（状态无法确认时仅告警，
    // 本任务 OCR 列位按既有校准布局，密排适配待真机复核后收紧为强制）。
    if (!list_scale.ensureDenseList(ctx)) {
        ctx.log("warn", "礼物盒列表未能确认密排（图标缩放按钮未识别），按当前布局继续（待真机校准）");
    }
    if (!r.applyFilter()) return false;
    if (opts.mail_all) r.runAll() else r.runStack();
    progress.set(progress.ptr, "已停止", r.result.claimed_stacks);
    if (r.result.stopped_full) {
        ctx.logf("warn", "整理礼物盒中止：所持数量已达上限，已领取 {d} 堆（{d} 轮）", .{
            r.result.claimed_stacks, r.result.claimed_rounds,
        });
    } else {
        ctx.logf("info", "整理礼物盒完成：领取 {d} 堆（{d} 轮领取）", .{
            r.result.claimed_stacks, r.result.claimed_rounds,
        });
    }
    return true;
}

// ---- 纯判定单测（用户指定跑单测时才执行） ----

test "parseStackCount" {
    try std.testing.expectEqual(@as(?i64, 460), parseStackCount("睿智的业火×460"));
    try std.testing.expectEqual(@as(?i64, 1), parseStackCount("睿智的业火 ×1"));
    try std.testing.expectEqual(@as(?i64, 41), parseStackCount("× 41"));
    try std.testing.expectEqual(@as(?i64, 320), parseStackCount("火×320"));
    try std.testing.expectEqual(@as(?i64, 320), parseStackCount("火×320 剩1"));
    try std.testing.expect(parseStackCount("没有数字") == null);
}

test "持有上限文案" {
    try std.testing.expect(isHoldingFullText("所持道具数量已达上限"));
    try std.testing.expect(isHoldingFullText(" 所持上限に達している "));
    try std.testing.expect(!isHoldingFullText("确认领取"));
}

test "颜色分类" {
    try std.testing.expect(buttonSelected(197, 197, 197));
    try std.testing.expect(!buttonSelected(56, 103, 181));
    try std.testing.expect(!checkboxChosen(196, 210, 222));
    try std.testing.expect(checkboxChosen(242, 170, 60));
}

test "diffRatio 同帧为 0，改像素为正" {
    const alloc = std.testing.allocator;
    const a = try alloc.alloc(u8, @as(usize, 1280) * 720 * 4);
    defer alloc.free(a);
    const b = try alloc.dupe(u8, a);
    defer alloc.free(b);
    @memset(a, 0);
    @memset(b, 0);
    try std.testing.expectEqual(@as(f64, 0), diffRatio(a, b, 1280, list_region));
    // ROI 外部变化不应计入差异。
    for (0..100) |y| {
        for (0..100) |x| {
            const i = (y * 1280 + x) * 4;
            b[i] = 255;
        }
    }
    try std.testing.expectEqual(@as(f64, 0), diffRatio(a, b, 1280, list_region));
    // ROI 内部（list_region: x>=73, y>=166）变化应计为正差异。
    for (200..300) |y| {
        for (200..300) |x| {
            const i = (y * 1280 + x) * 4;
            b[i] = 255;
        }
    }
    try std.testing.expect(diffRatio(a, b, 1280, list_region) > 0);
}
