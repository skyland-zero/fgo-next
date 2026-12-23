//! 从 Atlas Academy CN（nice_equip.json）抓取 5★ / 4★ / 3★ 概念礼装完整卡面，
//! 对 equiplist.tsv 中有但 CN API 尚未收录的条目自动从 Atlas Academy JP 补齐。
//!
//! 按源图原始比例（512×875 -> 360×615）转码为 WebP (q65, compression_level 6)
//! 落盘到 games/fgo/templates/equip_card_cn/<rarity>/<id>.webp，并生成 __meta__.json。
//!
//! 用法：
//!   zig build fetch-equip-cards -- [--rarities 5,4,3] [--jobs 8] [--q 65] [--force] [--limit N]

const std = @import("std");
const tc = @import("tool_common.zig");

const out_root = "games/fgo/templates/equip_card_cn";
const equip_tsv_path = "games/fgo/tables/equiplist.tsv";
const nice_equip_url = "https://api.atlasacademy.io/export/CN/nice_equip.json";
const jp_nice_equip_url = "https://api.atlasacademy.io/export/JP/nice_equip.json";
const ua = "automation/fetch_equip_cards (personal automation project)";

const fallback_url_id = "9408380";
const fallback_url = "https://static.atlasacademy.io/JP/CharaGraph/9408380/9408380a.png";

const Opts = struct {
    rarities: [6]bool = .{ false, false, false, true, true, true },
    jobs: usize = 8,
    quality: u8 = 65,
    force: bool = false,
    limit: usize = 0,
};

fn parseNumFloat(s: []const u8) ?f64 {
    const t = std.mem.trim(u8, s, " \t\r\n");
    if (t.len == 0) return null;
    return std.fmt.parseFloat(f64, t) catch null;
}

fn parseIntDefault(s: []const u8, default: i64) i64 {
    const t = std.mem.trim(u8, s, " \t\r\n");
    if (t.len == 0) return default;
    const f = std.fmt.parseFloat(f64, t) catch return default;
    if (!std.math.isFinite(f) or f == 0) return default;
    return @intFromFloat(@trunc(f));
}

fn parseArgs(alloc: std.mem.Allocator, io: std.Io, args: []const []const u8) !Opts {
    var opts = Opts{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--rarities") and i + 1 < args.len) {
            i += 1;
            var next = [_]bool{ false, false, false, false, false, false };
            var any = false;
            var it = std.mem.splitScalar(u8, args[i], ',');
            while (it.next()) |part| {
                const f = parseNumFloat(part) orelse continue;
                const n: i64 = @intFromFloat(@trunc(f));
                if (n == 3 or n == 4 or n == 5) {
                    next[@intCast(n)] = true;
                    any = true;
                }
            }
            if (any) opts.rarities = next;
        } else if (std.mem.eql(u8, a, "--jobs") and i + 1 < args.len) {
            i += 1;
            const v = parseIntDefault(args[i], 8);
            opts.jobs = @intCast(@max(1, @min(16, v)));
        } else if (std.mem.eql(u8, a, "--q") and i + 1 < args.len) {
            i += 1;
            const v = parseIntDefault(args[i], 65);
            opts.quality = @intCast(@max(1, @min(100, v)));
        } else if (std.mem.eql(u8, a, "--limit") and i + 1 < args.len) {
            i += 1;
            const v = parseIntDefault(args[i], 0);
            opts.limit = @intCast(@max(0, v));
        } else if (std.mem.eql(u8, a, "--force")) {
            opts.force = true;
        } else if (std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "-h")) {
            tc.printOut(alloc, io, "Usage: zig build fetch-equip-cards -- [--rarities 5,4,3] [--jobs 8] [--q 65] [--force] [--limit N]\n", .{});
            std.process.exit(0);
        } else {
            tc.printErr(alloc, io, "Unknown arg: {s}\n", .{a});
            return error.InvalidArgument;
        }
    }
    return opts;
}

fn isOk(status: u16) bool {
    return status >= 200 and status < 300;
}

fn flagLabel(flag: []const u8) ?[]const u8 {
    const pairs = [_][2][]const u8{
        .{ "normal", "通常" },
        .{ "svtEquipEvent", "活动" },
        .{ "svtEquipEventReward", "活动报酬" },
        .{ "svtEquipFriendShip", "羁绊礼装" },
        .{ "svtEquipChocolate", "情人节" },
        .{ "svtEquipCampaign", "纪念配布" },
        .{ "svtEquipManaExchange", "达芬奇工坊" },
        .{ "svtEquipExp", "礼装强化" },
        .{ "unknown", "其他" },
    };
    for (pairs) |p| {
        if (std.mem.eql(u8, p[0], flag)) return p[1];
    }
    return null;
}

fn firstCharaGraphUrl(equip: tc.Value) []const u8 {
    const extra = tc.field(equip, "extraAssets") orelse return "";
    const cg = tc.field(extra, "charaGraph") orelse return "";
    const eq = tc.field(cg, "equip") orelse return "";
    const obj = tc.jObj(eq) orelse return "";
    var it = obj.iterator();
    while (it.next()) |e| {
        switch (e.value_ptr.*) {
            .string => |s| {
                if (std.mem.startsWith(u8, s, "https://")) return s;
            },
            else => {},
        }
    }
    return "";
}

fn fetchWithRetry(http: *tc.Http, url: []const u8, retries: usize) ![]u8 {
    var last_err: anyerror = error.FetchFailed;
    var i: usize = 0;
    while (i < retries) : (i += 1) {
        const res = http.fetch(url) catch |err| {
            last_err = err;
            if (i + 1 < retries) tc.sleepMs(http.io, 600 * (@as(i64, @intCast(i)) + 1));
            continue;
        };
        if (!isOk(res.status)) {
            last_err = error.HttpFailed;
            if (i + 1 < retries) tc.sleepMs(http.io, 600 * (@as(i64, @intCast(i)) + 1));
            continue;
        }
        return res.body;
    }
    return last_err;
}

fn convertPngToWebp(
    alloc: std.mem.Allocator,
    io: std.Io,
    ffmpeg: []const u8,
    png_bytes: []const u8,
    out_path: []const u8,
    quality: u8,
) !void {
    const tmp_path = try std.fmt.allocPrint(alloc, "{s}.tmp", .{out_path});
    defer alloc.free(tmp_path);
    const src_path = try std.fmt.allocPrint(alloc, "{s}.src.tmp", .{out_path});
    defer alloc.free(src_path);
    try tc.writeFile(io, src_path, png_bytes);
    errdefer std.Io.Dir.cwd().deleteFile(io, src_path) catch {};
    defer std.Io.Dir.cwd().deleteFile(io, src_path) catch {};

    var q_buf: [8]u8 = undefined;
    const q_str = try std.fmt.bufPrint(&q_buf, "{d}", .{quality});
    const res = std.process.run(alloc, io, .{
        .argv = &.{
            ffmpeg,
            "-loglevel",
            "error",
            "-y",
            "-i",
            src_path,
            "-vf",
            "scale=360:-1:flags=lanczos",
            "-c:v",
            "libwebp",
            "-compression_level",
            "6",
            "-q:v",
            q_str,
            "-f",
            "webp",
            tmp_path,
        },
        .timeout = .{ .duration = .{ .raw = .fromSeconds(45), .clock = .awake } },
        .stdout_limit = .limited(1024 * 1024),
        .stderr_limit = .limited(256 * 1024),
    }) catch |err| {
        std.Io.Dir.cwd().deleteFile(io, tmp_path) catch {};
        return err;
    };
    defer alloc.free(res.stdout);
    defer alloc.free(res.stderr);
    const ok_exit = switch (res.term) {
        .exited => |code| code == 0,
        else => false,
    };
    const out_size = tc.fileSize(io, tmp_path) orelse 0;
    if (!ok_exit or out_size == 0) {
        std.Io.Dir.cwd().deleteFile(io, tmp_path) catch {};
        return error.FfmpegFailed;
    }
    try std.Io.Dir.cwd().rename(tmp_path, std.Io.Dir.cwd(), out_path, io);
}

const Item = struct {
    id: []const u8,
    no: i64,
    name: []const u8,
    rarity: i64,
    flag: []const u8,
    tag: []const u8,
    url: []const u8,
};

fn itemLess(_: void, a: Item, b: Item) bool {
    if (a.no != b.no) return a.no < b.no;
    return std.mem.order(u8, a.id, b.id) == .lt;
}

const Work = struct {
    io: std.Io,
    ffmpeg: []const u8,
    quality: u8,
    force: bool,
    dir: []const u8,
    items: []const Item,
    status: []std.atomic.Value(u8),
    next_idx: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),
};

fn workerMain(w: *Work) void {
    const alloc = std.heap.smp_allocator;
    var http = tc.Http.init(alloc, w.io, ua);
    defer http.deinit();
    while (true) {
        const idx = w.next_idx.fetchAdd(1, .monotonic);
        if (idx >= w.items.len) break;
        const it = w.items[idx];
        const out_path = std.fmt.allocPrint(alloc, "{s}/{s}.webp", .{ w.dir, it.id }) catch {
            w.status[idx].store(2, .monotonic);
            continue;
        };
        defer alloc.free(out_path);
        if (!w.force) {
            if (tc.fileSize(w.io, out_path)) |size| {
                if (size > 0) {
                    w.status[idx].store(1, .monotonic);
                    continue;
                }
            }
        }
        const primary = fetchWithRetry(&http, it.url, 3);
        var png: []u8 = undefined;
        if (primary) |bytes| {
            png = bytes;
        } else |_| {
            if (std.mem.eql(u8, it.id, fallback_url_id)) {
                png = fetchWithRetry(&http, fallback_url, 3) catch {
                    w.status[idx].store(2, .monotonic);
                    continue;
                };
            } else {
                w.status[idx].store(2, .monotonic);
                continue;
            }
        }
        defer alloc.free(png);
        convertPngToWebp(alloc, w.io, w.ffmpeg, png, out_path, w.quality) catch {
            w.status[idx].store(2, .monotonic);
            continue;
        };
        w.status[idx].store(3, .monotonic);
    }
}

fn appendJsonString(alloc: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    const q = try std.json.Stringify.valueAlloc(alloc, tc.Value{ .string = s }, .{});
    defer alloc.free(q);
    try out.appendSlice(alloc, q);
}

pub fn main(init: std.process.Init) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(alloc);
    const opts = try parseArgs(alloc, io, args);
    const ffmpeg = tc.envOr(init, "FFMPEG", "ffmpeg");

    var http = tc.Http.init(alloc, io, ua);
    defer http.deinit();

    tc.printOut(alloc, io, "[equip-cards] fetching {s}...\n", .{nice_equip_url});
    const res = try http.fetch(nice_equip_url);
    if (!isOk(res.status)) return error.HttpFailed;
    const all_equips = try tc.parseJson(alloc, res.body);
    const equips_arr = tc.jArr(all_equips) orelse return error.InvalidJson;

    var by_rarity = [_]std.ArrayList(Item){ .empty, .empty, .empty, .empty, .empty, .empty };
    var seen_ids = std.StringHashMap(void).init(alloc);

    for (equips_arr.items) |e| {
        const rarity_f = tc.fieldF64(e, "rarity") orelse 0;
        const r_i: i64 = if (std.math.isFinite(rarity_f)) @intFromFloat(@trunc(rarity_f)) else 0;
        if (r_i < 0 or r_i > 5 or !opts.rarities[@intCast(r_i)]) continue;
        const url = firstCharaGraphUrl(e);
        if (url.len == 0) continue;
        const id_v = tc.field(e, "id") orelse continue;
        const id = try jsString(alloc, id_v);
        const flag_raw = tc.fieldStr(e, "flag") orelse "unknown";
        const flag = if (flag_raw.len > 0) flag_raw else "unknown";
        try seen_ids.put(id, {});
        const no = tc.fieldI64(e, "collectionNo") orelse 0;
        const default_name = try jsString(alloc, id_v);
        const name_raw = tc.fieldStr(e, "name") orelse default_name;
        const name_src = if (name_raw.len > 0) name_raw else default_name;
        const name = try tc.trimCell(alloc, name_src);
        try by_rarity[@intCast(r_i)].append(alloc, .{
            .id = id,
            .no = no,
            .name = name,
            .rarity = r_i,
            .flag = try alloc.dupe(u8, flag),
            .tag = flagLabel(flag) orelse "其他",
            .url = try alloc.dupe(u8, url),
        });
    }

    // 补齐 equiplist.tsv 中存在但 Atlas CN nice_equip.json 尚未收录的 3★~5★ 礼装。
    if (tc.fileSize(io, equip_tsv_path) != null) {
        const tsv = try tc.readFileAlloc(alloc, io, equip_tsv_path, 64 * 1024 * 1024);
        const lines = try tc.splitLines(alloc, tsv);
        const Missing = struct { id: []const u8, no: i64, name: []const u8, r: i64, raw_tag: []const u8 };
        var tsv_missing: std.ArrayList(Missing) = .empty;
        if (lines.items.len > 1) {
            for (lines.items[1..]) |line| {
                if (std.mem.trim(u8, line, " \t\r\n").len == 0) continue;
                const cols = try splitTabs(alloc, line);
                const id = std.mem.trim(u8, if (cols.len > 0) cols[0] else "", " \t\r\n");
                const no_f = parseNumFloat(if (cols.len > 1) cols[1] else "") orelse 0;
                const no: i64 = if (std.math.isFinite(no_f)) @intFromFloat(@trunc(no_f)) else 0;
                const name_raw = if (cols.len > 2) cols[2] else "";
                const name = try tc.trimCell(alloc, name_raw);
                const r_f = parseNumFloat(if (cols.len > 3) cols[3] else "") orelse 0;
                const r_i: i64 = if (std.math.isFinite(r_f)) @intFromFloat(@trunc(r_f)) else 0;
                const raw_tag = std.mem.trim(u8, if (cols.len > 5) cols[5] else "", " \t\r\n");
                if (id.len == 0 or seen_ids.contains(id) or r_i < 0 or r_i > 5 or !opts.rarities[@intCast(r_i)]) continue;
                try tsv_missing.append(alloc, .{
                    .id = try alloc.dupe(u8, id),
                    .no = no,
                    .name = try alloc.dupe(u8, name),
                    .r = r_i,
                    .raw_tag = try alloc.dupe(u8, raw_tag),
                });
            }
        }
        if (tsv_missing.items.len > 0) {
            tc.printOut(alloc, io, "[equip-cards] {d} equiplist.tsv entries missing from CN; fetching {s}...\n", .{ tsv_missing.items.len, jp_nice_equip_url });
            const jp_res = try http.fetch(jp_nice_equip_url);
            if (!isOk(jp_res.status)) return error.HttpFailed;
            const jp_json = try tc.parseJson(alloc, jp_res.body);
            const jp_arr = tc.jArr(jp_json) orelse return error.InvalidJson;
            var jp_by_id = std.StringHashMap(tc.Value).init(alloc);
            for (jp_arr.items) |e| {
                const id_v = tc.field(e, "id") orelse continue;
                const id_s = try jsString(alloc, id_v);
                try jp_by_id.put(id_s, e);
            }
            var filled: usize = 0;
            var still_missing: std.ArrayList(Missing) = .empty;
            for (tsv_missing.items) |m| {
                const je = jp_by_id.get(m.id) orelse {
                    try still_missing.append(alloc, m);
                    continue;
                };
                const url = firstCharaGraphUrl(je);
                if (url.len == 0) {
                    try still_missing.append(alloc, m);
                    continue;
                }
                const flag_raw = tc.fieldStr(je, "flag") orelse "unknown";
                const flag = if (flag_raw.len > 0) flag_raw else "unknown";
                try seen_ids.put(m.id, {});
                const je_no = tc.fieldI64(je, "collectionNo") orelse 0;
                const je_name = blk: {
                    const raw = tc.fieldStr(je, "name") orelse m.id;
                    const src = if (raw.len > 0) raw else m.id;
                    break :blk try tc.trimCell(alloc, src);
                };
                const name = if (m.name.len > 0) m.name else je_name;
                const tag = flagLabel(flag) orelse (if (m.raw_tag.len > 0) m.raw_tag else "其他");
                try by_rarity[@intCast(m.r)].append(alloc, .{
                    .id = m.id,
                    .no = if (m.no != 0) m.no else je_no,
                    .name = name,
                    .rarity = m.r,
                    .flag = try alloc.dupe(u8, flag),
                    .tag = tag,
                    .url = try alloc.dupe(u8, url),
                });
                filled += 1;
            }
            tc.printOut(alloc, io, "[equip-cards] JP fallback filled {d}/{d} missing entries\n", .{ filled, tsv_missing.items.len });
            if (still_missing.items.len > 0) {
                tc.printOut(alloc, io, "[equip-cards] WARNING: {d} entries missing in both CN and JP\n", .{still_missing.items.len});
            }
        }
    }

    const rarities = [_]i64{ 5, 4, 3 };
    for (rarities) |r| {
        if (!opts.rarities[@intCast(r)]) continue;
        var items = try by_rarity[@intCast(r)].toOwnedSlice(alloc);
        std.mem.sort(Item, items, {}, itemLess);
        if (opts.limit > 0 and items.len > opts.limit) items = items[0..opts.limit];

        const dir = try std.fmt.allocPrint(alloc, "{s}/{d}", .{ out_root, r });
        try std.Io.Dir.cwd().createDirPath(io, dir);
        tc.printOut(alloc, io, "[equip-cards] rarity={d}: {d} cards -> {s}\n", .{ r, items.len, dir });

        const status = try alloc.alloc(std.atomic.Value(u8), items.len);
        for (status) |*s| s.* = std.atomic.Value(u8).init(0);
        var work = Work{
            .io = io,
            .ffmpeg = ffmpeg,
            .quality = opts.quality,
            .force = opts.force,
            .dir = dir,
            .items = items,
            .status = status,
        };
        const n_workers = @min(opts.jobs, @max(1, items.len));
        var threads: std.ArrayList(std.Thread) = .empty;
        for (0..n_workers) |_| {
            const t = try std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, workerMain, .{&work});
            try threads.append(alloc, t);
        }
        for (threads.items) |t| t.join();

        var succeeded: std.ArrayList(Item) = .empty;
        var downloaded: usize = 0;
        var skipped: usize = 0;
        var failed: usize = 0;
        for (items, 0..) |it, idx| {
            const st = status[idx].load(.monotonic);
            if (st == 1 or st == 3) {
                try succeeded.append(alloc, it);
                if (st == 3) downloaded += 1 else skipped += 1;
            } else if (st == 2) {
                failed += 1;
            }
        }
        std.mem.sort(Item, succeeded.items, {}, itemLess);

        var meta: std.ArrayList(u8) = .empty;
        try meta.append(alloc, '[');
        for (succeeded.items, 0..) |it, idx| {
            if (idx > 0) try meta.append(alloc, ',');
            try meta.appendSlice(alloc, "{\"id\":");
            try appendJsonString(alloc, &meta, it.id);
            try meta.appendSlice(alloc, try std.fmt.allocPrint(alloc, ",\"no\":{d},\"name\":", .{it.no}));
            try appendJsonString(alloc, &meta, it.name);
            try meta.appendSlice(alloc, try std.fmt.allocPrint(alloc, ",\"rarity\":{d},\"tag\":", .{it.rarity}));
            try appendJsonString(alloc, &meta, it.tag);
            try meta.appendSlice(alloc, ",\"flag\":");
            try appendJsonString(alloc, &meta, it.flag);
            try meta.append(alloc, '}');
        }
        try meta.append(alloc, ']');
        const meta_path = try std.fmt.allocPrint(alloc, "{s}/__meta__.json", .{dir});
        try tc.writeFile(io, meta_path, meta.items);

        var total_bytes: u64 = 0;
        for (succeeded.items) |it| {
            const p = try std.fmt.allocPrint(alloc, "{s}/{s}.webp", .{ dir, it.id });
            total_bytes += tc.fileSize(io, p) orelse 0;
        }
        tc.printOut(alloc, io, "[equip-cards] r={d} done: ok={d} fail={d} size={d:.2} MiB (dl={d} skip={d})\n", .{
            r, succeeded.items.len, failed, @as(f64, @floatFromInt(total_bytes)) / (1024.0 * 1024.0), downloaded, skipped,
        });
        if (failed > 0 and opts.limit == 0) {
            tc.printErr(alloc, io, "[equip-cards] WARNING: rarity={d} had {d} failures\n", .{ r, failed });
        }
    }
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
        .null => "null",
        .bool => |b| if (b) "true" else "false",
        else => "",
    };
}
