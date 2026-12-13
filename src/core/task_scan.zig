//! 构建从者库（骨架占位，Phase 4）。
//!
//! 对照：旧 Go 版 internal/core/scan.go inventoryScanTask（灵基一览逐页扫描：
//! 头像模板识别 + OCR 等级，输出库存 JSON）；MaaFgo「构建个人从者礼装库」
//! （同时生成从者与礼装 JSON，本项目礼装部分待识别资源齐备后扩展指令）。
//! 依赖：模板匹配（servant_face 模板）、OCR（等级数字）、页格点位表（scan.go 常量逐字平移）。

const std = @import("std");
const context = @import("context.zig");

pub const task_id = "inventory-scan";

/// 骨架桩：Phase 4 按旧 Go 版 scan.go 移植。
pub fn run(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

test "task_scan 骨架" {
    const testing = std.testing;
    var token: context.CancelToken = .{};
    try testing.expectError(error.NotImplemented, run(&token));
}
