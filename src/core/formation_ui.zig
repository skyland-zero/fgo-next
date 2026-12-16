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

const th: f64 = 0.14;
const face_th: f64 = 0.20;
const equip_th: f64 = 0.16;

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
    const h = ctx.match(name, roi, th);
    if (!h.found) return false;
    const n = vision.toNormalized(h.x, h.y);
    ctx.logf("debug", "编队点击 {s} ({d},{d})", .{ label, h.x, h.y });
    ctx.tap(n.x, n.y) catch return false;
    return true;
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

fn onConfirmPage(ctx: *context.Context) bool {
    return ctx.match("bond_fill/config_change", full, th).found;
}

fn onEditPage(ctx: *context.Context) bool {
    return ctx.match("bond_fill/formation_confirm", full, th).found;
}

fn abortSafely(ctx: *context.Context) void {
    ctx.log("warn", "编队应用放弃本次变更（未提交）");
    for (0..3) |_| {
        _ = ctx.refresh() catch {};
        if (onConfirmPage(ctx)) return;
        ctx.key(111) catch {};
        _ = ctx.sleepMs(800);
    }
}

fn ensureListReady(ctx: *context.Context, category_needed: bool) bool {
    if (!ctx.match("bond_fill/icon_scale_large", Rect{ .x = 2, .y = 598, .w = 110, .h = 122 }, th).found and
        !ctx.match("inventory/icon_scale_small", Rect{ .x = 2, .y = 598, .w = 110, .h = 122 }, th).found)
    {
        tapRect(ctx, zoom_button, "切换列表图标大小");
        _ = ctx.sleepMs(1000);
    }
    if (!refreshOk(ctx)) return false;
    const all_ready = ctx.match("inventory/filter_all", filter_all_roi, th).found or
        ctx.match("inventory/filter_all_inventory", filter_all_roi, th).found or
        hasText(ctx, filter_all_roi, &.{ "ALL", "all", "全部" });
    if (!all_ready) {
        for (0..5) |_| {
            tapRect(ctx, activity_chip, "移除活动筛选");
            _ = ctx.sleepMs(800);
            if (!refreshOk(ctx)) return false;
            const now_all = ctx.match("inventory/filter_all", filter_all_roi, th).found or
                ctx.match("inventory/filter_all_inventory", filter_all_roi, th).found or
                hasText(ctx, filter_all_roi, &.{ "ALL", "all", "全部" });
            if (now_all) break;
        }
    }
    if (category_needed) {
        if (!ctx.match("inventory/filter_servant_unselected", category_roi, th).found) {
            tapRect(ctx, filter_toggle, "打开筛选面板");
            _ = ctx.sleepMs(1000);
            tapRect(ctx, filter_panel_top, "筛选回顶");
            _ = ctx.sleepMs(500);
            _ = tapHit(ctx, "inventory/filter_confirm", full, "筛选决定");
            _ = ctx.sleepMs(800);
        }
    }
    tapRect(ctx, list_reset, "列表复位顶部");
    _ = ctx.sleepMs(1200);
    return refreshOk(ctx);
}

fn returnFromSelection(ctx: *context.Context) void {
    if (!tapHit(ctx, "summon/back", full, "从选择页返回")) {
        ctx.key(111) catch {};
    }
    _ = ctx.sleepMs(1000);
}

/// 在选择列表中按模板定位并点选（有界滑动）。
fn chooseFromListByTemplate(ctx: *context.Context, tpl_name: []const u8, equip: bool, max_swipes: usize) bool {
    if (!ensureListReady(ctx, !equip)) return false;
    var swipes: usize = 0;
    while (swipes <= max_swipes and !ctx.isCancelled()) : (swipes += 1) {
        if (!refreshOk(ctx)) return false;
        const hit = if (equip)
            matchResizedPoint(ctx, tpl_name, 110, 42, list_roi, equip_th)
        else
            matchResizedPoint(ctx, tpl_name, 158, 158, list_roi, face_th);
        if (hit) |p| {
            const n = vision.toNormalized(p.x, p.y);
            ctx.tap(n.x, n.y) catch return false;
            _ = ctx.sleepMs(1000);
            return true;
        }
        const s = vision.toNormalized(600, 560);
        const e = vision.toNormalized(if (equip) @as(i32, 404) else @as(i32, 236), 560 - (if (equip) @as(i32, 156) else @as(i32, 324)));
        ctx.swipe(s.x, s.y, e.x, e.y, 400) catch {};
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
            const name = std.fmt.allocPrint(alloc, "NarrowFigures/{s}", .{stem}) catch continue;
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
            const name = std.fmt.allocPrint(alloc, "EquipFaces/team/{s}", .{stem}) catch continue;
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
    // MaaFgo current_bond_completion_action: 编队卡 NarrowFigures (185x184) 固定在槽位 y+64。
    return .{ .x = slot.x, .y = slot.y + 64, .w = 185, .h = 184 };
}

fn equipCardCrop(slot: Rect) Rect {
    // MaaFgo EQUIP_TEAM_ROIS(187x120)，EquipFaces/team 模板 152x86 水平居中、顶部在槽位 y-1。
    return .{ .x = slot.x + @divTrunc(slot.w - 152, 2), .y = slot.y - 1, .w = 152, .h = 86 };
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
    // OCR 兜底：仅识别卡片顶部区域文本
    for (servant_slots, 0..) |slot, i| {
        if (hasText(ctx, .{ .x = slot.x, .y = slot.y, .w = slot.w, .h = 130 }, &.{ "助战", "支援" })) return i;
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
    _ = ctx.sleepMs(700);
    if (!refreshOk(ctx)) return false;
    if (tapHit(ctx, "bond_fill/unequip", full, "卸下礼装")) {
        _ = ctx.sleepMs(400);
        _ = refreshOk(ctx);
        _ = tapHit(ctx, "bond_fill/equip_confirm", full, "确认卸下");
        _ = ctx.sleepMs(900);
        _ = refreshOk(ctx);
        return true;
    }
    // 可能是直接打开选择列表（空槽或已空）：返回编辑页
    if (onEditPage(ctx)) return true;
    returnFromSelection(ctx);
    _ = refreshOk(ctx);
    return false;
}

fn selectServantForSlot(ctx: *context.Context, srows: []const tables.ServantListRow, slot_roi: Rect, slot_i: usize, servant_id: []const u8) bool {
    const row = tables.findServantListById(srows, servant_id) orelse {
        ctx.logf("warn", "编队应用中槽位 {d} 从者 ID {s} 不在图鉴表", .{ slot_i + 1, servant_id });
        return false;
    };
    const stem = firstTemplateStem(row.images_raw);
    if (stem.len == 0) return false;
    const tpl = std.fmt.allocPrint(ctx.deps.allocator, "servant_face/{s}", .{stem}) catch return false;
    defer ctx.deps.allocator.free(tpl);
    tapRect(ctx, slot_roi, "选择从者槽");
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx)) return false;
    // 若仍停留在弹窗（如“解除”确认），先取消/退出；非选择列表时不要盲选。
    if (onEditPage(ctx)) {
        ctx.log("warn", "点击从者槽后未进入选择列表");
        return false;
    }
    if (!chooseFromListByTemplate(ctx, tpl, false, 18)) {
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
    // 已有礼装先卸下
    if (!slotEmpty(ctx, slot_roi, 35, 40)) {
        tapRect(ctx, slot_roi, "点击已有礼装槽");
        _ = ctx.sleepMs(700);
        if (!refreshOk(ctx)) return false;
        if (tapHit(ctx, "bond_fill/unequip", full, "卸下礼装")) {
            _ = ctx.sleepMs(400);
            _ = refreshOk(ctx);
            _ = tapHit(ctx, "bond_fill/equip_confirm", full, "确认卸下");
            _ = ctx.sleepMs(900);
            _ = refreshOk(ctx);
        } else if (!onEditPage(ctx)) {
            returnFromSelection(ctx);
            _ = refreshOk(ctx);
        }
    }
    tapRect(ctx, slot_roi, "选择礼装槽");
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx)) return false;
    if (onEditPage(ctx)) {
        ctx.log("warn", "点击礼装槽后未进入选择列表");
        return false;
    }
    if (!chooseFromListByTemplate(ctx, tpl, true, 22)) {
        ctx.logf("warn", "选择列表未找到目标礼装 {s}", .{equip_id});
        returnFromSelection(ctx);
        return false;
    }
    _ = refreshOk(ctx);
    return onEditPage(ctx);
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

    // 进入编辑页
    if (!tapHit(ctx, "bond_fill/config_change", full, "配置变更")) return error.EditEnterFailed;
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx) or !onEditPage(ctx)) {
        ctx.log("error", "应用编队失败：未能进入编队编辑页");
        return error.EditEnterFailed;
    }

    const alloc = ctx.deps.allocator;
    const srows_opt = tables.loadServantList(alloc) catch null;
    defer if (srows_opt) |rows| alloc.free(rows);
    const srows: []const tables.ServantListRow = if (srows_opt) |rows| rows else &.{};
    const erows_opt = tables.loadEquipList(alloc) catch null;
    defer if (erows_opt) |rows| alloc.free(rows);
    const erows: []const tables.EquipListRow = if (erows_opt) |rows| rows else &.{};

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
        // 从者位
        const s_slot = servant_slots[i];
        if (lineup.slots[i].servant_len > 0) {
            if (!selectServantForSlot(ctx, srows, s_slot, i, lineup.slots[i].servant())) {
                abortSafely(ctx);
                return error.SlotReplaceFailed;
            }
        } else {
            // 空槽配置：不替换已有从者（保持原样并警告）
            ctx.logf("warn", "编队槽位 {d} 未配置从者，保留游戏当前从者", .{i + 1});
        }
        if (!refreshOk(ctx) or !onEditPage(ctx)) {
            abortSafely(ctx);
            return error.SlotReplaceFailed;
        }
        // 礼装位
        const e_slot = equip_slots[i];
        if (lineup.slots[i].equip_len > 0) {
            if (!selectEquipForSlot(ctx, erows, e_slot, i, lineup.slots[i].equip())) {
                abortSafely(ctx);
                return error.SlotReplaceFailed;
            }
        } else {
            // 未配置礼装：若已有礼装则卸下（失败仅告警）
            if (!slotEmpty(ctx, e_slot, 35, 40)) {
                _ = clearExistingEquipSlot(ctx, e_slot);
            }
        }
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
    if (!tapHit(ctx, "bond_fill/formation_confirm", full, "编队决定")) {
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
