//! 地图导航（Phase 4，2026-12-13）：主界面 → 章节列表 → 章节地图 → 地点关卡列表 → 助战。
//!
//! 两条路径：
//! 1. 带目标（`chapter` / `quest` 选项）：FGO-py `fgoReishift` 数据驱动选关——
//!    `map/entrance/<章节>` 模板逐级进入章节，`map/atlas/<章>-<节>` 反查地图相机，
//!    `tables/places.tsv` 坐标决定平移/点击点；章节列表与地点列表都有界滚动、
//!    重复屏判定与 fail-closed。决策层见 `nav_route.zig`，相机层见 `nav_atlas.zig`。
//! 2. 无目标：保留旧路径（在当前可见章节地图上找 `quest_node_mark`），
//!    与 farm 的助战/结算接管点不变。
//!
//! 识别驱动纪律：所有点击来自模板命中中心、atlas 相机确认后的目录坐标、
//! 或已确认关卡列表首项的固定行矩形；没有任何裸坐标点击。
//! 模板来源：`map/entrance/*`、`map/atlas/*`、`map/*.png` 取 FGO-py（AGPL-3.0，
//! 见 assets/templates/README.md）；`map/chapter_entry` 等为 MuMu 实测裁剪。
//! 特殊地图：Mictlan（LB7 竖井）/Ordael（奥尔加玛丽）按 FGO-py 的固定点
//! 序列落地（用户 2026-12-13 决定固定点可用）；仍先过 waitMain/nav_guard，
//! 危险弹窗照常零点击停机。

const std = @import("std");
const context = @import("context.zig");
const vision = @import("../vision.zig");
const keys = @import("keys.zig");
const nav_guard = @import("nav_guard.zig");
const nav_route = @import("nav_route.zig");
const nav_atlas = @import("nav_atlas.zig");
const places = @import("places.zig");
const detect_mod = @import("detect.zig");

const r_menu = vision.Rect{ .x = 1104, .y = 613, .w = 163, .h = 63 };
const r_back = vision.Rect{ .x = 0, .y = 0, .w = 300, .h = 140 };
const r_chapter = vision.Rect{ .x = 1000, .y = 100, .w = 280, .h = 360 };
const r_node = vision.Rect{ .x = 0, .y = 80, .w = 1000, .h = 620 };
const r_enter = vision.Rect{ .x = 850, .y = 120, .w = 420, .h = 180 };
const r_friend = vision.Rect{ .x = 0, .y = 150, .w = 1280, .h = 570 };
const r_attack = vision.Rect{ .x = 1155, .y = 635, .w = 55, .h = 47 };
const r_drop = vision.Rect{ .x = 110, .y = 30, .w = 154, .h = 46 };
const r_continue = vision.Rect{ .x = 704, .y = 530, .w = 272, .h = 88 };
/// FGO-py `findChapter` ROI。
const r_chapter_search = vision.Rect{ .x = 640, .y = 90, .w = 590, .h = 510 };
/// FGO-py `isQuestFreeContains` / `isQuestFreeFirst` ROI。
const r_quest_free = vision.Rect{ .x = 1075, .y = 115, .w = 36, .h = 460 };
const r_quest_free_first = vision.Rect{ .x = 1075, .y = 115, .w = 36, .h = 155 };

pub const Options = struct {
    chapter: []const u8 = "",
    quest: []const u8 = "",
};

fn nowMs(ctx: *const context.Context) i64 {
    const t = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds();
    return @intCast(@divTrunc(t, 1_000_000));
}

fn tapHit(ctx: *context.Context, h: context.MatchHit) void {
    keys.tapCenter(ctx, .{ .x = h.x, .y = h.y, .w = 1, .h = 1 });
}

fn tapScreen(ctx: *context.Context, p: nav_route.ScreenPoint) void {
    ctx.tap(p.x / 1280.0, p.y / 720.0) catch |err|
        ctx.techLogf("warn", "点击失败: {s}", .{@errorName(err)});
}

fn swipeScreen(ctx: *context.Context, from: nav_route.ScreenPoint, to: nav_route.ScreenPoint, ms: i32) void {
    ctx.swipe(from.x / 1280.0, from.y / 720.0, to.x / 1280.0, to.y / 720.0, ms) catch |err|
        ctx.techLogf("warn", "滑动失败: {s}", .{@errorName(err)});
}

fn onMain(ctx: *const context.Context) bool {
    return ctx.match("menu", r_menu, 0.05).found and
        !ctx.match("summon/back", r_back, 0.05).found;
}

/// 助战选择：模板命中 + 右上角「助战」OCR 二次确认，避免章节地图误判。
fn atSupport(ctx: *const context.Context) bool {
    if (!ctx.match("choosefriend", r_friend, 0.1).found) return false;
    const text = ctx.ocrText(.{ .x = 950, .y = 0, .w = 330, .h = 100 }) catch return false;
    defer ctx.deps.allocator.free(text);
    return std.mem.indexOf(u8, text, "助战") != null;
}

/// 胜利结算态（模板识别）：交回 farm 的 settleBattle 统一推进。
fn atSettle(ctx: *const context.Context) bool {
    const items = [_]struct { name: []const u8, roi: vision.Rect }{
        .{ .name = "settle/result_title", .roi = .{ .x = 400, .y = 0, .w = 480, .h = 120 } },
        .{ .name = "settle/tap_hint", .roi = .{ .x = 350, .y = 580, .w = 580, .h = 120 } },
        .{ .name = "settle/loot_title", .roi = .{ .x = 0, .y = 20, .w = 900, .h = 100 } },
        .{ .name = "settle/continue_title", .roi = .{ .x = 200, .y = 60, .w = 900, .h = 120 } },
    };
    for (items) |it| {
        if (ctx.match(it.name, it.roi, 0.15).found) return true;
    }
    return false;
}

fn inBattleOrContinue(ctx: *const context.Context) bool {
    return ctx.match("attack", r_attack, 0.05).found or
        ctx.match("battlecontinue", r_continue, 0.05).found;
}

fn refreshOrLog(ctx: *context.Context) bool {
    _ = ctx.refresh() catch {
        _ = ctx.sleepMs(350);
        return false;
    };
    return true;
}

const GuardResult = enum { ok, handled, danger };

/// 弹窗全序仲裁：危险零点击停机；安全提示点已识别按钮区域中心。
fn guardStep(ctx: *context.Context) GuardResult {
    switch (nav_guard.probe(ctx, ctx.deps.allocator, false) catch nav_guard.GuardDecision.none) {
        .pause_danger => |d| {
            ctx.logf("error", "导航暂停: {s}", .{d.reason});
            return .danger;
        },
        .dismiss => |d| {
            ctx.logf("info", "{s}", .{d.message});
            ctx.tap(d.point.x, d.point.y) catch {};
            _ = ctx.sleepMs(700);
            return .handled; // 本帧已处理，调用方重新抓帧
        },
        .none => return .ok,
    }
}

/// FGO-py KEYMAP 空格键 (1231,687)：主界面/抽屉的「开始/确认」按钮矩形。
fn spaceRect() keys.Rect {
    return keys.Rect{ .x = 1231 - 25, .y = 687 - 20, .w = 50, .h = 40 };
}

fn ocrSignature(ctx: *context.Context, roi: vision.Rect) ?u64 {
    const text = ctx.ocrText(roi) catch return null;
    defer ctx.deps.allocator.free(text);
    var compact: [2048]u8 = undefined;
    var n: usize = 0;
    for (text) |c| {
        if (c == ' ' or c == '\t' or c == '\r' or c == '\n') continue;
        if (n >= compact.len) break;
        compact[n] = c;
        n += 1;
    }
    if (n == 0) return null;
    return std.hash.Wyhash.hash(0, compact[0..n]);
}

fn waitMain(ctx: *context.Context) bool {
    const start = nowMs(ctx);
    while (!ctx.isCancelled()) {
        if (nowMs(ctx) - start > 120_000) {
            ctx.log("error", "等待主界面超时");
            return false;
        }
        if (!refreshOrLog(ctx)) continue;
        switch (guardStep(ctx)) {
            .danger => return false,
            .handled => continue,
            .ok => {},
        }
        var detect = detect_mod.Detect.init(ctx);
        defer detect.deinit();
        if (atSupport(ctx)) {
            ctx.log("info", "已在助战选择，无需导航");
            return true;
        }
        if (atSettle(ctx) or inBattleOrContinue(ctx)) {
            ctx.log("warn", "当前在战斗/结算流程，地图导航中止");
            return false;
        }
        if (detect.isMainInterface()) return true;
        _ = ctx.sleepMs(350);
    }
    return false;
}

/// 从主界面打开剧情/章节列表（FGO-py `goto` 同序）：
/// 空格 → 若终端已展开再空格，否则点抽屉里的「剧情」按钮。
fn openStoryList(ctx: *context.Context) bool {
    var detect = detect_mod.Detect.init(ctx);
    defer detect.deinit();
    if (!detect.isMainInterface()) {
        ctx.log("error", "开始地图导航前请先回到主界面");
        return false;
    }
    keys.tapCenter(ctx, spaceRect());
    _ = ctx.sleepMs(700);
    if (!refreshOrLog(ctx)) return false;

    if (detect.isTerminal()) {
        ctx.log("info", "终端已展开，确认进入章节列表");
        keys.tapCenter(ctx, spaceRect());
    } else {
        ctx.log("info", "打开剧情列表");
        keys.tapCenter(ctx, keys.storyDrawerRect());
    }
    _ = ctx.sleepMs(1600);
    return refreshOrLog(ctx);
}

/// 把列表滚回顶部（FGO-py 在 findChapter 前先回顶）。
/// 章节列表可能很长，给 12 屏余量；地点关卡列表通常 4 屏足够。
fn scrollListToTop(ctx: *context.Context, screens: usize) void {
    var i: usize = 0;
    while (i < screens) : (i += 1) {
        swipeScreen(ctx, .{ .x = 1000, .y = 200 }, .{ .x = 1000, .y = 600 }, 350);
        _ = ctx.sleepMs(400);
    }
}

/// 在章节列表中逐屏找 `<chapter>` 入口并点击。成功 = 已点击（不保证目标页已加载）。
fn seekAndTapEntrance(ctx: *context.Context, path: places.Path, n: usize) bool {
    var name_buf: [32]u8 = undefined;
    const entrance = places.entranceName(path, n, &name_buf) orelse return false;
    var template_buf: [96]u8 = undefined;
    const template = std.fmt.bufPrint(&template_buf, "map/entrance/{s}", .{entrance}) catch return false;

    var path_buf: [24]u8 = undefined;
    ctx.logf("info", "寻找章节入口 {s}", .{places.formatPath(path, &path_buf)});
    const store = ctx.deps.templates orelse {
        ctx.log("error", "模板库未配置，无法寻找章节入口");
        return false;
    };
    _ = store.load(template) catch {
        ctx.logf("error", "缺少章节入口模板 {s}，请先补模板后重试", .{template});
        return false;
    };
    scrollListToTop(ctx, 12);

    var search = nav_route.ListSearch{};
    while (!ctx.isCancelled()) {
        if (!refreshOrLog(ctx)) continue;
        switch (guardStep(ctx)) {
            .danger => return false,
            .handled => continue,
            .ok => {},
        }
        const hit = ctx.match(template, r_chapter_search, 0.05);
        const action = search.next(hit.found, ocrSignature(ctx, r_chapter_search));
        switch (action) {
            .tap => {
                ctx.logf("info", "进入章节入口 {s}", .{entrance});
                tapHit(ctx, hit);
                _ = ctx.sleepMs(1800);
                return true;
            },
            .scroll_down => {
                swipeScreen(ctx, .{ .x = 1000, .y = 600 }, .{ .x = 1000, .y = 200 }, 350);
                _ = ctx.sleepMs(450);
            },
            .wait => {
                _ = ctx.sleepMs(300);
            },
            .exhausted => {
                ctx.logf("error", "章节列表中未找到「{s}」，请确认章节已开放且编号正确", .{entrance});
                return false;
            },
            .uncertain => {
                ctx.logf("error", "未能读清章节列表（寻找 {s}），请确认画面停在剧情列表后重试", .{entrance});
                return false;
            },
        }
    }
    return false;
}

fn waitBrief(ctx: *context.Context) void {
    _ = ctx.sleepMs(300);
}

fn dragStep(ctx: *context.Context, d: nav_route.Drag) void {
    swipeScreen(ctx, d.from, d.to, 350);
    _ = ctx.sleepMs(450);
}

/// FGO-py `Mictlan.__call__` 固定序列：等主界面 → 电梯两步 → 点地点。
/// LB7 竖井没有 atlas；按用户 2026-12-13 决定先搬固定点。
fn doMictlan(ctx: *context.Context, entry: places.Entry) bool {
    if (!waitMain(ctx)) return false;
    _ = ctx.sleepMs(1600);
    if (entry.floor > 8) {
        ctx.log("error", "Mictlan 楼层非法（应为 0..8），停机");
        return false;
    }
    const floor: usize = entry.floor;
    const pick_order = [_]usize{ 1, 2, 3, 4, 5, 6, 7, 8, 7 };
    const pick = pick_order[floor];
    ctx.techLogf("info", "Mictlan 竖井：先点第 {d} 层，再点第 {d} 层", .{ pick + 1, floor + 1 });
    keys.tapCenter(ctx, keys.elevatorRect(pick));
    _ = ctx.sleepMs(2000);
    keys.tapCenter(ctx, keys.elevatorRect(floor));
    _ = ctx.sleepMs(2000);
    if (entry.x <= 0 or entry.y <= 0) {
        ctx.logf("error", "Mictlan 地点坐标为空，停在第 {d} 层", .{floor + 1});
        return false;
    }
    ctx.techLogf("info", "点击 Mictlan 地点 ({d},{d})", .{ entry.x, entry.y });
    tapScreen(ctx, .{ .x = @floatFromInt(entry.x), .y = @floatFromInt(entry.y) });
    _ = ctx.sleepMs(1500);
    return true;
}

/// FGO-py `OrdaelCall.__call__` 固定序列：地标 → 小地图方向键 → 地点。
/// `5-1` 这类中间前缀会先用地标+落点进入章节地图，后续照常走 atlas。
fn doOrdael(ctx: *context.Context, entry: places.Entry) bool {
    if (!waitMain(ctx)) return false;
    if (entry.landmark > 2) {
        ctx.log("error", "Ordael 地标序号非法（应为 0..2），停机");
        return false;
    }
    _ = ctx.sleepMs(1000);
    ctx.techLogf("info", "Ordael 地标 {d}", .{entry.landmark});
    keys.tapCenter(ctx, keys.ordaelLandmarkRect(entry.landmark));
    _ = ctx.sleepMs(1600);
    if (entry.x <= 0 or entry.y <= 0) {
        ctx.log("info", "Ordael 地标无落点，停在地标页");
        return true;
    }

    keys.tapCenter(ctx, keys.mapOverlayRect());
    _ = ctx.sleepMs(1000);
    const move_len: usize = entry.move_len;
    var i: usize = 0;
    while (i < move_len and i < 4) : (i += 1) {
        const count: u8 = @min(entry.move[i], 8);
        var j: u8 = 0;
        while (j < count) : (j += 1) {
            keys.tapCenter(ctx, keys.mapArrowRect(i));
            _ = ctx.sleepMs(1000);
        }
    }
    ctx.techLogf("info", "点击 Ordael 地点 ({d},{d})", .{ entry.x, entry.y });
    tapScreen(ctx, .{ .x = @floatFromInt(entry.x), .y = @floatFromInt(entry.y) });
    _ = ctx.sleepMs(1500);
    return true;
}

/// 在章节地图上把目标地点平移进可点区域并点击。
/// `entry.x/y` 是 atlas 像素坐标；相机位置由 atlas 反查得到。
fn panAndTapSpot(ctx: *context.Context, entry: places.Entry) bool {
    const store = ctx.deps.templates orelse {
        ctx.log("error", "模板库未配置，无法定位地图相机");
        return false;
    };
    if (entry.path.len < 2) return false;
    if (entry.x <= 0 or entry.y <= 0) {
        ctx.log("error", "地点坐标无效，停止导航");
        return false;
    }
    var camera = nav_atlas.Camera.init(
        ctx.deps.allocator,
        ctx.deps.io,
        store,
        entry.path.parts[0],
        entry.path.parts[1],
    ) catch |err| {
        switch (err) {
            error.AtlasMissing => ctx.logf("error", "缺少地图 atlas（{d}-{d}），无法定位相机", .{
                entry.path.parts[0], entry.path.parts[1],
            }),
            error.MatcherUnavailable => ctx.log("error", "OpenCV shim 不可用，地图相机定位 fail-closed"),
            error.OutOfMemory => ctx.log("error", "内存不足，地图相机定位失败"),
        }
        return false;
    };
    defer camera.deinit();

    var path_buf: [24]u8 = undefined;
    ctx.logf("info", "进入章节地图，目标地点 {s}", .{places.formatPath(entry.path, &path_buf)});

    // 先尝试直接定位；若 4 帧内定不到相机，认为还在地图非全屏视图，
    // 点一次「地图」开关（FGO-py Map.__call__ 的 \xBF）。不盲点第二次。
    var cam: ?nav_atlas.Located = null;
    var attempts: u32 = 0;
    var toggled = false;
    while (attempts < 20 and !ctx.isCancelled()) : (attempts += 1) {
        if (!refreshOrLog(ctx)) continue;
        switch (guardStep(ctx)) {
            .danger => return false,
            .handled => continue,
            .ok => {},
        }
        cam = camera.locate(ctx.deps.allocator, ctx.frame().?, 0.5) catch null;
        if (cam != null) break;
        if (!toggled and attempts >= 4) {
            var detect = detect_mod.Detect.init(ctx);
            defer detect.deinit();
            if (!detect.isMainInterface()) {
                ctx.log("error", "未能确认章节地图（menu 模板不在场），停止导航保留现场");
                return false;
            }
            ctx.log("info", "打开章节地图视图");
            keys.tapCenter(ctx, keys.mapModeRect());
            toggled = true;
            _ = ctx.sleepMs(900);
            continue;
        }
        _ = ctx.sleepMs(400);
    }
    const first_cam = cam orelse {
        ctx.logf("error", "atlas 相机定位失败（最后分数 {d:.3}），请确认已打开章节地图后重试", .{camera.last_score});
        return false;
    };
    ctx.techLogf("info", "atlas 相机定位成功 score={d:.3}（({d:.0},{d:.0})）", .{
        first_cam.score, first_cam.x, first_cam.y,
    });

    // atlas 原始像素 / 0.3 才是 places.tsv 的地图坐标体系。
    const coord_w: u32 = @intFromFloat(@as(f64, @floatFromInt(camera.atlas.width)) / nav_atlas.screen_scale + 0.5);
    const coord_h: u32 = @intFromFloat(@as(f64, @floatFromInt(camera.atlas.height)) / nav_atlas.screen_scale + 0.5);
    var planner = nav_route.PanPlanner.init(coord_w, coord_h);
    var steps: u32 = 0;
    var locate_failures: u32 = 0;
    while (steps < 40 and !ctx.isCancelled()) : (steps += 1) {
        if (!refreshOrLog(ctx)) continue;
        switch (guardStep(ctx)) {
            .danger => return false,
            .handled => continue,
            .ok => {},
        }
        const now_cam = camera.locate(ctx.deps.allocator, ctx.frame().?, 0.5) catch null;
        if (now_cam == null) {
            locate_failures += 1;
            if (locate_failures >= 6) {
                ctx.logf("error", "地图相机连续定位失败（最后分数 {d:.3}），停机保留现场", .{camera.last_score});
                return false;
            }
            _ = ctx.sleepMs(350);
            continue;
        }
        locate_failures = 0;
        const action = planner.next(
            .{ .x = now_cam.?.x, .y = now_cam.?.y },
            .{ .x = @floatFromInt(entry.x), .y = @floatFromInt(entry.y) },
        );
        switch (action) {
            .tap => |p| {
                ctx.techLogf("info", "点击地图地点 ({d:.0},{d:.0})", .{ p.x, p.y });
                // FGO-py Map.__call__ / 旧 Go mapPlace：平移到位后先空格两次
                // （确认/展开地图），再点地点；两次空格均有 atlas 相机识别证据。
                keys.tapCenter(ctx, spaceRect());
                _ = ctx.sleepMs(300);
                keys.tapCenter(ctx, spaceRect());
                _ = ctx.sleepMs(300);
                tapScreen(ctx, p);
                _ = ctx.sleepMs(1500);
                return true;
            },
            .drag => |d| dragStep(ctx, d),
            .wait => waitBrief(ctx),
            .failed => {
                ctx.log("error", "地图平移达到上限仍未能把目标地点移入可点区域，停机保留现场");
                return false;
            },
        }
    }
    ctx.log("error", "地图平移步数超限，停机保留现场");
    return false;
}

/// 地点关卡列表：把 `map/<chapter>` 图标滚到首行，再点目标行（0..2）。
/// 行点击前必须有图标命中证据（FGO-py `isQuestFreeFirst` 同序）。
fn selectQuestRowAndHandOff(ctx: *context.Context, path: places.Path, row_index: usize) bool {
    const part: u16 = if (path.parts[0] == 4) 3 else path.parts[0];
    var icon_buf: [32]u8 = undefined;
    const icon = std.fmt.bufPrint(&icon_buf, "map/{d}", .{part}) catch return false;
    const store = ctx.deps.templates orelse {
        ctx.log("error", "模板库未配置，无法识别地点关卡列表");
        return false;
    };
    _ = store.load(icon) catch {
        ctx.logf("error", "缺少 Free Quest 图标模板 {s}，请先补模板后重试", .{icon});
        return false;
    };

    // 先等地点关卡列表出现（或已经直接进了助战/结算）。
    var wait_loops: u32 = 0;
    var saw_list = false;
    while (wait_loops < 20 and !ctx.isCancelled()) : (wait_loops += 1) {
        if (!refreshOrLog(ctx)) continue;
        switch (guardStep(ctx)) {
            .danger => return false,
            .handled => continue,
            .ok => {},
        }
        if (atSupport(ctx) or atSettle(ctx) or inBattleOrContinue(ctx)) return true;
        if (ctx.match(icon, r_quest_free, 0.05).found) {
            saw_list = true;
            break;
        }
        const enter = ctx.match("map/quest_enter", r_enter, 0.25);
        if (enter.found) {
            tapHit(ctx, enter);
            _ = ctx.sleepMs(1500);
            continue;
        }
        _ = ctx.sleepMs(400);
    }
    if (!saw_list) {
        ctx.log("error", "点击地图地点后未识别到关卡列表，停机保留现场");
        return false;
    }

    scrollListToTop(ctx, 4);
    var last_sig: ?u64 = null;
    var repeats: u8 = 0;
    var swipes: u32 = 0;
    while (swipes < 40 and !ctx.isCancelled()) : (swipes += 1) {
        if (!refreshOrLog(ctx)) continue;
        switch (guardStep(ctx)) {
            .danger => return false,
            .handled => continue,
            .ok => {},
        }
        if (atSupport(ctx) or atSettle(ctx) or inBattleOrContinue(ctx)) return true;

        const enter = ctx.match("map/quest_enter", r_enter, 0.25);
        if (enter.found) {
            tapHit(ctx, enter);
            _ = ctx.sleepMs(1500);
            continue;
        }

        if (ctx.match(icon, r_quest_free_first, 0.05).found) {
            ctx.techLogf("info", "点击关卡列表第 {d} 行", .{row_index + 1});
            keys.tapCenter(ctx, keys.questRowRect(row_index));
            _ = ctx.sleepMs(1400);
            // 若图标仍在首行，说明第一次点击只选中了行；再点一次进入（证据仍是图标）。
            if (refreshOrLog(ctx) and ctx.match(icon, r_quest_free_first, 0.05).found) {
                ctx.techLog("info", "关卡行未切换，重试一次");
                keys.tapCenter(ctx, keys.questRowRect(row_index));
                _ = ctx.sleepMs(1400);
            }
            return handOffToSupport(ctx);
        }

        if (ctx.match(icon, r_quest_free, 0.05).found) {
            // 图标已在可视区但不在首行：小幅上滑，把它带到首行。
            swipeScreen(ctx, .{ .x = 1000, .y = 395 }, .{ .x = 1000, .y = 300 }, 300);
            _ = ctx.sleepMs(350);
            continue;
        }

        const sig = ocrSignature(ctx, .{ .x = 900, .y = 100, .w = 360, .h = 520 });
        if (sig != null and last_sig != null and sig.? == last_sig.?) {
            repeats += 1;
            if (repeats >= 3) {
                ctx.logf("error", "地点关卡列表已扫到底，未找到章节 {d} 的 Free Quest", .{part});
                return false;
            }
        } else {
            last_sig = sig;
            repeats = 0;
        }
        swipeScreen(ctx, .{ .x = 1000, .y = 600 }, .{ .x = 1000, .y = 200 }, 350);
        _ = ctx.sleepMs(450);
    }
    ctx.logf("error", "扫描地点关卡列表超限，未找到章节 {d} 的 Free Quest", .{part});
    return false;
}

/// 从关卡面板/编队/列表走到助战（沿用旧导航的接管点）。
fn handOffToSupport(ctx: *context.Context) bool {
    const start = nowMs(ctx);
    while (!ctx.isCancelled()) {
        if (nowMs(ctx) - start > 120_000) {
            ctx.log("error", "等待助战选择超时");
            return false;
        }
        if (!refreshOrLog(ctx)) continue;
        switch (guardStep(ctx)) {
            .danger => return false,
            .handled => continue,
            .ok => {},
        }
        if (atSupport(ctx)) {
            ctx.log("info", "地图导航完成：已到助战选择");
            return true;
        }
        if (atSettle(ctx) or inBattleOrContinue(ctx)) {
            ctx.log("info", "已进入战斗/结算流程，交给 farm");
            return true;
        }
        const enter = ctx.match("map/quest_enter", r_enter, 0.25);
        if (enter.found) {
            ctx.log("info", "打开关卡面板");
            tapHit(ctx, enter);
            _ = ctx.sleepMs(1500);
            continue;
        }
        var detect = detect_mod.Detect.init(ctx);
        defer detect.deinit();
        if (detect.isChooseFriend()) {
            ctx.log("info", "地图导航完成：已到助战选择");
            return true;
        }
        if (detect.isBattleFormation()) {
            ctx.log("info", "已到编队界面，交给 farm");
            return true;
        }
        _ = ctx.sleepMs(450);
    }
    return false;
}

/// 带目标的数据驱动导航：FGO-py reishift 的逐级下钻语义。
fn targetedRun(ctx: *context.Context, path: places.Path) bool {
    // FGO-py reishift 对缺失的中间前缀是 no-op（例如 3-7 没有 list 3，
    // 直接由 list 3-7 进入）；但最终前缀必须存在，否则不能悄悄停在更浅的页面。
    const depth: usize = @min(path.len, 3);
    const final = places.findPrefix(path, depth) orelse {
        var buf: [24]u8 = undefined;
        ctx.logf("error", "导航表中没有「{s}」的最终路径，请核对章节/关卡编号", .{
            places.formatPath(path, &buf),
        });
        return false;
    };
    const nav_len: usize = depth;
    var n: usize = 1;
    var path_buf: [24]u8 = undefined;

    // 中间层允许 list 与 ordael（5-1 先地标进图，再走 atlas）；mictlan 只能作终点。
    n = 1;
    while (n < nav_len) : (n += 1) {
        const prefix = places.findPrefix(path, n) orelse continue;
        switch (prefix.kind) {
            .list, .ordael => {},
            .mictlan => {
                ctx.logf("error", "路径前缀「{s}」是 Mictlan 终点，不能作为中间层，停机", .{
                    places.formatPath(path, &path_buf),
                });
                return false;
            },
            .map => {
                ctx.logf("error", "路径前缀「{s}」是地图地点，不能作为中间层，停机", .{
                    places.formatPath(path, &path_buf),
                });
                return false;
            },
        }
    }

    if (!waitMain(ctx)) return false;
    if (atSupport(ctx)) return true;
    if (!openStoryList(ctx)) return false;

    n = 1;
    while (n <= nav_len) : (n += 1) {
        const entry = places.findPrefix(path, n) orelse continue;
        switch (entry.kind) {
            .list => {
                if (!seekAndTapEntrance(ctx, path, n)) return false;
            },
            .map => {
                if (!panAndTapSpot(ctx, entry)) return false;
                if (n == nav_len) {
                    const row_index: usize = if (path.len >= 4) @min(path.parts[3], 2) else 0;
                    return selectQuestRowAndHandOff(ctx, path, row_index);
                }
            },
            .mictlan => {
                if (!doMictlan(ctx, entry)) return false;
                if (n != nav_len) {
                    ctx.log("error", "Mictlan 不是目标终点，停机");
                    return false;
                }
                const row_index: usize = if (path.len >= 4) @min(path.parts[3], 2) else 0;
                return selectQuestRowAndHandOff(ctx, path, row_index);
            },
            .ordael => {
                if (!doOrdael(ctx, entry)) return false;
                if (n < nav_len) continue; // 5-1 地标只是进图，后续 map 前缀接管
                if (entry.x <= 0 or entry.y <= 0) return true; // 只有地标页
                if (path.len == 2) {
                    ctx.logf("info", "Ordael 地标已到章节地图「{s}」", .{
                        places.formatPath(path, &path_buf),
                    });
                    return true;
                }
                const row_index: usize = if (path.len >= 4) @min(path.parts[3], 2) else 0;
                return selectQuestRowAndHandOff(ctx, path, row_index);
            },
        }
    }

    if (final.kind == .list) {
        ctx.logf("info", "地图导航完成：已到章节列表「{s}」", .{places.formatPath(path, &path_buf)});
        return true;
    }
    return false;
}

/// 无目标：保留旧路径——从当前可见章节地图找节点并抵达助战。
fn legacyRun(ctx: *context.Context) bool {
    const start = nowMs(ctx);
    const timeout_ms: i64 = 180_000;
    var mark_pos: ?context.MatchHit = null;
    var last_step: []const u8 = "init";

    while (!ctx.isCancelled()) {
        if (nowMs(ctx) - start > timeout_ms) {
            ctx.logf("error", "地图导航超时（最后步骤 {s}）", .{last_step});
            return false;
        }
        if (!refreshOrLog(ctx)) continue;
        switch (guardStep(ctx)) {
            .danger => return false,
            .handled => continue,
            .ok => {},
        }

        if (atSettle(ctx)) {
            ctx.log("info", "处于胜利结算流程，交回 farm 推进");
            return true;
        }
        if (inBattleOrContinue(ctx)) {
            ctx.log("info", "已在战斗/连续出击对话框，无需导航，交给 farm");
            return true;
        }
        if (atSupport(ctx)) {
            ctx.log("info", "地图导航完成：已到助战选择");
            return true;
        }

        const enter = ctx.match("map/quest_enter", r_enter, 0.25);
        if (enter.found) {
            last_step = "quest_enter";
            tapHit(ctx, enter);
            _ = ctx.sleepMs(1800);
            continue;
        }

        if (mark_pos) |mp| {
            const pn = vision.toNormalized(mp.x + 13, mp.y - 27);
            ctx.tap(pn.x, pn.y) catch {};
            last_step = "quest_node";
            mark_pos = null;
            _ = ctx.sleepMs(1500);
            continue;
        }
        const mark = ctx.match("map/quest_node_mark", r_node, 0.25);
        if (mark.found) {
            last_step = "quest_node_mark";
            tapHit(ctx, mark);
            mark_pos = mark;
            _ = ctx.sleepMs(900);
            continue;
        }

        const chapter = ctx.match("map/chapter_entry", r_chapter, 0.25);
        if (chapter.found) {
            last_step = "chapter_entry";
            tapHit(ctx, chapter);
            mark_pos = null;
            _ = ctx.sleepMs(3500);
            continue;
        }

        if (onMain(ctx)) {
            last_step = "main_space";
            keys.tapCenter(ctx, spaceRect());
            _ = ctx.sleepMs(900);
            keys.tapCenter(ctx, spaceRect());
            _ = ctx.sleepMs(2200);
            continue;
        }

        _ = ctx.sleepMs(500);
    }
    return false;
}

/// 主入口。带 chapter/quest 时走数据驱动选关；都为空时保留旧路径。
pub fn run(ctx: *context.Context, opts: Options) bool {
    const text = if (opts.quest.len > 0) opts.quest else opts.chapter;
    if (text.len == 0) {
        ctx.log("info", "未指定 chapter/quest，按当前可见章节地图导航");
        return legacyRun(ctx);
    }
    const path = places.Path.parse(text) orelse {
        ctx.log("error", "章节/关卡编号格式不合法；示例：chapter=1-0，quest=1-0-0-0");
        return false;
    };
    var buf: [24]u8 = undefined;
    ctx.techLogf("info", "数据驱动选关：{s}", .{places.formatPath(path, &buf)});
    return targetedRun(ctx, path);
}
