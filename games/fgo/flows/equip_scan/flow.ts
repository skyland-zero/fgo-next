
import type { FlowContext, Hit, OcrLine, Rect } from "../../types/fgo";
import { asBool, asInt, clamp } from "../_shared/opts";
import { returnToMain } from "../_shared/screen";
import {
  enterServantList,
  switchToEquipPage,
  ensureFinestIcons,
  smallIconsVisible,
  closeServantList,
  INV_TAB_COUNT_ROIS,
} from "../_shared/collection_nav";
import { ensureFinestList } from "../_shared/list_scale";
import { archiveTitleVisible, openArchive } from "../_shared/archive_nav";
import { applyEquipKindFilter, cancelFilterModal, filterModalOpen } from "../_shared/collection_filter";
import { parseFractionPair } from "../_shared/stock_sidebar";
import { InstanceCounter, type PageHitInfo } from "../_shared/collection_count";
import { isRegionStill, swipeRect } from "../_shared/list_nav";
import { scrollToTop, isScrollbarAtTop, isScrollbarAtBottom, type ScrollOptions } from "../_shared/scrollbar";

// 概念礼装全面盘点（只读）。
//   1. 灵基一览「概念礼装」：按「真礼装（7 类非经验值）」与「经验值礼装」拆分扫描；
//   2. 真礼装用 fgo.collection-page-scan 的身份命中 + 图鉴星级行/锁/装备中/满破图标逐卡补齐；
//      EquipFaces 未覆盖的低星/新增礼装按卡面指纹分组，必要时只读打开详情页 OCR 名称；
//   3. 灵基保管室「概念礼装」同流程（archive7 布局），单独输出；
//   4. 产物 equip_audit.json + equip_checklist.md，绝不强化/变还/解锁定。

const FULL: Rect = { x: 0, y: 0, w: 1280, h: 720 };
const DETAIL_ABILITY_ROI: Rect = { x: 470, y: 90, w: 250, h: 120 };
const LIST_REGION: Rect = { x: 70, y: 165, w: 1160, h: 530 };
const ARCHIVE_LIST_REGION: Rect = { x: 50, y: 160, w: 1000, h: 560 };
const HELD_COLS = [83, 223, 362, 502, 642, 781, 921, 1061] as const;
const ARCHIVE_COLS = [80, 212, 344, 476, 608, 744, 876] as const;
const HELD_PITCH = 149;
const ARCHIVE_PITCH = 142;
// 星级行右缘相对卡面内容左缘的偏移（实测 4★ 行 stars4 右缘 = card_x+119）。
const HELD_STAR_RIGHT = 119;
const ARCHIVE_STAR_RIGHT = 112;
const HELD_MLB_DX = 86;
const ARCHIVE_MLB_DX = 83;
const STAR_Y_TO_LOCK = -39;
const STAR_Y_TO_EQUIP = 22;
const STAR_Y_TO_MLB = -16;

const SCAN_SWIPE = { y1: 575, y2: 275, ms: 700, holdMs: 220, sleepMs: 650 } as const;
const AUDIT_FILE = "equip_audit.json";
const CHECKLIST_FILE = "equip_checklist.md";

// 灵基一览列表滚动条：x≈1240，顶到 173（与强化任务等 y≈94 的滚动条不同位）。
const HELD_SCROLL_OPTS: ScrollOptions = {
  // 灵基一览礼装页实测：滑块上下尖端 top-left y≈184/209（页顶）；短列表（仅 7 行）滑块更长，
  // 尖端可能上探到 y≈170，轨道统一覆盖 150..710。
  trackRoi: { x: 1216, y: 150, w: 64, h: 560 } as Rect,
  topTipRoi: { x: 1216, y: 150, w: 64, h: 90 } as Rect,
  bottomTipRoi: { x: 1216, y: 675, w: 64, h: 35 } as Rect,
  threshold: 0.03,
  maxDrags: 4,
  swipeMs: 420,
  settleMs: 450,
};
// 保管室列表滚动条：x≈1003，顶到 166（列表右边界 1050 前）。
const ARCHIVE_SCROLL_OPTS: ScrollOptions = {
  trackRoi: { x: 970, y: 150, w: 80, h: 480 } as Rect,
  topTipRoi: { x: 970, y: 155, w: 80, h: 40 } as Rect,
  threshold: 0.03,
  maxDrags: 4,
  swipeMs: 420,
  settleMs: 450,
};

const STAR_TH = {
  star1: 0.025,
  star2: 0.03,
  star3: 0.025,
  star4: 0.025,
  star5: 0.025,
} as const;
const LOCK_TH = 0.04;
const EQUIP_TH = 0.03;
const MLB_TH = 0.03;
const DETAIL_TH = 0.03;

interface ScanOptions {
  scanHeld: boolean;
  scanArchive: boolean;
  resolveUnknown: boolean;
  maxPages: number;
  maxUnknownTaps: number;
}

interface CategoryResult {
  location: "held" | "archive";
  category: "real" | "exp";
  complete: boolean;
  pages: number;
  entries: PageHitInfo[];
  fingerprintMiss: number;
  partialSkipped: number;
  unmatchedNative: number;
  duplicateShifts: number;
  warnings: string[];
}

interface PageScanResult {
  found: boolean;
  kind?: string;
  error?: string;
  origins?: number[];
  hits?: PageHitInfo[];
}

interface StarSlot {
  cardLeft: number;
  col: number;
  starY: number;
  starX: number;
  rarity: number;
  score: number;
  template: string;
}

interface RawStar {
  hit: Hit;
  rarity: number;
  template: string;
}

interface TapBudget {
  used: number;
  max: number;
}

const SIG_MATCH_L1 = 8;

/// 未收录礼装卡面签名聚类：同一卡面在不同页/不同列的 4-bit 签名会有 1~2 桶抖动，
/// 按 24 个分量的 L1 距离与「组质心」比较，<=8 归为同一组。阈值 10 会把外观相近的
/// 不同纪念礼装（如简中 7/8 周年）合并成一组，导致清单少算种类；拆分后的同 ID 行
/// 由报告脚本按图鉴 ID 合并。
interface SignatureGroup {
  rarity: number;
  id: string;
  centroid: number[];
  count: number;
}

class SignatureBank {
  private groups: SignatureGroup[] = [];

  private static vec(sig: string): number[] | null {
    if (sig.length !== 24) return null;
    const v: number[] = [];
    for (const ch of sig) {
      const n = parseInt(ch, 16);
      if (Number.isNaN(n)) return null;
      v.push(n);
    }
    return v;
  }

  match(rarity: number, sig: string): string {
    const v = SignatureBank.vec(sig);
    if (!v) return "unk_" + rarity + "_bad";
    let best: { g: SignatureGroup; d: number } | null = null;
    for (const g of this.groups) {
      if (g.rarity !== rarity) continue;
      let d = 0;
      for (let i = 0; i < v.length; i++) d += Math.abs(v[i] - g.centroid[i]);
      if (d <= SIG_MATCH_L1 && (best === null || d < best.d)) best = { g, d };
    }
    if (best !== null) {
      const g = best.g;
      for (let i = 0; i < v.length; i++) g.centroid[i] = (g.centroid[i] * g.count + v[i]) / (g.count + 1);
      g.count++;
      return g.id;
    }
    const id = "unk_" + rarity + "_g" + (this.groups.length + 1);
    this.groups.push({ rarity, id, centroid: v, count: 1 });
    return id;
  }
}

function refreshOk(ctx: FlowContext): boolean {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}

/// 上一次中断可能留下筛选弹窗：先取消回列表，否则页签切换/扫描都会在遮罩下失败。
function dismissFilterModal(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (!filterModalOpen(ctx)) return true;
  for (let i = 0; i < 3; i++) {
    if (cancelFilterModal(ctx)) break;
    ctx.sleep(400);
    if (!refreshOk(ctx)) return false;
  }
  ctx.sleep(300);
  if (!refreshOk(ctx)) return false;
  return !filterModalOpen(ctx);
}

function readTabCount(ctx: FlowContext, roi: Rect): { count: number; cap: number } | null {
  for (let i = 0; i < 4; i++) {
    try {
      const txt = ctx.ocr(roi);
      const pair = parseFractionPair(txt);
      ctx.log("info", "页签 OCR 原文: " + JSON.stringify(txt) + " => " + (pair ? pair.count + "/" + pair.cap : "未解析"));
      if (pair) return pair;
    } catch (e) {
      // retry
    }
    ctx.sleep(180);
    if (!refreshOk(ctx)) return null;
  }
  return null;
}

function normHits(raw: unknown): PageHitInfo[] {
  if (!raw || typeof raw !== "object") return [];
  const hits = (raw as Record<string, unknown>).hits;
  if (!Array.isArray(hits)) return [];
  return hits.map((h) => {
    const o = h as Record<string, unknown>;
    return {
      id: typeof o.id === "string" ? o.id : "",
      name: typeof o.name === "string" ? o.name : undefined,
      className: typeof o.class === "string" ? o.class : undefined,
      rarity: typeof o.rarity === "number" ? o.rarity : undefined,
      collectionNo: typeof o.collection_no === "number" ? o.collection_no : undefined,
      score: typeof o.score === "number" ? o.score : undefined,
      template: typeof o.template === "string" ? o.template : undefined,
      cx: typeof o.cx === "number" ? o.cx : 0,
      cy: typeof o.cy === "number" ? o.cy : 0,
      col: typeof o.col === "number" ? o.col : 0,
      row: typeof o.row === "number" ? o.row : 0,
      hitId: typeof o.hitId === "number" ? o.hitId : undefined,
    };
  });
}

function callEquipPageScan(ctx: FlowContext, layout: "inventory8" | "archive7"): PageScanResult | null {
  const args: Record<string, unknown> = { kind: "equips", reuse_frame: true };
  if (layout === "archive7") args.layout = "archive7";
  try {
    const raw = ctx.callNative("fgo.collection-page-scan", JSON.stringify(args));
    if (!raw || typeof raw !== "object") return null;
    const o = raw as Record<string, unknown>;
    if (typeof o.found !== "boolean") return null;
    return {
      found: o.found,
      kind: typeof o.kind === "string" ? o.kind : undefined,
      error: typeof o.error === "string" ? o.error : undefined,
      origins: Array.isArray(o.origins) ? (o.origins as number[]) : [],
      hits: normHits(raw),
    };
  } catch (e) {
    ctx.log("warn", "礼装页面扫描调用失败: " + String(e));
    return null;
  }
}

function waitRegionSettled(ctx: FlowContext, region: Rect, maxTries = 4): boolean {
  for (let i = 0; i < maxTries; i++) {
    const snap = ctx.snapshot(region);
    ctx.sleep(200);
    if (!refreshOk(ctx)) return false;
    if (ctx.diffRatio(snap, region) < 0.015) return true;
  }
  return false;
}

function starRightFor(location: "held" | "archive"): number {
  return location === "held" ? HELD_STAR_RIGHT : ARCHIVE_STAR_RIGHT;
}

function colsFor(location: "held" | "archive"): readonly number[] {
  return location === "held" ? HELD_COLS : ARCHIVE_COLS;
}

function mlbDxFor(location: "held" | "archive"): number {
  return location === "held" ? HELD_MLB_DX : ARCHIVE_MLB_DX;
}

function nearestCol(cardLeftEst: number, cols: readonly number[], tolerance = 28): number | null {
  let best = -1;
  let bestD = 1e9;
  for (let i = 0; i < cols.length; i++) {
    const d = Math.abs(cols[i] - cardLeftEst);
    if (d < bestD) {
      bestD = d;
      best = i;
    }
  }
  return best >= 0 && bestD <= tolerance ? best : null;
}

// 所持与保管室的卡面尺寸不同：所持用 equip_ui 实拍星行，保管室沿用 archive/star* 面板模板行不通，
// 统一走所持星行模板，几何偏移按 location 区分（保管室值待实机校准）。
function starTemplateForRarity(rarity: number): { name: string; th: number } | null {
  if (rarity === 1) return { name: "equip_ui/stars1", th: STAR_TH.star1 };
  if (rarity === 2) return { name: "equip_ui/stars2", th: STAR_TH.star2 };
  if (rarity === 3) return { name: "equip_ui/stars3", th: STAR_TH.star3 };
  if (rarity === 4) return { name: "equip_ui/stars4", th: STAR_TH.star4 };
  if (rarity === 5) return { name: "equip_ui/stars5", th: STAR_TH.star5 };
  return null;
}

/// 未收录礼装卡面的感知签名：4×2 区域均色 → 色度+相对亮度量化。
/// 精确像素哈希会被滚动亚像素/新卡闪光扰动，导致同图副本拆成不同种类；本签名对亮度与
/// JPEG 噪声更稳，用于跨页按种归并（名称仍由详情页 OCR 回填）。
function artSignature(ctx: FlowContext, cardLeft: number, starY: number): string {
  // 采样卡面立绘中段（避开左下「新」角标与底部金色礼装名条）：只在金色名条/暗条上取色
  // 会让大量不同卡得到同一个 "5585…" 签名而被错误合并。
  const x0 = cardLeft + 46;
  const y0 = starY - 105;
  const cw = 17;
  const ch = 22;
  const cells: number[][] = [];
  let lumMean = 0;
  for (let gy = 0; gy < 2; gy++) {
    for (let gx = 0; gx < 4; gx++) {
      try {
        const c = ctx.avgColor({ x: x0 + gx * cw, y: y0 + gy * ch, w: cw, h: ch });
        const lum = (c.r + c.g + c.b) / 3;
        cells.push([c.r, c.g, c.b, lum]);
        lumMean += lum;
      } catch (e) {
        cells.push([0, 0, 0, 0]);
      }
    }
  }
  lumMean /= cells.length > 0 ? cells.length : 1;
  let fine = "";
  for (const [r, g, b, lum] of cells) {
    const sum = r + g + b + 1;
    const rf = Math.max(0, Math.min(15, Math.round((r / sum) * 15)));
    const gf = Math.max(0, Math.min(15, Math.round((g / sum) * 15)));
    const rel = lumMean > 0 ? lum / lumMean : 1;
    const lf = Math.max(0, Math.min(15, Math.round(rel * 8)));
    fine += rf.toString(16) + gf.toString(16) + lf.toString(16);
  }
  return fine;
}

function overlapRatio(a: RawStar, b: RawStar): number {
  const al = a.hit.x - a.hit.w / 2;
  const ar = a.hit.x + a.hit.w / 2;
  const bl = b.hit.x - b.hit.w / 2;
  const br = b.hit.x + b.hit.w / 2;
  const inter = Math.max(0, Math.min(ar, br) - Math.max(al, bl));
  const minW = Math.min(a.hit.w, b.hit.w);
  return minW > 0 ? inter / minW : 0;
}

function detectStarSlots(
  ctx: FlowContext,
  location: "held" | "archive",
  region: Rect,
  nativeOrigins: readonly number[] = [],
): StarSlot[] {
  const cols = colsFor(location);
  const starRight = starRightFor(location);
  // native 行原点 → 星级行 y；只在所持页已实测（origin + 259）。保管室待校准，暂不用。
  const bandYs: number[] = [];
  if (location === "held") {
    for (const oy of nativeOrigins) {
      const y = oy + 259;
      if (y >= region.y - 6 && y <= region.y + region.h + 6) bandYs.push(y);
    }
  }
  const inBand = (y: number): boolean => {
    if (bandYs.length === 0) return true;
    for (const by of bandYs) {
      if (Math.abs(y - by) <= 10) return true;
    }
    return false;
  };
  const raw: RawStar[] = [];

  // 3~5★：整行模板直接给出星级；按宽度降序后，较小模板在更大行内的子匹配会被吞掉。
  for (const rarity of [5, 4, 3, 2]) {
    const tpl = starTemplateForRarity(rarity);
    if (!tpl) continue;
    let hits: Hit[] = [];
    try {
      hits = ctx.matchAll(tpl.name, tpl.th, region, 64);
    } catch (e) {
      ctx.log("warn", "星级行模板失败 " + tpl.name + ": " + String(e));
    }
    for (const hit of hits) raw.push({ hit, rarity, template: tpl.name });
  }

  // 1★：单星模板会命中所有星级行，必须按列分 ROI 取（限 64 且避免跨列误配）。
  const single = starTemplateForRarity(1)!;
  for (let c = 0; c < cols.length; c++) {
    let hits: Hit[] = [];
    try {
      hits = ctx.matchAll(single.name, single.th, { x: cols[c] + 36, y: region.y, w: 96, h: region.h }, 64);
    } catch (e) {
      // ignore column failure; next column may succeed
    }
    for (const hit of hits) {
      if (inBand(hit.y)) raw.push({ hit, rarity: 1, template: single.name });
    }
  }

  // 去掉不贴近任何已知列右缘的命中（收藏星标/卡面金饰等）。
  const aligned: RawStar[] = [];
  for (const r of raw) {
    // 星级行始终右对齐到卡面右缘；放宽到 28px 会收进卡面内部的装饰星/满破菱形。
    const leftEst = r.hit.x + r.hit.w / 2 - starRight;
    const col = nearestCol(leftEst, cols, 6);
    if (col === null) continue;
    aligned.push(r);
  }

  // 宽模板优先；同 y 行内重叠/中心过近的更窄模板丢弃。
  aligned.sort((a, b) => b.hit.w - a.hit.w || b.hit.y - a.hit.y);
  const accepted: RawStar[] = [];
  for (const r of aligned) {
    if (r.rarity === 1) continue; // 1★ 留到后面按列/行聚类
    let covered = false;
    for (const a of accepted) {
      if (Math.abs(r.hit.y - a.hit.y) <= 7) {
        const ov = overlapRatio(a, r);
        if (ov >= 0.35 || Math.abs(r.hit.x - a.hit.x) <= Math.min(a.hit.w, r.hit.w) * 0.6) {
          covered = true;
          break;
        }
      }
    }
    if (!covered) accepted.push(r);
  }

  // 1★ 单星剩余：被 2~5★ 行覆盖的丢弃；剩下的相邻两星若同列同高则合并为 2★。
  const singles: RawStar[] = [];
  for (const r of aligned) {
    if (r.rarity !== 1) continue;
    let covered = false;
    for (const a of accepted) {
      const al = a.hit.x - a.hit.w / 2 - 8;
      const ar = a.hit.x + a.hit.w / 2 + 8;
      if (Math.abs(r.hit.y - a.hit.y) <= 7 && r.hit.x >= al && r.hit.x <= ar) {
        covered = true;
        break;
      }
    }
    if (!covered) singles.push(r);
  }

  singles.sort((a, b) => {
    const ca = nearestCol(a.hit.x + a.hit.w / 2 - starRight, cols, 28) ?? -1;
    const cb = nearestCol(b.hit.x + b.hit.w / 2 - starRight, cols, 28) ?? -1;
    return ca - cb || a.hit.y - b.hit.y || a.hit.x - b.hit.x;
  });
  const used = new Set<number>();
  for (let i = 0; i < singles.length; i++) {
    if (used.has(i)) continue;
    const a = singles[i];
    const colA = nearestCol(a.hit.x + a.hit.w / 2 - starRight, cols, 28);
    if (colA === null) continue;
    const group: RawStar[] = [a];
    used.add(i);
    for (let j = i + 1; j < singles.length; j++) {
      if (used.has(j)) continue;
      const b = singles[j];
      const colB = nearestCol(b.hit.x + b.hit.w / 2 - starRight, cols, 28);
      if (colB !== colA) break;
      if (Math.abs(a.hit.y - b.hit.y) <= 6 && Math.abs(a.hit.x - b.hit.x) <= 22) {
        group.push(b);
        used.add(j);
        break;
      }
    }
    const rarity = Math.min(5, Math.max(1, group.length));
    let sx = 0;
    let sy = 0;
    let score = 1;
    for (const g of group) {
      sx += g.hit.x;
      sy += g.hit.y;
      score = Math.min(score, g.hit.score);
    }
    accepted.push({
      hit: {
        id: 0,
        name: starTemplateForRarity(rarity)?.name ?? "",
        score,
        x: sx / group.length,
        y: sy / group.length,
        w: Math.max(...group.map((g) => g.hit.w)),
        h: Math.max(...group.map((g) => g.hit.h)),
      },
      rarity,
      template: starTemplateForRarity(rarity)?.name ?? "",
    });
  }

  // 转成 StarSlot：列号、卡片左缘与卡面中心 y。
  const slots: StarSlot[] = [];
  for (const r of accepted) {
    const leftEst = r.hit.x + r.hit.w / 2 - starRight;
    const col = nearestCol(leftEst, cols, 6);
    if (col === null) continue;
    slots.push({
      cardLeft: cols[col],
      col,
      starY: r.hit.y,
      starX: r.hit.x,
      rarity: r.rarity,
      score: r.hit.score ?? 0,
      template: r.template,
    });
  }
  // 同一列 + 同一行只保留一个；满破菱形行可能被星行模板误配（在真星行上方约 16px），
  // 因此同列纵向 22px 内优先保留更靠下的命中（真星级行在卡面底部）。
  const dedup: StarSlot[] = [];
  for (const s of slots) {
    let cov = -1;
    for (let i = 0; i < dedup.length; i++) {
      const d = dedup[i];
      if (d.col === s.col && Math.abs(d.starY - s.starY) <= 22) {
        cov = i;
        break;
      }
    }
    if (cov >= 0) {
      if (s.starY > dedup[cov].starY) dedup[cov] = s;
      continue;
    }
    dedup.push(s);
  }
  return dedup;
}

function inRect(centerX: number, centerY: number, halfW: number, halfH: number, rect: Rect): boolean {
  return (
    centerX - halfW >= rect.x &&
    centerX + halfW <= rect.x + rect.w &&
    centerY - halfH >= rect.y &&
    centerY + halfH <= rect.y + rect.h
  );
}

function nearHit(hits: readonly Hit[], cx: number, cy: number, tolX: number, tolY: number): Hit | null {
  let best: Hit | null = null;
  let bestD = 1e9;
  for (const h of hits) {
    const dx = Math.abs(h.x - cx);
    const dy = Math.abs(h.y - cy);
    if (dx <= tolX && dy <= tolY) {
      const d = dx + dy;
      if (d < bestD) {
        best = h;
        bestD = d;
      }
    }
  }
  return best;
}

interface StatusMatches {
  lock: Hit[];
  equ: Hit[];
  mlb: Hit[];
}

function frameStatusMatches(ctx: FlowContext, region: Rect, withEquipped: boolean): StatusMatches {
  const safeMatchAll = (name: string, th: number): Hit[] => {
    try {
      return ctx.matchAll(name, th, region, 64);
    } catch (e) {
      return [];
    }
  };
  return {
    lock: safeMatchAll("equip_ui/lock", LOCK_TH),
    equ: withEquipped ? safeMatchAll("equip_ui/equipped", EQUIP_TH) : [],
    mlb: [...safeMatchAll("equip_ui/mlb_row", MLB_TH), ...safeMatchAll("equip_ui/mlb_low", MLB_TH)],
  };
}

interface CardStatus {
  locked?: boolean;
  lockedKnown: boolean;
  equipped?: boolean;
  equippedKnown: boolean;
  mlb?: boolean;
  mlbKnown: boolean;
}

function statusForSlot(
  ctx: FlowContext,
  s: StarSlot,
  location: "held" | "archive",
  region: Rect,
  m: StatusMatches,
): CardStatus {
  const mlbDx = mlbDxFor(location);
  const lockC = { x: s.cardLeft, y: s.starY + STAR_Y_TO_LOCK };
  const equipC = { x: s.cardLeft + 62, y: s.starY + STAR_Y_TO_EQUIP };
  const mlbC = { x: s.cardLeft + mlbDx, y: s.starY + STAR_Y_TO_MLB };
  // 卡面左缘距 LIST_REGION 左边仅 13px：半宽取 11 避免首列锁标被判出界。
  const lockKnown = inRect(lockC.x, lockC.y, 11, 16, region);
  const locked = lockKnown ? nearHit(m.lock, lockC.x, lockC.y, 9, 12) !== null : undefined;
  const equipKnown = location === "held" && inRect(equipC.x, equipC.y, 32, 14, { ...region, h: Math.min(region.h, 720 - region.y) });
  const equipped = equipKnown ? nearHit(m.equ, equipC.x, equipC.y, 14, 10) !== null : undefined;
  const mlbKnown = inRect(mlbC.x, mlbC.y, 30, 9, region);
  const mlb = mlbKnown ? nearHit(m.mlb, mlbC.x, mlbC.y, 9, 9) !== null : undefined;
  return {
    locked,
    lockedKnown: lockKnown,
    equipped,
    equippedKnown: equipKnown,
    mlb,
    mlbKnown,
  };
}

interface BuildHitOptions {
  location: "held" | "archive";
  category: "real" | "exp";
  hasNative: boolean;
  region: Rect;
  unknownNames: Map<string, string>;
  sigBank: SignatureBank;
}

interface ResolveOptions {
  region: Rect;
  unknownNames: Map<string, string>;
  tapBudget: TapBudget;
}

interface BuiltFrame {
  hits: PageHitInfo[];
  unmatchedNative: number;
  fingerprintMiss: number;
  partialSkipped: number;
}

function buildFrameHits(
  ctx: FlowContext,
  slots: StarSlot[],
  nativeHits: PageHitInfo[],
  opts: BuildHitOptions,
): BuiltFrame {
  const { location, category } = opts;
  const statusMatches = frameStatusMatches(ctx, opts.region, location === "held");
  const out: PageHitInfo[] = [];
  const rowPitch = location === "held" ? HELD_PITCH : ARCHIVE_PITCH;
  const minStarY = slots.length > 0 ? Math.min(...slots.map((s) => s.starY)) : 0;
  let unmatchedNative = 0;
  let fingerprintMiss = 0;
  let partialSkipped = 0;

  const matchedNative = new Set<PageHitInfo>();
  const nativeToStarDy = 58;
  for (const s of slots) {
    let native: PageHitInfo | null = null;
    let bestD = 1e9;
    if (opts.hasNative) {
      for (const h of nativeHits) {
        // 一个 native 命中只能对应一个卡槽：低星礼装命中少时，绝不把同列其它行的卡
        // 全都继承成同一个图鉴 ID。
        if (h.col !== s.col || matchedNative.has(h)) continue;
        const d = Math.abs(h.cy + nativeToStarDy - s.starY);
        if (d <= 22 && d < bestD) {
          bestD = d;
          native = h;
        }
      }
    }
    const status = statusForSlot(ctx, s, location, opts.region, statusMatches);
    let rowHint = Math.max(0, Math.min(3, Math.round((s.starY - minStarY) / rowPitch)));
    let id: string;
    let name = "";
    let rarity = s.rarity;
    let collectionNo = 0;
    let score = s.score;
    let template = s.template;
    let unknownArt = false;
    let fingerprint = "";

    if (native) {
      matchedNative.add(native);
      id = native.id;
      name = native.name ?? "";
      if (native.rarity && native.rarity !== s.rarity) {
        ctx.log("debug", "礼装星级行与图鉴不一致: id=" + native.id + " 图鉴=" + native.rarity + " 星级行=" + s.rarity);
      }
      if (native.rarity) rarity = native.rarity;
      if (typeof native.row === "number" && native.row >= 0) rowHint = native.row;
      collectionNo = native.collectionNo ?? 0;
      score = native.score ?? score;
      template = native.template ?? template;
    } else if (category === "exp") {
      // 经验值礼装不按图鉴身份，按星级计数；指纹只用于同一实例跨帧去重。
      id = "exp_r" + s.rarity;
      unknownArt = true;
    } else {
      const artRoi: Rect = { x: s.cardLeft + 20, y: s.starY - 64, w: 96, h: 34 };
      if (!inRect(artRoi.x + artRoi.w / 2, artRoi.y + artRoi.h / 2, artRoi.w / 2, artRoi.h / 2, FULL)) {
        partialSkipped++;
        continue;
      }
      fingerprint = artSignature(ctx, s.cardLeft, s.starY);
      if (!fingerprint) {
        fingerprintMiss++;
        continue;
      }
      id = opts.sigBank.match(s.rarity, fingerprint);
      unknownArt = true;
      name = opts.unknownNames.get(id) ?? "";
    }

    const hit: PageHitInfo = {
      id,
      name,
      rarity,
      collectionNo,
      score,
      template,
      cx: s.cardLeft + 62,
      cy: s.starY,
      col: s.col,
      row: rowHint,
      rowHint,
      unknownArt,
      fingerprint,
      locked: status.locked,
      lockedKnown: status.lockedKnown,
      equipped: status.equipped,
      equippedKnown: status.equippedKnown,
      mlb: status.mlb,
      mlbKnown: status.mlbKnown,
    };
    out.push(hit);
  }

  // native 命中未配到星级行（通常是视图边缘裁切）：按几何估算加入，稍后跨帧合并状态。
  if (opts.hasNative) {
    for (const h of nativeHits) {
      if (matchedNative.has(h)) continue;
      if (h.col < 0 || h.col >= colsFor(location).length) {
        unmatchedNative++;
        continue;
      }
      const col = h.col;
      const starY = h.cy + nativeToStarDy;
      let dup = false;
      for (const o of out) {
        if (o.col === col && Math.abs(o.cy - starY) <= 60) {
          dup = true;
          break;
        }
      }
      if (dup) continue;
      out.push({
        id: h.id,
        name: h.name ?? "",
        rarity: h.rarity ?? 0,
        collectionNo: h.collectionNo ?? 0,
        score: h.score ?? 0,
        template: h.template ?? "",
        cx: colsFor(location)[col] + 62,
        cy: starY,
        col,
        row: h.row ?? 0,
        rowHint: h.row ?? 0,
        unknownArt: false,
        lockedKnown: false,
        equippedKnown: false,
        mlbKnown: false,
      });
      unmatchedNative++;
    }
  }
  return { hits: out, unmatchedNative, fingerprintMiss, partialSkipped };
}

function readDetailName(ctx: FlowContext): string {
  const clean = (s: string): string => s.replace(/概念礼装/g, "").replace(/^\s+|\s+$/g, "");
  // 详情页标题区：右上大号白字；ocrLines 可排除左侧浅色横线的误读。
  for (const roi of [
    // 部分长标题从 x≈420 起排，x=590 会截掉开头（"Fate/…"、"「FGO…"），左移到 340。
    { x: 340, y: 4, w: 920, h: 72 },
    { x: 590, y: 4, w: 680, h: 72 },
    { x: 820, y: 4, w: 450, h: 66 },
  ] as Rect[]) {
    try {
      const lines: OcrLine[] = ctx.ocrLines(roi);
      let txt = "";
      for (const l of lines) {
        if (!l.text) continue;
        if (l.y < 62 && l.h >= 10) txt += l.text.trim();
      }
      txt = clean(txt);
      if (txt.length > 0) return txt;
    } catch (e) {
      // next roi
    }
  }
  for (const roi of [
    { x: 980, y: 4, w: 290, h: 60 },
    { x: 1050, y: 4, w: 220, h: 60 },
  ] as Rect[]) {
    try {
      const txt = clean(ctx.ocr(roi));
      if (txt.length > 0) return txt;
    } catch (e) {
      // next
    }
  }
  return "";
}

function closeDetail(ctx: FlowContext, guard: () => boolean): boolean {
  const closeRoi: Rect = { x: 0, y: 0, w: 220, h: 90 };
  for (let i = 0; i < 4; i++) {
    if (!refreshOk(ctx)) return false;
    const closeHit = ctx.match("close", 0.03, closeRoi);
    if (closeHit) {
      ctx.tapHit(closeHit);
    } else {
      ctx.tapRoi({ x: 0, y: 8, w: 100, h: 64 });
    }
    ctx.sleep(650);
    if (!refreshOk(ctx)) return false;
    if (guard() && ctx.match("equip_ui/detail_ability", DETAIL_TH, DETAIL_ABILITY_ROI) === null) return true;
  }
  return false;
}

function tryResolveUnknown(
  ctx: FlowContext,
  u: PageHitInfo,
  opts: ResolveOptions,
  guard: () => boolean,
): boolean {
  if (opts.tapBudget.used >= opts.tapBudget.max) return false;
  const tapX = u.cx;
  const tapY = u.cy - 55;
  if (tapY < opts.region.y + 20 || tapY > 720 - 20 || tapX < 20 || tapX > 1260) return false;
  // 点击目标为已识别星行推导出的卡面中心；锁定图标在卡面左缘（水平相距 62px），不会误触。
  ctx.tapRoi({ x: tapX - 18, y: tapY - 18, w: 36, h: 36 });
  let detailOpen = false;
  for (let attempt = 0; attempt < 2 && !detailOpen; attempt++) {
    if (attempt > 0) {
      // 底部半行卡第一次点偏时，改点卡面上半部再试一次。
      const retryY = Math.max(opts.region.y + 20, tapY - 30);
      ctx.tapRoi({ x: tapX - 18, y: retryY - 18, w: 36, h: 36 });
    }
    for (let i = 0; i < 4; i++) {
      ctx.sleep(260);
      if (!refreshOk(ctx)) return false;
      if (ctx.match("equip_ui/detail_ability", DETAIL_TH, DETAIL_ABILITY_ROI) !== null) {
        detailOpen = true;
        break;
      }
    }
  }
  if (!detailOpen) {
    ctx.log("warn", "未收录礼装详情页未打开，跳过名称识别: " + u.id);
    return false;
  }
  opts.tapBudget.used++;
  const name = readDetailName(ctx);
  if (name) {
    opts.unknownNames.set(u.id, name);
    ctx.log("info", "未收录礼装名称识别: " + u.id + " => " + name + "（" + (u.rarity ?? 0) + "★）");
  } else {
    // 空串作为「已尝试」哨兵：避免同一未知卡面每帧重复开详情耗预算。
    opts.unknownNames.set(u.id, "");
    ctx.log("warn", "未收录礼装详情页 OCR 名称为空: " + u.id);
  }
  if (!closeDetail(ctx, guard)) {
    throw new Error("未收录礼装详情页关闭失败");
  }
  return name.length > 0;
}

function ensureTopCustom(
  ctx: FlowContext,
  opts: ScrollOptions,
  region: Rect,
  guard: () => boolean,
): boolean {
  if (!refreshOk(ctx)) return false;
  if (isScrollbarAtTop(ctx, opts)) return guard();
  for (let i = 0; i < 3; i++) {
    const r = scrollToTop(ctx, { ...opts, shouldContinue: guard });
    if (r === "left_page") return false;
    if (r === "reached") return guard();
    ctx.sleep(250);
    if (!refreshOk(ctx)) return false;
    if (isScrollbarAtTop(ctx, opts)) return guard();
  }
  ctx.log("warn", "列表滚动条回顶未确认，回退有限内容滑动");
  let still = 0;
  for (let i = 0; i < 30; i++) {
    if (ctx.cancelled()) return false;
    if (!refreshOk(ctx) || !guard()) return false;
    if (isScrollbarAtTop(ctx, opts)) return true;
    const before = ctx.snapshot(region);
    swipeRect(ctx, region, 0.18, 0.82, 400);
    ctx.sleep(550);
    if (!refreshOk(ctx)) return false;
    if (isRegionStill(ctx, before, region, 0.01)) {
      still++;
      if (still >= 2) break;
    } else still = 0;
  }
  return guard();
}

function swipeDown(ctx: FlowContext, swipeX: number): void {
  ctx.swipe(swipeX / 1280, SCAN_SWIPE.y1 / 720, swipeX / 1280, SCAN_SWIPE.y2 / 720, SCAN_SWIPE.ms, SCAN_SWIPE.holdMs);
}

function thumbNearBottom(ctx: FlowContext, location: "held" | "archive"): boolean {
  return isScrollbarAtBottom(ctx, location === "held" ? HELD_SCROLL_OPTS : ARCHIVE_SCROLL_OPTS);
}

function scanCategory(
  ctx: FlowContext,
  o: {
    location: "held" | "archive";
    category: "real" | "exp";
    layout: "inventory8" | "archive7";
    region: Rect;
    maxPages: number;
    resolveUnknown: boolean;
    unknownNames: Map<string, string>;
    tapBudget: TapBudget;
  },
): CategoryResult {
  const cols = colsFor(o.location);
  const counter = new InstanceCounter(
    o.location + "_" + o.category,
    o.location === "held" ? HELD_PITCH : ARCHIVE_PITCH,
    true,
  );
  const sigBank = new SignatureBank();
  const label = "[" + o.location + "/" + o.category + "] ";
  const guard =
    o.location === "held"
      ? () => smallIconsVisible(ctx) && !filterModalOpen(ctx)
      : () => archiveTitleVisible(ctx) && !filterModalOpen(ctx);
  const entries: PageHitInfo[] = [];
  const warnings: string[] = [];
  let pages = 0;
  let stillStreak = 0;
  let nullStreak = 0;
  let zeroAddedStreak = 0;
  let positiveZeroStreak = 0;
  let firstPageHits = 0;
  let fingerprintMiss = 0;
  let partialSkipped = 0;
  let unmatchedNative = 0;
  let duplicateShifts = 0;
  let failed = false;
  const useNative = o.category === "real";
  // 经验值礼装不按图鉴身份，但仍调用 native 扫描取行相位 origins 供跨页滚动量估计；
  // hits 只对 real 生效，避免经验卡误配真礼装模板。
  const pageScanAllCategories = true;
  const firstPageZeroOk = o.location === "archive";

  while (pages < o.maxPages && !ctx.cancelled()) {
    if (!refreshOk(ctx)) {
      failed = true;
      break;
    }
    if (!guard()) {
      ctx.log("warn", label + "页面守卫丢失，停止该段");
      warnings.push("页面守卫丢失（" + o.location + "/" + o.category + "）");
      failed = true;
      break;
    }
    const settled = waitRegionSettled(ctx, o.region, 4);
    if (!settled) {
      // 画面不稳也继续取当前帧；若识别为空，下面重试。
    }
    const page = pageScanAllCategories ? callEquipPageScan(ctx, o.layout) : null;
    const nativeHits = page && page.found && useNative ? (page.hits ?? []) : [];
    if (useNative && !page) {
      ctx.log("warn", label + "native 礼装页扫描失败，当前页只做卡面指纹与状态");
    }
    const slots = detectStarSlots(ctx, o.location, o.region, page?.origins ?? []);
    if (slots.length === 0) {
      nullStreak++;
      if (pages === 0 && nullStreak >= 3) {
        if (firstPageZeroOk) {
          ctx.log("info", label + "首屏零卡（筛选段为空）");
          return {
            location: o.location, category: o.category, complete: true, pages: 0, entries: [],
            fingerprintMiss, partialSkipped, unmatchedNative, duplicateShifts, warnings,
          };
        }
        ctx.log("warn", label + "首屏零命中（筛选或布局异常），停该段");
        warnings.push("首屏零命中");
        failed = true;
        break;
      }
      if (nullStreak >= 6) {
        warnings.push("连续 6 帧未识别到礼装星行");
        failed = true;
        break;
      }
      ctx.sleep(600);
      continue;
    }
    nullStreak = 0;
    const built = buildFrameHits(ctx, slots, nativeHits, {
      location: o.location,
      category: o.category,
      hasNative: useNative,
      region: o.region,
      unknownNames: o.unknownNames,
      sigBank,
    });
    fingerprintMiss += built.fingerprintMiss;
    partialSkipped += built.partialSkipped;
    unmatch: {
      if (!built.unmatchedNative) break unmatch;
      if (built.unmatchedNative > 0) unmatchedNative += built.unmatchedNative;
    }
    if (pages === 0) {
      firstPageHits = built.hits.length;
      if (firstPageHits === 0 && !firstPageZeroOk) {
        warnings.push("首屏零卡");
        failed = true;
        break;
      }
    }
    const added = counter.addFrame(built.hits, page?.origins ?? []);
    if (added === 0) zeroAddedStreak++;
    else zeroAddedStreak = 0;
    if (added === 0 && built.hits.length > 0) positiveZeroStreak++;
    else if (added > 0 || built.hits.length === 0) positiveZeroStreak = 0;
    pages++;
    let thumbTopY = -1;
    let thumbBotY = -1;
    if (o.location === "held") {
      try {
        const tt = ctx.match("scrollbar/thumb_top", 0.03, HELD_SCROLL_OPTS.trackRoi);
        const tb = ctx.match("scrollbar/thumb_bottom", 0.03, HELD_SCROLL_OPTS.trackRoi);
        if (tt) thumbTopY = Math.round(tt.y);
        if (tb) thumbBotY = Math.round(tb.y);
      } catch (e) {
        // ignore
      }
    }
    ctx.log(
      "info",
      label + "page=" + pages + " slots=" + slots.length + " hits=" + built.hits.length +
        " native=" + nativeHits.length + " origins=" + JSON.stringify(page?.origins ?? []) +
        " thumb=" + thumbTopY + "/" + thumbBotY +
        " added=" + added + " total=" + counter.total +
        " scrollY=" + Math.round(counter.scrollY),
    );

    // 当前帧的未收录卡：同 id 每帧最多只点一次；首现位于裁切行时下一帧会换到完整卡再重试。
    const triedIds = new Set<string>();
    for (const u of built.hits) {
      if (o.category !== "real" || !u.unknownArt) continue;
      if (o.tapBudget.used >= o.tapBudget.max) break;
      if (o.unknownNames.has(u.id) || triedIds.has(u.id)) continue;
      const tapY = u.cy - 55;
      if (tapY < o.region.y + 20 || tapY > 700 || u.cx < 20 || u.cx > 1260) continue;
      triedIds.add(u.id);
      try {
        if (!tryResolveUnknown(ctx, u, {
          region: o.region,
          unknownNames: o.unknownNames,
          tapBudget: o.tapBudget,
        }, guard)) {
          // 名称识别失败不改变清单；继续扫描。
        }
      } catch (e) {
        ctx.log("warn", label + "未收录礼装识别异常: " + String(e));
        warnings.push("未收录礼装详情识别异常: " + String(e));
        try {
          closeDetail(ctx, guard);
        } catch (e2) {
          throw e2;
        }
      }
    }

    if (!refreshOk(ctx)) {
      failed = true;
      break;
    }
    const before = ctx.snapshot(o.region);
    swipeDown(ctx, o.location === "held" ? 640 : 550);
    ctx.sleep(SCAN_SWIPE.sleepMs);
    if (!refreshOk(ctx)) {
      failed = true;
      break;
    }
    if (isRegionStill(ctx, before, o.region, 0.012)) stillStreak++;
    else stillStreak = 0;
    const atBottom = thumbNearBottom(ctx, o.location);
    if (stillStreak >= 2 || positiveZeroStreak >= 3 || (atBottom && zeroAddedStreak >= 2)) {
      return {
        location: o.location, category: o.category, complete: true, pages, entries: counter.allEntries(),
        fingerprintMiss, partialSkipped, unmatchedNative, duplicateShifts, warnings,
      };
    }
    if (zeroAddedStreak >= 4 && stillStreak === 0) {
      ctx.log("warn", label + "连续 4 页零新增且画面仍在滚动（识别异常）");
      warnings.push("连续 4 页零新增且画面仍在滚动");
      failed = true;
      break;
    }
    if (pages >= o.maxPages) break;
  }
  if (!failed && pages >= o.maxPages) {
    warnings.push("达到 max_pages 上限");
    failed = true;
  }
  return {
    location: o.location, category: o.category, complete: !failed, pages, entries: counter.allEntries(),
    fingerprintMiss, partialSkipped, unmatchedNative, duplicateShifts, warnings,
  };
}

interface KindRow {
  id: string;
  name: string;
  rarity: number;
  copies: number;
  unknownArt: boolean;
  matchedTemplate: string;
  score: number;
  locked: number;
  unlocked: number;
  lockUnknown: number;
  equipped: number;
  unequipped: number;
  equipUnknown: number;
  mlb: number;
  notMlb: number;
  mlbUnknown: number;
  conflicts: number;
}

interface CategorySummary {
  location: "held" | "archive";
  category: "real" | "exp";
  complete: boolean;
  pages: number;
  copies: number;
  kinds: number;
  locked: number;
  unlocked: number;
  lockUnknown: number;
  equipped: number;
  unequipped: number;
  equipUnknown: number;
  mlb: number;
  notMlb: number;
  mlbUnknown: number;
  conflicts: number;
  unknownKinds: number;
  fingerprintMiss: number;
  partialSkipped: number;
  unmatchedNative: number;
  warnings: string[];
  kindsList: KindRow[];
  /** 全量去重实例（排障/逐卡核对用；JSON 审计包含）。 */
  instances: PageHitInfo[];
}

/// 空字符串不是 nullish：实例创建时未收录卡面 name=""，名称在详情 OCR 后写进
/// unknownNames，汇总时必须显式回落到该映射，否则会丢掉后补的名称。
function kindName(e: PageHitInfo, unknownNames: Map<string, string>): string {
  if (e.name && e.name.length > 0) return e.name;
  return e.unknownArt ? unknownNames.get(e.id) ?? "" : e.name ?? "";
}

function summarize(result: CategoryResult, unknownNames: Map<string, string>): CategorySummary {
  const byId = new Map<string, KindRow>();
  for (const e of result.entries) {
    if (e.id === "") continue;
    let row = byId.get(e.id);
    if (!row) {
      row = {
        id: e.id,
        name: kindName(e, unknownNames),
        rarity: e.rarity ?? 0,
        copies: 0,
        unknownArt: false,
        matchedTemplate: e.template ?? "",
        score: e.score ?? 0,
        locked: 0,
        unlocked: 0,
        lockUnknown: 0,
        equipped: 0,
        unequipped: 0,
        equipUnknown: 0,
        mlb: 0,
        notMlb: 0,
        mlbUnknown: 0,
        conflicts: 0,
      };
      byId.set(e.id, row);
    }
    row.copies++;
    if (e.unknownArt) row.unknownArt = true;
    if (!row.name) row.name = kindName(e, unknownNames);
    if (e.rarity && e.rarity > row.rarity) row.rarity = e.rarity;
    if (e.score && e.score > row.score) row.score = e.score;
    if (e.statusConflict) row.conflicts++;
    if (e.lockedKnown) {
      if (e.locked) row.locked++;
      else row.unlocked++;
    } else row.lockUnknown++;
    if (e.equippedKnown) {
      if (e.equipped) row.equipped++;
      else row.unequipped++;
    } else row.equipUnknown++;
    if (e.mlbKnown) {
      if (e.mlb) row.mlb++;
      else row.notMlb++;
    } else row.mlbUnknown++;
  }
  const kindsList = Array.from(byId.values()).sort((a, b) => {
    if (a.rarity !== b.rarity) return b.rarity - a.rarity;
    if (a.copies !== b.copies) return b.copies - a.copies;
    return a.name < b.name ? -1 : a.name > b.name ? 1 : a.id < b.id ? -1 : 1;
  });
  const sum = {
    locked: 0, unlocked: 0, lockUnknown: 0,
    equipped: 0, unequipped: 0, equipUnknown: 0,
    mlb: 0, notMlb: 0, mlbUnknown: 0, conflicts: 0,
    unknownKinds: 0,
  };
  for (const k of kindsList) {
    sum.locked += k.locked;
    sum.unlocked += k.unlocked;
    sum.lockUnknown += k.lockUnknown;
    sum.equipped += k.equipped;
    sum.unequipped += k.unequipped;
    sum.equipUnknown += k.equipUnknown;
    sum.mlb += k.mlb;
    sum.notMlb += k.notMlb;
    sum.mlbUnknown += k.mlbUnknown;
    sum.conflicts += k.conflicts;
    if (k.unknownArt) sum.unknownKinds++;
  }
  return {
    location: result.location,
    category: result.category,
    complete: result.complete,
    pages: result.pages,
    copies: result.entries.length,
    kinds: kindsList.length,
    locked: sum.locked,
    unlocked: sum.unlocked,
    lockUnknown: sum.lockUnknown,
    equipped: sum.equipped,
    unequipped: sum.unequipped,
    equipUnknown: sum.equipUnknown,
    mlb: sum.mlb,
    notMlb: sum.notMlb,
    mlbUnknown: sum.mlbUnknown,
    conflicts: sum.conflicts,
    unknownKinds: sum.unknownKinds,
    fingerprintMiss: result.fingerprintMiss,
    partialSkipped: result.partialSkipped,
    unmatchedNative: result.unmatchedNative,
    warnings: result.warnings,
    kindsList,
    instances: result.entries,
  };
}

function clampForMd(s: string): string {
  return s.replace(/\|/g, "/");
}

function nameForRow(k: KindRow, category: "real" | "exp"): string {
  const n = k.name.trim();
  if (n) return clampForMd(n);
  if (category === "exp") return "礼装经验卡（未辨种类）";
  return "未识别名称";
}

function idForRow(k: KindRow, category: "real" | "exp"): string {
  if (category === "exp") return "exp-" + k.rarity + "★";
  if (k.unknownArt) {
    const fp = k.id.replace(/^unk_\d+_/, "");
    return "未收录:" + (fp.length > 16 ? fp.slice(0, 16) : fp);
  }
  return k.id;
}

function renderChecklist(
  opts: ScanOptions,
  heldTab: { count: number; cap: number } | null,
  archiveTab: { count: number; cap: number } | null,
  summaries: CategorySummary[],
  notes: string[],
): string {
  const lines: string[] = [];
  const s = (loc: "held" | "archive", cat: "real" | "exp"): CategorySummary | undefined =>
    summaries.find((x) => x.location === loc && x.category === cat);
  lines.push("# 概念礼装盘点清单");
  lines.push("");
  const now = new Date().toISOString();
  lines.push("- 生成时间: " + now);
  lines.push("- 选项: scan_held=" + opts.scanHeld + " scan_archive=" + opts.scanArchive +
    " resolve_unknown=" + opts.resolveUnknown + " max_pages=" + opts.maxPages +
    " max_unknown_taps=" + opts.maxUnknownTaps);
  const heldR = s("held", "real");
  const heldE = s("held", "exp");
  const archR = s("archive", "real");
  const archE = s("archive", "exp");
  const heldSum = (heldR?.copies ?? 0) + (heldE?.copies ?? 0);
  const archSum = (archR?.copies ?? 0) + (archE?.copies ?? 0);
  if (heldTab) {
    lines.push("- 所持页签校验: " + heldSum + " / " + heldTab.count + "（真礼装 " + (heldR?.copies ?? 0) +
      " + 经验值礼装 " + (heldE?.copies ?? 0) + "）" + (heldSum === heldTab.count ? " ✅" : " ⚠️"));
  }
  if (archiveTab) {
    lines.push("- 保管室页签校验: " + archSum + " / " + archiveTab.count + "（真礼装 " + (archR?.copies ?? 0) +
      " + 经验值礼装 " + (archE?.copies ?? 0) + "）" + (archSum === archiveTab.count ? " ✅" : " ⚠️"));
  }
  lines.push("");
  lines.push("## 汇总");
  lines.push("");
  lines.push("| 区域 | 类别 | 份数 | 种数 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 | 装备中 | 未装备 | 装备未知 |");
  lines.push("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|");
  for (const x of summaries) {
    lines.push("| " + (x.location === "held" ? "所持" : "保管室") + " | " + (x.category === "real" ? "真礼装" : "礼装经验卡") +
      " | " + x.copies + " | " + x.kinds + " | " + x.mlb + " | " + x.notMlb + " | " + x.mlbUnknown +
      " | " + x.locked + " | " + x.unlocked + " | " + x.lockUnknown +
      " | " + (x.location === "held" ? x.equipped : "—") +
      " | " + (x.location === "held" ? x.unequipped : "—") +
      " | " + (x.location === "held" ? x.equipUnknown : "—") + " |");
  }
  lines.push("");
  lines.push("> 状态列格式为「是/否/?未知」；「满破」按卡面 4 个满破菱形图标命中判定。");
  lines.push("");

  const realHeld = heldR?.kindsList ?? [];
  if (realHeld.length > 0) {
    lines.push("## 所持真礼装（按星级/份数）");
    lines.push("");
    lines.push("| 图鉴ID | 名称 | 星级 | 份数 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 | 装备中 | 未装备 | 装备未知 |");
    lines.push("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|");
    for (const k of realHeld) {
      lines.push("| " + idForRow(k, "real") + " | " + nameForRow(k, "real") + " | " + k.rarity +
        " | " + k.copies + " | " + k.mlb + " | " + k.notMlb + " | " + k.mlbUnknown +
        " | " + k.locked + " | " + k.unlocked + " | " + k.lockUnknown +
        " | " + k.equipped + " | " + k.unequipped + " | " + k.equipUnknown + " |");
    }
    lines.push("");
  }

  const expHeld = heldE?.kindsList ?? [];
  if (expHeld.length > 0) {
    lines.push("## 所持礼装经验卡（按星级）");
    lines.push("");
    lines.push("| 星级 | 份数 | 种数/卡面组 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 | 装备中 | 未装备 | 装备未知 |");
    lines.push("|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|");
    const byR = new Map<number, { copies: number; kinds: number; mlb: number; not: number; mu: number; l: number; u: number; lu: number; e: number; ue: number; eu: number }>();
    for (const k of expHeld) {
      let r = byR.get(k.rarity);
      if (!r) { r = { copies: 0, kinds: 0, mlb: 0, not: 0, mu: 0, l: 0, u: 0, lu: 0, e: 0, ue: 0, eu: 0 }; byR.set(k.rarity, r); }
      r.copies += k.copies; r.kinds++;
      r.mlb += k.mlb; r.not += k.notMlb; r.mu += k.mlbUnknown;
      r.l += k.locked; r.u += k.unlocked; r.lu += k.lockUnknown;
      r.e += k.equipped; r.ue += k.unequipped; r.eu += k.equipUnknown;
    }
    for (const [rarity, r] of Array.from(byR.entries()).sort((a, b) => b[0] - a[0])) {
      lines.push("| " + rarity + "★ | " + r.copies + " | " + r.kinds + " | " + r.mlb + " | " + r.not + " | " + r.mu +
        " | " + r.l + " | " + r.u + " | " + r.lu + " | " + r.e + " | " + r.ue + " | " + r.eu + " |");
    }
    lines.push("");
  }

  const realArch = archR?.kindsList ?? [];
  if (realArch.length > 0) {
    lines.push("## 保管室真礼装");
    lines.push("");
    lines.push("| 图鉴ID | 名称 | 星级 | 份数 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 |");
    lines.push("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|");
    for (const k of realArch) {
      lines.push("| " + idForRow(k, "real") + " | " + nameForRow(k, "real") + " | " + k.rarity +
        " | " + k.copies + " | " + k.mlb + " | " + k.notMlb + " | " + k.mlbUnknown +
        " | " + k.locked + " | " + k.unlocked + " | " + k.lockUnknown + " |");
    }
    lines.push("");
  }
  if (archE && archE.copies > 0) {
    lines.push("## 保管室礼装经验卡");
    lines.push("");
    lines.push("- 份数: " + archE.copies + "；锁定/未锁定/未知: " + archE.locked + "/" + archE.unlocked + "/" + archE.lockUnknown + "；满破/未满破/未知: " + archE.mlb + "/" + archE.notMlb + "/" + archE.mlbUnknown);
    lines.push("");
  }

  lines.push("## 备注");
  lines.push("");
  for (const n of notes) lines.push("- " + n);
  lines.push("- 保管室礼装不显示「装备中」：在保管室内不可装备，清单按不适用处理。");
  lines.push("- 未收录在 EquipFaces 图鉴的礼装按卡面指纹分组；若详情页 OCR 名称为空，请在游戏中手动核对名称。");
  lines.push("");
  return lines.join("\n");
}

function runEquipScan(ctx: FlowContext): void {
  const rawOpts = ctx.options as Record<string, unknown>;
  const o: Record<string, unknown> =
    rawOpts && typeof rawOpts.opts === "object" && rawOpts.opts !== null ? (rawOpts.opts as Record<string, unknown>) : rawOpts;
  const opts: ScanOptions = {
    scanHeld: asBool(o.scan_held, true),
    scanArchive: asBool(o.scan_archive, true),
    resolveUnknown: asBool(o.resolve_unknown, true),
    maxPages: Math.max(1, asInt(o.max_pages, 400)),
    maxUnknownTaps: clamp(asInt(o.max_unknown_taps, 80), 0, 500),
  };
  const notes: string[] = [
    "只读盘点：未执行强化、变还、锁定/解除锁定或任何道具消耗。",
    "真礼装 = 种类筛选中除「经验值礼装」外的 7 类；星级/锁定/装备中/满破由卡面图标识别。",
  ];
  const unknownNames = new Map<string, string>();
  const tapBudget: TapBudget = { used: 0, max: opts.maxUnknownTaps };
  const summaries: CategorySummary[] = [];
  let heldTab: { count: number; cap: number } | null = null;
  let archiveTab: { count: number; cap: number } | null = null;
  let heldGuard = () => smallIconsVisible(ctx);
  let archiveGuard = () => archiveTitleVisible(ctx);

  try {
    if (!dismissFilterModal(ctx)) {
      notes.push("残留筛选面板关闭失败，本次不扫描（fail-closed）");
      ctx.log("error", "残留筛选面板关闭失败，本次不扫描");
      opts.scanHeld = false;
      opts.scanArchive = false;
    }
    if (opts.scanHeld) {
      if (!enterServantList(ctx)) {
        notes.push("进入灵基一览失败，所持礼装段未扫");
        ctx.log("error", "进入灵基一览失败，所持礼装未扫");
      } else if (!ensureFinestIcons(ctx)) {
        notes.push("所持礼装最密布局未确认");
        ctx.log("error", "所持礼装最密布局未确认");
      } else if (!switchToEquipPage(ctx)) {
        notes.push("切到概念礼装页签失败，所持礼装段未扫");
        ctx.log("error", "切到概念礼装页签失败，所持礼装未扫");
      } else {
        heldGuard = () => smallIconsVisible(ctx) && !filterModalOpen(ctx);
        heldTab = readTabCount(ctx, INV_TAB_COUNT_ROIS.equip);
        ctx.log("info", "所持礼装页签: " + (heldTab ? heldTab.count + "/" + heldTab.cap : "未读出"));

        const rf = applyEquipKindFilter(ctx, "real", "礼装盘点·所持真礼装");
        if (!rf.ok) {
          notes.push("所持真礼装筛选失败: " + rf.reason);
          ctx.log("error", "所持真礼装筛选失败: " + rf.reason);
          if (!dismissFilterModal(ctx)) notes.push("所持真礼装筛选后残留面板关闭失败");
        } else {
          const top = ensureTopCustom(ctx, HELD_SCROLL_OPTS, LIST_REGION, heldGuard);
          if (!top) {
            notes.push("所持真礼装列表回顶失败");
            ctx.log("warn", "所持真礼装列表回顶失败，继续尝试扫描");
          }
          const rr = scanCategory(ctx, {
            location: "held", category: "real", layout: "inventory8", region: LIST_REGION,
            maxPages: opts.maxPages, resolveUnknown: opts.resolveUnknown, unknownNames, tapBudget,
          });
          summaries.push(summarize(rr, unknownNames));
          ctx.log("info", "所持真礼装扫描: 份数=" + rr.entries.length + " 页=" + rr.pages +
            " 完整=" + rr.complete + " 指纹缺失=" + rr.fingerprintMiss +
            " 裁切跳过=" + rr.partialSkipped + " native未匹配=" + rr.unmatchedNative);
          for (const w of rr.warnings) notes.push("所持真礼装: " + w);
        }

        const ef = applyEquipKindFilter(ctx, "exp", "礼装盘点·所持经验值礼装");
        if (!ef.ok) {
          notes.push("所持经验值礼装筛选失败: " + ef.reason);
          ctx.log("error", "所持经验值礼装筛选失败: " + ef.reason);
          if (!dismissFilterModal(ctx)) notes.push("所持经验值礼装筛选后残留面板关闭失败");
        } else {
          const top = ensureTopCustom(ctx, HELD_SCROLL_OPTS, LIST_REGION, heldGuard);
          if (!top) {
            notes.push("所持经验值礼装列表回顶失败");
            ctx.log("warn", "所持经验值礼装列表回顶失败，继续尝试扫描");
          }
          const er = scanCategory(ctx, {
            location: "held", category: "exp", layout: "inventory8", region: LIST_REGION,
            maxPages: opts.maxPages, resolveUnknown: false, unknownNames, tapBudget,
          });
          summaries.push(summarize(er, unknownNames));
          ctx.log("info", "所持经验值礼装扫描: 份数=" + er.entries.length + " 页=" + er.pages +
            " 完整=" + er.complete + " 裁切跳过=" + er.partialSkipped);
          for (const w of er.warnings) notes.push("所持经验值礼装: " + w);
        }
        // 复位筛选，避免把经验值礼装筛选留给其他流程。
        try {
          const af = applyEquipKindFilter(ctx, "all", "礼装盘点·复位筛选");
          if (!af.ok) {
            notes.push("所持礼装筛选复位失败: " + af.reason);
            if (!dismissFilterModal(ctx)) notes.push("所持礼装复位后残留面板关闭失败");
          }
        } catch (e) {
          notes.push("所持礼装筛选复位异常: " + String(e));
          dismissFilterModal(ctx);
        }
      }
    }

    if (opts.scanArchive) {
      const nav = openArchive(ctx, { direction: "toHeld", label: "礼装盘点·保管室" });
      if (!nav.ok) {
        notes.push("保管室进入失败: " + nav.reason);
        ctx.log("warn", "保管室进入失败: " + nav.reason);
      } else {
        archiveGuard = () => archiveTitleVisible(ctx) && !filterModalOpen(ctx);
        ctx.tapRoi({ x: 269, y: 118, w: 46, h: 21 });
        ctx.sleep(1000);
        if (!refreshOk(ctx)) {
          notes.push("保管室礼装页切换后截图失败");
        } else {
          const equipTabColor = ctx.avgColor({ x: 202, y: 98, w: 168, h: 61 });
          const tabOk = equipTabColor.r > 140 && equipTabColor.r - equipTabColor.b > 35;
          if (!tabOk) notes.push("保管室礼装页签未确认选中");
          ctx.log("info", "保管室礼装页签选中=" + tabOk);
          if (!ensureFinestList(ctx)) notes.push("保管室礼装最密布局未确认");
          archiveTab = readTabCount(ctx, { x: 202, y: 126, w: 168, h: 32 });
          ctx.log("info", "保管室礼装页签: " + (archiveTab ? archiveTab.count + "/" + archiveTab.cap : "未读出"));
          const rf = applyEquipKindFilter(ctx, "real", "礼装盘点·保管室真礼装");
          if (!rf.ok) {
            notes.push("保管室真礼装筛选失败: " + rf.reason);
            ctx.log("error", "保管室真礼装筛选失败: " + rf.reason);
            if (!dismissFilterModal(ctx)) notes.push("保管室真礼装筛选后残留面板关闭失败");
          } else {
            const top = ensureTopCustom(ctx, ARCHIVE_SCROLL_OPTS, ARCHIVE_LIST_REGION, archiveGuard);
            if (!top) notes.push("保管室真礼装列表回顶失败");
            const rr = scanCategory(ctx, {
              location: "archive", category: "real", layout: "archive7", region: ARCHIVE_LIST_REGION,
              maxPages: opts.maxPages, resolveUnknown: opts.resolveUnknown, unknownNames, tapBudget,
            });
            summaries.push(summarize(rr, unknownNames));
            ctx.log("info", "保管室真礼装扫描: 份数=" + rr.entries.length + " 页=" + rr.pages +
              " 完整=" + rr.complete + " 指纹缺失=" + rr.fingerprintMiss +
              " 裁切跳过=" + rr.partialSkipped + " native未匹配=" + rr.unmatchedNative);
            for (const w of rr.warnings) notes.push("保管室真礼装: " + w);
          }
          const ef = applyEquipKindFilter(ctx, "exp", "礼装盘点·保管室经验值礼装");
          if (!ef.ok) {
            notes.push("保管室经验值礼装筛选失败: " + ef.reason);
            ctx.log("error", "保管室经验值礼装筛选失败: " + ef.reason);
            if (!dismissFilterModal(ctx)) notes.push("保管室经验值礼装筛选后残留面板关闭失败");
          } else {
            const top = ensureTopCustom(ctx, ARCHIVE_SCROLL_OPTS, ARCHIVE_LIST_REGION, archiveGuard);
            if (!top) notes.push("保管室经验值礼装列表回顶失败");
            const er = scanCategory(ctx, {
              location: "archive", category: "exp", layout: "archive7", region: ARCHIVE_LIST_REGION,
              maxPages: opts.maxPages, resolveUnknown: false, unknownNames, tapBudget,
            });
            summaries.push(summarize(er, unknownNames));
            ctx.log("info", "保管室经验值礼装扫描: 份数=" + er.entries.length + " 页=" + er.pages +
              " 完整=" + er.complete);
            for (const w of er.warnings) notes.push("保管室经验值礼装: " + w);
          }
          try {
            const af = applyEquipKindFilter(ctx, "all", "礼装盘点·保管室复位筛选");
            if (!af.ok) {
              notes.push("保管室筛选复位失败: " + af.reason);
              if (!dismissFilterModal(ctx)) notes.push("保管室复位后残留面板关闭失败");
            }
          } catch (e) {
            notes.push("保管室筛选复位异常: " + String(e));
            dismissFilterModal(ctx);
          }
        }
      }
    }
  } catch (e) {
    ctx.log("error", "礼装盘点流程异常: " + String(e));
    notes.push("流程异常: " + String(e));
  }

  // 校验、输出。
  const heldReal = summaries.find((x) => x.location === "held" && x.category === "real");
  const heldExp = summaries.find((x) => x.location === "held" && x.category === "exp");
  const archReal = summaries.find((x) => x.location === "archive" && x.category === "real");
  const archExp = summaries.find((x) => x.location === "archive" && x.category === "exp");
  const heldSum = (heldReal?.copies ?? 0) + (heldExp?.copies ?? 0);
  const archSum = (archReal?.copies ?? 0) + (archExp?.copies ?? 0);
  const heldOk = heldTab ? heldSum === heldTab.count : false;
  const archiveOk = archiveTab ? archSum === archiveTab.count : false;
  if (heldTab && !heldOk) notes.push("所持礼装校验和不一致: 扫描 " + heldSum + " vs 页签 " + heldTab.count);
  if (archiveTab && !archiveOk) notes.push("保管室礼装校验和不一致: 扫描 " + archSum + " vs 页签 " + archiveTab.count);
  const unknownResolved = Array.from(unknownNames.values()).filter((x) => x.length > 0).length;

  const audit = {
    schema_version: 1,
    kind: "equip_scan",
    generated_at_epoch: Math.floor(Date.now() / 1000),
    options: opts,
    scan_complete: {
      held_real: heldReal?.complete ?? false,
      held_exp: heldExp?.complete ?? false,
      archive_real: archReal?.complete ?? false,
      archive_exp: archExp?.complete ?? false,
      held_sum_ok: heldOk,
      archive_sum_ok: archiveOk,
    },
    checksums: {
      held_tab: heldTab?.count ?? null,
      held_cap: heldTab?.cap ?? null,
      held_real_copies: heldReal?.copies ?? 0,
      held_exp_copies: heldExp?.copies ?? 0,
      held_sum: heldSum,
      held_sum_ok: heldOk,
      archive_tab: archiveTab?.count ?? null,
      archive_cap: archiveTab?.cap ?? null,
      archive_real_copies: archReal?.copies ?? 0,
      archive_exp_copies: archExp?.copies ?? 0,
      archive_sum: archSum,
      archive_sum_ok: archiveOk,
      unknown_name_resolved: unknownResolved,
      unknown_taps_used: tapBudget.used,
    },
    held_real: heldReal ?? null,
    held_exp: heldExp ?? null,
    archive_real: archReal ?? null,
    archive_exp: archExp ?? null,
    notes,
  };
  let wroteAudit = false;
  try {
    ctx.writeData(AUDIT_FILE, JSON.stringify(audit));
    wroteAudit = true;
  } catch (e) {
    ctx.log("error", "equip_audit 写入失败: " + String(e));
    notes.push("equip_audit 写入失败: " + String(e));
  }
  let wroteChecklist = false;
  try {
    const md = renderChecklist(opts, heldTab, archiveTab, summaries, notes);
    ctx.writeData(CHECKLIST_FILE, md);
    wroteChecklist = true;
  } catch (e) {
    ctx.log("error", "equip_checklist 写入失败: " + String(e));
  }
  ctx.log(
    "info",
    "礼装盘点结束: 所持[页签=" + (heldTab?.count ?? "?") + " 真礼装=" + (heldReal?.copies ?? 0) +
      " 经验值=" + (heldExp?.copies ?? 0) + " 合计=" + heldSum + " 校验=" + heldOk +
      " 未收录种=" + ((heldReal?.unknownKinds ?? 0) + (archReal?.unknownKinds ?? 0)) + "] " +
      "保管室[页签=" + (archiveTab?.count ?? "?") + " 真礼装=" + (archReal?.copies ?? 0) +
      " 经验值=" + (archExp?.copies ?? 0) + " 合计=" + archSum + " 校验=" + archiveOk + "] " +
      "未收录名称识别=" + unknownResolved + "/" + unknownNames.size + " taps=" + tapBudget.used +
      " wrote=" + wroteAudit + "/" + wroteChecklist,
  );
  ctx.log("info", "礼装盘点产物: " + AUDIT_FILE + (wroteAudit ? " ✓" : " ✗") + " / " + CHECKLIST_FILE + (wroteChecklist ? " ✓" : " ✗"));

  // 回主界面，保留可用现场。
  try {
    if (smallIconsVisible(ctx)) closeServantList(ctx);
    for (let step = 0; step < 3; step++) {
      if (!refreshOk(ctx)) break;
      const closeHit = ctx.match("stock/select_close", 0.01, { x: 0, y: 0, w: 220, h: 90 });
      if (!closeHit) break;
      ctx.tapHit(closeHit);
      ctx.sleep(800);
    }
    returnToMain(ctx, { maxSteps: 6, stepSleepMs: 900, refresh: () => refreshOk(ctx) });
  } catch (e) {
    // 回主界面失败不影响盘点结果。
  }
}

export function run(ctx: FlowContext): void {
  runEquipScan(ctx);
}
