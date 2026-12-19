//! JPEG 编码（预览帧）：vendored stb_image_write 的 stbi_write_jpg_to_func。
//!
//! stb_image_write 没有 jpg_to_mem，须用回调式 API 把字节收集进内存。
//! 已核对 third_party/stb_image_write.h 的 stbi_write_jpg_core：comp=4 原生按
//! 4 字节步长读取 RGB 并忽略 alpha，输出与先剥 alpha 成 3 通道完全一致。
//! 直接传 RGBA 可消除每帧 2.76 MB（1280×720×3）临时缓冲与逐像素拷贝。

const std = @import("std");
const vision = @import("vision.zig");
const stb = @import("stb.zig");

pub const JpegError = error{ OutOfMemory, JpegFailed };

/// 可复用编码器：持有 JPEG 输出 sink，避免每次编码反复扩容输出 ArrayList
/// （预览编码线程常驻使用）。
pub const Encoder = struct {
    allocator: std.mem.Allocator,
    sink: stb.WriteSink,

    pub fn init(allocator: std.mem.Allocator) Encoder {
        return .{ .allocator = allocator, .sink = .{ .allocator = allocator } };
    }

    pub fn deinit(self: *Encoder) void {
        self.sink.deinit();
    }

    fn encodeRaw(self: *Encoder, img: *const vision.RgbaImage, quality: i32) JpegError!void {
        const api = stb.get(self.allocator) orelse return error.JpegFailed;
        const npix: usize = @intCast(@as(u64, img.width) * img.height);
        if (img.pix.len < npix * 4) return error.JpegFailed;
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
            4,
            img.pix.ptr,
            quality,
        );
        if (ok == 0 or self.sink.failed) return error.JpegFailed;
    }

    /// 把 RGBA 图编码为 JPEG 字节（质量 1..100），返回调用方负责 free 的切片。
    pub fn encode(self: *Encoder, img: *const vision.RgbaImage, quality: i32) JpegError![]u8 {
        try self.encodeRaw(img, quality);
        return self.allocator.dupe(u8, self.sink.buf.items) catch return error.OutOfMemory;
    }

    /// 一次性编码：直接移交 sink 内部缓冲，避免多一次 alloc + memcpy。
    pub fn encodeOwned(self: *Encoder, img: *const vision.RgbaImage, quality: i32) JpegError![]u8 {
        try self.encodeRaw(img, quality);
        return self.sink.buf.toOwnedSlice(self.allocator) catch return error.OutOfMemory;
    }
};

/// 把 RGBA 图编码为 JPEG 字节（质量 1..100），调用方负责 free。一次性入口。
pub fn encodeJpeg(allocator: std.mem.Allocator, img: *const vision.RgbaImage, quality: i32) JpegError![]u8 {
    var enc = Encoder.init(allocator);
    defer enc.deinit();
    return enc.encodeOwned(img, quality);
}

test "JPEG 编码产出 SOI/EOI 魔数且直传 RGBA 忽略 alpha" {
    const testing = std.testing;
    var pix_opaque = [_]u8{
        255, 0, 0,   255, 0,   255, 0,   255,
        0,   0, 255, 255, 255, 255, 255, 255,
    };
    var pix_alpha0 = [_]u8{
        255, 0, 0,   0, 0,   255, 0,   12,
        0,   0, 255, 77, 255, 255, 255, 199,
    };
    var img1 = vision.RgbaImage{ .width = 2, .height = 2, .pix = &pix_opaque };
    var img2 = vision.RgbaImage{ .width = 2, .height = 2, .pix = &pix_alpha0 };
    const jpg1 = try encodeJpeg(testing.allocator, &img1, 70);
    defer testing.allocator.free(jpg1);
    const jpg2 = try encodeJpeg(testing.allocator, &img2, 70);
    defer testing.allocator.free(jpg2);
    try testing.expect(jpg1.len > 4);
    try testing.expectEqual(@as(u8, 0xFF), jpg1[0]);
    try testing.expectEqual(@as(u8, 0xD8), jpg1[1]);
    try testing.expectEqual(@as(u8, 0xFF), jpg1[jpg1.len - 2]);
    try testing.expectEqual(@as(u8, 0xD9), jpg1[jpg1.len - 1]);
    try testing.expectEqualSlices(u8, jpg1, jpg2);
    // 复用 Encoder 与一次性 encodeJpeg 产出必须完全一致。
    var enc = Encoder.init(testing.allocator);
    defer enc.deinit();
    const jpg3 = try enc.encode(&img1, 70);
    defer testing.allocator.free(jpg3);
    try testing.expectEqualSlices(u8, jpg1, jpg3);
}
