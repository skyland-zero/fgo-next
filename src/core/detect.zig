//! 界面判定（骨架）。
//!
//! Phase 3 按旧版 internal/core/detect.go 全套移植：
//! 判定函数（isTurnBegin/isBattleFinished/isCardUI/…）+ 矩形表 + 阈值常量，
//! 一律逐字平移，移植期禁止"顺手优化"，以真实截图断言为验收。
//! 骨架期判定恒为假（模板匹配未落地）。

const std = @import("std");
const vision = @import("../vision.zig");

pub const Rect = vision.Rect;
pub const default_rect = vision.default_rect;

/// 回合开始判定（占位）。
pub fn isTurnBegin(frame: *const vision.RgbaImage) bool {
    _ = frame;
    return false;
}

/// 战斗结束判定（占位）。
pub fn isBattleFinished(frame: *const vision.RgbaImage) bool {
    _ = frame;
    return false;
}

test "骨架判定恒假" {
    _ = std.testing;
    try std.testing.expectEqual(default_rect.w, 1280);
}
