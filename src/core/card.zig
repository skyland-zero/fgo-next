//! 选卡打分（骨架）。
//!
//! Phase 3 按旧版 internal/core/card.go 逐项移植：卡色权重、克制、
//! 暴击、首卡加成、色链、宝具色链、同从者连锁，60 种排列压测为验收线。
//! 当前仅返回前三张占位，保证调用链类型先通。

const std = @import("std");

pub const CardKind = enum { arts, quick, buster };

pub const Card = struct {
    kind: CardKind,
    servant_index: u8,
    /// 敌方职阶克制系数（>1 有利），Phase 3 接从者数据表。
    affinity: f64 = 1.0,
    /// 暴击星数，0 表示未暴击。
    stars: u32 = 0,
};

/// 从 5 张手牌中选 3 张出牌（返回手牌下标）。骨架恒定占位。
pub fn chooseThree(cards: [5]Card) [3]usize {
    _ = cards;
    return .{ 0, 1, 2 };
}

test "占位实现返回三张不重复下标" {
    const cards = [_]Card{
        .{ .kind = .arts, .servant_index = 0 },
        .{ .kind = .quick, .servant_index = 1 },
        .{ .kind = .buster, .servant_index = 2 },
        .{ .kind = .arts, .servant_index = 0 },
        .{ .kind = .quick, .servant_index = 1 },
    };
    const pick = chooseThree(cards);
    try std.testing.expectEqual(@as(usize, 3), pick.len);
    try std.testing.expect(pick[0] != pick[1] and pick[1] != pick[2] and pick[0] != pick[2]);
}
