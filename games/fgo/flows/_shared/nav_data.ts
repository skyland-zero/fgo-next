import type { FlowContext } from "../../types/fgo";

// FGO 国服导航离线表 TS 查询封装（底层数据：games/fgo/tables/nav/world_nav.fnav，FNAV v2）。
// 仅依赖只读 native 查询 `fgo.nav-query`；运行期在流程内做轻量缓存避免重复 IPC。
// 数据来源：Atlas Academy CN `export/CN/nice_war.json`（由 games/fgo/tools/gen_world_nav.mjs 生成）。

export const WF_UNRELEASED_CN = 1 << 0;
export const WF_HAS_2D_MAP = 1 << 1;
export const WF_BLANK_EARTH = 1 << 2;
export const WF_HAS_FREE_QUEST = 1 << 3;
export const WF_IS_EVENT = 1 << 4;
export const WF_MAIN_SCENARIO = 1 << 5;

export const SF_BLANK_EARTH = 1 << 0;
export const SF_GEO_DEG1000 = 1 << 1;
export const SF_DUP_NAME_ON_MAP = 1 << 2;

export const QF_RAID = 1 << 0;
export const QF_NO_CONTINUE = 1 << 1;
export const QF_HIGH_DIFF = 1 << 2;
export const QF_GRAND = 1 << 3;

export type QuestType = "main" | "free" | "event" | "friendship" | "heroBallad" | "warBoard" | "other";

export interface NavStats {
  readonly loaded: boolean;
  readonly path?: string;
  readonly fileSize?: number;
  readonly wars?: number;
  readonly maps?: number;
  readonly spots?: number;
  readonly quests?: number;
  readonly roads?: number;
  readonly strings?: number;
  readonly error?: string;
}

export interface NavWarSummary {
  readonly id: number;
  readonly parentWarId: number;
  readonly flags: number;
  readonly maps: number;
  readonly spots: number;
  readonly name: string;
  readonly longName: string;
}

export interface NavMap {
  readonly id: number;
  readonly w: number;
  readonly h: number;
  readonly hasImage: boolean;
}

export interface NavQuest {
  readonly id: number;
  readonly spotId: number;
  readonly name: string;
  readonly type: QuestType;
  readonly afterClear: string;
  readonly consume: number;
  readonly chapterId: number;
  readonly chapterSubId: number;
  readonly recommendLv: number;
  readonly flags: number;
  readonly pre: readonly number[];
}

export interface NavSpot {
  readonly id: number;
  readonly mapId: number;
  readonly x: number;
  readonly y: number;
  readonly flags: number;
  readonly dupName: boolean;
  readonly blankEarth: boolean;
  readonly name: string;
  readonly aliases: readonly string[];
  readonly questCount: number;
  readonly quests?: readonly NavQuest[];
}

export interface NavWarDetail {
  readonly id: number;
  readonly parentWarId: number;
  readonly flags: number;
  readonly unreleasedCn: boolean;
  readonly has2dMap: boolean;
  readonly blankEarth: boolean;
  readonly hasFree: boolean;
  readonly name: string;
  readonly longName: string;
}

export interface NavWarResponse {
  readonly found: boolean;
  readonly war?: NavWarDetail;
  readonly maps?: readonly NavMap[];
  readonly spotTotal?: number;
  readonly offset?: number;
  readonly spots?: readonly NavSpot[];
  readonly truncated?: boolean;
  readonly roads?: readonly (readonly [number, number, number])[];
}

export interface NavQuestLookup {
  readonly found: boolean;
  readonly warId?: number;
  readonly warFlags?: number;
  readonly warName?: string;
  readonly spot?: NavSpot;
  readonly quest?: NavQuest;
}

const warCache = new Map<string, NavWarResponse>();
const questCache = new Map<number, NavQuestLookup>();

function callNavQuery(ctx: FlowContext, args: Record<string, unknown>): Record<string, unknown> | null {
  try {
    const raw = ctx.callNative("fgo.nav-query", JSON.stringify(args));
    if (!raw || typeof raw !== "object") return null;
    return raw as Record<string, unknown>;
  } catch (err) {
    ctx.log("warn", `nav_data: fgo.nav-query 失败: ${err instanceof Error ? err.message : String(err)}`);
    return null;
  }
}

export function clearNavCache(): void {
  warCache.clear();
  questCache.clear();
}

export function getNavStats(ctx: FlowContext): NavStats {
  const res = callNavQuery(ctx, { op: "stats" });
  if (!res) return { loaded: false, error: "CallFailed" };
  return {
    loaded: res.loaded === true,
    path: typeof res.path === "string" ? res.path : undefined,
    fileSize: typeof res.fileSize === "number" ? res.fileSize : undefined,
    wars: typeof res.wars === "number" ? res.wars : undefined,
    maps: typeof res.maps === "number" ? res.maps : undefined,
    spots: typeof res.spots === "number" ? res.spots : undefined,
    quests: typeof res.quests === "number" ? res.quests : undefined,
    roads: typeof res.roads === "number" ? res.roads : undefined,
    strings: typeof res.strings === "number" ? res.strings : undefined,
    error: typeof res.error === "string" ? res.error : undefined,
  };
}

export function listNavWars(
  ctx: FlowContext,
  opts?: { onlyFree?: boolean; onlyMain?: boolean; offset?: number; limit?: number },
): { total: number; wars: NavWarSummary[]; truncated: boolean } {
  const res = callNavQuery(ctx, {
    op: "list_wars",
    onlyFree: opts?.onlyFree === true,
    onlyMain: opts?.onlyMain === true,
    offset: opts?.offset ?? 0,
    limit: opts?.limit ?? 120,
  });
  if (!res || res.found !== true || !Array.isArray(res.wars)) {
    return { total: 0, wars: [], truncated: false };
  }
  return {
    total: typeof res.total === "number" ? res.total : res.wars.length,
    wars: res.wars as NavWarSummary[],
    truncated: res.truncated === true,
  };
}

/** 查询单个 war（自动支持 mapId 过滤和按 offset/limit 规避 64KB 响应上限）。 */
export function getNavWar(
  ctx: FlowContext,
  warId: number,
  opts?: { mapId?: number; includeQuests?: boolean; includeRoads?: boolean; offset?: number; limit?: number },
): NavWarResponse | null {
  const key = `${warId}:${opts?.mapId ?? ""}:${opts?.includeQuests ? 1 : 0}:${opts?.includeRoads ? 1 : 0}:${opts?.offset ?? 0}:${opts?.limit ?? 160}`;
  const cached = warCache.get(key);
  if (cached) return cached;
  const res = callNavQuery(ctx, {
    op: "war",
    warId,
    mapId: opts?.mapId,
    includeQuests: opts?.includeQuests === true,
    includeRoads: opts?.includeRoads === true,
    offset: opts?.offset ?? 0,
    limit: opts?.limit ?? 160,
  });
  if (!res) return null;
  const typed = res as unknown as NavWarResponse;
  if (typed.found) warCache.set(key, typed);
  return typed;
}

/** 拉取某个 war（可限 mapId）的全部 spots（自动翻页，供自适应 PanPlanner / 重名锚点消歧使用）。 */
export function getAllWarSpots(
  ctx: FlowContext,
  warId: number,
  mapId?: number,
): { war: NavWarDetail; maps: readonly NavMap[]; spots: NavSpot[] } | null {
  const spots: NavSpot[] = [];
  let war: NavWarDetail | undefined;
  let maps: readonly NavMap[] = [];
  let offset = 0;
  for (let page = 0; page < 16; page++) {
    const res = getNavWar(ctx, warId, { mapId, includeQuests: false, offset, limit: 160 });
    if (!res || !res.found || !res.war) return null;
    war = res.war;
    maps = res.maps ?? [];
    const batch = res.spots ?? [];
    if (batch.length === 0) break;
    for (const s of batch) spots.push(s);
    if (!res.truncated) break;
    offset += batch.length;
  }
  return war ? { war, maps, spots } : null;
}

export function getNavSpot(ctx: FlowContext, warId: number, spotId: number): NavSpot | null {
  const res = callNavQuery(ctx, { op: "spot", warId, spotId });
  if (!res || res.found !== true || !res.spot) return null;
  return res.spot as NavSpot;
}

export function findNavSpotsByName(
  ctx: FlowContext,
  warId: number,
  name: string,
  mapId?: number,
  includeQuests = true,
): NavSpot[] {
  const res = callNavQuery(ctx, { op: "find_spots", warId, name: name.trim(), mapId, includeQuests });
  if (!res || res.found !== true || !Array.isArray(res.spots)) return [];
  return res.spots as NavSpot[];
}

export function getNavQuest(ctx: FlowContext, questId: number): NavQuestLookup | null {
  const cached = questCache.get(questId);
  if (cached) return cached;
  const res = callNavQuery(ctx, { op: "quest", questId });
  if (!res) return null;
  const typed = res as unknown as NavQuestLookup;
  if (typed.found) questCache.set(questId, typed);
  return typed;
}

/** 获取地点用于界面匹配的所有名称（主名 + spotAdds 改名别名）。 */
export function getSpotDisplayNames(spot: NavSpot): string[] {
  const out: string[] = [];
  if (spot.name) out.push(spot.name);
  for (const al of spot.aliases) {
    if (al && !out.includes(al)) out.push(al);
  }
  return out;
}

/** 归一地点文本（全角字母数字与连字符统一为 ASCII，去空白）。 */
export function normalizeSpotLabel(raw: string): string {
  return raw
    .replace(/\s+/g, "")
    .replace(/[！-～]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 0xfee0))
    .replace(/[－—–‐‑]/g, "-")
    .toUpperCase();
}
