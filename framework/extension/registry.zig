//! Generic game extension registry: named capabilities, event kinds, status provider,
//! lifecycle observers and context hooks. The framework never knows game-specific fields.

const std = @import("std");
const api = @import("../protocol/api.zig");
const context_mod = @import("../engine/context.zig");

pub const CapabilityHandler = *const fn (
    ctx: *anyopaque,
    alloc: std.mem.Allocator,
    args_json: []const u8,
    out: *std.Io.Writer,
) anyerror!void;

pub const Capability = struct {
    id: []const u8,
    title: []const u8 = "",
    description: []const u8 = "",
    schema: []const u8 = "{}",
    emits_events: bool = false,
    handler: CapabilityHandler,
};

pub const CapabilityRegistry = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(Capability) = .empty,

    pub fn init(allocator: std.mem.Allocator) CapabilityRegistry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *CapabilityRegistry) void {
        self.items.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn register(self: *CapabilityRegistry, cap: Capability) bool {
        if (cap.id.len == 0) return false;
        for (self.items.items) |existing| {
            if (std.mem.eql(u8, existing.id, cap.id)) return false;
        }
        self.items.append(self.allocator, cap) catch return false;
        return true;
    }

    pub fn find(self: *const CapabilityRegistry, id: []const u8) ?*const Capability {
        for (self.items.items) |*cap| {
            if (std.mem.eql(u8, cap.id, id)) return cap;
        }
        return null;
    }

    pub fn writeListJson(self: *const CapabilityRegistry, w: *std.Io.Writer) !void {
        try w.writeAll("[");
        for (self.items.items, 0..) |cap, i| {
            if (i > 0) try w.writeAll(",");
            try w.writeAll("{\"id\":\"");
            try api.writeJsonStringContent(w, cap.id);
            try w.writeAll("\",\"title\":\"");
            try api.writeJsonStringContent(w, cap.title);
            try w.writeAll("\",\"description\":\"");
            try api.writeJsonStringContent(w, cap.description);
            try w.writeAll("\",\"schema\":");
            try w.writeAll(if (cap.schema.len > 0) cap.schema else "{}");
            try w.print(",\"emits_events\":{s}}}", .{if (cap.emits_events) "true" else "false"});
        }
        try w.writeAll("]");
    }

    pub fn listJson(self: *const CapabilityRegistry, alloc: std.mem.Allocator) ![]u8 {
        var aw = std.Io.Writer.Allocating.init(alloc);
        errdefer aw.deinit();
        try self.writeListJson(&aw.writer);
        return aw.toOwnedSlice();
    }
};

pub const EventKind = struct {
    kind: []const u8,
    label: []const u8,
    default_enabled: bool = false,
};

pub const EventRegistry = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(EventKind) = .empty,

    pub fn init(allocator: std.mem.Allocator) EventRegistry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *EventRegistry) void {
        self.items.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn register(self: *EventRegistry, ev: EventKind) bool {
        if (ev.kind.len == 0) return false;
        for (self.items.items) |existing| {
            if (std.mem.eql(u8, existing.kind, ev.kind)) return false;
        }
        self.items.append(self.allocator, ev) catch return false;
        return true;
    }

    pub fn find(self: *const EventRegistry, kind: []const u8) ?EventKind {
        for (self.items.items) |ev| {
            if (std.mem.eql(u8, ev.kind, kind)) return ev;
        }
        return null;
    }

    pub fn labelFor(self: *const EventRegistry, kind: []const u8) []const u8 {
        if (self.find(kind)) |ev| return ev.label;
        return kind;
    }

    pub fn writeListJson(self: *const EventRegistry, w: *std.Io.Writer) !void {
        try w.writeAll("[");
        for (self.items.items, 0..) |ev, i| {
            if (i > 0) try w.writeAll(",");
            try w.writeAll("{\"kind\":\"");
            try api.writeJsonStringContent(w, ev.kind);
            try w.writeAll("\",\"label\":\"");
            try api.writeJsonStringContent(w, ev.label);
            try w.print("\",\"default_enabled\":{s}}}", .{if (ev.default_enabled) "true" else "false"});
        }
        try w.writeAll("]");
    }
};

pub const StatusWriteFn = *const fn (ptr: *anyopaque, alloc: std.mem.Allocator, out: *std.Io.Writer) anyerror!void;

pub const StatusProvider = struct {
    ptr: *anyopaque,
    write: StatusWriteFn,
};

pub const Lifecycle = struct {
    ptr: *anyopaque,
    on_connected: ?*const fn (ptr: *anyopaque) void = null,
    on_task_finished: ?*const fn (ptr: *anyopaque) void = null,
    on_shutdown: ?*const fn (ptr: *anyopaque) void = null,
    /// 可选：游戏侧过滤或格式化进度通知文案。返回 null 表示抑制通知；否则返回写入 buf 的切片。
    format_progress: ?*const fn (ptr: *anyopaque, stage: []const u8, count: i64, buf: []u8) ?[]const u8 = null,
};

pub const LogObserver = struct {
    ptr: *anyopaque,
    on_log: *const fn (ptr: *anyopaque, level: []const u8, message: []const u8) void,
};

pub const ContextInitFn = *const fn (ptr: *anyopaque, ctx: *context_mod.Context) void;

pub const ContextInit = struct {
    ptr: *anyopaque,
    init_fn: ContextInitFn,
};

test "EventRegistry.writeListJson 输出合法 JSON 且正确转义" {
    const alloc = std.testing.allocator;
    var reg = EventRegistry.init(alloc);
    defer reg.deinit();
    try std.testing.expect(reg.register(.{ .kind = "start", .label = "开始\"测试\"\\1", .default_enabled = true }));
    try std.testing.expect(reg.register(.{ .kind = "stop", .label = "停止", .default_enabled = false }));

    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    try reg.writeListJson(&aw.writer);

    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, aw.writer.buffered(), .{});
    defer parsed.deinit();
    try std.testing.expect(parsed.value == .array);
    try std.testing.expectEqual(@as(usize, 2), parsed.value.array.items.len);
    const first = parsed.value.array.items[0].object;
    try std.testing.expectEqualStrings("start", first.get("kind").?.string);
    try std.testing.expectEqualStrings("开始\"测试\"\\1", first.get("label").?.string);
    try std.testing.expect(first.get("default_enabled").?.bool);
    const second = parsed.value.array.items[1].object;
    try std.testing.expectEqualStrings("stop", second.get("kind").?.string);
    try std.testing.expect(!second.get("default_enabled").?.bool);
}
