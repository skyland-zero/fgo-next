//! 战斗规划纯函数：宝具伤害估算、NP 回收评分等（无 IO/设备依赖，便于单测）。
const std = @import("std");

/// Mooncell 职阶攻击力补正系数（对应 detect.zig 职阶枚举 0..14）。
pub fn classAtkMod(cls: i32) f64 {
    return switch (cls) {
        2 => 0.95, // Archer
        3 => 1.05, // Lancer
        5, 6 => 0.9, // Caster / Assassin
        7, 8, 9 => 1.1, // Berserker / Ruler / Avenger
        else => 1.0, // Shielder / Saber / Rider / Alterego / MoonCancer / Foreigner / Pretender / Beast
    };
}

/// Mooncell 宝具色卡倍率（0=Arts 1.0, 1=Quick 0.8, 2=Buster 1.5）。
pub fn npColorMod(np_color: u8) f64 {
    return switch (np_color) {
        1 => 0.8,
        2 => 1.5,
        else => 1.0,
    };
}

/// 估算宝具伤害（保守/常规）。按 Mooncell 公开公式：
/// ATK × 0.23 × 宝具倍率% × 宝具色卡倍率 × 职阶补正 × 职阶克制 × 技能等级系数 × (1 + 已施加增伤) × 随机数。
/// 未识别天地人属性/特攻/敌方隐藏耐性，仅作为相对比较与保守门控依据；不做精确承诺。
pub fn estimateNpDamageDetailed(
    atk: i32,
    np_mult_pct: i32,
    np_color: u8,
    attacker_class: i32,
    class_adv: f64,
    skill_scale: f64,
    buff_pct: f64,
    conservative: bool,
) i64 {
    if (np_mult_pct <= 0) return 0;
    const atk_f: f64 = @floatFromInt(@max(1000, atk));
    const mult_f: f64 = @as(f64, @floatFromInt(np_mult_pct)) / 100.0;
    // Mooncell 实际乱数下限为 0.9（范围 0.9~1.1）。
    const random_f: f64 = if (conservative) 0.9 else 1.0;
    const raw = atk_f * 0.23 * mult_f * npColorMod(np_color) * classAtkMod(attacker_class) *
        @max(0.5, class_adv) * @max(0.5, skill_scale) * @max(0.0, 1.0 + buff_pct) * random_f;
    return @intFromFloat(@round(@max(0.0, raw)));
}

/// 兼容旧签名的宝具伤害估算（默认 Arts 1.0 与职阶补正 1.0）。
pub fn estimateNpDamage(
    atk: i32,
    np_mult_pct: i32,
    class_adv: f64,
    skill_scale: f64,
    buff_pct: f64,
    conservative: bool,
) i64 {
    return estimateNpDamageDetailed(atk, np_mult_pct, 0, 1, class_adv, skill_scale, buff_pct, conservative);
}

/// 指令卡 NP 回收相对评分（Arts=3, Quick=1, Buster=0；位置倍率 1/1.5/2；Arts 首卡额外 +1 系数）。
/// 只用于选卡时的相对收益，不需要从者实际 NP 率。
pub fn npGainScore(color: u8, pos: usize, arts_first: bool) f64 {
    const base: f64 = switch (color) {
        0 => 3.0,
        1 => 1.0,
        else => 0.0,
    };
    const pos_mult: f64 = switch (pos) {
        0 => 1.0,
        1 => 1.5,
        else => 2.0,
    };
    const add: f64 = if (arts_first and base > 0.0) 1.0 else 0.0;
    return (base + add) * pos_mult;
}

/// 选卡 NP 回收总分：非宝具卡按颜色/位置计算，宝具卡本身不计回收；
/// 若首张宝具卡为 Arts（colors[picks[0]] == 0），后续普通卡仍享受 Arts 首卡加成。
pub fn handNpGain(colors: []const u8, picks: []const usize, first_pick_np: bool) f64 {
    if (picks.len == 0) return 0.0;
    const first_color: u8 = if (picks[0] < colors.len) colors[picks[0]] else 255;
    const arts_first = first_color == 0;
    var sum: f64 = 0.0;
    for (picks, 0..) |p, i| {
        if (first_pick_np and i == 0) continue;
        if (p >= 5 or p >= colors.len) continue;
        sum += npGainScore(colors[p], i, arts_first);
    }
    return sum;
}

/// 单个敌方目标受击后的 Break 安全扣除：不把溢出伤害计入下一血条。
/// 返回本血条剩余（0 表示当前血条被击破，不再为后续模拟提供负血）。
pub fn applyBarDamage(hp: i64, dmg: i64) i64 {
    if (hp <= 0) return 0;
    return @max(0, hp - @max(0, dmg));
}

/// 逻辑槽位 -> 当前存活/在场友方目标列下标（列只包含 active 槽位，按左到右）。
/// 目标槽位不活跃时回退到第一个活跃槽位所在列。
pub fn targetColumnForActive(active: [3]bool, slot: usize) usize {
    var any = false;
    for (active) |a| {
        if (a) {
            any = true;
            break;
        }
    }
    if (!any) return 0;
    var target = slot;
    if (target >= 3 or !active[target]) {
        target = 0;
        for (0..3) |i| {
            if (active[i]) {
                target = i;
                break;
            }
        }
    }
    var col: usize = 0;
    for (0..target) |i| {
        if (active[i]) col += 1;
    }
    return col;
}

pub const ImmortalObservation = struct {
    streak: u8 = 0,
    mark: bool = false,
    clear: bool = false,
};

/// 无限战续观察：仅当连续 2 回合有受击证据且 HP 未下降（且仍有其他敌人）才标记；
/// 单次 HP 不降（可能恰好 Break 换满血新条）不标记；HP 下降立即请求清除误标。
pub fn observeImmortal(prev_hp: i64, cur_hp: i64, other_alive: bool, prev_streak: u8) ImmortalObservation {
    if (prev_hp > 0 and cur_hp > 0 and cur_hp < prev_hp) {
        return .{ .streak = 0, .mark = false, .clear = true };
    }
    if (prev_hp > 0 and cur_hp >= prev_hp and other_alive) {
        const s: u8 = @min(3, prev_streak +| 1);
        return .{ .streak = s, .mark = s >= 2, .clear = false };
    }
    return .{};
}

test "宝具伤害估算：倍率/克制/保守区间单调" {
    const a = estimateNpDamage(12000, 300, 1.0, 1.0, 0.0, false);
    const b = estimateNpDamage(12000, 450, 1.0, 1.0, 0.0, false);
    try std.testing.expect(b > a);
    const adv2 = estimateNpDamage(12000, 300, 2.0, 1.0, 0.0, false);
    const neu = estimateNpDamage(12000, 300, 1.0, 1.0, 0.0, false);
    try std.testing.expect(adv2 > neu);
    const cons = estimateNpDamage(12000, 300, 1.0, 1.0, 0.0, true);
    try std.testing.expect(cons < a);
    try std.testing.expectEqual(@as(i64, 0), estimateNpDamage(12000, 0, 2.0, 1.0, 0.0, false));
    const buff = estimateNpDamage(12000, 300, 1.0, 1.0, 0.5, false);
    try std.testing.expect(buff > a);
}

test "NP 回收评分与手牌计算" {
    try std.testing.expect(npGainScore(0, 0, false) > npGainScore(1, 0, false));
    try std.testing.expect(npGainScore(2, 0, false) == 0.0);
    try std.testing.expect(npGainScore(0, 2, false) > npGainScore(0, 0, false));
    try std.testing.expect(npGainScore(0, 0, true) > npGainScore(0, 0, false));
    const colors = [_]u8{ 0, 2, 1, 2, 0 };
    try std.testing.expect(handNpGain(&colors, &.{ 0, 1, 2 }, false) > 0.0);
    try std.testing.expectEqual(@as(f64, 0.0), handNpGain(&colors, &.{ 5, 6, 7 }, true));
    // 首张蓝宝具（index 5, color=0）应给予后续普通卡蓝首卡加成；红宝具（index 5, color=2）则不给。
    const c_arts_np = [_]u8{ 0, 1, 2, 2, 2, 0, 2, 2 };
    const c_buster_np = [_]u8{ 0, 1, 2, 2, 2, 2, 2, 2 };
    try std.testing.expectApproxEqAbs(@as(f64, 3.0), handNpGain(&c_arts_np, &.{ 5, 1, 2 }, true), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 1.5), handNpGain(&c_buster_np, &.{ 5, 1, 2 }, true), 1e-9);
}

test "Break 单血条伤害不溢出" {
    try std.testing.expectEqual(@as(i64, 0), applyBarDamage(10000, 25000));
    try std.testing.expectEqual(@as(i64, 4000), applyBarDamage(10000, 6000));
    try std.testing.expectEqual(@as(i64, 0), applyBarDamage(0, 6000));
}

test "目标列映射：前排减员时按存活列计算" {
    try std.testing.expectEqual(@as(usize, 0), targetColumnForActive(.{ true, true, true }, 0));
    try std.testing.expectEqual(@as(usize, 2), targetColumnForActive(.{ true, true, true }, 2));
    // 槽位 1 阵亡：只剩槽位 0、2，实际目标列为 0、1
    try std.testing.expectEqual(@as(usize, 0), targetColumnForActive(.{ true, false, true }, 0));
    try std.testing.expectEqual(@as(usize, 1), targetColumnForActive(.{ true, false, true }, 2));
    // 非活跃目标回退到首个活跃槽位列 0
    try std.testing.expectEqual(@as(usize, 0), targetColumnForActive(.{ true, false, true }, 1));
    try std.testing.expectEqual(@as(usize, 0), targetColumnForActive(.{ false, false, true }, 2));
}

test "无限战续：Break 单次满血不误判，连续两次才标记，HP 下降清除" {
    const o1 = observeImmortal(100000, 100000, true, 0);
    try std.testing.expectEqual(@as(u8, 1), o1.streak);
    try std.testing.expect(!o1.mark);
    const o2 = observeImmortal(100000, 100000, true, 1);
    try std.testing.expectEqual(@as(u8, 2), o2.streak);
    try std.testing.expect(o2.mark);
    const o3 = observeImmortal(100000, 80000, true, 2);
    try std.testing.expect(o3.clear);
    try std.testing.expectEqual(@as(u8, 0), o3.streak);
    // 只有一个敌人时不标记（主线单 Boss 无需规避）
    const o4 = observeImmortal(50000, 60000, false, 2);
    try std.testing.expect(!o4.mark);
}
