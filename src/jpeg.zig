//! JPEG 编码（预览帧）：vendored stb_image_write 的 stbi_write_jpg_to_func。
//!
//! stb_image_write 没有 jpg_to_mem，须用回调式 API 把字节收集进内存。
//! 输入 RGBA，内部剥掉 alpha 转三通道再编码（stb 的 jpg 编码对 comp=4
//! 的处理不做保证，三通道路径最稳）。输出由调用方 allocator 持有。

const std = @import("std");
const vision = @import("vision.zig");
const stb = @import("stb.zig");

pub const JpegError = error{ OutOfMemory, JpegFailed };

/// 可复用编码器：持有 RGB 转换缓冲与 JPEG 输出 sink，避免每次编码都分配
/// 2.7MB RGBA→RGB 临时区与反复扩容输出 ArrayList（预览编码线程常驻使用）。
pub const Encoder = struct {
    allocator: std.mem.Allocator,
    rgb: []u8 = &.{},
    sink: stb.WriteSink,

    pub fn init(allocator: std.mem.Allocator) Encoder {
        return .{ .allocator = allocator, .sink = .{ .allocator = allocator } };
    }

    pub fn deinit(self: *Encoder) void {
        if (self.rgb.len > 0) self.allocator.free(self.rgb);
        self.rgb = &.{};
        self.sink.deinit();
    }

    /// 把 RGBA 图编码为 JPEG 字节（质量 1..100），返回调用方负责 free 的切片。
    pub fn encode(self: *Encoder, img: *const vision.RgbaImage, quality: i32) JpegError![]u8 {
        const api = stb.get(self.allocator) orelse return error.JpegFailed;
        const npix: usize = @intCast(@as(u64, img.width) * img.height);
        if (img.pix.len < npix * 4) return error.JpegFailed;
        const need = npix * 3;
        if (self.rgb.len != need) {
            const fresh = self.allocator.alloc(u8, need) catch return error.OutOfMemory;
            if (self.rgb.len > 0) self.allocator.free(self.rgb);
            self.rgb = fresh;
        }
        const rgb = self.rgb;
        for (0..npix) |i| {
            rgb[i * 3 + 0] = img.pix[i * 4 + 0];
            rgb[i * 3 + 1] = img.pix[i * 4 + 1];
            rgb[i * 3 + 2] = img.pix[i * 4 + 2];
        }
        self.sink.buf.clearRetainingCapacity();
        self.sink.failed = false;
        if (self.sink.buf.capacity == 0) {
            self.sink.buf.ensureTotalCapacity(self.allocator, 64 * 1024) catch {};
        }
        const ok = api.write_jpg_to_func(
            &stb.writeCallback,
            @ptrCast(&self.sink),
            @intCast(img.width),
            @intCast(img.height),
            3,
            rgb.ptr,
            quality,
        );
        if (ok == 0 or self.sink.failed) return error.JpegFailed;
        return self.allocator.dupe(u8, self.sink.buf.items) catch return error.OutOfMemory;
    }
};

/// 把 RGBA 图编码为 JPEG 字节（质量 1..100），调用方负责 free。一次性入口。
pub fn encodeJpeg(allocator: std.mem.Allocator, img: *const vision.RgbaImage, quality: i32) JpegError![]u8 {
    var enc = Encoder.init(allocator);
    defer enc.deinit();
    return enc.encode(img, quality);
}

test "JPEG 编码产出 SOI/EOI 魔数" {
    const testing = std.testing;
    var pix = [_]u8{
        255, 0,   0, 255, 0,   255, 0, 255,
        0,   0,   255, 255, 255, 255, 255, 255,
    };
    var img = vision.RgbaImage{ .width = 2, .height = 2, .pix = &pix };
    const jpg = try encodeJpeg(testing.allocator, &img, 70);
    defer testing.allocator.free(jpg);
    try testing.expect(jpg.len > 4);
    try testing.expectEqual(@as(u8, 0xFF), jpg[0]);
    try testing.expectEqual(@as(u8, 0xD8), jpg[1]);
    try testing.expectEqual(@as(u8, 0xFF), jpg[jpg.len - 2]);
    try testing.expectEqual(@as(u8, 0xD9), jpg[jpg.len - 1]);
}
