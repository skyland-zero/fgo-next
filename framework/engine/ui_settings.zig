//! 便携式 UI 设置存储：<安装目录>\ui_settings.json。
//!
//! 后端只负责校验「JSON 对象 + 大小上限」并原子落盘，不解析具体字段语义；
//! UI 把主题偏好、后端地址/token、任务默认选项、账号资料、通知草稿、最近关卡
//! 等可持久化状态统一写入该文件，替代原先的 NSH Storage 真源地位。

const std = @import("std");

pub const max_bytes: usize = 256 * 1024;
pub const default_json = "{\"version\":1}\n";

pub const WriteError = error{
    UiSettingsTooLarge,
    InvalidUiSettings,
    UiSettingsPersistFailed,
};

pub const Store = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    path: []u8,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, path: []const u8) Store {
        return .{
            .allocator = allocator,
            .io = io,
            .path = allocator.dupe(u8, path) catch &.{},
        };
    }

    pub fn deinit(self: *Store) void {
        if (self.path.len > 0) self.allocator.free(self.path);
        self.path = &.{};
    }

    fn validObject(alloc: std.mem.Allocator, raw: []const u8) bool {
        const parsed = std.json.parseFromSlice(std.json.Value, alloc, raw, .{}) catch return false;
        defer parsed.deinit();
        return parsed.value == .object;
    }

    /// 读取 ui_settings.json；文件不存在/损坏时返回默认 {"version":1}。
    pub fn readJson(self: *Store, alloc: std.mem.Allocator) ![]u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.path.len == 0) return alloc.dupe(u8, default_json);
        const raw = std.Io.Dir.cwd().readFileAlloc(self.io, self.path, alloc, .limited(max_bytes)) catch |err| switch (err) {
            error.FileNotFound => return alloc.dupe(u8, default_json),
            else => {
                std.log.warn("ui_settings: 读取 {s} 失败（{s}），回退默认配置", .{ self.path, @errorName(err) });
                return alloc.dupe(u8, default_json);
            },
        };
        errdefer alloc.free(raw);
        if (!validObject(alloc, raw)) {
            std.log.warn("ui_settings: {s} 不是合法 JSON 对象，回退默认配置", .{self.path});
            alloc.free(raw);
            return alloc.dupe(u8, default_json);
        }
        return raw;
    }

    /// 校验 JSON 对象并原子写入 ui_settings.json。
    pub fn writeJson(self: *Store, body: []const u8) WriteError!void {
        const trimmed = std.mem.trim(u8, body, " \t\r\n");
        if (trimmed.len == 0 or trimmed.len > max_bytes) return error.UiSettingsTooLarge;
        if (self.path.len == 0) return error.UiSettingsPersistFailed;

        const tmp_alloc = std.heap.smp_allocator;
        if (!validObject(tmp_alloc, trimmed)) return error.InvalidUiSettings;

        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);

        if (std.fs.path.dirname(self.path)) |dir_path| {
            std.Io.Dir.cwd().createDirPath(self.io, dir_path) catch return error.UiSettingsPersistFailed;
        }
        const tmp = std.fmt.allocPrint(tmp_alloc, "{s}.tmp", .{self.path}) catch return error.UiSettingsPersistFailed;
        defer tmp_alloc.free(tmp);
        var file = std.Io.Dir.cwd().createFile(self.io, tmp, .{ .truncate = true }) catch return error.UiSettingsPersistFailed;
        var ok = true;
        file.writeStreamingAll(self.io, trimmed) catch {
            ok = false;
        };
        if (ok) file.writeStreamingAll(self.io, "\n") catch {
            ok = false;
        };
        file.close(self.io);
        if (!ok) {
            std.Io.Dir.cwd().deleteFile(self.io, tmp) catch {};
            return error.UiSettingsPersistFailed;
        }
        const cwd = std.Io.Dir.cwd();
        cwd.rename(tmp, cwd, self.path, self.io) catch {
            cwd.deleteFile(self.io, tmp) catch {};
            return error.UiSettingsPersistFailed;
        };
    }
};
