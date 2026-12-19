//! Windows 进程快照定位 MuMu 安装根目录。
//!
//! Zig 0.16 的 std.os.windows 没有 Toolhelp 绑定，CreateToolhelp32Snapshot /
//! Process32FirstW / QueryFullProcessImageNameW 在此自声明 extern（稳定 Win32 API）。
//! 原理：找到 MuMuNxDevice.exe（v5+）→ 取其完整路径 → 上溯 4 层：
//!   ...\MuMu\nx_device\15.0\shell\MuMuNxDevice.exe → ...\MuMu

const std = @import("std");

pub const supported = @import("builtin").os.tag == .windows;

const HANDLE = std.os.windows.HANDLE;

const TH32CS_SNAPPROCESS: u32 = 0x0000_0002;
const PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;

const PROCESSENTRY32W = extern struct {
    dwSize: u32,
    cntUsage: u32,
    th32ProcessID: u32,
    th32DefaultHeapID: usize, // ULONG_PTR
    th32ModuleID: u32,
    cntThreads: u32,
    th32ParentProcessID: u32,
    pcPriClassBase: i32, // LONG
    dwFlags: u32,
    szExeFile: [260]u16,
};

extern "kernel32" fn CreateToolhelp32Snapshot(dwFlags: u32, th32ProcessID: u32) HANDLE;
extern "kernel32" fn Process32FirstW(hSnapshot: HANDLE, lppe: *PROCESSENTRY32W) i32;
extern "kernel32" fn Process32NextW(hSnapshot: HANDLE, lppe: *PROCESSENTRY32W) i32;
extern "kernel32" fn OpenProcess(dwDesiredAccess: u32, bInheritHandle: i32, dwProcessId: u32) ?HANDLE;
extern "kernel32" fn QueryFullProcessImageNameW(hProcess: HANDLE, dwFlags: u32, lpExeName: [*]u16, lpdwSize: *u32) i32;
extern "kernel32" fn CloseHandle(hObject: HANDLE) i32;

fn invalidHandle() HANDLE {
    return @ptrFromInt(std.math.maxInt(usize));
}

/// 取路径的父目录（去掉最后一截）；无分隔符时返回 null。
pub fn parentDir(path: []const u8) ?[]const u8 {
    const idx = std.mem.lastIndexOfAny(u8, path, "\\/") orelse return null;
    if (idx == 0) return null;
    return path[0..idx];
}

fn eqlAsciiIgnoreCase(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        if (std.ascii.toLower(ca) != std.ascii.toLower(cb)) return false;
    }
    return true;
}

fn processImagePath(allocator: std.mem.Allocator, pid: u32) !?[]u8 {
    // Win32 OpenProcess 失败返回 NULL（不同于 CreateToolhelp32Snapshot 的 INVALID_HANDLE_VALUE）。
    const h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid) orelse return null;
    defer _ = CloseHandle(h);

    var buf: [1024]u16 = undefined;
    var size: u32 = @intCast(buf.len);
    if (QueryFullProcessImageNameW(h, 0, &buf, &size) == 0) return null;
    return std.unicode.utf16LeToUtf8Alloc(allocator, buf[0..size]) catch return null;
}

/// 找 MuMuNxDevice.exe 进程并反推安装根目录；找不到返回 null（分配归调用方）。
pub fn rootFromProcess(allocator: std.mem.Allocator) !?[]u8 {
    if (!supported) return null;

    const snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == invalidHandle()) return null;
    defer _ = CloseHandle(snap);

    var entry: PROCESSENTRY32W = undefined;
    entry.dwSize = @sizeOf(PROCESSENTRY32W);
    if (Process32FirstW(snap, &entry) == 0) return null;

    while (true) {
        const name_len = std.mem.indexOfScalar(u16, &entry.szExeFile, 0) orelse entry.szExeFile.len;
        const name16 = entry.szExeFile[0..name_len];
        var is_mumu = name16.len == "MuMuNxDevice.exe".len;
        if (is_mumu) {
            for (name16, 0..) |ch, i| {
                if (ch >= 128 or std.ascii.toLower(@intCast(ch)) != std.ascii.toLower("MuMuNxDevice.exe"[i])) {
                    is_mumu = false;
                    break;
                }
            }
        }
        if (is_mumu) {
            const img = (try processImagePath(allocator, entry.th32ProcessID)) orelse return null;
            defer allocator.free(img);
            // 上溯 4 层：shell → 版本号 → nx_device → MuMu
            var cur: []const u8 = img;
            var n: usize = 0;
            while (n < 4) : (n += 1) {
                cur = parentDir(cur) orelse return null;
            }
            return @as(?[]u8, try allocator.dupe(u8, cur));
        }
        if (Process32NextW(snap, &entry) == 0) break;
    }
    return null;
}

test "parentDir 上溯" {
    const p = "E:\\Program Files\\Netease\\MuMu\\nx_device\\15.0\\shell\\MuMuNxDevice.exe";
    var cur: []const u8 = p;
    for (0..4) |_| cur = parentDir(cur).?;
    try std.testing.expectEqualStrings("E:\\Program Files\\Netease\\MuMu", cur);
    try std.testing.expectEqual(@as(?[]const u8, null), parentDir("MuMu"));
}

test "进程快照不崩（有无 MuMu 都不失败）" {
    const found = try rootFromProcess(std.testing.allocator);
    if (found) |p| {
        defer std.testing.allocator.free(p);
        try std.testing.expect(p.len > 0);
        try std.testing.expect(eqlAsciiIgnoreCase(p[p.len - 4 ..], "MuMu"));
    }
}

test "processImagePath 对无效 PID 返回 null（OpenProcess 失败返回 NULL）" {
    const got = try processImagePath(std.testing.allocator, 0);
    try std.testing.expectEqual(@as(?[]u8, null), got);
}
