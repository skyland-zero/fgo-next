//! automation-server 入口（FGO 游戏包 host）：参数解析 + 监听 + 每连接一线程。
//!
//! 默认监听 127.0.0.1:60715。60715 落在 Windows 临时端口段内，
//! 因此绑定被占时顺延尝试后续 9 个端口并在日志打出实际端口，
//! spawn 模式下 UI 靠解析这行日志（或探针回退）对齐地址；
//! 手动模式用 -addr 显式指定即可。

const std = @import("std");
const fgo = @import("neo_fgo");
const neo_fgo_game = @import("neo_fgo_game");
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
    if (n == 0) return alloc.dupe(u8, "（暂无日志）");
    const eng: *engine_mod.Engine = @ptrCast(@alignCast(ptr));
    var cursor: u64 = 0;
    var recent = std.ArrayList([]u8).empty;
    defer {
        for (recent.items) |m| alloc.free(m);
        recent.deinit(alloc);
    }
    var head: usize = 0;
    while (true) {
        const ev = (try eng.eventAfter(cursor, alloc)) orelse break;
        defer alloc.free(ev.data);
        cursor = ev.id;
        if (!std.mem.eql(u8, ev.event, "log")) continue;
        var parsed = std.json.parseFromSlice(std.json.Value, alloc, ev.data, .{}) catch continue;
        defer parsed.deinit();
        if (parsed.value != .object) continue;
        const msg = parsed.value.object.get("message") orelse continue;
        if (msg != .string) continue;
        const copy = try alloc.dupe(u8, msg.string);
        if (recent.items.len < n) {
            recent.append(alloc, copy) catch {
                alloc.free(copy);
                return error.OutOfMemory;
            };
        } else {
            alloc.free(recent.items[head]);
            recent.items[head] = copy;
            head = (head + 1) % n;
        }
    }
    if (recent.items.len == 0) return alloc.dupe(u8, "（暂无日志）");
    var lines = std.ArrayList(u8).empty;
    defer lines.deinit(alloc);
    var i: usize = 0;
    while (i < recent.items.len) : (i += 1) {
        const idx = if (recent.items.len < n) i else (head + i) % n;
        try lines.appendSlice(alloc, recent.items[idx]);
        try lines.append(alloc, '\n');
    }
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
    "automation-server (FGO game host)\n" ++
    "  -addr <host:port>   listen address (default {s})\n" ++
    "  -adb <path>         adb executable (default adb from PATH)\n" ++
    "  -game <dir>         game pack dir (default <install-dir>/games/fgo; dev fallback repo root; explicit flags override)\n" ++
    "  -templates <dir>    template dir (default <game-dir>/templates or game pack)\n" ++
    "  -templates-fallback <dir>  fallback template dir (optional)\n" ++
    "  -ocr <dir>          OCR model dir (default assets/ocr from game pack)\n" ++
    "  -flows <dir>        TS/JS flow dir (default <game-dir>/flows)\n" ++
    "  -token <token>      require X-Api-Token header\n" ++
    "  -notify-config <file>  notification config path (default <install-dir>/notify.json)\n" ++
    "  -log-file <file>    log file path (default <install-dir>/logs/automation-server.log; 10MB rotate, 3 backups)\n" ++
    "  -perf-dir <dir>     perf history dir (default <install-dir>/logs/perf)\n" ++
    "  -no-perf-monitor    disable perf sampling and history\n" ++
    "  -h, --help          show this help\n";

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    fgo.host.shrinkStdIoStack(init.io);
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
    var log_file: []const u8 = "";
    var perf_dir: []const u8 = "";
    var no_perf_monitor = false;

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
        } else if (std.mem.eql(u8, arg, "-perf-dir") and i + 1 < args.len) {
            i += 1;
            perf_dir = args[i];
        } else if (std.mem.eql(u8, arg, "-no-perf-monitor")) {
            no_perf_monitor = true;
        } else {
            std.debug.print("unknown or incomplete argument: {s}\n{s}", .{ arg, usage });
            return error.InvalidArgument;
        }
    }

    if (log_file.len == 0) {
        log_file = fgo.app_paths.dataSubPathAlloc(io, arena, &.{ "logs", "automation-server.log" }) catch "logs/automation-server.log";
    }
    if (perf_dir.len == 0) {
        perf_dir = fgo.app_paths.dataSubPathAlloc(io, arena, &.{ "logs", "perf" }) catch "logs/perf";
    }
    const game_dir = game_dir_opt orelse try fgo.host.defaultGameDirAlloc(arena, io);
    const resolved = fgo.host.resolveGame(arena, io, .{
        .game_dir = game_dir,
        .game_dir_explicit = game_dir_opt != null,
        .templates_opt = templates_opt,
        .ocr_opt = ocr_opt,
        .flow_opt = flow_opt,
        .default_templates = "games/fgo/templates",
        .default_flows = "games/fgo/flows",
        .default_ocr = "assets/ocr",
    }) catch |err| {
        std.debug.print("invalid game pack '{s}': {s}\n", .{ game_dir, @errorName(err) });
        return err;
    };
    const templates_dir = resolved.templates_dir;
    const ocr_dir = resolved.ocr_dir;
    const flow_dir = resolved.flow_dir;
    if (resolved.pack) |gp| {
        std.debug.print("[info] game pack {s} ({s}) templates={s} flows={s} ocr={s}\n", .{ gp.id, gp.display_name, templates_dir, flow_dir, ocr_dir });
    }

    // 先迁移旧数据到安装目录，保证 Engine.init 的 scheduler.json 首次读取就能看到迁移结果。
    fgo.app_paths.migrateLegacyData(arena, io, &.{});

    const listen_addr = try parseListenAddr(addr_spec);

    // 60715 在 Windows 临时端口段内：被占就顺延到下一个，日志写明实际端口。
    var chosen_port = listen_addr.port;
    var server = listen_block: {
        var attempt: u32 = 0;
        while (attempt < 10) : (attempt += 1) {
            const p_u32 = @as(u32, listen_addr.port) + attempt;
            if (p_u32 > std.math.maxInt(u16)) return error.AddressInUse;
            const p: u16 = @intCast(p_u32);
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

    std.debug.print("[info] automation-server listening {s}:{d} (templates={s} ocr={s})\n", .{
        if (std.mem.eql(u8, addr_spec[0 .. std.mem.lastIndexOfScalar(u8, addr_spec, ':') orelse 0], "")) "0.0.0.0" else addr_spec[0 .. std.mem.lastIndexOfScalar(u8, addr_spec, ':') orelse 0],
        chosen_port,
        templates_dir,
        ocr_dir,
    });

    const page = std.heap.smp_allocator;
    var eng = engine_mod.Engine.init(page, io, adb_path, templates_dir);
    eng.setLogFile(log_file);
    eng.setPerfDir(perf_dir);
    const perf_env = fgo.env.getAlloc(arena, "AUTOMATION_PERF_MONITOR");
    if (no_perf_monitor or (perf_env != null and std.mem.eql(u8, perf_env.?, "0"))) {
        eng.setPerfMonitorEnabled(false);
    }
    fgo.host.applyGamePack(arena, io, &eng, &resolved);
    eng.setTemplatesFallback(templates_fallback);
    var game_host = fgo.GameHost.init(&eng);
    neo_fgo_game.install(&game_host);
    // 引擎级定时排程工作线程（只在 automation-server 进程内运行，避免与 MCP 调试实例并发抢设备）。
    eng.startScheduler();

    // 通知中枢：可插拔渠道（飞书为第一个实现），配置多类型时全部推送。
    var hub = notify_mod.Hub.init(page, io, &eng);
    hub.registerBuilder("feishu", notify_feishu.buildChannel);
    hub.setRegistrar(notify_feishu.registrar());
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

    const updater_svc: ?*fgo.updater_service.Service = blk: {
        const svc = fgo.updater_service.Service.init(page, io) catch |err| {
            std.debug.print("[warn] updater init failed: {s}\n", .{@errorName(err)});
            break :blk null;
        };
        if (!svc.versionSnapshot().installed) {
            std.debug.print("[info] updater disabled: no version.json under {s}\n", .{svc.root_dir});
        }
        break :blk svc;
    };
    const extensions = [_]fgo.http_extension.Extension{
        neo_fgo_game.http_extension,
        fgo.updater_http_routes.extension,
    };
    const cfg = http_server.Config{
        .engine = &eng,
        .token = token,
        .notify = &hub,
        .updater = updater_svc,
        .extensions = &extensions,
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

test "hookLogs 返回最新 N 条且按时间正序" {
    const alloc = std.testing.allocator;
    const io = std.testing.io;
    var eng = engine_mod.Engine.init(alloc, io, "adb", "test-fixtures/templates");
    defer eng.deinit();
    eng.publishLog("info", "L1");
    eng.publishLog("info", "L2");
    eng.publishLog("info", "L3");
    eng.publishLog("info", "L4");
    const last2 = try hookLogs(&eng, alloc, 2);
    defer alloc.free(last2);
    try std.testing.expectEqualStrings("L3\nL4\n", last2);
    const zero = try hookLogs(&eng, alloc, 0);
    defer alloc.free(zero);
    try std.testing.expectEqualStrings("（暂无日志）", zero);
}
