//! 构建从者库（inventory-scan）：MaaFgo `构建个人从者礼装库.json` +
//! `inventory_scan_action.py` 的**从者部分**在本工程的落地（礼装部分暂缓）。
//!
//! 权威来源与纪律：
//!   - 网格/识别常量逐字平移 MaaFgo：小图标 8 列 x 149px 行距、星级锚求行相位、
//!     头像特征 48x38(3 通道) 零均值归一化、CCOEFF 0.50 / 次优差 0.06、
//!     滚动条到底 + 内容静止各 3 轮。
//!   - 点击一律识别驱动：模板命中中心 / 已确认面板的 UI 矩形派生点；
//!     OpenCV 不可用或模板缺失即 fail-closed，不写半截结果覆盖旧文件。
//!   - 头像源图 `servant_face_cn/f_*.png` 由 `games/fgo/tools/gen_servantlist.ps1`
//!     按 `games/fgo/tables/servantlist.tsv` 生成并登记（MaaFgo AGPL-3.0）；
//!     运行期优先读预计算特征包 `servant_scan_fine.bin` / `servant_scan_coarse.bin`
//!     （发行包不携带源目录，开发态缺包时回退原始 PNG）。
//!   - MaaFgo 的 CCOEFF 特征相似度与本工程 SQDIFF 模板分数是两套量纲，
//!     这里按其 Python 的特征矩阵点积语义实现，不做阈值换算。

const std = @import("std");
const api = @import("neo_fgo").api;
const context = @import("neo_fgo").context;
const detect_mod = @import("detect.zig");
const asset_pack = @import("asset_pack.zig");
const feature_pack = @import("feature_pack.zig");
const stb = @import("neo_fgo").stb;
const vision = @import("neo_fgo").vision;
const tables = @import("tables.zig");
const templates_mod = @import("neo_fgo").templates;
const ocr_mod = @import("neo_fgo").ocr;
const task_farm = @import("task_farm.zig");
const servant_detail = @import("servant_detail.zig");
const app_paths = @import("neo_fgo").app_paths;

pub const task_id = "inventory-scan";

const Rect = vision.Rect;

// ---------------------------------------------------------------- MaaFgo 常量
// 进池导航（base pipeline，1280x720 基准，CCOEFF→SQDIFF 约 0.10~0.15）。
const menu_roi = Rect{ .x = 1089, .y = 599, .w = 191, .h = 86 };
const formation_roi = Rect{ .x = 185, .y = 521, .w = 235, .h = 178 };
const servant_entry_roi = Rect{ .x = 640, .y = 67, .w = 598, .h = 526 };
const icon_small_roi = Rect{ .x = 2, .y = 598, .w = 110, .h = 122 };
const filter_all_roi = Rect{ .x = 624, .y = 80, .w = 276, .h = 85 };
const servant_category_roi = Rect{ .x = 108, .y = 28, .w = 433, .h = 617 };
const filter_toggle = Rect{ .x = 972, .y = 122, .w = 19, .h = 10 };
const filter_panel_top = Rect{ .x = 1135, .y = 99, .w = 1, .h = 1 };
const activity_filter_chip = Rect{ .x = 753, .y = 118, .w = 44, .h = 17 };
const icon_scale_btn = Rect{ .x = 19, .y = 670, .w = 11, .h = 10 };
const list_reset_btn = Rect{ .x = 1231, .y = 186, .w = 21, .h = 6 };

// 小图标 8 列网格（inventory_scan_action.py L68-98）。
const card_x = [8]i32{ 83, 223, 362, 502, 642, 781, 921, 1061 };
/// 灵基保管室转移列表 7 列（右侧方向按钮栏占位；列距 132，卡宽同为 123，2026-12-19 实机量测）。
const card_x_archive = [7]i32{ 80, 212, 344, 476, 608, 744, 876 };
/// 礼装卡行距（2026-12-20 保管室礼装页实测图带顶边距 142；与从者卡 149 不同，混用会逐行漂移撞桶/错带）。
const equip_row_pitch: i32 = 142;
const card_w: i32 = 123;
const row_pitch: i32 = 149;
const rarity_search_top: i32 = 165;
const rarity_search_bottom: i32 = 708;
const rarity_to_card_top: i32 = 101;
const rarity_threshold: f64 = 0.90;
const rarity_min_columns: usize = 4;
const servant_overview_scale: f64 = 1.04;
const feature_w: u32 = 48;
const feature_h: u32 = 38;
const coarse_w: u32 = 12;
const coarse_h: u32 = 12;
const servant_threshold: f64 = 0.50;
const servant_margin: f64 = 0.06;
const coarse_candidates: usize = 32;
const stability_delta: i32 = 6;

const FeatureRegion = struct { x1: i32, y1: i32, x2: i32, y2: i32 };
const feature_regions = [_]FeatureRegion{
    .{ .x1 = 33, .y1 = 33, .x2 = 118, .y2 = 76 },
    .{ .x1 = 33, .y1 = 33, .x2 = 118, .y2 = 64 }, // 底部只露上半张卡时用短裁剪
};

const th_template: f64 = 0.14;

const Observed = struct {
    id: []const u8,
    name: []const u8,
    class: []const u8,
    collection_no: i32,
    rarity: i32,
    template: []const u8,
    score: f64,
    cx: i32,
    cy: i32,
};

/// 页面扫描实例（flow 只读能力专用）：逐格命中不去重，保留行列相位供 TS 跨帧计数。
const ServantPageHit = struct {
    obs: Observed,
    row: usize,
    col: usize,
};

// ---------------------------------------------------------------- 通用小工具
fn refreshOk(ctx: *context.Context) bool {
    _ = ctx.refresh() catch return false;
    return true;
}

fn tapRect(ctx: *context.Context, r: Rect, label: []const u8) void {
    const c = r.center();
    const n = vision.toNormalized(c.x, c.y);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, c.x, c.y });
    ctx.tap(n.x, n.y) catch {};
}

fn tapMatchTh(ctx: *context.Context, name: []const u8, r: Rect, th: f64, label: []const u8) bool {
    const hit = ctx.match(name, r, th);
    if (!hit.found) return false;
    const n = vision.toNormalized(hit.x, hit.y);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, hit.x, hit.y });
    ctx.tap(n.x, n.y) catch return false;
    return true;
}

fn tapMatch(ctx: *context.Context, name: []const u8, r: Rect, label: []const u8) bool {
    return tapMatchTh(ctx, name, r, th_template, label);
}

fn hasAnyText(ctx: *context.Context, r: Rect, needles: []const []const u8) bool {
    const text = ctx.ocrText(r) catch return false;
    defer ctx.deps.allocator.free(text);
    for (needles) |n| {
        if (std.mem.indexOf(u8, text, n) != null) return true;
    }
    return false;
}

// ---------------------------------------------------------------- 特征向量
const ChunkArena = struct {
    chunk_size: usize,
    chunks: std.ArrayList([]u8) = .empty,
    offset: usize = 0,

    fn init(chunk_size: usize) ChunkArena {
        return .{ .chunk_size = chunk_size };
    }

    fn deinit(self: *ChunkArena) void {
        const pa = std.heap.page_allocator;
        for (self.chunks.items) |ch| pa.free(ch);
        self.chunks.deinit(pa);
        self.* = undefined;
    }

    fn allocBytes(self: *ChunkArena, len: usize, alignment: usize) ![]u8 {
        const pa = std.heap.page_allocator;
        if (self.chunks.items.len > 0) {
            const cur = self.chunks.items[self.chunks.items.len - 1];
            const aligned = std.mem.alignForward(usize, self.offset, alignment);
            if (aligned + len <= cur.len) {
                self.offset = aligned + len;
                return cur[aligned..self.offset];
            }
        }
        const sz = @max(self.chunk_size, len + alignment);
        const buf = try pa.alloc(u8, sz);
        errdefer pa.free(buf);
        try self.chunks.append(pa, buf);
        self.offset = len;
        return buf[0..len];
    }

    fn allocSlice(self: *ChunkArena, comptime T: type, count: usize) ![]T {
        const raw = try self.allocBytes(count * @sizeOf(T), @alignOf(T));
        const ptr: [*]T = @ptrCast(@alignCast(raw.ptr));
        return ptr[0..count];
    }

    fn dupe(self: *ChunkArena, comptime T: type, src: []const T) ![]T {
        const dst = try self.allocSlice(T, src.len);
        @memcpy(dst, src);
        return dst;
    }
};

fn normalizedVectorInto(ctx: *context.Context, work_alloc: std.mem.Allocator, img: *const vision.RgbaImage, w: u32, h: u32, gray: bool, out: []f32) !void {
    const channels: usize = if (gray) 1 else 3;
    const n: usize = @as(usize, w) * h * channels;
    std.debug.assert(out.len == n);
    var scaled = try ctx.resizeImageAlloc(work_alloc, img, w, h);
    defer scaled.deinit(work_alloc);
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
    for (out) |*x| {
        x.* -= @floatCast(mean);
        norm_sq += @as(f64, x.*) * x.*;
    }
    if (norm_sq <= 1e-12) return error.EmptyFeature;
    const norm = @sqrt(norm_sq);
    for (out) |*x| x.* /= @floatCast(norm);
}

fn normalizedVectorAlloc(ctx: *context.Context, work_alloc: std.mem.Allocator, img: *const vision.RgbaImage, w: u32, h: u32, gray: bool) ![]f32 {
    const channels: usize = if (gray) 1 else 3;
    const n: usize = @as(usize, w) * h * channels;
    const v = try work_alloc.alloc(f32, n);
    errdefer work_alloc.free(v);
    try normalizedVectorInto(ctx, work_alloc, img, w, h, gray, v);
    return v;
}

/// MaaFgo `_normalized_vector`：resize 到 size 后按 3 通道展开，减均值、L2 归一。
fn normalizedVector(ctx: *context.Context, img: *const vision.RgbaImage, w: u32, h: u32, gray: bool) ![]f32 {
    return normalizedVectorAlloc(ctx, ctx.deps.allocator, img, w, h, gray);
}

fn normalizedVectorF16(ctx: *context.Context, work_alloc: std.mem.Allocator, out_arena: *ChunkArena, img: *const vision.RgbaImage, w: u32, h: u32, gray: bool) ![]f16 {
    const f32_vec = try normalizedVectorAlloc(ctx, work_alloc, img, w, h, gray);
    defer work_alloc.free(f32_vec);
    const out = try out_arena.allocSlice(f16, f32_vec.len);
    for (f32_vec, 0..) |x, i| out[i] = @floatCast(x);
    return out;
}

fn dotF16(a: []const f32, b: []const f16) f64 {
    std.debug.assert(a.len == b.len);
    const vec_len = 8;
    var acc: @Vector(vec_len, f32) = @splat(0);
    var i: usize = 0;
    while (i + vec_len <= a.len) : (i += vec_len) {
        const va: @Vector(vec_len, f32) = a[i..][0..vec_len].*;
        const vb16: @Vector(vec_len, f16) = b[i..][0..vec_len].*;
        const vb: @Vector(vec_len, f32) = @floatCast(vb16);
        acc += va * vb;
    }
    var sum: f32 = @reduce(.Add, acc);
    while (i < a.len) : (i += 1) {
        sum += a[i] * @as(f32, @floatCast(b[i]));
    }
    return @as(f64, sum);
}

const coarse_dim: usize = @as(usize, coarse_w) * coarse_h;
const equip_coarse_dim: usize = @as(usize, equip_coarse_w) * equip_coarse_h;

const Variant = struct {
    id: []const u8,
    template: []const u8,
    region: usize,
    fine: []f16,
};

const RegionCoarse = struct {
    /// 连续紧凑排列的粗筛向量（144×f16=288B/个，全库仅 ~547KiB，可常驻 L2 缓存顺序扫）。
    vecs: []f16 = &.{},
    variant_idx: []u32 = &.{},
    id_group: []u32 = &.{},
};

const Db = struct {
    /// 定长页块 Arena（4 MiB/块）：消除 ArenaAllocator 1.5x 倍增尾浪（~19MB）与 smp_allocator 分桶浪费，任务结束后整段归还 OS。
    arena: ChunkArena,
    variants: []Variant,
    coarse_regions: [2]RegionCoarse,
    covered: usize,
    missing: usize,

    fn deinit(self: *Db) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

fn initDb(ctx: *context.Context, catalog: []const tables.ServantListRow) !Db {
    const store = ctx.deps.templates orelse return error.ServantTemplatesUnavailable;
    var loader = templates_mod.TemplateStore.BatchLoader.init(store);
    defer loader.deinit();
    const pa = std.heap.page_allocator;
    const use_pack = feature_pack.hasPack(ctx.deps.io, store.dir, .servant_scan_fine) and
        feature_pack.hasPack(ctx.deps.io, store.dir, .servant_scan_coarse);
    // 临时解码/缩放/归一化全部走可复用 page_allocator scratch，避免在高频跨分桶循环中触发 Zig 0.17 SmpAllocator slab 漂移泄漏。
    var scratch = std.heap.ArenaAllocator.init(pa);
    defer scratch.deinit();
    var arena = ChunkArena.init(4 << 20);
    errdefer arena.deinit();
    var list: std.ArrayList(Variant) = .empty;
    defer list.deinit(pa);
    var r_coarse: [2]std.ArrayList(f16) = .{ .empty, .empty };
    var r_vidx: [2]std.ArrayList(u32) = .{ .empty, .empty };
    var r_gid: [2]std.ArrayList(u32) = .{ .empty, .empty };
    defer {
        for (0..2) |ri| {
            r_coarse[ri].deinit(pa);
            r_vidx[ri].deinit(pa);
            r_gid[ri].deinit(pa);
        }
    }
    var scan_fine_f32: [@as(usize, feature_w) * feature_h * 3]f32 = undefined;
    var scan_coarse_f32: [coarse_dim]f32 = undefined;
    var covered: usize = 0;
    var missing: usize = 0;
    var name_buf: [128]u8 = undefined;
    for (catalog, 0..) |row, gid_usize| {
        const gid: u32 = @intCast(gid_usize);
        var found = false;
        var images = std.mem.splitScalar(u8, row.images_raw, ',');
        while (images.next()) |stem| {
            if (stem.len == 0) continue;
            if (use_pack) {
                var key_buf: [160]u8 = undefined;
                const norm_stem = feature_pack.normalizeStem(stem);
                for (0..2) |ri| {
                    const key = std.fmt.bufPrint(&key_buf, "{s}/{d}", .{ norm_stem, ri }) catch continue;
                    if (!feature_pack.lookupInto(ctx.deps.io, store.dir, .servant_scan_fine, key, &scan_fine_f32)) continue;
                    if (!feature_pack.lookupInto(ctx.deps.io, store.dir, .servant_scan_coarse, key, &scan_coarse_f32)) continue;
                    const fine = arena.allocSlice(f16, scan_fine_f32.len) catch continue;
                    for (scan_fine_f32, 0..) |x, k| fine[k] = @floatCast(x);
                    const vi: u32 = @intCast(list.items.len);
                    list.append(pa, .{
                        .id = row.id,
                        .template = stem,
                        .region = ri,
                        .fine = fine,
                    }) catch continue;
                    const start_len = r_coarse[ri].items.len;
                    r_coarse[ri].resize(pa, start_len + coarse_dim) catch continue;
                    for (scan_coarse_f32, 0..) |x, k| r_coarse[ri].items[start_len + k] = @floatCast(x);
                    r_vidx[ri].append(pa, vi) catch continue;
                    r_gid[ri].append(pa, gid) catch continue;
                    found = true;
                }
                continue;
            }
            defer _ = scratch.reset(.retain_capacity);
            const work = scratch.allocator();
            const name = std.fmt.bufPrint(&name_buf, "servant_face_cn/{s}", .{stem}) catch continue;
            var face = loader.loadImageAlloc(work, name) catch continue;
            defer face.deinit(work);
            // 模板统一到 118x118（MaaFgo SERVANT_FACE_SIZE）。
            var square = try ctx.resizeImageAlloc(work, &face, 118, 118);
            defer square.deinit(work);
            // region 1 是 region 0 的顶部子矩形，直接复用裁剪减少一次 crop。
            const r0 = feature_regions[0];
            var crop0 = try ctx.cropImageAlloc(work, &square, .{
                .x = r0.x1,
                .y = r0.y1,
                .w = r0.x2 - r0.x1,
                .h = r0.y2 - r0.y1,
            });
            defer crop0.deinit(work);
            for (feature_regions, 0..) |reg, ri| {
                const sub_h: u32 = @intCast(reg.y2 - reg.y1);
                const crop_img = if (ri == 0)
                    crop0
                else
                    vision.RgbaImage{
                        .width = crop0.width,
                        .height = sub_h,
                        .pix = crop0.pix[0 .. @as(usize, crop0.width) * sub_h * 4],
                    };
                const fine = normalizedVectorF16(ctx, work, &arena, &crop_img, feature_w, feature_h, false) catch continue;
                const coarse_f32 = normalizedVectorAlloc(ctx, work, &crop_img, coarse_w, coarse_h, true) catch continue;
                const vi: u32 = @intCast(list.items.len);
                try list.append(pa, .{
                    .id = row.id,
                    .template = stem,
                    .region = ri,
                    .fine = fine,
                });
                const start_len = r_coarse[ri].items.len;
                try r_coarse[ri].resize(pa, start_len + coarse_dim);
                for (coarse_f32, 0..) |x, k| r_coarse[ri].items[start_len + k] = @floatCast(x);
                try r_vidx[ri].append(pa, vi);
                try r_gid[ri].append(pa, gid);
                found = true;
            }
        }
        if (found) covered += 1 else missing += 1;
    }
    if (list.items.len == 0) return error.ServantTemplatesUnavailable;
    const variants = try arena.dupe(Variant, list.items);
    var coarse_regions: [2]RegionCoarse = .{ .{}, .{} };
    for (0..2) |ri| {
        coarse_regions[ri] = .{
            .vecs = try arena.dupe(f16, r_coarse[ri].items),
            .variant_idx = try arena.dupe(u32, r_vidx[ri].items),
            .id_group = try arena.dupe(u32, r_gid[ri].items),
        };
    }
    ctx.techLogf("info", "头像特征库就绪：{d} 个变体，图鉴覆盖 {d}，缺图 {d}（{s}）", .{
        variants.len,
        covered,
        missing,
        if (use_pack) "bin" else "raw",
    });
    return .{ .arena = arena, .variants = variants, .coarse_regions = coarse_regions, .covered = covered, .missing = missing };
}

// ---------------------------------------------------------------- 星级锚 / 行相位
// ---------------------------------------------------------------- 礼装（EquipFaces）
const equip_x_offset: i32 = 11;
const equip_template_size = vision.Rect{ .x = 0, .y = 0, .w = 110, .h = 42 };
const equip_template_top_offset: i32 = 24;
const equip_cut_top: i32 = 15;
const equip_feature_w: u32 = 64;
const equip_feature_h: u32 = 18;
const equip_coarse_w: u32 = 16;
const equip_coarse_h: u32 = 6;
const equip_threshold: f64 = 0.85;
const equip_margin: f64 = 0.15;
const equip_direct_radius: i32 = 5;
const equip_direct_threshold: f64 = 0.88;
const equip_swipe_top = 560;
const equip_swipe_bottom = 360;
const equip_tab = Rect{ .x = 269, .y = 118, .w = 46, .h = 21 };
const equip_tab_roi = Rect{ .x = 202, .y = 98, .w = 168, .h = 61 };
const equip_bond_roi = Rect{ .x = 160, .y = 90, .w = 900, .h = 500 };

/// 页面扫描礼装实例（flow 只读能力专用），语义同 ServantPageHit。
const EquipPageHit = struct {
    obs: EquipObserved,
    row: usize,
    col: usize,
};

const EquipObserved = struct {
    id: []const u8,
    name: []const u8,
    collection_no: i32,
    rarity: i32,
    filter_tag: []const u8,
    template: []const u8,
    score: f64,
    cx: i32,
    cy: i32,
};

const EquipVariant = struct {
    id: []const u8,
    template: []const u8,
    /// template 的独立副本（names 列表在每行结束后释放）。
    owned_name: []u8,
    fine: []f16,
};

const EquipDb = struct {
    /// 定长页块 Arena（2 MiB/块）：紧密打包无倍增尾浪，任务结束后整段归还操作系统。
    arena: ChunkArena,
    variants: []EquipVariant,
    coarse_vecs: []f16,
    id_group: []u32,
    covered: usize,
    missing: usize,

    fn deinit(self: *EquipDb) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

const EquipFullEntry = struct {
    name: []const u8 = "",
    w: u32 = 0,
    h: u32 = 0,
    rgb: []u8 = &.{},
    sum_t: [3]f64 = .{ 0, 0, 0 },
    t_sq: f64 = 0,
};

/// 优先从 `catalog_images.bin`（`equip_list/<stem>`，无损 8-bit 调色板 PNG）读取并解码为
/// `out_alloc` 拥有的 RGBA 图像；开发态资产包缺失时返回 null 由调用方回退散装 PNG。
fn loadEquipListFromPack(
    out_alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    stem: []const u8,
) ?vision.RgbaImage {
    const norm = feature_pack.normalizeStem(stem);
    if (norm.len == 0) return null;
    var key_buf: [128]u8 = undefined;
    const key = std.fmt.bufPrint(&key_buf, "equip_list/{s}", .{norm}) catch return null;
    const asset = asset_pack.lookupOwned(out_alloc, io, templates_dir, .catalog_images, key) orelse return null;
    defer out_alloc.free(asset.bytes);
    if (asset.bytes.len == 0 or asset.bytes.len > std.math.maxInt(c_int)) return null;
    const api_stb = stb.get(out_alloc) orelse return null;
    var w: c_int = 0;
    var h: c_int = 0;
    var ch: c_int = 0;
    const ptr = api_stb.load_from_memory(asset.bytes.ptr, @intCast(asset.bytes.len), &w, &h, &ch, 4) orelse return null;
    defer api_stb.image_free(ptr);
    if (w <= 0 or h <= 0) return null;
    const len = @as(usize, @intCast(w)) * @as(usize, @intCast(h)) * 4;
    const pix = out_alloc.alloc(u8, len) catch return null;
    @memcpy(pix, ptr[0..len]);
    return .{ .width = @intCast(w), .height = @intCast(h), .pix = pix };
}

const EquipFullCache = struct {
    const cap: usize = 48;
    alloc: std.mem.Allocator,
    entries: [cap]EquipFullEntry = @splat(.{}),
    len: usize = 0,
    next: usize = 0,

    fn init(alloc: std.mem.Allocator) EquipFullCache {
        return .{ .alloc = alloc };
    }

    fn deinit(self: *EquipFullCache) void {
        for (0..self.len) |i| {
            if (self.entries[i].rgb.len > 0) self.alloc.free(self.entries[i].rgb);
        }
        self.len = 0;
    }

    fn get(self: *EquipFullCache, ctx: *context.Context, stem: []const u8) ?*const EquipFullEntry {
        for (0..self.len) |i| {
            if (std.mem.eql(u8, self.entries[i].name, stem)) return &self.entries[i];
        }
        var name_buf: [96]u8 = undefined;
        // 列表页横带模板源（EquipFaces/list 147x56）；equipfaces_cn 是编队槽整面图（150x68），口径不符。
        const name = std.fmt.bufPrint(&name_buf, "EquipFaces/list/{s}", .{stem}) catch return null;
        var raw = (if (ctx.deps.templates) |store|
            loadEquipListFromPack(self.alloc, ctx.deps.io, store.dir, stem)
        else
            null) orelse (ctx.templateImage(name) catch return null);
        defer raw.deinit(self.alloc);
        var scaled = ctx.resizeImage(&raw, @intCast(equip_template_size.w), @intCast(equip_template_size.h)) catch return null;
        defer scaled.deinit(self.alloc);
        const n: usize = @as(usize, scaled.width) * scaled.height;
        const rgb = self.alloc.alloc(u8, n * 3) catch return null;
        var sum_t = [3]f64{ 0, 0, 0 };
        var sum_t2 = [3]f64{ 0, 0, 0 };
        for (0..n) |i| {
            inline for (0..3) |c| {
                const v = scaled.pix[i * 4 + c];
                rgb[i * 3 + c] = v;
                const fv: f64 = @floatFromInt(v);
                sum_t[c] += fv;
                sum_t2[c] += fv * fv;
            }
        }
        const nf: f64 = @floatFromInt(n);
        var t_sq: f64 = 0;
        inline for (0..3) |c| {
            const mt = sum_t[c] / nf;
            t_sq += sum_t2[c] - nf * mt * mt;
        }
        const entry = EquipFullEntry{
            .name = stem,
            .w = scaled.width,
            .h = scaled.height,
            .rgb = rgb,
            .sum_t = sum_t,
            .t_sq = t_sq,
        };
        if (self.len < cap) {
            const idx = self.len;
            self.entries[idx] = entry;
            self.len += 1;
            return &self.entries[idx];
        }
        const idx = self.next;
        self.next = (self.next + 1) % cap;
        if (self.entries[idx].rgb.len > 0) self.alloc.free(self.entries[idx].rgb);
        self.entries[idx] = entry;
        return &self.entries[idx];
    }
};

fn initEquipDb(ctx: *context.Context, catalog: []const tables.EquipListRow) !EquipDb {
    const store = ctx.deps.templates orelse return error.EquipTemplatesUnavailable;
    var loader = templates_mod.TemplateStore.BatchLoader.init(store);
    defer loader.deinit();
    const pa = std.heap.page_allocator;
    var scratch = std.heap.ArenaAllocator.init(pa);
    defer scratch.deinit();
    var arena = ChunkArena.init(2 << 20);
    errdefer arena.deinit();
    var list: std.ArrayList(EquipVariant) = .empty;
    defer list.deinit(pa);
    var coarse_list: std.ArrayList(f16) = .empty;
    defer coarse_list.deinit(pa);
    var gid_list: std.ArrayList(u32) = .empty;
    defer gid_list.deinit(pa);
    var covered: usize = 0;
    var missing: usize = 0;
    var pack_hits: usize = 0;
    var raw_hits: usize = 0;
    var name_buf: [128]u8 = undefined;
    var fb_buf: [64]u8 = undefined;
    for (catalog, 0..) |row, gid_usize| {
        const gid: u32 = @intCast(gid_usize);
        defer _ = scratch.reset(.retain_capacity);
        const work = scratch.allocator();
        var found = false;
        var names: std.ArrayList([]const u8) = .empty;
        var images = std.mem.splitScalar(u8, row.images_raw, ',');
        while (images.next()) |stem| {
            if (stem.len > 0) try names.append(work, stem);
        }
        // MaaFgo 兜底：仅在目录缺 images 时按 f_{id}0 规则补一次。
        if (names.items.len == 0) {
            if (std.fmt.bufPrint(&fb_buf, "f_{s}0", .{row.id})) |fb| {
                try names.append(work, fb);
            } else |_| {}
        }

        for (names.items) |stem| {
            const name = std.fmt.bufPrint(&name_buf, "EquipFaces/list/{s}", .{stem}) catch continue;
            var img = if (loadEquipListFromPack(work, ctx.deps.io, store.dir, stem)) |packed_img| blk: {
                pack_hits += 1;
                break :blk packed_img;
            } else blk: {
                const disk_img = loader.loadImageAlloc(work, name) catch continue;
                raw_hits += 1;
                break :blk disk_img;
            };
            defer img.deinit(work);
            var full = try ctx.resizeImageAlloc(work, &img, equip_template_size.w, equip_template_size.h);
            defer full.deinit(work);
            var cut = try ctx.cropImageAlloc(work, &full, .{
                .x = 0,
                .y = equip_cut_top,
                .w = equip_template_size.w,
                .h = equip_template_size.h - equip_cut_top,
            });
            defer cut.deinit(work);
            const fine = normalizedVectorF16(ctx, work, &arena, &cut, equip_feature_w, equip_feature_h, false) catch continue;
            const coarse_f32 = normalizedVectorAlloc(ctx, work, &cut, equip_coarse_w, equip_coarse_h, true) catch continue;
            const owned_name = try arena.dupe(u8, stem);
            try list.append(pa, .{
                .id = row.id,
                .template = owned_name,
                .owned_name = owned_name,
                .fine = fine,
            });
            const start_len = coarse_list.items.len;
            try coarse_list.resize(pa, start_len + equip_coarse_dim);
            for (coarse_f32, 0..) |x, k| coarse_list.items[start_len + k] = @floatCast(x);
            try gid_list.append(pa, gid);
            found = true;
        }
        if (found) covered += 1 else missing += 1;
    }
    if (list.items.len == 0) return error.EquipTemplatesUnavailable;
    const variants = try arena.dupe(EquipVariant, list.items);
    const coarse_vecs = try arena.dupe(f16, coarse_list.items);
    const id_group = try arena.dupe(u32, gid_list.items);
    ctx.techLogf("info", "礼装特征库就绪：{d} 个变体（bin={d} raw={d}），图鉴覆盖 {d}，缺图 {d}", .{ variants.len, pack_hits, raw_hits, covered, missing });
    return .{ .arena = arena, .variants = variants, .coarse_vecs = coarse_vecs, .id_group = id_group, .covered = covered, .missing = missing };
}

/// OpenCV TM_CCOEFF_NORMED（逐通道去均值）的单趟实现，复用模板预计算的 sum_t/t_sq 并按行展开。
fn ccoeffScore(t: *const EquipFullEntry, frame: *const vision.RgbaImage, ox: i32, oy: i32) f64 {
    if (ox < 0 or oy < 0 or ox + @as(i32, @intCast(t.w)) > @as(i32, @intCast(frame.width)) or
        oy + @as(i32, @intCast(t.h)) > @as(i32, @intCast(frame.height))) return -1;
    const tw: usize = t.w;
    const th: usize = t.h;
    const n: usize = tw * th;
    if (n == 0 or t.t_sq <= 0) return -1;
    const fx0: usize = @intCast(ox);
    const fy0: usize = @intCast(oy);
    var sum_i = [3]f64{ 0, 0, 0 };
    var sum_i2 = [3]f64{ 0, 0, 0 };
    var sum_ti = [3]f64{ 0, 0, 0 };
    for (0..th) |ty| {
        const trow = t.rgb[ty * tw * 3 ..];
        const frow = frame.pix[((fy0 + ty) * frame.width + fx0) * 4 ..];
        for (0..tw) |tx| {
            const tp = tx * 3;
            const fp = tx * 4;
            inline for (0..3) |c| {
                const tv: f64 = @floatFromInt(trow[tp + c]);
                const iv: f64 = @floatFromInt(frow[fp + c]);
                sum_i[c] += iv;
                sum_i2[c] += iv * iv;
                sum_ti[c] += tv * iv;
            }
        }
    }
    const nf: f64 = @floatFromInt(n);
    var cross: f64 = 0;
    var i_sq: f64 = 0;
    inline for (0..3) |c| {
        const mt = t.sum_t[c] / nf;
        const mi = sum_i[c] / nf;
        cross += sum_ti[c] - nf * mt * mi;
        i_sq += sum_i2[c] - nf * mi * mi;
    }
    if (i_sq <= 0) return -1;
    return cross / @sqrt(t.t_sq * i_sq);
}

inline fn insertTopHit(top_hits: *[coarse_candidates]CoarseHit, top_len: *usize, id: []const u8, variant: usize, score: f64) void {
    if (top_len.* < coarse_candidates) {
        top_hits[top_len.*] = .{ .id = id, .variant = variant, .score = score };
        top_len.* += 1;
        return;
    }
    var worst: usize = 0;
    for (top_hits[1..coarse_candidates], 1..) |h, i| {
        if (h.score < top_hits[worst].score) worst = i;
    }
    if (score > top_hits[worst].score) {
        top_hits[worst] = .{ .id = id, .variant = variant, .score = score };
    }
}

/// 礼装页整页匹配（粗筛 + 按需加载完整模板复核），按 id 去重。
fn equipPageHits(ctx: *context.Context, db: *const EquipDb, full_cache: *EquipFullCache, origins: []const i32, xs: []const i32, out: *std.StringHashMap(EquipObserved), instances: ?*std.ArrayList(EquipPageHit)) !void {
    const alloc = ctx.deps.allocator;
    const frame = ctx.frame() orelse return;
    var scratch = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer scratch.deinit();
    var coarse_buf: [equip_coarse_dim]f32 = undefined;
    var fine_buf: [@as(usize, equip_feature_w) * equip_feature_h * 3]f32 = undefined;
    for (origins, 0..) |oy, row_idx| {
        for (xs, 0..) |x, col_idx| {
            _ = scratch.reset(.retain_capacity);
            const work = scratch.allocator();
            const face_x = x + equip_x_offset;
            const feature_y = oy + equip_template_top_offset + equip_cut_top;
            if (feature_y < rarity_search_top or feature_y + 27 > rarity_search_bottom) continue;
            var crop = ctx.cropImageAlloc(work, frame, .{ .x = face_x, .y = feature_y, .w = 110, .h = 27 }) catch continue;
            defer crop.deinit(work);
            normalizedVectorInto(ctx, work, &crop, equip_coarse_w, equip_coarse_h, true, &coarse_buf) catch continue;
            normalizedVectorInto(ctx, work, &crop, equip_feature_w, equip_feature_h, false, &fine_buf) catch continue;

            var top_hits: [coarse_candidates]CoarseHit = undefined;
            var top_len: usize = 0;
            const vn = db.variants.len;
            var cur_gid: u32 = std.math.maxInt(u32);
            var cur_best_s: f64 = -std.math.inf(f64);
            var cur_best_vi: usize = 0;
            for (0..vn) |vi| {
                const s = dotF16(&coarse_buf, db.coarse_vecs[vi * equip_coarse_dim ..][0..equip_coarse_dim]);
                const gid = db.id_group[vi];
                if (gid == cur_gid) {
                    if (s > cur_best_s) {
                        cur_best_s = s;
                        cur_best_vi = vi;
                    }
                } else {
                    if (cur_gid != std.math.maxInt(u32)) {
                        insertTopHit(&top_hits, &top_len, db.variants[cur_best_vi].id, cur_best_vi, cur_best_s);
                    }
                    cur_gid = gid;
                    cur_best_s = s;
                    cur_best_vi = vi;
                }
            }
            if (cur_gid != std.math.maxInt(u32)) {
                insertTopHit(&top_hits, &top_len, db.variants[cur_best_vi].id, cur_best_vi, cur_best_s);
            }
            var best: ?struct { score: f64, v: EquipVariant } = null;
            var second: f64 = -1;
            for (top_hits[0..top_len]) |h| {
                const v = db.variants[h.variant];
                const s = dotF16(&fine_buf, v.fine);
                if (best == null or s > best.?.score) {
                    if (best) |old| second = old.score;
                    best = .{ .score = s, .v = v };
                } else if (s > second) second = s;
            }
            const b = best orelse continue;
            if (instances != null and ctx.recogLogEnabled()) {
                ctx.logf("debug", "equip cell oy={d} x={d}: best={s} score={d:.3} margin={d:.3}", .{ oy, x, b.v.id, b.score, b.score - second });
            }
            if (b.score < equip_threshold or b.score - second < equip_margin) continue;

            // 完整 110x42 模板在预期位置 ±5px 内做 CCOEFF 复核（仅对过线候选按需加载并进有界页缓存）。
            const full_img = full_cache.get(ctx, b.v.template) orelse continue;
            const cx = face_x + 55;
            const cy = feature_y + 13;
            const expect_x = cx - 55;
            const expect_y = cy - 13 - equip_cut_top;
            var direct_best: f64 = -1;
            var dy: i32 = -equip_direct_radius;
            while (dy <= equip_direct_radius) : (dy += 1) {
                var dx: i32 = -equip_direct_radius;
                while (dx <= equip_direct_radius) : (dx += 1) {
                    const s = ccoeffScore(full_img, frame, expect_x + dx, expect_y + dy);
                    if (s > direct_best) direct_best = s;
                }
            }
            if (direct_best < equip_direct_threshold) continue;
            const row = tables.lookupEquipListById(b.v.id) orelse tables.findEquipListById(equip_catalog, b.v.id) orelse continue;
            const hit = EquipObserved{
                .id = b.v.id,
                .name = row.name,
                .collection_no = row.collection_no,
                .rarity = row.rarity,
                .filter_tag = row.filter_tag,
                .template = b.v.template,
                .score = direct_best,
                .cx = cx,
                .cy = cy,
            };
            if (instances) |inst| {
                try inst.append(alloc, .{ .obs = hit, .row = row_idx, .col = col_idx });
            } else if (out.get(hit.id)) |old| {
                if (hit.score > old.score) try out.put(hit.id, hit);
            } else {
                try out.put(hit.id, hit);
            }
        }
    }
}

var equip_catalog: []const tables.EquipListRow = &.{};

fn equipStableHits(ctx: *context.Context, db: *const EquipDb, origins: []const i32, alloc: std.mem.Allocator, anchor: *const Anchor) !std.StringHashMap(EquipObserved) {
    var full_cache = EquipFullCache.init(alloc);
    defer full_cache.deinit();
    var first: std.StringHashMap(EquipObserved) = .init(alloc);
    errdefer first.deinit();
    try equipPageHits(ctx, db, &full_cache, origins, &card_x, &first, null);
    _ = ctx.sleepMs(350);
    if (!refreshOk(ctx)) return first;
    const origins2 = (try rowOrigins(ctx, alloc, anchor, &card_x, row_pitch)) orelse return first;
    defer alloc.free(origins2);
    var second: std.StringHashMap(EquipObserved) = .init(alloc);
    defer second.deinit();
    try equipPageHits(ctx, db, &full_cache, origins2, &card_x, &second, null);
    var result: std.StringHashMap(EquipObserved) = .init(alloc);
    errdefer result.deinit();
    var it = first.valueIterator();
    while (it.next()) |hit| {
        if (second.get(hit.id)) |other| {
            if (@abs(hit.cx - other.cx) <= stability_delta and @abs(hit.cy - other.cy) <= stability_delta) {
                try result.put(hit.id, hit.*);
            }
        }
    }
    first.deinit();
    return result;
}

fn hsvOrangeRatio(ctx: *context.Context, roi: Rect) f64 {
    const img = ctx.frame() orelse return 0;
    var count: usize = 0;
    var total: usize = 0;
    var y: i32 = roi.y;
    while (y < roi.y + roi.h and y < @as(i32, @intCast(img.height))) : (y += 1) {
        var x: i32 = roi.x;
        while (x < roi.x + roi.w and x < @as(i32, @intCast(img.width))) : (x += 1) {
            const p = img.pix[(@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4 ..][0..3];
            const mx: f64 = @floatFromInt(@max(p[0], @max(p[1], p[2])));
            const mn: f64 = @floatFromInt(@min(p[0], @min(p[1], p[2])));
            total += 1;
            if (mx < 80 or mx - mn < 8) continue;
            const d = mx - mn;
            const r: f64 = @floatFromInt(p[0]);
            const g: f64 = @floatFromInt(p[1]);
            const b: f64 = @floatFromInt(p[2]);
            var hue: f64 = 0;
            if (mx == r) {
                hue = 60 * @mod((g - b) / d, 6.0);
            } else if (mx == g) {
                hue = 60 * ((b - r) / d + 2);
            } else {
                hue = 60 * ((r - g) / d + 4);
            }
            // OpenCV HSV 色相 0..180。
            hue /= 2;
            if (mx > 0 and (mx - mn) / mx * 255 >= 80 and hue >= 5 and hue <= 30) count += 1;
        }
    }
    if (total == 0) return 0;
    return @as(f64, @floatFromInt(count)) / @as(f64, @floatFromInt(total));
}

const Anchor = struct {
    w: usize,
    h: usize,
    /// SoA 紧凑存储非绿幕有效像素，配合纯整数内层循环消除 float 转换与 mask 分支。
    dx: []u16,
    dy: []u16,
    r: []u8,
    g: []u8,
    b: []u8,
    norm: f64,

    fn deinit(self: *Anchor, alloc: std.mem.Allocator) void {
        alloc.free(self.dx);
        alloc.free(self.dy);
        alloc.free(self.r);
        alloc.free(self.g);
        alloc.free(self.b);
        self.* = undefined;
    }
};

fn loadAnchor(ctx: *context.Context) !Anchor {
    const alloc = ctx.deps.allocator;
    var img = try ctx.templateImage("inventory/rarity1_0");
    defer img.deinit(alloc);
    var dx_l: std.ArrayList(u16) = .empty;
    var dy_l: std.ArrayList(u16) = .empty;
    var r_l: std.ArrayList(u8) = .empty;
    var g_l: std.ArrayList(u8) = .empty;
    var b_l: std.ArrayList(u8) = .empty;
    errdefer {
        dx_l.deinit(alloc);
        dy_l.deinit(alloc);
        r_l.deinit(alloc);
        g_l.deinit(alloc);
        b_l.deinit(alloc);
    }
    var norm_sq: u64 = 0;
    for (0..img.height) |yy| {
        for (0..img.width) |xx| {
            const p = img.pix[(yy * img.width + xx) * 4 ..][0..3];
            const green = p[1] >= 250 and p[0] <= 5 and p[2] <= 5;
            if (green) continue;
            const ru: u64 = p[0];
            const gu: u64 = p[1];
            const bu: u64 = p[2];
            norm_sq += ru * ru + gu * gu + bu * bu;
            try dx_l.append(alloc, @intCast(xx));
            try dy_l.append(alloc, @intCast(yy));
            try r_l.append(alloc, p[0]);
            try g_l.append(alloc, p[1]);
            try b_l.append(alloc, p[2]);
        }
    }
    if (norm_sq == 0) return error.EmptyMask;
    return .{
        .w = img.width,
        .h = img.height,
        .dx = try dx_l.toOwnedSlice(alloc),
        .dy = try dy_l.toOwnedSlice(alloc),
        .r = try r_l.toOwnedSlice(alloc),
        .g = try g_l.toOwnedSlice(alloc),
        .b = try b_l.toOwnedSlice(alloc),
        .norm = @sqrt(@as(f64, @floatFromInt(norm_sq))),
    };
}

/// MaaFgo TM_CCORR_NORMED（带绿幕 mask）的单点分数（SoA 纯整数累加）。
fn anchorScore(a: *const Anchor, frame: *const vision.RgbaImage, ox: i32, oy: i32) f64 {
    if (ox < 0 or oy < 0) return 0;
    const ux: usize = @intCast(ox);
    const uy: usize = @intCast(oy);
    if (ux + a.w > frame.width or uy + a.h > frame.height) return 0;
    const row_bytes: usize = @as(usize, frame.width) * 4;
    const base = frame.pix[uy * row_bytes + ux * 4 ..];
    var num: u64 = 0;
    var den: u64 = 0;
    for (a.dx, a.dy, a.r, a.g, a.b) |dx, dy, ar, ag, ab| {
        const off = @as(usize, dy) * row_bytes + @as(usize, dx) * 4;
        const ir: u32 = base[off + 0];
        const ig: u32 = base[off + 1];
        const ib: u32 = base[off + 2];
        num += @as(u32, ar) * ir + @as(u32, ag) * ig + @as(u32, ab) * ib;
        den += ir * ir + ig * ig + ib * ib;
    }
    if (den == 0) return 0;
    return @as(f64, @floatFromInt(num)) / (a.norm * @sqrt(@as(f64, @floatFromInt(den))));
}

const RowCandidate = struct {
    phase: i32,
    origins: []i32,
    rows: usize,
    support: usize,
    score_sum: f64,
};

const max_grid_phase_candidates = 6;
const grid_phase_separation = 8;

fn betterRow(a: RowCandidate, b: RowCandidate) bool {
    if (a.rows != b.rows) return a.rows > b.rows;
    if (a.support != b.support) return a.support > b.support;
    return a.score_sum > b.score_sum;
}

/// 枚举星级曲线形成的所有 ≥2 行、间距 pitch px 的整页相位候选。
/// TM_CCORR_NORMED 会被亮色边框/星级条造成假候选，不能只按锚点行数取最大；
/// 页面扫描会用真实头像/礼装身份命中对候选相位复核后择优（与 MaaFgo 同源）。
fn rowCandidates(ctx: *context.Context, alloc: std.mem.Allocator, a: *const Anchor, xs: []const i32, pitch: i32) !std.ArrayList(RowCandidate) {
    var out: std.ArrayList(RowCandidate) = .empty;
    errdefer {
        for (out.items) |c| alloc.free(c.origins);
        out.deinit(alloc);
    }
    const img = ctx.frame() orelse return out;
    const len: usize = @intCast(rarity_search_bottom - rarity_search_top - @as(i32, @intCast(a.h)) + 1);
    if (len == 0) return out;
    var curves_stack: [8][600]f32 = undefined;
    var curves_heap: [][]f32 = &.{};
    const use_stack = xs.len <= curves_stack.len and len <= curves_stack[0].len;
    if (!use_stack) {
        curves_heap = try alloc.alloc([]f32, xs.len);
        for (curves_heap) |*c| c.* = &.{};
    }
    defer if (!use_stack) {
        for (curves_heap) |c| {
            if (c.len > 0) alloc.free(c);
        }
        alloc.free(curves_heap);
    };
    const max_dx: i32 = card_w - @as(i32, @intCast(a.w));
    for (xs, 0..) |x, ci| {
        const curve: []f32 = if (use_stack)
            curves_stack[ci][0..len]
        else blk: {
            curves_heap[ci] = try alloc.alloc(f32, len);
            break :blk curves_heap[ci];
        };
        for (curve, 0..) |*slot, yi| {
            const y = rarity_search_top + @as(i32, @intCast(yi));
            // 步长 2 粗扫 + 最优位置 ±1 精修，减少一半 anchorScore 调用。
            var best: f64 = 0;
            var best_dx: i32 = 0;
            var dx: i32 = 0;
            while (dx <= max_dx) : (dx += 2) {
                const s = anchorScore(a, img, x + dx, y);
                if (s > best) {
                    best = s;
                    best_dx = dx;
                }
                if (best >= 0.99) break;
            }
            if (best < 0.99) {
                if (best_dx > 0) {
                    const s = anchorScore(a, img, x + best_dx - 1, y);
                    if (s > best) best = s;
                }
                if (best_dx < max_dx) {
                    const s = anchorScore(a, img, x + best_dx + 1, y);
                    if (s > best) best = s;
                }
            }
            slot.* = @floatCast(best);
        }
    }

    var phase: i32 = 0;
    while (phase < pitch) : (phase += 1) {
        const first = rarity_search_top + @mod(phase - rarity_search_top, pitch);
        var rows: usize = 0;
        var support_sum: usize = 0;
        var score_sum: f64 = 0;
        var first_star_y: i32 = 0;
        var star_y = first;
        const last_star = rarity_search_bottom - @as(i32, @intCast(a.h));
        while (star_y <= last_star) : (star_y += pitch) {
            const index: usize = @intCast(star_y - rarity_search_top);
            var support: usize = 0;
            var mean_score: f64 = 0;
            for (0..xs.len) |ci| {
                const s: f64 = if (use_stack) curves_stack[ci][index] else curves_heap[ci][index];
                mean_score += s;
                if (s >= rarity_threshold) support += 1;
            }
            if (support >= rarity_min_columns) {
                if (rows == 0) first_star_y = star_y;
                rows += 1;
                support_sum += support;
                score_sum += mean_score / @as(f64, @floatFromInt(xs.len));
            }
        }
        if (rows < 2) continue;
        const card_phase = @mod(first_star_y - rarity_to_card_top, pitch);
        var origins: std.ArrayList(i32) = .empty;
        errdefer origins.deinit(alloc);
        var top = card_phase;
        while (top < 720) : (top += pitch) try origins.append(alloc, top);
        const owned = try origins.toOwnedSlice(alloc);
        out.append(alloc, .{
            .phase = card_phase,
            .origins = owned,
            .rows = rows,
            .support = support_sum,
            .score_sum = score_sum,
        }) catch |err| {
            alloc.free(owned);
            return err;
        };
    }
    return out;
}

fn freeRowCandidates(alloc: std.mem.Allocator, list: *std.ArrayList(RowCandidate)) void {
    for (list.items) |c| alloc.free(c.origins);
    list.deinit(alloc);
}

fn circularPhaseDiff(a: i32, b: i32, pitch: i32) i32 {
    const d = @mod(a - b, pitch);
    return @min(d, pitch - d);
}

/// 星级曲线 → 至少两行、间距 pitch px 的整页相位，外推卡片顶部行（从者 149 / 礼装 142）。
fn rowOrigins(ctx: *context.Context, alloc: std.mem.Allocator, a: *const Anchor, xs: []const i32, pitch: i32) !?[]i32 {
    var cands = try rowCandidates(ctx, alloc, a, xs, pitch);
    if (cands.items.len == 0) {
        cands.deinit(alloc);
        return null;
    }
    var best_idx: usize = 0;
    for (cands.items, 0..) |cand, i| {
        if (i > 0 and betterRow(cand, cands.items[best_idx])) best_idx = i;
    }
    const chosen = cands.items[best_idx];
    for (cands.items, 0..) |cand, i| {
        if (i != best_idx) alloc.free(cand.origins);
    }
    cands.deinit(alloc);
    return chosen.origins;
}

// ---------------------------------------------------------------- 页面身份匹配
const CoarseHit = struct { id: []const u8, variant: usize, score: f64 };

const ServantCellScratch = struct {
    arena: std.heap.ArenaAllocator,
    coarse: [coarse_dim]f32 = undefined,
    fine: [@as(usize, feature_w) * feature_h * 3]f32 = undefined,

    fn init() ServantCellScratch {
        return .{ .arena = std.heap.ArenaAllocator.init(std.heap.page_allocator) };
    }

    fn deinit(self: *ServantCellScratch) void {
        self.arena.deinit();
    }
};

fn finerHitOffset(ctx: *context.Context, db: *const Db, scratch: *ServantCellScratch, frame: *const vision.RgbaImage, origin_y: i32, x: i32, reg: FeatureRegion) ?Observed {
    _ = scratch.arena.reset(.retain_capacity);
    const work = scratch.arena.allocator();
    const scaled_x = @as(i32, @intFromFloat(@as(f64, @floatFromInt(reg.x1)) * servant_overview_scale));
    const scaled_y = @as(i32, @intFromFloat(@as(f64, @floatFromInt(reg.y1)) * servant_overview_scale));
    const scaled_x2 = @as(i32, @intFromFloat(@as(f64, @floatFromInt(reg.x2)) * servant_overview_scale));
    const scaled_y2 = @as(i32, @intFromFloat(@as(f64, @floatFromInt(reg.y2)) * servant_overview_scale));
    const top = origin_y + scaled_y;
    const bottom = origin_y + scaled_y2;
    const left = x + scaled_x;
    const right = x + scaled_x2; // +3 抖动在真机校准时再补，先按主区域/短区域两档
    if (top < rarity_search_top or bottom > rarity_search_bottom or left < 0 or right > 1280) return null;

    var crop = ctx.cropImageAlloc(work, frame, .{ .x = left, .y = top, .w = right - left, .h = bottom - top }) catch return null;
    defer crop.deinit(work);
    // 空槽位/背景拒绝：底部空槽背景可能是带亮斑的模糊渐变（亮度 sd 可 >30，如 31.5），
    // 但纹理梯度很低；真实卡片（含 600300 这类暗色低对比头像，模板梯度约 3.2）仍有明显边缘。
    // 用平均亮度梯度门控，避免暗色真实卡被亮度 sd 门控误拒、同时拦住空槽背景。
    {
        const cw: usize = crop.width;
        const ch: usize = crop.height;
        if (cw < 2 or ch < 2) return null;
        var gsum: u64 = 0;
        var gn: u64 = 0;
        var cy: usize = 0;
        while (cy < ch) : (cy += 1) {
            var cx: usize = 0;
            while (cx < cw) : (cx += 1) {
                const o = (cy * cw + cx) * 4;
                const l: i32 = @intCast((@as(u32, crop.pix[o]) + @as(u32, crop.pix[o + 1]) + @as(u32, crop.pix[o + 2])) / 3);
                if (cx + 1 < cw) {
                    const o2 = (cy * cw + cx + 1) * 4;
                    const l2: i32 = @intCast((@as(u32, crop.pix[o2]) + @as(u32, crop.pix[o2 + 1]) + @as(u32, crop.pix[o2 + 2])) / 3);
                    gsum += @intCast(@abs(l2 - l));
                    gn += 1;
                }
                if (cy + 1 < ch) {
                    const o3 = ((cy + 1) * cw + cx) * 4;
                    const l3: i32 = @intCast((@as(u32, crop.pix[o3]) + @as(u32, crop.pix[o3 + 1]) + @as(u32, crop.pix[o3 + 2])) / 3);
                    gsum += @intCast(@abs(l3 - l));
                    gn += 1;
                }
            }
        }
        if (gn == 0 or gsum * 10 < gn * 22) return null;
    }
    normalizedVectorInto(ctx, work, &crop, coarse_w, coarse_h, true, &scratch.coarse) catch return null;
    normalizedVectorInto(ctx, work, &crop, feature_w, feature_h, false, &scratch.fine) catch return null;

    // 第一级：按 region 连续排列的 12x12 灰度粗筛（常驻 L2 顺序扫，同 id 连续去重零 strcmp）。
    const ri: usize = if (reg.y2 == 76) 0 else 1;
    const cr = &db.coarse_regions[ri];
    var top_hits: [coarse_candidates]CoarseHit = undefined;
    var top_len: usize = 0;
    var cur_gid: u32 = std.math.maxInt(u32);
    var cur_best_s: f64 = -std.math.inf(f64);
    var cur_best_vi: usize = 0;
    for (0..cr.variant_idx.len) |ci| {
        const s = dotF16(&scratch.coarse, cr.vecs[ci * coarse_dim ..][0..coarse_dim]);
        const gid = cr.id_group[ci];
        const vi: usize = cr.variant_idx[ci];
        if (gid == cur_gid) {
            if (s > cur_best_s) {
                cur_best_s = s;
                cur_best_vi = vi;
            }
        } else {
            if (cur_gid != std.math.maxInt(u32)) {
                insertTopHit(&top_hits, &top_len, db.variants[cur_best_vi].id, cur_best_vi, cur_best_s);
            }
            cur_gid = gid;
            cur_best_s = s;
            cur_best_vi = vi;
        }
    }
    if (cur_gid != std.math.maxInt(u32)) {
        insertTopHit(&top_hits, &top_len, db.variants[cur_best_vi].id, cur_best_vi, cur_best_s);
    }

    // 第二级：对粗筛候选做完整 48x38x3 特征点积，要求唯一性（次优分差）。
    var best: ?struct { score: f64, v: Variant } = null;
    var second: f64 = -1;
    for (top_hits[0..top_len]) |h| {
        const v = db.variants[h.variant];
        const s = dotF16(&scratch.fine, v.fine);
        if (best == null or s > best.?.score) {
            if (best) |old| second = old.score;
            best = .{ .score = s, .v = v };
        } else if (s > second) {
            second = s;
        }
    }
    const b = best orelse return null;
    const margin = b.score - second;
    // 低分候选必须有更大的唯一性余量：真实低分卡（如 101400 ≈0.53）margin 通常 >0.17，
    // 而空槽/背景误命中往往低分低余量（实测 0.52/0.087）。
    const accepted = margin >= servant_margin and
        (b.score >= 0.55 or (b.score >= servant_threshold and margin >= 0.12));
    if (ctx.recogLogEnabled()) {
        ctx.logf("debug", "roster cell oy={d} x={d} reg={d}: best={s} score={d:.3} margin={d:.3} accepted={}", .{
            origin_y, x, reg.y1, b.v.id, b.score, margin, accepted,
        });
    }
    if (!accepted) return null;
    const row = tables.lookupServantListById(b.v.id) orelse tables.findServantListById(ctx_catalog, b.v.id) orelse return null;
    return .{
        .id = b.v.id,
        .name = row.name,
        .class = row.class,
        .collection_no = row.collection_no,
        .rarity = row.rarity,
        .template = b.v.template,
        .score = b.score,
        .cx = x + @as(i32, @intCast(card_w / 2)),
        .cy = origin_y + @as(i32, @intCast(card_w / 2)),
    };
}

/// 与 MaaFgo 同源的纵向 ±3px 抖动兜底：主相位命中直接用；主相位被阈值/边距拒绝时，
/// 再试 -3/+3 两个偏移，取通过校验的最高分身份。命中中心仍按未偏移的卡片行坐标输出。
fn finerHit(ctx: *context.Context, db: *const Db, scratch: *ServantCellScratch, frame: *const vision.RgbaImage, origin_y: i32, x: i32, reg: FeatureRegion) ?Observed {
    if (finerHitOffset(ctx, db, scratch, frame, origin_y, x, reg)) |hit| {
        var h = hit;
        h.cy = origin_y + @as(i32, @intCast(card_w / 2));
        return h;
    }
    var best: ?Observed = null;
    const offsets = [_]i32{ -3, 3 };
    for (offsets) |dy| {
        if (finerHitOffset(ctx, db, scratch, frame, origin_y + dy, x, reg)) |hit| {
            var h = hit;
            h.cy = origin_y + @as(i32, @intCast(card_w / 2));
            if (best == null or h.score > best.?.score) best = h;
        }
    }
    return best;
}

// 当前帧的图鉴表（initDb 时绑定；任务线程单线程持有，无锁）。
var ctx_catalog: []const tables.ServantListRow = &.{};

fn pageHits(ctx: *context.Context, db: *const Db, origins: []const i32, xs: []const i32, out: *std.StringHashMap(Observed), instances: ?*std.ArrayList(ServantPageHit)) !void {
    const alloc = ctx.deps.allocator;
    const frame = ctx.frame() orelse return;
    var scratch = ServantCellScratch.init();
    defer scratch.deinit();
    for (origins, 0..) |oy, row_idx| {
        for (xs, 0..) |x, col_idx| {
            for (feature_regions, 0..) |reg, ri| {
                // 短裁剪仅用于底部行（主区域超出搜索下界）。
                const y2 = @as(i32, @intFromFloat(@as(f64, @floatFromInt(reg.y2)) * servant_overview_scale));
                if (ri == 1 and oy + y2 <= rarity_search_bottom) continue;
                if (finerHit(ctx, db, &scratch, frame, oy, x, reg)) |hit| {
                    if (instances) |inst| {
                        try inst.append(alloc, .{ .obs = hit, .row = row_idx, .col = col_idx });
                    } else if (out.get(hit.id)) |old| {
                        // 同一从者多张重复卡（灵基一览逐副本展示）：按「等级顺序 降序」取列表
                        // 更靠前（等级更高）的那张，而不是取特征分更高的那张。
                        const earlier = hit.cy < old.cy or (hit.cy == old.cy and hit.cx < old.cx);
                        if (earlier) try out.put(hit.id, hit);
                    } else {
                        try out.put(hit.id, hit);
                    }
                }
            }
        }
    }
}

fn stableHits(ctx: *context.Context, db: *const Db, origins: []const i32, alloc: std.mem.Allocator, anchor: *const Anchor) !std.StringHashMap(Observed) {
    var first: std.StringHashMap(Observed) = .init(alloc);
    errdefer first.deinit();
    try pageHits(ctx, db, origins, &card_x, &first, null);
    _ = ctx.sleepMs(350);
    if (!refreshOk(ctx)) return first;
    const origins2 = (try rowOrigins(ctx, alloc, anchor, &card_x, row_pitch)) orelse return first;
    defer alloc.free(origins2);
    var second: std.StringHashMap(Observed) = .init(alloc);
    defer second.deinit();
    try pageHits(ctx, db, origins2, &card_x, &second, null);

    var result: std.StringHashMap(Observed) = .init(alloc);
    errdefer result.deinit();
    var it = first.valueIterator();
    while (it.next()) |hit| {
        if (second.get(hit.id)) |other| {
            if (@abs(hit.cx - other.cx) <= stability_delta and @abs(hit.cy - other.cy) <= stability_delta) {
                try result.put(hit.id, hit.*);
            }
        }
    }
    first.deinit();
    return result;
}

// ---------------------------------------------------------------- 到底检测
fn scrollThumbBottom(ctx: *context.Context, alloc: std.mem.Allocator) !?i32 {
    const img = ctx.frame() orelse return null;
    const x0: usize = 1210;
    const x1: usize = 1275;
    const y0: usize = 165;
    const y1: usize = 715;
    const w = x1 - x0;
    const h = y1 - y0;
    const mask = try alloc.alloc(bool, w * h);
    defer alloc.free(mask);
    for (0..h) |yy| {
        for (0..w) |xx| {
            const p = img.pix[((y0 + yy) * img.width + x0 + xx) * 4 ..][0..3];
            const mx: u16 = @max(p[0], @max(p[1], p[2]));
            const mn: u16 = @min(p[0], @min(p[1], p[2]));
            const sat: u32 = if (mx == 0) 0 else @as(u32, mx - mn) * 255 / mx;
            mask[yy * w + xx] = mx > 180 and sat < 80;
        }
    }
    const visited = try alloc.alloc(bool, w * h);
    defer alloc.free(visited);
    @memset(visited, false);
    var stack: std.ArrayList(usize) = .empty;
    defer stack.deinit(alloc);
    var best_area: usize = 0;
    var best_bottom: i32 = -1;
    for (0..h) |yy| {
        for (0..w) |xx| {
            const start = yy * w + xx;
            if (!mask[start] or visited[start]) continue;
            stack.clearRetainingCapacity();
            try stack.append(alloc, start);
            visited[start] = true;
            var min_x: usize = w;
            var max_x: usize = 0;
            var min_y: usize = h;
            var max_y: usize = 0;
            var area: usize = 0;
            while (stack.pop()) |idx| {
                const cy = idx / w;
                const cx = idx % w;
                area += 1;
                min_x = @min(min_x, cx);
                max_x = @max(max_x, cx);
                min_y = @min(min_y, cy);
                max_y = @max(max_y, cy);
                var dy: i32 = -1;
                while (dy <= 1) : (dy += 1) {
                    var dx: i32 = -1;
                    while (dx <= 1) : (dx += 1) {
                        const nx: i32 = @as(i32, @intCast(cx)) + dx;
                        const ny: i32 = @as(i32, @intCast(cy)) + dy;
                        if (nx < 0 or ny < 0 or nx >= @as(i32, @intCast(w)) or ny >= @as(i32, @intCast(h))) continue;
                        const ni: usize = @as(usize, @intCast(ny)) * w + @as(usize, @intCast(nx));
                        if (mask[ni] and !visited[ni]) {
                            visited[ni] = true;
                            try stack.append(alloc, ni);
                        }
                    }
                }
            }
            const bw = max_x - min_x + 1;
            const bh = max_y - min_y + 1;
            if (bw >= 18 and bw <= 30 and bh >= 30 and bh <= 550 and area >= 300 and area > best_area) {
                best_area = area;
                best_bottom = @intCast(y0 + max_y + 1);
            }
        }
    }
    if (best_area == 0) return null;
    return best_bottom;
}

const Signature = struct {
    pix: [232 * 106]u8,

    fn diffMean(a: *const Signature, b: *const Signature) f64 {
        var sum: u64 = 0;
        for (a.pix, b.pix) |x, y| sum += @abs(@as(i32, x) - @as(i32, y));
        return @as(f64, @floatFromInt(sum)) / @as(f64, @floatFromInt(a.pix.len)) / 255.0;
    }
};

fn pageSignature(ctx: *context.Context, alloc: std.mem.Allocator) !Signature {
    const frame = ctx.frame() orelse return error.NoFrame;
    var crop = try ctx.cropImage(frame, .{ .x = 70, .y = 165, .w = 1160, .h = 530 });
    defer crop.deinit(alloc);
    var small = try ctx.resizeImage(&crop, 232, 106);
    defer small.deinit(alloc);
    var sig: Signature = undefined;
    for (0..232 * 106) |i| {
        const p = small.pix[i * 4 ..][0..3];
        sig.pix[i] = @intCast((@as(u32, p[0]) + p[1] + p[2]) / 3);
    }
    return sig;
}

// ---------------------------------------------------------------- 进池 / 列表准备
fn smallIconsVisible(ctx: *context.Context) bool {
    return ctx.match("inventory/icon_scale_small", icon_small_roi, th_template).found;
}

fn enterInventory(ctx: *context.Context, detect: *detect_mod.Detect) bool {
    const start = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds();
    var entered = false;
    while (!ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        if (smallIconsVisible(ctx)) return true;
        if (entered) {
            // 已经确认进入灵基一览但尚未切到小图标：点左下角缩放按钮，
            // 落点来自已确认的布局检测 ROI 派生，不是写死全屏坐标。
            tapRect(ctx, icon_scale_btn, "切换小图标按钮");
            _ = ctx.sleepMs(1000);
            continue;
        }
        // 用严格阈值避免误命中：formation 真命中≈0.002（假≈0.15）、
        // servant_list_entry 真≈0.003（主界面假≈0.07）、menu 真≈0.002（关闭按钮假≈0.057）。
        if (tapMatchTh(ctx, "inventory/formation", formation_roi, 0.05, "编队菜单")) {
            _ = ctx.sleepMs(1000);
            continue;
        }
        if (tapMatchTh(ctx, "inventory/servant_list_entry", servant_entry_roi, 0.03, "灵基一览")) {
            entered = true;
            _ = ctx.sleepMs(1500);
            continue;
        }
        if (tapMatchTh(ctx, "inventory/menu", menu_roi, 0.03, "主界面 MENU")) {
            _ = ctx.sleepMs(1000);
            continue;
        }
        if (detect.isMainInterface() and !entered) {
            ctx.log("warn", "主界面未识别到 MENU 抽屉，无法进入灵基一览");
            return false;
        }
        const elapsed = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds() - start;
        if (elapsed > 20_000 * 1_000_000) {
            ctx.log("error", "进入灵基一览超时，停机保留现场");
            return false;
        }
        _ = ctx.sleepMs(500);
    }
    return false;
}

fn filterPanelVisible(ctx: *context.Context) bool {
    // 列表页的「返回」等按钮会被 filter_confirm 的宽松阈值误命中（实测 score≈0.06，
    // 真面板为 0.005）；因此限定在面板底部按钮条内并以严格阈值同时确认
    // 「回到初始设定」+「决定」两个按钮（真面板 score 分别约 0.024 / 0.005）。
    const bottom_bar = Rect{ .x = 0, .y = 590, .w = 1280, .h = 100 };
    if (!ctx.match("inventory/filter_reset", bottom_bar, 0.05).found) return false;
    if (!ctx.match("inventory/filter_confirm", bottom_bar, 0.05).found) return false;
    return true;
}

fn openFilterPanel(ctx: *context.Context) bool {
    if (filterPanelVisible(ctx)) return true;
    tapRect(ctx, filter_toggle, "打开筛选面板");
    _ = ctx.sleepMs(1200);
    _ = refreshOk(ctx);
    if (!filterPanelVisible(ctx)) {
        _ = ctx.sleepMs(700);
        _ = refreshOk(ctx);
    }
    return filterPanelVisible(ctx);
}

const full_screen_roi = Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 };

// 筛选面板固定布局（「筛选设定」面板经 filter_reset / filter_confirm 模板确认后使用）：
// 顶部稀有度按钮行；种类行（在面板滚动到「种类」小节后动态扫描定位）。
const filter_rarity5_btn = Rect{ .x = 175, .y = 211, .w = 180, .h = 64 };
const filter_rarity4_btn = Rect{ .x = 363, .y = 211, .w = 180, .h = 64 };

fn insetRect(r: Rect, d: i32) Rect {
    return .{ .x = r.x + d, .y = r.y + d, .w = r.w - 2 * d, .h = r.h - 2 * d };
}

fn rectAvgColor(ctx: *context.Context, r: Rect) [3]f64 {
    const img = ctx.frame() orelse return .{ 0, 0, 0 };
    const iw: i32 = @intCast(img.width);
    const ih: i32 = @intCast(img.height);
    const x0 = @max(0, @min(r.x, iw - 1));
    const y0 = @max(0, @min(r.y, ih - 1));
    const x1 = @max(x0 + 1, @min(r.x + r.w, iw));
    const y1 = @max(y0 + 1, @min(r.y + r.h, ih));
    var sum = [3]u64{ 0, 0, 0 };
    var count: u64 = 0;
    var y = y0;
    while (y < y1) : (y += 1) {
        var x = x0;
        while (x < x1) : (x += 2) {
            const i = (@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4;
            sum[0] += img.pix[i];
            sum[1] += img.pix[i + 1];
            sum[2] += img.pix[i + 2];
            count += 1;
        }
    }
    if (count == 0) return .{ 0, 0, 0 };
    const n: f64 = @floatFromInt(count);
    return .{ @as(f64, @floatFromInt(sum[0])) / n, @as(f64, @floatFromInt(sum[1])) / n, @as(f64, @floatFromInt(sum[2])) / n };
}

/// 筛选按钮选中态：灰白（低饱和）为选中，蓝为未选中（与 task_mail 的礼物盒筛选按钮同语义）。
fn filterButtonSelected(ctx: *context.Context, r: Rect) bool {
    const c = rectAvgColor(ctx, insetRect(r, 6));
    const mx = @max(c[0], @max(c[1], c[2]));
    const mn = @min(c[0], @min(c[1], c[2]));
    return mx - mn < 50.0;
}

fn rectOcrHas(ctx: *context.Context, r: Rect, needle: []const u8) bool {
    const text = ctx.ocrText(r) catch return false;
    defer ctx.deps.allocator.free(text);
    return std.mem.indexOf(u8, text, needle) != null;
}

/// 把筛选面板上的一个开关按钮确保设为选中态：先 OCR 核对按钮标签，再点击并复核灰白选中色。
fn ensureFilterSelected(ctx: *context.Context, r: Rect, label: []const u8, label_text: []const u8) bool {
    if (!refreshOk(ctx)) return false;
    if (filterButtonSelected(ctx, r)) return true;
    if (!rectOcrHas(ctx, r, label_text)) {
        ctx.logf("error", "筛选按钮标签校验失败：{s}（未读到「{s}」）", .{ label, label_text });
        return false;
    }
    var attempt: usize = 0;
    while (attempt < 2) : (attempt += 1) {
        tapRect(ctx, r, label);
        _ = ctx.sleepMs(600);
        if (!refreshOk(ctx)) return false;
        if (filterButtonSelected(ctx, r)) return true;
    }
    ctx.logf("error", "{s} 选中态复核失败", .{label});
    return false;
}

fn isFilterButtonPixel(r: u8, g: u8, b: u8) bool {
    if (r >= 190 and g >= 190 and b >= 190) return true; // 灰白选中态
    return b >= 150 and g >= 95 and @as(i32, b) - @as(i32, r) >= 85; // 蓝色未选中态
}

fn pxIsFilterButton(img: *const vision.RgbaImage, x: i32, y: i32) bool {
    const i = (@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4;
    return isFilterButtonPixel(img.pix[i], img.pix[i + 1], img.pix[i + 2]);
}

/// 行内按钮色像素总数达到阈值（文字会把单行按钮色段切开，故按整行总量判带）。
fn rowHasButtonBand(img: *const vision.RgbaImage, y: i32) bool {
    var count: i32 = 0;
    var x: i32 = 200;
    while (x < 1060) : (x += 1) {
        if (pxIsFilterButton(img, x, y)) {
            count += 1;
            if (count >= 150) return true;
        }
    }
    return false;
}

/// 在面板滚动区域里定位「种类」小节的「从者」按钮：扫描三按钮行的按钮色带，
/// 再对每个候选按钮做单行 OCR 确认标签是「从者」。
fn findKindServantButton(ctx: *context.Context) ?Rect {
    if (!refreshOk(ctx)) return null;
    const img = ctx.frame() orelse return null;
    var y: i32 = 110;
    while (y < 595) {
        if (!rowHasButtonBand(img, y)) {
            y += 1;
            continue;
        }
        const y0 = y;
        while (y < 595 and rowHasButtonBand(img, y)) y += 1;
        const y1 = y - 1;
        const bh = y1 - y0 + 1;
        if (bh < 30 or bh > 90) continue;
        // 按列聚合找连续按钮色段（按钮内文字只占少部分高度，过半即算按钮列）。
        const sy0 = y0 + 2;
        const sy1 = y1 - 2;
        var runs_x: [8][2]i32 = undefined;
        var runs_n: usize = 0;
        var run_start: i32 = -1;
        var xx: i32 = 200;
        while (xx < 1060) : (xx += 1) {
            var hits: i32 = 0;
            var yy = sy0;
            while (yy <= sy1) : (yy += 1) {
                if (pxIsFilterButton(img, xx, yy)) hits += 1;
            }
            const is_btn = hits * 2 >= (sy1 - sy0 + 1);
            if (is_btn) {
                if (run_start < 0) run_start = xx;
            } else if (run_start >= 0) {
                const rw = xx - run_start;
                if (rw >= 80 and runs_n < runs_x.len) {
                    runs_x[runs_n] = .{ run_start, rw };
                    runs_n += 1;
                }
                run_start = -1;
            }
        }
        if (run_start >= 0) {
            const rw = 1060 - run_start;
            if (rw >= 80 and runs_n < runs_x.len) {
                runs_x[runs_n] = .{ run_start, rw };
                runs_n += 1;
            }
        }
        if (runs_n < 3) continue;
        var ri: usize = 0;
        while (ri < runs_n) : (ri += 1) {
            const rx = runs_x[ri][0];
            const rw = runs_x[ri][1];
            if (rx < 280 or rx > 460 or rw < 150 or rw > 220) continue;
            const rect = Rect{ .x = rx, .y = y0, .w = rw, .h = bh };
            if (rectOcrHas(ctx, rect, "从者")) return rect;
        }
    }
    return null;
}

/// 筛选面板滚到「种类」小节并勾选「从者」，排除经验值/芙芙等强化素材。
fn selectKindServantFilter(ctx: *context.Context) bool {
    var attempt: usize = 0;
    while (attempt < 42 and !ctx.isCancelled()) : (attempt += 1) {
        if (!refreshOk(ctx)) return false;
        if (findKindServantButton(ctx)) |rect| {
            ctx.logf("debug", "筛选面板「种类-从者」按钮定位 {d},{d} {d}x{d}（attempt={d}）", .{ rect.x, rect.y, rect.w, rect.h, attempt });
            return ensureFilterSelected(ctx, rect, "筛选-种类从者", "从者");
        }
        // 小步慢拖（约 120px），让「种类」行在 3~4 帧中持续可见，避免惯性/OCR 单帧误读跳过。
        const s = vision.toNormalized(800, 520);
        const e = vision.toNormalized(800, 400);
        ctx.swipe(s.x, s.y, e.x, e.y, 700) catch {};
        _ = ctx.sleepMs(500);
    }
    ctx.log("error", "筛选面板未找到「种类」从者选项，停机保留现场");
    return false;
}

/// 把从者列表复位为「全量 / 小图标 / 顶部」（MaaFgo 筛选重置链）。
fn prepareList(ctx: *context.Context) bool {
    if (!smallIconsVisible(ctx)) {
        ctx.log("error", "当前不是小图标灵基一览仓库页，停机保留现场");
        return false;
    }
    // 当前国服 UI 顶部没有旧版「全部」筛选条；统一打开筛选面板 → 回到初始设定 → 决定。
    if (!openFilterPanel(ctx)) {
        ctx.log("error", "筛选面板未能打开，停机保留现场");
        return false;
    }
    tapRect(ctx, filter_panel_top, "筛选面板回顶");
    _ = ctx.sleepMs(500);
    const filter_bar_roi = Rect{ .x = 0, .y = 590, .w = 1280, .h = 100 };
    if (!tapMatch(ctx, "inventory/filter_reset", filter_bar_roi, "回到初始设定")) return false;
    _ = ctx.sleepMs(500);
    if (!tapMatch(ctx, "inventory/filter_confirm", filter_bar_roi, "筛选决定(重置)")) return false;
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx)) return false;
    if (!smallIconsVisible(ctx)) {
        ctx.log("error", "筛选后小图标布局丢失，停机保留现场");
        return false;
    }
    tapRect(ctx, list_reset_btn, "列表复位顶部");
    _ = ctx.sleepMs(1200);
    _ = refreshOk(ctx);
    return true;
}

/// roster-scan 专用：进入列表先重置筛选，再勾选「★5 + ★4 稀有度」+「种类=从者」，
/// 排除经验值/芙芙等强化素材；确认后回到列表顶部。
fn prepareRosterList(ctx: *context.Context) bool {
    if (!smallIconsVisible(ctx)) {
        ctx.log("error", "当前不是小图标灵基一览仓库页，停机保留现场");
        return false;
    }
    if (!openFilterPanel(ctx)) {
        ctx.log("error", "筛选面板未能打开，停机保留现场");
        return false;
    }
    tapRect(ctx, filter_panel_top, "筛选面板回顶");
    _ = ctx.sleepMs(500);
    const filter_bar_roi = Rect{ .x = 0, .y = 590, .w = 1280, .h = 100 };
    if (!tapMatch(ctx, "inventory/filter_reset", filter_bar_roi, "回到初始设定")) return false;
    _ = ctx.sleepMs(500);
    if (!ensureFilterSelected(ctx, filter_rarity5_btn, "筛选★5", "5")) return false;
    if (!ensureFilterSelected(ctx, filter_rarity4_btn, "筛选★4", "4")) return false;
    if (!selectKindServantFilter(ctx)) return false;
    if (!tapMatch(ctx, "inventory/filter_confirm", filter_bar_roi, "筛选决定(★5+★4+从者)")) return false;
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx)) return false;
    if (filterPanelVisible(ctx)) {
        ctx.log("error", "筛选面板未关闭，停机保留现场");
        return false;
    }
    if (!smallIconsVisible(ctx)) {
        ctx.log("error", "筛选后小图标布局丢失，停机保留现场");
        return false;
    }
    tapRect(ctx, list_reset_btn, "列表复位顶部");
    _ = ctx.sleepMs(1200);
    _ = refreshOk(ctx);
    return true;
}

// ---------------------------------------------------------------- 输出
fn tapTemplateFull(ctx: *context.Context, name: []const u8, label: []const u8) bool {
    return tapMatch(ctx, name, .{ .x = 0, .y = 0, .w = 1280, .h = 720 }, label);
}

fn switchToEquipTab(ctx: *context.Context) bool {
    if (!smallIconsVisible(ctx)) return false;
    var tries: usize = 0;
    while (tries < 12 and !ctx.isCancelled()) : (tries += 1) {
        tapRect(ctx, equip_tab, "切换礼装仓库");
        _ = ctx.sleepMs(1200);
        if (!refreshOk(ctx)) return false;
        if (hsvOrangeRatio(ctx, equip_tab_roi) >= 0.35 and smallIconsVisible(ctx)) return true;
    }
    ctx.log("error", "未能切换到礼装仓库页，停机保留现场");
    return false;
}

/// MaaFgo `个人库存-礼装筛选四五星` / `个人库存-礼装筛选仅羁绊`。
fn prepareEquipList(ctx: *context.Context, bond: bool) bool {
    if (!smallIconsVisible(ctx)) {
        ctx.log("error", "当前不是小图标灵基一览礼装页，停机");
        return false;
    }
    if (bond) {
        ctx.log("warn", "礼装羁绊筛选模板尚未校准，本次按全部礼装扫描");
    }
    if (!filterPanelVisible(ctx)) {
        tapRect(ctx, filter_toggle, "打开礼装筛选面板");
        _ = ctx.sleepMs(1200);
        _ = refreshOk(ctx);
        if (!filterPanelVisible(ctx)) {
            _ = ctx.sleepMs(700);
            _ = refreshOk(ctx);
        }
    }
    if (!filterPanelVisible(ctx)) {
        ctx.log("error", "礼装筛选面板未能打开，停机保留现场");
        return false;
    }
    tapRect(ctx, filter_panel_top, "筛选面板回顶");
    _ = ctx.sleepMs(500);
    const filter_bar_roi = Rect{ .x = 0, .y = 590, .w = 1280, .h = 100 };
    if (!tapMatch(ctx, "inventory/filter_reset", filter_bar_roi, "礼装筛选重置")) return false;
    _ = ctx.sleepMs(500);
    if (!tapMatch(ctx, "inventory/filter_confirm", filter_bar_roi, "筛选决定(重置)")) return false;
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx) or !smallIconsVisible(ctx)) return false;
    tapRect(ctx, list_reset_btn, "礼装列表复位顶部");
    _ = ctx.sleepMs(1200);
    _ = refreshOk(ctx);
    return true;
}

fn equipOutputPath(alloc: std.mem.Allocator, path: []const u8) ![]u8 {
    const stem = if (std.mem.endsWith(u8, path, ".json")) path[0 .. path.len - 5] else path;
    return std.fmt.allocPrint(alloc, "{s}_equips.json", .{stem});
}

/// 默认输出落安装目录（便携式数据目录）；显式 opts.output 仍按用户给定路径。
fn resolveOutputPath(alloc: std.mem.Allocator, io: std.Io, opts_output: []const u8, default_name: []const u8) ![]u8 {
    if (opts_output.len > 0) return alloc.dupe(u8, opts_output);
    return app_paths.dataPathAlloc(io, alloc, default_name);
}

fn writeEquipOutput(ctx: *context.Context, path: []const u8, observed: *const std.StringHashMap(EquipObserved), pages: i64, complete: bool) bool {
    const alloc = ctx.deps.allocator;
    const io = ctx.deps.io;
    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    var entries: std.ArrayList(*const EquipObserved) = .empty;
    defer entries.deinit(alloc);
    var it = observed.valueIterator();
    while (it.next()) |v| entries.append(alloc, v) catch return false;
    std.mem.sort(*const EquipObserved, entries.items, {}, struct {
        fn lessThan(_: void, a: *const EquipObserved, b: *const EquipObserved) bool {
            if (a.collection_no != b.collection_no) return a.collection_no < b.collection_no;
            return std.mem.order(u8, a.id, b.id) == .lt;
        }
    }.lessThan);

    w.writeAll("{\n  \"schema_version\": 1,\n  \"kind\": \"equips\",\n  \"source\": \"scan\",\n") catch return false;
    const secs = std.Io.Timestamp.now(io, .real).toSeconds();
    w.print("  \"generated_at_epoch\": {d},\n  \"scan_complete\": {s},\n  \"pages\": {d},\n", .{
        secs,
        if (complete) "true" else "false",
        pages,
    }) catch return false;
    w.print("  \"catalog_count\": {d},\n  \"count\": {d},\n  \"equips\": [", .{ equip_catalog.len, entries.items.len }) catch return false;
    for (entries.items, 0..) |o, i| {
        if (i > 0) w.writeAll(",") catch return false;
        w.writeAll("\n    {\"id\":\"") catch return false;
        api.writeJsonStringContent(w, o.id) catch return false;
        w.print("\",\"collection_no\":{d},\"name\":\"", .{o.collection_no}) catch return false;
        api.writeJsonStringContent(w, o.name) catch return false;
        w.print("\",\"rarity\":{d},\"filter_tag\":\"", .{o.rarity}) catch return false;
        api.writeJsonStringContent(w, o.filter_tag) catch return false;
        w.writeAll("\",\"limit_break\":null,\"limit_break_known\":false,\"matched_template\":\"") catch return false;
        api.writeJsonStringContent(w, o.template) catch return false;
        w.print("\",\"match_score\":{d:.4}}}", .{o.score}) catch return false;
    }
    w.writeAll("\n  ]\n}\n") catch return false;
    const bytes = aw.toOwnedSlice() catch return false;
    defer alloc.free(bytes);
    const tmp = std.fmt.allocPrint(alloc, "{s}.tmp", .{path}) catch return false;
    defer alloc.free(tmp);
    if (std.mem.lastIndexOfAny(u8, path, "/\\")) |slash| {
        std.Io.Dir.cwd().createDirPath(io, path[0..slash]) catch {};
    }
    var f = std.Io.Dir.cwd().createFile(io, tmp, .{}) catch return false;
    f.writeStreamingAll(io, bytes) catch {
        f.close(io);
        return false;
    };
    f.close(io);
    const cwd = std.Io.Dir.cwd();
    cwd.rename(tmp, cwd, path, io) catch return false;
    ctx.logf("info", "礼装库已保存: {s}（{d} 件，{d} 页）", .{ path, entries.items.len, pages });
    return true;
}

fn scanEquips(ctx: *context.Context, db: *const EquipDb, anchor: *const Anchor, opts: task_farm.FarmOptions, progress: task_farm.Progress, bond: bool) bool {
    const alloc = ctx.deps.allocator;
    var observed: std.StringHashMap(EquipObserved) = .init(alloc);
    defer observed.deinit();
    const max_pages: i64 = @max(1, opts.inventory_max_pages);
    const servant_path = resolveOutputPath(alloc, ctx.deps.io, opts.output, "servant_inventory.json") catch return false;
    defer alloc.free(servant_path);
    const path = equipOutputPath(alloc, servant_path) catch return false;
    defer alloc.free(path);
    var pages: i64 = 0;
    var bottom_streak: usize = 0;
    var content_streak: usize = 0;
    var null_streak: usize = 0;
    var complete = false;
    ctx.logf("info", "开始礼装库扫描：模式 {s}，上限 {d} 页，输出 {s}", .{ if (bond) "仅羁绊" else "全部四五星", max_pages, path });

    while (pages < max_pages and !ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        if (!smallIconsVisible(ctx)) {
            ctx.log("warn", "礼装页小图标布局丢失，按返回键恢复");
            ctx.key(111) catch {};
            _ = ctx.sleepMs(1500);
            if (!refreshOk(ctx) or !smallIconsVisible(ctx)) return false;
        }
        const origins = (rowOrigins(ctx, alloc, anchor, &card_x, row_pitch) catch return false) orelse {
            null_streak += 1;
            if (null_streak >= 10) {
                ctx.log("error", "连续 10 次未识别到礼装网格相位，停机");
                return false;
            }
            _ = ctx.sleepMs(800);
            continue;
        };
        null_streak = 0;
        defer alloc.free(origins);
        var hits = equipStableHits(ctx, db, origins, alloc, anchor) catch return false;
        var it = hits.valueIterator();
        while (it.next()) |hit| {
            if (observed.get(hit.id)) |old| {
                if (hit.score > old.score) observed.put(hit.id, hit.*) catch {};
            } else {
                observed.put(hit.id, hit.*) catch {};
            }
        }
        hits.deinit();
        pages += 1;
        progress.set(progress.ptr, "逐页扫描礼装", pages);
        if (pages == 1 and observed.count() == 0) {
            ctx.log("error", "首屏未识别出任何礼装，请确认已进入灵基一览礼装页");
            return false;
        }

        const bottom = scrollThumbBottom(ctx, alloc) catch null;
        if (bottom != null and bottom.? >= 690) bottom_streak += 1 else bottom_streak = 0;
        const before_sig = pageSignature(ctx, alloc) catch null;
        const s = vision.toNormalized(1204, equip_swipe_top);
        const e = vision.toNormalized(1204, equip_swipe_bottom);
        ctx.swipe(s.x, s.y, e.x, e.y, 400) catch {};
        _ = ctx.sleepMs(900);
        if (!refreshOk(ctx)) return false;
        const after_sig = pageSignature(ctx, alloc) catch null;
        var diff: f64 = 1;
        if (before_sig) |*bs| {
            if (after_sig) |*as| diff = Signature.diffMean(bs, as);
        }
        if (diff <= 0.012) content_streak += 1 else content_streak = 0;
        if (bottom_streak >= 3 and content_streak >= 3) {
            complete = true;
            break;
        }
        // 羁绊短列表：无滚动条且内容连续 3 轮静止即到底。
        if (bond and bottom == null and content_streak >= 3) {
            complete = true;
            break;
        }
    }
    if (!complete) ctx.log("warn", "礼装扫描未在页数上限内确认到底，输出标记为未完成");
    progress.set(progress.ptr, "已停止", pages);
    return writeEquipOutput(ctx, path, &observed, pages, complete);
}

fn writeOutput(ctx: *context.Context, path: []const u8, observed: *const std.StringHashMap(Observed), pages: i64, complete: bool) bool {
    const alloc = ctx.deps.allocator;
    const io = ctx.deps.io;
    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;

    var entries: std.ArrayList(*const Observed) = .empty;
    defer entries.deinit(alloc);
    var it = observed.valueIterator();
    while (it.next()) |v| entries.append(alloc, v) catch return false;
    std.mem.sort(*const Observed, entries.items, {}, struct {
        fn lessThan(_: void, a: *const Observed, b: *const Observed) bool {
            return a.collection_no < b.collection_no;
        }
    }.lessThan);

    w.writeAll("{\n  \"schema_version\": 1,\n  \"kind\": \"servants\",\n  \"source\": \"scan\",\n") catch return false;
    const secs = std.Io.Timestamp.now(io, .real).toSeconds();
    w.print("  \"generated_at_epoch\": {d},\n  \"scan_complete\": {s},\n  \"pages\": {d},\n", .{
        secs,
        if (complete) "true" else "false",
        pages,
    }) catch return false;
    w.print("  \"catalog_count\": {d},\n  \"count\": {d},\n  \"servants\": [", .{ ctx_catalog.len, entries.items.len }) catch return false;
    for (entries.items, 0..) |o, i| {
        if (i > 0) w.writeAll(",") catch return false;
        w.writeAll("\n    {\"id\":\"") catch return false;
        api.writeJsonStringContent(w, o.id) catch return false;
        w.print("\",\"collection_no\":{d},\"name\":\"", .{o.collection_no}) catch return false;
        api.writeJsonStringContent(w, o.name) catch return false;
        w.writeAll("\",\"class\":\"") catch return false;
        api.writeJsonStringContent(w, o.class) catch return false;
        w.print("\",\"rarity\":{d},\"matched_template\":\"", .{o.rarity}) catch return false;
        api.writeJsonStringContent(w, o.template) catch return false;
        w.print("\",\"match_score\":{d:.4}}}", .{o.score}) catch return false;
    }
    w.writeAll("\n  ]\n}\n") catch return false;
    const bytes = aw.toOwnedSlice() catch return false;
    defer alloc.free(bytes);

    const tmp = std.fmt.allocPrint(alloc, "{s}.tmp", .{path}) catch return false;
    defer alloc.free(tmp);
    if (std.mem.lastIndexOfAny(u8, path, "/\\")) |slash| {
        const dir = path[0..slash];
        std.Io.Dir.cwd().createDirPath(io, dir) catch {};
    }
    var f = std.Io.Dir.cwd().createFile(io, tmp, .{}) catch |err| {
        ctx.logf("error", "库存文件写入失败 {s}: {s}", .{ path, @errorName(err) });
        return false;
    };
    f.writeStreamingAll(io, bytes) catch |err| {
        f.close(io);
        ctx.logf("error", "库存文件写入失败 {s}: {s}", .{ path, @errorName(err) });
        return false;
    };
    f.close(io);
    const cwd = std.Io.Dir.cwd();
    cwd.rename(tmp, cwd, path, io) catch |err| {
        ctx.logf("error", "库存文件替换失败 {s}: {s}", .{ path, @errorName(err) });
        return false;
    };
    ctx.logf("info", "从者库已保存: {s}（{d} 个从者，{d} 页）", .{ path, entries.items.len, pages });
    return true;
}

// ---------------------------------------------------------------- 主入口
fn scanServants(ctx: *context.Context, db: *const Db, anchor: *const Anchor, opts: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    const alloc = ctx.deps.allocator;
    var observed: std.StringHashMap(Observed) = .init(alloc);
    defer observed.deinit();
    const max_pages: i64 = @max(1, opts.inventory_max_pages);
    const path = resolveOutputPath(alloc, ctx.deps.io, opts.output, "servant_inventory.json") catch return false;
    defer alloc.free(path);
    var pages: i64 = 0;
    var bottom_streak: usize = 0;
    var content_streak: usize = 0;
    var null_streak: usize = 0;
    var complete = false;
    ctx.logf("info", "开始从者库扫描：上限 {d} 页，输出 {s}", .{ max_pages, path });

    while (pages < max_pages and !ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        if (!smallIconsVisible(ctx)) {
            ctx.log("warn", "小图标布局丢失，按返回键尝试恢复");
            ctx.key(111) catch {};
            _ = ctx.sleepMs(1500);
            if (!refreshOk(ctx) or !smallIconsVisible(ctx)) {
                ctx.log("error", "布局恢复失败，停机保留旧库存文件");
                return false;
            }
        }
        const origins = rowOrigins(ctx, alloc, anchor, &card_x, row_pitch) catch |err| {
            ctx.logf("error", "行相位识别失败: {s}", .{@errorName(err)});
            return false;
        } orelse {
            null_streak += 1;
            if (null_streak >= 10) {
                ctx.log("error", "连续 10 次未识别到星级网格相位，停机");
                return false;
            }
            ctx.log("warn", "未识别到星级网格相位，等待画面稳定后重试");
            _ = ctx.sleepMs(800);
            continue;
        };
        null_streak = 0;
        defer alloc.free(origins);
        var hits = stableHits(ctx, db, origins, alloc, anchor) catch |err| {
            ctx.logf("error", "头像识别失败: {s}", .{@errorName(err)});
            return false;
        };
        var it = hits.valueIterator();
        while (it.next()) |hit| {
            if (observed.get(hit.id)) |old| {
                if (hit.score > old.score) observed.put(hit.id, hit.*) catch {};
            } else {
                observed.put(hit.id, hit.*) catch {};
            }
        }
        hits.deinit();
        pages += 1;
        progress.set(progress.ptr, "逐页扫描从者", pages);

        if (pages == 1 and observed.count() == 0) {
            ctx.log("error", "首屏未识别出任何从者，请确认已进入灵基一览从者页");
            return false;
        }

        const bottom = scrollThumbBottom(ctx, alloc) catch null;
        if (bottom != null and bottom.? >= 690) {
            bottom_streak += 1;
        } else {
            bottom_streak = 0;
        }
        const before_sig = pageSignature(ctx, alloc) catch null;
        const s = vision.toNormalized(1204, 560);
        const e = vision.toNormalized(1204, 310);
        ctx.swipe(s.x, s.y, e.x, e.y, 1000) catch {};
        _ = ctx.sleepMs(1200);
        if (!refreshOk(ctx)) return false;
        const after_sig = pageSignature(ctx, alloc) catch null;
        var diff: f64 = 1;
        if (before_sig) |*bs| {
            if (after_sig) |*as| diff = Signature.diffMean(bs, as);
        }
        if (diff <= 0.012) content_streak += 1 else content_streak = 0;
        if (bottom_streak >= 3 and content_streak >= 3) {
            complete = true;
            break;
        }
    }

    if (!complete) {
        ctx.log("warn", "未在页数上限内确认到达列表底部，输出标记为未完成（旧文件仍会被替换）");
    }
    progress.set(progress.ptr, "已停止", pages);
    return writeOutput(ctx, path, &observed, pages, complete);
}

// ---------------------------------------------------------------- 4/5 星从者详情整理
const RosterRecord = struct {
    id: []const u8,
    collection_no: i32,
    name: []const u8,
    class: []const u8,
    rarity: i32,
    matched_template: []const u8,
    match_score: f64,
    level: i64 = 0,
    level_cap: i64 = 0,
    np_level: i64 = 0,
    skills: [3]i64 = .{ 0, 0, 0 },
    /// 持有技能槽读到「开放条件：灵基再临突破第N阶段」（未解放读数 0 合法）。
    skills_locked: [3]bool = .{ false, false, false },
    append_skills: [5]i64 = .{ 0, 0, 0, 0, 0 },
    bond_level: i64 = 0,
};

fn matchDetailTab(ctx: *context.Context) bool {
    return ctx.match("inventory/detail_tab_ability", Rect{ .x = 480, .y = 80, .w = 800, .h = 110 }, th_template).found;
}

fn openDetailPage(ctx: *context.Context, hit: Observed) bool {
    var attempt: usize = 0;
    while (attempt < 2) : (attempt += 1) {
        if (!refreshOk(ctx)) return false;
        if (matchDetailTab(ctx)) return true;
        if (!smallIconsVisible(ctx)) {
            ctx.log("warn", "打开详情前不在小图标灵基一览列表，停机");
            return false;
        }
        const n = vision.toNormalized(hit.cx, hit.cy);
        ctx.logf("debug", "点击从者卡 {s} ({d},{d})", .{ hit.name, hit.cx, hit.cy });
        ctx.tap(n.x, n.y) catch return false;
        var tries: usize = 0;
        while (tries < 20) : (tries += 1) {
            _ = ctx.sleepMs(180);
            if (!refreshOk(ctx)) return false;
            if (matchDetailTab(ctx)) return true;
        }
    }
    return false;
}

fn closeDetailToList(ctx: *context.Context) bool {
    // 详情页左上关闭按钮无模板；Android 返回键实测稳定回到列表且保留滚动位置。
    ctx.key(4) catch return false;
    var tries: usize = 0;
    while (tries < 18) : (tries += 1) {
        _ = ctx.sleepMs(180);
        if (!refreshOk(ctx)) return false;
        if (smallIconsVisible(ctx)) return true;
    }
    return false;
}

fn readDetailLevel(ctx: *context.Context) ?[2]i64 {
    const rois = [_]Rect{
        .{ .x = 760, .y = 215, .w = 330, .h = 78 },
        // 仅数字区域（排除「等级」标签，MaaFgo LEVEL_NUMBERS_ROI 思路）：减少标签干扰导致丢前导 1。
        .{ .x = 800, .y = 215, .w = 290, .h = 78 },
        .{ .x = 830, .y = 215, .w = 260, .h = 78 },
    };
    const alloc = ctx.deps.allocator;
    var attempt: usize = 0;
    while (attempt < 6) : (attempt += 1) {
        if (attempt > 0) {
            _ = ctx.sleepMs(240);
            if (!refreshOk(ctx)) return null;
        }
        for (rois) |roi| {
            const text = ctx.ocrText(roi) catch continue;
            defer alloc.free(text);
            const lines = [_][]const u8{text};
            if (servant_detail.fallbackLevel(alloc, &lines)) |f| {
                if (f[0] <= f[1]) return f;
            }
        }
    }
    return null;
}

fn readDetailBond(ctx: *context.Context) i64 {
    const rois = [_]Rect{
        .{ .x = 745, .y = 440, .w = 280, .h = 80 },
        .{ .x = 745, .y = 495, .w = 280, .h = 75 },
    };
    for (rois) |r| {
        const text = ctx.ocrText(r) catch continue;
        defer ctx.deps.allocator.free(text);
        if (servant_detail.firstFraction(text)) |f| {
            if (f[0] >= 1 and f[0] <= 15 and f[1] >= 10 and f[1] <= 15) return f[0];
        }
    }
    return 0;
}

/// 对当前帧 ROI 做 det+rec 多行 OCR，返回文本行副本（调用方负责 freeLines 释放）。
/// scale>1 时先放大裁剪图再 OCR（小字号/特殊字体兜底辨认）。
fn captureOcrLinesScaled(ctx: *context.Context, alloc: std.mem.Allocator, roi: Rect, scale: u32, filter: ocr_mod.AreaFilter) ?std.ArrayList([]u8) {
    const frame = ctx.frame() orelse return null;
    var crop = ctx.cropImage(frame, roi) catch return null;
    defer crop.deinit(alloc);
    var scaled: ?vision.RgbaImage = null;
    if (scale > 1) {
        scaled = ctx.resizeImage(&crop, crop.width * scale, crop.height * scale) catch null;
    }
    defer if (scaled) |*im| im.deinit(alloc);
    const target: *const vision.RgbaImage = if (scaled) |*im| im else &crop;
    const o = ctx.deps.ocr orelse return null;
    const lines = o.areaFiltered(alloc, target, filter) catch return null;
    defer {
        for (lines) |l| alloc.free(l);
        alloc.free(lines);
    }
    var out: std.ArrayList([]u8) = .empty;
    for (lines) |l| {
        if (l.len == 0) continue;
        const dup = alloc.dupe(u8, l) catch continue;
        out.append(alloc, dup) catch alloc.free(dup);
    }
    return out;
}

fn captureOcrLines(ctx: *context.Context, alloc: std.mem.Allocator, roi: Rect) ?std.ArrayList([]u8) {
    return captureOcrLinesScaled(ctx, alloc, roi, 1, .{});
}

/// 抓一帧并对右侧面板做 det+rec 多行 OCR，返回本帧文本行（调用方负责释放每个字符串与列表）。
/// 详情解析只需要标题/标签/数值短行，跳过宽描述行（w>=360 且 h<=20）以显著减少 rec 推理。
fn capturePanelLines(ctx: *context.Context, alloc: std.mem.Allocator) ?std.ArrayList([]u8) {
    return captureOcrLinesScaled(ctx, alloc, Rect{ .x = 530, .y = 165, .w = 690, .h = 545 }, 1, .{ .skip_wide_short = true });
}

fn freeLines(alloc: std.mem.Allocator, list: *std.ArrayList([]u8)) void {
    for (list.items) |s| alloc.free(s);
    list.deinit(alloc);
}

const PanelSig = [74 * 54]u8;

/// 右侧面板缩略灰度签名（判断滚动是否到顶/到底，避免 OCR 文本噪声导致哈希不稳定）。
fn panelSignature(ctx: *context.Context) ?PanelSig {
    const img = ctx.frame() orelse return null;
    var sig: PanelSig = undefined;
    const W: i32 = 74;
    const H: i32 = 54;
    // 排除右侧滚动条列（x≈1235..1265）：滑块淡入/淡出会造成假 diff。
    const x0: i32 = 530;
    const y0: i32 = 165;
    const w: i32 = 690;
    const h: i32 = 545;
    const iw: i32 = @intCast(img.width);
    const ih: i32 = @intCast(img.height);
    var j: i32 = 0;
    while (j < H) : (j += 1) {
        const sy = @min(@max(y0 + @divTrunc(j * h + @divTrunc(h, 2), H), 0), ih - 1);
        var i: i32 = 0;
        while (i < W) : (i += 1) {
            const sx = @min(@max(x0 + @divTrunc(i * w + @divTrunc(w, 2), W), 0), iw - 1);
            const px = img.pix[(@as(usize, @intCast(sy)) * img.width + @as(usize, @intCast(sx))) * 4 ..][0..3];
            sig[@intCast(@as(usize, @intCast(j)) * 74 + @as(usize, @intCast(i)))] = @intCast((@as(u32, px[0]) + px[1] + px[2]) / 3);
        }
    }
    return sig;
}

fn panelSigDiff(a: *const PanelSig, b: *const PanelSig) f64 {
    var sum: u64 = 0;
    for (a.*, b.*) |x, y| sum += @abs(@as(i32, x) - @as(i32, y));
    return @as(f64, @floatFromInt(sum)) / @as(f64, @floatFromInt(a.len)) / 255.0;
}

/// 滑动后轮询直到右侧面板画面稳定（连续两帧签名一致），替代固定长等待。
fn waitPanelStable(ctx: *context.Context, max_polls: usize) void {
    var last: ?PanelSig = null;
    var i: usize = 0;
    while (i < max_polls and !ctx.isCancelled()) : (i += 1) {
        _ = ctx.sleepMs(80);
        if (!refreshOk(ctx)) return;
        if (panelSignature(ctx)) |sig| {
            if (last) |*prev| {
                if (panelSigDiff(prev, &sig) <= 0.004) return;
            }
            last = sig;
        }
    }
}

fn rosterNowMs(ctx: *context.Context) i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds(), 1_000_000));
}

const panel_roi = Rect{ .x = 530, .y = 165, .w = 690, .h = 545 };

fn scanDetailPage(ctx: *context.Context, hit: Observed, out: *RosterRecord) bool {
    const alloc = ctx.deps.allocator;
    const t_start = rosterNowMs(ctx);
    if (!openDetailPage(ctx, hit)) {
        ctx.logf("error", "未能打开从者详情 {s}（{s}），停机保留现场", .{ hit.name, hit.id });
        return false;
    }
    const t_open = rosterNowMs(ctx);
    _ = ctx.sleepMs(120);
    if (!refreshOk(ctx)) return false;

    var level_opt = readDetailLevel(ctx);
    const bond_level = readDetailBond(ctx);
    const t_meta = rosterNowMs(ctx);

    var all_lines: std.ArrayList([]u8) = .empty;
    defer freeLines(alloc, &all_lines);
    var prev_panel: ?PanelSig = null;
    var same_panel: usize = 0;
    var step: usize = 0;
    var ocr_ms: i64 = 0;
    var swipe_ms: i64 = 0;
    var wait_ms: i64 = 0;
    var np_fallback_tried = false;
    while (step < 24 and !ctx.isCancelled()) : (step += 1) {
        const t_cap0 = rosterNowMs(ctx);
        var cap = capturePanelLines(ctx, alloc) orelse {
            ctx.log("warn", "详情页面板 OCR 失败，停止滚动（已收集文本继续解析）");
            break;
        };
        ocr_ms += rosterNowMs(ctx) - t_cap0;
        const start_len = all_lines.items.len;
        all_lines.appendSlice(alloc, cap.items) catch {
            freeLines(alloc, &cap);
            ctx.log("error", "详情 OCR 行缓存分配失败");
            return false;
        };
        cap.deinit(alloc);

        // 所需字段全部位于宝具等级之前：读到宝具等级即结束滚动，跳过下方大段
        // 宝具演出/指令卡/再临阶段/好友设定等无关文本。
        var ex_now = servant_detail.extractLines(alloc, all_lines.items);
        if (ex_now.np_level > 0) break;

        // 兜底：已滚到宝具区块（能量条/宝具等级标签或其 OCR 误读）但仍未解析出 N/5 时，
        // 对当前帧做一次 2x 放大 OCR 重试（特殊字体/标签误读时更稳），仅在异常时发生。
        var saw_np_marker = false;
        for (all_lines.items[start_len..]) |ln| {
            if (std.mem.indexOf(u8, ln, "能量条") != null or
                std.mem.indexOf(u8, ln, "最大值100") != null or
                std.mem.indexOf(u8, ln, "最大值10") != null or
                std.mem.indexOf(u8, ln, "宝具等级") != null or
                std.mem.indexOf(u8, ln, "玉具寺级") != null)
            {
                saw_np_marker = true;
                break;
            }
        }
        if (saw_np_marker and !np_fallback_tried) {
            np_fallback_tried = true;
            const t_fb0 = rosterNowMs(ctx);
            if (captureOcrLinesScaled(ctx, alloc, panel_roi, 2, .{})) |cap2_val| {
                var cap2 = cap2_val;
                const fb_len = all_lines.items.len;
                all_lines.appendSlice(alloc, cap2.items) catch {};
                cap2.deinit(alloc);
                ex_now = servant_detail.extractLines(alloc, all_lines.items);
                ctx.logf("debug", "roster np fallback {s}: +{d} lines np={d}", .{ out.id, all_lines.items.len - fb_len, ex_now.np_level });
            }
            ocr_ms += rosterNowMs(ctx) - t_fb0;
            if (ex_now.np_level > 0) break;
        }

        if (panelSignature(ctx)) |sig| {
            if (prev_panel) |*ps| {
                const pdiff = panelSigDiff(ps, &sig);
                if (pdiff <= 0.015) {
                    same_panel += 1;
                } else {
                    same_panel = 0;
                }
                if (ctx.recogLogEnabled()) ctx.logf("debug", "roster panel {s} step={d} diff={d:.4} same={d}", .{ out.id, step, pdiff, same_panel });
            }
            prev_panel = sig;
        }
        if (same_panel >= 2) break;
        // 滚动右侧面板（步进 480px < 视口 545px，重叠 65px 仍大于最大文本行高）；终点按住 120ms 消除惯性跳行。
        const s = vision.toNormalized(1000, 620);
        const e = vision.toNormalized(1000, 140);
        const t_sw0 = rosterNowMs(ctx);
        ctx.swipeHold(s.x, s.y, e.x, e.y, 260, 110) catch {};
        const t_w0 = rosterNowMs(ctx);
        // end_hold 已把抬手速度降到 0，滚动立即停住；只需等一帧渲染落定。
        _ = ctx.sleepMs(90);
        wait_ms += rosterNowMs(ctx) - t_w0;
        swipe_ms += rosterNowMs(ctx) - t_sw0;
        if (!refreshOk(ctx)) return false;
    }

    const ex = servant_detail.extractLines(alloc, all_lines.items);
    const det_level = servant_detail.fallbackLevel(alloc, all_lines.items);
    if (det_level) |lv| level_opt = lv;
    if (level_opt) |lv| {
        out.level = servant_detail.normalizeLevel(lv[0], lv[1]);
        out.level_cap = lv[1];
    }
    // 记录每名从者的详情页 OCR 原始行（约 2KB/名），便于核对解析异常。
    {
        var jw = std.Io.Writer.Allocating.init(alloc);
        defer jw.deinit();
        for (all_lines.items) |ln| {
            jw.writer.writeAll(ln) catch {};
            jw.writer.writeAll(" | ") catch {};
        }
        ctx.logf("debug", "roster lines {s} steps={d}: {s}", .{ out.id, step, jw.written() });
    }
    ctx.logf("debug", "roster detail {s} steps={d} lines={d} detLevel={?d}/{?d}", .{
        out.id,                            step,                              all_lines.items.len,
        if (det_level) |v| v[0] else null, if (det_level) |v| v[1] else null,
    });
    out.bond_level = bond_level;
    out.np_level = ex.np_level;
    out.skills = ex.skills;
    out.skills_locked = ex.skills_locked;
    out.append_skills = ex.append_skills;

    const t_before_close = rosterNowMs(ctx);
    if (!closeDetailToList(ctx)) {
        ctx.logf("error", "关闭从者详情返回列表失败（{s}），停机保留现场", .{out.name});
        return false;
    }
    const t_end = rosterNowMs(ctx);
    ctx.logf("debug", "roster perf {s}: total={d}ms open={d}ms meta={d}ms ocr={d}ms swipe={d}ms wait={d}ms close={d}ms steps={d}", .{
        out.id, t_end - t_start, t_open - t_start, t_meta - t_open, ocr_ms, swipe_ms, wait_ms, t_end - t_before_close, step,
    });
    if (out.level == 0) ctx.logf("warn", "详情 OCR 未读出等级：{s}（{s}）", .{ out.name, out.id });
    if (out.np_level == 0) ctx.logf("warn", "详情 OCR 未读出宝具等级：{s}（{s}）", .{ out.name, out.id });
    ctx.logf("debug", "roster {s} {s}: Lv.{d}/{d} 宝具Lv.{d} 技能[{d},{d},{d}] 追加[{d},{d},{d},{d},{d}] 羁绊{d}", .{
        out.name,             out.id,               out.level,            out.level_cap,        out.np_level,
        out.skills[0],        out.skills[1],        out.skills[2],        out.append_skills[0], out.append_skills[1],
        out.append_skills[2], out.append_skills[3], out.append_skills[4], out.bond_level,
    });
    return true;
}

/// 已解放的持有技能槽必须读出等级；未解放（开放条件：灵基再临突破）槽位为 0/null 合法。
fn skillsReadable(o: *const RosterRecord) bool {
    for (0..3) |i| {
        if (o.skills[i] <= 0 and !o.skills_locked[i]) return false;
    }
    return true;
}

fn writeLockedArray(w: *std.Io.Writer, vals: [3]bool) !void {
    try w.writeAll("[");
    for (vals, 0..) |b, i| {
        if (i > 0) try w.writeAll(",");
        try w.writeAll(if (b) "true" else "false");
    }
    try w.writeAll("]");
}

fn writeLevelArray(w: *std.Io.Writer, vals: []const i64) !void {
    try w.writeAll("[");
    for (vals, 0..) |v, i| {
        if (i > 0) try w.writeAll(",");
        if (v > 0) try w.print("{d}", .{v}) else try w.writeAll("null");
    }
    try w.writeAll("]");
}

fn writeRosterFile(ctx: *context.Context, path: []const u8, records: *const std.StringHashMap(RosterRecord), pages: i64, complete: bool, early_stop: bool, kind: []const u8, log_final: bool) bool {
    const alloc = ctx.deps.allocator;
    const io = ctx.deps.io;
    var entries: std.ArrayList(RosterRecord) = .empty;
    defer entries.deinit(alloc);
    var it = records.valueIterator();
    while (it.next()) |v| entries.append(alloc, v.*) catch return false;
    std.mem.sort(RosterRecord, entries.items, {}, struct {
        fn lt(_: void, a: RosterRecord, b: RosterRecord) bool {
            if (a.collection_no != b.collection_no) return a.collection_no < b.collection_no;
            return std.mem.lessThan(u8, a.id, b.id);
        }
    }.lt);
    var c5: usize = 0;
    var c4: usize = 0;
    var c_np: usize = 0;
    var c_lv: usize = 0;
    var c_sk: usize = 0;
    for (entries.items) |o| {
        if (o.rarity == 5) c5 += 1 else if (o.rarity == 4) c4 += 1;
        if (o.np_level > 0) c_np += 1;
        if (o.level > 0) c_lv += 1;
        if (skillsReadable(&o)) c_sk += 1;
    }

    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    w.writeAll("{\n  \"schema_version\": 1,\n  \"kind\": \"") catch return false;
    api.writeJsonStringContent(w, kind) catch return false;
    w.writeAll("\",\n  \"source\": \"scan\",\n") catch return false;
    const secs = std.Io.Timestamp.now(io, .real).toSeconds();
    w.print("  \"generated_at_epoch\": {d},\n  \"scan_complete\": {s},\n  \"early_stop_on_materials\": {s},\n  \"pages\": {d},\n", .{
        secs,
        if (complete) "true" else "false",
        if (early_stop) "true" else "false",
        pages,
    }) catch return false;
    w.print("  \"count\": {d},\n  \"by_rarity\": {{\"5\": {d}, \"4\": {d}}},\n  \"with_level\": {d},\n  \"with_np_level\": {d},\n  \"with_skills\": {d},\n  \"notes\": \"skills/append_skills 中 null 表示未解放或未读出；skills_locked 标记持有技能槽未解放（开放条件：灵基再临突破）\",\n  \"servants\": [", .{
        entries.items.len, c5, c4, c_lv, c_np, c_sk,
    }) catch return false;
    for (entries.items, 0..) |o, i| {
        if (i > 0) w.writeAll(",") catch return false;
        w.writeAll("\n    {\"id\":\"") catch return false;
        api.writeJsonStringContent(w, o.id) catch return false;
        w.print("\",\"collection_no\":{d},\"name\":\"", .{o.collection_no}) catch return false;
        api.writeJsonStringContent(w, o.name) catch return false;
        w.writeAll("\",\"class\":\"") catch return false;
        api.writeJsonStringContent(w, o.class) catch return false;
        w.print("\",\"rarity\":{d},\"level\":{d},\"level_cap\":{d},\"np_level\":{d},\"skills\":", .{ o.rarity, o.level, o.level_cap, o.np_level }) catch return false;
        writeLevelArray(w, &o.skills) catch return false;
        w.writeAll(",\"append_skills\":") catch return false;
        writeLevelArray(w, &o.append_skills) catch return false;
        w.print(",\"bond_level\":{d},\"matched_template\":\"", .{o.bond_level}) catch return false;
        api.writeJsonStringContent(w, o.matched_template) catch return false;
        w.print("\",\"match_score\":{d:.4},\"skills_locked\":", .{o.match_score}) catch return false;
        writeLockedArray(w, o.skills_locked) catch return false;
        w.writeAll("}") catch return false;
    }
    w.writeAll("\n  ]\n}\n") catch return false;
    const bytes = aw.toOwnedSlice() catch return false;
    defer alloc.free(bytes);

    const tmp = std.fmt.allocPrint(alloc, "{s}.tmp", .{path}) catch return false;
    defer alloc.free(tmp);
    if (std.mem.lastIndexOfAny(u8, path, "/\\")) |slash| {
        const dir = path[0..slash];
        std.Io.Dir.cwd().createDirPath(io, dir) catch {};
    }
    var f = std.Io.Dir.cwd().createFile(io, tmp, .{}) catch |err| {
        ctx.logf("error", "从者详情文件写入失败 {s}: {s}", .{ path, @errorName(err) });
        return false;
    };
    f.writeStreamingAll(io, bytes) catch |err| {
        f.close(io);
        ctx.logf("error", "从者详情文件写入失败 {s}: {s}", .{ path, @errorName(err) });
        return false;
    };
    f.close(io);
    const cwd = std.Io.Dir.cwd();
    cwd.rename(tmp, cwd, path, io) catch |err| {
        ctx.logf("error", "从者详情文件替换失败 {s}: {s}", .{ path, @errorName(err) });
        return false;
    };
    if (log_final) {
        ctx.logf("info", "从者详情已保存: {s}（{d} 名 4/5 星，Lv 读出 {d}，宝具等级读出 {d}，技能完整 {d}，{d} 页）", .{ path, entries.items.len, c_lv, c_np, c_sk, pages });
        if (c_lv < entries.items.len or c_np < entries.items.len or c_sk < entries.items.len) {
            ctx.logf("warn", "存在字段不完整记录：Lv缺 {d}，宝具缺 {d}，技能缺 {d}（检查台账 {s}.checkpoint 已清理前请重扫）", .{
                entries.items.len - c_lv, entries.items.len - c_np, entries.items.len - c_sk, path,
            });
        }
    }
    return true;
}

fn checkpointPathAlloc(alloc: std.mem.Allocator, path: []const u8) ![]u8 {
    return std.fmt.allocPrint(alloc, "{s}.checkpoint.json", .{path});
}

fn writeRosterCheckpoint(ctx: *context.Context, path: []const u8, records: *const std.StringHashMap(RosterRecord), pages: i64) bool {
    const alloc = ctx.deps.allocator;
    const ck = checkpointPathAlloc(alloc, path) catch return false;
    defer alloc.free(ck);
    return writeRosterFile(ctx, ck, records, pages, false, false, "servant_details_checkpoint", false);
}

fn writeRosterOutput(ctx: *context.Context, path: []const u8, records: *const std.StringHashMap(RosterRecord), pages: i64, complete: bool, early_stop: bool) bool {
    return writeRosterFile(ctx, path, records, pages, complete, early_stop, "servant_details", true);
}

fn jsonObjStr(o: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = o.get(key) orelse return null;
    return switch (v) {
        .string => |s| s,
        else => null,
    };
}

fn jsonObjInt(o: std.json.ObjectMap, key: []const u8) ?i64 {
    const v = o.get(key) orelse return null;
    return switch (v) {
        .integer => |i| i,
        .float => |f| @intFromFloat(f),
        else => null,
    };
}

fn jsonObjFloat(o: std.json.ObjectMap, key: []const u8) ?f64 {
    const v = o.get(key) orelse return null;
    return switch (v) {
        .float => |f| f,
        .integer => |i| @floatFromInt(i),
        else => null,
    };
}

fn jsonValI64(v: std.json.Value) i64 {
    return switch (v) {
        .integer => |i| i,
        .float => |f| @intFromFloat(f),
        else => 0,
    };
}

/// 读取断点检查点并恢复已完成从者（kind 不符/文件不存在/损坏时返回 0，忽略检查点）。
fn loadRosterCheckpoint(ctx: *context.Context, str_alloc: std.mem.Allocator, path: []const u8, records: *std.StringHashMap(RosterRecord)) usize {
    const alloc = ctx.deps.allocator;
    const io = ctx.deps.io;
    const ck = checkpointPathAlloc(alloc, path) catch return 0;
    defer alloc.free(ck);
    const raw = std.Io.Dir.cwd().readFileAlloc(io, ck, alloc, .limited(8 << 20)) catch return 0;
    defer alloc.free(raw);
    var parsed = std.json.parseFromSlice(std.json.Value, alloc, raw, .{}) catch return 0;
    defer parsed.deinit();
    const root = switch (parsed.value) {
        .object => |o| o,
        else => return 0,
    };
    const kind = jsonObjStr(root, "kind") orelse return 0;
    if (!std.mem.eql(u8, kind, "servant_details_checkpoint")) return 0;
    const arr_v = root.get("servants") orelse return 0;
    const arr = switch (arr_v) {
        .array => |a| a,
        else => return 0,
    };
    var loaded: usize = 0;
    for (arr.items) |item| {
        const obj = switch (item) {
            .object => |o| o,
            else => continue,
        };
        const id_s = jsonObjStr(obj, "id") orelse continue;
        const name_s = jsonObjStr(obj, "name") orelse continue;
        const class_s = jsonObjStr(obj, "class") orelse continue;
        const tmpl_s = jsonObjStr(obj, "matched_template") orelse continue;
        const collection_no = jsonObjInt(obj, "collection_no") orelse continue;
        const rarity = jsonObjInt(obj, "rarity") orelse continue;
        const level = jsonObjInt(obj, "level") orelse continue;
        const level_cap = jsonObjInt(obj, "level_cap") orelse continue;
        const np_level = jsonObjInt(obj, "np_level") orelse continue;
        const bond_level = jsonObjInt(obj, "bond_level") orelse continue;
        const match_score = jsonObjFloat(obj, "match_score") orelse 0;
        var skills = [3]i64{ 0, 0, 0 };
        if (obj.get("skills")) |sv| switch (sv) {
            .array => |a| {
                for (a.items, 0..) |x, i| {
                    if (i >= skills.len) break;
                    skills[i] = jsonValI64(x);
                }
            },
            else => continue,
        } else continue;
        var app = [5]i64{ 0, 0, 0, 0, 0 };
        if (obj.get("append_skills")) |av| switch (av) {
            .array => |a| {
                for (a.items, 0..) |x, i| {
                    if (i >= app.len) break;
                    app[i] = jsonValI64(x);
                }
            },
            else => continue,
        } else continue;
        var locked = [3]bool{ false, false, false };
        if (obj.get("skills_locked")) |lv| switch (lv) {
            .array => |a| {
                for (a.items, 0..) |x, i| {
                    if (i >= locked.len) break;
                    locked[i] = switch (x) {
                        .bool => |b| b,
                        else => false,
                    };
                }
            },
            else => {},
        };

        const id = str_alloc.dupe(u8, id_s) catch continue;
        const name = str_alloc.dupe(u8, name_s) catch continue;
        const class_name = str_alloc.dupe(u8, class_s) catch continue;
        const tmpl = str_alloc.dupe(u8, tmpl_s) catch continue;
        const rec = RosterRecord{
            .id = id,
            .collection_no = @intCast(collection_no),
            .name = name,
            .class = class_name,
            .rarity = @intCast(rarity),
            .matched_template = tmpl,
            .match_score = match_score,
            .level = level,
            .level_cap = level_cap,
            .np_level = np_level,
            .skills = skills,
            .skills_locked = locked,
            .append_skills = app,
            .bond_level = bond_level,
        };
        records.put(rec.id, rec) catch continue;
        loaded += 1;
    }
    return loaded;
}

fn rosterRecordValid(rec: *const RosterRecord) bool {
    return rec.level > 0 and rec.np_level > 0 and skillsReadable(rec);
}

/// 用单卡头像特征识别核对详情返回后的锚点卡片：id 一致且中心偏移 <=5px 视为列表位置未变。
fn verifyAnchor(ctx: *context.Context, db: *const Db, anchor_obs: Observed) bool {
    if (!refreshOk(ctx)) return false;
    const frame = ctx.frame() orelse return false;
    const half: i32 = @divTrunc(card_w, 2);
    const x = anchor_obs.cx - half;
    const oy = anchor_obs.cy - half;
    for (feature_regions) |reg| {
        if (finerHit(ctx, db, frame, oy, x, reg)) |hit| {
            if (std.mem.eql(u8, hit.id, anchor_obs.id) and
                @abs(hit.cx - anchor_obs.cx) <= 5 and @abs(hit.cy - anchor_obs.cy) <= 5) return true;
        }
    }
    return false;
}

fn collectRosterTargets(alloc: std.mem.Allocator, hits: *const std.StringHashMap(Observed), records: *const std.StringHashMap(RosterRecord), targets: *std.ArrayList(Observed)) void {
    targets.clearRetainingCapacity();
    var it = hits.valueIterator();
    while (it.next()) |h| {
        if (h.rarity != 4 and h.rarity != 5) continue;
        if (records.contains(h.id)) continue;
        targets.append(alloc, h.*) catch {};
    }
    std.mem.sort(Observed, targets.items, {}, struct {
        fn lessThan(_: void, a: Observed, b: Observed) bool {
            if (a.cy != b.cy) return a.cy < b.cy;
            return a.cx < b.cx;
        }
    }.lessThan);
}

/// 详情返回后发现锚点对不上（滚动位置/卡片身份变化）时重新识别当前视口。
fn refreshRosterTargets(ctx: *context.Context, db: *const Db, anchor: *const Anchor, records: *const std.StringHashMap(RosterRecord), targets: *std.ArrayList(Observed)) bool {
    const alloc = ctx.deps.allocator;
    var tries: usize = 0;
    while (tries < 3) : (tries += 1) {
        if (!refreshOk(ctx)) return false;
        const origins_opt = rowOrigins(ctx, alloc, anchor, &card_x, row_pitch) catch null;
        if (origins_opt) |origins| {
            defer alloc.free(origins);
            var hits = stableHits(ctx, db, origins, alloc, anchor) catch return false;
            defer hits.deinit();
            collectRosterTargets(alloc, &hits, records, targets);
            return true;
        }
        _ = ctx.sleepMs(400);
    }
    return false;
}

/// 处理当前视口的所有待读 4/5★目标：按 (cy,cx) 行优先顺序直接使用缓存坐标点击；
/// 每次详情返回后用锚点卡片特征核对位置，若变化则重新识别当前视口并续扫。
fn scanVisibleRosterTargets(ctx: *context.Context, db: *const Db, anchor: *const Anchor, page_hits: *const std.StringHashMap(Observed), records: *std.StringHashMap(RosterRecord), progress: task_farm.Progress, pages: i64, path: []const u8) bool {
    const alloc = ctx.deps.allocator;
    var targets: std.ArrayList(Observed) = .empty;
    defer targets.deinit(alloc);
    collectRosterTargets(alloc, page_hits, records, &targets);

    var verify_next: ?Observed = null;
    while (!ctx.isCancelled()) {
        if (verify_next) |a| {
            if (!verifyAnchor(ctx, db, a)) {
                ctx.logf("warn", "详情返回后列表位置/身份变化（锚点 {s}），重新识别当前视口", .{a.name});
                if (!refreshRosterTargets(ctx, db, anchor, records, &targets)) return false;
                verify_next = null;
                if (targets.items.len == 0) break;
                continue;
            }
            verify_next = null;
            if (targets.items.len == 0) break;
        }
        if (targets.items.len == 0) break;

        const t = targets.items[0];
        if (ctx.isCancelled()) return false;
        var rec = RosterRecord{
            .id = t.id,
            .collection_no = t.collection_no,
            .name = t.name,
            .class = t.class,
            .rarity = t.rarity,
            .matched_template = t.template,
            .match_score = t.score,
        };
        if (!scanDetailPage(ctx, t, &rec)) return false;
        if (!rosterRecordValid(&rec)) {
            ctx.logf("warn", "详情字段不完整（{s} Lv{d} NP{d} 技能[{d},{d},{d}]），重开详情补扫一次", .{
                rec.name, rec.level, rec.np_level, rec.skills[0], rec.skills[1], rec.skills[2],
            });
            var rec2 = RosterRecord{
                .id = t.id,
                .collection_no = t.collection_no,
                .name = t.name,
                .class = t.class,
                .rarity = t.rarity,
                .matched_template = t.template,
                .match_score = t.score,
            };
            if (!scanDetailPage(ctx, t, &rec2)) return false;
            rec = rec2;
            if (!rosterRecordValid(&rec)) ctx.logf("warn", "重扫后仍不完整：{s}（{s}）", .{ rec.name, rec.id });
        }
        records.put(rec.id, rec) catch return false;
        _ = targets.orderedRemove(0);
        progress.set(progress.ptr, "读取从者详情", @intCast(records.count()));
        if (!writeRosterCheckpoint(ctx, path, records, pages)) ctx.log("warn", "检查点保存失败（继续读取）");
        verify_next = if (targets.items.len > 0) targets.items[0] else t;
    }
    return true;
}

fn scanRosterServants(ctx: *context.Context, db: *const Db, anchor: *const Anchor, opts: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    const alloc = ctx.deps.allocator;
    const path = resolveOutputPath(alloc, ctx.deps.io, opts.output, "servant_details.json") catch return false;
    defer alloc.free(path);
    const max_pages: i64 = @max(1, opts.inventory_max_pages);

    // 列表是否「等级顺序 / 降序」：真实从者（等级上限>=30）排在 1/1 强化素材之前，
    // 连续两页零命中即可收口；否则退回逐页扫到底。
    const sort_ok = blk: {
        const t1 = ctx.ocrText(Rect{ .x = 1045, .y = 110, .w = 170, .h = 42 }) catch break :blk false;
        defer alloc.free(t1);
        const t2 = ctx.ocrText(Rect{ .x = 1195, .y = 82, .w = 80, .h = 42 }) catch break :blk false;
        defer alloc.free(t2);
        break :blk std.mem.indexOf(u8, t1, "等级顺序") != null and std.mem.indexOf(u8, t2, "降序") != null;
    };
    if (!sort_ok) ctx.log("warn", "列表排序未识别为「等级顺序/降序」，将扫描到列表底部（较慢）");

    var records: std.StringHashMap(RosterRecord) = .init(alloc);
    defer records.deinit();
    var cp_arena = std.heap.ArenaAllocator.init(alloc);
    defer cp_arena.deinit();
    const resumed = loadRosterCheckpoint(ctx, cp_arena.allocator(), path, &records);
    if (resumed > 0) ctx.logf("info", "从检查点恢复 {d} 名已完成从者", .{resumed});

    var pages: i64 = 0;
    var total_hits: usize = 0;
    var zero_streak: usize = 0;
    var scroll_streak: usize = 0;
    var null_streak: usize = 0;
    var complete = false;
    var early_stop = false;

    ctx.logf("info", "开始整理 4/5 星从者详情：输出 {s}，最多 {d} 页", .{ path, max_pages });
    while (pages < max_pages and !ctx.isCancelled()) {
        if (!refreshOk(ctx)) return false;
        if (!smallIconsVisible(ctx)) {
            ctx.log("error", "整理从者详情：当前不在小图标灵基一览列表，停机保留现场");
            return false;
        }
        const origins = rowOrigins(ctx, alloc, anchor, &card_x, row_pitch) catch |err| {
            ctx.logf("error", "行相位识别失败: {s}", .{@errorName(err)});
            return false;
        } orelse {
            null_streak += 1;
            if (null_streak >= 10) {
                ctx.log("error", "连续 10 次未识别到星级网格相位，停机");
                return false;
            }
            ctx.log("warn", "未识别到星级网格相位，等待画面稳定后重试");
            _ = ctx.sleepMs(800);
            continue;
        };
        null_streak = 0;
        defer alloc.free(origins);
        var hits = stableHits(ctx, db, origins, alloc, anchor) catch |err| {
            ctx.logf("error", "头像识别失败: {s}", .{@errorName(err)});
            return false;
        };
        defer hits.deinit();
        pages += 1;

        if (hits.count() == 0) {
            zero_streak += 1;
            if (pages == 1) {
                ctx.log("error", "列表首屏未识别到任何从者（筛选未复位或布局异常），停机保留现场");
                return false;
            }
            if (sort_ok and total_hits > 0 and zero_streak >= 2) {
                complete = true;
                early_stop = true;
                break;
            }
        } else {
            zero_streak = 0;
            total_hits += hits.count();
            if (!scanVisibleRosterTargets(ctx, db, anchor, &hits, &records, progress, pages, path)) return false;
            if (!refreshOk(ctx)) return false;
        }

        // 到底判定：直接比较滑动前后的画面签名。列表到底后滑动画面不再变化，
        // 连续两次无变化即收口（旧实现用滚动条底部>=705，实测到底时滑块底仅≈690，
        // 且底行仍有旧卡片命中导致永不收口）。
        const before_sig = pageSignature(ctx, alloc) catch null;
        const s = vision.toNormalized(1204, 560);
        const e = vision.toNormalized(1204, 310);
        ctx.swipe(s.x, s.y, e.x, e.y, 1000) catch {};
        _ = ctx.sleepMs(1200);
        // 必须 refresh 拉取滑动后的新帧；ctx.frame() 是缓存帧，不刷新会拿到滑动前画面。
        _ = refreshOk(ctx);
        if (before_sig) |bs| {
            if (pageSignature(ctx, alloc) catch null) |as| {
                if (Signature.diffMean(&bs, &as) <= 0.012) {
                    scroll_streak += 1;
                } else {
                    scroll_streak = 0;
                }
            } else {
                scroll_streak = 0;
            }
        } else {
            scroll_streak = 0;
        }
        if (scroll_streak >= 2) {
            complete = true;
            break;
        }
    }

    progress.set(progress.ptr, "写入从者详情", @intCast(records.count()));
    if (!complete) ctx.log("warn", "未在页数上限内确认列表结束，输出标记为未完成");
    if (records.count() == 0) {
        ctx.log("error", "未识别到任何 4/5 星从者，停机保留现场");
        return false;
    }
    const ok = writeRosterOutput(ctx, path, &records, pages, complete, early_stop);
    if (ok) {
        if (checkpointPathAlloc(alloc, path)) |ck| {
            defer alloc.free(ck);
            std.Io.Dir.cwd().deleteFile(ctx.deps.io, ck) catch {};
        } else |_| {}
    }
    return ok;
}

// 旧 inventory-scan / roster-scan 任务入口（run / runRoster）已迁至 TS flow:bag_scan。
// 本文件仅保留只读识别查询：verifyCellQuery / pageScanQuery / stockSidebarReadQuery。

// ---------------------------------------------------------------- flow 只读页面扫描（fgo.collection-page-scan）
// 供 TS bag_scan 流程逐页取景：对当前帧已经检测到的 8 列网格逐格反查并返回全部实例
// （含同 id 重复副本，TS 侧负责跨帧计数）。本能力只读不点击；特征库在任务内按需懒加载，
// 任务结束后由 runtime.onTaskFinished 调用 releasePageScanCaches() 整段归还操作系统，避免空闲常驻 ~100MB。
var page_scan_lock: std.atomic.Value(u8) = .init(0);
var page_scan_db: ?Db = null;
var page_scan_equip_db: ?EquipDb = null;
var page_scan_equip_cache: ?EquipFullCache = null;
var page_scan_anchor: ?Anchor = null;
var page_scan_anchor_alloc: ?std.mem.Allocator = null;

fn lockPageScan() void {
    while (page_scan_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        std.atomic.spinLoopHint();
    }
}

fn unlockPageScan() void {
    page_scan_lock.store(0, .release);
}

/// 任务结束/空闲时释放盘点特征库（Db/EquipDb 使用独立 page_allocator arena，立即归还 OS）。
pub fn releasePageScanCaches() void {
    lockPageScan();
    defer unlockPageScan();
    if (page_scan_db) |*db| {
        db.deinit();
        page_scan_db = null;
    }
    if (page_scan_equip_db) |*edb| {
        edb.deinit();
        page_scan_equip_db = null;
    }
    if (page_scan_equip_cache) |*ec| {
        ec.deinit();
        page_scan_equip_cache = null;
    }
    if (page_scan_anchor) |*anc| {
        if (page_scan_anchor_alloc) |a| anc.deinit(a);
        page_scan_anchor = null;
        page_scan_anchor_alloc = null;
    }
}

fn ensurePageScanCaches(ctx: *context.Context, need_servants: bool, need_equips: bool) bool {
    lockPageScan();
    defer unlockPageScan();
    const alloc = ctx.deps.allocator;
    // 按 kind 懒加载特征库，避免只扫从者时白建 1248 模板的礼装库。
    if (need_servants) {
        ctx_catalog = tables.getServantList();
        if (page_scan_db == null) {
            if (ctx_catalog.len == 0) {
                ctx.log("error", "页面扫描: 从者图鉴表加载失败，停机");
                return false;
            }
            page_scan_db = initDb(ctx, ctx_catalog) catch |err| {
                ctx.logf("error", "页面扫描: 头像特征库构建失败: {s}", .{@errorName(err)});
                return false;
            };
        }
    }
    if (need_equips) {
        equip_catalog = tables.getEquipList();
        if (page_scan_equip_db == null) {
            if (equip_catalog.len == 0) {
                ctx.log("error", "页面扫描: 礼装图鉴表加载失败，停机");
                return false;
            }
            page_scan_equip_db = initEquipDb(ctx, equip_catalog) catch |err| {
                ctx.logf("error", "页面扫描: 礼装特征库构建失败: {s}", .{@errorName(err)});
                return false;
            };
            page_scan_equip_cache = EquipFullCache.init(alloc);
        }
    }
    if (page_scan_anchor == null) {
        page_scan_anchor = loadAnchor(ctx) catch |err| {
            ctx.logf("error", "页面扫描: 星级锚点加载失败: {s}", .{@errorName(err)});
            return false;
        };
        page_scan_anchor_alloc = alloc;
    }
    return true;
}

/// 单格锚点核对（只读）：详情返回后仅验证 1 格而非重扫整页 32 格 + 星级相位。
/// 输出 JSON {found:true, kind:"servants", mode:"verify", matched, id?, score?, cx?, cy?}
pub fn verifyCellQuery(ctx: *context.Context, target_id: []const u8, cx: i32, cy: i32, reuse_frame: bool, out: *std.ArrayList(u8)) bool {
    const alloc = ctx.deps.allocator;
    if (!ensurePageScanCaches(ctx, true, false)) return false;
    if (!reuse_frame and !refreshOk(ctx)) return false;
    const frame = ctx.frame() orelse return false;
    const half: i32 = @divTrunc(card_w, 2);
    const x = cx - half;
    const oy = cy - half;
    var matched_obs: ?Observed = null;
    var cell_scratch = ServantCellScratch.init();
    defer cell_scratch.deinit();
    for (feature_regions) |reg| {
        if (finerHit(ctx, &page_scan_db.?, &cell_scratch, frame, oy, x, reg)) |hit| {
            if (std.mem.eql(u8, hit.id, target_id) and @abs(hit.cx - cx) <= 6 and @abs(hit.cy - cy) <= 6) {
                matched_obs = hit;
                break;
            }
        }
    }
    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    if (matched_obs) |o| {
        w.writeAll("{\"found\":true,\"kind\":\"servants\",\"mode\":\"verify\",\"matched\":true,\"id\":\"") catch return false;
        api.writeJsonStringContent(w, o.id) catch return false;
        w.print("\",\"score\":{d:.4},\"cx\":{d},\"cy\":{d}}}", .{ o.score, o.cx, o.cy }) catch return false;
    } else {
        w.writeAll("{\"found\":true,\"kind\":\"servants\",\"mode\":\"verify\",\"matched\":false}") catch return false;
    }
    out.appendSlice(alloc, aw.written()) catch return false;
    return true;
}

fn gridRankBetter(a: RowCandidate, b: RowCandidate) bool {
    if (a.support != b.support) return a.support > b.support;
    const a_mean = a.score_sum / @as(f64, @floatFromInt(@max(a.rows, 1)));
    const b_mean = b.score_sum / @as(f64, @floatFromInt(@max(b.rows, 1)));
    if (a_mean != b_mean) return a_mean > b_mean;
    return a.rows > b.rows;
}

// ---------------------------------------------------------------- 列表卡片角标数值读取（等级/牵绊/宝具）
// 灵基一览按 等级顺序 / 牵绊等级顺序 / 宝具等级顺序 排序时，卡片左上角直接显示对应数值：
//   等级 120/120、牵绊等级 12/12、宝具等级 5/5。
// 几何实测（1280x720，2026-12-20）：卡片宽 123，行原点=卡片顶；数字基线固定 y=card_top+12..22，
// 数字整体右对齐到 card_x+114；白色字芯 + 黑色描边（前缀「等级/牵绊等级/宝具等级」为金色，
// 白字隔离会自然排除）。这里对命中格做白字连通域隔离 → 合成白底黑字画布 → 单次批量 rec-only OCR，
// 每页只调用一次 textBatch（同宽 68x18 每 4 格一组），不再逐格 OCR。
const LabelMode = enum { none, level, bond, np };

fn parseLabelMode(s: []const u8) ?LabelMode {
    if (s.len == 0) return .none;
    if (std.mem.eql(u8, s, "level")) return .level;
    if (std.mem.eql(u8, s, "bond")) return .bond;
    if (std.mem.eql(u8, s, "np")) return .np;
    return null;
}

const label_roi_x: i32 = 49;
const label_roi_y: i32 = 8;
const label_roi_w: i32 = 67; // rel x 49..115（数字右对齐到 114，排除卡片右边框白像素）
const label_roi_h: i32 = 18; // rel y 8..25（字芯实测 y=10..22；上下各留 1px 边界余量）
const label_roi_wu: usize = 67;
const label_roi_hu: usize = 18;
const label_canvas_w: usize = 68;
const label_canvas_h: usize = 18;

const CardLabelResult = struct {
    ok: bool = false,
    num: i32 = 0,
    den: i32 = 0,
    glyphs: u8 = 0,
    slash_pos: u8 = 0,
    reject_code: u8 = 0,
    raw_comps: u8 = 0,
    comp_desc: [7]u32 = @splat(0),
    raw: []const u8 = "",
};

fn freeCardLabelResults(alloc: std.mem.Allocator, results: []CardLabelResult) void {
    for (results) |r| if (r.raw.len > 0) alloc.free(r.raw);
    alloc.free(results);
}

/// 从 OCR 文本中只提取数字（忽略斜杠/噪声；斜杠位置由字形组件几何确定）。
/// OCR 常见误读：0 被读作 U/O（如 1/20 → 「1/2U」），全角数字/字母统一归一。
fn extractLabelDigits(text: []const u8, buf: []u8) ?usize {
    var n: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        const ch = text[i];
        if (ch >= '0' and ch <= '9') {
            if (n >= buf.len) return null;
            buf[n] = ch;
            n += 1;
            i += 1;
            continue;
        }
        if (ch == 'U' or ch == 'u' or ch == 'O' or ch == 'o') {
            if (n >= buf.len) return null;
            buf[n] = '0';
            n += 1;
            i += 1;
            continue;
        }
        // 全角数字 ０..９（U+FF10..FF19）与全角 Ｕ/Ｏ/ｏ
        if (ch == 0xEF and i + 2 < text.len) {
            const b1 = text[i + 1];
            const b2 = text[i + 2];
            if (b1 == 0xBC and b2 >= 0x90 and b2 <= 0x99) {
                if (n >= buf.len) return null;
                buf[n] = '0' + (b2 - 0x90);
                n += 1;
                i += 3;
                continue;
            }
            if ((b1 == 0xBC and (b2 == 0xB5 or b2 == 0xAF)) or (b1 == 0xBD and b2 == 0x8F)) {
                if (n >= buf.len) return null;
                buf[n] = '0';
                n += 1;
                i += 3;
                continue;
            }
        }
        i += 1;
    }
    return n;
}

fn parseLabelFraction(text: []const u8, mode: LabelMode, expected_glyphs: usize, slash_pos: usize) ?struct { num: i32, den: i32 } {
    if (mode == .none or expected_glyphs < 3 or expected_glyphs > 7) return null;
    if (slash_pos == 0 or slash_pos + 1 >= expected_glyphs) return null;
    var dbuf: [16]u8 = undefined;
    const dn = extractLabelDigits(text, &dbuf) orelse return null;
    // 数字个数必须与合成图保留的数字组件数一致，防止缺失/多读数字被当成有效分数。
    if (dn != expected_glyphs - 1) return null;
    if (slash_pos > 3 or dn - slash_pos > 3) return null;
    var num: i32 = 0;
    for (dbuf[0..slash_pos]) |c| num = num * 10 + (c - '0');
    var den: i32 = 0;
    for (dbuf[slash_pos..dn]) |c| den = den * 10 + (c - '0');
    switch (mode) {
        // 等级上限 >=20（1★ 初始 20 起），且为 5 的倍数（20/25/30/40/50/65…100）或圣杯 +2 后的偶数（22..120，含 102/108）；
        // 挡住丢尾位误读（1/40 → 1/4、1/120 → 1/12 等）。
        .level => {
            if (num < 1 or num > 120 or den < 20 or den > 120 or num > den) return null;
            if (@mod(den, 5) != 0 and @mod(den, 2) != 0) return null;
        },
        .bond => if (num < 0 or num > 15 or den < 10 or den > 15 or num > den) return null,
        .np => if (num < 1 or num > 5 or den != 5) return null,
        .none => return null,
    }
    return .{ .num = num, .den = den };
}

fn readCardLabels(
    ctx: *context.Context,
    alloc: std.mem.Allocator,
    frame: *const vision.RgbaImage,
    hits: []const ServantPageHit,
    mode: LabelMode,
) ![]CardLabelResult {
    const n = hits.len;
    const results = try alloc.alloc(CardLabelResult, n);
    @memset(results, .{});
    errdefer alloc.free(results);
    if (n == 0 or mode == .none) return results;
    const o = ctx.deps.ocr orelse {
        ctx.log("warn", "fgo.collection-page-scan: OCR 不可用，卡片角标数值读取失败（fail-closed）");
        return results;
    };
    const comp_w = label_canvas_w;
    const comp_h = label_canvas_h * n;
    const pix = try alloc.alloc(u8, comp_w * comp_h * 4);
    defer alloc.free(pix);
    @memset(pix, 255);
    // 去斜杠紧凑数字重排图：首次 OCR 解析失败时仅对失败项二次识别（斜杠位置已由几何确定）。
    const pix_digits = try alloc.alloc(u8, comp_w * comp_h * 4);
    defer alloc.free(pix_digits);
    @memset(pix_digits, 255);
    const rois = try alloc.alloc(vision.Rect, n);
    defer alloc.free(rois);
    for (rois, 0..) |*r, i| {
        r.* = .{ .x = 0, .y = @intCast(i * label_canvas_h), .w = @intCast(label_canvas_w), .h = @intCast(label_canvas_h) };
    }
    const iw: i32 = @intCast(frame.width);
    const ih: i32 = @intCast(frame.height);
    var mask: [label_roi_wu * label_roi_hu]bool = undefined;
    var pix_mn: [label_roi_wu * label_roi_hu]u8 = undefined;
    var visited: [label_roi_wu * label_roi_hu]bool = undefined;
    var queue: [label_roi_wu * label_roi_hu]usize = undefined;
    var comp_pts: [label_roi_wu * label_roi_hu]usize = undefined;
    var kept_pts: [label_roi_wu * label_roi_hu]usize = undefined;
    const KeptComp = struct { minx: usize, maxx: usize, miny: usize, maxy: usize, start: usize, len: usize };
    var comps: [24]KeptComp = undefined;
    var order: [24]usize = undefined;
    for (hits, 0..) |hit, hi| {
        const card_left = hit.obs.cx - @divTrunc(card_w, 2);
        const card_top = hit.obs.cy - @divTrunc(card_w, 2);
        const x0 = card_left + label_roi_x;
        const y0 = card_top + label_roi_y;
        if (x0 < 0 or y0 < 0 or x0 + label_roi_w > iw or y0 + label_roi_h > ih) {
            results[hi].reject_code = 1;
            continue;
        }
        for (0..label_roi_hu) |ry| {
            const fy: usize = @intCast(y0 + @as(i32, @intCast(ry)));
            for (0..label_roi_wu) |rx| {
                const fx: usize = @intCast(x0 + @as(i32, @intCast(rx)));
                const p = frame.pix[(fy * frame.width + fx) * 4 ..][0..3];
                const mn = @min(p[0], @min(p[1], p[2]));
                const mx = @max(p[0], @max(p[1], p[2]));
                pix_mn[ry * label_roi_wu + rx] = mn;
                mask[ry * label_roi_wu + rx] = mn >= 160 and (mx - mn) <= 95;
            }
        }
        @memset(&visited, false);
        var kept_n: usize = 0;
        var comp_n: usize = 0;
        for (0..label_roi_wu * label_roi_hu) |start| {
            if (!mask[start] or visited[start]) continue;
            var qh: usize = 0;
            var qt: usize = 0;
            queue[qt] = start;
            qt += 1;
            visited[start] = true;
            var comp_len: usize = 0;
            var comp_max_mn: u8 = 0;
            var minx: usize = label_roi_wu;
            var maxx: usize = 0;
            var miny: usize = label_roi_hu;
            var maxy: usize = 0;
            while (qh < qt) {
                const cur = queue[qh];
                qh += 1;
                comp_pts[comp_len] = cur;
                comp_len += 1;
                comp_max_mn = @max(comp_max_mn, pix_mn[cur]);
                const cy = cur / label_roi_wu;
                const cx = cur % label_roi_wu;
                minx = @min(minx, cx);
                maxx = @max(maxx, cx);
                miny = @min(miny, cy);
                maxy = @max(maxy, cy);
                var dy: i32 = -1;
                while (dy <= 1) : (dy += 1) {
                    const ny: i32 = @as(i32, @intCast(cy)) + dy;
                    if (ny < 0 or ny >= @as(i32, @intCast(label_roi_hu))) continue;
                    var dx: i32 = -1;
                    while (dx <= 1) : (dx += 1) {
                        if (dx == 0 and dy == 0) continue;
                        const nx: i32 = @as(i32, @intCast(cx)) + dx;
                        if (nx < 0 or nx >= @as(i32, @intCast(label_roi_wu))) continue;
                        const ni = @as(usize, @intCast(ny)) * label_roi_wu + @as(usize, @intCast(nx));
                        if (mask[ni] and !visited[ni]) {
                            visited[ni] = true;
                            queue[qt] = ni;
                            qt += 1;
                        }
                    }
                }
            }
            // 边界裁剪出的白块（卡片边框/卡画）直接拒绝
            if (minx == 0 or maxx + 1 >= label_roi_wu or miny == 0 or maxy + 1 >= label_roi_hu) continue;
            const ay0 = label_roi_y + @as(i32, @intCast(miny));
            const ay1 = label_roi_y + @as(i32, @intCast(maxy));
            const bw = maxx - minx + 1;
            const bh = maxy - miny + 1;
            // 字芯相对卡片顶实测 y=10..24（含子像素滚动的 1..2px 抖动），ROI 上下各留 1px 边界余量。
            if (ay0 < 9 or ay1 > 24 or bh < 8 or bh > 12 or bw < 2 or bw > 9 or comp_len < 5) continue;
            // 黑描边环校验（紧邻 1px 环）：数字/斜杠四周被深色描边包裹，卡画白块仅局部邻黑。
            var ring_total: usize = 0;
            var ring_dark: usize = 0;
            var ry2: i32 = @as(i32, @intCast(miny)) - 1;
            while (ry2 <= @as(i32, @intCast(maxy)) + 1) : (ry2 += 1) {
                if (ry2 < 0 or ry2 >= @as(i32, @intCast(label_roi_hu))) continue;
                var rx2: i32 = @as(i32, @intCast(minx)) - 1;
                while (rx2 <= @as(i32, @intCast(maxx)) + 1) : (rx2 += 1) {
                    if (rx2 < 0 or rx2 >= @as(i32, @intCast(label_roi_wu))) continue;
                    const ni = @as(usize, @intCast(ry2)) * label_roi_wu + @as(usize, @intCast(rx2));
                    if (mask[ni]) continue;
                    ring_total += 1;
                    const fx: usize = @intCast(x0 + @as(i32, @intCast(rx2)));
                    const fy: usize = @intCast(y0 + @as(i32, @intCast(ry2)));
                    const p = frame.pix[(fy * frame.width + fx) * 4 ..][0..3];
                    const lum: u32 = (@as(u32, p[0]) + @as(u32, p[1]) + @as(u32, p[2])) / 3;
                    if (lum <= 90) ring_dark += 1;
                }
            }
            if (ring_total == 0 or ring_dark * 100 < ring_total * 15) continue;
            // 字芯必须含近纯白像素；卡画浅蓝/灰白背景块最高通道常 <220，避免混入字形簇。
            if (comp_max_mn < 225) continue;
            if (comp_n >= comps.len) continue;
            const cstart = kept_n;
            for (comp_pts[0..comp_len]) |pt| {
                kept_pts[kept_n] = pt;
                kept_n += 1;
            }
            comps[comp_n] = .{ .minx = minx, .maxx = maxx, .miny = miny, .maxy = maxy, .start = cstart, .len = comp_len };
            comp_n += 1;
        }
        results[hi].raw_comps = @intCast(@min(comp_n, 255));
        if (comp_n == 0) {
            results[hi].reject_code = 2;
            continue;
        }
        // 只保留与最右数字连成一段的角标字形簇（间隙 <=7px），剔除卡画/前缀残留的孤立白块，
        // 避免 OCR 把左侧杂点读成额外符号（如「¥4/5」）。
        for (0..comp_n) |i| order[i] = i;
        var oi: usize = 1;
        while (oi < comp_n) : (oi += 1) {
            const key = order[oi];
            const key_x = comps[key].minx;
            var j = oi;
            while (j > 0 and comps[order[j - 1]].minx > key_x) {
                order[j] = order[j - 1];
                j -= 1;
            }
            order[j] = key;
        }
        for (0..@min(comp_n, 7)) |di| {
            const c = comps[order[di]];
            results[hi].comp_desc[di] = (@as(u32, @intCast(c.minx)) << 24) |
                (@as(u32, @intCast(c.maxx - c.minx + 1)) << 20) |
                (@as(u32, @intCast(c.maxy - c.miny + 1)) << 16) |
                @as(u32, @intCast(@min(c.len, 0xFFFF)));
        }
        var anchor_pos: usize = 0;
        for (0..comp_n) |i| {
            if (comps[order[i]].maxx > comps[order[anchor_pos]].maxx) anchor_pos = i;
        }
        var left_pos = anchor_pos;
        var cluster_minx = comps[order[anchor_pos]].minx;
        while (left_pos > 0) {
            const prev = comps[order[left_pos - 1]];
            if (cluster_minx > prev.maxx and cluster_minx - prev.maxx - 1 > 7) break;
            left_pos -= 1;
            cluster_minx = @min(cluster_minx, prev.minx);
        }
        if (anchor_pos - left_pos + 1 < 3 or anchor_pos - left_pos + 1 > 7) {
            results[hi].reject_code = 3;
            continue;
        }
        // 基线对齐过滤：同簇数字底边一致（斜杠可高 1px，模糊帧同底），卡画雪花/高光等杂块底边明显偏离。
        // 用簇内 maxy/miny 的中位数作基准（3 个组件时众数可能因三者互异而落到斜杠上），容忍子像素 1px 抖动。
        var maxy_sorted: [24]usize = undefined;
        var miny_sorted: [24]usize = undefined;
        const cluster_n = anchor_pos - left_pos + 1;
        for (order[left_pos .. anchor_pos + 1], 0..) |ci, k| {
            maxy_sorted[k] = comps[ci].maxy;
            miny_sorted[k] = comps[ci].miny;
        }
        var si: usize = 1;
        while (si < cluster_n) : (si += 1) {
            const kv = maxy_sorted[si];
            var sj = si;
            while (sj > 0 and maxy_sorted[sj - 1] > kv) {
                maxy_sorted[sj] = maxy_sorted[sj - 1];
                sj -= 1;
            }
            maxy_sorted[sj] = kv;
        }
        si = 1;
        while (si < cluster_n) : (si += 1) {
            const kv = miny_sorted[si];
            var sj = si;
            while (sj > 0 and miny_sorted[sj - 1] > kv) {
                miny_sorted[sj] = miny_sorted[sj - 1];
                sj -= 1;
            }
            miny_sorted[sj] = kv;
        }
        const maxy_ref = maxy_sorted[cluster_n / 2];
        const miny_ref = miny_sorted[cluster_n / 2];
        var filtered: [24]usize = undefined;
        var filtered_n: usize = 0;
        for (order[left_pos .. anchor_pos + 1]) |ci| {
            const c = comps[ci];
            // 子像素滚动会让细斜杠上下边缘各缩 1px，容忍底边比基准低 2px、顶边低 3px。
            if (c.maxy + 2 < maxy_ref or c.maxy > maxy_ref + 1) continue;
            if (c.miny > miny_ref + 3) continue;
            filtered[filtered_n] = ci;
            filtered_n += 1;
        }
        if (filtered_n < 3 or filtered_n > 7) {
            results[hi].reject_code = 4;
            continue;
        }
        // 斜杠由相对几何识别：优先最矮（同高取像素数最少）且像素数严格少于其他组件；
        // 子像素模糊时斜杠可能与数字等高，此时靠像素数区分。
        var slash_idx: usize = 0;
        var slash_h: usize = 255;
        var slash_n: usize = 65535;
        for (filtered[0..filtered_n], 0..) |ci, pos| {
            const c = comps[ci];
            const ch = c.maxy - c.miny + 1;
            if (ch < slash_h or (ch == slash_h and c.len < slash_n)) {
                slash_h = ch;
                slash_n = c.len;
                slash_idx = pos;
            }
        }
        var other_min_n: usize = 65535;
        for (filtered[0..filtered_n], 0..) |ci, pos| {
            if (pos == slash_idx) continue;
            if (comps[ci].len < other_min_n) other_min_n = comps[ci].len;
        }
        if (slash_n >= other_min_n) {
            results[hi].reject_code = 5;
            continue;
        }
        // 数字高度一致性过滤：同标签数字高度只差 <=1px，剔除卡画残留的矮小杂块（如误入簇的亮点）。
        {
            const slash_comp = filtered[slash_idx];
            var digit_max_h: usize = 0;
            for (filtered[0..filtered_n], 0..) |ci, pos| {
                if (pos == slash_idx) continue;
                const ch = comps[ci].maxy - comps[ci].miny + 1;
                if (ch > digit_max_h) digit_max_h = ch;
            }
            var filtered2: [24]usize = undefined;
            var filtered2_n: usize = 0;
            for (filtered[0..filtered_n], 0..) |ci, pos| {
                if (pos != slash_idx) {
                    const ch = comps[ci].maxy - comps[ci].miny + 1;
                    if (ch + 1 < digit_max_h) continue;
                }
                filtered2[filtered2_n] = ci;
                filtered2_n += 1;
            }
            if (filtered2_n < 3 or filtered2_n > 7) {
                results[hi].reject_code = 6;
                continue;
            }
            var new_slash_idx: usize = 0;
            var found_slash = false;
            for (filtered2[0..filtered2_n], 0..) |ci, pos| {
                if (ci == slash_comp) {
                    new_slash_idx = pos;
                    found_slash = true;
                    break;
                }
            }
            if (!found_slash) {
                results[hi].reject_code = 7;
                continue;
            }
            filtered = filtered2;
            filtered_n = filtered2_n;
            slash_idx = new_slash_idx;
        }
        if (slash_idx == 0 or slash_idx + 1 >= filtered_n) {
            results[hi].reject_code = 8;
            continue;
        }
        const digits_before = slash_idx;
        const digits_after = filtered_n - 1 - slash_idx;
        if (digits_before > 3 or digits_after > 3) {
            results[hi].reject_code = 9;
            continue;
        }
        var uminx: usize = label_roi_wu;
        var umaxx: usize = 0;
        var uminy: usize = label_roi_hu;
        var umaxy: usize = 0;
        for (filtered[0..filtered_n]) |ci| {
            const c = comps[ci];
            uminx = @min(uminx, c.minx);
            umaxx = @max(umaxx, c.maxx);
            uminy = @min(uminy, c.miny);
            umaxy = @max(umaxy, c.maxy);
        }
        const uw = umaxx - uminx + 1;
        const uh = umaxy - uminy + 1;
        if (uw == 0 or uh == 0 or uw > label_canvas_w or uh > label_canvas_h) {
            results[hi].reject_code = 10;
            continue;
        }
        results[hi].glyphs = @intCast(filtered_n);
        results[hi].slash_pos = @intCast(digits_before);
        const off_x = (label_canvas_w - uw) / 2;
        const off_y = (label_canvas_h - uh) / 2;
        for (filtered[0..filtered_n]) |ci| {
            const c = comps[ci];
            for (kept_pts[c.start .. c.start + c.len]) |pt| {
                const cx = off_x + (pt % label_roi_wu) - uminx;
                const cy = off_y + (pt / label_roi_wu) - uminy;
                const idx = ((hi * label_canvas_h + cy) * comp_w + cx) * 4;
                pix[idx] = 0;
                pix[idx + 1] = 0;
                pix[idx + 2] = 0;
                pix[idx + 3] = 255;
            }
        }
        // 去斜杠紧凑数字图（仅重试使用）：数字组件按 2px 间距顺序重排，避免 OCR 把 / 误读或吞掉首位数字。
        {
            var digit_total_w: usize = 0;
            for (filtered[0..filtered_n], 0..) |ci, pos| {
                if (pos == slash_idx) continue;
                const c = comps[ci];
                digit_total_w += c.maxx - c.minx + 1;
            }
            const digit_count = filtered_n - 1;
            if (digit_count > 0) digit_total_w += (digit_count - 1) * 2;
            if (digit_total_w > 0 and digit_total_w <= label_canvas_w) {
                const doff_x = (label_canvas_w - digit_total_w) / 2;
                var cur_x: usize = 0;
                for (filtered[0..filtered_n], 0..) |ci, pos| {
                    if (pos == slash_idx) continue;
                    const c = comps[ci];
                    const cw_i = c.maxx - c.minx + 1;
                    for (kept_pts[c.start .. c.start + c.len]) |pt| {
                        const px = doff_x + cur_x + (pt % label_roi_wu) - c.minx;
                        const py = off_y + (pt / label_roi_wu) - uminy;
                        const didx = ((hi * label_canvas_h + py) * comp_w + px) * 4;
                        pix_digits[didx] = 0;
                        pix_digits[didx + 1] = 0;
                        pix_digits[didx + 2] = 0;
                        pix_digits[didx + 3] = 255;
                    }
                    cur_x += cw_i + 2;
                }
            }
        }
    }
    const composite = vision.RgbaImage{ .width = @intCast(comp_w), .height = @intCast(comp_h), .pix = pix };
    const texts = o.textBatch(alloc, &composite, rois) catch |err| {
        ctx.logf("warn", "fgo.collection-page-scan: 卡片角标 OCR 失败: {s}", .{@errorName(err)});
        return results;
    };
    defer alloc.free(texts);
    for (texts, 0..) |tr, i| {
        results[i].raw = tr.text;
        if (parseLabelFraction(tr.text, mode, results[i].glyphs, results[i].slash_pos)) |f| {
            results[i].ok = true;
            results[i].num = f.num;
            results[i].den = f.den;
        }
    }
    // 首次识别失败的项用去斜杠紧凑数字图重试一次（斜杠位置由几何确定；只对失败项付 OCR 开销）。
    const retry_idx = try alloc.alloc(usize, n);
    defer alloc.free(retry_idx);
    var retry_n: usize = 0;
    for (results, 0..) |r, i| {
        if (!r.ok and r.glyphs > 0) {
            retry_idx[retry_n] = i;
            retry_n += 1;
        }
    }
    if (retry_n > 0) {
        const retry_rois = try alloc.alloc(vision.Rect, retry_n);
        defer alloc.free(retry_rois);
        for (retry_rois, 0..) |*rr, j| rr.* = rois[retry_idx[j]];
        const composite_digits = vision.RgbaImage{ .width = @intCast(comp_w), .height = @intCast(comp_h), .pix = pix_digits };
        if (o.textBatch(alloc, &composite_digits, retry_rois)) |texts2| {
            for (texts2, 0..) |tr2, j| {
                const i = retry_idx[j];
                if (parseLabelFraction(tr2.text, mode, results[i].glyphs, results[i].slash_pos)) |f| {
                    alloc.free(results[i].raw);
                    results[i].raw = tr2.text;
                    results[i].ok = true;
                    results[i].num = f.num;
                    results[i].den = f.den;
                } else {
                    if (ctx.recogLogEnabled()) {
                        ctx.logf("debug", "fgo.collection-page-scan: label {s} 重试未解析 id={s} cx={d} cy={d} glyphs={d} slash={d} raw=[{s}]", .{ @tagName(mode), hits[i].obs.id, hits[i].obs.cx, hits[i].obs.cy, results[i].glyphs, results[i].slash_pos, tr2.text });
                    }
                    alloc.free(tr2.text);
                }
            }
            alloc.free(texts2);
        } else |_| {}
    }
    if (ctx.recogLogEnabled()) {
        for (results, 0..) |r, i| {
            if (r.ok) continue;
            const d = r.comp_desc;
            ctx.logf("debug", "fgo.collection-page-scan: label {s} 未解析 id={s} cx={d} cy={d} code={d} raw_n={d} glyphs={d} slash={d} comps=[{x},{x},{x},{x},{x},{x},{x}] raw=[{s}]", .{
                @tagName(mode), hits[i].obs.id, hits[i].obs.cx, hits[i].obs.cy, r.reject_code, r.raw_comps, r.glyphs, r.slash_pos,
                d[0], d[1], d[2], d[3], d[4], d[5], d[6], r.raw,
            });
        }
    }
    return results;
}

const RowProbe = struct { hits: usize, sum: f64 };

fn pickProbeOrigin(origins: []const i32) i32 {
    var fallback: i32 = if (origins.len > 0) origins[0] else 0;
    var have_fallback = false;
    for (origins) |oy| {
        if (oy >= rarity_search_top and oy + card_w <= rarity_search_bottom) return oy;
        if (!have_fallback and oy >= rarity_search_top and oy < rarity_search_bottom) {
            fallback = oy;
            have_fallback = true;
        }
    }
    return fallback;
}

fn probeServantRow(ctx: *context.Context, db: *const Db, oy: i32, xs: []const i32) RowProbe {
    const alloc = ctx.deps.allocator;
    var dummy: std.StringHashMap(Observed) = .init(alloc);
    defer dummy.deinit();
    var tmp: std.ArrayList(ServantPageHit) = .empty;
    defer tmp.deinit(alloc);
    const one = [_]i32{oy};
    pageHits(ctx, db, &one, xs, &dummy, &tmp) catch return .{ .hits = 0, .sum = 0 };
    var sum: f64 = 0;
    for (tmp.items) |h| sum += h.obs.score;
    return .{ .hits = tmp.items.len, .sum = sum };
}

fn probeEquipRow(ctx: *context.Context, db: *const EquipDb, cache: *EquipFullCache, oy: i32, xs: []const i32) RowProbe {
    const alloc = ctx.deps.allocator;
    var dummy: std.StringHashMap(EquipObserved) = .init(alloc);
    defer dummy.deinit();
    var tmp: std.ArrayList(EquipPageHit) = .empty;
    defer tmp.deinit(alloc);
    const one = [_]i32{oy};
    equipPageHits(ctx, db, cache, &one, xs, &dummy, &tmp) catch return .{ .hits = 0, .sum = 0 };
    var sum: f64 = 0;
    for (tmp.items) |h| sum += h.obs.score;
    return .{ .hits = tmp.items.len, .sum = sum };
}

/// 输出 JSON {found, kind, error?, origins?, hits:[{id,name,class?,collection_no,rarity,score,template,cx,cy,col,row,hitId?,label_ok?,level?,level_cap?,bond_level?,np_level?,label_raw?}]}
pub fn pageScanQuery(ctx: *context.Context, kind: []const u8, layout: []const u8, labels_mode: []const u8, reuse_frame: bool, out: *std.ArrayList(u8)) bool {
    const alloc = ctx.deps.allocator;
    const is_servants = std.mem.eql(u8, kind, "servants");
    const is_equips = std.mem.eql(u8, kind, "equips");
    if (!is_servants and !is_equips) {
        ctx.logf("error", "fgo.collection-page-scan: 不支持的 kind {s}（仅 servants/equips）", .{kind});
        return false;
    }
    if (!std.mem.eql(u8, layout, "") and !std.mem.eql(u8, layout, "inventory8") and !std.mem.eql(u8, layout, "archive7")) {
        ctx.logf("error", "fgo.collection-page-scan: unsupported layout {s}", .{layout});
        return false;
    }
    const label_mode = parseLabelMode(labels_mode) orelse {
        ctx.logf("error", "fgo.collection-page-scan: 不支持的 labels {s}（仅 level/bond/np）", .{labels_mode});
        return false;
    };
    if (label_mode != .none and !is_servants) {
        ctx.log("error", "fgo.collection-page-scan: labels 仅支持 kind=servants");
        return false;
    }
    const t_start = rosterNowMs(ctx);
    const xs: []const i32 = if (std.mem.eql(u8, layout, "archive7")) &card_x_archive else &card_x;
    if (!ensurePageScanCaches(ctx, is_servants, is_equips)) return false;
    if (!reuse_frame and !refreshOk(ctx)) return false;
    const pitch: i32 = if (is_equips and std.mem.eql(u8, layout, "archive7")) equip_row_pitch else row_pitch;
    const anchor = &page_scan_anchor.?;
    var cands = rowCandidates(ctx, alloc, anchor, xs, pitch) catch {
        ctx.log("warn", "fgo.collection-page-scan: 星级网格候选计算失败（no_grid）");
        const json = std.fmt.allocPrint(alloc, "{{\"found\":false,\"error\":\"no_grid\",\"kind\":\"{s}\",\"hits\":[]}}", .{kind}) catch return false;
        defer alloc.free(json);
        out.appendSlice(alloc, json) catch return false;
        return true;
    };
    defer freeRowCandidates(alloc, &cands);
    if (cands.items.len == 0) {
        ctx.log("warn", "fgo.collection-page-scan: 未识别到星级网格相位（no_grid，可能不在小图标列表页）");
        const json = std.fmt.allocPrint(alloc, "{{\"found\":false,\"error\":\"no_grid\",\"kind\":\"{s}\",\"hits\":[]}}", .{kind}) catch return false;
        defer alloc.free(json);
        out.appendSlice(alloc, json) catch return false;
        return true;
    }

    // 按锚点支持排序后，对像素相位相近的候选去重，最多保留 6 个真实身份复核。
    const order = alloc.alloc(usize, cands.items.len) catch return false;
    defer alloc.free(order);
    for (order, 0..) |*slot, i| slot.* = i;
    var oi: usize = 1;
    while (oi < order.len) : (oi += 1) {
        const key = order[oi];
        const key_c = cands.items[key];
        var j = oi;
        while (j > 0) {
            const prev = cands.items[order[j - 1]];
            if (!gridRankBetter(key_c, prev)) break;
            order[j] = order[j - 1];
            j -= 1;
        }
        order[j] = key;
    }
    var distinct: [max_grid_phase_candidates]usize = undefined;
    var distinct_len: usize = 0;
    for (order) |ci| {
        const cand = cands.items[ci];
        var separated = true;
        for (distinct[0..distinct_len]) |di| {
            if (circularPhaseDiff(cand.phase, cands.items[di].phase, pitch) < grid_phase_separation) {
                separated = false;
                break;
            }
        }
        if (!separated) continue;
        distinct[distinct_len] = ci;
        distinct_len += 1;
        if (distinct_len >= max_grid_phase_candidates) break;
    }

    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;

    if (is_servants) {
        var best_list: std.ArrayList(ServantPageHit) = .empty;
        defer best_list.deinit(alloc);
        var chosen_origins: []const i32 = cands.items[distinct[0]].origins;
        var best_sum: f64 = -1;
        var best_support: usize = 0;
        var evaluated: usize = 0;
        const t_probe0 = rosterNowMs(ctx);
        var probe_hits: [max_grid_phase_candidates]usize = undefined;
        var probe_sum: [max_grid_phase_candidates]f64 = undefined;
        var porder: [max_grid_phase_candidates]usize = undefined;
        for (0..distinct_len) |di| {
            const cand = cands.items[distinct[di]];
            const oy = pickProbeOrigin(cand.origins);
            const pr = probeServantRow(ctx, &page_scan_db.?, oy, xs);
            probe_hits[di] = pr.hits;
            probe_sum[di] = pr.sum;
            porder[di] = di;
            ctx.logf("debug", "fgo.collection-page-scan: 从者相位探测 phase={d} oy={d} hits={d} sum={d:.2}", .{ cand.phase, oy, pr.hits, pr.sum });
        }
        var pi: usize = 1;
        while (pi < distinct_len) : (pi += 1) {
            const key = porder[pi];
            var pj = pi;
            while (pj > 0) {
                const prev = porder[pj - 1];
                const better = probe_hits[key] > probe_hits[prev] or
                    (probe_hits[key] == probe_hits[prev] and probe_sum[key] > probe_sum[prev]);
                if (!better) break;
                porder[pj] = prev;
                pj -= 1;
            }
            porder[pj] = key;
        }
        const probe_threshold: usize = @max(2, (xs.len + 1) / 2);
        var eval_mask: [max_grid_phase_candidates]bool = @splat(false);
        if (distinct_len > 0 and probe_hits[porder[0]] >= probe_threshold) {
            const best_probe = probe_hits[porder[0]];
            for (porder[0..distinct_len]) |di| {
                if (probe_hits[di] < best_probe) break;
                eval_mask[di] = true;
            }
        } else {
            const limit = @min(distinct_len, 2);
            for (porder[0..limit]) |di| eval_mask[di] = true;
        }
        const t_probe1 = rosterNowMs(ctx);
        for (distinct[0..distinct_len], 0..) |ci, di| {
            if (!eval_mask[di]) continue;
            const cand = cands.items[ci];
            var tmp: std.ArrayList(ServantPageHit) = .empty;
            var dummy: std.StringHashMap(Observed) = .init(alloc);
            defer dummy.deinit();
            pageHits(ctx, &page_scan_db.?, cand.origins, xs, &dummy, &tmp) catch |err| {
                tmp.deinit(alloc);
                ctx.logf("error", "fgo.collection-page-scan: 从者逐格识别失败: {s}", .{@errorName(err)});
                return false;
            };
            var sum: f64 = 0;
            for (tmp.items) |hit| sum += hit.obs.score;
            ctx.logf("debug", "fgo.collection-page-scan: 从者相位候选 phase={d} rows={d} support={d} hits={d} sum={d:.2}", .{ cand.phase, cand.rows, cand.support, tmp.items.len, sum });
            const better = evaluated == 0 or tmp.items.len > best_list.items.len or
                (tmp.items.len == best_list.items.len and (sum > best_sum or (sum == best_sum and cand.support > best_support)));
            if (better) {
                best_list.deinit(alloc);
                best_list = tmp;
                tmp = .empty;
                best_sum = sum;
                best_support = cand.support;
                chosen_origins = cand.origins;
            } else {
                tmp.deinit(alloc);
            }
            evaluated += 1;
        }
        const t_hits = rosterNowMs(ctx);
        ctx.logf("debug", "fgo.collection-page-scan: 从者相位选定 origins[0]={d} hits={d} 候选数={d} 评估={d} 探测={d}ms 全页={d}ms", .{ if (chosen_origins.len > 0) chosen_origins[0] else -1, best_list.items.len, distinct_len, evaluated, t_probe1 - t_probe0, t_hits - t_probe1 });
        var label_results: ?[]CardLabelResult = null;
        if (label_mode != .none) {
            if (ctx.frame()) |frame_now| {
                label_results = readCardLabels(ctx, alloc, frame_now, best_list.items, label_mode) catch |err| blk: {
                    ctx.logf("warn", "fgo.collection-page-scan: 读取卡片角标失败: {s}", .{@errorName(err)});
                    break :blk null;
                };
            }
            if (label_results) |lr| {
                var ok_n: usize = 0;
                for (lr) |r| {
                    if (r.ok) ok_n += 1;
                }
                ctx.logf("debug", "fgo.collection-page-scan: 角标读取 mode={s} ok={d}/{d} labels={d}ms", .{ @tagName(label_mode), ok_n, lr.len, rosterNowMs(ctx) - t_hits });
            }
        }
        defer if (label_results) |lr| freeCardLabelResults(alloc, lr);
        w.writeAll("{\"found\":true,\"kind\":\"servants\",\"origins\":[") catch return false;
        for (chosen_origins, 0..) |oy, oi2| {
            if (oi2 > 0) w.writeAll(",") catch return false;
            w.print("{d}", .{oy}) catch return false;
        }
        w.writeAll("],\"hits\":[") catch return false;
        for (best_list.items, 0..) |hit, hi| {
            if (hi > 0) w.writeAll(",") catch return false;
            const o = hit.obs;
            w.writeAll("{\"id\":\"") catch return false;
            api.writeJsonStringContent(w, o.id) catch return false;
            w.writeAll("\",\"name\":\"") catch return false;
            api.writeJsonStringContent(w, o.name) catch return false;
            w.writeAll("\",\"class\":\"") catch return false;
            api.writeJsonStringContent(w, o.class) catch return false;
            w.print("\",\"collection_no\":{d},\"rarity\":{d},\"score\":{d:.4},\"template\":\"", .{ o.collection_no, o.rarity, o.score }) catch return false;
            api.writeJsonStringContent(w, o.template) catch return false;
            w.print("\",\"cx\":{d},\"cy\":{d},\"col\":{d},\"row\":{d}", .{ o.cx, o.cy, hit.col, hit.row }) catch return false;
            if (ctx.registerFlowHit(o.template, o.score, o.cx, o.cy, card_w, card_w)) |tok| {
                w.print(",\"hitId\":{d}", .{tok}) catch return false;
            }
            if (label_mode != .none) {
                const lr: CardLabelResult = if (label_results) |lrs| lrs[hi] else .{};
                w.writeAll(",\"label_ok\":") catch return false;
                w.writeAll(if (lr.ok) "true" else "false") catch return false;
                if (lr.ok) {
                    switch (label_mode) {
                        .level => w.print(",\"level\":{d},\"level_cap\":{d}", .{ lr.num, lr.den }) catch return false,
                        .bond => w.print(",\"bond_level\":{d},\"bond_cap\":{d}", .{ lr.num, lr.den }) catch return false,
                        .np => w.print(",\"np_level\":{d},\"np_cap\":{d}", .{ lr.num, lr.den }) catch return false,
                        .none => {},
                    }
                } else if (lr.raw.len > 0) {
                    w.writeAll(",\"label_raw\":\"") catch return false;
                    api.writeJsonStringContent(w, lr.raw) catch return false;
                    w.writeAll("\"") catch return false;
                }
            }
            w.writeAll("}") catch return false;
        }
        w.writeAll("]}") catch return false;
        ctx.logf("debug", "fgo.collection-page-scan: 从者整页耗时 total={d}ms", .{rosterNowMs(ctx) - t_start});
        out.appendSlice(alloc, aw.written()) catch return false;
        return true;
    }

    var best_list: std.ArrayList(EquipPageHit) = .empty;
    defer best_list.deinit(alloc);
    var chosen_origins: []const i32 = cands.items[distinct[0]].origins;
    var best_sum: f64 = -1;
    var best_support: usize = 0;
    var evaluated: usize = 0;
    const t_probe0 = rosterNowMs(ctx);
    var probe_hits: [max_grid_phase_candidates]usize = undefined;
    var probe_sum: [max_grid_phase_candidates]f64 = undefined;
    var porder: [max_grid_phase_candidates]usize = undefined;
    for (0..distinct_len) |di| {
        const cand = cands.items[distinct[di]];
        const oy = pickProbeOrigin(cand.origins);
        const pr = probeEquipRow(ctx, &page_scan_equip_db.?, &page_scan_equip_cache.?, oy, xs);
        probe_hits[di] = pr.hits;
        probe_sum[di] = pr.sum;
        porder[di] = di;
        ctx.logf("debug", "fgo.collection-page-scan: 礼装相位探测 phase={d} oy={d} hits={d} sum={d:.2}", .{ cand.phase, oy, pr.hits, pr.sum });
    }
    var pi: usize = 1;
    while (pi < distinct_len) : (pi += 1) {
        const key = porder[pi];
        var pj = pi;
        while (pj > 0) {
            const prev = porder[pj - 1];
            const better = probe_hits[key] > probe_hits[prev] or
                (probe_hits[key] == probe_hits[prev] and probe_sum[key] > probe_sum[prev]);
            if (!better) break;
            porder[pj] = prev;
            pj -= 1;
        }
        porder[pj] = key;
    }
    const probe_threshold: usize = @max(2, (xs.len + 1) / 2);
    var eval_mask: [max_grid_phase_candidates]bool = @splat(false);
    if (distinct_len > 0 and probe_hits[porder[0]] >= probe_threshold) {
        const best_probe = probe_hits[porder[0]];
        for (porder[0..distinct_len]) |di| {
            if (probe_hits[di] < best_probe) break;
            eval_mask[di] = true;
        }
    } else {
        const limit = @min(distinct_len, 2);
        for (porder[0..limit]) |di| eval_mask[di] = true;
    }
    const t_probe1 = rosterNowMs(ctx);
    for (distinct[0..distinct_len], 0..) |ci, di| {
        if (!eval_mask[di]) continue;
        const cand = cands.items[ci];
        var tmp: std.ArrayList(EquipPageHit) = .empty;
        var dummy: std.StringHashMap(EquipObserved) = .init(alloc);
        defer dummy.deinit();
        equipPageHits(ctx, &page_scan_equip_db.?, &page_scan_equip_cache.?, cand.origins, xs, &dummy, &tmp) catch |err| {
            tmp.deinit(alloc);
            ctx.logf("error", "fgo.collection-page-scan: 礼装逐格识别失败: {s}", .{@errorName(err)});
            return false;
        };
        var sum: f64 = 0;
        for (tmp.items) |hit| sum += hit.obs.score;
        ctx.logf("debug", "fgo.collection-page-scan: 礼装相位候选 phase={d} rows={d} support={d} hits={d} sum={d:.2}", .{ cand.phase, cand.rows, cand.support, tmp.items.len, sum });
        const better = evaluated == 0 or tmp.items.len > best_list.items.len or
            (tmp.items.len == best_list.items.len and (sum > best_sum or (sum == best_sum and cand.support > best_support)));
        if (better) {
            best_list.deinit(alloc);
            best_list = tmp;
            tmp = .empty;
            best_sum = sum;
            best_support = cand.support;
            chosen_origins = cand.origins;
        } else {
            tmp.deinit(alloc);
        }
        evaluated += 1;
    }
    const t_hits = rosterNowMs(ctx);
    ctx.logf("debug", "fgo.collection-page-scan: 礼装相位选定 origins[0]={d} hits={d} 候选数={d} 评估={d} 探测={d}ms 全页={d}ms", .{ if (chosen_origins.len > 0) chosen_origins[0] else -1, best_list.items.len, distinct_len, evaluated, t_probe1 - t_probe0, t_hits - t_probe1 });
    w.writeAll("{\"found\":true,\"kind\":\"equips\",\"origins\":[") catch return false;
    for (chosen_origins, 0..) |oy, oi2| {
        if (oi2 > 0) w.writeAll(",") catch return false;
        w.print("{d}", .{oy}) catch return false;
    }
    w.writeAll("],\"hits\":[") catch return false;
    for (best_list.items, 0..) |hit, hi| {
        if (hi > 0) w.writeAll(",") catch return false;
        const o = hit.obs;
        w.writeAll("{\"id\":\"") catch return false;
        api.writeJsonStringContent(w, o.id) catch return false;
        w.writeAll("\",\"name\":\"") catch return false;
        api.writeJsonStringContent(w, o.name) catch return false;
        w.print("\",\"collection_no\":{d},\"rarity\":{d},\"score\":{d:.4},\"template\":\"", .{ o.collection_no, o.rarity, o.score }) catch return false;
        api.writeJsonStringContent(w, o.template) catch return false;
        w.print("\",\"cx\":{d},\"cy\":{d},\"col\":{d},\"row\":{d}", .{ o.cx, o.cy, hit.col, hit.row }) catch return false;
        if (ctx.registerFlowHit(o.template, o.score, o.cx, o.cy, equip_template_size.w, equip_template_size.h)) |tok| {
            w.print(",\"hitId\":{d}", .{tok}) catch return false;
        }
        w.writeAll("}") catch return false;
    }
    w.writeAll("]}") catch return false;
    ctx.logf("debug", "fgo.collection-page-scan: 礼装整页耗时 total={d}ms", .{rosterNowMs(ctx) - t_start});
    out.appendSlice(alloc, aw.written()) catch return false;
    return true;
}

// ---------------------------------------------------------------- flow 所持栏位矩阵读数（fgo.stock-sidebar-read）
// 国服「从者强化 → 从者选择页」右侧「所持栏位」三页签（exp/atk/hp）的 8 职阶 × 5 星级矩阵。
// 几何经 2026-12-20 实机 1280×720 测量：120 格中暗态 0 格与空格的 whiteStroke 均为 0、
// 非零白字黑描边格为 157..285，零误判跳过 0 格 OCR，仅将非零格隔离放大后送 ORT 识别。
const stock_header_roi = Rect{ .x = 1020, .y = 170, .w = 200, .h = 50 };
const stock_tabs_roi = Rect{ .x = 1030, .y = 200, .w = 250, .h = 65 };
const stock_cell_w: usize = 36;
const stock_cell_h: usize = 19; // y0=287..305（避开 dy=0..3 上沿亮卡画）
const stock_scale: usize = 3;

fn parseStrictPositiveInt(text: []const u8) ?i64 {
    var val: i64 = 0;
    var digits: usize = 0;
    for (text) |ch| {
        if (ch == ' ' or ch == '\t' or ch == '\r' or ch == '\n') continue;
        if (ch < '0' or ch > '9') return null;
        if (digits == 0 and ch == '0') return null;
        digits += 1;
        if (digits > 4) return null;
        val = val * 10 + (ch - '0');
    }
    if (digits == 0 or val <= 0) return null;
    return val;
}

fn hasDarkNeighbor(frame: *const vision.RgbaImage, fx: i32, fy: i32, rad: i32, luma_max: u32) bool {
    const iw: i32 = @intCast(frame.width);
    const ih: i32 = @intCast(frame.height);
    var dy: i32 = -rad;
    while (dy <= rad) : (dy += 1) {
        const ny = fy + dy;
        if (ny < 0 or ny >= ih) continue;
        var dx: i32 = -rad;
        while (dx <= rad) : (dx += 1) {
            if (dx == 0 and dy == 0) continue;
            const nx = fx + dx;
            if (nx < 0 or nx >= iw) continue;
            const p = frame.pix[(@as(usize, @intCast(ny)) * frame.width + @as(usize, @intCast(nx))) * 4 ..][0..3];
            const lum: u32 = (@as(u32, p[0]) + @as(u32, p[1]) + @as(u32, p[2])) / 3;
            if (lum < luma_max) return true;
        }
    }
    return false;
}

fn detectStockTab(ctx: *context.Context) ?[]const u8 {
    if (ctx.match("stock/tab_exp_active", stock_tabs_roi, 0.015).found) return "exp";
    if (ctx.match("stock/tab_atk_active", stock_tabs_roi, 0.015).found) return "atk";
    if (ctx.match("stock/tab_hp_active", stock_tabs_roi, 0.015).found) return "hp";
    return null;
}

fn ocrStockDigitsIsolated(
    ctx: *context.Context,
    alloc: std.mem.Allocator,
    frame: *const vision.RgbaImage,
    x0: i32,
    y0: i32,
    mask: []const bool,
) !?struct { value: ?i64, raw: []u8 } {
    const o = ctx.deps.ocr orelse return error.OcrUnavailable;
    var kmin_x: usize = stock_cell_w;
    var kmax_x: usize = 0;
    var kmin_y: usize = stock_cell_h;
    var kmax_y: usize = 0;
    for (0..stock_cell_h) |y| {
        for (0..stock_cell_w) |x| {
            if (!mask[y * stock_cell_w + x]) continue;
            kmin_x = @min(kmin_x, x);
            kmax_x = @max(kmax_x, x);
            kmin_y = @min(kmin_y, y);
            kmax_y = @max(kmax_y, y);
        }
    }
    if (kmin_x > kmax_x or kmin_y > kmax_y) return null;

    // 紧包字形外扩 2px 白边 → 双线性放大 3× → 外加留白，避免最近邻阶梯波纹或过宽长宽比触发 PP-OCR 尾部 '-'。
    const tw: usize = (kmax_x - kmin_x + 1) + 4;
    const th: usize = (kmax_y - kmin_y + 1) + 4;
    const raw_pix = try alloc.alloc(u8, tw * th * 4);
    defer alloc.free(raw_pix);
    @memset(raw_pix, 255);
    for (kmin_y..kmax_y + 1) |y| {
        for (kmin_x..kmax_x + 1) |x| {
            if (!mask[y * stock_cell_w + x]) continue;
            const ox = (x - kmin_x) + 2;
            const oy = (y - kmin_y) + 2;
            const idx = (oy * tw + ox) * 4;
            raw_pix[idx] = 0;
            raw_pix[idx + 1] = 0;
            raw_pix[idx + 2] = 0;
            raw_pix[idx + 3] = 255;
        }
    }
    const tight = vision.RgbaImage{ .width = @intCast(tw), .height = @intCast(th), .pix = raw_pix };
    var scaled = try ctx.resizeImage(&tight, @intCast(tw * stock_scale), @intCast(th * stock_scale));
    defer scaled.deinit(alloc);
    const pad_x: usize = 18;
    const pad_y: usize = 12;
    const cw: usize = scaled.width + pad_x * 2;
    const ch: usize = scaled.height + pad_y * 2;
    const pix = try alloc.alloc(u8, cw * ch * 4);
    defer alloc.free(pix);
    @memset(pix, 255);
    for (0..scaled.height) |sy| {
        const dst_off = ((sy + pad_y) * cw + pad_x) * 4;
        const src_off = sy * scaled.width * 4;
        @memcpy(pix[dst_off .. dst_off + scaled.width * 4], scaled.pix[src_off .. src_off + scaled.width * 4]);
    }
    const canvas = vision.RgbaImage{ .width = @intCast(cw), .height = @intCast(ch), .pix = pix };
    const res = try o.text(alloc, &canvas, .{ .x = 0, .y = 0, .w = @intCast(cw), .h = @intCast(ch) });
    if (parseStrictPositiveInt(res.text)) |v| {
        return .{ .value = v, .raw = @constCast(res.text) };
    }
    const first_raw = res.text;
    defer alloc.free(first_raw);

    // 兜底：偶发极细笔画断裂时改送原始 3× 放大裁剪再试一次（仍严格只收正整数）。
    var crop = try ctx.cropImage(frame, .{ .x = x0, .y = y0, .w = @intCast(stock_cell_w), .h = @intCast(stock_cell_h) });
    defer crop.deinit(alloc);
    var big = try ctx.resizeImage(&crop, @intCast(stock_cell_w * stock_scale), @intCast(stock_cell_h * stock_scale));
    defer big.deinit(alloc);
    const res2 = try o.text(alloc, &big, .{ .x = 0, .y = 0, .w = @intCast(big.width), .h = @intCast(big.height) });
    if (parseStrictPositiveInt(res2.text)) |v2| {
        return .{ .value = v2, .raw = @constCast(res2.text) };
    }
    const combined = try std.fmt.allocPrint(alloc, "{s}|{s}", .{ first_raw, res2.text });
    alloc.free(res2.text);
    return .{ .value = null, .raw = combined };
}

pub fn stockSidebarReadQuery(ctx: *context.Context, reuse_frame: bool, out: *std.ArrayList(u8)) bool {
    const alloc = ctx.deps.allocator;
    if (!reuse_frame and !refreshOk(ctx)) return false;
    const frame = ctx.frame() orelse return false;
    if (!ctx.match("stock/header", stock_header_roi, 0.05).found) {
        out.appendSlice(alloc, "{\"ok\":false,\"error\":\"no_sidebar\",\"total\":0,\"nonzero_cells\":0,\"ocr_cells\":0,\"unreadable\":[],\"rows\":[]}") catch return false;
        return true;
    }
    const tab = detectStockTab(ctx) orelse {
        out.appendSlice(alloc, "{\"ok\":false,\"error\":\"unknown_tab\",\"total\":0,\"nonzero_cells\":0,\"ocr_cells\":0,\"unreadable\":[],\"rows\":[]}") catch return false;
        return true;
    };

    var rows: [8][5]i64 = @splat(@splat(0));
    var total: i64 = 0;
    var nonzero_cells: usize = 0;
    var ocr_cells: usize = 0;
    const Unreadable = struct { row: usize, col: usize, raw: []u8 };
    var unread: std.ArrayList(Unreadable) = .empty;
    defer {
        for (unread.items) |u| alloc.free(u.raw);
        unread.deinit(alloc);
    }

    var mask: [stock_cell_w * stock_cell_h]bool = undefined;
    var clean: [stock_cell_w * stock_cell_h]bool = undefined;
    var visited: [stock_cell_w * stock_cell_h]bool = undefined;
    var comp_pts: [stock_cell_w * stock_cell_h]usize = undefined;
    var queue: [stock_cell_w * stock_cell_h]usize = undefined;
    for (0..8) |r| {
        const y0: i32 = @intFromFloat(@round(287.0 + 54.97 * @as(f64, @floatFromInt(r))));
        for (0..5) |c| {
            const x0: i32 = @intFromFloat(@round(1077.0 + 38.93 * @as(f64, @floatFromInt(c))));
            var strict_hits: usize = 0;
            for (0..stock_cell_h) |dy| {
                const fy = y0 + @as(i32, @intCast(dy));
                for (0..stock_cell_w) |dx| {
                    const fx = x0 + @as(i32, @intCast(dx));
                    const p = frame.pix[(@as(usize, @intCast(fy)) * frame.width + @as(usize, @intCast(fx))) * 4 ..][0..3];
                    const mn = @min(p[0], @min(p[1], p[2]));
                    const mx = @max(p[0], @max(p[1], p[2]));
                    const ptp = mx - mn;
                    const idx = dy * stock_cell_w + dx;
                    const near_white = mn >= 180 and ptp <= 38;
                    if (mn >= 190 and ptp <= 35 and hasDarkNeighbor(frame, fx, fy, 3, 80)) {
                        strict_hits += 1;
                    }
                    mask[idx] = near_white;
                }
            }
            if (strict_hits < 40) continue;

            // 连通域黑描边环过滤：仅保留高 12..19、宽 3..15、贴底线且外环暗像素占比 >=0.55 的数字字形，
            // 彻底剥离紧贴数字左右两侧的芙芙/星芒亮卡画干扰（实测修正 5→15、8→8-、14→74）。
            @memset(&clean, false);
            @memset(&visited, false);
            var kept_comps: usize = 0;
            for (0..stock_cell_h * stock_cell_w) |start| {
                if (!mask[start] or visited[start]) continue;
                var qhead: usize = 0;
                var qtail: usize = 0;
                var comp_len: usize = 0;
                queue[qtail] = start;
                qtail += 1;
                visited[start] = true;
                var min_x: usize = stock_cell_w;
                var max_x: usize = 0;
                var min_y: usize = stock_cell_h;
                var max_y: usize = 0;
                while (qhead < qtail) {
                    const cur = queue[qhead];
                    qhead += 1;
                    comp_pts[comp_len] = cur;
                    comp_len += 1;
                    const cy = cur / stock_cell_w;
                    const cx = cur % stock_cell_w;
                    min_x = @min(min_x, cx);
                    max_x = @max(max_x, cx);
                    min_y = @min(min_y, cy);
                    max_y = @max(max_y, cy);
                    // 4-邻域连通避免数字与卡画对角擦边粘连
                    if (cy > 0) {
                        const ni = cur - stock_cell_w;
                        if (mask[ni] and !visited[ni]) {
                            visited[ni] = true;
                            queue[qtail] = ni;
                            qtail += 1;
                        }
                    }
                    if (cy + 1 < stock_cell_h) {
                        const ni = cur + stock_cell_w;
                        if (mask[ni] and !visited[ni]) {
                            visited[ni] = true;
                            queue[qtail] = ni;
                            qtail += 1;
                        }
                    }
                    if (cx > 0) {
                        const ni = cur - 1;
                        if (mask[ni] and !visited[ni]) {
                            visited[ni] = true;
                            queue[qtail] = ni;
                            qtail += 1;
                        }
                    }
                    if (cx + 1 < stock_cell_w) {
                        const ni = cur + 1;
                        if (mask[ni] and !visited[ni]) {
                            visited[ni] = true;
                            queue[qtail] = ni;
                            qtail += 1;
                        }
                    }
                }
                const bw = max_x - min_x + 1;
                const bh = max_y - min_y + 1;
                // 拒绝触及格左右边界的连通域（卡片边框/亮背景，非居中数字）
                if (min_x == 0 or max_x + 1 == stock_cell_w) continue;
                if (bh < 11 or bh > 19 or bw < 2 or bw > 16 or comp_len < 18 or max_y < 13) continue;

                // 计算 2px 外环暗描边占比（数字四周被纯黑描边包裹；卡画白块仅局部邻黑）
                var ring_seen: [stock_cell_w * stock_cell_h]bool = @splat(false);
                var ring_total: usize = 0;
                var ring_dark: usize = 0;
                for (comp_pts[0..comp_len]) |idx| {
                    const cy: i32 = @intCast(idx / stock_cell_w);
                    const cx: i32 = @intCast(idx % stock_cell_w);
                    var ddy: i32 = -2;
                    while (ddy <= 2) : (ddy += 1) {
                        const ny = cy + ddy;
                        if (ny < 0 or ny >= @as(i32, @intCast(stock_cell_h))) continue;
                        var ddx: i32 = -2;
                        while (ddx <= 2) : (ddx += 1) {
                            const nx = cx + ddx;
                            if (nx < 0 or nx >= @as(i32, @intCast(stock_cell_w))) continue;
                            const nidx: usize = @as(usize, @intCast(ny)) * stock_cell_w + @as(usize, @intCast(nx));
                            if (mask[nidx] or ring_seen[nidx]) continue;
                            ring_seen[nidx] = true;
                            const fx = x0 + nx;
                            const fy = y0 + ny;
                            const p = frame.pix[(@as(usize, @intCast(fy)) * frame.width + @as(usize, @intCast(fx))) * 4 ..][0..3];
                            const lum: u32 = (@as(u32, p[0]) + @as(u32, p[1]) + @as(u32, p[2])) / 3;
                            ring_total += 1;
                            if (lum < 115) ring_dark += 1;
                        }
                    }
                }
                if (ring_total == 0 or ring_dark * 100 < ring_total * 55) continue;
                for (comp_pts[0..comp_len]) |idx| clean[idx] = true;
                kept_comps += 1;
            }
            if (kept_comps == 0) continue;

            nonzero_cells += 1;
            ocr_cells += 1;
            const ocr_res = (ocrStockDigitsIsolated(ctx, alloc, frame, x0, y0, &clean) catch |err| {
                const msg = std.fmt.allocPrint(alloc, "err:{s}", .{@errorName(err)}) catch continue;
                unread.append(alloc, .{ .row = r, .col = c, .raw = msg }) catch alloc.free(msg);
                continue;
            }) orelse continue;
            if (ocr_res.value) |v| {
                alloc.free(ocr_res.raw);
                rows[r][c] = v;
                total += v;
            } else {
                unread.append(alloc, .{ .row = r, .col = c, .raw = ocr_res.raw }) catch alloc.free(ocr_res.raw);
            }
        }
    }

    var aw = std.Io.Writer.Allocating.init(alloc);
    defer aw.deinit();
    const w = &aw.writer;
    const ok = unread.items.len == 0;
    w.print("{{\"ok\":{s},\"tab\":\"{s}\",\"total\":{d},\"nonzero_cells\":{d},\"ocr_cells\":{d},\"unreadable\":[", .{
        if (ok) "true" else "false", tab, total, nonzero_cells, ocr_cells,
    }) catch return false;
    for (unread.items, 0..) |u, ui| {
        if (ui > 0) w.writeAll(",") catch return false;
        w.print("{{\"row\":{d},\"col\":{d},\"raw\":\"", .{ u.row, u.col }) catch return false;
        api.writeJsonStringContent(w, u.raw) catch return false;
        w.writeAll("\"}") catch return false;
    }
    w.writeAll("],\"rows\":[") catch return false;
    for (rows, 0..) |row, ri| {
        if (ri > 0) w.writeAll(",") catch return false;
        w.print("[{d},{d},{d},{d},{d}]", .{ row[0], row[1], row[2], row[3], row[4] }) catch return false;
    }
    w.writeAll("]}") catch return false;
    out.appendSlice(alloc, aw.written()) catch return false;
    return true;
}

test "anchorScore 仅统计非绿幕像素且越界返回 0" {
    const alloc = std.testing.allocator;
    const dx = [_]u16{ 0, 1 };
    const dy = [_]u16{ 0, 1 };
    const r = [_]u8{ 255, 0 };
    const g = [_]u8{ 0, 0 };
    const b = [_]u8{ 0, 255 };
    const a = Anchor{
        .w = 2,
        .h = 2,
        .dx = @constCast(&dx),
        .dy = @constCast(&dy),
        .r = @constCast(&r),
        .g = @constCast(&g),
        .b = @constCast(&b),
        .norm = @sqrt(@as(f64, 255 * 255 + 255 * 255)),
    };
    const pix = try alloc.alloc(u8, 4 * 4 * 4);
    defer alloc.free(pix);
    @memset(pix, 0);
    // 在 (1,1) 放置匹配像素；(2,1) 填满亮绿（被 mask 跳过不应拉低分数）。
    const p00 = (1 * 4 + 1) * 4;
    pix[p00 + 0] = 255;
    pix[p00 + 3] = 255;
    const p10 = (1 * 4 + 2) * 4;
    pix[p10 + 1] = 255;
    pix[p10 + 3] = 255;
    const p11 = (2 * 4 + 2) * 4;
    pix[p11 + 2] = 255;
    pix[p11 + 3] = 255;
    const frame = vision.RgbaImage{ .width = 4, .height = 4, .pix = pix };
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), anchorScore(&a, &frame, 1, 1), 1e-12);
    try std.testing.expectEqual(@as(f64, 0.0), anchorScore(&a, &frame, 3, 1));
    try std.testing.expectEqual(@as(f64, 0.0), anchorScore(&a, &frame, -1, 0));
}
