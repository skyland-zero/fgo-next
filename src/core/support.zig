//! 助战选择（Phase 4 起，2026-12-13）：识别驱动的助战筛选。
//!
//! 语义参考 MaaFgo 助战选择（界面锚点 → 列表条目 → 定向从者头像匹配 → 点击命中中心），
//! 但第一期只做「定向从者 id / 指定模板名 / 旗标行锚点」三档，礼装与技能等级筛选
//! 待模板资产齐备后扩展（见 docs/feature-matrix.md 助战条）。
//! 纪律：条目点击一律模板定位后点命中中心；定位不到即失败返回（由调用方停机），
//! 绝不盲点固定坐标（AGENTS.md 点击纪律）。

const std = @import("std");
const context = @import("context.zig");
const detect_mod = @import("detect.zig");
const keys = @import("keys.zig");
const vision = @import("../vision.zig");

pub const Config = struct {
    /// 定向从者 id（>0 时用 servant_face/f_<id> 模板在列表内查找）。
    servant_id: i32 = 0,
    /// 指定模板相对名（如 "servant_face/f_1000100"；空=不指定）。
    template: []u8 = &.{},
    /// 刷新次数上限（无好友可用时刷新，超过即失败）。
    max_refresh: u32 = 3,

    pub fn deinit(self: *Config, allocator: std.mem.Allocator) void {
        if (self.template.len > 0) allocator.free(self.template);
        self.* = .{};
    }
};

pub const ParseError = error{ OutOfMemory, WriteFailed };

fn skipWs(text: []const u8, start: usize) usize {
    var i = start;
    while (i < text.len and (text[i] == ' ' or text[i] == '\t' or text[i] == '\n' or text[i] == '\r')) i += 1;
    return i;
}

fn fieldString(allocator: std.mem.Allocator, obj: []const u8, key: []const u8) ParseError![]u8 {
    var pat_buf: [32]u8 = undefined;
    const pat = std.fmt.bufPrint(&pat_buf, "\"{s}\"", .{key}) catch return error.OutOfMemory;
    const ki = std.mem.indexOf(u8, obj, pat) orelse return allocator.dupe(u8, "");
    var i = skipWs(obj, ki + pat.len);
    if (i >= obj.len or obj[i] != ':') return allocator.dupe(u8, "");
    i = skipWs(obj, i + 1);
    if (i >= obj.len or obj[i] != '"') return allocator.dupe(u8, "");
    i += 1;
    const start = i;
    while (i < obj.len and obj[i] != '"') i += 1;
    return allocator.dupe(u8, obj[start..i]);
}

fn fieldInt(obj: []const u8, key: []const u8, fallback: i32) i32 {
    var pat_buf: [32]u8 = undefined;
    const pat = std.fmt.bufPrint(&pat_buf, "\"{s}\"", .{key}) catch return fallback;
    const ki = std.mem.indexOf(u8, obj, pat) orelse return fallback;
    var i = skipWs(obj, ki + pat.len);
    if (i >= obj.len or obj[i] != ':') return fallback;
    i = skipWs(obj, i + 1);
    const begin = i;
    if (i < obj.len and obj[i] == '-') i += 1;
    while (i < obj.len and obj[i] >= '0' and obj[i] <= '9') i += 1;
    if (i == begin) return fallback;
    return std.fmt.parseInt(i32, obj[begin..i], 10) catch fallback;
}

/// 解析助战配置 JSON（字段：servant_id / template / max_refresh）；空串返回默认配置。
pub fn parseConfig(allocator: std.mem.Allocator, json: []const u8) ParseError!Config {
    if (std.mem.trim(u8, json, " \t\r\n").len == 0) return .{};
    return .{
        .servant_id = fieldInt(json, "servant_id", 0),
        .template = try fieldString(allocator, json, "template"),
        .max_refresh = @intCast(std.math.clamp(fieldInt(json, "max_refresh", 3), 0, 99)),
    };
}

/// 在助战列表里找并点击目标（命中中心）；返回 true 表示已发起选择，
/// 后续是否真正进入编队由调用方 waitFormation 复核（fail-closed）。
pub fn choose(ctx: *context.Context, detect: *detect_mod.Detect, cfg: *const Config, timeout_ms: i64) bool {
    const io = ctx.deps.io;
    const start_ns = std.Io.Timestamp.now(io, .awake).toNanoseconds();
    var refreshes: u32 = 0;
    while (!ctx.isCancelled()) {
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(300);
            continue;
        };
        if (detect.isBattleFormation()) return true;
        if (detect.isNoFriend()) {
            if (refreshes >= cfg.max_refresh) {
                ctx.log("error", "好友刷新达到上限仍无可用助战，停机");
                return false;
            }
            keys.tapCenter(ctx, keys.supportRefreshRect());
            _ = ctx.sleepMs(500);
            refreshes += 1;
            continue;
        }
        if (detect.isChooseFriend()) {
            // 1) 指定模板名；2) 定向从者头像；3) 旗标行锚点（点同行卡体中心）。
            if (cfg.template.len > 0) {
                if (detect.findFriend(cfg.template)) |p| return tapHit(ctx, p);
                ctx.logf("warn", "助战列表未见模板 {s}，继续查找", .{cfg.template});
            }
            if (cfg.servant_id > 0) {
                var name_buf: [64]u8 = undefined;
                const name = std.fmt.bufPrint(&name_buf, "servant_face/f_{d}", .{cfg.servant_id}) catch "";
                if (name.len > 0) {
                    if (detect.findFriend(name)) |p| return tapHit(ctx, p);
                }
            }
            const flag_roi = vision.Rect{ .x = 1092, .y = 165, .w = 101, .h = 545 };
            if (detect.find("support/npcflag", flag_roi, 0.1)) |p| {
                // 旗标在卡右侧，卡体中心向左偏移（偏移量随列表布局，取 MaaFgo 同款左移后点卡体中部）。
                const n = vision.toNormalized(p.x - 520, p.y);
                ctx.tap(n.x, n.y) catch {};
                return true;
            }
            if (detect.find("support/npc", flag_roi, 0.1)) |p| {
                const n = vision.toNormalized(p.x - 520, p.y);
                ctx.tap(n.x, n.y) catch {};
                return true;
            }
            ctx.log("error", "助战界面无法定位条目（模板缺失或布局变化），停机");
            return false;
        }
        _ = ctx.sleepMs(300);
        if (timeout_ms > 0) {
            const elapsed_ns = std.Io.Timestamp.now(io, .awake).toNanoseconds() - start_ns;
            if (elapsed_ns > @as(i128, @intCast(timeout_ms)) * 1_000_000) {
                ctx.log("error", "助战选择超时，停机");
                return false;
            }
        }
    }
    return false;
}

fn tapHit(ctx: *context.Context, p: detect_mod.HitPoint) bool {
    const n = vision.toNormalized(p.x, p.y);
    ctx.tap(n.x, n.y) catch {};
    _ = ctx.sleepMs(1500);
    return true;
}

// ---- 行为测试：合成助战界面 + 定向头像命中 ----

const FakeDevice = struct {
    alloc: std.mem.Allocator,
    frame_pix: []const u8,
    taps: std.ArrayList([2]i32) = .empty,

    fn asDevice(self: *FakeDevice) @import("../device.zig").Device {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: @import("../device.zig").VTable = .{
        .screenshot = shotFn,
        .tap = tapFn,
        .swipe = noopSwipe,
        .key = noopKey,
        .text = noopText,
        .launch_app = noopApp,
        .stop_app = noopApp,
    };

    fn shotFn(ptr: *anyopaque, alloc: std.mem.Allocator) @import("../device.zig").CallError!vision.RgbaImage {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        return .{
            .width = vision.standard_width,
            .height = vision.standard_height,
            .pix = try alloc.dupe(u8, self.frame_pix),
        };
    }

    fn tapFn(ptr: *anyopaque, x: f64, y: f64) @import("../device.zig").CallError!void {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        try self.taps.append(self.alloc, .{
            @intFromFloat(x * @as(f64, @floatFromInt(vision.standard_width))),
            @intFromFloat(y * @as(f64, @floatFromInt(vision.standard_height))),
        });
    }

    fn noopSwipe(_: *anyopaque, _: f64, _: f64, _: f64, _: f64, _: i32) @import("../device.zig").CallError!void {}
    fn noopKey(_: *anyopaque, _: i32) @import("../device.zig").CallError!void {}
    fn noopText(_: *anyopaque, _: []const u8) @import("../device.zig").CallError!void {}
    fn noopApp(_: *anyopaque, _: []const u8) @import("../device.zig").CallError!void {}
};

test "choose 定向从者头像命中并点中心" {
    const alloc = std.testing.allocator;
    var store = @import("../templates.zig").TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
    defer store.deinit();
    store.region = "cn";

    // 噪声底帧。
    const pix = try alloc.alloc(u8, 1280 * 720 * 4);
    defer alloc.free(pix);
    var yy: u32 = 0;
    while (yy < 720) : (yy += 1) {
        var xx: u32 = 0;
        while (xx < 1280) : (xx += 1) {
            const i = (@as(usize, yy) * 1280 + xx) * 4;
            const h1: u32 = (xx *% 374761393 +% yy *% 668265263) ^ ((xx *% 2246822519) ^ (yy *% 3266489917));
            pix[i] = @intCast((h1 >> 13) & 0xff);
            pix[i + 1] = @intCast((h1 >> 5) & 0xff);
            pix[i + 2] = @intCast(h1 & 0xff);
            pix[i + 3] = 255;
        }
    }
    const paste = struct {
        fn call(a: std.mem.Allocator, s: *@import("../templates.zig").TemplateStore, frame: *vision.RgbaImage, name: []const u8, atx: i32, aty: i32) !void {
            var img = try s.loadImage(name);
            defer img.deinit(a);
            var py: u32 = 0;
            while (py < img.height) : (py += 1) {
                var px: u32 = 0;
                while (px < img.width) : (px += 1) {
                    const si = (@as(usize, py) * img.width + px) * 4;
                    if (img.pix[si + 3] < 128) continue;
                    const di = (@as(usize, @intCast(aty + @as(i32, @intCast(py)))) * 1280 + @as(usize, @intCast(atx + @as(i32, @intCast(px))))) * 4;
                    frame.pix[di] = img.pix[si];
                    frame.pix[di + 1] = img.pix[si + 1];
                    frame.pix[di + 2] = img.pix[si + 2];
                    frame.pix[di + 3] = 255;
                }
            }
        }
    };
    var frame = vision.RgbaImage{ .width = 1280, .height = 720, .pix = pix };
    paste.call(alloc, &store, &frame, "choosefriend", 1189, 190) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    paste.call(alloc, &store, &frame, "servant_face/f_1000010", 300, 300) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };

    var fake = FakeDevice{ .alloc = alloc, .frame_pix = pix };
    defer fake.taps.deinit(alloc);
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{
        .allocator = alloc,
        .io = std.testing.io,
        .device = fake.asDevice(),
        .templates = &store,
        .token = &token,
    });
    defer ctx.deinit();
    var detect = detect_mod.Detect.init(&ctx);
    defer detect.deinit();

    const cfg = Config{ .servant_id = 1000010 };
    try std.testing.expect(choose(&ctx, &detect, &cfg, 0));
    try std.testing.expectEqual(@as(usize, 1), fake.taps.items.len);
    var face = try store.loadImage("servant_face/f_1000010");
    defer face.deinit(alloc);
    const want_x: i32 = 300 + @as(i32, @intCast(face.width / 2));
    const want_y: i32 = 300 + @as(i32, @intCast(face.height / 2));
    try std.testing.expect(@abs(fake.taps.items[0][0] - want_x) <= 3);
    try std.testing.expect(@abs(fake.taps.items[0][1] - want_y) <= 3);
}

test "parseConfig 解析与默认值" {
    const alloc = std.testing.allocator;
    var cfg = try parseConfig(alloc, "{\"servant_id\":1000100,\"template\":\"servant_face/f_1000100\",\"max_refresh\":2}");
    defer cfg.deinit(alloc);
    try std.testing.expectEqual(@as(i32, 1000100), cfg.servant_id);
    try std.testing.expectEqualStrings("servant_face/f_1000100", cfg.template);
    try std.testing.expectEqual(@as(u32, 2), cfg.max_refresh);
    var empty = try parseConfig(alloc, "  ");
    defer empty.deinit(alloc);
    try std.testing.expectEqual(@as(i32, 0), empty.servant_id);
    try std.testing.expectEqual(@as(u32, 3), empty.max_refresh);
}
