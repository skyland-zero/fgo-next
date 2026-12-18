//! 生成 FlowContext 类型声明：zig build flow-types -> games/fgo/types/fgo.d.ts
const std = @import("std");
const fgo = @import("fgo_next");
const fgo_game = @import("fgo_game");

pub fn main(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(alloc);
    var out_path: []const u8 = "games/fgo/types/fgo.d.ts";
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "-o") and i + 1 < args.len) {
            i += 1;
            out_path = args[i];
        }
    }
    const text = try fgo.flow_types_gen.generate(alloc, fgo_game.getTaskMeta());
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = text });
    std.debug.print("flow-types: wrote {s} ({d} bytes, {d} native tasks)\n", .{ out_path, text.len, fgo_game.getTaskMeta().len });
}
