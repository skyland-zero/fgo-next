//! 关卡战斗策略数据结构与 JSON 解析/校验（TS 策略产物与 Zig 战斗执行层之间的契约）。
//! 静态规则与 onBattleStart/onWaveStart/onTurn hook 均只输出受校验的 DirectivePatch / BattleDirective 字段。

const std = @import("std");

pub const TargetMode = enum {
    /// 默认：单体宝具按期望伤害选优，多怪优势收残，单怪打高血。
    auto,
    /// 多职阶混编：严选主 C 克制与危险值集火，避免均摊伤害。
    multi_class_sweep,
    /// 先清从属/部位/核心/小怪再打主目标。
    adds_first,
    /// 优先集火最高血主目标。
    focus_boss_first,
    /// 限时/破血条竞速。
    rush_break,
    /// 耐久撑回合。
    stall_survive,
};

pub const StageOverride = struct {
    stage: i64 = 0,
    target_mode: TargetMode = .auto,
    force_safe: ?bool = null,
    prefer_arts_charge: ?bool = null,
    no_wave_hold: ?bool = null,
    allow_support_np: ?bool = null,
    detect_immortal_boss: ?bool = null,
    focus_danger_np: ?bool = null,
    avoid_aoe_when_adds: ?bool = null,
    focus_immortal_for_guts: ?bool = null,
    prefer_same_color_chain: ?bool = null,
    protect_support: ?bool = null,
    max_skills_per_turn: ?u8 = null,
    hold_np_turns: ?u8 = null,
    avoid_buff_skills: ?bool = null,
    disable_master_skills: ?bool = null,
    buff_remove_on_boss: ?bool = null,
    sync_buff_with_np: ?bool = null,
    card_combo: ?[]const u8 = null,
};

pub const RuleVariant = struct {
    min_enemy_hp: i64 = 0,
    max_enemy_hp: i64 = 0,
    min_enemies: u8 = 0,
    max_enemies: u8 = 0,
    target_mode: ?TargetMode = null,
    force_safe: ?bool = null,
    prefer_arts_charge: ?bool = null,
    no_wave_hold: ?bool = null,
    allow_support_np: ?bool = null,
    detect_immortal_boss: ?bool = null,
    focus_danger_np: ?bool = null,
    avoid_aoe_when_adds: ?bool = null,
    focus_immortal_for_guts: ?bool = null,
    prefer_same_color_chain: ?bool = null,
    protect_support: ?bool = null,
    max_skills_per_turn: ?u8 = null,
    hold_np_turns: ?u8 = null,
    avoid_buff_skills: ?bool = null,
    disable_master_skills: ?bool = null,
    buff_remove_on_boss: ?bool = null,
    sync_buff_with_np: ?bool = null,
    card_combo: ?[]const u8 = null,
    limited_mystic_code: ?[]const u8 = null,
    name: []const u8 = "",
};

pub const BattleDirective = struct {
    target_mode: TargetMode = .auto,
    force_safe: bool = false,
    prefer_arts_charge: bool = false,
    no_wave_hold: bool = false,
    allow_support_np: bool = false,
    detect_immortal_boss: bool = false,
    focus_danger_np: bool = false,
    avoid_aoe_when_adds: bool = false,
    focus_immortal_for_guts: bool = false,
    prefer_same_color_chain: bool = false,
    protect_support: bool = false,
    max_skills_per_turn: u8 = 0,
    hold_np_turns: u8 = 0,
    avoid_buff_skills: bool = false,
    disable_master_skills: bool = false,
    buff_remove_on_boss: bool = false,
    sync_buff_with_np: bool = false,
    card_combo: []const u8 = "",
    name_priority: []const []const u8 = &.{},
    limited_mystic_code: []const u8 = "",
    variants: []const RuleVariant = &.{},
    stage_overrides: []const StageOverride = &.{},
    guide_category: []const u8 = "",
    guide_name: []const u8 = "",
    guide_status: []const u8 = "",
    guide_source: []const u8 = "",
    guide_notes: []const u8 = "",
};

/// hook 返回/静态规则可覆盖字段；未设置(null)表示不改。
pub const DirectivePatch = struct {
    target_mode: ?TargetMode = null,
    force_safe: ?bool = null,
    prefer_arts_charge: ?bool = null,
    no_wave_hold: ?bool = null,
    allow_support_np: ?bool = null,
    detect_immortal_boss: ?bool = null,
    focus_danger_np: ?bool = null,
    avoid_aoe_when_adds: ?bool = null,
    focus_immortal_for_guts: ?bool = null,
    prefer_same_color_chain: ?bool = null,
    protect_support: ?bool = null,
    max_skills_per_turn: ?u8 = null,
    hold_np_turns: ?u8 = null,
    avoid_buff_skills: ?bool = null,
    disable_master_skills: ?bool = null,
    buff_remove_on_boss: ?bool = null,
    sync_buff_with_np: ?bool = null,
    card_combo: ?[]const u8 = null,
    name_priority: ?[]const []const u8 = null,
    limited_mystic_code: ?[]const u8 = null,
};

pub const SmartFormation = struct {
    servants: []const []const u8 = &.{},
    equips: []const []const u8 = &.{},
    no_support: bool = false,
};

pub const HookFlags = struct {
    on_battle_start: bool = false,
    on_wave_start: bool = false,
    on_turn: bool = false,
};

pub const QuestRule = struct {
    category: []const u8 = "general",
    keys: []const []const u8 = &.{},
    name: []const u8 = "",
    target_mode: TargetMode = .auto,
    force_safe: bool = true,
    prefer_arts_charge: bool = false,
    no_wave_hold: bool = false,
    allow_support_np: bool = false,
    detect_immortal_boss: bool = false,
    focus_danger_np: bool = false,
    avoid_aoe_when_adds: bool = false,
    focus_immortal_for_guts: bool = false,
    prefer_same_color_chain: bool = false,
    protect_support: bool = false,
    max_skills_per_turn: u8 = 0,
    hold_np_turns: u8 = 0,
    avoid_buff_skills: bool = false,
    disable_master_skills: bool = false,
    buff_remove_on_boss: bool = false,
    sync_buff_with_np: bool = false,
    card_combo: []const u8 = "",
    limited_mystic_code: []const u8 = "",
    name_priority: []const []const u8 = &.{},
    support_servant_id: i32 = 0,
    support_template: []const u8 = "",
    support_force_npc: bool = false,
    variants: []const RuleVariant = &.{},
    stage_overrides: []const StageOverride = &.{},
    formation: SmartFormation = .{},
    formation_skip: bool = false,
    status: []const u8 = "",
    source: []const u8 = "",
    notes: []const u8 = "",
};

pub const ParsedRule = struct {
    id: []const u8 = "",
    rule: QuestRule = .{},
    hooks: HookFlags = .{},
};

pub const ParseError = error{ InvalidStrategyData, OutOfMemory };

pub const Diag = struct {
    buf: [256]u8 = undefined,
    len: usize = 0,

    pub fn set(self: *Diag, comptime fmt: []const u8, args: anytype) void {
        const s = std.fmt.bufPrint(&self.buf, fmt, args) catch self.buf[0..0];
        self.len = s.len;
    }

    pub fn text(self: *const Diag) []const u8 {
        return self.buf[0..self.len];
    }
};

const max_formation_slots: usize = 5;
const max_formation_id_len: usize = 24;
const max_name_priority: usize = 16;

fn invalid(diag: *Diag, comptime fmt: []const u8, args: anytype) ParseError {
    diag.set(fmt, args);
    return error.InvalidStrategyData;
}

fn parseMode(raw: []const u8) ?TargetMode {
    if (raw.len == 0) return .auto;
    return std.meta.stringToEnum(TargetMode, raw);
}

fn dupeStr(a: std.mem.Allocator, val: std.json.Value, field: []const u8, diag: *Diag) ParseError![]const u8 {
    if (val != .string) return invalid(diag, "{s} 必须是字符串", .{field});
    return a.dupe(u8, val.string) catch return error.OutOfMemory;
}

fn parseStringArray(a: std.mem.Allocator, val: std.json.Value, field: []const u8, diag: *Diag, non_empty_items: bool, max_items: usize) ParseError![]const []const u8 {
    if (val != .array) return invalid(diag, "{s} 必须是字符串数组", .{field});
    const items = val.array.items;
    if (items.len > max_items) return invalid(diag, "{s} 条目过多", .{field});
    var out = try a.alloc([]const u8, items.len);
    for (items, 0..) |it, i| {
        if (it != .string) return invalid(diag, "{s}[{d}] 必须是字符串", .{ field, i });
        if (non_empty_items and it.string.len == 0) return invalid(diag, "{s}[{d}] 不能为空", .{ field, i });
        if (it.string.len > 256) return invalid(diag, "{s}[{d}] 过长", .{ field, i });
        out[i] = a.dupe(u8, it.string) catch return error.OutOfMemory;
    }
    return out;
}

fn isValidFormationId(id: []const u8) bool {
    if (id.len == 0 or id.len > max_formation_id_len) return false;
    for (id) |c| {
        if (c < '0' or c > '9') return false;
    }
    return true;
}

fn parseFormation(a: std.mem.Allocator, val: std.json.Value, diag: *Diag) ParseError!SmartFormation {
    if (val == .null) return .{};
    if (val != .object) return invalid(diag, "formation 必须是对象或 null", .{});
    const obj = val.object;
    const servants_v = obj.get("servants") orelse return invalid(diag, "formation.servants 缺失", .{});
    if (servants_v != .array or servants_v.array.items.len > max_formation_slots) return invalid(diag, "formation.servants 必须是最多 5 个 ID 的数组", .{});
    var servants = try a.alloc([]const u8, servants_v.array.items.len);
    for (servants_v.array.items, 0..) |it, i| {
        if (it != .string or !isValidFormationId(it.string)) return invalid(diag, "formation.servants[{d}] 非法 ID", .{i});
        servants[i] = a.dupe(u8, it.string) catch return error.OutOfMemory;
    }
    var equips: []const []const u8 = &.{};
    if (obj.get("equips")) |eqv| {
        if (eqv != .null) {
            if (eqv != .array or eqv.array.items.len > max_formation_slots) return invalid(diag, "formation.equips 必须是最多 5 个 ID 的数组", .{});
            var eq = try a.alloc([]const u8, eqv.array.items.len);
            for (eqv.array.items, 0..) |it, i| {
                if (it != .string or !isValidFormationId(it.string)) return invalid(diag, "formation.equips[{d}] 非法 ID", .{i});
                eq[i] = a.dupe(u8, it.string) catch return error.OutOfMemory;
            }
            equips = eq;
        }
    }
    var no_support = false;
    if (obj.get("noSupport")) |v| {
        if (v != .null) {
            if (v != .bool) return invalid(diag, "formation.noSupport 必须是 bool", .{});
            no_support = v.bool;
        }
    }
    for (obj.keys()) |k| {
        if (!std.mem.eql(u8, k, "servants") and !std.mem.eql(u8, k, "equips") and !std.mem.eql(u8, k, "noSupport")) {
            return invalid(diag, "formation 含未知字段 {s}", .{k});
        }
    }
    return .{ .servants = servants, .equips = equips, .no_support = no_support };
}

fn setBoolField(p: *DirectivePatch, key: []const u8, b: bool) bool {
    if (std.mem.eql(u8, key, "force_safe")) { p.force_safe = b; return true; }
    if (std.mem.eql(u8, key, "prefer_arts_charge")) { p.prefer_arts_charge = b; return true; }
    if (std.mem.eql(u8, key, "no_wave_hold")) { p.no_wave_hold = b; return true; }
    if (std.mem.eql(u8, key, "allow_support_np")) { p.allow_support_np = b; return true; }
    if (std.mem.eql(u8, key, "detect_immortal_boss")) { p.detect_immortal_boss = b; return true; }
    if (std.mem.eql(u8, key, "focus_danger_np")) { p.focus_danger_np = b; return true; }
    if (std.mem.eql(u8, key, "avoid_aoe_when_adds")) { p.avoid_aoe_when_adds = b; return true; }
    if (std.mem.eql(u8, key, "focus_immortal_for_guts")) { p.focus_immortal_for_guts = b; return true; }
    if (std.mem.eql(u8, key, "prefer_same_color_chain")) { p.prefer_same_color_chain = b; return true; }
    if (std.mem.eql(u8, key, "protect_support")) { p.protect_support = b; return true; }
    if (std.mem.eql(u8, key, "avoid_buff_skills")) { p.avoid_buff_skills = b; return true; }
    if (std.mem.eql(u8, key, "disable_master_skills")) { p.disable_master_skills = b; return true; }
    if (std.mem.eql(u8, key, "buff_remove_on_boss")) { p.buff_remove_on_boss = b; return true; }
    if (std.mem.eql(u8, key, "sync_buff_with_np")) { p.sync_buff_with_np = b; return true; }
    return false;
}

fn applyDirectiveField(a: std.mem.Allocator, key: []const u8, val: std.json.Value, out: *DirectivePatch, diag: *Diag, allow_null: bool) ParseError!bool {
    if (val == .null) {
        if (!allow_null) return invalid(diag, "{s} 不能为 null", .{key});
        return isDirectiveKey(key);
    }
    if (std.mem.eql(u8, key, "target_mode")) {
        if (val != .string) return invalid(diag, "target_mode 必须是字符串", .{});
        out.target_mode = parseMode(val.string) orelse return invalid(diag, "target_mode 非法: {s}", .{val.string});
        return true;
    }
    if (val == .bool and setBoolField(out, key, val.bool)) return true;
    if (std.mem.eql(u8, key, "max_skills_per_turn") or std.mem.eql(u8, key, "hold_np_turns")) {
        if (val != .integer or val.integer < 0 or val.integer > 255) return invalid(diag, "{s} 必须是 0..255 整数", .{key});
        if (std.mem.eql(u8, key, "max_skills_per_turn")) out.max_skills_per_turn = @intCast(val.integer) else out.hold_np_turns = @intCast(val.integer);
        return true;
    }
    if (std.mem.eql(u8, key, "card_combo")) {
        if (val != .string) return invalid(diag, "card_combo 必须是字符串", .{});
        if (val.string.len != 0 and !isCardCombo(val.string)) return invalid(diag, "card_combo 必须是 3 位 0..2 色序或空串", .{});
        out.card_combo = a.dupe(u8, val.string) catch return error.OutOfMemory;
        return true;
    }
    if (std.mem.eql(u8, key, "limited_mystic_code")) {
        if (val != .string) return invalid(diag, "limited_mystic_code 必须是字符串", .{});
        if (val.string.len != 0 and !std.mem.eql(u8, val.string, "ares")) return invalid(diag, "limited_mystic_code 仅支持 ares 或空串", .{});
        out.limited_mystic_code = a.dupe(u8, val.string) catch return error.OutOfMemory;
        return true;
    }
    if (std.mem.eql(u8, key, "name_priority")) {
        out.name_priority = try parseStringArray(a, val, "name_priority", diag, true, max_name_priority);
        return true;
    }
    // 键是已知 bool 字段但类型错误时给出明确错误。
    if (isBoolKey(key)) return invalid(diag, "{s} 必须是 bool", .{key});
    return false;
}

fn isBoolKey(key: []const u8) bool {
    const keys = [_][]const u8{
        "force_safe", "prefer_arts_charge", "no_wave_hold", "allow_support_np", "detect_immortal_boss",
        "focus_danger_np", "avoid_aoe_when_adds", "focus_immortal_for_guts", "prefer_same_color_chain",
        "protect_support", "avoid_buff_skills", "disable_master_skills", "buff_remove_on_boss", "sync_buff_with_np",
    };
    for (keys) |k| {
        if (std.mem.eql(u8, key, k)) return true;
    }
    return false;
}

fn isDirectiveKey(key: []const u8) bool {
    if (std.mem.eql(u8, key, "target_mode") or std.mem.eql(u8, key, "max_skills_per_turn") or
        std.mem.eql(u8, key, "hold_np_turns") or std.mem.eql(u8, key, "card_combo") or
        std.mem.eql(u8, key, "limited_mystic_code") or std.mem.eql(u8, key, "name_priority")) return true;
    return isBoolKey(key);
}

fn isCardCombo(s: []const u8) bool {
    if (s.len != 3) return false;
    for (s) |c| {
        if (c < '0' or c > '2') return false;
    }
    return true;
}

fn getBoolDefault(obj: std.json.ObjectMap, key: []const u8, default: bool, diag: *Diag) ParseError!bool {
    const v = obj.get(key) orelse return default;
    if (v != .bool) return invalid(diag, "{s} 必须是 bool", .{key});
    return v.bool;
}

fn getU8Default(obj: std.json.ObjectMap, key: []const u8, default: u8, diag: *Diag) ParseError!u8 {
    const v = obj.get(key) orelse return default;
    if (v != .integer or v.integer < 0 or v.integer > 255) return invalid(diag, "{s} 必须是 0..255 整数", .{key});
    return @intCast(v.integer);
}

fn getStrDefault(a: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8, default: []const u8, diag: *Diag) ParseError![]const u8 {
    const v = obj.get(key) orelse return default;
    if (v != .string) return invalid(diag, "{s} 必须是字符串", .{key});
    if (v.string.len == 0) return "";
    return a.dupe(u8, v.string) catch return error.OutOfMemory;
}

fn parseVariant(a: std.mem.Allocator, val: std.json.Value, diag: *Diag) ParseError!RuleVariant {
    if (val != .object) return invalid(diag, "variants 数组元素必须是对象", .{});
    const obj = val.object;
    var out = RuleVariant{};
    var p = DirectivePatch{};
    for (obj.keys()) |k| {
        const v = obj.get(k).?;
        if (std.mem.eql(u8, k, "min_enemy_hp") or std.mem.eql(u8, k, "max_enemy_hp")) {
            if (v != .integer or v.integer < 0) return invalid(diag, "{s} 必须是 >=0 整数", .{k});
            if (std.mem.eql(u8, k, "min_enemy_hp")) out.min_enemy_hp = v.integer else out.max_enemy_hp = v.integer;
            continue;
        }
        if (std.mem.eql(u8, k, "min_enemies") or std.mem.eql(u8, k, "max_enemies")) {
            if (v != .integer or v.integer < 0 or v.integer > 6) return invalid(diag, "{s} 必须是 0..6 整数", .{k});
            if (std.mem.eql(u8, k, "min_enemies")) out.min_enemies = @intCast(v.integer) else out.max_enemies = @intCast(v.integer);
            continue;
        }
        if (std.mem.eql(u8, k, "name")) {
            if (v != .string) return invalid(diag, "variant.name 必须是字符串", .{});
            out.name = a.dupe(u8, v.string) catch return error.OutOfMemory;
            continue;
        }
        if (std.mem.eql(u8, k, "target_mode")) {
            if (v == .null) continue;
            if (v != .string) return invalid(diag, "variant.target_mode 必须是字符串", .{});
            out.target_mode = parseMode(v.string) orelse return invalid(diag, "variant.target_mode 非法", .{});
            continue;
        }
        const handled = try applyDirectiveField(a, k, v, &p, diag, true);
        if (!handled) return invalid(diag, "variants 含未知字段 {s}", .{k});
    }
    out.force_safe = p.force_safe;
    out.prefer_arts_charge = p.prefer_arts_charge;
    out.no_wave_hold = p.no_wave_hold;
    out.allow_support_np = p.allow_support_np;
    out.detect_immortal_boss = p.detect_immortal_boss;
    out.focus_danger_np = p.focus_danger_np;
    out.avoid_aoe_when_adds = p.avoid_aoe_when_adds;
    out.focus_immortal_for_guts = p.focus_immortal_for_guts;
    out.prefer_same_color_chain = p.prefer_same_color_chain;
    out.protect_support = p.protect_support;
    out.max_skills_per_turn = p.max_skills_per_turn;
    out.hold_np_turns = p.hold_np_turns;
    out.avoid_buff_skills = p.avoid_buff_skills;
    out.disable_master_skills = p.disable_master_skills;
    out.buff_remove_on_boss = p.buff_remove_on_boss;
    out.sync_buff_with_np = p.sync_buff_with_np;
    out.card_combo = p.card_combo;
    out.limited_mystic_code = p.limited_mystic_code;
    return out;
}

fn parseStageOverride(a: std.mem.Allocator, val: std.json.Value, diag: *Diag) ParseError!StageOverride {
    if (val != .object) return invalid(diag, "stage_overrides 数组元素必须是对象", .{});
    const obj = val.object;
    var out = StageOverride{};
    var p = DirectivePatch{};
    var stage_set = false;
    var mode_set = false;
    for (obj.keys()) |k| {
        const v = obj.get(k).?;
        if (std.mem.eql(u8, k, "stage")) {
            if (v != .integer or v.integer <= 0) return invalid(diag, "stage_overrides.stage 必须是 >0 整数", .{});
            out.stage = v.integer;
            stage_set = true;
            continue;
        }
        if (std.mem.eql(u8, k, "target_mode")) {
            if (v == .null) {
                out.target_mode = .auto;
                mode_set = true;
                continue;
            }
            if (v != .string) return invalid(diag, "stage_overrides.target_mode 必须是字符串", .{});
            out.target_mode = parseMode(v.string) orelse return invalid(diag, "stage_overrides.target_mode 非法", .{});
            mode_set = true;
            continue;
        }
        const handled = try applyDirectiveField(a, k, v, &p, diag, true);
        if (!handled) return invalid(diag, "stage_overrides 含未知字段 {s}", .{k});
    }
    if (!stage_set) return invalid(diag, "stage_overrides 缺少 stage", .{});
    if (!mode_set) out.target_mode = .auto;
    out.force_safe = p.force_safe;
    out.prefer_arts_charge = p.prefer_arts_charge;
    out.no_wave_hold = p.no_wave_hold;
    out.allow_support_np = p.allow_support_np;
    out.detect_immortal_boss = p.detect_immortal_boss;
    out.focus_danger_np = p.focus_danger_np;
    out.avoid_aoe_when_adds = p.avoid_aoe_when_adds;
    out.focus_immortal_for_guts = p.focus_immortal_for_guts;
    out.prefer_same_color_chain = p.prefer_same_color_chain;
    out.protect_support = p.protect_support;
    out.max_skills_per_turn = p.max_skills_per_turn;
    out.hold_np_turns = p.hold_np_turns;
    out.avoid_buff_skills = p.avoid_buff_skills;
    out.disable_master_skills = p.disable_master_skills;
    out.buff_remove_on_boss = p.buff_remove_on_boss;
    out.sync_buff_with_np = p.sync_buff_with_np;
    out.card_combo = p.card_combo;
    return out;
}

/// 解析 hook 返回的 DirectivePatch；未知字段/非法类型/越界值整体拒绝。
pub fn parsePatch(a: std.mem.Allocator, val: std.json.Value, diag: *Diag) ParseError!DirectivePatch {
    if (val != .object) return invalid(diag, "patch 必须是对象", .{});
    const obj = val.object;
    var p = DirectivePatch{};
    for (obj.keys()) |k| {
        const v = obj.get(k).?;
        const handled = try applyDirectiveField(a, k, v, &p, diag, false);
        if (!handled) return invalid(diag, "patch 含未知字段 {s}", .{k});
    }
    return p;
}

fn parseHookFlags(val: std.json.Value, diag: *Diag) ParseError!HookFlags {
    if (val == .null) return .{};
    if (val != .object) return invalid(diag, "hooks 必须是对象", .{});
    const obj = val.object;
    var out = HookFlags{};
    for (obj.keys()) |k| {
        const v = obj.get(k).?;
        if (v != .bool) return invalid(diag, "hooks.{s} 必须是 bool", .{k});
        if (std.mem.eql(u8, k, "onBattleStart")) out.on_battle_start = v.bool
        else if (std.mem.eql(u8, k, "onWaveStart")) out.on_wave_start = v.bool
        else if (std.mem.eql(u8, k, "onTurn")) out.on_turn = v.bool
        else return invalid(diag, "hooks 含未知字段 {s}", .{k});
    }
    return out;
}

/// 解析 match 结果中的 matched 对象（字段已由 JS dispatcher 归一化填充默认值）。
pub fn parseRule(a: std.mem.Allocator, val: std.json.Value, diag: *Diag) ParseError!ParsedRule {
    if (val != .object) return invalid(diag, "matched 必须是对象", .{});
    const obj = val.object;
    var out = ParsedRule{};
    var r = QuestRule{};
    for (obj.keys()) |k| {
        const v = obj.get(k).?;
        if (std.mem.eql(u8, k, "id")) {
            if (v != .string or v.string.len == 0) return invalid(diag, "id 必须是非空字符串", .{});
            out.id = a.dupe(u8, v.string) catch return error.OutOfMemory;
        } else if (std.mem.eql(u8, k, "hooks")) {
            out.hooks = try parseHookFlags(v, diag);
        } else if (std.mem.eql(u8, k, "keys")) {
            r.keys = try parseStringArray(a, v, "keys", diag, true, 64);
        } else if (std.mem.eql(u8, k, "name_priority")) {
            r.name_priority = try parseStringArray(a, v, "name_priority", diag, true, max_name_priority);
        } else if (std.mem.eql(u8, k, "target_mode")) {
            if (v != .string) return invalid(diag, "target_mode 必须是字符串", .{});
            r.target_mode = parseMode(v.string) orelse return invalid(diag, "target_mode 非法", .{});
        } else if (std.mem.eql(u8, k, "card_combo")) {
            if (v != .string) return invalid(diag, "card_combo 必须是字符串", .{});
            if (v.string.len != 0 and !isCardCombo(v.string)) return invalid(diag, "card_combo 非法", .{});
            r.card_combo = a.dupe(u8, v.string) catch return error.OutOfMemory;
        } else if (std.mem.eql(u8, k, "limited_mystic_code")) {
            if (v != .string) return invalid(diag, "limited_mystic_code 必须是字符串", .{});
            if (v.string.len != 0 and !std.mem.eql(u8, v.string, "ares")) return invalid(diag, "limited_mystic_code 非法", .{});
            r.limited_mystic_code = a.dupe(u8, v.string) catch return error.OutOfMemory;
        } else if (std.mem.eql(u8, k, "max_skills_per_turn") or std.mem.eql(u8, k, "hold_np_turns")) {
            if (v != .integer or v.integer < 0 or v.integer > 255) return invalid(diag, "{s} 必须是 0..255 整数", .{k});
            if (std.mem.eql(u8, k, "max_skills_per_turn")) r.max_skills_per_turn = @intCast(v.integer) else r.hold_np_turns = @intCast(v.integer);
        } else if (std.mem.eql(u8, k, "support_servant_id")) {
            if (v != .integer or v.integer < 0 or v.integer > 2_000_000_000) return invalid(diag, "support_servant_id 非法", .{});
            r.support_servant_id = @intCast(v.integer);
        } else if (std.mem.eql(u8, k, "variants")) {
            if (v != .array) return invalid(diag, "variants 必须是数组", .{});
            var arr = try a.alloc(RuleVariant, v.array.items.len);
            for (v.array.items, 0..) |it, i| arr[i] = try parseVariant(a, it, diag);
            r.variants = arr;
        } else if (std.mem.eql(u8, k, "stage_overrides")) {
            if (v != .array) return invalid(diag, "stage_overrides 必须是数组", .{});
            var arr = try a.alloc(StageOverride, v.array.items.len);
            for (v.array.items, 0..) |it, i| arr[i] = try parseStageOverride(a, it, diag);
            r.stage_overrides = arr;
        } else if (std.mem.eql(u8, k, "formation")) {
            r.formation = try parseFormation(a, v, diag);
        } else if (std.mem.eql(u8, k, "formation_skip")) {
            if (v != .bool) return invalid(diag, "formation_skip 必须是 bool", .{});
            r.formation_skip = v.bool;
        } else if (std.mem.eql(u8, k, "support_force_npc")) {
            if (v != .bool) return invalid(diag, "support_force_npc 必须是 bool", .{});
            r.support_force_npc = v.bool;
        } else if (std.mem.eql(u8, k, "support_template")) {
            r.support_template = try dupeStr(a, v, "support_template", diag);
        } else if (isBoolKey(k)) {
            if (v != .bool) return invalid(diag, "{s} 必须是 bool", .{k});
            if (std.mem.eql(u8, k, "force_safe")) r.force_safe = v.bool
            else if (std.mem.eql(u8, k, "prefer_arts_charge")) r.prefer_arts_charge = v.bool
            else if (std.mem.eql(u8, k, "no_wave_hold")) r.no_wave_hold = v.bool
            else if (std.mem.eql(u8, k, "allow_support_np")) r.allow_support_np = v.bool
            else if (std.mem.eql(u8, k, "detect_immortal_boss")) r.detect_immortal_boss = v.bool
            else if (std.mem.eql(u8, k, "focus_danger_np")) r.focus_danger_np = v.bool
            else if (std.mem.eql(u8, k, "avoid_aoe_when_adds")) r.avoid_aoe_when_adds = v.bool
            else if (std.mem.eql(u8, k, "focus_immortal_for_guts")) r.focus_immortal_for_guts = v.bool
            else if (std.mem.eql(u8, k, "prefer_same_color_chain")) r.prefer_same_color_chain = v.bool
            else if (std.mem.eql(u8, k, "protect_support")) r.protect_support = v.bool
            else if (std.mem.eql(u8, k, "avoid_buff_skills")) r.avoid_buff_skills = v.bool
            else if (std.mem.eql(u8, k, "disable_master_skills")) r.disable_master_skills = v.bool
            else if (std.mem.eql(u8, k, "buff_remove_on_boss")) r.buff_remove_on_boss = v.bool
            else if (std.mem.eql(u8, k, "sync_buff_with_np")) r.sync_buff_with_np = v.bool;
        } else if (std.mem.eql(u8, k, "category") or std.mem.eql(u8, k, "name") or std.mem.eql(u8, k, "status") or
            std.mem.eql(u8, k, "source") or std.mem.eql(u8, k, "notes"))
        {
            const s = try dupeStr(a, v, k, diag);
            if (std.mem.eql(u8, k, "category")) r.category = s
            else if (std.mem.eql(u8, k, "name")) r.name = s
            else if (std.mem.eql(u8, k, "status")) r.status = s
            else if (std.mem.eql(u8, k, "source")) r.source = s
            else r.notes = s;
        } else {
            return invalid(diag, "规则含未知字段 {s}", .{k});
        }
    }
    if (r.category.len == 0) r.category = "general";
    out.rule = r;
    return out;
}

/// 综合「已匹配攻略 + 是否检测到限编/剧情固定NPC」产出战斗指令。
pub fn directiveFor(rule: ?QuestRule, is_forced_npc: bool) BattleDirective {
    if (rule) |r| {
        return .{
            .target_mode = r.target_mode,
            .force_safe = r.force_safe or is_forced_npc,
            .prefer_arts_charge = r.prefer_arts_charge or is_forced_npc,
            .no_wave_hold = r.no_wave_hold,
            .allow_support_np = r.allow_support_np or is_forced_npc,
            .detect_immortal_boss = r.detect_immortal_boss or is_forced_npc,
            .focus_danger_np = r.focus_danger_np or is_forced_npc,
            .avoid_aoe_when_adds = r.avoid_aoe_when_adds,
            .focus_immortal_for_guts = r.focus_immortal_for_guts,
            .prefer_same_color_chain = r.prefer_same_color_chain,
            .protect_support = r.protect_support,
            .max_skills_per_turn = r.max_skills_per_turn,
            .hold_np_turns = r.hold_np_turns,
            .avoid_buff_skills = r.avoid_buff_skills,
            .disable_master_skills = r.disable_master_skills,
            .buff_remove_on_boss = r.buff_remove_on_boss,
            .sync_buff_with_np = r.sync_buff_with_np,
            .card_combo = r.card_combo,
            .name_priority = r.name_priority,
            .limited_mystic_code = r.limited_mystic_code,
            .variants = r.variants,
            .stage_overrides = r.stage_overrides,
            .guide_category = r.category,
            .guide_name = r.name,
            .guide_status = r.status,
            .guide_source = r.source,
            .guide_notes = r.notes,
        };
    }
    if (is_forced_npc) {
        return .{
            .target_mode = .multi_class_sweep,
            .force_safe = true,
            .prefer_arts_charge = true,
            .no_wave_hold = true,
            .allow_support_np = true,
            .detect_immortal_boss = true,
            .focus_danger_np = true,
            .avoid_aoe_when_adds = false,
            .guide_category = "npc",
            .guide_name = "限编/强制NPC通用安全策略",
            .guide_status = "fail_safe",
            .guide_source = "builtin",
            .guide_notes = "未命中专项规则时的限编/强制NPC保守兜底",
        };
    }
    return .{};
}

fn setIfChangedBool(field: *bool, v: ?bool, changed: *bool) void {
    if (v) |x| {
        if (field.* != x) {
            field.* = x;
            changed.* = true;
        }
    }
}

fn setIfChangedU8(field: *u8, v: ?u8, changed: *bool) void {
    if (v) |x| {
        if (field.* != x) {
            field.* = x;
            changed.* = true;
        }
    }
}

/// 将 patch 原子合并进 directive；返回是否有实际字段变化。
pub fn applyPatch(d: *BattleDirective, p: DirectivePatch) bool {
    var changed = false;
    if (p.target_mode) |v| {
        if (d.target_mode != v) {
            d.target_mode = v;
            changed = true;
        }
    }
    setIfChangedBool(&d.force_safe, p.force_safe, &changed);
    setIfChangedBool(&d.prefer_arts_charge, p.prefer_arts_charge, &changed);
    setIfChangedBool(&d.no_wave_hold, p.no_wave_hold, &changed);
    setIfChangedBool(&d.allow_support_np, p.allow_support_np, &changed);
    setIfChangedBool(&d.detect_immortal_boss, p.detect_immortal_boss, &changed);
    setIfChangedBool(&d.focus_danger_np, p.focus_danger_np, &changed);
    setIfChangedBool(&d.avoid_aoe_when_adds, p.avoid_aoe_when_adds, &changed);
    setIfChangedBool(&d.focus_immortal_for_guts, p.focus_immortal_for_guts, &changed);
    setIfChangedBool(&d.prefer_same_color_chain, p.prefer_same_color_chain, &changed);
    setIfChangedBool(&d.protect_support, p.protect_support, &changed);
    setIfChangedU8(&d.max_skills_per_turn, p.max_skills_per_turn, &changed);
    setIfChangedU8(&d.hold_np_turns, p.hold_np_turns, &changed);
    setIfChangedBool(&d.avoid_buff_skills, p.avoid_buff_skills, &changed);
    setIfChangedBool(&d.disable_master_skills, p.disable_master_skills, &changed);
    setIfChangedBool(&d.buff_remove_on_boss, p.buff_remove_on_boss, &changed);
    setIfChangedBool(&d.sync_buff_with_np, p.sync_buff_with_np, &changed);
    if (p.card_combo) |v| {
        if (!std.mem.eql(u8, d.card_combo, v)) {
            d.card_combo = v;
            changed = true;
        }
    }
    if (p.limited_mystic_code) |v| {
        if (!std.mem.eql(u8, d.limited_mystic_code, v)) {
            d.limited_mystic_code = v;
            changed = true;
        }
    }
    if (p.name_priority) |v| {
        var same = d.name_priority.len == v.len;
        if (same) {
            for (d.name_priority, v) |a, b| {
                if (!std.mem.eql(u8, a, b)) {
                    same = false;
                    break;
                }
            }
        }
        if (!same) {
            d.name_priority = v;
            changed = true;
        }
    }
    return changed;
}
