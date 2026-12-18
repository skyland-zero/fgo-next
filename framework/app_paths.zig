//! Generic application data paths and legacy config migration.
//!
//! 默认数据目录：%LOCALAPPDATA%\automation\（无 LOCALAPPDATA 时退化为当前目录）。
//! 旧目录迁移由应用层传入候选目录名（例如 manifest 的 legacyDataDirs），
//! 框架本身不写死任何具体游戏的旧目录名。

const std = @import("std");
const env = @import("env.zig");

pub const app_name = "automation";

pub fn localDataDir(alloc: std.mem.Allocator) ![]u8 {
    if (env.getAlloc(alloc, "LOCALAPPDATA")) |base| {
        defer alloc.free(base);
        return std.fmt.allocPrint(alloc, "{s}\\{s}", .{ base, app_name });
    }
    return alloc.dupe(u8, app_name);
}

pub fn localDataPath(alloc: std.mem.Allocator, file_name: []const u8) ![]u8 {
    const dir = try localDataDir(alloc);
    defer alloc.free(dir);
    return std.fmt.allocPrint(alloc, "{s}\\{s}", .{ dir, file_name });
}

/// 一次性迁移旧 LOCALAPPDATA 目录中的顶层文件到 automation 目录。
/// 目标已存在则跳过（不覆盖用户新配置）；任何失败都静默忽略，保证启动不被配置迁移阻塞。
pub fn migrateLegacyData(alloc: std.mem.Allocator, io: std.Io, legacy_dirs: []const []const u8) void {
    if (legacy_dirs.len == 0) return;
    const base = env.getAlloc(alloc, "LOCALAPPDATA") orelse return;
    defer alloc.free(base);

    const target_dir = std.fmt.allocPrint(alloc, "{s}\\{s}", .{ base, app_name }) catch return;
    defer alloc.free(target_dir);
    std.Io.Dir.cwd().createDirPath(io, target_dir) catch return;

    for (legacy_dirs) |legacy| {
        if (legacy.len == 0) continue;
        const src_dir_path = std.fmt.allocPrint(alloc, "{s}\\{s}", .{ base, legacy }) catch continue;
        defer alloc.free(src_dir_path);
        var dir = std.Io.Dir.cwd().openDir(io, src_dir_path, .{ .iterate = true }) catch continue;
        defer dir.close(io);
        var it = dir.iterate();
        while (it.next(io) catch null) |entry| {
            if (entry.name.len == 0) continue;
            const src_path = std.fmt.allocPrint(alloc, "{s}\\{s}", .{ src_dir_path, entry.name }) catch continue;
            defer alloc.free(src_path);
            const dst_path = std.fmt.allocPrint(alloc, "{s}\\{s}", .{ target_dir, entry.name }) catch continue;
            defer alloc.free(dst_path);
            if (std.Io.Dir.cwd().access(io, dst_path, .{})) |_| {
                continue;
            } else |_| {}
            const data = std.Io.Dir.cwd().readFileAlloc(io, src_path, alloc, .limited(8 * 1024 * 1024)) catch continue;
            defer alloc.free(data);
            var file = std.Io.Dir.cwd().createFile(io, dst_path, .{}) catch continue;
            defer file.close(io);
            file.writeStreamingAll(io, data) catch continue;
        }
    }
}
