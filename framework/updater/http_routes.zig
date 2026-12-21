//! HTTP extension for the in-app self updater (framework-owned, game-agnostic).

const std = @import("std");
const api = @import("../protocol/api.zig");
const http_ext = @import("../protocol/http_extension.zig");
const service_mod = @import("service.zig");

fn statusForError(err: anyerror) std.http.Status {
    return switch (err) {
        error.Busy => .conflict,
        error.NoUpdate, error.NotReady, error.UpdateUnavailable => .conflict,
        error.InvalidFeedUrl => .bad_request,
        error.OutOfMemory => .internal_server_error,
        else => .bad_gateway,
    };
}

fn respondStatus(ctx: *http_ext.RouteContext, res: *http_ext.ResponseWriter) void {
    const svc = ctx.updater orelse {
        const body = std.json.Stringify.valueAlloc(ctx.alloc, api.UpdateStatus{}, .{}) catch {
            res.fail(ctx.alloc, .internal_server_error, "更新状态生成失败");
            return;
        };
        defer ctx.alloc.free(body);
        res.json(.ok, body);
        return;
    };
    const body = svc.statusJson(ctx.alloc) catch {
        res.fail(ctx.alloc, .internal_server_error, "更新状态生成失败");
        return;
    };
    defer ctx.alloc.free(body);
    res.json(.ok, body);
}

fn requireService(ctx: *http_ext.RouteContext, res: *http_ext.ResponseWriter) ?*service_mod.Service {
    if (ctx.updater) |svc| return svc;
    res.fail(ctx.alloc, .conflict, "当前不是安装版，无法使用应用内更新");
    return null;
}

fn handleStatus(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    respondStatus(ctx, res);
}

fn handleCheck(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    const svc = requireService(ctx, res) orelse return;
    svc.check() catch |err| {
        const msg = std.fmt.allocPrint(ctx.alloc, "检查更新失败: {s}", .{@errorName(err)}) catch "检查更新失败";
        defer ctx.alloc.free(msg);
        res.fail(ctx.alloc, statusForError(err), msg);
        return;
    };
    respondStatus(ctx, res);
}

fn handleDownload(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    const svc = requireService(ctx, res) orelse return;
    svc.startDownload() catch |err| {
        const msg = switch (err) {
            error.Busy => "已有下载正在进行",
            error.NoUpdate => "没有可用更新",
            else => "无法开始下载",
        };
        res.fail(ctx.alloc, statusForError(err), msg);
        return;
    };
    respondStatus(ctx, res);
}

fn handleCancel(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    const svc = requireService(ctx, res) orelse return;
    svc.cancelDownload();
    respondStatus(ctx, res);
}

fn handleApply(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    const svc = requireService(ctx, res) orelse return;
    svc.apply() catch |err| {
        const msg = switch (err) {
            error.NotReady => "更新包尚未下载完成",
            error.UpdateUnavailable => "当前版本不支持应用内更新",
            error.PlanWriteFailed => "无法写入更新计划",
            error.UpdaterSpawnFailed => "无法启动更新助手",
            else => "无法应用更新",
        };
        res.fail(ctx.alloc, statusForError(err), msg);
        return;
    };
    respondStatus(ctx, res);
}

pub const routes = [_]http_ext.Route{
    .{ .method = .GET, .path = api.update_status_route, .handler = handleStatus },
    .{ .method = .POST, .path = api.update_check_route, .handler = handleCheck },
    .{ .method = .POST, .path = api.update_download_route, .handler = handleDownload },
    .{ .method = .POST, .path = api.update_cancel_route, .handler = handleCancel },
    .{ .method = .POST, .path = api.update_apply_route, .handler = handleApply },
};

pub const extension = http_ext.Extension{ .routes = &routes };
