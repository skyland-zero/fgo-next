//! 从 Atlas Academy CN（nice_servant_lore.json）提取灵衣中文名，
//! 生成 games/fgo/tables/costumes.tsv。
//!
//! 仅保留 servantlist.tsv 中实际存在的灵衣 stem（f_<costumeId>0）。
//! 用法：zig build gen-costumes

const std = @import("std");
const tc = @import("tool_common.zig");

const servant_list_path = "games/fgo/tables/servantlist.tsv";
const out_path = "games/fgo/tables/costumes.tsv";
const lore_url = "https://api.atlasacademy.io/export/CN/nice_servant_lore.json";

const Want = struct {
    servant_id: []const u8,
    stem: []const u8,
    costume_id: []const u8,
};

const CostumeInfo = struct {
    short_name: []const u8,
    name: []const u8,
};

fn isOk(status: u16) bool {
    return status >= 200 and status < 300;
}

fn loadWanted(alloc: std.mem.Allocator, io: std.Io) !std.ArrayList(Want) {
    var entries: std.ArrayList(Want) = .empty;
    const raw = try tc.readFileAlloc(alloc, io, servant_list_path, 64 * 1024 * 1024);
    const lines = try tc.splitLines(alloc, raw);
    if (lines.items.len <= 1) return entries;
    for (lines.items[1..]) |line| {
        if (line.len == 0) continue;
        const cols = try splitTabs(alloc, line);
        if (cols.len < 6) continue;
        const sid = std.mem.trim(u8, cols[0], " \t\r\n");
        const base_prefix = try std.fmt.allocPrint(alloc, "f_{s}", .{sid});
        var stems = std.mem.splitScalar(u8, cols[5], ',');
        while (stems.next()) |raw_stem| {
            const stem = std.mem.trim(u8, raw_stem, " \t\r\n");
            if (stem.len == 0) continue;
            if (std.mem.startsWith(u8, stem, base_prefix) and stem.len == base_prefix.len + 1) continue;
            if (std.mem.startsWith(u8, stem, "f_") and std.mem.endsWith(u8, stem, "0") and stem.len > 3) {
                try entries.append(alloc, .{
                    .servant_id = try alloc.dupe(u8, sid),
                    .stem = try alloc.dupe(u8, stem),
                    .costume_id = try alloc.dupe(u8, stem[2 .. stem.len - 1]),
                });
            }
        }
    }
    return entries;
}

fn splitTabs(alloc: std.mem.Allocator, line: []const u8) ![][]const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= line.len) : (i += 1) {
        if (i == line.len or line[i] == '\t') {
            try out.append(alloc, line[start..i]);
            start = i + 1;
        }
    }
    return out.toOwnedSlice(alloc);
}

fn sanitizeCell(alloc: std.mem.Allocator, raw: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var in_ws = false;
    for (raw) |c| {
        if (c == '\t' or c == '\r' or c == '\n') {
            if (!in_ws) {
                try out.append(alloc, ' ');
                in_ws = true;
            }
        } else {
            try out.append(alloc, c);
            in_ws = false;
        }
    }
    return std.mem.trim(u8, out.items, " \t\r\n");
}

fn jsTruthyStr(v: ?[]const u8) []const u8 {
    const s = v orelse return "";
    return s;
}

fn mergeCostumes(
    alloc: std.mem.Allocator,
    map: *std.StringHashMap(CostumeInfo),
    sv: tc.Value,
) !void {
    const profile = tc.field(sv, "profile") orelse return;
    const cos = tc.field(profile, "costume") orelse return;
    const obj = tc.jObj(cos) orelse return;
    var it = obj.iterator();
    while (it.next()) |e| {
        const info = e.value_ptr.*;
        const raw_name = jsTruthyStr(tc.fieldStr(info, "name"));
        const raw_short = blk: {
            if (tc.fieldStr(info, "shortName")) |sn| {
                if (sn.len > 0) break :blk sn;
            }
            break :blk raw_name;
        };
        const name = try sanitizeCell(alloc, raw_name);
        const short_name = try sanitizeCell(alloc, raw_short);
        if (short_name.len == 0 and name.len == 0) continue;
        try map.put(try alloc.dupe(u8, e.key_ptr.*), .{
            .short_name = if (short_name.len > 0) short_name else name,
            .name = if (name.len > 0) name else short_name,
        });
    }
}

pub fn main(init: std.process.Init) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    const io = init.io;

    const wanted = try loadWanted(alloc, io);
    tc.printOut(alloc, io, "servantlist.tsv costume stems: {d}\n", .{wanted.items.len});

    var http = tc.Http.init(alloc, io, "automation/gen_costumes (personal automation project)");
    defer http.deinit();

    const res = try http.fetch(lore_url);
    if (!isOk(res.status)) {
        tc.printErr(alloc, io, "HTTP {d} fetching {s}\n", .{ res.status, lore_url });
        return error.HttpFailed;
    }
    const lore = try tc.parseJson(alloc, res.body);

    var by_costume_id = std.StringHashMap(CostumeInfo).init(alloc);
    if (tc.jArr(lore)) |arr| {
        for (arr.items) |sv| try mergeCostumes(alloc, &by_costume_id, sv);
    }
    tc.printOut(alloc, io, "Atlas CN costumes loaded: {d}\n", .{by_costume_id.count()});

    // 补齐缺失项（若存在未进 bulk lore 的灵衣 ID），按首次出现顺序处理 servantId。
    var missing_sids_seen = std.StringHashMap(void).init(alloc);
    var missing_sids: std.ArrayList([]const u8) = .empty;
    for (wanted.items) |w| {
        if (!by_costume_id.contains(w.costume_id) and !missing_sids_seen.contains(w.servant_id)) {
            try missing_sids_seen.put(w.servant_id, {});
            try missing_sids.append(alloc, w.servant_id);
        }
    }
    for (missing_sids.items) |sid| {
        const url = try std.fmt.allocPrint(alloc, "https://api.atlasacademy.io/nice/CN/servant/{s}?lore=true", .{sid});
        const r = http.fetch(url) catch continue;
        if (!isOk(r.status)) continue;
        const sv = tc.parseJson(alloc, r.body) catch continue;
        try mergeCostumes(alloc, &by_costume_id, sv);
    }

    var rows: std.ArrayList([]const u8) = .empty;
    var still_missing: std.ArrayList([]const u8) = .empty;
    var seen = std.StringHashMap(void).init(alloc);
    for (wanted.items) |w| {
        if (seen.contains(w.stem)) continue;
        try seen.put(w.stem, {});
        const info = by_costume_id.get(w.costume_id) orelse {
            try still_missing.append(alloc, try std.fmt.allocPrint(alloc, "{s}:{s}", .{ w.servant_id, w.stem }));
            continue;
        };
        try rows.append(alloc, try std.fmt.allocPrint(alloc, "{s}\t{s}\t{s}\t{s}\t{s}", .{
            w.stem, w.servant_id, w.costume_id, info.short_name, info.name,
        }));
    }

    std.mem.sort([]const u8, rows.items, {}, struct {
        fn lt(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.lt);

    var content: std.ArrayList(u8) = .empty;
    try content.appendSlice(alloc, "stem\tservant_id\tcostume_id\tshort_name\tname\n");
    for (rows.items) |r| {
        try content.appendSlice(alloc, r);
        try content.append(alloc, '\n');
    }
    try tc.writeFile(io, out_path, content.items);
    tc.printOut(alloc, io, "wrote {d} costumes -> {s}\n", .{ rows.items.len, out_path });
    if (still_missing.items.len > 0) {
        tc.printOut(alloc, io, "still missing ({d}): ", .{still_missing.items.len});
        for (still_missing.items[0..@min(20, still_missing.items.len)], 0..) |m, i| {
            if (i > 0) tc.printOut(alloc, io, ",", .{});
            tc.printOut(alloc, io, " {s}", .{m});
        }
        tc.printOut(alloc, io, "\n", .{});
    }
}
