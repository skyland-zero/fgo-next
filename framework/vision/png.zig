//! PNG 编码（截图任务落盘）：vendored stb_image_write 的 stbi_write_png_to_func。
//!
//! 与 jpeg.zig 同构：回调收集字节流到内存缓冲，结果归调用方 free。
//! 输入为紧凑 RGBA（stb 接受 comp=4，alpha 原样保留）。

const std = @import("std");
const vision = @import("vision.zig");
const stb = @import("stb.zig");

pub const PngError = error{ OutOfMemory, PngFailed };

/// RGBA 图编码为 PNG 字节（所有权归调用方 free）。
pub fn encodePng(allocator: std.mem.Allocator, img: *const vision.RgbaImage) PngError![]u8 {
    if (img.width == 0 or img.height == 0) return error.PngFailed;
    const api = stb.get(allocator) orelse return error.PngFailed;
    var sink = stb.WriteSink{ .allocator = allocator };
    errdefer sink.deinit();
    const ok = api.write_png_to_func(
        stb.writeCallback,
        &sink,
        @intCast(img.width),
        @intCast(img.height),
        4,
        img.pix.ptr,
        @intCast(img.width * 4),
    );
    if (ok == 0 or sink.failed) return error.PngFailed;
    return sink.buf.toOwnedSlice(allocator) catch return error.OutOfMemory;
}

test "encodePng 输出 PNG 签名与 IHDR 尺寸" {
    const alloc = std.testing.allocator;
    const pix = try alloc.alloc(u8, 8 * 8 * 4);
    defer alloc.free(pix);
    for (pix, 0..) |*v, i| v.* = @intCast((i * 37) % 256);
    const img = vision.RgbaImage{ .width = 8, .height = 8, .pix = pix };
    const out = try encodePng(alloc, &img);
    defer alloc.free(out);
    try std.testing.expect(out.len > 8);
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A }, out[0..8]);
    // IHDR: 4 字节长度 + "IHDR" + width(BE) + height(BE)。
    try std.testing.expectEqualSlices(u8, "IHDR", out[12..16]);
    try std.testing.expectEqual(@as(u8, 0), out[16]);
    try std.testing.expectEqual(@as(u8, 8), out[19]);
}
