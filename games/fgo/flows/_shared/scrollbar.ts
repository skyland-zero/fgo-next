import type { FlowContext, Hit, Rect } from "../../types/fgo";

// FGO 右侧列表滚动条操作（游戏专属，禁止移入 framework/）。
// 适用界面：强化任务、幕间物语、迦勒底之门等使用同一套右侧金白六边形滚动条的列表（1280×720）。
// 滑块长度随条目数变化，仅匹配自采上下尖端模板 scrollbar/thumb_{top,bottom}.png。
// 使用方 flow.json 的 capabilities.templates 必须包含 "scrollbar/"。

export const FGO_SCROLLBAR_TOP_TEMPLATE = "scrollbar/thumb_top";
export const FGO_SCROLLBAR_BOTTOM_TEMPLATE = "scrollbar/thumb_bottom";
export const FGO_SCROLLBAR_THRESHOLD = 0.02;

export const FGO_SCROLLBAR_ROI = {
  track: { x: 1235, y: 84, w: 44, h: 520 } as Rect,
  // 模板高 20px：真顶部 tl.y=94..98（y+20=114..118），收紧 h=34 排除 y>=99 的欠拖态
  topTip: { x: 1235, y: 84, w: 44, h: 34 } as Rect,
  // 实测底部 thumb_bottom tl.y=559（迦勒底之门）~570（强化任务），h=54 覆盖到底沿 604
  bottomTip: { x: 1235, y: 550, w: 44, h: 54 } as Rect,
} as const;

export interface ScrollOptions {
  trackRoi?: Rect;
  topTipRoi?: Rect;
  bottomTipRoi?: Rect;
  threshold?: number;
  maxDrags?: number;
  swipeMs?: number;
  holdMs?: number;
  settleMs?: number;
  /** 可选页面守卫：返回 false 时立即返回 "left_page"，不再继续拖动。 */
  shouldContinue?: () => boolean;
}

export type ScrollResult = "reached" | "left_page" | "fallback";

function resolve(opts?: ScrollOptions) {
  return {
    trackRoi: opts?.trackRoi ?? FGO_SCROLLBAR_ROI.track,
    topTipRoi: opts?.topTipRoi ?? FGO_SCROLLBAR_ROI.topTip,
    bottomTipRoi: opts?.bottomTipRoi ?? FGO_SCROLLBAR_ROI.bottomTip,
    threshold: opts?.threshold ?? FGO_SCROLLBAR_THRESHOLD,
    maxDrags: opts?.maxDrags ?? 4,
    swipeMs: opts?.swipeMs ?? 500,
    holdMs: opts?.holdMs ?? 120,
    settleMs: opts?.settleMs ?? 500,
    shouldContinue: opts?.shouldContinue,
  };
}

export function isScrollbarAtTop(ctx: FlowContext, opts?: ScrollOptions): boolean {
  const o = resolve(opts);
  return ctx.match(FGO_SCROLLBAR_TOP_TEMPLATE, o.threshold, o.topTipRoi) !== null;
}

export function isScrollbarAtBottom(ctx: FlowContext, opts?: ScrollOptions): boolean {
  const o = resolve(opts);
  return ctx.match(FGO_SCROLLBAR_BOTTOM_TEMPLATE, o.threshold, o.bottomTipRoi) !== null;
}

export function findScrollbarThumb(ctx: FlowContext, opts?: ScrollOptions, preferBottom = false): Hit | null {
  const o = resolve(opts);
  const first = preferBottom ? FGO_SCROLLBAR_BOTTOM_TEMPLATE : FGO_SCROLLBAR_TOP_TEMPLATE;
  const second = preferBottom ? FGO_SCROLLBAR_TOP_TEMPLATE : FGO_SCROLLBAR_BOTTOM_TEMPLATE;
  return ctx.match(first, o.threshold, o.trackRoi) || ctx.match(second, o.threshold, o.trackRoi);
}

export interface ScrollbarThumbPos {
  readonly x: number;
  readonly centerY: number;
  /** 归一化滚动条位置（0 = 轨道顶沿，1 = 轨道底沿）。 */
  readonly ratio: number;
}

/**
 * 读取当前右侧滚动条滑块中心与归一化位置（0..1）。
 * 同时匹配上下尖端模板取几何中心；仅命中单尖端时退回该尖端中心。
 */
export function getScrollbarThumbPos(ctx: FlowContext, opts?: ScrollOptions): ScrollbarThumbPos | null {
  const o = resolve(opts);
  const top = ctx.match(FGO_SCROLLBAR_TOP_TEMPLATE, o.threshold, o.trackRoi);
  const bottom = ctx.match(FGO_SCROLLBAR_BOTTOM_TEMPLATE, o.threshold, o.trackRoi);
  if (!top && !bottom) return null;
  const x = top ? top.x : bottom!.x;
  const centerY =
    top && bottom && bottom.y >= top.y
      ? (top.y + bottom.y) / 2
      : (top ? top.y : bottom!.y);
  const trackTop = o.topTipRoi.y;
  const trackBottom = o.bottomTipRoi.y + o.bottomTipRoi.h;
  const span = Math.max(1, trackBottom - trackTop);
  const ratio = Math.max(0, Math.min(1, (centerY - trackTop) / span));
  return { x, centerY, ratio };
}

/**
 * 拖动右侧滚动条滑块跳转到目标归一化位置（0..1）。
 * 必须先识别到滑块获得实时轨道 X/Y 坐标（零写死坐标）；FGO Unity 点击轨道按整页步进容易过冲，
 * 改用闭环拖动（最多 2 次修正触控死区误差）。
 */
export function jumpScrollbarToRatio(ctx: FlowContext, ratio: number, opts?: ScrollOptions): boolean {
  const o = resolve(opts);
  const trackTop = o.topTipRoi.y;
  const trackBottom = o.bottomTipRoi.y + o.bottomTipRoi.h;
  const clamped = Math.max(0, Math.min(1, ratio));
  const rawY = trackTop + clamped * Math.max(1, trackBottom - trackTop);
  const targetY = Math.round(Math.max(trackTop + 10, Math.min(trackBottom - 10, rawY)));
  let moved = false;
  for (let i = 0; i < 2; i++) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    ctx.refresh();
    if (o.shouldContinue && !o.shouldContinue()) return false;
    const cur = getScrollbarThumbPos(ctx, o);
    if (!cur) return moved;
    // 已在目标附近（<=28px）时免拖动。
    if (Math.abs(cur.centerY - targetY) <= 28) return true;
    ctx.swipe(cur.x / 1280, cur.centerY / 720, cur.x / 1280, targetY / 720, o.swipeMs, o.holdMs);
    moved = true;
    ctx.sleep(o.settleMs);
  }
  ctx.refresh();
  return moved;
}

/**
 * 拖动 FGO 右侧滚动条回顶部：已在顶部时零滑动返回 "reached"；
 * 否则拖到 topTipRoi 顶沿（避免停在中心偏下留 8~11px 欠拖）并复核。
 * 返回 "fallback" 表示未识别到滑块或拖动次数耗尽未确认到位，调用方应回退内容滑动。
 */
export function scrollToTop(ctx: FlowContext, opts?: ScrollOptions): ScrollResult {
  const o = resolve(opts);
  ctx.refresh();
  if (o.shouldContinue && !o.shouldContinue()) return "left_page";
  if (isScrollbarAtTop(ctx, o)) return "reached";

  const targetY = o.topTipRoi.y / 720;
  for (let i = 0; i < o.maxDrags; i++) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    const thumb = findScrollbarThumb(ctx, o, false);
    if (!thumb) {
      ctx.log("info", "未识别到 FGO 右侧滚动条滑块，回退内容滑动回顶");
      return "fallback";
    }
    ctx.log(
      "info",
      "识别到滚动条滑块 " + thumb.name + "=(" + thumb.x + "," + thumb.y + ") score=" +
        thumb.score.toFixed(4) + "，拖动回顶",
    );
    ctx.swipe(thumb.x / 1280, thumb.y / 720, thumb.x / 1280, targetY, o.swipeMs, o.holdMs);
    ctx.sleep(o.settleMs);
    ctx.refresh();
    if (o.shouldContinue && !o.shouldContinue()) return "left_page";
    if (isScrollbarAtTop(ctx, o)) return "reached";
  }
  return isScrollbarAtTop(ctx, o) ? "reached" : "fallback";
}

/**
 * 拖动 FGO 右侧滚动条到底部：已在底部时零滑动返回 "reached"；
 * 否则优先拖下尖端至 bottomTipRoi 底沿内侧并复核。
 */
export function scrollToBottom(ctx: FlowContext, opts?: ScrollOptions): ScrollResult {
  const o = resolve(opts);
  ctx.refresh();
  if (o.shouldContinue && !o.shouldContinue()) return "left_page";
  if (isScrollbarAtBottom(ctx, o)) return "reached";

  const targetY = (o.bottomTipRoi.y + o.bottomTipRoi.h - 10) / 720;
  for (let i = 0; i < o.maxDrags; i++) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    const thumb = findScrollbarThumb(ctx, o, true);
    if (!thumb) {
      ctx.log("info", "未识别到 FGO 右侧滚动条滑块，回退内容滑动到底部");
      return "fallback";
    }
    ctx.log(
      "info",
      "识别到滚动条滑块 " + thumb.name + "=(" + thumb.x + "," + thumb.y + ") score=" +
        thumb.score.toFixed(4) + "，拖动到底部",
    );
    ctx.swipe(thumb.x / 1280, thumb.y / 720, thumb.x / 1280, targetY, o.swipeMs, o.holdMs);
    ctx.sleep(o.settleMs);
    ctx.refresh();
    if (o.shouldContinue && !o.shouldContinue()) return "left_page";
    if (isScrollbarAtBottom(ctx, o)) return "reached";
  }
  return isScrollbarAtBottom(ctx, o) ? "reached" : "fallback";
}
