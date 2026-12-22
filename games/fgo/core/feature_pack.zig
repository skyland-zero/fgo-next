//! 离线特征库 `.bin`（AGFEAT01 v1）读写与热更新管理。
//!
//! 设计目标：
//!   - 开发与发版统一只读 `.bin`（源 PNG 仅在新增/校准模板时由 `build-features` 重新打包）；
//!   - 双目录分层（免管理员权限热更新）：
//!       1. 热更层：`<安装目录>\features\<file>`（优先）
//!       2. 内置层：`<templates_dir>/../features/<file>`（默认 `games/fgo/features/<file>`）
//!   - 文件头包含魔数、版本、量化格式、维度、条目数与 Wyhash 校验和，校验失败 fail-closed 忽略该包；
//!   - 键表按字典序升序排列，查询走 O(log N) 二分，热点路径零堆分配；
//!   - 通过 `invalidateAll()` 挂入通用 `templates_reload_hook`，`reload_templates` 时原子失效并在下次读取加载新版。

const std = @import("std");
const neo_fgo = @import("neo_fgo");
const app_paths = neo_fgo.app_paths;
const vision = neo_fgo.vision;
const asset_pack = @import("asset_pack.zig");

pub const magic = "AGFEAT01";
pub const format_version: u16 = 1;
pub const header_size: usize = 32;

pub const DType = enum(u16) {
    f16 = 1,
    i8_scaled = 2,
};

pub const PackId = enum(u8) {
    equipfaces_list_48x20 = 0,
    equipfaces_cn_48x20 = 1,
    narrow_figures_48x20 = 2,
    servant_face_coarse = 3,
    servant_scan_fine = 4,
    servant_scan_coarse = 5,
};

pub const pack_count: usize = 6;

pub fn packFilename(id: PackId) []const u8 {
    return switch (id) {
        .equipfaces_list_48x20 => "equipfaces_list_48x20.bin",
        .equipfaces_cn_48x20 => "equipfaces_cn_48x20.bin",
        .narrow_figures_48x20 => "narrow_figures_48x20.bin",
        .servant_face_coarse => "servant_face_coarse.bin",
        .servant_scan_fine => "servant_scan_fine.bin",
        .servant_scan_coarse => "servant_scan_coarse.bin",
    };
}

/// 68x28（1px padding）从者眼带裁剪包几何常量（对应 128x128 归一化头像坐标系）。
pub const eye_strip_w: usize = 68;
pub const eye_strip_h: usize = 28;
pub const eye_strip_rgb_bytes: usize = eye_strip_w * eye_strip_h * 3;
pub const eye_strip_rgba_bytes: usize = eye_strip_w * eye_strip_h * 4;
pub const eye_strip_pad_x0: f64 = 37.0;
pub const eye_strip_pad_y0: f64 = 21.0;

pub const EyeStripRect = struct { rx: f64, ry: f64, rw: f64, rh: f64 };

/// 将 128x128 归一化相对坐标换算到 68x28 填充眼带像素坐标。
pub fn eyeStripRect(x0: f32, y0: f32, x1: f32, y1: f32) EyeStripRect {
    return .{
        .rx = @as(f64, x0) * 128.0 - eye_strip_pad_x0,
        .ry = @as(f64, y0) * 128.0 - eye_strip_pad_y0,
        .rw = (@as(f64, x1) - @as(f64, x0)) * 128.0,
        .rh = (@as(f64, y1) - @as(f64, y0)) * 128.0,
    };
}

pub const EyeStrip = struct {
    alloc: std.mem.Allocator,
    pix: []u8,
    img: vision.RgbaImage,

    pub fn deinit(self: *EyeStrip) void {
        self.alloc.free(self.pix);
        self.* = undefined;
    }
};

/// 从 `servant_eye_strip_68x28.bin` 读取无损 raw RGB 眼带图并展开为 68x28 RGBA（零解码开销）。
pub fn loadEyeStrip(alloc: std.mem.Allocator, io: std.Io, templates_dir: []const u8, stem: []const u8) ?EyeStrip {
    const asset = asset_pack.lookupOwned(alloc, io, templates_dir, .servant_eye_strips, stem) orelse return null;
    defer alloc.free(asset.bytes);
    if (asset.mime_id != .raw_rgb or asset.bytes.len != eye_strip_rgb_bytes) return null;
    const rgba = alloc.alloc(u8, eye_strip_rgba_bytes) catch return null;
    var i: usize = 0;
    while (i < eye_strip_w * eye_strip_h) : (i += 1) {
        const s = i * 3;
        const d = i * 4;
        rgba[d] = asset.bytes[s];
        rgba[d + 1] = asset.bytes[s + 1];
        rgba[d + 2] = asset.bytes[s + 2];
        rgba[d + 3] = 255;
    }
    return .{
        .alloc = alloc,
        .pix = rgba,
        .img = .{
            .width = eye_strip_w,
            .height = eye_strip_h,
            .pix = rgba,
        },
    };
}

pub fn packForTemplatePrefix(name: []const u8) ?struct { id: PackId, stem: []const u8 } {
    if (std.mem.startsWith(u8, name, "EquipFaces/list/")) {
        return .{ .id = .equipfaces_list_48x20, .stem = name["EquipFaces/list/".len..] };
    }
    if (std.mem.startsWith(u8, name, "equipfaces_cn/")) {
        return .{ .id = .equipfaces_cn_48x20, .stem = name["equipfaces_cn/".len..] };
    }
    if (std.mem.startsWith(u8, name, "NarrowFigures/")) {
        return .{ .id = .narrow_figures_48x20, .stem = name["NarrowFigures/".len..] };
    }
    return null;
}

pub fn stripServantFacePrefix(name: []const u8) ?[]const u8 {
    const prefix = "servant_face_cn/";
    if (std.mem.startsWith(u8, name, prefix)) return name[prefix.len..];
    return null;
}

pub fn recordBytes(dtype: DType, dim: usize) usize {
    return switch (dtype) {
        .f16 => dim * 2,
        .i8_scaled => 4 + dim,
    };
}

pub fn hashPayload(bytes: []const u8) u64 {
    return std.hash.Wyhash.hash(0x4147_4645_4154_3031, bytes);
}

pub fn writeHeader(buf: *[header_size]u8, dtype: DType, dim: u32, count: u32, payload_hash: u64) void {
    @memcpy(buf[0..8], magic);
    std.mem.writeInt(u16, buf[8..10], format_version, .little);
    std.mem.writeInt(u16, buf[10..12], @intFromEnum(dtype), .little);
    std.mem.writeInt(u32, buf[12..16], dim, .little);
    std.mem.writeInt(u32, buf[16..20], count, .little);
    std.mem.writeInt(u32, buf[20..24], 0, .little);
    std.mem.writeInt(u64, buf[24..32], payload_hash, .little);
}

pub const Header = struct {
    dtype: DType,
    dim: usize,
    count: usize,
    payload_hash: u64,
};

pub fn parseHeader(buf: []const u8) ?Header {
    if (buf.len < header_size) return null;
    if (!std.mem.eql(u8, buf[0..8], magic)) return null;
    const ver = std.mem.readInt(u16, buf[8..10], .little);
    if (ver != format_version) return null;
    const dt_raw = std.mem.readInt(u16, buf[10..12], .little);
    const dtype: DType = switch (dt_raw) {
        1 => .f16,
        2 => .i8_scaled,
        else => return null,
    };
    const dim = std.mem.readInt(u32, buf[12..16], .little);
    const count = std.mem.readInt(u32, buf[16..20], .little);
    if (dim == 0 or dim > 65536) return null;
    const payload_hash = std.mem.readInt(u64, buf[24..32], .little);
    return .{
        .dtype = dtype,
        .dim = dim,
        .count = count,
        .payload_hash = payload_hash,
    };
}

/// 量化单个 L2 归一化特征向量（i8 对称量化 + f32 scale）。
pub fn encodeI8Scaled(src: []const f32, dst: []u8) f32 {
    std.debug.assert(dst.len == 4 + src.len);
    var max_abs: f32 = 0;
    for (src) |v| {
        const a = @abs(v);
        if (a > max_abs) max_abs = a;
    }
    const scale: f32 = if (max_abs > 1e-12) max_abs / 127.0 else 1.0;
    const inv: f32 = 1.0 / scale;
    const scale_bits: u32 = @bitCast(scale);
    std.mem.writeInt(u32, dst[0..4], scale_bits, .little);
    for (src, 0..) |v, i| {
        const q = std.math.clamp(@round(v * inv), -127.0, 127.0);
        const qi: i8 = @intFromFloat(q);
        dst[4 + i] = @bitCast(qi);
    }
    return scale;
}

/// 编码单个特征向量为 f16（当 i8 量化误差超出阈值时使用）。
pub fn encodeF16(src: []const f32, dst: []u8) void {
    std.debug.assert(dst.len == src.len * 2);
    for (src, 0..) |v, i| {
        const h: f16 = @floatCast(v);
        const bits: u16 = @bitCast(h);
        std.mem.writeInt(u16, dst[i * 2 ..][0..2], bits, .little);
    }
}

pub fn decodeRecord(dtype: DType, raw: []const u8, out: []f32) void {
    switch (dtype) {
        .f16 => {
            for (out, 0..) |*dst, i| {
                const bits = std.mem.readInt(u16, raw[i * 2 ..][0..2], .little);
                const h: f16 = @bitCast(bits);
                dst.* = @floatCast(h);
            }
        },
        .i8_scaled => {
            const scale_bits = std.mem.readInt(u32, raw[0..4], .little);
            const scale: f32 = @bitCast(scale_bits);
            for (out, 0..) |*dst, i| {
                const qi: i8 = @bitCast(raw[4 + i]);
                dst.* = @as(f32, @floatFromInt(qi)) * scale;
            }
        },
    }
}

pub const LoadedPack = struct {
    raw: []u8,
    dtype: DType,
    dim: usize,
    count: usize,
    keys: [][]const u8,
    data_offset: usize,
    rec_bytes: usize,
    source_is_override: bool,

    pub fn deinit(self: *LoadedPack, alloc: std.mem.Allocator) void {
        if (self.keys.len > 0) alloc.free(self.keys);
        if (self.raw.len > 0) alloc.free(self.raw);
        self.* = undefined;
    }

    pub fn parseOwned(alloc: std.mem.Allocator, raw: []u8, is_override: bool) !LoadedPack {
        const hdr = parseHeader(raw) orelse return error.InvalidFeaturePackHeader;
        const payload = raw[header_size..];
        if (hashPayload(payload) != hdr.payload_hash) return error.FeaturePackChecksumMismatch;
        const keys = try alloc.alloc([]const u8, hdr.count);
        errdefer alloc.free(keys);

        var pos: usize = header_size;
        for (0..hdr.count) |i| {
            if (pos + 2 > raw.len) return error.InvalidFeaturePackIndex;
            const klen = std.mem.readInt(u16, raw[pos..][0..2], .little);
            pos += 2;
            if (pos + klen > raw.len) return error.InvalidFeaturePackIndex;
            keys[i] = raw[pos .. pos + klen];
            pos += klen;
            if (i > 0 and std.mem.order(u8, keys[i - 1], keys[i]) != .lt) return error.InvalidFeaturePackIndex;
        }
        const rec_bytes = recordBytes(hdr.dtype, hdr.dim);
        const need = std.math.mul(usize, hdr.count, rec_bytes) catch return error.InvalidFeaturePackIndex;
        if (pos + need != raw.len) return error.InvalidFeaturePackSize;

        return .{
            .raw = raw,
            .dtype = hdr.dtype,
            .dim = hdr.dim,
            .count = hdr.count,
            .keys = keys,
            .data_offset = pos,
            .rec_bytes = rec_bytes,
            .source_is_override = is_override,
        };
    }

    pub fn findIndex(self: *const LoadedPack, key: []const u8) ?usize {
        var lo: usize = 0;
        var hi: usize = self.keys.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const ord = std.mem.order(u8, self.keys[mid], key);
            switch (ord) {
                .eq => return mid,
                .lt => lo = mid + 1,
                .gt => hi = mid,
            }
        }
        return null;
    }

    pub fn readVector(self: *const LoadedPack, idx: usize, out: []f32) bool {
        if (idx >= self.count or out.len < self.dim) return false;
        const off = self.data_offset + idx * self.rec_bytes;
        decodeRecord(self.dtype, self.raw[off .. off + self.rec_bytes], out[0..self.dim]);
        return true;
    }

    pub fn lookupInto(self: *const LoadedPack, key: []const u8, out: []f32) bool {
        const idx = self.findIndex(key) orelse return false;
        return self.readVector(idx, out);
    }
};

// ---------------------------------------------------------------------------
// 进程级懒加载缓存（热更新 via invalidateAll）
// ---------------------------------------------------------------------------

const Slot = struct {
    attempted: bool = false,
    pack: ?LoadedPack = null,
};

var g_mutex: std.Io.Mutex = .init;
var g_slots: [pack_count]Slot = @splat(.{});
var g_bound_templates_dir: []u8 = &.{};
var g_generation = std.atomic.Value(u64).init(1);

fn clearLocked() void {
    const alloc = std.heap.smp_allocator;
    for (&g_slots) |*s| {
        if (s.pack) |*p| p.deinit(alloc);
        s.* = .{};
    }
}

pub fn generation() u64 {
    return g_generation.load(.acquire);
}

/// 供 `reload_templates` / `templates_reload_hook` 调用：释放全部已加载 `.bin`，
/// 下次识别自动按「热更层 → 内置层」重新加载最新文件。
pub fn invalidateAll(io: std.Io) void {
    g_mutex.lockUncancelable(io);
    defer g_mutex.unlock(io);
    clearLocked();
    _ = g_generation.fetchAdd(1, .release);
}

fn readPackFile(io: std.Io, alloc: std.mem.Allocator, path: []const u8) ?[]u8 {
    const buf = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(256 * 1024 * 1024)) catch |err| {
        if (err != error.FileNotFound) {
            std.log.warn("feature_pack: failed to read {s}: {s}", .{ path, @errorName(err) });
        }
        return null;
    };
    if (buf.len < header_size) {
        std.log.warn("feature_pack: truncated pack {s} ({d}B)", .{ path, buf.len });
        alloc.free(buf);
        return null;
    }
    return buf;
}

fn tryParseLogged(alloc: std.mem.Allocator, path: []const u8, raw: []u8, is_override: bool) ?LoadedPack {
    return LoadedPack.parseOwned(alloc, raw, is_override) catch |err| {
        std.log.warn("feature_pack: invalid pack {s}: {s}", .{ path, @errorName(err) });
        alloc.free(raw);
        return null;
    };
}

fn loadPackLocked(io: std.Io, templates_dir: []const u8, id: PackId) ?*const LoadedPack {
    const idx = @intFromEnum(id);
    const alloc = std.heap.smp_allocator;
    if (!std.mem.eql(u8, g_bound_templates_dir, templates_dir)) {
        clearLocked();
        if (g_bound_templates_dir.len > 0) alloc.free(g_bound_templates_dir);
        g_bound_templates_dir = alloc.dupe(u8, templates_dir) catch &.{};
    }
    if (g_slots[idx].attempted) {
        return if (g_slots[idx].pack) |*p| p else null;
    }
    g_slots[idx].attempted = true;

    const fname = packFilename(id);

    // 1. 优先尝试热更层：<安装目录>\features\<fname>
    if (app_paths.dataDirAlloc(io, alloc)) |dir| {
        defer alloc.free(dir);
        if (std.fs.path.join(alloc, &.{ dir, "features", fname })) |ov_path| {
            defer alloc.free(ov_path);
            if (readPackFile(io, alloc, ov_path)) |raw| {
                if (tryParseLogged(alloc, ov_path, raw, true)) |p| {
                    g_slots[idx].pack = p;
                    return if (g_slots[idx].pack) |*ref| ref else null;
                }
            }
        } else |_| {}
    } else |_| {}

    // 2. 回退内置层：<templates_dir>/../features/<fname>
    const parent = std.fs.path.dirname(templates_dir) orelse ".";
    const base_path = std.fs.path.join(alloc, &.{ parent, "features", fname }) catch return null;
    defer alloc.free(base_path);
    const raw = readPackFile(io, alloc, base_path) orelse return null;
    if (tryParseLogged(alloc, base_path, raw, false)) |p| {
        g_slots[idx].pack = p;
        return if (g_slots[idx].pack) |*ref| ref else null;
    }
    return null;
}

/// 按模板茎名（如 `"f_7040003"`）从特征库查找并解码进 `out`。
/// 命中返回 true；包缺失、校验失败或未收录该茎名返回 false（调用方决定是否回退 PNG）。
pub fn lookupInto(io: std.Io, templates_dir: []const u8, id: PackId, stem: []const u8, out: []f32) bool {
    if (stem.len == 0 or templates_dir.len == 0) return false;
    g_mutex.lockUncancelable(io);
    defer g_mutex.unlock(io);
    const p = loadPackLocked(io, templates_dir, id) orelse return false;
    if (p.dim > out.len) return false;
    return p.lookupInto(stem, out);
}

/// 仅检查特征包是否可加载（不读取记录）；用于选择 bin 优先路径或开发态 raw 回退。
pub fn hasPack(io: std.Io, templates_dir: []const u8, id: PackId) bool {
    if (templates_dir.len == 0) return false;
    g_mutex.lockUncancelable(io);
    defer g_mutex.unlock(io);
    return loadPackLocked(io, templates_dir, id) != null;
}

/// 去掉可能携带的 `.png` / `.jpg` 后缀（大小写不敏感），便于与 `.bin` 键表对齐。
pub fn normalizeStem(stem: []const u8) []const u8 {
    if (stem.len >= 5 and std.ascii.eqlIgnoreCase(stem[stem.len - 5 ..], ".webp")) {
        return stem[0 .. stem.len - 5];
    }
    if (stem.len >= 4) {
        const ext = stem[stem.len - 4 ..];
        if (std.ascii.eqlIgnoreCase(ext, ".png") or std.ascii.eqlIgnoreCase(ext, ".jpg")) {
            return stem[0 .. stem.len - 4];
        }
    }
    return stem;
}
