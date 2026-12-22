//! Boss/关卡预设（内置模块 + 旧版数据兼容）。
//!
//! 数据源 `games/fgo/tables/presets.json`（内嵌）：每条 = id/name/description/quest_tag + 回合计划。
//! 计划格式：`servant_skills:"1-1,2-1"` 表示前排三位依次施放，`noble_phantasm` 1..3 / 0=不开，
//! `target` 6/7/8 / 0=自动选最高血量，`cards` 1..5 逗号分隔 / 空=自动评分。
//! 规则与执行均在 Lua 战斗引擎（`games/fgo/battle/plan_turn.lua`）；Zig 侧仅保留 `presets_list` 只读查询。

const std = @import("std");
const testing = std.testing;

const presets_json = @embedFile("builtin_presets");
const plan_parser = @import("battle_plan_json.zig");

pub const TurnPlan = @import("battle_plan_json.zig").TurnPlan;
pub const Plan = @import("battle_plan_json.zig").Plan;

pub const Preset = struct {
    id: []u8,
    name: []u8,
    description: []u8,
    quest_tag: []u8,
    plan: Plan,
};

pub const PresetList = struct {
    items: []Preset = &.{},

    pub fn deinit(self: *PresetList, allocator: std.mem.Allocator) void {
        for (self.items) |*p| {
            allocator.free(p.id);
            allocator.free(p.name);
            allocator.free(p.description);
            allocator.free(p.quest_tag);
            p.plan.deinit(allocator);
        }
        if (self.items.len > 0) allocator.free(self.items);
        self.* = .{};
    }

    pub fn find(self: *const PresetList, id: []const u8) ?*const Preset {
        for (self.items) |*p| {
            if (std.mem.eql(u8, p.id, id)) return p;
        }
        return null;
    }

    pub fn findByQuestTag(self: *const PresetList, tag: []const u8) ?*const Preset {
        if (tag.len == 0) return null;
        for (self.items) |*p| {
            if (p.quest_tag.len == 0) continue;
            if (std.mem.indexOf(u8, tag, p.quest_tag) != null) return p;
        }
        return null;
    }
};

const parsePlanJson = plan_parser.parsePlanJson;

fn skipWs(text: []const u8, start: usize) usize {
    var i = start;
    while (i < text.len and (text[i] == ' ' or text[i] == '\t' or text[i] == '\n' or text[i] == '\r')) i += 1;
    return i;
}

fn objString(allocator: std.mem.Allocator, obj: []const u8, key: []const u8) ![]u8 {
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

/// 加载内置预设；返回列表需调用 deinit。
pub fn loadBuiltin(allocator: std.mem.Allocator) !PresetList {
    const text = presets_json;
    var list: std.ArrayList(Preset) = .empty;
    errdefer {
        for (list.items) |*p| {
            allocator.free(p.id);
            allocator.free(p.name);
            allocator.free(p.description);
            allocator.free(p.quest_tag);
            p.plan.deinit(allocator);
        }
        list.deinit(allocator);
    }
    var i: usize = 0;
    var depth: i32 = 0;
    var obj_start: ?usize = null;
    while (i < text.len) {
        const c = text[i];
        if (c == '{') {
            if (depth == 1) obj_start = i;
            depth += 1;
        } else if (c == '}') {
            depth -= 1;
            if (depth == 1) {
                if (obj_start) |s| {
                    const slice = text[s .. i + 1];
                    var p = Preset{
                        .id = try objString(allocator, slice, "id"),
                        .name = try objString(allocator, slice, "name"),
                        .description = try objString(allocator, slice, "description"),
                        .quest_tag = try objString(allocator, slice, "quest_tag"),
                        .plan = parsePlanJson(allocator, slice) catch Plan{},
                    };
                    if (p.id.len == 0) {
                        allocator.free(p.id);
                        allocator.free(p.name);
                        allocator.free(p.description);
                        allocator.free(p.quest_tag);
                        p.plan.deinit(allocator);
                    } else {
                        try list.append(allocator, p);
                    }
                    obj_start = null;
                }
            }
        } else if (c == '[') {
            depth += 1;
        } else if (c == ']') {
            depth -= 1;
        }
        i += 1;
    }
    return .{ .items = try list.toOwnedSlice(allocator) };
}

test "内置预设可解析且包含基础预设" {
    const alloc = testing.allocator;
    var list = try loadBuiltin(alloc);
    defer list.deinit(alloc);
    try std.testing.expect(list.items.len >= 4);
    const burst = list.find("burst").?;
    try std.testing.expect(burst.plan.turns.len >= 2);
    try std.testing.expectEqualStrings("all", burst.plan.turns[1].servant_skills);
    try std.testing.expectEqual(@as(i32, 1), burst.plan.turns[1].noble_phantasm);
    const safe = list.find("safe").?;
    try std.testing.expectEqual(@as(usize, 0), safe.plan.turns.len);
    try std.testing.expect(list.find("nope") == null);
    try std.testing.expect(list.findByQuestTag("x") == null);
}
