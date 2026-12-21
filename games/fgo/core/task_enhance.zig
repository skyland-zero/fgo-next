//! 从者选择/核验只读查询（供 TS 流程 flow:servant_enhance / flow:servant_skill / flow:bond_fill 调用）。
//! 原 Zig 技能/追加技能升级循环已迁至 games/fgo/flows/servant_skill/。
//! 头像特征模板按 servant_id 进程内缓存，切换目标时释放旧缓存。

const std = @import("std");
const context = @import("fgo_next").context;
const vision = @import("fgo_next").vision;
const tables = @import("tables.zig");
const servant_face = @import("servant_face.zig");
const servant_engine = @import("servant_engine.zig");

const Rect = vision.Rect;
const th: f64 = 0.14;
const eye_feat_th: f32 = servant_engine.default_threshold;
const eye_feat_margin: f32 = servant_engine.default_margin;

const level_number_roi = Rect{ .x = 442, .y = 451, .w = 152, .h = 46 };
const full = Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 };

fn hit(ctx: *context.Context, name: []const u8, roi: Rect) bool {
    return ctx.match(name, roi, th).found;
}

fn refreshOk(ctx: *context.Context) bool {
    _ = ctx.refresh() catch return false;
    return true;
}

/// 数字串子串容一位误读匹配（如 4817 读成 4811 算命中）。
fn digitsContainFuzzy(digits: []const u8, needle: []const u8) bool {
    if (needle.len == 0 or digits.len < needle.len) return false;
    var start: usize = 0;
    while (start + needle.len <= digits.len) : (start += 1) {
        var diff: usize = 0;
        for (digits[start .. start + needle.len], needle) |a, b| {
            if (a != b) diff += 1;
            if (diff > 1) break;
        }
        if (diff <= 1) return true;
    }
    return false;
}

fn parseFirstInt(text: []const u8) ?i64 {
    var value: i64 = -1;
    var digits_seen = false;
    for (text) |c| {
        if (c >= '0' and c <= '9') {
            if (value < 0) value = 0;
            value = value * 10 + (c - '0');
            digits_seen = true;
            if (value > 1_000_000) return null;
        } else if (digits_seen and c != ',' and c != '.') {
            break;
        }
    }
    if (!digits_seen) return null;
    return value;
}

fn ocrLevel(ctx: *context.Context, roi: Rect) ?i64 {
    const text = ctx.ocrText(roi) catch return null;
    defer ctx.deps.allocator.free(text);
    const v = parseFirstInt(text) orelse return null;
    if (v < 1 or v > 120) return null;
    return v;
}

/// 技能/追加页 HP+ATK 配对指纹（任意等级 1..120 同时模糊命中数值表同一级）。
fn statsPairMatches(ctx: *context.Context, row: *const tables.ServantListRow, stats_rows: []const tables.ServantStatsRow) bool {
    const srow = tables.findServantStats(stats_rows, row.id) orelse return false;
    var attempt: usize = 0;
    while (attempt < 3) : (attempt += 1) {
        if (attempt > 0) {
            _ = ctx.sleepMs(500);
            if (!refreshOk(ctx)) return false;
        }
        const t = ctx.ocrText(Rect{ .x = 15, .y = 650, .w = 370, .h = 62 }) catch return false;
        defer ctx.deps.allocator.free(t);
        const digits = ctx.deps.allocator.alloc(u8, t.len) catch return false;
        defer ctx.deps.allocator.free(digits);
        var dn: usize = 0;
        for (t) |ch| {
            if (ch >= '0' and ch <= '9') {
                digits[dn] = ch;
                dn += 1;
            }
        }
        const dview = digits[0..dn];
        ctx.logf("debug", "skill verify pair digits=[{s}]", .{dview});
        var hp_it = std.mem.splitScalar(u8, srow.hp_raw, ',');
        var atk_it = std.mem.splitScalar(u8, srow.atk_raw, ',');
        var lv: i64 = 1;
        while (lv <= 120) : (lv += 1) {
            const hp_part = hp_it.next() orelse break;
            const atk_part = atk_it.next() orelse break;
            const hp_exp = std.fmt.parseInt(i64, hp_part, 10) catch continue;
            const atk_exp = std.fmt.parseInt(i64, atk_part, 10) catch continue;
            var hp_buf: [32]u8 = undefined;
            var atk_buf: [32]u8 = undefined;
            const hp_need = std.fmt.bufPrint(&hp_buf, "{d}", .{hp_exp}) catch continue;
            const atk_need = std.fmt.bufPrint(&atk_buf, "{d}", .{atk_exp}) catch continue;
            if (digitsContainFuzzy(dview, hp_need) and digitsContainFuzzy(dview, atk_need)) return true;
        }
    }
    return false;
}

const LocateStemCache = struct {
    id_buf: [32]u8 = undefined,
    id_len: usize = 0,
    stem_names: [32][]u8 = undefined,
    stem_count: usize = 0,
    stems: []servant_engine.TemplateStem = &.{},
    loaded: bool = false,
};

var locate_cache: LocateStemCache = .{};

/// 任务结束后释放定位缓存，降低空闲常驻内存。
pub fn releaseLocateCache(alloc: std.mem.Allocator) void {
    for (locate_cache.stem_names[0..locate_cache.stem_count]) |nm| alloc.free(nm);
    locate_cache.stem_count = 0;
    if (locate_cache.loaded) {
        servant_engine.deinitTemplateStems(alloc, locate_cache.stems);
        locate_cache.stems = &.{};
    }
    locate_cache.loaded = false;
    locate_cache.id_len = 0;
}

fn ensureLocateCache(ctx: *context.Context, row: *const tables.ServantListRow) ?*LocateStemCache {
    if (locate_cache.loaded and std.mem.eql(u8, locate_cache.id_buf[0..locate_cache.id_len], row.id)) {
        return &locate_cache;
    }
    const alloc = ctx.deps.allocator;
    for (locate_cache.stem_names[0..locate_cache.stem_count]) |nm| alloc.free(nm);
    locate_cache.stem_count = 0;
    if (locate_cache.loaded) {
        servant_engine.deinitTemplateStems(alloc, locate_cache.stems);
        locate_cache.stems = &.{};
    }
    locate_cache.loaded = false;
    if (row.id.len == 0 or row.id.len > locate_cache.id_buf.len) return null;
    @memcpy(locate_cache.id_buf[0..row.id.len], row.id);
    locate_cache.id_len = row.id.len;
    var images = std.mem.splitScalar(u8, row.images_raw, ',');
    while (images.next()) |stem| {
        if (stem.len == 0 or locate_cache.stem_count >= locate_cache.stem_names.len) continue;
        locate_cache.stem_names[locate_cache.stem_count] = std.fmt.allocPrint(alloc, "servant_face_cn/{s}", .{stem}) catch continue;
        locate_cache.stem_count += 1;
    }
    var name_slices: [32][]const u8 = undefined;
    for (locate_cache.stem_names[0..locate_cache.stem_count], 0..) |nm, i| name_slices[i] = nm;
    locate_cache.stems = servant_engine.loadTemplateStems(ctx, alloc, name_slices[0..locate_cache.stem_count]);
    locate_cache.loaded = true;
    return &locate_cache;
}

fn appendQuery(ctx: *context.Context, out: *std.ArrayList(u8), text: []const u8) bool {
    out.appendSlice(ctx.deps.allocator, text) catch return false;
    return true;
}

fn appendQueryFmt(ctx: *context.Context, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) bool {
    const s = std.fmt.allocPrint(ctx.deps.allocator, fmt, args) catch return false;
    defer ctx.deps.allocator.free(s);
    return appendQuery(ctx, out, s);
}

/// 头像定位（单帧、只读）：args {servant_id, banned?:[{x,y}], layout?: "enhance"|"formation"|"np"|"burn", require_margin?, threshold?, margin?, fixed_grid?}
pub fn servantLocateQuery(ctx: *context.Context, servant_id: []const u8, banned: []const servant_engine.BanPoint, layout_name: []const u8, require_margin: bool, threshold: f32, min_margin: f32, fixed_grid: bool, out: *std.ArrayList(u8)) bool {
    _ = tables.getServantList();
    const row = tables.lookupServantListById(servant_id) orelse {
        ctx.logf("error", "图鉴表中没有从者 id {s}", .{servant_id});
        return false;
    };
    const alloc = ctx.deps.allocator;
    const cache = ensureLocateCache(ctx, row) orelse return false;
    const stems = cache.stems;
    const stem_names = cache.stem_names;
    var any_feat = false;
    for (stems) |s| {
        if (s.valid) {
            any_feat = true;
            break;
        }
    }
    if (!any_feat) {
        ctx.logf("error", "目标从者 {s} 无可用的眼部特征模板（servant_face_cn/{s}）", .{ row.name, row.images_raw });
        return false;
    }
    const scratch = alloc.alloc(f32, servant_face.color_feature_len) catch return false;
    defer alloc.free(scratch);
    if (!refreshOk(ctx)) return false;
    const fimg = ctx.frame() orelse return false;
    const layout = if (std.mem.eql(u8, layout_name, "formation"))
        servant_engine.formation_finest
    else if (std.mem.eql(u8, layout_name, "np"))
        servant_engine.np_select
    else if (std.mem.eql(u8, layout_name, "np_finest"))
        servant_engine.np_finest
    else if (std.mem.eql(u8, layout_name, "burn"))
        servant_engine.burn_select
    else
        servant_engine.enhance_finest;
    const r = servant_engine.locateOnGrid(fimg, stems, .{
        .layout = layout,
        .threshold = threshold,
        .margin = min_margin,
        .require_margin = require_margin,
        .banned = banned,
        .fixed_grid = fixed_grid,
    }, scratch);
    const margin = r.score - r.second;
    if (r.found) {
        ctx.logf("info", "从者定位命中 {s} stem={s} score={d:.3} second={d:.3} at ({d},{d})", .{
            row.name, stem_names[r.stem_idx], r.score, r.second, r.center_x, r.center_y,
        });
    }
    if (!appendQueryFmt(ctx, out, "{{\"found\":{},\"score\":{d:.6},\"second\":{d:.6},\"margin\":{d:.6},\"stem\":{d},\"region\":{d},\"center\":{{\"x\":{d},\"y\":{d}}},\"rect\":{{\"x\":{d:.2},\"y\":{d:.2},\"w\":{d:.2},\"h\":{d:.2}}},\"rows_detected\":{d}", .{
        r.found, r.score, r.second, margin, r.stem_idx, r.region, r.center_x, r.center_y, r.rect.x, r.rect.y, r.rect.w, r.rect.h, r.rows_detected,
    })) return false;
    if (r.found) {
        const cw: i32 = @intFromFloat(@round(r.rect.w));
        const ch: i32 = @intFromFloat(@round(r.rect.h));
        const hit_id = ctx.registerFlowHit(stem_names[r.stem_idx], @floatCast(r.score), r.center_x, r.center_y, cw, ch);
        if (hit_id) |id| {
            if (!appendQueryFmt(ctx, out, ",\"hitId\":{d}", .{id})) return false;
        }
    }
    return appendQuery(ctx, out, "}");
}

/// 强化页身份核验（只读）：args {servant_id}
pub fn servantVerifyQuery(ctx: *context.Context, servant_id: []const u8, out: *std.ArrayList(u8)) bool {
    _ = tables.getServantList();
    const row = tables.lookupServantListById(servant_id) orelse {
        ctx.logf("error", "图鉴表中没有从者 id {s}", .{servant_id});
        return false;
    };
    const alloc = ctx.deps.allocator;
    const stats_rows = tables.loadServantStats(alloc) catch {
        ctx.log("error", "从者数值表加载失败，身份核验 fail-closed");
        return false;
    };
    defer alloc.free(stats_rows);
    if (!refreshOk(ctx)) return false;
    const lvl_now = ocrLevel(ctx, level_number_roi) orelse 0;
    const level_ok = lvl_now >= 1 or hit(ctx, "enhance/complete_mark", Rect{ .x = 0, .y = 0, .w = 480, .h = 720 });
    const plus_present = hit(ctx, "enhance/servant_select_plus", Rect{ .x = 0, .y = 80, .w = 430, .h = 630 });
    var stats_ok = false;
    var expected_hp: ?i64 = null;
    var expected_atk: ?i64 = null;
    if (lvl_now >= 1) {
        if (tables.findServantStats(stats_rows, row.id)) |srow| {
            const hp_exp = tables.statAtLevel(srow.hp_raw, lvl_now);
            const atk_exp = tables.statAtLevel(srow.atk_raw, lvl_now);
            if (hp_exp != null and atk_exp != null) {
                expected_hp = hp_exp;
                expected_atk = atk_exp;
                var hp_buf: [32]u8 = undefined;
                var atk_buf: [32]u8 = undefined;
                const hp_need = std.fmt.bufPrint(&hp_buf, "{d}", .{hp_exp.?}) catch "";
                const atk_need = std.fmt.bufPrint(&atk_buf, "{d}", .{atk_exp.?}) catch "";
                var attempt: usize = 0;
                while (attempt < 3 and !stats_ok and hp_need.len > 0 and atk_need.len > 0) : (attempt += 1) {
                    if (attempt > 0) {
                        _ = ctx.sleepMs(500);
                        if (!refreshOk(ctx)) break;
                    }
                    const t = ctx.ocrTextUpscaled(Rect{ .x = 400, .y = 530, .w = 400, .h = 50 }, 3) catch break;
                    defer alloc.free(t);
                    const digits = alloc.alloc(u8, t.len) catch break;
                    defer alloc.free(digits);
                    var dn: usize = 0;
                    for (t) |ch| {
                        if (ch >= '0' and ch <= '9') {
                            digits[dn] = ch;
                            dn += 1;
                        }
                    }
                    const dview = digits[0..dn];
                    ctx.logf("debug", "verify stats lv={d} hp_exp={d} atk_exp={d} digits=[{s}]", .{ lvl_now, hp_exp.?, atk_exp.?, dview });
                    stats_ok = digitsContainFuzzy(dview, hp_need) and digitsContainFuzzy(dview, atk_need);
                }
            }
        }
    }
    const ok = level_ok and !plus_present and stats_ok;
    if (ok) {
        ctx.logf("info", "已选中目标从者 {s}（Lv.{d}，数值核验通过）", .{ row.name, lvl_now });
    } else {
        ctx.logf("warn", "从者核验未通过 {s}: level_ok={} plus_present={} stats_ok={}（Lv.{d}）", .{ row.name, level_ok, plus_present, stats_ok, lvl_now });
    }
    if (!appendQueryFmt(ctx, out, "{{\"ok\":{},\"level\":{d},\"level_ok\":{},\"plus_present\":{},\"stats_ok\":{}", .{ ok, lvl_now, level_ok, plus_present, stats_ok })) return false;
    if (expected_hp) |v| {
        if (!appendQueryFmt(ctx, out, ",\"expected_hp\":{d}", .{v})) return false;
    }
    if (expected_atk) |v| {
        if (!appendQueryFmt(ctx, out, ",\"expected_atk\":{d}", .{v})) return false;
    }
    return appendQuery(ctx, out, "}");
}

/// 技能/追加页身份核验（只读）：args {servant_id, mode:"skill", reuse_frame?:bool}
pub fn servantVerifySkillQuery(ctx: *context.Context, servant_id: []const u8, reuse_frame: bool, out: *std.ArrayList(u8)) bool {
    _ = tables.getServantList();
    const row = tables.lookupServantListById(servant_id) orelse {
        ctx.logf("error", "图鉴表中没有从者 id {s}", .{servant_id});
        return false;
    };
    const alloc = ctx.deps.allocator;
    const stats_rows = tables.loadServantStats(alloc) catch {
        ctx.log("error", "从者数值表加载失败，身份核验 fail-closed");
        return false;
    };
    defer alloc.free(stats_rows);
    if (!reuse_frame and !refreshOk(ctx)) return false;
    const plus_present = hit(ctx, "enhance/servant_select_plus", Rect{ .x = 0, .y = 80, .w = 430, .h = 630 });
    const stats_ok = statsPairMatches(ctx, row, stats_rows);
    const ok = !plus_present and stats_ok;
    if (ok) {
        ctx.logf("info", "已在技能/追加页核验目标从者 {s}（数值配对通过）", .{row.name});
    } else {
        ctx.logf("warn", "技能/追加页从者核验未通过 {s}: plus_present={} stats_ok={}", .{ row.name, plus_present, stats_ok });
    }
    return appendQueryFmt(ctx, out, "{{\"ok\":{},\"plus_present\":{},\"stats_ok\":{},\"mode\":\"skill\"}}", .{ ok, plus_present, stats_ok });
}

/// 只读数据查询：args {servant_id} -> {id, name, class, rarity}
pub fn servantInfoQuery(ctx: *context.Context, servant_id: []const u8, out: *std.ArrayList(u8)) bool {
    _ = tables.getServantList();
    const row = tables.lookupServantListById(servant_id) orelse {
        ctx.logf("error", "图鉴表中没有从者 id {s}", .{servant_id});
        return false;
    };
    return appendQueryFmt(ctx, out, "{{\"id\":\"{s}\",\"name\":\"{s}\",\"class\":\"{s}\",\"rarity\":{d}}}", .{ row.id, row.name, row.class, row.rarity });
}
