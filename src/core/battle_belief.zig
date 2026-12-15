//! 战斗信念状态：记录本场已施放技能/增益与最近决策，供规划与 trace 输出使用。
const std = @import("std");

pub const CastRecord = struct {
    turn: i64 = 0,
    pos: u8 = 0,
    skill: u8 = 0,
    target: u8 = 0,
    zero_based: bool = true,
    offense_buff: bool = false,
    duration: u8 = 0,
};

/// 轻量信念状态：只保留近期施放记录，不逐帧分配。
pub const BattleBelief = struct {
    casts: [48]CastRecord = undefined,
    cast_len: usize = 0,
    last_stage: i64 = -1,

    pub fn resetStage(self: *BattleBelief, stage: i64) void {
        if (self.last_stage != stage) {
            self.last_stage = stage;
            self.cast_len = 0;
        }
    }

    pub fn recordCast(
        self: *BattleBelief,
        turn: i64,
        pos: usize,
        skill: usize,
        target: usize,
        offense_buff: bool,
        duration: u8,
    ) void {
        if (self.cast_len >= self.casts.len) {
            // 丢弃最旧一半，保持 O(1) 平摊
            const half = self.casts.len / 2;
            std.mem.copyForwards(CastRecord, self.casts[0 .. self.cast_len - half], self.casts[half..self.cast_len]);
            self.cast_len -= half;
        }
        self.casts[self.cast_len] = .{
            .turn = turn,
            .pos = @intCast(@min(255, pos)),
            .skill = @intCast(@min(255, skill)),
            .target = @intCast(@min(255, target)),
            .offense_buff = offense_buff,
            .duration = duration,
        };
        self.cast_len += 1;
    }

    /// 估算当前回合目标从者身上“已施放且仍生效”的增伤 Buff 累计比例。
    /// 由于无法识别全部敌方强解/驱散，这仅作为规划参考；高难下保守策略会降低依赖。
    pub fn offenseBuffBonus(self: *const BattleBelief, pos: usize, current_turn: i64) f64 {
        var bonus: f64 = 0.0;
        var i: usize = 0;
        while (i < self.cast_len) : (i += 1) {
            const c = self.casts[i];
            if (!c.offense_buff) continue;
            if (@as(usize, c.target) != pos) continue;
            const dur: i64 = if (c.duration == 0) 1 else @as(i64, c.duration);
            // 施放当回合算第 1 回合；3T = cast_turn .. cast_turn+2
            if (current_turn >= c.turn and current_turn < c.turn + dur) {
                bonus += 0.25;
            }
        }
        return @min(0.8, bonus);
    }

    pub fn castsOnTurn(self: *const BattleBelief, turn: i64) usize {
        var n: usize = 0;
        var i: usize = 0;
        while (i < self.cast_len) : (i += 1) {
            if (self.casts[i].turn == turn) n += 1;
        }
        return n;
    }

    pub fn formatSummary(self: *const BattleBelief, buf: []u8, pos: usize, turn: i64) []const u8 {
        const bonus = self.offenseBuffBonus(pos, turn);
        return std.fmt.bufPrint(buf, "信念: 共记录{d}次施放, 本回合{d}次, 目标位{d}估计增伤+{d:.0}%", .{
            self.cast_len, self.castsOnTurn(turn), pos + 1, bonus * 100.0,
        }) catch "信念: (格式化失败)";
    }
};

test "信念状态：增益持续回合与目标筛选" {
    var b = BattleBelief{};
    b.resetStage(1);
    b.recordCast(1, 0, 1, 2, true, 3);
    b.recordCast(1, 1, 0, 0, true, 1);
    try std.testing.expect(b.offenseBuffBonus(2, 1) > 0.0);
    try std.testing.expect(b.offenseBuffBonus(2, 3) > 0.0);
    try std.testing.expectEqual(@as(f64, 0.0), b.offenseBuffBonus(2, 4));
    try std.testing.expect(b.offenseBuffBonus(0, 2) == 0.0); // 1T 已过期
    try std.testing.expectEqual(@as(usize, 2), b.castsOnTurn(1));
    var buf: [128]u8 = undefined;
    const s = b.formatSummary(&buf, 2, 1);
    try std.testing.expect(std.mem.indexOf(u8, s, "信念") != null);
}
