//! 内置热门编队库、御主礼装目录与编队最优战斗配置自动解析。
//!
//! 设计原则：
//!   - 热门编队数据内嵌于 `games/fgo/tables/preset_formations.json`（只读真源）；
//!   - 用户只选编队与御主服装，不暴露回合脚本/策略开关；
//!   - 运行期按「关卡攻略策略 > 显式 plan/skills > 编队内置最优配置 > 默认智能战斗」生效；
//!   - 阵容被用户手动改动或御主服装不支持换人时自动安全降级为通用智能战斗（fail-safe）。

const std = @import("std");
const api = @import("neo_fgo").api;
const context = @import("neo_fgo").context;
const asset_pack = @import("asset_pack.zig");
const battlemeta = @import("battlemeta.zig");
const battle_directive = @import("battle_directive.zig");
const formations = @import("formations.zig");
const tables = @import("tables.zig");
const team_mod = @import("team.zig");

const preset_formations_json = @embedFile("preset_formations_json");

var preset_dom_lock: std.atomic.Value(u8) = .init(0);
var preset_dom_ready: bool = false;
var preset_dom_arena: std.heap.ArenaAllocator = undefined;
var preset_dom_root: std.json.Value = .null;

fn getPresetDom() ?std.json.Value {
    while (preset_dom_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
    defer preset_dom_lock.store(0, .release);
    if (preset_dom_ready) return preset_dom_root;
    preset_dom_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    preset_dom_root = std.json.parseFromSliceLeaky(std.json.Value, preset_dom_arena.allocator(), preset_formations_json, .{}) catch {
        preset_dom_arena.deinit();
        return null;
    };
    preset_dom_ready = true;
    return preset_dom_root;
}

/// 直接返回内嵌热门编队库 JSON（GET /api/formations/presets）。
pub fn presetsJson() []const u8 {
    return preset_formations_json;
}

fn iconStem(path: []const u8) []const u8 {
    var base = path;
    if (std.mem.lastIndexOfScalar(u8, path, '/')) |idx| base = path[idx + 1 ..];
    if (std.mem.lastIndexOfScalar(u8, base, '\\')) |idx| base = base[idx + 1 ..];
    if (base.len >= 4 and std.ascii.eqlIgnoreCase(base[base.len - 4 ..], ".png")) {
        return base[0 .. base.len - 4];
    }
    return base;
}

/// 生成御主礼装图标模板名（供 TemplateStore.readRaw 使用），非法 ID 返回 null。
pub fn mysticCodeTemplateName(allocator: std.mem.Allocator, id_raw: []const u8, gender: []const u8) ?[]u8 {
    const id = std.fmt.parseInt(i32, std.mem.trim(u8, id_raw, " \t\r\n"), 10) catch return null;
    if (id <= 0) return null;
    const row = battlemeta.lookupMysticCode(id) orelse return null;
    const use_female = std.mem.eql(u8, gender, "female");
    const chosen = if (use_female and row.female_icon.len > 0) row.female_icon else row.male_icon;
    const stem = iconStem(chosen);
    if (stem.len == 0) return null;
    return std.fmt.allocPrint(allocator, "mystic_codes_cn/{s}", .{stem}) catch null;
}

fn writeSkillMetaJson(w: *std.Io.Writer, sk: battlemeta.SkillBattleMeta) !void {
    try w.print("{{\"tags\":{d},\"charge_np\":{d},\"cd\":{d},\"target_kind\":{d}}}", .{
        sk.tags,
        sk.charge_np,
        sk.cd,
        sk.target_kind,
    });
}

/// GET /api/catalog/mystic_codes（28 套御主服装元数据）。
pub fn mysticCodesCatalogJson(allocator: std.mem.Allocator, io: std.Io, templates_dir: []const u8) ![]u8 {
    const rows = battlemeta.getMysticCodes();
    var aw = try std.Io.Writer.Allocating.initCapacity(allocator, rows.len * 180 + 16);
    errdefer aw.deinit();
    const w = &aw.writer;
    try w.writeByte('[');
    for (rows, 0..) |row, i| {
        if (i > 0) try w.writeByte(',');
        const stem = iconStem(row.male_icon);
        var has_icon = false;
        if (stem.len > 0) {
            var key_buf: [96]u8 = undefined;
            if (std.fmt.bufPrint(&key_buf, "mystic_code/{s}", .{stem})) |key| {
                if (asset_pack.hasKey(io, templates_dir, .catalog_images, key)) has_icon = true;
            } else |_| {}
            if (!has_icon) {
                if (std.fmt.allocPrint(allocator, "{s}/mystic_codes_cn/{s}.png", .{ templates_dir, stem })) |p| {
                    defer allocator.free(p);
                    if (std.Io.Dir.cwd().openFile(io, p, .{})) |f| {
                        f.close(io);
                        has_icon = true;
                    } else |_| {}
                } else |_| {}
            }
        }
        try w.print("{{\"id\":{d},\"name\":\"", .{row.id});
        try api.writeJsonStringContent(w, row.name);
        try w.print("\",\"order_change\":{s},\"has_icon\":{s},\"skills\":[", .{
            if (row.order_change) "true" else "false",
            if (has_icon) "true" else "false",
        });
        for (row.skills, 0..) |sk, si| {
            if (si > 0) try w.writeByte(',');
            try writeSkillMetaJson(w, sk);
        }
        try w.writeAll("]}");
    }
    try w.writeAll("]\n");
    return aw.toOwnedSlice();
}

pub const ActiveBattleOverride = struct {
    preset_applied: bool = false,
    profile: ?battle_directive.BattleProfile = null,
};

fn parseTargetMode(raw: []const u8) ?battle_directive.TargetMode {
    if (std.mem.eql(u8, raw, "auto")) return .auto;
    if (std.mem.eql(u8, raw, "multi_class_sweep")) return .multi_class_sweep;
    if (std.mem.eql(u8, raw, "adds_first")) return .adds_first;
    if (std.mem.eql(u8, raw, "focus_boss_first")) return .focus_boss_first;
    if (std.mem.eql(u8, raw, "rush_break")) return .rush_break;
    if (std.mem.eql(u8, raw, "stall_survive")) return .stall_survive;
    return null;
}

fn findPresetObject(root: std.json.Value, preset_id: []const u8) ?std.json.ObjectMap {
    if (root != .object) return null;
    const arr = root.object.get("presets") orelse return null;
    if (arr != .array) return null;
    for (arr.array.items) |item| {
        if (item != .object) continue;
        const idv = item.object.get("id") orelse continue;
        if (idv == .string and std.mem.eql(u8, idv.string, preset_id)) return item.object;
    }
    return null;
}

fn collectionNoForServantId(srows: []const tables.ServantListRow, id_str: []const u8) i32 {
    if (id_str.len == 0) return 0;
    if (tables.lookupServantListById(id_str)) |r| return r.collection_no;
    if (tables.findServantListById(srows, id_str)) |r| return r.collection_no;
    return 0;
}

fn presetMatchesTeam(
    preset_obj: std.json.ObjectMap,
    saved: *const formations.OwnedFormation,
    tc: *const team_mod.TeamProfile,
    srows: []const tables.ServantListRow,
) bool {
    const slots_v = preset_obj.get("slots") orelse return false;
    if (slots_v != .array) return false;
    var req: [formations.slot_count]i32 = @splat(0);
    var req_len: usize = 0;
    for (slots_v.array.items) |sv| {
        if (sv != .object) continue;
        const is_sup = if (sv.object.get("support")) |bv| (bv == .bool and bv.bool) else false;
        if (is_sup) continue;
        const sid_str = if (sv.object.get("servant_id")) |v| (if (v == .string) v.string else "") else "";
        const col = collectionNoForServantId(srows, sid_str);
        if (col > 0 and req_len < req.len) {
            req[req_len] = col;
            req_len += 1;
        }
    }
    if (req_len == 0) return false;

    // 优先用战斗确认页实际识别到的己方从者比对（集合匹配，允许前排调整顺序）。
    var actual: [formations.slot_count]i32 = @splat(0);
    var actual_len: usize = 0;
    var detected_any = false;
    for (0..formations.slot_count) |i| {
        if (tc.support_slot >= 0 and @as(usize, @intCast(tc.support_slot)) == i) continue;
        if (tc.servant_ids[i] > 0) {
            detected_any = true;
            actual[actual_len] = tc.servant_ids[i];
            actual_len += 1;
        }
    }
    if (!detected_any) {
        for (saved.slots) |sl| {
            if (sl.support) continue;
            const col = collectionNoForServantId(srows, sl.servant());
            if (col > 0 and actual_len < actual.len) {
                actual[actual_len] = col;
                actual_len += 1;
            }
        }
    }
    // 每个预设必需的己方从者都必须在当前阵容中；避免用户改掉核心从者后仍误套用预设。
    for (req[0..req_len]) |want| {
        var found = false;
        for (actual[0..actual_len]) |have| {
            if (have == want) {
                found = true;
                break;
            }
        }
        if (!found) return false;
    }
    return true;
}

fn activeSlotNumber(tc: *const team_mod.TeamProfile, formation_id: []const u8) ?u8 {
    if (tc.formation_slot >= 1 and tc.formation_slot < formations.smart_slot) return tc.formation_slot;
    if (tc.team_index >= 0 and tc.team_index < @as(i32, formations.smart_slot - 1)) {
        return @intCast(tc.team_index + 1);
    }
    const t = std.mem.trim(u8, formation_id, " \t\r\n");
    if (t.len > 0) {
        if (std.fmt.parseInt(u8, t, 10)) |v| {
            if (v >= 1 and v < formations.smart_slot) return v;
        } else |_| {}
    }
    return null;
}

fn logMysticCodeMismatch(ctx: *context.Context, expected_id: i32, actual_id: i32) void {
    const exp_name = if (battlemeta.lookupMysticCode(expected_id)) |m| m.name else "未知礼装";
    const act_name = if (battlemeta.lookupMysticCode(actual_id)) |m| m.name else "未知礼装";
    ctx.logf("warn", "御主服装与编队配置不一致：编队期望「{s}」({d})，游戏当前穿着「{s}」({d})，将按实际服装自适应战斗", .{
        exp_name, expected_id, act_name, actual_id,
    });
}

/// 核对当前编队的御主服装，并在无关卡策略覆盖时自动挂载编队内置最优战斗配置。
/// 不改变显式关卡策略与手动 plan/skills 模式。
pub fn applyActiveFormationPreset(
    ctx: *context.Context,
    formation_id: []const u8,
    has_quest_rule: bool,
    is_forced_npc: bool,
    directive: *battle_directive.BattleDirective,
) ActiveBattleOverride {
    var out = ActiveBattleOverride{};
    const alloc = ctx.deps.allocator;
    const tc = team_mod.cache(ctx);
    tc.swap_prefer_support_id = 0;
    tc.swap_min_stage = 0;

    const slot = activeSlotNumber(tc, formation_id) orelse return out;
    const cfg = formations.loadConfig(alloc, ctx.deps.io, null);
    const saved = cfg.getConst(slot) orelse return out;

    // 1) 御主服装一致性核对（即使存在关卡攻略也提醒，避免带错换人服）。
    const expected_mc = if (saved.mystic_code_id > 0) saved.mystic_code_id else tc.expected_mystic_code_id;
    const actual_mc = tc.mystic_code_id;
    if (expected_mc > 0 and actual_mc > 0 and expected_mc != actual_mc) {
        logMysticCodeMismatch(ctx, expected_mc, actual_mc);
    }

    // 2) 若有具体关卡攻略或强制 NPC 剧情，优先尊重关卡策略，不覆盖。
    if (has_quest_rule or is_forced_npc) return out;
    if (saved.preset_id_len == 0) return out;

    const root = getPresetDom() orelse return out;
    const preset_obj = findPresetObject(root, saved.presetIdSlice()) orelse return out;
    const srows = tables.getServantList();
    if (!presetMatchesTeam(preset_obj, saved, tc, srows)) {
        ctx.techLogf("info", "编队「{s}」当前阵容已偏离预设[{s}]，自动使用通用智能战斗", .{
            saved.nameSlice(), saved.presetIdSlice(),
        });
        return out;
    }

    const battle_v = preset_obj.get("battle") orelse return out;
    if (battle_v != .object) return out;
    const b = battle_v.object;

    const swap_required = if (preset_obj.get("swap_required")) |v| (v == .bool and v.bool) else false;
    var allow_swap_hint = true;
    if (swap_required and actual_mc > 0) {
        if (battlemeta.lookupMysticCode(actual_mc)) |mc| {
            if (!mc.order_change) {
                allow_swap_hint = false;
                ctx.logf("warn", "预设[{s}]需要换人服，但当前御主服装不支持换人，已跳过换人提示并自适应战斗", .{saved.presetIdSlice()});
            }
        }
    }

    if (b.get("profile")) |v| {
        if (v == .string) {
            if (std.mem.eql(u8, v.string, "safe")) {
                out.profile = .safe;
            } else if (std.mem.eql(u8, v.string, "fast")) {
                out.profile = .fast;
            }
        }
    }
    if (b.get("target_mode")) |v| {
        if (v == .string) {
            if (parseTargetMode(v.string)) |tm| directive.target_mode = tm;
        }
    }
    if (b.get("no_wave_hold")) |v| if (v == .bool) {
        directive.no_wave_hold = v.bool;
    };
    if (b.get("prefer_arts_charge")) |v| if (v == .bool) {
        directive.prefer_arts_charge = v.bool;
    };
    if (b.get("prefer_same_color_chain")) |v| if (v == .bool) {
        directive.prefer_same_color_chain = v.bool;
    };
    if (b.get("sync_buff_with_np")) |v| if (v == .bool) {
        directive.sync_buff_with_np = v.bool;
    };
    if (b.get("protect_support")) |v| if (v == .bool) {
        directive.protect_support = v.bool;
    };
    if (b.get("allow_support_np")) |v| if (v == .bool) {
        directive.allow_support_np = v.bool;
    };
    if (b.get("focus_danger_np")) |v| if (v == .bool) {
        directive.focus_danger_np = v.bool;
    };
    if (allow_swap_hint) {
        if (b.get("swap_support_id")) |v| {
            if (v == .integer and v.integer > 0 and v.integer <= 99999) {
                tc.swap_prefer_support_id = @intCast(v.integer);
            }
        }
        if (b.get("swap_min_stage")) |v| {
            if (v == .integer and v.integer >= 1 and v.integer <= 9) {
                tc.swap_min_stage = v.integer;
            }
        }
    }
    const pname = if (preset_obj.get("name")) |v| (if (v == .string) v.string else saved.presetIdSlice()) else saved.presetIdSlice();
    ctx.techLogf("info", "自动启用编队最优策略[{s}]：profile={s} mode={s} swap_sup={d} min_stage={d}", .{
        pname,
        if (out.profile) |p| @tagName(p) else "default",
        @tagName(directive.target_mode),
        tc.swap_prefer_support_id,
        tc.swap_min_stage,
    });
    out.preset_applied = true;
    return out;
}
