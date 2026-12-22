//! Lua 任务离线冒烟工具（无需连接设备）：构造最小 Context 直接调 lua_engine.
//!
//! 用法：
//!   zig build lua-smoke -- --task spike_demo --opts "{\"steps\":2,\"sleep_ms\":10}"
//!   zig build lua-smoke -- --task spike_demo --opts "{\"steps\":50,\"sleep_ms\":50}" --cancel-ms 30
//!   zig build lua-smoke -- --task spike_demo --opts "{\"mode\":\"cancel\"}" --expect cancelled
//!   zig build lua-smoke -- --root <tmp_root> --task <id> --opts "{}" --reload-ms 50 --reload-src <new_chunk.lua>

const std = @import("std");
const fgo = @import("neo_fgo");
const neo_fgo_game = @import("neo_fgo_game");
const core = neo_fgo_game.core;

const LogState = struct { verbose: bool = false };

fn logFn(ptr: *anyopaque, level: []const u8, msg: []const u8) void {
    const st: *LogState = @ptrCast(@alignCast(ptr));
    if (!st.verbose and (std.mem.eql(u8, level, "debug") or std.mem.eql(u8, level, "trace"))) return;
    std.debug.print("[{s}] {s}\n", .{ level, msg });
}

const CancelArgs = struct {
    token: *fgo.context.CancelToken,
    io: std.Io,
    delay_ms: u64,
};

fn cancelThread(args: CancelArgs) void {
    args.io.sleep(std.Io.Duration.fromMilliseconds(@intCast(args.delay_ms)), .awake) catch {};
    args.token.cancel(args.io);
}

const ReloadArgs = struct {
    io: std.Io,
    delay_ms: u64,
    src_path: []const u8,
    dest_path: []const u8,
};

fn reloadThread(args: ReloadArgs) void {
    args.io.sleep(std.Io.Duration.fromMilliseconds(@intCast(args.delay_ms)), .awake) catch {};
    const alloc = std.heap.page_allocator;
    const bytes = std.Io.Dir.cwd().readFileAlloc(args.io, args.src_path, alloc, .limited(4 * 1024 * 1024)) catch |err| {
        std.debug.print("[lua-smoke] reload 读取失败: {s} ({s})\n", .{ args.src_path, @errorName(err) });
        return;
    };
    defer alloc.free(bytes);
    const tmp = std.fmt.allocPrint(alloc, "{s}.tmp", .{args.dest_path}) catch return;
    defer alloc.free(tmp);
    std.Io.Dir.cwd().writeFile(args.io, .{ .sub_path = tmp, .data = bytes }) catch |err| {
        std.debug.print("[lua-smoke] reload 写入临时文件失败: {s}\n", .{@errorName(err)});
        return;
    };
    std.Io.Dir.cwd().rename(tmp, std.Io.Dir.cwd(), args.dest_path, args.io) catch |err| {
        std.debug.print("[lua-smoke] reload 替换失败: {s}\n", .{@errorName(err)});
    };
}

fn parseOutcome(s: []const u8) ?core.lua_engine.Outcome {
    if (std.mem.eql(u8, s, "done")) return .done;
    if (std.mem.eql(u8, s, "failed")) return .failed;
    if (std.mem.eql(u8, s, "cancelled")) return .cancelled;
    if (std.mem.eql(u8, s, "fault")) return .fault;
    return null;
}

pub fn main(init: std.process.Init) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = init.io;
    fgo.host.shrinkStdIoStack(io);
    const args = try init.minimal.args.toSlice(alloc);

    var task_id: []const u8 = "spike_demo";
    var lua_root: []const u8 = "games/fgo";
    var opts_json: []const u8 = "{\"steps\":2,\"sleep_ms\":10}";
    var cancel_ms: u64 = 0;
    var reload_ms: u64 = 0;
    var reload_src: []const u8 = "";
    var expect_s: []const u8 = "";
    var scan_only = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--scan")) {
            scan_only = true;
        } else if (std.mem.eql(u8, args[i], "--task") and i + 1 < args.len) {
            i += 1;
            task_id = args[i];
        } else if (std.mem.eql(u8, args[i], "--root") and i + 1 < args.len) {
            i += 1;
            lua_root = args[i];
        } else if (std.mem.eql(u8, args[i], "--opts") and i + 1 < args.len) {
            i += 1;
            opts_json = args[i];
        } else if (std.mem.eql(u8, args[i], "--expect") and i + 1 < args.len) {
            i += 1;
            expect_s = args[i];
        } else if (std.mem.eql(u8, args[i], "--cancel-ms") and i + 1 < args.len) {
            i += 1;
            cancel_ms = std.fmt.parseInt(u64, args[i], 10) catch {
                std.debug.print("[lua-smoke] --cancel-ms 非法: {s}\n", .{args[i]});
                std.process.exit(2);
            };
        } else if (std.mem.eql(u8, args[i], "--reload-ms") and i + 1 < args.len) {
            i += 1;
            reload_ms = std.fmt.parseInt(u64, args[i], 10) catch {
                std.debug.print("[lua-smoke] --reload-ms 非法: {s}\n", .{args[i]});
                std.process.exit(2);
            };
        } else if (std.mem.eql(u8, args[i], "--reload-src") and i + 1 < args.len) {
            i += 1;
            reload_src = args[i];
        } else {
            std.debug.print("[lua-smoke] 未知参数: {s}\n", .{args[i]});
            std.process.exit(2);
        }
    }
    if (reload_ms > 0 and reload_src.len == 0) {
        std.debug.print("[lua-smoke] --reload-ms 需要配合 --reload-src\n", .{});
        std.process.exit(2);
    }
    if (scan_only) {
        const defs = try core.lua_engine.scanTaskDefs(alloc, io, lua_root);
        for (defs) |def| {
            std.debug.print("[scan] id={s} name={s} phase={s} options={d}\n", .{ def.id, def.name, def.phase, def.options.len });
        }
        if (defs.len == 0) std.process.exit(1);
        return;
    }
    var expected: core.lua_engine.Outcome = if (cancel_ms > 0) .cancelled else .done;
    if (expect_s.len > 0) {
        expected = parseOutcome(expect_s) orelse {
            std.debug.print("[lua-smoke] --expect 非法: {s}\n", .{expect_s});
            std.process.exit(2);
        };
    }

    var log_state = LogState{};
    var token: fgo.context.CancelToken = .{};
    var ctx = fgo.context.Context.init(.{
        .allocator = alloc,
        .io = io,
        .token = &token,
        .log_fn = logFn,
        .log_ptr = @ptrCast(&log_state),
    });
    defer ctx.deinit();

    var cancel_thread: ?std.Thread = null;
    if (cancel_ms > 0) {
        cancel_thread = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, cancelThread, .{CancelArgs{
            .token = &token,
            .io = io,
            .delay_ms = cancel_ms,
        }}) catch null;
    }
    var reload_thread: ?std.Thread = null;
    if (reload_ms > 0) {
        const dest = try std.fmt.allocPrint(alloc, "{s}/{s}/dist/{s}.lua", .{ lua_root, task_id, task_id });
        reload_thread = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, reloadThread, .{ReloadArgs{
            .io = io,
            .delay_ms = reload_ms,
            .src_path = reload_src,
            .dest_path = dest,
        }}) catch null;
    }
    const outcome = core.lua_engine.runTask(&ctx, lua_root, task_id, opts_json);
    if (reload_thread) |th| th.join();
    if (cancel_thread) |th| th.join();

    std.debug.print("[lua-smoke] task={s} outcome={s} expected={s}\n", .{ task_id, @tagName(outcome), @tagName(expected) });
    if (outcome != expected) std.process.exit(1);
}
