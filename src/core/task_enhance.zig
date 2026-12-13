//! 强化类三任务（Phase 4，2026-12-13）：
//!   enhance      — 强化从者（喂狗粮 + 突破），MaaFgo `强化从者.json` +
//!                  `servant_up_action.py` 的状态机语义
//!   skill-up     — 从者技能升级（3 技能），MaaFgo `自动升级技能.json`
//!   append-skill — 追加技能升级（5 技能 + 解放分支），MaaFgo `自动升级追加技能.json`
//!
//! 纪律：MaaFgo 的判定/流程语义照搬，但其硬编码 Click 坐标不移植；点击取
//! 模板命中中心或已识别 ROI 的派生点（派生偏移见 SKILL_* 常量注释）。
//! 所有消耗性动作都有轮次上限 + 素材不足/等级已满/全部完成停机证据，
//! 未知界面即 fail-closed，不盲点。

const std = @import("std");
const context = @import("context.zig");
const vision = @import("../vision.zig");
const tables = @import("../tables.zig");
const task_farm = @import("task_farm.zig");

pub const Mode = enum { enhance, skill_up, append_skill };
pub const task_ids = [_][]const u8{ "enhance", "skill-up", "append-skill" };

const Rect = vision.Rect;
const th: f64 = 0.14;
const face_th: f64 = 0.22; // 旧工程校准的 SQDIFF 阈值（MaaFgo CCOEFF 0.55 不做换算）

const menu_roi = Rect{ .x = 1089, .y = 599, .w = 191, .h = 86 };
const list_roi = Rect{ .x = 70, .y = 165, .w = 1160, .h = 530 };
const enhance_mark_roi = Rect{ .x = 77, .y = 293, .w = 240, .h = 216 };
const level_roi = Rect{ .x = 396, .y = 450, .w = 200, .h = 47 };
const level_number_roi = Rect{ .x = 442, .y = 451, .w = 152, .h = 46 };
const slot_roi = Rect{ .x = 394, .y = 194, .w = 80, .h = 84 };
const result_touch_roi = Rect{ .x = 390, .y = 640, .w = 525, .h = 65 };
const full = Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 };

/// 技能等级 OCR ROI（MaaFgo `自动升级技能.json` 的 `等级识别{n}-2`）。
const skill_level_rois = [3]Rect{
    .{ .x = 535, .y = 291, .w = 138, .h = 34 },
    .{ .x = 822, .y = 293, .w = 135, .h = 30 },
    .{ .x = 1113, .y = 294, .w = 142, .h = 30 },
};
/// 从等级 ROI 中心推回技能头像中心的偏移（MaaFgo Click target 中心 - 本 ROI 中心）。
const skill_click_offsets = [3][2]i32{ .{ -130, -50 }, .{ -125, -48 }, .{ -142, -50 } };

const append_level_rois = [5]Rect{
    .{ .x = 453, .y = 293, .w = 75, .h = 21 },
    .{ .x = 646, .y = 292, .w = 58, .h = 22 },
    .{ .x = 826, .y = 293, .w = 56, .h = 21 },
    .{ .x = 999, .y = 293, .w = 60, .h = 20 },
    .{ .x = 1178, .y = 294, .w = 59, .h = 20 },
};
const append_click_offsets = [5][2]i32{
    .{ -17, -45 }, .{ -29, -42 }, .{ -29, -44 }, .{ -26, -39 }, .{ -20, -40 },
};

const StopReason = enum { none, reached, material_short, level_full, all_done, no_dogfood, stopped, failed };

fn hit(ctx: *context.Context, name: []const u8, roi: Rect) bool {
    return ctx.match(name, roi, th).found;
}

fn tapHit(ctx: *context.Context, name: []const u8, roi: Rect, label: []const u8) bool {
    const h = ctx.match(name, roi, th);
    if (!h.found) return false;
    const n = vision.toNormalized(h.x, h.y);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, h.x, h.y });
    ctx.tap(n.x, n.y) catch return false;
    return true;
}

fn tapRect(ctx: *context.Context, r: Rect, label: []const u8) void {
    const c = r.center();
    const n = vision.toNormalized(c.x, c.y);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, c.x, c.y });
    ctx.tap(n.x, n.y) catch {};
}

fn tapDerived(ctx: *context.Context, r: Rect, dx: i32, dy: i32, label: []const u8) void {
    const c = r.center();
    const n = vision.toNormalized(c.x + dx, c.y + dy);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, c.x + dx, c.y + dy });
    ctx.tap(n.x, n.y) catch {};
}

fn refreshOk(ctx: *context.Context) bool {
    _ = ctx.refresh() catch return false;
    return true;
}

fn ocrLevel(ctx: *context.Context, roi: Rect) ?i64 {
    const v = ctx.ocrInt(roi) catch return null;
    if (v < 1 or v > 120) return null;
    return v;
}

fn anyHit(ctx: *context.Context, names: []const []const u8) bool {
    for (names) |n| {
        if (hit(ctx, n, full)) return true;
    }
    return false;
}

/// 模板与实际头像尺寸不一致时先缩放到目标尺寸再单点匹配（返回命中中心）。
const Point = struct { x: i32, y: i32 };

fn matchResized(ctx: *context.Context, name: []const u8, w: u32, h: u32, roi: Rect, threshold: f64) ?Point {
    const alloc = ctx.deps.allocator;
    var img = ctx.templateImage(name) catch return null;
    defer img.deinit(alloc);
    var small = vision.resize(alloc, &img, w, h) catch return null;
    defer small.deinit(alloc);
    var t = vision.makeTemplate(alloc, &small, name) catch return null;
    defer {
        alloc.free(t.rgb);
        alloc.free(t.mask);
    }
    const c = vision.findCenter(ctx.frame() orelse return null, &t, roi, threshold) orelse return null;
    return .{ .x = c.x, .y = c.y };
}

fn onEnhancePage(ctx: *context.Context) bool {
    return hit(ctx, "enhance/interface_mark", enhance_mark_roi) or hit(ctx, "enhance/interface_judge", full);
}

/// 从主界面导航到从者强化界面（MaaFgo `强化从者-导航到强化界面`）。
fn navigateToEnhance(ctx: *context.Context) bool {
    const deadline_ms: i64 = 20_000;
    const start = std.Io.Timestamp.now(ctx.deps.io, .awake).toMilliseconds();
    while (!ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        if (onEnhancePage(ctx)) return true;
        if (tapHit(ctx, "inventory/menu", menu_roi, "打开 MENU")) {
            _ = ctx.sleepMs(800);
            continue;
        }
        if (tapHit(ctx, "enhance/servant_up_bar", full, "从者强化条")) {
            _ = ctx.sleepMs(1200);
            continue;
        }
        const now = std.Io.Timestamp.now(ctx.deps.io, .awake).toMilliseconds();
        if (now - start > deadline_ms) {
            ctx.log("error", "未能进入从者强化界面，停机保留现场");
            return false;
        }
        _ = ctx.sleepMs(500);
    }
    return false;
}

/// 在强化从者列表里按头像模板定位目标从者（找不到则有界翻页）。
fn selectServant(ctx: *context.Context, catalog: []const tables.ServantListRow, id: []const u8) bool {
    const row = tables.findServantListById(catalog, id) orelse {
        ctx.logf("error", "图鉴表中没有从者 id {s}，停机", .{id});
        return false;
    };
    var images = std.mem.splitScalar(u8, row.images_raw, ',');
    while (images.next()) |stem| {
        if (stem.len == 0) continue;
        const name = std.fmt.allocPrint(ctx.deps.allocator, "servant_face/{s}", .{stem}) catch continue;
        defer ctx.deps.allocator.free(name);
        var round: usize = 0;
        while (round < 80 and !ctx.isCancelled()) : (round += 1) {
            if (!refreshOk(ctx)) return false;
            if (matchResized(ctx, name, 118, 118, list_roi, face_th)) |c| {
                tapDerived(ctx, .{ .x = c.x, .y = c.y, .w = 1, .h = 1 }, 0, 0, "选中目标从者");
                _ = ctx.sleepMs(1200);
                if (!refreshOk(ctx)) return false;
                if (ocrLevel(ctx, level_number_roi) != null or hit(ctx, "enhance/complete_mark", full)) {
                    ctx.logf("info", "已选中目标从者 {s}（模板 {s}）", .{ row.name, stem });
                    return true;
                }
            }
            const s = vision.toNormalized(600, 560);
            const e = vision.toNormalized(600, 200);
            ctx.swipe(s.x, s.y, e.x, e.y, 400) catch {};
            _ = ctx.sleepMs(400);
        }
    }
    ctx.log("error", "列表翻页 80 轮仍未定位到目标从者，停机保留现场");
    return false;
}

fn skipResult(ctx: *context.Context) void {
    for (0..12) |_| {
        if (!refreshOk(ctx)) return;
        if (!hasAnyText(ctx, result_touch_roi, &.{ "请点击", "タッチ", "タップ" })) return;
        tapRect(ctx, result_touch_roi, "跳过结果演出");
        _ = ctx.sleepMs(400);
    }
}

fn hasAnyText(ctx: *context.Context, roi: Rect, needles: []const []const u8) bool {
    const text = ctx.ocrText(roi) catch return false;
    defer ctx.deps.allocator.free(text);
    for (needles) |n| {
        if (std.mem.indexOf(u8, text, n) != null) return true;
    }
    return false;
}

fn materialStop(ctx: *context.Context, mode: Mode) ?StopReason {
    if (anyHit(ctx, &.{ "enhance/no_material", "enhance/item_short" })) return .material_short;
    if (hit(ctx, "enhance/level_full", full)) return .level_full;
    if (mode == .append_skill and hit(ctx, "enhance/coin_short", full)) return .material_short;
    return null;
}

/// 一次「点升级按钮 → 二次确认 → 等结果」，返回停机原因。
fn upgradeOnce(ctx: *context.Context, mode: Mode) StopReason {
    if (!tapHit(ctx, "enhance/upgrade_btn", full, "强化按钮") and
        !tapHit(ctx, "enhance/upgrade_btn2", full, "强化按钮2"))
    {
        return .failed;
    }
    _ = ctx.sleepMs(1000);
    if (!tapHit(ctx, "enhance/confirm_btn", full, "强化决定")) return .failed;
    _ = ctx.sleepMs(1200);
    // 限时从者等二次确认框（仅 enhance 有）。
    if (mode == .enhance) {
        _ = tapHit(ctx, "enhance/execute_btn", full, "实行确认");
    }
    skipResult(ctx);
    if (!refreshOk(ctx)) return .failed;
    if (hit(ctx, "enhance/all_done", full)) return .all_done;
    if (anyHit(ctx, &.{ "enhance/complete_mark", "enhance/breakthrough_done" })) return .reached;
    if (materialStop(ctx, mode)) |why| return why;
    if (hit(ctx, "summon/network_error", full)) {
        _ = tapHit(ctx, "summon/network_error", full, "断网重连");
        return .failed;
    }
    return .none;
}

fn runSkillLike(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress, mode: Mode) bool {
    const interface_name = if (mode == .skill_up) "enhance/skill_interface" else "enhance/append_interface";
    if (!refreshOk(ctx)) return false;
    if (!hit(ctx, interface_name, full)) {
        ctx.log("error", "当前不在从者技能强化界面（本任务不负责导航），请手动进入后重试");
        return false;
    }
    const target: i64 = @intCast(@max(1, @min(10, opts.enhance_target_level)));
    const cap: i64 = @max(1, opts.enhance_max_rounds);
    const level_rois: []const Rect = if (mode == .skill_up) &skill_level_rois else &append_level_rois;
    const offsets: []const [2]i32 = if (mode == .skill_up) &skill_click_offsets else &append_click_offsets;
    var actions: i64 = 0;
    ctx.logf("info", "开始{s}：目标 Lv.{d}，最多 {d} 次操作", .{ if (mode == .skill_up) "技能升级" else "追加技能升级", target, cap });

    for (level_rois, offsets) |roi, off| {
        while (actions < cap and !ctx.isCancelled()) {
            if (!refreshOk(ctx)) return false;
            if (hit(ctx, "enhance/all_done", full)) {
                ctx.log("info", "「全部完成」提示出现，技能升级结束");
                progress.set(progress.ptr, "已停止", actions);
                return true;
            }
            if (materialStop(ctx, mode)) |why| {
                ctx.logf("info", "技能强化停止：{s}", .{@tagName(why)});
                progress.set(progress.ptr, "已停止", actions);
                return true;
            }
            const level = ocrLevel(ctx, roi) orelse 0;
            if (level >= target) break;

            // 由已识别的等级 ROI 中心派生技能头像点击点（不写死全屏坐标）。
            tapDerived(ctx, roi, off[0], off[1], "选择技能");

            if (mode == .append_skill and hit(ctx, "enhance/unlock_btn", full)) {
                if (opts.enhance_unlock_skills) {
                    _ = tapHit(ctx, "enhance/unlock_btn", full, "解放追加技能");
                    _ = ctx.sleepMs(500);
                    _ = tapHit(ctx, "enhance/confirm_btn", full, "解放确认");
                    _ = ctx.sleepMs(800);
                } else {
                    ctx.log("info", "追加技能未解锁且未开启解锁选项，跳过该技能");
                    break;
                }
            }
            actions += 1;
            progress.set(progress.ptr, "强化技能中", actions);
            switch (upgradeOnce(ctx, mode)) {
                .none => continue,
                .reached, .all_done, .material_short, .level_full => break,
                .failed => {
                    ctx.log("error", "技能强化步骤未得到预期证据，停机保留现场");
                    return false;
                },
                .no_dogfood, .stopped => break,
            }
        }
    }
    progress.set(progress.ptr, "已停止", actions);
    ctx.logf("info", "技能升级结束（操作 {d} 次）", .{actions});
    return true;
}

fn runEnhance(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    var catalog: []tables.ServantListRow = &.{};
    if (opts.enhance_servant_id.len > 0) {
        catalog = tables.loadServantList(ctx.deps.allocator) catch {
            ctx.log("error", "从者图鉴表加载失败，停机");
            return false;
        };
        defer ctx.deps.allocator.free(catalog);
    }
    if (!refreshOk(ctx)) return false;
    if (!onEnhancePage(ctx) and !navigateToEnhance(ctx)) return false;
    if (opts.enhance_servant_id.len > 0 and !selectServant(ctx, catalog, opts.enhance_servant_id)) return false;

    const target: i64 = @intCast(@max(1, @min(120, opts.enhance_target_level)));
    const cap: i64 = @max(1, opts.enhance_max_rounds);
    var actions: i64 = 0;
    ctx.logf("info", "开始强化从者：目标 Lv.{d}，最多 {d} 次强化", .{ target, cap });

    while (actions < cap and !ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        if (materialStop(ctx, .enhance)) |why| {
            ctx.logf("info", "强化停止：{s}", .{@tagName(why)});
            break;
        }
        const level = ocrLevel(ctx, level_number_roi) orelse ocrLevel(ctx, level_roi) orelse {
            ctx.log("warn", "等级 OCR 未读出，等待画面稳定");
            _ = ctx.sleepMs(600);
            continue;
        };
        if (level >= target) {
            ctx.logf("info", "当前 Lv.{d} 已达到目标 Lv.{d}", .{ level, target });
            break;
        }
        // 自动填充狗粮：未选中态模板命中 → 点中心 → 选中态出现后点「决定」。
        if (hit(ctx, "enhance/auto_fill_off", full)) {
            _ = tapHit(ctx, "enhance/auto_fill_off", full, "自动填充狗粮");
            _ = ctx.sleepMs(600);
            if (!refreshOk(ctx)) return false;
            if (hit(ctx, "enhance/auto_fill_on", full)) {
                _ = tapHit(ctx, "enhance/confirm_btn", full, "填充决定");
                _ = ctx.sleepMs(800);
            }
        }
        if (!refreshOk(ctx)) return false;
        if (hit(ctx, "enhance/slot_mark", slot_roi) and !hit(ctx, "enhance/auto_fill_on", full)) {
            ctx.log("info", "强化槽位为空且无法自动填充，狗粮耗尽，停止");
            break;
        }
        actions += 1;
        progress.set(progress.ptr, "强化从者中", actions);
        switch (upgradeOnce(ctx, .enhance)) {
            .none => continue,
            .reached, .all_done, .material_short, .level_full => break,
            .failed => {
                ctx.log("error", "强化步骤未得到预期证据，停机保留现场");
                return false;
            },
            .no_dogfood, .stopped => break,
        }
    }
    progress.set(progress.ptr, "已停止", actions);
    ctx.logf("info", "强化从者结束（强化 {d} 次）", .{actions});
    return true;
}

pub fn run(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress, mode: Mode) bool {
    return switch (mode) {
        .enhance => runEnhance(ctx, opts, progress),
        .skill_up, .append_skill => runSkillLike(ctx, opts, progress, mode),
    };
}

test "task_enhance 任务 id" {
    try std.testing.expectEqual(@as(usize, 3), task_ids.len);
}
