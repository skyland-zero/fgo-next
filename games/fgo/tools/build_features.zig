//! games/fgo/tools/build_features.zig — 混合最优特征库打包工具。
//!
//! 产出（复用运行时同一套 `servant_face.fillNormalizedRgbFeatureRect` 与几何常量）：
//!   1. `equipfaces_list_48x20.bin`     (AGFEAT01 v1, i8_scaled, 48x20x3)
//!   2. `equipfaces_cn_48x20.bin`       (AGFEAT01 v1, i8_scaled, 48x20x3)
//!   3. `narrow_figures_48x20.bin`      (AGFEAT01 v1, i8_scaled, 48x20x3)
//!   4. `servant_face_coarse.bin`       (AGFEAT01 v1, i8_scaled, 16x12x3，零解码粗筛)
//!   5. `servant_eye_strip_68x28.bin`   (AGPAK01  v2, 68x28 4:4:4 JPEG q=98，替代 r0+r1+r2 三份重复包)
//!   6. `servant_scan_fine.bin`         (AGFEAT01 v1, i8_scaled, 48x38x3；1953 x {r0,r1})
//!   7. `servant_scan_coarse.bin`       (AGFEAT01 v1, i8_scaled, 12x12 灰度；1953 x {r0,r1})
//!
//! 生成：运行 `automation-build-features.exe`（增量）或加 `--full` 全量重建，
//! 源模板目录仅用于离线打包，安装包不携带被特征包覆盖的 PNG 源目录。
//!
//! 6/7 精确复现 `task_scan.initDb` 运行期几何：OpenCV INTER_CUBIC 118x118 缩放 -> 静态裁剪 ->
//! OpenCV 缩放 48x38 RGB / 12x12 灰度 -> 去均值 L2 归一化（构建工具通过 OpenCV shim DLL 执行）。
//!
//! 实测精度（7,817 张源图全量，含 3,906 条扫描细特征与 3,906 条扫描粗特征）：
//!   - 三个 48x20 包与 coarse：max cosine err <= 0.00031（误差超 0.002 自动切 f16）；
//!   - servant_eye_strip_68x28.bin (q=98)：1,953 张全量 r0/r1/r2/coarse 均 0 张超 0.002；
//!   - servant_scan_fine/coarse.bin：max cosine err <= 0.00019（i8_scaled，0 张超 0.002）。
//!
//! 用法：
//!   automation-build-features.exe [--templates games/fgo/templates] [--out games/fgo/features] [--full]

const std = @import("std");
const neo_fgo = @import("neo_fgo");
const neo_fgo_game = @import("neo_fgo_game");

const ap = neo_fgo_game.core.asset_pack;
const fp = neo_fgo_game.core.feature_pack;
const sf = neo_fgo_game.core.servant_face;
const se = neo_fgo_game.core.servant_engine;
const ef = neo_fgo_game.core.equip_face;
const vision = neo_fgo.vision;
const opencv_shim = neo_fgo.opencv_shim;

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

const Sink = struct {
    alloc: std.mem.Allocator,
    buf: std.ArrayList(u8) = .empty,
    failed: bool = false,

    fn deinit(self: *Sink) void {
        self.buf.deinit(self.alloc);
    }

    fn cb(ctx: ?*anyopaque, data: ?*anyopaque, size: c_int) callconv(.c) void {
        const self: *Sink = @ptrCast(@alignCast(ctx orelse return));
        if (size <= 0) return;
        const p: [*]const u8 = @ptrCast(data orelse return);
        self.buf.appendSlice(self.alloc, p[0..@intCast(size)]) catch {
            self.failed = true;
        };
    }
};

const max_cosine_err_i8: f64 = 0.002;
const eye_strip_jpeg_q: c_int = 98;
const max_png_bytes: usize = 32 * 1024 * 1024;

const SourceFile = struct {
    stem: []u8,
    file_name: []u8,
    full_path: []u8,
    is_png: bool,
    size: u64,
    mtime_ns: i96,
};

const CacheMeta = struct {
    size: u64,
    mtime_ns: i96,
};

const PackStats = struct {
    file: []const u8,
    format: []const u8,
    source_dir: []const u8,
    dtype: []const u8,
    dim: usize,
    count: usize,
    source_bytes: u64,
    bin_bytes: u64,
    payload_hash: u64,
    max_cosine_err: f64,
    skipped: bool,
    decoded_count: usize,
    reused_count: usize,
};

const LoadedExistingFeat = struct {
    pack: ?fp.LoadedPack = null,

    fn load(alloc: std.mem.Allocator, io: std.Io, path: []const u8, expected_dim: usize) LoadedExistingFeat {
        const raw = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(256 * 1024 * 1024)) catch return .{};
        const p = fp.LoadedPack.parseOwned(alloc, raw, false) catch {
            alloc.free(raw);
            return .{};
        };
        if (p.dim != expected_dim) {
            var mut_p = p;
            mut_p.deinit(alloc);
            return .{};
        }
        return .{ .pack = p };
    }

    fn deinit(self: *LoadedExistingFeat, alloc: std.mem.Allocator) void {
        if (self.pack) |*p| p.deinit(alloc);
        self.pack = null;
    }
};

const CacheStore = struct {
    alloc: std.mem.Allocator,
    entries: std.StringHashMap(CacheMeta),
    errs: std.StringHashMap(f64),
    quals: std.StringHashMap(i32),

    fn init(alloc: std.mem.Allocator) CacheStore {
        return .{
            .alloc = alloc,
            .entries = .init(alloc),
            .errs = .init(alloc),
            .quals = .init(alloc),
        };
    }

    fn deinit(self: *CacheStore) void {
        var it = self.entries.iterator();
        while (it.next()) |e| self.alloc.free(e.key_ptr.*);
        self.entries.deinit();
        var eit = self.errs.iterator();
        while (eit.next()) |e| self.alloc.free(e.key_ptr.*);
        self.errs.deinit();
        var qit = self.quals.iterator();
        while (qit.next()) |e| self.alloc.free(e.key_ptr.*);
        self.quals.deinit();
    }

    fn loadFile(self: *CacheStore, io: std.Io, path: []const u8) void {
        const data = std.Io.Dir.cwd().readFileAlloc(io, path, self.alloc, .limited(32 * 1024 * 1024)) catch return;
        defer self.alloc.free(data);
        var lines = std.mem.splitScalar(u8, data, '\n');
        while (lines.next()) |raw_line| {
            const line = std.mem.trimEnd(u8, raw_line, "\r");
            if (line.len == 0) continue;
            var parts = std.mem.splitScalar(u8, line, '\t');
            const first = parts.next() orelse continue;
            if (std.mem.eql(u8, first, "#err")) {
                const pack_file = parts.next() orelse continue;
                const err_str = parts.next() orelse continue;
                const val = std.fmt.parseFloat(f64, err_str) catch continue;
                const key = self.alloc.dupe(u8, pack_file) catch continue;
                if (self.errs.fetchPut(key, val) catch {
                    self.alloc.free(key);
                    continue;
                }) |old| self.alloc.free(old.key);
                continue;
            }
            if (std.mem.eql(u8, first, "#q")) {
                const pack_file = parts.next() orelse continue;
                const q_str = parts.next() orelse continue;
                const qval = std.fmt.parseInt(i32, q_str, 10) catch continue;
                const key = self.alloc.dupe(u8, pack_file) catch continue;
                if (self.quals.fetchPut(key, qval) catch {
                    self.alloc.free(key);
                    continue;
                }) |old| self.alloc.free(old.key);
                continue;
            }
            const stem = parts.next() orelse continue;
            const size_str = parts.next() orelse continue;
            const mtime_str = parts.next() orelse continue;
            const size = std.fmt.parseInt(u64, size_str, 10) catch continue;
            const mtime_ns = std.fmt.parseInt(i96, mtime_str, 10) catch continue;
            const key = std.fmt.allocPrint(self.alloc, "{s}\t{s}", .{ first, stem }) catch continue;
            if (self.entries.fetchPut(key, .{ .size = size, .mtime_ns = mtime_ns }) catch {
                self.alloc.free(key);
                continue;
            }) |old| {
                self.alloc.free(old.key);
            }
        }
    }

    fn getEntry(self: *const CacheStore, pack_file: []const u8, stem: []const u8) ?CacheMeta {
        var buf: [256]u8 = undefined;
        if (std.fmt.bufPrint(&buf, "{s}\t{s}", .{ pack_file, stem })) |key| {
            return self.entries.get(key);
        } else |_| {
            const key = std.fmt.allocPrint(self.alloc, "{s}\t{s}", .{ pack_file, stem }) catch return null;
            defer self.alloc.free(key);
            return self.entries.get(key);
        }
    }

    fn getErr(self: *const CacheStore, pack_file: []const u8) f64 {
        return self.errs.get(pack_file) orelse 0;
    }

    fn getQuality(self: *const CacheStore, pack_file: []const u8) ?i32 {
        return self.quals.get(pack_file);
    }
};

fn isSupportedImage(name: []const u8) ?bool {
    if (std.mem.endsWith(u8, name, ".png")) return true;
    if (std.mem.endsWith(u8, name, ".jpg")) return false;
    return null;
}

fn freeSources(alloc: std.mem.Allocator, list: []SourceFile) void {
    for (list) |f| {
        alloc.free(f.stem);
        alloc.free(f.file_name);
        alloc.free(f.full_path);
    }
    alloc.free(list);
}

fn scanSources(alloc: std.mem.Allocator, io: std.Io, dir_path: []const u8) ![]SourceFile {
    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true });
    defer dir.close(io);

    var raw: std.ArrayList(SourceFile) = .empty;
    errdefer {
        for (raw.items) |f| {
            alloc.free(f.stem);
            alloc.free(f.file_name);
            alloc.free(f.full_path);
        }
        raw.deinit(alloc);
    }

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.name.len == 0) continue;
        const is_png = isSupportedImage(entry.name) orelse continue;
        const st = dir.statFile(io, entry.name, .{}) catch continue;
        if (st.kind == .directory) continue;
        const stem_src = fp.normalizeStem(entry.name);
        if (stem_src.len == 0 or stem_src.len > std.math.maxInt(u16)) continue;
        const full_path = try std.fs.path.join(alloc, &.{ dir_path, entry.name });
        errdefer alloc.free(full_path);
        const file_name = try alloc.dupe(u8, entry.name);
        errdefer alloc.free(file_name);
        const stem = try alloc.dupe(u8, stem_src);
        errdefer alloc.free(stem);
        try raw.append(alloc, .{
            .stem = stem,
            .file_name = file_name,
            .full_path = full_path,
            .is_png = is_png,
            .size = st.size,
            .mtime_ns = st.mtime.toNanoseconds(),
        });
    }

    std.mem.sort(SourceFile, raw.items, {}, struct {
        fn less(_: void, a: SourceFile, b: SourceFile) bool {
            const ord = std.mem.order(u8, a.stem, b.stem);
            if (ord != .eq) return ord == .lt;
            return a.is_png and !b.is_png;
        }
    }.less);

    var dedup: usize = 0;
    for (raw.items) |item| {
        if (dedup > 0 and std.mem.eql(u8, raw.items[dedup - 1].stem, item.stem)) {
            alloc.free(item.stem);
            alloc.free(item.file_name);
            alloc.free(item.full_path);
            continue;
        }
        raw.items[dedup] = item;
        dedup += 1;
    }
    raw.items.len = dedup;
    return raw.toOwnedSlice(alloc);
}

fn sumSourceBytes(files: []const SourceFile) u64 {
    var total: u64 = 0;
    for (files) |f| total += f.size;
    return total;
}

const DecodedImage = struct {
    ptr: [*]u8,
    img: vision.RgbaImage,

    fn deinit(self: *DecodedImage) void {
        stbi_image_free(self.ptr);
        self.* = undefined;
    }
};

fn decodeImageFile(alloc: std.mem.Allocator, io: std.Io, path: []const u8) ?DecodedImage {
    const encoded = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(max_png_bytes)) catch return null;
    defer alloc.free(encoded);
    if (encoded.len == 0 or encoded.len > std.math.maxInt(c_int)) return null;
    var w: c_int = 0;
    var h: c_int = 0;
    var ch: c_int = 0;
    const ptr = stbi_load_from_memory(encoded.ptr, @intCast(encoded.len), &w, &h, &ch, 4) orelse return null;
    if (w <= 0 or h <= 0) {
        stbi_image_free(ptr);
        return null;
    }
    const len = @as(usize, @intCast(w)) * @as(usize, @intCast(h)) * 4;
    return .{
        .ptr = ptr,
        .img = .{
            .width = @intCast(w),
            .height = @intCast(h),
            .pix = ptr[0..len],
        },
    };
}

fn cosineErrVsF32(src: []const f32, recon: []const f32) f64 {
    var dot: f64 = 0;
    var na: f64 = 0;
    var nb: f64 = 0;
    for (src, recon) |a, b| {
        const fa: f64 = @floatCast(a);
        const fb: f64 = @floatCast(b);
        dot += fa * fb;
        na += fa * fa;
        nb += fb * fb;
    }
    const denom = @sqrt(na * nb);
    if (denom <= 1e-12) return 0;
    return @abs(1.0 - dot / denom);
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

fn packFeatPayload(
    alloc: std.mem.Allocator,
    keys: []const []const u8,
    dtype: fp.DType,
    dim: usize,
    records: []const u8,
) !struct { buf: []u8, hash: u64 } {
    var index_len: usize = 0;
    for (keys) |k| index_len += 2 + k.len;
    const total = fp.header_size + index_len + records.len;
    const buf = try alloc.alloc(u8, total);
    errdefer alloc.free(buf);
    var pos: usize = fp.header_size;
    for (keys) |k| {
        std.mem.writeInt(u16, buf[pos..][0..2], @intCast(k.len), .little);
        pos += 2;
        @memcpy(buf[pos .. pos + k.len], k);
        pos += k.len;
    }
    @memcpy(buf[pos .. pos + records.len], records);
    const hash = fp.hashPayload(buf[fp.header_size..]);
    var hdr: [fp.header_size]u8 = undefined;
    fp.writeHeader(&hdr, dtype, @intCast(dim), @intCast(keys.len), hash);
    @memcpy(buf[0..fp.header_size], &hdr);
    return .{ .buf = buf, .hash = hash };
}

fn canReuseFeatWhole(
    files: []const SourceFile,
    existing: *const fp.LoadedPack,
    cache: *const CacheStore,
    pack_file: []const u8,
) bool {
    if (existing.count != files.len) return false;
    for (files, 0..) |f, i| {
        if (!std.mem.eql(u8, existing.keys[i], f.stem)) return false;
        const cm = cache.getEntry(pack_file, f.stem) orelse return false;
        if (cm.size != f.size or cm.mtime_ns != f.mtime_ns) return false;
    }
    return true;
}

fn canReuseStripWhole(
    files: []const SourceFile,
    existing: *const ap.LoadedIndex,
    cache: *const CacheStore,
    pack_file: []const u8,
) bool {
    if (existing.entries.len != files.len) return false;
    for (files, 0..) |f, i| {
        if (!std.mem.eql(u8, existing.entries[i].key, f.stem)) return false;
        const cm = cache.getEntry(pack_file, f.stem) orelse return false;
        if (cm.size != f.size or cm.mtime_ns != f.mtime_ns) return false;
    }
    return true;
}

fn encodeWithCheck(dtype: fp.DType, src: []const f32, recon: []f32, dst: []u8) f64 {
    switch (dtype) {
        .i8_scaled => {
            _ = fp.encodeI8Scaled(src, dst);
        },
        .f16 => fp.encodeF16(src, dst),
    }
    fp.decodeRecord(dtype, dst, recon);
    return cosineErrVsF32(src, recon);
}

fn appendCacheEntries(
    alloc: std.mem.Allocator,
    out: *std.ArrayList(u8),
    pack_file: []const u8,
    files: []const SourceFile,
    succeeded_keys: []const []const u8,
    max_err: f64,
    quality: ?i32,
) !void {
    const hdr = try std.fmt.allocPrint(alloc, "#err\t{s}\t{d:.9}\n", .{ pack_file, max_err });
    defer alloc.free(hdr);
    try out.appendSlice(alloc, hdr);
    if (quality) |q| {
        const qhdr = try std.fmt.allocPrint(alloc, "#q\t{s}\t{d}\n", .{ pack_file, q });
        defer alloc.free(qhdr);
        try out.appendSlice(alloc, qhdr);
    }
    var line_buf: [512]u8 = undefined;
    var fi: usize = 0;
    for (succeeded_keys) |sk| {
        while (fi < files.len and std.mem.order(u8, files[fi].stem, sk) == .lt) : (fi += 1) {}
        if (fi >= files.len or !std.mem.eql(u8, files[fi].stem, sk)) continue;
        const f = files[fi];
        fi += 1;
        const line = std.fmt.bufPrint(&line_buf, "{s}\t{s}\t{d}\t{d}\n", .{ pack_file, f.stem, f.size, f.mtime_ns }) catch
            try std.fmt.allocPrint(alloc, "{s}\t{s}\t{d}\t{d}\n", .{ pack_file, f.stem, f.size, f.mtime_ns });
        defer if (line.ptr != @as([*]const u8, &line_buf)) alloc.free(line);
        try out.appendSlice(alloc, line);
    }
}

fn buildSingleRectPack(
    alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    out_dir: []const u8,
    id: fp.PackId,
    sub_dir: []const u8,
    cache: *const CacheStore,
    force_full: bool,
    cache_out: *std.ArrayList(u8),
) !PackStats {
    const dim = ef.feature_len;
    const pack_file = fp.packFilename(id);
    const src_dir = try std.fs.path.join(alloc, &.{ templates_dir, sub_dir });
    defer alloc.free(src_dir);
    const out_path = try std.fs.path.join(alloc, &.{ out_dir, pack_file });
    defer alloc.free(out_path);

    const files = try scanSources(alloc, io, src_dir);
    defer freeSources(alloc, files);
    const src_bytes = sumSourceBytes(files);

    var existing = if (force_full) LoadedExistingFeat{} else LoadedExistingFeat.load(alloc, io, out_path, dim);
    defer existing.deinit(alloc);

    if (!force_full) {
        if (existing.pack) |*ep| {
            if (canReuseFeatWhole(files, ep, cache, pack_file)) {
                const err_val = cache.getErr(pack_file);
                try appendCacheEntries(alloc, cache_out, pack_file, files, ep.keys, err_val, null);
                return .{
                    .file = pack_file,
                    .format = "AGFEAT01",
                    .source_dir = sub_dir,
                    .dtype = @tagName(ep.dtype),
                    .dim = dim,
                    .count = ep.count,
                    .source_bytes = src_bytes,
                    .bin_bytes = ep.raw.len,
                    .payload_hash = fp.hashPayload(ep.raw[fp.header_size..]),
                    .max_cosine_err = err_val,
                    .skipped = true,
                    .decoded_count = 0,
                    .reused_count = ep.count,
                };
            }
        }
    }

    var dtype: fp.DType = .i8_scaled;
    var retries: usize = 0;
    while (retries < 2) : (retries += 1) {
        const allow_reuse = !force_full and existing.pack != null and existing.pack.?.dtype == dtype;
        const rec_bytes = fp.recordBytes(dtype, dim);
        var keys: std.ArrayList([]const u8) = .empty;
        defer keys.deinit(alloc);
        var records: std.ArrayList(u8) = .empty;
        defer records.deinit(alloc);
        try keys.ensureTotalCapacity(alloc, files.len);
        try records.ensureTotalCapacity(alloc, files.len * rec_bytes);

        const feat = try alloc.alloc(f32, dim);
        defer alloc.free(feat);
        const recon = try alloc.alloc(f32, dim);
        defer alloc.free(recon);
        const rec_tmp = try alloc.alloc(u8, rec_bytes);
        defer alloc.free(rec_tmp);

        var max_err: f64 = if (allow_reuse) cache.getErr(pack_file) else 0;
        var decoded: usize = 0;
        var reused: usize = 0;
        var failed_i8 = false;

        for (files) |f| {
            if (allow_reuse) {
                if (cache.getEntry(pack_file, f.stem)) |cm| {
                    if (cm.size == f.size and cm.mtime_ns == f.mtime_ns) {
                        if (existing.pack.?.findIndex(f.stem)) |ei| {
                            const off = existing.pack.?.data_offset + ei * existing.pack.?.rec_bytes;
                            try records.appendSlice(alloc, existing.pack.?.raw[off .. off + rec_bytes]);
                            try keys.append(alloc, f.stem);
                            reused += 1;
                            continue;
                        }
                    }
                }
            }
            var dec = decodeImageFile(alloc, io, f.full_path) orelse continue;
            defer dec.deinit();
            if (!sf.fillNormalizedRgbFeatureRect(
                ef.feat_w,
                ef.feat_h,
                &dec.img,
                0,
                0,
                @floatFromInt(dec.img.width),
                @floatFromInt(dec.img.height),
                feat,
            )) continue;
            const e = encodeWithCheck(dtype, feat, recon, rec_tmp);
            if (e > max_err) max_err = e;
            decoded += 1;
            if (dtype == .i8_scaled and max_err > max_cosine_err_i8) {
                failed_i8 = true;
                break;
            }
            try records.appendSlice(alloc, rec_tmp);
            try keys.append(alloc, f.stem);
        }

        if (failed_i8) {
            std.debug.print("[pack] {s}: i8_scaled max_err={d:.6} > {d:.6}, switching to f16\n", .{ pack_file, max_err, max_cosine_err_i8 });
            dtype = .f16;
            continue;
        }

        const packed_bin = try packFeatPayload(alloc, keys.items, dtype, dim, records.items);
        defer alloc.free(packed_bin.buf);
        try writeFileAtomic(alloc, io, out_path, packed_bin.buf);
        try appendCacheEntries(alloc, cache_out, pack_file, files, keys.items, max_err, null);
        return .{
            .file = pack_file,
            .format = "AGFEAT01",
            .source_dir = sub_dir,
            .dtype = @tagName(dtype),
            .dim = dim,
            .count = keys.items.len,
            .source_bytes = src_bytes,
            .bin_bytes = packed_bin.buf.len,
            .payload_hash = packed_bin.hash,
            .max_cosine_err = max_err,
            .skipped = false,
            .decoded_count = decoded,
            .reused_count = reused,
        };
    }
    unreachable;
}

fn bilinearRgbU8(comptime fw: usize, comptime fh: usize, img: *const vision.RgbaImage, rx: f64, ry: f64, rw: f64, rh: f64, dst: []u8) void {
    const sw: usize = img.width;
    const sh: usize = img.height;
    const max_sx: f64 = @floatFromInt(sw - 1);
    const max_sy: f64 = @floatFromInt(sh - 1);
    const step_x = rw / @as(f64, @floatFromInt(fw));
    const step_y = rh / @as(f64, @floatFromInt(fh));
    var x0_arr: [fw]usize = undefined;
    var x1_arr: [fw]usize = undefined;
    var fx_arr: [fw]f32 = undefined;
    for (0..fw) |i| {
        const sx = std.math.clamp(rx + ((@as(f64, @floatFromInt(i)) + 0.5) * step_x) - 0.5, 0, max_sx);
        const x0: usize = @intFromFloat(@floor(sx));
        x0_arr[i] = x0;
        x1_arr[i] = @min(x0 + 1, sw - 1);
        fx_arr[i] = @floatCast(sx - @as(f64, @floatFromInt(x0)));
    }
    var idx: usize = 0;
    for (0..fh) |j| {
        const sy = std.math.clamp(ry + ((@as(f64, @floatFromInt(j)) + 0.5) * step_y) - 0.5, 0, max_sy);
        const y0: usize = @intFromFloat(@floor(sy));
        const y1 = @min(y0 + 1, sh - 1);
        const fy: f32 = @floatCast(sy - @as(f64, @floatFromInt(y0)));
        const omfy = 1.0 - fy;
        const row0 = img.pix[y0 * sw * 4 ..];
        const row1 = img.pix[y1 * sw * 4 ..];
        for (0..fw) |i| {
            const o0 = x0_arr[i] * 4;
            const o1 = x1_arr[i] * 4;
            const fx = fx_arr[i];
            const omfx = 1.0 - fx;
            inline for (0..3) |c| {
                const top = @as(f32, @floatFromInt(row0[o0 + c])) * omfx + @as(f32, @floatFromInt(row0[o1 + c])) * fx;
                const bot = @as(f32, @floatFromInt(row1[o0 + c])) * omfx + @as(f32, @floatFromInt(row1[o1 + c])) * fx;
                dst[idx + c] = @intFromFloat(std.math.clamp(@round(top * omfy + bot * fy), 0.0, 255.0));
            }
            idx += 3;
        }
    }
}

fn buildServantPacks(
    alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    out_dir: []const u8,
    cache: *const CacheStore,
    force_full: bool,
    cache_out: *std.ArrayList(u8),
) ![2]PackStats {
    const sub_dir = "servant_face_cn";
    const src_dir = try std.fs.path.join(alloc, &.{ templates_dir, sub_dir });
    defer alloc.free(src_dir);
    const files = try scanSources(alloc, io, src_dir);
    defer freeSources(alloc, files);
    const src_bytes = sumSourceBytes(files);

    const coarse_file = fp.packFilename(.servant_face_coarse);
    const strip_file = ap.packFilename(.servant_eye_strips);
    const coarse_path = try std.fs.path.join(alloc, &.{ out_dir, coarse_file });
    defer alloc.free(coarse_path);
    const strip_path = try std.fs.path.join(alloc, &.{ out_dir, strip_file });
    defer alloc.free(strip_path);

    var existing_coarse = if (force_full) LoadedExistingFeat{} else LoadedExistingFeat.load(alloc, io, coarse_path, se.coarse_len);
    defer existing_coarse.deinit(alloc);
    var existing_strip: ?ap.LoadedIndex = if (force_full) null else (ap.LoadedIndex.openFile(alloc, io, strip_path, false) catch null);
    defer if (existing_strip) |*es| es.deinit(alloc);

    const strip_q_ok = if (cache.getQuality(strip_file)) |q| q == eye_strip_jpeg_q else false;
    const coarse_skip = !force_full and existing_coarse.pack != null and canReuseFeatWhole(files, &existing_coarse.pack.?, cache, coarse_file);
    const strip_skip = !force_full and strip_q_ok and existing_strip != null and canReuseStripWhole(files, &existing_strip.?, cache, strip_file);

    var stats: [2]PackStats = undefined;
    if (coarse_skip) {
        const ep = &existing_coarse.pack.?;
        const ev = cache.getErr(coarse_file);
        try appendCacheEntries(alloc, cache_out, coarse_file, files, ep.keys, ev, null);
        stats[0] = .{
            .file = coarse_file,
            .format = "AGFEAT01",
            .source_dir = sub_dir,
            .dtype = @tagName(ep.dtype),
            .dim = se.coarse_len,
            .count = ep.count,
            .source_bytes = src_bytes,
            .bin_bytes = ep.raw.len,
            .payload_hash = fp.hashPayload(ep.raw[fp.header_size..]),
            .max_cosine_err = ev,
            .skipped = true,
            .decoded_count = 0,
            .reused_count = ep.count,
        };
    }
    if (strip_skip) {
        const es = &existing_strip.?;
        const ev = cache.getErr(strip_file);
        const strip_keys = try alloc.alloc([]const u8, es.entries.len);
        defer alloc.free(strip_keys);
        for (es.entries, 0..) |e, ei| strip_keys[ei] = e.key;
        try appendCacheEntries(alloc, cache_out, strip_file, files, strip_keys, ev, eye_strip_jpeg_q);
        stats[1] = .{
            .file = strip_file,
            .format = "AGPAK01",
            .source_dir = sub_dir,
            .dtype = "jpeg_q98_444",
            .dim = fp.eye_strip_w * fp.eye_strip_h * 3,
            .count = es.entries.len,
            .source_bytes = src_bytes,
            .bin_bytes = es.file_size,
            .payload_hash = es.payload_hash,
            .max_cosine_err = ev,
            .skipped = true,
            .decoded_count = 0,
            .reused_count = es.entries.len,
        };
    }
    if (coarse_skip and strip_skip) return stats;

    // 1. coarse pack (i8_scaled, fallback f16)
    const need_coarse = !coarse_skip;
    const need_strip = !strip_skip;

    const c_dtype: fp.DType = .i8_scaled;
    var c_keys: std.ArrayList([]const u8) = .empty;
    defer c_keys.deinit(alloc);
    var c_records: std.ArrayList(u8) = .empty;
    defer c_records.deinit(alloc);
    var c_max_err: f64 = 0;
    var c_dec: usize = 0;
    var c_reuse: usize = 0;
    const c_rec_bytes = fp.recordBytes(c_dtype, se.coarse_len);
    const c_allow_reuse = !force_full and need_coarse and existing_coarse.pack != null and existing_coarse.pack.?.dtype == c_dtype;
    if (c_allow_reuse) c_max_err = cache.getErr(coarse_file);

    // 2. strip pack (68x28 JPEG q98 4:4:4)
    var s_keys: std.ArrayList([]const u8) = .empty;
    defer s_keys.deinit(alloc);
    var s_blobs: std.ArrayList([]u8) = .empty;
    defer {
        for (s_blobs.items) |b| alloc.free(b);
        s_blobs.deinit(alloc);
    }
    var s_max_err: f64 = 0;
    var s_dec: usize = 0;
    var s_reuse: usize = 0;
    const s_allow_reuse = !force_full and need_strip and strip_q_ok and existing_strip != null;
    if (s_allow_reuse) s_max_err = cache.getErr(strip_file);

    var c_feat: [se.coarse_len]f32 = undefined;
    var c_recon: [se.coarse_len]f32 = undefined;
    var c_tmp: [4 + se.coarse_len]u8 = undefined;
    var strip_rgb: [fp.eye_strip_w * fp.eye_strip_h * 3]u8 = undefined;
    var ref_r: [sf.color_feature_len]f32 = undefined;
    var rec_r: [sf.color_feature_len]f32 = undefined;
    var sink = Sink{ .alloc = alloc };
    defer sink.deinit();

    for (files) |f| {
        var did_coarse = !need_coarse;
        var did_strip = !need_strip;

        if (need_coarse and c_allow_reuse) {
            if (cache.getEntry(coarse_file, f.stem)) |cm| {
                if (cm.size == f.size and cm.mtime_ns == f.mtime_ns) {
                    if (existing_coarse.pack.?.findIndex(f.stem)) |ei| {
                        const off = existing_coarse.pack.?.data_offset + ei * existing_coarse.pack.?.rec_bytes;
                        try c_records.appendSlice(alloc, existing_coarse.pack.?.raw[off .. off + c_rec_bytes]);
                        try c_keys.append(alloc, f.stem);
                        c_reuse += 1;
                        did_coarse = true;
                    }
                }
            }
        }
        if (need_strip and s_allow_reuse) {
            if (cache.getEntry(strip_file, f.stem)) |cm| {
                if (cm.size == f.size and cm.mtime_ns == f.mtime_ns) {
                    if (existing_strip.?.findIndex(f.stem)) |ei| {
                        const bytes = existing_strip.?.readEntryOwned(alloc, io, ei) catch null;
                        if (bytes) |b| {
                            try s_blobs.append(alloc, b);
                            try s_keys.append(alloc, f.stem);
                            s_reuse += 1;
                            did_strip = true;
                        }
                    }
                }
            }
        }
        if (did_coarse and did_strip) continue;

        var dec = decodeImageFile(alloc, io, f.full_path) orelse continue;
        defer dec.deinit();
        const iw: f64 = @floatFromInt(dec.img.width);
        const ih: f64 = @floatFromInt(dec.img.height);

        if (!did_coarse) {
            const rel = se.base_region;
            if (sf.fillNormalizedRgbFeatureRect(
                se.coarse_w,
                se.coarse_h,
                &dec.img,
                iw * @as(f64, rel.x0),
                ih * @as(f64, rel.y0),
                iw * (@as(f64, rel.x1) - @as(f64, rel.x0)),
                ih * (@as(f64, rel.y1) - @as(f64, rel.y0)),
                &c_feat,
            )) {
                const e = encodeWithCheck(c_dtype, &c_feat, &c_recon, c_tmp[0..c_rec_bytes]);
                if (e > c_max_err) c_max_err = e;
                c_dec += 1;
                try c_records.appendSlice(alloc, c_tmp[0..c_rec_bytes]);
                try c_keys.append(alloc, f.stem);
            }
        }
        if (!did_strip) {
            const sx0 = fp.eye_strip_pad_x0 / 128.0 * iw;
            const sy0 = fp.eye_strip_pad_y0 / 128.0 * ih;
            const sw_f = @as(f64, @floatFromInt(fp.eye_strip_w)) / 128.0 * iw;
            const sh_f = @as(f64, @floatFromInt(fp.eye_strip_h)) / 128.0 * ih;
            bilinearRgbU8(fp.eye_strip_w, fp.eye_strip_h, &dec.img, sx0, sy0, sw_f, sh_f, &strip_rgb);

            sink.buf.clearRetainingCapacity();
            sink.failed = false;
            const ok_enc = stbi_write_jpg_to_func(Sink.cb, &sink, fp.eye_strip_w, fp.eye_strip_h, 3, &strip_rgb, eye_strip_jpeg_q);
            if (ok_enc == 0 or sink.failed or sink.buf.items.len == 0) continue;

            // 校验 r0/r1/r2 余弦误差
            var dw: c_int = 0;
            var dh: c_int = 0;
            var dch: c_int = 0;
            if (stbi_load_from_memory(sink.buf.items.ptr, @intCast(sink.buf.items.len), &dw, &dh, &dch, 4)) |dp| {
                defer stbi_image_free(dp);
                if (dw == fp.eye_strip_w and dh == fp.eye_strip_h) {
                    const simg = vision.RgbaImage{
                        .width = fp.eye_strip_w,
                        .height = fp.eye_strip_h,
                        .pix = dp[0 .. fp.eye_strip_w * fp.eye_strip_h * 4],
                    };
                    for (se.fine_regions) |rel| {
                        const ok_ref = sf.fillNormalizedRgbFeatureRect(
                            sf.color_feature_w,
                            sf.color_feature_h,
                            &dec.img,
                            iw * @as(f64, rel.x0),
                            ih * @as(f64, rel.y0),
                            iw * (@as(f64, rel.x1) - @as(f64, rel.x0)),
                            ih * (@as(f64, rel.y1) - @as(f64, rel.y0)),
                            &ref_r,
                        );
                        const ok_rec = sf.fillNormalizedRgbFeatureRect(
                            sf.color_feature_w,
                            sf.color_feature_h,
                            &simg,
                            @as(f64, rel.x0) * 128.0 - fp.eye_strip_pad_x0,
                            @as(f64, rel.y0) * 128.0 - fp.eye_strip_pad_y0,
                            (@as(f64, rel.x1) - @as(f64, rel.x0)) * 128.0,
                            (@as(f64, rel.y1) - @as(f64, rel.y0)) * 128.0,
                            &rec_r,
                        );
                        if (ok_ref and ok_rec) {
                            const e = cosineErrVsF32(&ref_r, &rec_r);
                            if (e > s_max_err) s_max_err = e;
                        }
                    }
                }
            }
            const blob = try alloc.dupe(u8, sink.buf.items);
            try s_blobs.append(alloc, blob);
            try s_keys.append(alloc, f.stem);
            s_dec += 1;
        }
    }

    if (need_coarse) {
        if (c_max_err > max_cosine_err_i8) {
            std.debug.print("[pack] ERROR: {s} max_err={d:.6} > {d:.6}\n", .{ coarse_file, c_max_err, max_cosine_err_i8 });
            return error.CoarseQuantizationErrorExceeded;
        }
        const packed_bin = try packFeatPayload(alloc, c_keys.items, c_dtype, se.coarse_len, c_records.items);
        defer alloc.free(packed_bin.buf);
        try writeFileAtomic(alloc, io, coarse_path, packed_bin.buf);
        try appendCacheEntries(alloc, cache_out, coarse_file, files, c_keys.items, c_max_err, null);
        stats[0] = .{
            .file = coarse_file,
            .format = "AGFEAT01",
            .source_dir = sub_dir,
            .dtype = @tagName(c_dtype),
            .dim = se.coarse_len,
            .count = c_keys.items.len,
            .source_bytes = src_bytes,
            .bin_bytes = packed_bin.buf.len,
            .payload_hash = packed_bin.hash,
            .max_cosine_err = c_max_err,
            .skipped = false,
            .decoded_count = c_dec,
            .reused_count = c_reuse,
        };
    }

    if (need_strip) {
        if (s_max_err > max_cosine_err_i8) {
            std.debug.print("[pack] ERROR: {s} max_err={d:.6} > {d:.6}\n", .{ strip_file, s_max_err, max_cosine_err_i8 });
            return error.EyeStripErrorExceeded;
        }
        var index_len: usize = 0;
        var data_len: usize = 0;
        for (s_keys.items, s_blobs.items) |k, b| {
            index_len += 2 + k.len + 10;
            data_len += b.len;
        }
        const total = ap.header_size + index_len + data_len;
        const out_buf = try alloc.alloc(u8, total);
        defer alloc.free(out_buf);
        var idx_pos: usize = ap.header_size;
        var data_rel: usize = 0;
        const data_base = ap.header_size + index_len;
        for (s_keys.items, s_blobs.items) |k, b| {
            std.mem.writeInt(u16, out_buf[idx_pos..][0..2], @intCast(k.len), .little);
            idx_pos += 2;
            @memcpy(out_buf[idx_pos .. idx_pos + k.len], k);
            idx_pos += k.len;
            out_buf[idx_pos] = @intFromEnum(ap.MimeId.jpeg);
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
        ap.writeHeader(&hdr, @intCast(s_keys.items.len), idx_hash, @intCast(index_len), pay_hash);
        @memcpy(out_buf[0..ap.header_size], &hdr);

        try writeFileAtomic(alloc, io, strip_path, out_buf);
        try appendCacheEntries(alloc, cache_out, strip_file, files, s_keys.items, s_max_err, eye_strip_jpeg_q);
        stats[1] = .{
            .file = strip_file,
            .format = "AGPAK01",
            .source_dir = sub_dir,
            .dtype = "jpeg_q98_444",
            .dim = fp.eye_strip_w * fp.eye_strip_h * 3,
            .count = s_keys.items.len,
            .source_bytes = src_bytes,
            .bin_bytes = total,
            .payload_hash = pay_hash,
            .max_cosine_err = s_max_err,
            .skipped = false,
            .decoded_count = s_dec,
            .reused_count = s_reuse,
        };
    }

    return stats;
}

const scan_fine_w: usize = 48;
const scan_fine_h: usize = 38;
const scan_fine_len: usize = scan_fine_w * scan_fine_h * 3;
const scan_coarse_w: usize = 12;
const scan_coarse_h: usize = 12;
const scan_coarse_len: usize = scan_coarse_w * scan_coarse_h;
const scan_regions = [_]struct { x1: i32, y1: i32, x2: i32, y2: i32 }{
    .{ .x1 = 33, .y1 = 33, .x2 = 118, .y2 = 76 },
    .{ .x1 = 33, .y1 = 33, .x2 = 118, .y2 = 64 },
};

/// Replicates `task_scan.normalizedVectorInto`: OpenCV resize -> channel mean subtract -> L2 normalize.
fn normalizedVectorShim(
    api: *const opencv_shim.Api,
    work: std.mem.Allocator,
    img: *const vision.RgbaImage,
    w: u32,
    h: u32,
    gray: bool,
    out: []f32,
) bool {
    const channels: usize = if (gray) 1 else 3;
    const n: usize = @as(usize, w) * h * channels;
    if (out.len < n) return false;
    var scaled = opencv_shim.resizeRgba(api, work, img, w, h) catch return false;
    defer scaled.deinit(work);
    if (scaled.width != w or scaled.height != h) return false;
    var sum: f64 = 0;
    for (0..@as(usize, w) * h) |i| {
        if (gray) {
            const p = scaled.pix[i * 4 ..][0..3];
            const g: f64 = (@as(f64, @floatFromInt(p[0])) + @as(f64, @floatFromInt(p[1])) + @as(f64, @floatFromInt(p[2]))) / 3.0;
            out[i] = @floatCast(g);
            sum += g;
        } else {
            const p = scaled.pix[i * 4 ..][0..3];
            for (0..3) |c| {
                const x: f64 = @floatFromInt(p[c]);
                out[i * 3 + c] = @floatCast(x);
                sum += x;
            }
        }
    }
    const mean = sum / @as(f64, @floatFromInt(n));
    var norm_sq: f64 = 0;
    for (out[0..n]) |*x| {
        x.* -= @floatCast(mean);
        norm_sq += @as(f64, x.*) * x.*;
    }
    if (norm_sq <= 1e-12) return false;
    const norm = @sqrt(norm_sq);
    for (out[0..n]) |*x| x.* /= @floatCast(norm);
    return true;
}

fn canReuseScanWhole(
    files: []const SourceFile,
    existing: *const fp.LoadedPack,
    cache: *const CacheStore,
    pack_file: []const u8,
) bool {
    if (existing.dtype != .i8_scaled) return false;
    const total = std.math.mul(usize, files.len, 2) catch return false;
    if (existing.count != total) return false;
    var key_buf: [512]u8 = undefined;
    for (files, 0..) |f, i| {
        const k0 = std.fmt.bufPrint(&key_buf, "{s}/0", .{f.stem}) catch return false;
        if (!std.mem.eql(u8, existing.keys[i * 2], k0)) return false;
        const k1 = std.fmt.bufPrint(&key_buf, "{s}/1", .{f.stem}) catch return false;
        if (!std.mem.eql(u8, existing.keys[i * 2 + 1], k1)) return false;
        const cm = cache.getEntry(pack_file, f.stem) orelse return false;
        if (cm.size != f.size or cm.mtime_ns != f.mtime_ns) return false;
    }
    return true;
}

/// Precomputes `task_scan` avatar scan features from `servant_face_cn/*.png`.
/// Runtime geometry is mirrored exactly: OpenCV INTER_CUBIC 118x118 resize, static crop,
/// then OpenCV resize to 48x38x3 (fine) and 12x12 gray (coarse), i8_scaled encoded.
fn buildServantScanPacks(
    alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    out_dir: []const u8,
    cache: *const CacheStore,
    force_full: bool,
    cache_out: *std.ArrayList(u8),
) ![2]PackStats {
    const sub_dir = "servant_face_cn";
    const src_dir = try std.fs.path.join(alloc, &.{ templates_dir, sub_dir });
    defer alloc.free(src_dir);
    const files = try scanSources(alloc, io, src_dir);
    defer freeSources(alloc, files);
    const src_bytes = sumSourceBytes(files);

    const fine_file = fp.packFilename(.servant_scan_fine);
    const coarse_file = fp.packFilename(.servant_scan_coarse);
    const fine_path = try std.fs.path.join(alloc, &.{ out_dir, fine_file });
    defer alloc.free(fine_path);
    const coarse_path = try std.fs.path.join(alloc, &.{ out_dir, coarse_file });
    defer alloc.free(coarse_path);

    var existing_fine = if (force_full) LoadedExistingFeat{} else LoadedExistingFeat.load(alloc, io, fine_path, scan_fine_len);
    defer existing_fine.deinit(alloc);
    var existing_coarse = if (force_full) LoadedExistingFeat{} else LoadedExistingFeat.load(alloc, io, coarse_path, scan_coarse_len);
    defer existing_coarse.deinit(alloc);

    const fine_pack_opt: ?*const fp.LoadedPack = if (existing_fine.pack) |*p| p else null;
    const coarse_pack_opt: ?*const fp.LoadedPack = if (existing_coarse.pack) |*p| p else null;
    const fine_skip = !force_full and (if (fine_pack_opt) |p| canReuseScanWhole(files, p, cache, fine_file) else false);
    const coarse_skip = !force_full and (if (coarse_pack_opt) |p| canReuseScanWhole(files, p, cache, coarse_file) else false);

    var stats: [2]PackStats = undefined;
    var all_stems: std.ArrayList([]const u8) = .empty;
    defer all_stems.deinit(alloc);

    if (fine_skip and coarse_skip) {
        try all_stems.ensureTotalCapacity(alloc, files.len);
        for (files) |f| all_stems.appendAssumeCapacity(f.stem);
        const fine_pack = fine_pack_opt.?;
        const fine_err = cache.getErr(fine_file);
        try appendCacheEntries(alloc, cache_out, fine_file, files, all_stems.items, fine_err, null);
        stats[0] = .{
            .file = fine_file,
            .format = "AGFEAT01",
            .source_dir = sub_dir,
            .dtype = "i8_scaled",
            .dim = scan_fine_len,
            .count = fine_pack.count,
            .source_bytes = src_bytes,
            .bin_bytes = fine_pack.raw.len,
            .payload_hash = fp.hashPayload(fine_pack.raw[fp.header_size..]),
            .max_cosine_err = fine_err,
            .skipped = true,
            .decoded_count = 0,
            .reused_count = fine_pack.count,
        };
        const coarse_pack = coarse_pack_opt.?;
        const coarse_err = cache.getErr(coarse_file);
        try appendCacheEntries(alloc, cache_out, coarse_file, files, all_stems.items, coarse_err, null);
        stats[1] = .{
            .file = coarse_file,
            .format = "AGFEAT01",
            .source_dir = sub_dir,
            .dtype = "i8_scaled",
            .dim = scan_coarse_len,
            .count = coarse_pack.count,
            .source_bytes = src_bytes,
            .bin_bytes = coarse_pack.raw.len,
            .payload_hash = fp.hashPayload(coarse_pack.raw[fp.header_size..]),
            .max_cosine_err = coarse_err,
            .skipped = true,
            .decoded_count = 0,
            .reused_count = coarse_pack.count,
        };
        return stats;
    }

    const api = opencv_shim.load(io, alloc, null) catch |err| {
        std.debug.print("[pack] ERROR: opencv shim unavailable for {s}: {s}\n", .{ fine_file, @errorName(err) });
        return err;
    };

    var fine_keys: std.ArrayList([]const u8) = .empty;
    defer {
        for (fine_keys.items) |k| alloc.free(k);
        fine_keys.deinit(alloc);
    }
    var coarse_keys: std.ArrayList([]const u8) = .empty;
    defer {
        for (coarse_keys.items) |k| alloc.free(k);
        coarse_keys.deinit(alloc);
    }
    var fine_records: std.ArrayList(u8) = .empty;
    defer fine_records.deinit(alloc);
    var coarse_records: std.ArrayList(u8) = .empty;
    defer coarse_records.deinit(alloc);

    var fine_feat: [scan_fine_len]f32 = undefined;
    var fine_recon: [scan_fine_len]f32 = undefined;
    var coarse_feat: [scan_coarse_len]f32 = undefined;
    var coarse_recon: [scan_coarse_len]f32 = undefined;
    var fine_rec: [4 + scan_fine_len]u8 = undefined;
    var coarse_rec: [4 + scan_coarse_len]u8 = undefined;
    var fine_max_err: f64 = 0;
    var coarse_max_err: f64 = 0;
    var decoded_count: usize = 0;

    var scratch = std.heap.ArenaAllocator.init(alloc);
    defer scratch.deinit();

    for (files) |f| {
        var produced_regions: usize = 0;
        {
            defer _ = scratch.reset(.retain_capacity);
            const work = scratch.allocator();
            var dec = decodeImageFile(work, io, f.full_path) orelse continue;
            defer dec.deinit();

            const square = opencv_shim.resizeRgba(api, work, &dec.img, 118, 118) catch continue;
            const r0 = scan_regions[0];
            const crop0 = opencv_shim.cropRgba(api, work, &square, .{
                .x = r0.x1,
                .y = r0.y1,
                .w = r0.x2 - r0.x1,
                .h = r0.y2 - r0.y1,
            }) catch continue;

            for (scan_regions, 0..) |reg, ri| {
                const sub_h: u32 = @intCast(reg.y2 - reg.y1);
                if (sub_h > crop0.height) continue;
                const crop_img = if (ri == 0)
                    crop0
                else
                    vision.RgbaImage{
                        .width = crop0.width,
                        .height = sub_h,
                        .pix = crop0.pix[0 .. @as(usize, crop0.width) * sub_h * 4],
                    };
                if (!normalizedVectorShim(api, work, &crop_img, @intCast(scan_fine_w), @intCast(scan_fine_h), false, &fine_feat)) continue;
                if (!normalizedVectorShim(api, work, &crop_img, @intCast(scan_coarse_w), @intCast(scan_coarse_h), true, &coarse_feat)) continue;

                const fe = encodeWithCheck(.i8_scaled, &fine_feat, &fine_recon, &fine_rec);
                if (fe > fine_max_err) fine_max_err = fe;
                const ce = encodeWithCheck(.i8_scaled, &coarse_feat, &coarse_recon, &coarse_rec);
                if (ce > coarse_max_err) coarse_max_err = ce;

                const kf = try std.fmt.allocPrint(alloc, "{s}/{d}", .{ f.stem, ri });
                fine_keys.append(alloc, kf) catch |err| {
                    alloc.free(kf);
                    return err;
                };
                const kc = try std.fmt.allocPrint(alloc, "{s}/{d}", .{ f.stem, ri });
                coarse_keys.append(alloc, kc) catch |err| {
                    alloc.free(kc);
                    return err;
                };
                try fine_records.appendSlice(alloc, &fine_rec);
                try coarse_records.appendSlice(alloc, &coarse_rec);
                produced_regions += 1;
            }
        }
        if (produced_regions == scan_regions.len) {
            try all_stems.append(alloc, f.stem);
            decoded_count += 1;
        }
    }

    if (fine_keys.items.len == 0 or coarse_keys.items.len == 0) return error.ServantScanNoFeatures;
    if (fine_max_err > max_cosine_err_i8 or coarse_max_err > max_cosine_err_i8) {
        std.debug.print("[pack] ERROR: scan quantization exceeded: fine={d:.6} coarse={d:.6} > {d:.6}\n", .{ fine_max_err, coarse_max_err, max_cosine_err_i8 });
        return error.ServantScanQuantizationError;
    }

    const fine_packed = try packFeatPayload(alloc, fine_keys.items, .i8_scaled, scan_fine_len, fine_records.items);
    defer alloc.free(fine_packed.buf);
    try writeFileAtomic(alloc, io, fine_path, fine_packed.buf);
    try appendCacheEntries(alloc, cache_out, fine_file, files, all_stems.items, fine_max_err, null);
    stats[0] = .{
        .file = fine_file,
        .format = "AGFEAT01",
        .source_dir = sub_dir,
        .dtype = "i8_scaled",
        .dim = scan_fine_len,
        .count = fine_keys.items.len,
        .source_bytes = src_bytes,
        .bin_bytes = fine_packed.buf.len,
        .payload_hash = fine_packed.hash,
        .max_cosine_err = fine_max_err,
        .skipped = false,
        .decoded_count = decoded_count,
        .reused_count = 0,
    };

    const coarse_packed = try packFeatPayload(alloc, coarse_keys.items, .i8_scaled, scan_coarse_len, coarse_records.items);
    defer alloc.free(coarse_packed.buf);
    try writeFileAtomic(alloc, io, coarse_path, coarse_packed.buf);
    try appendCacheEntries(alloc, cache_out, coarse_file, files, all_stems.items, coarse_max_err, null);
    stats[1] = .{
        .file = coarse_file,
        .format = "AGFEAT01",
        .source_dir = sub_dir,
        .dtype = "i8_scaled",
        .dim = scan_coarse_len,
        .count = coarse_keys.items.len,
        .source_bytes = src_bytes,
        .bin_bytes = coarse_packed.buf.len,
        .payload_hash = coarse_packed.hash,
        .max_cosine_err = coarse_max_err,
        .skipped = false,
        .decoded_count = decoded_count,
        .reused_count = 0,
    };
    return stats;
}

fn writeManifest(alloc: std.mem.Allocator, io: std.Io, path: []const u8, stats: []const PackStats) !void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);
    const now = std.Io.Timestamp.now(io, .real).toSeconds();
    const head = try std.fmt.allocPrint(alloc, "{{\n  \"format\": \"hybrid_v2\",\n  \"generatedAt\": {d},\n  \"packs\": [\n", .{now});
    defer alloc.free(head);
    try out.appendSlice(alloc, head);
    for (stats, 0..) |s, i| {
        const comma: []const u8 = if (i + 1 < stats.len) "," else "";
        const entry = try std.fmt.allocPrint(
            alloc,
            "    {{\n      \"file\": \"{s}\",\n      \"format\": \"{s}\",\n      \"sourceDir\": \"{s}\",\n      \"dtype\": \"{s}\",\n      \"dim\": {d},\n      \"count\": {d},\n      \"sourceBytes\": {d},\n      \"binBytes\": {d},\n      \"payloadHash\": \"0x{x:0>16}\",\n      \"maxCosineErr\": {d:.9}\n    }}{s}\n",
            .{ s.file, s.format, s.source_dir, s.dtype, s.dim, s.count, s.source_bytes, s.bin_bytes, s.payload_hash, s.max_cosine_err, comma },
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
    var out_dir: []const u8 = "games/fgo/features";
    var force_full = false;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--full")) {
            force_full = true;
        } else if (std.mem.eql(u8, a, "--templates") and i + 1 < args.len) {
            i += 1;
            templates_dir = args[i];
        } else if (std.mem.eql(u8, a, "--out") and i + 1 < args.len) {
            i += 1;
            out_dir = args[i];
        } else if (std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "-h")) {
            std.debug.print("Usage: automation-build-features [--templates DIR] [--out DIR] [--full]\n", .{});
            return;
        } else {
            std.debug.print("Unknown arg: {s}\n", .{a});
            return error.InvalidArgument;
        }
    }

    const t0 = std.Io.Timestamp.now(io, .awake).toNanoseconds();
    try std.Io.Dir.cwd().createDirPath(io, out_dir);

    const cache_path = try std.fs.path.join(alloc, &.{ out_dir, ".cache.tsv" });
    defer alloc.free(cache_path);
    const manifest_path = try std.fs.path.join(alloc, &.{ out_dir, "manifest.json" });
    defer alloc.free(manifest_path);

    var cache = CacheStore.init(alloc);
    defer cache.deinit();
    if (!force_full) cache.loadFile(io, cache_path);

    var cache_out: std.ArrayList(u8) = .empty;
    defer cache_out.deinit(alloc);

    var all_stats: [7]PackStats = undefined;
    all_stats[0] = try buildSingleRectPack(alloc, io, templates_dir, out_dir, .equipfaces_list_48x20, "EquipFaces/list", &cache, force_full, &cache_out);
    all_stats[1] = try buildSingleRectPack(alloc, io, templates_dir, out_dir, .equipfaces_cn_48x20, "equipfaces_cn", &cache, force_full, &cache_out);
    all_stats[2] = try buildSingleRectPack(alloc, io, templates_dir, out_dir, .narrow_figures_48x20, "NarrowFigures", &cache, force_full, &cache_out);
    const s_stats = try buildServantPacks(alloc, io, templates_dir, out_dir, &cache, force_full, &cache_out);
    all_stats[3] = s_stats[0];
    all_stats[4] = s_stats[1];
    const scan_stats = try buildServantScanPacks(alloc, io, templates_dir, out_dir, &cache, force_full, &cache_out);
    all_stats[5] = scan_stats[0];
    all_stats[6] = scan_stats[1];

    try writeFileAtomic(alloc, io, cache_path, cache_out.items);
    try writeManifest(alloc, io, manifest_path, &all_stats);

    const t1 = std.Io.Timestamp.now(io, .awake).toNanoseconds();
    const elapsed_ms = @as(f64, @floatFromInt(t1 - t0)) / 1_000_000.0;

    var total_bin: u64 = 0;
    var total_src_unique: u64 = 0;
    for (all_stats, 0..) |s, si| {
        var seen = false;
        for (all_stats[0..si]) |prev| {
            if (std.mem.eql(u8, prev.source_dir, s.source_dir)) {
                seen = true;
                break;
            }
        }
        if (!seen) total_src_unique += s.source_bytes;
    }
    std.debug.print("\n=== build-features hybrid ({s}) ===\n", .{if (force_full) "full" else "incremental"});
    for (all_stats) |s| {
        total_bin += s.bin_bytes;
        const bin_mb = @as(f64, @floatFromInt(s.bin_bytes)) / (1024.0 * 1024.0);
        const src_mb = @as(f64, @floatFromInt(s.source_bytes)) / (1024.0 * 1024.0);
        const state: []const u8 = if (s.skipped) "skip" else "built";
        std.debug.print(
            "  [{s:5}] {s:28} {s:8} dtype={s:11} count={d:4} src={d:5.2}MB bin={d:5.2}MB err={d:.6} (dec={d} reuse={d})\n",
            .{ state, s.file, s.format, s.dtype, s.count, src_mb, bin_mb, s.max_cosine_err, s.decoded_count, s.reused_count },
        );
    }
    const src_u_mb = @as(f64, @floatFromInt(total_src_unique)) / (1024.0 * 1024.0);
    const bin_t_mb = @as(f64, @floatFromInt(total_bin)) / (1024.0 * 1024.0);
    const ratio = if (total_bin > 0) src_u_mb / bin_t_mb else 0;
    std.debug.print("Total unique src={d:.2}MB -> bin={d:.2}MB (ratio={d:.2}x) in {d:.1}ms\n", .{ src_u_mb, bin_t_mb, ratio, elapsed_ms });
}
