//! 游戏包 game.json 解析（Phase 3 起步：路由模板/流程/OCR 目录，game.json 元数据）。
//! 路径字段相对 game 目录解析；ocr 省略时默认共享 assets/ocr。
//! 目前 host 用 `-game <dir>` 选择游戏包；未传时入口默认指向 FGO 游戏包路径以兼容旧启动方式。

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

    pub fn deinit(self: *GamePack, allocator: std.mem.Allocator) void {
        allocator.free(self.id);
        allocator.free(self.display_name);
        allocator.free(self.dir);
        allocator.free(self.templates);
        allocator.free(self.flows);
        allocator.free(self.ocr);
        if (self.tables) |t| allocator.free(t);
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
    if (try strField(allocator, obj, "tables", null)) |t| {
        errdefer allocator.free(t);
        tables = try resolvePath(allocator, game_dir, t);
        allocator.free(t);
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
    };
}
