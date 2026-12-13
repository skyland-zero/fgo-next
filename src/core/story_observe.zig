//! 剧情推进识别适配层（第一步）：把 core.Context 的模板/OCR 能力转成
//! `story_phase.zig` 需要的观察数据。无状态函数，detect 指针由调用方持有。
//!
//! 纪律：所有点击点来自模板命中中心或已识别矩形中心；本文件只产出 Point，
//! 不直接点击。ROI/阈值为初始稿，**须用 fgo-mcp 真机量分校准**（见
//! docs/story-push-mapnav-plan.md 第 9 节）。参考项目的 CCOEFF 0.8/0.9
//! 阈值不可照搬；这里一律用 SQDIFF_NORMED + 0.05 起步。

const std = @import("std");
const context = @import("context.zig");
const detect_mod = @import("detect.zig");
const vision = @import("../vision.zig");
const phase = @import("story_phase.zig");

const Rect = vision.Rect;
const Allocator = std.mem.Allocator;

// 1920×1080 → 1280×720 换算后的初始 ROI（待真机校准）。
const list_body = Rect{ .x = 600, .y = 95, .w = 640, .h = 470 };
const row_step: i32 = 62;
const row_top_min: i32 = 105;
const row_top_max: i32 = 555;
const title_roi_w: i32 = 560;
const title_roi_h: i32 = 58;
const ap_roi_x: i32 = 742;
const ap_roi_w: i32 = 170;
const progress_roi_w: i32 = 120;
const full = Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 };

fn hasText(ctx: *const context.Context, alloc: Allocator, r: Rect, needles: []const []const u8) bool {
    const text = ctx.ocrText(r) catch return false;
    defer alloc.free(text);
    for (needles) |n| {
        if (std.mem.indexOf(u8, text, n) != null) return true;
    }
    return false;
}

fn parseProgress(ctx: *const context.Context, alloc: Allocator, r: Rect) struct { p: ?u32, t: ?u32 } {
    const text = ctx.ocrText(r) catch return .{ .p = null, .t = null };
    defer alloc.free(text);
    var p: ?u32 = null;
    var t: ?u32 = null;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (!std.ascii.isDigit(text[i])) continue;
        var v: u32 = 0;
        while (i < text.len and std.ascii.isDigit(text[i])) : (i += 1) {
            v = v *% 10 +% (text[i] - '0');
        }
        if (i < text.len and text[i] == '/') {
            p = v;
            i += 1;
            var tv: u32 = 0;
            while (i < text.len and std.ascii.isDigit(text[i])) : (i += 1) {
                tv = tv *% 10 +% (text[i] - '0');
            }
            t = tv;
            break;
        }
    }
    return .{ .p = p, .t = t };
}

/// 扫描当前剧情列表。返回 null 表示未识别到列表（调用方 fail-closed）。
pub fn scanList(ctx: *const context.Context, alloc: Allocator, detect: *const detect_mod.Detect) !?phase.StoryQuestListView {
    if (!hasText(ctx, alloc, .{ .x = 0, .y = 0, .w = 400, .h = 110 }, &.{ "主线物语", "剧情", "物语" }) and
        !hasText(ctx, alloc, list_body, &.{ "AP", "行动力", "报酬" }))
    {
        return null;
    }
    var rows: std.ArrayList(phase.StoryQuestRow) = .empty;
    errdefer rows.deinit(alloc);
    var top = row_top_min;
    while (top <= row_top_max) : (top += row_step) {
        const title_rect = Rect{ .x = list_body.x, .y = top, .w = title_roi_w, .h = title_roi_h };
        const raw = ctx.ocrText(title_rect) catch continue;
        defer alloc.free(raw);
        const title = std.mem.trim(u8, raw, " \t\r\n");
        if (title.len == 0) continue;

        const clear_hit = ctx.match("free_quest/clear", title_rect, 0.1).found;
        const done_word = hasText(ctx, alloc, title_rect, &.{ "完成", "CLEAR", "已获取" });
        const locked = hasText(ctx, alloc, title_rect, &.{ "未开放", "条件未达成", "未解锁" });
        const free = hasText(ctx, alloc, title_rect, &.{ "自由关卡", "Free Quest", "FREE" });

        const ap = ctx.ocrInt(.{ .x = ap_roi_x, .y = top, .w = ap_roi_w, .h = 46 }) catch null;
        const prog = parseProgress(ctx, alloc, .{
            .x = list_body.x + title_roi_w - progress_roi_w,
            .y = top,
            .w = progress_roi_w,
            .h = title_roi_h,
        });

        // 观察层只用 detect 做画面分类，保证调用方传的是有效指针。
        _ = detect;

        const cx = title_rect.x + @divTrunc(title_rect.w, 2);
        const cy = title_rect.y + @divTrunc(title_rect.h, 2);
        const n = vision.toNormalized(cx, cy);
        try rows.append(alloc, .{
            .title = try alloc.dupe(u8, title),
            .ap = if (ap) |a| @intCast(@max(0, a)) else null,
            .progress = prog.p,
            .total = prog.t,
            .cleared = if (clear_hit or done_word) true else if (prog.p != null and prog.t != null and prog.p.? < prog.t.?) false else null,
            .is_free_quest = free,
            .locked = locked,
            .tap = .{ .x = n.x, .y = n.y },
            .row_top = top,
            .evidence = try std.fmt.allocPrint(alloc, "row {d}", .{top}),
        });
    }
    if (rows.items.len == 0) return null;
    return .{
        .rows = try rows.toOwnedSlice(alloc),
        .at_bottom = hasText(ctx, alloc, .{ .x = 0, .y = 600, .w = 1280, .h = 120 }, &.{ "没有", "无任务", "已到底" }),
    };
}

/// 观察当前帧。危险弹窗命中时返回零点击观察（defeat_prompt=true）。
pub fn observe(ctx: *const context.Context, alloc: Allocator, detect: *const detect_mod.Detect) !phase.StoryPhaseObservation {
    var obs = phase.StoryPhaseObservation{ .screen = .unknown };

    // 危险弹窗：最高优先级，命中即零点击返回。
    if (hasText(ctx, alloc, full, &.{ "败北", "续关", "复活", "召唤圣晶石", "使用令咒" })) {
        obs.defeat_prompt = true;
        return obs;
    }
    if (hasText(ctx, alloc, full, &.{ "AP 恢复", "行动力恢复", "体力恢复" })) {
        obs.screen = .ap_recovery;
        return obs;
    }

    if (detect.isChooseFriend()) {
        obs.screen = .support_select;
        return obs;
    }
    if (detect.isBattleFormation()) {
        obs.screen = .team_confirm;
        return obs;
    }
    if (detect.isTurnBegin() or ctx.match("attack", .{ .x = 1155, .y = 635, .w = 55, .h = 47 }, 0.05).found) {
        obs.screen = .attack;
        return obs;
    }

    if (hasText(ctx, alloc, full, &.{ "跳过", "SKIP" })) {
        obs.screen = .interlude_story;
        const skip_hit = ctx.match("story/skip", .{ .x = 1000, .y = 0, .w = 280, .h = 90 }, 0.05);
        if (skip_hit.found) {
            const n = vision.toNormalized(skip_hit.x, skip_hit.y);
            obs.story_skip = .{ .x = n.x, .y = n.y };
        }
        const yes_hit = ctx.match("story/skip_yes", .{ .x = 600, .y = 450, .w = 300, .h = 160 }, 0.05);
        if (yes_hit.found) {
            const n = vision.toNormalized(yes_hit.x, yes_hit.y);
            obs.story_skip_yes = .{ .x = n.x, .y = n.y };
        }
        return obs;
    }

    const start = ctx.match("story/start_confirm", .{ .x = 600, .y = 450, .w = 400, .h = 180 }, 0.05);
    if (start.found) {
        const n = vision.toNormalized(start.x, start.y);
        obs.start_confirm = .{ .x = n.x, .y = n.y };
    }

    if (hasText(ctx, alloc, .{ .x = 300, .y = 80, .w = 700, .h = 560 }, &.{ "通关", "获得", "完成" })) {
        obs.screen = .interlude_completion;
        const cont = ctx.match("story/reward_continue", .{ .x = 400, .y = 500, .w = 500, .h = 180 }, 0.05);
        if (cont.found) {
            const n = vision.toNormalized(cont.x, cont.y);
            obs.completion_tap = .{ .point = .{ .x = n.x, .y = n.y }, .message = "按通关提示继续" };
        }
    }

    if (hasText(ctx, alloc, .{ .x = 0, .y = 0, .w = 400, .h = 110 }, &.{ "主线物语", "剧情", "物语" })) {
        obs.list_visible = true;
        obs.screen = .interlude_list;
    }
    return obs;
}
