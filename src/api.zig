//! 前后端契约（DTO + 路由常量）。
//!
//! 字段名统一采用 snake_case：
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
/// UI WebSocket 主通道（复用 60715 HTTP Upgrade）。
pub const ui_ws_route = "/ws/ui";

// 编队配置 / 从者礼装目录（编队页使用）。
pub const formations_route = "/api/formations";
pub const catalog_servants_route = "/api/catalog/servants";
pub const catalog_equips_route = "/api/catalog/equips";
pub const catalog_image_route = "/api/catalog/image";

// 通知面（可插拔渠道：飞书为第一个实现，后续可加钉钉/Telegram 等）。
pub const notify_config_route = "/api/notify/config";
pub const notify_status_route = "/api/notify/status";
pub const notify_test_route = "/api/notify/test";
pub const notify_register_begin_route = "/api/notify/register/begin";
pub const notify_register_poll_route = "/api/notify/register/poll";
pub const notify_register_cancel_route = "/api/notify/register/cancel";

pub const Status = struct {
    connected: bool = false,
    device: []const u8 = "",
    task_id: []const u8 = "",
    task_name: []const u8 = "",
    stage: []const u8 = "",
    turn: i64 = 0,
    progress: []const u8 = "",
    /// 终端 HUD 探测缓存（-1=未知）：体力当前/上限、御主等级、四种果实持有数。
    ap_current: i64 = -1,
    ap_max: i64 = -1,
    master_level: i64 = -1,
    apples_gold: i64 = -1,
    apples_silver: i64 = -1,
    apples_copper: i64 = -1,
    apples_blue: i64 = -1,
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

/// 通知渠道配置（kind 决定渠道实现，mode 仅 feishu 使用：app / webhook）。
/// 只增字段不改语义；Secret 在 GET 响应里置空并用 has_* 标记"已保存，留空不修改"。
pub const NotifyChannelConfig = struct {
    id: []const u8 = "",
    kind: []const u8 = "feishu",
    enabled: bool = true,
    mode: []const u8 = "app",
    app_id: []const u8 = "",
    app_secret: []const u8 = "",
    domain: []const u8 = "feishu",
    receive_id_type: []const u8 = "open_id",
    receive_id: []const u8 = "",
    webhook_url: []const u8 = "",
    webhook_secret: []const u8 = "",
    allowed_users: []const []const u8 = &.{},
    realtime: bool = true,
    notify_events: []const []const u8 = &.{ "start", "stop", "error", "ap", "progress" },
    progress_cooldown_s: i64 = 60,
    /// 自动日志推送间隔（秒，0=关闭；仅在有新日志时推送消息卡片，默认 60）。
    log_push_interval_s: i64 = 60,
    /// 每次最多推送最新多少条日志（1..50，默认 30）。
    log_push_max: i64 = 30,
    /// 响应附带（保存时忽略）。
    has_app_secret: bool = false,
    has_webhook_secret: bool = false,
    status: []const u8 = "idle",
    last_error: []const u8 = "",
};

pub const NotifyConfig = struct {
    version: u32 = 1,
    channels: []const NotifyChannelConfig = &.{},
};

pub const NotifyStatus = struct {
    configured: bool = false,
    channels: []const NotifyChannelConfig = &.{},
    last_error: []const u8 = "",
};

pub const NotifyRegisterBegin = struct {
    session: []const u8 = "",
    url: []const u8 = "",
    user_code: []const u8 = "",
    expires_in: i64 = 600,
    interval_s: i64 = 5,
};

pub const NotifyRegisterPoll = struct {
    state: []const u8 = "pending", // pending | success | denied | expired | error
    app_id: []const u8 = "",
    app_secret: []const u8 = "",
    open_id: []const u8 = "",
    message: []const u8 = "",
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
