//! 离线周回伤害/NP 校验与安全技能剪枝工具（纯 Zig，零外部运行时）。
//!
//! 数学公式参考 Chaldea / Laplace（MIT，`chaldea-center/chaldea`）与 Atlas Academy DB 公开字段：
//!   NP 最低乱数伤害（0.9×）=
//!     ATK * np_mult * card_np_mod
//!     * (1 + atk_up - def_down)
//!     * (1 + card_up - card_res)
//!     * (1 + np_dmg_up + special_mod)
//!     * (1 + power_mod)
//!     * np_special_trait_mult
//!     * class_atk_mod * class_adv * attr_adv * 0.23 * 0.9
//!     + dmg_plus
//!
//!   NP 保守回收（不计 overkill）=
//!     base_np_gain * hits * (card_np_gain * (1 + card_up)) * (1 + np_gain_up) * enemy_np_mod * enemy_count
//!
//! 用法：
//!   zig build laplace-check -- --input quest_sim.json [--out report.json]
//!
//! 输入 JSON 结构示例：
//! {
//!   "lineup_key": "fp_...",
//!   "quest_title": "示例周回",
//!   "waves": [
//!     {
//!       "attacker": {
//!         "atk": 15000, "class_atk_mod": 1.0, "class_adv": 2.0, "attr_adv": 1.0,
//!         "np_type": "arts", "np_mult": 7.5, "np_hits": 4, "np_gain": 0.45,
//!         "np_special_mult": 1.0, "base_np_pct": 100.0, "next_req_np_pct": 100.0
//!       },
//!       "enemies": [
//!         { "hp": 60000, "np_mod": 1.0 },
//!         { "hp": 60000, "np_mod": 1.0 }
//!       ],
//!       "skills": [
//!         { "id": "1-1", "anim_ms": 2400, "required": true, "charge_pct": 50, "atk_up": 0.2, "card_up": 0.0, "np_dmg_up": 0.0, "def_down": 0.0, "special_mod": 0.0, "dmg_plus": 0, "np_gain_up": 0.0 }
//!       ]
//!     }
//!   ]
//! }

const std = @import("std");

const SkillBuff = struct {
    id: []const u8,
    anim_ms: u32 = 2400,
    required: bool = false,
    charge_pct: f64 = 0,
    atk_up: f64 = 0,
    def_down: f64 = 0,
    card_up: f64 = 0,
    card_res: f64 = 0,
    np_dmg_up: f64 = 0,
    special_mod: f64 = 0,
    power_mod: f64 = 0,
    dmg_plus: f64 = 0,
    np_gain_up: f64 = 0,
};

const EnemySpec = struct {
    hp: f64,
    np_mod: f64 = 1.0,
    class_adv_override: f64 = 0,
    attr_adv_override: f64 = 0,
};

const AttackerSpec = struct {
    atk: f64,
    class_atk_mod: f64 = 1.0,
    class_adv: f64 = 1.0,
    attr_adv: f64 = 1.0,
    np_type: []const u8 = "arts",
    np_mult: f64 = 4.5,
    np_hits: f64 = 1.0,
    np_gain: f64 = 0.0,
    np_special_mult: f64 = 1.0,
    base_np_pct: f64 = 100.0,
    next_req_np_pct: f64 = 0.0,
    passive_atk_up: f64 = 0,
    passive_card_up: f64 = 0,
    passive_np_dmg_up: f64 = 0,
    passive_np_gain_up: f64 = 0,
    passive_dmg_plus: f64 = 0,
};

const WaveSpec = struct {
    attacker: AttackerSpec,
    enemies: []EnemySpec,
    skills: []SkillBuff,
};

const WaveResult = struct {
    wave: usize,
    max_enemy_hp: f64,
    baseline_min_damage: f64,
    baseline_np_refund: f64,
    baseline_total_np: f64,
    baseline_ok: bool,
};

fn numOf(obj: std.json.ObjectMap, key: []const u8, fallback: f64) f64 {
    const v = obj.get(key) orelse return fallback;
    return switch (v) {
        .float => |f| f,
        .integer => |i| @floatFromInt(i),
        .number_string => |s| std.fmt.parseFloat(f64, s) catch fallback,
        else => fallback,
    };
}

fn strOf(obj: std.json.ObjectMap, key: []const u8, fallback: []const u8) []const u8 {
    const v = obj.get(key) orelse return fallback;
    return if (v == .string) v.string else fallback;
}

fn boolOf(obj: std.json.ObjectMap, key: []const u8, fallback: bool) bool {
    const v = obj.get(key) orelse return fallback;
    return if (v == .bool) v.bool else fallback;
}

fn cardNpMod(np_type: []const u8) f64 {
    if (std.mem.eql(u8, np_type, "buster")) return 1.5;
    if (std.mem.eql(u8, np_type, "quick")) return 0.8;
    return 1.0; // arts
}

fn cardNpGainMod(np_type: []const u8) f64 {
    if (std.mem.eql(u8, np_type, "buster")) return 0.0;
    if (std.mem.eql(u8, np_type, "quick")) return 1.0;
    return 3.0; // arts
}

fn clampMin(x: f64, lo: f64) f64 {
    return if (x < lo) lo else x;
}

const Eval = struct {
    min_dmg_worst_enemy: f64,
    max_enemy_hp: f64,
    total_charge: f64,
    np_refund_pct: f64,
    ok: bool,
};

fn evaluateWave(wave: *const WaveSpec, disabled: *const std.StringHashMap(void)) Eval {
    const a = wave.attacker;
    var atk_up = a.passive_atk_up;
    var def_down: f64 = 0;
    var card_up = a.passive_card_up;
    var card_res: f64 = 0;
    var np_dmg_up = a.passive_np_dmg_up;
    var special_mod: f64 = 0;
    var power_mod: f64 = 0;
    var dmg_plus = a.passive_dmg_plus;
    var np_gain_up = a.passive_np_gain_up;
    var charge_pct: f64 = 0;

    for (wave.skills) |s| {
        if (disabled.contains(s.id)) continue;
        atk_up += s.atk_up;
        def_down += s.def_down;
        card_up += s.card_up;
        card_res += s.card_res;
        np_dmg_up += s.np_dmg_up;
        special_mod += s.special_mod;
        power_mod += s.power_mod;
        dmg_plus += s.dmg_plus;
        np_gain_up += s.np_gain_up;
        charge_pct += s.charge_pct;
    }

    const c_mod = cardNpMod(a.np_type);
    const c_gain = cardNpGainMod(a.np_type);
    var min_margin: f64 = std.math.inf(f64);
    var worst_dmg: f64 = 0;
    var worst_hp: f64 = 0;
    var refund_total: f64 = 0;

    for (wave.enemies) |e| {
        const c_adv = if (e.class_adv_override > 0) e.class_adv_override else a.class_adv;
        const a_adv = if (e.attr_adv_override > 0) e.attr_adv_override else a.attr_adv;
        // 0.9× 最低乱数，保证稳杀线绝不靠高乱数碰运气。
        const raw = a.atk * a.np_mult * c_mod *
            clampMin(1.0 + atk_up + def_down, 0.0) *
            clampMin(1.0 + card_up + card_res, 0.0) *
            clampMin(1.0 + np_dmg_up + special_mod + power_mod, 0.0) *
            a.np_special_mult *
            a.class_atk_mod * c_adv * a_adv * 0.23 * 0.9 + dmg_plus;
        const dmg = @floor(clampMin(raw, 0.0));
        const margin = dmg - e.hp;
        if (margin < min_margin) {
            min_margin = margin;
            worst_dmg = dmg;
            worst_hp = e.hp;
        }
        // 保守 NP 回收：不计 overkill（1.0×）与鞭尸。
        if (a.np_gain > 0 and c_gain > 0) {
            const gain_per_enemy = a.np_gain * a.np_hits * (c_gain * clampMin(1.0 + card_up, 0.0)) *
                clampMin(1.0 + np_gain_up, 0.0) * e.np_mod;
            refund_total += gain_per_enemy;
        }
    }

    const total_np = a.base_np_pct + charge_pct;
    const dmg_ok = if (wave.enemies.len == 0) true else min_margin >= 0;
    const np_ok = (total_np >= 100.0) and (a.next_req_np_pct <= 0.0 or refund_total >= a.next_req_np_pct);
    return .{
        .min_dmg_worst_enemy = worst_dmg,
        .max_enemy_hp = worst_hp,
        .total_charge = total_np,
        .np_refund_pct = @floor(refund_total * 100.0) / 100.0,
        .ok = dmg_ok and np_ok,
    };
}

fn allWavesOk(waves: []const WaveSpec, disabled: *const std.StringHashMap(void)) bool {
    for (waves) |*w| {
        if (!evaluateWave(w, disabled).ok) return false;
    }
    return true;
}

fn parseWaves(alloc: std.mem.Allocator, root: std.json.ObjectMap) ![]WaveSpec {
    const wval = root.get("waves") orelse return error.MissingWaves;
    if (wval != .array) return error.InvalidWaves;
    var waves: std.ArrayList(WaveSpec) = .empty;
    for (wval.array.items) |wi| {
        if (wi != .object) continue;
        const wobj = wi.object;
        const aval = wobj.get("attacker") orelse return error.MissingAttacker;
        if (aval != .object) return error.InvalidAttacker;
        const aobj = aval.object;
        const attacker = AttackerSpec{
            .atk = numOf(aobj, "atk", 10000),
            .class_atk_mod = numOf(aobj, "class_atk_mod", 1.0),
            .class_adv = numOf(aobj, "class_adv", 1.0),
            .attr_adv = numOf(aobj, "attr_adv", 1.0),
            .np_type = strOf(aobj, "np_type", "arts"),
            .np_mult = numOf(aobj, "np_mult", 4.5),
            .np_hits = numOf(aobj, "np_hits", 1.0),
            .np_gain = numOf(aobj, "np_gain", 0.0),
            .np_special_mult = numOf(aobj, "np_special_mult", 1.0),
            .base_np_pct = numOf(aobj, "base_np_pct", 100.0),
            .next_req_np_pct = numOf(aobj, "next_req_np_pct", 0.0),
            .passive_atk_up = numOf(aobj, "passive_atk_up", 0.0),
            .passive_card_up = numOf(aobj, "passive_card_up", 0.0),
            .passive_np_dmg_up = numOf(aobj, "passive_np_dmg_up", 0.0),
            .passive_np_gain_up = numOf(aobj, "passive_np_gain_up", 0.0),
            .passive_dmg_plus = numOf(aobj, "passive_dmg_plus", 0.0),
        };
        var enemies: std.ArrayList(EnemySpec) = .empty;
        if (wobj.get("enemies")) |ev| {
            if (ev == .array) {
                for (ev.array.items) |ei| {
                    if (ei != .object) continue;
                    const eobj = ei.object;
                    try enemies.append(alloc, .{
                        .hp = numOf(eobj, "hp", 0),
                        .np_mod = numOf(eobj, "np_mod", 1.0),
                        .class_adv_override = numOf(eobj, "class_adv", 0.0),
                        .attr_adv_override = numOf(eobj, "attr_adv", 0.0),
                    });
                }
            }
        }
        var skills: std.ArrayList(SkillBuff) = .empty;
        if (wobj.get("skills")) |sv| {
            if (sv == .array) {
                for (sv.array.items) |si| {
                    if (si != .object) continue;
                    const sobj = si.object;
                    const id = strOf(sobj, "id", "");
                    if (id.len == 0) continue;
                    const anim = numOf(sobj, "anim_ms", 2400);
                    try skills.append(alloc, .{
                        .id = id,
                        .anim_ms = if (anim > 0) @intFromFloat(@round(anim)) else 2400,
                        .required = boolOf(sobj, "required", false),
                        .charge_pct = numOf(sobj, "charge_pct", 0.0),
                        .atk_up = numOf(sobj, "atk_up", 0.0),
                        .def_down = numOf(sobj, "def_down", 0.0),
                        .card_up = numOf(sobj, "card_up", 0.0),
                        .card_res = numOf(sobj, "card_res", 0.0),
                        .np_dmg_up = numOf(sobj, "np_dmg_up", 0.0),
                        .special_mod = numOf(sobj, "special_mod", 0.0),
                        .power_mod = numOf(sobj, "power_mod", 0.0),
                        .dmg_plus = numOf(sobj, "dmg_plus", 0.0),
                        .np_gain_up = numOf(sobj, "np_gain_up", 0.0),
                    });
                }
            }
        }
        try waves.append(alloc, .{
            .attacker = attacker,
            .enemies = try enemies.toOwnedSlice(alloc),
            .skills = try skills.toOwnedSlice(alloc),
        });
    }
    return waves.toOwnedSlice(alloc);
}

fn appendJsonStr(out: *std.ArrayList(u8), alloc: std.mem.Allocator, s: []const u8) !void {
    try out.append(alloc, '"');
    for (s) |ch| {
        switch (ch) {
            '"' => try out.appendSlice(alloc, "\\\""),
            '\\' => try out.appendSlice(alloc, "\\\\"),
            '\n' => try out.appendSlice(alloc, "\\n"),
            '\r' => try out.appendSlice(alloc, "\\r"),
            else => try out.append(alloc, ch),
        }
    }
    try out.append(alloc, '"');
}

pub fn main(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    const args = try init.minimal.args.toSlice(alloc);
    var in_path: ?[]const u8 = null;
    var out_path: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--input") and i + 1 < args.len) {
            i += 1;
            in_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--out") and i + 1 < args.len) {
            i += 1;
            out_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--help") or std.mem.eql(u8, args[i], "-h")) {
            try std.Io.File.stdout().writeStreamingAll(
                init.io,
                "用法: laplace-check --input quest_sim.json [--out report.json]\n",
            );
            return;
        }
    }
    const path = in_path orelse return error.MissingInputArg;
    const raw = try std.Io.Dir.cwd().readFileAlloc(init.io, path, alloc, .limited(8 * 1024 * 1024));
    const parsed = try std.json.parseFromSlice(std.json.Value, alloc, raw, .{});
    if (parsed.value != .object) return error.InvalidInputJson;
    const root = parsed.value.object;

    const lineup_key = strOf(root, "lineup_key", "");
    const quest_title = strOf(root, "quest_title", "");
    const waves = try parseWaves(alloc, root);

    var disabled = std.StringHashMap(void).init(alloc);
    var baseline_ok = true;
    var wave_results: std.ArrayList(WaveResult) = .empty;
    for (waves, 0..) |*w, wi| {
        const ev = evaluateWave(w, &disabled);
        if (!ev.ok) baseline_ok = false;
        try wave_results.append(alloc, .{
            .wave = wi + 1,
            .max_enemy_hp = ev.max_enemy_hp,
            .baseline_min_damage = ev.min_dmg_worst_enemy,
            .baseline_np_refund = ev.np_refund_pct,
            .baseline_total_np = ev.total_charge,
            .baseline_ok = ev.ok,
        });
    }

    // 贪心安全剪枝：仅在基线全波稳杀且满足 NP 线时尝试按动画时长从大到小移除非必须技能。
    const Cand = struct { id: []const u8, anim_ms: u32 };
    var cands: std.ArrayList(Cand) = .empty;
    var seen = std.StringHashMap(void).init(alloc);
    for (waves) |w| {
        for (w.skills) |s| {
            if (s.required or s.charge_pct > 0) continue;
            if (seen.contains(s.id)) continue;
            try seen.put(s.id, {});
            try cands.append(alloc, .{ .id = s.id, .anim_ms = s.anim_ms });
        }
    }
    // 少元素插入排序（anim_ms 降序，优先省最慢的动画）。
    var a: usize = 1;
    while (a < cands.items.len) : (a += 1) {
        const key_item = cands.items[a];
        var b: usize = a;
        while (b > 0 and cands.items[b - 1].anim_ms < key_item.anim_ms) : (b -= 1) {
            cands.items[b] = cands.items[b - 1];
        }
        cands.items[b] = key_item;
    }

    var prunable: std.ArrayList(Cand) = .empty;
    var saved_ms: u64 = 0;
    if (baseline_ok) {
        for (cands.items) |c| {
            try disabled.put(c.id, {});
            if (allWavesOk(waves, &disabled)) {
                try prunable.append(alloc, c);
                saved_ms += c.anim_ms;
            } else {
                _ = disabled.remove(c.id);
            }
        }
    }

    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(alloc, "{\"ok\":true,\"source\":\"laplace_check\",\"lineup_key\":");
    try appendJsonStr(&out, alloc, lineup_key);
    try out.appendSlice(alloc, ",\"quest_title\":");
    try appendJsonStr(&out, alloc, quest_title);
    var hdr_buf: [128]u8 = undefined;
    const hdr = std.fmt.bufPrint(
        &hdr_buf,
        ",\"baseline_ok\":{s},\"estimated_saved_ms\":{d},\"waves\":[",
        .{ if (baseline_ok) "true" else "false", saved_ms },
    ) catch unreachable;
    try out.appendSlice(alloc, hdr);
    for (wave_results.items, 0..) |wr, idx| {
        if (idx > 0) try out.append(alloc, ',');
        var wbuf: [256]u8 = undefined;
        const wline = std.fmt.bufPrint(
            &wbuf,
            "{{\"wave\":{d},\"max_enemy_hp\":{d:.0},\"baseline_min_damage\":{d:.0},\"baseline_total_np\":{d:.2},\"baseline_np_refund\":{d:.2},\"ok\":{s}}}",
            .{ wr.wave, wr.max_enemy_hp, wr.baseline_min_damage, wr.baseline_total_np, wr.baseline_np_refund, if (wr.baseline_ok) "true" else "false" },
        ) catch unreachable;
        try out.appendSlice(alloc, wline);
    }
    try out.appendSlice(alloc, "],\"prunable_skills\":[");
    for (prunable.items, 0..) |p, idx| {
        if (idx > 0) try out.append(alloc, ',');
        try appendJsonStr(&out, alloc, p.id);
    }
    try out.appendSlice(alloc, "],\"warnings\":[");
    if (!baseline_ok) {
        try out.appendSlice(alloc, "\"基线配置未满足 0.9x 最低乱数稳杀或 NP 回收线，已拒绝输出剪枝建议\"");
    }
    try out.appendSlice(alloc, "]}\n");

    if (out_path) |p| {
        try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = p, .data = out.items });
    } else {
        try std.Io.File.stdout().writeStreamingAll(init.io, out.items);
    }
}
