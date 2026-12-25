//! 界面判定与感知（Phase 3 切片 3，2026-12-13）。
//!
//! 矩形与阈值逐字平移 FGO-py 的 Detect（fgoDetect.py，1280x720 坐标）。
//! FGO-py 的 rect 为 (x1,y1,x2,y2) 开闭区间语义，这里统一换算为 Rect{x,y,w,h}。
//! 本层只读当前帧（Context.frame），不抓屏——抓屏节奏由 turn/battle  owns。

const std = @import("std");
const team_mod = @import("team.zig");
const context = @import("neo_fgo").context;
const vision = @import("neo_fgo").vision;
const templates_mod = @import("neo_fgo").templates;
const opencv_shim = @import("neo_fgo").opencv_shim;
const ocr_mod = @import("neo_fgo").ocr;
const tables = @import("tables.zig");

pub const Rect = vision.Rect;
pub const default_rect = vision.default_rect;

/// 模板命中中心点（全图坐标）。
pub const HitPoint = struct { x: i32, y: i32 };

fn rr(x1: i32, y1: i32, x2: i32, y2: i32) Rect {
    return .{ .x = x1, .y = y1, .w = x2 - x1, .h = y2 - y1 };
}

const ClassTmpl = struct {
    name: []const u8,
    /// 指向 TemplateStore 缓存（reload 后失效）；classCache 不拥有模板内存。
    tmpl: *const vision.Template,
};

// ---- 战斗轮询的廉价粗筛预过滤 ----
// 战斗循环每 ~100ms 轮询一次，动画期间会反复对 5 个卡位×3 种卡色 + 若干状态模板做精确匹配。
// 这里为热点小模板预生成 1/3 盒式降采样（box average）粗模板：先用 O(小) 的 Zig 粗匹配筛掉
// 明显不相似的帧，只有粗分低于宽松门槛的候选才进入 OpenCV 精确匹配（原阈值/fail-closed 不变）。
// 实测正样本粗分：卡色 <=0.114（精确阈值 0.2）、attack 0.021（0.05）、dropitem 0.095（0.05）；
// 负样本粗分 p1 均 >=0.30，故取粗门槛 0.25（卡色）/0.20（0.05 类）留足余量。
const coarse_factor: usize = 3;
const coarse_max_cells: usize = 1024;

const CoarseTmpl = struct {
    name: []u8,
    w: usize,
    h: usize,
    rgb: []u8,
    /// 可选粗掩膜（仅含部分透明像素的模板分配；1=该 3×3 块内全不透明，0=含透明背景）。
    mask: ?[]u8 = null,
    norm2: u64,
};

const watch_grid_n: usize = 14;
const watch_sample_bytes: usize = watch_grid_n * watch_grid_n * 3;

pub const Detect = struct {
    ctx: *context.Context,
    /// 敌方阵型：0=横排 3 敌（CN 默认），2=两行 6 敌（FGO-py enemyGird 语义，1 从未启用）。
    enemy_grid: u8 = 0,
    /// setupEnemyGrid() 在 3 敌排布预检到第 0 槽职阶时的单次复用缓存，避免 getEnemyClass(0) 重扫。
    prefetched_enemy0_cls: ?i32 = null,
    prefetched_enemy0_valid: bool = false,
    // 死亡监视基线（portrait 区域降采样补丁 + 助战标记），setupServantDead 时建立。
    watch_ready: [3]bool = .{ false, false, false },
    watch_patch: [3][watch_sample_bytes]u8 = std.mem.zeroes([3][watch_sample_bytes]u8),
    watch_friend: [3]bool = .{ false, false, false },
    // 职阶模板缩放缓存（75% 6敌小标 / 95% 3敌大标 / 100% 编队卡 / 125% 我方底部职阶）。
    class_75: ?[]ClassTmpl = null,
    class_95: ?[]ClassTmpl = null,
    class_100: ?[]ClassTmpl = null,
    class_125: ?[]ClassTmpl = null,
    class_epoch: u64 = 0,
    // 充能图标小图缓存（77% 缩放，6 敌阵型用；源 CHARGE{i}_SMALL）。
    charge_small: ?[3]vision.Template = null,
    // 场上从者识别切片缓存：servant/<id>/portrait.png 按 63px 行切、
    // servant/<id>/card.png 按 47px 行切（源 FGO-py readSplit，有界 LRU/FIFO 上限防长挂机膨胀）。
    portrait_cache: std.AutoHashMapUnmanaged(i32, []vision.Template) = .empty,
    portrait_order: [max_chunk_cache_entries]i32 = @splat(0),
    portrait_order_len: usize = 0,
    card_cache: std.AutoHashMapUnmanaged(i32, []vision.Template) = .empty,
    card_order: [max_chunk_cache_entries]i32 = @splat(0),
    card_order_len: usize = 0,
    coarse: [16]?CoarseTmpl = @splat(null),
    coarse_epoch: u64 = 0,

    const max_chunk_cache_entries: usize = 24;

    pub fn init(ctx: *context.Context) Detect {
        return .{ .ctx = ctx };
    }

    pub fn deinit(self: *Detect) void {
        if (self.class_75) |list| freeClassList(self.ctx.deps.allocator, list);
        if (self.class_95) |list| freeClassList(self.ctx.deps.allocator, list);
        if (self.class_100) |list| freeClassList(self.ctx.deps.allocator, list);
        if (self.class_125) |list| freeClassList(self.ctx.deps.allocator, list);
        if (self.charge_small) |*arr| {
            for (arr) |*t| {
                vision.deinitTemplate(self.ctx.deps.allocator, t);
            }
        }
        self.freeChunkCache(&self.portrait_cache);
        self.freeChunkCache(&self.card_cache);
        for (&self.coarse) |*slot| {
            if (slot.*) |*e| {
                self.ctx.deps.allocator.free(e.name);
                self.ctx.deps.allocator.free(e.rgb);
                if (e.mask) |m| self.ctx.deps.allocator.free(m);
            }
            slot.* = null;
        }
        self.* = undefined;
    }

    fn freeChunkCache(self: *Detect, cache: *std.AutoHashMapUnmanaged(i32, []vision.Template)) void {
        const alloc = self.ctx.deps.allocator;
        var it = cache.iterator();
        while (it.next()) |entry| {
            for (entry.value_ptr.*) |*t| {
                vision.deinitTemplate(alloc, t);
            }
            alloc.free(entry.value_ptr.*);
        }
        cache.deinit(alloc);
    }

    fn freeClassList(alloc: std.mem.Allocator, list: []ClassTmpl) void {
        for (list) |ct| alloc.free(ct.name);
        alloc.free(list);
    }

    /// OpenCV INTER_CUBIC 缩放（运行时不回退纯 Zig）；旧 DLL/未加载返回错误。
    /// 与 FGO-py `cv2.resize(..., INTER_CUBIC)` 同口径。
    fn resizeImage(self: *Detect, src: *const vision.RgbaImage, nw: u32, nh: u32) !vision.RgbaImage {
        return self.ctx.resizeImage(src, nw, nh);
    }

    /// OpenCV 矩形裁剪（运行时不回退纯 Zig）。
    fn cropImage(self: *Detect, src: *const vision.RgbaImage, region: Rect) !vision.RgbaImage {
        return self.ctx.cropImage(src, region);
    }

    // ---- 基础匹配工具 ----

    fn frame(self: *const Detect) ?*const vision.RgbaImage {
        return self.ctx.frame();
    }

    /// 命名模板在区域内的分数（走 Context 同帧缓存，模板不可用/无 shim 返回最差分数）。
    fn score(self: *const Detect, img: *const vision.RgbaImage, name: []const u8, region: Rect) f64 {
        _ = img;
        return self.ctx.matchScore(name, region);
    }

    /// 区域内多模板择优（支持 early_stop 极低分早停；<=0 时扫描全部模板）。
    fn selectBestEarly(self: *const Detect, img: *const vision.RgbaImage, names: []const []const u8, region: Rect, threshold: f64, early_stop: f64) ?usize {
        _ = img;
        _ = self.frame() orelse return null;
        const r = self.ctx.selectBestEarly(names, region, threshold, early_stop);
        if (r.index != null and r.score < threshold) return r.index;
        return null;
    }

    /// 区域内多模板择优（FGO-py _select：argmin 且 < threshold 才算命中）。
    fn selectBest(self: *const Detect, img: *const vision.RgbaImage, names: []const []const u8, region: Rect, threshold: f64) ?usize {
        _ = img;
        return self.ctx.bestMatchIndex(names, region, threshold);
    }

    fn anyMatch(self: *const Detect, img: *const vision.RgbaImage, names: []const []const u8, region: Rect, threshold: f64) bool {
        _ = img;
        _ = self.frame() orelse return false;
        return self.ctx.firstHit(names, region, threshold) != null;
    }

    fn has(self: *const Detect, name: []const u8, region: Rect, threshold: f64) bool {
        _ = self.frame() orelse return false;
        return self.ctx.matchScore(name, region) < threshold;
    }

    fn hasDefault(self: *const Detect, name: []const u8, region: Rect) bool {
        return self.has(name, region, 0.05);
    }

    /// 区域内定位命中中心点（全图坐标）。
    pub fn find(self: *const Detect, name: []const u8, region: Rect, threshold: f64) ?HitPoint {
        _ = self.frame() orelse return null;
        const info = self.ctx.matchInfoQuiet(name, region, threshold);
        if (!info.hit.found) return null;
        return .{ .x = info.hit.x, .y = info.hit.y };
    }

    /// 矩形平均亮度（直接原图遍历，零分配；仅 RGB 三通道均值）。
    fn meanBrightness(self: *const Detect, region: Rect) f64 {
        const img = self.frame() orelse return 0;
        const x0: i32 = @max(0, region.x);
        const y0: i32 = @max(0, region.y);
        const x1: i32 = @min(@as(i32, @intCast(img.width)), region.x + region.w);
        const y1: i32 = @min(@as(i32, @intCast(img.height)), region.y + region.h);
        if (x0 >= x1 or y0 >= y1) return 0;
        var sum: u64 = 0;
        var y = y0;
        while (y < y1) : (y += 1) {
            const row_base = @as(usize, @intCast(y)) * img.width;
            var x = x0;
            while (x < x1) : (x += 1) {
                const i = (row_base + @as(usize, @intCast(x))) * 4;
                sum += @as(u64, img.pix[i]) + @as(u64, img.pix[i + 1]) + @as(u64, img.pix[i + 2]);
            }
        }
        const pixels = @as(usize, @intCast(x1 - x0)) * @as(usize, @intCast(y1 - y0));
        return @as(f64, @floatFromInt(sum)) / @as(f64, @floatFromInt(pixels * 3));
    }

    const CoarseRoi = struct { w: usize, h: usize };

    fn clearCoarse(self: *Detect) void {
        const alloc = self.ctx.deps.allocator;
        for (&self.coarse) |*slot| {
            if (slot.*) |*e| {
                alloc.free(e.name);
                alloc.free(e.rgb);
                if (e.mask) |m| alloc.free(m);
            }
            slot.* = null;
        }
    }

    /// 取（或首次构建）模板的 1/3 粗模板缓存：不透明或含足够全不透明 3×3 块的带掩膜模板均支持
    /// （稀疏细描边模板返回 null 走精确匹配）；构建时优先复用已有 raw，已释放则临时解码，不 pin 缓存。
    fn coarseEntry(self: *const Detect, name: []const u8) ?*const CoarseTmpl {
        const me = @constCast(self);
        const store = self.ctx.deps.templates orelse return null;
        const ep = store.evictionEpoch();
        if (ep != me.coarse_epoch) {
            me.clearCoarse();
            me.coarse_epoch = ep;
        }
        for (&me.coarse) |*slot| {
            if (slot.*) |*e| {
                if (std.mem.eql(u8, e.name, name)) return e;
            }
        }
        const alloc = self.ctx.deps.allocator;
        var temp_img = store.loadImage(name) catch return null;
        defer temp_img.deinit(alloc);
        const tw: usize = temp_img.width;
        const th: usize = temp_img.height;
        if (tw == 0 or th == 0) return null;
        const cw: usize = (tw + coarse_factor - 1) / coarse_factor;
        const ch: usize = (th + coarse_factor - 1) / coarse_factor;
        if (cw * ch > coarse_max_cells) return null;

        const rgb = alloc.alloc(u8, cw * ch * 3) catch return null;
        var mask_buf: ?[]u8 = null;
        errdefer {
            alloc.free(rgb);
            if (mask_buf) |mb| alloc.free(mb);
        }
        var opaque_cells: usize = 0;
        var partial = false;
        var cy: usize = 0;
        while (cy < ch) : (cy += 1) {
            const sy0 = cy * coarse_factor;
            const sy1 = @min(th, sy0 + coarse_factor);
            var cx: usize = 0;
            while (cx < cw) : (cx += 1) {
                const sx0 = cx * coarse_factor;
                const sx1 = @min(tw, sx0 + coarse_factor);
                var sr: u32 = 0;
                var sg: u32 = 0;
                var sb: u32 = 0;
                var n: u32 = 0;
                var op: u32 = 0;
                var yy = sy0;
                while (yy < sy1) : (yy += 1) {
                    var xx = sx0;
                    while (xx < sx1) : (xx += 1) {
                        const si = (yy * tw + xx) * 4;
                        sr += temp_img.pix[si];
                        sg += temp_img.pix[si + 1];
                        sb += temp_img.pix[si + 2];
                        if (temp_img.pix[si + 3] > 127) op += 1;
                        n += 1;
                    }
                }
                const cell_idx = cy * cw + cx;
                const di = cell_idx * 3;
                rgb[di] = @intCast((sr + n / 2) / n);
                rgb[di + 1] = @intCast((sg + n / 2) / n);
                rgb[di + 2] = @intCast((sb + n / 2) / n);
                if (op == n) {
                    opaque_cells += 1;
                } else {
                    if (!partial) {
                        mask_buf = alloc.alloc(u8, cw * ch) catch return null;
                        @memset(mask_buf.?[0..cell_idx], 1);
                        partial = true;
                    }
                }
                if (partial) mask_buf.?[cell_idx] = if (op == n) 1 else 0;
            }
        }
        if (partial and (opaque_cells < 16 or opaque_cells * 4 < cw * ch)) {
            alloc.free(rgb);
            if (mask_buf) |mb| alloc.free(mb);
            return null;
        }
        var norm2: u64 = 0;
        if (mask_buf) |mb| {
            for (mb, 0..) |m, ci| {
                if (m == 0) continue;
                const di = ci * 3;
                inline for (0..3) |c| {
                    const v: u64 = rgb[di + c];
                    norm2 += v * v;
                }
            }
        } else {
            for (rgb) |v| norm2 += @as(u64, v) * @as(u64, v);
        }
        if (norm2 == 0) {
            alloc.free(rgb);
            if (mask_buf) |mb| alloc.free(mb);
            return null;
        }
        var free_idx: ?usize = null;
        for (&me.coarse, 0..) |*slot, idx| {
            if (slot.* == null) {
                free_idx = idx;
                break;
            }
        }
        if (free_idx == null) {
            alloc.free(rgb);
            if (mask_buf) |mb| alloc.free(mb);
            return null;
        }
        const name_dup = alloc.dupe(u8, name) catch {
            alloc.free(rgb);
            if (mask_buf) |mb| alloc.free(mb);
            return null;
        };
        const idx = free_idx.?;
        me.coarse[idx] = .{ .name = name_dup, .w = cw, .h = ch, .rgb = rgb, .mask = mask_buf, .norm2 = norm2 };
        return &me.coarse[idx].?;
    }

    /// 把 ROI 按 3×3 块平均降采样到调用方栈缓冲；返回粗图尺寸（失败/超限返回 null）。
    fn buildCoarseRoi(img: *const vision.RgbaImage, region: Rect, buf: []u8) ?CoarseRoi {
        const x0: i32 = @max(region.x, 0);
        const y0: i32 = @max(region.y, 0);
        const x1: i32 = @intCast(@min(@as(i64, region.x) + region.w, @as(i64, @intCast(img.width))));
        const y1: i32 = @intCast(@min(@as(i64, region.y) + region.h, @as(i64, @intCast(img.height))));
        if (x1 <= x0 or y1 <= y0) return null;
        const rw: usize = @intCast(x1 - x0);
        const rh: usize = @intCast(y1 - y0);
        const cw: usize = (rw + coarse_factor - 1) / coarse_factor;
        const ch: usize = (rh + coarse_factor - 1) / coarse_factor;
        if (cw * ch > coarse_max_cells or buf.len < cw * ch * 3) return null;
        var cy: usize = 0;
        while (cy < ch) : (cy += 1) {
            const sy0 = cy * coarse_factor;
            const sy1 = @min(rh, sy0 + coarse_factor);
            var cx: usize = 0;
            while (cx < cw) : (cx += 1) {
                const sx0 = cx * coarse_factor;
                const sx1 = @min(rw, sx0 + coarse_factor);
                var sr: u32 = 0;
                var sg: u32 = 0;
                var sb: u32 = 0;
                var n: u32 = 0;
                var yy = sy0;
                while (yy < sy1) : (yy += 1) {
                    var xx = sx0;
                    while (xx < sx1) : (xx += 1) {
                        const si = ((@as(usize, @intCast(y0)) + yy) * img.width + @as(usize, @intCast(x0)) + xx) * 4;
                        sr += img.pix[si];
                        sg += img.pix[si + 1];
                        sb += img.pix[si + 2];
                        n += 1;
                    }
                }
                const di = (cy * cw + cx) * 3;
                buf[di] = @intCast((sr + n / 2) / n);
                buf[di + 1] = @intCast((sg + n / 2) / n);
                buf[di + 2] = @intCast((sb + n / 2) / n);
            }
        }
        return .{ .w = cw, .h = ch };
    }

    /// 在已降采样的 ROI 上对所有偏移求粗 SQDIFF_NORMED，任一偏移低于粗门槛即可能命中。
    fn coarseRoiPasses(roi: []const u8, rw: usize, rh: usize, ct: *const CoarseTmpl, coarse_thr: f64) bool {
        const cw = ct.w;
        const ch = ct.h;
        if (cw == 0 or ch == 0 or cw > rw or ch > rh or ct.norm2 == 0) return false;
        const max_ox = rw - cw;
        const max_oy = rh - ch;
        const tnorm = @sqrt(@as(f64, @floatFromInt(ct.norm2)));
        var oy: usize = 0;
        while (oy <= max_oy) : (oy += 1) {
            var ox: usize = 0;
            while (ox <= max_ox) : (ox += 1) {
                var d2: u64 = 0;
                var isum2: u64 = 0;
                var ty: usize = 0;
                if (ct.mask) |cmask| {
                    while (ty < ch) : (ty += 1) {
                        var tx: usize = 0;
                        while (tx < cw) : (tx += 1) {
                            const cell_i = ty * cw + tx;
                            if (cmask[cell_i] == 0) continue;
                            const ti = cell_i * 3;
                            const ii = ((oy + ty) * rw + (ox + tx)) * 3;
                            inline for (0..3) |c| {
                                const t: i32 = ct.rgb[ti + c];
                                const v: i32 = roi[ii + c];
                                const d = t - v;
                                d2 += @intCast(d * d);
                                isum2 += @intCast(v * v);
                            }
                        }
                    }
                } else {
                    while (ty < ch) : (ty += 1) {
                        var tx: usize = 0;
                        while (tx < cw) : (tx += 1) {
                            const ti = (ty * cw + tx) * 3;
                            const ii = ((oy + ty) * rw + (ox + tx)) * 3;
                            inline for (0..3) |c| {
                                const t: i32 = ct.rgb[ti + c];
                                const v: i32 = roi[ii + c];
                                const d = t - v;
                                d2 += @intCast(d * d);
                                isum2 += @intCast(v * v);
                            }
                        }
                    }
                }
                if (isum2 == 0) continue;
                const s = @as(f64, @floatFromInt(d2)) / (tnorm * @sqrt(@as(f64, @floatFromInt(isum2))));
                if (s < coarse_thr) return true;
            }
        }
        return false;
    }

    /// 单模板粗筛：返回 null 表示无法构建/不适用（调用方直接精确匹配）；false 表示可安全跳过。
    fn prefilterMayPass(self: *const Detect, img: *const vision.RgbaImage, name: []const u8, region: Rect, exact_thr: f64) ?bool {
        const ct = self.coarseEntry(name) orelse return null;
        var buf: [coarse_max_cells * 3]u8 = undefined;
        const cinfo = buildCoarseRoi(img, region, &buf) orelse return null;
        const base_thr: f64 = if (exact_thr >= 0.15) 0.25 else 0.20;
        const coarse_thr: f64 = if (ct.mask != null) @max(base_thr, 0.35) else base_thr;
        return coarseRoiPasses(buf[0 .. cinfo.w * cinfo.h * 3], cinfo.w, cinfo.h, ct, coarse_thr);
    }

    /// 带廉价粗筛的 has：粗筛不通过直接返回 false（跳过精确匹配，阈值语义不变）。
    fn hasCoarse(self: *const Detect, name: []const u8, region: Rect, threshold: f64) bool {
        const img = self.frame() orelse return false;
        if (self.prefilterMayPass(img, name, region, threshold)) |ok| {
            if (!ok) {
                if (self.ctx.deps.perf) |p| _ = p.prefilter_skip_count.fetchAdd(1, .monotonic);
                return false;
            }
        }
        return self.ctx.match(name, region, threshold).found;
    }

    fn findCoarse(self: *const Detect, name: []const u8, region: Rect, threshold: f64) ?HitPoint {
        const img = self.frame() orelse return null;
        if (self.prefilterMayPass(img, name, region, threshold)) |ok| {
            if (!ok) {
                if (self.ctx.deps.perf) |p| _ = p.prefilter_skip_count.fetchAdd(1, .monotonic);
                return null;
            }
        }
        return self.find(name, region, threshold);
    }

    // ---- 界面判定（FGO-py 同名函数逐项平移） ----

    /// 五张手卡是否已入场可点（至少第 1/3/5 卡位任两位能识别出卡色；早决策 + 早停）。
    /// 合并粗筛：每个卡位只降采样一次 ROI，3 种卡色模板依次过粗筛，通过者才走 OpenCV 精确匹配
    /// （保持 arts→quick→buster 优先顺序与原 0.2 阈值；动画帧通常 3 路粗筛全部拦下，0 次精确匹配）。
    pub fn areCommandCardsVisible(self: *const Detect) bool {
        const img = self.frame() orelse return false;
        const colors = [_][]const u8{ "arts", "quick", "buster" };
        const thr: f64 = 0.2;
        const coarse_ct = [3]?*const CoarseTmpl{ self.coarseEntry("arts"), self.coarseEntry("quick"), self.coarseEntry("buster") };
        const all_coarse = coarse_ct[0] != null and coarse_ct[1] != null and coarse_ct[2] != null;
        // 五个卡位任意一位还能识别出卡色即认为仍在选卡界面。
        // 已选卡的行动标签会遮住该位卡色；旧逻辑只查 1/3/5 位且前两位都没命中就返回 false，
        // 导致「已选 2 张等第 3 张」被当未知界面干等，无法触发选卡停滞补选。
        var i: usize = 0;
        while (i < 5) : (i += 1) {
            const x = 80 + 257 * @as(i32, @intCast(i));
            const region = rr(x, 537, x + 51, 581);
            if (!all_coarse) {
                if (self.anyMatch(img, &colors, region, thr)) return true;
                continue;
            }
            var buf: [coarse_max_cells * 3]u8 = undefined;
            const cinfo = buildCoarseRoi(img, region, &buf) orelse {
                if (self.anyMatch(img, &colors, region, thr)) return true;
                continue;
            };
            const roi_coarse = buf[0 .. cinfo.w * cinfo.h * 3];
            var ci: usize = 0;
            while (ci < colors.len) : (ci += 1) {
                if (!coarseRoiPasses(roi_coarse, cinfo.w, cinfo.h, coarse_ct[ci].?, 0.25)) {
                    if (self.ctx.deps.perf) |p| _ = p.prefilter_skip_count.fetchAdd(1, .monotonic);
                    continue;
                }
                if (self.ctx.match(colors[ci], region, thr).found) return true;
            }
        }
        return false;
    }

    /// 战斗速度图标区域：只框右上角三角图标，避开下方「战斗速度」文字。
    /// 实测双三角模板对文字误匹配 ~0.09，原大 ROI(1080,18,1185,92) 在 1x 状态也会误判成 2x；
    /// 单三角是双三角的子集，单三角模板在 1x/2x 都能命中 ~0.012，不能用来判状态。
    fn battleSpeedIconRoi() Rect {
        return rr(1108, 38, 1165, 72);
    }

    /// 选卡界面战斗速度是否已为 2x（双三角图标）。
    /// 实测图标 ROI 分数：2x≈0.13、1x≈0.30，取中间阈值 0.22 区分。
    pub fn isBattleSpeed2x(self: *const Detect) bool {
        return self.has("battle/speed_2", battleSpeedIconRoi(), 0.22);
    }

    /// 选卡界面的 1x 战斗倍速图标位置（单三角）；已在 2x 或无法确认时返回 null（fail-closed）。
    pub fn findBattleSpeed1x(self: *const Detect) ?HitPoint {
        if (self.isBattleSpeed2x()) return null;
        return self.find("battle/speed_1", rr(1080, 18, 1185, 92), 0.14);
    }

    /// 战斗回合开始右上角「战斗菜单」入口按钮中心点。
    pub fn findBattleMenuBtn(self: *const Detect) ?HitPoint {
        return self.find("battle/menu_btn", rr(1130, 150, 1255, 250), 0.12);
    }

    /// 检测「战斗菜单」弹窗是否已打开，确认标题含「战斗/菜单/Battle」后返回右上角叉号中心点。
    /// 状态弹窗（敌方「状态变化详细」/ 我方从者「状态数值·状态变化」）：
    /// 标题 OCR 确认 + 右上 cross 模板定位关闭点。
    /// 敌方弹窗由技能选目标时误触敌人详情按钮打开；从者弹窗由误点底部从者 HUD 打开。
    pub fn findEnemyStatusClose(self: *const Detect) ?HitPoint {
        // 先用右上角 cross/close 模板做便宜预检：普通战斗帧没有关闭叉号时不跑标题 OCR。
        const xp = self.findCoarse("cross", rr(970, 30, 1150, 150), 0.08) orelse
            self.findCoarse("close", rr(970, 30, 1150, 150), 0.12) orelse return null;
        // 标题 OCR 必须走 det+rec 多行识别（ctx.ocrText 是 rec-only 单行，对多行大区域只出乱码）。
        if (!self.statusPopupTitle()) return null;
        return xp;
    }

    /// 敌方「状态变化详细」/ 从者「状态数值·状态变化」弹窗标题确认（det+rec 多行）。
    fn statusPopupTitle(self: *const Detect) bool {
        const img = self.frame() orelse return false;
        const alloc = self.ctx.deps.allocator;
        const o = self.ctx.deps.ocr orelse return false;
        var cropped = vision.crop(alloc, img, rr(120, 45, 820, 240)) catch return false;
        defer cropped.deinit(alloc);
        const lines = o.area(alloc, &cropped) catch return false;
        defer {
            for (lines) |l| alloc.free(l);
            alloc.free(lines);
        }
        for (lines) |l| {
            if (std.mem.indexOf(u8, l, "状态变化") != null or
                std.mem.indexOf(u8, l, "状态数值") != null or
                std.mem.indexOf(u8, l, "副属性") != null) return true;
        }
        return false;
    }

    /// 右上角关闭叉号（仅叉号模板，不校验标题；供菜单漏识别时的安全关闭恢复路径）。
    pub fn findTopRightCross(self: *const Detect) ?HitPoint {
        return self.findCoarse("cross", rr(1120, 70, 1240, 170), 0.08);
    }

    pub fn findBattleMenuClose(self: *const Detect) ?HitPoint {
        const xp = self.findTopRightCross() orelse return null;
        // 标题字芯模板（battle/menu_title）：正样本（实机）0.007，菜单 ROI 内战斗/选卡负样本 >1.4。
        if (self.has("battle/menu_title", rr(480, 50, 820, 190), 0.12)) return xp;
        return null;
    }

    /// 判定「战斗菜单」内开关圆钮是否为「开」：蓝底高饱和高亮态（实测开=68% 蓝像素，关=0%）
    /// 或开关模板 toggle_on（正样本 0.000，关态 >=0.17）。不再用 OCR。
    pub fn isBattleToggleOn(self: *const Detect, btn_rect: Rect) bool {
        const img = self.frame() orelse return false;
        const x0: i32 = @max(0, btn_rect.x);
        const y0: i32 = @max(0, btn_rect.y);
        const x1: i32 = @min(@as(i32, @intCast(img.width)), btn_rect.x + btn_rect.w);
        const y1: i32 = @min(@as(i32, @intCast(img.height)), btn_rect.y + btn_rect.h);
        if (x0 >= x1 or y0 >= y1) return false;
        var blue_hits: usize = 0;
        var samples: usize = 0;
        var y = y0;
        while (y < y1) : (y += 2) {
            const row_base = @as(usize, @intCast(y)) * img.width;
            var x = x0;
            while (x < x1) : (x += 2) {
                const i = (row_base + @as(usize, @intCast(x))) * 4;
                const r = img.pix[i];
                const b = img.pix[i + 2];
                if (b >= 150 and @as(i32, b) - @as(i32, r) >= 45) blue_hits += 1;
                samples += 1;
            }
        }
        if (samples > 0 and blue_hits * 8 >= samples) return true;
        const padded = Rect{ .x = btn_rect.x - 8, .y = btn_rect.y - 8, .w = btn_rect.w + 16, .h = btn_rect.h + 16 };
        return self.ctx.match("battle/toggle_on", padded, 0.10).found;
    }

    pub const SkillConfirmState = enum { none, confirm, already_used };
    pub const SkillConfirmResult = struct {
        state: SkillConfirmState = .none,
        confirm_pt: ?HitPoint = null,
        close_pt: ?HitPoint = null,
        cannot_act: bool = false,
    };

    /// 检测国服「技能使用」二次确认弹窗（模板：对话框模板 / 标题字芯模板；禁用态同时判「无法行动」）。
    pub fn checkSkillConfirmDialog(self: *const Detect) SkillConfirmResult {
        const cross_pt = self.find("cross", rr(1040, 130, 1160, 230), 0.08);
        var dlg_pt = self.find("battle/dialog_skill_use", rr(515, 138, 740, 222), 0.14);
        if (dlg_pt == null and cross_pt != null) {
            // 标题字芯模板 battle/skill_use_title：正样本 0.006，动画/技能页 >=0.14。
            const title_hit = self.ctx.match("battle/skill_use_title", rr(515, 138, 740, 222), 0.10);
            if (title_hit.found) dlg_pt = .{ .x = title_hit.x, .y = title_hit.y };
        }
        const dlg = dlg_pt orelse return .{};
        // 「决定」按钮底色：亮白启用态 > 180，灰暗禁用态（「无法行动」等）<= 180。
        const luma = self.meanBrightness(rr(735, 435, 785, 475));
        if (luma > 180.0) {
            return .{
                .state = .confirm,
                .confirm_pt = .{ .x = dlg.x + 240, .y = dlg.y + 275 },
            };
        }
        const close_pt = cross_pt orelse
            self.find("cross", rr(1040, 130, 1160, 230), 0.12) orelse
            self.find("close", rr(1040, 130, 1160, 230), 0.15) orelse
            HitPoint{ .x = 1109, .y = 180 };
        var cannot_act = false;
        // rec-only 只按单行缩放识别：聚焦两行徽标「无法\n行动」的上半行「无法」区域提升命中率。
        const icon_txt = self.ctx.ocrText(rr(168, 332, 290, 384)) catch "";
        defer if (icon_txt.len > 0) self.ctx.deps.allocator.free(icon_txt);
        if (std.mem.indexOf(u8, icon_txt, "无法") != null) {
            cannot_act = true;
        }
        return .{
            .state = .already_used,
            .close_pt = close_pt,
            .cannot_act = cannot_act,
        };
    }

    /// 通用结算推进提示识别（「请点击游戏界面」字芯模板；正样本 <=0.03，动画帧 >=0.22）。
    /// 限定固定出现区域（命中中心 (642,649)）+ 暗底/亮字/青色对比度门控，排除白屏、公告与地图误命中。
    pub fn findScreenAdvanceHint(self: *const Detect) ?HitPoint {
        const p = self.find("settle/tap_hint_core", rr(489, 600, 795, 710), 0.10) orelse return null;
        if (!self.tapHintContrast(p.x, p.y)) return null;
        return p;
    }

    fn tapHintContrast(self: *const Detect, cx: i32, cy: i32) bool {
        const img = self.frame() orelse return false;
        const x0: i32 = @max(0, cx - 140);
        const y0: i32 = @max(0, cy - 24);
        const x1: i32 = @min(@as(i32, @intCast(img.width)), cx + 140);
        const y1: i32 = @min(@as(i32, @intCast(img.height)), cy + 24);
        if (x0 >= x1 or y0 >= y1) return false;
        var dark: usize = 0;
        var bright: usize = 0;
        var cyan: usize = 0;
        var tot: usize = 0;
        var y: i32 = y0;
        while (y < y1) : (y += 1) {
            var x: i32 = x0;
            while (x < x1) : (x += 1) {
                const i = (@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4;
                const r = @as(u32, img.pix[i]);
                const g = @as(u32, img.pix[i + 1]);
                const b = @as(u32, img.pix[i + 2]);
                const l = (r + g + b) / 3;
                if (l < 110) dark += 1;
                if (l > 180) bright += 1;
                if (b > r + 20 and g > r + 10 and l > 140) cyan += 1;
                tot += 1;
            }
        }
        if (tot == 0) return false;
        const dark_r = @as(f64, @floatFromInt(dark)) / @as(f64, @floatFromInt(tot));
        const bright_r = @as(f64, @floatFromInt(bright)) / @as(f64, @floatFromInt(tot));
        const cyan_r = @as(f64, @floatFromInt(cyan)) / @as(f64, @floatFromInt(tot));
        return dark_r >= 0.008 and bright_r >= 0.20 and bright_r <= 0.95 and cyan_r >= 0.30;
    }

    /// 敌方第 pos 位职阶（grid=0 用 class95 支持 0..2，grid=2 用 class75 支持 0..5；无命中返回 null）。
    pub fn getEnemyClass(self: *Detect, pos: usize) ?i32 {
        if (self.enemy_grid == 2) {
            if (pos >= 6) return null;
            const col: i32 = @intCast(pos % 3);
            const row: i32 = @intCast(pos / 3);
            const x = 110 + col * 200 - row * 100;
            const y = 1 + row * 99;
            return self.selectClass(.s75, rr(x, y, x + 63, y + 48));
        }
        if (pos >= 3) return null;
        if (pos == 0 and self.prefetched_enemy0_valid) {
            self.prefetched_enemy0_valid = false;
            return self.prefetched_enemy0_cls;
        }
        const x = 5 + 250 * @as(i32, @intCast(pos));
        return self.selectClass(.s95, rr(x, 2, x + 92, 76));
    }

    /// 职阶克制倍率（进攻方 atk_cls 对 防御方 def_cls）。未知职阶按 1.0 处理。
    pub fn classAdvantage(atk_cls: i32, def_cls: i32) f64 {
        if (atk_cls < 0 or def_cls < 0) return 1.0;
        if (atk_cls == 7) { // Berserker: 1.5x against almost all, 0.5x vs Foreigner, 1.0x Shielder
            if (def_cls == 12) return 0.5;
            if (def_cls == 0) return 1.0;
            return 1.5;
        }
        return switch (atk_cls) {
            1 => if (def_cls == 3 or def_cls == 7) @as(f64, 2.0) else if (def_cls == 2 or def_cls == 8) @as(f64, 0.5) else 1.0,
            2 => if (def_cls == 1 or def_cls == 7) @as(f64, 2.0) else if (def_cls == 3 or def_cls == 8) @as(f64, 0.5) else 1.0,
            3 => if (def_cls == 2 or def_cls == 7) @as(f64, 2.0) else if (def_cls == 1 or def_cls == 8) @as(f64, 0.5) else 1.0,
            4 => if (def_cls == 5 or def_cls == 7 or def_cls == 14) @as(f64, 2.0) else if (def_cls == 6 or def_cls == 8) @as(f64, 0.5) else 1.0,
            5 => if (def_cls == 6 or def_cls == 7 or def_cls == 14) @as(f64, 2.0) else if (def_cls == 4 or def_cls == 8) @as(f64, 0.5) else 1.0,
            6 => if (def_cls == 4 or def_cls == 7 or def_cls == 14) @as(f64, 2.0) else if (def_cls == 5 or def_cls == 8) @as(f64, 0.5) else 1.0,
            8 => if (def_cls == 11 or def_cls == 7) @as(f64, 2.0) else if (def_cls == 9) @as(f64, 0.5) else 1.0,
            9 => if (def_cls == 8 or def_cls == 7 or def_cls == 14) @as(f64, 2.0) else if (def_cls == 11) @as(f64, 0.5) else 1.0,
            10 => if (def_cls == 4 or def_cls == 5 or def_cls == 6) @as(f64, 1.5) else if (def_cls == 12 or def_cls == 7) @as(f64, 2.0) else if (def_cls == 1 or def_cls == 2 or def_cls == 3 or def_cls == 13) @as(f64, 0.5) else 1.0,
            11 => if (def_cls == 9 or def_cls == 7) @as(f64, 2.0) else if (def_cls == 8) @as(f64, 0.5) else 1.0,
            12 => if (def_cls == 7 or def_cls == 12 or def_cls == 13) @as(f64, 2.0) else if (def_cls == 10) @as(f64, 0.5) else 1.0,
            13 => if (def_cls == 1 or def_cls == 2 or def_cls == 3) @as(f64, 1.5) else if (def_cls == 10 or def_cls == 7) @as(f64, 2.0) else if (def_cls == 4 or def_cls == 5 or def_cls == 6 or def_cls == 12) @as(f64, 0.5) else 1.0,
            // 14 同时归并 Beast（德拉科等）与 UnBeast（U-奥尔加玛丽），具体按从者 id 的细化倍率在 Lua 侧覆盖。
            14 => if (def_cls == 7) @as(f64, 1.5) else 1.0,
            else => if (def_cls == 7) @as(f64, 1.5) else 1.0,
        };
    }

    pub fn isTurnBegin(self: *const Detect) bool {
        return self.hasCoarse("attack", rr(1155, 635, 1210, 682), 0.05);
    }
    pub fn isBattleFinished(self: *const Detect) bool {
        return self.hasCoarse("dropitem", rr(110, 30, 264, 76), 0.05);
    }

    /// 国服「战斗结果」结算页（标题字芯+描边模板；正样本 0.006，列表/动画页 >=0.16）。
    pub fn isBattleResult(self: *const Detect) bool {
        return self.ctx.match("settle/result_title_text", rr(500, 20, 800, 120), 0.10).found;
    }
    pub fn isBattleDefeated(self: *const Detect) bool {
        return self.hasCoarse("defeated", rr(603, 100, 690, 176), 0.05);
    }
    pub fn isBattleContinue(self: *const Detect) bool {
        return self.hasDefault("battlecontinue", rr(704, 530, 976, 618));
    }
    pub fn isMainInterface(self: *const Detect) bool {
        return self.hasDefault("menu", rr(1104, 613, 1267, 676)) or
            self.hasDefault("menu_cn", rr(1104, 613, 1267, 676));
    }
    pub fn isApEmpty(self: *const Detect) bool {
        return self.hasDefault("apempty", rr(522, 582, 758, 652));
    }
    pub fn isBattleFormation(self: *const Detect) bool {
        return self.hasDefault("battlebegin", rr(1070, 632, 1270, 710));
    }
    pub fn isNetworkError(self: *const Detect) bool {
        return self.hasDefault("networkerror", rr(703, 529, 974, 597));
    }
    pub fn isSpecialDropSuspended(self: *const Detect) bool {
        return self.hasCoarse("close", rr(6, 14, 28, 68), 0.05);
    }
    pub fn isSpecialDropRainbowBox(self: *const Detect) bool {
        return self.hasCoarse("rainbow", rr(957, 2, 990, 40), 0.1);
    }
    pub fn isAddFriend(self: *const Detect) bool {
        return self.hasDefault("addfriend", rr(161, 574, 499, 656));
    }
    pub fn isNoFriend(self: *const Detect) bool {
        return self.hasDefault("nofriend", rr(245, 362, 274, 392));
    }
    pub fn isSkillCastFailed(self: *const Detect) bool {
        return self.hasDefault("skillerror", rr(504, 528, 776, 597));
    }
    /// 查找技能弹窗或从者详情浮层的右上角关闭叉号（cross 命中返回中心点）。
    pub fn findSkillModalClose(self: *const Detect) ?HitPoint {
        return self.findCoarse("cross", rr(1070, 45, 1105, 79), 0.08) orelse
            self.findCoarse("cross", rr(1093, 164, 1126, 196), 0.08);
    }
    pub fn isSkillNone(self: *const Detect) bool {
        return self.findSkillModalClose() != null;
    }
    pub fn isTerminal(self: *const Detect) bool {
        return self.meanBrightness(rr(111, 571, 162, 610)) < 100;
    }
    pub fn isChooseFriend(self: *const Detect) bool {
        if (self.isBattleFormation()) return false;
        // 助战选择标题字芯+描边模板（实机正样本 0.002，章节地图/编制页 >=0.071，取 0.05）。
        // 旧 choosefriend 小图标在章节地图会误命中，故不再单独作证据。
        return self.ctx.match("support/header_select", rr(900, 0, 1280, 95), 0.05).found;
    }
    /// pos=前排位 0..2。
    pub fn isServantFriend(self: *const Detect, pos: usize) bool {
        const x = 187 + 318 * @as(i32, @intCast(pos));
        return self.hasDefault("support", rr(x, 394, x + 38, 412));
    }
    /// 第 pos 位第 skill 个从者技能是否可用（冷却中模板 still 在场则不可用）。
    pub fn isSkillReady(self: *const Detect, pos: usize, skill: usize) bool {
        const x = 35 + 318 * @as(i32, @intCast(pos)) + 88 * @as(i32, @intCast(skill));
        return !self.has("still", rr(x, 598, x + 20, 618), 0.2);
    }
    /// 助战选择界面按模板名找人（全列表区，返回中心点）。
    pub fn findFriend(self: *const Detect, template_name: []const u8) ?HitPoint {
        return self.find(template_name, rr(13, 166, 1233, 720), 0.04);
    }

    /// 助战列表条目锚点（「助战编队确认」按钮，国服实测 score=0.016/0.004）。
    pub fn findSupportRef(self: *const Detect, region: Rect) ?HitPoint {
        if (self.find("support/ref", region, 0.12)) |p| return p;
        return self.find("support/npcflag", region, 0.06);
    }

    /// 助战/编队左上角「敌人的职阶倾向」75% 缩放识别（实测 7-3 score=0.185）。
    pub fn getQuestEnemyClass(self: *Detect) ?i32 {
        return self.selectClassWithThreshold(.s75, rr(270, 12, 380, 82), 0.24);
    }

    pub const FormationSlot = struct {
        class_id: i32 = -1,
        servant_id: i32 = 0,
        is_support: bool = false,
        quick: u8 = 0,
        arts: u8 = 0,
        buster: u8 = 0,
        np_lv: u8 = 0,
        skill_lvs: [3]u8 = .{ 0, 0, 0 },
    };

    fn isSupportPill(self: *const Detect, img: *const vision.RgbaImage, x_base: i32) bool {
        // 先判白色标签底占比（零 OCR 成本），再用「+ 助战」字芯 mask 模板确认（正样本 0.010，非助战卡 >=0.069）。
        const box = rr(105 + x_base, 204, 195 + x_base, 232);
        var white: usize = 0;
        var total: usize = 0;
        var y = @max(@as(i32, 0), box.y);
        const y1 = @min(@as(i32, @intCast(img.height)), box.y + box.h);
        const x0 = @max(@as(i32, 0), box.x);
        const x1 = @min(@as(i32, @intCast(img.width)), box.x + box.w);
        while (y < y1) : (y += 2) {
            var x = x0;
            while (x < x1) : (x += 2) {
                const idx = (@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4;
                if (img.pix[idx] > 210 and img.pix[idx + 1] > 210 and img.pix[idx + 2] > 210) white += 1;
                total += 1;
            }
        }
        if (total == 0 or white * 100 < total * 32) return false;
        if (self.ctx.match("bond_fill/support_mark", rr(100 + x_base, 178, 210 + x_base, 214), 0.05).found) return true;
        return white * 100 >= total * 48;
    }

    fn readFormationCardCounts(img: *const vision.RgbaImage, x_base: i32) [3]u8 {
        var counts = [3]u8{ 0, 0, 0 }; // Q, A, B
        for (0..5) |j| {
            const px = 129 + x_base + 21 * @as(i32, @intCast(j));
            var rs: u64 = 0;
            var gs: u64 = 0;
            var bs: u64 = 0;
            var n: u64 = 0;
            var py: i32 = 523;
            while (py <= 529) : (py += 1) {
                if (py < 0 or py >= @as(i32, @intCast(img.height))) continue;
                var dx: i32 = -3;
                while (dx <= 3) : (dx += 1) {
                    const cx = px + dx;
                    if (cx < 0 or cx >= @as(i32, @intCast(img.width))) continue;
                    const idx = (@as(usize, @intCast(py)) * img.width + @as(usize, @intCast(cx))) * 4;
                    const r = img.pix[idx];
                    const g = img.pix[idx + 1];
                    const b = img.pix[idx + 2];
                    const mx = @max(r, @max(g, b));
                    const mn = @min(r, @min(g, b));
                    if (mx - mn < 25) continue;
                    rs += r;
                    gs += g;
                    bs += b;
                    n += 1;
                }
            }
            if (n == 0) continue;
            if (gs >= rs and gs >= bs) {
                counts[0] += 1;
            } else if (bs >= rs and bs >= gs) {
                counts[1] += 1;
            } else {
                counts[2] += 1;
            }
        }
        return counts;
    }

    fn parseFormationSkillsWithTail(txt: []const u8) struct { skills: [3]u8, tail: []const u8 } {
        var slash_cnt: usize = 0;
        for (txt) |c| {
            if (c == '/') slash_cnt += 1;
        }
        // 附加技能栏为 5 项（-/-/-/-/10 等，>=3 个斜杠）且首项常为 '-'；主动一技能必为 1..10。
        if (slash_cnt >= 3) return .{ .skills = .{ 0, 0, 0 }, .tail = &.{} };

        var out = [3]u8{ 0, 0, 0 };
        var slot: usize = 0;
        var i: usize = 0;
        while (i < txt.len) : (i += 1) {
            const c = txt[i];
            if ((c >= '0' and c <= '9') or c == '-' or c == '_') break;
        }
        while (i < txt.len and slot < 3) {
            const c = txt[i];
            if (c >= '0' and c <= '9') {
                var val: u32 = 0;
                while (i < txt.len and txt[i] >= '0' and txt[i] <= '9') : (i += 1) {
                    val = val * 10 + (txt[i] - '0');
                }
                if (val >= 1 and val <= 10) {
                    out[slot] = @intCast(val);
                    slot += 1;
                } else if (slot == 0) {
                    return .{ .skills = .{ 0, 0, 0 }, .tail = &.{} };
                }
                continue;
            }
            if (c == '-' or c == '_') {
                if (slot == 0) return .{ .skills = .{ 0, 0, 0 }, .tail = &.{} };
                out[slot] = 0;
                slot += 1;
            }
            i += 1;
        }
        if (out[0] == 0 or slot < 3) return .{ .skills = .{ 0, 0, 0 }, .tail = &.{} };
        return .{ .skills = out, .tail = txt[i..] };
    }

    fn parseFormationNpDigit(txt: []const u8) u8 {
        var last: u8 = 0;
        for (txt) |c| {
            if (c >= '1' and c <= '5') last = c - '0';
        }
        return last;
    }

    fn readFormationSlotStatsBatch(self: *const Detect, slots: []const usize, out: *[6]FormationSlot) void {
        if (self.ctx.deps.ocr == null or slots.len == 0) return;
        const alloc = self.ctx.deps.allocator;

        var primary_rois: [6]Rect = undefined;
        for (slots, 0..) |slot_i, k| {
            const x_base = 200 * @as(i32, @intCast(slot_i)) + (if (slot_i > 2) @as(i32, 15) else 0);
            primary_rois[k] = rr(44 + x_base, 403, 215 + x_base, 438);
        }

        // 先对整行 (171x35) 做同 shape 批量 OCR，再按需补抓未命中的技能/宝具细裁剪。
        var skill_miss_slots: [6]usize = undefined;
        var skill_miss_rois: [6]Rect = undefined;
        var skill_miss_n: usize = 0;

        var np_miss_slots: [6]usize = undefined;
        var np_miss_rois: [6]Rect = undefined;
        var np_miss_n: usize = 0;

        if (self.ctx.ocrTextBatch(primary_rois[0..slots.len])) |texts| {
            defer {
                for (texts) |t| alloc.free(t);
                alloc.free(texts);
            }
            for (slots, 0..) |slot_i, k| {
                const res = parseFormationSkillsWithTail(texts[k]);
                if (res.skills[0] >= 1) {
                    out[slot_i].skill_lvs = res.skills;
                    const np = parseFormationNpDigit(res.tail);
                    if (np >= 1) {
                        out[slot_i].np_lv = np;
                    } else {
                        const x_base = 200 * @as(i32, @intCast(slot_i)) + (if (slot_i > 2) @as(i32, 15) else 0);
                        np_miss_slots[np_miss_n] = slot_i;
                        np_miss_rois[np_miss_n] = rr(185 + x_base, 403, 216 + x_base, 438);
                        np_miss_n += 1;
                    }
                } else {
                    const x_base = 200 * @as(i32, @intCast(slot_i)) + (if (slot_i > 2) @as(i32, 15) else 0);
                    skill_miss_slots[skill_miss_n] = slot_i;
                    skill_miss_rois[skill_miss_n] = rr(44 + x_base, 403, 170 + x_base, 438);
                    skill_miss_n += 1;
                }
            }
        } else |_| {
            for (slots) |slot_i| {
                const x_base = 200 * @as(i32, @intCast(slot_i)) + (if (slot_i > 2) @as(i32, 15) else 0);
                skill_miss_slots[skill_miss_n] = slot_i;
                skill_miss_rois[skill_miss_n] = rr(44 + x_base, 403, 170 + x_base, 438);
                skill_miss_n += 1;
            }
        }

        if (skill_miss_n > 0) {
            if (self.ctx.ocrTextBatch(skill_miss_rois[0..skill_miss_n])) |texts| {
                defer {
                    for (texts) |t| alloc.free(t);
                    alloc.free(texts);
                }
                for (skill_miss_slots[0..skill_miss_n], 0..) |slot_i, k| {
                    const res = parseFormationSkillsWithTail(texts[k]);
                    if (res.skills[0] >= 1) {
                        out[slot_i].skill_lvs = res.skills;
                        const np = parseFormationNpDigit(res.tail);
                        if (np >= 1) {
                            out[slot_i].np_lv = np;
                        } else if (out[slot_i].np_lv == 0) {
                            const x_base = 200 * @as(i32, @intCast(slot_i)) + (if (slot_i > 2) @as(i32, 15) else 0);
                            np_miss_slots[np_miss_n] = slot_i;
                            np_miss_rois[np_miss_n] = rr(185 + x_base, 403, 216 + x_base, 438);
                            np_miss_n += 1;
                        }
                    }
                }
            } else |_| {}
        }

        if (np_miss_n > 0) {
            if (self.ctx.ocrTextBatch(np_miss_rois[0..np_miss_n])) |texts| {
                defer {
                    for (texts) |t| alloc.free(t);
                    alloc.free(texts);
                }
                for (np_miss_slots[0..np_miss_n], 0..) |slot_i, k| {
                    const np = parseFormationNpDigit(texts[k]);
                    if (np >= 1) out[slot_i].np_lv = np;
                }
            } else |_| {}
        }
    }

    /// 读取「队伍确认」界面 6 个编队卡位（职阶/助战位/五卡色分布/技能等级/宝具等级）。
    /// 不在此匹配从者 portrait，避免将 81x189/252 竖排战斗图误匹配为整卡立绘；精确 ID 留待战斗首回合更新并缓存。
    pub fn readFormationSlots(self: *Detect, rows: []const tables.ServantRow) [6]FormationSlot {
        _ = rows;
        var out: [6]FormationSlot = @splat(.{});
        const img = self.frame() orelse return out;
        var has_own = false;
        var any_stats = false;
        var occupied_slots: [6]usize = undefined;
        var occupied_n: usize = 0;
        var retry_slots: [6]usize = undefined;
        var retry_n: usize = 0;
        for (0..6) |i| {
            const x_base = 200 * @as(i32, @intCast(i)) + (if (i > 2) @as(i32, 15) else 0);
            const cls = self.selectClass(.s100, rr(30 + x_base, 133, 115 + x_base, 203)) orelse continue;
            const counts = readFormationCardCounts(img, x_base);
            const sup = self.isSupportPill(img, x_base);
            out[i] = .{
                .class_id = cls,
                .servant_id = 0,
                .is_support = sup,
                .quick = counts[0],
                .arts = counts[1],
                .buster = counts[2],
            };
            occupied_slots[occupied_n] = i;
            occupied_n += 1;
            if (!sup) {
                has_own = true;
                retry_slots[retry_n] = i;
                retry_n += 1;
            }
        }
        self.readFormationSlotStatsBatch(occupied_slots[0..occupied_n], &out);
        for (retry_slots[0..retry_n]) |i| {
            if (out[i].skill_lvs[0] >= 1) {
                any_stats = true;
                break;
            }
        }
        // 技能栏每约 2 秒在「主动+宝具」与「附加技能」之间切换；若恰好落在附加技能相，等一拍重抓。
        if (has_own and !any_stats and self.ctx.deps.ocr != null and self.ctx.sleepMs(1250)) {
            if (self.ctx.refresh()) |_| {
                self.readFormationSlotStatsBatch(retry_slots[0..retry_n], &out);
            } else |_| {}
        }
        return out;
    }
    /// 当前队伍页签号（0 起；teamindex 模板左上角 x / 25）。
    pub fn getTeamIndex(self: *const Detect) ?i32 {
        _ = self.frame() orelse return null;
        const r = self.ctx.matchInfo("teamindex", rr(452, 34, 828, 62), 0.05);
        if (r.score >= 0.05) return null;
        return @divTrunc(r.x - 452, 25);
    }

    // ---- OCR 数值 ----

    fn ocrIntOr(self: *const Detect, region: Rect, fallback: i64) i64 {
        return self.ctx.ocrInt(region) catch fallback;
    }

    pub fn getStage(self: *const Detect) i64 {
        return self.ocrIntOr(rr(884, 14, 902, 37), -1);
    }
    pub fn getStageTotal(self: *const Detect) i64 {
        return self.ocrIntOr(rr(912, 13, 932, 38), -1);
    }
    pub fn getAp(self: *const Detect) i64 {
        return @divTrunc(self.ocrIntOr(rr(236, 664, 323, 684), 0), 1000);
    }
    /// 场上从者 HP（pos 0..2，OCR 失败记 0）。
    pub fn getFieldServantHp(self: *const Detect, pos: usize) i64 {
        const x = 200 + 317 * @as(i32, @intCast(pos));
        return self.ocrIntOr(rr(x, 620, x + 93, 644), 0);
    }
    /// 场上从者 NP 充能（pos 0..2，OCR 失败记 -1〔<100 视为未满，安全侧〕）。
    pub fn getFieldServantNp(self: *const Detect, pos: usize) i64 {
        const x = 220 + 317 * @as(i32, @intCast(pos));
        return self.ocrIntOr(rr(x, 655, x + 51, 680), -1);
    }
    /// 批量读取场上从者 HP（仅 positions 里的槽位走一次批 OCR；语义与逐个单条版一致）。
    pub fn getFieldServantHpList(self: *const Detect, positions: []const usize) [3]i64 {
        return self.fieldStatList(positions, .hp);
    }
    /// 批量读取场上从者 NP 充能（仅 positions 里的槽位走一次批 OCR；批失败逐个回退，失败记 -1）。
    pub fn getFieldServantNpList(self: *const Detect, positions: []const usize) [3]i64 {
        return self.fieldStatList(positions, .np);
    }

    const FieldStat = enum { hp, np };

    fn fieldStatList(self: *const Detect, positions: []const usize, kind: FieldStat) [3]i64 {
        const fallback: i64 = if (kind == .hp) 0 else -1;
        var out: [3]i64 = @splat(fallback);
        const rn = @min(positions.len, 3);
        if (rn == 0) return out;
        var rois: [3]vision.Rect = undefined;
        for (positions[0..rn], 0..) |pos, k| {
            const p: i32 = @intCast(pos);
            rois[k] = switch (kind) {
                .hp => rr(200 + 317 * p, 620, 293 + 317 * p, 644),
                .np => rr(220 + 317 * p, 655, 271 + 317 * p, 680),
            };
        }
        const alloc = self.ctx.deps.allocator;
        if (self.ctx.ocrTextBatch(rois[0..rn])) |texts| {
            defer {
                for (texts) |t| {
                    if (t.len > 0) alloc.free(t);
                }
                alloc.free(texts);
            }
            for (texts, 0..) |t, k| out[positions[k]] = ocr_mod.parseDigits(t);
        } else |_| {
            for (0..rn) |k| out[positions[k]] = self.ocrIntOr(rois[k], fallback);
        }
        return out;
    }

    // ---- 卡牌感知 ----

    /// 五张手卡颜色（0=Arts 1=Quick 2=Buster；无命中项回落 0）。
    pub fn getCardColor(self: *const Detect) [5]u8 {
        var out = [_]u8{ 0, 0, 0, 0, 0 };
        const img = self.frame() orelse return out;
        for (&out, 0..) |*v, i| {
            const x = 80 + 257 * @as(i32, @intCast(i));
            if (self.selectBestEarly(img, &.{ "arts", "quick", "buster" }, rr(x, 537, x + 51, 581), 0.2, 0.035)) |idx| {
                v.* = @intCast(idx);
            }
        }
        return out;
    }

    /// 暴击星数 0..10（模板序 CRITICAL1..9,0 的下标 +1；无命中记 0）。
    pub fn getCardCriticalRate(self: *const Detect) [5]u8 {
        var out = [_]u8{ 0, 0, 0, 0, 0 };
        const img = self.frame() orelse return out;
        const names = [_][]const u8{ "critical1", "critical2", "critical3", "critical4", "critical5", "critical6", "critical7", "critical8", "critical9", "critical0" };
        for (&out, 0..) |*v, i| {
            const x = 76 + 257 * @as(i32, @intCast(i));
            if (self.selectBestEarly(img, &names, rr(x, 350, x + 37, 405), 0.06, 0.012)) |idx| {
                v.* = @intCast(idx + 1);
            }
        }
        return out;
    }

    /// 相性 0=普通 1=弱点 2=抗性（前 5 手卡 + 后 3 宝具位）。
    pub fn getCardResist(self: *const Detect) [8]u8 {
        var out: [8]u8 = @splat(0);
        const img = self.frame() orelse return out;
        for (&out, 0..) |*v, i| {
            const region: Rect = if (i < 5)
                rr(180 + 257 * @as(i32, @intCast(i)), 318, 180 + 257 * @as(i32, @intCast(i)) + 46, 417)
            else
                rr(-695 + 232 * @as(i32, @intCast(i)), 54, -649 + 232 * @as(i32, @intCast(i)), 117);
            if (self.selectBestEarly(img, &.{ "weak", "resist" }, region, 0.2, 0.035)) |idx| {
                v.* = @intCast(idx + 1); // weak→1, resist→2
            }
        }
        return out;
    }

    /// 封印态（「指令卡封印」横幅 / 「无法行动」/ 卡色封印图标）。
    pub fn isCardSealed(self: *const Detect) [5]bool {
        var out: [5]bool = @splat(false);
        for (&out, 0..) |*v, i| {
            const x = 76 + 257 * @as(i32, @intCast(i));
            const ix = 44 + 257 * @as(i32, @intCast(i));
            // 国服「指令卡封印」字芯+描边 mask 模板（152×42，与卡色无关）：
            // 正样本（参考帧两张封印卡）0.000~0.010；负样本（未封印卡/受限页/菜单/战斗）≥0.159。
            const text_seal = self.has("battle/card_sealed_text", rr(x - 6, 477, x + 158, 533), 0.10);
            v.* = text_seal or
                self.has("charasealed", rr(x, 479, x + 149, 533), 0.3) or
                self.has("cardsealedarts", rr(ix, 492, ix + 24, 528), 0.14) or
                self.has("cardsealedquick", rr(ix, 492, ix + 24, 528), 0.14) or
                self.has("cardsealedbuster", rr(ix, 492, ix + 24, 528), 0.14);
        }
        return out;
    }

    /// 手卡归属分组（头像条纹互匹配聚类，FGO-py getCardGroup 原算法）：
    /// 第 i 张卡的 (113+257i,460)-(144+257i,472) 条纹作模板，
    /// 在被比卡的 (106+257item,440)-(150+257item,492) 区内找 <0.025 同簇；组号按发现序。
    fn stripSqdiffNormed(img: *const vision.RgbaImage, tx0: i32, ty0: i32, tw: i32, th: i32, roi: vision.Rect) f64 {
        const iw: i32 = @intCast(img.width);
        const ih: i32 = @intCast(img.height);
        if (tx0 < 0 or ty0 < 0 or tx0 + tw > iw or ty0 + th > ih) return 1.0;
        const rx0 = @max(0, roi.x);
        const ry0 = @max(0, roi.y);
        const rx1 = @min(iw, roi.x + roi.w);
        const ry1 = @min(ih, roi.y + roi.h);
        if (rx1 - rx0 < tw or ry1 - ry0 < th) return 1.0;
        const utw: usize = @intCast(tw);
        const uth: usize = @intCast(th);
        const stride: usize = @as(usize, img.width) * 4;
        var tmpl_sq: u64 = 0;
        for (0..uth) |dy| {
            const trow = img.pix[(@as(usize, @intCast(ty0)) + dy) * stride + @as(usize, @intCast(tx0)) * 4 ..];
            for (0..utw) |dx| {
                const p = dx * 4;
                const r: u64 = trow[p];
                const g: u64 = trow[p + 1];
                const b: u64 = trow[p + 2];
                tmpl_sq += r * r + g * g + b * b;
            }
        }
        if (tmpl_sq == 0) return 1.0;
        var best: f64 = 1.0;
        var oy: i32 = ry0;
        while (oy <= ry1 - th) : (oy += 1) {
            var ox: i32 = rx0;
            while (ox <= rx1 - tw) : (ox += 1) {
                var diff_sq: u64 = 0;
                var img_sq: u64 = 0;
                for (0..uth) |dy| {
                    const trow = img.pix[(@as(usize, @intCast(ty0)) + dy) * stride + @as(usize, @intCast(tx0)) * 4 ..];
                    const frow = img.pix[(@as(usize, @intCast(oy)) + dy) * stride + @as(usize, @intCast(ox)) * 4 ..];
                    for (0..utw) |dx| {
                        const p = dx * 4;
                        inline for (0..3) |c| {
                            const tv: i32 = trow[p + c];
                            const fv: i32 = frow[p + c];
                            const d: i32 = fv - tv;
                            diff_sq += @intCast(d * d);
                            img_sq += @intCast(fv * fv);
                        }
                    }
                }
                if (img_sq == 0) continue;
                const denom = @sqrt(@as(f64, @floatFromInt(tmpl_sq)) * @as(f64, @floatFromInt(img_sq)));
                if (denom > 0) {
                    const s = @as(f64, @floatFromInt(diff_sq)) / denom;
                    if (s < best) best = s;
                }
            }
        }
        return best;
    }

    pub fn getCardGroup(self: *Detect) [5]u8 {
        var result = [_]u8{ 255, 255, 255, 255, 255 };
        const img = self.frame() orelse return result;
        var universe = [_]bool{ true, true, true, true, true };
        var remaining: usize = 5;
        var group_idx: u8 = 0;
        while (remaining > 0) {
            var item: usize = 0;
            while (!universe[item]) : (item += 1) {}
            const strip_rect = rr(113 + 257 * @as(i32, @intCast(item)), 460, 144 + 257 * @as(i32, @intCast(item)), 472);
            // 按原算法逐个尝试同簇合并（纯 Zig SQDIFF_NORMED，免除 OpenCV 临时模板分配与往返）：
            var j: usize = 0;
            while (j < 5) : (j += 1) {
                if (!universe[j]) continue;
                const s = if (j == item) 0.0 else stripSqdiffNormed(img, strip_rect.x, strip_rect.y, strip_rect.w, strip_rect.h, rr(106 + 257 * @as(i32, @intCast(j)), 440, 150 + 257 * @as(i32, @intCast(j)), 492));
                if (s < 0.025) {
                    result[j] = group_idx;
                    universe[j] = false;
                    remaining -= 1;
                }
            }
            group_idx += 1;
        }
        return result;
    }

    pub const HouguReadyDetail = struct {
        brightness: f64 = 0,
        sealed_score: f64 = 2.0,
        chara_score: f64 = 2.0,
        sealed: bool = false,
    };

    /// 封印模板判定阈值：字芯 mask 模板正样本约 0.0x；非封印卡实测负样本 0.23~0.51
    /// （最低 0.234 出现在残局无宝具卡位），取 0.15 留出两侧余量。
    const seal_threshold: f64 = 0.15;

    /// 宝具可释放判定（先查充能条亮度 > 55，再查封印模板）。
    /// 封印模板已做字芯 mask（只保留文字/红叉笔画，背景透明），避免旧整块裁图在
    /// 非封印宝具卡/背景上以 ~0.5 分误命中；详细分数供选卡门控日志校准。
    pub fn isHouguReadyDetail(self: *const Detect, detail: *[3]HouguReadyDetail) [3]bool {
        var out = [_]bool{ false, false, false };
        for (&out, 0..) |*v, i| {
            const bx = 144 + 319 * @as(i32, @intCast(i));
            const bright = self.meanBrightness(rr(bx, 679, bx + 12, 684));
            const x = 313 + 231 * @as(i32, @intCast(i));
            const roi = rr(x, 172, x + 202, 258);
            const hs = self.ctx.matchScore("hougusealed", roi);
            const cs = self.ctx.matchScore("charasealed", roi);
            const sealed = hs < seal_threshold or cs < seal_threshold;
            detail[i] = .{
                .brightness = bright,
                .sealed_score = hs,
                .chara_score = cs,
                .sealed = sealed,
            };
            v.* = bright > 55 and !sealed;
        }
        return out;
    }

    pub fn isHouguReady(self: *const Detect) [3]bool {
        var detail: [3]HouguReadyDetail = undefined;
        return self.isHouguReadyDetail(&detail);
    }

    /// 选卡阶段宝具就绪门控：isHouguReady 的亮度+封印启发式在残局空槽（只剩 1~2 骑时）
    /// 或未满充能时会把亮背景/半满槽误判为已满（实测单人 NPC 幕间每回合点不存在的宝具卡 →
    /// 选卡停滞并输掉战斗）。用场上 NP 充能 OCR 复核：读到百分比且 <100 时禁用宝具位；
    /// OCR 后端不可用返回 -1 时保留原启发式结果（兼容测试/降级）。
    pub fn isHouguReadyAtCards(self: *const Detect) [3]bool {
        const np_all = self.getFieldServantNpList(&.{ 0, 1, 2 });
        var detail: [3]HouguReadyDetail = .{ .{}, .{}, .{} };
        var raw = [_]bool{ false, false, false };
        var ready = [_]bool{ false, false, false };
        for (0..3) |i| {
            // 先看 NP OCR：明确 0..99% 时直接判未就绪，省掉无意义的封印模板匹配。
            if (np_all[i] >= 0 and np_all[i] < 100) continue;
            const bx = 144 + 319 * @as(i32, @intCast(i));
            const bright = self.meanBrightness(rr(bx, 679, bx + 12, 684));
            const x = 313 + 231 * @as(i32, @intCast(i));
            const roi = rr(x, 172, x + 202, 258);
            const hs = self.ctx.matchScore("hougusealed", roi);
            const cs = self.ctx.matchScore("charasealed", roi);
            const sealed = hs < seal_threshold or cs < seal_threshold;
            detail[i] = .{
                .brightness = bright,
                .sealed_score = hs,
                .chara_score = cs,
                .sealed = sealed,
            };
            raw[i] = bright > 55 and !sealed;
            if (sealed) {
                ready[i] = false;
            } else if (np_all[i] >= 100) {
                // OCR 确认满充能时以 OCR 为准：缩放帧上充能条亮度均值可能略低于 55
                // （实测 np=100 但 bright=52），亮度启发式只作 OCR 不可用时的兜底。
                ready[i] = true;
            } else {
                ready[i] = raw[i];
            }
        }
        self.ctx.techLogf(
            "debug",
            "宝具门控 np={d},{d},{d} raw={d},{d},{d} -> {d},{d},{d} bright={d:.0},{d:.0},{d:.0} seal={d:.3},{d:.3},{d:.3} chara={d:.3},{d:.3},{d:.3}",
            .{
                np_all[0],                       np_all[1],                       np_all[2],
                @as(u8, @intFromBool(raw[0])),   @as(u8, @intFromBool(raw[1])),   @as(u8, @intFromBool(raw[2])),
                @as(u8, @intFromBool(ready[0])), @as(u8, @intFromBool(ready[1])), @as(u8, @intFromBool(ready[2])),
                detail[0].brightness,            detail[1].brightness,            detail[2].brightness,
                detail[0].sealed_score,          detail[1].sealed_score,          detail[2].sealed_score,
                detail[0].chara_score,           detail[1].chara_score,           detail[2].chara_score,
            },
        );
        return ready;
    }

    /// 当前是否存在技能目标选择覆盖层（右上 cross 提示；友方/敌方选目标界面共用）。
    /// 「请选择对象」覆盖层叉号实测中心 (1098,151)；从者状态弹窗叉号在 (1088,62)，
    /// 故把 y 收到 110..210 区分两者，避免状态弹窗被误当作选人覆盖层。
    pub fn hasSkillSelectionOverlay(self: *const Detect) bool {
        return self.find("cross", rr(1000, 110, 1200, 210), 0.08) != null;
    }

    /// 技能选人对话框的目标列中心（全图 x 坐标）：cross 图标在场时数列高亮列组
    /// （膨胀合并间隔 <66 的亮列组），每组中心即一个可选目标的点击 x。
    /// 点击方把中心与对话框纵带中心组合成点（识别驱动，禁写死点位）。
    pub fn getSkillTargetColumns(self: *const Detect, out_centers: []i32) usize {
        if (!self.hasSkillSelectionOverlay()) return 0;
        const img = self.frame() orelse return 0;
        const alloc = self.ctx.deps.allocator;
        const band = rr(306, 320, 973, 547);
        const x0: i32 = @max(0, band.x);
        const y0: i32 = @max(0, band.y);
        const x1: i32 = @min(@as(i32, @intCast(img.width)), band.x + band.w);
        const y1: i32 = @min(@as(i32, @intCast(img.height)), band.y + band.h);
        if (x0 >= x1 or y0 >= y1) return 0;
        const w: usize = @intCast(x1 - x0);
        const ux0: usize = @intCast(x0);
        const uy0: usize = @intCast(y0);
        const h: usize = @intCast(y1 - y0);
        var col_stack: [667]bool = undefined;
        const use_stack = w <= col_stack.len;
        const col_any = if (use_stack) col_stack[0..w] else (alloc.alloc(bool, w) catch return 0);
        defer if (!use_stack) alloc.free(col_any);
        @memset(col_any, false);
        var ry: usize = 0;
        while (ry < h) : (ry += 1) {
            const row_base = (uy0 + ry) * img.width + ux0;
            var rx: usize = 0;
            while (rx < w) : (rx += 1) {
                if (col_any[rx]) continue;
                const i = (row_base + rx) * 4;
                const m = @max(img.pix[i], @max(img.pix[i + 1], img.pix[i + 2]));
                if (m > 67) col_any[rx] = true;
            }
        }
        var groups: usize = 0;
        var in_group = false;
        var gap: usize = 0;
        var group_start: usize = 0;
        var group_end: usize = 0;
        for (col_any, 0..) |c, x| {
            if (c) {
                if (!in_group) {
                    in_group = true;
                    group_start = x;
                }
                group_end = x;
                gap = 0;
            } else if (in_group) {
                gap += 1;
                if (gap >= 66) {
                    if (groups < out_centers.len) {
                        out_centers[groups] = x0 + @as(i32, @intCast((group_start + group_end) / 2));
                    }
                    groups += 1;
                    in_group = false;
                }
            }
        }
        if (in_group and groups < out_centers.len) {
            out_centers[groups] = x0 + @as(i32, @intCast((group_start + group_end) / 2));
            groups += 1;
        }
        return groups;
    }

    /// 技能选人对话框的目标数（列组计数）。
    pub fn getSkillTargetCount(self: *const Detect) u8 {
        var buf: [16]i32 = undefined;
        return @intCast(self.getSkillTargetColumns(&buf));
    }

    // ---- 敌方选中态（职阶框蓝边，参考 MaaFgo 战斗_敌人N_选中 / 双排敌人N_选中） ----

    const EnemyTargetRois = struct {
        top: Rect,
        left: Rect,
        min_hits: usize,
    };

    /// 单排 3 敌：职阶菱形框上尖与左尖 ROI（1280x720，MaaFgo 同款区域）。
    const single_row_target_rois = [_]EnemyTargetRois{
        .{ .top = .{ .x = 24, .y = 0, .w = 40, .h = 17 }, .left = .{ .x = 0, .y = 29, .w = 21, .h = 29 }, .min_hits = 30 },
        .{ .top = .{ .x = 274, .y = 0, .w = 40, .h = 17 }, .left = .{ .x = 245, .y = 29, .w = 26, .h = 29 }, .min_hits = 30 },
        .{ .top = .{ .x = 524, .y = 0, .w = 40, .h = 17 }, .left = .{ .x = 495, .y = 29, .w = 26, .h = 29 }, .min_hits = 30 },
    };
    /// 双排 6 敌：各位置独立标定 ROI（MaaFgo 双排敌人N_选中 同款区域）。
    /// 顺序与 getEnemyClass/getEnemyHp/enemyClickRectGrid2 对齐：0..2 上排，3..5 下排。
    /// 旧表是下排在前、上排在后，导致选目标点到另一排（HP 读上排、点击下排）。
    const double_row_target_rois = [_]EnemyTargetRois{
        .{ .top = .{ .x = 131, .y = 1, .w = 23, .h = 14 }, .left = .{ .x = 104, .y = 21, .w = 17, .h = 22 }, .min_hits = 15 },
        .{ .top = .{ .x = 331, .y = 1, .w = 23, .h = 14 }, .left = .{ .x = 304, .y = 21, .w = 17, .h = 22 }, .min_hits = 15 },
        .{ .top = .{ .x = 531, .y = 1, .w = 23, .h = 14 }, .left = .{ .x = 504, .y = 21, .w = 17, .h = 22 }, .min_hits = 15 },
        .{ .top = .{ .x = 31, .y = 100, .w = 23, .h = 14 }, .left = .{ .x = 4, .y = 120, .w = 17, .h = 22 }, .min_hits = 15 },
        .{ .top = .{ .x = 231, .y = 100, .w = 23, .h = 14 }, .left = .{ .x = 204, .y = 120, .w = 17, .h = 22 }, .min_hits = 15 },
        .{ .top = .{ .x = 431, .y = 100, .w = 23, .h = 14 }, .left = .{ .x = 404, .y = 120, .w = 17, .h = 22 }, .min_hits = 15 },
    };

    pub const EnemyTargetProbe = struct {
        top_hits: usize = 0,
        left_hits: usize = 0,
        min_hits: usize = 0,
        targeted: bool = false,
    };

    /// 选中框亮蓝描边像素判据（2026-12-15 MuMu 实机 1280x720 校准：
    /// 敌3 选中时上尖/左尖命中 87/94，未选中敌位 0~1；HSV H≈170~230°、S≥80/255、V≥150/255）。
    fn targetBlueRgb(r: u8, g: u8, b: u8) bool {
        const max_v = @max(r, @max(g, b));
        const min_v = @min(r, @min(g, b));
        if (max_v < 150) return false;
        const delta: u32 = @as(u32, max_v) - @as(u32, min_v);
        if (delta == 0) return false;
        const sat: u32 = delta * 255 / @as(u32, max_v);
        if (sat < 80) return false;
        const ri: i32 = r;
        const gi: i32 = g;
        const bi: i32 = b;
        const di: i32 = @intCast(delta);
        var hue: i32 = undefined;
        if (max_v == r) {
            hue = @divTrunc(60 * (gi - bi), di);
        } else if (max_v == g) {
            hue = 120 + @divTrunc(60 * (bi - ri), di);
        } else {
            hue = 240 + @divTrunc(60 * (ri - gi), di);
        }
        if (hue < 0) hue += 360;
        return hue >= 170 and hue <= 230;
    }

    fn countTargetBlueInRect(img: *const vision.RgbaImage, region: Rect) usize {
        const x0: i32 = @max(0, region.x);
        const y0: i32 = @max(0, region.y);
        const x1: i32 = @min(@as(i32, @intCast(img.width)), region.x + region.w);
        const y1: i32 = @min(@as(i32, @intCast(img.height)), region.y + region.h);
        if (x0 >= x1 or y0 >= y1) return 0;
        var hits: usize = 0;
        var y = y0;
        while (y < y1) : (y += 1) {
            const row_base = @as(usize, @intCast(y)) * img.width;
            var x = x0;
            while (x < x1) : (x += 1) {
                const i = (row_base + @as(usize, @intCast(x))) * 4;
                if (targetBlueRgb(img.pix[i], img.pix[i + 1], img.pix[i + 2])) hits += 1;
            }
        }
        return hits;
    }

    fn targetRoiFor(self: *const Detect, pos: usize) ?EnemyTargetRois {
        if (self.enemy_grid == 2) {
            if (pos >= double_row_target_rois.len) return null;
            return double_row_target_rois[pos];
        }
        if (pos >= single_row_target_rois.len) return null;
        return single_row_target_rois[pos];
    }

    /// 探测某敌位蓝框选中态：职阶框上尖与左尖两 ROI 须同时达到命中阈值。
    pub fn probeEnemyTarget(self: *const Detect, pos: usize) EnemyTargetProbe {
        const pair = self.targetRoiFor(pos) orelse return .{};
        const img = self.frame() orelse return .{ .min_hits = pair.min_hits };
        const top = countTargetBlueInRect(img, pair.top);
        const left = countTargetBlueInRect(img, pair.left);
        return .{
            .top_hits = top,
            .left_hits = left,
            .min_hits = pair.min_hits,
            .targeted = top >= pair.min_hits and left >= pair.min_hits,
        };
    }

    /// 当前敌位是否已带蓝色选中框（目标选中标识）；已选中时禁止再次点击，
    /// 否则 FGO 会弹出敌方「状态变化详细」窗口而不是切换目标。
    pub fn isEnemyTargeted(self: *const Detect, pos: usize) bool {
        return self.probeEnemyTarget(pos).targeted;
    }

    // ---- 敌方 ----

    const ClassScale = enum { s75, s95, s100, s125 };

    /// 构建缩放职阶模板缓存（75 / 95 / 100 / 125）；条目自持 name 副本，
    /// 与 freeClassList 对称释放。
    fn classCache(self: *Detect, scale: ClassScale) ?[]ClassTmpl {
        const alloc = self.ctx.deps.allocator;
        const store = self.ctx.deps.templates orelse return null;
        const names = store.names("class") catch return null;
        defer templates_mod.freeNames(alloc, names);
        var list: std.ArrayList(ClassTmpl) = .empty;
        errdefer {
            for (list.items) |ct| alloc.free(ct.name);
            list.deinit(alloc);
        }
        const scaled_dir: []const u8 = switch (scale) {
            .s75 => "class75",
            .s95 => "class95",
            .s100 => "class",
            .s125 => "class125",
        };
        for (names) |name| {
            // names("class") 返回不带前缀的 stem（如 "6-0"）。
            // 直接复用 TemplateStore.load 的缓存模板，保证与 MCP match 同源同 mask。
            var scaled_buf: [128]u8 = undefined;
            const scaled_name = std.fmt.bufPrint(&scaled_buf, "{s}/{s}", .{ scaled_dir, name }) catch continue;
            const tmpl = store.load(scaled_name) catch continue;
            const owned_name = alloc.dupe(u8, name) catch continue;
            list.append(alloc, .{ .name = owned_name, .tmpl = tmpl }) catch {
                alloc.free(owned_name);
                continue;
            };
        }
        self.ctx.logf("debug", "职阶模板 scale={s} names={d} loaded={d}", .{ scaled_dir, names.len, list.items.len });
        return list.toOwnedSlice(alloc) catch return null;
    }

    fn classIdOf(name: []const u8) ?i32 {
        const dash = std.mem.indexOfScalar(u8, name, '-') orelse return null;
        return std.fmt.parseInt(i32, name[0..dash], 10) catch null;
    }

    const ClassScore = struct { cls: ?i32, score: f64 };

    fn selectClassScore(self: *Detect, scale: ClassScale, region: Rect, threshold: f64) ClassScore {
        if (self.ctx.deps.templates) |st| {
            const ep = st.evictionEpoch();
            if (ep != self.class_epoch) {
                const alloc = self.ctx.deps.allocator;
                if (self.class_75) |l| freeClassList(alloc, l);
                if (self.class_95) |l| freeClassList(alloc, l);
                if (self.class_100) |l| freeClassList(alloc, l);
                if (self.class_125) |l| freeClassList(alloc, l);
                self.class_75 = null;
                self.class_95 = null;
                self.class_100 = null;
                self.class_125 = null;
                self.class_epoch = ep;
            }
        }
        const cache: *?[]ClassTmpl = switch (scale) {
            .s75 => &self.class_75,
            .s95 => &self.class_95,
            .s100 => &self.class_100,
            .s125 => &self.class_125,
        };
        if (cache.* == null) {
            if (self.ctx.deps.templates) |st| self.class_epoch = st.evictionEpoch();
            cache.* = self.classCache(scale);
        }
        const list = cache.* orelse return .{ .cls = null, .score = std.math.inf(f64) };
        _ = self.frame() orelse return .{ .cls = null, .score = std.math.inf(f64) };
        var best_idx: ?usize = null;
        var best: f64 = std.math.inf(f64);
        const early_stop: f64 = if (threshold <= 0.25) 0.035 else 0;
        if (list.len <= 64) {
            var tmpls: [64]?*const vision.Template = @splat(null);
            for (list, 0..) |ct, i| tmpls[i] = ct.tmpl;
            const r = self.ctx.selectBestTemplateEarly(tmpls[0..list.len], region, threshold, early_stop);
            best_idx = r.index;
            best = r.score;
        } else {
            for (list, 0..) |ct, i| {
                const s = self.ctx.matchScoreTemplate(ct.tmpl, region);
                if (s < best) {
                    best = s;
                    best_idx = i;
                    // 真实职阶匹配常在 0.013~0.035，相邻误类 >=0.14；命中极低分提前结束扫描。
                    if (early_stop > 0 and best < early_stop) break;
                }
            }
        }
        if (best_idx) |idx| {
            self.ctx.logf("debug", "职阶匹配 x={d} best={s} score={d:.4}", .{ region.x, list[idx].name, best });
        } else {
            self.ctx.logf("debug", "职阶匹配 x={d} 无模板", .{region.x});
        }
        if (best_idx == null or best >= threshold) return .{ .cls = null, .score = best };
        return .{ .cls = classIdOf(list[best_idx.?].name), .score = best };
    }

    fn selectClassWithThreshold(self: *Detect, scale: ClassScale, region: Rect, threshold: f64) ?i32 {
        return self.selectClassScore(scale, region, threshold).cls;
    }

    /// 职阶判定（缩放档 75 / 95 / 100 / 125；无命中返回 null）。
    fn selectClass(self: *Detect, scale: ClassScale, region: Rect) ?i32 {
        return self.selectClassWithThreshold(scale, region, 0.18);
    }

    /// 阵型判定：先测与 6 敌区几何完全无重叠的 3 敌第 0 槽 (5..97, 2..76)；
    /// 高置信命中 (<0.05) 直判 grid=0，未命中的 3 敌也会把 slot0 结果缓存，消除 getEnemyClass(0) 二次扫描。
    /// 6 敌小图模板必须高置信命中（实测真匹配 0.013~0.035，相邻误类 >=0.14）；旧 0.18 阈值会把
    /// 兽阶/特殊单 Boss（x=5 不识别）的 0.17 弱匹配误判成 grid=2，随后 getEnemyHpAll 用错 ROI
    /// 把 30 万血 Boss 读成 2,000~23,000，AI 误以为残血而放弃宝具。低置信一律回退 3 敌布局。
    pub fn setupEnemyGrid(self: *Detect) u8 {
        self.prefetched_enemy0_valid = false;
        self.prefetched_enemy0_cls = null;
        const r0 = self.selectClassScore(.s95, rr(5, 2, 97, 76), 0.18);
        if (r0.cls != null and r0.score < 0.05) {
            self.enemy_grid = 0;
            self.prefetched_enemy0_cls = r0.cls;
            self.prefetched_enemy0_valid = true;
            return self.enemy_grid;
        }
        for (0..3) |i| {
            const x = 110 + 200 * @as(i32, @intCast(i));
            const g2 = self.selectClassScore(.s75, rr(x, 1, x + 63, 48), 0.08);
            if (g2.cls != null) {
                self.enemy_grid = 2;
                return self.enemy_grid;
            }
        }
        self.enemy_grid = 0;
        self.prefetched_enemy0_cls = r0.cls;
        self.prefetched_enemy0_valid = true;
        return self.enemy_grid;
    }

    fn hasBrightHpInk(self: *const Detect, region: Rect) bool {
        const img = self.frame() orelse return false;
        const x0: i32 = @max(0, region.x);
        const y0: i32 = @max(0, region.y);
        const x1: i32 = @min(@as(i32, @intCast(img.width)), region.x + region.w);
        const y1: i32 = @min(@as(i32, @intCast(img.height)), region.y + region.h);
        if (x0 >= x1 or y0 >= y1) return false;
        var hits: usize = 0;
        var y = y0;
        while (y < y1) : (y += 2) {
            var x = x0;
            while (x < x1) : (x += 2) {
                const idx = (@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4;
                if (img.pix[idx] >= 170 and img.pix[idx + 1] >= 170 and img.pix[idx + 2] >= 170) {
                    hits += 1;
                    if (hits >= 4) return true;
                }
            }
        }
        return false;
    }

    /// 敌方 HP（pos 0..5；grid0 仅前 3 位有效，其余记 0；无亮字像素提前跳过 OCR）。
    pub fn getEnemyHp(self: *const Detect, pos: usize) i64 {
        const roi = if (self.enemy_grid == 2) blk: {
            if (pos >= 6) return 0;
            const x: i32 = 190 + @as(i32, @intCast(pos % 3)) * 200 - @as(i32, @intCast(pos / 3)) * 100;
            const y: i32 = 28 + @as(i32, @intCast(pos / 3)) * 99;
            break :blk rr(x, y, x + 97, y + 25);
        } else blk: {
            if (pos > 2) return 0;
            const x: i32 = 100 + 250 * @as(i32, @intCast(pos));
            break :blk rr(x, 40, x + 122, 65);
        };
        if (!self.hasBrightHpInk(roi)) return 0;
        return self.ocrIntOr(roi, 0);
    }

    pub fn getEnemyHpAll(self: *const Detect) [6]i64 {
        var out: [6]i64 = @splat(0);
        const n: usize = if (self.enemy_grid == 2) 6 else 3;
        var rois: [6]vision.Rect = undefined;
        var pos_map: [6]usize = undefined;
        var rn: usize = 0;
        for (0..n) |pos| {
            const roi = if (self.enemy_grid == 2) blk: {
                const x: i32 = 190 + @as(i32, @intCast(pos % 3)) * 200 - @as(i32, @intCast(pos / 3)) * 100;
                const y: i32 = 28 + @as(i32, @intCast(pos / 3)) * 99;
                break :blk rr(x, y, x + 97, y + 25);
            } else blk: {
                const x: i32 = 100 + 250 * @as(i32, @intCast(pos));
                break :blk rr(x, 40, x + 122, 65);
            };
            if (!self.hasBrightHpInk(roi)) continue;
            rois[rn] = roi;
            pos_map[rn] = pos;
            rn += 1;
        }
        if (rn == 0) return out;
        const alloc = self.ctx.deps.allocator;
        if (self.ctx.ocrTextBatch(rois[0..rn])) |texts| {
            defer {
                for (texts) |t| {
                    if (t.len > 0) alloc.free(t);
                }
                alloc.free(texts);
            }
            for (texts, 0..) |t, k| out[pos_map[k]] = ocr_mod.parseDigits(t);
        } else |_| {
            for (0..rn) |k| out[pos_map[k]] = self.ctx.ocrInt(rois[k]) catch 0;
        }
        return out;
    }

    /// 充能图标计数（结果矩阵 <0.1 的连通域数，4-连通；源 _count 语义）。
    fn countComponents(self: *const Detect, img: *const vision.RgbaImage, tmpl: *const vision.Template, region: Rect) usize {
        _ = img;
        if (tmpl.width == 0 or region.w < @as(i32, @intCast(tmpl.width)) or region.h < @as(i32, @intCast(tmpl.height))) return 0;
        const m = self.ctx.ocvReady() orelse return 0;
        const t0 = std.Io.Timestamp.now(self.ctx.deps.io, .awake).toNanoseconds();
        // ABI v4：一次 matchTemplate 得到整区结果矩阵，C++ 侧统计阈值连通域；
        // 旧 DLL（缺 ocv_count_components）或区域越界时回退逐点 scoreAt。
        const cnt = m.countComponents(tmpl, region, 0.1) orelse self.countComponentsSlow(m, tmpl, region);
        if (self.ctx.recogLogEnabled()) {
            const ms: f64 = @as(f64, @floatFromInt(@max(0, std.Io.Timestamp.now(self.ctx.deps.io, .awake).toNanoseconds() - t0))) / 1_000_000.0;
            const area: i64 = @as(i64, @max(region.w, 0)) * @as(i64, @max(region.h, 0));
            const nm = if (tmpl.name.len > 0) tmpl.name else "charge_small";
            self.ctx.techLogf(
                "info",
                "[match] op=cc fg={d} name={s} r={d},{d},{d},{d} ra={d} full=0 thr=0.100 sc=- hit={d} cnt={d} calc=1 n=1 ms={d:.2}",
                .{ self.ctx.frame_gen, nm, region.x, region.y, region.w, region.h, area, if (cnt > 0) @as(u8, 1) else 0, cnt, ms },
            );
        }
        return cnt;
    }

    fn countComponentsSlow(self: *const Detect, m: *opencv_shim.Matcher, tmpl: *const vision.Template, region: Rect) usize {
        const alloc = self.ctx.deps.allocator;
        const gw: usize = @intCast(region.w - @as(i32, @intCast(tmpl.width)) + 1);
        const gh: usize = @intCast(region.h - @as(i32, @intCast(tmpl.height)) + 1);
        const grid = alloc.alloc(bool, gw * gh) catch return 0;
        defer alloc.free(grid);
        var gy: usize = 0;
        while (gy < gh) : (gy += 1) {
            var gx: usize = 0;
            while (gx < gw) : (gx += 1) {
                const s = m.scoreAt(tmpl, region.x + @as(i32, @intCast(gx)), region.y + @as(i32, @intCast(gy)));
                grid[gy * gw + gx] = s < 0.1;
            }
        }
        var seen = alloc.alloc(bool, gw * gh) catch return 0;
        defer alloc.free(seen);
        @memset(seen, false);
        var components: usize = 0;
        var stack: std.ArrayList(usize) = .empty;
        defer stack.deinit(alloc);
        for (grid, 0..) |on, idx| {
            if (!on or seen[idx]) continue;
            components += 1;
            stack.clearRetainingCapacity();
            stack.append(alloc, idx) catch return components;
            seen[idx] = true;
            while (stack.pop()) |cur| {
                const cx = cur % gw;
                const cy = cur / gw;
                const neigh = [_]struct { dx: i64, dy: i64 }{
                    .{ .dx = 1, .dy = 0 }, .{ .dx = -1, .dy = 0 },
                    .{ .dx = 0, .dy = 1 }, .{ .dx = 0, .dy = -1 },
                };
                for (neigh) |n| {
                    const nx = @as(i64, @intCast(cx)) + n.dx;
                    const ny = @as(i64, @intCast(cy)) + n.dy;
                    if (nx < 0 or ny < 0 or nx >= @as(i64, @intCast(gw)) or ny >= @as(i64, @intCast(gh))) continue;
                    const ni: usize = @intCast(@as(usize, @intCast(@as(u64, @intCast(ny)))) * gw + @as(usize, @intCast(@as(u64, @intCast(nx)))));
                    if (grid[ni] and !seen[ni]) {
                        seen[ni] = true;
                        stack.append(alloc, ni) catch continue;
                    }
                }
            }
        }
        return components;
    }

    fn chargeSmall(self: *Detect) ?*[3]vision.Template {
        if (self.charge_small != null) return &self.charge_small.?;
        const alloc = self.ctx.deps.allocator;
        const store = self.ctx.deps.templates orelse return null;
        var arr: [3]vision.Template = undefined;
        for (0..3) |i| {
            var name_buf: [24]u8 = undefined;
            const name = std.fmt.bufPrint(&name_buf, "charge{d}", .{i}) catch return null;
            var raw = store.loadImage(name) catch return null;
            defer raw.deinit(alloc);
            const tw: u32 = @max(1, @as(u32, @intFromFloat(@round(@as(f64, @floatFromInt(raw.width)) * 0.77))));
            const th: u32 = @max(1, @as(u32, @intFromFloat(@round(@as(f64, @floatFromInt(raw.height)) * 0.77))));
            var scaled = self.resizeImage(&raw, tw, th) catch return null;
            defer scaled.deinit(alloc);
            arr[i] = vision.makeTemplate(alloc, &scaled, "") catch return null;
        }
        self.charge_small = arr;
        return &self.charge_small.?;
    }

    /// 敌方充能计数 (a,b] 形如源 getEnemyNp 返回：charge2>0 时 (c2,c2)，
    /// 否则 (c1, c0+c1)。判满充条件为 b>0 and a==b。
    pub fn getEnemyNp(self: *Detect, pos: usize) [2]i32 {
        const img = self.frame() orelse return .{ 0, 0 };
        const store = self.ctx.deps.templates orelse return .{ 0, 0 };
        if (self.enemy_grid == 2) {
            const small = self.chargeSmall() orelse return .{ 0, 0 };
            const x: i32 = 231 + @as(i32, @intCast(pos % 3)) * 200 - @as(i32, @intCast(pos / 3)) * 100;
            const y: i32 = 49 + @as(i32, @intCast(pos / 3)) * 99;
            const region = rr(x, y, x + 80, y + 23);
            const c2: i32 = @intCast(self.countComponents(img, &small[2], region));
            if (c2 > 0) return .{ c2, c2 };
            const c1: i32 = @intCast(self.countComponents(img, &small[1], region));
            const c0: i32 = @intCast(self.countComponents(img, &small[0], region));
            return .{ c1, c0 + c1 };
        }
        if (pos > 2) return .{ 0, 0 };
        const x: i32 = 160 + 250 * @as(i32, @intCast(pos));
        const region = rr(x, 67, x + 90, 88);
        var counts = [_]i32{ 0, 0, 0 };
        for (0..3) |i| {
            var name_buf: [24]u8 = undefined;
            const name = std.fmt.bufPrint(&name_buf, "charge{d}", .{i}) catch continue;
            const tmpl = store.load(name) catch continue;
            counts[i] = @intCast(self.countComponents(img, tmpl, region));
        }
        if (counts[2] > 0) return .{ counts[2], counts[2] };
        return .{ counts[1], counts[0] + counts[1] };
    }

    /// 卡面从者槽位归属（hint 为前排三位从者 id；每张卡在三者头像中取 argmin 槽位）。
    /// 对未知身份/缺卡图模板的从者改用 getCardGroup() 聚类（偏移 +3），避免全并入 0 号位误连携。
    pub fn getCardServantSlot(self: *Detect, hint: [3]i32) [5]u8 {
        var out = [_]u8{ 0, 0, 0, 0, 0 };
        _ = self.frame() orelse return out;
        var unknown_mask: [5]bool = @splat(false);
        var has_unknown = false;
        for (&out, 0..) |*slot, i| {
            const x = 76 + 257 * @as(i32, @intCast(i));
            const region = rr(x, 431, x + 108, 498);
            var best: f64 = std.math.inf(f64);
            var best_slot: u8 = 0;
            for (hint, 0..) |sid, s| {
                if (sid == 0) continue;
                const chunks = self.servantChunks(sid, "card", 47);
                for (chunks) |*tmpl| {
                    if (tmpl.width > @as(u32, @intCast(region.w)) or
                        tmpl.height > @as(u32, @intCast(region.h))) continue;
                    const sc = self.ctx.matchScoreTemplate(tmpl, region);
                    if (sc < best) {
                        best = sc;
                        best_slot = @intCast(s);
                        if (best < 0.06) break;
                    }
                }
                if (best < 0.06) break;
            }
            if (best >= 0.30) {
                unknown_mask[i] = true;
                has_unknown = true;
            }
            slot.* = best_slot;
        }
        if (has_unknown) {
            const grp = self.getCardGroup();
            applyCardGroupFallback(&out, unknown_mask, grp);
        }
        return out;
    }

    /// 把 getCardGroup() 的簇号回填到未识别从者的卡位；255 等失败哨兵跳过，防止 3 + grp u8 溢出。
    pub fn applyCardGroupFallback(out: *[5]u8, unknown_mask: [5]bool, grp: [5]u8) void {
        for (0..5) |i| {
            if (unknown_mask[i] and grp[i] < 252) out[i] = 3 + grp[i];
        }
    }

    /// 场上第 pos 位从者的职阶（125% 档模板；无命中 null）。
    pub fn getFieldServantClassRank(self: *Detect, pos: usize) ?i32 {
        const x = 13 + 318 * @as(i32, @intCast(pos));
        const rank = self.selectClass(.s125, rr(x, 618, x + 104, 702));
        // 身份识别依赖职阶；先留一条 debug 级证据，便于阈值校准（不影响正常日志）。
        self.ctx.logf("debug", "职阶识别 slot={d} -> {?d}", .{ pos, rank });
        return rank;
    }

    /// 按行高切片加载 servant/<id>/<kind>.png（源 FGO-py readSplit ）。
    /// 按 id 缓存并设 FIFO 容量上限（24 名从者）；缺失资源返回空表（新从者不猜身份）。
    fn servantChunks(self: *Detect, id: i32, kind: []const u8, row_h: u32) []vision.Template {
        const alloc = self.ctx.deps.allocator;
        const is_portrait = std.mem.eql(u8, kind, "portrait");
        const cache = if (is_portrait) &self.portrait_cache else &self.card_cache;
        const order = if (is_portrait) &self.portrait_order else &self.card_order;
        const order_len = if (is_portrait) &self.portrait_order_len else &self.card_order_len;
        if (cache.get(id)) |hit| return hit;
        const store = self.ctx.deps.templates orelse return &.{};
        var name_buf: [64]u8 = undefined;
        const name = std.fmt.bufPrint(&name_buf, "servant/{d}/{s}", .{ id, kind }) catch return &.{};
        var img = store.loadImage(name) catch return &.{};
        defer img.deinit(alloc);

        var list: std.ArrayList(vision.Template) = .empty;
        var y: u32 = 0;
        while (y + row_h <= img.height) : (y += row_h) {
            var chunk = self.cropImage(&img, .{
                .x = 0,
                .y = @intCast(y),
                .w = @intCast(img.width),
                .h = @intCast(row_h),
            }) catch continue;
            defer chunk.deinit(alloc);
            const tmpl = vision.makeTemplate(alloc, &chunk, "") catch continue;
            list.append(alloc, tmpl) catch {
                vision.deinitTemplate(alloc, &tmpl);
                break;
            };
        }
        const owned = list.toOwnedSlice(alloc) catch {
            for (list.items) |t| {
                vision.deinitTemplate(alloc, &t);
            }
            list.deinit(alloc);
            return &.{};
        };
        if (order_len.* >= order.len) {
            const evict_id = order[0];
            var k: usize = 1;
            while (k < order.len) : (k += 1) order[k - 1] = order[k];
            order_len.* = order.len - 1;
            if (cache.fetchRemove(evict_id)) |rem| {
                for (rem.value) |*t| vision.deinitTemplate(alloc, t);
                alloc.free(rem.value);
            }
        }
        cache.put(alloc, id, owned) catch {
            for (owned) |t| {
                vision.deinitTemplate(alloc, &t);
            }
            alloc.free(owned);
            return &.{};
        };
        order[order_len.*] = id;
        order_len.* += 1;
        return owned;
    }

    /// 场上第 pos 位从者身份：职阶过滤候选后，用 portrait 切片做 argmin；
    /// 最佳分数 >= 0.35 视为不可信并返回 0。
    pub fn getFieldServantIdWithClass(self: *Detect, pos: usize, cls: i32, rows: []const tables.ServantRow) i32 {
        _ = self.frame() orelse return 0;
        const x = 120 + 318 * @as(i32, @intCast(pos));
        const region = rr(x, 421, x + 87, 490);
        var best_id: i32 = 0;
        var best: f64 = std.math.inf(f64);
        var hint_id: i32 = 0;
        if (pos < 6 and team_mod.cache(self.ctx).valid and team_mod.cache(self.ctx).servant_classes[pos] == cls) {
            hint_id = team_mod.cache(self.ctx).servant_ids[pos];
        }
        if (hint_id != 0) {
            // 编队确认页/攻略编队写入的已知识别结果优先于 81x63 portrait SQDIFF 猜测：
            // 同一职阶的相近立绘（如杀阶 314 与 75）分数差极小，模板 argmin 会串人。
            // 仅当缓存完整且职阶一致时才采信；缓存为空或换人后由战斗首回合识别重建。
            var hint_score: f64 = 2.0;
            const chunks = self.servantChunks(hint_id, "portrait", 63);
            for (chunks) |*tmpl| {
                if (tmpl.width > @as(u32, @intCast(region.w)) or
                    tmpl.height > @as(u32, @intCast(region.h))) continue;
                const s = self.ctx.matchScoreTemplate(tmpl, region);
                if (s < hint_score) hint_score = s;
            }
            self.ctx.logf("debug", "从者身份(编队缓存) slot={d} cls={d} id={d} score={d:.3}", .{ pos, cls, hint_id, hint_score });
            return hint_id;
        }
        var cand_buf: [600]i32 = undefined;
        const n = tables.classServantIds(rows, cls, &cand_buf);
        var i: usize = 0;
        while (i < n) : (i += 1) {
            if (cand_buf[i] == hint_id) continue;
            const chunks = self.servantChunks(cand_buf[i], "portrait", 63);
            for (chunks) |*tmpl| {
                if (tmpl.width > @as(u32, @intCast(region.w)) or
                    tmpl.height > @as(u32, @intCast(region.h))) continue;
                const s = self.ctx.matchScoreTemplate(tmpl, region);
                if (s < best) {
                    best = s;
                    best_id = cand_buf[i];
                    if (best < 0.045) break;
                }
            }
            if (best < 0.045) break;
        }
        if (best >= 0.35) {
            self.ctx.logf("debug", "从者身份不可信 slot={d} cls={d} best={d} score={d:.3}", .{ pos, cls, best_id, best });
            return 0;
        }
        self.ctx.logf("debug", "从者身份 slot={d} cls={d} id={d} score={d:.3}", .{ pos, cls, best_id, best });
        return best_id;
    }

    pub fn getFieldServantId(self: *Detect, pos: usize, rows: []const tables.ServantRow) i32 {
        const cls = self.getFieldServantClassRank(pos) orelse return 0;
        return self.getFieldServantIdWithClass(pos, cls, rows);
    }

    // ---- 死亡/abandon 监视（头像指纹 + 助战标记变化） ----

    fn samplePortrait(self: *const Detect, pos: usize) ?[watch_sample_bytes]u8 {
        if (pos >= 3) return null;
        const img = self.frame() orelse return null;
        const x0: usize = 130 + 318 * pos;
        const y0: usize = 426;
        const x1: usize = 197 + 318 * pos;
        const y1: usize = 494;
        if (x1 > img.width or y1 > img.height) return null;
        if (img.pix.len < (y1 - 1) * img.width * 4 + x1 * 4) return null;

        var out: [watch_sample_bytes]u8 = undefined;
        var k: usize = 0;
        var gy: usize = 0;
        while (gy < watch_grid_n) : (gy += 1) {
            const y = y0 + gy * 5;
            var gx: usize = 0;
            while (gx < watch_grid_n) : (gx += 1) {
                const x = x0 + gx * 5;
                const i = (y * img.width + x) * 4;
                out[k] = img.pix[i];
                out[k + 1] = img.pix[i + 1];
                out[k + 2] = img.pix[i + 2];
                k += 3;
            }
        }
        return out;
    }

    fn portraitSqdiffNormed(a: *const [watch_sample_bytes]u8, b: *const [watch_sample_bytes]u8) f32 {
        var diff_sq: f64 = 0;
        var norm_a: f64 = 0;
        var norm_b: f64 = 0;
        for (a, b) |pa, pb| {
            const fa: f64 = @floatFromInt(pa);
            const fb: f64 = @floatFromInt(pb);
            const d = fa - fb;
            diff_sq += d * d;
            norm_a += fa * fa;
            norm_b += fb * fb;
        }
        const denom = @sqrt(norm_a * norm_b);
        if (denom <= 1.0) return if (diff_sq <= 1.0) 0.0 else 1.0;
        return @floatCast(diff_sq / denom);
    }

    pub fn updateServantWatch(self: *Detect, pos: usize, friend_now: bool) void {
        if (pos >= 3) return;
        if (self.samplePortrait(pos)) |patch| {
            self.watch_patch[pos] = patch;
            self.watch_ready[pos] = true;
        } else {
            self.watch_ready[pos] = false;
        }
        self.watch_friend[pos] = friend_now;
    }

    pub fn setupServantDead(self: *Detect, friend: [3]bool) void {
        for (0..3) |i| self.updateServantWatch(i, friend[i]);
    }

    /// 第 pos 位是否已阵亡（头像区域 SQDIFF_NORMED > 0.08 或助战标记变化）。
    /// 对标 FGO-py `_asyncImageChange((130+318*i, 426, 197+318*i, 494), threshold=.02)`，
    /// 真实阵亡/换人头像差异通常 >=0.20；提高到 0.08 以免 buff 光效/粒子闪光在续战回合误触，
    /// 省去每次约 245ms 的阵亡复核等待与额外抓帧。
    pub fn isServantDead(self: *Detect, pos: usize, friend_now: bool) bool {
        if (pos >= 3 or !self.watch_ready[pos]) return false;
        if (friend_now != self.watch_friend[pos]) return true;
        const curr = self.samplePortrait(pos) orelse return false;
        return portraitSqdiffNormed(&self.watch_patch[pos], &curr) > 0.08;
    }

    // ---- 测试辅助：供 turn 的贴图场景复用（同文件测试）
};

test "detect 判定矩形与原 FGO-py 一致（isTurnBegin 区）" {
    const r = rr(1155, 635, 1210, 682);
    try std.testing.expectEqual(@as(i32, 1155), r.x);
    try std.testing.expectEqual(@as(i32, 635), r.y);
    try std.testing.expectEqual(@as(i32, 55), r.w);
    try std.testing.expectEqual(@as(i32, 47), r.h);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 }, default_rect);
}

test "isTurnBegin 命中与未命中" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "games/fgo/templates");
    defer store.deinit();
    store.region = "cn";

    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{ .allocator = alloc, .io = std.testing.io, .templates = &store, .token = &token });
    defer ctx.deinit();
    var detect = Detect.init(&ctx);
    defer detect.deinit();

    const buildFrame = struct {
        fn call(a: std.mem.Allocator, s: *templates_mod.TemplateStore, atx: i32, aty: i32) !vision.RgbaImage {
            const pix = try a.alloc(u8, 1280 * 720 * 4);
            var y: u32 = 0;
            while (y < 720) : (y += 1) {
                var x: u32 = 0;
                while (x < 1280) : (x += 1) {
                    const i = (@as(usize, y) * 1280 + x) * 4;
                    pix[i] = @intCast(x % 251);
                    pix[i + 1] = @intCast(y % 241);
                    pix[i + 2] = @intCast((x + y) % 239);
                    pix[i + 3] = 255;
                }
            }
            var tmpl_img = s.loadImage("attack") catch |err| {
                a.free(pix);
                return err;
            };
            defer tmpl_img.deinit(a);
            var py: u32 = 0;
            while (py < tmpl_img.height) : (py += 1) {
                var px: u32 = 0;
                while (px < tmpl_img.width) : (px += 1) {
                    const si = (@as(usize, py) * tmpl_img.width + px) * 4;
                    if (tmpl_img.pix[si + 3] < 128) continue;
                    const di = (@as(usize, @intCast(aty + @as(i32, @intCast(py)))) * 1280 + @as(usize, @intCast(atx + @as(i32, @intCast(px))))) * 4;
                    pix[di] = tmpl_img.pix[si];
                    pix[di + 1] = tmpl_img.pix[si + 1];
                    pix[di + 2] = tmpl_img.pix[si + 2];
                    pix[di + 3] = 255;
                }
            }
            return .{ .width = 1280, .height = 720, .pix = pix };
        }
    };

    var frame_hit = buildFrame.call(alloc, &store, 1157, 637) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    ctx.frame_img = frame_hit;
    frame_hit = undefined;
    try std.testing.expect(detect.isTurnBegin());

    var frame_miss = buildFrame.call(alloc, &store, 10, 10) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    if (ctx.frame_img) |*old| old.deinit(alloc);
    ctx.frame_img = frame_miss;
    frame_miss = undefined;
    try std.testing.expect(!detect.isTurnBegin());
}

// ---- 合成画面测试辅助（确定性底纹 + 贴图） ----

fn testPatternFrame(alloc: std.mem.Allocator) !vision.RgbaImage {
    const pix = try alloc.alloc(u8, 1280 * 720 * 4);
    var y: u32 = 0;
    while (y < 720) : (y += 1) {
        var x: u32 = 0;
        while (x < 1280) : (x += 1) {
            const i = (@as(usize, y) * 1280 + x) * 4;
            // 确定性伪随机噪声（避免平滑渐变对封印类模板的宽松阈值误命中）。
            const h1: u32 = (x *% 374761393 +% y *% 668265263) ^ ((x *% 2246822519) ^ (y *% 3266489917));
            pix[i] = @intCast((h1 >> 13) & 0xff);
            pix[i + 1] = @intCast((h1 >> 5) & 0xff);
            pix[i + 2] = @intCast(h1 & 0xff);
            pix[i + 3] = 255;
        }
    }
    return .{ .width = 1280, .height = 720, .pix = pix };
}

fn pasteImage(frame: *vision.RgbaImage, img: *const vision.RgbaImage, atx: i32, aty: i32) void {
    var py: u32 = 0;
    while (py < img.height) : (py += 1) {
        var px: u32 = 0;
        while (px < img.width) : (px += 1) {
            const si = (@as(usize, py) * img.width + px) * 4;
            if (img.pix[si + 3] < 128) continue;
            const dx = atx + @as(i32, @intCast(px));
            const dy = aty + @as(i32, @intCast(py));
            if (dx < 0 or dy < 0 or dx >= @as(i32, @intCast(frame.width)) or dy >= @as(i32, @intCast(frame.height))) continue;
            const di = (@as(usize, @intCast(@as(u32, @intCast(dy)))) * frame.width + @as(usize, @intCast(@as(u32, @intCast(dx))))) * 4;
            frame.pix[di] = img.pix[si];
            frame.pix[di + 1] = img.pix[si + 1];
            frame.pix[di + 2] = img.pix[si + 2];
            frame.pix[di + 3] = 255;
        }
    }
}

fn fillRect(frame: *vision.RgbaImage, region: Rect, rgb: [3]u8) void {
    var y: i32 = region.y;
    while (y < region.y + region.h) : (y += 1) {
        var x: i32 = region.x;
        while (x < region.x + region.w) : (x += 1) {
            if (x < 0 or y < 0 or x >= @as(i32, @intCast(frame.width)) or y >= @as(i32, @intCast(frame.height))) continue;
            const i = (@as(usize, @intCast(@as(u32, @intCast(y)))) * frame.width + @as(usize, @intCast(@as(u32, @intCast(x))))) * 4;
            frame.pix[i] = rgb[0];
            frame.pix[i + 1] = rgb[1];
            frame.pix[i + 2] = rgb[2];
            frame.pix[i + 3] = 255;
        }
    }
}

fn setupDetectFrame(alloc: std.mem.Allocator, store: *templates_mod.TemplateStore, ctx: *context.Context) void {
    _ = store;
    if (ctx.frame_img) |*old| old.deinit(alloc);
    ctx.frame_img = testPatternFrame(alloc) catch return;
}

test "getCardColor 解码贴图卡色" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "games/fgo/templates");
    defer store.deinit();
    store.region = "cn";
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{ .allocator = alloc, .io = std.testing.io, .templates = &store, .token = &token });
    defer ctx.deinit();
    var detect = Detect.init(&ctx);
    defer detect.deinit();
    setupDetectFrame(alloc, &store, &ctx);
    const frame = &ctx.frame_img.?;

    const names = [_][]const u8{ "arts", "quick", "buster" };
    for (names, 0..) |nm, i| {
        var img = store.loadImage(nm) catch return error.SkipZigTest;
        defer img.deinit(alloc);
        // 模板原生尺寸（35x20）直接贴入判定区，匹配应精确命中。
        pasteImage(frame, &img, 80 + 257 * @as(i32, @intCast(i)), 537);
    }
    const colors = detect.getCardColor();
    try std.testing.expectEqual(@as(u8, 0), colors[0]);
    try std.testing.expectEqual(@as(u8, 1), colors[1]);
    try std.testing.expectEqual(@as(u8, 2), colors[2]);
}

test "getCardGroup 同头像条纹聚类" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "games/fgo/templates");
    defer store.deinit();
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{ .allocator = alloc, .io = std.testing.io, .templates = &store, .token = &token });
    defer ctx.deinit();
    var detect = Detect.init(&ctx);
    defer detect.deinit();
    setupDetectFrame(alloc, &store, &ctx);
    const frame = &ctx.frame_img.?;
    // 卡 0、2 同色条纹；1、3、4 另一色条纹。
    for (0..5) |i| {
        const col: [3]u8 = if (i == 0 or i == 2) .{ 200, 30, 30 } else .{ 30, 30, 200 };
        fillRect(frame, rr(113 + 257 * @as(i32, @intCast(i)), 460, 144 + 257 * @as(i32, @intCast(i)), 472), col);
    }
    const g = detect.getCardGroup();
    try std.testing.expectEqual(g[0], g[2]);
    try std.testing.expectEqual(g[1], g[3]);
    try std.testing.expectEqual(g[1], g[4]);
    try std.testing.expect(g[0] != g[1]);
}

test "isSkillReady 与 isHouguReady 合成画面" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "games/fgo/templates");
    defer store.deinit();
    store.region = "cn";
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{ .allocator = alloc, .io = std.testing.io, .templates = &store, .token = &token });
    defer ctx.deinit();
    var detect = Detect.init(&ctx);
    defer detect.deinit();
    setupDetectFrame(alloc, &store, &ctx);
    const frame = &ctx.frame_img.?;

    var still = store.loadImage("still") catch return error.SkipZigTest;
    defer still.deinit(alloc);
    pasteImage(frame, &still, 35, 598);
    try std.testing.expect(!detect.isSkillReady(0, 0));
    try std.testing.expect(detect.isSkillReady(0, 1));

    fillRect(frame, rr(144, 679, 156, 684), .{ 255, 255, 255 });
    fillRect(frame, rr(144 + 319, 679, 156 + 319, 684), .{ 0, 0, 0 });
    const ready = detect.isHouguReady();
    try std.testing.expect(ready[0]);
    try std.testing.expect(!ready[1]);
}

test "敌方选中态：蓝框颜色判据与上下尖 ROI 同时命中" {
    // 实机截图像素样本（已选中亮蓝描边）与普通/红色负样本。
    try std.testing.expect(Detect.targetBlueRgb(44, 118, 207));
    try std.testing.expect(Detect.targetBlueRgb(64, 166, 240));
    try std.testing.expect(!Detect.targetBlueRgb(255, 30, 30));
    try std.testing.expect(!Detect.targetBlueRgb(40, 40, 40));
    try std.testing.expect(!Detect.targetBlueRgb(30, 220, 60));

    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "games/fgo/templates");
    defer store.deinit();
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{ .allocator = alloc, .io = std.testing.io, .templates = &store, .token = &token });
    defer ctx.deinit();
    var detect = Detect.init(&ctx);
    defer detect.deinit();
    setupDetectFrame(alloc, &store, &ctx);
    const frame = &ctx.frame_img.?;
    // 蓝框颜色判据不能用全彩伪随机噪声底纹（约 11% 随机像素落入青蓝色相区会淹没 min_hits=30）。
    // 改用中性深灰底 + 红色负样本块模拟未选中画面。
    fillRect(frame, rr(0, 0, 1280, 720), .{ 40, 40, 40 });
    fillRect(frame, Detect.single_row_target_rois[1].top, .{ 255, 30, 30 });
    fillRect(frame, Detect.single_row_target_rois[1].left, .{ 255, 30, 30 });

    // 未选中：深灰底与红色负样本均不应误判。
    for (0..3) |pos| try std.testing.expect(!detect.isEnemyTargeted(pos));

    // 仅上尖命中而无左尖不算选中。
    fillRect(frame, Detect.single_row_target_rois[2].top, .{ 44, 118, 207 });
    try std.testing.expect(detect.probeEnemyTarget(2).top_hits >= Detect.single_row_target_rois[2].min_hits);
    try std.testing.expect(!detect.isEnemyTargeted(2));

    // 左右两尖同时命中才判定选中；其余敌位保持未选中。
    fillRect(frame, Detect.single_row_target_rois[2].left, .{ 44, 118, 207 });
    try std.testing.expect(detect.isEnemyTargeted(2));
    try std.testing.expect(!detect.isEnemyTargeted(0));
    try std.testing.expect(!detect.isEnemyTargeted(1));

    // 双排 6 敌 ROI 表存在且位置独立。
    detect.enemy_grid = 2;
    fillRect(frame, Detect.double_row_target_rois[4].top, .{ 44, 118, 207 });
    fillRect(frame, Detect.double_row_target_rois[4].left, .{ 44, 118, 207 });
    try std.testing.expect(detect.isEnemyTargeted(4));
    try std.testing.expect(!detect.isEnemyTargeted(5));
}

test "applyCardGroupFallback 遇到 255 失败哨兵不溢出" {
    var out = [_]u8{ 0, 1, 2, 0, 1 };
    const unknown = [_]bool{ true, false, true, true, true };
    const grp = [_]u8{ 255, 0, 252, 2, 0 };
    Detect.applyCardGroupFallback(&out, unknown, grp);
    // 255 与 252 被跳过保持原值；known 位不变；有效簇号 0..251 映射为 3 + grp。
    try std.testing.expectEqualSlices(u8, &.{ 0, 1, 2, 5, 3 }, &out);
}
