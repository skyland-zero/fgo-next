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
const task_mail = @import("task_mail.zig");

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
/// 素材选择页（密排 4x4，7 列）：已选中计数 OCR 区、清除全部选择按钮区（源自真机截图比例，待校准）。
const selected_count_roi = Rect{ .x = 405, .y = 100, .w = 275, .h = 50 };
const clear_all_roi = Rect{ .x = 1040, .y = 170, .w = 240, .h = 80 };
/// 密排网格几何（7 列 × 4 行可见）：列心 x/行心 y 与步长，源自截图比例，待真机校准。
const grid_col0_x: i32 = 132;
const grid_col_pitch: i32 = 120;
const grid_row0_y: i32 = 253;
const grid_row_pitch: i32 = 130;
const grid_cols: usize = 7;
const grid_rows: usize = 4;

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
    const matched = ctx.matchResized(name, w, h, roi, threshold);
    if (!matched.found) return null;
    return .{ .x = matched.x, .y = matched.y };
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
fn selectServant(ctx: *context.Context, catalog: []const tables.ServantListRow, id: []const u8, exp_bonus: bool) bool {
    const row = tables.findServantListById(catalog, id) orelse {
        ctx.logf("error", "图鉴表中没有从者 id {s}，停机", .{id});
        return false;
    };
    if (!ctx.ensureDenseList()) {
        ctx.log("error", "从者选择列表未能切到密排，停机保留现场（请确认停留在从者选择列表后重试）");
        return false;
    }
    var images = std.mem.splitScalar(u8, row.images_raw, ',');
    while (images.next()) |stem| {
        if (stem.len == 0) continue;
        const name = std.fmt.allocPrint(ctx.deps.allocator, "servant_face/{s}", .{stem}) catch continue;
        defer ctx.deps.allocator.free(name);
        var round: usize = 0;
        while (round < 80 and !ctx.isCancelled()) : (round += 1) {
            if (!refreshOk(ctx)) return false;
            const hit_point = matchResized(ctx, name, 96, 96, list_roi, face_th) orelse
                matchResized(ctx, name, 118, 118, list_roi, face_th) orelse
                matchResized(ctx, name, 158, 158, list_roi, face_th);
            if (hit_point) |c| {
                var allowed = true;
                if (exp_bonus) {
                    // 活动加成：只点选头像旁带「获得EXP」字样的同名卡（闪烁字样可能晚几帧出现）。
                    const cell_roi = Rect{ .x = @max(0, c.x - 70), .y = @max(0, c.y + 30), .w = 140, .h = 44 };
                    if (ctx.ocrText(cell_roi)) |text| {
                        defer ctx.deps.allocator.free(text);
                        allowed = std.mem.indexOf(u8, text, "EXP") != null or
                            std.mem.indexOf(u8, text, "Exp") != null or
                            std.mem.indexOf(u8, text, "获得") != null;
                    } else |_| {
                        allowed = false;
                    }
                }
                if (allowed) {
                    tapDerived(ctx, .{ .x = c.x, .y = c.y, .w = 1, .h = 1 }, 0, 0, "选中目标从者");
                    _ = ctx.sleepMs(1200);
                    if (!refreshOk(ctx)) return false;
                    if (ocrLevel(ctx, level_number_roi) != null or hit(ctx, "enhance/complete_mark", full)) {
                        ctx.logf("info", "已选中目标从者 {s}（模板 {s}）", .{ row.name, stem });
                        return true;
                    }
                }
            }
            if (exp_bonus) _ = ctx.sleepMs(300);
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

fn rarityCap(rarity: i32) i64 {
    return switch (rarity) {
        0 => 60,
        1 => 65,
        2 => 70,
        3, 4 => 80,
        5 => 90,
        else => 90,
    };
}

/// 目标等级：显式配置优先，留空（0）时按所选从者稀有度满级，无从者默认 90。
fn resolveTargetLevel(opts: task_farm.FarmOptions, row: ?*const tables.ServantListRow) i64 {
    if (opts.enhance_target_level >= 1) return @min(120, opts.enhance_target_level);
    if (row) |r| return rarityCap(r.rarity);
    return 90;
}

fn parseSelectedCountText(text: []const u8) ?i64 {
    const slash = std.mem.indexOfScalar(u8, text, '/') orelse return null;
    const head = std.mem.trim(u8, text[0..slash], " \t:");
    // 形如「0/20」「已选中 3/20」：取斜杠前最后一段数字。
    var begin: usize = head.len;
    while (begin > 0 and head[begin - 1] >= '0' and head[begin - 1] <= '9') begin -= 1;
    if (begin == head.len) return null;
    const v = std.fmt.parseInt(i64, head[begin..], 10) catch return null;
    if (v < 0 or v > 20) return null;
    return v;
}

fn selectedCount(ctx: *context.Context) ?i64 {
    const text = ctx.ocrText(selected_count_roi) catch return null;
    defer ctx.deps.allocator.free(text);
    return parseSelectedCountText(text);
}

fn emberStarFromName(text: []const u8) ?i64 {
    if (std.mem.indexOf(u8, text, "业火") != null) return 5;
    if (std.mem.indexOf(u8, text, "猛火") != null) return 4;
    if (std.mem.indexOf(u8, text, "大火") != null) return 3;
    if (std.mem.indexOf(u8, text, "灯火") != null) return 2;
    if (std.mem.indexOf(u8, text, "种火") != null) return 1;
    return null;
}

fn isFouName(text: []const u8) bool {
    return std.mem.indexOf(u8, text, "英灵结晶") != null or std.mem.indexOf(u8, text, "芙芙") != null;
}

fn starEnabled(opts: task_farm.FarmOptions, star: i64) bool {
    return switch (star) {
        1 => opts.enhance_use_star1,
        2 => opts.enhance_use_star2,
        3 => opts.enhance_use_star3,
        4 => opts.enhance_use_star4,
        5 => opts.enhance_use_star5,
        else => false,
    };
}

/// 打开素材选择页并确认已进入（已选计数可读或清除按钮可见）。
fn openMaterialScreen(ctx: *context.Context) bool {
    if (!refreshOk(ctx)) return false;
    if (hit(ctx, "enhance/slot_mark", slot_roi)) {
        _ = tapHit(ctx, "enhance/slot_mark", slot_roi, "打开素材选择");
    } else {
        tapRect(ctx, slot_roi, "打开素材选择(空槽)");
    }
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx)) return false;
    return selectedCount(ctx) != null or hit(ctx, "enhance/clear_all", clear_all_roi);
}

/// 清空预选素材并确认槽位为空（对齐 MaaFgo：清不掉就停机让用户手动清）。
fn clearPreselected(ctx: *context.Context) bool {
    if (!refreshOk(ctx)) return false;
    if (!hit(ctx, "enhance/slot_mark", slot_roi)) return true;
    if (!openMaterialScreen(ctx)) {
        ctx.log("error", "未能进入素材选择页确认预选素材，停机；请在游戏中点「清除全部选择」后重试");
        return false;
    }
    _ = ctx.ensureDenseList();
    if (tapHit(ctx, "enhance/clear_all", clear_all_roi, "清除全部选择")) {
        _ = ctx.sleepMs(700);
        _ = refreshOk(ctx);
        if (selectedCount(ctx)) |n| {
            if (n != 0) {
                ctx.log("error", "清除预选素材后仍有已选素材，停机；请在游戏中手动清除后重试");
                return false;
            }
        }
    }
    _ = tapHit(ctx, "enhance/confirm_btn", full, "清除后决定");
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx)) return false;
    return !hit(ctx, "enhance/slot_mark", slot_roi);
}

const FeedOutcome = enum { ok, empty, failed };

/// 手动筛选选材：密排网格逐格 OCR 名字，只点允许星级种火（芙芙需显式开启），点「决定」返回。
fn selectMaterialsManual(ctx: *context.Context, opts: task_farm.FarmOptions) FeedOutcome {
    if (!openMaterialScreen(ctx)) {
        ctx.log("error", "手动选材未能进入素材选择页，停机");
        return .failed;
    }
    if (!ctx.ensureDenseList()) {
        ctx.log("error", "手动选材未能切到密排列表，停机");
        return .failed;
    }
    if (tapHit(ctx, "enhance/clear_all", clear_all_roi, "清除全部选择")) {
        _ = ctx.sleepMs(700);
        _ = refreshOk(ctx);
    }
    var selected: i64 = selectedCount(ctx) orelse 0;
    if (selectedCount(ctx)) |n| {
        if (n != 0) {
            ctx.log("error", "手动选材前未能清空预选素材，停机");
            return .failed;
        }
        selected = n;
    }
    var swipes: usize = 0;
    var empty_rounds: usize = 0;
    while (selected < 20 and swipes <= 30 and !ctx.isCancelled()) {
        var progressed = false;
        for (0..grid_rows) |row| {
            if (selected >= 20) break;
            for (0..grid_cols) |col| {
                if (selected >= 20) break;
                const cx = grid_col0_x + @as(i32, @intCast(col)) * grid_col_pitch;
                const cy = grid_row0_y + @as(i32, @intCast(row)) * grid_row_pitch;
                const name_roi = Rect{ .x = cx - 52, .y = cy + 32, .w = 104, .h = 28 };
                const text = ctx.ocrText(name_roi) catch continue;
                const star = emberStarFromName(text);
                const fou = isFouName(text);
                ctx.deps.allocator.free(text);
                const allowed = (star != null and starEnabled(opts, star.?)) or
                    (fou and opts.enhance_include_fou);
                if (!allowed) continue;
                const n = vision.toNormalized(cx, cy);
                ctx.tap(n.x, n.y) catch continue;
                _ = ctx.sleepMs(350);
                if (!refreshOk(ctx)) return .failed;
                if (selectedCount(ctx)) |nc| {
                    if (nc > selected) {
                        selected = nc;
                        progressed = true;
                    }
                } else {
                    selected += 1;
                    progressed = true;
                }
            }
        }
        if (selected >= 20) break;
        if (!progressed) {
            empty_rounds += 1;
            if (empty_rounds >= 3) break;
        } else {
            empty_rounds = 0;
        }
        const s = vision.toNormalized(600, 560);
        const e = vision.toNormalized(600, 200);
        ctx.swipe(s.x, s.y, e.x, e.y, 400) catch {};
        _ = ctx.sleepMs(500);
        swipes += 1;
    }
    if (selected == 0) return .empty;
    ctx.logf("info", "手动选材完成：已选 {d} 张，点决定", .{selected});
    if (!tapHit(ctx, "enhance/confirm_btn", full, "素材选择决定")) {
        ctx.log("error", "手动选材后未找到决定按钮，停机保留现场");
        return .failed;
    }
    _ = ctx.sleepMs(1000);
    _ = refreshOk(ctx);
    return .ok;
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
    const level_rois: []const Rect = if (mode == .skill_up) &skill_level_rois else &append_level_rois;
    const offsets: []const [2]i32 = if (mode == .skill_up) &skill_click_offsets else &append_click_offsets;
    const custom = if (mode == .skill_up) opts.skill_mode == .custom else opts.append_mode == .custom;
    const all_target: i64 = blk: {
        const t = opts.enhance_target_level;
        break :blk @intCast(@max(1, @min(10, if (t >= 1) t else 10)));
    };
    const slot_count: usize = if (mode == .skill_up) 3 else 5;
    var targets: [5]i64 = .{ 0, 0, 0, 0, 0 };
    for (0..slot_count) |i| {
        targets[i] = if (!custom) all_target else blk: {
            const raw = if (mode == .skill_up) opts.skill_targets[i] else opts.append_targets[i];
            break :blk @max(0, @min(10, raw));
        };
    }
    const slot_label: []const u8 = if (mode == .skill_up) "技能" else "追加技能";
    if (opts.enhance_check_only) {
        for (level_rois, 0..) |roi, i| {
            if (!refreshOk(ctx)) return false;
            const lv = ocrLevel(ctx, roi);
            if (lv) |v| {
                ctx.logf("info", "只读检查：{s}{d} 当前 Lv.{d}（目标 {d}）", .{ slot_label, i + 1, v, targets[i] });
            } else {
                ctx.logf("warn", "只读检查：{s}{d} 等级未读出（目标 {d}）", .{ slot_label, i + 1, targets[i] });
            }
        }
        progress.set(progress.ptr, "已停止", 0);
        ctx.log("info", "技能只读检查结束（未强化、未消耗材料）");
        return true;
    }
    var any_target = false;
    for (targets[0..slot_count]) |t| {
        if (t > 0) any_target = true;
    }
    if (!any_target) {
        ctx.log("error", "所有槽位目标均为 0（关闭/不解锁），没有可强化的技能，停机");
        progress.set(progress.ptr, "已停止", 0);
        return false;
    }
    const cap: i64 = @max(1, opts.enhance_max_rounds);
    const unlock_allowed = custom or opts.enhance_unlock_skills;
    var actions: i64 = 0;
    ctx.logf("info", "开始{s}：模式={s}，最多 {d} 次操作", .{
        if (mode == .skill_up) "技能升级" else "追加技能升级",
        if (custom) "custom" else "all",
        cap,
    });

    var stop_all = false;
    for (level_rois, offsets, 0..) |roi, off, slot_i| {
        if (stop_all or actions >= cap or ctx.isCancelled()) break;
        const target = targets[slot_i];
        if (target == 0) {
            ctx.logf("info", "{s}{d} 目标 0（关闭/不解锁），跳过", .{ slot_label, slot_i + 1 });
            continue;
        }
        var start_level: ?i64 = null;
        var last_level: ?i64 = null;
        var reason: []const u8 = "done";
        var miss: usize = 0;
        while (actions < cap and !ctx.isCancelled()) {
            if (!refreshOk(ctx)) return false;
            if (hit(ctx, "enhance/all_done", full)) {
                reason = "all_done";
                stop_all = true;
                break;
            }
            if (materialStop(ctx, mode)) |why| {
                reason = @tagName(why);
                stop_all = true;
                break;
            }
            const level_opt = ocrLevel(ctx, roi);
            const level = level_opt orelse {
                miss += 1;
                if (miss >= 4) {
                    reason = "unread";
                    break;
                }
                _ = ctx.sleepMs(600);
                continue;
            };
            miss = 0;
            if (start_level == null) start_level = level;
            last_level = level;
            if (level >= target) {
                reason = "target";
                break;
            }

            // 由已识别的等级 ROI 中心派生技能头像点击点（不写死全屏坐标）。
            tapDerived(ctx, roi, off[0], off[1], "选择技能");

            if (mode == .append_skill and hit(ctx, "enhance/unlock_btn", full)) {
                if (unlock_allowed) {
                    _ = tapHit(ctx, "enhance/unlock_btn", full, "解放追加技能");
                    _ = ctx.sleepMs(500);
                    _ = tapHit(ctx, "enhance/confirm_btn", full, "解放确认");
                    _ = ctx.sleepMs(800);
                } else {
                    ctx.log("info", "追加技能未解锁且未开启解放，跳过该技能");
                    reason = "locked_skip";
                    break;
                }
            }
            const before = level;
            actions += 1;
            progress.set(progress.ptr, "强化技能中", actions);
            switch (upgradeOnce(ctx, mode)) {
                .none => {
                    // 每升一级必须恰好 +1（FGA-Modified 式校验），否则停该槽不再猜。
                    if (ocrLevel(ctx, roi)) |after| {
                        last_level = after;
                        if (after - before != 1) {
                            ctx.logf("warn", "{s}{d} 升级后等级 {d}→{d} 非恰好 +1，停该槽", .{ slot_label, slot_i + 1, before, after });
                            reason = "no_plus1";
                            break;
                        }
                    } else {
                        ctx.logf("warn", "{s}{d} 升级后等级未读出，继续下一轮复读", .{ slot_label, slot_i + 1 });
                    }
                    continue;
                },
                .reached => {
                    reason = "reached";
                    break;
                },
                .all_done => {
                    reason = "all_done";
                    stop_all = true;
                    break;
                },
                .material_short, .level_full => {
                    reason = "material_stop";
                    stop_all = true;
                    break;
                },
                .failed => {
                    ctx.log("error", "技能强化步骤未得到预期证据，停机保留现场");
                    const s0: i64 = if (start_level) |v| v else -1;
                    const s1: i64 = if (last_level) |v| v else -1;
                    ctx.logf("info", "{s}{d} 小结：Lv.{d}→Lv.{d}（目标 {d}）原因=failed", .{ slot_label, slot_i + 1, s0, s1, target });
                    progress.set(progress.ptr, "已停止", actions);
                    return false;
                },
                .no_dogfood, .stopped => {
                    reason = "stopped";
                    break;
                },
            }
        }
        const s0: i64 = if (start_level) |v| v else -1;
        const s1: i64 = if (last_level) |v| v else -1;
        ctx.logf("info", "{s}{d} 小结：Lv.{d}→Lv.{d}（目标 {d}）原因={s}", .{ slot_label, slot_i + 1, s0, s1, target, reason });
    }
    progress.set(progress.ptr, "已停止", actions);
    ctx.logf("info", "技能升级结束（操作 {d} 次）", .{actions});
    return true;
}

fn runEnhance(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    var catalog: []tables.ServantListRow = &.{};
    var row: ?*const tables.ServantListRow = null;
    const need_catalog = opts.enhance_servant_id.len > 0 or opts.enhance_servant_mode != .current;
    if (need_catalog) {
        catalog = tables.loadServantList(ctx.deps.allocator) catch {
            ctx.log("error", "从者图鉴表加载失败，停机");
            return false;
        };
        defer ctx.deps.allocator.free(catalog);
        if (opts.enhance_servant_id.len > 0) row = tables.findServantListById(catalog, opts.enhance_servant_id);
    }
    const use_id = opts.enhance_servant_mode != .current and opts.enhance_servant_id.len > 0;
    if (!refreshOk(ctx)) return false;
    if (!onEnhancePage(ctx) and !navigateToEnhance(ctx)) return false;
    if (use_id and !selectServant(ctx, catalog, opts.enhance_servant_id, opts.enhance_exp_bonus)) return false;
    if (!clearPreselected(ctx)) return false;

    const target: i64 = resolveTargetLevel(opts, row);
    const cap: i64 = @max(1, opts.enhance_max_rounds);
    var actions: i64 = 0;
    var refill_cycles: usize = 0;
    var level_misses: usize = 0;
    ctx.logf("info", "开始强化从者：目标 Lv.{d}，最多 {d} 次强化，素材模式={s}，选人模式={s}", .{
        target,
        cap,
        @tagName(opts.enhance_material_mode),
        @tagName(opts.enhance_servant_mode),
    });

    while (actions < cap and !ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        if (materialStop(ctx, .enhance)) |why| {
            ctx.logf("info", "强化停止：{s}", .{@tagName(why)});
            break;
        }
        const level_opt = ocrLevel(ctx, level_number_roi) orelse ocrLevel(ctx, level_roi);
        const level = level_opt orelse {
            level_misses += 1;
            if (level_misses >= 10) {
                ctx.log("error", "等级 OCR 多次未能读出，停机保留现场");
                return false;
            }
            ctx.log("warn", "等级 OCR 未读出，等待画面稳定");
            _ = ctx.sleepMs(600);
            continue;
        };
        level_misses = 0;
        if (level >= target) {
            ctx.logf("info", "当前 Lv.{d} 已达到目标 Lv.{d}", .{ level, target });
            break;
        }

        var dogfood_empty = false;
        if (opts.enhance_material_mode == .manual) {
            switch (selectMaterialsManual(ctx, opts)) {
                .ok => {},
                .empty => dogfood_empty = true,
                .failed => return false,
            }
        } else {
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
                dogfood_empty = true;
            }
        }

        if (dogfood_empty) {
            if (opts.enhance_tidy_giftbox and refill_cycles < 10) {
                refill_cycles += 1;
                ctx.logf("info", "狗粮已用完，去礼物盒补领（第 {d} 轮）", .{refill_cycles});
                if (!task_mail.run(ctx, opts, progress)) {
                    ctx.log("warn", "礼物盒补领未成功，强化停止");
                    break;
                }
                if (!refreshOk(ctx)) return false;
                if (!onEnhancePage(ctx) and !navigateToEnhance(ctx)) {
                    ctx.log("error", "礼物盒补领后未能返回从者强化页，停机");
                    break;
                }
                if (use_id and !selectServant(ctx, catalog, opts.enhance_servant_id, opts.enhance_exp_bonus)) break;
                if (!clearPreselected(ctx)) return false;
                continue;
            }
            ctx.log("info", "狗粮/素材已耗尽，强化停止");
            break;
        }

        actions += 1;
        progress.set(progress.ptr, "强化从者中", actions);
        switch (upgradeOnce(ctx, .enhance)) {
            .none => continue,
            .reached => {
                // 突破完成不代表达标：继续喂下一阶段（除非用户开了满级停机）。
                if (opts.enhance_stop_at_cap) {
                    ctx.log("info", "已达当前再临阶段上限，按设置停机（stop_at_cap）");
                    break;
                }
                continue;
            },
            .all_done, .material_short, .level_full => break,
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
