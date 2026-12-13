//! 剧情推进纯决策层（2026-12-13，第一步）：从达芬奇工房（MIT，只读参考）
//! `cn_chapter_clear/story_phase.rs` 移植的纯函数集合。
//!
//! 纪律：本文件**零 Context / 设备依赖**，只吃观察数据、只吐决策，便于表驱动对拍。
//! 所有 `?[]const u8` 的返回串由传入 allocator 分配，调用方用 arena 统一释放。
//! 参考来源：`../fgo-refs/fgo-davinci-workshop/src-tauri/src/commands/
//! automation/cn_chapter_clear/story_phase.rs`（行号见各函数注释）。
//! 不引入 Tauri / Python 运行时；数值常量逐字平移，像素量按 1920→1280 换算。

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Point = struct { x: f64 = 0, y: f64 = 0 };

/// 参考 `screen/types.rs:1016`；`row_top` 统一存 1280×720 系像素。
pub const StoryQuestRow = struct {
    title: []const u8,
    ap: ?u32, // None = 未读清（安全核心，不可缺省）
    progress: ?u32,
    total: ?u32,
    cleared: ?bool, // Some(true)=已通, Some(false)=未通, None=读不清
    is_free_quest: bool,
    restricted: bool = false,
    pre_battle_formation: bool = false,
    support_only: bool = false,
    locked: bool = false,
    tap: Point = .{},
    row_top: i32,
    evidence: []const u8 = "",
};

pub const StoryQuestListView = struct {
    rows: []const StoryQuestRow,
    at_top: bool = false,
    at_bottom: bool,
};

pub const Screen = enum {
    interlude_list,
    interlude_map,
    interlude_story,
    interlude_completion,
    support_select,
    team_confirm,
    battle,
    attack,
    ap_recovery,
    unknown,
    other,
};

pub const StoryPhaseObservation = struct {
    screen: Screen,
    defeat_prompt: bool = false,
    start_confirm: ?Point = null,
    story_skip: ?Point = null,
    story_skip_yes: ?Point = null,
    completion_tap: ?struct { point: Point, message: []const u8 } = null,
    reward_continue_only: ?Point = null,
    list_visible: bool = false,
};

pub const StoryListDecision = union(enum) {
    enter: StoryQuestRow,
    scroll_down,
    done,
    pause: []const u8,
};

pub const StoryRowMatch = union(enum) {
    unique: *const StoryQuestRow,
    absent,
    ambiguous,
};

pub const PhaseOutcome = union(enum) {
    completed,
    advanced,
    pause: []const u8,
};

pub const StoryPhaseAction = union(enum) {
    tap: struct { point: Point, message: []const u8 },
    hand_off_battle: struct { direct_battle: bool },
    wait: []const u8,
    settled,
    pause: []const u8,
};

pub const StoryPhaseRoute = struct {
    start_confirmed: bool = false,
    story_seen: bool = false,
    battle_started: bool = false,
    battle_completed: bool = false,
    completion_seen: bool = false,
    skip_confirm_sent: bool = false,
    story_skip_taps_without_confirm: u32 = 0,
    story_choice_taps: u32 = 0,
    unknown_waits: u32 = 0,
    list_settle_waits: u32 = 0,
    total_steps: u32 = 0,

    pub fn activitySeen(self: *const StoryPhaseRoute) bool {
        return self.story_seen or self.battle_completed or self.completion_seen;
    }

    pub fn markBattleCompleted(self: *StoryPhaseRoute) void {
        self.battle_completed = true;
        self.unknown_waits = 0;
        self.list_settle_waits = 0;
        self.skip_confirm_sent = false;
        self.story_skip_taps_without_confirm = 0;
        self.story_choice_taps = 0;
    }
};

// ---- 数值常量（来源行号见注释，禁止顺手"优化"） ----
pub const MAX_TOTAL_STEPS: u32 = 160; // story_phase.rs:326
pub const MAX_UNKNOWN_WAITS: u32 = 44; // :441
pub const MAX_LIST_SETTLE_WAITS: u32 = 8; // :421
pub const MAX_SKIP_TAPS_WITHOUT_CONFIRM: u32 = 3; // :372
pub const MAX_CONSECUTIVE_SAME_QUEST_PHASES: u32 = 16; // :546
pub const MAX_SCROLL_PAGES: usize = 10; // :137,1027
pub const ROW_BUCKET: i32 = 13; // 原 20（1920 系）→ 720 系
pub const ROW_TOLERANCE: i32 = 16; // 原 24（1920 系）→ 720 系
pub const MIN_FUZZY_CHARS: usize = 5; // :160
pub const CHOICE_POINT_COUNT: u32 = 3; // :374-376
/// 参考 `runner/results/modals.rs:56-60`，**只作搜索 ROI**；点击必须取识别命中中心。
pub const STORY_CHOICE_POINTS = [_]Point{
    .{ .x = 0.50, .y = 0.30 },
    .{ .x = 0.50, .y = 0.46 },
    .{ .x = 0.50, .y = 0.60 },
};

const non_story_activity_keywords = [_][]const u8{
    "冠位钻研战",
    "冠位认定战",
    "冠位解放战",
    "冠位戴冠战",
    "搜集种火",
    "打开宝物库",
    "修炼场",
};

const Roman = struct { cp: u21, text: []const u8 };
const romans = [_]Roman{
    .{ .cp = 0x2160, .text = "i" },
    .{ .cp = 0x2161, .text = "ii" },
    .{ .cp = 0x2162, .text = "iii" },
    .{ .cp = 0x2163, .text = "iv" },
    .{ .cp = 0x2164, .text = "v" },
    .{ .cp = 0x2165, .text = "vi" },
    .{ .cp = 0x2166, .text = "vii" },
    .{ .cp = 0x2167, .text = "viii" },
    .{ .cp = 0x2168, .text = "ix" },
    .{ .cp = 0x2169, .text = "x" },
    .{ .cp = 0x2170, .text = "i" },
    .{ .cp = 0x2171, .text = "ii" },
    .{ .cp = 0x2172, .text = "iii" },
    .{ .cp = 0x2173, .text = "iv" },
    .{ .cp = 0x2174, .text = "v" },
    .{ .cp = 0x2175, .text = "vi" },
    .{ .cp = 0x2176, .text = "vii" },
    .{ .cp = 0x2177, .text = "viii" },
    .{ .cp = 0x2178, .text = "ix" },
    .{ .cp = 0x2179, .text = "x" },
};

/// 内部共用：逐码点提取字母数字；`lower=true` 时小写化并映射罗马数字。
fn canonical(alloc: Allocator, s: []const u8, lower: bool) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var i: usize = 0;
    while (i < s.len) {
        const n: usize = std.unicode.utf8ByteSequenceLength(s[i]) catch 1;
        if (i + n > s.len) break;
        const cp = std.unicode.utf8Decode(s[i .. i + n]) catch {
            i += 1;
            continue;
        };
        if (lower) {
            var mapped: ?[]const u8 = null;
            for (romans) |r| {
                if (r.cp == cp) {
                    mapped = r.text;
                    break;
                }
            }
            if (mapped) |text| {
                try out.appendSlice(alloc, text);
                i += n;
                continue;
            }
        }
        if (cp < 128 and std.ascii.isAlphanumeric(@intCast(cp))) {
            const c: u8 = @intCast(cp);
            try out.append(alloc, if (lower) std.ascii.toLower(c) else c);
        }
        i += n;
    }
    return out.toOwnedSlice(alloc);
}

/// `story_phase.rs:19-21`：仅保留字母数字，**保留原大小写**（scroll 签名 + FNV hash 用）。
pub fn canonicalTitle(alloc: Allocator, s: []const u8) ![]u8 {
    return canonical(alloc, s, false);
}

/// `story_phase.rs:853-876`：小写 + 罗马数字 Ⅰ..Ⅹ → i..x + 丢弃非字母数字。
/// 与 `canonicalTitle` 是两个不同函数，不可合并。
pub fn canonicalStoryTitle(alloc: Allocator, s: []const u8) ![]u8 {
    return canonical(alloc, s, true);
}

/// `story_phase.rs:23-30`。
pub fn displayTitle(alloc: Allocator, row: *const StoryQuestRow) ![]u8 {
    const t = std.mem.trim(u8, row.title, " \t\r\n");
    if (t.len > 0) return alloc.dupe(u8, t);
    return std.fmt.allocPrint(alloc, "列表第 {d} 像素行关卡", .{row.row_top});
}

/// `story_phase.rs:32-44`：FNV-1a 32，对 `canonicalTitle` 的 UTF-8 字节。
pub fn storyQuestKey(alloc: Allocator, title: []const u8) !u32 {
    const c = try canonicalTitle(alloc, title);
    defer alloc.free(c);
    var h: u32 = 2166136261;
    for (c) |b| {
        h ^= b;
        h *%= 16777619;
    }
    return if (h == 0) 1 else h;
}

/// `story_phase.rs:46-51`：`(canonicalTitle(title), row_top / 13)` 逐行序列。
pub fn scrollSignature(alloc: Allocator, view: *const StoryQuestListView) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    for (view.rows) |row| {
        const c = try canonicalTitle(alloc, row.title);
        defer alloc.free(c);
        try out.appendSlice(alloc, c);
        try out.append(alloc, '@');
        const bucket = try std.fmt.allocPrint(alloc, "{d}", .{@divTrunc(row.row_top, ROW_BUCKET)});
        defer alloc.free(bucket);
        try out.appendSlice(alloc, bucket);
        try out.append(alloc, '|');
    }
    return out.toOwnedSlice(alloc);
}

fn reason(alloc: Allocator, comptime fmt: []const u8, args: anytype) ![]const u8 {
    return std.fmt.allocPrint(alloc, fmt, args);
}

/// `story_phase.rs:61-93`：五道准入，按顺序短路。null = 通过。
pub fn validateStoryRowEligible(alloc: Allocator, row: *const StoryQuestRow) !?[]const u8 {
    const label = try displayTitle(alloc, row);
    defer alloc.free(label);
    if (row.is_free_quest) return try reason(alloc, "「{s}」是自由关卡，剧情模式已跳过", .{label});
    if (row.locked) return try reason(alloc, "「{s}」尚未开放（前置条件未达成），已跳过", .{label});
    if (row.ap) |ap| {
        if (ap != 0) return try reason(alloc, "当前消耗 {d} AP，只推进 0 AP", .{ap});
    } else return try reason(alloc, "未能读清 AP", .{});
    if (row.cleared == null or row.cleared.?) return try reason(alloc, "未能确认未通关状态", .{});
    if (row.progress) |p| {
        if (row.total) |t| {
            if (t > 0 and p < t) return null;
        }
    }
    return try reason(alloc, "未能读清剩余阶段数", .{});
}

/// `story_phase.rs:95-101`。
pub fn isNonStoryActivityScreen(view: *const StoryQuestListView) bool {
    if (view.rows.len == 0) return false;
    for (view.rows) |row| {
        var matched = false;
        for (non_story_activity_keywords) |kw| {
            if (std.mem.indexOf(u8, row.title, kw) != null) {
                matched = true;
                break;
            }
        }
        if (!matched) return false;
    }
    return true;
}

fn codepointLen(s: []const u8) usize {
    return std.unicode.utf8CountCodepoints(s) catch s.len;
}

/// `story_phase.rs:143-168`：仅容忍尾部 1–2 个 ASCII 字母数字的 OCR 抖动。
pub fn storyTitlesFuzzySame(alloc: Allocator, a: []const u8, b: []const u8) bool {
    const ca = canonicalStoryTitle(alloc, a) catch return false;
    defer alloc.free(ca);
    const cb = canonicalStoryTitle(alloc, b) catch return false;
    defer alloc.free(cb);
    if (ca.len == 0 or cb.len == 0) return false;
    if (std.mem.eql(u8, ca, cb)) return true;
    const short = if (codepointLen(ca) <= codepointLen(cb)) ca else cb;
    const long = if (short.ptr == ca.ptr) cb else ca;
    if (codepointLen(short) < MIN_FUZZY_CHARS) return false;
    if (!std.mem.startsWith(u8, long, short)) return false;
    const suffix = long[short.len..];
    const n = codepointLen(suffix);
    if (n < 1 or n > 2) return false;
    for (suffix) |c| {
        if (!std.ascii.isAlphanumeric(c)) return false;
    }
    return true;
}

/// `story_phase.rs:177-213`：精确 → 模糊 → 位置兜底；歧义即暂停。
pub fn matchStoryRow(alloc: Allocator, rows: []const StoryQuestRow, target: *const StoryQuestRow) !StoryRowMatch {
    const canon = try canonicalStoryTitle(alloc, target.title);
    defer alloc.free(canon);
    if (canon.len > 0) {
        var first: ?*const StoryQuestRow = null;
        var second = false;
        for (rows) |*row| {
            if (row.is_free_quest) continue;
            const c = try canonicalStoryTitle(alloc, row.title);
            defer alloc.free(c);
            if (!std.mem.eql(u8, c, canon)) continue;
            if (first == null) first = row else {
                second = true;
                break;
            }
        }
        if (second) return .ambiguous;
        if (first) |f| return .{ .unique = f };
        first = null;
        for (rows) |*row| {
            if (row.is_free_quest) continue;
            if (!storyTitlesFuzzySame(alloc, row.title, target.title)) continue;
            if (first == null) first = row else {
                second = true;
                break;
            }
        }
        if (second) return .ambiguous;
        if (first) |f| return .{ .unique = f };
        return .absent;
    }
    // 标题完全读不出：按行位置兜底（720 系，容差 16px）。
    var first: ?*const StoryQuestRow = null;
    var second = false;
    for (rows) |*row| {
        if (row.is_free_quest) continue;
        const d = @abs(row.row_top - target.row_top);
        if (d > ROW_TOLERANCE) continue;
        if (first == null) first = row else {
            second = true;
            break;
        }
    }
    if (second) return .ambiguous;
    if (first) |f| return .{ .unique = f };
    return .absent;
}

pub fn findMatchingStoryRow(alloc: Allocator, rows: []const StoryQuestRow, target: *const StoryQuestRow) !?*const StoryQuestRow {
    return switch (try matchStoryRow(alloc, rows, target)) {
        .unique => |u| u,
        else => null,
    };
}

/// `story_phase.rs:103-141`。
pub fn selectNextStoryRow(
    alloc: Allocator,
    view: *const StoryQuestListView,
    active_title: ?[]const u8,
    visited_scrolls: []const []const u8,
) !StoryListDecision {
    var picked: ?*const StoryQuestRow = null;
    for (view.rows) |*row| {
        if (row.is_free_quest or row.locked or (row.cleared != null and row.cleared.?)) continue;
        if (picked == null) picked = row;
        if (active_title) |title| {
            if (storyTitlesFuzzySame(alloc, row.title, title)) {
                picked = row;
                break;
            }
        }
    }
    if (picked) |row| {
        if (try validateStoryRowEligible(alloc, row)) |why| return .{ .pause = why };
        return .{ .enter = row.* };
    }
    if (view.rows.len == 0 and visited_scrolls.len == 0)
        return .{ .pause = try reason(alloc, "未识别到剧情关卡列表，请手动停在列表页", .{}) };
    const sig = try scrollSignature(alloc, view);
    defer alloc.free(sig);
    if (view.at_bottom or visited_scrolls.len >= MAX_SCROLL_PAGES) return .done;
    for (visited_scrolls) |v| {
        if (std.mem.eql(u8, v, sig)) return .done;
    }
    return .scroll_down;
}

/// `story_phase.rs:225-272`。
pub fn verifyStoryProgressAdvanced(
    alloc: Allocator,
    before: *const StoryQuestRow,
    after: *const StoryQuestListView,
) !PhaseOutcome {
    switch (try matchStoryRow(alloc, after.rows, before)) {
        .ambiguous => return .{ .pause = try reason(alloc, "多个同名/近似标题，无法唯一核对进度", .{}) },
        .absent => return .completed,
        .unique => |row| {
            if (row.cleared != null and row.cleared.?) return .completed;
            if (row.ap != before.ap) {
                if (before.progress) |p| {
                    if (before.total) |t| {
                        if (p + 1 >= t) return .completed;
                    }
                }
                return .{ .pause = try reason(alloc, "同标题关卡费用变化，已安全暂停核对", .{}) };
            }
            if (before.progress) |prev| {
                if (row.progress) |curr| {
                    if (curr > prev) return .advanced;
                }
            }
            return .{ .pause = try reason(alloc, "尚未读到剧情进度变化", .{}) };
        },
    }
}

/// `story_phase.rs:324-448`：严格优先级，不可调换。
pub fn phaseNext(route: *StoryPhaseRoute, obs: *const StoryPhaseObservation) StoryPhaseAction {
    route.total_steps += 1;
    if (route.total_steps > MAX_TOTAL_STEPS) return .{ .pause = "单阶段步数超出上限" };
    if (obs.defeat_prompt) return .{ .pause = "败北/续关，绝不消耗圣晶石或令咒" };
    if (obs.screen == .ap_recovery) return .{ .pause = "AP 恢复弹窗，绝不消耗苹果或圣晶石" };

    if (obs.start_confirm) |p| {
        route.start_confirmed = true;
        route.unknown_waits = 0;
        route.list_settle_waits = 0;
        return .{ .tap = .{ .point = p, .message = "确认开始 0 AP 剧情关卡" } };
    }

    if (obs.screen == .interlude_story) {
        route.story_seen = true;
        route.unknown_waits = 0;
        route.list_settle_waits = 0;
        if (obs.story_skip_yes) |p| {
            route.story_skip_taps_without_confirm = 0;
            route.story_choice_taps = 0;
            if (!route.skip_confirm_sent) {
                route.skip_confirm_sent = true;
                return .{ .tap = .{ .point = p, .message = "确认跳过剧情" } };
            }
            return .{ .wait = "等待跳过剧情生效" };
        }
        route.skip_confirm_sent = false;
        if (obs.story_skip) |p| {
            if (route.story_skip_taps_without_confirm >= MAX_SKIP_TAPS_WITHOUT_CONFIRM) {
                route.story_skip_taps_without_confirm = 0;
                const idx: usize = @intCast(route.story_choice_taps % CHOICE_POINT_COUNT);
                route.story_choice_taps += 1;
                // 只取搜索 ROI；调用方须用识别命中中心替换点，读不到即暂停。
                return .{ .tap = .{ .point = STORY_CHOICE_POINTS[idx], .message = "检测到剧情分支选项，自动选择后继续跳过" } };
            }
            route.story_skip_taps_without_confirm += 1;
            return .{ .tap = .{ .point = p, .message = "跳过剧情" } };
        }
        return .{ .wait = "等待剧情按钮就绪" };
    }
    route.story_skip_taps_without_confirm = 0;

    switch (obs.screen) {
        .support_select, .team_confirm, .battle, .attack => {
            route.unknown_waits = 0;
            route.list_settle_waits = 0;
            if (route.battle_completed) return .{ .pause = "战斗已完成但再次回到助战/编队或战斗页" };
            route.battle_started = true;
            return .{ .hand_off_battle = .{ .direct_battle = obs.screen == .battle or obs.screen == .attack } };
        },
        else => {},
    }

    if (obs.completion_tap) |c| {
        route.completion_seen = true;
        route.unknown_waits = 0;
        route.list_settle_waits = 0;
        return .{ .tap = .{ .point = c.point, .message = c.message } };
    }

    if (obs.list_visible) {
        if (route.activitySeen()) return .settled;
        route.list_settle_waits += 1;
        if (route.list_settle_waits >= MAX_LIST_SETTLE_WAITS) return .{ .pause = "点选后未进入剧情或助战" };
        return .{ .wait = "等待剧情关卡打开" };
    }

    if (obs.screen == .unknown) {
        if (obs.reward_continue_only) |p| {
            route.completion_seen = true;
            route.unknown_waits = 0;
            return .{ .tap = .{ .point = p, .message = "按通关提示继续" } };
        }
    }

    route.unknown_waits += 1;
    if (route.unknown_waits >= MAX_UNKNOWN_WAITS) return .{ .pause = "未识别画面/特殊过场" };
    return .{ .wait = "等待剧情或过场画面切换" };
}
