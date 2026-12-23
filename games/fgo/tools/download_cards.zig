//! 下载从者立绘卡图的源 PNG 到 games/fgo/assets/cards-src
//! （转换由 games/fgo/tools/convert_cards.ps1 做，输出 games/fgo/cards/<id>.jpg）。
//!
//! 数据源：Atlas Academy JP CharaGraph（ascension 1）。
//! 规律未命中时回退官方 nice 接口 extraAssets.charaGraph.ascension 首个可用 URL。
//! 可重复执行：已下载且校验通过的文件自动跳过；失败清单见 games/fgo/assets/cards-missing.txt。

const std = @import("std");
const tc = @import("tool_common.zig");

const out_dir = "games/fgo/assets/cards-src";
const list_path = "games/fgo/tables/servantlist.tsv";
const missing_path = "games/fgo/assets/cards-missing.txt";
const ua = "automation/dev-download_cards (personal automation project)";

fn isPng(bytes: ?[]const u8) bool {
    const b = bytes orelse return false;
    return b.len > 8000 and b[0] == 0x89 and b[1] == 0x50 and b[2] == 0x4e and b[3] == 0x47;
}

fn isOk(status: u16) bool {
    return status >= 200 and status < 300;
}

fn getBytes(http: *tc.Http, _: std.mem.Allocator, url: []const u8, tries: usize) !?[]u8 {
    var last_err: ?anyerror = null;
    var i: usize = 0;
    while (i < tries) : (i += 1) {
        const res = http.fetch(url) catch |err| {
            last_err = err;
            if (i + 1 < tries) tc.sleepMs(http.io, 500 * (@as(i64, 1) << @intCast(i)));
            continue;
        };
        if (res.status == 404) return null;
        if (!isOk(res.status)) {
            last_err = error.HttpFailed;
            if (i + 1 < tries) tc.sleepMs(http.io, 500 * (@as(i64, 1) << @intCast(i)));
            continue;
        }
        return res.body;
    }
    return last_err orelse error.FetchFailed;
}

fn niceCardUrl(http: *tc.Http, alloc: std.mem.Allocator, id: []const u8) !?[]const u8 {
    const url = try std.fmt.allocPrint(alloc, "https://api.atlasacademy.io/nice/JP/servant/{s}", .{id});
    const res = http.fetch(url) catch return null;
    if (!isOk(res.status)) return null;
    const j = tc.parseJson(alloc, res.body) catch return null;
    const extra = tc.field(j, "extraAssets") orelse return null;
    const cg = tc.field(extra, "charaGraph") orelse return null;
    const asc = tc.field(cg, "ascension") orelse return null;
    const keys = [_][]const u8{ "1", "2", "3", "4" };
    for (keys) |k| {
        if (tc.fieldStr(asc, k)) |u| {
            if (u.len > 0) return u;
        }
    }
    return null;
}

const Result = enum { ok, skip, fail };

fn one(http: *tc.Http, alloc: std.mem.Allocator, id: []const u8) !Result {
    const dest = try std.fmt.allocPrint(alloc, "{s}/{s}.png", .{ out_dir, id });
    if (tc.fileSize(http.io, dest)) |size| {
        if (size > 8000) return .skip;
    }
    const direct = try std.fmt.allocPrint(alloc, "https://static.atlasacademy.io/JP/CharaGraph/{s}/{s}a@1.png", .{ id, id });
    var bytes = try getBytes(http, alloc, direct, 3);
    if (!isPng(bytes)) {
        const fallback_url = try niceCardUrl(http, alloc, id);
        if (fallback_url) |u| {
            bytes = try getBytes(http, alloc, u, 3);
        } else {
            return .fail;
        }
    }
    const data = bytes orelse return .fail;
    if (!isPng(data)) return .fail;
    try tc.writeFile(http.io, dest, data);
    return .ok;
}

pub fn main(init: std.process.Init) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    const io = init.io;

    const tsv = try tc.readFileAlloc(alloc, io, list_path, 64 * 1024 * 1024);
    const lines = try tc.splitLines(alloc, tsv);
    var ids: std.ArrayList([]const u8) = .empty;
    if (lines.items.len > 1) {
        for (lines.items[1..]) |line| {
            const tab = std.mem.indexOfScalar(u8, line, '\t') orelse line.len;
            const id = std.mem.trim(u8, line[0..tab], " \t\r\n");
            if (tc.isAllDigits(id)) try ids.append(alloc, try alloc.dupe(u8, id));
        }
    }
    try std.Io.Dir.cwd().createDirPath(io, out_dir);
    tc.printOut(alloc, io, "servants={d} out={s}\n", .{ ids.items.len, out_dir });

    var http = tc.Http.init(alloc, io, ua);
    defer http.deinit();

    var ok: usize = 0;
    var skip: usize = 0;
    var failed: std.ArrayList([]const u8) = .empty;
    for (ids.items) |id| {
        const r = one(&http, alloc, id) catch |err| {
            try failed.append(alloc, try std.fmt.allocPrint(alloc, "{s} ({s})", .{ id, @errorName(err) }));
            if ((ok + skip + failed.items.len) % 50 == 0) {
                tc.printOut(alloc, io, "progress ok={d} skip={d} fail={d}\n", .{ ok, skip, failed.items.len });
            }
            continue;
        };
        switch (r) {
            .ok => ok += 1,
            .skip => skip += 1,
            .fail => try failed.append(alloc, id),
        }
        if ((ok + skip + failed.items.len) % 50 == 0) {
            tc.printOut(alloc, io, "progress ok={d} skip={d} fail={d}\n", .{ ok, skip, failed.items.len });
        }
    }

    var missing_content: std.ArrayList(u8) = .empty;
    for (failed.items, 0..) |f, i| {
        if (i > 0) try missing_content.append(alloc, '\n');
        try missing_content.appendSlice(alloc, f);
    }
    if (failed.items.len > 0) try missing_content.append(alloc, '\n');
    try tc.writeFile(io, missing_path, missing_content.items);

    tc.printOut(alloc, io, "DONE ok={d} skip={d} fail={d}\n", .{ ok, skip, failed.items.len });
    if (failed.items.len > 0) {
        tc.printOut(alloc, io, "FAILED: ", .{});
        for (failed.items[0..@min(20, failed.items.len)], 0..) |f, i| {
            if (i > 0) tc.printOut(alloc, io, ", ", .{});
            tc.printOut(alloc, io, "{s}", .{f});
        }
        tc.printOut(alloc, io, "\n", .{});
    }
}
