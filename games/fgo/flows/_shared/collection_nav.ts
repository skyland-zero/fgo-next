import type { FlowContext, Rect } from "../../types/fgo";
import { isMainInterface } from "./screen";
import { scrollToTop } from "./scrollbar";
import { isRegionStill, swipeRect } from "./list_nav";
import { ensureFinestList } from "./list_scale";

// 灵基一览（小图标仓库页）导航与列表准备（自 task_scan.zig enterInventory/prepareList/
// prepareEquipList 移植，模板与 ROI 逐字同源）：进池 → 筛选重置（回到初始设定）→ 决定 → 回顶部。
// 筛选重置失败一律 fail-closed，禁止在未知筛选下扫描（可能少扫残缺结果）。

export const FULL_SCREEN: Rect = { x: 0, y: 0, w: 1280, h: 720 };

const R = {
  menu: { x: 1089, y: 599, w: 191, h: 86 } as Rect,
  formation: { x: 185, y: 521, w: 235, h: 178 } as Rect,
  servantEntry: { x: 640, y: 67, w: 598, h: 526 } as Rect,
  iconSmall: { x: 2, y: 598, w: 110, h: 122 } as Rect,
  iconScaleBtn: { x: 19, y: 670, w: 11, h: 10 } as Rect,
  filterToggle: { x: 972, y: 122, w: 19, h: 10 } as Rect,
  filterBtnSearch: { x: 800, y: 80, w: 300, h: 110 } as Rect,
  filterPanelTop: { x: 1135, y: 99, w: 1, h: 1 } as Rect,
  filterBottomBar: { x: 0, y: 590, w: 1280, h: 100 } as Rect,
  listResetBtn: { x: 1231, y: 186, w: 21, h: 6 } as Rect,
  equipTab: { x: 269, y: 118, w: 46, h: 21 } as Rect,
  equipTabRoi: { x: 202, y: 98, w: 168, h: 61 } as Rect,
  servantTab: { x: 81, y: 118, w: 46, h: 21 } as Rect,
  servantTabRoi: { x: 14, y: 98, w: 168, h: 61 } as Rect,
  closeBtn: { x: 8, y: 8, w: 262, h: 68 } as Rect,
  listRegion: { x: 70, y: 165, w: 1160, h: 530 } as Rect,
} as const;

export const INV_TAB_COUNT_ROIS = {
  servant: { x: 14, y: 126, w: 168, h: 32 } as Rect,
  equip: { x: 202, y: 126, w: 168, h: 32 } as Rect,
} as const;

const TH = {
  template: 0.14,
  menu: 0.03,
  formation: 0.05,
  servantEntry: 0.03,
  panelButton: 0.05,
  filterActive: 0.01,
  filterBlue: 0.03,
} as const;

function refreshOk(ctx: FlowContext): boolean {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}

export function smallIconsVisible(ctx: FlowContext): boolean {
  return ctx.match("inventory/icon_scale_small", TH.template, R.iconSmall) !== null;
}

/// 主界面 → MENU 抽屉 → 编队 → 灵基一览，并切到小图标；已在列表页时直接返回 true。
export function enterServantList(ctx: FlowContext): boolean {
  const start = Date.now();
  let entered = false;
  while (!ctx.cancelled()) {
    if (Date.now() - start > 20000) {
      ctx.log("error", "进入灵基一览超时（已进入但缩放未确认），保留现场");
      return false;
    }
    if (!refreshOk(ctx)) return false;
    if (smallIconsVisible(ctx)) return true;
    if (entered) {
      ctx.tapRoi(R.iconScaleBtn);
      ctx.sleep(1000);
      continue;
    }
    const formHit = ctx.match("inventory/formation", TH.formation, R.formation);
    if (formHit) {
      ctx.tapHit(formHit);
      ctx.sleep(1000);
      continue;
    }
    const entryHit = ctx.match("inventory/servant_list_entry", TH.servantEntry, R.servantEntry);
    if (entryHit) {
      ctx.tapHit(entryHit);
      entered = true;
      ctx.sleep(1500);
      continue;
    }
    const menuHit = ctx.match("inventory/menu", TH.menu, R.menu);
    if (menuHit) {
      ctx.tapHit(menuHit);
      ctx.sleep(1000);
      continue;
    }
    if (isMainInterface(ctx) && !entered) {
      ctx.log("warn", "主界面未识别到 MENU 抽屉，无法进入灵基一览");
      return false;
    }
    if (Date.now() - start > 20000) {
      ctx.log("error", "进入灵基一览超时，保留现场");
      return false;
    }
    ctx.sleep(500);
  }
  return false;
}

/// 筛选面板可见判定：底部按钮条内同时严格命中「回到初始设定」+「决定」（Zig 实测真值约 0.024/0.005）。
export function inventoryFilterPanelVisible(ctx: FlowContext): boolean {
  if (ctx.match("inventory/filter_reset", TH.panelButton, R.filterBottomBar) === null) return false;
  if (ctx.match("inventory/filter_confirm", TH.panelButton, R.filterBottomBar) === null) return false;
  return true;
}

export function openInventoryFilterPanel(ctx: FlowContext): boolean {
  if (inventoryFilterPanelVisible(ctx)) return true;
  const hit =
    ctx.match("enhance/filter_btn_active", TH.filterActive, R.filterBtnSearch) ||
    ctx.match("inventory/filter_btn_blue", TH.filterBlue, R.filterBtnSearch);
  if (hit) ctx.tapHit(hit);
  else ctx.tapRoi(R.filterToggle);
  ctx.sleep(1000);
  if (!refreshOk(ctx)) return false;
  if (!inventoryFilterPanelVisible(ctx)) {
    ctx.sleep(700);
    if (!refreshOk(ctx)) return false;
  }
  return inventoryFilterPanelVisible(ctx);
}

/// 已打开筛选面板时执行「回到初始设定 → 决定」并复核面板关闭。
export function resetInventoryFilter(ctx: FlowContext): boolean {
  ctx.tapRoi(R.filterPanelTop);
  ctx.sleep(500);
  if (!refreshOk(ctx)) return false;
  const resetHit = ctx.match("inventory/filter_reset", TH.template, FULL_SCREEN);
  if (!resetHit) {
    ctx.log("error", "筛选面板未找到「回到初始设定」按钮，保留现场");
    return false;
  }
  ctx.tapHit(resetHit);
  ctx.sleep(500);
  if (!refreshOk(ctx)) return false;
  const confirmHit = ctx.match("inventory/filter_confirm", TH.template, FULL_SCREEN);
  if (!confirmHit) {
    ctx.log("error", "筛选面板未找到「决定」按钮，保留现场");
    return false;
  }
  ctx.tapHit(confirmHit);
  ctx.sleep(1000);
  if (!refreshOk(ctx)) return false;
  return !inventoryFilterPanelVisible(ctx);
}

/// 滚动条滑块贴顶均色证据：滑块为亮金白条（顶部实测均色约 R155/G167），轨道背景约 R42-91。
function thumbNearTop(ctx: FlowContext): boolean {
  for (const y of [176, 192, 206]) {
    const c = ctx.avgColor({ x: 1238, y, w: 36, h: 12 });
    if (c.r > 120 && c.g > 130) return true;
  }
  return false;
}

/// 列表回顶部：先点顶部复位小条，再用滚动条拖动（可用时），最后内容上滑循环到滑块贴顶/静止。
/// 列表scroll位置会被游戏按页签记住（实测从底部记忆位置回顶需数十次上滑），固定少量上滑会假到顶漏扫顶部。
export function ensureListTop(ctx: FlowContext): boolean {
  ctx.tapRoi(R.listResetBtn);
  ctx.sleep(1200);
  if (!refreshOk(ctx)) return false;
  const r = scrollToTop(ctx, { shouldContinue: () => smallIconsVisible(ctx) });
  if (r === "left_page") return false;
  if (r === "reached") return smallIconsVisible(ctx);
  let still = 0;
  for (let i = 0; i < 80; i++) {
    if (ctx.cancelled()) return false;
    ctx.refresh();
    if (thumbNearTop(ctx)) return smallIconsVisible(ctx);
    const before = ctx.snapshot(R.listRegion);
    swipeRect(ctx, R.listRegion, 0.18, 0.82, 400);
    ctx.sleep(600);
    if (!refreshOk(ctx)) return false;
    if (isRegionStill(ctx, before, R.listRegion, 0.01)) {
      still++;
      if (still >= 3) break;
    } else {
      still = 0;
    }
  }
  ctx.refresh();
  return smallIconsVisible(ctx) && (thumbNearTop(ctx) || still >= 3);
}

function servantTabSelected(ctx: FlowContext): boolean {
  const c = ctx.avgColor(R.servantTabRoi);
  return c.r > 140 && c.r - c.b > 35;
}

/// 确保当前在「从者」页签（上次停留在礼装页时自动切回；页签中心由已确认列表页布局派生）。
export function ensureServantTab(ctx: FlowContext): boolean {
  if (!smallIconsVisible(ctx)) return false;
  if (servantTabSelected(ctx)) return true;
  for (let i = 0; i < 6; i++) {
    if (ctx.cancelled()) return false;
    ctx.tapRoi(R.servantTab);
    ctx.sleep(1200);
    if (!refreshOk(ctx)) return false;
    if (smallIconsVisible(ctx) && servantTabSelected(ctx)) return true;
  }
  ctx.log("error", "未能切到从者页签，保留现场");
  return false;
}

/// 关闭灵基一览回上一层（左上「关闭」按钮；列表页已由小图标模板确认后才点）。
export function closeServantList(ctx: FlowContext): boolean {
  if (!refreshOk(ctx) || !smallIconsVisible(ctx)) return false;
  ctx.tapRoi(R.closeBtn);
  ctx.sleep(1200);
  return refreshOk(ctx);
}

/// 确保最密档（左下角紧密度切换到最密再识别）：小图标模板命中即确认；
/// 未命中时用 list_scale 三档检测循环切换（模板证据驱动），仍无法确认则 fail-closed。
export function ensureFinestIcons(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (smallIconsVisible(ctx)) return true;
  if (!ensureFinestList(ctx)) {
    ctx.log("error", "紧密度未能切到最密档（小图标），保留现场");
    return false;
  }
  ctx.refresh();
  return smallIconsVisible(ctx);
}

/// 从者页准备：小图标确认 → 切从者页签 → 打开筛选 → 重置 → 回顶部（Zig prepareList 同序）。
export function prepareServantList(ctx: FlowContext): boolean {
  if (!refreshOk(ctx) || !smallIconsVisible(ctx)) {
    ctx.log("error", "当前不是小图标灵基一览仓库页，保留现场");
    return false;
  }
  if (!ensureFinestIcons(ctx)) return false;
  if (!ensureServantTab(ctx)) return false;
  if (!openInventoryFilterPanel(ctx)) {
    ctx.log("error", "筛选面板未能打开，保留现场");
    return false;
  }
  if (!resetInventoryFilter(ctx)) return false;
  if (!refreshOk(ctx) || !smallIconsVisible(ctx)) {
    ctx.log("error", "筛选后小图标布局丢失，保留现场");
    return false;
  }
  return ensureListTop(ctx);
}

/// 礼装页准备：同从者页重置链（Zig prepareEquipList 同序；羁绊筛选未校准，按全部四五星页口径）。
export function prepareEquipList(ctx: FlowContext): boolean {
  if (!refreshOk(ctx) || !smallIconsVisible(ctx)) {
    ctx.log("error", "当前不是小图标灵基一览礼装页，保留现场");
    return false;
  }
  if (!ensureFinestIcons(ctx)) return false;
  if (!openInventoryFilterPanel(ctx)) {
    ctx.log("error", "礼装筛选面板未能打开，保留现场");
    return false;
  }
  if (!resetInventoryFilter(ctx)) return false;
  if (!refreshOk(ctx) || !smallIconsVisible(ctx)) return false;
  return ensureListTop(ctx);
}

function equipTabSelected(ctx: FlowContext): boolean {
  // Zig 用 HSV 橙色像素占比>=0.35；TS 只有区域均色近似：选中页签为橙金底（R 高且 R-B 大）。
  const c = ctx.avgColor(R.equipTabRoi);
  ctx.log("debug", "礼装页签均色 r=" + Math.round(c.r) + " g=" + Math.round(c.g) + " b=" + Math.round(c.b));
  return c.r > 140 && c.r - c.b > 35;
}

/// 切到礼装仓库页签（顶部页签中心已识别矩形派生；切换后以页签选中色 + 小图标复核）。
export function switchToEquipPage(ctx: FlowContext): boolean {
  if (!smallIconsVisible(ctx)) return false;
  for (let i = 0; i < 12; i++) {
    if (ctx.cancelled()) return false;
    ctx.tapRoi(R.equipTab);
    ctx.sleep(1200);
    if (!refreshOk(ctx)) return false;
    if (smallIconsVisible(ctx) && equipTabSelected(ctx)) return true;
  }
  ctx.log("error", "未能切换到礼装仓库页，保留现场");
  return false;
}
