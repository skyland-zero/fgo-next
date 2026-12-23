//! 离线生成 FGO 国服导航单文件二进制表：games/fgo/tables/nav/world_nav.fnav
//!
//! 数据源：Atlas Academy CN `export/CN/nice_war.json`
//! 格式：FNAV v2（小端，头部 12B + gzip-9 流；全局字符串池 + 差分 zigzag varint）
//!
//! 用法：
//!   zig build gen-world-nav
//!   zig build gen-world-nav -- --input nice_war.json --out games/fgo/tables/nav/world_nav.fnav

const std = @import("std");
const tc = @import("tool_common.zig");
const flate = std.compress.flate;

const atlas_cn_war_url = "https://api.atlasacademy.io/export/CN/nice_war.json";
const default_out = "games/fgo/tables/nav/world_nav.fnav";

const WF_UNRELEASED_CN: u32 = 1 << 0;
const WF_HAS_2D_MAP: u32 = 1 << 1;
const WF_BLANK_EARTH: u32 = 1 << 2;
const WF_HAS_FREE_QUEST: u32 = 1 << 3;
const WF_IS_EVENT: u32 = 1 << 4;
const WF_MAIN_SCENARIO: u32 = 1 << 5;

const MF_HAS_IMAGE: u32 = 1 << 0;

const SF_BLANK_EARTH: u32 = 1 << 0;
const SF_GEO_DEG1000: u32 = 1 << 1;
const SF_DUP_NAME_ON_MAP: u32 = 1 << 2;

const QF_RAID: u32 = 1 << 0;
const QF_NO_CONTINUE: u32 = 1 << 1;
const QF_HIGH_DIFF: u32 = 1 << 2;
const QF_GRAND: u32 = 1 << 3;

fn qtypeCode(s: []const u8) u32 {
    if (std.mem.eql(u8, s, "main")) return 0;
    if (std.mem.eql(u8, s, "free")) return 1;
    if (std.mem.eql(u8, s, "event")) return 2;
    if (std.mem.eql(u8, s, "friendship")) return 3;
    if (std.mem.eql(u8, s, "heroBallad")) return 4;
    if (std.mem.eql(u8, s, "warBoard")) return 5;
    return 9;
}

fn afterClearCode(s: []const u8) u32 {
    if (std.mem.eql(u8, s, "close")) return 0;
    if (std.mem.eql(u8, s, "repeatFirst")) return 1;
    if (std.mem.eql(u8, s, "repeatLast")) return 2;
    if (std.mem.eql(u8, s, "resetInterval")) return 3;
    return 9;
}

fn cleanText(alloc: std.mem.Allocator, raw: ?[]const u8) ![]const u8 {
    const s = raw orelse return "";
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        if (c == '\r') {
            i += 1;
            continue;
        }
        if (c == '\n' or c == '\t') {
            while (i < s.len and (s[i] == '\n' or s[i] == '\t')) i += 1;
            try out.append(alloc, ' ');
            continue;
        }
        try out.append(alloc, c);
        i += 1;
    }
    return std.mem.trim(u8, out.items, " \t\r\n");
}

fn roundJs(f: f64) f64 {
    return @floor(f + 0.5);
}

fn clampI32F64(v: f64) i64 {
    if (!std.math.isFinite(v)) return 0;
    const r = roundJs(v);
    if (r < -2147483648.0) return -2147483648;
    if (r > 2147483647.0) return 2147483647;
    return @intFromFloat(r);
}

fn clampI32(v: i64) i32 {
    if (v < -2147483648) return -2147483648;
    if (v > 2147483647) return 2147483647;
    return @intCast(v);
}

fn parseRecommendLv(raw: ?tc.Value) u32 {
    const v = raw orelse return 0;
    switch (v) {
        .integer, .float, .number_string => {
            const f = tc.toF64(v) orelse return 0;
            if (!std.math.isFinite(f) or f <= 0) return 0;
            var r = roundJs(f);
            if (r > 65535) r = 65535;
            return @intFromFloat(r);
        },
        .string => |s| {
            // 正则 /\d+/：取首个数字串（如 "90+"、"90++"）。
            var start: ?usize = null;
            for (s, 0..) |c, i| {
                if (c >= '0' and c <= '9') {
                    if (start == null) start = i;
                } else if (start != null) {
                    break;
                }
            }
            const st = start orelse return 0;
            var en = st;
            while (en < s.len and s[en] >= '0' and s[en] <= '9') en += 1;
            const parsed = std.fmt.parseInt(u64, s[st..en], 10) catch return 0;
            return @intCast(@min(parsed, 65535));
        },
        else => return 0,
    }
}

fn jsToI32(v: ?tc.Value) i32 {
    const x = v orelse return 0;
    const f = tc.toF64(x) orelse return 0;
    if (!std.math.isFinite(f)) return 0;
    const t = @trunc(f);
    var m = @mod(t, 4294967296.0);
    if (m < 0) m += 4294967296.0;
    const u: u32 = @intFromFloat(m);
    return @bitCast(u);
}

fn jsToU32(v: ?tc.Value) u32 {
    const x = v orelse return 0;
    const f = tc.toF64(x) orelse return 0;
    if (!std.math.isFinite(f)) return 0;
    const t = @trunc(f);
    var m = @mod(t, 4294967296.0);
    if (m < 0) m += 4294967296.0;
    return @intFromFloat(m);
}

fn jsNumOr(v: ?tc.Value, default: f64) f64 {
    const x = v orelse return default;
    if (x == .null) return default;
    return tc.toF64(x) orelse default;
}

fn truthy(v: ?tc.Value) bool {
    const x = v orelse return false;
    return switch (x) {
        .null => false,
        .bool => |b| b,
        .integer => |i| i != 0,
        .float => |f| f != 0,
        .number_string => |s| !std.mem.eql(u8, s, "0"),
        .string => |s| s.len > 0,
        .array => |a| a.items.len > 0,
        .object => |o| o.count() > 0,
    };
}

fn strField(v: ?tc.Value) ?[]const u8 {
    const x = v orelse return null;
    return switch (x) {
        .string => |s| s,
        else => null,
    };
}

fn arrayField(v: tc.Value, key: []const u8) []const tc.Value {
    const f = tc.field(v, key) orelse return &.{};
    return switch (f) {
        .array => |a| a.items,
        else => &.{},
    };
}

fn arrayHasStr(items: []const tc.Value, s: []const u8) bool {
    for (items) |it| {
        switch (it) {
            .string => |v| if (std.mem.eql(u8, v, s)) return true,
            else => {},
        }
    }
    return false;
}

const VarintWriter = struct {
    alloc: std.mem.Allocator,
    bytes: std.ArrayList(u8) = .empty,

    fn u(self: *VarintWriter, value: u32) !void {
        var x = value;
        while (x >= 0x80) {
            try self.bytes.append(self.alloc, @intCast((x & 0x7f) | 0x80));
            x >>= 7;
        }
        try self.bytes.append(self.alloc, @intCast(x));
    }

    fn s(self: *VarintWriter, value: i64) !void {
        const i = clampI32(value);
        const uv: u32 = @bitCast(i);
        const z: u32 = @truncate((@as(u64, uv) << 1) ^ @as(u64, if (i < 0) 0xffffffff else 0));
        try self.u(z);
    }

    fn slice(self: *const VarintWriter) []const u8 {
        return self.bytes.items;
    }
};

const StringPool = struct {
    alloc: std.mem.Allocator,
    map: std.StringHashMap(u32),
    data: std.ArrayList(u8) = .empty,
    lens: std.ArrayList(u32) = .empty,

    fn init(alloc: std.mem.Allocator) StringPool {
        return .{ .alloc = alloc, .map = std.StringHashMap(u32).init(alloc) };
    }

    fn intern(self: *StringPool, raw: ?[]const u8) !u32 {
        const clean = try cleanText(self.alloc, raw);
        if (clean.len == 0) return 0;
        if (self.map.get(clean)) |existing| return existing;
        const id: u32 = @intCast(self.lens.items.len + 1);
        try self.map.put(clean, id);
        try self.data.appendSlice(self.alloc, clean);
        try self.lens.append(self.alloc, @intCast(clean.len));
        return id;
    }
};

fn extractAliases(alloc: std.mem.Allocator, spot: tc.Value, primary: []const u8) ![]const []const u8 {
    var seen = std.StringHashMap(void).init(alloc);
    if (primary.len > 0) try seen.put(primary, {});
    var out: std.ArrayList([]const u8) = .empty;
    for (arrayField(spot, "spotAdds")) |add| {
        const override = strField(tc.field(add, "overrideType")) orelse continue;
        if (!std.mem.eql(u8, override, "name")) continue;
        const txt = try cleanText(alloc, strField(tc.field(add, "targetText")));
        if (txt.len == 0 or seen.contains(txt)) continue;
        try seen.put(txt, {});
        try out.append(alloc, txt);
    }
    return out.toOwnedSlice(alloc);
}

fn computeWarFlags(war: tc.Value) u32 {
    const wflags = arrayField(war, "flags");
    const maps = arrayField(war, "maps");
    const spots = arrayField(war, "spots");
    var flags: u32 = 0;
    const war_id = tc.fieldF64(war, "id") orelse 0;
    if (war_id == 401) flags |= WF_BLANK_EARTH;
    if (arrayHasStr(wflags, "isEvent")) flags |= WF_IS_EVENT;
    if (arrayHasStr(wflags, "mainScenario")) flags |= WF_MAIN_SCENARIO;
    for (maps) |m| {
        const w = jsNumOr(tc.field(m, "mapImageW"), 0);
        const h = jsNumOr(tc.field(m, "mapImageH"), 0);
        if (w > 0 and h > 0 and truthy(tc.field(m, "mapImage"))) {
            flags |= WF_HAS_2D_MAP;
            break;
        }
    }
    outer: for (spots) |s| {
        for (arrayField(s, "quests")) |q| {
            if (strField(tc.field(q, "type"))) |t| {
                if (std.mem.eql(u8, t, "free")) {
                    flags |= WF_HAS_FREE_QUEST;
                    break :outer;
                }
            }
        }
    }
    if (war_id < 1000 and spots.len == 0 and (maps.len > 0 or arrayHasStr(wflags, "mainScenario"))) {
        flags |= WF_UNRELEASED_CN;
    }
    return flags;
}

const PayloadReader = struct {
    buf: []const u8,
    pos: usize = 0,

    fn readU(self: *PayloadReader) !u32 {
        var shift: u32 = 0;
        var res: u64 = 0;
        while (true) {
            if (self.pos >= self.buf.len) return error.EofInVarint;
            const b = self.buf[self.pos];
            self.pos += 1;
            res |= (@as(u64, b & 0x7f) << @intCast(@min(shift, 63)));
            if ((b & 0x80) == 0) return @truncate(res);
            shift += 7;
            if (shift > 35) return error.VarintOverflow;
        }
    }

    fn readS(self: *PayloadReader) !i32 {
        const z = try self.readU();
        const half: i32 = @bitCast(z >> 1);
        return half ^ (if ((z & 1) != 0) @as(i32, -1) else @as(i32, 0));
    }

    fn readSlice(self: *PayloadReader, len: usize) ![]const u8 {
        if (self.pos + len > self.buf.len) return error.Truncated;
        const s = self.buf[self.pos .. self.pos + len];
        self.pos += len;
        return s;
    }
};

const VerifyResult = struct {
    war_count: u32,
    str_count: u32,
    spots_checked: usize,
    quests_checked: usize,
};

fn verifyPayload(alloc: std.mem.Allocator, raw: []const u8) !VerifyResult {
    var r = PayloadReader{ .buf = raw };
    const str_count = try r.readU();
    const str_data_len = try r.readU();
    const str_lens = try alloc.alloc(u32, str_count);
    for (str_lens) |*l| l.* = try r.readU();
    const str_start = r.pos;
    _ = try r.readSlice(str_data_len);

    const getStr = struct {
        fn get(buf: []const u8, start: usize, lens: []const u32, sid: u32) ![]const u8 {
            if (sid == 0) return "";
            var off = start;
            var i: u32 = 1;
            while (i < sid) : (i += 1) off += lens[i - 1];
            const len = lens[sid - 1];
            if (off + len > buf.len) return error.BadStringId;
            return buf[off .. off + len];
        }
    }.get;

    const war_count = try r.readU();
    var prev_wid: u32 = 0;
    var spots_checked: usize = 0;
    var quests_checked: usize = 0;
    var found_fuyuki = false;
    var found_oc4 = false;
    var wi: u32 = 0;
    while (wi < war_count) : (wi += 1) {
        const wid = prev_wid +% try r.readU();
        prev_wid = wid;
        _ = try r.readU();
        const wflags = try r.readU();
        const name_sid = try r.readU();
        _ = try r.readU();
        const map_count = try r.readU();
        var pmid: i32 = 0;
        var mi: u32 = 0;
        while (mi < map_count) : (mi += 1) {
            pmid +%= try r.readS();
            _ = try r.readU();
            _ = try r.readU();
            _ = try r.readU();
        }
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
            _ = try r.readU();
            _ = try r.readU();
            const ac = try r.readU();
            var ai: u32 = 0;
            while (ai < ac) : (ai += 1) _ = try r.readU();
            const qc = try r.readU();
            var pqid: i32 = 0;
            var qi: u32 = 0;
            while (qi < qc) : (qi += 1) {
                pqid +%= try r.readS();
                _ = try r.readU();
                _ = try r.readS();
                _ = try r.readU();
                _ = try r.readU();
                _ = try r.readU();
                _ = try r.readU();
                _ = try r.readU();
                const pc = try r.readU();
                var pp: i32 = 0;
                var pi: u32 = 0;
                while (pi < pc) : (pi += 1) pp +%= try r.readS();
                quests_checked += 1;
            }
            spots_checked += 1;
        }
        const road_count = try r.readU();
        var rmid: i32 = 0;
        var rsrc: i32 = 0;
        var rdst: i32 = 0;
        var ri: u32 = 0;
        while (ri < road_count) : (ri += 1) {
            rmid +%= try r.readS();
            rsrc +%= try r.readS();
            rdst +%= try r.readS();
        }
        if (wid == 100) {
            const nm = try getStr(raw, str_start, str_lens, name_sid);
            if (std.mem.indexOf(u8, nm, "特异点") != null) found_fuyuki = true;
        }
        if (wid == 405 and (wflags & WF_HAS_2D_MAP) != 0) found_oc4 = true;
    }
    if (r.pos != raw.len) return error.TrailingBytes;
    if (!found_fuyuki or !found_oc4) return error.SanityCheckFailed;
    return .{
        .war_count = war_count,
        .str_count = str_count,
        .spots_checked = spots_checked,
        .quests_checked = quests_checked,
    };
}

const Args = struct { input: ?[]const u8, out: []const u8 };

fn parseArgs(alloc: std.mem.Allocator, io: std.Io, args: []const []const u8) !Args {
    var input: ?[]const u8 = null;
    var out: []const u8 = default_out;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--input") and i + 1 < args.len) {
            i += 1;
            input = args[i];
        } else if (std.mem.eql(u8, args[i], "--out") and i + 1 < args.len) {
            i += 1;
            out = args[i];
        } else if (std.mem.eql(u8, args[i], "--help") or std.mem.eql(u8, args[i], "-h")) {
            tc.printOut(alloc, io, "Usage: zig build gen-world-nav -- [--input nice_war.json] [--out world_nav.fnav]\n", .{});
            std.process.exit(0);
        }
    }
    return .{ .input = input, .out = out };
}

const Prepared = struct {
    s: tc.Value,
    primary: []const u8,
    aliases: []const []const u8,
    map_id: i32,
    keys: []const []const u8,
};

pub fn main(init: std.process.Init) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(alloc);
    const opts = try parseArgs(alloc, io, args);

    var http = tc.Http.init(alloc, io, "neo-fgo-nav-builder/2.0");
    defer http.deinit();

    var wars_value: tc.Value = undefined;
    if (opts.input) |input_path| {
        const raw = try tc.readFileAlloc(alloc, io, input_path, 256 * 1024 * 1024);
        wars_value = try tc.parseJson(alloc, raw);
    } else {
        tc.printOut(alloc, io, "fetching {s} ...\n", .{atlas_cn_war_url});
        const res = try http.fetch(atlas_cn_war_url);
        if (res.status < 200 or res.status >= 300) return error.HttpFailed;
        wars_value = try tc.parseJson(alloc, res.body);
    }
    const wars_arr = tc.jArr(wars_value) orelse return error.InvalidJson;
    if (wars_arr.items.len == 0) return error.InvalidJson;

    var wars: std.ArrayList(tc.Value) = .empty;
    try wars.appendSlice(alloc, wars_arr.items);
    std.mem.sort(tc.Value, wars.items, {}, struct {
        fn lt(_: void, a: tc.Value, b: tc.Value) bool {
            return jsToU32(tc.field(a, "id")) < jsToU32(tc.field(b, "id"));
        }
    }.lt);

    var pool = StringPool.init(alloc);
    var body = VarintWriter{ .alloc = alloc };
    var total_maps: usize = 0;
    var total_spots: usize = 0;
    var total_aliases: usize = 0;
    var total_quests: usize = 0;
    var total_roads: usize = 0;
    var dup_spots: usize = 0;

    try body.u(@intCast(wars.items.len));
    var prev_wid: u32 = 0;
    for (wars.items) |war| {
        const wid = jsToU32(tc.field(war, "id"));
        const wflags = computeWarFlags(war);
        const war_name = try cleanText(alloc, strField(tc.field(war, "name")));
        const is_blank_earth = (wflags & WF_BLANK_EARTH) != 0;
        const is_grand_war = std.mem.startsWith(u8, war_name, "冠位戴冠战");
        const maps = arrayField(war, "maps");
        const spots = arrayField(war, "spots");
        const roads = arrayField(war, "spotRoads");

        try body.u(wid -% prev_wid);
        prev_wid = wid;
        try body.u(jsToU32(tc.field(war, "parentWarId")));
        try body.u(wflags);
        try body.u(try pool.intern(strField(tc.field(war, "name"))));
        try body.u(try pool.intern(strField(tc.field(war, "longName"))));

        try body.u(@intCast(maps.len));
        var pmid: i32 = 0;
        for (maps) |m| {
            const mid = jsToI32(tc.field(m, "id"));
            try body.s(@as(i64, mid) - @as(i64, pmid));
            pmid = mid;
            try body.u(jsToU32(tc.field(m, "mapImageW")));
            try body.u(jsToU32(tc.field(m, "mapImageH")));
            try body.u(if (truthy(tc.field(m, "mapImage"))) MF_HAS_IMAGE else 0);
            total_maps += 1;
        }

        var map_name_count = std.StringHashMap(usize).init(alloc);
        var prepared: std.ArrayList(Prepared) = .empty;
        for (spots) |s| {
            const primary = try cleanText(alloc, strField(tc.field(s, "name")));
            const aliases = try extractAliases(alloc, s, primary);
            const map_id = jsToI32(tc.field(s, "mapId"));
            var keys_list: std.ArrayList([]const u8) = .empty;
            if (primary.len > 0) try keys_list.append(alloc, primary);
            for (aliases) |al| {
                if (al.len > 0) try keys_list.append(alloc, al);
            }
            const keys = try keys_list.toOwnedSlice(alloc);
            for (keys) |k| {
                const ck = try std.fmt.allocPrint(alloc, "{d}\x00{s}", .{ map_id, k });
                const cur = map_name_count.get(ck) orelse 0;
                try map_name_count.put(ck, cur + 1);
            }
            try prepared.append(alloc, .{
                .s = s,
                .primary = primary,
                .aliases = aliases,
                .map_id = map_id,
                .keys = keys,
            });
        }

        try body.u(@intCast(prepared.items.len));
        var psid: i32 = 0;
        var pmap: i32 = 0;
        var px: i32 = 0;
        var py: i32 = 0;
        const coord_scale: f64 = if (is_blank_earth) 1000 else 10;
        for (prepared.items) |p| {
            const sid = jsToI32(tc.field(p.s, "id"));
            try body.s(@as(i64, sid) - @as(i64, psid));
            psid = sid;
            try body.s(@as(i64, p.map_id) - @as(i64, pmap));
            pmap = p.map_id;
            const x: i32 = @intCast(clampI32F64(jsNumOr(tc.field(p.s, "x"), 0) * coord_scale));
            const y: i32 = @intCast(clampI32F64(jsNumOr(tc.field(p.s, "y"), 0) * coord_scale));
            try body.s(@as(i64, x) - @as(i64, px));
            px = x;
            try body.s(@as(i64, y) - @as(i64, py));
            py = y;

            var sf: u32 = 0;
            if (blk: {
                if (tc.field(p.s, "blankEarth")) |v| break :blk v == .bool and v.bool;
                break :blk false;
            }) sf |= SF_BLANK_EARTH;
            if (is_blank_earth) sf |= SF_GEO_DEG1000;
            var is_dup = false;
            for (p.keys) |k| {
                const ck = try std.fmt.allocPrint(alloc, "{d}\x00{s}", .{ p.map_id, k });
                if ((map_name_count.get(ck) orelse 0) > 1) is_dup = true;
            }
            if (is_dup) {
                sf |= SF_DUP_NAME_ON_MAP;
                dup_spots += 1;
            }
            try body.u(sf);
            try body.u(try pool.intern(p.primary));
            try body.u(@intCast(p.aliases.len));
            for (p.aliases) |al| {
                try body.u(try pool.intern(al));
                total_aliases += 1;
            }

            const qs = arrayField(p.s, "quests");
            try body.u(@intCast(qs.len));
            var pqid: i32 = 0;
            for (qs) |q| {
                const qid = jsToI32(tc.field(q, "id"));
                try body.s(@as(i64, qid) - @as(i64, pqid));
                pqid = qid;
                const qname = try cleanText(alloc, strField(tc.field(q, "name")));
                try body.u(try pool.intern(qname));
                const consume_type = strField(tc.field(q, "consumeType")) orelse "";
                if (std.mem.eql(u8, consume_type, "ap")) {
                    try body.s(clampI32F64(jsNumOr(tc.field(q, "consume"), 0)));
                } else {
                    try body.s(-1);
                }
                try body.u(jsToU32(tc.field(q, "chapterId")));
                try body.u(jsToU32(tc.field(q, "chapterSubId")));
                const rec_lv = parseRecommendLv(tc.field(q, "recommendLv"));
                try body.u(rec_lv);
                const qfl = arrayField(q, "flags");
                var qf: u32 = 0;
                const after_clear = strField(tc.field(q, "afterClear")) orelse "";
                if (arrayHasStr(qfl, "raid") and std.mem.eql(u8, after_clear, "repeatLast")) qf |= QF_RAID;
                if (arrayHasStr(qfl, "noContinue")) qf |= QF_NO_CONTINUE;
                if (rec_lv >= 90 or std.mem.indexOf(u8, qname, "高难") != null) qf |= QF_HIGH_DIFF;
                if (is_grand_war and std.mem.startsWith(u8, qname, "冠位钻研战")) qf |= QF_GRAND;
                try body.u(qf);
                const qt = qtypeCode(strField(tc.field(q, "type")) orelse "");
                const ac = afterClearCode(after_clear);
                try body.u((qt & 0x0f) | ((ac & 0x0f) << 4));

                var pre: std.ArrayList(i32) = .empty;
                for (arrayField(q, "releaseConditions")) |rc| {
                    const rctype = strField(tc.field(rc, "type")) orelse "";
                    const target = jsNumOr(tc.field(rc, "targetId"), 0);
                    if (std.mem.eql(u8, rctype, "questClear") and target > 0) {
                        const tid = jsToI32(tc.field(rc, "targetId"));
                        var exists = false;
                        for (pre.items) |v| {
                            if (v == tid) exists = true;
                        }
                        if (!exists) try pre.append(alloc, tid);
                    }
                }
                try body.u(@intCast(pre.items.len));
                var pp: i32 = 0;
                for (pre.items) |tid| {
                    try body.s(@as(i64, tid) - @as(i64, pp));
                    pp = tid;
                }
                total_quests += 1;
            }
            total_spots += 1;
        }

        try body.u(@intCast(roads.len));
        var rmid: i32 = 0;
        var rsrc: i32 = 0;
        var rdst: i32 = 0;
        for (roads) |rd| {
            const mid = jsToI32(tc.field(rd, "mapId"));
            const src = jsToI32(tc.field(rd, "srcSpotId"));
            const dst = jsToI32(tc.field(rd, "dstSpotId"));
            try body.s(@as(i64, mid) - @as(i64, rmid));
            rmid = mid;
            try body.s(@as(i64, src) - @as(i64, rsrc));
            rsrc = src;
            try body.s(@as(i64, dst) - @as(i64, rdst));
            rdst = dst;
            total_roads += 1;
        }
    }

    var str_header = VarintWriter{ .alloc = alloc };
    try str_header.u(@intCast(pool.lens.items.len));
    try str_header.u(@intCast(pool.data.items.len));
    for (pool.lens.items) |l| try str_header.u(l);

    var payload: std.ArrayList(u8) = .empty;
    try payload.appendSlice(alloc, str_header.slice());
    try payload.appendSlice(alloc, pool.data.items);
    try payload.appendSlice(alloc, body.slice());

    const chk = try verifyPayload(alloc, payload.items);

    const comp_buf = try alloc.alloc(u8, payload.items.len * 2 + 4096);
    var fw: std.Io.Writer = .fixed(comp_buf);
    var win: [flate.max_window_len]u8 = undefined;
    var comp = try flate.Compress.init(&fw, &win, .gzip, .level_9);
    try comp.writer.writeAll(payload.items);
    try comp.finish();
    const comp_slice = fw.buffered();

    var final_buf: std.ArrayList(u8) = .empty;
    try final_buf.ensureTotalCapacity(alloc, 12 + comp_slice.len);
    var header: [12]u8 = undefined;
    @memcpy(header[0..4], "FNAV");
    std.mem.writeInt(u16, header[4..6], 2, .little);
    std.mem.writeInt(u16, header[6..8], 0, .little);
    std.mem.writeInt(u32, header[8..12], @intCast(payload.items.len), .little);
    try final_buf.appendSlice(alloc, &header);
    try final_buf.appendSlice(alloc, comp_slice);

    try tc.writeFile(io, opts.out, final_buf.items);
    tc.printOut(alloc, io, "wrote {s}\n", .{opts.out});
    tc.printOut(alloc, io, "  size on disk   : {d:.1} KB ({d} bytes, raw {d:.1} KB)\n", .{
        @as(f64, @floatFromInt(final_buf.items.len)) / 1024.0,
        final_buf.items.len,
        @as(f64, @floatFromInt(payload.items.len)) / 1024.0,
    });
    tc.printOut(alloc, io, "  strings        : {d} ({d:.1} KB utf8)\n", .{
        chk.str_count, @as(f64, @floatFromInt(pool.data.items.len)) / 1024.0,
    });
    tc.printOut(alloc, io, "  wars/maps      : {d} wars, {d} maps\n", .{ chk.war_count, total_maps });
    tc.printOut(alloc, io, "  spots/aliases  : {d} spots, {d} aliases, {d} dup-name spots\n", .{ total_spots, total_aliases, dup_spots });
    tc.printOut(alloc, io, "  quests/roads   : {d} quests, {d} roads\n", .{ total_quests, total_roads });
}
