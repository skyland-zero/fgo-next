//! 编队界面自动化：读取游戏内已有编队、写入指定阵容、调用游戏内置自动编队。
//!
//! 纪律：所有点击均由模板命中中心 / OCR 区域派生；未知界面或识别失败一律
//! fail-closed（不提交半成品、不盲点）。读取编队只读游戏，不修改游戏数据。

const std = @import("std");
const context = @import("fgo_next").context;
const list_scale = @import("list_scale.zig");
const detect_mod = @import("detect.zig");
const detect_interlude = @import("detect_interlude.zig");
const vision = @import("fgo_next").vision;
const keys = @import("keys.zig");
const formations = @import("formations.zig");
const tables = @import("tables.zig");
const equip_face = @import("equip_face.zig");
const servant_face = @import("servant_face.zig");
const servant_engine = @import("servant_engine.zig");

const Rect = vision.Rect;
const full = Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 };

// 编队页关键按钮（决定/配置变更/卸下等）真匹配约 0.002~0.017；0.14 过松会把
// 礼装选择页的其它蓝色按钮（约 0.12）误判为编辑页「决定」，收紧到 0.06。
const th: f64 = 0.06;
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

const CostInfo = struct { used: i64, max: i64 };

fn parseCostText(text: []const u8) ?CostInfo {
    var slash: ?usize = null;
    for (text, 0..) |c, idx| {
        if (c == '/' or c == '／') {
            slash = idx;
            break;
        }
    }
    const s = slash orelse return null;
    var used: i64 = 0;
    var max: i64 = 0;
    var u_digits: usize = 0;
    var m_digits: usize = 0;
    for (text[0..s]) |c| {
        if (c >= '0' and c <= '9') {
            used = used * 10 + (c - '0');
            u_digits += 1;
        }
    }
    for (text[s + 1 ..]) |c| {
        if (c >= '0' and c <= '9') {
            max = max * 10 + (c - '0');
            m_digits += 1;
        } else if (m_digits > 0) break;
    }
    if (u_digits == 0 or m_digits == 0 or max <= 0 or used > max) return null;
    return .{ .used = used, .max = max };
}

fn readCost(ctx: *context.Context) ?CostInfo {
    // 编辑页/确认页数字字体与背景不同，OCR 偶发把 "/" 认成全角或整行空读；重试并记录原文便于校准。
    for (0..3) |attempt| {
        if (attempt > 0) {
            _ = ctx.sleepMs(400);
            _ = ctx.refresh() catch {};
        }
        const text = ctx.ocrText(cost_roi) catch |err| {
            ctx.logf("warn", "COST OCR 调用失败（第 {d} 次）：{s}", .{ attempt + 1, @errorName(err) });
            continue;
        };
        defer ctx.deps.allocator.free(text);
        if (parseCostText(text)) |c| {
            ctx.techLogf("debug", "COST OCR 命中 [{s}] -> {d}/{d}", .{ text, c.used, c.max });
            return c;
        }
        ctx.logf("warn", "COST OCR 解析失败（第 {d} 次）：原文=[{s}]", .{ attempt + 1, text });
    }
    return null;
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
    if (!want_large) return list_scale.ensureFinestList(ctx);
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
/// 模板来自 MaaFgo（AGPL-3.0，已登记 games/fgo/templates/README.md）。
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
    const filter_bar_roi = Rect{ .x = 0, .y = 590, .w = 1280, .h = 100 };
    var opened = false;
    for (0..2) |_| {
        if (!refreshOk(ctx)) return false;
        if (ctx.matchInfoQuiet("inventory/filter_reset", filter_bar_roi, filter_th).hit.found) {
            opened = true;
            break;
        }
        tapRect(ctx, filter_toggle, "打开礼装筛选");
        _ = ctx.sleepMs(1000);
        if (!refreshOk(ctx)) return false;
        if (ctx.matchInfoQuiet("inventory/filter_reset", filter_bar_roi, filter_th).hit.found) {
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

// 概念礼装选择列表（最密排每行 8 张）颜色特征扫描：实机校准横带 (x=106+140*col,
// w=110,h=42)；模板 EquipFaces/list/f_*.png (147x56) 与横带同构，统一缩到 48x20 RGB 余弦。
// 真机实测命中 0.978，错礼装 0.10~0.68；滑动仅用于翻页，不再依赖 SQDIFF。
const equip_scan_cols: usize = 8;
const equip_scan_x0: i32 = 106;
const equip_scan_pitch: i32 = 140;
const equip_scan_w: i32 = 110;
const equip_scan_h: i32 = 42;
const equip_scan_y_min: i32 = 360;
const equip_scan_y_max: i32 = 678;
const equip_scan_y_step: i32 = 2;
const equip_scan_threshold: f32 = 0.82;

const EquipBandHit = struct {
    found: bool = false,
    score: f32 = -2.0,
    second: f32 = -2.0,
    x: i32 = 0,
    y: i32 = 0,
    tx: i32 = 0,
    ty: i32 = 0,
};

fn scanEquipBand(fimg: *const vision.RgbaImage, feats: []const []f32, scratch: []f32, threshold: f32) EquipBandHit {
    var best_score: f32 = -2.0;
    var second_score: f32 = -2.0;
    var best_x: i32 = 0;
    var best_y: i32 = 0;
    var y: i32 = equip_scan_y_min;
    while (y <= equip_scan_y_max) : (y += equip_scan_y_step) {
        for (0..equip_scan_cols) |col| {
            const x: i32 = equip_scan_x0 + equip_scan_pitch * @as(i32, @intCast(col));
            if (!equip_face.fillFeatureRect(
                fimg,
                @floatFromInt(x),
                @floatFromInt(y),
                @floatFromInt(equip_scan_w),
                @floatFromInt(equip_scan_h),
                scratch,
            )) continue;
            var cell_best: f32 = -2.0;
            for (feats) |feat| {
                const c = equip_face.cosine(scratch, feat);
                if (c > cell_best) cell_best = c;
            }
            const same_cluster = (x == best_x and @abs(y - best_y) <= 30);
            if (cell_best > best_score) {
                if (!same_cluster and best_score > -1.5) second_score = best_score;
                best_score = cell_best;
                best_x = x;
                best_y = y;
            } else if (cell_best > second_score and !same_cluster) {
                second_score = cell_best;
            }
        }
    }
    // 粗扫(2px)后逐像素精化 y，拿真实峰值。
    if (best_score >= 0.60) {
        var ry: i32 = @max(equip_scan_y_min, best_y - 2);
        const ry_end: i32 = @min(equip_scan_y_max, best_y + 2);
        while (ry <= ry_end) : (ry += 1) {
            if (!equip_face.fillFeatureRect(
                fimg,
                @floatFromInt(best_x),
                @floatFromInt(ry),
                @floatFromInt(equip_scan_w),
                @floatFromInt(equip_scan_h),
                scratch,
            )) continue;
            for (feats) |feat| {
                const c = equip_face.cosine(scratch, feat);
                if (c > best_score) {
                    best_score = c;
                    best_y = ry;
                }
            }
        }
    }
    return .{
        .found = best_score >= threshold,
        .score = best_score,
        .second = second_score,
        .x = best_x,
        .y = best_y,
        .tx = best_x + @divTrunc(equip_scan_w, 2),
        .ty = best_y + @divTrunc(equip_scan_h, 2),
    };
}

/// 礼装选择列表只读定位（供 TS 流程 bond_fill / formation 使用）。
pub fn equipLocateQuery(ctx: *context.Context, equip_id: []const u8, threshold: f32, reuse_frame: bool, out: *std.ArrayList(u8)) bool {
    _ = tables.getEquipList();
    const row = tables.lookupEquipListById(equip_id) orelse {
        ctx.logf("error", "fgo.equip-locate: 图鉴表中没有礼装 id {s}", .{equip_id});
        return false;
    };
    const alloc = ctx.deps.allocator;
    const max_variants = 8;
    var feats: [max_variants][]f32 = undefined;
    var nfeat: usize = 0;
    var first_name: []u8 = &.{};
    defer {
        for (feats[0..nfeat]) |f| alloc.free(f);
        if (first_name.len > 0) alloc.free(first_name);
    }
    var it = std.mem.splitScalar(u8, row.images_raw, ',');
    while (it.next()) |stem| {
        if (stem.len == 0 or nfeat >= max_variants) continue;
        const name = std.fmt.allocPrint(alloc, "EquipFaces/list/{s}", .{stem}) catch continue;
        const feat = alloc.alloc(f32, equip_face.feature_len) catch {
            alloc.free(name);
            continue;
        };
        if (equip_face.templateFeature(ctx, alloc, name, feat)) {
            feats[nfeat] = feat;
            nfeat += 1;
            if (first_name.len == 0) first_name = name else alloc.free(name);
        } else {
            alloc.free(feat);
            alloc.free(name);
        }
    }
    if (nfeat == 0) {
        const s = std.fmt.allocPrint(alloc, "{{\"found\":false,\"score\":-2.0,\"second\":-2.0,\"error\":\"no_templates\",\"equip_id\":\"{s}\"}}", .{equip_id}) catch return false;
        defer alloc.free(s);
        out.appendSlice(alloc, s) catch return false;
        return true;
    }
    const scratch = alloc.alloc(f32, equip_face.feature_len) catch return false;
    defer alloc.free(scratch);
    if (!reuse_frame and !refreshOk(ctx)) return false;
    const fimg = ctx.frame() orelse return false;
    const hit = scanEquipBand(fimg, feats[0..nfeat], scratch, threshold);
    const base_json = std.fmt.allocPrint(
        alloc,
        "{{\"found\":{},\"equip_id\":\"{s}\",\"score\":{d:.6},\"second\":{d:.6},\"center\":{{\"x\":{d},\"y\":{d}}},\"rect\":{{\"x\":{d},\"y\":{d},\"w\":{d},\"h\":{d}}}",
        .{ hit.found, equip_id, hit.score, hit.second, hit.tx, hit.ty, hit.x, hit.y, equip_scan_w, equip_scan_h },
    ) catch return false;
    defer alloc.free(base_json);
    out.appendSlice(alloc, base_json) catch return false;
    if (hit.found) {
        if (ctx.registerFlowHit(first_name, hit.score, hit.tx, hit.ty, equip_scan_w, equip_scan_h)) |hit_id| {
            const extra = std.fmt.allocPrint(alloc, ",\"hitId\":{d}", .{hit_id}) catch return false;
            defer alloc.free(extra);
            out.appendSlice(alloc, extra) catch return false;
        }
    }
    out.appendSlice(alloc, "}") catch return false;
    return true;
}

/// 在概念礼装选择列表（已按 星级+类别 筛选）用彩带特征查找并点选目标礼装。
fn chooseEquipFromList(ctx: *context.Context, images_raw: []const u8, max_swipes: usize) bool {
    if (!ensureListReady(ctx, false)) return false;
    // 选择列表会保留上次滚动位置（可能停在列表底部）；滑回顶部再从头查找。
    if (!scrollListToTop(ctx)) return false;
    const alloc = ctx.deps.allocator;
    const max_variants = 8;
    var feats: [max_variants][]f32 = undefined;
    var nfeat: usize = 0;
    defer for (feats[0..nfeat]) |f| alloc.free(f);
    var it = std.mem.splitScalar(u8, images_raw, ',');
    while (it.next()) |stem| {
        if (stem.len == 0 or nfeat >= max_variants) continue;
        const name = std.fmt.allocPrint(alloc, "EquipFaces/list/{s}", .{stem}) catch continue;
        defer alloc.free(name);
        const feat = alloc.alloc(f32, equip_face.feature_len) catch continue;
        if (equip_face.templateFeature(ctx, alloc, name, feat)) {
            feats[nfeat] = feat;
            nfeat += 1;
        } else alloc.free(feat);
    }
    if (nfeat == 0) {
        ctx.logf("warn", "礼装 {s} 无可用的 EquipFaces/list 特征模板", .{images_raw});
        return false;
    }
    const scratch = alloc.alloc(f32, equip_face.feature_len) catch return false;
    defer alloc.free(scratch);
    var swipes: usize = 0;
    var prev_sig: ?[96]u8 = null;
    var same_streak: usize = 0;
    while (swipes <= max_swipes and !ctx.isCancelled()) : (swipes += 1) {
        if (!refreshOk(ctx)) return false;
        const fimg = ctx.frame() orelse return false;
        const hit = scanEquipBand(fimg, feats[0..nfeat], scratch, equip_scan_threshold);
        if (hit.found) {
            ctx.logf("info", "礼装列表特征命中 score={d:.3} second={d:.3} band=({d},{d}) center=({d},{d})", .{ hit.score, hit.second, hit.x, hit.y, hit.tx, hit.ty });
            const n = vision.toNormalized(hit.tx, hit.ty);
            ctx.tap(n.x, n.y) catch return false;
            _ = ctx.sleepMs(700);
            return true;
        }
        ctx.logf("debug", "礼装列表特征未命中 best={d:.3} second={d:.3} band=({d},{d})", .{ hit.score, hit.second, hit.x, hit.y });
        if (listThumbCenter(ctx)) |cy| {
            if (swipes > 0 and swipes % 20 == 0) {
                ctx.logf("debug", "礼装列表扫描 第 {d} 步 thumb_y={d}", .{ swipes, cy });
            }
            if (cy >= 652) {
                ctx.logf("debug", "礼装列表扫描到底（第 {d} 步）未命中", .{swipes});
                return false;
            }
        }
        if (listSig(ctx)) |sig| {
            if (prev_sig) |ps| {
                if (sigSame(ps, sig)) {
                    same_streak += 1;
                    if (same_streak >= 2) return false;
                } else same_streak = 0;
            }
            prev_sig = sig;
        }
        const s = vision.toNormalized(600, 640);
        const e = vision.toNormalized(600, 400);
        ctx.swipeHold(s.x, s.y, e.x, e.y, 300, 120) catch {};
        _ = ctx.sleepMs(500);
    }
    return false;
}

fn firstTemplateStem(images_raw: []const u8) []const u8 {
    var it = std.mem.splitScalar(u8, images_raw, ',');
    return it.next() orelse "";
}

// 编队确认/编辑页槽位识别（彩色特征 48x20 RGB 余弦，真机 2026-12-17 校准）：
//   - 从者槽：NarrowFigures/f_*.png (185x184) ↔ 实机 (slot.x, slot.y+65, 185, 184)，
//     正确从者 0.91~0.98，其它卡 ≤0.34；阈值 0.62。
//   - 礼装槽：equipfaces_cn/f_*.png (150x68) ↔ 实机 (slot.x, slot.y-1, 187, 85)，
//     正确礼装 0.91~0.97，错礼装 ≤0.40；阈值 0.62。
// 旧 SQDIFF/灰度 48x48 方案已移除（曾被卡面文字叠层污染导致错选）。
const slot_servant_feat_th: f32 = 0.62;
const slot_servant_feat_margin: f32 = 0.12;
const slot_equip_feat_th: f32 = 0.62;
const slot_equip_feat_margin: f32 = 0.12;

const ColorFeat = [equip_face.feature_len]f32;

fn servantFeatureCrop(slot: Rect) Rect {
    return .{ .x = slot.x, .y = slot.y + 65, .w = 185, .h = 184 };
}

fn equipFeatureCrop(slot: Rect) Rect {
    return .{ .x = slot.x, .y = slot.y - 1, .w = 187, .h = 85 };
}

fn equipCardCrop(slot: Rect) Rect {
    // 空礼装槽判定只看 CE 卡面内区 150x68（不含下方数值栏）。
    return .{ .x = slot.x + 18, .y = slot.y + 7, .w = 150, .h = 68 };
}

/// 空礼装槽判定：只看 CE 卡面区域（150x68），空槽为低饱和灰色占位（std≈12/通道差≈35），
/// 已装备卡面 std≥28、通道差≥79；不能用包含下方数值栏的整槽 187x120 矩形。
pub fn equipSlotEmpty(ctx: *context.Context, slot: Rect) bool {
    return slotEmpty(ctx, equipCardCrop(slot), 22, 55);
}

const NamedFeat = struct {
    id: []const u8,
    feat: []f32,
};

const FeatList = struct {
    allocator: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    items: std.ArrayList(NamedFeat) = .empty,

    fn init(allocator: std.mem.Allocator) FeatList {
        return .{
            .allocator = allocator,
            .arena = std.heap.ArenaAllocator.init(std.heap.page_allocator),
        };
    }

    fn deinit(self: *FeatList) void {
        self.items.deinit(self.allocator);
        self.arena.deinit();
    }

    fn addStems(self: *FeatList, ctx: *context.Context, prefix: []const u8, id: []const u8, images_raw: []const u8) usize {
        const pa = self.arena.allocator();
        var name_buf: [128]u8 = undefined;
        var added: usize = 0;
        var it = std.mem.splitScalar(u8, images_raw, ',');
        while (it.next()) |stem| {
            if (stem.len == 0) continue;
            const name = std.fmt.bufPrint(&name_buf, "{s}{s}", .{ prefix, stem }) catch continue;
            const feat = pa.alloc(f32, equip_face.feature_len) catch continue;
            if (equip_face.templateFeature(ctx, self.allocator, name, feat)) {
                self.items.append(self.allocator, .{ .id = id, .feat = feat }) catch continue;
                added += 1;
            }
        }
        return added;
    }
};

const GroupMatch = struct {
    id: []const u8 = "",
    score: f32 = -1,
    second: f32 = -1,
};

/// 把一帧的 crop 区缩成 48x20 彩色特征后，与 feats 逐模板比余弦；
/// 同一 id 的多个灵基/阶段变体归为一组，返回组最优与组间第二名。
fn matchCropFeatures(ctx: *context.Context, crop: Rect, feats: *const FeatList) GroupMatch {
    var out: GroupMatch = .{};
    if (feats.items.items.len == 0) return out;
    const img = ctx.frame() orelse return out;
    var live: ColorFeat = undefined;
    if (!equip_face.fillRegionFeature(img, crop, live[0..])) return out;
    var cur_id: []const u8 = "";
    var cur_best: f32 = -1;
    var have_cur = false;
    for (feats.items.items) |e| {
        if (!have_cur or !std.mem.eql(u8, e.id, cur_id)) {
            if (have_cur) {
                if (cur_best > out.score) {
                    out.second = out.score;
                    out.score = cur_best;
                    out.id = cur_id;
                } else if (cur_best > out.second) {
                    out.second = cur_best;
                }
            }
            cur_id = e.id;
            cur_best = -1;
            have_cur = true;
        }
        const c = equip_face.cosine(live[0..], e.feat);
        if (c > cur_best) cur_best = c;
    }
    if (have_cur) {
        if (cur_best > out.score) {
            out.second = out.score;
            out.score = cur_best;
            out.id = cur_id;
        } else if (cur_best > out.second) {
            out.second = cur_best;
        }
    }
    return out;
}

fn servantSlotScore(ctx: *context.Context, alloc: std.mem.Allocator, slot: Rect, servant_id: []const u8, srows: []const tables.ServantListRow) f32 {
    const row = tables.lookupServantListById(servant_id) orelse tables.findServantListById(srows, servant_id) orelse return -1;
    return cached_slot_feat(ctx, alloc, "NarrowFigures/", row.id, row.images_raw, servantFeatureCrop(slot));
}

fn equipSlotScore(ctx: *context.Context, alloc: std.mem.Allocator, slot: Rect, equip_id: []const u8, erows: []const tables.EquipListRow) f32 {
    const row = tables.lookupEquipListById(equip_id) orelse tables.findEquipListById(erows, equip_id) orelse return -1;
    return cached_slot_feat(ctx, alloc, "equipfaces_cn/", row.id, row.images_raw, equipFeatureCrop(slot));
}

const slot_feat_cache_cap: usize = 64;
const SlotFeatEntry = struct {
    key: []u8,
    feat: ColorFeat,
    last_used: u64,
};
var slot_feat_lock = std.atomic.Value(u8).init(0);
var slot_feat_store: usize = 0;
var slot_feat_epoch: u64 = 0;
var slot_feat_clock: u64 = 0;
var slot_feat_items: [slot_feat_cache_cap]?SlotFeatEntry = @splat(null);

fn lockSlotFeat() void {
    while (slot_feat_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        std.atomic.spinLoopHint();
    }
}

fn unlockSlotFeat() void {
    slot_feat_lock.store(0, .release);
}

fn clearSlotFeatCacheLocked() void {
    const cache_alloc = std.heap.smp_allocator;
    for (&slot_feat_items) |*slot| {
        if (slot.*) |e| {
            cache_alloc.free(e.key);
            slot.* = null;
        }
    }
}

pub fn clearSlotFeatCache() void {
    lockSlotFeat();
    defer unlockSlotFeat();
    clearSlotFeatCacheLocked();
    slot_feat_store = 0;
    slot_feat_epoch = 0;
}

fn cached_slot_feat(ctx: *context.Context, alloc: std.mem.Allocator, prefix: []const u8, id: []const u8, images_raw: []const u8, crop: Rect) f32 {
    _ = id;
    const img = ctx.frame() orelse return -1;
    var live: ColorFeat = undefined;
    if (!equip_face.fillRegionFeature(img, crop, live[0..])) return -1;

    const store = ctx.deps.templates orelse return -1;
    const store_ptr = @intFromPtr(store);
    const ep = store.evictionEpoch();
    const cache_alloc = std.heap.smp_allocator;

    var best: f32 = -1;
    var it = std.mem.splitScalar(u8, images_raw, ',');
    while (it.next()) |stem| {
        if (stem.len == 0) continue;
        var key_buf: [128]u8 = undefined;
        const name = std.fmt.bufPrint(&key_buf, "{s}{s}", .{ prefix, stem }) catch continue;

        var cached_vec: ?ColorFeat = null;
        lockSlotFeat();
        if (slot_feat_store != store_ptr or slot_feat_epoch != ep) {
            clearSlotFeatCacheLocked();
            slot_feat_store = store_ptr;
            slot_feat_epoch = ep;
        }
        for (&slot_feat_items) |*item| {
            if (item.*) |*e| {
                if (std.mem.eql(u8, e.key, name)) {
                    slot_feat_clock += 1;
                    e.last_used = slot_feat_clock;
                    cached_vec = e.feat;
                    break;
                }
            }
        }
        unlockSlotFeat();

        if (cached_vec == null) {
            var tmp: ColorFeat = undefined;
            if (!equip_face.templateFeature(ctx, alloc, name, tmp[0..])) continue;
            lockSlotFeat();
            var victim_idx: usize = 0;
            var empty_idx: ?usize = null;
            var oldest_tick: u64 = std.math.maxInt(u64);
            var already = false;
            for (&slot_feat_items, 0..) |*item, idx| {
                if (item.*) |*e| {
                    if (std.mem.eql(u8, e.key, name)) {
                        slot_feat_clock += 1;
                        e.last_used = slot_feat_clock;
                        cached_vec = e.feat;
                        already = true;
                        break;
                    }
                    if (e.last_used < oldest_tick) {
                        oldest_tick = e.last_used;
                        victim_idx = idx;
                    }
                } else if (empty_idx == null) {
                    empty_idx = idx;
                }
            }
            if (!already) {
                const target_idx = empty_idx orelse victim_idx;
                if (slot_feat_items[target_idx]) |old| {
                    cache_alloc.free(old.key);
                    slot_feat_items[target_idx] = null;
                }
                if (cache_alloc.dupe(u8, name)) |key_dup| {
                    slot_feat_clock += 1;
                    slot_feat_items[target_idx] = .{
                        .key = key_dup,
                        .feat = tmp,
                        .last_used = slot_feat_clock,
                    };
                } else |_| {}
                cached_vec = tmp;
            }
            unlockSlotFeat();
        }
        const c = equip_face.cosine(live[0..], cached_vec.?[0..]);
        if (c > best) best = c;
    }
    return best;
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
    // 空助战位文字模板（队伍编制页显示「支援」，部分确认页显示「选择」），不再用 OCR。
    for (servant_slots, 0..) |slot, i| {
        const roi = Rect{ .x = slot.x, .y = slot.y + 110, .w = slot.w, .h = 70 };
        if (ctx.match("formation/support_slot_text", roi, 0.10).found or
            ctx.match("battle/slot_select_text", roi, 0.08).found) return i;
    }
    return null;
}

// 旧 importFromGame 已迁至 TS flow:formation_import（复用下方 formationReadSlotsQuery）。

const ImportFeatCache = struct {
    store_ptr: usize = 0,
    epoch: u64 = 0,
    inv_sig: u64 = 0,
    serv_groups: usize = 0,
    equip_groups: usize = 0,
    equips_ready: bool = false,
    serv: FeatList = undefined,
    equip: FeatList = undefined,
    inited: bool = false,
};

var import_cache_lock = std.atomic.Value(u8).init(0);
var import_cache: ImportFeatCache = .{};

/// 任务结束后释放编队导入特征缓存，降低空闲常驻内存。
pub fn releaseImportCache() void {
    while (import_cache_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
    defer import_cache_lock.store(0, .release);
    if (!import_cache.inited) return;
    import_cache.serv.deinit();
    import_cache.equip.deinit();
    import_cache = .{};
}

fn invSignature(inv: *const formations.Inventory) u64 {
    var h: u64 = 14695981039346656037;
    h ^= @as(u64, @intFromBool(inv.servants_ready));
    h *%= 1099511628211;
    h ^= @as(u64, @intFromBool(inv.equips_ready));
    h *%= 1099511628211;
    var ssum: u64 = 0;
    var sit = inv.servants.keyIterator();
    while (sit.next()) |k| {
        var kh: u64 = 2166136261;
        for (k.*) |b| {
            kh ^= b;
            kh *%= 16777619;
        }
        ssum +%= kh;
    }
    var esum: u64 = 0;
    var eit = inv.equips.keyIterator();
    while (eit.next()) |k| {
        var kh: u64 = 2166136261;
        for (k.*) |b| {
            kh ^= b;
            kh *%= 16777619;
        }
        esum +%= kh;
    }
    h ^= ssum;
    h *%= 1099511628211;
    h ^= esum;
    return h;
}

/// 编队当前帧 6 槽位只读识别查询（供 TS formation_import / bond_fill 复用）。
/// args: {reuse_frame?:bool, include_equips?:bool, slot_empty_only?:bool}
pub fn formationReadSlotsQuery(ctx: *context.Context, reuse_frame: bool, include_equips: bool, slot_empty_only: bool, out: *std.ArrayList(u8)) bool {
    const alloc = ctx.deps.allocator;
    if (!reuse_frame and !refreshOk(ctx)) {
        const s = "{\"ok\":false,\"error\":\"refresh_failed\"}";
        out.appendSlice(alloc, s) catch return false;
        return true;
    }
    if (ctx.frame() == null) {
        const s = "{\"ok\":false,\"error\":\"no_frame\"}";
        out.appendSlice(alloc, s) catch return false;
        return true;
    }
    if (slot_empty_only) {
        out.appendSlice(alloc, "{\"ok\":true,\"slot_empty_only\":true,\"slots\":[") catch return false;
        for (0..formations.slot_count) |i| {
            if (i > 0) out.appendSlice(alloc, ",") catch return false;
            const s_empty = slotEmpty(ctx, servant_slots[i], 25, 6);
            const e_empty = equipSlotEmpty(ctx, equip_slots[i]);
            const item = std.fmt.allocPrint(alloc, "{{\"index\":{d},\"servant_empty\":{},\"equip_empty\":{}}}", .{ i, s_empty, e_empty }) catch return false;
            defer alloc.free(item);
            out.appendSlice(alloc, item) catch return false;
        }
        out.appendSlice(alloc, "]}") catch return false;
        return true;
    }
    const store = ctx.deps.templates orelse {
        out.appendSlice(alloc, "{\"ok\":false,\"error\":\"no_templates\"}") catch return false;
        return true;
    };
    var inv = formations.loadInventory(alloc, ctx.deps.io);
    defer inv.deinit();
    if (!inv.servants_ready) {
        out.appendSlice(alloc, "{\"ok\":false,\"error\":\"inventory_not_ready\"}") catch return false;
        return true;
    }
    const sig = invSignature(&inv);
    const store_ptr = @intFromPtr(store);
    const ep = store.evictionEpoch();
    while (import_cache_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
    defer import_cache_lock.store(0, .release);

    if (!import_cache.inited or import_cache.store_ptr != store_ptr or import_cache.epoch != ep or import_cache.inv_sig != sig) {
        if (import_cache.inited) {
            import_cache.serv.deinit();
            import_cache.equip.deinit();
        }
        const cache_alloc = std.heap.smp_allocator;
        import_cache.serv = FeatList.init(cache_alloc);
        import_cache.equip = FeatList.init(cache_alloc);
        import_cache.serv_groups = 0;
        import_cache.equip_groups = 0;
        const srows = tables.getServantList();
        const erows = tables.getEquipList();
        for (srows) |*row| {
            if (!inv.servants.contains(row.id)) continue;
            if (import_cache.serv.addStems(ctx, "NarrowFigures/", row.id, row.images_raw) > 0) import_cache.serv_groups += 1;
        }
        if (inv.equips_ready) {
            for (erows) |*row| {
                if (!inv.equips.contains(row.id)) continue;
                if (import_cache.equip.addStems(ctx, "equipfaces_cn/", row.id, row.images_raw) > 0) import_cache.equip_groups += 1;
            }
        }
        import_cache.store_ptr = store_ptr;
        import_cache.epoch = ep;
        import_cache.inv_sig = sig;
        import_cache.equips_ready = inv.equips_ready;
        import_cache.inited = true;
    }
    if (import_cache.serv_groups == 0) {
        out.appendSlice(alloc, "{\"ok\":false,\"error\":\"no_servant_templates\"}") catch return false;
        return true;
    }
    const header = std.fmt.allocPrint(
        alloc,
        "{{\"ok\":true,\"serv_groups\":{d},\"equip_groups\":{d},\"equips_ready\":{},\"slots\":[",
        .{ import_cache.serv_groups, import_cache.equip_groups, import_cache.equips_ready },
    ) catch return false;
    defer alloc.free(header);
    out.appendSlice(alloc, header) catch return false;

    for (0..formations.slot_count) |i| {
        if (i > 0) out.appendSlice(alloc, ",") catch return false;
        const s_slot = servant_slots[i];
        const e_slot = equip_slots[i];
        const s_empty = slotEmpty(ctx, s_slot, 25, 6);
        const e_empty = equipSlotEmpty(ctx, e_slot);
        var s_id: []const u8 = "";
        var s_sc: f32 = -1;
        var s_sec: f32 = -1;
        if (import_cache.serv.items.items.len > 0) {
            const best = matchCropFeatures(ctx, servantFeatureCrop(s_slot), &import_cache.serv);
            s_sc = best.score;
            s_sec = best.second;
            if (best.id.len > 0 and best.score >= slot_servant_feat_th and best.score - best.second >= slot_servant_feat_margin) {
                s_id = best.id;
            }
        }
        var e_id: []const u8 = "";
        var e_sc: f32 = -1;
        var e_sec: f32 = -1;
        if (include_equips and import_cache.equips_ready and import_cache.equip.items.items.len > 0) {
            const ebest = matchCropFeatures(ctx, equipFeatureCrop(e_slot), &import_cache.equip);
            e_sc = ebest.score;
            e_sec = ebest.second;
            if (ebest.id.len > 0 and ebest.score >= slot_equip_feat_th and ebest.score - ebest.second >= slot_equip_feat_margin) {
                e_id = ebest.id;
            }
        }
        const row_json = std.fmt.allocPrint(
            alloc,
            "{{\"index\":{d},\"servant_id\":\"{s}\",\"servant_score\":{d:.4},\"servant_second\":{d:.4},\"servant_empty\":{},\"equip_id\":\"{s}\",\"equip_score\":{d:.4},\"equip_second\":{d:.4},\"equip_empty\":{}}}",
            .{ i, s_id, s_sc, s_sec, s_empty, e_id, e_sc, e_sec, e_empty },
        ) catch return false;
        defer alloc.free(row_json);
        out.appendSlice(alloc, row_json) catch return false;
    }
    out.appendSlice(alloc, "]}") catch return false;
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

// 从者选择列表（全宽最密 4x4 档）：统一走 servant_engine（行相位/列位置自动拟合 +
// 眼带 48x38 彩色余弦 + 局部对齐 + 子区域救助 + 空背景梯度门控）。
// 目标从者可能持有多个同名副本，不要求与次优格的 margin；阈值 0.86 且点选后
// 仍有编辑页槽位复核把关。
const servant_scan_threshold: f32 = 0.86;

/// 从者选择列表：加载目标全部灵基头像的多区域特征，扫描当前视口找最优格并点选。
fn chooseServantFromList(ctx: *context.Context, images_raw: []const u8, max_swipes: usize) bool {
    if (!ensureListReady(ctx, false)) return false;
    if (!scrollListToTop(ctx)) return false;
    const alloc = ctx.deps.allocator;
    const max_variants = 32;
    var name_bufs: [max_variants][]u8 = undefined;
    var name_slices: [max_variants][]const u8 = undefined;
    var name_n: usize = 0;
    defer for (name_bufs[0..name_n]) |nb| alloc.free(nb);
    var it = std.mem.splitScalar(u8, images_raw, ',');
    while (it.next()) |stem| {
        if (stem.len == 0 or name_n >= max_variants) continue;
        const nm = std.fmt.allocPrint(alloc, "servant_face_cn/{s}", .{stem}) catch continue;
        name_bufs[name_n] = nm;
        name_slices[name_n] = nm;
        name_n += 1;
    }
    const stems = servant_engine.loadTemplateStems(ctx, alloc, name_slices[0..name_n]);
    defer servant_engine.deinitTemplateStems(alloc, stems);
    var any_feat = false;
    for (stems) |s| {
        if (s.valid) {
            any_feat = true;
            break;
        }
    }
    if (!any_feat) {
        ctx.logf("warn", "从者 {s} 无可用的眼部特征模板", .{images_raw});
        return false;
    }
    const scratch = alloc.alloc(f32, servant_face.color_feature_len) catch return false;
    defer alloc.free(scratch);
    var swipes: usize = 0;
    var prev_sig: ?[96]u8 = null;
    var same_streak: usize = 0;
    while (swipes <= max_swipes and !ctx.isCancelled()) : (swipes += 1) {
        if (!refreshOk(ctx)) return false;
        const fimg = ctx.frame() orelse return false;
        const r = servant_engine.locateOnGrid(fimg, stems, .{
            .layout = servant_engine.formation_finest,
            .threshold = servant_scan_threshold,
            .margin = servant_engine.default_margin,
            .require_margin = false,
        }, scratch);
        if (r.found) {
            const tx = r.center_x;
            const ty = r.center_y;
            ctx.logf("info", "从者列表眼部特征命中 score={d:.3} base={d:.3} second={d:.3} region={d} center=({d},{d}) rows={d}", .{
                r.score, r.base_score, r.second, r.region, tx, ty, r.rows_detected,
            });
            const n = vision.toNormalized(tx, ty);
            ctx.tap(n.x, n.y) catch return false;
            for (0..12) |_| {
                _ = ctx.sleepMs(300);
                if (!refreshOk(ctx)) continue;
                if (onEditPage(ctx)) return true;
            }
            ctx.logf("warn", "点选从者特征命中格 ({d},{d}) 后未返回编辑页", .{ tx, ty });
            return false;
        }
        const thumb: i32 = listThumbCenter(ctx) orelse -1;
        ctx.logf("debug", "从者列表眼部特征未命中 第 {d} 步 best={d:.3} base={d:.3} second={d:.3} center=({d},{d}) rows={d} thumb_y={d}", .{
            swipes, r.score, r.base_score, r.second, r.center_x, r.center_y, r.rows_detected, thumb,
        });
        if (listSig(ctx)) |sig| {
            if (prev_sig) |ps| {
                if (sigSame(ps, sig)) {
                    same_streak += 1;
                    if (same_streak >= 2) {
                        ctx.logf("info", "从者列表扫描到底（第 {d} 步）未命中目标，最后 best={d:.3} second={d:.3} center=({d},{d})", .{
                            swipes, r.score, r.second, r.center_x, r.center_y,
                        });
                        return false;
                    }
                } else same_streak = 0;
            }
            prev_sig = sig;
        }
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
    if (onEditPage(ctx)) {
        ctx.log("warn", "点击从者槽后未进入选择列表");
        return false;
    }
    if (!chooseServantFromList(ctx, row.images_raw, 60)) {
        ctx.logf("warn", "选择列表未找到目标从者 {s}", .{servant_id});
        returnFromSelection(ctx);
        return false;
    }
    if (!refreshOk(ctx) or !onEditPage(ctx)) return false;
    const score = servantSlotScore(ctx, ctx.deps.allocator, slot_roi, servant_id, srows);
    if (score < slot_servant_feat_th) {
        ctx.logf("error", "编队槽位 {d} 从者替换后复核失败：目标 {s} 余弦 {d:.3} < {d:.2}", .{ slot_i + 1, servant_id, score, slot_servant_feat_th });
        return false;
    }
    ctx.logf("info", "编队槽位 {d} 已装备从者 {s}（余弦 {d:.3}）", .{ slot_i + 1, servant_id, score });
    return true;
}

fn selectEquipForSlot(ctx: *context.Context, erows: []const tables.EquipListRow, slot_roi: Rect, slot_i: usize, equip_id: []const u8) bool {
    const row = tables.findEquipListById(erows, equip_id) orelse {
        ctx.logf("warn", "编队应用中槽位 {d} 礼装 ID {s} 不在图鉴表", .{ slot_i + 1, equip_id });
        return false;
    };
    if (firstTemplateStem(row.images_raw).len == 0) return false;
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
    if (!chooseEquipFromList(ctx, row.images_raw, 110)) {
        ctx.logf("warn", "选择列表未找到目标礼装 {s}", .{equip_id});
        returnFromSelection(ctx);
        return false;
    }
    // 点选礼装后：部分界面直接装备并返回编辑页；否则需按信息面板「决定」按钮。
    var returned = false;
    for (0..5) |_| {
        _ = ctx.sleepMs(300);
        if (!refreshOk(ctx)) return false;
        if (onEditPage(ctx)) {
            returned = true;
            break;
        }
    }
    if (!returned) {
        if (!tapHit(ctx, "bond_fill/equip_confirm", equip_confirm_roi, "确认装备礼装")) {
            ctx.log("warn", "概念礼装选择页未找到决定按钮");
            returnFromSelection(ctx);
            return false;
        }
        for (0..8) |_| {
            _ = ctx.sleepMs(300);
            if (!refreshOk(ctx)) return false;
            if (onEditPage(ctx)) {
                returned = true;
                break;
            }
        }
    }
    if (!returned) {
        ctx.log("warn", "装备礼装后未返回编队编辑页");
        return false;
    }
    if (equipSlotEmpty(ctx, slot_roi)) {
        ctx.logf("warn", "编队槽位 {d} 选择礼装后槽位仍为空", .{slot_i + 1});
        return false;
    }
    const score = equipSlotScore(ctx, ctx.deps.allocator, slot_roi, equip_id, erows);
    if (score < slot_equip_feat_th) {
        ctx.logf("error", "编队槽位 {d} 礼装复核失败：目标 {s} 余弦 {d:.3} < {d:.2}", .{ slot_i + 1, equip_id, score, slot_equip_feat_th });
        return false;
    }
    ctx.logf("info", "编队槽位 {d} 已装备礼装 {s}（余弦 {d:.3}）", .{ slot_i + 1, equip_id, score });
    return true;
}

/// 判断当前队伍确认页（已切到目标编队栏）的从者/礼装是否已与目标编队完全一致。
/// 用窄立绘/礼装卡面彩色特征逐一复核目标；任一槽位低置信、支持位不一致或无法确认时返回 false。
fn currentTabMatches(
    ctx: *context.Context,
    lineup: *const formations.OwnedFormation,
    srows: []const tables.ServantListRow,
    erows: []const tables.EquipListRow,
) bool {
    if (!refreshOk(ctx) or !onConfirmPage(ctx)) return false;
    const alloc = ctx.deps.allocator;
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
            if (!refreshOk(ctx)) return false;
            const score = servantSlotScore(ctx, alloc, servant_slots[i], want_s, srows);
            const s_ok = score >= slot_servant_feat_th;
            ctx.logf("info", "编队比对槽位 {d} 从者 {s}：余弦={d:.3} -> {s}", .{ i + 1, want_s, score, if (s_ok) "一致" else "不一致" });
            if (!s_ok) return false;
        } else if (!slotEmpty(ctx, servant_slots[i], 25, 6)) return false;
        const want_e = lineup.slots[i].equip();
        if (want_e.len > 0) {
            if (!refreshOk(ctx)) return false;
            const score = equipSlotScore(ctx, alloc, equip_slots[i], want_e, erows);
            const e_ok = score >= slot_equip_feat_th;
            ctx.logf("info", "编队比对槽位 {d} 礼装 {s}：余弦={d:.3} -> {s}", .{ i + 1, want_e, score, if (e_ok) "一致" else "不一致" });
            if (!e_ok) return false;
        } else if (!equipSlotEmpty(ctx, equip_slots[i])) {
            ctx.logf("info", "编队比对槽位 {d} 应为空礼装槽 -> 不一致", .{i + 1});
            return false;
        }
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
    const srows = tables.getServantList();
    const erows = tables.getEquipList();
    if (currentTabMatches(ctx, lineup, srows, erows)) {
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
            const cur_score = servantSlotScore(ctx, alloc, s_slot, lineup.slots[i].servant(), srows);
            if (cur_score >= slot_servant_feat_th) {
                already_target = true;
                ctx.logf("info", "编队槽位 {d} 已是目标从者 {s}（余弦 {d:.3}），跳过替换", .{ i + 1, lineup.slots[i].servant(), cur_score });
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
    // 提交前最终复核：所有非助战槽位的从者/礼装都必须与目标一致，否则放弃提交。
    for (0..formations.slot_count) |i| {
        if (i == lineup_support) continue;
        if (ctx.isCancelled()) {
            abortSafely(ctx);
            return error.Cancelled;
        }
        if (!refreshOk(ctx) or !onEditPage(ctx)) {
            abortSafely(ctx);
            return error.SlotReplaceFailed;
        }
        if (lineup.slots[i].servant_len > 0) {
            const sc = servantSlotScore(ctx, alloc, servant_slots[i], lineup.slots[i].servant(), srows);
            if (sc < slot_servant_feat_th) {
                ctx.logf("error", "编队提交前复核失败：槽位 {d} 从者 {s} 余弦 {d:.3}", .{ i + 1, lineup.slots[i].servant(), sc });
                abortSafely(ctx);
                return error.SlotReplaceFailed;
            }
        }
        if (lineup.slots[i].equip_len > 0) {
            const ec = equipSlotScore(ctx, alloc, equip_slots[i], lineup.slots[i].equip(), erows);
            if (ec < slot_equip_feat_th) {
                ctx.logf("error", "编队提交前复核失败：槽位 {d} 礼装 {s} 余弦 {d:.3}", .{ i + 1, lineup.slots[i].equip(), ec });
                abortSafely(ctx);
                return error.SlotReplaceFailed;
            }
        } else if (!equipSlotEmpty(ctx, equip_slots[i])) {
            ctx.logf("error", "编队提交前复核失败：槽位 {d} 应为空礼装槽", .{i + 1});
            abortSafely(ctx);
            return error.SlotReplaceFailed;
        }
        ctx.logf("info", "编队提交前复核槽位 {d} 通过", .{i + 1});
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
