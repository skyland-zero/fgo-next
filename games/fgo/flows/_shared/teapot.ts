import type { FlowContext, Hit, Rect } from "../../types/fgo";
import { asEnum } from "./opts";

// 编队确认页「道具自动使用设定」茶壶开关（TS 骨架，参考 MaaFgo 茶壶识别方案）。
// 默认 teapot=skip 完全不触碰现有路径；启用 use/avoid 时静态 UI 一律走 mask 模板，缺模板 fail-closed。
// 使用方 flow.json 的 capabilities.templates 需包含 "teapot/"。

export const TEAPOT_MODES = ["skip", "use", "avoid"] as const;
export type TeapotMode = (typeof TEAPOT_MODES)[number];

export function parseTeapotMode(v: unknown): TeapotMode {
  return asEnum(v, TEAPOT_MODES, "skip");
}

export const TEAPOT_TMPL = {
  /** 外层自动道具栏：ON/OFF 两个状态条（裁自茶壶行，避免与风暴罐行混淆）。 */
  barOn: "teapot/bar_toggle_on",
  barOff: "teapot/bar_toggle_off",
  /** 无自动道具栏（关卡禁用道具）时的整栏模板。 */
  emptyBar: "teapot/empty_auto_items",
  /** 弹窗标题「道具自动使用设定」。 */
  popupTitle: "teapot/popup_title",
  /** 弹窗内茶壶行专属开关（仅裁茶壶行，禁止用风暴罐行）。 */
  switchOn: "teapot/switch_on",
  switchOff: "teapot/switch_off",
  popupClose: "teapot/popup_close",
} as const;

export const TEAPOT_ROI = {
  /** 初始 ROI 参考 MaaFgo 文档的 1280×720 编队页自动道具栏坐标，待国服实机校准。 */
  autoItems: { x: 750, y: 640, w: 185, h: 77 } as Rect,
  popup: { x: 250, y: 100, w: 780, h: 520 } as Rect,
} as const;

export const TEAPOT_TH = {
  /** 待实机正/负样本对拍后校准（SQDIFF_NORMED，越低越像）。 */
  ui: 0.08,
} as const;

export type TeapotOutcome = "skipped" | "already" | "changed" | "empty_bar" | "failed";

export interface TeapotResult {
  readonly ok: boolean;
  readonly outcome: TeapotOutcome;
  readonly reason?: string;
}

let confirmedTarget: "use" | "avoid" | null = null;

/** 任务 VM 内连续作战沿用已确认状态；新任务自动重置。 */
export function resetTeapotSession(): void {
  confirmedTarget = null;
}

interface Probe {
  readonly ok: boolean;
  readonly hit: Hit | null;
}

function tryMatch(ctx: FlowContext, name: string, th: number, roi: Rect): Probe {
  try {
    return { ok: true, hit: ctx.match(name, th, roi) };
  } catch (_e) {
    return { ok: false, hit: null };
  }
}

/** 只读预检 teapot/* 模板可加载（不要求当前帧命中任何状态）；缺失返回错误文本。 */
export function probeTeapotTemplates(ctx: FlowContext): string | null {
  try {
    ctx.refresh();
  } catch (e) {
    return `refresh_failed: ${String(e)}`;
  }
  return probeTemplates(ctx);
}

function probeTemplates(ctx: FlowContext): string | null {
  const checks: readonly { name: string; roi: Rect }[] = [
    { name: TEAPOT_TMPL.barOn, roi: TEAPOT_ROI.autoItems },
    { name: TEAPOT_TMPL.barOff, roi: TEAPOT_ROI.autoItems },
    { name: TEAPOT_TMPL.emptyBar, roi: TEAPOT_ROI.autoItems },
    { name: TEAPOT_TMPL.popupTitle, roi: TEAPOT_ROI.popup },
    { name: TEAPOT_TMPL.switchOn, roi: TEAPOT_ROI.popup },
    { name: TEAPOT_TMPL.switchOff, roi: TEAPOT_ROI.popup },
    { name: TEAPOT_TMPL.popupClose, roi: TEAPOT_ROI.popup },
  ];
  for (const c of checks) {
    const p = tryMatch(ctx, c.name, TEAPOT_TH.ui, c.roi);
    if (!p.ok) return `templates_pending: ${c.name}`;
  }
  return null;
}

function closePopup(ctx: FlowContext): boolean {
  const close = tryMatch(ctx, TEAPOT_TMPL.popupClose, TEAPOT_TH.ui, TEAPOT_ROI.popup);
  if (!close.ok || !close.hit) return false;
  ctx.tapHit(close.hit);
  ctx.sleep(350);
  return true;
}

/**
 * 在编队确认页、点击「开始战斗」前确认茶壶开关为目标状态。
 * - skip：直接返回，不抓帧不识别（现有流程零影响）。
 * - use/avoid：仅当状态不明确、模板缺失、开关复核失败时 fail-closed；
 *   无自动道具栏（关卡禁用道具）时放行当前场，不写入会话缓存。
 */
export function ensureTeapotForBattle(ctx: FlowContext, mode: TeapotMode): TeapotResult {
  if (mode === "skip") return { ok: true, outcome: "skipped" };
  if (confirmedTarget === mode) return { ok: true, outcome: "already" };

  try {
    ctx.refresh();
  } catch (e) {
    return { ok: false, outcome: "failed", reason: `refresh_failed: ${String(e)}` };
  }
  const missing = probeTemplates(ctx);
  if (missing) {
    return { ok: false, outcome: "failed", reason: missing };
  }

  const barOn = ctx.match(TEAPOT_TMPL.barOn, TEAPOT_TH.ui, TEAPOT_ROI.autoItems);
  const barOff = ctx.match(TEAPOT_TMPL.barOff, TEAPOT_TH.ui, TEAPOT_ROI.autoItems);
  if (!barOn && !barOff) {
    if (ctx.match(TEAPOT_TMPL.emptyBar, TEAPOT_TH.ui, TEAPOT_ROI.autoItems)) {
      ctx.log("info", "teapot: 当前关卡无自动道具栏，跳过茶壶设置");
      return { ok: true, outcome: "empty_bar" };
    }
    return { ok: false, outcome: "failed", reason: "unknown_auto_item_bar" };
  }
  if (barOn && barOff) {
    return { ok: false, outcome: "failed", reason: "conflict_bar_on_off" };
  }

  const wantOn = mode === "use";
  const firstOn = barOn !== null;
  if (firstOn === wantOn) {
    confirmedTarget = mode;
    return { ok: true, outcome: "already" };
  }

  // 点外层状态条打开/切换；点击必须来自识别命中。
  const barHit = firstOn ? barOn : barOff;
  if (!barHit) return { ok: false, outcome: "failed", reason: "bar_hit_missing" };
  ctx.tapHit(barHit);
  ctx.sleep(450);
  ctx.refresh();

  const popupTitle = ctx.match(TEAPOT_TMPL.popupTitle, TEAPOT_TH.ui, TEAPOT_ROI.popup);
  if (popupTitle) {
    const swOn = tryMatch(ctx, TEAPOT_TMPL.switchOn, TEAPOT_TH.ui, TEAPOT_ROI.popup);
    const swOff = tryMatch(ctx, TEAPOT_TMPL.switchOff, TEAPOT_TH.ui, TEAPOT_ROI.popup);
    if (!swOn.ok || !swOff.ok) {
      closePopup(ctx);
      return { ok: false, outcome: "failed", reason: "templates_pending: teapot/switch_*" };
    }
    if (swOn.hit && swOff.hit) {
      closePopup(ctx);
      return { ok: false, outcome: "failed", reason: "conflict_switch_on_off" };
    }
    if (!swOn.hit && !swOff.hit) {
      closePopup(ctx);
      return { ok: false, outcome: "failed", reason: "teapot_switch_missing" };
    }
    const swIsOn = swOn.hit !== null;
    if (swIsOn !== wantOn) {
      const swHit = swIsOn ? swOn.hit : swOff.hit;
      if (!swHit) {
        closePopup(ctx);
        return { ok: false, outcome: "failed", reason: "switch_hit_missing" };
      }
      ctx.tapHit(swHit);
      ctx.sleep(450);
      ctx.refresh();
      const reOn = ctx.match(TEAPOT_TMPL.switchOn, TEAPOT_TH.ui, TEAPOT_ROI.popup);
      const reOff = ctx.match(TEAPOT_TMPL.switchOff, TEAPOT_TH.ui, TEAPOT_ROI.popup);
      if ((reOn !== null) === (reOff !== null) || (reOn !== null) !== wantOn) {
        closePopup(ctx);
        return { ok: false, outcome: "failed", reason: "switch_verify_failed" };
      }
    }
    if (!closePopup(ctx)) {
      return { ok: false, outcome: "failed", reason: "popup_close_missing" };
    }
    ctx.sleep(350);
    ctx.refresh();
  }

  // 复核外层状态条确实达到目标态后才缓存成功。
  const verifyOn = ctx.match(TEAPOT_TMPL.barOn, TEAPOT_TH.ui, TEAPOT_ROI.autoItems);
  const verifyOff = ctx.match(TEAPOT_TMPL.barOff, TEAPOT_TH.ui, TEAPOT_ROI.autoItems);
  if ((verifyOn !== null) === (verifyOff !== null)) {
    return { ok: false, outcome: "failed", reason: "bar_verify_conflict" };
  }
  const finalOn = verifyOn !== null;
  if (finalOn !== wantOn) {
    return { ok: false, outcome: "failed", reason: "bar_verify_failed" };
  }
  confirmedTarget = mode;
  return { ok: true, outcome: "changed" };
}
