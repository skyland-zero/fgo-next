//! 地图导航（骨架占位，Phase 4）。
//!
//! 对照：旧 Go 版 internal/core/navigate.go（places 生成表 + goTo 寻路，
//! 数据源 FGO-py reishift/goto）；MaaFgo「地图导航」（从主界面定位主线地图或常驻副本列表）。
//! 落点：task_story 与 farm 可选关（quest 选项）共用；生成表 places.tsv 在 Phase 3 切 TSV 时一并接入。

const std = @import("std");
const context = @import("context.zig");

pub const task_id = "map-nav";

/// 骨架桩：Phase 4 按旧 Go 版 navigate.go 移植（先 places 表驱动的主界面进图）。
pub fn run(cancel: *const context.CancelToken) error{NotImplemented}!void {
    _ = cancel;
    return error.NotImplemented;
}

test "navigate 骨架" {
    const testing = std.testing;
    var token: context.CancelToken = .{};
    try testing.expectError(error.NotImplemented, run(&token));
}
