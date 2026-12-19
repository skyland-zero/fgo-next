//! games/fgo/tools/gen_servant_templates.zig
//!
//! 从者战斗模板补齐工具（Zig）：从 Kazemai（茹西教王的理想鄉）抓取 Face/Commands
//! 原图，按 FGO-py 同款裁剪参数生成 portrait.png / card.png。
//!
//! 纪律：只补缺漏——已有 portrait.png / card.png 的文件原样跳过，绝不覆盖。
//!
//! 编译（本工程 vendored stb，零外部依赖）：
//!   zig build-exe games/fgo/tools/gen_servant_templates.zig -O ReleaseFast -femit-bin=zig-out/bin/gen_servant_templates ^
//!     third_party/stb_image_impl.c third_party/stb_image_write_impl.c -Ithird_party -lc
//!   Copy-Item zig-out/bin/gen_servant_templates zig-out/bin/gen_servant_templates.exe
//!   （Zig 0.17 的 -femit-bin 不接受 .exe 后缀，需改名后才能在其他目录执行）
//! 运行（工作目录 = 仓库根）：
//!   zig-out/bin/gen_servant_templates.exe     # 默认补 478..487
//!   zig-out/bin/gen_servant_templates.exe 490 491 # 指定编号
//!
//! 图像来源/许可证见 games/fgo/templates/SOURCES.md；裁剪参数由 435/450/465/477
//! 现有模板与 Kazemai 原图逐像素对拍反推。

const std = @import("std");

// vendored stb（third_party/stb_image*.c），手写 extern 避免 @cImport 的 C 翻译依赖。
extern fn stbi_load_from_memory(buffer: [*]const u8, len: c_int, x: *c_int, y: *c_int, comp: *c_int, req_comp: c_int) ?[*]u8;
extern fn stbi_image_free(p: ?*anyopaque) void;
extern fn stbi_write_png_to_mem(pixels: [*]const u8, stride_bytes: usize, x: c_int, y: c_int, comp: c_int, out_len: *c_int) ?[*]u8;

const Image = struct { w: u32, h: u32, pix: []u8 };
const Crop = struct { x: u32, y: u32, w: u32, h: u32 };

// 对拍反推的裁剪参数（Kazemai 原图 -> FGO-py 模板切片）
const portrait_crop = Crop{ .x = 21, .y = 12, .w = 81, .h = 63 }; // Face 128x128 -> 81x63
const card_crop = Crop{ .x = 77, .y = 62, .w = 98, .h = 47 }; // Commands 256x256 -> 98x47

fn fileExists(io: std.Io, path: []const u8) bool {
    _ = std.Io.Dir.cwd().statFile(io, path, .{}) catch return false;
    return true;
}

fn fetch(alloc: std.mem.Allocator, io: std.Io, url: []const u8) ![]u8 {
    var client: std.http.Client = .{ .allocator = alloc, .io = io };
    defer client.deinit();
    var aw = std.Io.Writer.Allocating.init(alloc);
    errdefer aw.deinit();
    const res = try client.fetch(.{
        .location = .{ .url = url },
        .response_writer = &aw.writer,
    });
    if (res.status != .ok) return error.HttpFailed;
    return aw.toOwnedSlice();
}

fn decode(alloc: std.mem.Allocator, bytes: []const u8) !Image {
    var w: c_int = 0;
    var h: c_int = 0;
    var n: c_int = 0;
    const p = stbi_load_from_memory(bytes.ptr, @intCast(bytes.len), &w, &h, &n, 4) orelse return error.DecodeFailed;
    defer stbi_image_free(@ptrCast(p));
    const len: usize = @intCast(@as(i64, w) * @as(i64, h) * 4);
    const pix = try alloc.dupe(u8, @as([*]const u8, @ptrCast(p))[0..len]);
    return .{ .w = @intCast(w), .h = @intCast(h), .pix = pix };
}

fn stack(alloc: std.mem.Allocator, imgs: []const Image, crop: Crop) ![]u8 {
    const out_h = crop.h * imgs.len;
    const out = try alloc.alloc(u8, @as(usize, crop.w) * out_h * 4);
    for (imgs, 0..) |img, idx| {
        if (img.w < crop.x + crop.w or img.h < crop.y + crop.h) return error.ImageTooSmall;
        var y: u32 = 0;
        while (y < crop.h) : (y += 1) {
            const s = (@as(usize, crop.y + y) * img.w + crop.x) * 4;
            const d = (@as(usize, idx) * crop.h + y) * crop.w * 4;
            @memcpy(out[d .. d + crop.w * 4], img.pix[s .. s + crop.w * 4]);
        }
    }
    return out;
}

fn encodePng(alloc: std.mem.Allocator, pix: []const u8, w: u32, h: u32) ![]u8 {
    var len: c_int = 0;
    const p = stbi_write_png_to_mem(pix.ptr, @as(usize, w) * 4, @intCast(w), @intCast(h), 4, &len) orelse return error.EncodeFailed;
    defer stbi_image_free(@ptrCast(p)); // stb 内部统一 malloc/free
    return alloc.dupe(u8, @as([*]const u8, @ptrCast(p))[0..@intCast(len)]);
}

fn buildCatalog(alloc: std.mem.Allocator, io: std.Io, nos: []const u16) !std.AutoHashMap(u16, []const u8) {
    const data = try std.Io.Dir.cwd().readFileAlloc(io, "games/fgo/tables/servantlist.tsv", alloc, .limited(1 << 20));
    var map = std.AutoHashMap(u16, []const u8).init(alloc);
    var lines = std.mem.splitScalar(u8, data, '\n');
    _ = lines.next(); // 表头
    while (lines.next()) |line| {
        const t = std.mem.trimEnd(u8, line, "\r");
        var cols = std.mem.splitScalar(u8, t, '\t');
        const id = cols.next() orelse continue;
        const no_s = cols.next() orelse continue;
        const no = std.fmt.parseInt(u16, no_s, 10) catch continue;
        var want = false;
        for (nos) |n| {
            if (n == no) {
                want = true;
                break;
            }
        }
        if (!want) continue;
        try map.put(no, try alloc.dupe(u8, id));
    }
    return map;
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const args = try init.minimal.args.toSlice(alloc);
    var nos_buf: [64]u16 = undefined;
    var nos: []u16 = nos_buf[0..0];
    if (args.len > 1) {
        for (args[1..]) |a| {
            const n = std.fmt.parseInt(u16, a, 10) catch {
                std.debug.print("bad servant number: {s}\n", .{a});
                return error.InvalidArgument;
            };
            if (nos.len >= nos_buf.len) return error.TooMany;
            nos_buf[nos.len] = n;
            nos = nos_buf[0 .. nos.len + 1];
        }
    } else {
        const defaults = [_]u16{ 478, 479, 480, 481, 482, 483, 484, 485, 486, 487 };
        @memcpy(nos_buf[0..defaults.len], &defaults);
        nos = nos_buf[0..defaults.len];
    }

    var catalog = try buildCatalog(alloc, io, nos);
    defer {
        var it = catalog.valueIterator();
        while (it.next()) |v| alloc.free(v.*);
        catalog.deinit();
    }

    for (nos) |no| {
        const id = catalog.get(no) orelse {
            std.debug.print("skip #{d}: not in servantlist.tsv\n", .{no});
            continue;
        };
        const dir = try std.fmt.allocPrint(alloc, "games/fgo/templates/servant/{d}", .{no});
        const ppath = try std.fmt.allocPrint(alloc, "{s}/portrait.png", .{dir});
        const cpath = try std.fmt.allocPrint(alloc, "{s}/card.png", .{dir});
        const need_p = !fileExists(io, ppath);
        const need_c = !fileExists(io, cpath);
        if (!need_p and !need_c) {
            std.debug.print("skip #{d}: templates already exist\n", .{no});
            continue;
        }
        try std.Io.Dir.cwd().createDirPath(io, dir);
        if (need_p) {
            var faces: [3]Image = undefined;
            for (0..3) |k| {
                const url = try std.fmt.allocPrint(alloc, "https://fgo.kazemai.io/Asset/JP/Faces/f_{s}{d}.png", .{ id, k });
                const bytes = try fetch(alloc, io, url);
                faces[k] = try decode(alloc, bytes);
            }
            const pix = try stack(alloc, &faces, portrait_crop);
            const png = try encodePng(alloc, pix, portrait_crop.w, portrait_crop.h * 3);
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ppath, .data = png });
            std.debug.print("wrote {s}\n", .{ppath});
        }
        if (need_c) {
            var cards: [3]Image = undefined;
            for (1..4) |k| {
                const url = try std.fmt.allocPrint(alloc, "https://fgo.kazemai.io/Asset/JP/Servants/Commands/{s}/card_servant_{d}.png", .{ id, k });
                const bytes = try fetch(alloc, io, url);
                cards[k - 1] = try decode(alloc, bytes);
            }
            const pix = try stack(alloc, &cards, card_crop);
            const png = try encodePng(alloc, pix, card_crop.w, card_crop.h * 3);
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = cpath, .data = png });
            std.debug.print("wrote {s}\n", .{cpath});
        }
    }
}
