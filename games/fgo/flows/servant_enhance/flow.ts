import type { FlowContext, Hit, NativeHit, Rect } from "../../types/fgo";
import { asBool, asInt, asNonEmptyStr } from "../_shared/opts";
import { swipeRect } from "../_shared/list_nav";
import { isNetworkError } from "../_shared/screen";
import { isScrollbarAtBottom, isScrollbarAtTop, scrollToTop } from "../_shared/scrollbar";
import { ensureDenseList, ensureFinestList } from "../_shared/list_scale";
import { runGiftbox } from "../_shared/giftbox";
import { runArchiveEmbers } from "../_shared/archive_embers";
import { estimateEmberNeed, parseFirstIntLoose } from "../_shared/ember_plan";
import { parseEmberFarmOptions, runEmberFarm, runFpSummonRefill } from "../_shared/ember_farm";

// 强化从者（TS 编排）。Zig 只保留只读识别查询：
//   fgo.servant-locate / fgo.servant-verify / fgo.servant-info
// 其余（导航、列表缩放、选人编排/黑名单/翻页、素材选择、再临、强化循环、礼物盒补领）全在 TS。
// 识别原则：静态 UI 用既有 enhance/ 自采模板；动态文本才用 OCR；不写死点击坐标（tapHit 识别命中 / tapRoi 识别派生 ROI）。

const ROI = {
  synthTitle: { x: 1100, y: 0, w: 180, h: 110 },
  skillTitle: { x: 900, y: 0, w: 380, h: 120 },
  enhanceMark: { x: 77, y: 293, w: 240, h: 216 },
  enhanceJudge: { x: 40, y: 85, w: 170, h: 90 },
  bars: { x: 620, y: 80, w: 620, h: 620 },
  filterPanel: { x: 150, y: 130, w: 980, h: 480 },
  menuIcon: { x: 300, y: 500, w: 400, h: 220 },
  noticeClose: { x: 1180, y: 0, w: 100, h: 110 },
  closeBtn: { x: 0, y: 0, w: 260, h: 110 },
  closeBtnWide: { x: 0, y: 0, w: 220, h: 110 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  invMenu: { x: 1089, y: 599, w: 191, h: 86 },
  // 合成页（短列表，仅约 85px 滚动量）滑块上沿实测 tl.y=100（强化任务列表为 94），
  // 默认 topTip 装不下，放宽到 tl.y<=108；顶部/底部滑块相距 85px，不会和滚动态混淆。
  synthTopTip: { x: 1230, y: 84, w: 50, h: 44 },
  confirmAction: { x: 650, y: 520, w: 500, h: 170 },
  centerMessage: { x: 240, y: 160, w: 800, h: 520 },
  ascendBtn: { x: 880, y: 500, w: 320, h: 130 },
  completeMark: { x: 0, y: 480, w: 560, h: 240 },
  allDoneSlot: { x: 40, y: 250, w: 340, h: 320 },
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
  // 素材选择页右侧强化结果预测：等级数字（动态 OCR）
  predictedLevel: { x: 1150, y: 538, w: 120, h: 40 },
  qpCost: { x: 1130, y: 325, w: 140, h: 45 },
  // 强化页 HP/ATK 芙芙强化进度（动态 OCR，留足宽度避免 1,000/2,000 末尾裁字）
  fouHp: { x: 425, y: 550, w: 170, h: 45 },
  fouAtk: { x: 615, y: 550, w: 170, h: 45 },
  // 素材选择页左上角首格卡片区（用于检测「已达上限/不可选对象」或「非选择对象」）
  firstCard: { x: 70, y: 185, w: 130, h: 140 },
  // 素材选择页「强化结果预测」右列：生命值/攻击力强化增量（动态 OCR，数字供 parseDeltaInt 解析）
  previewHp: { x: 1165, y: 574, w: 115, h: 22 },
  previewAtk: { x: 1165, y: 590, w: 115, h: 24 },
  previewHpLeft: { x: 1050, y: 582, w: 110, h: 22 },
  previewAtkLeft: { x: 1050, y: 598, w: 110, h: 24 },
  filterDecide: { x: 900, y: 580, w: 350, h: 120 },
  mainDecide: { x: 1010, y: 615, w: 250, h: 95 },
  starRow: { x: 180, y: 130, w: 940, h: 200 },
  filterCancel: { x: 650, y: 580, w: 600, h: 130 },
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
  itemShort: 0.14,
  recommendClose: 0.04,
  networkError: 0.03,
  confirmWide: 0.08,
  cardUnselectable: 0.03,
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
  materialMode: "auto" | "manual" | "plan";
  targetLevel: number;
  maxRounds: number;
  stopAtCap: boolean;
  useStar: boolean[]; // 下标 1..5
  includeFou: boolean; // 已禁用：4/5★芙芙禁止自动化选用
  useFou3: boolean;
  refillGiftbox: boolean;
  refillArchive: boolean;
  refillFpSummon: boolean;
  refillFarm: boolean;
  refillOrder: string[];
  refillMaxRounds: number;
  mailMode: "stack" | "all";
  mailMaxStack: number;
  mailMaxSelect: number;
  mailStar3: boolean;
  mailStar4: boolean;
  mailStar5: boolean;
  mailScrollsPerBatch: number;
  mailMaxBatches: number;
  archiveStar3: boolean;
  archiveStar4: boolean;
  archiveStar5: boolean;
  archiveMaxSelect: number;
  budgetMaxCards: number;
  budgetMaxQp: number;
}

function readOpts(ctx: FlowContext): Opts {
  const o = ctx.options || {};
  const star = (k: string, def: boolean): boolean => asBool(o[k], def);
  return {
    stopAfter: asNonEmptyStr(o.stop_after, "all"),
    servantId: asNonEmptyStr(o.servant_id, ""),
    materialMode: (() => {
      const mm = asNonEmptyStr(o.material_mode, "auto");
      return mm === "manual" || mm === "plan" ? mm : "auto";
    })(),
    targetLevel: Math.max(0, asInt(o.target_level, 0)),
    maxRounds: Math.max(1, asInt(o.max_rounds, 120)),
    stopAtCap: asBool(o.stop_at_cap, false),
    useStar: [false, star("use_star1", false), star("use_star2", false), star("use_star3", true), star("use_star4", true), star("use_star5", true)],
    includeFou: false,
    useFou3: asBool(o.use_fou3, false),
    refillGiftbox: asBool(o.refill_giftbox, true),
    refillArchive: asBool(o.refill_archive, true),
    refillFpSummon: asBool(o.refill_fp_summon, false),
    refillFarm: asBool(o.refill_farm, false),
    refillOrder: asNonEmptyStr(o.refill_order, "giftbox,archive,fp,farm")
      .split(",")
      .map((s) => s.trim().toLowerCase())
      .filter((s) => s !== ""),
    refillMaxRounds: Math.max(0, asInt(o.refill_max_rounds, 20)),
    mailMode: asNonEmptyStr(o.mail_mode, "all") === "stack" ? "stack" : "all",
    mailMaxStack: asInt(o.mail_max_stack, 99),
    mailMaxSelect: asInt(o.mail_max_select, 99),
    mailStar3: asBool(o.mail_star3, true),
    mailStar4: asBool(o.mail_star4, true),
    mailStar5: asBool(o.mail_star5, true),
    mailScrollsPerBatch: asInt(o.mail_scrolls_per_batch, 10),
    mailMaxBatches: asInt(o.mail_max_batches, 20),
    archiveStar3: asBool(o.archive_star3, true),
    archiveStar4: asBool(o.archive_star4, true),
    archiveStar5: asBool(o.archive_star5, true),
    archiveMaxSelect: Math.max(1, asInt(o.archive_max_select, 15)),
    budgetMaxCards: Math.max(0, asInt(o.budget_max_cards, 0)),
    budgetMaxQp: Math.max(0, asInt(o.budget_max_qp, 0)),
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
function isMaterialScreen(ctx: FlowContext): boolean {
  return hit(ctx, "enhance/clear_all", TH.default, ROI.clearAll) !== null;
}

function isEnhancePage(ctx: FlowContext): boolean {
  return (
    hit(ctx, "enhance/interface_mark", TH.enhanceMark, ROI.enhanceMark) !== null ||
    hit(ctx, "enhance/interface_judge", TH.enhanceJudge, ROI.enhanceJudge) !== null ||
    hit(ctx, "enhance/page_title_servant", TH.pageTitleServant, ROI.skillTitle) !== null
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
    // 礼物盒页底层透明文字会误命中 tap_hint：须在 onTapHint 前优先识别并点左上「关闭」。
    if (hit(ctx, "giftbox/礼物盒界面标志", 0.12, { x: 189, y: 5, w: 328, h: 145 }) !== null) {
      tap(ctx, "后退按钮", 0.03, ROI.backBtn);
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
    // 礼物盒页底层透明文字会误命中 tap_hint：须在 onTapHint 前优先识别并点左上「关闭」。
    if (hit(ctx, "giftbox/礼物盒界面标志", 0.12, { x: 189, y: 5, w: 328, h: 145 }) !== null) {
      tap(ctx, "后退按钮", 0.03, ROI.backBtn);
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
      const bar = hit(ctx, "enhance/servant_up_bar", TH.bar, ROI.bars);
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

// 从者选择列表右侧滚动条与素材列表同位置（x≈1000），复用同一组回顶/到底判定参数。
const SELECT_SCROLL_OPTS = {
  trackRoi: { x: 985, y: 145, w: 55, h: 530 } as Rect,
  topTipRoi: { x: 985, y: 185, w: 55, h: 75 } as Rect,
  bottomTipRoi: { x: 985, y: 555, w: 55, h: 95 } as Rect,
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 450,
  settleMs: 500,
};

const SERVANT_CLASS_TPL: { [k: string]: string } = {
  saber: "archive/class_saber",
  archer: "archive/class_archer",
  lancer: "archive/class_lancer",
  rider: "archive/class_rider",
  caster: "archive/class_caster",
  assassin: "archive/class_assassin",
  berserker: "archive/class_berserker",
  shielder: "archive/class_shielder",
  ruler: "archive/class_ruler",
  avenger: "archive/class_avenger",
  mooncancer: "archive/class_mooncancer",
  alterego: "archive/class_alterego",
  foreigner: "archive/class_foreigner",
  pretender: "archive/class_pretender",
  beast: "archive/class_beast",
};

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

/// 按目标从者的星级 + 职阶应用选人筛选：先回到初始设定，再只选目标星级/职阶，最后决定。
/// 任何一步识别/状态校验失败都 fail-closed，不在未筛选列表上盲找。
function applyServantSelectFilter(ctx: FlowContext, info: ServantInfo): void {
  const rarity = info.rarity;
  if (rarity < 1 || rarity > 5) ctx.fail("目标从者稀有度异常（" + rarity + "），无法应用选人筛选");
  const cls = (info.class || "").toLowerCase();
  const classTpl = SERVANT_CLASS_TPL[cls];
  if (!classTpl) ctx.fail("目标从者职阶未识别（" + info.class + "），无法应用选人筛选");
  const starTpl = "archive/star" + rarity;

  ctx.refresh();
  if (!openFilterPanelFast(ctx, SEL.filterBtn)) ctx.fail("未能打开选人筛选面板，停机保留现场");
  if (!resetFilterPanelFast(ctx)) ctx.fail("选人筛选面板未找到「回到初始设定」按钮，拒绝在旧筛选上选人");
  if (!scrollFilterPanelTop(ctx)) ctx.fail("选人筛选面板滚动条回顶失败，停机保留现场");

  // 选目标星级（未选中蓝底紧裁模板 → 点击 → 蓝底模板消失且按钮变亮）；
  // 弹窗刚入场时重置点击偶发被动画吞掉，未命中蓝底模板时重试一次重置。
  let starHit: Hit | null = null;
  for (let pass = 0; pass < 2; pass++) {
    starHit = hit(ctx, starTpl, 0.02, ROI.starRow);
    if (starHit && !hitIsLight(ctx, starHit)) break;
    if (pass === 0) {
      ctx.log("warn", "选人筛选重置后 " + starTpl + " 仍为选中/不可见态，重试一次重置");
      if (!resetFilterPanelFast(ctx)) ctx.fail("选人筛选面板重试重置失败，停机保留现场");
      if (!scrollFilterPanelTop(ctx)) ctx.fail("选人筛选面板滚动条回顶失败，停机保留现场");
    } else {
      starHit = null;
    }
  }
  if (!starHit) ctx.fail("选人筛选面板未找到星级按钮 " + starTpl + "（重试重置后仍未复位），停机保留现场");
  if (hitIsLight(ctx, starHit)) ctx.fail("选人筛选重置后星级按钮仍为选中态 " + starTpl + "，停机保留现场");
  ctx.tapHit(starHit);
  if (!waitUntil(ctx, () => hit(ctx, starTpl, 0.02, ROI.starRow) === null, 900, 70)) {
    ctx.fail("选人筛选星级按钮未确认切换为选中态 " + starTpl + "，停机保留现场");
  }
  if (!waitUntil(ctx, () => hitIsLight(ctx, starHit), 600, 70)) {
    ctx.fail("选人筛选星级按钮颜色未变亮 " + starTpl + "，停机保留现场");
  }

  // 选目标职阶（当前视图内全部职阶按钮可见；仍直接状态校验）
  const clsHit = hit(ctx, classTpl, 0.015, ROI.filterPanel);
  if (!clsHit) ctx.fail("选人筛选面板未找到职阶按钮 " + classTpl + "，停机保留现场");
  if (hitIsLight(ctx, clsHit)) ctx.fail("选人筛选重置后职阶按钮仍为选中态 " + classTpl + "，停机保留现场");
  ctx.tapHit(clsHit);
  if (!waitUntil(ctx, () => hit(ctx, classTpl, 0.015, ROI.filterPanel) === null, 900, 70)) {
    ctx.fail("选人筛选职阶按钮未确认切换为选中态 " + classTpl + "，停机保留现场");
  }
  if (!waitUntil(ctx, () => hitIsLight(ctx, clsHit), 600, 70)) {
    ctx.fail("选人筛选职阶按钮颜色未变亮 " + classTpl + "，停机保留现场");
  }

  if (!decideFilterPanelFast(ctx)) ctx.fail("选人筛选面板决定失败/未关闭，停机保留现场");
  ctx.log("info", "选人筛选已应用：★" + rarity + " + " + cls);
}

/// 使用右侧滚动条将选人列表拖回顶部；失败则回退短距离内容下滑并复核。
function scrollSelectListTop(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  // 筛选后条目极少（如仅 1 名从者）时无滚动条，天然在顶部，直接返回。
  if (
    !isScrollbarAtTop(ctx, SELECT_SCROLL_OPTS) &&
    hit(ctx, "scrollbar/thumb_top", 0.02, SELECT_SCROLL_OPTS.trackRoi) === null &&
    hit(ctx, "scrollbar/thumb_bottom", 0.02, SELECT_SCROLL_OPTS.trackRoi) === null
  ) {
    return true;
  }
  // 列表刷新/缩放动画期间滚动条可能短暂未渲染：稍等再识别，最多重试 3 次。
  for (let t = 0; t < 3; t++) {
    if (isScrollbarAtTop(ctx, SELECT_SCROLL_OPTS)) return true;
    const r = scrollToTop(ctx, SELECT_SCROLL_OPTS);
    if (r === "reached") return true;
    if (r === "left_page") return false;
    ctx.sleep(450);
    if (!refreshOk(ctx)) return false;
  }
  ctx.log("warn", "选人列表滚动条回顶未能确认，回退内容滑动回顶");
  let prev = ctx.snapshot(SEL.list);
  for (let i = 0; i < 6; i++) {
    if (isScrollbarAtTop(ctx, SELECT_SCROLL_OPTS)) return true;
    swipeList(ctx, 0.12, 0.78, 600);
    ctx.sleep(450);
    if (!refreshOk(ctx)) return false;
    const now = ctx.snapshot(SEL.list);
    if (ctx.diffRatio(prev, SEL.list) < 0.01) break;
    prev = now;
  }
  isScrollbarAtTop(ctx, SELECT_SCROLL_OPTS);
  return true;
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

function normalizeOcrText(t: string): string {
  return t.replace(/[\s:：·.,，。()（）]/g, "");
}

/// 强化页左侧从者名（动态文本，OCR）；用于数值核验因芙芙加成/OCR 抖动失败时确认身份。
function enhanceServantName(ctx: FlowContext): string {
  const rois: Rect[] = [
    { x: 150, y: 625, w: 110, h: 20 },
    { x: 135, y: 623, w: 140, h: 24 },
    { x: 115, y: 623, w: 180, h: 24 },
  ];
  for (const roi of rois) {
    const t = normalizeOcrText(ocrSafe(ctx, roi));
    if (t.length >= 2) return t;
  }
  return "";
}

/// 目标从者核验：优先原生数值核验；若强化页已选人且等级通过但数值因芙芙加成不匹配，用左下列表名复核身份。
function verifySelectedTarget(ctx: FlowContext, servantId: string): boolean {
  const v = callVerify(ctx, servantId);
  if (v.ok) return true;
  if (!v.level_ok || v.plus_present) return false;
  const info = callInfo(ctx, servantId);
  const want = normalizeOcrText(info.name || "");
  if (!want) return false;
  const got = enhanceServantName(ctx);
  if (!got) return false;
  if (got === want) return true;
  // OCR 可能漏字/错一字：仅在长度接近（差值 ≤1）时允许包含匹配，避免把「原版〔Alter〕」误当「原版」。
  if (Math.abs(got.length - want.length) <= 1 && got.length >= Math.max(3, want.length - 1) && (want.indexOf(got) >= 0 || got.indexOf(want) >= 0)) return true;
  return false;
}

/// 在从者强化页选中目标从者：头像定位/身份核验在 Zig 只读查询，翻页/黑名单/多帧采样/点击在 TS。
function selectServant(ctx: FlowContext, servantId: string): void {
  ctx.refresh();
  const onEnhance = isEnhancePage(ctx) && !isListOpen(ctx) && !isMaterialScreen(ctx);
  if (onEnhance) {
    // 空槽（有「+」）说明尚未选人，直接打开列表，避免白跑 3 次核验。
    const noServant = hit(ctx, "enhance/servant_select_plus", TH.default, SEL.panel) !== null;
    if (!noServant) {
      // 已在强化页且已选从者：先复用当前选择，不轻易点「重新选择从者」清空已选目标。
      let ok = false;
      for (let tryN = 0; tryN < 3 && !ok; tryN++) {
        if (tryN > 0) {
          ctx.sleep(450);
          if (!refreshOk(ctx)) break;
        }
        ok = verifySelectedTarget(ctx, servantId);
      }
      if (ok) {
        ctx.log("info", "当前已选中目标从者，跳过选人");
        return;
      }
      ctx.fail("强化页已选从者但身份/数值核验重试 3 次仍失败，为避免误清空已选从者停机保留现场");
    }
  }
  if (!openSelectList(ctx)) ctx.fail("未能打开从者选择列表（「+」/重新选择均未命中），停机保留现场");
  const info = callInfo(ctx, servantId);
  applyServantSelectFilter(ctx, info);
  if (!ensureFinestList(ctx)) ctx.fail("从者选择列表未能切到最密档（4x4），停机保留现场");
  // 用右侧滚动条拖回顶部，不再盲滑。
  if (!scrollSelectListTop(ctx)) ctx.log("warn", "选人列表回顶未确认，从当前可见页开始查找");
  const banned: { x: number; y: number }[] = [];
  let lastClick: { x: number; y: number } | null = null;
  for (let page = 0; page < 40; page++) {
    check(ctx);
    if (!refreshOk(ctx)) ctx.fail("选人列表刷新失败，停机保留现场");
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
      // 点击后等待转场到强化页并核验目标（OCR 偶发失败时多试几次，避免把成功点击误判为选错）。
      let verified = false;
      let leftList = false;
      for (let t = 0; t < 8 && !verified; t++) {
        ctx.sleep(450);
        if (!refreshOk(ctx)) ctx.fail("核验刷新画面失败，停机保留现场");
        if (isListOpen(ctx)) continue;
        leftList = true;
        if (!isMaterialScreen(ctx) && verifySelectedTarget(ctx, servantId)) {
          verified = true;
          break;
        }
      }
      if (verified) return;
      if (leftList) {
        ctx.fail("点击从者后已离开列表但目标从者核验失败，停机保留现场");
      }
      // 仍在列表页：把最近一次点击位置加入黑名单，在同一页继续（不翻页）。
      if (lastClick) banned.push({ x: lastClick.x, y: lastClick.y });
      if (!openSelectList(ctx)) ctx.fail("选错从者后无法重新打开列表，停机保留现场");
      if (!ensureFinestList(ctx)) ctx.fail("重新打开列表后未能切到最密档（4x4），停机保留现场");
      continue;
    }
    // 未找到：先判断是否已经到底；到底后不再重复空滑。
    if (isScrollbarAtBottom(ctx, SELECT_SCROLL_OPTS)) {
      ctx.fail("选人列表已滚动到底部仍未定位到目标从者（筛选 " + info.rarity + "★/" + info.class + "），停机保留现场");
    }
    const before = ctx.snapshot(SEL.list);
    swipeList(ctx, 0.75, 0.07, 800);
    ctx.sleep(500);
    if (!refreshOk(ctx)) ctx.fail("选人列表翻页刷新失败，停机保留现场");
    if (ctx.diffRatio(before, SEL.list) < 0.01) {
      ctx.fail("选人列表翻页后画面无变化（已到底），仍未定位到目标从者，停机保留现场");
    }
  }
  ctx.fail("选人列表翻页 40 轮仍未定位到目标从者，停机保留现场");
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
    case 0: return [25, 35, 45, 55, 65];
    default: return [60, 60, 60, 60, 60];
  }
}

function rarityCap(rarity: number): number {
  switch (rarity) {
    case 0: return 65;
    case 1: return 60;
    case 2: return 65;
    case 3: return 70;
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
  const slotHit = hit(ctx, "enhance/slot_mark", TH.default, ROI.slot);
  if (slotHit) {
    ctx.tapHit(slotHit);
  } else {
    ctx.tapRoi(ROI.slot);
  }
  return waitUntil(
    ctx,
    () => hit(ctx, "enhance/clear_all", TH.default, ROI.clearAll) !== null || selectedCount(ctx) !== null,
    3200,
    100,
  );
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
  if (!tap(ctx, "enhance/clear_all", TH.default, ROI.clearAll)) {
    ctx.log("error", "素材选择页未命中「清除全部选择」按钮，无法确认已清空预选素材，停机");
    return false;
  }
  ctx.sleep(700);
  if (!refreshOk(ctx)) return false;
  const n = selectedCount(ctx);
  if (n !== 0) {
    ctx.log("error", "清除预选素材后未能确认计数为 0（OCR=" + n + "），停机；请在游戏中手动清除后重试");
    return false;
  }
  if (!tap(ctx, "enhance/confirm_btn", TH.default, ROI.confirmAction)) {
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
  return hit(ctx, "enhance/page_title_servant", TH.pageTitleServant, ROI.skillTitle) !== null;
}

// (selectMaterialsManual uses FeedOutcome; plan/budget helpers appended below)

function isFirstCardUnselectable(ctx: FlowContext): string | null {
  if (hit(ctx, "enhance/card_cap_unselectable", TH.cardUnselectable, ROI.firstCard) !== null) return "已达上限/不可选对象";
  if (hit(ctx, "enhance/card_unselectable", TH.cardUnselectable, ROI.firstCard) !== null) return "非选择对象";
  return null;
}

/// 手动筛选选材：最密 4×4（7 列）网格逐格 OCR 名字，只点允许星级种火，点「决定」返回。
function selectMaterialsManual(ctx: FlowContext, opts: Opts): FeedOutcome {
  if (!openMaterialScreen(ctx)) {
    ctx.log("error", "手动选材未能进入素材选择页，停机");
    return "failed";
  }
  if (!ensureFinestList(ctx)) {
    ctx.log("error", "手动选材未能切到最密档（4x4 / 7 列），停机");
    return "failed";
  }
  if (!scrollMaterialListTop(ctx)) {
    ctx.log("warn", "手动选材：素材列表回顶未确认，继续按当前显示扫描");
  }
  const unsel = isFirstCardUnselectable(ctx);
  if (unsel) {
    ctx.log("info", "手动选材：左上角首格显示「" + unsel + "」，已无合适素材，返回补给");
    if (!closeMaterialScreen(ctx)) return "failed";
    return "empty";
  }
  if (tap(ctx, "enhance/clear_all", TH.default, ROI.clearAll)) {
    ctx.sleep(700);
    if (!refreshOk(ctx)) return "failed";
  }
  const initial = selectedCount(ctx);
  if (initial !== 0) {
    ctx.log("error", "手动选材前未能确认预选素材已清空（OCR=" + initial + "），停机");
    return "failed";
  }
  let selected = 0;
  let swipes = 0;
  let emptyRounds = 0;
  const listRoi: Rect = { x: 80, y: 170, w: 920, h: 520 };
  while (selected < 20 && swipes <= 30 && !ctx.cancelled()) {
    let progressed = false;
    for (let row = 0; row < GRID_ROWS; row++) {
      if (selected >= 20 || ctx.cancelled()) break;
      for (let col = 0; col < GRID_COLS; col++) {
        if (selected >= 20 || ctx.cancelled()) break;
        const cx = GRID_COL0_X + col * GRID_COL_PITCH;
        const cy = GRID_ROW0_Y + row * GRID_ROW_PITCH;
        const nameRoi: Rect = { x: cx - 52, y: cy + 32, w: 104, h: 28 };
        const text = ocrSafe(ctx, nameRoi);
        const star = emberStarFromName(text);
        // 手动/自动种火选材均禁止选芙芙（4/5★芙芙绝不可自动化；3★芙芙走 use_fou3 独立阶段）
        const allowed = star !== null && starEnabled(opts, star);
        if (!allowed) continue;
        ctx.tapRoi({ x: cx, y: cy, w: 1, h: 1 });
        ctx.sleep(350);
        if (!refreshOk(ctx)) return "failed";
        const nc = selectedCount(ctx);
        if (nc !== null) {
          if (nc > selected) progressed = true;
          selected = nc;
        } else {
          selected += 1;
          progressed = true;
        }
      }
    }
    if (ctx.cancelled()) return "failed";
    if (selected >= 20) break;
    if (!progressed) {
      emptyRounds++;
      if (emptyRounds >= 3) break;
    } else {
      emptyRounds = 0;
    }
    const before = ctx.snapshot(listRoi);
    const x = 600 / 1280;
    ctx.swipe(x, 560 / 720, x, 200 / 720, 800);
    ctx.sleep(500);
    if (!refreshOk(ctx)) return "failed";
    if (ctx.diffRatio(before, listRoi) < 0.01) break;
    swipes++;
  }
  if (ctx.cancelled()) return "failed";
  if (selected === 0) return "empty";
  ctx.log("info", "手动选材完成：已选 " + selected + " 张，点决定");
  if (!tap(ctx, "enhance/confirm_btn", TH.default, ROI.confirmAction)) {
    ctx.log("error", "手动选材后未找到决定按钮，停机保留现场");
    return "failed";
  }
  ctx.sleep(1000);
  refreshOk(ctx);
  return "ok";
}

type FeedOutcome = "ok" | "empty" | "reached" | "failed" | "budget";

function predictedLevel(ctx: FlowContext): number | null {
  const texts = [
    ocrSafe(ctx, ROI.predictedLevel),
    ocrSafe(ctx, { x: 1100, y: 530, w: 170, h: 50 }),
    ocrSafe(ctx, { x: 1050, y: 520, w: 230, h: 70 }),
  ];
  for (const t of texts) {
    const runs = t.replace(/,/g, "").match(/[0-9]+/g);
    if (!runs) continue;
    const v = parseInt(runs[runs.length - 1], 10);
    if (v >= 1 && v <= 120) return v;
  }
  return null;
}

function qpCostPreview(ctx: FlowContext): number | null {
  const text = ocrSafe(ctx, ROI.qpCost);
  return parseFirstIntLoose(text);
}

/// plan 模式：逐张选星数最高的可用种火，读游戏「强化结果预测」等级，达到目标即停。
function selectMaterialsPlan(
  ctx: FlowContext,
  opts: Opts,
  target: number,
  maxCardsAllowed: number,
  qpSpent: number,
): { outcome: FeedOutcome; cards: number; qp: number } {
  if (!openMaterialScreen(ctx)) {
    ctx.log("error", "plan 选材未能进入素材选择页，停机");
    return { outcome: "failed", cards: 0, qp: 0 };
  }
  if (!ensureFinestList(ctx)) {
    ctx.log("error", "plan 选材未能切到最密档（4x4 / 7 列），停机");
    return { outcome: "failed", cards: 0, qp: 0 };
  }
  if (!scrollMaterialListTop(ctx)) {
    ctx.log("warn", "plan 选材：素材列表回顶未确认，继续按当前显示扫描");
  }
  const unsel = isFirstCardUnselectable(ctx);
  if (unsel) {
    ctx.log("info", "plan 选材：左上角首格显示「" + unsel + "」，已无合适素材，返回补给");
    if (!closeMaterialScreen(ctx)) return { outcome: "failed", cards: 0, qp: 0 };
    return { outcome: "empty", cards: 0, qp: 0 };
  }
  if (tap(ctx, "enhance/clear_all", TH.default, ROI.clearAll)) {
    ctx.sleep(700);
    if (!refreshOk(ctx)) return { outcome: "failed", cards: 0, qp: 0 };
  }
  const initial = selectedCount(ctx);
  if (initial !== 0) {
    ctx.log("error", "plan 选材前未能确认预选素材已清空（OCR=" + initial + "），停机");
    return { outcome: "failed", cards: 0, qp: 0 };
  }
  const cap = Math.max(1, Math.min(20, maxCardsAllowed));
  let selected = 0;
  let swipes = 0;
  let emptyRounds = 0;
  let targetReached = false;
  const listRoi: Rect = { x: 80, y: 170, w: 920, h: 520 };
  const beforePred = predictedLevel(ctx);
  ctx.log("info", "plan 选材：目标 Lv." + target + "，预测等级=" + (beforePred === null ? "未知" : "Lv." + beforePred) + "，本批上限=" + cap + " 张");
  while (selected < cap && swipes <= 30 && !ctx.cancelled()) {
    const pred = predictedLevel(ctx);
    if (pred !== null && pred >= target) {
      targetReached = true;
      break;
    }
    type Cand = { cx: number; cy: number; star: number };
    const cands: Cand[] = [];
    for (let row = 0; row < GRID_ROWS; row++) {
      for (let col = 0; col < GRID_COLS; col++) {
        const cx = GRID_COL0_X + col * GRID_COL_PITCH;
        const cy = GRID_ROW0_Y + row * GRID_ROW_PITCH;
        const nameRoi: Rect = { x: cx - 52, y: cy + 32, w: 104, h: 28 };
        const text = ocrSafe(ctx, nameRoi);
        const star = emberStarFromName(text);
        if (star !== null && starEnabled(opts, star)) cands.push({ cx, cy, star });
      }
    }
    cands.sort((a, b) => b.star - a.star);
    let progressed = false;
    for (const c of cands) {
      if (selected >= cap || ctx.cancelled()) break;
      const p = predictedLevel(ctx);
      if (p !== null && p >= target) {
        targetReached = true;
        break;
      }
      ctx.tapRoi({ x: c.cx, y: c.cy, w: 1, h: 1 });
      ctx.sleep(350);
      if (!refreshOk(ctx)) return { outcome: "failed", cards: 0, qp: 0 };
      const nc = selectedCount(ctx);
      if (nc !== null) {
        if (nc > selected) progressed = true;
        selected = nc;
      } else {
        // OCR 失败时仍以画面刷新确认点击已生效，避免重复点；
        selected += 1;
        progressed = true;
      }
      const np = predictedLevel(ctx);
      if (np !== null && np >= target) {
        targetReached = true;
        break;
      }
    }
    if (ctx.cancelled()) return { outcome: "failed", cards: 0, qp: 0 };
    if (targetReached || selected >= cap) break;
    if (!progressed) {
      emptyRounds++;
      if (emptyRounds >= 3) break;
    } else {
      emptyRounds = 0;
    }
    const before = ctx.snapshot(listRoi);
    const x = 600 / 1280;
    ctx.swipe(x, 560 / 720, x, 200 / 720, 800);
    ctx.sleep(500);
    if (!refreshOk(ctx)) return { outcome: "failed", cards: 0, qp: 0 };
    if (ctx.diffRatio(before, listRoi) < 0.01) break;
    swipes++;
  }
  if (ctx.cancelled()) return { outcome: "failed", cards: 0, qp: 0 };
  if (selected === 0) {
    if (targetReached) {
      if (!closeMaterialScreen(ctx)) return { outcome: "failed", cards: 0, qp: 0 };
      return { outcome: "reached", cards: 0, qp: 0 };
    }
    return { outcome: "empty", cards: 0, qp: 0 };
  }
  const qpOpt = qpCostPreview(ctx);
  if (opts.budgetMaxQp > 0 && qpOpt === null) {
    ctx.log("error", "plan 选材：已配置 QP 预算上限但未能读取预计消耗 QP（fail-closed），取消本批");
    if (!closeMaterialScreen(ctx)) ctx.fail("plan 选材取消后未能回到强化页，停机保留现场");
    return { outcome: "failed", cards: 0, qp: 0 };
  }
  const qp = qpOpt ?? 0;
  if (opts.budgetMaxQp > 0 && qp > 0 && qpSpent + qp > opts.budgetMaxQp) {
    ctx.log("warn", "plan 选材：QP 预算不足（已花 " + qpSpent + " + 本批 " + qp + " > 上限 " + opts.budgetMaxQp + "），取消本批");
    if (!closeMaterialScreen(ctx)) ctx.fail("plan 选材超预算取消后未能回到强化页，停机保留现场");
    return { outcome: "budget", cards: 0, qp: 0 };
  }
  ctx.log("info", "plan 选材完成：已选 " + selected + " 张，预测等级=" + (targetReached ? "达标" : "未达标") + "，预计消耗 QP=" + qp + "，点决定");
  if (!tap(ctx, "enhance/confirm_btn", TH.default, ROI.confirmAction)) {
    ctx.log("error", "plan 选材后未找到决定按钮，停机保留现场");
    return { outcome: "failed", cards: 0, qp: 0 };
  }
  ctx.sleep(1000);
  refreshOk(ctx);
  return { outcome: "ok", cards: selected, qp };
}


// ---------------------------------------------------------------------------
// 3★芙芙强化阶段（use_fou3）：严格筛选「稀有度★3 + 种类芙芙」，绝不触碰 4★/5★ 芙芙；
// 选中后依据游戏「强化结果预测」OCR 判断卡片是 生命值/攻击力 类型，只保留需要的数量；
// HP/ATK 各到 1000 后再进入狗粮升级。
// ---------------------------------------------------------------------------

function parseFouValue(text: string): number | null {
  // 去掉千分位逗号与空白（如「1,000/2,000」或末尾少读一位的「1,000/2,00」），避免把 1,000 误读成 0。
  const t = text.replace(/[Oo]/g, "0").replace(/[,\s]/g, "");
  const m = t.match(/(\d+)\/(\d+)/);
  if (m) return parseInt(m[1], 10);
  const runs = t.match(/[0-9]+/g);
  if (!runs) return null;
  for (const r of runs) {
    const v = parseInt(r, 10);
    if (v <= 2000) return v;
  }
  return null;
}

function readFouBonus(ctx: FlowContext): { hp: number | null; atk: number | null } {
  return {
    hp: parseFouValue(ocrSafe(ctx, ROI.fouHp)),
    atk: parseFouValue(ocrSafe(ctx, ROI.fouAtk)),
  };
}

function hitRect(h: Hit): Rect {
  return {
    x: Math.max(0, Math.round(h.x - h.w / 2)),
    y: Math.max(0, Math.round(h.y - h.h / 2)),
    w: Math.max(1, Math.round(h.w)),
    h: Math.max(1, Math.round(h.h)),
  };
}

function hitIsLight(ctx: FlowContext, h: Hit): boolean {
  const c = ctx.avgColor(hitRect(h));
  const mn = Math.min(c.r, c.g, c.b);
  // 未选中为蓝底（min≈50），选中后变亮白/高亮（min≥120）；用最小通道区分蓝底。
  return mn >= 120;
}

/// 第一张素材卡长按后红框检测（红框为动态状态：采样卡片四周边缘条带平均红色占比）。
function fouFirstCardRedBorder(ctx: FlowContext): boolean {
  const cx = GRID_COL0_X;
  const cy = GRID_ROW0_Y;
  const strips: Rect[] = [
    { x: cx - 54, y: cy - 68, w: 108, h: 6 },
    { x: cx - 54, y: cy + 62, w: 108, h: 6 },
    { x: cx - 60, y: cy - 59, w: 6, h: 118 },
    { x: cx + 54, y: cy - 59, w: 6, h: 118 },
  ];
  let sr = 0;
  let sg = 0;
  let sb = 0;
  for (const r of strips) {
    const c = ctx.avgColor(r);
    sr += c.r;
    sg += c.g;
    sb += c.b;
  }
  const r = sr / strips.length;
  const g = sg / strips.length;
  const b = sb / strips.length;
  return r > 160 && g < 120 && b < 120 && r - g > 80 && r - b > 80;
}

function parseDeltaInt(text: string): number | null {
  const raw = text.replace(/[Oo]/g, "0").replace(/,/g, "").replace(/\s/g, "");
  const m = raw.match(/[0-9]+/g);
  if (m && m.length > 0) {
    const v = parseInt(m[m.length - 1], 10);
    if (!Number.isFinite(v) || v < 0 || v > 1000) return null;
    return v;
  }
  // 极小字号下 0 常被 OCR 忽略；只有读到强化标签文字时才按 0 处理。
  if (raw.indexOf("强化") >= 0 || raw.indexOf("化") >= 0) return 0;
  return null;
}

/// 读「强化结果预测」的 生命值强化/攻击力强化 数值（选中>0 时看右列预测；选中=0 时只有左列当前值）。
function readPreviewDelta(ctx: FlowContext, side: "left" | "right" = "right"): { hp: number; atk: number } | null {
  const hpRoi = side === "right" ? ROI.previewHp : ROI.previewHpLeft;
  const atkRoi = side === "right" ? ROI.previewAtk : ROI.previewAtkLeft;
  for (let i = 0; i < 4; i++) {
    const hp = parseDeltaInt(ocrSafe(ctx, hpRoi));
    const atk = parseDeltaInt(ocrSafe(ctx, atkRoi));
    if (hp !== null && atk !== null) return { hp, atk };
    if (i < 3) {
      ctx.sleep(90);
      refreshOk(ctx);
    }
  }
  return null;
}

function selectedCountRobust(ctx: FlowContext): number | null {
  const text = ocrSafe(ctx, ROI.selectedCount).replace(/\s/g, "");
  const m = text.match(/(\d+)\/(\d+)/);
  if (m) return parseInt(m[1], 10);
  return selectedCount(ctx);
}

const STAR_BLUE_TH = 0.02;
const KIND_BLUE_TH = 0.015;
// 筛选面板右侧滚动条（x≈1124）：顶部时 thumb_top 约在 y=101，种类区可见时约在 y=212。
const PANEL_SCROLL_OPTS = {
  trackRoi: { x: 1090, y: 80, w: 100, h: 580 },
  topTipRoi: { x: 1090, y: 95, w: 100, h: 40 },
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 240,
  settleMs: 180,
} as const;
// 素材/选人列表右侧滚动条（位于 x≈1000，与任务列表最右滚动条不同）回顶参数。
const MATERIAL_SCROLL_OPTS = {
  trackRoi: { x: 985, y: 150, w: 55, h: 520 },
  topTipRoi: { x: 985, y: 190, w: 55, h: 40 },
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 300,
  settleMs: 200,
} as const;

/// 状态轮询：刷新画面直到 cond 成立或超时（替代固定 sleep）。
function waitUntil(ctx: FlowContext, cond: () => boolean, timeoutMs: number, intervalMs = 80): boolean {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    if (!refreshOk(ctx)) return false;
    if (cond()) return true;
    if (Date.now() >= deadline) return false;
    ctx.sleep(intervalMs);
  }
}

/// 等待区域画面稳定（连续两帧 diff 小于阈值），避免固定长 sleep。
function waitStable(ctx: FlowContext, roi: Rect, timeoutMs = 800, intervalMs = 60): boolean {
  const deadline = Date.now() + timeoutMs;
  let prev = ctx.snapshot(roi);
  for (;;) {
    if (Date.now() >= deadline) return true;
    ctx.sleep(intervalMs);
    if (!refreshOk(ctx)) return false;
    const now = ctx.snapshot(roi);
    if (ctx.diffRatio(prev, roi) < 0.008) return true;
    prev = now;
  }
}

/// 把筛选面板右侧滚动条拖回顶部（状态驱动：已在顶部零滑动）。
function scrollFilterPanelTop(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (isScrollbarAtTop(ctx, PANEL_SCROLL_OPTS)) return true;
  const r = scrollToTop(ctx, PANEL_SCROLL_OPTS);
  if (r === "reached") return true;
  if (isScrollbarAtTop(ctx, PANEL_SCROLL_OPTS)) return true;
  // 找不到滑块时回退内容下滑（实测极少见），仍用短状态轮询。
  ctx.log("warn", "筛选面板滚动条回顶结果=" + r + "，回退内容滑动回顶");
  for (let i = 0; i < 4; i++) {
    if (isScrollbarAtTop(ctx, PANEL_SCROLL_OPTS)) return true;
    ctx.swipe(700 / 1280, 180 / 720, 700 / 1280, 500 / 720, 350);
    waitStable(ctx, { x: 200, y: 150, w: 900, h: 470 }, 350, 60);
  }
  return isScrollbarAtTop(ctx, PANEL_SCROLL_OPTS);
}

/// 把筛选面板滚动条拖到「种类」区位置（thumb_top 约 y=212），并轮询等芙芙按钮可见。
function scrollFilterPanelToKinds(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (hit(ctx, "archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel) !== null) return true;
  for (let attempt = 0; attempt < 3; attempt++) {
    const thumb = hit(ctx, "scrollbar/thumb_top", 0.02, PANEL_SCROLL_OPTS.trackRoi);
    if (!thumb) {
      ctx.log("warn", "筛选面板滚动到种类：未识别到滚动条滑块");
      return false;
    }
    const targetY = 243 + attempt * 8;
    ctx.log("info", "筛选面板滚动到种类：滑块中心=(" + thumb.x + "," + thumb.y + ") 目标 y=" + targetY);
    ctx.swipe(thumb.x / 1280, thumb.y / 720, thumb.x / 1280, targetY / 720, 320, 70);
    if (waitUntil(ctx, () => hit(ctx, "archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel) !== null, 600, 60)) return true;
    const t2 = hit(ctx, "scrollbar/thumb_top", 0.02, PANEL_SCROLL_OPTS.trackRoi);
    ctx.log("info", "筛选面板滚动到种类：拖动后滑块中心=" + (t2 ? "(" + t2.x + "," + t2.y + ")" : "null"));
  }
  return false;
}

/// 将素材选择列表滚动条拖回顶部；无滚动条时回退内容下滑。
function scrollMaterialListTop(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  for (let t = 0; t < 2; t++) {
    if (isScrollbarAtTop(ctx, MATERIAL_SCROLL_OPTS)) return true;
    const r = scrollToTop(ctx, MATERIAL_SCROLL_OPTS);
    if (r === "reached") return true;
    if (r === "left_page") return false;
  }
  // 卡片极少时可能不显示滚动条（天然在顶）；此时简单探测是否已无可滚。
  if (ctx.match("scrollbar/thumb_top", 0.02, MATERIAL_SCROLL_OPTS.trackRoi) === null) return true;
  ctx.log("warn", "素材列表滚动条回顶未确认，回退内容滑动回顶");
  for (let i = 0; i < 4; i++) {
    ctx.swipe(600 / 1280, 220 / 720, 600 / 1280, 560 / 720, 320);
    waitStable(ctx, { x: 80, y: 170, w: 920, h: 520 }, 320, 60);
  }
  return true;
}

/// 在素材/选人筛选面板内按：重置 → 滚动条回顶 → 选星级/职阶/种类 → 决定。
/// 任一状态不符合即 fail-closed 返回错误原因。
function panelOpen(ctx: FlowContext): boolean {
  return hit(ctx, "archive/decide_btn", KIND_BLUE_TH, ROI.filterDecide) !== null ||
    hit(ctx, "enhance/filter_decide", TH.default, SEL.filterDecide) !== null;
}

function openFilterPanelFast(ctx: FlowContext, filterBtnRoi: Rect): boolean {
  const fb = hit(ctx, "enhance/filter_btn_active", 0.01, filterBtnRoi) || hit(ctx, "enhance/filter_btn", TH.default, filterBtnRoi);
  if (!fb) return false;
  ctx.tapHit(fb);
  if (!waitUntil(ctx, () => panelOpen(ctx), 1400, 70)) return false;
  // 等弹窗入场动画完全稳定，避免紧随其后的「回到初始设定」点击被动画吞掉。
  waitStable(ctx, { x: 180, y: 130, w: 920, h: 470 }, 600, 60);
  ctx.sleep(150);
  return refreshOk(ctx);
}

function resetFilterPanelFast(ctx: FlowContext): boolean {
  const rh = hit(ctx, "enhance/filter_reset", TH.default, SEL.filterReset) ||
    hit(ctx, "giftbox/初始设定按钮", 0.25, { x: 100, y: 590, w: 320, h: 90 });
  if (!rh) return false;
  const roi: Rect = { x: 180, y: 130, w: 920, h: 470 };
  const before = ctx.snapshot(roi);
  ctx.tapHit(rh);
  // 等重置动画真正改变面板像素后再继续（本来就全默认时最多等 450ms）。
  waitUntil(ctx, () => ctx.diffRatio(before, roi) > 0.008, 450, 50);
  waitStable(ctx, roi, 450, 50);
  return refreshOk(ctx);
}

function decideFilterPanelFast(ctx: FlowContext): boolean {
  const decide = hit(ctx, "enhance/filter_decide", TH.default, SEL.filterDecide) ||
    hit(ctx, "archive/decide_btn", KIND_BLUE_TH, ROI.filterDecide);
  if (!decide) return false;
  ctx.tapHit(decide);
  return waitUntil(ctx, () => !panelOpen(ctx), 1300, 70);
}

/// 在素材选择页筛选面板内只选「★1 + ★2 + ★3 + 芙芙」，多重校验排除 4★/5★ 与其他种类，任一异常 fail-closed。
function applyFou3Filter(ctx: FlowContext): boolean {
  if (!openFilterPanelFast(ctx, { x: 800, y: 80, w: 300, h: 110 })) {
    ctx.log("error", "1~3★芙芙：素材筛选面板未能打开");
    return false;
  }
  // 1) 先「回到初始设定」重置旧筛选
  if (!resetFilterPanelFast(ctx)) {
    ctx.log("error", "1~3★芙芙：筛选面板未找到「回到初始设定」按钮");
    return false;
  }
  // 2) 滚动条回到顶部，再从最上方选稀有度
  if (!scrollFilterPanelTop(ctx)) {
    ctx.log("error", "1~3★芙芙：筛选面板滚动条回顶失败");
    return false;
  }
  const starTpls = ["archive/star5", "archive/star4", "archive/star3", "archive/star2", "archive/star1"];
  for (let pass = 0; pass < 2; pass++) {
    let ok = true;
    for (const tpl of starTpls) {
      const h = hit(ctx, tpl, STAR_BLUE_TH, ROI.starRow);
      if (!h || hitIsLight(ctx, h)) {
        ctx.log("warn", "1~3★芙芙：重置后星级按钮状态异常（" + tpl + "）" + (pass === 0 ? "，重试一次重置" : "，拒绝继续"));
        ok = false;
        break;
      }
    }
    if (ok) break;
    if (pass === 0) {
      resetFilterPanelFast(ctx);
      scrollFilterPanelTop(ctx);
    } else {
      return false;
    }
  }
  for (const tpl of ["archive/star3", "archive/star2", "archive/star1"]) {
    const hNow = hit(ctx, tpl, STAR_BLUE_TH, ROI.starRow);
    if (!hNow) {
      ctx.log("error", "1~3★芙芙：点击前未能重新定位 " + tpl + " 按钮，拒绝继续");
      return false;
    }
    ctx.tapHit(hNow);
    if (!waitUntil(ctx, () => hit(ctx, tpl, STAR_BLUE_TH, ROI.starRow) === null, 900, 70)) {
      ctx.log("error", "1~3★芙芙：" + tpl + " 稀有度未确认切换为选中态，拒绝继续");
      return false;
    }
    if (!waitUntil(ctx, () => hitIsLight(ctx, hNow), 600, 70)) {
      const c = ctx.avgColor(hitRect(hNow));
      ctx.log("error", "1~3★芙芙：" + tpl + " 按钮颜色未变亮，拒绝继续（rgb=" + Math.round(c.r) + "," + Math.round(c.g) + "," + Math.round(c.b) + "）");
      return false;
    }
  }
  // 严禁 4★/5★ 被选中
  for (const tpl of ["archive/star5", "archive/star4"]) {
    if (hit(ctx, tpl, STAR_BLUE_TH, ROI.starRow) === null) {
      ctx.log("error", "1~3★芙芙：安全拦截，检测到高星按钮状态异常（" + tpl + "），立即中止");
      return false;
    }
  }
  // 3) 用滚动条拖到「种类」区（thumb 约 y=212），只选芙芙
  if (!scrollFilterPanelToKinds(ctx)) {
    ctx.log("error", "1~3★芙芙：筛选面板未能滚动到「种类」区");
    return false;
  }
  if (!refreshOk(ctx)) return false;
  const expHit = hit(ctx, "archive/exp_btn", KIND_BLUE_TH, ROI.filterPanel);
  const svtHit = hit(ctx, "archive/servant_btn", KIND_BLUE_TH, ROI.filterPanel);
  const fouHit = hit(ctx, "archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel);
  if (!expHit || !svtHit || !fouHit) {
    ctx.log("error", "1~3★芙芙：未定位到未选中态从者/经验值/芙芙种类按钮，拒绝继续");
    return false;
  }
  if (hitIsLight(ctx, expHit) || hitIsLight(ctx, svtHit) || hitIsLight(ctx, fouHit)) {
    ctx.log("error", "1~3★芙芙：重置后从者/经验值/芙芙仍为选中态，拒绝继续");
    return false;
  }
  ctx.tapHit(fouHit);
  if (!waitUntil(ctx, () => hit(ctx, "archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel) === null, 900, 70)) {
    ctx.log("error", "1~3★芙芙：芙芙种类未确认切换为选中态，拒绝继续");
    return false;
  }
  if (!waitUntil(ctx, () => hitIsLight(ctx, fouHit), 600, 70)) {
    ctx.log("error", "1~3★芙芙：芙芙种类按钮颜色未变亮，拒绝继续");
    return false;
  }
  if (hit(ctx, "archive/exp_btn", KIND_BLUE_TH, ROI.filterPanel) === null || hit(ctx, "archive/servant_btn", KIND_BLUE_TH, ROI.filterPanel) === null) {
    ctx.log("error", "1~3★芙芙：从者/经验值状态发生异常，立即中止");
    return false;
  }
  if (!decideFilterPanelFast(ctx)) {
    ctx.log("error", "1~3★芙芙：筛选面板决定失败/未关闭");
    return false;
  }
  ctx.log("info", "1~3★芙芙：筛选已重置并仅应用 稀有度★1+★2+★3 + 种类芙芙（已排除 4★/5★）");
  return true;
}

/// 确保从素材选择页/筛选面板离开并回到强化页；全程状态轮询，失败返回 false（调用方停机）。
function closeMaterialScreen(ctx: FlowContext): boolean {
  for (let attempt = 0; attempt < 6; attempt++) {
    if (!refreshOk(ctx)) return false;
    if (panelOpen(ctx)) {
      const cancel = hit(ctx, "archive/cancel_btn", 0.02, ROI.filterCancel);
      if (cancel) {
        ctx.tapHit(cancel);
        waitUntil(ctx, () => !panelOpen(ctx), 900, 60);
        continue;
      }
      ctx.log("error", "关闭筛选面板失败：未识别到「取消」按钮");
      return false;
    }
    if (!isMaterialScreen(ctx) && !isListOpen(ctx)) return waitUntil(ctx, () => isEnhancePage(ctx), 1500, 70);
    if (isMaterialScreen(ctx)) {
      const n = selectedCountRobust(ctx);
      if (n !== null && n > 0) {
        if (tap(ctx, "enhance/clear_all", TH.default, ROI.clearAll)) {
          waitUntil(
            ctx,
            () => {
              const nn = selectedCountRobust(ctx);
              return nn === null || nn === 0;
            },
            1200,
            90,
          );
          continue;
        }
      }
      const close = hit(ctx, "enhance/close_btn", TH.default, ROI.closeBtnWide) || hit(ctx, "enhance/close_btn", TH.closeBtn, ROI.closeBtn);
      if (!close) {
        ctx.log("error", "关闭素材选择页失败：未识别到「关闭」按钮");
        return false;
      }
      ctx.tapHit(close);
      if (waitUntil(ctx, () => !isMaterialScreen(ctx), 1500, 70)) continue;
    }
  }
  return refreshOk(ctx) && !isMaterialScreen(ctx) && !isListOpen(ctx) && isEnhancePage(ctx);
}

/// 3★芙芙强化：筛选并回顶后，长按第一张约 3 秒待红框出现、下拉三行多选一批，
/// 直接决定让游戏按当前强化结果预览结算；不放宽筛选、绝不触碰 4/5★ 芙芙。
function runFou3Phase(ctx: FlowContext, opts: Opts, actionsLeft: number): { ok: boolean; noMaterial?: boolean; actionsUsed: number } {
  let actionsUsed = 0;
  let prevHp = -1;
  let prevAtk = -1;
  for (let round = 0; round < 16; round++) {
    if (ctx.cancelled()) return { ok: false, actionsUsed };
    if (!refreshOk(ctx)) ctx.fail("读取芙芙进度刷新失败，停机保留现场");
    const cur = readFouBonus(ctx);
    if (cur.hp === null || cur.atk === null) {
      ctx.log("error", "3★芙芙：无法读取当前强化进度（HP=" + cur.hp + " ATK=" + cur.atk + "），停机");
      return { ok: false, actionsUsed };
    }
    if (cur.hp >= 1000 && cur.atk >= 1000) {
      ctx.log("info", "3★芙芙强化已完成：HP " + cur.hp + "/1000，ATK " + cur.atk + "/1000，开始用狗粮升级");
      return { ok: true, actionsUsed };
    }
    if (prevHp === cur.hp && prevAtk === cur.atk && actionsUsed > 0) {
      ctx.log("warn", "3★芙芙：上一轮强化后 HP/ATK 未发生变化，停止芙芙阶段避免空耗");
      return { ok: false, actionsUsed };
    }
    if (actionsUsed >= actionsLeft) {
      ctx.log("warn", "3★芙芙：强化次数达到上限仍未满 1000");
      return { ok: false, actionsUsed };
    }
    prevHp = cur.hp;
    prevAtk = cur.atk;
    ctx.log("info", "3★芙芙：当前 HP 强化 " + cur.hp + "/1000，ATK 强化 " + cur.atk + "/1000");
    if (!openMaterialScreen(ctx)) {
      ctx.log("error", "3★芙芙：未能进入素材选择页");
      return { ok: false, actionsUsed };
    }
    if (!ensureFinestList(ctx)) {
      ctx.log("error", "3★芙芙：未能切到最密档（4x4 / 7 列），退出芙芙阶段");
      if (!closeMaterialScreen(ctx)) ctx.fail("芙芙阶段退出素材页失败，停机保留现场");
      return { ok: false, actionsUsed };
    }
    if (!refreshOk(ctx)) return { ok: false, actionsUsed };
    if ((selectedCountRobust(ctx) ?? 0) !== 0) {
      if (tap(ctx, "enhance/clear_all", TH.default, ROI.clearAll)) {
        ctx.sleep(700);
        refreshOk(ctx);
      }
    }
    if (!refreshOk(ctx)) return { ok: false, actionsUsed };
    const startSel = selectedCountRobust(ctx);
    if (startSel !== 0) {
      ctx.log("error", "3★芙芙：进入素材页时仍有已选素材（" + startSel + "），停机保留现场");
      return { ok: false, actionsUsed };
    }
    if (!applyFou3Filter(ctx)) {
      if (!closeMaterialScreen(ctx)) ctx.fail("芙芙阶段退出素材页失败，停机保留现场");
      return { ok: false, actionsUsed };
    }
    if (!refreshOk(ctx)) return { ok: false, actionsUsed };
    if (!scrollMaterialListTop(ctx)) {
      ctx.log("warn", "3★芙芙：素材列表回顶未确认，继续按当前显示选卡");
    }
    if (!refreshOk(ctx)) return { ok: false, actionsUsed };
    const firstUnsel = isFirstCardUnselectable(ctx);
    if (firstUnsel) {
      ctx.log("warn", "3★芙芙：左上角首格显示「" + firstUnsel + "」，已无可用 3★ 芙芙素材，关闭素材页");
      if (!closeMaterialScreen(ctx)) ctx.fail("芙芙阶段退出素材页失败，停机保留现场");
      return { ok: false, noMaterial: true, actionsUsed };
    }
    // 左侧当前强化值基线仅作日志/诊断，不因 OCR 抖动否决拖选。
    const initPv = readPreviewDelta(ctx, "left");
    if (!initPv || initPv.hp !== cur.hp || initPv.atk !== cur.atk) {
      ctx.log("warn", "3★芙芙：清空状态预览基线 OCR 不一致（预览=" + (initPv ? initPv.hp + "/" + initPv.atk : "null") + "，实际=" + cur.hp + "/" + cur.atk + "），继续按已识别进度执行");
    }
    // 长按第一张，轮询识别红框出现后直接竖直往下拖动覆盖三行卡片，松开决定。
    const sx0 = GRID_COL0_X;
    const sy0 = GRID_ROW0_Y;
    const yEnd = GRID_ROW0_Y + 2 * GRID_ROW_PITCH;
    ctx.log("info", "3★芙芙：长按首张并等待红框（" + sx0 + "," + sy0 + "）");
    let redSeen = false;
    let released = false;
    const releaseTouch = (): void => {
      if (released) return;
      released = true;
      try {
        ctx.touchUp();
      } catch (_e) {
        // 避免掩盖原始异常
      }
    };
    ctx.touchDown(sx0 / 1280, sy0 / 720);
    try {
      const redDeadline = Date.now() + 3400;
      while (Date.now() < redDeadline && !ctx.cancelled()) {
        ctx.sleep(70);
        if (!refreshOk(ctx)) break;
        if (fouFirstCardRedBorder(ctx)) {
          redSeen = true;
          break;
        }
      }
      if (!redSeen) {
        releaseTouch();
        ctx.log("warn", "3★芙芙：长按约 3 秒未识别到卡片红框，放弃拖选并退出芙芙阶段");
        const closed = closeMaterialScreen(ctx);
        if (!closed) ctx.fail("芙芙阶段清理素材页失败，停机保留现场");
        return { ok: false, actionsUsed };
      }
      ctx.log("info", "3★芙芙：已识别红框，直接往下拖动覆盖三行卡片");
      const steps = 32;
      for (let st = 1; st <= steps; st++) {
        check(ctx);
        const yy = sy0 + ((yEnd - sy0) * st) / steps;
        ctx.touchMove(sx0 / 1280, yy / 720);
        ctx.sleep(15);
      }
      ctx.sleep(120);
    } finally {
      releaseTouch();
    }
    waitUntil(
      ctx,
      () => {
        const n = selectedCountRobust(ctx);
        return n !== null && n > 0;
      },
      1800,
      80,
    );
    if (!refreshOk(ctx)) return { ok: false, actionsUsed };
    const selectedNow = selectedCountRobust(ctx);
    const pv = readPreviewDelta(ctx, "right");
    ctx.log(
      "info",
      "3★芙芙：拖选完成，已选中=" + (selectedNow === null ? "OCR失败" : selectedNow + " 张") +
        (pv ? "，预览 HP=" + pv.hp + " ATK=" + pv.atk : "，预览 OCR 不可用"),
    );
    // 是否存在可点的「决定」是比预览 OCR 更直接的勾选证据；但 OCR 明确读到 0 时拒绝继续。
    const mdNow = hit(ctx, "archive/main_decide_active", 0.02, ROI.mainDecide);
    if (selectedNow === 0 || (!mdNow && selectedNow === null)) {
      ctx.log("warn", "3★芙芙：拖选后未确认已选中（OCR=" + selectedNow + "），清理并退出芙芙阶段");
      const closed = closeMaterialScreen(ctx);
      if (!closed) ctx.fail("芙芙阶段清理素材页失败，停机保留现场");
      return { ok: false, actionsUsed };
    }
    // 点决定并等待回到强化页（强化页特征 + 非素材页）；绝不在这里触发选人。
    let decided = false;
    for (let tries = 0; tries < 4 && !decided; tries++) {
      if (!refreshOk(ctx)) return { ok: false, actionsUsed };
      if (!isMaterialScreen(ctx) && !isListOpen(ctx) && isEnhancePage(ctx)) {
        decided = true;
        break;
      }
      const md = hit(ctx, "archive/main_decide_active", 0.02, ROI.mainDecide);
      if (md) {
        ctx.tapHit(md);
      } else if (tries > 0) {
        ctx.log("warn", "3★芙芙：未找到可点的「决定」按钮（第 " + (tries + 1) + " 次），重试");
      }
      decided = waitUntil(ctx, () => !isMaterialScreen(ctx) && !isListOpen(ctx) && isEnhancePage(ctx), 1400, 70);
    }
    if (!decided) {
      ctx.log("error", "3★芙芙：点击决定后未能回到从者强化页");
      const closed = closeMaterialScreen(ctx);
      if (!closed) ctx.fail("芙芙阶段决定失败且无法回到强化页，停机保留现场");
      return { ok: false, actionsUsed };
    }
    ctx.log("info", "3★芙芙：第 " + (actionsUsed + 1) + " 次强化（已回到强化页）");
    const outcome = upgradeOnce(ctx);
    if (outcome === "failed") {
      ctx.log("error", "3★芙芙：强化步骤未得到预期证据，停机保留现场");
      return { ok: false, actionsUsed };
    }
    actionsUsed++;
    if (outcome === "material_short" || outcome === "all_done") {
      ctx.log("warn", "3★芙芙：强化步骤返回 " + outcome);
      return { ok: false, actionsUsed };
    }
    // 等回到强化页再进入下一轮读 HP/ATK。
    if (!waitUntil(ctx, () => !isMaterialScreen(ctx) && !isListOpen(ctx) && isEnhancePage(ctx), 2500, 100)) {
      ctx.log("warn", "3★芙芙：强化后未确认回到强化页，尝试关闭残余页面");
      if (!navigateToEnhancePage(ctx)) ctx.fail("芙芙阶段强化后未能回到从者强化页，停机保留现场");
    }
  }
  ctx.log("warn", "3★芙芙：达到最大轮次仍未满 1000");
  return { ok: false, actionsUsed };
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
      hit(ctx, "enhance/page_title_servant", TH.pageTitleServant, ROI.skillTitle) !== null &&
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

function materialStop(ctx: FlowContext, includeNoMaterial = true): StopReason | null {
  // no_material = 置灰态「强化」按钮本身：限按钮区（2026-12-17 实测灰态 0.001、可用态 0.45）。
  // 仅在提交前/点不到强化按钮时检测；skipResult 回到空槽强化页后按钮必然置灰，不可误判。
  if (includeNoMaterial && hit(ctx, "enhance/no_material", TH.default, ROI.upgradeBtn)) return "material_short";
  if (hit(ctx, "enhance/item_short", TH.default, ROI.itemShort)) return "material_short";
  if (hit(ctx, "enhance/level_full", TH.default, ROI.centerMessage)) return "level_full";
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
    confirmed = tap(ctx, "enhance/confirm_btn", TH.default, ROI.confirmAction);
    if (!confirmed) ctx.sleep(700);
  }
  if (!confirmed) {
    const wide = hit(ctx, "enhance/confirm_btn_wide", TH.confirmWide, ROI.confirmAction);
    if (wide) {
      ctx.tapHit(wide);
      confirmed = true;
    }
  }
  if (!confirmed) return "failed";
  ctx.sleep(1200);
  if (!refreshOk(ctx)) return "failed";
  // 限时从者等二次确认框：先刷新画面避免匹配旧帧。
  tap(ctx, "enhance/execute_btn", TH.default, ROI.confirmAction);
  skipResult(ctx);
  if (!refreshOk(ctx)) return "failed";
  if (hit(ctx, "enhance/all_done", TH.allDone, ROI.allDoneSlot)) return "all_done";
  if (hit(ctx, "enhance/complete_mark", TH.default, ROI.completeMark) || hit(ctx, "enhance/breakthrough_done", TH.default, ROI.breakthroughDone)) return "reached";
  const why = materialStop(ctx, false);
  if (why) return why;
  if (isNetworkError(ctx, { template: "summon/network_error", threshold: TH.networkError, roi: ROI.centerMessage })) {
    ctx.log("warn", "疑似断网弹窗（严格阈值命中），停机保留现场");
    return "failed";
  }
  return "none";
}

export default {
  run(ctx: FlowContext): void {
    const opts = readOpts(ctx);
    const emberFarmOpts = parseEmberFarmOptions(ctx.options);
    const fpRefillConfirmed = asBool(ctx.options.confirm_paid_fp, false);
    const fpRefillTimes = Math.max(1, asInt(ctx.options.refill_fp_times, 1));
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
    let servantClass = "";
    if (opts.servantId !== "") {
      const si = callInfo(ctx, opts.servantId);
      rarity = si.rarity;
      servantClass = si.class || "";
    }
    const cap = Math.max(1, opts.maxRounds);
    let actions = 0;
    let refillCycles = 0;
    let levelMisses = 0;
    let cardsUsed = 0;
    let qpSpent = 0;

    if (!clearPreselected(ctx)) ctx.fail("未能清理预选素材，停机保留现场");
    // ---- 1~3★芙芙强化阶段（可选）：只允许 ★1/★2/★3 芙芙，HP/ATK 均满 1000 后再用种火升级；缺素材自动按补给顺序补领 ----
    if (opts.useFou3) {
      ctx.log("info", "启用 1~3★芙芙强化阶段（只用 1~3★芙芙，4/5★绝不选用；满 1000 后转种火升级）");
      let fouDone = false;
      for (;;) {
        check(ctx);
        const left = Math.max(0, cap - actions);
        const fr = runFou3Phase(ctx, opts, left);
        actions += fr.actionsUsed;
        if (fr.ok) {
          fouDone = true;
          break;
        }
        if (!fr.noMaterial) {
          ctx.fail("1~3★芙芙强化阶段未完成（为避免先升级提高 QP 消耗，停机保留现场）");
        }
        if (refillCycles >= opts.refillMaxRounds) {
          ctx.log("warn", "1~3★芙芙补给轮数已达上限 " + opts.refillMaxRounds + "，安全停在强化页");
          return;
        }
        refillCycles++;
        ctx.log("info", "1~3★芙芙无可用素材，开始第 " + refillCycles + " 轮芙芙补给（顺序=" + opts.refillOrder.join(">") + "）");
        let supplied = false;
        for (const src of opts.refillOrder) {
          check(ctx);
          if (supplied) break;
          if (src === "giftbox") {
            if (!opts.refillGiftbox) continue;
            ctx.log("info", "芙芙补给源[礼物盒]：筛选 1~3★芙芙（排除 4★/5★）并领取");
            const gr = runGiftbox(ctx, {
              kind: "fou",
              mode: "all",
              star1: true,
              star2: true,
              star3: true,
              star4: false,
              star5: false,
              label: "芙芙补领",
            });
            if (gr.ok && (gr.claimedStacks > 0 || gr.claimedRounds > 0)) {
              ctx.log("info", "芙芙补给源[礼物盒]：领取成功（" + gr.claimedStacks + " 次/" + gr.claimedRounds + " 轮）");
              supplied = true;
            } else {
              ctx.log("warn", "芙芙补给源[礼物盒]：未领取到可用 1~3★芙芙" + (gr.stoppedFull ? "（持有上限）" : ""));
            }
          } else if (src === "archive") {
            if (!opts.refillArchive) continue;
            ctx.log("info", "芙芙补给源[保管室]：尝试取出 1~3★芙芙");
            const ar = runArchiveEmbers(ctx, {
              kind: "fou",
              star1: true,
              star2: true,
              star3: true,
              star4: false,
              star5: false,
              maxSelect: opts.archiveMaxSelect,
              label: "芙芙补领",
            });
            if (ar.ok && ar.moved > 0) {
              ctx.log("info", "芙芙补给源[保管室]：取出成功（" + ar.moved + " 张）");
              supplied = true;
            } else {
              ctx.log("warn", "芙芙补给源[保管室]：" + (ar.reason || "未取到可用 1~3★芙芙"));
            }
          } else if (src === "fp") {
            if (!opts.refillFpSummon) continue;
            ctx.log("info", "芙芙补给源[友情召唤]：尝试友情池抽卡");
            const fr = runFpSummonRefill(ctx, { confirmed: fpRefillConfirmed, times: fpRefillTimes });
            if (fr.ok && fr.outcome === "drawn" && fr.draws > 0) {
              ctx.log("info", `芙芙补给源[友情召唤]：抽卡完成 draws=${fr.draws}`);
              supplied = true;
            } else if (fr.outcome === "skipped") {
              ctx.log("warn", `芙芙补给源[友情召唤]：${fr.reason ?? "skipped"}`);
            } else {
              ctx.fail(`芙芙补给源[友情召唤]未完成（${fr.outcome}）: ${fr.reason ?? "unknown"}`);
            }
          } else if (src === "farm") {
            if (!opts.refillFarm) continue;
            ctx.log("info", "芙芙补给源[种火本]不产出芙芙，跳过");
          }
        }
        if (!supplied) {
          ctx.log("warn", "1~3★芙芙耗尽：已启用补给源均未补到可用芙芙，返回强化页结束（避免先升级提高 QP 消耗）");
          if (refreshOk(ctx) && !isEnhancePage(ctx)) navigateToEnhancePage(ctx);
          return;
        }
        if (!refreshOk(ctx)) ctx.fail("芙芙补给后刷新失败，停机保留现场");
        if (!isEnhancePage(ctx) && !navigateToEnhancePage(ctx)) {
          ctx.fail("芙芙补给后未能返回从者强化页，停机保留现场");
        }
        if (opts.servantId !== "") selectServant(ctx, opts.servantId);
        if (!clearPreselected(ctx)) ctx.fail("芙芙补给后未能清理预选素材，停机保留现场");
      }
      if (!fouDone) return;
      if (!refreshOk(ctx)) ctx.fail("芙芙阶段后刷新失败，停机保留现场");
      // 只允许在确认的强化页继续；素材页/选人列表一律先回到强化页，绝不误触发选人。
      if (!isEnhancePage(ctx) || isMaterialScreen(ctx) || isListOpen(ctx)) {
        if (!navigateToEnhancePage(ctx)) ctx.fail("芙芙阶段后未能回到从者强化页，停机保留现场");
        if (!refreshOk(ctx)) ctx.fail("芙芙阶段回强化页后刷新失败，停机保留现场");
      }
      if (!isEnhancePage(ctx) || isMaterialScreen(ctx) || isListOpen(ctx)) {
        ctx.fail("芙芙阶段后仍不在从者强化页，停机保留现场");
      }
      if (opts.servantId !== "") {
        if (!verifySelectedTarget(ctx, opts.servantId)) {
          const noServant = hit(ctx, "enhance/servant_select_plus", TH.default, SEL.panel) !== null;
          if (noServant) {
            ctx.log("warn", "强化页当前未选从者，重新选择目标从者");
            selectServant(ctx, opts.servantId);
          } else {
            ctx.fail("芙芙阶段后目标从者核验失败（强化页已有其他已选从者），停机保留现场");
          }
        }
      }
      if (!clearPreselected(ctx)) ctx.fail("芙芙阶段后未能清理预选素材，停机保留现场");
      if (!isEnhancePage(ctx) || isMaterialScreen(ctx) || isListOpen(ctx)) {
        ctx.fail("芙芙阶段清理素材后不在从者强化页，停机保留现场");
      }
    }

    const target = resolveTargetLevel(opts, rarity);
    const est = estimateEmberNeed(1, target, 5, true, 1);
    ctx.log(
      "info",
      "开始强化从者：目标 Lv." + target + "，最多 " + cap + " 次强化，素材模式=" + opts.materialMode +
        (est ? "（5★同职阶满级估算 " + est.needCards + " 张 / " + est.needExp + " EXP，不含活动加成）" : ""),
    );

    while (actions < cap) {
      check(ctx);
      if (!refreshOk(ctx)) ctx.fail("刷新画面失败，停机保留现场");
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

      const caps = rarity !== null ? ascendCaps(rarity) : null;
      const atCap = caps !== null && caps.indexOf(level) >= 0 && level < target;
      if (atCap && hit(ctx, "enhance/ascend_btn", TH.default, ROI.ascendBtn)) {
        if (opts.stopAtCap) {
          ctx.log("info", "已达当前再临阶段上限，按设置停机（stop_at_cap）");
          break;
        }
        if (!tap(ctx, "enhance/ascend_btn", TH.default, ROI.ascendBtn)) break;
        if (!waitUntil(ctx, () => onAscendPage(ctx), 3000, 100)) {
          ctx.fail("点击灵基再临按钮后未确认进入再临页，停机保留现场");
        }
        if (hit(ctx, "enhance/item_short", TH.itemShort, ROI.itemShort) || hit(ctx, "enhance/no_material", TH.default, ROI.upgradeBtn)) {
          ctx.log("warn", "再临所需素材不足，强化停止（保留再临页面，请补足素材后重试）");
          break;
        }
        if (!tap(ctx, "enhance/upgrade_btn", TH.default, ROI.upgradeBtn) && !tap(ctx, "enhance/upgrade_btn2", TH.default, ROI.upgradeBtn)) {
          ctx.fail("再临页未找到「升级」按钮，停机保留现场");
        }
        ctx.sleep(1000);
        let ascConfirmed = false;
        for (let t = 0; t < 6 && !ascConfirmed; t++) {
          if (!refreshOk(ctx)) ctx.fail("再临确认刷新失败，停机保留现场");
          ascConfirmed = tap(ctx, "enhance/confirm_btn", TH.default, ROI.confirmAction);
          if (!ascConfirmed) ctx.sleep(700);
        }
        if (!ascConfirmed) {
          const wide = hit(ctx, "enhance/confirm_btn_wide", TH.confirmWide, ROI.confirmAction);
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
            if (opts.servantId !== "" && !verifySelectedTarget(ctx, opts.servantId)) {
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
        if (!directReturn && opts.servantId !== "") {
          selectServant(ctx, opts.servantId);
          if (!clearPreselected(ctx)) ctx.fail("再临后重新选人时未能清理预选素材，停机保留现场");
        }
        continue;
      }

      let dogfoodEmpty = false;
      let cardsThis = 0;
      let qpThis = 0;
      if (opts.materialMode === "manual") {
        const r = selectMaterialsManual(ctx, opts);
        if (r === "empty") dogfoodEmpty = true;
        else if (r === "failed") ctx.fail("手动选材失败，停机保留现场");
      } else if (opts.materialMode === "plan") {
        if (opts.budgetMaxCards > 0 && cardsUsed >= opts.budgetMaxCards) {
          ctx.log("warn", "plan 选材：已达素材预算上限 " + opts.budgetMaxCards + " 张，强化停止");
          break;
        }
        const allow = opts.budgetMaxCards > 0 ? opts.budgetMaxCards - cardsUsed : 20;
        const pr = selectMaterialsPlan(ctx, opts, target, allow, qpSpent);
        if (pr.outcome === "reached") {
          ctx.log("info", "plan 选材：当前预测等级已达目标 Lv." + target + "，停止强化");
          break;
        }
        if (pr.outcome === "empty") dogfoodEmpty = true;
        else if (pr.outcome === "failed") ctx.fail("plan 选材失败，停机保留现场");
        else if (pr.outcome === "budget") {
          ctx.log("warn", "plan 选材：达到 QP 预算上限，强化停止");
          break;
        } else {
          cardsThis = pr.cards;
          qpThis = pr.qp;
        }
      } else {
        if (hit(ctx, "enhance/slot_mark", TH.default, ROI.slot)) {
          const rec = hit(ctx, "enhance/recommend_btn_on", 0.08, ROI.recommend) || hit(ctx, "enhance/recommend_btn", TH.default, ROI.recommend);
          if (!rec) ctx.fail("auto 模式未识别到「推荐选择」按钮，停机保留现场");
          ctx.tapHit(rec);
          ctx.sleep(1200);
          if (!refreshOk(ctx)) ctx.fail("推荐选择刷新失败，停机保留现场");
          const toggle = hit(ctx, "enhance/auto_toggle_off", TH.default, ROI.toggle);
          if (toggle) {
            ctx.tapHit(toggle);
            ctx.sleep(700);
            if (!refreshOk(ctx)) ctx.fail("自动配置刷新失败，停机保留现场");
          }
          const exec = hit(ctx, "enhance/recommend_execute", TH.default, ROI.confirmAction);
          if (exec) {
            ctx.tapHit(exec);
            ctx.sleep(1200);
            if (!refreshOk(ctx)) ctx.fail("推荐填充刷新失败，停机保留现场");
          } else if (
            hit(ctx, "enhance/overflow_close", TH.overflow, ROI.overflow) === null &&
            hit(ctx, "enhance/recommend_close", TH.recommendClose, ROI.recommendClose) === null
          ) {
            ctx.fail("auto 模式未识别到推荐填充确认按钮（也无狗粮不足/关闭弹窗），停机保留现场");
          }
        }
        if (!refreshOk(ctx)) ctx.fail("素材刷新失败，停机保留现场");
        if (hit(ctx, "enhance/overflow_close", TH.overflow, ROI.overflow) !== null) {
          tap(ctx, "enhance/overflow_close", TH.overflow, ROI.overflow);
          ctx.sleep(700);
          if (!refreshOk(ctx)) ctx.fail("关闭狗粮不足提示后刷新失败，停机保留现场");
        }
        if (hit(ctx, "enhance/recommend_close", TH.recommendClose, ROI.recommendClose) !== null) {
          tap(ctx, "enhance/recommend_close", TH.recommendClose, ROI.recommendClose);
          ctx.sleep(800);
          if (!refreshOk(ctx)) ctx.fail("关闭推荐选择对话框后刷新失败，停机保留现场");
        }
        if (hit(ctx, "enhance/slot_mark", TH.default, ROI.slot)) dogfoodEmpty = true;
      }

      if (dogfoodEmpty) {
        if (refillCycles >= opts.refillMaxRounds) {
          ctx.log("warn", "狗粮补给轮数已达上限 " + opts.refillMaxRounds + "，强化停止");
          break;
        }
        refillCycles++;
        ctx.log("info", "狗粮已用完，开始第 " + refillCycles + " 轮补给（顺序=" + opts.refillOrder.join(">") + "）");
        let supplied = false;
        for (const src of opts.refillOrder) {
          check(ctx);
          if (supplied) break;
          if (src === "giftbox") {
            if (!opts.refillGiftbox) continue;
            ctx.log("info", "补给源[礼物盒]：筛选从者经验值并领取");
            const gopts = {
              mode: opts.mailMode,
              maxStack: opts.mailMaxStack,
              maxSelect: opts.mailMaxSelect,
              star3: opts.mailStar3,
              star4: opts.mailStar4,
              star5: opts.mailStar5,
              scrollsPerBatch: opts.mailScrollsPerBatch,
              maxBatches: opts.mailMaxBatches,
            };
            let gr = runGiftbox(ctx, { ...gopts, label: "强化补领" });
            if (gr.ok && gr.stoppedFull && gr.claimedStacks === 0 && gr.claimedRounds === 0 && opts.mailMode === "all") {
              ctx.log("info", "补给源[礼物盒]：全部领取被持有上限阻塞，改用按堆叠上限领取（maxStack=" + opts.mailMaxStack + "）");
              gr = runGiftbox(ctx, { ...gopts, mode: "stack", maxSelect: 1, label: "强化补领" });
            }
            if (gr.ok && (gr.claimedStacks > 0 || gr.claimedRounds > 0)) {
              ctx.log("info", "补给源[礼物盒]：领取成功（" + gr.claimedStacks + " 堆/" + gr.claimedRounds + " 轮）");
              supplied = true;
            } else {
              ctx.log("warn", "补给源[礼物盒]：未领取到可用狗粮" + (gr.stoppedFull ? "（持有上限）" : ""));
            }
          } else if (src === "archive") {
            if (!opts.refillArchive) continue;
            if (servantClass === "") {
              ctx.log("warn", "补给源[保管室]：未指定 servant_id，无法确定目标职阶，跳过");
              continue;
            }
            ctx.log("info", "补给源[保管室]：取对应职阶(" + servantClass + ")经验值种火");
            const ar = runArchiveEmbers(ctx, {
              servantClass,
              star3: opts.archiveStar3,
              star4: opts.archiveStar4,
              star5: opts.archiveStar5,
              maxSelect: opts.archiveMaxSelect,
              label: "强化补领",
            });
            if (ar.ok && ar.moved > 0) {
              ctx.log("info", "补给源[保管室]：取出成功（" + ar.moved + " 张）");
              supplied = true;
            } else {
              ctx.log("warn", "补给源[保管室]：" + (ar.reason || "未取到可用种火"));
            }
          } else if (src === "fp") {
            if (!opts.refillFpSummon) continue;
            ctx.log("info", "补给源[友情召唤]：尝试友情池抽卡");
            const fr = runFpSummonRefill(ctx, { confirmed: fpRefillConfirmed, times: fpRefillTimes });
            if (fr.ok && fr.outcome === "drawn" && fr.draws > 0) {
              ctx.log("info", `补给源[友情召唤]：抽卡完成 draws=${fr.draws}`);
              supplied = true;
            } else if (fr.outcome === "skipped") {
              ctx.log("warn", `补给源[友情召唤]：${fr.reason ?? "skipped"}`);
            } else {
              ctx.fail(`补给源[友情召唤]未完成（${fr.outcome}）: ${fr.reason ?? "unknown"}`);
            }
          } else if (src === "farm") {
            if (!opts.refillFarm) continue;
            ctx.log("info", `补给源[种火本]：尝试刷种火本（难度=${emberFarmOpts.difficulty} 场数=${emberFarmOpts.runsPerRefill}）`);
            const er = runEmberFarm(ctx, emberFarmOpts);
            if (er.ok && er.outcome === "farmed" && er.runsDone > 0) {
              ctx.log("info", `补给源[种火本]：完成 ${er.runsDone} 场`);
              supplied = true;
            } else if (er.outcome === "ap_empty" || er.outcome === "skipped") {
              ctx.log("warn", `补给源[种火本]：${er.reason ?? er.outcome}`);
            } else {
              ctx.fail(`补给源[种火本]未完成（${er.outcome}）: ${er.reason ?? "unknown"}`);
            }
          } else {
            ctx.log("warn", "未知补给源: " + src + "，跳过");
          }
        }
        if (!supplied) {
          ctx.log("warn", "狗粮耗尽：所有已启用补给源均未补到可用狗粮，强化停止");
          break;
        }
        if (!refreshOk(ctx)) ctx.fail("补给后刷新失败，停机保留现场");
        if (!isEnhancePage(ctx) && !navigateToEnhancePage(ctx)) {
          ctx.log("error", "补给后未能返回从者强化页，停机");
          break;
        }
        if (opts.servantId !== "") selectServant(ctx, opts.servantId);
        if (!clearPreselected(ctx)) ctx.fail("补给后未能清理预选素材，停机保留现场");
        continue;
      }

      if (opts.stopAfter === "prep") {
        ctx.log("info", "素材已就绪，按 stop_after=prep 在点强化前停止");
        break;
      }

      actions++;
      if (cardsThis > 0) cardsUsed += cardsThis;
      if (qpThis > 0) qpSpent += qpThis;
      ctx.log("info", "强化从者中：第 " + actions + " 次" + (cardsThis > 0 ? "（本批 " + cardsThis + " 张，累计 " + cardsUsed + " 张）" : ""));
      const outcome = upgradeOnce(ctx);
      if (outcome === "none") continue;
      if (outcome === "reached") {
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
