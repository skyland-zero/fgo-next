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
    var hbuf: [256]u8 = undefined;
    var hb_fallback: std.Io.Writer.Allocating = .init(std.heap.smp_allocator);
    defer hb_fallback.deinit();
    for (f.headers[0..f.headers_len]) |h| {
        if (h.key.len + h.value.len + 16 <= hbuf.len) {
            var fw = std.Io.Writer.fixed(&hbuf);
            try writeBytesField(&fw, 0x0a, h.key);
            try writeBytesField(&fw, 0x12, h.value);
            try writeBytesField(w, 0x2a, fw.buffered());
        } else {
            hb_fallback.clearRetainingCapacity();
            try writeBytesField(&hb_fallback.writer, 0x0a, h.key);
            try writeBytesField(&hb_fallback.writer, 0x12, h.value);
            try writeBytesField(w, 0x2a, hb_fallback.writer.buffered());
        }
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
    /// 以下三项由 sessions_mutex 保护：协调外部 stop() join 与线程自清理（如 /bind）。
    thread_id: ?std.Thread.Id = null,
    self_destroy: bool = false,
    client_mutex: std.Io.Mutex = .init,
    client: ?*websocket.Client = null,

    fn shutdownSocket(self: *Session) void {
        self.client_mutex.lockUncancelable(self.io);
        defer self.client_mutex.unlock(self.io);
        if (self.client) |c| {
            // 仅 shutdown 唤醒阻塞中的 recv，不调用 close/deinit，避免与读线程并发释放 TLS 缓冲。
            c.stream.stream.shutdown(self.io, .both) catch {};
        }
    }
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
    const JoinItem = struct { s: *Session, th: ?std.Thread };
    var to_join: std.ArrayList(JoinItem) = .empty;
    defer to_join.deinit(std.heap.smp_allocator);
    const cur_tid = std.Thread.getCurrentId();

    sessions_mutex.lockUncancelable(io);
    var i: usize = 0;
    while (i < sessions.items.len) {
        const s = sessions.items[i];
        if (s.channel != channel) {
            i += 1;
            continue;
        }
        s.stop.store(true, .release);
        s.shutdownSocket();
        _ = sessions.orderedRemove(i);
        const is_self = if (s.thread_id) |tid| tid == cur_tid else false;
        if (is_self) {
            // /bind 在 WS 线程内触发配置重载：不能 join 自身，交给 sessionLoop defer 自行回收。
            s.self_destroy = true;
            if (s.thread) |t| {
                t.detach();
                s.thread = null;
            }
        } else {
            s.self_destroy = false;
            const th = s.thread;
            s.thread = null;
            to_join.append(std.heap.smp_allocator, .{ .s = s, .th = th }) catch {
                // 极端 OOM 时无法入队，仍原地 join 并释放，杜绝 UAF 与线程泄漏。
                sessions_mutex.unlock(io);
                if (th) |t| t.join();
                s.allocator.destroy(s);
                sessions_mutex.lockUncancelable(io);
                i = 0;
                continue;
            };
        }
    }
    sessions_mutex.unlock(io);

    for (to_join.items) |item| {
        if (item.th) |t| t.join();
        item.s.allocator.destroy(item.s);
    }
}

fn finishSession(s: *Session) void {
    sessions_mutex.lockUncancelable(s.io);
    var should_destroy = false;
    var removed = false;
    for (sessions.items, 0..) |item, i| {
        if (item == s) {
            _ = sessions.orderedRemove(i);
            removed = true;
            break;
        }
    }
    if (removed) {
        if (s.thread) |t| {
            t.detach();
            s.thread = null;
        }
        // 自然退出时同步清掉 ws_running，避免 statusJson 持续误报 connected。
        notify_feishu.markWsStopped(s.channel);
        should_destroy = true;
    } else {
        should_destroy = s.self_destroy;
    }
    sessions_mutex.unlock(s.io);
    if (should_destroy) s.allocator.destroy(s);
}

fn sessionLoop(s: *Session, host: []u8, port: u16, path: []const u8) void {
    {
        sessions_mutex.lockUncancelable(s.io);
        s.thread_id = std.Thread.getCurrentId();
        sessions_mutex.unlock(s.io);
    }
    defer {
        s.allocator.free(host);
        s.allocator.free(@constCast(path));
    }
    defer finishSession(s);

    if (s.stop.load(.acquire)) return;

    var client = websocket.Client.init(s.io, s.allocator, .{
        .host = host,
        .port = port,
        .tls = true,
        .max_size = 1 << 20,
    }) catch return;
    defer client.deinit();
    {
        s.client_mutex.lockUncancelable(s.io);
        if (s.stop.load(.acquire)) {
            s.client_mutex.unlock(s.io);
            return;
        }
        s.client = &client;
        s.client_mutex.unlock(s.io);
    }
    defer {
        s.client_mutex.lockUncancelable(s.io);
        s.client = null;
        s.client_mutex.unlock(s.io);
    }
    var host_header: [512]u8 = undefined;
    const hh = std.fmt.bufPrint(&host_header, "Host: {s}", .{host}) catch return;
    client.handshake(path, .{ .headers = hh, .timeout_ms = 10_000 }) catch return;
    client.readTimeout(1000) catch {};

    var chunks = std.StringHashMap(ChunkEntry).init(s.allocator);
    defer {
        var it = chunks.iterator();
        while (it.next()) |entry| {
            s.allocator.free(entry.key_ptr.*);
            entry.value_ptr.deinit(s.allocator);
        }
        chunks.deinit();
    }

    while (!s.stop.load(.acquire)) {
        const maybe = client.read() catch {
            if (s.stop.load(.acquire)) return;
            // 连接断开或被 shutdown 时退出循环，防止在 Windows 上空转吃满 CPU。
            return;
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
                    const assembled = assemble(s.allocator, &chunks, frame) catch continue;
                    defer if (assembled.owned) s.allocator.free(@constCast(assembled.data));
                    // 3 秒内 ACK：先回执再处理命令。
                    ackFrame(&client, &frame) catch {};
                    if (assembled.data.len > 0) handlePayload(s, assembled.data) catch {};
                }
            },
        }
    }
}

const max_chunk_sum: usize = 64;

const ChunkEntry = struct {
    chunk_sum: usize,
    received: usize = 0,
    parts: [max_chunk_sum]?[]u8 = @splat(null),

    fn deinit(self: *ChunkEntry, alloc: std.mem.Allocator) void {
        for (&self.parts) |*p| {
            if (p.*) |slice| {
                alloc.free(slice);
                p.* = null;
            }
        }
    }
};

const Assembled = struct {
    data: []const u8 = "",
    owned: bool = false,
};

fn assemble(alloc: std.mem.Allocator, chunks: *std.StringHashMap(ChunkEntry), frame: Frame) !Assembled {
    if (frame.chunk_sum <= 1 or frame.message_id.len == 0) {
        return .{ .data = frame.payload, .owned = false };
    }
    if (frame.chunk_sum > max_chunk_sum or frame.chunk_seq >= frame.chunk_sum) {
        return error.BadChunk;
    }
    if (!chunks.contains(frame.message_id)) {
        const key = try alloc.dupe(u8, frame.message_id);
        errdefer alloc.free(key);
        try chunks.put(key, .{ .chunk_sum = frame.chunk_sum });
    }
    const entry = chunks.getPtr(frame.message_id).?;
    if (entry.chunk_sum != frame.chunk_sum) return error.BadChunk;
    if (entry.parts[frame.chunk_seq] == null) {
        entry.parts[frame.chunk_seq] = try alloc.dupe(u8, frame.payload);
        entry.received += 1;
    }
    if (entry.received < entry.chunk_sum) return .{};

    var total: usize = 0;
    for (entry.parts[0..entry.chunk_sum]) |p| total += p.?.len;
    const out = try alloc.alloc(u8, total);
    var off: usize = 0;
    for (entry.parts[0..entry.chunk_sum]) |p| {
        const s = p.?;
        @memcpy(out[off .. off + s.len], s);
        off += s.len;
    }
    if (chunks.fetchRemove(frame.message_id)) |kv| {
        var val = kv.value;
        val.deinit(alloc);
        alloc.free(kv.key);
    }
    return .{ .data = out, .owned = true };
}

fn ackFrame(client: *websocket.Client, frame: *const Frame) !void {
    var aw = std.Io.Writer.Allocating.init(std.heap.smp_allocator);
    defer aw.deinit();
    try encode(&aw.writer, frame, "{\"code\":200,\"headers\":null,\"data\":null}");
    try client.writeBin(aw.writer.buffered());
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
    if (content.value != .object) return;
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
        // 先回执再重载配置：setConfigJson 会重建并释放当前 channel，之后不得再访问 s.channel。
        try reply(s, chat_id, "已把当前会话设为通知目标（正在应用配置）");
        bindChat(s, chat_id) catch {};
        return;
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

fn dummyWaitLoop(s: *Session) void {
    {
        sessions_mutex.lockUncancelable(s.io);
        s.thread_id = std.Thread.getCurrentId();
        sessions_mutex.unlock(s.io);
    }
    defer finishSession(s);
    while (!s.stop.load(.acquire)) {
        s.io.sleep(.fromMilliseconds(10), .awake) catch {};
    }
}

fn dummySelfStopLoop(s: *Session, done: *std.atomic.Value(bool)) void {
    {
        sessions_mutex.lockUncancelable(s.io);
        s.thread_id = std.Thread.getCurrentId();
        sessions_mutex.unlock(s.io);
    }
    defer {
        finishSession(s);
        done.store(true, .release);
    }
    stop(s.io, s.channel);
}

test "stop 外部停止会等待线程退出且无泄漏" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var marker: u8 = 0;
    const s = try a.create(Session);
    s.* = .{ .allocator = a, .io = io, .channel = @ptrCast(&marker), .ctx = @ptrCast(&marker) };
    sessions_mutex.lockUncancelable(io);
    try sessions.append(std.heap.smp_allocator, s);
    s.thread = try std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, dummyWaitLoop, .{s});
    sessions_mutex.unlock(io);

    stop(io, @ptrCast(&marker));
    sessions_mutex.lockUncancelable(io);
    const remaining = sessions.items.len;
    sessions_mutex.unlock(io);
    try std.testing.expectEqual(@as(usize, 0), remaining);
}

test "stop 在会话自身线程调用不死锁且正常回收" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var marker: u8 = 0;
    var done = std.atomic.Value(bool).init(false);
    const s = try a.create(Session);
    s.* = .{ .allocator = a, .io = io, .channel = @ptrCast(&marker), .ctx = @ptrCast(&marker) };
    sessions_mutex.lockUncancelable(io);
    try sessions.append(std.heap.smp_allocator, s);
    s.thread = try std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, dummySelfStopLoop, .{ s, &done });
    sessions_mutex.unlock(io);

    var spins: usize = 0;
    while (!done.load(.acquire) and spins < 500) : (spins += 1) {
        io.sleep(.fromMilliseconds(10), .awake) catch {};
    }
    try std.testing.expect(done.load(.acquire));
    // 让操作系统彻底完成 detached 线程收尾后再验泄漏（Session 本身已由 finishSession 释放）。
    io.sleep(.fromMilliseconds(10), .awake) catch {};
}

test "assemble 支持乱序分片与小于 16KB 末片且零泄漏" {
    const a = std.testing.allocator;
    var chunks = std.StringHashMap(ChunkEntry).init(a);
    defer {
        var it = chunks.iterator();
        while (it.next()) |e| {
            a.free(e.key_ptr.*);
            e.value_ptr.deinit(a);
        }
        chunks.deinit();
    }

    const r2 = try assemble(a, &chunks, .{ .message_id = "m1", .chunk_sum = 3, .chunk_seq = 2, .payload = "tail" });
    try std.testing.expectEqual(@as(usize, 0), r2.data.len);
    const r0 = try assemble(a, &chunks, .{ .message_id = "m1", .chunk_sum = 3, .chunk_seq = 0, .payload = "head-" });
    try std.testing.expectEqual(@as(usize, 0), r0.data.len);
    // 重复片被忽略，不提前完成。
    const r0_dup = try assemble(a, &chunks, .{ .message_id = "m1", .chunk_sum = 3, .chunk_seq = 0, .payload = "BAD" });
    try std.testing.expectEqual(@as(usize, 0), r0_dup.data.len);
    const r1 = try assemble(a, &chunks, .{ .message_id = "m1", .chunk_sum = 3, .chunk_seq = 1, .payload = "mid-" });
    defer if (r1.owned) a.free(@constCast(r1.data));
    try std.testing.expect(r1.owned);
    try std.testing.expectEqualStrings("head-mid-tail", r1.data);
    try std.testing.expectEqual(@as(usize, 0), chunks.count());

    try std.testing.expectError(error.BadChunk, assemble(a, &chunks, .{ .message_id = "m2", .chunk_sum = 65, .chunk_seq = 0, .payload = "x" }));
    try std.testing.expectError(error.BadChunk, assemble(a, &chunks, .{ .message_id = "m3", .chunk_sum = 2, .chunk_seq = 2, .payload = "x" }));
}
