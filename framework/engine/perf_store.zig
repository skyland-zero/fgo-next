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
    mutex: std.Io.Mutex = .init,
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
        if (self.dir.len > 0) self.allocator.free(self.dir);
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
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.closeCurrent();
        if (!self.enabled or !self.ensureDir()) return;
        var tbuf: [32]u8 = undefined;
        const ts = stamp(self.io, &tbuf);
        const base = std.fmt.allocPrint(self.allocator, "perf-{d}-{s}", .{ run_id, ts }) catch return;
        var name_buf: [256]u8 = undefined;
        const path = std.fmt.bufPrint(&name_buf, "{s}/{s}.jsonl", .{ self.dir, base }) catch {
            self.allocator.free(base);
            return;
        };
        const f = std.Io.Dir.cwd().createFile(self.io, path, .{ .truncate = true }) catch {
            self.allocator.free(base);
            return;
        };
        self.base = base;
        if (self.task_name.len > 0) self.allocator.free(self.task_name);
        self.task_name = self.allocator.dupe(u8, task_name) catch &.{};
        self.run_id = run_id;
        self.started_ms = @intCast(@divTrunc(std.Io.Timestamp.now(self.io, .real).toNanoseconds(), std.time.ns_per_ms));
        self.file = f;
        self.file_size = 0;
        const start = StartLine{ .run_id = run_id, .task = self.task_name, .started_ms = self.started_ms };
        self.writeJsonLine(start);
    }

    /// 追加一条样本（JSONL 一行）。只在采样线程调用。
    pub fn appendSample(self: *Store, s: api.PerfSample) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (!self.enabled) return;
        self.writeJsonLine(s);
    }

    /// 直接序列化成一行 JSONL 到栈缓冲（无堆分配）。
    fn writeJsonLine(self: *Store, value: anytype) void {
        const f = self.file orelse return;
        var line_buf: [line_cap]u8 = undefined;
        var fw = std.Io.Writer.fixed(&line_buf);
        std.json.Stringify.value(value, .{}, &fw) catch return;
        fw.writeByte('\n') catch return;
        const line = fw.buffered();
        f.writePositionalAll(self.io, line, self.file_size) catch return;
        self.file_size += line.len;
    }

    /// 任务收尾（采样线程退出前调用）：写 meta.json、关闭文件、清理旧 run。
    pub fn finishRun(self: *Store, stats: api.PerfStats, sample_count: u64) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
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
        const path = std.fmt.bufPrint(&name_buf, "{s}/{s}.meta.json", .{ self.dir, self.base }) catch {
            self.closeCurrent();
            return;
        };
        const f = std.Io.Dir.cwd().createFile(self.io, path, .{ .truncate = true }) catch {
            self.closeCurrent();
            return;
        };
        defer f.close(self.io);
        const meta = MetaLine{
            .run_id = self.run_id,
            .task = self.task_name,
            .started_ms = self.started_ms,
            .ended_ms = ended_ms,
            .sample_count = sample_count,
            .stats = stats,
        };
        var text_buf: [2048]u8 = undefined;
        var fw = std.Io.Writer.fixed(&text_buf);
        if (std.json.Stringify.value(meta, .{}, &fw)) |_| {
            f.writePositionalAll(self.io, fw.buffered(), 0) catch {};
        } else |_| {
            const text = std.json.Stringify.valueAlloc(self.allocator, meta, .{}) catch {
                self.closeCurrent();
                return;
            };
            defer self.allocator.free(text);
            f.writePositionalAll(self.io, text, 0) catch {};
        }
        self.pruneLocked();
        self.closeCurrent();
    }

    /// 删除超过 keep_runs 的最旧 run（按 meta 文件修改时间排序）。fail-soft。
    fn pruneLocked(self: *Store) void {
        var dir = std.Io.Dir.cwd().openDir(self.io, self.dir, .{ .iterate = true }) catch return;
        defer dir.close(self.io);
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const aa = arena.allocator();
        var metas: [256]struct { name: []const u8, mtime: i128 } = undefined;
        var n: usize = 0;
        var it = dir.iterate();
        while (it.next(self.io) catch null) |entry| {
            if (!std.mem.endsWith(u8, entry.name, ".meta.json")) continue;
            if (n >= metas.len) break;
            var full_buf: [512]u8 = undefined;
            const full = std.fmt.bufPrint(&full_buf, "{s}/{s}", .{ self.dir, entry.name }) catch continue;
            const st = std.Io.Dir.cwd().statFile(self.io, full, .{}) catch continue;
            const name = aa.dupe(u8, entry.name) catch continue;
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
            var del_buf: [512]u8 = undefined;
            if (std.fmt.bufPrint(&del_buf, "{s}/{s}", .{ self.dir, metas[k].name })) |meta_path| {
                std.Io.Dir.cwd().deleteFile(self.io, meta_path) catch {};
            } else |_| {}
            if (std.fmt.bufPrint(&del_buf, "{s}/{s}.jsonl", .{ self.dir, stem })) |json_path| {
                std.Io.Dir.cwd().deleteFile(self.io, json_path) catch {};
            } else |_| {}
        }
    }

    /// 列出已完成 run 的摘要 JSON（api.PerfRunList）。只读 .meta.json。
    pub fn listRunsJson(self: *Store, alloc: std.mem.Allocator) ![]u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        var runs: std.ArrayList(api.PerfRunSummary) = .empty;
        defer {
            for (runs.items) |r| {
                if (r.task_name.len > 0) alloc.free(r.task_name);
            }
            runs.deinit(alloc);
        }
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
            const task_copy = alloc.dupe(u8, m.task) catch "";
            runs.append(alloc, .{
                .run_id = m.run_id,
                .task_name = task_copy,
                .started_ms = m.started_ms,
                .ended_ms = m.ended_ms,
                .sample_count = m.sample_count,
                .cpu_avg = m.stats.cpu_avg,
                .cpu_peak = m.stats.cpu_peak,
                .mem_peak = m.stats.mem_peak,
                .frame_avg = m.stats.frame_avg,
                .match_avg = m.stats.match_avg,
                .ocr_avg = m.stats.ocr_avg,
            }) catch {
                if (task_copy.len > 0) alloc.free(task_copy);
                continue;
            };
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
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        var result = api.PerfHistory{ .run_id = run_id };
        if (!self.enabled) return std.json.Stringify.valueAlloc(alloc, result, .{});
        var dir = std.Io.Dir.cwd().openDir(self.io, self.dir, .{ .iterate = true }) catch
            return std.json.Stringify.valueAlloc(alloc, result, .{});
        defer dir.close(self.io);
        var prefix_buf: [32]u8 = undefined;
        const prefix = std.fmt.bufPrint(&prefix_buf, "perf-{d}-", .{run_id}) catch
            return std.json.Stringify.valueAlloc(alloc, result, .{});
        // 选中最新的同 stem（perf-<id>-<ts>）的 meta.json 与 jsonl，避免跨重启错配或漏释放。
        var chosen_stem: ?[]u8 = null;
        defer if (chosen_stem) |s| alloc.free(s);
        var it = dir.iterate();
        while (it.next(self.io) catch null) |entry| {
            if (!std.mem.startsWith(u8, entry.name, prefix)) continue;
            if (!std.mem.endsWith(u8, entry.name, ".meta.json")) continue;
            const stem = entry.name[0 .. entry.name.len - ".meta.json".len];
            if (chosen_stem == null or std.mem.order(u8, stem, chosen_stem.?) == .gt) {
                const next = alloc.dupe(u8, stem) catch continue;
                if (chosen_stem) |old| alloc.free(old);
                chosen_stem = next;
            }
        }
        const stem = chosen_stem orelse return std.json.Stringify.valueAlloc(alloc, result, .{});
        const meta_path = std.fmt.allocPrint(alloc, "{s}/{s}.meta.json", .{ self.dir, stem }) catch
            return std.json.Stringify.valueAlloc(alloc, result, .{});
        defer alloc.free(meta_path);
        const meta_data = std.Io.Dir.cwd().readFileAlloc(self.io, meta_path, alloc, .limited(256 * 1024)) catch
            return std.json.Stringify.valueAlloc(alloc, result, .{});
        defer alloc.free(meta_data);
        const meta = std.json.parseFromSlice(MetaJson, alloc, meta_data, .{ .ignore_unknown_fields = true }) catch
            return std.json.Stringify.valueAlloc(alloc, result, .{});
        defer meta.deinit();
        result.task_name = meta.value.task;
        result.sample_count = meta.value.sample_count;
        result.stats = meta.value.stats;

        const sample_path = std.fmt.allocPrint(alloc, "{s}/{s}.jsonl", .{ self.dir, stem }) catch
            return std.json.Stringify.valueAlloc(alloc, result, .{});
        defer alloc.free(sample_path);
        var samples: std.ArrayList(api.PerfSample) = .empty;
        defer samples.deinit(alloc);
        const file_opt = std.Io.Dir.cwd().openFile(self.io, sample_path, .{}) catch null;
        if (file_opt) |file| {
            defer file.close(self.io);
            var rbuf: [16 * 1024]u8 = undefined;
            var freader = file.reader(self.io, &rbuf);
            var idx: u64 = 0;
            const cap: usize = if (limit == 0) 300 else @min(limit, 1800);
            while (true) {
                const line_opt = freader.interface.takeDelimiter('\n') catch |err| switch (err) {
                    error.StreamTooLong => {
                        // 超长异常行丢弃到行尾后继续，避免中止分页查询。
                        _ = freader.interface.discardDelimiterInclusive('\n') catch break;
                        continue;
                    },
                    else => break,
                };
                const line = line_opt orelse break;
                const trimmed = std.mem.trimEnd(u8, line, "\r");
                if (trimmed.len == 0) continue;
                // 跳过 {"kind":"start",...} 表头行，否则 ignore_unknown_fields 会把它解析成全 0 样本。
                if (std.mem.indexOf(u8, trimmed, "\"kind\":\"start\"") != null) continue;
                if (idx < since) {
                    idx += 1;
                    continue;
                }
                if (samples.items.len >= cap) break;
                const parsed = std.json.parseFromSlice(api.PerfSample, alloc, trimmed, .{ .ignore_unknown_fields = true }) catch {
                    idx += 1;
                    continue;
                };
                defer parsed.deinit();
                samples.append(alloc, parsed.value) catch {};
                idx += 1;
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

test "Store historyJson 跳过 start 表头行且 listRunsJson/historyJson 零泄漏" {
    const alloc = std.testing.allocator;
    const io = std.testing.io;
    const dir = "logs/perf-unit-p1";
    std.Io.Dir.cwd().deleteTree(io, dir) catch {};
    defer std.Io.Dir.cwd().deleteTree(io, dir) catch {};

    var s = Store.init(alloc, io, dir);
    defer s.deinit();
    s.beginRun(42, "demo-task");
    s.appendSample(.{ .elapsed_ms = 1000, .cpu_pct = 12.5, .mem_mb = 80.0 });
    s.appendSample(.{ .elapsed_ms = 2000, .cpu_pct = 15.0, .mem_mb = 82.0 });
    s.finishRun(.{ .cpu_avg = 13.75 }, 2);

    const list_json = try s.listRunsJson(alloc);
    defer alloc.free(list_json);
    try std.testing.expect(std.mem.indexOf(u8, list_json, "demo-task") != null);

    const hist_json = try s.historyJson(alloc, 42, 0, 10);
    defer alloc.free(hist_json);
    var parsed = try std.json.parseFromSlice(api.PerfHistory, alloc, hist_json, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 2), parsed.value.samples.len);
    try std.testing.expectEqual(@as(u64, 1000), parsed.value.samples[0].elapsed_ms);
    try std.testing.expectEqual(@as(u64, 2000), parsed.value.samples[1].elapsed_ms);
}