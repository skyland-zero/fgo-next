//! File helpers shared by the installer and updater tools.

const std = @import("std");

pub fn exists(io: std.Io, path: []const u8) bool {
    std.Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

pub fn removePath(io: std.Io, path: []const u8) void {
    std.Io.Dir.cwd().deleteTree(io, path) catch {};
}

pub fn ensureParent(io: std.Io, path: []const u8) void {
    if (std.fs.path.dirname(path)) |parent| {
        if (parent.len > 0) std.Io.Dir.cwd().createDirPath(io, parent) catch {};
    }
}

pub fn copyFileStream(io: std.Io, src: []const u8, dst: []const u8) !void {
    ensureParent(io, dst);
    const sf = try std.Io.Dir.cwd().openFile(io, src, .{});
    defer sf.close(io);
    const df = try std.Io.Dir.cwd().createFile(io, dst, .{});
    var closed = false;
    defer if (!closed) df.close(io);
    var rbuf: [64 * 1024]u8 = undefined;
    var fr = sf.reader(io, &rbuf);
    while (true) {
        const n = fr.interface.readSliceShort(rbuf[0..]) catch return error.ReadFailed;
        if (n == 0) break;
        try df.writeStreamingAll(io, rbuf[0..n]);
    }
    df.close(io);
    closed = true;
}

/// Moves a file (or directory) across paths, creating parent dirs. Falls back to copy+delete.
pub fn movePath(io: std.Io, src: []const u8, dst: []const u8) !void {
    ensureParent(io, dst);
    std.Io.Dir.cwd().deleteFile(io, dst) catch {};
    if (std.Io.Dir.cwd().rename(src, std.Io.Dir.cwd(), dst, io)) |_| return else |_| {}
    try copyFileStream(io, src, dst);
    std.Io.Dir.cwd().deleteFile(io, src) catch {};
}

pub fn listFilesRecursive(alloc: std.mem.Allocator, io: std.Io, root: []const u8) !std.ArrayList([]u8) {
    var out: std.ArrayList([]u8) = .empty;
    errdefer {
        for (out.items) |p| alloc.free(p);
        out.deinit(alloc);
    }
    try listDir(alloc, io, root, "", &out);
    return out;
}

fn listDir(alloc: std.mem.Allocator, io: std.Io, root: []const u8, rel: []const u8, out: *std.ArrayList([]u8)) !void {
    const open_path = if (rel.len == 0) try alloc.dupe(u8, root) else try std.fs.path.join(alloc, &.{ root, rel });
    defer alloc.free(open_path);
    var dir = try std.Io.Dir.cwd().openDir(io, open_path, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind == .directory) {
            const sub = if (rel.len == 0)
                try alloc.dupe(u8, entry.name)
            else
                try std.fmt.allocPrint(alloc, "{s}/{s}", .{ rel, entry.name });
            defer alloc.free(sub);
            try listDir(alloc, io, root, sub, out);
        } else if (entry.kind == .file) {
            const p = if (rel.len == 0)
                try alloc.dupe(u8, entry.name)
            else
                try std.fmt.allocPrint(alloc, "{s}/{s}", .{ rel, entry.name });
            try out.append(alloc, p);
        }
    }
}

pub fn validateRelative(rel: []const u8) !void {
    if (rel.len == 0 or rel.len > 240) return error.InvalidPath;
    if (rel[0] == '/' or rel[0] == '\\') return error.InvalidPath;
    var it = std.mem.splitScalar(u8, rel, '/');
    while (it.next()) |seg| {
        if (seg.len == 0 or std.mem.eql(u8, seg, ".") or std.mem.eql(u8, seg, "..")) return error.InvalidPath;
        if (std.mem.indexOfScalar(u8, seg, ':') != null or std.mem.indexOfScalar(u8, seg, '\\') != null) return error.InvalidPath;
    }
}

pub fn toNativePath(alloc: std.mem.Allocator, rel: []const u8) ![]u8 {
    const out = try alloc.dupe(u8, rel);
    if (std.fs.path.sep != '/') {
        for (out) |*ch| if (ch.* == '/') {
            ch.* = std.fs.path.sep;
        };
    }
    return out;
}

pub fn appendLog(alloc: std.mem.Allocator, io: std.Io, path: []const u8, msg: []const u8) void {
    ensureParent(io, path);
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    if (std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(512 * 1024))) |old| {
        defer alloc.free(old);
        if (old.len > 384 * 1024) {
            // trim old log to last 128 KiB
            buf.appendSlice(alloc, old[old.len - 128 * 1024 ..]) catch return;
        } else {
            buf.appendSlice(alloc, old) catch return;
        }
    } else |_| {}
    buf.appendSlice(alloc, msg) catch return;
    buf.append(alloc, '\n') catch return;
    const f = std.Io.Dir.cwd().createFile(io, path, .{}) catch return;
    defer f.close(io);
    f.writeStreamingAll(io, buf.items) catch {};
}

/// Removes all files/dirs under root dir (but not root itself).
pub fn clearDir(io: std.Io, dir_path: []const u8) void {
    var dir = std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var it = dir.iterate();
    var names: [64][]u8 = undefined;
    _ = &names;
    while (it.next(io) catch null) |entry| {
        const p = std.fs.path.join(std.heap.page_allocator, &.{ dir_path, entry.name }) catch continue;
        defer std.heap.page_allocator.free(p);
        std.Io.Dir.cwd().deleteTree(io, p) catch {};
    }
}
