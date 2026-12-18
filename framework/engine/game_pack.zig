//! 游戏包 game.json 解析（路由模板/流程/OCR 目录、资源变体与静态声明）。
//! 路径字段相对 game 目录解析；ocr 省略时默认共享 assets/ocr。
//! 框架只解析通用清单字段，不包含任何具体游戏的资源路径或名字。

const std = @import("std");

pub const GamePack = struct {
    id: []u8,
    display_name: []u8,
    api_version: u32 = 1,
    dir: []u8,
    templates: []u8,
    flows: []u8,
    ocr: []u8,
    tables: ?[]u8 = null,
    region: []u8 = &.{},
    preload_templates: [][]u8 = &.{},
    legacy_data_dirs: [][]u8 = &.{},
    flow_types: ?[]u8 = null,

    pub fn deinit(self: *GamePack, allocator: std.mem.Allocator) void {
        allocator.free(self.id);
        allocator.free(self.display_name);
        allocator.free(self.dir);
        allocator.free(self.templates);
        allocator.free(self.flows);
        allocator.free(self.ocr);
        if (self.tables) |t| allocator.free(t);
        if (self.region.len > 0) allocator.free(self.region);
        for (self.preload_templates) |s| allocator.free(s);
        if (self.preload_templates.len > 0) allocator.free(self.preload_templates);
        for (self.legacy_data_dirs) |s| allocator.free(s);
        if (self.legacy_data_dirs.len > 0) allocator.free(self.legacy_data_dirs);
        if (self.flow_types) |t| allocator.free(t);
        self.* = undefined;
    }
};

pub const GamePackError = error{ InvalidGamePack, FileNotFound, OutOfMemory };

fn fail() GamePackError {
    return error.InvalidGamePack;
}

fn strField(allocator: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8, default: ?[]const u8) GamePackError!?[]u8 {
    if (obj.get(key)) |v| {
        if (v != .string) return fail();
        if (v.string.len == 0 or v.string.len > 512) return fail();
        return allocator.dupe(u8, v.string) catch return error.OutOfMemory;
    }
    if (default) |d| return allocator.dupe(u8, d) catch return error.OutOfMemory;
    return null;
}

fn stringArrayField(allocator: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8) GamePackError![][]u8 {
    const v = obj.get(key) orelse return &.{};
    if (v != .array) return fail();
    const items = v.array.items;
    if (items.len > 256) return fail();
    var list: std.ArrayList([]u8) = .empty;
    errdefer {
        for (list.items) |s| allocator.free(s);
        list.deinit(allocator);
    }
    for (items) |it| {
        if (it != .string or it.string.len == 0 or it.string.len > 256) return fail();
        const copy = allocator.dupe(u8, it.string) catch return error.OutOfMemory;
        list.append(allocator, copy) catch {
            allocator.free(copy);
            return error.OutOfMemory;
        };
    }
    return list.toOwnedSlice(allocator) catch return error.OutOfMemory;
}

fn resolvePath(allocator: std.mem.Allocator, base_dir: []const u8, rel: []const u8) GamePackError![]u8 {
    if (std.fs.path.isAbsolute(rel)) return allocator.dupe(u8, rel) catch return error.OutOfMemory;
    return std.fs.path.join(allocator, &.{ base_dir, rel }) catch return error.OutOfMemory;
}

fn resolveField(allocator: std.mem.Allocator, base_dir: []const u8, obj: std.json.ObjectMap, key: []const u8, shared_default: ?[]const u8) GamePackError![]u8 {
    if (obj.get(key)) |v| {
        if (v != .string or v.string.len == 0 or v.string.len > 512) return fail();
        return resolvePath(allocator, base_dir, v.string);
    }
    return allocator.dupe(u8, shared_default orelse "") catch return error.OutOfMemory;
}

fn readFileAny(io: std.Io, allocator: std.mem.Allocator, path: []const u8, max_bytes: usize) ![]u8 {
    if (std.Io.Dir.path.isAbsolute(path)) {
        const dir_path = std.Io.Dir.path.dirname(path) orelse return error.FileNotFound;
        const base = std.Io.Dir.path.basename(path);
        var dir = try std.Io.Dir.openDirAbsolute(io, dir_path, .{});
        defer dir.close(io);
        return dir.readFileAlloc(io, base, allocator, .limited(max_bytes));
    }
    return std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(max_bytes));
}

pub fn load(allocator: std.mem.Allocator, io: std.Io, game_dir_in: []const u8) GamePackError!GamePack {
    var game_dir = game_dir_in;
    while (game_dir.len > 0 and (game_dir[game_dir.len - 1] == '/' or game_dir[game_dir.len - 1] == '\\')) {
        game_dir = game_dir[0 .. game_dir.len - 1];
    }
    if (game_dir.len == 0) return fail();
    const cfg_path = std.fs.path.join(allocator, &.{ game_dir, "game.json" }) catch return error.OutOfMemory;
    defer allocator.free(cfg_path);
    const raw = readFileAny(io, allocator, cfg_path, 256 * 1024) catch return error.FileNotFound;
    defer allocator.free(raw);

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), raw, .{}) catch return fail();
    if (parsed.value != .object) return fail();
    const obj = parsed.value.object;

    const default_id = std.fs.path.basename(game_dir);
    const id = (try strField(allocator, obj, "id", default_id)) orelse return fail();
    errdefer allocator.free(id);
    const display_name = (try strField(allocator, obj, "displayName", id)) orelse return fail();
    errdefer allocator.free(display_name);

    var api_version: u32 = 1;
    if (obj.get("apiVersion")) |v| {
        if (v != .integer or v.integer < 1 or v.integer > 1000) return fail();
        api_version = @intCast(v.integer);
    }

    const dir_copy = allocator.dupe(u8, game_dir) catch return error.OutOfMemory;
    errdefer allocator.free(dir_copy);

    const templates = try resolveField(allocator, game_dir, obj, "templates", null);
    errdefer allocator.free(templates);
    if (templates.len == 0) return fail();
    const flows = try resolveField(allocator, game_dir, obj, "flows", null);
    errdefer allocator.free(flows);
    if (flows.len == 0) return fail();
    const ocr = try resolveField(allocator, game_dir, obj, "ocr", "assets/ocr");
    errdefer allocator.free(ocr);

    var tables: ?[]u8 = null;
    errdefer if (tables) |t| allocator.free(t);
    if (try strField(allocator, obj, "tables", null)) |t| {
        defer allocator.free(t);
        tables = try resolvePath(allocator, game_dir, t);
    }

    var region: []u8 = &.{};
    errdefer if (region.len > 0) allocator.free(region);
    if (try strField(allocator, obj, "region", null)) |r| region = r;
    const preload_templates = try stringArrayField(allocator, obj, "preloadTemplates");
    errdefer {
        for (preload_templates) |s| allocator.free(s);
        if (preload_templates.len > 0) allocator.free(preload_templates);
    }
    const legacy_data_dirs = try stringArrayField(allocator, obj, "legacyDataDirs");
    errdefer {
        for (legacy_data_dirs) |s| allocator.free(s);
        if (legacy_data_dirs.len > 0) allocator.free(legacy_data_dirs);
    }
    var flow_types: ?[]u8 = null;
    errdefer if (flow_types) |t| allocator.free(t);
    if (obj.get("flowTypes")) |v| {
        if (v != .string or v.string.len == 0 or v.string.len > 512) return fail();
        flow_types = try resolvePath(allocator, game_dir, v.string);
    }

    return .{
        .id = id,
        .display_name = display_name,
        .api_version = api_version,
        .dir = dir_copy,
        .templates = templates,
        .flows = flows,
        .ocr = ocr,
        .tables = tables,
        .region = region,
        .preload_templates = preload_templates,
        .legacy_data_dirs = legacy_data_dirs,
        .flow_types = flow_types,
    };
}
