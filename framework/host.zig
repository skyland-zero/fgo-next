//! Generic host helpers shared by server / MCP entry points.

const std = @import("std");
const engine_mod = @import("engine/engine.zig");
const game_pack_mod = @import("engine/game_pack.zig");
const app_paths = @import("app_paths.zig");

pub const ResolveOptions = struct {
    game_dir: []const u8,
    game_dir_explicit: bool = false,
    templates_opt: ?[]const u8 = null,
    ocr_opt: ?[]const u8 = null,
    flow_opt: ?[]const u8 = null,
    default_templates: []const u8,
    default_flows: []const u8,
    default_ocr: []const u8 = "assets/ocr",
};

pub const ResolvedGame = struct {
    pack: ?game_pack_mod.GamePack = null,
    templates_dir: []const u8,
    ocr_dir: []const u8,
    flow_dir: []const u8,
};

/// 默认游戏包目录：优先 <exe目录>\games\fgo（便携安装布局），
/// 其次开发布局 <exe目录>\..\..\games\fgo（zig-out/bin），最后回退 CWD 的 games/fgo。
pub fn defaultGameDirAlloc(allocator: std.mem.Allocator, io: std.Io) ![]u8 {
    const install_dir = app_paths.installDirAlloc(io, allocator) catch
        return allocator.dupe(u8, "games/fgo");
    defer allocator.free(install_dir);
    const candidates = [_][]const []const u8{
        &.{ install_dir, "games", "fgo" },
        &.{ install_dir, "..", "..", "games", "fgo" },
    };
    for (candidates) |parts| {
        const dir_path = std.fs.path.join(allocator, parts) catch continue;
        const game_json = std.fs.path.join(allocator, &.{ dir_path, "game.json" }) catch {
            allocator.free(dir_path);
            continue;
        };
        defer allocator.free(game_json);
        if (std.Io.Dir.cwd().access(io, game_json, .{})) |_| {
            return dir_path;
        } else |_| {}
        allocator.free(dir_path);
    }
    return allocator.dupe(u8, "games/fgo");
}

pub fn shrinkStdIoStack(io: std.Io) void {
    const ud = io.userdata orelse return;
    const threaded: *std.Io.Threaded = @ptrCast(@alignCast(ud));
    threaded.stack_size = 1024 * 1024;
    threaded.async_limit = .limited(2);
    threaded.concurrent_limit = .limited(2);
}

pub fn resolveGame(
    allocator: std.mem.Allocator,
    io: std.Io,
    opts: ResolveOptions,
) !ResolvedGame {
    var templates_dir: []const u8 = opts.templates_opt orelse opts.default_templates;
    var ocr_dir: []const u8 = opts.ocr_opt orelse opts.default_ocr;
    var flow_dir: []const u8 = opts.flow_opt orelse opts.default_flows;
    var pack: ?game_pack_mod.GamePack = null;
    if (opts.game_dir.len > 0) {
        if (game_pack_mod.load(allocator, io, opts.game_dir)) |gp| {
            pack = gp;
            templates_dir = opts.templates_opt orelse gp.templates;
            flow_dir = opts.flow_opt orelse gp.flows;
            ocr_dir = opts.ocr_opt orelse gp.ocr;
        } else |err| {
            if (opts.game_dir_explicit) return err;
        }
    }
    return .{
        .pack = pack,
        .templates_dir = templates_dir,
        .ocr_dir = ocr_dir,
        .flow_dir = flow_dir,
    };
}

pub fn applyGamePack(
    allocator: std.mem.Allocator,
    io: std.Io,
    engine: *engine_mod.Engine,
    resolved: *const ResolvedGame,
) void {
    engine.setTemplatesFallback("");
    engine.setFlowDir(resolved.flow_dir);
    engine.initOcr(resolved.ocr_dir);
    if (resolved.pack) |*gp| {
        engine.setGameIdentity(gp.id, gp.display_name);
        engine.setTemplatesRegion(gp.region);
        engine.setPreloadTemplates(gp.preload_templates);
        app_paths.migrateLegacyData(allocator, io, gp.legacy_data_dirs);
    }
}
