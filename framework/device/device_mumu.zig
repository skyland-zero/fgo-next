//! MuMu 专用通道（Windows）：DynLib 式加载 external_renderer_ipc.dll 的 nemu_* 接口，
//! 截图/触摸不经过 adb。并按
//! MaaFramework 的 MuMuPlayerExtras 补强：
//!   - 句柄静态注册表 + 引用计数（同实例多次 connect 只建一个连接）
//!   - 按键先做 Android→Linux 键码映射
//!   - 分辨率变化时内部重分配并重试一次，不把错误抛给任务循环
//!   - MuMuManager 版本门槛（>= 6.3.2.0 才支持 extras 输入），借 MaaToolkit 的判断
//!
//! 注：Zig 0.16 的 std.DynLib 在 Windows 上是 compileError，故 LoadLibraryExW /
//! GetProcAddress 自声明 extern。

const std = @import("std");
const builtin = @import("builtin");
const device = @import("device.zig");
const device_adb = @import("device_adb.zig");
const vision = @import("../vision/vision.zig");
const mumu_win = @import("device_mumu_win.zig");
const env = @import("../env.zig");

pub const supported = builtin.os.tag == .windows;

const HANDLE = std.os.windows.HANDLE;

extern "kernel32" fn LoadLibraryExW(lpLibFileName: [*:0]const u16, hFile: ?HANDLE, dwFlags: u32) ?HANDLE;
extern "kernel32" fn GetProcAddress(hModule: HANDLE, lpProcName: [*:0]const u8) usize;
extern "kernel32" fn FreeLibrary(hLibModule: HANDLE) i32;

const LOAD_WITH_ALTERED_SEARCH_PATH: u32 = 0x0000_0008;

/// MuMuManager extras 输入最低版本（MAA 门槛）。
pub const min_extras_version = [4]i32{ 6, 3, 2, 0 };

const manager_timeout: i64 = 10;

// ---------------------------------------------------------------- nemu API

const FnConnect = *const fn ([*:0]const u16, i32) callconv(.c) i32;
const FnDisconnect = *const fn (i32) callconv(.c) void;
const FnCapture = *const fn (i32, u32, i32, *i32, *i32, ?[*]u8) callconv(.c) i32;
const FnGetDisplayId = *const fn (i32, [*:0]const u8, i32) callconv(.c) i32;
const FnTouchDown = *const fn (i32, u32, i32, i32, i32) callconv(.c) i32;
const FnTouchUp = *const fn (i32, u32, i32) callconv(.c) i32;
const FnKey = *const fn (i32, u32, i32) callconv(.c) i32;
const FnInputText = *const fn (i32, i32, [*:0]const u8) callconv(.c) i32;

const Api = struct {
    connect: FnConnect,
    disconnect: FnDisconnect,
    capture_display: FnCapture,
    get_display_id: FnGetDisplayId,
    touch_down: FnTouchDown,
    touch_up: FnTouchUp,
    key_down: FnKey,
    key_up: FnKey,
    input_text: FnInputText,
};

// DLL 句柄进程内只加载一次（库永不卸载）。
var cached_api: ?Api = null;
var api_mutex: std.Io.Mutex = .init;

fn bindFn(T: type, addr: usize) T {
    const p: *const anyopaque = @ptrFromInt(addr);
    return @ptrCast(@alignCast(p));
}

fn bindOrFail(T: type, lib: HANDLE, name: [*:0]const u8) device.CallError!T {
    const addr = GetProcAddress(lib, name);
    if (addr == 0) return error.DeviceUnavailable;
    return bindFn(T, addr);
}

fn loadNemu(allocator: std.mem.Allocator, io: std.Io, lib_path: []const u8) device.CallError!*const Api {
    if (!supported) return error.DeviceUnavailable;

    api_mutex.lockUncancelable(io);
    defer api_mutex.unlock(io);
    if (cached_api) |*a| return a;

    const path16 = std.unicode.utf8ToUtf16LeAllocZ(allocator, lib_path) catch return error.OutOfMemory;
    defer allocator.free(path16);

    const lib = LoadLibraryExW(path16.ptr, null, LOAD_WITH_ALTERED_SEARCH_PATH) orelse return error.DeviceUnavailable;
    errdefer _ = FreeLibrary(lib);
    const hexec: HANDLE = lib;
    var api: Api = undefined;
    api.connect = try bindOrFail(FnConnect, hexec, "nemu_connect");
    api.disconnect = try bindOrFail(FnDisconnect, hexec, "nemu_disconnect");
    api.capture_display = try bindOrFail(FnCapture, hexec, "nemu_capture_display");
    api.get_display_id = try bindOrFail(FnGetDisplayId, hexec, "nemu_get_display_id");
    api.touch_down = try bindOrFail(FnTouchDown, hexec, "nemu_input_event_finger_touch_down");
    api.touch_up = try bindOrFail(FnTouchUp, hexec, "nemu_input_event_finger_touch_up");
    api.key_down = try bindOrFail(FnKey, hexec, "nemu_input_event_key_down");
    api.key_up = try bindOrFail(FnKey, hexec, "nemu_input_event_key_up");
    api.input_text = try bindOrFail(FnInputText, hexec, "nemu_input_text");
    cached_api = api;
    return &cached_api.?;
}

// 句柄注册表：index -> (handle, refs)，同实例多次 acquire 只 connect 一次。
const HandleEntry = struct { index: i32, handle: i32, refs: u32 };
var registry: std.ArrayList(HandleEntry) = .empty;
var registry_mutex: std.Io.Mutex = .init;

fn registryAcquire(io: std.Io, api: *const Api, root16: [*:0]const u16, index: i32) device.CallError!i32 {
    const alloc = std.heap.smp_allocator;
    registry_mutex.lockUncancelable(io);
    defer registry_mutex.unlock(io);
    for (registry.items) |*e| {
        if (e.index == index) {
            e.refs += 1;
            return e.handle;
        }
    }
    const handle = api.connect(root16, index);
    if (handle == 0) return error.DeviceUnavailable;
    registry.append(alloc, .{ .index = index, .handle = handle, .refs = 1 }) catch {
        api.disconnect(handle);
        return error.OutOfMemory;
    };
    return handle;
}

fn registryRelease(io: std.Io, api: *const Api, index: i32) void {
    registry_mutex.lockUncancelable(io);
    defer registry_mutex.unlock(io);
    for (registry.items, 0..) |*e, i| {
        if (e.index != index) continue;
        e.refs -= 1;
        if (e.refs == 0) {
            const handle = e.handle;
            _ = registry.swapRemove(i);
            api.disconnect(handle);
        }
        return;
    }
}

// ---------------------------------------------------------------- 安装定位

pub const Paths = struct {
    root: []const u8,
    lib_path: []const u8,
    manager_exe: []const u8,

    pub fn deinit(self: *Paths, allocator: std.mem.Allocator) void {
        allocator.free(self.root);
        allocator.free(self.lib_path);
        allocator.free(self.manager_exe);
        self.* = undefined;
    }
};

fn fileExists(io: std.Io, path: []const u8) bool {
    if (std.Io.Dir.path.isAbsolute(path)) {
        std.Io.Dir.accessAbsolute(io, path, .{}) catch return false;
    } else {
        std.Io.Dir.cwd().access(io, path, .{}) catch return false;
    }
    return true;
}

fn joinTwo(allocator: std.mem.Allocator, base: []const u8, tail: []const u8) ![]u8 {
    if (base.len == 0) return allocator.dupe(u8, tail);
    const last = base[base.len - 1];
    if (last == '\\' or last == '/') return std.fmt.allocPrint(allocator, "{s}{s}", .{ base, tail });
    return std.fmt.allocPrint(allocator, "{s}\\{s}", .{ base, tail });
}

const common_roots = [_][]const u8{
    "C:\\Program Files\\Netease\\MuMu",
    "C:\\Program Files\\Netease\\MuMuPlayer-12.0",
    "C:\\Program Files\\Netease\\MuMuPlayer",
    "C:\\Program Files (x86)\\Netease\\MuMu",
    "C:\\Program Files (x86)\\Netease\\MuMuPlayer-12.0",
    "C:\\Program Files (x86)\\Netease\\MuMuPlayer",
    "D:\\Program Files\\Netease\\MuMu",
    "D:\\Program Files\\Netease\\MuMuPlayer-12.0",
    "D:\\Program Files\\Netease\\MuMuPlayer",
    "E:\\Program Files\\Netease\\MuMu",
    "E:\\Program Files\\Netease\\MuMuPlayer-12.0",
    "E:\\Program Files\\Netease\\MuMuPlayer",
    "D:\\Netease\\MuMu",
    "D:\\Netease\\MuMuPlayer-12.0",
    "D:\\Netease\\MuMuPlayer",
    "E:\\Netease\\MuMu",
    "E:\\Netease\\MuMuPlayer-12.0",
    "E:\\Netease\\MuMuPlayer",
};

/// 定位安装目录：AUTOMATION_MUMU_PATH → MuMuNxDevice.exe 进程 → 常见安装路径。
/// 返回 null 表示未找到（字符串归调用方，Paths.deinit 释放）。
pub fn findMuMuPaths(allocator: std.mem.Allocator, io: std.Io) !?Paths {
    if (!supported) return null;

    var roots: std.ArrayList([]const u8) = .empty;
    defer {
        for (roots.items) |r| allocator.free(r);
        roots.deinit(allocator);
    }

    if (env.getAlloc(allocator, "AUTOMATION_MUMU_PATH")) |s| {
        try roots.append(allocator, s);
    }
    if (mumu_win.rootFromProcess(allocator) catch null) |p| {
        try roots.append(allocator, p);
    }
    for (common_roots) |r| {
        try roots.append(allocator, try allocator.dupe(u8, r));
    }

    const layouts = [_][]const u8{ "nx_main", "shell" };
    for (roots.items) |root| {
        for (layouts) |layout| {
            const lib = joinTwo(allocator, root, layout) catch continue;
            defer allocator.free(lib);
            const lib_full = joinTwo(allocator, lib, "sdk\\external_renderer_ipc.dll") catch continue;
            defer allocator.free(lib_full);
            if (!fileExists(io, lib_full)) continue;
            const mgr = joinTwo(allocator, lib, "MuMuManager.exe") catch continue;
            return .{
                .root = try allocator.dupe(u8, root),
                .lib_path = try allocator.dupe(u8, lib_full),
                .manager_exe = mgr,
            };
        }
    }
    return null;
}

// ---------------------------------------------------------------- 实例枚举

pub const Instance = struct {
    index: i32,
    name: []const u8,
    adb_port: i32,
    running: bool,
};

/// 解析 MuMuManager info 输出（{"0": {...}, ...}）。
pub fn parseInstances(allocator: std.mem.Allocator, output: []const u8) ![]Instance {
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, output, .{}) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        return error.InvalidArgument;
    };
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidArgument;

    var list: std.ArrayList(Instance) = .empty;
    errdefer {
        for (list.items) |inst| allocator.free(inst.name);
        list.deinit(allocator);
    }
    var it = parsed.value.object.iterator();
    while (it.next()) |entry| {
        const key = entry.key_ptr.*;
        const val = entry.value_ptr.*;
        if (val != .object) continue;
        const obj = val.object;

        var index: i32 = std.fmt.parseInt(i32, key, 10) catch -1;
        if (obj.get("index")) |iv| {
            index = switch (iv) {
                .string => |s| std.fmt.parseInt(i32, s, 10) catch index,
                .integer => |n| @intCast(n),
                else => index,
            };
        }
        if (index < 0) continue;

        const name: []const u8 = if (obj.get("name")) |nv| switch (nv) {
            .string => |s| s,
            else => "",
        } else "";
        const adb_port: i32 = if (obj.get("adb_port")) |pv| switch (pv) {
            .integer => |n| @intCast(n),
            .string => |s| std.fmt.parseInt(i32, s, 10) catch 0,
            else => 0,
        } else 0;
        const running: bool = if (obj.get("is_process_started")) |rv| switch (rv) {
            .bool => |b| b,
            else => false,
        } else false;

        try list.append(allocator, .{
            .index = index,
            .name = try allocator.dupe(u8, name),
            .adb_port = adb_port,
            .running = running,
        });
    }
    const items = try list.toOwnedSlice(allocator);
    // 实例数极小（个位数到几十），手写插入排序免再探 0.16 排序 API。
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        var j: usize = i;
        while (j > 0 and items[j - 1].index > items[j].index) : (j -= 1) {
            const tmp = items[j - 1];
            items[j - 1] = items[j];
            items[j] = tmp;
        }
    }
    return items;
}

pub fn freeInstances(allocator: std.mem.Allocator, list: []Instance) void {
    for (list) |inst| allocator.free(inst.name);
    allocator.free(list);
}

/// 解析 MuMuManager version 输出（{"version":"6.8.8.0"}）；非法返回 null（同 Maa 的严格校验）。
pub fn parseManagerVersion(output: []const u8) ?[4]i32 {
    var arena_buf: [4096]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    var parsed = std.json.parseFromSlice(std.json.Value, fba.allocator(), output, .{}) catch return null;
    defer parsed.deinit();
    if (parsed.value != .object) return null;
    const vv = parsed.value.object.get("version") orelse return null;
    const version: []const u8 = switch (vv) {
        .string => |s| s,
        else => return null,
    };
    if (version.len == 0) return null;

    var out = [4]i32{ 0, 0, 0, 0 };
    var parts = std.mem.splitScalar(u8, version, '.');
    var i: usize = 0;
    while (parts.next()) |part| {
        if (i >= 4) break;
        if (part.len == 0) return null;
        for (part) |ch| {
            if (!std.ascii.isDigit(ch)) return null;
        }
        out[i] = std.fmt.parseInt(i32, part, 10) catch return null;
        i += 1;
    }
    return out;
}

pub fn versionAtLeast(v: [4]i32, min: [4]i32) bool {
    for (0..4) |i| {
        if (v[i] != min[i]) return v[i] > min[i];
    }
    return true;
}

fn timeoutOf(secs: i64) std.Io.Timeout {
    return .{ .duration = .{ .raw = std.Io.Duration.fromSeconds(secs), .clock = .awake } };
}

/// 跑一条 MuMuManager 命令（info/version），返回 stdout（调用方 free）。
fn runManager(allocator: std.mem.Allocator, io: std.Io, exe: []const u8, args: []const []const u8) device.CallError![]u8 {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(allocator);
    try argv.append(allocator, exe);
    for (args) |a| try argv.append(allocator, a);

    const res = std.process.run(allocator, io, .{
        .argv = argv.items,
        .timeout = timeoutOf(manager_timeout),
    }) catch |err| {
        return switch (err) {
            error.Timeout => error.Timeout,
            error.OutOfMemory => error.OutOfMemory,
            error.FileNotFound => error.DeviceUnavailable,
            else => error.AdbFailed,
        };
    };
    defer allocator.free(res.stderr);
    switch (res.term) {
        .exited => |code| if (code != 0) {
            allocator.free(res.stdout);
            return error.AdbFailed;
        },
        else => {
            allocator.free(res.stdout);
            return error.AdbFailed;
        },
    }
    return res.stdout;
}

/// MuMuManager info --vmindex all → 实例列表（按序号排序）。
pub fn listInstances(allocator: std.mem.Allocator, io: std.Io, paths: *const Paths) device.CallError![]Instance {
    const out = try runManager(allocator, io, paths.manager_exe, &.{ "info", "--vmindex", "all" });
    defer allocator.free(out);
    return parseInstances(allocator, out) catch |err| {
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.DeviceUnavailable,
        };
    };
}

/// MuMuManager 版本是否达到 extras 输入门槛（任一失败按 Maa 语义视为不支持）。
pub fn managerSupportsExtrasInput(allocator: std.mem.Allocator, io: std.Io, manager_exe: []const u8) bool {
    const out = runManager(allocator, io, manager_exe, &.{"version"}) catch return false;
    defer allocator.free(out);
    const v = parseManagerVersion(out) orelse return false;
    return versionAtLeast(v, min_extras_version);
}

/// 解析设备号 "mumu:<index>"；非该格式或序号非法返回 null。
pub fn parseInstanceSerial(serial: []const u8) ?i32 {
    if (!std.mem.startsWith(u8, serial, "mumu:")) return null;
    const rest = serial["mumu:".len..];
    if (rest.len == 0) return null;
    for (rest) |ch| {
        if (!std.ascii.isDigit(ch)) return null;
    }
    return std.fmt.parseInt(i32, rest, 10) catch null;
}

// ---------------------------------------------------------------- 键码映射

/// Android keycode → Linux key code（MuMu nemu 要求 Linux 码）。
/// 表逐项转写自 MaaFramework MuMuPlayerExtras::android_keycode_to_linux_key_code。
pub fn mapAndroidKey(key: i32) ?i32 {
    return switch (key) {
        // Letters
        29 => 30, // A
        30 => 48, // B
        31 => 46, // C
        32 => 32, // D
        33 => 18, // E
        34 => 33, // F
        35 => 34, // G
        36 => 35, // H
        37 => 23, // I
        38 => 36, // J
        39 => 37, // K
        40 => 38, // L
        41 => 50, // M
        42 => 49, // N
        43 => 24, // O
        44 => 25, // P
        45 => 16, // Q
        46 => 19, // R
        47 => 31, // S
        48 => 20, // T
        49 => 22, // U
        50 => 47, // V
        51 => 17, // W
        52 => 45, // X
        53 => 21, // Y
        54 => 44, // Z
        // Numbers (top row)
        7 => 11, // 0
        8 => 2, // 1
        9 => 3, // 2
        10 => 4, // 3
        11 => 5, // 4
        12 => 6, // 5
        13 => 7, // 6
        14 => 8, // 7
        15 => 9, // 8
        16 => 10, // 9
        // Function keys
        131 => 59, // F1
        132 => 60, // F2
        133 => 61, // F3
        134 => 62, // F4
        135 => 63, // F5
        136 => 64, // F6
        137 => 65, // F7
        138 => 66, // F8
        139 => 67, // F9
        140 => 68, // F10
        141 => 87, // F11
        142 => 88, // F12
        // Navigation
        19 => 103, // DPAD_UP
        20 => 108, // DPAD_DOWN
        21 => 105, // DPAD_LEFT
        22 => 106, // DPAD_RIGHT
        23 => 28, // DPAD_CENTER
        // Space, Enter, Backspace, Tab, Escape
        62 => 57, // SPACE
        66 => 28, // ENTER
        67 => 14, // DEL (backspace)
        61 => 15, // TAB
        111 => 1, // ESCAPE
        // Shift, Ctrl, Alt, CapsLock, Meta
        59 => 42, // SHIFT_LEFT
        60 => 54, // SHIFT_RIGHT
        113 => 29, // CTRL_LEFT
        114 => 97, // CTRL_RIGHT
        57 => 56, // ALT_LEFT
        58 => 100, // ALT_RIGHT
        115 => 58, // CAPS_LOCK
        117 => 125, // META_LEFT
        118 => 126, // META_RIGHT
        // Symbols / misc navigation （含 Maa 表中的兼容重复项）
        69 => 15, // TAB (compat)
        68 => 15, // TAB (compat duplicate)
        76 => 127, // MOVE_HOME
        122 => 102, // MOVE_HOME
        123 => 107, // MOVE_END
        124 => 104, // PAGE_UP
        92 => 109, // PAGE_DOWN
        112 => 111, // FORWARD_DEL
        // Misc
        4 => 158, // BACK
        3 => 102, // HOME
        82 => 139, // MENU
        84 => 114, // SEARCH
        85 => 164, // MEDIA_PLAY_PAUSE
        86 => 128, // MEDIA_STOP
        87 => 163, // MEDIA_NEXT
        88 => 165, // MEDIA_PREVIOUS
        89 => 168, // MEDIA_REWIND
        90 => 208, // MEDIA_FAST_FORWARD
        24 => 115, // VOLUME_UP
        25 => 114, // VOLUME_DOWN
        164 => 113, // VOLUME_MUTE
        else => null,
    };
}

/// 未知键码回退原值（与 Maa 一致）。
pub fn androidToLinuxKey(key: i32) i32 {
    return mapAndroidKey(key) orelse key;
}

// ---------------------------------------------------------------- 设备实现

/// 把自上而下行序的源帧逐行逆序拷到 dst（MuMu 原始帧自下而上）。
pub fn flipRows(src: []const u8, w: u32, h: u32, dst: []u8) void {
    const row: usize = @intCast(@as(u64, w) * 4);
    const hh: usize = h;
    for (0..hh) |y| {
        const s = src[(hh - 1 - y) * row ..][0..row];
        @memcpy(dst[y * row ..][0..row], s);
    }
}

/// 原地逐行翻转（少量代码路径用；高频 Context 路径走 resize_flipped 跳过全帧翻转）。
pub fn flipRowsInPlace(pix: []u8, w: u32, h: u32) void {
    const row: usize = @as(usize, w) * 4;
    const hh: usize = h;
    var y: usize = 0;
    while (y < hh / 2) : (y += 1) {
        const a = pix[y * row ..][0..row];
        const b = pix[(hh - 1 - y) * row ..][0..row];
        var x: usize = 0;
        while (x + 4 <= row) : (x += 4) {
            const tmp = a[x..][0..4].*;
            a[x..][0..4].* = b[x..][0..4].*;
            b[x..][0..4].* = tmp;
        }
    }
}

pub const MuMuDevice = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    api: ?*const Api = null,
    handle: i32 = 0,
    index: i32,
    root: []const u8,

    mu: std.Io.Mutex = .init,
    /// 手势/按键序列锁（锁序固定 input_mu -> mu）：sleep 期间释放 mu，
    /// 避免 500–620 ms 滑动阻塞 capture_display，同时保证单次 IPC 调用仍串行。
    input_mu: std.Io.Mutex = .init,
    width: i32 = 0,
    height: i32 = 0,

    last_mu: std.Io.Mutex = .init,
    last_error: []const u8 = "",

    /// 连接指定实例并探测尺寸（完整帧由调用方 screenshot 时取，失败即报错）。
    pub fn init(allocator: std.mem.Allocator, io: std.Io, paths: *const Paths, index: i32) device.CallError!*MuMuDevice {
        if (!supported) return error.DeviceUnavailable;

        const self = allocator.create(MuMuDevice) catch return error.OutOfMemory;
        self.* = .{
            .allocator = allocator,
            .io = io,
            .index = index,
            .root = allocator.dupe(u8, paths.root) catch {
                allocator.destroy(self);
                return error.OutOfMemory;
            },
        };
        errdefer self.deinit();

        const api = loadNemu(allocator, io, paths.lib_path) catch |err| {
            var buf: [512]u8 = undefined;
            if (std.fmt.bufPrint(&buf, "加载 {s} 失败", .{paths.lib_path})) |m| self.setLastErrorCopy(m) else |_| {}
            return err;
        };
        self.api = api;

        const root16 = std.unicode.utf8ToUtf16LeAllocZ(allocator, paths.root) catch return error.OutOfMemory;
        defer allocator.free(root16);
        const handle = registryAcquire(io, api, root16.ptr, index) catch |err| {
            var buf: [512]u8 = undefined;
            if (std.fmt.bufPrint(&buf, "nemu_connect 失败（实例 {d}，路径 {s}）", .{ index, paths.root })) |m| self.setLastErrorCopy(m) else |_| {}
            return err;
        };
        self.handle = handle;

        self.mu.lockUncancelable(io);
        defer self.mu.unlock(io);
        try self.probeSizeLocked();

        return self;
    }

    pub fn deinit(self: *MuMuDevice) void {
        if (self.api) |api| {
            if (self.handle != 0) registryRelease(self.io, api, self.index);
        }
        const a = self.allocator;
        a.free(self.root);
        if (self.last_error.len > 0) a.free(self.last_error);
        a.destroy(self);
    }

    pub fn lastErrorDup(self: *MuMuDevice, allocator: std.mem.Allocator) ![]u8 {
        self.last_mu.lockUncancelable(self.io);
        defer self.last_mu.unlock(self.io);
        return allocator.dupe(u8, self.last_error);
    }

    fn setLastErrorOwned(self: *MuMuDevice, msg: []u8) void {
        self.last_mu.lockUncancelable(self.io);
        defer self.last_mu.unlock(self.io);
        if (self.last_error.len > 0) self.allocator.free(self.last_error);
        self.last_error = msg;
    }

    fn setLastErrorCopy(self: *MuMuDevice, msg: []const u8) void {
        const owned = self.allocator.dupe(u8, msg) catch return;
        self.setLastErrorOwned(owned);
    }

    pub fn asDevice(self: *MuMuDevice) device.Device {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: device.VTable = .{
        .screenshot = screenshotFn,
        .screenshot_into = screenshotIntoFn,
        .screenshot_raw_into = screenshotRawIntoFn,
        .tap = tapFn,
        .swipe = swipeFn,
        .swipe_hold = swipeHoldFn,
        .drag_hold = dragHoldFn,
        .touch_down = touchDownFn,
        .touch_move = touchDownFn,
        .touch_up = touchUpFn,
        .key = keyFn,
        .text = textFn,
        .launch_app = notImplFn,
        .stop_app = notImplFn,
    };

    fn selfOf(ptr: *anyopaque) *MuMuDevice {
        return @ptrCast(@alignCast(ptr));
    }

    fn notImplFn(ptr: *anyopaque, pkg: []const u8) device.CallError!void {
        _ = .{ ptr, pkg };
        return error.NotImplemented;
    }

    /// "default" 显示 id 可能随应用启停变化，永不缓存。
    fn resolveDisplayLocked(self: *MuMuDevice) u32 {
        const api = self.api.?;
        const id = api.get_display_id(self.handle, "default", 0);
        if (id < 0) return 0;
        return @intCast(id);
    }

    /// 尺寸探测（mu 已持有）；不再分配设备内部全帧缓冲，抓帧直接写调用方 dst。
    fn probeSizeLocked(self: *MuMuDevice) device.CallError!void {
        if (self.width > 0 and self.height > 0) return;
        const api = self.api.?;
        const disp = self.resolveDisplayLocked();
        var w: i32 = 0;
        var h: i32 = 0;
        const ret = api.capture_display(self.handle, disp, 0, &w, &h, null);
        if (ret != 0) {
            var buf: [96]u8 = undefined;
            if (std.fmt.bufPrint(&buf, "nemu_capture_display(探测尺寸) 返回 {d}", .{ret})) |m| self.setLastErrorCopy(m) else |_| {}
            return error.DeviceUnavailable;
        }
        if (w <= 0 or h <= 0 or w > 20000 or h > 20000) {
            self.setLastErrorCopy("nemu 返回无效分辨率");
            return error.BadFrame;
        }
        self.width = w;
        self.height = h;
    }

    /// 采集最新一帧按设备原始行序直接写入 dst 缓冲（mu 已持有），尺寸变化时重分配并重试一次。
    fn captureIntoLocked(self: *MuMuDevice, allocator: std.mem.Allocator, dst: *vision.RgbaImage) device.CallError!void {
        const api = self.api orelse return error.DeviceUnavailable;
        try self.probeSizeLocked();
        const disp = self.resolveDisplayLocked();
        var attempt: usize = 0;
        while (attempt < 2) : (attempt += 1) {
            const w: u32 = @intCast(self.width);
            const h: u32 = @intCast(self.height);
            const wh = std.math.mul(usize, w, h) catch return error.BadFrame;
            const total = std.math.mul(usize, wh, 4) catch return error.BadFrame;
            const buf_len_i32 = std.math.cast(i32, total) orelse return error.BadFrame;
            if (dst.width != w or dst.height != h or dst.pix.len != total) {
                const fresh = allocator.alloc(u8, total) catch return error.OutOfMemory;
                if (dst.pix.len > 0) allocator.free(dst.pix);
                dst.pix = fresh;
                dst.width = w;
                dst.height = h;
            }
            var cw: i32 = self.width;
            var ch: i32 = self.height;
            const ret = api.capture_display(self.handle, disp, buf_len_i32, &cw, &ch, dst.pix.ptr);
            if (ret != 0) {
                var buf: [96]u8 = undefined;
                if (std.fmt.bufPrint(&buf, "nemu_capture_display 返回 {d}", .{ret})) |m| self.setLastErrorCopy(m) else |_| {}
                return error.DeviceUnavailable;
            }
            if (cw == self.width and ch == self.height) return;
            if (cw <= 0 or ch <= 0 or cw > 20000 or ch > 20000) {
                self.setLastErrorCopy("nemu 返回无效分辨率");
                return error.BadFrame;
            }
            self.width = cw;
            self.height = ch;
        }
        self.setLastErrorCopy("nemu_capture_display 重试后仍不一致");
        return error.BadFrame;
    }

    fn screenshotFn(ptr: *anyopaque, allocator: std.mem.Allocator) device.CallError!vision.RgbaImage {
        const self = selfOf(ptr);
        self.mu.lockUncancelable(self.io);
        defer self.mu.unlock(self.io);
        var img = vision.RgbaImage{ .width = 0, .height = 0, .pix = &.{} };
        errdefer if (img.pix.len > 0) allocator.free(img.pix);
        try self.captureIntoLocked(allocator, &img);
        flipRowsInPlace(img.pix, img.width, img.height);
        return img;
    }

    /// 复用调用方 dst 缓冲抓帧（仅尺寸变化时重分配），供 Context.refresh 双缓冲路径使用；
    /// 输出为正面行序（原地翻转，不再经设备内部缓冲）。
    fn screenshotIntoFn(ptr: *anyopaque, allocator: std.mem.Allocator, dst: *vision.RgbaImage) device.CallError!void {
        const self = selfOf(ptr);
        self.mu.lockUncancelable(self.io);
        defer self.mu.unlock(self.io);
        try self.captureIntoLocked(allocator, dst);
        flipRowsInPlace(dst.pix, dst.width, dst.height);
    }

    /// 抓帧到 dst 但保持设备原始（bottom-up）行序；供 Context 用 resize_flipped 跳过全帧翻转。
    fn screenshotRawIntoFn(ptr: *anyopaque, allocator: std.mem.Allocator, dst: *vision.RgbaImage) device.CallError!void {
        const self = selfOf(ptr);
        self.mu.lockUncancelable(self.io);
        defer self.mu.unlock(self.io);
        try self.captureIntoLocked(allocator, dst);
    }

    /// 整段手势在 input_mu 内串行化（防止多手势交错），每次 IPC 调用单独持 mu，
    /// sleep 期间释放 mu 让 capture_display 不被 500–620 ms 滑动阻塞。
    fn touchGesture(self: *MuMuDevice, x1: f64, y1: f64, x2: f64, y2: f64, ms: i32, hold_ms: i32) device.CallError!void {
        const api = self.api orelse return error.DeviceUnavailable;
        self.input_mu.lockUncancelable(self.io);
        defer self.input_mu.unlock(self.io);

        var disp: u32 = 0;
        var ax: i32 = 0;
        var ay: i32 = 0;
        var bx: i32 = 0;
        var by: i32 = 0;
        const pointer: i32 = 1; // MuMu 从 1 开始（MAA 同款换算）
        {
            self.mu.lockUncancelable(self.io);
            defer self.mu.unlock(self.io);
            try self.probeSizeLocked();
            disp = self.resolveDisplayLocked();
            ax = device_adb.normToPx(x1, self.width);
            ay = device_adb.normToPx(y1, self.height);
            bx = device_adb.normToPx(x2, self.width);
            by = device_adb.normToPx(y2, self.height);
            if (api.touch_down(self.handle, disp, pointer, ax, ay) != 0) {
                self.setLastErrorCopy("nemu touch_down 失败");
                return error.DeviceUnavailable;
            }
        }
        if (ms > 0) {
            const steps: i32 = @max(2, @divTrunc(ms, 16));
            var i: i32 = 1;
            while (i <= steps) : (i += 1) {
                const t = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(steps));
                const cx: i32 = @intFromFloat(@as(f64, @floatFromInt(ax)) + (@as(f64, @floatFromInt(bx)) - @as(f64, @floatFromInt(ax))) * t);
                const cy: i32 = @intFromFloat(@as(f64, @floatFromInt(ay)) + (@as(f64, @floatFromInt(by)) - @as(f64, @floatFromInt(ay))) * t);
                self.mu.lockUncancelable(self.io);
                _ = api.touch_down(self.handle, disp, pointer, cx, cy);
                self.mu.unlock(self.io);
                self.io.sleep(std.Io.Duration.fromMilliseconds(16), .awake) catch {};
            }
        }
        if (ms == 0 and hold_ms == 0) {
            // MuMu 立即 down→up 偶发 touch_up 卡死（实机 2026-12-23 选卡只选中第一张后整线程阻塞）；
            // 对齐 MaaFramework click 的 50ms 按下保持，sleep 期间不持 mu 不挡抓帧。
            self.io.sleep(std.Io.Duration.fromMilliseconds(50), .awake) catch {};
        }
        if (hold_ms > 0) {
            self.io.sleep(std.Io.Duration.fromMilliseconds(hold_ms), .awake) catch {};
        }
        self.mu.lockUncancelable(self.io);
        defer self.mu.unlock(self.io);
        if (api.touch_up(self.handle, disp, pointer) != 0) {
            self.setLastErrorCopy("nemu touch_up 失败");
            return error.DeviceUnavailable;
        }
    }

    fn touchDownFn(ptr: *anyopaque, x: f64, y: f64) device.CallError!void {
        return selfOf(ptr).touchDownPoint(x, y);
    }

    fn touchUpFn(ptr: *anyopaque) device.CallError!void {
        const self = selfOf(ptr);
        const api = self.api orelse return error.DeviceUnavailable;
        self.input_mu.lockUncancelable(self.io);
        defer self.input_mu.unlock(self.io);
        var disp: u32 = 0;
        self.mu.lockUncancelable(self.io);
        defer self.mu.unlock(self.io);
        try self.probeSizeLocked();
        disp = self.resolveDisplayLocked();
        if (api.touch_up(self.handle, disp, 1) != 0) {
            self.setLastErrorCopy("nemu touch_up 失败");
            return error.DeviceUnavailable;
        }
    }

    fn touchDownPoint(self: *MuMuDevice, x: f64, y: f64) device.CallError!void {
        const api = self.api orelse return error.DeviceUnavailable;
        self.input_mu.lockUncancelable(self.io);
        defer self.input_mu.unlock(self.io);
        self.mu.lockUncancelable(self.io);
        defer self.mu.unlock(self.io);
        try self.probeSizeLocked();
        const disp = self.resolveDisplayLocked();
        const ax = device_adb.normToPx(x, self.width);
        const ay = device_adb.normToPx(y, self.height);
        if (api.touch_down(self.handle, disp, 1, ax, ay) != 0) {
            self.setLastErrorCopy("nemu touch_down 失败");
            return error.DeviceUnavailable;
        }
    }

    fn tapFn(ptr: *anyopaque, x: f64, y: f64) device.CallError!void {
        return selfOf(ptr).touchGesture(x, y, x, y, 0, 0);
    }

    fn swipeFn(ptr: *anyopaque, x1: f64, y1: f64, x2: f64, y2: f64, ms: i32) device.CallError!void {
        return selfOf(ptr).touchGesture(x1, y1, x2, y2, ms, 0);
    }

    fn swipeHoldFn(ptr: *anyopaque, x1: f64, y1: f64, x2: f64, y2: f64, ms: i32, hold_ms: i32) device.CallError!void {
        return selfOf(ptr).touchGesture(x1, y1, x2, y2, ms, hold_ms);
    }

    fn dragHoldFn(ptr: *anyopaque, x1: f64, y1: f64, x2: f64, y2: f64, hold_ms: i32, ms: i32) device.CallError!void {
        return selfOf(ptr).touchDragGesture(x1, y1, x2, y2, hold_ms, ms);
    }

    /// 长按拖动：按下后先在起点按住 hold_ms，再按 16ms 步进拖动到终点并抬手。
    fn touchDragGesture(self: *MuMuDevice, x1: f64, y1: f64, x2: f64, y2: f64, hold_ms: i32, ms: i32) device.CallError!void {
        const api = self.api orelse return error.DeviceUnavailable;
        self.input_mu.lockUncancelable(self.io);
        defer self.input_mu.unlock(self.io);
        var disp: u32 = 0;
        var ax: i32 = 0;
        var ay: i32 = 0;
        var bx: i32 = 0;
        var by: i32 = 0;
        const pointer: i32 = 1;
        {
            self.mu.lockUncancelable(self.io);
            defer self.mu.unlock(self.io);
            try self.probeSizeLocked();
            disp = self.resolveDisplayLocked();
            ax = device_adb.normToPx(x1, self.width);
            ay = device_adb.normToPx(y1, self.height);
            bx = device_adb.normToPx(x2, self.width);
            by = device_adb.normToPx(y2, self.height);
            if (api.touch_down(self.handle, disp, pointer, ax, ay) != 0) {
                self.setLastErrorCopy("nemu touch_down(drag) 失败");
                return error.DeviceUnavailable;
            }
        }
        if (hold_ms > 0) {
            self.io.sleep(std.Io.Duration.fromMilliseconds(hold_ms), .awake) catch {};
        }
        if (ms > 0) {
            const steps: i32 = @max(2, @divTrunc(ms, 16));
            var i: i32 = 1;
            while (i <= steps) : (i += 1) {
                const t = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(steps));
                const cx: i32 = @intFromFloat(@as(f64, @floatFromInt(ax)) + (@as(f64, @floatFromInt(bx)) - @as(f64, @floatFromInt(ax))) * t);
                const cy: i32 = @intFromFloat(@as(f64, @floatFromInt(ay)) + (@as(f64, @floatFromInt(by)) - @as(f64, @floatFromInt(ay))) * t);
                self.mu.lockUncancelable(self.io);
                _ = api.touch_down(self.handle, disp, pointer, cx, cy);
                self.mu.unlock(self.io);
                self.io.sleep(std.Io.Duration.fromMilliseconds(16), .awake) catch {};
            }
        }
        self.mu.lockUncancelable(self.io);
        defer self.mu.unlock(self.io);
        if (api.touch_up(self.handle, disp, pointer) != 0) {
            self.setLastErrorCopy("nemu touch_up(drag) 失败");
            return error.DeviceUnavailable;
        }
    }

    fn keyFn(ptr: *anyopaque, android_key: i32) device.CallError!void {
        const self = selfOf(ptr);
        const api = self.api orelse return error.DeviceUnavailable;
        self.input_mu.lockUncancelable(self.io);
        defer self.input_mu.unlock(self.io);

        const linux_key = mapAndroidKey(android_key) orelse blk: {
            std.debug.print("[warn] MuMu 未知 Android 按键码 {d}，直传\n", .{android_key});
            break :blk android_key;
        };
        var disp: u32 = 0;
        {
            self.mu.lockUncancelable(self.io);
            defer self.mu.unlock(self.io);
            disp = self.resolveDisplayLocked();
            if (api.key_down(self.handle, disp, linux_key) != 0) {
                self.setLastErrorCopy("nemu key_down 失败");
                return error.DeviceUnavailable;
            }
        }
        self.io.sleep(std.Io.Duration.fromMilliseconds(30), .awake) catch {};
        self.mu.lockUncancelable(self.io);
        defer self.mu.unlock(self.io);
        if (api.key_up(self.handle, disp, linux_key) != 0) {
            self.setLastErrorCopy("nemu key_up 失败");
            return error.DeviceUnavailable;
        }
    }

    fn textFn(ptr: *anyopaque, s: []const u8) device.CallError!void {
        const self = selfOf(ptr);
        const api = self.api orelse return error.DeviceUnavailable;
        self.mu.lockUncancelable(self.io);
        defer self.mu.unlock(self.io);

        const z = self.allocator.dupeSentinel(u8, s, 0) catch return error.OutOfMemory;
        defer self.allocator.free(z);
        if (api.input_text(self.handle, @intCast(s.len), z.ptr) != 0) {
            self.setLastErrorCopy("nemu input_text 失败");
            return error.DeviceUnavailable;
        }
    }
};

// ---------------------------------------------------------------- 测试

test "实例 JSON 解析（真实 MuMuManager 输出样本）" {
    const testing = std.testing;
    const sample =
        "{\n" ++
        "  \"0\": {\n" ++
        "    \"adb_port\": 16384,\n" ++
        "    \"index\": \"0\",\n" ++
        "    \"is_process_started\": true,\n" ++
        "    \"name\": \"MuMu安卓设备\"\n" ++
        "  },\n" ++
        "  \"1\": {\n" ++
        "    \"adb_port\": 5555,\n" ++
        "    \"index\": \"1\",\n" ++
        "    \"is_process_started\": false,\n" ++
        "    \"name\": \"MuMu安卓设备-1\"\n" ++
        "  }\n" ++
        "}\n";
    const list = try parseInstances(testing.allocator, sample);
    defer freeInstances(testing.allocator, list);
    try testing.expectEqual(@as(usize, 2), list.len);
    try testing.expectEqual(@as(i32, 0), list[0].index);
    try testing.expectEqualStrings("MuMu安卓设备", list[0].name);
    try testing.expectEqual(@as(i32, 16384), list[0].adb_port);
    try testing.expect(list[0].running);
    try testing.expectEqual(@as(i32, 1), list[1].index);
    try testing.expect(!list[1].running);
}

test "MuMuManager 版本解析与门槛" {
    const v = parseManagerVersion("{\"version\":\"6.8.8.0\"}").?;
    try std.testing.expectEqual([4]i32{ 6, 8, 8, 0 }, v);
    try std.testing.expect(versionAtLeast(v, min_extras_version));
    try std.testing.expect(versionAtLeast(.{ 6, 3, 2, 0 }, min_extras_version));
    try std.testing.expect(!versionAtLeast(.{ 6, 3, 1, 9 }, min_extras_version));
    try std.testing.expect(!versionAtLeast(.{ 5, 9, 9, 9 }, min_extras_version));
    try std.testing.expect(versionAtLeast(.{ 7, 0, 0, 0 }, min_extras_version));
    try std.testing.expectEqual(@as(?[4]i32, null), parseManagerVersion("{\"version\":\"6.x\"}"));
    try std.testing.expectEqual(@as(?[4]i32, null), parseManagerVersion("not json"));
}

test "Android→Linux 键码映射关键项" {
    try std.testing.expectEqual(@as(i32, 158), androidToLinuxKey(4)); // BACK
    try std.testing.expectEqual(@as(i32, 102), androidToLinuxKey(3)); // HOME
    try std.testing.expectEqual(@as(i32, 28), androidToLinuxKey(66)); // ENTER
    try std.testing.expectEqual(@as(i32, 1), androidToLinuxKey(111)); // ESCAPE
    try std.testing.expectEqual(@as(i32, 30), androidToLinuxKey(29)); // A
    try std.testing.expectEqual(@as(i32, 11), androidToLinuxKey(7)); // 0
    try std.testing.expectEqual(@as(i32, 103), androidToLinuxKey(19)); // DPAD_UP
    try std.testing.expectEqual(@as(i32, 57), androidToLinuxKey(62)); // SPACE
    try std.testing.expectEqual(@as(i32, 59), androidToLinuxKey(131)); // F1
    try std.testing.expectEqual(@as(i32, 115), androidToLinuxKey(24)); // VOLUME_UP
    try std.testing.expectEqual(@as(?i32, null), mapAndroidKey(9999));
    try std.testing.expectEqual(@as(i32, 9999), androidToLinuxKey(9999));
}

test "mumu 序列号解析" {
    try std.testing.expectEqual(@as(?i32, 0), parseInstanceSerial("mumu:0"));
    try std.testing.expectEqual(@as(?i32, 12), parseInstanceSerial("mumu:12"));
    try std.testing.expectEqual(@as(?i32, null), parseInstanceSerial("mumu:"));
    try std.testing.expectEqual(@as(?i32, null), parseInstanceSerial("mumu:abc"));
    try std.testing.expectEqual(@as(?i32, null), parseInstanceSerial("mumu:-1"));
    try std.testing.expectEqual(@as(?i32, null), parseInstanceSerial("127.0.0.1:16384"));
}

test "帧行翻转" {
    const testing = std.testing;
    // 2x2：源行序自下而上 [row1, row0]，翻转后期望 [row0, row1]
    const src = [_]u8{ 10, 11, 12, 13, 14, 15, 16, 17, 1, 2, 3, 4, 5, 6, 7, 8 };
    var dst: [16]u8 = undefined;
    flipRows(&src, 2, 2, &dst);
    try testing.expectEqualSlices(u8, &.{ 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17 }, &dst);
}

// 真机集成（默认跳过，需本机装 MuMu 且有运行中实例）：
//   AUTOMATION_MUMU_TEST=1 zig build test             # 自动选第一个运行中实例
//   AUTOMATION_MUMU_TEST=0 zig build test             # 指定实例 0
// 会对设备点一次屏幕中央并敲 BACK。
test "MuMu 真机冒烟（AUTOMATION_MUMU_TEST 门控）" {
    const testing = std.testing;
    const gate_s = env.getAlloc(testing.allocator, "AUTOMATION_MUMU_TEST") orelse return;
    defer testing.allocator.free(gate_s);
    if (!supported) return error.SkipZigTest;

    var paths = (try findMuMuPaths(testing.allocator, testing.io)) orelse return error.SkipZigTest;
    defer paths.deinit(testing.allocator);
    std.debug.print("[mumu-test] root={s} lib={s}\n", .{ paths.root, paths.lib_path });

    const insts = try listInstances(testing.allocator, testing.io, &paths);
    defer freeInstances(testing.allocator, insts);

    var index: i32 = std.fmt.parseInt(i32, gate_s, 10) catch -1;
    if (index < 0) {
        var found: ?i32 = null;
        for (insts) |inst| {
            if (inst.running) {
                found = inst.index;
                break;
            }
        }
        index = found orelse return error.SkipZigTest;
    }

    const dev = try MuMuDevice.init(testing.allocator, testing.io, &paths, index);
    defer dev.deinit();
    const api_dev = dev.asDevice();

    var img = try api_dev.screenshot(testing.allocator);
    defer img.deinit(testing.allocator);
    try testing.expect(img.width > 0 and img.height > 0);
    try testing.expectEqual(@as(usize, @intCast(@as(u64, img.width) * img.height * 4)), img.pix.len);
    std.debug.print("[mumu-test] 实例 {d} 帧 {d}x{d}\n", .{ index, img.width, img.height });

    // 连拍 20 帧测速
    const t0 = std.Io.Timestamp.now(testing.io, .awake).toNanoseconds();
    for (0..20) |_| {
        var f = try api_dev.screenshot(testing.allocator);
        f.deinit(testing.allocator);
    }
    const t1 = std.Io.Timestamp.now(testing.io, .awake).toNanoseconds();
    const avg_ms = @divTrunc(@divTrunc(t1 - t0, 20), 1_000_000);
    std.debug.print("[mumu-test] 20 帧平均 {d} ms（约 {d} fps）\n", .{ avg_ms, if (avg_ms > 0) @divTrunc(1000, avg_ms) else 999 });

    try api_dev.tap(0.5, 0.5);
    try api_dev.swipe(0.5, 0.5, 0.55, 0.5, 300);
    try api_dev.key(device.key_back);
    try api_dev.text("hi");
}
