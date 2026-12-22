import type { FlowContext, Rect } from "../../types/fgo";
import {
  closeServantList,
  enterServantList,
  INV_TAB_COUNT_ROIS,
  smallIconsVisible,
  switchToEquipPage,
} from "./collection_nav";
import { isMainInterface, returnToMain } from "./screen";

// 概念礼装容量探针（灵基一览 → 礼装页签顶部「持有概念礼装：used/cap」OCR）与
// 「概念礼装数已超上限」弹窗识别。日常 / 搓丸子共用；只读容量，不改变库存。
// 使用方 flow.json capabilities.templates 需包含：
//   inventory/, menu, menu_cn, 后退按钮, enhance/, networkerror, scrollbar/, bond_fill/, grand/
// 且 ocr=true。

export interface EquipCapacity {
  readonly used: number;
  readonly cap: number;
  readonly free: number;
}

const EQUIP_FULL_ROI = {
  title: { x: 400, y: 120, w: 480, h: 100 } as Rect,
  close: { x: 450, y: 480, w: 380, h: 200 } as Rect,
} as const;

const EQUIP_FULL_TH = {
  title: 0.06,
  close: 0.08,
} as const;

function refreshOk(ctx: FlowContext): boolean {
  try {
    ctx.refresh();
    return true;
  } catch (_e) {
    return false;
  }
}

/** 解析 OCR 的 used/cap 文本（支持全角/逗号/前后缀文案）。 */
export function parseCapacityFraction(raw: string): { used: number; cap: number } | null {
  const s = String(raw ?? "")
    .normalize("NFKC")
    .replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 0xff10 + 48))
    .replace(/[，、\s]+/g, "");
  const m = s.match(/(\d{1,3}(?:,\d{3})+|\d+)\/(\d{1,3}(?:,\d{3})+|\d+)/);
  if (!m) return null;
  const used = parseInt(m[1].replace(/,/g, ""), 10);
  const cap = parseInt(m[2].replace(/,/g, ""), 10);
  if (!isFinite(used) || !isFinite(cap) || cap <= 0 || used < 0 || used > cap) return null;
  return { used, cap };
}

/** 读取当前已打开的灵基一览礼装页签容量（要求 smallIconsVisible，OCR 最多重试 4 次）。 */
export function readEquipTabCount(ctx: FlowContext): EquipCapacity | null {
  if (!refreshOk(ctx) || !smallIconsVisible(ctx)) return null;
  for (let i = 0; i < 4; i++) {
    try {
      const txt = ctx.ocr(INV_TAB_COUNT_ROIS.equip);
      const pair = parseCapacityFraction(txt);
      ctx.log("debug", "礼装容量 OCR=" + JSON.stringify(txt) + " => " + (pair ? pair.used + "/" + pair.cap : "未解析"));
      if (pair) return { used: pair.used, cap: pair.cap, free: pair.cap - pair.used };
    } catch (_e) {
      // retry
    }
    ctx.sleep(180);
    if (!refreshOk(ctx)) return null;
  }
  return null;
}

/**
 * 从任意界面探测礼装栏位容量：确保主界面 → 灵基一览 → 礼装页签 → OCR → 关闭列表回主界面。
 * 任何一步失败返回 null（不猜容量，不把界面留在半途；能返回则尽力返回主界面）。
 */
export function probeEquipCapacity(ctx: FlowContext): EquipCapacity | null {
  if (!refreshOk(ctx)) return null;
  if (!isMainInterface(ctx)) {
    if (!returnToMain(ctx, { maxSteps: 6, stepSleepMs: 900, refresh: () => refreshOk(ctx) })) {
      ctx.log("warn", "equip_capacity: 未能回到主界面，跳过容量探测");
      return null;
    }
  }
  if (!enterServantList(ctx)) {
    ctx.log("warn", "equip_capacity: 未能进入灵基一览，跳过容量探测");
    returnToMain(ctx, { maxSteps: 4, stepSleepMs: 900, refresh: () => refreshOk(ctx) });
    return null;
  }
  let cap: EquipCapacity | null = null;
  if (switchToEquipPage(ctx)) {
    cap = readEquipTabCount(ctx);
  } else {
    ctx.log("warn", "equip_capacity: 未能切换到礼装页签");
  }
  if (smallIconsVisible(ctx)) closeServantList(ctx);
  if (!isMainInterface(ctx)) {
    returnToMain(ctx, { maxSteps: 6, stepSleepMs: 900, refresh: () => refreshOk(ctx) });
  }
  if (cap) {
    ctx.log("info", `equip_capacity: 礼装栏位 ${cap.used}/${cap.cap}（空闲 ${cap.free}）`);
  }
  return cap;
}

/** 「概念礼装数已超上限。」弹窗标题识别（局部模板）。 */
export function isEquipStorageFullPopup(ctx: FlowContext): boolean {
  return ctx.match("grand/ce_full_title", EQUIP_FULL_TH.title, EQUIP_FULL_ROI.title) !== null;
}

/** 关闭礼装满包弹窗（只点识别到的关闭按钮；未命中不盲点）。 */
export function dismissEquipStorageFullPopup(ctx: FlowContext): boolean {
  const close =
    ctx.match("enhance/close_btn", EQUIP_FULL_TH.close, EQUIP_FULL_ROI.close) ||
    ctx.match("popup/close_text", 0.15, EQUIP_FULL_ROI.close);
  if (!close) return false;
  ctx.tapHit(close);
  ctx.sleep(700);
  return true;
}
