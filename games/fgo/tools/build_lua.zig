//! Lua 任务构建器（Zig 工具，构建/编辑期使用，运行时不依赖 Bun/TS）。
//!
//! 用法：
//!   zig build build-lua -- all            构建 games/fgo 下所有含 meta.lua 的任务 + battle
//!   zig build build-lua -- battle         构建 games/fgo/battle/dist/battle.lua
//!   zig build build-lua -- <task> [...]   构建指定任务
//!   zig build build-lua -- --check        只做校验，不写文件
//!
//! 规则：
//! - 任务目录 = games/fgo/<task>/ 且包含 meta.lua（shared/gen/core 等保留目录不参与扫描）。
//! - 源码平铺；入口 init.lua 返回 { start = fn(cfg_json), step = fn() -> code }。
//! - require 仅允许字符串字面量，构建期解析并内联；禁止跨任务依赖与 shared -> battle 反向依赖。
//! - 输出 <task>/dist/<task>.lua（单 chunk）与 <task>/dist/<task>.json（任务元数据 DTO）。

const std = @import("std");

const fgo_root = "games/fgo";

const reserved_dirs = [_][]const u8{
    "shared", "battle", "gen", "core", "flows", "strategies", "tables", "templates",
    "assets", "cards", "features", "host", "native", "tools", "types",
};

const option_types = [_][]const u8{ "text", "number", "bool", "select", "textarea" };
const meta_top_fields = [_][]const u8{ "id", "name", "description", "group", "phase", "hint", "confirm_text", "options", "data", "templates", "native_tasks", "ocr" };
const option_fields = [_][]const u8{ "key", "label", "type", "default", "choices", "help", "section", "advanced", "choice_titles" };

const Layer = enum { task, battle, shared, gen };

const Entry = struct { key: []const u8, value: Value };

const Table = struct {
    array: std.ArrayList(Value) = .empty,
    named: std.ArrayList(Entry) = .empty,

    fn get(self: *const Table, key: []const u8) ?Value {
        for (self.named.items) |e| {
            if (std.mem.eql(u8, e.key, key)) return e.value;
        }
        return null;
    }
};

const Value = union(enum) {
    nullv,
    boolean: bool,
    number: f64,
    string: []const u8,
    table: *Table,
};

const OptionDef = struct {
    key: []const u8,
    label: []const u8,
    kind: []const u8,
    default_text: ?[]const u8 = null,
    help: ?[]const u8 = null,
    section: ?[]const u8 = null,
    choices: []const []const u8 = &.{},
    advanced: bool = false,
    choice_titles: []const []const u8 = &.{},
};

const Meta = struct {
    id: []const u8,
    name: []const u8,
    description: ?[]const u8 = null,
    group: ?[]const u8 = null,
    phase: ?[]const u8 = null,
    hint: ?[]const u8 = null,
    confirm_text: ?[]const u8 = null,
    options: []const OptionDef = &.{},
    data: []const []const u8 = &.{},
    templates: []const []const u8 = &.{},
    native_tasks: []const []const u8 = &.{},
    ocr: bool = false,
};

const Dep = struct { spec: []const u8, key: []const u8 };

const ModuleInfo = struct {
    key: []const u8,
    layer: Layer,
    task_id: ?[]const u8,
    file_rel: []const u8,
    source: []const u8,
    requires: std.ArrayList(Dep) = .empty,
};

const Resolved = struct {
    rel: []const u8,
    key: []const u8,
    layer: Layer,
    task_id: ?[]const u8,
};

const Collected = struct {
    ordered: []const *ModuleInfo,
    entry_key: []const u8,
};

const BuildResult = struct {
    lua_bytes: usize,
    modules: usize,
};

// --------------------------------------------------------------------------
// Minimal Lua table-literal parser (meta.lua only; no expressions/functions).
// --------------------------------------------------------------------------

fn isIdentStart(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
}
fn isIdentCont(c: u8) bool {
    return isIdentStart(c) or (c >= '0' and c <= '9');
}
fn isHexDigit(c: u8) bool {
    return (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F');
}
fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 0x0b or c == 0x0c;
}

const Parser = struct {
    alloc: std.mem.Allocator,
    src: []const u8,
    file: []const u8,
    i: usize = 0,
    err_msg: ?[]const u8 = null,

    fn err(self: *Parser, comptime fmt: []const u8, args: anytype) anyerror {
        const detail = std.fmt.allocPrint(self.alloc, fmt, args) catch "解析错误";
        var line: usize = 1;
        var last_nl: isize = -1;
        const end = @min(self.i, self.src.len);
        for (self.src[0..end], 0..) |c, idx| {
            if (c == '\n') {
                line += 1;
                last_nl = @intCast(idx);
            }
        }
        const col: usize = @intCast(@as(isize, @intCast(end)) - last_nl);
        self.err_msg = std.fmt.allocPrint(self.alloc, "{s}:{d}:{d}: {s}", .{ self.file, line, col, detail }) catch detail;
        return error.ParseFailed;
    }

    fn skipWs(self: *Parser) anyerror!void {
        while (self.i < self.src.len) {
            const c = self.src[self.i];
            if (isSpace(c)) {
                self.i += 1;
                continue;
            }
            if (c == '-' and self.i + 1 < self.src.len and self.src[self.i + 1] == '-') {
                if (self.i + 3 < self.src.len and self.src[self.i + 2] == '[' and self.src[self.i + 3] == '[') {
                    const rel = std.mem.indexOf(u8, self.src[self.i + 4 ..], "]]") orelse
                        return self.err("unterminated block comment", .{});
                    self.i = self.i + 4 + rel + 2;
                    continue;
                }
                if (std.mem.indexOfScalar(u8, self.src[self.i + 2 ..], '\n')) |rel| {
                    self.i = self.i + 2 + rel + 1;
                } else {
                    self.i = self.src.len;
                }
                continue;
            }
            break;
        }
    }

    fn parseIdent(self: *Parser) anyerror![]const u8 {
        try self.skipWs();
        if (self.i >= self.src.len or !isIdentStart(self.src[self.i])) return self.err("expected identifier", .{});
        const start = self.i;
        self.i += 1;
        while (self.i < self.src.len and isIdentCont(self.src[self.i])) self.i += 1;
        return self.src[start..self.i];
    }

    fn parseQuoted(self: *Parser) anyerror![]const u8 {
        try self.skipWs();
        if (self.i >= self.src.len) return self.err("expected string", .{});
        const quote = self.src[self.i];
        if (quote != '"' and quote != '\'') return self.err("expected string", .{});
        self.i += 1;
        var out: std.ArrayList(u8) = .empty;
        while (self.i < self.src.len) {
            const ch = self.src[self.i];
            self.i += 1;
            if (ch == quote) return try out.toOwnedSlice(self.alloc);
            if (ch == '\\') {
                if (self.i >= self.src.len) return self.err("unterminated string", .{});
                const next = self.src[self.i];
                self.i += 1;
                switch (next) {
                    'n' => try out.append(self.alloc, '\n'),
                    't' => try out.append(self.alloc, '\t'),
                    'r' => try out.append(self.alloc, '\r'),
                    '\\' => try out.append(self.alloc, '\\'),
                    '"' => try out.append(self.alloc, '"'),
                    '\'' => try out.append(self.alloc, '\''),
                    'u' => {
                        if (self.i >= self.src.len or self.src[self.i] != '{') return self.err("bad \\u escape", .{});
                        self.i += 1;
                        const rel_end = std.mem.indexOfScalar(u8, self.src[self.i..], '}') orelse return self.err("bad \\u escape", .{});
                        const hex = self.src[self.i .. self.i + rel_end];
                        const cp = std.fmt.parseInt(u21, hex, 16) catch return self.err("bad \\u escape", .{});
                        self.i += rel_end + 1;
                        var enc: [4]u8 = undefined;
                        const n = std.unicode.utf8Encode(cp, &enc) catch return self.err("bad \\u escape", .{});
                        try out.appendSlice(self.alloc, enc[0..n]);
                    },
                    'x' => {
                        if (self.i + 2 > self.src.len) return self.err("bad \\x escape", .{});
                        const cp = std.fmt.parseInt(u21, self.src[self.i .. self.i + 2], 16) catch return self.err("bad \\x escape", .{});
                        self.i += 2;
                        var enc: [4]u8 = undefined;
                        const n = std.unicode.utf8Encode(cp, &enc) catch return self.err("bad \\x escape", .{});
                        try out.appendSlice(self.alloc, enc[0..n]);
                    },
                    else => return self.err("unsupported escape \\{c}", .{next}),
                }
                continue;
            }
            if (ch == '\n') return self.err("unterminated string", .{});
            try out.append(self.alloc, ch);
        }
        return self.err("unterminated string", .{});
    }

    fn numberKey(self: *Parser, n: f64) anyerror![]const u8 {
        if (@floor(n) == n and n >= -9.0e15 and n <= 9.0e15) {
            return std.fmt.allocPrint(self.alloc, "{d}", .{@as(i64, @intFromFloat(n))});
        }
        return std.fmt.allocPrint(self.alloc, "{d}", .{n});
    }

    fn parseNumber(self: *Parser) anyerror!Value {
        try self.skipWs();
        const start = self.i;
        const neg = self.i < self.src.len and self.src[self.i] == '-';
        if (neg) self.i += 1;
        if (self.i + 1 < self.src.len and self.src[self.i] == '0' and
            (self.src[self.i + 1] == 'x' or self.src[self.i + 1] == 'X'))
        {
            self.i += 2;
            const dstart = self.i;
            while (self.i < self.src.len and isHexDigit(self.src[self.i])) self.i += 1;
            if (self.i == dstart) return self.err("expected number", .{});
            const mag = std.fmt.parseInt(u64, self.src[dstart..self.i], 16) catch return self.err("invalid number", .{});
            const val: f64 = @floatFromInt(mag);
            return .{ .number = if (neg) -val else val };
        }
        if (neg) self.i = start;
        var has_digit = false;
        while (self.i < self.src.len and self.src[self.i] >= '0' and self.src[self.i] <= '9') {
            self.i += 1;
            has_digit = true;
        }
        if (self.i < self.src.len and self.src[self.i] == '.') {
            self.i += 1;
            while (self.i < self.src.len and self.src[self.i] >= '0' and self.src[self.i] <= '9') {
                self.i += 1;
                has_digit = true;
            }
        }
        if (!has_digit) return self.err("expected number", .{});
        if (self.i < self.src.len and (self.src[self.i] == 'e' or self.src[self.i] == 'E')) {
            self.i += 1;
            if (self.i < self.src.len and (self.src[self.i] == '+' or self.src[self.i] == '-')) self.i += 1;
            const estart = self.i;
            while (self.i < self.src.len and self.src[self.i] >= '0' and self.src[self.i] <= '9') self.i += 1;
            if (self.i == estart) return self.err("expected number", .{});
        }
        const token = self.src[start..self.i];
        const n = std.fmt.parseFloat(f64, token) catch return self.err("invalid number", .{});
        if (!std.math.isFinite(n)) return self.err("invalid number", .{});
        return .{ .number = n };
    }

    fn parseValue(self: *Parser) anyerror!Value {
        try self.skipWs();
        if (self.i >= self.src.len) return self.err("unexpected end of input", .{});
        const c = self.src[self.i];
        if (c == '{') return try self.parseTable();
        if (c == '"' or c == '\'') return .{ .string = try self.parseQuoted() };
        if (c == '-' or c == '.' or (c >= '0' and c <= '9')) return try self.parseNumber();
        if (c == '[' and self.i + 1 < self.src.len and self.src[self.i + 1] == '[') {
            const start = self.i + 2;
            const rel = std.mem.indexOf(u8, self.src[start..], "]]") orelse return self.err("unterminated long string", .{});
            const end = start + rel;
            self.i = end + 2;
            return .{ .string = self.src[start..end] };
        }
        if (isIdentStart(c)) {
            const ident = try self.parseIdent();
            if (std.mem.eql(u8, ident, "true")) return .{ .boolean = true };
            if (std.mem.eql(u8, ident, "false")) return .{ .boolean = false };
            if (std.mem.eql(u8, ident, "nil")) return .nullv;
            return self.err("unsupported identifier '{s}' in data literal", .{ident});
        }
        return self.err("unexpected character '{c}'", .{c});
    }

    fn parseTable(self: *Parser) anyerror!Value {
        try self.skipWs();
        if (self.i >= self.src.len or self.src[self.i] != '{') return self.err("expected '{{'", .{});
        self.i += 1;
        const tbl = try self.alloc.create(Table);
        tbl.* = .{};
        while (true) {
            try self.skipWs();
            if (self.i >= self.src.len) return self.err("unterminated table", .{});
            if (self.src[self.i] == '}') {
                self.i += 1;
                break;
            }
            var key: ?[]const u8 = null;
            if (self.src[self.i] == '[' and !(self.i + 1 < self.src.len and self.src[self.i + 1] == '[')) {
                self.i += 1;
                const kv = try self.parseValue();
                try self.skipWs();
                if (self.i >= self.src.len or self.src[self.i] != ']') return self.err("expected ']'", .{});
                self.i += 1;
                try self.skipWs();
                if (self.i >= self.src.len or self.src[self.i] != '=') return self.err("expected '='", .{});
                self.i += 1;
                switch (kv) {
                    .string => |s| key = s,
                    .number => |n| key = try self.numberKey(n),
                    else => return self.err("invalid table key", .{}),
                }
            } else if (isIdentStart(self.src[self.i])) {
                const save = self.i;
                const ident = try self.parseIdent();
                try self.skipWs();
                if (self.i < self.src.len and self.src[self.i] == '=') {
                    self.i += 1;
                    key = ident;
                } else {
                    self.i = save;
                }
            }
            const val = try self.parseValue();
            if (key) |k| {
                try tbl.named.append(self.alloc, .{ .key = k, .value = val });
            } else {
                try tbl.array.append(self.alloc, val);
            }
            try self.skipWs();
            if (self.i < self.src.len and (self.src[self.i] == ',' or self.src[self.i] == ';')) {
                self.i += 1;
                continue;
            }
            if (self.i < self.src.len and self.src[self.i] == '}') {
                self.i += 1;
                break;
            }
            return self.err("expected ',' or '}}'", .{});
        }
        return .{ .table = tbl };
    }

    fn parseMeta(self: *Parser) anyerror!Value {
        try self.skipWs();
        const kw = try self.parseIdent();
        if (!std.mem.eql(u8, kw, "return")) return self.err("meta.lua must be 'return {{ ... }}'", .{});
        const v = try self.parseValue();
        try self.skipWs();
        if (self.i < self.src.len) return self.err("unexpected trailing content", .{});
        return v;
    }
};

// --------------------------------------------------------------------------
// Builder: meta validation, require scanning, bundling, output.
// --------------------------------------------------------------------------

const Builder = struct {
    alloc: std.mem.Allocator,
    io: std.Io,
    check_only: bool = false,
    err_msg: ?[]const u8 = null,

    fn fail(self: *Builder, comptime fmt: []const u8, args: anytype) anyerror {
        self.err_msg = std.fmt.allocPrint(self.alloc, fmt, args) catch "构建错误";
        return error.BuildFailed;
    }

    fn appendFmt(self: *Builder, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) !void {
        const s = try std.fmt.allocPrint(self.alloc, fmt, args);
        try out.appendSlice(self.alloc, s);
    }

    fn isFile(self: *Builder, path: []const u8) bool {
        const st = std.Io.Dir.cwd().statFile(self.io, path, .{}) catch return false;
        return st.kind == .file;
    }

    fn readFile(self: *Builder, path: []const u8, comptime limit: usize) anyerror![]const u8 {
        return std.Io.Dir.cwd().readFileAlloc(self.io, path, self.alloc, .limited(limit)) catch |e|
            return self.fail("读取 {s} 失败: {s}", .{ path, @errorName(e) });
    }

    // ---------------------------------------------------------- meta validate

    fn metaStringField(self: *Builder, t: *const Table, field: []const u8) anyerror![]const u8 {
        const v = t.get(field) orelse return "";
        return switch (v) {
            .nullv => "",
            .string => |s| s,
            else => self.fail("meta.{s}: 必须是字符串", .{field}),
        };
    }

    fn requiredString(self: *Builder, t: *const Table, field: []const u8, where: []const u8) anyerror![]const u8 {
        const v = t.get(field) orelse return self.fail("{s}: 必须是字符串", .{where});
        const s = switch (v) {
            .string => |s| s,
            else => return self.fail("{s}: 必须是字符串", .{where}),
        };
        if (s.len == 0) return self.fail("{s}: 不能为空", .{where});
        return s;
    }

    fn expectArray(self: *Builder, v: Value, what: []const u8) anyerror!*const Table {
        const t = switch (v) {
            .table => |tt| tt,
            else => return self.fail("{s}: 必须是数组", .{what}),
        };
        if (t.named.items.len != 0) return self.fail("{s}: 必须是数组", .{what});
        return t;
    }

    fn validateMeta(self: *Builder, task_id: []const u8, v: Value) anyerror!Meta {
        const t = switch (v) {
            .table => |tt| tt,
            else => return self.fail("meta.lua must return a table", .{}),
        };
        if (t.array.items.len > 0) return self.fail("meta.lua: 不支持数组元素", .{});
        for (t.named.items) |e| {
            if (!containsStr(&meta_top_fields, e.key)) return self.fail("meta.lua: 未知字段 '{s}'", .{e.key});
        }
        const id = try self.metaStringField(t, "id");
        if (id.len == 0 or !isLowerName(id)) return self.fail("meta.id '{s}' 非法（仅允许小写字母/数字/下划线）", .{id});
        if (!std.mem.eql(u8, id, task_id)) return self.fail("meta.id '{s}' 必须与目录名 '{s}' 一致", .{ id, task_id });
        const name = try self.metaStringField(t, "name");
        if (name.len == 0) return self.fail("meta.name 不能为空", .{});

        var meta = Meta{ .id = id, .name = name };
        const desc = try self.metaStringField(t, "description");
        if (desc.len > 0) meta.description = desc;
        const group = try self.metaStringField(t, "group");
        if (group.len > 0) meta.group = group;
        const phase = try self.metaStringField(t, "phase");
        if (phase.len > 0) meta.phase = phase;
        const hint = try self.metaStringField(t, "hint");
        if (hint.len > 0) meta.hint = hint;
        const confirm_text = try self.metaStringField(t, "confirm_text");
        if (confirm_text.len > 0) meta.confirm_text = confirm_text;

        if (t.get("data")) |dv| {
            const arr = try self.expectArray(dv, "meta.data");
            var list: std.ArrayList([]const u8) = .empty;
            for (arr.array.items, 0..) |item, idx| {
                const s = switch (item) {
                    .string => |ss| ss,
                    else => return self.fail("meta.data[{d}]: 必须是字符串", .{idx}),
                };
                if (s.len == 0 or s.len > 128 or std.mem.indexOfAny(u8, s, "/\\") != null or std.mem.eql(u8, s, ".") or std.mem.eql(u8, s, "..") or std.mem.indexOf(u8, s, "..") != null) {
                    return self.fail("meta.data[{d}]: 非法数据文件名 '{s}'", .{ idx, s });
                }
                try list.append(self.alloc, s);
            }
            if (list.items.len > 0) meta.data = try list.toOwnedSlice(self.alloc);
        }
        if (t.get("templates")) |tv| {
            const arr = try self.expectArray(tv, "meta.templates");
            var list: std.ArrayList([]const u8) = .empty;
            for (arr.array.items, 0..) |item, idx| {
                const s = switch (item) {
                    .string => |ss| ss,
                    else => return self.fail("meta.templates[{d}]: 必须是字符串", .{idx}),
                };
                if (s.len > 64) return self.fail("meta.templates[{d}]: 前缀过长", .{idx});
                try list.append(self.alloc, s);
            }
            if (list.items.len > 0) meta.templates = try list.toOwnedSlice(self.alloc);
        }
        if (t.get("native_tasks")) |nv| {
            const arr = try self.expectArray(nv, "meta.native_tasks");
            var list: std.ArrayList([]const u8) = .empty;
            for (arr.array.items, 0..) |item, idx| {
                const s = switch (item) {
                    .string => |ss| ss,
                    else => return self.fail("meta.native_tasks[{d}]: 必须是字符串", .{idx}),
                };
                if (s.len == 0 or s.len > 64) return self.fail("meta.native_tasks[{d}]: 名称非法", .{idx});
                try list.append(self.alloc, s);
            }
            if (list.items.len > 0) meta.native_tasks = try list.toOwnedSlice(self.alloc);
        }
        if (t.get("ocr")) |ov| {
            switch (ov) {
                .nullv => {},
                .boolean => |b| meta.ocr = b,
                else => return self.fail("meta.ocr 必须是 boolean", .{}),
            }
        }

        if (t.get("options")) |ov| {
            const arr = try self.expectArray(ov, "meta.options");
            var opts: std.ArrayList(OptionDef) = .empty;
            var seen = std.StringHashMap(void).init(self.alloc);
            for (arr.array.items, 0..) |raw, idx| {
                const where = try std.fmt.allocPrint(self.alloc, "options[{d}]", .{idx});
                const ot = switch (raw) {
                    .table => |tt| tt,
                    else => return self.fail("{s}: 必须是表", .{where}),
                };
                if (ot.named.items.len == 0 or ot.array.items.len > 0) return self.fail("{s}: 必须是表", .{where});
                for (ot.named.items) |e| {
                    if (!containsStr(&option_fields, e.key)) return self.fail("{s}: 未知字段 '{s}'", .{ where, e.key });
                }
                const key = try self.requiredString(ot, "key", try std.fmt.allocPrint(self.alloc, "{s}.key", .{where}));
                if (!isLowerName(key)) return self.fail("{s}.key '{s}' 非法", .{ where, key });
                if (seen.contains(key)) return self.fail("{s}.key 重复: {s}", .{ where, key });
                try seen.put(key, {});
                const label = try self.requiredString(ot, "label", try std.fmt.allocPrint(self.alloc, "{s}.label", .{where}));
                const kind = try self.requiredString(ot, "type", try std.fmt.allocPrint(self.alloc, "{s}.type", .{where}));
                if (!containsStr(&option_types, kind)) return self.fail("{s}.type 非法: {s}", .{ where, kind });

                var opt = OptionDef{ .key = key, .label = label, .kind = kind };
                inline for (.{ "default", "help", "section" }) |field| {
                    if (ot.get(field)) |fv| switch (fv) {
                        .nullv => {},
                        .string => |s| {
                            if (s.len > 0) {
                                if (comptime std.mem.eql(u8, field, "default")) opt.default_text = s;
                                if (comptime std.mem.eql(u8, field, "help")) opt.help = s;
                                if (comptime std.mem.eql(u8, field, "section")) opt.section = s;
                            }
                        },
                        else => return self.fail("{s}.{s}: 必须是字符串", .{ where, field }),
                    };
                }

                var choices: []const []const u8 = &.{};
                if (ot.get("choices")) |cv| switch (cv) {
                    .nullv => {},
                    else => {
                        const ct = try self.expectArray(cv, try std.fmt.allocPrint(self.alloc, "{s}.choices", .{where}));
                        var list: std.ArrayList([]const u8) = .empty;
                        for (ct.array.items, 0..) |item, j| {
                            const s = switch (item) {
                                .string => |ss| ss,
                                else => return self.fail("{s}.choices[{d}]: 必须是字符串", .{ where, j }),
                            };
                            try list.append(self.alloc, s);
                        }
                        choices = try list.toOwnedSlice(self.alloc);
                    },
                };
                if (std.mem.eql(u8, kind, "select") and choices.len == 0) {
                    return self.fail("{s}: select 类型必须提供 choices", .{where});
                }
                opt.choices = choices;

                if (ot.get("advanced")) |av| switch (av) {
                    .nullv => {},
                    .boolean => |b| opt.advanced = b,
                    else => return self.fail("{s}.advanced 必须是 boolean", .{where}),
                };

                if (ot.get("choice_titles")) |tv| switch (tv) {
                    .nullv => {},
                    else => {
                        const tt = try self.expectArray(tv, try std.fmt.allocPrint(self.alloc, "{s}.choice_titles", .{where}));
                        var list: std.ArrayList([]const u8) = .empty;
                        for (tt.array.items, 0..) |item, j| {
                            const s = switch (item) {
                                .string => |ss| ss,
                                else => return self.fail("{s}.choice_titles[{d}]: 必须是字符串", .{ where, j }),
                            };
                            try list.append(self.alloc, s);
                        }
                        const titles = try list.toOwnedSlice(self.alloc);
                        if (titles.len > 0 and titles.len != choices.len) {
                            return self.fail("{s}.choice_titles 长度必须与 choices 相同", .{where});
                        }
                        opt.choice_titles = titles;
                    },
                };
                try opts.append(self.alloc, opt);
            }
            if (opts.items.len > 0) meta.options = try opts.toOwnedSlice(self.alloc);
        }
        return meta;
    }

    // ------------------------------------------------------ require scanning

    fn scanRequires(self: *Builder, file: []const u8, src: []const u8) anyerror![]const []const u8 {
        var specs: std.ArrayList([]const u8) = .empty;
        var i: usize = 0;
        const n = src.len;
        while (i < n) {
            const ch = src[i];
            if (ch == '-' and i + 1 < n and src[i + 1] == '-') {
                if (i + 3 < n and src[i + 2] == '[' and src[i + 3] == '[') {
                    const rel = std.mem.indexOf(u8, src[i + 4 ..], "]]") orelse return self.fail("{s}: 未闭合的长字符串/注释", .{file});
                    i = i + 4 + rel + 2;
                } else if (std.mem.indexOfScalar(u8, src[i + 2 ..], '\n')) |rel| {
                    i = i + 2 + rel + 1;
                } else {
                    i = n;
                }
                continue;
            }
            if (ch == '"' or ch == '\'') {
                const q = ch;
                i += 1;
                while (i < n) {
                    if (src[i] == '\\') {
                        i = if (i + 1 < n) i + 2 else n;
                    } else if (src[i] == q) {
                        i += 1;
                        break;
                    } else {
                        i += 1;
                    }
                }
                continue;
            }
            if (ch == '[' and i + 1 < n and src[i + 1] == '[') {
                const rel = std.mem.indexOf(u8, src[i + 2 ..], "]]") orelse return self.fail("{s}: 未闭合的长字符串/注释", .{file});
                i = i + 2 + rel + 2;
                continue;
            }
            if (ch == 'r' and i + 7 <= n and std.mem.eql(u8, src[i .. i + 7], "require") and
                (i == 0 or !isIdentCont(src[i - 1])) and (i + 7 >= n or !isIdentCont(src[i + 7])))
            {
                var j = i + 7;
                while (j < n and isSpace(src[j])) j += 1;
                if (j < n and src[j] == '(') {
                    j += 1;
                    while (j < n and isSpace(src[j])) j += 1;
                    if (j >= n or (src[j] != '"' and src[j] != '\'')) {
                        return self.fail("{s}: require() 仅允许字符串字面量参数（位置 {d}）", .{ file, i });
                    }
                    const q = src[j];
                    j += 1;
                    var lit: std.ArrayList(u8) = .empty;
                    while (j < n and src[j] != q) {
                        if (src[j] == '\\') {
                            if (j + 1 < n) {
                                try lit.append(self.alloc, src[j + 1]);
                                j += 2;
                            } else {
                                j += 1;
                            }
                        } else {
                            try lit.append(self.alloc, src[j]);
                            j += 1;
                        }
                    }
                    if (j >= n or src[j] != q) return self.fail("{s}: require 字符串未闭合", .{file});
                    j += 1;
                    while (j < n and isSpace(src[j])) j += 1;
                    if (j >= n or src[j] != ')') return self.fail("{s}: require() 仅支持单个字符串字面量参数", .{file});
                    try specs.append(self.alloc, try lit.toOwnedSlice(self.alloc));
                    i = j + 1;
                    continue;
                }
            }
            i += 1;
        }
        return try specs.toOwnedSlice(self.alloc);
    }

    fn resolveModuleSpec(self: *Builder, from_layer: Layer, from_task: ?[]const u8, spec: []const u8) anyerror!Resolved {
        if (spec.len == 0) return self.fail("require('{s}') 名称非法", .{spec});
        if (spec[0] == '.' or std.mem.indexOfScalar(u8, spec, '/') != null or std.mem.indexOfScalar(u8, spec, '\\') != null) {
            return self.fail("require('{s}') 不支持相对/路径写法；使用层名.模块名（如 shared.util）或任务内单段名", .{spec});
        }
        for (spec) |c| {
            const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_' or c == '.';
            if (!ok) return self.fail("require('{s}') 名称非法", .{spec});
        }
        const segs = try splitDots(self.alloc, spec);
        if (segs.len == 0 or segs.len != countDots(spec) + 1) return self.fail("require('{s}') 名称非法", .{spec});

        if (segs.len >= 2) {
            if (parseLayerRoot(segs[0])) |target_layer| {
                const sub = try joinSegs(self.alloc, segs[1..]);
                switch (target_layer) {
                    .battle => {
                        if (from_layer != .task and from_layer != .battle) {
                            return self.fail("require('{s}') 违反分层规则：{s} 不能依赖 battle", .{ spec, layerName(from_layer) });
                        }
                        const base = try std.fmt.allocPrint(self.alloc, "battle/{s}", .{sub});
                        return self.checkModule(base, spec);
                    },
                    .shared => {
                        const base = try std.fmt.allocPrint(self.alloc, "shared/{s}", .{sub});
                        return self.checkModule(base, spec);
                    },
                    .gen => {
                        const base = try std.fmt.allocPrint(self.alloc, "gen/{s}", .{sub});
                        return self.checkModule(base, spec);
                    },
                    .task => unreachable,
                }
            }
        }
        const joined = try joinSegs(self.alloc, segs);
        return switch (from_layer) {
            .task => blk: {
                const tid = from_task orelse return self.fail("require('{s}') 缺少任务上下文", .{spec});
                const base = try std.fmt.allocPrint(self.alloc, "{s}/{s}", .{ tid, joined });
                break :blk self.checkModule(base, spec);
            },
            .battle => blk: {
                const base = try std.fmt.allocPrint(self.alloc, "battle/{s}", .{joined});
                break :blk self.checkModule(base, spec);
            },
            .shared => blk: {
                const base = try std.fmt.allocPrint(self.alloc, "shared/{s}", .{joined});
                break :blk self.checkModule(base, spec);
            },
            .gen => self.fail("require('{s}') gen 为生成物，不可手写 require", .{spec}),
        };
    }

    fn checkModule(self: *Builder, base_rel: []const u8, spec: []const u8) anyerror!Resolved {
        const path = try std.fmt.allocPrint(self.alloc, "{s}/{s}.lua", .{ fgo_root, base_rel });
        if (!self.isFile(path)) return self.fail("require('{s}') 未找到模块 {s}", .{ spec, path });
        const info = layerOfRel(base_rel);
        return .{
            .rel = base_rel,
            .key = try moduleKeyOfRel(self.alloc, base_rel),
            .layer = info.layer,
            .task_id = info.task_id,
        };
    }

    fn validateLayerEdge(self: *Builder, from_key: []const u8, from_layer: Layer, from_task: ?[]const u8, to: Resolved) anyerror!void {
        if (from_layer == .gen) return self.fail("{s}: gen 生成物不可依赖其他模块", .{from_key});
        if (to.layer == .task) {
            const same = from_layer == .task and from_task != null and to.task_id != null and std.mem.eql(u8, from_task.?, to.task_id.?);
            if (!same) return self.fail("{s} 不能依赖任务模块 {s}（禁止跨任务/反向依赖）", .{ from_key, to.key });
        }
        if (from_layer == .shared and to.layer == .battle) {
            return self.fail("{s} 不能依赖 {s}（shared 是底层通用层）", .{ from_key, to.key });
        }
    }

    fn visitModule(
        self: *Builder,
        rel: []const u8,
        key: []const u8,
        layer: Layer,
        task: ?[]const u8,
        cache: *std.StringHashMap(*ModuleInfo),
        visiting: *std.StringHashMap(void),
        order: *std.ArrayList(*ModuleInfo),
    ) anyerror!void {
        if (cache.contains(key)) return;
        if (visiting.contains(key)) return self.fail("检测到 require 循环：{s}", .{key});
        try visiting.put(key, {});
        defer _ = visiting.remove(key);
        const path = try std.fmt.allocPrint(self.alloc, "{s}/{s}.lua", .{ fgo_root, rel });
        const raw = try self.readFile(path, 16 * 1024 * 1024);
        const source = try normalizeNewlines(self.alloc, raw);
        const specs = try self.scanRequires(path, source);
        const info = try self.alloc.create(ModuleInfo);
        info.* = .{ .key = key, .layer = layer, .task_id = task, .file_rel = path, .source = source };
        for (specs) |spec| {
            const target = try self.resolveModuleSpec(layer, task, spec);
            try self.validateLayerEdge(key, layer, task, target);
            try info.requires.append(self.alloc, .{ .spec = spec, .key = target.key });
            try self.visitModule(target.rel, target.key, target.layer, target.task_id, cache, visiting, order);
        }
        try cache.put(key, info);
        try order.append(self.alloc, info);
    }

    fn collectModules(self: *Builder, task_id: []const u8) anyerror!Collected {
        const entry_rel = try std.fmt.allocPrint(self.alloc, "{s}/init", .{task_id});
        const entry_path = try std.fmt.allocPrint(self.alloc, "{s}/{s}.lua", .{ fgo_root, entry_rel });
        if (!self.isFile(entry_path)) return self.fail("任务 {s} 缺少 init.lua", .{task_id});
        var cache = std.StringHashMap(*ModuleInfo).init(self.alloc);
        var visiting = std.StringHashMap(void).init(self.alloc);
        var order: std.ArrayList(*ModuleInfo) = .empty;
        const entry_key = try std.fmt.allocPrint(self.alloc, "{s}.init", .{task_id});
        try self.visitModule(entry_rel, entry_key, .task, task_id, &cache, &visiting, &order);
        return .{ .ordered = try order.toOwnedSlice(self.alloc), .entry_key = entry_key };
    }

    fn collectBattleModules(self: *Builder) anyerror!Collected {
        const entry_rel = "battle/battle";
        const entry_path = "games/fgo/battle/battle.lua";
        if (!self.isFile(entry_path)) return self.fail("battle 缺少 battle/battle.lua", .{});
        var cache = std.StringHashMap(*ModuleInfo).init(self.alloc);
        var visiting = std.StringHashMap(void).init(self.alloc);
        var order: std.ArrayList(*ModuleInfo) = .empty;
        const entry_key = "battle.battle";
        try self.visitModule(entry_rel, entry_key, .battle, null, &cache, &visiting, &order);
        return .{ .ordered = try order.toOwnedSlice(self.alloc), .entry_key = entry_key };
    }

    // -------------------------------------------------------------- bundling

    fn appendLuaQuoted(self: *Builder, out: *std.ArrayList(u8), s: []const u8) !void {
        const a = self.alloc;
        try out.append(a, '"');
        for (s) |c| {
            switch (c) {
                '"' => try out.appendSlice(a, "\\\""),
                '\\' => try out.appendSlice(a, "\\\\"),
                '\n' => try out.appendSlice(a, "\\n"),
                '\r' => try out.appendSlice(a, "\\r"),
                '\t' => try out.appendSlice(a, "\\t"),
                else => {
                    if (c < 0x20) {
                        try self.appendFmt(out, "\\{d:0>3}", .{c});
                    } else {
                        try out.append(a, c);
                    }
                },
            }
        }
        try out.append(a, '"');
    }

    fn buildChunk(self: *Builder, task_id: []const u8, ordered: []const *ModuleInfo, entry_key: []const u8) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        const a = self.alloc;
        try out.appendSlice(a, "-- Generated by games/fgo/tools/build_lua.zig. Do not edit.\n");
        try self.appendFmt(&out, "-- task: {s}\n", .{task_id});
        try out.appendSlice(a,
            "local __mods = {}\n" ++
                "local __reqmap = {}\n" ++
                "local __loaded = {}\n\n" ++
                "local __load\n" ++
                "__load = function(name)\n" ++
                "  local v = __loaded[name]\n" ++
                "  if v ~= nil then return v end\n" ++
                "  local f = __mods[name]\n" ++
                "  if not f then error('lua module not found: ' .. tostring(name), 2) end\n" ++
                "  v = f(__load)\n" ++
                "  if v == nil then v = true end\n" ++
                "  __loaded[name] = v\n" ++
                "  return v\n" ++
                "end\n\n",
        );
        for (ordered) |m| {
            try out.appendSlice(a, "__reqmap[");
            try self.appendLuaQuoted(&out, m.key);
            try out.appendSlice(a, "] = {\n");
            for (m.requires.items) |r| {
                try out.appendSlice(a, "  [");
                try self.appendLuaQuoted(&out, r.spec);
                try out.appendSlice(a, "] = ");
                try self.appendLuaQuoted(&out, r.key);
                try out.appendSlice(a, ",\n");
            }
            try out.appendSlice(a, "}\n");
        }
        try out.append(a, '\n');
        for (ordered) |m| {
            try out.appendSlice(a, "__mods[");
            try self.appendLuaQuoted(&out, m.key);
            try out.appendSlice(a, "] = function(__load)\n");
            try out.appendSlice(a,
                "  local require = function(spec)\n" ++
                    "    local key = __reqmap[",
            );
            try self.appendLuaQuoted(&out, m.key);
            try out.appendSlice(a,
                "][spec]\n" ++
                    "    if not key then error(\"disallowed/unknown require: \" .. tostring(spec), 2) end\n" ++
                    "    return __load(key)\n" ++
                    "  end\n",
            );
            const body = std.mem.trimEnd(u8, m.source, " \t\r\n");
            try out.appendSlice(a, body);
            try out.appendSlice(a, "\nend\n\n");
        }
        try out.appendSlice(a, "return __load(");
        try self.appendLuaQuoted(&out, entry_key);
        try out.appendSlice(a, ")\n");
        return try out.toOwnedSlice(a);
    }

    // ---------------------------------------------------------- JSON output

    fn appendJsonEscaped(self: *Builder, out: *std.ArrayList(u8), s: []const u8) !void {
        const a = self.alloc;
        for (s) |c| {
            switch (c) {
                '"' => try out.appendSlice(a, "\\\""),
                '\\' => try out.appendSlice(a, "\\\\"),
                '\n' => try out.appendSlice(a, "\\n"),
                '\r' => try out.appendSlice(a, "\\r"),
                '\t' => try out.appendSlice(a, "\\t"),
                0x08 => try out.appendSlice(a, "\\b"),
                0x0c => try out.appendSlice(a, "\\f"),
                else => {
                    if (c < 0x20) {
                        try self.appendFmt(out, "\\u{x:0>4}", .{c});
                    } else {
                        try out.append(a, c);
                    }
                },
            }
        }
    }

    fn appendJsonQuoted(self: *Builder, out: *std.ArrayList(u8), s: []const u8) !void {
        try out.append(self.alloc, '"');
        try self.appendJsonEscaped(out, s);
        try out.append(self.alloc, '"');
    }

    fn writeJsonIndent(self: *Builder, out: *std.ArrayList(u8), spaces: usize) !void {
        var k: usize = 0;
        while (k < spaces) : (k += 1) try out.append(self.alloc, ' ');
    }

    fn writeJsonKey(self: *Builder, out: *std.ArrayList(u8), spaces: usize, first: *bool, key: []const u8) !void {
        if (!first.*) try out.appendSlice(self.alloc, ",\n");
        first.* = false;
        try self.writeJsonIndent(out, spaces);
        try self.appendJsonQuoted(out, key);
        try out.appendSlice(self.alloc, ": ");
    }

    fn writeJsonStringField(self: *Builder, out: *std.ArrayList(u8), spaces: usize, first: *bool, key: []const u8, val: []const u8) !void {
        try self.writeJsonKey(out, spaces, first, key);
        try self.appendJsonQuoted(out, val);
    }

    fn writeJsonStringArrayInline(self: *Builder, out: *std.ArrayList(u8), items: []const []const u8) !void {
        try out.append(self.alloc, '[');
        for (items, 0..) |it, idx| {
            if (idx > 0) try out.appendSlice(self.alloc, ", ");
            try self.appendJsonQuoted(out, it);
        }
        try out.append(self.alloc, ']');
    }

    fn writeOptionJson(self: *Builder, out: *std.ArrayList(u8), opt: OptionDef) !void {
        try self.writeJsonIndent(out, 4);
        try out.appendSlice(self.alloc, "{\n");
        var first = true;
        try self.writeJsonStringField(out, 6, &first, "key", opt.key);
        try self.writeJsonStringField(out, 6, &first, "label", opt.label);
        try self.writeJsonStringField(out, 6, &first, "type", opt.kind);
        if (opt.default_text) |v| try self.writeJsonStringField(out, 6, &first, "default", v);
        if (opt.help) |v| try self.writeJsonStringField(out, 6, &first, "help", v);
        if (opt.section) |v| try self.writeJsonStringField(out, 6, &first, "section", v);
        if (opt.choices.len > 0) {
            try self.writeJsonKey(out, 6, &first, "choices");
            try self.writeJsonStringArrayInline(out, opt.choices);
        }
        if (opt.advanced) {
            try self.writeJsonKey(out, 6, &first, "advanced");
            try out.appendSlice(self.alloc, "true");
        }
        if (opt.choice_titles.len > 0) {
            try self.writeJsonKey(out, 6, &first, "choice_titles");
            try self.writeJsonStringArrayInline(out, opt.choice_titles);
        }
        try out.appendSlice(self.alloc, "\n    }");
    }

    fn buildMetaJson(self: *Builder, meta: Meta) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        const a = self.alloc;
        try out.appendSlice(a, "{\n");
        var first = true;
        try self.writeJsonStringField(&out, 2, &first, "id", meta.id);
        try self.writeJsonStringField(&out, 2, &first, "name", meta.name);
        if (meta.description) |v| try self.writeJsonStringField(&out, 2, &first, "description", v);
        if (meta.group) |v| try self.writeJsonStringField(&out, 2, &first, "group", v);
        if (meta.phase) |v| try self.writeJsonStringField(&out, 2, &first, "phase", v);
        if (meta.hint) |v| try self.writeJsonStringField(&out, 2, &first, "hint", v);
        if (meta.confirm_text) |v| try self.writeJsonStringField(&out, 2, &first, "confirm_text", v);
        if (meta.data.len > 0) {
            try self.writeJsonKey(&out, 2, &first, "data");
            try self.writeJsonStringArrayInline(&out, meta.data);
        }
        if (meta.templates.len > 0) {
            try self.writeJsonKey(&out, 2, &first, "templates");
            try self.writeJsonStringArrayInline(&out, meta.templates);
        }
        if (meta.native_tasks.len > 0) {
            try self.writeJsonKey(&out, 2, &first, "native_tasks");
            try self.writeJsonStringArrayInline(&out, meta.native_tasks);
        }
        if (meta.ocr) {
            try self.writeJsonKey(&out, 2, &first, "ocr");
            try out.appendSlice(a, "true");
        }
        if (meta.options.len > 0) {
            try self.writeJsonKey(&out, 2, &first, "options");
            try out.appendSlice(a, "[\n");
            for (meta.options, 0..) |opt, oi| {
                if (oi > 0) try out.appendSlice(a, ",\n");
                try self.writeOptionJson(&out, opt);
            }
            try out.appendSlice(a, "\n  ]");
        }
        try out.appendSlice(a, "\n}\n");
        return try out.toOwnedSlice(a);
    }

    // --------------------------------------------------------------- driver

    fn writeFileAtomic(self: *Builder, path: []const u8, bytes: []const u8) anyerror!void {
        const tmp = try std.fmt.allocPrint(self.alloc, "{s}.tmp", .{path});
        const cwd = std.Io.Dir.cwd();
        var file = cwd.createFile(self.io, tmp, .{}) catch |e| return self.fail("写入 {s} 失败: {s}", .{ path, @errorName(e) });
        file.writeStreamingAll(self.io, bytes) catch |e| {
            file.close(self.io);
            return self.fail("写入 {s} 失败: {s}", .{ path, @errorName(e) });
        };
        file.close(self.io);
        cwd.rename(tmp, cwd, path, self.io) catch |e| return self.fail("写入 {s} 失败: {s}", .{ path, @errorName(e) });
    }

    fn discoverTasks(self: *Builder) anyerror![]const []const u8 {
        var dir = std.Io.Dir.cwd().openDir(self.io, fgo_root, .{ .iterate = true }) catch |e|
            return self.fail("{s} not found: {s}", .{ fgo_root, @errorName(e) });
        defer dir.close(self.io);
        var names: std.ArrayList([]const u8) = .empty;
        var it = dir.iterate();
        while (it.next(self.io) catch |e| return self.fail("扫描 {s} 失败: {s}", .{ fgo_root, @errorName(e) })) |entry| {
            if (entry.name.len == 0 or entry.name[0] == '.') continue;
            if (containsStr(&reserved_dirs, entry.name)) continue;
            const name = try self.alloc.dupe(u8, entry.name);
            const path = try std.fmt.allocPrint(self.alloc, "{s}/{s}", .{ fgo_root, name });
            const st = std.Io.Dir.cwd().statFile(self.io, path, .{}) catch continue;
            if (st.kind != .directory) continue;
            try names.append(self.alloc, name);
        }
        std.mem.sort([]const u8, names.items, {}, struct {
            fn lt(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.lessThan(u8, a, b);
            }
        }.lt);
        var ids: std.ArrayList([]const u8) = .empty;
        for (names.items) |name| {
            const meta_path = try std.fmt.allocPrint(self.alloc, "{s}/{s}/meta.lua", .{ fgo_root, name });
            if (self.isFile(meta_path)) {
                try ids.append(self.alloc, name);
                continue;
            }
            const init_path = try std.fmt.allocPrint(self.alloc, "{s}/{s}/init.lua", .{ fgo_root, name });
            if (self.isFile(init_path)) {
                return self.fail("{s}/{s}/init.lua 存在但缺少 meta.lua（任务目录必须声明 meta.lua）", .{ fgo_root, name });
            }
        }
        return try ids.toOwnedSlice(self.alloc);
    }

    fn buildTask(self: *Builder, task_id: []const u8) anyerror!BuildResult {
        const meta_path = try std.fmt.allocPrint(self.alloc, "{s}/{s}/meta.lua", .{ fgo_root, task_id });
        if (!self.isFile(meta_path)) return self.fail("任务 {s} 缺少 meta.lua", .{task_id});
        const raw = try self.readFile(meta_path, 1024 * 1024);
        const meta_src = try normalizeNewlines(self.alloc, raw);
        var parser = Parser{ .alloc = self.alloc, .src = meta_src, .file = meta_path };
        const value = parser.parseMeta() catch |e| {
            if (parser.err_msg) |m| self.err_msg = m;
            return e;
        };
        const meta = try self.validateMeta(task_id, value);
        const collected = try self.collectModules(task_id);
        const chunk = try self.buildChunk(task_id, collected.ordered, collected.entry_key);
        if (!self.check_only) {
            const dist_dir = try std.fmt.allocPrint(self.alloc, "{s}/{s}/dist", .{ fgo_root, task_id });
            std.Io.Dir.cwd().createDirPath(self.io, dist_dir) catch |e|
                return self.fail("创建目录 {s} 失败: {s}", .{ dist_dir, @errorName(e) });
            const lua_path = try std.fmt.allocPrint(self.alloc, "{s}/{s}.lua", .{ dist_dir, task_id });
            const json_path = try std.fmt.allocPrint(self.alloc, "{s}/{s}.json", .{ dist_dir, task_id });
            try self.writeFileAtomic(lua_path, chunk);
            const json_text = try self.buildMetaJson(meta);
            try self.writeFileAtomic(json_path, json_text);
        }
        return .{ .lua_bytes = chunk.len, .modules = collected.ordered.len };
    }

    fn buildBattle(self: *Builder) anyerror!BuildResult {
        const collected = try self.collectBattleModules();
        const chunk = try self.buildChunk("battle", collected.ordered, collected.entry_key);
        if (!self.check_only) {
            const dist_dir = "games/fgo/battle/dist";
            std.Io.Dir.cwd().createDirPath(self.io, dist_dir) catch |e|
                return self.fail("创建目录 {s} 失败: {s}", .{ dist_dir, @errorName(e) });
            try self.writeFileAtomic("games/fgo/battle/dist/battle.lua", chunk);
        }
        return .{ .lua_bytes = chunk.len, .modules = collected.ordered.len };
    }
};

fn containsStr(list: []const []const u8, s: []const u8) bool {
    for (list) |it| {
        if (std.mem.eql(u8, it, s)) return true;
    }
    return false;
}

fn isLowerName(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9') or c == '_';
        if (!ok) return false;
    }
    return true;
}

fn isReservedDir(name: []const u8) bool {
    return containsStr(&reserved_dirs, name);
}

fn parseLayerRoot(seg: []const u8) ?Layer {
    if (std.mem.eql(u8, seg, "battle")) return .battle;
    if (std.mem.eql(u8, seg, "shared")) return .shared;
    if (std.mem.eql(u8, seg, "gen")) return .gen;
    return null;
}

fn layerName(layer: Layer) []const u8 {
    return switch (layer) {
        .task => "task",
        .battle => "battle",
        .shared => "shared",
        .gen => "gen",
    };
}

fn layerOfRel(rel: []const u8) struct { layer: Layer, task_id: ?[]const u8 } {
    const slash = std.mem.indexOfScalar(u8, rel, '/') orelse rel.len;
    const first = rel[0..slash];
    if (parseLayerRoot(first)) |l| return .{ .layer = l, .task_id = null };
    return .{ .layer = .task, .task_id = first };
}

fn moduleKeyOfRel(alloc: std.mem.Allocator, rel: []const u8) ![]const u8 {
    const no_ext = if (std.mem.endsWith(u8, rel, ".lua")) rel[0 .. rel.len - 4] else rel;
    var out: std.ArrayList(u8) = .empty;
    for (no_ext) |c| try out.append(alloc, if (c == '/') '.' else c);
    return try out.toOwnedSlice(alloc);
}

fn countDots(s: []const u8) usize {
    var n: usize = 0;
    for (s) |c| {
        if (c == '.') n += 1;
    }
    return n;
}

fn splitDots(alloc: std.mem.Allocator, s: []const u8) ![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    var i: usize = 0;
    while (i <= s.len) : (i += 1) {
        if (i == s.len or s[i] == '.') {
            const seg = s[start..i];
            if (seg.len == 0) return &.{};
            try list.append(alloc, seg);
            start = i + 1;
        }
    }
    return try list.toOwnedSlice(alloc);
}

fn joinSegs(alloc: std.mem.Allocator, segs: []const []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (segs, 0..) |seg, idx| {
        if (idx > 0) try out.append(alloc, '/');
        try out.appendSlice(alloc, seg);
    }
    return try out.toOwnedSlice(alloc);
}

fn normalizeNewlines(alloc: std.mem.Allocator, src: []const u8) ![]const u8 {
    if (std.mem.indexOf(u8, src, "\r\n") == null) return src;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < src.len) {
        if (src[i] == '\r' and i + 1 < src.len and src[i + 1] == '\n') {
            i += 1;
            continue;
        }
        try out.append(alloc, src[i]);
        i += 1;
    }
    return try out.toOwnedSlice(alloc);
}

fn printBuildError(b: *Builder, id: []const u8, e: anyerror) void {
    const msg = b.err_msg orelse @errorName(e);
    std.debug.print("[build_lua] ERROR {s}: {s}\n", .{ id, msg });
}

pub fn main(init: std.process.Init) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(alloc);

    var check_only = false;
    var want_all = false;
    var want_battle = false;
    var targets: std.ArrayList([]const u8) = .empty;
    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--check")) {
            check_only = true;
        } else if (std.mem.eql(u8, arg, "all")) {
            want_all = true;
        } else if (std.mem.eql(u8, arg, "battle")) {
            want_battle = true;
        } else if (std.mem.startsWith(u8, arg, "-")) {
            std.debug.print("[build_lua] 未知参数: {s}\n用法: zig build build-lua -- [all|battle|<task>...] [--check]\n", .{arg});
            std.process.exit(2);
        } else {
            try targets.append(alloc, arg);
        }
    }

    var b = Builder{ .alloc = alloc, .io = io, .check_only = check_only };
    var selected: std.ArrayList([]const u8) = .empty;
    const want_all_tasks = want_all or (targets.items.len == 0 and !want_battle);
    if (want_all_tasks) {
        const all = b.discoverTasks() catch |e| {
            const msg = b.err_msg orelse @errorName(e);
            std.debug.print("[build_lua] ERROR: {s}\n", .{msg});
            std.process.exit(1);
        };
        try selected.appendSlice(alloc, all);
    } else {
        try selected.appendSlice(alloc, targets.items);
    }
    const include_battle = want_battle or want_all_tasks;
    if (!include_battle and selected.items.len == 0) {
        std.debug.print("[build_lua] 未发现任何任务（需要 games/fgo/<task>/meta.lua）\n", .{});
        std.process.exit(1);
    }

    var failed = false;
    if (include_battle) {
        const battle_present = b.isFile("games/fgo/battle/battle.lua");
        if (battle_present or want_battle) {
            b.err_msg = null;
            if (b.buildBattle()) |res| {
                std.debug.print("[build_lua] {s} battle: {d} modules, {d} bytes\n", .{
                    if (check_only) "checked" else "built",
                    res.modules,
                    res.lua_bytes,
                });
            } else |e| {
                failed = true;
                printBuildError(&b, "battle", e);
            }
        }
    }
    for (selected.items) |id| {
        b.err_msg = null;
        const res = b.buildTask(id) catch |e| {
            failed = true;
            printBuildError(&b, id, e);
            continue;
        };
        std.debug.print("[build_lua] {s} {s}: {d} modules, {d} bytes\n", .{
            if (check_only) "checked" else "built",
            id,
            res.modules,
            res.lua_bytes,
        });
    }
    if (failed) std.process.exit(1);
}
