//! FGO 游戏包 HTTP 扩展路由：编队配置与从者/礼装目录。
//!
//! 通用 http_server 只负责鉴权、CORS 与分派；具体存储/目录逻辑由 FGO 游戏包提供。

const std = @import("std");
const fgo = @import("neo_fgo");
const core = @import("../core/root.zig");
const http_ext = fgo.http_extension;

pub const formations_route = "/api/formations";
pub const formations_presets_route = "/api/formations/presets";
pub const catalog_servants_route = "/api/catalog/servants";
pub const catalog_equips_route = "/api/catalog/equips";
pub const catalog_equip_packs_route = "/api/catalog/equip-packs";
pub const catalog_equip_packs_check_route = "/api/catalog/equip-packs/check";
pub const catalog_equip_packs_download_route = "/api/catalog/equip-packs/download";
pub const catalog_equip_packs_cancel_route = "/api/catalog/equip-packs/cancel";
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
    const body = core.formations.servantsCatalogJson(ctx.alloc, ctx.io, ctx.engine.templates.dir) catch {
        res.fail(ctx.alloc, .internal_server_error, "从者目录读取失败");
        return;
    };
    defer ctx.alloc.free(body);
    res.json(.ok, body);
}

fn handleCatalogEquips(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    const full_param = req.queryParam("full") orelse "";
    const include_extra = std.mem.eql(u8, full_param, "1") or std.mem.eql(u8, full_param, "true");
    const body = core.formations.equipsCatalogJson(ctx.alloc, ctx.io, ctx.engine.templates.dir, include_extra) catch {
        res.fail(ctx.alloc, .internal_server_error, "礼装目录读取失败");
        return;
    };
    defer ctx.alloc.free(body);
    res.json(.ok, body);
}

fn respondEquipPacks(ctx: *http_ext.RouteContext, res: *http_ext.ResponseWriter) void {
    const body = core.equip_packs.statusJson(ctx.alloc, ctx.io, ctx.engine.templates.dir) catch {
        res.fail(ctx.alloc, .internal_server_error, "礼装扩展包状态读取失败");
        return;
    };
    defer ctx.alloc.free(body);
    res.json(.ok, body);
}

fn handleEquipPacksStatus(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    respondEquipPacks(ctx, res);
}

fn handleEquipPacksCheck(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    core.equip_packs.checkManifest(ctx.io) catch {
        respondEquipPacks(ctx, res);
        return;
    };
    respondEquipPacks(ctx, res);
}

fn handleEquipPacksDownload(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    const body = req.readBody(ctx.alloc) catch {
        res.fail(ctx.alloc, .bad_request, "请求体读取失败");
        return;
    };
    defer ctx.alloc.free(body);
    const parsed = std.json.parseFromSlice(std.json.Value, ctx.alloc, body, .{}) catch {
        res.fail(ctx.alloc, .bad_request, "请求体不是有效 JSON");
        return;
    };
    defer parsed.deinit();
    var rarities_buf: [3]u8 = undefined;
    var rlen: usize = 0;
    if (parsed.value == .object) {
        if (parsed.value.object.get("rarities")) |rv| {
            if (rv == .array) {
                for (rv.array.items) |it| {
                    if (it != .integer) continue;
                    const n = it.integer;
                    if (n == 3 or n == 4 or n == 5) {
                        if (rlen < rarities_buf.len) {
                            rarities_buf[rlen] = @intCast(n);
                            rlen += 1;
                        }
                    }
                }
            }
        }
    }
    if (rlen == 0) {
        res.fail(ctx.alloc, .bad_request, "请至少选择一个星级（3/4/5）");
        return;
    }
    core.equip_packs.startDownload(ctx.io, rarities_buf[0..rlen]) catch |err| {
        const msg = switch (err) {
            error.Busy => "已有扩展包任务正在进行",
            error.InvalidSelection => "星级选择无效",
            error.PackUnavailable => "当前发布清单未提供所选星级的礼装卡面扩展包",
            else => "无法开始下载礼装扩展包",
        };
        const status: std.http.Status = switch (err) {
            error.Busy, error.PackUnavailable => .conflict,
            error.InvalidSelection => .bad_request,
            else => .bad_gateway,
        };
        res.fail(ctx.alloc, status, msg);
        return;
    };
    respondEquipPacks(ctx, res);
}

fn handleEquipPacksCancel(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    _ = req;
    core.equip_packs.cancelDownload(ctx.io);
    respondEquipPacks(ctx, res);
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

fn isSafeStageStem(s: []const u8) bool {
    if (s.len == 0 or s.len > 64) return false;
    for (s) |c| {
        const ok = (c >= '0' and c <= '9') or (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
        if (!ok) return false;
    }
    return true;
}

fn handleCatalogImage(ctx: *http_ext.RouteContext, req: *const http_ext.Request, res: *http_ext.ResponseWriter) void {
    const kind = req.queryParam("kind") orelse "";
    const id = req.queryParam("id") orelse "";
    var key_buf: [192]u8 = undefined;
    if (std.mem.eql(u8, kind, "servant_card")) {
        const stage = req.queryParam("stage") orelse "";
        if (stage.len > 0) {
            const norm = core.feature_pack.normalizeStem(stage);
            if (!isSafeStageStem(norm)) {
                res.fail(ctx.alloc, .bad_request, "无效的 stage 参数");
                return;
            }
            if (std.fmt.bufPrint(&key_buf, "card/{s}", .{norm})) |key| {
                if (core.asset_pack.lookupOwned(ctx.alloc, ctx.io, ctx.engine.templates.dir, .servant_cards_extra, key)) |asset| {
                    defer ctx.alloc.free(asset.bytes);
                    res.binary(asset.bytes, asset.mime);
                    return;
                }
            } else |_| {}
            // 差分包去掉了已收录在 catalog_images.bin 的首阶默认卡面 f_<id>0，这里无缝回查基础包。
            if (std.mem.startsWith(u8, norm, "f_") and std.mem.endsWith(u8, norm, "0") and norm.len > 3) {
                const base_id = norm[2 .. norm.len - 1];
                if (id.len > 0 and !std.mem.eql(u8, id, base_id)) {
                    res.fail(ctx.alloc, .bad_request, "stage 与 id 不匹配");
                    return;
                }
                if (std.fmt.bufPrint(&key_buf, "servant_card/{s}", .{base_id})) |key| {
                    if (core.asset_pack.lookupOwned(ctx.alloc, ctx.io, ctx.engine.templates.dir, .catalog_images, key)) |asset| {
                        defer ctx.alloc.free(asset.bytes);
                        res.binary(asset.bytes, asset.mime);
                        return;
                    }
                } else |_| {}
            }
            res.fail(ctx.alloc, .not_found, "图片不存在");
            return;
        }
        if (std.fmt.bufPrint(&key_buf, "servant_card/{s}", .{id})) |key| {
            if (core.asset_pack.lookupOwned(ctx.alloc, ctx.io, ctx.engine.templates.dir, .catalog_images, key)) |asset| {
                defer ctx.alloc.free(asset.bytes);
                res.binary(asset.bytes, asset.mime);
                return;
            }
        } else |_| {}
        res.fail(ctx.alloc, .not_found, "图片不存在");
        return;
    }
    if (std.mem.eql(u8, kind, "equip_card")) {
        if (!isSafeStageStem(id)) {
            res.fail(ctx.alloc, .bad_request, "无效的 id 参数");
            return;
        }
        const rar_raw = req.queryParam("rarity") orelse "";
        const rar_hint: u8 = std.fmt.parseInt(u8, rar_raw, 10) catch 0;
        if (core.equip_packs.lookupEquipCard(ctx.alloc, ctx.io, ctx.engine.templates.dir, id, rar_hint)) |asset| {
            defer ctx.alloc.free(asset.bytes);
            res.binary(asset.bytes, asset.mime);
            return;
        }
        res.fail(ctx.alloc, .not_found, "礼装卡面未安装或不存在");
        return;
    }
    if (std.mem.eql(u8, kind, "mystic_code")) {
        const gender = req.queryParam("gender") orelse "male";
        const mc_tmpl = core.formation_presets.mysticCodeTemplateName(ctx.alloc, id, gender) orelse {
            res.fail(ctx.alloc, .not_found, "未找到御主服装图标");
            return;
        };
        defer ctx.alloc.free(mc_tmpl);
        const prefix = "mystic_codes_cn/";
        if (std.mem.startsWith(u8, mc_tmpl, prefix)) {
            if (std.fmt.bufPrint(&key_buf, "mystic_code/{s}", .{core.feature_pack.normalizeStem(mc_tmpl[prefix.len..])})) |key| {
                if (core.asset_pack.lookupOwned(ctx.alloc, ctx.io, ctx.engine.templates.dir, .catalog_images, key)) |asset| {
                    defer ctx.alloc.free(asset.bytes);
                    res.binary(asset.bytes, asset.mime);
                    return;
                }
            } else |_| {}
        }
        const bytes = ctx.engine.templates.readRaw(mc_tmpl) catch {
            res.fail(ctx.alloc, .not_found, "图标文件缺失");
            return;
        };
        defer ctx.alloc.free(bytes);
        res.binary(bytes, "image/png");
        return;
    }
    if (std.mem.eql(u8, kind, "servant") or std.mem.eql(u8, kind, "equip")) {
        if (std.fmt.bufPrint(&key_buf, "{s}/{s}", .{ kind, id })) |key| {
            if (core.asset_pack.lookupOwned(ctx.alloc, ctx.io, ctx.engine.templates.dir, .catalog_images, key)) |asset| {
                defer ctx.alloc.free(asset.bytes);
                res.binary(asset.bytes, asset.mime);
                return;
            }
        } else |_| {}
        if (std.mem.eql(u8, kind, "servant")) {
            if (core.tables.lookupServantListById(id)) |row| {
                const stem = core.formations.firstImageStem(row.images_raw);
                if (stem.len > 0) {
                    if (std.fmt.bufPrint(&key_buf, "face/{s}", .{stem})) |key| {
                        if (core.asset_pack.lookupOwned(ctx.alloc, ctx.io, ctx.engine.templates.dir, .catalog_images, key)) |asset| {
                            defer ctx.alloc.free(asset.bytes);
                            res.binary(asset.bytes, asset.mime);
                            return;
                        }
                    } else |_| {}
                }
            }
        }
    }
    res.fail(ctx.alloc, .not_found, "图片不存在");
}

pub const routes = [_]http_ext.Route{
    .{ .method = .GET, .path = formations_route, .handler = handleGetFormations },
    .{ .method = .POST, .path = formations_route, .handler = handlePostFormations },
    .{ .method = .GET, .path = formations_presets_route, .handler = handleFormationPresets },
    .{ .method = .GET, .path = catalog_servants_route, .handler = handleCatalogServants },
    .{ .method = .GET, .path = catalog_equips_route, .handler = handleCatalogEquips },
    .{ .method = .GET, .path = catalog_equip_packs_route, .handler = handleEquipPacksStatus },
    .{ .method = .POST, .path = catalog_equip_packs_check_route, .handler = handleEquipPacksCheck },
    .{ .method = .POST, .path = catalog_equip_packs_download_route, .handler = handleEquipPacksDownload },
    .{ .method = .POST, .path = catalog_equip_packs_cancel_route, .handler = handleEquipPacksCancel },
    .{ .method = .GET, .path = catalog_mystic_codes_route, .handler = handleCatalogMysticCodes },
    .{ .method = .GET, .path = catalog_nav_wars_route, .handler = handleCatalogNavWars },
    .{ .method = .GET, .path = catalog_nav_quests_route, .handler = handleCatalogNavQuests },
    .{ .method = .GET, .path = catalog_image_route, .handler = handleCatalogImage },
};

pub const extension = http_ext.Extension{ .routes = &routes };
