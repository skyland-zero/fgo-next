// FGO 选关导航特例覆写表与 Atlas <-> 既有 atlas 底图绑定（全部以 Atlas warId / spotId 为主键）。
//
// 覆写覆盖 6 类情况：
//   1. ATLAS_MAP_BINDINGS: 22 张已验证的 map/atlas/<key>.png 及其线性拟合仿射参数（Atlas -> FGO-py 像素坐标）。
//      全部于 2026-12-19 与 Atlas CN nice_war.json + games/fgo/tables/places.tsv 实测拟合（max err 1.2~23 px）。
//   2. MICTLAN_SPOT_LAYERS: LB7（war 311）透视纵深 9 层电梯映射（来源 fgo-davinci-workshop MIT `lb7_preferred_layer`）。
//   3. ORDEAL_SPOT_OVERRIDES: 白纸化地球（war 401）3D 球面经纬度特例覆写表（逐点实机校准后登记，未登记 fail-closed）。
//   4. SPECIAL_WAR_MODES: 迷宫/特殊机关常驻物语（list_only）与纯列表 UI（list，如冠位戴冠战/圣诞2018/迦勒底之门）。
//   5. WAR_ENTRY_OVERRIDES: 国服终端菜单归属路径例外（如平安京 307 / Traum 310 在「主线物语」）。
//   6. 未开放章节由 world_nav.fnav 的 wf_unreleased_cn 位自动标识（如终章 407 / 终章_序 406），不硬编码日文名。

export type WarNavMode = "map" | "mictlan" | "ordeal" | "list_only" | "list";

export type WarEntryStep = "terminal" | "record1" | "record1_5" | "interlude" | "ordeal_call";

export interface AtlasMapBinding {
  /** 对应 map/atlas/<atlasKey>.png 与 map/entrance/<atlasKey>.png。 */
  readonly atlasKey: string;
  /** 绑定的 Atlas mapId（同一 war 多张图时须匹配该 mapId）。 */
  readonly mapId: number;
  /** 线性拟合：fgoPyX = sx * atlasX + ox；fgoPyY = sy * atlasY + oy。 */
  readonly sx: number;
  readonly ox: number;
  readonly sy: number;
  readonly oy: number;
}

export interface MictlanSpotOverride {
  /** LB7 右侧电梯层号 1..9（1=最底「第一层」，9=最顶「第九层」）。 */
  readonly layer: 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9;
  /** 可选：该层落稳后的屏幕坐标（未填则要求在画面上识别地名后点击）。 */
  readonly x?: number;
  readonly y?: number;
}

export interface OrdealSpotOverride {
  /** 白纸化地球右侧地标索引 0..2。 */
  readonly landmark: 0 | 1 | 2;
  /** 可选：点击地标切视角后的微调移动（左/上/右/下次数）。 */
  readonly move?: readonly [number, number, number, number];
  /** 可选：落稳后的屏幕点击坐标。 */
  readonly x?: number;
  readonly y?: number;
}

/** 22 个已验证主线章节的 Atlas -> FGO-py 仿射绑定（key = Atlas warId）。 */
export const ATLAS_MAP_BINDINGS: Readonly<Record<number, AtlasMapBinding>> = {
  100: { atlasKey: "1-0", mapId: 100, sx: 1.2504, ox: -77.7, sy: 1.2378, oy: -81.8 },
  101: { atlasKey: "1-1", mapId: 101, sx: 1.2452, ox: -75.1, sy: 1.2375, oy: -84.0 },
  102: { atlasKey: "1-2", mapId: 102, sx: 1.2471, ox: -77.1, sy: 1.2421, oy: -82.9 },
  103: { atlasKey: "1-3", mapId: 103, sx: 1.2515, ox: -83.8, sy: 1.2443, oy: -87.6 },
  104: { atlasKey: "1-4", mapId: 104, sx: 1.2491, ox: -77.9, sy: 1.2477, oy: -105.1 },
  105: { atlasKey: "1-5", mapId: 105, sx: 1.2525, ox: -82.1, sy: 1.2566, oy: -95.8 },
  106: { atlasKey: "1-6", mapId: 106, sx: 1.2491, ox: -79.0, sy: 1.2438, oy: -84.6 },
  107: { atlasKey: "1-7", mapId: 107, sx: 1.2519, ox: -80.3, sy: 1.2569, oy: -92.1 },
  201: { atlasKey: "2-0", mapId: 201, sx: 1.2525, ox: -82.2, sy: 1.2726, oy: -115.4 },
  202: { atlasKey: "2-1", mapId: 20201, sx: 1.2493, ox: -78.8, sy: 1.2518, oy: -90.3 },
  203: { atlasKey: "2-2", mapId: 20301, sx: 1.2495, ox: -78.3, sy: 1.2423, oy: -81.3 },
  204: { atlasKey: "2-3", mapId: 20401, sx: 1.2506, ox: -79.0, sy: 1.2496, oy: -84.9 },
  301: { atlasKey: "3-0", mapId: 301, sx: 1.2498, ox: -79.1, sy: 1.2569, oy: -89.0 },
  302: { atlasKey: "3-1", mapId: 30201, sx: 1.2520, ox: -81.7, sy: 1.2675, oy: -100.1 },
  303: { atlasKey: "3-2", mapId: 30301, sx: 1.2471, ox: -75.9, sy: 1.2601, oy: -90.1 },
  304: { atlasKey: "3-3", mapId: 30401, sx: 1.2525, ox: -82.5, sy: 1.2447, oy: -78.4 },
  305: { atlasKey: "3-4", mapId: 30501, sx: 1.2528, ox: -82.1, sy: 1.2596, oy: -109.2 },
  306: { atlasKey: "3-5", mapId: 30601, sx: 1.2497, ox: -79.0, sy: 1.2435, oy: -85.7 },
  307: { atlasKey: "4-0", mapId: 30702, sx: 1.2512, ox: -81.1, sy: 1.2564, oy: -87.0 },
  308: { atlasKey: "3-6", mapId: 30801, sx: 1.2505, ox: -80.8, sy: 1.2532, oy: -86.5 },
  310: { atlasKey: "4-1", mapId: 31001, sx: 1.2523, ox: -81.6, sy: 1.2556, oy: -90.9 },
  402: { atlasKey: "5-1", mapId: 402, sx: 1.2482, ox: -77.3, sy: 1.2622, oy: -148.0 },
};

/** 反向索引：atlasKey（如 "1-0"）→ Atlas warId（如 100）。 */
export const ATLAS_KEY_TO_WAR_ID: Readonly<Record<string, number>> = {
  ...Object.fromEntries(
    Object.entries(ATLAS_MAP_BINDINGS).map(([wid, b]) => [b.atlasKey, Number(wid)]),
  ),
  "3-7": 311,
  "5": 401,
};

/** 无 atlas/*.png 底图但已有 map/entrance/<key>.png 入口模板的章节（2026-12-19 实机核验）。 */
export const CHAPTER_ENTRANCE_KEYS: Readonly<Record<number, string>> = {
  311: "3-7", // LB7 黄金树海纪行 纳维·米克特兰（pos 0.0045）
  401: "5",   // Ordeal Call 白纸化地球（pos 0.000073）
};

/** 无 atlas 底图但需要按常规像素比例拖图时的默认倍率（FGO Unity 1024 → 1280 基准 = 1.25）。 */
export const DEFAULT_ATLAS_TO_SCREEN_SCALE = 1.25;

/** LB7（war 311）右侧 9 层电梯按钮几何（来源：FGO-py `Mictlan.elevator`）。 */
export const MICTLAN_ELEVATOR = {
  /** 右侧层栏最小 X：筛选地名 OCR 时必须排除该列，防止误点同名层按钮。 */
  rightBarMinX: 1088,
  /** 按钮中心 X 与 layer 1..9 对应 Y（layer 1=底部 560，layer 9=顶部 128）。 */
  tapX: 1215,
  tapY(layer: number): number {
    return 560 - 54 * (layer - 1);
  },
} as const;

/** LB7（war 311）Free 本所在层映射（主键 = Atlas spotId，来源 fgo-davinci-workshop MIT）。 */
export const MICTLAN_SPOT_LAYERS: Readonly<Record<number, MictlanSpotOverride>> = {
  31102: { layer: 1 }, // 奇科莫斯托克
  31104: { layer: 1 }, // 角形岩山
  31105: { layer: 1 }, // 玉米地
  31106: { layer: 2 }, // 特拉特拉乌基
  31108: { layer: 3 }, // 大平原
  31109: { layer: 3, x: 638, y: 360 }, // 奇琴伊察（2026-12-19 实机验证，黄金都市 AP21）
  31111: { layer: 3 }, // 坠机点
  31115: { layer: 3, x: 923, y: 376 }, // 卡恩的废墟（2026-12-19 实机画面核对）
  31112: { layer: 4 }, // 伊斯塔乌基
  31116: { layer: 5 }, // 烤玉米地
  31114: { layer: 5 }, // 墨西哥城
  31169: { layer: 5 }, // 蒂卡尔遗迹
  31117: { layer: 6 }, // 索索亚乌基
  31119: { layer: 7 }, // 梅兹蒂特兰
  31124: { layer: 8 }, // 亚亚乌基
  31125: { layer: 9 }, // 卡拉克穆尔
};

/**
 * 白纸化地球（war 401）地标与落点覆写（主键 = Atlas spotId）。
 * 未经实机确认前不猜测填入，查不到时导航层按 fail-closed 返回 unavailable。
 */
export const ORDEAL_SPOT_OVERRIDES: Readonly<Record<number, OrdealSpotOverride>> = {
  // 待实机校准后按 `1040101: { landmark: 1, x: ..., y: ... }` 逐点登记。
};

/** 特殊章节路由模式覆盖（未列出且非 401/311 的默认走 "map"）。 */
export const SPECIAL_WAR_MODES: Readonly<Record<number, WarNavMode>> = {
  311: "mictlan",
  401: "ordeal",
  // 多层/迷宫常驻主线物语：数据留存供查询，但不强行自动跨层寻路。
  9088: "list_only", // SE.RA.PH
  9136: "list_only", // 德川回天迷宫 大奥
  9145: "list_only", // 虚数海沟
  // 列表型 UI：不走章节地图导航。
  8354: "list", // 圣诞节 2018
  9999: "list", // 迦勒底之门
  8395: "list",
  8396: "list",
  8398: "list",
  8399: "list",
  8401: "list",
  8402: "list",
  8403: "list",
  8404: "list",
  8405: "list",
  8406: "list",
  8407: "list",
};

/** 国服终端菜单归属例外（未列出则根据 parentWarId === 401 推 ordeall_call，否则默认 terminal）。 */
export const WAR_ENTRY_OVERRIDES: Readonly<Record<number, readonly WarEntryStep[]>> = {
  // 第 1 部
  100: ["record1"],
  101: ["record1"],
  102: ["record1"],
  103: ["record1"],
  104: ["record1"],
  105: ["record1"],
  106: ["record1"],
  107: ["record1"],
  108: ["record1"],
  // 第 1.5 部
  201: ["record1_5"],
  202: ["record1_5"],
  203: ["record1_5"],
  204: ["record1_5"],
  // 实机核验：5.5 平安京与 6.5 Traum 位于「主线物语」
  307: ["interlude"],
  310: ["interlude"],
  // 第 2 部正篇直达终端
  301: ["terminal"],
  302: ["terminal"],
  303: ["terminal"],
  304: ["terminal"],
  305: ["terminal"],
  306: ["terminal"],
  308: ["terminal"],
  311: ["terminal"],
  // 2026-12-19 国服实机核验：奏章Ⅰ–Ⅳ 已直挂终端（Ordeal Call 地球右侧另有 4 枚快捷跳转按钮）
  402: ["terminal"],
  403: ["terminal"],
  404: ["terminal"],
  405: ["terminal"],
  // 终章 / 终章_序（暂未开放）
  406: ["ordeal_call"],
  407: ["ordeal_call"],
};

export function resolveWarNavMode(warId: number, parentWarId?: number, has2dMap?: boolean): WarNavMode {
  const override = SPECIAL_WAR_MODES[warId];
  if (override) return override;
  if (warId >= 8395 && warId <= 8407) return "list";
  if (has2dMap === false && parentWarId === 0) return "list";
  return "map";
}

export function resolveWarEntryPath(warId: number, parentWarId = 0): readonly WarEntryStep[] {
  const override = WAR_ENTRY_OVERRIDES[warId];
  if (override) return override;
  if (parentWarId === 401) return ["ordeal_call"];
  return ["terminal"];
}

/** 将 Atlas (x, y) 转换为既有 FGO-py atlas 像素坐标系。 */
export function atlasToPlaceCoord(
  binding: AtlasMapBinding,
  atlasX: number,
  atlasY: number,
): { x: number; y: number } {
  return {
    x: binding.sx * atlasX + binding.ox,
    y: binding.sy * atlasY + binding.oy,
  };
}
