//! 幕间物语自动化长期监控（automation-mcp stdio）。
//!
//! 用法：
//!   zig build interlude-watch -- [--max-minutes=720] [--interval=5]
//!       [--screenshot-every=30] [--stall-seconds=75]

const std = @import("std");
const tc = @import("tool_common.zig");

const log_path = "debug/interlude_watch.log";
const state_path = "debug/interlude_watch_state.json";
const stop_path = "debug/STOP_INTERLUDE";

const StateField = struct {
    key: []const u8,
    value: tc.Value,
};

const Rt = struct {
    io: std.Io,
    alloc: std.mem.Allocator,
    log_file: std.Io.File,
    log_mutex: std.Io.Mutex = .init,
    recent: std.ArrayList([]u8) = .empty,
    state_mutex: std.Io.Mutex = .init,
    state: std.json.ObjectMap,
    alerts: std.StringHashMap(i64),
    responses_mutex: std.Io.Mutex = .init,
    pending: std.AutoHashMap(i64, void),
    responses: std.AutoHashMap(i64, []u8),
    stdin_file: std.Io.File,
    next_id: i64 = 1,
    shutting_down: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
};

fn rtLog(rt: *Rt, comptime fmt: []const u8, args: anytype) void {
    const body = std.fmt.allocPrint(rt.alloc, fmt, args) catch return;
    defer rt.alloc.free(body);
    const ts = tc.logTs(rt.alloc, tc.nowEpochSeconds(rt.io)) catch return;
    defer rt.alloc.free(ts);
    const full = std.fmt.allocPrint(rt.alloc, "{s} {s}", .{ ts, body }) catch return;
    defer rt.alloc.free(full);

    rt.log_mutex.lockUncancelable(rt.io);
    defer rt.log_mutex.unlock(rt.io);
    rt.log_file.writeStreamingAll(rt.io, full) catch {};
    rt.log_file.writeStreamingAll(rt.io, "\n") catch {};
    const dup = rt.alloc.dupe(u8, full) catch return;
    rt.recent.append(rt.alloc, dup) catch {
        rt.alloc.free(dup);
        return;
    };
    if (rt.recent.items.len > 400) {
        const old = rt.recent.orderedRemove(0);
        rt.alloc.free(old);
    }
}

fn rtLogExit(rt: *Rt) void {
    const ts = tc.logTs(rt.alloc, tc.nowEpochSeconds(rt.io)) catch return;
    defer rt.alloc.free(ts);
    const line = std.fmt.allocPrint(rt.alloc, "{s} [exit] 监控进程退出\n", .{ts}) catch return;
    defer rt.alloc.free(line);
    rt.log_mutex.lockUncancelable(rt.io);
    defer rt.log_mutex.unlock(rt.io);
    rt.log_file.writeStreamingAll(rt.io, line) catch {};
}

fn saveState(rt: *Rt, fields: []const StateField) void {
    rt.state_mutex.lockUncancelable(rt.io);
    defer rt.state_mutex.unlock(rt.io);

    for (fields) |f| {
        var owned = f.value;
        if (owned == .string) {
            owned = .{ .string = rt.alloc.dupe(u8, owned.string) catch continue };
        }
        if (rt.state.get(f.key)) |old| {
            if (old == .string) rt.alloc.free(old.string);
        }
        rt.state.put(rt.alloc, f.key, owned) catch continue;
    }
    const ts = tc.logTs(rt.alloc, tc.nowEpochSeconds(rt.io)) catch return;
    if (rt.state.get("updated")) |old| {
        if (old == .string) rt.alloc.free(old.string);
    }
    rt.state.put(rt.alloc, "updated", .{ .string = ts }) catch {
        rt.alloc.free(ts);
        return;
    };

    const json = std.json.Stringify.valueAlloc(rt.alloc, tc.Value{ .object = rt.state }, .{ .whitespace = .indent_2 }) catch return;
    defer rt.alloc.free(json);
    tc.writeFile(rt.io, state_path, json) catch {};
}

fn alert(rt: *Rt, key: []const u8, msg: []const u8, cooldown_ms: i64) void {
    const now = tc.nowEpochMs(rt.io);
    const last = rt.alerts.get(key) orelse -1_000_000_000_000;
    if (now - last < cooldown_ms) return;
    const owned_key = rt.alloc.dupe(u8, key) catch return;
    rt.alerts.put(owned_key, now) catch {};
    rtLog(rt, "### ALERT [{s}] {s}", .{ key, msg });
    rtLog(rt, "--- 最近日志上下文 ---", .{});
    // 快照最近 18 条（避免持锁重入 log）。
    var snapshot: std.ArrayList([]u8) = .empty;
    defer {
        for (snapshot.items) |s| rt.alloc.free(s);
        snapshot.deinit(rt.alloc);
    }
    rt.log_mutex.lockUncancelable(rt.io);
    const start = if (rt.recent.items.len > 18) rt.recent.items.len - 18 else 0;
    for (rt.recent.items[start..]) |line| {
        const dup = rt.alloc.dupe(u8, line) catch continue;
        snapshot.append(rt.alloc, dup) catch rt.alloc.free(dup);
    }
    rt.log_mutex.unlock(rt.io);
    for (snapshot.items) |line| rtLog(rt, "  {s}", .{line});
    rtLog(rt, "--- 上下文结束 ---", .{});
    const ts = tc.logTs(rt.alloc, tc.nowEpochSeconds(rt.io)) catch return;
    defer rt.alloc.free(ts);
    saveState(rt, &.{
        .{ .key = "alert", .value = .{ .string = msg } },
        .{ .key = "alert_time", .value = .{ .string = ts } },
    });
}

fn clip(s: []const u8, max_bytes: usize) []const u8 {
    if (s.len <= max_bytes) return s;
    var n = max_bytes;
    while (n > 0 and (s[n] & 0xc0) == 0x80) n -= 1;
    return s[0..n];
}

fn containsAny(s: []const u8, list: []const []const u8) bool {
    for (list) |x| {
        if (x.len > 0 and std.mem.indexOf(u8, s, x) != null) return true;
    }
    return false;
}

fn getToolText(arena: std.mem.Allocator, resp: []const u8) ![]const u8 {
    const parsed = tc.parseJson(arena, resp) catch return try arena.dupe(u8, resp);
    if (tc.field(parsed, "result")) |res| {
        if (tc.field(res, "content")) |content| {
            if (tc.jArr(content)) |arr| {
                if (arr.items.len > 0) {
                    if (tc.field(arr.items[0], "text")) |tv| {
                        if (tv == .string) return tv.string;
                    }
                }
            }
        }
    }
    return try tc.jsStringify(arena, parsed);
}

fn tobj(arena: std.mem.Allocator, text: []const u8) !tc.Value {
    if (tc.parseJson(arena, text)) |v| {
        return v;
    } else |_| {
        var obj = try std.json.ObjectMap.init(arena, &.{}, &.{});
        try obj.put(arena, "_raw", .{ .string = text });
        return .{ .object = obj };
    }
}

fn rpc(rt: *Rt, method: []const u8, params_json: []const u8, timeout_ms: i64) []u8 {
    const id = rt.next_id;
    rt.next_id += 1;
    {
        rt.responses_mutex.lockUncancelable(rt.io);
        defer rt.responses_mutex.unlock(rt.io);
        rt.pending.put(id, {}) catch {};
    }
    const line = std.fmt.allocPrint(rt.alloc, "{{\"jsonrpc\":\"2.0\",\"id\":{d},\"method\":\"{s}\",\"params\":{s}}}\n", .{ id, method, params_json }) catch {
        return rt.alloc.dupe(u8, "{\"error\":\"oom\"}") catch return &.{};
    };
    defer rt.alloc.free(line);
    rt.stdin_file.writeStreamingAll(rt.io, line) catch {};

    const deadline = tc.nowEpochMs(rt.io) + timeout_ms;
    while (true) {
        {
            rt.responses_mutex.lockUncancelable(rt.io);
            defer rt.responses_mutex.unlock(rt.io);
            if (rt.responses.fetchRemove(id)) |kv| {
                _ = rt.pending.remove(id);
                return kv.value;
            }
            if (tc.nowEpochMs(rt.io) >= deadline) {
                _ = rt.pending.remove(id);
                return std.fmt.allocPrint(rt.alloc, "{{\"error\":\"timeout\",\"id\":{d},\"method\":\"{s}\"}}", .{ id, method }) catch rt.alloc.dupe(u8, "{\"error\":\"timeout\"}") catch return &.{};
            }
        }
        tc.sleepMs(rt.io, 10);
    }
}

fn tool(rt: *Rt, arena: std.mem.Allocator, name: []const u8, args_json: []const u8, timeout_ms: i64) ![]const u8 {
    const params = try std.fmt.allocPrint(arena, "{{\"name\":\"{s}\",\"arguments\":{s}}}", .{ name, args_json });
    const resp = rpc(rt, "tools/call", params, timeout_ms);
    defer rt.alloc.free(resp);
    return try getToolText(arena, resp);
}

fn jsonEscape(arena: std.mem.Allocator, s: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (s) |c| {
        switch (c) {
            '"' => try out.appendSlice(arena, "\\\""),
            '\\' => try out.appendSlice(arena, "\\\\"),
            '\n' => try out.appendSlice(arena, "\\n"),
            '\r' => try out.appendSlice(arena, "\\r"),
            '\t' => try out.appendSlice(arena, "\\t"),
            else => try out.append(arena, c),
        }
    }
    return out.toOwnedSlice(arena);
}

fn stdoutLine(rt: *Rt, raw_line: []const u8) void {
    var line = raw_line;
    if (line.len > 0 and line[line.len - 1] == '\r') line = line[0 .. line.len - 1];
    if (std.mem.trim(u8, line, " \t\r\n").len == 0) return;

    var scratch = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer scratch.deinit();
    const arena = scratch.allocator();
    const parsed = tc.parseJson(arena, line) catch {
        rtLog(rt, "[badjson] {s}", .{clip(line, 300)});
        return;
    };
    const idv = tc.field(parsed, "id");
    if (idv != null and idv.? != .null) {
        const id = tc.toI64(idv.?) orelse 0;
        const copy = rt.alloc.dupe(u8, line) catch return;
        var matched = false;
        {
            rt.responses_mutex.lockUncancelable(rt.io);
            defer rt.responses_mutex.unlock(rt.io);
            if (rt.pending.contains(id)) {
                rt.responses.put(id, copy) catch {};
                matched = true;
            }
        }
        if (!matched) {
            rt.alloc.free(copy);
            rtLog(rt, "[unmatched] {s}", .{clip(line, 300)});
        }
    } else {
        rtLog(rt, "[notify] {s}", .{clip(line, 300)});
    }
}

fn stdoutMain(rt: *Rt, file: std.Io.File) void {
    const buf = rt.alloc.alloc(u8, 256 * 1024) catch return;
    defer rt.alloc.free(buf);
    var reader = file.reader(rt.io, buf);
    while (true) {
        const raw = reader.interface.takeDelimiter('\n') catch break orelse break;
        stdoutLine(rt, raw);
    }
}

fn isMumuNoise(t: []const u8) bool {
    if (std.mem.startsWith(u8, t, "after convert, x_point:")) return true;
    // /^(x: \d+, y: \d+, width:/
    if (!std.mem.startsWith(u8, t, "x: ")) return false;
    var i: usize = 3;
    const d1 = i;
    while (i < t.len and t[i] >= '0' and t[i] <= '9') i += 1;
    if (i == d1) return false;
    if (!std.mem.startsWith(u8, t[i..], ", y: ")) return false;
    i += ", y: ".len;
    const d2 = i;
    while (i < t.len and t[i] >= '0' and t[i] <= '9') i += 1;
    if (i == d2) return false;
    return std.mem.startsWith(u8, t[i..], ", width:");
}

fn stderrMain(rt: *Rt, file: std.Io.File) void {
    const buf = rt.alloc.alloc(u8, 64 * 1024) catch return;
    defer rt.alloc.free(buf);
    var reader = file.reader(rt.io, buf);
    while (true) {
        const raw = reader.interface.takeDelimiter('\n') catch break orelse break;
        const t = std.mem.trim(u8, raw, " \t\r\n");
        if (t.len > 0 and !isMumuNoise(t)) rtLog(rt, "[mcp-err] {s}", .{t});
    }
}

const WaitArgs = struct {
    rt: *Rt,
    child: *std.process.Child,
};

fn waitMain(args: WaitArgs) void {
    const rt = args.rt;
    const term = args.child.wait(rt.io) catch |err| {
        rtLog(rt, "[mcp-exit] wait failed: {s}", .{@errorName(err)});
        return;
    };
    var code_buf: [64]u8 = undefined;
    const code_s = switch (term) {
        .exited => |code| std.fmt.bufPrint(&code_buf, "{d}", .{code}) catch "?",
        .signal => |sig| std.fmt.bufPrint(&code_buf, "signal:{d}", .{sig}) catch "signal",
        else => "unknown",
    };
    rtLog(rt, "[mcp-exit] {s}", .{code_s});
    if (rt.shutting_down.load(.acquire)) return;
    rtLog(rt, "[fatal] MCP 子进程退出，监控即将重启", .{});
    const fatal_s = std.fmt.allocPrint(rt.alloc, "mcp-exit:{s}", .{code_s}) catch "mcp-exit";
    defer rt.alloc.free(fatal_s);
    saveState(rt, &.{
        .{ .key = "running", .value = .{ .bool = false } },
        .{ .key = "fatal", .value = .{ .string = fatal_s } },
    });
    tc.sleepMs(rt.io, 1500);
    const crash = std.fmt.allocPrint(rt.alloc, "debug/interlude_watch.crash-{d}.log", .{tc.nowEpochMs(rt.io)}) catch null;
    if (crash) |p| {
        defer rt.alloc.free(p);
        tc.copyFile(rt.io, log_path, p) catch {};
    }
    std.process.exit(2);
}

fn parseArgF(args: []const []const u8, name: []const u8, default: f64) f64 {
    var buf: [128]u8 = undefined;
    const prefix = std.fmt.bufPrint(&buf, "--{s}=", .{name}) catch return default;
    for (args[1..]) |a| {
        if (std.mem.startsWith(u8, a, prefix)) {
            const v = std.fmt.parseFloat(f64, a[prefix.len..]) catch return default;
            return v;
        }
    }
    return default;
}

fn roundJsPositive(x: f64) f64 {
    return @floor(x + 0.5);
}

fn updateStage(rt: *Rt, last_stage: *[]u8, new_stage: []const u8) void {
    if (std.mem.eql(u8, last_stage.*, new_stage)) return;
    const dup = rt.alloc.dupe(u8, new_stage) catch return;
    rt.alloc.free(last_stage.*);
    last_stage.* = dup;
}

fn clearRecentMsgs(alloc: std.mem.Allocator, msgs: *std.ArrayList([]u8)) void {
    for (msgs.items) |m| alloc.free(m);
    msgs.clearRetainingCapacity();
}

fn connectWatchDevice(rt: *Rt, arena: std.mem.Allocator, device: []const u8) !?[]const u8 {
    const fallback = "127.0.0.1:16384";
    var candidates: [2][]const u8 = undefined;
    var count: usize = 0;
    if (device.len > 0) {
        candidates[count] = device;
        count += 1;
    }
    if (fallback.len > 0 and (count == 0 or !std.mem.eql(u8, fallback, candidates[0]))) {
        candidates[count] = fallback;
        count += 1;
    }
    for (candidates[0..count]) |serial| {
        const esc = try jsonEscape(arena, serial);
        const args = try std.fmt.allocPrint(arena, "{{\"serial\":\"{s}\"}}", .{esc});
        const text = try tool(rt, arena, "connect_device", args, 60000);
        rtLog(rt, "[connect] {s} {s}", .{ serial, clip(text, 400) });
        const o = try tobj(arena, text);
        const connected = tc.fieldBool(o, "connected") orelse false;
        const ok = tc.fieldBool(o, "ok") orelse false;
        if (connected or ok) {
            if (!std.mem.eql(u8, serial, device)) {
                saveState(rt, &.{.{ .key = "device", .value = .{ .string = serial } }});
            }
            return serial;
        }
    }
    rtLog(rt, "[connect] 所有候选设备连接失败", .{});
    return null;
}

fn realMain(init: std.process.Init, rt: *Rt) !void {
    const io = init.io;
    const alloc = rt.alloc;

    // 初始化目录、日志轮转与 STOP 清理。
    try std.Io.Dir.cwd().createDirPath(io, "debug/mcp_shots");
    if (tc.fileSize(io, log_path)) |size| {
        if (size > 0) tc.copyFile(io, log_path, "debug/interlude_watch.prev.log") catch {};
    }
    rt.log_file = try std.Io.Dir.cwd().createFile(io, log_path, .{});
    defer rt.log_file.close(io);
    std.Io.Dir.cwd().deleteFile(io, stop_path) catch {};

    const exe = tc.envOr(init, "AUTOMATION_MCP_EXE", "zig-out/bin/automation-mcp.exe");
    const device_env = tc.envOr(init, "AUTOMATION_DEVICE", "mumu:0");
    const root = try std.process.currentPathAlloc(io, alloc);
    const args = try init.minimal.args.toSlice(alloc);

    var child = try std.process.spawn(io, .{
        .argv = &.{
            exe,
            "-templates",
            "games/fgo/templates",
            "-templates-fallback",
            "games/fgo/templates",
            "-ocr",
            "assets/ocr",
            "-screenshot-dir",
            "debug/mcp_shots",
            "-device",
            device_env,
        },
        .cwd = .{ .path = root },
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .pipe,
        .create_no_window = true,
    });
    rt.stdin_file = child.stdin.?;

    const stdout_thread = try std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, stdoutMain, .{ rt, child.stdout.? });
    const stderr_thread = try std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, stderrMain, .{ rt, child.stderr.? });
    const wait_thread = try std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, waitMain, .{WaitArgs{ .rt = rt, .child = &child }});

    const max_minutes = parseArgF(args, "max-minutes", 720);
    const interval_ms: i64 = @intFromFloat(parseArgF(args, "interval", 5) * 1000);
    const shot_every_ms: i64 = @intFromFloat(parseArgF(args, "screenshot-every", 30) * 1000);
    const stall_ms: i64 = @intFromFloat(parseArgF(args, "stall-seconds", 75) * 1000);

    var iter_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer iter_arena.deinit();

    // initialize
    {
        _ = iter_arena.reset(.retain_capacity);
        const ar = iter_arena.allocator();
        const init_text = getToolText(ar, rpc(rt, "initialize", "{\"protocolVersion\":\"2024-11-05\",\"capabilities\":{},\"clientInfo\":{\"name\":\"interlude-watch\",\"version\":\"1.0\"}}", 30000)) catch "";
        rtLog(rt, "[init] {s}", .{clip(init_text, 300)});
        const note = "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\",\"params\":{}}\n";
        rt.stdin_file.writeStreamingAll(io, note) catch {};
    }

    // connect + preflight + status
    {
        _ = iter_arena.reset(.retain_capacity);
        const ar = iter_arena.allocator();
        _ = try connectWatchDevice(rt, ar, device_env);
    }

    {
        _ = iter_arena.reset(.retain_capacity);
        const ar = iter_arena.allocator();
        const shot = tool(rt, ar, "screenshot", "{\"filename\":\"watch_preflight.jpg\"}", 60000) catch "";
        rtLog(rt, "[preflight-shot] {s}", .{clip(shot, 300)});
        const st_text = tool(rt, ar, "status", "{}", 30000) catch "";
        const st_obj = tobj(ar, st_text) catch tc.Value{ .null = {} };
        const st_json = tc.jsStringify(ar, st_obj) catch "";
        rtLog(rt, "[status-before] {s}", .{clip(st_json, 600)});
    }

    const start_opts = "{\"task_id\":\"interlude\",\"max_challenges\":0,\"skip_story\":true,\"auto_handle_restrictions\":true,\"battle_profile\":\"fast\"}";
    var restarts: usize = 0;
    var last_start = tc.nowEpochMs(io);

    const startTask = struct {
        fn call(rt_: *Rt, ar: std.mem.Allocator, tag: []const u8, opts: []const u8, last_start_: *i64, restarts_: usize) void {
            const text = tool(rt_, ar, "start_task", opts, 60000) catch "";
            rtLog(rt_, "[{s}] {s}", .{ tag, clip(text, 500) });
            last_start_.* = tc.nowEpochMs(rt_.io);
            saveState(rt_, &.{
                .{ .key = "task_started", .value = .{ .bool = true } },
                .{ .key = "running", .value = .{ .bool = true } },
                .{ .key = "restarts", .value = .{ .integer = @intCast(restarts_) } },
            });
        }
    }.call;

    {
        _ = iter_arena.reset(.retain_capacity);
        const ar = iter_arena.allocator();
        startTask(rt, ar, "start_task", start_opts, &last_start, restarts);
    }

    var last_event_id: i64 = 0;
    var last_log_time = tc.nowEpochMs(io);
    var last_shot: i64 = 0;
    var last_turn: i64 = -1;
    var last_stage: []u8 = try alloc.dupe(u8, "");
    defer alloc.free(last_stage);
    const loop_start = tc.nowEpochMs(io);
    var total_logs: i64 = 0;
    var seen_running = true;
    var tick: i64 = 0;
    var recent_msgs: std.ArrayList([]u8) = .empty;
    defer clearRecentMsgs(alloc, &recent_msgs);

    while (true) {
        if (tc.fileExists(io, stop_path)) {
            _ = iter_arena.reset(.retain_capacity);
            const ar = iter_arena.allocator();
            rtLog(rt, "[stop-file] 请求 stop_task", .{});
            const text = tool(rt, ar, "stop_task", "{}", 30000) catch "";
            rtLog(rt, "[stop_task] {s}", .{clip(text, 300)});
            saveState(rt, &.{
                .{ .key = "running", .value = .{ .bool = false } },
                .{ .key = "stop_reason", .value = .{ .string = "stop-file" } },
            });
            break;
        }
        if (tc.nowEpochMs(io) - loop_start > @as(i64, @intFromFloat(max_minutes * 60.0 * 1000.0))) {
            rtLog(rt, "[timeout] 达到最长监控时间", .{});
            saveState(rt, &.{
                .{ .key = "running", .value = .{ .bool = false } },
                .{ .key = "stop_reason", .value = .{ .string = "timeout" } },
            });
            break;
        }

        _ = iter_arena.reset(.retain_capacity);
        const ar = iter_arena.allocator();

        const ev_args = try std.fmt.allocPrint(ar, "{{\"after_id\":{d},\"limit\":80}}", .{last_event_id});
        const ev_text = tool(rt, ar, "events", ev_args, 30000) catch "";
        const evs = tobj(ar, ev_text) catch tc.Value{ .null = {} };
        if (tc.field(evs, "events")) |events_v| {
            if (tc.jArr(events_v)) |events| {
                for (events.items) |ev| {
                    const eid = tc.fieldI64(ev, "id") orelse last_event_id;
                    if (eid > last_event_id) {
                        last_event_id = eid;
                    }
                    const kind = tc.fieldStr(ev, "event") orelse "";
                    var d: tc.Value = tc.field(ev, "data") orelse tc.Value{ .object = std.json.ObjectMap.empty };
                    if (d == .string) {
                        var obj = try std.json.ObjectMap.init(ar, &.{}, &.{});
                        try obj.put(ar, "message", d);
                        d = .{ .object = obj };
                    }
                    if (std.mem.eql(u8, kind, "log")) {
                        total_logs += 1;
                        last_log_time = tc.nowEpochMs(io);
                        const lvl = tc.fieldStr(d, "level") orelse "";
                        const msg = blk: {
                            if (tc.fieldStr(d, "msg")) |m| {
                                if (m.len > 0) break :blk m;
                            }
                            if (tc.fieldStr(d, "message")) |m| break :blk m;
                            break :blk "";
                        };
                        rtLog(rt, "[log#{d}] {s} {s}", .{ eid, lvl, msg });
                        const flags = [_][]const u8{ "失败", "败北", "卡住", "超时", "错误", "error", "不确定", "停机", "结束（完成" };
                        if (containsAny(msg, &flags)) rtLog(rt, "[FLAG#{d}] {s}", .{ eid, msg });
                        const dup = try alloc.dupe(u8, msg);
                        try recent_msgs.append(alloc, dup);
                        if (recent_msgs.items.len > 12) {
                            const old = recent_msgs.orderedRemove(0);
                            alloc.free(old);
                        }
                        if (recent_msgs.items.len >= 8) {
                            const tail = recent_msgs.items[recent_msgs.items.len - 8 ..];
                            var same = true;
                            for (tail[1..]) |m| {
                                if (!std.mem.eql(u8, m, tail[0])) same = false;
                            }
                            if (same) {
                                const amsg = try std.fmt.allocPrint(ar, "连续 8 条相同日志：{s}", .{clip(tail[0], 100)});
                                alert(rt, "repeat", amsg, 90000);
                            }
                        }
                    } else if (std.mem.eql(u8, kind, "status")) {
                        const s = tc.field(d, "status") orelse d;
                        const st_turn = tc.fieldI64(s, "turn") orelse 0;
                        const st_stage = tc.fieldStr(s, "stage") orelse "";
                        if (st_turn != last_turn or !std.mem.eql(u8, st_stage, last_stage)) {
                            last_log_time = tc.nowEpochMs(io);
                            last_turn = st_turn;
                            updateStage(rt, &last_stage, st_stage);
                        }
                        const dj = tc.jsStringify(ar, d) catch "";
                        rtLog(rt, "[status#{d}] {s}", .{ eid, clip(dj, 300) });
                    } else if (!std.mem.eql(u8, kind, "frame")) {
                        const dj = tc.jsStringify(ar, d) catch "";
                        rtLog(rt, "[event#{d}] {s} {s}", .{ eid, kind, clip(dj, 200) });
                    }
                }
            }
        }

        const st_text = tool(rt, ar, "status", "{}", 30000) catch "";
        const st_obj = tobj(ar, st_text) catch tc.Value{ .null = {} };
        const status = tc.field(st_obj, "status") orelse st_obj;
        const stage = tc.fieldStr(status, "stage") orelse "";
        const turn = tc.fieldI64(status, "turn") orelse 0;
        const running = blk: {
            if (tc.field(status, "task_id")) |tv| {
                break :blk switch (tv) {
                    .null => false,
                    .bool => |b| b,
                    .integer => |i| i != 0,
                    .float => |f| f != 0,
                    .number_string => |s| !std.mem.eql(u8, s, "0"),
                    .string => |s| s.len > 0,
                    else => true,
                };
            }
            break :blk false;
        };
        if (turn != last_turn or !std.mem.eql(u8, stage, last_stage)) {
            last_log_time = tc.nowEpochMs(io);
            last_turn = turn;
            updateStage(rt, &last_stage, stage);
        }
        tick += 1;
        const idle_s = @as(f64, @floatFromInt(tc.nowEpochMs(io) - last_log_time)) / 1000.0;
        const idle_round = @as(i64, @intFromFloat(roundJsPositive(idle_s)));
        rtLog(rt, "[tick#{d}] running={} stage={s} turn={d} logs={d} last_event=#{d} idle={d}s", .{
            tick, running, stage, turn, total_logs, last_event_id, idle_round,
        });
        const idle_1 = @floor(idle_s * 10.0 + 0.5) / 10.0;
        const idle_val: tc.Value = if (@floor(idle_1) == idle_1)
            .{ .integer = @intFromFloat(idle_1) }
        else
            .{ .float = idle_1 };
        saveState(rt, &.{
            .{ .key = "running", .value = .{ .bool = running } },
            .{ .key = "stage", .value = .{ .string = stage } },
            .{ .key = "turn", .value = .{ .integer = turn } },
            .{ .key = "last_event_id", .value = .{ .integer = last_event_id } },
            .{ .key = "total_logs", .value = .{ .integer = total_logs } },
            .{ .key = "idle_seconds", .value = idle_val },
            .{ .key = "alert", .value = .null },
        });

        if (seen_running and !running) {
            rtLog(rt, "[task-ended] 任务进程报告已结束（task_id 为空）", .{});
            const st_json = tc.jsStringify(ar, status) catch "";
            const amsg = try std.fmt.allocPrint(ar, "任务意外结束，status={s}", .{clip(st_json, 300)});
            alert(rt, "task-ended", amsg, 0);
            if (tc.nowEpochMs(io) - last_start > 180000) restarts = 0;
            if (restarts < 6 and !tc.fileExists(io, stop_path)) {
                restarts += 1;
                rtLog(rt, "[auto-restart] {d}/6，12 秒后重新启动任务", .{restarts});
                tc.sleepMs(io, 12000);
                if (!tc.fileExists(io, stop_path)) {
                    startTask(rt, ar, "auto-restart", start_opts, &last_start, restarts);
                    seen_running = true;
                    last_log_time = tc.nowEpochMs(io);
                    last_turn = -1;
                    updateStage(rt, &last_stage, "");
                    clearRecentMsgs(alloc, &recent_msgs);
                }
            } else {
                rtLog(rt, "[auto-restart] 已达重启上限或收到停止信号，结束监控", .{});
                saveState(rt, &.{
                    .{ .key = "running", .value = .{ .bool = false } },
                    .{ .key = "stop_reason", .value = .{ .string = "restart-limit" } },
                });
                break;
            }
        }
        seen_running = running;

        if (running and tc.nowEpochMs(io) - last_log_time > stall_ms) {
            const stall_sec = @as(f64, @floatFromInt(stall_ms)) / 1000.0;
            const amsg = try std.fmt.allocPrint(ar, "超过 {d}s 无新日志，stage={s} turn={d}", .{ stall_sec, stage, turn });
            alert(rt, "stall", amsg, 90000);
        }

        if (tc.nowEpochMs(io) - last_shot >= shot_every_ms) {
            last_shot = tc.nowEpochMs(io);
            const shot_args = try std.fmt.allocPrint(ar, "{{\"filename\":\"watch_{d}.jpg\"}}", .{last_shot});
            const shot_text = tool(rt, ar, "screenshot", shot_args, 60000) catch "";
            rtLog(rt, "[shot] {s}", .{clip(shot_text, 250)});
        }

        tc.sleepMs(io, interval_ms);
    }

    rt.shutting_down.store(true, .release);
    rt.stdin_file.close(io);
    wait_thread.join();
    stdout_thread.join();
    stderr_thread.join();
    rtLogExit(rt);
}

pub fn main(init: std.process.Init) !void {
    const alloc = std.heap.smp_allocator;
    const io = init.io;
    const state_map = try std.json.ObjectMap.init(alloc, &.{}, &.{});
    var rt = Rt{
        .io = io,
        .alloc = alloc,
        .log_file = std.Io.File.stdout(),
        .state = state_map,
        .alerts = std.StringHashMap(i64).init(alloc),
        .pending = std.AutoHashMap(i64, void).init(alloc),
        .responses = std.AutoHashMap(i64, []u8).init(alloc),
        .stdin_file = std.Io.File.stdin(),
    };

    realMain(init, &rt) catch |err| {
        rtLog(&rt, "[fatal] {s}", .{@errorName(err)});
        saveState(&rt, &.{
            .{ .key = "running", .value = .{ .bool = false } },
            .{ .key = "fatal", .value = .{ .string = @errorName(err) } },
        });
        rt.shutting_down.store(true, .release);
        rt.stdin_file.close(io);
        std.process.exit(2);
    };
}
