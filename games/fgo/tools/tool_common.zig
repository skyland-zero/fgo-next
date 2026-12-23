//! FGO 开发工具公共辅助：HTTP、文件、JSON、时间与输出。
//!
//! 仅服务 `games/fgo/tools/*.zig` 离线工具，不进入运行时与 `framework/`。

const std = @import("std");
const builtin = @import("builtin");

extern "kernel32" fn CompareStringEx(
    locale: [*:0]const u16,
    flags: u32,
    s1: [*]const u16,
    c1: c_int,
    s2: [*]const u16,
    c2: c_int,
    version: ?*anyopaque,
    reserved: ?*anyopaque,
    param: isize,
) c_int;

const zh_cn_locale = std.unicode.utf8ToUtf16LeStringLiteral("zh-CN");

/// 近似 JS `String.prototype.localeCompare`（默认中文拼音排序）。
/// Windows 走系统 zh-CN 排序规则；其他平台退回字节序。
pub fn localeCompare(alloc: std.mem.Allocator, a: []const u8, b: []const u8) std.math.Order {
    if (builtin.os.tag == .windows) {
        var abuf: [1024]u16 = undefined;
        var bbuf: [1024]u16 = undefined;
        const an = std.unicode.utf8ToUtf16Le(&abuf, a) catch return std.mem.order(u8, a, b);
        const bn = std.unicode.utf8ToUtf16Le(&bbuf, b) catch return std.mem.order(u8, a, b);
        const r = CompareStringEx(zh_cn_locale, 0, &abuf, @intCast(an), &bbuf, @intCast(bn), null, null, 0);
        const order: std.math.Order = if (r == 1) .lt else if (r == 2) .eq else if (r == 3) .gt else std.mem.order(u8, a, b);
        // Bun/Node 的 ICU zh 排序把汉字排在拉丁字母之前；Windows CompareStringEx 相反。
        // 在首个不同的字符处纠正该类别顺序（也覆盖共同前缀后的差异，如「英灵极点：BB」）。
        if (order != .eq) {
            if (firstDiffCodepoints(a, b)) |diff| {
                const ca = diff[0];
                const cb = diff[1];
                if (isHan(ca) and isLatinLetter(cb)) return .lt;
                if (isLatinLetter(ca) and isHan(cb)) return .gt;
            }
        }
        return order;
    }
    _ = alloc;
    return std.mem.order(u8, a, b);
}

fn firstDiffCodepoints(a: []const u8, b: []const u8) ?[2]u21 {
    var va = std.unicode.Utf8View.initUnchecked(a);
    var vb = std.unicode.Utf8View.initUnchecked(b);
    var ia = va.iterator();
    var ib = vb.iterator();
    while (true) {
        const ca = ia.nextCodepoint() orelse return null;
        const cb = ib.nextCodepoint() orelse return null;
        if (ca != cb) return .{ ca, cb };
    }
}

fn isHan(cp: u21) bool {
    return cp >= 0x3400 and cp <= 0x9fff;
}

fn isLatinLetter(cp: u21) bool {
    return (cp >= 'a' and cp <= 'z') or (cp >= 'A' and cp <= 'Z');
}

pub const Value = std.json.Value;

pub const HttpResponse = struct {
    status: u16,
    body: []u8,
};

pub const Http = struct {
    alloc: std.mem.Allocator,
    io: std.Io,
    user_agent: []const u8,
    client: std.http.Client,

    pub fn init(alloc: std.mem.Allocator, io: std.Io, user_agent: []const u8) Http {
        return .{
            .alloc = alloc,
            .io = io,
            .user_agent = user_agent,
            .client = .{ .allocator = alloc, .io = io },
        };
    }

    pub fn deinit(self: *Http) void {
        self.client.deinit();
    }

    pub fn fetch(self: *Http, url: []const u8) !HttpResponse {
        return self.fetchWithHeaders(url, &.{});
    }

    pub fn fetchWithHeaders(self: *Http, url: []const u8, extra: []const std.http.Header) !HttpResponse {
        var aw = std.Io.Writer.Allocating.init(self.alloc);
        errdefer aw.deinit();
        var headers_buf: [8]std.http.Header = undefined;
        headers_buf[0] = .{ .name = "user-agent", .value = self.user_agent };
        const n = @min(extra.len, headers_buf.len - 1);
        for (extra[0..n], 0..) |h, i| headers_buf[i + 1] = h;
        const res = try self.client.fetch(.{
            .location = .{ .url = url },
            .response_writer = &aw.writer,
            .extra_headers = headers_buf[0 .. n + 1],
        });
        return .{ .status = @backingInt(res.status), .body = try aw.toOwnedSlice() };
    }
};

pub fn sleepMs(io: std.Io, ms: i64) void {
    if (ms <= 0) return;
    io.sleep(.fromMilliseconds(ms), .awake) catch {};
}

pub fn printOut(alloc: std.mem.Allocator, io: std.Io, comptime fmt: []const u8, args: anytype) void {
    const text = std.fmt.allocPrint(alloc, fmt, args) catch return;
    defer alloc.free(text);
    std.Io.File.stdout().writeStreamingAll(io, text) catch {};
}

pub fn printErr(alloc: std.mem.Allocator, io: std.Io, comptime fmt: []const u8, args: anytype) void {
    const text = std.fmt.allocPrint(alloc, fmt, args) catch return;
    defer alloc.free(text);
    std.Io.File.stderr().writeStreamingAll(io, text) catch {};
}

pub fn fileExists(io: std.Io, path: []const u8) bool {
    const st = std.Io.Dir.cwd().statFile(io, path, .{}) catch return false;
    return st.kind == .file or st.kind == .sym_link;
}

pub fn fileSize(io: std.Io, path: []const u8) ?u64 {
    const st = std.Io.Dir.cwd().statFile(io, path, .{}) catch return null;
    return st.size;
}

pub fn readFileAlloc(alloc: std.mem.Allocator, io: std.Io, path: []const u8, limit: usize) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(limit));
}

pub fn writeFile(io: std.Io, path: []const u8, data: []const u8) !void {
    if (std.fs.path.dirname(path)) |dir| {
        if (dir.len > 0 and !std.mem.eql(u8, dir, ".")) {
            try std.Io.Dir.cwd().createDirPath(io, dir);
        }
    }
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = data });
}

pub fn copyFile(io: std.Io, src: []const u8, dst: []const u8) !void {
    var buf: [64 * 1024]u8 = undefined;
    var in_file = try std.Io.Dir.cwd().openFile(io, src, .{});
    defer in_file.close(io);
    var out_file = try std.Io.Dir.cwd().createFile(io, dst, .{});
    defer out_file.close(io);
    while (true) {
        const n = in_file.readStreaming(io, &.{&buf}) catch |err| switch (err) {
            error.EndOfStream => break,
            else => return err,
        };
        if (n == 0) break;
        try out_file.writeStreamingAll(io, buf[0..n]);
    }
}

pub fn parseJson(alloc: std.mem.Allocator, bytes: []const u8) !Value {
    var parsed = try std.json.parseFromSlice(Value, alloc, bytes, .{});
    // arena 调用方通常不需要 deinit；这里把解析结果保留在调用方 allocator 中，
    // 同时清理解析器自身可能创建的临时结构（若 allocator 为 arena，deinit 为空操作）。
    _ = &parsed;
    return parsed.value;
}

pub fn jStr(v: Value) ?[]const u8 {
    return switch (v) {
        .string => |s| s,
        else => null,
    };
}

pub fn jObj(v: Value) ?std.json.ObjectMap {
    return switch (v) {
        .object => |o| o,
        else => null,
    };
}

pub fn jArr(v: Value) ?std.json.Array {
    return switch (v) {
        .array => |a| a,
        else => null,
    };
}

pub fn field(v: Value, key: []const u8) ?Value {
    const o = jObj(v) orelse return null;
    return o.get(key);
}

pub fn fieldStr(v: Value, key: []const u8) ?[]const u8 {
    const x = field(v, key) orelse return null;
    return jStr(x);
}

pub fn toF64(v: Value) ?f64 {
    return switch (v) {
        .integer => |i| @floatFromInt(i),
        .float => |f| f,
        .number_string => |s| std.fmt.parseFloat(f64, s) catch null,
        .string => |s| blk: {
            const t = std.mem.trim(u8, s, " \t\r\n");
            if (t.len == 0) break :blk 0;
            break :blk std.fmt.parseFloat(f64, t) catch null;
        },
        .bool => |b| if (b) 1 else 0,
        .null => 0,
        else => null,
    };
}

pub fn toI64(v: Value) ?i64 {
    return switch (v) {
        .integer => |i| i,
        .float => |f| if (std.math.isFinite(f)) @intFromFloat(@trunc(f)) else null,
        .number_string => |s| blk: {
            const f = std.fmt.parseFloat(f64, s) catch break :blk null;
            break :blk if (std.math.isFinite(f)) @as(i64, @intFromFloat(@trunc(f))) else null;
        },
        .string => |s| blk: {
            const t = std.mem.trim(u8, s, " \t\r\n");
            if (t.len == 0) break :blk 0;
            if (std.fmt.parseInt(i64, t, 10)) |i| break :blk i else |_| {}
            const f = std.fmt.parseFloat(f64, t) catch break :blk null;
            break :blk if (std.math.isFinite(f)) @as(i64, @intFromFloat(@trunc(f))) else null;
        },
        .bool => |b| if (b) 1 else 0,
        .null => 0,
        else => null,
    };
}

pub fn fieldF64(v: Value, key: []const u8) ?f64 {
    const x = field(v, key) orelse return null;
    return toF64(x);
}

pub fn fieldI64(v: Value, key: []const u8) ?i64 {
    const x = field(v, key) orelse return null;
    return toI64(x);
}

pub fn fieldBool(v: Value, key: []const u8) ?bool {
    const x = field(v, key) orelse return null;
    return switch (x) {
        .bool => |b| b,
        else => null,
    };
}

pub fn isEmptyStr(s: ?[]const u8) bool {
    const v = s orelse return true;
    return v.len == 0;
}

pub fn concat(alloc: std.mem.Allocator, parts: []const []const u8) ![]u8 {
    var total: usize = 0;
    for (parts) |p| total += p.len;
    const out = try alloc.alloc(u8, total);
    var pos: usize = 0;
    for (parts) |p| {
        @memcpy(out[pos .. pos + p.len], p);
        pos += p.len;
    }
    return out;
}

pub fn fmtAlloc(alloc: std.mem.Allocator, comptime fmt: []const u8, args: anytype) ![]u8 {
    return std.fmt.allocPrint(alloc, fmt, args);
}

pub fn envGet(init: std.process.Init, key: []const u8) ?[]const u8 {
    return init.environ_map.get(key);
}

pub fn envOr(init: std.process.Init, key: []const u8, default: []const u8) []const u8 {
    const v = init.environ_map.get(key) orelse return default;
    if (v.len == 0) return default;
    return v;
}

pub fn nowEpochSeconds(io: std.Io) i64 {
    return std.Io.Timestamp.now(io, .real).toSeconds();
}

pub fn nowEpochMs(io: std.Io) i64 {
    const ns = std.Io.Timestamp.now(io, .real).toNanoseconds();
    return @intCast(@divTrunc(ns, std.time.ns_per_ms));
}

pub fn nowAwakeNs(io: std.Io) i128 {
    return @intCast(std.Io.Timestamp.now(io, .awake).toNanoseconds());
}

const DateTime = struct {
    year: u16,
    month: u8,
    day: u8,
    hour: u8,
    minute: u8,
    second: u8,
};

fn utcDateTime(epoch_seconds: i64) DateTime {
    const secs: u64 = if (epoch_seconds < 0) 0 else @intCast(epoch_seconds);
    const es: std.time.epoch.EpochSeconds = .{ .secs = secs };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    return .{
        .year = yd.year,
        .month = @backingInt(md.month),
        .day = md.day_index + 1,
        .hour = ds.getHoursIntoDay(),
        .minute = ds.getMinutesIntoHour(),
        .second = ds.getSecondsIntoMinute(),
    };
}

/// `2026-12-23T00:30:25Z`（Node `toISOString()` 去毫秒形式）。
pub fn isoUtc(alloc: std.mem.Allocator, epoch_seconds: i64) ![]u8 {
    const d = utcDateTime(epoch_seconds);
    return std.fmt.allocPrint(alloc, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}Z", .{
        d.year, d.month, d.day, d.hour, d.minute, d.second,
    });
}

/// 日志时间戳：`2026-12-23T00:30:25`。
pub fn logTs(alloc: std.mem.Allocator, epoch_seconds: i64) ![]u8 {
    const d = utcDateTime(epoch_seconds);
    return std.fmt.allocPrint(alloc, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}", .{
        d.year, d.month, d.day, d.hour, d.minute, d.second,
    });
}

/// 报告时间戳：`2026-12-23 00:30:25 UTC`。
pub fn reportTsUtc(alloc: std.mem.Allocator, epoch_seconds: i64) ![]u8 {
    const d = utcDateTime(epoch_seconds);
    return std.fmt.allocPrint(alloc, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2} UTC", .{
        d.year, d.month, d.day, d.hour, d.minute, d.second,
    });
}

pub fn isAllDigits(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| {
        if (c < '0' or c > '9') return false;
    }
    return true;
}

pub fn splitLines(alloc: std.mem.Allocator, text: []const u8) !std.ArrayList([]const u8) {
    var lines: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= text.len) : (i += 1) {
        if (i == text.len or text[i] == '\n') {
            var line = text[start..i];
            if (line.len > 0 and line[line.len - 1] == '\r') line = line[0 .. line.len - 1];
            try lines.append(alloc, line);
            start = i + 1;
        }
    }
    // 末尾换行会产生一个空行，与 JS split(/\r?\n/) 一致，保留由调用方过滤。
    return lines;
}

/// JS `JSON.stringify` 风格紧凑输出（对象数字键按 JS 规则升序优先，其余保持插入顺序）。
pub fn jsStringify(alloc: std.mem.Allocator, v: Value) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try appendJsStringify(alloc, &out, v);
    return out.toOwnedSlice(alloc);
}

fn appendJsStringify(alloc: std.mem.Allocator, out: *std.ArrayList(u8), v: Value) !void {
    switch (v) {
        .null => try out.appendSlice(alloc, "null"),
        .bool => |b| try out.appendSlice(alloc, if (b) "true" else "false"),
        .integer => |i| try out.appendSlice(alloc, try std.fmt.allocPrint(alloc, "{d}", .{i})),
        .float => |f| {
            if (std.math.isFinite(f) and @floor(f) == f and f >= -9.0e15 and f <= 9.0e15) {
                try out.appendSlice(alloc, try std.fmt.allocPrint(alloc, "{d}", .{@as(i64, @intFromFloat(f))}));
            } else {
                try out.appendSlice(alloc, try std.fmt.allocPrint(alloc, "{d}", .{f}));
            }
        },
        .number_string => |s| try out.appendSlice(alloc, s),
        .string => |s| {
            const quoted = try std.json.Stringify.valueAlloc(alloc, Value{ .string = s }, .{});
            try out.appendSlice(alloc, quoted);
        },
        .array => |arr| {
            try out.append(alloc, '[');
            for (arr.items, 0..) |item, i| {
                if (i > 0) try out.append(alloc, ',');
                try appendJsStringify(alloc, out, item);
            }
            try out.append(alloc, ']');
        },
        .object => |obj| {
            try out.append(alloc, '{');
            var keys: std.ArrayList([]const u8) = .empty;
            var index_keys: std.ArrayList([]const u8) = .empty;
            var iter = obj.iterator();
            while (iter.next()) |e| {
                const k = e.key_ptr.*;
                if (isJsArrayIndex(k)) {
                    try index_keys.append(alloc, k);
                } else {
                    try keys.append(alloc, k);
                }
            }
            std.mem.sort([]const u8, index_keys.items, {}, struct {
                fn lt(_: void, a: []const u8, b: []const u8) bool {
                    const ai = std.fmt.parseInt(u64, a, 10) catch 0;
                    const bi = std.fmt.parseInt(u64, b, 10) catch 0;
                    return ai < bi;
                }
            }.lt);
            var first = true;
            for (index_keys.items) |k| {
                if (!first) try out.append(alloc, ',');
                first = false;
                try out.appendSlice(alloc, try std.json.Stringify.valueAlloc(alloc, Value{ .string = k }, .{}));
                try out.append(alloc, ':');
                try appendJsStringify(alloc, out, obj.get(k).?);
            }
            for (keys.items) |k| {
                if (!first) try out.append(alloc, ',');
                first = false;
                try out.appendSlice(alloc, try std.json.Stringify.valueAlloc(alloc, Value{ .string = k }, .{}));
                try out.append(alloc, ':');
                try appendJsStringify(alloc, out, obj.get(k).?);
            }
            try out.append(alloc, '}');
        },
    }
}

fn isJsArrayIndex(k: []const u8) bool {
    if (k.len == 0 or k.len > 10) return false;
    if (k.len > 1 and k[0] == '0') return false;
    for (k) |c| {
        if (c < '0' or c > '9') return false;
    }
    const n = std.fmt.parseInt(u64, k, 10) catch return false;
    return n < 0xffffffff;
}

pub fn trimCell(alloc: std.mem.Allocator, s: []const u8) ![]u8 {
    // 与 JS replace(/[\t\r\n]+/g, " ").trim() 对齐。
    var out: std.ArrayList(u8) = .empty;
    var in_ws_run = false;
    for (s) |c| {
        if (c == '\t' or c == '\r' or c == '\n') {
            if (!in_ws_run) {
                try out.append(alloc, ' ');
                in_ws_run = true;
            }
        } else {
            out.append(alloc, c) catch return error.OutOfMemory;
            in_ws_run = false;
        }
    }
    const trimmed = std.mem.trim(u8, out.items, " \t\r\n");
    return alloc.dupe(u8, trimmed);
}
