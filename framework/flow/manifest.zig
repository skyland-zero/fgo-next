//! flow.json 清单解析与 capability 校验。
//!
//! 最小格式：
//! {
//!   "title": "示例流程",
//!   "description": "...",
//!   "group": "流程",
//!   "capabilities": {
//!     "templates": ["ui/"],              // 允许匹配的模板前缀；[""]=全部
//!     "native_tasks": [],                // Phase 2：允许调用的 native task/op
//!     "limits": { "memory_mb": 16, "stack_kb": 256, "max_run_ms": 60000 }
//!   }
//! }

const std = @import("std");

pub const Limits = struct {
    memory_mb: u32 = 16,
    stack_kb: u32 = 256,
    max_run_ms: u64 = 60_000,
    checkpoint_bytes: u32 = 16_384,

    pub fn memoryBytes(self: Limits) usize {
        return @as(usize, self.memory_mb) * 1024 * 1024;
    }
    pub fn stackBytes(self: Limits) usize {
        return @as(usize, self.stack_kb) * 1024;
    }
};

pub const Manifest = struct {
    id: []u8,
    title: []u8,
    description: []u8,
    group: []u8,
    /// 可选任务成熟度/阶段（UI 展示与筛选用，空=未标注）。
    phase: []u8,
    hint: []u8,
    confirm_text: []u8,
    templates: [][]u8,
    native_tasks: [][]u8,
    /// 允许 ctx.readData/writeData 访问的数据文件名（顶层文件名，精确匹配）。
    data: [][]u8,
    limits: Limits = .{},
    /// 是否允许流程调用 ctx.ocr（动态文本才允许；默认 false）。
    ocr: bool = false,
    /// flow.json 顶层 options 元数据（JSON 数组文本，供 list_flows/文档展示）。
    options_json: []u8,

    pub fn deinit(self: *Manifest, allocator: std.mem.Allocator) void {
        allocator.free(self.id);
        allocator.free(self.title);
        allocator.free(self.description);
        allocator.free(self.group);
        allocator.free(self.phase);
        allocator.free(self.hint);
        allocator.free(self.confirm_text);
        for (self.templates) |s| allocator.free(s);
        if (self.templates.len > 0) allocator.free(self.templates);
        for (self.native_tasks) |s| allocator.free(s);
        if (self.native_tasks.len > 0) allocator.free(self.native_tasks);
        for (self.data) |s| allocator.free(s);
        if (self.data.len > 0) allocator.free(self.data);
        allocator.free(self.options_json);
        self.* = undefined;
    }

    /// 模板能力：前缀匹配；数组包含 "" 表示全部允许；空数组表示不允许任何模板。
    pub fn allowsTemplate(self: *const Manifest, name: []const u8) bool {
        for (self.templates) |prefix| {
            if (prefix.len == 0) return true;
            if (std.mem.startsWith(u8, name, prefix)) return true;
        }
        return false;
    }

    pub fn allowsNativeTask(self: *const Manifest, task_id: []const u8) bool {
        for (self.native_tasks) |t| {
            if (std.mem.eql(u8, t, task_id)) return true;
        }
        return false;
    }

    pub fn allowsData(self: *const Manifest, name: []const u8) bool {
        for (self.data) |d| {
            if (std.mem.eql(u8, d, name)) return true;
        }
        return false;
    }

    pub fn clone(self: *const Manifest, allocator: std.mem.Allocator) ManifestError!Manifest {
        const id = try dupStr(allocator, self.id);
        errdefer allocator.free(id);
        const title = try dupStr(allocator, self.title);
        errdefer allocator.free(title);
        const description = try dupStr(allocator, self.description);
        errdefer allocator.free(description);
        const group = try dupStr(allocator, self.group);
        errdefer allocator.free(group);
        const phase = try dupStr(allocator, self.phase);
        errdefer allocator.free(phase);
        const hint = try dupStr(allocator, self.hint);
        errdefer allocator.free(hint);
        const confirm_text = try dupStr(allocator, self.confirm_text);
        errdefer allocator.free(confirm_text);
        const templates = try cloneList(allocator, self.templates);
        errdefer freeList(allocator, templates);
        const native_tasks = try cloneList(allocator, self.native_tasks);
        errdefer freeList(allocator, native_tasks);
        const data = try cloneList(allocator, self.data);
        errdefer freeList(allocator, data);
        const options_json = allocator.dupe(u8, self.options_json) catch return error.OutOfMemory;
        errdefer allocator.free(options_json);
        return .{
            .id = id,
            .title = title,
            .description = description,
            .group = group,
            .phase = phase,
            .hint = hint,
            .confirm_text = confirm_text,
            .templates = templates,
            .native_tasks = native_tasks,
            .data = data,
            .limits = self.limits,
            .ocr = self.ocr,
            .options_json = options_json,
        };
    }
};

fn freeList(allocator: std.mem.Allocator, list: [][]u8) void {
    for (list) |s| allocator.free(s);
    if (list.len > 0) allocator.free(list);
}

fn cloneList(allocator: std.mem.Allocator, list: []const []u8) ManifestError![][]u8 {
    if (list.len == 0) return &.{};
    var out: std.ArrayList([]u8) = .empty;
    errdefer {
        for (out.items) |s| allocator.free(s);
        out.deinit(allocator);
    }
    for (list) |s| {
        const c = allocator.dupe(u8, s) catch return error.OutOfMemory;
        out.append(allocator, c) catch {
            allocator.free(c);
            return error.OutOfMemory;
        };
    }
    return out.toOwnedSlice(allocator) catch return error.OutOfMemory;
}

pub const ManifestError = error{ InvalidManifest, OutOfMemory };

fn fail() ManifestError {
    return error.InvalidManifest;
}

fn dupStr(allocator: std.mem.Allocator, s: []const u8) ManifestError![]u8 {
    if (s.len > 4096) return fail();
    return allocator.dupe(u8, s) catch return error.OutOfMemory;
}

fn strField(allocator: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8, default: []const u8) ManifestError![]u8 {
    if (obj.get(key)) |v| {
        if (v != .string) return fail();
        return dupStr(allocator, v.string);
    }
    return dupStr(allocator, default);
}

fn stringArray(obj: std.json.ObjectMap, key: []const u8, allocator: std.mem.Allocator) ManifestError![][]u8 {
    const v = obj.get(key) orelse return &.{};
    if (v != .array) return fail();
    const items = v.array.items;
    if (items.len > 64) return fail();
    var list: std.ArrayList([]u8) = .empty;
    errdefer {
        for (list.items) |s| allocator.free(s);
        list.deinit(allocator);
    }
    for (items) |it| {
        if (it != .string) return fail();
        if (it.string.len > 128) return fail();
        const copy = allocator.dupe(u8, it.string) catch return error.OutOfMemory;
        list.append(allocator, copy) catch {
            allocator.free(copy);
            return error.OutOfMemory;
        };
    }
    return list.toOwnedSlice(allocator) catch return error.OutOfMemory;
}

fn intOpt(obj: std.json.ObjectMap, key: []const u8, default: i64) ManifestError!i64 {
    const v = obj.get(key) orelse return default;
    return switch (v) {
        .integer => |i| i,
        .float => |f| blk: {
            if (!std.math.isFinite(f) or @floor(f) != f) return fail();
            // f64 精确表示 i64 上界是 2^63（不含），防止 @intFromFloat 溢出/UB。
            if (f < @as(f64, @floatFromInt(std.math.minInt(i64))) or f >= 9223372036854775808.0) return fail();
            break :blk @intFromFloat(f);
        },
        else => fail(),
    };
}

fn isSafeDataName(name: []const u8) bool {
    if (name.len == 0 or name.len > 128) return false;
    if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return false;
    for (name) |ch| {
        if (ch == '/' or ch == '\\' or ch == ':' or ch < 0x20 or ch == 0x7f) return false;
    }
    return true;
}

fn validateOptions(opts_v: std.json.Value) bool {
    if (opts_v != .array) return false;
    const items = opts_v.array.items;
    if (items.len > 64) return false;
    for (items, 0..) |item, idx| {
        if (item != .object) return false;
        const o = item.object;
        var key: ?[]const u8 = null;
        var label: ?[]const u8 = null;
        var typ: ?[]const u8 = null;
        var choices_len: usize = 0;
        var titles_len: usize = 0;
        var it = o.iterator();
        while (it.next()) |e| {
            const k = e.key_ptr.*;
            const v = e.value_ptr.*;
            if (std.mem.eql(u8, k, "key")) {
                if (v != .string or v.string.len == 0 or v.string.len > 128) return false;
                key = v.string;
            } else if (std.mem.eql(u8, k, "label")) {
                if (v != .string or v.string.len == 0 or v.string.len > 256) return false;
                label = v.string;
            } else if (std.mem.eql(u8, k, "type")) {
                if (v != .string) return false;
                const t = v.string;
                if (!(std.mem.eql(u8, t, "text") or std.mem.eql(u8, t, "number") or
                    std.mem.eql(u8, t, "bool") or std.mem.eql(u8, t, "select") or
                    std.mem.eql(u8, t, "textarea"))) return false;
                typ = t;
            } else if (std.mem.eql(u8, k, "default")) {
                if (v != .string or v.string.len > 1024) return false;
            } else if (std.mem.eql(u8, k, "choices")) {
                if (v != .array) return false;
                choices_len = v.array.items.len;
                if (choices_len > 64) return false;
                for (v.array.items) |c| {
                    if (c != .string or c.string.len > 128) return false;
                }
            } else if (std.mem.eql(u8, k, "help")) {
                if (v != .string or v.string.len > 2048) return false;
            } else if (std.mem.eql(u8, k, "section")) {
                if (v != .string or v.string.len > 64) return false;
            } else if (std.mem.eql(u8, k, "advanced")) {
                if (v != .bool) return false;
            } else if (std.mem.eql(u8, k, "choice_titles")) {
                if (v != .array) return false;
                titles_len = v.array.items.len;
                if (titles_len > 64) return false;
                for (v.array.items) |c| {
                    if (c != .string or c.string.len == 0 or c.string.len > 256) return false;
                }
            } else {
                return false;
            }
        }
        if (key == null or label == null or typ == null) return false;
        if (titles_len > 0 and titles_len != choices_len) return false;
        if (std.mem.eql(u8, typ.?, "select") and choices_len == 0) return false;
        for (items[0..idx]) |prev| {
            if (std.mem.eql(u8, prev.object.get("key").?.string, key.?)) return false;
        }
    }
    return true;
}

fn isSafeTemplatePrefix(prefix: []const u8) bool {
    if (prefix.len == 0) return true;
    if (prefix[0] == '/') return false;
    for (prefix) |ch| {
        if (ch == '\\' or ch == ':' or ch < 0x20 or ch == 0x7f) return false;
    }
    var it = std.mem.splitScalar(u8, prefix, '/');
    while (it.next()) |seg| {
        if (std.mem.eql(u8, seg, "..")) return false;
    }
    return true;
}

/// 解析 flow.json 内容（folder_id 用于校验 manifest id 与目录一致）。
pub fn parse(allocator: std.mem.Allocator, folder_id: []const u8, bytes: []const u8) ManifestError!Manifest {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), bytes, .{}) catch return fail();
    if (parsed.value != .object) return fail();
    const obj = parsed.value.object;

    if (obj.get("id")) |v| {
        if (v != .string or !std.mem.eql(u8, v.string, folder_id)) return fail();
    }

    const id = try dupStr(allocator, folder_id);
    errdefer allocator.free(id);
    const title = try strField(allocator, obj, "title", folder_id);
    errdefer allocator.free(title);
    const description = try strField(allocator, obj, "description", "");
    errdefer allocator.free(description);
    const group = try strField(allocator, obj, "group", "流程");
    errdefer allocator.free(group);
    const phase = try strField(allocator, obj, "phase", "");
    errdefer allocator.free(phase);
    const hint = try strField(allocator, obj, "hint", "");
    errdefer allocator.free(hint);
    const confirm_text = try strField(allocator, obj, "confirm_text", "");
    errdefer allocator.free(confirm_text);

    var templates: [][]u8 = &.{};
    errdefer {
        for (templates) |s| allocator.free(s);
        if (templates.len > 0) allocator.free(templates);
    }
    var native_tasks: [][]u8 = &.{};
    errdefer {
        for (native_tasks) |s| allocator.free(s);
        if (native_tasks.len > 0) allocator.free(native_tasks);
    }
    var data: [][]u8 = &.{};
    errdefer {
        for (data) |s| allocator.free(s);
        if (data.len > 0) allocator.free(data);
    }
    var limits = Limits{};
    var ocr = false;
    var options_json: []u8 = &.{};
    errdefer if (options_json.len > 0) allocator.free(options_json);
    if (obj.get("options")) |opts_v| {
        if (!validateOptions(opts_v)) return fail();
        const text = std.json.Stringify.valueAlloc(allocator, opts_v, .{}) catch return fail();
        if (text.len > 16384) {
            allocator.free(text);
            return fail();
        }
        options_json = text;
    } else {
        options_json = allocator.dupe(u8, "[]") catch return error.OutOfMemory;
    }

    if (obj.get("capabilities")) |caps_v| {
        if (caps_v != .object) return fail();
        const caps = caps_v.object;
        templates = try stringArray(caps, "templates", allocator);
        for (templates) |prefix| {
            if (!isSafeTemplatePrefix(prefix)) return fail();
        }
        native_tasks = try stringArray(caps, "native_tasks", allocator);
        data = try stringArray(caps, "data", allocator);
        for (data) |name| {
            if (!isSafeDataName(name)) return fail();
        }
        if (caps.get("ocr")) |ocr_v| {
            if (ocr_v != .bool) return fail();
            ocr = ocr_v.bool;
        }
        if (caps.get("limits")) |lim_v| {
            if (lim_v != .object) return fail();
            const lim = lim_v.object;
            const mem = try intOpt(lim, "memory_mb", 16);
            const stack = try intOpt(lim, "stack_kb", 256);
            const max_run = try intOpt(lim, "max_run_ms", 60_000);
            const cp = try intOpt(lim, "checkpoint_bytes", 16_384);
            if (mem < 1 or mem > 256) return fail();
            if (stack < 32 or stack > 512) return fail();
            if (max_run < 100 or max_run > 3_600_000) return fail();
            if (cp < 256 or cp > 1_048_576) return fail();
            limits = .{
                .memory_mb = @intCast(mem),
                .stack_kb = @intCast(stack),
                .max_run_ms = @intCast(max_run),
                .checkpoint_bytes = @intCast(cp),
            };
        }
        // 拒绝未知 capability 键（拼写错误不能静默放宽/忽略权限）。
        var it = caps.iterator();
        while (it.next()) |e| {
            if (std.mem.eql(u8, e.key_ptr.*, "templates") or
                std.mem.eql(u8, e.key_ptr.*, "native_tasks") or
                std.mem.eql(u8, e.key_ptr.*, "data") or
                std.mem.eql(u8, e.key_ptr.*, "ocr") or
                std.mem.eql(u8, e.key_ptr.*, "limits")) continue;
            return fail();
        }
    }

    return .{
        .id = id,
        .title = title,
        .description = description,
        .group = group,
        .phase = phase,
        .hint = hint,
        .confirm_text = confirm_text,
        .templates = templates,
        .native_tasks = native_tasks,
        .data = data,
        .limits = limits,
        .ocr = ocr,
        .options_json = options_json,
    };
}

test "manifest 拒绝路径穿越前缀与超大浮点 limits" {
    const alloc = std.testing.allocator;
    const traversal =
        \\{"id":"demo","capabilities":{"templates":["ui/../secret"]}}
    ;
    try std.testing.expectError(error.InvalidManifest, parse(alloc, "demo", traversal));

    const huge_float =
        \\{"id":"demo","capabilities":{"limits":{"memory_mb":1e30}}}
    ;
    try std.testing.expectError(error.InvalidManifest, parse(alloc, "demo", huge_float));

    const ok =
        \\{"id":"demo","capabilities":{"templates":["ui/"],"limits":{"memory_mb":16}}}
    ;
    var m = try parse(alloc, "demo", ok);
    defer m.deinit(alloc);
    try std.testing.expectEqual(@as(usize, 1), m.templates.len);
}
