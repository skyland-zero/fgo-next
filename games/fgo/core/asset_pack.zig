//! 单文件二进制索引包（AGPAK01 v2）按需读取与热更新管理。
//!
//! 打包范围：
//!   - `catalog_images.bin`（基础展示包）：
//!       - `servant_card/<id>`   ：默认卡面（games/fgo/cards/*.jpg -> WebP 360x509, q65 m6）
//!       - `equip/<id>`          ：第 1 阶段礼装（equipfaces_cn -> JPEG 150x68, q92 4:4:4，展示 + 运行期 CE 模板）
//!       - `equip_list/<stem>`   ：礼装选择列表原图（EquipFaces/list -> PNG 147x56 原样无损，task_scan 特征/复核）
//!       - `face/<stem>`         ：全部灵基/灵衣头像模板（servant_face_cn -> JPEG 128x128, q92 4:4:4，展示 + 运行期 SQDIFF；`servant/<id>` API 自动回查）
//!       - `mystic_code/<stem>`  ：御主礼装图标（mystic_codes_cn -> PNG 原样无损）
//!       - `map_atlas/<stem>`    ：章节地图底图（map/atlas/*.png -> JPEG 673x418, q92 4:4:4，nav_atlas 相机定位）
//!     （运行期模板必须选 stb_image 可解码的 JPEG/PNG；不能存 WebP。）
//!   - `servant_cards_extra.bin`（全灵基差分扩展包，去重去掉已含默认卡面）：
//!       - `card/<stem>`         ：其余灵基/灵衣卡面（servant_card_cn/*.jpg -> WebP 360x509, q65 m6）
//!   - `servant_eye_strip_68x28.bin`（从者眼带填充裁剪包）：
//!       - `<stem>`              ：68x28（1px padding）raw RGB（5712B/张，无损零解码，供现算 r0/r1/r2/coarse）
//!   - `equip_cards_{5,4,3}.bin`（按星级拆分的礼装卡面可选扩展包，不含 1/2 星）：
//!       - `equip_card/<id>`     ：礼装完整卡面（equip_card_cn/<r>/*.webp -> WebP 360x615, q65 m6，源图 512x875）
//!       - `__meta__`            ：包内礼装中文名/图鉴号/分类 JSON（供卡面欣赏离线合并展示）
//!
//! v2 内存与并发设计：
//!   - 仅常驻 32B 头 + 排序索引表（合计约 130KB），不整包读入堆内存；
//!   - 单条查询在解锁后打开文件做 `readPositionalAll`（核验 size/mtime 防热替换竞态），
//!     不长期持有 Windows 文件句柄，原子 rename 覆盖永不报占用错误；
//!   - 双层懒加载：`<安装目录>\features\<file>`（热更优先）
//!     -> `<templates_dir>/../features/<file>`（内置）。

const std = @import("std");
const app_paths = @import("neo_fgo").app_paths;

pub const magic = "AGPAK01\x00";
pub const format_version: u16 = 2;
pub const header_size: usize = 32;

pub const MimeId = enum(u8) {
    webp = 1,
    png = 2,
    jpeg = 3,
    raw_rgb = 4,
    json = 5,

    pub fn contentType(self: MimeId) []const u8 {
        return switch (self) {
            .webp => "image/webp",
            .png => "image/png",
            .jpeg => "image/jpeg",
            .raw_rgb => "application/octet-stream",
            .json => "application/json",
        };
    }
};

pub const PackId = enum(u8) {
    catalog_images = 0,
    servant_cards_extra = 1,
    servant_eye_strips = 2,
    equip_cards_5 = 3,
    equip_cards_4 = 4,
    equip_cards_3 = 5,
};

pub const pack_count: usize = 6;

pub fn packFilename(id: PackId) []const u8 {
    return switch (id) {
        .catalog_images => "catalog_images.bin",
        .servant_cards_extra => "servant_cards_extra.bin",
        .servant_eye_strips => "servant_eye_strip_68x28.bin",
        .equip_cards_5 => "equip_cards_5.bin",
        .equip_cards_4 => "equip_cards_4.bin",
        .equip_cards_3 => "equip_cards_3.bin",
    };
}

pub fn hashPayload(bytes: []const u8) u64 {
    return std.hash.Wyhash.hash(0x4147_5041_4B30_3200, bytes);
}

pub fn hashIndex32(index_bytes: []const u8) u32 {
    return @truncate(std.hash.Wyhash.hash(0x4147_4944_5830_3200, index_bytes));
}

pub fn writeHeader(buf: *[header_size]u8, count: u32, index_hash: u32, index_bytes: u32, payload_hash: u64) void {
    @memcpy(buf[0..8], magic);
    std.mem.writeInt(u16, buf[8..10], format_version, .little);
    std.mem.writeInt(u16, buf[10..12], 0, .little);
    std.mem.writeInt(u32, buf[12..16], count, .little);
    std.mem.writeInt(u32, buf[16..20], index_hash, .little);
    std.mem.writeInt(u32, buf[20..24], index_bytes, .little);
    std.mem.writeInt(u64, buf[24..32], payload_hash, .little);
}

pub const Header = struct {
    count: usize,
    index_hash: u32,
    index_bytes: usize,
    payload_hash: u64,
};

pub fn parseHeader(buf: []const u8) ?Header {
    if (buf.len < header_size) return null;
    if (!std.mem.eql(u8, buf[0..8], magic)) return null;
    const ver = std.mem.readInt(u16, buf[8..10], .little);
    if (ver != format_version) return null;
    const count = std.mem.readInt(u32, buf[12..16], .little);
    const index_hash = std.mem.readInt(u32, buf[16..20], .little);
    const index_bytes = std.mem.readInt(u32, buf[20..24], .little);
    const payload_hash = std.mem.readInt(u64, buf[24..32], .little);
    return .{
        .count = count,
        .index_hash = index_hash,
        .index_bytes = index_bytes,
        .payload_hash = payload_hash,
    };
}

pub const IndexEntry = struct {
    key: []const u8,
    mime: MimeId,
    offset: u32,
    len: u32,
};

pub const LoadedIndex = struct {
    path: []u8,
    file_size: u64,
    mtime_ns: i96,
    index_buf: []u8,
    entries: []IndexEntry,
    data_offset: usize,
    payload_hash: u64,
    source_is_override: bool,

    pub fn deinit(self: *LoadedIndex, alloc: std.mem.Allocator) void {
        if (self.entries.len > 0) alloc.free(self.entries);
        if (self.index_buf.len > 0) alloc.free(self.index_buf);
        if (self.path.len > 0) alloc.free(self.path);
        self.* = undefined;
    }

    pub fn openFile(alloc: std.mem.Allocator, io: std.Io, path: []const u8, is_override: bool) !LoadedIndex {
        const file = try std.Io.Dir.cwd().openFile(io, path, .{});
        defer file.close(io);
        const st = try file.stat(io);
        if (st.size < header_size or st.size > 512 * 1024 * 1024) return error.InvalidAssetPackSize;

        var hdr_buf: [header_size]u8 = undefined;
        const hgot = try file.readPositionalAll(io, &hdr_buf, 0);
        if (hgot != header_size) return error.InvalidAssetPackHeader;
        const hdr = parseHeader(&hdr_buf) orelse return error.InvalidAssetPackHeader;
        const data_offset = std.math.add(usize, header_size, hdr.index_bytes) catch return error.InvalidAssetPackSize;
        if (@as(u64, data_offset) > st.size) return error.InvalidAssetPackSize;

        const index_buf = try alloc.alloc(u8, hdr.index_bytes);
        errdefer alloc.free(index_buf);
        if (hdr.index_bytes > 0) {
            const igot = try file.readPositionalAll(io, index_buf, header_size);
            if (igot != hdr.index_bytes) return error.InvalidAssetPackIndex;
        }
        if (hashIndex32(index_buf) != hdr.index_hash) return error.AssetPackChecksumMismatch;

        const data_len: u64 = st.size - @as(u64, data_offset);
        const entries = try alloc.alloc(IndexEntry, hdr.count);
        errdefer alloc.free(entries);

        var pos: usize = 0;
        for (0..hdr.count) |i| {
            if (pos + 2 > index_buf.len) return error.InvalidAssetPackIndex;
            const klen = std.mem.readInt(u16, index_buf[pos..][0..2], .little);
            pos += 2;
            if (pos + klen + 10 > index_buf.len) return error.InvalidAssetPackIndex;
            const key = index_buf[pos .. pos + klen];
            pos += klen;
            const mime: MimeId = switch (index_buf[pos]) {
                1 => .webp,
                2 => .png,
                3 => .jpeg,
                4 => .raw_rgb,
                5 => .json,
                else => return error.InvalidAssetPackMime,
            };
            pos += 2; // mime_id + pad
            const rel_off = std.mem.readInt(u32, index_buf[pos..][0..4], .little);
            pos += 4;
            const item_len = std.mem.readInt(u32, index_buf[pos..][0..4], .little);
            pos += 4;
            if (@as(u64, rel_off) + @as(u64, item_len) > data_len) return error.InvalidAssetPackSize;
            if (i > 0 and std.mem.order(u8, entries[i - 1].key, key) != .lt) return error.InvalidAssetPackIndex;
            entries[i] = .{
                .key = key,
                .mime = mime,
                .offset = rel_off,
                .len = item_len,
            };
        }
        if (pos != index_buf.len) return error.InvalidAssetPackIndex;

        const path_copy = try alloc.dupe(u8, path);
        errdefer alloc.free(path_copy);

        return .{
            .path = path_copy,
            .file_size = st.size,
            .mtime_ns = st.mtime.toNanoseconds(),
            .index_buf = index_buf,
            .entries = entries,
            .data_offset = data_offset,
            .payload_hash = hdr.payload_hash,
            .source_is_override = is_override,
        };
    }

    pub fn findIndex(self: *const LoadedIndex, key: []const u8) ?usize {
        var lo: usize = 0;
        var hi: usize = self.entries.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const ord = std.mem.order(u8, self.entries[mid].key, key);
            switch (ord) {
                .eq => return mid,
                .lt => lo = mid + 1,
                .gt => hi = mid,
            }
        }
        return null;
    }

    pub fn readEntryOwned(self: *const LoadedIndex, alloc: std.mem.Allocator, io: std.Io, idx: usize) ![]u8 {
        const e = self.entries[idx];
        const abs_off: u64 = @as(u64, self.data_offset) + @as(u64, e.offset);
        return readRangeChecked(alloc, io, self.path, self.file_size, self.mtime_ns, abs_off, e.len);
    }
};

fn readRangeChecked(
    alloc: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
    expected_size: u64,
    expected_mtime_ns: i96,
    abs_off: u64,
    len: usize,
) ![]u8 {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    const st = try file.stat(io);
    if (st.size != expected_size or st.mtime.toNanoseconds() != expected_mtime_ns) {
        return error.AssetPackModified;
    }
    const buf = try alloc.alloc(u8, len);
    errdefer alloc.free(buf);
    if (len > 0) {
        const got = try file.readPositionalAll(io, buf, abs_off);
        if (got != len) return error.UnexpectedEof;
    }
    return buf;
}

pub const OwnedAsset = struct {
    bytes: []u8,
    mime: []const u8,
    mime_id: MimeId,
};

// ---------------------------------------------------------------------------
// 进程级懒加载索引缓存（热更新 via invalidateAll）
// ---------------------------------------------------------------------------

const Slot = struct {
    attempted: bool = false,
    pack: ?LoadedIndex = null,
};

var g_mutex: std.Io.Mutex = .init;
var g_slots: [pack_count]Slot = @splat(.{});
var g_bound_templates_dir: []u8 = &.{};

fn clearLocked() void {
    const alloc = std.heap.smp_allocator;
    for (&g_slots) |*s| {
        if (s.pack) |*p| p.deinit(alloc);
        s.* = .{};
    }
}

/// 供 `reload_templates` / `templates_reload_hook` 调用：释放索引缓存，
/// 下次请求自动按「热更层 -> 内置层」重新加载最新 `.bin`。
pub fn invalidateAll(io: std.Io) void {
    g_mutex.lockUncancelable(io);
    defer g_mutex.unlock(io);
    clearLocked();
}

fn tryOpenLogged(alloc: std.mem.Allocator, io: std.Io, path: []const u8, is_override: bool) ?LoadedIndex {
    return LoadedIndex.openFile(alloc, io, path, is_override) catch |err| {
        if (err != error.FileNotFound) {
            std.log.warn("asset_pack: failed to load {s}: {s}", .{ path, @errorName(err) });
        }
        return null;
    };
}

fn loadIndexLocked(io: std.Io, templates_dir: []const u8, id: PackId) ?*const LoadedIndex {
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
            if (tryOpenLogged(alloc, io, ov_path, true)) |p| {
                g_slots[idx].pack = p;
                return if (g_slots[idx].pack) |*ref| ref else null;
            }
        } else |_| {}
    } else |_| {}

    // 2. 回退内置层：<templates_dir>/../features/<fname>
    const parent = std.fs.path.dirname(templates_dir) orelse ".";
    const base_path = std.fs.path.join(alloc, &.{ parent, "features", fname }) catch return null;
    defer alloc.free(base_path);
    if (tryOpenLogged(alloc, io, base_path, false)) |p| {
        g_slots[idx].pack = p;
        return if (g_slots[idx].pack) |*ref| ref else null;
    }
    return null;
}

pub const PackInfo = struct {
    file_size: u64,
    entry_count: usize,
    has_meta: bool,
    source_is_override: bool,
    payload_hash: u64,
};

/// 查询某索引包的本地加载状态（懒加载索引，不做载荷读盘）。
pub fn packInfo(io: std.Io, templates_dir: []const u8, id: PackId) ?PackInfo {
    if (templates_dir.len == 0) return null;
    g_mutex.lockUncancelable(io);
    defer g_mutex.unlock(io);
    const p = loadIndexLocked(io, templates_dir, id) orelse return null;
    return .{
        .file_size = p.file_size,
        .entry_count = p.entries.len,
        .has_meta = p.findIndex("__meta__") != null,
        .source_is_override = p.source_is_override,
        .payload_hash = p.payload_hash,
    };
}

/// 仅查进程内排序索引表判断键是否存在（懒加载索引，不做单条载荷读盘）。
pub fn hasKey(
    io: std.Io,
    templates_dir: []const u8,
    id: PackId,
    key: []const u8,
) bool {
    if (key.len == 0 or templates_dir.len == 0) return false;
    g_mutex.lockUncancelable(io);
    defer g_mutex.unlock(io);
    const p = loadIndexLocked(io, templates_dir, id) orelse return false;
    return p.findIndex(key) != null;
}

/// 按键名查询并按需从磁盘读取单条编码字节（锁外读盘，无长句柄占用）。
/// 遇到文件被热替换（AssetPackModified）时自动失效该槽并重试一次。
pub fn lookupOwned(
    alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    id: PackId,
    key: []const u8,
) ?OwnedAsset {
    if (key.len == 0 or templates_dir.len == 0) return null;

    var attempt: usize = 0;
    while (attempt < 2) : (attempt += 1) {
        var path_buf: [1024]u8 = undefined;
        var path_heap: ?[]u8 = null;
        defer if (path_heap) |ph| alloc.free(ph);
        var path_slice: []const u8 = "";
        var expected_size: u64 = 0;
        var expected_mtime: i96 = 0;
        var abs_off: u64 = 0;
        var item_len: usize = 0;
        var mime_id: MimeId = .webp;
        var mime: []const u8 = "";

        {
            g_mutex.lockUncancelable(io);
            defer g_mutex.unlock(io);
            const p = loadIndexLocked(io, templates_dir, id) orelse return null;
            const idx = p.findIndex(key) orelse return null;
            const e = p.entries[idx];
            if (p.path.len <= path_buf.len) {
                @memcpy(path_buf[0..p.path.len], p.path);
                path_slice = path_buf[0..p.path.len];
            } else {
                path_heap = alloc.dupe(u8, p.path) catch return null;
                path_slice = path_heap.?;
            }
            expected_size = p.file_size;
            expected_mtime = p.mtime_ns;
            abs_off = @as(u64, p.data_offset) + @as(u64, e.offset);
            item_len = e.len;
            mime_id = e.mime;
            mime = e.mime.contentType();
        }

        const bytes = readRangeChecked(alloc, io, path_slice, expected_size, expected_mtime, abs_off, item_len) catch |err| {
            if (err == error.AssetPackModified and attempt == 0) {
                g_mutex.lockUncancelable(io);
                const slot = &g_slots[@intFromEnum(id)];
                if (slot.pack) |*cur| {
                    if (cur.file_size == expected_size and cur.mtime_ns == expected_mtime) {
                        cur.deinit(std.heap.smp_allocator);
                        slot.* = .{};
                    }
                }
                g_mutex.unlock(io);
                continue;
            }
            return null;
        };
        return .{
            .bytes = bytes,
            .mime = mime,
            .mime_id = mime_id,
        };
    }
    return null;
}
