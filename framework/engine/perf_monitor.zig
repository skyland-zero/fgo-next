//! 性能监控：任务执行期间每秒采样进程 CPU/物理内存与识别流水线耗时。
//!
//! - CPU：进程 user+kernel CPU 时间差分 / (墙钟 × 逻辑核心数)，范围 0..100%（全核心口径）。
//! - 内存：进程工作集（物理内存占用）。
//! - 取帧/匹配/OCR/帧率：对 `context.PerfCounters` 的 `total` 累计值做非破坏性差分，
//!   不影响战斗 `[perf]` 日志与 MCP perf 工具使用的 `take()` 清零语义。
//!
//! 生命周期：`begin()` 在任务启动时重置并启动采样线程，`end()` 在任务收尾时停止并 join，
//! 样本与统计保留到下次 `begin()`。系统 API 失败/非 Windows 只降级对应字段为 0，不影响任务。

const std = @import("std");
const builtin = @import("builtin");
const api = @import("../protocol/api.zig");
const context = @import("context.zig");
const perf_store = @import("perf_store.zig");

pub const ring_capacity: usize = 1800;
pub const sample_interval_ms: u32 = 1000;
pub const default_resync_limit: usize = 300;

const win = struct {
    const FileTime = extern struct { low: u32, high: u32 };
    const MemCounters = extern struct {
        cb: u32,
        page_fault_count: u32,
        peak_working_set: usize,
        working_set: usize,
        quota_peak_paged: usize,
        quota_paged: usize,
        quota_peak_nonpaged: usize,
        quota_nonpaged: usize,
        pagefile: usize,
        peak_pagefile: usize,
    };
    extern "kernel32" fn GetCurrentProcess() std.os.windows.HANDLE;
    extern "kernel32" fn GetProcessTimes(process: std.os.windows.HANDLE, creation: *FileTime, exit: *FileTime, kernel: *FileTime, user: *FileTime) c_int;
    extern "kernel32" fn K32GetProcessMemoryInfo(process: std.os.windows.HANDLE, counters: *MemCounters, cb: u32) c_int;
    extern "kernel32" fn GetActiveProcessorCount(group: u16) u32;
};

/// 当前进程累计 CPU 时间（user+kernel，100ns 单位）；不可用时 null。
fn processCpu100ns() ?u64 {
    if (builtin.os.tag != .windows) return null;
    var c: win.FileTime = .{ .low = 0, .high = 0 };
    var e: win.FileTime = .{ .low = 0, .high = 0 };
    var k: win.FileTime = .{ .low = 0, .high = 0 };
    var u: win.FileTime = .{ .low = 0, .high = 0 };
    if (win.GetProcessTimes(win.GetCurrentProcess(), &c, &e, &k, &u) == 0) return null;
    const kt: u64 = (@as(u64, k.high) << 32) | k.low;
    const ut: u64 = (@as(u64, u.high) << 32) | u.low;
    return kt + ut;
}

/// 进程内存快照：工作集 / 峰值工作集 / 提交大小（字节）。一次系统调用取全，
/// 避免为峰值/提交字段重复调用 K32GetProcessMemoryInfo。不可用时 null。
const MemSnapshot = struct { ws: u64, peak_ws: u64, commit: u64 };

fn memorySnapshot() ?MemSnapshot {
    if (builtin.os.tag != .windows) return null;
    var m: win.MemCounters = std.mem.zeroes(win.MemCounters);
    m.cb = @sizeOf(win.MemCounters);
    if (win.K32GetProcessMemoryInfo(win.GetCurrentProcess(), &m, m.cb) == 0) return null;
    return .{
        .ws = @intCast(m.working_set),
        .peak_ws = @intCast(m.peak_working_set),
        .commit = @intCast(m.pagefile),
    };
}

/// 逻辑核心总数（跨处理器组）；取不到回退 1。
fn logicalCores() u32 {
    if (builtin.os.tag != .windows) return 1;
    const n = win.GetActiveProcessorCount(0xFFFF);
    return if (n == 0) 1 else n;
}

fn monoNs(io: std.Io) i128 {
    return std.Io.Timestamp.now(io, .awake).toNanoseconds();
}

fn realMs(io: std.Io) i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(io, .real).toNanoseconds(), 1_000_000));
}

fn ratio(n: u64, d: u64) f64 {
    if (d == 0) return 0;
    return @as(f64, @floatFromInt(n)) / @as(f64, @floatFromInt(d));
}

fn nsToMs(ns: u64, calls: u64) f64 {
    if (calls == 0) return 0;
    return @as(f64, @floatFromInt(ns)) / @as(f64, @floatFromInt(calls)) / 1_000_000.0;
}

fn finite(v: f64) f64 {
    return if (std.math.isFinite(v)) v else 0;
}

const Acc = struct {
    cpu_sum: f64 = 0,
    cpu_n: u64 = 0,
    cpu_peak: f64 = 0,
    mem_sum: f64 = 0,
    mem_n: u64 = 0,
    mem_peak: f64 = 0,
    fps_sum: f64 = 0,
    fps_n: u64 = 0,
    fps_peak: f64 = 0,
    capture_peak: f64 = 0,
    post_peak: f64 = 0,
    frame_peak: f64 = 0,
    match_peak: f64 = 0,
    ocr_peak: f64 = 0,
    decision_total_peak: f64 = 0,
    decision_settle_peak: f64 = 0,
    decision_perceive_peak: f64 = 0,
    decision_skill_peak: f64 = 0,
    decision_card_wait_peak: f64 = 0,
    decision_card_select_peak: f64 = 0,
    commit_peak: f64 = 0,
    proc_peak_ws_mb: f64 = 0,
};

pub const Monitor = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    cond: std.Io.Condition = .init,
    /// 串行化 end()：保证 begin() 之前上一轮采样线程已完全退出。
    join_mutex: std.Io.Mutex = .init,
    thread: ?std.Thread = null,
    stop_flag: bool = false,
    sampling: bool = false,
    counters: ?*const context.PerfCounters = null,
    /// 关停开关：false 时不建采样线程、不落盘（任务行为与无监控一致）。
    enabled: bool = true,
    /// 落盘存储（由 Engine 持有并注入）；采样线程负责全部文件 I/O。
    store: ?*perf_store.Store = null,
    /// 本次任务名（dupe 持有，避免任务结束后字符串失效）。
    task_name: []u8 = &.{},
    run_id: u64 = 0,
    cores: u32 = 1,
    ring: []api.PerfSample = &.{},
    /// 本次运行已产生的样本总数（sample i 存于 ring[i % ring.len]）。
    seq: u64 = 0,
    start_ns: i128 = 0,
    last_ns: i128 = 0,
    last_cpu: u64 = 0,
    base_tot: context.PerfTotals = .{},
    last_tot: context.PerfTotals = .{},
    acc: Acc = .{},

    pub fn init(allocator: std.mem.Allocator, io: std.Io) Monitor {
        return .{ .allocator = allocator, .io = io };
    }

    pub fn setEnabled(self: *Monitor, enabled: bool) void {
        self.enabled = enabled;
        if (!enabled) self.end();
    }

    pub fn deinit(self: *Monitor) void {
        self.end();
        if (self.ring.len > 0) self.allocator.free(self.ring);
        self.ring = &.{};
        if (self.task_name.len > 0) self.allocator.free(self.task_name);
        self.task_name = &.{};
    }

    /// 任务启动：重置样本与统计、建立 CPU/计数基线并启动采样线程。
    /// 调用方须已清零 `counters`（`engine.perf_counters = .{}`）。
    pub fn begin(self: *Monitor, counters: *const context.PerfCounters, run_id: u64, store: ?*perf_store.Store, task_name: []const u8) void {
        self.end();
        if (self.ring.len == 0) {
            self.ring = self.allocator.alloc(api.PerfSample, ring_capacity) catch return;
        }
        const now = monoNs(self.io);
        if (self.task_name.len > 0) self.allocator.free(self.task_name);
        self.task_name = self.allocator.dupe(u8, task_name) catch &.{};
        self.mutex.lockUncancelable(self.io);
        self.counters = counters;
        self.store = store;
        self.run_id = run_id;
        self.seq = 0;
        self.acc = .{};
        self.stop_flag = false;
        self.cores = logicalCores();
        self.start_ns = now;
        self.last_ns = now;
        self.last_cpu = processCpu100ns() orelse 0;
        self.base_tot = counters.totals();
        self.last_tot = self.base_tot;
        self.mutex.unlock(self.io);

        if (!self.enabled) {
            self.sampling = false;
            return;
        }
        const th = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, threadMain, .{self}) catch null;
        self.mutex.lockUncancelable(self.io);
        self.thread = th;
        self.sampling = th != null;
        self.mutex.unlock(self.io);
    }

    /// 任务收尾：停止采样线程并 join；样本与统计保留供查看。可重复调用。
    pub fn end(self: *Monitor) void {
        self.join_mutex.lockUncancelable(self.io);
        defer self.join_mutex.unlock(self.io);
        self.mutex.lockUncancelable(self.io);
        const th = self.thread;
        self.thread = null;
        self.stop_flag = true;
        self.mutex.unlock(self.io);
        self.cond.broadcast(self.io);
        if (th) |t| t.join();
        self.mutex.lockUncancelable(self.io);
        self.sampling = false;
        self.mutex.unlock(self.io);
    }

    fn threadMain(self: *Monitor) void {
        // 落盘 I/O 全部在此采样线程执行：任务线程不碰磁盘。
        if (self.store) |store| store.beginRun(self.run_id, self.task_name);
        const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromMilliseconds(sample_interval_ms), .clock = .awake } };
        while (true) {
            self.mutex.lockUncancelable(self.io);
            if (!self.stop_flag) self.cond.waitTimeout(self.io, &self.mutex, timeout) catch {};
            const stopped = self.stop_flag;
            self.mutex.unlock(self.io);
            if (stopped) break;
            self.sampleOnce();
        }
        // 收尾：先刷新最新计数（补足不足 1s 的尾段），再写 meta.json 并清理旧 run。
        if (self.store) |store| {
            self.mutex.lockUncancelable(self.io);
            if (self.counters) |counters| self.last_tot = counters.totals();
            const stats = self.statsLocked();
            const count = self.seq;
            self.mutex.unlock(self.io);
            store.finishRun(stats, count);
        }
    }

    fn sampleOnce(self: *Monitor) void {
        const counters = self.counters orelse return;
        const now = monoNs(self.io);
        const cpu = processCpu100ns();
        const mem = memorySnapshot();
        const tot = counters.totals();
        const wall_ms = realMs(self.io);

        self.mutex.lockUncancelable(self.io);
        if (self.stop_flag or self.ring.len == 0) {
            self.mutex.unlock(self.io);
            return;
        }
        const dt_ns = now - self.last_ns;
        if (dt_ns <= 0) {
            self.mutex.unlock(self.io);
            return;
        }
        const dt_f: f64 = @floatFromInt(dt_ns);

        var s: api.PerfSample = .{};
        s.t_ms = wall_ms;
        s.elapsed_ms = @intCast(@max(0, @divTrunc(now - self.start_ns, 1_000_000)));

        const cores_f: f64 = @floatFromInt(@max(1, self.cores));
        if (cpu) |c| {
            const d_cpu: f64 = @floatFromInt(c -| self.last_cpu);
            const cores_used = std.math.clamp(d_cpu * 100.0 / dt_f, 0.0, cores_f);
            s.cpu_cores = finite(cores_used);
            s.cpu_pct = finite(cores_used / cores_f * 100.0);
            self.last_cpu = c;
        }
        if (mem) |m| {
            const mb = @as(f64, @floatFromInt(m.ws)) / (1024.0 * 1024.0);
            s.mem_mb = mb;
            s.proc_peak_ws_mb = @as(f64, @floatFromInt(m.peak_ws)) / (1024.0 * 1024.0);
            s.commit_mb = @as(f64, @floatFromInt(m.commit)) / (1024.0 * 1024.0);
            const a0 = &self.acc;
            a0.mem_sum += mb;
            a0.mem_n += 1;
            a0.mem_peak = @max(a0.mem_peak, mb);
            a0.commit_peak = @max(a0.commit_peak, s.commit_mb);
            a0.proc_peak_ws_mb = @max(a0.proc_peak_ws_mb, s.proc_peak_ws_mb);
        }

        const last = self.last_tot;
        const d_new = tot.new_frame_count -| last.new_frame_count;
        const d_skip = tot.skip_count -| last.skip_count;
        const calls = d_new + d_skip;
        if (calls > 0) {
            const d_all = tot.refresh_all_ns -| last.refresh_all_ns;
            const d_cap = @min(tot.capture_ns -| last.capture_ns, d_all);
            s.capture_ms = nsToMs(d_cap, calls);
            s.post_ms = nsToMs(d_all - d_cap, calls);
            s.skip_rate = ratio(d_skip, calls);
        }
        const d_match = tot.match_count -| last.match_count;
        if (d_match > 0) s.match_ms = nsToMs(tot.match_ns -| last.match_ns, d_match);
        const d_ocr = tot.ocr_count -| last.ocr_count;
        if (d_ocr > 0) s.ocr_ms = nsToMs(tot.ocr_ns -| last.ocr_ns, d_ocr);
        s.fps = finite(@as(f64, @floatFromInt(d_new)) / (dt_f / 1_000_000_000.0));

        // 批量匹配并发比例与 OCR 批 ROI（本秒差分）。
        const d_batch = tot.batch_count -| last.batch_count;
        const d_parallel = tot.batch_parallel_count -| last.batch_parallel_count;
        if (d_batch > 0) s.batch_parallel_rate = std.math.clamp(ratio(d_parallel, d_batch), 0.0, 1.0);
        const d_ocr_batch_calls = tot.ocr_batch_count -| last.ocr_batch_count;
        const d_ocr_batch_rois = tot.ocr_batch_rois -| last.ocr_batch_rois;
        if (d_ocr > 0) {
            s.ocr_batch_calls = d_ocr_batch_calls;
            s.ocr_batch_rois = d_ocr_batch_rois;
        }

        // 决策分段（本秒差分，取每回合平均 ms）。
        const d_decide = tot.decide_count -| last.decide_count;
        if (d_decide > 0) {
            s.decide = .{
                .total_avg = nsToMs(tot.decide_ns -| last.decide_ns, d_decide),
                .settle_avg = nsToMs(tot.decide_settle_ns -| last.decide_settle_ns, d_decide),
                .perceive_avg = nsToMs(tot.decide_perceive_ns -| last.decide_perceive_ns, d_decide),
                .skill_avg = nsToMs(tot.decide_skill_ns -| last.decide_skill_ns, d_decide),
                .card_wait_avg = nsToMs(tot.decide_card_wait_ns -| last.decide_card_wait_ns, d_decide),
                .card_select_avg = nsToMs(tot.decide_card_select_ns -| last.decide_card_select_ns, d_decide),
            };
        }

        // 全程累计（平均/峰值）。
        const a = &self.acc;
        a.cpu_sum += s.cpu_pct;
        a.cpu_n += 1;
        a.cpu_peak = @max(a.cpu_peak, s.cpu_pct);
        a.fps_sum += s.fps;
        a.fps_n += 1;
        a.fps_peak = @max(a.fps_peak, s.fps);
        if (s.capture_ms) |v| a.capture_peak = @max(a.capture_peak, v);
        if (s.post_ms) |v| a.post_peak = @max(a.post_peak, v);
        if (s.capture_ms != null and s.post_ms != null) {
            a.frame_peak = @max(a.frame_peak, s.capture_ms.? + s.post_ms.?);
        }
        if (s.match_ms) |v| a.match_peak = @max(a.match_peak, v);
        if (s.ocr_ms) |v| a.ocr_peak = @max(a.ocr_peak, v);
        if (s.decide) |d| {
            a.decision_total_peak = @max(a.decision_total_peak, d.total_avg);
            a.decision_settle_peak = @max(a.decision_settle_peak, d.settle_avg);
            a.decision_perceive_peak = @max(a.decision_perceive_peak, d.perceive_avg);
            a.decision_skill_peak = @max(a.decision_skill_peak, d.skill_avg);
            a.decision_card_wait_peak = @max(a.decision_card_wait_peak, d.card_wait_avg);
            a.decision_card_select_peak = @max(a.decision_card_select_peak, d.card_select_avg);
        }

        self.ring[@intCast(self.seq % self.ring.len)] = s;
        self.seq += 1;
        const store_opt = self.store;
        self.last_ns = now;
        self.last_tot = tot;
        self.mutex.unlock(self.io);
        // 磁盘写盘放在 mutex 外执行（store 自身持锁），不阻塞任务查询/收尾。
        if (store_opt) |store| store.appendSample(s);
    }

    fn statsLocked(self: *const Monitor) api.PerfStats {
        const t = self.last_tot;
        const b = self.base_tot;
        const a = self.acc;
        const new_f = t.new_frame_count -| b.new_frame_count;
        const skip = t.skip_count -| b.skip_count;
        const calls = new_f + skip;
        const all_ns = t.refresh_all_ns -| b.refresh_all_ns;
        const cap_ns = @min(t.capture_ns -| b.capture_ns, all_ns);
        const match_n = t.match_count -| b.match_count;
        const ocr_n = t.ocr_count -| b.ocr_count;
        const match_hit = t.match_cache_hit -| b.match_cache_hit;
        const ocr_hit = t.ocr_cache_hit -| b.ocr_cache_hit;
        const batch_n = t.batch_count -| b.batch_count;
        const parallel_n = t.batch_parallel_count -| b.batch_parallel_count;
        const ocr_batch_calls = t.ocr_batch_count -| b.ocr_batch_count;
        const ocr_batch_rois = t.ocr_batch_rois -| b.ocr_batch_rois;
        const decide_n = t.decide_count -| b.decide_count;
        const capture_avg = nsToMs(cap_ns, calls);
        const post_avg = nsToMs(all_ns - cap_ns, calls);
        return .{
            .cores = self.cores,
            .cpu_avg = if (a.cpu_n > 0) a.cpu_sum / @as(f64, @floatFromInt(a.cpu_n)) else 0,
            .cpu_peak = a.cpu_peak,
            .mem_avg = if (a.mem_n > 0) a.mem_sum / @as(f64, @floatFromInt(a.mem_n)) else 0,
            .mem_peak = a.mem_peak,
            .capture_avg = capture_avg,
            .capture_peak = a.capture_peak,
            .post_avg = post_avg,
            .post_peak = a.post_peak,
            .frame_avg = capture_avg + post_avg,
            .frame_peak = a.frame_peak,
            .match_avg = nsToMs(t.match_ns -| b.match_ns, match_n),
            .match_peak = a.match_peak,
            .ocr_avg = nsToMs(t.ocr_ns -| b.ocr_ns, ocr_n),
            .ocr_peak = a.ocr_peak,
            .fps_avg = if (a.fps_n > 0) a.fps_sum / @as(f64, @floatFromInt(a.fps_n)) else 0,
            .fps_peak = a.fps_peak,
            .skip_rate = ratio(skip, calls),
            .match_hit_rate = ratio(match_hit, match_hit + match_n),
            .ocr_hit_rate = ratio(ocr_hit, ocr_hit + ocr_n),
            .ocr_batch_ratio = @min(1.0, ratio(t.ocr_batch_rois -| b.ocr_batch_rois, ocr_n)),
            .prefilter_skip = t.prefilter_skip_count -| b.prefilter_skip_count,
            .taps = t.tap_count -| b.tap_count,
            .batch_parallel_rate = std.math.clamp(ratio(parallel_n, batch_n), 0.0, 1.0),
            .ocr_batch_calls = ocr_batch_calls,
            .ocr_batch_rois = ocr_batch_rois,
            .proc_peak_ws_mb = a.proc_peak_ws_mb,
            .commit_mb = a.commit_peak,
            .decision = .{
                .total_avg = nsToMs(t.decide_ns -| b.decide_ns, decide_n),
                .total_peak = a.decision_total_peak,
                .settle_avg = nsToMs(t.decide_settle_ns -| b.decide_settle_ns, decide_n),
                .perceive_avg = nsToMs(t.decide_perceive_ns -| b.decide_perceive_ns, decide_n),
                .skill_avg = nsToMs(t.decide_skill_ns -| b.decide_skill_ns, decide_n),
                .card_wait_avg = nsToMs(t.decide_card_wait_ns -| b.decide_card_wait_ns, decide_n),
                .card_select_avg = nsToMs(t.decide_card_select_ns -| b.decide_card_select_ns, decide_n),
                .turns = decide_n,
                .card_tries = t.decide_card_tries -| b.decide_card_tries,
                .skill_casts = t.decide_skill_casts -| b.decide_skill_casts,
            },
        };
    }

    /// 序列化 `api.PerfSnapshot`（调用方 free）。
    /// - resync：首次/`since==0`/`run_id` 与客户端不一致/`since` 越界或已被环形缓冲覆盖；
    ///   此时返回最近 `limit` 个样本，客户端整体替换；
    /// - 否则返回 `since` 之后的增量样本。
    pub fn snapshotJson(
        self: *Monitor,
        alloc: std.mem.Allocator,
        running: bool,
        since: u64,
        client_run_id: u64,
        limit_in: usize,
    ) ![]u8 {
        const limit = if (limit_in == 0) default_resync_limit else @min(limit_in, ring_capacity);
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);

        var snap: api.PerfSnapshot = .{
            .running = running,
            .sampling = self.sampling,
            .interval_ms = sample_interval_ms,
            .run_id = self.run_id,
            .sample_count = self.seq,
            .stats = self.statsLocked(),
        };
        const cap: u64 = @intCast(self.ring.len);
        const count: u64 = @min(self.seq, cap);
        const oldest: u64 = self.seq - count;
        var resync = since == 0 or client_run_id != self.run_id or since > self.seq or since < oldest;
        var start: u64 = if (resync) self.seq -| @min(count, limit) else since;
        if (!resync and self.seq - start > limit) {
            start = self.seq - limit;
            resync = true;
        }
        snap.resync = resync;
        const n: usize = @intCast(self.seq - start);
        const out = try alloc.alloc(api.PerfSample, n);
        defer alloc.free(out);
        for (0..n) |i| {
            out[i] = self.ring[@intCast((start + i) % cap)];
        }
        snap.samples = out;
        const text = try std.json.Stringify.valueAlloc(alloc, snap, .{});
        defer alloc.free(text);
        return std.fmt.allocPrint(alloc, "{s}\n", .{text});
    }
};

test "ratio 与 nsToMs 边界" {
    try std.testing.expectEqual(@as(f64, 0), ratio(1, 0));
    try std.testing.expectEqual(@as(f64, 0.5), ratio(1, 2));
    try std.testing.expectEqual(@as(f64, 0), nsToMs(5, 0));
    try std.testing.expectEqual(@as(f64, 2.0), nsToMs(4_000_000, 2));
}

test "未运行时快照为空且 resync" {
    var m = Monitor.init(std.testing.allocator, std.testing.io);
    defer m.deinit();
    const json = try m.snapshotJson(std.testing.allocator, false, 0, 0, 0);
    defer std.testing.allocator.free(json);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"resync\":true") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"samples\":[]") != null);
}
