//! NativeRegistry：游戏 native 任务/操作注册表（TSX 可经 ctx.runNative 调用）。
//!
//! 游戏包在构建/启动时注册 static 描述；是否允许某个 flow 调用由 flow.json
//! capabilities.native_tasks 白名单决定（见 vm.hostRunNative）。

const std = @import("std");
const core = @import("../engine/context.zig");

pub const Handler = *const fn (ctx: *core.Context, args_json: []const u8) bool;

pub const TaskMeta = struct {
    id: []const u8,
    title: []const u8 = "",
    description: []const u8 = "",
};

pub const TaskDef = struct {
    id: []const u8,
    title: []const u8 = "",
    description: []const u8 = "",
    run: Handler,
};

pub const NativeRegistry = struct {
    allocator: std.mem.Allocator,
    tasks: std.ArrayList(TaskDef) = .empty,

    pub fn init(allocator: std.mem.Allocator) NativeRegistry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *NativeRegistry) void {
        self.tasks.deinit(self.allocator);
    }

    pub fn register(self: *NativeRegistry, def: TaskDef) void {
        if (self.find(def.id) != null) return;
        self.tasks.append(self.allocator, def) catch {};
    }

    pub fn find(self: *const NativeRegistry, id: []const u8) ?TaskDef {
        for (self.tasks.items) |d| {
            if (std.mem.eql(u8, d.id, id)) return d;
        }
        return null;
    }

    pub fn count(self: *const NativeRegistry) usize {
        return self.tasks.items.len;
    }
};
