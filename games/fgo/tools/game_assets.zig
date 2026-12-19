//! games/fgo/tools/game_assets.zig — Atlas Academy CN 图片资源抓取/处理工具（独立可执行文件）。
//!
//! 设计目标：本项目所有自动化任务需要的图像资源，统一从 Atlas Academy CN 区
//! （游戏内提取的数据）获取，而不是各自从 wiki/账号截图东拼西凑。
//!
//! 数据源：
//!   https://api.atlasacademy.io/export/CN/nice_servant.json
//!   https://api.atlasacademy.io/export/CN/nice_equip.json
//!   extraAssets 里给出各图族直链，图片本体在 https://static.atlasacademy.io/CN/...
//!
//! 用法（工作目录 = 仓库根）：
//!   automation-assets.exe manifest                    # 生成 games/fgo/assets/atlas_cn_manifest.tsv（不提交）
//!   automation-assets.exe servant-face [--limit N] [--force]
//!   automation-assets.exe servant-card [--limit N] [--force]   # 下载即转 JPEG 360px/q85
//!   automation-assets.exe equip-face   [--limit N] [--force]
//!   automation-assets.exe compact-card                          # 把已下载的卡面 PNG 批量转 JPEG
//!   automation-assets.exe patch-missing                         # 用 games/fgo/assets/atlas_fallback.tsv 补缺失资源
//!   automation-assets.exe all          [--limit N] [--force]
//!
//! 只下载、不改动已有资源目录；输出目录为 servant_face_cn / servant_card_cn / equipfaces_cn。
//! 来源与许可证登记见 games/fgo/templates/SOURCES.md，图族说明见 docs/atlas-assets.md。

const std = @import("std");

const manifest_path = "games/fgo/assets/atlas_cn_manifest.tsv";
const fallback_path = "games/fgo/assets/atlas_fallback.tsv";
const base = "https://static.atlasacademy.io/CN/";

const Family = struct {
    key: []const u8,
    cmd: []const u8,
    dir: []const u8,
    kind: []const u8,
};

const families = [_]Family{
    .{ .key = "faces", .cmd = "servant-face", .dir = "games/fgo/templates/servant_face_cn", .kind = "servant" },
    .{ .key = "charaGraph", .cmd = "servant-card", .dir = "games/fgo/templates/servant_card_cn", .kind = "servant" },
    .{ .key = "equipFace", .cmd = "equip-face", .dir = "games/fgo/templates/equipfaces_cn", .kind = "equip" },
    .{ .key = "commands", .cmd = "servant-command", .dir = "games/fgo/templates/servant_command_cn", .kind = "servant" },
};

const Row = struct {
    kind: []const u8,
    id: []const u8,
    no: []const u8,
    name: []const u8,
    family: []const u8,
    slot: []const u8,
    url: []const u8,
    out_name: []const u8,
};

fn fetch(alloc: std.mem.Allocator, io: std.Io, url: []const u8) ![]u8 {
    var client: std.http.Client = .{ .allocator = alloc, .io = io };
    defer client.deinit();
    var aw = std.Io.Writer.Allocating.init(alloc);
    errdefer aw.deinit();
    const res = try client.fetch(.{
        .location = .{ .url = url },
        .response_writer = &aw.writer,
        .extra_headers = &.{.{ .name = "user-agent", .value = "automation/game_assets (personal automation project)" }},
    });
    if (res.status != .ok) return error.HttpFailed;
    return aw.toOwnedSlice();
}

fn fileExists(io: std.Io, path: []const u8) bool {
    _ = std.Io.Dir.cwd().statFile(io, path, .{}) catch return false;
    return true;
}

// 清单里的 out_name 是 .png，卡面落盘是 .jpg；兜底表按落盘名索引。
fn finalName(alloc: std.mem.Allocator, family: []const u8, out_name: []const u8) ![]const u8 {
    if (std.mem.eql(u8, family, "charaGraph") and std.mem.endsWith(u8, out_name, ".png")) {
        return alloc.print("{s}.jpg", .{out_name[0 .. out_name.len - 4]});
    }
    return alloc.dupe(u8, out_name);
}

fn fetchBytes(client: *std.http.Client, alloc: std.mem.Allocator, url: []const u8) ![]u8 {
    var aw = std.Io.Writer.Allocating.init(alloc);
    errdefer aw.deinit();
    const res = try client.fetch(.{
        .location = .{ .url = url },
        .response_writer = &aw.writer,
        .extra_headers = &.{
            .{ .name = "user-agent", .value = "automation/game_assets (personal automation project)" },
            .{ .name = "referer", .value = "https://fgo.wiki/" },
        },
    });
    if (res.status != .ok) return error.HttpFailed;
    return aw.toOwnedSlice();
}

fn loadFallbacks(alloc: std.mem.Allocator, io: std.Io) !std.StringHashMap([]const u8) {
    var map = std.StringHashMap([]const u8).init(alloc);
    const data = std.Io.Dir.cwd().readFileAlloc(io, fallback_path, alloc, .limited(1 << 20)) catch return map;
    var lines = std.mem.splitScalar(u8, data, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (line.len == 0 or line[0] == '#') continue;
        var cols = std.mem.splitScalar(u8, line, '\t');
        _ = cols.next() orelse continue;
        const name = cols.next() orelse continue;
        const url = cols.next() orelse continue;
        try map.put(try alloc.dupe(u8, name), try alloc.dupe(u8, url));
    }
    return map;
}

// JPEG 转码：复用仓库 vendored stb（build.zig 的 dev-assets step 把 C 源直接编进本工具）。
const StbiWriteFunc = *const fn (?*anyopaque, ?*anyopaque, c_int) callconv(.c) void;
extern fn stbi_load_from_memory(buffer: [*]const u8, len: c_int, x: *c_int, y: *c_int, comp: *c_int, req_comp: c_int) ?[*]u8;
extern fn stbi_image_free(ptr: ?*anyopaque) void;
extern fn stbi_write_jpg_to_func(func: StbiWriteFunc, context: ?*anyopaque, w: c_int, h: c_int, comp: c_int, data: ?*const anyopaque, quality: c_int) c_int;
extern fn stbi_write_png_to_mem(pixels: [*]const u8, stride_bytes: usize, x: c_int, y: c_int, comp: c_int, out_len: *c_int) ?[*]u8;

const card_width: u32 = 360;
const card_quality: c_int = 85;

const Image = struct { w: u32, h: u32, pix: []u8 };

const JpegSink = struct {
    allocator: std.mem.Allocator,
    buf: std.ArrayList(u8) = .empty,
    failed: bool = false,
};

fn jpegWriteCallback(context: ?*anyopaque, data: ?*anyopaque, size: c_int) callconv(.c) void {
    const sink: *JpegSink = @ptrCast(@alignCast(context.?));
    const bytes: [*]const u8 = @ptrCast(data.?);
    sink.buf.appendSlice(sink.allocator, bytes[0..@intCast(size)]) catch {
        sink.failed = true;
    };
}

fn decodeImage(alloc: std.mem.Allocator, bytes: []const u8) !Image {
    var w: c_int = 0;
    var h: c_int = 0;
    var channels: c_int = 0;
    const pix = stbi_load_from_memory(bytes.ptr, @intCast(bytes.len), &w, &h, &channels, 4) orelse return error.DecodeFailed;
    defer stbi_image_free(@ptrCast(pix));
    const len: usize = @intCast(@as(i64, w) * @as(i64, h) * 4);
    const copy = try alloc.dupe(u8, @as([*]const u8, @ptrCast(pix))[0..len]);
    return .{ .w = @intCast(w), .h = @intCast(h), .pix = copy };
}

fn resizeWidth(alloc: std.mem.Allocator, img: *const Image, target_width: u32) !Image {
    if (img.w == 0 or img.h == 0) return error.EmptyImage;
    const scale = @as(f64, @floatFromInt(img.w)) / @as(f64, @floatFromInt(target_width));
    const target_height: u32 = @intFromFloat(@round(@as(f64, @floatFromInt(img.h)) / scale));
    const pix = try alloc.alloc(u8, @as(usize, target_width) * target_height * 4);
    for (0..target_height) |y| {
        const source_y: u32 = @min(img.h - 1, @as(u32, @intFromFloat(@as(f64, @floatFromInt(y)) * scale)));
        for (0..target_width) |x| {
            const source_x: u32 = @min(img.w - 1, @as(u32, @intFromFloat(@as(f64, @floatFromInt(x)) * scale)));
            const source_offset = (@as(usize, source_y) * img.w + source_x) * 4;
            const dest_offset = (@as(usize, y) * target_width + x) * 4;
            @memcpy(pix[dest_offset .. dest_offset + 4], img.pix[source_offset .. source_offset + 4]);
        }
    }
    return .{ .w = target_width, .h = target_height, .pix = pix };
}

fn encodeJpeg(alloc: std.mem.Allocator, img: *const Image, quality: c_int) ![]u8 {
    const npix: usize = @as(usize, img.w) * img.h;
    const rgb = try alloc.alloc(u8, npix * 3);
    defer alloc.free(rgb);
    for (0..npix) |i| {
        rgb[i * 3 + 0] = img.pix[i * 4 + 0];
        rgb[i * 3 + 1] = img.pix[i * 4 + 1];
        rgb[i * 3 + 2] = img.pix[i * 4 + 2];
    }
    var sink = JpegSink{ .allocator = alloc };
    defer sink.buf.deinit(alloc);
    const ok = stbi_write_jpg_to_func(
        &jpegWriteCallback,
        @ptrCast(&sink),
        @intCast(img.w),
        @intCast(img.h),
        3,
        rgb.ptr,
        quality,
    );
    if (ok == 0 or sink.failed) return error.JpegFailed;
    return alloc.dupe(u8, sink.buf.items);
}

fn cardJpegPath(alloc: std.mem.Allocator, dir: []const u8, out_name: []const u8) ![]const u8 {
    if (!std.mem.endsWith(u8, out_name, ".png")) return alloc.print("{s}/{s}", .{ dir, out_name });
    return alloc.print("{s}/{s}.jpg", .{ dir, out_name[0 .. out_name.len - 4] });
}

fn pngToCardJpeg(alloc: std.mem.Allocator, io: std.Io, dir: []const u8, out_name: []const u8, bytes: []const u8) !void {
    var img = try decodeImage(alloc, bytes);
    defer alloc.free(img.pix);
    const small = try resizeWidth(alloc, &img, card_width);
    defer alloc.free(small.pix);
    const jpg = try encodeJpeg(alloc, &small, card_quality);
    defer alloc.free(jpg);
    const path = try cardJpegPath(alloc, dir, out_name);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = jpg });
}

fn resizeExact(alloc: std.mem.Allocator, img: *const Image, target_width: u32, target_height: u32) !Image {
    if (img.w == 0 or img.h == 0) return error.EmptyImage;
    const pix = try alloc.alloc(u8, @as(usize, target_width) * target_height * 4);
    const scale_x = @as(f64, @floatFromInt(img.w)) / @as(f64, @floatFromInt(target_width));
    const scale_y = @as(f64, @floatFromInt(img.h)) / @as(f64, @floatFromInt(target_height));
    for (0..target_height) |y| {
        const source_y: u32 = @min(img.h - 1, @as(u32, @intFromFloat(@as(f64, @floatFromInt(y)) * scale_y)));
        for (0..target_width) |x| {
            const source_x: u32 = @min(img.w - 1, @as(u32, @intFromFloat(@as(f64, @floatFromInt(x)) * scale_x)));
            const source = (@as(usize, source_y) * img.w + source_x) * 4;
            const dest = (@as(usize, y) * target_width + x) * 4;
            @memcpy(pix[dest .. dest + 4], img.pix[source .. source + 4]);
        }
    }
    return .{ .w = target_width, .h = target_height, .pix = pix };
}

/// 御主礼装图标：Atlas nice_mystic_code 的 item.male/female 与现有模板同源（150x150 → 102x136）。
fn downloadMysticCodes(alloc: std.mem.Allocator, io: std.Io, force: bool) !void {
    const url = "https://api.atlasacademy.io/export/CN/nice_mystic_code.json";
    const data = try fetch(alloc, io, url);
    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, data, .{});
    defer parsed.deinit();
    if (parsed.value != .array) return error.BadExport;

    const dir = "games/fgo/templates/mystic_codes_cn";
    try std.Io.Dir.cwd().createDirPath(io, dir);
    var ok: usize = 0;
    var skip: usize = 0;
    var fail: usize = 0;
    for (parsed.value.array.items) |v| {
        if (v != .object) continue;
        const assets = v.object.get("extraAssets") orelse continue;
        if (assets != .object) continue;
        const item = assets.object.get("item") orelse continue;
        if (item != .object) continue;
        for ([_][]const u8{ "male", "female" }) |gender| {
            const uv = item.object.get(gender) orelse continue;
            if (uv != .string) continue;
            const name = std.fs.path.basename(uv.string);
            const path = try alloc.print("{s}/{s}", .{ dir, name });
            if (!force and fileExists(io, path)) {
                skip += 1;
                continue;
            }
            const bytes = fetch(alloc, io, uv.string) catch {
                fail += 1;
                continue;
            };
            var img = decodeImage(alloc, bytes) catch {
                fail += 1;
                continue;
            };
            defer alloc.free(img.pix);
            const small = resizeExact(alloc, &img, 102, 136) catch {
                fail += 1;
                continue;
            };
            defer alloc.free(small.pix);
            const png = encodePng(alloc, small.pix, small.w, small.h) catch {
                fail += 1;
                continue;
            };
            std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = png }) catch {
                fail += 1;
                continue;
            };
            ok += 1;
        }
    }
    std.debug.print("[mystic-code] ok={d} skip={d} fail={d} dir={s}\n", .{ ok, skip, fail, dir });
}
const Crop = struct { x: u32, y: u32, w: u32, h: u32 };
const portrait_crop = Crop{ .x = 21, .y = 12, .w = 81, .h = 63 };
const command_crop = Crop{ .x = 77, .y = 62, .w = 98, .h = 47 };

fn encodePng(alloc: std.mem.Allocator, pix: []const u8, w: u32, h: u32) ![]u8 {
    var len: c_int = 0;
    const ptr = stbi_write_png_to_mem(pix.ptr, @as(usize, w) * 4, @intCast(w), @intCast(h), 4, &len) orelse return error.PngFailed;
    defer stbi_image_free(@ptrCast(ptr));
    return alloc.dupe(u8, @as([*]const u8, @ptrCast(ptr))[0..@intCast(len)]);
}

fn loadImageFile(alloc: std.mem.Allocator, io: std.Io, path: []const u8) !Image {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(16 * 1024 * 1024));
    return decodeImage(alloc, bytes);
}

fn cropStack(alloc: std.mem.Allocator, imgs: []const Image, crop: Crop) ![]u8 {
    const out_h = crop.h * imgs.len;
    const out = try alloc.alloc(u8, @as(usize, crop.w) * out_h * 4);
    for (imgs, 0..) |img, idx| {
        if (img.w < crop.x + crop.w or img.h < crop.y + crop.h) return error.ImageTooSmall;
        var y: u32 = 0;
        while (y < crop.h) : (y += 1) {
            const source = (@as(usize, crop.y + y) * img.w + crop.x) * 4;
            const dest = (@as(usize, idx) * crop.h + y) * crop.w * 4;
            @memcpy(out[dest .. dest + crop.w * 4], img.pix[source .. source + crop.w * 4]);
        }
    }
    return out;
}

/// 从 CN Faces / Commands 生成战斗识别切片（FGO-py readSplit 同款几何）。
fn genServantSlices(alloc: std.mem.Allocator, io: std.Io, force: bool) !void {
    const data = try std.Io.Dir.cwd().readFileAlloc(io, "games/fgo/tables/servantlist.tsv", alloc, .limited(1 << 20));
    var lines = std.mem.splitScalar(u8, data, '\n');
    _ = lines.next();
    var ok: usize = 0;
    var skip: usize = 0;
    var fail: usize = 0;
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (line.len == 0) continue;
        var cols = std.mem.splitScalar(u8, line, '\t');
        const id = cols.next() orelse continue;
        const no = cols.next() orelse continue;
        const dir = try alloc.print("games/fgo/templates/servant/{s}", .{no});
        const portrait_path = try alloc.print("{s}/portrait.png", .{dir});
        const card_path = try alloc.print("{s}/card.png", .{dir});
        if (!force and fileExists(io, portrait_path) and fileExists(io, card_path)) {
            skip += 1;
            continue;
        }
        var portrait_imgs: [3]Image = undefined;
        var card_imgs: [3]Image = undefined;
        var ready = true;
        for (0..3) |stage| {
            const face_path = try alloc.print("games/fgo/templates/servant_face_cn/f_{s}{d}.png", .{ id, stage });
            const command_path = try alloc.print("games/fgo/templates/servant_command_cn/f_{s}{d}.png", .{ id, stage });
            portrait_imgs[stage] = loadImageFile(alloc, io, face_path) catch {
                ready = false;
                break;
            };
            card_imgs[stage] = loadImageFile(alloc, io, command_path) catch {
                ready = false;
                break;
            };
        }
        if (!ready) {
            fail += 1;
            continue;
        }
        try std.Io.Dir.cwd().createDirPath(io, dir);
        const portrait_pix = cropStack(alloc, &portrait_imgs, portrait_crop) catch {
            fail += 1;
            continue;
        };
        const portrait_png = encodePng(alloc, portrait_pix, portrait_crop.w, portrait_crop.h * 3) catch {
            fail += 1;
            continue;
        };
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = portrait_path, .data = portrait_png });
        const card_pix = cropStack(alloc, &card_imgs, command_crop) catch {
            fail += 1;
            continue;
        };
        const card_png = encodePng(alloc, card_pix, command_crop.w, command_crop.h * 3) catch {
            fail += 1;
            continue;
        };
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = card_path, .data = card_png });
        ok += 1;
    }
    std.debug.print("[gen-servant-slices] ok={d} skip={d} fail={d}\n", .{ ok, skip, fail });
}
fn compactCard(alloc: std.mem.Allocator, io: std.Io) !void {
    const dir_path = "games/fgo/templates/servant_card_cn";
    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    var ok: usize = 0;
    var skip: usize = 0;
    var fail: usize = 0;
    while (it.next(io) catch null) |entry| {
        if (!std.mem.endsWith(u8, entry.name, ".png")) {
            skip += 1;
            continue;
        }
        const src = try alloc.print("{s}/{s}", .{ dir_path, entry.name });
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, src, alloc, .limited(16 * 1024 * 1024)) catch {
            fail += 1;
            continue;
        };
        pngToCardJpeg(alloc, io, dir_path, entry.name, bytes) catch {
            fail += 1;
            continue;
        };
        std.Io.Dir.cwd().deleteFile(io, src) catch {
            fail += 1;
            continue;
        };
        ok += 1;
    }
    std.debug.print("[compact-card] ok={d} skip={d} fail={d}\n", .{ ok, skip, fail });
}
fn cleanName(alloc: std.mem.Allocator, s: []const u8) ![]const u8 {
    const out = try alloc.dupe(u8, s);
    for (out) |*c| {
        if (c.* == '\t' or c.* == '\r' or c.* == '\n') c.* = ' ';
    }
    return out;
}

fn basename(url: []const u8) []const u8 {
    if (std.mem.lastIndexOfScalar(u8, url, '/')) |i| return url[i + 1 ..];
    return url;
}

fn outNameFor(alloc: std.mem.Allocator, family: []const u8, id: []const u8, slot: []const u8, url: []const u8) ![]const u8 {
    if (std.mem.eql(u8, family, "faces") or std.mem.eql(u8, family, "equipFace")) {
        return alloc.dupe(u8, basename(url));
    }
    // charaGraph 等无 stem 的图族：按 图鉴ID + 阶段序号 命名，便于按 id 查找。
    var stage: []const u8 = slot;
    if (std.mem.startsWith(u8, slot, "asc")) {
        const n = std.fmt.parseInt(u8, slot[3..], 10) catch 1;
        stage = try alloc.print("{d}", .{n -| 1});
    } else if (std.mem.startsWith(u8, slot, "costume:")) {
        stage = "0";
    }
    const costume_id = if (std.mem.startsWith(u8, slot, "costume:")) slot[8..] else id;
    return alloc.print("f_{s}{s}.png", .{ costume_id, stage });
}

fn appendRow(alloc: std.mem.Allocator, rows: *std.ArrayList(Row), r: Row) !void {
    try rows.append(alloc, r);
}

fn collectFamily(alloc: std.mem.Allocator, rows: *std.ArrayList(Row), kind: []const u8, obj: std.json.Value, family: []const u8, id: []const u8, no: []const u8, name: []const u8) !void {
    const assets = obj.object.get("extraAssets") orelse return;
    const group_v = assets.object.get(family) orelse return;
    if (group_v != .object) return;
    const group = group_v.object;

    if (group.get("ascension")) |asc_v| {
        if (asc_v == .object) {
            var it = asc_v.object.iterator();
            while (it.next()) |kv| {
                if (kv.value_ptr.* != .string) continue;
                const slot = try alloc.print("asc{s}", .{kv.key_ptr.*});
                const url = kv.value_ptr.string;
                try appendRow(alloc, rows, .{
                    .kind = kind,
                    .id = id,
                    .no = no,
                    .name = name,
                    .family = family,
                    .slot = slot,
                    .url = url,
                    .out_name = try outNameFor(alloc, family, id, slot, url),
                });
            }
        }
    }
    if (group.get("costume")) |cos_v| {
        if (cos_v == .object) {
            var it = cos_v.object.iterator();
            while (it.next()) |kv| {
                if (kv.value_ptr.* != .string) continue;
                const slot = try alloc.print("costume:{s}", .{kv.key_ptr.*});
                const url = kv.value_ptr.string;
                try appendRow(alloc, rows, .{
                    .kind = kind,
                    .id = id,
                    .no = no,
                    .name = name,
                    .family = family,
                    .slot = slot,
                    .url = url,
                    .out_name = try outNameFor(alloc, family, id, slot, url),
                });
            }
        }
    }
    if (group.get("equip")) |eq_v| {
        if (eq_v == .object) {
            var it = eq_v.object.iterator();
            while (it.next()) |kv| {
                if (kv.value_ptr.* != .string) continue;
                const slot = try alloc.print("equip:{s}", .{kv.key_ptr.*});
                const url = kv.value_ptr.string;
                try appendRow(alloc, rows, .{
                    .kind = kind,
                    .id = id,
                    .no = no,
                    .name = name,
                    .family = family,
                    .slot = slot,
                    .url = url,
                    .out_name = try outNameFor(alloc, family, id, slot, url),
                });
            }
        }
    }
}

fn buildManifest(alloc: std.mem.Allocator, io: std.Io) !void {
    const specs = [_]struct { kind: []const u8, url: []const u8 }{
        .{ .kind = "servant", .url = "https://api.atlasacademy.io/export/CN/nice_servant.json" },
        .{ .kind = "equip", .url = "https://api.atlasacademy.io/export/CN/nice_equip.json" },
    };
    var rows: std.ArrayList(Row) = .empty;
    for (specs) |spec| {
        std.debug.print("fetch {s}\n", .{spec.url});
        const bytes = try fetch(alloc, io, spec.url);
        var parsed = try std.json.parseFromSlice(std.json.Value, alloc, bytes, .{});
        defer parsed.deinit();
        if (parsed.value != .array) return error.BadExport;
        for (parsed.value.array.items) |v| {
            if (v != .object) continue;
            const id_v = v.object.get("id") orelse continue;
            const no_v = v.object.get("collectionNo") orelse continue;
            const name_v = v.object.get("name") orelse continue;
            if (id_v != .integer or no_v != .integer or name_v != .string) continue;
            const id = try alloc.print("{d}", .{id_v.integer});
            const no = try alloc.print("{d}", .{no_v.integer});
            const name = try cleanName(alloc, name_v.string);
            const fams: []const []const u8 = if (std.mem.eql(u8, spec.kind, "servant"))
                &.{ "faces", "charaGraph", "narrowFigure", "commands", "status", "charaFigure" }
            else
                &.{"equipFace"};
            for (fams) |fam| try collectFamily(alloc, &rows, spec.kind, v, fam, id, no, name);
        }
    }

    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(alloc, "kind\tid\tno\tname\tfamily\tslot\turl\tout_name\n");
    for (rows.items) |r| {
        const line = try alloc.print("{s}\t{s}\t{s}\t{s}\t{s}\t{s}\t{s}\t{s}\n", .{
            r.kind, r.id, r.no, r.name, r.family, r.slot, r.url, r.out_name,
        });
        try text.appendSlice(alloc, line);
    }
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = manifest_path, .data = text.items });
    std.debug.print("wrote {s}: {d} rows\n", .{ manifest_path, rows.items.len });
}

fn loadRows(alloc: std.mem.Allocator, io: std.Io) ![]Row {
    const data = try std.Io.Dir.cwd().readFileAlloc(io, manifest_path, alloc, .limited(64 * 1024 * 1024));
    var rows: std.ArrayList(Row) = .empty;
    var lines = std.mem.splitScalar(u8, data, '\n');
    _ = lines.next();
    while (lines.next()) |line_raw| {
        const line = std.mem.trimEnd(u8, line_raw, "\r");
        if (line.len == 0) continue;
        var cols = std.mem.splitScalar(u8, line, '\t');
        const vals = [8][]const u8{
            cols.next() orelse continue, cols.next() orelse continue, cols.next() orelse continue, cols.next() orelse continue,
            cols.next() orelse continue, cols.next() orelse continue, cols.next() orelse continue, cols.next() orelse continue,
        };
        try rows.append(alloc, .{
            .kind = vals[0],
            .id = vals[1],
            .no = vals[2],
            .name = vals[3],
            .family = vals[4],
            .slot = vals[5],
            .url = vals[6],
            .out_name = vals[7],
        });
    }
    return rows.toOwnedSlice(alloc);
}

const Job = struct {
    rows: []const Row,
    fam: Family,
    io: std.Io,
    force: bool,
    fallbacks: *const std.StringHashMap([]const u8),
    next: *std.atomic.Value(usize),
    ok: *std.atomic.Value(usize),
    skip: *std.atomic.Value(usize),
    fail: *std.atomic.Value(usize),
};

fn worker(job: *Job) void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var client: std.http.Client = .{ .allocator = a, .io = job.io };
    defer client.deinit();
    while (true) {
        const i = job.next.fetchAdd(1, .monotonic);
        if (i >= job.rows.len) break;
        const r = job.rows[i];
        const path = if (std.mem.eql(u8, job.fam.key, "charaGraph"))
            cardJpegPath(a, job.fam.dir, r.out_name) catch {
                _ = job.fail.fetchAdd(1, .monotonic);
                continue;
            }
        else
            a.print("{s}/{s}", .{ job.fam.dir, r.out_name }) catch {
                _ = job.fail.fetchAdd(1, .monotonic);
                continue;
            };
        if (!job.force and fileExists(job.io, path)) {
            _ = job.skip.fetchAdd(1, .monotonic);
            continue;
        }
        // CN 源失败时按落盘名查兜底表（Mooncell / Atlas JP），保证缺失资源能补齐。
        const final_name = std.fs.path.basename(path);
        const bytes = fetchBytes(&client, a, r.url) catch blk: {
            if (job.fallbacks.get(final_name)) |fallback_url| {
                break :blk fetchBytes(&client, a, fallback_url) catch {
                    _ = job.fail.fetchAdd(1, .monotonic);
                    continue;
                };
            }
            _ = job.fail.fetchAdd(1, .monotonic);
            continue;
        };
        if (std.mem.eql(u8, job.fam.key, "charaGraph")) {
            pngToCardJpeg(a, job.io, job.fam.dir, r.out_name, bytes) catch {
                _ = job.fail.fetchAdd(1, .monotonic);
                continue;
            };
        } else {
            std.Io.Dir.cwd().writeFile(job.io, .{ .sub_path = path, .data = bytes }) catch {
                _ = job.fail.fetchAdd(1, .monotonic);
                continue;
            };
        }
        _ = job.ok.fetchAdd(1, .monotonic);
    }
}

fn downloadFamily(alloc: std.mem.Allocator, io: std.Io, fam: Family, rows: []const Row, limit: usize, force: bool, fallbacks: *const std.StringHashMap([]const u8), fallback_only: bool) !void {
    try std.Io.Dir.cwd().createDirPath(io, fam.dir);
    var picked: std.ArrayList(Row) = .empty;
    var seen = std.StringHashMap(void).init(alloc);
    for (rows) |r| {
        if (!std.mem.eql(u8, r.kind, fam.kind) or !std.mem.eql(u8, r.family, fam.key)) continue;
        if (fallback_only and !fallbacks.contains(try finalName(alloc, fam.key, r.out_name))) continue;
        if (limit > 0 and !seen.contains(r.id)) {
            if (seen.count() >= limit) continue;
            try seen.put(r.id, {});
        }
        try picked.append(alloc, r);
    }

    var next = std.atomic.Value(usize).init(0);
    var ok = std.atomic.Value(usize).init(0);
    var skip = std.atomic.Value(usize).init(0);
    var fail = std.atomic.Value(usize).init(0);
    var job = Job{
        .rows = picked.items,
        .fam = fam,
        .io = io,
        .force = force,
        .fallbacks = fallbacks,
        .next = &next,
        .ok = &ok,
        .skip = &skip,
        .fail = &fail,
    };
    const thread_count: usize = 12;
    var threads: [thread_count]std.Thread = undefined;
    for (0..thread_count) |i| threads[i] = try std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, worker, .{&job});
    for (&threads) |t| t.join();
    std.debug.print("[{s}] ok={d} skip={d} fail={d} dir={s}\n", .{
        fam.cmd, ok.load(.monotonic), skip.load(.monotonic), fail.load(.monotonic), fam.dir,
    });
}

fn parseArgs(args: []const []const u8, limit: *usize, force: *bool, out: *?[]const u8) ?[]const u8 {
    var cmd: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (std.mem.eql(u8, a, "--force")) {
            force.* = true;
        } else if (std.mem.startsWith(u8, a, "--limit")) {
            if (std.mem.indexOfScalar(u8, a, '=')) |p| {
                limit.* = std.fmt.parseInt(usize, a[p + 1 ..], 10) catch 0;
            } else if (i + 1 < args.len) {
                i += 1;
                limit.* = std.fmt.parseInt(usize, args[i], 10) catch 0;
            }
        } else if (std.mem.startsWith(u8, a, "--out")) {
            if (std.mem.indexOfScalar(u8, a, '=')) |p| {
                out.* = a[p + 1 ..];
            } else if (i + 1 < args.len) {
                i += 1;
                out.* = args[i];
            }
        } else if (cmd == null) {
            cmd = a;
        }
    }
    return cmd;
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const args = try init.minimal.args.toSlice(alloc);
    var limit: usize = 0;
    var force = false;
    var out: ?[]const u8 = null;
    const cmd = parseArgs(args, &limit, &force, &out) orelse {
        std.debug.print("usage: automation-assets <manifest|servant-face|servant-card|servant-command|equip-face|mystic-code|compact-card|gen-servant-slices|patch-missing|all> [--limit N] [--force] [--out DIR]\n", .{});
        return;
    };

    if (std.mem.eql(u8, cmd, "manifest")) {
        try buildManifest(alloc, io);
        return;
    }
    if (std.mem.eql(u8, cmd, "compact-card")) {
        try compactCard(alloc, io);
        return;
    }
    if (std.mem.eql(u8, cmd, "mystic-code")) {
        try downloadMysticCodes(alloc, io, force);
        return;
    }
    if (std.mem.eql(u8, cmd, "gen-servant-slices")) {
        try genServantSlices(alloc, io, force);
        return;
    }
    const rows = try loadRows(alloc, io);
    var fallbacks = try loadFallbacks(alloc, io);
    if (std.mem.eql(u8, cmd, "all")) {
        for (families) |fam| try downloadFamily(alloc, io, fam, rows, limit, force, &fallbacks, false);
        return;
    }
    if (std.mem.eql(u8, cmd, "patch-missing")) {
        for (families) |fam| try downloadFamily(alloc, io, fam, rows, 0, force, &fallbacks, true);
        return;
    }
    for (families) |fam| {
        if (std.mem.eql(u8, cmd, fam.cmd)) {
            var target = fam;
            if (out) |o| target.dir = o;
            try downloadFamily(alloc, io, target, rows, limit, force, &fallbacks, false);
            return;
        }
    }
    std.debug.print("unknown command: {s}\n", .{cmd});
}
