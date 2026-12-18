//! 飞书长连接（Stream 模式）：bootstrap → WebSocket → pbbp2 protobuf 帧 → `im.message.receive_v1`。
//!
//! 传输层复用 vendored karlseguin/websocket.zig（MIT, Zig 0.17）。
//! 帧协议逐字节兼容官方 SDK 的 pbbp2.Frame（参照 multica-ai/multica 的帧格式实现）：
//!   SeqID(1) / LogID(2) / Service(3) / Method(4) 为 proto2 required，即使为 0 也必须编码；
//!   Headers(5) 为 repeated {key(1), value(2)}；PayloadEncoding(6)/PayloadType(7)/LogIDNew(9)
//!   为 opt string 但也无条件编码；Payload(8) 非空才编码。
//! Data 帧（Method=1）须在原帧上把 payload 换成 {"code":200,...} 回 ACK（3 秒内）。
//!
//! 命令层不直接 import engine（避免 notify↔engine 循环），通过 Hooks 函数指针派发。

const std = @import("std");
const api = @import("../protocol/api.zig");
const notify = @import("notify.zig");
const notify_feishu = @import("notify_feishu.zig");
const websocket = @import("websocket");

pub const Hooks = struct {
    ptr: *anyopaque,
    status: *const fn (ptr: *anyopaque, alloc: std.mem.Allocator) anyerror![]u8,
    tasks: *const fn (ptr: *anyopaque, alloc: std.mem.Allocator) anyerror![]u8,
    start: *const fn (ptr: *anyopaque, task_id: []const u8) anyerror!void,
    stop: *const fn (ptr: *anyopaque) void,
    logs: *const fn (ptr: *anyopaque, alloc: std.mem.Allocator, n: usize) anyerror![]u8,
};

pub var hooks: ?Hooks = null;

// ---------------------------------------------------------------- protobuf Frame

const Header = struct { key: []const u8 = "", value: []const u8 = "" };

const Frame = struct {
    seq_id: u64 = 0,
    log_id: u64 = 0,
    service: i64 = 0,
    method: i64 = 0,
    headers: [16]Header = undefined,
    headers_len: usize = 0,
    payload: []const u8 = "",
    chunk_sum: usize = 0,
    chunk_seq: usize = 0,
    message_id: []const u8 = "",
};

fn readVarint(bytes: []const u8, pos: *usize) !u64 {
    var result: u64 = 0;
    var shift: u6 = 0;
    while (pos.* < bytes.len) {
        const b = bytes[pos.*];
        pos.* += 1;
        result |= @as(u64, b & 0x7f) << shift;
        if ((b & 0x80) == 0) return result;
        if (shift >= 63) return error.BadVarint;
        shift += 7;
    }
    return error.BadVarint;
}

fn writeVarint(w: *std.Io.Writer, value: u64) !void {
    var v = value;
    while (v >= 0x80) {
        try w.writeByte(@as(u8, @intCast(v & 0x7f)) | 0x80);
        v >>= 7;
    }
    try w.writeByte(@as(u8, @intCast(v)));
}

fn writeBytesField(w: *std.Io.Writer, tag: u8, bytes: []const u8) !void {
    try w.writeByte(tag);
    try writeVarint(w, bytes.len);
    try w.writeAll(bytes);
}

fn decode(bytes: []const u8) !Frame {
    var f = Frame{};
    var pos: usize = 0;
    while (pos < bytes.len) {
        const key = try readVarint(bytes, &pos);
        const field = key >> 3;
        const wire = key & 7;
        switch (wire) {
            0 => {
                const v = try readVarint(bytes, &pos);
                switch (field) {
                    1 => f.seq_id = v,
                    2 => f.log_id = v,
                    3 => f.service = @bitCast(v),
                    4 => f.method = @bitCast(v),
                    else => {},
                }
            },
            2 => {
                const n: usize = @intCast(try readVarint(bytes, &pos));
                if (pos + n > bytes.len) return error.BadFrame;
                const val = bytes[pos .. pos + n];
                pos += n;
                switch (field) {
                    5 => {
                        if (f.headers_len < f.headers.len) {
                            var hp: usize = 0;
                            var h = Header{};
                            while (hp < val.len) {
                                const hk = try readVarint(val, &hp);
                                const hf = hk >> 3;
                                const hw = hk & 7;
                                if (hw != 2) return error.BadFrame;
                                const hn: usize = @intCast(try readVarint(val, &hp));
                                if (hp + hn > val.len) return error.BadFrame;
                                const s = val[hp .. hp + hn];
                                hp += hn;
                                if (hf == 1) h.key = s else if (hf == 2) h.value = s;
                            }
                            f.headers[f.headers_len] = h;
                            f.headers_len += 1;
                        }
                    },
                    8 => f.payload = val,
                    else => {},
                }
            },
            else => return error.BadFrame,
        }
    }
    for (f.headers[0..f.headers_len]) |h| {
        if (std.mem.eql(u8, h.key, "message_id")) f.message_id = h.value;
        if (std.mem.eql(u8, h.key, "sum")) f.chunk_sum = std.fmt.parseInt(usize, h.value, 10) catch 0;
        if (std.mem.eql(u8, h.key, "seq")) f.chunk_seq = std.fmt.parseInt(usize, h.value, 10) catch 0;
    }
    return f;
}

fn encode(w: *std.Io.Writer, f: *const Frame, payload: []const u8) !void {
    try w.writeByte(0x08);
    try writeVarint(w, f.seq_id);
    try w.writeByte(0x10);
    try writeVarint(w, f.log_id);
    try w.writeByte(0x18);
    try writeVarint(w, @bitCast(@as(i64, f.service)));
    try w.writeByte(0x20);
    try writeVarint(w, @bitCast(@as(i64, f.method)));
    for (f.headers[0..f.headers_len]) |h| {
        var hb = std.Io.Writer.Allocating.init(std.heap.smp_allocator);
        defer hb.deinit();
        try writeBytesField(&hb.writer, 0x0a, h.key);
        try writeBytesField(&hb.writer, 0x12, h.value);
        try writeBytesField(w, 0x2a, hb.writer.buffered());
    }
    try writeBytesField(w, 0x32, ""); // payload_encoding
    try writeBytesField(w, 0x3a, ""); // payload_type
    if (payload.len > 0) try writeBytesField(w, 0x42, payload);
    try writeBytesField(w, 0x4a, ""); // LogIDNew
}

// ---------------------------------------------------------------- 会话

const Session = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    channel: *anyopaque,
    ctx: *anyopaque,
    stop: std.atomic.Value(bool) = .init(false),
    thread: ?std.Thread = null,
    client: ?*websocket.Client = null,
};

var sessions_mutex: std.Io.Mutex = .init;
var sessions: std.ArrayList(*Session) = .empty;

pub fn start(allocator: std.mem.Allocator, io: std.Io, channel: *anyopaque, ctx: *anyopaque) !void {
    const c = notify_feishu.channelConfig(channel, allocator);
    // /callback/ws/endpoint 用 app_id + app_secret 直接换一次性 wss 地址，
    // 不额外带 tenant_access_token（带了反而 9499 Bad Request）。
    const body = std.fmt.allocPrint(allocator, "{{\"AppID\":\"{s}\",\"AppSecret\":\"{s}\"}}", .{ c.app_id, c.app_secret }) catch return error.OutOfMemory;
    defer allocator.free(body);
    const endpoint_url = if (std.mem.eql(u8, c.domain, "lark")) "https://open.larksuite.com/callback/ws/endpoint" else "https://open.feishu.cn/callback/ws/endpoint";
    const raw = try notify_feishu.postJson(allocator, io, endpoint_url, body, &.{});
    defer allocator.free(raw);
    const wss_url = try endpointUrl(allocator, raw);
    defer allocator.free(wss_url);

    const parsed = try std.Uri.parse(wss_url);
    const host = if (parsed.host) |h| (switch (h) {
        .raw => |r| r,
        .percent_encoded => |p| p,
    }) else return error.BadEndpoint;
    const port: u16 = if (parsed.port) |p| p else 443;
    const path: []const u8 = switch (parsed.path) {
        .raw => |r| if (r.len > 0) r else "/",
        .percent_encoded => |p| if (p.len > 0) p else "/",
    };
    const query: []const u8 = if (parsed.query) |qc| switch (qc) {
        .raw => |r| r,
        .percent_encoded => |q| q,
    } else "";
    const request_path = if (query.len > 0)
        std.fmt.allocPrint(allocator, "{s}?{s}", .{ path, query }) catch return error.OutOfMemory
    else
        allocator.dupe(u8, path) catch return error.OutOfMemory;
    defer allocator.free(request_path);

    const s = try allocator.create(Session);
    s.* = .{ .allocator = allocator, .io = io, .channel = channel, .ctx = ctx };
    sessions_mutex.lockUncancelable(io);
    defer sessions_mutex.unlock(io);
    try sessions.append(allocator, s);
    const thread_host = try allocator.dupe(u8, host);
    const thread_path = try allocator.dupe(u8, request_path);
    s.thread = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, sessionLoop, .{ s, thread_host, port, thread_path }) catch {
        allocator.free(thread_host);
        allocator.free(thread_path);
        _ = sessions.pop();
        allocator.destroy(s);
        return error.ThreadFailed;
    };
}

pub fn stop(io: std.Io, channel: *anyopaque) void {
    sessions_mutex.lockUncancelable(io);
    defer sessions_mutex.unlock(io);
    for (sessions.items) |s| {
        if (s.channel == channel) s.stop.store(true, .release);
    }
}

fn sessionLoop(s: *Session, host: []u8, port: u16, path: []const u8) void {
    defer {
        s.allocator.free(host);
        s.allocator.free(@constCast(path));
    }
    defer {
        sessions_mutex.lockUncancelable(s.io);
        for (sessions.items, 0..) |item, i| {
            if (item == s) {
                _ = sessions.orderedRemove(i);
                break;
            }
        }
        sessions_mutex.unlock(s.io);
        s.allocator.destroy(s);
    }

    var client = websocket.Client.init(s.io, s.allocator, .{
        .host = host,
        .port = port,
        .tls = true,
        .max_size = 1 << 20,
    }) catch return;
    defer client.deinit();
    s.client = &client;
    var host_header: [512]u8 = undefined;
    const hh = std.fmt.bufPrint(&host_header, "Host: {s}", .{host}) catch return;
    client.handshake(path, .{ .headers = hh, .timeout_ms = 10_000 }) catch return;
    client.readTimeout(1000) catch {};

    var chunks = std.StringHashMap(std.ArrayList(u8)).init(s.allocator);
    defer {
        var it = chunks.valueIterator();
        while (it.next()) |v| v.deinit(s.allocator);
        chunks.deinit();
    }

    while (!s.stop.load(.acquire)) {
        const maybe = client.read() catch {
            if (s.stop.load(.acquire)) return;
            // 读超时用于轮询停止标志；其它传输错误也先退避重连由上层重建。
            continue;
        };
        const msg = maybe orelse continue;
        defer client.done(msg);
        switch (msg.type) {
            .ping => client.writePong(msg.data) catch {},
            .pong => {},
            .close => return,
            .text, .binary => {
                const frame = decode(msg.data) catch continue;
                if (frame.method == 1) {
                    const payload = assemble(s, &chunks, frame) catch continue;
                    // 3 秒内 ACK：先回执再处理命令。
                    ackFrame(&client, &frame) catch {};
                    if (payload.len > 0) handlePayload(s, payload) catch {};
                }
            },
        }
    }
}

fn assemble(s: *Session, chunks: *std.StringHashMap(std.ArrayList(u8)), frame: Frame) ![]const u8 {
    if (frame.chunk_sum <= 1) return frame.payload;
    if (frame.message_id.len == 0) return frame.payload;
    const gop = try chunks.getOrPut(frame.message_id);
    if (!gop.found_existing) {
        gop.value_ptr.* = std.ArrayList(u8).empty;
        const key = try s.allocator.dupe(u8, frame.message_id);
        gop.key_ptr.* = key;
    }
    const list = gop.value_ptr;
    const chunk_start = frame.chunk_seq * 16384;
    if (list.items.len < chunk_start) {
        try list.resize(s.allocator, chunk_start);
    }
    if (chunk_start + frame.payload.len > list.items.len) try list.resize(s.allocator, chunk_start + frame.payload.len);
    @memcpy(list.items[chunk_start .. chunk_start + frame.payload.len], frame.payload);
    if (list.items.len < frame.chunk_sum * 16384) return "";
    return list.items[0 .. frame.chunk_sum * 16384];
}

fn ackFrame(client: *websocket.Client, frame: *const Frame) !void {
    var aw = std.Io.Writer.Allocating.init(std.heap.smp_allocator);
    defer aw.deinit();
    try encode(&aw.writer, frame, "{\"code\":200,\"headers\":null,\"data\":null}");
    const bytes = aw.writer.buffered();
    const mutable = try std.heap.smp_allocator.dupe(u8, bytes);
    defer std.heap.smp_allocator.free(mutable);
    try client.writeBin(mutable);
}

/// 响应形如 {"code":0,"data":{"URL":"wss://...","ClientConfig":{...}}}。
fn endpointUrl(alloc: std.mem.Allocator, text: []const u8) ![]u8 {
    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, text, .{});
    defer parsed.deinit();
    if (parsed.value != .object) return error.BadResponse;
    const data = parsed.value.object.get("data") orelse return error.BadResponse;
    if (data != .object) return error.BadResponse;
    const v = data.object.get("URL") orelse data.object.get("url") orelse return error.BadResponse;
    if (v != .string) return error.BadResponse;
    return alloc.dupe(u8, v.string);
}

// ---------------------------------------------------------------- 命令

fn handlePayload(s: *Session, payload: []const u8) !void {
    const alloc = s.allocator;
    var parsed = std.json.parseFromSlice(std.json.Value, alloc, payload, .{}) catch return;
    defer parsed.deinit();
    if (parsed.value != .object) return;
    const event = parsed.value.object.get("event") orelse return;
    if (event != .object) return;
    const message = event.object.get("message") orelse return;
    if (message != .object) return;
    const chat_id_v = message.object.get("chat_id") orelse return;
    if (chat_id_v != .string) return;
    const chat_id = chat_id_v.string;
    const chat_type_v = message.object.get("chat_type");
    const chat_type: []const u8 = if (chat_type_v != null and chat_type_v.? == .string) chat_type_v.?.string else "p2p";
    const content_v = message.object.get("content") orelse return;
    if (content_v != .string) return;

    var content = std.json.parseFromSlice(std.json.Value, alloc, content_v.string, .{}) catch return;
    defer content.deinit();
    const text_v = content.value.object.get("text") orelse return;
    if (text_v != .string) return;
    var text = std.mem.trim(u8, text_v.string, " \t\r\n");
    // 去掉飞书 @ 占位符（@_user_1 等）。
    while (std.mem.startsWith(u8, text, "@_user_")) {
        if (std.mem.indexOfScalar(u8, text, ' ')) |sp| {
            text = std.mem.trimStart(u8, text[sp..], " \t");
        } else {
            text = "";
            break;
        }
    }

    const sender = event.object.get("sender");
    var open_id: []const u8 = "";
    if (sender != null and sender.? == .object) {
        if (sender.?.object.get("sender_id")) |sid| {
            if (sid == .object) {
                if (sid.object.get("open_id")) |oid| {
                    if (oid == .string) open_id = oid.string;
                }
            }
        }
    }
    const c = notify_feishu.channelConfig(s.channel, alloc);

    // 白名单 fail-closed：空名单拒绝所有；群聊必须 @（mentions 非空）。
    if (c.allowed_users.len == 0) {
        try reply(s, chat_id, "未配置允许的用户（allowed_users），命令已忽略。请在设置里添加你的 open_id。");
        return;
    }
    var allowed = false;
    for (c.allowed_users) |u| {
        if (std.mem.eql(u8, u, open_id)) {
            allowed = true;
            break;
        }
    }
    if (!allowed) {
        try reply(s, chat_id, "你的账号未在白名单中，命令已忽略。");
        return;
    }
    if (std.mem.eql(u8, chat_type, "group")) {
        const mentions = message.object.get("mentions");
        if (mentions == null or mentions.? != .array or mentions.?.array.items.len == 0) return;
    }

    const h = hooks orelse return;
    if (std.mem.eql(u8, text, "/help") or std.mem.eql(u8, text, "帮助")) {
        try reply(s, chat_id, "automation 命令：\n/status 状态\n/tasks 任务列表\n/start <任务id> 启动\n/stop 停止\n/logs [n] 最近日志\n/bind 绑定当前会话为通知目标");
    } else if (std.mem.eql(u8, text, "/status") or std.mem.eql(u8, text, "状态")) {
        const out = try h.status(h.ptr, alloc);
        defer alloc.free(out);
        try reply(s, chat_id, out);
    } else if (std.mem.eql(u8, text, "/tasks") or std.mem.eql(u8, text, "任务列表")) {
        const out = try h.tasks(h.ptr, alloc);
        defer alloc.free(out);
        try reply(s, chat_id, out);
    } else if (std.mem.startsWith(u8, text, "/start ")) {
        const id = std.mem.trim(u8, text[7..], " \t");
        if (id.len == 0) return reply(s, chat_id, "用法：/start <任务id>（用 /tasks 查看）");
        h.start(h.ptr, id) catch |err| {
            const m = try std.fmt.allocPrint(alloc, "启动失败 {s}: {s}", .{ id, @errorName(err) });
            defer alloc.free(m);
            return reply(s, chat_id, m);
        };
        const ok_msg = try std.fmt.allocPrint(alloc, "已启动任务 {s}", .{id});
        defer alloc.free(ok_msg);
        try reply(s, chat_id, ok_msg);
    } else if (std.mem.eql(u8, text, "/stop") or std.mem.eql(u8, text, "停止")) {
        h.stop(h.ptr);
        try reply(s, chat_id, "已停止当前任务");
    } else if (std.mem.startsWith(u8, text, "/logs")) {
        var n: usize = 10;
        const rest = std.mem.trim(u8, text[5..], " \t");
        if (rest.len > 0) n = std.fmt.parseInt(usize, rest, 10) catch 10;
        const out = try h.logs(h.ptr, alloc, @min(n, 30));
        defer alloc.free(out);
        try reply(s, chat_id, out);
    } else if (std.mem.eql(u8, text, "/bind")) {
        try bindChat(s, chat_id);
        try reply(s, chat_id, "已把当前会话设为通知目标");
    }
}

fn reply(s: *Session, chat_id: []const u8, text: []const u8) !void {
    try notify_feishu.sendTextTo(s.channel, s.allocator, chat_id, text);
}

fn bindChat(s: *Session, chat_id: []const u8) !void {
    const hub = notify.global_hub orelse return error.NoHub;
    const alloc = s.allocator;
    const view = try hub.configViewJson(alloc);
    defer alloc.free(view);
    var parsed = try std.json.parseFromSlice(api.NotifyConfig, alloc, view, .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    });
    defer parsed.deinit();
    var channels = std.ArrayList(api.NotifyChannelConfig).empty;
    defer channels.deinit(alloc);
    try channels.appendSlice(alloc, parsed.value.channels);
    if (channels.items.len == 0) return error.NotConfigured;
    const c = &channels.items[0];
    c.receive_id_type = "chat_id";
    c.receive_id = chat_id;
    parsed.value.channels = channels.items;
    const body = try std.json.Stringify.valueAlloc(alloc, parsed.value, .{});
    defer alloc.free(body);
    try hub.setConfigJson(alloc, body);
}

test "protobuf 帧编解码往返" {
    const a = std.testing.allocator;
    var f = Frame{ .seq_id = 7, .log_id = 9, .service = 0, .method = 1 };
    f.headers[0] = .{ .key = "type", .value = "event" };
    f.headers[1] = .{ .key = "message_id", .value = "om_1" };
    f.headers_len = 2;
    var aw = std.Io.Writer.Allocating.init(a);
    defer aw.deinit();
    try encode(&aw.writer, &f, "{\"code\":200}");
    const got = try decode(aw.writer.buffered());
    try std.testing.expectEqual(@as(u64, 7), got.seq_id);
    try std.testing.expectEqual(@as(u64, 9), got.log_id);
    try std.testing.expectEqual(@as(i64, 1), got.method);
    try std.testing.expectEqual(@as(usize, 2), got.headers_len);
    try std.testing.expectEqualStrings("om_1", got.message_id);
    try std.testing.expectEqualStrings("{\"code\":200}", got.payload);
}
