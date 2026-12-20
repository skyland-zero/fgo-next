//! automation_stb.dll 动态加载封装（stb_image 解码 + stb_image_write PNG/JPEG 编码）。
//!
//! 通过 LoadLibraryExW 加载独立的 automation_stb.dll，使主可执行文件保持零 C 源码、
//! 零 libc 依赖，从而能在 Debug 模式下使用 Zig 自研后端极速编译。

const std = @import("std");
const builtin = @import("builtin");
const env = @import("../env.zig");

pub const supported = builtin.os.tag == .windows;

const HANDLE = std.os.windows.HANDLE;

extern "kernel32" fn LoadLibraryExW(lpLibFileName: [*:0]const u16, hFile: ?HANDLE, dwFlags: u32) ?HANDLE;
extern "kernel32" fn GetProcAddress(hModule: HANDLE, lpProcName: [*:0]const u8) usize;
extern "kernel32" fn GetModuleFileNameW(hModule: ?HANDLE, lpFilename: [*]u16, nSize: u32) u32;

const LOAD_WITH_ALTERED_SEARCH_PATH: u32 = 0x0000_0008;

pub const WriteCallback = *const fn (?*anyopaque, ?*anyopaque, c_int) callconv(.c) void;
pub const FnLoadFromMemory = *const fn ([*]const u8, c_int, *c_int, *c_int, *c_int, c_int) callconv(.c) ?[*]u8;
pub const FnImageFree = *const fn (?*anyopaque) callconv(.c) void;
pub const FnWriteJpgToFunc = *const fn (WriteCallback, ?*anyopaque, c_int, c_int, c_int, [*]const u8, c_int) callconv(.c) c_int;
pub const FnWritePngToFunc = *const fn (WriteCallback, ?*anyopaque, c_int, c_int, c_int, [*]const u8, c_int) callconv(.c) c_int;

pub const Api = struct {
    load_from_memory: FnLoadFromMemory,
    image_free: FnImageFree,
    write_jpg_to_func: FnWriteJpgToFunc,
    write_png_to_func: FnWritePngToFunc,
};

/// 收集 stb_write_*_to_func 回调输出的内存缓冲（供 jpeg.zig / png.zig 共用）。
pub const WriteSink = struct {
    allocator: std.mem.Allocator,
    buf: std.ArrayList(u8) = .empty,
    failed: bool = false,

    pub fn deinit(self: *WriteSink) void {
        self.buf.deinit(self.allocator);
    }
};

pub fn writeCallback(ctx: ?*anyopaque, data: ?*anyopaque, size: c_int) callconv(.c) void {
    const sink: *WriteSink = @ptrCast(@alignCast(ctx orelse return));
    if (size <= 0) return;
    const bytes: [*]const u8 = @ptrCast(data orelse return);
    sink.buf.appendSlice(sink.allocator, bytes[0..@intCast(size)]) catch {
        sink.failed = true;
    };
}

var spin_lock: std.atomic.Value(u8) = .init(0);
var cached_api: ?Api = null;
var cached_api_ready: std.atomic.Value(bool) = .init(false);

fn bindFn(T: type, addr: usize) T {
    const p: *const anyopaque = @ptrFromInt(addr);
    return @ptrCast(@alignCast(p));
}

fn tryLoad(allocator: std.mem.Allocator, lib_path: []const u8) ?Api {
    const path16 = std.unicode.utf8ToUtf16LeAllocZ(allocator, lib_path) catch return null;
    defer allocator.free(path16);
    const lib = LoadLibraryExW(path16.ptr, null, LOAD_WITH_ALTERED_SEARCH_PATH) orelse return null;
    const p_load = GetProcAddress(lib, "automation_stbi_load_from_memory");
    const p_free = GetProcAddress(lib, "automation_stbi_image_free");
    const p_jpg = GetProcAddress(lib, "automation_stbi_write_jpg_to_func");
    const p_png = GetProcAddress(lib, "automation_stbi_write_png_to_func");
    if (p_load == 0 or p_free == 0 or p_jpg == 0 or p_png == 0) return null;
    return .{
        .load_from_memory = bindFn(FnLoadFromMemory, p_load),
        .image_free = bindFn(FnImageFree, p_free),
        .write_jpg_to_func = bindFn(FnWriteJpgToFunc, p_jpg),
        .write_png_to_func = bindFn(FnWritePngToFunc, p_png),
    };
}

fn exeDirAlloc(allocator: std.mem.Allocator) ?[]u8 {
    var buf: [1024]u16 = undefined;
    const len = GetModuleFileNameW(null, &buf, buf.len);
    if (len == 0 or len >= buf.len) return null;
    const utf8 = std.unicode.utf16LeToUtf8Alloc(allocator, buf[0..len]) catch return null;
    defer allocator.free(utf8);
    const dir = std.fs.path.dirname(utf8) orelse return null;
    return allocator.dupe(u8, dir) catch null;
}

/// 加载并缓存 automation_stb.dll（进程级一次）。
/// 查找顺序：AUTOMATION_STB_DLL -> exe 同目录 -> zig-out/bin/automation_stb.dll -> 系统搜索路径。
pub fn get(allocator: std.mem.Allocator) ?*const Api {
    if (!supported) return null;
    if (cached_api_ready.load(.acquire)) return &cached_api.?;
    while (spin_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        std.atomic.spinLoopHint();
    }
    defer spin_lock.store(0, .release);

    if (cached_api) |*a| return a;

    if (env.getAlloc(allocator, "AUTOMATION_STB_DLL")) |p| {
        defer allocator.free(p);
        if (tryLoad(allocator, p)) |api| {
            cached_api = api;
            cached_api_ready.store(true, .release);
            return &cached_api.?;
        }
    }
    if (exeDirAlloc(allocator)) |dir| {
        defer allocator.free(dir);
        if (std.fs.path.join(allocator, &.{ dir, "automation_stb.dll" })) |joined| {
            defer allocator.free(joined);
            if (tryLoad(allocator, joined)) |api| {
                cached_api = api;
                cached_api_ready.store(true, .release);
                return &cached_api.?;
            }
        } else |_| {}
    }
    if (tryLoad(allocator, "zig-out/bin/automation_stb.dll")) |api| {
        cached_api = api;
        cached_api_ready.store(true, .release);
        return &cached_api.?;
    }
    if (tryLoad(allocator, "automation_stb.dll")) |api| {
        cached_api = api;
        cached_api_ready.store(true, .release);
        return &cached_api.?;
    }
    return null;
}
