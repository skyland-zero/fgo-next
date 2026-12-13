//! 前后端契约（DTO + 路由常量）。
//!
//! 字段名逐字对应旧 Go 工程 internal/api/service.go 的 JSON 标签，
//! 前端 ui/src/types.ts 与本文件一一镜像；改一处必须改两处。
//! 本文件只放纯数据，不依赖任何实现。

pub const protocol_version: u32 = 1;
pub const server_version: []const u8 = "0.1.0";

// 默认端口 60715：含生日 0715（6|0715）。该号落在 IANA Dynamic 段
// (49152-65535)，Windows 临时端口池也在这个范围，启动绑定有小概率
// 撞上临时分配——所以 main.zig 的监听做了 60715→60724 顺序顺延兜底。
// 开发/回放实例用 60716。
pub const default_addr: []const u8 = "127.0.0.1:60715";
pub const dev_addr: []const u8 = "127.0.0.1:60716";

pub const status_route = "/api/status";
pub const version_route = "/api/version";
pub const devices_route = "/api/devices";
pub const connect_route = "/api/device/connect";
pub const tasks_route = "/api/tasks";
pub const task_start_route = "/api/tasks/start";
pub const task_stop_route = "/api/tasks/stop";
pub const screenshot_route = "/api/screenshot";
pub const events_route = "/api/events";
pub const reload_route = "/api/admin/reload";

pub const Status = struct {
    connected: bool = false,
    device: []const u8 = "",
    task_id: []const u8 = "",
    task_name: []const u8 = "",
    stage: []const u8 = "",
    turn: i64 = 0,
    progress: []const u8 = "",
    updated_at: []const u8 = "",
};

pub const VersionInfo = struct {
    impl: []const u8 = "zig",
    protocol: u32 = protocol_version,
    version: []const u8 = server_version,
};

pub const DeviceInfo = struct {
    serial: []const u8,
    name: []const u8 = "",
    state: []const u8 = "",
    kind: []const u8 = "",
    is_emulator: bool = false,
    current: bool = false,
};

pub const OptionDef = struct {
    key: []const u8,
    label: []const u8,
    /// "text" | "number" | "bool" | "select" | "textarea"
    type: []const u8,
    default: []const u8 = "",
    choices: []const []const u8 = &.{},
    help: []const u8 = "",
};

pub const TaskDef = struct {
    id: []const u8,
    name: []const u8,
    description: []const u8 = "",
    options: []const OptionDef = &.{},
    /// 分组（基础流程/战斗相关/日常行为/其他），附加字段，空=未分组。
    group: []const u8 = "",
};

pub const Event = struct {
    /// "log" | "status" | "frame" | "error"
    kind: []const u8,
    time: []const u8 = "",
    level: []const u8 = "",
    message: []const u8 = "",
    /// frame 事件附带：帧序号，UI 据此去重拉截图。
    seq: ?u64 = null,
    status: ?Status = null,
};

const std = @import("std");

/// 把字符串按 JSON 规则转义后写入 writer（不含外层引号）。
pub fn writeJsonStringContent(writer: *std.Io.Writer, s: []const u8) !void {
    for (s) |ch| {
        switch (ch) {
            '"' => try writer.writeAll("\\\""),
            '\\' => try writer.writeAll("\\\\"),
            '\n' => try writer.writeAll("\\n"),
            '\r' => try writer.writeAll("\\r"),
            '\t' => try writer.writeAll("\\t"),
            else => if (ch < 0x20) {
                try writer.print("\\u{x:0>4}", .{ch});
            } else {
                try writer.writeByte(ch);
            },
        }
    }
}

test "JSON 字符串转义" {
    const testing = std.testing;
    var aw = std.Io.Writer.Allocating.init(testing.allocator);
    defer aw.deinit();
    try writeJsonStringContent(&aw.writer, "a\"b\\c\nd\te\x01f");
    try testing.expectEqualStrings("a\\\"b\\\\c\\nd\\te\\u0001f", aw.writer.buffered());
}

test "默认端口包含生日并落在顺延区间内" {
    const testing = @import("std").testing;
    try testing.expectEqualStrings("127.0.0.1:60715", default_addr);
    try testing.expectEqualStrings("127.0.0.1:60716", dev_addr);
    try testing.expectEqual(@as(u32, 1), protocol_version);
}
