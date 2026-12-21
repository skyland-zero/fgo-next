import type { FlowContext, Hit, Rect } from "../../types/fgo";

// 灵基一览「排序」切换（筛选设定 → 可切换排列条件）：
// 右上角排序按钮文字（等级顺序/牵绊等级顺序/宝具等级顺序）模板用于识别当前排序并打开弹窗；
// 弹窗内未选中蓝底按钮模板用于点选目标排序（选中后蓝底模板消失），决定/取消按钮与标题模板用于
// 确认弹窗开闭。全部静态 UI 走 mask/整块模板（模板正负样本见 games/fgo/templates/README.md）。

export type SortMode = "level" | "bond" | "np";
export const SORT_MODES: readonly SortMode[] = ["level", "bond", "np"];
export const SORT_LABELS: Record<SortMode, string> = {
  level: "等级顺序",
  bond: "牵绊等级顺序",
  np: "宝具等级顺序",
};

const R = {
  sortBtn: { x: 1030, y: 95, w: 210, h: 80 } as Rect,
  dialogTitle: { x: 480, y: 40, w: 320, h: 100 } as Rect,
  dialogOptions: { x: 230, y: 145, w: 620, h: 80 } as Rect,
  dialogDecide: { x: 715, y: 600, w: 290, h: 90 } as Rect,
  dialogCancel: { x: 290, y: 600, w: 280, h: 90 } as Rect,
} as const;

const TH = {
  sortBtn: 0.03,
  dialogTitle: 0.05,
  optBlue: 0.03,
  decide: 0.03,
  cancel: 0.03,
} as const;

const BTN_TPL: Record<SortMode, string> = {
  level: "inventory/sort_btn_level",
  bond: "inventory/sort_btn_bond",
  np: "inventory/sort_btn_np",
};
const OPT_TPL: Record<SortMode, string> = {
  level: "inventory/sort_opt_level",
  bond: "inventory/sort_opt_bond",
  np: "inventory/sort_opt_np",
};

function refreshOk(ctx: FlowContext): boolean {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}

function findSortModeHit(ctx: FlowContext): { mode: SortMode; hit: Hit } | null {
  let best: { mode: SortMode; hit: Hit } | null = null;
  for (const mode of SORT_MODES) {
    const hit = ctx.match(BTN_TPL[mode], TH.sortBtn, R.sortBtn);
    if (hit && (!best || hit.score < best.hit.score)) best = { mode, hit };
  }
  return best;
}

export function detectSortMode(ctx: FlowContext): SortMode | null {
  return findSortModeHit(ctx)?.mode ?? null;
}

export function sortDialogOpen(ctx: FlowContext): boolean {
  return ctx.match("inventory/sort_dialog_title", TH.dialogTitle, R.dialogTitle) !== null;
}

export function openSortDialog(ctx: FlowContext): boolean {
  if (sortDialogOpen(ctx)) return true;
  for (let i = 0; i < 4; i++) {
    if (!refreshOk(ctx)) return false;
    if (sortDialogOpen(ctx)) return true;
    const cur = findSortModeHit(ctx);
    if (!cur) {
      ctx.sleep(300);
      continue;
    }
    ctx.tapHit(cur.hit);
    for (let j = 0; j < 8; j++) {
      ctx.sleep(200);
      if (!refreshOk(ctx)) return false;
      if (sortDialogOpen(ctx)) return true;
    }
  }
  return false;
}

/// 弹窗内点选目标排序（蓝底未选中态模板命中 → 点击 → 等待蓝底模板消失）。
/// 目标已选中（白底，蓝底模板不在）时要求至少能看到一个其他排序的蓝底模板，避免弹窗异常时误判。
export function selectSortOption(ctx: FlowContext, mode: SortMode): boolean {
  if (!refreshOk(ctx)) return false;
  if (!sortDialogOpen(ctx)) return false;
  const tpl = OPT_TPL[mode];
  const hit = ctx.match(tpl, TH.optBlue, R.dialogOptions);
  if (hit) {
    ctx.tapHit(hit);
    for (let i = 0; i < 8; i++) {
      ctx.sleep(160);
      if (!refreshOk(ctx)) return false;
      if (ctx.match(tpl, TH.optBlue, R.dialogOptions) === null) return true;
    }
    ctx.log("error", "[排序] 点击后仍为蓝底未选中态: " + SORT_LABELS[mode]);
    return false;
  }
  for (const other of SORT_MODES) {
    if (other === mode) continue;
    if (ctx.match(OPT_TPL[other], TH.optBlue, R.dialogOptions) !== null) return true;
  }
  ctx.log("error", "[排序] 弹窗内未找到排序选项模板: " + tpl);
  return false;
}

export function confirmSortDialog(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  const hit = ctx.match("inventory/sort_decide", TH.decide, R.dialogDecide);
  if (!hit) {
    ctx.log("error", "[排序] 未找到「决定」按钮");
    return false;
  }
  ctx.tapHit(hit);
  for (let i = 0; i < 12; i++) {
    ctx.sleep(200);
    if (!refreshOk(ctx)) return false;
    if (!sortDialogOpen(ctx)) return true;
  }
  ctx.log("error", "[排序] 点击决定后弹窗未关闭");
  return false;
}

export function cancelSortDialog(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  const hit = ctx.match("inventory/sort_cancel", TH.cancel, R.dialogCancel);
  if (!hit) return false;
  ctx.tapHit(hit);
  for (let i = 0; i < 10; i++) {
    ctx.sleep(180);
    if (!refreshOk(ctx)) return false;
    if (!sortDialogOpen(ctx)) return true;
  }
  return false;
}

export function switchSortMode(ctx: FlowContext, target: SortMode): { ok: boolean; reason: string } {
  if (!refreshOk(ctx)) return { ok: false, reason: "截图失败" };
  const cur = detectSortMode(ctx);
  if (!cur) return { ok: false, reason: "未识别到当前排序按钮（等级/牵绊等级/宝具等级顺序模板均未命中）" };
  if (cur === target) return { ok: true, reason: "" };
  if (!openSortDialog(ctx)) return { ok: false, reason: "排序弹窗未打开" };
  if (!selectSortOption(ctx, target)) {
    cancelSortDialog(ctx);
    return { ok: false, reason: "选中「" + SORT_LABELS[target] + "」失败" };
  }
  if (!confirmSortDialog(ctx)) {
    cancelSortDialog(ctx);
    return { ok: false, reason: "排序弹窗决定关闭失败" };
  }
  for (let i = 0; i < 12; i++) {
    if (!refreshOk(ctx)) return { ok: false, reason: "决定后截图失败" };
    if (detectSortMode(ctx) === target) {
      ctx.log("info", "[排序] 已切换到 " + SORT_LABELS[target]);
      return { ok: true, reason: "" };
    }
    ctx.sleep(180);
  }
  return { ok: false, reason: "决定后排序按钮未切换为「" + SORT_LABELS[target] + "」" };
}
