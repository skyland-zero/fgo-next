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
//!   zig-out/bin/automation-perf-bench.exe [--templates ...] [--ocr ...] [--frame ...] [--reps ...]
//!
//! 输出：每项一行 BENCH <name> median_ms=.. mean_ms=.. min_ms=.. reps=.. [extra]，
//! OCR 项另有 TEXT 行（识别文本，供优化前后一致性核对）。对比时只看 median_ms。
//! 可选 --frame 传入真实截图 raw（1280x720 RGBA）时 OCR 文本为真实内容；
//! 不传时用程序化合成帧（OCR 计时仍具代表性：rec 耗时主要取决于 ROI 宽度）。
//!
//! 注：与 dev/bench_ocr.zig（ORT 原始吞吐）互补：
//! 本工具测的是生产组合路径（refresh+cvtColor+匹配、串行 vs 批 OCR 等）。

const std = @import("std");
const root = @import("neo_fgo");
const neo_fgo_game = @import("neo_fgo_game");

const vision = root.vision;
const device = root.device;
const templates_mod = root.templates;
const context = root.context;
const detect_mod = neo_fgo_game.core.detect;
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

const MemCounters = extern struct {
    cb: u32,
    page_fault_count: u32,
    peak_working_set: usize,
    working_set: usize,
    quota_peak_paged: usize,
    quota_paged: usize,
    quota_peak_nonpaged: usize,
    quota_nonpaged: usize,
    pagefile: usize,
    peak_pagefile: usize,
};
extern "kernel32" fn K32GetProcessMemoryInfo(process: std.os.windows.HANDLE, counters: *MemCounters, cb: u32) c_int;

const MemBasicInfo = extern struct {
    base_address: usize,
    allocation_base: usize,
    allocation_protect: u32,
    partition_id: u16,
    pad1: u16,
    region_size: usize,
    state: u32,
    protect: u32,
    mem_type: u32,
};
extern "kernel32" fn VirtualQuery(addr: usize, buf: *MemBasicInfo, len: usize) usize;

fn collect64k(out: []usize) usize {
    var addr: usize = 0;
    var n: usize = 0;
    var mbi: MemBasicInfo = undefined;
    while (addr < 0x7FFF_FFFF_0000 and n < out.len) {
        if (VirtualQuery(addr, &mbi, @sizeOf(MemBasicInfo)) == 0) break;
        if (mbi.state == 0x1000 and mbi.mem_type == 0x20000 and mbi.region_size == 65536) {
            out[n] = mbi.base_address;
            n += 1;
        }
        const next = mbi.base_address +% mbi.region_size;
        if (next <= addr) break;
        addr = next;
    }
    return n;
}

fn dumpNew64k(before: []const usize, after: []const usize) void {
    var shown: usize = 0;
    for (after) |b| {
        var found = false;
        for (before) |ob| {
            if (ob == b) {
                found = true;
                break;
            }
        }
        if (found) continue;
        const p: [*]const u8 = @ptrFromInt(b);
        std.debug.print("NEW64K base=0x{x} head=", .{b});
        for (0..32) |i| std.debug.print("{x:0>2}", .{p[i]});
        std.debug.print(" ascii=", .{});
        for (0..32) |i| {
            const ch = p[i];
            std.debug.print("{c}", .{if (ch >= 32 and ch < 127) ch else '.'});
        }
        std.debug.print("\n", .{});
        shown += 1;
        if (shown >= 12) break;
    }
}

fn printVadSummary(label: []const u8) void {
    var addr: usize = 0;
    var priv_commit: usize = 0;
    var mapped_commit: usize = 0;
    var img_commit: usize = 0;
    var cnt_64k: usize = 0;
    var cnt_1m: usize = 0;
    var big_priv_mb: f64 = 0;
    var big_cnt: usize = 0;
    var buckets_64k: usize = 0;
    var mbi: MemBasicInfo = undefined;
    while (addr < 0x7FFF_FFFF_0000) {
        const got = VirtualQuery(addr, &mbi, @sizeOf(MemBasicInfo));
        if (got == 0) break;
        if (mbi.state == 0x1000) { // MEM_COMMIT
            switch (mbi.mem_type) {
                0x20000 => { // MEM_PRIVATE
                    priv_commit += mbi.region_size;
                    if (mbi.region_size == 65536) {
                        cnt_64k += 1;
                    } else if (mbi.region_size >= 1024 * 1024) {
                        cnt_1m += 1;
                        big_priv_mb += @as(f64, @floatFromInt(mbi.region_size)) / (1024.0 * 1024.0);
                    } else if (mbi.region_size >= 4096 and mbi.region_size < 65536) {
                        buckets_64k += mbi.region_size;
                    }
                    if (mbi.region_size >= 512 * 1024) big_cnt += 1;
                },
                0x40000 => mapped_commit += mbi.region_size,
                0x1000000 => img_commit += mbi.region_size,
                else => {},
            }
        }
        const next = mbi.base_address +% mbi.region_size;
        if (next <= addr) break;
        addr = next;
    }
    std.debug.print("VAD {s} priv={d:.1}MB (64k_n={d} 4k-60k={d:.1}MB >=1M_n={d}/{d:.1}MB) mapped={d:.1}MB img={d:.1}MB\n", .{
        label,
        @as(f64, @floatFromInt(priv_commit)) / (1024.0 * 1024.0),
        cnt_64k,
        @as(f64, @floatFromInt(buckets_64k)) / (1024.0 * 1024.0),
        cnt_1m,
        big_priv_mb,
        @as(f64, @floatFromInt(mapped_commit)) / (1024.0 * 1024.0),
        @as(f64, @floatFromInt(img_commit)) / (1024.0 * 1024.0),
    });
}

fn printMem(label: []const u8) void {
    var m: MemCounters = std.mem.zeroes(MemCounters);
    m.cb = @sizeOf(MemCounters);
    if (K32GetProcessMemoryInfo(GetCurrentProcess(), &m, m.cb) == 0) return;
    std.debug.print("MEM {s} ws_mb={d:.1} commit_mb={d:.1} peak_ws_mb={d:.1} peak_commit_mb={d:.1}\n", .{
        label,
        @as(f64, @floatFromInt(m.working_set)) / (1024.0 * 1024.0),
        @as(f64, @floatFromInt(m.pagefile)) / (1024.0 * 1024.0),
        @as(f64, @floatFromInt(m.peak_working_set)) / (1024.0 * 1024.0),
        @as(f64, @floatFromInt(m.peak_pagefile)) / (1024.0 * 1024.0),
    });
}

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
    templates: []const u8 = "games/fgo/templates",
    fallback: []const u8 = "",
    ocr: []const u8 = "assets/ocr",
    frame: ?[]const u8 = null,
    reps: usize = 0,
    audit: bool = false,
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
        } else if (std.mem.eql(u8, k, "--audit")) {
            a.audit = true;
        }
    }
    return a;
}

const CountingAllocator = struct {
    child: std.mem.Allocator,
    live: std.atomic.Value(isize) = .init(0),
    peak: std.atomic.Value(isize) = .init(0),
    alloc_count: std.atomic.Value(usize) = .init(0),
    free_count: std.atomic.Value(usize) = .init(0),
    class_allocs: [16]usize = @splat(0),
    class_frees: [16]usize = @splat(0),
    class_live: [16]isize = @splat(0),
    class_peak: [16]isize = @splat(0),
    class_64k_hits: [16]usize = @splat(0),
    class_sample_len: [16]usize = @splat(0),
    class_64k_free_hits: [16]usize = @splat(0),
    saw_remap_diff: usize = 0,
    saw_resize_diff: usize = 0,
    trace_cls5: bool = false,
    trace_n: usize = 0,
    last_f5: usize = 0,
    dumped_stack: bool = false,
    ring: [24]RingEvt = undefined,
    ring_pos: usize = 0,
    ring_n: usize = 0,
    const RingEvt = struct { op: u8, len: usize, new_len: usize, ptr: usize, c: usize, ret: usize };
    fn pushRing(self: *CountingAllocator, op: u8, len: usize, new_len: usize, p: usize, c: usize, ret: usize) void {
        if (!self.trace_cls5) return;
        self.ring[self.ring_pos % self.ring.len] = .{ .op = op, .len = len, .new_len = new_len, .ptr = p, .c = c, .ret = ret };
        self.ring_pos += 1;
        if (self.ring_n < self.ring.len) self.ring_n += 1;
    }
    fn dumpRing(self: *CountingAllocator) void {
        const start = self.ring_pos - self.ring_n;
        var i: usize = 0;
        while (i < self.ring_n) : (i += 1) {
            const e = self.ring[(start + i) % self.ring.len];
            std.debug.print("  RING {c} c={d} len={d}->{d} ptr=0x{x} ret=0x{x}\n", .{ e.op, e.c, e.len, e.new_len, e.ptr, e.ret });
        }
    }

    fn cls(len: usize, alignment: std.mem.Alignment) usize {
        if (len == 0) return 0;
        const c = @max(@bitSizeOf(usize) - @clz(len - 1), @backingInt(alignment), 3) - 3;
        return @min(c, 15);
    }
    fn allocator(self: *CountingAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }
    fn noteDelta(self: *CountingAllocator, d: isize) void {
        const cur = self.live.fetchAdd(d, .monotonic) + d;
        var p = self.peak.load(.monotonic);
        while (cur > p) {
            if (self.peak.cmpxchgWeak(p, cur, .monotonic, .monotonic)) |actual| p = actual else break;
        }
    }
    fn printStats(self: *CountingAllocator, label: []const u8) void {
        const l = @as(f64, @floatFromInt(self.live.load(.monotonic))) / (1024.0 * 1024.0);
        const pk = @as(f64, @floatFromInt(self.peak.load(.monotonic))) / (1024.0 * 1024.0);
        std.debug.print("ALLOC {s} live_mb={d:.2} peak_mb={d:.2} allocs={d} frees={d} remap_diff={d} resize_diff={d}\n", .{
            label, l, pk, self.alloc_count.load(.monotonic), self.free_count.load(.monotonic), self.saw_remap_diff, self.saw_resize_diff,
        });
        for (0..16) |ci| {
            if (self.class_64k_hits[ci] > 2 or self.class_peak[ci] > 8) {
                std.debug.print("  CLS[{d}] slot={d} sample_len={d} a={d} f={d} live={d} peak={d} 64k_a={d} 64k_f={d}\n", .{
                    ci, @as(usize, 1) << @intCast(ci + 3), self.class_sample_len[ci], self.class_allocs[ci], self.class_frees[ci], self.class_live[ci], self.class_peak[ci], self.class_64k_hits[ci], self.class_64k_free_hits[ci],
                });
            }
        }
    }
    fn allocFn(ptr: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(ptr));
        const res = self.child.vtable.alloc(self.child.ptr, len, alignment, ret_addr) orelse return null;
        const c = cls(len, alignment);
        self.class_allocs[c] += 1;
        self.class_live[c] += 1;
        if (self.class_live[c] > self.class_peak[c]) self.class_peak[c] = self.class_live[c];
        self.class_sample_len[c] = len;
        if ((@intFromPtr(res) % 65536) == 0) self.class_64k_hits[c] += 1;
        _ = self.alloc_count.fetchAdd(1, .monotonic);
        self.noteDelta(@intCast(len));
        return res;
    }
    fn resizeFn(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *CountingAllocator = @ptrCast(@alignCast(ptr));
        const ok = self.child.vtable.resize(self.child.ptr, memory, alignment, new_len, ret_addr);
        if (ok) {
            if (cls(memory.len, alignment) != cls(new_len, alignment)) self.saw_resize_diff += 1;
            self.noteDelta(@as(isize, @intCast(new_len)) - @as(isize, @intCast(memory.len)));
        }
        self.pushRing(if (ok) 'S' else 's', memory.len, new_len, @intFromPtr(memory.ptr), cls(memory.len, alignment), ret_addr);
        return ok;
    }
    fn remapFn(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(ptr));
        const res = self.child.vtable.remap(self.child.ptr, memory, alignment, new_len, ret_addr);
        if (res) |rp| {
            if (cls(memory.len, alignment) != cls(new_len, alignment)) self.saw_remap_diff += 1;
            self.noteDelta(@as(isize, @intCast(new_len)) - @as(isize, @intCast(memory.len)));
            self.pushRing('M', memory.len, new_len, @intFromPtr(rp), cls(memory.len, alignment), ret_addr);
            return rp;
        }
        self.pushRing('m', memory.len, new_len, @intFromPtr(memory.ptr), cls(memory.len, alignment), ret_addr);
        return null;
    }
    fn freeFn(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *CountingAllocator = @ptrCast(@alignCast(ptr));
        const c = cls(memory.len, alignment);
        self.class_frees[c] += 1;
        self.class_live[c] -= 1;
        if ((@intFromPtr(memory.ptr) % 65536) == 0) self.class_64k_free_hits[c] += 1;
        _ = self.free_count.fetchAdd(1, .monotonic);
        self.noteDelta(-@as(isize, @intCast(memory.len)));
        self.child.vtable.free(self.child.ptr, memory, alignment, ret_addr);
    }
    const vtable = std.mem.Allocator.VTable{
        .alloc = allocFn,
        .resize = resizeFn,
        .remap = remapFn,
        .free = freeFn,
    };
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var counting = CountingAllocator{ .child = std.heap.smp_allocator };
    const alloc = counting.allocator();
    const raw_alloc = std.heap.smp_allocator;
    const argv = init.minimal.args.toSlice(init.arena.allocator()) catch &.{};
    const opt = parseArgs(argv);
    const reps_of = struct {
        fn f(o: Args, def: usize) usize {
            return if (o.reps > 0) o.reps else def;
        }
    }.f;

    std.debug.print("perf-bench: zig {s} optimization=ReleaseFast(建议) templates={s} ocr={s}\n", .{ "0.17.1", opt.templates, opt.ocr });
    printMem("startup");

    // ---- 模板商店 ----
    var store = templates_mod.TemplateStore.init(alloc, io, opt.templates);
    defer store.deinit();
    store.region = "cn";
    if (opt.fallback.len > 0) store.setFallback(opt.fallback);

    // ---- 合成帧集（基帧 + 32 个微扰变体） ----
    const base = try genBaseFrame(io, raw_alloc, opt.frame);
    defer raw_alloc.free(base);
    plant(io, &store, alloc, base, "attack", 1157, 637);
    plant(io, &store, alloc, base, "menu", 1106, 615);
    plant(io, &store, alloc, base, "arts", 85, 542);
    var fake = FakeDevice{ .frames = undefined };
    for (&fake.frames, 0..) |*fr, v| {
        const m = try raw_alloc.alloc(u8, base.len);
        @memcpy(m, base);
        if (v > 0) {
            const delta: u8 = @intCast(v % 7 + 1);
            var i: usize = 0;
            while (i < m.len) : (i += 4) m[i] +%= delta;
        }
        fr.* = m;
    }
    defer for (&fake.frames) |*fr| raw_alloc.free(fr.*);
    printMem("after_synthetic_frames_116mb");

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
    printMem("after_ocr_rec_init");
    counting.printStats("after_ocr_rec_init");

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

    const img0 = try raw_alloc.dupe(u8, base);
    defer raw_alloc.free(img0);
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

    // 12) 内存与回收闭环基准（TemplateStore / OCR det / bag_scan 特征库构建 -> 释放 -> 复建）
    printMem("after_core_and_rec");
    printVadSummary("after_core_and_rec");
    counting.printStats("after_core_and_rec");
    if (ocr_iface) |ocr| {
        const t0 = nowNs(io);
        var n_cold: usize = 0;
        if (ocr.area(alloc, &still)) |lines| {
            n_cold = lines.len;
            for (lines) |ln| alloc.free(ln);
            alloc.free(lines);
        } else |_| {}
        std.debug.print("BENCH ocr_area_det_cold_ms={d:.1} lines={d}\n", .{ @as(f64, @floatFromInt(nowNs(io) - t0)) / 1e6, n_cold });
        printMem("after_ocr_det_cold");
        const t1 = nowNs(io);
        var n_warm: usize = 0;
        if (ocr.area(alloc, &still)) |lines| {
            n_warm = lines.len;
            for (lines) |ln| alloc.free(ln);
            alloc.free(lines);
        } else |_| {}
        std.debug.print("BENCH ocr_area_det_warm_ms={d:.1} lines={d}\n", .{ @as(f64, @floatFromInt(nowNs(io) - t1)) / 1e6, n_warm });
    }
    printMem("after_ocr_det_area");
    counting.printStats("after_ocr_det_area");
    if (ort_impl) |o| o.trimBuffers();
    store.trimIdle();
    printMem("after_det_and_store_trim");
    printVadSummary("after_det_and_store_trim");
    counting.printStats("after_det_and_store_trim");
    for (0..5) |cycle| {
        var out_json = std.ArrayList(u8).empty;
        defer out_json.deinit(alloc);
        const t0 = nowNs(io);
        const cpu0 = cpuTimeMs();
        const ok_s = neo_fgo_game.core.task_scan.pageScanQuery(&ctx, "servants", "inventory8", "", true, &out_json);
        const ms_s = @as(f64, @floatFromInt(nowNs(io) - t0)) / 1e6;
        const cpu_s = cpuTimeMs() - cpu0;
        std.debug.print("BENCH page_scan_servants_c{d} ok={} bytes={d} wall_ms={d:.1} cpu_ms={d:.1}\n", .{ cycle + 1, ok_s, out_json.items.len, ms_s, cpu_s });
        var lbl_buf: [64]u8 = undefined;
        printMem(std.fmt.bufPrint(&lbl_buf, "after_page_scan_servants_c{d}", .{cycle + 1}) catch "servants");
        if (opt.audit and cycle == 0) {
            out_json.clearRetainingCapacity();
            const tw0 = nowNs(io);
            const cpuw0 = cpuTimeMs();
            _ = neo_fgo_game.core.task_scan.pageScanQuery(&ctx, "servants", "inventory8", "", true, &out_json);
            std.debug.print("AUDIT page_scan_servants_warm wall_ms={d:.1} cpu_ms={d:.1}\n", .{
                @as(f64, @floatFromInt(nowNs(io) - tw0)) / 1e6,
                cpuTimeMs() - cpuw0,
            });
        }

        out_json.clearRetainingCapacity();
        const t1 = nowNs(io);
        const cpu1 = cpuTimeMs();
        const ok_e = neo_fgo_game.core.task_scan.pageScanQuery(&ctx, "equips", "inventory8", "", true, &out_json);
        const ms_e = @as(f64, @floatFromInt(nowNs(io) - t1)) / 1e6;
        const cpu_e = cpuTimeMs() - cpu1;
        std.debug.print("BENCH page_scan_equips_c{d} ok={} bytes={d} wall_ms={d:.1} cpu_ms={d:.1}\n", .{ cycle + 1, ok_e, out_json.items.len, ms_e, cpu_e });
        printMem(std.fmt.bufPrint(&lbl_buf, "after_page_scan_equips_c{d}", .{cycle + 1}) catch "equips");
        if (opt.audit and cycle == 0) {
            out_json.clearRetainingCapacity();
            const tw1 = nowNs(io);
            const cpuw1 = cpuTimeMs();
            _ = neo_fgo_game.core.task_scan.pageScanQuery(&ctx, "equips", "inventory8", "", true, &out_json);
            std.debug.print("AUDIT page_scan_equips_warm wall_ms={d:.1} cpu_ms={d:.1}\n", .{
                @as(f64, @floatFromInt(nowNs(io) - tw1)) / 1e6,
                cpuTimeMs() - cpuw1,
            });
        }

        // 模拟任务结束清理
        neo_fgo_game.core.task_scan.releasePageScanCaches();
        if (ort_impl) |o| o.trimBuffers();
        store.trimIdle();
        printMem(std.fmt.bufPrint(&lbl_buf, "after_release_c{d}", .{cycle + 1}) catch "release");
        printVadSummary(std.fmt.bufPrint(&lbl_buf, "after_release_c{d}", .{cycle + 1}) catch "release");
    }
    counting.printStats("after_5_cycles");

    if (opt.audit) {
        runAuditBenchmarks(io, raw_alloc, &store, &ctx, &still, reps_of(opt, 15));
    }

    // ---- Context 内置计数器汇总（与 BENCH 行交叉核对） ----
    const p = ctx.takePerf();
    std.debug.print("PERF refresh={d}/{d}ms skip={d} match={d}/{d}ms cache_hit={d} ocr={d}/{d}ms ocr_cache={d} batch={d} batch_parallel={d}\n", .{
        p.refresh_count, p.refresh_ns / 1_000_000, p.frame_skip_count, p.match_count, p.match_ns / 1_000_000, p.match_cache_hit,
        p.ocr_count,     p.ocr_ns / 1_000_000,     p.ocr_cache_hit,    p.batch_count, p.batch_parallel_count,
    });
    std.debug.print("perf-bench done\n", .{});
}

fn runAuditBenchmarks(
    io: std.Io,
    alloc: std.mem.Allocator,
    store: *templates_mod.TemplateStore,
    ctx: *context.Context,
    still: *const vision.RgbaImage,
    reps: usize,
) void {
    std.debug.print("\n--- AUDIT BENCHMARKS ---\n", .{});
    const api_ocv = root.opencv_shim.load(io, alloc, null) catch null;

    // A1) post_avg 实机瓶颈：ocv_resize_flipped (1080p / 1440p -> 1280x720) 线程数 1/2/4 对比
    if (api_ocv) |api| {
        if (api.resize_flipped) |rf| {
            const dst = alloc.alloc(u8, W * H * 4) catch unreachable;
            defer alloc.free(dst);
            const sizes = [_]struct { label: []const u8, w: u32, h: u32 }{
                .{ .label = "1920x1080", .w = 1920, .h = 1080 },
                .{ .label = "2560x1440", .w = 2560, .h = 1440 },
            };
            for (sizes) |sz| {
                const src = alloc.alloc(u8, @as(usize, sz.w) * sz.h * 4) catch continue;
                defer alloc.free(src);
                var i: usize = 0;
                while (i < src.len) : (i += 4) {
                    src[i] = @intCast((i * 13) % 251);
                    src[i + 1] = @intCast((i * 7) % 239);
                    src[i + 2] = @intCast((i * 3) % 227);
                    src[i + 3] = 255;
                }
                const thread_opts = [_]i32{ 1, 2, 4 };
                for (thread_opts) |thr| {
                    if (api.set_threads) |st_fn| _ = st_fn(thr);
                    // warm
                    _ = rf(src.ptr, @intCast(sz.w), @intCast(sz.h), @intCast(W), @intCast(H), dst.ptr);
                    var st = Stats{};
                    const cpu0 = cpuTimeMs();
                    var r: usize = 0;
                    while (r < reps) : (r += 1) {
                        const t0 = nowNs(io);
                        _ = rf(src.ptr, @intCast(sz.w), @intCast(sz.h), @intCast(W), @intCast(H), dst.ptr);
                        st.add(nowNs(io) - t0);
                    }
                    const cpu_per = (cpuTimeMs() - cpu0) / @as(f64, @floatFromInt(@max(r, 1)));
                    var name_buf: [64]u8 = undefined;
                    var extra_buf: [64]u8 = undefined;
                    const nm = std.fmt.bufPrint(&name_buf, "audit_resize_flipped_{s}_t{d}", .{ sz.label, thr }) catch "rf";
                    const ex = std.fmt.bufPrint(&extra_buf, "cpu_per_rep_ms={d:.2}", .{cpu_per}) catch "";
                    st.report(nm, ex);
                }
                if (api.set_threads) |st_fn| _ = st_fn(1);
            }
        }
    }

    // A2) JPEG 回调开销对比：逐字节 WriteSink vs 8 KiB 缓冲回调
    if (root.stb.get(alloc)) |stb_api| {
        const RawCtx = struct {
            sink: root.stb.WriteSink,
            calls: usize = 0,
            fn cb(p: ?*anyopaque, data: ?*anyopaque, size: c_int) callconv(.c) void {
                const self: *@This() = @ptrCast(@alignCast(p orelse return));
                self.calls += 1;
                root.stb.writeCallback(&self.sink, data, size);
            }
        };
        const BufCtx = struct {
            sink: root.stb.WriteSink,
            stage: [8192]u8 = undefined,
            pos: usize = 0,
            calls: usize = 0,
            fn flush(self: *@This()) void {
                if (self.pos == 0) return;
                self.sink.buf.appendSlice(self.sink.allocator, self.stage[0..self.pos]) catch {
                    self.sink.failed = true;
                };
                self.pos = 0;
            }
            fn cb(p: ?*anyopaque, data: ?*anyopaque, size: c_int) callconv(.c) void {
                const self: *@This() = @ptrCast(@alignCast(p orelse return));
                self.calls += 1;
                if (size <= 0) return;
                const bytes: [*]const u8 = @ptrCast(data orelse return);
                const sl = bytes[0..@intCast(size)];
                if (sl.len >= self.stage.len) {
                    self.flush();
                    self.sink.buf.appendSlice(self.sink.allocator, sl) catch {
                        self.sink.failed = true;
                    };
                    return;
                }
                if (self.pos + sl.len > self.stage.len) self.flush();
                @memcpy(self.stage[self.pos..][0..sl.len], sl);
                self.pos += sl.len;
            }
        };
        var raw_st = Stats{};
        var buf_st = Stats{};
        var raw_calls: usize = 0;
        var buf_calls: usize = 0;
        var raw_bytes: usize = 0;
        var buf_bytes: usize = 0;
        var rc = RawCtx{ .sink = .{ .allocator = alloc } };
        defer rc.sink.deinit();
        var bc = BufCtx{ .sink = .{ .allocator = alloc } };
        defer bc.sink.deinit();
        for (0..reps) |_| {
            rc.sink.buf.clearRetainingCapacity();
            rc.calls = 0;
            const t0 = nowNs(io);
            _ = stb_api.write_jpg_to_func(RawCtx.cb, &rc, @intCast(still.width), @intCast(still.height), 4, still.pix.ptr, 70);
            raw_st.add(nowNs(io) - t0);
            raw_calls = rc.calls;
            raw_bytes = rc.sink.buf.items.len;

            bc.sink.buf.clearRetainingCapacity();
            bc.pos = 0;
            bc.calls = 0;
            const t1 = nowNs(io);
            _ = stb_api.write_jpg_to_func(BufCtx.cb, &bc, @intCast(still.width), @intCast(still.height), 4, still.pix.ptr, 70);
            bc.flush();
            buf_st.add(nowNs(io) - t1);
            buf_calls = bc.calls;
            buf_bytes = bc.sink.buf.items.len;
        }
        var ex_buf: [96]u8 = undefined;
        raw_st.report("audit_jpeg_cb_raw", std.fmt.bufPrint(&ex_buf, "calls={d} bytes={d}", .{ raw_calls, raw_bytes }) catch "");
        buf_st.report("audit_jpeg_cb_buf8k", std.fmt.bufPrint(&ex_buf, "calls={d} bytes={d} eq={}", .{ buf_calls, buf_bytes, raw_bytes == buf_bytes }) catch "");
    }

    // A3) TemplateStore.loadImage vs BatchLoader（200 张真实从者头像）
    {
        const catalog = neo_fgo_game.core.tables.getServantList();
        var stems: [200][]const u8 = undefined;
        var n_stems: usize = 0;
        for (catalog) |row| {
            var it = std.mem.splitScalar(u8, row.images_raw, ',');
            while (it.next()) |s| {
                if (s.len == 0) continue;
                stems[n_stems] = s;
                n_stems += 1;
                if (n_stems >= stems.len) break;
            }
            if (n_stems >= stems.len) break;
        }
        var name_buf: [128]u8 = undefined;
        var pa = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer pa.deinit();
        const t0 = nowNs(io);
        var ok0: usize = 0;
        for (stems[0..n_stems]) |s| {
            defer _ = pa.reset(.retain_capacity);
            const nm = std.fmt.bufPrint(&name_buf, "servant_face_cn/{s}", .{s}) catch continue;
            var img = store.loadImageAlloc(pa.allocator(), nm) catch continue;
            img.deinit(pa.allocator());
            ok0 += 1;
        }
        const ms0 = @as(f64, @floatFromInt(nowNs(io) - t0)) / 1e6;
        const t1 = nowNs(io);
        var ok1: usize = 0;
        var loader = templates_mod.TemplateStore.BatchLoader.init(store);
        defer loader.deinit();
        for (stems[0..n_stems]) |s| {
            defer _ = pa.reset(.retain_capacity);
            const nm = std.fmt.bufPrint(&name_buf, "servant_face_cn/{s}", .{s}) catch continue;
            var img = loader.loadImageAlloc(pa.allocator(), nm) catch continue;
            img.deinit(pa.allocator());
            ok1 += 1;
        }
        const ms1 = @as(f64, @floatFromInt(nowNs(io) - t1)) / 1e6;
        std.debug.print("AUDIT load_200_single={d:.1}ms(ok={d}) batch_loader={d:.1}ms(ok={d})\n", .{ ms0, ok0, ms1, ok1 });

        // A4) f16 vs i8+scale 特征向量精度与 SIMD 点积吞吐（真实 48x38x3=5472 维从者头像特征）
        const dim: usize = 48 * 38 * 3;
        const max_n: usize = 160;
        const f16_vecs = alloc.alloc(f16, max_n * dim) catch return;
        defer alloc.free(f16_vecs);
        const i8_vecs = alloc.alloc(i8, max_n * dim) catch return;
        defer alloc.free(i8_vecs);
        const scales = alloc.alloc(f32, max_n) catch return;
        defer alloc.free(scales);
        const f32_tmp = alloc.alloc(f32, dim) catch return;
        defer alloc.free(f32_tmp);
        var got_n: usize = 0;
        for (stems[0..n_stems]) |s| {
            if (got_n >= max_n) break;
            defer _ = pa.reset(.retain_capacity);
            const w = pa.allocator();
            const nm = std.fmt.bufPrint(&name_buf, "servant_face_cn/{s}", .{s}) catch continue;
            var face = loader.loadImageAlloc(w, nm) catch continue;
            var sq = ctx.resizeImageAlloc(w, &face, 118, 118) catch continue;
            var crop = ctx.cropImageAlloc(w, &sq, .{ .x = 33, .y = 33, .w = 85, .h = 43 }) catch continue;
            var sc = ctx.resizeImageAlloc(w, &crop, 48, 38) catch continue;
            var sum: f64 = 0;
            for (0..48 * 38) |pi| {
                const px = sc.pix[pi * 4 ..][0..3];
                for (0..3) |c| {
                    const v: f64 = @floatFromInt(px[c]);
                    f32_tmp[pi * 3 + c] = @floatCast(v);
                    sum += v;
                }
            }
            const mean = sum / @as(f64, @floatFromInt(dim));
            var nsq: f64 = 0;
            for (f32_tmp) |*x| {
                x.* -= @floatCast(mean);
                nsq += @as(f64, x.*) * x.*;
            }
            if (nsq <= 1e-12) continue;
            const norm: f32 = @floatCast(@sqrt(nsq));
            var max_abs: f32 = 0;
            for (f32_tmp) |*x| {
                x.* /= norm;
                const ax = @abs(x.*);
                if (ax > max_abs) max_abs = ax;
            }
            const scale: f32 = if (max_abs > 0) max_abs / 127.0 else 1.0;
            scales[got_n] = scale;
            const dst16 = f16_vecs[got_n * dim ..][0..dim];
            const dst8 = i8_vecs[got_n * dim ..][0..dim];
            for (f32_tmp, 0..) |x, k| {
                dst16[k] = @floatCast(x);
                const q = std.math.clamp(@round(x / scale), -127.0, 127.0);
                dst8[k] = @intFromFloat(q);
            }
            got_n += 1;
        }
        if (got_n >= 20) {
            var max_err: f64 = 0;
            var sum_err: f64 = 0;
            var pairs: usize = 0;
            var top1_mm: usize = 0;
            for (0..got_n) |qi| {
                const q16 = f16_vecs[qi * dim ..][0..dim];
                var best16: f64 = -2;
                var best8: f64 = -2;
                var idx16: usize = 0;
                var idx8: usize = 0;
                for (0..got_n) |vi| {
                    if (vi == qi) continue;
                    const v16 = f16_vecs[vi * dim ..][0..dim];
                    const v8 = i8_vecs[vi * dim ..][0..dim];
                    var s16: f32 = 0;
                    var s8: f32 = 0;
                    for (0..dim) |k| {
                        const qv: f32 = @floatCast(q16[k]);
                        s16 += qv * @as(f32, @floatCast(v16[k]));
                        s8 += qv * @as(f32, @floatFromInt(v8[k]));
                    }
                    s8 *= scales[vi];
                    const e = @abs(@as(f64, s16) - @as(f64, s8));
                    if (e > max_err) max_err = e;
                    sum_err += e;
                    pairs += 1;
                    if (s16 > best16) {
                        best16 = s16;
                        idx16 = vi;
                    }
                    if (s8 > best8) {
                        best8 = s8;
                        idx8 = vi;
                    }
                }
                if (idx16 != idx8) top1_mm += 1;
            }
            // SIMD throughput: f16(8-wide) vs i8->i32(16-wide with quantized query)
            const q_f32 = alloc.alloc(f32, dim) catch unreachable;
            defer alloc.free(q_f32);
            const q_i8 = alloc.alloc(i8, dim) catch unreachable;
            defer alloc.free(q_i8);
            var qmax: f32 = 0;
            for (0..dim) |k| {
                q_f32[k] = @floatCast(f16_vecs[k]);
                if (@abs(q_f32[k]) > qmax) qmax = @abs(q_f32[k]);
            }
            const qscale: f32 = qmax / 127.0;
            for (0..dim) |k| q_i8[k] = @intFromFloat(std.math.clamp(@round(q_f32[k] / qscale), -127.0, 127.0));
            var sink16: f64 = 0;
            const tf16_0 = nowNs(io);
            for (0..200) |_| {
                for (0..got_n) |vi| {
                    const v16 = f16_vecs[vi * dim ..][0..dim];
                    var acc: @Vector(8, f32) = @splat(0);
                    var k: usize = 0;
                    while (k + 8 <= dim) : (k += 8) {
                        const va: @Vector(8, f32) = q_f32[k..][0..8].*;
                        const vb16: @Vector(8, f16) = v16[k..][0..8].*;
                        const vb: @Vector(8, f32) = @floatCast(vb16);
                        acc += va * vb;
                    }
                    sink16 += @reduce(.Add, acc);
                }
            }
            const f16_ms = @as(f64, @floatFromInt(nowNs(io) - tf16_0)) / 1e6;
            var sink8: f64 = 0;
            const ti8_0 = nowNs(io);
            for (0..200) |_| {
                for (0..got_n) |vi| {
                    const v8 = i8_vecs[vi * dim ..][0..dim];
                    var acc: @Vector(16, i32) = @splat(0);
                    var k: usize = 0;
                    while (k + 16 <= dim) : (k += 16) {
                        const va: @Vector(16, i16) = @intCast(@as(@Vector(16, i8), q_i8[k..][0..16].*));
                        const vb: @Vector(16, i16) = @intCast(@as(@Vector(16, i8), v8[k..][0..16].*));
                        acc += @intCast(va * vb);
                    }
                    sink8 += @as(f64, @floatFromInt(@reduce(.Add, acc))) * qscale * scales[vi];
                }
            }
            const i8_ms = @as(f64, @floatFromInt(nowNs(io) - ti8_0)) / 1e6;
            std.debug.print("AUDIT dot_f16_vs_i8 n={d} pairs={d} max_err={d:.5} mean_err={d:.6} top1_mm={d} f16_ms={d:.2} i8_ms={d:.2} sink={d:.1}/{d:.1}\n", .{
                got_n, pairs, max_err, sum_err / @as(f64, @floatFromInt(pairs)), top1_mm, f16_ms, i8_ms, sink16, sink8,
            });
        }
    }

    // A5) nav_world.queryJson 冷加载内存增量
    printMem("audit_before_nav_world");
    {
        var out = std.ArrayList(u8).empty;
        defer out.deinit(alloc);
        const t0 = nowNs(io);
        neo_fgo_game.core.nav_world.queryJson(alloc, io, "games/fgo/templates", "{\"op\":\"stats\"}", &out) catch {};
        std.debug.print("AUDIT nav_world_cold_ms={d:.1} bytes={d}\n", .{ @as(f64, @floatFromInt(nowNs(io) - t0)) / 1e6, out.items.len });
    }
    printMem("audit_after_nav_world");

    // A6) nav_atlas.Camera 重复 init+locate vs 复用 locate（注意：init 会把全局 OpenCV 线程抬到 4）
    {
        const t0 = nowNs(io);
        var cam = neo_fgo_game.core.nav_atlas.Camera.init(alloc, io, store, 1, 0) catch null;
        const init_ms = @as(f64, @floatFromInt(nowNs(io) - t0)) / 1e6;
        if (cam) |*c| {
            defer c.deinit();
            const tl0 = nowNs(io);
            _ = c.locate(alloc, still, 0.2) catch null;
            const loc1_ms = @as(f64, @floatFromInt(nowNs(io) - tl0)) / 1e6;
            const tl1 = nowNs(io);
            _ = c.locate(alloc, still, 0.2) catch null;
            const loc2_ms = @as(f64, @floatFromInt(nowNs(io) - tl1)) / 1e6;
            std.debug.print("AUDIT nav_atlas_1_0 init_ms={d:.1} locate1_ms={d:.1} locate2_ms={d:.1}\n", .{ init_ms, loc1_ms, loc2_ms });
        }
        printMem("audit_after_nav_atlas");
    }

    // A7) preset_formations.json 每次战斗重复解析开销（45 KB JSON）
    {
        if (std.Io.Dir.cwd().readFileAlloc(io, "games/fgo/tables/preset_formations.json", alloc, .limited(2 << 20))) |bytes| {
            defer alloc.free(bytes);
            var st = Stats{};
            var r: usize = 0;
            while (r < reps) : (r += 1) {
                const t0 = nowNs(io);
                if (std.json.parseFromSlice(std.json.Value, alloc, bytes, .{})) |p| {
                    p.deinit();
                } else |_| {}
                st.add(nowNs(io) - t0);
            }
            var ex: [64]u8 = undefined;
            st.report("audit_parse_preset_formations", std.fmt.bufPrint(&ex, "bytes={d}", .{bytes.len}) catch "");
        } else |_| {}
    }

    // A8) findMinFinite 标量isfinite vs float优先比较（1261x701 合成结果矩阵）
    {
        const rows: usize = 701;
        const cols: usize = 1261;
        const mat = alloc.alloc(f32, rows * cols) catch return;
        defer alloc.free(mat);
        for (mat, 0..) |*v, idx| {
            if (idx % 997 == 0) v.* = std.math.nan(f32) else v.* = @floatFromInt((idx * 37) % 10000);
        }
        mat[rows * cols / 2] = 0.123;
        var st_old = Stats{};
        var st_new = Stats{};
        var out_old: f64 = 0;
        var out_new: f64 = 0;
        for (0..reps) |_| {
            const t0 = nowNs(io);
            var min_v: f64 = 1e300;
            for (mat) |v| {
                if (!std.math.isFinite(v)) continue;
                if (@as(f64, v) < min_v) min_v = v;
            }
            st_old.add(nowNs(io) - t0);
            out_old = min_v;

            const t1 = nowNs(io);
            var min_f: f32 = std.math.inf(f32);
            for (mat) |v| {
                if (v < min_f and std.math.isFinite(v)) min_f = v;
            }
            st_new.add(nowNs(io) - t1);
            out_new = min_f;
        }
        st_old.report("audit_find_min_old", "");
        var ex: [64]u8 = undefined;
        st_new.report("audit_find_min_float_first", std.fmt.bufPrint(&ex, "eq={}", .{@abs(out_old - out_new) < 1e-6}) catch "");
    }
    std.debug.print("--- AUDIT BENCHMARKS END ---\n", .{});
}
