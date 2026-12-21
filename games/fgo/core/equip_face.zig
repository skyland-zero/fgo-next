//! 概念礼装卡面识别通用模块（2026-12-17）。
//!
//! 参考从者技能强化的眼部特征选人（servant_face.zig / task_enhance.selectServant）：
//! 不再用对亮度敏感的 SQDIFF_NORMED 模板匹配，而是把卡面图块双线性缩到 48x20 RGB，
//! 减全局均值 + L2 归一化后算余弦相似度（等价于 CCOEFF_NORMED 的归一化思路，但保留彩色）。
//! 模板与实机图块必须使用相同的裁剪比例：
//!   - 礼装选择列表（最大密度每行 8 张）：EquipFaces/list/f_*.png (147x56) ↔ 实机卡面横带
//!   - 编队确认/编辑页礼装槽：equipfaces_cn/f_*.png (150x68) ↔ 实机礼装卡面 150x68
//!
//! 所有函数只读，不点击、不改图。

const std = @import("std");
const context = @import("fgo_next").context;
const vision = @import("fgo_next").vision;
const tables = @import("tables.zig");
const servant_face = @import("servant_face.zig");
const feature_pack = @import("feature_pack.zig");

const Rect = vision.Rect;
pub const Allocator = std.mem.Allocator;
const Ctx = context.Context;

pub const feat_w: usize = 48;
pub const feat_h: usize = 20;
pub const feature_len: usize = feat_w * feat_h * 3;

pub const Candidate = struct {
    id: []const u8,
    name: []const u8,
    cosine: f32 = -1.0,
    x: i32 = 0,
    y: i32 = 0,
};

pub const Result = struct {
    accepted: bool = false,
    best: ?Candidate = null,
    second: ?Candidate = null,
    margin: f64 = 0,
    reason: []const u8 = "",
};

/// 把源图矩形 (rx,ry,rw,rh)（浮点像素坐标）双线性缩到 48x20，拼接 RGB 后
/// 减全局均值 + L2 归一化写入 out（长度须 >= feature_len）。
pub fn fillFeatureRect(img: *const vision.RgbaImage, rx: f64, ry: f64, rw: f64, rh: f64, out: []f32) bool {
    return servant_face.fillNormalizedRgbFeatureRect(feat_w, feat_h, img, rx, ry, rw, rh, out);
}

pub fn fillRegionFeature(img: *const vision.RgbaImage, region: Rect, out: []f32) bool {
    return fillFeatureRect(
        img,
        @floatFromInt(region.x),
        @floatFromInt(region.y),
        @floatFromInt(region.w),
        @floatFromInt(region.h),
        out,
    );
}

pub fn templateFeature(ctx: *const Ctx, alloc: Allocator, name: []const u8, out: []f32) bool {
    _ = alloc;
    const store = ctx.deps.templates orelse return false;
    if (out.len >= feature_len) {
        if (feature_pack.packForTemplatePrefix(name)) |hit| {
            const stem = feature_pack.normalizeStem(hit.stem);
            if (feature_pack.lookupInto(ctx.deps.io, store.dir, hit.id, stem, out[0..feature_len])) {
                return true;
            }
        }
    }
    var img = store.loadImage(name) catch return false;
    defer img.deinit(store.allocator);
    return fillFeatureRect(
        &img,
        0,
        0,
        @floatFromInt(img.width),
        @floatFromInt(img.height),
        out,
    );
}

pub fn cosine(a: []const f32, b: []const f32) f32 {
    return servant_face.cosine(a, b);
}

/// 在当前帧的 region 内（实机卡面图块）对 EquipListRow 候选做颜色特征识别。
pub fn identifyByFeature(
    ctx: *const Ctx,
    alloc: Allocator,
    region: Rect,
    rows: []const tables.EquipListRow,
    prefix: []const u8,
    threshold: f32,
    margin: f32,
) !Result {
    const img = ctx.frame() orelse return .{ .reason = "no_frame" };
    const cell_feat = try alloc.alloc(f32, feature_len);
    defer alloc.free(cell_feat);
    if (!fillRegionFeature(img, region, cell_feat)) return .{ .reason = "empty_crop" };
    var best = Candidate{ .id = "", .name = "" };
    var second = Candidate{ .id = "", .name = "" };
    const tf = try alloc.alloc(f32, feature_len);
    defer alloc.free(tf);
    var name_buf: [128]u8 = undefined;
    for (rows) |*row| {
        var it = std.mem.splitScalar(u8, row.images_raw, ',');
        while (it.next()) |stem| {
            if (stem.len == 0) continue;
            const name = std.fmt.bufPrint(&name_buf, "{s}{s}", .{ prefix, stem }) catch continue;
            if (!templateFeature(ctx, alloc, name, tf)) continue;
            const sc = cosine(cell_feat, tf);
            const cand = Candidate{
                .id = row.id,
                .name = row.name,
                .cosine = sc,
                .x = region.x + @divTrunc(region.w, 2),
                .y = region.y + @divTrunc(region.h, 2),
            };
            if (sc > best.cosine) {
                second = best;
                best = cand;
            } else if (sc > second.cosine) {
                second = cand;
            }
        }
    }
    if (best.cosine < threshold) return .{
        .best = best,
        .second = second,
        .margin = if (second.cosine > -1) @as(f64, best.cosine - second.cosine) else 0,
        .reason = "below_threshold",
    };
    const m: f64 = if (second.cosine > -1) @as(f64, best.cosine - second.cosine) else 1.0;
    return .{
        .accepted = m >= margin,
        .best = best,
        .second = second,
        .margin = m,
        .reason = if (m >= margin) "" else "ambiguous",
    };
}
