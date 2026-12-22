//! HTTP 命令面。
//!
//! 已真实响应：version/status/devices/device-connect/screenshot/tasks(preview)/
//! tasks/start·stop/admin-reload 与 SSE 事件枢纽订阅；其余任务随 Phase 3+ 接入。
//! 支持 HTTP/1.1 keep-alive 持久连接复用（单连接上限 256 次请求）；
//! SSE 与 WebSocket 在流结束后关闭连接。

const std = @import("std");
const api = @import("api.zig");
const engine_mod = @import("../engine/engine.zig");
const sse = @import("sse.zig");
const notify_mod = @import("../notify/notify.zig");
const updater_mod = @import("../updater/service.zig");
const ui_ws = @import("ui_ws.zig");
const http_extension = @import("http_extension.zig");

pub const Config = struct {
    engine: *engine_mod.Engine,
    token: []const u8 = "",
    notify: ?*notify_mod.Hub = null,
    updater: ?*updater_mod.Service = null,
    /// 游戏包 HTTP 路由扩展（如编队/图鉴 API）。
    extensions: []const http_extension.Extension = &.{},
};

pub const ConnectionContext = struct {
    io: std.Io,
    stream: std.Io.net.Stream,
    cfg: Config,
};

const version_body =
    "{\"impl\":\"zig\",\"protocol\":3,\"version\":\"" ++ api.server_version ++ "\",\"build\":0}\n";

pub const max_request_body_bytes: usize = 1 << 20;

fn allowedCorsOrigin(req: *std.http.Server.Request) ?[]const u8 {
    var it = req.iterateHeaders();
    while (it.next()) |h| {
        if (std.ascii.eqlIgnoreCase(h.name, "origin")) {
            return if (isAllowedOrigin(h.value)) h.value else null;
        }
    }
    return null;
}

/// 仅允许本机回环 Origin（无 Origin 的原生/CLI/NSH 客户端在调用处放行）。
pub fn isAllowedOrigin(origin: []const u8) bool {
    if (origin.len == 0) return true;
    const rest = if (std.mem.startsWith(u8, origin, "http://"))
        origin["http://".len..]
    else if (std.mem.startsWith(u8, origin, "https://"))
        origin["https://".len..]
    else
        return false;
    return isLoopbackHostPort(rest);
}

/// 校验 Host 或 Origin 主机部分是否为本机回环地址（localhost / 127.0.0.1 / [::1]，可带端口）。
pub fn isLoopbackHostPort(host_port: []const u8) bool {
    if (host_port.len == 0) return false;
    var host = host_port;
    if (host[0] == '[') {
        const end = std.mem.indexOfScalar(u8, host, ']') orelse return false;
        const inner = host[1..end];
        if (!std.mem.eql(u8, inner, "::1")) return false;
        const tail = host[end + 1 ..];
        if (tail.len == 0) return true;
        return tail[0] == ':' and isValidPortDigits(tail[1..]);
    }
    if (std.mem.indexOfScalar(u8, host_port, ':')) |colon| {
        host = host_port[0..colon];
        if (!isValidPortDigits(host_port[colon + 1 ..])) return false;
    }
    return std.mem.eql(u8, host, "localhost") or std.mem.eql(u8, host, "127.0.0.1");
}

fn isValidPortDigits(s: []const u8) bool {
    if (s.len == 0 or s.len > 5) return false;
    for (s) |ch| {
        if (ch < '0' or ch > '9') return false;
    }
    const p = std.fmt.parseInt(u32, s, 10) catch return false;
    return p >= 1 and p <= 65535;
}

fn originAndHostAllowed(req: *std.http.Server.Request) bool {
    var it = req.iterateHeaders();
    while (it.next()) |h| {
        if (std.ascii.eqlIgnoreCase(h.name, "origin")) {
            if (!isAllowedOrigin(h.value)) return false;
        } else if (std.ascii.eqlIgnoreCase(h.name, "host")) {
            if (!isLoopbackHostPort(h.value)) return false;
        }
    }
    return true;
}

fn jsonResponse(req: *std.http.Server.Request, status: std.http.Status, body: []const u8, keep_alive: bool) void {
    const cors = allowedCorsOrigin(req);
    if (cors) |orig| {
        const headers = [_]std.http.Header{
            .{ .name = "content-type", .value = "application/json" },
            .{ .name = "access-control-allow-origin", .value = orig },
            .{ .name = "access-control-allow-headers", .value = "X-Api-Token, Content-Type" },
            .{ .name = "access-control-allow-methods", .value = "GET, POST, PUT, OPTIONS" },
            .{ .name = "vary", .value = "Origin" },
        };
        req.respond(body, .{ .status = status, .keep_alive = keep_alive, .extra_headers = &headers }) catch {};
    } else {
        const headers = [_]std.http.Header{
            .{ .name = "content-type", .value = "application/json" },
        };
        req.respond(body, .{ .status = status, .keep_alive = keep_alive, .extra_headers = &headers }) catch {};
    }
}

fn respondError(req: *std.http.Server.Request, alloc: std.mem.Allocator, status: std.http.Status, msg: []const u8, keep_alive: bool) void {
    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    const ok = blk: {
        w.writeAll("{\"error\":\"") catch break :blk false;
        api.writeJsonStringContent(w, msg) catch break :blk false;
        w.writeAll("\"}\n") catch break :blk false;
        break :blk true;
    };
    if (ok) {
        jsonResponse(req, status, w.buffered(), keep_alive);
    } else {
        // OOM 回退使用静态字面量，绝不传入 alloc.free。
        jsonResponse(req, status, "{\"error\":\"internal\"}\n", keep_alive);
    }
}

fn binaryJpegResponse(req: *std.http.Server.Request, body: []const u8, seq_str: []const u8, keep_alive: bool) void {
    const cors = allowedCorsOrigin(req);
    if (cors) |orig| {
        const headers = [_]std.http.Header{
            .{ .name = "content-type", .value = "image/jpeg" },
            .{ .name = "cache-control", .value = "no-store" },
            .{ .name = "access-control-allow-origin", .value = orig },
            .{ .name = "vary", .value = "Origin" },
            .{ .name = "x-frame-seq", .value = seq_str },
        };
        req.respond(body, .{ .status = .ok, .keep_alive = keep_alive, .extra_headers = &headers }) catch {};
    } else {
        const headers = [_]std.http.Header{
            .{ .name = "content-type", .value = "image/jpeg" },
            .{ .name = "cache-control", .value = "no-store" },
            .{ .name = "x-frame-seq", .value = seq_str },
        };
        req.respond(body, .{ .status = .ok, .keep_alive = keep_alive, .extra_headers = &headers }) catch {};
    }
}

/// 从 target 的查询串取无符号整数参数（缺失/非法回 0）。
fn queryU64(target: []const u8, name: []const u8) u64 {
    const qpos = std.mem.indexOfScalar(u8, target, '?') orelse return 0;
    var it = std.mem.splitScalar(u8, target[qpos + 1 ..], '&');
    while (it.next()) |pair| {
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        if (!std.mem.eql(u8, pair[0..eq], name)) continue;
        return std.fmt.parseInt(u64, pair[eq + 1 ..], 10) catch 0;
    }
    return 0;
}

/// 读请求体（readerExpectContinue 会作废 head 字符串，调用方须已用完 path）。
fn readRequestBody(req: *std.http.Server.Request, alloc: std.mem.Allocator) ![]u8 {
    var buf: [4096]u8 = undefined;
    const r = try req.readerExpectContinue(&buf);
    return r.allocRemaining(alloc, .limited(max_request_body_bytes)) catch |err| switch (err) {
        error.StreamTooLong => return error.PayloadTooLarge,
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.ReadFailed,
    };
}

/// 从 JSON 请求体里取 serial 字段（手写解析：连接请求仅此一字段，空体/缺项回空串）。
fn extractSerial(alloc: std.mem.Allocator, body: []const u8) ![]u8 {
    return extractStringField(alloc, body, "serial");
}

/// 通用字符串字段提取（找首个 "field": "value"）；缺项回空串。返回值归调用方。
/// 从请求体取整数字段（缺失/解析失败回落默认值）。
fn optInt(alloc: std.mem.Allocator, body: []const u8, field: []const u8, fallback: i64) i64 {
    const s = extractStringField(alloc, body, field) catch return fallback;
    defer alloc.free(s);
    return std.fmt.parseInt(i64, s, 10) catch fallback;
}

/// 布尔选项：UI 把所有 opts 以字符串传（"true"/"false"），MCP/脚本也常用 "1"/"0"。
fn optBool(alloc: std.mem.Allocator, body: []const u8, field: []const u8, fallback: bool) bool {
    const s = extractStringField(alloc, body, field) catch return fallback;
    defer alloc.free(s);
    if (std.mem.eql(u8, s, "true") or std.mem.eql(u8, s, "1") or std.mem.eql(u8, s, "yes")) return true;
    if (std.mem.eql(u8, s, "false") or std.mem.eql(u8, s, "0") or std.mem.eql(u8, s, "no")) return false;
    return fallback;
}

fn hasJsonField(body: []const u8, field: []const u8) bool {
    var key_buf: [96]u8 = undefined;
    const key = std.fmt.bufPrint(&key_buf, "\"{s}\"", .{field}) catch return false;
    const ki = std.mem.indexOf(u8, body, key) orelse return false;
    var i: usize = ki + key.len;
    while (i < body.len and (body[i] == ' ' or body[i] == '\t' or body[i] == '\n' or body[i] == '\r')) i += 1;
    return i < body.len and body[i] == ':';
}

fn extractStringField(alloc: std.mem.Allocator, body: []const u8, field: []const u8) ![]u8 {
    var key_buf: [96]u8 = undefined;
    const key = std.fmt.bufPrint(&key_buf, "\"{s}\"", .{field}) catch return alloc.dupe(u8, "");
    const ki = std.mem.indexOf(u8, body, key) orelse return alloc.dupe(u8, "");
    var i: usize = ki + key.len;
    while (i < body.len and (body[i] == ' ' or body[i] == '\t' or body[i] == '\n' or body[i] == '\r')) i += 1;
    if (i >= body.len or body[i] != ':') return alloc.dupe(u8, "");
    i += 1;
    while (i < body.len and (body[i] == ' ' or body[i] == '\t' or body[i] == '\n' or body[i] == '\r')) i += 1;
    if (i >= body.len or body[i] != '"') return alloc.dupe(u8, "");
    i += 1;

    var aw = std.Io.Writer.Allocating.init(alloc);
    errdefer aw.deinit();
    const w = &aw.writer;
    while (i < body.len) {
        const ch = body[i];
        i += 1;
        if (ch == '"') break;
        if (ch != '\\') {
            try w.writeByte(ch);
            continue;
        }
        if (i >= body.len) break;
        const e = body[i];
        i += 1;
        switch (e) {
            '"' => try w.writeByte('"'),
            '\\' => try w.writeByte('\\'),
            '/' => try w.writeByte('/'),
            'b' => try w.writeByte(0x08),
            'f' => try w.writeByte(0x0C),
            'n' => try w.writeByte('\n'),
            'r' => try w.writeByte('\r'),
            't' => try w.writeByte('\t'),
            'u' => {
                if (i + 4 > body.len) break;
                const cp = std.fmt.parseInt(u21, body[i..][0..4], 16) catch continue;
                i += 4;
                var enc: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(cp, &enc) catch continue;
                try w.writeAll(enc[0..n]);
            },
            else => try w.writeByte(e),
        }
    }
    return aw.toOwnedSlice();
}

/// 通用布尔字段提取：支持 JSON 原生 true/false、字符串 "true"/"false" 与 1/0。
fn extractBoolField(alloc: std.mem.Allocator, body: []const u8, field: []const u8, fallback: bool) bool {
    var key_buf: [96]u8 = undefined;
    const key = std.fmt.bufPrint(&key_buf, "\"{s}\"", .{field}) catch return fallback;
    const ki = std.mem.indexOf(u8, body, key) orelse return fallback;
    var i: usize = ki + key.len;
    while (i < body.len and (body[i] == ' ' or body[i] == '\t' or body[i] == '\n' or body[i] == '\r')) i += 1;
    if (i >= body.len or body[i] != ':') return fallback;
    i += 1;
    while (i < body.len and (body[i] == ' ' or body[i] == '\t' or body[i] == '\n' or body[i] == '\r')) i += 1;
    if (i >= body.len) return fallback;
    if (std.mem.startsWith(u8, body[i..], "true")) return true;
    if (std.mem.startsWith(u8, body[i..], "false")) return false;
    if (body[i] == '"') {
        const s = extractStringField(alloc, body, field) catch return fallback;
        defer alloc.free(s);
        if (std.mem.eql(u8, s, "true") or std.mem.eql(u8, s, "1") or std.mem.eql(u8, s, "yes")) return true;
        if (std.mem.eql(u8, s, "false") or std.mem.eql(u8, s, "0") or std.mem.eql(u8, s, "no")) return false;
        return fallback;
    }
    if (body[i] == '1') return true;
    if (body[i] == '0') return false;
    return fallback;
}

fn tokenOk(req: *std.http.Server.Request, token: []const u8) bool {
    if (token.len == 0) return true;
    var it = req.iterateHeaders();
    while (it.next()) |h| {
        if (std.ascii.eqlIgnoreCase(h.name, "x-api-token")) {
            if (h.value.len != token.len) return false;
            var diff: u8 = 0;
            for (h.value, token) |a, b| diff |= a ^ b;
            return diff == 0;
        }
    }
    return false;
}

/// 把 DTO 序列化成一行 JSON 响应体（调用方 free）。
fn dtoJson(alloc: std.mem.Allocator, value: anytype) ![]u8 {
    var aw = std.Io.Writer.Allocating.init(alloc);
    errdefer aw.deinit();
    try std.json.Stringify.value(value, .{}, &aw.writer);
    try aw.writer.writeByte('\n');
    return aw.toOwnedSlice();
}

/// 扫码成功后把新应用凭证写进对应渠道配置：默认私聊扫码人，并加入白名单。
fn applyRegisteredApp(hub: *notify_mod.Hub, alloc: std.mem.Allocator, reg: notify_mod.Registrar, r: api.NotifyRegisterPoll) !void {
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
    var idx: ?usize = null;
    for (channels.items, 0..) |c, i| {
        if (std.mem.eql(u8, c.kind, reg.kind)) {
            idx = i;
            break;
        }
    }
    if (idx == null) {
        try channels.append(alloc, .{
            .id = reg.default_id,
            .kind = reg.kind,
            .enabled = true,
            .mode = reg.default_mode,
            .domain = reg.default_domain,
            .receive_id_type = "open_id",
            .realtime = true,
        });
        idx = channels.items.len - 1;
    }
    const c = &channels.items[idx.?];
    c.enabled = true;
    c.mode = reg.default_mode;
    c.domain = reg.default_domain;
    c.app_id = r.app_id;
    c.app_secret = r.app_secret;
    c.receive_id_type = "open_id";
    c.receive_id = r.open_id;
    c.realtime = true;
    if (r.open_id.len > 0) {
        var exists = false;
        for (c.allowed_users) |u| {
            if (std.mem.eql(u8, u, r.open_id)) {
                exists = true;
                break;
            }
        }
        if (!exists) {
            var users = std.ArrayList([]const u8).empty;
            defer users.deinit(alloc);
            try users.appendSlice(alloc, c.allowed_users);
            try users.append(alloc, r.open_id);
            c.allowed_users = try alloc.dupe([]const u8, users.items);
            defer alloc.free(c.allowed_users);
            parsed.value.channels = channels.items;
            const body = try std.json.Stringify.valueAlloc(alloc, parsed.value, .{});
            defer alloc.free(body);
            try hub.setConfigJson(alloc, body);
            return;
        }
    }
    parsed.value.channels = channels.items;
    const body = try std.json.Stringify.valueAlloc(alloc, parsed.value, .{});
    defer alloc.free(body);
    try hub.setConfigJson(alloc, body);
}

/// 每连接线程入口：在同一条 TCP 连接上循环服务 keep-alive 请求，直到客户端断开、升 WS/SSE 或达到上限。
/// 分派游戏包扩展路由；路径命中但方法不符返回 405，路径未命中返回 false 让通用路由/通知面继续。
fn dispatchExtensions(
    ctx: *ConnectionContext,
    req: *std.http.Server.Request,
    alloc: std.mem.Allocator,
    method: std.http.Method,
    path: []const u8,
    target: []const u8,
    keep_alive: bool,
) bool {
    var path_matched = false;
    for (ctx.cfg.extensions) |ext| {
        for (ext.routes) |route| {
            if (!std.mem.eql(u8, route.path, path)) continue;
            path_matched = true;
            if (route.method != method) continue;
            var res = http_extension.ResponseWriter{ .req = req, .keep_alive = keep_alive };
            var route_ctx = http_extension.RouteContext{
                .alloc = alloc,
                .io = ctx.io,
                .engine = ctx.cfg.engine,
                .updater = ctx.cfg.updater,
            };
            const request = http_extension.Request{
                .method = method,
                .path = path,
                .target = target,
                .raw = req,
            };
            route.handler(&route_ctx, &request, &res);
            return true;
        }
    }
    if (path_matched) {
        var res = http_extension.ResponseWriter{ .req = req, .keep_alive = keep_alive };
        res.fail(alloc, .method_not_allowed, "method not allowed");
        return true;
    }
    return false;
}

pub fn handleConnection(ctx: *ConnectionContext) void {
    const alloc = std.heap.smp_allocator;
    defer alloc.destroy(ctx);
    defer ctx.stream.socket.close(ctx.io);

    // UI WebSocket 命令可能带任务选项，读缓冲放大到 64 KiB（HTTP 请求也共用）。
    var read_buffer: [64 * 1024]u8 = undefined;
    var write_buffer: [8192]u8 = undefined;
    var reader = ctx.stream.reader(ctx.io, &read_buffer);
    var writer = ctx.stream.writer(ctx.io, &write_buffer);
    var server = std.http.Server.init(&reader.interface, &writer.interface);

    const max_keep_alive_requests: usize = 256;
    var req_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer req_arena.deinit();
    var req_idx: usize = 0;
    while (req_idx < max_keep_alive_requests and server.reader.state == .ready) : (req_idx += 1) {
        var req = server.receiveHead() catch return;
        const allow_keep_alive = req.head.keep_alive and (req_idx + 1 < max_keep_alive_requests);
        _ = req_arena.reset(.{ .retain_with_limit = 64 * 1024 });
        if (!handleRequest(ctx, &req, req_arena.allocator(), allow_keep_alive)) return;
    }
}

fn handleRequest(
    ctx: *ConnectionContext,
    req: *std.http.Server.Request,
    alloc: std.mem.Allocator,
    keep_alive: bool,
) bool {
    const target = req.head.target;
    const path_end = std.mem.indexOfScalar(u8, target, '?') orelse target.len;
    const path = target[0..path_end];
    const method = req.head.method;

    if (!originAndHostAllowed(req)) {
        respondError(req, alloc, .forbidden, "origin or host rejected", false);
        return false;
    }

    if (method == .OPTIONS) {
        jsonResponse(req, .no_content, "", keep_alive);
        return keep_alive;
    }

    if (!tokenOk(req, ctx.cfg.token)) {
        respondError(req, alloc, .unauthorized, "invalid token", false);
        return false;
    }

    // UI WebSocket 主通道：复用 60715 的 HTTP Upgrade；REST/SSE 路由保持原样。
    switch (req.upgradeRequested()) {
        .websocket => |key| {
            if (!std.mem.eql(u8, path, api.ui_ws_route)) {
                respondError(req, alloc, .bad_request, "websocket upgrade only at /ws/ui", false);
                return false;
            }
            if (key == null or key.?.len == 0) {
                respondError(req, alloc, .bad_request, "missing sec-websocket-key", false);
                return false;
            }
            var version_ok = false;
            var hit = req.iterateHeaders();
            while (hit.next()) |h| {
                if (std.ascii.eqlIgnoreCase(h.name, "sec-websocket-version") and
                    std.mem.eql(u8, h.value, "13"))
                {
                    version_ok = true;
                }
            }
            if (!version_ok) {
                respondError(req, alloc, .upgrade_required, "websocket version 13 required", false);
                return false;
            }
            var last_seq: ?u64 = null;
            if (std.mem.indexOfScalar(u8, target, '?')) |qpos| {
                const query = target[qpos + 1 ..];
                var qit = std.mem.splitScalar(u8, query, '&');
                while (qit.next()) |pair| {
                    if (std.mem.startsWith(u8, pair, "last_seq=")) {
                        last_seq = std.fmt.parseInt(u64, pair["last_seq=".len..], 10) catch null;
                    }
                }
            }
            var ws = req.respondWebSocket(.{ .key = key.? }) catch return false;
            ui_ws.run(ctx.cfg.engine, ctx.cfg.notify, &ws, last_seq);
            return false;
        },
        .other => {},
        .none => {},
    }

    if (method == .GET and std.mem.eql(u8, path, api.version_route)) {
        var vinfo = api.VersionInfo{};
        if (ctx.cfg.updater) |svc| {
            const snap = svc.versionSnapshot();
            if (snap.installed) {
                vinfo.version = snap.version;
                vinfo.build = snap.build;
            }
        }
        const body = std.json.Stringify.valueAlloc(alloc, vinfo, .{}) catch {
            jsonResponse(req, .ok, version_body, keep_alive);
            return keep_alive;
        };
        defer alloc.free(body);
        jsonResponse(req, .ok, body, keep_alive);
    } else if (method == .GET and std.mem.eql(u8, path, api.game_route)) {
        const body = ctx.cfg.engine.gameJson(alloc) catch {
            respondError(req, alloc, .internal_server_error, "game unavailable", keep_alive);
            return keep_alive;
        };
        defer alloc.free(body);
        jsonResponse(req, .ok, body, keep_alive);
    } else if (method == .GET and std.mem.eql(u8, path, api.status_route)) {
        const body = ctx.cfg.engine.statusJson(alloc) catch {
            respondError(req, alloc, .internal_server_error, "status unavailable", keep_alive);
            return keep_alive;
        };
        defer alloc.free(body);
        jsonResponse(req, .ok, body, keep_alive);
    } else if (method == .GET and std.mem.eql(u8, path, api.devices_route)) {
        const body = ctx.cfg.engine.devicesJson(alloc) catch {
            const msg = ctx.cfg.engine.lastErrorDup(alloc) catch alloc.dupe(u8, "adb devices 失败") catch {
                respondError(req, alloc, .internal_server_error, "adb devices 失败", keep_alive);
                return keep_alive;
            };
            defer alloc.free(msg);
            respondError(req, alloc, .internal_server_error, msg, keep_alive);
            return keep_alive;
        };
        defer alloc.free(body);
        jsonResponse(req, .ok, body, keep_alive);
    } else if (method == .GET and std.mem.eql(u8, path, api.tasks_route)) {
        const body = ctx.cfg.engine.tasksJson(alloc) catch {
            respondError(req, alloc, .internal_server_error, "任务列表生成失败", keep_alive);
            return keep_alive;
        };
        defer alloc.free(body);
        jsonResponse(req, .ok, body, keep_alive);
    } else if (method == .GET and std.mem.eql(u8, path, api.screenshot_route)) {
        var seq: u64 = 0;
        const jpg = ctx.cfg.engine.captureFresh(&seq) catch |err| {
            const msg = ctx.cfg.engine.lastErrorDup(alloc) catch alloc.dupe(u8, "截图失败") catch {
                respondError(req, alloc, .internal_server_error, "截图失败", keep_alive);
                return keep_alive;
            };
            defer alloc.free(msg);
            const st: std.http.Status = if (err == error.DeviceUnavailable) .not_found else .internal_server_error;
            respondError(req, alloc, st, msg, keep_alive);
            return keep_alive;
        };
        defer alloc.free(jpg);
        var seq_buf: [24]u8 = undefined;
        const seq_str = std.fmt.bufPrint(&seq_buf, "{d}", .{seq}) catch "0";
        binaryJpegResponse(req, jpg, seq_str, keep_alive);
    } else if (method == .GET and std.mem.eql(u8, path, api.perf_route)) {
        const body = ctx.cfg.engine.perfSnapshotJson(
            alloc,
            queryU64(target, "since"),
            queryU64(target, "run_id"),
            @intCast(@min(queryU64(target, "limit"), 1800)),
        ) catch {
            respondError(req, alloc, .internal_server_error, "perf unavailable", keep_alive);
            return keep_alive;
        };
        defer alloc.free(body);
        jsonResponse(req, .ok, body, keep_alive);
    } else if (method == .GET and std.mem.eql(u8, path, api.perf_runs_route)) {
        const body = ctx.cfg.engine.perfRunsJson(alloc) catch {
            respondError(req, alloc, .internal_server_error, "perf runs unavailable", keep_alive);
            return keep_alive;
        };
        defer alloc.free(body);
        jsonResponse(req, .ok, body, keep_alive);
    } else if (method == .GET and std.mem.eql(u8, path, api.perf_history_route)) {
        const body = ctx.cfg.engine.perfHistoryJson(
            alloc,
            queryU64(target, "run_id"),
            queryU64(target, "since"),
            @intCast(@min(queryU64(target, "limit"), 1800)),
        ) catch {
            respondError(req, alloc, .internal_server_error, "perf history unavailable", keep_alive);
            return keep_alive;
        };
        defer alloc.free(body);
        jsonResponse(req, .ok, body, keep_alive);
    } else if (method == .GET and std.mem.eql(u8, path, api.events_route)) {
        var last_event_id: ?u64 = null;
        var hit = req.iterateHeaders();
        while (hit.next()) |h| {
            if (std.ascii.eqlIgnoreCase(h.name, "last-event-id")) {
                last_event_id = std.fmt.parseInt(u64, h.value, 10) catch null;
            }
        }
        var sse_frames = false;
        if (std.mem.indexOfScalar(u8, target, '?')) |qpos| {
            var qit = std.mem.splitScalar(u8, target[qpos + 1 ..], '&');
            while (qit.next()) |pair| {
                if (std.mem.eql(u8, pair, "frames=1") or std.mem.eql(u8, pair, "frames=true")) sse_frames = true;
            }
        }
        var sse_buffer: [4096]u8 = undefined;
        const headers = [_]std.http.Header{
            .{ .name = "content-type", .value = "text/event-stream" },
            .{ .name = "cache-control", .value = "no-cache" },
            .{ .name = "access-control-allow-origin", .value = "*" },
        };
        var body_writer = req.respondStreaming(&sse_buffer, .{
            .respond_options = .{
                .status = .ok,
                .keep_alive = true,
                .extra_headers = &headers,
            },
        }) catch return false;
        sse.handle(ctx.cfg.engine, &body_writer, last_event_id, sse_frames) catch {};
        return false;
    } else if (method == .GET and std.mem.eql(u8, path, api.ui_settings_route)) {
        const body = ctx.cfg.engine.uiSettingsJson(alloc) catch {
            respondError(req, alloc, .internal_server_error, "UI 配置读取失败", keep_alive);
            return keep_alive;
        };
        defer alloc.free(body);
        jsonResponse(req, .ok, body, keep_alive);
    } else if (method == .PUT and std.mem.eql(u8, path, api.ui_settings_route)) {
        const body = readRequestBody(req, alloc) catch |err| {
            const st: std.http.Status = if (err == error.PayloadTooLarge) .payload_too_large else .bad_request;
            respondError(req, alloc, st, if (err == error.PayloadTooLarge) "请求体过大" else "请求体读取失败", false);
            return false;
        };
        defer alloc.free(body);
        ctx.cfg.engine.setUiSettingsJson(body) catch |err| {
            if (err == error.UiSettingsTooLarge) {
                respondError(req, alloc, .payload_too_large, "UI 配置过大", keep_alive);
            } else if (err == error.InvalidUiSettings) {
                respondError(req, alloc, .bad_request, "UI 配置必须是 JSON 对象", keep_alive);
            } else {
                respondError(req, alloc, .internal_server_error, "UI 配置保存失败", keep_alive);
            }
            return keep_alive;
        };
        jsonResponse(req, .ok, "{\"ok\":true}\n", keep_alive);
    } else if (method == .GET and std.mem.eql(u8, path, api.scheduler_route)) {
        const body = ctx.cfg.engine.schedulerJson(alloc) catch {
            respondError(req, alloc, .internal_server_error, "排程状态读取失败", keep_alive);
            return keep_alive;
        };
        defer alloc.free(body);
        jsonResponse(req, .ok, body, keep_alive);
    } else if (method == .POST and std.mem.eql(u8, path, api.scheduler_job_route)) {
        const body = readRequestBody(req, alloc) catch |err| {
            const st: std.http.Status = if (err == error.PayloadTooLarge) .payload_too_large else .bad_request;
            respondError(req, alloc, st, if (err == error.PayloadTooLarge) "请求体过大" else "请求体读取失败", false);
            return false;
        };
        defer alloc.free(body);
        ctx.cfg.engine.schedulerUpsert(body) catch |err| {
            if (err == error.PersistFailed) {
                respondError(req, alloc, .internal_server_error, "排程保存失败", keep_alive);
                return keep_alive;
            }
            const msg = switch (err) {
                error.InvalidTaskId => "task_id 不能为空",
                error.InvalidJobId => "job id 非法（仅允许字母数字下划线连字符，最长 64）",
                error.InvalidDailyTimes => "daily 模式 times 非法（格式 HH:MM,HH:MM）",
                error.InvalidOptsJson => "opts_json 必须是 JSON 对象",
                error.TooManyJobs => "计划任务数量已达上限",
                else => "排程配置无效",
            };
            respondError(req, alloc, .bad_request, msg, keep_alive);
            return keep_alive;
        };
        const state = ctx.cfg.engine.schedulerJson(alloc) catch {
            jsonResponse(req, .ok, "{\"ok\":true}\n", keep_alive);
            return keep_alive;
        };
        defer alloc.free(state);
        jsonResponse(req, .ok, state, keep_alive);
    } else if (method == .POST and std.mem.eql(u8, path, api.scheduler_delete_route)) {
        const body = readRequestBody(req, alloc) catch |err| {
            const st: std.http.Status = if (err == error.PayloadTooLarge) .payload_too_large else .bad_request;
            respondError(req, alloc, st, if (err == error.PayloadTooLarge) "请求体过大" else "请求体读取失败", false);
            return false;
        };
        defer alloc.free(body);
        const id = extractStringField(alloc, body, "id") catch {
            respondError(req, alloc, .internal_server_error, "内部错误", keep_alive);
            return keep_alive;
        };
        defer alloc.free(id);
        const deleted = ctx.cfg.engine.schedulerDelete(id) catch {
            respondError(req, alloc, .internal_server_error, "排程保存失败", keep_alive);
            return keep_alive;
        };
        if (!deleted) {
            respondError(req, alloc, .not_found, "未找到计划任务", keep_alive);
            return keep_alive;
        }
        jsonResponse(req, .ok, "{\"ok\":true}\n", keep_alive);
    } else if (method == .POST and std.mem.eql(u8, path, api.scheduler_enable_route)) {
        const body = readRequestBody(req, alloc) catch |err| {
            const st: std.http.Status = if (err == error.PayloadTooLarge) .payload_too_large else .bad_request;
            respondError(req, alloc, st, if (err == error.PayloadTooLarge) "请求体过大" else "请求体读取失败", false);
            return false;
        };
        defer alloc.free(body);
        const id = extractStringField(alloc, body, "id") catch {
            respondError(req, alloc, .internal_server_error, "内部错误", keep_alive);
            return keep_alive;
        };
        defer alloc.free(id);
        const enabled = extractBoolField(alloc, body, "enabled", true);
        const updated = ctx.cfg.engine.schedulerSetEnabled(id, enabled) catch {
            respondError(req, alloc, .internal_server_error, "排程保存失败", keep_alive);
            return keep_alive;
        };
        if (!updated) {
            respondError(req, alloc, .not_found, "未找到计划任务", keep_alive);
            return keep_alive;
        }
        jsonResponse(req, .ok, "{\"ok\":true}\n", keep_alive);
    } else if (method == .POST and std.mem.eql(u8, path, api.scheduler_run_route)) {
        const body = readRequestBody(req, alloc) catch |err| {
            const st: std.http.Status = if (err == error.PayloadTooLarge) .payload_too_large else .bad_request;
            respondError(req, alloc, st, if (err == error.PayloadTooLarge) "请求体过大" else "请求体读取失败", false);
            return false;
        };
        defer alloc.free(body);
        const id = extractStringField(alloc, body, "id") catch {
            respondError(req, alloc, .internal_server_error, "内部错误", keep_alive);
            return keep_alive;
        };
        defer alloc.free(id);
        const queued = ctx.cfg.engine.schedulerRunNow(id) catch {
            respondError(req, alloc, .internal_server_error, "排程保存失败", keep_alive);
            return keep_alive;
        };
        if (!queued) {
            respondError(req, alloc, .not_found, "未找到计划任务", keep_alive);
            return keep_alive;
        }
        jsonResponse(req, .ok, "{\"ok\":true}\n", keep_alive);
    } else if (method == .POST and std.mem.eql(u8, path, api.task_stop_route)) {
        ctx.cfg.engine.stopTask();
        jsonResponse(req, .ok, "{\"ok\":true}\n", keep_alive);
    } else if (method == .POST and std.mem.eql(u8, path, api.reload_route)) {
        const n = ctx.cfg.engine.reloadTemplates() catch {
            respondError(req, alloc, .internal_server_error, "模板重载失败", keep_alive);
            return keep_alive;
        };
        const sr = ctx.cfg.engine.reloadStrategies(alloc, "") catch {
            respondError(req, alloc, .bad_request, "关卡策略包校验失败", keep_alive);
            return keep_alive;
        };
        defer if (sr.extra_json.len > 0) alloc.free(sr.extra_json);
        var raw_aw = std.Io.Writer.Allocating.init(alloc);
        defer raw_aw.deinit();
        const rw = &raw_aw.writer;
        rw.print("{{\"ok\":true,\"templates\":true,\"count\":{d},\"strategies\":{d},\"game\":", .{ n, sr.count }) catch {
            jsonResponse(req, .ok, "{\"ok\":true,\"templates\":true}\n", keep_alive);
            return keep_alive;
        };
        rw.writeAll(if (sr.extra_json.len > 0) sr.extra_json else "{}") catch {};
        rw.writeAll("}\n") catch {};
        jsonResponse(req, .ok, rw.buffered(), keep_alive);
    } else if (method == .POST and std.mem.eql(u8, path, api.connect_route)) {
        const body = readRequestBody(req, alloc) catch |err| {
            const st: std.http.Status = if (err == error.PayloadTooLarge) .payload_too_large else .bad_request;
            respondError(req, alloc, st, if (err == error.PayloadTooLarge) "请求体过大" else "请求体读取失败", false);
            return false;
        };
        defer alloc.free(body);
        const serial = extractSerial(alloc, body) catch {
            respondError(req, alloc, .internal_server_error, "内部错误", keep_alive);
            return keep_alive;
        };
        defer alloc.free(serial);
        ctx.cfg.engine.connect(serial) catch {
            const msg = ctx.cfg.engine.lastErrorDup(alloc) catch alloc.dupe(u8, "连接失败") catch {
                respondError(req, alloc, .internal_server_error, "连接失败", keep_alive);
                return keep_alive;
            };
            defer alloc.free(msg);
            respondError(req, alloc, .internal_server_error, msg, keep_alive);
            return keep_alive;
        };
        jsonResponse(req, .ok, "{\"ok\":true}\n", keep_alive);
    } else if (method == .POST and std.mem.eql(u8, path, api.task_start_route)) {
        const body = readRequestBody(req, alloc) catch |err| {
            const st: std.http.Status = if (err == error.PayloadTooLarge) .payload_too_large else .bad_request;
            respondError(req, alloc, st, if (err == error.PayloadTooLarge) "请求体过大" else "请求体读取失败", false);
            return false;
        };
        defer alloc.free(body);
        const task_id = extractStringField(alloc, body, "task_id") catch {
            respondError(req, alloc, .internal_server_error, "内部错误", keep_alive);
            return keep_alive;
        };
        defer alloc.free(task_id);
        const interval_s = extractStringField(alloc, body, "interval") catch {
            respondError(req, alloc, .internal_server_error, "内部错误", keep_alive);
            return keep_alive;
        };
        defer alloc.free(interval_s);
        var interval_ms: i64 = 300;
        if (std.fmt.parseInt(i64, interval_s, 10)) |v| {
            if (v > 0) interval_ms = std.math.clamp(v, 50, 5000);
        } else |_| {}
        ctx.cfg.engine.startTaskJson(task_id, interval_ms, body) catch {
            const msg = ctx.cfg.engine.lastErrorDup(alloc) catch alloc.dupe(u8, "启动任务失败") catch {
                respondError(req, alloc, .internal_server_error, "启动任务失败", keep_alive);
                return keep_alive;
            };
            defer alloc.free(msg);
            respondError(req, alloc, .internal_server_error, msg, keep_alive);
            return keep_alive;
        };
        jsonResponse(req, .ok, "{\"ok\":true}\n", keep_alive);
    } else if (dispatchExtensions(ctx, req, alloc, method, path, target, keep_alive)) {
        // 游戏包扩展路由已处理。
    } else if (ctx.cfg.notify) |hub| {
        // ---------------- 通知面（可插拔渠道） ----------------
        if (method == .GET and std.mem.eql(u8, path, api.notify_config_route)) {
            const body = hub.configViewJson(alloc) catch {
                respondError(req, alloc, .internal_server_error, "通知配置读取失败", keep_alive);
                return keep_alive;
            };
            defer alloc.free(body);
            jsonResponse(req, .ok, body, keep_alive);
        } else if (method == .POST and std.mem.eql(u8, path, api.notify_config_route)) {
            const body = readRequestBody(req, alloc) catch |err| {
                const st: std.http.Status = if (err == error.PayloadTooLarge) .payload_too_large else .bad_request;
                respondError(req, alloc, st, if (err == error.PayloadTooLarge) "请求体过大" else "请求体读取失败", false);
                return false;
            };
            defer alloc.free(body);
            hub.setConfigJson(alloc, body) catch {
                respondError(req, alloc, .bad_request, "通知配置无效", keep_alive);
                return keep_alive;
            };
            jsonResponse(req, .ok, "{\"ok\":true}\n", keep_alive);
        } else if (method == .GET and std.mem.eql(u8, path, api.notify_status_route)) {
            const body = hub.statusJson(alloc) catch {
                respondError(req, alloc, .internal_server_error, "通知状态读取失败", keep_alive);
                return keep_alive;
            };
            defer alloc.free(body);
            jsonResponse(req, .ok, body, keep_alive);
        } else if (method == .POST and std.mem.eql(u8, path, api.notify_test_route)) {
            var body_ok = true;
            const body = readRequestBody(req, alloc) catch blk: {
                body_ok = false;
                break :blk "";
            };
            defer if (body.len > 0) alloc.free(body);
            const text = extractStringField(alloc, body, "text") catch alloc.dupe(u8, "") catch "";
            defer if (text.len > 0) alloc.free(text);
            hub.sendTest(if (text.len > 0) text else "通知连通测试");
            const resp_ka = keep_alive and body_ok;
            jsonResponse(req, .ok, "{\"ok\":true}\n", resp_ka);
            return resp_ka;
        } else if (method == .POST and std.mem.eql(u8, path, api.notify_register_begin_route)) {
            const reg = hub.registrar orelse {
                respondError(req, alloc, .not_implemented, "未注册扫码创建应用服务", keep_alive);
                return keep_alive;
            };
            const r = reg.beginFn(alloc, ctx.cfg.engine.io) catch |err| {
                var ebuf: [192]u8 = undefined;
                const emsg = std.fmt.bufPrint(&ebuf, "生成二维码失败: {s}", .{@errorName(err)}) catch "生成二维码失败";
                respondError(req, alloc, .internal_server_error, emsg, keep_alive);
                return keep_alive;
            };
            defer reg.freeBeginFn(alloc, r);
            const body = dtoJson(alloc, r) catch {
                respondError(req, alloc, .internal_server_error, "响应生成失败", keep_alive);
                return keep_alive;
            };
            defer alloc.free(body);
            jsonResponse(req, .ok, body, keep_alive);
        } else if (method == .POST and std.mem.eql(u8, path, api.notify_register_poll_route)) {
            const reg = hub.registrar orelse {
                respondError(req, alloc, .not_implemented, "未注册扫码创建应用服务", keep_alive);
                return keep_alive;
            };
            const body = readRequestBody(req, alloc) catch |err| {
                const st: std.http.Status = if (err == error.PayloadTooLarge) .payload_too_large else .bad_request;
                respondError(req, alloc, st, if (err == error.PayloadTooLarge) "请求体过大" else "请求体读取失败", false);
                return false;
            };
            defer alloc.free(body);
            const session = extractStringField(alloc, body, "session") catch alloc.dupe(u8, "") catch "";
            defer if (session.len > 0) alloc.free(session);
            const r = reg.pollFn(alloc, ctx.cfg.engine.io, session) catch {
                respondError(req, alloc, .internal_server_error, "轮询失败", keep_alive);
                return keep_alive;
            };
            defer reg.freePollFn(alloc, r);
            if (std.mem.eql(u8, r.state, "success")) {
                applyRegisteredApp(hub, alloc, reg, r) catch {
                    respondError(req, alloc, .internal_server_error, "凭证已取得但保存配置失败", keep_alive);
                    return keep_alive;
                };
            }
            var masked = r;
            masked.app_secret = "";
            const out = dtoJson(alloc, masked) catch {
                respondError(req, alloc, .internal_server_error, "响应生成失败", keep_alive);
                return keep_alive;
            };
            defer alloc.free(out);
            jsonResponse(req, .ok, out, keep_alive);
        } else if (method == .POST and std.mem.eql(u8, path, api.notify_register_cancel_route)) {
            const reg = hub.registrar orelse {
                respondError(req, alloc, .not_implemented, "未注册扫码创建应用服务", keep_alive);
                return keep_alive;
            };
            var body_ok = true;
            const body = readRequestBody(req, alloc) catch blk: {
                body_ok = false;
                break :blk "";
            };
            defer if (body.len > 0) alloc.free(body);
            const session = extractStringField(alloc, body, "session") catch alloc.dupe(u8, "") catch "";
            defer if (session.len > 0) alloc.free(session);
            reg.cancelFn(ctx.cfg.engine.io, session);
            const resp_ka = keep_alive and body_ok;
            jsonResponse(req, .ok, "{\"ok\":true}\n", resp_ka);
            return resp_ka;
        } else if (isKnownCoreRoute(path) or isKnownNotifyRoute(path)) {
            respondError(req, alloc, .method_not_allowed, "method not allowed", keep_alive);
        } else {
            respondError(req, alloc, .not_found, "not found", keep_alive);
        }
    } else if (isKnownCoreRoute(path)) {
        respondError(req, alloc, .method_not_allowed, "method not allowed", keep_alive);
    } else {
        respondError(req, alloc, .not_found, "not found", keep_alive);
    }
    return keep_alive;
}

fn isKnownCoreRoute(path: []const u8) bool {
    return std.mem.eql(u8, path, api.version_route) or
        std.mem.eql(u8, path, api.game_route) or
        std.mem.eql(u8, path, api.status_route) or
        std.mem.eql(u8, path, api.devices_route) or
        std.mem.eql(u8, path, api.tasks_route) or
        std.mem.eql(u8, path, api.screenshot_route) or
        std.mem.eql(u8, path, api.perf_route) or
        std.mem.eql(u8, path, api.perf_runs_route) or
        std.mem.eql(u8, path, api.perf_history_route) or
        std.mem.eql(u8, path, api.events_route) or
        std.mem.eql(u8, path, api.connect_route) or
        std.mem.eql(u8, path, api.task_start_route) or
        std.mem.eql(u8, path, api.task_stop_route) or
        std.mem.eql(u8, path, api.ui_settings_route) or
        std.mem.eql(u8, path, api.scheduler_route) or
        std.mem.eql(u8, path, api.scheduler_job_route) or
        std.mem.eql(u8, path, api.scheduler_delete_route) or
        std.mem.eql(u8, path, api.scheduler_enable_route) or
        std.mem.eql(u8, path, api.scheduler_run_route) or
        std.mem.eql(u8, path, api.reload_route);
}

fn isKnownNotifyRoute(path: []const u8) bool {
    return std.mem.eql(u8, path, api.notify_config_route) or
        std.mem.eql(u8, path, api.notify_status_route) or
        std.mem.eql(u8, path, api.notify_test_route) or
        std.mem.eql(u8, path, api.notify_register_begin_route) or
        std.mem.eql(u8, path, api.notify_register_poll_route) or
        std.mem.eql(u8, path, api.notify_register_cancel_route);
}

test "extractSerial 解析连接请求体" {
    const testing = std.testing;
    const cases = [_][2][]const u8{
        .{ "{\"serial\":\"127.0.0.1:16384\"}", "127.0.0.1:16384" },
        .{ "{\"serial\": \"\"}", "" },
        .{ "{}", "" },
        .{ "", "" },
        .{ "{\"serial\":\"a\\\"b\"}", "a\"b" },
        .{ "{\"serial\":\"1\\u003a2\"}", "1:2" },
    };
    for (cases) |c| {
        const got = try extractSerial(testing.allocator, c[0]);
        defer testing.allocator.free(got);
        try testing.expectEqualStrings(c[1], got);
    }
}

test "extractStringField 取嵌套 opts 字段" {
    const testing = std.testing;
    const body = "{\"task_id\":\"preview\",\"opts\":{\"interval\":\"150\"}}";
    const tid = try extractStringField(testing.allocator, body, "task_id");
    defer testing.allocator.free(tid);
    try testing.expectEqualStrings("preview", tid);
    const iv = try extractStringField(testing.allocator, body, "interval");
    defer testing.allocator.free(iv);
    try testing.expectEqualStrings("150", iv);
}

test "isAllowedOrigin 与 isLoopbackHostPort 拦截跨站与非法 Host" {
    try std.testing.expect(isAllowedOrigin(""));
    try std.testing.expect(isAllowedOrigin("http://localhost:3000"));
    try std.testing.expect(isAllowedOrigin("https://127.0.0.1:60715"));
    try std.testing.expect(isAllowedOrigin("http://[::1]:8080"));
    try std.testing.expect(isLoopbackHostPort("127.0.0.1:60715"));
    try std.testing.expect(isLoopbackHostPort("localhost"));

    try std.testing.expect(!isAllowedOrigin("https://evil.com"));
    try std.testing.expect(!isAllowedOrigin("http://127.0.0.1.evil.com"));
    try std.testing.expect(!isAllowedOrigin("javascript:alert(1)"));
    try std.testing.expect(!isLoopbackHostPort("127.0.0.1:99999"));
    try std.testing.expect(!isLoopbackHostPort("example.com"));
}

test "isKnownCoreRoute 与 isKnownNotifyRoute 覆盖核心与通知路由" {
    try std.testing.expect(isKnownCoreRoute(api.status_route));
    try std.testing.expect(isKnownCoreRoute(api.task_start_route));
    try std.testing.expect(isKnownCoreRoute(api.reload_route));
    try std.testing.expect(isKnownCoreRoute(api.scheduler_route));
    try std.testing.expect(isKnownCoreRoute(api.scheduler_job_route));
    try std.testing.expect(isKnownNotifyRoute(api.notify_config_route));
    try std.testing.expect(isKnownNotifyRoute(api.notify_register_poll_route));
    try std.testing.expect(!isKnownCoreRoute("/api/does-not-exist"));
    try std.testing.expect(!isKnownNotifyRoute("/api/does-not-exist"));
}
