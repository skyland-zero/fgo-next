//! 无限池（自动进池 + 抽空重置 + 多箱循环）：MaaFgo `无限池.json` /
//! `lottery_action.py` 完整流程，连抽核心复用 `task_lottery.drawLoop`
//! （其 FGO-py `lottery()` 连续 5 轮无变化停机语义原样保留）。
//!
//! 与 `lottery` 任务的区分：lottery 要求用户手动进池、只抽当前池；
//! infinity-pool 自动从活动报酬进池，奖池抽空后按 MaaFgo 证据重置并继续下一箱。
//! 满盒只停机报告，不自动整理/变卖（由 mail / 后续 infinity-pool 扩展编排）。

const std = @import("std");
const context = @import("fgo_next").context;
const detect_mod = @import("detect.zig");
const vision = @import("fgo_next").vision;
const lottery = @import("task_lottery.zig");
const task_farm = @import("task_farm.zig");

pub const task_id = "infinity-pool";

const Rect = vision.Rect;

const activity_entry = Rect{ .x = 1080, .y = 0, .w = 200, .h = 105 };
const activity_bright = Rect{ .x = 1108, .y = 5, .w = 150, .h = 69 };
const choice_title = Rect{ .x = 395, .y = 30, .w = 490, .h = 68 };
const pool_candidate = Rect{ .x = 358, .y = 103, .w = 562, .h = 468 };
const supply_banner = Rect{ .x = 356, .y = 101, .w = 580, .h = 473 };
const prize_zero = Rect{ .x = 749, .y = 136, .w = 206, .h = 54 };
const reset_button = Rect{ .x = 977, .y = 125, .w = 285, .h = 195 };
const reset_confirm = Rect{ .x = 722, .y = 491, .w = 263, .h = 132 };
const reset_tip = Rect{ .x = 236, .y = 129, .w = 807, .h = 363 };
const common_close = Rect{ .x = 501, .y = 496, .w = 275, .h = 136 };
const list_update_title = Rect{ .x = 492, .y = 148, .w = 303, .h = 85 };
const list_update_close = Rect{ .x = 500, .y = 488, .w = 280, .h = 76 };
const hundred_tutorial = Rect{ .x = 351, .y = 601, .w = 577, .h = 57 };
const tutorial_x = Rect{ .x = 1204, .y = 0, .w = 76, .h = 79 };
const network_ok = Rect{ .x = 835, .y = 557, .w = 1, .h = 1 };

const th: f64 = 0.15;
const bright_level: u8 = 220;
const entry_min_pixels: usize = 65;

fn hasAny(lr: *lottery.Runner, roi: Rect, needles: []const []const u8) bool {
    for (needles) |n| {
        if (lr.ocrHas(roi, n)) return true;
    }
    return false;
}

fn tapRegion(ctx: *context.Context, roi: Rect, label: []const u8) void {
    const c = roi.center();
    const n = vision.toNormalized(c.x, c.y);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, c.x, c.y });
    ctx.tap(n.x, n.y) catch {};
}

fn tapMatch(ctx: *context.Context, name: []const u8, roi: Rect, threshold: f64) bool {
    const hit = ctx.match(name, roi, threshold);
    if (!hit.found) return false;
    const n = vision.toNormalized(hit.x, hit.y);
    ctx.tap(n.x, n.y) catch return false;
    return true;
}

/// 清弹窗：清单更新提示 / 百抽教学 / 断网 / 结果页返回（均需双证据）。
fn clearNotices(ctx: *context.Context, lr: *lottery.Runner) bool {
    if (hasAny(lr, list_update_title, &.{ "清单列表的更新", "清單列表的更新" }) and
        hasAny(lr, list_update_close, &.{ "点击界面关闭", "點擊界面關閉" }))
    {
        tapRegion(ctx, list_update_close, "清单更新提示关闭");
        _ = ctx.sleepMs(220);
        return true;
    }
    if (hasAny(lr, hundred_tutorial, &.{ "100个生成的功能", "100 個生成的功能" }) and
        ctx.match("lottery/draw100_help_close_cn", tutorial_x, th).found)
    {
        if (!tapMatch(ctx, "lottery/draw100_help_close_cn", tutorial_x, th)) return false;
        _ = ctx.sleepMs(220);
        return true;
    }
    if (lr.resultBackVisible()) {
        if (!lr.tapResultBack()) return false;
        _ = ctx.sleepMs(320);
        return true;
    }
    return false; // 无可清弹窗
}

/// 从主界面/活动页进奖池；已在池内直接返回 true。
fn enterPool(ctx: *context.Context, lr: *lottery.Runner, detect: *detect_mod.Detect) bool {
    const start = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds();
    while (!ctx.isCancelled()) {
        if (!lr.refresh()) return false;
        if (lr.inPool()) return true;
        if (lr.boxFull()) {
            ctx.log("warn", "已进入礼物盒满状态，无限池停止");
            return false;
        }
        if (clearNotices(ctx, lr)) continue;
        // 活动报酬入口：OCR 文字 + 前景亮字双证据（MaaFgo And 节点）。
        if (hasAny(lr, activity_entry, &.{ "活动报酬", "活動報酬", "イベント報酬", "交换道具" }) and
            lr.brightCount(activity_bright) >= entry_min_pixels)
        {
            tapRegion(ctx, activity_entry, "活动报酬入口");
            _ = ctx.sleepMs(220);
            continue;
        }
        // 活动奖励选择弹窗：唯一奖池候选（OCR）或最终物资补给横幅（模板）。
        if (hasAny(lr, choice_title, &.{ "活动奖励画面选择", "活動獎勵畫面選擇", "イベント報酬画面選択" })) {
            if (hasAny(lr, pool_candidate, &.{ "无限池", "無限池", "资源生成", "資源生成", "活动抽奖", "活動抽獎", "ボックスガチャ", "ボックス抽選" })) {
                tapRegion(ctx, pool_candidate, "奖池候选横幅");
            } else if (tapMatch(ctx, "lottery/final_supply_banner", supply_banner, th) or
                tapMatch(ctx, "lottery/final_supply_banner_top", supply_banner, th))
            {
                // 命中中心已点
            } else {
                ctx.log("error", "活动奖励选择中未定位到无限池入口，停机");
                return false;
            }
            _ = ctx.sleepMs(280);
            continue;
        }
        if (detect.isMainInterface()) {
            ctx.log("warn", "在主界面但未找到活动报酬入口，请手动打开活动页");
            return false;
        }
        const elapsed = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds() - start;
        if (elapsed > @as(i128, lr.opts.timeout_ms) * 1_000_000) {
            ctx.log("error", "进入无限池超时，停机保留现场");
            return false;
        }
        _ = ctx.sleepMs(180);
    }
    return false;
}

fn prizeRemainingZero(lr: *lottery.Runner) bool {
    const text = lr.ctx.ocrText(prize_zero) catch return false;
    defer lr.ctx.deps.allocator.free(text);
    var digits: usize = 0;
    for (text) |c| {
        if (c >= '0' and c <= '9') digits += 1;
    }
    // 明确读到 0 才算抽空（避免把「10」「20」误判）。
    return digits == 1 and std.mem.indexOfScalar(u8, text, '0') != null;
}

/// 奖池抽空后重置（MaaFgo「奖池已抽空时重置」+「确认重置」+「关闭提示」）。
fn resetBox(ctx: *context.Context, lr: *lottery.Runner) bool {
    if (!lr.refresh()) return false;
    if (!prizeRemainingZero(lr)) {
        ctx.log("warn", "奖池剩余数不是明确的 0，不重置");
        return false;
    }
    if (!hasAny(lr, reset_button, &.{ "重置", "生成清单更新", "更新生成清单", "景品リセット", "プレゼントリセット" })) {
        ctx.log("warn", "未识别到重置按钮，停机");
        return false;
    }
    tapRegion(ctx, reset_button, "重置奖池");
    _ = ctx.sleepMs(250);
    if (!lr.refresh()) return false;
    if (!hasAny(lr, reset_confirm, &.{ "执行", "執行", "実行", "重置", "リセット", "更新" })) {
        ctx.log("error", "重置确认弹窗未出现，停机");
        return false;
    }
    tapRegion(ctx, reset_confirm, "确认重置");
    _ = ctx.sleepMs(360);
    for (0..4) |_| {
        if (!lr.refresh()) return false;
        if (hasAny(lr, reset_tip, &.{ "已重置", "重置完成", "重置成功", "已更新生成", "リセット完了" })) {
            if (hasAny(lr, common_close, &.{ "关闭", "關閉", "确定", "確定", "OK" })) {
                tapRegion(ctx, common_close, "重置完成提示关闭");
            }
            break;
        }
        _ = ctx.sleepMs(160);
    }
    if (!lr.refresh() or !lr.inPool()) {
        ctx.log("error", "重置后未回到奖池页，停机");
        return false;
    }
    if (lr.ticketCount()) |n| {
        if (n <= 0) {
            ctx.log("warn", "重置后抽奖券为 0，无法继续");
            return false;
        }
    } else {
        ctx.log("warn", "重置后读不到抽奖券，停机");
        return false;
    }
    ctx.log("info", "奖池已重置，继续下一箱");
    return true;
}

/// 主入口：true 正常收尾；false fail-closed。
pub fn run(ctx: *context.Context, opts_in: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    const opts = opts_in;
    var lr = lottery.Runner{ .ctx = ctx, .opts = opts, .progress = progress };
    var detect = detect_mod.Detect.init(ctx);
    defer detect.deinit();

    const max_rounds = opts.infinity_max_rounds; // 0=抽空为止
    var rounds: i64 = 0;
    var total_taps: i64 = 0;
    ctx.logf("info", "开始无限池：最多 {d} 箱（0=抽空为止）", .{max_rounds});

    while (!ctx.isCancelled()) {
        if (!enterPool(ctx, &lr, &detect)) return false;
        const got = lottery.drawLoop(ctx, opts, progress);
        total_taps += got.taps;
        switch (got.outcome) {
            .exhausted => {
                if (!prizeRemainingZero(&lr)) {
                    ctx.log("info", "抽奖券不足，无限池结束");
                    break;
                }
                rounds += 1;
                if (max_rounds > 0 and rounds >= max_rounds) {
                    ctx.log("info", "达到箱数上限，无限池结束");
                    break;
                }
                if (!resetBox(ctx, &lr)) {
                    ctx.log("error", "奖池已抽空但未能重置，停机保留现场");
                    return false;
                }
                continue;
            },
            .full => {
                ctx.log("warn", "礼物盒已满，无限池停机（可先运行整理礼物盒）");
                break;
            },
            .stopped, .cancelled => break,
            .failed => {
                ctx.log("error", "连抽失败（未知界面/无变化），停机保留现场");
                return false;
            },
        }
    }
    progress.set(progress.ptr, "已停止", total_taps);
    ctx.logf("info", "无限池结束（抽取 {d} 次，重置 {d} 箱）", .{ total_taps, rounds });
    return true;
}

test "infinity-pool 选项默认值" {
    const opts = task_farm.FarmOptions{};
    try std.testing.expectEqual(@as(i64, 0), opts.infinity_max_rounds);
}
