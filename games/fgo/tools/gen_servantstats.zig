//! 生成 games/fgo/tables/servantstats.tsv：从 Atlas Academy nice 接口拉取
//! 每骑 atkGrowth/hpGrowth（每级绝对值数组），供选人身份核验（选中页 HP/攻击力指纹）。
//!
//! 数据源：https://api.atlasacademy.io/nice/JP/servant/{id}
//! 可重复执行：已生成文件存在则跳过整轮（删文件重跑）。

const std = @import("std");
const tc = @import("tool_common.zig");

const out_path = "games/fgo/tables/servantstats.tsv";
const list_path = "games/fgo/tables/servantlist.tsv";
const ua = "automation/dev-gen_servantstats (personal automation project)";

fn isOk(status: u16) bool {
    return status >= 200 and status < 300;
}

fn numString(alloc: std.mem.Allocator, v: tc.Value) ![]const u8 {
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
        else => "",
    };
}

fn joinArray(alloc: std.mem.Allocator, arr: std.json.Array) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (arr.items, 0..) |v, i| {
        if (i > 0) try out.append(alloc, ',');
        try out.appendSlice(alloc, try numString(alloc, v));
    }
    return out.toOwnedSlice(alloc);
}

fn fetchNice(http: *tc.Http, alloc: std.mem.Allocator, id: []const u8) !?tc.Value {
    const url = try std.fmt.allocPrint(alloc, "https://api.atlasacademy.io/nice/JP/servant/{s}", .{id});
    var attempt: usize = 0;
    while (attempt < 3) : (attempt += 1) {
        const res = http.fetch(url) catch |err| {
            if (attempt == 2) return err;
            tc.sleepMs(http.io, 600 * (@as(i64, 1) << @intCast(attempt)));
            continue;
        };
        if (res.status == 404) return null;
        if (!isOk(res.status)) {
            if (attempt == 2) return error.HttpFailed;
            tc.sleepMs(http.io, 600 * (@as(i64, 1) << @intCast(attempt)));
            continue;
        }
        return try tc.parseJson(alloc, res.body);
    }
    return null;
}

pub fn main(init: std.process.Init) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    const io = init.io;

    if (tc.fileExists(io, out_path)) {
        tc.printOut(alloc, io, "exists, skip\n", .{});
        return;
    }

    const tsv = try tc.readFileAlloc(alloc, io, list_path, 64 * 1024 * 1024);
    const lines = try tc.splitLines(alloc, tsv);
    var ids: std.ArrayList([]const u8) = .empty;
    if (lines.items.len > 1) {
        for (lines.items[1..]) |line| {
            if (line.len == 0) continue;
            const tab = std.mem.indexOfScalar(u8, line, '\t') orelse line.len;
            const id = std.mem.trim(u8, line[0..tab], " \t\r\n");
            if (tc.isAllDigits(id)) try ids.append(alloc, try alloc.dupe(u8, id));
        }
    }
    tc.printOut(alloc, io, "servants={d}\n", .{ids.items.len});

    var http = tc.Http.init(alloc, io, ua);
    defer http.deinit();

    var rows = std.StringHashMap([]const u8).init(alloc);
    for (ids.items) |id| {
        const parsed = fetchNice(&http, alloc, id) catch |err| {
            tc.printOut(alloc, io, "fail {s} {s}\n", .{ id, @errorName(err) });
            continue;
        };
        const j = parsed orelse continue;
        const atk_v = tc.field(j, "atkGrowth") orelse continue;
        const hp_v = tc.field(j, "hpGrowth") orelse continue;
        const atk_arr = tc.jArr(atk_v) orelse continue;
        const hp_arr = tc.jArr(hp_v) orelse continue;
        const atk_s = try joinArray(alloc, atk_arr);
        const hp_s = try joinArray(alloc, hp_arr);
        const row = try std.fmt.allocPrint(alloc, "{s}\t{s}", .{ atk_s, hp_s });
        try rows.put(id, row);
        if (rows.count() % 50 == 0) tc.printOut(alloc, io, "progress rows={d}\n", .{rows.count()});
    }

    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(alloc, "id\tatk_growth\thp_growth\n");
    for (ids.items) |id| {
        if (rows.get(id)) |row| {
            try out.appendSlice(alloc, id);
            try out.append(alloc, '\t');
            try out.appendSlice(alloc, row);
            try out.append(alloc, '\n');
        }
    }
    try tc.writeFile(io, out_path, out.items);
    tc.printOut(alloc, io, "DONE rows={d} -> {s}\n", .{ rows.count(), out_path });
}
