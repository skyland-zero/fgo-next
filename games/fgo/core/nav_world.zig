//! 国服导航单文件二进制表读取器（FNAV v2，2026-12-19）。
//!
//! 数据源：`games/fgo/tables/nav/world_nav.fnav`（由 `games/fgo/tools/gen_world_nav.mjs`
//! 从 Atlas Academy CN `export/CN/nice_war.json` 离线生成；~228 KB gzip，解压 ~608 KB）。
//!
//! 生命周期与性能：
//! - 懒加载单例（`std.Io.Mutex` 保护）：启动零开销；首次调用 `fgo.nav-query` 才解压一次。
//! - 校验文件 mtime + size：离线重新生成 `.fnav` 后无需重启 exe，下次查询自动热更新。
//! - 线性解码为扁平紧凑切片，`wars` 按 `war_id` 升序、`quest_index` 按 `quest_id` 升序，
//!   所有查询均为 O(log N) 二分，无需构建大型 HashMap。
//! - 单次 JSON 返回严格控制在 < 64 KB（对齐 QuickJS `call_native_fn` 缓冲上限）。

const std = @import("std");
const flate = std.compress.flate;

pub const default_rel_path = "games/fgo/tables/nav/world_nav.fnav";
const magic_bytes = "FNAV";
const expected_version: u16 = 2;
const max_file_bytes: usize = 8 * 1024 * 1024;
const max_raw_bytes: usize = 16 * 1024 * 1024;
const max_reply_bytes: usize = 60 * 1024;

// War flags（与 gen_world_nav.mjs 保持一致）
pub const wf_unreleased_cn: u32 = 1 << 0;
pub const wf_has_2d_map: u32 = 1 << 1;
pub const wf_blank_earth: u32 = 1 << 2;
pub const wf_has_free_quest: u32 = 1 << 3;
pub const wf_is_event: u32 = 1 << 4;
pub const wf_main_scenario: u32 = 1 << 5;

// Map flags
pub const mf_has_image: u32 = 1 << 0;

// Spot flags
pub const sf_blank_earth: u32 = 1 << 0;
pub const sf_geo_deg1000: u32 = 1 << 1;
pub const sf_dup_name_on_map: u32 = 1 << 2;

// Quest flags
pub const qf_raid: u16 = 1 << 0;
pub const qf_no_continue: u16 = 1 << 1;
pub const qf_high_diff: u16 = 1 << 2;
pub const qf_grand: u16 = 1 << 3;

pub const MapRec = struct {
    id: u32,
    w: u16,
    h: u16,
    flags: u32,
};

pub const SpotRec = struct {
    id: u32,
    map_id: u32,
    x_scaled: i32,
    y_scaled: i32,
    flags: u32,
    name_sid: u32,
    alias_off: u32,
    alias_count: u16,
    first_quest: u32,
    quest_count: u16,
};

pub const QuestRec = struct {
    id: u32,
    spot_id: u32,
    consume: i32,
    chapter_id: u32,
    chapter_sub_id: u16,
    recommend_lv: u16,
    flags: u16,
    qtype: u8,
    after_clear: u8,
    name_sid: u32,
    pre_off: u32,
    pre_count: u16,
};

pub const RoadRec = struct {
    map_id: u32,
    src_spot_id: u32,
    dst_spot_id: u32,
};

pub const WarRec = struct {
    id: u32,
    parent_war_id: u32,
    flags: u32,
    name_sid: u32,
    long_name_sid: u32,
    first_map: u32,
    map_count: u16,
    first_spot: u32,
    spot_count: u16,
    first_road: u32,
    road_count: u32,
};

pub const QuestIndexEntry = struct {
    quest_id: u32,
    war_idx: u32,
    spot_idx: u32,
    quest_idx: u32,
};

const Reader = struct {
    buf: []const u8,
    pos: usize = 0,

    fn readU(self: *Reader) !u32 {
        var shift: u5 = 0;
        var res: u32 = 0;
        while (true) {
            if (self.pos >= self.buf.len) return error.Truncated;
            const b = self.buf[self.pos];
            self.pos += 1;
            const chunk: u32 = b & 0x7f;
            if (shift >= 28 and (chunk > 0x0f)) return error.VarintOverflow;
            res |= chunk << shift;
            if ((b & 0x80) == 0) return res;
            if (shift >= 28) return error.VarintOverflow;
            shift += 7;
        }
    }

    fn readS(self: *Reader) !i32 {
        const z = try self.readU();
        const half: i32 = @bitCast(z >> 1);
        const sign: i32 = if ((z & 1) != 0) -1 else 0;
        return half ^ sign;
    }

    fn readSlice(self: *Reader, n: usize) ![]const u8 {
        if (n > self.buf.len -| self.pos) return error.Truncated;
        const s = self.buf[self.pos .. self.pos + n];
        self.pos += n;
        return s;
    }
};

pub const Db = struct {
    arena: std.heap.ArenaAllocator,
    path: []const u8,
    mtime_ns: i96,
    file_size: u64,
    strings: []const []const u8,
    wars: []const WarRec,
    maps: []const MapRec,
    spots: []const SpotRec,
    aliases: []const u32,
    quests: []const QuestRec,
    pre_ids: []const u32,
    roads: []const RoadRec,
    quest_index: []const QuestIndexEntry,

    fn deinit(self: *Db) void {
        self.arena.deinit();
    }

    pub fn str(self: *const Db, sid: u32) []const u8 {
        if (sid >= self.strings.len) return "";
        return self.strings[sid];
    }

    pub fn findWarIdx(self: *const Db, war_id: u32) ?usize {
        var lo: usize = 0;
        var hi: usize = self.wars.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const v = self.wars[mid].id;
            if (v == war_id) return mid;
            if (v < war_id) lo = mid + 1 else hi = mid;
        }
        return null;
    }

    pub fn findQuestEntry(self: *const Db, quest_id: u32) ?QuestIndexEntry {
        var lo: usize = 0;
        var hi: usize = self.quest_index.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const v = self.quest_index[mid].quest_id;
            if (v == quest_id) return self.quest_index[mid];
            if (v < quest_id) lo = mid + 1 else hi = mid;
        }
        return null;
    }
};

var cache_mutex: std.Io.Mutex = .init;
var cached_db: ?Db = null;

fn resolvePath(templates_dir: []const u8, buf: *[512]u8, io: std.Io) ?[]const u8 {
    if (templates_dir.len > 0) {
        if (std.fs.path.dirname(templates_dir)) |parent| {
            const candidate = std.fmt.bufPrint(buf, "{s}/tables/nav/world_nav.fnav", .{parent}) catch null;
            if (candidate) |c| {
                if (std.Io.Dir.cwd().statFile(io, c, .{})) |_| return c else |_| {}
            }
        }
    }
    if (std.Io.Dir.cwd().statFile(io, default_rel_path, .{})) |_| return default_rel_path else |_| {}
    return null;
}

fn loadDb(io: std.Io, path: []const u8, mtime_ns: i96, file_size: u64) !Db {
    // 临时 scratch arena 承载压缩字节、解压 payload、str_lens 与增长期 ArrayList，
    // 载入完毕立刻整块归还 OS，避免永久 Db.arena 膨胀到 7MB+（原始 fnav 仅 ~622KB）。
    var scratch = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer scratch.deinit();
    const salloc = scratch.allocator();

    const file_bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, salloc, .limited(max_file_bytes));
    if (file_bytes.len < 12 or !std.mem.eql(u8, file_bytes[0..4], magic_bytes)) return error.BadMagic;
    const ver = std.mem.readInt(u16, file_bytes[4..6], .little);
    if (ver != expected_version) return error.BadVersion;
    const raw_len = std.mem.readInt(u32, file_bytes[8..12], .little);
    if (raw_len > max_raw_bytes) return error.PayloadTooLarge;

    var freader = std.Io.Reader.fixed(file_bytes[12..]);
    var window: [flate.max_window_len]u8 = undefined;
    var decomp = flate.Decompress.init(&freader, .gzip, &window);
    const payload = try decomp.reader.allocRemaining(salloc, .limited(max_raw_bytes));
    if (payload.len != raw_len) return error.LengthMismatch;

    var r = Reader{ .buf = payload };
    const str_count = try r.readU();
    const str_data_len = try r.readU();
    const str_lens = try salloc.alloc(u32, str_count);
    for (str_lens) |*l| l.* = try r.readU();
    const str_blob_src = try r.readSlice(str_data_len);

    const war_count = try r.readU();
    var wars = try std.ArrayList(WarRec).initCapacity(salloc, war_count);
    var maps = std.ArrayList(MapRec).empty;
    var spots = std.ArrayList(SpotRec).empty;
    var aliases = std.ArrayList(u32).empty;
    var quests = std.ArrayList(QuestRec).empty;
    var pre_ids = std.ArrayList(u32).empty;
    var roads = std.ArrayList(RoadRec).empty;
    var quest_index = std.ArrayList(QuestIndexEntry).empty;

    var prev_wid: u32 = 0;
    var wi: u32 = 0;
    while (wi < war_count) : (wi += 1) {
        const w_delta = try r.readU();
        const wid = prev_wid +% w_delta;
        prev_wid = wid;
        const parent_wid = try r.readU();
        const wflags = try r.readU();
        const name_sid = try r.readU();
        const long_name_sid = try r.readU();

        const first_map: u32 = @intCast(maps.items.len);
        const map_count = try r.readU();
        var pmid: i32 = 0;
        var mi: u32 = 0;
        while (mi < map_count) : (mi += 1) {
            pmid +%= try r.readS();
            const mw = try r.readU();
            const mh = try r.readU();
            const mf = try r.readU();
            try maps.append(salloc, .{
                .id = @bitCast(pmid),
                .w = @intCast(@min(mw, 65535)),
                .h = @intCast(@min(mh, 65535)),
                .flags = mf,
            });
        }

        const first_spot: u32 = @intCast(spots.items.len);
        const spot_count = try r.readU();
        var psid: i32 = 0;
        var pmap: i32 = 0;
        var px: i32 = 0;
        var py: i32 = 0;
        var si: u32 = 0;
        while (si < spot_count) : (si += 1) {
            psid +%= try r.readS();
            pmap +%= try r.readS();
            px +%= try r.readS();
            py +%= try r.readS();
            const sf = try r.readU();
            const sname_sid = try r.readU();
            const alias_off: u32 = @intCast(aliases.items.len);
            const ac = try r.readU();
            var ai: u32 = 0;
            while (ai < ac) : (ai += 1) {
                try aliases.append(salloc, try r.readU());
            }

            const spot_idx: u32 = @intCast(spots.items.len);
            const first_q: u32 = @intCast(quests.items.len);
            const qc = try r.readU();
            var pqid: i32 = 0;
            var qi: u32 = 0;
            while (qi < qc) : (qi += 1) {
                pqid +%= try r.readS();
                const qid: u32 = @bitCast(pqid);
                const qname_sid = try r.readU();
                const consume = try r.readS();
                const chapter_id = try r.readU();
                const chapter_sub_id = try r.readU();
                const rec_lv = try r.readU();
                const qflags = try r.readU();
                const qa = try r.readU();
                const pre_off: u32 = @intCast(pre_ids.items.len);
                const pc = try r.readU();
                var pp: i32 = 0;
                var pi: u32 = 0;
                while (pi < pc) : (pi += 1) {
                    pp +%= try r.readS();
                    try pre_ids.append(salloc, @bitCast(pp));
                }
                const qidx: u32 = @intCast(quests.items.len);
                try quests.append(salloc, .{
                    .id = qid,
                    .spot_id = @bitCast(psid),
                    .consume = consume,
                    .chapter_id = chapter_id,
                    .chapter_sub_id = @intCast(@min(chapter_sub_id, 65535)),
                    .recommend_lv = @intCast(@min(rec_lv, 65535)),
                    .flags = @intCast(@min(qflags, 65535)),
                    .qtype = @intCast(qa & 0x0f),
                    .after_clear = @intCast((qa >> 4) & 0x0f),
                    .name_sid = qname_sid,
                    .pre_off = pre_off,
                    .pre_count = @intCast(@min(pc, 65535)),
                });
                try quest_index.append(salloc, .{
                    .quest_id = qid,
                    .war_idx = wi,
                    .spot_idx = spot_idx,
                    .quest_idx = qidx,
                });
            }

            try spots.append(salloc, .{
                .id = @bitCast(psid),
                .map_id = @bitCast(pmap),
                .x_scaled = px,
                .y_scaled = py,
                .flags = sf,
                .name_sid = sname_sid,
                .alias_off = alias_off,
                .alias_count = @intCast(@min(ac, 65535)),
                .first_quest = first_q,
                .quest_count = @intCast(@min(qc, 65535)),
            });
        }

        const first_road: u32 = @intCast(roads.items.len);
        const road_count = try r.readU();
        var rmid: i32 = 0;
        var rsrc: i32 = 0;
        var rdst: i32 = 0;
        var ri: u32 = 0;
        while (ri < road_count) : (ri += 1) {
            rmid +%= try r.readS();
            rsrc +%= try r.readS();
            rdst +%= try r.readS();
            try roads.append(salloc, .{
                .map_id = @bitCast(rmid),
                .src_spot_id = @bitCast(rsrc),
                .dst_spot_id = @bitCast(rdst),
            });
        }

        try wars.append(salloc, .{
            .id = wid,
            .parent_war_id = parent_wid,
            .flags = wflags,
            .name_sid = name_sid,
            .long_name_sid = long_name_sid,
            .first_map = first_map,
            .map_count = @intCast(@min(map_count, 65535)),
            .first_spot = first_spot,
            .spot_count = @intCast(@min(spot_count, 65535)),
            .first_road = first_road,
            .road_count = road_count,
        });
    }

    if (r.pos != payload.len) return error.TrailingBytes;

    // 排序 quest_index 以便 O(log N) 二分查找。
    std.sort.pdq(QuestIndexEntry, quest_index.items, {}, struct {
        fn lessThan(_: void, a: QuestIndexEntry, b: QuestIndexEntry) bool {
            return a.quest_id < b.quest_id;
        }
    }.lessThan);

    // 仅把精确尺寸的最终切片拷入永久 arena。
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    errdefer arena.deinit();
    const alloc = arena.allocator();

    const str_blob = try alloc.dupe(u8, str_blob_src);
    const strings = try alloc.alloc([]const u8, str_count + 1);
    strings[0] = "";
    var soff: usize = 0;
    for (str_lens, 0..) |l, i| {
        if (l > str_blob.len -| soff) return error.Truncated;
        strings[i + 1] = str_blob[soff .. soff + l];
        soff += l;
    }

    return .{
        .arena = arena,
        .path = try alloc.dupe(u8, path),
        .mtime_ns = mtime_ns,
        .file_size = file_size,
        .strings = strings,
        .wars = try alloc.dupe(WarRec, wars.items),
        .maps = try alloc.dupe(MapRec, maps.items),
        .spots = try alloc.dupe(SpotRec, spots.items),
        .aliases = try alloc.dupe(u32, aliases.items),
        .quests = try alloc.dupe(QuestRec, quests.items),
        .pre_ids = try alloc.dupe(u32, pre_ids.items),
        .roads = try alloc.dupe(RoadRec, roads.items),
        .quest_index = try alloc.dupe(QuestIndexEntry, quest_index.items),
    };
}

var last_stat_ms: i64 = 0;

fn ensureLoaded(io: std.Io, templates_dir: []const u8) !*const Db {
    const now_ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).toNanoseconds(), std.time.ns_per_ms));
    if (cached_db) |*db| {
        if (last_stat_ms != 0 and now_ms - last_stat_ms < 5000) return db;
    }
    var path_buf: [512]u8 = undefined;
    const path = resolvePath(templates_dir, &path_buf, io) orelse return error.NavFileMissing;
    const st = try std.Io.Dir.cwd().statFile(io, path, .{});
    const mtime_ns: i96 = st.mtime.toNanoseconds();
    last_stat_ms = now_ms;

    if (cached_db) |*db| {
        if (db.mtime_ns == mtime_ns and db.file_size == st.size and std.mem.eql(u8, db.path, path)) {
            return db;
        }
        db.deinit();
        cached_db = null;
    }
    cached_db = try loadDb(io, path, mtime_ns, st.size);
    return &cached_db.?;
}

fn appendJsonStr(out: *std.ArrayList(u8), alloc: std.mem.Allocator, s: []const u8) !void {
    try out.append(alloc, '"');
    for (s) |c| {
        switch (c) {
            '"' => try out.appendSlice(alloc, "\\\""),
            '\\' => try out.appendSlice(alloc, "\\\\"),
            '\n' => try out.appendSlice(alloc, "\\n"),
            '\r' => try out.appendSlice(alloc, "\\r"),
            '\t' => try out.appendSlice(alloc, "\\t"),
            0...8, 11, 12, 14...31 => {
                var esc: [6]u8 = undefined;
                const txt = std.fmt.bufPrint(&esc, "\\u{x:0>4}", .{c}) catch unreachable;
                try out.appendSlice(alloc, txt);
            },
            else => try out.append(alloc, c),
        }
    }
    try out.append(alloc, '"');
}

fn qtypeName(code: u8) []const u8 {
    return switch (code) {
        0 => "main",
        1 => "free",
        2 => "event",
        3 => "friendship",
        4 => "heroBallad",
        5 => "warBoard",
        else => "other",
    };
}

fn afterClearName(code: u8) []const u8 {
    return switch (code) {
        0 => "close",
        1 => "repeatFirst",
        2 => "repeatLast",
        3 => "resetInterval",
        else => "other",
    };
}

fn appendQuestJson(out: *std.ArrayList(u8), alloc: std.mem.Allocator, db: *const Db, q: QuestRec) !void {
    try out.appendSlice(alloc, "{\"id\":");
    try out.print(alloc, "{d},\"spotId\":{d},\"name\":", .{ q.id, q.spot_id });
    try appendJsonStr(out, alloc, db.str(q.name_sid));
    try out.print(alloc, ",\"type\":\"{s}\",\"afterClear\":\"{s}\",\"consume\":{d},\"chapterId\":{d},\"chapterSubId\":{d},\"recommendLv\":{d},\"flags\":{d},\"pre\":[", .{
        qtypeName(q.qtype),
        afterClearName(q.after_clear),
        q.consume,
        q.chapter_id,
        q.chapter_sub_id,
        q.recommend_lv,
        q.flags,
    });
    const end = @min(q.pre_off + q.pre_count, db.pre_ids.len);
    for (db.pre_ids[q.pre_off..end], 0..) |pid, i| {
        if (i > 0) try out.append(alloc, ',');
        try out.print(alloc, "{d}", .{pid});
    }
    try out.appendSlice(alloc, "]}");
}

fn appendSpotJson(
    out: *std.ArrayList(u8),
    alloc: std.mem.Allocator,
    db: *const Db,
    s: SpotRec,
    include_quests: bool,
) !void {
    const scale: f64 = if ((s.flags & sf_geo_deg1000) != 0) 1000.0 else 10.0;
    const x: f64 = @as(f64, @floatFromInt(s.x_scaled)) / scale;
    const y: f64 = @as(f64, @floatFromInt(s.y_scaled)) / scale;
    try out.print(alloc, "{{\"id\":{d},\"mapId\":{d},\"x\":{d:.3},\"y\":{d:.3},\"flags\":{d},\"dupName\":{},\"blankEarth\":{},\"name\":", .{
        s.id,
        s.map_id,
        x,
        y,
        s.flags,
        (s.flags & sf_dup_name_on_map) != 0,
        (s.flags & sf_blank_earth) != 0,
    });
    try appendJsonStr(out, alloc, db.str(s.name_sid));
    try out.appendSlice(alloc, ",\"aliases\":[");
    const aend = @min(s.alias_off + s.alias_count, db.aliases.len);
    for (db.aliases[s.alias_off..aend], 0..) |sid, i| {
        if (i > 0) try out.append(alloc, ',');
        try appendJsonStr(out, alloc, db.str(sid));
    }
    try out.print(alloc, "],\"questCount\":{d}", .{s.quest_count});
    if (include_quests) {
        try out.appendSlice(alloc, ",\"quests\":[");
        const qend = @min(s.first_quest + s.quest_count, db.quests.len);
        for (db.quests[s.first_quest..qend], 0..) |q, i| {
            if (i > 0) try out.append(alloc, ',');
            try appendQuestJson(out, alloc, db, q);
        }
        try out.append(alloc, ']');
    }
    try out.append(alloc, '}');
}

fn spotMatchesName(db: *const Db, s: SpotRec, target: []const u8) bool {
    if (std.mem.eql(u8, db.str(s.name_sid), target)) return true;
    const aend = @min(s.alias_off + s.alias_count, db.aliases.len);
    for (db.aliases[s.alias_off..aend]) |sid| {
        if (std.mem.eql(u8, db.str(sid), target)) return true;
    }
    return false;
}

fn getOptU32(o: std.json.ObjectMap, key: []const u8) ?u32 {
    const v = o.get(key) orelse return null;
    if (v != .integer or v.integer < 0 or v.integer > std.math.maxInt(u32)) return null;
    return @intCast(v.integer);
}

fn getOptBool(o: std.json.ObjectMap, key: []const u8, default_val: bool) bool {
    const v = o.get(key) orelse return default_val;
    return if (v == .bool) v.bool else default_val;
}

fn getOptStr(o: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = o.get(key) orelse return null;
    return if (v == .string) v.string else null;
}

pub fn queryJson(
    alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    args_json: []const u8,
    out: *std.ArrayList(u8),
) !void {
    cache_mutex.lockUncancelable(io);
    defer cache_mutex.unlock(io);

    const db = ensureLoaded(io, templates_dir) catch |err| {
        try out.appendSlice(alloc, "{\"found\":false,\"loaded\":false,\"error\":");
        try appendJsonStr(out, alloc, @errorName(err));
        try out.append(alloc, '}');
        return;
    };

    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const parsed = try std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{});
    if (parsed.value != .object) return error.BadArgs;
    const o = parsed.value.object;
    const op = getOptStr(o, "op") orelse "stats";

    if (std.mem.eql(u8, op, "stats")) {
        try out.appendSlice(alloc, "{\"found\":true,\"loaded\":true,\"path\":");
        try appendJsonStr(out, alloc, db.path);
        try out.print(alloc, ",\"fileSize\":{d},\"wars\":{d},\"maps\":{d},\"spots\":{d},\"quests\":{d},\"roads\":{d},\"strings\":{d}}}", .{
            db.file_size,
            db.wars.len,
            db.maps.len,
            db.spots.len,
            db.quests.len,
            db.roads.len,
            db.strings.len -| 1,
        });
        return;
    }

    if (std.mem.eql(u8, op, "list_wars")) {
        const only_free = getOptBool(o, "onlyFree", false);
        const only_main = getOptBool(o, "onlyMain", false);
        const offset: usize = @intCast(getOptU32(o, "offset") orelse 0);
        const limit: usize = @intCast(@min(getOptU32(o, "limit") orelse 120, 250));
        try out.appendSlice(alloc, "{\"found\":true,\"total\":");
        try out.print(alloc, "{d},\"offset\":{d},\"wars\":[", .{ db.wars.len, offset });
        var matched: usize = 0;
        var emitted: usize = 0;
        var truncated = false;
        for (db.wars) |w| {
            if (only_free and (w.flags & wf_has_free_quest) == 0) continue;
            if (only_main and w.id >= 1000) continue;
            if (matched < offset) {
                matched += 1;
                continue;
            }
            if (emitted >= limit or out.items.len > max_reply_bytes) {
                truncated = true;
                break;
            }
            if (emitted > 0) try out.append(alloc, ',');
            try out.print(alloc, "{{\"id\":{d},\"parentWarId\":{d},\"flags\":{d},\"maps\":{d},\"spots\":{d},\"name\":", .{
                w.id,
                w.parent_war_id,
                w.flags,
                w.map_count,
                w.spot_count,
            });
            try appendJsonStr(out, alloc, db.str(w.name_sid));
            try out.appendSlice(alloc, ",\"longName\":");
            try appendJsonStr(out, alloc, db.str(w.long_name_sid));
            try out.append(alloc, '}');
            matched += 1;
            emitted += 1;
        }
        try out.print(alloc, "],\"truncated\":{}}}", .{truncated});
        return;
    }

    if (std.mem.eql(u8, op, "quest")) {
        const qid = getOptU32(o, "questId") orelse return error.MissingQuestId;
        const entry = db.findQuestEntry(qid) orelse {
            try out.appendSlice(alloc, "{\"found\":false}");
            return;
        };
        const w = db.wars[entry.war_idx];
        const s = db.spots[entry.spot_idx];
        const q = db.quests[entry.quest_idx];
        try out.print(alloc, "{{\"found\":true,\"warId\":{d},\"warFlags\":{d},\"warName\":", .{ w.id, w.flags });
        try appendJsonStr(out, alloc, db.str(w.name_sid));
        try out.appendSlice(alloc, ",\"spot\":");
        try appendSpotJson(out, alloc, db, s, false);
        try out.appendSlice(alloc, ",\"quest\":");
        try appendQuestJson(out, alloc, db, q);
        try out.append(alloc, '}');
        return;
    }

    if (std.mem.eql(u8, op, "spot")) {
        const war_id = getOptU32(o, "warId") orelse return error.MissingWarId;
        const spot_id = getOptU32(o, "spotId") orelse return error.MissingSpotId;
        const wi = db.findWarIdx(war_id) orelse {
            try out.appendSlice(alloc, "{\"found\":false}");
            return;
        };
        const w = db.wars[wi];
        const send = @min(w.first_spot + w.spot_count, db.spots.len);
        for (db.spots[w.first_spot..send]) |s| {
            if (s.id == spot_id) {
                try out.print(alloc, "{{\"found\":true,\"warId\":{d},\"spot\":", .{w.id});
                try appendSpotJson(out, alloc, db, s, true);
                try out.append(alloc, '}');
                return;
            }
        }
        try out.appendSlice(alloc, "{\"found\":false}");
        return;
    }

    if (std.mem.eql(u8, op, "find_spots")) {
        const war_id = getOptU32(o, "warId") orelse return error.MissingWarId;
        const name = getOptStr(o, "name") orelse return error.MissingName;
        const map_filter = getOptU32(o, "mapId");
        const include_quests = getOptBool(o, "includeQuests", true);
        const wi = db.findWarIdx(war_id) orelse {
            try out.appendSlice(alloc, "{\"found\":false,\"spots\":[]}");
            return;
        };
        const w = db.wars[wi];
        const send = @min(w.first_spot + w.spot_count, db.spots.len);
        try out.print(alloc, "{{\"found\":true,\"warId\":{d},\"spots\":[", .{w.id});
        var emitted: usize = 0;
        for (db.spots[w.first_spot..send]) |s| {
            if (map_filter) |mf| if (s.map_id != mf) continue;
            if (!spotMatchesName(db, s, name)) continue;
            if (out.items.len > max_reply_bytes) break;
            const before = out.items.len;
            if (emitted > 0) try out.append(alloc, ',');
            try appendSpotJson(out, alloc, db, s, include_quests);
            if (out.items.len > max_reply_bytes) {
                out.shrinkRetainingCapacity(before);
                break;
            }
            emitted += 1;
        }
        try out.appendSlice(alloc, "]}");
        return;
    }

    if (std.mem.eql(u8, op, "war")) {
        const war_id = getOptU32(o, "warId") orelse return error.MissingWarId;
        const map_filter = getOptU32(o, "mapId");
        const include_quests = getOptBool(o, "includeQuests", false);
        const include_roads = getOptBool(o, "includeRoads", false);
        const offset: usize = @intCast(getOptU32(o, "offset") orelse 0);
        const limit: usize = @intCast(@min(getOptU32(o, "limit") orelse 160, 400));

        const wi = db.findWarIdx(war_id) orelse {
            try out.appendSlice(alloc, "{\"found\":false}");
            return;
        };
        const w = db.wars[wi];
        try out.print(alloc, "{{\"found\":true,\"war\":{{\"id\":{d},\"parentWarId\":{d},\"flags\":{d},\"unreleasedCn\":{},\"has2dMap\":{},\"blankEarth\":{},\"hasFree\":{},\"name\":", .{
            w.id,
            w.parent_war_id,
            w.flags,
            (w.flags & wf_unreleased_cn) != 0,
            (w.flags & wf_has_2d_map) != 0,
            (w.flags & wf_blank_earth) != 0,
            (w.flags & wf_has_free_quest) != 0,
        });
        try appendJsonStr(out, alloc, db.str(w.name_sid));
        try out.appendSlice(alloc, ",\"longName\":");
        try appendJsonStr(out, alloc, db.str(w.long_name_sid));
        try out.appendSlice(alloc, "},\"maps\":[");
        const mend = @min(w.first_map + w.map_count, db.maps.len);
        for (db.maps[w.first_map..mend], 0..) |m, i| {
            if (i > 0) try out.append(alloc, ',');
            try out.print(alloc, "{{\"id\":{d},\"w\":{d},\"h\":{d},\"hasImage\":{}}}", .{
                m.id,
                m.w,
                m.h,
                (m.flags & mf_has_image) != 0,
            });
        }
        try out.print(alloc, "],\"spotTotal\":{d},\"offset\":{d},\"spots\":[", .{ w.spot_count, offset });
        const send = @min(w.first_spot + w.spot_count, db.spots.len);
        var matched: usize = 0;
        var emitted: usize = 0;
        var truncated = false;
        for (db.spots[w.first_spot..send]) |s| {
            if (map_filter) |mf| if (s.map_id != mf) continue;
            if (matched < offset) {
                matched += 1;
                continue;
            }
            if (emitted >= limit or out.items.len > max_reply_bytes) {
                truncated = true;
                break;
            }
            const before = out.items.len;
            if (emitted > 0) try out.append(alloc, ',');
            try appendSpotJson(out, alloc, db, s, include_quests);
            if (out.items.len > max_reply_bytes) {
                out.shrinkRetainingCapacity(before);
                truncated = true;
                break;
            }
            matched += 1;
            emitted += 1;
        }
        try out.print(alloc, "],\"truncated\":{}", .{truncated});
        if (include_roads and out.items.len < max_reply_bytes) {
            try out.appendSlice(alloc, ",\"roads\":[");
            const rend = @min(w.first_road + w.road_count, db.roads.len);
            for (db.roads[w.first_road..rend], 0..) |rd, i| {
                if (out.items.len > max_reply_bytes) break;
                if (i > 0) try out.append(alloc, ',');
                try out.print(alloc, "[{d},{d},{d}]", .{ rd.map_id, rd.src_spot_id, rd.dst_spot_id });
            }
            try out.append(alloc, ']');
        }
        try out.append(alloc, '}');
        return;
    }

    return error.UnknownOp;
}

/// HTTP 只读目录：列出已国服实装章节（无 QuickJS 60KB 截断限制）。
/// free_only=true 时仅返回含自由关卡的章节。
pub fn catalogWarsJson(
    alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    free_only: bool,
    out: *std.ArrayList(u8),
) !void {
    cache_mutex.lockUncancelable(io);
    defer cache_mutex.unlock(io);

    const db = ensureLoaded(io, templates_dir) catch {
        try out.appendSlice(alloc, "[]\n");
        return;
    };
    try out.append(alloc, '[');
    var emitted: usize = 0;
    for (db.wars) |w| {
        if ((w.flags & wf_unreleased_cn) != 0) continue;
        if (free_only and (w.flags & wf_has_free_quest) == 0) continue;
        if (emitted > 0) try out.append(alloc, ',');
        try out.print(alloc, "{{\"id\":{d},\"parent_war_id\":{d},\"has_free_quest\":{},\"is_event\":{},\"main_scenario\":{},\"blank_earth\":{},\"name\":", .{
            w.id,
            w.parent_war_id,
            (w.flags & wf_has_free_quest) != 0,
            (w.flags & wf_is_event) != 0,
            (w.flags & wf_main_scenario) != 0,
            (w.flags & wf_blank_earth) != 0,
        });
        try appendJsonStr(out, alloc, db.str(w.name_sid));
        try out.appendSlice(alloc, ",\"long_name\":");
        try appendJsonStr(out, alloc, db.str(w.long_name_sid));
        try out.append(alloc, '}');
        emitted += 1;
    }
    try out.appendSlice(alloc, "]\n");
}

/// HTTP 只读目录：列出指定章节内的地点与关卡（free_only=true 时仅返回自由关卡）。
pub fn catalogQuestsJson(
    alloc: std.mem.Allocator,
    io: std.Io,
    templates_dir: []const u8,
    war_id: u32,
    free_only: bool,
    out: *std.ArrayList(u8),
) !void {
    cache_mutex.lockUncancelable(io);
    defer cache_mutex.unlock(io);

    const db = ensureLoaded(io, templates_dir) catch {
        try out.appendSlice(alloc, "[]\n");
        return;
    };
    const wi = db.findWarIdx(war_id) orelse {
        try out.appendSlice(alloc, "[]\n");
        return;
    };
    const w = db.wars[wi];
    const send = @min(w.first_spot + w.spot_count, db.spots.len);
    try out.append(alloc, '[');
    var emitted: usize = 0;
    for (db.spots[w.first_spot..send]) |s| {
        const qend = @min(s.first_quest + s.quest_count, db.quests.len);
        const sname = db.str(s.name_sid);
        for (db.quests[s.first_quest..qend]) |q| {
            if (free_only and q.qtype != 1) continue;
            if (emitted > 0) try out.append(alloc, ',');
            try out.print(alloc, "{{\"quest_id\":{d},\"spot_id\":{d},\"war_id\":{d},\"consume\":{d},\"recommend_lv\":{d},\"type\":\"{s}\",\"spot_name\":", .{
                q.id,
                s.id,
                w.id,
                q.consume,
                q.recommend_lv,
                qtypeName(q.qtype),
            });
            try appendJsonStr(out, alloc, sname);
            try out.appendSlice(alloc, ",\"quest_name\":");
            try appendJsonStr(out, alloc, db.str(q.name_sid));
            try out.append(alloc, '}');
            emitted += 1;
        }
    }
    try out.appendSlice(alloc, "]\n");
}
