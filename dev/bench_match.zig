//! 模板匹配基准（实验用，非产品代码）：纯 Zig 实现 vs OpenCV。
//!
//! 数据：C:\Users\skyland\AppData\Local\Temp\opencode\cvbench\data\
//!   hay.raw      1280x720 RGBA（login/update.png 拉伸而来）
//!   <name>.raw   各模板 RGBA 裸像素（ffmpeg 从 PNG 转）
//! 模板按固定坐标贴入 haystack 后做全屏 / ROI 两组搜索，
//! 输出 CSV 行：CASE|模板|场景|实现|score|x|y|median_ms|min_ms|reps
//! EFFECT|模板|变体|实现|score|x|y
//! TINFO|模板|w|h|mask像素|总像素
//!
//! 运行（pwsh 需用数组 splat 传参，避免 = 被吞）：
//!   $zargs=@('build-exe','-O','ReleaseFast','--dep','vision','-Mroot=dev/bench_match.zig','-Mvision=src/vision.zig','-femit-bin=<out.exe>'); zig @zargs

const std = @import("std");
const vision = @import("vision");

const data_dir = "C:/Users/skyland/AppData/Local/Temp/opencode/cvbench/data";
const hay_w: u32 = 1280;
const hay_h: u32 = 720;

const Spec = struct {
    name: []const u8,
    w: u32,
    h: u32,
    plant_x: i32, // -1 表示不植入（测不存在模板）
    plant_y: i32,
};

const specs = [_]Spec{
    .{ .name = "charge1", .w = 19, .h = 14, .plant_x = 60, .plant_y = 60 },
    .{ .name = "close", .w = 18, .h = 50, .plant_x = 640, .plant_y = 300 },
    .{ .name = "attack", .w = 51, .h = 43, .plant_x = 900, .plant_y = 600 },
    .{ .name = "battlebegin", .w = 196, .h = 74, .plant_x = 80, .plant_y = 400 },
    .{ .name = "addfriend", .w = 334, .h = 78, .plant_x = 700, .plant_y = 80 },
    .{ .name = "face158", .w = 158, .h = 158, .plant_x = 400, .plant_y = 260 },
    .{ .name = "apempty", .w = 232, .h = 66, .plant_x = -1, .plant_y = -1 },
};

fn loadRaw(io: std.Io, alloc: std.mem.Allocator, name: []const u8, expect: usize) ![]u8 {
    const path = try std.fmt.allocPrint(alloc, "{s}/{s}.raw", .{ data_dir, name });
    const data = try std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(expect + 1));
    if (data.len != expect) {
        std.debug.print("WARN {s} size {d} != expected {d}\n", .{ name, data.len, expect });
    }
    return data;
}

fn buildTemplate(alloc: std.mem.Allocator, name: []const u8, rgba: []const u8, w: u32, h: u32) !vision.Template {
    const n = @as(usize, w) * h;
    const rgb = try alloc.alloc(u8, n * 3);
    const mask = try alloc.alloc(u8, n);
    var i: usize = 0;
    while (i < n) : (i += 1) {
        rgb[i * 3] = rgba[i * 4];
        rgb[i * 3 + 1] = rgba[i * 4 + 1];
        rgb[i * 3 + 2] = rgba[i * 4 + 2];
        mask[i] = if (rgba[i * 4 + 3] > 127) 255 else 0;
    }
    var t = vision.Template{ .name = name, .width = w, .height = h, .rgb = rgb, .mask = mask };
    t.sum_sq = vision.Template.computeSumSq(&t);
    return t;
}

fn plant(hay: *vision.RgbaImage, rgba: []const u8, w: u32, h: u32, px: i32, py: i32) void {
    var y: u32 = 0;
    while (y < h) : (y += 1) {
        var x: u32 = 0;
        while (x < w) : (x += 1) {
            const si = (@as(usize, y) * w + x) * 4;
            const di = (@as(usize, @intCast(py + @as(i32, @intCast(y)))) * hay.width + @as(usize, @intCast(px + @as(i32, @intCast(x))))) * 4;
            hay.pix[di] = rgba[si];
            hay.pix[di + 1] = rgba[si + 1];
            hay.pix[di + 2] = rgba[si + 2];
            hay.pix[di + 3] = 255;
        }
    }
}

fn shiftedTemplate(alloc: std.mem.Allocator, src: *const vision.Template, delta: i32) !vision.Template {
    const rgb = try alloc.alloc(u8, src.rgb.len);
    for (src.rgb, 0..) |v, i| {
        rgb[i] = @intCast(@min(@as(i32, v) + delta, 255));
    }
    const mask = try alloc.dupe(u8, src.mask);
    return .{ .name = src.name, .width = src.width, .height = src.height, .rgb = rgb, .mask = mask, .sum_sq = 0 };
}

fn sortU64(a: []u64) void {
    var i: usize = 1;
    while (i < a.len) : (i += 1) {
        var j = i;
        while (j > 0 and a[j] < a[j - 1]) : (j -= 1) {
            std.mem.swap(u64, &a[j], &a[j - 1]);
        }
    }
}

fn nowNs(io: std.Io) u64 {
    return @intCast(std.Io.Timestamp.now(io, .awake).toNanoseconds());
}

fn benchCase(io: std.Io, hay: *const vision.RgbaImage, tmpl: *const vision.Template, region: vision.Rect, target_ns: u64) struct { r: vision.MatchResult, median_ns: u64, min_ns: u64, reps: usize } {
    const warm = vision.matchTemplate(hay, tmpl, region);
    const t_start = nowNs(io);
    _ = vision.matchTemplate(hay, tmpl, region);
    const est = nowNs(io) - t_start;
    const reps: usize = @intCast(@max(@as(u64, 3), @min(@as(u64, 60), target_ns / @max(est, 1))));
    var times: [60]u64 = undefined;
    var i: usize = 0;
    var last = warm;
    while (i < reps) : (i += 1) {
        const t0 = nowNs(io);
        last = vision.matchTemplate(hay, tmpl, region);
        times[i] = nowNs(io) - t0;
    }
    sortU64(times[0..reps]);
    return .{ .r = last, .median_ns = times[reps / 2], .min_ns = times[0], .reps = reps };
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const hay_raw = try loadRaw(io, alloc, "hay", @as(usize, hay_w) * hay_h * 4);
    var hay = vision.RgbaImage{ .width = hay_w, .height = hay_h, .pix = hay_raw };

    var templates: [specs.len]vision.Template = undefined;
    for (specs, 0..) |spec, idx| {
        const raw = try loadRaw(io, alloc, spec.name, @as(usize, spec.w) * spec.h * 4);
        templates[idx] = try buildTemplate(alloc, spec.name, raw, spec.w, spec.h);
        var mask_n: usize = 0;
        for (templates[idx].mask) |m| {
            if (m != 0) mask_n += 1;
        }
        std.debug.print("TINFO|{s}|{d}|{d}|{d}|{d}\n", .{ spec.name, spec.w, spec.h, mask_n, spec.w * spec.h });
        if (spec.plant_x >= 0) plant(&hay, raw, spec.w, spec.h, spec.plant_x, spec.plant_y);
    }

    for (specs, 0..) |spec, idx| {
        const tmpl = &templates[idx];
        // 全屏
        const full = benchCase(io, &hay, tmpl, vision.default_rect, 1_500_000_000);
        std.debug.print("CASE|{s}|full|zigpure|{d:.6}|{d}|{d}|{d:.3}|{d:.3}|{d}\n", .{ spec.name, full.r.score, full.r.x, full.r.y, @as(f64, @floatFromInt(full.median_ns)) / 1e6, @as(f64, @floatFromInt(full.min_ns)) / 1e6, full.reps });
        // ROI（植入位置周边）
        if (spec.plant_x >= 0) {
            const region = vision.Rect{
                .x = @max(spec.plant_x - 40, 0),
                .y = @max(spec.plant_y - 30, 0),
                .w = @as(i32, @intCast(spec.w)) + 80,
                .h = @as(i32, @intCast(spec.h)) + 60,
            };
            const roi = benchCase(io, &hay, tmpl, region, 1_000_000_000);
            std.debug.print("CASE|{s}|roi|zigpure|{d:.6}|{d}|{d}|{d:.3}|{d:.3}|{d}\n", .{ spec.name, roi.r.score, roi.r.x, roi.r.y, @as(f64, @floatFromInt(roi.median_ns)) / 1e6, @as(f64, @floatFromInt(roi.min_ns)) / 1e6, roi.reps });
        }
    }

    // BRUTE: 不存在模板的全算对照（验证剪枝不误剪真实最优点）
    for (specs, 0..) |spec, idx| {
        if (!std.mem.eql(u8, spec.name, "apempty")) continue;
        const r = vision.matchTemplateBruteForce(&hay, &templates[idx], vision.default_rect);
        std.debug.print("BRUTE|{s}|full|zigbrute|{d:.6}|{d}|{d}\n", .{ spec.name, r.score, r.x, r.y });
    }

    // EFFECT: 亮度偏移 +24 后的模板全屏搜索（同公式，仅测分数一致性）
    const effect_names = [_][]const u8{ "attack", "face158" };
    for (effect_names) |nm| {
        for (specs, 0..) |spec, idx| {
            if (!std.mem.eql(u8, spec.name, nm)) continue;
            var shifted = try shiftedTemplate(alloc, &templates[idx], 24);
            shifted.sum_sq = vision.Template.computeSumSq(&shifted);
            const r = vision.matchTemplate(&hay, &shifted, vision.default_rect);
            std.debug.print("EFFECT|{s}|bright+24|zigpure|{d:.6}|{d}|{d}\n", .{ spec.name, r.score, r.x, r.y });
        }
    }
}
