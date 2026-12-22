//! 战斗指令的 Zig 数据模型（供编队预设/宿主桥接返回给 Lua 战斗使用）。
//! Lua 战斗引擎自身在 `games/fgo/battle/directive.lua` 中维护指令/策略规则。

const std = @import("std");

pub const BattleProfile = enum { fast, safe };

pub const TargetMode = enum {
    auto,
    multi_class_sweep,
    adds_first,
    focus_boss_first,
    rush_break,
    stall_survive,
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
};
