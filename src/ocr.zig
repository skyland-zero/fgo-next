//! OCR 抽象与空实现。
//!
//! 语义与旧版 vision.OCR 一致：
//!   text/int —— rec-only（裁剪图只识别不检测，战斗热路径）；
//!   area     —— det+rec 全帧（低频长文本）。
//! ort.zig 是唯一真实现（-Dort=true，Phase 6）；缺失时注入 NullOcr，
//! 任务层会收到 OcrUnavailable 并走降级路径（与旧版「OCR 未启用」一致）。

const std = @import("std");
const vision = @import("vision.zig");

pub const OcrError = error{ OcrUnavailable, NotImplemented };

pub const TextResult = struct {
    text: []const u8,
    confidence: f64 = 0,
};

pub const VTable = struct {
    text: *const fn (*anyopaque, *const vision.RgbaImage, vision.Rect) OcrError!TextResult,
    int: *const fn (*anyopaque, *const vision.RgbaImage, vision.Rect) OcrError!i64,
    area: *const fn (*anyopaque, *const vision.RgbaImage) OcrError![][]const u8,
};

pub const Ocr = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub fn text(self: Ocr, img: *const vision.RgbaImage, r: vision.Rect) OcrError!TextResult {
        return self.vtable.text(self.ptr, img, r);
    }

    pub fn int(self: Ocr, img: *const vision.RgbaImage, r: vision.Rect) OcrError!i64 {
        return self.vtable.int(self.ptr, img, r);
    }

    pub fn area(self: Ocr, img: *const vision.RgbaImage) OcrError![][]const u8 {
        return self.vtable.area(self.ptr, img);
    }
};

pub const NullOcr = struct {
    pub fn ocr(self: *NullOcr) Ocr {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: VTable = .{
        .text = textFn,
        .int = intFn,
        .area = areaFn,
    };

    fn textFn(ptr: *anyopaque, img: *const vision.RgbaImage, r: vision.Rect) OcrError!TextResult {
        _ = ptr;
        _ = img;
        _ = r;
        return error.OcrUnavailable;
    }

    fn intFn(ptr: *anyopaque, img: *const vision.RgbaImage, r: vision.Rect) OcrError!i64 {
        _ = ptr;
        _ = img;
        _ = r;
        return error.OcrUnavailable;
    }

    fn areaFn(ptr: *anyopaque, img: *const vision.RgbaImage) OcrError![][]const u8 {
        _ = ptr;
        _ = img;
        return error.OcrUnavailable;
    }
};
