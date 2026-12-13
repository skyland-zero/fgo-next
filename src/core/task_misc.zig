//! 工具类任务（骨架占位，Phase 4）。
//!
//! screenshot：立即截取当前界面保存 PNG（文件名带时间戳），对照 MaaFgo「截图」；
//! close-game 已归 task_login.zig，此处只放截图。截图任务实现时直接复用设备 screenshot
//! + PNG 编码（stb_image_write 的 png_to_mem），是第一个可完全落地的小任务。

const std = @import("std");
const context = @import("context.zig");

pub const task_id = "screenshot";

/// 骨架桩：Phase 4 实现（存当前帧 PNG 到 debug/screencap/）。
pub fn run(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

test "task_misc 骨架" {
    const testing = std.testing;
    var token: context.CancelToken = .{};
    try testing.expectError(error.NotImplemented, run(&token));
}
