//! automation-mcp 入口（FGO 游戏包 host）：stdio MCP 服务器，供 AI 助手调试自动化任务。
//!
//! 与 automation-server 共用 neo_fgo 模块（同一套设备通道/模板/OCR/任务），但只走
//! stdio JSON-RPC，不占 HTTP 端口。诊断信息走 stderr，stdout 只出协议帧。

const std = @import("std");
const fgo = @import("neo_fgo");
const neo_fgo_game = @import("neo_fgo_game");
const mcp = fgo.mcp;

const usage =
    "automation-mcp - MCP (stdio) tools for automation (FGO game host)\n" ++
    "  -adb <path>                 adb executable (default adb from PATH)\n" ++
    "  -game <dir>                 game pack dir (default <install-dir>/games/fgo; dev fallback repo root; explicit flags override)\n" ++
    "  -templates <dir>            template dir (default <game-dir>/templates or game pack)\n" ++
    "  -templates-fallback <dir>   fallback template dir (optional)\n" ++
    "  -ocr <dir>                  OCR model dir (default assets/ocr from game pack)\n" ++
    "  -flows <dir>                TS/JS flow dir (default <game-dir>/flows)\n" ++
    "  -screenshot-dir <dir>       screenshot output dir (default <install-dir>/debug/mcp)\n" ++
    "  -device <serial>            auto-connect on startup (optional)\n" ++
    "  -log-file <file>            log file path (default <install-dir>/logs/automation-mcp.log)\n" ++
    "  -perf-dir <dir>             perf history dir (default <install-dir>/logs/perf)\n" ++
    "  -no-perf-monitor           disable perf sampling and history\n" ++
    "  -h, --help                  show this help\n";

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    fgo.host.shrinkStdIoStack(init.io);
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);

    var adb_path: []const u8 = "adb";
    var templates_opt: ?[]const u8 = null;
    var templates_fallback: []const u8 = "";
    var ocr_opt: ?[]const u8 = null;
    var flow_opt: ?[]const u8 = null;
    var game_dir_opt: ?[]const u8 = null;
    var screenshot_dir: []const u8 = "";
    var auto_connect: []const u8 = "";
    var log_file: []const u8 = "";
    var perf_dir: []const u8 = "";
    var no_perf_monitor = false;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            std.debug.print(usage, .{});
            return;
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
        } else if (std.mem.eql(u8, arg, "-screenshot-dir") and i + 1 < args.len) {
            i += 1;
            screenshot_dir = args[i];
        } else if (std.mem.eql(u8, arg, "-device") and i + 1 < args.len) {
            i += 1;
            auto_connect = args[i];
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

    if (screenshot_dir.len == 0) {
        screenshot_dir = fgo.app_paths.dataSubPathAlloc(io, arena, &.{ "debug", "mcp" }) catch "debug/mcp";
    }
    if (log_file.len == 0) {
        log_file = fgo.app_paths.dataSubPathAlloc(io, arena, &.{ "logs", "automation-mcp.log" }) catch "logs/automation-mcp.log";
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

    const alloc = std.heap.smp_allocator;
    var eng = fgo.engine.Engine.init(alloc, io, adb_path, templates_dir);
    defer eng.deinit();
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

    var hub = fgo.notify.Hub.init(alloc, io, &eng);
    hub.registerBuilder("feishu", fgo.notify_feishu.buildChannel);
    eng.attachLogSource(&hub);
    hub.start();
    defer hub.deinit();
    eng.notify_hub = &hub;
    defer eng.notify_hub = null;
    // LIFO：先停任务（仍可安全发收尾通知）→ 置空 notify_hub → 销毁 hub → 销毁 eng。
    defer eng.stopTask();

    if (auto_connect.len > 0) {
        eng.connect(auto_connect) catch {
            const msg = eng.lastErrorDup(alloc) catch null;
            defer if (msg) |m| alloc.free(m);
            std.debug.print("[warn] auto-connect {s} failed: {s}\n", .{ auto_connect, msg orelse "unknown" });
        };
    }

    try mcp.run(&eng, io, alloc, screenshot_dir, &hub, &.{neo_fgo_game.mcp_extension});
}
