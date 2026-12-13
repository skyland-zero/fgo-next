//! ONNX Runtime 绑定（占位，Phase 6 落地）。
//!
//! 计划路径：@cImport 翻译官方 onnxruntime_c_api.h（头文件 vendored
//! 在 third_party/），运行时 DynLib 加载 onnxruntime.dll 实现
//! ocr.Ocr 接口，模型沿用 assets/ocr/ 的 PP-OCRv4 det/rec ONNX。
//! 构建开关 -Dort=true 只用来隔离编译面，未落地前恒返回未实现。

const std = @import("std");
const build_options = @import("build_options");

pub const enabled = build_options.ort;

pub const OrtOcr = struct {
    /// Phase 6 实现：加载 det/rec 模型与字典，构造 rec-only 管线。
    pub fn init() error{NotImplemented}!void {
        return error.NotImplemented;
    }
};

test "ort 开关默认关时不可用" {
    if (!enabled) {
        try std.testing.expectError(error.NotImplemented, OrtOcr.init());
    }
}
