//! 每日召唤类任务（骨架占位，Phase 4）。
//!
//! 对照：旧 Go 版 internal/core/tasks_daily.go 的 dailyFpTask/dailyStoryTask/fpTask
//! （源自 FGO-py dailyFpSummon/dailyStorySummon/fpSummon）；
//! MaaFgo「免费友情10连」「每日1石」「常驻每日1抽」「自动抽护符」。
//! 共性：从主界面经召唤入口进池、抽取、等结算回池面，靠键位表点位推进。
//! daily-story（剧情池每日1石）与 daily-permanent（常驻池每日1抽）在 MaaFgo 是两个入口，
//! 本项目分开成两个任务 id，入口判定细节移植时对齐旧 Go 版。

const std = @import("std");
const context = @import("context.zig");

pub const task_ids = [_][]const u8{ "daily-fp", "daily-story", "daily-permanent", "fp", "talisman" };

/// 骨架桩：Phase 4 按旧 Go 版逐个移植（各任务独立 run 入口届时拆分）。
pub fn run(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

test "task_daily 骨架" {
    const testing = std.testing;
    var token: context.CancelToken = .{};
    try testing.expectError(error.NotImplemented, run(&token));
    try testing.expectEqual(@as(usize, 5), task_ids.len);
}
