import type { FlowContext, Hit, OcrLine, Rect } from "../../types/fgo";
import { findPlace } from "./data/places_data";
import {
  findNavSpotsByName,
  getAllWarSpots,
  getNavQuest,
  getNavWar,
  getSpotDisplayNames,
  normalizeSpotLabel,
  type NavSpot,
} from "./nav_data";
import { dismissSafePopups } from "./popup";
import { QUEST_LIST_ROI, questRowBounds, selectTopmostVisibleQuest } from "./quest_list_select";
import { getScrollbarThumbPos, isScrollbarAtBottom, jumpScrollbarToRatio, scrollToTop } from "./scrollbar";
import { handleNetworkError, isMainInterface, returnToMain } from "./screen";
import {
  ATLAS_KEY_TO_WAR_ID,
  ATLAS_MAP_BINDINGS,
  atlasToPlaceCoord,
  CHAPTER_ENTRANCE_KEYS,
  DEFAULT_ATLAS_TO_SCREEN_SCALE,
  MICTLAN_ELEVATOR,
  MICTLAN_SPOT_LAYERS,
  ORDEAL_SPOT_OVERRIDES,
  resolveWarNavMode,
} from "./special_nav";

// FGO 纯 TS 选关导航（替代 Zig `map-nav`，便于热重载持续校准）。
// 复刻自 games/fgo/core/{navigate,nav_route}.zig 核心状态机：
//   主界面 → 部入口(map/entrance/<part>) → 章节列表(map/entrance/<ch>) →
//   章节地图(调用只读 fgo.atlas-locate 反查相机 + places_data.ts 平移点击) →
//   地点关卡列表(map/<part> / map/quest_enter + AP 上限校验) → 助战选择
//
// 2026-12-19 MuMu 国服冬木(1-0 / 1-0-0)实机校准分数：
//   - map/entrance/1.png   (主线记录 1)     : pos 0.0046 / neg >=0.5198 (thr 0.05)
//   - map/entrance/1-0.png (特异点F 冬木)   : pos 0.0133 / neg >=0.3234 (thr 0.05)
//   - popup/manage_room_text (地图管理室)   : pos 0.0050 (thr 0.10)
//   - map/1.png            (自由关卡绿角标) : pos 0.0037 (thr 0.05)
//   - map/quest_enter.png  (任务进行度>>∞)  : pos 0.0220 / neg 1.0000 (thr 0.08)
//
// 返回语义：
//   - "arrived"     : 已抵达助战选择界面
//   - "unavailable" : 章节未开放/列表找不到入口/地点无 Free 本（上层应跳过并重规划）
//   - "cancelled"   : 运行被取消
//   - "failed"      : 识别异常/AP 超上限/危险弹窗（fail-closed，上层应中止）

export const NAV_ROI = {
  chapterSearch: { x: 640, y: 90, w: 590, h: 510 } as Rect,
  chapterFallback: { x: 1000, y: 100, w: 280, h: 360 } as Rect,
  manageRoom: { x: 0, y: 0, w: 200, h: 90 } as Rect,
  nodeSearch: { x: 0, y: 80, w: 1000, h: 620 } as Rect,
  enterBtn: { x: 850, y: 120, w: 420, h: 180 } as Rect,
  questFreeCol: { x: 1075, y: 115, w: 36, h: 460 } as Rect,
  supportHeader: { x: 900, y: 0, w: 380, h: 95 } as Rect,
  // 实机 1-0-0 关卡卡标题「宅邸残迹」起点约 x=755，左扩到 720 避免裁字。
  questListAp: { x: 720, y: 100, w: 380, h: 540 } as Rect,
  // 地图正文识别区域（避开顶栏与右侧边缘）
  mapBody: { x: 32, y: 82, w: 1216, h: 600 } as Rect,
  // 实机：滑动本身可加快，松手前 holdMs 停驻消除惯性滑出视野。
  listSwipeFrom: { x: 950, y: 520 },
  listSwipeTo: { x: 950, y: 200 },
  // LB7 右侧 9 层电梯栏 & 章节右上角标题区域（用于确认当前已位于目标地图）。
  mictlanBar: { x: 1088, y: 80, w: 192, h: 520 } as Rect,
  chapterHeader: { x: 640, y: 0, w: 640, h: 85 } as Rect,
} as const;

export const NAV_TH = {
  chapterEntrance: 0.05,
  atlas: 0.50,
  freeIcon: 0.05,
  nodeMark: 0.08,
  questEnter: 0.04, // pos 0.0220 (X-A), neg 0.0583 (主线物语) / 1.0000 (地图)
  manageRoom: 0.10,
  supportHeader: 0.05,
} as const;

// FGO-py Map.poly（1280×720 屏幕可点击区域，避开左下御主栏与右下菜单）。
const MAP_POLY: readonly { x: number; y: number }[] = [
  { x: 230, y: 40 },
  { x: 230, y: 200 },
  { x: 40, y: 200 },
  { x: 40, y: 450 },
  { x: 150, y: 450 },
  { x: 220, y: 520 },
  { x: 630, y: 520 },
  { x: 630, y: 680 },
  { x: 980, y: 680 },
  { x: 980, y: 570 },
  { x: 1240, y: 570 },
  { x: 1240, y: 40 },
];

export type MapNavResult = "arrived" | "unavailable" | "cancelled" | "failed";

export interface NavigateQuestOptions {
  /** 章节键，对应 map/entrance/<ch>.png 与 map/atlas/<ch>.png（如 "1-0" 特异点 F 冬木）。可省略（当传 warId/questId 时自动推导）。 */
  readonly chapter?: string;
  /** 地点路径，对应 places_data.ts（如 "1-0-0" 未确认坐标 X-A）。 */
  readonly place?: string;
  /** Atlas warId（如 100 冬木 / 405 奏章Ⅳ；优先级高于从 chapter 反查）。 */
  readonly warId?: number;
  /** Atlas questId（传入后自动从 world_nav.fnav 反查 war/spot/坐标/关卡名/AP）。 */
  readonly questId?: number;
  /** Atlas spotId（与 warId 配合，避免重名地点歧义）。 */
  readonly spotId?: number;
  /** 可选目标地点名（匹配主名与 spotAdds 别名）。 */
  readonly spotName?: string;
  /** 可选目标关卡中文名（同一地点含多个 Free 本时用 ocrLines 定位行）。 */
  readonly questName?: string;
  /** 可选 AP 安全上限（如冬木 X-A 传 3；若画面实读 AP 超过上限则 fail-closed）。 */
  readonly expectedMaxAp?: number;
  /** 章节列表最大滚动步数（默认 12）。 */
  readonly maxChapterScrolls?: number;
  /** 内部守卫：已从残留关卡列表退出重试时置 true，避免重复复用未知列表。 */
  readonly _skipExistingQuestList?: boolean;
}

interface AtlasLocateResult {
  found: boolean;
  score: number;
  x?: number;
  y?: number;
  coord_w?: number;
  coord_h?: number;
  error?: string;
}

interface Drag {
  fromX: number;
  fromY: number;
  toX: number;
  toY: number;
  boosted: boolean;
}

function inMapPolygon(px: number, py: number): boolean {
  let inside = false;
  for (let i = 0, j = MAP_POLY.length - 1; i < MAP_POLY.length; j = i++) {
    const pi = MAP_POLY[i];
    const pj = MAP_POLY[j];
    if ((pi.y > py) !== (pj.y > py)) {
      const xCross = ((pj.x - pi.x) * (py - pi.y)) / (pj.y - pi.y) + pi.x;
      if (px < xCross) inside = !inside;
    }
  }
  return inside;
}

function computePanDrag(camX: number, camY: number, tgtX: number, tgtY: number): Drag {
  let vx = tgtX - camX;
  let vy = tgtY - camY;
  let scale = 0.5;
  if (vx !== 0) scale = Math.min(scale, 590.0 / Math.abs(vx));
  if (vy !== 0) scale = Math.min(scale, 310.0 / Math.abs(vy));
  vx *= scale;
  vy *= scale;
  return { fromX: 640 + vx, fromY: 360 + vy, toX: 640 - vx, toY: 360 - vy, boosted: false };
}

function boostPanDrag(drag: Drag): Drag {
  const clamp = (v: number, lo: number, hi: number) => Math.max(lo, Math.min(hi, v));
  const halfX = clamp((drag.fromX - drag.toX) * 0.675, -0.3 * 1280, 0.3 * 1280);
  const halfY = clamp((drag.fromY - drag.toY) * 0.675, -0.34 * 720, 0.34 * 720);
  return {
    fromX: 640 + halfX,
    fromY: 360 + halfY,
    toX: 640 - halfX,
    toY: 360 - halfY,
    boosted: true,
  };
}

function isAtSupport(ctx: FlowContext): boolean {
  return ctx.match("support/header_select", NAV_TH.supportHeader, NAV_ROI.supportHeader) !== null;
}

function locateAtlas(ctx: FlowContext, atlasKey: string): AtlasLocateResult | null {
  try {
    const raw = ctx.callNative(
      "fgo.atlas-locate",
      JSON.stringify({ atlas: atlasKey, threshold: NAV_TH.atlas }),
    );
    if (!raw || typeof raw !== "object") return null;
    const obj = raw as Record<string, unknown>;
    return {
      found: obj.found === true,
      score: typeof obj.score === "number" ? obj.score : 1.0,
      x: typeof obj.x === "number" ? obj.x : undefined,
      y: typeof obj.y === "number" ? obj.y : undefined,
      coord_w: typeof obj.coord_w === "number" ? obj.coord_w : undefined,
      coord_h: typeof obj.coord_h === "number" ? obj.coord_h : undefined,
      error: typeof obj.error === "string" ? obj.error : undefined,
    };
  } catch (err) {
    ctx.log("warn", `map_nav: fgo.atlas-locate 调用失败: ${err instanceof Error ? err.message : String(err)}`);
    return null;
  }
}

/** 从 ocrLines 读取目标行或首行显示的 AP 数值；读不清或冲突返回 null。 */
function parseDisplayedAp(lines: { text: string; y: number }[], targetY?: number): number | null {
  const candidates: number[] = [];
  for (const ln of lines) {
    // 实机卡片约 144px 高：标题「宅邸残迹」在 y≈145，「AP 3」在 y≈215（dy≈+70px）。
    if (targetY !== undefined && (ln.y < targetY - 15 || ln.y > targetY + 125)) continue;
    const norm = ln.text.replace(/\s+/g, "").replace(/[０-９]/g, (ch) =>
      String.fromCharCode(ch.charCodeAt(0) - 0xff10 + 48),
    );
    const m = norm.match(/^(?:消耗)?AP:?(\d+)$/i);
    if (m) {
      candidates.push(Number.parseInt(m[1], 10));
    } else if (/^(?:消耗)?AP[OQD]?$/i.test(norm)) {
      // 黄字 AP 0 常被误读为 APO/APQ/APD，严禁猜 0（借鉴 fgo-davinci-workshop）。
      return null;
    }
  }
  if (candidates.length === 1) return candidates[0];
  return null;
}

function findEntranceOnScreen(ctx: FlowContext, templateName: string): Hit | null {
  return (
    ctx.match(templateName, NAV_TH.chapterEntrance, NAV_ROI.chapterSearch) ||
    ctx.match(templateName, NAV_TH.chapterEntrance, NAV_ROI.chapterFallback)
  );
}

function waitChapterAreaSettled(ctx: FlowContext, initialMs = 350): void {
  if (initialMs > 0) ctx.sleep(initialMs);
  const deadline = Date.now() + 1800;
  ctx.refresh();
  let prev = ctx.snapshot(NAV_ROI.chapterSearch);
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.sleep(200);
    ctx.refresh();
    if (ctx.diffRatio(prev, NAV_ROI.chapterSearch) < 0.008) return;
    prev = ctx.snapshot(NAV_ROI.chapterSearch);
  }
}

/** 确认点击入口后原入口已消失且目标列表动画落定（防滑动惯性吞点击）。 */
function tapEntranceConfirmed(ctx: FlowContext, templateName: string, initialHit: Hit): boolean {
  let hit: Hit | null = initialHit;
  for (let attempt = 0; attempt < 3 && !ctx.cancelled(); attempt++) {
    waitChapterAreaSettled(ctx, attempt === 0 ? 350 : 150);
    ctx.refresh();
    const cur = findEntranceOnScreen(ctx, templateName);
    if (!cur && attempt > 0) return true;
    if (cur) hit = cur;
    if (!hit) return true;
    ctx.tapHit(hit);
    const deadline = Date.now() + 2600;
    while (!ctx.cancelled() && Date.now() < deadline) {
      ctx.sleep(260);
      ctx.refresh();
      if (handleNetworkError(ctx)) continue;
      if (!findEntranceOnScreen(ctx, templateName)) {
        waitChapterAreaSettled(ctx, 500);
        return true;
      }
    }
  }
  return findEntranceOnScreen(ctx, templateName) === null;
}

const TERMINAL_SCROLL_CACHE_FILE = "terminal_scrollbar_cache.json";

/**
 * 终端（及主线记录 1 内部）入口的通用默认滚动条归一化位置（0..1，按全通关/第2部终章前国服实机扫屏居中值录制）。
 * - 运行时 `terminal_scrollbar_cache.json` 优先级更高，进度不同导致未命中时会自动回顶扫描并覆写本地缓存。
 * - 无模板的卡片（仅供后续补模参考）：终章≈0.132、终章_序≈0.15、奏章Ⅳ≈0.27、奏章Ⅲ≈0.30、奏章Ⅱ≈0.34、奏章Ⅰ≈0.37、序/2018≈0.72。
 */
export const DEFAULT_TERMINAL_SCROLL_RATIOS: Readonly<Record<string, number>> = {
  "map/entrance/0": 0.205, // 迦勒底之门
  "chaldea_gate/主界面页签-迦勒底之门": 0.2035, // 迦勒底之门（页签模板）
  "grand/entry": 0.2328, // 冠位戴冠战
  "map/entrance/5": 0.4088, // Ordeal Call（白纸化地球）
  "map/entrance/3-7": 0.4414, // Lostbelt No.7 纳维·米克特兰
  "map/entrance/3-6": 0.476, // Lostbelt No.6 阿瓦隆·勒·菲
  "map/entrance/3-5": 0.5106, // Lostbelt No.5 奥林波斯
  "map/entrance/3-4": 0.5452, // Lostbelt No.5 亚特兰蒂斯
  "map/entrance/3-3": 0.5792, // Lostbelt No.4 由伽·刹多罗
  "map/entrance/3-2": 0.614, // Lostbelt No.3 SIN
  "map/entrance/3-1": 0.6484, // Lostbelt No.2 诸神黄昏
  "map/entrance/3-0": 0.683, // Lostbelt No.1 阿纳斯塔西娅
  "map/entrance/2": 0.7539, // 主线记录 1.5
  "map/entrance/1": 0.7878, // 主线记录 1
  "map/entrance/4": 0.8214, // 主线物语
  // 子列表（主线记录 1 内部，非终端首页）：全通关时冬木位于底部附近。
  "map/entrance/1-0": 0.6904, // 特异点F 冬木
};

interface ScrollCacheEntry {
  ratio: number;
  hitY: number;
  updatedAt: number;
}

interface ScrollCacheStore {
  version: number;
  entries: Record<string, ScrollCacheEntry>;
}

function readScrollCache(ctx: FlowContext): ScrollCacheStore {
  try {
    const raw = ctx.readData(TERMINAL_SCROLL_CACHE_FILE);
    if (!raw) return { version: 1, entries: {} };
    const parsed = JSON.parse(raw) as Partial<ScrollCacheStore>;
    if (!parsed || typeof parsed !== "object" || !parsed.entries || typeof parsed.entries !== "object") {
      return { version: 1, entries: {} };
    }
    return { version: 1, entries: { ...parsed.entries } };
  } catch {
    return { version: 1, entries: {} };
  }
}

function saveScrollCacheEntry(ctx: FlowContext, templateName: string, hit: Hit): void {
  const pos = getScrollbarThumbPos(ctx);
  if (!pos || !Number.isFinite(pos.ratio)) return;
  const store = readScrollCache(ctx);
  const prev = store.entries[templateName];
  const centerDist = Math.abs(hit.y - 360);
  const prevDist = prev && Number.isFinite(prev.hitY) ? Math.abs(prev.hitY - 360) : Number.POSITIVE_INFINITY;
  const shifted = prev ? Math.abs(pos.ratio - prev.ratio) > 0.08 : true;
  // 仅当首次记录、位置明显位移（列表变化）、或本次入口更接近屏幕中央时覆盖缓存。
  if (!prev || shifted || centerDist < prevDist - 12) {
    store.entries[templateName] = {
      ratio: Number(pos.ratio.toFixed(4)),
      hitY: Math.round(hit.y),
      updatedAt: Date.now(),
    };
    try {
      ctx.writeData(TERMINAL_SCROLL_CACHE_FILE, JSON.stringify(store));
      ctx.log("info", `map_nav: 记录入口 ${templateName} 滚动条位置 ratio=${pos.ratio.toFixed(3)} (hitY=${Math.round(hit.y)})`);
    } catch {
      // 未声明 data 权限的调用方静默跳过缓存写入，不影响正常导航。
    }
  }
}

function tryTapChapter(ctx: FlowContext, templateName: string, maxScrolls: number): "tapped" | "missing" | "cancelled" {
  // 先等展开动画落定并在当前可视屏检索（命中免滚动）。
  waitChapterAreaSettled(ctx, 200);
  const pollEnd = Date.now() + 1000;
  while (!ctx.cancelled()) {
    ctx.refresh();
    if (handleNetworkError(ctx)) continue;
    const immediate = findEntranceOnScreen(ctx, templateName);
    if (immediate) {
      saveScrollCacheEntry(ctx, templateName, immediate);
      if (tapEntranceConfirmed(ctx, templateName, immediate)) return "tapped";
      ctx.log("warn", `map_nav: 点击入口 ${templateName} 后未确认进入，继续重试`);
      return "missing";
    }
    if (Date.now() >= pollEnd) break;
    ctx.sleep(250);
  }

  // 优先用本地缓存滚动条位置，否则用内置通用默认位置；点击轨道直跳，未命中再回顶顺序扫描。
  const cached = readScrollCache(ctx).entries[templateName];
  const validCached =
    cached && Number.isFinite(cached.ratio) && cached.ratio >= 0 && cached.ratio <= 1
      ? cached.ratio
      : undefined;
  const targetRatio = validCached ?? DEFAULT_TERMINAL_SCROLL_RATIOS[templateName];
  if (targetRatio !== undefined && Number.isFinite(targetRatio) && targetRatio >= 0 && targetRatio <= 1) {
    const srcLabel = validCached !== undefined ? "缓存" : "默认";
    ctx.log("info", `map_nav: 尝试跳转到 ${templateName} ${srcLabel}滚动条位置 ratio=${targetRatio.toFixed(3)}`);
    if (jumpScrollbarToRatio(ctx, targetRatio, { swipeMs: 320, holdMs: 120, settleMs: 400 })) {
      waitChapterAreaSettled(ctx, 200);
      const jumped = findEntranceOnScreen(ctx, templateName);
      if (jumped) {
        saveScrollCacheEntry(ctx, templateName, jumped);
        if (tapEntranceConfirmed(ctx, templateName, jumped)) return "tapped";
        ctx.log("warn", `map_nav: 跳转后点击入口 ${templateName} 未确认进入，继续回顶扫描`);
      } else {
        ctx.log("info", `map_nav: ${srcLabel}位置未见 ${templateName}，回退回顶往下扫描`);
      }
    }
  }

  scrollToTop(ctx);
  let lastFp = "";
  let sameFp = 0;
  for (let i = 0; i <= maxScrolls; i++) {
    if (ctx.cancelled()) return "cancelled";
    ctx.refresh();
    if (handleNetworkError(ctx)) {
      i--;
      continue;
    }
    const hit = findEntranceOnScreen(ctx, templateName);
    if (hit) {
      saveScrollCacheEntry(ctx, templateName, hit);
      if (tapEntranceConfirmed(ctx, templateName, hit)) return "tapped";
      ctx.log("warn", `map_nav: 点击入口 ${templateName} 后原入口仍在屏幕上`);
      return "missing";
    }
    if (isScrollbarAtBottom(ctx)) return "missing";
    const fp = ctx.imageFingerprint(NAV_ROI.chapterSearch);
    if (fp === lastFp) {
      sameFp++;
      if (sameFp >= 2) return "missing";
    } else {
      sameFp = 0;
      lastFp = fp;
    }
    if (i < maxScrolls) {
      ctx.swipe(
        NAV_ROI.listSwipeFrom.x / 1280,
        NAV_ROI.listSwipeFrom.y / 720,
        NAV_ROI.listSwipeTo.x / 1280,
        NAV_ROI.listSwipeTo.y / 720,
        260,
        150,
      );
      ctx.sleep(550);
    }
  }
  return "missing";
}

function panAndTapPlace(
  ctx: FlowContext,
  atlasKey: string,
  targetX: number,
  targetY: number,
  placeKey: string,
  allowAnchorFallback = false,
): "tapped" | "unavailable" | "cancelled" | "failed" {
  let maxPans = 16;
  let pans = 0;
  let locateFailures = 0;
  let lastCamX: number | null = null;
  let lastCamY: number | null = null;
  let lastDrag: Drag | null = null;
  let boosted = false;

  for (let step = 0; step < 36; step++) {
    if (ctx.cancelled()) return "cancelled";
    ctx.refresh();
    if (handleNetworkError(ctx)) continue;

    const loc = locateAtlas(ctx, atlasKey);
    if (!loc || !loc.found || loc.x === undefined || loc.y === undefined) {
      if (loc?.error === "AtlasMissing") {
        ctx.log("warn", `map_nav: 缺少地图模板 map/atlas/${atlasKey}.png，标记 unavailable`);
        return "unavailable";
      }
      locateFailures++;
      if (locateFailures >= 6) {
        ctx.log(
          allowAnchorFallback ? "warn" : "error",
          `map_nav: atlas(${atlasKey}) 连续定位失败（score=${loc?.score.toFixed(3) ?? "err"}）${allowAnchorFallback ? "，尝试地名锚点回退" : "，fail-closed"}`,
        );
        return "failed";
      }
      ctx.sleep(400);
      continue;
    }
    locateFailures = 0;
    if (step === 0 && loc.coord_w && loc.coord_h) {
      const maxDim = Math.max(loc.coord_w, loc.coord_h);
      maxPans = Math.min(Math.max(Math.floor(maxDim / 110), 16), 30);
      ctx.log("info", `map_nav: atlas(${atlasKey}) 定位成功 score=${loc.score.toFixed(3)} cam=(${Math.round(loc.x)},${Math.round(loc.y)})`);
    }

    const screenX = 640 + (targetX - loc.x);
    const screenY = 360 + (targetY - loc.y);
    if (inMapPolygon(screenX, screenY)) {
      const tx = Math.round(screenX);
      const ty = Math.round(screenY);
      ctx.log("info", `map_nav: 地点 ${placeKey} 在可点区域内，点击 (${tx},${ty})`);
      ctx.tapRoi({ x: tx - 20, y: ty - 20, w: 40, h: 40 });
      ctx.sleep(1300);
      return "tapped";
    }

    if (lastCamX !== null && lastCamY !== null) {
      const moved = Math.hypot(loc.x - lastCamX, loc.y - lastCamY);
      if (moved < 4.0) {
        if (!boosted) {
          boosted = true;
          pans++;
          const d = boostPanDrag(lastDrag ?? computePanDrag(loc.x, loc.y, targetX, targetY));
          lastDrag = d;
          lastCamX = loc.x;
          lastCamY = loc.y;
          ctx.swipe(d.fromX / 1280, d.fromY / 720, d.toX / 1280, d.toY / 720, 260, 140);
          ctx.sleep(400);
          continue;
        }
        ctx.log("error", `map_nav: 地图平移停滞，无法把 ${placeKey} 移入可点区域`);
        return "failed";
      }
    }
    boosted = false;
    if (pans >= maxPans) {
      ctx.log("error", `map_nav: 地图平移达到上限 (${maxPans})，无法抵达 ${placeKey}`);
      return "failed";
    }
    pans++;
    const d = computePanDrag(loc.x, loc.y, targetX, targetY);
    lastDrag = d;
    lastCamX = loc.x;
    lastCamY = loc.y;
    ctx.swipe(d.fromX / 1280, d.fromY / 720, d.toX / 1280, d.toY / 720, 260, 140);
    ctx.sleep(400);
  }
  ctx.log("error", `map_nav: 地图平移步数超限，无法抵达 ${placeKey}`);
  return "failed";
}

function isQuestListVisible(ctx: FlowContext, part: string): boolean {
  // 主界面「主线物语」卡片会让 map/quest_enter 误匹配到 0.058；须同时不在主界面且命中自由关卡角标/关闭按钮。
  if (isMainInterface(ctx)) return false;
  const iconPart = part === "4" || !part ? "3" : part;
  if (ctx.match(`map/${iconPart}`, NAV_TH.freeIcon, NAV_ROI.questFreeCol) !== null) return true;
  return ctx.match("map/quest_enter", NAV_TH.questEnter, QUEST_LIST_ROI) !== null;
}

function median(values: number[]): number {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
}

function findMatchingOcrLines(lines: OcrLine[], targetNames: readonly string[], excludeRightBarX?: number): OcrLine[] {
  const norms = targetNames.map(normalizeSpotLabel).filter(Boolean);
  if (norms.length === 0) return [];
  const hits: OcrLine[] = [];
  for (const ln of lines) {
    if (excludeRightBarX !== undefined && ln.x >= excludeRightBarX) continue;
    const txt = normalizeSpotLabel(ln.text);
    if (!txt) continue;
    if (norms.some((n) => txt === n)) hits.push(ln);
  }
  return hits;
}

/**
 * 无 map/atlas/*.png 的通用 2D 地图导航（如奏章Ⅱ/Ⅲ/Ⅳ、87 张活动图）：
 * 用可见地点名（含 spotAdds 别名）反推 Atlas -> 屏幕平移向量，带重名锚点消歧与防惯性拖图。
 */
function panWithLabelAnchors(
  ctx: FlowContext,
  warId: number,
  target: NavSpot,
  maxPans = 18,
): "tapped" | "unavailable" | "cancelled" | "failed" {
  const bundle = getAllWarSpots(ctx, warId, target.mapId);
  if (!bundle || bundle.spots.length === 0) {
    ctx.log("warn", `map_nav: Atlas war=${warId} map=${target.mapId} 无地点几何数据`);
    return "unavailable";
  }

  // 构建归一化地名 -> 候选 spots（用于判定哪些画面地名是唯一锚点）。
  const nameToSpots = new Map<string, NavSpot[]>();
  for (const sp of bundle.spots) {
    for (const nm of getSpotDisplayNames(sp)) {
      const k = normalizeSpotLabel(nm);
      if (!k) continue;
      let arr = nameToSpots.get(k);
      if (!arr) {
        arr = [];
        nameToSpots.set(k, arr);
      }
      arr.push(sp);
    }
  }

  const targetNames = getSpotDisplayNames(target);
  const scale = DEFAULT_ATLAS_TO_SCREEN_SCALE;
  let lastSig = "";
  let stagnant = 0;

  for (let pan = 0; pan <= maxPans; pan++) {
    if (ctx.cancelled()) return "cancelled";
    ctx.refresh();
    if (handleNetworkError(ctx)) {
      pan--;
      continue;
    }
    const lines = ctx.ocrLines(NAV_ROI.mapBody);
    const sig = lines.map((l) => `${normalizeSpotLabel(l.text)}@${Math.round(l.x / 20)}:${Math.round(l.y / 20)}`).join("|");

    // 采集同屏唯一锚点，反推当前视角偏移 offset = screen - scale * atlas。
    const offX: number[] = [];
    const offY: number[] = [];
    for (const ln of lines) {
      const key = normalizeSpotLabel(ln.text);
      const cands = nameToSpots.get(key);
      if (!cands || cands.length !== 1) continue;
      const a = cands[0];
      if (a.id === target.id && target.dupName) continue;
      offX.push(ln.x + ln.w / 2 - a.x * scale);
      offY.push(ln.y + ln.h / 2 - a.y * scale);
    }

    const directHits = findMatchingOcrLines(lines, targetNames);
    if (directHits.length > 0) {
      let chosen: OcrLine | null = null;
      if (!target.dupName && directHits.length === 1) {
        chosen = directHits[0];
      } else if (offX.length > 0) {
        // 重名地点强制用同屏唯一锚点 + Atlas 坐标投影消歧。
        const predX = target.x * scale + median(offX);
        const predY = target.y * scale + median(offY);
        let bestDist = Infinity;
        for (const h of directHits) {
          const cx = h.x + h.w / 2;
          const cy = h.y + h.h / 2;
          const d = Math.hypot(cx - predX, cy - predY);
          if (d < 140 && d < bestDist) {
            bestDist = d;
            chosen = h;
          }
        }
      }
      if (chosen) {
        const cx = chosen.x + chosen.w / 2;
        const cy = chosen.y + chosen.h / 2;
        if (inMapPolygon(cx, cy)) {
          ctx.log("info", `map_nav: 锚点导航命中「${chosen.text}」(spot=${target.id}, dup=${target.dupName}) (${Math.round(cx)},${Math.round(cy)})`);
          ctx.tapRoi({ x: chosen.x, y: chosen.y, w: Math.max(20, chosen.w), h: Math.max(20, chosen.h) });
          ctx.sleep(1300);
          return "tapped";
        }
      } else if (target.dupName) {
        ctx.log("warn", `map_nav: 重名地点「${target.name}」缺乏唯一邻近锚点，暂不盲点`);
      }
    }

    if (pan >= maxPans) break;
    if (sig && sig === lastSig) {
      stagnant++;
      if (stagnant >= 2) {
        ctx.log("error", `map_nav: 锚点拖图连续停滞，未能定位 spot=${target.id}（${target.name}）`);
        return "failed";
      }
    } else {
      stagnant = 0;
      lastSig = sig;
    }

    if (offX.length === 0) {
      ctx.log("warn", `map_nav: 当前屏未找到唯一锚点（war=${warId} map=${target.mapId}），暂不盲拖`);
      return "unavailable";
    }
    const predX = target.x * scale + median(offX);
    const predY = target.y * scale + median(offY);
    const d = computePanDrag(640, 360, predX, predY);
    ctx.swipe(d.fromX / 1280, d.fromY / 720, d.toX / 1280, d.toY / 720, 260, 140);
    ctx.sleep(450);
  }
  ctx.log("error", `map_nav: 锚点拖图超上限 (${maxPans})，未能定位 spot=${target.id}`);
  return "failed";
}

/** LB7 纳维·米克特兰（war 311）9 层电梯直跳 + 屏蔽右侧层栏后按地名点击。 */
function navigateMictlanSpot(
  ctx: FlowContext,
  spot: NavSpot,
): "tapped" | "unavailable" | "cancelled" | "failed" {
  const ov = MICTLAN_SPOT_LAYERS[spot.id];
  if (!ov) {
    ctx.log("warn", `map_nav: LB7 spot=${spot.id}（${spot.name}）未登记所在层，标记 unavailable`);
    return "unavailable";
  }
  if (ctx.cancelled()) return "cancelled";
  // 从终端刚点进 LB7 时有约 3s 加载动画，先等右侧电梯栏出现再切层。
  let barReady = false;
  for (let w = 0; w < 12 && !ctx.cancelled(); w++) {
    ctx.refresh();
    const barTxt = ctx.ocrLines(NAV_ROI.mictlanBar).map((l) => l.text).join(" ");
    if (/第九层|第八层|第一层/.test(barTxt)) {
      barReady = true;
      break;
    }
    ctx.sleep(500);
  }
  if (!barReady) {
    ctx.log("warn", "map_nav: LB7 右侧电梯栏未在超时内出现，fail-closed");
    return "unavailable";
  }
  const ty = MICTLAN_ELEVATOR.tapY(ov.layer);
  ctx.log("info", `map_nav: LB7 切换至第 ${ov.layer} 层（spot=${spot.id} ${spot.name}）`);
  ctx.tapRoi({ x: MICTLAN_ELEVATOR.tapX - 18, y: ty - 16, w: 36, h: 32 });
  ctx.sleep(2600);
  if (ctx.cancelled()) return "cancelled";
  ctx.refresh();
  const names = getSpotDisplayNames(spot);
  const lines = ctx.ocrLines({ x: 32, y: 82, w: MICTLAN_ELEVATOR.rightBarMinX - 32, h: 600 });
  const hits = findMatchingOcrLines(lines, names, MICTLAN_ELEVATOR.rightBarMinX);
  if (hits.length === 1) {
    const h = hits[0];
    ctx.tapRoi({ x: h.x, y: h.y, w: Math.max(20, h.w), h: Math.max(20, h.h) });
    ctx.sleep(1300);
    return "tapped";
  }
  if (ov.x !== undefined && ov.y !== undefined) {
    ctx.tapRoi({ x: ov.x - 20, y: ov.y - 20, w: 40, h: 40 });
    ctx.sleep(1300);
    return "tapped";
  }
  if (hits.length === 0) {
    const dump = lines.map((l) => `${l.text}@(${l.x},${l.y},${l.w}x${l.h})`).join(" | ");
    ctx.log("warn", `map_nav: LB7 第 ${ov.layer} 层未唯一识别到「${spot.name}」（hits=0）lines=[${dump}]`);
  } else {
    ctx.log("warn", `map_nav: LB7 第 ${ov.layer} 层「${spot.name}」命中歧义（hits=${hits.length}），fail-closed`);
  }
  return "unavailable";
}

/**
 * 尝试导航进入目标章节 + 地点 + 关卡，停在助战选择界面。
 * - 支持传统 `{ chapter, place, questName, expectedMaxAp }`
 * - 支持 Atlas 驱动 `{ warId?, questId?, spotId?, spotName?, expectedMaxAp? }`
 * 章节/地点未开放、特例未校准或入口缺失时返回 "unavailable"，绝不盲点。
 */
export function navigateToQuest(ctx: FlowContext, opts: NavigateQuestOptions): MapNavResult {
  let warId = opts.warId;
  let questName = opts.questName?.trim() || "";
  let expectedMaxAp = opts.expectedMaxAp;
  let atlasSpot: NavSpot | null = null;

  // 1) 若传入 questId，从 world_nav.fnav 反查归属 war / spot / 关卡名 / AP。
  if (opts.questId !== undefined) {
    const ql = getNavQuest(ctx, opts.questId);
    if (!ql || !ql.found || !ql.quest || !ql.spot || ql.warId === undefined) {
      ctx.log("warn", `map_nav: world_nav 未找到 questId=${opts.questId}，标记 unavailable`);
      return "unavailable";
    }
    warId = warId ?? ql.warId;
    atlasSpot = ql.spot;
    if (!questName) questName = ql.quest.name;
    if (expectedMaxAp === undefined && ql.quest.consume >= 0) {
      expectedMaxAp = ql.quest.consume;
    }
  }

  let ch = opts.chapter?.trim() || "";
  if (warId === undefined && ch) {
    warId = ATLAS_KEY_TO_WAR_ID[ch];
  }
  const binding = warId !== undefined ? ATLAS_MAP_BINDINGS[warId] : undefined;
  if (!ch && binding) ch = binding.atlasKey;
  if (!ch && warId !== undefined && CHAPTER_ENTRANCE_KEYS[warId]) {
    ch = CHAPTER_ENTRANCE_KEYS[warId];
  }

  if (!ch && warId === undefined) {
    ctx.log("error", "map_nav: chapter 与 warId/questId 不能同时为空");
    return "failed";
  }

  // 2) 查询 Atlas war 元信息与特例路由模式。
  const warRes = warId !== undefined ? getNavWar(ctx, warId, { includeQuests: false, limit: 1 }) : null;
  const warMeta = warRes?.found ? warRes.war : undefined;
  if (warMeta?.unreleasedCn) {
    ctx.log("warn", `map_nav: war=${warId}（${warMeta.name}）在国服数据中尚未开放，跳过`);
    return "unavailable";
  }
  const navMode =
    warId !== undefined
      ? resolveWarNavMode(warId, warMeta?.parentWarId, warMeta?.has2dMap)
      : "map";

  if (navMode === "list") {
    ctx.log("warn", `map_nav: war=${warId} 属于列表型 UI（如冠位/圣诞/迦勒底之门），不走章节地图`);
    return "unavailable";
  }

  // 若未由 questId 拿到 spot，尝试按 spotId / spotName 从 Atlas 解析。
  if (!atlasSpot && warId !== undefined) {
    if (opts.spotId !== undefined) {
      const all = getAllWarSpots(ctx, warId);
      atlasSpot = all?.spots.find((s) => s.id === opts.spotId) ?? null;
    } else if (opts.spotName) {
      const matches = findNavSpotsByName(ctx, warId, opts.spotName, undefined, false);
      if (matches.length === 1) {
        atlasSpot = matches[0];
      } else if (matches.length > 1) {
        ctx.log("warn", `map_nav: war=${warId} 地点名「${opts.spotName}」重名（${matches.length} 处），请传 spotId/questId 消歧`);
        return "unavailable";
      }
    }
  }

  const part = ch ? ch.split("-")[0] : "";
  const placeKey = opts.place?.trim() || "";
  const placeEntry = placeKey
    ? findPlace("map", placeKey) || findPlace("mictlan", placeKey) || findPlace("ordael", placeKey)
    : null;

  ctx.log(
    "info",
    `map_nav: 导航目标 war=${warId ?? "-"} mode=${navMode} ch=${ch || "-"} place=${placeKey || "-"} spot=${atlasSpot?.id ?? "-"} quest=${questName || ""}`,
  );

  ctx.refresh();
  if (isAtSupport(ctx)) return "arrived";

  // list_only（大奥/虚数海沟/SE.RA.PH）：不自动跨层寻路；仅在用户已停留在列表页时直接选关。
  if (navMode === "list_only" && !isQuestListVisible(ctx, part)) {
    ctx.log("warn", `map_nav: war=${warId} 为迷宫/机关常驻物语（list_only），请先手动停在目标房间/列表`);
    return "unavailable";
  }

  // 若已在目标关卡列表或目标地图内，直接跳过前置导航。
  const alreadyOnQuestList = !opts._skipExistingQuestList && isQuestListVisible(ctx, part);
  const onMapHeader =
    !alreadyOnQuestList &&
    ctx.match("popup/manage_room_text", NAV_TH.manageRoom, NAV_ROI.manageRoom) !== null;
  let alreadyOnTargetMap = false;
  if (onMapHeader && navMode === "mictlan") {
    const barText = ctx.ocrLines(NAV_ROI.mictlanBar).map((l) => l.text).join(" ");
    alreadyOnTargetMap = /第九层|第八层|第一层/.test(barText);
    if (alreadyOnTargetMap) {
      ctx.log("info", "map_nav: 已确认当前位于 LB7（纳维·米克特兰）地图");
    }
  } else if (onMapHeader && ch && binding) {
    const loc = locateAtlas(ctx, ch);
    ctx.log(
      "info",
      `map_nav: 检测到地图「管理室」，atlas(${ch}) found=${loc?.found ?? false} score=${loc?.score.toFixed(3) ?? "null"} pos=(${loc?.x ?? "?"},${loc?.y ?? "?"}) err=${loc?.error ?? ""}`,
    );
    alreadyOnTargetMap = loc?.found === true;
  } else if (!alreadyOnQuestList && !isMainInterface(ctx) && navMode === "map" && !ch && warMeta) {
    // 奏章Ⅱ–Ⅳ 等新地图左上角为「返回」而非「管理室」，通过右上角标题核验是否已在目标章节内。
    const headerTxt = normalizeSpotLabel(ctx.ocrLines(NAV_ROI.chapterHeader).map((l) => l.text).join(""));
    const titleKey = normalizeSpotLabel(warMeta.name);
    if (titleKey && headerTxt.indexOf(titleKey) >= 0) {
      alreadyOnTargetMap = true;
      ctx.log("info", `map_nav: 标题核验已位于 ${warMeta.name}（war=${warId}）地图，直接走锚点平移`);
    }
  }

  if (!alreadyOnQuestList && !alreadyOnTargetMap) {
    if (!ch) {
      ctx.log("warn", `map_nav: war=${warId} 无章节入口模板（chapter），请先手动进入该章节地图`);
      return "unavailable";
    }
    // 若已在章节列表且能看到目标章节，直接点进；否则回主界面走标准入口链。
    const directCh = findEntranceOnScreen(ctx, `map/entrance/${ch}`);
    if (directCh) {
      ctx.tapHit(directCh);
      ctx.sleep(1800);
    } else {
      if (!isMainInterface(ctx) || onMapHeader) {
        dismissSafePopups(ctx, { maxSteps: 3, allowConfirmYes: false });
        if (!returnToMain(ctx, { maxSteps: 4, includeManageRoom: true })) {
          ctx.log("error", "map_nav: 未回到主界面，中止导航");
          return "failed";
        }
      }
      const maxScrolls = opts.maxChapterScrolls ?? 16;
      if (part && part !== ch) {
        const partRes = tryTapChapter(ctx, `map/entrance/${part}`, 16);
        if (partRes === "cancelled") return "cancelled";
        if (partRes === "missing") {
          ctx.log("warn", `map_nav: 主界面未找到部入口 map/entrance/${part}，继续直接检索 ${ch}`);
        } else {
          ctx.log("info", `map_nav: 已进入部入口 map/entrance/${part}`);
        }
      }
      const chRes = tryTapChapter(ctx, `map/entrance/${ch}`, maxScrolls);
      if (chRes === "cancelled") return "cancelled";
      if (chRes === "missing") {
        ctx.log("warn", `map_nav: 未找到章节入口 map/entrance/${ch}（可能主线未开放），标记 unavailable`);
        return "unavailable";
      }
    }
  }

  // 3) 章节地图阶段：按模式分流（mictlan / ordeal / Atlas+atlas-locate / Atlas 标签锚点 / 遗留 places_data）。
  if (!alreadyOnQuestList) {
    ctx.refresh();
    if (isAtSupport(ctx)) return "arrived";

    if (navMode === "ordeal") {
      if (!atlasSpot || !ORDEAL_SPOT_OVERRIDES[atlasSpot.id]) {
        ctx.log("warn", `map_nav: 白纸化地球 spot=${atlasSpot?.id ?? placeKey} 尚未登记实机地标覆写，标记 unavailable`);
        return "unavailable";
      }
      const ov = ORDEAL_SPOT_OVERRIDES[atlasSpot.id];
      const lx = 1142;
      const ly = [230, 175, 120][ov.landmark];
      ctx.tapRoi({ x: lx - 20, y: ly - 18, w: 40, h: 36 });
      ctx.sleep(1600);
      if (ov.x === undefined || ov.y === undefined) {
        ctx.log("warn", `map_nav: 白纸化地球 spot=${atlasSpot.id} 缺少落点坐标`);
        return "unavailable";
      }
      ctx.tapRoi({ x: ov.x - 20, y: ov.y - 20, w: 40, h: 40 });
      ctx.sleep(1300);
    } else if (navMode === "mictlan") {
      if (!atlasSpot) {
        ctx.log("warn", `map_nav: LB7 未提供 Atlas spot（请传 questId/spotId/spotName），标记 unavailable`);
        return "unavailable";
      }
      const micRes = navigateMictlanSpot(ctx, atlasSpot);
      if (micRes !== "tapped") return micRes;
    } else if (
      binding &&
      ch &&
      atlasSpot &&
      atlasSpot.mapId === binding.mapId
    ) {
      const pt = atlasToPlaceCoord(binding, atlasSpot.x, atlasSpot.y);
      const panRes = panAndTapPlace(ctx, ch, pt.x, pt.y, `${atlasSpot.id}:${atlasSpot.name}`, warId !== undefined);
      if (panRes === "failed" && warId !== undefined) {
        const anchorRes = panWithLabelAnchors(ctx, warId, atlasSpot);
        if (anchorRes !== "tapped") return anchorRes;
      } else if (panRes !== "tapped") {
        return panRes;
      }
    } else if (
      placeEntry &&
      placeEntry.k === "map" &&
      placeEntry.x !== undefined &&
      placeEntry.y !== undefined &&
      ch
    ) {
      const panRes = panAndTapPlace(ctx, ch, placeEntry.x, placeEntry.y, placeKey);
      if (panRes !== "tapped") return panRes;
    } else if (warId !== undefined && atlasSpot) {
      const panRes = panWithLabelAnchors(ctx, warId, atlasSpot);
      if (panRes !== "tapped") return panRes;
    } else {
      const nodeHit =
        ctx.match("map/quest_node_mark", NAV_TH.nodeMark, NAV_ROI.nodeSearch) ||
        ctx.match("map/quest_node", NAV_TH.nodeMark, NAV_ROI.nodeSearch);
      if (!nodeHit) {
        ctx.log("warn", `map_nav: 未在地图识别到可点击地点/atlas（${placeKey || ch || warId}），标记 unavailable`);
        return "unavailable";
      }
      ctx.tapHit(nodeHit);
      ctx.sleep(1200);
    }
  }

  // 4) 关卡列表阶段：先确认进入自由关卡列表（含 map/quest_enter 或 map/<part>）。
  let sawList = false;
  for (let w = 0; w < 8 && !ctx.cancelled(); w++) {
    ctx.refresh();
    if (isAtSupport(ctx)) return "arrived";
    if (isQuestListVisible(ctx, part)) {
      sawList = true;
      break;
    }
    ctx.sleep(400);
  }
  if (!sawList) {
    ctx.log("warn", `map_nav: 点击地点 ${placeKey || atlasSpot?.name || ch} 后未识别到自由关卡列表，标记 unavailable`);
    return "unavailable";
  }

  if (questName) {
    const lines = ctx.ocrLines(NAV_ROI.questListAp);
    const targetNorm = questName.replace(/\s+/g, "");
    const matchLine = lines.find((ln) => ln.text.replace(/\s+/g, "").indexOf(targetNorm) >= 0);
    if (!matchLine) {
      if (alreadyOnQuestList && !opts._skipExistingQuestList) {
        ctx.log("info", `map_nav: 当前关卡列表未识别到「${questName}」，退出残留列表后重新导航`);
        returnToMain(ctx, { maxSteps: 4, includeManageRoom: true, includeSupportBack: true });
        return navigateToQuest(ctx, { ...opts, _skipExistingQuestList: true });
      }
      ctx.log("warn", `map_nav: 关卡列表未识别到「${questName}」（可能未开放），标记 unavailable`);
      return "unavailable";
    }
    if (expectedMaxAp !== undefined) {
      const ap = parseDisplayedAp(lines, matchLine.y);
      if (ap === null || ap > expectedMaxAp) {
        const dump = lines.map((l) => `${l.text}@y${l.y}`).join(" | ");
        ctx.log("error", `map_nav: 「${questName}」(@y${matchLine.y}) AP=${ap ?? "未知"} 不满足 <= ${expectedMaxAp}，fail-closed [${dump}]`);
        return "failed";
      }
      ctx.log("info", `map_nav: 核验「${questName}」AP=${ap} <= ${expectedMaxAp}，点击进入`);
    }
    ctx.tapRoi({
      x: matchLine.x,
      y: matchLine.y,
      w: Math.max(20, matchLine.w),
      h: Math.max(20, matchLine.h),
    });
    ctx.sleep(1500);
  } else {
    const picked = selectTopmostVisibleQuest(ctx);
    if (picked.status === "cancelled") return "cancelled";
    if (picked.status === "error") {
      ctx.log("error", `map_nav: 关卡列表选关识别失败: ${picked.reason ?? "unknown"}，fail-closed`);
      return "failed";
    }
    if (picked.status === "none") {
      ctx.log("warn", "map_nav: 未识别到自由关卡进入按钮，标记 unavailable");
      return "unavailable";
    }
    if (picked.status !== "selected") {
      ctx.log(
        "error",
        `map_nav: 关卡列表无完整可见行或布局未稳定 (status=${picked.status}, hits=${picked.total})，fail-closed（不滑动列表）`,
      );
      return "failed";
    }
    if (expectedMaxAp !== undefined) {
      const lines = ctx.ocrLines(NAV_ROI.questListAp);
      const row = questRowBounds(picked.hit.y);
      const ap = parseDisplayedAp(lines, row.top);
      if (ap === null) {
        ctx.log("error", "map_nav: 启用了 expectedMaxAp 但未能可靠读取所选关卡 AP，fail-closed");
        return "failed";
      }
      if (ap > expectedMaxAp) {
        ctx.log("error", `map_nav: 所选关卡显示 AP=${ap} 超过上限 ${expectedMaxAp}，拒绝进本`);
        return "failed";
      }
      ctx.log("info", `map_nav: 最上方完整可见关卡 AP=${ap} <= ${expectedMaxAp}，点击进入`);
    }
    ctx.log("info", `map_nav: 关卡列表默认选择最上方完整可见关卡 @y=${picked.hit.y}（不滑动列表）`);
    ctx.tapHit(picked.hit);
    ctx.sleep(1500);
  }

  // 5) 确认抵达助战选择界面（部分地点首次点击可能只高亮选中，必要时复核重试一次）。
  const deadline = Date.now() + 8000;
  let retried = false;
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.refresh();
    if (isAtSupport(ctx)) return "arrived";
    if (handleNetworkError(ctx)) continue;
    if (!retried && Date.now() > deadline - 5500 && isQuestListVisible(ctx, part)) {
      if (!questName) {
        const again = selectTopmostVisibleQuest(ctx, { attempts: 2, intervalMs: 120 });
        if (again.status === "selected" && again.hit) {
          ctx.log("info", `map_nav: 复核点击最上方完整可见关卡 @y=${again.hit.y}`);
          ctx.tapHit(again.hit);
        } else if (again.status === "error") {
          ctx.log("warn", `map_nav: 复核选关识别失败: ${again.reason ?? "unknown"}`);
        }
        retried = true;
      } else {
        retried = true;
      }
    }
    ctx.sleep(350);
  }
  ctx.log("warn", "map_nav: 点选关卡后未确认进入助战页（可能 AP 不足或弹窗拦截）");
  return "failed";
}
