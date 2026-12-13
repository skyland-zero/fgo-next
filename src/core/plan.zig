//! 操作序列 plan（2026-12-13 数据层落地；执行器见 turn.PlanTurn）。
//!
//! 对照：BBChannel 的操作序列 JSON（每页队伍配置：从者技能、御主技能、换人、
//! 宝具号位、技能释放目标、高级选卡条件）与 MaaFgo 的 Chaldea 方案。
//! 本项目格式（定版，见 docs/best-practices.md §5.6 预设/§5.1 手动序列）：
//!
//! ```json
//! { "turns": [
//!   { "servant_skills": "1-1,2-1,3-1", "master_skills": "1",
//!     "swap_skill": "", "noble_phantasm": 1, "target": 6, "cards": "1,3,5" },
//!   { "servant_skills": "", "cards": "" }
//! ] }
//! ```
//!
//! 语义：turns[i] 对应第 i+1 回合，超出长度回落默认可视评分（不是错误）；
//! `servant_skills` 为 `从者位-技能位` 对（1..3），`master_skills` 为 1..3，
//! `noble_phantasm` 为 1..3 宝具位（0=不放），`target` 为敌方 6/7/8（0=自动选最高血），
//! `cards` 为手卡下标 1..5（空=走选卡打分）。破坏性动作以显式字段表达，
//! 缺省不猜。字符串字段归 Plan 持有（deinit 释放）。

const std = @import("std");
const testing = std.testing;

pub const TurnPlan = struct {
    /// 从者技能序列："p-s,p-s"（p 从者位 1..3，s 技能位 1..3），空=不放。
    servant_skills: []const u8 = "",
    /// 御主技能位（逗号分隔 1..3），空=不放。
    master_skills: []const u8 = "",
    /// 换人服：from-to（1 起槽位号），空=不换。
    swap_skill: []const u8 = "",
    /// 宝具号位 1/2/3，0=不放。
    noble_phantasm: i32 = 0,
    /// 敌方目标 6/7/8，0=自动（最高血）。
    target: i32 = 0,
    /// 手卡下标（逗号分隔 1..5），空=打分选取。
    cards: []const u8 = "",
};

pub const Plan = struct {
    turns: []TurnPlan = &.{},

    pub fn deinit(self: *Plan, allocator: std.mem.Allocator) void {
        for (self.turns) |t| {
            if (t.servant_skills.len > 0) allocator.free(t.servant_skills);
            if (t.master_skills.len > 0) allocator.free(t.master_skills);
            if (t.swap_skill.len > 0) allocator.free(t.swap_skill);
            if (t.cards.len > 0) allocator.free(t.cards);
        }
        if (self.turns.len > 0) allocator.free(self.turns);
        self.* = .{};
    }

    /// 第 turn_no（1 起）回合的计划；超出返回 null（回落评分）。
    pub fn turnFor(self: *const Plan, turn_no: i64) ?*const TurnPlan {
        if (turn_no < 1) return null;
        const idx: usize = @intCast(turn_no - 1);
        if (idx >= self.turns.len) return null;
        return &self.turns[idx];
    }
};

pub const ParseError = error{ InvalidPlan, OutOfMemory, WriteFailed };

fn skipWs(text: []const u8, start: usize) usize {
    var i = start;
    while (i < text.len and (text[i] == ' ' or text[i] == '\t' or text[i] == '\n' or text[i] == '\r')) i += 1;
    return i;
}

/// 在对象文本中找 "key" 后的字符串值（未找到返回 null）。
fn fieldString(alloc: std.mem.Allocator, obj: []const u8, key: []const u8) ParseError!?[]u8 {
    var pat_buf: [48]u8 = undefined;
    const pat = std.fmt.bufPrint(&pat_buf, "\"{s}\"", .{key}) catch return null;
    const ki = std.mem.indexOf(u8, obj, pat) orelse return null;
    var i = skipWs(obj, ki + pat.len);
    if (i >= obj.len or obj[i] != ':') return null;
    i = skipWs(obj, i + 1);
    if (i >= obj.len or obj[i] != '"') return null;
    i += 1;
    var aw = std.Io.Writer.Allocating.init(alloc);
    errdefer aw.deinit();
    while (i < obj.len) {
        const c = obj[i];
        i += 1;
        if (c == '"') break;
        if (c == '\\' and i < obj.len) {
            const e = obj[i];
            i += 1;
            switch (e) {
                '"' => try aw.writer.writeByte('"'),
                '\\' => try aw.writer.writeByte('\\'),
                '/' => try aw.writer.writeByte('/'),
                'n' => try aw.writer.writeByte('\n'),
                't' => try aw.writer.writeByte('\t'),
                'r' => try aw.writer.writeByte('\r'),
                else => try aw.writer.writeByte(e),
            }
            continue;
        }
        try aw.writer.writeByte(c);
    }
    return try aw.toOwnedSlice();
}

/// 在对象文本中找 "key" 后的整数值（未找到返回 fallback）。
fn fieldInt(obj: []const u8, key: []const u8, fallback: i32) i32 {
    var pat_buf: [48]u8 = undefined;
    const pat = std.fmt.bufPrint(&pat_buf, "\"{s}\"", .{key}) catch return fallback;
    const ki = std.mem.indexOf(u8, obj, pat) orelse return fallback;
    var i = skipWs(obj, ki + pat.len);
    if (i >= obj.len or obj[i] != ':') return fallback;
    i = skipWs(obj, i + 1);
    const begin = i;
    if (i < obj.len and obj[i] == '-') i += 1;
    while (i < obj.len and obj[i] >= '0' and obj[i] <= '9') i += 1;
    if (i == begin) return fallback;
    return std.fmt.parseInt(i32, obj[begin..i], 10) catch fallback;
}

/// 解析 plan JSON：定位 "turns" 数组，按对象跨度逐个解析（字段缺省用默认值）。
pub fn parsePlanJson(allocator: std.mem.Allocator, text: []const u8) ParseError!Plan {
    const key = "\"turns\"";
    const ki = std.mem.indexOf(u8, text, key) orelse return error.InvalidPlan;
    var i = skipWs(text, ki + key.len);
    if (i >= text.len or text[i] != ':') return error.InvalidPlan;
    i = skipWs(text, i + 1);
    if (i >= text.len or text[i] != '[') return error.InvalidPlan;
    i += 1;

    var turns: std.ArrayList(TurnPlan) = .empty;
    errdefer {
        for (turns.items) |t| {
            if (t.servant_skills.len > 0) allocator.free(t.servant_skills);
            if (t.master_skills.len > 0) allocator.free(t.master_skills);
            if (t.swap_skill.len > 0) allocator.free(t.swap_skill);
            if (t.cards.len > 0) allocator.free(t.cards);
        }
        turns.deinit(allocator);
    }

    var depth: i32 = 1; // 已在 turns 数组内
    var obj_start: ?usize = null;
    while (i < text.len) {
        const c = text[i];
        switch (c) {
            '{' => {
                if (depth == 1 and obj_start == null) obj_start = i;
                depth += 1;
            },
            '}' => {
                depth -= 1;
                if (depth == 1) {
                    if (obj_start) |s| {
                        const slice = text[s .. i + 1];
                        const t = TurnPlan{
                            .servant_skills = (try fieldString(allocator, slice, "servant_skills")) orelse "",
                            .master_skills = (try fieldString(allocator, slice, "master_skills")) orelse "",
                            .swap_skill = (try fieldString(allocator, slice, "swap_skill")) orelse "",
                            .noble_phantasm = fieldInt(slice, "noble_phantasm", 0),
                            .target = fieldInt(slice, "target", 0),
                            .cards = (try fieldString(allocator, slice, "cards")) orelse "",
                        };
                        // 字段上限守卫：显式拒绝明显非法的值（fail-closed 纪律）。
                        if (t.noble_phantasm < 0 or t.noble_phantasm > 3) return error.InvalidPlan;
                        if (t.target != 0 and (t.target < 6 or t.target > 8)) return error.InvalidPlan;
                        turns.append(allocator, t) catch {
                            if (t.servant_skills.len > 0) allocator.free(t.servant_skills);
                            if (t.master_skills.len > 0) allocator.free(t.master_skills);
                            if (t.swap_skill.len > 0) allocator.free(t.swap_skill);
                            if (t.cards.len > 0) allocator.free(t.cards);
                            return error.OutOfMemory;
                        };
                        obj_start = null;
                    }
                } else if (depth == 0) {
                    break;
                }
            },
            '[' => depth += 1,
            ']' => {
                depth -= 1;
                if (depth == 0) break;
            },
            else => {},
        }
        i += 1;
    }
    if (obj_start != null) return error.InvalidPlan;
    return .{ .turns = turns.toOwnedSlice(allocator) catch return error.OutOfMemory };
}

test "parsePlanJson 解析两回合与默认值" {
    const alloc = testing.allocator;
    const text =
        \\{"turns":[
        \\  {"servant_skills":"1-1,2-1","master_skills":"1","noble_phantasm":2,"target":7,"cards":"1,3,5"},
        \\  {"servant_skills":"3-2","cards":""}
        \\]}
    ;
    var plan = try parsePlanJson(alloc, text);
    defer plan.deinit(alloc);
    try testing.expectEqual(@as(usize, 2), plan.turns.len);
    try testing.expectEqualStrings("1-1,2-1", plan.turns[0].servant_skills);
    try testing.expectEqualStrings("1", plan.turns[0].master_skills);
    try testing.expectEqual(@as(i32, 2), plan.turns[0].noble_phantasm);
    try testing.expectEqual(@as(i32, 7), plan.turns[0].target);
    try testing.expectEqualStrings("1,3,5", plan.turns[0].cards);
    try testing.expectEqual(@as(i32, 0), plan.turns[1].noble_phantasm);
    try testing.expectEqualStrings("3-2", plan.turns[1].servant_skills);
    try testing.expect(plan.turnFor(1) != null);
    try testing.expect(plan.turnFor(3) == null);
}

test "parsePlanJson 非法输入与越界值被拒" {
    const alloc = testing.allocator;
    try testing.expectError(error.InvalidPlan, parsePlanJson(alloc, "{}"));
    try testing.expectError(error.InvalidPlan, parsePlanJson(alloc, "{\"turns\":[{\"noble_phantasm\":9}]}"));
    try testing.expectError(error.InvalidPlan, parsePlanJson(alloc, "{\"turns\":[{\"target\":4}]}"));
}

test "parsePlanJson 空 turns 合法" {
    const alloc = testing.allocator;
    var plan = try parsePlanJson(alloc, "{\"turns\":[]}");
    defer plan.deinit(alloc);
    try testing.expectEqual(@as(usize, 0), plan.turns.len);
    try testing.expect(plan.turnFor(1) == null);
}
