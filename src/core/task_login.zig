//! 登录与关闭游戏（Phase 4，2026-12-13）。
//!
//! 登录：启动游戏（ADB 通道；MuMu 不支持时仅告警，等用户手动打开）→
//! 依次处理公告关闭 / 开始游戏 / 登录 / 更新资料 / 不收看 → 主界面。
//! 语义对照旧 Go 版 loginTask（源自 MaaFgo 登录流水线），但点击一律由模板命中
//! 中心驱动（`login/*` 模板；公告关闭按钮为固定 UI，命中公告模板后点矩形中心）。
//!
//! close-game：引擎直接调 Context.stopApp，本文件保留旧入口桩位以便文档索引。

const std = @import("std");
const context = @import("context.zig");
const keys = @import("keys.zig");
const vision = @import("../vision.zig");

pub const task_id = "login";
pub const close_game_id = "close-game";

pub const Options = struct {
    pkg: []const u8 = "",
    timeout_ms: i64 = 90_000,
};

const r_start = vision.Rect{ .x = 291, .y = 568, .w = 975 - 291, .h = 720 - 568 };
const r_enter = vision.Rect{ .x = 382, .y = 569, .w = 905 - 382, .h = 667 - 569 };
const r_noview = vision.Rect{ .x = 382, .y = 545, .w = 499 - 382, .h = 585 - 545 };
const r_update_start = vision.Rect{ .x = 400, .y = 500, .w = 500, .h = 200 };
const r_menu = vision.Rect{ .x = 1104, .y = 613, .w = 1267 - 1104, .h = 676 - 613 };
const r_network = vision.Rect{ .x = 703, .y = 529, .w = 974 - 703, .h = 597 - 529 };

fn tapMatch(ctx: *context.Context, name: []const u8, region: vision.Rect, threshold: f64) bool {
    const hit = ctx.match(name, region, threshold);
    if (!hit.found) return false;
    const n = vision.toNormalized(hit.x, hit.y);
    ctx.tap(n.x, n.y) catch |err| {
        ctx.logf("warn", "点击失败: {s}", .{@errorName(err)});
        return false;
    };
    ctx.logf("info", "已点击 {s}", .{name});
    return true;
}

/// 登录到主界面；返回 true 表示已到主界面（失败/超时返回 false）。
pub fn run(ctx: *context.Context, opts: Options) bool {
    const pkg = if (opts.pkg.len > 0) opts.pkg else "com.bilibili.fatego";
    if (ctx.launchApp(pkg)) |_| {
        ctx.logf("info", "已请求启动 {s}，等待登录", .{pkg});
    } else |err| {
        ctx.logf("warn", "启动游戏不可用（{s}），按已打开游戏继续等待主界面", .{@errorName(err)});
    }

    const timeout_ms: i64 = if (opts.timeout_ms > 0) opts.timeout_ms else 90_000;
    const start_ns = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds();
    while (!ctx.isCancelled()) {
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(800);
            continue;
        };
        if (ctx.match("menu", r_menu, 0.05).found) {
            ctx.log("info", "已登录到主界面");
            return true;
        }
        // 公告：整屏横幅，命中后点右上关闭固定钮（识别证据在公告模板本身）。
        if (ctx.match("login/notice", vision.default_rect, 0.1).found) {
            keys.tapCenter(ctx, keys.noticeCloseRect());
            _ = ctx.sleepMs(1800);
            continue;
        }
        if (tapMatch(ctx, "login/start", r_start, 0.1)) {
            _ = ctx.sleepMs(1800);
            continue;
        }
        if (tapMatch(ctx, "login/enter", r_enter, 0.1)) {
            _ = ctx.sleepMs(1800);
            continue;
        }
        if (tapMatch(ctx, "login/updatestart", r_update_start, 0.1)) {
            _ = ctx.sleepMs(1800);
            continue;
        }
        if (tapMatch(ctx, "login/noview", r_noview, 0.1)) {
            _ = ctx.sleepMs(1200);
            continue;
        }
        if (tapMatch(ctx, "networkerror", r_network, 0.05)) {
            _ = ctx.sleepMs(1200);
            continue;
        }
        _ = ctx.sleepMs(800);
        const elapsed_ns = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds() - start_ns;
        if (elapsed_ns > @as(i128, timeout_ms) * 1_000_000) {
            ctx.logf("error", "登录超时（{d}ms），请检查网络或手动登录后重试", .{timeout_ms});
            return false;
        }
    }
    return false;
}

test "task_login 选项默认值" {
    const testing = std.testing;
    const opts = Options{};
    try testing.expectEqual(@as(i64, 90_000), opts.timeout_ms);
    try testing.expectEqual(@as(usize, 0), opts.pkg.len);
}
