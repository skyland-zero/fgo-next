//! fgo-mcp 入口：stdio MCP 服务器，供 AI 助手调试自动化任务。
//!
//! 与 fgo-server 共用 fgo_next 模块（同一套设备通道/模板/OCR/任务），但只走
//! stdio JSON-RPC，不占 HTTP 端口。诊断信息走 stderr，stdout 只出协议帧。

const std = @import("std");
const fgo = @import("fgo_next");
const fgo_game = @import("fgo_game");
const mcp = fgo.mcp;

const usage =
    "fgo-mcp - MCP (stdio) tools for fgo-next\n" ++
    "  -adb <path>                 adb executable (default adb from PATH)\n" ++
    "  -game <dir>                 game pack dir (game.json: templates/flows/ocr; explicit flags override)\n" ++
    "  -templates <dir>            template dir (default games/fgo/templates or game pack)\n" ++
    "  -templates-fallback <dir>   fallback template dir (optional)\n" ++
    "  -ocr <dir>                  OCR model dir (default assets/ocr)\n" ++
    "  -flows <dir>                TS/JS flow dir (default games/fgo/flows)\n" ++
    "  -screenshot-dir <dir>       screenshot output dir (default debug/mcp)\n" ++
    "  -device <serial>            auto-connect on startup (optional)\n" ++
    "  -log-file <file>            log file path (default logs/fgo-mcp.log)\n" ++
    "  -h, --help                  show this help\n";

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

    var adb_path: []const u8 = "adb";
    var templates_opt: ?[]const u8 = null;
    var templates_fallback: []const u8 = "";
    var ocr_opt: ?[]const u8 = null;
    var flow_opt: ?[]const u8 = null;
    var game_dir_opt: ?[]const u8 = null;
    var screenshot_dir: []const u8 = "debug/mcp";
    var auto_connect: []const u8 = "";
    var log_file: []const u8 = "logs/fgo-mcp.log";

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

    const alloc = std.heap.smp_allocator;
    var eng = fgo.engine.Engine.init(alloc, io, adb_path, templates_dir);
    defer eng.deinit();
    eng.setLogFile(log_file);
    eng.setTemplatesFallback(templates_fallback);
    eng.setFlowDir(flow_dir);
    eng.initOcr(ocr_dir);
    fgo_game.register(&eng);

    if (auto_connect.len > 0) {
        eng.connect(auto_connect) catch {
            std.debug.print("[warn] auto-connect {s} failed: {s}\n", .{ auto_connect, eng.lastErrorDup(alloc) catch "unknown" });
        };
    }

    var hub = fgo.notify.Hub.init(alloc, io, &eng);
    hub.registerBuilder("feishu", fgo.notify_feishu.buildChannel);
    eng.attachLogSource(&hub);
    hub.start();
    defer hub.deinit();
    eng.notify_hub = &hub;

    try mcp.run(&eng, io, alloc, screenshot_dir, &hub, &.{fgo_game.mcp_extension});
}
