//! 通用定时排程器（引擎级，游戏无关）。
//! - 持久化 %LOCALAPPDATA%\automation\scheduler.json；
//! - 支持 interval（每 N 分钟）与 daily（本地日时刻 HH:MM，按 utc_offset_minutes 换算）；
//! - 同一时刻只启动一个任务；任务运行中/设备不可用时跳过并稍后重试；
//! - 提供 engine 线程 tick 所需的 takeDueJob / markStarted / markFailed 以及 REST/MCP 所需的增删改查序列化。

const std = @import("std");
const api = @import("../protocol/api.zig");

pub const max_jobs: usize = 64;
pub const max_every_minutes: i64 = 525_600; // 1 年，防止 i64 毫秒乘法溢出
const max_times_len: usize = 256;

pub const DueJob = struct {
    id: []u8,
    task_id: []u8,
    opts_json: []u8,

    pub fn free(self: DueJob, alloc: std.mem.Allocator) void {
        alloc.free(self.id);
        alloc.free(self.task_id);
        alloc.free(self.opts_json);
    }
};

pub const Job = struct {
    id: []u8,
    name: []u8,
    task_id: []u8,
    opts_json: []u8,
    enabled: bool = true,
    kind: []u8,
    every_minutes: i64 = 60,
    times: []u8,
    utc_offset_minutes: i32 = 480,
    next_due_ms: i64 = 0,
    last_run_ms: i64 = 0,
    last_run_id: u64 = 0,
    last_error: []u8 = &.{},
    retry_after_ms: i64 = 0,
    force_run: bool = false,
};

fn freeJobFields(alloc: std.mem.Allocator, job: *Job) void {
    alloc.free(job.id);
    alloc.free(job.name);
    alloc.free(job.task_id);
    alloc.free(job.opts_json);
    alloc.free(job.kind);
    alloc.free(job.times);
    if (job.last_error.len > 0) alloc.free(job.last_error);
    job.last_error = &.{};
}

fn dupOrEmpty(alloc: std.mem.Allocator, s: []const u8) ![]u8 {
    return alloc.dupe(u8, s);
}

/// 解析 "04:05,12:30" 为当日内分钟数列表（去重排序由调用方/计算函数处理）。
pub fn parseDailyTimes(times_csv: []const u8, out: *[64]i32) usize {
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, times_csv, ',');
    while (it.next()) |raw| {
        const s = std.mem.trim(u8, raw, " \t\r\n");
        if (s.len == 0) continue;
        const colon = std.mem.indexOfScalar(u8, s, ':') orelse continue;
        if (colon == 0 or colon + 1 >= s.len) continue;
        const hh = std.fmt.parseInt(i32, s[0..colon], 10) catch continue;
        const mm = std.fmt.parseInt(i32, s[colon + 1 ..], 10) catch continue;
        if (hh < 0 or hh > 23 or mm < 0 or mm > 59) continue;
        if (count >= out.len) break;
        out[count] = hh * 60 + mm;
        count += 1;
    }
    return count;
}

/// 严格校验 "04:05,12:30"：所有条目必须合法且非空，最多 64 个时点。
pub fn validateDailyTimes(times_csv: []const u8, out: *[64]i32) bool {
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, times_csv, ',');
    while (it.next()) |raw| {
        const s = std.mem.trim(u8, raw, " \t\r\n");
        if (s.len == 0) return false;
        const colon = std.mem.indexOfScalar(u8, s, ':') orelse return false;
        if (colon == 0 or colon + 1 >= s.len) return false;
        const hh_s = s[0..colon];
        const mm_s = s[colon + 1 ..];
        if (hh_s.len > 2 or mm_s.len > 2) return false;
        for (hh_s) |c| if (c < '0' or c > '9') return false;
        for (mm_s) |c| if (c < '0' or c > '9') return false;
        const hh = std.fmt.parseInt(i32, hh_s, 10) catch return false;
        const mm = std.fmt.parseInt(i32, mm_s, 10) catch return false;
        if (hh < 0 or hh > 23 or mm < 0 or mm > 59) return false;
        if (count >= out.len) return false;
        out[count] = hh * 60 + mm;
        count += 1;
    }
    return count > 0;
}

fn floorDiv(a: i64, b: i64) i64 {
    const q = @divTrunc(a, b);
    const r = @rem(a, b);
    return if (r < 0) q - 1 else q;
}

/// 计算从 now_ms 之后下一个 daily 时点；无合法时点返回 0（永不到期）。
pub fn nextDailyDueMs(times_csv: []const u8, utc_offset_minutes: i32, now_ms: i64) i64 {
    var slots: [64]i32 = undefined;
    const n = parseDailyTimes(times_csv, &slots);
    if (n == 0) return 0;
    const offset_sec: i64 = @as(i64, utc_offset_minutes) * 60;
    const now_sec = floorDiv(now_ms, 1000);
    const local_sec = now_sec + offset_sec;
    const day = floorDiv(local_sec, 86400);
    var best: i64 = -1;
    var d: i64 = 0;
    while (d <= 1) : (d += 1) {
        for (slots[0..n]) |slot| {
            const target_local_day_sec = (day + d) * 86400 + @as(i64, slot) * 60;
            if (d == 0 and target_local_day_sec <= local_sec) continue;
            const due_sec = target_local_day_sec - offset_sec;
            if (best < 0 or due_sec < best) best = due_sec;
        }
        if (best >= 0) break;
    }
    if (best < 0) return 0;
    return best * 1000;
}

fn computeNextDue(kind: []const u8, every_minutes: i64, times_csv: []const u8, utc_offset_minutes: i32, now_ms: i64) i64 {
    if (std.mem.eql(u8, kind, "daily")) {
        return nextDailyDueMs(times_csv, utc_offset_minutes, now_ms);
    }
    const mins = std.math.clamp(every_minutes, 1, max_every_minutes);
    return now_ms + mins * 60_000;
}

fn validId(s: []const u8) bool {
    if (s.len == 0 or s.len > 64) return false;
    for (s) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_' or c == '-';
        if (!ok) return false;
    }
    return true;
}

fn getObjString(obj: std.json.ObjectMap, key: []const u8, def: []const u8) []const u8 {
    if (obj.get(key)) |v| {
        if (v == .string) return v.string;
    }
    return def;
}

fn getObjInt(obj: std.json.ObjectMap, key: []const u8, def: i64) i64 {
    if (obj.get(key)) |v| {
        if (v == .integer) return v.integer;
        if (v == .float) {
            const f = v.float;
            // 仅接受有限且在 2^53 安全整数范围内的浮点，避免 @intFromFloat 越界 UB。
            if (!std.math.isFinite(f) or f < -9007199254740992.0 or f > 9007199254740992.0) return def;
            return @intFromFloat(f);
        }
        if (v == .string) return std.fmt.parseInt(i64, v.string, 10) catch def;
    }
    return def;
}

fn getObjBool(obj: std.json.ObjectMap, key: []const u8, def: bool) bool {
    if (obj.get(key)) |v| {
        if (v == .bool) return v.bool;
    }
    return def;
}

pub const Scheduler = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    path: []u8 = &.{},
    jobs: std.ArrayList(Job) = .empty,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, path_opt: ?[]const u8) Scheduler {
        var s = Scheduler{ .allocator = allocator, .io = io };
        if (path_opt) |p| {
            s.path = allocator.dupe(u8, p) catch &.{};
            s.load();
        }
        return s;
    }

    pub fn deinit(self: *Scheduler) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        for (self.jobs.items) |*j| freeJobFields(self.allocator, j);
        self.jobs.deinit(self.allocator);
        if (self.path.len > 0) self.allocator.free(self.path);
        self.path = &.{};
    }

    fn buildViews(self: *const Scheduler, alloc: std.mem.Allocator) ![]api.SchedulerJob {
        const views = try alloc.alloc(api.SchedulerJob, self.jobs.items.len);
        for (self.jobs.items, 0..) |j, i| {
            views[i] = .{
                .id = j.id,
                .name = j.name,
                .task_id = j.task_id,
                .opts_json = j.opts_json,
                .enabled = j.enabled,
                .kind = j.kind,
                .every_minutes = j.every_minutes,
                .times = j.times,
                .utc_offset_minutes = j.utc_offset_minutes,
                .next_due_ms = j.next_due_ms,
                .last_run_ms = j.last_run_ms,
                .last_run_id = j.last_run_id,
                .last_error = j.last_error,
            };
        }
        return views;
    }

    fn saveLocked(self: *Scheduler) bool {
        if (self.path.len == 0) return true;
        if (std.fs.path.dirname(self.path)) |dir| {
            std.Io.Dir.cwd().createDirPath(self.io, dir) catch return false;
        }
        const views = self.buildViews(self.allocator) catch return false;
        defer self.allocator.free(views);
        const text = std.json.Stringify.valueAlloc(self.allocator, api.SchedulerState{ .running = false, .jobs = views }, .{}) catch return false;
        defer self.allocator.free(text);
        const tmp = std.fmt.allocPrint(self.allocator, "{s}.tmp", .{self.path}) catch return false;
        defer self.allocator.free(tmp);
        var f = std.Io.Dir.cwd().createFile(self.io, tmp, .{ .truncate = true }) catch return false;
        f.writeStreamingAll(self.io, text) catch {
            f.close(self.io);
            return false;
        };
        f.close(self.io);
        const cwd = std.Io.Dir.cwd();
        cwd.rename(tmp, cwd, self.path, self.io) catch return false;
        return true;
    }

    fn load(self: *Scheduler) void {
        if (self.path.len == 0) return;
        const text = std.Io.Dir.cwd().readFileAlloc(self.io, self.path, self.allocator, .limited(2 * 1024 * 1024)) catch return;
        defer self.allocator.free(text);
        var parsed = std.json.parseFromSlice(std.json.Value, self.allocator, text, .{}) catch return;
        defer parsed.deinit();
        if (parsed.value != .object) return;
        const jobs_v = parsed.value.object.get("jobs") orelse return;
        if (jobs_v != .array) return;
        for (jobs_v.array.items) |item| {
            if (item != .object) continue;
            if (self.jobs.items.len >= max_jobs) break;
            const o = item.object;
            const id = getObjString(o, "id", "");
            const task_id = getObjString(o, "task_id", "");
            if (!validId(id) or task_id.len == 0) continue;
            const kind = getObjString(o, "kind", "interval");
            var last_error: []u8 = &.{};
            const le_raw = getObjString(o, "last_error", "");
            if (le_raw.len > 0) last_error = self.allocator.dupe(u8, le_raw) catch &.{};
            const job = Job{
                .id = self.allocator.dupe(u8, id) catch continue,
                .name = self.allocator.dupe(u8, getObjString(o, "name", task_id)) catch continue,
                .task_id = self.allocator.dupe(u8, task_id) catch continue,
                .opts_json = self.allocator.dupe(u8, getObjString(o, "opts_json", "{}")) catch continue,
                .enabled = getObjBool(o, "enabled", true),
                .kind = self.allocator.dupe(u8, if (std.mem.eql(u8, kind, "daily")) "daily" else "interval") catch continue,
                .every_minutes = std.math.clamp(getObjInt(o, "every_minutes", 60), 1, max_every_minutes),
                .times = self.allocator.dupe(u8, getObjString(o, "times", "")) catch continue,
                .utc_offset_minutes = @intCast(std.math.clamp(getObjInt(o, "utc_offset_minutes", 480), -840, 840)),
                .next_due_ms = getObjInt(o, "next_due_ms", 0),
                .last_run_ms = getObjInt(o, "last_run_ms", 0),
                .last_run_id = @intCast(@max(@as(i64, 0), getObjInt(o, "last_run_id", 0))),
                .last_error = last_error,
            };
            self.jobs.append(self.allocator, job) catch {
                var tmp = job;
                freeJobFields(self.allocator, &tmp);
                continue;
            };
        }
    }

    /// GET /api/scheduler 与 MCP scheduler_list 的完整状态 JSON。
    pub fn stateJson(self: *Scheduler, alloc: std.mem.Allocator, running: bool) ![]u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const views = try self.buildViews(alloc);
        defer alloc.free(views);
        return std.json.Stringify.valueAlloc(alloc, api.SchedulerState{ .running = running, .jobs = views }, .{});
    }

    pub fn upsertJson(self: *Scheduler, body: []const u8, now_ms: i64) !void {
        var parsed = try std.json.parseFromSlice(std.json.Value, self.allocator, body, .{});
        defer parsed.deinit();
        if (parsed.value != .object) return error.InvalidSchedulerBody;
        const o = parsed.value.object;

        const task_id_in = std.mem.trim(u8, getObjString(o, "task_id", ""), " \t\r\n");
        if (task_id_in.len == 0 or task_id_in.len > 160) return error.InvalidTaskId;
        const kind_in = if (std.mem.eql(u8, getObjString(o, "kind", "interval"), "daily")) "daily" else "interval";
        const every_in = std.math.clamp(getObjInt(o, "every_minutes", 60), 1, max_every_minutes);
        const times_in = std.mem.trim(u8, getObjString(o, "times", ""), " \t\r\n");
        if (times_in.len > max_times_len) return error.InvalidDailyTimes;
        var check_slots: [64]i32 = undefined;
        if (std.mem.eql(u8, kind_in, "daily") and !validateDailyTimes(times_in, &check_slots)) {
            return error.InvalidDailyTimes;
        }
        const utc_in: i32 = @intCast(std.math.clamp(getObjInt(o, "utc_offset_minutes", 480), -840, 840));
        const enabled_in = getObjBool(o, "enabled", true);
        const name_in_raw = std.mem.trim(u8, getObjString(o, "name", ""), " \t\r\n");
        const name_in = if (name_in_raw.len > 0) name_in_raw else task_id_in;

        var opts_buf: []u8 = undefined;
        if (o.get("opts")) |ov| {
            if (ov != .object) return error.InvalidOptsJson;
            opts_buf = try std.json.Stringify.valueAlloc(self.allocator, ov, .{});
        } else {
            const raw_opts = std.mem.trim(u8, getObjString(o, "opts_json", "{}"), " \t\r\n");
            const candidate = if (raw_opts.len > 0) raw_opts else "{}";
            var check = std.json.parseFromSlice(std.json.Value, self.allocator, candidate, .{}) catch return error.InvalidOptsJson;
            defer check.deinit();
            if (check.value != .object) return error.InvalidOptsJson;
            opts_buf = try self.allocator.dupe(u8, candidate);
        }
        var opts_moved = false;
        defer if (!opts_moved) self.allocator.free(opts_buf);

        var id_buf: [96]u8 = undefined;
        const id_in_raw = std.mem.trim(u8, getObjString(o, "id", ""), " \t\r\n");
        const id_in: []const u8 = if (id_in_raw.len > 0)
            id_in_raw
        else
            std.fmt.bufPrint(&id_buf, "job-{d}", .{now_ms}) catch return error.InvalidJobId;
        if (!validId(id_in)) return error.InvalidJobId;

        const next_due = computeNextDue(kind_in, every_in, times_in, utc_in, now_ms);

        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);

        for (self.jobs.items) |*j| {
            if (!std.mem.eql(u8, j.id, id_in)) continue;
            const new_name = try self.allocator.dupe(u8, name_in);
            const new_task = try self.allocator.dupe(u8, task_id_in);
            const new_kind = try self.allocator.dupe(u8, kind_in);
            const new_times = try self.allocator.dupe(u8, times_in);
            opts_moved = true;
            self.allocator.free(j.name);
            self.allocator.free(j.task_id);
            self.allocator.free(j.opts_json);
            self.allocator.free(j.kind);
            self.allocator.free(j.times);
            if (j.last_error.len > 0) self.allocator.free(j.last_error);
            j.last_error = &.{};
            j.name = new_name;
            j.task_id = new_task;
            j.opts_json = opts_buf;
            j.kind = new_kind;
            j.times = new_times;
            j.enabled = enabled_in;
            j.every_minutes = every_in;
            j.utc_offset_minutes = utc_in;
            j.next_due_ms = next_due;
            j.retry_after_ms = 0;
            j.force_run = false;
            if (!self.saveLocked()) return error.PersistFailed;
            return;
        }
        if (self.jobs.items.len >= max_jobs) return error.TooManyJobs;
        const job = Job{
            .id = try self.allocator.dupe(u8, id_in),
            .name = try self.allocator.dupe(u8, name_in),
            .task_id = try self.allocator.dupe(u8, task_id_in),
            .opts_json = opts_buf,
            .enabled = enabled_in,
            .kind = try self.allocator.dupe(u8, kind_in),
            .every_minutes = every_in,
            .times = try self.allocator.dupe(u8, times_in),
            .utc_offset_minutes = utc_in,
            .next_due_ms = next_due,
        };
        self.jobs.append(self.allocator, job) catch |err| {
            var tmp_job = job;
            freeJobFields(self.allocator, &tmp_job);
            opts_moved = true;
            return err;
        };
        opts_moved = true;
        if (!self.saveLocked()) {
            var removed = self.jobs.orderedRemove(self.jobs.items.len - 1);
            freeJobFields(self.allocator, &removed);
            return error.PersistFailed;
        }
    }

    pub fn deleteById(self: *Scheduler, id: []const u8) !bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        for (self.jobs.items, 0..) |*j, i| {
            if (!std.mem.eql(u8, j.id, id)) continue;
            freeJobFields(self.allocator, j);
            _ = self.jobs.orderedRemove(i);
            if (!self.saveLocked()) return error.PersistFailed;
            return true;
        }
        return false;
    }

    pub fn setEnabled(self: *Scheduler, id: []const u8, enabled: bool, now_ms: i64) !bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        for (self.jobs.items) |*j| {
            if (!std.mem.eql(u8, j.id, id)) continue;
            const was_enabled = j.enabled;
            j.enabled = enabled;
            if (!enabled) j.force_run = false;
            if (enabled and (!was_enabled or j.next_due_ms <= 0 or j.next_due_ms <= now_ms)) {
                j.next_due_ms = computeNextDue(j.kind, j.every_minutes, j.times, j.utc_offset_minutes, now_ms);
            }
            j.retry_after_ms = 0;
            if (!self.saveLocked()) return error.PersistFailed;
            return true;
        }
        return false;
    }

    pub fn requestRunNow(self: *Scheduler, id: []const u8) !bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        for (self.jobs.items) |*j| {
            if (!std.mem.eql(u8, j.id, id)) continue;
            j.force_run = true;
            j.retry_after_ms = 0;
            if (!self.saveLocked()) return error.PersistFailed;
            return true;
        }
        return false;
    }

    /// 取一个到期任务（复制出任务参数供无锁启动）；等待调用方 markStarted/markFailed。
    pub fn takeDueJob(self: *Scheduler, alloc: std.mem.Allocator, now_ms: i64) !?DueJob {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        for (self.jobs.items) |*j| {
            if (!j.enabled and !j.force_run) continue;
            if (j.enabled and j.next_due_ms <= 0) {
                j.next_due_ms = computeNextDue(j.kind, j.every_minutes, j.times, j.utc_offset_minutes, now_ms);
                _ = self.saveLocked();
            }
            if (!j.force_run) {
                if (j.next_due_ms <= 0 or j.next_due_ms > now_ms) continue;
                if (j.retry_after_ms > now_ms) continue;
            }
            const due = DueJob{
                .id = try alloc.dupe(u8, j.id),
                .task_id = try alloc.dupe(u8, j.task_id),
                .opts_json = try alloc.dupe(u8, j.opts_json),
            };
            return due;
        }
        return null;
    }

    pub fn markStarted(self: *Scheduler, id: []const u8, now_ms: i64, run_id: u64) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        for (self.jobs.items) |*j| {
            if (!std.mem.eql(u8, j.id, id)) continue;
            j.last_run_ms = now_ms;
            j.last_run_id = run_id;
            if (j.last_error.len > 0) {
                self.allocator.free(j.last_error);
                j.last_error = &.{};
            }
            j.force_run = false;
            j.retry_after_ms = 0;
            j.next_due_ms = computeNextDue(j.kind, j.every_minutes, j.times, j.utc_offset_minutes, now_ms);
            _ = self.saveLocked();
            return;
        }
    }

    fn truncateUtf8Bytes(s: []const u8, max_bytes: usize) []const u8 {
        if (s.len <= max_bytes) return s;
        var end = max_bytes;
        while (end > 0 and (s[end] & 0xC0) == 0x80) end -= 1;
        return s[0..end];
    }

    pub fn markFailed(self: *Scheduler, id: []const u8, now_ms: i64, err_text: []const u8) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        for (self.jobs.items) |*j| {
            if (!std.mem.eql(u8, j.id, id)) continue;
            const clipped = truncateUtf8Bytes(err_text, 200);
            if (j.last_error.len > 0) self.allocator.free(j.last_error);
            j.last_error = &.{};
            if (clipped.len > 0) {
                j.last_error = self.allocator.dupe(u8, clipped) catch &.{};
            }
            j.retry_after_ms = now_ms + 30_000;
            _ = self.saveLocked();
            return;
        }
    }

    /// 返回距离最近一个启用/待跑任务到期的等待时间（ms）；无启用任务返回 null（可无限等待）。
    pub fn nextWaitMs(self: *Scheduler, now_ms: i64) ?u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        var best: ?i64 = null;
        for (self.jobs.items) |*j| {
            if (j.force_run) return 0;
            if (!j.enabled) continue;
            const due: i64 = if (j.next_due_ms <= 0)
                now_ms
            else if (j.retry_after_ms > j.next_due_ms)
                j.retry_after_ms
            else
                j.next_due_ms;
            if (best == null or due < best.?) best = due;
        }
        const earliest = best orelse return null;
        if (earliest <= now_ms) return 0;
        return @intCast(earliest - now_ms);
    }
};

test "nextDailyDueMs 计算下一个本地时刻" {
    // 2026-01-01 00:00:00 UTC, UTC+8 => 本地 08:00
    const now_ms: i64 = 1767225600 * 1000;
    const due = nextDailyDueMs("09:30,20:00", 480, now_ms);
    // 本地 09:30 = UTC 01:30 => +5400s
    try std.testing.expectEqual(now_ms + 5400 * 1000, due);
    const due_next = nextDailyDueMs("07:00", 480, now_ms);
    // 本地 08:00 已过 07:00 => 次日 07:00（+23h）
    try std.testing.expectEqual(now_ms + 23 * 3600 * 1000, due_next);
}

test "parseDailyTimes 忽略非法项" {
    var slots: [64]i32 = undefined;
    const n = parseDailyTimes("04:05, bad, 24:00, 12:30", &slots);
    try std.testing.expectEqual(@as(usize, 2), n);
    try std.testing.expectEqual(@as(i32, 245), slots[0]);
    try std.testing.expectEqual(@as(i32, 750), slots[1]);
}
