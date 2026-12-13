//! 搓丸子与无限池（骨架占位，Phase 4）。
//!
//! 对照：旧 Go 版 internal/core/tasks_daily.go lotteryTask（彩票箱连点抽奖，
//! 按观看区帧差判停，随机轮次防风控）；MaaFgo「搓丸子」（允许消耗礼装强化成丸子，
//! 可联动友情召唤/贩卖/喂从者）与「整理礼物盒」中的无限池抽奖开关；
//! BBChannel 搓丸子全家桶（卖纹章、自动喂从者、每 10 循环调度）。
//! 注意区分：lottery=连点搓丸子推进计数；infinity-pool=真正消耗抽奖次数抽奖励（骨架新条目）。

const std = @import("std");
const context = @import("context.zig");

pub const task_id = "lottery";
pub const infinity_pool_id = "infinity-pool";

/// 骨架桩：Phase 4 按旧 Go 版 lotteryTask 移植；丸子强化/贩卖联动在此扩展子流程。
pub fn run(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

/// 无限池抽奖桩（抽奖→盒满判停→报告，与 mail 串联）。
pub fn runInfinityPool(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

test "task_lottery 骨架" {
    const testing = std.testing;
    var token: context.CancelToken = .{};
    try testing.expectError(error.NotImplemented, run(&token));
    try testing.expectError(error.NotImplemented, runInfinityPool(&token));
}
