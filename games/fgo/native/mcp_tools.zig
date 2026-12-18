//! FGO 游戏包 MCP 扩展工具：编队配置、攻略查询与实机识别探针。
//!
//! 通用 mcp.zig 负责协议骨架与通用调试工具；本模块只提供 FGO 专属工具与处理器。

const std = @import("std");
const fgo = @import("fgo_next");
const core = @import("../core/root.zig");
const mcp_ext = fgo.mcp_extension;
const vision = fgo.vision;
const formations = core.formations;

const Obj = mcp_ext.Obj;
const Arr = mcp_ext.Arr;
const Value = mcp_ext.Value;

const getStr = mcp_ext.getStr;
const getInt = mcp_ext.getInt;
const getFloat = mcp_ext.getFloat;
const putString = mcp_ext.putString;
const putInt = mcp_ext.putInt;
const numberValue = mcp_ext.numberValue;
const ok = mcp_ext.ok;
const okValue = mcp_ext.okValue;
const failText = mcp_ext.failText;
const failEngine = mcp_ext.failEngine;
const missing = mcp_ext.missing;

pub const tools = [_]mcp_ext.Tool{
    .{ .def = .{ .name = "get_formations", .description = "读取后端编队配置（%LOCALAPPDATA%\\automation\\formations.json，同 GET /api/formations；只读，不连设备）", .schema = "{\"type\":\"object\",\"properties\":{}}" }, .handler = getFormationsTool },
    .{ .def = .{ .name = "set_formation", .description = "设置后端保存编队 1-9 中的一个（只改本地 formations.json，不改游戏内编队；编队 10 保留给智能/自动编队）。slots 按游戏第 1/2/4/5/6 号位顺序给出己方槽位，第 3 号位固定为助战空位；指定编队战斗时任务会按该配置应用到游戏", .schema = "{\"type\":\"object\",\"properties\":{\"slot\":{\"type\":\"integer\",\"description\":\"编队槽位 1-9（10 保留给智能/自动编队，不允许修改）\"},\"name\":{\"type\":\"string\",\"description\":\"编队名称，可选；省略则保留当前名称\"},\"slots\":{\"type\":\"array\",\"maxItems\":5,\"description\":\"己方槽位，按游戏第 1、2、4、5、6 号位顺序；每项可给 servant_id/equip_id，空槽留空字符串或省略\",\"items\":{\"type\":\"object\",\"properties\":{\"servant_id\":{\"type\":\"string\",\"description\":\"从者图鉴 ID（纯数字，可空）\"},\"equip_id\":{\"type\":\"string\",\"description\":\"礼装图鉴 ID（纯数字，可空）\"}}}}},\"required\":[\"slot\",\"slots\"]}" }, .handler = setFormationTool },
    .{ .def = .{ .name = "strategy_match", .description = "按关卡标题查询命中的攻略规则（只读，不启动任务）；返回规则/状态/来源/备注", .schema = "{\"type\":\"object\",\"properties\":{\"primary\":{\"type\":\"string\",\"description\":\"列表/关卡主标题\"},\"secondary\":{\"type\":\"string\",\"description\":\"章节/地图/副标题，可选\"},\"config\":{\"type\":\"string\",\"description\":\"可选攻略 JSON 路径\"}},\"required\":[\"primary\"]}" }, .handler = strategyMatchTool },
    .{ .def = .{ .name = "mystic_code_probe", .description = "在当前帧（建议编队确认页）探测自动识别的御主礼装：返回 id/name/score；用于实机校准", .schema = "{\"type\":\"object\",\"properties\":{}}" }, .handler = mysticCodeProbeTool },
    .{ .def = .{ .name = "master_skill_probe", .description = "探测当前帧御主技能菜单是否展开及 3 个技能 CD 数字（需先打开菜单）；只读", .schema = "{\"type\":\"object\",\"properties\":{}}" }, .handler = masterSkillProbeTool },
    .{ .def = .{ .name = "enemy_target_probe", .description = "探测当前帧敌方目标蓝框选中态（职阶框上尖/左尖蓝边颜色匹配）：返回阵型、各敌位命中像素数与 targeted；只读，用于校准", .schema = "{\"type\":\"object\",\"properties\":{\"grid\":{\"type\":\"integer\",\"description\":\"可选：0=单排3敌，2=双排6敌；不传则自动判阵型\"}}}" }, .handler = enemyTargetProbeTool },
    .{
        .def = .{
            .name = "identify_servant",
            .description = "从当前帧的 ROI 识别从者（只读）：归一化特征余弦相似度 + 次名 margin 判定，或缩放模板 SQDIFF；返回 id/名称/分数/次名/落点。用于校准选人与核验，不点击、不消耗材料",
            .schema = "{\"type\":\"object\",\"properties\":{\"x\":{\"type\":\"integer\",\"default\":0},\"y\":{\"type\":\"integer\",\"default\":0},\"w\":{\"type\":\"integer\",\"default\":1280},\"h\":{\"type\":\"integer\",\"default\":720},\"method\":{\"type\":\"string\",\"enum\":[\"feature\",\"sqdiff\"],\"default\":\"feature\"},\"class\":{\"type\":\"string\",\"description\":\"可选：按职阶过滤候选（如 berserker/saber）\"},\"rarity\":{\"type\":\"integer\",\"description\":\"可选：按稀有度过滤候选\"},\"id\":{\"type\":\"string\",\"description\":\"可选：只识别指定图鉴ID（如 704000 摩根）\"},\"prefix\":{\"type\":\"string\",\"description\":\"模板前缀，默认 servant_face_cn/（128/158px 列表头像格的眼部特征模板，x/y/w/h 传单个整格）；method=sqdiff 才可用 servant_card_cn/ 完整立绘\"},\"threshold\":{\"type\":\"number\",\"description\":\"feature 余弦阈值，默认 0.88；sqdiff 命中阈值，默认 0.22\"},\"margin\":{\"type\":\"number\",\"description\":\"feature 第一名与第二名最小差，默认 0.12\"}}}",
        },
        .handler = identifyServantTool,
    },
    .{
        .def = .{
            .name = "probe_feature",
            .description = "只读调试：把当前帧 ROI 与任意模板文件（如 NarrowFigures/f_40001003）各自缩到 48x20 彩色归一化特征后返回余弦相似度；用于校准裁剪区域",
            .schema = "{\"type\":\"object\",\"properties\":{\"template\":{\"type\":\"string\"},\"x\":{\"type\":\"integer\",\"default\":0},\"y\":{\"type\":\"integer\",\"default\":0},\"w\":{\"type\":\"integer\",\"default\":1280},\"h\":{\"type\":\"integer\",\"default\":720}},\"required\":[\"template\"]}",
        },
        .handler = probeFeatureTool,
    },
    .{
        .def = .{
            .name = "identify_equip",
            .description = "从当前帧的 ROI 识别概念礼装（只读）：彩色归一化特征余弦 + 次名 margin；x/y/w/h 传单个卡面图块（列表横带或编队礼装槽），prefix 选模板集（EquipFaces/list/ 或 equipfaces_cn/）。用于校准礼装识别，不点击",
            .schema = "{\"type\":\"object\",\"properties\":{\"x\":{\"type\":\"integer\",\"default\":0},\"y\":{\"type\":\"integer\",\"default\":0},\"w\":{\"type\":\"integer\",\"default\":1280},\"h\":{\"type\":\"integer\",\"default\":720},\"prefix\":{\"type\":\"string\",\"description\":\"模板前缀，默认 EquipFaces/list/\"},\"id\":{\"type\":\"string\",\"description\":\"可选：只比对指定礼装图鉴ID（如 9403990）\"},\"threshold\":{\"type\":\"number\",\"description\":\"余弦阈值，默认 0.88\"},\"margin\":{\"type\":\"number\",\"description\":\"第一名与第二名最小差，默认 0.12\"}}}",
        },
        .handler = identifyEquipTool,
    },
};

const start_task_description = "启动任务（与 POST /api/tasks/start 等价，支持 farm/daily/login 选项）；立即返回 run_id 与本次运行的产物路径，用 run_status(run_id) 轮询状态";
const start_task_schema = "{\"type\":\"object\",\"properties\":{\"task_id\":{\"type\":\"string\",\"description\":\"任务 id，见 list_tasks\"},\"interval_ms\":{\"type\":\"integer\",\"default\":800},\"times\":{\"type\":\"integer\"},\"quest\":{\"type\":\"string\"},\"strategy\":{\"type\":\"string\"},\"battle_profile\":{\"type\":\"string\",\"enum\":[\"fast\",\"safe\"],\"default\":\"fast\"},\"preset\":{\"type\":\"string\"},\"steps\":{\"type\":\"string\"},\"config\":{\"type\":\"string\"},\"paid_story\":{\"type\":\"boolean\",\"description\":\"每日 1 石（有偿），默认 false\"},\"battle_times\":{\"type\":\"integer\"},\"timeout_ms\":{\"type\":\"integer\"},\"output\":{\"type\":\"string\"},\"pkg\":{\"type\":\"string\"},\"formation_mode\":{\"type\":\"string\",\"enum\":[\"\",\"specified\",\"smart\",\"auto\",\"builtin\"],\"description\":\"编队方式，默认 smart\"},\"formation_id\":{\"type\":\"string\",\"description\":\"指定/回退编队槽位 1-9，默认 1\"},\"formation_fallback_auto\":{\"type\":\"boolean\",\"description\":\"前序失败后回退自动编队，默认 false\"},\"formation_fallback_builtin\":{\"type\":\"boolean\",\"description\":\"前序失败后回退第10栏游戏内置自动编队，默认 false\"}},\"required\":[\"task_id\"]}";

pub const skills = [_]mcp_ext.SkillDoc{
    .{
        .id = "templates",
        .name = "模板资源说明",
        .description = "模板来源/许可、mask 规范与阈值登记",
        .path = "games/fgo/templates/README.md",
    },
};

pub const extension = mcp_ext.Extension{
    .tools = &tools,
    .start_task = .{
        .description = start_task_description,
        .schema = start_task_schema,
    },
    .skills = &skills,
};

fn getFormationsTool(tctx: *mcp_ext.ToolContext, args: mcp_ext.Value) !mcp_ext.Value {
    _ = args;
    const a = tctx.alloc;
    const data = core.formations.configResponseJson(tctx.engine.allocator, tctx.engine.io, null) catch return failText(a, "编队配置读取失败");
    defer tctx.engine.allocator.free(data);
    return ok(a, data);
}

fn setFormationTool(tctx: *mcp_ext.ToolContext, args: mcp_ext.Value) !mcp_ext.Value {
    const a = tctx.alloc;
    if (args != .object) return failText(a, "参数必须是对象");
    const slot_i = getInt(args, "slot", 0);
    if (slot_i < 1 or slot_i > 9) return failText(a, "slot 必须是 1-9（编队 10 保留给智能/自动编队，不允许通过 MCP 修改）");
    const slot: u8 = @intCast(slot_i);
    const slots_val = args.object.get("slots") orelse return missing(a, "slots");
    if (slots_val != .array) return failText(a, "slots 必须是数组");
    if (slots_val.array.items.len > 5) return failText(a, "slots 最多 5 个己方槽位（按第 1/2/4/5/6 号位顺序，第 3 号位固定为助战空位）");

    var cfg = formations.loadConfig(tctx.alloc, tctx.io, null);
    const f = cfg.get(slot) orelse return failText(a, "slot 无效");

    var old_name: [formations.max_name_len]u8 = @splat(0);
    const old_name_slice = f.nameSlice();
    const old_name_len = old_name_slice.len;
    if (old_name_len > 0) @memcpy(old_name[0..old_name_len], old_name_slice);

    f.* = .{};
    f.slot = slot;
    if (getStr(args, "name")) |raw_name| {
        const nm = std.mem.trim(u8, raw_name, " \t\r\n");
        if (nm.len > 0) f.setName(nm);
    }
    if (f.name_len == 0 and old_name_len > 0) f.setName(old_name[0..old_name_len]);
    if (f.name_len == 0) {
        var name_buf: [32]u8 = undefined;
        const title = std.fmt.bufPrint(&name_buf, "编队 {d}", .{slot}) catch "编队";
        f.setName(title);
    }
    // 第 3 号位固定为助战空位，与游戏编队界面一致。
    f.slots[2].support = true;

    const own_slot_indices = [_]usize{ 0, 1, 3, 4, 5 };
    for (slots_val.array.items, 0..) |item, idx| {
        if (item != .object) return failText(a, "slots 每项必须是对象");
        const so = item.object;
        var sl = formations.OwnedSlot{};
        if (so.get("servant_id")) |v| {
            switch (v) {
                .string => |s| {
                    const id = std.mem.trim(u8, s, " \t\r\n");
                    if (id.len > 0) {
                        formations.validateId(id) catch return failText(a, "servant_id 无效（只能是 1-24 位数字）");
                        sl.setServant(id);
                    }
                },
                .null => {},
                else => return failText(a, "servant_id 必须是字符串"),
            }
        }
        if (so.get("equip_id")) |v| {
            switch (v) {
                .string => |s| {
                    const id = std.mem.trim(u8, s, " \t\r\n");
                    if (id.len > 0) {
                        formations.validateId(id) catch return failText(a, "equip_id 无效（只能是 1-24 位数字）");
                        sl.setEquip(id);
                    }
                },
                .null => {},
                else => return failText(a, "equip_id 必须是字符串"),
            }
        }
        f.slots[own_slot_indices[idx]] = sl;
    }

    formations.validateConfig(&cfg) catch |err| {
        const msg = try std.fmt.allocPrint(a, "编队校验失败: {s}", .{@errorName(err)});
        return failText(a, msg);
    };
    for (f.slots, 0..) |sl, i| {
        if (sl.equip_len == 0) continue;
        for (f.slots[0..i]) |prev| {
            if (prev.equip_len > 0 and std.mem.eql(u8, prev.equip(), sl.equip())) {
                const msg = try std.fmt.allocPrint(a, "同一编队内礼装重复: {s}", .{sl.equip()});
                return failText(a, msg);
            }
        }
    }

    formations.saveConfig(tctx.alloc, tctx.io, null, &cfg) catch |err| {
        const msg = try std.fmt.allocPrint(a, "编队配置保存失败: {s}", .{@errorName(err)});
        return failText(a, msg);
    };

    var r: Obj = .empty;
    try r.put(a, "ok", .{ .bool = true });
    try putInt(&r, a, "slot", slot);
    try putString(&r, a, "name", try a.dupe(u8, f.nameSlice()));
    const path_opt: ?[]u8 = formations.configPathAlloc(tctx.alloc) catch null;
    defer if (path_opt) |p| tctx.alloc.free(p);
    if (path_opt) |p| try putString(&r, a, "path", try a.dupe(u8, p));
    var slot_arr: Arr = .init(a);
    for (f.slots) |sl| {
        var so: Obj = .empty;
        try putString(&so, a, "servant_id", try a.dupe(u8, sl.servant()));
        try putString(&so, a, "equip_id", try a.dupe(u8, sl.equip()));
        try so.put(a, "support", .{ .bool = sl.support });
        try slot_arr.append(.{ .object = so });
    }
    try r.put(a, "slots", .{ .array = slot_arr });
    return okValue(a, .{ .object = r });
}

fn strategyMatchTool(tctx: *mcp_ext.ToolContext, args: mcp_ext.Value) !mcp_ext.Value {
    const a = tctx.alloc;
    const primary = getStr(args, "primary") orelse return missing(a, "primary");
    const secondary = getStr(args, "secondary") orelse "";
    const custom = getStr(args, "config") orelse "";
    var loaded = core.interlude_strategy.loadBest(tctx.engine.allocator, tctx.engine.io, custom, tctx.engine.templates.dir) catch |err| {
        var msg_buf: [256]u8 = undefined;
        const msg = std.fmt.bufPrint(&msg_buf, "关卡攻略库读取/解析失败: {s}", .{@errorName(err)}) catch "关卡攻略库读取/解析失败";
        return failText(a, msg);
    };
    defer loaded.deinit();
    const rule_opt = loaded.matchQuest(primary, secondary);
    var r: Obj = .empty;
    try putString(&r, a, "primary", primary);
    try putString(&r, a, "secondary", secondary);
    try putString(&r, a, "source_file", loaded.source_path);
    try putInt(&r, a, "rule_count", @intCast(loaded.rules.len));
    if (rule_opt) |rule| {
        r.put(a, "matched", .{ .bool = true }) catch {};
        try putString(&r, a, "name", rule.name);
        try putString(&r, a, "category", rule.category);
        try putString(&r, a, "target_mode", @tagName(rule.target_mode));
        try putString(&r, a, "status", if (rule.status.len > 0) rule.status else "auto");
        try putString(&r, a, "source", rule.source);
        try putString(&r, a, "notes", rule.notes);
        var karr: Arr = .init(a);
        for (rule.keys) |k| {
            karr.append(.{ .string = k }) catch {};
        }
        r.put(a, "keys", .{ .array = karr }) catch {};
    } else {
        r.put(a, "matched", .{ .bool = false }) catch {};
        try putString(&r, a, "reason", "no_key_matched");
    }
    return okValue(a, .{ .object = r });
}

fn mysticCodeProbeTool(tctx: *mcp_ext.ToolContext, args: mcp_ext.Value) !mcp_ext.Value {
    const a = tctx.alloc;
    _ = args;
    var ctx = tctx.engine.createContext();
    defer ctx.deinit();
    _ = ctx.refresh() catch return failEngine(tctx, a, "取帧失败");
    var detect = core.detect.Detect.init(&ctx);
    defer detect.deinit();
    var r: Obj = .empty;
    if (core.mystic_code.detectEquipped(&ctx, &detect)) |eq| {
        try r.put(a, "found", .{ .bool = true });
        try putInt(&r, a, "id", eq.id);
        try r.put(a, "score", numberValue(f64, eq.score));
    } else {
        try r.put(a, "found", .{ .bool = false });
    }
    return okValue(a, .{ .object = r });
}

fn masterSkillProbeTool(tctx: *mcp_ext.ToolContext, args: mcp_ext.Value) !mcp_ext.Value {
    const a = tctx.alloc;
    _ = args;
    var ctx = tctx.engine.createContext();
    defer ctx.deinit();
    _ = ctx.refresh() catch return failEngine(tctx, a, "取帧失败");
    var r: Obj = .empty;
    if (core.mystic_code.masterMenuScore(&ctx)) |score| {
        try r.put(a, "menu_score", numberValue(f64, score));
    }
    if (core.mystic_code.detectMasterMenuOpen(&ctx)) |open| {
        try r.put(a, "menu_open", .{ .bool = open });
    } else {
        try r.put(a, "menu_open", .{ .null = {} });
    }
    var cds: Arr = .init(a);
    for (0..3) |idx| {
        if (core.mystic_code.isMasterSkillOnCooldown(&ctx, idx)) |is_cd| {
            try cds.append(.{ .bool = is_cd });
        } else {
            try cds.append(.{ .null = {} });
        }
    }
    try r.put(a, "cooldown", .{ .array = cds });
    return okValue(a, .{ .object = r });
}

fn enemyTargetProbeTool(tctx: *mcp_ext.ToolContext, args: mcp_ext.Value) !mcp_ext.Value {
    const a = tctx.alloc;
    var ctx = tctx.engine.createContext();
    defer ctx.deinit();
    _ = ctx.refresh() catch return failEngine(tctx, a, "取帧失败");
    var detect = core.detect.Detect.init(&ctx);
    defer detect.deinit();
    const grid_arg = getInt(args, "grid", -1);
    if (grid_arg == 0 or grid_arg == 2) {
        detect.enemy_grid = @intCast(grid_arg);
    } else {
        _ = detect.setupEnemyGrid();
    }
    const n: usize = if (detect.enemy_grid == 2) 6 else 3;
    var slots: Arr = .init(a);
    var selected: Arr = .init(a);
    for (0..n) |pos| {
        const probe = detect.probeEnemyTarget(pos);
        var item: Obj = .empty;
        try putInt(&item, a, "slot", @intCast(pos + 1));
        try putInt(&item, a, "top_hits", @intCast(probe.top_hits));
        try putInt(&item, a, "left_hits", @intCast(probe.left_hits));
        try putInt(&item, a, "min_hits", @intCast(probe.min_hits));
        try item.put(a, "targeted", .{ .bool = probe.targeted });
        try slots.append(.{ .object = item });
        if (probe.targeted) try selected.append(.{ .integer = @intCast(pos + 1) });
    }
    var r: Obj = .empty;
    try putInt(&r, a, "grid", detect.enemy_grid);
    try r.put(a, "slots", .{ .array = slots });
    try r.put(a, "targeted_slots", .{ .array = selected });
    return okValue(a, .{ .object = r });
}

fn identifyServantTool(tctx: *mcp_ext.ToolContext, args: mcp_ext.Value) !mcp_ext.Value {
    const a = tctx.alloc;
    var ctx = tctx.engine.createContext();
    defer ctx.deinit();
    _ = ctx.refresh() catch return failEngine(tctx, a, "取帧失败");
    const sf = core.servant_face;
    const method_s = getStr(args, "method") orelse "feature";
    const use_feature = std.mem.eql(u8, method_s, "feature");
    // feature 路线对齐 MaaFgo formation_action：以列表头像格的眼部彩色特征识别，默认 servant_face_cn/；
    // sqdiff 路线仍可显式传 prefix 用完整立绘/其它模板做旧式比对。
    const prefix = getStr(args, "prefix") orelse "servant_face_cn/";
    const x = @as(i32, @intCast(getInt(args, "x", 0)));
    const y = @as(i32, @intCast(getInt(args, "y", 0)));
    const w = @as(i32, @intCast(getInt(args, "w", 1280)));
    const h = @as(i32, @intCast(getInt(args, "h", 720)));
    const region = vision.Rect{ .x = x, .y = y, .w = w, .h = h };

    const tables_mod = core.tables;
    const all_rows = tables_mod.loadServantList(a) catch return failText(a, "图鉴表加载失败");
    defer a.free(all_rows);
    // 按 class / rarity / id 过滤候选（参考项目先缩小候选范围的做法）。
    var rows: std.ArrayList(tables_mod.ServantListRow) = .empty;
    defer rows.deinit(a);
    const cls_filter = getStr(args, "class");
    const rarity_filter = getInt(args, "rarity", 0);
    const id_filter = getStr(args, "id");
    for (all_rows) |row| {
        if (cls_filter) |c| {
            if (!std.mem.eql(u8, row.class, c)) continue;
        }
        if (rarity_filter > 0 and row.rarity != rarity_filter) continue;
        if (id_filter) |idv| {
            if (!std.mem.eql(u8, row.id, idv)) continue;
        }
        rows.append(a, row) catch {};
    }
    if (rows.items.len == 0) return failText(a, "过滤后没有候选从者");

    var r: Obj = .empty;
    try r.put(a, "candidates", numberValue(f64, @floatFromInt(rows.items.len)));
    if (use_feature) {
        const threshold: f32 = @floatCast(getFloat(args, "threshold", 0.88));
        const margin: f32 = @floatCast(getFloat(args, "margin", 0.12));
        const res = try sf.identifyByFeature(&ctx, a, region, .{
            .rows = rows.items,
            .prefix = prefix,
            .threshold = threshold,
            .margin = margin,
        });
        try r.put(a, "method", .{ .string = "feature" });
        try r.put(a, "accepted", .{ .bool = res.accepted });
        try r.put(a, "reason", .{ .string = res.reason });
        try r.put(a, "margin", numberValue(f64, res.margin));
        if (res.best) |b| {
            var bo: Obj = .empty;
            try bo.put(a, "id", .{ .string = b.id });
            try bo.put(a, "name", .{ .string = b.name });
            try bo.put(a, "class", .{ .string = b.class });
            try bo.put(a, "cosine", numberValue(f64, b.cosine));
            try putInt(&bo, a, "x", b.x);
            try putInt(&bo, a, "y", b.y);
            try r.put(a, "best", .{ .object = bo });
        }
        if (res.second) |s| {
            var so: Obj = .empty;
            try so.put(a, "id", .{ .string = s.id });
            try so.put(a, "name", .{ .string = s.name });
            try so.put(a, "cosine", numberValue(f64, s.cosine));
            try r.put(a, "second", .{ .object = so });
        }
    } else {
        // sqdiff：遍历所有候选的全部头像模板，取全局最优与次优（按从者去重）。
        const threshold = getFloat(args, "threshold", 0.22);
        var best_score: f64 = 2.0;
        var best_name: []const u8 = "";
        var best_id: []const u8 = "";
        var best_x: i32 = 0;
        var best_y: i32 = 0;
        var second_score: f64 = 2.0;
        var names: std.ArrayList([]u8) = .empty;
        defer {
            for (names.items) |n| a.free(n);
            names.deinit(a);
        }
        for (rows.items) |*row| {
            names.clearRetainingCapacity();
            var sit = std.mem.splitScalar(u8, row.images_raw, ',');
            while (sit.next()) |stem| {
                if (stem.len == 0) continue;
                const nm = std.fmt.allocPrint(a, "{s}{s}", .{ prefix, stem }) catch continue;
                names.append(a, nm) catch a.free(nm);
            }
            const cands = try sf.matchTemplates(&ctx, a, names.items, row.id, row.name, region, threshold, &.{});
            defer a.free(cands);
            if (cands.len == 0) continue;
            const c = cands[0];
            if (c.sqdiff < best_score) {
                second_score = best_score;
                best_score = c.sqdiff;
                best_name = row.name;
                best_id = row.id;
                best_x = c.x;
                best_y = c.y;
            } else if (c.sqdiff < second_score) {
                second_score = c.sqdiff;
            }
        }
        try r.put(a, "method", .{ .string = "sqdiff" });
        try r.put(a, "accepted", .{ .bool = best_score <= threshold });
        try r.put(a, "reason", .{ .string = if (best_score <= threshold) "" else "below_threshold" });
        try r.put(a, "margin", numberValue(f64, second_score - best_score));
        if (best_name.len > 0) {
            var bo: Obj = .empty;
            try bo.put(a, "id", .{ .string = best_id });
            try bo.put(a, "name", .{ .string = best_name });
            try bo.put(a, "sqdiff", numberValue(f64, best_score));
            try putInt(&bo, a, "x", best_x);
            try putInt(&bo, a, "y", best_y);
            try r.put(a, "best", .{ .object = bo });
        }
    }
    return okValue(a, .{ .object = r });
}

fn probeFeatureTool(tctx: *mcp_ext.ToolContext, args: mcp_ext.Value) !mcp_ext.Value {
    const a = tctx.alloc;
    var ctx = tctx.engine.createContext();
    defer ctx.deinit();
    _ = ctx.refresh() catch return failEngine(tctx, a, "取帧失败");
    const tname = getStr(args, "template") orelse return missing(a, "template");
    const ef = core.equip_face;
    const region = vision.Rect{
        .x = @intCast(getInt(args, "x", 0)),
        .y = @intCast(getInt(args, "y", 0)),
        .w = @intCast(getInt(args, "w", 1280)),
        .h = @intCast(getInt(args, "h", 720)),
    };
    const img = ctx.frame() orelse return failEngine(tctx, a, "取帧失败");
    const live = try a.alloc(f32, ef.feature_len);
    defer a.free(live);
    const tpl = try a.alloc(f32, ef.feature_len);
    defer a.free(tpl);
    const ok_live = ef.fillRegionFeature(img, region, live);
    const ok_tpl = ef.templateFeature(&ctx, a, tname, tpl);
    var r: Obj = .empty;
    try r.put(a, "live_ok", .{ .bool = ok_live });
    try r.put(a, "tpl_ok", .{ .bool = ok_tpl });
    if (ok_live and ok_tpl) try r.put(a, "cosine", numberValue(f64, ef.cosine(live, tpl)));
    return okValue(a, .{ .object = r });
}

fn identifyEquipTool(tctx: *mcp_ext.ToolContext, args: mcp_ext.Value) !mcp_ext.Value {
    const a = tctx.alloc;
    var ctx = tctx.engine.createContext();
    defer ctx.deinit();
    _ = ctx.refresh() catch return failEngine(tctx, a, "取帧失败");
    const ef = core.equip_face;
    const prefix = getStr(args, "prefix") orelse "EquipFaces/list/";
    const x = @as(i32, @intCast(getInt(args, "x", 0)));
    const y = @as(i32, @intCast(getInt(args, "y", 0)));
    const w = @as(i32, @intCast(getInt(args, "w", 1280)));
    const h = @as(i32, @intCast(getInt(args, "h", 720)));
    const region = vision.Rect{ .x = x, .y = y, .w = w, .h = h };
    const tables_mod = core.tables;
    const all_rows = tables_mod.loadEquipList(a) catch return failText(a, "礼装图鉴表读取失败");
    defer a.free(all_rows);
    var rows: std.ArrayList(tables_mod.EquipListRow) = .empty;
    defer rows.deinit(a);
    const id_filter = getStr(args, "id");
    var inv = formations.loadInventory(a, ctx.deps.io);
    defer inv.deinit();
    for (all_rows) |row| {
        if (id_filter) |idv| {
            if (!std.mem.eql(u8, row.id, idv)) continue;
        } else if (inv.equips_ready and !inv.equips.contains(row.id)) {
            continue;
        }
        rows.append(a, row) catch {};
    }
    if (rows.items.len == 0) return failText(a, "礼装图鉴没有候选行");
    const threshold: f32 = @floatCast(getFloat(args, "threshold", 0.88));
    const margin: f32 = @floatCast(getFloat(args, "margin", 0.12));
    const res2 = try ef.identifyByFeature(&ctx, a, region, rows.items, prefix, threshold, margin);
    var r: Obj = .empty;
    try r.put(a, "candidates", numberValue(f64, @floatFromInt(rows.items.len)));
    try r.put(a, "accepted", .{ .bool = res2.accepted });
    try r.put(a, "reason", .{ .string = res2.reason });
    try r.put(a, "margin", numberValue(f64, res2.margin));
    if (res2.best) |b| {
        var bo: Obj = .empty;
        try bo.put(a, "id", .{ .string = b.id });
        try bo.put(a, "name", .{ .string = b.name });
        try bo.put(a, "cosine", numberValue(f64, b.cosine));
        try putInt(&bo, a, "x", b.x);
        try putInt(&bo, a, "y", b.y);
        try r.put(a, "best", .{ .object = bo });
    }
    if (res2.second) |s| {
        var so: Obj = .empty;
        try so.put(a, "id", .{ .string = s.id });
        try so.put(a, "name", .{ .string = s.name });
        try so.put(a, "cosine", numberValue(f64, s.cosine));
        try r.put(a, "second", .{ .object = so });
    }
    return okValue(a, .{ .object = r });
}
