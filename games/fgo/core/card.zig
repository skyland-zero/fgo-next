//! 选卡打分（Phase 3 切片 2，2026-12-13）。
//!
//! 公式逐字平移 FGO-py 的 `ClassicTurn.selectCard` 无宝具分支（fgoKernel.py）——
//! 它是队伍无关的纯手牌打分：60 种有序组合（5P3）全枚举取最大。
//! 感知口径（`fgoDetect`）：卡色 0=Arts/1=Quick/2=Buster、克制 0=普通/1=弱点/2=抗性、
//! 暴击星数 0..9（率 = 星数/10）。注意 Classic 分支的卡色权重为 [.8, 1., 1.1]
//! （Arts/Quick/Buster 序），与同文件 `Turn.evaluate` 的 [1, .8, 1.1] 不同——
//! 移植期逐字平移、不"修正"，差异在 turn 切片引入 Turn 评分时再收敛并记录。
//!
//! 未做（turn 切片接）：宝具就绪时的 NP 优先填位（Classic 的 hougu 分支排序）、
//! `Turn.evaluate` 的带状态评分（敌方血量/充能、NP 就绪加成）、
//! MaaFgo decider 的补牌分层（brave 12 / mighty 8 / same_color 5 权重族）。

const std = @import("std");

/// 战斗节奏与风控开关：fast=极限省时(3T/速刷默认)；safe=稳健高难(防翻车)。
pub const BattleProfile = enum { fast, safe };

/// 卡色（枚举序与 FGO-py getCardColor 的 select 下标一致：ARTS, QUICK, BUSTER）。
pub const CardColor = enum(u8) { arts = 0, quick = 1, buster = 2 };

/// 相性（getCardResist：WEAK→1、RESIST→2、其余→0）。
pub const Resist = enum(u8) { neutral = 0, weak = 1, resist = 2 };

/// 单张手牌的打分输入（由 detect 的 CardColors/CardResist/CardCritical/CardSealed/CardGroup 喂入）。
pub const CardScoreInput = struct {
    color: CardColor,
    resist: Resist = .neutral,
    /// 暴击星数 0..9（率 = /10）；封印卡由 sealed 标记、crit 不生效。
    crit_stars: u8 = 0,
    sealed: bool = false,
    /// 同从者分组号（同一从者的三张卡同号；判连锁用）。
    group: u8 = 0,
};

/// 卡色权重（ClassicTurn.selectCard 原值，序 arts/quick/buster）。
pub const color_weight = [3]f64{ 0.8, 1.0, 1.1 };
/// 相性权重（普通/弱点/抗性）。
pub const resist_weight = [3]f64{ 1.0, 1.7, 0.6 };
/// 出牌位置权重（第 1/2/3 张）。
pub const position_weight = [3]f64{ 1.0, 1.2, 1.4 };

fn colorW(c: CardScoreInput) f64 {
    return color_weight[@backingInt(c.color)];
}
fn resistW(c: CardScoreInput) f64 {
    return resist_weight[@backingInt(c.resist)];
}

/// 一个有序三组合的分数（ClassicTurn 公式逐字平移）：
///   Σ_i (firstBonus + posW[i]*colorW[card_i]) * (1+critRate) * resistW * (未封印)
///   + (未封印) * (4.8*同色链 + (firstBonus+1)*(同色链?3:1.8)*同组*resistW[首卡])
/// 其中 firstBonus 为 0.3（首卡为权重 1.1 的红卡，即 Buster）否则 0，
/// 且按原公式 firstBonus 加到每一张的项内（照源实现，不"优化"）。
pub fn comboScore(cards: [5]CardScoreInput, combo: [3]usize) f64 {
    const first_bonus: f64 = if (colorW(cards[combo[0]]) == 1.1) 0.3 else 0.0;
    const color_chain = cards[combo[0]].color == cards[combo[1]].color and
        cards[combo[1]].color == cards[combo[2]].color;
    const same_group = cards[combo[0]].group == cards[combo[1]].group and
        cards[combo[1]].group == cards[combo[2]].group;
    var any_sealed = false;
    var score: f64 = 0;
    for (combo, 0..) |idx, pos| {
        const c = cards[idx];
        if (c.sealed) any_sealed = true;
        const crit_rate: f64 = @as(f64, @floatFromInt(c.crit_stars)) / 10.0;
        const term = (first_bonus + position_weight[pos] * colorW(c)) *
            (1.0 + crit_rate) * resistW(c) * @as(f64, @floatFromInt(@intFromBool(!c.sealed)));
        score += term;
    }
    if (!any_sealed) {
        score += 4.8 * @as(f64, @floatFromInt(@intFromBool(color_chain))) +
            (first_bonus + 1.0) * (if (color_chain) @as(f64, 3.0) else 1.8) *
                @as(f64, @floatFromInt(@intFromBool(same_group))) * resistW(cards[combo[0]]);
    }
    return score;
}

/// 从 5 张手牌中选最优有序三张（60 排列全枚举；平局保持字典序首个，与源 max 语义一致）。
pub fn chooseCards(cards: [5]CardScoreInput) [3]usize {
    var best: [3]usize = .{ 0, 1, 2 };
    var best_score: f64 = -std.math.inf(f64);
    var a: usize = 0;
    while (a < 5) : (a += 1) {
        var b: usize = 0;
        while (b < 5) : (b += 1) {
            if (b == a) continue;
            var c: usize = 0;
            while (c < 5) : (c += 1) {
                if (c == a or c == b) continue;
                const combo = [_]usize{ a, b, c };
                const s = comboScore(cards, combo);
                if (s > best_score) {
                    best_score = s;
                    best = combo;
                }
            }
        }
    }
    return best;
}

// ---- 测试（按 FGO-py ClassicTurn.selectCard 公式手算对拍） ----

fn hand(spec: [5]CardScoreInput) [5]CardScoreInput {
    return spec;
}

test "comboScore 手算对拍（异色无连锁）" {
    const cards = hand(.{
        .{ .color = .buster, .group = 0 },
        .{ .color = .arts, .group = 1 },
        .{ .color = .quick, .group = 2 },
        .{ .color = .arts, .group = 0 },
        .{ .color = .quick, .group = 1 },
    });
    // 首卡 Buster：firstBonus=.3；项：(.3+1*1.1)+(.3+1.2*.8)+(.3+1.4*1.) = 1.4+1.26+1.7 = 4.36
    try std.testing.expectApproxEqAbs(@as(f64, 4.36), comboScore(cards, .{ 0, 1, 2 }), 1e-9);
    // 首卡 Quick：firstBonus=0；项：1*1. + 1.2*1.1 + 1.4*.8 = 1+1.32+1.12 = 3.44
    try std.testing.expectApproxEqAbs(@as(f64, 3.44), comboScore(cards, .{ 2, 0, 1 }), 1e-9);
}

test "comboScore 同色链加成手算" {
    const cards = hand(.{
        .{ .color = .buster, .group = 0 },
        .{ .color = .buster, .group = 1 },
        .{ .color = .buster, .group = 2 },
        .{ .color = .arts, .group = 0 },
        .{ .color = .quick, .group = 1 },
    });
    // 项和 4.86 + 同色链 4.8（不同组，无同组加成）= 9.66
    try std.testing.expectApproxEqAbs(@as(f64, 9.66), comboScore(cards, .{ 0, 1, 2 }), 1e-9);
    // 同色同组（连携）再加 (0.3+1)*3*resist[首卡]=1.3*3*1=3.9 → 13.56
    const linked = hand(.{
        .{ .color = .buster, .group = 0 },
        .{ .color = .buster, .group = 0 },
        .{ .color = .buster, .group = 0 },
        .{ .color = .arts, .group = 1 },
        .{ .color = .quick, .group = 2 },
    });
    try std.testing.expectApproxEqAbs(@as(f64, 13.56), comboScore(linked, .{ 0, 1, 2 }), 1e-9);
}

test "chooseCards 选同色爆破三卡" {
    const cards = hand(.{
        .{ .color = .buster, .resist = .weak, .group = 0 },
        .{ .color = .buster, .resist = .weak, .group = 0 },
        .{ .color = .buster, .resist = .weak, .group = 0 },
        .{ .color = .arts, .group = 1 },
        .{ .color = .arts, .group = 2 },
    });
    try std.testing.expectEqual([_]usize{ 0, 1, 2 }, chooseCards(cards));
}

test "chooseCards 红卡置首（firstCardBonus）" {
    // 无三同色（蓝2绿2红1），排除同色链 4.8 的干扰：最优组合应把红卡放首位吃 0.3。
    const cards = hand(.{
        .{ .color = .arts, .group = 0 },
        .{ .color = .quick, .group = 1 },
        .{ .color = .arts, .group = 2 },
        .{ .color = .quick, .group = 0 },
        .{ .color = .buster, .group = 1 },
    });
    const pick = chooseCards(cards);
    try std.testing.expectEqual(@as(usize, 4), pick[0]); // Buster 置首吃 0.3
}

test "chooseCards 避开封印卡" {
    const cards = hand(.{
        .{ .color = .buster, .resist = .weak, .sealed = true, .group = 0 },
        .{ .color = .buster, .group = 0 },
        .{ .color = .buster, .group = 1 },
        .{ .color = .buster, .group = 2 },
        .{ .color = .arts, .group = 0 },
    });
    const pick = chooseCards(cards);
    for (pick) |idx| try std.testing.expect(idx != 0);
}

test "chooseCards 暴击与弱点加权" {
    // 同色蓝卡：0 号带 9 星暴击、1 号弱点；其余普通。最优三张必含 0 与 1。
    const cards = hand(.{
        .{ .color = .arts, .crit_stars = 9, .group = 0 },
        .{ .color = .arts, .resist = .weak, .group = 1 },
        .{ .color = .arts, .group = 2 },
        .{ .color = .quick, .group = 0 },
        .{ .color = .quick, .group = 1 },
    });
    const pick = chooseCards(cards);
    var has0 = false;
    var has1 = false;
    for (pick) |idx| {
        if (idx == 0) has0 = true;
        if (idx == 1) has1 = true;
    }
    try std.testing.expect(has0 and has1);
}

test "chooseCards 任意手牌返回三张不重复下标" {
    // 确定性伪随机扫 200 组手牌：结果恒为 5 选 3 的合法有序组合且不越界。
    var state: u32 = 0x1234_5678;
    const rnd = struct {
        fn next(s: *u32) u32 {
            s.* = s.* *% 1664525 +% 1013904223;
            return s.*;
        }
    };
    var iter: usize = 0;
    while (iter < 200) : (iter += 1) {
        var cards: [5]CardScoreInput = undefined;
        for (&cards) |*c| {
            c.* = .{
                .color = @fromBackingInt(@intCast(@as(u8, @intCast(rnd.next(&state) % 3)))),
                .resist = @fromBackingInt(@intCast(@as(u8, @intCast(rnd.next(&state) % 3)))),
                .crit_stars = @intCast(rnd.next(&state) % 10),
                .sealed = (rnd.next(&state) % 4) == 0,
                .group = @intCast(rnd.next(&state) % 3),
            };
        }
        const pick = chooseCards(cards);
        try std.testing.expect(pick[0] < 5 and pick[1] < 5 and pick[2] < 5);
        try std.testing.expect(pick[0] != pick[1] and pick[0] != pick[2] and pick[1] != pick[2]);
    }
}
