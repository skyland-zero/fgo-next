//! 结构化战斗元数据生成器（M1 数据层）。
//!
//! 数据来源（只读，只提取数据不拷贝代码）：
//!   - MaaFgo agent/battle_editor/data/catalog.json（AGPL-3.0）
//!   - MaaFgo agent/custom/mystic_code_data.json（AGPL-3.0）
//!
//! 产出（UTF-8 TSV，首行表头）：
//!   - games/fgo/tables/battlemeta.tsv   每行一个从者（按 collectionNo 升序）
//!   - games/fgo/tables/mysticcode.tsv   每行一个御主礼装（按 id 升序，28 套）
//!
//! 用法：zig build gen-battlemeta

const std = @import("std");
const tc = @import("tool_common.zig");

const catalog_path_default = "D:\\Coding\\fgo-refs\\MaaFgo\\agent\\battle_editor\\data\\catalog.json";
const mc_data_path_default = "D:\\Coding\\fgo-refs\\MaaFgo\\agent\\custom\\mystic_code_data.json";
const servant_list_path = "games/fgo/tables/servantlist.tsv";
const out_battlemeta = "games/fgo/tables/battlemeta.tsv";
const out_mysticcode = "games/fgo/tables/mysticcode.tsv";

const BITS = struct {
    const atk_up: u32 = 1 << 0;
    const card_up: u32 = 1 << 1;
    const np_dmg: u32 = 1 << 2;
    const crit_up: u32 = 1 << 3;
    const np_charge: u32 = 1 << 4;
    const np_gain: u32 = 1 << 5;
    const star: u32 = 1 << 6;
    const survive: u32 = 1 << 7;
    const heal: u32 = 1 << 8;
    const control: u32 = 1 << 9;
    const team_ally: u32 = 1 << 10;
    const short_1t: u32 = 1 << 11;
    const pierce_invincible: u32 = 1 << 12;
    const ignore_defence: u32 = 1 << 13;
    const cleanse: u32 = 1 << 14;
    const enemy_charge_down: u32 = 1 << 15;
    const debuff: u32 = 1 << 16;
    const sure_hit: u32 = 1 << 17;
    const enemy_buff_remove: u32 = 1 << 18;
    const guts: u32 = 1 << 19;
    const anti_purge: u32 = 1 << 20;
    const taunt: u32 = 1 << 21;
    const special_mod: u32 = 1 << 22;
    const dmg_plus: u32 = 1 << 23;
    const hits_up: u32 = 1 << 24;
    const guts_remove: u32 = 1 << 25;
    const invincible: u32 = 1 << 26;
};

const NP_DAMAGE: u32 = 1;
const NP_ALLY_BUFF: u32 = 2;
const NP_ENEMY_DEBUFF: u32 = 4;

const skill_header = [_][]const u8{
    "id",           "atk",
    "np_type",      "np_color",
    "np_mult1",     "np_mult5",
    "np_flags",     "s1_tags",
    "s1_charge",    "s1_cd",
    "s1_target",    "s1_opt_count",
    "s1_opt_kinds", "s1_turns",
    "s1_min_np",    "s2_tags",
    "s2_charge",    "s2_cd",
    "s2_target",    "s2_opt_count",
    "s2_opt_kinds", "s2_turns",
    "s2_min_np",    "s3_tags",
    "s3_charge",    "s3_cd",
    "s3_target",    "s3_opt_count",
    "s3_opt_kinds", "s3_turns",
    "s3_min_np",
};

const mc_header = [_][]const u8{
    "id",        "name",      "order_change", "male_icon", "female_icon",
    "s1_tags",   "s1_charge", "s1_cd",        "s1_target", "s2_tags",
    "s2_charge", "s2_cd",     "s2_target",    "s3_tags",   "s3_charge",
    "s3_cd",     "s3_target",
};

const team_targets = [_][]const u8{ "ptAll", "ptOne", "ptOther", "party", "ptOneOther" };
const ally_targets = [_][]const u8{ "self", "ptAll", "ptOne", "ptOther", "party", "ptOneOther", "ptFull" };

const excl_std = [_][]const u8{ "，", "。", "＆", "＋", "\n" };
const excl_noamp = [_][]const u8{ "。", "＆", "＋", "\n" };
const excl_noamp2 = [_][]const u8{ "。", "＋", "\n" };
const excl_noamp3 = [_][]const u8{ "，", "。", "＋", "\n" };

fn strOf(alloc: std.mem.Allocator, v: ?tc.Value) ![]const u8 {
    const x = v orelse return "";
    return switch (x) {
        .null => "",
        .string => |s| s,
        .integer => |i| std.fmt.allocPrint(alloc, "{d}", .{i}),
        .float => |f| blk: {
            if (std.math.isFinite(f) and @floor(f) == f and f >= -9.0e15 and f <= 9.0e15) {
                break :blk std.fmt.allocPrint(alloc, "{d}", .{@as(i64, @intFromFloat(f))});
            }
            break :blk std.fmt.allocPrint(alloc, "{d}", .{f});
        },
        .number_string => |s| s,
        .bool => |b| if (b) "true" else "false",
        else => "",
    };
}

fn fieldStrOf(alloc: std.mem.Allocator, obj: ?tc.Value, key: []const u8) ![]const u8 {
    const o = obj orelse return "";
    const v = tc.field(o, key) orelse return "";
    return strOf(alloc, v);
}

fn numString(alloc: std.mem.Allocator, f: f64) ![]const u8 {
    if (std.math.isFinite(f) and @floor(f) == f and f >= -9.0e15 and f <= 9.0e15) {
        return std.fmt.allocPrint(alloc, "{d}", .{@as(i64, @intFromFloat(f))});
    }
    return std.fmt.allocPrint(alloc, "{d}", .{f});
}

fn cleanField(alloc: std.mem.Allocator, raw: []const u8) ![]const u8 {
    return tc.trimCell(alloc, raw);
}

fn inList(s: []const u8, list: []const []const u8) bool {
    for (list) |x| {
        if (std.mem.eql(u8, s, x)) return true;
    }
    return false;
}

fn containsAny(s: []const u8, list: []const []const u8) bool {
    for (list) |x| {
        if (x.len > 0 and std.mem.indexOf(u8, s, x) != null) return true;
    }
    return false;
}

fn startsWithAny(s: []const u8, list: []const []const u8) bool {
    for (list) |x| {
        if (std.mem.startsWith(u8, s, x)) return true;
    }
    return false;
}

fn endsWithAny(s: []const u8, list: []const []const u8) bool {
    for (list) |x| {
        if (std.mem.endsWith(u8, s, x)) return true;
    }
    return false;
}

fn asciiLower(alloc: std.mem.Allocator, s: []const u8) ![]u8 {
    const out = try alloc.dupe(u8, s);
    for (out) |*c| {
        if (c.* >= 'A' and c.* <= 'Z') c.* = c.* + 32;
    }
    return out;
}

fn containsAsciiCI(s: []const u8, needle_lower: []const u8) bool {
    if (needle_lower.len == 0) return true;
    if (s.len < needle_lower.len) return false;
    var i: usize = 0;
    while (i + needle_lower.len <= s.len) : (i += 1) {
        var ok = true;
        for (needle_lower, 0..) |c, j| {
            var sc = s[i + j];
            if (sc >= 'A' and sc <= 'Z') sc += 32;
            if (sc != c) {
                ok = false;
                break;
            }
        }
        if (ok) return true;
    }
    return false;
}

fn cpLenAt(s: []const u8, idx: usize) usize {
    const b = s[idx];
    if (b < 0x80) return 1;
    if (b < 0xE0) return 2;
    if (b < 0xF0) return 3;
    return 4;
}

fn excludedAt(s: []const u8, idx: usize, excl: []const []const u8) bool {
    for (excl) |e| {
        if (e.len > 0 and std.mem.startsWith(u8, s[idx..], e)) return true;
    }
    return false;
}

fn suffixAt(s: []const u8, idx: usize, suffixes: []const []const u8) ?usize {
    for (suffixes) |x| {
        if (x.len > 0 and std.mem.startsWith(u8, s[idx..], x)) return idx + x.len;
    }
    return null;
}

fn gapMatch(s: []const u8, prefixes: []const []const u8, excl: []const []const u8, max_gap: usize, suffixes: []const []const u8) bool {
    for (prefixes) |p| {
        if (p.len == 0) continue;
        var search: usize = 0;
        while (std.mem.indexOfPos(u8, s, search, p)) |pos| {
            var idx = pos + p.len;
            var gap: usize = 0;
            while (true) {
                if (suffixAt(s, idx, suffixes) != null) return true;
                if (gap >= max_gap or idx >= s.len or excludedAt(s, idx, excl)) break;
                idx += cpLenAt(s, idx);
                gap += 1;
            }
            search = pos + 1;
        }
    }
    return false;
}

fn gapMatchNotFollow(s: []const u8, prefixes: []const []const u8, excl: []const []const u8, max_gap: usize, suffixes: []const []const u8, not_follow: []const []const u8) bool {
    for (prefixes) |p| {
        if (p.len == 0) continue;
        var search: usize = 0;
        while (std.mem.indexOfPos(u8, s, search, p)) |pos| {
            var idx = pos + p.len;
            var gap: usize = 0;
            while (true) {
                for (suffixes) |x| {
                    if (std.mem.startsWith(u8, s[idx..], x)) {
                        const after = idx + x.len;
                        if (!startsWithAny(s[after..], not_follow)) return true;
                    }
                }
                if (gap >= max_gap or idx >= s.len or excludedAt(s, idx, excl)) break;
                idx += cpLenAt(s, idx);
                gap += 1;
            }
            search = pos + 1;
        }
    }
    return false;
}

fn chainMatch(
    s: []const u8,
    prefixes: []const []const u8,
    excl1: []const []const u8,
    max1: usize,
    mids: []const []const u8,
    excl2: []const []const u8,
    max2: usize,
    suffixes: []const []const u8,
) bool {
    for (prefixes) |p| {
        if (p.len == 0) continue;
        var search: usize = 0;
        while (std.mem.indexOfPos(u8, s, search, p)) |pos| {
            var idx = pos + p.len;
            var gap: usize = 0;
            while (true) {
                if (suffixAt(s, idx, mids)) |mid_end| {
                    var idx2 = mid_end;
                    var gap2: usize = 0;
                    while (true) {
                        if (suffixAt(s, idx2, suffixes) != null) return true;
                        if (gap2 >= max2 or idx2 >= s.len or excludedAt(s, idx2, excl2)) break;
                        idx2 += cpLenAt(s, idx2);
                        gap2 += 1;
                    }
                }
                if (gap >= max1 or idx >= s.len or excludedAt(s, idx, excl1)) break;
                idx += cpLenAt(s, idx);
                gap += 1;
            }
            search = pos + 1;
        }
    }
    return false;
}

fn immediateAny(s: []const u8, prefixes: []const []const u8, suffixes: []const []const u8) bool {
    return gapMatch(s, prefixes, &excl_std, 0, suffixes);
}

fn splitDetailClauses(alloc: std.mem.Allocator, detail: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    var i: usize = 0;
    while (i < detail.len) {
        if (detail[i] == '\n' or std.mem.startsWith(u8, detail[i..], "＆") or std.mem.startsWith(u8, detail[i..], "＋")) {
            const part = std.mem.trim(u8, detail[start..i], " \t\r\n");
            if (part.len > 0) try out.append(alloc, part);
            if (detail[i] == '\n') {
                i += 1;
            } else {
                i += 3;
            }
            start = i;
        } else {
            i += cpLenAt(detail, i);
        }
    }
    if (start <= detail.len) {
        const part = std.mem.trim(u8, detail[start..], " \t\r\n");
        if (part.len > 0) try out.append(alloc, part);
    }
    return out.toOwnedSlice(alloc);
}

fn detailEnemyContextMatch(alloc: std.mem.Allocator, detail: []const u8, pred: *const fn ([]const u8) bool) !bool {
    const clauses = try splitDetailClauses(alloc, detail);
    const enemy_words = [_][]const u8{ "敌方", "敵" };
    const ally_words = [_][]const u8{ "自身", "己方", "我方", "味方", "除自身", "【负面效果】", "【デメリット】" };
    var ctx: enum { neutral, enemy, ally } = .neutral;
    for (clauses) |c| {
        const has_enemy = containsAny(c, &enemy_words);
        const has_ally = containsAny(c, &ally_words);
        if (has_enemy) ctx = .enemy else if (has_ally) ctx = .ally;
        if (ctx == .enemy and pred(c)) return true;
    }
    return false;
}

fn isEnemyTarget(s: []const u8) bool {
    return std.mem.eql(u8, s, "enemy") or std.mem.eql(u8, s, "enemyAll") or
        std.mem.startsWith(u8, s, "enemy") or std.mem.indexOf(u8, s, "敌") != null;
}

fn numericLast(v: ?tc.Value) ?f64 {
    const x = v orelse return null;
    switch (x) {
        .integer => |i| return @floatFromInt(i),
        .float => |f| return if (std.math.isFinite(f)) f else null,
        .number_string => |s| return std.fmt.parseFloat(f64, s) catch null,
        .array => |arr| {
            var i = arr.items.len;
            while (i > 0) {
                i -= 1;
                if (numericLast(arr.items[i])) |r| return r;
            }
            return null;
        },
        .object => |obj| {
            if (obj.get("skill_level")) |sl| {
                if (tc.jArr(sl)) |arr| {
                    if (arr.items.len > 0) return numericLast(sl);
                }
            }
            if (obj.get("number")) |nv| {
                if (numericLast(nv)) |r| return r;
            }
            if (obj.get("np_level")) |nl| {
                if (tc.jArr(nl)) |arr| {
                    if (arr.items.len > 0) return numericLast(nl);
                }
            }
            return null;
        },
        else => return null,
    }
}

fn classifyOption(alloc: std.mem.Allocator, opt: tc.Value) !u8 {
    const raw = switch (opt) {
        .string => |s| s,
        else => blk: {
            if (tc.field(opt, "name")) |nv| {
                const s = try strOf(alloc, nv);
                if (s.len > 0) break :blk s;
            }
            if (tc.field(opt, "title")) |tv| break :blk try strOf(alloc, tv);
            break :blk "";
        },
    };
    const name = std.mem.trim(u8, raw, " \t\r\n");
    if (name.len == 0) return 0;
    const no_literals = [_][]const u8{ "不付与", "不赋予", "付与しない", "不消耗", "入れ替えない" };
    if (containsAny(name, &no_literals) or startsWithAny(name, &.{ "不", "无", "無", "なし" })) return 9;
    const crit_lits = [_][]const u8{ "暴击", "暴撃", "クリティカル" };
    if (containsAny(name, &crit_lits) or containsAsciiCI(name, "crit")) return 4;
    const np_lits = [_][]const u8{ "宝具威力", "宝具伤害", "宝具强化" };
    if (containsAny(name, &np_lits) or containsAsciiCI(name, "np_dmg")) return 5;
    if (containsAny(name, &.{ "全体宝具", "全体攻击", "全体类型", "全体化" })) return 6;
    if (containsAny(name, &.{ "单体宝具", "单体攻击", "单体类型", "单体化" })) return 7;
    const guts_lits = [_][]const u8{ "毅力", "ガッツ", "HP", "回复", "回復", "生命" };
    if (containsAny(name, &guts_lits) or containsAsciiCI(name, "guts")) return 8;
    if (containsAny(name, &.{ "アーツ", "技", "蓝", "藍" }) or containsAsciiCI(name, "arts")) return 1;
    if (containsAny(name, &.{ "クイック", "迅", "绿", "緑" }) or containsAsciiCI(name, "quick")) return 3;
    if (containsAny(name, &.{ "バスター", "力指令", "力攻击", "力强化", "红", "紅" }) or containsAsciiCI(name, "buster")) return 2;
    // (?:^|[(（〔\s])力提升(?:$|[(（〔\s）)]) 或 ^力提升$
    if (std.mem.eql(u8, name, "力提升")) return 2;
    const openers = [_][]const u8{ "(", "（", "〔", " " };
    const closers = [_][]const u8{ "(", "（", "〔", " ", ")", "）" };
    var search: usize = 0;
    while (std.mem.indexOfPos(u8, name, search, "力提升")) |pos| {
        const before_ok = if (pos == 0) false else blk: {
            var ok = false;
            for (openers) |o| {
                if (pos >= o.len and std.mem.eql(u8, name[pos - o.len .. pos], o)) ok = true;
            }
            break :blk ok;
        };
        const after = pos + "力提升".len;
        var after_ok = after == name.len;
        if (!after_ok) {
            for (closers) |c| {
                if (std.mem.startsWith(u8, name[after..], c)) after_ok = true;
            }
        }
        if (before_ok and after_ok) return 2;
        search = pos + 1;
    }
    return 0;
}

fn containsBeforeStop(s: []const u8, prefix: []const u8, stop: []const u8, suffixes: []const []const u8) bool {
    var search: usize = 0;
    while (std.mem.indexOfPos(u8, s, search, prefix)) |pos| {
        const after = pos + prefix.len;
        const rest = s[after..];
        const stop_idx = std.mem.indexOf(u8, rest, stop) orelse rest.len;
        if (containsAny(rest[0..stop_idx], suffixes)) return true;
        search = pos + 1;
    }
    return false;
}

fn detailNpChargeClause(detail: []const u8) []const u8 {
    // 调用方：split [＆＋\n] 后逐段检查。
    _ = detail;
    return "";
}

fn inferChargeFromDetail(detail: []const u8) i64 {
    // 找包含宝具值/NP 充能描述的分句。
    var chunk_start: usize = 0;
    var i: usize = 0;
    var found: []const u8 = "";
    while (i <= detail.len) : (i += 1) {
        const at_end = i == detail.len;
        const is_sep = !at_end and (detail[i] == '\n' or std.mem.startsWith(u8, detail[i..], "＆") or std.mem.startsWith(u8, detail[i..], "＋"));
        if (at_end or is_sep) {
            const c = detail[chunk_start..i];
            const hit1 = containsBeforeStop(c, "宝具值", "。", &.{ "增加", "上升", "提升" });
            const hit2 = containsBeforeStop(c, "NP", "。", &.{"増や"});
            if (hit1 or hit2) {
                found = c;
                break;
            }
            if (is_sep) {
                chunk_start = i + (if (detail[i] == '\n') @as(usize, 1) else 3);
                i = chunk_start - 1;
            }
        }
    }
    if (containsAny(found, &.{ "小幅", "略微", "少量", "些许" }) or containsAny(found, &.{"少し"})) return 10;
    if (containsAny(found, &.{ "大幅", "大量", "すごく", "ものすごく", "超大幅", "极大" })) return 50;
    return 20;
}

const SkillMeta = struct {
    tags: u32 = 0,
    charge: i64 = 0,
    cd: i64 = 6,
    target: i64 = 0,
    opt_count: usize = 0,
    opt_kinds: []const u8 = "-",
    turns: f64 = 0,
    min_np: i64 = 0,
};

fn roundJs(f: f64) f64 {
    return @floor(f + 0.5);
}

fn analyzeSkill(alloc: std.mem.Allocator, variant: ?tc.Value) !SkillMeta {
    var out = SkillMeta{};
    var v: ?tc.Value = variant;
    if (v) |x| {
        if (x == .null) v = null;
    }
    const detail = if (v) |obj| try fieldStrOf(alloc, obj, "detail") else "";

    if (v) |obj| {
        if (tc.field(obj, "coolDown")) |cdv| {
            if (tc.jArr(cdv)) |arr| {
                if (arr.items.len > 0) {
                    if (tc.toF64(arr.items[arr.items.len - 1])) |last| {
                        if (std.math.isFinite(last)) out.cd = @intFromFloat(roundJs(last));
                    }
                }
            }
        }
    }

    var target_kind: i64 = 0;
    var interaction: ?tc.Value = null;
    if (v) |obj| {
        if (tc.field(obj, "interaction")) |iv| {
            if (iv == .object) interaction = iv;
        }
    }
    if (interaction) |iv| {
        if (tc.fieldStr(iv, "kind")) |kind| {
            if (kind.len > 0) {
                if (std.mem.eql(u8, kind, "ally")) target_kind = 1 else if (std.mem.eql(u8, kind, "enemy")) target_kind = 2 else if (std.mem.eql(u8, kind, "option")) target_kind = 3 else target_kind = 0;
            }
        } else if (v) |obj| {
            if (fieldStrOf(alloc, obj, "target")) |tv| {
                if (std.mem.eql(u8, tv, "ally")) target_kind = 1;
            } else |_| {}
        }
    } else if (v) |obj| {
        const tv = try fieldStrOf(alloc, obj, "target");
        if (std.mem.eql(u8, tv, "ally")) target_kind = 1;
    }
    out.target = target_kind;

    var opts_arr: []const tc.Value = &.{};
    if (interaction) |iv| {
        if (tc.field(iv, "options")) |ov| {
            if (tc.jArr(ov)) |arr| opts_arr = arr.items;
        }
    }
    out.opt_count = opts_arr.len;
    if (opts_arr.len > 0) {
        var kinds: std.ArrayList(u8) = .empty;
        for (opts_arr, 0..) |opt, i| {
            if (i > 0) try kinds.append(alloc, ';');
            try kinds.append(alloc, '0' + try classifyOption(alloc, opt));
        }
        out.opt_kinds = try kinds.toOwnedSlice(alloc);
    }

    var effects: []const tc.Value = &.{};
    if (v) |obj| {
        if (tc.field(obj, "effects")) |ev| {
            if (tc.jArr(ev)) |arr| effects = arr.items;
        }
    }
    var tags: u32 = 0;
    var charge_val: i64 = 0;
    var positive_turns: std.ArrayList(f64) = .empty;

    if (v) |obj| {
        if (tc.field(obj, "targets")) |tv| {
            if (tc.jArr(tv)) |arr| {
                for (arr.items) |t| {
                    const ts = try strOf(alloc, t);
                    if (inList(ts, &team_targets)) tags |= BITS.team_ally;
                }
            }
        }
    }

    for (effects) |e| {
        if (e == .null) continue;
        if (e != .object) continue;
        const etype = try fieldStrOf(alloc, e, "type");
        const orig = try fieldStrOf(alloc, e, "original_type");
        const target = try fieldStrOf(alloc, e, "target");
        const enemy = isEnemyTarget(target);
        const ally_team = inList(target, &team_targets);
        if (ally_team) tags |= BITS.team_ally;
        if (tc.field(e, "turns")) |tv| {
            if (tv != .null) {
                if (tc.toF64(tv)) |turns| {
                    if (std.math.isFinite(turns) and turns > 0) try positive_turns.append(alloc, turns);
                }
            }
        }
        if (std.mem.eql(u8, etype, "upAtk")) {
            tags |= BITS.atk_up;
        } else if (std.mem.eql(u8, etype, "downDefence")) {
            if (enemy) {
                tags |= BITS.atk_up;
                tags |= BITS.debuff;
            }
        } else if (inList(etype, &.{ "upDamage", "upDamageIndividuality", "upDamageIndividualityActiveonly" })) {
            tags |= BITS.atk_up | BITS.special_mod;
        } else if (inList(etype, &.{ "upDamagevalue", "addDamage", "damagePlus" })) {
            tags |= BITS.dmg_plus;
        } else if (inList(etype, &.{ "multiplyHit", "upHit", "hitCount" })) {
            tags |= BITS.hits_up;
        } else if (inList(etype, &.{ "upCommandall", "upCommandatk" })) {
            tags |= BITS.card_up;
        } else if (std.mem.eql(u8, etype, "downDefencecommandall")) {
            tags |= BITS.card_up;
            if (enemy) tags |= BITS.debuff;
        } else if (std.mem.eql(u8, etype, "upNpdamage")) {
            tags |= BITS.np_dmg;
        } else if (inList(etype, &.{ "upCriticaldamage", "upStarweight" })) {
            tags |= BITS.crit_up;
        } else if (std.mem.eql(u8, etype, "upCriticalpoint")) {
            tags |= BITS.crit_up | BITS.star;
        } else if (std.mem.eql(u8, etype, "gainNp")) {
            tags |= BITS.np_charge;
            if (!enemy) {
                if (numericLast(tc.field(e, "value"))) |val| {
                    charge_val = @max(charge_val, @as(i64, @intFromFloat(roundJs(val))));
                }
            }
        } else if (inList(etype, &.{ "upNp", "regainNp", "upDropnp" })) {
            tags |= BITS.np_gain;
        } else if (inList(etype, &.{ "gainStar", "regainStar" })) {
            tags |= BITS.star;
        } else if (std.mem.eql(u8, etype, "invincible")) {
            tags |= BITS.survive | BITS.invincible;
        } else if (std.mem.eql(u8, etype, "upHate")) {
            tags |= BITS.survive | BITS.taunt;
        } else if (inList(etype, &.{
            "avoidance", "upDefence", "avoidState", "upToleranceSubstate",
            "subSelfdamage", "addMaxhp",
        })) {
            tags |= BITS.survive;
        } else if (std.mem.eql(u8, etype, "upTolerance")) {
            if (!enemy) tags |= BITS.survive;
        } else if (std.mem.eql(u8, etype, "downCriticalRateDamageTaken")) {
            if (!enemy) tags |= BITS.survive;
        } else if (std.mem.eql(u8, etype, "pierceDefence")) {
            tags |= BITS.ignore_defence | BITS.survive;
        } else if (std.mem.eql(u8, etype, "pierceInvincible")) {
            tags |= BITS.pierce_invincible;
        } else if (std.mem.eql(u8, etype, "breakAvoidance")) {
            tags |= BITS.sure_hit;
        } else if (inList(etype, &.{ "gainHp", "regainHp" })) {
            tags |= BITS.heal;
        } else if (std.mem.eql(u8, etype, "delayNpturn")) {
            tags |= BITS.control;
            if (enemy) {
                tags |= BITS.enemy_charge_down;
                tags |= BITS.debuff;
            }
        } else if (inList(etype, &.{ "donotAct", "donotNoble", "donotSkill", "instantDeath" })) {
            if (enemy) {
                tags |= BITS.control;
                tags |= BITS.debuff;
            }
        } else if (std.mem.eql(u8, etype, "reduceHp")) {
            if (enemy) tags |= BITS.debuff;
        } else if (std.mem.eql(u8, etype, "subState")) {
            if (!enemy) {
                if (hasTrait(e, "buffNegativeEffect")) tags |= BITS.cleanse;
            }
        }
        if (enemy and std.mem.startsWith(u8, etype, "down")) tags |= BITS.debuff;

        if (orig.len > 0) {
            const o = try asciiLower(alloc, orig);
            if (containsAny(o, &.{ "pierceinvincible", "piercespecialinvincible" })) tags |= BITS.pierce_invincible;
            if (std.mem.indexOf(u8, o, "piercedefence") != null) tags |= BITS.ignore_defence | BITS.survive;
            if (containsAny(o, &.{ "breakavoidance", "surehit" })) tags |= BITS.sure_hit;
            if (std.mem.indexOf(u8, o, "guts") != null and !enemy) tags |= BITS.survive | BITS.guts;
            if (std.mem.startsWith(u8, o, "specialinvincible") or std.mem.indexOf(u8, o, "/specialinvincible") != null) tags |= BITS.survive | BITS.anti_purge;
            if (std.mem.indexOf(u8, o, "uphate") != null) tags |= BITS.survive | BITS.taunt;
            if (std.mem.indexOf(u8, o, "updamageindividuality") != null or std.mem.indexOf(u8, o, "updamagevalue") != null) {
                if (std.mem.indexOf(u8, o, "updamagevalue") != null) tags |= BITS.dmg_plus else tags |= BITS.atk_up | BITS.special_mod;
            }
            if (containsAny(o, &.{ "adddamage", "damageplus" })) tags |= BITS.dmg_plus;
            if (containsAny(o, &.{ "hitcount", "multiplyhit" })) tags |= BITS.hits_up;
            if (std.mem.indexOf(u8, o, "substate") != null and enemy and hasTrait(e, "buffGuts")) tags |= BITS.guts_remove | BITS.enemy_buff_remove;
            if (std.mem.indexOf(u8, o, "substate") != null and !enemy and hasTrait(e, "buffNegativeEffect")) tags |= BITS.cleanse;
            if (std.mem.indexOf(u8, o, "upcommandall") != null) tags |= BITS.card_up;
            if (std.mem.indexOf(u8, o, "upnpdamage") != null) tags |= BITS.np_dmg;
            if (std.mem.indexOf(u8, o, "upcriticaldamage") != null) tags |= BITS.crit_up;
            if (std.mem.indexOf(u8, o, "upatk") != null) tags |= BITS.atk_up;
        }
    }

    // detail 兜底
    const has_enemy_word = containsAny(detail, &.{ "敌方", "敵" });
    const clauses = try splitDetailClauses(alloc, detail);

    if (gapMatch(detail, &.{ "攻击力", "攻撃力" }, &excl_std, 8, &.{ "提升", "アップ", "上升" })) tags |= BITS.atk_up;
    if (has_enemy_word and gapMatch(detail, &.{"防御力"}, &excl_std, 8, &.{ "降低", "下降", "ダウン" })) tags |= BITS.atk_up;
    if (std.mem.indexOf(u8, detail, "特攻") != null or std.mem.indexOf(u8, detail, "特殊威力") != null) tags |= BITS.atk_up | BITS.special_mod;
    if (containsAny(detail, &.{ "伤害附加", "附加伤害", "追加伤害", "ダメージプラス" })) tags |= BITS.dmg_plus;
    if (containsAny(detail, &.{ "Hits数", "Hits 数", "攻击次数提升", "攻击次数增加", "ヒット数" })) tags |= BITS.hits_up;

    const card_prefixes = [_][]const u8{ "指令卡", "技指令卡", "力指令卡", "迅指令卡", "カード", "Arts", "Buster", "Quick" };
    const card_resist_prefixes = [_][]const u8{ "指令卡", "技攻击", "力攻击", "迅攻击", "カード", "Arts", "Buster", "Quick" };
    if (chainMatch(detail, &card_prefixes, &excl_noamp, 12, &.{"性能"}, &excl_noamp, 8, &.{ "提升", "アップ", "上升" }) or
        immediateAny(detail, &.{ "指令卡", "カード" }, &.{ "性能提升", "性能アップ" }))
    {
        tags |= BITS.card_up;
    }
    if (chainMatch(detail, &card_resist_prefixes, &excl_noamp, 6, &.{"耐性"}, &excl_noamp, 8, &.{ "降低", "下降", "ダウン" })) tags |= BITS.card_up;

    if (gapMatch(detail, &.{"宝具威力"}, &excl_noamp, 10, &.{ "提升", "アップ", "上升" }) or
        gapMatch(detail, &.{"宝具伤害"}, &excl_noamp, 8, &.{"提升"})) tags |= BITS.np_dmg;
    if (gapMatch(detail, &.{"暴击威力"}, &excl_noamp, 10, &.{ "提升", "アップ", "上升" }) or
        gapMatch(detail, &.{"クリティカル威力"}, &excl_noamp, 10, &.{"アップ"})) tags |= BITS.crit_up;
    if (chainMatch(detail, &.{ "暴击星", "スター" }, &excl_noamp, 0, &.{"集中度"}, &excl_noamp, 10, &.{ "提升", "アップ", "上升" })) tags |= BITS.crit_up;
    if (gapMatch(detail, &.{ "暴击星掉落率", "スター発生率" }, &excl_noamp, 10, &.{ "提升", "アップ", "上升" })) {
        tags |= BITS.crit_up | BITS.star;
    }
    if (starMatch(detail)) tags |= BITS.star;

    if (healMatch(detail)) tags |= BITS.heal;
    if (gapMatch(detail, &.{"宝具值"}, &excl_noamp3, 10, &.{ "增加", "上升" }) or
        gapMatch(detail, &.{"NPを"}, &excl_noamp3, 10, &.{"増や"}))
    {
        tags |= BITS.np_charge;
        if (charge_val == 0) charge_val = inferChargeFromDetail(detail);
    }
    if (gapMatch(detail, &.{"宝具值获得量"}, &excl_noamp, 10, &.{ "提升", "アップ", "上升" }) or
        immediateAny(detail, &.{"宝具值获得量"}, &.{ "提升", "アップ" }) or
        gapMatch(detail, &.{"NP獲得量"}, &excl_noamp, 10, &.{"アップ"}) or
        gapMatch(detail, &.{"毎ターン"}, &excl_noamp, 8, &.{"NP"}) or
        std.mem.indexOf(u8, detail, "宝具值回充") != null or
        std.mem.indexOf(u8, detail, "NPをリチャージ") != null)
    {
        tags |= BITS.np_gain;
    }

    for (clauses) |c| {
        const is_up = containsAny(c, &.{ "提升", "アップ", "上升" });
        if (is_up and containsAny(c, &.{ "攻击力", "攻撃力" })) tags |= BITS.atk_up;
        if (is_up and gapMatch(c, &.{ "指令卡", "カード", "Arts", "Buster", "Quick", "Extra" }, &excl_noamp, 12, &.{"性能"})) tags |= BITS.card_up;
        if (is_up and std.mem.indexOf(u8, c, "宝具威力") != null) tags |= BITS.np_dmg;
        if (is_up and containsAny(c, &.{ "暴击威力", "クリティカル威力", "集中度" })) tags |= BITS.crit_up;
        if (is_up and containsAny(c, &.{ "暴击星掉落率", "スター発生率" })) tags |= BITS.crit_up | BITS.star;
        if (containsAny(c, &.{ "生命值", "HP" }) and replyNotAmount(c)) tags |= BITS.heal;
        if (containsAny(c, &.{ "宝具值", "NP" }) and containsAny(c, &.{ "增加", "提升", "上升", "増や" }) and
            !containsAny(c, &.{ "获得量", "回充", "每回合", "毎ターン" }))
        {
            tags |= BITS.np_charge;
            if (charge_val == 0) charge_val = inferChargeFromDetail(detail);
        }
        if (containsAny(c, &.{ "宝具值", "NP" }) and
            containsAny(c, &.{ "宝具值获得量", "NP獲得量", "NP获得量", "宝具值回充", "每回合", "毎ターン" }) and
            containsAny(c, &.{ "提升", "アップ", "增加", "増え", "回复", "回復", "获得", "獲得", "回充" }))
        {
            tags |= BITS.np_gain;
        }
        if (starMatch(c)) tags |= BITS.star;
    }

    const survive_text = try buildSurviveText(alloc, detail);
    if (surviveMatch(survive_text)) tags |= BITS.survive;
    if (survivesNotFollow(survive_text, "无敌", &.{ "贯通", "穿透", "无效" }) or
        survivesNotFollow(survive_text, "無敵", &.{"貫通"}))
    {
        tags |= BITS.invincible;
    }
    if (survivesNotFollow(survive_text, "对肃正防御", &.{ "贯通", "貫通" }) or
        survivesNotFollow(survive_text, "対粛正防御", &.{ "贯通", "貫通" }))
    {
        tags |= BITS.anti_purge;
    }
    if (containsAny(survive_text, &.{ "目标集中", "目標集中", "ターゲット集中" })) tags |= BITS.taunt;
    if (survivesNotFollow(survive_text, "毅力", &.{ "解除", "无效", "無効" }) or
        survivesNotFollow(survive_text, "ガッツ", &.{ "解除", "無効" }))
    {
        if (!containsAny(survive_text, &.{ "无视毅力", "無視ガッツ" })) tags |= BITS.guts;
    }
    if (containsAny(detail, &.{ "毅力解除", "解除毅力", "ガッツ解除" }) or
        gapMatch(detail, &.{"解除"}, &excl_std, 12, &.{ "毅力", "ガッツ" }))
    {
        tags |= BITS.guts_remove;
    }

    if (try detailEnemyContextMatch(alloc, detail, controlPred)) tags |= BITS.control;
    if (try detailEnemyContextMatch(alloc, detail, chargeDownPred)) tags |= BITS.enemy_charge_down;
    if (try detailEnemyContextMatch(alloc, detail, debuffPred)) tags |= BITS.debuff;

    if (positive_turns.items.len > 0) {
        var mx = positive_turns.items[0];
        for (positive_turns.items[1..]) |t| {
            if (t > mx) mx = t;
        }
        if (mx == 1) {
            tags |= BITS.short_1t;
            out.turns = mx;
        } else {
            out.turns = mx;
        }
    } else {
        const has_one = shortOneTurn(detail);
        const has_many = shortManyTurns(detail);
        if (has_one and !has_many) tags |= BITS.short_1t;
    }

    const enemy_target_skill = target_kind == 2 or blk: {
        if (v) |obj| {
            const tv = try fieldStrOf(alloc, obj, "target");
            break :blk isEnemyTarget(tv);
        }
        break :blk false;
    };
    if (try detailEnemyContextMatch(alloc, detail, enemyBuffRemovePred) or
        (enemy_target_skill and enemyBuffRemovePred(detail) and !containsAny(detail, &.{ "自身", "己方", "我方", "味方" })))
    {
        tags |= BITS.enemy_buff_remove;
    }

    if (containsAny(detail, &.{ "无敌贯通", "無敵貫通", "无敌穿透", "对肃正防御贯通", "対粛正防御貫通", "肃正防御贯通" })) tags |= BITS.pierce_invincible;
    if (containsAny(detail, &.{ "无视防御", "無視防御", "无视防御力", "防御力无视" })) tags |= BITS.ignore_defence;
    if (std.mem.indexOf(u8, detail, "必中") != null) tags |= BITS.sure_hit;
    for (clauses) |c| {
        if (cleanseMatch(c)) {
            tags |= BITS.cleanse;
            break;
        }
    }

    out.tags = tags;
    out.charge = charge_val;
    out.min_np = extractMinNp(detail);
    return out;
}

fn hasTrait(e: tc.Value, trait: []const u8) bool {
    const ft = tc.field(e, "function_traits") orelse return false;
    const arr = tc.jArr(ft) orelse return false;
    for (arr.items) |v| {
        if (v == .string and std.mem.eql(u8, v.string, trait)) return true;
    }
    return false;
}

fn starMatch(s: []const u8) bool {
    if (gapMatch(s, &.{"获得"}, &.{ "。", "＆", "＋", "\n", "】" }, 12, &.{"暴击星"})) return true;
    if (gapMatch(s, &.{"暴击星"}, &excl_noamp, 2, &.{ "获得", "獲得" })) return true;
    if (gapMatch(s, &.{"每回合"}, &excl_noamp, 12, &.{"暴击星"})) return true;
    if (gapMatch(s, &.{ "暴击星掉落率", "スター発生率" }, &excl_noamp, 10, &.{ "提升", "アップ", "上升" })) return true;
    if (gapMatch(s, &.{"スター"}, &excl_noamp, 8, &.{ "獲得", "発生" })) return true;
    return false;
}

fn healMatch(s: []const u8) bool {
    if (gapMatchNotFollow(s, &.{"生命值"}, &excl_std, 8, &.{ "回复", "回復" }, &.{"量"})) return true;
    if (gapMatch(s, &.{"HP"}, &excl_std, 8, &.{ "回復", "回复" })) return true;
    if (gapMatch(s, &.{"回复"}, &excl_std, 6, &.{"生命值"})) return true;
    if (gapMatch(s, &.{"回復"}, &excl_std, 6, &.{"生命值"})) return true;
    return false;
}

fn replyNotAmount(s: []const u8) bool {
    for ([_][]const u8{ "回复", "回復" }) |lit| {
        var search: usize = 0;
        while (std.mem.indexOfPos(u8, s, search, lit)) |pos| {
            const after = pos + lit.len;
            if (!std.mem.startsWith(u8, s[after..], "量")) return true;
            search = pos + 1;
        }
    }
    return false;
}

fn shortNumBeforeKeyword(s: []const u8, keyword: []const u8, one: bool) bool {
    var search: usize = 0;
    while (std.mem.indexOfPos(u8, s, search, keyword)) |pos| {
        // 往前跳过空白
        var end = pos;
        while (end > 0 and (s[end - 1] == ' ' or s[end - 1] == '\t' or s[end - 1] == '\n' or s[end - 1] == '\r')) end -= 1;
        var start = end;
        while (start > 0 and s[start - 1] >= '0' and s[start - 1] <= '9') start -= 1;
        const digits = s[start..end];
        if (digits.len > 0) {
            // 找最近括号：要求 keyword 之前从某个开括号到 keyword 之间没有闭括号
            var p = start;
            var bracket_ok = false;
            while (p > 0) {
                p -= 1;
                if (s[p] == ')') break;
                if (s[p] == '（' and p == 0) {
                    bracket_ok = true;
                    break;
                }
                if (s[p] == '(') {
                    bracket_ok = true;
                    break;
                }
                if (std.mem.startsWith(u8, s[p..], "）")) {
                    break;
                }
                if (std.mem.startsWith(u8, s[p..], "（")) {
                    bracket_ok = true;
                    break;
                }
                if (s[p] == '\n') break;
            }
            if (bracket_ok) {
                if (one) {
                    if (digits.len == 1 and digits[0] == '1') return true;
                } else {
                    if (digits.len >= 2) return true;
                    if (digits.len == 1 and digits[0] >= '2' and digits[0] <= '9') return true;
                }
            }
        }
        search = pos + keyword.len;
    }
    return false;
}

fn shortOneTurn(s: []const u8) bool {
    return shortNumBeforeKeyword(s, "回合", true) or shortNumBeforeKeyword(s, "ターン", true);
}

fn shortManyTurns(s: []const u8) bool {
    return shortNumBeforeKeyword(s, "回合", false) or shortNumBeforeKeyword(s, "ターン", false);
}

fn chargeDownPred(s: []const u8) bool {
    if (chargeDownMatch(s)) return true;
    return false;
}

fn chargeDownMatch(s: []const u8) bool {
    // 充能量? ... (减少|降低|下降|减)
    const prefixes = [_][]const u8{ "充能", "充能量" };
    if (gapMatch(s, &prefixes, &excl_noamp, 8, &.{ "减少", "降低", "下降", "减" })) return true;
    const reduce_prefixes = [_][]const u8{ "减少", "降低", "削减" };
    if (gapMatch(s, &reduce_prefixes, &excl_noamp, 12, &.{ "充能", "充能量" })) return true;
    if (gapMatch(s, &.{"チャージを"}, &excl_noamp, 10, &.{ "減ら", "ダウン" })) return true;
    if (std.mem.indexOf(u8, s, "チャージダウン") != null) return true;
    return false;
}

const control_literals = [_][]const u8{
    "封印",
    "眩晕",
    "晕眩",
    "スタン",
    "魅惑",
    "魅了",
    "束缚",
    "拘束",
    "即死",
    "睡眠",
    "恐怖",
    "混乱",
    "猪化",
    "无法行动",
    "行动不能",
    "行动不可",
    "无法使用技能",
};

fn controlPred(s: []const u8) bool {
    return chargeDownMatch(s) or containsAny(s, &control_literals);
}

fn debuffPred(s: []const u8) bool {
    return npDebuffMatch(s, true);
}

fn npDebuffPred(s: []const u8) bool {
    return npDebuffMatch(s, false);
}

fn npDebuffMatch(s: []const u8, with_heal_reduction: bool) bool {
    const first_prefixes = [_][]const u8{
        "防御力",
        "攻击力",
        "暴击率",
        "宝具威力",
        "攻击耐性",
        "弱化状态耐性",
        "弱化耐性",
        "精神弱化耐性",
        "指令卡",
        "カード",
        "技攻击",
        "力攻击",
        "迅攻击",
    };
    if (gapMatch(s, &first_prefixes, &excl_std, 8, &.{ "降低", "下降", "ダウン" })) return true;
    if (gapMatch(s, &.{"暴击星集中度"}, &excl_std, 8, &.{ "降低", "下降", "ダウン" })) return true;
    if (gapMatch(s, &.{ "强化成功率", "被强化成功率" }, &excl_std, 8, &.{ "降低", "下降" })) return true;
    if (with_heal_reduction) {
        if (chainMatch(s, &.{ "生命值", "HP" }, &excl_std, 6, &.{ "回复量", "回復量" }, &excl_std, 6, &.{ "降低", "下降", "ダウン" })) return true;
    }
    if (std.mem.indexOf(u8, s, "ダウン") != null) return true;
    if (chargeDownMatch(s)) return true;
    const literals = [_][]const u8{
        "技能封印",
        "宝具封印",
        "封印状态",
        "晕眩",
        "眩晕",
        "魅惑",
        "魅了",
        "诅咒",
        "呪い",
        "灼伤",
        "やけど",
        "毒状态",
        "毒状態",
        "睡眠",
        "恐怖",
        "混乱",
        "猪化",
        "强化无效",
        "无法行动",
        "行动不能",
        "无法使用技能",
        "束缚",
        "拘束",
        "スタン",
    };
    if (containsAny(s, &literals)) return true;
    if (std.mem.indexOf(u8, s, "即死") != null) return true;
    if (gapMatch(s, &.{"付与"}, &excl_std, 8, &.{"毒"})) return true;
    return false;
}

fn enemyBuffRemovePred(s: []const u8) bool {
    // 解除...强化(?:状态|状態)?(?!耐性)
    const p1 = gapMatchNotFollow(s, &.{"解除"}, &excl_std, 24, &.{"强化"}, &.{"耐性"});
    if (p1) return true;
    // (?:强化|強化)(?:状态|状態)? ... 0..4 ... 解除(?!耐性)
    for ([_][]const u8{ "强化", "強化" }) |prefix| {
        var search: usize = 0;
        while (std.mem.indexOfPos(u8, s, search, prefix)) |pos| {
            const after = pos + prefix.len;
            var starts: [2]usize = undefined;
            starts[0] = after;
            var count: usize = 1;
            if (std.mem.startsWith(u8, s[after..], "状态")) {
                starts[1] = after + "状态".len;
                count = 2;
            } else if (std.mem.startsWith(u8, s[after..], "状態")) {
                starts[1] = after + "状態".len;
                count = 2;
            }
            for (starts[0..count]) |start| {
                var idx = start;
                var gap: usize = 0;
                while (true) {
                    if (std.mem.startsWith(u8, s[idx..], "解除")) {
                        const fa = idx + "解除".len;
                        if (!std.mem.startsWith(u8, s[fa..], "耐性")) return true;
                    }
                    if (gap >= 4 or idx >= s.len or excludedAt(s, idx, &excl_std)) break;
                    idx += cpLenAt(s, idx);
                    gap += 1;
                }
            }
            search = pos + 1;
        }
    }
    return false;
}

fn cleanseMatch(s: []const u8) bool {
    if (gapMatch(s, &.{"解除"}, &excl_std, 10, &.{"弱化"})) return true;
    if (gapMatch(s, &.{"弱化"}, &excl_std, 6, &.{"解除"})) return true;
    // 弱体(?:状態)?を?(?:1つ|すべて|全て)?解除
    {
        var search: usize = 0;
        while (std.mem.indexOfPos(u8, s, search, "弱体")) |pos| {
            var idx = pos + "弱体".len;
            if (std.mem.startsWith(u8, s[idx..], "状態")) idx += "状態".len;
            if (std.mem.startsWith(u8, s[idx..], "を")) idx += "を".len;
            for ([_][]const u8{ "1つ", "すべて", "全て" }) |lim| {
                if (std.mem.startsWith(u8, s[idx..], lim)) {
                    idx += lim.len;
                    break;
                }
            }
            if (std.mem.startsWith(u8, s[idx..], "解除")) return true;
            search = pos + 1;
        }
    }
    if (gapMatch(s, &.{ "精神异常", "精神異常" }, &excl_std, 6, &.{"解除"})) return true;
    if (chainMatch(s, &.{"解除"}, &excl_std, 16, &.{ "毒", "诅咒", "灼伤", "无法行动", "封印", "精神异常", "精神異常", "弱化", "弱体" }, &excl_std, 12, &.{"状态"})) return true;
    return false;
}

fn appendReplacedGap(alloc: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8, start: usize) !usize {
    // 对[^，。＆＋\n]{0,20}?敌人
    const prefix = "对";
    if (std.mem.startsWith(u8, s[start..], prefix)) {
        var idx = start + prefix.len;
        var gap: usize = 0;
        while (true) {
            if (std.mem.startsWith(u8, s[idx..], "敌人")) return idx + "敌人".len;
            if (gap >= 20 or idx >= s.len or excludedAt(s, idx, &excl_std)) break;
            idx += cpLenAt(s, idx);
            gap += 1;
        }
    }
    const n = cpLenAt(s, start);
    try out.appendSlice(alloc, s[start .. start + n]);
    return start + n;
}

fn buildSurviveText(alloc: std.mem.Allocator, detail: []const u8) ![]const u8 {
    // 1) 删除 无法贯通回避 / 貫通回避
    var tmp: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < detail.len) {
        if (std.mem.startsWith(u8, detail[i..], "无法贯通回避")) {
            i += "无法贯通回避".len;
            continue;
        }
        if (std.mem.startsWith(u8, detail[i..], "貫通回避")) {
            i += "貫通回避".len;
            continue;
        }
        const n = cpLenAt(detail, i);
        try tmp.appendSlice(alloc, detail[i .. i + n]);
        i += n;
    }
    // 2) 删除 对...敌人 与 解除...敌方...(回避|无敌)状态
    var tmp2: std.ArrayList(u8) = .empty;
    i = 0;
    while (i < tmp.items.len) {
        const next = try appendReplacedGap(alloc, &tmp2, tmp.items, i);
        i = next;
    }
    var out: std.ArrayList(u8) = .empty;
    i = 0;
    while (i < tmp2.items.len) {
        const s = tmp2.items;
        if (std.mem.startsWith(u8, s[i..], "解除")) {
            // 解除 [^...]{0,12} 敌方 [^...]{0,12} (回避|无敌)状态
            var idx = i + "解除".len;
            var gap: usize = 0;
            var found = false;
            while (true) {
                if (std.mem.startsWith(u8, s[idx..], "敌方")) {
                    var idx2 = idx + "敌方".len;
                    var gap2: usize = 0;
                    while (true) {
                        if (std.mem.startsWith(u8, s[idx2..], "回避状态")) {
                            i = idx2 + "回避状态".len;
                            found = true;
                            break;
                        }
                        if (std.mem.startsWith(u8, s[idx2..], "无敌状态")) {
                            i = idx2 + "无敌状态".len;
                            found = true;
                            break;
                        }
                        if (gap2 >= 12 or idx2 >= s.len or excludedAt(s, idx2, &excl_std)) break;
                        idx2 += cpLenAt(s, idx2);
                        gap2 += 1;
                    }
                    if (found) break;
                }
                if (gap >= 12 or idx >= s.len or excludedAt(s, idx, &excl_std)) break;
                idx += cpLenAt(s, idx);
                gap += 1;
            }
            if (found) continue;
        }
        const n = cpLenAt(s, i);
        try out.appendSlice(alloc, s[i .. i + n]);
        i += n;
    }
    return out.toOwnedSlice(alloc);
}

fn survivesNotFollow(s: []const u8, lit: []const u8, bad: []const []const u8) bool {
    var search: usize = 0;
    while (std.mem.indexOfPos(u8, s, search, lit)) |pos| {
        const after = pos + lit.len;
        if (!startsWithAny(s[after..], bad)) return true;
        search = pos + 1;
    }
    return false;
}

fn surviveMatch(s: []const u8) bool {
    if (survivesNotFollow(s, "无敌", &.{ "贯通", "穿透", "无效" })) return true;
    if (survivesNotFollow(s, "無敵", &.{"貫通"})) return true;
    if (containsAny(s, &.{ "回避", "ガッツ", "毅力", "目标集中", "目標集中", "ターゲット集中", "特殊耐性", "弱化无效", "弱体無効", "魅惑无效", "魅了無効", "即死无效", "即死無効", "精神异常无效", "精神异常耐性", "精神異常耐性", "强化解除耐性", "強化解除耐性", "ダメージ軽減", "ガード" })) return true;
    if (gapMatch(s, &.{"防御力"}, &excl_std, 8, &.{ "提升", "アップ", "上升" })) return true;
    if (survivesNotFollow(s, "对肃正防御", &.{"贯通"})) return true;
    if (survivesNotFollow(s, "対粛正防御", &.{"貫通"})) return true;
    if (survivesNotFollow(s, "被伤害减免", &.{ "贯通", "貫通" })) return true;
    if (survivesNotFollow(s, "伤害减免", &.{ "贯通", "貫通" })) return true;
    if (gapMatch(s, &.{"最大生命值"}, &excl_std, 8, &.{ "提升", "アップ", "増加", "增加" })) return true;
    if (gapMatch(s, &.{"最大HP"}, &excl_std, 8, &.{ "アップ", "提升", "増加", "增加" })) return true;
    if (gapMatch(s, &.{"毒"}, &excl_noamp, 8, &.{"無効"})) return true;
    if (gapMatch(s, &.{"呪い"}, &excl_noamp, 8, &.{"無効"})) return true;
    if (gapMatch(s, &.{"やけど"}, &excl_noamp, 8, &.{"無効"})) return true;
    return false;
}

fn extractMinNp(detail: []const u8) i64 {
    const prefix = "【仅限宝具值在";
    const pos = std.mem.indexOf(u8, detail, prefix) orelse return 0;
    var i = pos + prefix.len;
    const start = i;
    while (i < detail.len and detail[i] >= '0' and detail[i] <= '9') i += 1;
    if (i == start or i >= detail.len or detail[i] != '%') return 0;
    const val = std.fmt.parseInt(i64, detail[start..i], 10) catch return 0;
    const rest = detail[i + 1 ..];
    const close = std.mem.indexOf(u8, rest, "】") orelse return 0;
    const inner = rest[0..close];
    if (!std.mem.endsWith(u8, inner, "以上时能使用")) return 0;
    if (val > 0) return @min(val, 1000);
    return 0;
}

fn detailAttackMatch(detail: []const u8) bool {
    const prefixes = [_][]const u8{ "对敌方", "敌方", "敵" };
    for (prefixes) |p| {
        var search: usize = 0;
        while (std.mem.indexOfPos(u8, detail, search, p)) |pos| {
            var idx = pos + p.len;
            while (idx < detail.len) {
                if (detail[idx] == '。' or detail[idx] == '\n' or std.mem.startsWith(u8, detail[idx..], "＋")) break;
                if (std.mem.startsWith(u8, detail[idx..], "攻击")) {
                    const after = detail[idx + "攻击".len ..];
                    if (!startsWithAny(after, &.{ "力", "耐性", "强化", "状态" })) return true;
                }
                if (std.mem.startsWith(u8, detail[idx..], "攻撃")) return true;
                idx += cpLenAt(detail, idx);
            }
            search = pos + 1;
        }
    }
    return false;
}

const NpMeta = struct {
    np_type: i64 = 2,
    np_color: i64 = 0,
    np_mult1: i64 = 0,
    np_mult5: i64 = 0,
    np_flags: u32 = 0,
    detail: []const u8 = "",
};

fn pickLatestNpVariant(alloc: std.mem.Allocator, servant: tc.Value) !?tc.Value {
    var variants: []const tc.Value = &.{};
    if (tc.field(servant, "npVariants")) |vv| {
        if (tc.jArr(vv)) |arr| variants = arr.items;
    }
    var usable: std.ArrayList(tc.Value) = .empty;
    for (variants) |v| {
        if (v == .null or v != .object) continue;
        const d_raw = tc.fieldStr(v, "detail") orelse "";
        const d = std.mem.trim(u8, d_raw, " \t\r\n");
        if (d.len > 0 and !std.mem.eql(u8, d, "不明") and !std.mem.eql(u8, d, "未知")) {
            try usable.append(alloc, v);
        }
    }
    const pool: []const tc.Value = if (usable.items.len > 0) usable.items else variants;
    var best: ?tc.Value = null;
    for (pool) |v| {
        if (v == .null or v != .object) continue;
        const pr = priorityOf(v);
        if (best == null or pr >= priorityOf(best.?)) best = v;
    }
    return best;
}

fn pickLatestSkillVariant(servant: tc.Value, slot: i64) ?tc.Value {
    var variants: []const tc.Value = &.{};
    if (tc.field(servant, "skillVariants")) |vv| {
        if (tc.jArr(vv)) |arr| variants = arr.items;
    }
    var best: ?tc.Value = null;
    for (variants) |v| {
        if (v == .null or v != .object) continue;
        const num_f = tc.fieldF64(v, "num") orelse continue;
        if (num_f != @as(f64, @floatFromInt(slot))) continue;
        if (best == null or priorityOf(v) >= priorityOf(best.?)) best = v;
    }
    return best;
}

fn priorityOf(v: tc.Value) f64 {
    const p = tc.fieldF64(v, "priority") orelse return 0;
    if (!std.math.isFinite(p)) return 0;
    if (p == 0) return 0;
    return p;
}

fn analyzeNp(alloc: std.mem.Allocator, servant: tc.Value) !NpMeta {
    const np = try pickLatestNpVariant(alloc, servant);
    const base_np: ?tc.Value = if (tc.field(servant, "np")) |npv| (if (npv == .object) npv else null) else null;
    var card_raw: f64 = 1;
    if (base_np) |bn| {
        if (tc.field(bn, "cardType")) |cv| {
            if (cv != .null) {
                card_raw = tc.toF64(cv) orelse 1;
            } else if (np) |npobj| {
                if (tc.field(npobj, "cardType")) |ncv| {
                    if (ncv != .null) card_raw = tc.toF64(ncv) orelse 1;
                }
            }
        } else if (np) |npobj| {
            if (tc.field(npobj, "cardType")) |ncv| {
                if (ncv != .null) card_raw = tc.toF64(ncv) orelse 1;
            }
        }
    } else if (np) |npobj| {
        if (tc.field(npobj, "cardType")) |ncv| {
            if (ncv != .null) card_raw = tc.toF64(ncv) orelse 1;
        }
    }
    const np_color: i64 = if (card_raw == 1) 0 else if (card_raw == 3) 1 else if (card_raw == 2) 2 else 0;

    var np_type: i64 = 2;
    const raw_type = blk: {
        if (np) |npobj| {
            if (tc.field(npobj, "npType")) |tv| {
                if (tv != .null) break :blk try strOf(alloc, tv);
            }
        }
        break :blk "";
    };
    const detail = if (np) |npobj| try fieldStrOf(alloc, npobj, "detail") else "";
    if (std.mem.eql(u8, raw_type, "single")) np_type = 0 else if (std.mem.eql(u8, raw_type, "aoe")) np_type = 1 else if (std.mem.eql(u8, raw_type, "support")) np_type = 2 else if (containsAny(detail, &.{ "敌方全体", "敵全体" })) np_type = 1 else if (containsAny(detail, &.{ "敌方单体", "敵単体" })) np_type = 0;

    var mult1: i64 = 0;
    var mult5: i64 = 0;
    var has_dmg_effect = false;
    var effects: []const tc.Value = &.{};
    if (np) |npobj| {
        if (tc.field(npobj, "effects")) |ev| {
            if (tc.jArr(ev)) |arr| effects = arr.items;
        }
    }
    for (effects) |e| {
        if (e == .null or e != .object) continue;
        const etype = try fieldStrOf(alloc, e, "type");
        if (!isDamageEffectType(etype)) continue;
        has_dmg_effect = true;
        const value = tc.field(e, "value") orelse continue;
        const arr_opt = tc.field(value, "np_level") orelse continue;
        const arr = tc.jArr(arr_opt) orelse continue;
        if (arr.items.len == 0) continue;
        const first = tc.toF64(arr.items[0]) orelse continue;
        const last_idx: usize = if (arr.items.len >= 5) 4 else arr.items.len - 1;
        const last = tc.toF64(arr.items[last_idx]) orelse continue;
        if (std.math.isFinite(first)) mult1 = @max(mult1, @as(i64, @intFromFloat(roundJs(first))));
        if (std.math.isFinite(last)) mult5 = @max(mult5, @as(i64, @intFromFloat(roundJs(last))));
    }

    var flags: u32 = 0;
    if (has_dmg_effect or detailAttackMatch(detail)) flags |= NP_DAMAGE;

    const positive_types = [_][]const u8{
        "upAtk",                       "upCommandall",                    "upCommandatk",   "upNpdamage",
        "upCriticaldamage",            "upCriticalpoint",                 "upStarweight",   "upDropnp",
        "gainNp",                      "gainHp",                          "regainHp",       "regainNp",
        "regainStar",                  "gainStar",                        "avoidance",      "invincible",
        "upDefence",                   "upHate",                          "upTolerance",    "upToleranceSubstate",
        "upChagetd",                   "avoidState",                      "addMaxhp",       "subSelfdamage",
        "pierceInvincible",            "pierceDefence",                   "breakAvoidance", "upDamage",
        "upDamageIndividuality",       "upDamageIndividualityActiveonly", "shortenSkill",   "addIndividuality",
        "downCriticalRateDamageTaken", "upGrantInstantdeath",             "subState",
    };
    var has_ally_buff_effect = false;
    for (effects) |e| {
        if (e == .null or e != .object) continue;
        const t = try fieldStrOf(alloc, e, "type");
        const tgt = try fieldStrOf(alloc, e, "target");
        if (!inList(tgt, &ally_targets)) continue;
        var positive = inList(t, &positive_types);
        if (std.mem.eql(u8, t, "subState") and isEnemyTarget(tgt)) positive = false;
        if (std.mem.startsWith(u8, t, "down") and !std.mem.eql(u8, t, "downCriticalRateDamageTaken")) positive = false;
        if (std.mem.eql(u8, t, "lossHpSafe")) positive = false;
        if (positive) has_ally_buff_effect = true;
    }
    if (has_ally_buff_effect or detailAllyBuffMatch(detail)) flags |= NP_ALLY_BUFF;

    var has_enemy_debuff_effect = false;
    const control_types = [_][]const u8{ "donotAct", "donotNoble", "donotSkill", "instantDeath", "delayNpturn", "reduceHp" };
    for (effects) |e| {
        if (e == .null or e != .object) continue;
        const t = try fieldStrOf(alloc, e, "type");
        const tgt = try fieldStrOf(alloc, e, "target");
        if (!isEnemyTarget(tgt)) continue;
        if (std.mem.startsWith(u8, t, "down") or inList(t, &control_types)) has_enemy_debuff_effect = true;
    }
    if (has_enemy_debuff_effect or try detailEnemyContextMatch(alloc, detail, npDebuffPred)) flags |= NP_ENEMY_DEBUFF;

    return .{
        .np_type = np_type,
        .np_color = np_color,
        .np_mult1 = mult1,
        .np_mult5 = mult5,
        .np_flags = flags,
        .detail = detail,
    };
}

fn isDamageEffectType(t: []const u8) bool {
    return std.mem.eql(u8, t, "damageNp") or std.mem.eql(u8, t, "damageNpPierce") or std.mem.eql(u8, t, "damageNpIndividual");
}

fn detailAllyBuffMatch(detail: []const u8) bool {
    const excl = [_][]const u8{ "。", "\n", "＋" };
    const prefix_ally = [_][]const u8{ "己方", "味方", "自身", "我方", "除自身以外" };
    const after_prefix = [_][]const u8{
        "提升",
        "アップ",
        "增加",
        "回復",
        "回复",
        "獲得",
        "获得",
    };
    // 己方...提升/回复等
    if (gapMatch(detail, &prefix_ally, &excl, 28, &after_prefix)) return true;
    if (chainMatch(detail, &prefix_ally, &excl, 28, &.{"付与"}, &excl, 8, &.{ "无敌", "回避", "毅力", "必中", "贯通", "无视防御", "弱化无效", "强化解除耐性", "伤害减免", "充能阶段" })) return true;
    if (gapMatch(detail, &.{ "每回合", "毎ターン" }, &excl, 12, &.{ "回复", "回復", "获得", "獲得" })) return true;
    if (gapMatch(detail, &.{"宝具值"}, &excl, 8, &.{ "增加", "回充" })) return true;
    if (gapMatch(detail, &.{"NP"}, &excl, 8, &.{"増や"})) return true;
    if (gapMatch(detail, &.{"生命值"}, &excl, 0, &.{ "大幅回复", "小幅回复", "大幅回復", "小幅回復", "回复", "回復" })) {
        // 上面的精确形式有限，直接做专用扫描。
    }
    if (lifeReplyMatch(detail)) return true;
    if (gapMatch(detail, &.{"回复"}, &excl, 6, &.{"生命值"})) return true;
    if (gapMatch(detail, &.{"解除"}, &excl, 12, &.{"弱化"})) return true;
    if (containsAny(detail, &.{
        "技能冷却减少",
        "スキルチャージを",
        "无敌状态",
        "回避状态",
        "毅力状态",
        "必中状态",
        "弱化无效状态",
        "对肃正防御",
        "被伤害减免",
        "伤害减免",
        "攻击力提升",
        "防御力提升",
        "宝具威力提升",
        "暴击威力提升",
        "暴击星集中度提升",
    })) return true;
    if (gapMatch(detail, &.{"最大生命值"}, &excl, 6, &.{"提升"})) return true;
    if (gapMatch(detail, &.{"暴击星掉落率"}, &excl, 6, &.{"提升"})) return true;
    if (gapMatch(detail, &.{"获得"}, &excl, 8, &.{"暴击星"})) return true;
    if (gapMatch(detail, &.{"スター"}, &excl, 8, &.{"獲得"})) return true;
    if (gapMatch(detail, &.{"每回合"}, &excl, 10, &.{"暴击星"})) return true;
    return false;
}

fn lifeReplyMatch(s: []const u8) bool {
    // 生命值(?:大幅|小幅)?(?:回复|回復)
    var search: usize = 0;
    while (std.mem.indexOfPos(u8, s, search, "生命值")) |pos| {
        var idx = pos + "生命值".len;
        if (std.mem.startsWith(u8, s[idx..], "大幅")) {
            idx += "大幅".len;
        } else if (std.mem.startsWith(u8, s[idx..], "小幅")) {
            idx += "小幅".len;
        }
        if (std.mem.startsWith(u8, s[idx..], "回复") or std.mem.startsWith(u8, s[idx..], "回復")) return true;
        search = pos + 1;
    }
    return false;
}

fn loadServantListRarity(alloc: std.mem.Allocator, io: std.Io) !std.AutoHashMap(i64, i64) {
    var map = std.AutoHashMap(i64, i64).init(alloc);
    const text = tc.readFileAlloc(alloc, io, servant_list_path, 64 * 1024 * 1024) catch return map;
    const lines = try tc.splitLines(alloc, text);
    if (lines.items.len <= 1) return map;
    for (lines.items[1..]) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r\n");
        if (line.len == 0) continue;
        var cols: [16][]const u8 = undefined;
        var n: usize = 0;
        var it = std.mem.splitScalar(u8, line, '\t');
        while (it.next()) |c| {
            if (n < cols.len) cols[n] = c;
            n += 1;
        }
        if (n < 5) continue;
        const cno = parseIntPrefix(cols[1]) orelse continue;
        const rarity = parseIntPrefix(cols[4]) orelse continue;
        if (cno > 0 and !map.contains(cno)) try map.put(cno, rarity);
    }
    return map;
}

fn parseIntPrefix(s: []const u8) ?i64 {
    const t = std.mem.trim(u8, s, " \t\r\n");
    if (t.len == 0) return null;
    var i: usize = 0;
    var neg = false;
    if (t[0] == '-') {
        neg = true;
        i = 1;
    }
    const start = i;
    while (i < t.len and t[i] >= '0' and t[i] <= '9') i += 1;
    if (i == start) return null;
    const v = std.fmt.parseInt(i64, t[start..i], 10) catch return null;
    return if (neg) -v else v;
}

const OutRow = struct { id: i64, cells: []const []const u8 };

fn jsStringEq(a: tc.Value, b: tc.Value) bool {
    return switch (a) {
        .string => |s| switch (b) {
            .string => |t| std.mem.eql(u8, s, t),
            else => false,
        },
        else => false,
    };
}

fn buildBattleMeta(
    alloc: std.mem.Allocator,
    catalog: tc.Value,
    servant_rarity: *const std.AutoHashMap(i64, i64),
    errors: *std.ArrayList([]const u8),
) !struct { rows: []OutRow, missing_variant_servants: usize } {
    var servants: std.ArrayList(tc.Value) = .empty;
    if (tc.field(catalog, "servants")) |sv| {
        if (tc.jArr(sv)) |arr| {
            for (arr.items) |s| {
                const cno = tc.toF64(tc.field(s, "collectionNo") orelse tc.Value{ .null = {} }) orelse 0;
                if (cno > 0) try servants.append(alloc, s);
            }
        }
    }
    std.mem.sort(tc.Value, servants.items, {}, struct {
        fn lt(_: void, a: tc.Value, b: tc.Value) bool {
            const av = tc.toF64(tc.field(a, "collectionNo") orelse tc.Value{ .null = {} }) orelse 0;
            const bv = tc.toF64(tc.field(b, "collectionNo") orelse tc.Value{ .null = {} }) orelse 0;
            return av < bv;
        }
    }.lt);

    var rows: std.ArrayList(OutRow) = .empty;
    var seen_ids = std.AutoHashMap(i64, void).init(alloc);
    var missing_variant_servants: usize = 0;

    for (servants.items) |s| {
        const cno_f = tc.toF64(tc.field(s, "collectionNo") orelse tc.Value{ .null = {} }) orelse 0;
        const id: i64 = @intFromFloat(@trunc(cno_f));
        if (seen_ids.contains(id)) {
            try errors.append(alloc, try std.fmt.allocPrint(alloc, "battlemeta: duplicate collectionNo {d}", .{id}));
        }
        try seen_ids.put(id, {});

        var atk: i64 = 7000;
        var atk_set = false;
        if (tc.field(s, "combat")) |combat| {
            if (tc.jObj(combat) != null) {
                if (tc.field(combat, "atkMax")) |av| {
                    if (av != .null) {
                        if (tc.toF64(av)) |af| {
                            if (std.math.isFinite(af)) {
                                atk = @intFromFloat(@trunc(af));
                                atk_set = true;
                            }
                        }
                    }
                }
            }
        }
        if (!atk_set) {
            const rarity: i64 = blk: {
                if (tc.field(s, "rarity")) |rv| {
                    if (rv != .null) {
                        const rf = tc.toF64(rv) orelse 4;
                        if (std.math.isFinite(rf)) break :blk @intFromFloat(@trunc(rf));
                    }
                }
                break :blk servant_rarity.get(id) orelse 4;
            };
            atk = if (rarity == 5) 11200 else if (rarity == 4) 9300 else 7000;
        }

        const np = try analyzeNp(alloc, s);
        var skill_metas: [3]SkillMeta = undefined;
        for (0..3) |i| {
            const slot: i64 = @intCast(i + 1);
            const v = pickLatestSkillVariant(s, slot);
            if (v == null) missing_variant_servants += 1;
            skill_metas[i] = try analyzeSkill(alloc, v);
        }

        var cells: std.ArrayList([]const u8) = .empty;
        try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{id}));
        try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{atk}));
        try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{np.np_type}));
        try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{np.np_color}));
        try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{np.np_mult1}));
        try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{np.np_mult5}));
        try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{np.np_flags}));
        for (skill_metas) |sk| {
            try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{sk.tags}));
            try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{sk.charge}));
            try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{sk.cd}));
            try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{sk.target}));
            try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{sk.opt_count}));
            try cells.append(alloc, sk.opt_kinds);
            try cells.append(alloc, try numString(alloc, sk.turns));
            try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{sk.min_np}));
        }
        try rows.append(alloc, .{ .id = id, .cells = try cells.toOwnedSlice(alloc) });
    }
    return .{ .rows = try rows.toOwnedSlice(alloc), .missing_variant_servants = missing_variant_servants };
}

fn buildMysticCodes(
    alloc: std.mem.Allocator,
    catalog: tc.Value,
    mc_data: tc.Value,
    errors: *std.ArrayList([]const u8),
) ![]OutRow {
    var data_by_id = std.AutoHashMap(i64, tc.Value).init(alloc);
    if (tc.field(mc_data, "mysticCodes")) |mv| {
        if (tc.jArr(mv)) |arr| {
            for (arr.items) |entry| {
                if (entry == .null or entry != .object) continue;
                if (tc.field(entry, "id")) |idv| {
                    if (idv != .null) {
                        if (tc.toF64(idv)) |idf| {
                            if (std.math.isFinite(idf)) try data_by_id.put(@intFromFloat(@trunc(idf)), entry);
                        }
                    }
                }
            }
        }
    }
    var mcs: std.ArrayList(tc.Value) = .empty;
    if (tc.field(catalog, "mysticCodes")) |mv| {
        if (tc.jArr(mv)) |arr| try mcs.appendSlice(alloc, arr.items);
    }
    std.mem.sort(tc.Value, mcs.items, {}, struct {
        fn lt(_: void, a: tc.Value, b: tc.Value) bool {
            const av = tc.toF64(tc.field(a, "id") orelse tc.Value{ .null = {} }) orelse 0;
            const bv = tc.toF64(tc.field(b, "id") orelse tc.Value{ .null = {} }) orelse 0;
            return av < bv;
        }
    }.lt);

    var rows: std.ArrayList(OutRow) = .empty;
    var seen_ids = std.AutoHashMap(i64, void).init(alloc);
    for (mcs.items) |mc| {
        const id_f = tc.toF64(tc.field(mc, "id") orelse tc.Value{ .null = {} }) orelse 0;
        const id: i64 = @intFromFloat(@trunc(id_f));
        if (seen_ids.contains(id)) try errors.append(alloc, try std.fmt.allocPrint(alloc, "mysticcode: duplicate id {d}", .{id}));
        try seen_ids.put(id, {});

        var name_raw: []const u8 = "";
        if (tc.field(mc, "name")) |nv| {
            if (nv != .null) name_raw = try strOf(alloc, nv) else if (tc.field(mc, "nameJp")) |nj| {
                if (nj != .null) name_raw = try strOf(alloc, nj);
            }
        } else if (tc.field(mc, "nameJp")) |nj| {
            if (nj != .null) name_raw = try strOf(alloc, nj);
        }
        const name = try cleanField(alloc, name_raw);
        const order_change: i64 = if (blk: {
            if (tc.field(mc, "orderChange")) |ov| break :blk truthyVal(ov);
            break :blk false;
        }) 1 else 0;
        const fallback_image = blk: {
            if (tc.field(mc, "image")) |iv| {
                if (iv != .null) break :blk try cleanField(alloc, try strOf(alloc, iv));
            }
            break :blk "";
        };
        const d = data_by_id.get(id);
        const male_icon = if (d) |de| blk: {
            if (tc.field(de, "maleImageId")) |iv| {
                if (iv != .null) break :blk try fmtIcon(alloc, try strOf(alloc, iv));
            }
            break :blk fallback_image;
        } else fallback_image;
        const female_icon = if (d) |de| blk: {
            if (tc.field(de, "femaleImageId")) |iv| {
                if (iv != .null) break :blk try fmtIcon(alloc, try strOf(alloc, iv));
            }
            break :blk fallback_image;
        } else fallback_image;
        if (male_icon.len == 0) try errors.append(alloc, try std.fmt.allocPrint(alloc, "mysticcode: missing male icon for id {d}", .{id}));
        if (female_icon.len == 0) try errors.append(alloc, try std.fmt.allocPrint(alloc, "mysticcode: missing female icon for id {d}", .{id}));

        var cells: std.ArrayList([]const u8) = .empty;
        try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{id}));
        try cells.append(alloc, name);
        try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{order_change}));
        try cells.append(alloc, male_icon);
        try cells.append(alloc, female_icon);

        var base_skills: []const tc.Value = &.{};
        if (tc.field(mc, "skills")) |sv| {
            if (tc.jArr(sv)) |arr| base_skills = arr.items;
        }
        for (1..4) |slot_usize| {
            const slot: i64 = @intCast(slot_usize);
            var skill: ?tc.Value = null;
            for (base_skills) |sk| {
                if (sk == .null or sk != .object) continue;
                if (tc.fieldF64(sk, "num")) |numf| {
                    if (numf == @as(f64, @floatFromInt(slot))) skill = sk;
                }
            }
            var meta = SkillMeta{};
            if (skill) |sk| {
                meta = try analyzeSkill(alloc, sk);
            } else {
                try errors.append(alloc, try std.fmt.allocPrint(alloc, "mysticcode: id {d} missing skill slot {d}", .{ id, slot }));
                meta = try analyzeSkill(alloc, null);
            }
            try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{meta.tags}));
            try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{meta.charge}));
            try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{meta.cd}));
            try cells.append(alloc, try std.fmt.allocPrint(alloc, "{d}", .{meta.target}));
        }
        try rows.append(alloc, .{ .id = id, .cells = try cells.toOwnedSlice(alloc) });
    }
    if (rows.items.len != 28) try errors.append(alloc, try std.fmt.allocPrint(alloc, "mysticcode: expected 28 rows, got {d}", .{rows.items.len}));
    return rows.toOwnedSlice(alloc);
}

fn truthyVal(v: tc.Value) bool {
    return switch (v) {
        .null => false,
        .bool => |b| b,
        .integer => |i| i != 0,
        .float => |f| f != 0,
        .number_string => |s| !std.mem.eql(u8, s, "0"),
        .string => |s| s.len > 0,
        .array => |a| a.items.len > 0,
        .object => |o| o.count() > 0,
    };
}

fn fmtIcon(alloc: std.mem.Allocator, image_s: []const u8) ![]const u8 {
    const t = std.mem.trim(u8, image_s, " \t\r\n");
    const n = parseIntPrefix(t) orelse 0;
    const num_s = try std.fmt.allocPrint(alloc, "{d}", .{n});
    var padded: []const u8 = num_s;
    if (num_s.len < 5) {
        const buf = try alloc.alloc(u8, 5);
        @memset(buf[0 .. 5 - num_s.len], '0');
        @memcpy(buf[5 - num_s.len ..], num_s);
        padded = buf;
    }
    return std.fmt.allocPrint(alloc, "mystic_codes/masterequip{s}.png", .{padded});
}

fn validateAndWrite(
    alloc: std.mem.Allocator,
    io: std.Io,
    out_path: []const u8,
    header: []const []const u8,
    rows: []OutRow,
    label: []const u8,
    errors: *std.ArrayList([]const u8),
) !struct { data_rows: usize, col_errors: usize } {
    var content: std.ArrayList(u8) = .empty;
    for (header, 0..) |h, i| {
        if (i > 0) try content.append(alloc, '\t');
        try content.appendSlice(alloc, h);
    }
    try content.append(alloc, '\n');
    for (rows) |r| {
        if (r.cells.len != header.len) {
            try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: row has {d} cols, expected {d}", .{ label, r.cells.len, header.len }));
        }
        for (r.cells, 0..) |c, i| {
            if (i > 0) try content.append(alloc, '\t');
            if (std.mem.indexOfAny(u8, c, "\t\n\r") != null) {
                try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: cell contains tab/newline", .{label}));
            }
            try content.appendSlice(alloc, c);
        }
        try content.append(alloc, '\n');
    }
    try tc.writeFile(io, out_path, content.items);
    const read_back = try tc.readFileAlloc(alloc, io, out_path, 128 * 1024 * 1024);
    const lines = try tc.splitLines(alloc, read_back);
    var col_errors: usize = 0;
    var line_count: usize = 0;
    for (lines.items) |l| {
        if (l.len == 0) continue;
        line_count += 1;
        var cols: usize = 1;
        for (l) |c| {
            if (c == '\t') cols += 1;
        }
        if (cols != header.len) {
            col_errors += 1;
            try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: line {d} has {d} cols, expected {d}", .{ label, line_count, cols, header.len }));
        }
    }
    return .{ .data_rows = if (line_count > 0) line_count - 1 else 0, .col_errors = col_errors };
}

pub fn main(init: std.process.Init) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    const io = init.io;

    const catalog_path = tc.envOr(init, "AUTOMATION_CATALOG", catalog_path_default);
    const mc_data_path = tc.envOr(init, "AUTOMATION_MC_DATA", mc_data_path_default);
    const catalog_raw = try tc.readFileAlloc(alloc, io, catalog_path, 256 * 1024 * 1024);
    const catalog = try tc.parseJson(alloc, catalog_raw);
    const mc_raw = try tc.readFileAlloc(alloc, io, mc_data_path, 64 * 1024 * 1024);
    const mc_data = try tc.parseJson(alloc, mc_raw);
    var servant_rarity = try loadServantListRarity(alloc, io);

    var errors: std.ArrayList([]const u8) = .empty;
    const battle = try buildBattleMeta(alloc, catalog, &servant_rarity, &errors);
    const mc_rows = try buildMysticCodes(alloc, catalog, mc_data, &errors);

    if (battle.rows.len < 450) {
        try errors.append(alloc, try std.fmt.allocPrint(alloc, "battlemeta: expected ~477 rows, got {d}", .{battle.rows.len}));
    }
    if (battle.missing_variant_servants > 0) {
        tc.printOut(alloc, io, "[info] servants with missing skillVariants slots: {d} (filled defaults cd=6,target=0,tags=0)\n", .{battle.missing_variant_servants});
    }

    const battle_result = try validateAndWrite(alloc, io, out_battlemeta, &skill_header, battle.rows, "battlemeta", &errors);
    const mc_result = try validateAndWrite(alloc, io, out_mysticcode, &mc_header, mc_rows, "mysticcode", &errors);

    tc.printOut(alloc, io, "{s}: {d} data rows x {d} cols (errors: {d})\n", .{ out_battlemeta, battle_result.data_rows, skill_header.len, battle_result.col_errors });
    tc.printOut(alloc, io, "{s}: {d} data rows x {d} cols (errors: {d})\n", .{ out_mysticcode, mc_result.data_rows, mc_header.len, mc_result.col_errors });

    if (errors.items.len > 0) {
        tc.printErr(alloc, io, "FAILED with {d} error(s):\n", .{errors.items.len});
        for (errors.items) |e| tc.printErr(alloc, io, "  - {s}\n", .{e});
        std.process.exit(1);
    }
    tc.printOut(alloc, io, "OK: battlemeta/mysticcode generated and validated (columns constant, ids unique, row counts sane).\n", .{});
}
