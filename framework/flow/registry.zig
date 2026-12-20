//! FlowRegistry：扫描 <flow_dir>/<id>/{flow.json,flow.js}，校验后原子替换。
//!
//! 热重载语义：新任务读取最新成功版本；校验失败保留旧注册表并记录错误；
//! 运行中的任务在启动时取快照（脚本源码 + manifest 副本），不受 reload 影响。

const std = @import("std");
const api = @import("../protocol/api.zig");
const manifest_mod = @import("manifest.zig");
const runner = @import("runner.zig");
const quickjs_lib = @import("quickjs_lib.zig");
const Manifest = manifest_mod.Manifest;

const max_manifest_bytes: usize = 256 * 1024;

pub const Entry = struct {
    manifest: Manifest,
    source: []u8,
    bytecode: ?[]u8 = null,
    path: []u8,

    fn deinit(self: *Entry, allocator: std.mem.Allocator) void {
        self.manifest.deinit(allocator);
        if (self.source.len > 0) allocator.free(self.source);
        if (self.bytecode) |bc| allocator.free(bc);
        allocator.free(self.path);
    }
};

pub const Snapshot = struct {
    /// 取得快照时的注册表代际（用于判断是否有热更新版本）。
    generation: u64 = 0,
    manifest: Manifest,
    source: []u8,
    bytecode: ?[]u8 = null,
    path: []u8,

    pub fn deinit(self: *Snapshot, allocator: std.mem.Allocator) void {
        self.manifest.deinit(allocator);
        if (self.source.len > 0) allocator.free(self.source);
        if (self.bytecode) |bc| allocator.free(bc);
        allocator.free(self.path);
    }
};

pub const Registry = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    dir: []u8,
    mutex: std.Io.Mutex = .init,
    entries: std.StringHashMap(*Entry),
    gen: u64 = 0,
    err_buf: [512]u8 = undefined,
    err_len: usize = 0,
    loaded_once: bool = false,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, dir: []const u8) !Registry {
        return .{
            .allocator = allocator,
            .io = io,
            .dir = allocator.dupe(u8, dir) catch return error.OutOfMemory,
            .entries = .init(allocator),
        };
    }

    pub fn deinit(self: *Registry) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.clearLocked();
        self.entries.deinit();
        self.allocator.free(self.dir);
        self.* = undefined;
    }

    pub fn lastError(self: *const Registry) []const u8 {
        return self.err_buf[0..self.err_len];
    }

    fn setError(self: *Registry, comptime fmt: []const u8, args: anytype) void {
        const s = std.fmt.bufPrint(self.err_buf[0..], fmt, args) catch blk: {
            break :blk self.err_buf[0..@min(self.err_buf.len, fmt.len)];
        };
        self.err_len = s.len;
    }

    fn clearError(self: *Registry) void {
        self.err_len = 0;
    }

    fn clearLocked(self: *Registry) void {
        var it = self.entries.iterator();
        while (it.next()) |e| {
            self.allocator.free(e.key_ptr.*);
            e.value_ptr.*.deinit(self.allocator);
            self.allocator.destroy(e.value_ptr.*);
        }
        self.entries.clearRetainingCapacity();
    }

    /// 重新扫描并原子替换；失败时保留旧版本并返回错误（错误文本见 lastError）。
    pub fn reload(self: *Registry) !usize {
        var new_map: std.StringHashMap(*Entry) = .init(self.allocator);
        errdefer {
            var it = new_map.iterator();
            while (it.next()) |e| {
                self.allocator.free(e.key_ptr.*);
                e.value_ptr.*.deinit(self.allocator);
                self.allocator.destroy(e.value_ptr.*);
            }
            new_map.deinit();
        }
        var loaded_count: usize = 0;

        var dir = openDirAny(self.io, self.dir) catch |err| {
            self.setError("flow 目录不可用: {s} ({s})", .{ self.dir, @errorName(err) });
            return error.FlowDirUnavailable;
        };
        defer dir.close(self.io);

        // 单次 reload 复用同一个 validator 实例完成全部 flow.js 的语法校验与内存字节码预编译。
        var active_qlib: ?*const quickjs_lib.Api = null;
        var validator: ?*quickjs_lib.FlowValidator = null;
        defer {
            if (validator) |v| {
                if (active_qlib) |q| q.validator_free(v);
            }
        }

        var it = dir.iterate();
        while (it.next(self.io) catch null) |dent| {
            // 跳过非目录（Windows Entry.kind 不可靠，尝试打开子目录判定）。
            const sub_path = std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ self.dir, dent.name }) catch return error.OutOfMemory;
            defer self.allocator.free(sub_path);
            var sub = openDirAny(self.io, sub_path) catch continue;
            sub.close(self.io);

            if (!runner.isValidFlowId(dent.name)) {
                self.setError("流程目录名非法: {s}（只允许字母/数字/下划线/连字符）", .{dent.name});
                return error.InvalidFlowPack;
            }
            const manifest_path = std.fmt.allocPrint(self.allocator, "{s}/flow.json", .{sub_path}) catch return error.OutOfMemory;
            defer self.allocator.free(manifest_path);
            const manifest_bytes = readFileAny(self.io, self.allocator, manifest_path, max_manifest_bytes) catch |err| {
                if (err == error.FileNotFound) continue; // 非流程目录，忽略
                self.setError("流程 {s}: 读取 flow.json 失败 ({s})", .{ dent.name, @errorName(err) });
                return error.InvalidFlowPack;
            };
            defer self.allocator.free(manifest_bytes);

            var manifest = manifest_mod.parse(self.allocator, dent.name, manifest_bytes) catch |err| {
                self.setError("流程 {s}: flow.json 非法 ({s})", .{ dent.name, @errorName(err) });
                return error.InvalidFlowPack;
            };
            errdefer manifest.deinit(self.allocator);

            const script_path = std.fmt.allocPrint(self.allocator, "{s}/flow.js", .{sub_path}) catch return error.OutOfMemory;
            errdefer self.allocator.free(script_path);
            const source = readFileAny(self.io, self.allocator, script_path, 2 * 1024 * 1024) catch |err| {
                self.setError("流程 {s}: 读取 flow.js 失败 ({s})", .{ dent.name, @errorName(err) });
                return error.InvalidFlowPack;
            };
            errdefer self.allocator.free(source);
            if (source.len == 0) {
                self.setError("流程 {s}: flow.js 为空", .{dent.name});
                return error.InvalidFlowPack;
            }
            // 校验阶段只做语法编译并生成内存字节码缓存（磁盘保持纯文本 flow.js），坏脚本在 reload 时就被拒绝。
            const qlib = active_qlib orelse blk: {
                const loaded = quickjs_lib.get(self.allocator) orelse {
                    self.setError("流程 {s}: flow_quickjs.dll 不可用，无法校验 flow.js", .{dent.name});
                    return error.InvalidFlowPack;
                };
                active_qlib = loaded;
                break :blk loaded;
            };
            const val = validator orelse blk: {
                const created = qlib.validator_new() orelse {
                    self.setError("流程 {s}: 创建 QuickJS validator 失败", .{dent.name});
                    return error.InvalidFlowPack;
                };
                validator = created;
                break :blk created;
            };
            const fname_z = self.allocator.allocSentinel(u8, script_path.len, 0) catch return error.OutOfMemory;
            defer self.allocator.free(fname_z);
            @memcpy(fname_z[0..script_path.len], script_path);
            var verr: [512]u8 = @splat(0);
            var bc_ptr: ?[*]u8 = null;
            var bc_len: usize = 0;
            if (qlib.validator_compile(val, source.ptr, source.len, fname_z.ptr, &bc_ptr, &bc_len, &verr, verr.len) != 0) {
                self.setError("流程 {s}: flow.js 语法错误: {s}", .{ dent.name, std.mem.sliceTo(&verr, 0) });
                return error.InvalidFlowPack;
            }
            defer if (bc_ptr != null) qlib.bytes_free(bc_ptr);
            const bytecode: ?[]u8 = if (bc_ptr != null and bc_len > 0)
                (self.allocator.dupe(u8, bc_ptr.?[0..bc_len]) catch return error.OutOfMemory)
            else
                null;
            errdefer if (bytecode) |bc| self.allocator.free(bc);
            // 预编译字节码就绪后不再常驻文本源码（省 ~1.58MB 与每次启动克隆）。
            var kept_source: []u8 = source;
            if (bytecode != null) {
                self.allocator.free(source);
                kept_source = &.{};
            }

            const entry = self.allocator.create(Entry) catch return error.OutOfMemory;
            entry.* = .{ .manifest = manifest, .source = kept_source, .bytecode = bytecode, .path = script_path };
            const key = self.allocator.dupe(u8, dent.name) catch {
                self.allocator.destroy(entry);
                return error.OutOfMemory;
            };
            new_map.put(key, entry) catch {
                self.allocator.free(key);
                // 字段由本轮 errdefer 释放，这里只释放尚未入表的 Entry 容器。
                self.allocator.destroy(entry);
                return error.OutOfMemory;
            };
            loaded_count += 1;
        }

        self.mutex.lockUncancelable(self.io);
        const old = self.entries;
        self.entries = new_map;
        self.gen += 1;
        self.loaded_once = true;
        self.clearError();
        // 旧条目在锁外释放；快照持有独立副本，不会悬垂。
        self.mutex.unlock(self.io);
        var oit = old.iterator();
        while (oit.next()) |e| {
            self.allocator.free(e.key_ptr.*);
            e.value_ptr.*.deinit(self.allocator);
            self.allocator.destroy(e.value_ptr.*);
        }
        var old_map = old;
        old_map.deinit();
        return loaded_count;
    }

    pub fn count(self: *Registry) usize {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.entries.count();
    }

    pub fn contains(self: *Registry, id: []const u8) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.entries.contains(id);
    }

    pub fn generation(self: *Registry) u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.gen;
    }

    /// 取某一流程的独立快照；调用方负责 snapshot.deinit(allocator)。
    pub fn snapshot(self: *Registry, id: []const u8, allocator: std.mem.Allocator) !Snapshot {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const e = self.entries.get(id) orelse return error.FlowNotFound;
        var manifest = e.manifest.clone(allocator) catch return error.OutOfMemory;
        errdefer manifest.deinit(allocator);
        const source: []u8 = if (e.bytecode == null and e.source.len > 0)
            (allocator.dupe(u8, e.source) catch return error.OutOfMemory)
        else
            &.{};
        errdefer if (source.len > 0) allocator.free(source);
        const bytecode: ?[]u8 = if (e.bytecode) |bc|
            (allocator.dupe(u8, bc) catch return error.OutOfMemory)
        else
            null;
        errdefer if (bytecode) |bc| allocator.free(bc);
        const path = allocator.dupe(u8, e.path) catch return error.OutOfMemory;
        return .{ .generation = self.gen, .manifest = manifest, .source = source, .bytecode = bytecode, .path = path };
    }

    fn collectSortedLocked(self: *Registry, alloc: std.mem.Allocator) ![]*Entry {
        const out = try alloc.alloc(*Entry, self.entries.count());
        var it = self.entries.iterator();
        var n: usize = 0;
        while (it.next()) |e| {
            out[n] = e.value_ptr.*;
            n += 1;
        }
        var i: usize = 1;
        while (i < out.len) : (i += 1) {
            const cur = out[i];
            var j = i;
            while (j > 0 and std.mem.order(u8, out[j - 1].manifest.id, cur.manifest.id) == .gt) : (j -= 1) {
                out[j] = out[j - 1];
            }
            out[j] = cur;
        }
        return out;
    }

    /// 列出已注册流程（JSON 数组）。
    pub fn listJson(self: *Registry, alloc: std.mem.Allocator) ![]u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const sorted = try self.collectSortedLocked(alloc);
        defer alloc.free(sorted);
        var aw = std.Io.Writer.Allocating.init(alloc);
        errdefer aw.deinit();
        const w = &aw.writer;
        try w.writeAll("[");
        for (sorted, 0..) |en, idx| {
            if (idx > 0) try w.writeAll(",");
            try w.writeAll("{\"id\":\"");
            try api.writeJsonStringContent(w, en.manifest.id);
            try w.writeAll("\",\"title\":\"");
            try api.writeJsonStringContent(w, en.manifest.title);
            try w.writeAll("\",\"description\":\"");
            try api.writeJsonStringContent(w, en.manifest.description);
            try w.writeAll("\",\"group\":\"");
            try api.writeJsonStringContent(w, en.manifest.group);
            try w.writeAll("\"");
            if (en.manifest.phase.len > 0) {
                try w.writeAll(",\"phase\":\"");
                try api.writeJsonStringContent(w, en.manifest.phase);
                try w.writeAll("\"");
            }
            if (en.manifest.hint.len > 0) {
                try w.writeAll(",\"hint\":\"");
                try api.writeJsonStringContent(w, en.manifest.hint);
                try w.writeAll("\"");
            }
            if (en.manifest.confirm_text.len > 0) {
                try w.writeAll(",\"confirm_text\":\"");
                try api.writeJsonStringContent(w, en.manifest.confirm_text);
                try w.writeAll("\"");
            }
            try w.print(",\"ocr\":{},\"options\":{s},\"memory_mb\":{d},\"stack_kb\":{d},\"max_run_ms\":{d}}}", .{
                en.manifest.ocr,
                en.manifest.options_json,
                en.manifest.limits.memory_mb,
                en.manifest.limits.stack_kb,
                en.manifest.limits.max_run_ms,
            });
        }
        try w.writeAll("]");
        return aw.toOwnedSlice();
    }

    /// 写入 TaskDef 形态的流程任务条目（不含数组括号）；调用方须持有 self.mutex。
    /// 输出 id 带 "flow:" 前缀、name=title，供 /api/tasks 与 UI 统一消费。
    pub fn writeTaskEntriesLocked(self: *Registry, w: *std.Io.Writer, first: *bool) !void {
        const sorted = try self.collectSortedLocked(self.allocator);
        defer self.allocator.free(sorted);
        for (sorted) |en| {
            if (!first.*) try w.writeAll(",");
            first.* = false;
            try w.writeAll("{\"id\":\"flow:");
            try api.writeJsonStringContent(w, en.manifest.id);
            try w.writeAll("\",\"name\":\"");
            try api.writeJsonStringContent(w, en.manifest.title);
            try w.writeAll("\",\"description\":\"");
            try api.writeJsonStringContent(w, en.manifest.description);
            try w.writeAll("\",\"options\":");
            try w.writeAll(en.manifest.options_json);
            try w.writeAll(",\"group\":\"");
            try api.writeJsonStringContent(w, en.manifest.group);
            try w.writeAll("\"");
            if (en.manifest.phase.len > 0) {
                try w.writeAll(",\"phase\":\"");
                try api.writeJsonStringContent(w, en.manifest.phase);
                try w.writeAll("\"");
            }
            if (en.manifest.hint.len > 0) {
                try w.writeAll(",\"hint\":\"");
                try api.writeJsonStringContent(w, en.manifest.hint);
                try w.writeAll("\"");
            }
            if (en.manifest.confirm_text.len > 0) {
                try w.writeAll(",\"confirm_text\":\"");
                try api.writeJsonStringContent(w, en.manifest.confirm_text);
                try w.writeAll("\"");
            }
            try w.writeAll("}");
        }
    }
};

fn openDirAny(io: std.Io, path: []const u8) !std.Io.Dir {
    if (std.Io.Dir.path.isAbsolute(path)) {
        return std.Io.Dir.openDirAbsolute(io, path, .{ .iterate = true });
    }
    return std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
}

fn readFileAny(io: std.Io, allocator: std.mem.Allocator, path: []const u8, max_bytes: usize) ![]u8 {
    if (std.Io.Dir.path.isAbsolute(path)) {
        const dir_path = std.Io.Dir.path.dirname(path) orelse return error.FileNotFound;
        const base = std.Io.Dir.path.basename(path);
        var dir = std.Io.Dir.openDirAbsolute(io, dir_path, .{}) catch |err| return err;
        defer dir.close(io);
        return dir.readFileAlloc(io, base, allocator, .limited(max_bytes));
    }
    return std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(max_bytes));
}
