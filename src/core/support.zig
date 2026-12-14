//! 助战选择（Phase 4 起，2026-12-13）：识别驱动的助战筛选。
//!
//! 语义参考 MaaFgo 助战选择（界面锚点 → 列表条目 → 定向从者头像匹配 → 点击命中中心），
//! 但第一期只做「定向从者 id / 指定模板名 / 旗标行锚点」三档，礼装与技能等级筛选
//! 待模板资产齐备后扩展（见 docs/feature-matrix.md 助战条）。
//! 纪律：条目点击一律模板定位后点命中中心；定位不到即失败返回（由调用方停机），
//! 绝不盲点固定坐标（AGENTS.md 点击纪律）。

const std = @import("std");
const context = @import("context.zig");
const detect_mod = @import("detect.zig");
const keys = @import("keys.zig");
const vision = @import("../vision.zig");

pub const Config = struct {
    /// 定向从者 id（>0 时用 servant_face/f_<id> 模板在列表内查找）。
    servant_id: i32 = 0,
    /// 指定模板相对名（如 "servant_face/f_1000100"；空=不指定）。
    template: []u8 = &.{},
    /// 刷新次数上限（无好友可用时刷新，超过即失败）。
    max_refresh: u32 = 3,

    pub fn deinit(self: *Config, allocator: std.mem.Allocator) void {
        if (self.template.len > 0) allocator.free(self.template);
        self.* = .{};
    }
};

pub const ParseError = error{ OutOfMemory, WriteFailed };

fn skipWs(text: []const u8, start: usize) usize {
    var i = start;
    while (i < text.len and (text[i] == ' ' or text[i] == '\t' or text[i] == '\n' or text[i] == '\r')) i += 1;
    return i;
}

fn fieldString(allocator: std.mem.Allocator, obj: []const u8, key: []const u8) ParseError![]u8 {
    var pat_buf: [32]u8 = undefined;
    const pat = std.fmt.bufPrint(&pat_buf, "\"{s}\"", .{key}) catch return error.OutOfMemory;
    const ki = std.mem.indexOf(u8, obj, pat) orelse return allocator.dupe(u8, "");
    var i = skipWs(obj, ki + pat.len);
    if (i >= obj.len or obj[i] != ':') return allocator.dupe(u8, "");
    i = skipWs(obj, i + 1);
    if (i >= obj.len or obj[i] != '"') return allocator.dupe(u8, "");
    i += 1;
    const start = i;
    while (i < obj.len and obj[i] != '"') i += 1;
    return allocator.dupe(u8, obj[start..i]);
}

fn fieldInt(obj: []const u8, key: []const u8, fallback: i32) i32 {
    var pat_buf: [32]u8 = undefined;
    const pat = std.fmt.bufPrint(&pat_buf, "\"{s}\"", .{key}) catch return fallback;
    const ki = std.mem.indexOf(u8, obj, pat) orelse return fallback;
    var i = skipWs(obj, ki + pat.len);
    if (i >= obj.len or obj[i] != ':') return fallback;
    i = skipWs(obj, i + 1);
    const begin = i;
    if (i < obj.len and obj[i] == '-') i += 1;
    while (i < obj.len and obj[i] >= '0' and obj[i] <= '9') i += 1;
    if (i == begin) return fallback;
    return std.fmt.parseInt(i32, obj[begin..i], 10) catch fallback;
}

/// 解析助战配置 JSON（字段：servant_id / template / max_refresh）；空串返回默认配置。
pub fn parseConfig(allocator: std.mem.Allocator, json: []const u8) ParseError!Config {
    if (std.mem.trim(u8, json, " \t\r\n").len == 0) return .{};
    return .{
        .servant_id = fieldInt(json, "servant_id", 0),
        .template = try fieldString(allocator, json, "template"),
        .max_refresh = @intCast(std.math.clamp(fieldInt(json, "max_refresh", 3), 0, 99)),
    };
}

const tables_mod = @import("../tables.zig");
const il_mod = @import("detect_interlude.zig");

pub const SupportTab = enum(u8) {
    all = 0,
    saber = 1,
    archer = 2,
    lancer = 3,
    rider = 4,
    caster = 5,
    assassin = 6,
    berserker = 7,
    extra = 8,
    mix = 9,
};

const tab_x = [10]i32{ 91, 159, 228, 296, 362, 434, 497, 565, 629, 698 };
const tab_y: i32 = 130;

const MetaCandidate = struct {
    collection_no: i32,
    tab: SupportTab,
    score: i32,
    np_hint: []const u8 = "",
};

const buster_support_cands = [_]MetaCandidate{
    .{ .collection_no = 314, .tab = .assassin, .score = 125 }, // 光之高扬斯卡娅
    .{ .collection_no = 316, .tab = .extra, .score = 118 }, // 奥伯龙
    .{ .collection_no = 150, .tab = .caster, .score = 102 }, // 梅林
    .{ .collection_no = 284, .tab = .caster, .score = 94, .np_hint = "希望之星" }, // 阿尔托莉雅·卡斯特
    .{ .collection_no = 37, .tab = .caster, .score = 84 }, // 诸葛孔明
    .{ .collection_no = 241, .tab = .rider, .score = 80 }, // 莱妮丝
    .{ .collection_no = 309, .tab = .berserker, .score = 78 }, // 摩根
    .{ .collection_no = 444, .tab = .extra, .score = 78 }, // U-奥尔加玛丽
    .{ .collection_no = 247, .tab = .berserker, .score = 76 }, // 阿周那〔Alter〕
    .{ .collection_no = 373, .tab = .extra, .score = 74 }, // 库库尔坎
};

const arts_support_cands = [_]MetaCandidate{
    .{ .collection_no = 284, .tab = .caster, .score = 128, .np_hint = "希望之星" }, // 阿尔托莉雅·卡斯特
    .{ .collection_no = 353, .tab = .extra, .score = 114 }, // 阿瓦隆女士
    .{ .collection_no = 316, .tab = .extra, .score = 106 }, // 奥伯龙
    .{ .collection_no = 62, .tab = .caster, .score = 92 }, // 玉藻前
    .{ .collection_no = 37, .tab = .caster, .score = 84 }, // 诸葛孔明
    .{ .collection_no = 241, .tab = .rider, .score = 82 }, // 莱妮丝
};

const quick_support_cands = [_]MetaCandidate{
    .{ .collection_no = 357, .tab = .extra, .score = 125 }, // 斯卡哈·斯卡蒂 (Ruler)
    .{ .collection_no = 215, .tab = .caster, .score = 120 }, // 斯卡哈·斯卡蒂 (Caster)
    .{ .collection_no = 316, .tab = .extra, .score = 108 }, // 奥伯龙
    .{ .collection_no = 284, .tab = .caster, .score = 88, .np_hint = "希望之星" }, // 阿尔托莉雅·卡斯特
    .{ .collection_no = 37, .tab = .caster, .score = 82 }, // 诸葛孔明
};

const dps_carry_cands = [_]MetaCandidate{
    .{ .collection_no = 444, .tab = .extra, .score = 114 }, // U-奥尔加玛丽
    .{ .collection_no = 309, .tab = .berserker, .score = 112 }, // 摩根
    .{ .collection_no = 355, .tab = .berserker, .score = 108 }, // 伊吹童子(狂)
    .{ .collection_no = 247, .tab = .berserker, .score = 106 }, // 阿周那〔Alter〕
    .{ .collection_no = 373, .tab = .extra, .score = 105 }, // 库库尔坎
    .{ .collection_no = 351, .tab = .extra, .score = 102 }, // Archetype：Earth
    .{ .collection_no = 386, .tab = .berserker, .score = 98, .np_hint = "希望之剑" }, // 水妃
    .{ .collection_no = 312, .tab = .lancer, .score = 96 }, // 妖精骑士兰斯洛特
    .{ .collection_no = 268, .tab = .extra, .score = 94 }, // 太空伊什塔尔
    .{ .collection_no = 302, .tab = .saber, .score = 92 }, // 千子村正
};

fn suptNowMs(ctx: *const context.Context) i64 {
    const t = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds();
    return @intCast(@divTrunc(t, 1_000_000));
}

pub fn isMetaSupportId(id: i32, srows: []const tables_mod.ServantRow, mrows: []const tables_mod.ServantMetaRow) bool {
    switch (id) {
        37, 62, 150, 215, 241, 284, 314, 316, 353, 357 => return true,
        else => {},
    }
    if (tables_mod.findServantMeta(mrows, id)) |mr| {
        if (mr.np_type == 2) return true;
    }
    if (tables_mod.findServant(srows, id)) |sr| {
        if (sr.np[0] == 2) return true;
    }
    return false;
}

fn needLabel(need: context.TeamNeed) []const u8 {
    return switch (need) {
        .auto => "通用",
        .buster_support => "红卡拐",
        .arts_support => "蓝卡拐",
        .quick_support => "绿卡拐",
        .dps => "主攻手",
    };
}

fn colorLabel(c: i8) []const u8 {
    return switch (c) {
        0 => "绿(Q)",
        1 => "蓝(A)",
        2 => "红(B)",
        else => "未知",
    };
}

fn finalizeTeamProfile(
    prof: *context.TeamProfile,
    srows: []const tables_mod.ServantRow,
    mrows: []const tables_mod.ServantMetaRow,
    decks: [6][3]u8,
) void {
    prof.dps_count = 0;
    prof.meta_support_count = 0;
    prof.buster_weight = 0;
    prof.arts_weight = 0;
    prof.quick_weight = 0;

    for (0..6) |i| {
        if (prof.support_slot >= 0 and @as(usize, @intCast(prof.support_slot)) == i) continue;
        const sid = prof.servant_ids[i];
        const cls = prof.servant_classes[i];
        if (sid == 0 and cls < 0) continue;
        const slot_w: u16 = if (i < 3) 3 else 1;
        if (sid > 0) {
            if (isMetaSupportId(sid, srows, mrows)) {
                prof.meta_support_count += 1;
                switch (sid) {
                    314, 150, 316 => prof.buster_weight += slot_w,
                    284, 353, 62 => prof.arts_weight += slot_w,
                    215, 357 => prof.quick_weight += slot_w,
                    else => {},
                }
            } else {
                prof.dps_count += 1;
                const dps_w: u16 = if (i < 3) 12 else 4;
                if (tables_mod.findServantMeta(mrows, sid)) |mr| {
                    switch (mr.np_color) {
                        0 => prof.quick_weight += dps_w,
                        1 => prof.arts_weight += dps_w,
                        2 => prof.buster_weight += dps_w,
                        else => {},
                    }
                } else if (tables_mod.findServant(srows, sid)) |sr| {
                    switch (sr.np[1]) {
                        0 => prof.quick_weight += dps_w,
                        1 => prof.arts_weight += dps_w,
                        2 => prof.buster_weight += dps_w,
                        else => {},
                    }
                } else {
                    prof.quick_weight += @as(u16, decks[i][0]) * slot_w;
                    prof.arts_weight += @as(u16, decks[i][1]) * slot_w;
                    prof.buster_weight += @as(u16, decks[i][2]) * slot_w;
                }
            }
        } else {
            const card_sum = decks[i][0] + decks[i][1] + decks[i][2];
            if (card_sum > 0) {
                if (i < 3 and !(cls == 5 and decks[i][1] >= 3)) prof.dps_count += 1;
                prof.quick_weight += @as(u16, decks[i][0]) * slot_w;
                prof.arts_weight += @as(u16, decks[i][1]) * slot_w;
                prof.buster_weight += @as(u16, decks[i][2]) * slot_w;
            } else if (i < 3 and cls != 5 and cls != 0) {
                prof.dps_count += 1;
            }
        }
    }

    const max_w = @max(prof.buster_weight, @max(prof.arts_weight, prof.quick_weight));
    if (max_w == 0) {
        prof.primary_color = -1;
    } else if (prof.buster_weight >= prof.arts_weight and prof.buster_weight >= prof.quick_weight) {
        prof.primary_color = 2;
    } else if (prof.arts_weight >= prof.quick_weight) {
        prof.primary_color = 1;
    } else {
        prof.primary_color = 0;
    }

    if (prof.dps_count == 0) {
        prof.need = .dps;
    } else {
        prof.need = switch (prof.primary_color) {
            2 => .buster_support,
            1 => .arts_support,
            0 => .quick_support,
            else => .auto,
        };
    }
    prof.valid = true;
}

/// 从「队伍确认」界面读取全队构成与需求画像，同步到 Context 与 Engine 缓存。
pub fn cacheFormation(ctx: *context.Context, detect: *detect_mod.Detect) void {
    const alloc = ctx.deps.allocator;
    const srows = tables_mod.loadServantData(alloc) catch return;
    defer alloc.free(srows);
    const mrows = tables_mod.loadServantMeta(alloc) catch &.{};
    defer if (mrows.len > 0) alloc.free(mrows);

    const slots = detect.readFormationSlots(srows);
    const keep_battle = ctx.team_cache.valid and ctx.team_cache.from_battle;
    var prof = context.TeamProfile{
        .from_battle = false,
        .team_index = detect.getTeamIndex() orelse ctx.team_cache.team_index,
        .enemy_class = detect.getQuestEnemyClass() orelse ctx.team_cache.enemy_class,
    };
    const same_team = keep_battle and prof.team_index == ctx.team_cache.team_index;
    var decks: [6][3]u8 = @splat(.{ 0, 0, 0 });
    var kept_battle_ids = false;
    for (0..6) |i| {
        if (slots[i].is_support) prof.support_slot = @intCast(i);
        prof.servant_classes[i] = slots[i].class_id;
        if (same_team and !slots[i].is_support and slots[i].class_id >= 0 and
            slots[i].class_id == ctx.team_cache.servant_classes[i] and ctx.team_cache.servant_ids[i] != 0)
        {
            prof.servant_ids[i] = ctx.team_cache.servant_ids[i];
            kept_battle_ids = true;
        } else {
            prof.servant_ids[i] = slots[i].servant_id;
        }
        decks[i] = .{ slots[i].quick, slots[i].arts, slots[i].buster };
    }
    prof.from_battle = kept_battle_ids;
    finalizeTeamProfile(&prof, srows, mrows, decks);
    ctx.updateTeamProfile(prof);
    ctx.logf("debug", "编队详情：[0]({d}:{d},{d}/{d}/{d}) [1]({d}:{d},{d}/{d}/{d}) sup={d}", .{
        prof.servant_ids[0], prof.servant_classes[0], decks[0][0], decks[0][1], decks[0][2],
        prof.servant_ids[1], prof.servant_classes[1], decks[1][0], decks[1][1], decks[1][2],
        prof.support_slot,
    });
    ctx.logf("info", "编队感知（队{d}）：主色={s} 推荐助战={s} DPS={d} 拐={d} 敌职={d}", .{
        prof.team_index + 1,
        colorLabel(prof.primary_color),
        needLabel(prof.need),
        prof.dps_count,
        prof.meta_support_count,
        prof.enemy_class,
    });
}

/// 战斗首回合识别出精确前排从者 ID 后刷新编队缓存（0.03 精度，补足编队阶段未知 ID）。
pub fn updateFromBattle(
    ctx: *context.Context,
    srows: []const tables_mod.ServantRow,
    mrows: []const tables_mod.ServantMetaRow,
    ids: [3]i32,
    classes: [3]i32,
    is_friend: [3]bool,
    enemy_cls: i32,
) void {
    var prof = ctx.team_cache;
    prof.from_battle = true;
    if (enemy_cls >= 0) prof.enemy_class = enemy_cls;
    for (0..3) |i| {
        if (is_friend[i]) {
            prof.support_slot = @intCast(i);
            continue;
        }
        if (ids[i] != 0) prof.servant_ids[i] = ids[i];
        if (classes[i] >= 0) prof.servant_classes[i] = classes[i];
    }
    const decks: [6][3]u8 = @splat(.{ 0, 0, 0 });
    finalizeTeamProfile(&prof, srows, mrows, decks);
    ctx.updateTeamProfile(prof);
}

fn activeSupportTab(ctx: *const context.Context) ?SupportTab {
    const img = ctx.frame() orelse return null;
    var best_tab: ?SupportTab = null;
    var best_cnt: usize = 0;
    for (tab_x, 0..) |tx, idx| {
        var blue: usize = 0;
        var dy: i32 = -20;
        while (dy <= 20) : (dy += 2) {
            var dx: i32 = -34;
            while (dx <= 34) : (dx += 2) {
                const md = @abs(dx) + @abs(dy);
                if (md < 24 or md > 38) continue;
                const px = tx + dx;
                const py = tab_y + dy;
                if (px < 0 or py < 0 or px >= @as(i32, @intCast(img.width)) or py >= @as(i32, @intCast(img.height))) continue;
                const p = (@as(usize, @intCast(py)) * img.width + @as(usize, @intCast(px))) * 4;
                if (img.pix[p + 2] >= 185 and img.pix[p + 1] >= 80 and
                    @as(u16, img.pix[p + 2]) >= @as(u16, img.pix[p]) + 35) blue += 1;
            }
        }
        if (blue > best_cnt) {
            best_cnt = blue;
            best_tab = @fromBackingInt(@intCast(idx));
        }
    }
    if (best_cnt < 12) return null;
    return best_tab;
}

fn switchTab(ctx: *context.Context, tab: SupportTab) void {
    if (activeSupportTab(ctx) == tab) return;
    const p = vision.toNormalized(tab_x[@backingInt(tab)], tab_y);
    ctx.tap(p.x, p.y) catch return;
    const t0 = suptNowMs(ctx);
    while (!ctx.isCancelled() and suptNowMs(ctx) - t0 < 1200) {
        _ = ctx.sleepMs(160);
        _ = ctx.refresh() catch {};
        if (activeSupportTab(ctx) == tab) {
            _ = ctx.sleepMs(120);
            _ = ctx.refresh() catch {};
            return;
        }
    }
}

fn tabMatchesClass(tab: ?SupportTab, cls_str: []const u8) bool {
    const t = tab orelse return true;
    return switch (t) {
        .all, .mix => true,
        .saber => std.mem.eql(u8, cls_str, "saber"),
        .archer => std.mem.eql(u8, cls_str, "archer"),
        .lancer => std.mem.eql(u8, cls_str, "lancer"),
        .rider => std.mem.eql(u8, cls_str, "rider"),
        .caster => std.mem.eql(u8, cls_str, "caster"),
        .assassin => std.mem.eql(u8, cls_str, "assassin"),
        .berserker => std.mem.eql(u8, cls_str, "berserker"),
        .extra => !std.mem.eql(u8, cls_str, "saber") and
            !std.mem.eql(u8, cls_str, "archer") and
            !std.mem.eql(u8, cls_str, "lancer") and
            !std.mem.eql(u8, cls_str, "rider") and
            !std.mem.eql(u8, cls_str, "caster") and
            !std.mem.eql(u8, cls_str, "assassin") and
            !std.mem.eql(u8, cls_str, "berserker"),
    };
}

fn classTabForStr(cls_str: []const u8) SupportTab {
    if (std.mem.eql(u8, cls_str, "saber")) return .saber;
    if (std.mem.eql(u8, cls_str, "archer")) return .archer;
    if (std.mem.eql(u8, cls_str, "lancer")) return .lancer;
    if (std.mem.eql(u8, cls_str, "rider")) return .rider;
    if (std.mem.eql(u8, cls_str, "caster")) return .caster;
    if (std.mem.eql(u8, cls_str, "assassin")) return .assassin;
    if (std.mem.eql(u8, cls_str, "berserker")) return .berserker;
    return .extra;
}

fn classIdFromStr(cls_str: []const u8) i32 {
    if (std.mem.eql(u8, cls_str, "shielder")) return 0;
    if (std.mem.eql(u8, cls_str, "saber")) return 1;
    if (std.mem.eql(u8, cls_str, "archer")) return 2;
    if (std.mem.eql(u8, cls_str, "lancer")) return 3;
    if (std.mem.eql(u8, cls_str, "rider")) return 4;
    if (std.mem.eql(u8, cls_str, "caster")) return 5;
    if (std.mem.eql(u8, cls_str, "assassin")) return 6;
    if (std.mem.eql(u8, cls_str, "berserker")) return 7;
    if (std.mem.eql(u8, cls_str, "ruler")) return 8;
    if (std.mem.eql(u8, cls_str, "avenger")) return 9;
    if (std.mem.eql(u8, cls_str, "moonCancer")) return 10;
    if (std.mem.eql(u8, cls_str, "alterEgo")) return 11;
    if (std.mem.eql(u8, cls_str, "foreigner")) return 12;
    if (std.mem.eql(u8, cls_str, "pretender")) return 13;
    if (std.mem.eql(u8, cls_str, "beast") or std.mem.eql(u8, cls_str, "unBeast")) return 14;
    return -1;
}

fn normalizeName(alloc: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var i: usize = 0;
    while (i < raw.len) {
        const b = raw[i];
        if (b <= ' ' or b == '-' or b == '.') {
            i += 1;
            continue;
        }
        if (b == 0xC2 and i + 1 < raw.len and raw[i + 1] == 0xB7) { // ·
            i += 2;
            continue;
        }
        if (b == 0xE3 and i + 2 < raw.len and raw[i + 1] == 0x83 and raw[i + 2] == 0xBB) { // ・
            i += 3;
            continue;
        }
        if (b == 0xEF and i + 2 < raw.len) {
            if (raw[i + 1] == 0xBC and raw[i + 2] >= 0x81 and raw[i + 2] <= 0xBF) {
                const c = raw[i + 2] - 0x60;
                try out.append(alloc, if (c >= 'A' and c <= 'Z') c + 32 else c);
                i += 3;
                continue;
            }
            if (raw[i + 1] == 0xBC and (raw[i + 2] == 0x8D or raw[i + 2] == 0x9A)) {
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

fn parseNpLv(np_text: []const u8) i32 {
    if (std.mem.indexOf(u8, np_text, "级")) |idx| {
        const tail = np_text[idx + "级".len ..];
        for (tail) |c| {
            if (c >= '1' and c <= '5') return @intCast(c - '0');
        }
    }
    return 1;
}

fn countSkillTens(txt: []const u8) i32 {
    var cnt: i32 = 0;
    var idx: usize = 0;
    while (std.mem.indexOfPos(u8, txt, idx, "10")) |p| {
        cnt += 1;
        idx = p + 2;
    }
    return @min(3, cnt);
}

fn parseCardLv(txt: []const u8) i32 {
    if (std.mem.indexOf(u8, txt, "120") != null) return 120;
    if (std.mem.indexOf(u8, txt, "11") != null) return 110;
    if (std.mem.indexOf(u8, txt, "100") != null) return 100;
    if (std.mem.indexOf(u8, txt, "90") != null) return 90;
    return 0;
}

const ScannedCard = struct {
    hit: detect_mod.HitPoint,
    collection_no: i32 = 0,
    name: []const u8 = "",
    cls_str: []const u8 = "",
    np_lv: i32 = 1,
    card_lv: i32 = 0,
    skills_ten: i32 = 0,
    score: i32 = 0,
    tab: ?SupportTab = null,
};

fn resolveRowServant(
    alloc: std.mem.Allocator,
    lrows: []const tables_mod.ServantListRow,
    ocr_name: []const u8,
    np_text: []const u8,
    tab: ?SupportTab,
) ?*const tables_mod.ServantListRow {
    const clean_ocr = normalizeName(alloc, ocr_name) catch return null;
    defer alloc.free(clean_ocr);
    if (clean_ocr.len < 4) return null;

    var best_row: ?*const tables_mod.ServantListRow = null;
    var best_rank: i32 = 0;
    for (lrows) |*lr| {
        const clean_target = normalizeName(alloc, lr.name) catch continue;
        defer alloc.free(clean_target);
        if (clean_target.len < 4) continue;

        var rank: i32 = 0;
        if (std.mem.eql(u8, clean_ocr, clean_target)) {
            rank = 1000;
        } else if (std.mem.startsWith(u8, clean_ocr, clean_target)) {
            rank = 800 + @as(i32, @intCast(clean_target.len));
        } else if (std.mem.indexOf(u8, clean_ocr, clean_target) != null) {
            rank = 650 + @as(i32, @intCast(clean_target.len));
        } else if (clean_ocr.len >= 6 and std.mem.startsWith(u8, clean_target, clean_ocr)) {
            rank = 450 + @as(i32, @intCast(clean_ocr.len));
        }
        if (rank == 0) continue;

        if (tabMatchesClass(tab, lr.class)) {
            rank += 200;
        } else if (tab != null and tab.? != .all and tab.? != .mix) {
            rank -= 200;
        }
        if (lr.collection_no == 284 and std.mem.indexOf(u8, np_text, "希望之星") != null) rank += 300;
        if (lr.collection_no == 386 and std.mem.indexOf(u8, np_text, "希望之剑") != null) rank += 300;
        if (lr.collection_no == 215 and (std.mem.indexOf(u8, np_text, "魔境") != null or std.mem.indexOf(u8, np_text, "死溢") != null)) rank += 250;
        if (lr.collection_no == 357 and (std.mem.indexOf(u8, np_text, "夏日") != null or std.mem.indexOf(u8, np_text, "妖精") != null)) rank += 250;

        if (rank > best_rank) {
            best_rank = rank;
            best_row = lr;
        }
    }
    return best_row;
}

fn scoreServantCandidate(
    card: *const ScannedCard,
    team: *const context.TeamProfile,
    srows: []const tables_mod.ServantRow,
    mrows: []const tables_mod.ServantMetaRow,
) i32 {
    var score: i32 = 20;
    const cands: []const MetaCandidate = switch (team.need) {
        .buster_support => &buster_support_cands,
        .arts_support => &arts_support_cands,
        .quick_support => &quick_support_cands,
        .dps, .auto => &dps_carry_cands,
    };

    var in_tier = false;
    for (cands) |cand| {
        if (cand.collection_no == card.collection_no) {
            score = cand.score;
            in_tier = true;
            break;
        }
    }

    if (!in_tier and card.collection_no > 0) {
        if (tables_mod.findServantMeta(mrows, card.collection_no)) |mr| {
            if (team.need == .dps or team.need == .auto) {
                score = switch (mr.np_type) {
                    1 => 68,
                    0 => 52,
                    else => 40,
                };
            } else {
                const want_color: i32 = switch (team.need) {
                    .quick_support => 0,
                    .arts_support => 1,
                    .buster_support => 2,
                    else => -1,
                };
                if (mr.np_type == 2) {
                    score = if (want_color >= 0 and mr.np_color == want_color) 76 else 64;
                } else {
                    score = if (want_color >= 0 and mr.np_color == want_color and mr.np_type == 1) 62 else 46;
                }
            }
        }
    }
    _ = srows;

    if (card.collection_no > 0 and team.need != .dps) {
        for (0..3) |i| {
            if (team.servant_ids[i] == card.collection_no and
                (card.collection_no == 314 or card.collection_no == 284 or card.collection_no == 357 or card.collection_no == 215))
            {
                score += 12;
                break;
            }
        }
    }

    if (team.enemy_class >= 0 and card.cls_str.len > 0) {
        const cid = classIdFromStr(card.cls_str);
        if (cid >= 0) {
            const adv = detect_mod.Detect.classAdvantage(cid, team.enemy_class);
            if (adv >= 1.9) {
                score += if (team.need == .dps or team.need == .auto) @as(i32, 22) else 6;
            } else if (adv >= 1.4) {
                score += if (team.need == .dps or team.need == .auto) @as(i32, 14) else 4;
            } else if (adv <= 0.6) {
                score -= if (team.need == .dps or team.need == .auto) @as(i32, 25) else 8;
            }
        }
    }

    score += @max(0, card.np_lv - 1) * 3;
    if (card.card_lv >= 120) {
        score += 8;
    } else if (card.card_lv >= 100) {
        score += 4;
    }
    if (card.skills_ten >= 3) {
        score += 6;
    } else if (card.skills_ten >= 1) {
        score += card.skills_ten;
    }
    return score;
}

fn scanVisibleSupportCards(
    ctx: *const context.Context,
    detect: *const detect_mod.Detect,
    lrows: []const tables_mod.ServantListRow,
    srows: []const tables_mod.ServantRow,
    mrows: []const tables_mod.ServantMetaRow,
    team: *const context.TeamProfile,
    out: []ScannedCard,
) usize {
    const alloc = ctx.deps.allocator;
    const tab = activeSupportTab(ctx);
    var count: usize = 0;
    var y_scan: i32 = 160;
    while (count < out.len and y_scan + 45 <= 720) {
        const hit = detect.findSupportRef(.{ .x = 1050, .y = y_scan, .w = 165, .h = 720 - y_scan }) orelse break;
        var card = ScannedCard{ .hit = hit, .tab = tab };
        const name_y = hit.y + 42;
        if (name_y + 20 <= 720) {
            const name_roi = vision.Rect{ .x = 340, .y = name_y, .w = 300, .h = @min(34, 720 - name_y) };
            const name_txt = ctx.ocrText(name_roi) catch "";
            defer if (name_txt.len > 0) alloc.free(name_txt);

            const np_y = hit.y + 77;
            const np_txt = if (np_y + 18 <= 720)
                (ctx.ocrText(.{ .x = 340, .y = np_y, .w = 350, .h = @min(34, 720 - np_y) }) catch "")
            else
                "";
            defer if (np_txt.len > 0) alloc.free(np_txt);

            if (resolveRowServant(alloc, lrows, name_txt, np_txt, tab)) |lr| {
                card.collection_no = lr.collection_no;
                card.name = lr.name;
                card.cls_str = lr.class;
            }
            card.np_lv = parseNpLv(np_txt);

            const lv_y = @max(@as(i32, 165), hit.y - 34);
            if (lv_y + 18 <= 720) {
                const lv_txt = ctx.ocrText(.{ .x = 65, .y = lv_y, .w = 145, .h = @min(34, 720 - lv_y) }) catch "";
                defer if (lv_txt.len > 0) alloc.free(lv_txt);
                card.card_lv = parseCardLv(lv_txt);
            }
            const sk_y = hit.y + 68;
            if (sk_y + 18 <= 720) {
                const sk_txt = ctx.ocrText(.{ .x = 815, .y = sk_y, .w = 175, .h = @min(38, 720 - sk_y) }) catch "";
                defer if (sk_txt.len > 0) alloc.free(sk_txt);
                card.skills_ten = countSkillTens(sk_txt);
            }
            card.score = scoreServantCandidate(&card, team, srows, mrows);
        }
        out[count] = card;
        count += 1;
        y_scan = hit.y + 110;
    }
    return count;
}

fn tapSupportCardHit(ctx: *context.Context, hit: detect_mod.HitPoint) bool {
    const px = std.math.clamp(hit.x - 520, 220, 880);
    const n = vision.toNormalized(px, hit.y);
    ctx.tap(n.x, n.y) catch return false;
    _ = ctx.sleepMs(220);
    return true;
}

fn resolveManualServant(rows: []const tables_mod.ServantListRow, id: i32) ?*const tables_mod.ServantListRow {
    var id_buf: [24]u8 = undefined;
    const id_str = std.fmt.bufPrint(&id_buf, "{d}", .{id}) catch "";
    if (tables_mod.findServantListById(rows, id_str)) |r| return r;
    const base_id = @divTrunc(id, 10);
    if (base_id > 0) {
        const b_str = std.fmt.bufPrint(&id_buf, "{d}", .{base_id}) catch "";
        if (tables_mod.findServantListById(rows, b_str)) |r| return r;
    }
    for (rows) |*r| {
        if (r.collection_no == id) return r;
    }
    return null;
}

fn chooseManualServant(
    ctx: *context.Context,
    detect: *const detect_mod.Detect,
    servant_id: i32,
    lrows: []const tables_mod.ServantListRow,
) bool {
    const alloc = ctx.deps.allocator;
    var name_buf: [64]u8 = undefined;
    const direct_name = std.fmt.bufPrint(&name_buf, "servant_face/f_{d}", .{servant_id}) catch "";
    if (direct_name.len > 0) {
        if (detect.findFriend(direct_name)) |p| return tapHit(ctx, p);
    }

    const row = resolveManualServant(lrows, servant_id) orelse return false;
    var imgs = std.mem.splitScalar(u8, row.images_raw, ',');
    while (imgs.next()) |stem| {
        if (stem.len == 0) continue;
        const tname = std.fmt.bufPrint(&name_buf, "servant_face/{s}", .{stem}) catch continue;
        if (detect.findFriend(tname)) |p| return tapHit(ctx, p);
    }

    const target_tab = classTabForStr(row.class);
    const tabs = [_]SupportTab{ activeSupportTab(ctx) orelse target_tab, target_tab };
    for (tabs) |tab| {
        switchTab(ctx, tab);
        var swipes: usize = 0;
        while (swipes <= 3 and !ctx.isCancelled()) : (swipes += 1) {
            _ = ctx.refresh() catch break;
            var y_scan: i32 = 160;
            while (y_scan + 45 <= 720) {
                const hit = detect.findSupportRef(.{ .x = 1050, .y = y_scan, .w = 165, .h = 720 - y_scan }) orelse break;
                const name_y = hit.y + 42;
                if (name_y + 20 <= 720) {
                    const txt = ctx.ocrText(.{ .x = 340, .y = name_y, .w = 300, .h = @min(34, 720 - name_y) }) catch "";
                    defer if (txt.len > 0) alloc.free(txt);
                    const np_y = hit.y + 77;
                    const np_txt = if (np_y + 18 <= 720)
                        (ctx.ocrText(.{ .x = 340, .y = np_y, .w = 350, .h = @min(34, 720 - np_y) }) catch "")
                    else
                        "";
                    defer if (np_txt.len > 0) alloc.free(np_txt);
                    if (resolveRowServant(alloc, lrows, txt, np_txt, tab)) |hit_row| {
                        if (hit_row.collection_no == row.collection_no) {
                            ctx.logf("info", "助战定位目标从者「{s}」({d},{d})", .{ row.name, hit.x - 520, hit.y });
                            return tapSupportCardHit(ctx, hit);
                        }
                    }
                }
                y_scan = hit.y + 110;
            }
            if (swipes >= 3) break;
            ctx.swipe(0.5, 0.78, 0.5, 0.28, 300) catch break;
            _ = ctx.sleepMs(280);
        }
    }
    return false;
}

fn pushTabUnique(list: *[4]SupportTab, len: *usize, tab: SupportTab) void {
    for (list[0..len.*]) |existing| {
        if (existing == tab) return;
    }
    if (len.* < list.len) {
        list[len.*] = tab;
        len.* += 1;
    }
}

fn preferredTabsForTeam(need: context.TeamNeed, current: ?SupportTab, enemy_cls: i32) struct { tabs: [4]SupportTab, count: usize } {
    var tabs: [4]SupportTab = @splat(.all);
    var count: usize = 0;
    if (current) |cur| pushTabUnique(&tabs, &count, cur);
    switch (need) {
        .buster_support => {
            pushTabUnique(&tabs, &count, .assassin);
            pushTabUnique(&tabs, &count, .extra);
            pushTabUnique(&tabs, &count, .caster);
        },
        .arts_support => {
            pushTabUnique(&tabs, &count, .caster);
            pushTabUnique(&tabs, &count, .extra);
        },
        .quick_support => {
            pushTabUnique(&tabs, &count, .extra);
            pushTabUnique(&tabs, &count, .caster);
        },
        .dps, .auto => {
            switch (enemy_cls) {
                3 => pushTabUnique(&tabs, &count, .saber),
                1 => pushTabUnique(&tabs, &count, .archer),
                2 => pushTabUnique(&tabs, &count, .lancer),
                5 => pushTabUnique(&tabs, &count, .rider),
                6 => pushTabUnique(&tabs, &count, .caster),
                4 => pushTabUnique(&tabs, &count, .assassin),
                else => {},
            }
            pushTabUnique(&tabs, &count, .berserker);
            pushTabUnique(&tabs, &count, .extra);
        },
    }
    return .{ .tabs = tabs, .count = count };
}

fn peekFormationOnce(
    ctx: *context.Context,
    detect: *detect_mod.Detect,
    tentative: ScannedCard,
    srows: []const tables_mod.ServantRow,
    mrows: []const tables_mod.ServantMetaRow,
) enum { settled_on_formation, back_to_support } {
    ctx.log("info", "首次未知编队，先预览队伍构成以匹配最佳助战");
    _ = tapSupportCardHit(ctx, tentative.hit);
    const wait_start = suptNowMs(ctx);
    while (!ctx.isCancelled()) {
        _ = ctx.refresh() catch {};
        if (detect.isBattleFormation()) break;
        if (il_mod.hasFormationRestrictionPopup(ctx) or il_mod.hasAutoFormationConfirm(ctx)) {
            return .settled_on_formation;
        }
        if (suptNowMs(ctx) - wait_start > 3500) return .settled_on_formation;
        _ = ctx.sleepMs(140);
    }
    if (!detect.isBattleFormation()) return .settled_on_formation;

    // 编队确认页初次滑入时卡面有金色闪光特效，稍候一帧待卡面与星票稳定再识别。
    _ = ctx.sleepMs(400);
    _ = ctx.refresh() catch {};
    cacheFormation(ctx, detect);
    if (tentative.collection_no > 0) {
        const re_score = scoreServantCandidate(&tentative, &ctx.team_cache, srows, mrows);
        if (re_score >= 105) {
            ctx.logf("info", "预选助战「{s}」(分={d})已契合当前编队（{s}），直接出击", .{ tentative.name, re_score, needLabel(ctx.team_cache.need) });
            return .settled_on_formation;
        }
        ctx.logf("info", "当前编队推荐「{s}」，预选「{s}」(分={d})非最优，返回重选助战", .{ needLabel(ctx.team_cache.need), tentative.name, re_score });
    } else {
        ctx.logf("info", "当前编队推荐「{s}」，返回助战列表精准择优", .{needLabel(ctx.team_cache.need)});
    }

    const b = ctx.match("后退按钮", il_mod.back, 0.14);
    if (b.found) {
        const n = vision.toNormalized(b.x, b.y);
        ctx.tap(n.x, n.y) catch return .settled_on_formation;
    } else if (il_mod.hasAnyText(ctx, il_mod.back, &.{ "返回", "关闭", "后退" })) {
        keys.tapCenter(ctx, .{ .x = 12, .y = 14, .w = 152, .h = 58 });
    } else {
        return .settled_on_formation;
    }
    const back_start = suptNowMs(ctx);
    while (!ctx.isCancelled()) {
        _ = ctx.refresh() catch {};
        if (detect.isChooseFriend()) return .back_to_support;
        if (suptNowMs(ctx) - back_start > 4500) break;
        _ = ctx.sleepMs(140);
    }
    return if (detect.isChooseFriend()) .back_to_support else .settled_on_formation;
}

/// 在助战列表里找并点击目标（手动配置优先，否则根据队伍构成智能匹配最优助战）；
/// 后续是否真正进入编队由调用方 waitFormation 复核（fail-closed）。
pub fn choose(ctx: *context.Context, detect: *detect_mod.Detect, cfg: *const Config, timeout_ms: i64) bool {
    const start = suptNowMs(ctx);
    const alloc = ctx.deps.allocator;
    const lrows = tables_mod.loadServantList(alloc) catch &.{};
    defer if (lrows.len > 0) alloc.free(lrows);
    const srows = tables_mod.loadServantData(alloc) catch &.{};
    defer if (srows.len > 0) alloc.free(srows);
    const mrows = tables_mod.loadServantMeta(alloc) catch &.{};
    defer if (mrows.len > 0) alloc.free(mrows);

    var peeked = false;
    var refreshes: u32 = 0;

    while (!ctx.isCancelled()) {
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(110);
            continue;
        };
        if (detect.isBattleFormation()) {
            if (cfg.template.len == 0 and cfg.servant_id == 0) cacheFormation(ctx, detect);
            return true;
        }
        if (detect.isNoFriend()) {
            if (refreshes >= cfg.max_refresh) {
                ctx.log("error", "好友刷新达到上限仍无可用助战，停机");
                return false;
            }
            keys.tapCenter(ctx, keys.supportRefreshRect());
            _ = ctx.sleepMs(260);
            refreshes += 1;
            continue;
        }
        if (detect.isChooseFriend()) {
            // 1) 指定模板名 / 指定从者 ID
            if (cfg.template.len > 0) {
                if (detect.findFriend(cfg.template)) |p| return tapHit(ctx, p);
                ctx.logf("warn", "助战列表未见模板 {s}，继续查找", .{cfg.template});
            }
            if (cfg.servant_id > 0) {
                if (chooseManualServant(ctx, detect, cfg.servant_id, lrows)) return true;
                ctx.logf("warn", "未找到指定助战从者 {d}，尝试回落助战列表", .{cfg.servant_id});
            }

            // 2) 纯剧情固定 NPC（「NPC」徽标且无玩家助战条目）直接点击
            const has_ref = detect.findSupportRef(.{ .x = 1050, .y = 160, .w = 165, .h = 560 }) != null;
            if (!has_ref) {
                if (detect.find("support/npc", .{ .x = 40, .y = 160, .w = 1200, .h = 560 }, 0.08)) |p| {
                    ctx.log("info", "检测到剧情固定 NPC 助战，直接点击");
                    return tapHit(ctx, p);
                }
            }

            // 3) 首次尚未缓存编队画像时，先短停编队确认页读取己方阵容再择优
            if (!ctx.team_cache.valid and !peeked and has_ref and cfg.servant_id == 0 and cfg.template.len == 0) {
                peeked = true;
                var peek_cards: [4]ScannedCard = undefined;
                const pc = scanVisibleSupportCards(ctx, detect, lrows, srows, mrows, &ctx.team_cache, &peek_cards);
                if (pc > 0) {
                    if (peekFormationOnce(ctx, detect, peek_cards[0], srows, mrows) == .settled_on_formation) {
                        return true;
                    }
                    _ = ctx.refresh() catch return false;
                }
            }

            // 4) 依据编队需求画像分职阶栏扫描择优
            if (ctx.team_cache.enemy_class < 0) {
                if (detect.getQuestEnemyClass()) |ec| ctx.team_cache.enemy_class = ec;
            }
            const cur_tab = activeSupportTab(ctx);
            const plan = preferredTabsForTeam(ctx.team_cache.need, cur_tab, ctx.team_cache.enemy_class);

            var best: ?ScannedCard = null;
            for (plan.tabs[0..plan.count], 0..) |tab, ti| {
                if (ctx.isCancelled()) return false;
                switchTab(ctx, tab);
                const max_swipes: usize = if (ti == 0 or ti == 1) 1 else 0;
                var sw: usize = 0;
                while (sw <= max_swipes and !ctx.isCancelled()) : (sw += 1) {
                    var cards: [4]ScannedCard = undefined;
                    const n = scanVisibleSupportCards(ctx, detect, lrows, srows, mrows, &ctx.team_cache, &cards);
                    for (cards[0..n]) |c| {
                        if (best == null or c.score > best.?.score) best = c;
                    }
                    if (best) |b| {
                        if (b.score >= 115) {
                            ctx.logf("info", "智能助战选人：需求={s} 命中「{s}」(宝具{d}/Lv{d}, 分={d})", .{
                                needLabel(ctx.team_cache.need), b.name, b.np_lv, b.card_lv, b.score,
                            });
                            return tapSupportCardHit(ctx, b.hit);
                        }
                    }
                    if (sw < max_swipes and n > 0) {
                        const prev_y = cards[0].hit.y;
                        const prev_no = cards[0].collection_no;
                        ctx.swipe(0.5, 0.78, 0.5, 0.30, 280) catch break;
                        _ = ctx.sleepMs(240);
                        _ = ctx.refresh() catch break;
                        if (detect.findSupportRef(.{ .x = 1050, .y = 160, .w = 165, .h = 260 })) |nh| {
                            if (@abs(nh.y - prev_y) <= 4 and prev_no > 0) {
                                // 若滚动未位移且首页条目未变，已达列表底端。
                                var chk: [1]ScannedCard = undefined;
                                if (scanVisibleSupportCards(ctx, detect, lrows, srows, mrows, &ctx.team_cache, &chk) > 0 and
                                    chk[0].collection_no == prev_no) break;
                            }
                        }
                    } else break;
                }
            }

            if (best) |b| {
                if (b.tab) |bt| {
                    if (activeSupportTab(ctx) != bt) {
                        switchTab(ctx, bt);
                        var back_cards: [4]ScannedCard = undefined;
                        const bn = scanVisibleSupportCards(ctx, detect, lrows, srows, mrows, &ctx.team_cache, &back_cards);
                        var top_pick: ?ScannedCard = null;
                        for (back_cards[0..bn]) |c| {
                            if (top_pick == null or c.score > top_pick.?.score) top_pick = c;
                        }
                        if (top_pick) |tp| {
                            ctx.logf("info", "智能助战选人：需求={s} 择优「{s}」(宝具{d}/Lv{d}, 分={d})", .{
                                needLabel(ctx.team_cache.need), tp.name, tp.np_lv, tp.card_lv, tp.score,
                            });
                            return tapSupportCardHit(ctx, tp.hit);
                        }
                    }
                }
                ctx.logf("info", "智能助战选人：需求={s} 择优「{s}」(宝具{d}/Lv{d}, 分={d})", .{
                    needLabel(ctx.team_cache.need), b.name, b.np_lv, b.card_lv, b.score,
                });
                return tapSupportCardHit(ctx, b.hit);
            }

            if (detect.findSupportRef(.{ .x = 1050, .y = 160, .w = 165, .h = 560 })) |p| {
                return tapSupportCardHit(ctx, p);
            }
            const flag_roi = vision.Rect{ .x = 1080, .y = 160, .w = 140, .h = 560 };
            if (detect.find("support/npc", flag_roi, 0.1)) |p| {
                const n = vision.toNormalized(p.x - 520, p.y);
                ctx.tap(n.x, n.y) catch {};
                return true;
            }
            ctx.log("error", "助战界面无法定位条目（模板缺失或布局变化），停机");
            return false;
        }
        _ = ctx.sleepMs(110);
        if (timeout_ms > 0 and suptNowMs(ctx) - start > timeout_ms) {
            ctx.log("error", "助战选择超时，停机");
            return false;
        }
    }
    return false;
}

fn tapHit(ctx: *context.Context, p: detect_mod.HitPoint) bool {
    const n = vision.toNormalized(p.x, p.y);
    ctx.tap(n.x, n.y) catch {};
    _ = ctx.sleepMs(220);
    return true;
}

// ---- 行为测试：合成助战界面 + 定向头像命中 ----

const FakeDevice = struct {
    alloc: std.mem.Allocator,
    frame_pix: []const u8,
    taps: std.ArrayList([2]i32) = .empty,

    fn asDevice(self: *FakeDevice) @import("../device.zig").Device {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: @import("../device.zig").VTable = .{
        .screenshot = shotFn,
        .tap = tapFn,
        .swipe = noopSwipe,
        .key = noopKey,
        .text = noopText,
        .launch_app = noopApp,
        .stop_app = noopApp,
    };

    fn shotFn(ptr: *anyopaque, alloc: std.mem.Allocator) @import("../device.zig").CallError!vision.RgbaImage {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        return .{
            .width = vision.standard_width,
            .height = vision.standard_height,
            .pix = try alloc.dupe(u8, self.frame_pix),
        };
    }

    fn tapFn(ptr: *anyopaque, x: f64, y: f64) @import("../device.zig").CallError!void {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        try self.taps.append(self.alloc, .{
            @intFromFloat(x * @as(f64, @floatFromInt(vision.standard_width))),
            @intFromFloat(y * @as(f64, @floatFromInt(vision.standard_height))),
        });
    }

    fn noopSwipe(_: *anyopaque, _: f64, _: f64, _: f64, _: f64, _: i32) @import("../device.zig").CallError!void {}
    fn noopKey(_: *anyopaque, _: i32) @import("../device.zig").CallError!void {}
    fn noopText(_: *anyopaque, _: []const u8) @import("../device.zig").CallError!void {}
    fn noopApp(_: *anyopaque, _: []const u8) @import("../device.zig").CallError!void {}
};

test "choose 定向从者头像命中并点中心" {
    const alloc = std.testing.allocator;
    var store = @import("../templates.zig").TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
    defer store.deinit();
    store.region = "cn";

    // 噪声底帧。
    const pix = try alloc.alloc(u8, 1280 * 720 * 4);
    defer alloc.free(pix);
    var yy: u32 = 0;
    while (yy < 720) : (yy += 1) {
        var xx: u32 = 0;
        while (xx < 1280) : (xx += 1) {
            const i = (@as(usize, yy) * 1280 + xx) * 4;
            const h1: u32 = (xx *% 374761393 +% yy *% 668265263) ^ ((xx *% 2246822519) ^ (yy *% 3266489917));
            pix[i] = @intCast((h1 >> 13) & 0xff);
            pix[i + 1] = @intCast((h1 >> 5) & 0xff);
            pix[i + 2] = @intCast(h1 & 0xff);
            pix[i + 3] = 255;
        }
    }
    const paste = struct {
        fn call(a: std.mem.Allocator, s: *@import("../templates.zig").TemplateStore, frame: *vision.RgbaImage, name: []const u8, atx: i32, aty: i32) !void {
            var img = try s.loadImage(name);
            defer img.deinit(a);
            var py: u32 = 0;
            while (py < img.height) : (py += 1) {
                var px: u32 = 0;
                while (px < img.width) : (px += 1) {
                    const si = (@as(usize, py) * img.width + px) * 4;
                    if (img.pix[si + 3] < 128) continue;
                    const di = (@as(usize, @intCast(aty + @as(i32, @intCast(py)))) * 1280 + @as(usize, @intCast(atx + @as(i32, @intCast(px))))) * 4;
                    frame.pix[di] = img.pix[si];
                    frame.pix[di + 1] = img.pix[si + 1];
                    frame.pix[di + 2] = img.pix[si + 2];
                    frame.pix[di + 3] = 255;
                }
            }
        }
    };
    var frame = vision.RgbaImage{ .width = 1280, .height = 720, .pix = pix };
    paste.call(alloc, &store, &frame, "choosefriend", 1189, 190) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    paste.call(alloc, &store, &frame, "servant_face/f_1000010", 300, 300) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };

    var fake = FakeDevice{ .alloc = alloc, .frame_pix = pix };
    defer fake.taps.deinit(alloc);
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{
        .allocator = alloc,
        .io = std.testing.io,
        .device = fake.asDevice(),
        .templates = &store,
        .token = &token,
    });
    defer ctx.deinit();
    var detect = detect_mod.Detect.init(&ctx);
    defer detect.deinit();

    const cfg = Config{ .servant_id = 1000010 };
    try std.testing.expect(choose(&ctx, &detect, &cfg, 0));
    try std.testing.expectEqual(@as(usize, 1), fake.taps.items.len);
    var face = try store.loadImage("servant_face/f_1000010");
    defer face.deinit(alloc);
    const want_x: i32 = 300 + @as(i32, @intCast(face.width / 2));
    const want_y: i32 = 300 + @as(i32, @intCast(face.height / 2));
    try std.testing.expect(@abs(fake.taps.items[0][0] - want_x) <= 3);
    try std.testing.expect(@abs(fake.taps.items[0][1] - want_y) <= 3);
}

test "parseConfig 解析与默认值" {
    const alloc = std.testing.allocator;
    var cfg = try parseConfig(alloc, "{\"servant_id\":1000100,\"template\":\"servant_face/f_1000100\",\"max_refresh\":2}");
    defer cfg.deinit(alloc);
    try std.testing.expectEqual(@as(i32, 1000100), cfg.servant_id);
    try std.testing.expectEqualStrings("servant_face/f_1000100", cfg.template);
    try std.testing.expectEqual(@as(u32, 2), cfg.max_refresh);
    var empty = try parseConfig(alloc, "  ");
    defer empty.deinit(alloc);
    try std.testing.expectEqual(@as(i32, 0), empty.servant_id);
    try std.testing.expectEqual(@as(u32, 3), empty.max_refresh);
}
