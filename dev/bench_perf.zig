//! 离线性能基准工具（不依赖真机/模拟器，方便优化前后对比）
//!
//! 用合成帧假设备驱动真实管线（与生产同一套模块）：
//!   Context.refresh（抓帧/哈希/运动量）-> OpenCV shim 匹配（小 ROI/全帧/批量）
//!   -> Detect 轮询谓词链 -> ORT OCR（单条/批处理）-> JPEG 预览编码 -> 模板加载。
//! 帧在每拍间做微小亮度扰动（模拟动画帧：哈希/指纹必变、备忘录必 miss），
//! 模板 patch 预植入已知位置（attack/menu/arts），基准数字与真机同量纲。
//!
//! 构建与运行（仓库根目录执行）：
//!   zig build -Doptimize=ReleaseFast perf-bench -- [--templates <dir>] [--ocr <dir>] [--frame <1280x720 RGBA raw>] [--reps <n>]
//! 或先构建后直跑：
//!   zig build -Doptimize=ReleaseFast perf-bench
//!   zig-out/bin/fgo-perf-bench.exe [--templates ...] [--ocr ...] [--frame ...] [--reps ...]
//!
//! 输出：每项一行 BENCH <name> median_ms=.. mean_ms=.. min_ms=.. reps=.. [extra]，
//! OCR 项另有 TEXT 行（识别文本，供优化前后一致性核对）。对比时只看 median_ms。
//! 可选 --frame 传入真实截图 raw（如 dev/bench_match 的 hay.raw）时 OCR 文本为真实内容；
//! 不传时用程序化合成帧（OCR 计时仍具代表性：rec 耗时主要取决于 ROI 宽度）。
//!
//! 注：与 dev/bench_match.zig（纯 Zig 匹配微基准）、dev/bench_ocr.zig（ORT 原始吞吐）
//! 互补：本工具测的是生产组合路径（refresh+cvtColor+匹配、串行 vs 批 OCR 等）。

const std = @import("std");
const root = @import("fgo_next");

const vision = root.vision;
const device = root.device;
const templates_mod = root.templates;
const context = root.core_context;
const detect_mod = root.core_detect;
const ort_mod = root.ort;
const ocr_mod = root.ocr;
const jpeg_mod = root.jpeg;

const W: u32 = 1280;
const H: u32 = 720;
const n_frames: usize = 32;

/// 合成帧设备：预生成 n_frames 个微扰帧循环供应（screenshot_into 直接 memcpy）。
const FakeDevice = struct {
    frames: [n_frames][]u8,
    idx: usize = 0,
    static_mode: bool = false,

    fn asDevice(self: *FakeDevice) device.Device {
        return .{ .ptr = self, .vtable = &vtable };
    }
    const vtable = device.VTable{
        .screenshot = shotFn,
        .screenshot_into = shotIntoFn,
        .tap = noopTap,
        .swipe = noop,
        .key = noopKey,
        .text = noopText,
        .launch_app = noopLaunch,
        .stop_app = noopLaunch,
    };
    fn pick(self: *FakeDevice) []u8 {
        if (self.static_mode) return self.frames[0];
        defer self.idx += 1;
        return self.frames[self.idx % n_frames];
    }
    fn shotFn(ptr: *anyopaque, alloc: std.mem.Allocator) device.CallError!vision.RgbaImage {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        const src = self.pick();
        const pix = try alloc.alloc(u8, src.len);
        @memcpy(pix, src);
        return .{ .width = W, .height = H, .pix = pix };
    }
    fn shotIntoFn(ptr: *anyopaque, alloc: std.mem.Allocator, dst: *vision.RgbaImage) device.CallError!void {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        const src = self.pick();
        if (dst.width != W or dst.height != H or dst.pix.len != src.len) {
            const fresh = try alloc.alloc(u8, src.len);
            if (dst.pix.len > 0) alloc.free(dst.pix);
            dst.pix = fresh;
            dst.width = W;
            dst.height = H;
        }
        @memcpy(dst.pix[0..src.len], src);
    }
    fn noopTap(_: *anyopaque, _: f64, _: f64) device.CallError!void {}
    fn noop(_: *anyopaque, _: f64, _: f64, _: f64, _: f64, _: i32) device.CallError!void {}
    fn noopKey(_: *anyopaque, _: i32) device.CallError!void {}
    fn noopText(_: *anyopaque, _: []const u8) device.CallError!void {}
    fn noopLaunch(_: *anyopaque, _: []const u8) device.CallError!void {}
};

const Stats = struct {
    vals: [512]u64 = @splat(0),
    n: usize = 0,
    sum: u64 = 0,
    fn add(self: *Stats, ns: u64) void {
        if (self.n < self.vals.len) {
            self.vals[self.n] = ns;
            self.n += 1;
        }
        self.sum += ns;
    }
    fn report(self: *Stats, name: []const u8, extra: []const u8) void {
        if (self.n == 0) return;
        const s = self.vals[0..self.n];
        var i: usize = 1;
        while (i < s.len) : (i += 1) {
            var j: usize = i;
            while (j > 0 and s[j] < s[j - 1]) : (j -= 1) std.mem.swap(u64, &s[j], &s[j - 1]);
        }
        const median: f64 = @as(f64, @floatFromInt(s[s.len / 2])) / 1e6;
        const mean: f64 = @as(f64, @floatFromInt(self.sum)) / @as(f64, @floatFromInt(s.len)) / 1e6;
        const min: f64 = @as(f64, @floatFromInt(s[0])) / 1e6;
        if (extra.len > 0) {
            std.debug.print("BENCH {s} median_ms={d:.3} mean_ms={d:.3} min_ms={d:.3} reps={d} {s}\n", .{ name, median, mean, min, s.len, extra });
        } else {
            std.debug.print("BENCH {s} median_ms={d:.3} mean_ms={d:.3} min_ms={d:.3} reps={d}\n", .{ name, median, mean, min, s.len });
        }
    }
};

fn nowNs(io: std.Io) u64 {
    return @intCast(@max(0, std.Io.Timestamp.now(io, .awake).toNanoseconds()));
}

const BenchFileTime = extern struct { low: u32, high: u32 };
extern "kernel32" fn GetProcessTimes(process: std.os.windows.HANDLE, creation: *BenchFileTime, exit: *BenchFileTime, kernel: *BenchFileTime, user: *BenchFileTime) c_int;
extern "kernel32" fn GetCurrentProcess() std.os.windows.HANDLE;

/// 当前进程 CPU 时间（user+kernel，毫秒）。用于对比串行/批 OCR 的总 CPU 消耗。
fn cpuTimeMs() f64 {
    var create: BenchFileTime = .{ .low = 0, .high = 0 };
    var exit: BenchFileTime = .{ .low = 0, .high = 0 };
    var kernel: BenchFileTime = .{ .low = 0, .high = 0 };
    var user: BenchFileTime = .{ .low = 0, .high = 0 };
    if (GetProcessTimes(GetCurrentProcess(), &create, &exit, &kernel, &user) == 0) return 0;
    const k: u64 = (@as(u64, kernel.high) << 32) | kernel.low;
    const u: u64 = (@as(u64, user.high) << 32) | user.low;
    return @as(f64, @floatFromInt(k + u)) / 10000.0;
}

fn genBaseFrame(io: std.Io, alloc: std.mem.Allocator, raw_path: ?[]const u8) ![]u8 {
    if (raw_path) |p| {
        const data = std.Io.Dir.cwd().readFileAlloc(io, p, alloc, .limited(W * H * 4 + 1)) catch null;
        if (data) |d| {
            if (d.len == W * H * 4) return d;
            alloc.free(d);
        }
        std.debug.print("[warn] --frame {s} 不可用（需 1280x720 RGBA raw），改用合成帧\n", .{p});
    }
    const pix = try alloc.alloc(u8, W * H * 4);
    var y: u32 = 0;
    while (y < H) : (y += 1) {
        var x: u32 = 0;
        while (x < W) : (x += 1) {
            const i = (@as(usize, y) * W + x) * 4;
            pix[i] = @intCast((x * 37 + y * 91) % 251);
            pix[i + 1] = @intCast((x % 256) ^ (y % 128));
            pix[i + 2] = @intCast((x + y) % 239);
            pix[i + 3] = 255;
        }
    }
    return pix;
}

/// 把模板原图（alpha>127 的像素）贴进 base，要求模板须存在（不存在仅告警跳过）。
fn plant(io: std.Io, store: *templates_mod.TemplateStore, alloc: std.mem.Allocator, base: []u8, name: []const u8, px: i32, py: i32) void {
    _ = io;
    var img = store.loadImage(name) catch {
        std.debug.print("[warn] 植入模板 {s} 失败（基准仍可跑，匹配为 miss 路径）\n", .{name});
        return;
    };
    defer img.deinit(alloc);
    var ty: u32 = 0;
    while (ty < img.height) : (ty += 1) {
        const dy: i32 = py + @as(i32, @intCast(ty));
        if (dy < 0 or dy >= H) continue;
        var tx: u32 = 0;
        while (tx < img.width) : (tx += 1) {
            const dx: i32 = px + @as(i32, @intCast(tx));
            if (dx < 0 or dx >= W) continue;
            const si = (@as(usize, ty) * img.width + tx) * 4;
            if (img.pix[si + 3] <= 127) continue;
            const di = (@as(usize, @intCast(dy)) * W + @as(usize, @intCast(dx))) * 4;
            base[di] = img.pix[si];
            base[di + 1] = img.pix[si + 1];
            base[di + 2] = img.pix[si + 2];
            base[di + 3] = img.pix[si + 3];
        }
    }
}

const Args = struct {
    templates: []const u8 = "assets/templates",
    fallback: []const u8 = "",
    ocr: []const u8 = "../fgo-go/assets/ocr",
    frame: ?[]const u8 = null,
    reps: usize = 0,
};

fn parseArgs(args: []const []const u8) Args {
    var a = Args{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const k = args[i];
        const val: []const u8 = if (i + 1 < args.len) args[i + 1] else "";
        if (std.mem.eql(u8, k, "--templates") and val.len > 0) {
            a.templates = val;
            i += 1;
        } else if (std.mem.eql(u8, k, "--fallback") and val.len > 0) {
            a.fallback = val;
            i += 1;
        } else if (std.mem.eql(u8, k, "--ocr") and val.len > 0) {
            a.ocr = val;
            i += 1;
        } else if (std.mem.eql(u8, k, "--frame") and val.len > 0) {
            a.frame = val;
            i += 1;
        } else if (std.mem.eql(u8, k, "--reps") and val.len > 0) {
            a.reps = std.fmt.parseInt(usize, val, 10) catch 0;
            i += 1;
        }
    }
    return a;
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const alloc = std.heap.smp_allocator;
    const argv = init.minimal.args.toSlice(init.arena.allocator()) catch &.{};
    const opt = parseArgs(argv);
    const reps_of = struct {
        fn f(o: Args, def: usize) usize {
            return if (o.reps > 0) o.reps else def;
        }
    }.f;

    std.debug.print("perf-bench: zig {s} optimization=ReleaseFast(建议) templates={s} ocr={s}\n", .{ "0.17.1", opt.templates, opt.ocr });

    // ---- 模板商店 ----
    var store = templates_mod.TemplateStore.init(alloc, io, opt.templates);
    defer store.deinit();
    store.region = "cn";
    if (opt.fallback.len > 0) store.setFallback(opt.fallback);

    // ---- 合成帧集（基帧 + 32 个微扰变体） ----
    const base = try genBaseFrame(io, alloc, opt.frame);
    defer alloc.free(base);
    plant(io, &store, alloc, base, "attack", 1157, 637);
    plant(io, &store, alloc, base, "menu", 1106, 615);
    plant(io, &store, alloc, base, "arts", 85, 542);
    var fake = FakeDevice{ .frames = undefined };
    for (&fake.frames, 0..) |*fr, v| {
        const m = try alloc.alloc(u8, base.len);
        @memcpy(m, base);
        if (v > 0) {
            const delta: u8 = @intCast(v % 7 + 1);
            var i: usize = 0;
            while (i < m.len) : (i += 4) m[i] +%= delta;
        }
        fr.* = m;
    }
    defer for (&fake.frames) |*fr| alloc.free(fr.*);

    // ---- OCR（可选，失败只告警跳过 OCR 项） ----
    var ort_impl: ?*ort_mod.OrtOcr = null;
    var ocr_iface: ?ocr_mod.Ocr = null;
    if (ort_mod.OrtOcr.init(alloc, io, opt.ocr) catch null) |o| {
        ort_impl = o;
        ocr_iface = o.asOcr();
    } else {
        std.debug.print("[warn] OCR 初始化失败（{s}），跳过 OCR 基准\n", .{opt.ocr});
    }
    defer if (ort_impl) |o| o.deinit();

    // ---- Context ----
    var token = context.CancelToken{};
    var perf_counters = context.PerfCounters{};
    var ctx = context.Context.init(.{
        .allocator = alloc,
        .io = io,
        .device = fake.asDevice(),
        .templates = &store,
        .ocr = ocr_iface,
        .token = &token,
        .perf = &perf_counters,
    });
    defer ctx.deinit();
    var detect = detect_mod.Detect.init(&ctx);
    defer detect.deinit();

    const img0 = try alloc.dupe(u8, base);
    defer alloc.free(img0);
    const still = vision.RgbaImage{ .width = W, .height = H, .pix = @constCast(img0) };

    const attack_roi = vision.Rect{ .x = 1155, .y = 635, .w = 55, .h = 47 };
    const attack_tmpl: ?*const vision.Template = store.load("attack") catch null;
    const menu_tmpl: ?*const vision.Template = store.load("menu") catch null;
    if (attack_tmpl == null or menu_tmpl == null) {
        std.debug.print("[warn] attack/menu 模板不可用，匹配项为 miss 口径（计时仍有效）\n", .{});
    }

    // 1) refresh（动画帧：每拍新帧）
    {
        var st = Stats{};
        _ = ctx.refresh() catch unreachable;
        var r: usize = 0;
        while (r < reps_of(opt, 30)) : (r += 1) {
            const t0 = nowNs(io);
            _ = ctx.refresh() catch unreachable;
            st.add(nowNs(io) - t0);
        }
        st.report("refresh_anim", "");
    }
    // 2) refresh（静止帧：帧跳过路径）
    {
        fake.static_mode = true;
        defer fake.static_mode = false;
        var st = Stats{};
        _ = ctx.refresh() catch unreachable;
        var r: usize = 0;
        while (r < reps_of(opt, 30)) : (r += 1) {
            const t0 = nowNs(io);
            _ = ctx.refresh() catch unreachable;
            st.add(nowNs(io) - t0);
        }
        st.report("refresh_static", "");
    }
    // 3) 小 ROI 匹配（每拍含 refresh + 整帧转 RGB + matchTemplate）
    if (attack_tmpl) |tmpl| {
        var st = Stats{};
        var last_score: f64 = 2;
        var r: usize = 0;
        while (r < reps_of(opt, 30)) : (r += 1) {
            const t0 = nowNs(io);
            _ = ctx.refresh() catch unreachable;
            last_score = ctx.matchInfoTemplate(tmpl, attack_roi, 0.05).score;
            st.add(nowNs(io) - t0);
        }
        var buf: [64]u8 = undefined;
        const extra = std.fmt.bufPrint(&buf, "score={d:.4}", .{last_score}) catch "";
        st.report("match_small_roi_with_refresh", extra);
    }
    // 4) 全帧匹配（每拍含 refresh + 转 RGB + 全帧 matchTemplate）
    if (menu_tmpl) |tmpl| {
        var st = Stats{};
        var last_score: f64 = 2;
        var r: usize = 0;
        while (r < reps_of(opt, 10)) : (r += 1) {
            const t0 = nowNs(io);
            _ = ctx.refresh() catch unreachable;
            last_score = ctx.matchInfoTemplate(tmpl, vision.default_rect, 0.05).score;
            st.add(nowNs(io) - t0);
        }
        var buf: [64]u8 = undefined;
        const extra = std.fmt.bufPrint(&buf, "score={d:.4}", .{last_score}) catch "";
        st.report("match_full_with_refresh", extra);
    }
    // 5) 批量匹配 matchAny 口径（bestMatchIndex，含 refresh）
    {
        const names = [_][]const u8{ "attack", "close", "cross", "menu", "menu_cn", "battlebegin", "addfriend", "defeated" };
        var st = Stats{};
        var hits: usize = 0;
        var r: usize = 0;
        while (r < reps_of(opt, 15)) : (r += 1) {
            const t0 = nowNs(io);
            _ = ctx.refresh() catch unreachable;
            if (ctx.bestMatchIndex(&names, attack_roi, 0.05) != null) hits += 1;
            st.add(nowNs(io) - t0);
        }
        var buf: [64]u8 = undefined;
        const extra = std.fmt.bufPrint(&buf, "hits={d}", .{hits}) catch "";
        st.report("match_any_batch_with_refresh", extra);
    }
    // 6) 纯 Zig 匹配参考（不走 refresh/转 RGB，直接对合成帧）
    if (attack_tmpl) |tmpl| {
        var st = Stats{};
        var last = vision.matchTemplate(&still, tmpl, attack_roi);
        var r: usize = 0;
        while (r < reps_of(opt, 30)) : (r += 1) {
            const t0 = nowNs(io);
            last = vision.matchTemplate(&still, tmpl, attack_roi);
            st.add(nowNs(io) - t0);
        }
        var buf: [64]u8 = undefined;
        const extra = std.fmt.bufPrint(&buf, "score={d:.4}", .{last.score}) catch "";
        st.report("purezig_match_small_roi", extra);
    }
    if (menu_tmpl) |tmpl| {
        var st = Stats{};
        var last = vision.matchTemplate(&still, tmpl, vision.default_rect);
        var r: usize = 0;
        while (r < reps_of(opt, 2)) : (r += 1) {
            const t0 = nowNs(io);
            last = vision.matchTemplate(&still, tmpl, vision.default_rect);
            st.add(nowNs(io) - t0);
        }
        var buf: [64]u8 = undefined;
        const extra = std.fmt.bufPrint(&buf, "score={d:.4}", .{last.score}) catch "";
        st.report("purezig_match_full", extra);
    }
    // 7) 战斗轮询谓词链（每拍 refresh + 4 个谓词，动画帧口径）
    {
        var st = Stats{};
        var acc: usize = 0;
        var r: usize = 0;
        while (r < reps_of(opt, 20)) : (r += 1) {
            const t0 = nowNs(io);
            _ = ctx.refresh() catch unreachable;
            if (detect.isTurnBegin()) acc += 1;
            if (detect.isBattleFinished()) acc += 1;
            if (detect.isBattleDefeated()) acc += 1;
            if (detect.areCommandCardsVisible()) acc += 1;
            st.add(nowNs(io) - t0);
        }
        var buf: [64]u8 = undefined;
        const extra = std.fmt.bufPrint(&buf, "hits={d}", .{acc}) catch "";
        st.report("battle_poll_chain_with_refresh", extra);
    }
    // 8) OCR 单条（直调 OrtOcr，绕开 Context 备忘录，测原始管线）
    if (ocr_iface) |ocr| {
        const rois = [_]struct { name: []const u8, rect: vision.Rect, reps: usize }{
            .{ .name = "ocr_title_250x60", .rect = .{ .x = 520, .y = 30, .w = 250, .h = 60 }, .reps = 15 },
            .{ .name = "ocr_hp_93x24", .rect = .{ .x = 200, .y = 620, .w = 93, .h = 24 }, .reps = 15 },
            .{ .name = "ocr_wide_1280x120", .rect = .{ .x = 0, .y = 0, .w = 1280, .h = 120 }, .reps = 5 },
        };
        for (rois) |roi| {
            var st = Stats{};
            var first_text: []const u8 = "";
            var r: usize = 0;
            const n = reps_of(opt, roi.reps);
            while (r < n) : (r += 1) {
                const t0 = nowNs(io);
                const res = ocr.text(alloc, &still, roi.rect) catch continue;
                st.add(nowNs(io) - t0);
                if (r == 0) first_text = res.text else alloc.free(res.text);
            }
            defer if (first_text.len > 0) alloc.free(first_text);
            st.report(roi.name, "");
            std.debug.print("TEXT {s} len={d} text={s}\n", .{ roi.name, first_text.len, first_text[0..@min(first_text.len, 60)] });
        }
        // 9) 3 个 HP ROI：串行 3x text vs 一次 textBatch
        const hp_rois = [_]vision.Rect{
            .{ .x = 200, .y = 620, .w = 93, .h = 24 },
            .{ .x = 517, .y = 620, .w = 93, .h = 24 },
            .{ .x = 834, .y = 620, .w = 93, .h = 24 },
        };
        {
            var st = Stats{};
            const cpu0 = cpuTimeMs();
            var r: usize = 0;
            while (r < reps_of(opt, 10)) : (r += 1) {
                const t0 = nowNs(io);
                for (hp_rois) |rect| {
                    const res = ocr.text(alloc, &still, rect) catch continue;
                    alloc.free(res.text);
                }
                st.add(nowNs(io) - t0);
            }
            const cpu_per: f64 = (cpuTimeMs() - cpu0) / @as(f64, @floatFromInt(@max(r, 1)));
            var buf: [64]u8 = undefined;
            const extra = std.fmt.bufPrint(&buf, "cpu_per_rep_ms={d:.2}", .{cpu_per}) catch "";
            st.report("ocr_serial3_hp", extra);
        }
        {
            var st = Stats{};
            var sample: []const u8 = "";
            const cpu0 = cpuTimeMs();
            var r: usize = 0;
            while (r < reps_of(opt, 10)) : (r += 1) {
                const t0 = nowNs(io);
                const results = ocr.textBatch(alloc, &still, &hp_rois) catch continue;
                st.add(nowNs(io) - t0);
                for (results, 0..) |res, ri| {
                    if (r == 0 and ri == 0) sample = res.text else alloc.free(res.text);
                }
                alloc.free(results);
            }
            defer if (sample.len > 0) alloc.free(sample);
            const cpu_per: f64 = (cpuTimeMs() - cpu0) / @as(f64, @floatFromInt(@max(r, 1)));
            var buf: [64]u8 = undefined;
            const extra = std.fmt.bufPrint(&buf, "cpu_per_rep_ms={d:.2}", .{cpu_per}) catch "";
            st.report("ocr_batch3_hp", extra);
            std.debug.print("TEXT ocr_batch3_hp[0] len={d} text={s}\n", .{ sample.len, sample[0..@min(sample.len, 60)] });
        }
    }
    // 10) JPEG 编码（复用 Encoder 口径，与预览线程一致）
    {
        var enc = jpeg_mod.Encoder.init(alloc);
        defer enc.deinit();
        var st = Stats{};
        var last_len: usize = 0;
        var r: usize = 0;
        while (r < reps_of(opt, 10)) : (r += 1) {
            const t0 = nowNs(io);
            const jpg = enc.encode(&still, 70) catch continue;
            st.add(nowNs(io) - t0);
            last_len = jpg.len;
            alloc.free(jpg);
        }
        var buf: [64]u8 = undefined;
        const extra = std.fmt.bufPrint(&buf, "jpg_bytes={d}", .{last_len}) catch "";
        st.report("jpeg_encode_1280x720_q70", extra);
    }
    // 11) 模板缓存命中加载（锁+哈希名串路径）
    {
        const t0 = nowNs(io);
        var ok: usize = 0;
        var i: usize = 0;
        while (i < 2000) : (i += 1) {
            if (store.load("attack") catch null != null) ok += 1;
        }
        const per_us: f64 = @as(f64, @floatFromInt(nowNs(io) - t0)) / 2000.0 / 1e3;
        std.debug.print("BENCH template_load_hit avg_us={d:.2} reps=2000 hits={d}\n", .{ per_us, ok });
    }

    // ---- Context 内置计数器汇总（与 BENCH 行交叉核对） ----
    const p = ctx.takePerf();
    std.debug.print("PERF refresh={d}/{d}ms skip={d} match={d}/{d}ms cache_hit={d} ocr={d}/{d}ms ocr_cache={d} batch={d} batch_parallel={d}\n", .{
        p.refresh_count, p.refresh_ns / 1_000_000, p.frame_skip_count, p.match_count, p.match_ns / 1_000_000, p.match_cache_hit,
        p.ocr_count, p.ocr_ns / 1_000_000, p.ocr_cache_hit, p.batch_count, p.batch_parallel_count,
    });
    std.debug.print("perf-bench done\n", .{});
}
