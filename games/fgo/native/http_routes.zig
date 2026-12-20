//! FGO 游戏包 HTTP 扩展路由：编队配置与从者/礼装目录。
//!
//! 通用 http_server 只负责鉴权、CORS 与分派；具体存储/目录逻辑由 FGO 游戏包提供。

const std = @import("std");
const fgo = @import("fgo_next");
const core = @import("../core/root.zig");
const http_ext = fgo.http_extension;

pub const formations_route = "/api/formations";
pub const formations_presets_route = "/api/formations/presets";
pub const catalog_servants_route = "/api/catalog/servants";
pub const catalog_equips_route = "/api/catalog/equips";
pub const catalog_mystic_codes_route = "/api/catalog/mystic_codes";
pub const catalog_nav_wars_route = "/api/catalog/nav/wars";
pub const catalog_nav_quests_route = "/api/catalog/nav/quests";
pub const catalog_image_route = "/api/catalog/image";

fn handleGetFormations(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    const body = core.formations.configResponseJson(ctx.alloc, ctx.io, null) catch {
        res.fail(ctx.alloc, .internal_server_error, "编队配置读取失败");
        return;
    };
    defer ctx.alloc.free(body);
    res.json(.ok, body);
}

fn handlePostFormations(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    const body = req.readBody(ctx.alloc) catch {
        res.fail(ctx.alloc, .bad_request, "请求体读取失败");
        return;
    };
    defer ctx.alloc.free(body);
    core.formations.saveConfigRaw(ctx.alloc, ctx.io, null, body) catch |err| {
        const msg = std.fmt.allocPrint(ctx.alloc, "编队配置无效: {s}", .{@errorName(err)}) catch ctx.alloc.dupe(u8, "编队配置无效") catch {
            res.fail(ctx.alloc, .internal_server_error, "编队配置无效");
            return;
        };
        defer ctx.alloc.free(msg);
        res.fail(ctx.alloc, .bad_request, msg);
        return;
    };
    res.json(.ok, "{\"ok\":true}\n");
}

fn handleCatalogServants(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    const body = core.formations.servantsCatalogJson(ctx.alloc, ctx.io) catch {
        res.fail(ctx.alloc, .internal_server_error, "从者目录读取失败");
        return;
    };
    defer ctx.alloc.free(body);
    res.json(.ok, body);
}

fn handleCatalogEquips(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    const body = core.formations.equipsCatalogJson(ctx.alloc, ctx.io) catch {
        res.fail(ctx.alloc, .internal_server_error, "礼装目录读取失败");
        return;
    };
    defer ctx.alloc.free(body);
    res.json(.ok, body);
}

fn handleFormationPresets(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = ctx;
    _ = req;
    res.json(.ok, core.formation_presets.presetsJson());
}

fn handleCatalogMysticCodes(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    const body = core.formation_presets.mysticCodesCatalogJson(ctx.alloc, ctx.io, ctx.engine.templates.dir) catch {
        res.fail(ctx.alloc, .internal_server_error, "御主服装目录读取失败");
        return;
    };
    defer ctx.alloc.free(body);
    res.json(.ok, body);
}

fn handleCatalogNavWars(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    const all_param = req.queryParam("all") orelse "";
    const free_only = !(std.mem.eql(u8, all_param, "1") or std.mem.eql(u8, all_param, "true"));
    var buf = std.ArrayList(u8).empty;
    defer buf.deinit(ctx.alloc);
    core.nav_world.catalogWarsJson(ctx.alloc, ctx.io, ctx.engine.templates.dir, free_only, &buf) catch {
        res.fail(ctx.alloc, .internal_server_error, "章节目录读取失败");
        return;
    };
    res.json(.ok, buf.items);
}

fn handleCatalogNavQuests(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    const wid_raw = req.queryParam("war_id") orelse "";
    const war_id = std.fmt.parseInt(u32, std.mem.trim(u8, wid_raw, " \t\r\n"), 10) catch {
        res.fail(ctx.alloc, .bad_request, "缺少或无效的 war_id 参数");
        return;
    };
    const all_param = req.queryParam("all") orelse "";
    const free_only = !(std.mem.eql(u8, all_param, "1") or std.mem.eql(u8, all_param, "true"));
    var buf = std.ArrayList(u8).empty;
    defer buf.deinit(ctx.alloc);
    core.nav_world.catalogQuestsJson(ctx.alloc, ctx.io, ctx.engine.templates.dir, war_id, free_only, &buf) catch {
        res.fail(ctx.alloc, .internal_server_error, "关卡目录读取失败");
        return;
    };
    res.json(.ok, buf.items);
}

fn handleCatalogImage(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    const kind = req.queryParam("kind") orelse "";
    const id = req.queryParam("id") orelse "";
    if (std.mem.eql(u8, kind, "servant_card")) {
        const bytes = core.formations.servantCardBytes(ctx.alloc, ctx.io, ctx.engine.templates.dir, id) catch {
            res.fail(ctx.alloc, .not_found, "立绘未下载");
            return;
        };
        defer ctx.alloc.free(bytes);
        res.binary(bytes, "image/jpeg");
        return;
    }
    if (std.mem.eql(u8, kind, "mystic_code")) {
        const gender = req.queryParam("gender") orelse "male";
        const mc_tmpl = core.formation_presets.mysticCodeTemplateName(ctx.alloc, id, gender) orelse {
            res.fail(ctx.alloc, .not_found, "未找到御主服装图标");
            return;
        };
        defer ctx.alloc.free(mc_tmpl);
        const bytes = ctx.engine.templates.readRaw(mc_tmpl) catch {
            res.fail(ctx.alloc, .not_found, "图标文件缺失");
            return;
        };
        defer ctx.alloc.free(bytes);
        res.binary(bytes, "image/png");
        return;
    }
    const tmpl_name = core.formations.templateNameForCatalogId(ctx.alloc, kind, id) orelse {
        res.fail(ctx.alloc, .not_found, "未找到图像");
        return;
    };
    defer ctx.alloc.free(tmpl_name);
    const bytes = ctx.engine.templates.readRaw(tmpl_name) catch {
        res.fail(ctx.alloc, .not_found, "图像文件缺失");
        return;
    };
    defer ctx.alloc.free(bytes);
    res.binary(bytes, "image/png");
}

pub const routes = [_]http_ext.Route{
    .{ .method = .GET, .path = formations_route, .handler = handleGetFormations },
    .{ .method = .POST, .path = formations_route, .handler = handlePostFormations },
    .{ .method = .GET, .path = formations_presets_route, .handler = handleFormationPresets },
    .{ .method = .GET, .path = catalog_servants_route, .handler = handleCatalogServants },
    .{ .method = .GET, .path = catalog_equips_route, .handler = handleCatalogEquips },
    .{ .method = .GET, .path = catalog_mystic_codes_route, .handler = handleCatalogMysticCodes },
    .{ .method = .GET, .path = catalog_nav_wars_route, .handler = handleCatalogNavWars },
    .{ .method = .GET, .path = catalog_nav_quests_route, .handler = handleCatalogNavQuests },
    .{ .method = .GET, .path = catalog_image_route, .handler = handleCatalogImage },
};

pub const extension = http_ext.Extension{ .routes = &routes };
