import type { DeviceInfo, TaskDef } from "./types";

export interface MockTaskMeta extends TaskDef {
  /** 是否已在 Zig 引擎（src/engine.zig）接真分发。 */
  implemented: boolean;
  /** 任务所属阶段标签（与 tasks.zig 一致）。 */
  phase: string;
  /** 是否置顶到左侧「常用」区。 */
  pinned?: boolean;
  /** 界面运行前置提醒（仅展示提示，不阻塞）。 */
  hint?: string;
  /** 高风险/消耗性任务二次确认文案（弹出 AlertDialog）。 */
  confirmText?: string;
}

export const GROUP_ORDER = ["战斗相关", "日常行为", "基础流程", "其他"] as const;

export const APPLE_KIND_CHOICES = [
  { value: "0", title: "0 · 金苹果（黄金果实）" },
  { value: "1", title: "1 · 银苹果（白银果实）" },
  { value: "2", title: "2 · 铜苹果（赤铜果实）" },
  { value: "3", title: "3 · 蓝苹果（青铜树苗）" },
  { value: "4", title: "4 · 彩苹果（圣晶石）" },
] as const;

export const PRESET_LABELS: Record<string, string> = {
  "": "无预设（全自动最优打法）",
  safe: "safe · 稳健长线/保命",
  burst: "burst · 单回合爆发",
  "np-loop": "np-loop · 连发周转",
  charge: "charge · 充能优先",
};

export const STRATEGY_LABELS: Record<string, string> = {
  auto: "auto · 全自动最优（推荐）",
  smart: "smart · 状态感知评分",
  classic: "classic · 经典固定技能表",
  cards: "cards · 仅智能选卡",
};

export const BATTLE_PROFILE_LABELS: Record<string, string> = {
  fast: "fast · 极限省时 (3T/速刷默认)",
  safe: "safe · 稳健高难 (防翻车)",
};

export interface AccountProfile {
  masterName: string;
  level: string;
  server: string;
  uid: string;
  pkg: string;
  apCurrent: string;
  apMax: string;
  applesGold: string;
  applesSilver: string;
  applesBronze: string;
  applesBlue: string;
  servantCount: string;
  note: string;
}

export const SERVER_CHOICES = [
  { value: "国服 · B站", title: "国服 · B站" },
  { value: "国服 · 渠道", title: "国服 · 渠道服" },
  { value: "日服 · JP", title: "日服 · JP" },
] as const;

export const DEFAULT_ACCOUNT_PROFILE: AccountProfile = {
  masterName: "藤丸立香",
  level: "162",
  server: "国服 · B站",
  uid: "100,100,100,100",
  pkg: "com.bilibili.fatego",
  apCurrent: "134",
  apMax: "144",
  applesGold: "42",
  applesSilver: "18",
  applesBronze: "35",
  applesBlue: "6",
  servantCount: "148",
  note: "单账号 · 周回 / 活动日常自用",
};

export const MOCK_DEVICES: DeviceInfo[] = [
  {
    serial: "mumu:0",
    name: "MuMu 模拟器 12",
    state: "device",
    kind: "mumu",
    is_emulator: true,
    current: true,
  },
  {
    serial: "127.0.0.1:7555",
    name: "MuMu ADB 通道",
    state: "device",
    kind: "adb",
    is_emulator: true,
    current: false,
  },
  {
    serial: "emulator-5554",
    name: "Android 测试机 (USB)",
    state: "unauthorized",
    kind: "adb",
    is_emulator: false,
    current: false,
  },
  {
    serial: "192.168.1.42:5555",
    name: "无线调试设备",
    state: "offline",
    kind: "adb",
    is_emulator: false,
    current: false,
  },
];

/** 逐字镜像 src/core/tasks.zig 的 23 项任务注册表。 */
export const MOCK_TASKS: MockTaskMeta[] = [
  // ------------------------------------------------------------ 基础流程
  {
    id: "preview",
    name: "实时预览",
    description: "只连接设备并持续采样画面，用于确认坐标与模板是否对齐。",
    group: "基础流程",
    implemented: true,
    phase: "done",
    pinned: true,
    options: [
      { key: "interval", label: "采样间隔(ms)", type: "number", default: "300" },
    ],
  },
  {
    id: "login",
    name: "登录",
    description:
      "启动游戏并登录到主界面（处理公告、开始游戏、资料更新；仅 ADB 设备支持自动启动）。",
    group: "基础流程",
    implemented: true,
    phase: "Phase 4",
    hint: "自动拉起游戏仅在 ADB 设备生效；MuMu 高速通道需先手动开启游戏。",
    options: [
      {
        key: "pkg",
        label: "游戏包名",
        type: "text",
        default: "com.bilibili.fatego",
      },
      {
        key: "timeout_ms",
        label: "登录超时(ms)",
        type: "number",
        default: "90000",
      },
    ],
  },
  {
    id: "map-nav",
    name: "地图导航",
    description:
      "从主界面按 chapter/quest 数据驱动定位章节、地图地点与关卡行，抵达助战后交给 farm（FGO-py 选关表 + atlas 相机；空目标保留当前地图可见节点旧路径）。",
    group: "基础流程",
    implemented: true,
    phase: "Phase 4",
    options: [
      { key: "chapter", label: "章节/篇章路径(如 1-0)", type: "text", default: "" },
      { key: "quest", label: "关卡路径(如 1-0-0-0)", type: "text", default: "" },
    ],
  },
  {
    id: "inventory-scan",
    name: "构建从者库",
    description:
      "打开灵基一览，逐页扫描持有的从者（识别头像 + OCR 等级），输出库存 JSON。对应 MaaFgo「构建个人从者礼装库」（从者部分）。",
    group: "基础流程",
    implemented: false,
    phase: "Phase 4",
    options: [
      {
        key: "output",
        label: "输出文件",
        type: "text",
        default: "servant_inventory.json",
      },
      { key: "max_pages", label: "最多页数", type: "number", default: "400" },
    ],
  },
  {
    id: "close-game",
    name: "关闭游戏",
    description: "强停游戏进程（仅 ADB 设备支持）。",
    group: "基础流程",
    implemented: true,
    phase: "Phase 4",
    hint: "当前连接为 MuMu 高速通道时无法执行强停，请先切换至 ADB 条目。",
    confirmText: "确定强制停止游戏进程？未结算的战斗进度可能丢失。",
    options: [
      {
        key: "pkg",
        label: "游戏包名",
        type: "text",
        default: "com.bilibili.fatego",
      },
    ],
  },

  // ------------------------------------------------------------ 战斗相关
  {
    id: "farm",
    name: "自动刷本",
    description:
      "自动打完 N 场：可选关、智能/配置施放技能与宝具、助战筛选、吃苹果、统计掉落。",
    group: "战斗相关",
    implemented: true,
    phase: "Phase 3",
    pinned: true,
    options: [
      { key: "times", label: "战斗次数", type: "number", default: "1" },
      { key: "max_turn", label: "单场回合上限", type: "number", default: "40" },
      { key: "settle_ms", label: "结算等待(ms)", type: "number", default: "60000" },
      {
        key: "quest",
        label: "关卡编号(如 1-0-0-0，空=手动进本)",
        type: "text",
        default: "",
      },
      { key: "team", label: "编队编号(0=当前)", type: "number", default: "0" },
      {
        key: "strategy",
        label: "回合策略",
        type: "select",
        default: "auto",
        choices: ["auto", "smart", "classic", "cards"],
      },
      {
        key: "battle_profile",
        label: "战斗风格",
        type: "select",
        default: "fast",
        choices: ["fast", "safe"],
      },
      {
        key: "support",
        label: "助战筛选配置JSON(空=模板方式)",
        type: "text",
        default: "",
      },
      {
        key: "skills",
        label: "技能/宝具配置JSON(classic用，含换人服)",
        type: "textarea",
        default: "",
      },
      {
        key: "plan",
        label: "操作序列plan文件(JSON；空=自动)",
        type: "text",
        default: "",
      },
      {
        key: "preset",
        label: "打法预设",
        type: "select",
        default: "",
        choices: ["", "safe", "burst", "np-loop", "charge"],
      },
      { key: "apples", label: "苹果数量", type: "number", default: "0" },
      {
        key: "apple_kind",
        label: "苹果种类(0金 1银 2铜 3蓝 4彩)",
        type: "number",
        default: "0",
      },
      {
        key: "auto_formation",
        label: "自动编队(0否 1是)",
        type: "number",
        default: "0",
      },
      {
        key: "config",
        label: "攻略库JSON(空=热加载)",
        type: "text",
        default: "",
      },
      {
        key: "formation_mode",
        label: "编队方式",
        type: "select",
        default: "smart",
        choices: ["", "specified", "smart", "auto", "builtin"],
      },
      { key: "formation_id", label: "指定/回退编队", type: "text", default: "1" },
      {
        key: "formation_fallback_auto",
        label: "回退自动编队",
        type: "bool",
        default: "false",
      },
      {
        key: "formation_fallback_builtin",
        label: "回退游戏内置自动编队",
        type: "bool",
        default: "false",
      },
    ],
  },
  {
    id: "story-push",
    name: "自动推主线",
    description:
      "从当前 0 AP 剧情列表逐关推进，战后核对进度（第一步接真，需手动停在列表页起步；对应 MaaFgo 自动推主线/自动主线物语）。",
    group: "战斗相关",
    implemented: false,
    phase: "Phase 4",
    options: [
      { key: "max_battles", label: "最多战斗场数", type: "number", default: "10" },
      {
        key: "battle_profile",
        label: "战斗风格",
        type: "select",
        default: "fast",
        choices: ["fast", "safe"],
      },
      {
        key: "config",
        label: "攻略库JSON(空=热加载)",
        type: "text",
        default: "",
      },
      {
        key: "formation_mode",
        label: "编队方式",
        type: "select",
        default: "smart",
        choices: ["", "specified", "smart", "auto", "builtin"],
      },
      { key: "formation_id", label: "指定/回退编队", type: "text", default: "1" },
      {
        key: "formation_fallback_auto",
        label: "回退自动编队",
        type: "bool",
        default: "false",
      },
      {
        key: "formation_fallback_builtin",
        label: "回退游戏内置自动编队",
        type: "bool",
        default: "false",
      },
    ],
  },
  {
    id: "interlude",
    name: "自动幕间副本",
    description:
      "从幕间列表进入并逐关完成从者幕间副本（骨架，对应 MaaFgo 自动幕间副本）。",
    group: "战斗相关",
    implemented: false,
    phase: "Phase 4",
    options: [
      {
        key: "max_challenges",
        label: "最多挑战小关次数",
        type: "number",
        default: "10",
      },
      {
        key: "battle_profile",
        label: "战斗风格",
        type: "select",
        default: "fast",
        choices: ["fast", "safe"],
      },
      {
        key: "config",
        label: "攻略库JSON(空=热加载)",
        type: "text",
        default: "",
      },
      {
        key: "formation_mode",
        label: "编队方式",
        type: "select",
        default: "smart",
        choices: ["", "specified", "smart", "auto", "builtin"],
      },
      { key: "formation_id", label: "指定/回退编队", type: "text", default: "1" },
      {
        key: "formation_fallback_auto",
        label: "回退自动编队",
        type: "bool",
        default: "false",
      },
      {
        key: "formation_fallback_builtin",
        label: "回退游戏内置自动编队",
        type: "bool",
        default: "false",
      },
    ],
  },
  {
    id: "free-quest",
    name: "自动清free本",
    description:
      "反复完成未 CLEAR 的 Free Quest（第一步接真，与 story-push 共用骨架，按 CLEAR 标记过滤；对应 MaaFgo 自动清free本）。",
    group: "战斗相关",
    implemented: false,
    phase: "Phase 4",
    options: [
      { key: "max_battles", label: "最多战斗场数", type: "number", default: "10" },
      {
        key: "formation_mode",
        label: "编队方式",
        type: "select",
        default: "smart",
        choices: ["", "specified", "smart", "auto", "builtin"],
      },
      { key: "formation_id", label: "指定/回退编队", type: "text", default: "1" },
      {
        key: "formation_fallback_auto",
        label: "回退自动编队",
        type: "bool",
        default: "false",
      },
      {
        key: "formation_fallback_builtin",
        label: "回退游戏内置自动编队",
        type: "bool",
        default: "false",
      },
    ],
  },

  // ------------------------------------------------------------ 日常行为
  {
    id: "mail",
    name: "整理礼物盒(狗粮)",
    description:
      "筛选礼物盒中的从者经验值狗粮并领取：按堆叠上限领取小堆（默认），或一键全部领取。",
    group: "日常行为",
    implemented: false,
    phase: "Phase 4",
    options: [
      {
        key: "mode",
        label: "模式",
        type: "select",
        default: "stack",
        choices: ["stack", "all"],
        help: "stack=按堆叠上限领取；all=一键全部领取（筛选到的全领）",
      },
      {
        key: "max_stack",
        label: "领取堆叠上限(含)",
        type: "number",
        default: "10",
        help: "堆叠数 <= 该值才勾选领取，如 10 表示只领 ×10 及以内的堆",
      },
      {
        key: "max_select",
        label: "每轮最多勾选",
        type: "number",
        default: "99",
        help: "每轮领取前最多勾选多少堆（游戏上限 99）。背包接近满时调小，避免整轮领取失败",
      },
      { key: "star5", label: "五星狗粮", type: "bool", default: "true" },
      { key: "star4", label: "四星狗粮", type: "bool", default: "true" },
      { key: "star3", label: "三星狗粮", type: "bool", default: "true" },
      {
        key: "scrolls_per_batch",
        label: "每批下滑次数",
        type: "number",
        default: "10",
      },
      { key: "max_batches", label: "最多批次数", type: "number", default: "20" },
    ],
  },
  {
    id: "infinity-pool",
    name: "无限池",
    description:
      "在无限池（活动抽奖盒）循环抽奖至抽空或盒满（骨架；与搓丸子不同，这里指真正抽取奖励）。",
    group: "日常行为",
    implemented: false,
    phase: "Phase 4",
    options: [
      {
        key: "max_rounds",
        label: "最多轮数(0=抽空为止)",
        type: "number",
        default: "0",
      },
    ],
  },
  {
    id: "lottery",
    name: "搓丸子",
    description:
      "在彩票箱（活动抽奖盒）界面连续点抽奖，直到剩余次数不再变化（抽空为止）。需先手动进入彩票箱界面。",
    group: "日常行为",
    implemented: false,
    phase: "Phase 4",
    hint: "需先手动停留在活动抽奖盒界面再启动。",
    options: [
      { key: "max_taps", label: "最多点击次数", type: "number", default: "20000" },
    ],
  },
  {
    id: "fp",
    name: "友情池10连",
    description:
      "在友情召唤界面循环 10 连到指定次数（默认 30 次）。需先手动进入友情召唤界面。",
    group: "日常行为",
    implemented: true,
    phase: "Phase 4",
    hint: "需先手动停留在友情召唤界面；当前后端按默认连续抽至背包满或停机。",
    options: [{ key: "times", label: "10连次数", type: "number", default: "30" }],
  },
  {
    id: "daily",
    name: "一键日常",
    description:
      "读取内置/自定义日常清单并依次执行：登录、每日免费友情 10 连、每日免费 1 抽（默认不消耗有偿石；每日 1 石需显式开启）。",
    group: "日常行为",
    implemented: true,
    phase: "Phase 4",
    pinned: true,
    options: [
      { key: "config", label: "日常清单JSON(空=内置)", type: "text", default: "" },
      {
        key: "steps",
        label: "只执行步骤(逗号分隔，空=全部)",
        type: "text",
        default: "login,daily-fp,daily-permanent",
      },
      {
        key: "paid",
        label: "每日1石(消耗有偿石)",
        type: "select",
        default: "false",
        choices: ["false", "true"],
      },
      {
        key: "battle_times",
        label: "日常战斗次数(0=不刷)",
        type: "number",
        default: "0",
      },
      { key: "max_turn", label: "单场最大回合", type: "number", default: "40" },
      {
        key: "pkg",
        label: "游戏包名",
        type: "text",
        default: "com.bilibili.fatego",
      },
      {
        key: "timeout_ms",
        label: "登录超时(ms)",
        type: "number",
        default: "90000",
      },
      {
        key: "formation_mode",
        label: "编队方式",
        type: "select",
        default: "smart",
        choices: ["", "specified", "smart", "auto", "builtin"],
      },
      { key: "formation_id", label: "指定/回退编队", type: "text", default: "1" },
      {
        key: "formation_fallback_auto",
        label: "回退自动编队",
        type: "bool",
        default: "false",
      },
      {
        key: "formation_fallback_builtin",
        label: "回退游戏内置自动编队",
        type: "bool",
        default: "false",
      },
    ],
  },
  {
    id: "daily-fp",
    name: "每日免费友情",
    description:
      "从主界面进入召唤，等到友情池界面后抽每日免费 10 连（无免费次数时幂等跳过由游戏界面决定）。",
    group: "日常行为",
    implemented: true,
    phase: "Phase 4",
    options: [],
  },
  {
    id: "daily-story",
    name: "每日1石",
    description:
      "进入每日 1 石卡池完成有偿石单抽（消耗 1 个有偿圣晶石；默认不在「一键日常」里执行）。",
    group: "日常行为",
    implemented: true,
    phase: "Phase 4",
    hint: "注意：该任务会消耗 1 个有偿圣晶石！",
    confirmText: "该操作将消耗 1 个有偿圣晶石进行每日 1 石单抽，确认继续？",
    options: [],
  },
  {
    id: "daily-permanent",
    name: "常驻每日1抽",
    description: "自动抽剧情/常驻池每日免费 1 抽（对应 MaaFgo 常驻每日1抽）。",
    group: "日常行为",
    implemented: true,
    phase: "Phase 4",
    options: [],
  },
  {
    id: "talisman",
    name: "自动抽护符",
    description: "在当前卡池用呼符召唤按钮抽卡（对应 MaaFgo 自动抽护符）。",
    group: "日常行为",
    implemented: true,
    phase: "Phase 4",
    hint: "注意：呼符为抽卡资源，建议先停留在目标卡池确认再启动。",
    confirmText: "将使用呼符在当前卡池召唤，确认开始？",
    options: [
      { key: "times", label: "抽取次数", type: "number", default: "10" },
    ],
  },
  {
    id: "enhance",
    name: "强化从者",
    description:
      "自动给从者喂狗粮强化到目标等级（含突破）（骨架，对应 MaaFgo 强化从者 / BBC 自动喂从者）。",
    group: "日常行为",
    implemented: false,
    phase: "Phase 4",
    options: [
      { key: "target_level", label: "目标等级", type: "number", default: "90" },
    ],
  },
  {
    id: "skill-up",
    name: "技能升级",
    description: "在从者技能强化界面自动强化技能（骨架，对应 MaaFgo 技能升级）。",
    group: "日常行为",
    implemented: false,
    phase: "Phase 4",
    options: [
      {
        key: "target_level",
        label: "目标技能等级",
        type: "number",
        default: "10",
      },
    ],
  },
  {
    id: "append-skill",
    name: "被动升级",
    description:
      "在追加技能强化界面自动强化追加技能（骨架，对应 MaaFgo 被动升级）。",
    group: "日常行为",
    implemented: false,
    phase: "Phase 4",
    options: [
      { key: "target_level", label: "目标等级", type: "number", default: "10" },
    ],
  },

  // ------------------------------------------------------------ 其他
  {
    id: "screenshot",
    name: "截图",
    description: "立即截取当前界面并保存为 PNG（默认写入 debug/screencap/）。",
    group: "其他",
    implemented: true,
    phase: "Phase 4",
    options: [],
  },
  {
    id: "bond-fill",
    name: "自动补齐礼装",
    description:
      "从编队确认页用剩余 COST 按羁绊最大化补齐从者礼装（骨架，对应 MaaFgo 自动补齐从者礼装）。",
    group: "其他",
    implemented: false,
    phase: "Phase 4",
    options: [
      {
        key: "replace_existing",
        label: "允许更换已有礼装",
        type: "bool",
        default: "false",
      },
    ],
  },
];

export interface MockScene {
  screenLabel: string;
  wave: string;
  turnText: string;
  stageBadge: string;
  enemyName: string;
  enemyHpPct: number;
  cards: readonly { label: string; color: string; bg: string }[];
  servants: readonly { name: string; np: number; hpPct: number }[];
}

export function buildMockScene(
  taskId: string,
  stage: string,
  turn: number,
  seq: number,
): MockScene {
  if (taskId === "farm") {
    const waveNum = Math.min(3, Math.max(1, ((turn - 1) % 3) + 1));
    const enemyPct = Math.max(8, 100 - ((seq * 23) % 85));
    return {
      screenLabel: "战斗中 · 周回关卡",
      wave: `WAVE ${waveNum}/3`,
      turnText: `TURN ${Math.max(1, turn)}`,
      stageBadge: stage || "自动战斗",
      enemyName: waveNum === 3 ? "敌方首领 · 狂阶" : "自动战斗魔偶 ×3",
      enemyHpPct: enemyPct,
      cards: [
        { label: "Arts", color: "#1D4ED8", bg: "#DBEAFE" },
        { label: "Buster", color: "#B91C1C", bg: "#FEE2E2" },
        { label: "Quick", color: "#15803D", bg: "#DCFCE7" },
        { label: "Arts", color: "#1D4ED8", bg: "#DBEAFE" },
        { label: "Buster", color: "#B91C1C", bg: "#FEE2E2" },
      ],
      servants: [
        { name: "阿尔托莉雅·Caster", np: Math.min(100, 40 + ((seq * 20) % 61)), hpPct: 96 },
        { name: "摩根", np: Math.min(100, 50 + ((seq * 25) % 51)), hpPct: 88 },
        { name: "奥伯龙", np: 100, hpPct: 92 },
      ],
    };
  }
  if (taskId === "daily" || taskId === "daily-fp" || taskId === "fp" || taskId === "daily-permanent" || taskId === "daily-story" || taskId === "talisman") {
    return {
      screenLabel: "召唤界面 · 卡池预览",
      wave: "SUMMON",
      turnText: stage || "等待召唤",
      stageBadge: "1280×720 归一化",
      enemyName: taskId === "fp" || taskId === "daily-fp" ? "友情点召唤池" : "圣晶石 / 呼符召唤池",
      enemyHpPct: 100,
      cards: [
        { label: "检测召唤", color: "#1D4ED8", bg: "#DBEAFE" },
        { label: "确认按钮", color: "#15803D", bg: "#DCFCE7" },
        { label: "跳过动画", color: "#4B5563", bg: "#ECEFF3" },
      ],
      servants: [
        { name: "模板匹配状态", np: 100, hpPct: 100 },
        { name: "OCR 识别", np: 92, hpPct: 100 },
        { name: "点击中心校验", np: 100, hpPct: 100 },
      ],
    };
  }
  if (taskId === "login") {
    return {
      screenLabel: "启动与公告跳过",
      wave: "LOGIN",
      turnText: stage || "等待主界面",
      stageBadge: "标题画面检测",
      enemyName: "Fate/Grand Order 国服",
      enemyHpPct: 100,
      cards: [
        { label: "公告关闭", color: "#1D4ED8", bg: "#DBEAFE" },
        { label: "TAP START", color: "#15803D", bg: "#DCFCE7" },
      ],
      servants: [
        { name: "大厅标志检测", np: 85, hpPct: 100 },
        { name: "连续登录奖励", np: 100, hpPct: 100 },
        { name: "连接稳定", np: 100, hpPct: 100 },
      ],
    };
  }
  return {
    screenLabel: taskId === "preview" ? "实时采样监控中" : "迦勒底主界面 · 待命",
    wave: "IDLE",
    turnText: `SEQ #${seq}`,
    stageBadge: stage || "已连接模拟器",
    enemyName: "1280×720 视觉帧缓存就绪",
    enemyHpPct: 100,
    cards: [
      { label: "Buster", color: "#B91C1C", bg: "#FEE2E2" },
      { label: "Arts", color: "#1D4ED8", bg: "#DBEAFE" },
      { label: "Quick", color: "#15803D", bg: "#DCFCE7" },
    ],
    servants: [
      { name: "玛修·基列莱特", np: 100, hpPct: 100 },
      { name: "主控视觉链路", np: 100, hpPct: 100 },
      { name: "模板商店就绪", np: 100, hpPct: 100 },
    ],
  };
}
