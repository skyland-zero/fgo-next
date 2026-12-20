import type { FlowContext, Hit, Rect } from "../../types/fgo";
import { isMainInterface } from "./screen";

// 自由关卡列表「默认选当前可视最上方完整行」共享选择器（禁止滑动列表）。
// 识别证据：静态模板 map/quest_enter.png（「任务进行度 >> ∞」，实拍正样本 0.000002~0.0218）。
// 模板在卡片中的实测几何（debug/mcp/{nf-node-selected,after-quicklink}.jpg，1280x720）：
//   - 模板尺寸 115x60，命中中心约在卡片顶部下方 99px、卡片底部上方 42px；
//   - 卡片列表可视区约 y=88..650（避开顶部标题栏与底部主界面/菜单遮挡）。
// 只用当前帧 matchAll：完整可见且连续两帧命中坐标稳定才返回可 tapHit 的命中；
// 视口内仅有裁切行 / 布局未稳定 / 模板缺失一律 fail-closed，不滚动、不翻页、不猜坐标。

export const QUEST_LIST_TEMPLATE = "map/quest_enter";
export const QUEST_LIST_THRESHOLD = 0.04;
export const QUEST_LIST_ROI: Rect = { x: 600, y: 88, w: 640, h: 562 };
export const QUEST_LIST_VIEWPORT: Rect = QUEST_LIST_ROI;

export const QUEST_ROW = {
  topOffset: 99,
  bottomOffset: 42,
  dedupeDy: 48,
  stablePx: 12,
} as const;

export interface QuestListHitLike {
  readonly x: number;
  readonly y: number;
  readonly score: number;
}

export function questRowBounds(centerY: number): { top: number; bottom: number } {
  return {
    top: centerY - QUEST_ROW.topOffset,
    bottom: centerY + QUEST_ROW.bottomOffset,
  };
}

export function isCompleteVisibleQuestRow(
  hit: QuestListHitLike,
  viewport: Rect = QUEST_LIST_VIEWPORT,
): boolean {
  const bounds = questRowBounds(hit.y);
  return (
    bounds.top >= viewport.y &&
    bounds.bottom <= viewport.y + viewport.h &&
    hit.x >= viewport.x &&
    hit.x <= viewport.x + viewport.w
  );
}

/** 纯选择：先过滤完整可见行，按 y 从上到下排序并合并同一行重复命中，返回最上方一行。 */
export function pickTopmostCompleteQuestRow<T extends QuestListHitLike>(
  hits: readonly T[],
  viewport: Rect = QUEST_LIST_VIEWPORT,
): T | null {
  const complete = hits.filter((h) => isCompleteVisibleQuestRow(h, viewport));
  if (complete.length === 0) return null;
  complete.sort((a, b) => a.y - b.y || a.score - b.score);
  const rows: T[] = [];
  for (const h of complete) {
    const last = rows[rows.length - 1];
    if (last && Math.abs(h.y - last.y) < QUEST_ROW.dedupeDy) {
      if (h.score < last.score) rows[rows.length - 1] = h;
      continue;
    }
    rows.push(h);
  }
  return rows[0] ?? null;
}

export interface QuestListScanResult {
  readonly status: "none" | "ready" | "clipped" | "error";
  readonly hit: Hit | null;
  readonly total: number;
  readonly reason?: string;
}

/** 扫描当前帧：none=不在关卡列表；ready=有可点最上方完整行；clipped=有命中但均被视口裁切。 */
export function scanQuestList(ctx: FlowContext): QuestListScanResult {
  try {
    const hits = ctx.matchAll(QUEST_LIST_TEMPLATE, QUEST_LIST_THRESHOLD, QUEST_LIST_ROI, 16);
    if (hits.length === 0) return { status: "none", hit: null, total: 0 };
    if (isMainInterface(ctx)) return { status: "none", hit: null, total: 0 };
    const top = pickTopmostCompleteQuestRow(hits);
    if (!top) return { status: "clipped", hit: null, total: hits.length };
    return { status: "ready", hit: top, total: hits.length };
  } catch (err) {
    return {
      status: "error",
      hit: null,
      total: 0,
      reason: err instanceof Error ? err.message : String(err),
    };
  }
}

/** 当前帧是否在自由关卡列表（含只有裁切行的状态；供结算识别 done page）。 */
export function isOnQuestList(ctx: FlowContext): boolean {
  const scan = scanQuestList(ctx);
  return scan.status === "ready" || scan.status === "clipped";
}

export interface SelectQuestRowOptions {
  readonly attempts?: number;
  readonly intervalMs?: number;
}

export type QuestRowSelectResult =
  | { readonly status: "selected"; readonly hit: Hit; readonly total: number }
  | { readonly status: "none"; readonly hit: null; readonly total: 0 }
  | { readonly status: "clipped"; readonly hit: null; readonly total: number }
  | { readonly status: "unstable"; readonly hit: null; readonly total: number; readonly reason?: string }
  | { readonly status: "error"; readonly hit: null; readonly total: 0; readonly reason?: string }
  | { readonly status: "cancelled"; readonly hit: null; readonly total: number };

/**
 * 连续多帧扫描并选当前可视最上方完整行；返回的 Hit 绑定最新帧，可直接 tapHit。
 * 出现 none 立即返回（不在列表）；命中行或布局不稳定则重试至 attempts 后 fail-closed。
 */
export function selectTopmostVisibleQuest(
  ctx: FlowContext,
  opts?: SelectQuestRowOptions,
): QuestRowSelectResult {
  const attempts = Math.max(1, Math.trunc(opts?.attempts ?? 3));
  const intervalMs = Math.max(0, Math.trunc(opts?.intervalMs ?? 120));
  let lastReady: Hit | null = null;
  let lastStatus: "none" | "ready" | "clipped" | "error" = "none";
  let lastTotal = 0;
  let lastReason: string | undefined;

  for (let i = 0; i < attempts; i++) {
    if (ctx.cancelled()) return { status: "cancelled", hit: null, total: lastTotal };
    try {
      ctx.refresh();
    } catch (err) {
      return {
        status: "error",
        hit: null,
        total: 0,
        reason: err instanceof Error ? err.message : String(err),
      };
    }
    const scan = scanQuestList(ctx);
    lastStatus = scan.status;
    lastTotal = scan.total;
    lastReason = scan.reason;
    if (scan.status === "none") return { status: "none", hit: null, total: 0 };
    if (scan.status === "error") {
      return { status: "error", hit: null, total: 0, reason: scan.reason };
    }
    if (scan.status === "ready" && scan.hit) {
      if (
        lastReady &&
        Math.abs(scan.hit.y - lastReady.y) <= QUEST_ROW.stablePx &&
        Math.abs(scan.hit.x - lastReady.x) <= QUEST_ROW.stablePx
      ) {
        return { status: "selected", hit: scan.hit, total: scan.total };
      }
      lastReady = scan.hit;
    } else {
      lastReady = null;
    }
    if (i + 1 < attempts) ctx.sleep(intervalMs);
  }

  if (lastStatus === "clipped") return { status: "clipped", hit: null, total: lastTotal };
  if (lastStatus === "error") {
    return { status: "error", hit: null, total: 0, reason: lastReason };
  }
  return { status: "unstable", hit: null, total: lastTotal, reason: lastReason };
}
