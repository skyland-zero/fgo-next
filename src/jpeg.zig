//! JPEG 编码（预览帧）：vendored stb_image_write 的 stbi_write_jpg_to_func。
//!
//! stb_image_write 没有 jpg_to_mem，须用回调式 API 把字节收集进内存。
//! 输入 RGBA，内部剥掉 alpha 转三通道再编码（stb 的 jpg 编码对 comp=4
//! 的处理不做保证，三通道路径最稳）。输出由调用方 allocator 持有。

const std = @import("std");
const vision = @import("vision.zig");
const stb = @import("stb.zig");

pub const JpegError = error{ OutOfMemory, JpegFailed };

/// 把 RGBA 图编码为 JPEG 字节（质量 1..100），调用方负责 free。
pub fn encodeJpeg(allocator: std.mem.Allocator, img: *const vision.RgbaImage, quality: i32) JpegError![]u8 {
    const api = stb.get(allocator) orelse return error.JpegFailed;
    const npix: usize = @intCast(@as(u64, img.width) * img.height);
    if (img.pix.len < npix * 4) return error.JpegFailed;

    const rgb = allocator.alloc(u8, npix * 3) catch return error.OutOfMemory;
    defer allocator.free(rgb);
    for (0..npix) |i| {
        rgb[i * 3 + 0] = img.pix[i * 4 + 0];
        rgb[i * 3 + 1] = img.pix[i * 4 + 1];
        rgb[i * 3 + 2] = img.pix[i * 4 + 2];
    }

    var sink = stb.WriteSink{ .allocator = allocator };
    defer sink.deinit();
    const ok = api.write_jpg_to_func(
        &stb.writeCallback,
        @ptrCast(&sink),
        @intCast(img.width),
        @intCast(img.height),
        3,
        rgb.ptr,
        quality,
    );
    if (ok == 0 or sink.failed) return error.JpegFailed;
    return sink.buf.toOwnedSlice(allocator) catch return error.OutOfMemory;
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
