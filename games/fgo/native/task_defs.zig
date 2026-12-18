//! 任务注册表（功能骨架）：全部任务的定义集中在此，对照见 docs/feature-matrix.md。
//!
//! 数据来源：
//!   - 内置任务（preview/farm/mail/login/daily-fp/daily-story/fp/lottery/
//!     inventory-scan）的 id/name/description/options 逐字平移；
//!   - MaaFgo 的 35 个任务与 BBChannel 功能中尚未覆盖的，新增骨架条目（选项为暂定稿，
//!     实现切片时再按 MaaFgo 细节收敛），group 沿用 MaaFgo 的四分组；
//!   - MaaFgo 宿主特有项（启动/关闭 bbc、Chaldea 转换、编队编辑器）列为非目标，不入册。
//!
//! 引擎分发：preview 已接真循环，其余条目目前是可运行的桩（启动后告警未实现并收尾），
//! 各自的 core 模块文件（task_*.zig）是实现落点，移植时替换桩逻辑。

const std = @import("std");
const fgo = @import("fgo_next");
const api = fgo.api;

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
            .description = "从主界面按 chapter/quest 数据驱动定位章节、地图地点与关卡行，抵达助战后交给 farm（FGO-py 选关表 + atlas 相机；空目标保留当前地图可见节点旧路径）。",
            .options = &.{
                .{ .key = "chapter", .label = "章节/篇章路径(如 1-0)", .type = "text", .default = "" },
                .{ .key = "quest", .label = "关卡路径(如 1-0-0-0)", .type = "text", .default = "" },
            },
            .group = "基础流程",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "inventory-scan",
            .name = "构建从者库",
            .description = "自动进入灵基一览，按 MaaFgo 8 列小图标逐页识别持有从者与概念礼装（星级锚行相位 + 头像特征 + 完整模板复核），扫到底后原子输出库存 JSON。范围可选从者/礼装/两者（默认两者），礼装可选全部四五星或仅羁绊。",
            .options = &.{
                .{ .key = "output", .label = "输出文件", .type = "text", .default = "servant_inventory.json" },
                .{ .key = "max_pages", .label = "最多页数", .type = "number", .default = "400" },
                .{ .key = "scope", .label = "构建范围", .type = "select", .default = "both", .choices = &.{ "servants", "equips", "both" }, .help = "servants=只扫从者；equips=只扫礼装；both=先扫从者再扫礼装" },
                .{ .key = "equip_filter", .label = "礼装范围", .type = "select", .default = "all", .choices = &.{ "all", "bond" }, .help = "all=全部四五星礼装；bond=仅羁绊礼装" },
            },
            .group = "基础流程",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "roster-scan",
            .name = "整理从者详情",
            .description = "自动进入灵基一览（等级顺序降序/小图标），遍历持有从者并进入 4/5 星从者详情页 OCR 读取从者等级、宝具等级、3 个持有技能与 5 个追加技能等级（及羁绊等级），原子输出 JSON。默认输出 servant_details.json。",
            .options = &.{
                .{ .key = "output", .label = "输出文件", .type = "text", .default = "servant_details.json" },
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
                .{ .key = "quest", .label = "关卡编号/名称(如 1-0-0-0 或 高文，空=当前)", .type = "text", .default = "" },
                .{ .key = "config", .label = "攻略库JSON(空=热加载 games/fgo/tables/quest_strategies.json)", .type = "text", .default = "" },
                .{ .key = "team", .label = "编队编号(0=当前)", .type = "number", .default = "0" },
                .{ .key = "strategy", .label = "回合策略", .type = "select", .default = "auto", .choices = &.{ "auto", "smart", "classic", "cards" } },
                .{ .key = "battle_profile", .label = "战斗风格", .type = "select", .default = "fast", .choices = &.{ "fast", "safe" }, .help = "fast=极限省时(3T/速刷：降延迟/省无用防技/低血留大Buff/多敌自动转火)；safe=稳健高难(防翻车：开生存回血/遇敌满充能放防/稳妥交宝具)" },
                .{ .key = "support", .label = "助战筛选配置JSON(空=模板方式)", .type = "text", .default = "" },
                .{ .key = "skills", .label = "技能/宝具配置JSON(classic用，含换人服)", .type = "textarea", .default = "" },
                .{ .key = "plan", .label = "操作序列plan文件(JSON；空=自动)", .type = "text", .default = "" },
                .{ .key = "preset", .label = "打法预设", .type = "select", .default = "", .choices = &.{ "", "safe", "burst", "np-loop", "charge" } },
                .{ .key = "apples", .label = "苹果数量", .type = "number", .default = "0" },
                .{ .key = "apple_kind", .label = "苹果种类(0金 1银 2铜 3蓝 4彩)", .type = "number", .default = "0" },
                .{ .key = "auto_formation", .label = "自动编队(0否 1是)", .type = "number", .default = "0" },
                .{ .key = "formation_mode", .label = "编队方式", .type = "select", .default = "smart", .choices = &.{ "", "specified", "smart", "auto", "builtin" }, .help = "空=沿用旧编队编号/当前编队；specified=直接指定编队；smart=智能编队（攻略优先，按开关回退）；auto=自动编队；builtin=游戏内置自动编队" },
                .{ .key = "formation_id", .label = "指定/回退编队", .type = "text", .default = "1", .help = "编队槽位号 1-9；指定编队直接使用，智能编队时作为回退指定编队" },
                .{ .key = "formation_fallback_auto", .label = "回退自动编队", .type = "bool", .default = "false", .help = "智能编队/回退指定编队失败后，是否尝试程序自动编队" },
                .{ .key = "formation_fallback_builtin", .label = "回退游戏内置自动编队", .type = "bool", .default = "false", .help = "前序编队失败后，是否切换到第 10 栏使用游戏内置自动编队" },
            },
            .group = "战斗相关",
        },
        .phase = "Phase 3",
    },
    .{
        .def = .{
            .id = "story-push",
            .name = "自动推主线",
            .description = "从当前 0 AP 剧情列表逐关推进，战后核对进度（第一步接真，需手动停在列表页起步；对应 MaaFgo 自动推主线/自动主线物语）。",
            .options = &.{
                .{ .key = "max_battles", .label = "最多战斗场数", .type = "number", .default = "10" },
                .{ .key = "battle_profile", .label = "战斗风格", .type = "select", .default = "fast", .choices = &.{ "fast", "safe" } },
                .{ .key = "config", .label = "攻略库JSON(空=热加载 games/fgo/tables/quest_strategies.json)", .type = "text", .default = "" },
                .{ .key = "formation_mode", .label = "编队方式", .type = "select", .default = "smart", .choices = &.{ "", "specified", "smart", "auto", "builtin" }, .help = "空=沿用旧设置；specified=直接指定编队；smart=智能编队（攻略优先，按开关回退）；auto=自动编队；builtin=游戏内置自动编队" },
                .{ .key = "formation_id", .label = "指定/回退编队", .type = "text", .default = "1", .help = "编队槽位号 1-9；指定编队直接使用，智能编队时作为回退指定编队" },
                .{ .key = "formation_fallback_auto", .label = "回退自动编队", .type = "bool", .default = "false", .help = "智能编队/回退指定编队失败后，是否尝试程序自动编队" },
                .{ .key = "formation_fallback_builtin", .label = "回退游戏内置自动编队", .type = "bool", .default = "false", .help = "前序编队失败后，是否切换到第 10 栏使用游戏内置自动编队" },
            },
            .group = "战斗相关",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "interlude",
            .name = "自动幕间副本",
            .description = "从迦门「幕间物语」列表逐行识别并挑战从者幕间（含专属地图/纯剧情；复用 farm 战斗与助战）。对应 MaaFgo 自动幕间副本。",
            .options = &.{
                .{ .key = "max_challenges", .label = "最多挑战次数(含纯剧情，0=不限)", .type = "number", .default = "10" },
                .{ .key = "skip_story", .label = "跳过纯剧情并计次", .type = "bool", .default = "true" },
                .{ .key = "auto_handle_restrictions", .label = "先发不足时自动编队", .type = "bool", .default = "true" },
                .{ .key = "strategy", .label = "回合策略", .type = "select", .default = "auto", .choices = &.{ "auto", "smart", "classic", "cards" } },
                .{ .key = "battle_profile", .label = "战斗风格", .type = "select", .default = "fast", .choices = &.{ "fast", "safe" }, .help = "fast=极限省时(速刷默认)；safe=稳健高难(防翻车)" },
                .{ .key = "preset", .label = "打法预设", .type = "select", .default = "", .choices = &.{ "", "safe", "burst", "np-loop", "charge" } },
                .{ .key = "config", .label = "攻略库JSON(空=热加载 games/fgo/tables/quest_strategies.json)", .type = "text", .default = "" },
                .{ .key = "plan", .label = "操作序列plan文件(JSON；空=自动)", .type = "text", .default = "" },
                .{ .key = "support", .label = "助战筛选配置JSON(空=模板方式)", .type = "text", .default = "" },
                .{ .key = "support_template", .label = "助战定向模板名", .type = "text", .default = "" },
                .{ .key = "skills", .label = "技能/宝具配置JSON(classic用)", .type = "textarea", .default = "" },
                .{ .key = "apples", .label = "苹果数量", .type = "number", .default = "0" },
                .{ .key = "apple_kind", .label = "苹果种类(0金 1银 2铜 3蓝 4彩)", .type = "number", .default = "0" },
                .{ .key = "max_turn", .label = "单场回合上限", .type = "number", .default = "40" },
                .{ .key = "settle_ms", .label = "结算/进本等待(ms)", .type = "number", .default = "60000" },
                .{ .key = "timeout_ms", .label = "单步超时(ms)", .type = "number", .default = "90000" },
                .{ .key = "formation_mode", .label = "编队方式", .type = "select", .default = "smart", .choices = &.{ "", "specified", "smart", "auto", "builtin" }, .help = "空=沿用旧设置；specified=直接指定编队；smart=智能编队（攻略优先，按开关回退）；auto=自动编队；builtin=游戏内置自动编队" },
                .{ .key = "formation_id", .label = "指定/回退编队", .type = "text", .default = "1", .help = "编队槽位号 1-9；指定编队直接使用，智能编队时作为回退指定编队" },
                .{ .key = "formation_fallback_auto", .label = "回退自动编队", .type = "bool", .default = "false", .help = "智能编队/回退指定编队失败后，是否尝试程序自动编队" },
                .{ .key = "formation_fallback_builtin", .label = "回退游戏内置自动编队", .type = "bool", .default = "false", .help = "前序编队失败后，是否切换到第 10 栏使用游戏内置自动编队" },
            },
            .group = "战斗相关",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "free-quest",
            .name = "自动清free本",
            .description = "反复完成未 CLEAR 的 Free Quest（第一步接真，与 story-push 共用骨架，按 CLEAR 标记过滤；对应 MaaFgo 自动清free本）。",
            .options = &.{
                .{ .key = "max_battles", .label = "最多战斗场数", .type = "number", .default = "10" },
                .{ .key = "battle_profile", .label = "战斗风格", .type = "select", .default = "fast", .choices = &.{ "fast", "safe" } },
                .{ .key = "config", .label = "攻略库JSON(空=热加载 games/fgo/tables/quest_strategies.json)", .type = "text", .default = "" },
                .{ .key = "formation_mode", .label = "编队方式", .type = "select", .default = "smart", .choices = &.{ "", "specified", "smart", "auto", "builtin" }, .help = "空=沿用旧设置；specified=直接指定编队；smart=智能编队（攻略优先，按开关回退）；auto=自动编队；builtin=游戏内置自动编队" },
                .{ .key = "formation_id", .label = "指定/回退编队", .type = "text", .default = "1", .help = "编队槽位号 1-9；指定编队直接使用，智能编队时作为回退指定编队" },
                .{ .key = "formation_fallback_auto", .label = "回退自动编队", .type = "bool", .default = "false", .help = "智能编队/回退指定编队失败后，是否尝试程序自动编队" },
                .{ .key = "formation_fallback_builtin", .label = "回退游戏内置自动编队", .type = "bool", .default = "false", .help = "前序编队失败后，是否切换到第 10 栏使用游戏内置自动编队" },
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
            .description = "自动从活动报酬进入无限池奖池，连抽至抽空后重置奖池继续下一箱；满盒停机。与 lottery 的区别：本任务自动进池并管理多箱。",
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
                .{ .key = "formation_mode", .label = "编队方式", .type = "select", .default = "smart", .choices = &.{ "", "specified", "smart", "auto", "builtin" }, .help = "空=沿用旧设置；specified=直接指定编队；smart=智能编队（攻略优先，按开关回退）；auto=自动编队；builtin=游戏内置自动编队" },
                .{ .key = "formation_id", .label = "指定/回退编队", .type = "text", .default = "1", .help = "编队槽位号 1-9；指定编队直接使用，智能编队时作为回退指定编队" },
                .{ .key = "formation_fallback_auto", .label = "回退自动编队", .type = "bool", .default = "false", .help = "智能编队/回退指定编队失败后，是否尝试程序自动编队" },
                .{ .key = "formation_fallback_builtin", .label = "回退游戏内置自动编队", .type = "bool", .default = "false", .help = "前序编队失败后，是否切换到第 10 栏使用游戏内置自动编队" },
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
            .description = "选人（联动/全表/当前已选）后自动喂狗粮到目标等级（含突破）；可选礼物盒补领循环、手动筛选素材。选材模式 auto 沿用游戏内推荐选择条件，请预先在游戏里设好。对应 MaaFgo 强化从者。",
            .options = &.{
                .{ .key = "servant_mode", .label = "从者选择方式", .type = "select", .default = "link", .choices = &.{ "link", "all", "current" }, .help = "link=星级/职介/从者名联动选择（界面上方选择器选人）；all=搜索全从者；current=当前界面已选从者（需先在游戏打开从者强化页选中）" },
                .{ .key = "servant_id", .label = "目标从者ID", .type = "text", .default = "", .help = "选择器下方也可手填图鉴 ID（如 1100100）；current 模式留空接管当前已选从者" },
                .{ .key = "target_level", .label = "目标等级(留空=满级)", .type = "number", .default = "", .help = "1-120；留空时按所选从者稀有度满级（0星60/1星65/2星70/3-4星80/5星90）" },
                .{ .key = "exp_bonus", .label = "获得EXP 2倍及以上", .type = "bool", .default = "false", .help = "活动加成从者头像带闪烁字样时开启：只点选带该字样的同名从者" },
                .{ .key = "tidy_giftbox", .label = "自动从礼物盒获取经验", .type = "bool", .default = "false", .help = "狗粮用完后去礼物盒领取经验卡再继续喂，直到达标或礼物盒无可领" },
                .{ .key = "mail_mode", .label = "礼盒领取模式", .type = "select", .default = "stack", .choices = &.{ "stack", "all" }, .help = "tidy_giftbox 开启时生效：stack=按堆叠上限领取；all=一键全部领取" },
                .{ .key = "max_stack", .label = "礼盒领取堆叠上限(含)", .type = "number", .default = "10" },
                .{ .key = "star3", .label = "领取三星狗粮", .type = "bool", .default = "true" },
                .{ .key = "star4", .label = "领取四星狗粮", .type = "bool", .default = "true" },
                .{ .key = "star5", .label = "领取五星狗粮", .type = "bool", .default = "true" },
                .{ .key = "stop_at_cap", .label = "满级时停在界面不突破", .type = "bool", .default = "false", .help = "到达当前再临阶段等级上限时停机（不执行突破），需要突破时关闭本项" },
                .{ .key = "material_mode", .label = "素材选择方式", .type = "select", .default = "auto", .choices = &.{ "auto", "manual" }, .help = "auto=游戏自动填充（沿用游戏内推荐选择条件）；manual=手动筛选，只点识别到的种火（可选芙芙）" },
                .{ .key = "use_star1", .label = "手动:使用一星种火", .type = "bool", .default = "false" },
                .{ .key = "use_star2", .label = "手动:使用二星种火", .type = "bool", .default = "false" },
                .{ .key = "use_star3", .label = "手动:使用三星种火", .type = "bool", .default = "true" },
                .{ .key = "use_star4", .label = "手动:使用四星种火", .type = "bool", .default = "true" },
                .{ .key = "use_star5", .label = "手动:使用五星种火", .type = "bool", .default = "true" },
                .{ .key = "include_fou", .label = "手动:包含芙芙", .type = "bool", .default = "false", .help = "芙芙会永久提升 HP/ATK；仅手动模式下开启才会点选芙芙卡" },
                .{ .key = "max_upgrades", .label = "最多强化次数", .type = "number", .default = "120", .help = "安全上限：累计强化批次达到该值停机" },
            },
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "skill-up",
            .name = "技能升级",
            .description = "在从者技能强化界面强化 3 个主动技能：全部到目标等级，或逐个指定等级（需手动进入该界面；不负责导航）。对应 MaaFgo 技能升级。",
            .options = &.{
                .{ .key = "mode", .label = "强化模式", .type = "select", .default = "all", .choices = &.{ "all", "custom" }, .help = "all=3 个技能都升到目标等级；custom=逐技能单独设目标（0=不强化）" },
                .{ .key = "target_level", .label = "目标技能等级(1-10)", .type = "number", .default = "10" },
                .{ .key = "skill1_level", .label = "技能1目标等级(0=不强化)", .type = "select", .default = "0", .choices = &.{ "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10" } },
                .{ .key = "skill2_level", .label = "技能2目标等级(0=不强化)", .type = "select", .default = "0", .choices = &.{ "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10" } },
                .{ .key = "skill3_level", .label = "技能3目标等级(0=不强化)", .type = "select", .default = "0", .choices = &.{ "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10" } },
                .{ .key = "check_only", .label = "只读检查等级(不强化)", .type = "bool", .default = "false", .help = "只读取并记录各槽当前等级，不点强化按钮、不消耗材料" },
                .{ .key = "max_upgrades", .label = "最多强化次数", .type = "number", .default = "120" },
            },
            .group = "日常行为",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "append-skill",
            .name = "被动升级",
            .description = "在追加技能强化界面强化 5 个追加技能：全部到目标等级，或逐个指定（0=不解锁跳过，选等级则自动解放）。需手动进入该界面。对应 MaaFgo 被动升级。",
            .options = &.{
                .{ .key = "mode", .label = "强化模式", .type = "select", .default = "all", .choices = &.{ "all", "custom" }, .help = "all=5 个技能都升到目标等级；custom=逐技能单独设目标（0=不解锁）" },
                .{ .key = "target_level", .label = "目标技能等级(1-10)", .type = "number", .default = "10" },
                .{ .key = "append1_level", .label = "追加技能1(0=不解锁)", .type = "select", .default = "0", .choices = &.{ "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10" } },
                .{ .key = "append2_level", .label = "追加技能2(0=不解锁)", .type = "select", .default = "0", .choices = &.{ "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10" } },
                .{ .key = "append3_level", .label = "追加技能3(0=不解锁)", .type = "select", .default = "0", .choices = &.{ "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10" } },
                .{ .key = "append4_level", .label = "追加技能4(0=不解锁)", .type = "select", .default = "0", .choices = &.{ "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10" } },
                .{ .key = "append5_level", .label = "追加技能5(0=不解锁)", .type = "select", .default = "0", .choices = &.{ "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10" } },
                .{ .key = "unlock_skills", .label = "全部模式自动解放未解锁技能", .type = "bool", .default = "false", .help = "仅全部模式生效；自定义模式以各槽目标是否为 0 决定是否解放" },
                .{ .key = "check_only", .label = "只读检查等级(不强化)", .type = "bool", .default = "false", .help = "只读取并记录各槽当前等级，不点强化按钮、不消耗材料" },
                .{ .key = "max_upgrades", .label = "最多强化次数", .type = "number", .default = "120" },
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
            .description = "从编队确认页进入编辑页，只填真正的空从者/礼装位（已有人选不替换），按本地库存与星级/羁绊礼装优先挑选，复核 COST 后提交编队。需用户先停在编队确认页；对应 MaaFgo 当前编队羁绊补齐的最小闭环。",
            .options = &.{
                .{ .key = "replace_existing", .label = "允许卸下并重配已有礼装", .type = "bool", .default = "false", .help = "默认关闭：只填空位，已有从者与礼装不动；开启后礼装可卸下重配（助战不动）" },
                .{ .key = "max_fills", .label = "最多补入空位数", .type = "number", .default = "5" },
                .{ .key = "output", .label = "本地库存JSON(留空用默认)", .type = "text", .default = "servant_inventory.json" },
            },
            .group = "其他",
        },
        .phase = "Phase 4",
    },
    .{
        .def = .{
            .id = "formation-import",
            .name = "读取游戏编队",
            .description = "只读读取游戏内已设置的 10 个编队栏（从者/礼装/助战位）到编队配置；不修改游戏编队、不消耗 AP。若从主界面开始，会尝试模板识别导航到编成页面。",
            .options = &.{},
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

/// GET /api/tasks 的 JSON 数组。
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

test "按 id 查找任务" {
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
