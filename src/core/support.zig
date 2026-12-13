//! 助战选择（骨架占位，Phase 3 farm 依赖 / Phase 4 落地选择状态机）。
//!
//! 对照：旧 Go 版 internal/core/support.go（chooseFriend 模板匹配 + 文件名配置解析）与
//! support_select.go（SupportAction 条件筛选，源自 MaaFgo 助战执行顺序、servant_list.json）；
//! MaaFgo 各战斗任务的「选助战→编队确认」前置段；BBChannel 从助战界面自循环开本的入口约定。
//! farm MVP 入口先以「手动停在助战界面」为约定，本模块补齐后 farm 自行完成选择与出击。

const std = @import("std");
const context = @import("context.zig");

/// 骨架桩：Phase 4 按旧 Go 版 support.go/support_select.go 移植（含 servant_list 数据）。
pub fn runSupportSelection(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

test "support 骨架" {
    const testing = std.testing;
    var token: context.CancelToken = .{};
    try testing.expectError(error.NotImplemented, runSupportSelection(&token));
}
