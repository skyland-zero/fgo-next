//! games/fgo/tools/build_asset_packs.zig — 纯展示图离线二进制打包工具（AGPAK01 v2）。
//!
//! 产出两个去重后的索引包（支持按需读盘 + 双层热更新 + 增量重建）：
//!   1. `catalog_images.bin`（基础展示包）：
//!      - `servant_card/<id>`   ：games/fgo/cards/*.jpg -> WebP 360x509 (q=card_q, m=6)
//!      - `equip/<id>`          ：equiplist.tsv 首阶段礼装 -> JPEG 150x68 (q=template_q，4:4:4 when q>90，展示 + CE 模板)
//!      - `equip_list/<stem>`   ：EquipFaces/list/*.png -> 原样 PNG（8-bit 调色板无损保留 tRNS，供 task_scan 特征与全图复核）
//!      - `face/<stem>`         ：servant_face_cn/*.png 全部头像模板 -> JPEG 128x128 (q=template_q，4:4:4 when q>90，展示 + 运行期 SQDIFF；`servant/<id>` API 自动回查)
//!      - `mystic_code/<stem>`  ：mystic_codes_cn/*.png -> 原样 PNG（保留透明无损）
//!      - `map_atlas/<stem>`    ：map/atlas/*.png -> JPEG (q=template_q，4:4:4 when q>90，章节地图相机定位)
//!   2. `servant_cards_extra.bin`（全灵基差分扩展包，去掉已含在 catalog_images.bin 的 f_<id>0）：
//!      - `card/<stem>`         ：servant_card_cn/*.jpg（排除已有默认卡面）-> WebP 360x509 (q=card_q, m=6)
//!
//! 运行期模板统一为 JPEG/PNG（stb_image 可解码）；展示图可按需用 WebP。
//!
//! 用法：
//!   automation-build-asset-packs.exe [--templates DIR] [--cards DIR] [--out DIR]
//!                                    [--ffmpeg EXE] [--jobs N] [--card-q 65] [--template-q 92] [--full]

const std = @import("std");
const neo_fgo_game = @import("neo_fgo_game");

const ap = neo_fgo_game.core.asset_pack;
const fp = neo_fgo_game.core.feature_pack;
const tables = neo_fgo_game.core.tables;
const formations = neo_fgo_game.core.formations;

const max_file_bytes: usize = 16 * 1024 * 1024;

const WriteCb = *const fn (?*anyopaque, ?*anyopaque, c_int) callconv(.c) void;
extern "c" fn stbi_load_from_memory(
    buffer: [*]const u8,
    len: c_int,
    x: *c_int,
    y: *c_int,
    channels_in_file: *c_int,
    desired_channels: c_int,
) ?[*]u8;
extern "c" fn stbi_image_free(retval_from_stbi_load: ?*anyopaque) void;
extern "c" fn stbi_write_jpg_to_func(
    cb: WriteCb,
    ctx: ?*anyopaque,
    w: c_int,
    h: c_int,
    comp: c_int,
    data: [*]const u8,
    quality: c_int,
) c_int;

const JpegSink = struct {
    alloc: std.mem.Allocator,
    buf: std.ArrayList(u8) = .empty,
    failed: bool = false,

    fn deinit(self: *JpegSink) void {
        self.buf.deinit(self.alloc);
    }

    fn cb(ctx: ?*anyopaque, data: ?*anyopaque, size: c_int) callconv(.c) void {
        const self: *JpegSink = @ptrCast(@alignCast(ctx orelse return));
        if (size <= 0) return;
        const p: [*]const u8 = @ptrCast(data orelse return);
        self.buf.appendSlice(self.alloc, p[0..@intCast(size)]) catch {
            self.failed = true;
        };
    }
};

var jpeg_lock: std.atomic.Value(u8) = .init(0);

fn encodeJpegStb(alloc: std.mem.Allocator, io: std.Io, src_path: []const u8, quality: u8) ![]u8 {
    const raw = try std.Io.Dir.cwd().readFileAlloc(io, src_path, alloc, .limited(max_file_bytes));
    defer alloc.free(raw);
    if (raw.len == 0 or raw.len > std.math.maxInt(c_int)) return error.DecodeFailed;
    var w: c_int = 0;
    var h: c_int = 0;
    var ch: c_int = 0;
    // 锁内调用 stb，避免第三方 JPEG 编码器的潜在静态状态并发问题。
    while (jpeg_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
    defer jpeg_lock.store(0, .release);
    const ptr = stbi_load_from_memory(raw.ptr, @intCast(raw.len), &w, &h, &ch, 3) orelse return error.DecodeFailed;
    defer stbi_image_free(ptr);
    if (w <= 0 or h <= 0) return error.DecodeFailed;
    var sink = JpegSink{ .alloc = alloc };
    errdefer sink.deinit();
    const q: c_int = @intCast(std.math.clamp(quality, 1, 100));
    if (stbi_write_jpg_to_func(JpegSink.cb, &sink, w, h, 3, ptr, q) == 0 or sink.failed or sink.buf.items.len == 0)
        return error.EncodeFailed;
    return sink.buf.toOwnedSlice(alloc);
}

const AssetItem = struct {
    key: []u8,
    src_path: []u8,
    mime: ap.MimeId,
    quality: u8, // 0 = 原样拷贝不走 ffmpeg
    size: u64,
    mtime_ns: i96,
};

const CacheMeta = struct {
    size: u64,
    mtime_ns: i96,
    quality: u8,
    mime: u8,
};

const CacheStore = struct {
    alloc: std.mem.Allocator,
    entries: std.StringHashMap(CacheMeta),

    fn init(alloc: std.mem.Allocator) CacheStore {
        return .{ .alloc = alloc, .entries = .init(alloc) };
    }

    fn deinit(self: *CacheStore) void {
        var it = self.entries.iterator();
        while (it.next()) |e| self.alloc.free(e.key_ptr.*);
        self.entries.deinit();
    }

    fn loadFile(self: *CacheStore, io: std.Io, path: []const u8) void {
        const data = std.Io.Dir.cwd().readFileAlloc(io, path, self.alloc, .limited(32 * 1024 * 1024)) catch return;
        defer self.alloc.free(data);
        var lines = std.mem.splitScalar(u8, data, '\n');
        while (lines.next()) |raw_line| {
            const line = std.mem.trimEnd(u8, raw_line, "\r");
            if (line.len == 0) continue;
            var parts = std.mem.splitScalar(u8, line, '\t');
            const pack_file = parts.next() orelse continue;
            const key = parts.next() orelse continue;
            const size_s = parts.next() orelse continue;
            const mtime_s = parts.next() orelse continue;
            const q_s = parts.next() orelse continue;
            const mime_s = parts.next() orelse continue;
            const size = std.fmt.parseInt(u64, size_s, 10) catch continue;
            const mtime_ns = std.fmt.parseInt(i96, mtime_s, 10) catch continue;
            const q = std.fmt.parseInt(u8, q_s, 10) catch continue;
            const mime = std.fmt.parseInt(u8, mime_s, 10) catch continue;
            const map_key = std.fmt.allocPrint(self.alloc, "{s}\t{s}", .{ pack_file, key }) catch continue;
            if (self.entries.fetchPut(map_key, .{ .size = size, .mtime_ns = mtime_ns, .quality = q, .mime = mime }) catch {
                self.alloc.free(map_key);
                continue;
            }) |old| {
                self.alloc.free(old.key);
            }
        }
    }

    fn get(self: *const CacheStore, pack_file: []const u8, key: []const u8) ?CacheMeta {
        var buf: [256]u8 = undefined;
        if (std.fmt.bufPrint(&buf, "{s}\t{s}", .{ pack_file, key })) |map_key| {
            return self.entries.get(map_key);
        } else |_| {
            const map_key = std.fmt.allocPrint(self.alloc, "{s}\t{s}", .{ pack_file, key }) catch return null;
            defer self.alloc.free(map_key);
            return self.entries.get(map_key);
        }
    }
};

const PackStats = struct {
    id: ap.PackId,
    count: usize,
    source_bytes: u64,
    bin_bytes: u64,
    payload_hash: u64,
    skipped: bool,
    encoded: usize,
    reused: usize,
    dedup_skipped: usize,
    failed: usize,
};

fn freeItems(alloc: std.mem.Allocator, items: []AssetItem) void {
    for (items) |it| {
        alloc.free(it.key);
        alloc.free(it.src_path);
    }
    alloc.free(items);
}

fn sortAndDedup(alloc: std.mem.Allocator, list: *std.ArrayList(AssetItem)) void {
    std.mem.sort(AssetItem, list.items, {}, struct {
        fn less(_: void, a: AssetItem, b: AssetItem) bool {
            return std.mem.order(u8, a.key, b.key) == .lt;
        }
    }.less);
    var out: usize = 0;
    for (list.items) |item| {
        if (out > 0 and std.mem.eql(u8, list.items[out - 1].key, item.key)) {
            alloc.free(item.key);
            alloc.free(item.src_path);
            continue;
        }
        list.items[out] = item;
        out += 1;
    }
    list.items.len = out;
}

fn appendDirScan(
    alloc: std.mem.Allocator,
    io: std.Io,
    list: *std.ArrayList(AssetItem),
    dir_path: []const u8,
    key_prefix: []const u8,
    want_ext: []const u8,
    mime: ap.MimeId,
    quality: u8,
) !void {
    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.name.len == 0) continue;
        if (!std.mem.endsWith(u8, entry.name, want_ext)) continue;
        const st = dir.statFile(io, entry.name, .{}) catch continue;
        if (st.kind == .directory) continue;
        const stem = fp.normalizeStem(entry.name);
        if (stem.len == 0) continue;
        const key = try std.fmt.allocPrint(alloc, "{s}{s}", .{ key_prefix, stem });
        errdefer alloc.free(key);
        const src_path = try std.fs.path.join(alloc, &.{ dir_path, entry.name });
        errdefer alloc.free(src_path);
        try list.append(alloc, .{
            .key = key,
            .src_path = src_path,
            .mime = mime,
            .quality = quality,
            .size = st.size,
            .mtime_ns = st.mtime.toNanoseconds(),
        });
    }
}

fn collectCatalogItems(
    alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    cards_dir: []const u8,
    card_q: u8,
    template_q: u8,
) ![]AssetItem {
    var list: std.ArrayList(AssetItem) = .empty;
    errdefer {
        for (list.items) |it| {
            alloc.free(it.key);
            alloc.free(it.src_path);
        }
        list.deinit(alloc);
    }

    try appendDirScan(alloc, io, &list, cards_dir, "servant_card/", ".jpg", .webp, card_q);

    // 全部灵基/灵衣头像模板（助战定向 face 匹配等运行期 SQDIFF 使用，也供 `/api/fgo/catalog/image?kind=servant` 回查；
    // 替代源目录 servant_face_cn 与重复的 `servant/<id>` WebP）。
    // stb 不支持 WebP 解码，运行期模板统一存 JPEG q=template_q（默认 92 保持 4:4:4）。
    const sface_dir = try std.fs.path.join(alloc, &.{ templates_dir, "servant_face_cn" });
    defer alloc.free(sface_dir);
    try appendDirScan(alloc, io, &list, sface_dir, "face/", ".png", .jpeg, template_q);

    const eface_dir = try std.fs.path.join(alloc, &.{ templates_dir, "equipfaces_cn" });
    defer alloc.free(eface_dir);
    for (tables.getEquipList()) |row| {
        const stem = formations.firstImageStem(row.images_raw);
        if (stem.len == 0) continue;
        const fname = std.fmt.allocPrint(alloc, "{s}.png", .{stem}) catch continue;
        defer alloc.free(fname);
        const src_path = std.fs.path.join(alloc, &.{ eface_dir, fname }) catch continue;
        const st = std.Io.Dir.cwd().statFile(io, src_path, .{}) catch {
            alloc.free(src_path);
            continue;
        };
        const key = std.fmt.allocPrint(alloc, "equip/{s}", .{row.id}) catch {
            alloc.free(src_path);
            continue;
        };
        try list.append(alloc, .{
            .key = key,
            .src_path = src_path,
            .mime = .jpeg,
            .quality = template_q,
            .size = st.size,
            .mtime_ns = st.mtime.toNanoseconds(),
        });
    }

    // 礼装选择列表原图（8-bit 调色板 PNG 147x56，原样无损保留 tRNS；比 JPEG q92 更小且零误差，替代散装 templates/EquipFaces/list）。
    const equip_list_dir = try std.fs.path.join(alloc, &.{ templates_dir, "EquipFaces", "list" });
    defer alloc.free(equip_list_dir);
    try appendDirScan(alloc, io, &list, equip_list_dir, "equip_list/", ".png", .png, 0);

    const mc_dir = try std.fs.path.join(alloc, &.{ templates_dir, "mystic_codes_cn" });
    defer alloc.free(mc_dir);
    try appendDirScan(alloc, io, &list, mc_dir, "mystic_code/", ".png", .png, 0);

    // 章节地图底图（纯 RGB 673x418，无透明通道；替代源目录 templates/map/atlas）。
    const atlas_dir = try std.fs.path.join(alloc, &.{ templates_dir, "map", "atlas" });
    defer alloc.free(atlas_dir);
    try appendDirScan(alloc, io, &list, atlas_dir, "map_atlas/", ".png", .jpeg, template_q);

    sortAndDedup(alloc, &list);
    return list.toOwnedSlice(alloc);
}

fn collectExtraCardsItems(
    alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    cards_dir: []const u8,
    card_q: u8,
) !struct { items: []AssetItem, dedup_skipped: usize } {
    var base_ids = std.StringHashMap(void).init(alloc);
    defer {
        var it = base_ids.iterator();
        while (it.next()) |e| alloc.free(e.key_ptr.*);
        base_ids.deinit();
    }
    if (std.Io.Dir.cwd().openDir(io, cards_dir, .{ .iterate = true })) |d0| {
        var d = d0;
        defer d.close(io);
        var it = d.iterate();
        while (try it.next(io)) |entry| {
            if (!std.mem.endsWith(u8, entry.name, ".jpg")) continue;
            const id_copy = try alloc.dupe(u8, fp.normalizeStem(entry.name));
            try base_ids.put(id_copy, {});
        }
    } else |_| {}

    var list: std.ArrayList(AssetItem) = .empty;
    errdefer {
        for (list.items) |it| {
            alloc.free(it.key);
            alloc.free(it.src_path);
        }
        list.deinit(alloc);
    }

    const dir_path = try std.fs.path.join(alloc, &.{ templates_dir, "servant_card_cn" });
    defer alloc.free(dir_path);
    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true });
    defer dir.close(io);
    var dedup_skipped: usize = 0;
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (!std.mem.endsWith(u8, entry.name, ".jpg")) continue;
        const st = dir.statFile(io, entry.name, .{}) catch continue;
        if (st.kind == .directory) continue;
        const stem = fp.normalizeStem(entry.name);
        if (std.mem.startsWith(u8, stem, "f_") and std.mem.endsWith(u8, stem, "0") and stem.len > 3) {
            const base_id = stem[2 .. stem.len - 1];
            if (base_ids.contains(base_id)) {
                dedup_skipped += 1;
                continue;
            }
        }
        const key = try std.fmt.allocPrint(alloc, "card/{s}", .{stem});
        errdefer alloc.free(key);
        const src_path = try std.fs.path.join(alloc, &.{ dir_path, entry.name });
        errdefer alloc.free(src_path);
        try list.append(alloc, .{
            .key = key,
            .src_path = src_path,
            .mime = .webp,
            .quality = card_q,
            .size = st.size,
            .mtime_ns = st.mtime.toNanoseconds(),
        });
    }

    sortAndDedup(alloc, &list);
    return .{ .items = try list.toOwnedSlice(alloc), .dedup_skipped = dedup_skipped };
}

fn collectEquipCardsItems(
    alloc: std.mem.Allocator,
    io: std.Io,
    equip_cards_dir: []const u8,
    rarity: u8,
) ![]AssetItem {
    var r_buf: [8]u8 = undefined;
    const r_str = try std.fmt.bufPrint(&r_buf, "{d}", .{rarity});
    const dir_path = try std.fs.path.join(alloc, &.{ equip_cards_dir, r_str });
    defer alloc.free(dir_path);

    var list: std.ArrayList(AssetItem) = .empty;
    errdefer {
        for (list.items) |it| {
            alloc.free(it.key);
            alloc.free(it.src_path);
        }
        list.deinit(alloc);
    }

    try appendDirScan(alloc, io, &list, dir_path, "equip_card/", ".webp", .webp, 0);

    const meta_path = try std.fs.path.join(alloc, &.{ dir_path, "__meta__.json" });
    if (std.Io.Dir.cwd().statFile(io, meta_path, .{})) |st| {
        if (st.kind != .directory) {
            const key = try alloc.dupe(u8, "__meta__");
            errdefer alloc.free(key);
            try list.append(alloc, .{
                .key = key,
                .src_path = meta_path,
                .mime = .json,
                .quality = 0,
                .size = st.size,
                .mtime_ns = st.mtime.toNanoseconds(),
            });
        } else {
            alloc.free(meta_path);
        }
    } else |_| {
        alloc.free(meta_path);
    }

    sortAndDedup(alloc, &list);
    return list.toOwnedSlice(alloc);
}

fn writeFileAtomic(alloc: std.mem.Allocator, io: std.Io, path: []const u8, bytes: []const u8) !void {
    const tmp = try std.fmt.allocPrint(alloc, "{s}.tmp", .{path});
    defer alloc.free(tmp);
    const cwd = std.Io.Dir.cwd();
    var file = try cwd.createFile(io, tmp, .{});
    errdefer file.close(io);
    try file.writeStreamingAll(io, bytes);
    file.close(io);
    try cwd.rename(tmp, cwd, path, io);
}

fn encodeWebp(
    alloc: std.mem.Allocator,
    io: std.Io,
    ffmpeg_exe: []const u8,
    src_path: []const u8,
    quality: u8,
) ![]u8 {
    var q_buf: [8]u8 = undefined;
    const q_str = try std.fmt.bufPrint(&q_buf, "{d}", .{quality});
    const res = try std.process.run(alloc, io, .{
        .argv = &.{
            ffmpeg_exe,
            "-loglevel",
            "error",
            "-y",
            "-i",
            src_path,
            "-c:v",
            "libwebp",
            "-compression_level",
            "6",
            "-q:v",
            q_str,
            "-f",
            "webp",
            "pipe:1",
        },
        .timeout = .{ .duration = .{ .raw = .fromSeconds(45), .clock = .awake } },
        .stdout_limit = .limited(8 * 1024 * 1024),
        .stderr_limit = .limited(64 * 1024),
    });
    defer alloc.free(res.stderr);
    switch (res.term) {
        .exited => |code| if (code != 0 or res.stdout.len == 0) {
            alloc.free(res.stdout);
            return error.FfmpegFailed;
        },
        else => {
            alloc.free(res.stdout);
            return error.FfmpegFailed;
        },
    }
    return res.stdout;
}

const WorkResult = struct {
    bytes: ?[]u8 = null,
    mime: ap.MimeId = .webp,
    reused: bool = false,
    failed: bool = false,
};

const WorkerCtx = struct {
    io: std.Io,
    ffmpeg_exe: []const u8,
    items: []const AssetItem,
    results: []WorkResult,
    next_idx: std.atomic.Value(usize),
};

fn workerMain(ctx: *WorkerCtx) void {
    const alloc = std.heap.smp_allocator;
    while (true) {
        const idx = ctx.next_idx.fetchAdd(1, .monotonic);
        if (idx >= ctx.items.len) break;
        if (ctx.results[idx].reused) continue;
        const item = ctx.items[idx];
        if (item.quality == 0) {
            const raw = std.Io.Dir.cwd().readFileAlloc(ctx.io, item.src_path, alloc, .limited(max_file_bytes)) catch {
                ctx.results[idx].failed = true;
                continue;
            };
            ctx.results[idx] = .{ .bytes = raw, .mime = item.mime, .reused = false, .failed = false };
            continue;
        }
        const encoded = switch (item.mime) {
            .jpeg => encodeJpegStb(alloc, ctx.io, item.src_path, item.quality) catch {
                ctx.results[idx].failed = true;
                continue;
            },
            else => encodeWebp(alloc, ctx.io, ctx.ffmpeg_exe, item.src_path, item.quality) catch {
                ctx.results[idx].failed = true;
                continue;
            },
        };
        ctx.results[idx] = .{ .bytes = encoded, .mime = item.mime, .reused = false, .failed = false };
    }
}

fn canReuseWhole(
    items: []const AssetItem,
    existing: *const ap.LoadedIndex,
    cache: *const CacheStore,
    pack_file: []const u8,
) bool {
    if (existing.entries.len != items.len) return false;
    for (items, 0..) |it, i| {
        const e = existing.entries[i];
        if (!std.mem.eql(u8, e.key, it.key) or e.mime != it.mime) return false;
        const cm = cache.get(pack_file, it.key) orelse return false;
        if (cm.size != it.size or cm.mtime_ns != it.mtime_ns or cm.quality != it.quality or cm.mime != @intFromEnum(it.mime)) return false;
    }
    return true;
}

fn appendCacheLines(alloc: std.mem.Allocator, out: *std.ArrayList(u8), pack_file: []const u8, items: []const AssetItem) !void {
    var buf: [512]u8 = undefined;
    for (items) |it| {
        const line = std.fmt.bufPrint(&buf, "{s}\t{s}\t{d}\t{d}\t{d}\t{d}\n", .{ pack_file, it.key, it.size, it.mtime_ns, it.quality, @intFromEnum(it.mime) }) catch
            try std.fmt.allocPrint(alloc, "{s}\t{s}\t{d}\t{d}\t{d}\t{d}\n", .{ pack_file, it.key, it.size, it.mtime_ns, it.quality, @intFromEnum(it.mime) });
        defer if (line.ptr != @as([*]const u8, &buf)) alloc.free(line);
        try out.appendSlice(alloc, line);
    }
}

fn buildPack(
    alloc: std.mem.Allocator,
    io: std.Io,
    out_dir: []const u8,
    id: ap.PackId,
    items: []const AssetItem,
    dedup_skipped: usize,
    ffmpeg_exe: []const u8,
    jobs: usize,
    cache: *const CacheStore,
    force_full: bool,
    cache_out: *std.ArrayList(u8),
) !PackStats {
    const pack_file = ap.packFilename(id);
    const out_path = try std.fs.path.join(alloc, &.{ out_dir, pack_file });
    defer alloc.free(out_path);

    var src_bytes: u64 = 0;
    for (items) |it| src_bytes += it.size;

    var existing: ?ap.LoadedIndex = if (force_full) null else (ap.LoadedIndex.openFile(alloc, io, out_path, false) catch null);
    defer if (existing) |*ep| ep.deinit(alloc);

    if (!force_full) {
        if (existing) |*ep| {
            if (canReuseWhole(items, ep, cache, pack_file)) {
                try appendCacheLines(alloc, cache_out, pack_file, items);
                return .{
                    .id = id,
                    .count = ep.entries.len,
                    .source_bytes = src_bytes,
                    .bin_bytes = ep.file_size,
                    .payload_hash = ep.payload_hash,
                    .skipped = true,
                    .encoded = 0,
                    .reused = ep.entries.len,
                    .dedup_skipped = dedup_skipped,
                    .failed = 0,
                };
            }
        }
    }

    const results = try alloc.alloc(WorkResult, items.len);
    defer {
        for (results) |r| {
            if (r.bytes) |b| alloc.free(b);
        }
        alloc.free(results);
    }
    @memset(results, .{});

    var need_encode: usize = 0;
    var reused: usize = 0;
    if (!force_full and existing != null) {
        const ep = &existing.?;
        for (items, 0..) |it, i| {
            if (cache.get(pack_file, it.key)) |cm| {
                if (cm.size == it.size and cm.mtime_ns == it.mtime_ns and cm.quality == it.quality and cm.mime == @intFromEnum(it.mime)) {
                    if (ep.findIndex(it.key)) |ei| {
                        if (ep.entries[ei].mime == it.mime) {
                            if (ep.readEntryOwned(alloc, io, ei)) |b| {
                                results[i] = .{ .bytes = b, .mime = ep.entries[ei].mime, .reused = true, .failed = false };
                                reused += 1;
                                continue;
                            } else |_| {}
                        }
                    }
                }
            }
            need_encode += 1;
        }
    } else {
        need_encode = items.len;
    }

    if (need_encode > 0) {
        const n_threads = @min(jobs, need_encode);
        var wctx = WorkerCtx{
            .io = io,
            .ffmpeg_exe = ffmpeg_exe,
            .items = items,
            .results = results,
            .next_idx = .init(0),
        };
        if (n_threads <= 1) {
            workerMain(&wctx);
        } else {
            const threads = try alloc.alloc(std.Thread, n_threads);
            defer alloc.free(threads);
            var spawned: usize = 0;
            for (0..n_threads) |ti| {
                threads[ti] = try std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, workerMain, .{&wctx});
                spawned += 1;
            }
            for (threads[0..spawned]) |t| t.join();
        }
    }

    var index_len: usize = 0;
    var data_len: usize = 0;
    var count: usize = 0;
    var encoded: usize = 0;
    var failed: usize = 0;
    for (items, results) |it, r| {
        if (r.failed or r.bytes == null) {
            failed += 1;
            continue;
        }
        const b = r.bytes.?;
        index_len += 2 + it.key.len + 10;
        data_len += b.len;
        count += 1;
        if (!r.reused) encoded += 1;
    }
    if (failed > 0) {
        std.debug.print("[pack] ERROR: {s} had {d} failed item(s); keeping existing pack untouched\n", .{ pack_file, failed });
        return error.AssetEncodeFailed;
    }

    const total = ap.header_size + index_len + data_len;
    const out_buf = try alloc.alloc(u8, total);
    defer alloc.free(out_buf);

    var idx_pos: usize = ap.header_size;
    var data_rel: usize = 0;
    const data_base = ap.header_size + index_len;
    for (items, results) |it, r| {
        if (r.failed or r.bytes == null) continue;
        const b = r.bytes.?;
        std.mem.writeInt(u16, out_buf[idx_pos..][0..2], @intCast(it.key.len), .little);
        idx_pos += 2;
        @memcpy(out_buf[idx_pos .. idx_pos + it.key.len], it.key);
        idx_pos += it.key.len;
        out_buf[idx_pos] = @intFromEnum(r.mime);
        out_buf[idx_pos + 1] = 0;
        idx_pos += 2;
        std.mem.writeInt(u32, out_buf[idx_pos..][0..4], @intCast(data_rel), .little);
        idx_pos += 4;
        std.mem.writeInt(u32, out_buf[idx_pos..][0..4], @intCast(b.len), .little);
        idx_pos += 4;
        @memcpy(out_buf[data_base + data_rel .. data_base + data_rel + b.len], b);
        data_rel += b.len;
    }
    const idx_hash = ap.hashIndex32(out_buf[ap.header_size .. ap.header_size + index_len]);
    const pay_hash = ap.hashPayload(out_buf[ap.header_size..]);
    var hdr: [ap.header_size]u8 = undefined;
    ap.writeHeader(&hdr, @intCast(count), idx_hash, @intCast(index_len), pay_hash);
    @memcpy(out_buf[0..ap.header_size], &hdr);

    try writeFileAtomic(alloc, io, out_path, out_buf);
    for (items, results) |it, r| {
        if (r.failed or r.bytes == null) continue;
        const one = [1]AssetItem{it};
        try appendCacheLines(alloc, cache_out, pack_file, &one);
    }

    return .{
        .id = id,
        .count = count,
        .source_bytes = src_bytes,
        .bin_bytes = total,
        .payload_hash = pay_hash,
        .skipped = false,
        .encoded = encoded,
        .reused = reused,
        .dedup_skipped = dedup_skipped,
        .failed = failed,
    };
}

fn writeManifest(alloc: std.mem.Allocator, io: std.Io, path: []const u8, stats: []const PackStats, card_q: u8, template_q: u8) !void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);
    const now = std.Io.Timestamp.now(io, .real).toSeconds();
    const head = try std.fmt.allocPrint(
        alloc,
        "{{\n  \"format\": \"AGPAK01\",\n  \"formatVersion\": 2,\n  \"generatedAt\": {d},\n  \"compressionLevel\": 6,\n  \"cardQuality\": {d},\n  \"templateQuality\": {d},\n  \"packs\": [\n",
        .{ now, card_q, template_q },
    );
    defer alloc.free(head);
    try out.appendSlice(alloc, head);
    for (stats, 0..) |s, i| {
        const comma: []const u8 = if (i + 1 < stats.len) "," else "";
        const entry = try std.fmt.allocPrint(
            alloc,
            "    {{\n      \"id\": \"{s}\",\n      \"file\": \"{s}\",\n      \"count\": {d},\n      \"dedupSkipped\": {d},\n      \"sourceBytes\": {d},\n      \"binBytes\": {d},\n      \"payloadHash\": \"0x{x:0>16}\"\n    }}{s}\n",
            .{ @tagName(s.id), ap.packFilename(s.id), s.count, s.dedup_skipped, s.source_bytes, s.bin_bytes, s.payload_hash, comma },
        );
        defer alloc.free(entry);
        try out.appendSlice(alloc, entry);
    }
    try out.appendSlice(alloc, "  ]\n}\n");
    try writeFileAtomic(alloc, io, path, out.items);
}

pub fn main(init: std.process.Init) !void {
    const alloc = std.heap.smp_allocator;
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    var templates_dir: []const u8 = "games/fgo/templates";
    var cards_dir: []const u8 = "games/fgo/cards";
    var out_dir: []const u8 = "games/fgo/features";
    var ffmpeg_exe: []const u8 = "ffmpeg";
    var jobs: usize = 8;
    var card_q: u8 = 65;
    var template_q: u8 = 92;
    var force_full = false;
    var build_equip_cards = false;
    var equip_cards_dir: []const u8 = "games/fgo/templates/equip_card_cn";

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--full")) {
            force_full = true;
        } else if (std.mem.eql(u8, a, "--equip-cards")) {
            build_equip_cards = true;
        } else if (std.mem.eql(u8, a, "--equip-cards-only")) {
            build_equip_cards = true;
            // 仅生成可选礼装卡面扩展包，不碰基础包。
            const t0_only = std.Io.Timestamp.now(io, .awake).toNanoseconds();
            try std.Io.Dir.cwd().createDirPath(io, out_dir);
            if (i + 1 < args.len and !std.mem.startsWith(u8, args[i + 1], "--")) {
                i += 1;
                equip_cards_dir = args[i];
            }
            const cache_path_only = try std.fs.path.join(alloc, &.{ out_dir, ".equip_cards_cache.tsv" });
            defer alloc.free(cache_path_only);
            var cache_only = CacheStore.init(alloc);
            defer cache_only.deinit();
            if (!force_full) cache_only.loadFile(io, cache_path_only);
            var cache_out_only: std.ArrayList(u8) = .empty;
            defer cache_out_only.deinit(alloc);
            const rarities = [_]struct { r: u8, id: ap.PackId }{
                .{ .r = 5, .id = .equip_cards_5 },
                .{ .r = 4, .id = .equip_cards_4 },
                .{ .r = 3, .id = .equip_cards_3 },
            };
            var ce_stats: [3]PackStats = undefined;
            for (rarities, 0..) |spec, si| {
                const items = try collectEquipCardsItems(alloc, io, equip_cards_dir, spec.r);
                defer freeItems(alloc, items);
                ce_stats[si] = try buildPack(alloc, io, out_dir, spec.id, items, 0, ffmpeg_exe, jobs, &cache_only, force_full, &cache_out_only);
            }
            try writeFileAtomic(alloc, io, cache_path_only, cache_out_only.items);
            const ce_manifest_path = try std.fs.path.join(alloc, &.{ out_dir, "equip_cards_manifest.json" });
            defer alloc.free(ce_manifest_path);
            try writeManifest(alloc, io, ce_manifest_path, &ce_stats, card_q, template_q);
            const t1_only = std.Io.Timestamp.now(io, .awake).toNanoseconds();
            std.debug.print("\n=== build-asset-packs equip-cards ({s}) ===\n", .{if (force_full) "full" else "incremental"});
            for (ce_stats) |s| {
                const src_mb = @as(f64, @floatFromInt(s.source_bytes)) / (1024.0 * 1024.0);
                const bin_mb = @as(f64, @floatFromInt(s.bin_bytes)) / (1024.0 * 1024.0);
                const state: []const u8 = if (s.skipped) "skip" else "built";
                std.debug.print("  [{s:5}] {s:24} count={d:4} src={d:6.2}MB -> bin={d:5.2}MB fail={d}\n", .{ state, ap.packFilename(s.id), s.count, src_mb, bin_mb, s.failed });
            }
            std.debug.print("Done in {d:.1}ms\n", .{@as(f64, @floatFromInt(t1_only - t0_only)) / 1_000_000.0});
            return;
        } else if (std.mem.eql(u8, a, "--equip-cards-dir") and i + 1 < args.len) {
            i += 1;
            equip_cards_dir = args[i];
            build_equip_cards = true;
        } else if (std.mem.eql(u8, a, "--templates") and i + 1 < args.len) {
            i += 1;
            templates_dir = args[i];
        } else if (std.mem.eql(u8, a, "--cards") and i + 1 < args.len) {
            i += 1;
            cards_dir = args[i];
        } else if (std.mem.eql(u8, a, "--out") and i + 1 < args.len) {
            i += 1;
            out_dir = args[i];
        } else if (std.mem.eql(u8, a, "--ffmpeg") and i + 1 < args.len) {
            i += 1;
            ffmpeg_exe = args[i];
        } else if (std.mem.eql(u8, a, "--jobs") and i + 1 < args.len) {
            i += 1;
            jobs = std.math.clamp(try std.fmt.parseInt(usize, args[i], 10), 1, 16);
        } else if (std.mem.eql(u8, a, "--card-q") and i + 1 < args.len) {
            i += 1;
            card_q = std.math.clamp(try std.fmt.parseInt(u8, args[i], 10), 1, 100);
        } else if (std.mem.eql(u8, a, "--face-q") and i + 1 < args.len) {
            i += 1; // deprecated: servant/<id> now reuses face/<stem>
        } else if (std.mem.eql(u8, a, "--template-q") and i + 1 < args.len) {
            i += 1;
            template_q = std.math.clamp(try std.fmt.parseInt(u8, args[i], 10), 1, 100);
        } else if (std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "-h")) {
            std.debug.print("Usage: automation-build-asset-packs [--templates DIR] [--cards DIR] [--out DIR] [--ffmpeg EXE] [--jobs N] [--card-q 65] [--template-q 92] [--full]\n", .{});
            return;
        } else {
            std.debug.print("Unknown arg: {s}\n", .{a});
            return error.InvalidArgument;
        }
    }

    const t0 = std.Io.Timestamp.now(io, .awake).toNanoseconds();
    try std.Io.Dir.cwd().createDirPath(io, out_dir);

    const cache_path = try std.fs.path.join(alloc, &.{ out_dir, ".asset_cache.tsv" });
    defer alloc.free(cache_path);
    const manifest_path = try std.fs.path.join(alloc, &.{ out_dir, "assets_manifest.json" });
    defer alloc.free(manifest_path);

    var cache = CacheStore.init(alloc);
    defer cache.deinit();
    if (!force_full) cache.loadFile(io, cache_path);

    var cache_out: std.ArrayList(u8) = .empty;
    defer cache_out.deinit(alloc);

    const catalog_items = try collectCatalogItems(alloc, io, templates_dir, cards_dir, card_q, template_q);
    defer freeItems(alloc, catalog_items);
    const extra_cards = try collectExtraCardsItems(alloc, io, templates_dir, cards_dir, card_q);
    defer freeItems(alloc, extra_cards.items);

    var stats: [2]PackStats = undefined;
    stats[0] = try buildPack(alloc, io, out_dir, .catalog_images, catalog_items, 0, ffmpeg_exe, jobs, &cache, force_full, &cache_out);
    stats[1] = try buildPack(alloc, io, out_dir, .servant_cards_extra, extra_cards.items, extra_cards.dedup_skipped, ffmpeg_exe, jobs, &cache, force_full, &cache_out);

    try writeFileAtomic(alloc, io, cache_path, cache_out.items);
    try writeManifest(alloc, io, manifest_path, &stats, card_q, template_q);

    if (build_equip_cards) {
        const ce_cache_path = try std.fs.path.join(alloc, &.{ out_dir, ".equip_cards_cache.tsv" });
        defer alloc.free(ce_cache_path);
        var ce_cache = CacheStore.init(alloc);
        defer ce_cache.deinit();
        if (!force_full) ce_cache.loadFile(io, ce_cache_path);
        var ce_cache_out: std.ArrayList(u8) = .empty;
        defer ce_cache_out.deinit(alloc);
        const rarities = [_]struct { r: u8, id: ap.PackId }{
            .{ .r = 5, .id = .equip_cards_5 },
            .{ .r = 4, .id = .equip_cards_4 },
            .{ .r = 3, .id = .equip_cards_3 },
        };
        var ce_stats: [3]PackStats = undefined;
        for (rarities, 0..) |spec, si| {
            const items = try collectEquipCardsItems(alloc, io, equip_cards_dir, spec.r);
            defer freeItems(alloc, items);
            ce_stats[si] = try buildPack(alloc, io, out_dir, spec.id, items, 0, ffmpeg_exe, jobs, &ce_cache, force_full, &ce_cache_out);
        }
        try writeFileAtomic(alloc, io, ce_cache_path, ce_cache_out.items);
        const ce_manifest_path = try std.fs.path.join(alloc, &.{ out_dir, "equip_cards_manifest.json" });
        defer alloc.free(ce_manifest_path);
        try writeManifest(alloc, io, ce_manifest_path, &ce_stats, card_q, template_q);
        for (ce_stats) |s| {
            const src_mb = @as(f64, @floatFromInt(s.source_bytes)) / (1024.0 * 1024.0);
            const bin_mb = @as(f64, @floatFromInt(s.bin_bytes)) / (1024.0 * 1024.0);
            const state: []const u8 = if (s.skipped) "skip" else "built";
            std.debug.print("  [{s:5}] {s:24} count={d:4} src={d:6.2}MB -> bin={d:5.2}MB fail={d}\n", .{ state, ap.packFilename(s.id), s.count, src_mb, bin_mb, s.failed });
        }
    }

    const t1 = std.Io.Timestamp.now(io, .awake).toNanoseconds();
    const elapsed_ms = @as(f64, @floatFromInt(t1 - t0)) / 1_000_000.0;

    std.debug.print("\n=== build-asset-packs v2 ({s}, jobs={d}, m=6, card_q={d}, template_q={d}) ===\n", .{
        if (force_full) "full" else "incremental", jobs, card_q, template_q,
    });
    var total_failed: usize = 0;
    for (stats) |s| {
        total_failed += s.failed;
        const src_mb = @as(f64, @floatFromInt(s.source_bytes)) / (1024.0 * 1024.0);
        const bin_mb = @as(f64, @floatFromInt(s.bin_bytes)) / (1024.0 * 1024.0);
        const ratio = if (s.bin_bytes > 0) src_mb / bin_mb else 0;
        const state: []const u8 = if (s.skipped) "skip" else "built";
        std.debug.print(
            "  [{s:5}] {s:24} count={d:4} dedup={d:3} src={d:6.2}MB -> bin={d:5.2}MB ({d:.2}x) enc={d} reuse={d} fail={d}\n",
            .{ state, ap.packFilename(s.id), s.count, s.dedup_skipped, src_mb, bin_mb, ratio, s.encoded, s.reused, s.failed },
        );
    }
    std.debug.print("Done in {d:.1}ms\n", .{elapsed_ms});
    if (total_failed > 0) return error.AssetEncodeFailed;
}
