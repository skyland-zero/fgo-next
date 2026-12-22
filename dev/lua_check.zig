//! Lua 库模块离线自检（无设备、无任务运行时）：把 games/fgo/{shared,battle,gen}/**/*.lua
//! 以简化 require 装配成单 chunk 并用 flow_lua.dll 运行入口脚本。
//!
//! 用法：
//!   zig build lua-check -- --entry dev/lua/p1_check.lua
//! 入口脚本返回 `{ run = function() -> number }`；返回值 = 失败断言数（0 成功）。
//! 脚本内日志/失败详情通过 `host.call("log"|"fail", text)` 输出（仅本 dev 工具提供）。

const std = @import("std");
const fgo = @import("neo_fgo");
const lua_vm = fgo.flow_lua;

const max_file = 16 * 1024 * 1024;

fn callCb(_: ?*anyopaque, op_ptr: [*]const u8, op_len: usize, args_ptr: [*]const u8, args_len: usize, out: [*]u8, out_cap: usize, out_len: *usize) callconv(.c) i32 {
    _ = out;
    _ = out_cap;
    out_len.* = 0;
    std.debug.print("[lua-check] {s}: {s}\n", .{ op_ptr[0..op_len], args_ptr[0..args_len] });
    return 0;
}

const Collected = struct {
    key: []const u8,
    source: []const u8,
};

fn collectDir(
    alloc: std.mem.Allocator,
    io: std.Io,
    root: []const u8,
    rel_dir: []const u8,
    out: *std.ArrayList(Collected),
) !void {
    const full = if (rel_dir.len == 0)
        try alloc.dupe(u8, root)
    else
        try std.fmt.allocPrint(alloc, "{s}/{s}", .{ root, rel_dir });
    var dir = std.Io.Dir.cwd().openDir(io, full, .{ .iterate = true }) catch return;
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        if (std.mem.eql(u8, e.name, "dist")) continue;
        const child_rel = if (rel_dir.len == 0)
            try alloc.dupe(u8, e.name)
        else
            try std.fmt.allocPrint(alloc, "{s}/{s}", .{ rel_dir, e.name });
        const st = dir.statFile(io, e.name, .{}) catch continue;
        if (st.kind == .directory) {
            try collectDir(alloc, io, root, child_rel, out);
        } else if (st.kind == .file and std.mem.endsWith(u8, e.name, ".lua")) {
            const full_file = try std.fmt.allocPrint(alloc, "{s}/{s}", .{ root, child_rel });
            const raw = std.Io.Dir.cwd().readFileAlloc(io, full_file, alloc, .limited(max_file)) catch |err| {
                std.debug.print("[lua-check] 读取失败 {s}: {s}\n", .{ full_file, @errorName(err) });
                return err;
            };
            const no_ext = child_rel[0 .. child_rel.len - 4];
            const key = try alloc.alloc(u8, no_ext.len);
            for (no_ext, 0..) |c, i| key[i] = if (c == '/') '.' else c;
            try out.append(alloc, .{ .key = key, .source = raw });
        }
    }
}

pub fn main(init: std.process.Init) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = init.io;
    fgo.host.shrinkStdIoStack(io);
    const args = try init.minimal.args.toSlice(alloc);

    var entry_path: []const u8 = "";
    var root: []const u8 = "games/fgo";
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--entry") and i + 1 < args.len) {
            i += 1;
            entry_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--root") and i + 1 < args.len) {
            i += 1;
            root = args[i];
        } else {
            std.debug.print("[lua-check] 未知参数: {s}\n", .{args[i]});
            std.process.exit(2);
        }
    }
    if (entry_path.len == 0) {
        std.debug.print("[lua-check] 缺少 --entry <lua>\n", .{});
        std.process.exit(2);
    }

    var mods: std.ArrayList(Collected) = .empty;
    for ([_][]const u8{ "shared", "battle", "gen" }) |layer| {
        try collectDir(alloc, io, root, layer, &mods);
    }
    const entry_src = std.Io.Dir.cwd().readFileAlloc(io, entry_path, alloc, .limited(max_file)) catch |err| {
        std.debug.print("[lua-check] 读取入口失败 {s}: {s}\n", .{ entry_path, @errorName(err) });
        std.process.exit(2);
    };
    try mods.append(alloc, .{ .key = "dev.entry", .source = entry_src });

    var chunk: std.ArrayList(u8) = .empty;
    try chunk.appendSlice(alloc,
        "local __mods = {}\n" ++
            "local __loaded = {}\n" ++
            "local __load\n" ++
            "__load = function(name)\n" ++
            "  local v = __loaded[name]\n" ++
            "  if v ~= nil then return v end\n" ++
            "  local f = __mods[name]\n" ++
            "  if not f then error('lua module not found: ' .. tostring(name), 2) end\n" ++
            "  v = f()\n" ++
            "  if v == nil then v = true end\n" ++
            "  __loaded[name] = v\n" ++
            "  return v\n" ++
            "end\n\n",
    );
    for (mods.items) |m| {
        try chunk.appendSlice(alloc, "__mods[\"");
        try chunk.appendSlice(alloc, m.key);
        try chunk.appendSlice(alloc, "\"] = function()\n  local require = function(spec) return __load(spec) end\n");
        try chunk.appendSlice(alloc, m.source);
        try chunk.appendSlice(alloc, "\nend\n\n");
    }
    try chunk.appendSlice(alloc, "return __load(\"dev.entry\")\n");

    var host = lua_vm.Host{ .call_fn = callCb };
    var vm = lua_vm.Vm.initWithOptions(alloc, &host, .{
        .memory_bytes = 128 * 1024 * 1024,
        .run_timeout_ms = 30_000,
    }, "") catch |err| {
        std.debug.print("[lua-check] VM 创建失败: {s}\n", .{@errorName(err)});
        std.process.exit(2);
    };
    defer vm.deinit();
    var out_ret: i32 = 0;
    const lanes = lua_vm.LanesView{ .out_ret = &out_ret };
    if (vm.bind(&lanes) != lua_vm.Status.ok) {
        std.debug.print("[lua-check] lane 绑定失败: {s}\n", .{vm.lastError()});
        std.process.exit(2);
    }
    if (vm.eval(chunk.items, "dev_lua_check") != lua_vm.Status.ok) {
        std.debug.print("[lua-check] 加载失败: {s}\n", .{vm.lastError()});
        std.process.exit(1);
    }
    const rc = vm.callStr("run", "");
    if (rc != lua_vm.Status.ok) {
        std.debug.print("[lua-check] 执行失败 ({d}): {s}\n", .{ rc, vm.lastError() });
        std.process.exit(1);
    }
    if (out_ret != 0) {
        std.debug.print("[lua-check] 失败断言数: {d} (modules={d})\n", .{ out_ret, mods.items.len });
        std.process.exit(1);
    }
    std.debug.print("[lua-check] OK modules={d} chunk_bytes={d}\n", .{ mods.items.len, chunk.items.len });
}
