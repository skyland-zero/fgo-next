//! 御主礼装 / 御主技能 / 技能选项菜单探测（2026-12-15）。
//!
//! 素材与几何参数来自 MaaFgo（AGPL-3.0，来源登记见 games/fgo/templates/SOURCES.md）：
//!   - mystic_codes_cn/masterequip*.png：编队确认页左下角御主礼装图标；
//!   - battle/digits/0..9.png：御主技能 CD 数字（纯绿 #00FF00 背景，须 green_mask）；
//!   - battle/master_skill_open.png：御主技能菜单展开时的蓝色高亮按钮轮廓。
//!
//! 本工程的模板匹配统一为 TM_SQDIFF_NORMED（**分数越低越像**），而 MaaFgo
//! pipeline 使用 CCOEFF_NORMED（越高越像）。因此：
//!   - Context 的阈值参数一律是「允许的最大 SQDIFF 分数」（约 0.12~0.15）；
//!   - 对外返回的 Equipped.score 换算为相似度 confidence = 1 - SQDIFF，
//!     与 MaaFgo 日志口径一致（越高越像，命中阈值 >= 0.88）。
//!
//! 线索：御主礼装图标 / 数字模板在 MaaFgo 中有两套掩码来源——
//! alpha 通道（masterequip*.png）或纯绿背景（digits、御主技能开启），
//! 后者不能靠 TemplateStore 的 alpha 掩码，必须在本地重建 mask。

const std = @import("std");
const context = @import("neo_fgo").context;
const detect_mod = @import("detect.zig");
const battlemeta = @import("battlemeta.zig");
const vision = @import("neo_fgo").vision;

const Rect = vision.Rect;

// ---- 编队确认页御主礼装 ----

/// MaaFgo `agent/custom/mystic_code.py` TEAM_ROI（1280x720）。
pub const team_roi = Rect{ .x = 10, .y = 640, .w = 85, .h = 80 };

/// MaaFgo 编队页图标缩放档位（源图标尺寸 × factor）。
const team_scales = [_]f64{ 0.370, 0.375, 0.380 };

/// 王室品牌女款在编队页的小图比常规取整尺寸小一像素（MaaFgo TEAM_EXTRA_AREA_SIZES）。
const equip_extra_area_icon = "masterequip00062";
const equip_extra_area_size = struct { w: u32 = 49, h: u32 = 53 }{};

/// 命中的最低相似度（等价 SQDIFF <= 0.12）。MaaFgo 阈值 0.90 在
/// 本工程按 alpha mask + CUBIC 缩放会略宽松，故保留 0.88 下限。
pub const equip_min_similarity: f64 = 0.88;
/// 高置信相似度，仅用于日志提示，不影响是否返回。
pub const equip_strong_similarity: f64 = 0.90;

pub const Equipped = struct {
    id: i32,
    /// 相似度 = 1 - TM_SQDIFF_NORMED，越高越像（>= equip_min_similarity 才返回）。
    score: f64,
};

/// 在编队确认页左下角识别当前御主礼装。识别失败/模板缺失返回 null（不猜测）。
/// detect 暂未使用，保留接口便于后续按界面/活动过滤。
pub fn detectEquipped(ctx: *context.Context, detect: *detect_mod.Detect) ?Equipped {
    _ = detect;
    if (ctx.frame() == null) return null;
    if (ctx.ocvReady() == null) return null;

    const rows = battlemeta.getMysticCodes();
    if (rows.len == 0) {
        ctx.techLog("warn", "御主礼装识别：礼装表加载失败");
        return null;
    }
    const store = ctx.deps.templates orelse return null;

    cache_lock.lock();
    defer cache_lock.unlock();
    ensureCacheStoreLocked(store);
    if (!equip_cache_ready) {
        buildEquipCacheLocked(ctx, rows);
        equip_cache_ready = true;
    }

    var best_id: i32 = 0;
    var best_name: []const u8 = "";
    var best_icon: []const u8 = "";
    var best_raw: f64 = std.math.inf(f64);
    var any_icon = false;

    for (equip_cache.items) |*ce| {
        any_icon = true;
        const score = ctx.matchScoreTemplate(&ce.tmpl, team_roi);
        if (!std.math.isFinite(score)) continue;
        if (score < best_raw) {
            best_raw = score;
            best_id = ce.id;
            best_name = ce.name;
            best_icon = ce.icon;
        }
    }

    if (!any_icon) {
        ctx.techLog("warn", "御主礼装识别：mystic_codes 模板不可用");
        return null;
    }
    if (!std.math.isFinite(best_raw)) {
        ctx.log("debug", "御主礼装识别：无有效匹配分数");
        return null;
    }

    const similarity = similarityFromScore(best_raw);
    if (similarity < equip_min_similarity) {
        ctx.techLogf("info", "御主礼装识别失败：最高相似度={d:.4} < {d:.2} (id={d} {s} icon={s})", .{
            similarity, equip_min_similarity, best_id, best_name, best_icon,
        });
        return null;
    }
    if (similarity < equip_strong_similarity) {
        ctx.logf("debug", "御主礼装识别低置信：id={d} {s} confidence={d:.4}（实机可复核）", .{
            best_id, best_name, similarity,
        });
    } else {
        ctx.logf("debug", "御主礼装识别：id={d} {s} confidence={d:.4} ({s})", .{
            best_id, best_name, similarity, best_icon,
        });
    }
    return .{ .id = best_id, .score = similarity };
}

const Size = struct { w: u32, h: u32 };

const IconSizes = struct {
    items: [4]Size = undefined,
    len: usize = 0,
};

fn iconSizes(src: *const vision.RgbaImage, icon_name: []const u8) IconSizes {
    var out = IconSizes{};
    for (team_scales) |factor| {
        const wf = @round(@as(f64, @floatFromInt(src.width)) * factor);
        const hf = @round(@as(f64, @floatFromInt(src.height)) * factor);
        const w: u32 = @intFromFloat(@max(wf, 1.0));
        const h: u32 = @intFromFloat(@max(hf, 1.0));
        addSize(&out, .{ .w = w, .h = h });
    }
    if (isExtraAreaIcon(icon_name)) {
        addSize(&out, .{ .w = equip_extra_area_size.w, .h = equip_extra_area_size.h });
    }
    return out;
}

fn addSize(out: *IconSizes, size: Size) void {
    for (out.items[0..out.len]) |it| {
        if (it.w == size.w and it.h == size.h) return;
    }
    if (out.len >= out.items.len) return;
    out.items[out.len] = size;
    out.len += 1;
}

// ---- 战斗御主技能 ----

/// 御主技能 1..3 的 CD 数字 ROI（MaaFgo 自动战斗_感知.json，1280x720）。
const master_cd_rois = [_]Rect{
    .{ .x = 901, .y = 315, .w = 46, .h = 38 },
    .{ .x = 991, .y = 312, .w = 45, .h = 38 },
    .{ .x = 1078, .y = 312, .w = 46, .h = 38 },
};

/// 数字模板命中阈值：SQDIFF_NORMED 越低越像（MaaFgo CCOEFF 0.82 的本工程换算，
/// 用户建议 0.15；实机按 CD 数字亮度/字体抗锯齿复核）。
pub const digit_match_threshold: f64 = 0.15;

const digit_template_names = [_][]const u8{
    "battle/digits/0", "battle/digits/1", "battle/digits/2", "battle/digits/3", "battle/digits/4",
    "battle/digits/5", "battle/digits/6", "battle/digits/7", "battle/digits/8", "battle/digits/9",
};

/// 御主技能 skill_index（0..2）是否在冷却：ROI 内命中任一数字模板 -> true；
/// 全部未命中 -> false（菜单已展开时视为可用）。模板缺失/无帧/无 OpenCV 时 null（未知）。
pub fn isMasterSkillOnCooldown(ctx: *context.Context, skill_index: usize) ?bool {
    if (skill_index >= master_cd_rois.len) return null;
    if (ctx.frame() == null) return null;
    if (ctx.ocvReady() == null) return null;
    const store = ctx.deps.templates orelse return null;

    cache_lock.lock();
    defer cache_lock.unlock();
    ensureCacheStoreLocked(store);
    if (!digits_cache_ready) {
        digits_cache_len = 0;
        for (digit_template_names, 0..) |name, i| {
            var tmpl = loadGreenMaskedPrepared(ctx, name) orelse {
                clearDigitsCacheLocked();
                return null;
            };
            _ = &tmpl;
            digits_cache[i] = tmpl;
            digits_cache_len = i + 1;
        }
        digits_cache_ready = true;
    }

    const roi = master_cd_rois[skill_index];
    var best: f64 = std.math.inf(f64);
    for (&digits_cache) |*tmpl| {
        const score = ctx.matchScoreTemplate(tmpl, roi);
        if (!std.math.isFinite(score)) continue;
        if (score < best) best = score;
        if (score < digit_match_threshold) {
            ctx.logf("debug", "御主技能{d} 冷却中：CD 数字 score={d:.4} < {d:.2}", .{
                skill_index + 1, score, digit_match_threshold,
            });
            return true;
        }
    }
    if (!std.math.isFinite(best)) return null;
    ctx.logf("debug", "御主技能{d} 未见 CD 数字：best score={d:.4} >= {d:.2}", .{
        skill_index + 1, best, digit_match_threshold,
    });
    return false;
}

/// 御主技能菜单按钮 ROI：MaaFgo 点击中心约 (1191,311)/(1200,317)，
/// 模板 140x135，取足够覆盖两种坐标的大搜索框（不是点击坐标）。
const master_skill_menu_roi = Rect{ .x = 1090, .y = 210, .w = 190, .h = 190 };
const master_skill_open_template = "battle/master_skill_open";
/// 菜单展开态模板阈值（SQDIFF max；MaaFgo CCOEFF 0.8+ 的保守换算）。
pub const master_menu_threshold: f64 = 0.15;

/// 御主技能菜单是否展开（展开态高亮蓝框按钮匹配 + 展开面板三枚技能图标边框特征）。
///
/// 依据：MaaFgo `assets/resource/cn/image/御主技能开启.png`（逐字节复制为
/// `battle/master_skill_open.png`）为展开态高亮按钮；纯绿背景按 green_mask 语义匹配。
/// 实机展开时按钮蓝框有呼吸动画，单模板分数会在 0.005~0.17 间波动，收起态约 0.19~0.28，
/// 阈值 0.15 会误判呼吸帧；因此叠加布局特征：展开面板三枚技能图标顶部/底部白色边框
/// 位于固定行（实测展开 0.72~0.83，收起/其他界面各槽 ≤0.32 且上下不同时成立；
/// 必须三枚槽位同时命中，避免技能选目标/战斗特效帧偶发 1~2 槽误命中）。
/// 无帧 -> null（未知）；展开特征或模板命中 -> true；均未命中 -> false。
pub fn masterMenuScore(ctx: *context.Context) ?f64 {
    if (ctx.frame() == null) return null;
    if (ctx.ocvReady() == null) return null;
    const store = ctx.deps.templates orelse return null;

    cache_lock.lock();
    defer cache_lock.unlock();
    ensureCacheStoreLocked(store);
    if (menu_open_cache == null) {
        menu_open_cache = loadGreenMaskedPrepared(ctx, master_skill_open_template) orelse return null;
    }
    const score = ctx.matchScoreTemplate(&menu_open_cache.?, master_skill_menu_roi);
    if (!std.math.isFinite(score)) return null;
    return score;
}

/// 三枚御主技能图标外侧白色/浅灰边框的 x 跨度（1280x720；左右端点均为闭区间）。
const master_skill_icon_top_y = struct { y0: i32 = 277, y1: i32 = 279 }{};
const master_skill_icon_bottom_y = struct { y0: i32 = 345, y1: i32 = 346 }{};
const master_skill_icon_spans = [_][2]i32{
    .{ 873, 940 },
    .{ 962, 1028 },
    .{ 1051, 1117 },
};

fn lightNeutralFraction(img: *const vision.RgbaImage, x0: i32, x1: i32, y0: i32, y1: i32) f64 {
    var total: usize = 0;
    var hit: usize = 0;
    var y: i32 = y0;
    while (y <= y1) : (y += 1) {
        if (y < 0 or y >= @as(i32, @intCast(img.height))) continue;
        var x: i32 = x0;
        while (x <= x1) : (x += 1) {
            if (x < 0 or x >= @as(i32, @intCast(img.width))) continue;
            const i: usize = (@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4;
            const r: i32 = img.pix[i];
            const g: i32 = img.pix[i + 1];
            const b: i32 = img.pix[i + 2];
            const mn = @min(r, @min(g, b));
            const mx = @max(r, @max(g, b));
            if (mn >= 130 and (mx - mn) <= 80) hit += 1;
            total += 1;
        }
    }
    if (total == 0) return 0;
    return @as(f64, @floatFromInt(hit)) / @as(f64, @floatFromInt(total));
}

fn masterSkillIconFramesPresent(img: *const vision.RgbaImage) usize {
    var count: usize = 0;
    for (master_skill_icon_spans) |span| {
        const top = lightNeutralFraction(img, span[0], span[1], master_skill_icon_top_y.y0, master_skill_icon_top_y.y1);
        const bottom = lightNeutralFraction(img, span[0], span[1], master_skill_icon_bottom_y.y0, master_skill_icon_bottom_y.y1);
        if (top >= 0.55 and bottom >= 0.50) count += 1;
    }
    return count;
}

pub fn detectMasterMenuOpen(ctx: *context.Context) ?bool {
    const img = ctx.frame() orelse return null;
    const score_opt = masterMenuScore(ctx);
    if (score_opt == null and ctx.ocvReady() == null and ctx.deps.templates == null) return null;
    const frames = masterSkillIconFramesPresent(img);
    const open = frames >= 3 or (score_opt != null and score_opt.? < master_menu_threshold);
    if (score_opt) |score| {
        ctx.logf("debug", "御主技能菜单探测：score={d:.4} frames={d} threshold={d:.2} open={}", .{
            score, frames, master_menu_threshold, open,
        });
    } else {
        ctx.logf("debug", "御主技能菜单探测：score=n/a frames={d} threshold={d:.2} open={}", .{
            frames, master_menu_threshold, open,
        });
    }
    return open;
}

// ---- 技能选项菜单（多选/宝具类型等） ----

const option_menu_roi = Rect{ .x = 200, .y = 130, .w = 880, .h = 130 };

/// 选项菜单标题/正文关键词（国服简中、繁中、日服）。
/// 普通「请选择目标」也可能命中「请选择」，主代理仍会结合目标选择状态复核。
pub const option_menu_keywords = [_][]const u8{
    "变更为何种类型",
    "變更為何種類型",
    "请选择",
    "請選擇",
    "選択してください",
    "选择要获得",
    "选择效果",
    "宝具类型",
    "宝具类型选择",
};

pub fn containsOptionMenuKeyword(text: []const u8) bool {
    for (option_menu_keywords) |keyword| {
        if (std.mem.indexOf(u8, text, keyword) != null) return true;
    }
    return false;
}

/// OCR 顶部区域判断技能选项菜单是否展开。OCR 不可用/失败时 false。
pub fn isSkillOptionMenuOpen(ctx: *context.Context) bool {
    const text = ctx.ocrText(option_menu_roi) catch return false;
    defer if (text.len > 0) ctx.deps.allocator.free(text);
    return containsOptionMenuKeyword(text);
}

// ---- 模板名与绿幕工具 ----

/// TemplateStore.load/loadImage 会自动补 ".png"；battlemeta 的图标名可能带
/// ".png"（MaaFgo 目录写法），必须先去掉后缀，否则会找成 "xxx.png.png"。
fn stripPngSuffix(name: []const u8) []const u8 {
    if (name.len >= 4 and std.ascii.eqlIgnoreCase(name[name.len - 4 ..], ".png")) {
        return name[0 .. name.len - 4];
    }
    return name;
}

fn baseName(name: []const u8) []const u8 {
    var i = name.len;
    while (i > 0) : (i -= 1) {
        const c = name[i - 1];
        if (c == '/' or c == '\\') return name[i..];
    }
    return name;
}

inline fn isGreenScreen(p: []const u8) bool {
    // MaaFramework green_mask 的精确色是 BGR (0,255,0)，即 RGB #00FF00；
    // 允许解码/压缩带来的极小偏差。
    return p[1] >= 250 and p[0] <= 5 and p[2] <= 5;
}

const cache_alloc = std.heap.smp_allocator;

const SpinLock = struct {
    flag: std.atomic.Value(u8) = .init(0),
    fn lock(self: *SpinLock) void {
        while (self.flag.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
            std.atomic.spinLoopHint();
        }
    }
    fn unlock(self: *SpinLock) void {
        self.flag.store(0, .release);
    }
};

const EquipTmplEntry = struct {
    id: i32,
    name: []const u8,
    icon: []const u8,
    tmpl: vision.Template,
};

var cache_lock = SpinLock{};
var cached_store: usize = 0;
var cached_epoch: u64 = 0;
var digits_cache: [digit_template_names.len]vision.Template = undefined;
var digits_cache_len: usize = 0;
var digits_cache_ready = false;
var menu_open_cache: ?vision.Template = null;
var equip_cache: std.ArrayList(EquipTmplEntry) = .empty;
var equip_cache_ready = false;

fn clearDigitsCacheLocked() void {
    for (digits_cache[0..digits_cache_len]) |*t| vision.deinitTemplate(cache_alloc, t);
    digits_cache_len = 0;
    digits_cache_ready = false;
}

fn clearEquipCacheLocked() void {
    for (equip_cache.items) |*ce| {
        vision.deinitTemplate(cache_alloc, &ce.tmpl);
        cache_alloc.free(ce.icon);
    }
    equip_cache.clearRetainingCapacity();
    equip_cache_ready = false;
}

fn ensureCacheStoreLocked(store: *const @import("neo_fgo").templates.TemplateStore) void {
    const ptr = @intFromPtr(store);
    const ep = store.evictionEpoch();
    if (cached_store == ptr and cached_epoch == ep) return;
    clearDigitsCacheLocked();
    if (menu_open_cache) |*t| {
        vision.deinitTemplate(cache_alloc, t);
        menu_open_cache = null;
    }
    clearEquipCacheLocked();
    cached_store = ptr;
    cached_epoch = ep;
}

fn prepareWithCacheAlloc(ctx: *context.Context, tmpl: *vision.Template) void {
    if (ctx.ocvReady()) |m| {
        tmpl.raw_pinned = true;
        m.prepareTemplate(tmpl);
        if (tmpl.prepared != null) vision.dropTemplateRaw(cache_alloc, tmpl);
    }
}

fn buildEquipCacheLocked(ctx: *context.Context, rows: []const battlemeta.MysticCodeMeta) void {
    const store = ctx.deps.templates orelse return;
    var loader = @import("neo_fgo").templates.TemplateStore.BatchLoader.init(store);
    defer loader.deinit();
    for (rows) |row| {
        const icons = [_][]const u8{ row.male_icon, row.female_icon };
        for (icons) |icon_name_raw| {
            if (icon_name_raw.len == 0) continue;
            const icon_name = stripPngSuffix(icon_name_raw);
            var src = loader.loadImageAlloc(ctx.deps.allocator, icon_name) catch continue;
            defer src.deinit(ctx.deps.allocator);
            const sizes = iconSizes(&src, icon_name);
            for (sizes.items[0..sizes.len]) |size| {
                if (size.w == 0 or size.h == 0) continue;
                if (size.w > @as(u32, @intCast(team_roi.w)) or size.h > @as(u32, @intCast(team_roi.h))) continue;
                var small = ctx.resizeImage(&src, size.w, size.h) catch continue;
                defer small.deinit(ctx.deps.allocator);
                var tmpl = makeErodedEquipTemplate(cache_alloc, &small, 0) catch
                    vision.makeTemplate(cache_alloc, &small, "") catch continue;
                prepareWithCacheAlloc(ctx, &tmpl);
                const icon_dup = cache_alloc.dupe(u8, icon_name) catch {
                    vision.deinitTemplate(cache_alloc, &tmpl);
                    continue;
                };
                equip_cache.append(cache_alloc, .{
                    .id = row.id,
                    .name = row.name,
                    .icon = icon_dup,
                    .tmpl = tmpl,
                }) catch {
                    cache_alloc.free(icon_dup);
                    vision.deinitTemplate(cache_alloc, &tmpl);
                };
            }
        }
    }
}

/// 编队页「变更配置」按钮 ROI（确认页锚点）、御主礼装选择页「技能 1」标记、选中大图、横向列表与返回键。
pub const confirm_btn_roi = Rect{ .x = 160, .y = 640, .w = 125, .h = 75 };
pub const select_anchor_roi = Rect{ .x = 620, .y = 345, .w = 150, .h = 70 };
pub const selected_roi = Rect{ .x = 594, .y = 160, .w = 154, .h = 154 };
pub const list_roi = Rect{ .x = 552, .y = 611, .w = 662, .h = 80 };
const back_roi = Rect{ .x = 0, .y = 0, .w = 300, .h = 140 };
const selected_scales = [_]f64{ 0.99, 1.00, 1.01 };
const list_scales = [_]f64{ 0.495, 0.500, 0.505 };
const select_anchor_threshold: f64 = 0.14;
const switch_max_pages: usize = 10;
const switch_icon_max_sqdiff: f64 = 0.14;

/// 判断当前是否在编队确认页（通过「变更配置」按钮锚点）。
/// 判断当前是否在队伍确认页（供御主礼装切换与编队缓存前置校验复用）。
pub fn onConfirmPage(ctx: *context.Context) bool {
    return ctx.match("bond_fill/config_change", confirm_btn_roi, 0.08).found;
}

/// 判断当前是否在御主礼装选择页（通过「技能 1」标签模板）。
pub fn onSelectPage(ctx: *context.Context) bool {
    return ctx.match("mystic_codes/选择界面", select_anchor_roi, select_anchor_threshold).found;
}

const IconHit = struct {
    found: bool = false,
    score: f64 = std.math.inf(f64),
    x: i32 = 0,
    y: i32 = 0,
};

/// 临时构建单件御主礼装多缩放模板（选中大图或底部轮播列表）并在指定 ROI 匹配。
fn matchTargetIcons(
    ctx: *context.Context,
    row: *const battlemeta.MysticCodeMeta,
    roi: Rect,
    scales: []const f64,
    mask_bottom_px: u32,
) IconHit {
    var best = IconHit{};
    const icons = [_][]const u8{ row.male_icon, row.female_icon };
    for (icons) |icon_raw| {
        if (icon_raw.len == 0) continue;
        const icon_name = stripPngSuffix(icon_raw);
        var src = ctx.templateImage(icon_name) catch continue;
        defer src.deinit(ctx.deps.allocator);
        for (scales) |factor| {
            const w: u32 = @intFromFloat(@max(@round(@as(f64, @floatFromInt(src.width)) * factor), 1.0));
            const h: u32 = @intFromFloat(@max(@round(@as(f64, @floatFromInt(src.height)) * factor), 1.0));
            if (w > @as(u32, @intCast(roi.w)) or h > @as(u32, @intCast(roi.h))) continue;
            var small = ctx.resizeImage(&src, w, h) catch continue;
            defer small.deinit(ctx.deps.allocator);
            var tmpl = makeErodedEquipTemplate(ctx.deps.allocator, &small, mask_bottom_px) catch continue;
            defer vision.deinitTemplate(ctx.deps.allocator, &tmpl);
            const info = ctx.matchInfoTemplate(&tmpl, roi, switch_icon_max_sqdiff);
            if (!std.math.isFinite(info.score)) continue;
            if (info.score < best.score) {
                best = .{
                    .found = info.score <= switch_icon_max_sqdiff,
                    .score = info.score,
                    .x = info.hit.x,
                    .y = info.hit.y,
                };
            }
        }
    }
    return best;
}

fn stableTargetMatch(
    ctx: *context.Context,
    row: *const battlemeta.MysticCodeMeta,
    roi: Rect,
    scales: []const f64,
    mask_bottom_px: u32,
    max_checks: usize,
) IconHit {
    var last: ?IconHit = null;
    for (0..max_checks) |_| {
        if (ctx.isCancelled()) return .{};
        _ = ctx.refresh() catch return .{};
        const cur = matchTargetIcons(ctx, row, roi, scales, mask_bottom_px);
        if (cur.found) {
            if (last) |prev| {
                if (@abs(cur.x - prev.x) <= 6 and @abs(cur.y - prev.y) <= 6) return cur;
            }
            last = cur;
        } else {
            last = null;
        }
        _ = ctx.sleepMs(240);
    }
    return .{};
}

fn returnFromSelectPage(ctx: *context.Context) bool {
    for (0..4) |_| {
        if (ctx.isCancelled()) return false;
        _ = ctx.refresh() catch return false;
        if (onConfirmPage(ctx)) return true;
        if (onSelectPage(ctx)) {
            const bh = ctx.match("summon/back", back_roi, 0.08);
            if (bh.found) {
                const n = vision.toNormalized(bh.x, bh.y);
                ctx.tap(n.x, n.y) catch {};
            } else {
                ctx.key(111) catch {};
            }
            _ = ctx.sleepMs(900);
            continue;
        }
        _ = ctx.sleepMs(400);
    }
    _ = ctx.refresh() catch return false;
    return onConfirmPage(ctx);
}

/// 在编队确认页将御主服装切换为 target_id（0 表示不指定，直接返回 true）。
/// 所有点击均基于已识别的 ROI/模板命中中心；任何步骤失败都会尽力返回编队确认页并返回 false（fail-safe）。
pub fn ensureEquipped(ctx: *context.Context, detect: *detect_mod.Detect, target_id: i32) bool {
    if (target_id <= 0) return true;
    const row = battlemeta.lookupMysticCode(target_id) orelse {
        ctx.logf("warn", "御主服装自动切换跳过：礼装表中不存在 ID {d}", .{target_id});
        return false;
    };
    _ = ctx.refresh() catch return false;
    if (!onConfirmPage(ctx)) {
        ctx.logf("warn", "御主服装自动切换跳过：当前不在编队确认页（目标「{s}」）", .{row.name});
        return false;
    }
    if (detectEquipped(ctx, detect)) |cur| {
        if (cur.id == target_id) {
            ctx.techLogf("info", "御主服装已匹配：「{s}」({d})", .{ row.name, target_id });
            return true;
        }
        ctx.logf("info", "御主服装不一致（当前 {d} -> 目标「{s}」{d}），尝试自动切换", .{ cur.id, row.name, target_id });
    } else {
        ctx.logf("info", "未识别当前御主服装，尝试切换为「{s}」({d})", .{ row.name, target_id });
    }

    // 确认页已通过 config_change 锚点验证，点击左下角御主礼装槽中心打开选择界面。
    const entry_c = team_roi.center();
    const entry_n = vision.toNormalized(entry_c.x, entry_c.y);
    ctx.tap(entry_n.x, entry_n.y) catch return false;
    _ = ctx.sleepMs(900);

    var opened = false;
    for (0..4) |_| {
        if (ctx.isCancelled()) return false;
        _ = ctx.refresh() catch return false;
        if (onSelectPage(ctx)) {
            opened = true;
            break;
        }
        _ = ctx.sleepMs(350);
    }
    if (!opened) {
        ctx.logf("warn", "未能确认打开御主礼装选择界面（目标「{s}」），保留现场", .{row.name});
        return false;
    }

    // 先检查上方当前选中大图是否已是目标（防止误判）。
    var chosen = stableTargetMatch(ctx, row, selected_roi, &selected_scales, 0, 2).found;
    if (!chosen) {
        for (0..switch_max_pages) |page| {
            if (ctx.isCancelled()) {
                _ = returnFromSelectPage(ctx);
                return false;
            }
            const hit = stableTargetMatch(ctx, row, list_roi, &list_scales, 16, 2);
            if (hit.found) {
                const n = vision.toNormalized(hit.x, hit.y);
                ctx.tap(n.x, n.y) catch break;
                _ = ctx.sleepMs(650);
                if (stableTargetMatch(ctx, row, selected_roi, &selected_scales, 0, 6).found) {
                    chosen = true;
                    break;
                }
                ctx.logf("warn", "御主礼装点击后选中大图复核未通过：「{s}」", .{row.name});
                break;
            }
            if (page + 1 < switch_max_pages) {
                // 仅在确认页标记仍存在时于轮播栏内左滑。
                if (!onSelectPage(ctx)) break;
                const s = vision.toNormalized(1135, 651);
                const e = vision.toNormalized(690, 651);
                ctx.swipeHold(s.x, s.y, e.x, e.y, 480, 100) catch break;
                _ = ctx.sleepMs(600);
            }
        }
    }

    const back_ok = returnFromSelectPage(ctx);
    if (!chosen) {
        ctx.logf("warn", "未在列表中找到或确认御主礼装「{s}」({d})，请确认账号已持有", .{ row.name, target_id });
        return false;
    }
    if (!back_ok) {
        ctx.logf("warn", "御主礼装「{s}」更换后未确认返回编队确认页", .{row.name});
        return false;
    }
    for (0..5) |_| {
        if (ctx.isCancelled()) return false;
        _ = ctx.refresh() catch return false;
        if (detectEquipped(ctx, detect)) |final_eq| {
            if (final_eq.id == target_id) {
                ctx.logf("info", "御主服装已自动切换并复核：「{s}」({d})", .{ row.name, target_id });
                return true;
            }
        }
        _ = ctx.sleepMs(300);
    }
    ctx.logf("warn", "御主服装返回编队确认页后最终复核未通过：「{s}」({d})", .{ row.name, target_id });
    return false;
}

/// 构建编队确认页御主礼装模板：将 alpha 通道向内腐蚀 1px（仅保留自身与 4 邻域均 alpha>220 的内部像素），
/// 去除亮白圆环背景与深色衣袖边缘的抗锯齿混色对 SQDIFF_NORMED 的严重干扰（实测极地用制服 0.253 → 0.064）。
/// mask_bottom_px > 0 时额外屏蔽底部区域（用于列表页排除 Lv 等级数字叠层）。
fn makeErodedEquipTemplate(alloc: std.mem.Allocator, img: *const vision.RgbaImage, mask_bottom_px: u32) !vision.Template {
    if (img.width == 0 or img.height == 0) return error.EmptyMask;
    const w: usize = img.width;
    const h: usize = img.height;
    const n: usize = w * h;
    const rgb = try alloc.alloc(u8, n * 3);
    errdefer alloc.free(rgb);
    const mask = try alloc.alloc(u8, n);
    errdefer alloc.free(mask);

    const active_h: usize = if (mask_bottom_px < h) h - mask_bottom_px else 0;
    var opaque_n: usize = 0;
    const a_th: u8 = 220;
    for (0..h) |y| {
        for (0..w) |x| {
            const i = y * w + x;
            const p = img.pix[i * 4 ..][0..4];
            rgb[i * 3] = p[0];
            rgb[i * 3 + 1] = p[1];
            rgb[i * 3 + 2] = p[2];
            const inside = y < active_h and x > 0 and y > 0 and x + 1 < w and y + 1 < h and
                p[3] > a_th and
                img.pix[(i - 1) * 4 + 3] > a_th and
                img.pix[(i + 1) * 4 + 3] > a_th and
                img.pix[(i - w) * 4 + 3] > a_th and
                img.pix[(i + w) * 4 + 3] > a_th;
            if (inside) {
                mask[i] = 255;
                opaque_n += 1;
            } else {
                mask[i] = 0;
            }
        }
    }
    if (opaque_n == 0) return error.EmptyMask;
    return vision.Template{
        .name = "",
        .width = img.width,
        .height = img.height,
        .rgb = rgb,
        .mask = mask,
    };
}

fn loadGreenMaskedPrepared(ctx: *context.Context, name: []const u8) ?vision.Template {
    var img = ctx.templateImage(name) catch return null;
    defer img.deinit(ctx.deps.allocator);
    var tmpl = buildGreenMaskedTemplate(cache_alloc, &img) catch return null;
    prepareWithCacheAlloc(ctx, &tmpl);
    return tmpl;
}

fn similarityFromScore(sqdiff: f64) f64 {
    return std.math.clamp(1.0 - sqdiff, 0.0, 1.0);
}

fn isExtraAreaIcon(icon_name: []const u8) bool {
    const stem = stripPngSuffix(baseName(icon_name));
    return std.mem.eql(u8, stem, equip_extra_area_icon);
}

/// 加载带纯绿背景的模板（digits / master_skill_open），把纯绿像素从 mask 中剔除。
/// 返回的 Template 由调用方 vision.deinitTemplate 释放。
fn buildGreenMaskedTemplate(alloc: std.mem.Allocator, img: *const vision.RgbaImage) !vision.Template {
    if (img.width == 0 or img.height == 0) return error.EmptyMask;
    const n: usize = @as(usize, img.width) * img.height;
    const rgb = try alloc.alloc(u8, n * 3);
    errdefer alloc.free(rgb);
    const mask = try alloc.alloc(u8, n);
    errdefer alloc.free(mask);

    var masked: usize = 0;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const p = img.pix[i * 4 ..][0..4];
        const green = isGreenScreen(p);
        rgb[i * 3] = p[0];
        rgb[i * 3 + 1] = p[1];
        rgb[i * 3 + 2] = p[2];
        if (green) {
            mask[i] = 0;
        } else {
            mask[i] = 255;
            masked += 1;
        }
    }
    if (masked == 0) return error.EmptyMask;

    return vision.Template{
        .name = "",
        .width = img.width,
        .height = img.height,
        .rgb = rgb,
        .mask = mask,
    };
}

// ---- 不依赖设备的测试 ----

test "containsOptionMenuKeyword 命中选项菜单关键词" {
    try std.testing.expect(containsOptionMenuKeyword("请选择宝具类型"));
    try std.testing.expect(containsOptionMenuKeyword("技能强化：选择效果"));
    try std.testing.expect(containsOptionMenuKeyword("请选择要获得的技能"));
    try std.testing.expect(containsOptionMenuKeyword("变更为何种类型"));
    try std.testing.expect(containsOptionMenuKeyword("スキルを選択してください"));
    try std.testing.expect(containsOptionMenuKeyword("請選擇"));
}

test "containsOptionMenuKeyword 不误判普通战斗文本" {
    try std.testing.expect(!containsOptionMenuKeyword(""));
    try std.testing.expect(!containsOptionMenuKeyword("战斗开始"));
    try std.testing.expect(!containsOptionMenuKeyword("Buster Arts Quick"));
    try std.testing.expect(!containsOptionMenuKeyword("己方全体攻击力提升"));
}

test "礼装图标名去扩展名与特殊尺寸判断" {
    try std.testing.expectEqualStrings("mystic_codes_cn/masterequip00001", stripPngSuffix("mystic_codes_cn/masterequip00001.png"));
    try std.testing.expectEqualStrings("mystic_codes_cn/masterequip00001", stripPngSuffix("mystic_codes_cn/masterequip00001"));
    try std.testing.expect(isExtraAreaIcon("mystic_codes_cn/masterequip00062.png"));
    try std.testing.expect(!isExtraAreaIcon("mystic_codes_cn/masterequip00061.png"));
}
