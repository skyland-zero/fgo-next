//! 飞书通知渠道（App / Webhook 两种模式）。
//!
//! 出站：App 模式走 tenant_access_token + im/v1/messages；Webhook 模式走群自定义机器人
//!      （可选 HMAC-SHA256 签名）。
//! 扫码创建：飞书公开「一键创建应用」= OAuth2 Device Authorization Grant (RFC 8628)，
//!      POST accounts.feishu.cn/oauth/v1/app/registration 的 begin/poll 两步。
//! 入站长连接：见 feishu_ws.zig（由本模块在 App + realtime 时启动）。
//!
//! 本模块只实现 ChannelVTable，不知道 Hub 的路由细节；新增其它渠道照此办理。

const std = @import("std");
const api = @import("../protocol/api.zig");
const notify = @import("notify.zig");
const env_mod = @import("../env.zig");

const FeishuChannel = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    ctx: *anyopaque,
    cfg_raw: []u8,
    /// 配置只解析一次并长期持有，避免返回指向临时解析缓冲的字符串切片。
    cfg: ?std.json.Parsed(api.NotifyConfig) = null,
    token: []u8 = &.{},
    token_expire_ms: i64 = 0,
    mutex: std.Io.Mutex = .init,
    /// 复用 HTTPS 连接池（与 self.mutex 独立，避免网络往返阻塞 statusJson/setError）。
    http_mutex: std.Io.Mutex = .init,
    http_client: ?std.http.Client = null,
    last_progress_ms: std.atomic.Value(i64) = .init(0),
    last_error: []u8 = &.{},
    ws_running: std.atomic.Value(bool) = .init(false),
    log_initialized: bool = false,
    log_cursor: u64 = 0,
    last_log_push_ms: i64 = 0,
    /// 当前任务执行批次对应的实时卡片（每个任务 run 一张；App 模式原地 PATCH 刷新）。
    card_run_id: u64 = 0,
    card_message_id: []u8 = &.{},
    card_task_name: []u8 = &.{},
    card_lines: std.ArrayList([]u8) = .empty,
    card_dirty: bool = false,

    fn first(self: *FeishuChannel, alloc: std.mem.Allocator) api.NotifyChannelConfig {
        _ = alloc;
        const cfg = self.cfg orelse return .{};
        if (cfg.value.channels.len == 0) return .{};
        return cfg.value.channels[0];
    }

    fn setError(self: *FeishuChannel, msg: []const u8) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.last_error.len > 0) self.allocator.free(self.last_error);
        self.last_error = self.allocator.dupe(u8, msg) catch &.{};
    }

    fn accepts(ptr: *anyopaque, msg: *const notify.Message) bool {
        const self: *FeishuChannel = @ptrCast(@alignCast(ptr));
        if (std.mem.eql(u8, msg.kind, "test")) return true;
        const c = self.first(std.heap.smp_allocator);
        var matched = false;
        for (c.notify_events) |e| {
            if (std.mem.eql(u8, e, msg.kind)) {
                matched = true;
                break;
            }
        }
        if (!matched) return false;
        if (std.mem.eql(u8, msg.kind, "progress")) {
            const now_ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .awake).toNanoseconds(), 1_000_000));
            const prev = self.last_progress_ms.load(.monotonic);
            const cooldown_ms = @max(@as(i64, 1), c.progress_cooldown_s) * 1000;
            if (prev > 0 and now_ms - prev < cooldown_ms) return false;
            self.last_progress_ms.store(now_ms, .monotonic);
        }
        return true;
    }

    fn send(ptr: *anyopaque, msg: *const notify.Message) anyerror!void {
        const self: *FeishuChannel = @ptrCast(@alignCast(ptr));
        // 渠道级失败原因写进 statusJson，UI 能按渠道看到 last_error。
        errdefer self.setError("渠道发送失败");
        const alloc = self.allocator;
        const c = self.first(alloc);
        if (!c.enabled) return;
        const label = if (msg.label.len > 0) msg.label else msg.kind;
        const text = std.fmt.allocPrint(alloc, "[{s}] {s}\n{s}", .{
            label,
            msg.title,
            msg.text,
        }) catch return error.OutOfMemory;
        defer alloc.free(text);
        if (std.mem.eql(u8, c.mode, "webhook")) {
            try sendWebhook(self, c, text);
        } else {
            try sendApp(self, c, text);
        }
        self.setError("");
    }

    fn clearCardLines(self: *FeishuChannel) void {
        for (self.card_lines.items) |l| self.allocator.free(l);
        self.card_lines.clearRetainingCapacity();
    }

    fn resetCard(self: *FeishuChannel) void {
        self.clearCardLines();
        if (self.card_message_id.len > 0) self.allocator.free(self.card_message_id);
        self.card_message_id = &.{};
        if (self.card_task_name.len > 0) self.allocator.free(self.card_task_name);
        self.card_task_name = &.{};
        self.card_run_id = 0;
        self.card_dirty = false;
    }

    fn startCardRun(self: *FeishuChannel, run_id: u64, task_name: []const u8) void {
        self.resetCard();
        self.card_run_id = run_id;
        const name = if (task_name.len > 0) task_name else "任务日志";
        self.card_task_name = self.allocator.dupe(u8, name) catch &.{};
    }

    fn appendCardEntry(self: *FeishuChannel, e: *const notify.LogEntry, max_n: usize) void {
        var raw_buf: [512]u8 = undefined;
        var raw_fallback: ?std.Io.Writer.Allocating = null;
        defer if (raw_fallback) |*rf| rf.deinit();
        const raw_bytes: []const u8 = blk: {
            const printed = if (e.level.len > 0 and !std.mem.eql(u8, e.level, "info"))
                std.fmt.bufPrint(&raw_buf, "{s} [{s}] {s}", .{ shortTime(e.time), e.level, e.message })
            else
                std.fmt.bufPrint(&raw_buf, "{s} {s}", .{ shortTime(e.time), e.message });
            if (printed) |p| break :blk p else |_| {
                var rf = std.Io.Writer.Allocating.init(self.allocator);
                if (e.level.len > 0 and !std.mem.eql(u8, e.level, "info")) {
                    rf.writer.print("{s} [{s}] {s}", .{ shortTime(e.time), e.level, e.message }) catch {
                        rf.deinit();
                        return;
                    };
                } else {
                    rf.writer.print("{s} {s}", .{ shortTime(e.time), e.message }) catch {
                        rf.deinit();
                        return;
                    };
                }
                raw_fallback = rf;
                break :blk raw_fallback.?.writer.buffered();
            }
        };
        var line_buf: [256]u8 = undefined;
        var fw = std.Io.Writer.fixed(&line_buf);
        appendTruncated(&fw, raw_bytes, 220) catch return;
        const owned = self.allocator.dupe(u8, fw.buffered()) catch return;
        while (self.card_lines.items.len >= max_n) {
            const old = self.card_lines.orderedRemove(0);
            self.allocator.free(old);
        }
        self.card_lines.append(self.allocator, owned) catch {
            self.allocator.free(owned);
            return;
        };
        self.card_dirty = true;
    }

    fn failLogPush(self: *FeishuChannel, what: []const u8, err: anyerror) void {
        var buf: [160]u8 = undefined;
        const m = std.fmt.bufPrint(&buf, "{s}: {s}", .{ what, @errorName(err) }) catch what;
        self.setError(m);
    }

    /// 刷新当前任务的同一张卡片：App 模式首次 POST 后记住 message_id，此后 PATCH 原地更新；
    /// Webhook 自定义机器人不支持更新已发消息，只能退化为重新发送卡片。
    fn flushCard(self: *FeishuChannel, c: api.NotifyChannelConfig) void {
        if (self.card_run_id == 0 or !self.card_dirty or self.card_lines.items.len == 0) return;
        const card = buildLogCard(self.allocator, self.card_task_name, self.card_lines.items) catch |err| {
            self.failLogPush("日志卡片构建失败", err);
            return;
        };
        defer self.allocator.free(card);
        if (std.mem.eql(u8, c.mode, "webhook")) {
            sendWebhookInteractive(self, c, card) catch |err| {
                self.failLogPush("日志推送失败", err);
                return;
            };
        } else if (self.card_message_id.len > 0) {
            sendAppCardUpdate(self, c, self.card_message_id, card) catch |err| {
                self.failLogPush("日志卡片刷新失败", err);
                return;
            };
        } else {
            const mid = sendAppCardCreate(self, c, card) catch |err| {
                self.failLogPush("日志卡片发送失败", err);
                return;
            };
            if (self.card_message_id.len > 0) self.allocator.free(self.card_message_id);
            self.card_message_id = mid;
        }
        self.card_dirty = false;
        self.setError("");
    }

    /// Hub 定时回调：按配置间隔拉取新 UI 日志；同一任务持续刷新同一张卡片，任务切换才新建卡片。
    fn tick(ptr: *anyopaque, hub: *notify.Hub, now_ms: i64) void {
        const self: *FeishuChannel = @ptrCast(@alignCast(ptr));
        const c = self.first(std.heap.smp_allocator);
        if (!c.enabled) return;
        if (c.log_push_interval_s <= 0) return;
        const hooks = hub.log_hooks orelse return;
        if (!self.log_initialized) {
            self.log_cursor = hooks.last_id(hooks.ptr);
            self.last_log_push_ms = now_ms;
            self.log_initialized = true;
            return;
        }
        const interval_s: i64 = @min(@max(c.log_push_interval_s, 1), 3600);
        if (now_ms - self.last_log_push_ms < interval_s * 1000) return;
        self.last_log_push_ms = now_ms;
        const max_n: usize = @intCast(@min(@max(c.log_push_max, 1), 50));
        var next_cursor: u64 = self.log_cursor;
        const entries = hooks.fetch_after(hooks.ptr, self.allocator, self.log_cursor, max_n, &next_cursor) catch |err| {
            self.failLogPush("日志推送读取失败", err);
            return;
        };
        defer notify.freeLogEntries(self.allocator, entries);
        // 先推进游标：后续即使卡片刷新失败也只重试卡片内容，不重复追加同一批日志。
        self.log_cursor = next_cursor;

        var i: usize = 0;
        while (i < entries.len) {
            const rid = entries[i].run_id;
            var j = i;
            while (j < entries.len and entries[j].run_id == rid) : (j += 1) {}
            if (rid != 0) {
                if (rid != self.card_run_id) {
                    // 任务切换：旧任务卡片先把最后一批日志刷新完，再为本次任务新建卡片。
                    if (self.card_run_id != 0 and self.card_dirty) self.flushCard(c);
                    self.startCardRun(rid, entries[i].task_name);
                }
                for (entries[i..j]) |*e| self.appendCardEntry(e, max_n);
            }
            i = j;
        }
        if (self.card_run_id != 0 and self.card_dirty) self.flushCard(c);
    }

    fn statusJson(ptr: *anyopaque, alloc: std.mem.Allocator) anyerror![]u8 {
        const self: *FeishuChannel = @ptrCast(@alignCast(ptr));
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const st: []const u8 = if (self.ws_running.load(.acquire)) "connected" else if (self.last_error.len > 0) "retrying" else "idle";
        var aw = std.Io.Writer.Allocating.init(alloc);
        errdefer aw.deinit();
        const w = &aw.writer;
        try w.writeAll("{\"status\":\"");
        try w.writeAll(st);
        try w.writeAll("\",\"last_error\":\"");
        try api.writeJsonStringContent(w, self.last_error);
        try w.writeAll("\"}");
        return aw.toOwnedSlice();
    }

    fn deinit(ptr: *anyopaque) void {
        const self: *FeishuChannel = @ptrCast(@alignCast(ptr));
        const alloc = self.allocator;
        // 先停长连接再释放配置（WS 线程可能仍在使用 channel）。
        stopRealtime(self);
        self.resetCard();
        self.card_lines.deinit(alloc);
        if (self.cfg) |*p| p.deinit();
        if (self.cfg_raw.len > 0) alloc.free(self.cfg_raw);
        if (self.token.len > 0) alloc.free(self.token);
        if (self.last_error.len > 0) alloc.free(self.last_error);
        if (self.http_client) |*hc| hc.deinit();
        alloc.destroy(self);
    }
};

const channel_vt = notify.ChannelVTable{
    .id = "feishu",
    .kind = "feishu",
    .acceptsFn = FeishuChannel.accepts,
    .sendFn = FeishuChannel.send,
    .tickFn = FeishuChannel.tick,
    .statusFn = FeishuChannel.statusJson,
    .deinitFn = FeishuChannel.deinit,
};

// ---------------------------------------------------------------- HTTP 工具

fn hostFor(domain: []const u8) []const u8 {
    return if (std.mem.eql(u8, domain, "lark")) "https://open.larksuite.com" else "https://open.feishu.cn";
}

fn accountHost() []const u8 {
    return "https://accounts.feishu.cn";
}

pub const HttpResult = struct { status: std.http.Status, body: []u8 };

pub fn postFormRaw(alloc: std.mem.Allocator, io: std.Io, url: []const u8, body: []const u8, headers: []const std.http.Header) !HttpResult {
    var client: std.http.Client = .{ .allocator = alloc, .io = io };
    defer client.deinit();
    var aw = std.Io.Writer.Allocating.init(alloc);
    errdefer aw.deinit();
    const res = try client.fetch(.{
        .location = .{ .url = url },
        .method = .POST,
        .payload = body,
        .extra_headers = headers,
        .response_writer = &aw.writer,
    });
    return .{ .status = res.status, .body = try aw.toOwnedSlice() };
}

pub fn postForm(alloc: std.mem.Allocator, io: std.Io, url: []const u8, body: []const u8, headers: []const std.http.Header) ![]u8 {
    const res = try postFormRaw(alloc, io, url, body, headers);
    if (res.status != .ok and res.status != .created) {
        const snippet = res.body[0..@min(res.body.len, 400)];
        std.debug.print("[notify] HTTP {s} {s}: {s}\n", .{ @tagName(res.status), url, snippet });
        alloc.free(res.body);
        return error.HttpFailed;
    }
    return res.body;
}
pub fn postJson(alloc: std.mem.Allocator, io: std.Io, url: []const u8, body: []const u8, headers: []const std.http.Header) ![]u8 {
    var all = std.ArrayList(std.http.Header).empty;
    defer all.deinit(alloc);
    try all.append(alloc, .{ .name = "content-type", .value = "application/json; charset=utf-8" });
    for (headers) |h| try all.append(alloc, h);
    return postForm(alloc, io, url, body, all.items);
}

pub fn patchJson(alloc: std.mem.Allocator, io: std.Io, url: []const u8, body: []const u8, headers: []const std.http.Header) ![]u8 {
    var all = std.ArrayList(std.http.Header).empty;
    defer all.deinit(alloc);
    try all.append(alloc, .{ .name = "content-type", .value = "application/json; charset=utf-8" });
    for (headers) |h| try all.append(alloc, h);
    var client: std.http.Client = .{ .allocator = alloc, .io = io };
    defer client.deinit();
    var aw = std.Io.Writer.Allocating.init(alloc);
    errdefer aw.deinit();
    const res = try client.fetch(.{
        .location = .{ .url = url },
        .method = .PATCH,
        .payload = body,
        .extra_headers = all.items,
        .response_writer = &aw.writer,
    });
    const resp_body = try aw.toOwnedSlice();
    if (res.status != .ok and res.status != .created) {
        const snippet = resp_body[0..@min(resp_body.len, 400)];
        std.debug.print("[notify] HTTP {s} PATCH {s}: {s}\n", .{ @tagName(res.status), url, snippet });
        alloc.free(resp_body);
        return error.HttpFailed;
    }
    return resp_body;
}

fn jsonTokenAndExpire(alloc: std.mem.Allocator, text: []const u8) !struct { tok: []u8, expire: i64 } {
    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, text, .{});
    defer parsed.deinit();
    if (parsed.value != .object) return error.BadResponse;
    const tv = parsed.value.object.get("tenant_access_token") orelse return error.BadResponse;
    if (tv != .string) return error.BadResponse;
    const tok = try alloc.dupe(u8, tv.string);
    const expire: i64 = if (parsed.value.object.get("expire")) |ev| switch (ev) {
        .integer => |i| i,
        .float => |f| @intFromFloat(f),
        else => 0,
    } else 0;
    return .{ .tok = tok, .expire = expire };
}

fn jsonField(alloc: std.mem.Allocator, text: []const u8, field: []const u8) ![]u8 {
    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, text, .{});
    defer parsed.deinit();
    if (parsed.value != .object) return error.BadResponse;
    const v = parsed.value.object.get(field) orelse return error.BadResponse;
    if (v != .string) return error.BadResponse;
    return alloc.dupe(u8, v.string);
}

fn jsonInt(text: []const u8, field: []const u8) i64 {
    var parsed = std.json.parseFromSlice(std.json.Value, std.heap.smp_allocator, text, .{}) catch return 0;
    defer parsed.deinit();
    if (parsed.value != .object) return 0;
    const v = parsed.value.object.get(field) orelse return 0;
    return switch (v) {
        .integer => |i| i,
        .float => |f| @intFromFloat(f),
        else => 0,
    };
}

fn nowMs(io: std.Io) i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).toNanoseconds(), 1_000_000));
}

fn tsNowMs(io: std.Io) i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).toNanoseconds(), 1_000_000));
}

// ---------------------------------------------------------------- 出站

fn chRequest(self: *FeishuChannel, method: std.http.Method, url: []const u8, body: []const u8, headers: []const std.http.Header) ![]u8 {
    var stack_headers: [8]std.http.Header = undefined;
    var heap_headers: std.ArrayList(std.http.Header) = .empty;
    defer heap_headers.deinit(self.allocator);
    const extra_headers: []const std.http.Header = if (headers.len + 1 <= stack_headers.len) blk: {
        stack_headers[0] = .{ .name = "content-type", .value = "application/json; charset=utf-8" };
        for (headers, 0..) |h, i| stack_headers[i + 1] = h;
        break :blk stack_headers[0 .. headers.len + 1];
    } else blk: {
        try heap_headers.append(self.allocator, .{ .name = "content-type", .value = "application/json; charset=utf-8" });
        for (headers) |h| try heap_headers.append(self.allocator, h);
        break :blk heap_headers.items;
    };

    self.http_mutex.lockUncancelable(self.io);
    defer self.http_mutex.unlock(self.io);
    if (self.http_client == null) {
        self.http_client = .{ .allocator = self.allocator, .io = self.io };
    }
    var aw = std.Io.Writer.Allocating.init(self.allocator);
    errdefer aw.deinit();
    const res = self.http_client.?.fetch(.{
        .location = .{ .url = url },
        .method = method,
        .payload = body,
        .extra_headers = extra_headers,
        .response_writer = &aw.writer,
    }) catch |err| {
        // 连接异常时重置复用客户端，避免下次继续命中坏连接。
        self.http_client.?.deinit();
        self.http_client = null;
        return err;
    };
    const resp_body = try aw.toOwnedSlice();
    if (res.status != .ok and res.status != .created) {
        const snippet = resp_body[0..@min(resp_body.len, 400)];
        std.debug.print("[notify] HTTP {s} {s} {s}: {s}\n", .{ @tagName(res.status), @tagName(method), url, snippet });
        self.allocator.free(resp_body);
        return error.HttpFailed;
    }
    return resp_body;
}

/// 返回拥有独立内存的 tenant_access_token（调用方 free）；网络请求在 self.mutex 外执行。
fn tenantToken(self: *FeishuChannel, c: api.NotifyChannelConfig) ![]u8 {
    const now0 = nowMs(self.io);
    {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.token.len > 0 and now0 < self.token_expire_ms) return self.allocator.dupe(u8, self.token);
    }
    const body = try std.fmt.allocPrint(self.allocator, "{{\"app_id\":\"{s}\",\"app_secret\":\"{s}\"}}", .{ c.app_id, c.app_secret });
    defer self.allocator.free(body);
    const url = std.fmt.allocPrint(self.allocator, "{s}/open-apis/auth/v3/tenant_access_token/internal", .{hostFor(c.domain)}) catch return error.OutOfMemory;
    defer self.allocator.free(url);
    const raw = try chRequest(self, .POST, url, body, &.{});
    defer self.allocator.free(raw);
    const parsed_tok = try jsonTokenAndExpire(self.allocator, raw);
    const tok = parsed_tok.tok;
    errdefer self.allocator.free(tok);
    const expire = parsed_tok.expire;
    const ret = try self.allocator.dupe(u8, tok);

    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    if (self.token.len > 0) self.allocator.free(self.token);
    self.token = tok;
    self.token_expire_ms = nowMs(self.io) + @max(@as(i64, 60), expire - 300) * 1000;
    return ret;
}

/// 供长连接 bootstrap 使用：取一份新的 tenant_access_token（调用方 free）。
pub fn fetchTenantToken(alloc: std.mem.Allocator, io: std.Io, c: api.NotifyChannelConfig) ![]u8 {
    const body = try std.fmt.allocPrint(alloc, "{{\"app_id\":\"{s}\",\"app_secret\":\"{s}\"}}", .{ c.app_id, c.app_secret });
    defer alloc.free(body);
    const url = try std.fmt.allocPrint(alloc, "{s}/open-apis/auth/v3/tenant_access_token/internal", .{hostFor(c.domain)});
    defer alloc.free(url);
    const raw = try postJson(alloc, io, url, body, &.{});
    defer alloc.free(raw);
    return jsonField(alloc, raw, "tenant_access_token");
}

/// 命令回复：临时替换接收者后走 App 模式发送。
pub fn sendTextTo(ch_ptr: *anyopaque, alloc: std.mem.Allocator, chat_id: []const u8, text: []const u8) !void {
    const self: *FeishuChannel = @ptrCast(@alignCast(ch_ptr));
    var c = self.first(alloc);
    c.receive_id_type = "chat_id";
    c.receive_id = chat_id;
    try sendApp(self, c, text);
}

fn sendApp(self: *FeishuChannel, c: api.NotifyChannelConfig, text: []const u8) !void {
    var content_buf = std.Io.Writer.Allocating.init(self.allocator);
    defer content_buf.deinit();
    try content_buf.writer.writeAll("{\"text\":\"");
    try api.writeJsonStringContent(&content_buf.writer, text);
    try content_buf.writer.writeAll("\"}");
    try sendAppRaw(self, c, "text", content_buf.writer.buffered());
}

fn sendAppRaw(self: *FeishuChannel, c: api.NotifyChannelConfig, msg_type: []const u8, content_json: []const u8) !void {
    if (c.app_id.len == 0 or c.app_secret.len == 0) return error.NotConfigured;
    const token = try tenantToken(self, c);
    defer self.allocator.free(token);
    var body = std.Io.Writer.Allocating.init(self.allocator);
    defer body.deinit();
    const w = &body.writer;
    try w.writeAll("{\"receive_id\":\"");
    try api.writeJsonStringContent(w, c.receive_id);
    try w.writeAll("\",\"msg_type\":\"");
    try api.writeJsonStringContent(w, msg_type);
    try w.writeAll("\",\"content\":\"");
    try api.writeJsonStringContent(w, content_json);
    try w.writeAll("\"}");

    var auth_buf: [1024]u8 = undefined;
    const auth = std.fmt.bufPrint(&auth_buf, "Bearer {s}", .{token}) catch return error.OutOfMemory;
    const headers = [_]std.http.Header{.{ .name = "authorization", .value = auth }};
    const url = try std.fmt.allocPrint(self.allocator, "{s}/open-apis/im/v1/messages?receive_id_type={s}", .{ hostFor(c.domain), c.receive_id_type });
    defer self.allocator.free(url);
    const raw = try chRequest(self, .POST, url, body.writer.buffered(), &headers);
    defer self.allocator.free(raw);
    if (jsonInt(raw, "code") != 0) return error.ApiRejected;
}

fn extractMessageId(alloc: std.mem.Allocator, raw: []const u8) ![]u8 {
    var parsed = std.json.parseFromSlice(std.json.Value, alloc, raw, .{}) catch return error.BadResponse;
    defer parsed.deinit();
    if (parsed.value != .object) return error.BadResponse;
    const data = parsed.value.object.get("data") orelse return error.BadResponse;
    if (data != .object) return error.BadResponse;
    const mid = data.object.get("message_id") orelse return error.BadResponse;
    if (mid != .string) return error.BadResponse;
    return alloc.dupe(u8, mid.string);
}

fn sendAppCardCreate(self: *FeishuChannel, c: api.NotifyChannelConfig, card_json: []const u8) ![]u8 {
    if (c.app_id.len == 0 or c.app_secret.len == 0) return error.NotConfigured;
    const token = try tenantToken(self, c);
    defer self.allocator.free(token);
    var body = std.Io.Writer.Allocating.init(self.allocator);
    defer body.deinit();
    const w = &body.writer;
    try w.writeAll("{\"receive_id\":\"");
    try api.writeJsonStringContent(w, c.receive_id);
    try w.writeAll("\",\"msg_type\":\"interactive\",\"content\":\"");
    try api.writeJsonStringContent(w, card_json);
    try w.writeAll("\"}");
    var auth_buf: [1024]u8 = undefined;
    const auth = std.fmt.bufPrint(&auth_buf, "Bearer {s}", .{token}) catch return error.OutOfMemory;
    const headers = [_]std.http.Header{.{ .name = "authorization", .value = auth }};
    const url = try std.fmt.allocPrint(self.allocator, "{s}/open-apis/im/v1/messages?receive_id_type={s}", .{ hostFor(c.domain), c.receive_id_type });
    defer self.allocator.free(url);
    const raw = try chRequest(self, .POST, url, body.writer.buffered(), &headers);
    defer self.allocator.free(raw);
    if (jsonInt(raw, "code") != 0) return error.ApiRejected;
    return extractMessageId(self.allocator, raw);
}

fn sendAppCardUpdate(self: *FeishuChannel, c: api.NotifyChannelConfig, message_id: []const u8, card_json: []const u8) !void {
    if (c.app_id.len == 0 or c.app_secret.len == 0) return error.NotConfigured;
    const token = try tenantToken(self, c);
    defer self.allocator.free(token);
    var body = std.Io.Writer.Allocating.init(self.allocator);
    defer body.deinit();
    try body.writer.writeAll("{\"content\":\"");
    try api.writeJsonStringContent(&body.writer, card_json);
    try body.writer.writeAll("\"}");
    var auth_buf: [1024]u8 = undefined;
    const auth = std.fmt.bufPrint(&auth_buf, "Bearer {s}", .{token}) catch return error.OutOfMemory;
    const headers = [_]std.http.Header{.{ .name = "authorization", .value = auth }};
    const url = try std.fmt.allocPrint(self.allocator, "{s}/open-apis/im/v1/messages/{s}", .{ hostFor(c.domain), message_id });
    defer self.allocator.free(url);
    const raw = try chRequest(self, .PATCH, url, body.writer.buffered(), &headers);
    defer self.allocator.free(raw);
    if (jsonInt(raw, "code") != 0) return error.ApiRejected;
}

/// 计算飞书自定义机器人 Webhook 签名：key = "{timestamp}\n{secret}"，msg = ""，HMAC-SHA256 后 Base64。
pub fn computeWebhookSign(out: *[44]u8, timestamp_s: i64, secret: []const u8) ![]const u8 {
    var key_buf: [512]u8 = undefined;
    const sign_src = std.fmt.bufPrint(&key_buf, "{d}\n{s}", .{ timestamp_s, secret }) catch return error.SecretTooLong;
    var digest: [32]u8 = undefined;
    std.crypto.auth.hmac.sha2.HmacSha256.create(&digest, "", sign_src);
    return std.base64.standard.Encoder.encode(out, &digest);
}

fn appendWebhookSign(self: *FeishuChannel, c: api.NotifyChannelConfig, w: *std.Io.Writer) !void {
    if (c.webhook_secret.len == 0) return;
    const ts_val = std.Io.Timestamp.now(self.io, .real).toSeconds();
    var ts_buf: [32]u8 = undefined;
    const ts = std.fmt.bufPrint(&ts_buf, "{d}", .{ts_val}) catch return error.OutOfMemory;
    var sign_buf: [44]u8 = undefined;
    const sign = computeWebhookSign(&sign_buf, ts_val, c.webhook_secret) catch blk: {
        // 超长 secret 回退堆分配，保持语义一致。
        const sign_src = std.fmt.allocPrint(self.allocator, "{d}\n{s}", .{ ts_val, c.webhook_secret }) catch return error.OutOfMemory;
        defer self.allocator.free(sign_src);
        var digest: [32]u8 = undefined;
        std.crypto.auth.hmac.sha2.HmacSha256.create(&digest, "", sign_src);
        break :blk std.base64.standard.Encoder.encode(&sign_buf, &digest);
    };
    try w.writeAll(",\"timestamp\":\"");
    try w.writeAll(ts);
    try w.writeAll("\",\"sign\":\"");
    try w.writeAll(sign);
    try w.writeAll("\"");
}

fn sendWebhook(self: *FeishuChannel, c: api.NotifyChannelConfig, text: []const u8) !void {
    if (c.webhook_url.len == 0) return error.NotConfigured;
    var body = std.Io.Writer.Allocating.init(self.allocator);
    defer body.deinit();
    const w = &body.writer;
    try w.writeAll("{\"msg_type\":\"text\",\"content\":{\"text\":\"");
    try api.writeJsonStringContent(w, text);
    try w.writeAll("\"}");
    try appendWebhookSign(self, c, w);
    try w.writeAll("}");
    const raw = try chRequest(self, .POST, c.webhook_url, body.writer.buffered(), &.{});
    defer self.allocator.free(raw);
}

fn sendWebhookInteractive(self: *FeishuChannel, c: api.NotifyChannelConfig, card_json: []const u8) !void {
    if (c.webhook_url.len == 0) return error.NotConfigured;
    var body = std.Io.Writer.Allocating.init(self.allocator);
    defer body.deinit();
    const w = &body.writer;
    try w.writeAll("{\"msg_type\":\"interactive\",\"card\":");
    try w.writeAll(card_json);
    try appendWebhookSign(self, c, w);
    try w.writeAll("}");
    const raw = try chRequest(self, .POST, c.webhook_url, body.writer.buffered(), &.{});
    defer self.allocator.free(raw);
}

// ---------------------------------------------------------------- 日志消息卡片

fn shortTime(time: []const u8) []const u8 {
    if (time.len >= 19 and time[10] == 'T') return time[11..19];
    return time;
}

fn appendTruncated(writer: *std.Io.Writer, text: []const u8, max_bytes: usize) !void {
    if (text.len <= max_bytes) {
        try writer.writeAll(text);
        return;
    }
    var cut = max_bytes;
    while (cut > 0 and (text[cut] & 0xC0) == 0x80) cut -= 1;
    try writer.writeAll(text[0..cut]);
    try writer.writeAll("…");
}

fn buildLogCard(alloc: std.mem.Allocator, task_name: []const u8, lines: []const []u8) ![]u8 {
    // 超出卡片大小预算时丢弃较旧的行，始终保留最新日志。
    const max_content_bytes: usize = 12000;
    var start_idx = lines.len;
    var total: usize = 0;
    while (start_idx > 0) {
        const l = lines[start_idx - 1];
        const need = l.len + (if (total > 0) @as(usize, 1) else 0);
        if (total + need > max_content_bytes and start_idx < lines.len) break;
        total += need;
        start_idx -= 1;
    }
    const shown = lines[start_idx..];

    var content = std.Io.Writer.Allocating.init(alloc);
    defer content.deinit();
    for (shown, 0..) |l, i| {
        if (i > 0) try content.writer.writeByte('\n');
        try content.writer.writeAll(l);
    }

    var title = std.Io.Writer.Allocating.init(alloc);
    defer title.deinit();
    try title.writer.writeAll("automation · ");
    try title.writer.writeAll(if (task_name.len > 0) task_name else "任务日志");

    var card = std.Io.Writer.Allocating.init(alloc);
    errdefer card.deinit();
    const w = &card.writer;
    // update_multi=true 是 Feishu 更新已发送卡片（PATCH）的硬性要求。
    try w.writeAll("{\"config\":{\"wide_screen_mode\":true,\"update_multi\":true},\"header\":{\"title\":{\"tag\":\"plain_text\",\"content\":\"");
    try api.writeJsonStringContent(w, title.writer.buffered());
    try w.writeAll("\"},\"template\":\"blue\"},\"elements\":[{\"tag\":\"div\",\"text\":{\"tag\":\"plain_text\",\"content\":\"");
    try api.writeJsonStringContent(w, content.writer.buffered());
    try w.writeAll("\"}},{\"tag\":\"note\",\"elements\":[{\"tag\":\"plain_text\",\"content\":\"实时日志 · 同任务卡片原地刷新 · 仅保留最新若干条\"}]}]}");
    return card.toOwnedSlice();
}

// ---------------------------------------------------------------- 扫码创建（设备码流程）

const Pending = struct {
    session: []u8,
    device_code: []u8,
    user_code: []u8,
    url: []u8,
    expires_ms: i64,
    interval_ms: i64,
    poll_host: []u8,
};

var pending_mutex: std.Io.Mutex = .init;
var pending: ?Pending = null;

fn urlEncode(alloc: std.mem.Allocator, s: []const u8) ![]u8 {
    var aw = std.Io.Writer.Allocating.init(alloc);
    errdefer aw.deinit();
    for (s) |ch| {
        switch (ch) {
            'A'...'Z', 'a'...'z', '0'...'9', '-', '_', '.', '~' => try aw.writer.writeByte(ch),
            else => try aw.writer.print("%{x:0>2}", .{ch}),
        }
    }
    return aw.toOwnedSlice();
}

const pending_alloc = std.heap.smp_allocator;

fn freePendingLocked() void {
    if (pending) |*p| {
        pending_alloc.free(p.session);
        pending_alloc.free(p.device_code);
        pending_alloc.free(p.user_code);
        pending_alloc.free(p.url);
        pending_alloc.free(p.poll_host);
        pending = null;
    }
}

pub fn freeRegisterBegin(alloc: std.mem.Allocator, r: api.NotifyRegisterBegin) void {
    if (r.session.len > 0) alloc.free(r.session);
    if (r.url.len > 0) alloc.free(r.url);
    if (r.user_code.len > 0) alloc.free(r.user_code);
}

pub fn freeRegisterPoll(alloc: std.mem.Allocator, r: api.NotifyRegisterPoll) void {
    if (r.app_id.len > 0) alloc.free(r.app_id);
    if (r.app_secret.len > 0) alloc.free(r.app_secret);
    if (r.open_id.len > 0) alloc.free(r.open_id);
    if (r.message.len > 0) alloc.free(r.message);
}

pub fn registerBegin(alloc: std.mem.Allocator, io: std.Io) !api.NotifyRegisterBegin {
    const form = "action=begin&archetype=PersonalAgent&auth_method=client_secret&request_user_info=open_id%20tenant_brand";
    const form_headers = [_]std.http.Header{.{ .name = "content-type", .value = "application/x-www-form-urlencoded" }};
    const reg_url = std.fmt.allocPrint(alloc, "{s}/oauth/v1/app/registration", .{accountHost()}) catch return error.OutOfMemory;
    defer alloc.free(reg_url);
    const raw = try postForm(alloc, io, reg_url, form, &form_headers);
    defer alloc.free(raw);
    const device_code = try jsonField(alloc, raw, "device_code");
    defer alloc.free(device_code);
    const user_code = try jsonField(alloc, raw, "user_code");
    defer alloc.free(user_code);
    var expires = jsonInt(raw, "expire_in");
    if (expires == 0) expires = jsonInt(raw, "expires_in");
    const interval = jsonInt(raw, "interval");
    const addons = "{\"scopes\":{\"tenant\":[\"im:message\",\"im:message:send_as_bot\",\"im:message.p2p_msg:readonly\",\"im:message.group_at_msg:readonly\"]},\"events\":{\"items\":{\"tenant\":[\"im.message.receive_v1\"]}}}";
    const enc_addons = try urlEncode(alloc, addons);
    defer alloc.free(enc_addons);
    const enc_name = try urlEncode(alloc, "automation 助手");
    defer alloc.free(enc_name);
    const url = try std.fmt.allocPrint(alloc, "https://open.feishu.cn/page/launcher?user_code={s}&from=sdk&tp=sdk&source=automation&name={s}&createOnly=true&addons={s}", .{ user_code, enc_name, enc_addons });
    defer alloc.free(url);

    const session = try std.fmt.allocPrint(alloc, "reg-{d}", .{std.Io.Timestamp.now(io, .awake).toNanoseconds()});
    defer alloc.free(session);

    // 全局 pending 统一用 pending_alloc 管理，避免跨分配器释放与部分失败泄漏。
    const p_session = try pending_alloc.dupe(u8, session);
    errdefer pending_alloc.free(p_session);
    const p_device_code = try pending_alloc.dupe(u8, device_code);
    errdefer pending_alloc.free(p_device_code);
    const p_user_code = try pending_alloc.dupe(u8, user_code);
    errdefer pending_alloc.free(p_user_code);
    const p_url = try pending_alloc.dupe(u8, url);
    errdefer pending_alloc.free(p_url);
    const p_host = try pending_alloc.dupe(u8, accountHost());
    errdefer pending_alloc.free(p_host);

    const out_session = try alloc.dupe(u8, session);
    errdefer alloc.free(out_session);
    const out_url = try alloc.dupe(u8, url);
    errdefer alloc.free(out_url);
    const out_user_code = try alloc.dupe(u8, user_code);
    errdefer alloc.free(out_user_code);

    pending_mutex.lockUncancelable(io);
    defer pending_mutex.unlock(io);
    freePendingLocked();
    pending = .{
        .session = p_session,
        .device_code = p_device_code,
        .user_code = p_user_code,
        .url = p_url,
        .expires_ms = tsNowMs(io) + @max(@as(i64, 60), expires) * 1000,
        .interval_ms = @max(@as(i64, 1), interval) * 1000,
        .poll_host = p_host,
    };
    return .{
        .session = out_session,
        .url = out_url,
        .user_code = out_user_code,
        .expires_in = expires,
        .interval_s = @max(@as(i64, 1), interval),
    };
}

pub fn registerPoll(alloc: std.mem.Allocator, io: std.Io, session: []const u8) !api.NotifyRegisterPoll {
    pending_mutex.lockUncancelable(io);
    const pend = pending orelse {
        pending_mutex.unlock(io);
        return .{ .state = "error", .message = try alloc.dupe(u8, "没有进行中的扫码注册") };
    };
    if (!std.mem.eql(u8, pend.session, session)) {
        pending_mutex.unlock(io);
        return .{ .state = "error", .message = try alloc.dupe(u8, "注册会话不匹配") };
    }
    if (tsNowMs(io) >= pend.expires_ms) {
        pending_mutex.unlock(io);
        return .{ .state = "expired", .message = try alloc.dupe(u8, "二维码已过期，请重新生成") };
    }
    const form = try std.fmt.allocPrint(alloc, "action=poll&device_code={s}", .{pend.device_code});
    const host = try alloc.dupe(u8, pend.poll_host);
    pending_mutex.unlock(io);
    defer alloc.free(form);
    defer alloc.free(host);

    const url = try std.fmt.allocPrint(alloc, "{s}/oauth/v1/app/registration", .{host});
    defer alloc.free(url);
    const form_headers = [_]std.http.Header{.{ .name = "content-type", .value = "application/x-www-form-urlencoded" }};
    // RFC8628 的 poll 在未确认时用 HTTP 400 返回 authorization_pending，
    // 因此这里必须收下非 2xx 响应体再解析 error 字段。
    const result = postFormRaw(alloc, io, url, form, &form_headers) catch |err| {
        return .{ .state = "error", .message = try alloc.dupe(u8, @errorName(err)) };
    };
    const raw = result.body;
    defer alloc.free(raw);

    var parsed = std.json.parseFromSlice(std.json.Value, alloc, raw, .{}) catch {
        return .{ .state = "error", .message = try alloc.dupe(u8, "bad response") };
    };
    defer parsed.deinit();
    if (parsed.value != .object) return .{ .state = "error", .message = try alloc.dupe(u8, "bad response") };

    var code: []const u8 = "";
    if (parsed.value.object.get("error")) |v| {
        if (v == .string) code = v.string;
    }
    if (code.len > 0) {
        var msg: []const u8 = code;
        if (parsed.value.object.get("error_description")) |d| {
            if (d == .string) msg = d.string;
        }
        const state: []const u8 = if (std.mem.eql(u8, code, "authorization_pending"))
            "pending"
        else if (std.mem.eql(u8, code, "slow_down"))
            "pending"
        else if (std.mem.eql(u8, code, "access_denied"))
            "denied"
        else if (std.mem.eql(u8, code, "expired_token"))
            "expired"
        else
            "error";
        return .{ .state = state, .message = try alloc.dupe(u8, msg) };
    }
    const app_id_v = parsed.value.object.get("client_id") orelse parsed.value.object.get("app_id") orelse return .{ .state = "error", .message = try alloc.dupe(u8, "响应缺少 client_id") };
    const app_secret_v = parsed.value.object.get("client_secret") orelse return .{ .state = "error", .message = try alloc.dupe(u8, "响应缺少 client_secret") };
    if (app_id_v != .string or app_secret_v != .string) return .{ .state = "error", .message = try alloc.dupe(u8, "凭证字段类型异常") };
    const app_id = try alloc.dupe(u8, app_id_v.string);
    errdefer alloc.free(app_id);
    const app_secret = try alloc.dupe(u8, app_secret_v.string);
    errdefer alloc.free(app_secret);
    var open_id: []u8 = &.{};
    if (parsed.value.object.get("user_info")) |ui| {
        if (ui == .object) {
            if (ui.object.get("open_id")) |oid| {
                if (oid == .string) open_id = alloc.dupe(u8, oid.string) catch &.{};
            }
        }
    }
    // 消费掉一次性注册码。
    pending_mutex.lockUncancelable(io);
    defer pending_mutex.unlock(io);
    freePendingLocked();
    return .{ .state = "success", .app_id = app_id, .app_secret = app_secret, .open_id = open_id };
}

pub fn registerCancel(io: std.Io, session: []const u8) void {
    pending_mutex.lockUncancelable(io);
    defer pending_mutex.unlock(io);
    const p = pending orelse return;
    if (!std.mem.eql(u8, p.session, session)) return;
    freePendingLocked();
}

pub fn markWsStopped(ch_ptr: *anyopaque) void {
    const self: *FeishuChannel = @ptrCast(@alignCast(ch_ptr));
    self.ws_running.store(false, .release);
}

// ---------------------------------------------------------------- 渠道构建

fn startRealtime(self: *FeishuChannel) void {
    // 由 feishu_ws.zig 实现；未启用长连接时为空操作。
    const c = self.first(self.allocator);
    if (!std.mem.eql(u8, c.mode, "app") or !c.realtime) return;
    if (c.app_id.len == 0 or c.app_secret.len == 0) return;
    if (self.ws_running.load(.acquire)) return;
    self.ws_running.store(true, .release);
    const ws_mod = @import("feishu_ws.zig");
    ws_mod.start(self.allocator, self.io, self, self.ctx) catch |err| {
        self.ws_running.store(false, .release);
        var buf: [160]u8 = undefined;
        const m = std.fmt.bufPrint(&buf, "长连接启动失败: {s}", .{@errorName(err)}) catch "长连接启动失败";
        self.setError(m);
    };
}

fn stopRealtime(self: *FeishuChannel) void {
    if (!self.ws_running.load(.acquire)) return;
    const ws_mod = @import("feishu_ws.zig");
    ws_mod.stop(self.io, self);
    self.ws_running.store(false, .release);
}

/// 注册给 Hub 的 "feishu" 渠道构造器；配置里每种 kind 对应一个构造器。
pub fn buildChannel(
    allocator: std.mem.Allocator,
    io: std.Io,
    ctx: *anyopaque,
    c: *const api.NotifyChannelConfig,
) anyerror!notify.Channel {
    const one = api.NotifyConfig{ .channels = &.{c.*} };
    const raw = try std.json.Stringify.valueAlloc(allocator, one, .{});
    defer allocator.free(raw);
    const ch = try allocator.create(FeishuChannel);
    errdefer allocator.destroy(ch);
    ch.* = .{ .allocator = allocator, .io = io, .ctx = ctx, .cfg_raw = try allocator.dupe(u8, raw) };
    ch.cfg = try std.json.parseFromSlice(api.NotifyConfig, allocator, ch.cfg_raw, .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    });
    startRealtime(ch);
    return .{ .ptr = ch, .vt = &channel_vt, .id = ch.first(allocator).id };
}

pub fn channelConfig(ch_ptr: *anyopaque, alloc: std.mem.Allocator) api.NotifyChannelConfig {
    const self: *FeishuChannel = @ptrCast(@alignCast(ch_ptr));
    return self.first(alloc);
}

pub fn channelIsApp(ch_ptr: *anyopaque, alloc: std.mem.Allocator) bool {
    const c = channelConfig(ch_ptr, alloc);
    return std.mem.eql(u8, c.mode, "app");
}

/// 向 Hub 注册飞书扫码建应用实现，使 http_server 保持渠道无关。
pub fn registrar() notify.Registrar {
    return .{
        .kind = "feishu",
        .default_id = "feishu-main",
        .default_mode = "app",
        .default_domain = "feishu",
        .beginFn = registerBegin,
        .freeBeginFn = freeRegisterBegin,
        .pollFn = registerPoll,
        .freePollFn = freeRegisterPoll,
        .cancelFn = registerCancel,
    };
}

test "computeWebhookSign 对齐飞书 HMAC-SHA256 规范" {
    var out: [44]u8 = undefined;
    const got = try computeWebhookSign(&out, 1700000000, "test-secret");
    var expected_digest: [32]u8 = undefined;
    std.crypto.auth.hmac.sha2.HmacSha256.create(&expected_digest, "", "1700000000\ntest-secret");
    var expected: [44]u8 = undefined;
    const want = std.base64.standard.Encoder.encode(&expected, &expected_digest);
    try std.testing.expectEqualStrings(want, got);

    // 与旧的错误参数顺序（msg=sign_src, key=secret）结果必须不同。
    var wrong_digest: [32]u8 = undefined;
    std.crypto.auth.hmac.sha2.HmacSha256.create(&wrong_digest, "1700000000\ntest-secret", "test-secret");
    var wrong: [44]u8 = undefined;
    const wrong_b64 = std.base64.standard.Encoder.encode(&wrong, &wrong_digest);
    try std.testing.expect(!std.mem.eql(u8, wrong_b64, got));
}
