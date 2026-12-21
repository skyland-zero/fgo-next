//! native 任务注册表：仅保留仍由 Zig 承载的高性能/底层任务（preview/close-game/farm/interlude/screenshot）。
//! 其余非热点任务均已迁至 games/fgo/flows/<id>/（TS 流程，启动 id 为 flow:<id>）。

const std = @import("std");
const fgo = @import("fgo_next");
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
    // ------------------------------------------------------------ 战斗相关
    // 兼容保留：UI 菜单已隐藏（见 ui/src/store.ts HIDDEN_MENU_TASK_IDS），
    // 用户入口统一走 TS 外层 flow:farm；此原生版本仅留给 MCP / 调试回退使用。
    .{
        .def = .{
            .id = "farm",
            .name = "自动刷本",
            .description = "自动打完 N 场：可选关、智能/配置施放技能与宝具、助战筛选、吃苹果、统计掉落。",
            .options = &.{
                .{ .key = "times", .label = "战斗次数", .type = "number", .default = "1" },
                .{ .key = "max_turn", .label = "单场回合上限(0=不限制)", .type = "number", .default = "0" },
                .{ .key = "settle_ms", .label = "结算等待(ms)", .type = "number", .default = "60000" },
                .{ .key = "quest", .label = "关卡编号/名称(如 1-0-0-0 或 高文，空=当前)", .type = "text", .default = "" },
                .{ .key = "config", .label = "策略包目录(空=热加载 games/fgo/strategies/dist)", .type = "text", .default = "" },
                .{ .key = "team", .label = "编队编号(0=当前)", .type = "number", .default = "0" },
                .{ .key = "strategy", .label = "回合策略", .type = "select", .default = "auto", .choices = &.{ "auto", "smart", "classic", "cards" } },
                .{ .key = "battle_profile", .label = "战斗风格", .type = "select", .default = "fast", .choices = &.{ "fast", "safe" }, .help = "fast=极限省时(3T/速刷：降延迟/省无用防技/低血留大Buff/多敌自动转火)；safe=稳健高难(防翻车：开生存回血/遇敌满充能放防/稳妥交宝具)" },
                .{ .key = "support", .label = "助战筛选配置JSON(空=模板方式)", .type = "text", .default = "" },
                .{ .key = "skills", .label = "技能/宝具配置JSON(classic用，含换人服)", .type = "textarea", .default = "" },
                .{ .key = "plan", .label = "操作序列plan文件(JSON；空=自动)", .type = "text", .default = "" },
                .{ .key = "preset", .label = "打法预设", .type = "select", .default = "", .choices = &.{ "", "safe", "burst", "np-loop", "charge" } },
                .{ .key = "apples", .label = "苹果数量", .type = "number", .default = "0" },
                .{ .key = "apple_kind", .label = "苹果种类(0金 1银 2铜 3蓝 4彩)", .type = "number", .default = "0" },
                .{ .key = "auto_formation", .label = "自动编队(0否 1是)", .type = "number", .default = "0" },
                .{ .key = "formation_mode", .label = "编队方式", .type = "select", .default = "smart", .choices = &.{ "", "specified", "smart", "auto", "builtin" }, .help = "空=沿用旧编队编号/当前编队；specified=直接指定编队；smart=智能编队（攻略优先，按开关回退）；auto=自动编队；builtin=游戏内置自动编队" },
                .{ .key = "formation_id", .label = "指定/回退编队", .type = "text", .default = "1", .help = "编队槽位号 1-9；指定编队直接使用，智能编队时作为回退指定编队" },
                .{ .key = "formation_fallback_auto", .label = "回退自动编队", .type = "bool", .default = "false", .help = "智能编队/回退指定编队失败后，是否尝试程序自动编队" },
                .{ .key = "formation_fallback_builtin", .label = "回退游戏内置自动编队", .type = "bool", .default = "false", .help = "前序编队失败后，是否切换到第 10 栏使用游戏内置自动编队" },
            },
            .group = "战斗相关",
        },
        .phase = "Phase 3",
    },
    .{
        .def = .{
            .id = "interlude",
            .name = "自动幕间副本",
            .description = "从迦门「幕间物语」列表逐行识别并挑战从者幕间（含专属地图/纯剧情；复用 farm 战斗与助战）。对应 MaaFgo 自动幕间副本。",
            .options = &.{
                .{ .key = "max_challenges", .label = "最多挑战次数(含纯剧情，0=不限)", .type = "number", .default = "10" },
                .{ .key = "skip_story", .label = "跳过纯剧情并计次", .type = "bool", .default = "true" },
                .{ .key = "auto_handle_restrictions", .label = "先发不足时自动编队", .type = "bool", .default = "true" },
                .{ .key = "strategy", .label = "回合策略", .type = "select", .default = "auto", .choices = &.{ "auto", "smart", "classic", "cards" } },
                .{ .key = "battle_profile", .label = "战斗风格", .type = "select", .default = "fast", .choices = &.{ "fast", "safe" }, .help = "fast=极限省时(速刷默认)；safe=稳健高难(防翻车)" },
                .{ .key = "preset", .label = "打法预设", .type = "select", .default = "", .choices = &.{ "", "safe", "burst", "np-loop", "charge" } },
                .{ .key = "config", .label = "策略包目录(空=热加载 games/fgo/strategies/dist)", .type = "text", .default = "" },
                .{ .key = "plan", .label = "操作序列plan文件(JSON；空=自动)", .type = "text", .default = "" },
                .{ .key = "support", .label = "助战筛选配置JSON(空=模板方式)", .type = "text", .default = "" },
                .{ .key = "support_template", .label = "助战定向模板名", .type = "text", .default = "" },
                .{ .key = "skills", .label = "技能/宝具配置JSON(classic用)", .type = "textarea", .default = "" },
                .{ .key = "apples", .label = "苹果数量", .type = "number", .default = "0" },
                .{ .key = "apple_kind", .label = "苹果种类(0金 1银 2铜 3蓝 4彩)", .type = "number", .default = "0" },
                .{ .key = "max_turn", .label = "单场回合上限(0=不限制)", .type = "number", .default = "0" },
                .{ .key = "settle_ms", .label = "结算/进本等待(ms)", .type = "number", .default = "60000" },
                .{ .key = "timeout_ms", .label = "单步超时(ms)", .type = "number", .default = "90000" },
                .{ .key = "formation_mode", .label = "编队方式", .type = "select", .default = "smart", .choices = &.{ "", "specified", "smart", "auto", "builtin" }, .help = "空=沿用旧设置；specified=直接指定编队；smart=智能编队（攻略优先，按开关回退）；auto=自动编队；builtin=游戏内置自动编队" },
                .{ .key = "formation_id", .label = "指定/回退编队", .type = "text", .default = "1", .help = "编队槽位号 1-9；指定编队直接使用，智能编队时作为回退指定编队" },
                .{ .key = "formation_fallback_auto", .label = "回退自动编队", .type = "bool", .default = "false", .help = "智能编队/回退指定编队失败后，是否尝试程序自动编队" },
                .{ .key = "formation_fallback_builtin", .label = "回退游戏内置自动编队", .type = "bool", .default = "false", .help = "前序编队失败后，是否切换到第 10 栏使用游戏内置自动编队" },
            },
            .group = "战斗相关",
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
    try std.testing.expectEqual(@as(usize, 5), defs.len);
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
    for ([_][]const u8{ "preview", "close-game", "farm", "interlude", "screenshot" }) |id| {
        try testing.expect(find(id) != null);
    }
    try testing.expectEqual(@as(?*const Def, null), find("no-such-task"));
    try testing.expectEqual(@as(?*const Def, null), find("mail"));
    const farm = find("farm").?;
    try testing.expectEqualStrings("自动刷本", farm.def.name);
    try testing.expectEqualStrings("Phase 3", farm.phase);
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
    try testing.expect(std.mem.indexOf(u8, s, "\"id\":\"farm\"") != null);
    try testing.expect(std.mem.indexOf(u8, s, "\"group\":\"战斗相关\"") != null);
    try testing.expect(std.mem.indexOf(u8, s, "\"plan\"") != null);

    var parsed = try std.json.parseFromSlice(std.json.Value, testing.allocator, s, .{});
    defer parsed.deinit();
    try testing.expect(parsed.value == .array);
    try testing.expectEqual(@as(usize, defs.len), parsed.value.array.items.len);
    const farm = parsed.value.array.items[2];
    try testing.expect(farm == .object);
    try testing.expectEqualStrings("farm", farm.object.get("id").?.string);
}
