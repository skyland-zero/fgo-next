//! 模板图商店：懒加载缓存 + 热重载（Phase 2 第一刀）。
//!
//! 本刀实现：目录扫描计数（reload 时重数图片文件数）、缓存清理（条目内存释放）。
//! 按名懒加载解码（stb_image）与区服子目录优先规则在模板匹配切片落地，
//! 缓存结构先留好：reload 清空 cache 后下次 load 重新读盘，实现零重启调参。

const std = @import("std");
const vision = @import("vision.zig");

pub const TemplateStore = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    dir: []const u8,
    mutex: std.Io.Mutex = .init,
    cache: std.StringHashMap(vision.Template),
    /// 最近一次 reload 数到的模板图片文件数。
    file_count: std.atomic.Value(usize) = .init(0),

    pub fn init(allocator: std.mem.Allocator, io: std.Io, dir: []const u8) TemplateStore {
        return .{
            .allocator = allocator,
            .io = io,
            .dir = dir,
            .cache = .init(allocator),
        };
    }

    pub fn deinit(self: *TemplateStore) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.clearLocked();
        self.cache.deinit();
    }

    /// 调用方须已持锁：释放全部缓存条目并清空。
    fn clearLocked(self: *TemplateStore) void {
        var it = self.cache.iterator();
        while (it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            self.allocator.free(entry.value_ptr.rgb);
            self.allocator.free(entry.value_ptr.mask);
        }
        self.cache.clearRetainingCapacity();
    }

    /// 热重载：清空已加载缓存并重新扫描目录计数。返回数到的文件数（目录不存在记 0）。
    pub fn reload(self: *TemplateStore) !usize {
        self.mutex.lockUncancelable(self.io);
        self.clearLocked();
        self.mutex.unlock(self.io);

        const n = countImageFiles(self.io, self.dir);
        self.file_count.store(n, .monotonic);
        return n;
    }

    pub fn loadedCount(self: *TemplateStore) usize {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.cache.count();
    }

    pub fn fileCount(self: *TemplateStore) usize {
        return self.file_count.load(.monotonic);
    }

    /// 模板相对路径 -> 磁盘路径（区服优先规则在匹配切片补齐）。
    pub fn path(self: *TemplateStore, name: []const u8) ![]u8 {
        return std.fmt.allocPrint(self.allocator, "{s}/{s}.png", .{ self.dir, name });
    }
};

fn isImageName(name: []const u8) bool {
    for ([_][]const u8{ ".png", ".jpg", ".jpeg", ".bmp" }) |ext| {
        if (name.len > ext.len and std.ascii.eqlIgnoreCase(name[name.len - ext.len ..], ext)) return true;
    }
    return false;
}

fn openDirAny(io: std.Io, path: []const u8) !std.Io.Dir {
    // .iterate 默认 false，不开则 iterate 直接报错（0.16 新 API 的坑）。
    if (std.Io.Dir.path.isAbsolute(path)) {
        return std.Io.Dir.openDirAbsolute(io, path, .{ .iterate = true });
    }
    return std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
}

/// 数目录（含一层子目录）里的图片文件数；打不开则 0。
/// 不依赖 Entry.kind（Windows 下 iterate 的 kind 可能恒为 unknown）：按扩展名认文件，
/// 按「能否当目录打开」认子目录。
fn countImageFiles(io: std.Io, dir_path: []const u8) usize {
    return countInDir(io, dir_path, 0);
}

fn countInDir(io: std.Io, dir_path: []const u8, depth: usize) usize {
    var dir = openDirAny(io, dir_path) catch return 0;
    defer dir.close(io);

    var total: usize = 0;
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        if (isImageName(entry.name)) {
            total += 1;
        } else if (depth < 8) {
            var sub_buf: [1024]u8 = undefined;
            const sub_path = std.fmt.bufPrint(&sub_buf, "{s}/{s}", .{ dir_path, entry.name }) catch continue;
            total += countInDir(io, sub_path, depth + 1);
        }
    }
    return total;
}

test "reload 清缓存并数文件（不存在的目录记 0）" {
    const testing = std.testing;
    var store = TemplateStore.init(testing.allocator, testing.io, "assets/templates-definitely-missing-xyz");
    defer store.deinit();

    // 手工塞一个缓存条目，reload 应清掉
    const nm = try testing.allocator.dupe(u8, "dummy");
    const rgb = try testing.allocator.dupe(u8, "");
    const mask = try testing.allocator.dupe(u8, "");
    try store.cache.put(nm, .{ .name = nm, .width = 1, .height = 1, .rgb = rgb, .mask = mask });
    try testing.expectEqual(@as(usize, 1), store.loadedCount());

    const n = try store.reload();
    try testing.expectEqual(@as(usize, 0), n);
    try testing.expectEqual(@as(usize, 0), store.loadedCount());
}

test "扫描旧工程模板目录数得到正数" {
    const testing = std.testing;
    var store = TemplateStore.init(testing.allocator, testing.io, "../fgo-go/assets/templates");
    defer store.deinit();
    const n = try store.reload();
    try testing.expect(n > 0);
    try testing.expectEqual(n, store.fileCount());
}
