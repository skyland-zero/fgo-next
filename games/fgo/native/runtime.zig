//! FGO runtime state, terminal HUD probing, context extension hooks and capabilities.
//! All FGO-specific state stays here; the framework only sees opaque JSON / named capabilities.

const std = @import("std");
const fgo = @import("fgo_next");
const core = @import("../core/root.zig");
const team_mod = core.team;
const module_mod = @import("module.zig");

const vision_mod = fgo.vision;
const opencv_shim = fgo.opencv_shim;

const worker_spawn: std.Thread.SpawnConfig = .{ .stack_size = 1024 * 1024 };

pub const Runtime = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    engine: *fgo.engine.Engine,
    mutex: std.Io.Mutex = .init,
    team: team_mod.TeamProfile = .{},
    ap_current: i64 = -1,
    ap_max: i64 = -1,
    master_level: i64 = -1,
    apples: [5]i64 = .{ -1, -1, -1, -1, -1 },

    pub fn install(host: *fgo.GameHost) *Runtime {
        const rt = host.engine.allocator.create(Runtime) catch @panic("FGO runtime allocation failed");
        rt.* = .{
            .allocator = host.engine.allocator,
            .io = host.engine.io,
            .engine = host.engine,
        };
        host.setGameData(rt);
        host.setStatusProvider(.{ .ptr = rt, .write = writeStatus });
        host.setContextInit(.{ .ptr = rt, .init_fn = contextInit });
        host.setLifecycle(.{
            .ptr = rt,
            .on_connected = onConnected,
            .on_task_finished = onTaskFinished,
            .on_shutdown = onShutdown,
            .format_progress = formatProgress,
        });
        host.setLogObserver(.{ .ptr = rt, .on_log = onLog });
        _ = host.registerEventKind(.{ .kind = "ap", .label = "体力", .default_enabled = true });
        _ = host.registerCapability(.{
            .id = "probe_ap",
            .title = "探测终端 HUD",
            .description = "刷新终端体力/御主等级并返回当前游戏状态",
            .schema = "{\"type\":\"object\",\"properties\":{}}",
            .handler = probeApCapability,
        });
        return rt;
    }

    fn onConnected(ptr: *anyopaque) void {
        const rt: *Runtime = @ptrCast(@alignCast(ptr));
        rt.mutex.lockUncancelable(rt.io);
        rt.team.battle_settings_ok = false;
        rt.mutex.unlock(rt.io);
        rt.spawnProbe();
    }

    fn onTaskFinished(ptr: *anyopaque) void {
        const rt: *Runtime = @ptrCast(@alignCast(ptr));
        // 释放盘点、识图、编队导入、定位与地图相机缓存，避免任务结束后 MCP/Server 长期高内存常驻。
        core.task_scan.releasePageScanCaches();
        core.servant_engine.releaseCoarseDb();
        core.formation_ui.releaseImportCache();
        core.task_enhance.releaseLocateCache(rt.allocator);
        module_mod.releaseAtlasCache(rt.io);
        // preview / screenshot 等非耗 AP 任务结束时不启 1MB 栈探测线程（避免白抓帧与拉起 ORT）。
        const last_id = rt.engine.lastFinishedTaskId();
        if (std.mem.eql(u8, last_id, "preview") or std.mem.eql(u8, last_id, "screenshot")) return;
        rt.spawnProbe();
    }

    fn onShutdown(ptr: *anyopaque) void {
        const rt: *Runtime = @ptrCast(@alignCast(ptr));
        rt.engine.waitBackgroundIdle();
        rt.engine.game_data = null;
        rt.allocator.destroy(rt);
    }

    fn formatProgress(_: *anyopaque, stage: []const u8, count: i64, buf: []u8) ?[]const u8 {
        if (std.mem.eql(u8, stage, "战斗中")) return null;
        if (std.mem.eql(u8, stage, "结算中")) {
            return std.fmt.bufPrint(buf, "{s} · 第 {d} 回合", .{ stage, count }) catch null;
        }
        return std.fmt.bufPrint(buf, "{s} · {d}", .{ stage, count }) catch null;
    }

    fn onLog(ptr: *anyopaque, level: []const u8, message: []const u8) void {
        _ = level;
        const rt: *Runtime = @ptrCast(@alignCast(ptr));
        if (std.mem.indexOf(u8, message, "AP") != null or std.mem.indexOf(u8, message, "体力") != null) {
            rt.engine.emitGameEvent("ap", message);
        }
    }

    fn getTeamSnapshot(self: *Runtime) team_mod.TeamProfile {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.team;
    }

    fn updateTeam(self: *Runtime, profile: *const team_mod.TeamProfile) void {
        self.mutex.lockUncancelable(self.io);
        self.team = profile.*;
        self.mutex.unlock(self.io);
    }

    fn setAppleCount(self: *Runtime, kind: usize, count: i64) void {
        if (kind >= self.apples.len) return;
        self.mutex.lockUncancelable(self.io);
        self.apples[kind] = count;
        self.mutex.unlock(self.io);
        self.engine.publishStatus();
    }

    fn setTeamHook(ptr: *anyopaque, profile: *const team_mod.TeamProfile) void {
        const rt: *Runtime = @ptrCast(@alignCast(ptr));
        rt.updateTeam(profile);
    }

    fn setAppleHook(ptr: *anyopaque, kind: usize, count: i64) void {
        const rt: *Runtime = @ptrCast(@alignCast(ptr));
        rt.setAppleCount(kind, count);
    }

    fn contextInit(ptr: *anyopaque, ctx: *fgo.context.Context) void {
        const rt: *Runtime = @ptrCast(@alignCast(ptr));
        const st = ctx.deps.allocator.create(team_mod.TaskState) catch return;
        st.* = .{
            .hooks = .{
                .ptr = rt,
                .set_team = setTeamHook,
                .set_apple = setAppleHook,
            },
            .team_cache = rt.getTeamSnapshot(),
        };
        ctx.user_data = @ptrCast(st);
        ctx.user_data_deinit_fn = releaseTaskState;
    }

    fn releaseTaskState(alloc: std.mem.Allocator, data: *anyopaque) void {
        const st: *team_mod.TaskState = @ptrCast(@alignCast(data));
        alloc.destroy(st);
    }

    fn writeState(self: *Runtime, out: *std.Io.Writer) !void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        try out.print("{{\"ap_current\":{d},\"ap_max\":{d},\"master_level\":{d},\"apples_gold\":{d},\"apples_silver\":{d},\"apples_copper\":{d},\"apples_blue\":{d}}}", .{
            self.ap_current,
            self.ap_max,
            self.master_level,
            self.apples[0],
            self.apples[1],
            self.apples[2],
            self.apples[3],
        });
    }

    fn writeStatus(ptr: *anyopaque, alloc: std.mem.Allocator, out: *std.Io.Writer) anyerror!void {
        _ = alloc;
        const rt: *Runtime = @ptrCast(@alignCast(ptr));
        try rt.writeState(out);
    }

    fn probeApCapability(ptr: *anyopaque, alloc: std.mem.Allocator, args_json: []const u8, out: *std.Io.Writer) anyerror!void {
        _ = alloc;
        _ = args_json;
        const rt: *Runtime = @ptrCast(@alignCast(ptr));
        rt.probeTerminalHud();
        try rt.writeState(out);
    }

    fn spawnProbe(self: *Runtime) void {
        if (!self.engine.tryStartBackground()) return;
        const th = std.Thread.spawn(worker_spawn, probeThread, .{self}) catch {
            self.engine.endBackground();
            return;
        };
        th.detach();
    }

    fn probeThread(self: *Runtime) void {
        defer self.engine.endBackground();
        self.probeTerminalHudRounds(1);
    }

    pub fn probeTerminalHud(self: *Runtime) void {
        self.probeTerminalHudRounds(3);
    }

    fn probeTerminalHudRounds(self: *Runtime, max_rounds: usize) void {
        if (!self.engine.isConnected()) return;
        var ctx = self.engine.createContext();
        defer ctx.deinit();
        const verbose = ctx.recogLogEnabled();
        ctx.log("debug", "HUD probe start");
        var frame = ctx.refresh() catch |e| {
            var bbuf: [128]u8 = undefined;
            const m = std.fmt.bufPrint(&bbuf, "HUD refresh fail {s}", .{@errorName(e)}) catch "HUD refresh fail";
            ctx.log("debug", m);
            return;
        };
        // 先用廉价静态模板确认存在主界面菜单按钮，避免在战斗/加载/抽卡等非主界面
        // 提前拉起懒加载 ORT + PP-OCRv4 并白跑多轮 OCR 推理。
        const det = core.detect.Detect.init(&ctx);
        if (!det.isMainInterface()) {
            ctx.log("debug", "HUD probe skip: non-main interface");
            return;
        }
        var ap_cur: i64 = -1;
        var ap_max: i64 = -1;
        var lvl: i64 = -1;
        var round: usize = 0;
        while (round < max_rounds and (ap_cur < 0 or lvl < 0)) : (round += 1) {
            if (self.engine.isTaskRunning()) return;
            if (round > 0) {
                frame = ctx.refresh() catch break;
                if (!det.isMainInterface()) return;
            }
            if (ap_cur < 0) {
                const bar_rects = [_]struct { r: vision_mod.Rect, scale: u32 }{
                    // 实测（mumu:0 迦勒底之门）：x=160..340 避开左侧立绘与右侧白纸本 9/9，scale=1 直出「行动力140/140」。
                    .{ .r = .{ .x = 160, .y = 644, .w = 180, .h = 44 }, .scale = 1 },
                    .{ .r = .{ .x = 88, .y = 648, .w = 262, .h = 44 }, .scale = 3 },
                    .{ .r = .{ .x = 88, .y = 648, .w = 262, .h = 44 }, .scale = 2 },
                    .{ .r = .{ .x = 88, .y = 648, .w = 262, .h = 44 }, .scale = 4 },
                    .{ .r = .{ .x = 166, .y = 644, .w = 256, .h = 54 }, .scale = 1 },
                };
                for (bar_rects) |att| {
                    if (ap_cur >= 0) break;
                    const txt: ?[]const u8 = if (att.scale == 1)
                        (ctx.ocrText(att.r) catch null)
                    else
                        ocrUpscaled(&ctx, frame, att.r, att.scale);
                    if (txt) |t| {
                        defer ctx.deps.allocator.free(t);
                        if (parseApFraction(t)) |f| {
                            ap_cur = f[0];
                            ap_max = f[1];
                        } else if (verbose) {
                            self.logHudDebug("HUD bar ocr 未解析", t);
                        }
                    }
                }
            }
            if (lvl < 0) {
                const lvl_rects = [_]struct { r: vision_mod.Rect, scale: u32 }{
                    .{ .r = .{ .x = 205, .y = 601, .w = 192, .h = 49 }, .scale = 1 },
                    .{ .r = .{ .x = 140, .y = 602, .w = 190, .h = 44 }, .scale = 2 },
                    .{ .r = .{ .x = 120, .y = 595, .w = 230, .h = 56 }, .scale = 3 },
                    .{ .r = .{ .x = 80, .y = 590, .w = 340, .h = 110 }, .scale = 2 },
                };
                for (lvl_rects) |att| {
                    if (lvl >= 0) break;
                    const txt: ?[]const u8 = if (att.scale == 1)
                        (ctx.ocrText(att.r) catch null)
                    else
                        ocrUpscaled(&ctx, frame, att.r, att.scale);
                    if (txt) |t| {
                        defer ctx.deps.allocator.free(t);
                        if (parseLevelFraction(t)) |f| {
                            lvl = f[0];
                        } else if (verbose) {
                            self.logHudDebug("HUD level ocr 未解析", t);
                        }
                    }
                }
            }
        }
        if (ap_cur < 0 and lvl < 0) return;
        {
            self.mutex.lockUncancelable(self.io);
            if (ap_cur >= 0) {
                self.ap_current = ap_cur;
                self.ap_max = ap_max;
            }
            if (lvl >= 0) self.master_level = lvl;
            self.mutex.unlock(self.io);
        }
        if (ap_cur >= 0) {
            var buf: [96]u8 = undefined;
            if (std.fmt.bufPrint(&buf, "终端体力 AP {d}/{d}", .{ ap_cur, ap_max })) |m| {
                self.engine.publishLog("info", m);
            } else |_| {}
        }
        if (lvl >= 0) {
            var buf: [64]u8 = undefined;
            if (std.fmt.bufPrint(&buf, "御主等级 {d}", .{lvl})) |m| {
                self.engine.publishLog("info", m);
            } else |_| {}
        }
        self.engine.publishStatus();
    }

    fn logHudDebug(self: *Runtime, tag: []const u8, txt: []const u8) void {
        var buf: [256]u8 = undefined;
        if (std.fmt.bufPrint(&buf, "{s}: {s}", .{ tag, txt })) |m| {
            self.engine.publishTechLog("debug", m);
        } else |_| {}
    }
};

fn fractionAfter(text: []const u8, start: usize) ?struct { a: i64, b: i64, end: usize } {
    var i: usize = start;
    while (i < text.len) : (i += 1) {
        if (text[i] < '0' or text[i] > '9') continue;
        var a: i64 = 0;
        var da: usize = 0;
        while (i < text.len and text[i] >= '0' and text[i] <= '9' and da < 5) : (i += 1) {
            a = a * 10 + @as(i64, @intCast(text[i] - '0'));
            da += 1;
        }
        var j = i;
        while (j < text.len and text[j] == ' ') : (j += 1) {}
        if (j >= text.len or text[j] != '/') continue;
        j += 1;
        while (j < text.len and text[j] == ' ') : (j += 1) {}
        if (j >= text.len or text[j] < '0' or text[j] > '9') continue;
        var b: i64 = 0;
        var db: usize = 0;
        while (j < text.len and text[j] >= '0' and text[j] <= '9' and db < 4) : (j += 1) {
            b = b * 10 + @as(i64, @intCast(text[j] - '0'));
            db += 1;
        }
        if (da > 0 and db > 0) return .{ .a = a, .b = b, .end = j };
    }
    return null;
}

fn digitSplit(text: []const u8, start: usize, cap_min: i64, cap_max: i64) ?[2]i64 {
    var buf: [10]u8 = undefined;
    var n: usize = 0;
    var i: usize = start;
    while (i < text.len and n < buf.len) : (i += 1) {
        const c = text[i];
        if (c >= '0' and c <= '9') {
            buf[n] = c;
            n += 1;
        } else if (n > 0 and c >= 0x80) {
            break;
        }
    }
    if (n < 4) return null;
    var found: ?[2]i64 = null;
    var count: usize = 0;
    var split: usize = 1;
    while (split < n) : (split += 1) {
        var cur: i64 = 0;
        for (buf[0..split]) |c| cur = cur * 10 + @as(i64, @intCast(c - '0'));
        var cap: i64 = 0;
        for (buf[split..n]) |c| cap = cap * 10 + @as(i64, @intCast(c - '0'));
        if (cap < cap_min or cap > cap_max) continue;
        if (cur > cap) continue;
        found = .{ cur, cap };
        count += 1;
    }
    if (count == 1) return found;
    return null;
}

fn parseApFraction(text: []const u8) ?[2]i64 {
    const labels = [_][]const u8{ "行动力", "AP", "ap", "体力" };
    for (labels) |lab| {
        var from: usize = 0;
        while (std.mem.indexOf(u8, text[from..], lab)) |hit| {
            const at = from + hit + lab.len;
            if (fractionAfter(text, at)) |f| {
                if (f.b >= 20 and f.b <= 400) return .{ f.a, f.b };
            }
            from = at;
        }
    }
    var from: usize = 0;
    while (fractionAfter(text, from)) |f| {
        if (f.b >= 20 and f.b <= 400) return .{ f.a, f.b };
        from = f.end;
    }
    for ([_][]const u8{ "行动力", "AP", "ap", "体力" }) |lab| {
        var f2: usize = 0;
        while (std.mem.indexOf(u8, text[f2..], lab)) |hit| {
            const at = f2 + hit + lab.len;
            if (digitSplit(text, at, 20, 400)) |f| return f;
            f2 = at;
        }
    }
    return null;
}

fn levelFractionOk(f: [2]i64) bool {
    return f[1] >= 100 and f[1] <= 300 and f[0] >= 1 and f[0] <= f[1];
}

fn parseLevelFraction(text: []const u8) ?[2]i64 {
    const labels = [_][]const u8{ "等级", "Lv", "LV" };
    for (labels) |lab| {
        var from: usize = 0;
        while (std.mem.indexOf(u8, text[from..], lab)) |hit| {
            const at = from + hit + lab.len;
            if (fractionAfter(text, at)) |f| {
                const pair = [2]i64{ f.a, f.b };
                if (levelFractionOk(pair)) return pair;
            }
            from = at;
        }
    }
    var from: usize = 0;
    while (fractionAfter(text, from)) |f| {
        const pair = [2]i64{ f.a, f.b };
        if (levelFractionOk(pair)) return pair;
        from = f.end;
    }
    for ([_][]const u8{ "等级", "Lv", "LV" }) |lab| {
        var f2: usize = 0;
        while (std.mem.indexOf(u8, text[f2..], lab)) |hit| {
            const at = f2 + hit + lab.len;
            if (digitSplit(text, at, 100, 300)) |f| {
                if (f[0] >= 1) return f;
            }
            f2 = at;
        }
    }
    return null;
}

fn ocrUpscaled(ctx: *fgo.context.Context, frame: *const vision_mod.RgbaImage, r: vision_mod.Rect, scale: u32) ?[]const u8 {
    const alloc = ctx.deps.allocator;
    const verbose = ctx.recogLogEnabled();
    var cropped = vision_mod.crop(alloc, frame, r) catch |e| {
        if (verbose) {
            var bbuf: [128]u8 = undefined;
            const m = std.fmt.bufPrint(&bbuf, "HUD crop fail {s}", .{@errorName(e)}) catch "HUD crop fail";
            ctx.log("debug", m);
        }
        return null;
    };
    defer cropped.deinit(alloc);
    const shim_api = opencv_shim.load(ctx.deps.io, alloc, null) catch |e| {
        if (verbose) {
            var bbuf: [128]u8 = undefined;
            const m = std.fmt.bufPrint(&bbuf, "HUD shim load fail {s}", .{@errorName(e)}) catch "HUD shim load fail";
            ctx.log("debug", m);
        }
        return null;
    };
    var big = vision_mod.RgbaImage{ .width = 0, .height = 0, .pix = &.{} };
    opencv_shim.resizeRgbaInto(shim_api, alloc, &cropped, cropped.width * scale, cropped.height * scale, &big) catch |e| {
        if (verbose) {
            var bbuf: [128]u8 = undefined;
            const m = std.fmt.bufPrint(&bbuf, "HUD resize fail {s}", .{@errorName(e)}) catch "HUD resize fail";
            ctx.log("debug", m);
        }
        return null;
    };
    defer big.deinit(alloc);
    const ocr_iface = ctx.deps.ocr orelse {
        if (verbose) ctx.log("debug", "HUD ocr unavailable");
        return null;
    };
    const res = ocr_iface.text(alloc, &big, .{ .x = 0, .y = 0, .w = @intCast(big.width), .h = @intCast(big.height) }) catch |e| {
        if (verbose) {
            var bbuf: [128]u8 = undefined;
            const m = std.fmt.bufPrint(&bbuf, "HUD ocr fail {s}", .{@errorName(e)}) catch "HUD ocr fail";
            ctx.log("debug", m);
        }
        return null;
    };
    return res.text;
}
