//! Generic in-app self-update service (check signed manifest, download with resume,
//! verify, stage, apply via external updater helper).

const std = @import("std");
const env = @import("../env.zig");
const app_paths = @import("../app_paths.zig");
const api = @import("../protocol/api.zig");
const config = @import("config.zig");
const manifest_mod = @import("manifest.zig");
const pkg = @import("package.zig");

pub const State = enum {
    idle,
    checking,
    up_to_date,
    available,
    downloading,
    ready,
    applying,
    err,
};

const Asset = struct {
    url: []u8,
    size: u64,
    sha256: [32]u8,
    is_delta: bool,
};

pub const Service = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    root_dir: []u8,
    manifest_url: []u8,
    installed: bool,
    current_version: []u8,
    current_build: u64,
    can_update: bool,

    state: State = .idle,
    error_msg: []u8 = &.{},
    available_version: []u8 = &.{},
    available_build: u64 = 0,
    notes: []u8 = &.{},
    asset: ?Asset = null,
    last_update_ok: bool = true,
    last_update_version: []u8 = &.{},
    last_update_error: []u8 = &.{},

    progress_received: std.atomic.Value(u64) = .init(0),
    progress_total: std.atomic.Value(u64) = .init(0),
    cancel_flag: std.atomic.Value(bool) = .init(false),

    pub fn init(allocator: std.mem.Allocator, io: std.Io) !*Service {
        const self = try allocator.create(Service);
        errdefer allocator.destroy(self);
        const root = try app_paths.installDirAlloc(io, allocator);
        const manifest_url = try configuredManifestUrlAlloc(allocator);
        self.* = .{
            .allocator = allocator,
            .io = io,
            .root_dir = root,
            .manifest_url = manifest_url,
            .installed = false,
            .current_version = try allocator.dupe(u8, api.server_version),
            .current_build = 0,
            .can_update = false,
        };
        self.loadInstalledInfo();
        self.loadLastStatus();
        return self;
    }

    fn setOwned(self: *Service, slot: *[]u8, value: []const u8) void {
        const dup = self.allocator.dupe(u8, value) catch return;
        if (slot.len > 0) self.allocator.free(slot.*);
        slot.* = dup;
    }

    fn loadInstalledInfo(self: *Service) void {
        const path = std.fs.path.join(self.allocator, &.{ self.root_dir, "version.json" }) catch return;
        defer self.allocator.free(path);
        const data = std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, .limited(256 * 1024)) catch return;
        defer self.allocator.free(data);
        const parsed = std.json.parseFromSlice(std.json.Value, self.allocator, data, .{}) catch return;
        defer parsed.deinit();
        if (parsed.value != .object) return;
        const obj = parsed.value.object;
        if (obj.get("version")) |v| switch (v) {
            .string => |s| {
                self.setOwned(&self.current_version, s);
                self.installed = true;
            },
            else => {},
        };
        if (obj.get("build")) |v| switch (v) {
            .integer => |n| if (n >= 0) {
                self.current_build = @intCast(n);
            },
            else => {},
        };
        if (self.installed) {
            const helper = std.fs.path.join(self.allocator, &.{ self.root_dir, "bin", "automation-updater.exe" }) catch return;
            defer self.allocator.free(helper);
            self.can_update = if (std.Io.Dir.cwd().access(self.io, helper, .{})) |_| true else |_| false;
        }
    }

    fn loadLastStatus(self: *Service) void {
        const path = std.fs.path.join(self.allocator, &.{ self.root_dir, "updates", "last_status.json" }) catch return;
        defer self.allocator.free(path);
        const data = std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, .limited(256 * 1024)) catch return;
        defer self.allocator.free(data);
        const parsed = std.json.parseFromSlice(std.json.Value, self.allocator, data, .{}) catch return;
        defer parsed.deinit();
        if (parsed.value != .object) return;
        const obj = parsed.value.object;
        if (obj.get("ok")) |v| switch (v) {
            .bool => |b| self.last_update_ok = b,
            else => {},
        };
        if (obj.get("version")) |v| switch (v) {
            .string => |s| self.setOwned(&self.last_update_version, s),
            else => {},
        };
        if (obj.get("error")) |v| switch (v) {
            .string => |s| self.setOwned(&self.last_update_error, s),
            else => {},
        };
    }

    fn setErrorLocked(self: *Service, msg: []const u8) void {
        self.state = .err;
        self.setOwned(&self.error_msg, msg);
    }

    fn setError(self: *Service, msg: []const u8) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.setErrorLocked(msg);
    }

    fn clearAssetLocked(self: *Service) void {
        if (self.asset) |a| {
            self.allocator.free(a.url);
            self.asset = null;
        }
    }

    fn fetchBytes(self: *Service, url: []const u8, limit: usize) ![]u8 {
        var client: std.http.Client = .{ .allocator = self.allocator, .io = self.io };
        defer client.deinit();
        var aw: std.Io.Writer.Allocating = .init(self.allocator);
        errdefer aw.deinit();
        const res = client.fetch(.{
            .location = .{ .url = url },
            .response_writer = &aw.writer,
        }) catch |err| {
            std.debug.print("[update] fetch {s} failed: {s}\n", .{ url, @errorName(err) });
            return error.FetchFailed;
        };
        if (res.status != .ok) {
            std.debug.print("[update] fetch {s} HTTP {s}\n", .{ url, @tagName(res.status) });
            return error.HttpStatus;
        }
        if (aw.written().len > limit) return error.ResponseTooLarge;
        return aw.toOwnedSlice();
    }

    pub fn check(self: *Service) !void {
        self.mutex.lockUncancelable(self.io);
        if (self.state == .downloading or self.state == .applying or self.state == .checking) {
            self.mutex.unlock(self.io);
            return error.Busy;
        }
        self.state = .checking;
        self.setOwned(&self.error_msg, "");
        self.mutex.unlock(self.io);

        self.performCheck() catch |err| {
            self.setError(@errorName(err));
            return err;
        };
    }

    fn performCheck(self: *Service) !void {
        var m = try fetchSignedManifest(self.allocator, self.io, self.manifest_url);
        defer m.deinit();

        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const order = manifest_mod.compareVersion(m.version, self.current_version);
        const newer_build = order == .eq and m.build > self.current_build and self.current_build > 0;
        if (order != .gt and !newer_build) {
            self.state = .up_to_date;
            self.setOwned(&self.available_version, "");
            self.clearAssetLocked();
            self.setOwned(&self.notes, "");
            return;
        }
        const is_delta = m.isDelta(self.current_version);
        const chosen = m.assetFor(self.current_version);
        const abs_url = manifest_mod.resolveAssetUrl(self.allocator, self.manifest_url, chosen.url) catch return error.OutOfMemory;
        if (!config.isAllowedFeedUrl(abs_url)) {
            self.allocator.free(abs_url);
            return error.InvalidAssetUrl;
        }
        self.clearAssetLocked();
        self.asset = .{ .url = abs_url, .size = chosen.size, .sha256 = chosen.sha256, .is_delta = is_delta };
        self.setOwned(&self.available_version, m.version);
        self.available_build = m.build;
        self.setOwned(&self.notes, m.notes);
        self.progress_received.store(0, .release);
        self.progress_total.store(chosen.size, .release);
        self.state = .available;
    }

    pub fn startDownload(self: *Service) !void {
        self.mutex.lockUncancelable(self.io);
        if (self.state == .downloading or self.state == .applying or self.state == .ready) {
            self.mutex.unlock(self.io);
            return error.Busy;
        }
        if (self.asset == null or (self.state != .available and self.state != .err)) {
            self.mutex.unlock(self.io);
            return error.NoUpdate;
        }
        self.state = .downloading;
        self.setOwned(&self.error_msg, "");
        self.cancel_flag.store(false, .release);
        self.progress_received.store(0, .release);
        self.progress_total.store(self.asset.?.size, .release);
        self.mutex.unlock(self.io);

        const th = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, downloadWorker, .{self}) catch {
            self.setError("无法启动下载线程");
            return error.ThreadSpawnFailed;
        };
        th.detach();
    }

    pub fn cancelDownload(self: *Service) void {
        self.cancel_flag.store(true, .release);
    }

    fn cachePaths(self: *Service, version: []const u8, is_delta: bool) !struct { cache_dir: []u8, final: []u8, part: []u8, stage: []u8 } {
        const cache_dir = try std.fs.path.join(self.allocator, &.{ self.root_dir, "updates", "cache" });
        const fname = try std.fmt.allocPrint(self.allocator, "{s}-{s}.nfpkg", .{ version, if (is_delta) "delta" else "full" });
        defer self.allocator.free(fname);
        const final = try std.fs.path.join(self.allocator, &.{ cache_dir, fname });
        const part = try std.fmt.allocPrint(self.allocator, "{s}.part", .{final});
        const stage = try std.fs.path.join(self.allocator, &.{ self.root_dir, "updates", "stage", version });
        return .{ .cache_dir = cache_dir, .final = final, .part = part, .stage = stage };
    }

    pub fn apply(self: *Service) !void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.state != .ready or self.asset == null) return error.NotReady;
        if (!self.can_update) return error.UpdateUnavailable;
        const version = self.available_version;
        const build = self.available_build;
        const is_delta = self.asset.?.is_delta;
        const stage = std.fs.path.join(self.allocator, &.{ self.root_dir, "updates", "stage", version }) catch return error.OutOfMemory;
        defer self.allocator.free(stage);
        std.Io.Dir.cwd().access(self.io, stage, .{}) catch return error.NotReady;
        const updates_dir = std.fs.path.join(self.allocator, &.{ self.root_dir, "updates" }) catch return error.OutOfMemory;
        defer self.allocator.free(updates_dir);
        std.Io.Dir.cwd().createDirPath(self.io, updates_dir) catch {};
        const plan_path = std.fmt.allocPrint(self.allocator, "{s}/plan-{s}.json", .{ updates_dir, version }) catch return error.OutOfMemory;
        defer self.allocator.free(plan_path);
        {
            var aw: std.Io.Writer.Allocating = .init(self.allocator);
            defer aw.deinit();
            std.json.Stringify.value(.{
                .version = version,
                .build = build,
                .install_root = self.root_dir,
                .stage_dir = stage,
                .mode = if (is_delta) "delta" else "full",
                .remove_list = &[_][]const u8{},
                .relaunch = "NEO · FGO.exe",
            }, .{}, &aw.writer) catch return error.OutOfMemory;
            const f = std.Io.Dir.cwd().createFile(self.io, plan_path, .{}) catch return error.PlanWriteFailed;
            defer f.close(self.io);
            f.writeStreamingAll(self.io, aw.written()) catch return error.PlanWriteFailed;
        }
        const helper = std.fs.path.join(self.allocator, &.{ self.root_dir, "bin", "automation-updater.exe" }) catch return error.OutOfMemory;
        defer self.allocator.free(helper);
        const child = std.process.spawn(self.io, .{
            .argv = &.{ helper, "--apply-update", plan_path, "--quiet" },
            .stdin = .ignore,
            .stdout = .ignore,
            .stderr = .ignore,
            .create_no_window = true,
        }) catch return error.UpdaterSpawnFailed;
        // Child is intentionally detached; the server exits immediately after replying.
        _ = child;
        self.state = .applying;
        const th = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, exitSoon, .{self}) catch return error.ThreadSpawnFailed;
        th.detach();
    }

    fn exitSoon(self: *Service) void {
        self.io.sleep(std.Io.Duration.fromMilliseconds(700), .awake) catch {};
        std.process.exit(0);
    }

    pub const VersionSnapshot = struct {
        installed: bool,
        version: []const u8,
        build: u64,
    };

    pub fn versionSnapshot(self: *Service) VersionSnapshot {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return .{ .installed = self.installed, .version = self.current_version, .build = self.current_build };
    }

    pub fn statusJson(self: *Service, allocator: std.mem.Allocator) ![]u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const st = api.UpdateStatus{
            .installed = self.installed,
            .can_update = self.can_update,
            .current_version = self.current_version,
            .current_build = self.current_build,
            .state = switch (self.state) {
                .idle => "idle",
                .checking => "checking",
                .up_to_date => "up_to_date",
                .available => "available",
                .downloading => "downloading",
                .ready => "ready",
                .applying => "applying",
                .err => "error",
            },
            .version = self.available_version,
            .notes = self.notes,
            .is_delta = if (self.asset) |a| a.is_delta else false,
            .progress = .{
                .received = self.progress_received.load(.acquire),
                .total = self.progress_total.load(.acquire),
            },
            .@"error" = self.error_msg,
            .last_update_ok = self.last_update_ok,
            .last_update_version = self.last_update_version,
            .last_update_error = self.last_update_error,
        };
        return std.json.Stringify.valueAlloc(allocator, st, .{});
    }
};

pub fn configuredManifestUrlAlloc(allocator: std.mem.Allocator) ![]u8 {
    if (env.getAlloc(allocator, "AUTOMATION_UPDATE_URL")) |u| {
        if (u.len > 0) return u;
        allocator.free(u);
    }
    return allocator.dupe(u8, config.default_manifest_url);
}

fn fetchUrlBytes(allocator: std.mem.Allocator, io: std.Io, url: []const u8, limit: usize) ![]u8 {
    var client: std.http.Client = .{ .allocator = allocator, .io = io };
    defer client.deinit();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    errdefer aw.deinit();
    const res = client.fetch(.{
        .location = .{ .url = url },
        .response_writer = &aw.writer,
    }) catch |err| {
        std.debug.print("[update] fetch {s} failed: {s}\n", .{ url, @errorName(err) });
        return error.FetchFailed;
    };
    if (res.status != .ok) {
        std.debug.print("[update] fetch {s} HTTP {s}\n", .{ url, @tagName(res.status) });
        return error.HttpStatus;
    }
    if (aw.written().len > limit) return error.ResponseTooLarge;
    return aw.toOwnedSlice();
}

pub fn sigUrlAlloc(allocator: std.mem.Allocator, manifest_url: []const u8) ![]u8 {
    const cut = blk: {
        const q = std.mem.indexOfScalar(u8, manifest_url, '?');
        const h = std.mem.indexOfScalar(u8, manifest_url, '#');
        if (q != null and h != null) break :blk @min(q.?, h.?);
        break :blk q orelse (h orelse manifest_url.len);
    };
    return std.fmt.allocPrint(allocator, "{s}.sig{s}", .{ manifest_url[0..cut], manifest_url[cut..] });
}

/// Downloads and Ed25519-verifies a release manifest (latest.json + .sig).
pub fn fetchSignedManifest(allocator: std.mem.Allocator, io: std.Io, manifest_url: []const u8) !manifest_mod.Manifest {
    if (!config.isAllowedFeedUrl(manifest_url)) return error.InvalidFeedUrl;
    const manifest_bytes = try fetchUrlBytes(allocator, io, manifest_url, 2 * 1024 * 1024);
    defer allocator.free(manifest_bytes);
    const sig_url = try sigUrlAlloc(allocator, manifest_url);
    defer allocator.free(sig_url);
    const sig_bytes = try fetchUrlBytes(allocator, io, sig_url, 128);
    defer allocator.free(sig_bytes);
    manifest_mod.verifySignature(manifest_bytes, sig_bytes, config.public_key_hex) catch return error.InvalidSignature;
    return manifest_mod.parse(allocator, manifest_bytes) catch return error.InvalidManifest;
}

const ProgressSink = struct {
    writer: std.Io.Writer,
    fw: *std.Io.File.Writer,
    progress_received: *std.atomic.Value(u64),
    cancel_flag: *std.atomic.Value(bool),

    fn drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        const self: *ProgressSink = @alignCast(@fieldParentPtr("writer", w));
        const buffered = w.buffered();
        if (buffered.len > 0) {
            if (self.cancel_flag.load(.acquire)) return error.WriteFailed;
            self.fw.interface.writeAll(buffered) catch return error.WriteFailed;
            w.end = 0;
        }
        var consumed: usize = 0;
        for (data, 0..) |chunk, idx| {
            const reps = if (idx == data.len - 1) splat else 1;
            var r: usize = 0;
            while (r < reps) : (r += 1) {
                if (self.cancel_flag.load(.acquire)) return error.WriteFailed;
                if (chunk.len == 0) continue;
                self.fw.interface.writeAll(chunk) catch return error.WriteFailed;
                consumed += chunk.len;
            }
        }
        self.progress_received.store(self.fw.logicalPos(), .release);
        return consumed;
    }

    const vtable: std.Io.Writer.VTable = .{ .drain = drain };
};

/// Generic Range-resumable download with cancellation and SHA-256 verification.
pub fn downloadVerifiedFile(
    allocator: std.mem.Allocator,
    io: std.Io,
    url: []const u8,
    part_path: []const u8,
    expected_size: u64,
    expected_sha: [32]u8,
    progress_received: *std.atomic.Value(u64),
    cancel_flag: *std.atomic.Value(bool),
) !void {
    if (!config.isAllowedFeedUrl(url)) return error.InvalidAssetUrl;
    var base: u64 = 0;
    if (std.Io.Dir.cwd().statFile(io, part_path, .{})) |st| {
        if (st.size > 0 and st.size < expected_size) base = st.size else if (st.size >= expected_size) {
            std.Io.Dir.cwd().deleteFile(io, part_path) catch {};
        }
    } else |_| {}

    var attempt: usize = 0;
    while (attempt < 2) : (attempt += 1) {
        const file = std.Io.Dir.cwd().createFile(io, part_path, .{ .truncate = base == 0, .read = false }) catch return error.CacheWriteFailed;
        var closed = false;
        defer if (!closed) file.close(io);
        var wbuf: [32 * 1024]u8 = undefined;
        var fw = file.writer(io, &wbuf);
        fw.pos = base;
        var sink_buf: [64 * 1024]u8 = undefined;
        var sink = ProgressSink{
            .writer = .{ .buffer = &sink_buf, .vtable = &ProgressSink.vtable },
            .fw = &fw,
            .progress_received = progress_received,
            .cancel_flag = cancel_flag,
        };
        var range_buf: [64]u8 = undefined;
        var range_hdr: [1]std.http.Header = undefined;
        var extra: []const std.http.Header = &.{};
        if (base > 0) {
            const val = std.fmt.bufPrint(&range_buf, "bytes={d}-", .{base}) catch "bytes=0-";
            range_hdr[0] = .{ .name = "Range", .value = val };
            extra = &range_hdr;
        }
        var client: std.http.Client = .{ .allocator = allocator, .io = io };
        defer client.deinit();
        const res = client.fetch(.{
            .location = .{ .url = url },
            .extra_headers = extra,
            .response_writer = &sink.writer,
        }) catch |err| {
            if (cancel_flag.load(.acquire)) return error.Canceled;
            std.debug.print("[update] download error: {s}\n", .{@errorName(err)});
            return error.DownloadFailed;
        };
        if (cancel_flag.load(.acquire)) return error.Canceled;
        sink.writer.flush() catch {
            if (cancel_flag.load(.acquire)) return error.Canceled;
            return error.CacheWriteFailed;
        };
        fw.interface.flush() catch {
            if (cancel_flag.load(.acquire)) return error.Canceled;
            return error.CacheWriteFailed;
        };
        if (cancel_flag.load(.acquire)) return error.Canceled;
        file.close(io);
        closed = true;
        if (res.status == .partial_content and base > 0) {
            // resumed ok
        } else if (res.status == .ok) {
            if (base > 0) {
                std.Io.Dir.cwd().deleteFile(io, part_path) catch {};
                base = 0;
                continue;
            }
        } else {
            return error.HttpStatus;
        }
        const st = std.Io.Dir.cwd().statFile(io, part_path, .{}) catch return error.CacheWriteFailed;
        if (st.size != expected_size) {
            std.Io.Dir.cwd().deleteFile(io, part_path) catch {};
            return error.SizeMismatch;
        }
        const digest = pkg.hashFile(io, part_path) catch return error.CacheWriteFailed;
        if (!std.mem.eql(u8, &digest, &expected_sha)) {
            std.Io.Dir.cwd().deleteFile(io, part_path) catch {};
            return error.ChecksumMismatch;
        }
        progress_received.store(expected_size, .release);
        return;
    }
    return error.DownloadFailed;
}

fn downloadToFile(svc: *Service, url: []const u8, part_path: []const u8, expected_size: u64, expected_sha: [32]u8) !void {
    return downloadVerifiedFile(
        svc.allocator,
        svc.io,
        url,
        part_path,
        expected_size,
        expected_sha,
        &svc.progress_received,
        &svc.cancel_flag,
    );
}

fn downloadWorker(svc: *Service) void {
    const alloc = svc.allocator;
    svc.mutex.lockUncancelable(svc.io);
    const asset = svc.asset orelse {
        svc.mutex.unlock(svc.io);
        svc.setError("没有可用的更新包");
        return;
    };
    const url = svc.allocator.dupe(u8, asset.url) catch {
        svc.mutex.unlock(svc.io);
        svc.setError("内存不足");
        return;
    };
    const sha = asset.sha256;
    const size = asset.size;
    const is_delta = asset.is_delta;
    const version = svc.allocator.dupe(u8, svc.available_version) catch {
        svc.mutex.unlock(svc.io);
        svc.setError("内存不足");
        return;
    };
    svc.mutex.unlock(svc.io);
    defer alloc.free(url);
    defer alloc.free(version);

    const paths = svc.cachePaths(version, is_delta) catch {
        svc.setError("路径分配失败");
        return;
    };
    defer alloc.free(paths.cache_dir);
    defer alloc.free(paths.final);
    defer alloc.free(paths.part);
    defer alloc.free(paths.stage);
    std.Io.Dir.cwd().createDirPath(svc.io, paths.cache_dir) catch {};

    downloadToFile(svc, url, paths.part, size, sha) catch |err| {
        if (err == error.Canceled) {
            svc.mutex.lockUncancelable(svc.io);
            svc.cancel_flag.store(false, .release);
            svc.setOwned(&svc.error_msg, "已取消");
            svc.state = if (svc.asset != null) .available else .idle;
            svc.mutex.unlock(svc.io);
            return;
        }
        svc.setError(@errorName(err));
        return;
    };

    std.Io.Dir.cwd().deleteFile(svc.io, paths.final) catch {};
    std.Io.Dir.cwd().rename(paths.part, std.Io.Dir.cwd(), paths.final, svc.io) catch {
        // Fallback copy if rename across devices fails.
        copyFileRaw(svc.io, alloc, paths.part, paths.final) catch {
            svc.setError("无法保存更新包");
            return;
        };
        std.Io.Dir.cwd().deleteFile(svc.io, paths.part) catch {};
    };

    // Extract to stage dir.
    std.Io.Dir.cwd().deleteTree(svc.io, paths.stage) catch {};
    var archive = pkg.open(alloc, svc.io, paths.final, .{}) catch |err| {
        svc.setError(@errorName(err));
        return;
    };
    defer archive.deinit();
    _ = pkg.extract(&archive, svc.io, paths.stage, null) catch |err| {
        svc.setError(@errorName(err));
        return;
    };
    svc.mutex.lockUncancelable(svc.io);
    svc.cancel_flag.store(false, .release);
    svc.state = .ready;
    svc.setOwned(&svc.error_msg, "");
    svc.progress_received.store(size, .release);
    svc.mutex.unlock(svc.io);
}

pub fn copyFileRaw(io: std.Io, alloc: std.mem.Allocator, src: []const u8, dst: []const u8) !void {
    _ = alloc;
    const sf = try std.Io.Dir.cwd().openFile(io, src, .{});
    defer sf.close(io);
    const df = try std.Io.Dir.cwd().createFile(io, dst, .{});
    defer df.close(io);
    var buf: [64 * 1024]u8 = undefined;
    var fr = sf.reader(io, &buf);
    while (true) {
        const n = fr.interface.readSliceShort(buf[0..]) catch return error.ReadFailed;
        if (n == 0) break;
        try df.writeStreamingAll(io, buf[0..n]);
    }
}
