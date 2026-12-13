//! 无 libc 的跨平台环境变量读取（Windows 走 kernel32 GetEnvironmentVariableW）。
//!
//! 用于摆脱对 std.c.getenv / -lc 的依赖，使 Debug 模式可以走 Zig 自研后端。

const std = @import("std");
const builtin = @import("builtin");

extern "kernel32" fn GetEnvironmentVariableW(
    lpName: [*:0]const u16,
    lpBuffer: ?[*]u16,
    nSize: u32,
) u32;

/// 读取环境变量并返回 UTF-8 副本（未设置或为空串返回 null）；调用方负责 free。
pub fn getAlloc(allocator: std.mem.Allocator, name: []const u8) ?[]u8 {
    if (builtin.os.tag != .windows) return null;
    const name16 = std.unicode.utf8ToUtf16LeAllocZ(allocator, name) catch return null;
    defer allocator.free(name16);

    var stack_buf: [512]u16 = undefined;
    const n = GetEnvironmentVariableW(name16.ptr, &stack_buf, stack_buf.len);
    if (n == 0) return null;
    if (n < stack_buf.len) {
        return std.unicode.utf16LeToUtf8Alloc(allocator, stack_buf[0..n]) catch null;
    }

    const heap_buf = allocator.alloc(u16, n) catch return null;
    defer allocator.free(heap_buf);
    const n2 = GetEnvironmentVariableW(name16.ptr, heap_buf.ptr, n);
    if (n2 == 0 or n2 >= n) return null;
    return std.unicode.utf16LeToUtf8Alloc(allocator, heap_buf[0..n2]) catch null;
}

/// 判断环境变量是否存在且非空。
pub fn isSet(allocator: std.mem.Allocator, name: []const u8) bool {
    const v = getAlloc(allocator, name) orelse return false;
    allocator.free(v);
    return true;
}
