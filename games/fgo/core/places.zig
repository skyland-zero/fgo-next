//! 选关导航数据层（2026-12-13）：解析内嵌 `games/fgo/tables/places.tsv`。
//!
//! 数据来源：FGO-py `fgoReishift.py` 的 place 表，经
//! `tools/gen_places.ps1` 转成 TSV（AGPL-3.0，见 games/fgo/tables/README.md）。
//! 语义保持 FGO-py：`list` = 章节/篇章入口，`map` = 章节地图上的地点坐标，
//! `mictlan` = 米克特兰（LB7）竖井电梯，`ordael` = 奥尔加玛丽地标。
//!
//! 只做解析与查找，不依赖 Context；坐标是地图/屏幕像素坐标（1280×720 体系，
//! atlas 坐标见 `nav_atlas.zig`）。

const std = @import("std");

const tsv = @embedFile("places_tsv");

pub const Kind = enum { list, map, mictlan, ordael };

/// 最多 4 段（如 5-0-13）；与 FGO-py 的 quest 路径一致。
pub const Path = struct {
    parts: [4]u16 = .{ 0, 0, 0, 0 },
    len: u8 = 0,

    pub fn parse(text: []const u8) ?Path {
        var out = Path{};
        var it = std.mem.tokenizeAny(u8, text, "-_, \t\r\n");
        while (it.next()) |part| {
            if (out.len >= out.parts.len) return null;
            const v = std.fmt.parseInt(u16, part, 10) catch return null;
            out.parts[out.len] = v;
            out.len += 1;
        }
        if (out.len == 0) return null;
        return out;
    }

    pub fn at(self: Path, index: usize) u16 {
        return if (index < self.len) self.parts[index] else 0;
    }

    pub fn prefixEquals(self: Path, other: Path, n: usize) bool {
        if (n > self.len or n > other.len) return false;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            if (self.parts[i] != other.parts[i]) return false;
        }
        return true;
    }
};

pub const Entry = struct {
    kind: Kind,
    path: Path,
    x: i32 = 0,
    y: i32 = 0,
    floor: u8 = 0,
    landmark: u8 = 0,
    move: [4]u8 = .{ 0, 0, 0, 0 },
    move_len: u8 = 0,
};

fn parseKind(text: []const u8) ?Kind {
    if (std.mem.eql(u8, text, "list")) return .list;
    if (std.mem.eql(u8, text, "map")) return .map;
    if (std.mem.eql(u8, text, "mictlan")) return .mictlan;
    if (std.mem.eql(u8, text, "ordael")) return .ordael;
    return null;
}

fn parseI32OrZero(text: []const u8) i32 {
    if (text.len == 0) return 0;
    return std.fmt.parseInt(i32, text, 10) catch 0;
}

const Move = struct { values: [4]u8, len: u8 };

fn parseMove(text: []const u8) Move {
    var out = Move{ .values = .{ 0, 0, 0, 0 }, .len = 0 };
    var it = std.mem.tokenizeAny(u8, text, ", \t");
    while (it.next()) |part| {
        if (out.len >= out.values.len) break;
        out.values[out.len] = std.fmt.parseInt(u8, part, 10) catch 0;
        out.len += 1;
    }
    return out;
}

/// 线性扫描内嵌表。表只有 300+ 行，查找开销可忽略；不做全局可变缓存。
pub fn find(kind: Kind, path: Path) ?Entry {
    var lines = std.mem.splitScalar(u8, tsv, '\n');
    _ = lines.next(); // 表头
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (line.len == 0) continue;
        var cols = std.mem.splitScalar(u8, line, '\t');
        const kind_text = cols.next() orelse continue;
        const name_text = cols.next() orelse continue;
        const found_kind = parseKind(kind_text) orelse continue;
        if (found_kind != kind) continue;
        const found_path = Path.parse(name_text) orelse continue;
        if (found_path.len != path.len) continue;
        if (!found_path.prefixEquals(path, path.len)) continue;

        const x_text = cols.next() orelse "";
        const y_text = cols.next() orelse "";
        const floor_text = cols.next() orelse "";
        const landmark_text = cols.next() orelse "";
        const move_text = cols.next() orelse "";
        const move = parseMove(move_text);
        return .{
            .kind = found_kind,
            .path = found_path,
            .x = parseI32OrZero(x_text),
            .y = parseI32OrZero(y_text),
            .floor = std.fmt.parseInt(u8, floor_text, 10) catch 0,
            .landmark = std.fmt.parseInt(u8, landmark_text, 10) catch 0,
            .move = move.values,
            .move_len = move.len,
        };
    }
    return null;
}

/// 查找路径前 `n` 段的条目（FGO-py reishift 的逐级前缀）。
pub fn findPrefix(path: Path, n: usize) ?Entry {
    if (n == 0 or n > path.len) return null;
    var prefix = path;
    prefix.len = @intCast(n);
    // 先试 list 再试 map/mictlan/ordael，保证同名前缀按 FGO-py 优先级取 list。
    const kinds = [_]Kind{ .list, .map, .mictlan, .ordael };
    for (kinds) |kind| {
        if (find(kind, prefix)) |entry| return entry;
    }
    return null;
}

/// 章节入口模板名（`map/entrance/<name>` 的 `<name>`）：
/// `list 1` → "1"，`list 1-0` → "1-0"，`list 3-7` → "3-7"。
pub fn entranceName(path: Path, n: usize, buf: []u8) ?[]const u8 {
    if (n == 0 or n > path.len) return null;
    if (n == 1) {
        return std.fmt.bufPrint(buf, "{d}", .{path.parts[0]}) catch null;
    }
    if (n == 2) {
        return std.fmt.bufPrint(buf, "{d}-{d}", .{ path.parts[0], path.parts[1] }) catch null;
    }
    return null;
}

/// 地图 atlas 名（`map/atlas/<part>-<sub>`）；地图固定取前两段。
pub fn atlasName(path: Path, buf: []u8) ?[]const u8 {
    if (path.len < 2) return null;
    return std.fmt.bufPrint(buf, "{d}-{d}", .{ path.parts[0], path.parts[1] }) catch null;
}

fn appendInt(buf: []u8, pos: usize, value: u16) ?usize {
    var tmp: [5]u8 = undefined;
    const text = std.fmt.bufPrint(&tmp, "{d}", .{value}) catch return null;
    if (pos + text.len > buf.len) return null;
    @memcpy(buf[pos .. pos + text.len], text);
    return pos + text.len;
}

/// 日志用的路径文本（"1-0-0"）。
pub fn formatPath(path: Path, buf: []u8) []const u8 {
    var pos: usize = 0;
    var i: usize = 0;
    while (i < path.len) : (i += 1) {
        if (i > 0) {
            if (pos >= buf.len) break;
            buf[pos] = '-';
            pos += 1;
        }
        pos = appendInt(buf, pos, path.parts[i]) orelse break;
    }
    return buf[0..pos];
}

test "解析 places.tsv 关键条目" {
    const p = Path.parse("1-0-0-0") orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(@as(u8, 4), p.len);
    const entry = find(.map, Path.parse("1-0-0") orelse return error.TestExpectedEqual) orelse
        return error.TestExpectedEqual;
    try std.testing.expectEqual(@as(i32, 770), entry.x);
    try std.testing.expectEqual(@as(i32, 415), entry.y);
    try std.testing.expect(findPrefix(p, 2) != null);
    var buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("1-0", entranceName(p, 2, &buf).?);
}
