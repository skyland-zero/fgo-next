//! UI WebSocket 主通道（v1）：复用 60715 的 HTTP Upgrade。
//!
//! 设计见 docs/ui-websocket-plan.md：
//!   - 文本消息：hello / snapshot / event / result / ping；
//!   - 命令：status / devices / tasks / connect / start / stop / reload / capture / set_preview / set_log / perf；
//!   - 二进制消息：[1][大端 u64 frame_seq][JPEG]。
//!
//! 会话读写分离：当前线程读命令，eventLoop 线程推送事件/帧；所有 WebSocket
//! 写操作由 write_mutex 串行化（std.http.Server.WebSocket 的输出不是线程安全的）。

const std = @import("std");
const api = @import("api.zig");
const engine_mod = @import("../engine/engine.zig");
const notify_mod = @import("../notify/notify.zig");

const alloc = std.heap.smp_allocator;

const Session = struct {
    engine: *engine_mod.Engine,
    notify: ?*notify_mod.Hub,
    ws: *std.http.Server.WebSocket,
    write_mutex: std.Io.Mutex = .init,
    stop: std.atomic.Value(bool) = .init(false),
    /// 本会话是否订阅了实时画面（set_preview）；默认关闭，不影响日志/状态事件。
    frames_enabled: std.atomic.Value(bool) = .init(false),
    /// 本会话是否接收 UI 日志事件（set_log）；默认开启，UI 隐藏时主动关闭。
    logs_enabled: std.atomic.Value(bool) = .init(true),
    /// 已发送的最新 frame seq；重连补发历史 frame 事件时只发一次最新帧。
    last_frame_seq: std.atomic.Value(u64) = .init(0),
};

fn nowMs(io: std.Io) i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).toNanoseconds(), 1_000_000));
}

fn sendText(session: *Session, text: []const u8) bool {
    session.write_mutex.lockUncancelable(session.engine.io);
    defer session.write_mutex.unlock(session.engine.io);
    session.ws.writeMessage(text, .text) catch {
        session.stop.store(true, .release);
        return false;
    };
    return true;
}

fn sendPong(session: *Session, data: []const u8) void {
    session.write_mutex.lockUncancelable(session.engine.io);
    defer session.write_mutex.unlock(session.engine.io);
    session.ws.writeMessage(data, .pong) catch {
        session.stop.store(true, .release);
    };
}

fn sendResultError(session: *Session, id: i64, message: []const u8) void {
    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    w.print("{{\"v\":1,\"type\":\"result\",\"id\":{d},\"ok\":false,\"error\":\"", .{id}) catch return;
    api.writeJsonStringContent(w, message) catch return;
    w.writeAll("\"}") catch return;
    _ = sendText(session, aw.writer.buffered());
}

fn sendResultRaw(session: *Session, id: i64, raw_json: []const u8) void {
    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    w.print("{{\"v\":1,\"type\":\"result\",\"id\":{d},\"ok\":true,\"data\":", .{id}) catch return;
    if (raw_json.len == 0) {
        w.writeAll("null") catch return;
    } else {
        w.writeAll(raw_json) catch return;
    }
    w.writeAll("}") catch return;
    _ = sendText(session, aw.writer.buffered());
}

fn sendFrame(session: *Session) bool {
    if (!session.frames_enabled.load(.acquire)) return false;
    // 先无分配比对 seq，避免重连/重复 frame 事件白拷整张 50-250KB JPEG。
    const latest_seq = session.engine.latestFrameSeq();
    if (latest_seq == 0 or latest_seq == session.last_frame_seq.load(.monotonic)) return false;
    var seq: u64 = 0;
    const jpg = session.engine.latestFrameCopy(&seq) orelse return false;
    defer session.engine.allocator.free(jpg);
    if (seq == session.last_frame_seq.load(.monotonic)) return false;
    session.last_frame_seq.store(seq, .monotonic);
    var header: [9]u8 = undefined;
    header[0] = 1;
    std.mem.writeInt(u64, header[1..9], seq, .big);
    var bufs = [2][]const u8{ header[0..], jpg };
    session.write_mutex.lockUncancelable(session.engine.io);
    defer session.write_mutex.unlock(session.engine.io);
    session.ws.writeMessageVec(&bufs, .binary) catch {
        session.stop.store(true, .release);
        return false;
    };
    return true;
}

fn sendEventWithBuf(session: *Session, aw: *std.Io.Writer.Allocating, seq: u64, event: []const u8, data: []const u8) bool {
    aw.clearRetainingCapacity();
    const w = &aw.writer;
    w.print("{{\"v\":1,\"type\":\"event\",\"seq\":{d},\"event\":\"", .{seq}) catch return false;
    api.writeJsonStringContent(w, event) catch return false;
    w.writeAll("\",\"data\":") catch return false;
    if (data.len == 0) {
        w.writeAll("null") catch return false;
    } else {
        w.writeAll(data) catch return false;
    }
    w.writeAll("}") catch return false;
    return sendText(session, aw.writer.buffered());
}

fn sendHello(session: *Session, last_seq: u64) void {
    var buf: [128]u8 = undefined;
    const out = std.fmt.bufPrint(&buf, "{{\"v\":1,\"type\":\"hello\",\"protocol\":{d},\"server\":\"automation\",\"seq\":{d}}}", .{ api.protocol_version, last_seq }) catch return;
    _ = sendText(session, out);
}

fn sendSnapshot(session: *Session, last_seq: u64) void {
    const status = session.engine.statusJson(alloc) catch return;
    defer alloc.free(status);
    const tasks_owned = session.engine.tasksJson(alloc) catch null;
    defer if (tasks_owned) |t| alloc.free(t);
    const tasks = tasks_owned orelse "[]";

    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    w.print("{{\"v\":1,\"type\":\"snapshot\",\"seq\":{d},\"status\":", .{last_seq}) catch return;
    w.writeAll(status) catch return;
    w.writeAll(",\"tasks\":") catch return;
    w.writeAll(tasks) catch return;
    w.writeAll("}") catch return;
    _ = sendText(session, aw.writer.buffered());
}

fn eventLoop(session: *Session, start_seq: u64) void {
    var cursor = start_seq;
    var last_heartbeat = nowMs(session.engine.io);
    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    while (!session.stop.load(.acquire)) {
        const now_before = nowMs(session.engine.io);
        const rem_ms: i64 = @max(@as(i64, 1), 5000 - (now_before - last_heartbeat));
        const want_frames = session.frames_enabled.load(.acquire);
        const want_logs = session.logs_enabled.load(.acquire);
        if (session.engine.waitEventAfterFiltered(cursor, alloc, @intCast(rem_ms), want_frames, want_logs)) |maybe| {
            if (maybe) |ev| {
                defer alloc.free(ev.data);
                var sent = false;
                if (std.mem.eql(u8, ev.event, "frame")) {
                    if (session.frames_enabled.load(.acquire)) sent = sendFrame(session);
                } else {
                    sent = sendEventWithBuf(session, &aw, ev.id, ev.event, ev.data);
                }
                cursor = ev.id;
                if (sent) {
                    last_heartbeat = nowMs(session.engine.io);
                    continue;
                }
                if (session.stop.load(.acquire)) break;
            }
        } else |_| {
            // 引擎关闭或事件等待失败：退出推送线程。
            break;
        }
        const now = nowMs(session.engine.io);
        if (now - last_heartbeat >= 5000) {
            if (!sendText(session, "{\"v\":1,\"type\":\"ping\"}")) break;
            last_heartbeat = now;
        }
    }
}

fn argValue(args: ?*const std.json.ObjectMap, key: []const u8) ?std.json.Value {
    const a = args orelse return null;
    return a.get(key);
}

fn argString(args: ?*const std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = argValue(args, key) orelse return null;
    return if (v == .string) v.string else null;
}

fn valInt(v: std.json.Value, fallback: i64) i64 {
    return switch (v) {
        .integer => |n| n,
        .float => |f| @intFromFloat(f),
        .string => |s| std.fmt.parseInt(i64, s, 10) catch fallback,
        else => fallback,
    };
}

fn valBool(v: std.json.Value, fallback: bool) bool {
    return switch (v) {
        .bool => |b| b,
        .string => |s| std.mem.eql(u8, s, "true") or std.mem.eql(u8, s, "1") or std.mem.eql(u8, s, "yes"),
        .integer => |n| n != 0,
        else => fallback,
    };
}

fn valString(v: std.json.Value, fallback: []const u8) []const u8 {
    return if (v == .string) v.string else fallback;
}

fn optInt(args: ?*const std.json.ObjectMap, key: []const u8, fallback: i64) i64 {
    const v = argValue(args, key) orelse return fallback;
    return valInt(v, fallback);
}

fn optBool(args: ?*const std.json.ObjectMap, key: []const u8, fallback: bool) bool {
    const v = argValue(args, key) orelse return fallback;
    return valBool(v, fallback);
}

fn optString(args: ?*const std.json.ObjectMap, key: []const u8, fallback: []const u8) []const u8 {
    const v = argValue(args, key) orelse return fallback;
    return valString(v, fallback);
}

fn handleText(session: *Session, text: []const u8) void {
    var parsed = std.json.parseFromSlice(std.json.Value, alloc, text, .{}) catch {
        sendResultError(session, 0, "invalid json");
        return;
    };
    defer parsed.deinit();
    if (parsed.value != .object) {
        sendResultError(session, 0, "message must be an object");
        return;
    }
    const root = &parsed.value.object;
    const id = if (root.get("id")) |v| valInt(v, 0) else 0;

    // 首条 resume 只需读取；当前事件游标在连接时由 query 决定，这里接受并返回 ok。
    if (root.get("type")) |t| {
        if (t == .string and std.mem.eql(u8, t.string, "resume")) {
            sendResultRaw(session, id, "{\"ok\":true}");
            return;
        }
    }

    const cmd = argString(root, "cmd") orelse {
        sendResultError(session, id, "missing cmd");
        return;
    };
    const args_val = root.get("args");
    const args: ?*const std.json.ObjectMap = if (args_val != null and args_val.? == .object) &args_val.?.object else null;

    if (std.mem.eql(u8, cmd, "status")) {
        const raw = session.engine.statusJson(alloc) catch {
            sendResultError(session, id, "status unavailable");
            return;
        };
        defer alloc.free(raw);
        sendResultRaw(session, id, raw);
    } else if (std.mem.eql(u8, cmd, "tasks")) {
        const raw = session.engine.tasksJson(alloc) catch {
            sendResultError(session, id, "tasks unavailable");
            return;
        };
        defer alloc.free(raw);
        sendResultRaw(session, id, raw);
    } else if (std.mem.eql(u8, cmd, "devices")) {
        const raw = session.engine.devicesJson(alloc) catch {
            const owned_msg = session.engine.lastErrorDup(alloc) catch null;
            defer if (owned_msg) |m| alloc.free(m);
            sendResultError(session, id, owned_msg orelse "devices unavailable");
            return;
        };
        defer alloc.free(raw);
        sendResultRaw(session, id, raw);
    } else if (std.mem.eql(u8, cmd, "connect")) {
        const serial = argString(args, "serial") orelse "";
        session.engine.connect(serial) catch {
            const owned_msg = session.engine.lastErrorDup(alloc) catch null;
            defer if (owned_msg) |m| alloc.free(m);
            sendResultError(session, id, owned_msg orelse "connect failed");
            return;
        };
        sendResultRaw(session, id, "{\"ok\":true}");
    } else if (std.mem.eql(u8, cmd, "start")) {
        const task_id = argString(args, "task_id") orelse {
            sendResultError(session, id, "missing task_id");
            return;
        };
        const opts_val = argValue(args, "opts");
        const opts_obj: ?*const std.json.ObjectMap = if (opts_val != null and opts_val.? == .object) &opts_val.?.object else null;
        const interval = if (opts_obj) |o| optInt(o, "interval", 300) else optInt(args, "interval", 300);
        const args_value = if (args) |ap| std.json.Value{ .object = ap.* } else std.json.Value{ .object = .empty };
        const args_json = std.json.Stringify.valueAlloc(alloc, args_value, .{}) catch {
            sendResultError(session, id, "start options serialize failed");
            return;
        };
        defer alloc.free(args_json);
        session.engine.startTaskJson(task_id, interval, args_json) catch {
            const owned_msg = session.engine.lastErrorDup(alloc) catch null;
            defer if (owned_msg) |m| alloc.free(m);
            sendResultError(session, id, owned_msg orelse "start failed");
            return;
        };
        sendResultRaw(session, id, "{\"ok\":true}");
    } else if (std.mem.eql(u8, cmd, "stop")) {
        session.engine.stopTask();
        sendResultRaw(session, id, "{\"ok\":true}");
    } else if (std.mem.eql(u8, cmd, "reload")) {
        const templates = session.engine.reloadTemplates() catch {
            sendResultError(session, id, "reload templates failed");
            return;
        };
        const sr = session.engine.reloadStrategies(alloc, "") catch {
            sendResultError(session, id, "reload strategies failed");
            return;
        };
        defer if (sr.extra_json.len > 0) alloc.free(sr.extra_json);
        var aw = std.Io.Writer.Allocating.init(alloc);
        defer aw.deinit();
        aw.writer.print("{{\"ok\":true,\"templates\":{d},\"strategies\":{d},\"game\":", .{ templates, sr.count }) catch {
            sendResultError(session, id, "oom");
            return;
        };
        aw.writer.writeAll(if (sr.extra_json.len > 0) sr.extra_json else "{}") catch {
            sendResultError(session, id, "oom");
            return;
        };
        aw.writer.writeAll("}") catch {
            sendResultError(session, id, "oom");
            return;
        };
        sendResultRaw(session, id, aw.writer.buffered());
    } else if (std.mem.eql(u8, cmd, "set_preview")) {
        const enabled = optBool(args, "enabled", false);
        if (args) |a| {
            if (a.get("interval_ms")) |iv| {
                const ms = valInt(iv, 5000);
                if (ms > 0) session.engine.setPreviewIntervalMs(@intCast(ms));
            }
        }
        const was = session.frames_enabled.swap(enabled, .monotonic);
        if (enabled and !was) {
            session.last_frame_seq.store(0, .monotonic);
            session.engine.addFrameConsumer();
        } else if (!enabled and was) {
            session.engine.removeFrameConsumer();
        }
        const raw = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"watching\":{s},\"interval_ms\":{d}}}", .{
            if (enabled) "true" else "false",
            session.engine.previewIntervalMs(),
        }) catch {
            sendResultError(session, id, "oom");
            return;
        };
        defer alloc.free(raw);
        sendResultRaw(session, id, raw);
    } else if (std.mem.eql(u8, cmd, "set_log")) {
        const enabled = optBool(args, "enabled", true);
        const limit_raw = optInt(args, "limit", 200);
        const limit: usize = @intCast(@max(@as(i64, 0), @min(limit_raw, 500)));
        session.logs_enabled.store(enabled, .release);
        if (!enabled) {
            sendResultRaw(session, id, "{\"ok\":true,\"enabled\":false}");
            return;
        }
        const logs_json = session.engine.uiLogsJson(alloc, limit) catch {
            sendResultError(session, id, "oom");
            return;
        };
        defer alloc.free(logs_json);
        const raw = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"enabled\":true,\"limit\":{d},\"logs\":{s}}}", .{ limit, logs_json }) catch {
            sendResultError(session, id, "oom");
            return;
        };
        defer alloc.free(raw);
        sendResultRaw(session, id, raw);
    } else if (std.mem.eql(u8, cmd, "perf")) {
        // 性能监控快照：由 UI 在「性能」页可见时 1 秒轮询，不走事件环（避免挤掉日志/状态事件）。
        const since: u64 = @intCast(@max(@as(i64, 0), optInt(args, "since", 0)));
        const run_id: u64 = @intCast(@max(@as(i64, 0), optInt(args, "run_id", 0)));
        const limit: usize = @intCast(@max(@as(i64, 0), @min(optInt(args, "limit", 0), 1800)));
        const raw = session.engine.perfSnapshotJson(alloc, since, run_id, limit) catch {
            sendResultError(session, id, "perf unavailable");
            return;
        };
        defer alloc.free(raw);
        sendResultRaw(session, id, std.mem.trim(u8, raw, "\n"));
    } else if (std.mem.eql(u8, cmd, "capture")) {
        var seq: u64 = 0;
        const jpg = session.engine.captureFresh(&seq) catch {
            const owned_msg = session.engine.lastErrorDup(alloc) catch null;
            defer if (owned_msg) |m| alloc.free(m);
            sendResultError(session, id, owned_msg orelse "capture failed");
            return;
        };
        defer alloc.free(jpg);
        var header: [9]u8 = undefined;
        header[0] = 1;
        std.mem.writeInt(u64, header[1..9], seq, .big);
        var bufs = [2][]const u8{ header[0..], jpg };
        session.write_mutex.lockUncancelable(session.engine.io);
        session.ws.writeMessageVec(&bufs, .binary) catch {
            session.write_mutex.unlock(session.engine.io);
            sendResultError(session, id, "capture send failed");
            return;
        };
        session.write_mutex.unlock(session.engine.io);
        const raw = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"seq\":{d}}}", .{seq}) catch {
            sendResultError(session, id, "oom");
            return;
        };
        defer alloc.free(raw);
        sendResultRaw(session, id, raw);
    } else if (std.mem.eql(u8, cmd, "invoke")) {
        const cap_id = argString(args, "capability") orelse {
            sendResultError(session, id, "missing capability");
            return;
        };
        const cap_args_val = argValue(args, "args");
        const cap_args_value = if (cap_args_val) |v| v else std.json.Value{ .object = .empty };
        const cap_args_json = std.json.Stringify.valueAlloc(alloc, cap_args_value, .{}) catch {
            sendResultError(session, id, "capability args serialize failed");
            return;
        };
        defer alloc.free(cap_args_json);
        var res_aw = std.Io.Writer.Allocating.init(alloc);
        defer res_aw.deinit();
        const found = session.engine.invokeCapability(alloc, cap_id, cap_args_json, &res_aw.writer) catch |err| {
            var ebuf: [192]u8 = undefined;
            const msg = std.fmt.bufPrint(&ebuf, "capability failed: {s}", .{@errorName(err)}) catch "capability failed";
            sendResultError(session, id, msg);
            return;
        };
        if (!found) {
            sendResultError(session, id, "unknown capability");
            return;
        }
        var raw_aw = std.Io.Writer.Allocating.init(alloc);
        defer raw_aw.deinit();
        const rw = &raw_aw.writer;
        rw.writeAll("{\"ok\":true,\"capability\":\"") catch {
            sendResultError(session, id, "oom");
            return;
        };
        api.writeJsonStringContent(rw, cap_id) catch {
            sendResultError(session, id, "oom");
            return;
        };
        rw.writeAll("\",\"result\":") catch {
            sendResultError(session, id, "oom");
            return;
        };
        if (res_aw.writer.buffered().len > 0) {
            rw.writeAll(res_aw.writer.buffered()) catch {
                sendResultError(session, id, "oom");
                return;
            };
        } else {
            rw.writeAll("null") catch {
                sendResultError(session, id, "oom");
                return;
            };
        }
        rw.writeAll("}") catch {
            sendResultError(session, id, "oom");
            return;
        };
        sendResultRaw(session, id, rw.buffered());
    } else {
        sendResultError(session, id, "unknown cmd");
    }
}

pub fn run(
    engine: *engine_mod.Engine,
    notify: ?*notify_mod.Hub,
    ws: *std.http.Server.WebSocket,
    last_seq: ?u64,
) void {
    var session = Session{
        .engine = engine,
        .notify = notify,
        .ws = ws,
    };
    defer {
        if (session.frames_enabled.swap(false, .monotonic)) engine.removeFrameConsumer();
    }
    const start_seq = last_seq orelse engine.lastEventId();
    sendHello(&session, start_seq);
    sendSnapshot(&session, start_seq);

    var event_thread: ?std.Thread = null;
    event_thread = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, eventLoop, .{ &session, start_seq }) catch null;
    defer if (event_thread) |t| {
        session.stop.store(true, .release);
        t.join();
    };

    while (!session.stop.load(.acquire)) {
        const msg = ws.readSmallMessage() catch break;
        switch (msg.opcode) {
            .text => handleText(&session, msg.data),
            .binary => {},
            .ping => sendPong(&session, msg.data),
            .connection_close => break,
            else => {},
        }
    }
}
