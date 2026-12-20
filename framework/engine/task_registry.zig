//! 通用任务注册表：引擎只按 TaskDef/runner 回调分发，不直接依赖任何游戏任务实现。
//!
//! 游戏包在启动时（如 main/mcp_main 调用 game register）注册任务元数据与运行回调；
//! 运行回调拿到原始 opts JSON 字符串，在任务线程内自行解析为游戏专属选项。

const std = @import("std");
const api = @import("../protocol/api.zig");
const context = @import("context.zig");

/// 任务运行回调：engine 为 *Engine（以 opaque 传递避免通用层反向依赖具体引擎类型），
/// ctx 已完成初始化，opts_json 在任务运行期间保持稳定；回调返回后引擎负责收尾。
pub const TaskRunFn = *const fn (engine: *anyopaque, ctx: *context.Context, task_id: []const u8, opts_json: []const u8) void;

/// 攻略/策略重载结果：count 为通用计数，extra_json 为游戏扩展对象（框架不解释字段）。
pub const StrategyReload = struct {
    count: usize = 0,
    extra_json: []u8 = &.{},
};

/// 攻略/策略文件校验重载回调（由游戏包注册）。
pub const StrategyLoaderFn = *const fn (allocator: std.mem.Allocator, io: std.Io, custom_path: []const u8, templates_dir: []const u8) anyerror!StrategyReload;

pub const TaskEntry = struct {
    def: api.TaskDef,
    phase: []const u8 = "Phase 4",
    run: ?TaskRunFn = null,
};

/// 写单个任务定义 JSON 对象（不含前后逗号）；供引擎合并 native + flow 任务。
pub fn writeEntry(w: *std.Io.Writer, def: api.TaskDef, phase: []const u8) !void {
    try w.writeAll("{\"id\":\"");
    try api.writeJsonStringContent(w, def.id);
    try w.writeAll("\",\"name\":\"");
    try api.writeJsonStringContent(w, def.name);
    if (def.description.len > 0) {
        try w.writeAll("\",\"description\":\"");
        try api.writeJsonStringContent(w, def.description);
    }
    try w.writeAll("\",\"options\":[");
    for (def.options, 0..) |*o, j| {
        if (j > 0) try w.writeAll(",");
        try writeOption(w, o);
    }
    try w.writeAll("]");
    if (def.group.len > 0) {
        try w.writeAll(",\"group\":\"");
        try api.writeJsonStringContent(w, def.group);
        try w.writeAll("\"");
    }
    const phase_out = if (def.phase.len > 0) def.phase else phase;
    if (phase_out.len > 0) {
        try w.writeAll(",\"phase\":\"");
        try api.writeJsonStringContent(w, phase_out);
        try w.writeAll("\"");
    }
    if (def.hint.len > 0) {
        try w.writeAll(",\"hint\":\"");
        try api.writeJsonStringContent(w, def.hint);
        try w.writeAll("\"");
    }
    if (def.confirm_text.len > 0) {
        try w.writeAll(",\"confirm_text\":\"");
        try api.writeJsonStringContent(w, def.confirm_text);
        try w.writeAll("\"");
    }
    try w.writeAll("}");
}

fn writeOption(w: *std.Io.Writer, o: *const api.OptionDef) !void {
    // 每个字段自己闭合，值永远带引号，末尾只由调用方补逗号/括号，避免引号错位。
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

/// GET /api/tasks 所需 JSON 数组。
pub fn writeAllJson(entries: []const TaskEntry, w: *std.Io.Writer) !void {
    try w.writeAll("[");
    for (entries, 0..) |*d, i| {
        if (i > 0) try w.writeAll(",");
        try writeEntry(w, d.def, d.phase);
    }
    try w.writeAll("]\n");
}
