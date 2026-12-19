import type { FlowContext, Hit, Rect } from "../../types/fgo";

// FGO 通用弹窗关闭与危险弹窗护栏（纯 TS，静态模板优先，禁止把静态 UI OCR 放入本模块）。
// 使用方 flow.json 的 capabilities.templates 需包含：
//   "enhance/", "settle/", "popup/", "battle/是", "cross", "lottery/draw100_help_close_cn"

export const POPUP_ROI = {
  topClose: { x: 1130, y: 0, w: 150, h: 120 } as Rect,
  centerClose: { x: 450, y: 480, w: 380, h: 200 } as Rect,
  leftClose: { x: 290, y: 515, w: 290, h: 100 } as Rect,
  popupWide: { x: 290, y: 480, w: 700, h: 200 } as Rect,
  popupBtnRow: { x: 290, y: 540, w: 700, h: 110 } as Rect,
  confirmYes: { x: 756, y: 535, w: 144, h: 49 } as Rect,
} as const;

export const POPUP_TH = {
  close: 0.08,
  closeText: 0.15,
  confirmText: 0.10,
  confirmYes: 0.08,
} as const;

export type DangerKind = "ap_recovery" | "defeat_or_revive";

const AP_DANGER_WORDS = ["体力恢复", "恢复AP", "行动力恢复", "AP恢复", "golden_apple"];
const REVIVE_DANGER_WORDS = ["圣晶石", "令咒", "撤退", "续关", "继续挑战"];

/**
 * 危险词表纯函数判定（对齐 Zig core/nav_guard.zig 纪律）：
 * 仅对调用方已取得的动态弹窗 OCR 文本做分级，危险弹窗永不降级为普通关闭弹窗。
 */
export function classifyDangerText(text: string): DangerKind | null {
  const s = text.replace(/\s+/g, "");
  for (let i = 0; i < REVIVE_DANGER_WORDS.length; i++) {
    if (s.indexOf(REVIVE_DANGER_WORDS[i]) >= 0) return "defeat_or_revive";
  }
  for (let i = 0; i < AP_DANGER_WORDS.length; i++) {
    if (s.indexOf(AP_DANGER_WORDS[i]) >= 0) return "ap_recovery";
  }
  return null;
}

export function findTopRightClose(ctx: FlowContext): Hit | null {
  return (
    ctx.match("lottery/draw100_help_close_cn", POPUP_TH.close, POPUP_ROI.topClose) ||
    ctx.match("cross", POPUP_TH.closeText, POPUP_ROI.topClose)
  );
}

export interface FindCenterCloseOptions {
  includeContinueClose?: boolean;
  includeLeftClose?: boolean;
  includeConfirmText?: boolean;
}

export function findCenterClose(ctx: FlowContext, opts?: FindCenterCloseOptions): Hit | null {
  const h1 = ctx.match("enhance/close_btn", POPUP_TH.close, POPUP_ROI.centerClose);
  if (h1) return h1;
  if (opts?.includeContinueClose !== false) {
    const c = ctx.match("settle/continue_close", POPUP_TH.close, POPUP_ROI.centerClose);
    if (c) return c;
  }
  const h2 =
    ctx.match("popup/close_text", POPUP_TH.closeText, POPUP_ROI.popupWide) ||
    ctx.match("popup/exit_text", POPUP_TH.closeText, POPUP_ROI.popupWide) ||
    ctx.match("popup/cancel_text2", POPUP_TH.closeText, POPUP_ROI.popupWide);
  if (h2) return h2;
  if (opts?.includeLeftClose) {
    const l =
      ctx.match("enhance/close_btn", POPUP_TH.close, POPUP_ROI.leftClose) ||
      ctx.match("popup/close_text", POPUP_TH.closeText, POPUP_ROI.leftClose);
    if (l) return l;
  }
  if (opts?.includeConfirmText) {
    return ctx.match("popup/confirm_text2", POPUP_TH.confirmText, POPUP_ROI.popupBtnRow);
  }
  return null;
}

export function tapConfirmYes(ctx: FlowContext): boolean {
  const h = ctx.match("battle/是", POPUP_TH.confirmYes, POPUP_ROI.confirmYes);
  if (!h) return false;
  ctx.tapHit(h);
  return true;
}

export interface DismissPopupsOptions {
  maxSteps?: number;
  allowConfirmYes?: boolean;
  includeTopRight?: boolean;
  /** 可选危险弹窗拦截回调：返回非空字符串时立即停手，不点任何按钮（fail-closed）。 */
  checkDanger?: (ctx: FlowContext) => string | null;
  /** 可选前置处理器（如流程专属弹窗）；返回 true 表示本轮已处理。 */
  beforeClose?: (ctx: FlowContext) => boolean;
}

/**
 * 连续关闭安全弹窗（无危险证据时才点关闭/取消/右上叉号）。
 * 返回是否有实际点击动作。
 */
export function dismissSafePopups(ctx: FlowContext, opts?: DismissPopupsOptions): boolean {
  const maxSteps = opts?.maxSteps ?? 6;
  const allowConfirmYes = opts?.allowConfirmYes ?? true;
  const includeTopRight = opts?.includeTopRight ?? true;
  let acted = false;

  for (let i = 0; i < maxSteps; i++) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    ctx.refresh();
    if (opts?.checkDanger) {
      const danger = opts.checkDanger(ctx);
      if (danger) {
        ctx.log("warn", "检测到危险弹窗（" + danger + "），拒绝按普通弹窗关闭");
        return acted;
      }
    }
    if (opts?.beforeClose && opts.beforeClose(ctx)) {
      acted = true;
      continue;
    }
    if (allowConfirmYes && tapConfirmYes(ctx)) {
      ctx.sleep(420);
      acted = true;
      continue;
    }
    const close = findCenterClose(ctx, { includeContinueClose: true });
    if (close) {
      ctx.tapHit(close);
      ctx.sleep(350);
      acted = true;
      continue;
    }
    if (includeTopRight) {
      const top = findTopRightClose(ctx);
      if (top) {
        ctx.tapHit(top);
        ctx.sleep(350);
        acted = true;
        continue;
      }
    }
    break;
  }
  return acted;
}
