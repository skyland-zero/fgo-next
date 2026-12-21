import type { FlowContext, Hit, Rect } from "../../types/fgo";
import { isScrollbarAtTop, scrollToTop, type ScrollOptions } from "./scrollbar";

// 灵基一览 & 灵基保管室共用的筛选面板前置隔离 helpers（模板驱动，fail-closed）：
// - 从者页签：直接复用 archive/{servant,exp,fou}_btn（实测正 <=0.002、负 >=0.048）
// - 礼装页签：使用 ce_filter/ 8 个按钮模板（实测正 0.000、负 >=0.019）
// 注意：筛选按钮模板是未选中蓝底；点击后以「该蓝底模板消失」确认已选中（白底），避免盲点。

export type ServantKindFilter = "all" | "servant" | "exp" | "fou";
export type EquipKindFilter = "all" | "real" | "exp";

const R = {
  filterBtnSearch: { x: 800, y: 80, w: 300, h: 110 } as Rect,
  filterBottomBar: { x: 0, y: 580, w: 1280, h: 120 } as Rect,
  filterReset: { x: 80, y: 585, w: 340, h: 105 } as Rect,
  filterDecide: { x: 880, y: 580, w: 380, h: 120 } as Rect,
  filterInner: { x: 200, y: 120, w: 880, h: 460 } as Rect,
  servantKindArea: { x: 240, y: 90, w: 820, h: 500 } as Rect,
  ceKindArea: { x: 250, y: 330, w: 790, h: 210 } as Rect,
} as const;

const TH = {
  filterBtnActive: 0.01,
  filterBtnBlue: 0.03,
  filterBtnLegacy: 0.06,
  decide: 0.02,
  reset: 0.25,
  servantKind: 0.015,
  ceNormal: 0.01,
  ceOther: 0.015,
} as const;

const CE_NON_EXP_SPECS: readonly { tpl: string; th: number; label: string }[] = [
  { tpl: "ce_filter/normal", th: TH.ceNormal, label: "通常" },
  { tpl: "ce_filter/bond", th: TH.ceOther, label: "牵绊礼装" },
  { tpl: "ce_filter/prism_adv", th: TH.ceOther, label: "魔力棱镜兑换·进阶关卡礼装" },
  { tpl: "ce_filter/event", th: TH.ceOther, label: "活动礼装" },
  { tpl: "ce_filter/event_summon", th: TH.ceOther, label: "活动召唤礼装" },
  { tpl: "ce_filter/event_reward", th: TH.ceOther, label: "活动报酬礼装" },
  { tpl: "ce_filter/choco", th: TH.ceOther, label: "巧克力·回礼" },
];

function refreshOk(ctx: FlowContext): boolean {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}

export function filterModalOpen(ctx: FlowContext): boolean {
  return ctx.match("archive/decide_btn", TH.decide, R.filterDecide) !== null;
}

export function findFilterButton(ctx: FlowContext): Hit | null {
  return (
    ctx.match("enhance/filter_btn_active", TH.filterBtnActive, R.filterBtnSearch) ||
    ctx.match("inventory/filter_btn_blue", TH.filterBtnBlue, R.filterBtnSearch) ||
    ctx.match("enhance/filter_btn", TH.filterBtnLegacy, R.filterBtnSearch)
  );
}

export function openFilterModal(ctx: FlowContext): boolean {
  if (filterModalOpen(ctx)) return true;
  for (let i = 0; i < 4; i++) {
    if (!refreshOk(ctx)) return false;
    if (filterModalOpen(ctx)) return true;
    const btn = findFilterButton(ctx);
    if (!btn) {
      ctx.sleep(300);
      continue;
    }
    ctx.tapHit(btn);
    for (let j = 0; j < 8; j++) {
      ctx.sleep(200);
      if (!refreshOk(ctx)) return false;
      if (filterModalOpen(ctx)) return true;
    }
  }
  return false;
}

export function resetFilterModal(ctx: FlowContext): boolean {
  for (let i = 0; i < 4; i++) {
    if (!refreshOk(ctx)) return false;
    const resetHit =
      ctx.match("inventory/filter_reset", 0.05, R.filterReset) ||
      ctx.match("giftbox/初始设定按钮", TH.reset, R.filterReset);
    if (!resetHit) {
      ctx.sleep(250);
      continue;
    }
    ctx.tapHit(resetHit);
    ctx.sleep(350);
    return refreshOk(ctx);
  }
  return false;
}

export function confirmFilterModal(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  const decideHit = ctx.match("archive/decide_btn", TH.decide, R.filterDecide);
  if (!decideHit) return false;
  ctx.tapHit(decideHit);
  for (let i = 0; i < 10; i++) {
    ctx.sleep(200);
    if (!refreshOk(ctx)) return false;
    if (!filterModalOpen(ctx)) return true;
  }
  return false;
}

function waitPanelStill(ctx: FlowContext, maxTries = 6): void {
  for (let i = 0; i < maxTries; i++) {
    const snap = ctx.snapshot(R.filterInner);
    ctx.sleep(220);
    if (!refreshOk(ctx)) return;
    if (ctx.diffRatio(snap, R.filterInner) < 0.01) return;
  }
}

// 筛选设定面板右侧滚动条（x≈1124）：实测顶部 thumb_top tl=(1124,101)，滚到底 tl=(1124,305)。
const FILTER_PANEL_SCROLL_OPTS: ScrollOptions = {
  trackRoi: { x: 1090, y: 80, w: 100, h: 580 } as Rect,
  topTipRoi: { x: 1090, y: 95, w: 100, h: 40 } as Rect,
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 280,
  settleMs: 280,
};

/// 回顶统一拖动筛选面板右侧滚动条（AGENTS.md 硬规则）；仅滚动条识别/拖动异常时少量回退滑动。
function scrollFilterToTop(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS)) return true;
  for (let t = 0; t < 3; t++) {
    if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS)) return true;
    const r = scrollToTop(ctx, FILTER_PANEL_SCROLL_OPTS);
    if (r === "reached" || r === "left_page") return true;
    ctx.sleep(250);
    if (!refreshOk(ctx)) return false;
  }
  ctx.log("warn", "筛选面板滚动条回顶未确认，回退少量内容滑动");
  for (let i = 0; i < 4; i++) {
    if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS)) return true;
    const before = ctx.snapshot(R.filterInner);
    ctx.swipe(700 / 1280, 190 / 720, 700 / 1280, 520 / 720, 380);
    ctx.sleep(350);
    if (!refreshOk(ctx)) return false;
    if (ctx.diffRatio(before, R.filterInner) < 0.01) return true;
  }
  return true;
}

function clickUnselectedButton(ctx: FlowContext, tpl: string, th: number, roi: Rect, label: string): boolean {
  if (!refreshOk(ctx)) return false;
  const hit = ctx.match(tpl, th, roi);
  if (!hit) {
    ctx.log("error", "[筛选] 未找到未选中按钮: " + label + " (" + tpl + ")");
    return false;
  }
  ctx.tapHit(hit);
  for (let i = 0; i < 6; i++) {
    ctx.sleep(160);
    if (!refreshOk(ctx)) return false;
    if (ctx.match(tpl, th, roi) === null) return true;
  }
  ctx.log("error", "[筛选] 点击后仍为未选中态: " + label);
  return false;
}

export function cancelFilterModal(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  const cancelHit = ctx.match("archive/cancel_btn", 0.02, { x: 650, y: 580, w: 350, h: 120 });
  if (!cancelHit) return false;
  ctx.tapHit(cancelHit);
  for (let i = 0; i < 8; i++) {
    ctx.sleep(180);
    if (!refreshOk(ctx)) return false;
    if (!filterModalOpen(ctx)) return true;
  }
  return false;
}

/// 打开从者筛选面板 → 回到初始设定 → 仅选「种类 = servant|exp|fou」（或 all 保持全选）→ 决定并确认弹窗关闭。
export function applyServantKindFilter(ctx: FlowContext, kind: ServantKindFilter, label = "从者筛选"): { ok: boolean; reason: string } {
  if (!openFilterModal(ctx)) return { ok: false, reason: label + ": 筛选面板未打开" };
  if (!resetFilterModal(ctx)) return { ok: false, reason: label + ": 未找到「回到初始设定」" };
  if (kind === "all") {
    return confirmFilterModal(ctx) ? { ok: true, reason: "" } : { ok: false, reason: label + ": 决定关闭失败" };
  }
  const tpl = kind === "servant" ? "archive/servant_btn" : kind === "exp" ? "archive/exp_btn" : "archive/fou_btn";
  let found = false;
  // 先滚到顶再向下小步慢滑，避免因惯性停在中间漏过「种类」行。
  if (!scrollFilterToTop(ctx)) return { ok: false, reason: label + ": 截图失败" };
  for (let step = 0; step < 18; step++) {
    if (ctx.cancelled()) return { ok: false, reason: "已取消" };
    waitPanelStill(ctx, 4);
    if (ctx.match(tpl, TH.servantKind, R.servantKindArea) !== null) {
      found = true;
      break;
    }
    const before = ctx.snapshot(R.filterInner);
    ctx.swipe(700 / 1280, 500 / 720, 700 / 1280, 230 / 720, 380, 100);
    ctx.sleep(360);
    if (!refreshOk(ctx)) return { ok: false, reason: label + ": 截图失败" };
    waitPanelStill(ctx, 4);
    if (ctx.match(tpl, TH.servantKind, R.servantKindArea) !== null) {
      found = true;
      break;
    }
    if (ctx.diffRatio(before, R.filterInner) < 0.008) break;
  }
  if (!found) {
    cancelFilterModal(ctx);
    return { ok: false, reason: label + ": 筛选面板未找到 " + tpl };
  }
  if (!clickUnselectedButton(ctx, tpl, TH.servantKind, R.servantKindArea, kind)) {
    cancelFilterModal(ctx);
    return { ok: false, reason: label + ": 选中 " + kind + " 失败" };
  }
  if (!confirmFilterModal(ctx)) return { ok: false, reason: label + ": 决定关闭失败" };
  ctx.log("info", "[" + label + "] 已应用种类筛选=" + kind);
  return { ok: true, reason: "" };
}

/// 打开礼装筛选面板 → 回到初始设定 → 选中「real」（排除经验值礼装）或「exp」（仅经验值礼装）或「all」→ 决定并确认弹窗关闭。
export function applyEquipKindFilter(ctx: FlowContext, mode: EquipKindFilter, label = "礼装筛选"): { ok: boolean; reason: string } {
  if (!openFilterModal(ctx)) return { ok: false, reason: label + ": 筛选面板未打开" };
  if (!resetFilterModal(ctx)) return { ok: false, reason: label + ": 未找到「回到初始设定」" };
  if (mode === "all") {
    return confirmFilterModal(ctx) ? { ok: true, reason: "" } : { ok: false, reason: label + ": 决定关闭失败" };
  }
  // 礼装筛选首屏即含 8 个种类按钮，回顶防记忆滚位偏下。
  if (!scrollFilterToTop(ctx)) return { ok: false, reason: label + ": 截图失败" };
  waitPanelStill(ctx, 4);
  if (mode === "exp") {
    if (!clickUnselectedButton(ctx, "ce_filter/exp", TH.ceOther, R.ceKindArea, "经验值礼装")) {
      cancelFilterModal(ctx);
      return { ok: false, reason: label + ": 选中经验值礼装失败" };
    }
  } else {
    for (const spec of CE_NON_EXP_SPECS) {
      if (ctx.cancelled()) {
        cancelFilterModal(ctx);
        return { ok: false, reason: "已取消" };
      }
      if (!clickUnselectedButton(ctx, spec.tpl, spec.th, R.ceKindArea, spec.label)) {
        cancelFilterModal(ctx);
        return { ok: false, reason: label + ": 选中 " + spec.label + " 失败" };
      }
    }
  }
  if (!confirmFilterModal(ctx)) return { ok: false, reason: label + ": 决定关闭失败" };
  ctx.log("info", "[" + label + "] 已应用礼装种类筛选=" + mode);
  return { ok: true, reason: "" };
}
