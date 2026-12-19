import type { FlowContext, Rect } from "../../types/fgo";

// 通用列表翻页、区域几何与触底/去重辅助（无模板/OCR/native 依赖）。

export function intersectRect(a: Rect, b: Rect): Rect | null {
  const x0 = Math.max(a.x, b.x);
  const y0 = Math.max(a.y, b.y);
  const x1 = Math.min(a.x + a.w, b.x + b.w);
  const y1 = Math.min(a.y + a.h, b.y + b.h);
  if (x1 <= x0 || y1 <= y0) return null;
  return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
}

export function pointInRect(r: Rect, fx: number, fy: number): { x: number; y: number } {
  return { x: r.x + Math.trunc(r.w * fx), y: r.y + Math.trunc(r.h * fy) };
}

export function swipePoints(
  ctx: FlowContext,
  a: { x: number; y: number },
  b: { x: number; y: number },
  ms: number,
  holdMs?: number,
): void {
  if (holdMs !== undefined) {
    ctx.swipe(a.x / 1280, a.y / 720, b.x / 1280, b.y / 720, ms, holdMs);
  } else {
    ctx.swipe(a.x / 1280, a.y / 720, b.x / 1280, b.y / 720, ms);
  }
}

export function swipeRect(
  ctx: FlowContext,
  roi: Rect,
  fromRatio: number,
  toRatio: number,
  ms: number,
  holdMs = 0,
): void {
  const x = (roi.x + roi.w / 2) / 1280;
  const y1 = (roi.y + roi.h * fromRatio) / 720;
  const y2 = (roi.y + roi.h * toRatio) / 720;
  if (holdMs > 0) ctx.swipe(x, y1, x, y2, ms, holdMs);
  else ctx.swipe(x, y1, x, y2, ms);
}

/** 比较两次同区域快照像素差异是否低于阈值（常用于判断滚动触底或面板未动）。 */
export function isRegionStill(
  ctx: FlowContext,
  snapshotId: number,
  roi: Rect,
  maxDiffRatio = 0.01,
): boolean {
  return ctx.diffRatio(snapshotId, roi) < maxDiffRatio;
}

/** 比较两帧锚点 Y 坐标布局是否一致（允许少量像素抖动）。 */
export function sameLayout(a: readonly number[], b: readonly number[], tolerancePx = 2): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    if (Math.abs(a[i] - b[i]) > tolerancePx) return false;
  }
  return true;
}

/** 按 Y 坐标近似去重（常用于同一行被多模板命中时合并）。 */
export function dedupeByY<T>(items: readonly T[], getY: (item: T) => number, minDelta: number): T[] {
  const out: T[] = [];
  for (let i = 0; i < items.length; i++) {
    const item = items[i];
    const y = getY(item);
    let dup = false;
    for (let j = 0; j < out.length; j++) {
      if (Math.abs(getY(out[j]) - y) < minDelta) {
        dup = true;
        break;
      }
    }
    if (!dup) out.push(item);
  }
  return out;
}

export interface ScanListOptions {
  /** 列表滚动与差异检测区域。 */
  region: Rect;
  /** 每页回调；返回 "stop" 提前结束扫描。 */
  onPage: (pageIndex: number) => "continue" | "stop";
  /** 可选自定义下滑；缺省使用 region 中线从 0.80 拖至 0.16。 */
  swipeDown?: () => void;
  maxScrolls?: number;
  stillLimit?: number;
  maxDiffRatio?: number;
  settleMs?: number;
  /** 翻页后刷新失败时返回 false，立即终止。 */
  refresh?: () => boolean;
}

/** 通用翻页扫描骨架：基于 snapshot + diffRatio 判触底。 */
export function scanListUntilBottom(ctx: FlowContext, opts: ScanListOptions): "stopped" | "bottom" | "max_scrolls" | "refresh_failed" {
  const maxScrolls = opts.maxScrolls ?? 10;
  const stillLimit = opts.stillLimit ?? 2;
  const maxDiffRatio = opts.maxDiffRatio ?? 0.01;
  const settleMs = opts.settleMs ?? 900;
  const swipeDown = opts.swipeDown ?? (() => swipeRect(ctx, opts.region, 0.80, 0.16, 400));
  const doRefresh =
    opts.refresh ??
    (() => {
      try {
        ctx.refresh();
        return true;
      } catch (_e) {
        return false;
      }
    });

  let still = 0;
  for (let page = 0; page <= maxScrolls; page++) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    if (opts.onPage(page) === "stop") return "stopped";
    if (page === maxScrolls) return "max_scrolls";
    const before = ctx.snapshot(opts.region);
    swipeDown();
    ctx.sleep(settleMs);
    if (!doRefresh()) return "refresh_failed";
    if (isRegionStill(ctx, before, opts.region, maxDiffRatio)) {
      still += 1;
      if (still >= stillLimit) return "bottom";
    } else {
      still = 0;
    }
  }
  return "max_scrolls";
}
