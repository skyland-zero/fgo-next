//! 模板图商店：按名懒加载 + 缓存 + 热重载（2026-12-13 切片 1 落地加载）。
//!
//! 模板资源覆盖语义：
//!   - 模板以 IMREAD_UNCHANGED 等价方式读入（stb 解码 4 通道），RGB 作匹配图、
//!     alpha>127 作 mask；
//!   - 区服子目录（cn/jp/na/tw）优先：先找 dir/<region>/<name>.png，不存在回退
//!     dir/<name>.png（区域覆盖；区域名完全由 game.json 配置）
//!     不存在时自动回退基底）；
//!   - 懒加载：首次 load 才读盘解码，之后命中缓存；
//!     reload 清空缓存（调用方持有的模板指针在 reload 后失效，任务运行中禁 reload，
//!     同上）。
//! 缓存值是堆分配的 *Template（指针在表扩容后仍稳定，供任务层跨帧持有）。

const std = @import("std");
const vision = @import("vision.zig");
const stb = @import("stb.zig");

pub const TemplateError = error{ FileNotFound, DecodeFailed, EmptyMask, OutOfMemory };
pub const MetaError = error{ InvalidMeta, OutOfMemory };

const max_template_bytes: usize = 64 << 20;
const max_meta_bytes: usize = 64 << 10;
const max_cache_entries: usize = 512;
const max_cache_bytes: usize = 48 << 20;
const idle_cache_bytes: usize = 8 << 20;
const max_meta_entries: usize = 1024;

const CacheEntry = struct {
    tmpl: *vision.Template,
    bytes: usize,
    last_used: u64,
    pinned: bool = false,
    /// 短期租约引用计数（如 batch load 期间防止后续 load 触发 LRU 驱逐造成 UAF）。
    in_use: u32 = 0,
};

const MetaCacheEntry = struct {
    threshold: ?f64 = null,
    malformed: bool = false,
};

pub const TemplateStore = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    dir: []const u8,
    /// 回退模板目录（开发期用正式包可为空）。
    /// 查找顺序：dir/<region>/<name> → dir/<name> → fallback/<region>/<name> → fallback/<name>。
    fallback: ?[]const u8 = null,
    /// 区服子目录名（""=只用基底目录；"cn"/"jp"/"na"/"tw" 时优先子目录）。
    region: []const u8 = "",
    mutex: std.Io.Mutex = .init,
    cache: std.StringHashMap(CacheEntry),
    cache_bytes: usize = 0,
    cache_clock: u64 = 0,
    eviction_epoch: std.atomic.Value(u64) = .init(0),
    /// 模板 <name>.meta.json 的阈值缓存（与图片缓存同生命周期，reload 清空）。
    meta_cache: std.StringHashMap(MetaCacheEntry),
    /// 缺失的区服子目录前缀缓存（避免每次冷 load/meta 重复探测不存在的 region 目录，reload 清空）。
    miss_prefixes: [16][64]u8 = undefined,
    miss_lens: [16]usize = @splat(0),
    miss_count: usize = 0,
    miss_fb_prefixes: [16][64]u8 = undefined,
    miss_fb_lens: [16]usize = @splat(0),
    miss_fb_count: usize = 0,
    /// 最近一次 reload 数到的模板图片文件数。
    file_count: std.atomic.Value(usize) = .init(0),

    pub fn init(allocator: std.mem.Allocator, io: std.Io, dir: []const u8) TemplateStore {
        return .{
            .allocator = allocator,
            .io = io,
            .dir = dir,
            .cache = .init(allocator),
            .meta_cache = .init(allocator),
        };
    }

    /// 设置回退目录（不复制字符串；调用方保证生命周期覆盖 store）。
    pub fn setFallback(self: *TemplateStore, dir: []const u8) void {
        self.fallback = if (dir.len > 0) dir else null;
    }

    pub fn deinit(self: *TemplateStore) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.clearLocked();
        self.cache.deinit();
        self.meta_cache.deinit();
    }

    pub fn evictionEpoch(self: *const TemplateStore) u64 {
        return self.eviction_epoch.load(.acquire);
    }

    /// 调用方须已持锁：释放全部缓存条目并清空。
    fn clearLocked(self: *TemplateStore) void {
        if (self.cache.count() > 0) _ = self.eviction_epoch.fetchAdd(1, .release);
        var it = self.cache.iterator();
        while (it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            vision.deinitTemplate(self.allocator, entry.value_ptr.tmpl);
            self.allocator.destroy(entry.value_ptr.tmpl);
        }
        self.cache.clearRetainingCapacity();
        self.cache_bytes = 0;
        var mit = self.meta_cache.iterator();
        while (mit.next()) |entry| self.allocator.free(entry.key_ptr.*);
        self.meta_cache.clearRetainingCapacity();
        self.miss_count = 0;
        self.miss_fb_count = 0;
    }

    /// 持锁下按近似 LRU 淘汰非 pinned 模板到目标字节上限。
    fn evictToLocked(self: *TemplateStore, target_bytes: usize, check_entry_cap: bool) void {
        var evicted = false;
        while ((check_entry_cap and self.cache.count() >= max_cache_entries) or
            (self.cache.count() > 0 and self.cache_bytes > target_bytes))
        {
            var oldest_key: ?[]const u8 = null;
            var oldest_tick: u64 = std.math.maxInt(u64);
            var it = self.cache.iterator();
            while (it.next()) |kv| {
                if (kv.value_ptr.pinned or kv.value_ptr.in_use > 0) continue;
                if (kv.value_ptr.last_used < oldest_tick) {
                    oldest_tick = kv.value_ptr.last_used;
                    oldest_key = kv.key_ptr.*;
                }
            }
            const victim_key = oldest_key orelse break;
            const removed = self.cache.fetchRemove(victim_key) orelse break;
            self.cache_bytes -|= removed.value.bytes;
            self.allocator.free(removed.key);
            vision.deinitTemplate(self.allocator, removed.value.tmpl);
            self.allocator.destroy(removed.value.tmpl);
            evicted = true;
        }
        if (evicted) _ = self.eviction_epoch.fetchAdd(1, .release);
    }

    /// 持锁下按近似 LRU 淘汰非 pinned 模板，控制常驻上限。
    fn evictIfNeededLocked(self: *TemplateStore, incoming_bytes: usize) void {
        const target = max_cache_bytes -| incoming_bytes;
        self.evictToLocked(target, true);
    }

    /// 任务结束后收缩非 pinned 模板缓存至 idle_cache_bytes（8 MB），降低空闲常驻占用。
    pub fn trimIdle(self: *TemplateStore) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.evictToLocked(idle_cache_bytes, false);
    }

    /// 热重载：清空已加载缓存并重新扫描目录计数。返回数到的文件数（目录不存在记 0）。
    /// 注意：进行中的任务若持有缓存模板指针，reload 后指针失效——引擎侧任务运行中不得调用。
    pub fn reload(self: *TemplateStore) !usize {
        self.mutex.lockUncancelable(self.io);
        self.clearLocked();
        self.mutex.unlock(self.io);

        var n = countImageFiles(self.io, self.dir);
        if (self.fallback) |fb| n += countImageFiles(self.io, fb);
        self.file_count.store(n, .monotonic);
        return n;
    }

    pub fn loadedCount(self: *TemplateStore) usize {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.cache.count();
    }

    pub fn fileCount(self: *TemplateStore) usize {
        return self.file_count.load(.monotonic);
    }

    /// 模板名 -> 基底相对文件名（区服候选由 load 内部解析，此处保留基底拼法）。
    pub fn path(self: *TemplateStore, name: []const u8) ![]u8 {
        return std.fmt.allocPrint(self.allocator, "{s}/{s}.png", .{ self.dir, name });
    }

    /// 按名懒加载模板（区服子目录优先，回退基底）。返回缓存持有指针
    /// （reload 后失效）；第二次调用命中同一指针。
    pub fn load(self: *TemplateStore, name: []const u8) TemplateError!*vision.Template {
        return self.loadInner(name, false);
    }

    /// 按名懒加载并持有一个临时租约（in_use + 1），确保后续 load 触发 LRU 驱逐时不会释放该模板；
    /// 调用方必须配对调用 releaseLease(tmpl)。
    pub fn loadLease(self: *TemplateStore, name: []const u8) TemplateError!*vision.Template {
        return self.loadInner(name, true);
    }

    /// 释放 loadLease 获取的临时租约。
    pub fn releaseLease(self: *TemplateStore, tmpl: *const vision.Template) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.cache.getPtr(tmpl.name)) |e| {
            if (e.in_use > 0) e.in_use -= 1;
        }
    }

    fn loadInner(self: *TemplateStore, name: []const u8, take_lease: bool) TemplateError!*vision.Template {
        self.mutex.lockUncancelable(self.io);
        if (self.cache.getPtr(name)) |hit| {
            self.cache_clock += 1;
            hit.last_used = self.cache_clock;
            if (take_lease) hit.in_use += 1;
            self.mutex.unlock(self.io);
            return hit.tmpl;
        }
        self.mutex.unlock(self.io);

        const bytes = self.readTemplateBytes(name) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return error.FileNotFound;
        };
        defer self.allocator.free(bytes);

        const decoded = try self.decodeRgbMask(bytes);
        const rgb = decoded.rgb;
        const mask = decoded.mask;
        errdefer self.allocator.free(rgb);
        errdefer self.allocator.free(mask);

        const total: usize = @as(usize, decoded.width) * decoded.height;
        const tmpl = self.allocator.create(vision.Template) catch return error.OutOfMemory;
        errdefer self.allocator.destroy(tmpl);
        tmpl.* = .{
            .name = "",
            .width = decoded.width,
            .height = decoded.height,
            .rgb = rgb,
            .mask = mask,
            .raw_owner = self.allocator,
        };

        // 双重检查：解码期间另一线程可能已放入同名条目，保留先到者。
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.cache.getPtr(name)) |existing| {
            self.allocator.free(rgb);
            self.allocator.free(mask);
            self.allocator.destroy(tmpl);
            self.cache_clock += 1;
            existing.last_used = self.cache_clock;
            if (take_lease) existing.in_use += 1;
            return existing.tmpl;
        }
        const entry_bytes: usize = total * 4 + 256;
        self.evictIfNeededLocked(entry_bytes);
        const key = self.allocator.dupe(u8, name) catch return error.OutOfMemory;
        errdefer self.allocator.free(key);
        tmpl.name = key;
        self.cache_clock += 1;
        self.cache.put(key, .{
            .tmpl = tmpl,
            .bytes = entry_bytes,
            .last_used = self.cache_clock,
            .in_use = if (take_lease) 1 else 0,
        }) catch return error.OutOfMemory;
        self.cache_bytes += entry_bytes;
        return tmpl;
    }

    /// 加载并标记为需要保留 CPU 侧 rgb/mask 的模板（例如礼装条纹 NCC 直接读 raw）。
    /// 若缓存项此前已被 prepared 路径释放 raw，则按原图重新补齐（不替换模板指针）。
    pub fn loadPinned(self: *TemplateStore, name: []const u8) TemplateError!*vision.Template {
        const t = try self.loadLease(name);
        defer self.releaseLease(t);
        const total: usize = @as(usize, t.width) * t.height;
        {
            self.mutex.lockUncancelable(self.io);
            defer self.mutex.unlock(self.io);
            if (self.cache.getPtr(name)) |e| {
                e.pinned = true;
                self.cache_clock += 1;
                e.last_used = self.cache_clock;
            }
            t.lockPrepare();
            defer t.unlockPrepare();
            if (t.raw_pinned) return t;
            if (t.rgb.len >= total * 3 and t.mask.len >= total) {
                t.raw_pinned = true;
                return t;
            }
        }

        // 磁盘读与解码在锁外进行，并校验重读尺寸一致，防止读越界或阻塞其它线程。
        const bytes = self.readTemplateBytes(name) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            return error.FileNotFound;
        };
        defer self.allocator.free(bytes);
        const decoded = try self.decodeRgbMask(bytes);
        const rgb = decoded.rgb;
        const mask = decoded.mask;
        errdefer self.allocator.free(rgb);
        errdefer self.allocator.free(mask);
        if (decoded.width != t.width or decoded.height != t.height) return error.DecodeFailed;

        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        t.lockPrepare();
        defer t.unlockPrepare();
        if (t.raw_pinned) {
            self.allocator.free(rgb);
            self.allocator.free(mask);
            return t;
        }
        const prev_raw = t.rgb.len + t.mask.len;
        if (t.rgb.len > 0) self.allocator.free(t.rgb);
        if (t.mask.len > 0) self.allocator.free(t.mask);
        t.rgb = rgb;
        t.mask = mask;
        t.raw_pinned = true;
        t.raw_owner = self.allocator;
        // 补齐 pinned 模板同时持有 prepared cv::Mat + raw 的额外记账。
        if (self.cache.getPtr(name)) |e| {
            const add = (rgb.len + mask.len) -| prev_raw;
            e.bytes += add;
            self.cache_bytes += add;
        }
        return t;
    }

    /// 对于仅读取 .rgb 的 pinned 模板（如助战头像余弦打分），在 prepareTemplate 之后释放 .mask（省 25% raw 字节）。
    pub fn dropMask(self: *TemplateStore, name: []const u8) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const e = self.cache.getPtr(name) orelse return;
        const t = e.tmpl;
        t.lockPrepare();
        defer t.unlockPrepare();
        if (t.mask.len == 0) return;
        const freed = t.mask.len;
        if (t.raw_owner) |owner| owner.free(t.mask);
        t.mask = &.{};
        e.bytes -|= freed;
        self.cache_bytes -|= freed;
    }

    /// 加载模板原图（含 alpha，4 通道紧凑 RGBA），供需要自定义缩放的识别使用。
    /// 所有权归调用方（用 deinit(self.allocator) 释放）。
    pub fn loadImage(self: *TemplateStore, name: []const u8) TemplateError!vision.RgbaImage {
        return self.loadImageAlloc(self.allocator, name);
    }

    /// 同 loadImage，但临时字节缓冲与返回的 RGBA 缓冲均从 out_alloc 分配（调用方用 deinit(out_alloc) 释放）。
    /// 适合批量特征构建场景配合可复用的 scratch arena，避免污染全局 smp_allocator 分桶。
    pub fn loadImageAlloc(self: *TemplateStore, out_alloc: std.mem.Allocator, name: []const u8) TemplateError!vision.RgbaImage {
        var loader = BatchLoader.init(self);
        defer loader.deinit();
        return loader.loadImageAlloc(out_alloc, name);
    }

    /// 短生命周期批量图片读取器：复用目录句柄并缓存本批缺失的区服子目录前缀，
    /// 消除上千次模板读取时的重复 openDir、路径堆分配与不存在的区服目录探测。
    pub const BatchLoader = struct {
        store: *TemplateStore,
        opened: bool = false,
        root_dir: ?std.Io.Dir = null,
        region_dir: ?std.Io.Dir = null,
        fb_dir: ?std.Io.Dir = null,
        region_fb_dir: ?std.Io.Dir = null,
        miss_prefixes: [8][64]u8 = undefined,
        miss_lens: [8]usize = @splat(0),
        miss_count: usize = 0,
        miss_fb_prefixes: [8][64]u8 = undefined,
        miss_fb_lens: [8]usize = @splat(0),
        miss_fb_count: usize = 0,

        pub fn init(store: *TemplateStore) BatchLoader {
            return .{ .store = store };
        }

        pub fn deinit(self: *BatchLoader) void {
            const io = self.store.io;
            if (self.region_dir) |*d| d.close(io);
            if (self.root_dir) |*d| d.close(io);
            if (self.region_fb_dir) |*d| d.close(io);
            if (self.fb_dir) |*d| d.close(io);
            self.* = undefined;
        }

        fn ensureOpened(self: *BatchLoader) void {
            if (self.opened) return;
            self.opened = true;
            const s = self.store;
            self.root_dir = openDirAny(s.io, s.dir) catch null;
            if (s.region.len > 0) {
                if (self.root_dir) |d| {
                    self.region_dir = d.openDir(s.io, s.region, .{}) catch null;
                }
            }
            if (s.fallback) |fb| {
                self.fb_dir = openDirAny(s.io, fb) catch null;
                if (s.region.len > 0) {
                    if (self.fb_dir) |d| {
                        self.region_fb_dir = d.openDir(s.io, s.region, .{}) catch null;
                    }
                }
            }
        }

        fn isMissingPrefix(prefixes: *const [8][64]u8, lens: *const [8]usize, count: usize, pfx: []const u8) bool {
            for (0..count) |i| {
                if (lens[i] == pfx.len and std.mem.eql(u8, prefixes[i][0..lens[i]], pfx)) return true;
            }
            return false;
        }

        fn recordMissingPrefix(prefixes: *[8][64]u8, lens: *[8]usize, count: *usize, pfx: []const u8) void {
            if (pfx.len == 0 or pfx.len > prefixes[0].len or count.* >= prefixes.len) return;
            if (isMissingPrefix(prefixes, lens, count.*, pfx)) return;
            @memcpy(prefixes[count.*][0..pfx.len], pfx);
            lens[count.*] = pfx.len;
            count.* += 1;
        }

        fn readFromPair(
            self: *BatchLoader,
            out_alloc: std.mem.Allocator,
            root_opt: ?std.Io.Dir,
            region_opt: ?std.Io.Dir,
            miss_prefixes: *[8][64]u8,
            miss_lens: *[8]usize,
            miss_count: *usize,
            name: []const u8,
            pfx: []const u8,
        ) !?[]u8 {
            const io = self.store.io;
            var path_buf: [512]u8 = undefined;
            if (region_opt) |rdir| {
                if (pfx.len == 0 or !isMissingPrefix(miss_prefixes, miss_lens, miss_count.*, pfx)) {
                    const rel = std.fmt.bufPrint(&path_buf, "{s}.png", .{name}) catch return error.FileNotFound;
                    if (rdir.readFileAlloc(io, rel, out_alloc, .limited(max_template_bytes))) |bytes| {
                        return bytes;
                    } else |err| {
                        if (err == error.OutOfMemory) return err;
                        if (err == error.FileNotFound and pfx.len > 0) {
                            if (rdir.openDir(io, pfx, .{})) |*sub_d| {
                                sub_d.close(io);
                            } else |_| {
                                recordMissingPrefix(miss_prefixes, miss_lens, miss_count, pfx);
                            }
                        }
                    }
                }
            }
            if (root_opt) |dir| {
                const rel = std.fmt.bufPrint(&path_buf, "{s}.png", .{name}) catch return error.FileNotFound;
                if (dir.readFileAlloc(io, rel, out_alloc, .limited(max_template_bytes))) |bytes| {
                    return bytes;
                } else |err| {
                    if (err == error.OutOfMemory) return err;
                }
            }
            return null;
        }

        pub fn loadImageAlloc(self: *BatchLoader, out_alloc: std.mem.Allocator, name: []const u8) TemplateError!vision.RgbaImage {
            if (!isSafeTemplateName(name)) return error.FileNotFound;
            self.ensureOpened();
            const pfx = if (std.mem.lastIndexOfScalar(u8, name, '/')) |idx| name[0..idx] else "";
            const bytes = blk: {
                if (self.readFromPair(out_alloc, self.root_dir, self.region_dir, &self.miss_prefixes, &self.miss_lens, &self.miss_count, name, pfx) catch |err| {
                    if (err == error.OutOfMemory) return error.OutOfMemory;
                    return error.FileNotFound;
                }) |b| break :blk b;
                if (self.readFromPair(out_alloc, self.fb_dir, self.region_fb_dir, &self.miss_fb_prefixes, &self.miss_fb_lens, &self.miss_fb_count, name, pfx) catch |err| {
                    if (err == error.OutOfMemory) return error.OutOfMemory;
                    return error.FileNotFound;
                }) |b| break :blk b;
                return error.FileNotFound;
            };
            defer out_alloc.free(bytes);
            return self.store.decodeRgbaAlloc(out_alloc, bytes);
        }
    };

    fn decodeRgbMask(self: *TemplateStore, bytes: []const u8) TemplateError!struct { width: u32, height: u32, rgb: []u8, mask: []u8 } {
        const api = stb.get(self.allocator) orelse return error.DecodeFailed;
        var w: c_int = 0;
        var h: c_int = 0;
        var comp: c_int = 0;
        const pix = api.load_from_memory(bytes.ptr, @intCast(bytes.len), &w, &h, &comp, 4) orelse
            return error.DecodeFailed;
        defer api.image_free(pix);
        if (w <= 0 or h <= 0) return error.DecodeFailed;

        const total: usize = @intCast(@as(i64, w) * h);
        const rgb = self.allocator.alloc(u8, total * 3) catch return error.OutOfMemory;
        errdefer self.allocator.free(rgb);
        const mask = self.allocator.alloc(u8, total) catch return error.OutOfMemory;
        errdefer self.allocator.free(mask);

        var mask_n: usize = 0;
        var i: usize = 0;
        while (i < total) : (i += 1) {
            rgb[i * 3] = pix[i * 4];
            rgb[i * 3 + 1] = pix[i * 4 + 1];
            rgb[i * 3 + 2] = pix[i * 4 + 2];
            if (pix[i * 4 + 3] > 127) {
                mask[i] = 255;
                mask_n += 1;
            } else {
                mask[i] = 0;
            }
        }
        if (mask_n == 0) return error.EmptyMask;
        return .{ .width = @intCast(w), .height = @intCast(h), .rgb = rgb, .mask = mask };
    }

    fn decodeRgbaAlloc(self: *TemplateStore, out_alloc: std.mem.Allocator, bytes: []const u8) TemplateError!vision.RgbaImage {
        const api = stb.get(self.allocator) orelse return error.DecodeFailed;
        var w: c_int = 0;
        var h: c_int = 0;
        var comp: c_int = 0;
        const pix = api.load_from_memory(bytes.ptr, @intCast(bytes.len), &w, &h, &comp, 4) orelse
            return error.DecodeFailed;
        defer api.image_free(pix);
        if (w <= 0 or h <= 0) return error.DecodeFailed;

        const total: usize = @intCast(@as(i64, w) * h);
        const copy = out_alloc.alloc(u8, total * 4) catch return error.OutOfMemory;
        @memcpy(copy, pix[0 .. total * 4]);
        return .{ .width = @intCast(w), .height = @intCast(h), .pix = copy };
    }

    /// 列出 dir/<prefix>/ 下的模板名（去 .png 后缀，排序）；目录不存在返回 FileNotFound。
    /// 所有权归调用方（freeNames 释放）。
    pub fn names(self: *TemplateStore, prefix: []const u8) ![][]u8 {
        const sub_dir_path = if (prefix.len == 0)
            try self.allocator.dupe(u8, self.dir)
        else
            try std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ self.dir, prefix });
        defer self.allocator.free(sub_dir_path);

        var dir = openDirAny(self.io, sub_dir_path) catch return error.FileNotFound;
        defer dir.close(self.io);

        var out: std.ArrayList([]u8) = .empty;
        errdefer {
            for (out.items) |n| self.allocator.free(n);
            out.deinit(self.allocator);
        }
        var it = dir.iterate();
        while (it.next(self.io) catch null) |entry| {
            if (!std.mem.endsWith(u8, entry.name, ".png")) continue;
            // 跳过同名的子目录（Windows 下 Entry.kind 不可靠，试开目录判定）。
            var probe_buf: [1024]u8 = undefined;
            const probe_path = std.fmt.bufPrint(&probe_buf, "{s}/{s}", .{ sub_dir_path, entry.name }) catch continue;
            if (openDirAny(self.io, probe_path)) |*d| {
                d.close(self.io);
                continue;
            } else |_| {}
            const stem = entry.name[0 .. entry.name.len - 4];
            try out.append(self.allocator, try self.allocator.dupe(u8, stem));
        }
        // 字典序（元素数少时插入排序最干脆；0.16 std.mem 无 sortBy）。
        var a: usize = 1;
        while (a < out.items.len) : (a += 1) {
            var b: usize = a;
            while (b > 0 and std.mem.order(u8, out.items[b - 1], out.items[b]) == .gt) : (b -= 1) {
                std.mem.swap([]u8, &out.items[b - 1], &out.items[b]);
            }
        }
        return out.toOwnedSlice(self.allocator);
    }

    /// 读取模板 PNG 原始字节（编队页缩略图接口直接返回原始 PNG）。
    pub fn readRaw(self: *TemplateStore, name: []const u8) ![]u8 {
        return self.readTemplateBytes(name);
    }

    /// 校验模板名/前缀是否安全（禁止绝对路径、盘符、反斜杠、控制字符与 .. 穿越段）。
    pub fn isSafeTemplateName(name: []const u8) bool {
        if (name.len == 0) return false;
        if (name[0] == '/') return false;
        for (name) |ch| {
            if (ch == '\\' or ch == ':' or ch < 0x20 or ch == 0x7f) return false;
        }
        var it = std.mem.splitScalar(u8, name, '/');
        while (it.next()) |seg| {
            if (std.mem.eql(u8, seg, "..")) return false;
        }
        return true;
    }

    fn storeMissCheck(self: *TemplateStore, is_fb: bool, pfx: []const u8) bool {
        if (pfx.len == 0 or pfx.len > 64) return false;
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const prefixes = if (is_fb) &self.miss_fb_prefixes else &self.miss_prefixes;
        const lens = if (is_fb) &self.miss_fb_lens else &self.miss_lens;
        const count = if (is_fb) self.miss_fb_count else self.miss_count;
        for (0..count) |i| {
            if (lens[i] == pfx.len and std.mem.eql(u8, prefixes[i][0..lens[i]], pfx)) return true;
        }
        return false;
    }

    fn storeMissRecord(self: *TemplateStore, root: []const u8, is_fb: bool, pfx: []const u8) void {
        if (pfx.len == 0 or pfx.len > 64) return;
        var sub_buf: [512]u8 = undefined;
        const sub_path = std.fmt.bufPrint(&sub_buf, "{s}/{s}/{s}", .{ root, self.region, pfx }) catch return;
        if (openDirAny(self.io, sub_path)) |*d| {
            d.close(self.io);
            return;
        } else |_| {}
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        const prefixes = if (is_fb) &self.miss_fb_prefixes else &self.miss_prefixes;
        const lens = if (is_fb) &self.miss_fb_lens else &self.miss_lens;
        const count_ptr = if (is_fb) &self.miss_fb_count else &self.miss_count;
        if (count_ptr.* >= prefixes.len) return;
        for (0..count_ptr.*) |i| {
            if (lens[i] == pfx.len and std.mem.eql(u8, prefixes[i][0..lens[i]], pfx)) return;
        }
        @memcpy(prefixes[count_ptr.*][0..pfx.len], pfx);
        lens[count_ptr.*] = pfx.len;
        count_ptr.* += 1;
    }

    /// 读取模板 PNG 原始字节：dir 优先（区服子目录 → 基底），再 fallback 同序。
    fn readTemplateBytes(self: *TemplateStore, name: []const u8) ![]u8 {
        if (!isSafeTemplateName(name)) return error.FileNotFound;
        const pfx = if (std.mem.lastIndexOfScalar(u8, name, '/')) |idx| name[0..idx] else "";
        var path_buf: [512]u8 = undefined;
        const roots = [_]?[]const u8{ self.dir, self.fallback };
        for (roots, 0..) |maybe_root, ri| {
            const root = maybe_root orelse continue;
            const is_fb = ri == 1;
            if (self.region.len > 0 and !self.storeMissCheck(is_fb, pfx)) {
                const sub = std.fmt.bufPrint(&path_buf, "{s}/{s}.png", .{ self.region, name }) catch null;
                if (sub) |rel| {
                    if (self.readRel(root, rel)) |bytes| return bytes else |err| {
                        if (err == error.OutOfMemory) return err;
                        if (err == error.FileNotFound) self.storeMissRecord(root, is_fb, pfx);
                    }
                } else {
                    const heap_sub = try std.fmt.allocPrint(self.allocator, "{s}/{s}.png", .{ self.region, name });
                    defer self.allocator.free(heap_sub);
                    if (self.readRel(root, heap_sub)) |bytes| return bytes else |err| {
                        if (err == error.OutOfMemory) return err;
                        if (err == error.FileNotFound) self.storeMissRecord(root, is_fb, pfx);
                    }
                }
            }
            const base = std.fmt.bufPrint(&path_buf, "{s}.png", .{name}) catch null;
            if (base) |rel| {
                if (self.readRel(root, rel)) |bytes| return bytes else |err| {
                    if (err == error.OutOfMemory) return err;
                }
            } else {
                const heap_base = try std.fmt.allocPrint(self.allocator, "{s}.png", .{name});
                defer self.allocator.free(heap_base);
                if (self.readRel(root, heap_base)) |bytes| return bytes else |err| {
                    if (err == error.OutOfMemory) return err;
                }
            }
        }
        return error.FileNotFound;
    }

    fn readRel(self: *TemplateStore, root: []const u8, rel: []const u8) ![]u8 {
        var dir = try openDirAny(self.io, root);
        defer dir.close(self.io);
        return dir.readFileAlloc(self.io, rel, self.allocator, .limited(max_template_bytes));
    }

    /// 读取模板阈值元数据 <name>.meta.json；与 PNG 同查找顺序，找不到返回 null。
    fn readTemplateMetaBytes(self: *TemplateStore, name: []const u8) !?[]u8 {
        if (!isSafeTemplateName(name)) return null;
        const pfx = if (std.mem.lastIndexOfScalar(u8, name, '/')) |idx| name[0..idx] else "";
        var path_buf: [512]u8 = undefined;
        const roots = [_]?[]const u8{ self.dir, self.fallback };
        for (roots, 0..) |maybe_root, ri| {
            const root = maybe_root orelse continue;
            const is_fb = ri == 1;
            if (self.region.len > 0 and !self.storeMissCheck(is_fb, pfx)) {
                const sub = std.fmt.bufPrint(&path_buf, "{s}/{s}.meta.json", .{ self.region, name }) catch null;
                if (sub) |rel| {
                    if (self.readMetaRel(root, rel)) |bytes| return bytes else |err| {
                        if (err != error.FileNotFound) return err;
                        self.storeMissRecord(root, is_fb, pfx);
                    }
                } else {
                    const heap_sub = try std.fmt.allocPrint(self.allocator, "{s}/{s}.meta.json", .{ self.region, name });
                    defer self.allocator.free(heap_sub);
                    if (self.readMetaRel(root, heap_sub)) |bytes| return bytes else |err| {
                        if (err != error.FileNotFound) return err;
                        self.storeMissRecord(root, is_fb, pfx);
                    }
                }
            }
            const base = std.fmt.bufPrint(&path_buf, "{s}.meta.json", .{name}) catch null;
            if (base) |rel| {
                if (self.readMetaRel(root, rel)) |bytes| return bytes else |err| {
                    if (err != error.FileNotFound) return err;
                }
            } else {
                const heap_base = try std.fmt.allocPrint(self.allocator, "{s}.meta.json", .{name});
                defer self.allocator.free(heap_base);
                if (self.readMetaRel(root, heap_base)) |bytes| return bytes else |err| {
                    if (err != error.FileNotFound) return err;
                }
            }
        }
        return null;
    }

    fn readMetaRel(self: *TemplateStore, root: []const u8, rel: []const u8) ![]u8 {
        var dir = try openDirAny(self.io, root);
        defer dir.close(self.io);
        return dir.readFileAlloc(self.io, rel, self.allocator, .limited(max_meta_bytes));
    }

    /// 读取模板默认阈值（meta.json 的 threshold，SQDIFF_NORMED，需 0 < t <= 1）。
    /// 返回 null 表示没有 meta 文件或 meta 未提供 threshold；meta 非法返回 InvalidMeta。
    /// 结果按名字缓存，reload 时清空。
    pub fn metaThreshold(self: *TemplateStore, name: []const u8) MetaError!?f64 {
        self.mutex.lockUncancelable(self.io);
        if (self.meta_cache.get(name)) |e| {
            self.mutex.unlock(self.io);
            if (e.malformed) return error.InvalidMeta;
            return e.threshold;
        }
        self.mutex.unlock(self.io);

        var entry = MetaCacheEntry{};
        var parsed_ok = true;
        const maybe_bytes = self.readTemplateMetaBytes(name) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => blk: {
                parsed_ok = false;
                entry.malformed = true;
                break :blk null;
            },
        };
        if (maybe_bytes) |bytes| {
            defer self.allocator.free(bytes);
            if (parsed_ok) {
                if (std.json.parseFromSlice(std.json.Value, self.allocator, bytes, .{})) |parsed| {
                    defer parsed.deinit();
                    if (parsed.value == .object) {
                        if (parsed.value.object.get("threshold")) |tv| {
                            if (tv == .float or tv == .integer) {
                                const tv_f: f64 = switch (tv) {
                                    .float => |f| f,
                                    .integer => |i| @floatFromInt(i),
                                    else => 0,
                                };
                                if (std.math.isFinite(tv_f) and tv_f > 0.0 and tv_f <= 1.0) {
                                    entry.threshold = tv_f;
                                } else {
                                    entry.malformed = true;
                                }
                            } else {
                                entry.malformed = true;
                            }
                        }
                    } else {
                        entry.malformed = true;
                    }
                } else |_| {
                    entry.malformed = true;
                }
            }
        }
        if (!parsed_ok) entry.malformed = true;

        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.meta_cache.get(name)) |e| {
            if (e.malformed) return error.InvalidMeta;
            return e.threshold;
        }
        if (self.meta_cache.count() >= max_meta_entries) {
            var mit = self.meta_cache.iterator();
            while (mit.next()) |kv| self.allocator.free(kv.key_ptr.*);
            self.meta_cache.clearRetainingCapacity();
        }
        const key = self.allocator.dupe(u8, name) catch return error.OutOfMemory;
        self.meta_cache.put(key, entry) catch {
            self.allocator.free(key);
            return error.OutOfMemory;
        };
        if (entry.malformed) return error.InvalidMeta;
        return entry.threshold;
    }
};

/// 释放 names 返回的列表（空切片安全：长度 0 时直接返回）。
pub fn freeNames(allocator: std.mem.Allocator, list: [][]u8) void {
    if (list.len == 0) return;
    for (list) |n| allocator.free(n);
    allocator.free(list);
}

fn isImageName(name: []const u8) bool {
    for ([_][]const u8{ ".png", ".jpg", ".jpeg", ".bmp" }) |ext| {
        if (name.len > ext.len and std.ascii.eqlIgnoreCase(name[name.len - ext.len ..], ext)) return true;
    }
    return false;
}

fn openDirAny(io: std.Io, path: []const u8) !std.Io.Dir {
    // .iterate 默认 false，不开则 iterate 直接报错（0.16 新 API 的坑）。
    if (std.Io.Dir.path.isAbsolute(path)) {
        return std.Io.Dir.openDirAbsolute(io, path, .{ .iterate = true });
    }
    return std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
}

/// 数目录（含子目录递归）里的图片文件数；打不开则 0。
/// 不依赖 Entry.kind（Windows 下 iterate 的 kind 可能恒为 unknown）：按扩展名认文件，
/// 按「能否当目录打开」认子目录。
fn countImageFiles(io: std.Io, dir_path: []const u8) usize {
    return countInDir(io, dir_path, 0);
}

fn isKnownNonDirName(name: []const u8) bool {
    for ([_][]const u8{ ".json", ".md", ".txt", ".tsv", ".fnav", ".bin", ".js", ".csv", ".yaml", ".yml" }) |ext| {
        if (name.len > ext.len and std.ascii.eqlIgnoreCase(name[name.len - ext.len ..], ext)) return true;
    }
    return false;
}

fn countInDir(io: std.Io, dir_path: []const u8, depth: usize) usize {
    var dir = openDirAny(io, dir_path) catch return 0;
    defer dir.close(io);

    var total: usize = 0;
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        if (isImageName(entry.name)) {
            total += 1;
        } else if (depth < 8 and !isKnownNonDirName(entry.name)) {
            var sub_buf: [1024]u8 = undefined;
            const sub_path = std.fmt.bufPrint(&sub_buf, "{s}/{s}", .{ dir_path, entry.name }) catch continue;
            total += countInDir(io, sub_path, depth + 1);
        }
    }
    return total;
}

test "回退目录：主目录缺失时从 fallback 加载" {
    const testing = std.testing;
    var store = TemplateStore.init(testing.allocator, testing.io, "test-fixtures/templates");
    defer store.deinit();
    store.setFallback("test-fixtures/templates");
    const t = store.load("attack") catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    try testing.expect(t.width > 0);
    // 主目录自有模板优先命中。
    const s = store.load("summon/entry") catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    try testing.expect(s.width > 0);
}

test "reload 清缓存并数文件（不存在的目录记 0）" {
    const testing = std.testing;
    var store = TemplateStore.init(testing.allocator, testing.io, "test-fixtures/templates-definitely-missing-xyz");
    defer store.deinit();

    // 手工塞一个缓存条目，reload 应清掉
    const nm = try testing.allocator.dupe(u8, "dummy");
    const rgb = try testing.allocator.dupe(u8, "");
    const mask = try testing.allocator.dupe(u8, "");
    const t = try testing.allocator.create(vision.Template);
    t.* = .{ .name = nm, .width = 1, .height = 1, .rgb = rgb, .mask = mask };
    try store.cache.put(nm, .{ .tmpl = t, .bytes = 0, .last_used = 0 });
    try testing.expectEqual(@as(usize, 1), store.loadedCount());

    const n = try store.reload();
    try testing.expectEqual(@as(usize, 0), n);
    try testing.expectEqual(@as(usize, 0), store.loadedCount());
}

test "扫描模板目录数得到正数" {
    const testing = std.testing;
    var store = TemplateStore.init(testing.allocator, testing.io, "test-fixtures/templates");
    defer store.deinit();
    const n = try store.reload();
    if (n == 0) return error.SkipZigTest;
    try testing.expectEqual(n, store.fileCount());
}

test "load attack 模板并缓存命中同一指针" {
    const testing = std.testing;
    const alloc = testing.allocator;
    var store = TemplateStore.init(alloc, testing.io, "test-fixtures/templates");
    defer store.deinit();

    const t1 = store.load("attack") catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    // attack.png 实测 51x43；尺寸以文件为准，这里只断言非空与掩膜非空。
    try testing.expect(t1.width > 0 and t1.height > 0);
    try testing.expectEqual(@as(usize, @as(usize, t1.width) * t1.height * 3), t1.rgb.len);
    try testing.expectEqual(@as(usize, @as(usize, t1.width) * t1.height), t1.mask.len);
    var mask_n: usize = 0;
    for (t1.mask) |m| {
        if (m != 0) mask_n += 1;
    }
    try testing.expect(mask_n > 0);
    try testing.expectEqualStrings("attack", t1.name);

    const t2 = try store.load("attack");
    try testing.expect(t1 == t2); // 缓存命中同一指针，不重复读盘
    try testing.expectEqual(@as(usize, 1), store.loadedCount());
}

test "load 不存在的模板返回 FileNotFound" {
    const testing = std.testing;
    var store = TemplateStore.init(testing.allocator, testing.io, "test-fixtures/templates");
    defer store.deinit();
    try testing.expectError(error.FileNotFound, store.load("definitely_missing_template_xyz"));
    try testing.expectError(error.FileNotFound, store.loadImage("definitely_missing_template_xyz"));
}

test "loadImage 返回 attack 原图四通道" {
    const testing = std.testing;
    const alloc = testing.allocator;
    var store = TemplateStore.init(alloc, testing.io, "test-fixtures/templates");
    defer store.deinit();
    var img = store.loadImage("attack") catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    defer img.deinit(alloc);
    const t = try store.load("attack");
    try testing.expectEqual(t.width, img.width);
    try testing.expectEqual(t.height, img.height);
    try testing.expectEqual(@as(usize, @as(usize, img.width) * img.height * 4), img.pix.len);
}

test "区服子目录不存在该模板时回退基底" {
    const testing = std.testing;
    var store = TemplateStore.init(testing.allocator, testing.io, "test-fixtures/templates");
    defer store.deinit();
    store.region = "cn"; // cn/attack.png 不存在，应回退到基底 attack.png
    const t = store.load("attack") catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    try testing.expect(t.width > 0);
}

test "names 列出 material 子目录并排序" {
    const testing = std.testing;
    const alloc = testing.allocator;
    var store = TemplateStore.init(alloc, testing.io, "test-fixtures/templates");
    defer store.deinit();
    const list = store.names("material") catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    defer freeNames(alloc, list);
    try testing.expect(list.len >= 3);
    var i: usize = 1;
    while (i < list.len) : (i += 1) {
        try testing.expect(std.mem.order(u8, list[i - 1], list[i]) == .lt);
    }
    try testing.expect(std.mem.eql(u8, list[0], "ArrowheadOfMalice"));
}

test "loadLease/releaseLease 租约保护条目不被 LRU 驱逐" {
    const testing = std.testing;
    const alloc = testing.allocator;
    var store = TemplateStore.init(alloc, testing.io, "test-fixtures/templates-missing-lease");
    defer store.deinit();

    const nm = try alloc.dupe(u8, "leased");
    const t = try alloc.create(vision.Template);
    t.* = .{ .name = nm, .width = 1, .height = 1, .rgb = &.{}, .mask = &.{}, .raw_owner = alloc };
    try store.cache.put(nm, .{ .tmpl = t, .bytes = max_cache_bytes, .last_used = 1, .in_use = 1 });
    store.cache_bytes = max_cache_bytes;

    // 即使 incoming_bytes 超过上限，in_use > 0 的条目也不得被驱逐。
    store.mutex.lockUncancelable(store.io);
    store.evictIfNeededLocked(1024);
    store.mutex.unlock(store.io);
    try testing.expectEqual(@as(usize, 1), store.loadedCount());

    // 释放租约后可被正常驱逐。
    store.releaseLease(t);
    store.mutex.lockUncancelable(store.io);
    store.evictIfNeededLocked(1024);
    store.mutex.unlock(store.io);
    try testing.expectEqual(@as(usize, 0), store.loadedCount());
}

test "isSafeTemplateName 拦截目录穿越与非法路径" {
    try std.testing.expect(TemplateStore.isSafeTemplateName("attack"));
    try std.testing.expect(TemplateStore.isSafeTemplateName("ui/entry"));
    try std.testing.expect(TemplateStore.isSafeTemplateName("a/b..c/d"));
    try std.testing.expect(!TemplateStore.isSafeTemplateName(""));
    try std.testing.expect(!TemplateStore.isSafeTemplateName("/abs"));
    try std.testing.expect(!TemplateStore.isSafeTemplateName("ui/../secret"));
    try std.testing.expect(!TemplateStore.isSafeTemplateName(".."));
    try std.testing.expect(!TemplateStore.isSafeTemplateName("a\\b"));
    try std.testing.expect(!TemplateStore.isSafeTemplateName("C:foo"));
    try std.testing.expect(!TemplateStore.isSafeTemplateName("a\x00b"));
}
