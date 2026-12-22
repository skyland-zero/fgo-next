import type { DeviceInfo, TaskDef } from "./types";
import { GENERATED_FLOW_TASKS } from "./taskCatalog.generated";

export interface MockTaskMeta extends TaskDef {
  /** 是否已在 Zig 引擎（framework/engine/engine.zig）接真分发。 */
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

export const GROUP_ORDER = ["战斗周回", "日常任务", "强化整备", "盘点工具"] as const;

export const APPLE_KIND_CHOICES = [
  { value: "0", title: "金苹果（黄金果实）" },
  { value: "1", title: "银苹果（白银果实）" },
  { value: "2", title: "铜苹果（赤铜果实）" },
  { value: "3", title: "青苹果（青铜树苗）" },
  { value: "4", title: "彩苹果（圣晶石）" },
] as const;

export const PRESET_LABELS: Record<string, string> = {
  "": "无预设（全自动最优打法）",
  safe: "稳健长线 / 保命",
  burst: "单回合爆发",
  "np-loop": "连发周转",
  charge: "充能优先",
};

export const STRATEGY_LABELS: Record<string, string> = {
  auto: "全自动最优（推荐）",
  smart: "状态感知评分",
  classic: "固定技能顺序",
  cards: "仅智能选卡",
};

export const BATTLE_PROFILE_LABELS: Record<string, string> = {
  fast: "极限省时（速刷默认）",
  safe: "稳健高难（防翻车）",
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
  heroBanner?: string;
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
  note: "",
  heroBanner: "star_castoria",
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

/** native 任务：镜像 games/fgo/native/task_defs.zig（仍保留的 5 项）；TS 流程任务由 taskCatalog.generated.ts 提供。 */
const NATIVE_MOCK_TASKS: MockTaskMeta[] = [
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
    id: "close-game",
    name: "关闭游戏",
    description: "强停游戏进程（仅 ADB 设备支持）。",
    group: "基础流程",
    implemented: true,
    phase: "Phase 4",
    hint: "当前连接为 MuMu 高速通道时无法执行强停，请先切换至 ADB 条目。",
    confirmText: "确定强制停止游戏进程？未结算的战斗进度可能丢失。",
    options: [
      { key: "pkg", label: "游戏包名", type: "text", default: "com.bilibili.fatego" },
    ],
  },
  {
    id: "farm",
    name: "自动刷本（原生）",
    description: "原生直跑连刷：默认刷当前关卡列表最上方第一个完整可见关卡（不滑动列表）。如需指定关卡自动导航，请使用「常用 → 自动刷本」。",
    group: "战斗相关",
    implemented: true,
    phase: "Phase 3",
    options: [
      { key: "times", label: "战斗次数", type: "number", default: "1" },
      { key: "max_turn", label: "单场回合上限", type: "number", default: "40" },
      { key: "settle_ms", label: "结算等待(ms)", type: "number", default: "60000" },
      { key: "quest", label: "关卡编号/名称(如 1-0-0-0 或 高文，空=当前)", type: "text", default: "" },
      { key: "config", label: "策略包目录(空=热加载 games/fgo/strategies/dist)", type: "text", default: "" },
      { key: "team", label: "编队编号(0=当前)", type: "number", default: "0" },
      { key: "strategy", label: "回合策略", type: "select", default: "auto", choices: ["auto", "smart", "classic", "cards"] },
      { key: "battle_profile", label: "战斗风格", type: "select", default: "fast", choices: ["fast", "safe"], help: "fast=极限省时(3T/速刷：降延迟/省无用防技/低血留大Buff/多敌自动转火)；safe=稳健高难(防翻车：开生存回血/遇敌满充能放防/稳妥交宝具)" },
      { key: "support", label: "助战筛选配置JSON(空=模板方式)", type: "text", default: "" },
      { key: "skills", label: "技能/宝具配置JSON(classic用，含换人服)", type: "textarea", default: "" },
      { key: "plan", label: "操作序列plan文件(JSON；空=自动)", type: "text", default: "" },
      { key: "preset", label: "打法预设", type: "select", default: "", choices: ["", "safe", "burst", "np-loop", "charge"] },
      { key: "apples", label: "苹果数量", type: "number", default: "0" },
      { key: "apple_kind", label: "苹果种类(0金 1银 2铜 3蓝 4彩)", type: "number", default: "0" },
      { key: "auto_formation", label: "自动编队(0否 1是)", type: "number", default: "0" },
      { key: "formation_mode", label: "编队方式", type: "select", default: "smart", choices: ["", "specified", "smart", "auto", "builtin"], help: "空=沿用旧编队编号/当前编队；specified=直接指定编队；smart=智能编队（攻略优先，按开关回退）；auto=自动编队；builtin=游戏内置自动编队" },
      { key: "formation_id", label: "指定/回退编队", type: "text", default: "1", help: "编队槽位号 1-9；指定编队直接使用，智能编队时作为回退指定编队" },
      { key: "formation_fallback_auto", label: "回退自动编队", type: "bool", default: "false", help: "智能编队/回退指定编队失败后，是否尝试程序自动编队" },
      { key: "formation_fallback_builtin", label: "回退游戏内置自动编队", type: "bool", default: "false", help: "前序编队失败后，是否切换到第 10 栏使用游戏内置自动编队" },
    ],
  },
  {
    id: "interlude",
    name: "自动幕间副本",
    description: "从迦门「幕间物语」列表逐行识别并挑战从者幕间（含专属地图/纯剧情；复用 farm 战斗与助战）。对应 MaaFgo 自动幕间副本。",
    group: "战斗相关",
    implemented: true,
    phase: "Phase 4",
    options: [
      { key: "max_challenges", label: "最多挑战次数(含纯剧情，0=不限)", type: "number", default: "10" },
      { key: "skip_story", label: "跳过纯剧情并计次", type: "bool", default: "true" },
      { key: "auto_handle_restrictions", label: "先发不足时自动编队", type: "bool", default: "true" },
      { key: "strategy", label: "回合策略", type: "select", default: "auto", choices: ["auto", "smart", "classic", "cards"] },
      { key: "battle_profile", label: "战斗风格", type: "select", default: "fast", choices: ["fast", "safe"], help: "fast=极限省时(速刷默认)；safe=稳健高难(防翻车)" },
      { key: "preset", label: "打法预设", type: "select", default: "", choices: ["", "safe", "burst", "np-loop", "charge"] },
      { key: "config", label: "策略包目录(空=热加载 games/fgo/strategies/dist)", type: "text", default: "" },
      { key: "plan", label: "操作序列plan文件(JSON；空=自动)", type: "text", default: "" },
      { key: "support", label: "助战筛选配置JSON(空=模板方式)", type: "text", default: "" },
      { key: "support_template", label: "助战定向模板名", type: "text", default: "" },
      { key: "skills", label: "技能/宝具配置JSON(classic用)", type: "textarea", default: "" },
      { key: "apples", label: "苹果数量", type: "number", default: "0" },
      { key: "apple_kind", label: "苹果种类(0金 1银 2铜 3蓝 4彩)", type: "number", default: "0" },
      { key: "max_turn", label: "单场回合上限", type: "number", default: "40" },
      { key: "settle_ms", label: "结算/进本等待(ms)", type: "number", default: "60000" },
      { key: "timeout_ms", label: "单步超时(ms)", type: "number", default: "90000" },
      { key: "formation_mode", label: "编队方式", type: "select", default: "smart", choices: ["", "specified", "smart", "auto", "builtin"], help: "空=沿用旧设置；specified=直接指定编队；smart=智能编队（攻略优先，按开关回退）；auto=自动编队；builtin=游戏内置自动编队" },
      { key: "formation_id", label: "指定/回退编队", type: "text", default: "1", help: "编队槽位号 1-9；指定编队直接使用，智能编队时作为回退指定编队" },
      { key: "formation_fallback_auto", label: "回退自动编队", type: "bool", default: "false", help: "智能编队/回退指定编队失败后，是否尝试程序自动编队" },
      { key: "formation_fallback_builtin", label: "回退游戏内置自动编队", type: "bool", default: "false", help: "前序编队失败后，是否切换到第 10 栏使用游戏内置自动编队" },
    ],
  },
  {
    id: "screenshot",
    name: "截图",
    description: "立即截取当前界面并保存为 PNG（默认写入 debug/screencap/）。",
    group: "其他",
    implemented: true,
    phase: "Phase 4",
    options: [],
  },
];

const TASK_GROUP_OVERRIDES: Record<string, (typeof GROUP_ORDER)[number]> = {
  // 常用置顶任务仍保留所属分组（搜索时归组展示）
  "flow:daily_routine": "日常任务",
  "flow:farm": "战斗周回",
  preview: "盘点工具",
  // 战斗周回
  "flow:story_push": "战斗周回",
  "flow:free_clear": "战斗周回",
  "flow:ordeal_call": "战斗周回",
  "flow:grand_duel": "战斗周回",
  "flow:event_quest": "战斗周回",
  "flow:rankup_quest": "战斗周回",
  interlude: "战斗周回",
  "flow:bond_cycle": "战斗周回",
  farm: "战斗周回",
  // 日常任务
  "flow:mission_claim": "日常任务",
  "flow:weekly_missions": "日常任务",
  "flow:mail": "日常任务",
  "flow:daily_summon": "日常任务",
  "flow:bronze_tree": "日常任务",
  "flow:lottery": "日常任务",
  "flow:prism_shop": "日常任务",
  // 强化整备
  "flow:servant_enhance": "强化整备",
  "flow:servant_skill": "强化整备",
  "flow:craft_essence": "强化整备",
  "flow:formation_import": "强化整备",
  "flow:bond_fill": "强化整备",
  // 盘点工具
  "flow:bag_scan": "盘点工具",
  "flow:equip_scan": "盘点工具",
  "flow:bag_tidy": "盘点工具",
  "flow:login": "盘点工具",
  "flow:map_nav": "盘点工具",
  screenshot: "盘点工具",
  "close-game": "盘点工具",
  "flow:spike_demo": "盘点工具",
};

const LEGACY_GROUP_MAP: Record<string, (typeof GROUP_ORDER)[number]> = {
  战斗相关: "战斗周回",
  日常行为: "日常任务",
  基础流程: "盘点工具",
  其他: "盘点工具",
};

const TASK_DISPLAY_ORDER: readonly string[] = [
  // 常用
  "flow:daily_routine",
  "flow:farm",
  "preview",
  // 战斗周回
  "flow:story_push",
  "flow:free_clear",
  "flow:ordeal_call",
  "flow:grand_duel",
  "flow:event_quest",
  "flow:rankup_quest",
  "interlude",
  "flow:bond_cycle",
  "farm",
  // 日常任务
  "flow:mission_claim",
  "flow:weekly_missions",
  "flow:mail",
  "flow:daily_summon",
  "flow:bronze_tree",
  "flow:lottery",
  "flow:prism_shop",
  // 强化整备
  "flow:servant_enhance",
  "flow:servant_skill",
  "flow:craft_essence",
  "flow:formation_import",
  "flow:bond_fill",
  // 盘点工具
  "flow:bag_scan",
  "flow:equip_scan",
  "flow:bag_tidy",
  "flow:login",
  "flow:map_nav",
  "screenshot",
  "close-game",
  "flow:spike_demo",
];

const TASK_ORDER_INDEX = new Map<string, number>(
  TASK_DISPLAY_ORDER.map((id, i) => [id, i]),
);

export function formatTaskGroup(id: string, rawGroup: string | undefined): string {
  const override = TASK_GROUP_OVERRIDES[id];
  if (override) return override;
  if (rawGroup) {
    if ((GROUP_ORDER as readonly string[]).includes(rawGroup)) return rawGroup;
    const mapped = LEGACY_GROUP_MAP[rawGroup];
    if (mapped) return mapped;
  }
  return "盘点工具";
}

export function sortTasksForNav<T extends { id: string }>(list: T[]): T[] {
  return [...list].sort((a, b) => {
    const ia = TASK_ORDER_INDEX.get(a.id) ?? 9999;
    const ib = TASK_ORDER_INDEX.get(b.id) ?? 9999;
    return ia !== ib ? ia - ib : a.id.localeCompare(b.id);
  });
}

const TASK_DISPLAY_NAMES: Record<string, string> = {
  farm: "自动刷本（原生）",
  "flow:daily_routine": "一键日常",
  "flow:farm": "自动刷本",
  "flow:story_push": "主线 / 自由关",
  "flow:free_clear": "0 AP 自由本",
  "flow:ordeal_call": "白纸化地球",
  "flow:grand_duel": "冠位戴冠战",
  "flow:event_quest": "活动关卡",
  "flow:rankup_quest": "强化任务",
  interlude: "幕间物语",
  "flow:bond_cycle": "羁绊轮换",
  "flow:mission_claim": "御主任务领取",
  "flow:weekly_missions": "每周任务清理",
  "flow:mail": "整理礼物盒",
  "flow:daily_summon": "每日召唤",
  "flow:bronze_tree": "种树存体力",
  "flow:lottery": "活动奖池",
  "flow:prism_shop": "绿方块商店",
  "flow:servant_enhance": "强化从者",
  "flow:servant_skill": "技能升级",
  "flow:craft_essence": "礼装搓丸子",
  "flow:formation_import": "读取编队",
  "flow:bond_fill": "补齐礼装",
  "flow:bag_scan": "全面盘点",
  "flow:equip_scan": "礼装盘点",
  "flow:bag_tidy": "仓库整理",
  "flow:spike_demo": "流程示例",
};

const TASK_USER_COPY: Record<string, { description: string; hint?: string }> = {
  preview: {
    description: "连接设备后持续刷新游戏画面，方便查看当前界面位置与运行日志。",
  },
  "close-game": {
    description: "强制关闭当前设备上的游戏进程。",
    hint: "仅支持 ADB 通道设备；使用 MuMu 高速通道时请先在顶部切换至 ADB 设备。",
  },
  farm: {
    description: "按设定次数连续自动刷本：支持选关、助战筛选、自动编队、智能释放技能与宝具，以及按上限吃苹果补充体力。",
  },
  interlude: {
    description: "从「幕间物语」列表依次识别并挑战从者幕间（支持战斗关卡与纯剧情），可设置最大挑战次数与战斗策略。",
  },
  screenshot: {
    description: "立即截取一张当前游戏画面并保存为图片文件，方便留档查看。",
  },
  "flow:bag_scan": {
    description: "只读盘点当前账号的从者、礼装、种火与芙芙库存（覆盖持有栏与灵基保管室），方便查看与后续规划。",
    hint: "全程只读不消耗任何道具，不会取出或贩卖物品；开始前请停在可进入「灵基一览」的界面。",
  },
  "flow:bag_tidy": {
    description: "根据盘点结果与白名单规则生成仓库整理建议（默认锁死高星从者、礼装、玛修、五星种火与全部芙芙）。",
    hint: "当前仅生成整理预览方案，不会实际执行强化或变还操作。",
  },
  "flow:bond_cycle": {
    description: "在从者满羁绊时，按你的设置自动使用梦火提升上限，或从候选名单中轮换下一位从者继续刷本。",
    hint: "请先指定允许处理的从者名单；遇资格不明或库存不足时会自动停止。",
  },
  "flow:bond_fill": {
    description: "在编队界面自动为当前编队的空余位置补齐从者或礼装，检查 COST 正常后再保存。",
    hint: "默认只填空余卡位，不会替换已选人选；开启「替换已有」前请先确认编队。",
  },
  "flow:bronze_tree": {
    description: "从主界面打开体力回复页，将当前剩余的自然体力全部兑换为青铜果实存起来。",
    hint: "没有可兑换数量时会自动跳过；确认时仅兑换青铜果实，不会消耗苹果或圣晶石。",
  },
  "flow:craft_essence": {
    description: "自动规划并合成概念礼装经验包（搓丸子），支持选择速度优先或省 QP 策略。",
    hint: "默认开启安全预览，仅生成强化方案，确认无误后再实际执行。",
  },
  "flow:daily_routine": {
    description: "按下方开关依次完成登录、免费召唤、冠位戴冠战、每周任务、体力补足、领取任务奖励与种树存体力。",
    hint: "每个子项都可单独开关；默认不使用苹果和有偿圣晶石，也可先开启安全预览。",
  },
  "flow:daily_summon": {
    description: "自动遍历召唤卡池并抽完免费友情十连与免费单抽；如需抽取付费池或呼符，可单独开启对应选项。",
    hint: "默认仅使用免费召唤，不会触碰有偿圣晶石；付费或呼符选项开启后需二次确认。",
  },
  "flow:event_quest": {
    description: "自动进入当期活动关卡、完成战斗与结算，并领取活动任务与点数奖励；可选按白名单兑换活动商店。",
    hint: "活动商店兑换默认关闭，开启后也默认先走安全预览，避免误换活动货币。",
  },
  "flow:farm": {
    description: "增强版连续自动刷本：支持自由选关、自动编队、助战筛选、吃苹果、满羁绊暂停与掉落统计等扩展设置。",
    hint: "从自由关卡列表起步时默认选择当前页面最上方可见关卡；遇异常会自动停止。",
  },
  "flow:formation_import": {
    description: "依次读取游戏内第 1 至第 10 栏编队（含从者、礼装与助战位）并同步到本地编队页。",
    hint: "全程只读导入，不会修改游戏内编队，也不消耗体力。",
  },
  "flow:free_clear": {
    description: "按章节顺序连续清理未通关的 0 AP 自由关卡，自动记录首通进度。",
    hint: "仅挑战 0 AP 关卡；开打前会核对体力消耗，连续遇到需耗体关卡时会自动暂停。",
  },
  "flow:grand_duel": {
    description: "挑战冠位戴冠战：可选择职阶、难度与指定编队，并设置风暴罐使用策略、保留数量与战败停机规则。",
    hint: "默认战败 1 次自动停机；可先开启仅探测模式确认目标关卡。",
  },
  "flow:login": {
    description: "启动游戏并自动跳过开场与公告弹窗，直到进入迦勒底主界面。",
    hint: "自动拉起游戏仅支持 ADB 设备；使用 MuMu 高速通道时请先手动打开游戏。",
  },
  "flow:lottery": {
    description: "自动抽取活动无限池奖励，支持手动进池单箱连抽或自动多箱重置循环。",
    hint: "仅负责抽奖（不含礼装搓丸子）；请先停在活动奖池或报酬界面，礼物盒满会自动停机。",
  },
  "flow:mail": {
    description: "进入礼物盒自动筛选并领取从者经验值与 3~5 星种火，可选择按堆叠上限分批领取或一键全领。",
    hint: "默认只领取经验值与种火；遇到持有上限已满或网络弹窗会自动停机。",
  },
  "flow:map_nav": {
    description: "根据所选章节、地点或关卡自动跳转到对应助战确认页面，方便快速定位目标副本。",
    hint: "仅负责页面跳转，不消耗体力、不进入战斗；未指定关卡名时默认选中当前最上方关卡。",
  },
  "flow:mission_claim": {
    description: "进入御主任务栏，自动领取每日、每周、限定及额外页签中已达成的所有奖励。",
    hint: "可开启「仅查看进度」只读取每日与每周任务完成情况而不领取。",
  },
  "flow:ordeal_call": {
    description: "自动前往白纸化地球日常关卡完成挑战与结算，支持配置风暴罐使用方式与保留数量。",
    hint: "建议先使用安全预览确认预算；遇到异常或不足时会自动停止。",
  },
  "flow:prism_shop": {
    description: "在达·芬奇工房魔力棱镜商店按白名单自动兑换物品（默认风暴罐），并按月记录已购数量防止超额。",
    hint: "默认开启安全预览，不会实际购买；余额、库存或价格不明时会自动跳过。",
  },
  "flow:rankup_quest": {
    description: "从强化任务列表自动选择并循环挑战强化关卡，支持自动编队与战后结算。",
    hint: "可从主界面自动进入或直接从强化任务列表启动；遇到无法处理的限制时会自动停机。",
  },
  "flow:servant_enhance": {
    description: "自动选择目标从者并使用种火进行强化与灵基再临；默认按「礼物盒 → 保管室 → 友情池 → 刷本」顺序补给。",
    hint: "默认由游戏推荐选择自动配比种火；各补给来源均可单独开关与设置上限。",
  },
  "flow:servant_skill": {
    description: "自动读取目标从者的普通技能与追加技能等级，并按目标等级逐项强化或解放。",
    hint: "升级会消耗素材与 QP；建议先开启「仅检查等级」确认当前状态。",
  },
  "flow:spike_demo": {
    description: "用于验证流程执行、日志输出与画面抓取是否正常的演示任务。",
    hint: "仅做演示自检，不会执行实际游戏操作。",
  },
  "flow:story_push": {
    description: "自动推进 0 AP 主线剧情与自由关卡，自动跳过剧情、完成战斗并推进结算。",
    hint: "请先停在对应的主线或自由关列表页起步；默认不使用苹果和续关。",
  },
  "flow:weekly_missions": {
    description: "读取每日与每周御主任务进度，自动规划最省体力的关卡并前往刷本完成任务。",
    hint: "遇到未开放关卡会自动跳过并重新规划；默认不吃苹果。",
  },
};

export function formatTaskDisplayName(id: string, rawName: string): string {
  const override = TASK_DISPLAY_NAMES[id];
  if (override) return override;
  return rawName
    .replace(/[（(]\s*TS[^）)]*[）)]/gi, "")
    .replace(/\s+/g, " ")
    .trim();
}

export function formatTaskDescription(id: string, raw: string | undefined): string {
  const copy = TASK_USER_COPY[id];
  if (copy) return copy.description;
  if (!raw) return "";
  return raw
    .replace(/^TS\s*骨架[:：]\s*/i, "")
    .replace(/^TS\s*驱动的\s*/i, "")
    .replace(/^TS\s*编排连刷外层[:：]?\s*/i, "连刷外层流程")
    .replace(/^TS\s*编排\s*/i, "")
    .replace(/[（(]\s*替代\s*native[^）)]*[）)]/gi, "")
    .replace(/\bTS\s+完成/gi, "自动完成")
    .replace(/\bZig\s+接管/gi, "自动接管")
    .replace(/\bfail-closed\b/gi, "自动安全停机")
    .replace(/\s*（骨架）/g, "")
    .replace(/\s+/g, " ")
    .trim();
}

export function formatTaskHint(id: string, raw: string | undefined): string {
  const copy = TASK_USER_COPY[id];
  if (copy) return copy.hint ?? "";
  if (!raw) return "";
  return raw
    .replace(/TS\s*外层与\s*native\s*farm\s*并存待开服实机验收[；;]?\s*/gi, "")
    .replace(/骨架阶段默认\s*dry_run=true[，,]?\s*/gi, "默认开启安全预览模式，")
    .replace(/骨架阶段/g, "当前")
    .replace(/为骨架[，,]?/g, "需先校准，")
    .replace(/\bfail-closed\b/gi, "自动安全停机")
    .replace(/\bdry_run=true\b/gi, "安全预览模式")
    .trim();
}

const OPTION_LABEL_OVERRIDES: Record<string, string> = {
  config: "自定义策略目录（可选）",
  plan: "自定义打法文件（可选）",
  grand_plan: "冠位自定义打法（可选）",
  support: "助战筛选规则（可选）",
  support_template: "指定助战从者/礼装",
  skills: "自定义技能与宝具顺序（可选）",
  bond_servants: "允许使用梦火的从者（逗号分隔）",
  bond_rotate_candidates: "轮换候选从者（按顺序）",
  inventory_file: "本地库存文件",
  grand_pod_threshold: "防溢出清罐数量",
  teapot: "茶壶使用方式",
  bond_stop: "满羁绊时暂停",
  bond_stop_slots: "满羁绊检查站位",
  record_stats: "记录掉落统计",
  max_consecutive_nonzero_ap: "连续遇耗体关卡暂停次数",
  min_pods: "风暴罐触发数量",
  chapter: "章节编号（如 1-0）",
  war_id: "章节编号（可选）",
  quest_id: "关卡编号（可选）",
  spot_id: "地点编号（可选）",
  spot_name: "地点名称（可选）",
  items: "兑换物品与数量",
  shop_items: "活动商店兑换列表",
  claim_event_shop: "兑换活动商店",
  paid_story: "允许消耗 1 个有偿圣晶石",
  servant_id: "目标从者（留空为当前已选）",
  material_mode: "素材选择方式",
  refill_fp_summon: "种火不足时去友情召唤",
  refill_farm: "种火不足时去刷种火本",
  budget_max_cards: "累计素材上限（0 为不限）",
  budget_max_qp: "累计 QP 上限（0 为不限）",
};

export function formatOptionLabel(key: string, rawLabel: string): string {
  const override = OPTION_LABEL_OVERRIDES[key];
  if (override) return override;
  if (key === "dry_run" && rawLabel.includes("变还")) {
    return "仅生成整理方案（安全默认）";
  }
  return rawLabel
    .replace(/[（(]\s*(?:骨架|待模板|待采集|需\s*confirm_[^）)]*|slots[^）)]*|classic[^）)]*|空=热加载[^）)]*|ember_loop[^）)]*|key:数量|auto推荐[^）)]*|0=省略|无\s*spot_id[^）)]*|优先)\s*[）)]/gi, "")
    .replace(/plan\s*模式/gi, "自定义模式")
    .replace(/\s*JSON\s*/gi, "")
    .replace(/\s*Atlas\s*/gi, "")
    .replace(/\(空=当前\)/g, "（留空为当前）")
    .replace(/\(空=自动\)/g, "（留空自动）")
    .replace(/\(空=默认\)/g, "（可选）")
    .replace(/\(0=当前\)/g, "（0 为当前）")
    .replace(/\(0=不限\)/g, "（0 为不限）")
    .replace(/\(0金 1银 2铜 3蓝 4彩\)/g, "")
    .replace(/\(0否 1是\)/g, "")
    .replace(/\s+/g, " ")
    .trim();
}

export function formatOptionHelp(rawHelp: string | undefined): string | undefined {
  if (!rawHelp) return undefined;
  const cleaned = rawHelp
    .replace(/^(?:选择项|填写|开关项)「[^」]*」[；;]?\s*/g, "")
    .replace(/games\/fgo\/strategies\/dist/g, "默认策略")
    .replace(/cleanup_plan\.json/g, "整理方案")
    .replace(/servant_inventory\.json/g, "本地库存")
    .replace(/ember_loop\/?\s*模板待实机采集[，,]?\s*/g, "")
    .replace(/缺模板\s*fail-closed/g, "异常时自动停止")
    .replace(/fail-closed/gi, "自动安全停机")
    .replace(/骨架阶段默认开启[。.]?/g, "默认开启。")
    .replace(/当前仅开放\s*dry_run=true[。.]?/g, "当前仅支持预览方案。")
    .replace(/必须同时开启\s*confirm_paid_fp\s*/g, "需同时开启友情点消耗确认 ")
    .replace(/dry_run=true/gi, "安全预览模式")
    .replace(/dry_run/gi, "安全预览")
    .replace(/classic\s*策略使用的/gi, "固定技能顺序使用的")
    .replace(/\bplan\s*JSON\s*文件路径/gi, "自定义打法文件路径")
    .replace(/\bplan\s*文件/gi, "自定义打法文件")
    .replace(/\bplan\s*模式/gi, "自定义模式")
    .replace(/\bJSON\s*/gi, "")
    .replace(/\bAtlas\s*章节\/战场\s*warId/gi, "章节编号")
    .replace(/\bAtlas\s*战场\s*warId/gi, "章节编号")
    .replace(/\bAtlas\s*关卡\s*questId/gi, "关卡编号")
    .replace(/\bAtlas\s*地点\s*spotId/gi, "地点编号")
    .replace(/\bAtlas\s*定位匹配/gi, "定位匹配")
    .replace(/\bAtlas\s*的\s*war_id\/quest_id/gi, "章节/关卡编号")
    .replace(/\bmin_pods\s*策略的?触发阈值/gi, "风暴罐触发数量")
    .replace(/safe\/burst\/np-loop\/charge/g, "稳健 / 爆发 / 连发周转 / 充能优先")
    .replace(/free=免费资源（免费友情10连\+免费单抽）；paid_story=每日1石（须 paid_story=true）；fp_paid=付费友情点（须 confirm_paid_fp=true）；talisman=呼符（须 confirm_tickets=true）。/g, "免费资源：只抽免费友情十连与免费单抽；每日 1 石、付费友情点与呼符需额外确认。")
    .replace(/generic=通用活动；hell_trial=地狱的试炼（预留骨架位）；raid=活动 RAID（预留骨架位）。/g, "通用活动；地狱的试炼与活动 RAID 为预留选项。")
    .replace(/（key:数量，逗号分隔）；仅 claim_event_shop=true 时生效，商品 key 按当期活动登记。/g, "（格式「名称:数量」，逗号分隔）；仅开启兑换活动商店时生效。")
    .replace(/默认关闭，需按当期活动校准商品与模板后开启。/g, "默认关闭，确认当期可兑换物品后再开启。")
    .replace(/按 plan 精确选择/g, "按自定义方案选择")
    .replace(/格式\s*key:数量\s*/gi, "格式「名称:数量」")
    .replace(/支持\s*storm_pod\/ticket\/footprint\/dreamfire\/lore\s*或中文名（([^）]+)）/g, "支持 $1")
    .replace(/\bfast=/gi, "极限省时：")
    .replace(/\bsafe=/gi, "稳健高难：")
    .replace(/\bauto=/gi, "全自动：")
    .replace(/\bsmart=/gi, "智能评分：")
    .replace(/\bclassic=/gi, "固定技能顺序：")
    .replace(/\bcards=/gi, "仅智能选卡：")
    .replace(/\bstack=/gi, "按堆叠上限：")
    .replace(/\ball=/gi, "全部领取：")
    .replace(/\bany=/gi, "任意罐数：")
    .replace(/\bzero_only=/gi, "仅免罐时：")
    .replace(/\bmin_pods=/gi, "达到数量后：")
    .replace(/\bskip=/gi, "跳过：")
    .replace(/\bclear_on_threshold=/gi, "达到数量清罐：")
    .replace(/\balways=/gi, "始终执行：")
    .replace(/\bbalanced=/gi, "均衡：")
    .replace(/\bspeed=/gi, "高速：")
    .replace(/\bmanual=/gi, "手动选择：")
    .replace(/\bplan=/gi, "自定义：")
    .replace(/\bqp_efficient=/gi, "省 QP 合成：")
    .replace(/默认\s*(?:skip|off|fast|auto|stack|balanced|any)[。.]?/g, "")
    .replace(/\b0=省略[，,]?\s*/g, "0 为省略，")
    .replace(/\b0=不限/g, "0 为不限")
    .replace(/模板方式/g, "默认筛选")
    .replace(/定向模板名/g, "指定助战")
    .replace(/特定从者\/礼装模板/g, "特定从者或礼装")
    .replace(/白名单[，,]?/g, "允许列表")
    .replace(/\s+/g, " ")
    .trim();
  return cleaned || undefined;
}

export function formatChoiceTitle(rawTitle: string): string {
  return rawTitle
    .replace(/^(?:fast|safe|auto|smart|classic|cards|stack|all|any|zero_only|min_pods|skip|clear_on_threshold|always|balanced|speed|np-loop|burst|charge|manual|plan|qp_efficient|free|paid_story|fp_paid|talisman)\s*[·:]\s*/i, "")
    .replace(/按 plan 精确选择/g, "按自定义方案选择")
    .trim();
}

function normalizeTaskOptions(options: TaskDef["options"]): TaskDef["options"] {
  if (!options) return options;
  return options.map((o) => ({
    ...o,
    label: formatOptionLabel(o.key, o.label),
    help: formatOptionHelp(o.help),
    choice_titles: o.choice_titles?.map(formatChoiceTitle),
  }));
}

const PINNED_FLOW_IDS = new Set(["flow:daily_routine", "flow:farm"]);

export const MOCK_TASKS: MockTaskMeta[] = sortTasksForNav([
  ...NATIVE_MOCK_TASKS.map((t) => ({
    ...t,
    name: formatTaskDisplayName(t.id, t.name),
    group: formatTaskGroup(t.id, t.group),
    description: formatTaskDescription(t.id, t.description),
    hint: formatTaskHint(t.id, t.hint) || undefined,
    options: normalizeTaskOptions(t.options),
  })),
  ...GENERATED_FLOW_TASKS.map((t) => ({
    ...t,
    name: formatTaskDisplayName(t.id, t.name),
    group: formatTaskGroup(t.id, t.group),
    description: formatTaskDescription(t.id, t.description),
    hint: formatTaskHint(t.id, t.hint) || undefined,
    options: normalizeTaskOptions(t.options),
    pinned: PINNED_FLOW_IDS.has(t.id) ? true : undefined,
  })),
]);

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
