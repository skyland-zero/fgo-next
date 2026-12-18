//! 从者头像识别通用模块（2026-12-17）。
//!
//! 参考项目的两条路线都在这里固化，供 automation-mcp 与各自动化任务共用：
//!   - FGO-py getFieldServant / MaaFgo：模板缩放到格子尺寸 + SQDIFF_NORMED，
//!     分数越低越像；先按职阶/稀有度缩小候选，再取全局最优。
//!   - MaaFgo formation_action / inventory_scan_action 归一化特征：
//!     裁头像内部「眼部/面部特征区」SERVANT_LIST_FEATURE_REGION=(44,44,158,101)
//!     （相对 158x158 头像格），缩到 48x38、减均值 + L2 归一化后算彩色余弦相似度，
//!     并要求第一名明显优于第二名（margin）才认。该区域避开等级/锁/星级/COST 叠加层，
//!     对 CN 从者选择列表的密集 128px 小头像格同样成立。
//!
//! 本模块不引入新依赖：模板解码走 TemplateStore（stb），图鉴走 tables.ServantListRow。
//! 所有函数只读，不做任何点击。
//!
//! 真机校准（2026-12-17，MuMu 16384，1280x720）：
//!   - 从者强化/技能强化选择列表-密集模式（格子 128px，6 列）：Morgan f_7040003
//!     余弦 0.9679 @ cell (236,197)；同屏其他从者/其他灵基模板 <= 0.49。
//!   - 大图模式（格子 158px，5 列）：同一模板 0.9864 @ cell (266,200)。
//!   因此 task_enhance.selectServant 用本模块的颜色特征定位目标格，不再用整格 SQDIFF
//!   （整格匹配被等级/星级叠字污染，真身分数约 0.1~0.3 且背景存在 0.13 假匹配）。

const std = @import("std");
const context = @import("fgo_next").context;
const vision = @import("fgo_next").vision;
const tables = @import("tables.zig");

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

/// 从 ServantListRow 的 images_raw 构造模板名列表（servant_face_cn/<stem>）。
/// 返回数量；调用方持有 names 内存。
pub fn templateNames(alloc: Allocator, row: *const tables.ServantListRow, out: *std.ArrayList([]u8)) usize {
    var it = std.mem.splitScalar(u8, row.images_raw, ',');
    var n: usize = 0;
    while (it.next()) |stem| {
        if (stem.len == 0) continue;
        const name = std.fmt.allocPrint(alloc, "servant_face_cn/{s}", .{stem}) catch continue;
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
/// sizes 为空时用默认 {72,84,96,104,118,132,158}（旧选人路径保留给 MCP 调试）。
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
            // info.hit.x/y 是模板中心，info.x/y 是左上角。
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

pub const color_feature_w: usize = 48;
pub const color_feature_h: usize = 38;
pub const color_feature_len: usize = color_feature_w * color_feature_h * 3;

/// 头像格内的特征区（归一化比例）。默认取「眼部横带」：在 128x128 头像上为
/// (38,24)-(104,48)，避开顶部等级文字、左下锁标、底部星级，以及技能强化选人列表
/// 中央的「可以强化 / 1/1/1」叠字；同时保持双眼与刘海的区分力。
/// 真机实测（2026-12-17）：技能强化选人列表（有「可以强化」叠字）Morgan f_7040003
/// 余弦 0.9676，普通从者强化列表 0.9675，其他从者卡 ~0.18。
pub const FaceRegion = struct {
    x0: f32 = 38.0 / 128.0,
    y0: f32 = 24.0 / 128.0,
    x1: f32 = 104.0 / 128.0,
    y1: f32 = 48.0 / 128.0,
};
pub const maafgo_eye_region = FaceRegion{};

fn sampleBilinearRgb(src: []const u8, sw: usize, sh: usize, sx_in: f64, sy_in: f64, out: *[3]f32) void {
    const x = std.math.clamp(sx_in, 0, @as(f64, @floatFromInt(sw - 1)));
    const y = std.math.clamp(sy_in, 0, @as(f64, @floatFromInt(sh - 1)));
    const x0: usize = @intFromFloat(@floor(x));
    const y0: usize = @intFromFloat(@floor(y));
    const x1 = @min(x0 + 1, sw - 1);
    const y1 = @min(y0 + 1, sh - 1);
    const fx: f32 = @floatCast(x - @as(f64, @floatFromInt(x0)));
    const fy: f32 = @floatCast(y - @as(f64, @floatFromInt(y0)));
    const p00 = src[(y0 * sw + x0) * 4 ..][0..3];
    const p10 = src[(y0 * sw + x1) * 4 ..][0..3];
    const p01 = src[(y1 * sw + x0) * 4 ..][0..3];
    const p11 = src[(y1 * sw + x1) * 4 ..][0..3];
    for (0..3) |c| {
        const top = @as(f32, @floatFromInt(p00[c])) * (1 - fx) + @as(f32, @floatFromInt(p10[c])) * fx;
        const bot = @as(f32, @floatFromInt(p01[c])) * (1 - fx) + @as(f32, @floatFromInt(p11[c])) * fx;
        out[c] = top * (1 - fy) + bot * fy;
    }
}

/// 把源图矩形 (rx,ry,rw,rh)（浮点像素坐标）双线性缩到 48x38，拼接 RGB 后
/// 减全局均值 + L2 归一化写入 out（长度须为 color_feature_len）。
/// 等价于 MaaFgo _normalized_servant_list_feature 的 cv2.resize(48,38) 彩色向量。
pub fn fillColorFeatureRect(
    img: *const vision.RgbaImage,
    rx: f64,
    ry: f64,
    rw: f64,
    rh: f64,
    out: []f32,
) bool {
    if (out.len < color_feature_len or rw <= 0 or rh <= 0 or img.width == 0 or img.height == 0) return false;
    const sw: usize = img.width;
    const sh: usize = img.height;
    var idx: usize = 0;
    for (0..color_feature_h) |j| {
        const sy = ry + ((@as(f64, @floatFromInt(j)) + 0.5) * rh / @as(f64, color_feature_h)) - 0.5;
        for (0..color_feature_w) |i| {
            const sx = rx + ((@as(f64, @floatFromInt(i)) + 0.5) * rw / @as(f64, color_feature_w)) - 0.5;
            var px: [3]f32 = .{ 0, 0, 0 };
            sampleBilinearRgb(img.pix, sw, sh, sx, sy, &px);
            out[idx] = px[0];
            out[idx + 1] = px[1];
            out[idx + 2] = px[2];
            idx += 3;
        }
    }
    var mean: f32 = 0;
    for (out[0..color_feature_len]) |v| mean += v;
    mean /= @floatFromInt(color_feature_len);
    var norm2: f32 = 0;
    for (out[0..color_feature_len]) |*v| {
        v.* -= mean;
        norm2 += v.* * v.*;
    }
    if (norm2 <= 1e-6) return false;
    const inv = 1.0 / @sqrt(norm2);
    for (out[0..color_feature_len]) |*v| v.* *= inv;
    return true;
}

/// 从一帧里的头像格 (cell_x, cell_y, cell_w, cell_h) 提取 MaaFgo 眼部特征。
/// 格子与实际渲染尺寸无关：大图模式 158px、密集模式 128px 都按同一相对区域取样。
pub fn fillCellEyeFeature(
    img: *const vision.RgbaImage,
    cell_x: f64,
    cell_y: f64,
    cell_w: f64,
    cell_h: f64,
    out: []f32,
) bool {
    const rel = maafgo_eye_region;
    const rx = cell_x + cell_w * @as(f64, rel.x0);
    const ry = cell_y + cell_h * @as(f64, rel.y0);
    const rw = cell_w * (@as(f64, rel.x1) - @as(f64, rel.x0));
    const rh = cell_h * (@as(f64, rel.y1) - @as(f64, rel.y0));
    return fillColorFeatureRect(img, rx, ry, rw, rh, out);
}

/// 读取头像模板（servant_face_cn/f_*.png）并提取同口径的眼部特征。
pub fn fillTemplateEyeFeature(
    ctx: *const Ctx,
    alloc: Allocator,
    name: []const u8,
    out: []f32,
) bool {
    const store = ctx.deps.templates orelse return false;
    const img = store.loadImage(name) catch return false;
    defer alloc.free(img.pix);
    const iw: f64 = @floatFromInt(img.width);
    const ih: f64 = @floatFromInt(img.height);
    const rel = maafgo_eye_region;
    return fillColorFeatureRect(
        &img,
        iw * @as(f64, rel.x0),
        ih * @as(f64, rel.y0),
        iw * (@as(f64, rel.x1) - @as(f64, rel.x0)),
        ih * (@as(f64, rel.y1) - @as(f64, rel.y0)),
        out,
    );
}

/// 旧接口保留：按区域（裁剪后）生成彩色特征，写入动态分配的 out。
pub fn regionFeature(
    alloc: Allocator,
    img: *const vision.RgbaImage,
    region: Rect,
    feat_w: usize,
    feat_h: usize,
    out: *[]f32,
) !bool {
    _ = feat_w;
    _ = feat_h;
    const dim = color_feature_len;
    if (out.*.len != dim) {
        if (out.*.len > 0) alloc.free(out.*);
        out.* = try alloc.alloc(f32, dim);
    }
    return fillColorFeatureRect(
        img,
        @floatFromInt(region.x),
        @floatFromInt(region.y),
        @floatFromInt(region.w),
        @floatFromInt(region.h),
        out.*,
    );
}

fn cosine(a: []const f32, b: []const f32) f32 {
    var dot: f32 = 0;
    for (a, b) |x, y| dot += x * y;
    return dot;
}

pub const FeatureOptions = struct {
    rows: []const tables.ServantListRow,
    prefix: []const u8 = "servant_face_cn/",
    crop: ?Rect = null,
    /// 内部头像区相对比例；卡面格子与模板两边统一，默认 MaaFgo (44,44,158,101)。
    face_region: FaceRegion = maafgo_eye_region,
    feat_w: usize = color_feature_w,
    feat_h: usize = color_feature_h,
    threshold: f32 = 0.88,
    margin: f32 = 0.12,
};

/// 模板按 face_region 裁眼部特征区并生成颜色特征。
pub fn templateFeature(
    ctx: *const Ctx,
    alloc: Allocator,
    name: []const u8,
    rel: FaceRegion,
    feat_w: usize,
    feat_h: usize,
    out: *[]f32,
) !bool {
    _ = feat_w;
    _ = feat_h;
    const dim = color_feature_len;
    if (out.*.len != dim) {
        if (out.*.len > 0) alloc.free(out.*);
        out.* = try alloc.alloc(f32, dim);
    }
    const store = ctx.deps.templates orelse return false;
    const img = store.loadImage(name) catch return false;
    defer alloc.free(img.pix);
    const iw: f64 = @floatFromInt(img.width);
    const ih: f64 = @floatFromInt(img.height);
    return fillColorFeatureRect(
        &img,
        iw * @as(f64, rel.x0),
        ih * @as(f64, rel.y0),
        iw * (@as(f64, rel.x1) - @as(f64, rel.x0)),
        ih * (@as(f64, rel.y1) - @as(f64, rel.y0)),
        out.*,
    );
}

/// 在当前帧的 region 内（region 应为一个完整头像格方形区域），用归一化特征识别从者。
/// 这是 automation-mcp identify_servant 的调试核心；任务选人用 fillCellEyeFeature 扫描网格。
pub fn identifyByFeature(
    ctx: *const Ctx,
    alloc: Allocator,
    region: Rect,
    opts: FeatureOptions,
) !Result {
    const img = ctx.frame() orelse return .{ .reason = "no_frame" };
    const cell = opts.crop orelse region;
    const cell_feat: []f32 = try alloc.alloc(f32, color_feature_len);
    defer alloc.free(cell_feat);
    if (!fillCellEyeFeature(
        img,
        @floatFromInt(cell.x),
        @floatFromInt(cell.y),
        @floatFromInt(cell.w),
        @floatFromInt(cell.h),
        cell_feat,
    )) {
        return .{ .reason = "empty_crop" };
    }
    var best = Candidate{ .id = "", .name = "", .class = "" };
    var second = Candidate{ .id = "", .name = "", .class = "" };
    best.cosine = -1;
    second.cosine = -1;
    var tf: []f32 = try alloc.alloc(f32, color_feature_len);
    defer alloc.free(tf);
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
                .x = cell.x + @divTrunc(cell.w, 2),
                .y = cell.y + @divTrunc(cell.h, 2),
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
    try std.testing.expectEqualStrings("servant_face_cn/f_7040000", names.items[0]);
}
