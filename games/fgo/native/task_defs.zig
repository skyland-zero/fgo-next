//! native 任务注册表：仅保留 Zig 原生薄能力（preview/close-game/screenshot）。
//! 其余游戏任务均由 games/fgo/<task>/ Lua 任务提供（启动 id 即任务目录名）。

const std = @import("std");
const fgo = @import("neo_fgo");
const api = fgo.api;

pub const Def = struct {
    def: api.TaskDef,
    /// 计划阶段（仅内部日志用，不进 API）。
    phase: []const u8,
};

pub const defs: []const Def = &.{
    // ------------------------------------------------------------ 基础流程
    .{
        .def = .{
            .id = "preview",
            .name = "实时预览",
            .description = "只连接设备并持续采样画面，用于确认坐标与模板是否对齐。",
            .options = &.{
                .{ .key = "interval", .label = "采样间隔(ms)", .type = "number", .default = "300" },
            },
            .group = "基础流程",
        },
        .phase = "done",
    },
    .{
        .def = .{
            .id = "close-game",
            .name = "关闭游戏",
            .description = "强停游戏进程（仅 ADB 设备支持）。",
            .options = &.{
                .{ .key = "pkg", .label = "游戏包名", .type = "text", .default = "com.bilibili.fatego" },
            },
            .group = "基础流程",
            .hint = "当前连接为 MuMu 高速通道时无法执行强停，请先切换至 ADB 条目。",
            .confirm_text = "确定强制停止游戏进程？未结算的战斗进度可能丢失。",
        },
        .phase = "Phase 4",
    },
    // ------------------------------------------------------------ 其他
    .{
        .def = .{
            .id = "screenshot",
            .name = "截图",
            .description = "立即截取当前界面并保存为 PNG（对应 MaaFgo 截图）。",
            .options = &.{},
            .group = "其他",
        },
        .phase = "Phase 4",
    },
};

pub fn find(id: []const u8) ?*const Def {
    for (defs) |*d| {
        if (std.mem.eql(u8, d.def.id, id)) return d;
    }
    return null;
}

fn writeOption(w: *std.Io.Writer, o: *const api.OptionDef) !void {
    try w.writeAll("{\"key\":\"");
    try api.writeJsonStringContent(w, o.key);
    try w.writeAll("\",\"label\":\"");
    try api.writeJsonStringContent(w, o.label);
    try w.writeAll("\",\"type\":\"");
    try api.writeJsonStringContent(w, o.type);
    try w.writeAll("\"");
    if (o.default.len > 0) {
        try w.writeAll(",\"default\":\"");
        try api.writeJsonStringContent(w, o.default);
        try w.writeAll("\"");
    }
    if (o.choices.len > 0) {
        try w.writeAll(",\"choices\":[");
        for (o.choices, 0..) |c, i| {
            if (i > 0) try w.writeAll(",");
            try w.writeAll("\"");
            try api.writeJsonStringContent(w, c);
            try w.writeAll("\"");
        }
        try w.writeAll("]");
    }
    if (o.help.len > 0) {
        try w.writeAll(",\"help\":\"");
        try api.writeJsonStringContent(w, o.help);
        try w.writeAll("\"");
    }
    if (o.section.len > 0) {
        try w.writeAll(",\"section\":\"");
        try api.writeJsonStringContent(w, o.section);
        try w.writeAll("\"");
    }
    if (o.advanced) {
        try w.writeAll(",\"advanced\":true");
    }
    if (o.choice_titles.len > 0) {
        try w.writeAll(",\"choice_titles\":[");
        for (o.choice_titles, 0..) |c, i| {
            if (i > 0) try w.writeAll(",");
            try w.writeAll("\"");
            try api.writeJsonStringContent(w, c);
            try w.writeAll("\"");
        }
        try w.writeAll("]");
    }
    try w.writeAll("}");
}

/// GET /api/tasks 的 JSON 数组。
pub fn writeAllJson(w: *std.Io.Writer) !void {
    try w.writeAll("[");
    for (defs, 0..) |*d, i| {
        if (i > 0) try w.writeAll(",");
        try w.writeAll("{\"id\":\"");
        try api.writeJsonStringContent(w, d.def.id);
        try w.writeAll("\",\"name\":\"");
        try api.writeJsonStringContent(w, d.def.name);
        if (d.def.description.len > 0) {
            try w.writeAll("\",\"description\":\"");
            try api.writeJsonStringContent(w, d.def.description);
        }
        try w.writeAll("\",\"options\":[");
        for (d.def.options, 0..) |*o, j| {
            if (j > 0) try w.writeAll(",");
            try writeOption(w, o);
        }
        try w.writeAll("]");
        if (d.def.group.len > 0) {
            try w.writeAll(",\"group\":\"");
            try api.writeJsonStringContent(w, d.def.group);
            try w.writeAll("\"");
        }
        const phase_out = if (d.def.phase.len > 0) d.def.phase else d.phase;
        if (phase_out.len > 0) {
            try w.writeAll(",\"phase\":\"");
            try api.writeJsonStringContent(w, phase_out);
            try w.writeAll("\"");
        }
        if (d.def.hint.len > 0) {
            try w.writeAll(",\"hint\":\"");
            try api.writeJsonStringContent(w, d.def.hint);
            try w.writeAll("\"");
        }
        if (d.def.confirm_text.len > 0) {
            try w.writeAll(",\"confirm_text\":\"");
            try api.writeJsonStringContent(w, d.def.confirm_text);
            try w.writeAll("\"");
        }
        try w.writeAll("}");
    }
    try w.writeAll("]\n");
}

test "注册表 id 唯一且齐全" {
    try std.testing.expectEqual(@as(usize, 3), defs.len);
    for (defs, 0..) |*d, i| {
        for (defs[i + 1 ..]) |*other| {
            try std.testing.expect(!std.mem.eql(u8, d.def.id, other.def.id));
        }
        try std.testing.expect(d.def.name.len > 0);
        try std.testing.expect(d.def.group.len > 0);
    }
}

test "按 id 查找任务" {
    const testing = std.testing;
    for ([_][]const u8{ "preview", "close-game", "screenshot" }) |id| {
        try testing.expect(find(id) != null);
    }
    try testing.expectEqual(@as(?*const Def, null), find("no-such-task"));
    try testing.expectEqual(@as(?*const Def, null), find("farm"));
    const preview = find("preview").?;
    try testing.expectEqualStrings("300", preview.def.options[0].default);
    try testing.expectEqualStrings("done", preview.phase);
}

test "任务列表 JSON 形态" {
    const testing = std.testing;
    var aw = std.Io.Writer.Allocating.init(testing.allocator);
    defer aw.deinit();
    try writeAllJson(&aw.writer);
    const s = try aw.toOwnedSlice();
    defer testing.allocator.free(s);
    try testing.expect(std.mem.indexOf(u8, s, "\"id\":\"preview\"") != null);
    try testing.expect(std.mem.indexOf(u8, s, "\"group\":\"基础流程\"") != null);
    try testing.expect(std.mem.indexOf(u8, s, "\"interval\"") != null);

    var parsed = try std.json.parseFromSlice(std.json.Value, testing.allocator, s, .{});
    defer parsed.deinit();
    try testing.expect(parsed.value == .array);
    try testing.expectEqual(@as(usize, defs.len), parsed.value.array.items.len);
    const farm = parsed.value.array.items[2];
    try testing.expect(farm == .object);
    try testing.expectEqualStrings("farm", farm.object.get("id").?.string);
}
