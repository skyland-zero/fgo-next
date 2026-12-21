//! 从者选择列表头像匹配引擎（2026-12-19 统一方案）：
//!
//! 目标（解决旧版 6 列/128px 固定几何只在 3x3 密排档生效的问题）：
//!   - 统一按最密 4x4 档（7 列、格约 113x116、列距 133.4、行距 142.5）定位；
//!   - 行相位由列表行间空白（水平梯度低能量带）+ 卡片上边框竖向梯度峰自动检测，
//!     不再 y 以 2px 暴力滑扫；列位置由列间空白对比度自动微调；
//!   - 主特征仍为眼部横带 48x38 彩色余弦（对几像素偏移极敏感，命中后做 dx/dy/scale
//!     局部对齐精化）；仅对主排名第一的模板在边界分（0.84~阈值）时用窄带/上带子区域
//!     救助（避开顶部等级/新！/锁标叠字），不改变其它模板排名；
//!   - 眼带亮度梯度门控拒绝空背景/半透明空列（实测真实卡片 >=4.7、空背景 <=2.5）；
//!   - 全图鉴 identify 用全局粗特征库（16x12 RGB，约 2.2MB 惰性构建一次）粗筛 top-K，
//!     只对 top-K 解码模板精算，避免每次调用解码近 2000 张 PNG。
//!
//! 所有函数只读，不做任何点击。

const std = @import("std");
const context = @import("fgo_next").context;
const vision = @import("fgo_next").vision;
const sf = @import("servant_face.zig");
const tables = @import("tables.zig");
const feature_pack = @import("feature_pack.zig");
const templates_mod = @import("fgo_next").templates;

const Ctx = context.Context;
pub const Allocator = std.mem.Allocator;
const Rect = vision.Rect;

pub const CellRect = struct {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
};

pub const base_region: sf.FaceRegion = sf.maafgo_eye_region;
pub const narrow_region: sf.FaceRegion = .{
    .x0 = 44.0 / 128.0,
    .y0 = 26.0 / 128.0,
    .x1 = 98.0 / 128.0,
    .y1 = 46.0 / 128.0,
};
pub const upper_region: sf.FaceRegion = .{
    .x0 = 38.0 / 128.0,
    .y0 = 22.0 / 128.0,
    .x1 = 104.0 / 128.0,
    .y1 = 42.0 / 128.0,
};
pub const fine_region_count: usize = 3;
pub const fine_regions = [fine_region_count]sf.FaceRegion{ base_region, narrow_region, upper_region };

pub const coarse_w: usize = 16;
pub const coarse_h: usize = 12;
pub const coarse_len: usize = coarse_w * coarse_h * 3;

pub const default_threshold: f32 = 0.88;
pub const default_margin: f32 = 0.12;
/// 主眼带分数低于阈值但仍有较高基础分的边界样本（顶部等级/新！/锁标擦边）用子区域复核。
pub const rescue_min_score: f32 = 0.80;
pub const rescue_alt_threshold: f32 = 0.90;
/// 眼带平均亮度梯度下限（1280x720 实测真实卡片 >=4.7、空背景 <=2.5）。
pub const min_eye_gradient: f32 = 3.0;

// ---------------------------------------------------------------------------
// 特征提取
// ---------------------------------------------------------------------------

inline fn pixelLum(img: *const vision.RgbaImage, x: usize, y: usize) f32 {
    const w: usize = @intCast(img.width);
    const o = (y * w + x) * 4;
    return (@as(f32, @floatFromInt(img.pix[o])) + @as(f32, @floatFromInt(img.pix[o + 1])) +
        @as(f32, @floatFromInt(img.pix[o + 2]))) / 3.0;
}

pub fn fillCellRegionFeature(img: *const vision.RgbaImage, cell: CellRect, region: sf.FaceRegion, out: []f32) bool {
    const rx = cell.x + cell.w * @as(f64, region.x0);
    const ry = cell.y + cell.h * @as(f64, region.y0);
    const rw = cell.w * (@as(f64, region.x1) - @as(f64, region.x0));
    const rh = cell.h * (@as(f64, region.y1) - @as(f64, region.y0));
    return sf.fillColorFeatureRect(img, rx, ry, rw, rh, out);
}

pub fn fillCellCoarseFeature(img: *const vision.RgbaImage, cell: CellRect, out: []f32) bool {
    const rx = cell.x + cell.w * @as(f64, base_region.x0);
    const ry = cell.y + cell.h * @as(f64, base_region.y0);
    const rw = cell.w * (@as(f64, base_region.x1) - @as(f64, base_region.x0));
    const rh = cell.h * (@as(f64, base_region.y1) - @as(f64, base_region.y0));
    return sf.fillNormalizedRgbFeatureRect(coarse_w, coarse_h, img, rx, ry, rw, rh, out);
}

fn fillTemplateRegionFeature(img: *const vision.RgbaImage, region: sf.FaceRegion, out: []f32) bool {
    const iw: f64 = @floatFromInt(img.width);
    const ih: f64 = @floatFromInt(img.height);
    return sf.fillNormalizedRgbFeatureRect(
        sf.color_feature_w,
        sf.color_feature_h,
        img,
        iw * @as(f64, region.x0),
        ih * @as(f64, region.y0),
        iw * (@as(f64, region.x1) - @as(f64, region.x0)),
        ih * (@as(f64, region.y1) - @as(f64, region.y0)),
        out,
    );
}

fn fillTemplateCoarseFeature(img: *const vision.RgbaImage, out: []f32) bool {
    const iw: f64 = @floatFromInt(img.width);
    const ih: f64 = @floatFromInt(img.height);
    return sf.fillNormalizedRgbFeatureRect(
        coarse_w,
        coarse_h,
        img,
        iw * @as(f64, base_region.x0),
        ih * @as(f64, base_region.y0),
        iw * (@as(f64, base_region.x1) - @as(f64, base_region.x0)),
        ih * (@as(f64, base_region.y1) - @as(f64, base_region.y0)),
        out,
    );
}

/// 眼带亮度梯度（平均每像素 |gx|+|gy| / 2）：区分真实卡片与空背景。
pub fn eyeBandGradient(img: *const vision.RgbaImage, cell: CellRect) f32 {
    if (img.width < 4 or img.height < 4) return 0;
    const rx = cell.x + cell.w * @as(f64, base_region.x0);
    const ry = cell.y + cell.h * @as(f64, base_region.y0);
    const rw = cell.w * (@as(f64, base_region.x1) - @as(f64, base_region.x0));
    const rh = cell.h * (@as(f64, base_region.y1) - @as(f64, base_region.y0));
    const max_x: i32 = @as(i32, @intCast(img.width)) - 2;
    const max_y: i32 = @as(i32, @intCast(img.height)) - 2;
    const x0: i32 = @intFromFloat(@floor(rx));
    const y0: i32 = @intFromFloat(@floor(ry));
    const x1: i32 = @intFromFloat(@ceil(rx + rw));
    const y1: i32 = @intFromFloat(@ceil(ry + rh));
    const cx0 = @max(@as(i32, 1), x0);
    const cy0 = @max(@as(i32, 1), y0);
    const cx1 = @min(max_x, x1);
    const cy1 = @min(max_y, y1);
    if (cx1 <= cx0 or cy1 <= cy0) return 0;
    var acc: f32 = 0;
    var n: usize = 0;
    var y: i32 = cy0;
    while (y < cy1) : (y += 1) {
        var x: i32 = cx0;
        while (x < cx1) : (x += 1) {
            const ux: usize = @intCast(x);
            const uy: usize = @intCast(y);
            const gx = @abs(pixelLum(img, ux + 1, uy) - pixelLum(img, ux - 1, uy));
            const gy = @abs(pixelLum(img, ux, uy + 1) - pixelLum(img, ux, uy - 1));
            acc += gx + gy;
            n += 1;
        }
    }
    if (n == 0) return 0;
    return acc / (@as(f32, @floatFromInt(n)) * 2.0);
}

// ---------------------------------------------------------------------------
// 模板特征加载
// ---------------------------------------------------------------------------

pub const RegionVector = struct {
    valid: [fine_region_count]bool = .{ false, false, false },
    vec: [fine_region_count][]f32 = .{ &.{}, &.{}, &.{} },
};

pub fn deinitRegionVector(alloc: Allocator, rv: *RegionVector) void {
    for (0..fine_region_count) |i| {
        if (rv.vec[i].len > 0) alloc.free(rv.vec[i]);
        rv.vec[i] = &.{};
        rv.valid[i] = false;
    }
}

pub const TemplateStem = struct {
    valid: bool = false,
    coarse: [coarse_len]f32 = undefined,
    regions: RegionVector = .{},
};

fn fillEyeStripRegionFeature(img: *const vision.RgbaImage, region: sf.FaceRegion, out: []f32) bool {
    const r = feature_pack.eyeStripRect(region.x0, region.y0, region.x1, region.y1);
    return sf.fillNormalizedRgbFeatureRect(sf.color_feature_w, sf.color_feature_h, img, r.rx, r.ry, r.rw, r.rh, out);
}

pub fn loadTemplateStemWithLoader(ctx: *const Ctx, alloc: Allocator, loader: *templates_mod.TemplateStore.BatchLoader, name: []const u8) TemplateStem {
    var out = TemplateStem{};
    if (ctx.deps.templates) |store| {
        if (feature_pack.stripServantFacePrefix(name)) |raw_stem| {
            const stem = feature_pack.normalizeStem(raw_stem);
            if (feature_pack.lookupInto(ctx.deps.io, store.dir, .servant_face_coarse, stem, out.coarse[0..])) {
                if (feature_pack.loadEyeStrip(alloc, ctx.deps.io, store.dir, stem)) |strip0| {
                    var strip = strip0;
                    defer strip.deinit();
                    for (0..fine_region_count) |ri| {
                        const v = alloc.alloc(f32, sf.color_feature_len) catch continue;
                        if (fillEyeStripRegionFeature(&strip.img, fine_regions[ri], v)) {
                            out.regions.vec[ri] = v;
                            out.regions.valid[ri] = true;
                        } else {
                            alloc.free(v);
                        }
                    }
                    if (out.regions.valid[0]) {
                        out.valid = true;
                        return out;
                    }
                    deinitRegionVector(alloc, &out.regions);
                }
            }
        }
    }
    var img = loader.loadImageAlloc(alloc, name) catch return out;
    defer img.deinit(alloc);
    if (!fillTemplateCoarseFeature(&img, out.coarse[0..])) return out;
    for (0..fine_region_count) |ri| {
        const v = alloc.alloc(f32, sf.color_feature_len) catch continue;
        if (fillTemplateRegionFeature(&img, fine_regions[ri], v)) {
            out.regions.vec[ri] = v;
            out.regions.valid[ri] = true;
        } else {
            alloc.free(v);
        }
    }
    out.valid = out.regions.valid[0];
    if (!out.valid) {
        deinitRegionVector(alloc, &out.regions);
        return .{};
    }
    return out;
}

pub fn loadTemplateStem(ctx: *const Ctx, alloc: Allocator, name: []const u8) TemplateStem {
    const store = ctx.deps.templates orelse return .{};
    var loader = templates_mod.TemplateStore.BatchLoader.init(store);
    defer loader.deinit();
    return loadTemplateStemWithLoader(ctx, alloc, &loader, name);
}

var empty_stems_buf: [0]TemplateStem = .{};

pub fn loadTemplateStems(ctx: *const Ctx, alloc: Allocator, names: []const []const u8) []TemplateStem {
    if (names.len == 0) return empty_stems_buf[0..];
    const store = ctx.deps.templates orelse return empty_stems_buf[0..];
    var loader = templates_mod.TemplateStore.BatchLoader.init(store);
    defer loader.deinit();
    const stems = alloc.alloc(TemplateStem, names.len) catch return empty_stems_buf[0..];
    var any = false;
    for (names, 0..) |nm, i| {
        stems[i] = loadTemplateStemWithLoader(ctx, alloc, &loader, nm);
        if (stems[i].valid) any = true;
    }
    if (!any) {
        alloc.free(stems);
        return empty_stems_buf[0..];
    }
    return stems;
}

pub fn deinitTemplateStems(alloc: Allocator, stems: []TemplateStem) void {
    if (stems.len == 0) return;
    for (stems) |*s| {
        if (s.valid) deinitRegionVector(alloc, &s.regions);
    }
    alloc.free(stems);
}

// ---------------------------------------------------------------------------
// 网格布局 + 行相位/列位置自动拟合
// ---------------------------------------------------------------------------

pub const GridLayout = struct {
    cols: usize,
    x0: f64,
    pitch_x: f64,
    cell_w: f64,
    cell_h: f64,
    y_min: f32 = 125.0,
    y_max: f32 = 676.0,
    pitch_y: f32 = 142.5,
    /// 固定网格模式的首行格原点 y（>0 时配合 LocateOptions.fixed_grid 跳过行/列自动检测，
    /// 避免选中高亮边框/序号导致行检测相位偏移）。
    row0: f32 = 0.0,
};

/// 技能强化/从者强化/追加技能从者选择列表（最密 4x4 档，图4 实测 2026-12-19）：
/// 7 列，格 113x116，x0≈75，列距 133.4，行距 142.5（起点随滚动位置由行检测得出）。
pub const enhance_finest = GridLayout{
    .cols = 7,
    .x0 = 75.0,
    .pitch_x = 133.4,
    .cell_w = 113.0,
    .cell_h = 116.0,
    .y_min = 125.0,
    .y_max = 676.0,
    .pitch_y = 142.5,
};

/// 编队/羁绊补全从者选择列表（全宽最密 4x4 档）：8 列，列距 140；格尺寸按最密档统一
/// 113x116（精化阶段支持 ±16% 缩放自适应旧标定的 128 格差异）。
pub const formation_finest = GridLayout{
    .cols = 8,
    .x0 = 100.0,
    .pitch_x = 140.0,
    .cell_w = 113.0,
    .cell_h = 116.0,
    .y_min = 125.0,
    .y_max = 676.0,
    .pitch_y = 149.0,
};

/// 宝具强化 从者/素材选择列表（最密档 7 列，2026-12-21 实拍校准）：格 113x116，列距 133.4，行距 142.5，首行原点 192。
pub const np_finest = GridLayout{
    .cols = 7,
    .x0 = 75.0,
    .pitch_x = 133.4,
    .cell_w = 113.0,
    .cell_h = 116.0,
    .y_min = 180.0,
    .y_max = 690.0,
    .pitch_y = 142.5,
    .row0 = 192.0,
};

/// 宝具强化 从者/素材选择列表（大图档，保留兼容）：5 列，头像格 158x158，列距 192，行距 200。
pub const np_select = GridLayout{
    .cols = 5,
    .x0 = 78.0,
    .pitch_x = 192.0,
    .cell_w = 158.0,
    .cell_h = 158.0,
    .y_min = 180.0,
    .y_max = 690.0,
    .pitch_y = 200.0,
    .row0 = 200.0,
};

/// 灵基变还 从者选择列表（2026-12-21 实拍校准）：7 列，头像格 117x120，列距 133，行距 143，顶部首行原点 184。
pub const burn_select = GridLayout{
    .cols = 7,
    .x0 = 78.0,
    .pitch_x = 133.0,
    .cell_w = 117.0,
    .cell_h = 120.0,
    .y_min = 170.0,
    .y_max = 690.0,
    .pitch_y = 143.0,
    .row0 = 184.0,
};

pub const RowScan = struct {
    rows: [8]f64 = undefined,
    count: usize = 0,
};

fn computeRowHorizontalEdge(img: *const vision.RgbaImage, x_lo: usize, x_hi: usize, y: usize) f32 {
    if (y == 0 or y + 1 >= @as(usize, img.height)) return 0;
    var acc: f32 = 0;
    var n: usize = 0;
    var x: usize = x_lo;
    while (x < x_hi) : (x += 1) {
        acc += @abs(pixelLum(img, x + 1, y) - pixelLum(img, x - 1, y));
        n += 1;
    }
    if (n == 0) return 0;
    return acc / @as(f32, @floatFromInt(n));
}

fn computeRowVerticalEdge(img: *const vision.RgbaImage, x_lo: usize, x_hi: usize, y: usize) f32 {
    if (y < 2 or y + 2 >= @as(usize, img.height)) return 0;
    var acc: f32 = 0;
    var n: usize = 0;
    var x: usize = x_lo;
    while (x < x_hi) : (x += 1) {
        acc += @abs(pixelLum(img, x, y + 2) - pixelLum(img, x, y - 2));
        n += 1;
    }
    if (n == 0) return 0;
    return acc / @as(f32, @floatFromInt(n));
}

/// 检测列表行原点：行间空白带（水平梯度低能量）→ 带后卡片上边框（竖向梯度峰）。
/// 得到至少一行后按行距中位数向上下外推，覆盖被标题/底部裁切的半行。
pub fn detectRows(img: *const vision.RgbaImage, layout: GridLayout) RowScan {
    var out = RowScan{};
    const w: usize = @intCast(img.width);
    const h: usize = @min(@as(usize, @intCast(img.height)), 720);
    if (h < 32 or w < 32 or layout.cols == 0) return out;
    const x_lo_f = layout.x0 + layout.cell_w * 0.08;
    const x_hi_f = layout.x0 + layout.pitch_x * @as(f64, @floatFromInt(layout.cols - 1)) + layout.cell_w * 0.92;
    const x_lo_i: i32 = @intFromFloat(@floor(x_lo_f));
    const x_hi_i: i32 = @intFromFloat(@ceil(x_hi_f));
    const x_lo: usize = @intCast(@max(@as(i32, 2), x_lo_i));
    const x_hi: usize = @intCast(@min(@as(i32, @intCast(w - 2)), x_hi_i));
    if (x_hi <= x_lo + 8) return out;

    var raw: [720]f32 = undefined;
    var max_e: f32 = 0;
    for (0..h) |y| {
        const e: f32 = if (y >= 1 and y + 1 < h) computeRowHorizontalEdge(img, x_lo, x_hi, y) else 0;
        raw[y] = e;
        if (e > max_e) max_e = e;
    }
    var sm: [720]f32 = undefined;
    for (0..h) |y| {
        var s: f32 = 0;
        var n: f32 = 0;
        var d: i32 = -5;
        while (d <= 5) : (d += 1) {
            const yy: i32 = @as(i32, @intCast(y)) + d;
            if (yy >= 0 and yy < @as(i32, @intCast(h))) {
                s += raw[@intCast(yy)];
                n += 1;
            }
        }
        sm[y] = s / n;
    }
    const thr = @max(@as(f32, 5.0), max_e * 0.14);
    var rows: [8]f64 = undefined;
    var rc: usize = 0;
    const y_begin: usize = @min(h - 1, 100);
    const y_end: usize = @min(h, 700);
    var y: usize = y_begin;
    while (y < y_end and rc < rows.len) {
        if (sm[y] >= thr) {
            y += 1;
            continue;
        }
        const start = y;
        while (y < y_end and sm[y] < thr) : (y += 1) {}
        const end = y - 1;
        if (end - start + 1 < 5) continue;
        // 低能量带（行间空白 + 卡片下边框）的最后一个低点紧邻下一行顶部；
        // 实测（2026-12-19 实机 1280x720）与真实格原点误差 <=2px，交给精化阶段 ±4px 修正。
        const origin: f64 = @floatFromInt(end);
        if (origin < @as(f64, layout.y_min) or origin > @as(f64, layout.y_max)) continue;
        if (rc > 0 and origin - rows[rc - 1] < @as(f64, @floatCast(layout.pitch_y)) * 0.55) continue;
        rows[rc] = origin;
        rc += 1;
    }
    if (rc > 0) {
        var pitch: f64 = @floatCast(layout.pitch_y);
        if (rc >= 2) {
            var diffs: [8]f64 = undefined;
            var dc: usize = 0;
            for (1..rc) |i| {
                diffs[dc] = rows[i] - rows[i - 1];
                dc += 1;
            }
            var di: usize = 1;
            while (di < dc) : (di += 1) {
                const v = diffs[di];
                var j = di;
                while (j > 0 and diffs[j - 1] > v) : (j -= 1) diffs[j] = diffs[j - 1];
                diffs[j] = v;
            }
            pitch = diffs[dc / 2];
            if (pitch < 80 or pitch > 220) pitch = @floatCast(layout.pitch_y);
        }
        const min_y: f64 = @floatCast(layout.y_min);
        const max_y: f64 = @floatCast(layout.y_max);
        while (rows[0] - pitch >= min_y and rc < rows.len) {
            const nv = rows[0] - pitch;
            var k: usize = rc;
            while (k > 0) : (k -= 1) rows[k] = rows[k - 1];
            rows[0] = nv;
            rc += 1;
        }
        while (rc < rows.len) {
            const nv = rows[rc - 1] + pitch;
            if (nv > max_y) break;
            rows[rc] = nv;
            rc += 1;
        }
    }
    out.rows = rows;
    out.count = rc;
    return out;
}

pub const ColFit = struct {
    x0: f64,
    pitch_x: f64,
};

fn sampleProfile(buf: []const f32, pos: f64) f32 {
    if (buf.len == 0) return 0;
    const i: i32 = @intFromFloat(@floor(pos + 0.5));
    if (i < 0 or i >= @as(i32, @intCast(buf.len))) return 0;
    return buf[@intCast(i)];
}

/// 列位置自动微调：列间空白处竖向边缘能量应低于两侧卡片中心（对比度最大化）。
/// 搜索范围限制在名义值 ±10px / ±5px 邻域，避免短列表（右侧空白列）把 pitch 带偏。
pub fn fitColumns(img: *const vision.RgbaImage, layout: GridLayout, rows: []const f64) ColFit {
    const nominal = ColFit{ .x0 = layout.x0, .pitch_x = layout.pitch_x };
    const w: usize = @min(@as(usize, @intCast(img.width)), 1280);
    if (layout.cols < 2 or w < 64 or img.height < 8) return nominal;
    var y_lo: usize = 180;
    var y_hi: usize = @min(@as(usize, @intCast(img.height)), 660);
    if (rows.len > 0) {
        const r0 = rows[0];
        const rlast = rows[rows.len - 1];
        y_lo = @intFromFloat(@max(@as(f64, 0), @floor(r0 + layout.cell_h * 0.15)));
        y_hi = @intFromFloat(@min(@as(f64, @floatFromInt(img.height)), @ceil(rlast + layout.cell_h * 0.85)));
    }
    if (y_hi <= y_lo + 6) return nominal;
    var ex: [1280]f32 = undefined;
    for (0..w) |x| {
        if (x == 0 or x + 1 >= w) {
            ex[x] = 0;
            continue;
        }
        var acc: f32 = 0;
        var n: usize = 0;
        var y: usize = y_lo;
        while (y < y_hi) : (y += 3) {
            acc += @abs(pixelLum(img, x + 1, y) - pixelLum(img, x - 1, y));
            n += 1;
        }
        ex[x] = if (n > 0) acc / @as(f32, @floatFromInt(n)) else 0;
    }
    var sm: [1280]f32 = undefined;
    for (0..w) |x| {
        var s: f32 = 0;
        var n: f32 = 0;
        var d: i32 = -3;
        while (d <= 3) : (d += 1) {
            const xx: i32 = @as(i32, @intCast(x)) + d;
            if (xx >= 0 and xx < @as(i32, @intCast(w))) {
                s += ex[@intCast(xx)];
                n += 1;
            }
        }
        sm[x] = s / n;
    }
    var best_score: f32 = -1.0e9;
    var best = nominal;
    var dx: f64 = -10.0;
    while (dx <= 10.0) : (dx += 1.0) {
        var dp: f64 = -5.0;
        while (dp <= 5.0) : (dp += 0.5) {
            const nx0 = layout.x0 + dx;
            const np = layout.pitch_x + dp;
            var score: f32 = 0;
            var cnt: usize = 0;
            for (0..layout.cols - 1) |ci| {
                const gap = nx0 + (@as(f64, @floatFromInt(ci)) + 0.5) * np + layout.cell_w * 0.5;
                const left = gap - np * 0.5;
                const right = gap + np * 0.5;
                if (gap < 6.0 or gap > @as(f64, @floatFromInt(w - 6))) continue;
                const contrast = (sampleProfile(sm[0..], left) + sampleProfile(sm[0..], right)) * 0.5 - sampleProfile(sm[0..], gap);
                score += contrast;
                cnt += 1;
            }
            if (cnt == 0) continue;
            score /= @as(f32, @floatFromInt(cnt));
            if (score > best_score) {
                best_score = score;
                best = .{ .x0 = nx0, .pitch_x = np };
            }
        }
    }
    if (best_score < 0.0) return nominal;
    return best;
}

// ---------------------------------------------------------------------------
// 目标定位（行检测 + 细特征 + 局部对齐 + 子区域救助）
// ---------------------------------------------------------------------------

pub const BanPoint = struct { x: i32, y: i32, radius: i32 = 24 };

pub const LocateOptions = struct {
    layout: GridLayout = enhance_finest,
    threshold: f32 = default_threshold,
    margin: f32 = default_margin,
    require_margin: bool = true,
    banned: []const BanPoint = &.{},
    fixed_grid: bool = false,
};

pub const LocateResult = struct {
    found: bool = false,
    stem_idx: usize = 0,
    score: f32 = -2.0,
    second: f32 = -2.0,
    base_score: f32 = -2.0,
    region: u8 = 0,
    rect: CellRect = .{ .x = 0, .y = 0, .w = 0, .h = 0 },
    center_x: i32 = 0,
    center_y: i32 = 0,
    rows_detected: usize = 0,
    cand_count: u8 = 0,
    cand_center_x: [5]i32 = .{ 0, 0, 0, 0, 0 },
    cand_center_y: [5]i32 = .{ 0, 0, 0, 0, 0 },
    cand_base: [5]f32 = .{ -2, -2, -2, -2, -2 },
    cand_final: [5]f32 = .{ -2, -2, -2, -2, -2 },
};

const EvalScore = struct {
    score: f32 = -2.0,
    stem: usize = 0,
};

fn evalBaseRect(img: *const vision.RgbaImage, stems: []const TemplateStem, cell: CellRect, scratch: []f32) EvalScore {
    if (scratch.len < sf.color_feature_len) return .{};
    if (!fillCellRegionFeature(img, cell, base_region, scratch[0..sf.color_feature_len])) return .{};
    var best = EvalScore{};
    for (stems, 0..) |s, si| {
        if (!s.valid or !s.regions.valid[0]) continue;
        const sc = sf.cosine(scratch[0..sf.color_feature_len], s.regions.vec[0]);
        if (sc > best.score) best = .{ .score = sc, .stem = si };
    }
    return best;
}

fn rectShift(c: CellRect, dx: f64, dy: f64) CellRect {
    return .{ .x = c.x + dx, .y = c.y + dy, .w = c.w, .h = c.h };
}

fn rectScale(c: CellRect, s: f64) CellRect {
    const cx = c.x + c.w * 0.5;
    const cy = c.y + c.h * 0.5;
    const nw = c.w * s;
    const nh = c.h * s;
    return .{ .x = cx - nw * 0.5, .y = cy - nh * 0.5, .w = nw, .h = nh };
}

const RefineResult = struct {
    cell: CellRect,
    score: f32,
    stem: usize,
};

const RefineState = struct {
    cell: CellRect,
    score: f32,
    stem: usize,
};

fn rectSamplingOk(img_w: f64, img_h: f64, rc: CellRect) bool {
    // 只要求采样到的眼带落在画面内：列表底部半行卡片本体可超出画面下沿。
    return rc.x >= 0 and rc.y >= 0 and rc.x + rc.w * 0.92 <= img_w + 4.0 and rc.y + rc.h * 0.45 <= img_h + 4.0;
}

fn shiftSearch(img: *const vision.RgbaImage, stems: []const TemplateStem, start: RefineState, anchor: CellRect, scratch: []f32) RefineState {
    var best = start;
    const img_w: f64 = @floatFromInt(img.width);
    const img_h: f64 = @floatFromInt(img.height);
    const steps = [_]f64{ 4.0, 2.0, 1.0 };
    for (steps) |step| {
        var iter: usize = 0;
        while (iter < 8) : (iter += 1) {
            var moved = false;
            const dirs = [_][2]f64{ .{ step, 0 }, .{ -step, 0 }, .{ 0, step }, .{ 0, -step } };
            for (dirs) |d| {
                const rc = rectShift(best.cell, d[0], d[1]);
                if (@abs(rc.x - anchor.x) > 24.0 or @abs(rc.y - anchor.y) > 24.0) continue;
                if (!rectSamplingOk(img_w, img_h, rc)) continue;
                const ev = evalBaseRect(img, stems, rc, scratch);
                if (ev.score > best.score + 1.0e-4) {
                    best = .{ .cell = rc, .score = ev.score, .stem = ev.stem };
                    moved = true;
                }
            }
            if (!moved) break;
        }
    }
    return best;
}

fn refineCell(img: *const vision.RgbaImage, stems: []const TemplateStem, initial: CellRect, scratch: []f32) RefineResult {
    // 先做平移精化（行原点误差 <=2~4px 时直接拉到峰值，避免先放大缩放把搜索带进局部最优），
    // 分数仍不够高（不同档位/旧 128 格 vs 最密 113x116）再试缩放并重新平移。
    const init_eval = evalBaseRect(img, stems, initial, scratch);
    var best = shiftSearch(img, stems, .{ .cell = initial, .score = init_eval.score, .stem = init_eval.stem }, initial, scratch);
    if (best.score < 0.93) {
        const img_w: f64 = @floatFromInt(img.width);
        const img_h: f64 = @floatFromInt(img.height);
        const scales = [_]f64{ 0.88, 0.92, 0.96, 1.0, 1.04, 1.08, 1.12, 1.16 };
        var sc_best = best;
        for (scales) |s| {
            const rc = rectScale(initial, s);
            if (!rectSamplingOk(img_w, img_h, rc)) continue;
            const ev = evalBaseRect(img, stems, rc, scratch);
            if (ev.score > sc_best.score) sc_best = .{ .cell = rc, .score = ev.score, .stem = ev.stem };
        }
        if (sc_best.score > best.score) {
            best = shiftSearch(img, stems, sc_best, sc_best.cell, scratch);
        }
    }
    return .{ .cell = best.cell, .score = best.score, .stem = best.stem };
}

const CellCand = struct {
    cell: CellRect,
    score: f32 = -2.0,
    stem: usize = 0,
};

const CellFinal = struct {
    cell: CellRect,
    score: f32,
    base: f32,
    stem: usize,
    region: u8,
};

pub fn locateOnGrid(img: *const vision.RgbaImage, stems: []const TemplateStem, opts: LocateOptions, scratch: []f32) LocateResult {
    var res = LocateResult{};
    if (stems.len == 0 or img.width < 8 or img.height < 8 or scratch.len < sf.color_feature_len) return res;
    var any = false;
    for (stems) |s| {
        if (s.valid) {
            any = true;
            break;
        }
    }
    if (!any) return res;
    const layout = opts.layout;
    var row_scan = RowScan{};
    var col_fit = ColFit{ .x0 = layout.x0, .pitch_x = layout.pitch_x };
    var rows_buf: [160]f64 = undefined;
    var rows_n: usize = 0;
    if (opts.fixed_grid and layout.row0 > 0.0) {
        var yy: f64 = @floatCast(layout.row0);
        const ymax: f64 = @floatCast(layout.y_max);
        while (yy <= ymax + 2.0 and rows_n < rows_buf.len) : (yy += @as(f64, @floatCast(layout.pitch_y))) {
            rows_buf[rows_n] = yy;
            rows_n += 1;
        }
        res.rows_detected = rows_n;
    } else {
        row_scan = detectRows(img, layout);
        res.rows_detected = row_scan.count;
        col_fit = fitColumns(img, layout, row_scan.rows[0..row_scan.count]);
        if (row_scan.count > 0) {
            for (0..row_scan.count) |i| rows_buf[i] = row_scan.rows[i];
            rows_n = row_scan.count;
        } else {
            // 行间空白检测失败时退回 4px 步进扫描（正确性优先）。
            var yy: f64 = @floatCast(layout.y_min);
            const ymax: f64 = @floatCast(layout.y_max);
            while (yy <= ymax and rows_n < rows_buf.len) : (yy += 4.0) {
                rows_buf[rows_n] = yy;
                rows_n += 1;
            }
        }
    }

    // 行相位精调：行间空白带末尾与真实格原点实测有 -1~+3px 偏差；页底/未解锁黑剪影卡片
    // 会干扰行检测导致相位偏 20~30px，故用 16x12 粗特征在 ±40px 内为每行选与目标最匹配的
    // y 偏移（粗特征对 2~3px 偏移更宽容、且对黑剪影低分不敏感），再细算。
    if (row_scan.count > 0) {
        for (0..rows_n) |ri| {
            const base_y = rows_buf[ri];
            var best_dy_i: i32 = 0;
            var best_s: f32 = -2.0;
            var dy_i: i32 = -40;
            // 步长 2 粗扫 + ±1 精修，减少约一半粗特征计算量。
            while (dy_i <= 40) : (dy_i += 2) {
                const yy = base_y + @as(f64, @floatFromInt(dy_i));
                if (yy < @as(f64, @floatCast(layout.y_min)) - 2.0 or yy > @as(f64, @floatCast(layout.y_max)) + 2.0) continue;
                var row_best: f32 = -2.0;
                for (0..layout.cols) |col| {
                    const cell = CellRect{
                        .x = col_fit.x0 + col_fit.pitch_x * @as(f64, @floatFromInt(col)),
                        .y = yy,
                        .w = layout.cell_w,
                        .h = layout.cell_h,
                    };
                    if (!fillCellCoarseFeature(img, cell, scratch[0..coarse_len])) continue;
                    for (stems) |s| {
                        if (!s.valid) continue;
                        var sc: f32 = 0;
                        for (0..coarse_len) |k| sc += scratch[k] * s.coarse[k];
                        if (sc > row_best) row_best = sc;
                    }
                }
                if (row_best > best_s) {
                    best_s = row_best;
                    best_dy_i = dy_i;
                }
            }
            const refines = [_]i32{ best_dy_i - 1, best_dy_i + 1 };
            for (refines) |rdy| {
                if (rdy < -40 or rdy > 40) continue;
                const yy = base_y + @as(f64, @floatFromInt(rdy));
                if (yy < @as(f64, @floatCast(layout.y_min)) - 2.0 or yy > @as(f64, @floatCast(layout.y_max)) + 2.0) continue;
                var row_best: f32 = -2.0;
                for (0..layout.cols) |col| {
                    const cell = CellRect{
                        .x = col_fit.x0 + col_fit.pitch_x * @as(f64, @floatFromInt(col)),
                        .y = yy,
                        .w = layout.cell_w,
                        .h = layout.cell_h,
                    };
                    if (!fillCellCoarseFeature(img, cell, scratch[0..coarse_len])) continue;
                    for (stems) |s| {
                        if (!s.valid) continue;
                        var sc: f32 = 0;
                        for (0..coarse_len) |k| sc += scratch[k] * s.coarse[k];
                        if (sc > row_best) row_best = sc;
                    }
                }
                if (row_best > best_s) {
                    best_s = row_best;
                    best_dy_i = rdy;
                }
            }
            const best_dy: f64 = @floatFromInt(best_dy_i);
            rows_buf[ri] = base_y + best_dy;
        }
    }

    const max_keep: usize = 5;
    var cands: [max_keep]CellCand = undefined;
    var cand_n: usize = 0;
    for (rows_buf[0..rows_n]) |ry| {
        for (0..layout.cols) |col| {
            const cell = CellRect{
                .x = col_fit.x0 + col_fit.pitch_x * @as(f64, @floatFromInt(col)),
                .y = ry,
                .w = layout.cell_w,
                .h = layout.cell_h,
            };
            const cx = cell.x + cell.w * 0.5;
            const cy = cell.y + cell.h * 0.5;
            var banned = false;
            for (opts.banned) |b| {
                const br: f64 = @floatFromInt(b.radius);
                if (@abs(@as(f64, @floatFromInt(b.x)) - cx) <= br and @abs(@as(f64, @floatFromInt(b.y)) - cy) <= br) {
                    banned = true;
                    break;
                }
            }
            if (banned) continue;
            if (eyeBandGradient(img, cell) < min_eye_gradient) continue;
            const ev = evalBaseRect(img, stems, cell, scratch);
            if (ev.score <= -1.5) continue;
            if (cand_n < max_keep) {
                cands[cand_n] = .{ .cell = cell, .score = ev.score, .stem = ev.stem };
                cand_n += 1;
            } else {
                var worst_i: usize = 0;
                for (1..cand_n) |k| {
                    if (cands[k].score < cands[worst_i].score) worst_i = k;
                }
                if (ev.score > cands[worst_i].score) {
                    cands[worst_i] = .{ .cell = cell, .score = ev.score, .stem = ev.stem };
                }
            }
        }
    }
    if (cand_n == 0) return res;
    // 插入排序：粗分降序。
    var si: usize = 1;
    while (si < cand_n) : (si += 1) {
        const v = cands[si];
        var j = si;
        while (j > 0 and cands[j - 1].score < v.score) : (j -= 1) cands[j] = cands[j - 1];
        cands[j] = v;
    }

    res.cand_count = @intCast(cand_n);
    for (cands[0..cand_n], 0..) |c, ci| {
        res.cand_center_x[ci] = @intFromFloat(@floor(c.cell.x + c.cell.w * 0.5 + 0.5));
        res.cand_center_y[ci] = @intFromFloat(@floor(c.cell.y + c.cell.h * 0.5 + 0.5));
        res.cand_base[ci] = c.score;
    }
    var finals: [max_keep]CellFinal = undefined;
    var fn_n: usize = 0;
    for (cands[0..cand_n]) |c| {
        const ref = refineCell(img, stems, c.cell, scratch);
        var score = ref.score;
        var region: u8 = 0;
        if (ref.score < opts.threshold and ref.score >= rescue_min_score and ref.stem < stems.len and stems[ref.stem].valid) {
            var best_alt = ref.score;
            for (1..fine_region_count) |ri| {
                if (!stems[ref.stem].regions.valid[ri]) continue;
                if (!fillCellRegionFeature(img, ref.cell, fine_regions[ri], scratch[0..sf.color_feature_len])) continue;
                const sc = sf.cosine(scratch[0..sf.color_feature_len], stems[ref.stem].regions.vec[ri]);
                if (sc >= rescue_alt_threshold and sc > best_alt) {
                    best_alt = sc;
                    region = @intCast(ri);
                }
            }
            if (best_alt > score) score = best_alt;
        }
        finals[fn_n] = .{ .cell = ref.cell, .score = score, .base = ref.score, .stem = ref.stem, .region = region };
        res.cand_final[fn_n] = score;
        fn_n += 1;
    }
    if (fn_n == 0) return res;
    var bi: usize = 0;
    for (1..fn_n) |i| {
        if (finals[i].score > finals[bi].score) bi = i;
    }
    var second: f32 = -2.0;
    for (0..fn_n) |i| {
        if (i != bi and finals[i].score > second) second = finals[i].score;
    }
    const bf = finals[bi];
    res.stem_idx = bf.stem;
    res.score = bf.score;
    res.base_score = bf.base;
    res.second = second;
    res.region = bf.region;
    res.rect = bf.cell;
    res.center_x = @intFromFloat(@floor(bf.cell.x + bf.cell.w * 0.5 + 0.5));
    res.center_y = @intFromFloat(@floor(bf.cell.y + bf.cell.h * 0.5 + 0.5));
    const margin_ok = !opts.require_margin or second <= -1.5 or (bf.score - second) >= opts.margin;
    res.found = bf.score >= opts.threshold and margin_ok;
    return res;
}

// ---------------------------------------------------------------------------
// 全图鉴行/头像识别（粗特征库 + 精匹配）
// ---------------------------------------------------------------------------

const CoarseEntry = struct {
    name: []u8,
    feat: [coarse_len]f16,
};

const coarse_alloc = std.heap.page_allocator;
var coarse_lock: std.atomic.Value(u8) = .init(0);
var coarse_arena: ?std.heap.ArenaAllocator = null;
var coarse_entries: []CoarseEntry = &.{};
var coarse_map: std.StringHashMap(usize) = undefined;
var coarse_ready: bool = false;

fn lockCoarse() void {
    while (coarse_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        std.atomic.spinLoopHint();
    }
}

fn unlockCoarse() void {
    coarse_lock.store(0, .release);
}

/// 任务结束后释放粗筛特征库（下次识图按需懒重建），降低空闲常驻内存。
pub fn releaseCoarseDb() void {
    lockCoarse();
    defer unlockCoarse();
    if (!coarse_ready) return;
    coarse_map.deinit();
    coarse_entries = &.{};
    if (coarse_arena) |*a| {
        a.deinit();
        coarse_arena = null;
    }
    coarse_ready = false;
}

fn ensureCoarseDb(ctx: *const Ctx) bool {
    lockCoarse();
    defer unlockCoarse();
    if (coarse_ready) return true;
    const store = ctx.deps.templates orelse return false;
    const rows = tables.getServantList();
    if (rows.len == 0) return false;
    var loader = templates_mod.TemplateStore.BatchLoader.init(store);
    defer loader.deinit();
    var scratch = std.heap.ArenaAllocator.init(coarse_alloc);
    defer scratch.deinit();
    var perm_arena = std.heap.ArenaAllocator.init(coarse_alloc);
    errdefer perm_arena.deinit();
    const pa = perm_arena.allocator();
    var list: std.ArrayList(CoarseEntry) = .empty;
    defer list.deinit(coarse_alloc);
    var names_blob: std.ArrayList(u8) = .empty;
    defer names_blob.deinit(coarse_alloc);
    var name_offs: std.ArrayList(struct { off: usize, len: usize }) = .empty;
    defer name_offs.deinit(coarse_alloc);
    var tmp: [coarse_len]f32 = undefined;
    var name_buf: [128]u8 = undefined;
    for (rows) |row| {
        var it = std.mem.splitScalar(u8, row.images_raw, ',');
        while (it.next()) |stem| {
            if (stem.len == 0) continue;
            defer _ = scratch.reset(.retain_capacity);
            const work = scratch.allocator();
            const rel_name = std.fmt.bufPrint(&name_buf, "servant_face_cn/{s}", .{stem}) catch continue;
            const norm_stem = feature_pack.normalizeStem(stem);
            var ok = feature_pack.lookupInto(ctx.deps.io, store.dir, .servant_face_coarse, norm_stem, tmp[0..]);
            if (!ok) {
                var img = loader.loadImageAlloc(work, rel_name) catch continue;
                defer img.deinit(work);
                ok = fillTemplateCoarseFeature(&img, tmp[0..]);
            }
            if (!ok) continue;
            var feat: [coarse_len]f16 = undefined;
            for (0..coarse_len) |k| feat[k] = @floatCast(tmp[k]);
            const off = names_blob.items.len;
            names_blob.appendSlice(coarse_alloc, rel_name) catch continue;
            name_offs.append(coarse_alloc, .{ .off = off, .len = rel_name.len }) catch continue;
            list.append(coarse_alloc, .{ .name = &.{}, .feat = feat }) catch continue;
        }
    }
    if (list.items.len == 0) return false;
    const blob = pa.dupe(u8, names_blob.items) catch return false;
    coarse_entries = pa.dupe(CoarseEntry, list.items) catch return false;
    coarse_map = std.StringHashMap(usize).init(coarse_alloc);
    coarse_map.ensureTotalCapacity(@intCast(coarse_entries.len)) catch return false;
    for (coarse_entries, 0..) |*e, i| {
        const sp = name_offs.items[i];
        e.name = blob[sp.off .. sp.off + sp.len];
        coarse_map.putAssumeCapacity(e.name, i);
    }
    coarse_arena = perm_arena;
    coarse_ready = true;
    return true;
}

inline fn dotCoarseF16(a: *const [coarse_len]f32, b: *const [coarse_len]f16) f32 {
    const vec_len = 8;
    var acc: @Vector(vec_len, f32) = @splat(0);
    var i: usize = 0;
    while (i + vec_len <= coarse_len) : (i += vec_len) {
        const va: @Vector(vec_len, f32) = a[i..][0..vec_len].*;
        const vb16: @Vector(vec_len, f16) = b[i..][0..vec_len].*;
        const vb: @Vector(vec_len, f32) = @floatCast(vb16);
        acc += va * vb;
    }
    var sum: f32 = @reduce(.Add, acc);
    while (i < coarse_len) : (i += 1) {
        sum += a[i] * @as(f32, @floatCast(b[i]));
    }
    return sum;
}

const FineCand = struct {
    ri: usize,
    entry: usize,
    coarse: f32,
};

fn identifyLinear(ctx: *const Ctx, alloc: Allocator, region: Rect, opts: sf.FeatureOptions) !sf.Result {
    const img = ctx.frame() orelse return .{ .reason = "no_frame" };
    const cell = opts.crop orelse region;
    const cell_feat: []f32 = try alloc.alloc(f32, sf.color_feature_len);
    defer alloc.free(cell_feat);
    if (!sf.fillCellEyeFeature(
        img,
        @floatFromInt(cell.x),
        @floatFromInt(cell.y),
        @floatFromInt(cell.w),
        @floatFromInt(cell.h),
        cell_feat,
    )) {
        return .{ .reason = "empty_crop" };
    }
    var best = sf.Candidate{ .id = "", .name = "", .class = "" };
    var second = sf.Candidate{ .id = "", .name = "", .class = "" };
    best.cosine = -1;
    second.cosine = -1;
    var tf: []f32 = try alloc.alloc(f32, sf.color_feature_len);
    defer alloc.free(tf);
    for (opts.rows) |*row| {
        var it = std.mem.splitScalar(u8, row.images_raw, ',');
        while (it.next()) |stem| {
            if (stem.len == 0) continue;
            const name = std.fmt.allocPrint(alloc, "{s}{s}", .{ opts.prefix, stem }) catch continue;
            defer alloc.free(name);
            if (!try sf.templateFeature(ctx, alloc, name, opts.face_region, opts.feat_w, opts.feat_h, &tf)) continue;
            const sc = sf.cosine(cell_feat, tf);
            const cand = sf.Candidate{
                .id = row.id,
                .name = row.name,
                .class = row.class,
                .cosine = sc,
                .x = cell.x + @divTrunc(cell.w, 2),
                .y = cell.y + @divTrunc(cell.h, 2),
            };
            if (sc > best.cosine) {
                if (best.cosine > -1 and !std.mem.eql(u8, best.id, cand.id)) second = best;
                best = cand;
            } else if (sc > second.cosine and !std.mem.eql(u8, cand.id, best.id)) {
                second = cand;
            }
        }
    }
    if (best.cosine < opts.threshold) return .{
        .method = .feature,
        .best = best,
        .second = second,
        .margin = if (second.cosine > -1) @as(f64, best.cosine - second.cosine) else 0,
        .reason = "below_threshold",
    };
    const margin: f64 = if (second.cosine > -1) @as(f64, best.cosine - second.cosine) else 1.0;
    return .{
        .accepted = margin >= opts.margin,
        .method = .feature,
        .best = best,
        .second = second,
        .margin = margin,
        .reason = if (margin >= opts.margin) "" else "ambiguous",
    };
}

pub fn identifyByFeature(ctx: *const Ctx, alloc: Allocator, region: Rect, opts: sf.FeatureOptions) !sf.Result {
    if (!std.mem.eql(u8, opts.prefix, "servant_face_cn/")) return identifyLinear(ctx, alloc, region, opts);
    if (!ensureCoarseDb(ctx)) return identifyLinear(ctx, alloc, region, opts);
    const img = ctx.frame() orelse return .{ .reason = "no_frame" };
    const cell_r = opts.crop orelse region;
    const cell = CellRect{
        .x = @floatFromInt(cell_r.x),
        .y = @floatFromInt(cell_r.y),
        .w = @floatFromInt(cell_r.w),
        .h = @floatFromInt(cell_r.h),
    };
    var coarse_live: [coarse_len]f32 = undefined;
    if (!fillCellCoarseFeature(img, cell, coarse_live[0..])) return .{ .reason = "empty_crop" };
    const live = try alloc.alloc(f32, sf.color_feature_len);
    defer alloc.free(live);
    if (!fillCellRegionFeature(img, cell, base_region, live)) return .{ .reason = "empty_crop" };

    var cands: std.ArrayList(FineCand) = .empty;
    defer cands.deinit(alloc);
    var name_buf: [128]u8 = undefined;
    for (opts.rows, 0..) |*row, ri| {
        var it = std.mem.splitScalar(u8, row.images_raw, ',');
        while (it.next()) |stem| {
            if (stem.len == 0) continue;
            const name = std.fmt.bufPrint(&name_buf, "{s}{s}", .{ opts.prefix, stem }) catch continue;
            const idx = coarse_map.get(name) orelse continue;
            const ce = &coarse_entries[idx];
            const sc = dotCoarseF16(&coarse_live, &ce.feat);
            try cands.append(alloc, .{ .ri = ri, .entry = idx, .coarse = sc });
        }
    }
    if (cands.items.len == 0) return .{ .method = .feature, .reason = "no_templates" };
    std.mem.sort(FineCand, cands.items, {}, struct {
        fn less(_: void, a: FineCand, b: FineCand) bool {
            return a.coarse > b.coarse;
        }
    }.less);
    const top_k = @min(cands.items.len, 40);
    const store = ctx.deps.templates orelse return .{ .reason = "no_templates" };
    var loader = templates_mod.TemplateStore.BatchLoader.init(store);
    defer loader.deinit();
    var work_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer work_arena.deinit();
    var best = sf.Candidate{ .id = "", .name = "", .class = "" };
    best.cosine = -1;
    var second = sf.Candidate{ .id = "", .name = "", .class = "" };
    second.cosine = -1;
    var best_entry: usize = 0;
    var have_best = false;
    const tf = try alloc.alloc(f32, sf.color_feature_len);
    defer alloc.free(tf);
    const cx = cell_r.x + @divTrunc(cell_r.w, 2);
    const cy = cell_r.y + @divTrunc(cell_r.h, 2);
    for (cands.items[0..top_k]) |c| {
        const ce = &coarse_entries[c.entry];
        var ok = false;
        if (feature_pack.stripServantFacePrefix(ce.name)) |raw_stem| {
            if (feature_pack.loadEyeStrip(alloc, ctx.deps.io, store.dir, feature_pack.normalizeStem(raw_stem))) |strip0| {
                var strip = strip0;
                defer strip.deinit();
                ok = fillEyeStripRegionFeature(&strip.img, base_region, tf);
            }
        }
        if (!ok) {
            _ = work_arena.reset(.retain_capacity);
            const work = work_arena.allocator();
            var timg = loader.loadImageAlloc(work, ce.name) catch continue;
            defer timg.deinit(work);
            ok = fillTemplateRegionFeature(&timg, base_region, tf);
        }
        if (!ok) continue;
        const sc = sf.cosine(live, tf);
        const row = opts.rows[c.ri];
        const cand = sf.Candidate{
            .id = row.id,
            .name = row.name,
            .class = row.class,
            .cosine = sc,
            .region = 0,
            .x = cx,
            .y = cy,
        };
        if (!have_best or sc > best.cosine) {
            if (have_best and !std.mem.eql(u8, best.id, cand.id)) second = best;
            best = cand;
            best_entry = c.entry;
            have_best = true;
        } else if (!std.mem.eql(u8, cand.id, best.id) and sc > second.cosine) {
            second = cand;
        }
    }
    if (!have_best) return .{ .method = .feature, .reason = "no_templates" };
    // 边界样本：仅对主排名第一的模板用窄带/上带子区域复核。
    if (best.cosine >= rescue_min_score and best.cosine < opts.threshold) {
        const ce = &coarse_entries[best_entry];
        const raw_stem = feature_pack.stripServantFacePrefix(ce.name);
        const norm_stem = if (raw_stem) |s| feature_pack.normalizeStem(s) else "";
        var strip_opt: ?feature_pack.EyeStrip = if (norm_stem.len > 0) feature_pack.loadEyeStrip(alloc, ctx.deps.io, store.dir, norm_stem) else null;
        defer if (strip_opt) |*st| st.deinit();
        var timg_opt: ?vision.RgbaImage = null;
        var timg_tried = false;
        const work = work_arena.allocator();
        defer if (timg_opt) |*ti| ti.deinit(work);
        for (1..fine_region_count) |ri| {
            if (!fillCellRegionFeature(img, cell, fine_regions[ri], live)) continue;
            var ok = false;
            if (strip_opt) |*st| {
                ok = fillEyeStripRegionFeature(&st.img, fine_regions[ri], tf);
            }
            if (!ok) {
                if (!timg_tried) {
                    _ = work_arena.reset(.retain_capacity);
                    timg_opt = loader.loadImageAlloc(work, ce.name) catch null;
                    timg_tried = true;
                }
                if (timg_opt) |*ti| ok = fillTemplateRegionFeature(ti, fine_regions[ri], tf);
            }
            if (!ok) continue;
            const sc = sf.cosine(live, tf);
            if (sc >= rescue_alt_threshold and sc > best.cosine) {
                best.cosine = sc;
                best.region = @intCast(ri);
            }
        }
    }
    const margin: f64 = if (second.cosine > -1) @as(f64, best.cosine - second.cosine) else 1.0;
    if (best.cosine < opts.threshold) return .{
        .method = .feature,
        .best = best,
        .second = second,
        .margin = if (second.cosine > -1) @as(f64, best.cosine - second.cosine) else 0,
        .reason = "below_threshold",
    };
    return .{
        .accepted = margin >= opts.margin,
        .method = .feature,
        .best = best,
        .second = second,
        .margin = margin,
        .reason = if (margin >= opts.margin) "" else "ambiguous",
    };
}
