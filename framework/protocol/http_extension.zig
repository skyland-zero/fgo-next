//! 通用 HTTP 路由扩展接口。
//!
//! 游戏包可注册自己的路由（如编队/图鉴 API），通用 http_server 负责鉴权、CORS、
//! 核心路由分派与 404/405；扩展处理器只通过 ResponseWriter 写响应。

const std = @import("std");
const api = @import("api.zig");
const engine_mod = @import("../engine/engine.zig");
const updater_mod = @import("../updater/service.zig");

pub const Request = struct {
    method: std.http.Method,
    path: []const u8,
    target: []const u8,
    /// 底层请求；读取 body 会作废 head 切片，调用方读完 body 后勿再使用 path/target。
    raw: *std.http.Server.Request,

    pub const max_body_bytes: usize = 1 << 20;

    pub fn readBody(self: *const Request, alloc: std.mem.Allocator) ![]u8 {
        var buf: [4096]u8 = undefined;
        const r = try self.raw.readerExpectContinue(&buf);
        return r.allocRemaining(alloc, .limited(max_body_bytes)) catch |err| switch (err) {
            error.StreamTooLong => return error.PayloadTooLarge,
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.ReadFailed,
        };
    }

    pub fn queryParam(self: *const Request, name: []const u8) ?[]const u8 {
        const qpos = std.mem.indexOfScalar(u8, self.target, '?') orelse return null;
        var it = std.mem.splitScalar(u8, self.target[qpos + 1 ..], '&');
        while (it.next()) |pair| {
            const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
            if (std.mem.eql(u8, pair[0..eq], name)) return pair[eq + 1 ..];
        }
        return null;
    }
};

pub const RouteContext = struct {
    alloc: std.mem.Allocator,
    io: std.Io,
    engine: *engine_mod.Engine,
    updater: ?*updater_mod.Service = null,
};

pub const ResponseWriter = struct {
    req: *std.http.Server.Request,
    keep_alive: bool = false,

    pub fn json(self: *ResponseWriter, status: std.http.Status, body: []const u8) void {
        const headers = [_]std.http.Header{
            .{ .name = "content-type", .value = "application/json" },
            .{ .name = "access-control-allow-origin", .value = "*" },
            .{ .name = "access-control-allow-headers", .value = "X-Api-Token, Content-Type" },
        };
        self.req.respond(body, .{
            .status = status,
            .keep_alive = self.keep_alive,
            .extra_headers = &headers,
        }) catch {};
    }

    pub fn fail(self: *ResponseWriter, alloc: std.mem.Allocator, status: std.http.Status, msg: []const u8) void {
        var aw = std.Io.Writer.Allocating.init(alloc);
        defer aw.deinit();
        const w = &aw.writer;
        w.writeAll("{\"error\":\"") catch {
            self.json(status, "{\"error\":\"internal\"}\n");
            return;
        };
        api.writeJsonStringContent(w, msg) catch {
            self.json(status, "{\"error\":\"internal\"}\n");
            return;
        };
        w.writeAll("\"}\n") catch {
            self.json(status, "{\"error\":\"internal\"}\n");
            return;
        };
        self.json(status, w.buffered());
    }

    pub fn binary(self: *ResponseWriter, body: []const u8, content_type: []const u8) void {
        const headers = [_]std.http.Header{
            .{ .name = "content-type", .value = content_type },
            .{ .name = "cache-control", .value = "public, max-age=3600" },
            .{ .name = "access-control-allow-origin", .value = "*" },
        };
        self.req.respond(body, .{
            .status = .ok,
            .keep_alive = self.keep_alive,
            .extra_headers = &headers,
        }) catch {};
    }
};

pub const HandlerFn = *const fn (ctx: *RouteContext, req: *const Request, res: *ResponseWriter) void;

pub const Route = struct {
    method: std.http.Method,
    path: []const u8,
    handler: HandlerFn,
};

pub const Extension = struct {
    routes: []const Route = &.{},
};
