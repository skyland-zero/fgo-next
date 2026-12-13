//! 登录与关闭游戏（骨架占位，Phase 4）。
//!
//! 对照：旧 Go 版 internal/core/tasks_daily.go loginTask（启动 → 公告/开始游戏/登录/更新
//! 循环点选 → 主界面，超时强停重启再试）；MaaFgo「登录」流水线与「关闭游戏」。
//! 注意：自动启动仅 ADB 通道支持（MuMu 通道 launch/stop 返回 NotImplemented，
//! 与旧 Go 版可选接口语义一致），MuMu 用户需手动开游戏停在界面再启任务。

const std = @import("std");
const context = @import("context.zig");

pub const task_id = "login";
pub const close_game_id = "close-game";

/// 骨架桩：Phase 4 按旧 Go 版 loginTask 移植。
pub fn run(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

/// close-game 桩：强停游戏进程（仅 ADB）。
pub fn runCloseGame(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

test "task_login 骨架" {
    const testing = std.testing;
    var token: context.CancelToken = .{};
    try testing.expectError(error.NotImplemented, run(&token));
    try testing.expectError(error.NotImplemented, runCloseGame(&token));
}
