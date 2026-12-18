//! 通用 MCP 工具扩展接口与工具实现共享小工具。
//!
//! 通用 mcp.zig 负责 JSON-RPC 骨架、通用调试工具与运行记录；游戏包通过 Extension
//! 注册自己的只读探针/编队工具。工具 handler 只接收请求 arena 分配器、Io 与 Engine，
//! 返回标准 MCP CallToolResult（content/isError）。

const std = @import("std");
const engine_mod = @import("../engine/engine.zig");
const vision = @import("../vision/vision.zig");

pub const Value = std.json.Value;
pub const Obj = std.json.ObjectMap;
pub const Arr = std.json.Array;

pub const ToolDef = struct {
    name: []const u8,
    description: []const u8,
    schema: []const u8,
};

pub const ToolContext = struct {
    /// 单次 JSON-RPC 请求的 arena 分配器；所有输出与临时结构可随请求释放。
    alloc: std.mem.Allocator,
    io: std.Io,
    engine: *engine_mod.Engine,
};

pub const HandlerFn = *const fn (ctx: *ToolContext, args: Value) anyerror!Value;

pub const Tool = struct {
    def: ToolDef,
    handler: HandlerFn,
};

/// 可选：游戏包为通用 start_task 工具提供的参数说明覆盖（工具名/分发仍由通用 mcp 负责）。
pub const ToolOverride = struct {
    description: ?[]const u8 = null,
    schema: ?[]const u8 = null,
};

pub const SkillDoc = struct {
    id: []const u8,
    name: []const u8,
    description: []const u8,
    path: []const u8,
};

pub const Extension = struct {
    tools: []const Tool = &.{},
    start_task: ?ToolOverride = null,
    /// 游戏包贡献的 MCP 技能文档（框架不硬编码具体游戏文档路径）。
    skills: []const SkillDoc = &.{},
};

// ---------------- 参数小工具 ----------------

pub fn getStr(args: Value, key: []const u8) ?[]const u8 {
    if (args != .object) return null;
    const v = args.object.get(key) orelse return null;
    return switch (v) {
        .string => |s| s,
        else => null,
    };
}

pub fn getInt(args: Value, key: []const u8, default: i64) i64 {
    if (args != .object) return default;
    const v = args.object.get(key) orelse return default;
    return switch (v) {
        .integer => |i| i,
        .float => |f| @intFromFloat(f),
        .string => |s| std.fmt.parseInt(i64, s, 10) catch default,
        else => default,
    };
}

pub fn getFloat(args: Value, key: []const u8, default: f64) f64 {
    if (args != .object) return default;
    const v = args.object.get(key) orelse return default;
    return switch (v) {
        .float => |f| f,
        .integer => |i| @floatFromInt(i),
        .string => |s| std.fmt.parseFloat(f64, s) catch default,
        else => default,
    };
}

pub fn getBool(args: Value, key: []const u8, default: bool) bool {
    if (args != .object) return default;
    const v = args.object.get(key) orelse return default;
    return switch (v) {
        .bool => |b| b,
        .integer => |i| i != 0,
        .string => |s| std.mem.eql(u8, s, "true") or std.mem.eql(u8, s, "1"),
        else => default,
    };
}

pub fn getRect(args: Value) vision.Rect {
    return .{
        .x = @intCast(getInt(args, "x", 0)),
        .y = @intCast(getInt(args, "y", 0)),
        .w = @intCast(getInt(args, "w", 1280)),
        .h = @intCast(getInt(args, "h", 720)),
    };
}

pub fn putString(obj: *Obj, a: std.mem.Allocator, key: []const u8, value: []const u8) !void {
    try obj.put(a, key, .{ .string = value });
}

pub fn putInt(obj: *Obj, a: std.mem.Allocator, key: []const u8, value: i64) !void {
    try obj.put(a, key, .{ .integer = value });
}

pub fn numberValue(comptime T: type, x: T) Value {
    return switch (@typeInfo(T)) {
        .int => .{ .float = @floatFromInt(x) },
        .float => .{ .float = @floatCast(x) },
        else => @compileError("numberValue: expected numeric type"),
    };
}

// ---------------- MCP CallToolResult 构造 ----------------

pub fn textResult(a: std.mem.Allocator, text: []const u8, is_error: bool) !Value {
    var content: Arr = .init(a);
    var item: Obj = .empty;
    try putString(&item, a, "type", "text");
    try putString(&item, a, "text", try a.dupe(u8, text));
    try content.append(.{ .object = item });
    var root: Obj = .empty;
    try root.put(a, "content", .{ .array = content });
    if (is_error) try root.put(a, "isError", .{ .bool = true });
    return .{ .object = root };
}

pub fn ok(a: std.mem.Allocator, text: []const u8) !Value {
    return textResult(a, text, false);
}

pub fn failText(a: std.mem.Allocator, text: []const u8) !Value {
    return textResult(a, text, true);
}

pub fn okValue(a: std.mem.Allocator, value: Value) !Value {
    const text = try std.json.Stringify.valueAlloc(a, value, .{});
    return ok(a, text);
}

pub fn missing(a: std.mem.Allocator, field: []const u8) !Value {
    const msg = try std.fmt.allocPrint(a, "缺少必填参数: {s}", .{field});
    return failText(a, msg);
}

/// 设备类错误优先带引擎最近错误（含 unauthorized/offline 提示）。
pub fn failEngine(ctx: *ToolContext, a: std.mem.Allocator, fallback: []const u8) !Value {
    if (ctx.engine.lastErrorDup(ctx.engine.allocator)) |msg| {
        defer ctx.engine.allocator.free(msg);
        if (msg.len > 0) return failText(a, msg);
    } else |_| {}
    return failText(a, fallback);
}
