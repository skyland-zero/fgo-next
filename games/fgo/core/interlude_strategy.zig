//! 全模式特殊关卡攻略策略库：从 `games/fgo/tables/quest_strategies.json` 加载（涵盖幕间物语 / 强化任务 /
//! 灵基解放 / 进阶关卡 / 主线特殊机制关；支持磁盘修改自动热更新与自定义 `config` 路径，
//! 无外部文件时回退至编译内嵌版本）。与 `presets.json` 正交，输出 BattleDirective 驱动 Turn。

const std = @import("std");
const context = @import("fgo_next").context;

const builtin_json = @embedFile("builtin_quest_strategies");
pub const default_rel_path = "games/fgo/tables/quest_strategies.json";
pub const compat_rel_path = "games/fgo/tables/interlude_strategies.json";
const max_file_bytes: usize = 2 << 20;

pub const TargetMode = enum {
    /// 默认：单体宝具按期望伤害选优，多怪优势收残，单怪打高血。
    auto,
    /// 多职阶混编（如 NPC 枪/剑/弓混战、剑豪七番胜负）：严选主 C 克制与危险值集火，避免均摊伤害。
    multi_class_sweep,
    /// 先清从属/部位/核心/喝药小怪再打主目标（如《阎魔帐的秘密》第3节鬼之腕、波塞冬核心、宙斯部件、沙盘魔女）。
    adds_first,
    /// 优先集火最高血主目标（如高文/盖提亚/凯尔努诺斯/奏章IV阿育王）。
    focus_boss_first,
    /// 限时/破血条竞速（如《没有质量》7T 破条、德墨忒尔、美露莘、ORT、灵基解放）。
    rush_break,
    /// 耐久撑回合（如《太公望，于异乡封神》、《人曰画龙理应不点睛》）。
    stall_survive,
};

/// 波次级指令覆盖：同一关卡标题下不同波次机制不同（如阎魔帐 2/3 与 3/3）时使用。
/// 未指定的字段保持主指令值；stage 为 1 基波次号。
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
    /// 关卡惩罚主动增益（如法规之城）时避免使用以增益为主的技能。
    avoid_buff_skills: ?bool = null,
    /// 禁用御主技能（限定/未知御主礼装，如凯妮斯宙斯战的 ARES，避免按普通礼装误点/卡选目标）。
    disable_master_skills: ?bool = null,
    /// 对 Boss 优先施放敌方强化解除技能（如伊凡幕间魔导书结界）。
    buff_remove_on_boss: ?bool = null,
    /// 1T 增伤类技能留到有伤害宝具可放的回合再施放（如恩奇都 II 单挑莫德雷德）。
    sync_buff_with_np: ?bool = null,
    /// 选卡色序偏好（如 "202" = Buster-Arts-Buster Brave 链）。
    card_combo: ?[]const u8 = null,
};

/// 战斗内按开场敌方 HP/数量选择变体（同名多阶段/同名幕间区分）。
pub const RuleVariant = struct {
    /// 匹配条件：0 表示不限制；enemy_hp 取开场存活敌人的最大 HP。
    min_enemy_hp: i64 = 0,
    max_enemy_hp: i64 = 0,
    min_enemies: u8 = 0,
    max_enemies: u8 = 0,
    // 覆盖项（null = 继承基础规则）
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
    /// 优先打疑似无限战续目标直到触发战续（帕里斯幕间：触发敌方战续即通关）。
    focus_immortal_for_guts: bool = false,
    /// 选卡优先同色三连携（邪龙小姐测验：同色连携逐色解除耐性）。
    prefer_same_color_chain: bool = false,
    /// 治疗/防御技能优先给助战 NPC（特拉洛克：保护尼莫）。
    protect_support: bool = false,
    /// 每回合最多主动施放的技能数（0=不限）。用于「同回合≤2技能」类机制关。
    max_skills_per_turn: u8 = 0,
    /// 前 N 个全场回合不使用宝具（0=不限）。用于「前几回合宝具耐性极高」类机制关。
    hold_np_turns: u8 = 0,
    /// 关卡惩罚主动增益（如法规之城）时避免使用以增益为主的技能。
    avoid_buff_skills: bool = false,
    /// 禁用御主技能（限定/未知御主礼装）。
    disable_master_skills: bool = false,
    /// 对 Boss 优先施放敌方强化解除技能。
    buff_remove_on_boss: bool = false,
    /// 1T 增伤技能同步到有伤害宝具的回合。
    sync_buff_with_np: bool = false,
    /// 选卡色序偏好（"202" 等）。
    card_combo: []const u8 = "",
    /// 敌方名字优先级（按子串匹配，越靠前越优先；如伊凡四书）。
    name_priority: []const []const u8 = &.{},
    /// 指定本场御主礼装（"ares" = 凯妮斯宙斯战限定礼装）；空=按编队页识别。
    limited_mystic_code: []const u8 = "",
    /// 战斗开场按观察到的敌方 HP/数量选择变体。
    variants: []const RuleVariant = &.{},
    /// 按波次覆盖指令（同一标题下不同波机制不同）。
    stage_overrides: []const StageOverride = &.{},
    guide_category: []const u8 = "",
    guide_name: []const u8 = "",
    guide_status: []const u8 = "",
    guide_source: []const u8 = "",
    guide_notes: []const u8 = "",
};

/// 攻略规则可选推荐的智能编队槽位配置：servant/equip ID 为 games/fgo/tables/servantlist.tsv / equiplist.tsv 中的纯数字字符串。
pub const SmartFormation = struct {
    servants: []const []const u8 = &.{},
    equips: []const []const u8 = &.{},
};

pub const QuestRule = struct {
    category: []const u8 = "general",
    keys: []const []const u8,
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
    /// 可选推荐智能编队（预留智能编队槽位；缺省为空）。
    formation: SmartFormation = .{},
    /// 受限/单挑/强制编队幕间：跳过任务编队写入，沿用游戏处理。
    formation_skip: bool = false,
    /// 攻略可靠度分级："auto" / "partial" / "fail_safe" / "".
    status: []const u8 = "",
    source: []const u8 = "",
    notes: []const u8 = "",
};

const JsonStageOverride = struct {
    stage: i64 = 0,
    target_mode: []const u8 = "auto",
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

const JsonVariant = struct {
    min_enemy_hp: i64 = 0,
    max_enemy_hp: i64 = 0,
    min_enemies: u8 = 0,
    max_enemies: u8 = 0,
    target_mode: ?[]const u8 = null,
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

const JsonFormation = struct {
    servants: ?[]const []const u8 = null,
    equips: []const []const u8 = &.{},
};

const JsonRule = struct {
    category: []const u8 = "general",
    keys: []const []const u8 = &.{},
    name: []const u8 = "",
    target_mode: []const u8 = "auto",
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
    variants: []const JsonVariant = &.{},
    stage_overrides: []const JsonStageOverride = &.{},
    formation: ?JsonFormation = null,
    formation_skip: bool = false,
    status: []const u8 = "",
    source: []const u8 = "",
    notes: []const u8 = "",
};

const JsonConfig = struct {
    version: i64 = 1,
    note: []const u8 = "",
    rules: []const JsonRule = &.{},
};

pub const ParseError = error{ InvalidStrategyConfig, OutOfMemory };

pub const Loaded = struct {
    rules: []const QuestRule = &.{},
    raw_bytes: []const u8 = "",
    source_path: []const u8 = "",
    from_disk: bool = false,
    arena: std.heap.ArenaAllocator,

    pub fn deinit(self: *Loaded) void {
        self.arena.deinit();
        self.* = undefined;
    }

    /// 根据关卡标题或章节/地图标题匹配攻略规则。
    /// 先按 secondary（具体地图/节标题）找最长命中 key，再按 primary（列表/章节标题）找最长命中 key：
    /// 这样「妖精骑士」这类短泛 key 不会遮蔽「妖精骑士兰斯洛特」等具体规则，
    /// 同时多波关卡的具体波次标题（如阎魔帐 3/3「鬼之腕」）能优先于泛列表标题命中。
    pub fn matchQuest(self: *const Loaded, primary_title: []const u8, secondary_title: []const u8) ?QuestRule {
        var best: ?QuestRule = null;
        var best_len: usize = 0;
        for (self.rules) |r| {
            const l = longestKeyLen(secondary_title, r.keys);
            if (l > best_len) {
                best_len = l;
                best = r;
            }
        }
        if (best != null) return best;
        best_len = 0;
        for (self.rules) |r| {
            const l = longestKeyLen(primary_title, r.keys);
            if (l > best_len) {
                best_len = l;
                best = r;
            }
        }
        return best;
    }
};

pub const ReloadStatus = struct {
    reloaded: bool = false,
    count: usize = 0,
    source: []const u8 = "",
    from_disk: bool = false,
};

fn parseTargetMode(raw: []const u8) ParseError!TargetMode {
    if (raw.len == 0) return .auto;
    return std.meta.stringToEnum(TargetMode, raw) orelse return error.InvalidStrategyConfig;
}

fn parseOptTargetMode(raw: ?[]const u8) ParseError!?TargetMode {
    const s = raw orelse return null;
    if (s.len == 0) return null;
    return try parseTargetMode(s);
}

const max_formation_slots: usize = 5;
const max_formation_id_len: usize = 24;

fn isValidFormationId(id: []const u8) bool {
    if (id.len == 0 or id.len > max_formation_id_len) return false;
    for (id) |c| {
        if (c < '0' or c > '9') return false;
    }
    return true;
}

fn parseFormation(jf_opt: ?JsonFormation) ParseError!SmartFormation {
    const jf = jf_opt orelse return .{};
    const servants = jf.servants orelse return error.InvalidStrategyConfig;
    if (servants.len > max_formation_slots or jf.equips.len > max_formation_slots) {
        return error.InvalidStrategyConfig;
    }
    for (servants) |id| {
        if (!isValidFormationId(id)) return error.InvalidStrategyConfig;
    }
    for (jf.equips) |id| {
        if (!isValidFormationId(id)) return error.InvalidStrategyConfig;
    }
    return .{
        .servants = servants,
        .equips = jf.equips,
    };
}

/// 解析攻略 JSON；字符串/规则切片连同原始字节副本由 Arena 持有。
pub fn parse(allocator: std.mem.Allocator, text: []const u8, source_path: []const u8, from_disk: bool) ParseError!Loaded {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const aa = arena.allocator();

    // 先拷贝原文字节进 arena，确保 std.json 借用的切片在生命周期内有效。
    const raw_copy = try aa.dupe(u8, text);
    const src_copy = try aa.dupe(u8, source_path);

    const cfg = std.json.parseFromSliceLeaky(JsonConfig, aa, raw_copy, .{
        .ignore_unknown_fields = true,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidStrategyConfig,
    };
    if (cfg.version < 1 or cfg.rules.len == 0) return error.InvalidStrategyConfig;

    var out = try aa.alloc(QuestRule, cfg.rules.len);
    for (cfg.rules, 0..) |jr, i| {
        if (jr.keys.len == 0) return error.InvalidStrategyConfig;
        var has_valid_key = false;
        for (jr.keys) |k| {
            if (k.len > 0) {
                has_valid_key = true;
                break;
            }
        }
        if (!has_valid_key) return error.InvalidStrategyConfig;
        const overrides = try aa.alloc(StageOverride, jr.stage_overrides.len);
        for (jr.stage_overrides, 0..) |jo, k| {
            overrides[k] = .{
                .stage = jo.stage,
                .target_mode = try parseTargetMode(jo.target_mode),
                .force_safe = jo.force_safe,
                .prefer_arts_charge = jo.prefer_arts_charge,
                .no_wave_hold = jo.no_wave_hold,
                .allow_support_np = jo.allow_support_np,
                .detect_immortal_boss = jo.detect_immortal_boss,
                .focus_danger_np = jo.focus_danger_np,
                .avoid_aoe_when_adds = jo.avoid_aoe_when_adds,
                .focus_immortal_for_guts = jo.focus_immortal_for_guts,
                .prefer_same_color_chain = jo.prefer_same_color_chain,
                .protect_support = jo.protect_support,
                .max_skills_per_turn = jo.max_skills_per_turn,
                .hold_np_turns = jo.hold_np_turns,
                .avoid_buff_skills = jo.avoid_buff_skills,
                .disable_master_skills = jo.disable_master_skills,
                .buff_remove_on_boss = jo.buff_remove_on_boss,
                .sync_buff_with_np = jo.sync_buff_with_np,
                .card_combo = jo.card_combo,
            };
        }
        const variants = try aa.alloc(RuleVariant, jr.variants.len);
        for (jr.variants, 0..) |jv, k| {
            variants[k] = .{
                .min_enemy_hp = @max(0, jv.min_enemy_hp),
                .max_enemy_hp = @max(0, jv.max_enemy_hp),
                .min_enemies = jv.min_enemies,
                .max_enemies = jv.max_enemies,
                .target_mode = try parseOptTargetMode(jv.target_mode),
                .force_safe = jv.force_safe,
                .prefer_arts_charge = jv.prefer_arts_charge,
                .no_wave_hold = jv.no_wave_hold,
                .allow_support_np = jv.allow_support_np,
                .detect_immortal_boss = jv.detect_immortal_boss,
                .focus_danger_np = jv.focus_danger_np,
                .avoid_aoe_when_adds = jv.avoid_aoe_when_adds,
                .focus_immortal_for_guts = jv.focus_immortal_for_guts,
                .prefer_same_color_chain = jv.prefer_same_color_chain,
                .protect_support = jv.protect_support,
                .max_skills_per_turn = jv.max_skills_per_turn,
                .hold_np_turns = jv.hold_np_turns,
                .avoid_buff_skills = jv.avoid_buff_skills,
                .disable_master_skills = jv.disable_master_skills,
                .buff_remove_on_boss = jv.buff_remove_on_boss,
                .sync_buff_with_np = jv.sync_buff_with_np,
                .card_combo = jv.card_combo,
                .limited_mystic_code = jv.limited_mystic_code,
                .name = jv.name,
            };
        }
        const formation = try parseFormation(jr.formation);
        out[i] = .{
            .category = if (jr.category.len > 0) jr.category else "general",
            .keys = jr.keys,
            .name = jr.name,
            .target_mode = try parseTargetMode(jr.target_mode),
            .force_safe = jr.force_safe,
            .prefer_arts_charge = jr.prefer_arts_charge,
            .no_wave_hold = jr.no_wave_hold,
            .allow_support_np = jr.allow_support_np,
            .detect_immortal_boss = jr.detect_immortal_boss,
            .focus_danger_np = jr.focus_danger_np,
            .avoid_aoe_when_adds = jr.avoid_aoe_when_adds,
            .focus_immortal_for_guts = jr.focus_immortal_for_guts,
            .prefer_same_color_chain = jr.prefer_same_color_chain,
            .protect_support = jr.protect_support,
            .max_skills_per_turn = jr.max_skills_per_turn,
            .hold_np_turns = jr.hold_np_turns,
            .avoid_buff_skills = jr.avoid_buff_skills,
            .disable_master_skills = jr.disable_master_skills,
            .buff_remove_on_boss = jr.buff_remove_on_boss,
            .sync_buff_with_np = jr.sync_buff_with_np,
            .card_combo = jr.card_combo,
            .limited_mystic_code = jr.limited_mystic_code,
            .name_priority = jr.name_priority,
            .support_servant_id = jr.support_servant_id,
            .support_template = jr.support_template,
            .support_force_npc = jr.support_force_npc,
            .variants = variants,
            .stage_overrides = overrides,
            .formation = formation,
            .formation_skip = jr.formation_skip,
            .status = jr.status,
            .source = jr.source,
            .notes = jr.notes,
        };
    }

    return .{
        .rules = out,
        .raw_bytes = raw_copy,
        .source_path = src_copy,
        .from_disk = from_disk,
        .arena = arena,
    };
}

pub fn loadBuiltin(allocator: std.mem.Allocator) ParseError!Loaded {
    return parse(allocator, builtin_json, "builtin:" ++ default_rel_path, false);
}

fn readFileText(allocator: std.mem.Allocator, io: std.Io, path: []const u8) ![]u8 {
    if (std.Io.Dir.path.isAbsolute(path)) {
        var dir = try std.Io.Dir.openDirAbsolute(io, std.Io.Dir.path.dirname(path) orelse "/", .{});
        defer dir.close(io);
        return dir.readFileAlloc(io, std.Io.Dir.path.basename(path), allocator, .limited(max_file_bytes));
    }
    return std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(max_file_bytes));
}

const DiskSource = struct {
    bytes: []u8,
    path: []u8,
    from_disk: bool,
};

fn findDiskOrBuiltin(allocator: std.mem.Allocator, io: std.Io, custom_path: []const u8, templates_dir: []const u8) !DiskSource {
    if (custom_path.len > 0) {
        const bytes = try readFileText(allocator, io, custom_path);
        errdefer allocator.free(bytes);
        return .{
            .bytes = bytes,
            .path = try allocator.dupe(u8, custom_path),
            .from_disk = true,
        };
    }

    // 探测顺序：仓库默认路径 → templates 同级 tables/ → 迁移前旧路径 / 改名兼容路径。
    var probe_bufs: [8][512]u8 = undefined;
    var probes: [8][]const u8 = undefined;
    var n_probes: usize = 0;

    probes[n_probes] = default_rel_path;
    n_probes += 1;

    if (templates_dir.len > 0) {
        if (std.Io.Dir.path.dirname(templates_dir)) |p1| {
            if (n_probes < probes.len) {
                if (std.fmt.bufPrint(&probe_bufs[n_probes], "{s}/tables/quest_strategies.json", .{p1})) |s1| {
                    probes[n_probes] = s1;
                    n_probes += 1;
                } else |_| {}
            }
            if (std.Io.Dir.path.dirname(p1)) |p2| {
                if (n_probes < probes.len) {
                    if (std.fmt.bufPrint(&probe_bufs[n_probes], "{s}/tables/quest_strategies.json", .{p2})) |s2| {
                        probes[n_probes] = s2;
                        n_probes += 1;
                    } else |_| {}
                }
            }
        }
    }

    if (n_probes < probes.len) {
        probes[n_probes] = "../" ++ default_rel_path;
        n_probes += 1;
    }
    if (n_probes < probes.len) {
        probes[n_probes] = "tables/quest_strategies.json";
        n_probes += 1;
    }
    if (n_probes < probes.len) {
        probes[n_probes] = compat_rel_path;
        n_probes += 1;
    }
    if (n_probes < probes.len) {
        probes[n_probes] = "tables/interlude_strategies.json";
        n_probes += 1;
    }

    for (probes[0..n_probes]) |cand| {
        if (readFileText(allocator, io, cand)) |bytes| {
            errdefer allocator.free(bytes);
            return .{
                .bytes = bytes,
                .path = try allocator.dupe(u8, cand),
                .from_disk = true,
            };
        } else |_| {}
    }

    return .{
        .bytes = try allocator.dupe(u8, builtin_json),
        .path = try allocator.dupe(u8, "builtin:" ++ default_rel_path),
        .from_disk = false,
    };
}

/// 读取最新攻略文件并与当前版本逐字节比对：内容未变直接跳过解析，变更时先解析验证再原子替换（解析失败不破坏旧表）。
pub fn reloadIfNeeded(
    current: *?Loaded,
    allocator: std.mem.Allocator,
    io: std.Io,
    custom_path: []const u8,
    templates_dir: []const u8,
) !ReloadStatus {
    const src = try findDiskOrBuiltin(allocator, io, custom_path, templates_dir);
    defer allocator.free(src.bytes);
    defer allocator.free(src.path);

    if (current.*) |*cur| {
        if (std.mem.eql(u8, src.bytes, cur.raw_bytes) and std.mem.eql(u8, src.path, cur.source_path)) {
            return .{
                .reloaded = false,
                .count = cur.rules.len,
                .source = cur.source_path,
                .from_disk = cur.from_disk,
            };
        }
    }

    const next = try parse(allocator, src.bytes, src.path, src.from_disk);
    if (current.*) |*old| old.deinit();
    current.* = next;

    return .{
        .reloaded = true,
        .count = current.*.?.rules.len,
        .source = current.*.?.source_path,
        .from_disk = current.*.?.from_disk,
    };
}

/// 一次性校验并返回当前生效的攻略库规则数与来源（供 /api/admin/reload 与 MCP 使用）。
pub fn loadBest(allocator: std.mem.Allocator, io: std.Io, custom_path: []const u8, templates_dir: []const u8) !Loaded {
    const src = try findDiskOrBuiltin(allocator, io, custom_path, templates_dir);
    defer allocator.free(src.bytes);
    defer allocator.free(src.path);
    return parse(allocator, src.bytes, src.path, src.from_disk);
}

/// 供各任务循环复用：加载/热重载攻略库并输出日志，解析失败时保持既有版本或回退内置库。
pub fn refreshCtx(current: *?Loaded, ctx: *context.Context, custom_path: []const u8) void {
    const tdir = if (ctx.deps.templates) |t| t.dir else "";
    const had_loaded = current.* != null;
    const res = reloadIfNeeded(current, ctx.deps.allocator, ctx.deps.io, custom_path, tdir) catch |err| {
        ctx.logf("warn", "关卡攻略 JSON 读取/解析失败（{s}），保持当前可用版本", .{@errorName(err)});
        if (current.* == null) {
            current.* = loadBuiltin(ctx.deps.allocator) catch null;
        }
        return;
    };
    if (res.reloaded) {
        ctx.techLogf("info", "{s}关卡攻略库: {d} 条规则 ({s})", .{
            if (had_loaded) "热更新" else "已加载",
            res.count,
            res.source,
        });
    }
}

/// 返回 haystack 命中的最长 key 长度；0 表示未命中。长 key 更具体，优先于短泛 key。
fn longestKeyLen(haystack: []const u8, keys: []const []const u8) usize {
    if (haystack.len == 0) return 0;
    var best: usize = 0;
    for (keys) |k| {
        if (k.len > best and std.mem.indexOf(u8, haystack, k) != null) best = k.len;
    }
    return best;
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
            .limited_mystic_code = r.limited_mystic_code,
            .name_priority = r.name_priority,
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
