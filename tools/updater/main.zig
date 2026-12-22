//! automation-updater.exe — apply staged updates and uninstall NEO · FGO.
//! GUI subsystem Win32 progress window; supports --quiet.

const std = @import("std");
const win = @import("tool_common").win32;
const fsops = @import("tool_common").fsops;
const ui = @import("tool_common").ui_kit;

const APP_NAME = "NEO · FGO";
const LAUNCHER_EXE_NAME = "NEO · FGO.exe";

const Mode = enum { apply, uninstall };

const Options = struct {
    mode: Mode = .apply,
    plan_path: []const u8 = "",
    root: []const u8 = "",
    quiet: bool = false,
    purge: bool = false,
    from_temp: bool = false,
    mock: bool = false,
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
    var hwnd_atomic: std.atomic.Value(usize) = .init(0);
    var mode_label: []const u8 = "更新";
    var status_mu: std.Io.Mutex = .init;
    var status_buf: [512]u8 = undefined;
    var status_len: usize = 0;
    var percent: std.atomic.Value(u32) = .init(0);
    var done: std.atomic.Value(bool) = .init(false);
    var failed: bool = false;
    var fail_msg: []const u8 = "";
    var dpi: u32 = 96;
    var app_icon: ?win.HICON = null;
    var hinst: ?win.HINSTANCE = null;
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

/// Quotes one argument using Windows `CommandLineToArgvW` backslash escaping rules.
fn appendWindowsArg(alloc: std.mem.Allocator, out: *std.ArrayList(u8), arg: []const u8) !void {
    try out.append(alloc, '"');
    var backslashes: usize = 0;
    for (arg) |ch| {
        if (ch == '\\') {
            backslashes += 1;
        } else if (ch == '"') {
            try out.appendNTimes(alloc, '\\', backslashes * 2 + 1);
            try out.append(alloc, '"');
            backslashes = 0;
        } else {
            if (backslashes > 0) try out.appendNTimes(alloc, '\\', backslashes);
            try out.append(alloc, ch);
            backslashes = 0;
        }
    }
    if (backslashes > 0) try out.appendNTimes(alloc, '\\', backslashes * 2);
    try out.append(alloc, '"');
}

fn buildRelaunchArgs(alloc: std.mem.Allocator, args: []const []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (i > 1) try out.append(alloc, ' ');
        try appendWindowsArg(alloc, &out, args[i]);
    }
    return out.toOwnedSlice(alloc);
}

fn cleanupOldTempUpdaters(io: std.Io, alloc: std.mem.Allocator) void {
    var tbuf: [512]u16 = undefined;
    const n = win.GetTempPathW(tbuf.len, &tbuf);
    if (n == 0 or n > tbuf.len) return;
    const temp = std.unicode.utf16LeToUtf8Alloc(alloc, tbuf[0..n]) catch return;
    defer alloc.free(temp);
    const self_name = std.fmt.allocPrint(alloc, "neo-fgo-updater-{d}.exe", .{win.GetCurrentProcessId()}) catch return;
    defer alloc.free(self_name);
    var dir = std.Io.Dir.cwd().openDir(io, temp, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        if (!std.mem.startsWith(u8, entry.name, "neo-fgo-updater-")) continue;
        if (!std.mem.endsWith(u8, entry.name, ".exe")) continue;
        if (std.ascii.eqlIgnoreCase(entry.name, self_name)) continue;
        dir.deleteFile(io, entry.name) catch {};
    }
}

/// Copies this exe into %TEMP% and relaunches it with the same arguments so that the
/// original file (inside <root>\bin) is not locked while applying/uninstalling.
/// Returns `true` if the temp copy was successfully spawned (caller should exit),
/// `false` if relocation failed and the caller should continue in place.
fn relocateToTemp(io: std.Io, alloc: std.mem.Allocator, args: []const []const u8) !bool {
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
    const full_args = if (flags.len > 0)
        try std.fmt.allocPrint(alloc, "{s} --from-temp", .{flags})
    else
        try alloc.dupe(u8, "--from-temp");
    defer alloc.free(full_args);
    logLine("relocated updater to temp");
    if (!win.shellExecute(alloc, temp_exe, full_args, null)) {
        std.Io.Dir.cwd().deleteFile(io, temp_exe) catch {};
        logLine("relocate spawn failed; continuing in place");
        return false;
    }
    return true;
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
    const rel = if (relaunch) |r| (if (r.len > 0) r else LAUNCHER_EXE_NAME) else LAUNCHER_EXE_NAME;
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
                const hit = switch (fsops.classifyEntry(io, dir, entry.name)) {
                    .file => fsops.isProgramRootFile(entry.name),
                    .dir => fsops.isProgramDir(entry.name),
                    .other => false,
                };
                if (hit) try names.append(alloc, try alloc.dupe(u8, entry.name));
            }
        }
        for (names.items) |name| {
            const src = try std.fs.path.join(alloc, &.{ root, name });
            defer alloc.free(src);
            const dst = try std.fs.path.join(alloc, &.{ backup, name });
            defer alloc.free(dst);
            if (fsops.exists(io, src)) try fsops.movePath(io, src, dst);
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
        var sbuf: [128]u8 = undefined;
        const status = std.fmt.bufPrint(&sbuf, "正在应用更新 {d}/{d}…", .{ idx, total }) catch "正在应用更新…";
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
    // Program files/dirs: verify root can be opened before removing shortcuts/uninstall key.
    var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch |err| {
        fail(io, alloc, "无法打开安装目录: {s}", .{@errorName(err)});
        return;
    };
    removeShortcuts(alloc, io);
    win.unregisterUninstall(alloc);

    const backup = std.fs.path.join(alloc, &.{ root, "updates", "backup" }) catch null;
    if (backup) |b| fsops.removePath(io, b);

    var names: std.ArrayList([]u8) = .empty;
    defer {
        for (names.items) |n| alloc.free(n);
        names.deinit(alloc);
    }
    {
        defer dir.close(io);
        var it = dir.iterate();
        while (it.next(io) catch null) |entry| {
            const del = if (purge) true else switch (fsops.classifyEntry(io, dir, entry.name)) {
                .dir => fsops.isProgramDir(entry.name) or std.mem.eql(u8, entry.name, "updates"),
                .file => fsops.isProgramRootFile(entry.name),
                .other => false,
            };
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

const UPD_W: i32 = 440;
const UPD_H: i32 = 160;
const UPD_PAD: i32 = 22;
const UPD_ICON: i32 = 40;
const upd_style: u32 = win.WS_OVERLAPPED | win.WS_CAPTION | win.WS_SYSMENU | win.WS_CLIPCHILDREN;
const upd_ex_style: u32 = 0;

fn paintUpdater(hdc: ?win.HDC, rc: win.RECT) void {
    const dpi = Globals.dpi;
    const alloc = Globals.alloc;
    const bg_brush = win.CreateSolidBrush(ui.col_bg) orelse return;
    defer _ = win.DeleteObject(bg_brush);
    _ = win.FillRect(hdc, &rc, bg_brush);

    const is_uninst = Globals.opts.mode == .uninstall;
    const icon_sz = ui.px(UPD_ICON, dpi);
    if (Globals.app_icon) |ic| {
        _ = win.DrawIconEx(hdc, ui.px(UPD_PAD, dpi), ui.px(20, dpi), ic, icon_sz, icon_sz, 0, null, win.DI_NORMAL);
    }

    const f_title = ui.makeFont(17, dpi, win.FW_SEMIBOLD);
    defer if (f_title) |f| {
        _ = win.DeleteObject(f);
    };
    const f_sub = ui.makeFont(12, dpi, win.FW_NORMAL);
    defer if (f_sub) |f| {
        _ = win.DeleteObject(f);
    };
    const f_label = ui.makeFont(12, dpi, win.FW_MEDIUM);
    defer if (f_label) |f| {
        _ = win.DeleteObject(f);
    };

    const tx = ui.px(UPD_PAD + UPD_ICON + 12, dpi);
    const title_txt = if (is_uninst)
        std.unicode.utf8ToUtf16LeStringLiteral("正在卸载 NEO · FGO")
    else
        std.unicode.utf8ToUtf16LeStringLiteral("正在更新 NEO · FGO");
    const sub_txt = if (is_uninst)
        std.unicode.utf8ToUtf16LeStringLiteral("正在清理程序文件，用户数据默认保留。")
    else
        std.unicode.utf8ToUtf16LeStringLiteral("替换完成后将自动重启，请勿强行关闭。");
    ui.drawText(hdc, title_txt, .{ .left = tx, .top = ui.px(19, dpi), .right = ui.px(UPD_W - UPD_PAD, dpi), .bottom = ui.px(43, dpi) }, f_title, ui.col_fg, win.DT_LEFT | win.DT_VCENTER | win.DT_SINGLELINE);
    ui.drawText(hdc, sub_txt, .{ .left = tx, .top = ui.px(43, dpi), .right = ui.px(UPD_W - UPD_PAD, dpi), .bottom = ui.px(62, dpi) }, f_sub, ui.col_muted, win.DT_LEFT | win.DT_VCENTER | win.DT_SINGLELINE | win.DT_END_ELLIPSIS);

    ui.drawRoundedCard(hdc, ui.pxf(@floatFromInt(UPD_PAD), dpi), ui.pxf(76.0, dpi), ui.pxf(@floatFromInt(UPD_W - UPD_PAD * 2), dpi), ui.pxf(62.0, dpi), dpi);

    var pbuf: [512]u8 = undefined;
    Globals.status_mu.lockUncancelable(Globals.io);
    const plen = Globals.status_len;
    @memcpy(pbuf[0..plen], Globals.status_buf[0..plen]);
    Globals.status_mu.unlock(Globals.io);
    const status_slice: []const u8 = if (plen > 0) pbuf[0..plen] else "准备中…";
    const pct = Globals.percent.load(.acquire);

    ui.drawUtf8(alloc, hdc, status_slice, .{ .left = ui.px(UPD_PAD + 14, dpi), .top = ui.px(88, dpi), .right = ui.px(UPD_W - UPD_PAD - 56, dpi), .bottom = ui.px(108, dpi) }, f_sub, ui.col_muted, win.DT_LEFT | win.DT_VCENTER | win.DT_SINGLELINE | win.DT_END_ELLIPSIS);
    var pct_buf: [16]u8 = undefined;
    const pct_str = std.fmt.bufPrint(&pct_buf, "{d}%", .{@min(pct, 100)}) catch "0%";
    ui.drawUtf8(alloc, hdc, pct_str, .{ .left = ui.px(UPD_W - UPD_PAD - 54, dpi), .top = ui.px(88, dpi), .right = ui.px(UPD_W - UPD_PAD - 14, dpi), .bottom = ui.px(108, dpi) }, f_label, ui.col_subtle, win.DT_RIGHT | win.DT_VCENTER | win.DT_SINGLELINE);

    const fill = if (Globals.failed) ui.argb_err else if (Globals.done.load(.acquire)) ui.argb_ok else ui.argb_primary;
    ui.drawProgressBar(hdc, ui.pxf(@floatFromInt(UPD_PAD + 14), dpi), ui.pxf(115.0, dpi), ui.pxf(@floatFromInt(UPD_W - UPD_PAD * 2 - 28), dpi), ui.pxf(6.0, dpi), pct, fill);
}

fn runMockWorker() void {
    const io = Globals.io;
    const phases = [_]struct { pct: u32, text: []const u8, ms: u64 }{
        .{ .pct = 8, .text = "正在等待应用退出…", .ms = 550 },
        .{ .pct = 24, .text = "正在备份旧版本文件…", .ms = 650 },
        .{ .pct = 48, .text = "正在应用更新 128 / 312…", .ms = 650 },
        .{ .pct = 76, .text = "正在应用更新 254 / 312…", .ms = 650 },
        .{ .pct = 94, .text = "正在清理临时文件…", .ms = 550 },
        .{ .pct = 100, .text = "更新完成（预览模式，未更改文件）", .ms = 100 },
    };
    while (true) {
        Globals.done.store(false, .release);
        for (phases) |ph| {
            if (Globals.hwnd_atomic.load(.acquire) == 0) return;
            setStatus(io, ph.text, ph.pct);
            win.Sleep(@intCast(ph.ms));
        }
        Globals.done.store(true, .release);
        const raw_h = Globals.hwnd_atomic.load(.acquire);
        if (raw_h == 0) return;
        _ = win.InvalidateRect(@ptrFromInt(raw_h), null, 0);
        win.Sleep(1800);
    }
}

fn wndProc(hwnd: ?win.HWND, msg: u32, wp: win.WPARAM, lp: win.LPARAM) callconv(.winapi) win.LRESULT {
    switch (msg) {
        win.WM_APP + 1 => {
            _ = win.InvalidateRect(hwnd, null, 0);
            return 0;
        },
        win.WM_APP + 2 => {
            _ = win.InvalidateRect(hwnd, null, 0);
            if (Globals.failed) {
                const caption = if (Globals.opts.mode == .uninstall) "卸载失败" else "更新失败";
                win.messageBox(Globals.alloc, hwnd, win.MB_OK | win.MB_ICONERROR, caption, Globals.fail_msg);
            }
            _ = win.DestroyWindow(hwnd);
            return 0;
        },
        win.WM_DPICHANGED => {
            Globals.dpi = @intCast(wp & 0xffff);
            if (Globals.app_icon) |old| _ = win.DestroyIcon(old);
            Globals.app_icon = ui.loadAppIcon(Globals.hinst, ui.px(UPD_ICON, Globals.dpi));
            ui.setWindowIcons(hwnd, Globals.hinst, Globals.dpi);
            const suggested: *const win.RECT = @ptrFromInt(@as(usize, @bitCast(lp)));
            _ = win.SetWindowPos(hwnd, null, suggested.left, suggested.top, suggested.right - suggested.left, suggested.bottom - suggested.top, win.SWP_NOZORDER | win.SWP_NOACTIVATE);
            _ = win.InvalidateRect(hwnd, null, 0);
            return 0;
        },
        win.WM_ERASEBKGND => return 1,
        win.WM_PAINT => {
            var ps: win.PAINTSTRUCT = undefined;
            const hdc = win.BeginPaint(hwnd, &ps) orelse return 0;
            defer _ = win.EndPaint(hwnd, &ps);
            var rc: win.RECT = undefined;
            _ = win.GetClientRect(hwnd, &rc);
            const bw = rc.right - rc.left;
            const bh = rc.bottom - rc.top;
            if (bw <= 0 or bh <= 0) return 0;
            const mem = win.CreateCompatibleDC(hdc) orelse {
                paintUpdater(hdc, rc);
                return 0;
            };
            defer _ = win.DeleteDC(mem);
            const bmp = win.CreateCompatibleBitmap(hdc, bw, bh) orelse return 0;
            defer _ = win.DeleteObject(bmp);
            const old_bmp = win.SelectObject(mem, bmp);
            defer _ = win.SelectObject(mem, old_bmp);
            paintUpdater(mem, rc);
            _ = win.BitBlt(hdc, 0, 0, bw, bh, mem, 0, 0, win.SRCCOPY);
            return 0;
        },
        win.WM_CLOSE => {
            if (Globals.opts.mock) {
                Globals.hwnd = null;
                Globals.hwnd_atomic.store(0, .release);
                _ = win.DestroyWindow(hwnd);
                return 0;
            }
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
    if (Globals.opts.mock) {
        runMockWorker();
        return;
    }
    switch (Globals.opts.mode) {
        .apply => {
            if (Globals.plan) |*plan| applyUpdate(io, alloc, plan) else fail(io, alloc, "无效的更新计划", .{});
        },
        .uninstall => uninstall(io, alloc, Globals.opts.root, Globals.opts.purge),
    }
}

fn runProgressWindow(io: std.Io, alloc: std.mem.Allocator) void {
    const hinst = win.GetModuleHandleW(null);
    Globals.hinst = hinst;
    Globals.dpi = ui.systemDpi();
    const wc = win.WNDCLASSEXW{
        .cbSize = @sizeOf(win.WNDCLASSEXW),
        .style = 0,
        .lpfnWndProc = wndProc,
        .cbClsExtra = 0,
        .cbWndExtra = 0,
        .hInstance = hinst,
        .hIcon = ui.loadAppIcon(hinst, ui.px(48, Globals.dpi)),
        .hCursor = win.LoadCursorW(null, @ptrFromInt(win.IDC_ARROW)),
        .hbrBackground = win.CreateSolidBrush(ui.col_bg),
        .lpszMenuName = null,
        .lpszClassName = wnd_class_name,
        .hIconSm = ui.loadAppIcon(hinst, ui.px(16, Globals.dpi)),
    };
    _ = win.RegisterClassExW(&wc);
    const title_utf8 = if (Globals.opts.mode == .uninstall) "NEO · FGO 卸载" else "NEO · FGO 更新";
    const title = win.wideZ(alloc, title_utf8) catch {
        runWorkerThread();
        return;
    };
    defer alloc.free(title);
    const hwnd = win.CreateWindowExW(
        upd_ex_style,
        wnd_class_name,
        title.ptr,
        upd_style,
        0,
        0,
        ui.px(UPD_W, Globals.dpi),
        ui.px(UPD_H, Globals.dpi),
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
    Globals.hwnd_atomic.store(@intFromPtr(hwnd), .release);
    Globals.dpi = ui.windowDpi(hwnd);
    Globals.app_icon = ui.loadAppIcon(hinst, ui.px(UPD_ICON, Globals.dpi));
    ui.setWindowIcons(hwnd, hinst, Globals.dpi);
    ui.applyWin11Chrome(hwnd);
    ui.centerWindow(hwnd, ui.px(UPD_W, Globals.dpi), ui.px(UPD_H, Globals.dpi), upd_style, upd_ex_style, Globals.dpi);
    _ = win.ShowWindow(hwnd, win.SW_SHOW);
    _ = win.UpdateWindow(hwnd);
    _ = win.SetForegroundWindow(hwnd);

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
        } else if (std.mem.eql(u8, a, "--mock")) {
            o.mock = true;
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
    ui.initDpiAndGdiplus();

    var opts = parseArgs(arena, args) catch |err| {
        if (err == error.HelpRequested) return;
        return err;
    };
    if (opts.mode == .apply and opts.plan_path.len == 0 and !opts.mock) return error.InvalidArguments;
    if (opts.mode == .uninstall and opts.root.len == 0 and !opts.mock) {
        const self = try win.selfExePath(arena);
        const bin_dir = std.fs.path.dirname(self) orelse return error.InvalidArguments;
        opts.root = std.fs.path.dirname(bin_dir) orelse return error.InvalidArguments;
    }
    Globals.opts = opts;

    if (opts.mock) {
        Globals.mode_label = if (opts.mode == .uninstall) "卸载" else "更新";
        runProgressWindow(io, arena);
        return;
    }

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
        if (relocateToTemp(io, arena, eff_args.items) catch |err| blk: {
            logLine(@errorName(err));
            break :blk false;
        }) {
            return;
        }
    } else {
        cleanupOldTempUpdaters(io, arena);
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
