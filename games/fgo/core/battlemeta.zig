//! 结构化战斗元数据（M1 数据层）。
//!
//! 数据由 `games/fgo/tools/gen_battlemeta.zig` 从 MaaFgo catalog.json / mystic_code_data.json
//! （AGPL-3.0，只取数据不拷贝代码）生成，经 build.zig 匿名导入内嵌：
//!   - games/fgo/tables/battlemeta.tsv：每行一个从者（id=collectionNo）
//!   - games/fgo/tables/mysticcode.tsv：每行一个御主礼装（28 套）
//!
//! 生命周期：
//!   - `loadBattleMeta` / `loadMysticCodes` 返回的切片归调用方所有，
//!     调用方只需 `allocator.free(rows)`；
//!   - 行内的 `opt_kinds`、`name`、`male_icon`、`female_icon` 直接借用
//!     内嵌 TSV 的常量内存（进程生命周期），不要单独释放。
//!
//! tags 位定义与生成脚本完全一致（见 games/fgo/tools/gen_battlemeta.zig 顶部注释）。

const std = @import("std");

const battlemeta_tsv = @embedFile("battlemeta_tsv");
const mysticcode_tsv = @embedFile("mysticcode_tsv");

/// 技能 tags 位掩码（u32）。
pub const SkillBits = struct {
    /// 1: upAtk / 对敌 downDefence / 特攻类增伤
    pub const atk_up: u32 = 1 << 0;
    /// 2: upCommandall / upCommandatk / 对敌 downDefencecommandall（指令卡性能）
    pub const card_up: u32 = 1 << 1;
    /// 4: upNpdamage（宝具威力提升）
    pub const np_dmg: u32 = 1 << 2;
    /// 8: upCriticaldamage / upStarweight / upCriticalpoint
    pub const crit_up: u32 = 1 << 3;
    /// 16: gainNp（充能；charge_np 为最高 skill_level 末值）
    pub const np_charge: u32 = 1 << 4;
    /// 32: upNp / regainNp / upDropnp（NP 获得 / 每回合获得类）
    pub const np_gain: u32 = 1 << 5;
    /// 64: gainStar / regainStar / upCriticalpoint
    pub const star: u32 = 1 << 6;
    /// 128: invincible/avoidance/upDefence/guts/目标集中/pierceDefence 等防御生存类
    pub const survive: u32 = 1 << 7;
    /// 256: gainHp / regainHp（生命值回复）
    pub const heal: u32 = 1 << 8;
    /// 512: 对敌 delayNpturn/donotAct/donotNoble/donotSkill/instantDeath 等控制或 debuff
    pub const control: u32 = 1 << 9;
    /// 1024: 效果 target 为 ptAll/ptOne/ptOther/party（含 ptOneOther）或 targets 含这些
    pub const team_ally: u32 = 1 << 10;
    /// 2048: 有 turns 的 effect 最大 turns==1；无结构化 turns 时 detail 明确仅 1 回合
    pub const short_1t: u32 = 1 << 11;
    /// 4096: pierceInvincible / pierceSpecialInvincible / 无敌贯通 / 对肃正防御贯通
    pub const pierce_invincible: u32 = 1 << 12;
    /// 8192: pierceDefence / 无视防御
    pub const ignore_defence: u32 = 1 << 13;
    /// 16384: 解除弱化 / 弱化状态解除 / 精神异常解除 / 对己方 subState 等
    pub const cleanse: u32 = 1 << 14;
    /// 32768: 对敌 delayNpturn / detail 充能减少
    pub const enemy_charge_down: u32 = 1 << 15;
    /// 65536: 对敌任意 down* / 控制 / 即死 / 灼伤毒诅咒等
    pub const debuff: u32 = 1 << 16;
    /// 131072: breakAvoidance（必中）/ detail 必中
    pub const sure_hit: u32 = 1 << 17;
    /// 262144: 对敌强化解除（敌方 buff 清除，如伊凡幕间魔导书结界）。
    pub const enemy_buff_remove: u32 = 1 << 18;
    /// 524288: 毅力/战续（同时置位 survive）。
    pub const guts: u32 = 1 << 19;
    /// 1048576: 对肃正防御（同时置位 survive）。
    pub const anti_purge: u32 = 1 << 20;
    /// 2097152: 目标集中/嘲讽（同时置位 survive）。
    pub const taunt: u32 = 1 << 21;
    /// 4194304: 特攻/特殊威力提升（同时置位 atk_up）。
    pub const special_mod: u32 = 1 << 22;
    /// 8388608: 伤害附加（dmg plus）。
    pub const dmg_plus: u32 = 1 << 23;
    /// 16777216: Hits 数提升 / 攻击次数增加。
    pub const hits_up: u32 = 1 << 24;
    /// 33554432: 对敌毅力解除。
    pub const guts_remove: u32 = 1 << 25;
    /// 67108864: 无敌（不含无敌贯通/解除/对肃正；同时置位 survive）。
    pub const invincible: u32 = 1 << 26;
};

/// 宝具 np_flags 位掩码。
pub const NpFlags = struct {
    /// 1: 有伤害宝具（damageNp/damageNpPierce/damageNpIndividual 或 detail 明确攻击）
    pub const damage: u32 = 1 << 0;
    /// 2: 含对己方增益效果
    pub const ally_buff: u32 = 1 << 1;
    /// 4: 含对敌方减益/控制
    pub const enemy_debuff: u32 = 1 << 2;
};

pub const SkillBattleMeta = struct {
    tags: u32 = 0,
    charge_np: i32 = 0,
    cd: i32 = 6,
    /// 0=none, 1=ally, 2=enemy, 3=option
    target_kind: u8 = 0,
    opt_count: u8 = 0,
    /// 分号分隔的选项分类码；无菜单时为空切片。
    opt_kinds: []const u8 = "",
    turns: u8 = 0,
    /// 发动所需最低 NP（%），如 U-奥尔加玛丽 S3=100、岸波白野 S1=10、伊丽莎白〔勇者〕S3=50。
    min_np: u16 = 0,

    pub fn has(self: SkillBattleMeta, mask: u32) bool {
        return (self.tags & mask) != 0;
    }
};

pub const ServantBattleMeta = struct {
    id: i32,
    atk: i32,
    /// 0=single(ST), 1=aoe, 2=support/未知
    np_type: u8,
    /// 0=Arts, 1=Quick, 2=Buster
    np_color: u8,
    np_mult1: i32,
    np_mult5: i32,
    np_flags: u32,
    skills: [3]SkillBattleMeta,
};

pub const MysticCodeMeta = struct {
    id: i32,
    name: []const u8,
    order_change: bool,
    male_icon: []const u8,
    female_icon: []const u8,
    skills: [3]SkillBattleMeta,
};

/// 凯妮斯幕间 2/2 限定御主礼装「战神阿瑞斯 ARES」（静态技能表，不依赖图标模板）。
pub const ares_id: i32 = 9001;
pub const ares_mystic_code: MysticCodeMeta = .{
    .id = ares_id,
    .name = "战神阿瑞斯 ARES",
    .order_change = false,
    .male_icon = "",
    .female_icon = "",
    .skills = .{
        // 军神之剑：对敌单体 10,000 + 切上一个部件 + 宙斯全体降防 100%(3T)，CD5
        .{ .tags = SkillBits.atk_up | SkillBits.debuff, .charge_np = 0, .cd = 5, .target_kind = 2, .turns = 3 },
        // 鲜红的一击：对敌单体 10,000 + 切下一个部件 + 宙斯全体充能 -2，CD5
        .{ .tags = SkillBits.enemy_charge_down, .charge_np = 0, .cd = 5, .target_kind = 2, .turns = 0 },
        // 军神的咆哮：解除宙斯全体强化 + 己方攻击 +50%(1T) + 己方全体 NP+20%，CD8
        .{ .tags = SkillBits.enemy_buff_remove | SkillBits.atk_up | SkillBits.np_charge, .charge_np = 20, .cd = 8, .target_kind = 0, .turns = 1 },
    },
};

fn nextField(fields: anytype) ![]const u8 {
    return fields.next() orelse error.InvalidData;
}

fn parseIntField(comptime T: type, fields: anytype) !T {
    const token = try nextField(fields);
    return std.fmt.parseInt(T, token, 10) catch error.InvalidData;
}

fn parseSkillMeta(fields: anytype, comptime include_options: bool) !SkillBattleMeta {
    var skill = SkillBattleMeta{};
    skill.tags = try parseIntField(u32, fields);
    skill.charge_np = try parseIntField(i32, fields);
    skill.cd = try parseIntField(i32, fields);
    const target_raw = try parseIntField(i32, fields);
    skill.target_kind = @intCast(std.math.clamp(target_raw, 0, 3));
    if (include_options) {
        const opt_count_raw = try parseIntField(i32, fields);
        skill.opt_count = @intCast(std.math.clamp(opt_count_raw, 0, 255));
        const kinds = try nextField(fields);
        skill.opt_kinds = if (std.mem.eql(u8, kinds, "-")) "" else kinds;
        const turns_raw = try parseIntField(i32, fields);
        skill.turns = @intCast(std.math.clamp(turns_raw, 0, 255));
        const min_np_raw = try parseIntField(i32, fields);
        skill.min_np = @intCast(std.math.clamp(min_np_raw, 0, 1000));
    }
    return skill;
}

/// 解析内嵌 battlemeta.tsv（首行表头跳过）。返回值归调用方释放；
/// opt_kinds 借用内嵌表常量内存。
pub fn loadBattleMeta(allocator: std.mem.Allocator) ![]ServantBattleMeta {
    var rows: std.ArrayList(ServantBattleMeta) = .empty;
    errdefer rows.deinit(allocator);

    var lines = std.mem.splitScalar(u8, battlemeta_tsv, '\n');
    _ = lines.next(); // 表头
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, "\r");
        if (trimmed.len == 0) continue;

        var fields = std.mem.splitScalar(u8, trimmed, '\t');
        const id = try parseIntField(i32, &fields);
        const atk = try parseIntField(i32, &fields);
        const np_type_raw = try parseIntField(i32, &fields);
        const np_color_raw = try parseIntField(i32, &fields);
        const np_mult1 = try parseIntField(i32, &fields);
        const np_mult5 = try parseIntField(i32, &fields);
        const np_flags = try parseIntField(u32, &fields);

        var skills: [3]SkillBattleMeta = undefined;
        for (0..3) |i| {
            skills[i] = try parseSkillMeta(&fields, true);
        }
        if (fields.next() != null) return error.InvalidData;

        try rows.append(allocator, .{
            .id = id,
            .atk = atk,
            .np_type = @intCast(std.math.clamp(np_type_raw, 0, 2)),
            .np_color = @intCast(std.math.clamp(np_color_raw, 0, 2)),
            .np_mult1 = np_mult1,
            .np_mult5 = np_mult5,
            .np_flags = np_flags,
            .skills = skills,
        });
    }
    return rows.toOwnedSlice(allocator);
}

pub fn findBattleMeta(rows: []const ServantBattleMeta, id: i32) ?*const ServantBattleMeta {
    for (rows) |*row| {
        if (row.id == id) return row;
    }
    return null;
}

/// 解析内嵌 mysticcode.tsv（首行表头跳过）。返回值归调用方释放；
/// name/male_icon/female_icon 借用内嵌表常量内存。
pub fn loadMysticCodes(allocator: std.mem.Allocator) ![]MysticCodeMeta {
    var rows: std.ArrayList(MysticCodeMeta) = .empty;
    errdefer rows.deinit(allocator);

    var lines = std.mem.splitScalar(u8, mysticcode_tsv, '\n');
    _ = lines.next(); // 表头
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, "\r");
        if (trimmed.len == 0) continue;

        var fields = std.mem.splitScalar(u8, trimmed, '\t');
        const id = try parseIntField(i32, &fields);
        const name = try nextField(&fields);
        const order_raw = try parseIntField(i32, &fields);
        if (order_raw != 0 and order_raw != 1) return error.InvalidData;
        const male_icon = try nextField(&fields);
        const female_icon = try nextField(&fields);

        var skills: [3]SkillBattleMeta = undefined;
        for (0..3) |i| {
            skills[i] = try parseSkillMeta(&fields, false);
        }
        if (fields.next() != null) return error.InvalidData;

        try rows.append(allocator, .{
            .id = id,
            .name = name,
            .order_change = order_raw == 1,
            .male_icon = male_icon,
            .female_icon = female_icon,
            .skills = skills,
        });
    }
    return rows.toOwnedSlice(allocator);
}

pub fn findMysticCode(rows: []const MysticCodeMeta, id: i32) ?*const MysticCodeMeta {
    for (rows) |*row| {
        if (row.id == id) return row;
    }
    return null;
}

const cache_alloc = std.heap.smp_allocator;
var cache_lock: std.atomic.Value(u8) = .init(0);

fn lockCache() void {
    while (cache_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        std.atomic.spinLoopHint();
    }
}

fn unlockCache() void {
    cache_lock.store(0, .release);
}

var battlemeta_rows: []const ServantBattleMeta = &.{};
var battlemeta_idx: std.AutoHashMapUnmanaged(i32, usize) = .empty;
var battlemeta_ready = std.atomic.Value(bool).init(false);

pub fn getBattleMeta() []const ServantBattleMeta {
    if (battlemeta_ready.load(.acquire)) return battlemeta_rows;
    lockCache();
    defer unlockCache();
    if (!battlemeta_ready.load(.monotonic)) {
        if (loadBattleMeta(cache_alloc)) |rows| {
            if (battlemeta_idx.ensureTotalCapacity(cache_alloc, @intCast(rows.len))) |_| {
                for (rows, 0..) |r, i| battlemeta_idx.putAssumeCapacity(r.id, i);
                battlemeta_rows = rows;
                battlemeta_ready.store(true, .release);
            } else |_| {
                cache_alloc.free(rows);
            }
        } else |_| {}
    }
    return battlemeta_rows;
}

pub fn lookupBattleMeta(id: i32) ?*const ServantBattleMeta {
    const rows = getBattleMeta();
    const i = battlemeta_idx.get(id) orelse return null;
    return &rows[i];
}

var mystic_rows: []const MysticCodeMeta = &.{};
var mystic_idx: std.AutoHashMapUnmanaged(i32, usize) = .empty;
var mystic_ready = std.atomic.Value(bool).init(false);

pub fn getMysticCodes() []const MysticCodeMeta {
    if (mystic_ready.load(.acquire)) return mystic_rows;
    lockCache();
    defer unlockCache();
    if (!mystic_ready.load(.monotonic)) {
        if (loadMysticCodes(cache_alloc)) |rows| {
            if (mystic_idx.ensureTotalCapacity(cache_alloc, @intCast(rows.len))) |_| {
                for (rows, 0..) |r, i| mystic_idx.putAssumeCapacity(r.id, i);
                mystic_rows = rows;
                mystic_ready.store(true, .release);
            } else |_| {
                cache_alloc.free(rows);
            }
        } else |_| {}
    }
    return mystic_rows;
}

pub fn lookupMysticCode(id: i32) ?*const MysticCodeMeta {
    const rows = getMysticCodes();
    const i = mystic_idx.get(id) orelse return null;
    return &rows[i];
}

test "battlemeta 解析与查找" {
    const alloc = std.testing.allocator;
    const rows = try loadBattleMeta(alloc);
    defer alloc.free(rows);

    try std.testing.expect(rows.len > 450);
    const mash = findBattleMeta(rows, 1).?;
    try std.testing.expectEqual(@as(i32, 1), mash.id);
    try std.testing.expect(mash.atk > 0);
    try std.testing.expectEqual(@as(usize, 3), mash.skills.len);
    const artoria = findBattleMeta(rows, 2).?;
    try std.testing.expectEqual(@as(u8, 1), artoria.np_type);
    try std.testing.expectEqual(@as(u8, 2), artoria.np_color);
    try std.testing.expect(findBattleMeta(rows, -999) == null);

    const fox = findBattleMeta(rows, 259).?;
    try std.testing.expectEqual(@as(u8, 3), fox.skills[2].opt_count);
    try std.testing.expect(fox.skills[2].opt_kinds.len > 0);
}

test "mysticcode 解析与查找" {
    const alloc = std.testing.allocator;
    const rows = try loadMysticCodes(alloc);
    defer alloc.free(rows);

    try std.testing.expectEqual(@as(usize, 28), rows.len);
    const combat = findMysticCode(rows, 20).?;
    try std.testing.expect(combat.order_change);
    try std.testing.expectEqualStrings("mystic_codes/masterequip00021.png", combat.male_icon);
    try std.testing.expectEqualStrings("mystic_codes/masterequip00022.png", combat.female_icon);
    try std.testing.expect(!findMysticCode(rows, 1).?.order_change);
    try std.testing.expect(findMysticCode(rows, 9999) == null);
}
