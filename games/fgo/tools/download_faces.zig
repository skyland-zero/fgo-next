//! 全量下载各从者各阶段/服装官方立绘到 games/fgo/assets/portraits-src/<stem>.png（备源）。
//!
//! 清单来自 games/fgo/tables/servantlist.tsv 的 images 列；URL 来自 Atlas nice API
//! extraAssets.charaGraph：ascension["1".."4"]（及可能["5"]）对应阶段 0..4，
//! costume 以服装 id 为 key 对应 f_<服装id>0。
//! 已存在且为合法 PNG 则跳过；无 URL/失败进 games/fgo/assets/portraits-missing.txt。

const std = @import("std");
const tc = @import("tool_common.zig");

const out_dir = "games/fgo/assets/portraits-src";
const list_path = "games/fgo/tables/servantlist.tsv";
const missing_path = "games/fgo/assets/portraits-missing.txt";
const ua = "automation/dev-download_faces (personal automation project)";

fn isOk(status: u16) bool {
    return status >= 200 and status < 300;
}

fn isPng(bytes: ?[]const u8) bool {
    const b = bytes orelse return false;
    return b.len > 8000 and b[0] == 0x89 and b[1] == 0x50 and b[2] == 0x4e and b[3] == 0x47;
}

fn getJson(http: *tc.Http, alloc: std.mem.Allocator, url: []const u8) !tc.Value {
    var i: usize = 0;
    while (i < 5) : (i += 1) {
        const res = http.fetch(url) catch |err| {
            if (i == 4) return err;
            tc.sleepMs(http.io, 800 * (@as(i64, 1) << @intCast(i)));
            continue;
        };
        if (res.status == 429) {
            tc.sleepMs(http.io, 2000 * (@as(i64, 1) + @as(i64, @intCast(i))));
            continue;
        }
        if (!isOk(res.status)) {
            if (i == 4) return error.HttpFailed;
            tc.sleepMs(http.io, 800 * (@as(i64, 1) << @intCast(i)));
            continue;
        }
        return try tc.parseJson(alloc, res.body);
    }
    return error.RetryExhausted;
}

fn getBytes(http: *tc.Http, url: []const u8) !?[]u8 {
    var i: usize = 0;
    while (i < 5) : (i += 1) {
        const res = http.fetch(url) catch |err| {
            if (i == 4) return err;
            tc.sleepMs(http.io, 800 * (@as(i64, 1) << @intCast(i)));
            continue;
        };
        if (res.status == 404) return null;
        if (res.status == 429) {
            tc.sleepMs(http.io, 2000 * (@as(i64, 1) + @as(i64, @intCast(i))));
            continue;
        }
        if (!isOk(res.status)) {
            if (i == 4) return error.HttpFailed;
            tc.sleepMs(http.io, 800 * (@as(i64, 1) << @intCast(i)));
            continue;
        }
        return res.body;
    }
    return null;
}

fn buildStemMap(alloc: std.mem.Allocator, id: []const u8, j: tc.Value) !std.StringHashMap([]const u8) {
    var map = std.StringHashMap([]const u8).init(alloc);
    const extra = tc.field(j, "extraAssets") orelse return map;
    const cg = tc.field(extra, "charaGraph") orelse return map;
    if (tc.field(cg, "ascension")) |asc| {
        var s: usize = 0;
        while (s <= 4) : (s += 1) {
            var key_buf: [8]u8 = undefined;
            const key = std.fmt.bufPrint(&key_buf, "{d}", .{s + 1}) catch continue;
            if (tc.fieldStr(asc, key)) |u| {
                if (u.len > 0) {
                    const stem = try std.fmt.allocPrint(alloc, "f_{s}{d}", .{ id, s });
                    try map.put(stem, try alloc.dupe(u8, u));
                }
            }
        }
    }
    if (tc.field(cg, "costume")) |cos| {
        if (tc.jObj(cos)) |obj| {
            var it = obj.iterator();
            while (it.next()) |e| {
                const u = switch (e.value_ptr.*) {
                    .string => |s| s,
                    else => continue,
                };
                const stem = try std.fmt.allocPrint(alloc, "f_{s}0", .{e.key_ptr.*});
                try map.put(stem, try alloc.dupe(u8, u));
            }
        }
    }
    return map;
}

const Task = struct {
    id: []const u8,
    images: [][]const u8,
};

pub fn main(init: std.process.Init) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    const io = init.io;

    try std.Io.Dir.cwd().createDirPath(io, out_dir);
    const tsv = try tc.readFileAlloc(alloc, io, list_path, 64 * 1024 * 1024);
    const lines = try tc.splitLines(alloc, tsv);

    var tasks: std.ArrayList(Task) = .empty;
    if (lines.items.len > 1) {
        for (lines.items[1..]) |line| {
            if (line.len == 0) continue;
            const cols = try splitTabs(alloc, line);
            if (cols.len == 0) continue;
            const id = try alloc.dupe(u8, cols[0]);
            var images: std.ArrayList([]const u8) = .empty;
            if (cols.len > 5) {
                var it = std.mem.splitScalar(u8, cols[5], ',');
                while (it.next()) |stem| {
                    if (stem.len > 0) try images.append(alloc, try alloc.dupe(u8, stem));
                }
            }
            try tasks.append(alloc, .{ .id = id, .images = try images.toOwnedSlice(alloc) });
        }
    }

    var http = tc.Http.init(alloc, io, ua);
    defer http.deinit();

    var done: usize = 0;
    var downloaded: usize = 0;
    var skipped: usize = 0;
    var missing: std.ArrayList([]const u8) = .empty;

    for (tasks.items) |task| {
        const nice_url = try std.fmt.allocPrint(alloc, "https://api.atlasacademy.io/nice/JP/servant/{s}", .{task.id});
        const j = getJson(&http, alloc, nice_url) catch |err| {
            for (task.images) |stem| {
                try missing.append(alloc, try std.fmt.allocPrint(alloc, "{s} (nice: {s})", .{ stem, @errorName(err) }));
            }
            done += task.images.len;
            continue;
        };
        var map = try buildStemMap(alloc, task.id, j);
        for (task.images) |stem| {
            const dest = try std.fmt.allocPrint(alloc, "{s}/{s}.png", .{ out_dir, stem });
            if (tc.fileSize(io, dest)) |size| {
                if (size > 8000) {
                    skipped += 1;
                    done += 1;
                    continue;
                }
            }
            const url = map.get(stem) orelse {
                try missing.append(alloc, try std.fmt.allocPrint(alloc, "{s} (no url)", .{stem}));
                done += 1;
                continue;
            };
            const bytes = getBytes(&http, url) catch |err| {
                try missing.append(alloc, try std.fmt.allocPrint(alloc, "{s} ({s})", .{ stem, @errorName(err) }));
                done += 1;
                tc.sleepMs(io, 120);
                continue;
            };
            if (!isPng(bytes)) {
                try missing.append(alloc, try std.fmt.allocPrint(alloc, "{s} (bad png)", .{stem}));
                done += 1;
                continue;
            }
            try tc.writeFile(io, dest, bytes.?);
            downloaded += 1;
            done += 1;
            tc.sleepMs(io, 120);
        }
        if (done % 200 < 5) {
            tc.printOut(alloc, io, "progress done={d} downloaded={d} skipped={d} missing={d}\n", .{ done, downloaded, skipped, missing.items.len });
        }
        tc.sleepMs(io, 150);
    }

    var missing_content: std.ArrayList(u8) = .empty;
    for (missing.items) |m| {
        try missing_content.appendSlice(alloc, m);
        try missing_content.append(alloc, '\n');
    }
    if (missing.items.len == 0) try missing_content.append(alloc, '\n');
    try tc.writeFile(io, missing_path, missing_content.items);
    tc.printOut(alloc, io, "ALL DONE downloaded={d} skipped={d} missing={d}\n", .{ downloaded, skipped, missing.items.len });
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
