//! OCR 抽象层。
//!
//! 语义与旧版 vision.OCR 一致：
//!   text/int —— rec-only（裁剪图只识别不检测，战斗热路径）；
//!   area     —— det+rec 全帧（低频长文本）。
//! ort.zig 是真实现（运行时动态加载 onnxruntime.dll）；缺失时注入 NullOcr，
//! 任务层会收到 OcrUnavailable 并走降级路径（与旧版「OCR 未启用」一致）。
//!
//! 所有权：text 返回的字符串与 area 返回的外层切片/行字符串均由调用方
//! 用传入的 allocator 释放（int 内部自行释放临时文本）。

const std = @import("std");
const vision = @import("vision.zig");

pub const OcrError = error{ OcrUnavailable, NotImplemented, EmptyCrop, OrtFailed, OutOfMemory };

pub const TextResult = struct {
    text: []const u8,
    confidence: f64 = 0,
};

pub const VTable = struct {
    text: *const fn (std.mem.Allocator, *anyopaque, *const vision.RgbaImage, vision.Rect) OcrError!TextResult,
    int: *const fn (std.mem.Allocator, *anyopaque, *const vision.RgbaImage, vision.Rect) OcrError!i64,
    area: *const fn (std.mem.Allocator, *anyopaque, *const vision.RgbaImage) OcrError![][]const u8,
};

pub const Ocr = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub fn text(self: Ocr, alloc: std.mem.Allocator, img: *const vision.RgbaImage, r: vision.Rect) OcrError!TextResult {
        return self.vtable.text(alloc, self.ptr, img, r);
    }

    pub fn int(self: Ocr, alloc: std.mem.Allocator, img: *const vision.RgbaImage, r: vision.Rect) OcrError!i64 {
        return self.vtable.int(alloc, self.ptr, img, r);
    }

    pub fn area(self: Ocr, alloc: std.mem.Allocator, img: *const vision.RgbaImage) OcrError![][]const u8 {
        return self.vtable.area(alloc, self.ptr, img);
    }
};

/// 空实现：dll/模型缺失时的降级路径，恒返回 OcrUnavailable。
pub const NullOcr = struct {
    pub fn ocr(self: *NullOcr) Ocr {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: VTable = .{
        .text = textFn,
        .int = intFn,
        .area = areaFn,
    };

    fn textFn(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision.RgbaImage, r: vision.Rect) OcrError!TextResult {
        _ = alloc;
        _ = ptr;
        _ = img;
        _ = r;
        return error.OcrUnavailable;
    }

    fn intFn(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision.RgbaImage, r: vision.Rect) OcrError!i64 {
        _ = alloc;
        _ = ptr;
        _ = img;
        _ = r;
        return error.OcrUnavailable;
    }

    fn areaFn(alloc: std.mem.Allocator, ptr: *anyopaque, img: *const vision.RgbaImage) OcrError![][]const u8 {
        _ = alloc;
        _ = ptr;
        _ = img;
        return error.OcrUnavailable;
    }
};

test "NullOcr 恒不可用" {
    const testing = std.testing;
    var n: NullOcr = .{};
    const o = n.ocr();
    var px = [_]u8{ 0, 0, 0, 255 };
    const img = vision.RgbaImage{ .width = 1, .height = 1, .pix = px[0..] };
    try testing.expectError(error.OcrUnavailable, o.text(testing.allocator, &img, .{}));
    try testing.expectError(error.OcrUnavailable, o.int(testing.allocator, &img, .{}));
    try testing.expectError(error.OcrUnavailable, o.area(testing.allocator, &img));
}
