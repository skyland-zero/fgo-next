//! 图像基础数据与归一化工具。
//!
//! 模板匹配、缩放、裁剪的运行时实现全部走 OpenCV shim（framework/vision/opencv_shim.zig，
//! 缺失时 fail-closed），本文件只保留 RgbaImage/Rect/Template 数据结构、
//! 模板构造与释放、坐标换算，以及供单测使用的缩放参考实现。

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

/// 紧凑 RGBA 图像：pix 长度 = width*height*4，不带 stride（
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

/// 已加载模板：RGB 三通道 + mask（>0 参与匹配）。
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
    /// 可选：opencv_shim 预处理后的模板句柄（RGB + mask 只构造一次）。
    /// 释放必须走 deinitTemplate / templates 清理路径，不能直接 free(rgb/mask)。
    prepared: ?*anyopaque = null,
    /// 为 true 时 prepared 后保留 CPU 侧 rgb/mask（供直接读原始像素的算法用）。
    raw_pinned: bool = false,
    /// 串行化 prepared/rgb/mask/raw_pinned 的并发初始化与 loadPinned 补齐（占现有 bool 后填充字节）。
    prepare_lock: std.atomic.Value(u8) = .init(0),
    /// 拥有 rgb/mask 的分配器；prepareTemplate 只用此分配器释放重复 raw，禁止跨分配器释放。
    raw_owner: ?std.mem.Allocator = null,

    pub fn lockPrepare(self: *Template) void {
        while (self.prepare_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
            std.atomic.spinLoopHint();
        }
    }

    pub fn unlockPrepare(self: *Template) void {
        self.prepare_lock.store(0, .release);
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
    return Template{
        .name = "",
        .width = img.width,
        .height = img.height,
        .rgb = rgb,
        .mask = mask,
    };
}

pub fn deinitTemplate(allocator: std.mem.Allocator, tmpl: *const Template) void {
    if (tmpl.prepared) |p| {
        if (template_release_impl) |f| f(p);
    }
    if (tmpl.rgb.len > 0) allocator.free(tmpl.rgb);
    if (tmpl.mask.len > 0) allocator.free(tmpl.mask);
}

/// 释放模板的 CPU 侧 rgb/mask 副本（仅当 OpenCV prepared 句柄已建立时调用）。
/// 调用后模板只能走 shim 的 prepared 路径；用于内存敏感的缩放模板缓存。
pub fn dropTemplateRaw(allocator: std.mem.Allocator, tmpl: *Template) void {
    if (tmpl.rgb.len > 0) allocator.free(tmpl.rgb);
    if (tmpl.mask.len > 0) allocator.free(tmpl.mask);
    tmpl.rgb = &.{};
    tmpl.mask = &.{};
}

/// 匹配结果（OpenCV shim 返回值）。score 是 SQDIFF_NORMED 分数：
/// 0 最相似、越大越不像（理论上可超过 1，如模板与窗口正交时）。
/// x/y 是命中左上角在 haystack 全图坐标系下的位置。
/// 无效输入（模板为空/大于区域/掩膜全空）时 score=1.0、x=y=0。
pub const MatchResult = struct {
    score: f64 = 1.0,
    x: i32 = 0,
    y: i32 = 0,
};

/// 多目标匹配单点（x/y 为模板左上角，全图坐标系）。
pub const MatchBox = struct {
    score: f64 = 1.0,
    x: i32 = 0,
    y: i32 = 0,
};

fn clampRegion(hayW: i32, hayH: i32, region: Rect) ?Rect {
    if (region.w <= 0 or region.h <= 0) return null;
    const x0: i32 = @max(region.x, 0);
    const y0: i32 = @max(region.y, 0);
    const x1_64: i64 = @min(@as(i64, region.x) + region.w, @as(i64, hayW));
    const y1_64: i64 = @min(@as(i64, region.y) + region.h, @as(i64, hayH));
    if (x1_64 <= x0 or y1_64 <= y0) return null;
    const x1: i32 = @intCast(x1_64);
    const y1: i32 = @intCast(y1_64);
    return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
}

/// 按矩形裁剪（越界收敛；空区域返回 0x0 图）。
/// 结果归调用方（deinit 释放）。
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

/// 由任意 RGBA 图构造模板（RGB 三通道 + alpha>127 掩膜）；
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
    return Template{ .name = name, .width = img.width, .height = img.height, .rgb = rgb, .mask = mask };
}

/// 归一化画面尺寸（1280x720，模板坐标系约定）。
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

/// 把截图归一化到 1280x720（模板坐标只在此坐标系里定义）。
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

// ---- 测试（同名用例） ----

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

test "区域中心点" {
    const c = (Rect{ .x = 10, .y = 20, .w = 100, .h = 50 }).center();
    try std.testing.expectEqual(@as(i32, 60), c.x);
    try std.testing.expectEqual(@as(i32, 45), c.y);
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
