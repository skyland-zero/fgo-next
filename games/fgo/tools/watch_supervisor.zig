//! 守护进程：监控 interlude_watch 异常退出时自动拉起；正常退出（STOP_INTERLUDE）则停止。
//!
//! 用法：zig build watch-supervisor

const std = @import("std");
const tc = @import("tool_common.zig");

const Log = struct {
    alloc: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
    mutex: std.Io.Mutex = .init,
    file: std.Io.File,
    size: u64,

    fn init(alloc: std.mem.Allocator, io: std.Io, path: []const u8) !Log {
        if (std.fs.path.dirname(path)) |dir| {
            if (dir.len > 0) try std.Io.Dir.cwd().createDirPath(io, dir);
        }
        const file = try std.Io.Dir.cwd().createFile(io, path, .{ .truncate = false });
        const size = file.length(io) catch 0;
        return .{ .alloc = alloc, .io = io, .path = path, .file = file, .size = size };
    }

    fn append(self: *Log, comptime fmt: []const u8, args: anytype) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const ts = tc.logTs(self.alloc, tc.nowEpochSeconds(self.io)) catch return;
        defer self.alloc.free(ts);
        const body = std.fmt.allocPrint(self.alloc, fmt, args) catch return;
        defer self.alloc.free(body);
        const line = std.fmt.allocPrint(self.alloc, "{s} {s}\n", .{ ts, body }) catch return;
        defer self.alloc.free(line);
        self.file.writePositionalAll(self.io, line, self.size) catch return;
        self.size += line.len;
    }
};

const ReaderArgs = struct {
    alloc: std.mem.Allocator,
    io: std.Io,
    file: std.Io.File,
    log: *Log,
    prefix: []const u8,
};

fn readerMain(args: ReaderArgs) void {
    const buf = args.alloc.alloc(u8, 64 * 1024) catch return;
    defer args.alloc.free(buf);
    var reader = args.file.reader(args.io, buf);
    while (true) {
        const raw = reader.interface.takeDelimiter('\n') catch break orelse break;
        const trimmed = std.mem.trim(u8, raw, " \t\r\n");
        if (trimmed.len > 0) args.log.append("{s}{s}", .{ args.prefix, trimmed });
    }
}

fn resolveWatcher(init: std.process.Init, alloc: std.mem.Allocator, io: std.Io) ![]const u8 {
    if (tc.envGet(init, "AUTOMATION_WATCH_EXE")) |p| return p;
    const exe_path = try std.process.executablePathAlloc(io, alloc);
    if (std.fs.path.dirname(exe_path)) |dir| {
        const candidate = try std.fs.path.join(alloc, &.{ dir, "automation-interlude-watch.exe" });
        if (tc.fileExists(io, candidate)) return candidate;
    }
    return "zig-out/bin/automation-interlude-watch.exe";
}

pub fn main(init: std.process.Init) !void {
    const alloc = std.heap.smp_allocator;
    const io = init.io;
    const root = try std.process.currentPathAlloc(io, alloc);
    const watch_exe = try resolveWatcher(init, alloc, io);
    const log_path = "debug/watch_supervisor.log";
    const watch_log = "debug/interlude_watch.log";

    var log = try Log.init(alloc, io, log_path);
    defer log.file.close(io);

    var restarts: usize = 0;
    while (true) {
        var child = std.process.spawn(io, .{
            .argv = &.{
                watch_exe,
                "--max-minutes=720",
                "--interval=5",
                "--screenshot-every=30",
                "--stall-seconds=75",
            },
            .cwd = .{ .path = root },
            .stdin = .ignore,
            .stdout = .pipe,
            .stderr = .pipe,
            .create_no_window = true,
        }) catch |err| {
            log.append("supervisor: spawn failed: {s}", .{@errorName(err)});
            return err;
        };

        const pid_txt: []const u8 = if (child.id) |id| blk: {
            if (@TypeOf(id) == std.os.windows.HANDLE) {
                break :blk try std.fmt.allocPrint(alloc, "{d}", .{@intFromPtr(id)});
            }
            break :blk try std.fmt.allocPrint(alloc, "{d}", .{id});
        } else "unknown";
        defer if (child.id != null) alloc.free(pid_txt);
        log.append("supervisor: started watch pid={s} restarts={d}", .{ pid_txt, restarts });

        const out_thread = if (child.stdout) |out_file|
            try std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, readerMain, .{ReaderArgs{
                .alloc = alloc,
                .io = io,
                .file = out_file,
                .log = &log,
                .prefix = "watch: ",
            }})
        else
            null;
        const err_thread = if (child.stderr) |err_file|
            try std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, readerMain, .{ReaderArgs{
                .alloc = alloc,
                .io = io,
                .file = err_file,
                .log = &log,
                .prefix = "watch-err: ",
            }})
        else
            null;

        const term = child.wait(io) catch |err| {
            log.append("supervisor: wait failed: {s}", .{@errorName(err)});
            return err;
        };
        if (out_thread) |t| t.join();
        if (err_thread) |t| t.join();

        switch (term) {
            .exited => |code| {
                log.append("supervisor: watch exited code={d} signal=null", .{code});
                if (code == 0) {
                    log.append("supervisor: normal stop, exit", .{});
                    return;
                }
            },
            .signal => |sig| {
                log.append("supervisor: watch exited code=null signal={d}", .{sig});
                log.append("supervisor: normal stop, exit", .{});
                return;
            },
            else => {
                log.append("supervisor: watch exited code=null signal=unknown", .{});
                log.append("supervisor: normal stop, exit", .{});
                return;
            },
        }

        const crash_path = try std.fmt.allocPrint(alloc, "debug/interlude_watch.crash-{d}.log", .{tc.nowEpochMs(io)});
        defer alloc.free(crash_path);
        tc.copyFile(io, watch_log, crash_path) catch {};
        restarts += 1;
        tc.sleepMs(io, 5000);
    }
}
