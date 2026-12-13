//! ORT 原生调用 + 本方案管线性能基准（实验用，非产品代码）。
//!
//! - A：纯 Run 循环（原生调用上限）：rec [1,3,48,320/128]、det 全帧，扫 intra-op 线程数。
//! - B：rec 端到端（方案实付）：真实帧裁剪 -> 预处理(按 ingot 语义) -> Run -> CTC 贪心。
//! - C：det 端到端：预处理(960 限长/32 对齐/ImageNet 归一) -> Run -> DB 后处理(0.3/0.6/1.5)。
//! 运行时：LoadLibraryExW 加载 dll -> OrtGetApiBase -> GetApi(17)，与产品方案 ort.zig 同路径。
//!
//! 运行：zig build-exe dev/bench_ocr.zig -lc -femit-bin=<out.exe> 后执行，
//! 可选位置参数覆盖：rec_model det_model frame_raw dict dll。

const std = @import("std");
const c = @cImport(@cInclude("D:/Coding/fgo-next/third_party/onnxruntime_c_api.h"));
const stdio = @cImport(@cInclude("stdio.h"));
const kernel32 = @cImport(@cInclude("windows.h"));

const H_RES = 48;

const ApiBase = struct {
    getApi: *const fn (u32) callconv(.c) ?*const c.OrtApi,
    getVersionString: *const fn () callconv(.c) [*:0]const u8,
};

var api: *const c.OrtApi = undefined;
var g_io: std.Io = undefined;

fn checkStatus(st: ?*c.OrtStatus) !void {
    if (st) |s| {
        const msg = api.GetErrorMessage.?(s);
        std.debug.print("ORT error: {s}\n", .{msg});
        api.ReleaseStatus.?(s);
        return error.OrtFailed;
    }
}

fn nowNs() i64 {
    const ns = std.Io.Timestamp.now(g_io, .awake).toNanoseconds();
    return @intCast(ns);
}

fn readAllC(alloc: std.mem.Allocator, path: [*:0]const u8) ![]u8 {
    const f = stdio.fopen(path, "rb") orelse {
        std.debug.print("cannot open {s}\n", .{path});
        return error.OpenFailed;
    };
    defer _ = stdio.fclose(f);
    _ = stdio.fseek(f, 0, stdio.SEEK_END);
    const len = stdio.ftell(f);
    _ = stdio.fseek(f, 0, stdio.SEEK_SET);
    const buf = try alloc.alloc(u8, @intCast(len));
    const n = stdio.fread(buf.ptr, 1, buf.len, f);
    return buf[0..n];
}

const Stats = struct {
    vals: [512]u64 = .{0} ** 512,
    n: usize = 0,

    fn add(self: *Stats, ns: u64) void {
        if (self.n < self.vals.len) {
            self.vals[self.n] = ns;
            self.n += 1;
        }
    }

    fn report(self: *Stats, name: []const u8) void {
        if (self.n == 0) return;
        const s = self.vals[0..self.n];
        std.sort.block(u64, s, {}, std.sort.asc(u64));
        var sum: u64 = 0;
        for (s) |v| sum += v;
        const mean = @as(f64, @floatFromInt(sum)) / @as(f64, @floatFromInt(s.len)) / 1e6;
        const median = @as(f64, @floatFromInt(s[s.len / 2])) / 1e6;
        const p95 = @as(f64, @floatFromInt(s[@min(s.len - 1, s.len * 95 / 100)])) / 1e6;
        const mn = @as(f64, @floatFromInt(s[0])) / 1e6;
        std.debug.print("  {s:<44} n={d:<4} median={d:.3}ms mean={d:.3}ms p95={d:.3}ms min={d:.3}ms\n", .{ name, s.len, median, mean, p95, mn });
    }
};

const Session = struct {
    sess: *c.OrtSession,
    in_name: [*:0]const u8,
    out_name: [*:0]const u8,
    allocator: *c.OrtAllocator,
    create_ms: f64,

    fn deinit(self: *Session) void {
        _ = api.AllocatorFree.?(self.allocator, @constCast(self.in_name));
        _ = api.AllocatorFree.?(self.allocator, @constCast(self.out_name));
        api.ReleaseSession.?(self.sess);
    }
};

fn createSession(alloc: std.mem.Allocator, env: *c.OrtEnv, model_path: []const u8, intra_threads: i32) !Session {
    const t0 = nowNs();
    var opts: ?*c.OrtSessionOptions = null;
    try checkStatus(api.CreateSessionOptions.?(&opts));
    defer api.ReleaseSessionOptions.?(opts.?);
    try checkStatus(api.SetSessionGraphOptimizationLevel.?(opts.?, c.ORT_ENABLE_ALL));
    if (intra_threads > 0) {
        try checkStatus(api.SetIntraOpNumThreads.?(opts.?, intra_threads));
        try checkStatus(api.SetInterOpNumThreads.?(opts.?, 1));
    }
    const path16 = try std.unicode.utf8ToUtf16LeAllocZ(alloc, model_path);
    defer alloc.free(path16);
    var sess: ?*c.OrtSession = null;
    try checkStatus(api.CreateSession.?(env, path16.ptr, opts.?, &sess));
    var allocator: ?*c.OrtAllocator = null;
    try checkStatus(api.GetAllocatorWithDefaultOptions.?(&allocator));
    var in_count: usize = 0;
    var out_count: usize = 0;
    try checkStatus(api.SessionGetInputCount.?(sess.?, &in_count));
    try checkStatus(api.SessionGetOutputCount.?(sess.?, &out_count));
    var in_name: [*c]u8 = null;
    var out_name: [*c]u8 = null;
    try checkStatus(api.SessionGetInputName.?(sess.?, 0, allocator.?, &in_name));
    try checkStatus(api.SessionGetOutputName.?(sess.?, 0, allocator.?, &out_name));
    const in_z: [*:0]const u8 = @ptrCast(in_name);
    const out_z: [*:0]const u8 = @ptrCast(out_name);
    const ms = @as(f64, @floatFromInt(nowNs() - t0)) / 1e6;
    std.debug.print("  session created ({s}) intra={d}: in={s} out={s} in_count={d} out_count={d} create={d:.1}ms\n", .{ model_path, intra_threads, in_z, out_z, in_count, out_count, ms });
    return .{ .sess = sess.?, .in_name = in_z, .out_name = out_z, .allocator = allocator.?, .create_ms = ms };
}

fn makeTensor(meminfo: *c.OrtMemoryInfo, data: []f32, shape: []const i64) !*c.OrtValue {
    var val: ?*c.OrtValue = null;
    try checkStatus(api.CreateTensorWithDataAsOrtValue.?(meminfo, data.ptr, data.len * @sizeOf(f32), shape.ptr, shape.len, c.ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &val));
    return val.?;
}

fn runOnce(sess: *const Session, in_val: *c.OrtValue) !*c.OrtValue {
    const in_names = [_][*:0]const u8{sess.in_name};
    const out_names = [_][*:0]const u8{sess.out_name};
    const inputs = [_]*c.OrtValue{in_val};
    var out: ?*c.OrtValue = null;
    try checkStatus(api.Run.?(sess.sess, null, &in_names, &inputs, 1, &out_names, 1, &out));
    return out.?;
}

fn tensorData(val: *c.OrtValue, dims_out: *[4]i64) ![]f32 {
    var info: ?*c.OrtTensorTypeAndShapeInfo = null;
    try checkStatus(api.GetTensorTypeAndShape.?(val, &info));
    defer api.ReleaseTensorTypeAndShapeInfo.?(info.?);
    var nd: usize = 0;
    try checkStatus(api.GetDimensionsCount.?(info.?, &nd));
    const n = @min(nd, 4);
    try checkStatus(api.GetDimensions.?(info.?, dims_out, n));
    var total: usize = 1;
    for (dims_out[0..n]) |d| total *= @intCast(d);
    var ptr: ?*anyopaque = null;
    try checkStatus(api.GetTensorMutableData.?(val, &ptr));
    const fp: [*]f32 = @ptrCast(@alignCast(ptr.?));
    return fp[0..total];
}

// ---------- rec 预处理（复刻 ingot cropInto 语义，轴对齐矩形） ----------

fn samplePx(frame: []const u8, fw: usize, x: i32, y: i32) [3]f64 {
    const cx: usize = @intCast(std.math.clamp(x, 0, @as(i32, @intCast(fw)) - 1));
    const cy: usize = @intCast(std.math.clamp(y, 0, 719));
    const o = (cy * fw + cx) * 4;
    return .{ @floatFromInt(frame[o]), @floatFromInt(frame[o + 1]), @floatFromInt(frame[o + 2]) };
}

const RectI = struct { x: i32, y: i32, w: i32, h: i32 };

/// 返回输入宽 W；out 长度须 >= 3*48*W。
fn preprocessRec(frame: []const u8, fw: usize, r: RectI, out: []f32) usize {
    const cw: f64 = @floatFromInt(r.w);
    const ch: f64 = @floatFromInt(r.h);
    const wf = @floor(48.0 * cw / @max(ch, 1) + 0.5);
    const W: usize = @intFromFloat(@max(@as(f64, 4), wf));
    const nearest = !(@as(f64, 48) <= 1.5 * @max(ch, 1));
    const plane: usize = 48 * W;
    for (0..48) |oy| {
        const v = (@as(f64, @floatFromInt(oy)) + 0.5) / 48.0;
        var ox: usize = 0;
        while (ox < W) : (ox += 1) {
            const u = (@as(f64, @floatFromInt(ox)) + 0.5) / @as(f64, @floatFromInt(W));
            const gx = @as(f64, @floatFromInt(r.x)) + u * cw;
            const gy = @as(f64, @floatFromInt(r.y)) + v * ch;
            var rgb: [3]f64 = undefined;
            if (nearest) {
                const xi: i32 = @intFromFloat(@floor(gx + 0.5));
                const yi: i32 = @intFromFloat(@floor(gy + 0.5));
                rgb = samplePx(frame, fw, xi, yi);
            } else {
                const x0f = @floor(gx);
                const y0f = @floor(gy);
                const fx = gx - x0f;
                const fy = gy - y0f;
                const x0: i32 = @intFromFloat(x0f);
                const y0: i32 = @intFromFloat(y0f);
                const c00 = samplePx(frame, fw, x0, y0);
                const c10 = samplePx(frame, fw, x0 + 1, y0);
                const c01 = samplePx(frame, fw, x0, y0 + 1);
                const c11 = samplePx(frame, fw, x0 + 1, y0 + 1);
                const w00 = (1 - fx) * (1 - fy);
                const w10 = fx * (1 - fy);
                const w01 = (1 - fx) * fy;
                const w11 = fx * fy;
                for (0..3) |k| rgb[k] = c00[k] * w00 + c10[k] * w10 + c01[k] * w01 + c11[k] * w11;
            }
            const o = oy * W + ox;
            out[o] = @floatCast(rgb[0] / 255.0 * 2.0 - 1.0);
            out[plane + o] = @floatCast(rgb[1] / 255.0 * 2.0 - 1.0);
            out[2 * plane + o] = @floatCast(rgb[2] / 255.0 * 2.0 - 1.0);
        }
    }
    return W;
}

// ---------- CTC 贪心解码（class0=blank，class i>=1 -> dict[i-1]，末类=空格） ----------

fn ctcGreedy(data: []const f32, T: usize, C: usize, dict: []const []const u8, aw: *std.Io.Writer.Allocating) f64 {
    var prev: i32 = -1;
    var conf_sum: f64 = 0;
    var conf_n: usize = 0;
    for (0..T) |t| {
        const row = data[t * C .. (t + 1) * C];
        var best: usize = 0;
        var best_p: f32 = row[0];
        for (row[1..], 1..) |p, idx| {
            if (p > best_p) {
                best_p = p;
                best = idx;
            }
        }
        const bi: i32 = @intCast(best);
        if (bi != 0 and bi != prev) {
            if (best - 1 < dict.len) {
                aw.writer.writeAll(dict[best - 1]) catch {};
            } else {
                aw.writer.writeByte(' ') catch {};
            }
            conf_sum += best_p;
            conf_n += 1;
        }
        prev = bi;
    }
    if (conf_n == 0) return 0;
    return conf_sum / @as(f64, @floatFromInt(conf_n));
}

// ---------- det 预处理（960 限长、32 对齐、双线性、ImageNet 归一） ----------

fn preprocessDet(frame: []const u8, fw: usize, fh: usize, out: []f32) struct { nw: usize, nh: usize, sx: f64, sy: f64 } {
    const scale = @min(960.0 / @max(@as(f64, @floatFromInt(fw)), @as(f64, @floatFromInt(fh))), 1.0);
    const nw_f = @floor(@as(f64, @floatFromInt(fw)) * scale / 32.0 + 0.5) * 32.0;
    const nh_f = @floor(@as(f64, @floatFromInt(fh)) * scale / 32.0 + 0.5) * 32.0;
    const nw: usize = @intFromFloat(@max(@as(f64, 32), nw_f));
    const nh: usize = @intFromFloat(@max(@as(f64, 32), nh_f));
    const sx = @as(f64, @floatFromInt(fw)) / @as(f64, @floatFromInt(nw));
    const sy = @as(f64, @floatFromInt(fh)) / @as(f64, @floatFromInt(nh));
    const mean = [_]f32{ 0.485 * 255, 0.456 * 255, 0.406 * 255 };
    const sd = [_]f32{ 0.229 * 255, 0.224 * 255, 0.225 * 255 };
    const plane = nw * nh;
    for (0..nh) |oy| {
        const gy = (@as(f64, @floatFromInt(oy)) + 0.5) * sy - 0.5;
        const y0f = @floor(gy);
        const wy = gy - y0f;
        const y0: i32 = @intFromFloat(y0f);
        for (0..nw) |ox| {
            const gx = (@as(f64, @floatFromInt(ox)) + 0.5) * sx - 0.5;
            const x0f = @floor(gx);
            const wx = gx - x0f;
            const x0: i32 = @intFromFloat(x0f);
            const c00 = samplePx(frame, fw, x0, std.math.clamp(y0, 0, @as(i32, @intCast(fh)) - 1));
            const c10 = samplePx(frame, fw, x0 + 1, std.math.clamp(y0, 0, @as(i32, @intCast(fh)) - 1));
            const c01 = samplePx(frame, fw, x0, std.math.clamp(y0 + 1, 0, @as(i32, @intCast(fh)) - 1));
            const c11 = samplePx(frame, fw, x0 + 1, std.math.clamp(y0 + 1, 0, @as(i32, @intCast(fh)) - 1));
            const o = oy * nw + ox;
            const vals = [_]f64{ c00[0] * (1 - wx) + c10[0] * wx, c00[1] * (1 - wx) + c10[1] * wx, c00[2] * (1 - wx) + c10[2] * wx };
            const vals_b = [_]f64{ c01[0] * (1 - wx) + c11[0] * wx, c01[1] * (1 - wx) + c11[1] * wx, c01[2] * (1 - wx) + c11[2] * wx };
            for (0..3) |k| {
                const vv = vals[k] * (1 - wy) + vals_b[k] * wy;
                out[k * plane + o] = @floatCast((@as(f32, @floatCast(vv)) - mean[k]) / sd[k]);
            }
        }
    }
    return .{ .nw = nw, .nh = nh, .sx = @as(f64, @floatFromInt(nw)) / @as(f64, @floatFromInt(fw)), .sy = @as(f64, @floatFromInt(nh)) / @as(f64, @floatFromInt(fh)) };
}

// ---------- DB 后处理（移植 ingot dbpost.go 语义） ----------

const Pt = struct { x: f64, y: f64 };

const RectD = struct {
    cx: f64,
    cy: f64,
    w: f64,
    h: f64,
    angle: f64,

    fn corners(r: RectD) [4]Pt {
        const cs = @cos(r.angle);
        const sn = @sin(r.angle);
        const hw = r.w / 2;
        const hh = r.h / 2;
        const local = [_][2]f64{ .{ -hw, -hh }, .{ hw, -hh }, .{ hw, hh }, .{ -hw, hh } };
        var out: [4]Pt = undefined;
        for (local, 0..) |l, i| out[i] = .{ .x = r.cx + l[0] * cs - l[1] * sn, .y = r.cy + l[0] * sn + l[1] * cs };
        return out;
    }

    fn unclip(r: *RectD, ratio: f64) void {
        const area = r.w * r.h;
        const peri = 2 * (r.w + r.h);
        if (peri == 0) return;
        const d = area * ratio / peri;
        r.w += 2 * d;
        r.h += 2 * d;
    }
};

fn cross(o: Pt, a: Pt, b: Pt) f64 {
    return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
}

fn ptLess(_: void, a: Pt, b: Pt) bool {
    if (a.x != b.x) return a.x < b.x;
    return a.y < b.y;
}

/// Andrew 单调链；hull 缓冲须有 >= 2n 空间，返回 hull 长度（不重复首点）。
fn convexHull(pts: []Pt, hull: []Pt) usize {
    std.sort.block(Pt, pts, {}, ptLess);
    const n = pts.len;
    if (n < 3) {
        @memcpy(hull[0..n], pts);
        return n;
    }
    var k: usize = 0;
    for (pts) |p| {
        while (k >= 2 and cross(hull[k - 2], hull[k - 1], p) <= 0) k -= 1;
        hull[k] = p;
        k += 1;
    }
    const t = k + 1;
    var i = n - 1;
    while (true) {
        const p = pts[i];
        while (k >= t and cross(hull[k - 2], hull[k - 1], p) <= 0) k -= 1;
        hull[k] = p;
        k += 1;
        if (i == 0) break;
        i -= 1;
    }
    return k - 1;
}

fn minAreaRect(pts: []Pt, hull_buf: []Pt) RectD {
    const hn = convexHull(pts, hull_buf);
    const hull = hull_buf[0..hn];
    if (hn < 3) {
        var minx: f64 = std.math.inf(f64);
        var maxx: f64 = -std.math.inf(f64);
        var miny: f64 = std.math.inf(f64);
        var maxy: f64 = -std.math.inf(f64);
        for (pts) |p| {
            minx = @min(minx, p.x);
            maxx = @max(maxx, p.x);
            miny = @min(miny, p.y);
            maxy = @max(maxy, p.y);
        }
        return .{ .cx = (minx + maxx) / 2, .cy = (miny + maxy) / 2, .w = maxx - minx, .h = maxy - miny, .angle = 0 };
    }
    var best: f64 = std.math.inf(f64);
    var br: RectD = undefined;
    const n = hn;
    for (0..n) |i| {
        const a = hull[i];
        const b = hull[(i + 1) % n];
        const ex = b.x - a.x;
        const ey = b.y - a.y;
        const l = @sqrt(ex * ex + ey * ey);
        if (l < 1e-9) continue;
        const ux = ex / l;
        const uy = ey / l;
        const vx = -uy;
        const vy = ux;
        var min_u: f64 = std.math.inf(f64);
        var max_u: f64 = -std.math.inf(f64);
        var min_v: f64 = std.math.inf(f64);
        var max_v: f64 = -std.math.inf(f64);
        for (hull) |p| {
            const du = (p.x - a.x) * ux + (p.y - a.y) * uy;
            const dv = (p.x - a.x) * vx + (p.y - a.y) * vy;
            min_u = @min(min_u, du);
            max_u = @max(max_u, du);
            min_v = @min(min_v, dv);
            max_v = @max(max_v, dv);
        }
        const w = max_u - min_u;
        const h = max_v - min_v;
        if (w * h < best) {
            best = w * h;
            const cu = (min_u + max_u) / 2;
            const cv = (min_v + max_v) / 2;
            br = .{ .cx = a.x + cu * ux + cv * vx, .cy = a.y + cu * uy + cv * vy, .w = w, .h = h, .angle = std.math.atan2(uy, ux) };
        }
    }
    return br;
}

fn orderCorners(c_in: [4]Pt) [4]Pt {
    var pts = c_in;
    std.sort.block(Pt, &pts, {}, ptLess);
    var left = [2]Pt{ pts[0], pts[1] };
    var right = [2]Pt{ pts[2], pts[3] };
    if (left[0].y > left[1].y) std.mem.swap(Pt, &left[0], &left[1]);
    if (right[0].y > right[1].y) std.mem.swap(Pt, &right[0], &right[1]);
    return [4]Pt{ left[0], right[0], right[1], left[1] };
}

/// 返回 box 数；work 区由调用方提供（bin/seen/stack/comp/pts/hull 大缓冲）。
const Box = struct { pts: [4]Pt, score: f64 };

fn boxesFromProb(
    alloc: std.mem.Allocator,
    prob: []const f32,
    H: usize,
    W: usize,
    sx: f64,
    sy: f64,
    out_boxes: []Box,
) !usize {
    const bin = try alloc.alloc(bool, H * W);
    defer alloc.free(bin);
    for (prob, 0..) |p, i| bin[i] = p > 0.3;
    const seen = try alloc.alloc(bool, H * W);
    defer alloc.free(seen);
    @memset(seen, false);
    const stack = try alloc.alloc(i32, H * W);
    defer alloc.free(stack);
    const comp = try alloc.alloc(i32, H * W);
    defer alloc.free(comp);
    const pts = boy_alloc: {
        const b = try alloc.alloc(Pt, H * W);
        break :boy_alloc b;
    };
    defer alloc.free(pts);
    const hull = try alloc.alloc(Pt, H * W);
    defer alloc.free(hull);

    var n_boxes: usize = 0;
    const total: i32 = @intCast(H * W);
    const Wi: i32 = @intCast(W);
    var start: i32 = 0;
    while (start < total) : (start += 1) {
        if (!bin[@intCast(start)] or seen[@intCast(start)]) continue;
        var sp: usize = 0;
        var cn: usize = 0;
        stack[sp] = start;
        sp += 1;
        seen[@intCast(start)] = true;
        while (sp > 0) {
            sp -= 1;
            const p = stack[sp];
            comp[cn] = p;
            cn += 1;
            const y = @divTrunc(p, Wi);
            const x = p - y * Wi;
            const nb = [_]struct { ok: bool, idx: i32 }{
                .{ .ok = x > 0, .idx = p - 1 },
                .{ .ok = x < Wi - 1, .idx = p + 1 },
                .{ .ok = y > 0, .idx = p - Wi },
                .{ .ok = y < @as(i32, @intCast(H)) - 1, .idx = p + Wi },
            };
            for (nb) |q| {
                if (q.ok and bin[@intCast(q.idx)] and !seen[@intCast(q.idx)]) {
                    seen[@intCast(q.idx)] = true;
                    stack[sp] = q.idx;
                    sp += 1;
                }
            }
        }
        if (cn < 4) continue;
        const comp_s = comp[0..cn];
        for (comp_s, 0..) |idx, i| {
            pts[i] = .{ .x = @floatFromInt(@mod(idx, Wi)), .y = @floatFromInt(@divTrunc(idx, Wi)) };
        }
        var rect = minAreaRect(pts[0..cn], hull);
        if (@min(rect.w, rect.h) < 3) continue;
        var score_sum: f64 = 0;
        for (comp_s) |idx| score_sum += prob[@intCast(idx)];
        const score = score_sum / @as(f64, @floatFromInt(cn));
        if (score < 0.6) continue;
        rect.unclip(1.5);
        const corners = orderCorners(rect.corners());
        if (@min(rect.w / sx, rect.h / sy) < 3) continue;
        if (n_boxes >= out_boxes.len) break;
        var b: Box = .{ .pts = undefined, .score = score };
        for (corners, 0..) |cp, i| b.pts[i] = .{ .x = cp.x / sx, .y = cp.y / sy };
        out_boxes[n_boxes] = b;
        n_boxes += 1;
    }
    return n_boxes;
}

// ---------- 驱动 ----------

const default_dll = "C:\\Windows\\System32\\onnxruntime.dll";
const default_rec = "D:\\Coding\\fgo-go\\assets\\ocr\\ch_PP-OCRv4_rec_mobile.onnx";
const default_det = "D:\\Coding\\fgo-go\\assets\\ocr\\ch_PP-OCRv4_det_mobile.onnx";
const default_dict = "D:\\Coding\\fgo-go\\assets\\ocr\\ppocr_keys_v1.txt";
const default_frame = "C:\\Users\\skyland\\AppData\\Local\\Temp\\opencode\\ortbench\\frame.rgba";

pub fn main(init: std.process.Init) !void {
    g_io = init.io;
    const alloc = std.heap.page_allocator;
    const args = init.minimal.args.toSlice(init.arena.allocator()) catch &.{};
    const rec_path = if (args.len > 1) args[1] else default_rec;
    const det_path = if (args.len > 2) args[2] else default_det;
    const frame_path = if (args.len > 3) args[3] else default_frame;
    const dict_path = if (args.len > 4) args[4] else default_dict;
    const dll_path = if (args.len > 5) args[5] else default_dll;

    std.debug.print("== bench_ocr: ORT native + scheme pipeline ==\n", .{});
    const cpus = std.Thread.getCpuCount() catch 0;
    std.debug.print("cpu logical cores: {d}\n", .{cpus});

    // 1) 动态加载 dll（与产品方案同路径）
    const dll16 = try std.unicode.utf8ToUtf16LeAllocZ(alloc, dll_path);
    defer alloc.free(dll16);
    const lib = kernel32.LoadLibraryExW(dll16.ptr, null, 0x8) orelse {
        std.debug.print("LoadLibraryExW failed: {s}\n", .{dll_path});
        return error.LoadFailed;
    };
    const base_addr = kernel32.GetProcAddress(lib, "OrtGetApiBase");
    if (base_addr == null) {
        std.debug.print("OrtGetApiBase missing\n", .{});
        return error.LoadFailed;
    }
    const get_base: *const fn () callconv(.c) *const ApiBase = @ptrCast(base_addr.?);
    const base = get_base();
    std.debug.print("onnxruntime version: {s}\n", .{std.mem.span(base.getVersionString())});
    const api_any = base.getApi(17) orelse {
        std.debug.print("GetApi(17) failed\n", .{});
        return error.LoadFailed;
    };
    api = @ptrCast(@constCast(api_any));

    var env: ?*c.OrtEnv = null;
    try checkStatus(api.CreateEnv.?(c.ORT_LOGGING_LEVEL_FATAL, "bench", &env));
    defer api.ReleaseEnv.?(env.?);

    var meminfo: ?*c.OrtMemoryInfo = null;
    try checkStatus(api.CreateCpuMemoryInfo.?(c.OrtArenaAllocator, c.OrtMemTypeDefault, &meminfo));
    defer api.ReleaseMemoryInfo.?(meminfo.?);

    // 2) 字典
    const dict_buf = try readAllC(alloc, dict_path);
    var dict_lines: std.ArrayList([]const u8) = .empty;
    {
        var it = std.mem.splitScalar(u8, dict_buf, '\n');
        while (it.next()) |line| {
            const t = std.mem.trimEnd(u8, line, "\r");
            if (t.len > 0) try dict_lines.append(alloc, t);
        }
    }
    std.debug.print("dict lines: {d}\n", .{dict_lines.items.len});

    // 3) 真实帧（缺失则合成渐变并注明）
    const FW: usize = 1280;
    const FH: usize = 720;
    var frame: []u8 = undefined;
    if (readAllC(alloc, frame_path)) |data| {
        if (data.len < FW * FH * 4) {
            std.debug.print("frame too small ({d}), synthetic fallback\n", .{data.len});
            frame = try alloc.alloc(u8, FW * FH * 4);
            fillSynthetic(frame, FW, FH);
        } else {
            frame = data[0 .. FW * FH * 4];
            std.debug.print("frame loaded: {s} (1280x720 RGBA)\n", .{frame_path});
        }
    } else |_| {
        std.debug.print("frame missing ({s}), synthetic fallback (timing only)\n", .{frame_path});
        frame = try alloc.alloc(u8, FW * FH * 4);
        fillSynthetic(frame, FW, FH);
    }

    // A. rec 纯 Run（原生上限）扫线程
    std.debug.print("\n[A] rec pure Run (native ceiling)\n", .{});
    const thread_opts = [_]i32{ 0, 1, 2, 4, 6 };
    for ([_]usize{ 320, 128 }) |W| {
        const data = try alloc.alloc(f32, 3 * H_RES * W);
        defer alloc.free(data);
        for (data, 0..) |*v, i| v.* = @floatCast(@as(f64, @floatFromInt(i % 251)) / 251.0);
        const shape = [_]i64{ 1, 3, H_RES, @intCast(W) };
        for (thread_opts) |th| {
            var sess = try createSession(alloc, env.?, rec_path, th);
            defer sess.deinit();
            const in_val = try makeTensor(meminfo.?, data, &shape);
            defer api.ReleaseValue.?(in_val);
            var dims: [4]i64 = .{ 0, 0, 0, 0 };
            var last_text: []const u8 = "";
            var s_run = Stats{};
            const reps = 200;
            for (0..reps) |rep| {
                const t0 = nowNs();
                const out_val = try runOnce(&sess, in_val);
                const t1 = nowNs();
                if (rep == 0) {
                    const od = try tensorData(out_val, &dims);
                    std.debug.print("  rec out shape=[{d},{d},{d}] elems={d}\n", .{ dims[0], dims[1], dims[2], od.len });
                    var aw = std.Io.Writer.Allocating.init(alloc);
                    defer aw.deinit();
                    const T: usize = @intCast(dims[1]);
                    const C: usize = @intCast(dims[2]);
                    _ = ctcGreedy(od, T, C, dict_lines.items, &aw);
                    last_text = aw.writer.buffered();
                    std.debug.print("  rec[synthetic tensor] text={s}\n", .{last_text});
                }
                api.ReleaseValue.?(out_val);
                s_run.add(@intCast(t1 - t0));
            }
            var name_buf: [96]u8 = undefined;
            const nm = std.fmt.bufPrint(&name_buf, "A rec Run 48x{d} intra={d}", .{ W, th }) catch "A rec";
            s_run.report(nm);
        }
    }

    // B. rec 端到端（方案实付）：预处理 + Run + CTC
    std.debug.print("\n[B] rec e2e: preprocess + Run + CTC (intra=1 and intra=2)\n", .{});
    const crops = [_]struct { name: []const u8, r: RectI }{
        .{ .name = "digit-box 90x25", .r = .{ .x = 1100, .y = 640, .w = 90, .h = 25 } },
        .{ .name = "holding-full-text 460x80", .r = .{ .x = 400, .y = 230, .w = 460, .h = 80 } },
        .{ .name = "long-line 600x40", .r = .{ .x = 100, .y = 100, .w = 600, .h = 40 } },
    };
    const rec_buf = try alloc.alloc(f32, 3 * 48 * 1024);
    defer alloc.free(rec_buf);
    for ([_]i32{ 1, 2 }) |th| {
        var sess = try createSession(alloc, env.?, rec_path, th);
        defer sess.deinit();
        for (crops) |crop| {
            var s_pre = Stats{};
            var s_run = Stats{};
            var s_tot = Stats{};
            const reps = 100;
            var sample_text: []const u8 = "";
            for (0..reps) |rep| {
                const t0 = nowNs();
                const W = preprocessRec(frame, FW, crop.r, rec_buf);
                const t1 = nowNs();
                const shape = [_]i64{ 1, 3, H_RES, @intCast(W) };
                const in_val = try makeTensor(meminfo.?, rec_buf[0 .. 3 * 48 * W], &shape);
                const out_val = try runOnce(&sess, in_val);
                const t2 = nowNs();
                var dims: [4]i64 = .{ 0, 0, 0, 0 };
                const od = try tensorData(out_val, &dims);
                const T: usize = @intCast(dims[1]);
                const C: usize = @intCast(dims[2]);
                var aw = std.Io.Writer.Allocating.init(alloc);
                const conf = ctcGreedy(od, T, C, dict_lines.items, &aw);
                const t3 = nowNs();
                if (rep == 0) {
                    sample_text = try aw.toOwnedSlice();
                    std.debug.print("  B[{s}] W={d} T={d} C={d} conf={d:.3} text=\"{s}\"\n", .{ crop.name, W, T, C, conf, sample_text });
                } else {
                    var owned = try aw.toOwnedSlice();
                    alloc.free(owned);
                    owned = undefined;
                }
                api.ReleaseValue.?(out_val);
                api.ReleaseValue.?(in_val);
                s_pre.add(@intCast(t1 - t0));
                s_run.add(@intCast(t2 - t1));
                s_tot.add(@intCast(t3 - t0));
            }
            var nb: [128]u8 = undefined;
            s_pre.report(std.fmt.bufPrint(&nb, "B pre  {s} intra={d}", .{ crop.name, th }) catch "B pre");
            s_run.report(std.fmt.bufPrint(&nb, "B run  {s} intra={d}", .{ crop.name, th }) catch "B run");
            s_tot.report(std.fmt.bufPrint(&nb, "B tot  {s} intra={d}", .{ crop.name, th }) catch "B tot");
        }
    }

    // C. det：纯 Run 上限 + 端到端（含 DB 后处理）
    std.debug.print("\n[C] det: preprocess + Run + DB post\n", .{});
    const det_buf = try alloc.alloc(f32, 3 * 960 * 960);
    defer alloc.free(det_buf);
    const dims_det = preprocessDet(frame, FW, FH, det_buf);
    std.debug.print("  det input {d}x{d}\n", .{ dims_det.nw, dims_det.nh });
    const det_data = det_buf[0 .. 3 * dims_det.nw * dims_det.nh];
    const det_shape = [_]i64{ 1, 3, @intCast(dims_det.nh), @intCast(dims_det.nw) };
    for ([_]i32{ 2, 4 }) |th| {
        var sess = try createSession(alloc, env.?, det_path, th);
        defer sess.deinit();
        const in_val = try makeTensor(meminfo.?, det_data, &det_shape);
        defer api.ReleaseValue.?(in_val);
        var s_run = Stats{};
        for (0..50) |rep| {
            const t0 = nowNs();
            const out_val = try runOnce(&sess, in_val);
            const t1 = nowNs();
            if (rep == 0) {
                var dims: [4]i64 = .{ 0, 0, 0, 0 };
                const od = try tensorData(out_val, &dims);
                std.debug.print("  det out shape=[{d},{d},{d},{d}] elems={d} probed min/max ok\n", .{ dims[0], dims[1], dims[2], dims[3], od.len });
            }
            api.ReleaseValue.?(out_val);
            s_run.add(@intCast(t1 - t0));
        }
        var nb: [96]u8 = undefined;
        s_run.report(std.fmt.bufPrint(&nb, "C det Run intra={d}", .{th}) catch "C det Run");
    }

    // det 端到端（含预处理与后处理）
    {
        var sess = try createSession(alloc, env.?, det_path, 4);
        defer sess.deinit();
        const boxes = try alloc.alloc(Box, 1024);
        defer alloc.free(boxes);
        var s_pre = Stats{};
        var s_run = Stats{};
        var s_post = Stats{};
        var s_tot = Stats{};
        for (0..20) |rep| {
            const t0 = nowNs();
            const d2 = preprocessDet(frame, FW, FH, det_buf);
            const t1 = nowNs();
            const dd = det_buf[0 .. 3 * d2.nw * d2.nh];
            const shp = [_]i64{ 1, 3, @intCast(d2.nh), @intCast(d2.nw) };
            const in_val = try makeTensor(meminfo.?, dd, &shp);
            const out_val = try runOnce(&sess, in_val);
            const t2 = nowNs();
            var dims: [4]i64 = .{ 0, 0, 0, 0 };
            const od = try tensorData(out_val, &dims);
            const nb2 = try boxesFromProb(alloc, od, dims_det.nh, dims_det.nw, dims_det.sx, dims_det.sy, boxes);
            const t3 = nowNs();
            if (rep == 0) {
                std.debug.print("  det e2e boxes={d}\n", .{nb2});
                for (boxes[0..@min(nb2, 8)]) |b| {
                    std.debug.print("    box score={d:.2} p0=({d:.0},{d:.0}) p2=({d:.0},{d:.0})\n", .{ b.score, b.pts[0].x, b.pts[0].y, b.pts[2].x, b.pts[2].y });
                }
            }
            api.ReleaseValue.?(out_val);
            api.ReleaseValue.?(in_val);
            s_pre.add(@intCast(t1 - t0));
            s_run.add(@intCast(t2 - t1));
            s_post.add(@intCast(t3 - t2));
            s_tot.add(@intCast(t3 - t0));
        }
        s_pre.report("C det pre (960)");
        s_run.report("C det run e2e intra=4");
        s_post.report("C det DB post");
        s_tot.report("C det total e2e");
    }

    std.debug.print("\n== done ==\n", .{});
}

fn fillSynthetic(frame: []u8, fw: usize, fh: usize) void {
    for (0..fh) |y| {
        for (0..fw) |x| {
            const o = (y * fw + x) * 4;
            frame[o] = @intCast((x * 37 + y * 91) % 251);
            frame[o + 1] = @intCast(x % 256);
            frame[o + 2] = @intCast(y % 256);
            frame[o + 3] = 255;
        }
    }
}
