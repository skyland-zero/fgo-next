//! HTTP 命令面。
//!
//! 已真实响应：version/status/devices/device-connect/screenshot/tasks(preview)/
//! tasks/start·stop/admin-reload 与 SSE 事件枢纽订阅；其余任务随 Phase 3+ 接入。
//! 每连接一个线程、处理完一个请求即关连接（keep_alive=false），
//! SSE 是唯一长连接例外（走 respondStreaming）。

const std = @import("std");
const api = @import("api.zig");
const engine_mod = @import("engine.zig");
const sse = @import("sse.zig");
const task_farm = @import("core/task_farm.zig");
const notify_mod = @import("notify.zig");
const notify_feishu = @import("notify_feishu.zig");
const ui_ws = @import("ui_ws.zig");
const formations_mod = @import("formations.zig");

pub const Config = struct {
    engine: *engine_mod.Engine,
    token: []const u8 = "",
    notify: ?*notify_mod.Hub = null,
};

pub const ConnectionContext = struct {
    io: std.Io,
    stream: std.Io.net.Stream,
    cfg: Config,
};

const version_body =
    "{\"impl\":\"zig\",\"protocol\":1,\"version\":\"0.1.0\"}\n";

fn jsonResponse(req: *std.http.Server.Request, status: std.http.Status, body: []const u8) void {
    const headers = [_]std.http.Header{
        .{ .name = "content-type", .value = "application/json" },
        .{ .name = "access-control-allow-origin", .value = "*" },
        .{ .name = "access-control-allow-headers", .value = "X-Fgo-Token, Content-Type" },
    };
    req.respond(body, .{
        .status = status,
        .keep_alive = false,
        .extra_headers = &headers,
    }) catch {};
}

fn errorBody(alloc: std.mem.Allocator, msg: []const u8) []const u8 {
    var aw = std.Io.Writer.Allocating.init(alloc);
    errdefer aw.deinit();
    const w = &aw.writer;
    w.writeAll("{\"error\":\"") catch return "{\"error\":\"internal\"}\n";
    api.writeJsonStringContent(w, msg) catch return "{\"error\":\"internal\"}\n";
    w.writeAll("\"}\n") catch return "{\"error\":\"internal\"}\n";
    return aw.toOwnedSlice() catch "{\"error\":\"internal\"}\n";
}

fn respondError(req: *std.http.Server.Request, alloc: std.mem.Allocator, status: std.http.Status, msg: []const u8) void {
    const eb = errorBody(alloc, msg);
    defer alloc.free(eb);
    jsonResponse(req, status, eb);
}

fn binaryPngResponse(req: *std.http.Server.Request, body: []const u8) void {
    const headers = [_]std.http.Header{
        .{ .name = "content-type", .value = "image/png" },
        .{ .name = "cache-control", .value = "public, max-age=3600" },
        .{ .name = "access-control-allow-origin", .value = "*" },
    };
    req.respond(body, .{
        .status = .ok,
        .keep_alive = false,
        .extra_headers = &headers,
    }) catch {};
}

fn binaryImageResponse(req: *std.http.Server.Request, body: []const u8, content_type: []const u8) void {
    const headers = [_]std.http.Header{
        .{ .name = "content-type", .value = content_type },
        .{ .name = "cache-control", .value = "public, max-age=3600" },
        .{ .name = "access-control-allow-origin", .value = "*" },
    };
    req.respond(body, .{
        .status = .ok,
        .keep_alive = false,
        .extra_headers = &headers,
    }) catch {};
}

fn queryParam(target: []const u8, name: []const u8) ?[]const u8 {
    const qpos = std.mem.indexOfScalar(u8, target, '?') orelse return null;
    var it = std.mem.splitScalar(u8, target[qpos + 1 ..], '&');
    while (it.next()) |pair| {
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        if (std.mem.eql(u8, pair[0..eq], name)) return pair[eq + 1 ..];
    }
    return null;
}

fn binaryJpegResponse(req: *std.http.Server.Request, body: []const u8, seq_str: []const u8) void {
    const headers = [_]std.http.Header{
        .{ .name = "content-type", .value = "image/jpeg" },
        .{ .name = "cache-control", .value = "no-store" },
        .{ .name = "access-control-allow-origin", .value = "*" },
        .{ .name = "x-frame-seq", .value = seq_str },
    };
    req.respond(body, .{
        .status = .ok,
        .keep_alive = false,
        .extra_headers = &headers,
    }) catch {};
}

/// 读请求体（readerExpectContinue 会作废 head 字符串，调用方须已用完 path）。
fn readRequestBody(req: *std.http.Server.Request, alloc: std.mem.Allocator) ![]u8 {
    var buf: [4096]u8 = undefined;
    const r = try req.readerExpectContinue(&buf);
    return r.allocRemaining(alloc, .unlimited) catch return error.OutOfMemory;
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

fn tokenOk(req: *std.http.Server.Request, token: []const u8) bool {
    if (token.len == 0) return true;
    var it = req.iterateHeaders();
    while (it.next()) |h| {
        if (std.ascii.eqlIgnoreCase(h.name, "x-fgo-token")) {
            return std.mem.eql(u8, h.value, token);
        }
    }
    return false;
}

/// 把 DTO 序列化成一行 JSON 响应体（调用方 free）。
fn dtoJson(alloc: std.mem.Allocator, value: anytype) ![]u8 {
    const text = try std.json.Stringify.valueAlloc(alloc, value, .{});
    defer alloc.free(text);
    return std.fmt.allocPrint(alloc, "{s}\n", .{text});
}

/// 扫码成功后把新应用凭证写进飞书渠道配置：默认私聊扫码人，并加入白名单。
fn applyRegisteredApp(hub: *notify_mod.Hub, alloc: std.mem.Allocator, r: api.NotifyRegisterPoll) !void {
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
        if (std.mem.eql(u8, c.kind, "feishu")) {
            idx = i;
            break;
        }
    }
    if (idx == null) {
        try channels.append(alloc, .{
            .id = "feishu-main",
            .kind = "feishu",
            .enabled = true,
            .mode = "app",
            .domain = "feishu",
            .receive_id_type = "open_id",
            .realtime = true,
        });
        idx = channels.items.len - 1;
    }
    const c = &channels.items[idx.?];
    c.enabled = true;
    c.mode = "app";
    c.domain = "feishu";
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
            try users.appendSlice(alloc, c.allowed_users);
            try users.append(alloc, r.open_id);
            c.allowed_users = users.items;
        }
    }
    parsed.value.channels = channels.items;
    const body = try std.json.Stringify.valueAlloc(alloc, parsed.value, .{});
    defer alloc.free(body);
    try hub.setConfigJson(alloc, body);
}

/// 每连接线程入口，处理完即关闭连接并释放上下文。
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

    var req = server.receiveHead() catch return;

    const target = req.head.target;
    const path_end = std.mem.indexOfScalar(u8, target, '?') orelse target.len;
    const path = target[0..path_end];
    const method = req.head.method;

    if (method == .OPTIONS) {
        jsonResponse(&req, .no_content, "");
        return;
    }

    if (!tokenOk(&req, ctx.cfg.token)) {
        jsonResponse(&req, .unauthorized, errorBody(alloc, "invalid token"));
        return;
    }

    // UI WebSocket 主通道：复用 60715 的 HTTP Upgrade；REST/SSE 路由保持原样。
    switch (req.upgradeRequested()) {
        .websocket => |key| {
            if (!std.mem.eql(u8, path, api.ui_ws_route)) {
                respondError(&req, alloc, .bad_request, "websocket upgrade only at /ws/ui");
                return;
            }
            if (key == null or key.?.len == 0) {
                respondError(&req, alloc, .bad_request, "missing sec-websocket-key");
                return;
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
                jsonResponse(&req, .upgrade_required, errorBody(alloc, "websocket version 13 required"));
                return;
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
            var ws = req.respondWebSocket(.{ .key = key.? }) catch return;
            ui_ws.run(ctx.cfg.engine, ctx.cfg.notify, &ws, last_seq);
            return;
        },
        .other => {},
        .none => {},
    }

    if (method == .GET and std.mem.eql(u8, path, api.version_route)) {
        jsonResponse(&req, .ok, version_body);
    } else if (method == .GET and std.mem.eql(u8, path, api.status_route)) {
        const body = ctx.cfg.engine.statusJson(alloc) catch {
            jsonResponse(&req, .internal_server_error, errorBody(alloc, "status unavailable"));
            return;
        };
        defer alloc.free(body);
        jsonResponse(&req, .ok, body);
    } else if (method == .GET and std.mem.eql(u8, path, api.devices_route)) {
        const body = ctx.cfg.engine.devicesJson(alloc) catch {
            const msg = ctx.cfg.engine.lastErrorDup(alloc) catch alloc.dupe(u8, "adb devices 失败") catch {
                jsonResponse(&req, .internal_server_error, errorBody(alloc, "adb devices 失败"));
                return;
            };
            defer alloc.free(msg);
            respondError(&req, alloc, .internal_server_error, msg);
            return;
        };
        defer alloc.free(body);
        jsonResponse(&req, .ok, body);
    } else if (method == .GET and std.mem.eql(u8, path, api.tasks_route)) {
        const body = ctx.cfg.engine.tasksJson(alloc) catch {
            respondError(&req, alloc, .internal_server_error, "任务列表生成失败");
            return;
        };
        defer alloc.free(body);
        jsonResponse(&req, .ok, body);
    } else if (method == .GET and std.mem.eql(u8, path, api.formations_route)) {
        const body = formations_mod.configResponseJson(alloc, ctx.io, null) catch {
            respondError(&req, alloc, .internal_server_error, "编队配置读取失败");
            return;
        };
        defer alloc.free(body);
        jsonResponse(&req, .ok, body);
    } else if (method == .POST and std.mem.eql(u8, path, api.formations_route)) {
        const body = readRequestBody(&req, alloc) catch {
            respondError(&req, alloc, .bad_request, "请求体读取失败");
            return;
        };
        defer alloc.free(body);
        formations_mod.saveConfigRaw(alloc, ctx.io, null, body) catch |err| {
            const msg = std.fmt.allocPrint(alloc, "编队配置无效: {s}", .{@errorName(err)}) catch alloc.dupe(u8, "编队配置无效") catch {
                respondError(&req, alloc, .internal_server_error, "编队配置无效");
                return;
            };
            defer alloc.free(msg);
            respondError(&req, alloc, .bad_request, msg);
            return;
        };
        jsonResponse(&req, .ok, "{\"ok\":true}\n");
    } else if (method == .GET and std.mem.eql(u8, path, api.catalog_servants_route)) {
        const body = formations_mod.servantsCatalogJson(alloc, ctx.io) catch {
            respondError(&req, alloc, .internal_server_error, "从者目录读取失败");
            return;
        };
        defer alloc.free(body);
        jsonResponse(&req, .ok, body);
    } else if (method == .GET and std.mem.eql(u8, path, api.catalog_equips_route)) {
        const body = formations_mod.equipsCatalogJson(alloc, ctx.io) catch {
            respondError(&req, alloc, .internal_server_error, "礼装目录读取失败");
            return;
        };
        defer alloc.free(body);
        jsonResponse(&req, .ok, body);
    } else if (method == .GET and std.mem.eql(u8, path, api.catalog_image_route)) {
        const kind = queryParam(target, "kind") orelse "";
        const id = queryParam(target, "id") orelse "";
        if (std.mem.eql(u8, kind, "servant_card")) {
            const bytes = formations_mod.servantCardBytes(alloc, ctx.io, ctx.cfg.engine.templates.dir, id) catch {
                respondError(&req, alloc, .not_found, "立绘未下载");
                return;
            };
            defer alloc.free(bytes);
            binaryImageResponse(&req, bytes, "image/jpeg");
            return;
        }
        const tmpl_name = formations_mod.templateNameForCatalogId(alloc, kind, id) orelse {
            respondError(&req, alloc, .not_found, "未找到图像");
            return;
        };
        defer alloc.free(tmpl_name);
        const bytes = ctx.cfg.engine.templates.readRaw(tmpl_name) catch {
            respondError(&req, alloc, .not_found, "图像文件缺失");
            return;
        };
        defer alloc.free(bytes);
        binaryPngResponse(&req, bytes);
    } else if (method == .GET and std.mem.eql(u8, path, api.screenshot_route)) {
        var seq: u64 = 0;
        const jpg = ctx.cfg.engine.captureFresh(&seq) catch |err| {
            const msg = ctx.cfg.engine.lastErrorDup(alloc) catch alloc.dupe(u8, "截图失败") catch {
                respondError(&req, alloc, .internal_server_error, "截图失败");
                return;
            };
            defer alloc.free(msg);
            const st: std.http.Status = if (err == error.DeviceUnavailable) .not_found else .internal_server_error;
            respondError(&req, alloc, st, msg);
            return;
        };
        defer alloc.free(jpg);
        var seq_buf: [24]u8 = undefined;
        const seq_str = std.fmt.bufPrint(&seq_buf, "{d}", .{seq}) catch "0";
        binaryJpegResponse(&req, jpg, seq_str);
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
        }) catch return;
        sse.handle(ctx.cfg.engine, &body_writer, last_event_id, sse_frames) catch {};
    } else if (method == .POST and std.mem.eql(u8, path, api.task_stop_route)) {
        ctx.cfg.engine.stopTask();
        jsonResponse(&req, .ok, "{\"ok\":true}\n");
    } else if (method == .POST and std.mem.eql(u8, path, api.reload_route)) {
        const n = ctx.cfg.engine.reloadTemplates() catch {
            respondError(&req, alloc, .internal_server_error, "模板重载失败");
            return;
        };
        const sn = ctx.cfg.engine.reloadStrategies("") catch {
            respondError(&req, alloc, .bad_request, "关卡攻略 JSON 校验失败");
            return;
        };
        const resp = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"templates\":true,\"count\":{d},\"interlude_strategies\":{d},\"quest_strategies\":{d}}}\n", .{ n, sn, sn }) catch {
            jsonResponse(&req, .ok, "{\"ok\":true,\"templates\":true}\n");
            return;
        };
        defer alloc.free(resp);
        jsonResponse(&req, .ok, resp);
    } else if (method == .POST and std.mem.eql(u8, path, api.connect_route)) {
        const body = readRequestBody(&req, alloc) catch {
            respondError(&req, alloc, .bad_request, "请求体读取失败");
            return;
        };
        defer alloc.free(body);
        const serial = extractSerial(alloc, body) catch {
            respondError(&req, alloc, .internal_server_error, "内部错误");
            return;
        };
        defer alloc.free(serial);
        ctx.cfg.engine.connect(serial) catch {
            const msg = ctx.cfg.engine.lastErrorDup(alloc) catch alloc.dupe(u8, "连接失败") catch {
                respondError(&req, alloc, .internal_server_error, "连接失败");
                return;
            };
            defer alloc.free(msg);
            respondError(&req, alloc, .internal_server_error, msg);
            return;
        };
        jsonResponse(&req, .ok, "{\"ok\":true}\n");
    } else if (method == .POST and std.mem.eql(u8, path, api.task_start_route)) {
        const body = readRequestBody(&req, alloc) catch {
            respondError(&req, alloc, .bad_request, "请求体读取失败");
            return;
        };
        defer alloc.free(body);
        const task_id = extractStringField(alloc, body, "task_id") catch {
            respondError(&req, alloc, .internal_server_error, "内部错误");
            return;
        };
        defer alloc.free(task_id);
        const interval_s = extractStringField(alloc, body, "interval") catch {
            respondError(&req, alloc, .internal_server_error, "内部错误");
            return;
        };
        defer alloc.free(interval_s);
        var interval_ms: i64 = 300;
        if (std.fmt.parseInt(i64, interval_s, 10)) |v| {
            if (v > 0) interval_ms = std.math.clamp(v, 50, 5000);
        } else |_| {}
        // farm 选项（字符串字段先取出，startTaskOpts 内复制入引擎持有）。
        const quest = extractStringField(alloc, body, "quest") catch "";
        defer if (quest.len > 0) alloc.free(quest);
        const chapter = extractStringField(alloc, body, "chapter") catch "";
        defer if (chapter.len > 0) alloc.free(chapter);
        const strategy = extractStringField(alloc, body, "strategy") catch "";
        defer if (strategy.len > 0) alloc.free(strategy);
        const battle_profile = extractStringField(alloc, body, "battle_profile") catch "";
        defer if (battle_profile.len > 0) alloc.free(battle_profile);
        const support = extractStringField(alloc, body, "support") catch "";
        defer if (support.len > 0) alloc.free(support);
        const support_template = extractStringField(alloc, body, "support_template") catch "";
        defer if (support_template.len > 0) alloc.free(support_template);
        const skills = extractStringField(alloc, body, "skills") catch "";
        defer if (skills.len > 0) alloc.free(skills);
        const plan = extractStringField(alloc, body, "plan") catch "";
        defer if (plan.len > 0) alloc.free(plan);
        const preset = extractStringField(alloc, body, "preset") catch "";
        defer if (preset.len > 0) alloc.free(preset);
        const output = extractStringField(alloc, body, "output") catch "";
        defer if (output.len > 0) alloc.free(output);
        const pkg = extractStringField(alloc, body, "pkg") catch "";
        defer if (pkg.len > 0) alloc.free(pkg);
        const config = extractStringField(alloc, body, "config") catch "";
        defer if (config.len > 0) alloc.free(config);
        const steps = extractStringField(alloc, body, "steps") catch "";
        defer if (steps.len > 0) alloc.free(steps);
        const paid = extractStringField(alloc, body, "paid") catch "";
        defer if (paid.len > 0) alloc.free(paid);
        const paid_story = std.mem.eql(u8, paid, "true") or std.mem.eql(u8, paid, "1");
        const mail_mode = extractStringField(alloc, body, "mode") catch "";
        defer if (mail_mode.len > 0) alloc.free(mail_mode);
        const inventory_scope = extractStringField(alloc, body, "scope") catch "";
        defer if (inventory_scope.len > 0) alloc.free(inventory_scope);
        const equip_filter = extractStringField(alloc, body, "equip_filter") catch "";
        defer if (equip_filter.len > 0) alloc.free(equip_filter);
        const servant_id = extractStringField(alloc, body, "servant_id") catch "";
        defer if (servant_id.len > 0) alloc.free(servant_id);
        const servant_mode_raw = extractStringField(alloc, body, "servant_mode") catch "";
        defer if (servant_mode_raw.len > 0) alloc.free(servant_mode_raw);
        const enhance_servant_mode: task_farm.ServantMode = if (servant_mode_raw.len == 0)
            (if (servant_id.len > 0) .all else .current)
        else if (std.mem.eql(u8, servant_mode_raw, "current"))
            .current
        else if (std.mem.eql(u8, servant_mode_raw, "all"))
            .all
        else
            .link;
        const material_mode_raw = extractStringField(alloc, body, "material_mode") catch "";
        defer if (material_mode_raw.len > 0) alloc.free(material_mode_raw);
        const mail_mode2 = extractStringField(alloc, body, "mail_mode") catch "";
        defer if (mail_mode2.len > 0) alloc.free(mail_mode2);
        const slot_mode_raw = mail_mode;
        const slot_mode: task_farm.SlotMode = if (std.mem.eql(u8, slot_mode_raw, "custom")) .custom else .all;
        // 编队选项默认：智能编队 + 回退指定编队 1 + 关闭自动/内置回退（缺失字段时）；显式空串表示沿用旧设置。
        const formation_mode_present = hasJsonField(body, "formation_mode");
        const formation_mode_raw = extractStringField(alloc, body, "formation_mode") catch "";
        defer if (formation_mode_raw.len > 0) alloc.free(formation_mode_raw);
        const formation_mode: []const u8 = if (formation_mode_present) formation_mode_raw else "smart";
        const formation_id_present = hasJsonField(body, "formation_id");
        const formation_id_raw = extractStringField(alloc, body, "formation_id") catch "";
        defer if (formation_id_raw.len > 0) alloc.free(formation_id_raw);
        const formation_id: []const u8 = if (formation_id_present) formation_id_raw else "1";
        const formation_fallback_auto = optBool(alloc, body, "formation_fallback_auto", false);
        const formation_fallback_builtin = optBool(alloc, body, "formation_fallback_builtin", false);
        const farm_opts = task_farm.FarmOptions{
            .times = optInt(alloc, body, "times", 1),
            .max_turn = optInt(alloc, body, "max_turn", 40),
            .settle_ms = optInt(alloc, body, "settle_ms", 60000),
            .quest = if (quest.len > 0) quest else "",
            .chapter = if (chapter.len > 0) chapter else "",
            .team = optInt(alloc, body, "team", 0),
            .strategy = if (strategy.len > 0) strategy else "auto",
            .battle_profile = if (battle_profile.len > 0) battle_profile else "fast",
            .support_json = support,
            .support_template = support_template,
            .skills_json = skills,
            .plan_file = plan,
            .preset = preset,
            .output = output,
            .pkg = pkg,
            .config = config,
            .steps = steps,
            .paid_story = paid_story,
            .battle_times = optInt(alloc, body, "battle_times", 0),
            .timeout_ms = optInt(alloc, body, "timeout_ms", 90000),
            .apples = optInt(alloc, body, "apples", 0),
            .apple_kind = optInt(alloc, body, "apple_kind", 0),
            .auto_formation = optInt(alloc, body, "auto_formation", 0) != 0,
            .formation_mode = formation_mode,
            .formation_id = formation_id,
            .formation_fallback_auto = formation_fallback_auto,
            .formation_fallback_builtin = formation_fallback_builtin,
            // 幕间任务选项（farm 等任务忽略这些通用字段）。
            .max_challenges = optInt(alloc, body, "max_challenges", 10),
            .skip_story = optBool(alloc, body, "skip_story", true),
            .auto_handle_restrictions = optBool(alloc, body, "auto_handle_restrictions", true),
            // 整理礼物盒选项（其他任务忽略）。
            .mail_all = std.mem.eql(u8, if (mail_mode2.len > 0) mail_mode2 else mail_mode, "all"),
            .mail_max_stack = optInt(alloc, body, "max_stack", 10),
            .mail_max_select = optInt(alloc, body, "max_select", 99),
            .mail_star3 = optBool(alloc, body, "star3", true),
            .mail_star4 = optBool(alloc, body, "star4", true),
            .mail_star5 = optBool(alloc, body, "star5", true),
            .mail_scrolls_per_batch = optInt(alloc, body, "scrolls_per_batch", 10),
            .mail_max_batches = optInt(alloc, body, "max_batches", 20),
            .lottery_max_taps = optInt(alloc, body, "max_taps", 20000),
            .infinity_max_rounds = optInt(alloc, body, "max_rounds", 0),
            .inventory_max_pages = optInt(alloc, body, "max_pages", 400),
            .inventory_scope = if (inventory_scope.len > 0) inventory_scope else "both",
            .inventory_equip_filter = if (equip_filter.len > 0) equip_filter else "all",
            .enhance_servant_id = servant_id,
            .enhance_target_level = optInt(alloc, body, "target_level", 0),
            .enhance_max_rounds = optInt(alloc, body, "max_upgrades", 120),
            .enhance_unlock_skills = optBool(alloc, body, "unlock_skills", false),
            .enhance_servant_mode = enhance_servant_mode,
            .enhance_exp_bonus = optBool(alloc, body, "exp_bonus", false),
            .enhance_tidy_giftbox = optBool(alloc, body, "tidy_giftbox", false),
            .enhance_stop_at_cap = optBool(alloc, body, "stop_at_cap", false),
            .enhance_material_mode = if (std.mem.eql(u8, material_mode_raw, "manual")) .manual else .auto,
            .enhance_use_star1 = optBool(alloc, body, "use_star1", false),
            .enhance_use_star2 = optBool(alloc, body, "use_star2", false),
            .enhance_use_star3 = optBool(alloc, body, "use_star3", true),
            .enhance_use_star4 = optBool(alloc, body, "use_star4", true),
            .enhance_use_star5 = optBool(alloc, body, "use_star5", true),
            .enhance_include_fou = optBool(alloc, body, "include_fou", false),
            .skill_mode = slot_mode,
            .append_mode = slot_mode,
            .skill_targets = .{
                optInt(alloc, body, "skill1_level", 10),
                optInt(alloc, body, "skill2_level", 10),
                optInt(alloc, body, "skill3_level", 10),
            },
            .append_targets = .{
                optInt(alloc, body, "append1_level", 10),
                optInt(alloc, body, "append2_level", 10),
                optInt(alloc, body, "append3_level", 10),
                optInt(alloc, body, "append4_level", 10),
                optInt(alloc, body, "append5_level", 10),
            },
            .enhance_check_only = optBool(alloc, body, "check_only", false),
            .bond_fill_replace_existing = optBool(alloc, body, "replace_existing", false),
            .bond_fill_max_fills = optInt(alloc, body, "max_fills", 5),
        };
        ctx.cfg.engine.startTaskOpts(task_id, interval_ms, farm_opts) catch {
            const msg = ctx.cfg.engine.lastErrorDup(alloc) catch alloc.dupe(u8, "启动任务失败") catch {
                respondError(&req, alloc, .internal_server_error, "启动任务失败");
                return;
            };
            defer alloc.free(msg);
            respondError(&req, alloc, .internal_server_error, msg);
            return;
        };
        jsonResponse(&req, .ok, "{\"ok\":true}\n");
    } else if (ctx.cfg.notify) |hub| {
        // ---------------- 通知面（可插拔渠道） ----------------
        if (method == .GET and std.mem.eql(u8, path, api.notify_config_route)) {
            const body = hub.configViewJson(alloc) catch {
                respondError(&req, alloc, .internal_server_error, "通知配置读取失败");
                return;
            };
            defer alloc.free(body);
            jsonResponse(&req, .ok, body);
        } else if (method == .POST and std.mem.eql(u8, path, api.notify_config_route)) {
            const body = readRequestBody(&req, alloc) catch {
                respondError(&req, alloc, .bad_request, "请求体读取失败");
                return;
            };
            defer alloc.free(body);
            hub.setConfigJson(alloc, body) catch {
                respondError(&req, alloc, .bad_request, "通知配置无效");
                return;
            };
            jsonResponse(&req, .ok, "{\"ok\":true}\n");
        } else if (method == .GET and std.mem.eql(u8, path, api.notify_status_route)) {
            const body = hub.statusJson(alloc) catch {
                respondError(&req, alloc, .internal_server_error, "通知状态读取失败");
                return;
            };
            defer alloc.free(body);
            jsonResponse(&req, .ok, body);
        } else if (method == .POST and std.mem.eql(u8, path, api.notify_test_route)) {
            const body = readRequestBody(&req, alloc) catch "";
            defer if (body.len > 0) alloc.free(body);
            const text = extractStringField(alloc, body, "text") catch alloc.dupe(u8, "") catch "";
            defer if (text.len > 0) alloc.free(text);
            hub.sendTest(if (text.len > 0) text else "飞书通知连通测试");
            jsonResponse(&req, .ok, "{\"ok\":true}\n");
        } else if (method == .POST and std.mem.eql(u8, path, api.notify_register_begin_route)) {
            const r = notify_feishu.registerBegin(alloc, ctx.cfg.engine.io) catch |err| {
                var ebuf: [192]u8 = undefined;
                const emsg = std.fmt.bufPrint(&ebuf, "生成二维码失败: {s}", .{@errorName(err)}) catch "生成二维码失败";
                respondError(&req, alloc, .internal_server_error, emsg);
                return;
            };
            const body = dtoJson(alloc, r) catch {
                respondError(&req, alloc, .internal_server_error, "响应生成失败");
                return;
            };
            defer alloc.free(body);
            jsonResponse(&req, .ok, body);
        } else if (method == .POST and std.mem.eql(u8, path, api.notify_register_poll_route)) {
            const body = readRequestBody(&req, alloc) catch {
                respondError(&req, alloc, .bad_request, "请求体读取失败");
                return;
            };
            defer alloc.free(body);
            const session = extractStringField(alloc, body, "session") catch alloc.dupe(u8, "") catch "";
            defer if (session.len > 0) alloc.free(session);
            const r = notify_feishu.registerPoll(alloc, ctx.cfg.engine.io, session) catch {
                respondError(&req, alloc, .internal_server_error, "轮询失败");
                return;
            };
            if (std.mem.eql(u8, r.state, "success")) {
                applyRegisteredApp(hub, alloc, r) catch {
                    respondError(&req, alloc, .internal_server_error, "凭证已取得但保存配置失败");
                    return;
                };
            }
            var masked = r;
            masked.app_secret = "";
            const out = dtoJson(alloc, masked) catch {
                respondError(&req, alloc, .internal_server_error, "响应生成失败");
                return;
            };
            defer alloc.free(out);
            jsonResponse(&req, .ok, out);
        } else if (method == .POST and std.mem.eql(u8, path, api.notify_register_cancel_route)) {
            const body = readRequestBody(&req, alloc) catch "";
            defer if (body.len > 0) alloc.free(body);
            const session = extractStringField(alloc, body, "session") catch alloc.dupe(u8, "") catch "";
            defer if (session.len > 0) alloc.free(session);
            notify_feishu.registerCancel(ctx.cfg.engine.io, session);
            jsonResponse(&req, .ok, "{\"ok\":true}\n");
        } else if (std.mem.eql(u8, path, api.notify_config_route) or
            std.mem.eql(u8, path, api.notify_status_route) or
            std.mem.eql(u8, path, api.notify_test_route) or
            std.mem.eql(u8, path, api.notify_register_begin_route) or
            std.mem.eql(u8, path, api.notify_register_poll_route) or
            std.mem.eql(u8, path, api.notify_register_cancel_route))
        {
            jsonResponse(&req, .method_not_allowed, errorBody(alloc, "method not allowed"));
        } else {
            jsonResponse(&req, .not_found, errorBody(alloc, "not found"));
        }
    } else if (std.mem.eql(u8, path, api.version_route) or
        std.mem.eql(u8, path, api.status_route) or
        std.mem.eql(u8, path, api.devices_route) or
        std.mem.eql(u8, path, api.tasks_route) or
        std.mem.eql(u8, path, api.screenshot_route) or
        std.mem.eql(u8, path, api.events_route) or
        std.mem.eql(u8, path, api.connect_route) or
        std.mem.eql(u8, path, api.task_start_route) or
        std.mem.eql(u8, path, api.task_stop_route) or
        std.mem.eql(u8, path, api.reload_route))
    {
        jsonResponse(&req, .method_not_allowed, errorBody(alloc, "method not allowed"));
    } else {
        jsonResponse(&req, .not_found, errorBody(alloc, "not found"));
    }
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
