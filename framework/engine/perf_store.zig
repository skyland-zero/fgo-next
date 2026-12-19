//! 性能监控历史落盘：每次任务写一个 JSONL 样本文件 + 一个 meta.json。
//!
//! 设计纪律（"监控不能影响任务"）：
//! - 所有文件 I/O 只在性能监控采样线程执行（beginRun/appendSample/finishRun）；
//!   任务线程完全不碰磁盘，只做原子计数累加。
//! - 全部 write 失败静默降级，绝不影响任务执行。
//! - 样本按行追加，崩溃/强杀最多丢最后一行，已有数据可回看。
//! - 历史读取只读"已完成"（meta.json 存在）的历史 run，不接触当前正在写的样本文件。
//!
//! 目录：默认 logs/perf（cwd 相对）；可用 -perf-dir 覆盖。
//! 文件名：perf-<run_id>-<YYYYMMDD-HHMMSS>.jsonl / .meta.json。
//! 保留：最近 keep_runs（默认 30）个任务。

const std = @import("std");
const api = @import("../protocol/api.zig");

pub const default_dir = "logs/perf";
pub const keep_runs: usize = 30;
const line_cap: usize = 4096;

const MetaJson = struct {
    run_id: u64 = 0,
    task: []const u8 = "",
    started_ms: i64 = 0,
    ended_ms: i64 = 0,
    sample_count: u64 = 0,
    stats: api.PerfStats = .{},
};

/// 落盘行形状：start 行 / meta 行（用 Stringify 序列化，避免手写 JSON 转义）。
const StartLine = struct {
    kind: []const u8 = "start",
    run_id: u64 = 0,
    task: []const u8 = "",
    started_ms: i64 = 0,
};
const MetaLine = struct {
    kind: []const u8 = "meta",
    run_id: u64 = 0,
    task: []const u8 = "",
    started_ms: i64 = 0,
    ended_ms: i64 = 0,
    sample_count: u64 = 0,
    stats: api.PerfStats = .{},
};

pub const Store = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    dir: []u8,
    enabled: bool = true,
    file: ?std.Io.File = null,
    file_size: u64 = 0,
    base: []u8 = &.{},
    run_id: u64 = 0,
    started_ms: i64 = 0,
    task_name: []u8 = &.{},

    pub fn init(allocator: std.mem.Allocator, io: std.Io, dir: []const u8) Store {
        return .{
            .allocator = allocator,
            .io = io,
            .dir = allocator.dupe(u8, dir) catch allocator.dupe(u8, default_dir) catch &.{},
        };
    }

    pub fn deinit(self: *Store) void {
        self.closeCurrent();
        if (self.dir.len > 0 and !std.mem.eql(u8, self.dir, default_dir)) self.allocator.free(self.dir);
        if (self.task_name.len > 0) self.allocator.free(self.task_name);
        self.task_name = &.{};
    }

    pub fn setEnabled(self: *Store, enabled: bool) void {
        self.enabled = enabled;
        if (!enabled) self.closeCurrent();
    }

    fn closeCurrent(self: *Store) void {
        if (self.file) |f| {
            f.close(self.io);
            self.file = null;
            self.file_size = 0;
        }
        if (self.base.len > 0) {
            self.allocator.free(self.base);
            self.base = &.{};
        }
    }

    fn ensureDir(self: *Store) bool {
        if (self.dir.len == 0) return false;
        std.Io.Dir.cwd().createDirPath(self.io, self.dir) catch return false;
        return true;
    }

    fn stamp(io: std.Io, buf: []u8) []const u8 {
        const ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(io, .real).toNanoseconds(), std.time.ns_per_ms));
        const sec: i64 = @divTrunc(ms, 1000);
        const es = std.time.epoch.EpochSeconds{ .secs = @intCast(@max(0, sec)) };
        const yd = es.getEpochDay().calculateYearDay();
        const md = yd.calculateMonthDay();
        const ds = es.getDaySeconds();
        return std.fmt.bufPrint(buf, "{d:0>4}{d:0>2}{d:0>2}-{d:0>2}{d:0>2}{d:0>2}", .{
            yd.year, md.month.numeric(), md.day_index + 1,
            ds.getHoursIntoDay(), ds.getMinutesIntoHour(), ds.getSecondsIntoMinute(),
        }) catch "00000000-000000";
    }

    /// 采样线程在任务启动时调用：创建新样本文件。
    pub fn beginRun(self: *Store, run_id: u64, task_name: []const u8) void {
        self.closeCurrent();
        if (!self.enabled or !self.ensureDir()) return;
        var tbuf: [32]u8 = undefined;
        const ts = stamp(self.io, &tbuf);
        const base = std.fmt.allocPrint(self.allocator, "perf-{d}-{s}", .{ run_id, ts }) catch return;
        self.base = base;
        if (self.task_name.len > 0) self.allocator.free(self.task_name);
        self.task_name = self.allocator.dupe(u8, task_name) catch &.{};
        self.run_id = run_id;
        self.started_ms = @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .real).toNanoseconds(), std.time.ns_per_ms));

        var name_buf: [256]u8 = undefined;
        const path = std.fmt.bufPrint(&name_buf, "{s}/{s}.jsonl", .{ self.dir, base }) catch return;
        const f = std.Io.Dir.cwd().createFile(self.io, path, .{ .truncate = false, .read = true }) catch return;
        self.file = f;
        self.file_size = 0;
        const start = StartLine{ .run_id = run_id, .task = jsonName(self.task_name), .started_ms = self.started_ms };
        const line = std.json.Stringify.valueAlloc(self.allocator, start, .{}) catch return;
        defer self.allocator.free(line);
        self.writeLine("{s}\n", .{line});
    }

    /// 追加一条样本（JSONL 一行）。只在采样线程调用。
    pub fn appendSample(self: *Store, s: api.PerfSample) void {
        if (!self.enabled) return;
        const line = std.json.Stringify.valueAlloc(self.allocator, s, .{}) catch return;
        defer self.allocator.free(line);
        self.writeLine("{s}\n", .{line});
    }

    /// 取文件当前长度并追加写入（与日志 writeLogFile 同款）。
    fn writeLine(self: *Store, comptime fmt: []const u8, args: anytype) void {
        const f = self.file orelse return;
        var line_buf: [line_cap]u8 = undefined;
        const line = std.fmt.bufPrint(&line_buf, fmt, args) catch return;
        f.writePositionalAll(self.io, line, self.file_size) catch return;
        self.file_size += line.len;
    }

    /// 任务收尾（采样线程退出前调用）：写 meta.json、关闭文件、清理旧 run。
    pub fn finishRun(self: *Store, stats: api.PerfStats, sample_count: u64) void {
        if (!self.enabled or self.base.len == 0) {
            self.closeCurrent();
            return;
        }
        // 只关样本文件（保留 base 供 meta 路径使用）。
        if (self.file) |f| {
            f.close(self.io);
            self.file = null;
        }
        const ended_ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .real).toNanoseconds(), std.time.ns_per_ms));
        var name_buf: [256]u8 = undefined;
        const path = std.fmt.bufPrint(&name_buf, "{s}/{s}.meta.json", .{ self.dir, self.base }) catch return;
        const f = std.Io.Dir.cwd().createFile(self.io, path, .{ .truncate = true, .read = true }) catch return;
        defer f.close(self.io);
        const meta = MetaLine{
            .run_id = self.run_id,
            .task = jsonName(self.task_name),
            .started_ms = self.started_ms,
            .ended_ms = ended_ms,
            .sample_count = sample_count,
            .stats = stats,
        };
        const text = std.json.Stringify.valueAlloc(self.allocator, meta, .{}) catch return;
        defer self.allocator.free(text);
        f.writePositionalAll(self.io, text, 0) catch {};
        self.pruneLocked();
        self.closeCurrent();
    }

    /// 删除超过 keep_runs 的最旧 run（按 meta 文件修改时间排序）。fail-soft。
    fn pruneLocked(self: *Store) void {
        var dir = std.Io.Dir.cwd().openDir(self.io, self.dir, .{ .iterate = true }) catch return;
        defer dir.close(self.io);
        var metas: [256]struct { name: []const u8, mtime: i128 } = undefined;
        var n: usize = 0;
        var it = dir.iterate();
        while (it.next(self.io) catch null) |entry| {
            if (!std.mem.endsWith(u8, entry.name, ".meta.json")) continue;
            if (n >= metas.len) break;
            const full = std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ self.dir, entry.name }) catch continue;
            defer self.allocator.free(full);
            const st = std.Io.Dir.cwd().statFile(self.io, full, .{}) catch continue;
            const name = self.allocator.dupe(u8, entry.name) catch continue;
            metas[n] = .{ .name = name, .mtime = st.mtime.toNanoseconds() };
            n += 1;
        }
        var i: usize = 1;
        while (i < n) : (i += 1) {
            const cur = metas[i];
            var j = i;
            while (j > 0 and metas[j - 1].mtime > cur.mtime) : (j -= 1) metas[j] = metas[j - 1];
            metas[j] = cur;
        }
        var k: usize = 0;
        while (k + keep_runs < n) : (k += 1) {
            const stem = metas[k].name[0 .. metas[k].name.len - ".meta.json".len];
            var del_buf: [256]u8 = undefined;
            const meta_path = std.fmt.bufPrint(&del_buf, "{s}/{s}", .{ self.dir, metas[k].name }) catch continue;
            std.Io.Dir.cwd().deleteFile(self.io, meta_path) catch {};
            const json_path = std.fmt.bufPrint(&del_buf, "{s}/{s}.jsonl", .{ self.dir, stem }) catch continue;
            std.Io.Dir.cwd().deleteFile(self.io, json_path) catch {};
            self.allocator.free(metas[k].name);
        }
        i = 0;
        while (i < n) : (i += 1) {
            if (i >= k) self.allocator.free(metas[i].name);
        }
    }

    /// 列出已完成 run 的摘要 JSON（api.PerfRunList）。只读 .meta.json。
    pub fn listRunsJson(self: *Store, alloc: std.mem.Allocator) ![]u8 {
        var runs: std.ArrayList(api.PerfRunSummary) = .empty;
        defer runs.deinit(alloc);
        const empty = api.PerfRunList{ .dir = self.dir };
        if (!self.enabled) return std.json.Stringify.valueAlloc(alloc, empty, .{});
        var dir = std.Io.Dir.cwd().openDir(self.io, self.dir, .{ .iterate = true }) catch
            return std.json.Stringify.valueAlloc(alloc, empty, .{});
        defer dir.close(self.io);
        var it = dir.iterate();
        while (it.next(self.io) catch null) |entry| {
            if (!std.mem.endsWith(u8, entry.name, ".meta.json")) continue;
            const full = std.fmt.allocPrint(alloc, "{s}/{s}", .{ self.dir, entry.name }) catch continue;
            defer alloc.free(full);
            const data = std.Io.Dir.cwd().readFileAlloc(self.io, full, alloc, .limited(256 * 1024)) catch continue;
            defer alloc.free(data);
            const parsed = std.json.parseFromSlice(MetaJson, alloc, data, .{ .ignore_unknown_fields = true }) catch continue;
            defer parsed.deinit();
            const m = parsed.value;
            runs.append(alloc, .{
                .run_id = m.run_id,
                .task_name = alloc.dupe(u8, m.task) catch "",
                .started_ms = m.started_ms,
                .ended_ms = m.ended_ms,
                .sample_count = m.sample_count,
                .cpu_avg = m.stats.cpu_avg,
                .cpu_peak = m.stats.cpu_peak,
                .mem_peak = m.stats.mem_peak,
                .frame_avg = m.stats.frame_avg,
                .match_avg = m.stats.match_avg,
                .ocr_avg = m.stats.ocr_avg,
            }) catch continue;
        }
        std.mem.sort(api.PerfRunSummary, runs.items, {}, struct {
            fn lessThan(_: void, a: api.PerfRunSummary, b: api.PerfRunSummary) bool {
                return a.started_ms > b.started_ms;
            }
        }.lessThan);
        const out = api.PerfRunList{ .runs = runs.items, .dir = self.dir };
        return std.json.Stringify.valueAlloc(alloc, out, .{});
    }

    /// 读取指定 run 的样本与统计 JSON（api.PerfHistory）。
    pub fn historyJson(self: *Store, alloc: std.mem.Allocator, run_id: u64, since: u64, limit: usize) ![]u8 {
        var result = api.PerfHistory{ .run_id = run_id };
        if (!self.enabled) return std.json.Stringify.valueAlloc(alloc, result, .{});
        var dir = std.Io.Dir.cwd().openDir(self.io, self.dir, .{ .iterate = true }) catch
            return std.json.Stringify.valueAlloc(alloc, result, .{});
        defer dir.close(self.io);
        var prefix_buf: [32]u8 = undefined;
        const prefix = std.fmt.bufPrint(&prefix_buf, "perf-{d}-", .{run_id}) catch
            return std.json.Stringify.valueAlloc(alloc, result, .{});
        var meta_data: ?[]u8 = null;
        var sample_path: ?[]u8 = null;
        defer if (meta_data) |d| alloc.free(d);
        defer if (sample_path) |p| alloc.free(p);
        var it = dir.iterate();
        while (it.next(self.io) catch null) |entry| {
            if (!std.mem.startsWith(u8, entry.name, prefix)) continue;
            const full = std.fmt.allocPrint(alloc, "{s}/{s}", .{ self.dir, entry.name }) catch continue;
            if (std.mem.endsWith(u8, entry.name, ".meta.json")) {
                meta_data = std.Io.Dir.cwd().readFileAlloc(self.io, full, alloc, .limited(256 * 1024)) catch null;
                if (meta_data == null) alloc.free(full);
            } else if (std.mem.endsWith(u8, entry.name, ".jsonl")) {
                sample_path = full;
            } else alloc.free(full);
        }
        if (meta_data == null) return std.json.Stringify.valueAlloc(alloc, result, .{});
        const meta = std.json.parseFromSlice(MetaJson, alloc, meta_data.?, .{ .ignore_unknown_fields = true }) catch
            return std.json.Stringify.valueAlloc(alloc, result, .{});
        defer meta.deinit();
        result.task_name = meta.value.task;
        result.sample_count = meta.value.sample_count;
        result.stats = meta.value.stats;

        var samples: std.ArrayList(api.PerfSample) = .empty;
        defer samples.deinit(alloc);
        if (sample_path) |path| {
            const data_opt = std.Io.Dir.cwd().readFileAlloc(self.io, path, alloc, .limited(256 * 1024 * 1024)) catch null;
            if (data_opt) |data| {
                defer alloc.free(data);
                var lines = std.mem.splitScalar(u8, data, '\n');
                var idx: u64 = 0;
                const cap: usize = if (limit == 0) 300 else @min(limit, 1800);
                while (lines.next()) |line| {
                    if (line.len == 0) continue;
                    if (idx < since) { idx += 1; continue; }
                    if (samples.items.len >= cap) break;
                    const parsed = std.json.parseFromSlice(api.PerfSample, alloc, line, .{ .ignore_unknown_fields = true }) catch { idx += 1; continue; };
                    defer parsed.deinit();
                    samples.append(alloc, parsed.value) catch {};
                    idx += 1;
                }
            }
            result.resync = since == 0;
            result.samples = samples.items;
        }
        return std.json.Stringify.valueAlloc(alloc, result, .{});
    }
};

fn jsonName(s: []const u8) []const u8 {
    return if (std.mem.indexOfScalar(u8, s, '"') == null) s else "";
}

test "Store 关闭开关下不写文件" {
    var s = Store.init(std.testing.allocator, std.testing.io, "logs/perf-test");
    defer s.deinit();
    s.setEnabled(false);
    s.beginRun(1, "test");
    s.appendSample(.{});
    s.finishRun(.{}, 0);
}