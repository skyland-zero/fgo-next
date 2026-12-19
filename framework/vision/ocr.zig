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

pub const TextLine = struct {
    text: []const u8,
    confidence: f64 = 0,
    rect: vision.Rect,
};

pub fn freeLines(alloc: std.mem.Allocator, lines: []TextLine) void {
    for (lines) |ln| {
        if (ln.text.len > 0) alloc.free(ln.text);
    }
    alloc.free(lines);
}

/// 区域 OCR 的框过滤选项（用于只读标题/标签行时跳过宽描述行以加速；默认不过滤）。
pub const AreaFilter = struct {
    /// 跳过 det 框中「宽 >= 360 且 高 <= 20」的宽行（详情页正文描述多为此形态）。
    skip_wide_short: bool = false,
    /// 可选 det 输入最长边上限（0=默认 960）；降低只影响检测框定位，rec 仍按原图裁剪。
    det_max_side: u32 = 0,
};

pub const VTable = struct {
    text: *const fn (std.mem.Allocator, *anyopaque, *const vision.RgbaImage, vision.Rect) OcrError!TextResult,
    int: *const fn (std.mem.Allocator, *anyopaque, *const vision.RgbaImage, vision.Rect) OcrError!i64,
    area: *const fn (std.mem.Allocator, *anyopaque, *const vision.RgbaImage) OcrError![][]const u8,
    /// 可选批量 rec（MaaFramework OCRBatcher 形状）；为空时由 textBatch 逐 ROI 回退。
    text_batch: ?*const fn (std.mem.Allocator, *anyopaque, *const vision.RgbaImage, []const vision.Rect) OcrError![]TextResult = null,
    /// 可选带框过滤的 area；为空时回退 area（忽略过滤）。
    area_filtered: ?*const fn (std.mem.Allocator, *anyopaque, *const vision.RgbaImage, AreaFilter) OcrError![][]const u8 = null,
    /// 可选带文本框与置信度的 area；为空时返回 error.NotImplemented。
    area_lines: ?*const fn (std.mem.Allocator, *anyopaque, *const vision.RgbaImage, AreaFilter) OcrError![]TextLine = null,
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

    pub fn areaFiltered(self: Ocr, alloc: std.mem.Allocator, img: *const vision.RgbaImage, filter: AreaFilter) OcrError![][]const u8 {
        if (self.vtable.area_filtered) |f| return f(alloc, self.ptr, img, filter);
        return self.vtable.area(alloc, self.ptr, img);
    }

    pub fn areaLines(self: Ocr, alloc: std.mem.Allocator, img: *const vision.RgbaImage, filter: AreaFilter) OcrError![]TextLine {
        if (self.vtable.area_lines) |f| return f(alloc, self.ptr, img, filter);
        return error.NotImplemented;
    }

    /// 批量文本：返回与 rois 等长的结果（每个 text 与结果切片归调用方释放）。
    /// 后端未实现 text_batch 时逐 ROI 回退，语义与单 ROI text 一致。
    pub fn textBatch(self: Ocr, alloc: std.mem.Allocator, img: *const vision.RgbaImage, rois: []const vision.Rect) OcrError![]TextResult {
        if (self.vtable.text_batch) |f| return f(alloc, self.ptr, img, rois);
        const out = alloc.alloc(TextResult, rois.len) catch return error.OutOfMemory;
        var done: usize = 0;
        errdefer {
            for (out[0..done]) |res| alloc.free(res.text);
            alloc.free(out);
        }
        for (rois, 0..) |r, i| {
            const res = try self.vtable.text(alloc, self.ptr, img, r);
            out[i] = res;
            done = i + 1;
        }
        return out;
    }
};

/// 从文本提取数字（无数字返回 0，溢出饱和 maxInt(i64)）。
pub fn parseDigits(text: []const u8) i64 {
    var v: i64 = 0;
    var any = false;
    for (text) |ch| {
        if (ch >= '0' and ch <= '9') {
            any = true;
            const d: i64 = ch - '0';
            if (v > @divTrunc(std.math.maxInt(i64) - d, 10)) {
                v = std.math.maxInt(i64);
            } else {
                v = v * 10 + d;
            }
        }
    }
    if (!any) return 0;
    return v;
}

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
