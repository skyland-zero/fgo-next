import type { FlowContext, Hit, Rect } from "../../types/fgo";
import {
  CRAFT_ESSENCE_ROI as R,
  CRAFT_ESSENCE_TMPL as T,
  CRAFT_ESSENCE_TH as TH,
  computeReliefBatches,
  gridCellCenter,
  gridCellHeaderRoi,
  gridCellRect,
  isCompletedBombByMax,
  isExpPacketMaterial,
  isIncompleteMlbBomb,
  isRawOneStar,
  limitBreakFromMax,
  matchLowStarEquipByName,
  materialAllowed,
  maxLevelFor,
  normalizeDigitsText,
  normalizeEquipName,
  parseLevelText,
  parseNumberText,
  rarityFromMaxLevel,
  type CraftEssenceCard,
  type CraftEssenceOptions,
  type ParsedLevel,
} from "./craft_essence";
import { probeEquipCapacity, type EquipCapacity } from "./equip_capacity";
import { ensureFinestList } from "./list_scale";
import { handleNetworkError, isMainInterface, returnToMain } from "./screen";
import { findScrollbarThumb, isScrollbarAtTop, scrollToTop } from "./scrollbar";

// 搓丸子页面适配状态机（fast + qp_efficient）。
// 模板/ROI 来源：MaaFgo expball_action.py + 搓丸子*.json（AGPL-3.0）与
// fgo-davinci-workshop craft-essence-enhancement（MIT）语义；MuMu 国服 1280x720 实机校准。
// 安全：静态 UI 只用局部模板；OCR 仅读动态名称/等级/数值/计数；所有点击由命中或已核验格子中心派生；
// 预算/身份/费用/增长任一无法确认即 fail-closed。

const X = {
  synthTitle: { x: 1100, y: 0, w: 180, h: 110 } as Rect,
  menuIcon: { x: 300, y: 500, w: 400, h: 220 } as Rect,
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 } as Rect,
  backBtn: { x: 0, y: 0, w: 230, h: 100 } as Rect,
  closeTopLeft: { x: 0, y: 0, w: 260, h: 110 } as Rect,
  zoom: { x: 2, y: 598, w: 110, h: 122 } as Rect,
  centerPopup: { x: 240, y: 120, w: 800, h: 480 } as Rect,
  popupDecide: { x: 620, y: 480, w: 520, h: 210 } as Rect,
  overflowClose: { x: 480, y: 520, w: 360, h: 140 } as Rect,
  recommendCloseNav: { x: 300, y: 590, w: 320, h: 90 } as Rect,
  textRegion: { x: 240, y: 120, w: 850, h: 420 } as Rect,
  listRegion: { x: 70, y: 170, w: 930, h: 530 } as Rect,
  listBottomMarker: { x: 985, y: 660, w: 60, h: 55 } as Rect,
  synthScroll: {
    trackRoi: { x: 1216, y: 80, w: 64, h: 250 } as Rect,
    topTipRoi: { x: 1230, y: 84, w: 50, h: 44 } as Rect,
    threshold: 0.02,
    maxDrags: 2,
    swipeMs: 300,
    settleMs: 300,
  },
  listScroll: {
    trackRoi: { x: 985, y: 145, w: 55, h: 530 } as Rect,
    topTipRoi: { x: 985, y: 185, w: 55, h: 75 } as Rect,
    bottomTipRoi: { x: 985, y: 600, w: 55, h: 75 } as Rect,
    threshold: 0.02,
    maxDrags: 3,
    swipeMs: 450,
    settleMs: 500,
  },
  panelScroll: {
    trackRoi: { x: 1090, y: 80, w: 100, h: 580 } as Rect,
    topTipRoi: { x: 1090, y: 95, w: 100, h: 40 } as Rect,
    threshold: 0.02,
    maxDrags: 3,
    swipeMs: 240,
    settleMs: 180,
  },
} as const;

const EXTRA_T = {
  confirmTitle: "craft_essence/confirm_title",
  confirmTitleCompact: "craft_essence/confirm_title_compact",
  upgradedWarning: "craft_essence/upgraded_warning",
  tapHint: "craft_essence/tap_hint",
  filterTitle: "craft_essence/filter_title",
  recommendTitleAlt: "craft_essence/recommend_title_alt",
  recommendEmptyAlt: "craft_essence/recommend_empty_alt",
  selectedFrame: "craft_essence/selected_frame",
  scrollBottom: "craft_essence/scroll_bottom",
} as const;

export interface CardObs {
  readonly name: string;
  readonly equipId: string;
  readonly rarity: number;
  readonly current: number;
  readonly maxLevel: number;
  readonly limitBreak: number;
  readonly locked: boolean;
  readonly marked: boolean;
}

interface ScannedCell {
  readonly page: number;
  readonly row: number;
  readonly col: number;
  readonly obs: CardObs;
}

interface RunState {
  batches: number;
  committedQp: number;
  freedEstimate: number;
  completedBombs: number;
  manualSelections: number;
}

export interface CraftEssenceRunResult {
  readonly ok: boolean;
  readonly outcome: "completed" | "stopped" | "failed" | "dry_run" | "pending_templates";
  readonly reason?: string;
  readonly batches: number;
  readonly completedBombs: number;
  readonly committedQp: number;
  readonly freedEstimate: number;
}

// ---------------------------------------------------------------------------
// 基础工具
// ---------------------------------------------------------------------------

function refreshOk(ctx: FlowContext): boolean {
  try {
    ctx.refresh();
    return true;
  } catch (_e) {
    return false;
  }
}

function check(ctx: FlowContext): void {
  if (ctx.cancelled()) throw new Error("cancelled");
}

function waitFor(ctx: FlowContext, cond: () => boolean, timeoutMs: number, intervalMs = 120): boolean {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    check(ctx);
    if (!refreshOk(ctx)) return false;
    if (handleNetworkError(ctx)) continue;
    if (cond()) return true;
    if (Date.now() >= deadline) return false;
    ctx.sleep(intervalMs);
  }
}

function tapTemplate(ctx: FlowContext, name: string, th: number, roi: Rect): Hit | null {
  const hit = ctx.match(name, th, roi);
  if (!hit) return null;
  ctx.tapHit(hit);
  return hit;
}

function longPressAt(ctx: FlowContext, cx: number, cy: number, holdMs = 1500): void {
  const nx = cx / 1280;
  const ny = cy / 720;
  // MuMu swipeHold：按下->原地两步->保持 holdMs->抬手；等价长按预览。
  ctx.swipe(nx, ny, nx, ny, 32, holdMs);
}

function shortText(raw: string, maxLen = 80): string {
  const s = String(raw ?? "").replace(/\s+/g, " ").trim();
  return s.length > maxLen ? s.slice(0, maxLen) + "…" : s;
}

// ---------------------------------------------------------------------------
// 模板预检
// ---------------------------------------------------------------------------

const PREFLIGHT: readonly (readonly [string, Rect])[] = [
  [T.ceUpBar, R.ceUpBar],
  [T.pageTitle, R.pageTitle],
  [T.materialTitle, R.materialTitle],
  [T.listMark, R.listMark],
  [T.detailClose, R.detailClose],
  [T.lockOn, R.detailLock],
  [T.lockOff, R.detailLock],
  [T.cardEmptyA, gridCellRect(0, 0)],
  [T.cardEmptyB, gridCellRect(0, 0)],
  [EXTRA_T.selectedFrame, gridCellRect(0, 0)],
  [T.cardMarked, R.detailMarked],
  [T.recommendBtn, R.recommendBtn],
  [T.recommendTitle, R.recommendTitle],
  [T.recommendClose, R.recommendClose],
  [T.recommendExecute, R.recommendExecute],
  [T.autoToggleOff, R.autoToggle],
  [T.autoToggleOn, R.autoToggle],
  [T.recommendEmpty, R.recommendEmpty],
  [T.upgradeBtn, R.upgradeBtn],
  [T.clearBtn, R.clearBtn],
  [T.decideBtn, R.materialDecide],
  [T.decideAlt, R.materialDecide],
  [T.noMaterial, X.centerPopup],
  [T.star1Off, R.star1Off],
  [T.star2Off, R.star2Off],
  [T.star1On, R.star1On],
  [T.star2On, R.star2On],
  [T.filterActive, R.filterBtn],
  [T.filterBlue, R.filterBtn],
  [T.filterDecide, R.filterDecide],
  [T.filterReset, R.filterReset],
  [T.slotMark, R.slotMark],
  [T.clearAll, R.clearAll],
  [T.backMenu, R.baseBackMenu],
  [T.reselect, R.reselect],
  [T.interfaceMark, R.basePanelPlus],
  [T.closeBtn, X.closeTopLeft],
  ["enhance/menu_enhance_icon", X.menuIcon],
  ["enhance/synth_title", X.synthTitle],
  ["enhance/overflow_close", X.overflowClose],
  ["menu", X.mainMenu],
  ["menu_cn", X.mainMenu],
  ["后退按钮", X.backBtn],
  ["networkerror", { x: 703, y: 529, w: 271, h: 68 }],
  ["inventory/icon_scale_small", X.zoom],
  ["scrollbar/thumb_top", X.listScroll.trackRoi],
  [T.ceFullTitle, R.ceFullTitle],
  [EXTRA_T.confirmTitle, R.confirmTitle],
  [T.confirmCancel, R.confirmCancel],
  [EXTRA_T.upgradedWarning, R.upgradedWarning],
  [T.warnSliderLocked, R.warnSlider],
  [T.warnSliderUnlocked, R.warnSlider],
  [T.warnDecide, R.warnDecide],
  [T.warnCancel, R.warnCancel],
  [EXTRA_T.tapHint, R.resultTapHint],
  [EXTRA_T.scrollBottom, X.listBottomMarker],
];

function preflightTemplates(ctx: FlowContext): string[] {
  const missing: string[] = [];
  for (const [name, roi] of PREFLIGHT) {
    try {
      ctx.match(name, 1.0, roi);
    } catch (_e) {
      if (missing.indexOf(name) < 0) missing.push(name);
    }
  }
  return missing;
}

// ---------------------------------------------------------------------------
// 页面识别 / 导航
// ---------------------------------------------------------------------------

function isCraftTitle(ctx: FlowContext): boolean {
  return ctx.match(T.pageTitle, TH.pageTitle, R.pageTitle) !== null;
}

function isCraftSelectedPage(ctx: FlowContext): boolean {
  return isCraftTitle(ctx) && ctx.match(T.recommendBtn, TH.recommendBtn, R.recommendBtn) !== null;
}

function isEmptyCePage(ctx: FlowContext): boolean {
  return isCraftTitle(ctx) && ctx.match(T.interfaceMark, TH.interfaceMark, R.basePanelPlus) !== null;
}

function isBaseOrMaterialList(ctx: FlowContext): boolean {
  return ctx.match(T.listMark, TH.listMark, R.listMark) !== null;
}

function isMaterialListPage(ctx: FlowContext): boolean {
  return isBaseOrMaterialList(ctx) && ctx.match(T.materialTitle, TH.materialTitle, R.materialTitle) !== null;
}

function isBaseListPage(ctx: FlowContext): boolean {
  return isBaseOrMaterialList(ctx) && ctx.match(T.materialTitle, TH.materialTitle, R.materialTitle) === null;
}

function isAnyCraftPage(ctx: FlowContext): boolean {
  return isCraftTitle(ctx) && (isCraftSelectedPage(ctx) || isEmptyCePage(ctx) || isBaseOrMaterialList(ctx));
}

function isSynthPage(ctx: FlowContext): boolean {
  return ctx.match("enhance/synth_title", 0.05, X.synthTitle) !== null;
}

function ensureAtCraftRoot(ctx: FlowContext): void {
  if (!refreshOk(ctx)) throw new Error("刷新画面失败");
  if (isAnyCraftPage(ctx)) return;
  const deadline = Date.now() + 90000;
  let menuTappedAt = 0;
  for (;;) {
    check(ctx);
    if (!refreshOk(ctx)) throw new Error("刷新画面失败");
    if (handleNetworkError(ctx)) continue;
    if (isAnyCraftPage(ctx)) return;
    if (filterPanelOpen(ctx)) {
      ctx.log("info", "craft_essence: 检测到残留筛选面板，恢复初始筛选并关闭");
      dismissStrayFilterPanel(ctx);
      continue;
    }
    if (isSynthPage(ctx)) {
      const bar = ctx.match(T.ceUpBar, TH.entry, R.ceUpBar);
      if (bar) {
        ctx.tapHit(bar);
        ctx.sleep(1700);
        continue;
      }
      if (tapTemplate(ctx, "enhance/notice_close", 0.05, { x: 1180, y: 0, w: 100, h: 110 })) {
        ctx.sleep(700);
        continue;
      }
      const r = scrollToTop(ctx, X.synthScroll);
      if (r === "fallback") {
        ctx.swipe(900 / 1280, 220 / 720, 900 / 1280, 520 / 720, 450);
        ctx.sleep(500);
      } else {
        ctx.sleep(250);
      }
      continue;
    }
    // 菜单抽屉已打开：强化入口优先于主界面菜单按钮，避免反复开关抽屉
    const ei = ctx.match("enhance/menu_enhance_icon", 0.14, X.menuIcon);
    if (ei) {
      ctx.tapHit(ei);
      ctx.sleep(1600);
      continue;
    }
    // 残留弹窗/推荐对话框
    if (tapTemplate(ctx, "enhance/overflow_close", 0.05, X.overflowClose)) {
      ctx.sleep(700);
      continue;
    }
    if (tapTemplate(ctx, T.recommendClose, TH.recommendClose, R.recommendClose)) {
      ctx.sleep(700);
      continue;
    }
    if (tapTemplate(ctx, "enhance/recommend_close", 0.04, X.recommendCloseNav)) {
      ctx.sleep(700);
      continue;
    }
    if (tapTemplate(ctx, T.closeBtn, TH.closeBtn, X.centerPopup)) {
      ctx.sleep(600);
      continue;
    }
    if (tapTemplate(ctx, T.backMenu, TH.backMenu, R.baseBackMenu)) {
      ctx.sleep(1000);
      continue;
    }
    if (tapTemplate(ctx, "后退按钮", 0.04, X.backBtn)) {
      ctx.sleep(1000);
      continue;
    }
    if (isMainInterface(ctx) && Date.now() - menuTappedAt > 2500) {
      const m =
        ctx.match("inventory/menu", 0.03, { x: 1089, y: 599, w: 191, h: 86 }) ||
        ctx.match("menu_cn", 0.05, X.mainMenu) ||
        ctx.match("menu", 0.05, X.mainMenu);
      if (m) {
        menuTappedAt = Date.now();
        ctx.tapHit(m);
        ctx.sleep(800);
        // 等抽屉出现强化入口（若抽屉已开但未命中，下一轮继续识别，不重复点菜单）
        waitFor(ctx, () => ctx.match("enhance/menu_enhance_icon", 0.14, X.menuIcon) !== null, 2200, 180);
        continue;
      }
    }
    if (!isSynthPage(ctx) && !isMainInterface(ctx) && !isAnyCraftPage(ctx) && Date.now() - menuTappedAt > 6000) {
      // 其它子页：逐级返回主界面
      const back =
        ctx.match("enhance/back_menu_btn", 0.03, X.backBtn) ||
        ctx.match("enhance/close_btn", 0.05, X.backBtn) ||
        ctx.match("后退按钮", 0.04, X.backBtn);
      if (back) {
        ctx.tapHit(back);
        ctx.sleep(1000);
        continue;
      }
    }
    if (Date.now() >= deadline) throw new Error("未能在时限内进入概念礼装强化页");
    ctx.sleep(400);
  }
}

// ---------------------------------------------------------------------------
// 列表/筛选/滚动
// ---------------------------------------------------------------------------

function ensureListIcons(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (ctx.match("inventory/icon_scale_small", 0.06, X.zoom)) return true;
  if (!ensureFinestList(ctx)) return false;
  refreshOk(ctx);
  return ctx.match("inventory/icon_scale_small", 0.06, X.zoom) !== null;
}

function scrollCraftListTop(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (isScrollbarAtTop(ctx, X.listScroll)) return true;
  const anyThumb =
    ctx.match("scrollbar/thumb_top", 0.02, X.listScroll.trackRoi) !== null ||
    ctx.match("scrollbar/thumb_bottom", 0.02, X.listScroll.trackRoi) !== null;
  if (!anyThumb) return true; // 短列表无滚动条，天然在顶部
  for (let t = 0; t < 3; t++) {
    check(ctx);
    if (isScrollbarAtTop(ctx, X.listScroll)) return true;
    const r = scrollToTop(ctx, X.listScroll);
    if (r === "reached") return true;
    if (r === "left_page") return false;
    ctx.sleep(300);
    refreshOk(ctx);
  }
  ctx.log("warn", "craft_essence: 列表滚动条回顶未确认，回退内容滑动");
  for (let i = 0; i < 4; i++) {
    check(ctx);
    if (isScrollbarAtTop(ctx, X.listScroll)) return true;
    ctx.swipe(600 / 1280, 250 / 720, 600 / 1280, 600 / 720, 350);
    ctx.sleep(400);
    refreshOk(ctx);
  }
  return true;
}

function scrollCraftListDown(ctx: FlowContext): boolean {
  if (ctx.match(EXTRA_T.scrollBottom, 0.10, X.listBottomMarker)) return false;
  // 短列表（无滚动条滑块）禁止翻页：否则滑动回弹/背景动画会被误判为翻页并重复扫描同一批卡。
  if (!findScrollbarThumb(ctx, X.listScroll)) return false;
  const before = ctx.snapshot(X.listRegion);
  ctx.swipe(600 / 1280, 570 / 720, 600 / 1280, 230 / 720, 700, 220);
  ctx.sleep(550);
  if (!refreshOk(ctx)) return false;
  return ctx.diffRatio(before, X.listRegion) >= 0.06;
}

function filterPanelOpen(ctx: FlowContext): boolean {
  return (
    ctx.match(T.filterDecide, 0.08, R.filterDecide) !== null &&
    ctx.match(T.filterReset, 0.08, R.filterReset) !== null
  );
}

function openFilterPanel(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (filterPanelOpen(ctx)) return true;
  const fb =
    ctx.match(T.filterActive, TH.filterActive, R.filterBtn) ||
    ctx.match(T.filterBlue, TH.filterBlue, R.filterBtn) ||
    ctx.match("enhance/filter_btn", TH.filterText, R.filterBtn);
  if (!fb) return false;
  ctx.tapHit(fb);
  ctx.sleep(900);
  return waitFor(ctx, () => filterPanelOpen(ctx), 3500, 180);
}

function resetFilterPanel(ctx: FlowContext): boolean {
  const h = ctx.match(T.filterReset, 0.08, R.filterReset) || ctx.match("inventory/filter_reset", 0.08, R.filterReset);
  if (!h) return false;
  ctx.tapHit(h);
  ctx.sleep(550);
  refreshOk(ctx);
  return true;
}

function scrollFilterPanelTop(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (ctx.match(T.star1Off, TH.starOff, R.star1Off) || ctx.match(T.star2Off, TH.starOff, R.star2Off)) return true;
  const r = scrollToTop(ctx, X.panelScroll);
  if (r === "reached") return true;
  for (let i = 0; i < 4; i++) {
    check(ctx);
    ctx.swipe(700 / 1280, 180 / 720, 700 / 1280, 500 / 720, 350);
    ctx.sleep(350);
    if (!refreshOk(ctx)) return false;
    if (ctx.match(T.star1Off, TH.starOff, R.star1Off) || ctx.match(T.star2Off, TH.starOff, R.star2Off)) return true;
  }
  return false;
}

function selectFilterStar(ctx: FlowContext, star: number): boolean {
  const offTpl = star === 2 ? T.star2Off : T.star1Off;
  const onTpl = star === 2 ? T.star2On : T.star1On;
  const offRoi = star === 2 ? R.star2Off : R.star1Off;
  const onRoi = star === 2 ? R.star2On : R.star1On;
  for (let attempt = 0; attempt < 3; attempt++) {
    check(ctx);
    refreshOk(ctx);
    if (ctx.match(onTpl, TH.starOn, onRoi) && ctx.match(offTpl, TH.starOff, offRoi) === null) return true;
    const off = ctx.match(offTpl, TH.starOff, offRoi);
    if (!off) {
      ctx.sleep(250);
      continue;
    }
    ctx.tapHit(off);
    ctx.sleep(550);
    refreshOk(ctx);
    if (ctx.match(onTpl, TH.starOn, onRoi) && ctx.match(offTpl, TH.starOff, offRoi) === null) return true;
  }
  return false;
}

function confirmFilterPanel(ctx: FlowContext): boolean {
  const h = ctx.match(T.filterDecide, 0.08, R.filterDecide) || ctx.match("inventory/filter_confirm", 0.08, R.filterDecide);
  if (!h) return false;
  ctx.tapHit(h);
  ctx.sleep(700);
  const closed = waitFor(ctx, () => !filterPanelOpen(ctx), 3500, 180);
  ctx.sleep(350);
  refreshOk(ctx);
  return closed;
}

function applyRarityFilter(ctx: FlowContext, star: number): void {
  if (!ensureListIcons(ctx)) throw new Error("列表图标未能切到最密档");
  if (!openFilterPanel(ctx)) throw new Error("筛选面板未能打开");
  if (!resetFilterPanel(ctx)) throw new Error("筛选面板未找到回到初始设定");
  if (!scrollFilterPanelTop(ctx)) throw new Error("筛选面板回到顶部失败，星级区未就绪");
  if (!selectFilterStar(ctx, star)) throw new Error("筛选面板未能确认选中 " + star + "★");
  if (!confirmFilterPanel(ctx)) throw new Error("筛选面板决定失败/未关闭");
  ctx.sleep(500);
  if (!refreshOk(ctx) || !isBaseOrMaterialList(ctx)) throw new Error("筛选后列表身份未确认");
  ctx.log("info", `craft_essence: 已应用筛选 ${star}★`);
}

function restoreDefaultFilter(ctx: FlowContext): void {
  try {
    if (!isBaseOrMaterialList(ctx)) return;
    if (!openFilterPanel(ctx)) return;
    if (!resetFilterPanel(ctx)) return;
    confirmFilterPanel(ctx);
    ctx.log("info", "craft_essence: 已恢复列表初始筛选");
  } catch (e) {
    ctx.log("warn", "craft_essence: 恢复列表筛选失败: " + shortText(String(e)));
  }
}

/** 残留筛选面板（任何列表页）：恢复初始筛选并决定关闭，防止面板卡住后续导航。 */
function dismissStrayFilterPanel(ctx: FlowContext): boolean {
  if (!filterPanelOpen(ctx)) return true;
  if (!resetFilterPanel(ctx)) return false;
  const closed = confirmFilterPanel(ctx);
  return closed && !filterPanelOpen(ctx);
}

// ---------------------------------------------------------------------------
// 详情预览 / 卡片观测
// ---------------------------------------------------------------------------

function detailLockState(ctx: FlowContext): { locked: boolean } | null {
  const on = ctx.match(T.lockOn, TH.detailLock, R.detailLock);
  const off = ctx.match(T.lockOff, TH.detailLock, R.detailLock);
  if (on && off) return on.score <= off.score ? { locked: true } : { locked: false };
  if (on) return { locked: true };
  if (off) return { locked: false };
  return null;
}

function waitDetailOpen(ctx: FlowContext, timeoutMs: number): boolean {
  return waitFor(ctx, () => detailLockState(ctx) !== null, timeoutMs, 150);
}

function waitDetailClosed(ctx: FlowContext, timeoutMs: number): boolean {
  return waitFor(ctx, () => detailLockState(ctx) === null, timeoutMs, 150);
}

function readDetailLevel(ctx: FlowContext): ParsedLevel | null {
  const rois: Rect[] = [
    R.detailLevel,
    { x: 700, y: 230, w: 320, h: 90 },
    { x: 690, y: 225, w: 350, h: 100 },
  ];
  for (const roi of rois) {
    for (let t = 0; t < 2; t++) {
      try {
        const txt = ctx.ocr(roi);
        const lv = parseLevelText(txt);
        if (lv) return lv;
      } catch (_e) {
        // retry
      }
      ctx.sleep(120);
      refreshOk(ctx);
    }
  }
  return null;
}

function readDetail(ctx: FlowContext): CardObs {
  let nameRaw = "";
  let lv: ParsedLevel | null = null;
  let locked: boolean | null = null;
  for (let attempt = 0; attempt < 4; attempt++) {
    check(ctx);
    if (!refreshOk(ctx)) throw new Error("详情页刷新失败");
    const st = detailLockState(ctx);
    if (!st) {
      ctx.sleep(150);
      continue;
    }
    locked = st.locked;
    try {
      nameRaw = ctx.ocr(R.detailName);
    } catch (_e) {
      nameRaw = "";
    }
    lv = readDetailLevel(ctx);
    if (nameRaw.trim() !== "" && lv) break;
    ctx.sleep(150);
  }
  if (locked === null) throw new Error("详情页锁定状态无法确认");
  if (!lv) throw new Error("详情页等级 OCR 失败");
  const equip = matchLowStarEquipByName(nameRaw);
  if (!equip && nameRaw.trim() === "") throw new Error("详情页名称 OCR 为空");
  const rarity = equip ? equip.rarity : rarityFromMaxLevel(lv.max) ?? 0;
  const lb = limitBreakFromMax(rarity > 0 ? rarity : 1, lv.max) ?? 0;
  const marked = ctx.match(T.cardMarked, 0.10, R.detailMarked) !== null;
  return {
    name: equip ? equip.name : normalizeEquipName(nameRaw),
    equipId: equip ? equip.id : "",
    rarity,
    current: lv.current,
    maxLevel: lv.max,
    limitBreak: lb,
    locked,
    marked,
  };
}

function closeDetail(ctx: FlowContext): void {
  for (let i = 0; i < 3; i++) {
    check(ctx);
    if (!refreshOk(ctx)) throw new Error("详情页刷新失败");
    if (detailLockState(ctx) === null && ctx.match(T.detailClose, TH.detailClose, R.detailClose) === null) return;
    const hit = ctx.match(T.detailClose, TH.detailClose, R.detailClose);
    if (!hit) {
      // 某些详情关闭按钮与列表关闭不同：仅当详情已关时返回
      if (detailLockState(ctx) === null) return;
      throw new Error("详情页关闭按钮未命中");
    }
    ctx.tapHit(hit);
    ctx.sleep(650);
    if (waitDetailClosed(ctx, 1500)) {
      // 详情关闭动画/输入锁：稍等再允许下一次长按或点击
      ctx.sleep(400);
      return;
    }
  }
  throw new Error("详情页未能关闭");
}

function previewAt(ctx: FlowContext, cx: number, cy: number): CardObs | null {
  refreshOk(ctx);
  longPressAt(ctx, cx, cy, 1500);
  if (!waitDetailOpen(ctx, 4500)) return null;
  ctx.sleep(180);
  if (!refreshOk(ctx)) throw new Error("详情页刷新失败");
  try {
    return readDetail(ctx);
  } finally {
    closeDetail(ctx);
  }
}

function cellEmpty(ctx: FlowContext, row: number, col: number): boolean {
  const r = gridCellRect(row, col);
  if (ctx.match(T.cardEmptyA, 0.08, r)) return true;
  if (ctx.match(T.cardEmptyB, 0.08, r)) return true;
  return false;
}

function cellSelected(ctx: FlowContext, row: number, col: number): boolean {
  return ctx.match(EXTRA_T.selectedFrame, 0.10, gridCellRect(row, col)) !== null;
}

function headerLevelAt(ctx: FlowContext, row: number, col: number): ParsedLevel | null {
  for (let t = 0; t < 2; t++) {
    try {
      const raw = ctx.ocr(gridCellHeaderRoi(row, col));
      const lv = parseLevelText(raw);
      if (lv) return lv;
    } catch (_e) {
      // retry
    }
    ctx.sleep(70);
  }
  return null;
}

function previewCell(ctx: FlowContext, row: number, col: number): CardObs | null {
  const c = gridCellCenter(row, col);
  return previewAt(ctx, c.x, c.y);
}

function previewCurrentBase(ctx: FlowContext): CardObs {
  refreshOk(ctx);
  longPressAt(ctx, 190, 320, 1500);
  if (!waitDetailOpen(ctx, 5000)) throw new Error("长按当前底卡未打开详情");
  ctx.sleep(180);
  if (!refreshOk(ctx)) throw new Error("当前底卡详情刷新失败");
  try {
    return readDetail(ctx);
  } finally {
    closeDetail(ctx);
  }
}

function sameCard(a: CardObs, b: CardObs): boolean {
  return (
    a.equipId === b.equipId &&
    a.name === b.name &&
    a.rarity === b.rarity &&
    a.current === b.current &&
    a.maxLevel === b.maxLevel &&
    a.locked === b.locked &&
    a.marked === b.marked
  );
}

function sameIdentity(a: CardObs, b: CardObs): boolean {
  return a.equipId === b.equipId && a.name === b.name && a.rarity === b.rarity;
}

// ---------------------------------------------------------------------------
// 页面切换：底卡列表 / 素材列表
// ---------------------------------------------------------------------------

function openBaseList(ctx: FlowContext): void {
  refreshOk(ctx);
  if (isMaterialListPage(ctx)) {
    closeMaterialList(ctx);
    refreshOk(ctx);
  }
  if (isBaseListPage(ctx)) {
    scrollCraftListTop(ctx);
    return;
  }
  if (isCraftSelectedPage(ctx)) {
    const r = ctx.match(T.reselect, TH.reselect, R.reselect);
    if (!r) throw new Error("未命中「重新选择概念礼装」按钮");
    ctx.tapHit(r);
  } else if (isEmptyCePage(ctx)) {
    const plus = ctx.match(T.interfaceMark, TH.interfaceMark, R.basePanelPlus);
    if (!plus) throw new Error("未命中底卡选择区「+」按钮");
    ctx.tapHit(plus);
  } else {
    throw new Error("当前不在概念礼装强化页，无法打开底卡列表");
  }
  ctx.sleep(1400);
  if (!waitFor(ctx, () => isBaseOrMaterialList(ctx), 5000, 200)) throw new Error("底卡列表未能打开");
  if (isMaterialListPage(ctx)) throw new Error("打开底卡列表却处于素材选择页");
  scrollCraftListTop(ctx);
}

function closeBaseList(ctx: FlowContext): void {
  refreshOk(ctx);
  if (!isBaseOrMaterialList(ctx)) return;
  if (isMaterialListPage(ctx)) {
    closeMaterialList(ctx);
    return;
  }
  restoreDefaultFilter(ctx);
  const close = ctx.match(T.closeBtn, TH.closeBtn, X.closeTopLeft) || ctx.match("后退按钮", 0.04, X.backBtn);
  if (!close) throw new Error("底卡列表关闭按钮未命中");
  ctx.tapHit(close);
  ctx.sleep(1000);
  if (!waitFor(ctx, () => isCraftSelectedPage(ctx) || isEmptyCePage(ctx), 5000, 200)) {
    throw new Error("关闭底卡列表后未回到概念礼装强化页");
  }
}

function readMaterialCount(ctx: FlowContext): number | null {
  for (let t = 0; t < 4; t++) {
    try {
      const txt = ctx.ocr(R.materialCount);
      const s = normalizeDigitsText(txt).replace(/\s+/g, "");
      const m = s.match(/(\d{1,2})\s*\/\s*20/);
      if (m) {
        const n = parseInt(m[1], 10);
        if (n >= 0 && n <= 20) return n;
      }
    } catch (_e) {
      // retry
    }
    ctx.sleep(140);
    if (!refreshOk(ctx)) return null;
  }
  return null;
}

function clearSelectedPageMaterials(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  // 有任何已选素材时「清除」按钮为高亮可用态（clear_btn 模板只匹配高亮态）；
  // 空槽标志（slot_mark）只能证明存在空槽，不能证明 0 张已选（自动配置可能只填了部分槽）。
  for (let attempt = 0; attempt < 4; attempt++) {
    check(ctx);
    if (!refreshOk(ctx)) return false;
    const cb = ctx.match(T.clearBtn, TH.clearBtn, R.clearBtn);
    if (cb) {
      ctx.tapHit(cb);
      ctx.sleep(750);
      refreshOk(ctx);
      if (ctx.match(T.clearBtn, TH.clearBtn, R.clearBtn) === null) {
        if (ctx.match(T.slotMark, TH.slotMark, R.slotMark)) return true;
      }
      continue;
    }
    if (ctx.match(T.slotMark, TH.slotMark, R.slotMark)) return true;
    ctx.sleep(200);
  }
  return false;
}

function openMaterialList(ctx: FlowContext): void {
  refreshOk(ctx);
  if (isMaterialListPage(ctx)) return;
  if (!isCraftSelectedPage(ctx)) throw new Error("当前不在已选底卡的强化页，无法打开素材列表");
  if (!clearSelectedPageMaterials(ctx)) throw new Error("强化页材料槽非空且清除失败");
  const slot = ctx.match(T.slotMark, TH.slotMark, R.slotMark);
  if (!slot) throw new Error("未命中强化页空材料槽");
  ctx.tapHit(slot);
  ctx.sleep(1300);
  if (!waitFor(ctx, () => isMaterialListPage(ctx), 5000, 200)) throw new Error("素材选择页未能打开");
  if (!ensureListIcons(ctx)) throw new Error("素材列表未能切到最密档");
  scrollCraftListTop(ctx);
}

function clearMaterialListSelection(ctx: FlowContext): void {
  const n = readMaterialCount(ctx);
  if (n === null) throw new Error("素材已选数量 OCR 失败");
  if (n === 0) return;
  const h = ctx.match(T.clearAll, TH.clearAll, R.clearAll);
  if (!h) throw new Error("素材选择页未命中清除全部选择");
  ctx.tapHit(h);
  ctx.sleep(750);
  if (!waitFor(ctx, () => readMaterialCount(ctx) === 0, 3000, 200)) {
    throw new Error("清除全部选择后已选数量未归零");
  }
}

function closeMaterialList(ctx: FlowContext): void {
  refreshOk(ctx);
  if (!isMaterialListPage(ctx)) return;
  const n = readMaterialCount(ctx);
  if (n !== null && n > 0) {
    try {
      clearMaterialListSelection(ctx);
    } catch (e) {
      ctx.log("warn", "craft_essence: 关闭素材页前清除已选失败: " + shortText(String(e)));
    }
  }
  if (isBaseOrMaterialList(ctx)) restoreDefaultFilter(ctx);
  const close = ctx.match(T.closeBtn, TH.closeBtn, X.closeTopLeft) || ctx.match("后退按钮", 0.04, X.backBtn);
  if (!close) throw new Error("素材选择页关闭按钮未命中");
  ctx.tapHit(close);
  ctx.sleep(1000);
  if (!waitFor(ctx, () => isCraftSelectedPage(ctx) || isEmptyCePage(ctx), 5000, 200)) {
    throw new Error("关闭素材选择页后未回到概念礼装强化页");
  }
}

// ---------------------------------------------------------------------------
// 网格扫描与选卡
// ---------------------------------------------------------------------------

/**
 * 扫描当前列表（要求已筛选/已回顶）：先按格头等级 OCR 预筛，再长按预览核验。
 * onObs 返回 true 时提前停止。返回 true 表示被回调停止，false 表示到底。
 */
function scanList(
  ctx: FlowContext,
  headerFilter: (lv: ParsedLevel | null) => boolean,
  onObs: (c: ScannedCell) => boolean,
): boolean {
  for (let page = 0; page < 12; page++) {
    check(ctx);
    if (!isBaseOrMaterialList(ctx)) throw new Error("列表扫描时列表身份丢失");
    for (let row = 0; row < 4; row++) {
      for (let col = 0; col < 7; col++) {
        check(ctx);
        if (!refreshOk(ctx)) throw new Error("列表扫描刷新失败");
        if (cellEmpty(ctx, row, col)) continue;
        const lv = headerLevelAt(ctx, row, col);
        // 表头 OCR 偶发漏读：lv=null 时也长按预览核验，避免漏扫同格导致重复/缺组。
        if (lv !== null && !headerFilter(lv)) continue;
        const obs = previewCell(ctx, row, col);
        if (!obs) {
          ctx.log("warn", `craft_essence: 格子 (${row},${col}) 长按未打开详情，跳过`);
          continue;
        }
        if (onObs({ page, row, col, obs })) return true;
      }
    }
    if (!scrollCraftListDown(ctx)) return false;
  }
  throw new Error("列表扫描达到 12 页上限，未能确认已无更多对象");
}

function gotoListPage(ctx: FlowContext, pageIdx: number): void {
  if (!scrollCraftListTop(ctx)) throw new Error("列表回顶失败");
  for (let i = 0; i < pageIdx; i++) {
    if (!scrollCraftListDown(ctx)) break;
  }
}

function findOnCurrentPage(
  ctx: FlowContext,
  headerFilter: (lv: ParsedLevel | null) => boolean,
  accept: (obs: CardObs) => boolean,
): ScannedCell | null {
  let found: ScannedCell | null = null;
  scanList(ctx, headerFilter, (c) => {
    if (accept(c.obs)) {
      found = c;
      return true;
    }
    return false;
  });
  return found;
}

function selectListCell(ctx: FlowContext, cell: ScannedCell): CardObs {
  const now = previewCell(ctx, cell.row, cell.col);
  if (!now) throw new Error("底卡候选复核长按失败");
  if (!sameCard(now, cell.obs)) throw new Error("底卡候选在点击前发生变化");
  ctx.sleep(350);
  ctx.tapRoi(gridCellRect(cell.row, cell.col));
  ctx.sleep(1400);
  if (!waitFor(ctx, () => isCraftSelectedPage(ctx), 7000, 200)) {
    throw new Error("点击底卡后未确认进入已选底卡强化页");
  }
  const base = previewCurrentBase(ctx);
  if (!sameCard(base, cell.obs)) throw new Error("已选底卡详情与候选不一致");
  return base;
}

function selectMaterialCells(
  ctx: FlowContext,
  picks: readonly ScannedCell[],
  expectedStart: number,
): void {
  if (picks.length === 0) return;
  let expected = expectedStart;
  for (const pick of picks) {
    check(ctx);
    refreshOk(ctx);
    if (!isMaterialListPage(ctx)) throw new Error("选素材时离开素材选择页");
    if (cellSelected(ctx, pick.row, pick.col)) {
      // 已经选中：只接受计数已包含它的情况，避免误点取消
      ctx.log("debug", `craft_essence: 格子 (${pick.row},${pick.col}) 已是选中态，跳过点击`);
      continue;
    }
    const now = previewCell(ctx, pick.row, pick.col);
    if (!now) throw new Error("素材候选复核长按失败");
    if (!sameCard(now, pick.obs)) throw new Error("素材候选在点击前发生变化");
    ctx.sleep(350);
    ctx.tapRoi(gridCellRect(pick.row, pick.col));
    expected++;
    const okCount = waitFor(ctx, () => {
      const n = readMaterialCount(ctx);
      return n === expected;
    }, 2600, 180);
    if (!okCount) {
      const n = readMaterialCount(ctx);
      throw new Error(`已选数量未按预期递增：期望 ${expected}，OCR=${n === null ? "null" : n}`);
    }
  }
}

function matchAnyIn(ctx: FlowContext, specs: readonly (readonly [string, number])[], roi: Rect): Hit | null {
  for (const [name, th] of specs) {
    const h = ctx.match(name, th, roi);
    if (h) return h;
  }
  return null;
}

const DECIDE_SPECS: readonly (readonly [string, number])[] = [
  [T.decideBtn, TH.decide],
  [T.decideAlt, TH.decide],
  ["enhance/confirm_btn_wide", 0.08],
  ["enhance/confirm_btn", 0.14],
  ["enhance/execute_btn", 0.14],
];

const CONFIRM_DECIDE_SPECS: readonly (readonly [string, number])[] = [
  ["enhance/confirm_btn_wide", 0.05],
  [T.decideAlt, 0.08],
  ["enhance/confirm_btn", 0.08],
  [T.decideBtn, TH.decide],
  ["enhance/execute_btn", TH.decide],
];

/** 点击素材页「决定」并处理可能的「已强化素材/灵基确认」警告（仅当 allowUpgradedWarning=true 才确认）。 */
function clickMaterialDecide(ctx: FlowContext, allowUpgradedWarning: boolean): void {
  const decide = matchAnyIn(ctx, DECIDE_SPECS, R.materialDecide);
  if (!decide) throw new Error("素材选择页未命中决定按钮（可能未选中任何素材）");
  ctx.tapHit(decide);
  ctx.sleep(900);
  for (let i = 0; i < 8; i++) {
    check(ctx);
    if (!refreshOk(ctx)) throw new Error("素材决定后刷新失败");
    if (handleNetworkError(ctx)) continue;
    if (isCraftSelectedPage(ctx)) return;
    if (isUpgradedWarningDialog(ctx)) {
      if (!allowUpgradedWarning) {
        cancelUpgradedWarning(ctx);
        throw new Error("出现未授权的已强化素材警告，拒绝确认");
      }
      if (!confirmUpgradedWarningDialog(ctx)) {
        cancelUpgradedWarning(ctx);
        throw new Error("已强化素材灵基确认滑块解锁/决定失败");
      }
      continue;
    }
    if (ctx.match(T.highStarConfirm, 0.10, X.centerPopup)) {
      cancelUpgradedWarning(ctx);
      throw new Error("出现高星素材警告，拒绝确认");
    }
    if (isMaterialListPage(ctx)) {
      // 还在素材页：可能计数/列表刷新，重试等待
      ctx.sleep(300);
      continue;
    }
    ctx.sleep(300);
  }
  throw new Error("点击素材决定后未回到已选底卡强化页");
}

// ---------------------------------------------------------------------------
// 推荐选择（自动配置）
// ---------------------------------------------------------------------------

interface ToggleSpec {
  readonly label: string;
  readonly roi: Rect;
}

const TYPE_TOGGLES: readonly ToggleSpec[] = [
  { label: "通常", roi: { x: 301, y: 188, w: 108, h: 38 } },
  { label: "魔力棱镜兑换", roi: { x: 479, y: 188, w: 108, h: 38 } },
  { label: "纪念活动", roi: { x: 655, y: 188, w: 108, h: 38 } },
  { label: "活动召唤", roi: { x: 830, y: 188, w: 108, h: 38 } },
  { label: "活动报酬", roi: { x: 1006, y: 188, w: 108, h: 38 } },
  { label: "经验值礼装", roi: { x: 301, y: 266, w: 108, h: 38 } },
  { label: "巧克力回礼", roi: { x: 479, y: 266, w: 108, h: 38 } },
];
const RARITY_TOGGLES: readonly ToggleSpec[] = [
  { label: "★1", roi: { x: 301, y: 345, w: 108, h: 38 } },
  { label: "★2", roi: { x: 479, y: 345, w: 108, h: 38 } },
  { label: "★3", roi: { x: 655, y: 345, w: 108, h: 38 } },
  { label: "★4", roi: { x: 830, y: 345, w: 108, h: 38 } },
  { label: "★5", roi: { x: 1006, y: 345, w: 108, h: 38 } },
];
const STRENGTH_TOGGLES: readonly ToggleSpec[] = [
  { label: "未强化", roi: { x: 301, y: 423, w: 108, h: 38 } },
  { label: "已强化", roi: { x: 479, y: 423, w: 108, h: 38 } },
];

type ToggleState = "on" | "off" | "unknown";

/** 推荐弹窗开关：白底=选中(on)，蓝底=未选中(off)；均值亮度居中视为未知，fail-closed。 */
function classifyToggle(ctx: FlowContext, roi: Rect): ToggleState {
  const c = ctx.avgColor(roi);
  const lum = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b;
  if (lum >= 178) return "on";
  if (lum <= 150) return "off";
  return "unknown";
}

function setToggle(ctx: FlowContext, spec: ToggleSpec, wantOn: boolean, label: string): boolean {
  for (let attempt = 0; attempt < 3; attempt++) {
    check(ctx);
    if (!refreshOk(ctx)) return false;
    const st = classifyToggle(ctx, spec.roi);
    if (st === "unknown") {
      ctx.log("warn", `craft_essence: 推荐筛选「${label}/${spec.label}」状态无法确认（亮度灰区），fail-closed`);
      return false;
    }
    if ((st === "on") === wantOn) return true;
    ctx.tapRoi(spec.roi);
    ctx.sleep(420);
  }
  refreshOk(ctx);
  const st = classifyToggle(ctx, spec.roi);
  return st !== "unknown" && (st === "on") === wantOn;
}

interface RecommendProfile {
  readonly label: string;
  readonly rarities: readonly [boolean, boolean, boolean, boolean, boolean]; // 1..5
}

function fastProfile(opts: CraftEssenceOptions): RecommendProfile {
  return {
    label: "fast",
    rarities: [true, true, opts.eat3, opts.eat4, false],
  };
}

const PROFILE_TWO: RecommendProfile = { label: "two", rarities: [false, true, false, false, false] };
const PROFILE_ONE: RecommendProfile = { label: "one", rarities: [true, false, false, false, false] };

function recommendDialogOpen(ctx: FlowContext): boolean {
  return (
    ctx.match(T.recommendTitle, TH.recommendTitle, R.recommendTitle) !== null &&
    ctx.match(T.recommendClose, TH.recommendClose, R.recommendClose) !== null
  );
}

function configureRecommendDialog(ctx: FlowContext, profile: RecommendProfile): void {
  // 种类：仅「通常」ON，其余 6 类 OFF（安全白名单）
  for (let i = 0; i < TYPE_TOGGLES.length; i++) {
    if (!setToggle(ctx, TYPE_TOGGLES[i], i === 0, "种类")) {
      throw new Error("推荐选择种类筛选无法设为安全状态: " + TYPE_TOGGLES[i].label);
    }
  }
  for (let i = 0; i < RARITY_TOGGLES.length; i++) {
    if (!setToggle(ctx, RARITY_TOGGLES[i], profile.rarities[i], "稀有度")) {
      throw new Error("推荐选择稀有度筛选无法设为预期状态: " + RARITY_TOGGLES[i].label);
    }
  }
  for (let i = 0; i < STRENGTH_TOGGLES.length; i++) {
    if (!setToggle(ctx, STRENGTH_TOGGLES[i], i === 0, "强化状况")) {
      throw new Error("推荐选择强化状况筛选无法设为预期状态: " + STRENGTH_TOGGLES[i].label);
    }
  }
  // 自动配置必须 ON
  let onOk = false;
  for (let attempt = 0; attempt < 3; attempt++) {
    refreshOk(ctx);
    if (ctx.match(T.autoToggleOn, TH.autoToggle, R.autoToggle)) {
      onOk = true;
      break;
    }
    const off = ctx.match(T.autoToggleOff, TH.autoToggle, R.autoToggle);
    if (!off) throw new Error("推荐弹窗自动配置开关状态未知");
    ctx.tapHit(off);
    ctx.sleep(450);
  }
  if (!onOk) {
    refreshOk(ctx);
    if (!ctx.match(T.autoToggleOn, TH.autoToggle, R.autoToggle)) throw new Error("推荐弹窗自动配置未能切换为开");
  }
  refreshOk(ctx);
  // 最终整体复核：重新逐项确认，防止中途动画吞点击
  for (let i = 0; i < TYPE_TOGGLES.length; i++) {
    if ((classifyToggle(ctx, TYPE_TOGGLES[i].roi) === "on") !== (i === 0)) {
      throw new Error("推荐选择种类筛选最终复核不一致");
    }
  }
  for (let i = 0; i < RARITY_TOGGLES.length; i++) {
    if ((classifyToggle(ctx, RARITY_TOGGLES[i].roi) === "on") !== profile.rarities[i]) {
      throw new Error("推荐选择稀有度筛选最终复核不一致");
    }
  }
  for (let i = 0; i < STRENGTH_TOGGLES.length; i++) {
    if ((classifyToggle(ctx, STRENGTH_TOGGLES[i].roi) === "on") !== (i === 0)) {
      throw new Error("推荐选择强化状况筛选最终复核不一致");
    }
  }
}

function closeRecommendDialog(ctx: FlowContext): void {
  for (let i = 0; i < 3; i++) {
    check(ctx);
    if (!refreshOk(ctx)) throw new Error("推荐弹窗刷新失败");
    if (ctx.match(T.recommendClose, TH.recommendClose, R.recommendClose) === null) {
      // 无匹配素材提示等前景弹窗：先关它
      if (ctx.match(T.recommendEmpty, TH.recommendEmpty, R.recommendEmpty)) {
        const c = ctx.match(T.closeBtn, TH.closeBtn, R.popupCloseCenter);
        if (c) {
          ctx.tapHit(c);
          ctx.sleep(700);
          continue;
        }
      }
      return;
    }
    const h = ctx.match(T.recommendClose, TH.recommendClose, R.recommendClose);
    if (h) {
      ctx.tapHit(h);
      ctx.sleep(750);
      refreshOk(ctx);
      if (ctx.match(T.recommendClose, TH.recommendClose, R.recommendClose) === null) return;
    }
  }
  throw new Error("推荐选择弹窗未能关闭");
}

function runRecommendAutoFill(ctx: FlowContext, profile: RecommendProfile): "filled" | "empty" {
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx)) throw new Error("推荐填充前不在已选底卡强化页");
  const btn = ctx.match(T.recommendBtn, TH.recommendBtn, R.recommendBtn);
  if (!btn) throw new Error("未命中推荐选择按钮");
  ctx.tapHit(btn);
  ctx.sleep(1000);
  if (!waitFor(ctx, () => recommendDialogOpen(ctx), 4000, 180)) throw new Error("推荐选择弹窗未打开");
  try {
    configureRecommendDialog(ctx, profile);
    refreshOk(ctx);
    const exec = ctx.match(T.recommendExecute, TH.recommendExecute, R.recommendExecute);
    if (!exec) throw new Error("推荐弹窗未命中执行按钮");
    ctx.tapHit(exec);
    ctx.sleep(800);
    const deadline = Date.now() + 7000;
    for (;;) {
      check(ctx);
      if (!refreshOk(ctx)) throw new Error("推荐执行后刷新失败");
      if (handleNetworkError(ctx)) continue;
      if (ctx.match(T.recommendEmpty, TH.recommendEmpty, R.recommendEmpty)) {
        const closeEmpty = ctx.match(T.closeBtn, TH.closeBtn, R.popupCloseCenter);
        if (!closeEmpty) throw new Error("推荐无匹配提示未命中关闭按钮");
        ctx.tapHit(closeEmpty);
        ctx.sleep(700);
        if (!waitFor(ctx, () => recommendDialogOpen(ctx), 2500, 180)) throw new Error("关闭无匹配提示后未回到推荐弹窗");
        const closeDlg = ctx.match(T.recommendClose, TH.recommendClose, R.recommendClose);
        if (closeDlg) ctx.tapHit(closeDlg);
        ctx.sleep(700);
        waitFor(ctx, () => !recommendDialogOpen(ctx), 2500, 180);
        return "empty";
      }
      if (!recommendDialogOpen(ctx) && isCraftSelectedPage(ctx)) {
        ctx.sleep(350);
        refreshOk(ctx);
        return "filled";
      }
      if (Date.now() >= deadline) throw new Error("推荐执行后未确认返回强化页或空提示");
      ctx.sleep(250);
    }
  } catch (e) {
    try {
      closeRecommendDialog(ctx);
    } catch (_e2) {
      // 保留原始错误
    }
    throw e;
  }
}

// ---------------------------------------------------------------------------
// 动态数值
// ---------------------------------------------------------------------------

function readLevelOnSelectedPage(ctx: FlowContext): ParsedLevel | null {
  const rois: Rect[] = [R.levelTight, R.levelBanner, { x: 390, y: 440, w: 300, h: 70 }];
  for (const roi of rois) {
    for (let t = 0; t < 2; t++) {
      try {
        const txt = ctx.ocr(roi);
        const lv = parseLevelText(txt);
        if (lv) return lv;
      } catch (_e) {
        // retry
      }
      ctx.sleep(120);
      refreshOk(ctx);
    }
  }
  return null;
}

function readRemainExp(ctx: FlowContext): number | null {
  for (let t = 0; t < 3; t++) {
    try {
      const v = parseNumberText(ctx.ocr(R.remainExp), false);
      if (v !== null && v >= 0) return v;
    } catch (_e) {
      // retry
    }
    ctx.sleep(140);
    refreshOk(ctx);
  }
  return null;
}

function readQpCost(ctx: FlowContext, allowZero: boolean): number | null {
  const rois: Rect[] = [R.qpCost, { x: 690, y: 625, w: 220, h: 50 }, { x: 650, y: 620, w: 300, h: 60 }];
  const diag: string[] = [];
  for (let ri = 0; ri < rois.length; ri++) {
    const roi = rois[ri];
    for (let t = 0; t < 2; t++) {
      try {
        const raw = ctx.ocr(roi);
        const v = parseNumberText(raw, true) ?? extractLastNumber(raw);
        diag.push(`r${ri}:${JSON.stringify(shortText(raw, 24))}->${v === null ? "null" : v}`);
        if (v !== null && v >= 0 && (allowZero || v > 0)) return v;
      } catch (_e) {
        diag.push(`r${ri}:ERR`);
      }
      ctx.sleep(120);
      refreshOk(ctx);
    }
  }
  try {
    const lines = ctx.ocrLines({ x: 560, y: 590, w: 720, h: 130 });
    const txt = lines.map((l) => `"${shortText(l.text, 20)}"@${l.x},${l.y}`).join(" | ");
    ctx.log("warn", `craft_essence: QP读数失败 diag=[${diag.join(";")}] lines=${txt}`);
  } catch (_e) {
    ctx.log("warn", `craft_essence: QP读数失败 diag=[${diag.join(";")}]`);
  }
  return null;
}

/**
 * 从 OCR 文本中提取最后一个数字（支持千分位逗号，也兼容 OCR 把逗号误读为句点/空格或被标签污染，
 * 如 "1,776" / "1.776" / "好1.776" / "1 776"；无数字返回 null）。
 */
function extractLastNumber(text: string): number | null {
  const norm = normalizeDigitsText(text).replace(/\s+/g, "");
  if (!norm) return null;
  // 优先按千分位分组匹配（逗号或 OCR 误读的句点）
  const grouped = norm.match(/\d{1,3}(?:[.,]\d{3})+/g);
  if (grouped && grouped.length > 0) {
    const v = parseInt(grouped[grouped.length - 1].replace(/[.,]/g, ""), 10);
    if (Number.isFinite(v)) return v;
  }
  const runs = norm.match(/\d+/g);
  if (!runs || runs.length === 0) return null;
  const v = parseInt(runs[runs.length - 1], 10);
  return Number.isFinite(v) ? v : null;
}

interface ConfirmCostRead {
  readonly value: number;
  readonly raw: string;
  readonly via: string;
}

/**
 * 读强化确认框「强化所需的量子」数值（动态 OCR）。
 * 用 ocrLines 按「所需」标签行关联数值行（同标签行或垂直最近的数值行，排除「持有量子」行），
 * 兼容不同素材数导致的弹窗排布差异；再退化到旧 confirmCost ROI。失败返回 null（调用方 fail-closed）。
 */
function readConfirmCost(ctx: FlowContext): ConfirmCostRead | null {
  const dialogArea: Rect = { x: 340, y: 300, w: 600, h: 190 };
  try {
    const lines = ctx.ocrLines(dialogArea);
    if (lines.length > 0) {
      ctx.log(
        "debug",
        "craft_essence: confirm_ocr " +
          lines.map((l) => `"${shortText(l.text, 30)}"@${l.x},${l.y},${l.w},${l.h}`).join(" | "),
      );
      type L = (typeof lines)[number];
      let label: { line: L; cy: number } | null = null;
      const numeric: { line: L; cy: number; value: number }[] = [];
      for (const l of lines) {
        const compact = normalizeDigitsText(l.text).replace(/\s+/g, "");
        const cy = l.y + l.h / 2;
        if (!label && /所需|所須/.test(compact) && !/持有|所持/.test(compact)) label = { line: l, cy };
        const value = extractLastNumber(l.text);
        if (value !== null) numeric.push({ line: l, cy, value });
      }
      if (label) {
        const isHold = (t: string): boolean => /持有|所持/.test(t);
        if (!isHold(label.line.text)) {
          const sameLineVal = extractLastNumber(label.line.text);
          if (sameLineVal !== null) return { value: sameLineVal, raw: label.line.text, via: "label_line" };
        }
        const candidates = numeric.filter((n) => !isHold(n.line.text));
        candidates.sort((a, b) => Math.abs(a.cy - label!.cy) - Math.abs(b.cy - label!.cy));
        if (candidates.length > 0 && Math.abs(candidates[0].cy - label.cy) <= 32) {
          return { value: candidates[0].value, raw: candidates[0].line.text, via: "nearest_number" };
        }
      }
    }
  } catch (_e) {
    // fall through
  }
  try {
    const raw = ctx.ocr(R.confirmCost);
    const value = parseNumberText(raw, true) ?? extractLastNumber(raw);
    if (value !== null && value >= 0) return { value, raw, via: "roi" };
  } catch (_e) {
    // ignore
  }
  return null;
}

/** 确认框身份：标题模板 + 至少一个底部「取消/决定」按钮（避免亮色背景上标题模板假阳性）。 */
function confirmDialogParts(
  ctx: FlowContext,
): { title: Hit; cancel: Hit | null; decide: Hit | null } | null {
  const title = ctx.match(EXTRA_T.confirmTitle, TH.confirmTitle, R.confirmTitle);
  if (!title) return null;
  const cancel = ctx.match(T.confirmCancel, TH.confirmCancel, R.confirmCancel);
  const decide = matchAnyIn(ctx, CONFIRM_DECIDE_SPECS, R.confirmDecide);
  if (!cancel && !decide) return null;
  return { title, cancel, decide };
}

function ocrTextArea(ctx: FlowContext, roi: Rect): string {
  try {
    const lines = ctx.ocrLines(roi);
    if (lines && lines.length > 0) return lines.map((l) => l.text).join("");
  } catch (_e) {
    // ignore
  }
  try {
    return ctx.ocr(roi);
  } catch (_e) {
    return "";
  }
}

function isQpInsufficientText(text: string): boolean {
  const s = normalizeDigitsText(text).replace(/\s+/g, "");
  return /(?:QP|量子).*(?:不足|不够|不夠|足りません)/i.test(s) || /(?:不足|不够|不夠|足りません).*(?:QP|量子)/i.test(s);
}

function dismissCenterPopup(ctx: FlowContext): void {
  const c =
    ctx.match(T.closeBtn, TH.closeBtn, R.popupCloseCenter) ||
    ctx.match(T.popupCloseText, TH.popupClose, R.popupCloseCenter);
  if (c) {
    ctx.tapHit(c);
    ctx.sleep(700);
  }
}

/** 取消强化二次确认弹窗（只点识别到的「取消」模板，未命中不盲点）。 */
function cancelConfirmDialog(ctx: FlowContext): void {
  const c = ctx.match(T.confirmCancel, TH.confirmCancel, R.confirmCancel);
  if (c) {
    ctx.tapHit(c);
    ctx.sleep(700);
  }
}

/** 已强化素材「强化用素材的灵基确认」红色标题弹窗（国服）。 */
function isUpgradedWarningDialog(ctx: FlowContext): boolean {
  return ctx.match(EXTRA_T.upgradedWarning, TH.upgradedWarning, R.upgradedWarning) !== null;
}

/** 关闭「灵基确认」弹窗：只点识别到的「取消」模板，未命中不盲点。 */
function cancelUpgradedWarning(ctx: FlowContext): void {
  const c =
    ctx.match(T.warnCancel, TH.warnCancel, R.warnCancel) ||
    ctx.match(T.confirmCancel, TH.confirmCancel, R.confirmCancel);
  if (c) {
    ctx.tapHit(c);
    ctx.sleep(850);
  }
}

/**
 * 已强化素材白名单：把「灵基确认」滑块从锁定端拖到解锁端，复核开锁图标后再点弹窗内命中的「决定」。
 * 任一识别不成立返回 false（调用方取消关闭，绝不盲点）。
 */
function confirmUpgradedWarningDialog(ctx: FlowContext): boolean {
  for (let attempt = 0; attempt < 2; attempt++) {
    if (ctx.match(T.warnSliderUnlocked, TH.warnSlider, R.warnSlider)) break;
    const lock = ctx.match(T.warnSliderLocked, TH.warnSlider, R.warnSlider);
    if (!lock) return false;
    const cx = lock.x + lock.w / 2;
    const cy = lock.y + lock.h / 2;
    ctx.swipe(cx / 1280, cy / 720, 1000 / 1280, cy / 720, 900);
    ctx.sleep(700);
    if (!refreshOk(ctx)) return false;
  }
  if (!ctx.match(T.warnSliderUnlocked, TH.warnSlider, R.warnSlider)) return false;
  const decide = ctx.match(T.warnDecide, TH.warnDecide, R.warnDecide);
  if (!decide) return false;
  ctx.tapHit(decide);
  ctx.sleep(950);
  return true;
}

// ---------------------------------------------------------------------------
// 提交强化
// ---------------------------------------------------------------------------

interface SubmitOutcome {
  readonly state: "returned" | "qp_insufficient" | "no_material" | "blocked";
  readonly reason?: string;
}

function submitEnhancement(
  ctx: FlowContext,
  expectedCost: number,
  opts: CraftEssenceOptions,
  allowUpgradedWarning = false,
): SubmitOutcome {
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx)) throw new Error("提交强化前不在已选底卡强化页");
  // 选完素材返回强化页后按钮由灰转亮有短暂动画：识别到高亮强化按钮才继续（最多等 1.6s）。
  let up = ctx.match(T.upgradeBtn, TH.upgradeBtn, R.upgradeBtn);
  for (let t = 0; !up && t < 8; t++) {
    ctx.sleep(200);
    if (!refreshOk(ctx)) break;
    up = ctx.match(T.upgradeBtn, TH.upgradeBtn, R.upgradeBtn);
  }
  if (!up) {
    const any = ctx.match(T.upgradeBtn, 1.0, R.upgradeBtn);
    const clearDiag = ctx.match(T.clearBtn, 1.0, R.clearBtn);
    const recDiag = ctx.match(T.recommendBtn, 1.0, R.recommendBtn);
    const costTxt = (() => {
      try {
        return ctx.ocr(R.qpCost);
      } catch (_e) {
        return "ERR";
      }
    })();
    ctx.log(
      "warn",
      `强化按钮未命中: upgradeBest=${any ? any.score.toFixed(3) : "none"} clearBest=${clearDiag ? clearDiag.score.toFixed(3) : "none"} recBest=${recDiag ? recDiag.score.toFixed(3) : "none"} qp="${shortText(costTxt, 30)}"`,
    );
    throw new Error("未命中概念礼装强化按钮");
  }
  ctx.tapHit(up);
  ctx.sleep(800);
  const deadline = Date.now() + 45000;
  let confirmed = false;
  let acceptedViaWarning = false;
  let lastOcrAt = 0;
  let titleDiagLogged = 0;
  for (;;) {
    check(ctx);
    if (!refreshOk(ctx)) throw new Error("强化提交后刷新失败");
    if (handleNetworkError(ctx)) continue;
    if (Date.now() - lastOcrAt >= 1500) {
      lastOcrAt = Date.now();
      const text = ocrTextArea(ctx, X.textRegion);
      if (isQpInsufficientText(text)) {
        dismissCenterPopup(ctx);
        return { state: "qp_insufficient" };
      }
    }
    // 高星素材警告默认拒绝（fast/qp 都不应产生高星素材）
    if (ctx.match(T.highStarConfirm, 0.10, X.centerPopup)) {
      cancelUpgradedWarning(ctx);
      return { state: "blocked", reason: "high_star_material_warning" };
    }
    if (isUpgradedWarningDialog(ctx)) {
      if (!allowUpgradedWarning) {
        cancelUpgradedWarning(ctx);
        return { state: "blocked", reason: "upgraded_material_warning" };
      }
      // 仅 qp_efficient 转移经验包允许「已强化 1★ 经验包」白名单：拖滑块解锁后只点弹窗内识别到的决定。
      if (!confirmUpgradedWarningDialog(ctx)) {
        cancelUpgradedWarning(ctx);
        return { state: "blocked", reason: "upgraded_warning_confirm_failed" };
      }
      acceptedViaWarning = true;
      continue;
    }
    // 普通二次确认框：标题 + 取消/决定按钮（标题模板在亮色背景可能假阳性，必须组合判定）
    const confirm = confirmDialogParts(ctx);
    if (confirm) {
      if (confirmed) {
        ctx.sleep(300);
        continue;
      }
      if (!confirm.decide) {
        cancelConfirmDialog(ctx);
        return { state: "blocked", reason: "confirm_decide_missing" };
      }
      const costRead = readConfirmCost(ctx);
      if (costRead === null) {
        if (Date.now() - titleDiagLogged > 3000) {
          titleDiagLogged = Date.now();
          ctx.log("warn", "craft_essence: 确认框费用OCR未读出，暂不点击，继续等待确认框/结果");
        }
        ctx.sleep(300);
        continue;
      }
      if (costRead.value !== expectedCost) {
        cancelConfirmDialog(ctx);
        return {
          state: "blocked",
          reason: `confirm_cost_mismatch: expected=${expectedCost} ocr=${costRead.value} via=${costRead.via} raw=${shortText(costRead.raw, 40)}`,
        };
      }
      ctx.tapHit(confirm.decide);
      confirmed = true;
      ctx.sleep(900);
      continue;
    }
    if (ctx.match(T.noMaterial, TH.noMaterial, X.centerPopup)) {
      dismissCenterPopup(ctx);
      return { state: "no_material" };
    }
    // 成功结果页「请点击游戏界面」：命中才点
    const hint = ctx.match(EXTRA_T.tapHint, 0.05, R.resultTapHint);
    if (hint) {
      ctx.tapHit(hint);
      ctx.sleep(550);
      continue;
    }
    // 返还经验等带关闭按钮的提示
    if (!isCraftSelectedPage(ctx)) {
      const c = ctx.match(T.closeBtn, TH.closeBtn, X.centerPopup);
      if (c && (confirmed || acceptedViaWarning)) {
        ctx.tapHit(c);
        ctx.sleep(700);
        continue;
      }
    }
    if (isCraftSelectedPage(ctx)) {
      if (!confirmed && !acceptedViaWarning) {
        // 强化按钮点击后未出现确认框且仍停在强化页：可能点击被吞（按钮未命中）或已直接完成；仅接受有明确结果，否则停止。
        if (Date.now() + 3000 > deadline) throw new Error("提交强化后未出现确认框");
        ctx.sleep(300);
        continue;
      }
      // 回强化页后再次确认没有残留确认框
      if (confirmDialogParts(ctx)) continue;
      return { state: "returned" };
    }
    if (Date.now() >= deadline) throw new Error("等待强化结果超时（45s）");
    ctx.sleep(350);
  }
}

// ---------------------------------------------------------------------------
// 锁定保护 / 造底卡 / 经验包
// ---------------------------------------------------------------------------

/** 当前已选底卡长按详情：若未锁则点详情锁图标一次并复核；只接受已核验的当前底卡。 */
function ensureCurrentBaseLocked(ctx: FlowContext, expected: CardObs): CardObs {
  refreshOk(ctx);
  longPressAt(ctx, 190, 320, 1500);
  if (!waitDetailOpen(ctx, 5000)) throw new Error("锁定保护：长按当前底卡未打开详情");
  ctx.sleep(180);
  if (!refreshOk(ctx)) throw new Error("锁定保护：详情刷新失败");
  try {
    let obs = readDetail(ctx);
    if (!sameIdentity(obs, expected)) throw new Error("锁定保护：当前底卡身份与预期不一致");
    if (obs.locked) return obs;
    const off = ctx.match(T.lockOff, TH.detailLock, R.detailLock);
    if (!off || ctx.match(T.lockOn, TH.detailLock, R.detailLock)) {
      throw new Error("锁定保护：未唯一确认详情锁图标为未锁定");
    }
    ctx.tapHit(off);
    ctx.sleep(700);
    if (!waitFor(ctx, () => {
      const on = ctx.match(T.lockOn, TH.detailLock, R.detailLock);
      const o2 = ctx.match(T.lockOff, TH.detailLock, R.detailLock);
      return on !== null && o2 === null;
    }, 2500, 150)) {
      throw new Error("锁定保护：点击锁定后未确认锁图标变为已锁定（绝不重复点击）");
    }
    if (!refreshOk(ctx)) throw new Error("锁定保护：刷新失败");
    obs = readDetail(ctx);
    if (!obs.locked) throw new Error("锁定保护：复核仍显示未锁定");
    return obs;
  } finally {
    closeDetail(ctx);
  }
}

function rawHeaderFilter(ballStar: number): (lv: ParsedLevel | null) => boolean {
  const initMax = maxLevelFor(ballStar, 0);
  // 原始未强化卡必为 Lv.1/初始上限（isUsableRawObs 同条件），表头即可排除已强化/已突破卡。
  return (lv) => lv !== null && lv.current === 1 && lv.max === initMax;
}

function isUsableRawObs(obs: CardObs, ballStar: number): boolean {
  return (
    obs.equipId !== "" &&
    obs.rarity === ballStar &&
    obs.current === 1 &&
    obs.maxLevel === maxLevelFor(ballStar, 0) &&
    obs.limitBreak === 0 &&
    obs.locked === false &&
    obs.marked === false
  );
}

interface RawGroup {
  readonly key: string;
  readonly cells: ScannedCell[];
}

/** 扫描当前（已筛选到 ballStar 的）列表全部页，按 equipId 汇总未锁原始卡。 */
function collectRawGroups(ctx: FlowContext, ballStar: number): RawGroup[] {
  const groups = new Map<string, ScannedCell[]>();
  if (!scrollCraftListTop(ctx)) throw new Error("原始底卡扫描回顶失败");
  scanList(ctx, rawHeaderFilter(ballStar), (c) => {
    if (!isUsableRawObs(c.obs, ballStar)) return false;
    const key = c.obs.equipId || c.obs.name;
    const arr = groups.get(key) ?? [];
    arr.push(c);
    groups.set(key, arr);
    return false;
  });
  const out: RawGroup[] = [];
  for (const key of Array.from(groups.keys()).sort()) out.push({ key, cells: groups.get(key) ?? [] });
  return out;
}

function findRawCellOnPage(ctx: FlowContext, ballStar: number, key: string): ScannedCell | null {
  return findOnCurrentPage(
    ctx,
    rawHeaderFilter(ballStar),
    (obs) => isUsableRawObs(obs, ballStar) && (obs.equipId || obs.name) === key,
  );
}

/**
 * 选定/制作一个可长期使用的满破底卡：
 * - 先找已有「未锁原始 ballStar 卡」的同名 ≥5 组；选一张作为底卡；
 * - 素材页选 4 张同名未锁原始卡并提交一次强化；
 * - 复核上限变为满破上限后立即锁定（未满破则锁定半成品保护并停止）。
 * 返回锁定后的底卡观测（上限 50/55，未满级）。
 */
function buildNewBase(ctx: FlowContext, opts: CraftEssenceOptions, state: RunState, ballStar: number): CardObs | null {
  const groups = collectRawGroups(ctx, ballStar);
  groups.sort((a, b) => b.cells.length - a.cells.length || a.key.localeCompare(b.key));
  let chosen: RawGroup | null = null;
  for (const g of groups) {
    if (g.cells.length >= 5 && g.cells[0].obs.equipId !== "") {
      chosen = g;
      break;
    }
  }
  if (!chosen) {
    ctx.log("info", `craft_essence: ${ballStar}★ 未找到 ≥5 张同名未锁原始礼装，无法制作新底卡`);
    return null;
  }
  ctx.log("info", `craft_essence: 选定同名原始底卡组 ${chosen.key}（${chosen.cells.length} 张）`);
  // 回到组内第一张所在页并重新定位
  const first = chosen.cells[0];
  gotoListPage(ctx, first.page);
  const baseCell = findRawCellOnPage(ctx, ballStar, chosen.key);
  if (!baseCell) throw new Error("造底卡：回页后未重新定位到同名原始卡");
  const base = selectListCell(ctx, baseCell);
  if (!isUsableRawObs(base, ballStar)) throw new Error("造底卡：已选底卡不是未锁原始卡");

  // 素材页选 4 张同名原始卡
  openMaterialList(ctx);
  applyRarityFilter(ctx, ballStar);
  if (!ensureListIcons(ctx)) throw new Error("造底卡：素材列表未能切最密档");
  scrollCraftListTop(ctx);
  clearMaterialListSelection(ctx);
  const picks: ScannedCell[] = [];
  scanList(ctx, rawHeaderFilter(ballStar), (c) => {
    if (!isUsableRawObs(c.obs, ballStar)) return false;
    if ((c.obs.equipId || c.obs.name) !== chosen!.key) return false;
    // 底卡已选入强化页，素材列表本来就不含该底卡；同名同级副本是突破所需材料，不能按身份排除。
    picks.push(c);
    return picks.length >= 4;
  });
  if (picks.length < 4) {
    try {
      clearMaterialListSelection(ctx);
      closeMaterialList(ctx);
    } catch (_e) {
      // ignore
    }
    throw new Error(`造底卡：同名素材不足 4 张（仅找到 ${picks.length}）`);
  }
  selectMaterialCells(ctx, picks, 0);
  clickMaterialDecide(ctx, false);
  const cost = readQpCost(ctx, false);
  if (cost === null) {
    try {
      clearSelectedPageMaterials(ctx);
    } catch (_e) {
      // ignore
    }
    throw new Error("造底卡：未能读出所需 QP");
  }
  if (opts.maxQp > 0 && state.committedQp + cost > opts.maxQp) {
    clearSelectedPageMaterials(ctx);
    state.batches++;
    state.committedQp += cost;
    throw new Error("造底卡批次超出 QP 预算（已清空素材，未提交）");
  }
  if (state.batches >= opts.maxBatches) {
    clearSelectedPageMaterials(ctx);
    return null;
  }
  const sub = submitEnhancement(ctx, cost, opts);
  if (sub.state === "qp_insufficient") {
    state.batches++;
    throw new Error("造底卡：QP 不足");
  }
  if (sub.state !== "returned") throw new Error("造底卡提交被阻止: " + (sub.reason ?? sub.state));
  state.batches++;
  state.committedQp += cost;
  state.freedEstimate += 4;
  const after = previewCurrentBase(ctx);
  if (!sameIdentity(after, base)) throw new Error("造底卡：强化后底卡身份变化");
  const finalMax = maxLevelFor(ballStar, 4);
  if (after.maxLevel !== finalMax || after.limitBreak !== 4) {
    // 未满破：锁定半成品保护后停止（绝不作为普通素材被吃掉）
    const prot = ensureCurrentBaseLocked(ctx, after);
    ctx.log("warn", `craft_essence: 造底卡后上限=${prot.maxLevel} 非满破，已锁半成品保护并停止`);
    return null;
  }
  const locked = ensureCurrentBaseLocked(ctx, after);
  if (!locked.locked) throw new Error("造底卡：锁定后复核仍未锁定");
  ctx.log("info", `craft_essence: 新底卡 ${locked.name} 满破上限 ${locked.maxLevel} 已锁定，当前 Lv.${locked.current}/${locked.maxLevel}`);
  return locked;
}

/** 取得一个可喂养的锁定丸子目标：优先已有半成品丸子，其次造新底卡。 */
function acquireTargetBase(ctx: FlowContext, opts: CraftEssenceOptions, state: RunState, ballStar: number): CardObs | null {
  const finalMax = maxLevelFor(ballStar, 4);
  const targetLevel = Math.min(opts.targetLevel, finalMax);
  refreshOk(ctx);
  if (isCraftSelectedPage(ctx)) {
    const cur = previewCurrentBase(ctx);
    if (isIncompleteMlbBomb(obsAsCard(cur), ballStar, targetLevel)) {
      // 允许复用当前已锁定丸子（例如换底卡后或连续运行）
      ctx.log("info", `craft_essence: 复用当前锁定丸子 ${cur.name} Lv.${cur.current}/${cur.maxLevel}`);
      return cur;
    }
  }
  openBaseList(ctx);
  applyRarityFilter(ctx, ballStar);
  if (!ensureListIcons(ctx)) throw new Error("底卡列表未能切最密档");
  scrollCraftListTop(ctx);
  let found: ScannedCell | null = null;
  scanList(
    ctx,
    // 未完成丸子必为 level < targetLevel，表头直接排除满级 50/50 锁定卡，避免逐张长按。
    (lv) => lv !== null && lv.max === finalMax && lv.current < targetLevel,
    (c) => {
      if (isIncompleteMlbBomb(obsAsCard(c.obs), ballStar, targetLevel) && c.obs.equipId !== "") {
        found = c;
        return true;
      }
      return false;
    },
  );
  if (found) {
    const cell = found as ScannedCell;
    const base = selectListCell(ctx, cell);
    if (!isIncompleteMlbBomb(obsAsCard(base), ballStar, targetLevel)) throw new Error("选定目标丸子复核不满足未满级锁定满破条件");
    ctx.log("info", `craft_essence: 选定已有锁定丸子 ${base.name} Lv.${base.current}/${base.maxLevel}`);
    return base;
  }
  if (!opts.buildBase) return null;
  // 回顶后扫描原始卡组造底卡
  if (!scrollCraftListTop(ctx)) throw new Error("底卡列表回顶失败");
  return buildNewBase(ctx, opts, state, ballStar);
}

// ---------------------------------------------------------------------------
// fast 模式
// ---------------------------------------------------------------------------

function submitAutoBatchAndVerify(
  ctx: FlowContext,
  opts: CraftEssenceOptions,
  state: RunState,
  before: CardObs,
  prevRemain: number | null,
  cost: number,
): CardObs {
  if (state.batches >= opts.maxBatches) {
    clearSelectedPageMaterials(ctx);
    throw new Error("_batch_limit_precheck");
  }
  const sub = submitEnhancement(ctx, cost, opts);
  if (sub.state === "qp_insufficient") throw new Error("_qp_insufficient");
  if (sub.state === "no_material") throw new Error("_no_material");
  if (sub.state !== "returned") throw new Error("强化提交被阻止: " + (sub.reason ?? sub.state));
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx)) throw new Error("强化返回后不在已选底卡强化页");
  const after = previewCurrentBase(ctx);
  if (!sameIdentity(after, before)) throw new Error("强化后底卡身份变化");
  if (after.locked !== true) throw new Error("强化后底卡未处于锁定状态");
  if (after.maxLevel < before.maxLevel) throw new Error("强化后底卡上限异常下降");
  const afterRemain = readRemainExp(ctx);
  const grew =
    after.current > before.current ||
    after.maxLevel > before.maxLevel ||
    (prevRemain !== null && afterRemain !== null && afterRemain > 0 && afterRemain < prevRemain);
  if (!grew) throw new Error("已提交强化但未确认等级/上限/剩余经验增长");
  state.batches++;
  state.committedQp += cost;
  state.freedEstimate += 19; // 自动填充单批最多 20 张，按 19 保守估算
  return after;
}

function runFast(ctx: FlowContext, opts: CraftEssenceOptions, state: RunState): CraftEssenceRunResult {
  ensureAtCraftRoot(ctx);
  const ballStar = opts.ballStar;
  const targetLevel = Math.min(opts.targetLevel, maxLevelFor(ballStar, 4));
  let base = acquireTargetBase(ctx, opts, state, ballStar);
  if (!base) return finish(state, false, "stopped", "no_target_or_base");

  for (;;) {
    check(ctx);
    if (state.batches >= opts.maxBatches) {
      return finish(state, state.batches > 0, "stopped", "batch_limit");
    }
    if (base.current >= targetLevel || isCompletedBombByMax(base.rarity, base.current, base.maxLevel)) {
      ctx.log("info", `craft_essence: 丸子完成 ${base.name} Lv.${base.current}/${base.maxLevel}（已完成 ${state.completedBombs + 1}）`);
      state.completedBombs++;
      if (state.completedBombs >= Math.max(1, opts.maxCompletedBombs ?? 1)) {
        return finish(state, true, "completed");
      }
      base = acquireTargetBase(ctx, opts, state, ballStar);
      if (!base) return finish(state, true, "completed", "no_more_targets");
      if (state.batches >= opts.maxBatches) {
        return finish(state, state.batches > 0, "stopped", "batch_limit");
      }
    }
    if (!clearSelectedPageMaterials(ctx)) throw new Error("强化页预选素材无法清空");
    const cur = previewCurrentBase(ctx);
    if (!sameIdentity(cur, base) || !cur.locked || cur.maxLevel !== maxLevelFor(ballStar, 4)) {
      throw new Error("喂养前底卡身份/锁定/上限复核失败");
    }
    const prevRemain = readRemainExp(ctx);
    if (cur.current < cur.maxLevel && (prevRemain === null || prevRemain <= 0)) {
      throw new Error("未能读出底卡升级剩余经验，拒绝提交");
    }
    const fill = runRecommendAutoFill(ctx, fastProfile(opts));
    if (fill === "empty") {
      return finish(state, state.batches > 0, "stopped", "materials_exhausted");
    }
    const cost = readQpCost(ctx, false);
    if (cost === null) {
      clearSelectedPageMaterials(ctx);
      throw new Error("未能读出本批所需 QP，已清空素材并停止");
    }
    if (opts.maxQp > 0 && state.committedQp + cost > opts.maxQp) {
      clearSelectedPageMaterials(ctx);
      return finish(state, state.batches > 0, "stopped", "qp_budget");
    }
    if (state.batches >= opts.maxBatches) {
      clearSelectedPageMaterials(ctx);
      return finish(state, state.batches > 0, "stopped", "batch_limit");
    }
    base = submitAutoBatchAndVerify(ctx, opts, state, cur, prevRemain, cost);
  }
}

// ---------------------------------------------------------------------------
// qp_efficient 模式（1★ 经验包 → 喂给锁定丸子）
// ---------------------------------------------------------------------------

function packetHeaderFilter(lv: ParsedLevel | null): boolean {
  return lv !== null && (lv.max === 20 || lv.max === 30 || lv.max === 40 || lv.max === 50);
}

function obsAsCard(obs: CardObs): CraftEssenceCard {
  return {
    id: obs.equipId || obs.name,
    name: obs.name,
    rarity: obs.rarity,
    limitBreak: obs.limitBreak,
    level: obs.current,
    maxLevel: obs.maxLevel,
    locked: obs.locked,
    marked: obs.marked,
  };
}

/** 在已选目标丸子页尝试把库存中的 1★ 经验包转移到丸子（最多 20 张）。 */
function tryTransferPackets(
  ctx: FlowContext,
  target: CardObs,
  opts: CraftEssenceOptions,
  state: RunState,
): { status: "submitted"; after: CardObs } | { status: "empty" } | { status: "stop"; reason: string } {
  openMaterialList(ctx);
  applyRarityFilter(ctx, 1);
  if (!ensureListIcons(ctx)) throw new Error("转移经验包：素材列表未能切最密档");
  scrollCraftListTop(ctx);
  clearMaterialListSelection(ctx);
  const picks: ScannedCell[] = [];
  scanList(ctx, packetHeaderFilter, (c) => {
    if (c.obs.rarity !== 1 || c.obs.equipId === "") return false;
    if (!isExpPacketMaterial(obsAsCard(c.obs))) return false;
    // 同名经验包是喂给同名锁定丸子的主要来源（底卡不在素材列表内），只排除与目标完全同一张卡。
    if (sameCard(c.obs, target)) return false;
    picks.push(c);
    return picks.length >= 20;
  });
  if (picks.length === 0) {
    closeMaterialList(ctx);
    return { status: "empty" };
  }
  ctx.log(
    "info",
    "craft_essence: 素材列表找到 " +
      picks.length +
      " 张可转移经验包: " +
      picks.map((p) => `${p.obs.name} Lv.${p.obs.current}/${p.obs.maxLevel} r${p.row}c${p.col}`).join(", "),
  );
  selectMaterialCells(ctx, picks, 0);
  clickMaterialDecide(ctx, true);
  const cost = readQpCost(ctx, false);
  if (cost === null) {
    clearSelectedPageMaterials(ctx);
    throw new Error("转移经验包：未能读出所需 QP，已清空素材");
  }
  if (opts.maxQp > 0 && state.committedQp + cost > opts.maxQp) {
    clearSelectedPageMaterials(ctx);
    return { status: "stop", reason: "qp_budget" };
  }
  if (state.batches >= opts.maxBatches) {
    clearSelectedPageMaterials(ctx);
    return { status: "stop", reason: "batch_limit" };
  }
  const prevRemain = readRemainExp(ctx);
  if (target.current < target.maxLevel && (prevRemain === null || prevRemain <= 0)) {
    clearSelectedPageMaterials(ctx);
    throw new Error("转移经验包：未能读出底卡升级剩余经验");
  }
  const sub = submitEnhancement(ctx, cost, opts, true);
  if (sub.state === "qp_insufficient") return { status: "stop", reason: "qp_insufficient" };
  if (sub.state === "no_material") return { status: "stop", reason: "materials_exhausted" };
  if (sub.state !== "returned") throw new Error("转移经验包被阻止: " + (sub.reason ?? sub.state));
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx)) throw new Error("转移经验包后不在强化页");
  const after = previewCurrentBase(ctx);
  if (!sameIdentity(after, target)) throw new Error("转移经验包后底卡身份变化");
  if (!after.locked) throw new Error("转移经验包后底卡未锁定");
  const afterRemain = readRemainExp(ctx);
  const grew =
    after.current > target.current ||
    after.maxLevel > target.maxLevel ||
    (prevRemain !== null && afterRemain !== null && afterRemain > 0 && afterRemain < prevRemain);
  if (!grew) throw new Error("已提交经验包转移但未确认等级/剩余经验增长");
  state.batches++;
  state.committedQp += cost;
  state.freedEstimate += picks.length;
  return { status: "submitted", after };
}

/**
 * 制作一个 1★ 经验包：
 * 1) 找同名成对未锁原始 1★（≥2 张），选一张为底卡；
 * 2) 素材页仅手动选 1 张同名未锁原始卡 → 决定 → 确认 QP → 提交 → 确认上限 20（突破 1 次）；
 * 3) 「推荐选择」仅 2★+未强化自动强化一次，无匹配再切仅 1★+未强化；产出的上限 20/30/40/50 即经验包。
 * 返回 "made" / "empty" / 其他停止原因。
 */
function makeExpPacket(ctx: FlowContext, opts: CraftEssenceOptions, state: RunState): string {
  // 此时应处于已选目标丸子页（transfer 发现无经验包后已关闭素材页）
  refreshOk(ctx);
  if (!isCraftSelectedPage(ctx)) throw new Error("制作经验包前不在已选底卡强化页");
  openBaseList(ctx);
  applyRarityFilter(ctx, 1);
  if (!ensureListIcons(ctx)) throw new Error("制作经验包：底卡列表未能切最密档");
  scrollCraftListTop(ctx);
  const groups = collectRawGroups(ctx, 1);
  groups.sort((a, b) => b.cells.length - a.cells.length || a.key.localeCompare(b.key));
  let chosen: RawGroup | null = null;
  for (const g of groups) {
    if (g.cells.length >= 2 && g.cells[0].obs.equipId !== "") {
      chosen = g;
      break;
    }
  }
  if (!chosen) return "empty";
  ctx.log("info", `craft_essence: 制作经验包底卡组 ${chosen.key}（${chosen.cells.length} 张）`);
  const first = chosen.cells[0];
  gotoListPage(ctx, first.page);
  const baseCell = findRawCellOnPage(ctx, 1, chosen.key);
  if (!baseCell) throw new Error("制作经验包：回页后未重新定位同名原始卡");
  const base = selectListCell(ctx, baseCell);
  if (!isUsableRawObs(base, 1)) throw new Error("制作经验包：底卡不是未锁原始 1★");

  openMaterialList(ctx);
  applyRarityFilter(ctx, 1);
  if (!ensureListIcons(ctx)) throw new Error("制作经验包：素材列表未能切最密档");
  scrollCraftListTop(ctx);
  clearMaterialListSelection(ctx);
  let pick: ScannedCell | null = null;
  scanList(ctx, rawHeaderFilter(1), (c) => {
    if (!isUsableRawObs(c.obs, 1)) return false;
    if ((c.obs.equipId || c.obs.name) !== chosen!.key) return false;
    pick = c;
    return true;
  });
  if (!pick) {
    closeMaterialList(ctx);
    return "empty";
  }
  const pickCell = pick as ScannedCell;
  const baseCard = {
    id: base.equipId,
    name: base.name,
    rarity: base.rarity,
    limitBreak: base.limitBreak,
    level: base.current,
    maxLevel: base.maxLevel,
    locked: base.locked,
    marked: base.marked,
  };
  if (!materialAllowed(obsAsCard(pickCell.obs), baseCard, false, false)) {
    clearMaterialListSelection(ctx);
    throw new Error("制作经验包：同名副本未通过材料白名单");
  }
  selectMaterialCells(ctx, [pickCell], 0);
  clickMaterialDecide(ctx, false);
  const cost1 = readQpCost(ctx, false);
  if (cost1 === null) {
    clearSelectedPageMaterials(ctx);
    throw new Error("制作经验包：未能读出突破批所需 QP");
  }
  if (opts.maxQp > 0 && state.committedQp + cost1 > opts.maxQp) {
    clearSelectedPageMaterials(ctx);
    return "qp_budget";
  }
  if (state.batches >= opts.maxBatches) {
    clearSelectedPageMaterials(ctx);
    return "batch_limit";
  }
  const sub1 = submitEnhancement(ctx, cost1, opts);
  if (sub1.state === "qp_insufficient") return "qp_insufficient";
  if (sub1.state === "no_material") return "materials_exhausted";
  if (sub1.state !== "returned") throw new Error("经验包同名突破被阻止: " + (sub1.reason ?? sub1.state));
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx)) throw new Error("经验包同名突破后不在强化页");
  state.batches++;
  state.committedQp += cost1;
  state.freedEstimate += 1;
  let packet = previewCurrentBase(ctx);
  if (!sameIdentity(packet, base)) throw new Error("经验包同名突破后底卡身份变化");
  if (packet.maxLevel !== 20 || packet.limitBreak !== 1) {
    throw new Error(`经验包同名突破后上限异常: ${packet.current}/${packet.maxLevel}`);
  }
  ctx.log("info", `craft_essence: 经验包底卡突破成功 ${packet.name} Lv.${packet.current}/${packet.maxLevel}`);
  // 自动配置喂料：优先仅 2★+未强化，无匹配再仅 1★+未强化（均只允许通常+未强化）
  if (state.batches >= opts.maxBatches) return "made";
  if (!clearSelectedPageMaterials(ctx)) throw new Error("经验包自动强化前清空素材失败");
  const prevRemain = readRemainExp(ctx);
  let fill = runRecommendAutoFill(ctx, PROFILE_TWO);
  if (fill === "empty") {
    fill = runRecommendAutoFill(ctx, PROFILE_ONE);
    if (fill === "empty") {
      ctx.log("info", "craft_essence: 经验包无可用 1/2★ 未强化素材，保留上限 20 底卡作为经验包");
      return "made";
    }
  }
  const cost2 = readQpCost(ctx, false);
  if (cost2 === null) {
    clearSelectedPageMaterials(ctx);
    throw new Error("经验包自动强化：未能读出所需 QP，已清空素材");
  }
  if (opts.maxQp > 0 && state.committedQp + cost2 > opts.maxQp) {
    clearSelectedPageMaterials(ctx);
    return "qp_budget";
  }
  if (state.batches >= opts.maxBatches) {
    clearSelectedPageMaterials(ctx);
    return "batch_limit";
  }
  const sub2 = submitEnhancement(ctx, cost2, opts);
  if (sub2.state === "qp_insufficient") return "qp_insufficient";
  if (sub2.state === "no_material") return "materials_exhausted";
  if (sub2.state !== "returned") throw new Error("经验包自动强化被阻止: " + (sub2.reason ?? sub2.state));
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx)) throw new Error("经验包自动强化后不在强化页");
  const after = previewCurrentBase(ctx);
  if (!sameIdentity(after, packet)) throw new Error("经验包自动强化后身份变化");
  if (after.maxLevel !== 20 && after.maxLevel !== 30 && after.maxLevel !== 40 && after.maxLevel !== 50) {
    throw new Error(`经验包自动强化后上限非法: ${after.current}/${after.maxLevel}`);
  }
  const afterRemain = readRemainExp(ctx);
  const grew =
    after.current > packet.current ||
    after.maxLevel > packet.maxLevel ||
    (prevRemain !== null && afterRemain !== null && afterRemain > 0 && afterRemain < prevRemain);
  if (!grew) throw new Error("经验包自动强化后未确认等级/经验增长");
  state.batches++;
  state.committedQp += cost2;
  state.freedEstimate += 19;
  packet = after;
  ctx.log("info", `craft_essence: 经验包完成 ${packet.name} Lv.${packet.current}/${packet.maxLevel}`);
  return "made";
}

function runQpEfficient(ctx: FlowContext, opts: CraftEssenceOptions, state: RunState): CraftEssenceRunResult {
  ensureAtCraftRoot(ctx);
  const maxBombs = Math.max(1, opts.maxCompletedBombs ?? 8);
  let cur = acquireTargetBase(ctx, opts, state, 1);
  if (!cur) return finish(state, false, "stopped", "no_target_or_base");
  let loops = 0;
  const maxLoops = Math.max(16, opts.maxBatches * 6 + 16);
  for (;;) {
    check(ctx);
    if (loops++ > maxLoops) throw new Error("qp_efficient 循环超出安全上限");
    if (state.batches >= opts.maxBatches) {
      return finish(state, state.batches > 0, "stopped", "batch_limit");
    }
    if (cur.current >= opts.targetLevel || isCompletedBombByMax(cur.rarity, cur.current, cur.maxLevel)) {
      ctx.log("info", `craft_essence: 丸子完成 ${cur.name} Lv.${cur.current}/${cur.maxLevel}（已完成 ${state.completedBombs + 1}）`);
      state.completedBombs++;
      if (state.completedBombs >= maxBombs) return finish(state, true, "completed");
      cur = acquireTargetBase(ctx, opts, state, 1);
      if (!cur) return finish(state, true, "completed", "no_more_targets");
      continue;
    }
    // 1) 尝试转移库存经验包
    const tr = tryTransferPackets(ctx, cur, opts, state);
    if (tr.status === "stop") return finish(state, state.batches > 0, "stopped", tr.reason);
    if (tr.status === "submitted") {
      cur = tr.after;
      continue;
    }
    // 2) 无经验包 → 制作一个经验包
    if (state.batches >= opts.maxBatches) {
      return finish(state, state.batches > 0, "stopped", "batch_limit");
    }
    const mk = makeExpPacket(ctx, opts, state);
    if (mk === "made") {
      // 制作经验包后当前已选底卡是经验包；重新定位锁定丸子目标
      cur = acquireTargetBase(ctx, opts, state, 1);
      if (!cur) return finish(state, state.completedBombs > 0 || state.batches > 0, "stopped", "no_target");
      continue;
    }
    if (mk === "qp_budget" || mk === "batch_limit" || mk === "qp_insufficient" || mk === "materials_exhausted") {
      return finish(state, state.batches > 0, "stopped", mk);
    }
    if (mk === "empty") return finish(state, state.batches > 0, "stopped", "materials_exhausted");
    return finish(state, state.batches > 0, "stopped", mk);
  }
}

// ---------------------------------------------------------------------------
// 入口
// ---------------------------------------------------------------------------

function finish(state: RunState, ok: boolean, outcome: CraftEssenceRunResult["outcome"], reason?: string): CraftEssenceRunResult {
  return {
    ok,
    outcome,
    reason,
    batches: state.batches,
    completedBombs: state.completedBombs,
    committedQp: state.committedQp,
    freedEstimate: state.freedEstimate,
  };
}

function safeReturnMain(ctx: FlowContext): void {
  try {
    if (!refreshOk(ctx)) return;
    if (filterPanelOpen(ctx)) dismissStrayFilterPanel(ctx);
    if (isAnyCraftPage(ctx) || isBaseOrMaterialList(ctx)) {
      // 若在列表/素材页，先清掉预选并返回；失败不阻断 finally
      if (isMaterialListPage(ctx)) {
        try {
          const n = readMaterialCount(ctx);
          if (n !== null && n > 0) clearMaterialListSelection(ctx);
        } catch (_e) {
          // ignore
        }
      }
      if (isBaseOrMaterialList(ctx)) {
        try {
          restoreDefaultFilter(ctx);
        } catch (_e) {
          // ignore
        }
      }
    }
    returnToMain(ctx, { maxSteps: 10, stepSleepMs: 900, refresh: () => refreshOk(ctx) });
  } catch (_e) {
    // ignore
  }
}

/**
 * 独立入口（flow:craft_essence 与日常清理共用）。
 * dry_run=true：仅做模板预检，不导航不点击。
 */
export function runCraftEssence(ctx: FlowContext, opts: CraftEssenceOptions): CraftEssenceRunResult {
  const state: RunState = { batches: 0, committedQp: 0, freedEstimate: 0, completedBombs: 0, manualSelections: 0 };
  ctx.log(
    "info",
    `craft_essence: mode=${opts.mode} ball_star=${opts.ballStar} target=${opts.targetLevel} max_batches=${opts.maxBatches} max_qp=${opts.maxQp} build_base=${opts.buildBase} eat3=${opts.eat3} eat4=${opts.eat4} dry_run=${opts.dryRun}`,
  );
  const missing = preflightTemplates(ctx);
  if (missing.length > 0) {
    ctx.log("warn", "craft_essence: 模板预检失败（fail-closed，不点击）：" + missing.slice(0, 8).join(", "));
    return finish(state, false, "pending_templates", "missing_templates: " + missing.slice(0, 8).join(","));
  }
  if (opts.dryRun || opts.probeOnly) {
    ctx.log("info", "craft_essence: dry_run 模板预检通过（未导航、未点击、未消耗）");
    return finish(state, true, "dry_run");
  }
  let result: CraftEssenceRunResult;
  try {
    // 安全硬约束：qp_efficient 仅支持 1★；3★/4★ 日常入口外部恒传 false
    const effective: CraftEssenceOptions =
      opts.mode === "qp_efficient" ? { ...opts, ballStar: 1 } : opts;
    if (effective.mode === "qp_efficient") {
      result = runQpEfficient(ctx, effective, state);
    } else {
      result = runFast(ctx, effective, state);
    }
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    if (msg === "cancelled") {
      result = finish(state, false, "stopped", "cancelled");
    } else if (msg === "_qp_insufficient") {
      result = finish(state, state.batches > 0, "stopped", "qp_insufficient");
    } else if (msg === "_no_material") {
      result = finish(state, state.batches > 0, "stopped", "materials_exhausted");
    } else if (msg === "_batch_limit_precheck") {
      result = finish(state, state.batches > 0, "stopped", "batch_limit");
    } else {
      ctx.log("error", "craft_essence 失败: " + shortText(msg, 300));
      result = finish(state, false, "failed", msg);
    }
  }
  safeReturnMain(ctx);
  ctx.log(
    "info",
    `craft_essence 结束 outcome=${result.outcome} ok=${result.ok} reason=${result.reason ?? "-"} batches=${result.batches} bombs=${result.completedBombs} qp=${result.committedQp} freed_est=${result.freedEstimate}`,
  );
  return result;
}

// ---------------------------------------------------------------------------
// 日常清理守卫
// ---------------------------------------------------------------------------

export interface SpaceReliefOptions {
  readonly triggerFreeSlots: number;
  readonly targetFreeSlots: number;
  readonly maxBatches: number;
  readonly maxQp: number;
}

export interface SpaceReliefResult {
  readonly attempted: boolean;
  readonly ok: boolean;
  readonly reason: string;
  readonly before?: EquipCapacity;
  readonly after?: EquipCapacity;
  readonly batches: number;
  readonly committedQp: number;
  readonly craft?: CraftEssenceRunResult;
}

/**
 * 日常礼装背包守卫：探针读礼装栏位，空闲 ≤ trigger 时用 fast 模式清理到 target 空闲。
 * 仅在确实触发时进入强化页；未触发/探针失败直接返回（不阻断日常）。
 */
export function runSpaceReliefIfNeeded(ctx: FlowContext, cfg: SpaceReliefOptions): SpaceReliefResult {
  const before = probeEquipCapacity(ctx);
  if (!before) {
    return { attempted: false, ok: false, reason: "capacity_probe_failed", batches: 0, committedQp: 0 };
  }
  if (before.free > cfg.triggerFreeSlots) {
    ctx.log("info", `daily_craft: 礼装空闲 ${before.free} > 触发阈值 ${cfg.triggerFreeSlots}，无需搓丸子`);
    return { attempted: false, ok: true, reason: "free_slots_above_trigger", before, batches: 0, committedQp: 0 };
  }
  const batches = computeReliefBatches(before.free, cfg.targetFreeSlots, cfg.maxBatches);
  if (batches <= 0) {
    return { attempted: false, ok: true, reason: "target_already_met", before, batches: 0, committedQp: 0 };
  }
  ctx.log(
    "info",
    `daily_craft: 礼装空闲 ${before.free}/${before.cap} ≤ ${cfg.triggerFreeSlots}，触发搓丸子清理 → 目标空闲 ${cfg.targetFreeSlots}，计划 ${batches} 批，QP 预算 ${cfg.maxQp}`,
  );
  const opts: CraftEssenceOptions = {
    mode: "fast",
    ballStar: 1,
    targetLevel: 50,
    maxRounds: batches,
    maxBatches: batches,
    maxQp: cfg.maxQp,
    buildBase: true,
    eat3: false,
    eat4: false,
    dryRun: false,
    probeOnly: false,
    maxCompletedBombs: 99,
  };
  const craft = runCraftEssence(ctx, opts);
  const after = probeEquipCapacity(ctx);
  if (after) {
    ctx.log("info", `daily_craft: 清理后礼装栏位 ${after.used}/${after.cap}（空闲 ${after.free}，实际释放 ${after.free - before.free} 格）`);
  } else {
    ctx.log("warn", "daily_craft: 清理后容量复测失败");
  }
  return {
    attempted: true,
    ok: craft.ok,
    reason: craft.reason ?? craft.outcome,
    before,
    after: after ?? undefined,
    batches: craft.batches,
    committedQp: craft.committedQp,
    craft,
  };
}
