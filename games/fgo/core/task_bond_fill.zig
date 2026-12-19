//! 自动补齐从者礼装（bond-fill）：MaaFgo `当前编队羁绊补齐.json` +
//! `current_bond_completion_action.py` / `bond_completion_action.py` 的**最小闭环**。
//!
//! 入口约定与 MaaFgo 一致：用户须已停在**编队确认页**，本任务从「配置变更」
//! 进入编辑页，只填真正的空位（默认不卸下/替换已有从者与礼装），复核 COST
//! 后提交「编队决定」。任何一步没有识别证据即放弃变更并回确认页（fail-closed）。
//!
//! 与 MaaFgo 的差异（真机校准前的能力边界，均在日志中说明）：
//!   - 不做 NarrowFigures 全量编队身份识别：已有从者按「非空槽」锁定，不去识别是谁；
//!     空槽补人复用 `servant_face` 模板 + 本地库存白名单。
//!   - 不做 bond_matcher 的联合束搜索：候选按「羁绊礼装优先 + 星级 + 图鉴号」排序，
//!     属于 MaaFgo 评分模型的保守近似；`bond_base` 暂不使用。
//!   - `replace_existing=true` 时仅允许卸下并重配**已有礼装**（从者仍不替换），
//!     与 MaaFgo `modify_all_equips` 的「助战/冠位礼装不动」一致。

const std = @import("std");
const context = @import("fgo_next").context;
const list_scale = @import("list_scale.zig");
const vision = @import("fgo_next").vision;
const tables = @import("tables.zig");
const task_farm = @import("task_farm.zig");
const formation_ui = @import("formation_ui.zig");
const servant_face = @import("servant_face.zig");
const servant_engine = @import("servant_engine.zig");

pub const task_id = "bond-fill";

const Rect = vision.Rect;
const th: f64 = 0.14;
const face_th: f64 = 0.20;
const equip_th: f64 = 0.12;
const full = Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 };
const list_roi = Rect{ .x = 70, .y = 165, .w = 1160, .h = 530 };
const equip_list_roi = Rect{ .x = 70, .y = 355, .w = 1160, .h = 340 };
const cost_roi = Rect{ .x = 915, .y = 671, .w = 154, .h = 43 };
const filter_toggle = Rect{ .x = 972, .y = 122, .w = 19, .h = 10 };
const filter_panel_top = Rect{ .x = 1135, .y = 99, .w = 1, .h = 1 };
const activity_chip = Rect{ .x = 753, .y = 118, .w = 44, .h = 17 };
const filter_all_roi = Rect{ .x = 624, .y = 80, .w = 276, .h = 85 };
const category_roi = Rect{ .x = 108, .y = 28, .w = 433, .h = 617 };
const zoom_button = Rect{ .x = 19, .y = 670, .w = 11, .h = 10 };
const list_reset = Rect{ .x = 1231, .y = 186, .w = 21, .h = 6 };

/// MaaFgo formation_action.py SLOT_ROIS / EQUIP_TEAM_ROIS（1280×720）。
const slot_x = [_]i32{ 41, 241, 440, 654, 854, 1055 };
const servant_slots = [_]Rect{
    .{ .x = 41, .y = 160, .w = 187, .h = 276 },
    .{ .x = 241, .y = 160, .w = 187, .h = 276 },
    .{ .x = 440, .y = 160, .w = 187, .h = 276 },
    .{ .x = 654, .y = 160, .w = 187, .h = 276 },
    .{ .x = 854, .y = 160, .w = 187, .h = 276 },
    .{ .x = 1055, .y = 160, .w = 188, .h = 276 },
};
const equip_slots = [_]Rect{
    .{ .x = 41, .y = 436, .w = 187, .h = 120 },
    .{ .x = 241, .y = 436, .w = 187, .h = 120 },
    .{ .x = 440, .y = 436, .w = 187, .h = 120 },
    .{ .x = 654, .y = 436, .w = 187, .h = 120 },
    .{ .x = 854, .y = 436, .w = 187, .h = 120 },
    .{ .x = 1055, .y = 436, .w = 188, .h = 120 },
};

const Candidate = struct {
    id: []const u8,
    template: []const u8,
    rarity: i32,
    order: i32,
    filter_tag: []const u8 = "",
};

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

fn tapHit(ctx: *context.Context, name: []const u8, roi: Rect, label: []const u8) bool {
    return tapHitTh(ctx, name, roi, label, th);
}

fn tapHitTh(ctx: *context.Context, name: []const u8, roi: Rect, label: []const u8, threshold: f64) bool {
    const h = ctx.match(name, roi, threshold);
    if (!h.found) return false;
    const n = vision.toNormalized(h.x, h.y);
    ctx.logf("debug", "点击 {s} ({d},{d})", .{ label, h.x, h.y });
    ctx.tap(n.x, n.y) catch return false;
    return true;
}

const Point = struct { x: i32, y: i32 };

fn matchResized(ctx: *context.Context, name: []const u8, w: u32, h: u32, roi: Rect, threshold: f64) ?Point {
    const hit = ctx.matchResized(name, w, h, roi, threshold);
    if (!hit.found) return null;
    return .{ .x = hit.x, .y = hit.y };
}

/// 灰度标准差 + 通道差 → 空槽判定（MaaFgo EMPTY_SLOT_STD_THRESHOLD=25 / CHANNEL_DELTA=6）。
fn slotEmpty(ctx: *context.Context, roi: Rect, std_max: u8, delta_max: u8) bool {
    const img = ctx.frame() orelse return false;
    var n: u64 = 0;
    var sum: u64 = 0;
    var sum_sq: u64 = 0;
    var max_delta: u8 = 0;
    const x1 = @min(roi.x + roi.w, @as(i32, @intCast(img.width)));
    const y1 = @min(roi.y + roi.h, @as(i32, @intCast(img.height)));
    var y = @max(roi.y, 0);
    while (y < y1) : (y += 3) {
        var x = @max(roi.x, 0);
        while (x < x1) : (x += 3) {
            const p = img.pix[(@as(usize, @intCast(y)) * img.width + @as(usize, @intCast(x))) * 4 ..][0..3];
            const g: u64 = (@as(u64, p[0]) + p[1] + p[2]) / 3;
            sum += g;
            sum_sq += g * g;
            n += 1;
            max_delta = @max(max_delta, @max(p[0], @max(p[1], p[2])) - @min(p[0], @min(p[1], p[2])));
        }
    }
    if (n == 0) return false;
    const mean: f64 = @as(f64, @floatFromInt(sum)) / @as(f64, @floatFromInt(n));
    const variance: f64 = @as(f64, @floatFromInt(sum_sq)) / @as(f64, @floatFromInt(n)) - mean * mean;
    return @sqrt(@max(variance, 0)) <= @as(f64, @floatFromInt(std_max)) and max_delta <= delta_max;
}

/// 从 `used/max` 文本里取两个整数（去逗号）。
fn readCost(ctx: *context.Context) ?struct { used: i64, max: i64 } {
    const text = ctx.ocrText(cost_roi) catch return null;
    defer ctx.deps.allocator.free(text);
    const slash = std.mem.indexOfScalar(u8, text, '/') orelse return null;
    var used: i64 = 0;
    var max: i64 = 0;
    var u_digits: usize = 0;
    var m_digits: usize = 0;
    for (text[0..slash]) |c| {
        if (c >= '0' and c <= '9') {
            used = used * 10 + (c - '0');
            u_digits += 1;
        }
    }
    for (text[slash + 1 ..]) |c| {
        if (c >= '0' and c <= '9') {
            max = max * 10 + (c - '0');
            m_digits += 1;
        } else if (m_digits > 0) break;
    }
    if (u_digits == 0 or m_digits == 0 or max <= 0 or used > max) return null;
    return .{ .used = used, .max = max };
}

/// 读取本工程 inventory-scan 输出的 JSON，取 id 白名单（要求 scan_complete=true）。
fn loadWhitelist(ctx: *context.Context, path: []const u8, kind: []const u8) ?std.StringHashMap(void) {
    const alloc = ctx.deps.allocator;
    const bytes = std.Io.Dir.cwd().readFileAlloc(ctx.deps.io, path, alloc, std.Io.Limit.limited(8 * 1024 * 1024)) catch {
        ctx.logf("warn", "本地库存 {s} 不可读，本次只填空位而不限制候选", .{path});
        return null;
    };
    defer alloc.free(bytes);
    var parsed = std.json.parseFromSlice(std.json.Value, alloc, bytes, .{}) catch {
        ctx.logf("warn", "本地库存 {s} 解析失败，忽略白名单", .{path});
        return null;
    };
    defer parsed.deinit();
    if (parsed.value != .object) return null;
    const root = parsed.value.object;
    const complete = root.get("scan_complete") orelse return null;
    if (complete != .bool or !complete.bool) {
        ctx.log("warn", "本地库存 scan_complete=false，忽略白名单");
        return null;
    }
    const items = root.get(if (std.mem.eql(u8, kind, "servants")) "servants" else "equips") orelse return null;
    if (items != .array) return null;
    var map = std.StringHashMap(void).init(alloc);
    errdefer map.deinit();
    for (items.array.items) |item| {
        if (item != .object) continue;
        const idv = item.object.get("id") orelse continue;
        if (idv != .string or idv.string.len == 0) continue;
        const key = alloc.dupe(u8, idv.string) catch continue;
        map.put(key, {}) catch alloc.free(key);
    }
    return map;
}

fn freeWhitelist(ctx: *context.Context, map: *?std.StringHashMap(void)) void {
    if (map.*) |*m| {
        var it = m.keyIterator();
        while (it.next()) |k| ctx.deps.allocator.free(k.*);
        m.deinit();
    }
}

fn inWhitelist(map: ?std.StringHashMap(void), id: []const u8) bool {
    if (map) |m| return m.contains(id);
    return true; // 无白名单时不限制（与 MaaFgo 关闭本地库选项一致）
}

/// 候选排序：羁绊礼装优先 → 星级高 → 图鉴号小（MaaFgo 评分模型的保守近似）。
fn lessCandidate(_: void, a: Candidate, b: Candidate) bool {
    if (a.order != b.order) return a.order < b.order;
    if (a.rarity != b.rarity) return a.rarity > b.rarity;
    return std.mem.order(u8, a.id, b.id) == .lt;
}

fn ensureListReady(ctx: *context.Context, category_needed: bool) bool {
    // 选择列表统一切到最大密度（4x4 小图标 / 每行 8 张），减少翻页；状态确认不了停机。
    if (!list_scale.ensureFinestList(ctx)) return false;
    if (!refreshOk(ctx)) return false;
    const all_ready = ctx.match("inventory/filter_all", filter_all_roi, th).found or
        ctx.match("inventory/filter_all_inventory", filter_all_roi, th).found;
    if (!all_ready) {
        for (0..5) |_| {
            tapRect(ctx, activity_chip, "移除活动筛选");
            _ = ctx.sleepMs(800);
            if (!refreshOk(ctx)) return false;
            const now_all = ctx.match("inventory/filter_all", filter_all_roi, th).found or
                ctx.match("inventory/filter_all_inventory", filter_all_roi, th).found;
            if (now_all) break;
        }
    }
    if (category_needed) {
        if (!ctx.match("inventory/filter_servant_unselected", category_roi, th).found) {
            tapRect(ctx, filter_toggle, "打开筛选面板");
            _ = ctx.sleepMs(1000);
            tapRect(ctx, filter_panel_top, "筛选回顶");
            _ = ctx.sleepMs(500);
            _ = tapHit(ctx, "inventory/filter_confirm", full, "筛选决定");
            _ = ctx.sleepMs(800);
        }
    }
    _ = ctx.sleepMs(300);
    return refreshOk(ctx);
}

fn chooseCandidate(ctx: *context.Context, candidates: []const Candidate, equip: bool, max_swipes: usize) ?Candidate {
    // 从者（最密 4x4 眼部特征引擎）与礼装（EquipFaces/list 横带模板）都要求最大密度列表。
    if (!list_scale.ensureFinestList(ctx)) return null;
    const alloc = ctx.deps.allocator;
    const roi = if (equip) equip_list_roi else list_roi;
    var last_rarity: i32 = -1;
    var last_tag: []const u8 = "";
    for (candidates) |c| {
        if (equip) {
            if (c.rarity != last_rarity or !std.mem.eql(u8, c.filter_tag, last_tag)) {
                if (!formation_ui.applyEquipFilter(ctx, c.rarity, c.filter_tag)) {
                    ctx.logf("warn", "礼装筛选失败（{d}星 + {s}），跳过候选 {s}", .{ c.rarity, c.filter_tag, c.id });
                    continue;
                }
                last_rarity = c.rarity;
                last_tag = c.filter_tag;
            }
        }
        if (!formation_ui.scrollListToTop(ctx)) {
            ctx.log("warn", "选择列表未能拖回顶部，放弃候选查找");
            return null;
        }
        if (equip) {
            const name = std.fmt.allocPrint(alloc, "EquipFaces/list/{s}", .{c.template}) catch continue;
            defer alloc.free(name);
            var swipes: usize = 0;
            while (swipes <= max_swipes and !ctx.isCancelled()) : (swipes += 1) {
                if (!refreshOk(ctx)) return null;
                // 最大密度礼装列表（每行 8 张）卡片缩略图约 110x42，用 EquipFaces/list 模板。
                if (matchResized(ctx, name, 110, 42, roi, equip_th)) |p| {
                    const n = vision.toNormalized(p.x, p.y);
                    ctx.tap(n.x, n.y) catch return null;
                    _ = ctx.sleepMs(1000);
                    ctx.techLogf("info", "选中候选 {s}（模板 {s}）", .{ c.id, c.template });
                    return c;
                }
                const s = vision.toNormalized(600, 560);
                const e = vision.toNormalized(600, 560 - 156);
                ctx.swipeHold(s.x, s.y, e.x, e.y, 400, 120) catch {};
                _ = ctx.sleepMs(500);
            }
            continue;
        }
        // 从者：用该从者全部灵基头像的多区域特征（回退到候选单模板）。
        var name_bufs: [32][]u8 = undefined;
        var name_slices: [32][]const u8 = undefined;
        var name_n: usize = 0;
        defer for (name_bufs[0..name_n]) |nb| alloc.free(nb);
        _ = tables.getServantList();
        if (tables.lookupServantListById(c.id)) |row| {
            var img_it = std.mem.splitScalar(u8, row.images_raw, ',');
            while (img_it.next()) |stem| {
                if (stem.len == 0 or name_n >= name_bufs.len) continue;
                const nm = std.fmt.allocPrint(alloc, "servant_face_cn/{s}", .{stem}) catch continue;
                name_bufs[name_n] = nm;
                name_slices[name_n] = nm;
                name_n += 1;
            }
        }
        if (name_n == 0) {
            const nm = std.fmt.allocPrint(alloc, "servant_face_cn/{s}", .{c.template}) catch continue;
            name_bufs[name_n] = nm;
            name_slices[name_n] = nm;
            name_n += 1;
        }
        const stems = servant_engine.loadTemplateStems(ctx, alloc, name_slices[0..name_n]);
        defer servant_engine.deinitTemplateStems(alloc, stems);
        var any_feat = false;
        for (stems) |st| {
            if (st.valid) {
                any_feat = true;
                break;
            }
        }
        if (!any_feat) {
            ctx.logf("warn", "候选从者 {s} 无可用的眼部特征模板（{s}），跳过", .{ c.id, c.template });
            continue;
        }
        const scratch = alloc.alloc(f32, servant_face.color_feature_len) catch continue;
        defer alloc.free(scratch);
        var swipes: usize = 0;
        while (swipes <= max_swipes and !ctx.isCancelled()) : (swipes += 1) {
            if (!refreshOk(ctx)) return null;
            const fimg = ctx.frame() orelse return null;
            const r = servant_engine.locateOnGrid(fimg, stems, .{
                .layout = servant_engine.formation_finest,
                .threshold = 0.86,
                .margin = servant_engine.default_margin,
                .require_margin = false,
            }, scratch);
            if (r.found) {
                const n = vision.toNormalized(r.center_x, r.center_y);
                ctx.tap(n.x, n.y) catch return null;
                _ = ctx.sleepMs(1000);
                ctx.techLogf("info", "选中候选 {s}（模板 {s}，score {d:.3}）", .{ c.id, c.template, r.score });
                return c;
            }
            ctx.logf("debug", "补位候选 {s} 未命中 第 {d} 步 best={d:.3} base={d:.3} second={d:.3} rows={d}", .{
                c.id, swipes, r.score, r.base_score, r.second, r.rows_detected,
            });
            const s = vision.toNormalized(600, 560);
            const e = vision.toNormalized(600, 560 - 324);
            ctx.swipeHold(s.x, s.y, e.x, e.y, 400, 120) catch {};
            _ = ctx.sleepMs(500);
        }
    }
    return null;
}

fn returnFromSelection(ctx: *context.Context) void {
    if (!tapHit(ctx, "summon/back", full, "从选择页返回")) {
        ctx.key(111) catch {};
    }
    _ = ctx.sleepMs(1000);
}

fn onConfirmPage(ctx: *context.Context) bool {
    return ctx.match("bond_fill/config_change", full, th).found;
}

fn onEditPage(ctx: *context.Context) bool {
    return ctx.match("bond_fill/formation_confirm", full, th).found;
}

/// 失败时回到确认页，不提交任何变更（MaaFgo `_abort_safe` 的保守版）。
fn abortSafely(ctx: *context.Context) void {
    ctx.log("warn", "羁绊补齐放弃本次变更（现场未提交）");
    for (0..3) |_| {
        _ = ctx.refresh() catch {};
        if (onConfirmPage(ctx)) return;
        ctx.key(111) catch {};
        _ = ctx.sleepMs(800);
    }
}

pub fn run(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    const alloc = ctx.deps.allocator;
    if (!refreshOk(ctx) or !onConfirmPage(ctx)) {
        ctx.log("error", "当前不在编队确认页；本任务不会自行从主界面导航，停机");
        return false;
    }
    // 进入编队编辑页（模板命中中心点击）。
    if (!tapHit(ctx, "bond_fill/config_change", full, "配置变更")) return false;
    _ = ctx.sleepMs(1000);
    if (!refreshOk(ctx) or !onEditPage(ctx)) {
        ctx.log("error", "未能进入编队编辑页，停机");
        return false;
    }

    const base_path = if (opts.output.len > 0) opts.output else "servant_inventory.json";
    const equip_path = if (std.mem.endsWith(u8, base_path, ".json"))
        std.fmt.allocPrint(alloc, "{s}_equips.json", .{base_path[0 .. base_path.len - 5]}) catch base_path
    else
        std.fmt.allocPrint(alloc, "{s}_equips.json", .{base_path}) catch base_path;
    defer if (equip_path.ptr != base_path.ptr) alloc.free(equip_path);
    var servant_whitelist = loadWhitelist(ctx, base_path, "servants");
    defer freeWhitelist(ctx, &servant_whitelist);
    var equip_whitelist = loadWhitelist(ctx, equip_path, "equips");
    defer freeWhitelist(ctx, &equip_whitelist);

    const catalog = tables.getServantList();
    if (catalog.len == 0) {
        abortSafely(ctx);
        return false;
    }
    const equip_catalog = tables.getEquipList();
    if (equip_catalog.len == 0) {
        abortSafely(ctx);
        return false;
    }

    var servant_candidates: std.ArrayList(Candidate) = .empty;
    defer servant_candidates.deinit(alloc);
    for (catalog) |row| {
        if (!inWhitelist(servant_whitelist, row.id)) continue;
        var images = std.mem.splitScalar(u8, row.images_raw, ',');
        const stem = images.next() orelse continue;
        servant_candidates.append(alloc, .{
            .id = row.id,
            .template = stem,
            .rarity = row.rarity,
            .order = row.collection_no,
        }) catch {};
    }
    std.mem.sort(Candidate, servant_candidates.items, {}, lessCandidate);

    var equip_candidates: std.ArrayList(Candidate) = .empty;
    defer equip_candidates.deinit(alloc);
    for (equip_catalog) |row| {
        if (!inWhitelist(equip_whitelist, row.id)) continue;
        var images = std.mem.splitScalar(u8, row.images_raw, ',');
        const stem = images.next() orelse continue;
        const bond_first: i32 = if (std.mem.eql(u8, row.filter_tag, "羁绊礼装")) 0 else 1;
        equip_candidates.append(alloc, .{
            .id = row.id,
            .template = stem,
            .rarity = row.rarity,
            .order = bond_first * 100000 + @divTrunc(row.collection_no, 10),
            .filter_tag = row.filter_tag,
        }) catch {};
    }
    std.mem.sort(Candidate, equip_candidates.items, {}, lessCandidate);

    const initial_cost = readCost(ctx) orelse {
        ctx.log("error", "COST 读取失败，放弃补齐");
        abortSafely(ctx);
        return false;
    };
    ctx.techLogf("info", "当前 COST {d}/{d}，从者候选 {d}，礼装候选 {d}", .{
        initial_cost.used, initial_cost.max, servant_candidates.items.len, equip_candidates.items.len,
    });

    var fills: i64 = 0;
    const max_fills: i64 = @max(1, opts.bond_fill_max_fills);
    const allow_replace = opts.bond_fill_replace_existing;

    // ---- 1. 只填空的从者槽（已有从者永不替换，与 MaaFgo 当前编队版一致）。
    for (servant_slots) |slot| {
        if (fills >= max_fills or ctx.isCancelled()) break;
        if (!refreshOk(ctx)) {
            abortSafely(ctx);
            return false;
        }
        if (ctx.match("bond_fill/support_mark", slot, th).found) continue;
        if (!slotEmpty(ctx, slot, 25, 6)) continue;

        tapRect(ctx, slot, "选择空从者槽");
        _ = ctx.sleepMs(1000);
        if (!refreshOk(ctx) or !ensureListReady(ctx, true)) {
            abortSafely(ctx);
            return false;
        }
        const chosen = chooseCandidate(ctx, servant_candidates.items, false, 15);
        returnFromSelection(ctx);
        if (!refreshOk(ctx)) {
            abortSafely(ctx);
            return false;
        }
        if (chosen == null) {
            ctx.log("warn", "未找到可从者候选，跳过该槽");
            continue;
        }
        const new_cost = readCost(ctx) orelse {
            abortSafely(ctx);
            return false;
        };
        if (new_cost.used > new_cost.max) {
            ctx.log("error", "COST 超限，放弃补齐");
            abortSafely(ctx);
            return false;
        }
        fills += 1;
        progress.set(progress.ptr, "补齐从者中", fills);
    }

    // ---- 2. 填空礼装槽；允许替换时先卸下再装（助战/已有从者不动）。
    for (equip_slots) |slot| {
        if (fills >= max_fills or ctx.isCancelled()) break;
        if (!refreshOk(ctx)) {
            abortSafely(ctx);
            return false;
        }
        if (ctx.match("bond_fill/support_mark", slot, th).found) continue;
        var empty = formation_ui.equipSlotEmpty(ctx, slot);
        if (!empty and allow_replace) {
            tapRect(ctx, slot, "选中已有礼装槽");
            _ = ctx.sleepMs(900);
            if (tapHitTh(ctx, "bond_fill/unequip", full, "卸下礼装", 0.22)) {
                _ = ctx.sleepMs(400);
                _ = refreshOk(ctx);
                _ = tapHit(ctx, "bond_fill/equip_confirm", full, "确认卸下");
                _ = ctx.sleepMs(900);
                if (!refreshOk(ctx)) {
                    abortSafely(ctx);
                    return false;
                }
                empty = formation_ui.equipSlotEmpty(ctx, slot);
            }
        }
        if (!empty) continue;

        tapRect(ctx, slot, "选择空礼装槽");
        _ = ctx.sleepMs(1000);
        if (!refreshOk(ctx) or !ensureListReady(ctx, false)) {
            abortSafely(ctx);
            return false;
        }
        const chosen = chooseCandidate(ctx, equip_candidates.items, true, 20);
        returnFromSelection(ctx);
        if (!refreshOk(ctx)) {
            abortSafely(ctx);
            return false;
        }
        if (chosen == null) {
            ctx.log("warn", "未找到可装礼装候选，跳过该槽");
            continue;
        }
        const new_cost = readCost(ctx) orelse {
            abortSafely(ctx);
            return false;
        };
        if (new_cost.used > new_cost.max) {
            ctx.log("error", "COST 超限，放弃补齐");
            abortSafely(ctx);
            return false;
        }
        fills += 1;
        progress.set(progress.ptr, "补齐礼装中", fills);
    }

    // ---- 3. 最终 COST 复核 + 提交编队。
    if (!refreshOk(ctx) or !onEditPage(ctx)) {
        abortSafely(ctx);
        return false;
    }
    const final_cost = readCost(ctx) orelse {
        abortSafely(ctx);
        return false;
    };
    if (final_cost.used > final_cost.max or final_cost.used < initial_cost.used) {
        ctx.log("error", "最终 COST 复核异常，放弃提交");
        abortSafely(ctx);
        return false;
    }
    if (!tapHit(ctx, "bond_fill/formation_confirm", full, "编队决定")) {
        abortSafely(ctx);
        return false;
    }
    _ = ctx.sleepMs(1200);
    progress.set(progress.ptr, "已停止", fills);
    ctx.logf("info", "羁绊补齐完成（填入 {d} 个空位，COST {d}/{d}）", .{ fills, final_cost.used, final_cost.max });
    return true;
}
