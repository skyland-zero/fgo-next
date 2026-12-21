//! 工具类任务（Phase 4 起，2026-12-13）：
//! screenshot：截取当前界面保存 PNG（debug/screencap/ 下，文件名带时间戳），
//! 对照 MaaFgo「截图」任务；close-game 归 task_login.zig（引擎分发）。

const std = @import("std");
const app_paths = @import("fgo_next").app_paths;
const context = @import("fgo_next").context;
const jpeg_mod = @import("fgo_next").jpeg;
const png_mod = @import("fgo_next").png;
const vision = @import("fgo_next").vision;

pub const task_id = "screenshot";

/// 默认目录：<安装目录>\debug\screencap；不存在时创建。
const default_rel_dir = "debug/screencap";

/// 执行截图并落盘；返回值是保存的完整路径（调用方 free）。
pub fn run(ctx: *context.Context, dir: []const u8) ![]u8 {
    const alloc = ctx.deps.allocator;
    const io = ctx.deps.io;
    const img = try ctx.refresh();
    const png = png_mod.encodePng(alloc, img) catch |err| {
        ctx.logf("error", "PNG 编码失败: {s}", .{@errorName(err)});
        return err;
    };
    defer alloc.free(png);

    const default_dir_owned: ?[]u8 = if (dir.len > 0) null else app_paths.dataPathAlloc(io, alloc, default_rel_dir) catch null;
    defer if (default_dir_owned) |p| alloc.free(p);
    const target_dir = if (dir.len > 0) dir else default_dir_owned orelse default_rel_dir;
    std.Io.Dir.cwd().createDirPath(io, target_dir) catch |err| {
        ctx.logf("error", "截图目录创建失败 {s}: {s}", .{ target_dir, @errorName(err) });
        return err;
    };
    var name_buf: [96]u8 = undefined;
    const secs = std.Io.Timestamp.now(io, .real).toSeconds();
    const name = std.fmt.bufPrint(&name_buf, "screenshot-{d}.png", .{secs}) catch "screenshot.png";
    const path = try std.fmt.allocPrint(alloc, "{s}/{s}", .{ target_dir, name });
    errdefer alloc.free(path);
    var f = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer f.close(io);
    try f.writeStreamingAll(io, png);
    ctx.logf("info", "截图已保存: {s}（{d}x{d}）", .{ path, img.width, img.height });
    return path;
}

// 保留 jpeg 引用避免未使用（截图后续可切换格式）。
comptime {
    _ = jpeg_mod;
    _ = vision;
}

test "task_misc 截图依赖 PNG 编码器可用" {
    const alloc = std.testing.allocator;
    const pix = try alloc.alloc(u8, 4 * 4 * 4);
    defer alloc.free(pix);
    @memset(pix, 200);
    const img = vision.RgbaImage{ .width = 4, .height = 4, .pix = pix };
    const png = try png_mod.encodePng(alloc, &img);
    defer alloc.free(png);
    try std.testing.expect(png.len > 8);
}
