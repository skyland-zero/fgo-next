//! 编队界面自动化：读取游戏内已有编队、写入指定阵容、调用游戏内置自动编队。
//!
//! 纪律：所有点击均由模板命中中心 / OCR 区域派生；未知界面或识别失败一律
//! fail-closed（不提交半成品、不盲点）。读取编队只读游戏，不修改游戏数据。

const std = @import("std");
const context = @import("context.zig");
const detect_mod = @import("detect.zig");
const detect_interlude = @import("detect_interlude.zig");
const vision = @import("../vision.zig");
const keys = @import("keys.zig");
const formations = @import("../formations.zig");
const tables = @import("../tables.zig");

const Rect = vision.Rect;
const full = Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 };

// 编队页关键按钮（决定/配置变更/卸下等）真匹配约 0.002~0.017；0.14 过松会把
// 礼装选择页的其它蓝色按钮（约 0.12）误判为编辑页「决定」，收紧到 0.06。
const th: f64 = 0.06;
const face_th: f64 = 0.20;
const equip_th: f64 = 0.12;
const filter_th: f64 = 0.14;

// 编队确认/编辑页 6 个卡位（来自 MaaFgo formation_action.py，task_bond_fill 已用）。
const servant_slots = [_]Rect{
    .{ .x = 41, .y = 160, .w = 187, .h = 276 },
    .{ .x = 241, .y = 160, .w = 187, .h = 276 },
    .{ .x = 440, .y = 160, .w = 187, .h = 276 },
    .{ .x = 654, .y = 160, .w = 187, .h = 276 },
    .{ .x = 854, .y = 160, .w = 187, .h = 276 },
    .{ .x = 1055, .y = 160, .w = 188, .h = 276 },
};
const equip_slots = [_]Rect{
    .{ .x = 41, .y = 436, .w = 187, .h = 120 },
    .{ .x = 241, .y = 436, .w = 187, .h = 120 },
    .{ .x = 440, .y = 436, .w = 187, .h = 120 },
    .{ .x = 654, .y = 436, .w = 187, .h = 120 },
    .{ .x = 854, .y = 436, .w = 187, .h = 120 },
    .{ .x = 1055, .y = 436, .w = 188, .h = 120 },
};

const list_roi = Rect{ .x = 70, .y = 165, .w = 1160, .h = 530 };
// 概念礼装选择页顶部固定信息面板约占 y<355，卡片可见区在其下方。
const equip_list_roi = Rect{ .x = 70, .y = 355, .w = 1160, .h = 340 };
const equip_confirm_roi = Rect{ .x = 1020, .y = 250, .w = 230, .h = 110 };
const cancel_restore_roi = Rect{ .x = 680, .y = 580, .w = 340, .h = 120 };
const unequip_roi = Rect{ .x = 30, .y = 350, .w = 1220, .h = 365 };
const cost_roi = Rect{ .x = 915, .y = 671, .w = 154, .h = 43 };
const filter_toggle = Rect{ .x = 972, .y = 122, .w = 19, .h = 10 };
const filter_panel_top = Rect{ .x = 1135, .y = 99, .w = 1, .h = 1 };
const activity_chip = Rect{ .x = 753, .y = 118, .w = 44, .h = 17 };
const filter_all_roi = Rect{ .x = 624, .y = 80, .w = 276, .h = 85 };
const category_roi = Rect{ .x = 108, .y = 28, .w = 433, .h = 617 };
const zoom_button = Rect{ .x = 19, .y = 670, .w = 11, .h = 10 };
const list_reset = Rect{ .x = 1231, .y = 186, .w = 21, .h = 6 };

pub const ApplyFailure = error{
    NotAtFormationPage,
    TabSwitchFailed,
    EditEnterFailed,
    SupportSlotMismatch,
    SlotReplaceFailed,
    CommitFailed,
    CostUnknown,
    CostExceeded,
    AutoFormationUnavailable,
    AutoFormationFailed,
    Cancelled,
};

fn refreshOk(ctx: *context.Context) bool {
    _ = ctx.refresh() catch return false;
    return true;
}

fn tapRect(ctx: *context.Context, r: Rect, label: []const u8) void {
    const c = r.center();
    const n = vision.toNormalized(c.x, c.y);
    ctx.logf("debug", "编队点击 {s} ({d},{d})", .{ label, c.x, c.y });
    ctx.tap(n.x, n.y) catch {};
}

fn tapHit(ctx: *context.Context, name: []const u8, roi: Rect, label: []const u8) bool {
    return tapHitTh(ctx, name, roi, label, th);
}

fn tapHitTh(ctx: *context.Context, name: []const u8, roi: Rect, label: []const u8, threshold: f64) bool {
    const h = ctx.match(name, roi, threshold);
    if (!h.found) return false;
    const n = vision.toNormalized(h.x, h.y);
    ctx.logf("debug", "编队点击 {s} ({d},{d})", .{ label, h.x, h.y });
    ctx.tap(n.x, n.y) catch return false;
    return true;
}

/// 动画/刷新过渡期可能短暂匹配不到：每 400ms 重抓帧重试，命中即点击。
fn tapHitThRetry(ctx: *context.Context, name: []const u8, roi: Rect, label: []const u8, threshold: f64, tries: usize) bool {
    for (0..tries) |_| {
        if (refreshOk(ctx) and tapHitTh(ctx, name, roi, label, threshold)) return true;
        _ = ctx.sleepMs(400);
    }
    return false;
}

fn hasText(ctx: *context.Context, roi: Rect, needles: []const []const u8) bool {
    const text = ctx.ocrText(roi) catch return false;
    defer ctx.deps.allocator.free(text);
    for (needles) |n| {
        if (std.mem.indexOf(u8, text, n) != null) return true;
    }
    return false;
}

fn matchResizedPoint(ctx: *context.Context, name: []const u8, w: u32, h: u32, roi: Rect, threshold: f64) ?struct { x: i32, y: i32 } {
    const hit = ctx.matchResized(name, w, h, roi, threshold);
    if (!hit.found) return null;
    return .{ .x = hit.x, .y = hit.y };
}

/// 灰度标准差 + 通道差 -> 空槽判定（与 task_bond_fill 相同阈值）。
fn slotEmpty(ctx: *context.Context, roi: Rect, std_max: u8, delta_max: u8) bool {
    const img = ctx.frame() orelse return false;
    var n: u64 = 0;
    var sum: u64 = 0;
    var sum_sq: u64 = 0;
    var max_delta: u8 = 0;
    const x1 = @min(roi.x + roi.w, @as(i32, @intCast(img.width)));
    const y1 = @min(roi.y + roi.h, @as(i32, @intCast(img.height)));
    var y = @max(roi.y, 0);
    while (y < y1) : (y += 3) {
        var x = @max(roi.x, 0);
        while (x < x1) : (x += 3) {
            const p = img.pix[(@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4 ..][0..3];
            const g: u64 = (@as(u64, p[0]) + p[1] + p[2]) / 3;
            sum += g;
            sum_sq += g * g;
            n += 1;
            max_delta = @max(max_delta, @max(p[0], @max(p[1], p[2])) - @min(p[0], @min(p[1], p[2])));
        }
    }
    if (n == 0) return false;
    const mean: f64 = @as(f64, @floatFromInt(sum)) / @as(f64, @floatFromInt(n));
    const variance: f64 = @as(f64, @floatFromInt(sum_sq)) / @as(f64, @floatFromInt(n)) - mean * mean;
    return @sqrt(@max(variance, 0)) <= @as(f64, @floatFromInt(std_max)) and max_delta <= delta_max;
}

fn readCost(ctx: *context.Context) ?struct { used: i64, max: i64 } {
    const text = ctx.ocrText(cost_roi) catch return null;
    defer ctx.deps.allocator.free(text);
    const slash = std.mem.indexOfScalar(u8, text, '/') orelse return null;
    var used: i64 = 0;
    var max: i64 = 0;
    var u_digits: usize = 0;
    var m_digits: usize = 0;
    for (text[0..slash]) |c| {
        if (c >= '0' and c <= '9') {
            used = used * 10 + (c - '0');
            u_digits += 1;
        }
    }
    for (text[slash + 1 ..]) |c| {
        if (c >= '0' and c <= '9') {
            max = max * 10 + (c - '0');
            m_digits += 1;
        } else if (m_digits > 0) break;
    }
    if (u_digits == 0 or m_digits == 0 or max <= 0 or used > max) return null;
    return .{ .used = used, .max = max };
}

// 确认页「变更配置」与编辑页「决定」限定在底部按钮区匹配，避免全屏搜索误命中顶部「关闭」等按钮。
const confirm_btn_roi = Rect{ .x = 160, .y = 640, .w = 125, .h = 75 };
const decide_btn_roi = Rect{ .x = 1070, .y = 620, .w = 200, .h = 95 };

fn onConfirmPage(ctx: *context.Context) bool {
    return ctx.match("bond_fill/config_change", confirm_btn_roi, th).found;
}

fn onEditPage(ctx: *context.Context) bool {
    // 确认页与编辑页右下角都有同款蓝色「决定」按钮；确认页以「配置变更」按钮为准。
    if (onConfirmPage(ctx)) return false;
    return ctx.match("bond_fill/formation_confirm", decide_btn_roi, th).found;
}

fn abortSafely(ctx: *context.Context) void {
    ctx.log("warn", "编队应用放弃本次变更（未提交）");
    for (0..4) |_| {
        _ = ctx.refresh() catch {};
        if (onConfirmPage(ctx)) return;
        ctx.key(111) catch {};
        _ = ctx.sleepMs(800);
        _ = ctx.refresh() catch {};
        if (onConfirmPage(ctx)) return;
        // 编辑页取消会弹出「取消队伍编制」确认框：识别并点「决定」恢复变更前阵容。
        if (tapHit(ctx, "bond_fill/cancel_restore_confirm", cancel_restore_roi, "确认取消编制")) {
            _ = ctx.sleepMs(1000);
            _ = ctx.refresh() catch {};
            if (onConfirmPage(ctx)) return;
        }
    }
}

/// 选择列表可见区灰度采样签名（16x6），用于判断列表是否已到底/未移动。
fn listSig(ctx: *context.Context) ?[96]u8 {
    const img = ctx.frame() orelse return null;
    var out: [96]u8 = undefined;
    var i: usize = 0;
    for (0..6) |ry| {
        for (0..16) |rx| {
            const x: i32 = 100 + @as(i32, @intCast(rx)) * 70;
            const y: i32 = 370 + @as(i32, @intCast(ry)) * 52;
            if (x >= @as(i32, @intCast(img.width)) or y >= @as(i32, @intCast(img.height))) {
                out[i] = 0;
                i += 1;
                continue;
            }
            const off = (@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4;
            out[i] = @intCast((@as(u32, img.pix[off]) + img.pix[off + 1] + img.pix[off + 2]) / 3);
            i += 1;
        }
    }
    return out;
}

fn sigSame(a: [96]u8, b: [96]u8) bool {
    var sum: u32 = 0;
    for (a, b) |x, y| sum += @intCast(@abs(@as(i32, x) - @as(i32, y)));
    return sum < 96 * 2;
}

/// 选择列表右侧滚动条滑块中心 y（亮滑块，x≈1240，y 150..715；从者/礼装列表顶部布局不同）。
fn listThumbCenter(ctx: *context.Context) ?i32 {
    const img = ctx.frame() orelse return null;
    const h: i32 = @min(@as(i32, @intCast(img.height)), 715);
    if (img.width <= 1252 or h <= 170) return null;
    var found = false;
    var found_center: i32 = 0;
    var best_len: i32 = 0;
    for ([2]i32{ 1240, 1244 }) |x| {
        var cur_start: i32 = -1;
        var y: i32 = 150;
        while (y < h) : (y += 1) {
            const off = (@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4;
            const lum = (@as(u32, img.pix[off]) + img.pix[off + 1] + img.pix[off + 2]) / 3;
            if (lum >= 190) {
                if (cur_start < 0) cur_start = y;
            } else if (cur_start >= 0) {
                if (y - cur_start > best_len) {
                    best_len = y - cur_start;
                    found = true;
                    found_center = cur_start + @divTrunc(y - cur_start, 2);
                }
                cur_start = -1;
            }
        }
        if (cur_start >= 0 and h - cur_start > best_len) {
            best_len = h - cur_start;
            found = true;
            found_center = cur_start + @divTrunc(h - cur_start, 2);
        }
    }
    if (!found or best_len < 14) return null;
    return found_center;
}

/// 选择列表右侧滚动条直接拖回顶部：识别滑块中心后按住拖到顶部，确认滑块不再上移即到位。
/// 不再用多次内容滑动兜底；滑块无法识别/拖动失败返回 false（fail-closed）。
pub fn scrollListToTop(ctx: *context.Context) bool {
    if (!refreshOk(ctx)) return false;
    var cy = listThumbCenter(ctx) orelse {
        // 筛选后条目很少时没有滚动条滑块：此时列表本来就在顶部，直接开始查找。
        ctx.log("debug", "选择列表未识别到右侧滚动条滑块（短列表），从当前顶部开始查找");
        return true;
    };
    for (0..4) |_| {
        const n = vision.toNormalized(1240, cy);
        const t = vision.toNormalized(1240, 160);
        ctx.swipeHold(n.x, n.y, t.x, t.y, 500, 120) catch return false;
        _ = ctx.sleepMs(500);
        if (!refreshOk(ctx)) return false;
        const next = listThumbCenter(ctx) orelse return true;
        if (next >= cy - 4) return true;
        cy = next;
    }
    return false;
}

fn ensureListReady(ctx: *context.Context, want_large: bool) bool {
    // 编队/礼装选择必须切到最大密度（4x4 小图标 / 每行 8 张）；大图标走旧路径。
    if (!want_large) return ctx.ensureFinestList();
    // 选择列表中：大图标模式左下角是 2x2 图标（bond_fill/icon_scale_large），
    // 小图标模式是 3x3 图标（不匹配大图标模板，也不等同灵基一览的 4x4 模板）。
    const zoom_roi = Rect{ .x = 2, .y = 598, .w = 110, .h = 122 };
    for (0..4) |_| {
        if (!refreshOk(ctx)) return false;
        const is_large = ctx.match("bond_fill/icon_scale_large", zoom_roi, th).found;
        if (is_large == want_large) return true;
        tapRect(ctx, zoom_button, "切换列表图标大小");
        _ = ctx.sleepMs(1000);
    }
    return refreshOk(ctx);
}

/// 概念礼装选择页：先重置筛选，再按 星级 + 类别标签 设置筛选并决定。
/// 模板来自 MaaFgo（AGPL-3.0，已登记 assets/templates/README.md）。
pub fn applyEquipFilter(ctx: *context.Context, rarity: i32, filter_tag: []const u8) bool {
    const tag = std.mem.trim(u8, filter_tag, " \t\r\n");
    if (tag.len == 0) {
        ctx.log("warn", "礼装筛选缺少类别标签，放弃筛选");
        return false;
    }
    const star_tpl = switch (rarity) {
        3 => "giftbox/3星未选中",
        4 => "giftbox/4星未选中",
        5 => "giftbox/5星未选中",
        else => "",
    };
    if (star_tpl.len == 0) {
        ctx.logf("warn", "礼装星级 {d} 无可用筛选模板，放弃筛选", .{rarity});
        return false;
    }
    var opened = false;
    for (0..2) |_| {
        if (!refreshOk(ctx)) return false;
        if (ctx.matchInfoQuiet("inventory/filter_reset", full, filter_th).hit.found) {
            opened = true;
            break;
        }
        tapRect(ctx, filter_toggle, "打开礼装筛选");
        _ = ctx.sleepMs(1000);
        if (!refreshOk(ctx)) return false;
        if (ctx.matchInfoQuiet("inventory/filter_reset", full, filter_th).hit.found) {
            opened = true;
            break;
        }
    }
    if (!opened) {
        ctx.log("warn", "礼装筛选面板未打开（未命中初始设定模板）");
        return false;
    }
    tapRect(ctx, filter_panel_top, "筛选面板回顶");
    _ = ctx.sleepMs(500);
    if (!refreshOk(ctx)) return false;
    if (!tapHitThRetry(ctx, "inventory/filter_reset", full, "筛选初始设定", filter_th, 4)) {
        ctx.log("warn", "礼装筛选未找到初始设定按钮");
        return false;
    }
    _ = ctx.sleepMs(700);
    if (!refreshOk(ctx)) return false;
    if (!tapHitThRetry(ctx, star_tpl, full, "筛选礼装星级", filter_th, 4)) {
        ctx.logf("warn", "礼装筛选未找到 {d} 星按钮", .{rarity});
        return false;
    }
    _ = ctx.sleepMs(500);
    if (!refreshOk(ctx)) return false;
    const tag_tpl = std.fmt.allocPrint(ctx.deps.allocator, "EquipFaces/礼装类别筛选项/{s}", .{tag}) catch return false;
    defer ctx.deps.allocator.free(tag_tpl);
    if (!tapHitThRetry(ctx, tag_tpl, full, "筛选礼装类别", filter_th, 5)) {
        ctx.logf("warn", "礼装筛选未找到类别 {s}", .{tag});
        return false;
    }
    _ = ctx.sleepMs(500);
    if (!refreshOk(ctx)) return false;
    if (!tapHitThRetry(ctx, "inventory/filter_confirm", full, "礼装筛选决定", filter_th, 3) and
        !tapHitThRetry(ctx, "giftbox/筛选面板决定按钮", full, "礼装筛选决定", filter_th, 3))
    {
        ctx.log("warn", "礼装筛选未找到决定按钮");
        return false;
    }
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx)) return false;
    if (ctx.matchInfoQuiet("inventory/filter_reset", full, filter_th).hit.found) {
        // 决定点击可能落在动画帧上：再补点一次并等待面板关闭
        _ = tapHitThRetry(ctx, "inventory/filter_confirm", full, "礼装筛选决定", filter_th, 2);
        _ = ctx.sleepMs(900);
        if (!refreshOk(ctx)) return false;
        if (ctx.matchInfoQuiet("inventory/filter_reset", full, filter_th).hit.found) {
            ctx.log("warn", "礼装筛选决定后筛选面板仍未关闭");
            return false;
        }
    }
    ctx.logf("info", "礼装筛选已设置：{d}星 + {s}", .{ rarity, tag });
    return true;
}

const back_roi = Rect{ .x = 0, .y = 0, .w = 300, .h = 140 };

fn returnFromSelection(ctx: *context.Context) void {
    if (!refreshOk(ctx) or onEditPage(ctx)) return;
    if (!tapHit(ctx, "summon/back", back_roi, "从选择页返回")) {
        ctx.key(111) catch {};
    }
    _ = ctx.sleepMs(1000);
}

/// 在选择列表中按模板定位并点选（有界滑动）。
fn chooseFromListByTemplate(ctx: *context.Context, tpl_name: []const u8, equip: bool, max_swipes: usize) bool {
    // 从者/礼装选择统一密排（4x4）减少翻页；模板匹配先试密排尺寸再回退大图尺寸。
    if (!ensureListReady(ctx, false)) return false;
    // 选择列表会保留上次滚动位置（可能停在列表底部）；滑回顶部再从头查找。
    if (!scrollListToTop(ctx)) return false;
    const roi = if (equip) equip_list_roi else list_roi;
    var swipes: usize = 0;
    var prev_sig: ?[96]u8 = null;
    var same_streak: usize = 0;
    while (swipes <= max_swipes and !ctx.isCancelled()) : (swipes += 1) {
        if (!refreshOk(ctx)) return false;
        const hit = blk: {
            if (equip) {
                // 最大密度礼装列表（每行 8 张）卡片缩略图约 110x42；
                // 必须用 EquipFaces/list 模板（150x68 的 equipfaces_cn 裁剪不同，会失配）。
                break :blk matchResizedPoint(ctx, tpl_name, 110, 42, roi, equip_th);
            }
            if (matchResizedPoint(ctx, tpl_name, 96, 96, roi, face_th)) |p| break :blk p;
            break :blk matchResizedPoint(ctx, tpl_name, 158, 158, roi, face_th);
        };
        if (hit) |p| {
            const n = vision.toNormalized(p.x, p.y);
            ctx.tap(n.x, n.y) catch return false;
            _ = ctx.sleepMs(700);
            return true;
        }
        if (equip) {
            if (listThumbCenter(ctx)) |cy| {
                if (swipes > 0 and swipes % 20 == 0) {
                    ctx.logf("debug", "礼装列表扫描 第 {d} 步 thumb_y={d}", .{ swipes, cy });
                }
                // 当前帧已匹配过仍无目标，且滑块已在底部 -> 整表扫完未找到。
                if (cy >= 652) {
                    ctx.logf("debug", "礼装列表扫描到底（第 {d} 步）未命中", .{swipes});
                    return false;
                }
            }
        }
        if (listSig(ctx)) |sig| {
            if (prev_sig) |ps| {
                if (sigSame(ps, sig)) {
                    same_streak += 1;
                    if (same_streak >= 2) return false; // 已滚动到底且未找到
                } else same_streak = 0;
            }
            prev_sig = sig;
        }
        // 每次约 300px/350ms：帧间位移约 1.4 行（小于卡片在可见区内的匹配窗口），
        // 相邻帧保持重叠不跳过目标行；兼顾长列表（大量重复卡）扫描速度。
        const s = vision.toNormalized(600, 660);
        const e = vision.toNormalized(600, 350);
        ctx.swipeHold(s.x, s.y, e.x, e.y, 350, 120) catch {};
        _ = ctx.sleepMs(500);
    }
    return false;
}

fn firstTemplateStem(images_raw: []const u8) []const u8 {
    var it = std.mem.splitScalar(u8, images_raw, ',');
    return it.next() orelse "";
}

const feat_side: usize = 48;
const feat_dim: usize = feat_side * feat_side;
const FeatVec = [feat_dim]f32;
const feature_threshold: f32 = 0.78;
const feature_margin: f32 = 0.10;

const FeatureGroup = struct {
    id: []const u8,
    start: usize,
    count: usize,
};

const FeatureCandidates = struct {
    allocator: std.mem.Allocator,
    vecs: std.ArrayList(FeatVec) = .empty,
    groups: std.ArrayList(FeatureGroup) = .empty,

    fn init(allocator: std.mem.Allocator) FeatureCandidates {
        return .{ .allocator = allocator };
    }
    fn deinit(self: *FeatureCandidates) void {
        self.vecs.deinit(self.allocator);
        self.groups.deinit(self.allocator);
    }
};

const BestFeature = struct {
    id: []const u8 = "",
    score: f32 = -1.0,
    second: f32 = -1.0,
};

/// 把图像区域按面积平均缩到 48x48 灰度，再减均值并 L2 归一化（对齐 MaaFgo
/// current_bond_completion_action 的编队头像特征；比 SQDIFF 更能抵抗卡面文字叠加）。
fn regionFeature(img: *const vision.RgbaImage, region: Rect, out: *FeatVec) bool {
    const iw: i32 = @intCast(img.width);
    const ih: i32 = @intCast(img.height);
    const rx0 = @max(0, @min(region.x, iw));
    const ry0 = @max(0, @min(region.y, ih));
    const rx1 = @max(rx0, @min(region.x + region.w, iw));
    const ry1 = @max(ry0, @min(region.y + region.h, ih));
    const rw = rx1 - rx0;
    const rh = ry1 - ry0;
    if (rw <= 0 or rh <= 0) return false;
    var idx: usize = 0;
    var j: usize = 0;
    while (j < feat_side) : (j += 1) {
        const y0 = ry0 + @divTrunc(@as(i32, @intCast(j)) * rh, @as(i32, @intCast(feat_side)));
        var y1 = ry0 + @divTrunc(@as(i32, @intCast(j + 1)) * rh, @as(i32, @intCast(feat_side)));
        if (y1 <= y0) y1 = @min(ry1, y0 + 1);
        var i: usize = 0;
        while (i < feat_side) : (i += 1) {
            const x0 = rx0 + @divTrunc(@as(i32, @intCast(i)) * rw, @as(i32, @intCast(feat_side)));
            var x1 = rx0 + @divTrunc(@as(i32, @intCast(i + 1)) * rw, @as(i32, @intCast(feat_side)));
            if (x1 <= x0) x1 = @min(rx1, x0 + 1);
            var sum: f32 = 0;
            var n: u32 = 0;
            var y = y0;
            while (y < y1 and y < ry1) : (y += 1) {
                var x = x0;
                while (x < x1 and x < rx1) : (x += 1) {
                    const p = img.pix[(@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4 ..][0..3];
                    sum += 0.299 * @as(f32, @floatFromInt(p[0])) + 0.587 * @as(f32, @floatFromInt(p[1])) + 0.114 * @as(f32, @floatFromInt(p[2]));
                    n += 1;
                }
            }
            out[idx] = if (n > 0) sum / @as(f32, @floatFromInt(n)) else 0;
            idx += 1;
        }
    }
    var mean: f32 = 0;
    for (out) |v| mean += v;
    mean /= @as(f32, @floatFromInt(feat_dim));
    var norm2: f32 = 0;
    for (out) |*v| {
        v.* -= mean;
        norm2 += v.* * v.*;
    }
    if (norm2 <= 1e-6) return false;
    const inv = 1.0 / @sqrt(norm2);
    for (out) |*v| v.* *= inv;
    return true;
}

fn appendTemplateFeature(
    ctx: *context.Context,
    list: *FeatureCandidates,
    name: []const u8,
) bool {
    const store = ctx.deps.templates orelse return false;
    const img = store.loadImage(name) catch return false;
    defer ctx.deps.allocator.free(img.pix);
    var vec: FeatVec = undefined;
    if (!regionFeature(&img, .{ .x = 0, .y = 0, .w = @intCast(img.width), .h = @intCast(img.height) }, &vec)) return false;
    list.vecs.append(list.allocator, vec) catch return false;
    return true;
}

fn buildServantFeatures(alloc: std.mem.Allocator, ctx: *context.Context, srows: []const tables.ServantListRow, inv: *const formations.Inventory) FeatureCandidates {
    var out = FeatureCandidates.init(alloc);
    for (srows) |*row| {
        if (!inv.servants.contains(row.id)) continue;
        const start = out.vecs.items.len;
        var stems = std.mem.splitScalar(u8, row.images_raw, ',');
        while (stems.next()) |stem| {
            if (stem.len == 0) continue;
            const name = std.fmt.allocPrint(alloc, "servant_card_cn/{s}", .{stem}) catch continue;
            defer alloc.free(name);
            _ = appendTemplateFeature(ctx, &out, name);
        }
        const count = out.vecs.items.len - start;
        if (count > 0) out.groups.append(alloc, .{ .id = row.id, .start = start, .count = count }) catch {};
    }
    return out;
}

fn buildEquipFeatures(alloc: std.mem.Allocator, ctx: *context.Context, erows: []const tables.EquipListRow, inv: *const formations.Inventory) FeatureCandidates {
    var out = FeatureCandidates.init(alloc);
    for (erows) |*row| {
        if (!inv.equips.contains(row.id)) continue;
        const start = out.vecs.items.len;
        var stems = std.mem.splitScalar(u8, row.images_raw, ',');
        while (stems.next()) |stem| {
            if (stem.len == 0) continue;
            const name = std.fmt.allocPrint(alloc, "equipfaces_cn/{s}", .{stem}) catch continue;
            defer alloc.free(name);
            _ = appendTemplateFeature(ctx, &out, name);
        }
        const count = out.vecs.items.len - start;
        if (count > 0) out.groups.append(alloc, .{ .id = row.id, .start = start, .count = count }) catch {};
    }
    return out;
}

const servant_offsets = [_][2]i32{
    .{ 0, 0 },  .{ 1, 0 },  .{ 2, 0 },
    .{ 0, -1 }, .{ 1, -1 }, .{ 2, -1 },
    .{ 0, 1 },  .{ 1, 1 },  .{ 2, 1 },
};
const equip_offsets = [_][2]i32{
    .{ 0, 0 }, .{ -1, 0 }, .{ 1, 0 }, .{ 0, -1 }, .{ 0, 1 },
};

fn bestFeatureMatch(
    ctx: *context.Context,
    cands: *const FeatureCandidates,
    base: Rect,
    offsets: []const [2]i32,
) BestFeature {
    var out = BestFeature{};
    if (cands.groups.items.len == 0) return out;
    const img = ctx.frame() orelse return out;
    var variants: [9]FeatVec = undefined;
    var nv: usize = 0;
    for (offsets) |off| {
        if (nv >= variants.len) break;
        const r = Rect{ .x = base.x + off[0], .y = base.y + off[1], .w = base.w, .h = base.h };
        if (regionFeature(img, r, &variants[nv])) nv += 1;
    }
    if (nv == 0) return out;
    for (cands.groups.items) |g| {
        var best_group: f32 = -1.0;
        var vi = g.start;
        while (vi < g.start + g.count) : (vi += 1) {
            const a = &cands.vecs.items[vi];
            var vo: usize = 0;
            while (vo < nv) : (vo += 1) {
                var dot: f32 = 0;
                const b = &variants[vo];
                var k: usize = 0;
                while (k < feat_dim) : (k += 1) dot += a[k] * b[k];
                if (dot > best_group) best_group = dot;
            }
        }
        if (best_group > out.score) {
            out.second = out.score;
            out.score = best_group;
            out.id = g.id;
        } else if (best_group > out.second) {
            out.second = best_group;
        }
    }
    return out;
}

fn servantCardCrop(slot: Rect) Rect {
    // 编队卡 ROI 沿用旧 MaaFgo 几何（185x184，槽位 y+64）；模板已换成 CN 卡面
    // servant_card_cn（360x509 JPG），特征比对按固定尺寸抽取，ROI 待真机复核。
    return .{ .x = slot.x, .y = slot.y + 64, .w = 185, .h = 184 };
}

fn equipCardCrop(slot: Rect) Rect {
    // 确认/编辑页 CE 卡面区域 187x82；equipfaces_cn 模板（150x68）是其中居中裁剪，
    // 对齐偏移 x+18、y+7，真机三槽逐一像素对齐复核。
    return .{ .x = slot.x + 18, .y = slot.y + 7, .w = 150, .h = 68 };
}

/// 空礼装槽判定：只看 CE 卡面区域（150x68），空槽为低饱和灰色占位（std≈12/通道差≈35），
/// 已装备卡面 std≥28、通道差≥79；不能用包含下方数值栏的整槽 187x120 矩形。
pub fn equipSlotEmpty(ctx: *context.Context, slot: Rect) bool {
    return slotEmpty(ctx, equipCardCrop(slot), 22, 55);
}

fn switchTabVerified(ctx: *context.Context, detect: *detect_mod.Detect, slot: u8) bool {
    if (detect.getTeamIndex()) |cur| {
        if (cur + 1 == @as(i32, slot)) return true;
    }
    keys.tapCenter(ctx, keys.teamTabRect(@as(usize, slot - 1)));
    var tries: usize = 0;
    while (tries < 8) : (tries += 1) {
        _ = ctx.sleepMs(220);
        _ = ctx.refresh() catch return false;
        if (detect.getTeamIndex()) |cur| {
            if (cur + 1 == @as(i32, slot)) {
                // 页签指示会立即切换，但卡面有淡入/加载动画；等到卡面稳定后再读取，避免读到上一栏内容。
                _ = ctx.sleepMs(950);
                _ = ctx.refresh() catch return false;
                if (detect.getTeamIndex()) |cur2| {
                    if (cur2 + 1 == @as(i32, slot)) return true;
                }
                continue;
            }
        }
    }
    ctx.logf("error", "切换游戏编队栏 {d} 失败（无法确认当前栏号），读取/写入中止", .{slot});
    return false;
}

fn detectSupportSlotOnPage(ctx: *context.Context) ?usize {
    // 注意：卡面还有红色 +20% 绊加成图标，support_mark 会在那里产生约 0.07-0.09 的误匹配。
    // 真正 +助战 标记分数应显著更低；先取六格最低分再阈值判定，避免误把第 1 格当助战位。
    var best_idx: ?usize = null;
    var best_score: f64 = 1.0;
    for (servant_slots, 0..) |slot, i| {
        const info = ctx.matchInfoQuiet("bond_fill/support_mark", slot, 1.0);
        ctx.techLogf("debug", "support_mark 槽位 {d} score={d:.4}", .{ i + 1, info.score });
        if (info.score < best_score) {
            best_score = info.score;
            best_idx = i;
        }
    }
    if (best_idx != null and best_score <= 0.05) return best_idx;
    // OCR 兜底：单行 rec 只取卡片中部区域（空助战位在此显示「支援」，真机已复核）
    for (servant_slots, 0..) |slot, i| {
        if (hasText(ctx, .{ .x = slot.x, .y = slot.y + 110, .w = slot.w, .h = 70 }, &.{ "助战", "支援" })) return i;
    }
    return null;
}

/// 读取游戏内 10 个编队栏到 cfg_out（覆盖 slots；保留 configure 名称）。
pub fn importFromGame(ctx: *context.Context, cfg_out: *formations.Config) bool {
    const alloc = ctx.deps.allocator;
    if (!refreshOk(ctx)) {
        ctx.log("error", "读取编队：抓帧失败");
        return false;
    }
    if (!onConfirmPage(ctx) and !onEditPage(ctx)) {
        ctx.log("error", "读取编队需要停在游戏「队伍确认」或「编队编辑」页面（当前界面未识别），请打开编成界面后重试");
        return false;
    }
    var inv = formations.loadInventory(alloc, ctx.deps.io);
    defer inv.deinit();
    if (!inv.servants_ready) {
        ctx.log("error", "读取编队需要本地从者库存（servant_inventory.json 且 scan_complete=true）；请先运行「构建从者库」");
        return false;
    }
    if (!inv.equips_ready) {
        ctx.log("warn", "本地礼装库存未就绪（servant_inventory_equips.json），本次读取仅识别从者，礼装留空");
    }
    const srows_opt = tables.loadServantList(alloc) catch null;
    defer if (srows_opt) |rows| alloc.free(rows);
    const srows: []const tables.ServantListRow = if (srows_opt) |rows| rows else &.{};
    const erows_opt = tables.loadEquipList(alloc) catch null;
    defer if (erows_opt) |rows| alloc.free(rows);
    const erows: []const tables.EquipListRow = if (erows_opt) |rows| rows else &.{};

    var serv_feats = buildServantFeatures(alloc, ctx, srows, &inv);
    defer serv_feats.deinit();
    var equip_feats = buildEquipFeatures(alloc, ctx, erows, &inv);
    defer equip_feats.deinit();
    ctx.logf("info", "读取编队候选特征：从者 {d} 组/{d} 模板、礼装 {d} 组/{d} 模板（库存过滤）", .{ serv_feats.groups.items.len, serv_feats.vecs.items.len, equip_feats.groups.items.len, equip_feats.vecs.items.len });
    if (serv_feats.groups.items.len == 0) {
        ctx.log("error", "读取编队：库存中没有可匹配的从者模板，请检查库存文件");
        return false;
    }

    var detect = detect_mod.Detect.init(ctx);
    defer detect.deinit();
    var tmp: formations.Config = cfg_out.*;
    var total_servants: usize = 0;
    var total_equips: usize = 0;
    var tabs_ok: usize = 0;

    var slot: u8 = 1;
    while (slot <= formations.formation_count) : (slot += 1) {
        if (ctx.isCancelled()) return false;
        if (!refreshOk(ctx)) return false;
        if (!switchTabVerified(ctx, &detect, slot)) return false;
        if (!refreshOk(ctx)) return false;
        const f = tmp.get(slot) orelse return false;
        var support_idx: ?usize = detectSupportSlotOnPage(ctx);
        var tab_servants: usize = 0;
        var tab_equips: usize = 0;
        for (0..formations.slot_count) |i| {
            var sl = formations.OwnedSlot{};
            if (support_idx != null and support_idx.? == i) {
                sl.support = true;
                f.slots[i] = sl;
                continue;
            }
            // 空槽快速判定后仍尝试模板；模板命中阈值拒绝空槽。
            const s_slot = servant_slots[i];
            var best_id: []const u8 = "";
            if (serv_feats.groups.items.len > 0) {
                const best = bestFeatureMatch(ctx, &serv_feats, servantCardCrop(s_slot), &servant_offsets);
                if (best.id.len > 0 and best.score >= feature_threshold and best.score - best.second >= feature_margin) {
                    best_id = best.id;
                    ctx.techLogf("info", "读取编队栏 {d} 槽位 {d} 从者 {s} score={d:.3} second={d:.3}", .{ slot, i + 1, best.id, best.score, best.second });
                } else if (best.id.len > 0) {
                    ctx.techLogf("info", "读取编队栏 {d} 槽位 {d} 从者低置信 {s} score={d:.3} second={d:.3}，留空", .{ slot, i + 1, best.id, best.score, best.second });
                }
            }
            if (best_id.len > 0) {
                // 校验无重复从者（同名从者不能编入同队两个槽位）
                var dup = false;
                for (0..i) |j| {
                    if (!f.slots[j].support and std.mem.eql(u8, f.slots[j].servant(), best_id)) {
                        dup = true;
                        break;
                    }
                }
                if (!dup) {
                    sl.setServant(best_id);
                    tab_servants += 1;
                }
            } else if (!slotEmpty(ctx, s_slot, 25, 6)) {
                ctx.logf("warn", "读取编队：编队 {d} 槽位 {d} 从者未能高置信识别，留空（不猜测）", .{ slot, i + 1 });
            }
            // 礼装（助战格跳过；空礼装/未就绪留空）
            if (inv.equips_ready and equip_feats.groups.items.len > 0) {
                const e_slot = equip_slots[i];
                const ebest = bestFeatureMatch(ctx, &equip_feats, equipCardCrop(e_slot), &equip_offsets);
                if (ebest.id.len > 0 and ebest.score >= feature_threshold and ebest.score - ebest.second >= feature_margin) {
                    sl.setEquip(ebest.id);
                    tab_equips += 1;
                    ctx.techLogf("info", "读取编队栏 {d} 槽位 {d} 礼装 {s} score={d:.3} second={d:.3}", .{ slot, i + 1, ebest.id, ebest.score, ebest.second });
                } else if (ebest.id.len > 0) {
                    ctx.techLogf("info", "读取编队栏 {d} 槽位 {d} 礼装低置信 {s} score={d:.3} second={d:.3}，留空", .{ slot, i + 1, ebest.id, ebest.score, ebest.second });
                }
            }
            f.slots[i] = sl;
        }
        if (support_idx == null) {
            // 页面没有识别到助战位时按默认第三格标记，保持编队模型有效
            support_idx = 2;
            f.slots[2] = .{ .support = true };
        }
        total_servants += tab_servants;
        total_equips += tab_equips;
        tabs_ok += 1;
        ctx.logf("info", "读取游戏编队栏 {d}：从者 {d}、礼装 {d}（{s}）", .{ slot, tab_servants, tab_equips, if (support_idx != null) "含助战位" else "无可见助战位" });
    }
    if (tabs_ok != formations.formation_count) return false;
    formations.validateConfig(&tmp) catch |err| {
        ctx.logf("error", "读取编队结果校验失败（{s}），不保存", .{@errorName(err)});
        return false;
    };
    cfg_out.* = tmp;
    ctx.logf("info", "游戏编队读取完成：{d} 栏，共识别从者 {d}、礼装 {d}", .{ tabs_ok, total_servants, total_equips });
    return true;
}

fn clearExistingEquipSlot(ctx: *context.Context, slot: Rect) bool {
    tapRect(ctx, slot, "点击已有礼装槽");
    _ = ctx.sleepMs(900);
    if (!refreshOk(ctx)) return false;
    // 空槽点击后可能仍停留编辑页：无需卸下。
    if (onEditPage(ctx)) return true;
    // 最大密度列表中「解除」按钮缩略图与模板有缩放差异（真机 0.145 左右），
    // 不能用 0.06 的全局按钮阈值；用 0.22 留余量并在失败时 fail-closed。
    if (!tapHitTh(ctx, "bond_fill/unequip", unequip_roi, "卸下礼装", 0.22)) {
        ctx.log("warn", "已有礼装槽未识别到「解除」按钮，放弃清理");
        returnFromSelection(ctx);
        return false;
    }
    _ = ctx.sleepMs(500);
    if (!refreshOk(ctx)) return false;
    if (onEditPage(ctx)) return true;
    if (!tapHit(ctx, "bond_fill/equip_confirm", equip_confirm_roi, "确认卸下")) {
        ctx.log("warn", "解除礼装后未找到「决定」按钮");
        returnFromSelection(ctx);
        return false;
    }
    for (0..8) |_| {
        _ = ctx.sleepMs(300);
        if (!refreshOk(ctx)) return false;
        if (onEditPage(ctx)) return equipSlotEmpty(ctx, slot);
    }
    ctx.log("warn", "解除礼装后未返回编队编辑页");
    return false;
}

/// 从者选择列表：遍历该从者全部头像模板（灵基肖像/再临阶段可能是任意变体），从列表顶部向下按页查找。
fn chooseServantFromList(ctx: *context.Context, images_raw: []const u8, max_swipes: usize) bool {
    if (!ensureListReady(ctx, false)) return false;
    if (!scrollListToTop(ctx)) return false;
    const alloc = ctx.deps.allocator;
    var names: std.ArrayList([]u8) = .empty;
    defer {
        for (names.items) |n| alloc.free(n);
        names.deinit(alloc);
    }
    var it = std.mem.splitScalar(u8, images_raw, ',');
    while (it.next()) |stem| {
        if (stem.len == 0) continue;
        const name = std.fmt.allocPrint(alloc, "servant_face_cn/{s}", .{stem}) catch continue;
        names.append(alloc, name) catch alloc.free(name);
    }
    if (names.items.len == 0) return false;
    var swipes: usize = 0;
    while (swipes <= max_swipes and !ctx.isCancelled()) : (swipes += 1) {
        if (!refreshOk(ctx)) return false;
        // 同一帧内遍历全部变体取最低分（避免先命中的弱变体/近似卡面误点）：
        // 若点选后未返回编辑页（例如点到「编成中」不可选卡片），再尝试次优候选。
        while (names.items.len > 0 and !ctx.isCancelled()) {
            var best_i: usize = 0;
            var best_score: f64 = 2.0;
            var best_x: i32 = 0;
            var best_y: i32 = 0;
            for (names.items, 0..) |name, idx| {
                var info = ctx.matchResizedInfo(name, 96, 96, list_roi, face_th);
                if (info.score >= face_th) {
                    const info_large = ctx.matchResizedInfo(name, 158, 158, list_roi, face_th);
                    if (info_large.score < info.score) info = info_large;
                }
                if (info.score < best_score) {
                    best_score = info.score;
                    best_x = info.hit.x;
                    best_y = info.hit.y;
                    best_i = idx;
                }
                if (best_score <= 0.13) break;
            }
            if (best_score >= face_th) break;
            const picked = names.swapRemove(best_i);
            defer alloc.free(picked);
            const n = vision.toNormalized(best_x, best_y);
            ctx.tap(n.x, n.y) catch return false;
            // 点选后等待返回编辑页（淡出动画偶尔超过 700ms）。
            for (0..10) |_| {
                _ = ctx.sleepMs(300);
                if (!refreshOk(ctx)) continue;
                if (onEditPage(ctx)) {
                    ctx.logf("info", "从者列表命中选择 {s} score={d:.3}", .{ picked, best_score });
                    return true;
                }
            }
            ctx.logf("warn", "点选从者 {s} (score={d:.3}) 后未返回编辑页，尝试其他候选", .{ picked, best_score });
            if (!refreshOk(ctx)) return false;
        }
        if (ctx.isCancelled()) return false;
        const s = vision.toNormalized(600, 660);
        const e = vision.toNormalized(600, 350);
        ctx.swipeHold(s.x, s.y, e.x, e.y, 350, 120) catch {};
        _ = ctx.sleepMs(500);
    }
    return false;
}

fn selectServantForSlot(ctx: *context.Context, srows: []const tables.ServantListRow, slot_roi: Rect, slot_i: usize, servant_id: []const u8) bool {
    const row = tables.findServantListById(srows, servant_id) orelse {
        ctx.logf("warn", "编队应用中槽位 {d} 从者 ID {s} 不在图鉴表", .{ slot_i + 1, servant_id });
        return false;
    };
    if (firstTemplateStem(row.images_raw).len == 0) return false;
    tapRect(ctx, slot_roi, "选择从者槽");
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx)) return false;
    // 若仍停留在弹窗（如“解除”确认），先取消/退出；非选择列表时不要盲选。
    if (onEditPage(ctx)) {
        ctx.log("warn", "点击从者槽后未进入选择列表");
        return false;
    }
    if (!chooseServantFromList(ctx, row.images_raw, 60)) {
        ctx.logf("warn", "选择列表未找到目标从者 {s}", .{servant_id});
        returnFromSelection(ctx);
        return false;
    }
    _ = refreshOk(ctx);
    return onEditPage(ctx);
}

fn selectEquipForSlot(ctx: *context.Context, erows: []const tables.EquipListRow, slot_roi: Rect, slot_i: usize, equip_id: []const u8) bool {
    const row = tables.findEquipListById(erows, equip_id) orelse {
        ctx.logf("warn", "编队应用中槽位 {d} 礼装 ID {s} 不在图鉴表", .{ slot_i + 1, equip_id });
        return false;
    };
    const stem = firstTemplateStem(row.images_raw);
    if (stem.len == 0) return false;
    const tpl = std.fmt.allocPrint(ctx.deps.allocator, "EquipFaces/list/{s}", .{stem}) catch return false;
    defer ctx.deps.allocator.free(tpl);
    // 旧礼装已在 applyLineup 预清理阶段卸下；这里点槽进入概念礼装选择页，直接选目标礼装并点决定。
    tapRect(ctx, slot_roi, "选择礼装槽");
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx)) return false;
    if (onEditPage(ctx)) {
        ctx.log("warn", "点击礼装槽后未进入选择列表");
        return false;
    }
    if (!applyEquipFilter(ctx, row.rarity, row.filter_tag)) {
        ctx.logf("warn", "礼装筛选失败（{d}星 + {s}），放弃槽位 {d}", .{ row.rarity, row.filter_tag, slot_i + 1 });
        returnFromSelection(ctx);
        return false;
    }
    if (!chooseFromListByTemplate(ctx, tpl, true, 110)) {
        ctx.logf("warn", "选择列表未找到目标礼装 {s}", .{equip_id});
        returnFromSelection(ctx);
        return false;
    }
    // 点选礼装后：部分界面直接装备并返回编辑页；否则需按信息面板「决定」按钮。
    for (0..5) |_| {
        _ = ctx.sleepMs(300);
        if (!refreshOk(ctx)) return false;
        if (onEditPage(ctx)) {
            if (equipSlotEmpty(ctx, slot_roi)) {
                ctx.logf("warn", "编队槽位 {d} 选择礼装后槽位仍为空", .{slot_i + 1});
                return false;
            }
            ctx.logf("info", "编队槽位 {d} 已装备礼装 {s}", .{ slot_i + 1, equip_id });
            return true;
        }
    }
    if (!tapHit(ctx, "bond_fill/equip_confirm", equip_confirm_roi, "确认装备礼装")) {
        ctx.log("warn", "概念礼装选择页未找到决定按钮");
        returnFromSelection(ctx);
        return false;
    }
    for (0..8) |_| {
        _ = ctx.sleepMs(300);
        if (!refreshOk(ctx)) return false;
        if (onEditPage(ctx)) {
            if (equipSlotEmpty(ctx, slot_roi)) {
                ctx.logf("warn", "编队槽位 {d} 确认礼装后槽位仍为空", .{slot_i + 1});
                return false;
            }
            ctx.logf("info", "编队槽位 {d} 已装备礼装 {s}", .{ slot_i + 1, equip_id });
            return true;
        }
    }
    ctx.log("warn", "装备礼装后未返回编队编辑页");
    return false;
}

/// 判断当前队伍确认页（已切到目标编队栏）的从者/礼装是否已与目标编队完全一致。
/// 任一槽位识别低置信、支持位不一致或无法确认时返回 false（绝不据此跳过写入）。
fn currentTabMatches(
    ctx: *context.Context,
    lineup: *const formations.OwnedFormation,
    serv_feats: *const FeatureCandidates,
    equip_feats: *const FeatureCandidates,
) bool {
    if (!refreshOk(ctx) or !onConfirmPage(ctx)) return false;
    const lineup_support = lineup.supportIndex() orelse return false;
    const game_support = detectSupportSlotOnPage(ctx) orelse {
        ctx.log("info", "编队比对：未识别到助战位，按不匹配处理");
        return false;
    };
    if (game_support != lineup_support) {
        ctx.logf("info", "编队比对：助战位不一致（游戏第 {d} 格 / 配置第 {d} 格）", .{ game_support + 1, lineup_support + 1 });
        return false;
    }
    for (0..formations.slot_count) |i| {
        if (i == lineup_support) continue;
        if (ctx.isCancelled()) return false;
        const want_s = lineup.slots[i].servant();
        if (want_s.len > 0) {
            if (serv_feats.groups.items.len == 0) return false;
            const cur = bestFeatureMatch(ctx, serv_feats, servantCardCrop(servant_slots[i]), &servant_offsets);
            const s_ok = cur.id.len > 0 and cur.score >= feature_threshold and cur.score - cur.second >= feature_margin and std.mem.eql(u8, cur.id, want_s);
            ctx.logf("info", "编队比对槽位 {d} 从者 {s}：识别 {s} score={d:.3} second={d:.3} -> {s}", .{ i + 1, want_s, cur.id, cur.score, cur.second, if (s_ok) "一致" else "不一致" });
            if (!s_ok) return false;
        } else if (!slotEmpty(ctx, servant_slots[i], 25, 6)) return false;
        const want_e = lineup.slots[i].equip();
        if (want_e.len > 0) {
            if (equip_feats.groups.items.len == 0) return false;
            const cur_e = bestFeatureMatch(ctx, equip_feats, equipCardCrop(equip_slots[i]), &equip_offsets);
            const e_ok = cur_e.id.len > 0 and cur_e.score >= feature_threshold and cur_e.score - cur_e.second >= feature_margin and std.mem.eql(u8, cur_e.id, want_e);
            ctx.logf("info", "编队比对槽位 {d} 礼装 {s}：识别 {s} score={d:.3} second={d:.3} -> {s}", .{ i + 1, want_e, cur_e.id, cur_e.score, cur_e.second, if (e_ok) "一致" else "不一致" });
            if (!e_ok) return false;
        } else if (!equipSlotEmpty(ctx, equip_slots[i])) return false;
    }
    return true;
}

/// 在队伍确认页切到目标编队栏并写入指定阵容（跳过助战位），核对 COST 后提交。
pub fn applyLineup(ctx: *context.Context, game_slot: u8, lineup: *const formations.OwnedFormation) ApplyFailure!void {
    if (ctx.isCancelled()) return error.Cancelled;
    if (game_slot < 1 or game_slot > formations.formation_count) return error.TabSwitchFailed;
    if (!refreshOk(ctx)) return error.NotAtFormationPage;
    if (!onConfirmPage(ctx)) {
        ctx.log("error", "应用编队失败：当前不在队伍确认页");
        return error.NotAtFormationPage;
    }
    var detect = detect_mod.Detect.init(ctx);
    defer detect.deinit();
    if (!switchTabVerified(ctx, &detect, game_slot)) return error.TabSwitchFailed;
    if (!refreshOk(ctx)) return error.NotAtFormationPage;
    if (ctx.isCancelled()) return error.Cancelled;

    // 助战位核对：游戏页识别到的助战标记必须与编队配置的助战位一致（允许页面未识别时按配置跳过）。
    const lineup_support = lineup.supportIndex() orelse {
        ctx.log("error", "应用编队失败：编队配置未标记助战位");
        return error.SupportSlotMismatch;
    };
    if (detectSupportSlotOnPage(ctx)) |game_support| {
        if (game_support != lineup_support) {
            ctx.logf("error", "应用编队失败：游戏助战位在第 {d} 格，编队配置在第 {d} 格", .{ game_support + 1, lineup_support + 1 });
            return error.SupportSlotMismatch;
        }
    } else {
        ctx.logf("warn", "编队页未识别到助战标记，按配置助战位第 {d} 格跳过", .{lineup_support + 1});
    }

    const alloc = ctx.deps.allocator;
    const srows_opt = tables.loadServantList(alloc) catch null;
    defer if (srows_opt) |rows| alloc.free(rows);
    const srows: []const tables.ServantListRow = if (srows_opt) |rows| rows else &.{};
    const erows_opt = tables.loadEquipList(alloc) catch null;
    defer if (erows_opt) |rows| alloc.free(rows);
    const erows: []const tables.EquipListRow = if (erows_opt) |rows| rows else &.{};
    var inv = formations.loadInventory(alloc, ctx.deps.io);
    defer inv.deinit();
    var serv_feats = buildServantFeatures(alloc, ctx, srows, &inv);
    defer serv_feats.deinit();
    var equip_feats = buildEquipFeatures(alloc, ctx, erows, &inv);
    defer equip_feats.deinit();
    if (currentTabMatches(ctx, lineup, &serv_feats, &equip_feats)) {
        ctx.logf("info", "编队栏 {d} 已是目标编队「{s}」，跳过写入", .{ game_slot, lineup.nameSlice() });
        return;
    }

    // 进入编辑页
    if (!tapHit(ctx, "bond_fill/config_change", confirm_btn_roi, "配置变更")) return error.EditEnterFailed;
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx) or !onEditPage(ctx)) {
        ctx.log("error", "应用编队失败：未能进入编队编辑页");
        return error.EditEnterFailed;
    }

    // 先卸下本队非助战槽位的旧礼装，避免目标礼装仍被同队其他槽位占用（例如黄金相扑原来在 2 号位，
    // 逐个槽位顺序替换时 1 号位在礼装选择列表里找不到它）。
    for (0..formations.slot_count) |i| {
        if (i == lineup_support) continue;
        if (!refreshOk(ctx) or !onEditPage(ctx)) {
            abortSafely(ctx);
            return error.SlotReplaceFailed;
        }
        const e_slot = equip_slots[i];
        if (!equipSlotEmpty(ctx, e_slot)) {
            if (!clearExistingEquipSlot(ctx, e_slot) or !refreshOk(ctx) or !onEditPage(ctx)) {
                ctx.logf("warn", "预清理槽位 {d} 旧礼装失败", .{i + 1});
                abortSafely(ctx);
                return error.SlotReplaceFailed;
            }
        }
    }

    for (0..formations.slot_count) |i| {
        if (ctx.isCancelled()) {
            abortSafely(ctx);
            return error.Cancelled;
        }
        if (i == lineup_support) continue;
        if (!refreshOk(ctx) or !onEditPage(ctx)) {
            abortSafely(ctx);
            return error.SlotReplaceFailed;
        }
        // 从者位：当前槽位已是目标从者时跳过（该从者在选择列表中会显示「解除」覆盖层，模板匹配会失败）
        const s_slot = servant_slots[i];
        if (lineup.slots[i].servant_len > 0) {
            var already_target = false;
            if (serv_feats.groups.items.len > 0) {
                const cur = bestFeatureMatch(ctx, &serv_feats, servantCardCrop(s_slot), &servant_offsets);
                if (cur.id.len > 0 and cur.score >= feature_threshold and cur.score - cur.second >= feature_margin and std.mem.eql(u8, cur.id, lineup.slots[i].servant())) {
                    already_target = true;
                    ctx.logf("info", "编队槽位 {d} 已是目标从者 {s}，跳过替换", .{ i + 1, cur.id });
                }
            }
            if (!already_target) {
                if (!selectServantForSlot(ctx, srows, s_slot, i, lineup.slots[i].servant())) {
                    abortSafely(ctx);
                    return error.SlotReplaceFailed;
                }
            }
        } else {
            // 空槽配置：不替换已有从者（保持原样并警告）
            ctx.logf("warn", "编队槽位 {d} 未配置从者，保留游戏当前从者", .{i + 1});
        }
        if (!refreshOk(ctx) or !onEditPage(ctx)) {
            abortSafely(ctx);
            return error.SlotReplaceFailed;
        }
        // 礼装位（缺失/列表找不到礼装时按告警留空继续，不放弃整套编队）
        const e_slot = equip_slots[i];
        if (lineup.slots[i].equip_len > 0) {
            if (!selectEquipForSlot(ctx, erows, e_slot, i, lineup.slots[i].equip())) {
                ctx.logf("warn", "编队槽位 {d} 礼装 {s} 未能装备（可能未持有或选择列表未找到），留空继续", .{ i + 1, lineup.slots[i].equip() });
                if (!refreshOk(ctx) or !onEditPage(ctx)) {
                    returnFromSelection(ctx);
                    _ = refreshOk(ctx);
                    if (!onEditPage(ctx)) {
                        abortSafely(ctx);
                        return error.SlotReplaceFailed;
                    }
                }
            }
        }
        // 目标礼装为空：预清理阶段已卸下旧礼装，保持空槽即可。
        if (!refreshOk(ctx) or !onEditPage(ctx)) {
            abortSafely(ctx);
            return error.SlotReplaceFailed;
        }
    }
    if (ctx.isCancelled()) {
        abortSafely(ctx);
        return error.Cancelled;
    }
    if (!refreshOk(ctx) or !onEditPage(ctx)) {
        abortSafely(ctx);
        return error.SlotReplaceFailed;
    }
    const cost = readCost(ctx) orelse {
        ctx.log("error", "应用编队失败：COST 无法读取，放弃提交");
        abortSafely(ctx);
        return error.CostUnknown;
    };
    if (cost.used > cost.max) {
        ctx.logf("error", "应用编队失败：COST 超限 {d}/{d}，放弃提交", .{ cost.used, cost.max });
        abortSafely(ctx);
        return error.CostExceeded;
    }
    if (!tapHit(ctx, "bond_fill/formation_confirm", decide_btn_roi, "编队决定")) {
        abortSafely(ctx);
        return error.CommitFailed;
    }
    _ = ctx.sleepMs(1200);
    if (!refreshOk(ctx) or !onConfirmPage(ctx)) {
        ctx.log("error", "应用编队：提交后未确认回到队伍确认页");
        return error.CommitFailed;
    }
    ctx.logf("info", "编队应用成功（COST {d}/{d}）", .{ cost.used, cost.max });
}

/// 调用游戏内置「自动编队」按钮并处理确认弹窗，验证页面出现己方卡后返回 true。
pub fn useBuiltinAutoFormation(ctx: *context.Context) bool {
    if (ctx.isCancelled()) return false;
    if (!refreshOk(ctx) or !onConfirmPage(ctx)) {
        ctx.log("error", "游戏内置自动编队：当前不在队伍确认页");
        return false;
    }
    const btn = ctx.match("settle/auto_formation_btn", detect_interlude.auto_formation_btn_roi, 0.10);
    if (btn.found) {
        keys.tapCenter(ctx, .{ .x = btn.x, .y = btn.y, .w = 1, .h = 1 });
    } else if (detect_interlude.hasAutoFormation(ctx)) {
        keys.tapCenter(ctx, detect_interlude.auto_formation);
    } else {
        ctx.log("error", "游戏内置自动编队：未找到「自动编队」按钮");
        return false;
    }
    _ = ctx.sleepMs(800);
    var popup_tries: usize = 0;
    while (popup_tries < 10) : (popup_tries += 1) {
        if (ctx.isCancelled()) return false;
        if (!refreshOk(ctx)) return false;
        if (detect_interlude.hasAutoFormationConfirm(ctx)) {
            const hit = detect_interlude.findAutoFormationConfirmBtn(ctx);
            if (hit.hit.found) {
                keys.tapCenter(ctx, .{ .x = hit.hit.x, .y = hit.hit.y, .w = 1, .h = 1 });
            } else {
                keys.tapCenter(ctx, detect_interlude.auto_formation_button);
            }
            _ = ctx.sleepMs(800);
            continue;
        }
        break;
    }
    const start = @as(i64, @intCast(@divTrunc(std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds(), 1_000_000)));
    var stable: usize = 0;
    while (!ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        if (detect_interlude.hasAutoFormationConfirm(ctx)) {
            const hit = detect_interlude.findAutoFormationConfirmBtn(ctx);
            if (hit.hit.found) {
                keys.tapCenter(ctx, .{ .x = hit.hit.x, .y = hit.hit.y, .w = 1, .h = 1 });
                _ = ctx.sleepMs(700);
                continue;
            }
        }
        // 检查是否仍有空战士卡：前 3 格至少 1 个非空（通过灰度方差粗判）
        var nonempty: usize = 0;
        for (servant_slots[0..3]) |slot_roi| {
            if (!slotEmpty(ctx, slot_roi, 25, 6)) nonempty += 1;
        }
        if (nonempty >= 1) {
            stable += 1;
            if (stable >= 2 and onConfirmPage(ctx)) return true;
        } else {
            stable = 0;
        }
        const now_ms = @as(i64, @intCast(@divTrunc(std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds(), 1_000_000)));
        if (now_ms - start > 15_000) break;
        _ = ctx.sleepMs(500);
    }
    ctx.log("error", "游戏内置自动编队：等待编成结果超时或页面异常");
    return false;
}
