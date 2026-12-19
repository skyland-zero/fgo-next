//! 搓丸子 / 无限池连抽（Phase 4）：MaaFgo `无限池.json` + `lottery_action.py`
//! 为识别与停机权威，FGO-py `fgoKernel.lottery()` 为「抽到剩余数不再变化」的语义权威。
//! 点击必须识别驱动，不使用写死键位。
//!
//! 入口约定：用户已手动进入活动奖池页面（与任务描述一致）；本任务不导航。
//! fail-closed：未知界面/读不到票数/点击后无变化（连续 5 轮）即停机保留现场。

const std = @import("std");
const context = @import("fgo_next").context;
const vision = @import("fgo_next").vision;
const task_farm = @import("task_farm.zig");

pub const task_id = "lottery";

const Rect = vision.Rect;

const detail_roi = Rect{ .x = 234, .y = 607, .w = 365, .h = 113 };
const remain_label_roi = Rect{ .x = 545, .y = 116, .w = 300, .h = 80 };
const ticket_roi = Rect{ .x = 983, .y = 51, .w = 110, .h = 27 };
const single_roi = Rect{ .x = 63, .y = 397, .w = 211, .h = 130 };
const ten_roi = Rect{ .x = 322, .y = 394, .w = 224, .h = 126 };
const hundred_roi = Rect{ .x = 299, .y = 386, .w = 258, .h = 134 };
const single_bright = Rect{ .x = 65, .y = 418, .w = 190, .h = 87 };
const batch_bright = Rect{ .x = 327, .y = 419, .w = 218, .h = 87 };
const result_back_roi = Rect{ .x = 12, .y = 4, .w = 165, .h = 80 };
const result_back_bright = Rect{ .x = 18, .y = 8, .w = 153, .h = 64 };
const box_full_roi = Rect{ .x = 730, .y = 508, .w = 320, .h = 92 };

// MaaFgo CCOEFF 0.86~0.9 → 本工程 SQDIFF 0.15；ColorMatch 亮字阈值原样平移。
const th_template: f64 = 0.15;
const bright_level: u8 = 218;
const single_min_pixels: usize = 180;
const batch_min_pixels: usize = 190;
const back_min_pixels: usize = 1500;

const Draw = enum { one, ten, hundred };

const WaitResult = enum { decreased, result, full, timeout, cancelled };

fn nowMs(ctx: *const context.Context) i64 {
    const ns = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds();
    return @intCast(@divTrunc(ns, 1_000_000));
}

fn expired(ctx: *const context.Context, timeout_ms: i64, start_ms: i64) bool {
    if (timeout_ms <= 0) return false;
    return nowMs(ctx) - start_ms > timeout_ms;
}

pub const Runner = struct {
    ctx: *context.Context,
    opts: task_farm.FarmOptions,
    progress: task_farm.Progress,

    pub fn refresh(self: *Runner) bool {
        _ = self.ctx.refresh() catch |err| {
            self.ctx.logf("warn", "截图失败: {s}", .{@errorName(err)});
            return false;
        };
        return true;
    }

    pub fn ocrHas(self: *Runner, roi: Rect, needle: []const u8) bool {
        const text = self.ctx.ocrText(roi) catch return false;
        defer self.ctx.deps.allocator.free(text);
        return std.mem.indexOf(u8, text, needle) != null;
    }

    /// 区域内亮字像素数（MaaFgo ColorMatch lower=[218,218,218]）。
    pub fn brightCount(self: *Runner, roi: Rect) usize {
        const img = self.ctx.frame() orelse return 0;
        const x0 = @max(0, roi.x);
        const y0 = @max(0, roi.y);
        const x1 = @min(@as(i32, @intCast(img.width)), roi.x + roi.w);
        const y1 = @min(@as(i32, @intCast(img.height)), roi.y + roi.h);
        var count: usize = 0;
        var y = y0;
        while (y < y1) : (y += 1) {
            var x = x0;
            while (x < x1) : (x += 1) {
                const i = (@as(usize, @intCast(y)) * @as(usize, img.width) + @as(usize, @intCast(x))) * 4;
                if (img.pix[i] >= bright_level and img.pix[i + 1] >= bright_level and img.pix[i + 2] >= bright_level) count += 1;
            }
        }
        return count;
    }

    /// 奖池主页：抽奖详情模板/OCR + 剩余数量标签（MaaFgo 双证据）。
    pub fn inPool(self: *Runner) bool {
        const detail = self.ctx.match("lottery/lottery_details_cn", detail_roi, th_template).found or
            self.ocrHas(detail_roi, "抽奖详情") or self.ocrHas(detail_roi, "抽選詳細");
        if (!detail) return false;
        return self.ocrHas(remain_label_roi, "剩余生成数") or
            self.ocrHas(remain_label_roi, "剩余奖品") or
            self.ocrHas(remain_label_roi, "剩余礼物") or
            self.ocrHas(remain_label_roi, "景品残り") or
            self.ocrHas(remain_label_roi, "残り");
    }

    pub fn ticketCount(self: *Runner) ?i64 {
        if (self.ctx.ocrInt(ticket_roi)) |n| {
            if (n >= 0) return n;
        } else |_| {}
        const text = self.ctx.ocrText(ticket_roi) catch return null;
        defer self.ctx.deps.allocator.free(text);
        var digits: [16]u8 = undefined;
        var n: usize = 0;
        for (text) |c| {
            if (c == ',' or c == 0xef) continue; // 半角/全角逗号首字节
            if ((c >= '0' and c <= '9') and n < digits.len) {
                digits[n] = c;
                n += 1;
            }
        }
        if (n == 0) return null;
        return std.fmt.parseInt(i64, digits[0..n], 10) catch null;
    }

    pub fn boxFull(self: *Runner) bool {
        return self.ocrHas(box_full_roi, "移动至礼物盒") or
            self.ocrHas(box_full_roi, "移動至禮物盒") or
            self.ocrHas(box_full_roi, "前往礼物盒") or
            self.ocrHas(box_full_roi, "プレゼントボックス");
    }

    pub fn resultBackVisible(self: *Runner) bool {
        if (!self.ctx.match("lottery/result_return_cn", result_back_roi, th_template).found) return false;
        return self.brightCount(result_back_bright) >= back_min_pixels;
    }

    fn pickDraw(self: *Runner) ?Draw {
        if (self.ctx.match("lottery/draw100_ch", hundred_roi, th_template).found and
            self.brightCount(batch_bright) >= batch_min_pixels) return .hundred;
        if (self.ctx.match("lottery/draw_ten_cn", ten_roi, th_template).found and
            self.brightCount(batch_bright) >= batch_min_pixels) return .ten;
        if (self.ctx.match("lottery/draw_one_cn", single_roi, th_template).found and
            self.brightCount(single_bright) >= single_min_pixels) return .one;
        return null;
    }

    fn tapDraw(self: *Runner, kind: Draw) bool {
        const info: struct { name: []const u8, roi: Rect } = switch (kind) {
            .one => .{ .name = "lottery/draw_one_cn", .roi = single_roi },
            .ten => .{ .name = "lottery/draw_ten_cn", .roi = ten_roi },
            .hundred => .{ .name = "lottery/draw100_ch", .roi = hundred_roi },
        };
        const hit = self.ctx.match(info.name, info.roi, th_template);
        if (!hit.found) return false;
        const n = vision.toNormalized(hit.x, hit.y);
        self.ctx.tap(n.x, n.y) catch {
            self.ctx.log("warn", "抽奖按钮点击失败");
            return false;
        };
        self.ctx.techLogf("info", "点击抽取按钮 {s} ({d},{d})", .{ info.name, hit.x, hit.y });
        return true;
    }

    pub fn tapResultBack(self: *Runner) bool {
        const hit = self.ctx.match("lottery/result_return_cn", result_back_roi, th_template);
        if (!hit.found) return false;
        const n = vision.toNormalized(hit.x, hit.y);
        self.ctx.tap(n.x, n.y) catch return false;
        self.ctx.techLogf("info", "点击结果页返回 ({d},{d})", .{ hit.x, hit.y });
        return true;
    }

    /// 抽取后等待：票数减少 / 结果页 / 满盒 / 超时（MaaFgo `_draw_confirmed` 简化）。
    fn waitChange(self: *Runner, before: i64) WaitResult {
        const ctx = self.ctx;
        const start = nowMs(ctx);
        while (!ctx.isCancelled()) {
            if (expired(ctx, self.opts.timeout_ms, start)) return .timeout;
            if (!self.refresh()) {
                _ = ctx.sleepMs(100);
                continue;
            }
            if (self.boxFull()) return .full;
            if (self.resultBackVisible()) return .result;
            if (self.inPool()) {
                if (self.ticketCount()) |n| {
                    if (n < before) return .decreased;
                }
            }
            _ = ctx.sleepMs(110);
            if (expired(ctx, self.opts.timeout_ms, start)) return .timeout;
        }
        return .cancelled;
    }

    fn recoverResult(self: *Runner) bool {
        const ctx = self.ctx;
        const start = nowMs(ctx);
        for (0..3) |_| {
            if (!self.refresh()) return false;
            if (self.inPool()) return true;
            if (self.boxFull()) return true;
            if (self.resultBackVisible()) {
                if (!self.tapResultBack()) return false;
            }
            _ = ctx.sleepMs(240);
            if (expired(ctx, self.opts.timeout_ms, start)) return false;
        }
        return false;
    }
};

pub const DrawOutcome = enum { exhausted, full, stopped, cancelled, failed };

pub const DrawResult = struct {
    outcome: DrawOutcome = .stopped,
    taps: i64 = 0,
};

/// 在**已确认的奖池页**连续抽取（infinity-pool 复用此核心；不负责进池/重置）。
pub fn drawLoop(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress) DrawResult {
    var r = Runner{ .ctx = ctx, .opts = opts, .progress = progress };
    const cap: i64 = @max(1, opts.lottery_max_taps);
    var taps: i64 = 0;
    var unchanged: usize = 0; // FGO-py `lottery()` 的 5 次无变化收口
    ctx.logf("info", "开始连抽：点击上限 {d}", .{cap});
    while (!ctx.isCancelled() and taps < cap and unchanged < 5) {
        if (!r.refresh()) return .{ .outcome = .failed, .taps = taps };
        if (r.boxFull()) {
            ctx.log("warn", "礼物盒已满，停机（请先整理礼物盒）");
            return .{ .outcome = .full, .taps = taps };
        }
        if (r.resultBackVisible()) {
            if (!r.tapResultBack()) return .{ .outcome = .failed, .taps = taps };
            _ = ctx.sleepMs(320);
            if (!r.recoverResult()) {
                ctx.log("error", "抽取结果页未能返回奖池，停机保留现场");
                return .{ .outcome = .failed, .taps = taps };
            }
            continue;
        }
        if (!r.inPool()) {
            // 结算演出/公告等中间态：有界等待，不盲点。
            _ = ctx.sleepMs(220);
            if (!r.recoverResult()) {
                ctx.log("error", "奖池页面暂不可操作，停机保留现场");
                return .{ .outcome = .failed, .taps = taps };
            }
            continue;
        }
        const before = r.ticketCount() orelse {
            unchanged += 1;
            ctx.logf("warn", "抽奖券读数失败（{d}/5）", .{unchanged});
            _ = ctx.sleepMs(200);
            continue;
        };
        if (before <= 1) {
            ctx.logf("info", "剩余抽奖券 {d} 个，不足一次抽取，结束", .{before});
            return .{ .outcome = .exhausted, .taps = taps };
        }
        const kind = r.pickDraw() orelse {
            unchanged += 1;
            ctx.logf("warn", "未识别到可用抽取按钮（{d}/5）", .{unchanged});
            _ = ctx.sleepMs(200);
            continue;
        };
        if (!r.tapDraw(kind)) {
            unchanged += 1;
            _ = ctx.sleepMs(200);
            continue;
        }
        taps += 1;
        progress.set(progress.ptr, "抽奖进行中", taps);
        switch (r.waitChange(before)) {
            .decreased => unchanged = 0,
            .result => {
                if (!r.recoverResult()) {
                    ctx.log("error", "结果页未能返回奖池，停机");
                    return .{ .outcome = .failed, .taps = taps };
                }
            },
            .full => {
                ctx.log("warn", "礼物盒已满，停机");
                return .{ .outcome = .full, .taps = taps };
            },
            .timeout => {
                unchanged += 1;
                ctx.logf("warn", "抽取后票数未变化（{d}/5）", .{unchanged});
            },
            .cancelled => return .{ .outcome = .cancelled, .taps = taps },
        }
    }
    return .{ .outcome = if (ctx.isCancelled()) .cancelled else .stopped, .taps = taps };
}

/// 主入口（lottery：手动进池后连抽）：返回 true 正常收尾；false fail-closed。
pub fn run(ctx: *context.Context, opts_in: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    var probe = Runner{ .ctx = ctx, .opts = opts_in, .progress = progress };
    if (!probe.refresh()) return false;
    if (!probe.inPool()) {
        ctx.log("error", "当前不是无限池奖池页面，请先手动进入奖池后重试");
        return false;
    }
    const got = drawLoop(ctx, opts_in, progress);
    progress.set(progress.ptr, "已停止", got.taps);
    if (probe.ticketCount()) |left| {
        ctx.logf("info", "搓丸子结束（点击 {d} 次，剩余抽奖券 {d}）", .{ got.taps, left });
    } else {
        ctx.logf("info", "搓丸子结束（点击 {d} 次）", .{got.taps});
    }
    return got.outcome != .failed;
}

// ---- 纯判定单测（用户指定跑单测时才执行） ----

test "lottery 选项与停机阈值" {
    const opts = task_farm.FarmOptions{};
    try std.testing.expectEqual(@as(i64, 20000), opts.lottery_max_taps);
}
