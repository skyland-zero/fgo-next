//! Boss/打法预设库（机制模板 + 用户可选，2026-12-13）。
//!
//! 数据在 `games/fgo/tables/presets.json`（内嵌），每条 = id/name/description/quest_tag + 回合计划
//! （格式同 plan.zig，`servant_skills:"all"` 表示前排三位依次施放三个技能）。
//! 纪律（docs/best-practices.md §5.6）：预设只是数据，命中才用、执行仍走识别驱动；
//! 内置条目是**机制模板**（保守/爆发/宝具循环/充能压制），具体 Boss 条目须有回放或
//! 实机证据后补入；匹配条件当前只支持显式 id 与 quest 标签子串，确证不了不套用。

const std = @import("std");
const plan_mod = @import("plan.zig");

const presets_json = @embedFile("builtin_presets");

pub const Preset = struct {
    id: []u8,
    name: []u8,
    description: []u8,
    quest_tag: []u8,
    plan: plan_mod.Plan,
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

    /// 按 quest 标签匹配（空 tag 视为通配，返回首个命中；不确证不猜）。
    pub fn findByQuestTag(self: *const PresetList, tag: []const u8) ?*const Preset {
        if (tag.len == 0) return null;
        for (self.items) |*p| {
            if (p.quest_tag.len == 0) continue;
            if (std.mem.indexOf(u8, tag, p.quest_tag) != null) return p;
        }
        return null;
    }
};

fn skipWs(text: []const u8, start: usize) usize {
    var i = start;
    while (i < text.len and (text[i] == ' ' or text[i] == '\t' or text[i] == '\n' or text[i] == '\r')) i += 1;
    return i;
}

fn objString(alloc: std.mem.Allocator, obj: []const u8, key: []const u8) ![]u8 {
    var pat_buf: [32]u8 = undefined;
    const pat = std.fmt.bufPrint(&pat_buf, "\"{s}\"", .{key}) catch return error.OutOfMemory;
    const ki = std.mem.indexOf(u8, obj, pat) orelse return alloc.dupe(u8, "");
    var i = skipWs(obj, ki + pat.len);
    if (i >= obj.len or obj[i] != ':') return alloc.dupe(u8, "");
    i = skipWs(obj, i + 1);
    if (i >= obj.len or obj[i] != '"') return alloc.dupe(u8, "");
    i += 1;
    const start = i;
    while (i < obj.len and obj[i] != '"') i += 1;
    return alloc.dupe(u8, obj[start..i]);
}

/// 解析内嵌预设库。返回列表归调用方 deinit。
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
                        .plan = plan_mod.parsePlanJson(allocator, slice) catch plan_mod.Plan{},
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

test "内置预设库解析出机制模板" {
    const alloc = std.testing.allocator;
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
    // 内置条目 quest_tag 均为空，不会误自动命中。
    try std.testing.expect(list.findByQuestTag("x") == null);
}
