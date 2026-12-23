//! 一条命令制作/标定模板：裁剪 + 字芯 alpha mask + 用 OpenCV shim 量分。
//! 用法：
//!   zig run tools/template_tool.zig -- make <src图> <out.png> <x> <y> <w> <h> [规则|preset] [--score]
//!   zig run tools/template_tool.zig -- score <帧图> <模板.png> [rx ry rw rh]
//! 规则 preset：yellow / yellow-soft / white / cyan / gray / dark / bright-rim / none；
//! 或自定义 "rmin,gmin,bmax,rbmin"（如 "215,165,150,70"）。
//! 依赖 zig-out/bin 下的 automation_stb.dll / automation_opencv_shim.dll。
const std = @import("std");
const HANDLE = std.os.windows.HANDLE;
extern "kernel32" fn LoadLibraryExW(lpLibFileName: [*:0]const u16, hFile: ?HANDLE, dwFlags: u32) ?HANDLE;
extern "kernel32" fn GetProcAddress(hModule: HANDLE, lpProcName: [*:0]const u8) usize;
const LOAD_WITH_ALTERED_SEARCH_PATH: u32 = 0x0008;

const FnStbLoad = *const fn ([*]const u8, c_int, *c_int, *c_int, *c_int, c_int) callconv(.c) ?[*]u8;
const FnStbFree = *const fn (?*anyopaque) callconv(.c) void;
const FnStbWritePng = *const fn (WriteCb, ?*anyopaque, c_int, c_int, c_int, [*]const u8, c_int) callconv(.c) c_int;
const FnCreate = *const fn ([*]const u8, i32, i32, i32) callconv(.c) ?*anyopaque;
const FnResize = *const fn ([*]const u8, i32, i32, i32, i32, [*]u8) callconv(.c) i32;
const FnMatch = *const fn (*anyopaque, [*]const u8, i32, i32, i32, i32, i32, i32, *f64, *i32, *i32) callconv(.c) i32;
const FnDestroy = *const fn (*anyopaque) callconv(.c) void;
const WriteCb = *const fn (?*anyopaque, ?*anyopaque, c_int) callconv(.c) void;

const Stb = struct { load: FnStbLoad, free: FnStbFree, png: FnStbWritePng };
const Ocv = struct { create: FnCreate, resize: FnResize, match: FnMatch, destroy: FnDestroy };

fn bind(T: type, a: usize) T {
    const p: *const anyopaque = @ptrFromInt(a);
    return @ptrCast(@alignCast(p));
}
fn dll(alloc: std.mem.Allocator, default_path: []const u8) ?HANDLE {
    const w = std.unicode.utf8ToUtf16LeAllocZ(alloc, default_path) catch return null;
    return LoadLibraryExW(w.ptr, null, LOAD_WITH_ALTERED_SEARCH_PATH);
}
fn loadStb(alloc: std.mem.Allocator) ?Stb {
    const h = dll(alloc, "zig-out/bin/automation_stb.dll") orelse return null;
    return .{
        .load = bind(FnStbLoad, GetProcAddress(h, "automation_stbi_load_from_memory")),
        .free = bind(FnStbFree, GetProcAddress(h, "automation_stbi_image_free")),
        .png = bind(FnStbWritePng, GetProcAddress(h, "automation_stbi_write_png_to_func")),
    };
}
fn loadOcv(alloc: std.mem.Allocator) ?Ocv {
    const h = dll(alloc, "zig-out/bin/automation_opencv_shim.dll") orelse return null;
    return .{
        .create = bind(FnCreate, GetProcAddress(h, "ocv_create")),
        .resize = bind(FnResize, GetProcAddress(h, "ocv_resize")),
        .match = bind(FnMatch, GetProcAddress(h, "ocv_match")),
        .destroy = bind(FnDestroy, GetProcAddress(h, "ocv_destroy")),
    };
}

const Img = struct { pix: []u8, w: i32, h: i32 };
fn decode(alloc: std.mem.Allocator, stb: Stb, io: std.Io, path: []const u8) !Img {
    const raw = try std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(64 * 1024 * 1024));
    var w: c_int = 0; var h: c_int = 0; var c: c_int = 0;
    const p = stb.load(raw.ptr, @intCast(raw.len), &w, &h, &c, 4) orelse return error.DecodeFailed;
    return .{ .pix = p[0..@intCast(w * h * 4)], .w = w, .h = h };
}
fn standard(alloc: std.mem.Allocator, ocv: Ocv, img: Img) ![]u8 {
    const out = try alloc.alloc(u8, 1280 * 720 * 4);
    if (img.w == 1280 and img.h == 720) {
        @memcpy(out, img.pix);
    } else {
        if (ocv.resize(img.pix.ptr, img.w, img.h, 1280, 720, out.ptr) != 0) return error.ResizeFailed;
    }
    return out;
}
const Sink = struct { alloc: std.mem.Allocator, buf: std.ArrayList(u8) = .empty };
fn sinkCb(ctx: ?*anyopaque, data: ?*anyopaque, size: c_int) callconv(.c) void {
    const sink: *Sink = @ptrCast(@alignCast(ctx orelse return));
    const bytes: [*]const u8 = @ptrCast(data orelse return);
    sink.buf.appendSlice(sink.alloc, bytes[0..@intCast(size)]) catch {};
}
fn writePng(alloc: std.mem.Allocator, stb: Stb, io: std.Io, path: []const u8, pix: []const u8, w: i32, h: i32) !void {
    var sink = Sink{ .alloc = alloc };
    defer sink.buf.deinit(alloc);
    if (stb.png(sinkCb, &sink, w, h, 4, pix.ptr, w * 4) == 0) return error.WriteFailed;
    var f = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer f.close(io);
    try f.writeStreamingAll(io, sink.buf.items);
}

const Rule = struct { r: i32 = 0, g: i32 = 0, b: i32 = 256, rb: i32 = 0, mode: enum { none, custom, white, cyan, gray, dark, bright_rim } = .none };
fn ruleFrom(s: []const u8) Rule {
    if (std.mem.eql(u8, s, "yellow")) return .{ .r = 215, .g = 165, .b = 150, .rb = 70, .mode = .custom };
    if (std.mem.eql(u8, s, "yellow-soft")) return .{ .r = 190, .g = 150, .b = 175, .rb = 55, .mode = .custom };
    if (std.mem.eql(u8, s, "white")) return .{ .mode = .white };
    if (std.mem.eql(u8, s, "cyan")) return .{ .mode = .cyan };
    if (std.mem.eql(u8, s, "gray")) return .{ .mode = .gray };
    if (std.mem.eql(u8, s, "dark")) return .{ .mode = .dark };
    if (std.mem.eql(u8, s, "bright-rim")) return .{ .mode = .bright_rim };
    if (std.mem.eql(u8, s, "none")) return .{ .mode = .none };
    var it = std.mem.splitScalar(u8, s, ',');
    var out = Rule{ .mode = .custom };
    out.r = std.fmt.parseInt(i32, it.next() orelse "0", 10) catch 0;
    out.g = std.fmt.parseInt(i32, it.next() orelse "0", 10) catch 0;
    out.b = std.fmt.parseInt(i32, it.next() orelse "256", 10) catch 256;
    out.rb = std.fmt.parseInt(i32, it.next() orelse "0", 10) catch 0;
    return out;
}
fn keep(rule: Rule, r: i32, g: i32, b: i32) bool {
    return switch (rule.mode) {
        .none => true,
        .custom => r >= rule.r and g >= rule.g and b <= rule.b and (r - b) >= rule.rb,
        .white => r >= 200 and g >= 200 and b >= 200,
        .cyan => b > r + 20 and g > r + 10 and @divTrunc(r + g + b, 3) > 140,
        .gray => @abs(r - g) < 20 and @abs(g - b) < 20 and @divTrunc(r + g + b, 3) >= 80 and @divTrunc(r + g + b, 3) <= 190,
        .dark => r <= 16 and g <= 16 and b <= 16,
        .bright_rim => r >= 150 and g >= 140 and b >= 110 and @divTrunc(r + g + b, 3) >= 145,
    };
}
fn score(ocv: Ocv, frame: []const u8, tpl: Img, roi: [4]i32) struct { f64, i32, i32 } {
    const h = ocv.create(frame.ptr, 1280, 720, 1) orelse return .{ 2, 0, 0 };
    defer ocv.destroy(h);
    var s: f64 = 2; var x: i32 = 0; var y: i32 = 0;
    _ = ocv.match(h, tpl.pix.ptr, tpl.w, tpl.h, roi[0], roi[1], roi[2], roi[3], &s, &x, &y);
    return .{ s, x, y };
}

fn need(args: []const []const u8, n: usize, usage: []const u8) !void {
    if (args.len < n) {
        std.debug.print("用法: {s}\n", .{usage});
        return error.BadArgs;
    }
}
fn intArg(s: []const u8) !i32 { return std.fmt.parseInt(i32, s, 10); }

pub fn main(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(alloc);
    try need(args, 2, "make <src> <out.png> <x> <y> <w> <h> [规则] [--score] | score <帧> <模板> [rx ry rw rh]");
    const stb = loadStb(alloc) orelse return error.StbDllNotFound;
    const ocv = loadOcv(alloc) orelse return error.OpencvDllNotFound;

    if (std.mem.eql(u8, args[1], "make")) {
        try need(args, 8, "make <src> <out.png> <x> <y> <w> <h> [规则] [--score]");
        const src = try decode(alloc, stb, io, args[2]);
        const frame = try standard(alloc, ocv, src);
        const x0 = try intArg(args[4]); const y0 = try intArg(args[5]);
        const w = try intArg(args[6]); const h = try intArg(args[7]);
        if (x0 < 0 or y0 < 0 or w <= 0 or h <= 0 or x0 + w > 1280 or y0 + h > 720) return error.BadRoi;
        const rule = ruleFrom(if (args.len > 8 and !std.mem.eql(u8, args[8], "--score")) args[8] else "none");
        const out = try alloc.alloc(u8, @intCast(w * h * 4));
        const core = try alloc.alloc(bool, @intCast(w * h));
        var y: i32 = 0;
        while (y < h) : (y += 1) {
            var x: i32 = 0;
            while (x < w) : (x += 1) {
                const si: usize = @intCast(((y0 + y) * 1280 + (x0 + x)) * 4);
                const r: i32 = frame[si];
                const g: i32 = frame[si + 1];
                const b: i32 = frame[si + 2];
                core[@intCast(y * w + x)] = keep(rule, r, g, b);
            }
        }
        var opaque_n: usize = 0;
        y = 0;
        while (y < h) : (y += 1) {
            var x: i32 = 0;
            while (x < w) : (x += 1) {
                const si: usize = @intCast(((y0 + y) * 1280 + (x0 + x)) * 4);
                const di: usize = @intCast((y * w + x) * 4);
                var on = core[@intCast(y * w + x)];
                if (!on and rule.mode == .bright_rim) {
                    const r: i32 = frame[si];
                    const g: i32 = frame[si + 1];
                    const b: i32 = frame[si + 2];
                    if (@divTrunc(r + g + b, 3) < 145) {
                        var dy: i32 = -1;
                        outer: while (dy <= 1) : (dy += 1) {
                            var dx: i32 = -1;
                            while (dx <= 1) : (dx += 1) {
                                const nx = x + dx;
                                const ny = y + dy;
                                if (nx >= 0 and ny >= 0 and nx < w and ny < h and core[@intCast(ny * w + nx)]) {
                                    on = true;
                                    break :outer;
                                }
                            }
                        }
                    }
                }
                out[di] = frame[si];
                out[di + 1] = frame[si + 1];
                out[di + 2] = frame[si + 2];
                out[di + 3] = if (on) 255 else 0;
                if (on) opaque_n += 1;
            }
        }
        try writePng(alloc, stb, io, args[3], out, w, h);
        std.debug.print("saved {s} {d}x{d} opaque_n={d}/{d}\n", .{ args[3], w, h, opaque_n, w * h });
        if (args.len > 9 and std.mem.eql(u8, args[9], "--score")) {
            const tpl = try decode(alloc, stb, io, args[3]);
            const r = score(ocv, frame, tpl, .{ x0, y0, w, h });
            std.debug.print("score={d:.6} x={d} y={d}\n", .{ r[0], r[1], r[2] });
        }
    } else if (std.mem.eql(u8, args[1], "score")) {
        try need(args, 4, "score <帧> <模板> [rx ry rw rh]");
        const f = try decode(alloc, stb, io, args[2]);
        const frame = try standard(alloc, ocv, f);
        const tpl = try decode(alloc, stb, io, args[3]);
        const roi: [4]i32 = if (args.len >= 8) .{ try intArg(args[4]), try intArg(args[5]), try intArg(args[6]), try intArg(args[7]) } else .{ 0, 0, 1280, 720 };
        const r = score(ocv, frame, tpl, roi);
        std.debug.print("score={d:.6} x={d} y={d}\n", .{ r[0], r[1], r[2] });
    } else {
        std.debug.print("未知命令: {s}\n", .{args[1]});
        return error.BadArgs;
    }
}
