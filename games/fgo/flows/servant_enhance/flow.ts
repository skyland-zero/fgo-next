import type { FlowContext, Hit, NativeHit, Rect } from "../../types/fgo";
import { asBool, asInt, asNonEmptyStr } from "../_shared/opts";
import { swipeRect } from "../_shared/list_nav";
import { FULL_SCREEN, isNetworkError } from "../_shared/screen";
import { scrollToTop } from "../_shared/scrollbar";
import { ensureDenseList, ensureFinestList } from "../_shared/list_scale";
import { runGiftbox } from "../_shared/giftbox";

// 强化从者（TS 编排）。Zig 只保留只读识别查询：
//   fgo.servant-locate / fgo.servant-verify / fgo.servant-info
// 其余（导航、列表缩放、选人编排/黑名单/翻页、素材选择、再临、强化循环、礼物盒补领）全在 TS。
// 识别原则：静态 UI 用既有 enhance/ 自采模板；动态文本才用 OCR；不写死点击坐标（tapHit 识别命中 / tapRoi 识别派生 ROI）。

const ROI = {
  synthTitle: { x: 1100, y: 0, w: 180, h: 110 },
  skillTitle: { x: 900, y: 0, w: 380, h: 120 },
  enhanceMark: { x: 77, y: 293, w: 240, h: 216 },
  bars: { x: 620, y: 80, w: 620, h: 620 },
  menuIcon: { x: 300, y: 500, w: 400, h: 220 },
  noticeClose: { x: 1180, y: 0, w: 100, h: 110 },
  closeBtn: { x: 0, y: 0, w: 260, h: 110 },
  closeBtnWide: { x: 0, y: 0, w: 220, h: 110 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  invMenu: { x: 1089, y: 599, w: 191, h: 86 },
  // 合成页（短列表，仅约 85px 滚动量）滑块上沿实测 tl.y=100（强化任务列表为 94），
  // 默认 topTip 装不下，放宽到 tl.y<=108；顶部/底部滑块相距 85px，不会和滚动态混淆。
  synthTopTip: { x: 1230, y: 84, w: 50, h: 44 },
  full: { x: 0, y: 0, w: 1280, h: 720 },
  level: { x: 396, y: 450, w: 200, h: 47 },
  levelNumber: { x: 442, y: 451, w: 152, h: 46 },
  slot: { x: 394, y: 194, w: 80, h: 84 },
  resultTouch: { x: 390, y: 640, w: 525, h: 65 },
  upgradeBtn: { x: 1000, y: 600, w: 260, h: 100 },
  goto: { x: 900, y: 280, w: 340, h: 120 },
  // 再临结果页「前往强化从者」按钮（MaaFgo 突破完成标记 ROI [850,200,400,175]）：点击直接回增强页并保留已选从者。
  breakthroughDone: { x: 850, y: 200, w: 400, h: 175 },
  backMenu: { x: 0, y: 0, w: 260, h: 110 },
  tapHint: { x: 340, y: 610, w: 600, h: 110 },
  selectedCount: { x: 405, y: 100, w: 275, h: 50 },
  clearAll: { x: 1040, y: 170, w: 240, h: 80 },
  overflow: { x: 480, y: 520, w: 360, h: 140 },
  detail: { x: 180, y: 520, w: 700, h: 140 },
  itemShort: { x: 330, y: 60, w: 400, h: 100 },
  recommend: { x: 1000, y: 110, w: 170, h: 70 },
  recommendClose: { x: 300, y: 590, w: 320, h: 90 },
  toggle: { x: 750, y: 390, w: 110, h: 100 },
  selectPlusPanel: { x: 0, y: 80, w: 430, h: 630 },
  backBtn: { x: 0, y: 0, w: 230, h: 100 },
} as const;

const TH = {
  synthTitle: 0.02,
  bar: 0.02,
  skillTitle: 0.02,
  pageTitleServant: 0.02,
  enhanceMark: 0.14,
  enhanceJudge: 0.08,
  menuIcon: 0.14,
  noticeClose: 0.02,
  closeBtn: 0.14,
  menu: 0.05,
  invMenu: 0.14,
  default: 0.14,
  overflow: 0.05,
  detail: 0.05,
  clearAllNav: 0.30,
  backMenu: 0.05,
  tapHint: 0.05,
  tapHintCore: 0.10,
  allDone: 0.08,
  recommendClose: 0.04,
  networkError: 0.03,
  confirmWide: 0.08,
} as const;

// 密排素材网格（7 列 × 4 行可见）：与 Zig task_enhance.zig 同常量。
const GRID_COLS = 7;
const GRID_ROWS = 4;
const GRID_COL0_X = 132;
const GRID_COL_PITCH = 120;
const GRID_ROW0_Y = 253;
const GRID_ROW_PITCH = 130;

// 选人头像多帧采样（零成本兜底）：首帧命中即停；未命中时按相位多采几帧，
// 仅用于叠字/动画帧遮挡眼部特征的极端情况，不依赖任何活动识别。
const EXP_SAMPLE_DELAYS_MS = [0, 420, 570, 430, 580];

interface Opts {
  stopAfter: string;
  servantId: string;
  materialMode: "auto" | "manual";
  targetLevel: number;
  maxRounds: number;
  stopAtCap: boolean;
  useStar: boolean[]; // 下标 1..5
  includeFou: boolean;
  tidyGiftbox: boolean;
  mailMode: "stack" | "all";
  mailMaxStack: number;
  mailMaxSelect: number;
  mailStar3: boolean;
  mailStar4: boolean;
  mailStar5: boolean;
  mailScrollsPerBatch: number;
  mailMaxBatches: number;
}

function readOpts(ctx: FlowContext): Opts {
  const o = ctx.options || {};
  const star = (k: string, def: boolean): boolean => asBool(o[k], def);
  return {
    stopAfter: asNonEmptyStr(o.stop_after, "all"),
    servantId: asNonEmptyStr(o.servant_id, ""),
    materialMode: asNonEmptyStr(o.material_mode, "auto") === "manual" ? "manual" : "auto",
    targetLevel: Math.max(0, asInt(o.target_level, 0)),
    maxRounds: Math.max(1, asInt(o.max_rounds, 120)),
    stopAtCap: asBool(o.stop_at_cap, false),
    useStar: [false, star("use_star1", false), star("use_star2", false), star("use_star3", true), star("use_star4", true), star("use_star5", true)],
    includeFou: asBool(o.include_fou, false),
    tidyGiftbox: asBool(o.tidy_giftbox, false),
    mailMode: asNonEmptyStr(o.mail_mode, "stack") === "all" ? "all" : "stack",
    mailMaxStack: asInt(o.mail_max_stack, 10),
    mailMaxSelect: asInt(o.mail_max_select, 99),
    mailStar3: asBool(o.mail_star3, true),
    mailStar4: asBool(o.mail_star4, true),
    mailStar5: asBool(o.mail_star5, true),
    mailScrollsPerBatch: asInt(o.mail_scrolls_per_batch, 10),
    mailMaxBatches: asInt(o.mail_max_batches, 20),
  };
}

function check(ctx: FlowContext): void {
  if (ctx.cancelled()) throw new Error("flow cancelled");
}

function refreshOk(ctx: FlowContext): boolean {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}

function hit(ctx: FlowContext, name: string, thr: number, roi?: Rect): Hit | null {
  return ctx.match(name, thr, roi);
}

function tap(ctx: FlowContext, name: string, thr: number, roi: Rect): boolean {
  const h = ctx.match(name, thr, roi);
  if (!h) return false;
  ctx.tapHit(h);
  return true;
}

function ocrSafe(ctx: FlowContext, roi: Rect): string {
  try {
    return ctx.ocr(roi);
  } catch (e) {
    return "";
  }
}

function isSynthPage(ctx: FlowContext): boolean {
  return hit(ctx, "enhance/synth_title", TH.synthTitle, ROI.synthTitle) !== null;
}

function isSkillPage(ctx: FlowContext): boolean {
  return hit(ctx, "enhance/skill_interface", TH.skillTitle, ROI.skillTitle) !== null;
}

/// 从者强化页（含未选人/已选人）：与 Zig onEnhancePage 同口径。
function isEnhancePage(ctx: FlowContext): boolean {
  return (
    hit(ctx, "enhance/interface_mark", TH.enhanceMark, ROI.enhanceMark) !== null ||
    hit(ctx, "enhance/interface_judge", TH.enhanceJudge, ROI.full) !== null ||
    hit(ctx, "enhance/page_title_servant", TH.pageTitleServant, ROI.full) !== null
  );
}

function onAscendPage(ctx: FlowContext): boolean {
  return hit(ctx, "enhance/back_menu_btn", TH.backMenu, ROI.backMenu) !== null;
}

/// 再临结果页「前往强化从者」按钮：识别命中后点击，直接回强化页并保留已选从者（不绕回顶层菜单）。
function tapAscendDirect(ctx: FlowContext): boolean {
  const btn = hit(ctx, "enhance/breakthrough_done", TH.default, ROI.breakthroughDone);
  if (!btn) return false;
  ctx.tapHit(btn);
  ctx.sleep(1500);
  if (!refreshOk(ctx)) return false;
  if (isEnhancePage(ctx)) {
    ctx.log("info", "已通过「前往强化从者」直接返回强化页");
    return true;
  }
  return false;
}

function onTapHint(ctx: FlowContext): boolean {
  if (hit(ctx, "enhance/tap_hint", TH.tapHint, ROI.tapHint) !== null) return true;
  return hit(ctx, "settle/tap_hint_core", TH.tapHintCore, ROI.resultTouch) !== null;
}

type NavResult = "synth" | "enhance";

/// 从任意界面导航到强化合成页（或已在从者强化页）。含残留素材页/结果页/再临页处理。
function navigateToSynth(ctx: FlowContext): NavResult {
  const deadline = Date.now() + 25000;
  for (;;) {
    check(ctx);
    if (Date.now() > deadline) ctx.fail("未能进入强化菜单，停机保留现场");
    ctx.refresh();
    if (hit(ctx, "enhance/overflow_close", TH.overflow, ROI.overflow) !== null) {
      tap(ctx, "enhance/overflow_close", TH.overflow, ROI.overflow);
      ctx.sleep(800);
      continue;
    }
    // 推荐选择对话框残留：先关闭再判页面。
    if (tap(ctx, "enhance/recommend_close", TH.recommendClose, ROI.recommendClose)) {
      ctx.sleep(800);
      continue;
    }
    if (hit(ctx, "enhance/clear_all", TH.clearAllNav, ROI.clearAll) !== null) {
      tap(ctx, "enhance/close_btn", TH.default, ROI.closeBtnWide);
      ctx.sleep(1000);
      continue;
    }
    // 误入技能强化页：点左上「关闭」回合成页（须在 enhance 页判定前，两页标题模板相似）。
    if (isSkillPage(ctx)) {
      tap(ctx, "enhance/close_btn", TH.closeBtn, ROI.closeBtn);
      ctx.sleep(1200);
      continue;
    }
    if (onTapHint(ctx)) {
      if (!tap(ctx, "enhance/tap_hint", TH.tapHint, ROI.tapHint)) ctx.tapRoi(ROI.resultTouch);
      ctx.sleep(800);
      continue;
    }
    if (isEnhancePage(ctx)) return "enhance";
    if (isSynthPage(ctx)) return "synth";
    if (onAscendPage(ctx)) {
      if (tapAscendDirect(ctx)) continue;
      if (!tap(ctx, "enhance/back_menu_btn", TH.backMenu, ROI.backMenu)) {
        tap(ctx, "enhance/goto_enhance_text", TH.default, ROI.goto);
      }
      ctx.sleep(1200);
      continue;
    }
    // 图标行菜单浮层打开时先点「强化」入口。
    if (tap(ctx, "enhance/menu_enhance_icon", TH.menuIcon, ROI.menuIcon)) {
      ctx.sleep(1200);
      continue;
    }
    // 公告弹窗：紧阈值，且必须晚于已知页面判定，避免页面标题字芯误命中。
    if (tap(ctx, "enhance/notice_close", TH.noticeClose, ROI.noticeClose)) {
      ctx.sleep(1000);
      continue;
    }
    // 通用「关闭」按钮（礼物盒/强化顶层等；主界面「通知」实测 0.078，0.03 紧阈值不误触）。
    if (tap(ctx, "后退按钮", 0.03, ROI.backBtn)) {
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "menu_cn", TH.menu, ROI.mainMenu) || tap(ctx, "inventory/menu", TH.invMenu, ROI.invMenu)) {
      ctx.sleep(800);
      continue;
    }
    ctx.sleep(500);
  }
}

/// 阶段 3 用：从任意界面回到从者强化页（再临页/礼物盒/结果页/合成页等残页，对齐 Zig navigateToEnhance）。
function navigateToEnhancePage(ctx: FlowContext): boolean {
  const deadline = Date.now() + 25000;
  for (;;) {
    check(ctx);
    if (Date.now() > deadline) {
      ctx.log("error", "未能进入从者强化界面，停机保留现场");
      return false;
    }
    if (!refreshOk(ctx)) return false;
    if (hit(ctx, "enhance/overflow_close", TH.overflow, ROI.overflow) !== null) {
      tap(ctx, "enhance/overflow_close", TH.overflow, ROI.overflow);
      ctx.sleep(800);
      continue;
    }
    if (tap(ctx, "enhance/recommend_close", TH.recommendClose, ROI.recommendClose)) {
      ctx.sleep(800);
      continue;
    }
    if (hit(ctx, "enhance/clear_all", TH.clearAllNav, ROI.clearAll) !== null) {
      tap(ctx, "enhance/close_btn", TH.default, ROI.closeBtnWide);
      ctx.sleep(1000);
      continue;
    }
    if (isSkillPage(ctx)) {
      tap(ctx, "enhance/close_btn", TH.closeBtn, ROI.closeBtn);
      ctx.sleep(1200);
      continue;
    }
    if (onTapHint(ctx)) {
      if (!tap(ctx, "enhance/tap_hint", TH.tapHint, ROI.tapHint)) ctx.tapRoi(ROI.resultTouch);
      ctx.sleep(800);
      continue;
    }
    if (isEnhancePage(ctx)) return true;
    if (onAscendPage(ctx)) {
      if (tapAscendDirect(ctx)) continue;
      if (!tap(ctx, "enhance/back_menu_btn", TH.backMenu, ROI.backMenu)) {
        tap(ctx, "enhance/goto_enhance_text", TH.default, ROI.goto);
      }
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "enhance/menu_enhance_icon", TH.menuIcon, ROI.menuIcon)) {
      ctx.sleep(1200);
      continue;
    }
    if (isSynthPage(ctx)) {
      const bar = hit(ctx, "enhance/servant_up_bar", TH.bar, ROI.full);
      if (bar) {
        ctx.tapHit(bar);
        ctx.sleep(1200);
        continue;
      }
      const sx = 950 / 1280;
      ctx.swipe(sx, 240 / 720, sx, 520 / 720, 800);
      ctx.sleep(600);
      continue;
    }
    if (tap(ctx, "enhance/notice_close", TH.noticeClose, ROI.noticeClose)) {
      ctx.sleep(1000);
      continue;
    }
    if (tap(ctx, "后退按钮", 0.03, ROI.backBtn)) {
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "menu_cn", TH.menu, ROI.mainMenu) || tap(ctx, "inventory/menu", TH.invMenu, ROI.invMenu)) {
      ctx.sleep(800);
      continue;
    }
    ctx.sleep(500);
  }
}

/// 确保「从者强化」条可见（合成页顶部）：优先拖滚动条回顶，识别不到滑块才回退内容滑动。
function ensureServantBar(ctx: FlowContext): Hit {
  for (let attempt = 0; attempt < 4; attempt++) {
    check(ctx);
    ctx.refresh();
    const bar = hit(ctx, "enhance/servant_up_bar", TH.bar, ROI.bars);
    if (bar) return bar;
    const r = scrollToTop(ctx, { topTipRoi: ROI.synthTopTip, shouldContinue: () => isSynthPage(ctx) });
    if (r === "left_page") ctx.fail("回顶过程中离开了强化菜单，停机保留现场");
    if (r === "fallback") {
      // 内容下拉回顶（端点来自列表区矩形）。
      const x = (ROI.bars.x + ROI.bars.w / 2) / 1280;
      ctx.swipe(x, (ROI.bars.y + 160) / 720, x, (ROI.bars.y + 440) / 720, 600, 100);
      ctx.sleep(600);
    }
  }
  ctx.refresh();
  const last = hit(ctx, "enhance/servant_up_bar", TH.bar, ROI.bars);
  if (!last) ctx.fail("回顶后仍未识别到「从者强化」条，停机保留现场");
  return last as Hit;
}

function enterEnhancePage(ctx: FlowContext): void {
  ctx.refresh();
  const bar = hit(ctx, "enhance/servant_up_bar", TH.bar, ROI.bars);
  if (!bar) ctx.fail("进入从者强化页前未识别到「从者强化」条，停机保留现场");
  ctx.tapHit(bar as Hit);
  const deadline = Date.now() + 8000;
  while (Date.now() < deadline) {
    check(ctx);
    ctx.sleep(600);
    ctx.refresh();
    if (isEnhancePage(ctx)) return;
  }
  ctx.fail("点击「从者强化」条后未进入从者强化页，停机保留现场");
}

const SEL = {
  panel: { x: 0, y: 80, w: 430, h: 630 },
  reselect: { x: 170, y: 8, w: 170, h: 80 },
  zoom: { x: 2, y: 598, w: 110, h: 122 },
  filterBtn: { x: 860, y: 90, w: 170, h: 70 },
  filterReset: { x: 80, y: 590, w: 300, h: 90 },
  filterDecide: { x: 900, y: 590, w: 300, h: 90 },
  list: { x: 70, y: 165, w: 1160, h: 530 },
} as const;

function isListOpen(ctx: FlowContext): boolean {
  return (
    hit(ctx, "bond_fill/icon_scale_dense", TH.default, SEL.zoom) !== null ||
    hit(ctx, "bond_fill/icon_scale_large", TH.default, SEL.zoom) !== null ||
    hit(ctx, "inventory/icon_scale_small", TH.default, SEL.zoom) !== null
  );
}

/// 从强化页（未选人「+」/已选人「重新选择」）打开从者选择列表。
function openSelectList(ctx: FlowContext): boolean {
  ctx.refresh();
  if (isListOpen(ctx)) return true;
  if (!(tap(ctx, "enhance/servant_select_plus", TH.default, SEL.panel) || tap(ctx, "enhance/reselect_btn", TH.default, SEL.reselect))) {
    return false;
  }
  ctx.sleep(1500);
  ctx.refresh();
  return isListOpen(ctx);
}

/// 打开筛选面板：蓝底未激活态用 enhance/filter_btn（thr 0.14）；
/// 筛选生效时按钮变橙底，用自采字芯模板 enhance/filter_btn_active（thr 0.006）。
function openFilterPanel(ctx: FlowContext): boolean {
  const normal = hit(ctx, "enhance/filter_btn", TH.default, SEL.filterBtn);
  if (normal) {
    ctx.tapHit(normal);
    return true;
  }
  const active = hit(ctx, "enhance/filter_btn_active", 0.006, SEL.filterBtn);
  if (active) {
    ctx.tapHit(active);
    return true;
  }
  return false;
}

/// 游戏会记住上次筛选（如仅某职阶）：先打开筛选面板回到初始设定再决定。
function resetFilter(ctx: FlowContext): void {
  ctx.refresh();
  if (!openFilterPanel(ctx)) return;
  ctx.sleep(1200);
  ctx.refresh();
  if (tap(ctx, "enhance/filter_reset", TH.default, SEL.filterReset)) {
    ctx.sleep(600);
    ctx.refresh();
  }
  if (tap(ctx, "enhance/filter_decide", TH.default, SEL.filterDecide)) ctx.sleep(1500);
}

function swipeList(ctx: FlowContext, fromRatio: number, toRatio: number, ms: number): void {
  swipeRect(ctx, SEL.list, fromRatio, toRatio, ms);
}

interface LocateResult {
  found: boolean;
  score: number;
  second: number;
  margin: number;
  stem: number;
  region: number;
  center: { x: number; y: number };
  rect: { x: number; y: number; w: number; h: number };
  rows_detected: number;
  hitId?: number;
}

interface VerifyResult {
  ok: boolean;
  level: number;
  level_ok: boolean;
  plus_present: boolean;
  stats_ok: boolean;
  expected_hp?: number;
  expected_atk?: number;
}

interface ServantInfo {
  id: string;
  name: string;
  class: string;
  rarity: number;
}

function callLocate(ctx: FlowContext, servantId: string, banned: { x: number; y: number }[]): LocateResult {
  const args = JSON.stringify({ servant_id: servantId, banned, layout: "enhance" });
  try {
    return ctx.callNative("fgo.servant-locate", args) as LocateResult;
  } catch (e) {
    ctx.fail("fgo.servant-locate 查询失败: " + String(e));
    throw e;
  }
}

function callVerify(ctx: FlowContext, servantId: string): VerifyResult {
  try {
    return ctx.callNative("fgo.servant-verify", JSON.stringify({ servant_id: servantId })) as VerifyResult;
  } catch (e) {
    ctx.fail("fgo.servant-verify 查询失败: " + String(e));
    throw e;
  }
}

function callInfo(ctx: FlowContext, servantId: string): ServantInfo {
  try {
    return ctx.callNative("fgo.servant-info", JSON.stringify({ servant_id: servantId })) as ServantInfo;
  } catch (e) {
    ctx.fail("fgo.servant-info 查询失败: " + String(e));
    throw e;
  }
}

/// 在从者强化页选中目标从者：头像定位/身份核验在 Zig 只读查询，翻页/黑名单/多帧采样/点击在 TS。
function selectServant(ctx: FlowContext, servantId: string): void {
  ctx.refresh();
  // 已选中的就是目标则直接复用。
  if (isEnhancePage(ctx) && callVerify(ctx, servantId).ok) {
    ctx.log("info", "当前已选中目标从者，跳过选人");
    return;
  }
  if (!openSelectList(ctx)) ctx.fail("未能打开从者选择列表（「+」/重新选择均未命中），停机保留现场");
  resetFilter(ctx);
  if (!ensureFinestList(ctx)) ctx.fail("从者选择列表未能切到最密档（4x4），停机保留现场");
  // 列表滚动位置会被游戏记住：先滑回顶部再从头搜索。
  for (let i = 0; i < 6; i++) {
    check(ctx);
    swipeList(ctx, 0.07, 0.75, 800);
    ctx.sleep(350);
  }
  const banned: { x: number; y: number }[] = [];
  let lastClick: { x: number; y: number } | null = null;
  for (let page = 0; page < 80; page++) {
    check(ctx);
    let located: LocateResult | null = null;
    for (const delay of EXP_SAMPLE_DELAYS_MS) {
      if (delay > 0) ctx.sleep(delay);
      check(ctx);
      const r = callLocate(ctx, servantId, banned);
      if (r.found) {
        located = r;
        break;
      }
    }
    if (located) {
      if (typeof located.hitId !== "number") ctx.fail("头像定位命中但缺少可点击 hitId，停机保留现场");
      ctx.log("info", "选人候选 score=" + located.score.toFixed(3) + " second=" + located.second.toFixed(3) + " at (" + located.center.x + "," + located.center.y + ")");
      ctx.tapHit({ id: located.hitId } as NativeHit);
      lastClick = { x: located.center.x, y: located.center.y };
      ctx.sleep(1200);
      if (!refreshOk(ctx)) ctx.fail("核验刷新画面失败，停机保留现场");
      if (callVerify(ctx, servantId).ok) return;
      // 核验失败：把最近一次点击位置加入黑名单，重新打开列表后在同一页继续（不翻页）。
      if (lastClick) banned.push({ x: lastClick.x, y: lastClick.y });
      if (!openSelectList(ctx)) ctx.fail("选错从者后无法重新打开列表，停机保留现场");
      if (!ensureFinestList(ctx)) ctx.fail("重新打开列表后未能切到最密档（4x4），停机保留现场");
      continue;
    }
    swipeList(ctx, 0.75, 0.07, 800);
    ctx.sleep(400);
  }
  ctx.fail("列表翻页 80 轮仍未定位到目标从者，停机保留现场");
}

// ---------------------------------------------------------------------------
// 阶段 3：强化循环（等级/再临/素材/单次强化/停点），对照 Zig runEnhance 逐段移植。
// ---------------------------------------------------------------------------

function parseFirstInt(text: string): number | null {
  let value = -1;
  let seen = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (c >= "0" && c <= "9") {
      if (value < 0) value = 0;
      value = value * 10 + (c.charCodeAt(0) - 48);
      seen = true;
      if (value > 1000000) return null;
    } else if (seen && c !== "," && c !== ".") {
      break;
    }
  }
  if (!seen) return null;
  return value;
}

function ocrLevel(ctx: FlowContext, roi: Rect): number | null {
  let text = "";
  try {
    text = ctx.ocr(roi);
  } catch (e) {
    return null;
  }
  const v = parseFirstInt(text);
  if (v === null || v < 1 || v > 120) return null;
  return v;
}

function parseSelectedCountText(text: string): number | null {
  const slash = text.indexOf("/");
  if (slash < 0) return null;
  const head = text.slice(0, slash).trim();
  let begin = head.length;
  while (begin > 0 && head[begin - 1] >= "0" && head[begin - 1] <= "9") begin--;
  if (begin === head.length) return null;
  const v = parseInt(head.slice(begin), 10);
  if (isNaN(v) || v < 0 || v > 20) return null;
  return v;
}

function selectedCount(ctx: FlowContext): number | null {
  let text = "";
  try {
    text = ctx.ocr(ROI.selectedCount);
  } catch (e) {
    return null;
  }
  return parseSelectedCountText(text);
}

function emberStarFromName(text: string): number | null {
  if (text.indexOf("业火") >= 0) return 5;
  if (text.indexOf("猛火") >= 0) return 4;
  if (text.indexOf("大火") >= 0) return 3;
  if (text.indexOf("灯火") >= 0) return 2;
  if (text.indexOf("种火") >= 0) return 1;
  return null;
}

function isFouName(text: string): boolean {
  return text.indexOf("英灵结晶") >= 0 || text.indexOf("芙芙") >= 0;
}

function starEnabled(opts: Opts, star: number): boolean {
  if (star < 1 || star > 5) return false;
  return opts.useStar[star];
}

function ascendCaps(rarity: number): number[] {
  switch (rarity) {
    case 5: return [50, 60, 70, 80, 90];
    case 4: return [40, 50, 60, 70, 80];
    case 3: return [30, 40, 50, 60, 70];
    case 2: return [25, 35, 45, 55, 65];
    case 1: return [20, 30, 40, 50, 60];
    default: return [60, 60, 60, 60, 60];
  }
}

function rarityCap(rarity: number): number {
  switch (rarity) {
    case 0: return 60;
    case 1: return 65;
    case 2: return 70;
    case 3:
    case 4: return 80;
    case 5: return 90;
    default: return 90;
  }
}

function resolveTargetLevel(opts: Opts, rarity: number | null): number {
  if (opts.targetLevel >= 1) return Math.min(120, opts.targetLevel);
  if (rarity !== null) return rarityCap(rarity);
  return 90;
}

/// 打开素材选择页并确认已进入（已选计数可读或清除按钮可见）。
function openMaterialScreen(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (hit(ctx, "enhance/slot_mark", TH.default, ROI.slot)) {
    tap(ctx, "enhance/slot_mark", TH.default, ROI.slot);
  } else {
    ctx.tapRoi(ROI.slot);
  }
  for (let attempt = 0; attempt < 7; attempt++) {
    ctx.sleep(800);
    if (!refreshOk(ctx)) return false;
    if (hit(ctx, "enhance/clear_all", TH.default, ROI.clearAll)) return true;
    if (selectedCount(ctx) !== null) return true;
  }
  return false;
}

/// 清空预选素材并确认槽位为空（对齐 MaaFgo：清不掉就停机让用户手动清）。
function clearPreselected(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  // enhance/slot_mark 匹配的是空槽位「+」：命中说明已为空，未命中说明有预选素材待清除。
  if (hit(ctx, "enhance/slot_mark", TH.default, ROI.slot)) return true;
  if (!openMaterialScreen(ctx)) {
    ctx.log("error", "未能进入素材选择页确认预选素材，停机；请在游戏中点「清除全部选择」后重试");
    return false;
  }
  ensureDenseList(ctx);
  if (tap(ctx, "enhance/clear_all", TH.default, ROI.clearAll)) {
    ctx.sleep(700);
    refreshOk(ctx);
    const n = selectedCount(ctx);
    if (n !== null && n !== 0) {
      ctx.log("error", "清除预选素材后仍有已选素材，停机；请在游戏中手动清除后重试");
      return false;
    }
  }
  if (!tap(ctx, "enhance/confirm_btn", TH.default, ROI.full)) {
    // 无预选时「决定」置灰不命中模板：点左上「关闭」退出素材页。
    tap(ctx, "enhance/close_btn", TH.default, ROI.closeBtnWide);
  }
  ctx.sleep(1000);
  if (!refreshOk(ctx)) return false;
  if (hit(ctx, "enhance/clear_all", TH.default, ROI.clearAll)) {
    ctx.log("error", "清除后仍停留在素材选择页，停机保留现场");
    return false;
  }
  // slot_mark 匹配的是空槽位「+」，回到强化页必然命中，不能用作已清空判据；以强化页标题命中为准。
  return hit(ctx, "enhance/page_title_servant", TH.pageTitleServant, ROI.full) !== null;
}

type FeedOutcome = "ok" | "empty" | "failed";

/// 手动筛选选材：密排网格逐格 OCR 名字，只点允许星级种火（芙芙需显式开启），点「决定」返回。
function selectMaterialsManual(ctx: FlowContext, opts: Opts): FeedOutcome {
  if (!openMaterialScreen(ctx)) {
    ctx.log("error", "手动选材未能进入素材选择页，停机");
    return "failed";
  }
  if (!ensureDenseList(ctx)) {
    ctx.log("error", "手动选材未能切到密排列表，停机");
    return "failed";
  }
  if (tap(ctx, "enhance/clear_all", TH.default, ROI.clearAll)) {
    ctx.sleep(700);
    refreshOk(ctx);
  }
  let selected = selectedCount(ctx) ?? 0;
  const initial = selectedCount(ctx);
  if (initial !== null) {
    if (initial !== 0) {
      ctx.log("error", "手动选材前未能清空预选素材，停机");
      return "failed";
    }
    selected = initial;
  }
  let swipes = 0;
  let emptyRounds = 0;
  while (selected < 20 && swipes <= 30 && !ctx.cancelled()) {
    let progressed = false;
    for (let row = 0; row < GRID_ROWS; row++) {
      if (selected >= 20) break;
      for (let col = 0; col < GRID_COLS; col++) {
        if (selected >= 20) break;
        const cx = GRID_COL0_X + col * GRID_COL_PITCH;
        const cy = GRID_ROW0_Y + row * GRID_ROW_PITCH;
        const nameRoi: Rect = { x: cx - 52, y: cy + 32, w: 104, h: 28 };
        const text = ocrSafe(ctx, nameRoi);
        const star = emberStarFromName(text);
        const fou = isFouName(text);
        const allowed = (star !== null && starEnabled(opts, star)) || (fou && opts.includeFou);
        if (!allowed) continue;
        ctx.tapRoi({ x: cx, y: cy, w: 1, h: 1 });
        ctx.sleep(350);
        if (!refreshOk(ctx)) return "failed";
        const nc = selectedCount(ctx);
        if (nc !== null) {
          if (nc > selected) {
            selected = nc;
            progressed = true;
          }
        } else {
          selected += 1;
          progressed = true;
        }
      }
    }
    if (selected >= 20) break;
    if (!progressed) {
      emptyRounds++;
      if (emptyRounds >= 3) break;
    } else {
      emptyRounds = 0;
    }
    const x = 600 / 1280;
    ctx.swipe(x, 560 / 720, x, 200 / 720, 800);
    ctx.sleep(500);
    if (!refreshOk(ctx)) return "failed";
    swipes++;
  }
  if (selected === 0) return "empty";
  ctx.log("info", "手动选材完成：已选 " + selected + " 张，点决定");
  if (!tap(ctx, "enhance/confirm_btn", TH.default, ROI.full)) {
    ctx.log("error", "手动选材后未找到决定按钮，停机保留现场");
    return "failed";
  }
  ctx.sleep(1000);
  refreshOk(ctx);
  return "ok";
}

function skipResult(ctx: FlowContext): void {
  // 结果动画期间先等回强化页（空槽 slot_mark 命中 = 已落回），期间见「请点击」就点掉（含溢出提示弹窗）。
  for (let i = 0; i < 90; i++) {
    if (ctx.cancelled()) return;
    ctx.sleep(500);
    if (ctx.cancelled()) return;
    if (!refreshOk(ctx)) return;
    if (hit(ctx, "enhance/overflow_close", TH.overflow, ROI.overflow) !== null) {
      tap(ctx, "enhance/overflow_close", TH.overflow, ROI.overflow);
      continue;
    }
    if (hit(ctx, "enhance/detail_close", TH.detail, ROI.detail) !== null) {
      tap(ctx, "enhance/detail_close", TH.detail, ROI.detail);
      continue;
    }
    if (
      i >= 8 &&
      hit(ctx, "enhance/slot_mark", TH.default, ROI.slot) !== null &&
      hit(ctx, "enhance/page_title_servant", TH.pageTitleServant, ROI.full) !== null &&
      !onTapHint(ctx)
    ) {
      return;
    }
    if (i >= 8 && onAscendPage(ctx)) return; // 再临结果页/再临页（下一步走「返回强化菜单」回顶层菜单）
    if (i >= 8 && isSkillPage(ctx) && !onTapHint(ctx)) return; // 已落回技能页
    // 结果动画/结果页无「请点击」文字时也每轮轻点结果区推进（动画可跳过、结果页点任意处继续）。
    ctx.tapRoi(ROI.resultTouch);
  }
}

type StopReason = "none" | "reached" | "material_short" | "level_full" | "all_done" | "no_dogfood" | "stopped" | "failed";

function materialStop(ctx: FlowContext): StopReason | null {
  // no_material = 置灰态「强化」按钮本身：限按钮区（2026-12-17 实测灰态 0.001、可用态 0.45）。
  if (hit(ctx, "enhance/no_material", TH.default, ROI.upgradeBtn)) return "material_short";
  if (hit(ctx, "enhance/item_short", TH.default, ROI.itemShort)) return "material_short";
  if (hit(ctx, "enhance/level_full", TH.default, ROI.full)) return "level_full";
  return null;
}

/// 一次「点升级按钮 → 二次确认 → 等结果」，返回停机原因。
function upgradeOnce(ctx: FlowContext): StopReason {
  if (!tap(ctx, "enhance/upgrade_btn", TH.default, ROI.upgradeBtn) && !tap(ctx, "enhance/upgrade_btn2", TH.default, ROI.upgradeBtn)) {
    // 「强化」置灰（no_material）：素材不足，属预期停点而非失败。
    if (hit(ctx, "enhance/no_material", TH.default, ROI.upgradeBtn)) return "material_short";
    return "failed";
  }
  ctx.sleep(1000);
  let confirmed = false;
  for (let t = 0; t < 6 && !confirmed; t++) {
    if (!refreshOk(ctx)) return "failed";
    confirmed = tap(ctx, "enhance/confirm_btn", TH.default, ROI.full);
    if (!confirmed) ctx.sleep(700);
  }
  if (!confirmed) {
    const wide = hit(ctx, "enhance/confirm_btn_wide", TH.confirmWide, ROI.full);
    if (wide) {
      ctx.tapHit(wide);
      confirmed = true;
    }
  }
  if (!confirmed) return "failed";
  ctx.sleep(1200);
  if (!refreshOk(ctx)) return "failed";
  // 限时从者等二次确认框：先刷新画面避免匹配旧帧。
  tap(ctx, "enhance/execute_btn", TH.default, ROI.full);
  skipResult(ctx);
  if (!refreshOk(ctx)) return "failed";
  if (hit(ctx, "enhance/all_done", TH.allDone, ROI.full)) return "all_done";
  if (hit(ctx, "enhance/complete_mark", TH.default, ROI.full) || hit(ctx, "enhance/breakthrough_done", TH.default, ROI.full)) return "reached";
  const why = materialStop(ctx);
  if (why) return why;
  if (isNetworkError(ctx, { template: "summon/network_error", threshold: TH.networkError, roi: FULL_SCREEN })) {
    ctx.log("warn", "疑似断网弹窗（严格阈值命中），停机保留现场");
    return "failed";
  }
  return "none";
}

export default {
  run(ctx: FlowContext): void {
    const opts = readOpts(ctx);
    ctx.log("info", "强化从者流程启动 stop_after=" + opts.stopAfter);

    const nav = navigateToSynth(ctx);
    if (nav === "synth") {
      const bar = ensureServantBar(ctx);
      ctx.log("info", "合成页「从者强化」条已就位 score=" + bar.score.toFixed(4));
      enterEnhancePage(ctx);
    } else {
      ctx.log("info", "已在从者强化页，跳过合成页入口");
    }
    if (opts.stopAfter === "enter") return;

    if (opts.servantId === "") {
      ctx.log("info", "未指定 servant_id，沿用当前已选从者");
    } else {
      selectServant(ctx, opts.servantId);
    }
    if (opts.stopAfter === "select") return;

    // ---- 阶段 3：强化循环 ----
    let rarity: number | null = null;
    if (opts.servantId !== "") {
      const si = callInfo(ctx, opts.servantId);
      rarity = si.rarity;
    }
    if (!clearPreselected(ctx)) ctx.fail("未能清理预选素材，停机保留现场");
    const target = resolveTargetLevel(opts, rarity);
    const cap = Math.max(1, opts.maxRounds);
    let actions = 0;
    let refillCycles = 0;
    let levelMisses = 0;
    ctx.log("info", "开始强化从者：目标 Lv." + target + "，最多 " + cap + " 次强化，素材模式=" + opts.materialMode);

    while (actions < cap) {
      check(ctx);
      if (!refreshOk(ctx)) ctx.fail("刷新画面失败，停机保留现场");
      // 注：不在循环开头查 materialStop——no_material 模板匹配的是未选素材时置灰的「强化」按钮本身，开头查必然误判；缺素材由升级后判定与狗粮耗尽流程处理。
      const levelOpt = ocrLevel(ctx, ROI.levelNumber) ?? ocrLevel(ctx, ROI.level);
      if (levelOpt === null) {
        levelMisses++;
        if (levelMisses >= 10) ctx.fail("等级 OCR 多次未能读出，停机保留现场");
        ctx.log("warn", "等级 OCR 未读出，等待画面稳定");
        ctx.sleep(600);
        continue;
      }
      levelMisses = 0;
      const level = levelOpt;
      if (level >= target) {
        ctx.log("info", "当前 Lv." + level + " 已达到目标 Lv." + target);
        break;
      }

      // 满级未达目标：走灵基再临（强化页「前往灵基再临」按钮仅在等级上限时出现）。
      const caps = rarity !== null ? ascendCaps(rarity) : null;
      const atCap = caps !== null && caps.indexOf(level) >= 0 && level < target;
      if (atCap && hit(ctx, "enhance/ascend_btn", TH.default, ROI.full)) {
        if (opts.stopAtCap) {
          ctx.log("info", "已达当前再临阶段上限，按设置停机（stop_at_cap）");
          break;
        }
        if (!tap(ctx, "enhance/ascend_btn", TH.default, ROI.full)) break;
        ctx.sleep(1500);
        if (!refreshOk(ctx)) ctx.fail("再临页刷新失败，停机保留现场");
        if (!tap(ctx, "enhance/upgrade_btn", TH.default, ROI.upgradeBtn) && !tap(ctx, "enhance/upgrade_btn2", TH.default, ROI.upgradeBtn)) {
          ctx.fail("再临页未找到「强化」按钮（素材不足？），停机保留现场");
        }
        ctx.sleep(1000);
        let ascConfirmed = false;
        for (let t = 0; t < 6 && !ascConfirmed; t++) {
          if (!refreshOk(ctx)) ctx.fail("再临确认刷新失败，停机保留现场");
          ascConfirmed = tap(ctx, "enhance/confirm_btn", TH.default, ROI.full);
          if (!ascConfirmed) ctx.sleep(700);
        }
        if (!ascConfirmed) {
          const wide = hit(ctx, "enhance/confirm_btn_wide", TH.confirmWide, ROI.full);
          if (wide) {
            ctx.tapHit(wide);
            ascConfirmed = true;
          }
        }
        if (!ascConfirmed) ctx.fail("再临确认未命中「决定」，停机保留现场");
        ctx.sleep(1500);
        skipResult(ctx);
        let directReturn = false;
        if (onAscendPage(ctx)) {
          if (tapAscendDirect(ctx)) {
            directReturn = true;
            if (opts.servantId !== "" && !callVerify(ctx, opts.servantId).ok) {
              ctx.log("warn", "前往强化从者返回后未能核验已选目标，回退重新选人");
              directReturn = false;
            }
          }
          if (!directReturn) {
            if (!tap(ctx, "enhance/back_menu_btn", TH.backMenu, ROI.backMenu)) {
              tap(ctx, "enhance/goto_enhance_text", TH.default, ROI.goto);
            }
            ctx.sleep(1500);
            if (!refreshOk(ctx)) ctx.fail("再临后刷新失败，停机保留现场");
            if (!navigateToEnhancePage(ctx)) ctx.fail("再临后未能回到从者强化页，停机保留现场");
          }
        }
        // 直接入口会保留已选从者；回退路径（或入口失败）需重新选目标并清理预选。
        if (!directReturn && opts.servantId !== "") {
          selectServant(ctx, opts.servantId);
          if (!clearPreselected(ctx)) ctx.fail("再临后重新选人时未能清理预选素材，停机保留现场");
        }
        continue;
      }

      let dogfoodEmpty = false;
      if (opts.materialMode === "manual") {
        const r = selectMaterialsManual(ctx, opts);
        if (r === "empty") dogfoodEmpty = true;
        else if (r === "failed") ctx.fail("手动选材失败，停机保留现场");
      } else {
        // 自动填充：空槽（slot_mark「+」）时走「推荐选择」：
        // 自动配置ON 启用态用自采字芯模板 recommend_btn_on（thr 0.08）；
        // 自动配置OFF 态用 recommend_btn（可能弹推荐选择对话框：关→开→执行）。
        if (hit(ctx, "enhance/slot_mark", TH.default, ROI.slot)) {
          const rec = hit(ctx, "enhance/recommend_btn_on", 0.08, ROI.recommend) || hit(ctx, "enhance/recommend_btn", TH.default, ROI.recommend);
          if (rec) {
            ctx.tapHit(rec);
            ctx.sleep(1200);
            if (!refreshOk(ctx)) ctx.fail("推荐选择刷新失败，停机保留现场");
            const toggle = hit(ctx, "enhance/auto_toggle_off", TH.default, ROI.toggle);
            if (toggle) {
              ctx.tapHit(toggle);
              ctx.sleep(700);
              if (!refreshOk(ctx)) ctx.fail("自动配置刷新失败，停机保留现场");
            }
            const exec = hit(ctx, "enhance/recommend_execute", TH.default, ROI.full);
            if (exec) {
              ctx.tapHit(exec);
              ctx.sleep(1200);
              if (!refreshOk(ctx)) ctx.fail("推荐填充刷新失败，停机保留现场");
            }
          }
        }
        if (!refreshOk(ctx)) ctx.fail("素材刷新失败，停机保留现场");
        // 推荐选择无可用狗粮时会弹出「未发现符合条件的从者（经验值）」提示，先关闭再判耗尽。
        if (hit(ctx, "enhance/overflow_close", TH.overflow, ROI.overflow) !== null) {
          tap(ctx, "enhance/overflow_close", TH.overflow, ROI.overflow);
          ctx.sleep(700);
          if (!refreshOk(ctx)) ctx.fail("关闭狗粮不足提示后刷新失败，停机保留现场");
        }
        // 关闭提示后推荐选择对话框仍在底层，需再点其「关闭」回到强化页。
        if (hit(ctx, "enhance/recommend_close", TH.recommendClose, ROI.recommendClose) !== null) {
          tap(ctx, "enhance/recommend_close", TH.recommendClose, ROI.recommendClose);
          ctx.sleep(800);
          if (!refreshOk(ctx)) ctx.fail("关闭推荐选择对话框后刷新失败，停机保留现场");
        }
        if (hit(ctx, "enhance/slot_mark", TH.default, ROI.slot)) dogfoodEmpty = true;
      }

      if (dogfoodEmpty) {
        if (opts.tidyGiftbox && refillCycles < 10) {
          refillCycles++;
          ctx.log("info", "狗粮已用完，去礼物盒补领（第 " + refillCycles + " 轮）");
          const gr = runGiftbox(ctx, {
            mode: opts.mailMode,
            maxStack: opts.mailMaxStack,
            maxSelect: opts.mailMaxSelect,
            star3: opts.mailStar3,
            star4: opts.mailStar4,
            star5: opts.mailStar5,
            scrollsPerBatch: opts.mailScrollsPerBatch,
            maxBatches: opts.mailMaxBatches,
            label: "强化补领",
          });
          if (!gr.ok) {
            ctx.log("warn", "礼物盒补领未成功，强化停止");
            break;
          }
          if (!refreshOk(ctx)) ctx.fail("补领后刷新失败，停机保留现场");
          if (!isEnhancePage(ctx) && !navigateToEnhancePage(ctx)) {
            ctx.log("error", "礼物盒补领后未能返回从者强化页，停机");
            break;
          }
          if (opts.servantId !== "") selectServant(ctx, opts.servantId);
          if (!clearPreselected(ctx)) ctx.fail("补领后未能清理预选素材，停机保留现场");
          continue;
        }
        ctx.log("info", "狗粮/素材已耗尽，强化停止");
        break;
      }

      if (opts.stopAfter === "prep") {
        ctx.log("info", "素材已就绪，按 stop_after=prep 在点强化前停止");
        break;
      }

      actions++;
      ctx.log("info", "强化从者中：第 " + actions + " 次");
      const outcome = upgradeOnce(ctx);
      if (outcome === "none") continue;
      if (outcome === "reached") {
        // 突破完成不代表达标：继续喂下一阶段（除非用户开了满级停机）。
        if (opts.stopAtCap) {
          ctx.log("info", "已达当前再临阶段上限，按设置停机（stop_at_cap）");
          break;
        }
        continue;
      }
      if (outcome === "failed") ctx.fail("强化步骤未得到预期证据，停机保留现场");
      ctx.log("info", "强化停点：" + outcome);
      break;
    }
    ctx.log("info", "强化从者结束（强化 " + actions + " 次）");
  },
};
