//! 从者头像识别通用模块（2026-12-17）。
//!
//! 参考项目的两条路线都在这里固化，供 fgo-mcp 与各自动化任务共用：
//!   - FGO-py getFieldServant / MaaFgo：模板缩放到格子尺寸 + SQDIFF_NORMED，
//!     分数越低越像；先按职阶/稀有度缩小候选，再取全局最优。
//!   - MaaFgo formation_action 归一化特征 / 达芬奇工房 servant_faces：
//!     头像区缩到固定尺寸、减均值 + L2 归一化后余弦相似度（越接近 1 越像），
//!     并要求第一名明显优于第二名（margin）才认，抗卡面文字叠加。
//!
//! 本模块不引入新依赖：解码/缩放走 vision + opencv_shim（与 context.matchResized
//! 同一路径），图鉴走 tables.ServantListRow。所有函数只读，不做任何点击。
//!
//! 真机校准状态（2026-12-17）：feature 模式的 MaaFgo 参数在「技能强化选择列表」上
//! 未通过——该列表格子是带武器/特效的战斗立绘，而 servant_face/NarrowFigures 模板
//! 是半身像，构图不同导致余弦偏低；SQDIFF 也因「可以强化/等级/锁」文字叠加使真身
//! 分数（~0.28）高于部分误匹配（~0.17）。因此本页识别仍以已真机验证的
//! task_enhance.selectServant（多尺寸 SQDIFF + 黑名单 + HP/ATK 数值指纹）为准，
//! identify_servant 仅供调试观察分数，勿当作自动判定依据。

const std = @import("std");
const context = @import("context.zig");
const vision = @import("../vision.zig");
const tables = @import("../tables.zig");
const opencv_shim = @import("../opencv_shim.zig");

const Rect = vision.Rect;
pub const Allocator = std.mem.Allocator;
const Ctx = context.Context;

/// 单个候选从者的识别结果。
pub const Candidate = struct {
    id: []const u8,
    name: []const u8,
    class: []const u8,
    /// SQDIFF 分数（越小越像），仅 image 匹配时有意义。
    sqdiff: f64 = 2.0,
    /// 归一化余弦相似度（越接近 1 越像），仅 feature 模式时有意义。
    cosine: f32 = -1.0,
    x: i32 = 0,
    y: i32 = 0,
};

pub const Method = enum { sqdiff, feature };

pub const Result = struct {
    /// 是否达到阈值且满足 margin（feature 模式要求第一名明显优于第二名）。
    accepted: bool = false,
    method: Method = .sqdiff,
    best: ?Candidate = null,
    second: ?Candidate = null,
    /// feature 模式：best.cosine - second.cosine；sqdiff 模式：second.sqdiff - best.sqdiff。
    margin: f64 = 0,
    reason: []const u8 = "",
};

/// 从 ServantListRow 的 images_raw 构造模板名列表（servant_face/<stem>）。
/// 返回数量；调用方持有 names 内存。
pub fn templateNames(alloc: Allocator, row: *const tables.ServantListRow, out: *std.ArrayList([]u8)) usize {
    var it = std.mem.splitScalar(u8, row.images_raw, ',');
    var n: usize = 0;
    while (it.next()) |stem| {
        if (stem.len == 0) continue;
        const name = std.fmt.allocPrint(alloc, "servant_face/{s}", .{stem}) catch continue;
        out.append(alloc, name) catch {
            alloc.free(name);
            continue;
        };
        n += 1;
    }
    return n;
}

fn freeNames(alloc: Allocator, names: *std.ArrayList([]u8)) void {
    for (names.items) |n| alloc.free(n);
    names.deinit(alloc);
}

/// 在一帧内对一组模板做缩放 SQDIFF 匹配，取每个模板的最低分与命中中心。
/// sizes 为空时用默认 {72,84,96,104,118,132,158}（与 task_enhance 选人一致）。
/// 返回调用方需 free 的 Candidate 列表（按 sqdiff 升序）。
pub fn matchTemplates(
    ctx: *const Ctx,
    alloc: Allocator,
    names: []const []const u8,
    id: []const u8,
    label: []const u8,
    region: Rect,
    threshold: f64,
    sizes: []const u32,
) ![]Candidate {
    const default_sizes = [_]u32{ 72, 84, 96, 104, 118, 132, 158 };
    const szs = if (sizes.len == 0) &default_sizes else sizes;
    var out: std.ArrayList(Candidate) = .empty;
    errdefer out.deinit(alloc);
    for (names) |name| {
        var best: f64 = 2.0;
        var bx: i32 = 0;
        var by: i32 = 0;
        for (szs) |sz| {
            const info = ctx.matchResizedInfo(name, sz, sz, region, threshold);
            // 始终按分数取最优（即使未达阈值）：MCP 校准需要看真实分数/排名再定阈值；
            // 命中判定留给调用方（accepted = best <= threshold）。
            // c.x/c.y 是匹配左上角，中心需加模板半宽；MatchInfo.x/y 即左上角。
            if (info.score < best) {
                best = info.score;
                bx = info.x + @as(i32, @intCast(sz / 2));
                by = info.y + @as(i32, @intCast(sz / 2));
            }
        }
        try out.append(alloc, .{
            .id = id,
            .name = label,
            .class = "",
            .sqdiff = best,
            .x = bx,
            .y = by,
        });
    }
    std.mem.sort(Candidate, out.items, {}, struct {
        fn less(_: void, a: Candidate, b: Candidate) bool {
            return a.sqdiff < b.sqdiff;
        }
    }.less);
    return out.toOwnedSlice(alloc);
}

/// 取一帧指定区域，缩到固定尺寸后减均值 + L2 归一化成特征向量。
/// feature 尺寸默认 48x48，与 formation_ui.regionFeature 同口径。
pub fn regionFeature(
    alloc: Allocator,
    img: *const vision.RgbaImage,
    region: Rect,
    feat_w: usize,
    feat_h: usize,
    out: *[]f32,
) !bool {
    const dim = feat_w * feat_h;
    if (out.*.len != dim) {
        if (out.*.len > 0) alloc.free(out.*);
        out.* = try alloc.alloc(f32, dim);
    }
    const vec = out.*;
    const iw: i32 = @intCast(img.width);
    const ih: i32 = @intCast(img.height);
    const x0 = @max(0, @min(region.x, iw));
    const y0 = @max(0, @min(region.y, ih));
    const x1 = @max(x0, @min(region.x + region.w, iw));
    const y1 = @max(y0, @min(region.y + region.h, ih));
    const rw = x1 - x0;
    const rh = y1 - y0;
    if (rw <= 0 or rh <= 0) return false;
    var idx: usize = 0;
    var j: usize = 0;
    while (j < feat_h) : (j += 1) {
        const ya = y0 + @divTrunc(@as(i32, @intCast(j)) * rh, @as(i32, @intCast(feat_h)));
        var yb = y0 + @divTrunc(@as(i32, @intCast(j + 1)) * rh, @as(i32, @intCast(feat_h)));
        if (yb <= ya) yb = @min(y1, ya + 1);
        var i: usize = 0;
        while (i < feat_w) : (i += 1) {
            const xa = x0 + @divTrunc(@as(i32, @intCast(i)) * rw, @as(i32, @intCast(feat_w)));
            var xb = x0 + @divTrunc(@as(i32, @intCast(i + 1)) * rw, @as(i32, @intCast(feat_w)));
            if (xb <= xa) xb = @min(x1, xa + 1);
            var sum: f32 = 0;
            var n: u32 = 0;
            var y = ya;
            while (y < yb and y < y1) : (y += 1) {
                var x = xa;
                while (x < xb and x < x1) : (x += 1) {
                    const p = img.pix[(@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4 ..][0..3];
                    sum += 0.299 * @as(f32, @floatFromInt(p[0])) + 0.587 * @as(f32, @floatFromInt(p[1])) + 0.114 * @as(f32, @floatFromInt(p[2]));
                    n += 1;
                }
            }
            vec[idx] = if (n > 0) sum / @as(f32, @floatFromInt(n)) else 0;
            idx += 1;
        }
    }
    var mean: f32 = 0;
    for (vec) |v| mean += v;
    mean /= @as(f32, @floatFromInt(dim));
    var norm2: f32 = 0;
    for (vec) |*v| {
        v.* -= mean;
        norm2 += v.* * v.*;
    }
    if (norm2 <= 1e-6) return false;
    const inv = 1.0 / @sqrt(norm2);
    for (vec) |*v| v.* *= inv;
    return true;
}

fn cosine(a: []const f32, b: []const f32) f32 {
    var dot: f32 = 0;
    for (a, b) |x, y| dot += x * y;
    return dot;
}

/// MaaFgo SERVANT_LIST_FEATURE_REGION (44,44,158,101) 换算成 158x158 内的相对比例：
/// 两边（卡面格子与头像模板）必须用同一比例裁内部头像区，否则文字/边框会把分数拉低。
pub const FaceRegion = struct {
    x0: f32 = 0.278, // 44/158（MaaFgo SERVANT_LIST_FEATURE_REGION）
    y0: f32 = 0.278,
    x1: f32 = 1.0,
    y1: f32 = 0.639,
};

fn applyRel(r: Rect, rel: FaceRegion) Rect {
    const w: i32 = @intFromFloat(@as(f32, @floatFromInt(r.w)) * (rel.x1 - rel.x0));
    const h: i32 = @intFromFloat(@as(f32, @floatFromInt(r.h)) * (rel.y1 - rel.y0));
    return .{
        .x = r.x + @as(i32, @intFromFloat(@as(f32, @floatFromInt(r.w)) * rel.x0)),
        .y = r.y + @as(i32, @intFromFloat(@as(f32, @floatFromInt(r.h)) * rel.y0)),
        .w = @max(1, w),
        .h = @max(1, h),
    };
}
/// 把模板图（先按 face_rel 裁内部头像区）缩到 feat_w x feat_h 后算特征。失败返回 false。
pub fn templateFeature(
    ctx: *const Ctx,
    alloc: Allocator,
    name: []const u8,
    rel: FaceRegion,
    feat_w: usize,
    feat_h: usize,
    out: *[]f32,
) !bool {
    const store = ctx.deps.templates orelse return false;
    const img = store.loadImage(name) catch return false;
    defer ctx.deps.allocator.free(img.pix);
    const crop = applyRel(.{ .x = 0, .y = 0, .w = @intCast(img.width), .h = @intCast(img.height) }, rel);
    return regionFeature(alloc, &img, crop, feat_w, feat_h, out);
}

pub const FeatureOptions = struct {
    rows: []const tables.ServantListRow,
    prefix: []const u8 = "servant_face/",
    crop: ?Rect = null,
    /// 内部头像区相对比例；卡面格子与模板两边统一，默认 MaaFgo (44,44,158,101)。
    face_region: FaceRegion = .{},
    feat_w: usize = 48,
    feat_h: usize = 48,
    threshold: f32 = 0.88,
    margin: f32 = 0.12,
};

/// 在当前帧的 region 内，用归一化特征从候选从者里识别。
/// 这是 fgo-mcp identify_servant 与各任务选人/核验共用的核心。
pub fn identifyByFeature(
    ctx: *const Ctx,
    alloc: Allocator,
    region: Rect,
    opts: FeatureOptions,
) !Result {
    const img = ctx.frame() orelse return .{ .reason = "no_frame" };
    const crop = applyRel(opts.crop orelse region, opts.face_region);
    var cell_feat: []f32 = &.{};
    defer if (cell_feat.len > 0) alloc.free(cell_feat);
    if (!try regionFeature(alloc, img, crop, opts.feat_w, opts.feat_h, &cell_feat)) {
        return .{ .reason = "empty_crop" };
    }
    var best = Candidate{ .id = "", .name = "", .class = "" };
    var second = Candidate{ .id = "", .name = "", .class = "" };
    best.cosine = -1;
    second.cosine = -1;
    var tf: []f32 = &.{};
    defer if (tf.len > 0) alloc.free(tf);
    for (opts.rows) |*row| {
        var it = std.mem.splitScalar(u8, row.images_raw, ',');
        while (it.next()) |stem| {
            if (stem.len == 0) continue;
            const name = std.fmt.allocPrint(alloc, "{s}{s}", .{ opts.prefix, stem }) catch continue;
            defer alloc.free(name);
            if (!try templateFeature(ctx, alloc, name, opts.face_region, opts.feat_w, opts.feat_h, &tf)) continue;
            const sc = cosine(cell_feat, tf);
            const cand = Candidate{
                .id = row.id,
                .name = row.name,
                .class = row.class,
                .cosine = sc,
                .x = crop.x + @divTrunc(crop.w, 2),
                .y = crop.y + @divTrunc(crop.h, 2),
            };
            if (sc > best.cosine) {
                second = best;
                best = cand;
            } else if (sc > second.cosine) {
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

test "templateNames 解析逗号分隔 stem" {
    const alloc = std.testing.allocator;
    const row = tables.ServantListRow{
        .id = "704000",
        .collection_no = 309,
        .name = "摩根",
        .class = "berserker",
        .rarity = 5,
        .images_raw = "f_7040000,f_7040001,f_7040300",
    };
    var names: std.ArrayList([]u8) = .empty;
    defer freeNames(alloc, &names);
    try std.testing.expectEqual(@as(usize, 3), templateNames(alloc, &row, &names));
    try std.testing.expectEqualStrings("servant_face/f_7040000", names.items[0]);
}