//! UI WebSocket 主通道（v1）：复用 60715 的 HTTP Upgrade。
//!
//! 设计见 docs/ui-websocket-plan.md：
//!   - 文本消息：hello / snapshot / event / result / ping；
//!   - 命令：status / devices / tasks / connect / start / stop / reload / capture / set_preview / set_log；
//!   - 二进制消息：[1][大端 u64 frame_seq][JPEG]。
//!
//! 会话读写分离：当前线程读命令，eventLoop 线程推送事件/帧；所有 WebSocket
//! 写操作由 write_mutex 串行化（std.http.Server.WebSocket 的输出不是线程安全的）。

const std = @import("std");
const api = @import("api.zig");
const engine_mod = @import("engine.zig");
const notify_mod = @import("notify.zig");
const task_farm = @import("core/task_farm.zig");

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

fn sendText(session: *Session, text: []const u8) void {
    session.write_mutex.lockUncancelable(session.engine.io);
    defer session.write_mutex.unlock(session.engine.io);
    session.ws.writeMessage(text, .text) catch {};
}

fn sendPong(session: *Session, data: []const u8) void {
    session.write_mutex.lockUncancelable(session.engine.io);
    defer session.write_mutex.unlock(session.engine.io);
    session.ws.writeMessage(data, .pong) catch {};
}

fn sendResultError(session: *Session, id: i64, message: []const u8) void {
    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    w.print("{{\"v\":1,\"type\":\"result\",\"id\":{d},\"ok\":false,\"error\":\"", .{id}) catch return;
    api.writeJsonStringContent(w, message) catch return;
    w.writeAll("\"}") catch return;
    sendText(session, aw.writer.buffered());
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
    sendText(session, aw.writer.buffered());
}

fn sendFrame(session: *Session) void {
    if (!session.frames_enabled.load(.acquire)) return;
    var seq: u64 = 0;
    const jpg = session.engine.latestFrameCopy(&seq) orelse return;
    defer session.engine.allocator.free(jpg);
    if (seq == session.last_frame_seq.load(.monotonic)) return;
    session.last_frame_seq.store(seq, .monotonic);
    var header: [9]u8 = undefined;
    header[0] = 1;
    std.mem.writeInt(u64, header[1..9], seq, .big);
    var bufs = [2][]const u8{ header[0..], jpg };
    session.write_mutex.lockUncancelable(session.engine.io);
    defer session.write_mutex.unlock(session.engine.io);
    session.ws.writeMessageVec(&bufs, .binary) catch {};
}

fn sendEvent(session: *Session, seq: u64, event: []const u8, data: []const u8) void {
    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    w.print("{{\"v\":1,\"type\":\"event\",\"seq\":{d},\"event\":\"", .{seq}) catch return;
    api.writeJsonStringContent(w, event) catch return;
    w.writeAll("\",\"data\":") catch return;
    if (data.len == 0) {
        w.writeAll("null") catch return;
    } else {
        w.writeAll(data) catch return;
    }
    w.writeAll("}") catch return;
    sendText(session, aw.writer.buffered());
}

fn sendHello(session: *Session, last_seq: u64) void {
    const out = std.fmt.allocPrint(alloc, "{{\"v\":1,\"type\":\"hello\",\"protocol\":1,\"server\":\"fgo-next\",\"seq\":{d}}}", .{last_seq}) catch return;
    defer alloc.free(out);
    sendText(session, out);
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
    sendText(session, aw.writer.buffered());
}

fn eventLoop(session: *Session, start_seq: u64) void {
    var cursor = start_seq;
    var last_heartbeat = nowMs(session.engine.io);
    while (!session.stop.load(.acquire)) {
        if (session.engine.waitEventAfter(cursor, alloc, 1000)) |maybe| {
            if (maybe) |ev| {
                defer alloc.free(ev.data);
                if (std.mem.eql(u8, ev.event, "frame")) {
                    if (session.frames_enabled.load(.acquire)) sendFrame(session);
                } else if (std.mem.eql(u8, ev.event, "log")) {
                    if (session.logs_enabled.load(.acquire)) sendEvent(session, ev.id, ev.event, ev.data);
                } else {
                    sendEvent(session, ev.id, ev.event, ev.data);
                }
                cursor = ev.id;
                last_heartbeat = nowMs(session.engine.io);
                continue;
            }
        } else |_| {
            // 引擎关闭或事件等待失败：退出推送线程，读线程会因连接关闭自然结束。
            session.engine.io.sleep(.fromMilliseconds(200), .awake) catch {};
            continue;
        }
        const now = nowMs(session.engine.io);
        if (now - last_heartbeat >= 5000) {
            sendText(session, "{\"v\":1,\"type\":\"ping\"}");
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

fn parseFarmOptions(args: ?*const std.json.ObjectMap) task_farm.FarmOptions {
    const opts_val = argValue(args, "opts");
    const opts: ?*const std.json.ObjectMap = if (opts_val != null and opts_val.? == .object) &opts_val.?.object else null;
    const o = opts orelse args;
    return .{
        .times = optInt(o, "times", 1),
        .max_turn = optInt(o, "max_turn", 40),
        .settle_ms = optInt(o, "settle_ms", 60000),
        .quest = optString(o, "quest", ""),
        .quest_title = optString(o, "quest_title", ""),
        .chapter = optString(o, "chapter", ""),
        .team = optInt(o, "team", 0),
        .strategy = optString(o, "strategy", "auto"),
        .battle_profile = optString(o, "battle_profile", "fast"),
        .support_json = optString(o, "support", ""),
        .support_template = optString(o, "support_template", ""),
        .skills_json = optString(o, "skills", ""),
        .plan_file = optString(o, "plan", ""),
        .preset = optString(o, "preset", ""),
        .apples = optInt(o, "apples", 0),
        .apple_kind = optInt(o, "apple_kind", 0),
        .auto_formation = optBool(o, "auto_formation", false),
        .output = optString(o, "output", ""),
        .pkg = optString(o, "pkg", ""),
        .config = optString(o, "config", ""),
        .steps = optString(o, "steps", ""),
        .paid_story = optBool(o, "paid", false),
        .battle_times = optInt(o, "battle_times", 0),
        .timeout_ms = optInt(o, "timeout_ms", 90000),
        .max_challenges = optInt(o, "max_challenges", 10),
        .skip_story = optBool(o, "skip_story", true),
        .auto_handle_restrictions = optBool(o, "auto_handle_restrictions", true),
        .mail_all = blk: {
            const mm = optString(o, "mail_mode", "");
            break :blk std.mem.eql(u8, if (mm.len > 0) mm else optString(o, "mode", ""), "all");
        },
        .mail_max_stack = optInt(o, "max_stack", 10),
        .mail_max_select = optInt(o, "max_select", 99),
        .mail_star3 = optBool(o, "star3", true),
        .mail_star4 = optBool(o, "star4", true),
        .mail_star5 = optBool(o, "star5", true),
        .mail_scrolls_per_batch = optInt(o, "scrolls_per_batch", 10),
        .mail_max_batches = optInt(o, "max_batches", 20),
        .lottery_max_taps = optInt(o, "max_taps", 20000),
        .infinity_max_rounds = optInt(o, "max_rounds", 0),
        .inventory_max_pages = optInt(o, "max_pages", 400),
        .inventory_scope = optString(o, "scope", "both"),
        .inventory_equip_filter = optString(o, "equip_filter", "all"),
        .enhance_servant_id = optString(o, "servant_id", ""),
        .enhance_target_level = optInt(o, "target_level", 0),
        .enhance_max_rounds = optInt(o, "max_upgrades", 120),
        .enhance_unlock_skills = optBool(o, "unlock_skills", false),
        .enhance_servant_mode = blk: {
            const sm = optString(o, "servant_mode", "");
            if (sm.len == 0) break :blk if (optString(o, "servant_id", "").len > 0) task_farm.ServantMode.all else .current;
            if (std.mem.eql(u8, sm, "current")) break :blk task_farm.ServantMode.current;
            if (std.mem.eql(u8, sm, "all")) break :blk task_farm.ServantMode.all;
            break :blk task_farm.ServantMode.link;
        },
        .enhance_exp_bonus = optBool(o, "exp_bonus", false),
        .enhance_tidy_giftbox = optBool(o, "tidy_giftbox", false),
        .enhance_stop_at_cap = optBool(o, "stop_at_cap", false),
        .enhance_material_mode = if (std.mem.eql(u8, optString(o, "material_mode", ""), "manual")) task_farm.MaterialMode.manual else .auto,
        .enhance_use_star1 = optBool(o, "use_star1", false),
        .enhance_use_star2 = optBool(o, "use_star2", false),
        .enhance_use_star3 = optBool(o, "use_star3", true),
        .enhance_use_star4 = optBool(o, "use_star4", true),
        .enhance_use_star5 = optBool(o, "use_star5", true),
        .enhance_include_fou = optBool(o, "include_fou", false),
        .skill_mode = if (std.mem.eql(u8, optString(o, "mode", ""), "custom")) task_farm.SlotMode.custom else .all,
        .append_mode = if (std.mem.eql(u8, optString(o, "mode", ""), "custom")) task_farm.SlotMode.custom else .all,
        .skill_targets = .{
            optInt(o, "skill1_level", 10),
            optInt(o, "skill2_level", 10),
            optInt(o, "skill3_level", 10),
        },
        .append_targets = .{
            optInt(o, "append1_level", 10),
            optInt(o, "append2_level", 10),
            optInt(o, "append3_level", 10),
            optInt(o, "append4_level", 10),
            optInt(o, "append5_level", 10),
        },
        .enhance_check_only = optBool(o, "check_only", false),
        .bond_fill_replace_existing = optBool(o, "replace_existing", false),
        .bond_fill_max_fills = optInt(o, "max_fills", 5),
    };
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
            const msg = session.engine.lastErrorDup(alloc) catch "devices unavailable";
            defer alloc.free(msg);
            sendResultError(session, id, msg);
            return;
        };
        defer alloc.free(raw);
        sendResultRaw(session, id, raw);
    } else if (std.mem.eql(u8, cmd, "connect")) {
        const serial = argString(args, "serial") orelse "";
        session.engine.connect(serial) catch {
            const msg = session.engine.lastErrorDup(alloc) catch "connect failed";
            defer alloc.free(msg);
            sendResultError(session, id, msg);
            return;
        };
        sendResultRaw(session, id, "{\"ok\":true}");
    } else if (std.mem.eql(u8, cmd, "start")) {
        const task_id = argString(args, "task_id") orelse {
            sendResultError(session, id, "missing task_id");
            return;
        };
        const farm_opts = parseFarmOptions(args);
        const opts_val = argValue(args, "opts");
        const opts_obj: ?*const std.json.ObjectMap = if (opts_val != null and opts_val.? == .object) &opts_val.?.object else null;
        const interval = if (opts_obj) |o| optInt(o, "interval", 300) else optInt(args, "interval", 300);
        session.engine.startTaskOpts(task_id, interval, farm_opts) catch {
            const msg = session.engine.lastErrorDup(alloc) catch "start failed";
            defer alloc.free(msg);
            sendResultError(session, id, msg);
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
        const strategies = session.engine.reloadStrategies("") catch {
            sendResultError(session, id, "reload strategies failed");
            return;
        };
        const raw = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"templates\":{d},\"strategies\":{d}}}", .{ templates, strategies }) catch {
            sendResultError(session, id, "oom");
            return;
        };
        defer alloc.free(raw);
        sendResultRaw(session, id, raw);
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
    } else if (std.mem.eql(u8, cmd, "capture")) {
        var seq: u64 = 0;
        const jpg = session.engine.captureFresh(&seq) catch {
            const msg = session.engine.lastErrorDup(alloc) catch "capture failed";
            defer alloc.free(msg);
            sendResultError(session, id, msg);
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
        } else if (std.mem.eql(u8, cmd, "probe_ap")) {
        session.engine.probeTerminalHud();
        const snap = session.engine.snapshot();
const raw = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"ap_current\":{d},\"ap_max\":{d},\"master_level\":{d}}}", .{ snap.ap_current, snap.ap_max, snap.master_level }) catch {
            sendResultError(session, id, "oom");
            return;
        };
        defer alloc.free(raw);
        sendResultRaw(session, id, raw);} else {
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
