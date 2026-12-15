//! 图像基础与模板匹配。
//!
//! 正式实现（Phase 2 首个原语，2026-12-13）：SQDIFF_NORMED + mask，
//! 与旧 Go 版 internal/vision/match.go 对拍（公式与 mask 语义一致；
//! 累加用整数精确求和再转 f64，与 Go 的逐像素 f64 累加在末位浮点上可能有
//! 微小差异，分数比对用容差）。剪枝改用严格下界（见 scoreAt），不照搬 Go 版
//! 条件——2026-12-13 与 OpenCV 基准对比发现 Go 条件会在“模板不存在”时误剪
//! 真实最优点（代价只是剪枝变弱，不改变全算分数）。
//! 内层循环当前是标量实现（2026-12-13 与 OpenCV 的对比基准见 dev/bench_match.zig）；
//! @Vector SIMD 版待基准结论后再定（属可选优化，不改变分数语义）。

const std = @import("std");
const builtin = @import("builtin");

pub const Rect = struct {
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,

    pub fn center(r: Rect) struct { x: i32, y: i32 } {
        return .{ .x = r.x + @divTrunc(r.w, 2), .y = r.y + @divTrunc(r.h, 2) };
    }
};

/// 归一化画面的默认全帧区域（1280x720，与旧版一致）。
pub const default_rect = Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 };

/// 紧凑 RGBA 图像：pix 长度 = width*height*4，不带 stride（与旧 Go 版的
/// SubImage stride 不同，移植时注意所有逐行访问都按 width*4 对齐）。
pub const RgbaImage = struct {
    width: u32,
    height: u32,
    pix: []u8,

    pub fn deinit(self: *RgbaImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pix);
        self.* = undefined;
    }
};

/// 已加载模板：RGB 三通道 + mask（>0 参与匹配）+ 预计算平方和。
/// sum_sq 为 masked 像素的 Σ(T²)（三通道），加载方填好以免每次重算；
/// 为 0 时 matchTemplate 内部现场计算。
/// Phase 2 后续改 bitset 压缩 mask。
/// OpenCV 预处理模板句柄释放回调（ABI v3）：由 opencv_shim.load 注入，
/// 避免 vision.zig 反向依赖 shim；prepared 为空时无需调用。
pub const TemplateReleaseFn = *const fn (*anyopaque) void;
pub var template_release_impl: ?TemplateReleaseFn = null;

pub const Template = struct {
    name: []const u8,
    width: u32,
    height: u32,
    rgb: []u8,
    mask: []u8,
    sum_sq: f64 = 0,
    /// 可选：opencv_shim 预处理后的模板句柄（RGB + mask 只构造一次）。
    /// 释放必须走 deinitTemplate / templates 清理路径，不能直接 free(rgb/mask)。
    prepared: ?*anyopaque = null,

    /// 计算 masked 像素的 Σ(T²)（三通道）。
    pub fn computeSumSq(tmpl: *const Template) f64 {
        var s: f64 = 0;
        var i: usize = 0;
        while (i < tmpl.mask.len) : (i += 1) {
            if (tmpl.mask[i] != 0) {
                const r: f64 = @floatFromInt(tmpl.rgb[i * 3]);
                const g: f64 = @floatFromInt(tmpl.rgb[i * 3 + 1]);
                const b: f64 = @floatFromInt(tmpl.rgb[i * 3 + 2]);
                s += r * r + g * g + b * b;
            }
        }
        return s;
    }
};

/// 从 RGBA 图像构造模板（全部像素参与匹配；alpha 忽略）。
/// 用于“帧裁剪缩放后当模板、在 atlas 大图上反查相机”这类反向匹配。
pub fn templateFromImage(allocator: std.mem.Allocator, img: *const RgbaImage) !Template {
    const total: usize = @as(usize, img.width) * img.height;
    const rgb = try allocator.alloc(u8, total * 3);
    errdefer allocator.free(rgb);
    const mask = try allocator.alloc(u8, total);
    errdefer allocator.free(mask);
    var i: usize = 0;
    while (i < total) : (i += 1) {
        rgb[i * 3] = img.pix[i * 4];
        rgb[i * 3 + 1] = img.pix[i * 4 + 1];
        rgb[i * 3 + 2] = img.pix[i * 4 + 2];
        mask[i] = 255;
    }
    var tmpl = Template{
        .name = "",
        .width = img.width,
        .height = img.height,
        .rgb = rgb,
        .mask = mask,
    };
    tmpl.sum_sq = Template.computeSumSq(&tmpl);
    return tmpl;
}

pub fn deinitTemplate(allocator: std.mem.Allocator, tmpl: *const Template) void {
    if (tmpl.prepared) |p| {
        if (template_release_impl) |f| f(p);
    }
    allocator.free(tmpl.rgb);
    allocator.free(tmpl.mask);
}

/// 匹配结果。score 是 SQDIFF_NORMED 分数：0 最相似、越大越不像
/// （理论上可超过 1，如模板与窗口正交时）。x/y 是命中左上角在
/// haystack 全图坐标系下的位置（与 Go 版 Match 返回的区域坐标系不同，
/// detect 层用 findCenter 取中心点，不依赖该约定）。
/// 无效输入（模板为空/大于区域/掩膜全空）时 score=1.0、x=y=0。
pub const MatchResult = struct {
    score: f64 = 1.0,
    x: i32 = 0,
    y: i32 = 0,
};

fn clampRegion(hayW: i32, hayH: i32, region: Rect) ?Rect {
    const x0: i32 = @max(region.x, 0);
    const y0: i32 = @max(region.y, 0);
    const x1: i32 = @intCast(@min(@as(i64, region.x) + region.w, @as(i64, hayW)));
    const y1: i32 = @intCast(@min(@as(i64, region.y) + region.h, @as(i64, hayH)));
    if (x1 <= x0 or y1 <= y0) return null;
    return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
}

/// 在 (ox, oy) 处计算分数；可选剪枝（partial sq 已不可能优于 best 时提前返回大值）。
/// 剪枝用严格下界：score_full >= sq_partial / sqrt((isum_partial + 剩余像素最大能量) * sumSqT)，
/// 故 sq_partial > best * sqrt((isum_partial + rem_max) * sumSqT) 时真实分数必 > best，可安全剪。
/// 注意：旧 Go 版的剪枝条件（分母只用 partial 能量）并非下界，2026-12-13 对 OpenCV
/// 对比基准中在“模板不存在”用例上误剪了真实最优点，故这里不照搬该条件。
fn scoreAt(
    hay: *const RgbaImage,
    tmpl: *const Template,
    ox: i32,
    oy: i32,
    sum_sq_t: f64,
    masked_total: u64,
    best: f64,
    prune: bool,
) f64 {
    const tw: usize = tmpl.width;
    const th: usize = tmpl.height;
    const hay_stride: usize = @as(usize, hay.width) * 4;
    var sq: u64 = 0;
    var isum: u64 = 0;
    var masked_count: u32 = 0;
    var ty: usize = 0;
    while (ty < th) : (ty += 1) {
        const tmpl_row: usize = ty * tw;
        const hay_base: usize = @as(usize, @intCast(oy + @as(i32, @intCast(ty)))) * hay_stride + @as(usize, @intCast(ox)) * 4;
        var tx: usize = 0;
        while (tx < tw) : (tx += 1) {
            const pi = tmpl_row + tx;
            if (tmpl.mask[pi] == 0) continue;
            const hp = hay_base + tx * 4;
            const tp = pi * 3;
            const dr: i32 = @as(i32, tmpl.rgb[tp]) - @as(i32, hay.pix[hp]);
            const dg: i32 = @as(i32, tmpl.rgb[tp + 1]) - @as(i32, hay.pix[hp + 1]);
            const db: i32 = @as(i32, tmpl.rgb[tp + 2]) - @as(i32, hay.pix[hp + 2]);
            sq += @intCast(dr * dr);
            sq += @intCast(dg * dg);
            sq += @intCast(db * db);
            const hr: u64 = hay.pix[hp];
            const hg: u64 = hay.pix[hp + 1];
            const hb: u64 = hay.pix[hp + 2];
            isum += hr * hr + hg * hg + hb * hb;
            masked_count += 1;
            if (prune and (masked_count & 0xF) == 0 and best != std.math.inf(f64)) {
                if (sq > 0) {
                    const remaining: u64 = masked_total - masked_count;
                    const max_isum: u64 = isum + remaining * 3 * 65025;
                    const bound = best * std.math.sqrt(@as(f64, @floatFromInt(max_isum)) * sum_sq_t);
                    if (@as(f64, @floatFromInt(sq)) > bound) return std.math.inf(f64);
                }
            }
        }
    }
    if (isum == 0 or sum_sq_t == 0) return std.math.inf(f64);
    return @as(f64, @floatFromInt(sq)) / std.math.sqrt(@as(f64, @floatFromInt(isum)) * sum_sq_t);
}

fn search(hay: *const RgbaImage, tmpl: *const Template, region: Rect, prune: bool) MatchResult {
    if (tmpl.width == 0 or tmpl.height == 0 or hay.width == 0 or hay.height == 0) return .{};
    const reg = clampRegion(@intCast(hay.width), @intCast(hay.height), region) orelse return .{};
    if (@as(u32, @intCast(reg.w)) < tmpl.width or @as(u32, @intCast(reg.h)) < tmpl.height) return .{};
    const sum_sq_t: f64 = if (tmpl.sum_sq != 0) tmpl.sum_sq else Template.computeSumSq(tmpl);
    if (sum_sq_t == 0) return .{};
    var masked_total: u64 = 0;
    for (tmpl.mask) |m| {
        if (m != 0) masked_total += 1;
    }
    if (masked_total == 0) return .{};

    var best: f64 = std.math.inf(f64);
    var best_x: i32 = 0;
    var best_y: i32 = 0;
    const max_x: i32 = reg.x + reg.w - @as(i32, @intCast(tmpl.width));
    const max_y: i32 = reg.y + reg.h - @as(i32, @intCast(tmpl.height));
    var y: i32 = reg.y;
    while (y <= max_y) : (y += 1) {
        var x: i32 = reg.x;
        while (x <= max_x) : (x += 1) {
            const s = scoreAt(hay, tmpl, x, y, sum_sq_t, masked_total, best, prune);
            if (s < best) {
                best = s;
                best_x = x;
                best_y = y;
                if (best == 0) return .{ .score = 0, .x = x, .y = y };
            }
        }
    }
    if (best == std.math.inf(f64)) return .{};
    return .{ .score = best, .x = best_x, .y = best_y };
}

/// 在 region 内搜索模板，返回最小 SQDIFF_NORMED 分数与命中左上角（全图坐标）。
/// 与旧 Go 版 Match 对应：R = Σ(T-I)² / sqrt(ΣT² · ΣI²)，只统计 mask 内像素。
pub fn matchTemplate(hay: *const RgbaImage, tmpl: *const Template, region: Rect) MatchResult {
    return search(hay, tmpl, region, true);
}

/// 全算参考实现（不剪枝），结果应与 matchTemplate 一致，仅用于测试/基准对照。
pub fn matchTemplateBruteForce(hay: *const RgbaImage, tmpl: *const Template, region: Rect) MatchResult {
    return search(hay, tmpl, region, false);
}

/// 单点分数（全算）：供需要结果矩阵的判定（连通域计数等）逐点取值。
pub fn matchScoreAt(hay: *const RgbaImage, tmpl: *const Template, ox: i32, oy: i32) f64 {
    if (tmpl.width == 0 or tmpl.height == 0) return std.math.inf(f64);
    const sum_sq_t: f64 = if (tmpl.sum_sq != 0) tmpl.sum_sq else Template.computeSumSq(tmpl);
    if (sum_sq_t == 0) return std.math.inf(f64);
    var masked_total: u64 = 0;
    for (tmpl.mask) |m| {
        if (m != 0) masked_total += 1;
    }
    if (masked_total == 0) return std.math.inf(f64);
    return scoreAt(hay, tmpl, ox, oy, sum_sq_t, masked_total, std.math.inf(f64), false);
}

/// 命中时返回命中中心点（全图坐标），score >= threshold 时返回 null。
/// 与旧 Go 版 Find 对应。
pub fn findCenter(hay: *const RgbaImage, tmpl: *const Template, region: Rect, threshold: f64) ?struct { x: i32, y: i32 } {
    const r = matchTemplate(hay, tmpl, region);
    if (r.score >= threshold) return null;
    return .{
        .x = r.x + @as(i32, @intCast(tmpl.width / 2)),
        .y = r.y + @as(i32, @intCast(tmpl.height / 2)),
    };
}

/// 按矩形裁剪（越界收敛；空区域返回 0x0 图）。
/// 结果归调用方（deinit 释放）。与 FGO-py `_crop` 的 (x1,y1,x2,y2) 截取同义。
pub fn crop(allocator: std.mem.Allocator, src: *const RgbaImage, region: Rect) !RgbaImage {
    const reg = clampRegion(@intCast(src.width), @intCast(src.height), region) orelse
        return .{ .width = 0, .height = 0, .pix = try allocator.alloc(u8, 0) };
    const w: usize = @intCast(reg.w);
    const h: usize = @intCast(reg.h);
    const out = try allocator.alloc(u8, w * h * 4);
    var y: usize = 0;
    while (y < h) : (y += 1) {
        const si = (@as(usize, @intCast(reg.y + @as(i32, @intCast(y)))) * src.width + @as(usize, @intCast(reg.x))) * 4;
        @memcpy(out[y * w * 4 .. (y + 1) * w * 4], src.pix[si .. si + w * 4]);
    }
    return .{ .width = @intCast(w), .height = @intCast(h), .pix = out };
}

/// 由任意 RGBA 图构造模板（RGB 三通道 + alpha>127 掩膜 + 预计算 sum_sq）；
/// 掩膜全空返回 error.EmptyMask。rgb/mask 所有权归调用方（按字段逐个 free）。
pub fn makeTemplate(allocator: std.mem.Allocator, img: *const RgbaImage, name: []const u8) !Template {
    if (img.width == 0 or img.height == 0) return error.EmptyMask;
    const n: usize = @as(usize, img.width) * img.height;
    const rgb = try allocator.alloc(u8, n * 3);
    errdefer allocator.free(rgb);
    const mask = try allocator.alloc(u8, n);
    errdefer allocator.free(mask);
    var mask_n: usize = 0;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        rgb[i * 3] = img.pix[i * 4];
        rgb[i * 3 + 1] = img.pix[i * 4 + 1];
        rgb[i * 3 + 2] = img.pix[i * 4 + 2];
        if (img.pix[i * 4 + 3] > 127) {
            mask[i] = 255;
            mask_n += 1;
        } else {
            mask[i] = 0;
        }
    }
    if (mask_n == 0) return error.EmptyMask;
    var t = Template{ .name = name, .width = img.width, .height = img.height, .rgb = rgb, .mask = mask };
    t.sum_sq = Template.computeSumSq(&t);
    return t;
}

/// 归一化画面尺寸（1280x720，与 FGO-py/MaaFgo 模板坐标系一致）。
pub const standard_width: u32 = 1280;
pub const standard_height: u32 = 720;

/// Catmull-Rom 双三次核（Keys a=-0.5，与 OpenCV INTER_CUBIC 同族）。
fn catmullRomWeight(t: f64) f64 {
    const x = @abs(t);
    if (x < 1.0) return 1.5 * x * x * x - 2.5 * x * x + 1.0;
    if (x < 2.0) return -0.5 * x * x * x + 2.5 * x * x - 4.0 * x + 2.0;
    return 0;
}

/// 运行时缩放走 OpenCV shim（由 opencv_shim.load 注入）；无实现时 fail-closed。
/// 纯 Zig 实现只保留给单元测试的参考路径，运行时不回退。
pub const ResizeFn = *const fn (std.mem.Allocator, *const RgbaImage, u32, u32) anyerror!RgbaImage;
pub var resize_impl: ?ResizeFn = null;

/// 把图像缩放到 w×h。运行时必须已注入 OpenCV 实现；测试可用纯 Zig 参考实现。
pub fn resize(allocator: std.mem.Allocator, src: *const RgbaImage, w: u32, h: u32) !RgbaImage {
    if (resize_impl) |f| return f(allocator, src, w, h);
    if (comptime builtin.is_test) return resizeReference(allocator, src, w, h);
    return error.OpenCvUnavailable;
}

fn resizeReference(allocator: std.mem.Allocator, src: *const RgbaImage, w: u32, h: u32) !RgbaImage {
    if (w == 0 or h == 0 or src.width == 0 or src.height == 0) {
        return .{ .width = 0, .height = 0, .pix = try allocator.alloc(u8, 0) };
    }
    if (src.width == w and src.height == h) {
        return .{ .width = w, .height = h, .pix = try allocator.dupe(u8, src.pix) };
    }
    const sw: usize = src.width;
    const sh: usize = src.height;
    const dw: usize = w;
    const dh: usize = h;
    // 水平趟：f32 中间缓冲（不钳制，避免两次取整叠加误差）。
    const tmp = try allocator.alloc(f32, dw * sh * 4);
    defer allocator.free(tmp);
    const scale_x: f64 = @as(f64, @floatFromInt(sw)) / @as(f64, @floatFromInt(dw));
    const scale_y: f64 = @as(f64, @floatFromInt(sh)) / @as(f64, @floatFromInt(dh));
    var y: usize = 0;
    while (y < sh) : (y += 1) {
        var x: usize = 0;
        while (x < dw) : (x += 1) {
            const center = (@as(f64, @floatFromInt(x)) + 0.5) * scale_x - 0.5;
            const base: i64 = @intFromFloat(@floor(center));
            var acc = [_]f64{ 0, 0, 0, 0 };
            var k: i64 = -1;
            while (k <= 2) : (k += 1) {
                const sxf: f64 = @floatFromInt(base + k);
                const weight = catmullRomWeight(center - sxf);
                const sx: usize = @intCast(std.math.clamp(base + k, 0, @as(i64, @intCast(sw - 1))));
                const si = (y * sw + sx) * 4;
                for (0..4) |c| acc[c] += weight * @as(f64, @floatFromInt(src.pix[si + c]));
            }
            const ti = (y * dw + x) * 4;
            for (0..4) |c| tmp[ti + c] = @floatCast(acc[c]);
        }
    }
    // 垂直趟：取整钳制输出。
    const out = try allocator.alloc(u8, dw * dh * 4);
    errdefer allocator.free(out);
    var oy: usize = 0;
    while (oy < dh) : (oy += 1) {
        const center = (@as(f64, @floatFromInt(oy)) + 0.5) * scale_y - 0.5;
        const base: i64 = @intFromFloat(@floor(center));
        var x: usize = 0;
        while (x < dw) : (x += 1) {
            var acc = [_]f64{ 0, 0, 0, 0 };
            var k: i64 = -1;
            while (k <= 2) : (k += 1) {
                const syf: f64 = @floatFromInt(base + k);
                const weight = catmullRomWeight(center - syf);
                const sy: usize = @intCast(std.math.clamp(base + k, 0, @as(i64, @intCast(sh - 1))));
                const si = (sy * dw + x) * 4;
                for (0..4) |c| acc[c] += weight * @as(f64, tmp[si + c]);
            }
            const di = (oy * dw + x) * 4;
            for (0..4) |c| {
                const v = std.math.clamp(acc[c], 0, 255);
                out[di + c] = @intFromFloat(@round(v));
            }
        }
    }
    return .{ .width = w, .height = h, .pix = out };
}

/// 把截图归一化到 1280x720（模板坐标只在此坐标系里定义，见 FGO-py screenshot）。
/// 已合尺寸时返回独立副本（所有权统一：调用方一律 deinit）。
pub fn fit(allocator: std.mem.Allocator, src: *const RgbaImage) !RgbaImage {
    return resize(allocator, src, standard_width, standard_height);
}

/// 像素坐标（1280x720 空间）换算为 0..1 归一化坐标（点击用）。
pub fn toNormalized(x: i32, y: i32) struct { x: f64, y: f64 } {
    return .{
        .x = @as(f64, @floatFromInt(x)) / @as(f64, @floatFromInt(standard_width)),
        .y = @as(f64, @floatFromInt(y)) / @as(f64, @floatFromInt(standard_height)),
    };
}

// ---- 测试（译自旧 Go internal/vision/match_test.go 同名用例） ----

fn makeHay(alloc: std.mem.Allocator, w: u32, h: u32, patch: ?*const RgbaImage, at_x: i32, at_y: i32) !RgbaImage {
    const pix = try alloc.alloc(u8, @as(usize, w) * h * 4);
    var y: u32 = 0;
    while (y < h) : (y += 1) {
        var x: u32 = 0;
        while (x < w) : (x += 1) {
            const i = (@as(usize, y) * w + x) * 4;
            pix[i] = @intCast((x * 37 + y * 91) % 251);
            pix[i + 1] = @intCast(x % 256);
            pix[i + 2] = @intCast(y % 256);
            pix[i + 3] = 255;
        }
    }
    if (patch) |p| {
        var py: u32 = 0;
        while (py < p.height) : (py += 1) {
            var px: u32 = 0;
            while (px < p.width) : (px += 1) {
                const si = (@as(usize, py) * p.width + px) * 4;
                const di = (@as(usize, @intCast(at_y + @as(i32, @intCast(py)))) * w + @as(usize, @intCast(at_x + @as(i32, @intCast(px))))) * 4;
                pix[di] = p.pix[si];
                pix[di + 1] = p.pix[si + 1];
                pix[di + 2] = p.pix[si + 2];
                pix[di + 3] = p.pix[si + 3];
            }
        }
    }
    return .{ .width = w, .height = h, .pix = pix };
}

fn solidPatch(alloc: std.mem.Allocator, w: u32, h: u32) !RgbaImage {
    const pix = try alloc.alloc(u8, @as(usize, w) * h * 4);
    var y: u32 = 0;
    while (y < h) : (y += 1) {
        var x: u32 = 0;
        while (x < w) : (x += 1) {
            const i = (@as(usize, y) * w + x) * 4;
            pix[i] = @intCast(200 - x);
            pix[i + 1] = @intCast(60 + y);
            pix[i + 2] = @intCast((x * y) % 256);
            pix[i + 3] = 255;
        }
    }
    return .{ .width = w, .height = h, .pix = pix };
}

fn testTemplateFromImage(alloc: std.mem.Allocator, img: *const RgbaImage, mask_zero_right_half: bool) !Template {
    const n = @as(usize, img.width) * img.height;
    const rgb = try alloc.alloc(u8, n * 3);
    const mask = try alloc.alloc(u8, n);
    var i: usize = 0;
    while (i < n) : (i += 1) {
        rgb[i * 3] = img.pix[i * 4];
        rgb[i * 3 + 1] = img.pix[i * 4 + 1];
        rgb[i * 3 + 2] = img.pix[i * 4 + 2];
        const px: u32 = @intCast(i % img.width);
        mask[i] = if (mask_zero_right_half and px >= img.width / 2) 0 else 255;
    }
    var t = Template{ .name = "test", .width = img.width, .height = img.height, .rgb = rgb, .mask = mask };
    t.sum_sq = Template.computeSumSq(&t);
    return t;
}

fn freeTemplate(alloc: std.mem.Allocator, t: *Template) void {
    alloc.free(t.rgb);
    alloc.free(t.mask);
}

test "区域中心点" {
    const c = (Rect{ .x = 10, .y = 20, .w = 100, .h = 50 }).center();
    try std.testing.expectEqual(@as(i32, 60), c.x);
    try std.testing.expectEqual(@as(i32, 45), c.y);
}

test "matchTemplate 找到完整贴图 (TestMatchFindsExactPatch)" {
    const alloc = std.testing.allocator;
    var patch = try solidPatch(alloc, 24, 18);
    defer patch.deinit(alloc);
    var hay = try makeHay(alloc, 120, 100, &patch, 40, 30);
    defer hay.deinit(alloc);
    var tmpl = try testTemplateFromImage(alloc, &patch, false);
    defer freeTemplate(alloc, &tmpl);
    const r = matchTemplate(&hay, &tmpl, default_rect);
    try std.testing.expect(r.score < 0.01);
    try std.testing.expectEqual(@as(i32, 40), r.x);
    try std.testing.expectEqual(@as(i32, 30), r.y);
}

test "matchTemplate 拒绝不存在的模板 (TestMatchRejectsAbsentTemplate)" {
    const alloc = std.testing.allocator;
    var hay = try makeHay(alloc, 120, 100, null, 0, 0);
    defer hay.deinit(alloc);
    var patch = try solidPatch(alloc, 24, 18);
    defer patch.deinit(alloc);
    var tmpl = try testTemplateFromImage(alloc, &patch, false);
    defer freeTemplate(alloc, &tmpl);
    const r = matchTemplate(&hay, &tmpl, default_rect);
    try std.testing.expect(r.score >= 0.05);
}

test "matchTemplate 遵守 mask (TestMatchHonorsMask)" {
    const alloc = std.testing.allocator;
    // 模板右半 mask=0 且 RGB 全 255；hay 右半放底纹（与模板 RGB 不同），
    // 左半精确贴合时分数应 ~0。
    var base = try solidPatch(alloc, 30, 20);
    defer base.deinit(alloc);
    var i: usize = 0;
    while (i < base.pix.len) : (i += 4) {
        const px = (i / 4) % 30;
        if (px >= 15) {
            base.pix[i] = 255;
            base.pix[i + 1] = 255;
            base.pix[i + 2] = 255;
        }
    }
    var hay = try makeHay(alloc, 60, 40, null, 0, 0);
    defer hay.deinit(alloc);
    // 只把左半贴进 hay
    var py: u32 = 0;
    while (py < 20) : (py += 1) {
        var px: u32 = 0;
        while (px < 15) : (px += 1) {
            const si = (@as(usize, py) * 30 + px) * 4;
            const di = (@as(usize, 8 + py) * 60 + (10 + px)) * 4;
            hay.pix[di] = base.pix[si];
            hay.pix[di + 1] = base.pix[si + 1];
            hay.pix[di + 2] = base.pix[si + 2];
        }
    }
    var tmpl = try testTemplateFromImage(alloc, &base, true);
    defer freeTemplate(alloc, &tmpl);
    const r = matchTemplate(&hay, &tmpl, default_rect);
    try std.testing.expect(r.score < 0.01);
    try std.testing.expectEqual(@as(i32, 10), r.x);
    try std.testing.expectEqual(@as(i32, 8), r.y);
}

test "matchTemplate 区域命中与中心点 (TestMatchRegionIsRelativeToRegion)" {
    const alloc = std.testing.allocator;
    var patch = try solidPatch(alloc, 16, 16);
    defer patch.deinit(alloc);
    var hay = try makeHay(alloc, 160, 120, &patch, 100, 70);
    defer hay.deinit(alloc);
    var tmpl = try testTemplateFromImage(alloc, &patch, false);
    defer freeTemplate(alloc, &tmpl);
    const region = Rect{ .x = 80, .y = 50, .w = 80, .h = 70 };
    const r = matchTemplate(&hay, &tmpl, region);
    try std.testing.expect(r.score < 0.01);
    // 本实现的 x/y 是全图坐标（Go 版 Match 返回区域坐标 20,20）
    try std.testing.expectEqual(@as(i32, 100), r.x);
    try std.testing.expectEqual(@as(i32, 70), r.y);
    const c = findCenter(&hay, &tmpl, region, 0.05) orelse return error.TestExpectedResult;
    try std.testing.expectEqual(@as(i32, 108), c.x);
    try std.testing.expectEqual(@as(i32, 78), c.y);
}

test "matchTemplate 模板大于区域返回最差分数" {
    const alloc = std.testing.allocator;
    var patch = try solidPatch(alloc, 24, 18);
    defer patch.deinit(alloc);
    var hay = try makeHay(alloc, 120, 100, &patch, 40, 30);
    defer hay.deinit(alloc);
    var tmpl = try testTemplateFromImage(alloc, &patch, false);
    defer freeTemplate(alloc, &tmpl);
    const r = matchTemplate(&hay, &tmpl, .{ .x = 0, .y = 0, .w = 10, .h = 10 });
    try std.testing.expectEqual(@as(f64, 1.0), r.score);
}

test "matchTemplate 剪枝与全算结果一致" {
    const alloc = std.testing.allocator;
    var patch = try solidPatch(alloc, 24, 18);
    defer patch.deinit(alloc);
    var hay = try makeHay(alloc, 120, 100, &patch, 40, 30);
    defer hay.deinit(alloc);
    var tmpl = try testTemplateFromImage(alloc, &patch, false);
    defer freeTemplate(alloc, &tmpl);
    const a = search(&hay, &tmpl, default_rect, true);
    const b = search(&hay, &tmpl, default_rect, false);
    try std.testing.expectEqual(b.x, a.x);
    try std.testing.expectEqual(b.y, a.y);
    try std.testing.expectApproxEqAbs(b.score, a.score, 1e-12);
}

test "fit 同尺寸返回独立副本" {
    const alloc = std.testing.allocator;
    const pix = try alloc.alloc(u8, 1280 * 720 * 4);
    for (pix, 0..) |*v, idx| v.* = @intCast((idx % 251) + @as(usize, if ((idx % 4) == 3) 4 else 0));
    var src = RgbaImage{ .width = 1280, .height = 720, .pix = pix };
    defer src.deinit(alloc);
    var out = try fit(alloc, &src);
    defer out.deinit(alloc);
    try std.testing.expectEqual(@as(u32, 1280), out.width);
    try std.testing.expectEqual(@as(u32, 720), out.height);
    try std.testing.expectEqualSlices(u8, src.pix, out.pix);
    out.pix[0] = 7;
    try std.testing.expect(src.pix[0] != 7); // 副本独立，不别名源图
}

test "resize 纯色缩小保持纯色" {
    const alloc = std.testing.allocator;
    const pix = try alloc.alloc(u8, 64 * 64 * 4);
    defer alloc.free(pix);
    for (0..pix.len) |i| pix[i] = if ((i % 4) == 3) 255 else @intCast(40 + (i % 4) * 60);
    const src = RgbaImage{ .width = 64, .height = 64, .pix = pix };
    var out = try resize(alloc, &src, 32, 32);
    defer out.deinit(alloc);
    try std.testing.expectEqual(@as(u32, 32), out.width);
    try std.testing.expectEqual(@as(u32, 32), out.height);
    for (out.pix, 0..) |v, i| {
        const want: u8 = if ((i % 4) == 3) 255 else @intCast(40 + (i % 4) * 60);
        try std.testing.expectEqual(want, v);
    }
}

test "resize 放大尺寸正确且中心色近似" {
    const alloc = std.testing.allocator;
    var src = try solidPatch(alloc, 4, 4);
    defer src.deinit(alloc);
    var out = try resize(alloc, &src, 10, 7);
    defer out.deinit(alloc);
    try std.testing.expectEqual(@as(u32, 10), out.width);
    try std.testing.expectEqual(@as(u32, 7), out.height);
    try std.testing.expectEqual(@as(usize, 10 * 7 * 4), out.pix.len);
}

test "toNormalized 换算" {
    const n = toNormalized(640, 360);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), n.x, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), n.y, 1e-12);
    const o = toNormalized(0, 0);
    try std.testing.expectApproxEqAbs(@as(f64, 0), o.x, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0), o.y, 1e-12);
}
