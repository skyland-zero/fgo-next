import type { FlowContext, Hit, Rect } from "../../types/fgo";
import { asBool, asInt } from "../_shared/opts";
import { ensureFinestList } from "../_shared/list_scale";
import { isMainInterface, returnToMain } from "../_shared/screen";
import { findScrollbarThumb, isScrollbarAtTop, scrollToTop, type ScrollOptions } from "../_shared/scrollbar";
import {
  CLEANUP_PLAN_FILE,
  CLEANUP_POLICY_FILE,
  COLLECTION_AUDIT_FILE,
  createDefaultPolicy,
  normalizePolicy,
  planCleanup,
  type CleanupPlan,
  type CollectionAuditLike,
  type ServantPlanItem,
} from "../_shared/cleanup_policy";

// 仓库安全整理流程（bag_tidy）：
//   - 严格白名单制：不在任何白名单内一律不碰。
//   - dry_run=true 仅生成 cleanup_plan.json（零点击）。
//   - dry_run=false + confirm_burn=true 才允许实机执行：
//       phase=np   : 对计划 FEED_NP 项执行「从者宝具强化」（只吃同 ID、Lv.1 副本，保留份不动）
//       phase=burn : 对计划 BURN 项执行「灵基变还」（只选同 ID、Lv.1 副本，先逐卡核验再二次确认）
//     两阶段之间必须重新运行 flow:bag_scan 复扫确认 NP=5，再生成新的 BURN 计划。
//   - 所有点击来自模板命中 / 原生头像定位命中 / 已识别卡片中心；静态 UI 全部模板化，动态数值用 OCR 校验。

const LIST_ROI: Rect = { x: 70, y: 170, w: 1160, h: 520 };

const R = {
  mainMenu: { x: 1089, y: 599, w: 191, h: 86 } as Rect,
  npTitle: { x: 960, y: 0, w: 320, h: 120 } as Rect,
  dialogCancel: { x: 240, y: 520, w: 500, h: 170 } as Rect,
  dialogConfirm: { x: 650, y: 520, w: 500, h: 170 } as Rect,
  completeMark: { x: 0, y: 480, w: 560, h: 240 } as Rect,
  allDoneSlot: { x: 40, y: 250, w: 340, h: 320 } as Rect,
  menuEnhance: { x: 300, y: 500, w: 400, h: 220 } as Rect,
  menuShop: { x: 700, y: 500, w: 220, h: 180 } as Rect,
  menuClose: { x: 1050, y: 400, w: 230, h: 130 } as Rect,
  noticeClose: { x: 1180, y: 0, w: 100, h: 110 } as Rect,
  npEntry: { x: 620, y: 120, w: 620, h: 580 } as Rect,
  burnEntry: { x: 640, y: 250, w: 220, h: 170 } as Rect,
  close: { x: 0, y: 0, w: 260, h: 110 } as Rect,
  hintLeft: { x: 100, y: 0, w: 500, h: 80 } as Rect,
  npPick: { x: 20, y: 430, w: 360, h: 220 } as Rect,
  npSlot: { x: 370, y: 420, w: 760, h: 200 } as Rect,
  npDecide: { x: 1000, y: 600, w: 280, h: 120 } as Rect,
  upgradeBtn: { x: 1000, y: 600, w: 260, h: 100 } as Rect,
  confirmBtn: { x: 660, y: 545, w: 360, h: 125 } as Rect,
  tapHint: { x: 340, y: 600, w: 600, h: 120 } as Rect,
  resultTouch: { x: 430, y: 620, w: 420, h: 80 } as Rect,
  npMatHeader: { x: 10, y: 100, w: 300, h: 55 } as Rect,
  npSelected: { x: 420, y: 100, w: 290, h: 55 } as Rect,
  npConfirmNp: { x: 380, y: 370, w: 360, h: 80 } as Rect,
  burnTitle: { x: 990, y: 0, w: 290, h: 100 } as Rect,
  burnClear: { x: 1000, y: 170, w: 260, h: 100 } as Rect,
  burnDecide: { x: 1000, y: 600, w: 280, h: 120 } as Rect,
  burnSelected: { x: 680, y: 100, w: 270, h: 55 } as Rect,
  burnDialogRewards: { x: 320, y: 490, w: 640, h: 32 } as Rect,
} as const;

const TH = {
  mainMenu: 0.14,
  menuIcon: 0.14,
  menuShop: 0.05,
  menuClose: 0.04,
  noticeClose: 0.02,
  npEntry: 0.05,
  burnEntry: 0.03,
  npTitle: 0.02,
  npPick: 0.05,
  npBaseHint: 0.012,
  npMatHint: 0.01,
  npSlot: 0.03,
  npDecide: 0.04,
  upgrade: 0.05,
  confirm: 0.05,
  cancel: 0.03,
  backMenu: 0.03,
  close: 0.14,
  burnTitle: 0.03,
  burnDecide: 0.04,
  burnClear: 0.04,
  burnConfirm: 0.04,
  tapHint: 0.05,
  tapHintCore: 0.10,
  complete: 0.14,
  allDone: 0.08,
  manageRoom: 0.10,
} as const;

interface LocateResult {
  found: boolean;
  score: number;
  second?: number;
  center: { x: number; y: number };
  rect: { x: number; y: number; w: number; h: number };
  hitId?: number;
}

interface ExecActionRecord {
  id: string;
  name: string;
  action: string;
  count: number;
  status: "done" | "skipped" | "failed";
  detail: string;
}

function refreshOk(ctx: FlowContext): boolean {
  try {
    ctx.refresh();
    return true;
  } catch (_e) {
    return false;
  }
}

function hit(ctx: FlowContext, name: string, thr: number, roi?: Rect) {
  return ctx.match(name, thr, roi);
}

function tapTemplate(ctx: FlowContext, name: string, thr: number, roi?: Rect): boolean {
  const h = hit(ctx, name, thr, roi);
  if (!h) return false;
  ctx.tapHit(h);
  return true;
}

function waitFor(ctx: FlowContext, pred: () => boolean, timeoutMs: number, intervalMs = 350): boolean {
  const end = Date.now() + timeoutMs;
  for (;;) {
    if (ctx.cancelled()) return false;
    if (!refreshOk(ctx)) return false;
    if (pred()) return true;
    if (Date.now() >= end) return false;
    ctx.sleep(intervalMs);
  }
}

function normalizeOcr(s: string): string {
  let out = "";
  for (const ch of s) {
    const cp = ch.codePointAt(0) ?? 0;
    if (cp >= 0xff10 && cp <= 0xff19) out += String.fromCharCode(cp - 0xff10 + 48);
    else if (ch === "／" || ch === "⁄") out += "/";
    else if (ch === "：" || ch === "∶") out += ":";
    else out += ch;
  }
  return out;
}

function ocrText(ctx: FlowContext, roi: Rect): string {
  try {
    return normalizeOcr(ctx.ocr(roi));
  } catch (_e) {
    return "";
  }
}

function parsePair(text: string): [number, number] | null {
  const m = text.match(/(\d+)\s*[\/|丨]\s*(\d+)/);
  if (!m) return null;
  const a = parseInt(m[1], 10);
  const b = parseInt(m[2], 10);
  if (!isFinite(a) || !isFinite(b)) return null;
  return [a, b];
}

/** 宽容解析 "X/Y"：OCR 偶尔吞掉斜杠（如 7/7 -> 77、0/999 -> 0999），用已知分母兜底。 */
function parsePairLoose(text: string, expectedSecond?: number): [number, number] | null {
  const p = parsePair(text);
  if (p) return p;
  const idx = Math.max(text.lastIndexOf(":"), text.lastIndexOf("："));
  const tail = idx >= 0 ? text.slice(idx + 1) : text;
  const digits = tail.replace(/[^0-9]/g, "");
  if (!digits) return null;
  if (expectedSecond !== undefined) {
    const s = String(expectedSecond);
    if (digits === s + s) return [expectedSecond, expectedSecond];
    // 斜杠被 OCR 误读为单个数字（如 7/7 -> 717、2/2 -> 212）：首尾都必须是期望值，中间仅 1 位分隔符。
    if (digits.length === s.length * 2 + 1 && digits.startsWith(s) && digits.endsWith(s)) {
      return [expectedSecond, expectedSecond];
    }
  }
  if (digits.length >= 2 && digits.length % 2 === 0) {
    const half = digits.length / 2;
    return [parseInt(digits.slice(0, half), 10), parseInt(digits.slice(half), 10)];
  }
  return null;
}

/** 宝具强化素材页「已选中: X/4」专用解析：OCR 常把斜杠读成 0/1 或吞掉（如 1/4 -> 104）。 */
function parseSelectedNp(text: string): number | null {
  const pair = parsePair(text);
  if (pair && pair[1] === 4 && pair[0] >= 0 && pair[0] <= 4) return pair[0];
  const idx = Math.max(text.lastIndexOf(":"), text.lastIndexOf("："), text.lastIndexOf("选中"));
  const tail = idx >= 0 ? text.slice(idx + 1) : text;
  const digits = tail.replace(/[^0-9]/g, "");
  if (!digits) return null;
  if (digits.endsWith("4") && digits.length >= 2) {
    const first = digits[0];
    if (first >= "0" && first <= "4") return parseInt(first, 10);
  }
  return null;
}

function parseLevelText(text: string): number | null {
  const p = parsePair(text);
  if (p) return p[0];
  const m = text.match(/(\d+)/);
  return m ? parseInt(m[1], 10) : null;
}

function parseNpText(text: string): number | null {
  const clean = text.replace(/\s+/g, "");
  const m = clean.match(/([1-5])\s*[\/|丨]\s*5/);
  if (m) return parseInt(m[1], 10);
  const p = parsePair(clean);
  if (p && p[1] === 5 && p[0] >= 1 && p[0] <= 5) return p[0];
  // OCR 常把斜杠误读为 4/7 或吞掉（如 1/5 -> 145、15）；分母固定为 5，
  // 分子是「等级」后的首位数字，只接受 X5 / X?5 两种形态，其余 fail-closed。
  const idx = clean.lastIndexOf("等级");
  const tail = idx >= 0 ? clean.slice(idx + 2) : clean;
  const digits = tail.replace(/[^0-9]/g, "");
  if (digits.length >= 2 && digits.length <= 3 && digits.endsWith("5")) {
    const first = digits[0];
    if (first >= "1" && first <= "5") return parseInt(first, 10);
  }
  return null;
}

function locateServant(
  ctx: FlowContext,
  id: string,
  layout: "np" | "np_finest" | "burn" | "enhance",
  banned: Array<{ x: number; y: number }>,
  threshold = 0.86,
  fixedGrid = false,
): LocateResult | null {
  try {
    const raw = ctx.callNative(
      "fgo.servant-locate",
      JSON.stringify({ servant_id: id, layout, banned, require_margin: false, threshold, margin: 0, fixed_grid: fixedGrid }),
    );
    const obj = (typeof raw === "string" ? JSON.parse(raw) : raw) as LocateResult;
    if (!obj || obj.found !== true) return null;
    return obj;
  } catch (e) {
    ctx.log("warn", "fgo.servant-locate 查询失败: " + String(e));
    return null;
  }
}

function tapLocated(ctx: FlowContext, loc: LocateResult): void {
  // 预枚举/延迟点击时 hit token 可能已过期：始终使用已识别矩形中心点击。
  const x = Math.round(loc.center.x);
  const y = Math.round(loc.center.y);
  ctx.tapRoi({ x: x - 4, y: y - 4, w: 8, h: 8 });
}

function isTerminal(ctx: FlowContext): boolean {
  return isMainInterface(ctx);
}

function isDrawerOpen(ctx: FlowContext): boolean {
  return hit(ctx, "shop/menu_shop_icon", TH.menuShop, R.menuShop) !== null;
}

function ensureTerminal(ctx: FlowContext): boolean {
  for (let i = 0; i < 12; i++) {
    if (ctx.cancelled()) return false;
    if (!refreshOk(ctx)) return false;
    if (isTerminal(ctx)) return true;
    ctx.log("info", "[终端恢复] iter=" + i + " 非终端，尝试识别可返回/弹窗入口");
    // 游戏公告弹窗（右上角 X）：必须在其它判定前处理，避免误点通知。
    if (tapTemplate(ctx, "enhance/notice_close", TH.noticeClose, R.noticeClose)) {
      ctx.log("info", "[终端恢复] 关闭游戏公告");
      ctx.sleep(1000);
      continue;
    }
    if (tapTemplate(ctx, "enhance/np_confirm_cancel", TH.cancel, R.dialogCancel)) {
      ctx.log("info", "[终端恢复] 取消宝具强化确认框");
      ctx.sleep(700);
      continue;
    }
    if (tapTemplate(ctx, "shop/burn_confirm_cancel", TH.burnConfirm, R.dialogCancel)) {
      ctx.log("info", "[终端恢复] 取消灵基变还确认框");
      ctx.sleep(700);
      continue;
    }
    if (burnFilterModalOpen(ctx) && tapTemplate(ctx, "archive/cancel_btn", 0.02, BURN_FILTER.filterCancel)) {
      ctx.log("info", "[终端恢复] 取消筛选面板");
      ctx.sleep(600);
      continue;
    }
    const centerClose = hit(ctx, "enhance/close_btn", 0.05, { x: 450, y: 560, w: 400, h: 150 });
    if (centerClose) {
      ctx.log("info", "[终端恢复] 关闭居中结果弹窗");
      ctx.tapHit(centerClose);
      ctx.sleep(900);
      continue;
    }
    if (isDrawerOpen(ctx) && tapTemplate(ctx, "shop/menu_close", TH.menuClose, R.menuClose)) {
      ctx.log("info", "[终端恢复] 关闭主菜单抽屉");
      ctx.sleep(800);
      continue;
    }
    if (tapTemplate(ctx, "enhance/tap_hint", TH.tapHint, R.tapHint)) {
      ctx.log("info", "[终端恢复] 点击结果页提示");
      ctx.sleep(700);
      continue;
    }
    const back = hit(ctx, "后退按钮", 0.03, { x: 0, y: 0, w: 230, h: 100 });
    if (back) {
      ctx.log("info", "[终端恢复] 点击左上后退按钮");
      ctx.tapHit(back);
      ctx.sleep(1000);
      continue;
    }
    const backMenu = hit(ctx, "enhance/back_menu_btn", 0.03, R.close);
    if (backMenu) {
      ctx.log("info", "[终端恢复] 点击返回强化菜单");
      ctx.tapHit(backMenu);
      ctx.sleep(1000);
      continue;
    }
    if (returnToMain(ctx, { maxSteps: 3, stepSleepMs: 900, refresh: () => refreshOk(ctx) })) {
      return true;
    }
    ctx.sleep(600);
  }
  return isTerminal(ctx);
}

function enterEnhanceMenu(ctx: FlowContext): boolean {
  for (let attempt = 0; attempt < 4; attempt++) {
    if (!ensureTerminal(ctx)) {
      ctx.log("warn", "进入强化菜单前未能回到终端");
      return false;
    }
    ctx.sleep(700);
    if (!refreshOk(ctx)) return false;
    if (!isDrawerOpen(ctx)) {
      if (!tapTemplate(ctx, "inventory/menu", TH.mainMenu, R.mainMenu)) {
        ctx.log("warn", "未找到终端菜单按钮");
        ctx.sleep(500);
        continue;
      }
      ctx.sleep(400);
    }
    if (!waitFor(ctx, () => hit(ctx, "enhance/menu_enhance_icon", TH.menuIcon, R.menuEnhance) !== null, 3000)) {
      ctx.log("warn", "菜单抽屉未出现强化入口");
      if (isDrawerOpen(ctx)) {
        tapTemplate(ctx, "shop/menu_close", TH.menuClose, R.menuClose);
        ctx.sleep(500);
      }
      continue;
    }
    if (!tapTemplate(ctx, "enhance/menu_enhance_icon", TH.menuIcon, R.menuEnhance)) continue;
    if (
      waitFor(
        ctx,
        () =>
          hit(ctx, "enhance/close_btn", TH.close, R.close) !== null &&
          hit(ctx, "shop/menu_shop_icon", TH.menuShop, R.menuShop) === null,
        5000,
      )
    ) {
      return true;
    }
    ctx.log("warn", "点击强化入口后未进入强化菜单");
  }
  return false;
}

function enterNpScreen(ctx: FlowContext): boolean {
  if (!enterEnhanceMenu(ctx)) {
    ctx.log("warn", "进入强化菜单失败");
    return false;
  }
  // 强化菜单可能保留上次滚动位置：拖动右侧滚动条回顶（有滚动条时禁止连续内容滑动回顶）。
  if (!isScrollbarAtTop(ctx, ENHANCE_MENU_SCROLL_OPTS)) {
    for (let t = 0; t < 3; t++) {
      if (isScrollbarAtTop(ctx, ENHANCE_MENU_SCROLL_OPTS)) break;
      const sr = scrollToTop(ctx, ENHANCE_MENU_SCROLL_OPTS);
      if (sr === "reached" || sr === "left_page") break;
      ctx.sleep(250);
      if (!refreshOk(ctx)) return false;
    }
  }
  ctx.sleep(500);
  let found = false;
  for (let i = 0; i < 10; i++) {
    if (!refreshOk(ctx)) return false;
    let h = hit(ctx, "enhance/np_entry_text", TH.npEntry, R.npEntry);
    if (!h) {
      ctx.sleep(450);
      if (!refreshOk(ctx)) return false;
      h = hit(ctx, "enhance/np_entry_text", TH.npEntry, R.npEntry);
    }
    if (h) {
      ctx.log("info", "找到从者宝具强化入口 iter=" + i + " score=" + h.score.toFixed(3));
      found = true;
      break;
    }
    ctx.swipe(900 / 1280, 600 / 720, 900 / 1280, 150 / 720, 350, 0);
    ctx.sleep(900);
  }
  if (!found) {
    ctx.log("warn", "未找到从者宝具强化入口");
    return false;
  }
  if (!tapTemplate(ctx, "enhance/np_entry_text", TH.npEntry, R.npEntry)) return false;
  return waitFor(ctx, () => isNpEmpty(ctx), 6000);
}

function isNpTitle(ctx: FlowContext): boolean {
  return hit(ctx, "enhance/np_title", TH.npTitle, R.npTitle) !== null;
}

function isNpEmpty(ctx: FlowContext): boolean {
  return isNpTitle(ctx) && hit(ctx, "enhance/np_pick_servant", TH.npPick, R.npPick) !== null;
}

function isNpBaseSelect(ctx: FlowContext): boolean {
  return isNpTitle(ctx) && hit(ctx, "enhance/np_base_hint", TH.npBaseHint, R.hintLeft) !== null;
}

function isNpBaseSelected(ctx: FlowContext): boolean {
  return isNpTitle(ctx) && hit(ctx, "enhance/back_menu_btn", TH.backMenu, R.close) !== null && !isNpBaseSelect(ctx);
}

function isNpMaterialSelect(ctx: FlowContext): boolean {
  return isNpTitle(ctx) && hit(ctx, "enhance/np_material_hint", TH.npMatHint, R.hintLeft) !== null;
}

function isNpConfirm(ctx: FlowContext): boolean {
  return hit(ctx, "enhance/np_confirm_cancel", TH.cancel, R.dialogCancel) !== null && hit(ctx, "enhance/confirm_btn", TH.confirm, R.confirmBtn) !== null;
}

function swipeListDown(ctx: FlowContext): void {
  // 慢拖 + 末端停顿（无惯性甩动）：单次约 2.5 行（360px），相邻页保持重叠，避免惯性翻页跳过目标卡。
  ctx.swipe(600 / 1280, 600 / 720, 600 / 1280, 240 / 720, 850, 300);
}

function swipeListUp(ctx: FlowContext): void {
  ctx.swipe(600 / 1280, 220 / 720, 600 / 1280, 620 / 720, 350, 0);
}

// 宝具强化基底/素材列表右侧滚动条（x≈1000，非全宽任务列表的 x≈1235）：
// 实测顶部 thumb_top tl=(1000,204)，顶部 ROI 收紧到 195..230 避免欠拖被误判为已在顶部。
const NP_LIST_SCROLL_OPTS: ScrollOptions = {
  trackRoi: { x: 985, y: 145, w: 55, h: 550 } as Rect,
  topTipRoi: { x: 985, y: 195, w: 55, h: 35 } as Rect,
  bottomTipRoi: { x: 985, y: 555, w: 55, h: 95 } as Rect,
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 400,
  settleMs: 400,
};

// 灵基变还列表滚动条略靠右（x≈1009），顶部 thumb_top tl=(1009,169)。
// 强化菜单（全宽右侧滚动条 x≈1242）：实测顶部 thumb_top tl=(1242,100)。
const ENHANCE_MENU_SCROLL_OPTS: ScrollOptions = {
  trackRoi: { x: 1235, y: 84, w: 44, h: 540 } as Rect,
  topTipRoi: { x: 1235, y: 90, w: 44, h: 40 } as Rect,
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 350,
  settleMs: 350,
};

// 筛选面板右侧滚动条（x≈1124）：实测顶部 thumb_top tl=(1124,101)，滚到底 tl=(1124,305)。
const FILTER_PANEL_SCROLL_OPTS: ScrollOptions = {
  trackRoi: { x: 1090, y: 80, w: 100, h: 580 } as Rect,
  topTipRoi: { x: 1090, y: 95, w: 100, h: 40 } as Rect,
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 280,
  settleMs: 280,
};

const BURN_LIST_SCROLL_OPTS: ScrollOptions = {
  trackRoi: { x: 990, y: 140, w: 60, h: 560 } as Rect,
  topTipRoi: { x: 990, y: 158, w: 60, h: 40 } as Rect,
  bottomTipRoi: { x: 990, y: 600, w: 60, h: 100 } as Rect,
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 400,
  settleMs: 400,
};

/// 回顶优先直接拖动右侧滚动条（复用 _shared/scrollbar）；无滚动条（条目不足一屏）天然在顶部。
/// 仅当滚动条识别/拖动异常时才回退少量内容滑动（最多 6 次），绝不无限刷下滑。
function scrollListTop(ctx: FlowContext, opts: ScrollOptions = NP_LIST_SCROLL_OPTS): void {
  if (!refreshOk(ctx)) return;
  if (isScrollbarAtTop(ctx, opts)) return;
  if (!findScrollbarThumb(ctx, opts, false)) {
    // 列表刷新/缩放动画期间滚动条可能短暂未渲染：稍等再识别；仍无滑块视为条目不足一屏。
    ctx.sleep(400);
    if (!refreshOk(ctx)) return;
    if (!findScrollbarThumb(ctx, opts, false)) return;
  }
  for (let t = 0; t < 3; t++) {
    if (isScrollbarAtTop(ctx, opts)) break;
    const r = scrollToTop(ctx, opts);
    if (r === "reached" || r === "left_page") break;
    ctx.sleep(300);
    if (!refreshOk(ctx)) return;
  }
  if (!isScrollbarAtTop(ctx, opts)) {
    ctx.log("warn", "列表滚动条回顶未确认，回退少量内容滑动");
    for (let i = 0; i < 6; i++) {
      if (isScrollbarAtTop(ctx, opts)) break;
      const snap = ctx.snapshot(LIST_ROI);
      swipeListUp(ctx);
      ctx.sleep(400);
      if (!refreshOk(ctx)) return;
      if (ctx.diffRatio(snap, LIST_ROI) < 0.004) break;
    }
  }
  // 回顶后等待列表惯性稳定，避免定位/读角标时行相位漂移。
  ctx.sleep(450);
  refreshOk(ctx);
}

function readNpLevel(
  ctx: FlowContext,
  rect: { x: number; y: number; w: number; h: number },
  layout: "np" | "enhance",
): number | null {
  const rx = Math.round(rect.x);
  const ry = Math.round(rect.y);
  const rois: Rect[] =
    layout === "np"
      ? [{ x: rx + 45, y: ry + 95, w: 155, h: 48 }]
      : [
          { x: rx + 20, y: ry + 76, w: 100, h: 30 },
          { x: rx + 18, y: ry + 74, w: 104, h: 32 },
          { x: rx + 22, y: ry + 78, w: 96, h: 28 },
        ];
  for (let i = 0; i < rois.length; i++) {
    if (i > 0) {
      ctx.sleep(120);
      if (!refreshOk(ctx)) return null;
    }
    const t = ocrText(ctx, rois[i]);
    const np = parseNpText(t);
    ctx.log("debug", "角标OCR 宝具 layout=" + layout + " try=" + i + " ROI=" + JSON.stringify(rois[i]) + " text=[" + t + "] np=" + String(np));
    if (np !== null) return np;
  }
  return null;
}

function parseCardLevelStrict(text: string, rarity: number): number | null {
  const cap = rarity === 1 ? 20 : rarity === 2 ? 25 : rarity === 3 ? 30 : 0;
  const pair = parsePair(text);
  if (pair && pair[0] >= 1 && pair[0] <= 90 && pair[1] >= pair[0] && pair[1] <= 120) return pair[0];
  const idx = text.indexOf("等级");
  const tail = idx >= 0 ? text.slice(idx + 2) : text;
  const digits = tail.replace(/[^0-9]/g, "");
  if (!digits || cap === 0) return null;
  // 斜杠被吞/误读（如 25/25 -> 25125、1/30 -> 130）：上限固定为 cap，尝试「等级值 + 可选1位分隔符 + cap」。
  const s = String(cap);
  if (digits.endsWith(s) && digits.length > s.length) {
    const prefix = digits.slice(0, digits.length - s.length);
    const asWhole = parseInt(prefix, 10);
    const wholeOk = prefix.length >= 1 && prefix.length <= 2 && asWhole >= 1 && asWhole <= cap;
    const trimmed = prefix.length >= 2 ? prefix.slice(0, -1) : "";
    const asTrim = trimmed ? parseInt(trimmed, 10) : NaN;
    const trimOk = trimmed.length >= 1 && trimmed.length <= 2 && asTrim >= 1 && asTrim <= cap;
    if (wholeOk && trimOk) {
      // 如 1125 可能是 11/25（吞斜杠）或 1/25（斜杠误读为 1）：有歧义，交给重试/下次识别。
      if (asWhole !== asTrim) return null;
      return asWhole;
    }
    if (wholeOk) return asWhole;
    if (trimOk) return asTrim;
  }
  return null;
}

function readCardLevel(
  ctx: FlowContext,
  layout: "np" | "np_finest" | "burn" | "enhance",
  rect: { x: number; y: number; w: number; h: number },
  rarity: number,
): number | null {
  const rx = Math.round(rect.x);
  const ry = Math.round(rect.y);
  // OCR 对裁剪偏移极敏感（同一张卡不同偏移可能把 1/25 读成 1725），失败/歧义时换 ROI 偏移重试。
  const rois: Rect[] =
    layout === "np"
      ? [{ x: rx + 35, y: ry + 2, w: 130, h: 38 }]
      : [
          { x: rx + 18, y: ry + 2, w: 96, h: 30 },
          { x: rx + 12, y: ry + 0, w: 96, h: 28 },
          { x: rx + 12, y: ry + 6, w: 96, h: 32 },
          { x: rx + 16, y: ry + 4, w: 96, h: 28 },
          { x: rx + 14, y: ry + 2, w: 104, h: 28 },
          { x: rx + 22, y: ry + 4, w: 96, h: 32 },
          { x: rx + 12, y: ry + 0, w: 88, h: 28 },
          { x: rx + 12, y: ry + 0, w: 96, h: 32 },
          { x: rx + 12, y: ry + 6, w: 104, h: 32 },
          { x: rx + 20, y: ry + 2, w: 104, h: 28 },
          { x: rx + 14, y: ry + 4, w: 96, h: 32 },
          { x: rx + 16, y: ry + 2, w: 88, h: 30 },
        ];
  let noSlash: number | null = null;
  let noSlashConflict = false;
  let lastText = "";
  for (let i = 0; i < rois.length; i++) {
    if (i > 0) {
      ctx.sleep(120);
      if (!refreshOk(ctx)) return null;
    }
    const t = ocrText(ctx, rois[i]);
    lastText = t;
    const lvl = parseCardLevelStrict(t, rarity);
    ctx.log("debug", "卡片等级OCR layout=" + layout + " try=" + i + " ROI=" + JSON.stringify(rois[i]) + " text=[" + t + "] lv=" + String(lvl));
    if (lvl === null) continue;
    // 有斜杠的解析直接信任；无斜杠的保守解析需第二次一致才返回，出现不一致则 fail-closed。
    if (t.indexOf("/") >= 0 || t.indexOf("／") >= 0) return lvl;
    if (noSlash === lvl) return lvl;
    if (noSlash === null) noSlash = lvl;
    else noSlashConflict = true;
  }
  if (noSlash !== null && !noSlashConflict) return noSlash;
  ctx.log("warn", "卡片等级OCR无法确认 layout=" + layout + " ROI=" + JSON.stringify(rois[0]) + " rarity=" + rarity + " last=[" + lastText + "]");
  return null;
}

function readNpSelected(ctx: FlowContext): number | null {
  for (let i = 0; i < 4; i++) {
    if (i > 0) {
      ctx.sleep(250);
      if (!refreshOk(ctx)) return null;
    }
    const t = ocrText(ctx, R.npSelected);
    const n = parseSelectedNp(t);
    if (n !== null) {
      ctx.log("info", "已选中OCR text=[" + t + "] -> " + n + "/4");
      return n;
    }
    ctx.log("debug", "已选中OCR失败 text=[" + t + "]");
  }
  return null;
}

function burnCountCandidates(text: string): number[] {
  const out: number[] = [];
  const pair = parsePair(text);
  if (pair && pair[1] === 999) return [pair[0]];
  const idx = Math.max(text.lastIndexOf(":"), text.lastIndexOf("："), text.lastIndexOf("选中"));
  const tail = idx >= 0 ? text.slice(idx + 1) : text;
  const digits = tail.replace(/[^0-9]/g, "");
  if (digits.endsWith("999")) {
    const prefix = digits.slice(0, -3);
    if (prefix.length === 1) {
      out.push(parseInt(prefix, 10));
    } else if (prefix.length > 1) {
      if (prefix[0] === "0") {
        out.push(0);
      } else {
        out.push(parseInt(prefix, 10));
        out.push(parseInt(prefix.slice(0, -1), 10));
      }
    }
  }
  return out.filter((n) => isFinite(n) && n >= 0 && n <= 999);
}

function readBurnCandidates(ctx: FlowContext): number[] | null {
  for (let i = 0; i < 3; i++) {
    if (i > 0) {
      ctx.sleep(180);
      if (!refreshOk(ctx)) return null;
    }
    const t = ocrText(ctx, R.burnSelected);
    const c = burnCountCandidates(t);
    if (c.length > 0) return c;
  }
  return null;
}

function readBurnSelected(ctx: FlowContext, expected?: number): number | null {
  for (let i = 0; i < 5; i++) {
    if (i > 0) {
      ctx.sleep(220);
      if (!refreshOk(ctx)) return null;
    }
    const t = ocrText(ctx, R.burnSelected);
    const c = burnCountCandidates(t);
    if (c.length > 0) {
      ctx.log("info", "变还已选中OCR text=[" + t + "] cands=" + c.join(",") + (expected !== undefined ? " expect=" + expected : ""));
      if (expected !== undefined) {
        if (c.includes(expected)) return expected;
        continue;
      }
      return c[0];
    }
  }
  return null;
}

function waitBurnCountChange(ctx: FlowContext, before: number, timeoutMs = 2200): number | null {
  const end = Date.now() + timeoutMs;
  for (;;) {
    if (ctx.cancelled()) return null;
    const c = readBurnCandidates(ctx);
    if (!c) return null;
    if (c.includes(before + 1)) return before + 1;
    if (c.includes(before - 1)) return before - 1;
    if (Date.now() >= end) {
      if (c.includes(before)) return before;
      return c[0];
    }
    ctx.sleep(200);
    if (!refreshOk(ctx)) return null;
  }
}

function findNpBaseCard(ctx: FlowContext, item: ServantPlanItem): { loc: LocateResult; np: number } | null {
  scrollListTop(ctx);
  let still = 0;
  let maxLevelSeen = 0;
  let fallback: { loc: LocateResult; np: number; level: number } | null = null;
  for (let page = 0; page < 40; page++) {
    if (ctx.cancelled()) return null;
    if (!refreshOk(ctx)) return null;
    const banned: Array<{ x: number; y: number }> = [];
    const pageCands: Array<{ loc: LocateResult; lvl: number | null; np: number | null }> = [];
    for (let k = 0; k < 16; k++) {
      const loc = locateServant(ctx, item.id, "enhance", banned, 0.86);
      if (!loc) break;
      const cx = Math.round(loc.center.x);
      const cy = Math.round(loc.center.y);
      banned.push({ x: cx, y: cy });
      const lvl = readCardLevel(ctx, "enhance", loc.rect, item.rarity);
      const np = readNpLevel(ctx, loc.rect, "enhance");
      pageCands.push({ loc, lvl, np });
      ctx.log(
        "debug",
        "NP基座候选 id=" + item.id + " center=(" + cx + "," + cy + ") score=" + loc.score.toFixed(3) +
          " lv=" + String(lvl) + " np=" + String(np) + " expect=" + String(item.np_level),
      );
    }
    for (const c of pageCands) {
      if (c.lvl !== null && c.lvl > maxLevelSeen) maxLevelSeen = c.lvl;
    }
    for (const c of pageCands) {
      if (c.np === null || c.np !== item.np_level) continue;
      // 优先最高等级副本作为基底：避免把 Lv1 副本强化成 NP5 基底、留下高等级 NP1 副本导致变还误判，
      // 也避免基底卡本身混进素材候选（素材页基底卡不可选，选 Lv1 基底会白白少一份可用素材）。
      if (c.lvl !== null && c.lvl >= maxLevelSeen) return { loc: c.loc, np: c.np };
      if (!fallback || (c.lvl ?? 0) > fallback.level) fallback = { loc: c.loc, np: c.np, level: c.lvl ?? 0 };
    }
    const before = ctx.snapshot(LIST_ROI);
    swipeListDown(ctx);
    ctx.sleep(800);
    if (!refreshOk(ctx)) return null;
    if (ctx.diffRatio(before, LIST_ROI) < 0.004) {
      still++;
      if (still >= 2) break;
    } else {
      still = 0;
    }
  }
  if (fallback) {
    ctx.log("warn", "未找到最高等级匹配基底，回退最高等级候选 lv=" + String(fallback.level) + " np=" + String(fallback.np));
    return { loc: fallback.loc, np: fallback.np };
  }
  return null;
}

function waitSelectedChange(
  ctx: FlowContext,
  read: () => number | null,
  before: number,
  timeoutMs = 2000,
): number | null {
  const end = Date.now() + timeoutMs;
  for (;;) {
    if (ctx.cancelled()) return null;
    const now = read();
    if (now === null) return null;
    if (now !== before) return now;
    if (Date.now() >= end) return now;
    ctx.sleep(250);
    if (!refreshOk(ctx)) return null;
  }
}

function selectNpMaterials(ctx: FlowContext, item: ServantPlanItem): boolean {
  const totalText = ocrText(ctx, R.npMatHeader);
  const totalPair = parsePairLoose(totalText, item.copies);
  if (!totalPair) {
    ctx.log("error", "素材页持有卡牌数量 OCR 失败: [" + totalText + "]");
    return false;
  }
  if (totalPair[0] !== item.copies) {
    ctx.log("error", "素材页持有卡牌数量不符: 实际=" + totalPair[0] + " 计划=" + item.copies + " text=[" + totalText + "]");
    return false;
  }
  let selected = readNpSelected(ctx);
  if (selected === null || selected !== 0) {
    ctx.log("error", "素材页初始已选中数异常: " + String(selected));
    return false;
  }
  // 先枚举本页全部同 ID 卡（选中后绿框会干扰网格检测，所以必须在点击前定位完）。
  const candidates: LocateResult[] = [];
  const banned: Array<{ x: number; y: number }> = [];
  for (let k = 0; k < 16; k++) {
    if (ctx.cancelled()) return false;
    const loc = locateServant(ctx, item.id, "np_finest", banned, 0.86, true);
    if (!loc) break;
    const cx = Math.round(loc.center.x);
    const cy = Math.round(loc.center.y);
    banned.push({ x: cx, y: cy });
    const lvl = readCardLevel(ctx, "np_finest", loc.rect, item.rarity);
    ctx.log("info", "素材候选 id=" + item.id + " center=(" + cx + "," + cy + ") score=" + loc.score.toFixed(3) + " lv=" + String(lvl));
    if (lvl === 1) candidates.push(loc);
  }
  ctx.log("info", "素材候选合计: id=" + item.id + " lv1=" + candidates.length + " need=" + item.count + " total=" + totalPair[0]);
  for (const loc of candidates) {
    if (selected >= item.count) break;
    if (ctx.cancelled()) return false;
    const cx = Math.round(loc.center.x);
    const cy = Math.round(loc.center.y);
    const before: number = selected;
    tapLocated(ctx, loc);
    let now = waitSelectedChange(ctx, () => readNpSelected(ctx), before, 2200);
    if (now === before) {
      // 页面切换/动画未结束时首次点击可能被吞：重试一次再判定不可选。
      ctx.sleep(350);
      if (!refreshOk(ctx)) return false;
      tapLocated(ctx, loc);
      now = waitSelectedChange(ctx, () => readNpSelected(ctx), before, 2200);
    }
    if (now === null) {
      ctx.log("error", "素材选择后已选中数 OCR 失败");
      return false;
    }
    if (now === before + 1) {
      selected = now;
      ctx.log("info", "素材已选中: id=" + item.id + " " + selected + "/" + item.count + " center=(" + cx + "," + cy + ")");
      continue;
    }
    if (now === before - 1) {
      ctx.tapRoi({ x: cx - 5, y: cy - 5, w: 10, h: 10 });
      ctx.sleep(450);
      refreshOk(ctx);
      const restored = readNpSelected(ctx);
      ctx.log("warn", "素材卡已处于选中态，已恢复: count=" + String(restored));
      if (restored !== before) return false;
      continue;
    }
    ctx.log("warn", "素材卡不可选，跳过: id=" + item.id + " center=(" + cx + "," + cy + ") count=" + now);
  }
  return selected === item.count;
}

function verifyNpConfirm(ctx: FlowContext, oldNp: number, newNp: number, materialCount: number): boolean {
  // 基底卡随素材数左移：1~2 素材居中（x≈430..620）；3 素材在 x≈300..480；4 素材在 x≈245..420。
  const rois: Rect[] =
    materialCount >= 4
      ? [
          { x: 245, y: 392, w: 175, h: 40 },
          { x: 240, y: 390, w: 185, h: 45 },
          { x: 300, y: 390, w: 190, h: 45 },
        ]
      : materialCount === 3
        ? [
            { x: 300, y: 388, w: 190, h: 45 },
            { x: 310, y: 390, w: 180, h: 42 },
            { x: 285, y: 390, w: 200, h: 45 },
            { x: 430, y: 385, w: 190, h: 45 },
          ]
        : [
            { x: 430, y: 385, w: 190, h: 45 },
            R.npConfirmNp,
            { x: 410, y: 355, w: 420, h: 115 },
          ];
  for (const roi of rois) {
    const t = ocrText(ctx, roi);
    const digits = t.replace(/[^0-9]/g, "");
    const iOld = digits.indexOf(String(oldNp));
    const iNew = iOld >= 0 ? digits.indexOf(String(newNp), iOld + 1) : -1;
    const ok = iOld >= 0 && iNew > iOld;
    ctx.log(
      "info",
      "宝具强化确认 OCR roi=" + JSON.stringify(roi) + " text=[" + t + "] old=" + oldNp + " new=" + newNp + " ok=" + String(ok),
    );
    if (ok) return true;
  }
  return false;
}

function waitNpUpgradeResult(ctx: FlowContext): boolean {
  for (let i = 0; i < 60; i++) {
    if (ctx.cancelled()) return false;
    if (!refreshOk(ctx)) return false;
    if (isNpBaseSelect(ctx) || isNpEmpty(ctx) || isNpBaseSelected(ctx) || isTerminal(ctx)) return true;
    // 宝具等级提升结果页：「请点击游戏界面」由 settle/tap_hint_core 识别，点击后回到宝具强化空页。
    const core = hit(ctx, "settle/tap_hint_core", TH.tapHintCore, R.resultTouch);
    if (core) {
      ctx.tapHit(core);
      ctx.sleep(900);
      continue;
    }
    if (tapTemplate(ctx, "enhance/tap_hint", TH.tapHint, R.tapHint)) {
      ctx.sleep(700);
      continue;
    }
    if (hit(ctx, "enhance/complete_mark", TH.complete, R.completeMark) || hit(ctx, "enhance/all_done", TH.allDone, R.allDoneSlot)) {
      ctx.tapRoi(R.resultTouch);
      ctx.sleep(700);
      continue;
    }
    ctx.sleep(500);
  }
  return false;
}

function executeOneNpUpgrade(ctx: FlowContext, item: ServantPlanItem): boolean {
  if (!enterNpScreen(ctx)) {
    ctx.log("error", "进入宝具强化页失败: id=" + item.id);
    return false;
  }
  if (!tapTemplate(ctx, "enhance/np_pick_servant", TH.npPick, R.npPick)) {
    ctx.log("error", "未能点击选择强化从者入口");
    return false;
  }
  if (!waitFor(ctx, () => isNpBaseSelect(ctx), 6000)) {
    ctx.log("error", "未进入宝具强化从者选择列表");
    return false;
  }
  if (!ensureFinestList(ctx)) {
    ctx.log("error", "宝具强化从者列表未能切到最密档（fail-closed）");
    return false;
  }
  ctx.sleep(500);
  if (!refreshOk(ctx)) return false;
  const base = findNpBaseCard(ctx, item);
  if (!base) {
    ctx.log("error", "未找到期望 NP 的基座卡: id=" + item.id + " expectNp=" + String(item.np_level));
    return false;
  }
  ctx.log("info", "宝具强化基座命中: " + item.name + " id=" + item.id + " NP=" + base.np + " score=" + base.loc.score.toFixed(3));
  tapLocated(ctx, base.loc);
  if (!waitFor(ctx, () => isNpBaseSelected(ctx), 6000)) {
    ctx.log("error", "选择基座后未进入素材槽页面");
    return false;
  }
  if (!tapTemplate(ctx, "enhance/np_material_slot", TH.npSlot, R.npSlot)) {
    ctx.log("error", "未找到强化用素材槽");
    return false;
  }
  if (!waitFor(ctx, () => isNpMaterialSelect(ctx), 6000)) {
    ctx.log("error", "未进入宝具强化素材选择列表");
    return false;
  }
  if (!ensureFinestList(ctx)) {
    ctx.log("error", "宝具强化素材列表未能切到最密档（fail-closed）");
    return false;
  }
  ctx.sleep(700);
  if (!refreshOk(ctx)) return false;
  if (!selectNpMaterials(ctx, item)) {
    ctx.log("error", "素材选择失败: id=" + item.id + " need=" + item.count);
    return false;
  }
  if (!tapTemplate(ctx, "enhance/np_decide", TH.npDecide, R.npDecide)) {
    ctx.log("error", "未找到素材决定按钮");
    return false;
  }
  if (!waitFor(ctx, () => hit(ctx, "enhance/upgrade_btn", TH.upgrade, R.upgradeBtn) !== null, 6000)) {
    ctx.log("error", "素材决定后未回到强化确认页");
    return false;
  }
  if (!tapTemplate(ctx, "enhance/upgrade_btn", TH.upgrade, R.upgradeBtn)) {
    ctx.log("error", "未找到强化按钮");
    return false;
  }
  if (!waitFor(ctx, () => isNpConfirm(ctx), 6000)) {
    ctx.log("error", "未弹出宝具强化二次确认框");
    return false;
  }
  const oldNp = item.np_level ?? 0;
  const newNp = Math.min(5, oldNp + item.count);
  if (!verifyNpConfirm(ctx, oldNp, newNp, item.count)) {
    tapTemplate(ctx, "enhance/np_confirm_cancel", TH.cancel, R.dialogCancel);
    ctx.sleep(700);
    ctx.log("error", "宝具强化确认框 NP 结果校验失败，已取消");
    return false;
  }
  if (!tapTemplate(ctx, "enhance/confirm_btn", TH.confirm, R.confirmBtn)) {
    ctx.log("error", "未找到宝具强化确认按钮");
    return false;
  }
  ctx.sleep(1200);
  if (!waitNpUpgradeResult(ctx)) {
    ctx.log("error", "宝具强化结果页未回到已知界面");
    return false;
  }
  return true;
}

function executeNpPhase(ctx: FlowContext, plan: CleanupPlan, report: { actions: ExecActionRecord[]; warnings: string[] }): boolean {
  const items = plan.servants.filter((x) => x.action === "FEED_NP");
  ctx.log("info", "开始宝具强化阶段: " + items.length + " 名 / 共 " + plan.summary.servants_feed_np + " 份素材");
  for (const item of items) {
    if (ctx.cancelled()) return false;
    const ok = executeOneNpUpgrade(ctx, item);
    report.actions.push({
      id: item.id,
      name: item.name,
      action: "FEED_NP",
      count: item.count,
      status: ok ? "done" : "failed",
      detail: "NP" + String(item.np_level) + "->" + String(Math.min(5, (item.np_level ?? 0) + item.count)) + " feed=" + item.count,
    });
    if (!ok) {
      report.warnings.push("宝具强化失败，已停机保留现场: " + item.id + " " + item.name);
      return false;
    }
    ctx.log("info", "宝具强化完成: " + item.id + " " + item.name + " feed=" + item.count);
    if (!ensureTerminal(ctx)) {
      ctx.log("error", "宝具强化后未能回到终端");
      return false;
    }
  }
  return true;
}

function isBurnTitle(ctx: FlowContext): boolean {
  return hit(ctx, "shop/burn_title", TH.burnTitle, R.burnTitle) !== null;
}

function isBurnConfirm(ctx: FlowContext): boolean {
  return (
    hit(ctx, "shop/burn_confirm_cancel", TH.burnConfirm, R.dialogCancel) !== null &&
    hit(ctx, "shop/burn_confirm_exec", TH.burnConfirm, R.dialogConfirm) !== null
  );
}

function enterBurnScreen(ctx: FlowContext): boolean {
  for (let attempt = 0; attempt < 4; attempt++) {
    if (!ensureTerminal(ctx)) {
      ctx.log("warn", "进入灵基变还前未能回到终端");
      return false;
    }
    ctx.sleep(700);
    if (!refreshOk(ctx)) return false;
    if (!isDrawerOpen(ctx)) {
      if (!tapTemplate(ctx, "inventory/menu", TH.mainMenu, R.mainMenu)) {
        ctx.log("warn", "未找到终端菜单按钮");
        ctx.sleep(500);
        continue;
      }
      ctx.sleep(400);
    }
    if (!waitFor(ctx, () => hit(ctx, "shop/menu_shop_icon", TH.menuShop, R.menuShop) !== null, 3000)) {
      ctx.log("warn", "菜单抽屉未出现商店入口");
      if (isDrawerOpen(ctx)) {
        tapTemplate(ctx, "shop/menu_close", TH.menuClose, R.menuClose);
        ctx.sleep(500);
      }
      continue;
    }
    if (!tapTemplate(ctx, "shop/menu_shop_icon", TH.menuShop, R.menuShop)) continue;
    if (!waitFor(ctx, () => hit(ctx, "shop/burn_entry", TH.burnEntry, R.burnEntry) !== null, 10000)) {
      ctx.log("warn", "商店页未找到灵基变还入口");
      continue;
    }
    if (!tapTemplate(ctx, "shop/burn_entry", TH.burnEntry, R.burnEntry)) continue;
    if (waitFor(ctx, () => isBurnTitle(ctx), 10000)) {
      if (!ensureFinestList(ctx)) {
        ctx.log("warn", "灵基变还列表未能确认最密档");
        return false;
      }
      ctx.sleep(700);
      return refreshOk(ctx);
    }
    ctx.log("warn", "点击灵基变还入口后未进入列表页");
  }
  return false;
}

const BURN_FILTER = {
  starRow: { x: 150, y: 200, w: 1000, h: 100 } as Rect,
  panelInner: { x: 200, y: 120, w: 880, h: 460 } as Rect,
  filterBtnSearch: { x: 800, y: 80, w: 300, h: 110 } as Rect,
  filterReset: { x: 80, y: 585, w: 340, h: 105 } as Rect,
  filterDecide: { x: 880, y: 580, w: 380, h: 120 } as Rect,
  filterCancel: { x: 650, y: 580, w: 350, h: 120 } as Rect,
  kindArea: { x: 200, y: 100, w: 900, h: 500 } as Rect,
};
const BURN_FILTER_TH = {
  star: 0.02,
};

function burnFilterModalOpen(ctx: FlowContext): boolean {
  return hit(ctx, "archive/decide_btn", 0.02, BURN_FILTER.filterDecide) !== null;
}

function openBurnFilterModal(ctx: FlowContext): boolean {
  if (burnFilterModalOpen(ctx)) return true;
  for (let i = 0; i < 4; i++) {
    if (!refreshOk(ctx)) return false;
    if (burnFilterModalOpen(ctx)) return true;
    const btn =
      hit(ctx, "enhance/filter_btn_active", 0.05, BURN_FILTER.filterBtnSearch) ||
      hit(ctx, "inventory/filter_btn_blue", 0.06, BURN_FILTER.filterBtnSearch) ||
      hit(ctx, "enhance/filter_btn", 0.10, BURN_FILTER.filterBtnSearch);
    if (!btn) {
      ctx.sleep(300);
      continue;
    }
    ctx.tapHit(btn);
    for (let j = 0; j < 8; j++) {
      ctx.sleep(200);
      if (!refreshOk(ctx)) return false;
      if (burnFilterModalOpen(ctx)) return true;
    }
  }
  return false;
}

function resetBurnFilterModal(ctx: FlowContext): boolean {
  for (let i = 0; i < 4; i++) {
    if (!refreshOk(ctx)) return false;
    const h =
      hit(ctx, "inventory/filter_reset", 0.05, BURN_FILTER.filterReset) ||
      hit(ctx, "giftbox/初始设定按钮", 0.25, BURN_FILTER.filterReset);
    if (!h) {
      ctx.sleep(250);
      continue;
    }
    ctx.tapHit(h);
    ctx.sleep(350);
    return refreshOk(ctx);
  }
  return false;
}

function confirmBurnFilterModal(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  const h = hit(ctx, "archive/decide_btn", 0.02, BURN_FILTER.filterDecide);
  if (!h) return false;
  ctx.tapHit(h);
  for (let i = 0; i < 10; i++) {
    ctx.sleep(200);
    if (!refreshOk(ctx)) return false;
    if (!burnFilterModalOpen(ctx)) return true;
  }
  return false;
}

function cancelBurnFilterModal(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  const h = hit(ctx, "archive/cancel_btn", 0.02, BURN_FILTER.filterCancel);
  if (!h) return false;
  ctx.tapHit(h);
  for (let i = 0; i < 8; i++) {
    ctx.sleep(180);
    if (!refreshOk(ctx)) return false;
    if (!burnFilterModalOpen(ctx)) return true;
  }
  return false;
}

function hitRectOf(h: Hit): Rect {
  return {
    x: Math.max(0, Math.round(h.x - h.w / 2)),
    y: Math.max(0, Math.round(h.y - h.h / 2)),
    w: Math.max(1, Math.round(h.w)),
    h: Math.max(1, Math.round(h.h)),
  };
}

function hitIsLight(ctx: FlowContext, h: Hit): boolean {
  const c = ctx.avgColor(hitRectOf(h));
  const mn = Math.min(c.r, c.g, c.b);
  // 未选中为蓝底（min≈50），选中后变亮白/高亮（min≥120）。
  return mn >= 120;
}

function scrollBurnFilterTop(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS)) return true;
  for (let t = 0; t < 3; t++) {
    if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS)) return true;
    const r = scrollToTop(ctx, FILTER_PANEL_SCROLL_OPTS);
    if (r === "reached" || r === "left_page") return true;
    ctx.sleep(250);
    if (!refreshOk(ctx)) return false;
  }
  // 回退：仅当滚动条识别/拖动异常时，少量内容滑动（最多 4 次）。
  ctx.log("warn", "筛选面板滚动条回顶未确认，回退少量内容滑动");
  for (let i = 0; i < 4; i++) {
    if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS)) return true;
    const before = ctx.snapshot(BURN_FILTER.panelInner);
    ctx.swipe(700 / 1280, 190 / 720, 700 / 1280, 520 / 720, 380);
    ctx.sleep(350);
    if (!refreshOk(ctx)) return false;
    if (ctx.diffRatio(before, BURN_FILTER.panelInner) < 0.01) return true;
  }
  return true;
}

/// 灵基变还前强制在游戏筛选面板里只勾选 ★1/★2/★3，并二次确认 ★4/★5 未被选中（fail-closed）。
/// 这样列表里根本不显示 4★/5★，即使定位异常也不可能误选高星从者。
function applyBurnRarityFilter(ctx: FlowContext): boolean {
  if (!openBurnFilterModal(ctx)) {
    ctx.log("error", "变还筛选面板未打开");
    return false;
  }
  if (!resetBurnFilterModal(ctx)) {
    ctx.log("error", "变还筛选未找到「回到初始设定」按钮");
    cancelBurnFilterModal(ctx);
    return false;
  }
  ctx.sleep(300);
  if (!refreshOk(ctx)) return false;
  if (!scrollBurnFilterTop(ctx)) return false;
  ctx.sleep(200);
  if (!refreshOk(ctx)) return false;
  const allStars = ["archive/star5", "archive/star4", "archive/star3", "archive/star2", "archive/star1"];
  for (const tpl of allStars) {
    const h = hit(ctx, tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow);
    if (!h || hitIsLight(ctx, h)) {
      ctx.log("error", "变还筛选重置后星级按钮状态异常: " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
  }
  for (const tpl of ["archive/star3", "archive/star2", "archive/star1"]) {
    const hNow = hit(ctx, tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow);
    if (!hNow) {
      ctx.log("error", "变还筛选未找到星级按钮: " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
    ctx.tapHit(hNow);
    let unselectedBlueGone = false;
    for (let i = 0; i < 8; i++) {
      ctx.sleep(150);
      if (!refreshOk(ctx)) return false;
      if (hit(ctx, tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow) === null) {
        unselectedBlueGone = true;
        break;
      }
    }
    if (!unselectedBlueGone) {
      ctx.log("error", "变还筛选点击后仍为未选中态: " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
    let light = false;
    for (let i = 0; i < 6; i++) {
      if (hitIsLight(ctx, hNow)) {
        light = true;
        break;
      }
      ctx.sleep(120);
      if (!refreshOk(ctx)) return false;
    }
    if (!light) {
      ctx.log("error", "变还筛选星级按钮未确认变亮: " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
  }
  // 安全拦截：★4/★5 必须保持未选中蓝底模板。
  for (const tpl of ["archive/star5", "archive/star4"]) {
    if (hit(ctx, tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow) === null) {
      ctx.log("error", "变还筛选安全拦截: 检测到高星按钮被选中 " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
  }
  // 滚动到「种类」区：只勾选「从者」，排除经验值（种火）/芙芙。
  let kindFound = false;
  for (let step = 0; step < 14; step++) {
    if (ctx.cancelled()) return false;
    if (!refreshOk(ctx)) return false;
    if (hit(ctx, "archive/servant_btn", 0.02, BURN_FILTER.kindArea) !== null) {
      kindFound = true;
      break;
    }
    const before = ctx.snapshot(BURN_FILTER.panelInner);
    ctx.swipe(700 / 1280, 520 / 720, 700 / 1280, 340 / 720, 400, 100);
    ctx.sleep(450);
    if (!refreshOk(ctx)) return false;
    if (hit(ctx, "archive/servant_btn", 0.02, BURN_FILTER.kindArea) !== null) {
      kindFound = true;
      break;
    }
    if (ctx.diffRatio(before, BURN_FILTER.panelInner) < 0.008) break;
  }
  if (!kindFound) {
    ctx.log("error", "变还筛选未找到种类区（从者/经验值/芙芙）");
    cancelBurnFilterModal(ctx);
    return false;
  }
  for (const tpl of ["archive/servant_btn", "archive/exp_btn", "archive/fou_btn"]) {
    const h = hit(ctx, tpl, 0.02, BURN_FILTER.kindArea);
    if (!h || hitIsLight(ctx, h)) {
      ctx.log("error", "变还筛选重置后种类按钮状态异常: " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
  }
  const svt = hit(ctx, "archive/servant_btn", 0.02, BURN_FILTER.kindArea);
  if (!svt) {
    ctx.log("error", "变还筛选未定位到种类「从者」按钮");
    cancelBurnFilterModal(ctx);
    return false;
  }
  ctx.tapHit(svt);
  let svtSelected = false;
  for (let i = 0; i < 8; i++) {
    ctx.sleep(150);
    if (!refreshOk(ctx)) return false;
    if (hit(ctx, "archive/servant_btn", 0.02, BURN_FILTER.kindArea) === null) {
      svtSelected = true;
      break;
    }
  }
  if (!svtSelected) {
    ctx.log("error", "变还筛选点击种类「从者」后仍为未选中态");
    cancelBurnFilterModal(ctx);
    return false;
  }
  let svtLight = false;
  for (let i = 0; i < 6; i++) {
    if (hitIsLight(ctx, svt)) {
      svtLight = true;
      break;
    }
    ctx.sleep(120);
    if (!refreshOk(ctx)) return false;
  }
  if (!svtLight) {
    ctx.log("error", "变还筛选种类「从者」未确认变亮");
    cancelBurnFilterModal(ctx);
    return false;
  }
  // 安全拦截：经验值/芙芙必须保持未选中蓝底模板。
  for (const tpl of ["archive/exp_btn", "archive/fou_btn"]) {
    if (hit(ctx, tpl, 0.02, BURN_FILTER.kindArea) === null) {
      ctx.log("error", "变还筛选安全拦截: 检测到非从者种类被选中 " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
  }
  if (!confirmBurnFilterModal(ctx)) {
    ctx.log("error", "变还筛选决定关闭失败");
    return false;
  }
  ctx.sleep(700);
  if (!refreshOk(ctx)) return false;
  ctx.log("info", "灵基变还筛选已应用: 稀有度仅 ★1/★2/★3 + 种类仅 从者（已确认 ★4/★5、经验值、芙芙未选中）");
  return true;
}

function enumerateBurnLv1OnPage(ctx: FlowContext, item: ServantPlanItem): LocateResult[] {
  const out: LocateResult[] = [];
  const banned: Array<{ x: number; y: number }> = [];
  for (let k = 0; k < 28; k++) {
    if (ctx.cancelled()) break;
    const loc = locateServant(ctx, item.id, "burn", banned, 0.86, false);
    if (!loc) break;
    const cx = Math.round(loc.center.x);
    const cy = Math.round(loc.center.y);
    banned.push({ x: cx, y: cy });
    const lvl = readCardLevel(ctx, "burn", loc.rect, item.rarity);
    ctx.log("debug", "变还候选 id=" + item.id + " center=(" + cx + "," + cy + ") score=" + loc.score.toFixed(3) + " lv=" + String(lvl));
    if (lvl === 1) out.push(loc);
  }
  return out;
}

function selectBurnCardCopies(ctx: FlowContext, item: ServantPlanItem, selectedStart: number): { total: number; added: number } | null {
  let remaining = item.count;
  let selected = selectedStart;
  scrollListTop(ctx, BURN_LIST_SCROLL_OPTS);
  let still = 0;
  for (let page = 0; page < 40 && remaining > 0; page++) {
    if (ctx.cancelled()) return null;
    if (!refreshOk(ctx)) return null;
    const lv1 = enumerateBurnLv1OnPage(ctx, item);
    for (const loc of lv1) {
      if (remaining <= 0) break;
      if (ctx.cancelled()) return null;
      const cx = Math.round(loc.center.x);
      const cy = Math.round(loc.center.y);
      const before: number = selected;
      tapLocated(ctx, loc);
      let now = waitBurnCountChange(ctx, before, 2200);
      if (now === before) {
        ctx.sleep(350);
        if (!refreshOk(ctx)) return null;
        tapLocated(ctx, loc);
        now = waitBurnCountChange(ctx, before, 2200);
      }
      if (now === null) {
        ctx.log("error", "变还选择后已选中数 OCR 失败");
        return null;
      }
      if (now === before + 1) {
        selected = now;
        remaining--;
        ctx.log(
          "info",
          "变还已选中: id=" + item.id + " " + (item.count - remaining) + "/" + item.count + " center=(" + cx + "," + cy + ")",
        );
        continue;
      }
      if (now === before - 1) {
        ctx.tapRoi({ x: cx - 5, y: cy - 5, w: 10, h: 10 });
        ctx.sleep(400);
        if (!refreshOk(ctx)) return null;
        const restored = readBurnSelected(ctx, before);
        if (restored === null) return null;
        continue;
      }
      ctx.log("warn", "变还卡不可选，跳过: id=" + item.id + " center=(" + cx + "," + cy + ") count=" + now);
    }
    if (remaining <= 0) break;
    const snap = ctx.snapshot(LIST_ROI);
    swipeListDown(ctx);
    ctx.sleep(800);
    if (!refreshOk(ctx)) return null;
    if (ctx.diffRatio(snap, LIST_ROI) < 0.004) {
      still++;
      if (still >= 2) break;
    } else {
      still = 0;
    }
  }
  const added = selected - selectedStart;
  if (remaining > 0) {
    ctx.log(
      "warn",
      "变还可选副本不足，按实际可选数量继续: id=" + item.id + " 计划=" + item.count + " 实际可选=" + added + " 还差=" + remaining,
    );
  }
  return { total: selected, added };
}

function parseOcrInt(s: string): number | null {
  const d = s.replace(/[^0-9]/g, "");
  if (!d) return null;
  const n = parseInt(d, 10);
  return isFinite(n) ? n : null;
}

function verifyBurnDialog(ctx: FlowContext, expectedQp: number, expectedPrisms: number): boolean {
  // 整段大 ROI 多行 OCR 会返回空串，改为对「收益」单行做小 ROI 多次识别（OCR 对裁剪偏移敏感）。
  const rois: Rect[] = [
    R.burnDialogRewards,
    { x: 330, y: 492, w: 620, h: 28 },
    { x: 320, y: 488, w: 640, h: 34 },
    { x: 330, y: 495, w: 620, h: 26 },
  ];
  for (let attempt = 0; attempt < 3; attempt++) {
    if (attempt > 0) {
      ctx.sleep(300);
      if (!refreshOk(ctx)) return false;
    }
    for (const roi of rois) {
      const raw = ocrText(ctx, roi);
      const clean = raw.replace(/\s+/g, " ").trim();
      if (!clean) continue;
      const qpM = clean.match(/量子\s*[：:]?\s*([0-9][0-9,，]*)\s*量子/);
      const rareM = clean.match(/稀有魔力棱镜\s*[：:]?\s*([0-9][0-9,，]*)/);
      const rareIdx = clean.indexOf("稀有魔力棱镜");
      const beforeRare = rareIdx >= 0 ? clean.slice(0, rareIdx) : clean;
      const prM = beforeRare.match(/魔力棱镜\s*[：:]?\s*([0-9][0-9,，]*)/);
      const qp = qpM ? parseOcrInt(qpM[1]) : null;
      const pr = prM ? parseOcrInt(prM[1]) : null;
      const rare = rareM ? parseOcrInt(rareM[1]) : null;
      const ok = qp === expectedQp && pr === expectedPrisms && rare === 0;
      ctx.log(
        "info",
        "灵基变还确认框 OCR[" + JSON.stringify(roi) + "]: [" + clean + "] qp=" + String(qp) + "/" + expectedQp +
          " prisms=" + String(pr) + "/" + expectedPrisms + " rare=" + String(rare) + " ok=" + String(ok),
      );
      if (ok) return true;
    }
  }
  return false;
}

function waitAfterBurnConfirm(ctx: FlowContext): boolean {
  for (let i = 0; i < 60; i++) {
    if (ctx.cancelled()) return false;
    if (!refreshOk(ctx)) return false;
    if (isBurnTitle(ctx) && !isBurnConfirm(ctx)) return true;
    if (isTerminal(ctx)) return true;
    const core = hit(ctx, "settle/tap_hint_core", TH.tapHintCore, R.resultTouch);
    if (core) {
      ctx.tapHit(core);
      ctx.sleep(900);
      continue;
    }
    if (tapTemplate(ctx, "enhance/tap_hint", TH.tapHint, R.tapHint)) {
      ctx.sleep(700);
      continue;
    }
    if (hit(ctx, "enhance/complete_mark", TH.complete, R.completeMark) || hit(ctx, "enhance/all_done", TH.allDone, R.allDoneSlot)) {
      ctx.tapRoi(R.resultTouch);
      ctx.sleep(700);
      continue;
    }
    // 灵基变还结果弹窗（「已变还对象。」+ 底部居中「关闭」按钮）→ 点击关闭回到变还列表。
    const closeBtn = hit(ctx, "enhance/close_btn", 0.05, { x: 450, y: 560, w: 400, h: 150 });
    if (closeBtn) {
      ctx.tapHit(closeBtn);
      ctx.sleep(900);
      continue;
    }
    ctx.sleep(500);
  }
  return false;
}

function executeBurnPhase(
  ctx: FlowContext,
  plan: CleanupPlan,
  audit: CollectionAuditLike,
  report: { actions: ExecActionRecord[]; warnings: string[] },
): boolean {
  const items = plan.servants.filter((x) => x.action === "BURN");
  const total = items.reduce((a, x) => a + x.count, 0);
  ctx.log("info", "开始灵基变还阶段: " + items.length + " 名 / 共 " + total + " 份多余副本");
  if (total <= 0) return true;
  if (total > 500) {
    ctx.log("error", "变还总数超过单批硬上限: " + total);
    return false;
  }
  const auditLevel = new Map<string, number>();
  for (const s of audit.held_servants ?? []) {
    if (typeof s.id === "string") auditLevel.set(s.id, typeof s.level === "number" ? Math.trunc(s.level) : -1);
  }
  for (const item of items) {
    const lv = auditLevel.get(item.id) ?? -1;
    if (lv <= 1) {
      ctx.log("error", "拒绝变还基底等级<=1的从者（无法区分Lv1基底与多余副本）: " + item.id + " lv=" + lv);
      return false;
    }
  }
  // 灵基变还收益（实测 2026-12-21）：3★ = 1,000 QP + 3 魔力棱镜/张；2★ = 500 QP + 0 魔力棱镜/张。
  if (!enterBurnScreen(ctx)) {
    ctx.log("error", "进入灵基变还页面失败");
    return false;
  }
  if (!applyBurnRarityFilter(ctx)) {
    ctx.log("error", "灵基变还稀有度筛选未确认，拒绝选卡（fail-closed）");
    return false;
  }
  let selected = readBurnSelected(ctx, 0);
  if (selected === null) {
    ctx.log("error", "灵基变还已选中数 OCR 失败（期望 0）");
    return false;
  }
  if (selected !== 0) {
    if (!tapTemplate(ctx, "shop/burn_clear_all", TH.burnClear, R.burnClear)) {
      ctx.log("error", "灵基变还初始已选中数非 0 且无法清除: " + selected);
      return false;
    }
    ctx.sleep(600);
    if (!refreshOk(ctx)) return false;
    selected = readBurnSelected(ctx, 0);
    if (selected !== 0) {
      ctx.log("error", "清除全部选择后已选中数仍非 0: " + String(selected));
      return false;
    }
  }
  let actualTotal = 0;
  let actualPrisms = 0;
  let actualQp = 0;
  for (const item of items) {
    if (ctx.cancelled()) return false;
    const picked = selectBurnCardCopies(ctx, item, selected);
    if (picked === null) {
      report.actions.push({
        id: item.id,
        name: item.name,
        action: "BURN",
        count: 0,
        status: "failed",
        detail: "selected=0/" + item.count,
      });
      report.warnings.push("灵基变还选卡失败，已停机保留现场: " + item.id + " " + item.name);
      return false;
    }
    selected = picked.total;
    const added = picked.added;
    actualTotal += added;
    actualPrisms += added * (item.rarity === 3 ? 3 : 0);
    actualQp += added * (item.rarity >= 3 ? 1000 : 500);
    report.actions.push({
      id: item.id,
      name: item.name,
      action: "BURN",
      count: added,
      status: added > 0 ? "done" : "skipped",
      detail: "selected=" + added + "/" + item.count,
    });
    if (added < item.count) {
      report.warnings.push(
        "变还可选副本不足，按实际可选数量处理: " + item.id + " " + item.name + " 实际=" + added + "/计划=" + item.count,
      );
    }
    if (added > 0) {
      ctx.log("info", "灵基变还已选中: " + item.id + " " + item.name + " x" + added + "（计划 " + item.count + "）");
    } else {
      ctx.log("warn", "变还无可选 Lv1 副本，跳过: " + item.id + " " + item.name);
    }
  }
  if (actualTotal <= 0) {
    ctx.log("warn", "本批没有实际可选的变还副本，跳过确认执行");
    return true;
  }
  const finalSelected = readBurnSelected(ctx, actualTotal);
  if (finalSelected === null) {
    ctx.log("error", "灵基变还最终已选中数 OCR 无法确认期望值: " + actualTotal);
    return false;
  }
  if (!tapTemplate(ctx, "shop/burn_decide", TH.burnDecide, R.burnDecide)) {
    ctx.log("error", "未找到灵基变还决定按钮");
    return false;
  }
  // 二次确认框有两种：普通确认框（取消+变还）；若选中项含「已强化」灵基，会弹出
  // 「灵基变还对象确认(已强化)」警告框（取消+锁定决定+滑动条），必须取消并停机（fail-closed）。
  let dialogKind: "normal" | "enhanced" | "none" = "none";
  let enhancedStreak = 0;
  const confirmDeadline = Date.now() + 9000;
  for (;;) {
    if (ctx.cancelled()) return false;
    if (!refreshOk(ctx)) return false;
    if (isBurnConfirm(ctx)) {
      dialogKind = "normal";
      break;
    }
    const cancelOnly =
      hit(ctx, "shop/burn_confirm_cancel", TH.burnConfirm, R.dialogCancel) !== null &&
      hit(ctx, "shop/burn_confirm_exec", TH.burnConfirm, R.dialogConfirm) === null;
    if (cancelOnly) {
      enhancedStreak++;
      if (enhancedStreak >= 2) {
        dialogKind = "enhanced";
        break;
      }
    } else {
      enhancedStreak = 0;
    }
    if (Date.now() >= confirmDeadline) break;
    ctx.sleep(300);
  }
  if (dialogKind === "enhanced") {
    ctx.log("error", "灵基变还弹出「包含已经完成强化的灵基」警告：选中项含已强化副本（可能误选 Lv1 NP5 基底），已取消并停机");
    if (tapTemplate(ctx, "shop/burn_confirm_cancel", TH.burnConfirm, R.dialogCancel)) {
      ctx.sleep(700);
    }
    return false;
  }
  if (dialogKind !== "normal") {
    ctx.log("error", "未弹出灵基变还二次确认框");
    return false;
  }
  if (!verifyBurnDialog(ctx, actualQp, actualPrisms)) {
    ctx.log("error", "灵基变还确认框数量/收益校验失败，已取消");
    if (tapTemplate(ctx, "shop/burn_confirm_cancel", TH.burnConfirm, R.dialogCancel)) {
      ctx.sleep(700);
    }
    return false;
  }
  if (!tapTemplate(ctx, "shop/burn_confirm_exec", TH.burnConfirm, R.dialogConfirm)) {
    ctx.log("error", "未找到灵基变还确认执行按钮");
    return false;
  }
  ctx.sleep(1200);
  if (!waitAfterBurnConfirm(ctx)) {
    ctx.log("error", "灵基变还确认后未回到列表页");
    return false;
  }
  if (isBurnTitle(ctx)) {
    const after = readBurnSelected(ctx, 0);
    if (after === null) {
      ctx.log("warn", "灵基变还完成后已选中数未确认归零");
    }
  }
  if (!ensureTerminal(ctx)) {
    ctx.log("warn", "灵基变还完成后未能自动回到终端");
  }
  return true;
}

function runBagTidy(ctx: FlowContext): void {
  const rawOpts = ctx.options as Record<string, unknown>;
  const o: Record<string, unknown> =
    rawOpts && typeof rawOpts.opts === "object" && rawOpts.opts !== null ? (rawOpts.opts as Record<string, unknown>) : rawOpts;
  const dryRun = asBool(o.dry_run, true);
  const confirmBurn = asBool(o.confirm_burn, false);
  const phaseRaw = typeof o.phase === "string" ? o.phase.trim().toLowerCase() : "np";
  const phase = phaseRaw === "burn" ? "burn" : phaseRaw === "np" ? "np" : "";
  const maxOverrideRaw = asInt(o.max_per_run, 0);
  const maxPerRunOverride = maxOverrideRaw > 0 ? maxOverrideRaw : undefined;

  if (!dryRun && !confirmBurn) {
    ctx.fail("实机执行必须同时设置 dry_run=false 且 confirm_burn=true（显式确认强化/变还），拒绝盲点");
  }
  if (!dryRun && phase === "") {
    ctx.fail("phase 仅支持 np / burn（两阶段之间必须重跑 flow:bag_scan 复扫确认 NP=5）");
  }

  let auditRaw: string | null = null;
  try {
    auditRaw = ctx.readData(COLLECTION_AUDIT_FILE);
  } catch (e) {
    ctx.fail("读取 " + COLLECTION_AUDIT_FILE + " 失败: " + String(e));
  }
  if (!auditRaw) {
    ctx.fail("未找到 " + COLLECTION_AUDIT_FILE + "，请先运行 flow:bag_scan 生成盘点审计");
  }

  let audit: CollectionAuditLike;
  try {
    audit = JSON.parse(auditRaw) as CollectionAuditLike;
  } catch (e) {
    ctx.fail("解析 " + COLLECTION_AUDIT_FILE + " 失败: " + String(e));
  }

  let policyRaw: string | null = null;
  try {
    policyRaw = ctx.readData(CLEANUP_POLICY_FILE);
  } catch (e) {
    ctx.log("warn", "读取 " + CLEANUP_POLICY_FILE + " 失败，改用全空白名单默认策略（不碰任何资产）: " + String(e));
  }

  let parsedPolicy: unknown = null;
  let policyWarnings: string[] = [];
  if (!policyRaw) {
    ctx.log("info", "未找到 " + CLEANUP_POLICY_FILE + "，使用全空白名单默认策略（不会规划任何归还/变还）；配置方法见 docs/cleanup-policy.md");
    parsedPolicy = createDefaultPolicy();
  } else {
    try {
      parsedPolicy = JSON.parse(policyRaw);
    } catch (e) {
      policyWarnings.push("cleanup_policy.json 解析失败，fail-closed 改用全空白名单（不碰任何资产）: " + String(e));
      parsedPolicy = createDefaultPolicy();
    }
  }

  const normalized = normalizePolicy(parsedPolicy);
  const plan = planCleanup(audit, normalized.policy, { maxPerRunOverride });
  plan.warnings.unshift(...policyWarnings, ...normalized.warnings);
  if (plan.warnings.length > 0) plan.executable = false;

  try {
    ctx.writeData(CLEANUP_PLAN_FILE, JSON.stringify(plan, null, 2));
  } catch (e) {
    ctx.fail("写入 " + CLEANUP_PLAN_FILE + " 失败: " + String(e));
  }

  const s = plan.summary;
  ctx.log(
    "info",
    "整理规划已写入 " + CLEANUP_PLAN_FILE + ": " +
      "从者[BURN=" + s.servants_burn + " FEED_NP=" + s.servants_feed_np + " 满宝后预估BURN=" + s.servants_burn_after_np5_est + " DEFER=" + s.servants_deferred_cap + " KEEP项=" + s.servants_keep_entries + "] " +
      "种火[BURN=" + s.embers_burn + " DEFER=" + s.embers_deferred_cap + "] " +
      "礼装[BURN=" + s.equips_burn + " BOMB=" + s.equips_bomb + " REVIEW_MLB=" + s.equips_review_mlb + " DEFER=" + s.equips_deferred_cap + "] " +
      "预计腾格(从者页=" + s.estimated_slots_freed_held_servant_tab + " 礼装页=" + s.estimated_slots_freed_held_equip_tab + ") " +
      "预计绿方块=" + s.estimated_mana_prisms + " warnings=" + plan.warnings.length,
  );
  for (const w of plan.warnings) {
    ctx.log("warn", "[规划告警] " + w);
  }

  if (dryRun) return;
  if (!plan.executable) {
    ctx.fail("整理计划 executable=false（存在告警或审计不完整），拒绝实机执行");
  }
  if (phase === "np" && s.servants_feed_np <= 0) {
    ctx.log("info", "计划无 FEED_NP 项，无需执行宝具强化阶段");
    return;
  }
  if (phase === "burn" && s.servants_burn <= 0) {
    ctx.log("info", "计划无 BURN 项，无需执行灵基变还阶段");
    return;
  }

  const report: { schema_version: number; kind: string; phase: string; audit_generated_at_epoch: number | null; started_at_epoch: number; finished_at_epoch: number; ok: boolean; actions: ExecActionRecord[]; warnings: string[] } = {
    schema_version: 1,
    kind: "cleanup_exec_report",
    phase,
    audit_generated_at_epoch: typeof audit.generated_at_epoch === "number" ? audit.generated_at_epoch : null,
    started_at_epoch: Math.floor(Date.now() / 1000),
    finished_at_epoch: 0,
    ok: false,
    actions: [],
    warnings: [],
  };
  let ok = false;
  if (phase === "np") {
    ok = executeNpPhase(ctx, plan, report);
  } else {
    ok = executeBurnPhase(ctx, plan, audit, report);
  }
  report.ok = ok;
  report.finished_at_epoch = Math.floor(Date.now() / 1000);
  try {
    ctx.writeData("cleanup_exec_report.json", JSON.stringify(report, null, 2));
  } catch (e) {
    ctx.log("warn", "写入 cleanup_exec_report.json 失败: " + String(e));
  }
  if (!ok) {
    ctx.fail("整理执行未完成（phase=" + phase + "），详见 cleanup_exec_report.json");
  }
  ctx.log("info", "整理执行阶段完成: phase=" + phase + " actions=" + report.actions.length);
}

export default {
  run(ctx: FlowContext): void {
    runBagTidy(ctx);
  },
  resume(ctx: FlowContext, _state: unknown): void {
    runBagTidy(ctx);
  },
};
