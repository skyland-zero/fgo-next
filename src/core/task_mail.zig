//! 整理礼物盒（骨架占位，Phase 4）。
//!
//! 对照：旧 Go 版 internal/core/mail.go（筛选面板：回顶→重置→经验值→星级→决定，
//! 勾选框模板 giftbox/、OCR 读堆叠数、持有上限弹窗停机）；
//! MaaFgo「整理礼物盒」（含无限池抽奖、贩卖狗粮联动开关，本项目拆为 mail +
//! infinity-pool 两个任务由用户编排顺序）；BBChannel 邮箱整理联动。
//! 社区默认策略：背包满只停下报告，不自动变还/消耗（见 BBChannel功能调查.md）。

const std = @import("std");
const context = @import("context.zig");

pub const task_id = "mail";

/// 骨架桩：Phase 4 按旧 Go 版 mail.go 逐文件移植。
pub fn run(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

test "task_mail 骨架" {
    const testing = std.testing;
    var token: context.CancelToken = .{};
    try testing.expectError(error.NotImplemented, run(&token));
}
