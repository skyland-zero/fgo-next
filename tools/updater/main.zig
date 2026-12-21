//! automation-updater.exe — apply staged updates and uninstall NEO · FGO.
//! GUI subsystem Win32 progress window; supports --quiet.

const std = @import("std");
const win = @import("tool_common").win32;
const fsops = @import("tool_common").fsops;

const APP_NAME = "NEO · FGO";
const UI_EXE_NAME = "NEO · FGO.exe";

const Mode = enum { apply, uninstall };

const Options = struct {
    mode: Mode = .apply,
    plan_path: []const u8 = "",
    root: []const u8 = "",
    quiet: bool = false,
    purge: bool = false,
    from_temp: bool = false,
};

const Plan = struct {
    version: []const u8,
    build: u64,
    install_root: []const u8,
    stage_dir: []const u8,
    mode: []const u8,
    remove_list: []const []const u8,
    relaunch: ?[]const u8,
};

const Globals = struct {
    var io: std.Io = undefined;
    var alloc: std.mem.Allocator = undefined;
    var opts: Options = .{};
    var plan: ?Plan = null;
    var hwnd: ?win.HWND = null;
    var mode_label: []const u8 = "更新";
    var status_mu: std.Io.Mutex = .init;
    var status_buf: [512]u8 = undefined;
    var status_len: usize = 0;
    var percent: std.atomic.Value(u32) = .init(0);
    var done: std.atomic.Value(bool) = .init(false);
    var failed: bool = false;
    var fail_msg: []const u8 = "";
};

fn setStatus(io: std.Io, text: []const u8, pct: u32) void {
    Globals.status_mu.lockUncancelable(io);
    const n = @min(text.len, Globals.status_buf.len);
    @memcpy(Globals.status_buf[0..n], text[0..n]);
    Globals.status_len = n;
    Globals.status_mu.unlock(io);
    Globals.percent.store(pct, .release);
    if (Globals.hwnd) |h| {
        _ = win.PostMessageW(h, win.WM_APP + 1, @intCast(pct), 0);
    }
}

fn logLine(msg: []const u8) void {
    const root = if (Globals.plan) |p| p.install_root else Globals.opts.root;
    if (root.len == 0) return;
    const path = std.fs.path.join(Globals.alloc, &.{ root, "logs", "updater.log" }) catch return;
    defer Globals.alloc.free(path);
    fsops.appendLog(Globals.alloc, Globals.io, path, msg);
}

fn fail(io: std.Io, alloc: std.mem.Allocator, comptime fmt: []const u8, args: anytype) void {
    _ = io;
    const msg = std.fmt.allocPrint(alloc, fmt, args) catch "updater failed";
    Globals.failed = true;
    Globals.fail_msg = msg;
    Globals.done.store(true, .release);
    logLine(msg);
    if (Globals.hwnd) |h| _ = win.PostMessageW(h, win.WM_APP + 2, 0, 0);
}

fn finishOk(io: std.Io, alloc: std.mem.Allocator) void {
    _ = io;
    _ = alloc;
    Globals.failed = false;
    Globals.fail_msg = "";
    Globals.done.store(true, .release);
    if (Globals.hwnd) |h| _ = win.PostMessageW(h, win.WM_APP + 2, 1, 0);
}

fn startedFromTemp(exe_path: []const u8) bool {
    var buf: [512]u16 = undefined;
    const n = win.GetTempPathW(buf.len, &buf);
    if (n == 0 or n > buf.len) return false;
    const temp = std.unicode.utf16LeToUtf8Alloc(std.heap.page_allocator, buf[0..n]) catch return false;
    defer std.heap.page_allocator.free(temp);
    return std.ascii.startsWithIgnoreCase(exe_path, temp);
}

fn buildRelaunchArgs(alloc: std.mem.Allocator, args: []const []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    if (args.len > 1) try out.appendSlice(alloc, args[1]);
    var i: usize = 2;
    while (i < args.len) : (i += 1) {
        try out.append(alloc, ' ');
        try out.append(alloc, '"');
        for (args[i]) |ch| {
            if (ch == '"') try out.append(alloc, '\\');
            try out.append(alloc, ch);
        }
        try out.append(alloc, '"');
    }
    return out.toOwnedSlice(alloc);
}

/// Copies this exe into %TEMP% and relaunches it with the same arguments so that the
/// original file (inside <root>\bin) is not locked while applying/uninstalling.
fn relocateToTemp(io: std.Io, alloc: std.mem.Allocator, args: []const []const u8) !void {
    const self_path = try win.selfExePath(alloc);
    defer alloc.free(self_path);
    var tbuf: [512]u16 = undefined;
    const n = win.GetTempPathW(tbuf.len, &tbuf);
    if (n == 0 or n > tbuf.len) return error.NoTempDir;
    const temp = try std.unicode.utf16LeToUtf8Alloc(alloc, tbuf[0..n]);
    defer alloc.free(temp);
    const pid = win.GetCurrentProcessId();
    const temp_exe = try std.fmt.allocPrint(alloc, "{s}neo-fgo-updater-{d}.exe", .{ temp, pid });
    defer alloc.free(temp_exe);
    std.Io.Dir.cwd().createDirPath(io, temp) catch {};
    try fsops.copyFileStream(io, self_path, temp_exe);
    const flags = try buildRelaunchArgs(alloc, args);
    defer alloc.free(flags);
    const full_args = try std.fmt.allocPrint(alloc, "{s} --from-temp", .{flags});
    defer alloc.free(full_args);
    logLine("relocated updater to temp");
    if (!win.shellExecute(alloc, temp_exe, full_args, null)) {
        // Fallback: continue in place (works for delta updates and non-full replacements).
        std.debug.print("relocate failed; continuing in place\n", .{});
    }
}

fn parsePlan(alloc: std.mem.Allocator, io: std.Io, path: []const u8) !Plan {
    const data = try std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(4 * 1024 * 1024));
    const parsed = try std.json.parseFromSlice(std.json.Value, alloc, data, .{});
    if (parsed.value != .object) return error.InvalidPlan;
    const obj = parsed.value.object;
    const version = if (obj.get("version")) |v| switch (v) {
        .string => |s| s,
        else => return error.InvalidPlan,
    } else return error.InvalidPlan;
    var build: u64 = 0;
    if (obj.get("build")) |bv| switch (bv) {
        .integer => |n| if (n >= 0) {
            build = @intCast(n);
        },
        else => {},
    };
    const root = if (obj.get("install_root")) |v| switch (v) {
        .string => |s| s,
        else => return error.InvalidPlan,
    } else return error.InvalidPlan;
    const stage = if (obj.get("stage_dir")) |v| switch (v) {
        .string => |s| s,
        else => return error.InvalidPlan,
    } else return error.InvalidPlan;
    const mode_s = if (obj.get("mode")) |v| switch (v) {
        .string => |s| s,
        else => "delta",
    } else "delta";
    var rel: std.ArrayList([]const u8) = .empty;
    if (obj.get("remove_list")) |rv| switch (rv) {
        .array => |arr| {
            for (arr.items) |it| switch (it) {
                .string => |s| try rel.append(alloc, s),
                else => {},
            };
        },
        else => {},
    };
    const relaunch = if (obj.get("relaunch")) |v| switch (v) {
        .string => |s| s,
        else => null,
    } else null;
    return .{
        .version = version,
        .build = build,
        .install_root = root,
        .stage_dir = stage,
        .mode = mode_s,
        .remove_list = try rel.toOwnedSlice(alloc),
        .relaunch = relaunch,
    };
}

fn isProgramDir(name: []const u8) bool {
    return std.mem.eql(u8, name, "nsh") or std.mem.eql(u8, name, "bin") or
        std.mem.eql(u8, name, "assets") or std.mem.eql(u8, name, "games");
}

fn isProgramRootFile(name: []const u8) bool {
    if (std.mem.eql(u8, name, "version.json") or std.mem.eql(u8, name, "install.json") or
        std.mem.eql(u8, name, "LICENSE")) return true;
    return std.mem.endsWith(u8, name, ".exe") or std.mem.endsWith(u8, name, ".dll") or
        std.mem.endsWith(u8, name, ".md") or std.mem.endsWith(u8, name, ".txt") or
        std.mem.endsWith(u8, name, ".cmd");
}

fn isPreservedRootName(name: []const u8) bool {
    return std.mem.eql(u8, name, "logs") or std.mem.eql(u8, name, "debug") or
        std.mem.eql(u8, name, "updates") or std.mem.eql(u8, name, "features") or
        std.mem.endsWith(u8, name, ".json") or std.mem.endsWith(u8, name, ".log");
}

fn backupOne(io: std.Io, alloc: std.mem.Allocator, root: []const u8, backup: []const u8, rel: []const u8) !void {
    const native = try fsops.toNativePath(alloc, rel);
    defer alloc.free(native);
    const src = try std.fs.path.join(alloc, &.{ root, native });
    defer alloc.free(src);
    if (!fsops.exists(io, src)) return;
    const dst = try std.fs.path.join(alloc, &.{ backup, native });
    defer alloc.free(dst);
    // If a parent dir was already moved to backup, src is gone.
    try fsops.movePath(io, src, dst);
}

fn restoreBackup(io: std.Io, alloc: std.mem.Allocator, root: []const u8, backup: []const u8) void {
    var files = fsops.listFilesRecursive(alloc, io, backup) catch return;
    defer {
        for (files.items) |p| alloc.free(p);
        files.deinit(alloc);
    }
    for (files.items) |rel| {
        const native = fsops.toNativePath(alloc, rel) catch continue;
        defer alloc.free(native);
        const src = std.fs.path.join(alloc, &.{ backup, native }) catch continue;
        defer alloc.free(src);
        const dst = std.fs.path.join(alloc, &.{ root, native }) catch continue;
        defer alloc.free(dst);
        fsops.movePath(io, src, dst) catch {};
    }
}

fn writeInstallJson(io: std.Io, alloc: std.mem.Allocator, root: []const u8, plan: *const Plan) !void {
    const path = try std.fs.path.join(alloc, &.{ root, "install.json" });
    defer alloc.free(path);
    var aw: std.Io.Writer.Allocating = .init(alloc);
    defer aw.deinit();
    try std.json.Stringify.value(.{
        .version = plan.version,
        .build = plan.build,
        .root = root,
    }, .{}, &aw.writer);
    try aw.writer.writeByte('\n');
    const f = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer f.close(io);
    try f.writeStreamingAll(io, aw.written());
}

fn writeStatusFile(io: std.Io, alloc: std.mem.Allocator, root: []const u8, ok: bool, version: []const u8, err_msg: []const u8) void {
    const dir = std.fs.path.join(alloc, &.{ root, "updates" }) catch return;
    defer alloc.free(dir);
    std.Io.Dir.cwd().createDirPath(io, dir) catch return;
    const path = std.fs.path.join(alloc, &.{ dir, "last_status.json" }) catch return;
    defer alloc.free(path);
    var aw: std.Io.Writer.Allocating = .init(alloc);
    defer aw.deinit();
    std.json.Stringify.value(.{
        .ok = ok,
        .version = version,
        .@"error" = err_msg,
    }, .{}, &aw.writer) catch return;
    aw.writer.writeByte('\n') catch {};
    const f = std.Io.Dir.cwd().createFile(io, path, .{}) catch return;
    defer f.close(io);
    f.writeStreamingAll(io, aw.written()) catch {};
}

fn applyUpdate(io: std.Io, alloc: std.mem.Allocator, plan: *const Plan) void {
    const root = plan.install_root;
    setStatus(io, "正在等待应用退出…", 2);
    if (!win.waitProcessesGone(alloc, root, 8000)) {
        setStatus(io, "正在结束占用中的进程…", 5);
        win.terminateProcessesUnderRoot(alloc, root);
    }
    logLine("apply: processes stopped");

    const job_id = std.fmt.allocPrint(alloc, "{d}-{d}", .{ win.GetCurrentProcessId(), std.Io.Timestamp.now(io, .real).toSeconds() }) catch "job";
    const backup = std.fs.path.join(alloc, &.{ root, "updates", "backup", job_id }) catch {
        fail(io, alloc, "无法创建备份目录", .{});
        return;
    };
    std.Io.Dir.cwd().createDirPath(io, backup) catch |err| {
        fail(io, alloc, "无法创建备份目录: {s}", .{@errorName(err)});
        return;
    };

    var applied: std.ArrayList([]u8) = .empty;
    defer {
        for (applied.items) |p| alloc.free(p);
        applied.deinit(alloc);
    }
    const is_full = std.mem.eql(u8, plan.mode, "full");

    applyBody(io, alloc, plan, root, backup, is_full, &applied) catch |err| {
        const msg = std.fmt.allocPrint(alloc, "更新失败（{s}），正在回滚", .{@errorName(err)}) catch "更新失败";
        setStatus(io, msg, 100);
        // rollback: delete newly applied paths, restore backup.
        for (applied.items) |rel| {
            const native = fsops.toNativePath(alloc, rel) catch continue;
            defer alloc.free(native);
            const full = std.fs.path.join(alloc, &.{ root, native }) catch continue;
            defer alloc.free(full);
            fsops.removePath(io, full);
        }
        restoreBackup(io, alloc, root, backup);
        fsops.removePath(io, backup);
        writeStatusFile(io, alloc, root, false, plan.version, msg);
        fail(io, alloc, "{s}: {s}", .{ msg, @errorName(err) });
        relaunchApp(alloc, root, plan.relaunch);
        return;
    };

    fsops.removePath(io, backup);
    fsops.removePath(io, plan.stage_dir);
    writeStatusFile(io, alloc, root, true, plan.version, "");
    logLine("apply: success");
    setStatus(io, "更新完成，正在启动新版本…", 100);
    finishOk(io, alloc);
    relaunchApp(alloc, root, plan.relaunch);
}

fn relaunchApp(alloc: std.mem.Allocator, root: []const u8, relaunch: ?[]const u8) void {
    const rel = if (relaunch) |r| (if (r.len > 0) r else UI_EXE_NAME) else UI_EXE_NAME;
    const exe = std.fs.path.join(alloc, &.{ root, rel }) catch return;
    defer alloc.free(exe);
    if (fsops.exists(Globals.io, exe)) {
        _ = win.shellExecute(alloc, exe, null, root);
    }
}

fn applyBody(io: std.Io, alloc: std.mem.Allocator, plan: *const Plan, root: []const u8, backup: []const u8, is_full: bool, applied: *std.ArrayList([]u8)) !void {
    setStatus(io, "正在准备更新…", 8);
    // 1. Full package: move old program entries aside first.
    if (is_full) {
        var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
        var names: std.ArrayList([]u8) = .empty;
        defer {
            for (names.items) |n| alloc.free(n);
            names.deinit(alloc);
        }
        {
            defer dir.close(io);
            var it = dir.iterate();
            while (try it.next(io)) |entry| {
                if (entry.kind == .file and isProgramRootFile(entry.name)) {
                    try names.append(alloc, try alloc.dupe(u8, entry.name));
                } else if (entry.kind == .directory and isProgramDir(entry.name)) {
                    try names.append(alloc, try alloc.dupe(u8, entry.name));
                }
            }
        }
        for (names.items) |name| {
            const src = try std.fs.path.join(alloc, &.{ root, name });
            defer alloc.free(src);
            const dst = try std.fs.path.join(alloc, &.{ backup, name });
            defer alloc.free(dst);
            if (fsops.exists(io, src)) fsops.movePath(io, src, dst) catch {};
        }
    }

    // 2. Remove list (delta or full metadata).
    var remove_list: std.ArrayList([]const u8) = .empty;
    defer remove_list.deinit(alloc);
    for (plan.remove_list) |r| try remove_list.append(alloc, r);
    const stage_remove = try std.fs.path.join(alloc, &.{ plan.stage_dir, "remove.txt" });
    defer alloc.free(stage_remove);
    if (std.Io.Dir.cwd().readFileAlloc(io, stage_remove, alloc, .limited(4 * 1024 * 1024))) |data| {
        defer alloc.free(data);
        var it = std.mem.splitScalar(u8, data, '\n');
        while (it.next()) |line_raw| {
            const line = std.mem.trim(u8, line_raw, " \r\t");
            if (line.len == 0) continue;
            try remove_list.append(alloc, try alloc.dupe(u8, line));
        }
    } else |_| {}
    for (remove_list.items) |rel| {
        if (rel.len == 0) continue;
        fsops.validateRelative(rel) catch continue;
        try backupOne(io, alloc, root, backup, rel);
    }

    // 3. Apply changed/all files from stage.
    var files = try fsops.listFilesRecursive(alloc, io, plan.stage_dir);
    defer {
        for (files.items) |p| alloc.free(p);
        files.deinit(alloc);
    }
    const total = files.items.len;
    var idx: usize = 0;
    for (files.items) |rel| {
        idx += 1;
        if (std.mem.eql(u8, rel, "remove.txt")) continue;
        if (fsops.validateRelative(rel)) |_| {} else |_| return error.InvalidStagePath;
        try backupOne(io, alloc, root, backup, rel);
        const native = try fsops.toNativePath(alloc, rel);
        defer alloc.free(native);
        const src = try std.fs.path.join(alloc, &.{ plan.stage_dir, native });
        defer alloc.free(src);
        const dst = try std.fs.path.join(alloc, &.{ root, native });
        defer alloc.free(dst);
        try fsops.movePath(io, src, dst);
        try applied.append(alloc, try alloc.dupe(u8, rel));
        const pct: u32 = 12 + @as(u32, @intCast((@as(u64, idx) * 82) / @max(total, 1)));
        const status = try std.fmt.allocPrint(alloc, "正在应用更新 {d}/{d}…", .{ idx, total });
        setStatus(io, status, pct);
    }

    // 4. Version metadata.
    try writeInstallJson(io, alloc, root, plan);
}

fn uninstall(io: std.Io, alloc: std.mem.Allocator, root: []const u8, purge: bool) void {
    setStatus(io, "正在准备卸载…", 5);
    if (!win.waitProcessesGone(alloc, root, 5000)) {
        setStatus(io, "正在结束占用中的进程…", 10);
        win.terminateProcessesUnderRoot(alloc, root);
    }
    // Shortcuts.
    removeShortcuts(alloc, io);
    win.unregisterUninstall(alloc);

    const backup = std.fs.path.join(alloc, &.{ root, "updates", "backup" }) catch null;
    if (backup) |b| fsops.removePath(io, b);

    // Program files/dirs.
    var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch |err| {
        fail(io, alloc, "无法打开安装目录: {s}", .{@errorName(err)});
        return;
    };
    var names: std.ArrayList([]u8) = .empty;
    defer {
        for (names.items) |n| alloc.free(n);
        names.deinit(alloc);
    }
    {
        defer dir.close(io);
        var it = dir.iterate();
        while (it.next(io) catch null) |entry| {
            const del = if (purge) true else if (entry.kind == .directory) (isProgramDir(entry.name) or std.mem.eql(u8, entry.name, "updates")) else isProgramRootFile(entry.name);
            if (del) names.append(alloc, alloc.dupe(u8, entry.name) catch continue) catch {};
        }
    }
    for (names.items) |name| {
        const p = std.fs.path.join(alloc, &.{ root, name }) catch continue;
        defer alloc.free(p);
        fsops.removePath(io, p);
    }
    if (purge) {
        std.Io.Dir.cwd().deleteTree(io, root) catch {};
    }
    logLine("uninstall: success");
    finishOk(io, alloc);
}

fn removeShortcuts(alloc: std.mem.Allocator, io: std.Io) void {
    const programs = win.getFolderPath(alloc, win.CSIDL_PROGRAMS) catch null;
    defer if (programs) |p| alloc.free(p);
    const desktop = win.getFolderPath(alloc, win.CSIDL_DESKTOPDIRECTORY) catch null;
    defer if (desktop) |p| alloc.free(p);
    const lnk_name = "NEO · FGO.lnk";
    if (programs) |base| {
        const p = std.fs.path.join(alloc, &.{ base, lnk_name }) catch null;
        defer if (p) |x| alloc.free(x);
        if (p) |x| fsops.removePath(io, x);
    }
    if (desktop) |base| {
        const p = std.fs.path.join(alloc, &.{ base, lnk_name }) catch null;
        defer if (p) |x| alloc.free(x);
        if (p) |x| fsops.removePath(io, x);
    }
}

// ---------------------------------------------------------------- Win32 progress UI

const ID_STATUS = 101;
const ID_PROGRESS = 102;
const PBM_SETPOS: u32 = 0x0402;
const PBM_SETRANGE32: u32 = 0x0406;

const wnd_class_name = std.unicode.utf8ToUtf16LeStringLiteral("NeoFgoUpdaterWindow");

fn wndProc(hwnd: ?win.HWND, msg: u32, wp: win.WPARAM, lp: win.LPARAM) callconv(.winapi) win.LRESULT {
    switch (msg) {
        win.WM_APP + 1 => {
            const pct: u32 = @intCast(wp);
            var pbuf: [512]u8 = undefined;
            var plen: usize = 0;
            Globals.status_mu.lockUncancelable(Globals.io);
            plen = Globals.status_len;
            @memcpy(pbuf[0..plen], Globals.status_buf[0..plen]);
            Globals.status_mu.unlock(Globals.io);
            if (win.GetDlgItem(hwnd, ID_STATUS)) |status_hwnd| {
                var wbuf: [512]u16 = undefined;
                const wn = std.unicode.utf8ToUtf16Le(&wbuf, pbuf[0..plen]) catch 0;
                wbuf[wn] = 0;
                _ = win.SetWindowTextW(status_hwnd, @ptrCast(&wbuf));
            }
            if (win.GetDlgItem(hwnd, ID_PROGRESS)) |bar| {
                _ = win.SendMessageW(bar, PBM_SETPOS, pct, 0);
            }
            return 0;
        },
        win.WM_APP + 2 => {
            if (Globals.failed) {
                const caption = if (Globals.opts.mode == .uninstall) "卸载失败" else "更新失败";
                win.messageBox(Globals.alloc, hwnd, win.MB_OK | win.MB_ICONERROR, caption, Globals.fail_msg);
            }
            _ = win.DestroyWindow(hwnd);
            return 0;
        },
        win.WM_CLOSE => {
            // Ignore close while the update/uninstall is in progress.
            return 0;
        },
        win.WM_DESTROY => {
            win.PostQuitMessage(0);
            return 0;
        },
        else => return win.DefWindowProcW(hwnd, msg, wp, lp),
    }
}

fn runWorkerThread() void {
    const io = Globals.io;
    const alloc = Globals.alloc;
    switch (Globals.opts.mode) {
        .apply => {
            if (Globals.plan) |*plan| applyUpdate(io, alloc, plan) else fail(io, alloc, "无效的更新计划", .{});
        },
        .uninstall => uninstall(io, alloc, Globals.opts.root, Globals.opts.purge),
    }
}

fn runProgressWindow(io: std.Io, alloc: std.mem.Allocator) void {
    const hinst = win.GetModuleHandleW(null);
    const wc = win.WNDCLASSEXW{
        .cbSize = @sizeOf(win.WNDCLASSEXW),
        .style = 0,
        .lpfnWndProc = wndProc,
        .cbClsExtra = 0,
        .cbWndExtra = 0,
        .hInstance = hinst,
        .hIcon = null,
        .hCursor = win.LoadCursorW(null, @ptrFromInt(32512)), // IDC_ARROW
        .hbrBackground = win.CreateSolidBrush(0x00F0F0F0),
        .lpszMenuName = null,
        .lpszClassName = wnd_class_name,
        .hIconSm = null,
    };
    _ = win.RegisterClassExW(&wc);
    const title_utf8 = if (Globals.opts.mode == .uninstall) "NEO · FGO 卸载" else "NEO · FGO 更新";
    const title = win.wideZ(alloc, title_utf8) catch {
        runWorkerThread();
        return;
    };
    defer alloc.free(title);
    const hwnd = win.CreateWindowExW(
        win.WS_EX_DLGMODALFRAME,
        wnd_class_name,
        title.ptr,
        win.WS_OVERLAPPED | win.WS_CAPTION | win.WS_SYSMENU | win.WS_VISIBLE,
        0,
        0,
        430,
        156,
        null,
        null,
        hinst,
        null,
    ) orelse {
        // Fallback: headless worker without UI.
        runWorkerThread();
        return;
    };
    Globals.hwnd = hwnd;
    const status_text = std.unicode.utf8ToUtf16LeStringLiteral("准备中…");
    _ = win.CreateWindowExW(0, std.unicode.utf8ToUtf16LeStringLiteral("STATIC"), status_text, win.WS_CHILD | win.WS_VISIBLE | win.SS_LEFT, 16, 18, 392, 42, hwnd, @ptrFromInt(ID_STATUS), hinst, null);
    _ = win.CreateWindowExW(0, std.unicode.utf8ToUtf16LeStringLiteral("msctls_progress32"), null, win.WS_CHILD | win.WS_VISIBLE | win.PBS_SMOOTH, 16, 76, 392, 18, hwnd, @ptrFromInt(ID_PROGRESS), hinst, null);
    if (win.GetDlgItem(hwnd, ID_PROGRESS)) |bar| {
        _ = win.SendMessageW(bar, PBM_SETRANGE32, 0, 100);
        _ = win.SendMessageW(bar, PBM_SETPOS, 0, 0);
    }
    _ = win.ShowWindow(hwnd, win.SW_SHOW);
    _ = win.UpdateWindow(hwnd);

    const th = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, runWorkerThread, .{}) catch {
        runWorkerThread();
        return;
    };
    th.detach();

    var msg: win.MSG = undefined;
    while (win.GetMessageW(&msg, null, 0, 0) > 0) {
        _ = win.TranslateMessage(&msg);
        _ = win.DispatchMessageW(&msg);
    }
    _ = io;
}

fn parseArgs(alloc: std.mem.Allocator, args: []const []const u8) !Options {
    var o = Options{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--apply-update") and i + 1 < args.len) {
            i += 1;
            o.mode = .apply;
            o.plan_path = try alloc.dupe(u8, args[i]);
        } else if (std.mem.eql(u8, a, "--uninstall")) {
            o.mode = .uninstall;
        } else if (std.mem.eql(u8, a, "--quiet")) {
            o.quiet = true;
        } else if (std.mem.eql(u8, a, "--purge")) {
            o.purge = true;
        } else if (std.mem.eql(u8, a, "--from-temp")) {
            o.from_temp = true;
        } else if (std.mem.eql(u8, a, "--root") and i + 1 < args.len) {
            i += 1;
            o.root = try alloc.dupe(u8, args[i]);
        } else if (std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "-h")) {
            return error.HelpRequested;
        }
    }
    return o;
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    Globals.io = io;
    Globals.alloc = arena;

    var opts = parseArgs(arena, args) catch |err| {
        if (err == error.HelpRequested) return;
        return err;
    };
    if (opts.mode == .apply and opts.plan_path.len == 0) return error.InvalidArguments;
    if (opts.mode == .uninstall and opts.root.len == 0) {
        const self = try win.selfExePath(arena);
        const bin_dir = std.fs.path.dirname(self) orelse return error.InvalidArguments;
        opts.root = std.fs.path.dirname(bin_dir) orelse return error.InvalidArguments;
    }
    Globals.opts = opts;

    // Relocate away from <root> so full updates/uninstall can move/delete bin/.
    if (!opts.from_temp) {
        var eff_args: std.ArrayList([]const u8) = .empty;
        try eff_args.appendSlice(arena, args);
        var has_root = false;
        for (args) |a| {
            if (std.mem.eql(u8, a, "--root")) {
                has_root = true;
                break;
            }
        }
        if (opts.mode == .uninstall and !has_root) {
            try eff_args.append(arena, "--root");
            try eff_args.append(arena, opts.root);
        }
        relocateToTemp(io, arena, eff_args.items) catch {};
        return;
    }

    if (opts.mode == .apply) {
        Globals.plan = try parsePlan(arena, io, opts.plan_path);
    }
    Globals.mode_label = if (opts.mode == .uninstall) "卸载" else "更新";

    if (opts.quiet) {
        runWorkerThread();
        if (Globals.failed) std.process.exit(1);
        return;
    }
    runProgressWindow(io, arena);
    if (Globals.failed) std.process.exit(1);
}
