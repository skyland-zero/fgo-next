//! 助战选择（Phase 4 起，2026-12-13）：识别驱动的助战筛选。
//!
//! 语义参考 MaaFgo 助战选择（界面锚点 → 列表条目 → 定向从者头像匹配 → 点击命中中心），
//! 但第一期只做「定向从者 id / 指定模板名 / 旗标行锚点」三档，礼装与技能等级筛选
//! 待模板资产齐备后扩展（见 docs/feature-matrix.md 助战条）。
//! 纪律：条目点击一律模板定位后点命中中心；定位不到即失败返回（由调用方停机），
//! 绝不盲点固定坐标（AGENTS.md 点击纪律）。

const std = @import("std");
const team_mod = @import("team.zig");
const context = @import("neo_fgo").context;
const detect_mod = @import("detect.zig");
const keys = @import("keys.zig");
const vision = @import("neo_fgo").vision;
const templates_mod = @import("neo_fgo").templates;
const stb = @import("neo_fgo").stb;
const asset_pack = @import("asset_pack.zig");
const mystic_code = @import("mystic_code.zig");
const formations_mod = @import("formations.zig");

pub const Config = struct {
    /// 定向从者 id（>0 时用 servant_face_cn/f_<id> 或 OCR 在列表内查找）。
    servant_id: i32 = 0,
    /// 定向概念礼装 id（非空时用 equipfaces_cn/<stem> 在助战卡片礼装位匹配）。
    equip_id: []u8 = &.{},
    /// 指定模板相对名（如 "servant_face_cn/f_1000100"；空=不指定）。
    template: []u8 = &.{},
    /// 刷新次数上限（无好友可用时刷新，超过即失败）。
    max_refresh: u32 = 5,
    /// 强制优先选择剧情固定 NPC/客将从者助战（规则指定时）。
    force_npc: bool = false,

    pub fn deinit(self: *Config, allocator: std.mem.Allocator) void {
        if (self.template.len > 0) allocator.free(self.template);
        if (self.equip_id.len > 0) allocator.free(self.equip_id);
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

fn fieldBool(obj: []const u8, key: []const u8, fallback: bool) bool {
    var pat_buf: [40]u8 = undefined;
    const pat = std.fmt.bufPrint(&pat_buf, "\"{s}\"", .{key}) catch return fallback;
    const ki = std.mem.indexOf(u8, obj, pat) orelse return fallback;
    var i = skipWs(obj, ki + pat.len);
    if (i >= obj.len or obj[i] != ':') return fallback;
    i = skipWs(obj, i + 1);
    if (std.mem.startsWith(u8, obj[i..], "true")) return true;
    if (std.mem.startsWith(u8, obj[i..], "false")) return false;
    return fallback;
}

/// 解析助战配置 JSON（字段：servant_id / equip_id / template / max_refresh / force_npc）；空串返回默认配置。
pub fn parseConfig(allocator: std.mem.Allocator, json: []const u8) ParseError!Config {
    if (std.mem.trim(u8, json, " \t\r\n").len == 0) return .{};
    return .{
        .servant_id = fieldInt(json, "servant_id", 0),
        .equip_id = try fieldString(allocator, json, "equip_id"),
        .template = try fieldString(allocator, json, "template"),
        .max_refresh = @intCast(std.math.clamp(fieldInt(json, "max_refresh", 5), 0, 99)),
        .force_npc = fieldBool(json, "force_npc", false),
    };
}

const tables_mod = @import("tables.zig");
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

const tab_x = [10]i32{ 150, 211, 272, 332, 393, 454, 515, 575, 636, 698 };
const tab_y: i32 = 130;

const MetaCandidate = struct {
    collection_no: i32,
    tab: SupportTab,
    score: i32,
    np_hint: []const u8 = "",
};

const buster_support_cands = [_]MetaCandidate{
    .{ .collection_no = 314, .tab = .assassin, .score = 126 }, // 光之高扬斯卡娅
    .{ .collection_no = 316, .tab = .extra, .score = 120 }, // 奥伯龙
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
    .{ .collection_no = 371, .tab = .assassin, .score = 88 }, // 特斯卡特利波卡
    .{ .collection_no = 37, .tab = .caster, .score = 84 }, // 诸葛孔明
    .{ .collection_no = 241, .tab = .rider, .score = 82 }, // 莱妮丝
    .{ .collection_no = 404, .tab = .caster, .score = 80 }, // 由井正雪
};

const quick_support_cands = [_]MetaCandidate{
    .{ .collection_no = 357, .tab = .extra, .score = 126 }, // 斯卡哈·斯卡蒂 (Ruler)
    .{ .collection_no = 215, .tab = .caster, .score = 120 }, // 斯卡哈·斯卡蒂 (Caster)
    .{ .collection_no = 316, .tab = .extra, .score = 108 }, // 奥伯龙
    .{ .collection_no = 426, .tab = .extra, .score = 98 }, // Kazuradrop
    .{ .collection_no = 429, .tab = .berserker, .score = 92 }, // 娄希
    .{ .collection_no = 284, .tab = .caster, .score = 88, .np_hint = "希望之星" }, // 阿尔托莉雅·卡斯特
    .{ .collection_no = 37, .tab = .caster, .score = 82 }, // 诸葛孔明
};

const dps_carry_cands = [_]MetaCandidate{
    .{ .collection_no = 444, .tab = .extra, .score = 114 }, // U-奥尔加玛丽
    .{ .collection_no = 309, .tab = .berserker, .score = 112 }, // 摩根
    .{ .collection_no = 355, .tab = .berserker, .score = 108 }, // 伊吹童子(狂)
    .{ .collection_no = 247, .tab = .berserker, .score = 106 }, // 阿周那〔Alter〕
    .{ .collection_no = 373, .tab = .extra, .score = 105 }, // 库库尔坎
    .{ .collection_no = 418, .tab = .extra, .score = 104 }, // 谜之代行者C.I.E.L
    .{ .collection_no = 351, .tab = .extra, .score = 102 }, // Archetype：Earth
    .{ .collection_no = 417, .tab = .extra, .score = 100 }, // 埃列什基伽勒(Beast)
    .{ .collection_no = 385, .tab = .caster, .score = 99 }, // 雨之魔女梣
    .{ .collection_no = 386, .tab = .berserker, .score = 98, .np_hint = "希望之剑" }, // 水妃
    .{ .collection_no = 377, .tab = .extra, .score = 97 }, // 德拉科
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
        37, 62, 150, 215, 241, 284, 314, 316, 353, 357, 371, 404, 426 => return true,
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

fn needLabel(need: team_mod.TeamNeed) []const u8 {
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
    prof: *team_mod.TeamProfile,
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
                    284, 353, 62, 371, 404 => prof.arts_weight += slot_w,
                    215, 357, 426 => prof.quick_weight += slot_w,
                    else => {},
                }
            } else {
                prof.dps_count += 1;
                var dps_w: u16 = if (i < 3) 12 else 4;
                if (prof.servant_np_lvs[i] >= 3) dps_w += if (i < 3) 4 else 1;
                // 表协议统一为 0=Arts(蓝) 1=Quick(绿) 2=Buster(红)。
                if (tables_mod.findServantMeta(mrows, sid)) |mr| {
                    switch (mr.np_color) {
                        0 => prof.arts_weight += dps_w,
                        1 => prof.quick_weight += dps_w,
                        2 => prof.buster_weight += dps_w,
                        else => {},
                    }
                } else if (tables_mod.findServant(srows, sid)) |sr| {
                    switch (sr.np[1]) {
                        0 => prof.arts_weight += dps_w,
                        1 => prof.quick_weight += dps_w,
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
    const srows = tables_mod.getServantData();
    if (srows.len == 0) return;
    const mrows = tables_mod.getServantMeta();

    const slots = detect.readFormationSlots(srows);
    const keep_battle = team_mod.cache(ctx).valid and team_mod.cache(ctx).from_battle;
    var prof = team_mod.TeamProfile{
        .from_battle = false,
        .team_index = detect.getTeamIndex() orelse team_mod.cache(ctx).team_index,
        .enemy_class = detect.getQuestEnemyClass() orelse team_mod.cache(ctx).enemy_class,
        .battle_settings_ok = team_mod.cache(ctx).battle_settings_ok,
        .forced_npc = team_mod.cache(ctx).forced_npc,
        .support_np_lv = team_mod.cache(ctx).support_np_lv,
        .support_skills_ten = team_mod.cache(ctx).support_skills_ten,
        .mystic_code_id = team_mod.cache(ctx).mystic_code_id,
        .formation_slot = team_mod.cache(ctx).formation_slot,
        .expected_mystic_code_id = team_mod.cache(ctx).expected_mystic_code_id,
        .swap_prefer_support_id = team_mod.cache(ctx).swap_prefer_support_id,
        .swap_min_stage = team_mod.cache(ctx).swap_min_stage,
    };
    const same_team = keep_battle and prof.team_index == team_mod.cache(ctx).team_index;
    var decks: [6][3]u8 = @splat(.{ 0, 0, 0 });
    var kept_battle_ids = false;
    var own_present = false;
    for (0..6) |i| {
        if (slots[i].is_support) prof.support_slot = @intCast(i);
        if (!slots[i].is_support and slots[i].class_id >= 0) own_present = true;
        prof.servant_classes[i] = slots[i].class_id;
        prof.servant_np_lvs[i] = slots[i].np_lv;
        prof.servant_skill_lvs[i] = slots[i].skill_lvs;
        if (same_team and !slots[i].is_support and slots[i].class_id >= 0 and
            slots[i].class_id == team_mod.cache(ctx).servant_classes[i] and team_mod.cache(ctx).servant_ids[i] != 0)
        {
            prof.servant_ids[i] = team_mod.cache(ctx).servant_ids[i];
            if (prof.servant_np_lvs[i] == 0) prof.servant_np_lvs[i] = team_mod.cache(ctx).servant_np_lvs[i];
            if (prof.servant_skill_lvs[i][0] == 0) prof.servant_skill_lvs[i] = team_mod.cache(ctx).servant_skill_lvs[i];
            kept_battle_ids = true;
        } else {
            prof.servant_ids[i] = slots[i].servant_id;
        }
        decks[i] = .{ slots[i].quick, slots[i].arts, slots[i].buster };
    }
    // 「客将从者/剧情固定 NPC」只代表助战位固定，不代表整队都是 NPC。
    // 只要确认编队里仍有己方从者，就撤销 forced_npc，避免普通幕间被降级成 safe + 通用 fail_safe。
    if (prof.forced_npc and own_present) {
        prof.forced_npc = false;
        ctx.techLog("debug", "编队含己方从者，取消剧情固定NPC标记（仅固定助战）");
    }
    prof.from_battle = kept_battle_ids;
    finalizeTeamProfile(&prof, srows, mrows, decks);
    // 编队确认页自动识别当前御主礼装（左下角图标，AGPL 来源模板）；识别失败不清空同队旧值。
    if (mystic_code.detectEquipped(ctx, detect)) |mc| {
        prof.mystic_code_id = mc.id;
        ctx.techLogf("info", "御主礼装自动识别：{d} (score={d:.4})", .{ mc.id, mc.score });
    } else if (!same_team) {
        prof.mystic_code_id = 0;
        ctx.log("warn", "御主礼装自动识别失败：本场禁用御主技能（不猜测）");
    }
    team_mod.updateProfile(ctx, prof);
    ctx.logf("debug", "编队详情：[0]({d}:{d},{d}/{d}/{d},np{d},{d}/{d}/{d}) [1]({d}:{d},{d}/{d}/{d},np{d},{d}/{d}/{d}) sup={d}", .{
        prof.servant_ids[0], prof.servant_classes[0], decks[0][0], decks[0][1], decks[0][2], prof.servant_np_lvs[0], prof.servant_skill_lvs[0][0], prof.servant_skill_lvs[0][1], prof.servant_skill_lvs[0][2],
        prof.servant_ids[1], prof.servant_classes[1], decks[1][0], decks[1][1], decks[1][2], prof.servant_np_lvs[1], prof.servant_skill_lvs[1][0], prof.servant_skill_lvs[1][1], prof.servant_skill_lvs[1][2],
        prof.support_slot,
    });
    ctx.techLogf("info", "编队感知（队{d}）：主色={s} 推荐助战={s} DPS={d} 拐={d} 敌职={d}", .{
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
    var prof = team_mod.cache(ctx).*;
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
    team_mod.updateProfile(ctx, prof);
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
    return tables_mod.normalizeNameAlloc(alloc, raw);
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
    const slash = std.mem.indexOfScalar(u8, txt, '/') orelse txt.len;
    const head = txt[0..slash];
    var best: i32 = 0;
    var i: usize = 0;
    while (i < head.len) {
        if (head[i] >= '0' and head[i] <= '9') {
            var val: i32 = 0;
            while (i < head.len and head[i] >= '0' and head[i] <= '9') : (i += 1) {
                val = val * 10 + @as(i32, head[i] - '0');
            }
            if (val >= 1 and val <= 120) best = val;
            continue;
        }
        i += 1;
    }
    if (best > 0) return best;
    if (std.mem.indexOf(u8, txt, "120") != null) return 120;
    if (std.mem.indexOf(u8, txt, "11") != null) return 110;
    if (std.mem.indexOf(u8, txt, "100") != null) return 100;
    if (std.mem.indexOf(u8, txt, "90") != null) return 90;
    return 0;
}

const CeKind = enum(u8) { none, bond_qp, black_grail, kaleid, np50_dmg, crit_star };

const SupportCeSpec = struct {
    tmpl: []const u8,
    name: []const u8,
    kind: CeKind,
};

const support_ce_catalog = [_]SupportCeSpec{
    .{ .tmpl = "equipfaces_cn/f_94035200", .name = "迦勒底午茶时光", .kind = .bond_qp },
    .{ .tmpl = "equipfaces_cn/f_94019700", .name = "迦勒底午餐时光", .kind = .bond_qp },
    .{ .tmpl = "equipfaces_cn/f_94039900", .name = "名侦探芙尔摩斯", .kind = .bond_qp },
    .{ .tmpl = "equipfaces_cn/f_94007800", .name = "蒙娜丽莎", .kind = .bond_qp },
    .{ .tmpl = "equipfaces_cn/f_94036900", .name = "贝拉·丽莎", .kind = .bond_qp },
    .{ .tmpl = "equipfaces_cn/f_94003600", .name = "旅途的开始", .kind = .bond_qp },
    .{ .tmpl = "equipfaces_cn/f_94004800", .name = "黑之圣杯", .kind = .black_grail },
    .{ .tmpl = "equipfaces_cn/f_94060200", .name = "幻想公主", .kind = .black_grail },
    .{ .tmpl = "equipfaces_cn/f_94003500", .name = "天之杯", .kind = .black_grail },
    .{ .tmpl = "equipfaces_cn/f_94003400", .name = "万华镜", .kind = .kaleid },
    .{ .tmpl = "equipfaces_cn/f_94053200", .name = "魔道元帅", .kind = .kaleid },
    .{ .tmpl = "equipfaces_cn/f_94002800", .name = "虚数魔术", .kind = .kaleid },
    .{ .tmpl = "equipfaces_cn/f_94052000", .name = "虚数属性", .kind = .kaleid },
    .{ .tmpl = "equipfaces_cn/f_94016400", .name = "黄金相扑", .kind = .np50_dmg },
    .{ .tmpl = "equipfaces_cn/f_94020900", .name = "圣夜晚餐", .kind = .np50_dmg },
    .{ .tmpl = "equipfaces_cn/f_94021000", .name = "魔性菩萨", .kind = .np50_dmg },
    .{ .tmpl = "equipfaces_cn/f_94065600", .name = "舞在芙蓉", .kind = .np50_dmg },
    .{ .tmpl = "equipfaces_cn/f_94062900", .name = "双马尾", .kind = .np50_dmg },
    .{ .tmpl = "equipfaces_cn/f_94063600", .name = "冰雪战士", .kind = .np50_dmg },
    .{ .tmpl = "equipfaces_cn/f_94018500", .name = "苍玉之魔法少女", .kind = .np50_dmg },
    .{ .tmpl = "equipfaces_cn/f_94006500", .name = "2030年的碎片", .kind = .crit_star },
    .{ .tmpl = "equipfaces_cn/f_94004000", .name = "宇宙棱镜", .kind = .crit_star },
};

const ScannedCard = struct {
    hit: detect_mod.HitPoint,
    collection_no: i32 = 0,
    name: []const u8 = "",
    cls_str: []const u8 = "",
    np_lv: i32 = 1,
    card_lv: i32 = 0,
    skills_ten: i32 = 0,
    ce_kind: CeKind = .none,
    ce_name: []const u8 = "",
    ce_mlb: bool = false,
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

    const norm_names = tables_mod.getNormalizedServantNames();
    const use_cached_norms = norm_names.len == lrows.len;
    var best_row: ?*const tables_mod.ServantListRow = null;
    var best_rank: i32 = 0;
    for (lrows, 0..) |*lr, idx| {
        var owned_target: ?[]u8 = null;
        defer if (owned_target) |ot| alloc.free(ot);
        const clean_target: []const u8 = if (use_cached_norms)
            norm_names[idx]
        else blk: {
            const t = normalizeName(alloc, lr.name) catch continue;
            owned_target = t;
            break :blk t;
        };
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
        // U-奥尔加玛丽(4000100)：宝具「既已过去的人理之终」；名字 OCR 易被字体干扰，用宝具名兜底。
        if (lr.collection_no == 444 and (std.mem.indexOf(u8, np_text, "人理之终") != null or std.mem.indexOf(u8, np_text, "既已过去") != null)) rank += 400;

        if (rank > best_rank) {
            best_rank = rank;
            best_row = lr;
        }
    }
    return best_row;
}

fn scoreServantCandidate(
    card: *const ScannedCard,
    team: *const team_mod.TeamProfile,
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
            // 0=Arts(蓝) 1=Quick(绿) 2=Buster(红)
            if (team.need == .dps or team.need == .auto) {
                score = switch (mr.np_type) {
                    1 => 68,
                    0 => 52,
                    else => 40,
                };
            } else {
                const want_color: i32 = switch (team.need) {
                    .arts_support => 0,
                    .quick_support => 1,
                    .buster_support => 2,
                    else => -1,
                };
                if (mr.np_type == 2) {
                    score = if (want_color >= 0 and mr.np_color == want_color) 78 else 64;
                } else {
                    score = if (want_color >= 0 and mr.np_color == want_color and mr.np_type == 1) 62 else 46;
                }
            }
        }
    }
    _ = srows;

    // 读取己方编队真实练度：高宝满配核心锁定同色拐；若己方主攻仅为低宝/半成品技能，则大幅提高高宝好友大腿权重
    var own_dps_peak_np: u8 = 0;
    var own_dps_weak = false;
    var checked_own_dps: usize = 0;
    for (0..3) |i| {
        if (team.support_slot >= 0 and @as(usize, @intCast(team.support_slot)) == i) continue;
        const sid = team.servant_ids[i];
        if (sid > 0 and isMetaSupportId(sid, &.{}, mrows)) continue;
        if (team.servant_classes[i] < 0 and sid == 0) continue;
        checked_own_dps += 1;
        if (team.servant_np_lvs[i] > own_dps_peak_np) own_dps_peak_np = team.servant_np_lvs[i];
        const sk = team.servant_skill_lvs[i];
        const sk_sum: u16 = @as(u16, sk[0]) + sk[1] + sk[2];
        if (team.servant_np_lvs[i] == 1 and sk_sum > 0 and sk_sum < 22) own_dps_weak = true;
    }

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

    const cand_is_sup = card.collection_no > 0 and isMetaSupportId(card.collection_no, &.{}, mrows);
    const wants_sup = (team.need == .buster_support or team.need == .arts_support or team.need == .quick_support);

    if (team.enemy_class >= 0 and card.cls_str.len > 0) {
        const cid = classIdFromStr(card.cls_str);
        if (cid >= 0) {
            const adv = detect_mod.Detect.classAdvantage(cid, team.enemy_class);
            const dps_adv = !wants_sup or !cand_is_sup;
            if (adv >= 1.9) {
                score += if (dps_adv) @as(i32, 22) else 4;
            } else if (adv >= 1.4) {
                score += if (dps_adv) @as(i32, 14) else 2;
            } else if (adv <= 0.6) {
                score -= if (dps_adv) @as(i32, 25) else 4;
            }
        }
    }

    if (wants_sup and cand_is_sup) {
        // 纯拐优先：310 满技能与羁绊/辅助礼装权重大幅高于等级与宝具等级；欠缺满技能重罚防早退误选
        score += switch (card.skills_ten) {
            3 => @as(i32, 16),
            2 => 6,
            1 => -4,
            else => -18,
        };
        if (own_dps_peak_np >= 3 and card.skills_ten == 3) score += 6;
        score += @min(@as(i32, 8), @max(0, card.np_lv - 1) * 2);
        if (card.card_lv >= 120) {
            score += 4;
        } else if (card.card_lv >= 100) {
            score += 2;
        } else if (card.card_lv > 0 and card.card_lv < 90) {
            score -= 8;
        }
        score += switch (card.ce_kind) {
            .bond_qp => if (card.ce_mlb) @as(i32, 16) else 8,
            .crit_star => if (card.ce_mlb) @as(i32, 10) else 6,
            .kaleid, .np50_dmg => if (card.ce_mlb) @as(i32, 7) else 4,
            .black_grail => if (card.ce_mlb) @as(i32, 3) else 1,
            .none => 0,
        };
    } else if (wants_sup) {
        // 需求拐而候选非拐时重罚：防止助战页高宝Lv120非拐打手仅凭宝具/等级反超真拐
        score -= 24;
        score += @min(@as(i32, 8), @max(0, card.np_lv - 1) * 2);
        if (card.card_lv >= 120) {
            score += 4;
        } else if (card.card_lv >= 100) {
            score += 2;
        } else if (card.card_lv > 0 and card.card_lv < 90) {
            score -= 8;
        }
        score += switch (card.skills_ten) {
            3 => @as(i32, 6),
            2 => 2,
            1 => 0,
            else => -8,
        };
        score += switch (card.ce_kind) {
            .black_grail => if (card.ce_mlb) @as(i32, 6) else 4,
            .kaleid => if (card.ce_mlb) @as(i32, 5) else 3,
            .np50_dmg => if (card.ce_mlb) @as(i32, 4) else 2,
            .bond_qp => if (card.ce_mlb) @as(i32, 8) else 4,
            .crit_star => if (card.ce_mlb) @as(i32, 4) else 2,
            .none => 0,
        };
    } else {
        // 打手优先：高宝具等级 + 满圣杯 + 增伤/起始NP礼装为主权重
        score += switch (card.np_lv) {
            2 => @as(i32, 14),
            3 => 24,
            4 => 30,
            5 => 36,
            else => 0,
        };
        if (own_dps_weak and checked_own_dps > 0 and card.np_lv >= 3) score += 12;
        if (card.card_lv >= 120) {
            score += 14;
        } else if (card.card_lv >= 110) {
            score += 9;
        } else if (card.card_lv >= 100) {
            score += 6;
        } else if (card.card_lv > 0 and card.card_lv < 90) {
            score -= 10;
        }
        score += switch (card.skills_ten) {
            3 => @as(i32, 10),
            2 => 5,
            1 => 0,
            else => -8,
        };
        score += switch (card.ce_kind) {
            .black_grail => if (card.ce_mlb) @as(i32, 22) else 12,
            .kaleid => if (card.ce_mlb) @as(i32, 16) else 11,
            .np50_dmg => if (card.ce_mlb) @as(i32, 12) else 7,
            .bond_qp => if (card.ce_mlb) @as(i32, 4) else 2,
            .crit_star => if (card.ce_mlb) @as(i32, 4) else 2,
            .none => 0,
        };
    }
    return score;
}

const CeTemplateStats = struct {
    cnt: f64,
    sum_t: [3]u64,
    t_sq: [3]f64,
};

fn computeCeTemplateStats(tmpl: *const vision.Template, stride: i32) ?CeTemplateStats {
    if (tmpl.width < 114 or tmpl.height < 40) return null;
    var sum_t = [3]u64{ 0, 0, 0 };
    var sum_t2 = [3]u64{ 0, 0, 0 };
    var cnt_u: u64 = 0;
    var y: i32 = 2;
    while (y < 38) : (y += stride) {
        const trow = tmpl.rgb[@as(usize, @intCast(y)) * tmpl.width * 3 ..];
        var x: i32 = 2;
        while (x < 114) : (x += stride) {
            const ti = @as(usize, @intCast(x)) * 3;
            inline for (0..3) |c| {
                const tv: u64 = trow[ti + c];
                sum_t[c] += tv;
                sum_t2[c] += tv * tv;
            }
            cnt_u += 1;
        }
    }
    if (cnt_u == 0) return null;
    const cnt: f64 = @floatFromInt(cnt_u);
    var t_sq = [3]f64{ 0, 0, 0 };
    var tot_t_sq: f64 = 0;
    inline for (0..3) |c| {
        const st: f64 = @floatFromInt(sum_t[c]);
        const st2: f64 = @floatFromInt(sum_t2[c]);
        const mt = st / cnt;
        t_sq[c] = st2 - cnt * mt * mt;
        tot_t_sq += t_sq[c];
    }
    if (tot_t_sq <= 1e-6) return null;
    return .{ .cnt = cnt, .sum_t = sum_t, .t_sq = t_sq };
}

fn ceStripeNccWithStats(
    img: *const vision.RgbaImage,
    tmpl: *const vision.Template,
    tstats: *const CeTemplateStats,
    fx0: i32,
    fy0: i32,
    stride: i32,
) f64 {
    if (fx0 < 0 or fy0 < 0 or fx0 + 114 > @as(i32, @intCast(img.width)) or fy0 + 40 > @as(i32, @intCast(img.height))) return -1;
    // 内层全部走精确 u64 整数累计（模板统计已预先算出），彻底省去逐像素 u8->f64 转换。
    var sum_i = [3]u64{ 0, 0, 0 };
    var sum_i2 = [3]u64{ 0, 0, 0 };
    var sum_ti = [3]u64{ 0, 0, 0 };
    var y: i32 = 2;
    while (y < 38) : (y += stride) {
        const trow = tmpl.rgb[@as(usize, @intCast(y)) * tmpl.width * 3 ..];
        const irow = img.pix[(@as(usize, @intCast(fy0 + y)) * img.width + @as(usize, @intCast(fx0))) * 4 ..];
        var x: i32 = 2;
        while (x < 114) : (x += stride) {
            const ux: usize = @intCast(x);
            const ti = ux * 3;
            const ii = ux * 4;
            inline for (0..3) |c| {
                const tv: u64 = trow[ti + c];
                const iv: u64 = irow[ii + c];
                sum_i[c] += iv;
                sum_i2[c] += iv * iv;
                sum_ti[c] += tv * iv;
            }
        }
    }
    const cnt = tstats.cnt;
    var cov: f64 = 0;
    var t_sq: f64 = 0;
    var i_sq: f64 = 0;
    inline for (0..3) |c| {
        const mt = @as(f64, @floatFromInt(tstats.sum_t[c])) / cnt;
        const si: f64 = @floatFromInt(sum_i[c]);
        const si2: f64 = @floatFromInt(sum_i2[c]);
        const sti: f64 = @floatFromInt(sum_ti[c]);
        const mi = si / cnt;
        cov += sti - cnt * mt * mi;
        t_sq += tstats.t_sq[c];
        i_sq += si2 - cnt * mi * mi;
    }
    if (t_sq <= 1e-6 or i_sq <= 1e-6) return -1;
    return cov / @sqrt(t_sq * i_sq);
}

fn ceStripeNcc(
    img: *const vision.RgbaImage,
    tmpl: *const vision.Template,
    fx0: i32,
    fy0: i32,
    stride: i32,
) f64 {
    const ts = computeCeTemplateStats(tmpl, stride) orelse return -1;
    return ceStripeNccWithStats(img, tmpl, &ts, fx0, fy0, stride);
}

fn detectCeMlbStar(img: *const vision.RgbaImage, hit_y: i32) bool {
    const x0: i32 = 178;
    const x1: i32 = 204;
    const y0: i32 = hit_y + 112;
    const y1: i32 = hit_y + 136;
    if (x0 < 0 or y0 < 0 or x1 > @as(i32, @intCast(img.width)) or y1 > @as(i32, @intCast(img.height))) return false;
    var gold_px: usize = 0;
    var peak_px: usize = 0;
    var y = y0;
    while (y < y1) : (y += 1) {
        var x = x0;
        while (x < x1) : (x += 1) {
            const p = (@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4;
            const r = img.pix[p];
            const g = img.pix[p + 1];
            const b = img.pix[p + 2];
            if (r >= 210 and g >= 190 and @as(i32, r) + @as(i32, g) - 2 * @as(i32, b) >= 130) {
                gold_px += 1;
            }
            if (r >= 240 and g >= 230 and b >= 85 and @as(i32, r) + @as(i32, g) - 2 * @as(i32, b) >= 140) {
                peak_px += 1;
            }
        }
    }
    return gold_px >= 10 and peak_px >= 5;
}

const CePrecomp = struct {
    spec: SupportCeSpec,
    tmpl: vision.Template,
    coarse: CeTemplateStats,
    fine: ?CeTemplateStats,

    fn deinit(self: *CePrecomp, alloc: std.mem.Allocator) void {
        vision.deinitTemplate(alloc, &self.tmpl);
        self.* = undefined;
    }
};

const DecodedAssetRgba = struct {
    api: *const stb.Api,
    ptr: [*]u8,
    img: vision.RgbaImage,

    fn deinit(self: *DecodedAssetRgba) void {
        self.api.image_free(self.ptr);
        self.* = undefined;
    }
};

fn decodeAssetRgba(alloc: std.mem.Allocator, io: std.Io, templates_dir: []const u8, key: []const u8) ?DecodedAssetRgba {
    const asset = asset_pack.lookupOwned(alloc, io, templates_dir, .catalog_images, key) orelse return null;
    defer alloc.free(asset.bytes);
    if (asset.bytes.len == 0 or asset.bytes.len > std.math.maxInt(c_int)) return null;
    const api = stb.get(alloc) orelse return null;
    var w: c_int = 0;
    var h: c_int = 0;
    var ch: c_int = 0;
    const ptr = api.load_from_memory(asset.bytes.ptr, @intCast(asset.bytes.len), &w, &h, &ch, 4) orelse return null;
    if (w <= 0 or h <= 0) {
        api.image_free(ptr);
        return null;
    }
    const len = @as(usize, @intCast(w)) * @as(usize, @intCast(h)) * 4;
    return .{
        .api = api,
        .ptr = ptr,
        .img = .{ .width = @intCast(w), .height = @intCast(h), .pix = ptr[0..len] },
    };
}

fn makeRgbTemplate(alloc: std.mem.Allocator, img: *const vision.RgbaImage) !vision.Template {
    if (img.width == 0 or img.height == 0) return error.EmptyMask;
    const n = @as(usize, img.width) * img.height;
    const rgb = try alloc.alloc(u8, n * 3);
    errdefer alloc.free(rgb);
    var i: usize = 0;
    while (i < n) : (i += 1) {
        rgb[i * 3] = img.pix[i * 4];
        rgb[i * 3 + 1] = img.pix[i * 4 + 1];
        rgb[i * 3 + 2] = img.pix[i * 4 + 2];
    }
    return .{ .name = "", .width = img.width, .height = img.height, .rgb = rgb, .mask = &.{} };
}

/// 礼装模板图优先来自 catalog_images.bin（equip/<id>，JPEG，stb 可解码）；
/// 开发态资产包缺失时回退原始 equipfaces_cn PNG（发行包不携带该源图目录）。
fn loadCeTemplate(
    alloc: std.mem.Allocator,
    io: std.Io,
    store: *templates_mod.TemplateStore,
    equip_id: []const u8,
    raw_name: []const u8,
) ?vision.Template {
    var key_buf: [64]u8 = undefined;
    if (std.fmt.bufPrint(&key_buf, "equip/{s}", .{equip_id})) |key| {
        if (decodeAssetRgba(alloc, io, store.dir, key)) |dec0| {
            var dec = dec0;
            defer dec.deinit();
            if (makeRgbTemplate(alloc, &dec.img)) |tmpl| return tmpl else |_| {}
        }
    } else |_| {}
    var img = store.loadImage(raw_name) catch return null;
    defer img.deinit(store.allocator);
    return makeRgbTemplate(alloc, &img) catch null;
}

fn equipIdForTemplateStem(stem: []const u8) ?[]const u8 {
    for (tables_mod.getEquipList()) |row| {
        if (std.mem.eql(u8, formations_mod.firstImageStem(row.images_raw), stem)) return row.id;
    }
    return null;
}

fn buildCePrecomp(ctx: *const context.Context, out: *[support_ce_catalog.len]?CePrecomp) void {
    const store = ctx.deps.templates orelse return;
    const alloc = ctx.deps.allocator;
    const prefix = "equipfaces_cn/";
    for (support_ce_catalog, 0..) |spec, i| {
        const stem = if (std.mem.startsWith(u8, spec.tmpl, prefix)) spec.tmpl[prefix.len..] else continue;
        const equip_id = equipIdForTemplateStem(stem) orelse continue;
        var tmpl = loadCeTemplate(alloc, ctx.deps.io, store, equip_id, spec.tmpl) orelse continue;
        const coarse = computeCeTemplateStats(&tmpl, 4) orelse {
            vision.deinitTemplate(alloc, &tmpl);
            continue;
        };
        const fine = computeCeTemplateStats(&tmpl, 2);
        out[i] = .{
            .spec = spec,
            .tmpl = tmpl,
            .coarse = coarse,
            .fine = fine,
        };
    }
}

fn deinitCePrecompArray(alloc: std.mem.Allocator, out: *[support_ce_catalog.len]?CePrecomp) void {
    for (out) |*entry| {
        if (entry.*) |*e| e.deinit(alloc);
    }
}

fn scanCardCraftEssence(
    img: *const vision.RgbaImage,
    precomp: []const ?CePrecomp,
    card: *ScannedCard,
) void {
    if (card.hit.y + 132 > @as(i32, @intCast(img.height))) return;
    card.ce_mlb = detectCeMlbStar(img, card.hit.y);

    var best_score: f64 = 0.68;
    var best_spec: ?SupportCeSpec = null;
    for (precomp) |entry_opt| {
        const entry = entry_opt orelse continue;
        const tmpl = &entry.tmpl;
        var coarse_best: f64 = -1;
        var best_fx: i32 = 55;
        var best_fy: i32 = card.hit.y + 89;
        var dy: i32 = 86;
        while (dy <= 94) : (dy += 2) {
            var fx: i32 = 54;
            while (fx <= 62) : (fx += 2) {
                const s = ceStripeNccWithStats(img, tmpl, &entry.coarse, fx, card.hit.y + dy, 4);
                if (s > coarse_best) {
                    coarse_best = s;
                    best_fx = fx;
                    best_fy = card.hit.y + dy;
                }
            }
        }
        if (coarse_best < 0.54) continue;
        const fine_stats = entry.fine orelse continue;
        var ox: i32 = best_fx - 1;
        while (ox <= best_fx + 1) : (ox += 1) {
            var oy: i32 = best_fy - 1;
            while (oy <= best_fy + 1) : (oy += 1) {
                const fine = ceStripeNccWithStats(img, tmpl, &fine_stats, ox, oy, 2);
                if (fine > best_score) {
                    best_score = fine;
                    best_spec = entry.spec;
                }
            }
        }
    }
    if (best_spec) |sp| {
        card.ce_kind = sp.kind;
        card.ce_name = sp.name;
    }
}

/// 批量 OCR 一组 ROI；批失败退回逐区（旧语义），结果所有权交给 out_slots。
fn ocrRoisBatch(ctx: *const context.Context, alloc: std.mem.Allocator, rois: []const vision.Rect, out_slots: []?[]u8) void {
    if (rois.len == 0) return;
    if (ctx.ocrTextBatch(rois)) |batch| {
        for (batch, 0..) |t, i| out_slots[i] = t;
        alloc.free(batch);
    } else |_| {
        for (rois, 0..) |r, i| out_slots[i] = ctx.ocrText(r) catch null;
    }
}

fn freeOptText(alloc: std.mem.Allocator, mt: ?[]u8) void {
    if (mt) |t| {
        if (t.len > 0) alloc.free(t);
    }
}

const CardOcr = struct {
    name: ?[]u8 = null,
    np: ?[]u8 = null,
    lv: ?[]u8 = null,
    sk: ?[]u8 = null,
    lv_valid: bool = false,
    sk_valid: bool = false,
    cells: [3]?[]u8 = .{ null, null, null },
};

const OcrRef = struct { card: usize, kind: u8 };

fn scanVisibleSupportCards(
    ctx: *const context.Context,
    detect: *const detect_mod.Detect,
    lrows: []const tables_mod.ServantListRow,
    srows: []const tables_mod.ServantRow,
    mrows: []const tables_mod.ServantMetaRow,
    team: *const team_mod.TeamProfile,
    out: []ScannedCard,
) usize {
    const alloc = ctx.deps.allocator;
    const tab = activeSupportTab(ctx);

    // 第一阶段：先只做模板锚点定位，收集全部可见卡片的 hit（与原逐卡边找边 OCR 的点击顺序无关）。
    var hits: std.ArrayList(detect_mod.HitPoint) = .empty;
    defer hits.deinit(alloc);
    var y_scan: i32 = 160;
    while (hits.items.len < out.len and y_scan + 45 <= 720) {
        const hit = detect.findSupportRef(.{ .x = 1050, .y = y_scan, .w = 165, .h = 720 - y_scan }) orelse break;
        hits.append(alloc, hit) catch break;
        y_scan = hit.y + 110;
    }
    const card_n = hits.items.len;
    if (card_n == 0) return 0;
    const ocr = alloc.alloc(CardOcr, card_n) catch return 0;
    @memset(ocr, .{});
    defer {
        for (ocr) |c| {
            freeOptText(alloc, c.name);
            freeOptText(alloc, c.np);
            freeOptText(alloc, c.lv);
            freeOptText(alloc, c.sk);
            for (c.cells) |mc| freeOptText(alloc, mc);
        }
        alloc.free(ocr);
    }

    // 整屏共享预计算礼装模板与粗/细统计（避免每张卡重复整理解码并重算 22 个礼装统计）。
    var ce_precomp: [support_ce_catalog.len]?CePrecomp = @splat(null);
    buildCePrecomp(ctx, &ce_precomp);
    defer deinitCePrecompArray(ctx.deps.allocator, &ce_precomp);
    const ce_frame = ctx.frame();

    // 第二阶段：整屏可见卡片的姓名/NP/等级/技能一次批 OCR（同宽 ROI 跨卡片成组）。
    var prim_rois: std.ArrayList(vision.Rect) = .empty;
    defer prim_rois.deinit(alloc);
    var prim_map: std.ArrayList(OcrRef) = .empty;
    defer prim_map.deinit(alloc);
    for (hits.items, 0..) |hit, ci| {
        const name_y = hit.y + 62;
        if (name_y + 20 > 720) continue;
        prim_rois.append(alloc, .{ .x = 230, .y = name_y, .w = 520, .h = @min(34, 720 - name_y) }) catch break;
        prim_map.append(alloc, .{ .card = ci, .kind = 0 }) catch break;
        const np_y = hit.y + 99;
        if (np_y + 18 <= 720) {
            prim_rois.append(alloc, .{ .x = 360, .y = np_y, .w = 440, .h = @min(30, 720 - np_y) }) catch break;
            prim_map.append(alloc, .{ .card = ci, .kind = 1 }) catch break;
        }
        const lv_y = @max(@as(i32, 165), hit.y - 34);
        if (lv_y + 18 <= 720) {
            ocr[ci].lv_valid = true;
            prim_rois.append(alloc, .{ .x = 65, .y = lv_y, .w = 145, .h = @min(34, 720 - lv_y) }) catch break;
            prim_map.append(alloc, .{ .card = ci, .kind = 2 }) catch break;
        }
        const sk_y = hit.y + 122;
        if (sk_y + 16 <= 720) {
            ocr[ci].sk_valid = true;
            const sk_h = @min(28, 720 - sk_y);
            prim_rois.append(alloc, .{ .x = 815, .y = sk_y, .w = 195, .h = sk_h }) catch break;
            prim_map.append(alloc, .{ .card = ci, .kind = 3 }) catch break;
        }
    }
    if (prim_map.items.len > 0) {
        const got = alloc.alloc(?[]u8, prim_map.items.len) catch return 0;
        @memset(got, null);
        defer alloc.free(got);
        ocrRoisBatch(ctx, alloc, prim_rois.items[0..got.len], got);
        for (prim_map.items, 0..) |ref, k| {
            switch (ref.kind) {
                0 => ocr[ref.card].name = got[k],
                1 => ocr[ref.card].np = got[k],
                2 => ocr[ref.card].lv = got[k],
                3 => ocr[ref.card].sk = got[k],
                else => {},
            }
        }
    }

    // 第三阶段：主技能文字没直接数出 10/10/10 的卡片，把各自的 3 个数字格再合并成一批。
    var cell_rois: std.ArrayList(vision.Rect) = .empty;
    defer cell_rois.deinit(alloc);
    var cell_map: std.ArrayList(struct { card: usize, slot: usize }) = .empty;
    defer cell_map.deinit(alloc);
    for (hits.items, 0..) |hit, ci| {
        if (!ocr[ci].sk_valid) continue;
        if (countSkillTens(ocr[ci].sk orelse "") != 0) continue;
        const sk_y = hit.y + 122;
        const sk_h = @min(28, 720 - sk_y);
        for (0..3) |si| {
            const sx = 820 + @as(i32, @intCast(si)) * 50;
            cell_rois.append(alloc, .{ .x = sx, .y = sk_y, .w = 50, .h = sk_h }) catch break;
            cell_map.append(alloc, .{ .card = ci, .slot = si }) catch break;
        }
    }
    if (cell_map.items.len > 0) {
        const got = alloc.alloc(?[]u8, cell_map.items.len) catch return 0;
        @memset(got, null);
        defer alloc.free(got);
        ocrRoisBatch(ctx, alloc, cell_rois.items[0..got.len], got);
        for (cell_map.items, 0..) |ref, k| ocr[ref.card].cells[ref.slot] = got[k];
    }

    var count: usize = 0;
    for (hits.items, 0..) |hit, ci| {
        var card = ScannedCard{ .hit = hit, .tab = tab };
        const name_y = hit.y + 62;
        if (name_y + 20 <= 720) {
            const name_txt: []const u8 = ocr[ci].name orelse "";
            const np_txt: []const u8 = ocr[ci].np orelse "";
            ctx.techLogf("debug", "support scan card[{d}] y={d} name=[{s}] np=[{s}]", .{ ci, hit.y, name_txt, np_txt });
            if (resolveRowServant(alloc, lrows, name_txt, np_txt, tab)) |lr| {
                card.collection_no = lr.collection_no;
                card.name = lr.name;
                card.cls_str = lr.class;
            } else {
                const dbg_clean = normalizeName(alloc, name_txt) catch "";
                defer alloc.free(dbg_clean);
                ctx.techLogf("debug", "support scan card[{d}] name unresolved: clean=[{s}] len={d} lrows={d} norms={d}", .{ ci, dbg_clean, dbg_clean.len, lrows.len, tables_mod.getNormalizedServantNames().len });
            }
            card.np_lv = parseNpLv(np_txt);
            if (ocr[ci].lv_valid) card.card_lv = parseCardLv(ocr[ci].lv orelse "");
            if (ocr[ci].sk_valid) {
                card.skills_ten = countSkillTens(ocr[ci].sk orelse "");
                if (card.skills_ten == 0) {
                    var tens: i32 = 0;
                    for (ocr[ci].cells) |mc| {
                        if (mc) |cell| {
                            if (std.mem.indexOf(u8, cell, "10") != null) tens += 1;
                        }
                    }
                    card.skills_ten = tens;
                }
            }
            if (ce_frame) |img| scanCardCraftEssence(img, &ce_precomp, &card);
            card.score = scoreServantCandidate(&card, team, srows, mrows);
        }
        out[count] = card;
        count += 1;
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

fn buildTargetCePrecomp(ctx: *const context.Context, equip_id: []const u8) ?CePrecomp {
    if (equip_id.len == 0) return null;
    const store = ctx.deps.templates orelse return null;
    const row = tables_mod.lookupEquipListById(equip_id) orelse return null;
    const stem = formations_mod.firstImageStem(row.images_raw);
    if (stem.len == 0) return null;
    var path_buf: [96]u8 = undefined;
    const raw_name = std.fmt.bufPrint(&path_buf, "equipfaces_cn/{s}", .{stem}) catch return null;
    const alloc = ctx.deps.allocator;
    var tmpl = loadCeTemplate(alloc, ctx.deps.io, store, row.id, raw_name) orelse return null;
    const coarse = computeCeTemplateStats(&tmpl, 4) orelse {
        vision.deinitTemplate(alloc, &tmpl);
        return null;
    };
    const fine = computeCeTemplateStats(&tmpl, 2);
    return .{
        .spec = .{ .tmpl = "", .name = row.name, .kind = .none },
        .tmpl = tmpl,
        .coarse = coarse,
        .fine = fine,
    };
}

fn scoreCardTargetEquip(
    img: *const vision.RgbaImage,
    entry: *const CePrecomp,
    hit_y: i32,
) f64 {
    if (hit_y + 132 > @as(i32, @intCast(img.height))) return -1;
    const tmpl = &entry.tmpl;
    var coarse_best: f64 = -1;
    var best_fx: i32 = 55;
    var best_fy: i32 = hit_y + 89;
    var dy: i32 = 86;
    while (dy <= 94) : (dy += 2) {
        var fx: i32 = 54;
        while (fx <= 62) : (fx += 2) {
            const s = ceStripeNccWithStats(img, tmpl, &entry.coarse, fx, hit_y + dy, 4);
            if (s > coarse_best) {
                coarse_best = s;
                best_fx = fx;
                best_fy = hit_y + dy;
            }
        }
    }
    if (coarse_best < 0.54) return coarse_best;
    const fine_stats = entry.fine orelse return coarse_best;
    var best_score: f64 = -1;
    var ox: i32 = best_fx - 1;
    while (ox <= best_fx + 1) : (ox += 1) {
        var oy: i32 = best_fy - 1;
        while (oy <= best_fy + 1) : (oy += 1) {
            const fine = ceStripeNccWithStats(img, tmpl, &fine_stats, ox, oy, 2);
            if (fine > best_score) best_score = fine;
        }
    }
    return best_score;
}

const ManualCardMatch = struct {
    found: bool = false,
    servant_match: bool = false,
    equip_match: bool = false,
    hit: detect_mod.HitPoint = .{ .x = 0, .y = 0 },
    name: []const u8 = "",
    collection_no: i32 = 0,
    ce_name: []const u8 = "",
};

/// 头像模板图优先来自 catalog_images.bin（face/<stem>，JPEG，stb 可解码）；
/// 开发态资产包缺失时回退原始 servant_face_cn PNG（发行包不携带该源图目录）。
fn faceTemplateFromPackOrRaw(
    alloc: std.mem.Allocator,
    io: std.Io,
    store: *templates_mod.TemplateStore,
    stem: []const u8,
    raw_name: []const u8,
) ?vision.Template {
    var key_buf: [128]u8 = undefined;
    if (std.fmt.bufPrint(&key_buf, "face/{s}", .{stem})) |key| {
        if (decodeAssetRgba(alloc, io, store.dir, key)) |dec0| {
            var dec = dec0;
            defer dec.deinit();
            if (vision.makeTemplate(alloc, &dec.img, "")) |tmpl| return tmpl else |_| {}
        }
    } else |_| {}
    var img = store.loadImage(raw_name) catch return null;
    defer img.deinit(store.allocator);
    return vision.makeTemplate(alloc, &img, "") catch null;
}

fn faceMatchesInRoi(
    ctx: *const context.Context,
    stem: []const u8,
    raw_name: []const u8,
    card_roi: vision.Rect,
) bool {
    const store = ctx.deps.templates orelse return false;
    const alloc = ctx.deps.allocator;
    var tmpl = faceTemplateFromPackOrRaw(alloc, ctx.deps.io, store, stem, raw_name) orelse return false;
    defer vision.deinitTemplate(alloc, &tmpl);
    return ctx.matchEphemeralTemplate(&tmpl, card_roi) < 0.04;
}

fn cardMatchesServantFace(
    ctx: *const context.Context,
    card_roi: vision.Rect,
    servant_id: i32,
    row_opt: ?*const tables_mod.ServantListRow,
) bool {
    var stem_buf: [64]u8 = undefined;
    if (std.fmt.bufPrint(&stem_buf, "f_{d}", .{servant_id})) |direct_stem| {
        var raw_buf: [96]u8 = undefined;
        if (std.fmt.bufPrint(&raw_buf, "servant_face_cn/{s}", .{direct_stem})) |raw_name| {
            if (faceMatchesInRoi(ctx, direct_stem, raw_name, card_roi)) return true;
        } else |_| {}
    } else |_| {}
    const row = row_opt orelse return false;
    var raw_buf: [96]u8 = undefined;
    var imgs = std.mem.splitScalar(u8, row.images_raw, ',');
    while (imgs.next()) |stem| {
        if (stem.len == 0) continue;
        const raw_name = std.fmt.bufPrint(&raw_buf, "servant_face_cn/{s}", .{stem}) catch continue;
        if (faceMatchesInRoi(ctx, stem, raw_name, card_roi)) return true;
    }
    return false;
}

fn scanVisibleManualMatch(
    ctx: *const context.Context,
    detect: *const detect_mod.Detect,
    lrows: []const tables_mod.ServantListRow,
    servant_id: i32,
    equip_id: []const u8,
    tab: ?SupportTab,
    allow_ocr: bool,
) ManualCardMatch {
    const want_s = servant_id > 0;
    const want_e = equip_id.len > 0;
    if (!want_s and !want_e) return .{};

    const alloc = ctx.deps.allocator;
    const s_row = if (want_s) resolveManualServant(lrows, servant_id) else null;
    var target_ce: ?CePrecomp = if (want_e) buildTargetCePrecomp(ctx, equip_id) else null;
    defer if (target_ce) |*tc| tc.deinit(alloc);
    const frame_opt = ctx.frame();

    var fallback_s = ManualCardMatch{};
    var fallback_e = ManualCardMatch{};
    var y_scan: i32 = 160;
    while (y_scan + 45 <= 720) {
        const hit = detect.findSupportRef(.{ .x = 1050, .y = y_scan, .w = 165, .h = 720 - y_scan }) orelse break;
        const roi_y = @max(@as(i32, 140), hit.y - 45);
        const card_roi = vision.Rect{ .x = 40, .y = roi_y, .w = 220, .h = @min(195, 720 - roi_y) };

        var s_ok = false;
        if (want_s) {
            s_ok = cardMatchesServantFace(ctx, card_roi, servant_id, s_row);
            ctx.techLogf("debug", "support manual y={d} face={} want={d} row={}", .{ hit.y, s_ok, servant_id, s_row != null });
            if (!s_ok and allow_ocr and s_row != null) {
                // 助战列表卡片行：“从者 + 名”在上，“宝具 + 名”在下；ROI 需完整包含整行文字（过窄会
                // 切到字形导致 OCR 认成宝具行/乱码），按实机 200px 行距校准偏移。
                const name_y = hit.y + 25;
                if (name_y + 24 <= 720) {
                    var pair: [2]vision.Rect = undefined;
                    pair[0] = .{ .x = 230, .y = name_y, .w = 520, .h = @min(52, 720 - name_y) };
                    var pair_n: usize = 1;
                    const np_y = hit.y + 72;
                    if (np_y + 24 <= 720) {
                        pair[1] = .{ .x = 230, .y = np_y, .w = 520, .h = @min(52, 720 - np_y) };
                        pair_n = 2;
                    }
                    var pair_got: [2]?[]u8 = .{ null, null };
                    ocrRoisBatch(ctx, alloc, pair[0..pair_n], pair_got[0..pair_n]);
                    defer {
                        for (pair_got[0..pair_n]) |mt| freeOptText(alloc, mt);
                    }
                    const txt: []const u8 = pair_got[0] orelse "";
                    const np_txt: []const u8 = if (pair_n == 2) (pair_got[1] orelse "") else "";
                    const row_got = resolveRowServant(alloc, lrows, txt, np_txt, tab);
                    ctx.techLogf("debug", "support manual ocr y={d} txt=[{s}] np=[{s}] row={d}", .{ hit.y, txt, np_txt, if (row_got) |rr| rr.collection_no else 0 });
                    if (row_got) |hit_row| {
                        if (hit_row.collection_no == s_row.?.collection_no) s_ok = true;
                    }
                }
            }
        }

        var e_ok = false;
        if (want_e and frame_opt != null) {
            if (target_ce) |*tc| {
                e_ok = scoreCardTargetEquip(frame_opt.?, tc, hit.y) >= 0.68;
            }
        }

        const cand = ManualCardMatch{
            .found = true,
            .servant_match = s_ok,
            .equip_match = e_ok,
            .hit = hit,
            .name = if (s_ok and s_row != null) s_row.?.name else "",
            .collection_no = if (s_ok and s_row != null) s_row.?.collection_no else 0,
            .ce_name = if (e_ok) (if (target_ce) |tc| tc.spec.name else "") else "",
        };

        if (want_s and want_e) {
            if (s_ok and e_ok) return cand;
            if (s_ok and !fallback_s.found) fallback_s = cand;
            if (e_ok and !fallback_e.found) fallback_e = cand;
        } else if (want_s and s_ok) {
            return cand;
        } else if (want_e and e_ok) {
            return cand;
        }

        y_scan = hit.y + 110;
    }

    if (fallback_s.found) return fallback_s;
    if (fallback_e.found) return fallback_e;
    return .{};
}

const TabPlan = struct {
    tabs: [4]SupportTab,
    count: usize,
};

fn preferredTabsForManual(
    lrows: []const tables_mod.ServantListRow,
    servant_id: i32,
    current: ?SupportTab,
) TabPlan {
    var tabs: [4]SupportTab = @splat(.all);
    var count: usize = 0;
    if (servant_id > 0) {
        if (resolveManualServant(lrows, servant_id)) |row| {
            pushTabUnique(&tabs, &count, classTabForStr(row.class));
        }
        pushTabUnique(&tabs, &count, .all);
        if (current) |cur| pushTabUnique(&tabs, &count, cur);
        pushTabUnique(&tabs, &count, .mix);
    } else {
        if (current) |cur| pushTabUnique(&tabs, &count, cur);
        pushTabUnique(&tabs, &count, .caster);
        pushTabUnique(&tabs, &count, .assassin);
        pushTabUnique(&tabs, &count, .all);
    }
    return .{ .tabs = tabs, .count = count };
}

/// 单帧只读助战定位（供 TS _shared/quest_prep.ts 调用；零点击、零滑动）。
/// args: { template?, servant_id?, equip_id?, force_npc?, reuse_frame? }
pub fn locateVisibleQuery(
    ctx: *context.Context,
    template: []const u8,
    servant_id: i32,
    equip_id: []const u8,
    force_npc: bool,
    reuse_frame: bool,
    out: *std.ArrayList(u8),
) bool {
    const alloc = ctx.deps.allocator;
    if (!reuse_frame) {
        _ = ctx.refresh() catch {
            out.appendSlice(alloc, "{\"found\":false,\"kind\":\"none\",\"has_ref\":false,\"error\":\"refresh_failed\"}") catch return false;
            return true;
        };
    }
    if (ctx.frame() == null) {
        out.appendSlice(alloc, "{\"found\":false,\"kind\":\"none\",\"has_ref\":false,\"error\":\"no_frame\"}") catch return false;
        return true;
    }
    var detect = detect_mod.Detect.init(ctx);
    defer detect.deinit();

    const lrows = tables_mod.getServantList();
    const srows = tables_mod.getServantData();
    const mrows = tables_mod.getServantMeta();
    const cur_tab = activeSupportTab(ctx);
    const has_manual = servant_id > 0 or equip_id.len > 0;
    const plan = if (has_manual)
        preferredTabsForManual(lrows, servant_id, cur_tab)
    else
        preferredTabsForTeam(team_mod.cache(ctx).need, cur_tab, team_mod.cache(ctx).enemy_class);
    const has_ref = detect.findSupportRef(.{ .x = 1050, .y = 160, .w = 165, .h = 560 }) != null;

    var found = false;
    var kind: []const u8 = "none";
    var servant_match = false;
    var equip_match = false;
    var score: i32 = 0;
    var cx: i32 = 0;
    var cy: i32 = 0;
    var cw: i32 = 220;
    var ch: i32 = 100;
    var hit_name: []const u8 = "support/ref";
    var card_name: []const u8 = "";
    var collection_no: i32 = 0;
    var np_lv: i32 = 0;
    var card_lv: i32 = 0;
    var skills_ten: i32 = 0;
    var ce_name: []const u8 = "";
    var ce_mlb = false;

    if (force_npc) {
        if (detect.find("support/npc", .{ .x = 40, .y = 160, .w = 1200, .h = 560 }, 0.08)) |p| {
            found = true;
            kind = "npc";
            cx = p.x;
            cy = p.y;
            hit_name = "support/npc";
            team_mod.cache(ctx).forced_npc = true;
        } else if (findGuestNpcCard(ctx)) |card_rect| {
            const c = card_rect.center();
            found = true;
            kind = "guest_npc";
            cx = c.x;
            cy = c.y;
            cw = card_rect.w;
            ch = card_rect.h;
            hit_name = "support/guest_npc";
            team_mod.cache(ctx).forced_npc = true;
        }
    }
    if (!found and template.len > 0) {
        if (detect.findFriend(template)) |p| {
            found = true;
            kind = "template";
            cx = p.x;
            cy = p.y;
            hit_name = template;
        }
    }
    if (!found and has_manual) {
        const mm = scanVisibleManualMatch(ctx, &detect, lrows, servant_id, equip_id, cur_tab, has_ref);
        if (mm.found) {
            found = true;
            servant_match = mm.servant_match;
            equip_match = mm.equip_match;
            kind = if (mm.servant_match and mm.equip_match)
                "servant_equip"
            else if (mm.servant_match)
                "servant_id"
            else
                "equip_id";
            cx = std.math.clamp(mm.hit.x - 520, 220, 880);
            cy = mm.hit.y;
            card_name = mm.name;
            collection_no = mm.collection_no;
            ce_name = mm.ce_name;
            hit_name = if (mm.servant_match and mm.equip_match)
                "support/servant_equip"
            else if (mm.servant_match)
                "support/servant_id"
            else
                "support/equip_id";
        }
    }
    if (!found and !has_ref and !has_manual) {
        if (detect.find("support/npc", .{ .x = 40, .y = 160, .w = 1200, .h = 560 }, 0.08)) |p| {
            found = true;
            kind = "npc";
            cx = p.x;
            cy = p.y;
            hit_name = "support/npc";
            team_mod.cache(ctx).forced_npc = true;
        } else if (findGuestNpcCard(ctx)) |card_rect| {
            const c = card_rect.center();
            found = true;
            kind = "guest_npc";
            cx = c.x;
            cy = c.y;
            cw = card_rect.w;
            ch = card_rect.h;
            hit_name = "support/guest_npc";
            team_mod.cache(ctx).forced_npc = true;
        }
    }
    if (!found and has_ref and !has_manual) {
        var cards: [4]ScannedCard = undefined;
        const n = scanVisibleSupportCards(ctx, &detect, lrows, srows, mrows, team_mod.cache(ctx), &cards);
        var best: ?ScannedCard = null;
        for (cards[0..n]) |c| {
            if (best == null or c.score > best.?.score) best = c;
        }
        if (best) |b| {
            found = true;
            kind = "card";
            score = b.score;
            cx = std.math.clamp(b.hit.x - 520, 220, 880);
            cy = b.hit.y;
            card_name = b.name;
            collection_no = b.collection_no;
            np_lv = b.np_lv;
            card_lv = b.card_lv;
            skills_ten = b.skills_ten;
            ce_name = b.ce_name;
            ce_mlb = b.ce_mlb;
            team_mod.cache(ctx).support_np_lv = @intCast(std.math.clamp(b.np_lv, 1, 5));
            team_mod.cache(ctx).support_skills_ten = @intCast(std.math.clamp(b.skills_ten, 0, 3));
        } else if (detect.findSupportRef(.{ .x = 1050, .y = 160, .w = 165, .h = 560 })) |p| {
            found = true;
            kind = "ref";
            cx = std.math.clamp(p.x - 520, 220, 880);
            cy = p.y;
        }
    }

    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    w.print(
        "{{\"found\":{},\"kind\":\"{s}\",\"servant_match\":{},\"equip_match\":{},\"has_ref\":{},\"score\":{d},\"collection_no\":{d},\"np_lv\":{d},\"card_lv\":{d},\"skills_ten\":{d},\"ce_mlb\":{},\"name\":\"",
        .{ found, kind, servant_match, equip_match, has_ref, score, collection_no, np_lv, card_lv, skills_ten, ce_mlb },
    ) catch return false;
    @import("neo_fgo").api.writeJsonStringContent(w, card_name) catch return false;
    w.writeAll("\",\"ce_name\":\"") catch return false;
    @import("neo_fgo").api.writeJsonStringContent(w, ce_name) catch return false;
    w.print("\",\"center\":{{\"x\":{d},\"y\":{d}}},\"active_tab\":", .{ cx, cy }) catch return false;
    if (cur_tab) |ct| {
        w.print("{d}", .{@backingInt(ct)}) catch return false;
    } else {
        w.writeAll("null") catch return false;
    }
    w.writeAll(",\"preferred_tabs\":[") catch return false;
    for (plan.tabs[0..plan.count], 0..) |t, ti| {
        if (ti > 0) w.writeByte(',') catch return false;
        w.print("{d}", .{@backingInt(t)}) catch return false;
    }
    w.writeByte(']') catch return false;
    if (found) {
        if (ctx.registerFlowHit(hit_name, 0.0, cx, cy, cw, ch)) |hit_id| {
            w.print(",\"hitId\":{d}", .{hit_id}) catch return false;
        }
    }
    w.writeByte('}') catch return false;
    const json = aw.toOwnedSlice() catch return false;
    defer alloc.free(json);
    out.appendSlice(alloc, json) catch return false;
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

fn chooseManualTarget(
    ctx: *context.Context,
    detect: *const detect_mod.Detect,
    servant_id: i32,
    equip_id: []const u8,
    lrows: []const tables_mod.ServantListRow,
) bool {
    const want_s = servant_id > 0;
    const want_e = equip_id.len > 0;
    if (!want_s and !want_e) return false;

    const cur_tab = activeSupportTab(ctx);
    const plan = preferredTabsForManual(lrows, servant_id, cur_tab);
    var best_fallback_tab: ?SupportTab = null;
    var best_fallback_is_s = false;

    for (plan.tabs[0..plan.count], 0..) |tab, ti| {
        if (ti > 0 or cur_tab != tab) switchTab(ctx, tab);
        var swipes: usize = 0;
        while (swipes <= 3 and !ctx.isCancelled()) : (swipes += 1) {
            _ = ctx.refresh() catch break;
            const mm = scanVisibleManualMatch(ctx, detect, lrows, servant_id, equip_id, tab, true);
            if (mm.found) {
                if ((want_s and want_e and mm.servant_match and mm.equip_match) or
                    (want_s and !want_e and mm.servant_match) or
                    (!want_s and want_e and mm.equip_match))
                {
                    ctx.techLogf("info", "助战命中指定目标「{s}」/礼装「{s}」", .{ mm.name, mm.ce_name });
                    return tapSupportCardHit(ctx, mm.hit);
                }
                if (mm.servant_match and !best_fallback_is_s) {
                    best_fallback_is_s = true;
                    best_fallback_tab = tab;
                } else if (!best_fallback_is_s and best_fallback_tab == null) {
                    best_fallback_tab = tab;
                }
            }
            if (swipes >= 3) break;
            ctx.swipe(0.5, 0.78, 0.5, 0.28, 300) catch break;
            _ = ctx.sleepMs(280);
        }
    }

    if (want_s and want_e) {
        if (best_fallback_tab) |ft| {
            ctx.techLogf("warn", "未同时命中指定助战从者 {d} 与礼装 {s}，回退单条件匹配", .{ servant_id, equip_id });
            if (activeSupportTab(ctx) != ft) switchTab(ctx, ft);
            _ = ctx.refresh() catch return false;
            const mm = scanVisibleManualMatch(ctx, detect, lrows, servant_id, equip_id, ft, true);
            if (mm.found) return tapSupportCardHit(ctx, mm.hit);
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

fn preferredTabsForTeam(need: team_mod.TeamNeed, current: ?SupportTab, enemy_cls: i32) TabPlan {
    var tabs: [4]SupportTab = @splat(.all);
    var count: usize = 0;
    // 优先核心需求职阶栏；不要让上场残留栏位（如 EX / ALL）抢占首位并提前截胡低配卡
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
    if (current) |cur| pushTabUnique(&tabs, &count, cur);
    return .{ .tabs = tabs, .count = count };
}

fn peekFormationOnce(
    ctx: *context.Context,
    detect: *detect_mod.Detect,
    tentative: ScannedCard,
    srows: []const tables_mod.ServantRow,
    mrows: []const tables_mod.ServantMetaRow,
) enum { settled_on_formation, back_to_support } {
    ctx.techLog("info", "首次未知编队，先预览队伍构成以匹配最佳助战");
    _ = tapSupportCardHit(ctx, tentative.hit);
    const wait_start = suptNowMs(ctx);
    while (!ctx.isCancelled()) {
        _ = ctx.refresh() catch {};
        if (detect.isBattleFormation()) break;
        // 中断关卡的「是否确认？」对话框会挡住助战页：模板确认后点其「是」中心继续退出。
        if (il_mod.findQuestAbortConfirm(ctx)) |yes| {
            keys.tapCenter(ctx, .{ .x = yes.x, .y = yes.y, .w = 1, .h = 1 });
            _ = ctx.sleepMs(500);
            continue;
        }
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
        const re_score = scoreServantCandidate(&tentative, team_mod.cache(ctx), srows, mrows);
        const re_thresh: i32 = if (team_mod.cache(ctx).need == .dps or team_mod.cache(ctx).need == .auto) 150 else 138;
        if (re_score >= re_thresh) {
            team_mod.cache(ctx).support_np_lv = @intCast(std.math.clamp(tentative.np_lv, 1, 5));
            team_mod.cache(ctx).support_skills_ten = @intCast(std.math.clamp(tentative.skills_ten, 0, 3));
            ctx.techLogf("info", "预选助战「{s}」(分={d})已契合当前编队（{s}），直接出击", .{ tentative.name, re_score, needLabel(team_mod.cache(ctx).need) });
            return .settled_on_formation;
        }
        ctx.techLogf("info", "当前编队推荐「{s}」，预选「{s}」(分={d})非最优，返回重选助战", .{ needLabel(team_mod.cache(ctx).need), tentative.name, re_score });
    } else {
        ctx.techLogf("info", "当前编队推荐「{s}」，返回助战列表精准择优", .{needLabel(team_mod.cache(ctx).need)});
    }

    const b = il_mod.findBack(ctx);
    if (b.found) {
        const n = vision.toNormalized(b.x, b.y);
        ctx.tap(n.x, n.y) catch return .settled_on_formation;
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
fn findGuestNpcCard(ctx: *const context.Context) ?vision.Rect {
    const slots = [_]vision.Rect{
        .{ .x = 220, .y = 195, .w = 250, .h = 75 },
        .{ .x = 220, .y = 390, .w = 250, .h = 75 },
    };
    for (slots) |r| {
        const txt = ctx.ocrText(r) catch "";
        defer if (txt.len > 0) ctx.deps.allocator.free(txt);
        if (std.mem.indexOf(u8, txt, "客将") != null) {
            return .{ .x = 300, .y = r.y + 45, .w = 500, .h = 90 };
        }
    }
    return null;
}

pub fn choose(ctx: *context.Context, detect: *detect_mod.Detect, cfg: *const Config, timeout_ms: i64) bool {
    const start = suptNowMs(ctx);
    const lrows = tables_mod.getServantList();
    const srows = tables_mod.getServantData();
    const mrows = tables_mod.getServantMeta();

    var peeked = false;
    var refreshes: u32 = 0;
    var empty_waits: u32 = 0;
    team_mod.cache(ctx).forced_npc = false;
    team_mod.cache(ctx).support_np_lv = 0;
    team_mod.cache(ctx).support_skills_ten = 0;

    while (!ctx.isCancelled()) {
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(110);
            continue;
        };
        if (detect.isBattleFormation()) {
            if (cfg.template.len == 0 and cfg.servant_id == 0 and cfg.equip_id.len == 0) cacheFormation(ctx, detect);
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
            // 0) 规则要求强制剧情固定 NPC/客将从者：优先直接定位该类条目
            if (cfg.force_npc) {
                if (detect.find("support/npc", .{ .x = 40, .y = 160, .w = 1200, .h = 560 }, 0.08)) |p| {
                    ctx.log("info", "规则要求NPC助战：检测到剧情固定 NPC，直接点击");
                    team_mod.cache(ctx).forced_npc = true;
                    return tapHit(ctx, p);
                }
                if (findGuestNpcCard(ctx)) |card_rect| {
                    ctx.log("info", "规则要求NPC助战：检测到剧情固定「客将从者」，直接点击");
                    team_mod.cache(ctx).forced_npc = true;
                    keys.tapCenter(ctx, card_rect);
                    return true;
                }
                ctx.log("warn", "规则要求NPC助战但未定位到固定条目，回落普通助战选择");
            }
            // 1) 指定模板名 / 指定从者 ID
            if (cfg.template.len > 0) {
                if (detect.findFriend(cfg.template)) |p| return tapHit(ctx, p);
                ctx.techLogf("warn", "助战列表未见模板 {s}，继续查找", .{cfg.template});
            }
            if (cfg.servant_id > 0 or cfg.equip_id.len > 0) {
                if (chooseManualTarget(ctx, detect, cfg.servant_id, cfg.equip_id, lrows)) return true;
                ctx.techLogf("warn", "未找到指定助战从者 {d} / 礼装 {s}，尝试回落助战列表", .{ cfg.servant_id, cfg.equip_id });
            }

            // 2) 纯剧情固定 NPC（「NPC」徽标 / 「客将从者」且无玩家助战条目）直接点击
            const has_ref = detect.findSupportRef(.{ .x = 1050, .y = 160, .w = 165, .h = 560 }) != null;
            if (!has_ref) {
                if (detect.find("support/npc", .{ .x = 40, .y = 160, .w = 1200, .h = 560 }, 0.08)) |p| {
                    ctx.log("info", "检测到剧情固定 NPC 助战，直接点击");
                    team_mod.cache(ctx).forced_npc = true;
                    return tapHit(ctx, p);
                }
                if (findGuestNpcCard(ctx)) |card_rect| {
                    ctx.log("info", "检测到剧情固定「客将从者」助战，直接点击");
                    team_mod.cache(ctx).forced_npc = true;
                    keys.tapCenter(ctx, card_rect);
                    return true;
                }
                if (empty_waits < 14 and !detect.isNoFriend()) {
                    empty_waits += 1;
                    if (empty_waits == 1) {
                        ctx.log("debug", "助战列表加载中，等待条目显示");
                    }
                    _ = ctx.sleepMs(220);
                    continue;
                }
            } else {
                empty_waits = 0;
            }

            // 3) 首次尚未缓存编队画像时，先短停编队确认页读取己方阵容再择优
            if (!team_mod.cache(ctx).valid and !peeked and has_ref and cfg.servant_id == 0 and cfg.equip_id.len == 0 and cfg.template.len == 0) {
                peeked = true;
                var peek_cards: [4]ScannedCard = undefined;
                const pc = scanVisibleSupportCards(ctx, detect, lrows, srows, mrows, team_mod.cache(ctx), &peek_cards);
                if (pc > 0) {
                    if (peekFormationOnce(ctx, detect, peek_cards[0], srows, mrows) == .settled_on_formation) {
                        return true;
                    }
                    _ = ctx.refresh() catch return false;
                }
            }

            // 4) 依据编队需求画像分职阶栏扫描择优
            if (team_mod.cache(ctx).enemy_class < 0) {
                if (detect.getQuestEnemyClass()) |ec| team_mod.cache(ctx).enemy_class = ec;
            }
            const cur_tab = activeSupportTab(ctx);
            const plan = preferredTabsForTeam(team_mod.cache(ctx).need, cur_tab, team_mod.cache(ctx).enemy_class);

            const early_thresh: i32 = if (team_mod.cache(ctx).need == .dps or team_mod.cache(ctx).need == .auto) 172 else 155;
            var best: ?ScannedCard = null;
            for (plan.tabs[0..plan.count], 0..) |tab, ti| {
                if (ctx.isCancelled()) return false;
                switchTab(ctx, tab);
                const max_swipes: usize = if (ti == 0 or ti == 1) 1 else 0;
                var sw: usize = 0;
                while (sw <= max_swipes and !ctx.isCancelled()) : (sw += 1) {
                    var cards: [4]ScannedCard = undefined;
                    const n = scanVisibleSupportCards(ctx, detect, lrows, srows, mrows, team_mod.cache(ctx), &cards);
                    for (cards[0..n]) |c| {
                        if (best == null or c.score > best.?.score) best = c;
                    }
                    if (best) |b| {
                        if (b.score >= early_thresh) {
                            team_mod.cache(ctx).support_np_lv = @intCast(std.math.clamp(b.np_lv, 1, 5));
                            team_mod.cache(ctx).support_skills_ten = @intCast(std.math.clamp(b.skills_ten, 0, 3));
                            ctx.techLogf("info", "智能助战选人：需求={s} 命中「{s}」(宝{d}/Lv{d}/310:{d}/{s}{s}, 分={d})", .{
                                needLabel(team_mod.cache(ctx).need), b.name, b.np_lv, b.card_lv, b.skills_ten,
                                if (b.ce_name.len > 0) b.ce_name else "未录礼装",
                                if (b.ce_mlb) "[满破]" else "",
                                b.score,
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
                                if (scanVisibleSupportCards(ctx, detect, lrows, srows, mrows, team_mod.cache(ctx), &chk) > 0 and
                                    chk[0].collection_no == prev_no) break;
                            }
                        }
                    } else break;
                }
            }

            if (best) |b| {
                // 切 tab 或翻页后绝不能直接点击旧坐标 b.hit：回到对应 tab 重扫当前帧并按 collection_no 核验命中。
                if (b.tab) |bt| {
                    if (activeSupportTab(ctx) != bt) switchTab(ctx, bt);
                }
                var live_cards: [4]ScannedCard = undefined;
                const ln = scanVisibleSupportCards(ctx, detect, lrows, srows, mrows, team_mod.cache(ctx), &live_cards);
                var live_pick: ?ScannedCard = null;
                for (live_cards[0..ln]) |c| {
                    if (b.collection_no != 0 and c.collection_no == b.collection_no) {
                        live_pick = c;
                        break;
                    }
                    if (live_pick == null or c.score > live_pick.?.score) live_pick = c;
                }
                if (live_pick) |tp| {
                    team_mod.cache(ctx).support_np_lv = @intCast(std.math.clamp(tp.np_lv, 1, 5));
                    team_mod.cache(ctx).support_skills_ten = @intCast(std.math.clamp(tp.skills_ten, 0, 3));
                    ctx.techLogf("info", "智能助战选人：需求={s} 择优「{s}」(宝{d}/Lv{d}/310:{d}/{s}{s}, 分={d})", .{
                        needLabel(team_mod.cache(ctx).need), tp.name, tp.np_lv, tp.card_lv, tp.skills_ten,
                        if (tp.ce_name.len > 0) tp.ce_name else "未录礼装",
                        if (tp.ce_mlb) "[满破]" else "",
                        tp.score,
                    });
                    return tapSupportCardHit(ctx, tp.hit);
                }
                ctx.log("warn", "助战候选重扫未在当前可见页命中，跳过旧坐标（fail-closed）");
            }

            if (detect.findSupportRef(.{ .x = 1050, .y = 160, .w = 165, .h = 560 })) |p| {
                return tapSupportCardHit(ctx, p);
            }
            const flag_roi = vision.Rect{ .x = 1080, .y = 160, .w = 140, .h = 560 };
            if (detect.find("support/npc", flag_roi, 0.1)) |p| {
                team_mod.cache(ctx).forced_npc = true;
                const n = vision.toNormalized(p.x - 520, p.y);
                ctx.tap(n.x, n.y) catch {};
                return true;
            }
            if (findGuestNpcCard(ctx)) |card_rect| {
                ctx.log("info", "检测到剧情固定「客将从者」助战，直接点击");
                team_mod.cache(ctx).forced_npc = true;
                keys.tapCenter(ctx, card_rect);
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

    fn asDevice(self: *FakeDevice) @import("neo_fgo").device.Device {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: @import("neo_fgo").device.VTable = .{
        .screenshot = shotFn,
        .tap = tapFn,
        .swipe = noopSwipe,
        .key = noopKey,
        .text = noopText,
        .launch_app = noopApp,
        .stop_app = noopApp,
    };

    fn shotFn(ptr: *anyopaque, alloc: std.mem.Allocator) @import("neo_fgo").device.CallError!vision.RgbaImage {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        return .{
            .width = vision.standard_width,
            .height = vision.standard_height,
            .pix = try alloc.dupe(u8, self.frame_pix),
        };
    }

    fn tapFn(ptr: *anyopaque, x: f64, y: f64) @import("neo_fgo").device.CallError!void {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        try self.taps.append(self.alloc, .{
            @intFromFloat(x * @as(f64, @floatFromInt(vision.standard_width))),
            @intFromFloat(y * @as(f64, @floatFromInt(vision.standard_height))),
        });
    }

    fn noopSwipe(_: *anyopaque, _: f64, _: f64, _: f64, _: f64, _: i32) @import("neo_fgo").device.CallError!void {}
    fn noopKey(_: *anyopaque, _: i32) @import("neo_fgo").device.CallError!void {}
    fn noopText(_: *anyopaque, _: []const u8) @import("neo_fgo").device.CallError!void {}
    fn noopApp(_: *anyopaque, _: []const u8) @import("neo_fgo").device.CallError!void {}
};

test "choose 定向从者头像命中并点中心" {
    const alloc = std.testing.allocator;
    var store = @import("neo_fgo").templates.TemplateStore.init(alloc, std.testing.io, "games/fgo/templates");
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
        fn call(a: std.mem.Allocator, s: *@import("neo_fgo").templates.TemplateStore, frame: *vision.RgbaImage, name: []const u8, atx: i32, aty: i32) !void {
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
    paste.call(alloc, &store, &frame, "servant_face_cn/f_1000010", 300, 300) catch |err| {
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
    var face = try store.loadImage("servant_face_cn/f_1000010");
    defer face.deinit(alloc);
    const want_x: i32 = 300 + @as(i32, @intCast(face.width / 2));
    const want_y: i32 = 300 + @as(i32, @intCast(face.height / 2));
    try std.testing.expect(@abs(fake.taps.items[0][0] - want_x) <= 3);
    try std.testing.expect(@abs(fake.taps.items[0][1] - want_y) <= 3);
}

test "parseConfig 解析与默认值" {
    const alloc = std.testing.allocator;
    var cfg = try parseConfig(alloc, "{\"servant_id\":1000100,\"template\":\"servant_face_cn/f_1000100\",\"max_refresh\":2}");
    defer cfg.deinit(alloc);
    try std.testing.expectEqual(@as(i32, 1000100), cfg.servant_id);
    try std.testing.expectEqualStrings("servant_face_cn/f_1000100", cfg.template);
    try std.testing.expectEqual(@as(u32, 2), cfg.max_refresh);
    var empty = try parseConfig(alloc, "  ");
    defer empty.deinit(alloc);
    try std.testing.expectEqual(@as(i32, 0), empty.servant_id);
    try std.testing.expectEqual(@as(u32, 5), empty.max_refresh);
}
