//! 强化类任务（骨架占位，Phase 4）。
//!
//! 对照：MaaFgo「强化从者」（喂狗粮升级含突破）、「技能升级」、「被动升级」（追加技能）；
//! BBChannel 搓丸子联动中的自动喂从者（需用户自备从者模板，首轮及每 10 循环执行）。
//! 旧 Go 版尚无此三任务（BBChannel 调查列为 P2 扩展项），本项目按 MaaFgo 流水线新建。
//! 破坏性操作（消耗素材）：默认停在报告策略，具体消耗范围由任务选项显式限定。

const std = @import("std");
const context = @import("context.zig");

pub const task_ids = [_][]const u8{ "enhance", "skill-up", "append-skill" };

/// 骨架桩：Phase 4 按 MaaFgo 对应流水线新建（强化界面状态机最复杂，放日常任务后段）。
pub fn run(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

test "task_enhance 骨架" {
    const testing = std.testing;
    var token: context.CancelToken = .{};
    try testing.expectError(error.NotImplemented, run(&token));
    try testing.expectEqual(@as(usize, 3), task_ids.len);
}
