//! NEO-FGO-Setup.exe — self-extracting per-user installer (Win32 GUI, --silent supported).

const std = @import("std");
const core = @import("updater_core");
const win = @import("tool_common").win32;
const fsops = @import("tool_common").fsops;

const APP_NAME = "NEO · FGO";
const APP_EXE = "NEO · FGO.exe";
const FOOTER_LEN: usize = 56;
const FOOTER_MAGIC = "NEOFPKG1";

const Globals = struct {
    var io: std.Io = undefined;
    var alloc: std.mem.Allocator = undefined;
    var hwnd: ?win.HWND = null;
    var quiet = false;
    var no_shortcuts = false;
    var no_launch = false;
    var desktop_shortcut = false;
    var target: []const u8 = "";
    var target_buf: [1024]u8 = undefined;
    var status_mu: std.Io.Mutex = .init;
    var status_buf: [512]u8 = undefined;
    var status_len: usize = 0;
    var percent: std.atomic.Value(u32) = .init(0);
    var failed = false;
    var fail_msg: []const u8 = "";
    var running = false;
};

fn setStatus(io: std.Io, text: []const u8, pct: u32) void {
    Globals.status_mu.lockUncancelable(io);
    const n = @min(text.len, Globals.status_buf.len);
    @memcpy(Globals.status_buf[0..n], text[0..n]);
    Globals.status_len = n;
    Globals.status_mu.unlock(io);
    Globals.percent.store(pct, .release);
    if (Globals.hwnd) |h| _ = win.PostMessageW(h, win.WM_APP + 1, @intCast(pct), 0);
}

fn logLine(msg: []const u8) void {
    const alloc = Globals.alloc;
    const temp = win.getFolderPath(alloc, win.CSIDL_LOCAL_APPDATA) catch return;
    defer alloc.free(temp);
    const p = std.fs.path.join(alloc, &.{ temp, "NEO-FGO-install.log" }) catch return;
    defer alloc.free(p);
    fsops.appendLog(alloc, Globals.io, p, msg);
}

fn fail(io: std.Io, alloc: std.mem.Allocator, comptime fmt: []const u8, args: anytype) void {
    const msg = std.fmt.allocPrint(alloc, fmt, args) catch "install failed";
    Globals.failed = true;
    Globals.fail_msg = msg;
    logLine(msg);
    if (Globals.hwnd) |h| _ = win.PostMessageW(h, win.WM_APP + 2, 0, 0);
    _ = io;
}

fn finishOk(io: std.Io) void {
    Globals.failed = false;
    logLine("install: success");
    if (Globals.hwnd) |h| _ = win.PostMessageW(h, win.WM_APP + 2, 1, 0);
    _ = io;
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

fn removeOldProgramEntries(io: std.Io, alloc: std.mem.Allocator, root: []const u8) void {
    var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var names: std.ArrayList([]u8) = .empty;
    defer {
        for (names.items) |n| alloc.free(n);
        names.deinit(alloc);
    }
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        const hit = if (entry.kind == .directory) isProgramDir(entry.name) else if (entry.kind == .file) isProgramRootFile(entry.name) else false;
        if (hit) names.append(alloc, alloc.dupe(u8, entry.name) catch continue) catch {};
    }
    for (names.items) |name| {
        const p = std.fs.path.join(alloc, &.{ root, name }) catch continue;
        defer alloc.free(p);
        fsops.removePath(io, p);
    }
}

fn readFooter(io: std.Io, alloc: std.mem.Allocator, self_path: []const u8) !struct { offset: u64, len: u64, digest: [32]u8 } {
    const f = try std.Io.Dir.cwd().openFile(io, self_path, .{});
    defer f.close(io);
    const st = try std.Io.Dir.cwd().statFile(io, self_path, .{});
    if (st.size < FOOTER_LEN) return error.InvalidPackage;
    var footer: [FOOTER_LEN]u8 = undefined;
    const got = try f.readPositionalAll(io, &footer, st.size - FOOTER_LEN);
    if (got != FOOTER_LEN or !std.mem.eql(u8, footer[0..8], FOOTER_MAGIC)) return error.InvalidPackage;
    const offset = std.mem.readInt(u64, footer[8..16], .little);
    const len = std.mem.readInt(u64, footer[16..24], .little);
    var digest: [32]u8 = undefined;
    @memcpy(&digest, footer[24..56]);
    if (offset + len + FOOTER_LEN != st.size) return error.InvalidPackage;
    {
        var hasher = std.crypto.hash.sha2.Sha256.init(.{});
        var buf: [64 * 1024]u8 = undefined;
        var pos: u64 = 0;
        while (pos < len) {
            const want: usize = @intCast(@min(len - pos, buf.len));
            const got_n = try f.readPositionalAll(io, buf[0..want], offset + pos);
            if (got_n != want) return error.InvalidPackage;
            hasher.update(buf[0..got_n]);
            pos += got_n;
        }
        var actual: [32]u8 = undefined;
        hasher.final(&actual);
        if (!std.mem.eql(u8, &actual, &digest)) return error.ChecksumMismatch;
    }
    _ = alloc;
    return .{ .offset = offset, .len = len, .digest = digest };
}

const ProgCtx = struct {
    io: std.Io,
    quiet: bool,

    fn cb(ctx: *anyopaque, done: usize, total: usize, bytes_done: u64, bytes_total: u64) void {
        const self: *ProgCtx = @ptrCast(@alignCast(ctx));
        const pct: u32 = if (bytes_total > 0) @intCast(@min(@as(u64, 100), (bytes_done * 100) / bytes_total)) else 0;
        var buf: [128]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "正在安装 {d}/{d}（{d}%）…", .{ done, total, pct }) catch "正在安装…";
        setStatus(self.io, msg, pct);
        _ = self.quiet;
    }
};

fn installShortcuts(io: std.Io, alloc: std.mem.Allocator, root: []const u8, desktop: bool) void {
    const exe = std.fs.path.join(alloc, &.{ root, APP_EXE }) catch return;
    defer alloc.free(exe);
    if (win.getFolderPath(alloc, win.CSIDL_PROGRAMS)) |programs| {
        defer alloc.free(programs);
        const lnk = std.fs.path.join(alloc, &.{ programs, "NEO · FGO.lnk" }) catch null;
        if (lnk) |l| {
            defer alloc.free(l);
            win.createShortcut(alloc, l, exe, "NEO · FGO", root) catch {};
        }
    } else |_| {}
    if (desktop) {
        if (win.getFolderPath(alloc, win.CSIDL_DESKTOPDIRECTORY)) |desk| {
            defer alloc.free(desk);
            const lnk = std.fs.path.join(alloc, &.{ desk, "NEO · FGO.lnk" }) catch null;
            if (lnk) |l| {
                defer alloc.free(l);
                win.createShortcut(alloc, l, exe, "NEO · FGO", root) catch {};
            }
        } else |_| {}
    }
    _ = io;
}

fn registerUninstall(io: std.Io, alloc: std.mem.Allocator, root: []const u8, version: []const u8, estimated_kb: u32) void {
    const exe = std.fs.path.join(alloc, &.{ root, APP_EXE }) catch return;
    defer alloc.free(exe);
    const helper = std.fs.path.join(alloc, &.{ root, "bin", "automation-updater.exe" }) catch return;
    defer alloc.free(helper);
    const uninstall_cmd = std.fmt.allocPrint(alloc, "\"{s}\" --uninstall", .{helper}) catch return;
    defer alloc.free(uninstall_cmd);
    const quiet_cmd = std.fmt.allocPrint(alloc, "{s} --quiet", .{uninstall_cmd}) catch return;
    defer alloc.free(quiet_cmd);
    win.registerUninstall(alloc, root, version, estimated_kb, uninstall_cmd, quiet_cmd, exe) catch {};
    _ = io;
}

fn readVersion(io: std.Io, alloc: std.mem.Allocator, root: []const u8) struct { version: []const u8, build: u64 } {
    const path = std.fs.path.join(alloc, &.{ root, "version.json" }) catch return .{ .version = "0.0.0", .build = 0 };
    defer alloc.free(path);
    const data = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(1024 * 1024)) catch return .{ .version = "0.0.0", .build = 0 };
    const parsed = std.json.parseFromSlice(std.json.Value, alloc, data, .{}) catch return .{ .version = "0.0.0", .build = 0 };
    if (parsed.value != .object) return .{ .version = "0.0.0", .build = 0 };
    const obj = parsed.value.object;
    var version: []const u8 = "0.0.0";
    if (obj.get("version")) |v| switch (v) {
        .string => |s| version = s,
        else => {},
    };
    var build: u64 = 0;
    if (obj.get("build")) |v| switch (v) {
        .integer => |n| if (n >= 0) {
            build = @intCast(n);
        },
        else => {},
    };
    return .{ .version = version, .build = build };
}

fn runInstallerWorker() void {
    const io = Globals.io;
    const alloc = Globals.alloc;
    const target = alloc.dupe(u8, Globals.target) catch return;
    defer alloc.free(target);
    if (target.len < 4) {
        fail(io, alloc, "无效的安装目录", .{});
        return;
    }
    setStatus(io, "正在检查安装包…", 1);
    const self_path = win.selfExePath(alloc) catch {
        fail(io, alloc, "无法读取安装程序路径", .{});
        return;
    };
    defer alloc.free(self_path);
    const footer = readFooter(io, alloc, self_path) catch |err| {
        fail(io, alloc, "安装包损坏（{s}）", .{@errorName(err)});
        return;
    };
    setStatus(io, "正在准备安装目录…", 3);
    std.Io.Dir.cwd().createDirPath(io, target) catch |err| {
        fail(io, alloc, "无法创建安装目录: {s}", .{@errorName(err)});
        return;
    };
    // Stop any running copy under target, then remove old program files (keep user data).
    if (!win.waitProcessesGone(alloc, target, 1500)) {
        setStatus(io, "正在结束已运行的 NEO · FGO…", 5);
        win.terminateProcessesUnderRoot(alloc, target);
    }
    removeOldProgramEntries(io, alloc, target);

    setStatus(io, "正在解压文件…", 6);
    var archive = core.package.open(alloc, io, self_path, .{ .offset = footer.offset, .max_len = footer.len }) catch |err| {
        fail(io, alloc, "无法读取安装载荷: {s}", .{@errorName(err)});
        return;
    };
    var progress = ProgCtx{ .io = io, .quiet = Globals.quiet };
    _ = core.package.extract(&archive, io, target, .{ .ctx = &progress, .cb = ProgCtx.cb }) catch |err| {
        archive.deinit();
        fail(io, alloc, "解压失败: {s}", .{@errorName(err)});
        return;
    };
    archive.deinit();

    setStatus(io, "正在创建快捷方式与卸载项…", 97);
    const ver = readVersion(io, alloc, target);
    const ver_dup = alloc.dupe(u8, ver.version) catch "0.0.0";
    {
        const inst_path = std.fs.path.join(alloc, &.{ target, "install.json" }) catch null;
        if (inst_path) |ip| {
            defer alloc.free(ip);
            var aw: std.Io.Writer.Allocating = .init(alloc);
            defer aw.deinit();
            std.json.Stringify.value(.{ .version = ver_dup, .build = ver.build, .root = target }, .{}, &aw.writer) catch {};
            aw.writer.writeByte('\n') catch {};
            if (std.Io.Dir.cwd().createFile(io, ip, .{})) |f| {
                defer f.close(io);
                f.writeStreamingAll(io, aw.written()) catch {};
            } else |_| {}
        }
    }
    const est_kb: u32 = @intCast(@min(@as(u64, std.math.maxInt(u32)), footer.len / 1024));
    if (!Globals.no_shortcuts) installShortcuts(io, alloc, target, Globals.desktop_shortcut);
    registerUninstall(io, alloc, target, ver_dup, est_kb);

    setStatus(io, "安装完成", 100);
    finishOk(io);
    if (!Globals.no_launch) {
        const exe = std.fs.path.join(alloc, &.{ target, APP_EXE }) catch return;
        _ = win.shellExecute(alloc, exe, null, target);
    }
}

// ---------------------------------------------------------------- GUI

const ID_PATH = 111;
const ID_BROWSE = 112;
const ID_DESKTOP = 113;
const ID_INSTALL = 114;
const ID_CANCEL = 115;
const ID_STATUS = 116;
const ID_PROGRESS = 117;
const PBM_SETPOS: u32 = 0x0402;
const PBM_SETRANGE32: u32 = 0x0406;

const wnd_class_name = std.unicode.utf8ToUtf16LeStringLiteral("NeoFgoSetupWindow");

fn wndProc(hwnd: ?win.HWND, msg: u32, wp: win.WPARAM, lp: win.LPARAM) callconv(.winapi) win.LRESULT {
    switch (msg) {
        win.WM_COMMAND => {
            const id: i32 = @intCast(wp & 0xffff);
            switch (id) {
                ID_BROWSE => {
                    if (Globals.running) return 0;
                    const cur = readPathEdit() catch "";
                    const picked = win.browseForFolder(Globals.alloc, hwnd, "选择 NEO · FGO 安装目录", cur) catch null;
                    if (picked) |p| {
                        defer Globals.alloc.free(p);
                        setPathText(hwnd, p);
                    }
                    return 0;
                },
                ID_INSTALL => {
                    if (Globals.running) return 0;
                    const path = readPathEdit() catch {
                        win.messageBox(Globals.alloc, hwnd, win.MB_OK | win.MB_ICONERROR, "安装", "请选择有效的安装目录");
                        return 0;
                    };
                    Globals.target = path;
                    Globals.running = true;
                    Globals.desktop_shortcut = checkboxChecked(hwnd, ID_DESKTOP);
                    _ = win.EnableWindow(win.GetDlgItem(hwnd, ID_INSTALL), 0);
                    _ = win.EnableWindow(win.GetDlgItem(hwnd, ID_BROWSE), 0);
                    _ = win.EnableWindow(win.GetDlgItem(hwnd, ID_CANCEL), 0);
                    _ = win.EnableWindow(win.GetDlgItem(hwnd, ID_PATH), 0);
                    _ = win.EnableWindow(win.GetDlgItem(hwnd, ID_DESKTOP), 0);
                    setStatusText(hwnd, "正在开始安装…");
                    const th = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, runInstallerWorker, .{}) catch {
                        Globals.running = false;
                        win.messageBox(Globals.alloc, hwnd, win.MB_OK | win.MB_ICONERROR, "安装", "无法启动安装线程");
                        return 0;
                    };
                    th.detach();
                    return 0;
                },
                ID_CANCEL => {
                    if (!Globals.running) _ = win.DestroyWindow(hwnd);
                    return 0;
                },
                else => return 0,
            }
        },
        win.WM_APP + 1 => {
            const pct: u32 = @intCast(wp);
            var pbuf: [512]u8 = undefined;
            var plen: usize = 0;
            Globals.status_mu.lockUncancelable(Globals.io);
            plen = Globals.status_len;
            @memcpy(pbuf[0..plen], Globals.status_buf[0..plen]);
            Globals.status_mu.unlock(Globals.io);
            setStatusText(hwnd, pbuf[0..plen]);
            if (win.GetDlgItem(hwnd, ID_PROGRESS)) |bar| _ = win.SendMessageW(bar, PBM_SETPOS, pct, 0);
            return 0;
        },
        win.WM_APP + 2 => {
            Globals.running = false;
            if (lp == 0 or Globals.failed) {
                win.messageBox(Globals.alloc, hwnd, win.MB_OK | win.MB_ICONERROR, "安装失败", Globals.fail_msg);
            } else {
                win.messageBox(Globals.alloc, hwnd, win.MB_OK | win.MB_ICONINFORMATION, "安装完成", "NEO · FGO 已安装完成。");
            }
            _ = win.DestroyWindow(hwnd);
            return 0;
        },
        win.WM_CLOSE => {
            if (Globals.running) {
                win.messageBox(Globals.alloc, hwnd, win.MB_OK | win.MB_ICONINFORMATION, "安装", "正在安装，请稍候…");
                return 0;
            }
            _ = win.DestroyWindow(hwnd);
            return 0;
        },
        win.WM_DESTROY => {
            win.PostQuitMessage(0);
            return 0;
        },
        else => return win.DefWindowProcW(hwnd, msg, wp, lp),
    }
}

fn setStatusText(hwnd: ?win.HWND, text: []const u8) void {
    const w = win.wideZ(Globals.alloc, text) catch return;
    defer Globals.alloc.free(w);
    _ = win.SetDlgItemTextW(hwnd, ID_STATUS, w.ptr);
}

fn setPathText(hwnd: ?win.HWND, text: []const u8) void {
    const w = win.wideZ(Globals.alloc, text) catch return;
    defer Globals.alloc.free(w);
    _ = win.SetDlgItemTextW(hwnd, ID_PATH, w.ptr);
}

fn readPathEdit() ![]u8 {
    const h = win.GetDlgItem(Globals.hwnd, ID_PATH) orelse return error.NoEdit;
    var buf: [2048]u16 = undefined;
    const n = win.GetDlgItemTextW(Globals.hwnd, ID_PATH, &buf, buf.len);
    if (n == 0) return error.EmptyPath;
    _ = h;
    return std.unicode.utf16LeToUtf8Alloc(Globals.alloc, buf[0..n]);
}

fn checkboxChecked(hwnd: ?win.HWND, id: i32) bool {
    const h = win.GetDlgItem(hwnd, id) orelse return false;
    const BM_GETCHECK: u32 = 0x00F0;
    return win.SendMessageW(h, BM_GETCHECK, 0, 0) == 1;
}

fn createLabel(hwnd: ?win.HWND, hinst: ?win.HINSTANCE, text: [*:0]const u16, x: i32, y: i32, w: i32, h: i32, id: usize) void {
    _ = win.CreateWindowExW(0, std.unicode.utf8ToUtf16LeStringLiteral("STATIC"), text, win.WS_CHILD | win.WS_VISIBLE | win.SS_LEFT, x, y, w, h, hwnd, @ptrFromInt(id), hinst, null);
}

fn runGui(io: std.Io, alloc: std.mem.Allocator) void {
    const hinst = win.GetModuleHandleW(null);
    const wc = win.WNDCLASSEXW{
        .cbSize = @sizeOf(win.WNDCLASSEXW),
        .style = 0,
        .lpfnWndProc = wndProc,
        .cbClsExtra = 0,
        .cbWndExtra = 0,
        .hInstance = hinst,
        .hIcon = null,
        .hCursor = win.LoadCursorW(null, @ptrFromInt(32512)),
        .hbrBackground = win.CreateSolidBrush(0x00F7F4F0),
        .lpszMenuName = null,
        .lpszClassName = wnd_class_name,
        .hIconSm = null,
    };
    _ = win.RegisterClassExW(&wc);
    const title = win.wideZ(alloc, "NEO · FGO 安装") catch return;
    defer alloc.free(title);
    const hwnd = win.CreateWindowExW(
        win.WS_EX_DLGMODALFRAME,
        wnd_class_name,
        title.ptr,
        win.WS_OVERLAPPED | win.WS_CAPTION | win.WS_SYSMENU | win.WS_VISIBLE,
        0,
        0,
        520,
        310,
        null,
        null,
        hinst,
        null,
    ) orelse {
        runInstallerWorker();
        return;
    };
    Globals.hwnd = hwnd;

    createLabel(hwnd, hinst, std.unicode.utf8ToUtf16LeStringLiteral("安装 NEO · FGO"), 18, 16, 460, 26, 0);
    createLabel(hwnd, hinst, std.unicode.utf8ToUtf16LeStringLiteral("将安装到当前用户目录（无需管理员权限）。用户配置、日志与编队数据会保留。"), 18, 44, 480, 36, 0);
    createLabel(hwnd, hinst, std.unicode.utf8ToUtf16LeStringLiteral("安装目录："), 18, 96, 90, 20, 0);
    _ = win.CreateWindowExW(win.WS_EX_CLIENTEDGE, std.unicode.utf8ToUtf16LeStringLiteral("EDIT"), null, win.WS_CHILD | win.WS_VISIBLE | win.ES_AUTOHSCROLL | win.WS_TABSTOP, 108, 92, 300, 24, hwnd, @ptrFromInt(ID_PATH), hinst, null);
    _ = win.CreateWindowExW(0, std.unicode.utf8ToUtf16LeStringLiteral("BUTTON"), std.unicode.utf8ToUtf16LeStringLiteral("浏览…"), win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP | win.BS_PUSHBUTTON, 416, 91, 76, 26, hwnd, @ptrFromInt(ID_BROWSE), hinst, null);
    _ = win.CreateWindowExW(0, std.unicode.utf8ToUtf16LeStringLiteral("BUTTON"), std.unicode.utf8ToUtf16LeStringLiteral("创建桌面快捷方式"), win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP | win.BS_AUTOCHECKBOX, 108, 128, 260, 22, hwnd, @ptrFromInt(ID_DESKTOP), hinst, null);
    _ = win.CreateWindowExW(0, std.unicode.utf8ToUtf16LeStringLiteral("BUTTON"), std.unicode.utf8ToUtf16LeStringLiteral("取消"), win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP | win.BS_PUSHBUTTON, 404, 232, 88, 28, hwnd, @ptrFromInt(ID_CANCEL), hinst, null);
    _ = win.CreateWindowExW(0, std.unicode.utf8ToUtf16LeStringLiteral("BUTTON"), std.unicode.utf8ToUtf16LeStringLiteral("安装"), win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP | win.BS_DEFPUSHBUTTON, 312, 232, 88, 28, hwnd, @ptrFromInt(ID_INSTALL), hinst, null);
    createLabel(hwnd, hinst, std.unicode.utf8ToUtf16LeStringLiteral("准备就绪。"), 18, 186, 480, 22, ID_STATUS);
    _ = win.CreateWindowExW(0, std.unicode.utf8ToUtf16LeStringLiteral("msctls_progress32"), null, win.WS_CHILD | win.WS_VISIBLE | win.PBS_SMOOTH, 18, 208, 482, 14, hwnd, @ptrFromInt(ID_PROGRESS), hinst, null);
    if (win.GetDlgItem(hwnd, ID_PROGRESS)) |bar| {
        _ = win.SendMessageW(bar, PBM_SETRANGE32, 0, 100);
        _ = win.SendMessageW(bar, PBM_SETPOS, 0, 0);
    }
    setPathText(hwnd, Globals.target);
    _ = win.ShowWindow(hwnd, win.SW_SHOW);
    _ = win.UpdateWindow(hwnd);
    _ = win.SetFocus(win.GetDlgItem(hwnd, ID_INSTALL));

    var msg: win.MSG = undefined;
    while (win.GetMessageW(&msg, null, 0, 0) > 0) {
        _ = win.TranslateMessage(&msg);
        _ = win.DispatchMessageW(&msg);
    }
    _ = io;
}

fn defaultTargetAlloc(alloc: std.mem.Allocator) ![]u8 {
    const base = try win.getFolderPath(alloc, win.CSIDL_LOCAL_APPDATA);
    defer alloc.free(base);
    return std.fs.path.join(alloc, &.{ base, "Programs", "NEO-FGO" });
}

fn parseArgs(alloc: std.mem.Allocator, args: []const []const u8) !struct { dir: ?[]const u8, silent: bool, no_shortcuts: bool, no_launch: bool, desktop: bool } {
    var dir: ?[]const u8 = null;
    var silent = false;
    var no_shortcuts = false;
    var no_launch = false;
    var desktop = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--silent") or std.mem.eql(u8, args[i], "/S")) {
            silent = true;
        } else if (std.mem.eql(u8, args[i], "--dir") and i + 1 < args.len) {
            i += 1;
            dir = try alloc.dupe(u8, args[i]);
        } else if (std.mem.eql(u8, args[i], "--no-shortcuts")) {
            no_shortcuts = true;
        } else if (std.mem.eql(u8, args[i], "--no-launch")) {
            no_launch = true;
        } else if (std.mem.eql(u8, args[i], "--desktop")) {
            desktop = true;
        }
    }
    return .{ .dir = dir, .silent = silent, .no_shortcuts = no_shortcuts, .no_launch = no_launch, .desktop = desktop };
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    Globals.io = io;
    Globals.alloc = arena;
    win.initCommonControls();
    _ = win.CoInitializeEx(null, 0x2);

    const opts = parseArgs(arena, args) catch return error.InvalidArguments;
    const target = opts.dir orelse try defaultTargetAlloc(arena);
    Globals.target = target;
    Globals.quiet = opts.silent;
    Globals.no_shortcuts = opts.no_shortcuts;
    Globals.no_launch = opts.no_launch;
    Globals.desktop_shortcut = opts.desktop;

    if (opts.silent) {
        runInstallerWorker();
        if (Globals.failed) {
            std.debug.print("install failed: {s}\n", .{Globals.fail_msg});
            std.process.exit(1);
        }
        return;
    }
    runGui(io, arena);
}
