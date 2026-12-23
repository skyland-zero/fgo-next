//! 生成表（TSV 数据文件 + `@embedFile`，启动时解析 —— 见 PLAN.md 定版决策）。
//!
//! 当前只有 servantdata（FGO-py 元数据 servantData 的格式转换产物，
//! 由 `games/fgo/tools/gen_servantdata.ps1` 生成 `games/fgo/tables/servantdata.tsv`）：
//! 每行一个从者——id、职阶(class)、原始字段 x2..x4、宝具字段 np0/np1、
//! 三个技能的 (类型, 参数)。Turn 的技能分派只用 class 与技能二元组。
//! places/servantlist 等表在后续切片按同法生成（见 games/fgo/tables/README.md）。

const std = @import("std");

// 经 build.zig 的匿名导入引入（games/fgo/tables/ 在 framework/ 包外）。
const servantdata_tsv = @embedFile("servantdata_tsv");
const skillmeta_tsv = @embedFile("skillmeta_tsv");
const servantlist_tsv = @embedFile("servantlist_tsv");
const costumes_tsv = @embedFile("costumes_tsv");
const servantstats_tsv = @embedFile("servantstats_tsv");
const equiplist_tsv = @embedFile("equiplist_tsv");

pub const SkillTag = struct {
    pub const atk_up: u32 = 1 << 0;
    pub const card_up: u32 = 1 << 1;
    pub const np_dmg: u32 = 1 << 2;
    pub const crit_up: u32 = 1 << 3;
    pub const np_charge: u32 = 1 << 4;
    pub const np_gain: u32 = 1 << 5;
    pub const star: u32 = 1 << 6;
    pub const survive: u32 = 1 << 7;
    pub const heal: u32 = 1 << 8;
    pub const control: u32 = 1 << 9;
    pub const team_ally: u32 = 1 << 10;
    pub const short_1t: u32 = 1 << 11;

    pub const offense: u32 = atk_up | card_up | np_dmg | crit_up;
};

pub const SkillSlotMeta = struct {
    cd: i32 = 6,
    /// 0=none, 1=ally, 2=enemy, 3=option
    target_kind: u8 = 0,
    tags: u32 = 0,
    charge_np: i32 = 0,

    pub fn has(self: SkillSlotMeta, mask: u32) bool {
        return (self.tags & mask) != 0;
    }

    pub fn isPureDefensiveOrHeal(self: SkillSlotMeta) bool {
        const has_def_or_heal = self.has(SkillTag.survive | SkillTag.heal);
        const has_off_or_charge = self.has(SkillTag.offense | SkillTag.np_charge | SkillTag.np_gain | SkillTag.star);
        return has_def_or_heal and !has_off_or_charge;
    }
};

pub const ServantMetaRow = struct {
    id: i32,
    atk: i32,
    /// 0=single(ST), 1=aoe(Area), 2=support
    np_type: u8,
    /// 0=arts, 1=quick, 2=buster
    np_color: u8,
    np_score: i32,
    skills: [3]SkillSlotMeta,
};

pub fn loadServantMeta(allocator: std.mem.Allocator) ![]ServantMetaRow {
    var rows: std.ArrayList(ServantMetaRow) = .empty;
    errdefer rows.deinit(allocator);
    var lines = std.mem.splitScalar(u8, skillmeta_tsv, '\n');
    _ = lines.next();
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, "\r");
        if (trimmed.len == 0) continue;
        var cols: [17]i32 = undefined;
        var col_count: usize = 0;
        var fields = std.mem.splitScalar(u8, trimmed, '\t');
        while (fields.next()) |f| {
            if (col_count >= cols.len) break;
            cols[col_count] = std.fmt.parseInt(i32, f, 10) catch return error.InvalidData;
            col_count += 1;
        }
        if (col_count != 17) return error.InvalidData;
        try rows.append(allocator, .{
            .id = cols[0],
            .atk = cols[1],
            .np_type = @intCast(std.math.clamp(cols[2], 0, 2)),
            .np_color = @intCast(std.math.clamp(cols[3], 0, 2)),
            .np_score = cols[4],
            .skills = .{
                .{
                    .cd = cols[5],
                    .target_kind = @intCast(std.math.clamp(cols[6], 0, 3)),
                    .tags = @bitCast(cols[7]),
                    .charge_np = cols[8],
                },
                .{
                    .cd = cols[9],
                    .target_kind = @intCast(std.math.clamp(cols[10], 0, 3)),
                    .tags = @bitCast(cols[11]),
                    .charge_np = cols[12],
                },
                .{
                    .cd = cols[13],
                    .target_kind = @intCast(std.math.clamp(cols[14], 0, 3)),
                    .tags = @bitCast(cols[15]),
                    .charge_np = cols[16],
                },
            },
        });
    }
    return rows.toOwnedSlice(allocator);
}

pub fn findServantMeta(rows: []const ServantMetaRow, id: i32) ?*const ServantMetaRow {
    for (rows) |*r| {
        if (r.id == id) return r;
    }
    return null;
}

pub const ServantRow = struct {
    id: i32,
    class: i32,
    /// 宝具原始二元组（源 (e,f)；语义随 Turn 评分需要再收敛）。
    np: [2]i32,
    /// 三个技能的 (类型, 参数)（源 servantData 第 6 元组）。
    skills: [3][2]i32,
};

/// 解析内嵌 servantdata.tsv（首行表头跳过）。返回值归调用方释放。
pub fn loadServantData(allocator: std.mem.Allocator) ![]ServantRow {
    var rows: std.ArrayList(ServantRow) = .empty;
    errdefer rows.deinit(allocator);
    var lines = std.mem.splitScalar(u8, servantdata_tsv, '\n');
    _ = lines.next(); // 表头
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, "\r");
        if (trimmed.len == 0) continue;
        var cols: [13]i32 = undefined;
        var col_count: usize = 0;
        var fields = std.mem.splitScalar(u8, trimmed, '\t');
        while (fields.next()) |f| {
            if (col_count >= cols.len) break;
            cols[col_count] = std.fmt.parseInt(i32, f, 10) catch return error.InvalidData;
            col_count += 1;
        }
        if (col_count != 13) return error.InvalidData;
        try rows.append(allocator, .{
            .id = cols[0],
            .class = cols[1],
            .np = .{ cols[5], cols[6] },
            .skills = .{
                .{ cols[7], cols[8] },
                .{ cols[9], cols[10] },
                .{ cols[11], cols[12] },
            },
        });
    }
    return rows.toOwnedSlice(allocator);
}

/// 从者图鉴/头像表（MaaFgo servant_list.json 的格式转换，见 games/fgo/tools/gen_servantlist.ps1）。
/// 字符串字段直接借用内嵌表的内存；images 是逗号分隔的头像模板 stem（不含 .png）。
pub const ServantListRow = struct {
    id: []const u8,
    collection_no: i32,
    name: []const u8,
    class: []const u8,
    rarity: i32,
    images_raw: []const u8,
};

pub fn loadServantList(allocator: std.mem.Allocator) ![]ServantListRow {
    var rows: std.ArrayList(ServantListRow) = .empty;
    errdefer rows.deinit(allocator);
    var lines = std.mem.splitScalar(u8, servantlist_tsv, '\n');
    _ = lines.next(); // 表头
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, "\r");
        if (trimmed.len == 0) continue;
        var fields = std.mem.splitScalar(u8, trimmed, '\t');
        const id = fields.next() orelse return error.InvalidData;
        const collection_s = fields.next() orelse return error.InvalidData;
        const name = fields.next() orelse return error.InvalidData;
        const class = fields.next() orelse return error.InvalidData;
        const rarity_s = fields.next() orelse return error.InvalidData;
        const images = fields.next() orelse return error.InvalidData;
        try rows.append(allocator, .{
            .id = id,
            .collection_no = std.fmt.parseInt(i32, collection_s, 10) catch return error.InvalidData,
            .name = name,
            .class = class,
            .rarity = std.fmt.parseInt(i32, rarity_s, 10) catch return error.InvalidData,
            .images_raw = images,
        });
    }
    return rows.toOwnedSlice(allocator);
}

pub fn findServantListById(rows: []const ServantListRow, id: []const u8) ?*const ServantListRow {
    for (rows) |*r| {
        if (std.mem.eql(u8, r.id, id)) return r;
    }
    return null;
}

/// 从者数值成长表（Atlas Academy nice 的 atkGrowth/hpGrowth 每级绝对值，games/fgo/tools/gen_servantstats.zig 生成）。
/// atk_raw/hp_raw 为逗号分隔的每级数值（下标 = 等级-1），仅供选人身份核验。
pub const ServantStatsRow = struct {
    id: []const u8,
    atk_raw: []const u8,
    hp_raw: []const u8,
};

pub fn loadServantStats(allocator: std.mem.Allocator) ![]ServantStatsRow {
    var rows: std.ArrayList(ServantStatsRow) = .empty;
    errdefer rows.deinit(allocator);
    var lines = std.mem.splitScalar(u8, servantstats_tsv, '\n');
    _ = lines.next();
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, "\r");
        if (trimmed.len == 0) continue;
        var fields = std.mem.splitScalar(u8, trimmed, '\t');
        const id = fields.next() orelse continue;
        const atk_raw = fields.next() orelse continue;
        const hp_raw = fields.next() orelse continue;
        try rows.append(allocator, .{ .id = id, .atk_raw = atk_raw, .hp_raw = hp_raw });
    }
    return rows.toOwnedSlice(allocator);
}

pub fn findServantStats(rows: []const ServantStatsRow, id: []const u8) ?*const ServantStatsRow {
    for (rows) |*r| {
        if (std.mem.eql(u8, r.id, id)) return r;
    }
    return null;
}

/// 取等级（1 起）的数值；越界返回 null。
pub fn statAtLevel(raw: []const u8, level: i64) ?i64 {
    if (level < 1) return null;
    var it = std.mem.splitScalar(u8, raw, ',');
    var cur: i64 = 1;
    while (it.next()) |part| {
        if (cur == level) return std.fmt.parseInt(i64, part, 10) catch return null;
        cur += 1;
    }
    return null;
}

/// 按中文名在 OCR 文本中查找从者（名字至少 2 字，取最长匹配）。
pub fn findServantListInText(rows: []const ServantListRow, text: []const u8) ?*const ServantListRow {
    var best: ?*const ServantListRow = null;
    for (rows) |*r| {
        if (r.name.len < 2) continue;
        if (std.mem.indexOf(u8, text, r.name) == null) continue;
        if (best == null or r.name.len > best.?.name.len) best = r;
    }
    return best;
}

pub fn servantListHasImage(row: *const ServantListRow, stem: []const u8) bool {
    var it = std.mem.splitScalar(u8, row.images_raw, ',');
    while (it.next()) |name| {
        if (std.mem.eql(u8, name, stem)) return true;
    }
    return false;
}

/// 概念礼装图鉴（MaaFgo equip_list.json 的格式转换，见 games/fgo/tools/gen_equiplist.ps1）。
pub const EquipListRow = struct {
    id: []const u8,
    collection_no: i32,
    name: []const u8,
    rarity: i32,
    images_raw: []const u8,
    filter_tag: []const u8,
};

pub fn loadEquipList(allocator: std.mem.Allocator) ![]EquipListRow {
    var rows: std.ArrayList(EquipListRow) = .empty;
    errdefer rows.deinit(allocator);
    var lines = std.mem.splitScalar(u8, equiplist_tsv, '\n');
    _ = lines.next();
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, "\r");
        if (trimmed.len == 0) continue;
        var fields = std.mem.splitScalar(u8, trimmed, '\t');
        const id = fields.next() orelse return error.InvalidData;
        const collection_s = fields.next() orelse return error.InvalidData;
        const name = fields.next() orelse return error.InvalidData;
        const rarity_s = fields.next() orelse return error.InvalidData;
        const images = fields.next() orelse return error.InvalidData;
        const tag = fields.next() orelse "-";
        try rows.append(allocator, .{
            .id = id,
            .collection_no = std.fmt.parseInt(i32, collection_s, 10) catch return error.InvalidData,
            .name = name,
            .rarity = std.fmt.parseInt(i32, rarity_s, 10) catch return error.InvalidData,
            .images_raw = images,
            .filter_tag = tag,
        });
    }
    return rows.toOwnedSlice(allocator);
}

pub fn findEquipListById(rows: []const EquipListRow, id: []const u8) ?*const EquipListRow {
    for (rows) |*r| {
        if (std.mem.eql(u8, r.id, id)) return r;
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

pub fn normalizeNameAlloc(alloc: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var i: usize = 0;
    while (i < raw.len) {
        const b = raw[i];
        if (b <= ' ' or b == '-' or b == '.') {
            i += 1;
            continue;
        }
        if (b == 0xC2 and i + 1 < raw.len and raw[i + 1] == 0xB7) {
            i += 2;
            continue;
        }
        if (b == 0xE3 and i + 2 < raw.len and raw[i + 1] == 0x83 and raw[i + 2] == 0xBB) {
            i += 3;
            continue;
        }
        if (b == 0xEF and i + 2 < raw.len) {
            // 先排除全角破折号 － (0x8D) 与全角冒号 ： (0x9A)，它们落在 0x81..0xBF 区间内。
            if (raw[i + 1] == 0xBC and (raw[i + 2] == 0x8D or raw[i + 2] == 0x9A)) {
                i += 3;
                continue;
            }
            if (raw[i + 1] == 0xBC and raw[i + 2] >= 0x81 and raw[i + 2] <= 0xBF) {
                const c = raw[i + 2] - 0x60;
                try out.append(alloc, if (c >= 'A' and c <= 'Z') c + 32 else c);
                i += 3;
                continue;
            }
        }
        if (b >= 'A' and b <= 'Z') {
            try out.append(alloc, b + 32);
        } else {
            try out.append(alloc, b);
        }
        i += 1;
    }
    return out.toOwnedSlice(alloc);
}

var servant_meta_rows: []const ServantMetaRow = &.{};
var servant_meta_idx: std.AutoHashMapUnmanaged(i32, usize) = .empty;
var servant_meta_ready = std.atomic.Value(bool).init(false);

pub fn getServantMeta() []const ServantMetaRow {
    if (servant_meta_ready.load(.acquire)) return servant_meta_rows;
    lockCache();
    defer unlockCache();
    if (!servant_meta_ready.load(.monotonic)) {
        if (loadServantMeta(cache_alloc)) |rows| {
            if (servant_meta_idx.ensureTotalCapacity(cache_alloc, @intCast(rows.len))) |_| {
                for (rows, 0..) |r, i| servant_meta_idx.putAssumeCapacity(r.id, i);
                servant_meta_rows = rows;
                servant_meta_ready.store(true, .release);
            } else |_| {
                cache_alloc.free(rows);
            }
        } else |_| {}
    }
    return servant_meta_rows;
}

pub fn lookupServantMeta(id: i32) ?*const ServantMetaRow {
    const rows = getServantMeta();
    const i = servant_meta_idx.get(id) orelse return null;
    return &rows[i];
}

var servant_data_rows: []const ServantRow = &.{};
var servant_data_idx: std.AutoHashMapUnmanaged(i32, usize) = .empty;
var servant_data_ready = std.atomic.Value(bool).init(false);

pub fn getServantData() []const ServantRow {
    if (servant_data_ready.load(.acquire)) return servant_data_rows;
    lockCache();
    defer unlockCache();
    if (!servant_data_ready.load(.monotonic)) {
        if (loadServantData(cache_alloc)) |rows| {
            if (servant_data_idx.ensureTotalCapacity(cache_alloc, @intCast(rows.len))) |_| {
                for (rows, 0..) |r, i| servant_data_idx.putAssumeCapacity(r.id, i);
                servant_data_rows = rows;
                servant_data_ready.store(true, .release);
            } else |_| {
                cache_alloc.free(rows);
            }
        } else |_| {}
    }
    return servant_data_rows;
}

pub fn lookupServant(id: i32) ?*const ServantRow {
    const rows = getServantData();
    const i = servant_data_idx.get(id) orelse return null;
    return &rows[i];
}

var servant_list_rows: []const ServantListRow = &.{};
var servant_list_norm_names: []const []const u8 = &.{};
var servant_list_idx: std.StringHashMapUnmanaged(usize) = .empty;
var servant_list_ready = std.atomic.Value(bool).init(false);

fn ensureServantListCache() void {
    if (servant_list_ready.load(.acquire)) return;
    lockCache();
    defer unlockCache();
    if (!servant_list_ready.load(.monotonic)) {
        if (loadServantList(cache_alloc)) |rows| {
            if (servant_list_idx.ensureTotalCapacity(cache_alloc, @intCast(rows.len))) |_| {
                for (rows, 0..) |r, i| servant_list_idx.putAssumeCapacity(r.id, i);
                if (cache_alloc.alloc([]const u8, rows.len)) |norms| {
                    for (rows, 0..) |r, i| {
                        norms[i] = normalizeNameAlloc(cache_alloc, r.name) catch "";
                    }
                    servant_list_norm_names = norms;
                } else |_| {}
                servant_list_rows = rows;
                servant_list_ready.store(true, .release);
            } else |_| {
                cache_alloc.free(rows);
            }
        } else |_| {}
    }
}

pub fn getServantList() []const ServantListRow {
    ensureServantListCache();
    return servant_list_rows;
}

pub fn getNormalizedServantNames() []const []const u8 {
    ensureServantListCache();
    return servant_list_norm_names;
}

pub fn lookupServantListById(id: []const u8) ?*const ServantListRow {
    const rows = getServantList();
    const i = servant_list_idx.get(id) orelse return null;
    return &rows[i];
}

var servant_stats_rows: []const ServantStatsRow = &.{};
var servant_stats_idx: std.StringHashMapUnmanaged(usize) = .empty;
var servant_stats_ready = std.atomic.Value(bool).init(false);

pub fn getServantStats() []const ServantStatsRow {
    if (servant_stats_ready.load(.acquire)) return servant_stats_rows;
    lockCache();
    defer unlockCache();
    if (!servant_stats_ready.load(.monotonic)) {
        if (loadServantStats(cache_alloc)) |rows| {
            if (servant_stats_idx.ensureTotalCapacity(cache_alloc, @intCast(rows.len))) |_| {
                for (rows, 0..) |r, i| servant_stats_idx.putAssumeCapacity(r.id, i);
                servant_stats_rows = rows;
                servant_stats_ready.store(true, .release);
            } else |_| {
                cache_alloc.free(rows);
            }
        } else |_| {}
    }
    return servant_stats_rows;
}

pub fn lookupServantStats(id: []const u8) ?*const ServantStatsRow {
    const rows = getServantStats();
    const i = servant_stats_idx.get(id) orelse return null;
    return &rows[i];
}

var equip_list_rows: []const EquipListRow = &.{};
var equip_list_idx: std.StringHashMapUnmanaged(usize) = .empty;
var equip_list_ready = std.atomic.Value(bool).init(false);

pub fn getEquipList() []const EquipListRow {
    if (equip_list_ready.load(.acquire)) return equip_list_rows;
    lockCache();
    defer unlockCache();
    if (!equip_list_ready.load(.monotonic)) {
        if (loadEquipList(cache_alloc)) |rows| {
            if (equip_list_idx.ensureTotalCapacity(cache_alloc, @intCast(rows.len))) |_| {
                for (rows, 0..) |r, i| equip_list_idx.putAssumeCapacity(r.id, i);
                equip_list_rows = rows;
                equip_list_ready.store(true, .release);
            } else |_| {
                cache_alloc.free(rows);
            }
        } else |_| {}
    }
    return equip_list_rows;
}

pub fn lookupEquipListById(id: []const u8) ?*const EquipListRow {
    const rows = getEquipList();
    const i = equip_list_idx.get(id) orelse return null;
    return &rows[i];
}

/// 灵衣中文名表（Atlas Academy CN nice_servant_lore.json，由 games/fgo/tools/gen_costumes.zig 生成）。
pub const CostumeRow = struct {
    stem: []const u8,
    servant_id: []const u8,
    costume_id: []const u8,
    short_name: []const u8,
    name: []const u8,
};

pub fn loadCostumes(allocator: std.mem.Allocator) ![]CostumeRow {
    var rows: std.ArrayList(CostumeRow) = .empty;
    errdefer rows.deinit(allocator);
    var lines = std.mem.splitScalar(u8, costumes_tsv, '\n');
    _ = lines.next(); // 表头
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, "\r");
        if (trimmed.len == 0) continue;
        var fields = std.mem.splitScalar(u8, trimmed, '\t');
        const stem = fields.next() orelse continue;
        const servant_id = fields.next() orelse continue;
        const costume_id = fields.next() orelse continue;
        const short_name = fields.next() orelse continue;
        const name = fields.next() orelse short_name;
        try rows.append(allocator, .{
            .stem = stem,
            .servant_id = servant_id,
            .costume_id = costume_id,
            .short_name = short_name,
            .name = name,
        });
    }
    return rows.toOwnedSlice(allocator);
}

var costume_rows: []const CostumeRow = &.{};
var costume_idx: std.StringHashMapUnmanaged(usize) = .empty;
var costume_ready = std.atomic.Value(bool).init(false);

pub fn getCostumes() []const CostumeRow {
    if (costume_ready.load(.acquire)) return costume_rows;
    lockCache();
    defer unlockCache();
    if (!costume_ready.load(.monotonic)) {
        if (loadCostumes(cache_alloc)) |rows| {
            if (costume_idx.ensureTotalCapacity(cache_alloc, @intCast(rows.len))) |_| {
                for (rows, 0..) |r, i| costume_idx.putAssumeCapacity(r.stem, i);
                costume_rows = rows;
                costume_ready.store(true, .release);
            } else |_| {
                cache_alloc.free(rows);
            }
        } else |_| {}
    }
    return costume_rows;
}

pub fn lookupCostumeByStem(stem: []const u8) ?*const CostumeRow {
    const rows = getCostumes();
    const i = costume_idx.get(stem) orelse return null;
    return &rows[i];
}

/// 按 id 查行（线性扫描；表仅数百行，调用频率低，可接受）。
pub fn findServant(rows: []const ServantRow, id: i32) ?*const ServantRow {
    for (rows) |*r| {
        if (r.id == id) return r;
    }
    return null;
}

/// 把某职阶的全部从者 id 写入 out（返回写入条数，供头像身份识别缩小候选集）。
pub fn classServantIds(rows: []const ServantRow, class: i32, out: []i32) usize {
    var n: usize = 0;
    for (rows) |r| {
        if (r.class == class and n < out.len) {
            out[n] = r.id;
            n += 1;
        }
    }
    return n;
}

test "servantdata 解析与查找" {
    const alloc = std.testing.allocator;
    const rows = try loadServantData(alloc);
    defer alloc.free(rows);
    try std.testing.expect(rows.len > 400);
    const s1 = findServant(rows, 1).?;
    try std.testing.expectEqual(@as(i32, 0), s1.class);
    try std.testing.expectEqual([_]i32{ 8, 5 }, s1.skills[2]);
    const s2 = findServant(rows, 2).?;
    try std.testing.expectEqual([_]i32{ 2, 5 }, s2.skills[0]);
    try std.testing.expectEqual([_]i32{ 3, 5 }, s2.skills[1]);
    try std.testing.expect(findServant(rows, -999) == null);
    var buf: [600]i32 = undefined;
    const n = classServantIds(rows, 1, &buf);
    try std.testing.expect(n > 10);
}

test "servantlist 解析与查找" {
    const alloc = std.testing.allocator;
    const rows = try loadServantList(alloc);
    defer alloc.free(rows);
    try std.testing.expect(rows.len > 400);
    const s = findServantListById(rows, "1100100").?;
    try std.testing.expectEqual(@as(i32, 107), s.collection_no);
    try std.testing.expectEqualStrings("avenger", s.class);
    try std.testing.expect(servantListHasImage(s, "f_11001000"));
    try std.testing.expect(!servantListHasImage(s, "f_99999999"));
}

test "equiplist 解析与查找" {
    const alloc = std.testing.allocator;
    const rows = try loadEquipList(alloc);
    defer alloc.free(rows);
    try std.testing.expect(rows.len > 1000);
    const e = findEquipListById(rows, "9400180").?;
    try std.testing.expectEqual(@as(i32, 18), e.collection_no);
    try std.testing.expectEqual(@as(i32, 3), e.rarity);
}

test "normalizeNameAlloc 去除全角破折号与冒号并小写全角字母" {
    const alloc = std.testing.allocator;
    const got = try normalizeNameAlloc(alloc, "Ａ－Ｂ：Ｃ");
    defer alloc.free(got);
    try std.testing.expectEqualStrings("abc", got);
}
