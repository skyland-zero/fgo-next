//! NEO-FGO-Setup.exe — self-extracting per-user installer (Win32 GUI, --silent supported).

const std = @import("std");
const core = @import("updater_core");
const win = @import("tool_common").win32;
const fsops = @import("tool_common").fsops;
const ui = @import("tool_common").ui_kit;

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
    var mock = false;
    var target: []const u8 = "";
    var target_buf: [1024]u8 = undefined;
    var status_mu: std.Io.Mutex = .init;
    var status_buf: [512]u8 = undefined;
    var status_len: usize = 0;
    var percent: std.atomic.Value(u32) = .init(0);
    var failed = false;
    var completed = false;
    var fail_msg: []const u8 = "";
    var running = false;
    var edit_focused = false;
    var check_hovered = false;
    var dpi: u32 = 96;
    var app_icon: ?win.HICON = null;
    var hinst: ?win.HINSTANCE = null;
    var edit_font: ?win.HFONT = null;
    var card_brush: ?win.HBRUSH = null;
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

fn listProgramEntries(io: std.Io, alloc: std.mem.Allocator, root: []const u8) std.ArrayList([]u8) {
    var names: std.ArrayList([]u8) = .empty;
    var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch return names;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        const hit = switch (fsops.classifyEntry(io, dir, entry.name)) {
            .dir => fsops.isProgramDir(entry.name),
            .file => fsops.isProgramRootFile(entry.name),
            .other => false,
        };
        if (hit) names.append(alloc, alloc.dupe(u8, entry.name) catch continue) catch {};
    }
    return names;
}

/// Lists every top-level file/dir inside the extracted stage directory so future
/// shipped root files are never silently skipped by an outdated allowlist.
fn listAllStageEntries(io: std.Io, alloc: std.mem.Allocator, stage_dir: []const u8) std.ArrayList([]u8) {
    var names: std.ArrayList([]u8) = .empty;
    var dir = std.Io.Dir.cwd().openDir(io, stage_dir, .{ .iterate = true }) catch return names;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        const kind = fsops.classifyEntry(io, dir, entry.name);
        if (kind == .dir or kind == .file) {
            names.append(alloc, alloc.dupe(u8, entry.name) catch continue) catch {};
        }
    }
    return names;
}

fn freeNameList(alloc: std.mem.Allocator, names: *std.ArrayList([]u8)) void {
    for (names.items) |n| alloc.free(n);
    names.deinit(alloc);
}

fn restoreStagedEntries(io: std.Io, alloc: std.mem.Allocator, target: []const u8, backup_dir: []const u8, moved_in: []const []u8, backed_up: []const []u8) void {
    for (moved_in) |name| {
        const p = std.fs.path.join(alloc, &.{ target, name }) catch continue;
        defer alloc.free(p);
        fsops.removePath(io, p);
    }
    for (backed_up) |name| {
        const src = std.fs.path.join(alloc, &.{ backup_dir, name }) catch continue;
        defer alloc.free(src);
        const dst = std.fs.path.join(alloc, &.{ target, name }) catch continue;
        defer alloc.free(dst);
        fsops.movePath(io, src, dst) catch {};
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
    const end1 = std.math.add(u64, offset, len) catch return error.InvalidPackage;
    const end2 = std.math.add(u64, end1, FOOTER_LEN) catch return error.InvalidPackage;
    if (end2 != st.size) return error.InvalidPackage;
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
        const raw_pct: u64 = if (bytes_total > 0) @min(@as(u64, 100), (bytes_done * 100) / bytes_total) else 0;
        // Map extraction to 6%..90% so post-extract stop/swap steps never jump backwards.
        const pct: u32 = @intCast(6 + (raw_pct * 84) / 100);
        var buf: [128]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "正在解压文件 {d}/{d}…", .{ done, total }) catch "正在解压文件…";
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
    // Extract into a temporary staging dir first so a corrupt archive or full disk
    // leaves any existing installation untouched.
    const pid = win.GetCurrentProcessId();
    const stage_name = std.fmt.allocPrint(alloc, ".install-stage-{d}", .{pid}) catch {
        fail(io, alloc, "内存不足", .{});
        return;
    };
    defer alloc.free(stage_name);
    const backup_name = std.fmt.allocPrint(alloc, ".install-backup-{d}", .{pid}) catch {
        fail(io, alloc, "内存不足", .{});
        return;
    };
    defer alloc.free(backup_name);
    const stage_dir = std.fs.path.join(alloc, &.{ target, stage_name }) catch {
        fail(io, alloc, "内存不足", .{});
        return;
    };
    defer alloc.free(stage_dir);
    const backup_dir = std.fs.path.join(alloc, &.{ target, backup_name }) catch {
        fail(io, alloc, "内存不足", .{});
        return;
    };
    defer alloc.free(backup_dir);
    fsops.removePath(io, stage_dir);
    defer fsops.removePath(io, stage_dir);

    setStatus(io, "正在解压文件…", 6);
    var archive = core.package.open(alloc, io, self_path, .{ .offset = footer.offset, .max_len = footer.len }) catch |err| {
        fail(io, alloc, "无法读取安装载荷: {s}", .{@errorName(err)});
        return;
    };
    var progress = ProgCtx{ .io = io, .quiet = Globals.quiet };
    _ = core.package.extract(&archive, io, stage_dir, .{ .ctx = &progress, .cb = ProgCtx.cb }) catch |err| {
        archive.deinit();
        fail(io, alloc, "解压失败: {s}", .{@errorName(err)});
        return;
    };
    archive.deinit();

    // Stop any running copy under target, then swap staged entries in with backup/rollback.
    if (!win.waitProcessesGone(alloc, target, 1500)) {
        setStatus(io, "正在结束已运行的 NEO · FGO…", 92);
        win.terminateProcessesUnderRoot(alloc, target);
    }
    setStatus(io, "正在写入安装文件…", 94);
    fsops.removePath(io, backup_dir);
    std.Io.Dir.cwd().createDirPath(io, backup_dir) catch |err| {
        fail(io, alloc, "无法创建备份目录: {s}", .{@errorName(err)});
        return;
    };
    var old_names = listProgramEntries(io, alloc, target);
    defer freeNameList(alloc, &old_names);
    var new_names = listAllStageEntries(io, alloc, stage_dir);
    defer freeNameList(alloc, &new_names);

    var backed_up: std.ArrayList([]u8) = .empty;
    defer backed_up.deinit(alloc);
    var moved_in: std.ArrayList([]u8) = .empty;
    defer moved_in.deinit(alloc);

    for (old_names.items) |name| {
        const src = std.fs.path.join(alloc, &.{ target, name }) catch {
            restoreStagedEntries(io, alloc, target, backup_dir, moved_in.items, backed_up.items);
            fsops.removePath(io, backup_dir);
            fail(io, alloc, "内存不足", .{});
            return;
        };
        defer alloc.free(src);
        const dst = std.fs.path.join(alloc, &.{ backup_dir, name }) catch {
            restoreStagedEntries(io, alloc, target, backup_dir, moved_in.items, backed_up.items);
            fsops.removePath(io, backup_dir);
            fail(io, alloc, "内存不足", .{});
            return;
        };
        defer alloc.free(dst);
        fsops.movePath(io, src, dst) catch |err| {
            restoreStagedEntries(io, alloc, target, backup_dir, moved_in.items, backed_up.items);
            fsops.removePath(io, backup_dir);
            fail(io, alloc, "备份旧文件失败（{s}）: {s}", .{ name, @errorName(err) });
            return;
        };
        backed_up.append(alloc, name) catch {};
    }
    for (new_names.items) |name| {
        const src = std.fs.path.join(alloc, &.{ stage_dir, name }) catch {
            restoreStagedEntries(io, alloc, target, backup_dir, moved_in.items, backed_up.items);
            fsops.removePath(io, backup_dir);
            fail(io, alloc, "内存不足", .{});
            return;
        };
        defer alloc.free(src);
        const dst = std.fs.path.join(alloc, &.{ target, name }) catch {
            restoreStagedEntries(io, alloc, target, backup_dir, moved_in.items, backed_up.items);
            fsops.removePath(io, backup_dir);
            fail(io, alloc, "内存不足", .{});
            return;
        };
        defer alloc.free(dst);
        fsops.movePath(io, src, dst) catch |err| {
            restoreStagedEntries(io, alloc, target, backup_dir, moved_in.items, backed_up.items);
            fsops.removePath(io, backup_dir);
            fail(io, alloc, "写入安装文件失败（{s}）: {s}", .{ name, @errorName(err) });
            return;
        };
        moved_in.append(alloc, name) catch {};
    }
    fsops.removePath(io, backup_dir);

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
                f.writeStreamingAll(io, aw.written()) catch |err| {
                    logLine(@errorName(err));
                };
            } else |err| {
                logLine(@errorName(err));
            }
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

// ---------------------------------------------------------------- Mock worker

fn runMockWorker() void {
    const io = Globals.io;
    const phases = [_]struct { pct: u32, text: []const u8, ms: u64 }{
        .{ .pct = 6, .text = "正在校验安装包签名与哈希…", .ms = 350 },
        .{ .pct = 24, .text = "正在解压文件 620 / 3,116…", .ms = 420 },
        .{ .pct = 48, .text = "正在解压文件 1,496 / 3,116…", .ms = 420 },
        .{ .pct = 74, .text = "正在解压文件 2,310 / 3,116…", .ms = 420 },
        .{ .pct = 90, .text = "正在写入安装文件…", .ms = 400 },
        .{ .pct = 97, .text = "正在创建快捷方式与卸载项…", .ms = 320 },
        .{ .pct = 100, .text = "安装完成（预览模式，未写入磁盘）", .ms = 120 },
    };
    for (phases) |ph| {
        setStatus(io, ph.text, ph.pct);
        win.Sleep(@intCast(ph.ms));
    }
    Globals.failed = false;
    Globals.completed = true;
    if (Globals.hwnd) |h| _ = win.PostMessageW(h, win.WM_APP + 2, 1, 0);
}

fn runSelectedWorker() void {
    if (Globals.mock) {
        runMockWorker();
    } else {
        runInstallerWorker();
    }
}

// ---------------------------------------------------------------- Fluent 2 GUI

const ID_PATH = 111;
const ID_BROWSE = 112;
const ID_INSTALL = 114;
const ID_CANCEL = 115;

// Logical (96 DPI) layout metrics.
const WIN_W: i32 = 556;
const WIN_H: i32 = 310;
const PAD_X: i32 = 24;
const ICON_SZ: i32 = 44;
const CARD_Y: i32 = 86;
const CARD_H: i32 = 112;
const INPUT_X: i32 = 40;
const INPUT_Y: i32 = 123;
const INPUT_W: i32 = 386;
const INPUT_H: i32 = 32;
const BROWSE_X: i32 = 434;
const BROWSE_W: i32 = 82;
const CHECK_X: i32 = 40;
const CHECK_Y: i32 = 167;
const CHECK_SZ: i32 = 16;
const CHECK_HIT_W: i32 = 180;
const STATUS_Y: i32 = 212;
const BAR_Y: i32 = 235;
const BAR_H: i32 = 6;
const BTN_Y: i32 = 256;
const BTN_H: i32 = 32;
const CANCEL_W: i32 = 84;
const INSTALL_W: i32 = 96;

const wnd_class_name = std.unicode.utf8ToUtf16LeStringLiteral("NeoFgoSetupWindow");
const win_style: u32 = win.WS_OVERLAPPED | win.WS_CAPTION | win.WS_SYSMENU | win.WS_MINIMIZEBOX | win.WS_CLIPCHILDREN;
const win_ex_style: u32 = 0;

fn setControlsEnabled(hwnd: ?win.HWND, enabled: bool) void {
    ui.setButtonDisabled(hwnd, ID_INSTALL, !enabled);
    ui.setButtonDisabled(hwnd, ID_BROWSE, !enabled);
    ui.setButtonDisabled(hwnd, ID_CANCEL, !enabled);
    if (win.GetDlgItem(hwnd, ID_PATH)) |ed| _ = win.EnableWindow(ed, if (enabled) 1 else 0);
}

fn checkHitRect(dpi: u32) win.RECT {
    return .{
        .left = ui.px(CHECK_X - 2, dpi),
        .top = ui.px(CHECK_Y - 2, dpi),
        .right = ui.px(CHECK_X + CHECK_HIT_W, dpi),
        .bottom = ui.px(CHECK_Y + CHECK_SZ + 4, dpi),
    };
}

fn ptInRect(rc: win.RECT, x: i32, y: i32) bool {
    return x >= rc.left and x <= rc.right and y >= rc.top and y <= rc.bottom;
}

fn mouseX(lp: win.LPARAM) i32 {
    return @as(i16, @truncate(lp));
}

fn mouseY(lp: win.LPARAM) i32 {
    return @as(i16, @truncate(lp >> 16));
}

fn updateControlBounds(hwnd: ?win.HWND, dpi: u32) void {
    if (Globals.edit_font) |old| _ = win.DeleteObject(old);
    Globals.edit_font = ui.makeFont(13, dpi, win.FW_NORMAL);
    const pad_edit = ui.px(4, dpi);
    if (win.GetDlgItem(hwnd, ID_PATH)) |ed| {
        const eh = ui.px(20, dpi);
        const ey = ui.px(INPUT_Y, dpi) + @divTrunc(ui.px(INPUT_H, dpi) - eh, 2);
        _ = win.SetWindowPos(ed, null, ui.px(INPUT_X + 6, dpi), ey, ui.px(INPUT_W - 12, dpi), eh, win.SWP_NOZORDER | win.SWP_NOACTIVATE);
        if (Globals.edit_font) |f| _ = win.SendMessageW(ed, win.WM_SETFONT, @intFromPtr(f), 1);
        _ = win.SendMessageW(ed, win.EM_SETMARGINS, win.EC_LEFTMARGIN | win.EC_RIGHTMARGIN, (@as(isize, pad_edit) << 16) | pad_edit);
    }
    if (win.GetDlgItem(hwnd, ID_BROWSE)) |b| {
        _ = win.SetWindowPos(b, null, ui.px(BROWSE_X, dpi), ui.px(INPUT_Y, dpi), ui.px(BROWSE_W, dpi), ui.px(INPUT_H, dpi), win.SWP_NOZORDER | win.SWP_NOACTIVATE);
    }
    const right_edge = WIN_W - PAD_X;
    const cancel_x = right_edge - CANCEL_W;
    const install_x = cancel_x - 8 - INSTALL_W;
    if (win.GetDlgItem(hwnd, ID_INSTALL)) |b| {
        _ = win.SetWindowPos(b, null, ui.px(install_x, dpi), ui.px(BTN_Y, dpi), ui.px(INSTALL_W, dpi), ui.px(BTN_H, dpi), win.SWP_NOZORDER | win.SWP_NOACTIVATE);
    }
    if (win.GetDlgItem(hwnd, ID_CANCEL)) |b| {
        _ = win.SetWindowPos(b, null, ui.px(cancel_x, dpi), ui.px(BTN_Y, dpi), ui.px(CANCEL_W, dpi), ui.px(BTN_H, dpi), win.SWP_NOZORDER | win.SWP_NOACTIVATE);
    }
}

fn paintInstaller(hdc: ?win.HDC, rc: win.RECT) void {
    const dpi = Globals.dpi;
    const alloc = Globals.alloc;

    const bg_brush = win.CreateSolidBrush(ui.col_bg) orelse return;
    defer _ = win.DeleteObject(bg_brush);
    _ = win.FillRect(hdc, &rc, bg_brush);

    // Header icon + title + subtitle
    const icon_x = ui.px(PAD_X, dpi);
    const icon_y = ui.px(22, dpi);
    const icon_sz = ui.px(ICON_SZ, dpi);
    if (Globals.app_icon) |ic| {
        _ = win.DrawIconEx(hdc, icon_x, icon_y, ic, icon_sz, icon_sz, 0, null, win.DI_NORMAL);
    }

    const f_title = ui.makeFont(19, dpi, win.FW_SEMIBOLD);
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
    const f_body = ui.makeFont(13, dpi, win.FW_NORMAL);
    defer if (f_body) |f| {
        _ = win.DeleteObject(f);
    };

    const tx = ui.px(PAD_X + ICON_SZ + 14, dpi);
    const tr = ui.px(WIN_W - PAD_X - (if (Globals.mock) @as(i32, 76) else 0), dpi);
    ui.drawText(
        hdc,
        std.unicode.utf8ToUtf16LeStringLiteral("安装 NEO · FGO"),
        .{ .left = tx, .top = ui.px(22, dpi), .right = tr, .bottom = ui.px(48, dpi) },
        f_title,
        ui.col_fg,
        win.DT_LEFT | win.DT_VCENTER | win.DT_SINGLELINE,
    );
    ui.drawText(
        hdc,
        std.unicode.utf8ToUtf16LeStringLiteral("安装到当前用户目录（无需管理员权限），配置与编队数据会保留。"),
        .{ .left = tx, .top = ui.px(49, dpi), .right = ui.px(WIN_W - PAD_X, dpi), .bottom = ui.px(69, dpi) },
        f_sub,
        ui.col_muted,
        win.DT_LEFT | win.DT_VCENTER | win.DT_SINGLELINE | win.DT_END_ELLIPSIS,
    );
    if (Globals.mock) {
        ui.drawBadge(
            hdc,
            alloc,
            "预览模式",
            ui.pxf(@floatFromInt(WIN_W - PAD_X - 66), dpi),
            ui.pxf(24.0, dpi),
            ui.pxf(66.0, dpi),
            ui.pxf(22.0, dpi),
            dpi,
        );
    }

    // White rounded config card
    ui.drawRoundedCard(
        hdc,
        ui.pxf(@floatFromInt(PAD_X), dpi),
        ui.pxf(@floatFromInt(CARD_Y), dpi),
        ui.pxf(@floatFromInt(WIN_W - PAD_X * 2), dpi),
        ui.pxf(@floatFromInt(CARD_H), dpi),
        dpi,
    );
    ui.drawText(
        hdc,
        std.unicode.utf8ToUtf16LeStringLiteral("安装位置"),
        .{ .left = ui.px(INPUT_X, dpi), .top = ui.px(98, dpi), .right = ui.px(260, dpi), .bottom = ui.px(116, dpi) },
        f_label,
        ui.col_muted,
        win.DT_LEFT | win.DT_VCENTER | win.DT_SINGLELINE,
    );

    // Rounded border frame around the borderless native EDIT box
    ui.drawInputFrame(
        hdc,
        ui.pxf(@floatFromInt(INPUT_X), dpi),
        ui.pxf(@floatFromInt(INPUT_Y), dpi),
        ui.pxf(@floatFromInt(INPUT_W), dpi),
        ui.pxf(@floatFromInt(INPUT_H), dpi),
        dpi,
        Globals.edit_focused and !Globals.running,
    );

    // Fluent 2 checkbox
    const cb_sz = ui.pxf(@floatFromInt(CHECK_SZ), dpi);
    ui.drawCheckbox(
        hdc,
        ui.pxf(@floatFromInt(CHECK_X), dpi),
        ui.pxf(@floatFromInt(CHECK_Y + 1), dpi),
        cb_sz,
        dpi,
        Globals.desktop_shortcut,
        Globals.check_hovered,
        Globals.running,
    );
    ui.drawText(
        hdc,
        std.unicode.utf8ToUtf16LeStringLiteral("创建桌面快捷方式"),
        .{
            .left = ui.px(CHECK_X + CHECK_SZ + 8, dpi),
            .top = ui.px(CHECK_Y - 1, dpi),
            .right = ui.px(CHECK_X + CHECK_HIT_W, dpi),
            .bottom = ui.px(CHECK_Y + CHECK_SZ + 3, dpi),
        },
        f_body,
        if (Globals.running) ui.col_disabled_text else ui.col_fg,
        win.DT_LEFT | win.DT_VCENTER | win.DT_SINGLELINE,
    );

    // Status row + percentage + rounded progress bar
    var pbuf: [512]u8 = undefined;
    Globals.status_mu.lockUncancelable(Globals.io);
    const plen = Globals.status_len;
    @memcpy(pbuf[0..plen], Globals.status_buf[0..plen]);
    Globals.status_mu.unlock(Globals.io);
    const status_slice: []const u8 = if (plen > 0) pbuf[0..plen] else "准备就绪";
    const pct = Globals.percent.load(.acquire);

    ui.drawUtf8(
        alloc,
        hdc,
        status_slice,
        .{ .left = ui.px(PAD_X, dpi), .top = ui.px(STATUS_Y, dpi), .right = ui.px(WIN_W - PAD_X - 52, dpi), .bottom = ui.px(STATUS_Y + 18, dpi) },
        f_sub,
        if (Globals.failed) 0x001C2BC4 else ui.col_muted,
        win.DT_LEFT | win.DT_VCENTER | win.DT_SINGLELINE | win.DT_END_ELLIPSIS,
    );
    var pct_buf: [16]u8 = undefined;
    const pct_str = std.fmt.bufPrint(&pct_buf, "{d}%", .{@min(pct, 100)}) catch "0%";
    ui.drawUtf8(
        alloc,
        hdc,
        pct_str,
        .{ .left = ui.px(WIN_W - PAD_X - 50, dpi), .top = ui.px(STATUS_Y, dpi), .right = ui.px(WIN_W - PAD_X, dpi), .bottom = ui.px(STATUS_Y + 18, dpi) },
        f_label,
        ui.col_subtle,
        win.DT_RIGHT | win.DT_VCENTER | win.DT_SINGLELINE,
    );

    const bar_fill = if (Globals.failed) ui.argb_err else if (Globals.completed) ui.argb_ok else ui.argb_primary;
    ui.drawProgressBar(
        hdc,
        ui.pxf(@floatFromInt(PAD_X), dpi),
        ui.pxf(@floatFromInt(BAR_Y), dpi),
        ui.pxf(@floatFromInt(WIN_W - PAD_X * 2), dpi),
        ui.pxf(@floatFromInt(BAR_H), dpi),
        pct,
        bar_fill,
    );
}

fn wndProc(hwnd: ?win.HWND, msg: u32, wp: win.WPARAM, lp: win.LPARAM) callconv(.winapi) win.LRESULT {
    switch (msg) {
        win.WM_CTLCOLOREDIT => {
            const hdc: ?win.HDC = @ptrFromInt(wp);
            _ = win.SetBkColor(hdc, ui.col_card);
            _ = win.SetTextColor(hdc, if (Globals.running) ui.col_disabled_text else ui.col_fg);
            if (Globals.card_brush) |br| return @bitCast(@intFromPtr(br));
            return 0;
        },
        win.WM_CTLCOLORSTATIC => {
            const hdc: ?win.HDC = @ptrFromInt(wp);
            _ = win.SetBkColor(hdc, ui.col_card);
            _ = win.SetTextColor(hdc, ui.col_disabled_text);
            if (Globals.card_brush) |br| return @bitCast(@intFromPtr(br));
            return 0;
        },
        win.WM_MOUSEMOVE => {
            const over = !Globals.running and ptInRect(checkHitRect(Globals.dpi), mouseX(lp), mouseY(lp));
            if (over != Globals.check_hovered) {
                Globals.check_hovered = over;
                if (over) {
                    var tme = win.TRACKMOUSEEVENT{
                        .cbSize = @sizeOf(win.TRACKMOUSEEVENT),
                        .dwFlags = win.TME_LEAVE,
                        .hwndTrack = hwnd,
                        .dwHoverTime = 0,
                    };
                    _ = win.TrackMouseEvent(&tme);
                }
                const r = checkHitRect(Globals.dpi);
                _ = win.InvalidateRect(hwnd, &r, 0);
            }
            if (over) {
                _ = win.SetCursor(win.LoadCursorW(null, @ptrFromInt(win.IDC_HAND)));
            }
            return 0;
        },
        win.WM_MOUSELEAVE => {
            if (Globals.check_hovered) {
                Globals.check_hovered = false;
                const r = checkHitRect(Globals.dpi);
                _ = win.InvalidateRect(hwnd, &r, 0);
            }
            return 0;
        },
        win.WM_LBUTTONUP => {
            if (!Globals.running and ptInRect(checkHitRect(Globals.dpi), mouseX(lp), mouseY(lp))) {
                Globals.desktop_shortcut = !Globals.desktop_shortcut;
                const r = checkHitRect(Globals.dpi);
                _ = win.InvalidateRect(hwnd, &r, 0);
            }
            return 0;
        },
        win.WM_COMMAND => {
            const id: i32 = @intCast(wp & 0xffff);
            const notify: i32 = @intCast((wp >> 16) & 0xffff);
            if (id == ID_PATH) {
                if (notify == win.EN_SETFOCUS or notify == win.EN_KILLFOCUS) {
                    Globals.edit_focused = (notify == win.EN_SETFOCUS);
                    const fr = win.RECT{
                        .left = ui.px(INPUT_X - 2, Globals.dpi),
                        .top = ui.px(INPUT_Y - 2, Globals.dpi),
                        .right = ui.px(INPUT_X + INPUT_W + 2, Globals.dpi),
                        .bottom = ui.px(INPUT_Y + INPUT_H + 2, Globals.dpi),
                    };
                    _ = win.InvalidateRect(hwnd, &fr, 0);
                }
                return 0;
            }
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
                    Globals.failed = false;
                    Globals.completed = false;
                    Globals.check_hovered = false;
                    setControlsEnabled(hwnd, false);
                    setStatusText(hwnd, if (Globals.mock) "正在准备预览…" else "正在开始安装…");
                    _ = win.InvalidateRect(hwnd, null, 0);
                    const th = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, runSelectedWorker, .{}) catch {
                        Globals.running = false;
                        setControlsEnabled(hwnd, true);
                        setStatusText(hwnd, "准备就绪");
                        _ = win.InvalidateRect(hwnd, null, 0);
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
            _ = win.InvalidateRect(hwnd, null, 0);
            return 0;
        },
        win.WM_APP + 2 => {
            Globals.running = false;
            if (Globals.mock) {
                win.messageBox(Globals.alloc, hwnd, win.MB_OK | win.MB_ICONINFORMATION, "预览完成", "已完成模拟安装演示，未对系统做任何更改。");
                Globals.completed = false;
                Globals.percent.store(0, .release);
                setStatusText(hwnd, "准备就绪");
                setControlsEnabled(hwnd, true);
                _ = win.InvalidateRect(hwnd, null, 0);
                return 0;
            }
            if (lp == 0 or Globals.failed) {
                _ = win.InvalidateRect(hwnd, null, 0);
                win.messageBox(Globals.alloc, hwnd, win.MB_OK | win.MB_ICONERROR, "安装失败", Globals.fail_msg);
            } else {
                Globals.completed = true;
                Globals.percent.store(100, .release);
                _ = win.InvalidateRect(hwnd, null, 0);
                win.messageBox(Globals.alloc, hwnd, win.MB_OK | win.MB_ICONINFORMATION, "安装完成", "NEO · FGO 已安装完成。");
            }
            _ = win.DestroyWindow(hwnd);
            return 0;
        },
        win.WM_DPICHANGED => {
            Globals.dpi = @intCast(wp & 0xffff);
            if (Globals.app_icon) |old| _ = win.DestroyIcon(old);
            Globals.app_icon = ui.loadAppIcon(Globals.hinst, ui.px(ICON_SZ, Globals.dpi));
            ui.setWindowIcons(hwnd, Globals.hinst, Globals.dpi);
            const suggested: *const win.RECT = @ptrFromInt(@as(usize, @bitCast(lp)));
            _ = win.SetWindowPos(hwnd, null, suggested.left, suggested.top, suggested.right - suggested.left, suggested.bottom - suggested.top, win.SWP_NOZORDER | win.SWP_NOACTIVATE);
            updateControlBounds(hwnd, Globals.dpi);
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
                paintInstaller(hdc, rc);
                return 0;
            };
            defer _ = win.DeleteDC(mem);
            const bmp = win.CreateCompatibleBitmap(hdc, bw, bh) orelse return 0;
            defer _ = win.DeleteObject(bmp);
            const old_bmp = win.SelectObject(mem, bmp);
            defer _ = win.SelectObject(mem, old_bmp);
            paintInstaller(mem, rc);
            _ = win.BitBlt(hdc, 0, 0, bw, bh, mem, 0, 0, win.SRCCOPY);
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
    Globals.status_mu.lockUncancelable(Globals.io);
    const n = @min(text.len, Globals.status_buf.len);
    @memcpy(Globals.status_buf[0..n], text[0..n]);
    Globals.status_len = n;
    Globals.status_mu.unlock(Globals.io);
    if (hwnd) |h| _ = win.InvalidateRect(h, null, 0);
}

fn setPathText(hwnd: ?win.HWND, text: []const u8) void {
    const w = win.wideZ(Globals.alloc, text) catch return;
    defer Globals.alloc.free(w);
    _ = win.SetDlgItemTextW(hwnd, ID_PATH, w.ptr);
}

fn readPathEdit() ![]u8 {
    _ = win.GetDlgItem(Globals.hwnd, ID_PATH) orelse return error.NoEdit;
    var buf: [2048]u16 = undefined;
    const n = win.GetDlgItemTextW(Globals.hwnd, ID_PATH, &buf, buf.len);
    if (n == 0) return error.EmptyPath;
    return std.unicode.utf16LeToUtf8Alloc(Globals.alloc, buf[0..n]);
}

fn runGui(io: std.Io, alloc: std.mem.Allocator) void {
    const hinst = win.GetModuleHandleW(null);
    Globals.hinst = hinst;
    Globals.dpi = ui.systemDpi();
    Globals.card_brush = win.CreateSolidBrush(ui.col_card);
    ui.registerFluentButton(hinst);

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

    const title_utf8 = if (Globals.mock) "NEO · FGO 安装（预览模式）" else "NEO · FGO 安装";
    const title = win.wideZ(alloc, title_utf8) catch return;
    defer alloc.free(title);
    const dpi = Globals.dpi;
    const hwnd = win.CreateWindowExW(
        win_ex_style,
        wnd_class_name,
        title.ptr,
        win_style,
        0,
        0,
        ui.px(WIN_W, dpi),
        ui.px(WIN_H, dpi),
        null,
        null,
        hinst,
        null,
    ) orelse {
        if (!Globals.mock) runInstallerWorker();
        return;
    };
    Globals.hwnd = hwnd;
    Globals.dpi = ui.windowDpi(hwnd);
    Globals.app_icon = ui.loadAppIcon(hinst, ui.px(ICON_SZ, Globals.dpi));
    ui.setWindowIcons(hwnd, hinst, Globals.dpi);
    ui.applyWin11Chrome(hwnd);

    _ = win.CreateWindowExW(
        0,
        std.unicode.utf8ToUtf16LeStringLiteral("EDIT"),
        null,
        win.WS_CHILD | win.WS_VISIBLE | win.ES_AUTOHSCROLL | win.WS_TABSTOP,
        0,
        0,
        10,
        10,
        hwnd,
        @ptrFromInt(ID_PATH),
        hinst,
        null,
    );
    _ = ui.createFluentButton(hwnd, hinst, std.unicode.utf8ToUtf16LeStringLiteral("浏览…"), 0, 0, 10, 10, ID_BROWSE, ui.BTN_ON_CARD);
    _ = ui.createFluentButton(hwnd, hinst, std.unicode.utf8ToUtf16LeStringLiteral("取消"), 0, 0, 10, 10, ID_CANCEL, 0);
    _ = ui.createFluentButton(hwnd, hinst, std.unicode.utf8ToUtf16LeStringLiteral("安装"), 0, 0, 10, 10, ID_INSTALL, ui.BTN_PRIMARY);

    updateControlBounds(hwnd, Globals.dpi);
    setPathText(hwnd, Globals.target);
    setStatusText(hwnd, "准备就绪");
    ui.centerWindow(hwnd, ui.px(WIN_W, Globals.dpi), ui.px(WIN_H, Globals.dpi), win_style, win_ex_style, Globals.dpi);

    _ = win.ShowWindow(hwnd, win.SW_SHOW);
    _ = win.UpdateWindow(hwnd);
    _ = win.SetForegroundWindow(hwnd);
    _ = win.SetFocus(win.GetDlgItem(hwnd, ID_INSTALL));

    var msg: win.MSG = undefined;
    const WM_KEYDOWN: u32 = 0x0100;
    const VK_RETURN: usize = 0x0D;
    const VK_ESCAPE: usize = 0x1B;
    while (win.GetMessageW(&msg, null, 0, 0) > 0) {
        if (msg.message == WM_KEYDOWN and !Globals.running) {
            if (msg.wParam == VK_RETURN and msg.hwnd != win.GetDlgItem(hwnd, ID_CANCEL) and msg.hwnd != win.GetDlgItem(hwnd, ID_BROWSE)) {
                _ = win.PostMessageW(hwnd, win.WM_COMMAND, ID_INSTALL, 0);
                continue;
            }
            if (msg.wParam == VK_ESCAPE) {
                _ = win.DestroyWindow(hwnd);
                continue;
            }
        }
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

fn parseArgs(alloc: std.mem.Allocator, args: []const []const u8) !struct { dir: ?[]const u8, silent: bool, no_shortcuts: bool, no_launch: bool, desktop: bool, mock: bool } {
    var dir: ?[]const u8 = null;
    var silent = false;
    var no_shortcuts = false;
    var no_launch = false;
    var desktop = false;
    var mock = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--silent") or std.mem.eql(u8, args[i], "/S")) {
            silent = true;
        } else if (std.mem.eql(u8, args[i], "--dir")) {
            if (i + 1 >= args.len) return error.MissingDirectoryArg;
            i += 1;
            dir = try alloc.dupe(u8, args[i]);
        } else if (std.mem.eql(u8, args[i], "--no-shortcuts")) {
            no_shortcuts = true;
        } else if (std.mem.eql(u8, args[i], "--no-launch")) {
            no_launch = true;
        } else if (std.mem.eql(u8, args[i], "--desktop")) {
            desktop = true;
        } else if (std.mem.eql(u8, args[i], "--mock")) {
            mock = true;
        } else {
            return error.UnknownArgument;
        }
    }
    return .{ .dir = dir, .silent = silent, .no_shortcuts = no_shortcuts, .no_launch = no_launch, .desktop = desktop, .mock = mock };
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    Globals.io = io;
    Globals.alloc = arena;
    ui.initDpiAndGdiplus();
    win.initCommonControls();
    _ = win.CoInitializeEx(null, 0x2);

    const opts = parseArgs(arena, args) catch return error.InvalidArguments;
    const target = opts.dir orelse try defaultTargetAlloc(arena);
    Globals.target = target;
    Globals.quiet = opts.silent;
    Globals.no_shortcuts = opts.no_shortcuts;
    Globals.no_launch = opts.no_launch;
    Globals.desktop_shortcut = opts.desktop;
    Globals.mock = opts.mock;

    if (opts.silent and !opts.mock) {
        runInstallerWorker();
        if (Globals.failed) {
            std.debug.print("install failed: {s}\n", .{Globals.fail_msg});
            std.process.exit(1);
        }
        return;
    }
    runGui(io, arena);
}
