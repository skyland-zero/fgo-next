//! 自动刷本（骨架占位，Phase 3）。
//!
//! 对照：旧 Go 版 internal/core/tasks.go farmTask + battle.go/turn.go/smartturn.go；
//! MaaFgo「日常战斗/直接战斗/大活动/小活动/冠位戴冠战/迦勒底之门/挑战强化本」等战斗入口
//! （本项目统一收敛为 farm 的 quest/entry 选项，见 docs/feature-matrix.md）；
//! BBChannel 操作序列与高级参数（plan.zig）、吃苹果续刷、满羁绊/掉落计数停。
//! 另含 MaaFgo「自动补齐从者礼装（羁绊最大化）」的 bond-fill 子流程（编队确认页补礼装）。
//!
//! 移植落点：Context 循环（Refresh→Detect→Support→Turn→Battle→Settle），
//! 依赖 detect.zig / turn.zig / smart_turn.zig / battle.zig / support.zig / plan.zig。

const std = @import("std");
const context = @import("context.zig");

pub const task_id = "farm";
pub const bond_fill_id = "bond-fill";

/// 骨架桩：接线验证用，Phase 3 替换为真实战斗循环。
pub fn run(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

/// bond-fill 子流程桩（从编队确认页按羁绊最大化补齐礼装）。
pub fn runBondFill(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

test "task_farm 骨架" {
    const testing = std.testing;
    var token: context.CancelToken = .{};
    try testing.expectError(error.NotImplemented, run(&token));
    try testing.expectError(error.NotImplemented, runBondFill(&token));
}
