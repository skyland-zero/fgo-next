//! 构建从者库（inventory-scan）：MaaFgo `构建个人从者礼装库.json` +
//! `inventory_scan_action.py` 的**从者部分**在本工程的落地（礼装部分暂缓）。
//!
//! 权威来源与纪律：
//!   - 网格/识别常量逐字平移 MaaFgo：小图标 8 列 x 149px 行距、星级锚求行相位、
//!     头像特征 48x38(3 通道) 零均值归一化、CCOEFF 0.50 / 次优差 0.06、
//!     滚动条到底 + 内容静止各 3 轮。
//!   - 点击一律识别驱动：模板命中中心 / 已确认面板的 UI 矩形派生点；
//!     OpenCV 不可用或模板缺失即 fail-closed，不写半截结果覆盖旧文件。
//!   - 头像模板 `servant_face/f_*.png`（2572 张，MaaFgo AGPL-3.0）通过
//!     `-templates-fallback` 复用旧工程资源；图鉴表 `tables/servantlist.tsv`
//!     由 `dev/gen_servantlist.ps1` 从 MaaFgo `servant_list.json` 生成。
//!   - MaaFgo 的 CCOEFF 特征相似度与本工程 SQDIFF 模板分数是两套量纲，
//!     这里按其 Python 的特征矩阵点积语义实现，不做阈值换算。

const std = @import("std");
const api = @import("../api.zig");
const context = @import("context.zig");
const detect_mod = @import("detect.zig");
const vision = @import("../vision.zig");
const tables = @import("../tables.zig");
const task_farm = @import("task_farm.zig");

pub const task_id = "inventory-scan";

const Rect = vision.Rect;

// ---------------------------------------------------------------- MaaFgo 常量
// 进池导航（base pipeline，1280x720 基准，CCOEFF→SQDIFF 约 0.10~0.15）。
const menu_roi = Rect{ .x = 1089, .y = 599, .w = 191, .h = 86 };
const formation_roi = Rect{ .x = 185, .y = 521, .w = 235, .h = 178 };
const servant_entry_roi = Rect{ .x = 640, .y = 67, .w = 598, .h = 526 };
const icon_small_roi = Rect{ .x = 2, .y = 598, .w = 110, .h = 122 };
const filter_all_roi = Rect{ .x = 624, .y = 80, .w = 276, .h = 85 };
const servant_category_roi = Rect{ .x = 108, .y = 28, .w = 433, .h = 617 };
const filter_toggle = Rect{ .x = 972, .y = 122, .w = 19, .h = 10 };
const filter_panel_top = Rect{ .x = 1135, .y = 99, .w = 1, .h = 1 };
const activity_filter_chip = Rect{ .x = 753, .y = 118, .w = 44, .h = 17 };
const icon_scale_btn = Rect{ .x = 19, .y = 670, .w = 11, .h = 10 };
const list_reset_btn = Rect{ .x = 1231, .y = 186, .w = 21, .h = 6 };

// 小图标 8 列网格（inventory_scan_action.py L68-98）。
const card_x = [8]i32{ 83, 223, 362, 502, 642, 781, 921, 1061 };
const card_w: i32 = 123;
const row_pitch: i32 = 149;
const rarity_search_top: i32 = 165;
const rarity_search_bottom: i32 = 708;
const rarity_to_card_top: i32 = 101;
const rarity_threshold: f64 = 0.90;
const rarity_min_columns: usize = 4;
const servant_overview_scale: f64 = 1.04;
const feature_w: u32 = 48;
const feature_h: u32 = 38;
const coarse_w: u32 = 12;
const coarse_h: u32 = 12;
const servant_threshold: f64 = 0.50;
const servant_margin: f64 = 0.06;
const coarse_candidates: usize = 32;
const stability_delta: i32 = 6;

const FeatureRegion = struct { x1: i32, y1: i32, x2: i32, y2: i32 };
const feature_regions = [_]FeatureRegion{
    .{ .x1 = 33, .y1 = 33, .x2 = 118, .y2 = 76 },
    .{ .x1 = 33, .y1 = 33, .x2 = 118, .y2 = 64 }, // 底部只露上半张卡时用短裁剪
};

const th_template: f64 = 0.14;

const Observed = struct {
    id: []const u8,
    name: []const u8,
    class: []const u8,
    collection_no: i32,
    rarity: i32,
    template: []const u8,
    score: f64,
    cx: i32,
    cy: i32,
};

// ---------------------------------------------------------------- 通用小工具
fn refreshOk(ctx: *context.Context) bool {
    _ = ctx.refresh() catch return false;
    return true;
}

fn tapRect(ctx: *context.Context, r: Rect, label: []const u8) void {
    const c = r.center();
    const n = vision.toNormalized(c.x, c.y);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, c.x, c.y });
    ctx.tap(n.x, n.y) catch {};
}

fn tapMatch(ctx: *context.Context, name: []const u8, r: Rect, label: []const u8) bool {
    const hit = ctx.match(name, r, th_template);
    if (!hit.found) return false;
    const n = vision.toNormalized(hit.x, hit.y);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, hit.x, hit.y });
    ctx.tap(n.x, n.y) catch return false;
    return true;
}

fn hasAnyText(ctx: *context.Context, r: Rect, needles: []const []const u8) bool {
    const text = ctx.ocrText(r) catch return false;
    defer ctx.deps.allocator.free(text);
    for (needles) |n| {
        if (std.mem.indexOf(u8, text, n) != null) return true;
    }
    return false;
}

// ---------------------------------------------------------------- 特征向量
/// MaaFgo `_normalized_vector`：resize 到 size 后按 3 通道展开，减均值、L2 归一。
fn normalizedVector(alloc: std.mem.Allocator, img: *const vision.RgbaImage, w: u32, h: u32, gray: bool) ![]f32 {
    const channels: usize = if (gray) 1 else 3;
    const n: usize = @as(usize, w) * h * channels;
    var scaled = try vision.resize(alloc, img, w, h);
    defer scaled.deinit(alloc);
    const v = try alloc.alloc(f32, n);
    errdefer alloc.free(v);
    var sum: f64 = 0;
    for (0..@as(usize, w) * h) |i| {
        if (gray) {
            const p = scaled.pix[i * 4 ..][0..3];
            const g: f64 = (@as(f64, @floatFromInt(p[0])) + @as(f64, @floatFromInt(p[1])) + @as(f64, @floatFromInt(p[2]))) / 3.0;
            v[i] = @floatCast(g);
            sum += g;
        } else {
            const p = scaled.pix[i * 4 ..][0..3];
            for (0..3) |c| {
                const x: f64 = @floatFromInt(p[c]);
                v[i * 3 + c] = @floatCast(x);
                sum += x;
            }
        }
    }
    const mean = sum / @as(f64, @floatFromInt(n));
    var norm_sq: f64 = 0;
    for (v) |*x| {
        x.* -= @floatCast(mean);
        norm_sq += @as(f64, x.*) * x.*;
    }
    if (norm_sq <= 1e-12) return error.EmptyFeature;
    const norm = @sqrt(norm_sq);
    for (v) |*x| x.* /= @floatCast(norm);
    return v;
}

fn dot(a: []const f32, b: []const f32) f64 {
    var s: f64 = 0;
    for (a, b) |x, y| s += @as(f64, x) * y;
    return s;
}

const Variant = struct {
    id: []const u8,
    template: []const u8,
    region: usize,
    fine: []f32,
    coarse: []f32,
};

const Db = struct {
    alloc: std.mem.Allocator,
    variants: []Variant,
    covered: usize,
    missing: usize,

    fn deinit(self: *Db) void {
        for (self.variants) |v| {
            self.alloc.free(v.fine);
            self.alloc.free(v.coarse);
        }
        self.alloc.free(self.variants);
        self.* = undefined;
    }
};

fn initDb(ctx: *context.Context, catalog: []const tables.ServantListRow) !Db {
    const alloc = ctx.deps.allocator;
    var list: std.ArrayList(Variant) = .empty;
    errdefer {
        for (list.items) |v| {
            alloc.free(v.fine);
            alloc.free(v.coarse);
        }
        list.deinit(alloc);
    }
    var covered: usize = 0;
    var missing: usize = 0;
    for (catalog) |row| {
        var found = false;
        var images = std.mem.splitScalar(u8, row.images_raw, ',');
        while (images.next()) |stem| {
            if (stem.len == 0) continue;
            const name = try std.fmt.allocPrint(alloc, "servant_face/{s}", .{stem});
            defer alloc.free(name);
            var face = ctx.templateImage(name) catch continue;
            defer face.deinit(alloc);
            // 模板统一到 118x118（MaaFgo SERVANT_FACE_SIZE）。
            var square = try vision.resize(alloc, &face, 118, 118);
            defer square.deinit(alloc);
            for (feature_regions, 0..) |reg, ri| {
                var crop = try vision.crop(alloc, &square, .{
                    .x = reg.x1,
                    .y = reg.y1,
                    .w = reg.x2 - reg.x1,
                    .h = reg.y2 - reg.y1,
                });
                defer crop.deinit(alloc);
                const fine = normalizedVector(alloc, &crop, feature_w, feature_h, false) catch continue;
                const coarse = normalizedVector(alloc, &crop, coarse_w, coarse_h, true) catch {
                    alloc.free(fine);
                    continue;
                };
                try list.append(alloc, .{
                    .id = row.id,
                    .template = stem,
                    .region = ri,
                    .fine = fine,
                    .coarse = coarse,
                });
                found = true;
            }
        }
        if (found) covered += 1 else missing += 1;
    }
    if (list.items.len == 0) return error.ServantTemplatesUnavailable;
    ctx.logf("info", "头像特征库就绪：{d} 个变体，图鉴覆盖 {d}，缺图 {d}", .{ list.items.len, covered, missing });
    return .{ .alloc = alloc, .variants = try list.toOwnedSlice(alloc), .covered = covered, .missing = missing };
}

// ---------------------------------------------------------------- 星级锚 / 行相位
// ---------------------------------------------------------------- 礼装（EquipFaces）
const equip_x_offset: i32 = 11;
const equip_template_size = vision.Rect{ .x = 0, .y = 0, .w = 110, .h = 42 };
const equip_template_top_offset: i32 = 24;
const equip_cut_top: i32 = 15;
const equip_feature_w: u32 = 64;
const equip_feature_h: u32 = 18;
const equip_coarse_w: u32 = 16;
const equip_coarse_h: u32 = 6;
const equip_threshold: f64 = 0.85;
const equip_margin: f64 = 0.15;
const equip_direct_radius: i32 = 5;
const equip_direct_threshold: f64 = 0.88;
const equip_swipe_top = 560;
const equip_swipe_bottom = 360;
const equip_tab = Rect{ .x = 269, .y = 118, .w = 46, .h = 21 };
const equip_tab_roi = Rect{ .x = 202, .y = 98, .w = 168, .h = 61 };
const equip_bond_roi = Rect{ .x = 160, .y = 90, .w = 900, .h = 500 };

const EquipObserved = struct {
    id: []const u8,
    name: []const u8,
    collection_no: i32,
    rarity: i32,
    filter_tag: []const u8,
    template: []const u8,
    score: f64,
    cx: i32,
    cy: i32,
};

const EquipVariant = struct {
    id: []const u8,
    template: []const u8,
    /// template 的独立副本（names 列表在每行结束后释放）。
    owned_name: []u8,
    fine: []f32,
    coarse: []f32,
    /// 完整 110x42 模板（用于最终 CCOEFF 复核）。
    full: vision.RgbaImage,
};

const EquipDb = struct {
    alloc: std.mem.Allocator,
    variants: []EquipVariant,
    covered: usize,
    missing: usize,

    fn deinit(self: *EquipDb) void {
        for (self.variants) |*v| {
            self.alloc.free(v.fine);
            self.alloc.free(v.coarse);
            self.alloc.free(v.owned_name);
            v.full.deinit(self.alloc);
        }
        self.alloc.free(self.variants);
        self.* = undefined;
    }
};

fn initEquipDb(ctx: *context.Context, catalog: []const tables.EquipListRow) !EquipDb {
    const alloc = ctx.deps.allocator;
    var list: std.ArrayList(EquipVariant) = .empty;
    errdefer {
        for (list.items) |*v| {
            alloc.free(v.fine);
            alloc.free(v.coarse);
            alloc.free(v.owned_name);
            v.full.deinit(alloc);
        }
        list.deinit(alloc);
    }
    var covered: usize = 0;
    var missing: usize = 0;
    for (catalog) |row| {
        var found = false;
        var names: std.ArrayList([]u8) = .empty;
        defer {
            for (names.items) |n| alloc.free(n);
            names.deinit(alloc);
        }
        var images = std.mem.splitScalar(u8, row.images_raw, ',');
        while (images.next()) |stem| {
            if (stem.len > 0) try names.append(alloc, try alloc.dupe(u8, stem));
        }
        // MaaFgo 兜底：目录缺 images 时按 f_{id}0 规则补一次。
        const fallback = try std.fmt.allocPrint(alloc, "f_{s}0", .{row.id});
        defer alloc.free(fallback);
        var has_fallback = false;
        for (names.items) |n| {
            if (std.mem.eql(u8, n, fallback)) has_fallback = true;
        }
        if (!has_fallback) try names.append(alloc, try alloc.dupe(u8, fallback));

        for (names.items) |stem| {
            const name = try std.fmt.allocPrint(alloc, "EquipFaces/list/{s}", .{stem});
            defer alloc.free(name);
            var img = ctx.templateImage(name) catch continue;
            defer img.deinit(alloc);
            var full = try vision.resize(alloc, &img, equip_template_size.w, equip_template_size.h);
            errdefer full.deinit(alloc);
            var cut = try vision.crop(alloc, &full, .{
                .x = 0,
                .y = equip_cut_top,
                .w = equip_template_size.w,
                .h = equip_template_size.h - equip_cut_top,
            });
            defer cut.deinit(alloc);
            const fine = normalizedVector(alloc, &cut, equip_feature_w, equip_feature_h, false) catch continue;
            const coarse = normalizedVector(alloc, &cut, equip_coarse_w, equip_coarse_h, true) catch {
                alloc.free(fine);
                continue;
            };
            var variant = EquipVariant{
                .id = row.id,
                .template = stem,
                .owned_name = try alloc.dupe(u8, stem),
                .fine = fine,
                .coarse = coarse,
                .full = full,
            };
            variant.template = variant.owned_name;
            try list.append(alloc, variant);
            found = true;
        }
        if (found) covered += 1 else missing += 1;
    }
    if (list.items.len == 0) return error.EquipTemplatesUnavailable;
    ctx.logf("info", "礼装特征库就绪：{d} 个变体，图鉴覆盖 {d}，缺图 {d}", .{ list.items.len, covered, missing });
    return .{ .alloc = alloc, .variants = try list.toOwnedSlice(alloc), .covered = covered, .missing = missing };
}

/// OpenCV TM_CCOEFF_NORMED（逐通道去均值）的紧凑实现。
fn ccoeffScore(t: *const vision.RgbaImage, frame: *const vision.RgbaImage, ox: i32, oy: i32) f64 {
    if (ox < 0 or oy < 0 or ox + @as(i32, @intCast(t.width)) > @as(i32, @intCast(frame.width)) or
        oy + @as(i32, @intCast(t.height)) > @as(i32, @intCast(frame.height))) return -1;
    var sum_t = [3]f64{ 0, 0, 0 };
    var sum_i = [3]f64{ 0, 0, 0 };
    const n: usize = @as(usize, t.width) * t.height;
    for (0..n) |i| {
        const px = t.pix[i * 4 ..][0..3];
        const fx = frame.pix[(@as(usize, @intCast(oy + @as(i32, @intCast(i / t.width)))) * frame.width + @as(usize, @intCast(ox + @as(i32, @intCast(i % t.width))))) * 4 ..][0..3];
        for (0..3) |c| {
            sum_t[c] += @floatFromInt(px[c]);
            sum_i[c] += @floatFromInt(fx[c]);
        }
    }
    const nf: f64 = @floatFromInt(n);
    var cross: f64 = 0;
    var t_sq: f64 = 0;
    var i_sq: f64 = 0;
    for (0..n) |i| {
        const px = t.pix[i * 4 ..][0..3];
        const fx = frame.pix[(@as(usize, @intCast(oy + @as(i32, @intCast(i / t.width)))) * frame.width + @as(usize, @intCast(ox + @as(i32, @intCast(i % t.width))))) * 4 ..][0..3];
        for (0..3) |c| {
            const tv = @as(f64, @floatFromInt(px[c])) - sum_t[c] / nf;
            const iv = @as(f64, @floatFromInt(fx[c])) - sum_i[c] / nf;
            cross += tv * iv;
            t_sq += tv * tv;
            i_sq += iv * iv;
        }
    }
    if (t_sq <= 0 or i_sq <= 0) return -1;
    return cross / @sqrt(t_sq * i_sq);
}

/// 礼装页整页匹配（粗筛 + 完整模板复核），按 id 去重。
fn equipPageHits(ctx: *context.Context, db: *const EquipDb, origins: []const i32, out: *std.StringHashMap(EquipObserved)) !void {
    const alloc = ctx.deps.allocator;
    const frame = ctx.frame() orelse return;
    for (origins) |oy| {
        for (card_x) |x| {
            const face_x = x + equip_x_offset;
            const feature_y = oy + equip_template_top_offset + equip_cut_top;
            if (feature_y < rarity_search_top or feature_y + 27 > rarity_search_bottom) continue;
            var crop = vision.crop(alloc, frame, .{ .x = face_x, .y = feature_y, .w = 110, .h = 27 }) catch continue;
            defer crop.deinit(alloc);
            const coarse = normalizedVector(alloc, &crop, equip_coarse_w, equip_coarse_h, true) catch continue;
            defer alloc.free(coarse);
            const fine = normalizedVector(alloc, &crop, equip_feature_w, equip_feature_h, false) catch continue;
            defer alloc.free(fine);

            var top_hits: [coarse_candidates]CoarseHit = undefined;
            var top_len: usize = 0;
            for (db.variants, 0..) |v, vi| {
                const s = dot(coarse, v.coarse);
                var exists = false;
                for (top_hits[0..top_len]) |*h| {
                    if (std.mem.eql(u8, h.id, v.id)) {
                        exists = true;
                        if (s > h.score) {
                            h.score = s;
                            h.variant = vi;
                        }
                        break;
                    }
                }
                if (exists) continue;
                if (top_len < coarse_candidates) {
                    top_hits[top_len] = .{ .id = v.id, .variant = vi, .score = s };
                    top_len += 1;
                } else {
                    var worst: usize = 0;
                    for (top_hits[1..top_len], 1..) |h, i| {
                        if (h.score < top_hits[worst].score) worst = i;
                    }
                    if (s > top_hits[worst].score) top_hits[worst] = .{ .id = v.id, .variant = vi, .score = s };
                }
            }
            var best: ?struct { score: f64, v: EquipVariant } = null;
            var second: f64 = -1;
            for (top_hits[0..top_len]) |h| {
                const v = db.variants[h.variant];
                const s = dot(fine, v.fine);
                if (best == null or s > best.?.score) {
                    if (best) |old| second = old.score;
                    best = .{ .score = s, .v = v };
                } else if (s > second) second = s;
            }
            const b = best orelse continue;
            if (b.score < equip_threshold or b.score - second < equip_margin) continue;

            // 完整 110x42 模板在预期位置 ±5px 内做 CCOEFF 复核。
            const cx = face_x + 55;
            const cy = feature_y + 13;
            const expect_x = cx - 55;
            const expect_y = cy - 13 - equip_cut_top;
            var direct_best: f64 = -1;
            var dy: i32 = -equip_direct_radius;
            while (dy <= equip_direct_radius) : (dy += 1) {
                var dx: i32 = -equip_direct_radius;
                while (dx <= equip_direct_radius) : (dx += 1) {
                    const s = ccoeffScore(&b.v.full, frame, expect_x + dx, expect_y + dy);
                    if (s > direct_best) direct_best = s;
                }
            }
            if (direct_best < equip_direct_threshold) continue;
            const row = tables.findEquipListById(equip_catalog, b.v.id) orelse continue;
            const hit = EquipObserved{
                .id = b.v.id,
                .name = row.name,
                .collection_no = row.collection_no,
                .rarity = row.rarity,
                .filter_tag = row.filter_tag,
                .template = b.v.template,
                .score = direct_best,
                .cx = cx,
                .cy = cy,
            };
            if (out.get(hit.id)) |old| {
                if (hit.score > old.score) try out.put(hit.id, hit);
            } else {
                try out.put(hit.id, hit);
            }
        }
    }
}

var equip_catalog: []const tables.EquipListRow = &.{};

fn equipStableHits(ctx: *context.Context, db: *const EquipDb, origins: []const i32, alloc: std.mem.Allocator, anchor: *const Anchor) !std.StringHashMap(EquipObserved) {
    var first: std.StringHashMap(EquipObserved) = .init(alloc);
    errdefer first.deinit();
    try equipPageHits(ctx, db, origins, &first);
    _ = ctx.sleepMs(350);
    if (!refreshOk(ctx)) return first;
    const origins2 = (try rowOrigins(ctx, alloc, anchor)) orelse return first;
    defer alloc.free(origins2);
    var second: std.StringHashMap(EquipObserved) = .init(alloc);
    defer second.deinit();
    try equipPageHits(ctx, db, origins2, &second);
    var result: std.StringHashMap(EquipObserved) = .init(alloc);
    errdefer result.deinit();
    var it = first.valueIterator();
    while (it.next()) |hit| {
        if (second.get(hit.id)) |other| {
            if (@abs(hit.cx - other.cx) <= stability_delta and @abs(hit.cy - other.cy) <= stability_delta) {
                try result.put(hit.id, hit.*);
            }
        }
    }
    first.deinit();
    return result;
}

fn hsvOrangeRatio(ctx: *context.Context, roi: Rect) f64 {
    const img = ctx.frame() orelse return 0;
    var count: usize = 0;
    var total: usize = 0;
    var y: i32 = roi.y;
    while (y < roi.y + roi.h and y < @as(i32, @intCast(img.height))) : (y += 1) {
        var x: i32 = roi.x;
        while (x < roi.x + roi.w and x < @as(i32, @intCast(img.width))) : (x += 1) {
            const p = img.pix[(@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4 ..][0..3];
            const mx: f64 = @floatFromInt(@max(p[0], @max(p[1], p[2])));
            const mn: f64 = @floatFromInt(@min(p[0], @min(p[1], p[2])));
            total += 1;
            if (mx < 80 or mx - mn < 8) continue;
            const d = mx - mn;
            const r: f64 = @floatFromInt(p[0]);
            const g: f64 = @floatFromInt(p[1]);
            const b: f64 = @floatFromInt(p[2]);
            var hue: f64 = 0;
            if (mx == r) {
                hue = 60 * @mod((g - b) / d, 6.0);
            } else if (mx == g) {
                hue = 60 * ((b - r) / d + 2);
            } else {
                hue = 60 * ((r - g) / d + 4);
            }
            // OpenCV HSV 色相 0..180。
            hue /= 2;
            if (mx > 0 and (mx - mn) / mx * 255 >= 80 and hue >= 5 and hue <= 30) count += 1;
        }
    }
    if (total == 0) return 0;
    return @as(f64, @floatFromInt(count)) / @as(f64, @floatFromInt(total));
}

const Anchor = struct {
    w: usize,
    h: usize,
    rgb: []f32,
    mask: []bool,
    norm: f64,

    fn deinit(self: *Anchor, alloc: std.mem.Allocator) void {
        alloc.free(self.rgb);
        alloc.free(self.mask);
        self.* = undefined;
    }
};

fn loadAnchor(ctx: *context.Context) !Anchor {
    const alloc = ctx.deps.allocator;
    var img = try ctx.templateImage("inventory/rarity1_0");
    defer img.deinit(alloc);
    const n: usize = @as(usize, img.width) * img.height;
    const rgb = try alloc.alloc(f32, n * 3);
    errdefer alloc.free(rgb);
    const mask = try alloc.alloc(bool, n);
    errdefer alloc.free(mask);
    var norm_sq: f64 = 0;
    for (0..n) |i| {
        const p = img.pix[i * 4 ..][0..3];
        const green = p[1] >= 250 and p[0] <= 5 and p[2] <= 5;
        mask[i] = !green;
        for (0..3) |c| {
            const x: f32 = if (green) 0 else @floatFromInt(p[c]);
            rgb[i * 3 + c] = x;
            norm_sq += @as(f64, x) * x;
        }
    }
    if (norm_sq <= 0) return error.EmptyMask;
    return .{ .w = img.width, .h = img.height, .rgb = rgb, .mask = mask, .norm = @sqrt(norm_sq) };
}

/// MaaFgo TM_CCORR_NORMED（带绿幕 mask）的单点分数。
fn anchorScore(a: *const Anchor, frame: *const vision.RgbaImage, ox: i32, oy: i32) f64 {
    var num: f64 = 0;
    var den: f64 = 0;
    for (0..a.h) |yy| {
        const fy: usize = @intCast(oy + @as(i32, @intCast(yy)));
        if (fy >= frame.height) return 0;
        for (0..a.w) |xx| {
            const idx = yy * a.w + xx;
            if (!a.mask[idx]) continue;
            const fx: usize = @intCast(ox + @as(i32, @intCast(xx)));
            if (fx >= frame.width) return 0;
            const p = frame.pix[(fy * frame.width + fx) * 4 ..][0..3];
            for (0..3) |c| {
                const iv: f64 = @floatFromInt(p[c]);
                num += @as(f64, a.rgb[idx * 3 + c]) * iv;
                den += iv * iv;
            }
        }
    }
    if (den <= 0) return 0;
    return num / (a.norm * @sqrt(den));
}

const RowCandidate = struct {
    origins: []i32,
    rows: usize,
    support: usize,
    score_sum: f64,
};

fn betterRow(a: RowCandidate, b: RowCandidate) bool {
    if (a.rows != b.rows) return a.rows > b.rows;
    if (a.support != b.support) return a.support > b.support;
    return a.score_sum > b.score_sum;
}

/// 8 列星级曲线 → 至少两行、间距 149px 的整页相位，外推卡片顶部行。
fn rowOrigins(ctx: *context.Context, alloc: std.mem.Allocator, a: *const Anchor) !?[]i32 {
    const img = ctx.frame() orelse return null;
    const len: usize = @intCast(rarity_search_bottom - rarity_search_top - @as(i32, @intCast(a.h)) + 1);
    if (len == 0) return null;
    var curves = try alloc.alloc([]f32, card_x.len);
    defer {
        for (curves) |c| alloc.free(c);
        alloc.free(curves);
    }
    for (card_x, 0..) |x, ci| {
        curves[ci] = try alloc.alloc(f32, len);
        for (curves[ci], 0..) |*slot, yi| {
            const y = rarity_search_top + @as(i32, @intCast(yi));
            var best: f64 = 0;
            var dx: i32 = 0;
            while (dx <= card_w - @as(i32, @intCast(a.w))) : (dx += 1) {
                const s = anchorScore(a, img, x + dx, y);
                if (s > best) best = s;
                if (best >= 0.99) break;
            }
            slot.* = @floatCast(best);
        }
    }

    var best_candidate: ?RowCandidate = null;
    defer if (best_candidate) |c| alloc.free(c.origins);
    var phase: i32 = 0;
    while (phase < row_pitch) : (phase += 1) {
        const first = rarity_search_top + @mod(phase - rarity_search_top, row_pitch);
        var rows: usize = 0;
        var support_sum: usize = 0;
        var score_sum: f64 = 0;
        var first_star_y: i32 = 0;
        var star_y = first;
        const last_star = rarity_search_bottom - @as(i32, @intCast(a.h));
        while (star_y <= last_star) : (star_y += row_pitch) {
            const index: usize = @intCast(star_y - rarity_search_top);
            var support: usize = 0;
            var mean_score: f64 = 0;
            for (curves) |curve| {
                const s: f64 = curve[index];
                mean_score += s;
                if (s >= rarity_threshold) support += 1;
            }
            if (support >= rarity_min_columns) {
                if (rows == 0) first_star_y = star_y;
                rows += 1;
                support_sum += support;
                score_sum += mean_score / @as(f64, @floatFromInt(card_x.len));
            }
        }
        if (rows < 2) continue;
        const card_phase = @mod(first_star_y - rarity_to_card_top, row_pitch);
        var origins: std.ArrayList(i32) = .empty;
        errdefer origins.deinit(alloc);
        var top = card_phase;
        while (top < 720) : (top += row_pitch) try origins.append(alloc, top);
        const candidate = RowCandidate{
            .origins = try origins.toOwnedSlice(alloc),
            .rows = rows,
            .support = support_sum,
            .score_sum = score_sum,
        };
        if (best_candidate == null or betterRow(candidate, best_candidate.?)) {
            if (best_candidate) |old| alloc.free(old.origins);
            best_candidate = candidate;
        } else {
            alloc.free(candidate.origins);
        }
    }
    const result = best_candidate orelse return null;
    return result.origins;
}

// ---------------------------------------------------------------- 页面身份匹配
const CoarseHit = struct { id: []const u8, variant: usize, score: f64 };

fn finerHit(ctx: *context.Context, db: *const Db, frame: *const vision.RgbaImage, origin_y: i32, x: i32, reg: FeatureRegion) ?Observed {
    const alloc = ctx.deps.allocator;
    const scaled_x = @as(i32, @intFromFloat(@as(f64, @floatFromInt(reg.x1)) * servant_overview_scale));
    const scaled_y = @as(i32, @intFromFloat(@as(f64, @floatFromInt(reg.y1)) * servant_overview_scale));
    const scaled_x2 = @as(i32, @intFromFloat(@as(f64, @floatFromInt(reg.x2)) * servant_overview_scale));
    const scaled_y2 = @as(i32, @intFromFloat(@as(f64, @floatFromInt(reg.y2)) * servant_overview_scale));
    const top = origin_y + scaled_y;
    const bottom = origin_y + scaled_y2;
    const left = x + scaled_x;
    const right = x + scaled_x2; // +3 抖动在真机校准时再补，先按主区域/短区域两档
    if (top < rarity_search_top or bottom > rarity_search_bottom or left < 0 or right > 1280) return null;

    var crop = vision.crop(alloc, frame, .{ .x = left, .y = top, .w = right - left, .h = bottom - top }) catch return null;
    defer crop.deinit(alloc);
    const coarse = normalizedVector(alloc, &crop, coarse_w, coarse_h, true) catch return null;
    defer alloc.free(coarse);
    const fine = normalizedVector(alloc, &crop, feature_w, feature_h, false) catch return null;
    defer alloc.free(fine);

    // 第一级：12x12 灰度粗筛，每个图鉴号只留一个最优变体。
    var top_hits: [coarse_candidates]CoarseHit = undefined;
    var top_len: usize = 0;
    for (db.variants, 0..) |v, vi| {
        if (v.region != (if (reg.y2 == 76) @as(usize, 0) else 1)) continue;
        const s = dot(coarse, v.coarse);
        var exists = false;
        for (top_hits[0..top_len]) |*h| {
            if (std.mem.eql(u8, h.id, v.id)) {
                exists = true;
                if (s > h.score) {
                    h.score = s;
                    h.variant = vi;
                }
                break;
            }
        }
        if (exists) continue;
        if (top_len < coarse_candidates) {
            top_hits[top_len] = .{ .id = v.id, .variant = vi, .score = s };
            top_len += 1;
        } else {
            var worst: usize = 0;
            for (top_hits[1..top_len], 1..) |h, i| {
                if (h.score < top_hits[worst].score) worst = i;
            }
            if (s > top_hits[worst].score) top_hits[worst] = .{ .id = v.id, .variant = vi, .score = s };
        }
    }

    // 第二级：对粗筛候选做完整 48x38x3 特征点积，要求唯一性（次优分差）。
    var best: ?struct { score: f64, v: Variant } = null;
    var second: f64 = -1;
    for (top_hits[0..top_len]) |h| {
        const v = db.variants[h.variant];
        const s = dot(fine, v.fine);
        if (best == null or s > best.?.score) {
            if (best) |old| second = old.score;
            best = .{ .score = s, .v = v };
        } else if (s > second) {
            second = s;
        }
    }
    const b = best orelse return null;
    if (b.score < servant_threshold or b.score - second < servant_margin) return null;
    const row = tables.findServantListById(ctx_catalog, b.v.id) orelse return null;
    return .{
        .id = b.v.id,
        .name = row.name,
        .class = row.class,
        .collection_no = row.collection_no,
        .rarity = row.rarity,
        .template = b.v.template,
        .score = b.score,
        .cx = x + @as(i32, @intCast(card_w / 2)),
        .cy = origin_y + @as(i32, @intCast(card_w / 2)),
    };
}

// 当前帧的图鉴表（initDb 时绑定；任务线程单线程持有，无锁）。
var ctx_catalog: []const tables.ServantListRow = &.{};

fn pageHits(ctx: *context.Context, db: *const Db, origins: []const i32, out: *std.StringHashMap(Observed)) !void {
    const frame = ctx.frame() orelse return;
    for (origins) |oy| {
        for (card_x) |x| {
            for (feature_regions, 0..) |reg, ri| {
                // 短裁剪仅用于底部行（主区域超出搜索下界）。
                const y2 = @as(i32, @intFromFloat(@as(f64, @floatFromInt(reg.y2)) * servant_overview_scale));
                if (ri == 1 and oy + y2 <= rarity_search_bottom) continue;
                if (finerHit(ctx, db, frame, oy, x, reg)) |hit| {
                    if (out.get(hit.id)) |old| {
                        if (hit.score > old.score) try out.put(hit.id, hit);
                    } else {
                        try out.put(hit.id, hit);
                    }
                }
            }
        }
    }
}

fn stableHits(ctx: *context.Context, db: *const Db, origins: []const i32, alloc: std.mem.Allocator, anchor: *const Anchor) !std.StringHashMap(Observed) {
    var first: std.StringHashMap(Observed) = .init(alloc);
    errdefer first.deinit();
    try pageHits(ctx, db, origins, &first);
    _ = ctx.sleepMs(350);
    if (!refreshOk(ctx)) return first;
    const origins2 = (try rowOrigins(ctx, alloc, anchor)) orelse return first;
    defer alloc.free(origins2);
    var second: std.StringHashMap(Observed) = .init(alloc);
    defer second.deinit();
    try pageHits(ctx, db, origins2, &second);

    var result: std.StringHashMap(Observed) = .init(alloc);
    errdefer result.deinit();
    var it = first.valueIterator();
    while (it.next()) |hit| {
        if (second.get(hit.id)) |other| {
            if (@abs(hit.cx - other.cx) <= stability_delta and @abs(hit.cy - other.cy) <= stability_delta) {
                try result.put(hit.id, hit.*);
            }
        }
    }
    first.deinit();
    return result;
}

// ---------------------------------------------------------------- 到底检测
fn scrollThumbBottom(ctx: *context.Context, alloc: std.mem.Allocator) !?i32 {
    const img = ctx.frame() orelse return null;
    const x0: usize = 1210;
    const x1: usize = 1275;
    const y0: usize = 165;
    const y1: usize = 715;
    const w = x1 - x0;
    const h = y1 - y0;
    const mask = try alloc.alloc(bool, w * h);
    defer alloc.free(mask);
    for (0..h) |yy| {
        for (0..w) |xx| {
            const p = img.pix[((y0 + yy) * img.width + x0 + xx) * 4 ..][0..3];
            const mx: u16 = @max(p[0], @max(p[1], p[2]));
            const mn: u16 = @min(p[0], @min(p[1], p[2]));
            const sat: u32 = if (mx == 0) 0 else @as(u32, mx - mn) * 255 / mx;
            mask[yy * w + xx] = mx > 180 and sat < 80;
        }
    }
    const visited = try alloc.alloc(bool, w * h);
    defer alloc.free(visited);
    @memset(visited, false);
    var stack: std.ArrayList(usize) = .empty;
    defer stack.deinit(alloc);
    var best_area: usize = 0;
    var best_bottom: i32 = -1;
    for (0..h) |yy| {
        for (0..w) |xx| {
            const start = yy * w + xx;
            if (!mask[start] or visited[start]) continue;
            stack.clearRetainingCapacity();
            try stack.append(alloc, start);
            visited[start] = true;
            var min_x: usize = w;
            var max_x: usize = 0;
            var min_y: usize = h;
            var max_y: usize = 0;
            var area: usize = 0;
            while (stack.pop()) |idx| {
                const cy = idx / w;
                const cx = idx % w;
                area += 1;
                min_x = @min(min_x, cx);
                max_x = @max(max_x, cx);
                min_y = @min(min_y, cy);
                max_y = @max(max_y, cy);
                var dy: i32 = -1;
                while (dy <= 1) : (dy += 1) {
                    var dx: i32 = -1;
                    while (dx <= 1) : (dx += 1) {
                        const nx: i32 = @as(i32, @intCast(cx)) + dx;
                        const ny: i32 = @as(i32, @intCast(cy)) + dy;
                        if (nx < 0 or ny < 0 or nx >= @as(i32, @intCast(w)) or ny >= @as(i32, @intCast(h))) continue;
                        const ni: usize = @as(usize, @intCast(ny)) * w + @as(usize, @intCast(nx));
                        if (mask[ni] and !visited[ni]) {
                            visited[ni] = true;
                            try stack.append(alloc, ni);
                        }
                    }
                }
            }
            const bw = max_x - min_x + 1;
            const bh = max_y - min_y + 1;
            if (bw >= 18 and bw <= 30 and bh >= 30 and bh <= 550 and area >= 300 and area > best_area) {
                best_area = area;
                best_bottom = @intCast(y0 + max_y + 1);
            }
        }
    }
    if (best_area == 0) return null;
    return best_bottom;
}

const Signature = struct {
    pix: [232 * 106]u8,

    fn diffMean(a: *const Signature, b: *const Signature) f64 {
        var sum: u64 = 0;
        for (a.pix, b.pix) |x, y| sum += @abs(@as(i32, x) - @as(i32, y));
        return @as(f64, @floatFromInt(sum)) / @as(f64, @floatFromInt(a.pix.len)) / 255.0;
    }
};

fn pageSignature(ctx: *context.Context, alloc: std.mem.Allocator) !Signature {
    const frame = ctx.frame() orelse return error.NoFrame;
    var crop = try vision.crop(alloc, frame, .{ .x = 70, .y = 165, .w = 1160, .h = 530 });
    defer crop.deinit(alloc);
    var small = try vision.resize(alloc, &crop, 232, 106);
    defer small.deinit(alloc);
    var sig: Signature = undefined;
    for (0..232 * 106) |i| {
        const p = small.pix[i * 4 ..][0..3];
        sig.pix[i] = @intCast((@as(u32, p[0]) + p[1] + p[2]) / 3);
    }
    return sig;
}

// ---------------------------------------------------------------- 进池 / 列表准备
fn smallIconsVisible(ctx: *context.Context) bool {
    return ctx.match("inventory/icon_scale_small", icon_small_roi, th_template).found;
}

fn enterInventory(ctx: *context.Context, detect: *detect_mod.Detect) bool {
    const start = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds();
    var entered = false;
    while (!ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        if (smallIconsVisible(ctx)) return true;
        if (entered) {
            // 已经确认进入灵基一览但尚未切到小图标：点左下角缩放按钮，
            // 落点来自已确认的布局检测 ROI 派生，不是写死全屏坐标。
            tapRect(ctx, icon_scale_btn, "切换小图标按钮");
            _ = ctx.sleepMs(1000);
            continue;
        }
        if (tapMatch(ctx, "inventory/menu", menu_roi, "主界面 MENU")) {
            _ = ctx.sleepMs(1000);
            continue;
        }
        if (tapMatch(ctx, "inventory/formation", formation_roi, "编队菜单")) {
            _ = ctx.sleepMs(1000);
            continue;
        }
        if (tapMatch(ctx, "inventory/servant_list_entry", servant_entry_roi, "灵基一览")) {
            entered = true;
            _ = ctx.sleepMs(1500);
            continue;
        }
        if (detect.isMainInterface() and !entered) {
            ctx.log("warn", "主界面未识别到 MENU 抽屉，无法进入灵基一览");
            return false;
        }
        const elapsed = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds() - start;
        if (elapsed > 20_000 * 1_000_000) {
            ctx.log("error", "进入灵基一览超时，停机保留现场");
            return false;
        }
        _ = ctx.sleepMs(500);
    }
    return false;
}

fn filterPanelVisible(ctx: *context.Context) bool {
    if (ctx.match("inventory/filter_reset", .{ .x = 0, .y = 0, .w = 1280, .h = 720 }, th_template).found) return true;
    if (ctx.match("inventory/filter_servant_unselected", servant_category_roi, th_template).found) return true;
    return false;
}

/// 把从者列表复位为「全量 / 小图标 / 顶部」（MaaFgo 筛选重置链）。
fn prepareList(ctx: *context.Context) bool {
    if (!smallIconsVisible(ctx)) {
        ctx.log("error", "当前不是小图标灵基一览仓库页，停机保留现场");
        return false;
    }
    // 已是「无活动筛选（全部）」则跳过筛选面板操作。
    const all_ready = ctx.match("inventory/filter_all", filter_all_roi, th_template).found or
        ctx.match("inventory/filter_all_inventory", filter_all_roi, th_template).found or
        hasAnyText(ctx, filter_all_roi, &.{ "ALL", "all", "全部" });
    if (!all_ready) {
        if (!filterPanelVisible(ctx)) {
            tapRect(ctx, filter_toggle, "打开筛选面板");
            _ = ctx.sleepMs(1200);
        }
        if (!filterPanelVisible(ctx)) {
            ctx.log("error", "筛选面板未能打开，停机保留现场");
            return false;
        }
        tapRect(ctx, filter_panel_top, "筛选面板回顶");
        _ = ctx.sleepMs(500);
        if (!tapMatch(ctx, "inventory/filter_reset", .{ .x = 0, .y = 0, .w = 1280, .h = 720 }, "回到初始设定")) return false;
        _ = ctx.sleepMs(500);
        if (!tapMatch(ctx, "inventory/filter_confirm", .{ .x = 0, .y = 0, .w = 1280, .h = 720 }, "筛选决定(重置)")) return false;
        _ = ctx.sleepMs(1000);
        // 再进筛选，选「从者」分类后决定，保证全量从者。
        tapRect(ctx, filter_toggle, "再次打开筛选面板");
        _ = ctx.sleepMs(1200);
        tapRect(ctx, filter_panel_top, "筛选面板回顶");
        _ = ctx.sleepMs(500);
        var found = false;
        var tries: usize = 0;
        while (tries < 30 and !ctx.isCancelled()) : (tries += 1) {
            if (ctx.match("inventory/filter_servant_unselected", servant_category_roi, th_template).found) {
                _ = tapMatch(ctx, "inventory/filter_servant_unselected", servant_category_roi, "筛选从者分类");
                found = true;
                break;
            }
            const s = vision.toNormalized(500, 560);
            const e = vision.toNormalized(500, 470);
            ctx.swipe(s.x, s.y, e.x, e.y, 250) catch {};
            _ = ctx.sleepMs(300);
            if (!refreshOk(ctx)) return false;
        }
        if (!found) {
            ctx.log("error", "筛选面板未找到「从者」分类，停机保留现场");
            return false;
        }
        _ = ctx.sleepMs(500);
        if (!tapMatch(ctx, "inventory/filter_confirm", .{ .x = 0, .y = 0, .w = 1280, .h = 720 }, "筛选决定(从者)")) return false;
        _ = ctx.sleepMs(1000);
        // 活动筛选条若仍在，逐条移除（max_hit 5）。
        for (0..5) |_| {
            if (!refreshOk(ctx)) return false;
            const all = ctx.match("inventory/filter_all", filter_all_roi, th_template).found or
                ctx.match("inventory/filter_all_inventory", filter_all_roi, th_template).found or
                hasAnyText(ctx, filter_all_roi, &.{ "ALL", "all", "全部" });
            if (all) break;
            tapRect(ctx, activity_filter_chip, "移除活动筛选");
            _ = ctx.sleepMs(1000);
        }
    }
    if (!refreshOk(ctx)) return false;
    if (!smallIconsVisible(ctx)) {
        ctx.log("error", "筛选后小图标布局丢失，停机保留现场");
        return false;
    }
    tapRect(ctx, list_reset_btn, "列表复位顶部");
    _ = ctx.sleepMs(1200);
    return true;
}

// ---------------------------------------------------------------- 输出
fn tapTemplateFull(ctx: *context.Context, name: []const u8, label: []const u8) bool {
    return tapMatch(ctx, name, .{ .x = 0, .y = 0, .w = 1280, .h = 720 }, label);
}

fn switchToEquipTab(ctx: *context.Context) bool {
    if (!smallIconsVisible(ctx)) return false;
    var tries: usize = 0;
    while (tries < 12 and !ctx.isCancelled()) : (tries += 1) {
        tapRect(ctx, equip_tab, "切换礼装仓库");
        _ = ctx.sleepMs(1200);
        if (!refreshOk(ctx)) return false;
        if (hsvOrangeRatio(ctx, equip_tab_roi) >= 0.35 and smallIconsVisible(ctx)) return true;
    }
    ctx.log("error", "未能切换到礼装仓库页，停机保留现场");
    return false;
}

/// MaaFgo `个人库存-礼装筛选四五星` / `个人库存-礼装筛选仅羁绊`。
fn prepareEquipList(ctx: *context.Context, bond: bool) bool {
    if (!smallIconsVisible(ctx)) {
        ctx.log("error", "当前不是小图标灵基一览礼装页，停机");
        return false;
    }
    const all_ready = ctx.match("inventory/filter_all", filter_all_roi, th_template).found or
        ctx.match("inventory/filter_all_inventory", filter_all_roi, th_template).found or
        hasAnyText(ctx, filter_all_roi, &.{ "ALL", "all", "全部" });
    if (!all_ready) {
        if (!filterPanelVisible(ctx)) {
            tapRect(ctx, filter_toggle, "打开礼装筛选面板");
            _ = ctx.sleepMs(1200);
        }
        if (!filterPanelVisible(ctx)) return false;
        tapRect(ctx, filter_panel_top, "筛选面板回顶");
        _ = ctx.sleepMs(500);
        if (!tapTemplateFull(ctx, "inventory/filter_reset", "礼装筛选重置")) return false;
        _ = ctx.sleepMs(500);
        if (!tapTemplateFull(ctx, "inventory/filter_confirm", "筛选决定(重置)")) return false;
        _ = ctx.sleepMs(1000);

        tapRect(ctx, filter_toggle, "再次打开礼装筛选面板");
        _ = ctx.sleepMs(1200);
        tapRect(ctx, filter_panel_top, "筛选面板回顶");
        _ = ctx.sleepMs(500);
        if (bond) {
            // 羁绊短列表：内容区连续下滑 20 次把勾选项滚出来（x=600，面板外无效）。
            for (0..20) |_| {
                const s = vision.toNormalized(600, 540);
                const e = vision.toNormalized(600, 210);
                ctx.swipe(s.x, s.y, e.x, e.y, 400) catch {};
                _ = ctx.sleepMs(250);
            }
            if (!refreshOk(ctx)) return false;
            const hit = ctx.match("inventory/equip_bond_checkbox", equip_bond_roi, th_template);
            if (!hit.found) {
                ctx.log("error", "未识别到羁绊效果勾选项，停机保留现场");
                return false;
            }
            // MaaFgo target_offset [1,7,-131,-14]：命中框中心左移约 65px 落在复选框。
            const p = vision.toNormalized(@as(i32, hit.x) - 65, hit.y);
            ctx.tap(p.x, p.y) catch return false;
            _ = ctx.sleepMs(500);
        } else {
            if (!tapTemplateFull(ctx, "giftbox/5星未选中", "筛选五星礼装")) return false;
            _ = ctx.sleepMs(400);
            if (!tapTemplateFull(ctx, "giftbox/4星未选中", "筛选四星礼装")) return false;
            _ = ctx.sleepMs(400);
        }
        if (!tapTemplateFull(ctx, "inventory/filter_confirm", "筛选决定(礼装)")) return false;
        _ = ctx.sleepMs(1000);

        for (0..5) |_| {
            if (!refreshOk(ctx)) return false;
            const now_all = ctx.match("inventory/filter_all", filter_all_roi, th_template).found or
                ctx.match("inventory/filter_all_inventory", filter_all_roi, th_template).found or
                hasAnyText(ctx, filter_all_roi, &.{ "ALL", "all", "全部" });
            if (now_all) break;
            tapRect(ctx, activity_filter_chip, "移除活动筛选");
            _ = ctx.sleepMs(1000);
        }
    }
    if (!refreshOk(ctx) or !smallIconsVisible(ctx)) return false;
    tapRect(ctx, list_reset_btn, "礼装列表复位顶部");
    _ = ctx.sleepMs(1200);
    return true;
}

fn equipOutputPath(alloc: std.mem.Allocator, path: []const u8) ![]u8 {
    const stem = if (std.mem.endsWith(u8, path, ".json")) path[0 .. path.len - 5] else path;
    return std.fmt.allocPrint(alloc, "{s}_equips.json", .{stem});
}

fn writeEquipOutput(ctx: *context.Context, path: []const u8, observed: *const std.StringHashMap(EquipObserved), pages: i64, complete: bool) bool {
    const alloc = ctx.deps.allocator;
    const io = ctx.deps.io;
    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    var entries: std.ArrayList(*const EquipObserved) = .empty;
    defer entries.deinit(alloc);
    var it = observed.valueIterator();
    while (it.next()) |v| entries.append(alloc, v) catch return false;
    std.mem.sort(*const EquipObserved, entries.items, {}, struct {
        fn lessThan(_: void, a: *const EquipObserved, b: *const EquipObserved) bool {
            if (a.collection_no != b.collection_no) return a.collection_no < b.collection_no;
            return std.mem.order(u8, a.id, b.id) == .lt;
        }
    }.lessThan);

    w.writeAll("{\n  \"schema_version\": 1,\n  \"kind\": \"equips\",\n  \"source\": \"scan\",\n") catch return false;
    const secs = std.Io.Timestamp.now(io, .real).toSeconds();
    w.print("  \"generated_at_epoch\": {d},\n  \"scan_complete\": {s},\n  \"pages\": {d},\n", .{
        secs,
        if (complete) "true" else "false",
        pages,
    }) catch return false;
    w.print("  \"catalog_count\": {d},\n  \"count\": {d},\n  \"equips\": [", .{ equip_catalog.len, entries.items.len }) catch return false;
    for (entries.items, 0..) |o, i| {
        if (i > 0) w.writeAll(",") catch return false;
        w.writeAll("\n    {\"id\":\"") catch return false;
        api.writeJsonStringContent(w, o.id) catch return false;
        w.print("\",\"collection_no\":{d},\"name\":\"", .{o.collection_no}) catch return false;
        api.writeJsonStringContent(w, o.name) catch return false;
        w.print("\",\"rarity\":{d},\"filter_tag\":\"", .{o.rarity}) catch return false;
        api.writeJsonStringContent(w, o.filter_tag) catch return false;
        w.writeAll("\",\"limit_break\":null,\"limit_break_known\":false,\"matched_template\":\"") catch return false;
        api.writeJsonStringContent(w, o.template) catch return false;
        w.print("\",\"match_score\":{d:.4}}}", .{o.score}) catch return false;
    }
    w.writeAll("\n  ]\n}\n") catch return false;
    const bytes = aw.toOwnedSlice() catch return false;
    defer alloc.free(bytes);
    const tmp = std.fmt.allocPrint(alloc, "{s}.tmp", .{path}) catch return false;
    defer alloc.free(tmp);
    if (std.mem.lastIndexOfScalar(u8, path, '/')) |slash| {
        std.Io.Dir.cwd().createDirPath(io, path[0..slash]) catch {};
    }
    var f = std.Io.Dir.cwd().createFile(io, tmp, .{}) catch return false;
    f.writeStreamingAll(io, bytes) catch {
        f.close(io);
        return false;
    };
    f.close(io);
    const cwd = std.Io.Dir.cwd();
    cwd.rename(tmp, cwd, path, io) catch return false;
    ctx.logf("info", "礼装库已保存: {s}（{d} 件，{d} 页）", .{ path, entries.items.len, pages });
    return true;
}

fn scanEquips(ctx: *context.Context, db: *const EquipDb, anchor: *const Anchor, opts: task_farm.FarmOptions, progress: task_farm.Progress, bond: bool) bool {
    const alloc = ctx.deps.allocator;
    var observed: std.StringHashMap(EquipObserved) = .init(alloc);
    defer observed.deinit();
    const max_pages: i64 = @max(1, opts.inventory_max_pages);
    const servant_path = if (opts.output.len > 0) opts.output else "servant_inventory.json";
    const path = equipOutputPath(alloc, servant_path) catch return false;
    defer alloc.free(path);
    var pages: i64 = 0;
    var bottom_streak: usize = 0;
    var content_streak: usize = 0;
    var prev_sig: ?Signature = null;
    var complete = false;
    ctx.logf("info", "开始礼装库扫描：模式 {s}，上限 {d} 页，输出 {s}", .{ if (bond) "仅羁绊" else "全部四五星", max_pages, path });

    while (pages < max_pages and !ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        if (!smallIconsVisible(ctx)) {
            ctx.log("warn", "礼装页小图标布局丢失，按返回键恢复");
            ctx.key(111) catch {};
            _ = ctx.sleepMs(1500);
            if (!refreshOk(ctx) or !smallIconsVisible(ctx)) return false;
        }
        const origins = (rowOrigins(ctx, alloc, anchor) catch return false) orelse {
            _ = ctx.sleepMs(800);
            continue;
        };
        defer alloc.free(origins);
        var hits = equipStableHits(ctx, db, origins, alloc, anchor) catch return false;
        var it = hits.valueIterator();
        while (it.next()) |hit| {
            if (observed.get(hit.id)) |old| {
                if (hit.score > old.score) observed.put(hit.id, hit.*) catch {};
            } else {
                observed.put(hit.id, hit.*) catch {};
            }
        }
        hits.deinit();
        pages += 1;
        progress.set(progress.ptr, "逐页扫描礼装", pages);
        if (pages == 1 and observed.count() == 0) {
            ctx.log("error", "首屏未识别出任何礼装，请确认已进入灵基一览礼装页");
            return false;
        }

        const bottom = scrollThumbBottom(ctx, alloc) catch null;
        var diff: f64 = 1;
        if (prev_sig) |*sig| {
            if (pageSignature(ctx, alloc) catch null) |s| diff = Signature.diffMean(sig, &s);
        }
        if (bottom != null and bottom.? >= 705) bottom_streak += 1 else bottom_streak = 0;
        if (diff <= 0.012) content_streak += 1 else content_streak = 0;
        if (bottom_streak >= 3 and content_streak >= 3) {
            complete = true;
            break;
        }
        // 羁绊短列表：无滚动条且内容连续 3 轮静止即到底。
        if (bond and bottom == null and content_streak >= 3) {
            complete = true;
            break;
        }
        const s = vision.toNormalized(1204, equip_swipe_top);
        const e = vision.toNormalized(1204, equip_swipe_bottom);
        ctx.swipe(s.x, s.y, e.x, e.y, 400) catch {};
        _ = ctx.sleepMs(900);
        prev_sig = pageSignature(ctx, alloc) catch null;
    }
    if (!complete) ctx.log("warn", "礼装扫描未在页数上限内确认到底，输出标记为未完成");
    progress.set(progress.ptr, "已停止", pages);
    return writeEquipOutput(ctx, path, &observed, pages, complete);
}

fn writeOutput(ctx: *context.Context, path: []const u8, observed: *const std.StringHashMap(Observed), pages: i64, complete: bool) bool {
    const alloc = ctx.deps.allocator;
    const io = ctx.deps.io;
    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;

    var entries: std.ArrayList(*const Observed) = .empty;
    defer entries.deinit(alloc);
    var it = observed.valueIterator();
    while (it.next()) |v| entries.append(alloc, v) catch return false;
    std.mem.sort(*const Observed, entries.items, {}, struct {
        fn lessThan(_: void, a: *const Observed, b: *const Observed) bool {
            return a.collection_no < b.collection_no;
        }
    }.lessThan);

    w.writeAll("{\n  \"schema_version\": 1,\n  \"kind\": \"servants\",\n  \"source\": \"scan\",\n") catch return false;
    const secs = std.Io.Timestamp.now(io, .real).toSeconds();
    w.print("  \"generated_at_epoch\": {d},\n  \"scan_complete\": {s},\n  \"pages\": {d},\n", .{
        secs,
        if (complete) "true" else "false",
        pages,
    }) catch return false;
    w.print("  \"catalog_count\": {d},\n  \"count\": {d},\n  \"servants\": [", .{ ctx_catalog.len, entries.items.len }) catch return false;
    for (entries.items, 0..) |o, i| {
        if (i > 0) w.writeAll(",") catch return false;
        w.writeAll("\n    {\"id\":\"") catch return false;
        api.writeJsonStringContent(w, o.id) catch return false;
        w.print("\",\"collection_no\":{d},\"name\":\"", .{o.collection_no}) catch return false;
        api.writeJsonStringContent(w, o.name) catch return false;
        w.writeAll("\",\"class\":\"") catch return false;
        api.writeJsonStringContent(w, o.class) catch return false;
        w.print("\",\"rarity\":{d},\"matched_template\":\"", .{o.rarity}) catch return false;
        api.writeJsonStringContent(w, o.template) catch return false;
        w.print("\",\"match_score\":{d:.4}}}", .{o.score}) catch return false;
    }
    w.writeAll("\n  ]\n}\n") catch return false;
    const bytes = aw.toOwnedSlice() catch return false;
    defer alloc.free(bytes);

    const tmp = std.fmt.allocPrint(alloc, "{s}.tmp", .{path}) catch return false;
    defer alloc.free(tmp);
    if (std.mem.lastIndexOfScalar(u8, path, '/')) |slash| {
        const dir = path[0..slash];
        std.Io.Dir.cwd().createDirPath(io, dir) catch {};
    }
    var f = std.Io.Dir.cwd().createFile(io, tmp, .{}) catch |err| {
        ctx.logf("error", "库存文件写入失败 {s}: {s}", .{ path, @errorName(err) });
        return false;
    };
    f.writeStreamingAll(io, bytes) catch |err| {
        f.close(io);
        ctx.logf("error", "库存文件写入失败 {s}: {s}", .{ path, @errorName(err) });
        return false;
    };
    f.close(io);
    const cwd = std.Io.Dir.cwd();
    cwd.rename(tmp, cwd, path, io) catch |err| {
        ctx.logf("error", "库存文件替换失败 {s}: {s}", .{ path, @errorName(err) });
        return false;
    };
    ctx.logf("info", "从者库已保存: {s}（{d} 个从者，{d} 页）", .{ path, entries.items.len, pages });
    return true;
}

// ---------------------------------------------------------------- 主入口
fn scanServants(ctx: *context.Context, db: *const Db, anchor: *const Anchor, opts: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    const alloc = ctx.deps.allocator;
    var observed: std.StringHashMap(Observed) = .init(alloc);
    defer observed.deinit();
    const max_pages: i64 = @max(1, opts.inventory_max_pages);
    const path = if (opts.output.len > 0) opts.output else "servant_inventory.json";
    var pages: i64 = 0;
    var bottom_streak: usize = 0;
    var content_streak: usize = 0;
    var prev_sig: ?Signature = null;
    var complete = false;
    ctx.logf("info", "开始从者库扫描：上限 {d} 页，输出 {s}", .{ max_pages, path });

    while (pages < max_pages and !ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        if (!smallIconsVisible(ctx)) {
            ctx.log("warn", "小图标布局丢失，按返回键尝试恢复");
            ctx.key(111) catch {};
            _ = ctx.sleepMs(1500);
            if (!refreshOk(ctx) or !smallIconsVisible(ctx)) {
                ctx.log("error", "布局恢复失败，停机保留旧库存文件");
                return false;
            }
        }
        const origins = rowOrigins(ctx, alloc, anchor) catch |err| {
            ctx.logf("error", "行相位识别失败: {s}", .{@errorName(err)});
            return false;
        } orelse {
            ctx.log("warn", "未识别到星级网格相位，等待画面稳定后重试");
            _ = ctx.sleepMs(800);
            continue;
        };
        defer alloc.free(origins);

        var hits = stableHits(ctx, db, origins, alloc, anchor) catch |err| {
            ctx.logf("error", "头像识别失败: {s}", .{@errorName(err)});
            return false;
        };
        var it = hits.valueIterator();
        while (it.next()) |hit| {
            if (observed.get(hit.id)) |old| {
                if (hit.score > old.score) observed.put(hit.id, hit.*) catch {};
            } else {
                observed.put(hit.id, hit.*) catch {};
            }
        }
        hits.deinit();
        pages += 1;
        progress.set(progress.ptr, "逐页扫描从者", pages);

        if (pages == 1 and observed.count() == 0) {
            ctx.log("error", "首屏未识别出任何从者，请确认已进入灵基一览从者页");
            return false;
        }

        const bottom = scrollThumbBottom(ctx, alloc) catch null;
        var diff: f64 = 1;
        if (prev_sig) |*sig| {
            const now = pageSignature(ctx, alloc) catch null;
            if (now) |s| diff = Signature.diffMean(sig, &s);
        }
        if (bottom != null and bottom.? >= 705) {
            bottom_streak += 1;
        } else {
            bottom_streak = 0;
        }
        if (diff <= 0.012) content_streak += 1 else content_streak = 0;
        if (bottom_streak >= 3 and content_streak >= 3) {
            complete = true;
            break;
        }
        const s = vision.toNormalized(1204, 560);
        const e = vision.toNormalized(1204, 310);
        ctx.swipe(s.x, s.y, e.x, e.y, 1000) catch {};
        _ = ctx.sleepMs(1200);
        prev_sig = pageSignature(ctx, alloc) catch null;
    }

    if (!complete) {
        ctx.log("warn", "未在页数上限内确认到达列表底部，输出标记为未完成（旧文件仍会被替换）");
    }
    progress.set(progress.ptr, "已停止", pages);
    return writeOutput(ctx, path, &observed, pages, complete);
}

pub fn run(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    const alloc = ctx.deps.allocator;
    const scope = opts.inventory_scope;
    const do_servants = scope.len == 0 or std.mem.eql(u8, scope, "servants") or std.mem.eql(u8, scope, "both");
    const do_equips = std.mem.eql(u8, scope, "equips") or std.mem.eql(u8, scope, "both");
    if (!do_servants and !do_equips) {
        ctx.log("error", "构建范围必须是 servants / equips / both");
        return false;
    }

    var servant_rows: []tables.ServantListRow = &.{};
    defer if (servant_rows.len > 0) alloc.free(servant_rows);
    var db: ?Db = null;
    defer if (db) |*d| d.deinit();
    if (do_servants) {
        servant_rows = tables.loadServantList(alloc) catch {
            ctx.log("error", "从者图鉴表加载失败，停机");
            return false;
        };
        ctx_catalog = servant_rows;
        db = initDb(ctx, servant_rows) catch |err| {
            ctx.logf("error", "头像特征库构建失败（{s}）：请确认 -templates-fallback 指向已登记的 servant_face 模板", .{@errorName(err)});
            return false;
        };
    }
    defer ctx_catalog = &.{};

    var equip_rows: []tables.EquipListRow = &.{};
    defer if (equip_rows.len > 0) alloc.free(equip_rows);
    var equip_db: ?EquipDb = null;
    defer if (equip_db) |*d| d.deinit();
    if (do_equips) {
        equip_rows = tables.loadEquipList(alloc) catch {
            ctx.log("error", "礼装图鉴表加载失败，停机");
            return false;
        };
        equip_catalog = equip_rows;
        equip_db = initEquipDb(ctx, equip_rows) catch |err| {
            ctx.logf("error", "礼装特征库构建失败（{s}）：请确认 -templates-fallback 指向 EquipFaces/list 模板", .{@errorName(err)});
            return false;
        };
    }
    defer equip_catalog = &.{};

    var detect = detect_mod.Detect.init(ctx);
    defer detect.deinit();
    if (!refreshOk(ctx)) return false;
    if (!smallIconsVisible(ctx)) {
        if (!enterInventory(ctx, &detect)) return false;
    }
    var anchor = loadAnchor(ctx) catch |err| {
        ctx.logf("error", "星级锚点加载失败: {s}", .{@errorName(err)});
        return false;
    };
    defer anchor.deinit(alloc);

    var ok = true;
    if (do_servants) {
        if (!prepareList(ctx)) return false;
        ok = scanServants(ctx, &db.?, &anchor, opts, progress);
    }
    if (ok and do_equips) {
        const bond = std.mem.eql(u8, opts.inventory_equip_filter, "bond");
        if (!switchToEquipTab(ctx)) return false;
        if (!prepareEquipList(ctx, bond)) return false;
        ok = scanEquips(ctx, &equip_db.?, &anchor, opts, progress, bond);
    }

    // 收尾：按 MaaFgo `_restore_ui` 两次返回键关闭灵基一览与编成菜单。
    ctx.key(111) catch {};
    _ = ctx.sleepMs(1000);
    ctx.key(111) catch {};
    _ = ctx.sleepMs(1000);
    progress.set(progress.ptr, "已停止", 0);
    return ok;
}

test "inventory-scan 选项默认值" {
    const opts = task_farm.FarmOptions{};
    try std.testing.expect(@as(i64, opts.inventory_max_pages) >= 1);
}
