//! 生成可核对的概念礼装清单（按 图鉴ID/名称/星级/份数/满破/锁定/装备中 汇总）。
//!
//! 用法：
//!   automation-equip-report.exe [equip_audit.json] [out.md]
//!   zig build equip-report -- [equip_audit.json] [out.md]
//!
//! 默认读取 `<仓库>/zig-out/bin/equip_audit.json`，写出同目录
//! `equip_checklist_enriched.md`；可用参数或 `AUTOMATION_DATA_DIR` 覆盖。

const std = @import("std");
const tc = @import("tool_common.zig");

const default_catalog = "D:/Coding/fgo-refs/MaaFgo/agent/battle_editor/data/catalog.json";

const EntryStyle = struct {};

const Catalog = struct {
    alloc: std.mem.Allocator,
    entries: []tc.Value,
    by_name: std.StringHashMap(*std.ArrayList(usize)),
    by_cjk: std.StringHashMap(*std.ArrayList(usize)),

    fn init(alloc: std.mem.Allocator, entries: []tc.Value) !Catalog {
        var self = Catalog{
            .alloc = alloc,
            .entries = entries,
            .by_name = std.StringHashMap(*std.ArrayList(usize)).init(alloc),
            .by_cjk = std.StringHashMap(*std.ArrayList(usize)).init(alloc),
        };
        for (entries, 0..) |e, idx| {
            const name_v = tc.field(e, "name") orelse continue;
            const name = switch (name_v) {
                .string => |s| s,
                else => continue,
            };
            if (name.len == 0) continue;
            const k = try norm(alloc, name);
            if (k.len > 0) try appendMap(alloc, &self.by_name, k, idx);
            const c = try cjkOnly(alloc, name);
            if (c.len >= 3) try appendMap(alloc, &self.by_cjk, c, idx);
        }
        return self;
    }
};

fn appendMap(alloc: std.mem.Allocator, map: *std.StringHashMap(*std.ArrayList(usize)), key: []const u8, idx: usize) !void {
    if (map.get(key)) |list| {
        try list.append(alloc, idx);
    } else {
        const list = try alloc.create(std.ArrayList(usize));
        list.* = .empty;
        try list.append(alloc, idx);
        try map.put(try alloc.dupe(u8, key), list);
    }
}

fn codepoints(alloc: std.mem.Allocator, s: []const u8) ![]u21 {
    var list: std.ArrayList(u21) = .empty;
    var view = std.unicode.Utf8View.initUnchecked(s);
    var it = view.iterator();
    while (it.nextCodepoint()) |cp| try list.append(alloc, cp);
    return list.toOwnedSlice(alloc);
}

fn isSpaceCp(cp: u21) bool {
    return cp == ' ' or cp == '\t' or cp == '\n' or cp == '\r' or cp == 0x0b or cp == 0x0c or
        cp == 0x00a0 or cp == 0x1680 or (cp >= 0x2000 and cp <= 0x200a) or
        cp == 0x2028 or cp == 0x2029 or cp == 0x202f or cp == 0x205f or cp == 0x3000 or cp == 0xfeff;
}

fn isQuoteCp(cp: u21) bool {
    return cp == '「' or cp == '」' or cp == '『' or cp == '』' or cp == '"' or cp == 0x201c or cp == 0x201d;
}

fn isDotCp(cp: u21) bool {
    return cp == 0x30fb or cp == 0x00b7;
}

fn norm(alloc: std.mem.Allocator, raw: []const u8) ![]u8 {
    const cps = try codepoints(alloc, raw);
    var filtered: std.ArrayList(u21) = .empty;
    for (cps) |cp| {
        if (isSpaceCp(cp)) continue;
        if (isQuoteCp(cp)) continue;
        try filtered.append(alloc, cp);
    }
    var start: usize = 0;
    var end: usize = filtered.items.len;
    while (start < end and isDotCp(filtered.items[start])) start += 1;
    while (end > start and isDotCp(filtered.items[end - 1])) end -= 1;
    var out: std.ArrayList(u8) = .empty;
    for (filtered.items[start..end]) |cp| {
        var buf: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &buf) catch continue;
        try out.appendSlice(alloc, buf[0..n]);
    }
    return out.toOwnedSlice(alloc);
}

fn cjkOnly(alloc: std.mem.Allocator, raw: []const u8) ![]u8 {
    const cps = try codepoints(alloc, raw);
    var out: std.ArrayList(u8) = .empty;
    for (cps) |cp| {
        if (cp >= 0x3400 and cp <= 0x9fff) {
            var buf: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(cp, &buf) catch continue;
            try out.appendSlice(alloc, buf[0..n]);
        }
    }
    return out.toOwnedSlice(alloc);
}

fn cpLen(s: []const u8) usize {
    var view = std.unicode.Utf8View.initUnchecked(s);
    var it = view.iterator();
    var n: usize = 0;
    while (it.nextCodepoint()) |_| n += 1;
    return n;
}

fn editDistance(alloc: std.mem.Allocator, a: []const u8, b: []const u8) !usize {
    if (std.mem.eql(u8, a, b)) return 0;
    const ac = try codepoints(alloc, a);
    const bc = try codepoints(alloc, b);
    const m = ac.len;
    const n = bc.len;
    if (m == 0) return n;
    if (n == 0) return m;
    var prev = try alloc.alloc(usize, n + 1);
    var cur = try alloc.alloc(usize, n + 1);
    for (0..n + 1) |j| prev[j] = j;
    for (1..m + 1) |i| {
        cur[0] = i;
        for (1..n + 1) |j| {
            const cost: usize = if (ac[i - 1] == bc[j - 1]) 0 else 1;
            cur[j] = @min(@min(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + cost);
        }
        const tmp = prev;
        prev = cur;
        cur = tmp;
    }
    return prev[n];
}

const Resolve = struct {
    kind: enum { unnamed, id, ambiguous, fuzzy, unknown },
    entry_idx: ?usize = null,
    candidates: ?[]usize = null,
    dupe_ids: ?[]const []const u8 = null,
    distance: usize = 0,
    rarity_mismatch: bool = false,
};

fn entryIdString(alloc: std.mem.Allocator, e: tc.Value) ![]const u8 {
    const v = tc.field(e, "id") orelse return "undefined";
    return jsString(alloc, v);
}

fn jsString(alloc: std.mem.Allocator, v: tc.Value) ![]const u8 {
    return switch (v) {
        .string => |s| s,
        .integer => |i| std.fmt.allocPrint(alloc, "{d}", .{i}),
        .float => |f| blk: {
            if (std.math.isFinite(f) and @floor(f) == f and f >= -9.0e15 and f <= 9.0e15) {
                break :blk std.fmt.allocPrint(alloc, "{d}", .{@as(i64, @intFromFloat(f))});
            }
            break :blk std.fmt.allocPrint(alloc, "{d}", .{f});
        },
        .number_string => |s| s,
        .bool => |b| if (b) "true" else "false",
        .null => "null",
        else => "",
    };
}

fn entryRarity(e: tc.Value) f64 {
    return tc.fieldF64(e, "rarity") orelse 0;
}

fn idLess(alloc: std.mem.Allocator, a: tc.Value, b: tc.Value) bool {
    const av = tc.field(a, "id") orelse return false;
    const bv = tc.field(b, "id") orelse return true;
    const ai = tc.toI64(av);
    const bi = tc.toI64(bv);
    if (ai != null and bi != null) return ai.? < bi.?;
    const as = jsString(alloc, av) catch return false;
    const bs = jsString(alloc, bv) catch return true;
    return std.mem.order(u8, as, bs) == .lt;
}

fn sameRarity(alloc: std.mem.Allocator, cat: *const Catalog, idx: usize, rarity: f64) bool {
    _ = alloc;
    return entryRarity(cat.entries[idx]) == rarity;
}

fn resolveName(alloc: std.mem.Allocator, cat: *const Catalog, name: []const u8, rarity: f64) !Resolve {
    const k = try norm(alloc, name);
    if (k.len == 0) return .{ .kind = .unnamed };
    if (cat.by_name.get(k)) |exact| {
        var same: std.ArrayList(usize) = .empty;
        for (exact.items) |idx| {
            if (sameRarity(alloc, cat, idx, rarity)) try same.append(alloc, idx);
        }
        if (same.items.len == 1) return .{ .kind = .id, .entry_idx = same.items[0] };
        if (same.items.len > 1) {
            // 图鉴里同一中文名有多个 ID 时取最小 ID。
            var best = same.items[0];
            for (same.items[1..]) |idx| {
                if (idLess(alloc, cat.entries[idx], cat.entries[best])) best = idx;
            }
            var ids = try alloc.alloc([]const u8, same.items.len);
            for (same.items, 0..) |idx, i| ids[i] = try entryIdString(alloc, cat.entries[idx]);
            return .{ .kind = .id, .entry_idx = best, .dupe_ids = ids };
        }
        if (exact.items.len == 1) {
            const idx = exact.items[0];
            return .{ .kind = .id, .entry_idx = idx, .rarity_mismatch = entryRarity(cat.entries[idx]) != rarity };
        }
        return .{ .kind = .ambiguous, .candidates = try alloc.dupe(usize, exact.items) };
    }

    const ck = try cjkOnly(alloc, k);
    if (cpLen(ck) >= 3) {
        if (cat.by_cjk.get(ck)) |hits| {
            if (hits.items.len == 1) {
                const idx = hits.items[0];
                return .{ .kind = .fuzzy, .entry_idx = idx, .distance = 0, .rarity_mismatch = entryRarity(cat.entries[idx]) != rarity };
            }
            if (hits.items.len > 1) {
                var same: ?usize = null;
                var count: usize = 0;
                for (hits.items) |idx| {
                    if (entryRarity(cat.entries[idx]) == rarity) {
                        same = idx;
                        count += 1;
                    }
                }
                if (count == 1) return .{ .kind = .fuzzy, .entry_idx = same.?, .distance = 0, .rarity_mismatch = false };
            }
        }
    }

    var best_idx: ?usize = null;
    var best_d: usize = 0;
    for (cat.entries, 0..) |e, idx| {
        const ename = tc.fieldStr(e, "name") orelse continue;
        const ck2 = try norm(alloc, ename);
        if (ck2.len == 0) continue;
        var d = try editDistance(alloc, k, ck2);
        if (std.mem.indexOf(u8, ck2, k) != null or std.mem.indexOf(u8, k, ck2) != null) d = 0;
        if (entryRarity(e) != rarity) d += 1;
        if (best_idx == null or d < best_d) {
            best_idx = idx;
            best_d = d;
        }
    }
    const limit: usize = if (cpLen(k) <= 4) 1 else @max(2, cpLen(k) / 4);
    if (best_idx) |idx| {
        if (best_d <= limit) {
            return .{ .kind = .fuzzy, .entry_idx = idx, .distance = best_d, .rarity_mismatch = entryRarity(cat.entries[idx]) != rarity };
        }
    }
    return .{ .kind = .unknown };
}

fn esc(alloc: std.mem.Allocator, s: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (s) |c| {
        if (c == '|') {
            try out.appendSlice(alloc, "／");
        } else try out.append(alloc, c);
    }
    return out.toOwnedSlice(alloc);
}

fn fmtStatus(alloc: std.mem.Allocator, yes: i64, no: i64, unknown: i64) ![]const u8 {
    if (unknown > 0) return std.fmt.allocPrint(alloc, "{d}/{d}/?{d}", .{ yes, no, unknown });
    return std.fmt.allocPrint(alloc, "{d}/{d}", .{ yes, no });
}

const Row = struct {
    id: []const u8,
    name: []const u8,
    rarity: f64,
    copies: i64,
    mlb: i64,
    not_mlb: i64,
    mlb_unknown: i64,
    locked: i64,
    unlocked: i64,
    lock_unknown: i64,
    equipped: i64,
    unequipped: i64,
    equip_unknown: i64,
    conflicts: i64,
    unresolved: i64,
};

fn numField(v: tc.Value, key: []const u8) i64 {
    return tc.fieldI64(v, key) orelse 0;
}

fn jsStringOrEmpty(alloc: std.mem.Allocator, v: ?tc.Value) []const u8 {
    const x = v orelse return "";
    if (x == .null) return "";
    return jsString(alloc, x) catch "";
}

fn summaryTable(
    alloc: std.mem.Allocator,
    cat: tc.Value,
    label: []const u8,
    is_exp: bool,
    catalog: *const Catalog,
    lines: *std.ArrayList([]const u8),
) !void {
    try lines.append(alloc, try std.fmt.allocPrint(alloc, "## {s}", .{label}));
    try lines.append(alloc, "");
    try lines.append(alloc, "| 图鉴ID | 名称 | 星级 | 份数 | 满破/未满破/未知 | 锁定/未锁定/未知 | 装备中/未装备/未知 |");
    try lines.append(alloc, "|---|---|---:|---:|---:|---:|---:|");

    var rows: std.ArrayList(Row) = .empty;
    var notes: std.ArrayList([]const u8) = .empty;
    var by_key = std.StringHashMap(usize).init(alloc);

    const kinds_val = tc.field(cat, "kindsList");
    const kinds = if (kinds_val) |kv| (if (tc.jArr(kv)) |a| a.items else &[_]tc.Value{}) else &[_]tc.Value{};

    for (kinds) |k| {
        const id_val = tc.field(k, "id");
        const raw_id_str = jsStringOrEmpty(alloc, id_val);
        // JS 严格比较 k.id === ''：null/缺失/数字 0 不跳过；仅空字符串跳过。
        if (id_val) |iv| {
            if (iv == .string and iv.string.len == 0) continue;
        }
        var rarity: f64 = tc.fieldF64(k, "rarity") orelse 0;
        var display_id: []const u8 = raw_id_str;
        var name: []const u8 = jsStringOrEmpty(alloc, tc.field(k, "name"));
        var resolved: ?Resolve = null;
        var resolved_name: []const u8 = "";
        const unknown_art = blk: {
            const v = tc.field(k, "unknownArt") orelse break :blk false;
            break :blk switch (v) {
                .bool => |b| b,
                .integer => |i| i != 0,
                else => false,
            };
        };
        const copies = numField(k, "copies");

        if (is_exp) {
            name = "礼装经验卡";
        } else if (unknown_art) {
            resolved = try resolveName(alloc, catalog, name, rarity);
            const r = resolved.?;
            if (r.kind == .id or r.kind == .fuzzy) {
                const e = catalog.entries[r.entry_idx.?];
                display_id = try entryIdString(alloc, e);
                resolved_name = tc.fieldStr(e, "name") orelse "";
                const er = entryRarity(e);
                if (r.rarity_mismatch) {
                    const note = try std.fmt.allocPrint(alloc, "名称「{s}」OCR 星级 {d}★ 与图鉴 {d}★ 不一致（{s} {s}），清单按图鉴星级显示。", .{
                        name, @as(i64, @intFromFloat(rarity)), @as(i64, @intFromFloat(er)), display_id, resolved_name,
                    });
                    try notes.append(alloc, note);
                    rarity = er;
                } else {
                    rarity = er;
                }
                if (r.kind == .fuzzy and r.distance > 0) {
                    try notes.append(alloc, try std.fmt.allocPrint(alloc, "名称「{s}」近似匹配到 {s}「{s}」（编辑距离 {d}），请核对。", .{
                        name, display_id, resolved_name, r.distance,
                    }));
                }
                if (r.dupe_ids) |ids| {
                    const joined = try std.mem.join(alloc, ", ", ids);
                    try notes.append(alloc, try std.fmt.allocPrint(alloc, "名称「{s}」在图鉴中有多个同星级 ID（{s}），清单取最小 ID {s}。", .{
                        name, joined, display_id,
                    }));
                }
            } else if (r.kind == .ambiguous) {
                var ids: std.ArrayList([]const u8) = .empty;
                for (r.candidates.?) |idx| try ids.append(alloc, try entryIdString(alloc, catalog.entries[idx]));
                const joined = try std.mem.join(alloc, ", ", ids.items);
                try notes.append(alloc, try std.fmt.allocPrint(alloc, "名称「{s}」在图鉴中对应多个 ID（{s}），保留分组行。", .{ name, joined }));
            } else if (r.kind == .fuzzy and r.distance > 0) {
                // 保留与 TS 相同的分支形态（fuzzy 已在上方处理）。
                const e = catalog.entries[r.entry_idx.?];
                const eid = try entryIdString(alloc, e);
                const ename = tc.fieldStr(e, "name") orelse "";
                try notes.append(alloc, try std.fmt.allocPrint(alloc, "名称「{s}」近似匹配到 {s}「{s}」（编辑距离 {d}），请核对。", .{
                    name, eid, ename, r.distance,
                }));
            } else if (r.kind == .unnamed) {
                try notes.append(alloc, try std.fmt.allocPrint(alloc, "未识别卡面组 {s}（{d}★，{d} 份）：详情页 OCR 名称未回填。", .{
                    raw_id_str, @as(i64, @intFromFloat(rarity)), copies,
                }));
            } else {
                try notes.append(alloc, try std.fmt.allocPrint(alloc, "名称「{s}」未能匹配图鉴（{d}★，{d} 份），保留分组行。", .{
                    name, @as(i64, @intFromFloat(rarity)), copies,
                }));
            }
            if (name.len == 0) name = "未识别名称";
        }
        if (is_exp) {
            display_id = try std.fmt.allocPrint(alloc, "exp-r{d}", .{@as(i64, @intFromFloat(rarity))});
            name = try std.fmt.allocPrint(alloc, "礼装经验卡 {d}★", .{@as(i64, @intFromFloat(rarity))});
        }

        const key = display_id;
        var row_idx: ?usize = by_key.get(key);
        if (row_idx == null) {
            const initial_name = if (resolved_name.len > 0) resolved_name else name;
            const unresolved: i64 = if (resolved != null and resolved.?.kind != .id) 1 else 0;
            try rows.append(alloc, .{
                .id = display_id,
                .name = initial_name,
                .rarity = rarity,
                .copies = 0,
                .mlb = 0,
                .not_mlb = 0,
                .mlb_unknown = 0,
                .locked = 0,
                .unlocked = 0,
                .lock_unknown = 0,
                .equipped = 0,
                .unequipped = 0,
                .equip_unknown = 0,
                .conflicts = 0,
                .unresolved = unresolved,
            });
            row_idx = rows.items.len - 1;
            try by_key.put(try alloc.dupe(u8, key), row_idx.?);
        }
        {
            const row = &rows.items[row_idx.?];
            row.copies += copies;
            row.mlb += numField(k, "mlb");
            row.not_mlb += numField(k, "notMlb");
            row.mlb_unknown += numField(k, "mlbUnknown");
            row.locked += numField(k, "locked");
            row.unlocked += numField(k, "unlocked");
            row.lock_unknown += numField(k, "lockUnknown");
            row.equipped += numField(k, "equipped");
            row.unequipped += numField(k, "unequipped");
            row.equip_unknown += numField(k, "equipUnknown");
            row.conflicts += numField(k, "conflicts");
            const kname = jsStringOrEmpty(alloc, tc.field(k, "name"));
            if (row.name.len == 0 and (kname.len > 0 or resolved_name.len > 0)) {
                row.name = if (resolved_name.len > 0) resolved_name else kname;
            }
        }
    }

    std.mem.sort(Row, rows.items, alloc, struct {
        fn lt(a: std.mem.Allocator, lhs: Row, rhs: Row) bool {
            if (rhs.rarity != lhs.rarity) return rhs.rarity < lhs.rarity;
            if (rhs.copies != lhs.copies) return rhs.copies < lhs.copies;
            const nc = tc.localeCompare(a, lhs.name, rhs.name);
            if (nc != .eq) return nc == .lt;
            return tc.localeCompare(a, lhs.id, rhs.id) == .lt;
        }
    }.lt);

    var total_copies: i64 = 0;
    var unresolved_groups: usize = 0;
    for (rows.items) |r| {
        total_copies += r.copies;
        if (r.unresolved > 0) unresolved_groups += 1;
        const name_s = if (r.name.len > 0) r.name else "未识别名称";
        try lines.append(alloc, try std.fmt.allocPrint(alloc, "| {s} | {s} | {d} | {d} | {s} | {s} | {s} |", .{
            try esc(alloc, r.id),
            try esc(alloc, name_s),
            @as(i64, @intFromFloat(r.rarity)),
            r.copies,
            try fmtStatus(alloc, r.mlb, r.not_mlb, r.mlb_unknown),
            try fmtStatus(alloc, r.locked, r.unlocked, r.lock_unknown),
            try fmtStatus(alloc, r.equipped, r.unequipped, r.equip_unknown),
        }));
    }
    try lines.append(alloc, "");
    try lines.append(alloc, try std.fmt.allocPrint(alloc, "- 份数合计：**{d}**；种类：**{d}**；未完全解析名称/ID的组：{d}。", .{
        total_copies, rows.items.len, unresolved_groups,
    }));
    if (notes.items.len > 0) {
        try lines.append(alloc, "");
        try lines.append(alloc, "> 名称/ID 待核对：");
        for (notes.items) |n| try lines.append(alloc, try std.fmt.allocPrint(alloc, "> - {s}", .{n}));
    }
    try lines.append(alloc, "");
}

fn jsTemplate(alloc: std.mem.Allocator, v: ?tc.Value) ![]const u8 {
    const x = v orelse return "undefined";
    return jsString(alloc, x);
}

fn truthy(v: tc.Value) bool {
    return switch (v) {
        .null => false,
        .bool => |b| b,
        .integer => |i| i != 0,
        .float => |f| f != 0,
        .string => |s| s.len > 0,
        .array => |a| a.items.len > 0,
        .object => |o| o.count() > 0,
        .number_string => |s| !std.mem.eql(u8, s, "0"),
    };
}

pub fn main(init: std.process.Init) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(alloc);

    const data_dir = tc.envOr(init, "AUTOMATION_DATA_DIR", "zig-out/bin");
    const in_path = if (args.len > 1 and args[1].len > 0)
        args[1]
    else
        try std.fmt.allocPrint(alloc, "{s}/equip_audit.json", .{data_dir});
    const out_path = if (args.len > 2 and args[2].len > 0)
        args[2]
    else
        try std.fmt.allocPrint(alloc, "{s}/equip_checklist_enriched.md", .{std.fs.path.dirname(in_path) orelse "."});
    const catalog_path = tc.envOr(init, "FGO_EQUIP_CATALOG", default_catalog);

    const raw = try tc.readFileAlloc(alloc, io, in_path, 64 * 1024 * 1024);
    const audit = try tc.parseJson(alloc, raw);

    var catalog_entries: []tc.Value = &.{};
    if (tc.readFileAlloc(alloc, io, catalog_path, 256 * 1024 * 1024)) |cat_raw| {
        if (tc.parseJson(alloc, cat_raw)) |cat_json| {
            if (tc.field(cat_json, "equips")) |eq| {
                if (tc.jArr(eq)) |arr| catalog_entries = arr.items;
            }
        } else |_| {
            tc.printErr(alloc, io, "catalog 读取失败，名称无法反查图鉴ID: parse error\n", .{});
        }
    } else |_| {
        tc.printErr(alloc, io, "catalog 读取失败，名称无法反查图鉴ID: read error\n", .{});
    }
    const catalog = try Catalog.init(alloc, catalog_entries);

    var header: std.ArrayList([]const u8) = .empty;
    const epoch_val = tc.field(audit, "generated_at_epoch");
    const now = blk: {
        if (epoch_val) |ev| {
            if (truthy(ev)) {
                const secs: i64 = @intFromFloat(@trunc(tc.toF64(ev) orelse 0));
                break :blk try tc.reportTsUtc(alloc, secs);
            }
        }
        break :blk "—";
    };
    const basename = std.fs.path.basename(in_path);
    try header.append(alloc, "# 概念礼装盘点清单（可核对）");
    try header.append(alloc, "");
    try header.append(alloc, try std.fmt.allocPrint(alloc, "> 由 `games/fgo/tools/equip_report.zig` 从 `{s}` 生成（数据时间 {s}）。", .{ basename, now }));
    try header.append(alloc, "> 数据来源：游戏内「灵基一览 → 概念礼装」按种类筛选逐页扫描；星级/满破/锁定/装备中由卡面图标模板识别，未收录卡面点开详情页只读 OCR 名称。");
    try header.append(alloc, "> `满破/锁定/装备中` 列格式为「是/否/?未知」；`装备中` 仅所持栏位适用，保管室记为 0/0/0。");
    try header.append(alloc, "");

    const checks = tc.field(audit, "checksums") orelse tc.Value{ .object = std.json.ObjectMap.empty };
    try header.append(alloc, "## 校验");
    try header.append(alloc, "");

    const held_tab_s = try jsTemplate(alloc, tc.field(checks, "held_tab"));
    const held_cap_s = try jsTemplate(alloc, tc.field(checks, "held_cap"));
    const held_tab_disp = if (tc.field(checks, "held_tab")) |v| if (v == .null) "—" else held_tab_s else "—";
    const held_cap_disp = if (tc.field(checks, "held_cap")) |v| if (v == .null) "—" else held_cap_s else "—";
    const held_real_copies = if (tc.field(checks, "held_real_copies")) |v| if (v == .null) 0 else (tc.toI64(v) orelse 0) else 0;
    const held_exp_copies = if (tc.field(checks, "held_exp_copies")) |v| if (v == .null) 0 else (tc.toI64(v) orelse 0) else 0;
    const held_sum = if (tc.field(checks, "held_sum")) |v| if (v == .null) 0 else (tc.toI64(v) orelse 0) else 0;
    const held_sum_ok = if (tc.field(checks, "held_sum_ok")) |v| truthy(v) else false;
    try header.append(alloc, try std.fmt.allocPrint(alloc, "- 所持页签总数：{s} / {s}；实扫真礼装 {d} + 经验值礼装 {d} = {d}（{s}）。", .{
        held_tab_disp, held_cap_disp, held_real_copies, held_exp_copies, held_sum,
        if (held_sum_ok) "✅ 一致" else "⚠️ 不一致",
    }));

    if (tc.field(checks, "archive_tab")) |at| {
        if (at != .null) {
            const archive_tab_s = try jsTemplate(alloc, at);
            const archive_cap_disp = if (tc.field(checks, "archive_cap")) |v| if (v == .null) "—" else try jsTemplate(alloc, v) else "—";
            const arc_real = if (tc.field(checks, "archive_real_copies")) |v| if (v == .null) 0 else (tc.toI64(v) orelse 0) else 0;
            const arc_exp = if (tc.field(checks, "archive_exp_copies")) |v| if (v == .null) 0 else (tc.toI64(v) orelse 0) else 0;
            const arc_sum = if (tc.field(checks, "archive_sum")) |v| if (v == .null) 0 else (tc.toI64(v) orelse 0) else 0;
            const arc_ok = if (tc.field(checks, "archive_sum_ok")) |v| truthy(v) else false;
            try header.append(alloc, try std.fmt.allocPrint(alloc, "- 保管室页签总数：{s} / {s}；实扫真礼装 {d} + 经验值礼装 {d} = {d}（{s}）。", .{
                archive_tab_s, archive_cap_disp, arc_real, arc_exp, arc_sum,
                if (arc_ok) "✅ 一致" else "⚠️ 不一致",
            }));
        }
    }
    const unknown_name_resolved = if (tc.field(checks, "unknown_name_resolved")) |v| if (v == .null) 0 else (tc.toI64(v) orelse 0) else 0;
    const unknown_taps_used = if (tc.field(checks, "unknown_taps_used")) |v| if (v == .null) 0 else (tc.toI64(v) orelse 0) else 0;
    try header.append(alloc, try std.fmt.allocPrint(alloc, "- 未收录名称识别：{d} 组；详情页只读点击：{d} 次。", .{ unknown_name_resolved, unknown_taps_used }));

    const complete = tc.field(audit, "scan_complete") orelse tc.Value{ .object = std.json.ObjectMap.empty };
    try header.append(alloc, try std.fmt.allocPrint(alloc, "- 段完整：所持真礼装={s}，所持经验值={s}，保管室真礼装={s}，保管室经验值={s}。", .{
        try jsTemplate(alloc, tc.field(complete, "held_real")),
        try jsTemplate(alloc, tc.field(complete, "held_exp")),
        try jsTemplate(alloc, tc.field(complete, "archive_real")),
        try jsTemplate(alloc, tc.field(complete, "archive_exp")),
    }));

    if (tc.field(audit, "notes")) |notes_v| {
        if (tc.jArr(notes_v)) |notes_arr| {
            if (notes_arr.items.len > 0) {
                try header.append(alloc, "");
                try header.append(alloc, "> 流程备注：");
                for (notes_arr.items) |n| {
                    try header.append(alloc, try std.fmt.allocPrint(alloc, "> - {s}", .{try jsTemplate(alloc, n)}));
                }
            }
        }
    }
    try header.append(alloc, "");

    var sections: std.ArrayList([]const u8) = .empty;
    const section_defs = [_]struct { key: []const u8, label: []const u8, is_exp: bool }{
        .{ .key = "held_real", .label = "所持 · 真礼装", .is_exp = false },
        .{ .key = "held_exp", .label = "所持 · 礼装经验卡", .is_exp = true },
        .{ .key = "archive_real", .label = "灵基保管室 · 真礼装", .is_exp = false },
        .{ .key = "archive_exp", .label = "灵基保管室 · 礼装经验卡", .is_exp = true },
    };
    for (section_defs) |sd| {
        const cat = tc.field(audit, sd.key) orelse continue;
        // JS if (!cat) continue
        if (!truthy(cat)) continue;
        try summaryTable(alloc, cat, sd.label, sd.is_exp, &catalog, &sections);
    }

    var all: std.ArrayList([]const u8) = .empty;
    try all.appendSlice(alloc, header.items);
    try all.appendSlice(alloc, sections.items);
    const out = try std.mem.join(alloc, "\n", all.items);
    try tc.writeFile(io, out_path, out);
    tc.printOut(alloc, io, "written {s} ({d} chars)\n", .{ out_path, out.len });
}
