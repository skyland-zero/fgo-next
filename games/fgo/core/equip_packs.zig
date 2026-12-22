//! FGO 礼装卡面可选扩展包管理（5★ / 4★ / 3★ 独立拆包，不含 1★ / 2★）。
//!
//! 复用 framework 的签名清单拉取与断点续传/SHA-256 校验下载器；
//! 下载完成原子落盘到 `<安装目录>\features\equip_cards_<r>.bin`（热更优先层），
//! 立即调用 `asset_pack.invalidateAll` 热生效，无需重启后端；更新/卸载默认保留。

const std = @import("std");
const fgo = @import("neo_fgo");
const api = fgo.api;
const app_paths = fgo.app_paths;
const updater_cfg = fgo.updater.config;
const updater_manifest = fgo.updater.manifest;
const updater_svc = fgo.updater_service;
const asset_pack = @import("asset_pack.zig");

pub const PackSpec = struct {
    rarity: u8,
    id: asset_pack.PackId,
    key_id: []const u8,
    file: []const u8,
    label: []const u8,
    default_selected: bool,
};

pub const specs = [_]PackSpec{
    .{
        .rarity = 5,
        .id = .equip_cards_5,
        .key_id = "equip_cards_5",
        .file = "equip_cards_5.bin",
        .label = "5 星礼装",
        .default_selected = true,
    },
    .{
        .rarity = 4,
        .id = .equip_cards_4,
        .key_id = "equip_cards_4",
        .file = "equip_cards_4.bin",
        .label = "4 星礼装",
        .default_selected = true,
    },
    .{
        .rarity = 3,
        .id = .equip_cards_3,
        .key_id = "equip_cards_3",
        .file = "equip_cards_3.bin",
        .label = "3 星礼装",
        .default_selected = false,
    },
};

pub fn specIndexByRarity(rarity: u8) ?usize {
    for (specs, 0..) |s, i| {
        if (s.rarity == rarity) return i;
    }
    return null;
}

pub fn lookupEquipCard(
    alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    id: []const u8,
    rarity_hint: u8,
) ?asset_pack.OwnedAsset {
    var key_buf: [128]u8 = undefined;
    const key = std.fmt.bufPrint(&key_buf, "equip_card/{s}", .{id}) catch return null;
    if (specIndexByRarity(rarity_hint)) |idx| {
        if (asset_pack.lookupOwned(alloc, io, templates_dir, specs[idx].id, key)) |a| return a;
    }
    for (specs) |s| {
        if (s.rarity == rarity_hint) continue;
        if (asset_pack.lookupOwned(alloc, io, templates_dir, s.id, key)) |a| return a;
    }
    return null;
}

pub fn hasEquipCard(io: std.Io, templates_dir: []const u8, id: []const u8, rarity_hint: u8) bool {
    var key_buf: [128]u8 = undefined;
    const key = std.fmt.bufPrint(&key_buf, "equip_card/{s}", .{id}) catch return false;
    if (specIndexByRarity(rarity_hint)) |idx| {
        if (asset_pack.hasKey(io, templates_dir, specs[idx].id, key)) return true;
    }
    for (specs) |s| {
        if (s.rarity == rarity_hint) continue;
        if (asset_pack.hasKey(io, templates_dir, s.id, key)) return true;
    }
    return false;
}

pub fn loadPackMetaOwned(
    alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    id: asset_pack.PackId,
) ?[]u8 {
    const asset = asset_pack.lookupOwned(alloc, io, templates_dir, id, "__meta__") orelse return null;
    return asset.bytes;
}

const State = enum {
    idle,
    checking,
    downloading,
    done,
    err,
};

const RemotePack = struct {
    url: []u8,
    size: u64,
    sha256: [32]u8,
    count: u64,
};

var g_mu: std.Io.Mutex = .init;
var g_state: State = .idle;
var g_error: []u8 = &.{};
var g_manifest_checked: bool = false;
var g_manifest_version: []u8 = &.{};
var g_remote: [specs.len]?RemotePack = @splat(null);

var g_active_rarity: u8 = 0;
var g_queue: [specs.len]u8 = @splat(0);
var g_queue_len: usize = 0;
var g_queue_idx: usize = 0;
var g_file_received: std.atomic.Value(u64) = .init(0);
var g_file_total: std.atomic.Value(u64) = .init(0);
var g_done_bytes: std.atomic.Value(u64) = .init(0);
var g_total_bytes: std.atomic.Value(u64) = .init(0);
var g_cancel_flag: std.atomic.Value(bool) = .init(false);

fn setOwned(slot: *[]u8, value: []const u8) void {
    const alloc = std.heap.smp_allocator;
    const dup = alloc.dupe(u8, value) catch return;
    if (slot.len > 0) alloc.free(slot.*);
    slot.* = dup;
}

fn clearRemoteLocked() void {
    const alloc = std.heap.smp_allocator;
    for (&g_remote) |*rp| {
        if (rp.*) |p| {
            alloc.free(p.url);
            rp.* = null;
        }
    }
}

fn setError(io: std.Io, msg: []const u8) void {
    g_mu.lockUncancelable(io);
    defer g_mu.unlock(io);
    g_state = .err;
    g_active_rarity = 0;
    setOwned(&g_error, msg);
}

fn formatManifestErr(err: anyerror) []const u8 {
    return switch (err) {
        error.InvalidFeedUrl => "更新源地址无效",
        error.FetchFailed => "无法连接发布清单服务器",
        error.HttpStatus => "发布清单下载失败（HTTP 错误）",
        error.InvalidSignature => "发布清单签名校验失败",
        error.InvalidManifest => "发布清单格式无效",
        error.InvalidAssetUrl => "扩展包下载地址无效",
        else => "检查扩展包清单失败",
    };
}

fn formatDownloadErr(err: anyerror) []const u8 {
    return switch (err) {
        error.InvalidAssetUrl => "扩展包下载地址无效",
        error.CacheWriteFailed => "无法写入下载缓存",
        error.DownloadFailed => "下载连接中断，可重试续传",
        error.HttpStatus => "扩展包下载失败（HTTP 错误）",
        error.SizeMismatch => "文件大小校验不匹配",
        error.ChecksumMismatch => "SHA-256 校验失败，已清理损坏缓存",
        error.Canceled => "已取消下载",
        else => "下载扩展包失败",
    };
}

pub fn checkManifest(io: std.Io) !void {
    const alloc = std.heap.smp_allocator;
    g_mu.lockUncancelable(io);
    if (g_state == .downloading or g_state == .checking) {
        g_mu.unlock(io);
        return error.Busy;
    }
    g_state = .checking;
    setOwned(&g_error, "");
    g_mu.unlock(io);

    const manifest_url = updater_svc.configuredManifestUrlAlloc(alloc) catch |err| {
        setError(io, formatManifestErr(err));
        return err;
    };
    defer alloc.free(manifest_url);

    var m = updater_svc.fetchSignedManifest(alloc, io, manifest_url) catch |err| {
        setError(io, formatManifestErr(err));
        return err;
    };
    defer m.deinit();

    var next_remote: [specs.len]?RemotePack = @splat(null);
    errdefer {
        for (&next_remote) |*rp| {
            if (rp.*) |p| alloc.free(p.url);
        }
    }
    var found_any = false;
    for (specs, 0..) |s, i| {
        const entry = m.findAssetPack(s.key_id) orelse continue;
        const abs_url = updater_manifest.resolveAssetUrl(alloc, manifest_url, entry.url) catch continue;
        if (!updater_cfg.isAllowedFeedUrl(abs_url)) {
            alloc.free(abs_url);
            continue;
        }
        next_remote[i] = .{
            .url = abs_url,
            .size = entry.size,
            .sha256 = entry.sha256,
            .count = entry.count,
        };
        found_any = true;
    }

    g_mu.lockUncancelable(io);
    defer g_mu.unlock(io);
    clearRemoteLocked();
    g_remote = next_remote;
    g_manifest_checked = true;
    setOwned(&g_manifest_version, m.version);
    g_state = .idle;
    if (!found_any) {
        setOwned(&g_error, "当前发布清单尚未提供礼装卡面扩展包");
    } else {
        setOwned(&g_error, "");
    }
}

pub fn cancelDownload(io: std.Io) void {
    g_cancel_flag.store(true, .release);
    _ = io;
}

const WorkerCtx = struct {
    io: std.Io,
};

fn downloadWorker(ctx: WorkerCtx) void {
    const alloc = std.heap.smp_allocator;
    const io = ctx.io;

    const data_dir = app_paths.dataDirAlloc(io, alloc) catch {
        setError(io, "无法定位安装数据目录");
        return;
    };
    defer alloc.free(data_dir);

    const feat_dir = std.fs.path.join(alloc, &.{ data_dir, "features" }) catch {
        setError(io, "路径分配失败");
        return;
    };
    defer alloc.free(feat_dir);
    const cache_dir = std.fs.path.join(alloc, &.{ data_dir, "updates", "packs" }) catch {
        setError(io, "路径分配失败");
        return;
    };
    defer alloc.free(cache_dir);

    const cwd = std.Io.Dir.cwd();
    cwd.createDirPath(io, feat_dir) catch {
        setError(io, "无法创建 features 目录");
        return;
    };
    cwd.createDirPath(io, cache_dir) catch {
        setError(io, "无法创建下载缓存目录");
        return;
    };

    var done_bytes: u64 = 0;
    while (true) {
        g_mu.lockUncancelable(io);
        if (g_queue_idx >= g_queue_len) {
            g_active_rarity = 0;
            g_state = .done;
            setOwned(&g_error, "");
            g_mu.unlock(io);
            return;
        }
        const rarity = g_queue[g_queue_idx];
        const sidx = specIndexByRarity(rarity) orelse {
            g_queue_idx += 1;
            g_mu.unlock(io);
            continue;
        };
        const rp = g_remote[sidx] orelse {
            g_mu.unlock(io);
            setError(io, "清单缺少所选星级的扩展包");
            return;
        };
        const url = alloc.dupe(u8, rp.url) catch {
            g_mu.unlock(io);
            setError(io, "内存不足");
            return;
        };
        const size = rp.size;
        const sha = rp.sha256;
        const fname = specs[sidx].file;
        g_active_rarity = rarity;
        g_file_received.store(0, .release);
        g_file_total.store(size, .release);
        g_mu.unlock(io);
        defer alloc.free(url);

        const part_path = std.fs.path.join(alloc, &.{ cache_dir, fname }) catch {
            setError(io, "路径分配失败");
            return;
        };
        defer alloc.free(part_path);
        const part_file = std.fmt.allocPrint(alloc, "{s}.part", .{part_path}) catch {
            setError(io, "路径分配失败");
            return;
        };
        defer alloc.free(part_file);
        const dst_path = std.fs.path.join(alloc, &.{ feat_dir, fname }) catch {
            setError(io, "路径分配失败");
            return;
        };
        defer alloc.free(dst_path);

        updater_svc.downloadVerifiedFile(
            alloc,
            io,
            url,
            part_file,
            size,
            sha,
            &g_file_received,
            &g_cancel_flag,
        ) catch |err| {
            if (err == error.Canceled) {
                g_mu.lockUncancelable(io);
                g_cancel_flag.store(false, .release);
                g_active_rarity = 0;
                g_state = .idle;
                setOwned(&g_error, "已取消下载");
                g_mu.unlock(io);
                return;
            }
            setError(io, formatDownloadErr(err));
            return;
        };

        const tmp_in_feat = std.fmt.allocPrint(alloc, "{s}.tmp", .{dst_path}) catch {
            setError(io, "路径分配失败");
            return;
        };
        defer alloc.free(tmp_in_feat);
        cwd.deleteFile(io, tmp_in_feat) catch {};
        cwd.rename(part_file, cwd, tmp_in_feat, io) catch {
            updater_svc.copyFileRaw(io, alloc, part_file, tmp_in_feat) catch {
                setError(io, "无法写入扩展包文件");
                return;
            };
            cwd.deleteFile(io, part_file) catch {};
        };
        cwd.rename(tmp_in_feat, cwd, dst_path, io) catch {
            cwd.deleteFile(io, dst_path) catch {};
            cwd.rename(tmp_in_feat, cwd, dst_path, io) catch {
                setError(io, "无法替换扩展包文件");
                return;
            };
        };

        asset_pack.invalidateAll(io);
        done_bytes += size;
        g_done_bytes.store(done_bytes, .release);
        g_mu.lockUncancelable(io);
        g_queue_idx += 1;
        g_mu.unlock(io);
    }
}

pub fn startDownload(io: std.Io, rarities_in: []const u8) !void {
    if (rarities_in.len == 0) return error.InvalidSelection;
    var want = [_]bool{ false, false, false };
    var valid_any = false;
    for (rarities_in) |r| {
        if (specIndexByRarity(r)) |idx| {
            want[idx] = true;
            valid_any = true;
        }
    }
    if (!valid_any) return error.InvalidSelection;

    g_mu.lockUncancelable(io);
    if (g_state == .downloading or g_state == .checking) {
        g_mu.unlock(io);
        return error.Busy;
    }
    var need_check = !g_manifest_checked;
    if (!need_check) {
        for (want, 0..) |w, i| {
            if (w and g_remote[i] == null) {
                need_check = true;
                break;
            }
        }
    }
    g_mu.unlock(io);

    if (need_check) {
        try checkManifest(io);
    }

    g_mu.lockUncancelable(io);
    if (g_state == .downloading or g_state == .checking) {
        g_mu.unlock(io);
        return error.Busy;
    }
    var q_len: usize = 0;
    var total_bytes: u64 = 0;
    for (specs, 0..) |s, i| {
        if (!want[i]) continue;
        const rp = g_remote[i] orelse {
            g_mu.unlock(io);
            setError(io, "当前发布清单未提供所选星级的礼装卡面扩展包");
            return error.PackUnavailable;
        };
        g_queue[q_len] = s.rarity;
        q_len += 1;
        total_bytes += rp.size;
    }
    if (q_len == 0) {
        g_mu.unlock(io);
        return error.InvalidSelection;
    }
    g_queue_len = q_len;
    g_queue_idx = 0;
    g_active_rarity = g_queue[0];
    g_file_received.store(0, .release);
    g_file_total.store(0, .release);
    g_done_bytes.store(0, .release);
    g_total_bytes.store(total_bytes, .release);
    g_cancel_flag.store(false, .release);
    g_state = .downloading;
    setOwned(&g_error, "");
    g_mu.unlock(io);

    const th = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, downloadWorker, .{WorkerCtx{ .io = io }}) catch {
        setError(io, "无法启动下载线程");
        return error.ThreadSpawnFailed;
    };
    th.detach();
}

pub fn statusJson(allocator: std.mem.Allocator, io: std.Io, templates_dir: []const u8) ![]u8 {
    g_mu.lockUncancelable(io);
    const cur_state = g_state;
    const state_str: []const u8 = switch (cur_state) {
        .idle => "idle",
        .checking => "checking",
        .downloading => "downloading",
        .done => "done",
        .err => "error",
    };
    const err_copy = try allocator.dupe(u8, g_error);
    defer allocator.free(err_copy);
    const ver_copy = try allocator.dupe(u8, g_manifest_version);
    defer allocator.free(ver_copy);
    const checked = g_manifest_checked;
    const active_r = g_active_rarity;
    const completed = g_queue_idx;
    const count = g_queue_len;
    const file_recv = g_file_received.load(.acquire);
    const file_tot = g_file_total.load(.acquire);
    const done_b = g_done_bytes.load(.acquire);
    const total_b = g_total_bytes.load(.acquire);
    var rem_avail: [specs.len]bool = @splat(false);
    var rem_size: [specs.len]u64 = @splat(0);
    var rem_count: [specs.len]u64 = @splat(0);
    for (g_remote, 0..) |rp, i| {
        if (rp) |p| {
            rem_avail[i] = true;
            rem_size[i] = p.size;
            rem_count[i] = p.count;
        }
    }
    g_mu.unlock(io);

    const cur_recv = if (cur_state == .downloading) @min(total_b, done_b + file_recv) else if (cur_state == .done) total_b else 0;

    var aw = try std.Io.Writer.Allocating.initCapacity(allocator, 1024);
    errdefer aw.deinit();
    const w = &aw.writer;
    try w.print("{{\"state\":\"{s}\",\"error\":\"", .{state_str});
    try api.writeJsonStringContent(w, err_copy);
    try w.print("\",\"manifest_checked\":{s},\"manifest_version\":\"", .{if (checked) "true" else "false"});
    try api.writeJsonStringContent(w, ver_copy);
    try w.print(
        "\",\"active_rarity\":{d},\"progress\":{{\"file_received\":{d},\"file_total\":{d},\"received\":{d},\"total\":{d},\"completed\":{d},\"count\":{d}}},\"packs\":[",
        .{ active_r, file_recv, file_tot, cur_recv, total_b, completed, count },
    );
    for (specs, 0..) |s, i| {
        if (i > 0) try w.writeByte(',');
        const info = asset_pack.packInfo(io, templates_dir, s.id);
        const installed = info != null;
        const source: []const u8 = if (info) |pi|
            (if (pi.source_is_override) "override" else "builtin")
        else
            "none";
        const local_size: u64 = if (info) |pi| pi.file_size else 0;
        const local_count: usize = if (info) |pi|
            (if (pi.has_meta and pi.entry_count > 0) pi.entry_count - 1 else pi.entry_count)
        else
            0;
        try w.print(
            "{{\"id\":\"{s}\",\"rarity\":{d},\"label\":\"{s}\",\"file\":\"{s}\",\"default_selected\":{s},\"installed\":{s},\"source\":\"{s}\",\"local_size\":{d},\"local_count\":{d},\"remote_available\":{s},\"remote_size\":{d},\"remote_count\":{d}}}",
            .{
                s.key_id,
                s.rarity,
                s.label,
                s.file,
                if (s.default_selected) "true" else "false",
                if (installed) "true" else "false",
                source,
                local_size,
                local_count,
                if (rem_avail[i]) "true" else "false",
                rem_size[i],
                rem_count[i],
            },
        );
    }
    try w.writeAll("]}\n");
    return aw.toOwnedSlice();
}
