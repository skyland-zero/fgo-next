//! 剧情推进类任务（骨架占位，Phase 4）。
//!
//! 对照：MaaFgo「自动推主线（beta）」「自动主线物语」「自动幕间副本」「自动清free本」——
//! 共性是在地图/列表上找下一个关卡点、进本、战斗、回地图循环，战斗体本身复用 farm。
//! 旧 Go 版无此三任务（map/ 模板已备、导航未实现）；BBChannel 亦以手动进本为入口约定，
//! 故放 Phase 4 且依赖 navigate.zig 先行。本项目骨架先把任务位与 farm 的组合关系定住。

const std = @import("std");
const context = @import("context.zig");

/// `interlude` 已由 task_interlude.zig 实现并从注册表分发，此处只留未实现的两个。
pub const task_ids = [_][]const u8{ "story-push", "free-quest" };

/// 骨架桩：Phase 4 在 navigate + farm 组合上实现。
pub fn run(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

test "task_story 骨架" {
    const testing = std.testing;
    var token: context.CancelToken = .{};
    try testing.expectError(error.NotImplemented, run(&token));
    try testing.expectEqual(@as(usize, 2), task_ids.len);
}
