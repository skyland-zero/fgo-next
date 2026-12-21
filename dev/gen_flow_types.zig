//! Generate FlowContext / NativeTaskId declarations: zig build flow-types -> games/fgo/types/fgo.d.ts
const std = @import("std");
const fgo = @import("neo_fgo");
const neo_fgo_game = @import("neo_fgo_game");

pub fn main(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(alloc);
    var out_path: []const u8 = "games/fgo/types/fgo.d.ts";
    var game_dir: []const u8 = "games/fgo";
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "-o") and i + 1 < args.len) {
            i += 1;
            out_path = args[i];
        } else if (std.mem.eql(u8, args[i], "-game") and i + 1 < args.len) {
            i += 1;
            game_dir = args[i];
        }
    }
    var extra: []const u8 = "";
    if (fgo.game_pack.load(alloc, io, game_dir)) |pack| {
        if (pack.flow_types) |path| {
            extra = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(256 * 1024)) catch "";
        }
    } else |_| {}
    const text = try fgo.flow_types_gen.generate(alloc, neo_fgo_game.getTaskMeta(), extra);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = text });
    std.debug.print("flow-types: wrote {s} ({d} bytes, {d} native tasks)\n", .{ out_path, text.len, neo_fgo_game.getTaskMeta().len });
}
