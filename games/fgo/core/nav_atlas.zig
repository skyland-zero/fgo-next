//! 章节地图相机定位（2026-12-13）：帧中心裁剪 → 0.3 缩放 → 在 atlas 上反查。
//!
//! 来源：FGO-py `Detect.findMapCamera`（`fgoDetect.py`）。atlas 模板来自 FGO-py（AGPL-3.0，见
//! games/fgo/templates/README.md），坐标体系与 `places.tsv` 一致。
//!
//! 识别走裁剪 OpenCV shim（生产纪律：DLL 缺失 fail-closed，不回退纯 Zig）。
//! 每次 locate 复用同一个 atlas Matcher，只重建 264×96 的小模板。

const std = @import("std");
const vision = @import("neo_fgo").vision;
const templates_mod = @import("neo_fgo").templates;
const opencv_shim = @import("neo_fgo").opencv_shim;
const stb = @import("neo_fgo").stb;
const asset_pack = @import("asset_pack.zig");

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

/// 优先从 `catalog_images.bin`（`map_atlas/<stem>`，JPEG q92 4:4:4）读取并解码为
/// `out_alloc` 拥有的 RGBA 图像；开发态资产包缺失时返回 null 由调用方回退原 PNG。
fn loadAtlasFromPack(
    out_alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    stem: []const u8,
) ?vision.RgbaImage {
    var key_buf: [64]u8 = undefined;
    const key = std.fmt.bufPrint(&key_buf, "map_atlas/{s}", .{stem}) catch return null;
    const asset = asset_pack.lookupOwned(out_alloc, io, templates_dir, .catalog_images, key) orelse return null;
    defer out_alloc.free(asset.bytes);
    if (asset.bytes.len == 0 or asset.bytes.len > std.math.maxInt(c_int)) return null;
    const api = stb.get(out_alloc) orelse return null;
    var w: c_int = 0;
    var h: c_int = 0;
    var ch: c_int = 0;
    const ptr = api.load_from_memory(asset.bytes.ptr, @intCast(asset.bytes.len), &w, &h, &ch, 4) orelse return null;
    defer api.image_free(ptr);
    if (w <= 0 or h <= 0) return null;
    const len = @as(usize, @intCast(w)) * @as(usize, @intCast(h)) * 4;
    const pix = out_alloc.alloc(u8, len) catch return null;
    @memcpy(pix, ptr[0..len]);
    return .{ .width = @intCast(w), .height = @intCast(h), .pix = pix };
}

pub const Camera = struct {
    alloc: std.mem.Allocator,
    /// atlas 由 TemplateStore 分配，释放时须用它的 allocator（通常与 ctx 相同）。
    image_alloc: std.mem.Allocator,
    atlas: vision.RgbaImage,
    matcher: opencv_shim.Matcher,
    last_score: f64 = 1.0,
    crop_buf: vision.RgbaImage = .{ .width = 0, .height = 0, .pix = &.{} },
    small_buf: vision.RgbaImage = .{ .width = 0, .height = 0, .pix = &.{} },
    tmpl_rgb: []u8 = &.{},
    tmpl_mask: []u8 = &.{},

    pub fn init(
        alloc: std.mem.Allocator,
        io: std.Io,
        store: *templates_mod.TemplateStore,
        part: u16,
        sub: u16,
    ) InitError!Camera {
        var stem_buf: [32]u8 = undefined;
        const stem = std.fmt.bufPrint(&stem_buf, "{d}-{d}", .{ part, sub }) catch
            return error.AtlasMissing;
        var atlas: vision.RgbaImage = loadAtlasFromPack(store.allocator, io, store.dir, stem) orelse blk: {
            var name_buf: [64]u8 = undefined;
            const name = std.fmt.bufPrint(&name_buf, "map/atlas/{s}", .{stem}) catch
                return error.AtlasMissing;
            break :blk store.loadImage(name) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return error.AtlasMissing,
            };
        };
        errdefer atlas.deinit(store.allocator);
        if (atlas.width == 0 or atlas.height == 0) return error.AtlasMissing;
        const api = opencv_shim.load(io, alloc, null) catch return error.MatcherUnavailable;
        // 传 0 保留全局 ocv_set_threads(1)，禁止把进程全局 OpenCV 线程池永久抬到 4。
        const matcher = opencv_shim.Matcher.init(alloc, api, &atlas, 0) catch
            return error.MatcherUnavailable;
        return .{ .alloc = alloc, .image_alloc = store.allocator, .atlas = atlas, .matcher = matcher };
    }

    pub fn deinit(self: *Camera) void {
        if (self.tmpl_mask.len > 0) self.alloc.free(self.tmpl_mask);
        if (self.tmpl_rgb.len > 0) self.alloc.free(self.tmpl_rgb);
        self.small_buf.deinit(self.alloc);
        self.crop_buf.deinit(self.alloc);
        self.matcher.deinit();
        self.atlas.deinit(self.image_alloc);
        self.* = undefined;
    }

    /// 在 atlas 上定位当前帧中心。score >= threshold 视为未命中（返回 null）。
    /// 调用方须保证 frame 是 1280×720 归一化帧（Context.refresh 已保证）。
    pub fn locate(self: *Camera, alloc: std.mem.Allocator, frame: *const vision.RgbaImage, threshold: f64) error{ OutOfMemory, OpenCvFailed }!?Located {
        _ = alloc;
        const cw: u32 = 880;
        const ch: u32 = 320;
        const rx: i32 = 200;
        const ry: i32 = 200;
        if (frame.width < @as(u32, @intCast(rx)) + cw or frame.height < @as(u32, @intCast(ry)) + ch) return null;
        const crop_len = @as(usize, cw) * ch * 4;
        if (self.crop_buf.pix.len != crop_len) {
            self.crop_buf.deinit(self.alloc);
            self.crop_buf = .{ .width = cw, .height = ch, .pix = try self.alloc.alloc(u8, crop_len) };
        }
        const src_stride = @as(usize, frame.width) * 4;
        const dst_stride = @as(usize, cw) * 4;
        var y: u32 = 0;
        while (y < ch) : (y += 1) {
            const soff = (@as(usize, @intCast(ry)) + y) * src_stride + @as(usize, @intCast(rx)) * 4;
            const doff = @as(usize, y) * dst_stride;
            @memcpy(self.crop_buf.pix[doff .. doff + dst_stride], frame.pix[soff .. soff + dst_stride]);
        }

        // 直接走 shim 的 INTER_CUBIC 缩放（复用 small_buf，不依赖全局 vision.resize_impl）。
        opencv_shim.resizeRgbaInto(self.matcher.api, self.alloc, &self.crop_buf, 264, 96, &self.small_buf) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.OpenCvFailed,
        };

        const n_px: usize = 264 * 96;
        if (self.tmpl_rgb.len != n_px * 3) {
            if (self.tmpl_rgb.len > 0) self.alloc.free(self.tmpl_rgb);
            self.tmpl_rgb = try self.alloc.alloc(u8, n_px * 3);
        }
        if (self.tmpl_mask.len != n_px) {
            if (self.tmpl_mask.len > 0) self.alloc.free(self.tmpl_mask);
            self.tmpl_mask = try self.alloc.alloc(u8, n_px);
        }
        var i: usize = 0;
        while (i < n_px) : (i += 1) {
            self.tmpl_rgb[i * 3] = self.small_buf.pix[i * 4];
            self.tmpl_rgb[i * 3 + 1] = self.small_buf.pix[i * 4 + 1];
            self.tmpl_rgb[i * 3 + 2] = self.small_buf.pix[i * 4 + 2];
            self.tmpl_mask[i] = if (self.small_buf.pix[i * 4 + 3] > 127) 1 else 0;
        }
        const tmpl = vision.Template{
            .name = "atlas_cam",
            .width = 264,
            .height = 96,
            .rgb = self.tmpl_rgb,
            .mask = self.tmpl_mask,
        };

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
