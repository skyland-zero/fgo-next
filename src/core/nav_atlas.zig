//! 章节地图相机定位（2026-12-13）：帧中心裁剪 → 0.3 缩放 → 在 atlas 上反查。
//!
//! 来源：FGO-py `Detect.findMapCamera`（`fgoDetect.py`）与旧 Go
//! `FindMapCamera`。atlas 模板来自 FGO-py（AGPL-3.0，见
//! assets/templates/README.md），坐标体系与 `places.tsv` 一致。
//!
//! 识别走裁剪 OpenCV shim（生产纪律：DLL 缺失 fail-closed，不回退纯 Zig）。
//! 每次 locate 复用同一个 atlas Matcher，只重建 264×96 的小模板。

const std = @import("std");
const vision = @import("../vision.zig");
const templates_mod = @import("../templates.zig");
const opencv_shim = @import("../opencv_shim.zig");

pub const InitError = error{ AtlasMissing, MatcherUnavailable, OutOfMemory };

/// 帧中心裁剪的缩放比（FGO-py `findMapCamera` 的 0.3）。
/// atlas 原始像素 / 0.3 才是 `places.tsv` 的坐标体系（如 673×418 → 2243×1393）。
pub const screen_scale: f64 = 0.3;

pub const Located = struct {
    /// 地图坐标体系中的相机中心（atlas 原始像素 / 0.3，与 places.tsv 一致）。
    x: f64,
    y: f64,
    score: f64,
};

pub const Camera = struct {
    alloc: std.mem.Allocator,
    /// atlas 由 TemplateStore 分配，释放时须用它的 allocator（通常与 ctx 相同）。
    image_alloc: std.mem.Allocator,
    atlas: vision.RgbaImage,
    matcher: opencv_shim.Matcher,
    last_score: f64 = 1.0,

    pub fn init(
        alloc: std.mem.Allocator,
        io: std.Io,
        store: *templates_mod.TemplateStore,
        part: u16,
        sub: u16,
    ) InitError!Camera {
        var name_buf: [64]u8 = undefined;
        const name = std.fmt.bufPrint(&name_buf, "map/atlas/{d}-{d}", .{ part, sub }) catch
            return error.AtlasMissing;
        var atlas = store.loadImage(name) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.AtlasMissing,
        };
        errdefer atlas.deinit(alloc);
        if (atlas.width == 0 or atlas.height == 0) return error.AtlasMissing;
        const api = opencv_shim.load(io, alloc, null) catch return error.MatcherUnavailable;
        const matcher = opencv_shim.Matcher.init(alloc, api, &atlas, 4) catch
            return error.MatcherUnavailable;
        return .{ .alloc = alloc, .image_alloc = store.allocator, .atlas = atlas, .matcher = matcher };
    }

    pub fn deinit(self: *Camera) void {
        self.matcher.deinit();
        self.atlas.deinit(self.image_alloc);
        self.* = undefined;
    }

    /// 在 atlas 上定位当前帧中心。score >= threshold 视为未命中（返回 null）。
    /// 调用方须保证 frame 是 1280×720 归一化帧（Context.refresh 已保证）。
    pub fn locate(self: *Camera, alloc: std.mem.Allocator, frame: *const vision.RgbaImage, threshold: f64) error{ OutOfMemory, OpenCvFailed }!?Located {
        var crop = try vision.crop(alloc, frame, .{ .x = 200, .y = 200, .w = 880, .h = 320 });
        defer crop.deinit(alloc);
        if (crop.width == 0 or crop.height == 0) return null;

        // 直接走 shim 的 INTER_CUBIC 缩放（不依赖全局 vision.resize_impl 是否已注入）。
        var small = opencv_shim.resizeRgba(self.matcher.api, alloc, &crop, 264, 96) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.OpenCvFailed,
        };
        defer small.deinit(alloc);

        var tmpl = try vision.templateFromImage(alloc, &small);
        defer vision.deinitTemplate(alloc, &tmpl);

        const r = self.matcher.match(&tmpl, .{
            .x = 0,
            .y = 0,
            .w = @intCast(self.atlas.width),
            .h = @intCast(self.atlas.height),
        });
        self.last_score = r.score;
        if (r.score >= threshold) return null;
        return .{
            .x = @as(f64, @floatFromInt(r.x)) / screen_scale + 440.0,
            .y = @as(f64, @floatFromInt(r.y)) / screen_scale + 160.0,
            .score = r.score,
        };
    }
};
