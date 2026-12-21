import type { FlowContext, Rect } from "../../types/fgo";
import { dismissSafePopups } from "./popup";
import { handleNetworkError, isMainInterface, returnToMain } from "./screen";

// FGO 种树存体力（剩余自然 AP → 青铜果实，纯 TS）。
// 状态机参考 MaaFgo `assets/resource/base/pipeline/种树.json`（AGPL-3.0）：
//   主界面 → 体力「+」→ 确认青铜树苗入口 → (0个跳过 | 1个直接换 | 多个加到最大后换) → 二次确认弹窗核验 → 关闭完成弹窗 → 回主界面
//
// 安全红线：体力回复界面同时存在圣晶石 / 金银苹果回复按钮！
//   - 严禁点击任何未经过青铜树苗专属模板确认的按钮；
//   - 交换确认弹窗必须命中「青铜树苗/青铜果实交换」专属模板（绝不复用通用确认框），防止误耗圣晶石！
//   - 所有待阶段 2 在 MuMu 实拍制作的模板名集中放在 TREE_TMPL；缺失立即 fail-closed。

export const TREE_TMPL = {
  /** 主界面左下角体力「+」按钮。 */
  apPlus: "tree/ap_plus",
  /** 体力界面右下「兑换青铜树苗」按钮文字区域（避开底部动态数量数字）。 */
  saplingIcon: "tree/sapling_btn",
  /** 交换弹窗内蓝色「+」与右侧「最大」。 */
  qtyPlus: "tree/qty_plus",
  qtyMax: "tree/qty_max",
  /** 确认弹窗：必须是「青铜果实」专属标题（彻底隔离圣晶石/金银苹果回复）。 */
  exchangeTitle: "tree/exchange_title",
  exchangeConfirm: "tree/exchange_confirm",
  exchangeCancel: "tree/exchange_cancel",
  /** 关闭体力面板按钮。 */
  panelClose: "tree/panel_close",
} as const;

// 2026-12-19 MuMu 国服实机校准 ROI（1280x720 坐标）。
export const TREE_ROI = {
  apPlus: { x: 120, y: 650, w: 80, h: 65 } as Rect,
  sapling: { x: 780, y: 570, w: 210, h: 100 } as Rect,
  qtyState: { x: 850, y: 615, w: 100, h: 42 } as Rect,
  qtyPanel: { x: 850, y: 220, w: 195, h: 115 } as Rect,
  exchangeTitle: { x: 440, y: 60, w: 240, h: 70 } as Rect,
  exchangeConfirm: { x: 720, y: 560, w: 200, h: 90 } as Rect,
  exchangeCancel: { x: 350, y: 560, w: 220, h: 90 } as Rect,
  exchangeDoneClose: { x: 480, y: 510, w: 320, h: 90 } as Rect,
  panelClose: { x: 520, y: 580, w: 240, h: 80 } as Rect,
  /** 兑换弹窗「需要 行动力 40行动力 / 所持XX行动力」动态数值行。 */
  apCostRow: { x: 280, y: 395, w: 720, h: 55 } as Rect,
} as const;

export const TREE_TH = {
  ui: 0.06,
  confirm: 0.06,
} as const;

export type BronzeTreeOutcome = "exchanged" | "none_available" | "failed";

/** 关闭体力回复面板并尽量回到主界面，避免任务结束时停留在兑换界面。 */
function closePanelAndReturnMain(ctx: FlowContext, stage: string): boolean {
  for (let i = 0; i < 3 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (isMainInterface(ctx)) return true;
    const closeHit = ctx.match(TREE_TMPL.panelClose, TREE_TH.ui, TREE_ROI.panelClose);
    if (!closeHit) break;
    ctx.tapHit(closeHit);
    ctx.sleep(800);
  }
  ctx.refresh();
  if (isMainInterface(ctx)) return true;
  if (returnToMain(ctx, { maxSteps: 3 })) return true;
  ctx.log("warn", `bronze_tree: ${stage}后未能关闭体力面板回到主界面`);
  return false;
}

export interface BronzeTreeResult {
  readonly ok: boolean;
  readonly outcome: BronzeTreeOutcome;
  readonly reason?: string;
}

function parseExchangeAp(ctx: FlowContext): { need: number; have: number } | null {
  try {
    const text = ctx.ocrLines(TREE_ROI.apCostRow).map((l) => l.text).join(" ").replace(/\s+/g, "");
    const m = text.match(/(\d+)行动力\/所持(\d+)/);
    if (!m) return null;
    const need = Number.parseInt(m[1], 10);
    const have = Number.parseInt(m[2], 10);
    if (!Number.isFinite(need) || !Number.isFinite(have)) return null;
    return { need, have };
  } catch {
    return null;
  }
}

function cancelDialogAndClose(ctx: FlowContext, stage: string): void {
  const cancelHit = ctx.match(TREE_TMPL.exchangeCancel, TREE_TH.ui, TREE_ROI.exchangeCancel);
  if (cancelHit) {
    ctx.tapHit(cancelHit);
    ctx.sleep(600);
    ctx.refresh();
  }
  closePanelAndReturnMain(ctx, stage);
}

/** 将当前剩余自然 AP 尽量全部兑换为青铜果实。 */
export function runBronzeTree(ctx: FlowContext, dryRun = false): BronzeTreeResult {
  ctx.log("info", `bronze_tree: 开始种树存体力 (dry_run=${dryRun})`);
  ctx.refresh();
  if (!isMainInterface(ctx)) {
    dismissSafePopups(ctx, { maxSteps: 3, allowConfirmYes: false });
    if (!returnToMain(ctx, { maxSteps: 4 })) {
      ctx.log("error", "bronze_tree: 未能回到主界面（fail-closed）");
      return { ok: false, outcome: "failed", reason: "not_on_main" };
    }
  }

  const plusHit = ctx.match(TREE_TMPL.apPlus, TREE_TH.ui, TREE_ROI.apPlus);
  if (!plusHit) {
    ctx.log("error", "bronze_tree: 未识别到主界面体力「+」按钮（待阶段2实拍模板 tree/ap_plus）");
    return { ok: false, outcome: "failed", reason: "missing_ap_plus_template" };
  }
  ctx.tapHit(plusHit);
  ctx.sleep(900);
  ctx.refresh();
  if (handleNetworkError(ctx)) ctx.refresh();

  const saplingHit = ctx.match(TREE_TMPL.saplingIcon, TREE_TH.ui, TREE_ROI.sapling);
  if (!saplingHit) {
    ctx.log("error", "bronze_tree: 体力界面未识别到「兑换青铜树苗」按钮（fail-closed）");
    return { ok: false, outcome: "failed", reason: "missing_sapling_template" };
  }

  // 点击右下「兑换青铜树苗」打开交换确认弹窗；若当前 AP 不足以兑换（0个）弹窗不会出现。
  ctx.tapHit(saplingHit);
  ctx.sleep(900);
  ctx.refresh();

  // 安全闸门：确认弹窗必须命中「青铜果实」专属标题，绝不盲点圣晶石/苹果回复确认！
  const titleHit = ctx.match(TREE_TMPL.exchangeTitle, TREE_TH.confirm, TREE_ROI.exchangeTitle);
  if (!titleHit) {
    ctx.log("info", "bronze_tree: 未打开「青铜果实」兑换弹窗（可能当前无可兑换青铜果实），安全关闭");
    closePanelAndReturnMain(ctx, "无可兑换青铜果实");
    return { ok: true, outcome: "none_available" };
  }

  if (dryRun) {
    ctx.log("info", "bronze_tree: dry_run=true，已确认打开「青铜果实」兑换弹窗，安全取消");
    cancelDialogAndClose(ctx, "dry_run 取消兑换");
    return { ok: true, outcome: "exchanged" };
  }

  // 动态核验自然 AP 是否够兑换 1 个（不足 40 时「交换」按钮置灰，直接取消并正常结束）。
  const apInfo = parseExchangeAp(ctx);
  if (apInfo && apInfo.have < apInfo.need) {
    ctx.log("info", `bronze_tree: 当前自然体力不足以兑换青铜果实 (${apInfo.have}/${apInfo.need})，取消并跳过`);
    cancelDialogAndClose(ctx, "体力不足无需兑换");
    return { ok: true, outcome: "none_available" };
  }

  // 多个可兑换时：优先点「最大」，其次连续点蓝色「+」到界面不再变化（上限 10 次）
  const maxBtn = ctx.match(TREE_TMPL.qtyMax, TREE_TH.ui, TREE_ROI.qtyPanel);
  if (maxBtn) {
    ctx.tapHit(maxBtn);
    ctx.sleep(350);
  }
  for (let i = 0; i < 10 && !ctx.cancelled(); i++) {
    ctx.refresh();
    const plus = ctx.match(TREE_TMPL.qtyPlus, TREE_TH.ui, TREE_ROI.qtyPanel);
    if (!plus) break;
    const before = ctx.imageFingerprint(TREE_ROI.qtyPanel);
    ctx.tapHit(plus);
    ctx.sleep(250);
    ctx.refresh();
    if (ctx.imageFingerprint(TREE_ROI.qtyPanel) === before) break;
  }

  // 再次复核标题后点击「交换」
  if (!ctx.match(TREE_TMPL.exchangeTitle, TREE_TH.confirm, TREE_ROI.exchangeTitle)) {
    ctx.log("error", "bronze_tree: 兑换前标题复核失败，fail-closed");
    return { ok: false, outcome: "failed", reason: "exchange_title_unverified" };
  }
  const confirmHit = ctx.match(TREE_TMPL.exchangeConfirm, TREE_TH.confirm, TREE_ROI.exchangeConfirm);
  if (!confirmHit) {
    ctx.log("error", "bronze_tree: 未识别到青铜果实「交换」按钮，fail-closed");
    return { ok: false, outcome: "failed", reason: "missing_exchange_confirm" };
  }
  ctx.tapHit(confirmHit);
  ctx.sleep(1000);
  ctx.refresh();
  dismissSafePopups(ctx, { maxSteps: 4, allowConfirmYes: false });
  closePanelAndReturnMain(ctx, "青铜果实兑换完成");
  ctx.log("info", "bronze_tree: 青铜果实兑换完成");
  return { ok: true, outcome: "exchanged" };
}
