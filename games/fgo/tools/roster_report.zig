//! 生成可读的 4/5★ 从者详情清单（Markdown）。
//!
//! 用法：
//!   automation-roster-report.exe [servant_details.json] [out.md]
//!   zig build roster-report -- [servant_details.json] [out.md]
//!
//! 默认读取 `zig-out/bin/servant_details.json`，写出 `docs/servant-details.md`。

const std = @import("std");
const tc = @import("tool_common.zig");

const default_in = "zig-out/bin/servant_details.json";
const default_out = "docs/servant-details.md";

fn classCn(key: []const u8) ?[]const u8 {
    const pairs = [_][2][]const u8{
        .{ "saber", "剑士" },
        .{ "archer", "弓兵" },
        .{ "lancer", "枪兵" },
        .{ "rider", "骑兵" },
        .{ "caster", "术士" },
        .{ "assassin", "暗匿者" },
        .{ "berserker", "狂战士" },
        .{ "shielder", "盾兵" },
        .{ "ruler", "裁定者" },
        .{ "avenger", "复仇者" },
        .{ "moonCancer", "月之癌" },
        .{ "alterego", "他人格" },
        .{ "foreigner", "降临者" },
        .{ "pretender", "伪阶" },
        .{ "beast", "兽" },
        .{ "unBeast", "UnBeast" },
        .{ "beastEresh", "兽" },
    };
    for (pairs) |p| {
        if (std.mem.eql(u8, p[0], key)) return p[1];
    }
    return null;
}

fn valueIsPositiveNumber(v: ?tc.Value) bool {
    const x = v orelse return false;
    return switch (x) {
        .integer => |i| i > 0,
        .float => |f| f > 0,
        .number_string => |s| (std.fmt.parseFloat(f64, s) catch 0) > 0,
        else => false,
    };
}

fn valueIsNullOrZero(v: ?tc.Value) bool {
    const x = v orelse return true;
    return switch (x) {
        .null => true,
        .integer => |i| i == 0,
        .float => |f| f == 0,
        .number_string => |s| (std.fmt.parseFloat(f64, s) catch 0) == 0,
        else => false,
    };
}

fn fmtNum(alloc: std.mem.Allocator, v: tc.Value) ![]const u8 {
    return switch (v) {
        .integer => |i| std.fmt.allocPrint(alloc, "{d}", .{i}),
        .float => |f| blk: {
            if (std.math.isFinite(f) and @floor(f) == f and f >= -9.0e15 and f <= 9.0e15) {
                break :blk std.fmt.allocPrint(alloc, "{d}", .{@as(i64, @intFromFloat(f))});
            }
            break :blk std.fmt.allocPrint(alloc, "{d}", .{f});
        },
        .number_string => |s| s,
        .string => |s| s,
        .bool => |b| if (b) "true" else "false",
        else => "",
    };
}

fn fmtSkill(alloc: std.mem.Allocator, v: ?tc.Value) ![]const u8 {
    if (valueIsNullOrZero(v)) return "—";
    return fmtNum(alloc, v.?);
}

fn esc(alloc: std.mem.Allocator, s: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (s) |c| {
        if (c == '|') try out.appendSlice(alloc, "\\|") else try out.append(alloc, c);
    }
    return out.toOwnedSlice(alloc);
}

fn strOrEmpty(alloc: std.mem.Allocator, v: ?tc.Value) ![]const u8 {
    const x = v orelse return "";
    return switch (x) {
        .string => |s| s,
        .integer => |i| std.fmt.allocPrint(alloc, "{d}", .{i}),
        .float => |f| std.fmt.allocPrint(alloc, "{d}", .{f}),
        .bool => |b| if (b) "true" else "false",
        else => "",
    };
}

const Row = struct {
    collection_no: i64,
    id_str: []const u8,
    raw: tc.Value,
};

fn lessRow(_: void, a: Row, b: Row) bool {
    if (a.collection_no != b.collection_no) return a.collection_no < b.collection_no;
    return std.mem.order(u8, a.id_str, b.id_str) == .lt;
}

pub fn main(init: std.process.Init) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(alloc);

    const in_path = if (args.len > 1 and args[1].len > 0) args[1] else default_in;
    const out_path = if (args.len > 2 and args[2].len > 0) args[2] else default_out;

    const raw = try tc.readFileAlloc(alloc, io, in_path, 64 * 1024 * 1024);
    const data = try tc.parseJson(alloc, raw);

    var servants = std.ArrayList(tc.Value).empty;
    if (tc.field(data, "servants")) |sv| {
        if (tc.jArr(sv)) |arr| {
            try servants.appendSlice(alloc, arr.items);
        }
    }

    var by5 = std.ArrayList(Row).empty;
    var by4 = std.ArrayList(Row).empty;
    var np_dist = [_]usize{ 0, 0, 0, 0, 0, 0 };
    var with_level: usize = 0;
    var with_np: usize = 0;
    var full_skill3: usize = 0;
    var append_unlocked: usize = 0;
    var bond_max: i64 = 0;
    var null_skill_cells: usize = 0;

    for (servants.items) |s| {
        const rarity = tc.fieldI64(s, "rarity") orelse 0;
        const cno = tc.fieldI64(s, "collection_no") orelse 0;
        const id_str = try strOrEmpty(alloc, tc.field(s, "id"));
        if (rarity == 5) {
            try by5.append(alloc, .{ .collection_no = cno, .id_str = id_str, .raw = s });
        } else if (rarity == 4) {
            try by4.append(alloc, .{ .collection_no = cno, .id_str = id_str, .raw = s });
        }

        if ((tc.fieldF64(s, "level") orelse 0) > 0) with_level += 1;
        const np_level = tc.fieldI64(s, "np_level") orelse 0;
        if (np_level > 0) with_np += 1;
        if (np_level >= 1 and np_level <= 5) np_dist[@intCast(np_level)] += 1;

        const skills_val = tc.field(s, "skills");
        var all_pos = true;
        var saw_skills = false;
        if (skills_val) |sv| {
            if (tc.jArr(sv)) |arr| {
                saw_skills = true;
                for (arr.items) |v| {
                    if (!valueIsPositiveNumber(v)) all_pos = false;
                    if (valueIsNullOrZero(v)) null_skill_cells += 1;
                }
            }
        }
        if (!saw_skills) {
            // JS [].every(...) === true
            all_pos = true;
        }
        if (all_pos) full_skill3 += 1;

        if (tc.field(s, "append_skills")) |av| {
            if (tc.jArr(av)) |arr| {
                for (arr.items) |v| {
                    if (valueIsPositiveNumber(v)) {
                        append_unlocked += 1;
                        break;
                    }
                }
            }
        }
        const bond = tc.fieldI64(s, "bond_level") orelse 0;
        if (bond > bond_max) bond_max = bond;
    }

    std.mem.sort(Row, by5.items, {}, lessRow);
    std.mem.sort(Row, by4.items, {}, lessRow);

    const generated = blk: {
        if (tc.fieldF64(data, "generated_at_epoch")) |epoch_f| {
            if (epoch_f != 0) {
                const secs: i64 = @intFromFloat(@trunc(epoch_f));
                break :blk try tc.reportTsUtc(alloc, secs);
            }
        }
        break :blk "—";
    };

    const basename = std.fs.path.basename(in_path);
    var lines: std.ArrayList([]const u8) = .empty;
    const total = servants.items.len;

    try lines.append(alloc, "# 持有 4★/5★ 从者详情清单");
    try lines.append(alloc, "");
    try lines.append(alloc, try std.fmt.allocPrint(alloc, "> 由 `games/fgo/tools/roster_report.zig` 从 `{s}` 生成（数据时间 {s}）。", .{ basename, generated }));
    try lines.append(alloc, "> 数据来源：游戏内「灵基一览」筛选（稀有度 ★5/★4 + 种类=从者，排除强化素材）后逐名进入从者详情页 OCR 读取。");
    try lines.append(alloc, "> `—` 表示该技能未解放（开放条件未达成）或 OCR 未读出；追加技能未解放同样记为 `—`。");
    try lines.append(alloc, "");
    try lines.append(alloc, "## 汇总");
    try lines.append(alloc, "");
    try lines.append(alloc, try std.fmt.allocPrint(alloc, "- 4/5★ 从者总数：**{d}**（★5：{d}，★4：{d}）", .{ total, by5.items.len, by4.items.len }));
    try lines.append(alloc, try std.fmt.allocPrint(alloc, "- 等级读出：{d}/{d}；宝具等级读出：{d}/{d}", .{ with_level, total, with_np, total }));
    try lines.append(alloc, try std.fmt.allocPrint(alloc, "- 持有技能三槽全部读出：{d}/{d}（其余含未解放技能，输出 null）", .{ full_skill3, total }));
    try lines.append(alloc, try std.fmt.allocPrint(alloc, "- 已解放任意追加技能：{d}/{d}；最高羁绊等级：{d}", .{ append_unlocked, total, bond_max }));
    try lines.append(alloc, try std.fmt.allocPrint(alloc, "- 宝具等级分布：Lv.1={d}，Lv.2={d}，Lv.3={d}，Lv.4={d}，Lv.5={d}", .{ np_dist[1], np_dist[2], np_dist[3], np_dist[4], np_dist[5] }));
    const scan_complete = if (tc.field(data, "scan_complete")) |v| v else tc.Value{ .null = {} };
    const pages = if (tc.field(data, "pages")) |v| v else tc.Value{ .null = {} };
    const by_rarity_json = blk: {
        if (tc.field(data, "by_rarity")) |br| {
            if (tc.jObj(br) != null) {
                break :blk try tc.jsStringify(alloc, br);
            }
        }
        break :blk try alloc.dupe(u8, "{}");
    };
    const scan_s = try jsValueString(alloc, scan_complete);
    const pages_s = try jsValueString(alloc, pages);
    try lines.append(alloc, try std.fmt.allocPrint(alloc, "- JSON 统计：scan_complete={s}，pages={s}，by_rarity={s}", .{ scan_s, pages_s, by_rarity_json }));
    try lines.append(alloc, "");

    const groups = [_]struct { rarity: u8, rows: []Row }{
        .{ .rarity = 5, .rows = by5.items },
        .{ .rarity = 4, .rows = by4.items },
    };
    for (groups) |g| {
        if (g.rows.len == 0) continue;
        try lines.append(alloc, try std.fmt.allocPrint(alloc, "## ★{d}（{d} 名）", .{ g.rarity, g.rows.len }));
        try lines.append(alloc, "");
        try lines.append(alloc, "| # | 编号 | 从者 | 职阶 | 等级 | 宝具 | 技能 1/2/3 | 追加 1-5 | 羁绊 |");
        try lines.append(alloc, "|---:|---:|---|---|---|---|---|---|---|");
        for (g.rows) |r| {
            const s = r.raw;
            var sk_list: std.ArrayList([]const u8) = .empty;
            if (tc.field(s, "skills")) |sv| {
                if (tc.jArr(sv)) |arr| {
                    for (arr.items) |v| try sk_list.append(alloc, try fmtSkill(alloc, v));
                }
            }
            const sk = try std.mem.join(alloc, "/", sk_list.items);
            var ap_list: std.ArrayList([]const u8) = .empty;
            if (tc.field(s, "append_skills")) |av| {
                if (tc.jArr(av)) |arr| {
                    for (arr.items) |v| try ap_list.append(alloc, try fmtSkill(alloc, v));
                }
            }
            const ap = try std.mem.join(alloc, "/", ap_list.items);
            const class_raw = try strOrEmpty(alloc, tc.field(s, "class"));
            const cls = if (class_raw.len == 0) "—" else (classCn(class_raw) orelse class_raw);
            const name = try esc(alloc, try strOrEmpty(alloc, tc.field(s, "name")));
            const cls_esc = try esc(alloc, cls);
            const lvl = tc.fieldF64(s, "level") orelse 0;
            const lvl_cap = tc.fieldF64(s, "level_cap") orelse 0;
            const lvl_text = if (lvl > 0) blk: {
                if (lvl == lvl_cap) {
                    break :blk try std.fmt.allocPrint(alloc, "Lv.{d}", .{@as(i64, @intFromFloat(lvl))});
                }
                break :blk try std.fmt.allocPrint(alloc, "Lv.{d}/{d}", .{ @as(i64, @intFromFloat(lvl)), @as(i64, @intFromFloat(lvl_cap)) });
            } else "—";
            const row_np_level = tc.fieldI64(s, "np_level") orelse 0;
            const np_text = if (row_np_level > 0) try std.fmt.allocPrint(alloc, "Lv.{d}", .{row_np_level}) else "Lv.—";
            const cno_s = blk: {
                if (tc.field(s, "collection_no")) |v| {
                    if (v != .null) break :blk try jsValueString(alloc, v);
                }
                break :blk "";
            };
            const bond_s = blk: {
                if (tc.field(s, "bond_level")) |v| {
                    if (v != .null) break :blk try jsValueString(alloc, v);
                }
                break :blk "0";
            };
            try lines.append(alloc, try std.fmt.allocPrint(alloc, "| {s} | {s} | {s} | {s} | {s} | {s} | {s} | {s} | {s} |", .{
                cno_s, r.id_str, name, cls_esc, lvl_text, np_text, sk, ap, bond_s,
            }));
        }
        try lines.append(alloc, "");
    }

    const content = try std.mem.join(alloc, "\n", lines.items);
    const final = try std.fmt.allocPrint(alloc, "{s}\n", .{content});
    try tc.writeFile(io, out_path, final);
    tc.printOut(alloc, io, "wrote {s}: {d} servants ({d} × 5★, {d} × 4★)\n", .{ out_path, total, by5.items.len, by4.items.len });
}

fn jsValueString(alloc: std.mem.Allocator, v: tc.Value) ![]const u8 {
    return switch (v) {
        .null => "null",
        .bool => |b| if (b) "true" else "false",
        .integer => |i| std.fmt.allocPrint(alloc, "{d}", .{i}),
        .float => |f| blk: {
            if (std.math.isFinite(f) and @floor(f) == f and f >= -9.0e15 and f <= 9.0e15) {
                break :blk std.fmt.allocPrint(alloc, "{d}", .{@as(i64, @intFromFloat(f))});
            }
            break :blk std.fmt.allocPrint(alloc, "{d}", .{f});
        },
        .number_string => |s| s,
        .string => |s| s,
        .array, .object => try tc.jsStringify(alloc, v),
    };
}
