//! FGO 游戏包 native 模块：向通用 Core 注册 FGO native 任务/操作。
//!
//! 复杂/高频逻辑留在 Zig；TSX 流程通过 ctx.runNative 调用（需 flow.json 白名单）。
//! 原生循环可在安全点反向调用 TSX hook（例如战斗每回合开始前触发 onTurn）。

const std = @import("std");
const fgo = @import("neo_fgo");
const core = @import("../core/root.zig");
const tasks = @import("tasks.zig");
const runtime_mod = @import("runtime.zig");

pub const task_meta = [_]fgo.flow_native_registry.TaskMeta{
    .{ .id = "fgo.launch-app", .title = "启动游戏", .description = "通过设备通道拉起指定包名（仅 ADB 支持）；argsJson 可选 {pkg}；返回 {ok,error?}" },
    .{ .id = "fgo.battle-once", .title = "单场战斗", .description = "从当前战斗界面打完一场（执行 Lua 战斗引擎 battle/dist/battle.lua），到达结算页立即返回；argsJson 可选 {strategy,max_turns,profile,skip_story,quest_title,config,plan,preset,skills,forced_npc}" },
    .{ .id = "fgo.servant-locate", .title = "头像定位（只读查询）", .description = "在从者选择列表当前帧按头像眼部特征定位目标从者；argsJson {servant_id, banned?:[{x,y}], layout?:\"enhance\"|\"formation\"}；返回 JSON {found,score,second,margin,stem,region,center,rect,rows_detected,hitId?}；不点击不改状态" },
    .{ .id = "fgo.servant-verify", .title = "核验已选从者（只读查询）", .description = "核验强化/技能页当前已选从者就是目标；argsJson {servant_id,mode?:\"enhance\"|\"skill\",reuse_frame?:bool}；返回 JSON {ok,plus_present,stats_ok,...}；不点击不改状态" },
    .{ .id = "fgo.servant-info", .title = "从者图鉴数据（只读查询）", .description = "按图鉴 id 返回从者静态数据；argsJson {servant_id}；返回 JSON {id,name,class,rarity}" },
    .{ .id = "fgo.atlas-locate", .title = "章节地图相机定位（只读查询）", .description = "裁剪当前帧中心 880×320 缩放到 0.3× 后在 map/atlas/<atlas>.png 内定位相机；argsJson {atlas:\"1-0\",threshold?:0.5}；返回 JSON {found,score,x?,y?,coord_w,coord_h}；不点击不改状态" },
    .{ .id = "fgo.nav-query", .title = "国服导航离线表查询（只读查询）", .description = "查询由 Atlas Academy CN 生成的 world_nav.fnav（FNAV v2，懒加载+热更新）；argsJson {op:\"stats\"|\"list_wars\"|\"war\"|\"spot\"|\"find_spots\"|\"quest\", ...}；返回 <64KB JSON" },
    .{ .id = "fgo.collection-page-scan", .title = "背包页面扫描（只读查询）", .description = "对当前帧小图标 8/7 列网格逐格反查，或单格核验：argsJson {kind:\"servants\"|\"equips\",layout?:\"inventory8\"|\"archive7\",labels?:\"level\"|\"bond\"|\"np\",reuse_frame?:bool,verify?:{id,cx,cy}}；labels 模式对命中从者卡读取左上角角标数值（等级/牵绊/宝具）并返回 label_ok/level/level_cap/bond_level/np_level；返回 JSON {found,kind,error?,origins?,hits:[...]} 或 {found,kind,mode:\"verify\",matched,...}；不点击不改状态" },
    .{ .id = "fgo.stock-sidebar-read", .title = "所持栏位矩阵读数（只读查询）", .description = "读取从者强化选择页右侧「所持栏位」当前页签（经验值/ATK芙芙/HP芙芙）的 8×5 数量矩阵；argsJson {reuse_frame?:bool}；暗态 0 与空格零 OCR，白字黑描边非零格隔离放大后 OCR；返回 JSON {ok,tab?,total,nonzero_cells,ocr_cells,unreadable,rows}；不点击不改状态" },
    .{ .id = "fgo.bright-count", .title = "亮像素计数（只读查询）", .description = "统计 ROI 内满足 r>=min_r && g>=min_g && b>=min_b 的像素数（用于奖池按钮亮态门控）；argsJson {roi:{x,y,w,h},min_r?:218,min_g?:218,min_b?:218,reuse_frame?:bool}；返回 JSON {ok,count,width,height}；不点击不改状态" },
    .{ .id = "fgo.equip-locate", .title = "礼装列表定位（只读查询）", .description = "在 8 列最密礼装选择列表当前帧按 EquipFaces/list 彩色余弦定位目标礼装；argsJson {equip_id,threshold?:0.82,reuse_frame?:bool}；返回 JSON {found,equip_id,score,second,center,rect,hitId?}；不点击不改状态" },
    .{ .id = "fgo.formation-read-slots", .title = "编队槽位识别（只读查询）", .description = "识别当前帧编队 6 槽位的空槽状态及库存过滤后的从者/礼装 ID；argsJson {reuse_frame?:bool,include_equips?:bool,slot_empty_only?:bool}；不点击不改状态" },
    .{ .id = "fgo.support-locate", .title = "助战卡片定位（只读查询）", .description = "单帧只读定位助战列表目标（NPC/模板/从者ID/智能打分最优卡/旗标锚点）；argsJson {template?,servant_id?,force_npc?,reuse_frame?:bool}；返回含 hitId 与 preferred_tabs 的 JSON" },
    .{ .id = "fgo.formation-cache", .title = "缓存编队画像（只读查询）", .description = "在队伍确认页读取己方阵容、NP/技能等级与御主礼装 ID 写入战斗上下文缓存；argsJson {reuse_frame?:bool,formation_slot?:number,expected_mystic_code_id?:number}" },
    .{ .id = "fgo.mystic-code-ensure", .title = "自动切换御主服装", .description = "在队伍确认页核对并自动切换至指定御主服装 ID；argsJson {id:number}" },
    .{ .id = "fgo.battle-once-telemetry", .title = "单场战斗（含遥测）", .description = "同 fgo.battle-once，但同步返回 JSON {ok,won,outcome,telemetry} 供周回自动调速闭环消费" },
};

var atlas_cache_mu: std.Io.Mutex = .init;
var atlas_cache_part: u16 = 0;
var atlas_cache_sub: u16 = 0;
var atlas_cache_cam: ?core.nav_atlas.Camera = null;

pub fn releaseAtlasCache(io: std.Io) void {
    atlas_cache_mu.lockUncancelable(io);
    defer atlas_cache_mu.unlock(io);
    if (atlas_cache_cam) |*cam| {
        cam.deinit();
        atlas_cache_cam = null;
    }
}

fn appendFmtJson(ctx: *fgo.context.Context, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) bool {
    var buf: [256]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, fmt, args) catch {
        const heap = std.fmt.allocPrint(ctx.deps.allocator, fmt, args) catch return false;
        defer ctx.deps.allocator.free(heap);
        out.appendSlice(ctx.deps.allocator, heap) catch return false;
        return true;
    };
    out.appendSlice(ctx.deps.allocator, s) catch return false;
    return true;
}

pub fn getTaskMeta() []const fgo.flow_native_registry.TaskMeta {
    return &task_meta;
}

/// FGO 游戏包组合根：创建游戏运行时并向通用 GameHost 注册扩展。
pub fn install(host: *fgo.GameHost) void {
    _ = runtime_mod.Runtime.install(host);
    register(host);
}

fn onTemplatesReload(io: std.Io) void {
    core.feature_pack.invalidateAll(io);
    core.asset_pack.invalidateAll(io);
    core.servant_engine.releaseCoarseDb();
    core.formation_ui.clearSlotFeatCache();
}

pub fn register(host: *fgo.GameHost) void {
    host.setTemplatesReloadHook(onTemplatesReload);
    host.registerNativeTask(.{
        .id = task_meta[0].id,
        .title = task_meta[0].title,
        .description = task_meta[0].description,
        .query = runLaunchAppQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[1].id,
        .title = task_meta[1].title,
        .description = task_meta[1].description,
        .run = runBattleOnce,
    });
    host.registerNativeTask(.{
        .id = task_meta[2].id,
        .title = task_meta[2].title,
        .description = task_meta[2].description,
        .query = runServantLocateQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[3].id,
        .title = task_meta[3].title,
        .description = task_meta[3].description,
        .query = runServantVerifyQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[4].id,
        .title = task_meta[4].title,
        .description = task_meta[4].description,
        .query = runServantInfoQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[5].id,
        .title = task_meta[5].title,
        .description = task_meta[5].description,
        .query = runAtlasLocateQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[6].id,
        .title = task_meta[6].title,
        .description = task_meta[6].description,
        .query = runNavQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[7].id,
        .title = task_meta[7].title,
        .description = task_meta[7].description,
        .query = runCollectionPageScanQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[8].id,
        .title = task_meta[8].title,
        .description = task_meta[8].description,
        .query = runStockSidebarReadQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[9].id,
        .title = task_meta[9].title,
        .description = task_meta[9].description,
        .query = runBrightCountQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[10].id,
        .title = task_meta[10].title,
        .description = task_meta[10].description,
        .query = runEquipLocateQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[11].id,
        .title = task_meta[11].title,
        .description = task_meta[11].description,
        .query = runFormationReadSlotsQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[12].id,
        .title = task_meta[12].title,
        .description = task_meta[12].description,
        .query = runSupportLocateQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[13].id,
        .title = task_meta[13].title,
        .description = task_meta[13].description,
        .query = runFormationCacheQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[14].id,
        .title = task_meta[14].title,
        .description = task_meta[14].description,
        .query = runMysticCodeEnsureQuery,
    });
    host.registerNativeTask(.{
        .id = task_meta[15].id,
        .title = task_meta[15].title,
        .description = task_meta[15].description,
        .query = runBattleOnceTelemetryQuery,
    });
    tasks.register(host);
}

fn runLaunchAppQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    var pkg: []const u8 = "com.bilibili.fatego";
    if (args_json.len > 0) {
        const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
            out.appendSlice(ctx.deps.allocator, "{\"ok\":false,\"error\":\"invalid_json\"}") catch return false;
            return true;
        };
        if (parsed.value == .object) {
            if (parsed.value.object.get("pkg")) |v| {
                if (v == .string and v.string.len > 0) pkg = v.string;
            }
        }
    }
    if (ctx.launchApp(pkg)) |_| {
        out.appendSlice(ctx.deps.allocator, "{\"ok\":true}") catch return false;
    } else |err| {
        return appendFmtJson(ctx, out, "{{\"ok\":false,\"error\":\"{s}\"}}", .{@errorName(err)});
    }
    return true;
}

fn runServantLocateQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
        ctx.log("error", "fgo.servant-locate: argsJson 不是合法 JSON");
        return false;
    };
    if (parsed.value != .object) {
        ctx.log("error", "fgo.servant-locate: argsJson 必须是 JSON 对象");
        return false;
    }
    const o = parsed.value.object;
    const id_v = o.get("servant_id") orelse {
        ctx.log("error", "fgo.servant-locate: 缺少 servant_id");
        return false;
    };
    if (id_v != .string or id_v.string.len == 0) {
        ctx.log("error", "fgo.servant-locate: servant_id 必须是非空字符串");
        return false;
    }
    var banned: [32]core.servant_engine.BanPoint = undefined;
    var ban_n: usize = 0;
    if (o.get("banned")) |bv| {
        if (bv == .array) {
            for (bv.array.items) |item| {
                if (ban_n >= banned.len) break;
                if (item != .object) continue;
                const xv = item.object.get("x") orelse continue;
                const yv = item.object.get("y") orelse continue;
                if (xv != .integer or yv != .integer) continue;
                banned[ban_n] = .{ .x = @intCast(xv.integer), .y = @intCast(yv.integer) };
                ban_n += 1;
            }
        }
    }
    var layout_name: []const u8 = "enhance";
    if (o.get("layout")) |lv| {
        if (lv == .string) layout_name = lv.string;
    }
    var require_margin = true;
    if (o.get("require_margin")) |rv| {
        if (rv == .bool) require_margin = rv.bool;
    }
    var threshold: f32 = core.servant_engine.default_threshold;
    if (o.get("threshold")) |tv| {
        if (tv == .float) {
            threshold = @floatCast(tv.float);
        } else if (tv == .integer) {
            threshold = @floatFromInt(tv.integer);
        }
    }
    var margin: f32 = core.servant_engine.default_margin;
    if (o.get("margin")) |mv| {
        if (mv == .float) {
            margin = @floatCast(mv.float);
        } else if (mv == .integer) {
            margin = @floatFromInt(mv.integer);
        }
    }
    var fixed_grid = false;
    if (o.get("fixed_grid")) |fv| {
        if (fv == .bool) fixed_grid = fv.bool;
    }
    return core.task_enhance.servantLocateQuery(ctx, id_v.string, banned[0..ban_n], layout_name, require_margin, threshold, margin, fixed_grid, out);
}

fn runServantVerifyQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
        ctx.log("error", "fgo.servant-verify: argsJson 不是合法 JSON");
        return false;
    };
    if (parsed.value != .object) return false;
    const id_v = parsed.value.object.get("servant_id") orelse {
        ctx.log("error", "fgo.servant-verify: 缺少 servant_id");
        return false;
    };
    if (id_v != .string or id_v.string.len == 0) return false;
    var skill_mode = false;
    if (parsed.value.object.get("mode")) |mv| {
        if (mv == .string and std.mem.eql(u8, mv.string, "skill")) skill_mode = true;
    }
    var reuse_frame = false;
    if (parsed.value.object.get("reuse_frame")) |rv| {
        if (rv == .bool) reuse_frame = rv.bool;
    }
    if (skill_mode) return core.task_enhance.servantVerifySkillQuery(ctx, id_v.string, reuse_frame, out);
    return core.task_enhance.servantVerifyQuery(ctx, id_v.string, out);
}

fn runServantInfoQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
        ctx.log("error", "fgo.servant-info: argsJson 不是合法 JSON");
        return false;
    };
    if (parsed.value != .object) return false;
    const id_v = parsed.value.object.get("servant_id") orelse {
        ctx.log("error", "fgo.servant-info: 缺少 servant_id");
        return false;
    };
    if (id_v != .string or id_v.string.len == 0) return false;
    return core.task_enhance.servantInfoQuery(ctx, id_v.string, out);
}

fn runAtlasLocateQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
        ctx.log("error", "fgo.atlas-locate: argsJson 不是合法 JSON");
        return false;
    };
    if (parsed.value != .object) {
        ctx.log("error", "fgo.atlas-locate: argsJson 必须是 JSON 对象");
        return false;
    }
    const o = parsed.value.object;
    const atlas_v = o.get("atlas") orelse {
        ctx.log("error", "fgo.atlas-locate: 缺少 atlas");
        return false;
    };
    if (atlas_v != .string or atlas_v.string.len == 0) {
        ctx.log("error", "fgo.atlas-locate: atlas 必须是非空字符串（如 \"1-0\"）");
        return false;
    }
    var it = std.mem.splitScalar(u8, atlas_v.string, '-');
    const p_str = it.next() orelse return false;
    const s_str = it.next() orelse return false;
    if (it.next() != null) {
        ctx.log("error", "fgo.atlas-locate: atlas 格式应为 \"part-sub\"（如 \"1-0\"）");
        return false;
    }
    const part = std.fmt.parseInt(u16, p_str, 10) catch return false;
    const sub = std.fmt.parseInt(u16, s_str, 10) catch return false;
    var threshold: f64 = 0.5;
    if (o.get("threshold")) |tv| {
        if (tv == .float) threshold = tv.float else if (tv == .integer) threshold = @floatFromInt(tv.integer);
    }
    const store = ctx.deps.templates orelse {
        ctx.log("error", "fgo.atlas-locate: 模板库未配置");
        return false;
    };
    const frame = ctx.frame() orelse {
        ctx.log("error", "fgo.atlas-locate: 当前无帧");
        return false;
    };
    atlas_cache_mu.lockUncancelable(ctx.deps.io);
    defer atlas_cache_mu.unlock(ctx.deps.io);
    if (atlas_cache_cam == null or atlas_cache_part != part or atlas_cache_sub != sub) {
        if (atlas_cache_cam) |*old| {
            old.deinit();
            atlas_cache_cam = null;
        }
        const cam_new = core.nav_atlas.Camera.init(ctx.deps.allocator, ctx.deps.io, store, part, sub) catch |err| {
            ctx.techLogf("warn", "fgo.atlas-locate: Camera.init({d}-{d}) 失败: {s}", .{ part, sub, @errorName(err) });
            return appendFmtJson(ctx, out, "{{\"found\":false,\"score\":1.0,\"coord_w\":0,\"coord_h\":0,\"error\":\"{s}\"}}", .{@errorName(err)});
        };
        atlas_cache_cam = cam_new;
        atlas_cache_part = part;
        atlas_cache_sub = sub;
    }
    const cam = &atlas_cache_cam.?;
    const coord_w: u32 = @intFromFloat(@as(f64, @floatFromInt(cam.atlas.width)) / core.nav_atlas.screen_scale + 0.5);
    const coord_h: u32 = @intFromFloat(@as(f64, @floatFromInt(cam.atlas.height)) / core.nav_atlas.screen_scale + 0.5);
    const loc = cam.locate(ctx.deps.allocator, frame, threshold) catch |err| {
        ctx.techLogf("warn", "fgo.atlas-locate: locate 失败: {s}", .{@errorName(err)});
        return false;
    };
    return if (loc) |hit|
        appendFmtJson(
            ctx,
            out,
            "{{\"found\":true,\"score\":{d:.4},\"x\":{d:.1},\"y\":{d:.1},\"coord_w\":{d},\"coord_h\":{d}}}",
            .{ hit.score, hit.x, hit.y, coord_w, coord_h },
        )
    else
        appendFmtJson(
            ctx,
            out,
            "{{\"found\":false,\"score\":{d:.4},\"coord_w\":{d},\"coord_h\":{d}}}",
            .{ cam.last_score, coord_w, coord_h },
        );
}

fn runNavQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    const tdir = if (ctx.deps.templates) |t| t.dir else "";
    const raw_args = if (args_json.len > 0) args_json else "{}";
    core.nav_world.queryJson(ctx.deps.allocator, ctx.deps.io, tdir, raw_args, out) catch |err| {
        ctx.techLogf("warn", "fgo.nav-query 失败: {s}", .{@errorName(err)});
        return false;
    };
    return true;
}

fn runCollectionPageScanQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
        ctx.log("error", "fgo.collection-page-scan: argsJson 不是合法 JSON");
        return false;
    };
    if (parsed.value != .object) {
        ctx.log("error", "fgo.collection-page-scan: argsJson 必须是 JSON 对象");
        return false;
    }
    const kind_v = parsed.value.object.get("kind") orelse {
        ctx.log("error", "fgo.collection-page-scan: 缺少 kind");
        return false;
    };
    if (kind_v != .string or kind_v.string.len == 0) {
        ctx.log("error", "fgo.collection-page-scan: kind 必须是非空字符串");
        return false;
    }
    var layout_str: []const u8 = "";
    if (parsed.value.object.get("layout")) |lv| {
        if (lv != .string) {
            ctx.log("error", "fgo.collection-page-scan: layout must be string");
            return false;
        }
        layout_str = lv.string;
    }
    var reuse_frame = false;
    if (parsed.value.object.get("reuse_frame")) |rv| {
        if (rv == .bool) reuse_frame = rv.bool;
    }
    var labels_str: []const u8 = "";
    if (parsed.value.object.get("labels")) |lv| {
        if (lv != .string) {
            ctx.log("error", "fgo.collection-page-scan: labels must be string");
            return false;
        }
        labels_str = lv.string;
    }
    if (parsed.value.object.get("verify")) |vv| {
        if (vv != .object) {
            ctx.log("error", "fgo.collection-page-scan: verify must be object");
            return false;
        }
        const id_v = vv.object.get("id") orelse {
            ctx.log("error", "fgo.collection-page-scan: verify.id missing");
            return false;
        };
        const cx_v = vv.object.get("cx") orelse {
            ctx.log("error", "fgo.collection-page-scan: verify.cx missing");
            return false;
        };
        const cy_v = vv.object.get("cy") orelse {
            ctx.log("error", "fgo.collection-page-scan: verify.cy missing");
            return false;
        };
        if (id_v != .string or id_v.string.len == 0) return false;
        const cx: i32 = switch (cx_v) {
            .integer => |n| @intCast(n),
            .float => |f| @intFromFloat(@round(f)),
            else => return false,
        };
        const cy: i32 = switch (cy_v) {
            .integer => |n| @intCast(n),
            .float => |f| @intFromFloat(@round(f)),
            else => return false,
        };
        return core.task_scan.verifyCellQuery(ctx, id_v.string, cx, cy, reuse_frame, out);
    }
    return core.task_scan.pageScanQuery(ctx, kind_v.string, layout_str, labels_str, reuse_frame, out);
}

fn runStockSidebarReadQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    var reuse_frame = false;
    if (args_json.len > 0) {
        const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
            ctx.log("error", "fgo.stock-sidebar-read: argsJson 不是合法 JSON");
            return false;
        };
        if (parsed.value != .object) {
            ctx.log("error", "fgo.stock-sidebar-read: argsJson 必须是 JSON 对象");
            return false;
        }
        if (parsed.value.object.get("reuse_frame")) |rv| {
            if (rv == .bool) reuse_frame = rv.bool;
        }
    }
    return core.task_scan.stockSidebarReadQuery(ctx, reuse_frame, out);
}

fn jsonIntField(obj: std.json.ObjectMap, key: []const u8, fallback: i32) i32 {
    const v = obj.get(key) orelse return fallback;
    return switch (v) {
        .integer => |n| @intCast(n),
        .float => |f| @intFromFloat(@round(f)),
        else => fallback,
    };
}

fn runBrightCountQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
        ctx.log("error", "fgo.bright-count: argsJson 不是合法 JSON");
        return false;
    };
    if (parsed.value != .object) return false;
    const o = parsed.value.object;
    const rv = o.get("roi") orelse {
        ctx.log("error", "fgo.bright-count: 缺少 roi");
        return false;
    };
    if (rv != .object) return false;
    const ro = rv.object;
    const rx = jsonIntField(ro, "x", 0);
    const ry = jsonIntField(ro, "y", 0);
    const rw = jsonIntField(ro, "w", 0);
    const rh = jsonIntField(ro, "h", 0);
    const min_r: u8 = @intCast(std.math.clamp(jsonIntField(o, "min_r", 218), 0, 255));
    const min_g: u8 = @intCast(std.math.clamp(jsonIntField(o, "min_g", 218), 0, 255));
    const min_b: u8 = @intCast(std.math.clamp(jsonIntField(o, "min_b", 218), 0, 255));
    const reuse = if (o.get("reuse_frame")) |bv| (bv == .bool and bv.bool) else false;
    if (!reuse) {
        _ = ctx.refresh() catch {
            out.appendSlice(ctx.deps.allocator, "{\"ok\":false,\"count\":0,\"error\":\"refresh_failed\"}") catch return false;
            return true;
        };
    }
    const img = ctx.frame() orelse {
        out.appendSlice(ctx.deps.allocator, "{\"ok\":false,\"count\":0,\"error\":\"no_frame\"}") catch return false;
        return true;
    };
    const x0 = @max(0, rx);
    const y0 = @max(0, ry);
    const x1 = @min(@as(i32, @intCast(img.width)), rx + rw);
    const y1 = @min(@as(i32, @intCast(img.height)), ry + rh);
    var count: usize = 0;
    var y = y0;
    while (y < y1) : (y += 1) {
        var x = x0;
        while (x < x1) : (x += 1) {
            const idx = (@as(usize, @intCast(y)) * @as(usize, img.width) + @as(usize, @intCast(x))) * 4;
            if (img.pix[idx] >= min_r and img.pix[idx + 1] >= min_g and img.pix[idx + 2] >= min_b) count += 1;
        }
    }
    return appendFmtJson(ctx, out, "{{\"ok\":true,\"count\":{d},\"width\":{d},\"height\":{d}}}", .{ count, img.width, img.height });
}

fn runEquipLocateQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
        ctx.log("error", "fgo.equip-locate: argsJson 不是合法 JSON");
        return false;
    };
    if (parsed.value != .object) return false;
    const o = parsed.value.object;
    const id_v = o.get("equip_id") orelse {
        ctx.log("error", "fgo.equip-locate: 缺少 equip_id");
        return false;
    };
    if (id_v != .string or id_v.string.len == 0) return false;
    var threshold: f32 = 0.82;
    if (o.get("threshold")) |tv| {
        if (tv == .float) threshold = @floatCast(tv.float) else if (tv == .integer) threshold = @floatFromInt(tv.integer);
    }
    const reuse = if (o.get("reuse_frame")) |bv| (bv == .bool and bv.bool) else false;
    return core.formation_ui.equipLocateQuery(ctx, id_v.string, threshold, reuse, out);
}

fn runFormationReadSlotsQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    var reuse = false;
    var include_equips = true;
    var slot_empty_only = false;
    if (args_json.len > 0) {
        const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
            ctx.log("error", "fgo.formation-read-slots: argsJson 不是合法 JSON");
            return false;
        };
        if (parsed.value != .object) return false;
        const o = parsed.value.object;
        if (o.get("reuse_frame")) |v| if (v == .bool) {
            reuse = v.bool;
        };
        if (o.get("include_equips")) |v| if (v == .bool) {
            include_equips = v.bool;
        };
        if (o.get("slot_empty_only")) |v| if (v == .bool) {
            slot_empty_only = v.bool;
        };
    }
    return core.formation_ui.formationReadSlotsQuery(ctx, reuse, include_equips, slot_empty_only, out);
}

fn runSupportLocateQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    var template: []const u8 = "";
    var servant_id: i32 = 0;
    var equip_id: []const u8 = "";
    var force_npc = false;
    var reuse = false;
    if (args_json.len > 0) {
        const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
            ctx.log("error", "fgo.support-locate: argsJson 不是合法 JSON");
            return false;
        };
        if (parsed.value != .object) return false;
        const o = parsed.value.object;
        if (o.get("template")) |v| if (v == .string) {
            template = v.string;
        };
        if (o.get("servant_id")) |v| if (v == .integer) {
            servant_id = @intCast(v.integer);
        };
        if (o.get("equip_id")) |v| if (v == .string) {
            equip_id = v.string;
        };
        if (o.get("force_npc")) |v| if (v == .bool) {
            force_npc = v.bool;
        };
        if (o.get("reuse_frame")) |v| if (v == .bool) {
            reuse = v.bool;
        };
    }
    return core.support.locateVisibleQuery(ctx, template, servant_id, equip_id, force_npc, reuse, out);
}

fn runFormationCacheQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    var reuse = false;
    var formation_slot: ?u8 = null;
    var expected_mc: ?i32 = null;
    var known_ids: ?[6]i32 = null;
    var known_support_slot: ?i8 = null;
    if (args_json.len > 0) {
        const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch return false;
        if (parsed.value == .object) {
            const obj = parsed.value.object;
            if (obj.get("reuse_frame")) |v| if (v == .bool) {
                reuse = v.bool;
            };
            if (obj.get("formation_slot")) |v| if (v == .integer and v.integer >= 0 and v.integer <= core.formations.formation_count) {
                formation_slot = @intCast(v.integer);
            };
            if (obj.get("expected_mystic_code_id")) |v| if (v == .integer and v.integer >= 0 and v.integer <= 99999) {
                expected_mc = @intCast(v.integer);
            };
            if (obj.get("support_slot")) |v| if (v == .integer and v.integer >= 0 and v.integer <= 5) {
                known_support_slot = @intCast(v.integer);
            };
            if (obj.get("servant_ids")) |v| if (v == .array and v.array.items.len == 6) {
                var arr: [6]i32 = undefined;
                var ok_ids = true;
                for (v.array.items, 0..) |it, i| {
                    if (it != .integer or it.integer < 0 or it.integer > 9999) {
                        ok_ids = false;
                        break;
                    }
                    arr[i] = @intCast(it.integer);
                }
                if (ok_ids) known_ids = arr;
            };
        }
    }
    if (!reuse) {
        _ = ctx.refresh() catch {
            out.appendSlice(ctx.deps.allocator, "{\"ok\":false,\"error\":\"refresh_failed\"}") catch return false;
            return true;
        };
    }
    // 防御：不在队伍确认页时（编队编辑页/过渡帧）拒绝覆盖编队缓存，避免误清御主礼装 ID
    // 导致整场禁用御主技能；短暂轮询等待过渡完成。
    if (!core.mystic_code.onConfirmPage(ctx)) {
        var reached = false;
        for (0..6) |_| {
            _ = ctx.sleepMs(250);
            _ = ctx.refresh() catch break;
            if (core.mystic_code.onConfirmPage(ctx)) {
                reached = true;
                break;
            }
        }
        if (!reached) {
            out.appendSlice(ctx.deps.allocator, "{\"ok\":false,\"error\":\"not_formation_confirm\"}") catch return false;
            return true;
        }
    }
    const tc_pre = core.team.cache(ctx);
    if (formation_slot) |s| tc_pre.formation_slot = s;
    if (expected_mc) |m| tc_pre.expected_mystic_code_id = m;
    var detect = core.detect.Detect.init(ctx);
    defer detect.deinit();
    core.support.cacheFormation(ctx, &detect);
    const tc = core.team.cache(ctx);
    var corrected = false;
    if (known_ids) |ids| {
        for (ids, 0..) |id, i| {
            if (id > 0) {
                tc.servant_ids[i] = id;
                corrected = true;
            }
        }
    }
    if (known_support_slot) |ss| {
        tc.support_slot = ss;
        corrected = true;
    }
    if (corrected) {
        core.team.updateProfile(ctx, tc.*);
        ctx.logf("debug", "编队缓存已按已知阵容校准 ID=[{d},{d},{d},{d},{d},{d}] sup={d}", .{
            tc.servant_ids[0], tc.servant_ids[1], tc.servant_ids[2],
            tc.servant_ids[3], tc.servant_ids[4], tc.servant_ids[5],
            tc.support_slot,
        });
    }
    return appendFmtJson(
        ctx,
        out,
        "{{\"ok\":true,\"valid\":{},\"mystic_code_id\":{d},\"primary_color\":{d},\"need\":\"{s}\"}}",
        .{ tc.valid, tc.mystic_code_id, tc.primary_color, @tagName(tc.need) },
    );
}

fn runMysticCodeEnsureQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    var target_id: i32 = 0;
    if (args_json.len > 0) {
        const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch return false;
        if (parsed.value == .object) {
            if (parsed.value.object.get("id")) |v| if (v == .integer and v.integer >= 0 and v.integer <= 99999) {
                target_id = @intCast(v.integer);
            };
        }
    }
    if (target_id <= 0) {
        out.appendSlice(ctx.deps.allocator, "{\"ok\":true,\"skipped\":true}") catch return false;
        return true;
    }
    var detect = core.detect.Detect.init(ctx);
    defer detect.deinit();
    const ok = core.mystic_code.ensureEquipped(ctx, &detect, target_id);
    return appendFmtJson(
        ctx,
        out,
        "{{\"ok\":{},\"target_id\":{d}}}",
        .{ ok, target_id },
    );
}

fn runBattleOnce(ctx: *fgo.context.Context, args_json: []const u8) bool {
    const root = if (ctx.deps.lua_tasks_dir.len > 0) ctx.deps.lua_tasks_dir else "games/fgo";
    return core.battle_runner.runBattle(ctx, root, args_json) == .won;
}

fn runBattleOnceTelemetryQuery(ctx: *fgo.context.Context, args_json: []const u8, out: *std.ArrayList(u8)) bool {
    const alloc = ctx.deps.allocator;
    const root = if (ctx.deps.lua_tasks_dir.len > 0) ctx.deps.lua_tasks_dir else "games/fgo";
    const res = core.battle_runner.runBattleWithTelemetry(ctx, root, args_json, alloc);
    defer if (res.telemetry_json) |tj| alloc.free(tj);
    const won = res.outcome == .won;
    const outcome_str = @tagName(res.outcome);
    if (res.telemetry_json) |tj| {
        const trimmed = std.mem.trim(u8, tj, " \t\r\n");
        if (trimmed.len > 0 and trimmed[0] == '{') {
            return appendFmtJson(
                ctx,
                out,
                "{{\"ok\":true,\"won\":{},\"outcome\":\"{s}\",\"telemetry\":{s}}}",
                .{ won, outcome_str, trimmed },
            );
        }
    }
    return appendFmtJson(
        ctx,
        out,
        "{{\"ok\":true,\"won\":{},\"outcome\":\"{s}\",\"telemetry\":null}}",
        .{ won, outcome_str },
    );
}