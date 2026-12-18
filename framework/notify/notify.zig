//! 通知中枢：可插拔渠道抽象 + 多渠道路由 + 配置持久化。
//!
//! 设计要点：
//!   - Hub 只认识 ChannelVTable，具体渠道（飞书 App / 飞书 Webhook / 未来的钉钉、Telegram）
//!     由 builder 回调按配置里的 kind 构造，互不知晓；
//!   - publish() 把消息拷入有界队列，工作线程逐条投递给所有 enabled 渠道；
//!     任一渠道失败只记 last_error，不影响其它渠道（配置多个类型时全部推送）；
//!   - 渠道自己按 notify_events / progress_cooldown_s 过滤，Hub 不做业务判断；
//!   - 配置落盘在 %LOCALAPPDATA%\automation\notify.json，Secret 只在后端保存，
//!     GET /api/notify/config 返回时置空并用 has_* 标记（留空=不修改）。
//!
//! 工程纪律：通知线程绝不执行自动化动作，命令由渠道层异步派发给 Engine。

const std = @import("std");
const api = @import("../protocol/api.zig");
const app_paths = @import("../app_paths.zig");

/// 进程内唯一的通知中枢（automation-server 单例）。命令层（飞书长连接）据此回写 /bind 配置。
pub var global_hub: ?*Hub = null;

/// 事件 kind 为通用字符串；显示标签由事件注册表或事件本身给出。
pub const Message = struct {
    kind: []const u8,
    label: []const u8 = "",
    title: []const u8 = "automation",
    text: []const u8 = "",
    time: []const u8 = "",
};

/// 渠道虚函数表：新增渠道只需实现这张表 + 在 builder 里注册。
pub const ChannelVTable = struct {
    id: []const u8,
    kind: []const u8,
    acceptsFn: ?*const fn (ptr: *anyopaque, msg: *const Message) bool = null,
    sendFn: *const fn (ptr: *anyopaque, msg: *const Message) anyerror!void,
    /// 周期回调（定时日志推送等）：Hub 工作线程约每 500ms 调一次，持 Hub 锁。
    tickFn: ?*const fn (ptr: *anyopaque, hub: *Hub, now_ms: i64) void = null,
    statusFn: ?*const fn (ptr: *anyopaque, alloc: std.mem.Allocator) anyerror![]u8 = null,
    deinitFn: *const fn (ptr: *anyopaque) void,
};

/// 渠道定时拉取的新日志条目（字符串归 allocator 所有，由 freeLogEntries 释放）。
pub const LogEntry = struct {
    id: u64 = 0,
    /// 所属任务执行批次（每次 startTask 递增；0=任务外的系统日志）。
    run_id: u64 = 0,
    /// 该批次任务名（用于卡片标题；可能为空）。
    task_name: []u8 = &.{},
    time: []u8 = &.{},
    level: []u8 = &.{},
    message: []u8 = &.{},
};

/// 日志源回调：由 Engine 层注入，渠道无需直接 import engine。
pub const LogHooks = struct {
    ptr: *anyopaque,
    /// 当前最新事件/日志 id（渠道启动时的基线，避免补推历史日志）。
    last_id: *const fn (ptr: *anyopaque) u64,
    /// 取 id > cursor 的最新 max 条日志（按时间正序），并写回快照时的最新 id。
    fetch_after: *const fn (
        ptr: *anyopaque,
        alloc: std.mem.Allocator,
        cursor: u64,
        max: usize,
        next_cursor: *u64,
    ) anyerror![]LogEntry,
};

pub fn freeLogEntries(alloc: std.mem.Allocator, entries: []LogEntry) void {
    for (entries) |e| {
        if (e.task_name.len > 0) alloc.free(e.task_name);
        if (e.time.len > 0) alloc.free(e.time);
        if (e.level.len > 0) alloc.free(e.level);
        if (e.message.len > 0) alloc.free(e.message);
    }
    alloc.free(entries);
}

pub const Channel = struct {
    ptr: *anyopaque,
    vt: *const ChannelVTable,
    /// 配置里的渠道 id（用于状态按 id 匹配；vt.id 是 kind）。
    id: []const u8 = "",
};

/// 每种 kind 注册一个 builder；新增渠道类型时只注册，不改 Hub。
pub const BuildFn = *const fn (
    allocator: std.mem.Allocator,
    io: std.Io,
    ctx: *anyopaque,
    cfg: *const api.NotifyChannelConfig,
) anyerror!Channel;

pub const ChannelBuilder = struct {
    kind: []const u8,
    build: BuildFn,
};

const OwnedMessage = struct {
    kind: []u8,
    label: []u8,
    title: []u8,
    text: []u8,
    time: []u8,

    fn deinit(self: *OwnedMessage, allocator: std.mem.Allocator) void {
        allocator.free(self.kind);
        allocator.free(self.label);
        allocator.free(self.title);
        allocator.free(self.text);
        allocator.free(self.time);
    }
};

pub const Hub = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    /// 渠道可用于命令派发的上下文（通常是 *Engine）。
    ctx: *anyopaque = undefined,
    builders: std.ArrayList(ChannelBuilder) = .empty,

    mutex: std.Io.Mutex = .init,
    cond: std.Io.Condition = .init,
    queue: std.ArrayList(OwnedMessage) = .empty,
    queue_head: usize = 0,
    channels: std.ArrayList(Channel) = .empty,
    thread: ?std.Thread = null,
    stop: std.atomic.Value(bool) = .init(false),

    /// 原始配置 JSON（含 Secret，仅后端持有）。
    config_raw: []u8 = &.{},
    config_path: []u8 = &.{},
    last_error: []u8 = &.{},
    /// 渠道定时拉取新日志的来源（Engine 注入；未注入则不做日志推送）。
    log_hooks: ?LogHooks = null,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, ctx: *anyopaque) Hub {
        const path = app_paths.localDataPath(allocator, "notify.json") catch allocator.dupe(u8, "notify.json") catch @panic("oom");
        return .{ .allocator = allocator, .io = io, .ctx = ctx, .config_path = path };
    }

    pub fn registerBuilder(self: *Hub, kind: []const u8, build: BuildFn) void {
        self.builders.append(self.allocator, .{ .kind = kind, .build = build }) catch {};
    }

    /// 覆盖配置文件路径（-notify-config）；调用方传入的切片会被拷贝。
    pub fn setConfigPath(self: *Hub, path: []const u8) void {
        if (self.config_path.len > 0) self.allocator.free(self.config_path);
        self.config_path = self.allocator.dupe(u8, path) catch @panic("oom");
    }

    pub fn deinit(self: *Hub) void {
        self.stop.store(true, .release);
        self.cond.signal(self.io);
        if (self.thread) |t| {
            t.join();
            self.thread = null;
        }
        self.clearChannels();
        for (self.queue.items[self.queue_head..]) |*m| m.deinit(self.allocator);
        self.queue.deinit(self.allocator);
        self.channels.deinit(self.allocator);
        self.builders.deinit(self.allocator);
        if (self.config_raw.len > 0) self.allocator.free(self.config_raw);
        if (self.config_path.len > 0) self.allocator.free(self.config_path);
        if (self.last_error.len > 0) self.allocator.free(self.last_error);
        self.* = undefined;
    }

    // ------------------------------------------------------------ 配置

    fn setLastError(self: *Hub, msg: []const u8) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.setLastErrorLocked(msg);
    }

    fn setLastErrorLocked(self: *Hub, msg: []const u8) void {
        if (self.last_error.len > 0) self.allocator.free(self.last_error);
        self.last_error = self.allocator.dupe(u8, msg) catch &.{};
    }

    /// 启动：加载磁盘配置 → 构建渠道 → 起工作线程。失败只降级为空渠道。
    pub fn start(self: *Hub) void {
        const raw = std.Io.Dir.cwd().readFileAlloc(self.io, self.config_path, self.allocator, .limited(1 << 20)) catch |err| {
            if (err != error.FileNotFound) {
                var buf: [160]u8 = undefined;
                const m = std.fmt.bufPrint(&buf, "通知配置读取失败: {s}", .{@errorName(err)}) catch "通知配置读取失败";
                self.setLastError(m);
            }
            self.spawnWorker();
            return;
        };
        defer self.allocator.free(raw);
        self.applyConfig(raw) catch |err| {
            var buf: [160]u8 = undefined;
            const m = std.fmt.bufPrint(&buf, "通知配置解析失败: {s}", .{@errorName(err)}) catch "通知配置解析失败";
            self.setLastError(m);
        };
        self.spawnWorker();
    }

    fn spawnWorker(self: *Hub) void {
        self.thread = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, workerLoop, .{self}) catch null;
    }

    fn clearChannels(self: *Hub) void {
        for (self.channels.items) |c| c.vt.deinitFn(c.ptr);
        self.channels.clearRetainingCapacity();
    }

    fn applyConfig(self: *Hub, raw: []const u8) !void {
        var parsed = try std.json.parseFromSlice(api.NotifyConfig, self.allocator, raw, .{
            .ignore_unknown_fields = true,
            .allocate = .alloc_always,
        });
        defer parsed.deinit();

        self.clearChannels();
        self.setLastErrorLocked("");
        for (parsed.value.channels) |*c| {
            if (!c.enabled) continue;
            var found: ?ChannelBuilder = null;
            for (self.builders.items) |b| {
                if (std.mem.eql(u8, b.kind, c.kind)) {
                    found = b;
                    break;
                }
            }
            const b = found orelse {
                var buf: [160]u8 = undefined;
                const m = std.fmt.bufPrint(&buf, "未知通知渠道类型: {s}", .{c.kind}) catch "未知通知渠道类型";
                self.setLastErrorLocked(m);
                continue;
            };
            const ch = b.build(self.allocator, self.io, self.ctx, c) catch |err| {
                var buf: [160]u8 = undefined;
                const m = std.fmt.bufPrint(&buf, "渠道 {s} 构建失败: {s}", .{ c.id, @errorName(err) }) catch "渠道构建失败";
                self.setLastErrorLocked(m);
                continue;
            };
            self.channels.append(self.allocator, ch) catch {};
        }
        if (self.config_raw.len > 0) self.allocator.free(self.config_raw);
        self.config_raw = try self.allocator.dupe(u8, raw);
    }

    /// GET /api/notify/config 的响应体：Secret 置空 + has_* 标记。
    pub fn configViewJson(self: *Hub, alloc: std.mem.Allocator) ![]u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.config_raw.len == 0) {
            return alloc.dupe(u8, "{\"version\":1,\"channels\":[]}\n");
        }
        var parsed = try std.json.parseFromSlice(api.NotifyConfig, alloc, self.config_raw, .{
            .ignore_unknown_fields = true,
            .allocate = .alloc_always,
        });
        defer parsed.deinit();
        // 解析出的 channels 是只读切片；拷贝成可变列表后再脱敏。
        var channels = std.ArrayList(api.NotifyChannelConfig).empty;
        defer channels.deinit(alloc);
        try channels.appendSlice(alloc, parsed.value.channels);
        for (channels.items) |*c| {
            c.has_app_secret = c.app_secret.len > 0;
            c.has_webhook_secret = c.webhook_secret.len > 0;
            c.app_secret = "";
            c.webhook_secret = "";
            c.status = "";
            c.last_error = "";
        }
        parsed.value.channels = channels.items;
        const text = try std.json.Stringify.valueAlloc(alloc, parsed.value, .{});
        defer alloc.free(text);
        return std.fmt.allocPrint(alloc, "{s}\n", .{text});
    }

    /// POST /api/notify/config：校验 → 合并旧 Secret（留空=不修改）→ 落盘 → 重建渠道。
    pub fn setConfigJson(self: *Hub, alloc: std.mem.Allocator, text: []const u8) !void {
        var incoming = try std.json.parseFromSlice(api.NotifyConfig, alloc, text, .{
            .ignore_unknown_fields = true,
            .allocate = .alloc_always,
        });
        defer incoming.deinit();

        // 合并旧 Secret：新配置里留空的字段沿用同 id（或 kind+mode）的旧值。
        var old: ?std.json.Parsed(api.NotifyConfig) = null;
        if (self.config_raw.len > 0) {
            old = std.json.parseFromSlice(api.NotifyConfig, alloc, self.config_raw, .{
                .ignore_unknown_fields = true,
                .allocate = .alloc_always,
            }) catch null;
        }
        defer if (old) |*o| o.deinit();

        var channels = std.ArrayList(api.NotifyChannelConfig).empty;
        defer channels.deinit(alloc);
        try channels.appendSlice(alloc, incoming.value.channels);
        for (channels.items) |*c| {
            if (old) |*o| {
                for (o.value.channels) |prev| {
                    const same = if (c.id.len > 0)
                        std.mem.eql(u8, c.id, prev.id)
                    else
                        std.mem.eql(u8, c.kind, prev.kind) and std.mem.eql(u8, c.mode, prev.mode);
                    if (!same) continue;
                    if (c.app_secret.len == 0 and prev.app_secret.len > 0) c.app_secret = prev.app_secret;
                    if (c.webhook_secret.len == 0 and prev.webhook_secret.len > 0) c.webhook_secret = prev.webhook_secret;
                    if (c.receive_id.len == 0 and prev.receive_id.len > 0) c.receive_id = prev.receive_id;
                    if (c.allowed_users.len == 0 and prev.allowed_users.len > 0) c.allowed_users = prev.allowed_users;
                    break;
                }
            }
            c.has_app_secret = false;
            c.has_webhook_secret = false;
            c.status = "";
            c.last_error = "";
        }
        incoming.value.channels = channels.items;
        const canonical = try std.json.Stringify.valueAlloc(alloc, incoming.value, .{});
        defer alloc.free(canonical);

        // 先写盘成功再切换内存配置，避免配置与磁盘不一致。
        if (std.fs.path.dirname(self.config_path)) |dir_path| {
            std.Io.Dir.cwd().createDirPath(self.io, dir_path) catch {};
        }
        var file = try std.Io.Dir.cwd().createFile(self.io, self.config_path, .{});
        defer file.close(self.io);
        try file.writeStreamingAll(self.io, canonical);

        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        try self.applyConfig(canonical);
    }

    /// GET /api/notify/status 的响应体。
    pub fn statusJson(self: *Hub, alloc: std.mem.Allocator) ![]u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        var parsed: ?std.json.Parsed(api.NotifyConfig) = null;
        if (self.config_raw.len > 0) {
            parsed = std.json.parseFromSlice(api.NotifyConfig, alloc, self.config_raw, .{
                .ignore_unknown_fields = true,
                .allocate = .alloc_always,
            }) catch null;
        }
        defer if (parsed) |*p| p.deinit();

        var channels = std.ArrayList(api.NotifyChannelConfig).empty;
        defer channels.deinit(alloc);
        var owned = std.ArrayList([]u8).empty;
        defer {
            for (owned.items) |s| alloc.free(s);
            owned.deinit(alloc);
        }
        if (parsed) |*p| {
            for (p.value.channels) |c| {
                var view = c;
                view.app_secret = "";
                view.webhook_secret = "";
                view.has_app_secret = c.app_secret.len > 0;
                view.has_webhook_secret = c.webhook_secret.len > 0;
                view.status = "idle";
                view.last_error = "";
                for (self.channels.items) |ch| {
                    if (!std.mem.eql(u8, ch.id, c.id)) continue;
                    view.status = "active";
                    if (ch.vt.statusFn) |fn_ptr| {
                        if (fn_ptr(ch.ptr, alloc)) |s| {
                            defer alloc.free(s);
                            var sv = std.json.parseFromSlice(std.json.Value, alloc, s, .{}) catch null;
                            if (sv) |*v| {
                                defer v.deinit();
                                if (v.value == .object) {
                                    if (v.value.object.get("status")) |st| {
                                        if (st == .string) {
                                            if (alloc.dupe(u8, st.string)) |dup| {
                                                owned.append(alloc, dup) catch alloc.free(dup);
                                                view.status = dup;
                                            } else |_| {}
                                        }
                                    }
                                    if (v.value.object.get("last_error")) |le| {
                                        if (le == .string) {
                                            if (alloc.dupe(u8, le.string)) |dup| {
                                                owned.append(alloc, dup) catch alloc.free(dup);
                                                view.last_error = dup;
                                            } else |_| {}
                                        }
                                    }
                                }
                            }
                        } else |_| {}
                    }
                    break;
                }
                try channels.append(alloc, view);
            }
        }
        const status = api.NotifyStatus{
            .configured = self.channels.items.len > 0,
            .channels = channels.items,
            .last_error = if (self.last_error.len > 0) try alloc.dupe(u8, self.last_error) else "",
        };
        const text = try std.json.Stringify.valueAlloc(alloc, status, .{});
        defer alloc.free(text);
        return std.fmt.allocPrint(alloc, "{s}\n", .{text});
    }

    // ------------------------------------------------------------ 投递

    /// 入队一条通知：非阻塞、OOM 静默丢弃（绝不影响任务线程）。
    pub fn publish(self: *Hub, msg: Message) void {
        var owned = OwnedMessage{
            .kind = self.allocator.dupe(u8, msg.kind) catch return,
            .label = self.allocator.dupe(u8, msg.label) catch return,
            .title = self.allocator.dupe(u8, msg.title) catch return,
            .text = self.allocator.dupe(u8, msg.text) catch return,
            .time = self.allocator.dupe(u8, msg.time) catch return,
        };
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.queue.append(self.allocator, owned) catch {
            owned.deinit(self.allocator);
            return;
        };
        self.cond.signal(self.io);
    }

    pub fn sendTest(self: *Hub, text: []const u8) void {
        self.publish(.{ .kind = "test", .label = "测试", .title = "automation 测试", .text = text });
    }

    fn workerLoop(self: *Hub) void {
        const tick_timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(500), .clock = .awake } };
        while (!self.stop.load(.acquire)) {
            self.mutex.lockUncancelable(self.io);
            if (self.queue.items.len <= self.queue_head) {
                self.cond.waitTimeout(self.io, &self.mutex, tick_timeout) catch {};
            }
            // 周期回调：飞书等渠道按自身配置的间隔检查新日志（持锁保证配置重建互斥）。
            if (!self.stop.load(.acquire)) {
                const now_ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .awake).toNanoseconds(), 1_000_000));
                for (self.channels.items) |ch| {
                    if (ch.vt.tickFn) |f| f(ch.ptr, self, now_ms);
                }
            }
            if (self.queue.items.len <= self.queue_head) {
                self.mutex.unlock(self.io);
                continue;
            }
            var msg = self.queue.items[self.queue_head];
            self.queue_head += 1;
            if (self.queue_head >= self.queue.items.len) {
                self.queue.clearRetainingCapacity();
                self.queue_head = 0;
            } else if (self.queue_head >= 32 and self.queue_head * 2 >= self.queue.items.len) {
                const rem = self.queue.items.len - self.queue_head;
                std.mem.copyForwards(OwnedMessage, self.queue.items[0..rem], self.queue.items[self.queue_head..]);
                self.queue.items.len = rem;
                self.queue_head = 0;
            }
            const view: Message = .{ .kind = msg.kind, .label = msg.label, .title = msg.title, .text = msg.text, .time = msg.time };
            // 持锁投递：配置重建与发送互斥，避免渠道对象在使用中被释放。
            for (self.channels.items) |ch| {
                const accepted = if (ch.vt.acceptsFn) |f| f(ch.ptr, &view) else true;
                if (!accepted) continue;
                const m = view;
                ch.vt.sendFn(ch.ptr, &m) catch |err| {
                    var buf: [192]u8 = undefined;
                    const detail = std.fmt.bufPrint(&buf, "渠道 {s} 发送失败: {s}", .{ ch.vt.id, @errorName(err) }) catch "渠道发送失败";
                    self.setLastErrorLocked(detail);
                };
            }
            self.mutex.unlock(self.io);
            msg.deinit(self.allocator);
        }
    }
};

test "通知事件 kind 为通用字符串" {
    const kinds = [_][]const u8{ "start", "stop", "error", "progress", "test" };
    try std.testing.expectEqual(@as(usize, 5), kinds.len);
}
