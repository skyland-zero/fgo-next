//! Generic portable application data paths and legacy config migration.
//!
//! 便携式约定：数据目录 = 安装目录（当前 exe 所在目录）。运行时配置/数据文件
//! （notify.json、formations.json、scheduler.json、flow 数据、库存、日志等）默认
//! 全部落在这里；旧 LOCALAPPDATA 目录与旧 CWD 库存文件由迁移函数一次性 copy-if-missing。

const std = @import("std");
const env = @import("env.zig");

pub const app_name = "automation";

/// 安装目录：当前可执行文件所在目录（Zig std 内部走 GetModuleFileNameW）。
/// 安装布局把二进制放在 <root>\bin\，此时若父目录含 version.json，安装根取父目录。
pub fn installDirAlloc(io: std.Io, allocator: std.mem.Allocator) ![]u8 {
    const exe_dir = try std.process.executableDirPathAlloc(io, allocator);
    const base = std.fs.path.basename(exe_dir);
    if (std.ascii.eqlIgnoreCase(base, "bin")) {
        if (std.fs.path.dirname(exe_dir)) |parent| {
            if (std.fs.path.join(allocator, &.{ parent, "version.json" })) |marker| {
                defer allocator.free(marker);
                if (std.Io.Dir.cwd().access(io, marker, .{})) |_| {
                    if (allocator.dupe(u8, parent)) |root| {
                        allocator.free(exe_dir);
                        return root;
                    } else |_| {}
                } else |_| {}
            } else |_| {}
        }
    }
    return exe_dir;
}

/// 统一运行时数据目录（便携式：安装目录，即 exe 同目录）。
pub fn dataDirAlloc(io: std.Io, allocator: std.mem.Allocator) ![]u8 {
    return installDirAlloc(io, allocator);
}

pub fn dataPathAlloc(io: std.Io, allocator: std.mem.Allocator, file_name: []const u8) ![]u8 {
    return dataSubPathAlloc(io, allocator, &.{file_name});
}

/// 安装目录下的相对路径（可变段），如 dataSubPathAlloc(io, alloc, &.{"logs", "perf"})。
pub fn dataSubPathAlloc(io: std.Io, allocator: std.mem.Allocator, parts: []const []const u8) ![]u8 {
    const dir = try dataDirAlloc(io, allocator);
    defer allocator.free(dir);
    var list = try allocator.alloc([]const u8, parts.len + 1);
    defer allocator.free(list);
    list[0] = dir;
    for (parts, 0..) |part, i| list[i + 1] = part;
    return std.fs.path.join(allocator, list);
}

fn copyFileIfMissing(io: std.Io, allocator: std.mem.Allocator, src_path: []const u8, dst_path: []const u8) void {
    if (std.Io.Dir.cwd().access(io, dst_path, .{})) |_| {
        return;
    } else |_| {}
    const data = std.Io.Dir.cwd().readFileAlloc(io, src_path, allocator, .limited(16 * 1024 * 1024)) catch return;
    defer allocator.free(data);
    if (std.fs.path.dirname(dst_path)) |dir_path| {
        std.Io.Dir.cwd().createDirPath(io, dir_path) catch {};
    }
    var file = std.Io.Dir.cwd().createFile(io, dst_path, .{}) catch return;
    defer file.close(io);
    file.writeStreamingAll(io, data) catch return;
}

fn migrateDirTopLevel(io: std.Io, allocator: std.mem.Allocator, src_dir_path: []const u8, target_dir: []const u8) void {
    var dir = std.Io.Dir.cwd().openDir(io, src_dir_path, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        if (entry.name.len == 0) continue;
        // 顶层只迁文件；features 子目录由 migrateFeaturesDir 单独处理。
        if (entry.kind == .directory) continue;
        const src_path = std.fs.path.join(allocator, &.{ src_dir_path, entry.name }) catch continue;
        defer allocator.free(src_path);
        const dst_path = std.fs.path.join(allocator, &.{ target_dir, entry.name }) catch continue;
        defer allocator.free(dst_path);
        copyFileIfMissing(io, allocator, src_path, dst_path);
    }
}

fn migrateFeaturesDir(io: std.Io, allocator: std.mem.Allocator, src_base: []const u8, target_dir: []const u8) void {
    const src_features = std.fs.path.join(allocator, &.{ src_base, "features" }) catch return;
    defer allocator.free(src_features);
    var dir = std.Io.Dir.cwd().openDir(io, src_features, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        if (entry.name.len == 0 or entry.kind == .directory) continue;
        const src_path = std.fs.path.join(allocator, &.{ src_features, entry.name }) catch continue;
        defer allocator.free(src_path);
        const dst_path = std.fs.path.join(allocator, &.{ target_dir, "features", entry.name }) catch continue;
        defer allocator.free(dst_path);
        copyFileIfMissing(io, allocator, src_path, dst_path);
    }
}

/// 一次性迁移旧配置到安装目录（目标已存在则跳过，不覆盖用户新配置；任何失败静默忽略）。
/// 来源：
/// 1. %LOCALAPPDATA%\automation\*（含 features 子目录）
/// 2. %LOCALAPPDATA%\<legacyDataDirs>\*（game.json 声明的旧目录名，如 fgo-next）
/// 3. 旧 CWD 下的原生扫描库存/详情文件（历史版本相对 CWD 写盘）
pub fn migrateLegacyData(allocator: std.mem.Allocator, io: std.Io, legacy_dirs: []const []const u8) void {
    const target_dir = installDirAlloc(io, allocator) catch return;
    defer allocator.free(target_dir);
    std.Io.Dir.cwd().createDirPath(io, target_dir) catch return;

    if (env.getAlloc(allocator, "LOCALAPPDATA")) |base| {
        defer allocator.free(base);

        const old_auto = std.fs.path.join(allocator, &.{ base, app_name }) catch null;
        if (old_auto) |dir_path| {
            defer allocator.free(dir_path);
            migrateDirTopLevel(io, allocator, dir_path, target_dir);
            migrateFeaturesDir(io, allocator, dir_path, target_dir);
        }

        for (legacy_dirs) |legacy| {
            if (legacy.len == 0) continue;
            const src_dir_path = std.fs.path.join(allocator, &.{ base, legacy }) catch continue;
            defer allocator.free(src_dir_path);
            migrateDirTopLevel(io, allocator, src_dir_path, target_dir);
        }
    }

    const legacy_cwd_files = [_][]const u8{
        "servant_inventory.json",
        "servant_inventory_equips.json",
        "servant_details.json",
        "servant_details.json.checkpoint.json",
    };
    for (legacy_cwd_files) |name| {
        const src_path = allocator.dupe(u8, name) catch continue;
        defer allocator.free(src_path);
        const dst_path = std.fs.path.join(allocator, &.{ target_dir, name }) catch continue;
        defer allocator.free(dst_path);
        copyFileIfMissing(io, allocator, src_path, dst_path);
    }
}
