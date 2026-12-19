import type { FlowContext, Hit, Rect } from "../../types/fgo";
import { findPlace } from "./data/places_data";
import { dismissSafePopups } from "./popup";
import { isScrollbarAtBottom, scrollToTop } from "./scrollbar";
import { handleNetworkError, isMainInterface, returnToMain } from "./screen";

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
  // 实机：滑动本身可加快，松手前 holdMs 停驻消除惯性滑出视野。
  listSwipeFrom: { x: 950, y: 520 },
  listSwipeTo: { x: 950, y: 200 },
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
  /** 章节键，对应 map/entrance/<ch>.png 与 map/atlas/<ch>.png（如 "1-0" 特异点 F 冬木）。 */
  readonly chapter: string;
  /** 地点路径，对应 places_data.ts（如 "1-0-0" 未确认坐标 X-A）。 */
  readonly place?: string;
  /** 可选目标关卡中文名（同一地点含多个 Free 本时用 ocrLines 定位行）。 */
  readonly questName?: string;
  /** 可选 AP 安全上限（如冬木 X-A 传 3；若画面实读 AP 超过上限则 fail-closed）。 */
  readonly expectedMaxAp?: number;
  /** 章节列表最大滚动步数（默认 12）。 */
  readonly maxChapterScrolls?: number;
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

function tryTapChapter(ctx: FlowContext, templateName: string, maxScrolls: number): "tapped" | "missing" | "cancelled" {
  // 先查当前可视屏（命中免滚动），未命中再用右侧滚动条回顶后逐屏下滑。
  ctx.refresh();
  if (handleNetworkError(ctx)) ctx.refresh();
  const immediate = findEntranceOnScreen(ctx, templateName);
  if (immediate) {
    ctx.tapHit(immediate);
    ctx.sleep(1600);
    return "tapped";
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
      ctx.tapHit(hit);
      ctx.sleep(1600);
      return "tapped";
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
      ctx.sleep(450);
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
        ctx.log("error", `map_nav: atlas(${atlasKey}) 连续定位失败（score=${loc?.score.toFixed(3) ?? "err"}），fail-closed`);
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
  const iconPart = part === "4" ? "3" : part;
  if (ctx.match(`map/${iconPart}`, NAV_TH.freeIcon, NAV_ROI.questFreeCol) !== null) return true;
  return ctx.match("map/quest_enter", NAV_TH.questEnter, NAV_ROI.enterBtn) !== null;
}

/**
 * 尝试导航进入目标主线章节 + 地点 + Free 本，停在助战选择界面。
 * 章节/地点未开放或入口缺失时返回 "unavailable"，绝不盲点。
 */
export function navigateToQuest(ctx: FlowContext, opts: NavigateQuestOptions): MapNavResult {
  const ch = opts.chapter.trim();
  if (!ch) {
    ctx.log("error", "map_nav: chapter 为空");
    return "failed";
  }
  const part = ch.split("-")[0];
  const placeKey = opts.place?.trim() || "";
  const placeEntry = placeKey
    ? findPlace("map", placeKey) || findPlace("mictlan", placeKey) || findPlace("ordael", placeKey)
    : null;

  ctx.log("info", `map_nav: 导航目标 chapter=${ch} place=${placeKey || "(auto)"} quest=${opts.questName || ""}`);

  ctx.refresh();
  if (isAtSupport(ctx)) return "arrived";

  // 若已在目标关卡列表或目标地图内，直接跳过前置导航。
  const alreadyOnQuestList = isQuestListVisible(ctx, part);
  const onMapHeader =
    !alreadyOnQuestList &&
    ctx.match("popup/manage_room_text", NAV_TH.manageRoom, NAV_ROI.manageRoom) !== null;
  let alreadyOnTargetMap = false;
  if (onMapHeader) {
    const loc = locateAtlas(ctx, ch);
    ctx.log(
      "info",
      `map_nav: 检测到地图「管理室」，atlas(${ch}) found=${loc?.found ?? false} score=${loc?.score.toFixed(3) ?? "null"} pos=(${loc?.x ?? "?"},${loc?.y ?? "?"}) err=${loc?.error ?? ""}`,
    );
    alreadyOnTargetMap = loc?.found === true;
  }

  if (!alreadyOnQuestList && !alreadyOnTargetMap) {
    // 若已在章节列表且能看到目标章节，直接点进；否则回主界面走标准入口链。
    const directCh = findEntranceOnScreen(ctx, `map/entrance/${ch}`);
    if (directCh) {
      ctx.tapHit(directCh);
      ctx.sleep(1800);
    } else {
      if (!isMainInterface(ctx)) {
        dismissSafePopups(ctx, { maxSteps: 3, allowConfirmYes: false });
        if (!returnToMain(ctx, { maxSteps: 4 })) {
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

  // 3) 章节地图阶段：用只读 fgo.atlas-locate 反查相机坐标并平移点击目标地点。
  if (!alreadyOnQuestList) {
    ctx.refresh();
    if (isAtSupport(ctx)) return "arrived";
    if (
      placeEntry &&
      placeEntry.k === "map" &&
      placeEntry.x !== undefined &&
      placeEntry.y !== undefined
    ) {
      const panRes = panAndTapPlace(ctx, ch, placeEntry.x, placeEntry.y, placeKey);
      if (panRes !== "tapped") return panRes;
    } else {
      const nodeHit =
        ctx.match("map/quest_node_mark", NAV_TH.nodeMark, NAV_ROI.nodeSearch) ||
        ctx.match("map/quest_node", NAV_TH.nodeMark, NAV_ROI.nodeSearch);
      if (!nodeHit) {
        ctx.log("warn", `map_nav: 未在地图识别到可点击地点/atlas（${placeKey || ch}），标记 unavailable`);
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
    ctx.log("warn", `map_nav: 点击地点 ${placeKey || ch} 后未识别到自由关卡列表，标记 unavailable`);
    return "unavailable";
  }

  const enterHit = ctx.match("map/quest_enter", NAV_TH.questEnter, NAV_ROI.enterBtn);
  if (opts.questName) {
    const lines = ctx.ocrLines(NAV_ROI.questListAp);
    const targetNorm = opts.questName.replace(/\s+/g, "");
    const matchLine = lines.find((ln) => ln.text.replace(/\s+/g, "").indexOf(targetNorm) >= 0);
    if (!matchLine) {
      ctx.log("warn", `map_nav: 关卡列表未识别到「${opts.questName}」（可能未开放），标记 unavailable`);
      return "unavailable";
    }
    if (opts.expectedMaxAp !== undefined) {
      const ap = parseDisplayedAp(lines, matchLine.y);
      if (ap === null || ap > opts.expectedMaxAp) {
        const dump = lines.map((l) => `${l.text}@y${l.y}`).join(" | ");
        ctx.log("error", `map_nav: 「${opts.questName}」(@y${matchLine.y}) AP=${ap ?? "未知"} 不满足 <= ${opts.expectedMaxAp}，fail-closed [${dump}]`);
        return "failed";
      }
      ctx.log("info", `map_nav: 核验「${opts.questName}」AP=${ap} <= ${opts.expectedMaxAp}，点击进入`);
    }
    ctx.tapRoi({
      x: matchLine.x,
      y: matchLine.y,
      w: Math.max(20, matchLine.w),
      h: Math.max(20, matchLine.h),
    });
    ctx.sleep(1500);
  } else if (enterHit) {
    if (opts.expectedMaxAp !== undefined) {
      const lines = ctx.ocrLines(NAV_ROI.questListAp);
      const ap = parseDisplayedAp(lines);
      if (ap === null) {
        ctx.log("error", "map_nav: 启用了 expectedMaxAp 但未能可靠读取画面 AP，fail-closed");
        return "failed";
      }
      if (ap > opts.expectedMaxAp) {
        ctx.log("error", `map_nav: 画面显示 AP=${ap} 超过上限 ${opts.expectedMaxAp}，拒绝进本`);
        return "failed";
      }
    }
    ctx.tapHit(enterHit);
    ctx.sleep(1500);
  } else {
    ctx.log("warn", "map_nav: 未识别到自由关卡进入按钮，标记 unavailable");
    return "unavailable";
  }

  // 5) 确认抵达助战选择界面（部分地点首次点击可能只高亮选中，必要时复核重试一次）。
  const deadline = Date.now() + 8000;
  let retried = false;
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.refresh();
    if (isAtSupport(ctx)) return "arrived";
    if (handleNetworkError(ctx)) continue;
    if (!retried && Date.now() > deadline - 5500 && isQuestListVisible(ctx, part)) {
      const again = ctx.match("map/quest_enter", NAV_TH.questEnter, NAV_ROI.enterBtn);
      if (again && !opts.questName) {
        ctx.tapHit(again);
        retried = true;
      }
    }
    ctx.sleep(350);
  }
  ctx.log("warn", "map_nav: 点选关卡后未确认进入助战页（可能 AP 不足或弹窗拦截）");
  return "failed";
}
