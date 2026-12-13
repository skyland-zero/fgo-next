//! 任务注册表（功能骨架）：全部任务的定义集中在此，对照见 docs/feature-matrix.md。
//!
//! 数据来源：
//!   - 旧 Go 版 Builtin() 九个任务（preview/farm/mail/login/daily-fp/daily-story/fp/lottery/
//!     inventory-scan）的 id/name/description/options 逐字平移；
//!   - MaaFgo 的 35 个任务与 BBChannel 功能中旧 Go 尚未覆盖的，新增骨架条目（选项为暂定稿，
//!     实现切片时再按旧 Go/MaaFgo 细节收敛），group 沿用 MaaFgo 的四分组；
//!   - MaaFgo 宿主特有项（启动/关闭 bbc、Chaldea 转换、编队编辑器）列为非目标，不入册。
//!
//! 引擎分发：preview 已接真循环，其余条目目前是可运行的桩（启动后告警未实现并收尾），
//! 各自的 core 模块文件（task_*.zig）是实现落点，移植时替换桩逻辑。

const std = @import("std");
const api = @import("../api.zig");

pub const Def = struct {
    def: api.TaskDef,
    /// 骨架占位时的计划阶段（仅内部日志用，不进 API）。
    phase: []const u8,
};

const opt = api.OptionDef;

pub const defs: []const Def = &.{
    // ------------------------------------------------------------ 基础流程
    .{
        .def = .{
            .id = "preview",
            .name = "实时预览",
            .description = "只连接设备并持续采样画面，用于确认坐标与模板是否对齐。",
            .options = &.{
                .{ .key = "interval", .label = "采样间隔(ms)", .type = "number", .default = "300" },
            },
            .group = "基础流程",
        },
        .phase = "done",
    },
    .{
        .def = .{
            .id = "login",
            .name = "登录",
            .description = "启动游戏并登录到主界面（处理公告、开始游戏、资料更新；仅 ADB 设备支持自动启动）。",
            .options = &.{
                .{ .key = "pkg", .label = "游戏包名", .type = "text", .default = "com.bilibili.fatego" },
                .{ .key = "timeout_ms", .label = "登录超时(ms)", .type = "number", .default = "90000" },
            },
            .group = "基础流程",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "map-nav",
            .name = "地图导航",
            .description = "从主界面出发定位选定的主线地图或常驻副本列表，抵达后结束（骨架，对应 MaaFgo 地图导航）。",
            .options = &.{
                .{ .key = "chapter", .label = "章节", .type = "text", .default = "" },
                .{ .key = "quest", .label = "关卡编号", .type = "text", .default = "" },
            },
            .group = "基础流程",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "inventory-scan",
            .name = "构建从者库",
            .description = "打开灵基一览，逐页扫描持有的从者（识别头像 + OCR 等级），输出库存 JSON。对应 MaaFgo「构建个人从者礼装库」（从者部分）。",
            .options = &.{
                .{ .key = "output", .label = "输出文件", .type = "text", .default = "servant_inventory.json" },
                .{ .key = "max_pages", .label = "最多页数", .type = "number", .default = "400" },
            },
            .group = "基础流程",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "close-game",
            .name = "关闭游戏",
            .description = "强停游戏进程（骨架；仅 ADB 设备支持）。",
            .options = &.{
                .{ .key = "pkg", .label = "游戏包名", .type = "text", .default = "com.bilibili.fatego" },
            },
            .group = "基础流程",
        },
        .phase = "Phase 4",
    },
    // ------------------------------------------------------------ 战斗相关
    .{
        .def = .{
            .id = "farm",
            .name = "自动刷本",
            .description = "自动打完 N 场：可选关、智能/配置施放技能与宝具、助战筛选、吃苹果、统计掉落。",
            .options = &.{
                .{ .key = "times", .label = "战斗次数", .type = "number", .default = "1" },
                .{ .key = "max_turn", .label = "单场回合上限", .type = "number", .default = "40" },
                .{ .key = "settle_ms", .label = "结算等待(ms)", .type = "number", .default = "60000" },
                .{ .key = "quest", .label = "关卡编号(如 1-0-0-0，空=手动进本)", .type = "text", .default = "" },
                .{ .key = "team", .label = "编队编号(0=当前)", .type = "number", .default = "0" },
                .{ .key = "strategy", .label = "回合策略", .type = "select", .default = "auto", .choices = &.{ "auto", "smart", "classic", "cards" } },
                .{ .key = "support", .label = "助战筛选配置JSON(空=模板方式)", .type = "text", .default = "" },
                .{ .key = "skills", .label = "技能/宝具配置JSON(classic用，含换人服)", .type = "textarea", .default = "" },
                .{ .key = "plan", .label = "操作序列plan文件(JSON；空=自动)", .type = "text", .default = "" },
                .{ .key = "preset", .label = "打法预设", .type = "select", .default = "", .choices = &.{ "", "safe", "burst", "np-loop", "charge" } },
                .{ .key = "apples", .label = "苹果数量", .type = "number", .default = "0" },
                .{ .key = "apple_kind", .label = "苹果种类(0金 1银 2铜 3蓝 4彩)", .type = "number", .default = "0" },
                .{ .key = "auto_formation", .label = "自动编队(0否 1是)", .type = "number", .default = "0" },
            },
            .group = "战斗相关",
        },
        .phase = "Phase 3",
    },
    .{
        .def = .{
            .id = "story-push",
            .name = "自动推主线",
            .description = "从主线地图自动寻找 NEXT 并推进主线（骨架，对应 MaaFgo 自动推主线/自动主线物语）。",
            .options = &.{
                .{ .key = "max_battles", .label = "最多战斗场数", .type = "number", .default = "10" },
            },
            .group = "战斗相关",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "interlude",
            .name = "自动幕间副本",
            .description = "从幕间列表进入并逐关完成从者幕间副本（骨架，对应 MaaFgo 自动幕间副本）。",
            .options = &.{
                .{ .key = "max_challenges", .label = "最多挑战小关次数", .type = "number", .default = "10" },
            },
            .group = "战斗相关",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "free-quest",
            .name = "自动清free本",
            .description = "寻找数字地图点并反复完成未 CLEAR 的 Free Quest（骨架，对应 MaaFgo 自动清free本）。",
            .options = &.{
                .{ .key = "max_battles", .label = "最多战斗场数", .type = "number", .default = "10" },
            },
            .group = "战斗相关",
        },
        .phase = "Phase 4",
    },
    // ------------------------------------------------------------ 日常行为
    .{
        .def = .{
            .id = "mail",
            .name = "整理礼物盒(狗粮)",
            .description = "筛选礼物盒中的从者经验值狗粮并领取：按堆叠上限领取小堆（默认），或一键全部领取。",
            .options = &.{
                .{ .key = "mode", .label = "模式", .type = "select", .default = "stack", .choices = &.{ "stack", "all" }, .help = "stack=按堆叠上限领取；all=一键全部领取（筛选到的全领）" },
                .{ .key = "max_stack", .label = "领取堆叠上限(含)", .type = "number", .default = "10", .help = "堆叠数 <= 该值才勾选领取，如 10 表示只领 ×10 及以内的堆" },
                .{ .key = "max_select", .label = "每轮最多勾选", .type = "number", .default = "99", .help = "每轮领取前最多勾选多少堆（游戏上限 99）。背包接近满时调小，避免整轮领取失败" },
                .{ .key = "star5", .label = "五星狗粮", .type = "bool", .default = "true" },
                .{ .key = "star4", .label = "四星狗粮", .type = "bool", .default = "true" },
                .{ .key = "star3", .label = "三星狗粮", .type = "bool", .default = "true" },
                .{ .key = "scrolls_per_batch", .label = "每批下滑次数", .type = "number", .default = "10" },
                .{ .key = "max_batches", .label = "最多批次数", .type = "number", .default = "20" },
            },
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "infinity-pool",
            .name = "无限池",
            .description = "在无限池（活动抽奖盒）循环抽奖至抽空或盒满（骨架；与搓丸子不同，这里指真正抽取奖励）。",
            .options = &.{
                .{ .key = "max_rounds", .label = "最多轮数(0=抽空为止)", .type = "number", .default = "0" },
            },
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "lottery",
            .name = "搓丸子",
            .description = "在彩票箱（活动抽奖盒）界面连续点抽奖，直到剩余次数不再变化（抽空为止）。需先手动进入彩票箱界面。",
            .options = &.{
                .{ .key = "max_taps", .label = "最多点击次数", .type = "number", .default = "20000" },
            },
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "fp",
            .name = "友情池10连",
            .description = "在友情召唤界面循环 10 连到指定次数（默认 30 次）。需先手动进入友情召唤界面。",
            .options = &.{
                .{ .key = "times", .label = "10连次数", .type = "number", .default = "30" },
            },
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "daily",
            .name = "一键日常",
            .description = "读取内置/自定义日常清单并依次执行：登录、每日免费友情 10 连、每日免费 1 抽（默认不消耗有偿石；每日 1 石需显式开启）。日常任务需 3 次关卡，选关导航接线前默认关闭。",
            .options = &.{
                .{ .key = "config", .label = "日常清单JSON(空=内置)", .type = "text", .default = "" },
                .{ .key = "steps", .label = "只执行步骤(逗号分隔，空=全部)", .type = "text", .default = "login,daily-fp,daily-permanent" },
                .{ .key = "paid", .label = "每日1石(消耗有偿石)", .type = "select", .default = "false", .choices = &.{ "false", "true" } },
                .{ .key = "battle_times", .label = "日常战斗次数(0=不刷)", .type = "number", .default = "0" },
                .{ .key = "max_turn", .label = "单场最大回合", .type = "number", .default = "40" },
                .{ .key = "pkg", .label = "游戏包名", .type = "text", .default = "com.bilibili.fatego" },
                .{ .key = "timeout_ms", .label = "登录超时(ms)", .type = "number", .default = "90000" },
            },
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "daily-fp",
            .name = "每日免费友情",
            .description = "从主界面进入召唤，等到友情池界面后抽每日免费 10 连（无免费次数时幂等跳过由游戏界面决定）。",
            .options = &.{},
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "daily-story",
            .name = "每日1石",
            .description = "进入每日 1 石卡池完成有偿石单抽（消耗 1 个有偿圣晶石；默认不在「一键日常」里执行）。",
            .options = &.{},
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "daily-permanent",
            .name = "常驻每日1抽",
            .description = "自动抽剧情/常驻池每日免费 1 抽（对应 MaaFgo 常驻每日1抽）。",
            .options = &.{},
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "talisman",
            .name = "自动抽护符",
            .description = "在当前卡池用呼符召唤按钮抽卡（骨架，对应 MaaFgo 自动抽护符）。",
            .options = &.{
                .{ .key = "times", .label = "抽取次数", .type = "number", .default = "10" },
            },
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "enhance",
            .name = "强化从者",
            .description = "自动给从者喂狗粮强化到目标等级（含突破）（骨架，对应 MaaFgo 强化从者 / BBC 自动喂从者）。",
            .options = &.{
                .{ .key = "target_level", .label = "目标等级", .type = "number", .default = "90" },
            },
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "skill-up",
            .name = "技能升级",
            .description = "在从者技能强化界面自动强化技能（骨架，对应 MaaFgo 技能升级）。",
            .options = &.{
                .{ .key = "target_level", .label = "目标技能等级", .type = "number", .default = "10" },
            },
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "append-skill",
            .name = "被动升级",
            .description = "在追加技能强化界面自动强化追加技能（骨架，对应 MaaFgo 被动升级）。",
            .options = &.{
                .{ .key = "target_level", .label = "目标等级", .type = "number", .default = "10" },
            },
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    // ------------------------------------------------------------ 其他
    .{
        .def = .{
            .id = "screenshot",
            .name = "截图",
            .description = "立即截取当前界面并保存为 PNG（骨架，对应 MaaFgo 截图）。",
            .options = &.{},
            .group = "其他",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "bond-fill",
            .name = "自动补齐礼装",
            .description = "从编队确认页用剩余 COST 按羁绊最大化补齐从者礼装（骨架，对应 MaaFgo 自动补齐从者礼装）。",
            .options = &.{
                .{ .key = "replace_existing", .label = "允许更换已有礼装", .type = "bool", .default = "false" },
            },
            .group = "其他",
        },
        .phase = "Phase 4",
    },
};

pub fn find(id: []const u8) ?*const Def {
    for (defs) |*d| {
        if (std.mem.eql(u8, d.def.id, id)) return d;
    }
    return null;
}

fn writeOption(w: *std.Io.Writer, o: *const api.OptionDef) !void {
    // 每个字段自闭合（写完值自带引号），末尾只补对象右括号，避免悬空引号。
    try w.writeAll("{\"key\":\"");
    try api.writeJsonStringContent(w, o.key);
    try w.writeAll("\",\"label\":\"");
    try api.writeJsonStringContent(w, o.label);
    try w.writeAll("\",\"type\":\"");
    try api.writeJsonStringContent(w, o.type);
    try w.writeAll("\"");
    if (o.default.len > 0) {
        try w.writeAll(",\"default\":\"");
        try api.writeJsonStringContent(w, o.default);
        try w.writeAll("\"");
    }
    if (o.choices.len > 0) {
        try w.writeAll(",\"choices\":[");
        for (o.choices, 0..) |c, i| {
            if (i > 0) try w.writeAll(",");
            try w.writeAll("\"");
            try api.writeJsonStringContent(w, c);
            try w.writeAll("\"");
        }
        try w.writeAll("]");
    }
    if (o.help.len > 0) {
        try w.writeAll(",\"help\":\"");
        try api.writeJsonStringContent(w, o.help);
        try w.writeAll("\"");
    }
    try w.writeAll("}");
}

/// GET /api/tasks 的 JSON 数组（字段省略规则与旧 Go omitempty 对齐）。
pub fn writeAllJson(w: *std.Io.Writer) !void {
    try w.writeAll("[");
    for (defs, 0..) |*d, i| {
        if (i > 0) try w.writeAll(",");
        try w.writeAll("{\"id\":\"");
        try api.writeJsonStringContent(w, d.def.id);
        try w.writeAll("\",\"name\":\"");
        try api.writeJsonStringContent(w, d.def.name);
        if (d.def.description.len > 0) {
            try w.writeAll("\",\"description\":\"");
            try api.writeJsonStringContent(w, d.def.description);
        }
        try w.writeAll("\",\"options\":[");
        for (d.def.options, 0..) |*o, j| {
            if (j > 0) try w.writeAll(",");
            try writeOption(w, o);
        }
        try w.writeAll("]");
        if (d.def.group.len > 0) {
            try w.writeAll(",\"group\":\"");
            try api.writeJsonStringContent(w, d.def.group);
            try w.writeAll("\"");
        }
        try w.writeAll("}");
    }
    try w.writeAll("]\n");
}

test "注册表 id 唯一且齐全" {
    try std.testing.expect(defs.len >= 20);
    for (defs, 0..) |*d, i| {
        for (defs[i + 1 ..]) |*other| {
            try std.testing.expect(!std.mem.eql(u8, d.def.id, other.def.id));
        }
        try std.testing.expect(d.def.name.len > 0);
        try std.testing.expect(d.def.group.len > 0);
    }
}

test "按 id 查找与旧 Go 九任务对齐" {
    const testing = std.testing;
    for ([_][]const u8{ "preview", "farm", "mail", "login", "daily-fp", "daily-story", "fp", "lottery", "inventory-scan" }) |id| {
        try testing.expect(find(id) != null);
    }
    try testing.expectEqual(@as(?*const Def, null), find("no-such-task"));
    const farm = find("farm").?;
    try testing.expectEqualStrings("自动刷本", farm.def.name);
    try testing.expectEqualStrings("Phase 3", farm.phase);
    const preview = find("preview").?;
    try testing.expectEqualStrings("300", preview.def.options[0].default);
    try testing.expectEqualStrings("done", preview.phase);
}

test "任务列表 JSON 形态" {
    const testing = std.testing;
    var aw = std.Io.Writer.Allocating.init(testing.allocator);
    defer aw.deinit();
    try writeAllJson(&aw.writer);
    const s = try aw.toOwnedSlice();
    defer testing.allocator.free(s);
    try testing.expect(std.mem.indexOf(u8, s, "\"id\":\"farm\"") != null);
    try testing.expect(std.mem.indexOf(u8, s, "\"group\":\"日常行为\"") != null);
    try testing.expect(std.mem.indexOf(u8, s, "\"choices\":[\"stack\",\"all\"]") != null);
    try testing.expect(std.mem.indexOf(u8, s, "\"plan\"") != null);

    // 真解析一遍：手写 JSON 拼接的引号/逗号错误靠子串检查发现不了，必须过解析器。
    var parsed = try std.json.parseFromSlice(std.json.Value, testing.allocator, s, .{});
    defer parsed.deinit();
    try testing.expect(parsed.value == .array);
    try testing.expectEqual(@as(usize, defs.len), parsed.value.array.items.len);
    const farm = parsed.value.array.items[5];
    try testing.expect(farm == .object);
    try testing.expectEqualStrings("farm", farm.object.get("id").?.string);
}
