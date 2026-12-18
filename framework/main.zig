//! fgo-server 入口（骨架）：参数解析 + 监听 + 每连接一线程。
//!
//! 默认监听 127.0.0.1:60715。60715 落在 Windows 临时端口段内，
//! 因此绑定被占时顺延尝试后续 9 个端口并在日志打出实际端口，
//! spawn 模式下 UI 靠解析这行日志（或探针回退）对齐地址；
//! 手动模式用 -addr 显式指定即可。

const std = @import("std");
const fgo = @import("fgo_next");
const fgo_game = @import("fgo_game");
const api = fgo.api;
const engine_mod = fgo.engine;
const http_server = fgo.http_server;
const notify_mod = fgo.notify;
const notify_feishu = fgo.notify_feishu;
const feishu_ws = fgo.feishu_ws;

// 飞书命令层 → Engine 的桥接（避免 notify ↔ engine 循环 import）。
fn hookStatus(ptr: *anyopaque, alloc: std.mem.Allocator) anyerror![]u8 {
    const eng: *engine_mod.Engine = @ptrCast(@alignCast(ptr));
    return eng.statusJson(alloc);
}
fn hookTasks(ptr: *anyopaque, alloc: std.mem.Allocator) anyerror![]u8 {
    const eng: *engine_mod.Engine = @ptrCast(@alignCast(ptr));
    return eng.tasksJson(alloc);
}
fn hookStart(ptr: *anyopaque, task_id: []const u8) anyerror!void {
    const eng: *engine_mod.Engine = @ptrCast(@alignCast(ptr));
    try eng.startTask(task_id, 300);
}
fn hookStop(ptr: *anyopaque) void {
    const eng: *engine_mod.Engine = @ptrCast(@alignCast(ptr));
    eng.stopTask();
}
fn hookLogs(ptr: *anyopaque, alloc: std.mem.Allocator, n: usize) anyerror![]u8 {
    const eng: *engine_mod.Engine = @ptrCast(@alignCast(ptr));
    var cursor: u64 = 0;
    var lines = std.ArrayList(u8).empty;
    defer lines.deinit(alloc);
    var count: usize = 0;
    while (count < n) {
        const ev = (try eng.eventAfter(cursor, alloc)) orelse break;
        defer alloc.free(ev.data);
        cursor = ev.id;
        if (!std.mem.eql(u8, ev.event, "log")) continue;
        var parsed = std.json.parseFromSlice(std.json.Value, alloc, ev.data, .{}) catch continue;
        defer parsed.deinit();
        if (parsed.value != .object) continue;
        const msg = parsed.value.object.get("message") orelse continue;
        if (msg != .string) continue;
        try lines.appendSlice(alloc, msg.string);
        try lines.append(alloc, '\n');
        count += 1;
    }
    if (lines.items.len == 0) try lines.appendSlice(alloc, "（暂无日志）");
    return lines.toOwnedSlice(alloc);
}

const ListenAddr = struct { bytes: [4]u8, port: u16 };

fn parseListenAddr(spec: []const u8) !ListenAddr {
    const colon = std.mem.lastIndexOfScalar(u8, spec, ':') orelse return error.InvalidAddr;
    const host = spec[0..colon];
    const port = std.fmt.parseInt(u16, spec[colon + 1 ..], 10) catch return error.InvalidAddr;

    var bytes: [4]u8 = .{ 127, 0, 0, 1 };
    if (host.len == 0 or std.mem.eql(u8, host, "0.0.0.0")) {
        bytes = .{ 0, 0, 0, 0 };
    } else if (!std.mem.eql(u8, host, "127.0.0.1") and !std.mem.eql(u8, host, "localhost")) {
        var it = std.mem.splitScalar(u8, host, '.');
        var i: usize = 0;
        while (it.next()) |part| : (i += 1) {
            if (i >= 4) return error.InvalidAddr;
            bytes[i] = std.fmt.parseInt(u8, part, 10) catch return error.InvalidAddr;
        }
        if (i != 4) return error.InvalidAddr;
    }
    return .{ .bytes = bytes, .port = port };
}

fn makeIpAddress(a: ListenAddr, port: u16) std.Io.net.IpAddress {
    return .{ .ip4 = .{ .bytes = a.bytes, .port = port } };
}

const usage =
    "fgo-server (skeleton)\n" ++
    "  -addr <host:port>   listen address (default {s})\n" ++
    "  -adb <path>         adb executable (default adb from PATH)\n" ++
    "  -game <dir>         game pack dir (game.json: templates/flows/ocr; explicit flags override)\n" ++
    "  -templates <dir>    template dir (default games/fgo/templates or game pack)\n" ++
    "  -templates-fallback <dir>  fallback template dir (optional)\n" ++
    "  -ocr <dir>          OCR model dir (default assets/ocr)\n" ++
    "  -flows <dir>        TS/JS flow dir (default games/fgo/flows)\n" ++
    "  -token <token>      require X-Fgo-Token header (or env only via flag for now)\n" ++
    "  -notify-config <file>  notification config path (default %LOCALAPPDATA%\\fgo-next\\notify.json)\n" ++
    "  -log-file <file>    log file path (default logs/fgo-server.log; 10MB rotate, 3 backups)\n" ++
    "  -h, --help          show this help\n";

fn shrinkStdIoStack(io: std.Io) void {
    // Zig 0.17 start.zig 用 std.Io.Threaded 提供 init.io，默认工作线程栈 16 MB；
    // Windows 上经 NtCreateThreadEx 整段提交，每 worker 占 16 MB。入口先降为 1 MB。
    const ud = io.userdata orelse return;
    const threaded: *std.Io.Threaded = @ptrCast(@alignCast(ud));
    threaded.stack_size = 1024 * 1024;
    // 标准库 process.run/MultiReader 等会用 io.async 起 worker；默认上限=CPU-1 会
    // 常驻多个 1 MB 栈线程。业务代码本身不直接用 io.async/concurrent，限到 2 即可
    // 覆盖双管道读取（stdout+stderr），其余任务按 std 语义内联执行。
    threaded.async_limit = .limited(2);
    threaded.concurrent_limit = .limited(2);
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    shrinkStdIoStack(init.io);
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);

    var addr_spec: []const u8 = api.default_addr;
    var adb_path: []const u8 = "adb";
    var templates_opt: ?[]const u8 = null;
    var templates_fallback: []const u8 = "";
    var ocr_opt: ?[]const u8 = null;
    var flow_opt: ?[]const u8 = null;
    var game_dir_opt: ?[]const u8 = null;
    var token: []const u8 = "";
    var notify_config: []const u8 = "";
    var log_file: []const u8 = "logs/fgo-server.log";

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            std.debug.print(usage, .{api.default_addr});
            return;
        } else if (std.mem.eql(u8, arg, "-addr") and i + 1 < args.len) {
            i += 1;
            addr_spec = args[i];
        } else if (std.mem.eql(u8, arg, "-adb") and i + 1 < args.len) {
            i += 1;
            adb_path = args[i];
        } else if (std.mem.eql(u8, arg, "-game") and i + 1 < args.len) {
            i += 1;
            game_dir_opt = args[i];
        } else if (std.mem.eql(u8, arg, "-templates") and i + 1 < args.len) {
            i += 1;
            templates_opt = args[i];
        } else if (std.mem.eql(u8, arg, "-templates-fallback") and i + 1 < args.len) {
            i += 1;
            templates_fallback = args[i];
        } else if (std.mem.eql(u8, arg, "-ocr") and i + 1 < args.len) {
            i += 1;
            ocr_opt = args[i];
        } else if (std.mem.eql(u8, arg, "-flows") and i + 1 < args.len) {
            i += 1;
            flow_opt = args[i];
        } else if (std.mem.eql(u8, arg, "-token") and i + 1 < args.len) {
            i += 1;
            token = args[i];
        } else if (std.mem.eql(u8, arg, "-notify-config") and i + 1 < args.len) {
            i += 1;
            notify_config = args[i];
        } else if (std.mem.eql(u8, arg, "-log-file") and i + 1 < args.len) {
            i += 1;
            log_file = args[i];
        } else {
            std.debug.print("unknown or incomplete argument: {s}\n{s}", .{ arg, usage });
            return error.InvalidArgument;
        }
    }

    var templates_dir: []const u8 = templates_opt orelse "games/fgo/templates";
    var ocr_dir: []const u8 = ocr_opt orelse "assets/ocr";
    var flow_dir: []const u8 = flow_opt orelse "games/fgo/flows";
    if (game_dir_opt) |gd| {
        const gp = fgo.game_pack.load(arena, io, gd) catch |err| {
            std.debug.print("invalid game pack '{s}': {s}\n", .{ gd, @errorName(err) });
            return err;
        };
        templates_dir = templates_opt orelse gp.templates;
        flow_dir = flow_opt orelse gp.flows;
        ocr_dir = ocr_opt orelse gp.ocr;
        std.debug.print("[info] game pack {s} ({s}) templates={s} flows={s} ocr={s}\n", .{ gp.id, gp.display_name, templates_dir, flow_dir, ocr_dir });
    }

    const listen_addr = try parseListenAddr(addr_spec);

    // 60715 在 Windows 临时端口段内：被占就顺延到下一个，日志写明实际端口。
    var chosen_port = listen_addr.port;
    var server = listen_block: {
        var attempt: u32 = 0;
        while (attempt < 10) : (attempt += 1) {
            const p: u16 = @intCast(@as(u32, listen_addr.port) + attempt);
            var addr = makeIpAddress(listen_addr, p);
            if (addr.listen(io, .{ .reuse_address = true })) |srv| {
                chosen_port = p;
                break :listen_block srv;
            } else |err| {
                if (err != error.AddressInUse or attempt == 9) return err;
                std.debug.print("[warn] port {d} in use, trying next\n", .{p});
            }
        }
        unreachable;
    };
    defer server.deinit(io);

    std.debug.print("[info] fgo-server listening {s}:{d} (templates={s} ocr={s})\n", .{
        if (std.mem.eql(u8, addr_spec[0 .. std.mem.lastIndexOfScalar(u8, addr_spec, ':') orelse 0], "")) "0.0.0.0" else addr_spec[0 .. std.mem.lastIndexOfScalar(u8, addr_spec, ':') orelse 0],
        chosen_port,
        templates_dir,
        ocr_dir,
    });

    const page = std.heap.smp_allocator;
    var eng = engine_mod.Engine.init(page, io, adb_path, templates_dir);
    eng.setLogFile(log_file);
    eng.setTemplatesFallback(templates_fallback);
    eng.setFlowDir(flow_dir);
    eng.initOcr(ocr_dir);
    fgo_game.register(&eng);

    // 通知中枢：可插拔渠道（飞书为第一个实现），配置多类型时全部推送。
    var hub = notify_mod.Hub.init(page, io, &eng);
    hub.registerBuilder("feishu", notify_feishu.buildChannel);
    if (notify_config.len > 0) hub.setConfigPath(notify_config);
    notify_mod.global_hub = &hub;
    feishu_ws.hooks = .{
        .ptr = &eng,
        .status = hookStatus,
        .tasks = hookTasks,
        .start = hookStart,
        .stop = hookStop,
        .logs = hookLogs,
    };
    eng.attachLogSource(&hub);
    hub.start();
    eng.notify_hub = &hub;

    const cfg = http_server.Config{
        .engine = &eng,
        .token = token,
        .notify = &hub,
        .extensions = &.{fgo_game.http_extension},
    };

    while (true) {
        const stream = server.accept(io) catch continue;
        const ctx = page.create(http_server.ConnectionContext) catch {
            stream.socket.close(io);
            continue;
        };
        ctx.* = .{ .io = io, .stream = stream, .cfg = cfg };
        const th = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, http_server.handleConnection, .{ctx}) catch {
            page.destroy(ctx);
            stream.socket.close(io);
            continue;
        };
        th.detach();
    }
}

test "解析监听地址" {
    const a = try parseListenAddr("127.0.0.1:60715");
    try std.testing.expectEqual(@as(u16, 60715), a.port);
    try std.testing.expectEqualSlices(u8, &.{ 127, 0, 0, 1 }, &a.bytes);

    const b = try parseListenAddr(":60716");
    try std.testing.expectEqual(@as(u16, 60716), b.port);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0 }, &b.bytes);

    try std.testing.expectError(error.InvalidAddr, parseListenAddr("127.0.0.1"));
}
