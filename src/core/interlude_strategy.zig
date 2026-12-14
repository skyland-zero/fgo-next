//! 全模式特殊关卡攻略策略库：从 `tables/quest_strategies.json` 加载（涵盖幕间物语 / 强化任务 /
//! 灵基解放 / 进阶关卡 / 主线特殊机制关；支持磁盘修改自动热更新与自定义 `config` 路径，
//! 无外部文件时回退至编译内嵌版本）。与 `presets.json` 正交，输出 BattleDirective 驱动 Turn。

const std = @import("std");
const context = @import("context.zig");

const builtin_json = @embedFile("builtin_quest_strategies");
pub const default_rel_path = "tables/quest_strategies.json";
pub const compat_rel_path = "tables/interlude_strategies.json";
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

pub const BattleDirective = struct {
    target_mode: TargetMode = .auto,
    force_safe: bool = false,
    prefer_arts_charge: bool = false,
    no_wave_hold: bool = false,
    allow_support_np: bool = false,
    detect_immortal_boss: bool = false,
    focus_danger_np: bool = false,
    avoid_aoe_when_adds: bool = false,
    guide_category: []const u8 = "",
    guide_name: []const u8 = "",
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

    /// 根据关卡标题或章节/地图标题匹配攻略规则（两者皆可命中，优先主标题匹配）。
    pub fn matchQuest(self: *const Loaded, primary_title: []const u8, secondary_title: []const u8) ?QuestRule {
        for (self.rules) |r| {
            if (containsAny(secondary_title, r.keys) or containsAny(primary_title, r.keys)) return r;
        }
        return null;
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

    // 探测顺序：tables/quest_strategies.json → templates 上一/两级下的 tables/quest_strategies.json → 旧路径/上级目录。
    var probe_bufs: [6][512]u8 = undefined;
    var probes: [6][]const u8 = undefined;
    var n_probes: usize = 0;

    probes[n_probes] = default_rel_path;
    n_probes += 1;

    if (templates_dir.len > 0) {
        if (std.Io.Dir.path.dirname(templates_dir)) |p1| {
            if (n_probes < probes.len) {
                if (std.fmt.bufPrint(&probe_bufs[n_probes], "{s}/{s}", .{ p1, default_rel_path })) |s1| {
                    probes[n_probes] = s1;
                    n_probes += 1;
                } else |_| {}
            }
            if (std.Io.Dir.path.dirname(p1)) |p2| {
                if (n_probes < probes.len) {
                    if (std.fmt.bufPrint(&probe_bufs[n_probes], "{s}/{s}", .{ p2, default_rel_path })) |s2| {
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
        probes[n_probes] = compat_rel_path;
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
        ctx.logf("info", "{s}关卡攻略库: {d} 条规则 ({s})", .{
            if (had_loaded) "热更新" else "已加载",
            res.count,
            res.source,
        });
    }
}

fn containsAny(haystack: []const u8, keys: []const []const u8) bool {
    if (haystack.len == 0) return false;
    for (keys) |k| {
        if (k.len > 0 and std.mem.indexOf(u8, haystack, k) != null) return true;
    }
    return false;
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
            .guide_category = r.category,
            .guide_name = r.name,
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
        };
    }
    return .{};
}
