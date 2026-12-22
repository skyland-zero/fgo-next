//! FGO Lua 宿主能力面（H / Act / Svc）与 bootstrap 生成。
//!
//! - 所有函数是 C ABI 回调，由 lua_bridge 在沙箱建立前通过 LuaJIT FFI 绑定为只读表；
//!   脚本看到的是 `H.*`（查询）、`Act.*`（证据绑定动作）、`Svc.*`（服务）。
//! - 点击绝不接受坐标：动作内部校验 frame generation / 识别证据 / 界面状态，失败返回负错误码。
//! - 查询复用现有 detect / detect_interlude 实现与 Context 的帧缓存，不复制识别逻辑。

const std = @import("std");
const fgo = @import("neo_fgo");
const app_paths = fgo.app_paths;
const context = fgo.context;
const vision = fgo.vision;
const detect_mod = @import("detect.zig");
const il_mod = @import("detect_interlude.zig");
const keys = @import("keys.zig");
const tables_mod = @import("tables.zig");
const battlemeta_mod = @import("battlemeta.zig");
const team_mod = @import("team.zig");
const mystic_code_mod = @import("mystic_code.zig");
const support_mod = @import("support.zig");
const presets_mod = @import("presets.zig");
const battle_directive = @import("battle_directive.zig");
const formation_presets_mod = @import("formation_presets.zig");

pub const api_version: u32 = 1;
pub const evidence_capacity: usize = 48;

/// 动作/校验错误码（Lua 侧与文档共用）。
pub const code = struct {
    pub const ok: i32 = 0;
    /// 证据/token 缺失、过期、已使用或帧已变化。
    pub const no_evidence: i32 = -1;
    /// 当前界面/前置状态不满足。
    pub const bad_state: i32 = -2;
    /// 参数越界。
    pub const bad_arg: i32 = -3;
    /// 设备动作失败（无设备/通信失败）。
    pub const io_failed: i32 = -4;
    /// RPC 结果超出宿主缓冲区。
    pub const result_too_large: i32 = -5;
};

const Rect = vision.Rect;

const Evidence = struct {
    valid: bool = false,
    token: u64 = 0,
    frame_gen: u64 = 0,
    rect: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 },
};

const SnapshotSlot = struct {
    id: u64 = 0,
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,
    pix: ?[]u8 = null,
};

pub const MetaCaps = struct {
    data: []const []const u8 = &.{},
    templates: []const []const u8 = &.{},
    native_tasks: []const []const u8 = &.{},
    ocr: bool = false,
};

pub const Host = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    ctx: *context.Context,
    detect: ?detect_mod.Detect = null,
    evidence: [evidence_capacity]Evidence = @splat(.{}),
    next_token: u64 = 1,
    enemy_grid_ready: bool = false,
    boot: []u8 = &.{},
    owns_boot: bool = false,
    /// 任务能力（来自 DTO：data 文件名、模板前缀、原生任务白名单、OCR 开关）。
    caps: MetaCaps = .{},
    data_files: [][]u8 = &.{},
    template_prefixes: [][]u8 = &.{},
    native_tasks: [][]u8 = &.{},
    ocr_allowed: bool = false,
    snapshots: [8]SnapshotSlot = @splat(.{}),
    snap_next: usize = 0,
    snap_seq: u64 = 1,
    /// 换人顺序状态（RPC Act 语义校验：先点换人技能，再选两个槽位，最后确认）。
    order_change_pending: bool = false,
    order_change_slots: u8 = 0,
    /// 宿主 RPC `__result` 通道发布的结果 JSON（只读查询类入口使用）。
    result_buf: ?[]u8 = null,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, ctx: *context.Context, caps: MetaCaps) !*Host {
        const self = try allocator.create(Host);
        self.* = .{ .allocator = allocator, .io = io, .ctx = ctx, .caps = .{
            .data = &.{},
            .templates = &.{},
            .native_tasks = &.{},
            .ocr = caps.ocr,
        } };
        errdefer allocator.destroy(self);
        self.boot = try buildBootstrap(allocator);
        self.owns_boot = true;
        self.ocr_allowed = caps.ocr;
        self.data_files = try dupList(allocator, caps.data);
        errdefer freeList(allocator, &self.data_files);
        self.template_prefixes = try dupList(allocator, caps.templates);
        errdefer freeList(allocator, &self.template_prefixes);
        self.native_tasks = try dupList(allocator, caps.native_tasks);
        return self;
    }

    fn dupList(allocator: std.mem.Allocator, src: []const []const u8) ![][]u8 {
        if (src.len == 0) return &.{};
        const list = try allocator.alloc([]u8, src.len);
        for (src, 0..) |name, i| list[i] = try allocator.dupe(u8, name);
        return list;
    }

    fn freeList(allocator: std.mem.Allocator, list: *[][]u8) void {
        for (list.*) |name| allocator.free(name);
        if (list.*.len > 0) allocator.free(list.*);
        list.* = &.{};
    }

    pub fn publishedResult(self: *const Host) ?[]const u8 {
        return self.result_buf;
    }

    pub fn deinit(self: *Host) void {
        if (self.detect) |*d| d.deinit();
        if (self.result_buf) |buf| self.allocator.free(buf);
        self.result_buf = null;
        if (self.owns_boot and self.boot.len > 0) self.allocator.free(self.boot);
        freeList(self.allocator, &self.data_files);
        freeList(self.allocator, &self.template_prefixes);
        freeList(self.allocator, &self.native_tasks);
        for (&self.snapshots) |*slot| {
            if (slot.pix) |p| self.allocator.free(p);
            slot.* = .{};
        }
        const alloc = self.allocator;
        alloc.destroy(self);
    }

    fn templateAllowed(self: *const Host, name: []const u8) bool {
        if (self.template_prefixes.len == 0) return false;
        for (self.template_prefixes) |prefix| {
            if (prefix.len == 0) return true;
            if (std.mem.startsWith(u8, name, prefix)) return true;
        }
        return false;
    }

    fn nativeAllowed(self: *const Host, task_id: []const u8) bool {
        for (self.native_tasks) |t| {
            if (std.mem.eql(u8, t, task_id)) return true;
        }
        return false;
    }

    fn dataAllowed(self: *const Host, name: []const u8) bool {
        if (name.len == 0 or name.len > 128) return false;
        for (self.data_files) |d| {
            if (std.mem.eql(u8, d, name)) return true;
        }
        return false;
    }

    fn readDataFile(self: *Host, name: []const u8) !?[]u8 {
        if (!self.dataAllowed(name)) return error.DataNotAllowed;
        const path = app_paths.dataPathAlloc(self.io, self.allocator, name) catch return error.DataReadFailed;
        defer self.allocator.free(path);
        const data = std.Io.Dir.cwd().readFileAlloc(self.io, path, self.allocator, .limited(1_048_576)) catch |err| switch (err) {
            error.FileNotFound => return null,
            else => return error.DataReadFailed,
        };
        return data;
    }

    fn writeDataFile(self: *Host, name: []const u8, content: []const u8) !void {
        if (!self.dataAllowed(name)) return error.DataNotAllowed;
        if (content.len > 1_048_576) return error.DataWriteFailed;
        const path = app_paths.dataPathAlloc(self.io, self.allocator, name) catch return error.DataWriteFailed;
        defer self.allocator.free(path);
        if (std.fs.path.dirname(path)) |dir_path| {
            std.Io.Dir.cwd().createDirPath(self.io, dir_path) catch {};
        }
        const tmp = std.fmt.allocPrint(self.allocator, "{s}.tmp", .{path}) catch return error.DataWriteFailed;
        defer self.allocator.free(tmp);
        var file = std.Io.Dir.cwd().createFile(self.io, tmp, .{}) catch return error.DataWriteFailed;
        file.writeStreamingAll(self.io, content) catch {
            file.close(self.io);
            return error.DataWriteFailed;
        };
        file.close(self.io);
        const cwd = std.Io.Dir.cwd();
        cwd.rename(tmp, cwd, path, self.io) catch return error.DataWriteFailed;
    }

    pub fn bootstrap(self: *const Host) []const u8 {
        return self.boot;
    }

    fn detectPtr(self: *Host) *detect_mod.Detect {
        if (self.detect == null) self.detect = detect_mod.Detect.init(self.ctx);
        return &self.detect.?;
    }

    fn registerHit(self: *Host, rect: Rect) f64 {
        const idx: usize = @intCast((self.next_token - 1) % evidence_capacity);
        const tok = self.next_token;
        self.next_token += 1;
        self.evidence[idx] = .{
            .valid = true,
            .token = tok,
            .frame_gen = self.ctx.frameGeneration(),
            .rect = rect,
        };
        return @floatFromInt(tok);
    }

    fn findEvidence(self: *Host, tok: u64) ?*Evidence {
        for (&self.evidence) |*e| {
            if (e.valid and e.token == tok) return e;
        }
        return null;
    }

    fn tapRect(self: *Host, rect: Rect) i32 {
        const cx = rect.x + @divTrunc(rect.w, 2);
        const cy = rect.y + @divTrunc(rect.h, 2);
        const n = vision.toNormalized(cx, cy);
        self.ctx.tap(n.x, n.y) catch return code.io_failed;
        return code.ok;
    }

    fn resolveThreshold(self: *Host, name: []const u8, threshold: f64) !f64 {
        if (threshold > 0) return threshold;
        const store = self.ctx.deps.templates orelse return error.TemplateStoreUnavailable;
        const meta_thr = store.metaThreshold(name) catch |err| switch (err) {
            error.InvalidMeta => return error.InvalidTemplateMeta,
            error.OutOfMemory => return error.OutOfMemory,
        };
        return meta_thr orelse error.MissingTemplateThreshold;
    }

    fn avgColorRoi(self: *Host, region: Rect) !struct { r: f64, g: f64, b: f64 } {
        const img = self.ctx.frame() orelse return error.NoFrame;
        const x0 = @max(0, region.x);
        const y0 = @max(0, region.y);
        const x1 = @min(@as(i32, @intCast(img.width)), region.x + region.w);
        const y1 = @min(@as(i32, @intCast(img.height)), region.y + region.h);
        if (x1 <= x0 or y1 <= y0) return .{ .r = 0, .g = 0, .b = 0 };
        var sum = [3]u64{ 0, 0, 0 };
        const count: u64 = @as(u64, @intCast(x1 - x0)) * @as(u64, @intCast(y1 - y0));
        var y: i32 = y0;
        while (y < y1) : (y += 1) {
            const row = @as(usize, @intCast(y)) * @as(usize, img.width);
            var x: i32 = x0;
            while (x < x1) : (x += 1) {
                const i = (row + @as(usize, @intCast(x))) * 4;
                sum[0] += img.pix[i];
                sum[1] += img.pix[i + 1];
                sum[2] += img.pix[i + 2];
            }
        }
        return .{ .r = @floatFromInt(sum[0] / count), .g = @floatFromInt(sum[1] / count), .b = @floatFromInt(sum[2] / count) };
    }

    fn countPixelsRoi(self: *Host, region: Rect, min_r: i32, min_g: i32, min_b: i32) !u64 {
        if (min_r < 0 or min_r > 255 or min_g < 0 or min_g > 255 or min_b < 0 or min_b > 255) return error.InvalidColorThreshold;
        const img = self.ctx.frame() orelse return error.NoFrame;
        const mr: u8 = @intCast(min_r);
        const mg: u8 = @intCast(min_g);
        const mb: u8 = @intCast(min_b);
        const x0 = @max(0, region.x);
        const y0 = @max(0, region.y);
        const x1 = @min(@as(i32, @intCast(img.width)), region.x + region.w);
        const y1 = @min(@as(i32, @intCast(img.height)), region.y + region.h);
        var count: u64 = 0;
        var y: i32 = y0;
        while (y < y1) : (y += 1) {
            const row = @as(usize, @intCast(y)) * @as(usize, img.width);
            var x: i32 = x0;
            while (x < x1) : (x += 1) {
                const i = (row + @as(usize, @intCast(x))) * 4;
                if (img.pix[i] >= mr and img.pix[i + 1] >= mg and img.pix[i + 2] >= mb) count += 1;
            }
        }
        return count;
    }

    fn snapshotRoi(self: *Host, region: Rect) !u64 {
        const img = self.ctx.frame() orelse return error.NoFrame;
        if (region.x + region.w > @as(i32, @intCast(img.width)) or region.y + region.h > @as(i32, @intCast(img.height))) return error.InvalidRoi;
        const w: usize = @intCast(region.w);
        const h: usize = @intCast(region.h);
        const need = w * h * 3;
        const slot = &self.snapshots[self.snap_next];
        self.snap_next = (self.snap_next + 1) % self.snapshots.len;
        var buf: []u8 = undefined;
        if (slot.pix) |old| {
            if (old.len == need) {
                buf = old;
            } else {
                const fresh = try self.allocator.alloc(u8, need);
                self.allocator.free(old);
                buf = fresh;
            }
        } else {
            buf = try self.allocator.alloc(u8, need);
        }
        var y: usize = 0;
        while (y < h) : (y += 1) {
            const src_row = ((@as(usize, @intCast(region.y)) + y) * @as(usize, img.width) + @as(usize, @intCast(region.x))) * 4;
            const dst_row = y * w * 3;
            var x: usize = 0;
            while (x < w) : (x += 1) {
                const si = src_row + x * 4;
                const di = dst_row + x * 3;
                buf[di] = img.pix[si];
                buf[di + 1] = img.pix[si + 1];
                buf[di + 2] = img.pix[si + 2];
            }
        }
        const id = self.snap_seq;
        self.snap_seq += 1;
        slot.* = .{ .id = id, .x = region.x, .y = region.y, .w = region.w, .h = region.h, .pix = buf };
        return id;
    }

    fn diffRatioRoi(self: *Host, snap_id: u64, region: Rect) !f64 {
        var found: ?*SnapshotSlot = null;
        for (&self.snapshots) |*slot| {
            if (slot.pix != null and slot.id == snap_id) {
                found = slot;
                break;
            }
        }
        const slot = found orelse return error.InvalidSnapshot;
        if (region.w != slot.w or region.h != slot.h) return error.InvalidRoi;
        const img = self.ctx.frame() orelse return error.NoFrame;
        if (region.x + region.w > @as(i32, @intCast(img.width)) or region.y + region.h > @as(i32, @intCast(img.height))) return error.InvalidRoi;
        const snap_pix = slot.pix.?;
        const w: usize = @intCast(region.w);
        const h: usize = @intCast(region.h);
        var diff: u64 = 0;
        var y: usize = 0;
        while (y < h) : (y += 1) {
            const cur_row = ((@as(usize, @intCast(region.y)) + y) * @as(usize, img.width) + @as(usize, @intCast(region.x))) * 4;
            const snap_row = y * w * 3;
            var x: usize = 0;
            while (x < w) : (x += 1) {
                const ci = cur_row + x * 4;
                const si = snap_row + x * 3;
                const dr = absDiff(img.pix[ci], snap_pix[si]);
                const dg = absDiff(img.pix[ci + 1], snap_pix[si + 1]);
                const db = absDiff(img.pix[ci + 2], snap_pix[si + 2]);
                if (@max(dr, @max(dg, db)) > 24) diff += 1;
            }
        }
        const total = w * h;
        if (total == 0) return 0;
        return @as(f64, @floatFromInt(diff)) / @as(f64, @floatFromInt(total));
    }

    fn absDiff(a: u8, b: u8) u32 {
        return if (a >= b) @as(u32, a - b) else @as(u32, b - a);
    }
};

fn hostOf(ptr: ?*anyopaque) ?*Host {
    const p = ptr orelse return null;
    return @ptrCast(@alignCast(p));
}

fn rectFromPoint(x: i32, y: i32) Rect {
    return .{ .x = x - 1, .y = y - 1, .w = 2, .h = 2 };
}

/// callNative 识别命中注册：返回的证据 token 可直接交给 Act.tap_detected。
fn luaNativeHitAdapter(ptr: *anyopaque, name: []const u8, score: f64, x: i32, y: i32, w: i32, h: i32) ?u64 {
    _ = score;
    if (name.len == 0 or name.len > 127) return null;
    const hst: *Host = @ptrCast(@alignCast(ptr));
    const cw = @max(1, w);
    const ch = @max(1, h);
    const rect = Rect{ .x = x - @divTrunc(cw, 2), .y = y - @divTrunc(ch, 2), .w = cw, .h = ch };
    const tok = hst.registerHit(rect);
    return @intFromFloat(tok);
}

// --------------------------------------------------------------------------
// H queries
// --------------------------------------------------------------------------

fn hIsTurnBegin(ptr: ?*anyopaque) callconv(.c) i32 {
    const h = hostOf(ptr) orelse return 0;
    return if (h.detectPtr().isTurnBegin()) 1 else 0;
}
fn hIsBattleFinished(ptr: ?*anyopaque) callconv(.c) i32 {
    const h = hostOf(ptr) orelse return 0;
    return if (h.detectPtr().isBattleFinished()) 1 else 0;
}
fn hIsBattleResult(ptr: ?*anyopaque) callconv(.c) i32 {
    const h = hostOf(ptr) orelse return 0;
    return if (h.detectPtr().isBattleResult()) 1 else 0;
}
fn hIsBattleDefeated(ptr: ?*anyopaque) callconv(.c) i32 {
    const h = hostOf(ptr) orelse return 0;
    return if (h.detectPtr().isBattleDefeated()) 1 else 0;
}
fn hAreCommandCardsVisible(ptr: ?*anyopaque) callconv(.c) i32 {
    const h = hostOf(ptr) orelse return 0;
    return if (h.detectPtr().areCommandCardsVisible()) 1 else 0;
}
fn hGetStage(ptr: ?*anyopaque) callconv(.c) f64 {
    const h = hostOf(ptr) orelse return -1;
    return @floatFromInt(h.detectPtr().getStage());
}
fn hGetStageTotal(ptr: ?*anyopaque) callconv(.c) f64 {
    const h = hostOf(ptr) orelse return -1;
    return @floatFromInt(h.detectPtr().getStageTotal());
}
fn hGetEnemyHp(ptr: ?*anyopaque, pos: i32) callconv(.c) f64 {
    const h = hostOf(ptr) orelse return 0;
    if (pos < 0 or pos >= 6) return 0;
    const d = h.detectPtr();
    if (!h.enemy_grid_ready) {
        _ = d.setupEnemyGrid();
        h.enemy_grid_ready = true;
    }
    return @floatFromInt(d.getEnemyHp(@intCast(pos)));
}
fn hGetFieldServantHp(ptr: ?*anyopaque, pos: i32) callconv(.c) f64 {
    const h = hostOf(ptr) orelse return 0;
    if (pos < 0 or pos >= 3) return 0;
    return @floatFromInt(h.detectPtr().getFieldServantHp(@intCast(pos)));
}
fn hFindBack(ptr: ?*anyopaque) callconv(.c) f64 {
    const h = hostOf(ptr) orelse return 0;
    const hit = il_mod.findBack(h.ctx);
    if (!hit.found) return 0;
    return h.registerHit(rectFromPoint(hit.x, hit.y));
}
fn hFindConfirmYes(ptr: ?*anyopaque) callconv(.c) f64 {
    const h = hostOf(ptr) orelse return 0;
    const hit = il_mod.findConfirmYes(h.ctx) orelse return 0;
    return h.registerHit(rectFromPoint(hit.x, hit.y));
}
fn hFindSkillModalClose(ptr: ?*anyopaque) callconv(.c) f64 {
    const h = hostOf(ptr) orelse return 0;
    const p = h.detectPtr().findSkillModalClose() orelse return 0;
    return h.registerHit(rectFromPoint(p.x, p.y));
}
fn hFindBattleMenuClose(ptr: ?*anyopaque) callconv(.c) f64 {
    const h = hostOf(ptr) orelse return 0;
    const p = h.detectPtr().findBattleMenuClose() orelse return 0;
    return h.registerHit(rectFromPoint(p.x, p.y));
}

// --------------------------------------------------------------------------
// Act evidence-bound actions
// --------------------------------------------------------------------------

fn actTapDetected(ptr: ?*anyopaque, tok_f: f64) callconv(.c) i32 {
    const h = hostOf(ptr) orelse return code.no_evidence;
    if (!(tok_f > 0) or tok_f > 9007199254740992.0 or @floor(tok_f) != tok_f) return code.bad_arg;
    const tok: u64 = @intFromFloat(tok_f);
    const ev = h.findEvidence(tok) orelse return code.no_evidence;
    const cur_gen = h.ctx.frameGeneration();
    const rect = ev.rect;
    if (ev.frame_gen != cur_gen or ev.frame_gen == 0 or h.ctx.frame() == null) {
        ev.valid = false;
        return code.no_evidence;
    }
    // One-shot: consume before executing so retries must re-detect.
    ev.valid = false;
    return h.tapRect(rect);
}

fn actTapCard(ptr: ?*anyopaque, idx: i32) callconv(.c) i32 {
    const h = hostOf(ptr) orelse return code.bad_state;
    if (idx < 0 or idx >= 5) return code.bad_arg;
    if (!h.detectPtr().areCommandCardsVisible()) return code.bad_state;
    return h.tapRect(keys.cardRect(@intCast(idx)));
}

fn actTapAttack(ptr: ?*anyopaque) callconv(.c) i32 {
    const h = hostOf(ptr) orelse return code.bad_state;
    if (!h.detectPtr().areCommandCardsVisible()) return code.bad_state;
    return h.tapRect(keys.attackRect());
}

// --------------------------------------------------------------------------
// Svc helpers
// --------------------------------------------------------------------------

fn svcCancelled(ptr: ?*anyopaque) callconv(.c) i32 {
    const h = hostOf(ptr) orelse return 1;
    return if (h.ctx.isCancelled()) 1 else 0;
}
fn svcSleep(ptr: ?*anyopaque, ms: i32) callconv(.c) i32 {
    const h = hostOf(ptr) orelse return code.io_failed;
    if (ms < 0 or ms > 600_000) return code.bad_arg;
    const cancelled = h.ctx.sleepMs(@intCast(ms));
    return if (cancelled) code.bad_state else code.ok;
}
fn svcNowMs(ptr: ?*anyopaque) callconv(.c) f64 {
    const h = hostOf(ptr) orelse return 0;
    return @floatFromInt(h.ctx.monoMs());
}

// --------------------------------------------------------------------------
// Host RPC（编排级查询；低频，JSON 交换；高频战斗查询后续走专用 lane）
// --------------------------------------------------------------------------

fn jsonErr(out: *std.ArrayList(u8), alloc: std.mem.Allocator, msg: []const u8) void {
    out.clearRetainingCapacity();
    out.appendSlice(alloc, "{\"ok\":false,\"error\":\"") catch return;
    for (msg) |c| {
        if (c == '"' or c == '\\') out.append(alloc, '\\') catch return;
        if (c < 32) {
            out.appendSlice(alloc, " ") catch return;
        } else {
            out.append(alloc, c) catch return;
        }
    }
    out.appendSlice(alloc, "\"}\n") catch return;
}

fn jsonEscapeString(alloc: std.mem.Allocator, out: *std.ArrayList(u8), val: []const u8) !void {
    try out.append(alloc, '"');
    for (val) |c| {
        switch (c) {
            '"' => try out.appendSlice(alloc, "\\\""),
            '\\' => try out.appendSlice(alloc, "\\\\"),
            '\n' => try out.appendSlice(alloc, "\\n"),
            '\r' => try out.appendSlice(alloc, "\\r"),
            '\t' => try out.appendSlice(alloc, "\\t"),
            else => {
                if (c < 32) {
                    try out.append(alloc, ' ');
                } else try out.append(alloc, c);
            },
        }
    }
    try out.append(alloc, '"');
}

fn jsonStringField(alloc: std.mem.Allocator, out: *std.ArrayList(u8), key: []const u8, val: []const u8) !void {
    try out.append(alloc, '"');
    try out.appendSlice(alloc, key);
    try out.appendSlice(alloc, "\":");
    try jsonEscapeString(alloc, out, val);
}

fn objGet(alloc: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8) !std.json.Value {
    _ = alloc;
    return obj.get(key) orelse return error.MissingField;
}
fn objGetString(alloc: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8) ![]const u8 {
    const v = try objGet(alloc, obj, key);
    if (v != .string) return error.BadType;
    return v.string;
}
fn objGetInt(alloc: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8, default: ?i64) !i64 {
    _ = alloc;
    const v = obj.get(key) orelse {
        if (default) |d| return d;
        return error.MissingField;
    };
    return switch (v) {
        .integer => |n| n,
        .float => |f| @intFromFloat(f),
        else => error.BadType,
    };
}
fn objGetFloat(alloc: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8, default: ?f64) !f64 {
    _ = alloc;
    const v = obj.get(key) orelse {
        if (default) |d| return d;
        return error.MissingField;
    };
    return switch (v) {
        .integer => |n| @floatFromInt(n),
        .float => |f| f,
        else => error.BadType,
    };
}

// --------------------------------------------------------------------------
// 战斗 Lua 宿主查询与服务（统一经 H.rpc JSON lane；结果统一 {"ok":true,"v":...}）
// --------------------------------------------------------------------------

fn objGetBool(alloc: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8, default: ?bool) !bool {
    _ = alloc;
    const v = obj.get(key) orelse {
        if (default) |d| return d;
        return error.MissingField;
    };
    if (v != .bool) return error.BadType;
    return v.bool;
}

fn readIntArrayN(arena: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8, comptime N: usize, out: *[N]i32) !void {
    const v = obj.get(key) orelse return error.MissingField;
    if (v != .array) return error.BadType;
    if (v.array.items.len != N) return error.BadType;
    for (v.array.items, 0..) |it, i| {
        const n: i64 = switch (it) {
            .integer => |x| x,
            .float => |f| @intFromFloat(f),
            else => return error.BadType,
        };
        if (n < std.math.minInt(i32) or n > std.math.maxInt(i32)) return error.BadType;
        out[i] = @intCast(n);
    }
    _ = arena;
}

fn readBoolArrayN(obj: std.json.ObjectMap, key: []const u8, comptime N: usize, out: *[N]bool) !void {
    const v = obj.get(key) orelse return error.MissingField;
    if (v != .array) return error.BadType;
    if (v.array.items.len != N) return error.BadType;
    for (v.array.items, 0..) |it, i| {
        if (it != .bool) return error.BadType;
        out[i] = it.bool;
    }
}

fn readIntList(arena: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8, out: []i32) !usize {
    const v = obj.get(key) orelse return error.MissingField;
    if (v != .array) return error.BadType;
    if (v.array.items.len > out.len) return error.BadType;
    for (v.array.items, 0..) |it, i| {
        const n: i64 = switch (it) {
            .integer => |x| x,
            .float => |f| @intFromFloat(f),
            else => return error.BadType,
        };
        if (n < std.math.minInt(i32) or n > std.math.maxInt(i32)) return error.BadType;
        out[i] = @intCast(n);
    }
    _ = arena;
    return v.array.items.len;
}

fn jsonVBegin(arena: std.mem.Allocator, out: *std.ArrayList(u8)) !void {
    try out.appendSlice(arena, "{\"ok\":true,\"v\":");
}
fn jsonVEnd(arena: std.mem.Allocator, out: *std.ArrayList(u8)) !void {
    try out.appendSlice(arena, "}");
}
fn appendBool(arena: std.mem.Allocator, out: *std.ArrayList(u8), b: bool) !void {
    try out.appendSlice(arena, if (b) "true" else "false");
}
fn appendNum(arena: std.mem.Allocator, out: *std.ArrayList(u8), v: anytype) !void {
    try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{v}));
}
fn appendIntArray(arena: std.mem.Allocator, out: *std.ArrayList(u8), items: anytype) !void {
    try out.appendSlice(arena, "[");
    for (items, 0..) |it, i| {
        if (i > 0) try out.appendSlice(arena, ",");
        try appendNum(arena, out, it);
    }
    try out.appendSlice(arena, "]");
}
fn appendBoolArray(arena: std.mem.Allocator, out: *std.ArrayList(u8), items: anytype) !void {
    try out.appendSlice(arena, "[");
    for (items, 0..) |it, i| {
        if (i > 0) try out.appendSlice(arena, ",");
        try appendBool(arena, out, it);
    }
    try out.appendSlice(arena, "]");
}

fn teamCacheMaybe(h: *Host) ?*team_mod.TeamProfile {
    if (h.ctx.user_data == null) return null;
    return team_mod.cache(h.ctx);
}

fn appendTeamJson(arena: std.mem.Allocator, out: *std.ArrayList(u8), tc: *const team_mod.TeamProfile) !void {
    try out.appendSlice(arena, "{\"valid\":");
    try appendBool(arena, out, tc.valid);
    try out.appendSlice(arena, ",\"from_battle\":");
    try appendBool(arena, out, tc.from_battle);
    try out.appendSlice(arena, ",\"team_index\":");
    try appendNum(arena, out, tc.team_index);
    try out.appendSlice(arena, ",\"primary_color\":");
    try appendNum(arena, out, tc.primary_color);
    try out.appendSlice(arena, ",\"servant_ids\":");
    try appendIntArray(arena, out, tc.servant_ids);
    try out.appendSlice(arena, ",\"servant_classes\":");
    try appendIntArray(arena, out, tc.servant_classes);
    try out.appendSlice(arena, ",\"support_slot\":");
    try appendNum(arena, out, tc.support_slot);
    try out.appendSlice(arena, ",\"dps_count\":");
    try appendNum(arena, out, tc.dps_count);
    try out.appendSlice(arena, ",\"meta_support_count\":");
    try appendNum(arena, out, tc.meta_support_count);
    try out.appendSlice(arena, ",\"buster_weight\":");
    try appendNum(arena, out, tc.buster_weight);
    try out.appendSlice(arena, ",\"arts_weight\":");
    try appendNum(arena, out, tc.arts_weight);
    try out.appendSlice(arena, ",\"quick_weight\":");
    try appendNum(arena, out, tc.quick_weight);
    try out.appendSlice(arena, ",\"enemy_class\":");
    try appendNum(arena, out, tc.enemy_class);
    try out.appendSlice(arena, ",\"need\":\"");
    try out.appendSlice(arena, @tagName(tc.need));
    try out.appendSlice(arena, "\",\"battle_settings_ok\":");
    try appendBool(arena, out, tc.battle_settings_ok);
    try out.appendSlice(arena, ",\"forced_npc\":");
    try appendBool(arena, out, tc.forced_npc);
    try out.appendSlice(arena, ",\"servant_np_lvs\":");
    try appendIntArray(arena, out, tc.servant_np_lvs);
    try out.appendSlice(arena, ",\"servant_skill_lvs\":[");
    for (tc.servant_skill_lvs, 0..) |row, i| {
        if (i > 0) try out.appendSlice(arena, ",");
        try appendIntArray(arena, out, row);
    }
    try out.appendSlice(arena, "],\"support_np_lv\":");
    try appendNum(arena, out, tc.support_np_lv);
    try out.appendSlice(arena, ",\"support_skills_ten\":");
    try appendNum(arena, out, tc.support_skills_ten);
    try out.appendSlice(arena, ",\"mystic_code_id\":");
    try appendNum(arena, out, tc.mystic_code_id);
    try out.appendSlice(arena, ",\"formation_slot\":");
    try appendNum(arena, out, tc.formation_slot);
    try out.appendSlice(arena, ",\"expected_mystic_code_id\":");
    try appendNum(arena, out, tc.expected_mystic_code_id);
    try out.appendSlice(arena, ",\"swap_prefer_support_id\":");
    try appendNum(arena, out, tc.swap_prefer_support_id);
    try out.appendSlice(arena, ",\"swap_min_stage\":");
    try appendNum(arena, out, tc.swap_min_stage);
    try out.appendSlice(arena, "}");
}

fn needFromName(name: []const u8) ?team_mod.TeamNeed {
    if (std.mem.eql(u8, name, "auto")) return .auto;
    if (std.mem.eql(u8, name, "buster_support")) return .buster_support;
    if (std.mem.eql(u8, name, "arts_support")) return .arts_support;
    if (std.mem.eql(u8, name, "quick_support")) return .quick_support;
    if (std.mem.eql(u8, name, "dps")) return .dps;
    return null;
}

fn clampI32(n: i64, lo: i64, hi: i64) !i32 {
    if (n < lo or n > hi) return error.BadType;
    return @intCast(n);
}

fn applyTeamPatch(h: *Host, obj: std.json.ObjectMap, arena: std.mem.Allocator) !void {
    const tc = teamCacheMaybe(h) orelse return error.TeamStateUnavailable;
    if (obj.get("valid")) |v| {
        if (v != .bool) return error.BadType;
        tc.valid = v.bool;
    }
    if (obj.get("from_battle")) |v| {
        if (v != .bool) return error.BadType;
        tc.from_battle = v.bool;
    }
    if (obj.get("battle_settings_ok")) |v| {
        if (v != .bool) return error.BadType;
        tc.battle_settings_ok = v.bool;
    }
    if (obj.get("forced_npc")) |v| {
        if (v != .bool) return error.BadType;
        tc.forced_npc = v.bool;
    }
    if (obj.get("team_index")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.team_index = try clampI32(n, -1, 99);
    }
    if (obj.get("primary_color")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.primary_color = @intCast(try clampI32(n, -1, 2));
    }
    if (obj.get("support_slot")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.support_slot = @intCast(try clampI32(n, -1, 5));
    }
    if (obj.get("dps_count")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.dps_count = @intCast(try clampI32(n, 0, 6));
    }
    if (obj.get("meta_support_count")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.meta_support_count = @intCast(try clampI32(n, 0, 6));
    }
    if (obj.get("buster_weight")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.buster_weight = @intCast(try clampI32(n, 0, 65535));
    }
    if (obj.get("arts_weight")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.arts_weight = @intCast(try clampI32(n, 0, 65535));
    }
    if (obj.get("quick_weight")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.quick_weight = @intCast(try clampI32(n, 0, 65535));
    }
    if (obj.get("enemy_class")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.enemy_class = try clampI32(n, -1, 99);
    }
    if (obj.get("need")) |v| {
        if (v != .string) return error.BadType;
        tc.need = needFromName(v.string) orelse return error.BadType;
    }
    if (obj.get("support_np_lv")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.support_np_lv = @intCast(try clampI32(n, 0, 5));
    }
    if (obj.get("support_skills_ten")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.support_skills_ten = @intCast(try clampI32(n, 0, 3));
    }
    if (obj.get("mystic_code_id")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.mystic_code_id = try clampI32(n, 0, 99999);
    }
    if (obj.get("formation_slot")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.formation_slot = @intCast(try clampI32(n, 0, 10));
    }
    if (obj.get("expected_mystic_code_id")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.expected_mystic_code_id = try clampI32(n, 0, 99999);
    }
    if (obj.get("swap_prefer_support_id")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.swap_prefer_support_id = try clampI32(n, 0, 99999);
    }
    if (obj.get("swap_min_stage")) |v| {
        const n: i64 = switch (v) { .integer => |x| x, else => return error.BadType };
        tc.swap_min_stage = n;
    }
    if (obj.get("servant_ids")) |_| {
        var arr: [6]i32 = undefined;
        try readIntArrayN(arena, obj, "servant_ids", 6, &arr);
        tc.servant_ids = arr;
    }
    if (obj.get("servant_classes")) |_| {
        var arr: [6]i32 = undefined;
        try readIntArrayN(arena, obj, "servant_classes", 6, &arr);
        tc.servant_classes = arr;
    }
    if (obj.get("servant_np_lvs")) |_| {
        var arr: [6]i32 = undefined;
        try readIntArrayN(arena, obj, "servant_np_lvs", 6, &arr);
        for (arr, 0..) |x, i| {
            if (x < 0 or x > 5) return error.BadType;
            tc.servant_np_lvs[i] = @intCast(x);
        }
    }
    if (obj.get("servant_skill_lvs")) |v| {
        if (v != .array or v.array.items.len != 6) return error.BadType;
        for (v.array.items, 0..) |row_v, i| {
            if (row_v != .array or row_v.array.items.len != 3) return error.BadType;
            for (row_v.array.items, 0..) |it, j| {
                const n: i64 = switch (it) { .integer => |x| x, else => return error.BadType };
                if (n < 0 or n > 10) return error.BadType;
                tc.servant_skill_lvs[i][j] = @intCast(n);
            }
        }
    }
    team_mod.updateProfile(h.ctx, tc.*);
}

fn appendDirectiveFields(arena: std.mem.Allocator, out: *std.ArrayList(u8), d: *const battle_directive.BattleDirective) !void {
    try out.appendSlice(arena, "{\"target_mode\":\"");
    try out.appendSlice(arena, @tagName(d.target_mode));
    try out.appendSlice(arena, "\",\"force_safe\":");
    try appendBool(arena, out, d.force_safe);
    try out.appendSlice(arena, ",\"prefer_arts_charge\":");
    try appendBool(arena, out, d.prefer_arts_charge);
    try out.appendSlice(arena, ",\"no_wave_hold\":");
    try appendBool(arena, out, d.no_wave_hold);
    try out.appendSlice(arena, ",\"allow_support_np\":");
    try appendBool(arena, out, d.allow_support_np);
    try out.appendSlice(arena, ",\"detect_immortal_boss\":");
    try appendBool(arena, out, d.detect_immortal_boss);
    try out.appendSlice(arena, ",\"focus_danger_np\":");
    try appendBool(arena, out, d.focus_danger_np);
    try out.appendSlice(arena, ",\"avoid_aoe_when_adds\":");
    try appendBool(arena, out, d.avoid_aoe_when_adds);
    try out.appendSlice(arena, ",\"focus_immortal_for_guts\":");
    try appendBool(arena, out, d.focus_immortal_for_guts);
    try out.appendSlice(arena, ",\"prefer_same_color_chain\":");
    try appendBool(arena, out, d.prefer_same_color_chain);
    try out.appendSlice(arena, ",\"protect_support\":");
    try appendBool(arena, out, d.protect_support);
    try out.appendSlice(arena, ",\"max_skills_per_turn\":");
    try appendNum(arena, out, d.max_skills_per_turn);
    try out.appendSlice(arena, ",\"hold_np_turns\":");
    try appendNum(arena, out, d.hold_np_turns);
    try out.appendSlice(arena, ",\"avoid_buff_skills\":");
    try appendBool(arena, out, d.avoid_buff_skills);
    try out.appendSlice(arena, ",\"disable_master_skills\":");
    try appendBool(arena, out, d.disable_master_skills);
    try out.appendSlice(arena, ",\"buff_remove_on_boss\":");
    try appendBool(arena, out, d.buff_remove_on_boss);
    try out.appendSlice(arena, ",\"sync_buff_with_np\":");
    try appendBool(arena, out, d.sync_buff_with_np);
    try out.appendSlice(arena, ",\"card_combo\":");
    try jsonEscapeString(arena, out, d.card_combo);
    try out.appendSlice(arena, "}");
}

fn appendEnemyNameRoi(h: *Host, pos: usize, out: *std.ArrayList(u8), arena: std.mem.Allocator) !void {
    const d = h.detectPtr();
    const roi: Rect = if (d.enemy_grid == 2) blk: {
        const col: i32 = @intCast(pos % 3);
        const row: i32 = @intCast(pos / 3);
        const x = 162 + col * 200 - row * 100;
        const y = 2 + row * 99;
        break :blk .{ .x = x, .y = y, .w = 170, .h = 26 };
    } else blk: {
        const x = 70 + @as(i32, @intCast(@min(pos, 2))) * 250;
        break :blk .{ .x = x, .y = 10, .w = 200, .h = 34 };
    };
    const texts = h.ctx.ocrTextBatch(&.{roi}) catch {
        try jsonEscapeString(arena, out, "");
        return;
    };
    defer {
        for (texts) |t| {
            if (t.len > 0) h.ctx.deps.allocator.free(t);
        }
        h.ctx.deps.allocator.free(texts);
    }
    const trimmed = std.mem.trim(u8, if (texts.len > 0) texts[0] else "", " \t\r\n");
    try jsonEscapeString(arena, out, trimmed);
}

fn handleBattleQuery(h: *Host, op: []const u8, obj: std.json.ObjectMap, out: *std.ArrayList(u8), arena: std.mem.Allocator) !bool {
    // 布尔判定
    const BoolKind = enum {
        turn_begin, battle_finished, battle_result, battle_defeated, command_cards,
        special_drop_suspended, special_drop_rainbow, choose_friend, skill_cast_failed,
        skill_none, battle_continue, main_interface, ap_empty, battle_formation,
        network_error, add_friend, no_friend, terminal, battle_speed_2x,
        skill_selection_overlay, skill_option_menu, story_continue_mark,
        dialogue_box_text, tap_hint_bottom, tap_hint, skip_disabled, interlude_list,
        on_map, gate_page,
    };
    const bool_ops = [_]struct { name: []const u8, kind: BoolKind }{
        .{ .name = "is_turn_begin", .kind = .turn_begin },
        .{ .name = "is_battle_finished", .kind = .battle_finished },
        .{ .name = "is_battle_result", .kind = .battle_result },
        .{ .name = "is_battle_defeated", .kind = .battle_defeated },
        .{ .name = "are_command_cards_visible", .kind = .command_cards },
        .{ .name = "is_special_drop_suspended", .kind = .special_drop_suspended },
        .{ .name = "is_special_drop_rainbow_box", .kind = .special_drop_rainbow },
        .{ .name = "is_choose_friend", .kind = .choose_friend },
        .{ .name = "is_skill_cast_failed", .kind = .skill_cast_failed },
        .{ .name = "is_skill_none", .kind = .skill_none },
        .{ .name = "is_battle_continue", .kind = .battle_continue },
        .{ .name = "is_main_interface", .kind = .main_interface },
        .{ .name = "is_ap_empty", .kind = .ap_empty },
        .{ .name = "is_battle_formation", .kind = .battle_formation },
        .{ .name = "is_network_error", .kind = .network_error },
        .{ .name = "is_add_friend", .kind = .add_friend },
        .{ .name = "is_no_friend", .kind = .no_friend },
        .{ .name = "is_terminal", .kind = .terminal },
        .{ .name = "is_battle_speed_2x", .kind = .battle_speed_2x },
        .{ .name = "has_skill_selection_overlay", .kind = .skill_selection_overlay },
        .{ .name = "has_skill_option_menu", .kind = .skill_option_menu },
        .{ .name = "has_story_continue_mark", .kind = .story_continue_mark },
        .{ .name = "has_dialogue_box_text", .kind = .dialogue_box_text },
        .{ .name = "has_tap_hint_bottom", .kind = .tap_hint_bottom },
        .{ .name = "has_tap_hint", .kind = .tap_hint },
        .{ .name = "is_skip_disabled", .kind = .skip_disabled },
        .{ .name = "is_interlude_list", .kind = .interlude_list },
        .{ .name = "is_on_map", .kind = .on_map },
        .{ .name = "is_gate_page", .kind = .gate_page },
    };
    for (bool_ops) |bo| {
        if (!std.mem.eql(u8, op, bo.name)) continue;
        const d = h.detectPtr();
        const val = switch (bo.kind) {
            .turn_begin => d.isTurnBegin(),
            .battle_finished => d.isBattleFinished(),
            .battle_result => d.isBattleResult(),
            .battle_defeated => d.isBattleDefeated(),
            .command_cards => d.areCommandCardsVisible(),
            .special_drop_suspended => d.isSpecialDropSuspended(),
            .special_drop_rainbow => d.isSpecialDropRainbowBox(),
            .choose_friend => d.isChooseFriend(),
            .skill_cast_failed => d.isSkillCastFailed(),
            .skill_none => d.isSkillNone(),
            .battle_continue => d.isBattleContinue(),
            .main_interface => d.isMainInterface(),
            .ap_empty => d.isApEmpty(),
            .battle_formation => d.isBattleFormation(),
            .network_error => d.isNetworkError(),
            .add_friend => d.isAddFriend(),
            .no_friend => d.isNoFriend(),
            .terminal => d.isTerminal(),
            .battle_speed_2x => d.isBattleSpeed2x(),
            .skill_selection_overlay => d.hasSkillSelectionOverlay(),
            .skill_option_menu => mystic_code_mod.isSkillOptionMenuOpen(h.ctx),
            .story_continue_mark => il_mod.hasStoryContinueMark(h.ctx),
            .dialogue_box_text => il_mod.hasDialogueBoxText(h.ctx),
            .tap_hint_bottom => il_mod.hasTapHintBottom(h.ctx),
            .tap_hint => il_mod.hasTapHint(h.ctx),
            .skip_disabled => il_mod.isSkipDisabled(h.ctx),
            .interlude_list => il_mod.isInterludeList(h.ctx),
            .on_map => il_mod.isOnMap(h.ctx, d),
            .gate_page => il_mod.isGatePage(h.ctx),
        };
        try jsonVBegin(arena, out);
        try appendBool(arena, out, val);
        try jsonVEnd(arena, out);
        return true;
    }

    if (std.mem.eql(u8, op, "has_frame")) {
        try jsonVBegin(arena, out);
        try appendBool(arena, out, h.ctx.frame() != null);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "setup_enemy_grid")) {
        try jsonVBegin(arena, out);
        try appendNum(arena, out, h.detectPtr().setupEnemyGrid());
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "enemy_grid")) {
        try jsonVBegin(arena, out);
        try appendNum(arena, out, if (h.detect != null) h.detect.?.enemy_grid else 0);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_stage")) {
        try jsonVBegin(arena, out);
        try appendNum(arena, out, h.detectPtr().getStage());
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_stage_total")) {
        try jsonVBegin(arena, out);
        try appendNum(arena, out, h.detectPtr().getStageTotal());
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_ap")) {
        try jsonVBegin(arena, out);
        try appendNum(arena, out, h.detectPtr().getAp());
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_team_index")) {
        const ti = h.detectPtr().getTeamIndex();
        try jsonVBegin(arena, out);
        try appendNum(arena, out, ti orelse -1);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_enemy_hp")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        if (pos < 0 or pos > 5) return error.BadArg;
        try jsonVBegin(arena, out);
        try appendNum(arena, out, h.detectPtr().getEnemyHp(@intCast(pos)));
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_enemy_hp_all")) {
        const v = h.detectPtr().getEnemyHpAll();
        try jsonVBegin(arena, out);
        try appendIntArray(arena, out, v);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_enemy_np")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        if (pos < 0 or pos > 5) return error.BadArg;
        const v = h.detectPtr().getEnemyNp(@intCast(pos));
        try jsonVBegin(arena, out);
        try appendIntArray(arena, out, v);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_enemy_class")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        if (pos < 0 or pos > 5) return error.BadArg;
        const cls = h.detectPtr().getEnemyClass(@intCast(pos));
        try jsonVBegin(arena, out);
        try appendNum(arena, out, cls orelse -1);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_enemy_name")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        if (pos < 0 or pos > 5) return error.BadArg;
        try jsonVBegin(arena, out);
        try appendEnemyNameRoi(h, @intCast(pos), out, arena);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "is_enemy_targeted")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        if (pos < 0 or pos > 5) return error.BadArg;
        try jsonVBegin(arena, out);
        try appendBool(arena, out, h.detectPtr().isEnemyTargeted(@intCast(pos)));
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_field_servant_hp")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        if (pos < 0 or pos > 2) return error.BadArg;
        try jsonVBegin(arena, out);
        try appendNum(arena, out, h.detectPtr().getFieldServantHp(@intCast(pos)));
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_field_servant_np")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        if (pos < 0 or pos > 2) return error.BadArg;
        try jsonVBegin(arena, out);
        try appendNum(arena, out, h.detectPtr().getFieldServantNp(@intCast(pos)));
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_field_servant_hp_list") or std.mem.eql(u8, op, "get_field_servant_np_list")) {
        var raw: [3]i32 = undefined;
        const n = try readIntList(arena, obj, "positions", &raw);
        var positions: [3]usize = undefined;
        for (0..n) |i| {
            if (raw[i] < 0 or raw[i] > 2) return error.BadArg;
            positions[i] = @intCast(raw[i]);
        }
        const is_hp = std.mem.eql(u8, op, "get_field_servant_hp_list");
        const v = if (is_hp)
            h.detectPtr().getFieldServantHpList(positions[0..n])
        else
            h.detectPtr().getFieldServantNpList(positions[0..n]);
        try jsonVBegin(arena, out);
        try appendIntArray(arena, out, v);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_field_servant_class_rank")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        if (pos < 0 or pos > 2) return error.BadArg;
        const cls = h.detectPtr().getFieldServantClassRank(@intCast(pos));
        try jsonVBegin(arena, out);
        try appendNum(arena, out, cls orelse -1);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_field_servant_id")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        const cls = try objGetInt(arena, obj, "cls", null);
        if (pos < 0 or pos > 2 or cls < -1 or cls > 255) return error.BadArg;
        const id: i32 = if (cls < 0) 0 else h.detectPtr().getFieldServantIdWithClass(@intCast(pos), @intCast(cls), tables_mod.getServantData());
        try jsonVBegin(arena, out);
        try appendNum(arena, out, id);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "is_servant_friend")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        if (pos < 0 or pos > 2) return error.BadArg;
        try jsonVBegin(arena, out);
        try appendBool(arena, out, h.detectPtr().isServantFriend(@intCast(pos)));
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "is_servant_dead")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        if (pos < 0 or pos > 2) return error.BadArg;
        const friend_now = if (obj.get("friend")) |fv| blk: {
            if (fv != .bool) return error.BadType;
            break :blk fv.bool;
        } else h.detectPtr().isServantFriend(@intCast(pos));
        try jsonVBegin(arena, out);
        try appendBool(arena, out, h.detectPtr().isServantDead(@intCast(pos), friend_now));
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "update_servant_watch")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        if (pos < 0 or pos > 2) return error.BadArg;
        const friend_now = try objGetBool(arena, obj, "friend", false);
        h.detectPtr().updateServantWatch(@intCast(pos), friend_now);
        try out.appendSlice(arena, "{\"ok\":true}");
        return true;
    }
    if (std.mem.eql(u8, op, "setup_servant_dead")) {
        var friends: [3]bool = undefined;
        try readBoolArrayN(obj, "friends", 3, &friends);
        h.detectPtr().setupServantDead(friends);
        try out.appendSlice(arena, "{\"ok\":true}");
        return true;
    }
    if (std.mem.eql(u8, op, "get_card_color")) {
        const v = h.detectPtr().getCardColor();
        try jsonVBegin(arena, out);
        try appendIntArray(arena, out, v);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_card_crit")) {
        const v = h.detectPtr().getCardCriticalRate();
        try jsonVBegin(arena, out);
        try appendIntArray(arena, out, v);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_card_resist")) {
        const v = h.detectPtr().getCardResist();
        try jsonVBegin(arena, out);
        try appendIntArray(arena, out, v);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "is_card_sealed")) {
        const v = h.detectPtr().isCardSealed();
        try jsonVBegin(arena, out);
        try appendBoolArray(arena, out, v);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_card_group")) {
        const v = h.detectPtr().getCardGroup();
        try jsonVBegin(arena, out);
        try appendIntArray(arena, out, v);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_card_servant_slot")) {
        var hint: [3]i32 = undefined;
        try readIntArrayN(arena, obj, "hint", 3, &hint);
        const v = h.detectPtr().getCardServantSlot(hint);
        try jsonVBegin(arena, out);
        try appendIntArray(arena, out, v);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "is_skill_ready")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        const skill = try objGetInt(arena, obj, "skill", null);
        if (pos < 0 or pos > 2 or skill < 0 or skill > 2) return error.BadArg;
        try jsonVBegin(arena, out);
        try appendBool(arena, out, h.detectPtr().isSkillReady(@intCast(pos), @intCast(skill)));
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "is_hougu_ready")) {
        const v = h.detectPtr().isHouguReady();
        try jsonVBegin(arena, out);
        try appendBoolArray(arena, out, v);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "is_hougu_ready_at_cards")) {
        const v = h.detectPtr().isHouguReadyAtCards();
        try jsonVBegin(arena, out);
        try appendBoolArray(arena, out, v);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_skill_target_count")) {
        try jsonVBegin(arena, out);
        try appendNum(arena, out, h.detectPtr().getSkillTargetCount());
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_skill_target_columns")) {
        var centers: [16]i32 = undefined;
        const n = h.detectPtr().getSkillTargetColumns(&centers);
        try jsonVBegin(arena, out);
        try appendIntArray(arena, out, centers[0..n]);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "check_skill_confirm_dialog")) {
        const dlg = h.detectPtr().checkSkillConfirmDialog();
        const state_name: []const u8 = switch (dlg.state) {
            .none => "none",
            .confirm => "confirm",
            .already_used => "already_used",
        };
        const confirm_tok: u64 = if (dlg.confirm_pt) |p| @intFromFloat(h.registerHit(rectFromPoint(p.x, p.y))) else 0;
        const close_tok: u64 = if (dlg.close_pt) |p| @intFromFloat(h.registerHit(rectFromPoint(p.x, p.y))) else 0;
        try jsonVBegin(arena, out);
        try out.appendSlice(arena, "{\"state\":");
        try jsonEscapeString(arena, out, state_name);
        try out.appendSlice(arena, ",\"confirm_tok\":");
        try appendNum(arena, out, confirm_tok);
        try out.appendSlice(arena, ",\"close_tok\":");
        try appendNum(arena, out, close_tok);
        try out.appendSlice(arena, ",\"cannot_act\":");
        try appendBool(arena, out, dlg.cannot_act);
        try out.appendSlice(arena, "}");
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "master_menu_open")) {
        const open = mystic_code_mod.detectMasterMenuOpen(h.ctx);
        try jsonVBegin(arena, out);
        try out.appendSlice(arena, "{\"known\":");
        try appendBool(arena, out, open != null);
        try out.appendSlice(arena, ",\"open\":");
        try appendBool(arena, out, open orelse false);
        try out.appendSlice(arena, "}");
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "master_skill_cooldown")) {
        const idx = try objGetInt(arena, obj, "idx", null);
        if (idx < 0 or idx > 2) return error.BadArg;
        const cd = mystic_code_mod.isMasterSkillOnCooldown(h.ctx, @intCast(idx));
        try jsonVBegin(arena, out);
        try out.appendSlice(arena, "{\"known\":");
        try appendBool(arena, out, cd != null);
        try out.appendSlice(arena, ",\"cooldown\":");
        try appendBool(arena, out, cd orelse false);
        try out.appendSlice(arena, "}");
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "is_battle_toggle_on")) {
        const roi = try parseLocalRoi(arena, obj, "roi");
        try jsonVBegin(arena, out);
        try appendBool(arena, out, h.detectPtr().isBattleToggleOn(roi));
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "get_team_cache")) {
        const tc = teamCacheMaybe(h) orelse return error.TeamStateUnavailable;
        try jsonVBegin(arena, out);
        try appendTeamJson(arena, out, tc);
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "support_is_meta")) {
        const id = try objGetInt(arena, obj, "id", null);
        if (id < 0 or id > 2000000000) return error.BadArg;
        try jsonVBegin(arena, out);
        try appendBool(arena, out, support_mod.isMetaSupportId(@intCast(id), tables_mod.getServantData(), tables_mod.getServantMeta()));
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "formation_active_override")) {
        const formation_id = try objGetString(arena, obj, "formation_id");
        const has_rule = try objGetBool(arena, obj, "has_quest_rule", false);
        const is_npc = try objGetBool(arena, obj, "is_forced_npc", false);
        if (teamCacheMaybe(h) == null) return error.TeamStateUnavailable;
        var d = battle_directive.BattleDirective{};
        const ovr = formation_presets_mod.applyActiveFormationPreset(h.ctx, formation_id, has_rule, is_npc, &d);
        try jsonVBegin(arena, out);
        try out.appendSlice(arena, "{\"applied\":");
        try appendBool(arena, out, ovr.preset_applied);
        try out.appendSlice(arena, ",\"profile\":");
        if (ovr.profile) |p| {
            try jsonEscapeString(arena, out, @tagName(p));
        } else {
            try jsonEscapeString(arena, out, "");
        }
        try out.appendSlice(arena, ",\"fields\":");
        try appendDirectiveFields(arena, out, &d);
        try out.appendSlice(arena, "}");
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "presets_list")) {
        const list = presets_mod.loadBuiltin(arena) catch return error.PresetLoadFailed;
        try jsonVBegin(arena, out);
        try out.appendSlice(arena, "[");
        for (list.items, 0..) |p, i| {
            if (i > 0) try out.appendSlice(arena, ",");
            try out.appendSlice(arena, "{\"id\":");
            try jsonEscapeString(arena, out, p.id);
            try out.appendSlice(arena, ",\"name\":");
            try jsonEscapeString(arena, out, p.name);
            try out.appendSlice(arena, ",\"description\":");
            try jsonEscapeString(arena, out, p.description);
            try out.appendSlice(arena, ",\"quest_tag\":");
            try jsonEscapeString(arena, out, p.quest_tag);
            try out.appendSlice(arena, ",\"turns\":[");
            for (p.plan.turns, 0..) |t, ti| {
                if (ti > 0) try out.appendSlice(arena, ",");
                try out.appendSlice(arena, "{\"servant_skills\":");
                try jsonEscapeString(arena, out, t.servant_skills);
                try out.appendSlice(arena, ",\"master_skills\":");
                try jsonEscapeString(arena, out, t.master_skills);
                try out.appendSlice(arena, ",\"swap_skill\":");
                try jsonEscapeString(arena, out, t.swap_skill);
                try out.appendSlice(arena, ",\"noble_phantasm\":");
                try appendNum(arena, out, t.noble_phantasm);
                try out.appendSlice(arena, ",\"target\":");
                try appendNum(arena, out, t.target);
                try out.appendSlice(arena, ",\"cards\":");
                try jsonEscapeString(arena, out, t.cards);
                try out.appendSlice(arena, "}");
            }
            try out.appendSlice(arena, "]}");
        }
        try out.appendSlice(arena, "]");
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "plan_read")) {
        const path = try objGetString(arena, obj, "path");
        if (path.len == 0 or path.len > 1024) return error.BadArg;
        const io = h.ctx.deps.io;
        const alloc = h.ctx.deps.allocator;
        var data: ?[]u8 = null;
        if (std.Io.Dir.path.isAbsolute(path)) {
            if (std.Io.Dir.openDirAbsolute(io, std.Io.Dir.path.dirname(path) orelse "/", .{})) |dir_const| {
                var dir = dir_const;
                defer dir.close(io);
                const base = std.Io.Dir.path.basename(path);
                data = dir.readFileAlloc(io, base, alloc, .limited(2 * 1024 * 1024)) catch null;
            } else |_| {}
        } else {
            data = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(2 * 1024 * 1024)) catch null;
        }
        if (data) |text| {
            defer alloc.free(text);
            try jsonVBegin(arena, out);
            try jsonEscapeString(arena, out, text);
            try jsonVEnd(arena, out);
        } else {
            h.ctx.logf("warn", "plan 文件读取失败: {s}", .{path});
            try jsonVBegin(arena, out);
            try out.appendSlice(arena, "null");
            try jsonVEnd(arena, out);
        }
        return true;
    }
    if (std.mem.eql(u8, op, "frame_motion_cells")) {
        try jsonVBegin(arena, out);
        try appendNum(arena, out, h.ctx.frameMotionCells());
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "master_menu_sig")) {
        try jsonVBegin(arena, out);
        const img = h.ctx.frame();
        if (img == null or img.?.width < 1140 or img.?.height < 372) {
            try out.appendSlice(arena, "null");
        } else {
            const im = img.?;
            const gw: usize = 16;
            const gh: usize = 9;
            const rx: usize = 840;
            const ry: usize = 260;
            const rw: usize = 296;
            const rh: usize = 108;
            try out.appendSlice(arena, "[");
            for (0..gh) |j| {
                const y0 = ry + j * rh / gh;
                const y1 = ry + (j + 1) * rh / gh;
                for (0..gw) |i| {
                    const x0 = rx + i * rw / gw;
                    const x1 = rx + (i + 1) * rw / gw;
                    var sum: f64 = 0;
                    var n: usize = 0;
                    var y = y0;
                    while (y < y1 and y < im.height) : (y += 1) {
                        var x = x0;
                        while (x < x1 and x < im.width) : (x += 1) {
                            const p = (y * im.width + x) * 4;
                            const r: f64 = @floatFromInt(im.pix[p]);
                            const g: f64 = @floatFromInt(im.pix[p + 1]);
                            const b: f64 = @floatFromInt(im.pix[p + 2]);
                            sum += 0.299 * r + 0.587 * g + 0.114 * b;
                            n += 1;
                        }
                    }
                    if (j > 0 or i > 0) try out.appendSlice(arena, ",");
                    const val: f64 = if (n > 0) sum / @as(f64, @floatFromInt(n)) else 0;
                    try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d:.3}", .{val}));
                }
            }
            try out.appendSlice(arena, "]");
        }
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "take_perf")) {
        const p = h.ctx.takePerf();
        try jsonVBegin(arena, out);
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{{\"refresh_count\":{d},\"refresh_ns\":{d},\"ocr_count\":{d},\"ocr_ns\":{d},\"tap_count\":{d},\"match_count\":{d},\"match_ns\":{d},\"ocr_cache_hit\":{d},\"frame_skip_count\":{d},\"match_cache_hit\":{d},\"prefilter_skip_count\":{d}}}", .{
            p.refresh_count, p.refresh_ns, p.ocr_count, p.ocr_ns, p.tap_count, p.match_count, p.match_ns, p.ocr_cache_hit, p.frame_skip_count, p.match_cache_hit, p.prefilter_skip_count,
        }));
        try jsonVEnd(arena, out);
        return true;
    }
    if (std.mem.eql(u8, op, "record_cycle")) {
        const total_ms = try objGetInt(arena, obj, "total_ms", null);
        var phase: [5]i64 = @splat(0);
        var counters: [2]u32 = @splat(0);
        var phase_len: usize = 0;
        if (obj.get("phase_ms")) |v| {
            if (v != .array) return error.BadType;
            for (v.array.items) |it| {
                if (phase_len >= phase.len) break;
                const n: i64 = switch (it) { .integer => |x| x, .float => |f| @intFromFloat(f), else => return error.BadType };
                phase[phase_len] = n;
                phase_len += 1;
            }
        }
        if (obj.get("counters")) |v| {
            if (v != .array) return error.BadType;
            var ci: usize = 0;
            for (v.array.items) |it| {
                if (ci >= counters.len) break;
                const n: i64 = switch (it) { .integer => |x| x, .float => |f| @intFromFloat(f), else => return error.BadType };
                counters[ci] = @intCast(@max(0, @min(n, std.math.maxInt(u32))));
                ci += 1;
            }
        }
        h.ctx.recordCycle(total_ms, phase[0..phase_len], counters[0..2]);
        try out.appendSlice(arena, "{\"ok\":true}");
        return true;
    }
    return false;
}

fn findOp(h: *Host, pt: ?detect_mod.HitPoint) f64 {
    const p = pt orelse return 0;
    return h.registerHit(rectFromPoint(p.x, p.y));
}

fn matchRegisterPoint(h: *Host, hit: anytype) f64 {
    return h.registerHit(rectFromPoint(hit.x, hit.y));
}

/// 战斗查询中的 find_* 系列（返回同帧证据 token；0=未命中）。
fn handleBattleFind(h: *Host, op: []const u8, out: *std.ArrayList(u8), arena: std.mem.Allocator) !bool {
    const d = h.detectPtr();
    var tok: f64 = 0;
    if (std.mem.eql(u8, op, "find_back")) {
        tok = matchRegisterPoint(h, il_mod.findBack(h.ctx));
    } else if (std.mem.eql(u8, op, "find_confirm_yes")) {
        if (il_mod.findConfirmYes(h.ctx)) |hit| tok = matchRegisterPoint(h, hit);
    } else if (std.mem.eql(u8, op, "find_skip")) {
        if (il_mod.findSkip(h.ctx)) |hit| tok = matchRegisterPoint(h, hit);
    } else if (std.mem.eql(u8, op, "find_story_choice")) {
        if (il_mod.findStoryChoiceRect(h.ctx)) |rect| tok = h.registerHit(rect);
    } else if (std.mem.eql(u8, op, "find_tutorial_advance")) {
        if (il_mod.findTutorialAdvance(h.ctx)) |hit| tok = matchRegisterPoint(h, hit);
    } else if (std.mem.eql(u8, op, "find_skill_modal_close")) {
        tok = findOp(h, d.findSkillModalClose());
    } else if (std.mem.eql(u8, op, "find_battle_menu_close")) {
        tok = findOp(h, d.findBattleMenuClose());
    } else if (std.mem.eql(u8, op, "find_enemy_status_close")) {
        tok = findOp(h, d.findEnemyStatusClose());
    } else if (std.mem.eql(u8, op, "find_battle_menu_btn")) {
        tok = findOp(h, d.findBattleMenuBtn());
    } else if (std.mem.eql(u8, op, "find_battle_speed_1x")) {
        tok = findOp(h, d.findBattleSpeed1x());
    } else if (std.mem.eql(u8, op, "find_top_right_cross")) {
        tok = findOp(h, d.findTopRightCross());
    } else if (std.mem.eql(u8, op, "find_screen_advance_hint")) {
        tok = findOp(h, d.findScreenAdvanceHint());
    } else if (std.mem.eql(u8, op, "find_tap_hint")) {
        if (il_mod.hasTapHint(h.ctx)) tok = h.registerHit(il_mod.tap_hint);
    } else if (std.mem.eql(u8, op, "find_tap_hint_bottom")) {
        if (il_mod.hasTapHintBottom(h.ctx)) tok = h.registerHit(il_mod.tap_hint);
    } else if (std.mem.eql(u8, op, "find_attack")) {
        tok = findOp(h, d.find("attack", keys.attackRect(), 0.05));
    } else {
        return false;
    }
    try jsonVBegin(arena, out);
    try appendNum(arena, out, @as(u64, @intFromFloat(tok)));
    try jsonVEnd(arena, out);
    return true;
}

fn appendRc(arena: std.mem.Allocator, out: *std.ArrayList(u8), rc: i32) !void {
    try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{{\"ok\":true,\"rc\":{d}}}", .{rc}));
}

fn battleUiCue(h: *Host) bool {
    const d = h.detectPtr();
    if (d.isTurnBegin()) return true;
    if (d.areCommandCardsVisible()) return true;
    if (d.hasSkillSelectionOverlay()) return true;
    if (d.findSkillModalClose() != null) return true;
    if (d.findEnemyStatusClose() != null) return true;
    if (d.findBattleMenuBtn() != null) return true;
    if (mystic_code_mod.detectMasterMenuOpen(h.ctx) == true) return true;
    return false;
}

fn frameReady(h: *Host) bool {
    return h.ctx.frame() != null and h.ctx.frameGeneration() != 0;
}

fn handleBattleAct(h: *Host, obj: std.json.ObjectMap, out: *std.ArrayList(u8), arena: std.mem.Allocator) !void {
    const name = try objGetString(arena, obj, "name");
    // 除换人槽位/确认外的动作都清除未完成的换人链路状态。
    const is_order_chain = std.mem.eql(u8, name, "tap_order_slot") or std.mem.eql(u8, name, "tap_order_confirm") or
        std.mem.eql(u8, name, "tap_order_skill");
    if (!is_order_chain) {
        h.order_change_pending = false;
        h.order_change_slots = 0;
    }
    if (std.mem.eql(u8, name, "tap_back")) {
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        if (!battleUiCue(h)) return appendRc(arena, out, code.bad_state);
        return appendRc(arena, out, h.tapRect(keys.backRect()));
    }
    if (std.mem.eql(u8, name, "tap_esc")) {
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        if (!h.detectPtr().isSpecialDropSuspended()) return appendRc(arena, out, code.bad_state);
        return appendRc(arena, out, h.tapRect(keys.escRect()));
    }
    if (std.mem.eql(u8, name, "tap_cancel")) {
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        if (!h.detectPtr().isSkillCastFailed()) return appendRc(arena, out, code.bad_state);
        return appendRc(arena, out, h.tapRect(keys.cancelRect()));
    }
    if (std.mem.eql(u8, name, "tap_attack_rect")) {
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        if (!h.detectPtr().isTurnBegin()) return appendRc(arena, out, code.bad_state);
        return appendRc(arena, out, h.tapRect(keys.attackRect()));
    }
    if (std.mem.eql(u8, name, "tap_servant_skill")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        const skill = try objGetInt(arena, obj, "skill", null);
        if (pos < 0 or pos > 2 or skill < 0 or skill > 2) return appendRc(arena, out, code.bad_arg);
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        if (!h.detectPtr().isTurnBegin()) return appendRc(arena, out, code.bad_state);
        return appendRc(arena, out, h.tapRect(keys.servantSkillRect(@intCast(pos), @intCast(skill))));
    }
    if (std.mem.eql(u8, name, "tap_master_skill")) {
        const idx = try objGetInt(arena, obj, "idx", null);
        if (idx < 0 or idx > 3) return appendRc(arena, out, code.bad_arg);
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        const mo = mystic_code_mod.detectMasterMenuOpen(h.ctx);
        if (idx == 0) {
            if (!(h.detectPtr().isTurnBegin() or mo == true)) return appendRc(arena, out, code.bad_state);
        } else {
            if (mo == false) return appendRc(arena, out, code.bad_state);
            if (mo == null and !battleUiCue(h)) return appendRc(arena, out, code.bad_state);
        }
        return appendRc(arena, out, h.tapRect(keys.masterSkillRect(@intCast(idx))));
    }
    if (std.mem.eql(u8, name, "tap_order_skill")) {
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        const mo = mystic_code_mod.detectMasterMenuOpen(h.ctx);
        if (mo == false) return appendRc(arena, out, code.bad_state);
        if (mo == null and !battleUiCue(h)) return appendRc(arena, out, code.bad_state);
        h.order_change_pending = true;
        h.order_change_slots = 0;
        return appendRc(arena, out, h.tapRect(keys.masterSkillRect(3)));
    }
    if (std.mem.eql(u8, name, "tap_order_slot")) {
        const slot = try objGetInt(arena, obj, "slot", null);
        if (slot < 0 or slot > 5) return appendRc(arena, out, code.bad_arg);
        if (!h.order_change_pending or h.order_change_slots >= 2) return appendRc(arena, out, code.bad_state);
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        const rc = h.tapRect(keys.orderSlotRect(@intCast(slot)));
        if (rc == code.ok) h.order_change_slots += 1;
        return appendRc(arena, out, rc);
    }
    if (std.mem.eql(u8, name, "tap_order_confirm")) {
        if (!h.order_change_pending or h.order_change_slots != 2) return appendRc(arena, out, code.bad_state);
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        h.order_change_pending = false;
        h.order_change_slots = 0;
        return appendRc(arena, out, h.tapRect(keys.orderConfirmRect()));
    }
    if (std.mem.eql(u8, name, "tap_skill_target")) {
        const col = try objGetInt(arena, obj, "col", null);
        if (col < 0 or col > 15) return appendRc(arena, out, code.bad_arg);
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        const d = h.detectPtr();
        if (!d.hasSkillSelectionOverlay()) return appendRc(arena, out, code.bad_state);
        var centers: [16]i32 = undefined;
        const n = d.getSkillTargetColumns(&centers);
        if (n == 0) return appendRc(arena, out, code.bad_state);
        const idx: usize = @min(@as(usize, @intCast(col)), n - 1);
        const band = keys.skillTargetBandRect();
        const cx = centers[idx];
        const cy = band.y + @divTrunc(band.h, 2);
        const p = vision.toNormalized(cx, cy);
        h.ctx.tap(p.x, p.y) catch return appendRc(arena, out, code.io_failed);
        return appendRc(arena, out, code.ok);
    }
    if (std.mem.eql(u8, name, "tap_enemy")) {
        const pos = try objGetInt(arena, obj, "pos", null);
        const grid = h.detectPtr().enemy_grid;
        if (grid == 2) {
            if (pos < 0 or pos > 5) return appendRc(arena, out, code.bad_arg);
        } else {
            if (pos < 0 or pos > 2) return appendRc(arena, out, code.bad_arg);
        }
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        const d = h.detectPtr();
        if (d.isEnemyTargeted(@intCast(pos))) return appendRc(arena, out, code.bad_state);
        if (!battleUiCue(h)) return appendRc(arena, out, code.bad_state);
        const rect = if (grid == 2) keys.enemyClickRectGrid2(@intCast(pos)) else keys.enemyClickRectGrid0(@intCast(pos));
        return appendRc(arena, out, h.tapRect(rect));
    }
    if (std.mem.eql(u8, name, "tap_np")) {
        const slot = try objGetInt(arena, obj, "slot", null);
        if (slot < 0 or slot > 2) return appendRc(arena, out, code.bad_arg);
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        const d = h.detectPtr();
        if (!d.areCommandCardsVisible()) return appendRc(arena, out, code.bad_state);
        const at_cards = d.isHouguReadyAtCards();
        if (!at_cards[@intCast(slot)]) {
            const raw = d.isHouguReady();
            if (!raw[@intCast(slot)]) return appendRc(arena, out, code.bad_state);
        }
        return appendRc(arena, out, h.tapRect(keys.npRect(@intCast(slot))));
    }
    if (std.mem.eql(u8, name, "tap_story_dialogue")) {
        if (!frameReady(h)) return appendRc(arena, out, code.no_evidence);
        if (!(il_mod.hasStoryContinueMark(h.ctx) or il_mod.hasDialogueBoxText(h.ctx))) return appendRc(arena, out, code.bad_state);
        return appendRc(arena, out, h.tapRect(il_mod.story_dialogue_box));
    }
    return appendRc(arena, out, code.bad_arg);
}

fn handleBattleService(h: *Host, op: []const u8, obj: std.json.ObjectMap, out: *std.ArrayList(u8), arena: std.mem.Allocator) !bool {
    if (std.mem.eql(u8, op, "team_update")) {
        try applyTeamPatch(h, obj, arena);
        try out.appendSlice(arena, "{\"ok\":true}");
        return true;
    }
    if (std.mem.eql(u8, op, "support_update_from_battle")) {
        if (teamCacheMaybe(h) == null) return error.TeamStateUnavailable;
        var ids: [3]i32 = undefined;
        var classes: [3]i32 = undefined;
        var friends: [3]bool = undefined;
        try readIntArrayN(arena, obj, "ids", 3, &ids);
        try readIntArrayN(arena, obj, "classes", 3, &classes);
        try readBoolArrayN(obj, "friends", 3, &friends);
        const enemy_cls = try objGetInt(arena, obj, "enemy_class", -1);
        if (enemy_cls < -1 or enemy_cls > 255) return error.BadArg;
        support_mod.updateFromBattle(h.ctx, tables_mod.getServantData(), tables_mod.getServantMeta(), ids, classes, friends, @intCast(enemy_cls));
        try out.appendSlice(arena, "{\"ok\":true}");
        return true;
    }
    return false;
}

fn parseLocalRoi(alloc: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8) !Rect {
    const rv = try objGet(alloc, obj, key);
    if (rv != .object) return error.BadType;
    const ro = rv.object;
    const x = try objGetInt(alloc, ro, "x", null);
    const y = try objGetInt(alloc, ro, "y", null);
    const w = try objGetInt(alloc, ro, "w", null);
    const h = try objGetInt(alloc, ro, "h", null);
    if (x < 0 or y < 0 or w <= 0 or h <= 0 or x > 1280 or y > 720) return error.BadRoi;
    // 禁止全屏 ROI（AGENTS：识别必须显式局部区域）。
    if (x == 0 and y == 0 and w >= 1280 and h >= 720) return error.BadRoi;
    return .{ .x = @intCast(x), .y = @intCast(y), .w = @intCast(w), .h = @intCast(h) };
}

fn rpcHandle(h: *Host, op: []const u8, args_raw: []const u8, out: *std.ArrayList(u8), arena: std.mem.Allocator) !void {
    if (args_raw.len == 0) return error.MissingArgs;
    const parsed = std.json.parseFromSlice(std.json.Value, arena, args_raw, .{}) catch return error.BadJson;
    if (parsed.value != .object) return error.BadJson;
    const obj = parsed.value.object;

    if (std.mem.eql(u8, op, "__result")) {
        if (h.result_buf) |old| h.allocator.free(old);
        h.result_buf = try h.allocator.dupe(u8, args_raw);
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }

    if (std.mem.eql(u8, op, "refresh")) {
        _ = h.ctx.refresh() catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        try out.appendSlice(arena, "{\"ok\":true,\"gen\":");
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{h.ctx.frameGeneration()}));
        try out.appendSlice(arena, "}");
        return;
    }
    if (std.mem.eql(u8, op, "match")) {
        const name = try objGetString(arena, obj, "name");
        if (name.len == 0 or name.len > 127) {
            jsonErr(out, arena, "InvalidTemplateName");
            return;
        }
        if (!h.templateAllowed(name)) {
            jsonErr(out, arena, "TemplateNotAllowed");
            return;
        }
        const store = h.ctx.deps.templates orelse {
            jsonErr(out, arena, "TemplateStoreUnavailable");
            return;
        };
        const th_in = try objGetFloat(arena, obj, "th", 0.0);
        const th = h.resolveThreshold(name, th_in) catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        const roi = try parseLocalRoi(arena, obj, "roi");
        const tmpl = store.load(name) catch {
            jsonErr(out, arena, "TemplateUnavailable");
            return;
        };
        const info = h.ctx.matchInfo(name, roi, th);
        const tw: i32 = @intCast(tmpl.width);
        const tht: i32 = @intCast(tmpl.height);
        if (!info.hit.found) {
            try out.appendSlice(arena, "{\"found\":false}");
            return;
        }
        const tok = h.registerHit(rectFromPoint(info.hit.x, info.hit.y));
        try out.appendSlice(arena, "{\"found\":true,\"x\":");
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{info.hit.x}));
        try out.appendSlice(arena, ",\"y\":");
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{info.hit.y}));
        try out.appendSlice(arena, ",\"w\":");
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{tw}));
        try out.appendSlice(arena, ",\"h\":");
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{tht}));
        try out.appendSlice(arena, ",\"score\":");
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d:.6}", .{info.score}));
        try out.appendSlice(arena, ",\"tok\":");
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{@as(u64, @intFromFloat(tok))}));
        try out.appendSlice(arena, "}");
        return;
    }
    if (std.mem.eql(u8, op, "match_any")) {
        const names_v = obj.get("names") orelse return error.MissingField;
        if (names_v != .array) return error.BadType;
        const th_in = try objGetFloat(arena, obj, "th", 0.0);
        const roi = try parseLocalRoi(arena, obj, "roi");
        const store = h.ctx.deps.templates orelse {
            jsonErr(out, arena, "TemplateStoreUnavailable");
            return;
        };
        for (names_v.array.items) |nv| {
            if (nv != .string) return error.BadType;
            const name = nv.string;
            if (name.len == 0 or name.len > 127 or !h.templateAllowed(name)) continue;
            const th = h.resolveThreshold(name, th_in) catch |e| {
                jsonErr(out, arena, @errorName(e));
                return;
            };
            const tmpl = store.load(name) catch continue;
            const info = h.ctx.matchInfo(name, roi, th);
            if (!info.hit.found) continue;
            const tw: i32 = @intCast(tmpl.width);
            const tht: i32 = @intCast(tmpl.height);
            const tok = h.registerHit(rectFromPoint(info.hit.x, info.hit.y));
            try out.appendSlice(arena, "{\"found\":true,\"name\":");
            try jsonEscapeString(arena, out, name);
            try out.appendSlice(arena, try std.fmt.allocPrint(arena, ",\"x\":{d},\"y\":{d},\"w\":{d},\"h\":{d},\"score\":{d:.6},\"tok\":{d}}}", .{ info.hit.x, info.hit.y, tw, tht, info.score, @as(u64, @intFromFloat(tok)) }));
            return;
        }
        try out.appendSlice(arena, "{\"found\":false}");
        return;
    }
    if (std.mem.eql(u8, op, "match_all")) {
        const name = try objGetString(arena, obj, "name");
        if (name.len == 0 or name.len > 127 or !h.templateAllowed(name)) {
            jsonErr(out, arena, "TemplateNotAllowed");
            return;
        }
        const store = h.ctx.deps.templates orelse {
            jsonErr(out, arena, "TemplateStoreUnavailable");
            return;
        };
        const th_in = try objGetFloat(arena, obj, "th", 0.0);
        const th = h.resolveThreshold(name, th_in) catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        const roi = try parseLocalRoi(arena, obj, "roi");
        const limit_i = try objGetInt(arena, obj, "limit", 64);
        var boxes: [64]vision.MatchBox = undefined;
        const cap: usize = @intCast(@max(0, @min(limit_i, 64)));
        if (cap == 0) {
            try out.appendSlice(arena, "{\"ok\":true,\"hits\":[]}");
            return;
        }
        const tmpl = store.load(name) catch {
            jsonErr(out, arena, "TemplateUnavailable");
            return;
        };
        const n = h.ctx.matchAll(name, roi, th, boxes[0..cap]) catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        const tw: i32 = @intCast(tmpl.width);
        const tht: i32 = @intCast(tmpl.height);
        try out.appendSlice(arena, "{\"ok\":true,\"hits\":[");
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const box = boxes[i];
            const cx = box.x + @divTrunc(tw, 2);
            const cy = box.y + @divTrunc(tht, 2);
            const tok = h.registerHit(rectFromPoint(cx, cy));
            if (i > 0) try out.appendSlice(arena, ",");
            try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{{\"x\":{d},\"y\":{d},\"w\":{d},\"h\":{d},\"score\":{d:.6},\"tok\":{d}}}", .{ cx, cy, tw, tht, box.score, @as(u64, @intFromFloat(tok)) }));
        }
        try out.appendSlice(arena, "]}");
        return;
    }
    if (std.mem.eql(u8, op, "ocr")) {
        if (!h.ocr_allowed) {
            jsonErr(out, arena, "OcrNotAllowed");
            return;
        }
        const roi = try parseLocalRoi(arena, obj, "roi");
        const mode = obj.get("mode") orelse std.json.Value{ .string = "text" };
        if (mode != .string) return error.BadType;
        try out.appendSlice(arena, "{\"ok\":true,\"text\":");
        if (std.mem.eql(u8, mode.string, "int")) {
            const n = h.ctx.ocrInt(roi) catch |e| {
                jsonErr(out, arena, @errorName(e));
                return;
            };
            try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{n}));
        } else {
            const txt = h.ctx.ocrText(roi) catch |e| {
                jsonErr(out, arena, @errorName(e));
                return;
            };
            defer h.ctx.deps.allocator.free(txt);
            try jsonEscapeString(arena, out, txt);
        }
        try out.appendSlice(arena, "}");
        return;
    }
    if (std.mem.eql(u8, op, "log") or std.mem.eql(u8, op, "tech_log")) {
        const level = obj.get("level") orelse std.json.Value{ .string = "info" };
        const msg = try objGetString(arena, obj, "msg");
        if (level != .string) return error.BadType;
        if (std.mem.eql(u8, op, "tech_log")) {
            h.ctx.techLog(level.string, msg);
        } else {
            h.ctx.log(level.string, msg);
        }
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }
    if (std.mem.eql(u8, op, "image_fingerprint")) {
        const roi = try parseLocalRoi(arena, obj, "roi");
        const fp = h.ctx.imageFingerprint(roi) orelse {
            try out.appendSlice(arena, "{\"ok\":false,\"error\":\"NoFrame\"}");
            return;
        };
        try out.appendSlice(arena, "{\"ok\":true,\"fp\":\"");
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{fp}));
        try out.appendSlice(arena, "\"}");
        return;
    }
    if (std.mem.eql(u8, op, "ocr_lines")) {
        if (!h.ocr_allowed) {
            jsonErr(out, arena, "OcrNotAllowed");
            return;
        }
        const roi = try parseLocalRoi(arena, obj, "roi");
        const lines = h.ctx.ocrLines(roi) catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        defer {
            for (lines) |ln| {
                if (ln.text.len > 0) h.ctx.deps.allocator.free(@constCast(ln.text));
            }
            h.ctx.deps.allocator.free(lines);
        }
        try out.appendSlice(arena, "{\"ok\":true,\"lines\":[");
        for (lines, 0..) |ln, i| {
            if (i > 0) try out.appendSlice(arena, ",");
            const tok = h.registerHit(ln.rect);
            try out.appendSlice(arena, "{\"text\":");
            try jsonEscapeString(arena, out, ln.text);
            try out.appendSlice(arena, try std.fmt.allocPrint(arena, ",\"x\":{d},\"y\":{d},\"w\":{d},\"h\":{d},\"conf\":{d:.3},\"tok\":{d}}}", .{ ln.rect.x, ln.rect.y, ln.rect.w, ln.rect.h, ln.confidence, @as(u64, @intFromFloat(tok)) }));
        }
        try out.appendSlice(arena, "]}");
        return;
    }
    if (std.mem.eql(u8, op, "tap_roi")) {
        const tok_i = try objGetInt(arena, obj, "tok", null);
        const roi = try parseLocalRoi(arena, obj, "roi");
        if (tok_i <= 0) {
            jsonErr(out, arena, "NoEvidence");
            return;
        }
        const tok: u64 = @intCast(tok_i);
        const ev = h.findEvidence(tok) orelse {
            jsonErr(out, arena, "NoEvidence");
            return;
        };
        const cur_gen = h.ctx.frameGeneration();
        if (ev.frame_gen != cur_gen or ev.frame_gen == 0 or h.ctx.frame() == null) {
            ev.valid = false;
            jsonErr(out, arena, "NoEvidence");
            return;
        }
        ev.valid = false;
        const cx = roi.x + @divTrunc(roi.w, 2);
        const cy = roi.y + @divTrunc(roi.h, 2);
        const n = vision.toNormalized(cx, cy);
        h.ctx.tap(n.x, n.y) catch {
            jsonErr(out, arena, "TapFailed");
            return;
        };
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }
    if (std.mem.eql(u8, op, "tap_ocr")) {
        if (!h.ocr_allowed) {
            jsonErr(out, arena, "OcrNotAllowed");
            return;
        }
        const roi = try parseLocalRoi(arena, obj, "roi");
        const needles_v = obj.get("needles") orelse {
            jsonErr(out, arena, "MissingNeedles");
            return;
        };
        if (needles_v != .array) {
            jsonErr(out, arena, "BadNeedles");
            return;
        }
        const txt = h.ctx.ocrText(roi) catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        defer h.ctx.deps.allocator.free(txt);
        var matched = false;
        for (needles_v.array.items) |nv| {
            if (nv != .string) continue;
            if (nv.string.len > 0 and std.mem.indexOf(u8, txt, nv.string) != null) {
                matched = true;
                break;
            }
        }
        if (!matched) {
            jsonErr(out, arena, "TextNotMatched");
            return;
        }
        const cx = roi.x + @divTrunc(roi.w, 2);
        const cy = roi.y + @divTrunc(roi.h, 2);
        const n = vision.toNormalized(cx, cy);
        h.ctx.tap(n.x, n.y) catch {
            jsonErr(out, arena, "TapFailed");
            return;
        };
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }
    if (std.mem.eql(u8, op, "avg_color")) {
        const roi = try parseLocalRoi(arena, obj, "roi");
        const c = h.avgColorRoi(roi) catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{{\"ok\":true,\"r\":{d:.3},\"g\":{d:.3},\"b\":{d:.3}}}", .{ c.r, c.g, c.b }));
        return;
    }
    if (std.mem.eql(u8, op, "image_stats")) {
        const roi = try parseLocalRoi(arena, obj, "roi");
        const st = h.ctx.imageStats(roi) orelse {
            jsonErr(out, arena, "NoFrame");
            return;
        };
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{{\"ok\":true,\"mean_luma\":{d:.3},\"median_luma\":{d:.3},\"mean_sat\":{d:.3},\"median_sat\":{d:.3},\"mean_val\":{d:.3},\"median_val\":{d:.3}}}", .{ st.mean_luma, st.median_luma, st.mean_sat, st.median_sat, st.mean_val, st.median_val }));
        return;
    }
    if (std.mem.eql(u8, op, "count_pixels")) {
        const roi = try parseLocalRoi(arena, obj, "roi");
        const min_r = try objGetInt(arena, obj, "min_r", 0);
        const min_g = try objGetInt(arena, obj, "min_g", 0);
        const min_b = try objGetInt(arena, obj, "min_b", 0);
        const n = h.countPixelsRoi(roi, @intCast(min_r), @intCast(min_g), @intCast(min_b)) catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{{\"ok\":true,\"count\":{d}}}", .{n}));
        return;
    }
    if (std.mem.eql(u8, op, "snapshot")) {
        const roi = try parseLocalRoi(arena, obj, "roi");
        const id = h.snapshotRoi(roi) catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{{\"ok\":true,\"id\":{d}}}", .{id}));
        return;
    }
    if (std.mem.eql(u8, op, "diff_ratio")) {
        const id = try objGetInt(arena, obj, "id", null);
        const roi = try parseLocalRoi(arena, obj, "roi");
        const ratio = h.diffRatioRoi(@intCast(id), roi) catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{{\"ok\":true,\"ratio\":{d:.6}}}", .{ratio}));
        return;
    }
    if (std.mem.eql(u8, op, "swipe")) {
        const x1 = try objGetFloat(arena, obj, "x1", null);
        const y1 = try objGetFloat(arena, obj, "y1", null);
        const x2 = try objGetFloat(arena, obj, "x2", null);
        const y2 = try objGetFloat(arena, obj, "y2", null);
        const ms = try objGetInt(arena, obj, "ms", null);
        const hold = try objGetInt(arena, obj, "hold_ms", 0);
        for ([_]f64{ x1, y1, x2, y2 }) |v| {
            if (!std.math.isFinite(v) or v < 0 or v > 1) {
                jsonErr(out, arena, "InvalidSwipeArgs");
                return;
            }
        }
        if (ms < 1 or ms > 60000 or hold < 0 or hold > 60000) {
            jsonErr(out, arena, "InvalidSwipeArgs");
            return;
        }
        if (hold > 0) {
            h.ctx.swipeHold(x1, y1, x2, y2, @intCast(ms), @intCast(hold)) catch {
                jsonErr(out, arena, "SwipeFailed");
                return;
            };
        } else {
            h.ctx.swipe(x1, y1, x2, y2, @intCast(ms)) catch {
                jsonErr(out, arena, "SwipeFailed");
                return;
            };
        }
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }
    if (std.mem.eql(u8, op, "drag_hold")) {
        const x1 = try objGetFloat(arena, obj, "x1", null);
        const y1 = try objGetFloat(arena, obj, "y1", null);
        const x2 = try objGetFloat(arena, obj, "x2", null);
        const y2 = try objGetFloat(arena, obj, "y2", null);
        const hold = try objGetInt(arena, obj, "hold_ms", null);
        const ms = try objGetInt(arena, obj, "ms", null);
        for ([_]f64{ x1, y1, x2, y2 }) |v| {
            if (!std.math.isFinite(v) or v < 0 or v > 1) {
                jsonErr(out, arena, "InvalidSwipeArgs");
                return;
            }
        }
        if (ms < 1 or ms > 60000 or hold < 0 or hold > 60000) {
            jsonErr(out, arena, "InvalidSwipeArgs");
            return;
        }
        h.ctx.dragHold(x1, y1, x2, y2, @intCast(hold), @intCast(ms)) catch {
            jsonErr(out, arena, "SwipeFailed");
            return;
        };
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }
    if (std.mem.eql(u8, op, "touch_down") or std.mem.eql(u8, op, "touch_move")) {
        const x = try objGetFloat(arena, obj, "x", null);
        const y = try objGetFloat(arena, obj, "y", null);
        if (!std.math.isFinite(x) or !std.math.isFinite(y) or x < 0 or x > 1 or y < 0 or y > 1) {
            jsonErr(out, arena, "InvalidSwipeArgs");
            return;
        }
        if (std.mem.eql(u8, op, "touch_down")) {
            h.ctx.touchDown(x, y) catch {
                jsonErr(out, arena, "SwipeFailed");
                return;
            };
        } else {
            h.ctx.touchMove(x, y) catch {
                jsonErr(out, arena, "SwipeFailed");
                return;
            };
        }
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }
    if (std.mem.eql(u8, op, "touch_up")) {
        h.ctx.touchUp() catch {
            jsonErr(out, arena, "SwipeFailed");
            return;
        };
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }
    if (std.mem.eql(u8, op, "run_native")) {
        const task_id = try objGetString(arena, obj, "id");
        const args_text = obj.get("args") orelse std.json.Value{ .string = "{}" };
        if (args_text != .string) return error.BadType;
        if (!h.nativeAllowed(task_id)) {
            jsonErr(out, arena, "NativeTaskNotAllowed");
            return;
        }
        const run_fn = h.ctx.deps.native_run_fn orelse {
            jsonErr(out, arena, "NativeRunnerUnavailable");
            return;
        };
        const ptr = h.ctx.deps.native_run_ptr orelse {
            jsonErr(out, arena, "NativeRunnerUnavailable");
            return;
        };
        if (!run_fn(ptr, h.ctx, task_id, args_text.string)) {
            jsonErr(out, arena, "NativeTaskFailed");
            return;
        }
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }
    if (std.mem.eql(u8, op, "call_native")) {
        const task_id = try objGetString(arena, obj, "id");
        const args_text = obj.get("args") orelse std.json.Value{ .string = "{}" };
        if (args_text != .string) return error.BadType;
        if (!h.nativeAllowed(task_id)) {
            jsonErr(out, arena, "NativeTaskNotAllowed");
            return;
        }
        const query_fn = h.ctx.deps.native_query_fn orelse {
            jsonErr(out, arena, "NativeRunnerUnavailable");
            return;
        };
        const ptr = h.ctx.deps.native_query_ptr orelse {
            jsonErr(out, arena, "NativeRunnerUnavailable");
            return;
        };
        var nb: std.ArrayList(u8) = .empty;
        defer nb.deinit(arena);
        const prev_fn = h.ctx.deps.native_hit_fn;
        const prev_ptr = h.ctx.deps.native_hit_ptr;
        h.ctx.deps.native_hit_fn = luaNativeHitAdapter;
        h.ctx.deps.native_hit_ptr = h;
        defer {
            h.ctx.deps.native_hit_fn = prev_fn;
            h.ctx.deps.native_hit_ptr = prev_ptr;
        }
        if (!query_fn(ptr, h.ctx, task_id, args_text.string, &nb)) {
            jsonErr(out, arena, "NativeQueryFailed");
            return;
        }
        try out.appendSlice(arena, "{\"ok\":true,\"result\":");
        try out.appendSlice(arena, nb.items);
        try out.appendSlice(arena, "}");
        return;
    }
    if (std.mem.eql(u8, op, "launch_app")) {
        const pkg = try objGetString(arena, obj, "pkg");
        h.ctx.launchApp(pkg) catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }
    if (std.mem.eql(u8, op, "stop_app")) {
        const pkg = try objGetString(arena, obj, "pkg");
        h.ctx.stopApp(pkg) catch |e| {
            jsonErr(out, arena, @errorName(e));
            return;
        };
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }
    if (std.mem.eql(u8, op, "now_ms")) {
        const ns = std.Io.Timestamp.now(h.io, .real).toNanoseconds();
        const ms = @divTrunc(ns, 1_000_000);
        try out.appendSlice(arena, "{\"ok\":true,\"ms\":");
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{ms}));
        try out.appendSlice(arena, "}");
        return;
    }
    if (std.mem.eql(u8, op, "template_available")) {
        const name = try objGetString(arena, obj, "name");
        var available = false;
        if (h.templateAllowed(name)) {
            if (h.ctx.deps.templates) |st| {
                if (st.load(name)) |_| {
                    available = true;
                } else |_| {}
            }
        }
        try out.appendSlice(arena, if (available) "{\"ok\":true,\"available\":true}" else "{\"ok\":true,\"available\":false}");
        return;
    }
    if (std.mem.eql(u8, op, "data_read")) {
        const name = try objGetString(arena, obj, "name");
        const bytes = h.readDataFile(name) catch |e| switch (e) {
            error.DataNotAllowed => {
                jsonErr(out, arena, "DataNotAllowed");
                return;
            },
            else => {
                jsonErr(out, arena, "DataReadFailed");
                return;
            },
        };
        if (bytes) |data| {
            defer h.allocator.free(data);
            try out.appendSlice(arena, "{\"ok\":true,\"text\":");
            try jsonEscapeString(arena, out, data);
            try out.appendSlice(arena, "}");
        } else {
            try out.appendSlice(arena, "{\"ok\":true,\"text\":null}");
        }
        return;
    }
    if (std.mem.eql(u8, op, "data_write")) {
        const name = try objGetString(arena, obj, "name");
        const content = try objGetString(arena, obj, "content");
        h.writeDataFile(name, content) catch |e| switch (e) {
            error.DataNotAllowed => {
                jsonErr(out, arena, "DataNotAllowed");
                return;
            },
            else => {
                jsonErr(out, arena, "DataWriteFailed");
                return;
            },
        };
        try out.appendSlice(arena, "{\"ok\":true}");
        return;
    }
    if (std.mem.eql(u8, op, "frame_gen")) {
        try out.appendSlice(arena, "{\"gen\":");
        try out.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}", .{h.ctx.frameGeneration()}));
        try out.appendSlice(arena, "}");
        return;
    }
    if (std.mem.eql(u8, op, "act")) {
        try handleBattleAct(h, obj, out, arena);
        return;
    }
    if (try handleBattleFind(h, op, out, arena)) return;
    if (try handleBattleQuery(h, op, obj, out, arena)) return;
    if (try handleBattleService(h, op, obj, out, arena)) return;
    return error.UnknownOp;
}

fn hostRpc(ptr: ?*anyopaque, op_ptr: [*]const u8, op_len: usize, args_ptr: [*]const u8, args_len: usize, out_ptr: [*]u8, out_cap: usize, out_len: *usize) callconv(.c) i32 {
    const h = hostOf(ptr) orelse return code.bad_state;
    var arena_state = std.heap.ArenaAllocator.init(h.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var out: std.ArrayList(u8) = .empty;
    const op = op_ptr[0..op_len];
    const args = args_ptr[0..args_len];
    rpcHandle(h, op, args, &out, arena) catch |e| {
        switch (e) {
            error.MissingArgs, error.BadJson, error.MissingField, error.BadType, error.BadRoi => {
                jsonErr(&out, arena, @errorName(e));
            },
            error.UnknownOp => {
                jsonErr(&out, arena, "unknown op");
            },
            else => {
                jsonErr(&out, arena, @errorName(e));
            },
        }
    };
    out_len.* = out.items.len;
    if (out.items.len > out_cap) return code.result_too_large;
    @memcpy(out_ptr[0..out.items.len], out.items);
    return code.ok;
}

fn bindRpc(alloc: std.mem.Allocator, out: *std.ArrayList(u8)) !void {
    try appendFmt(alloc, out,
        "do\n" ++
            "  local rpc_fn = ffi.cast('int32_t (*)(void *, const char *, size_t, const char *, size_t, char *, size_t, size_t *)', 0x{x})\n" ++
            "  local rpc_out = ffi.new('char[131072]')\n" ++
            "  local rpc_len = ffi.new('size_t[1]')\n" ++
            "  function rawH.rpc(op, args)\n" ++
            "    args = args or '{{}}'\n" ++
            "    local rc = rpc_fn(HOST, op, #op, args, #args, rpc_out, 131072, rpc_len)\n" ++
            "    if rc ~= 0 then return nil, rc end\n" ++
            "    return ffi.string(rpc_out, rpc_len[0])\n" ++
            "  end\n" ++
            "end\n",
        .{@intFromPtr(&hostRpc)});
}

// --------------------------------------------------------------------------
// Bootstrap Lua generation (trusted; runs before sandbox, ffi removed after)
// --------------------------------------------------------------------------

fn appendFmt(alloc: std.mem.Allocator, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) !void {
    var buf: [512]u8 = undefined;
    const s = try std.fmt.bufPrint(&buf, fmt, args);
    try out.appendSlice(alloc, s);
}

fn bind0(alloc: std.mem.Allocator, out: *std.ArrayList(u8), table: []const u8, name: []const u8, sig: []const u8, ptr: usize, ret: []const u8) !void {
    _ = sig;
    try appendFmt(alloc, out,
        "do\n" ++
            "  local f = ffi.cast('{s} (*)(void *)', 0x{x})\n" ++
            "  function {s}.{s}() return f(HOST) end\n" ++
            "end\n",
        .{ ret, ptr, table, name });
}

fn bind1(alloc: std.mem.Allocator, out: *std.ArrayList(u8), table: []const u8, name: []const u8, sig: []const u8, arg_ty: []const u8, ptr: usize, ret: []const u8, arg_name: []const u8, conv: []const u8) !void {
    _ = sig;
    try appendFmt(alloc, out,
        "do\n" ++
            "  local f = ffi.cast('{s} (*)(void *, {s})', 0x{x})\n" ++
            "  function {s}.{s}({s}) return f(HOST, {s}) end\n" ++
            "end\n",
        .{ ret, arg_ty, ptr, table, name, arg_name, conv });
}

fn buildBootstrap(allocator: std.mem.Allocator) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator,
        "-- trusted FGO host bootstrap (generated by lua_host.zig)\n" ++
            "local host_tbl, bind_lanes, text_slice, HOST = ...\n" ++
            "local ffi = require('ffi')\n" ++
            "local rawH, rawAct, rawSvc = {}, {}, {}\n",
    );

    try bind0(allocator, &out, "rawH", "is_turn_begin", "", @intFromPtr(&hIsTurnBegin), "int32_t");
    try bind0(allocator, &out, "rawH", "is_battle_finished", "", @intFromPtr(&hIsBattleFinished), "int32_t");
    try bind0(allocator, &out, "rawH", "is_battle_result", "", @intFromPtr(&hIsBattleResult), "int32_t");
    try bind0(allocator, &out, "rawH", "is_battle_defeated", "", @intFromPtr(&hIsBattleDefeated), "int32_t");
    try bind0(allocator, &out, "rawH", "are_command_cards_visible", "", @intFromPtr(&hAreCommandCardsVisible), "int32_t");
    try bind0(allocator, &out, "rawH", "get_stage", "", @intFromPtr(&hGetStage), "double");
    try bind0(allocator, &out, "rawH", "get_stage_total", "", @intFromPtr(&hGetStageTotal), "double");
    try bind1(allocator, &out, "rawH", "get_enemy_hp", "", "int32_t", @intFromPtr(&hGetEnemyHp), "double", "pos", "pos");
    try bind1(allocator, &out, "rawH", "get_field_servant_hp", "", "int32_t", @intFromPtr(&hGetFieldServantHp), "double", "pos", "pos");
    try bind0(allocator, &out, "rawH", "find_back", "", @intFromPtr(&hFindBack), "double");
    try bind0(allocator, &out, "rawH", "find_confirm_yes", "", @intFromPtr(&hFindConfirmYes), "double");
    try bind0(allocator, &out, "rawH", "find_skill_modal_close", "", @intFromPtr(&hFindSkillModalClose), "double");
    try bind0(allocator, &out, "rawH", "find_battle_menu_close", "", @intFromPtr(&hFindBattleMenuClose), "double");

    try bind1(allocator, &out, "rawAct", "tap_detected", "", "double", @intFromPtr(&actTapDetected), "int32_t", "tok", "tok");
    try bind1(allocator, &out, "rawAct", "tap_card", "", "int32_t", @intFromPtr(&actTapCard), "int32_t", "idx", "idx");
    try bind0(allocator, &out, "rawAct", "tap_attack", "", @intFromPtr(&actTapAttack), "int32_t");

    try bind0(allocator, &out, "rawSvc", "cancelled", "", @intFromPtr(&svcCancelled), "int32_t");
    try bind1(allocator, &out, "rawSvc", "sleep", "", "int32_t", @intFromPtr(&svcSleep), "int32_t", "ms", "ms");
    try bind0(allocator, &out, "rawSvc", "now_ms", "", @intFromPtr(&svcNowMs), "double");
    try bindRpc(allocator, &out);

    try appendFmt(allocator, &out,
        "local function __readonly(src)\n" ++
            "  return setmetatable({{}}, {{ __index = src, __newindex = function() error('host API table is read-only', 2) end, __metatable = false }})\n" ++
            "end\n" ++
            "H = __readonly(rawH)\n" ++
            "Act = __readonly(rawAct)\n" ++
            "Svc = __readonly(rawSvc)\n" ++
            "H_API_VERSION = {d}\n",
        .{api_version});
    return try out.toOwnedSlice(allocator);
}
