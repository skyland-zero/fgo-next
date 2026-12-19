import type { FlowContext, Hit, Rect } from "../../types/fgo";
import { isScrollbarAtTop, scrollToTop } from "../_shared/scrollbar";

// 强化任务（Rank Up Quest）TS 自动化：TS 负责导航/列表扫描/选关/循环与战后结算，
// 仅把「进本准备（AP/助战/编队）+ 战斗」交给 Zig fgo.rankup-battle。
// 识别原则：静态 UI 用自采 mask 模板；动态关卡名称才用 OCR；不写死点击坐标。

const ROI = {
  listTitle: { x: 1000, y: 0, w: 280, h: 100 },
  listAnchors: { x: 624, y: 95, w: 610, h: 610 },
  listContent: { x: 624, y: 95, w: 610, h: 610 },
  gateTitle: { x: 940, y: 0, w: 340, h: 90 },
  gateArea: { x: 620, y: 95, w: 615, h: 605 },
  gateEntry: { x: 850, y: 160, w: 320, h: 120 },
  gateTabArea: { x: 620, y: 90, w: 615, h: 620 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  supportHeader: { x: 900, y: 0, w: 380, h: 95 },
  formationBegin: { x: 1070, y: 632, w: 200, h: 78 },
  turnAttack: { x: 1155, y: 635, w: 55, h: 47 },
  startConfirm: { x: 680, y: 500, w: 300, h: 120 },
  apEmpty: { x: 522, y: 582, w: 236, h: 70 },
  back: { x: 0, y: 0, w: 230, h: 100 },
  topClose: { x: 1130, y: 0, w: 150, h: 120 },
  centerClose: { x: 450, y: 480, w: 380, h: 200 },
  popupWide: { x: 290, y: 480, w: 700, h: 200 },
  popupBtnRow: { x: 290, y: 540, w: 700, h: 110 },
  leftClose: { x: 290, y: 515, w: 290, h: 100 },
  confirmYes: { x: 756, y: 535, w: 144, h: 49 },
  skip: { x: 1120, y: 8, w: 160, h: 64 },
  // settlement
  continueTitle: { x: 0, y: 0, w: 1280, h: 200 },
  continueClose: { x: 250, y: 530, w: 350, h: 120 },
  friendEnd: { x: 160, y: 570, w: 345, h: 95 },
  dialogClose: { x: 450, y: 500, w: 400, h: 150 },
  tapHint: { x: 350, y: 580, w: 580, h: 120 },
  upTitle: { x: 470, y: 50, w: 570, h: 160 },
  lootTitle: { x: 0, y: 20, w: 900, h: 100 },
  nextStep: { x: 950, y: 580, w: 300, h: 120 },
  resultTitle: { x: 500, y: 20, w: 300, h: 100 },
  rewardTitleLeft: { x: 150, y: 40, w: 450, h: 150 },
  rewardTitleRight: { x: 680, y: 40, w: 470, h: 150 },
  // 强化任务奖励插页「技能 获得强化 / SKILL POWER UP」标题（自采字芯 mask，
  // 正样本 0.0004、列表/战斗/公告负样本 >=0.087，thr 0.02）。
  skillPowerTitle: { x: 540, y: 120, w: 540, h: 120 },
} as const;

const TH = {
  pageTitle: 0.08,
  rowAnchor: 0.08,
  lockedAnchor: 0.05,
  gateTitle: 0.08,
  gateEntry: 0.08,
  gateTab: 0.08,
  menu: 0.05,
  support: 0.05,
  formation: 0.05,
  battle: 0.05,
  cardColor: 0.2,
  back: 0.04,
  backText: 0.10,
  close: 0.08,
  closeText: 0.15,
  confirmYes: 0.08,
  startConfirm: 0.08,
  apEmpty: 0.05,
  settleTitle: 0.15,
  settleHint: 0.10,
  settleUp: 0.10,
  loot: 0.15,
  nextStep: 0.18,
  dialogClose: 0.15,
  resultTitle: 0.08,
  rewardTitle: 0.06,
  skillPowerTitle: 0.02,
} as const;

// row_anchor 模板中心相对卡片矩形的位置（自采实机校准：模板 76x21，卡片 610x144）
const ROW_FROM_ANCHOR = { dx: -192, dy: -25, w: 610, h: 144 } as const;
// 整卡信息区（不含左侧从者立绘与右侧奖励图标）：用于判定整片发灰的不可进入卡片。
// 实测亮色可进入卡 meanLuma~156-159 / medianVal~198-200；
// 整片发灰锁定卡（不论标题为何）meanLuma~80 / medianVal~93-100，阈值取中间值。
const ROW_CARD_BODY = { dx: 164, dy: 9, w: 290, h: 115 } as const;
const ACTIONABLE_MIN_MEAN_LUMA = 120;
const ACTIONABLE_MIN_MEDIAN_VAL = 150;
// 行标题/名称 OCR 区（动态文本，允许 OCR）
const ROW_NAME_FROM_ROW = { dx: 152, dy: 12, w: 330, h: 28 } as const;
// 「任务进行度」最右侧进度箭头区（相对卡片矩形；自采实机校准）：
// 3 个箭头左到右填充，蓝=已打进度，灰=未打进度；最右箭头仍为灰色说明该任务进度未完成。
// imageStats 中位饱和度实测：蓝色箭头 ~101、灰色箭头 ~43，阈值取 68。
const ROW_PROGRESS_RIGHT = { dx: 330, dy: 72, w: 34, h: 38 } as const;
const PROGRESS_DONE_MIN_MEDIAN_SAT = 68;

interface Opts {
  maxChallenges: number; // 0 = unlimited
  skipStory: boolean;
  autoHandleRestrictions: boolean;
  strategy: string;
  battleProfile: string;
  maxTurn: number;
  settleMs: number;
  timeoutMs: number;
  apples: number;
  appleKind: number;
  preset: string;
  config: string;
  plan: string;
  support: string;
  supportTemplate: string;
  skills: string;
  formationMode: string;
  formationId: string;
  formationFallbackAuto: boolean;
  formationFallbackBuiltin: boolean;
}

interface RowHit {
  anchor: Hit;
  row: Rect;
  bodyVal: number;
  bodyLuma: number;
  progressSat: number;
}

function asInt(v: unknown, def: number): number {
  if (typeof v === "number" && isFinite(v)) return Math.trunc(v);
  if (typeof v === "string" && v.trim() !== "") {
    const n = Number(v);
    if (isFinite(n)) return Math.trunc(n);
  }
  return def;
}

function asBool(v: unknown, def: boolean): boolean {
  if (typeof v === "boolean") return v;
  if (typeof v === "number") return v !== 0;
  if (typeof v === "string") {
    const s = v.trim().toLowerCase();
    if (s === "true" || s === "1" || s === "yes") return true;
    if (s === "false" || s === "0" || s === "no") return false;
  }
  return def;
}

function asStr(v: unknown, def: string): string {
  return typeof v === "string" ? v : def;
}

function readOpts(ctx: FlowContext): Opts {
  const o = ctx.options || {};
  return {
    maxChallenges: asInt(o.max_challenges, 0),
    skipStory: asBool(o.skip_story, true),
    autoHandleRestrictions: asBool(o.auto_handle_restrictions, true),
    strategy: asStr(o.strategy, "auto"),
    battleProfile: asStr(o.battle_profile, "fast"),
    maxTurn: asInt(o.max_turn, 40),
    settleMs: asInt(o.settle_ms, 60000),
    timeoutMs: asInt(o.timeout_ms, 90000),
    apples: asInt(o.apples, 0),
    appleKind: asInt(o.apple_kind, 0),
    preset: asStr(o.preset, ""),
    config: asStr(o.config, ""),
    plan: asStr(o.plan, ""),
    support: asStr(o.support, ""),
    supportTemplate: asStr(o.support_template, ""),
    skills: asStr(o.skills, ""),
    formationMode: asStr(o.formation_mode, "smart"),
    formationId: asStr(o.formation_id, "1"),
    formationFallbackAuto: asBool(o.formation_fallback_auto, false),
    formationFallbackBuiltin: asBool(o.formation_fallback_builtin, false),
  };
}

function buildBattleArgs(o: Opts, questTitle: string): Record<string, unknown> {
  return {
    strategy: o.strategy,
    battle_profile: o.battleProfile,
    max_turn: o.maxTurn,
    settle_ms: o.settleMs,
    timeout_ms: o.timeoutMs,
    skip_story: o.skipStory,
    auto_handle_restrictions: o.autoHandleRestrictions,
    apples: o.apples,
    apple_kind: o.appleKind,
    preset: o.preset,
    config: o.config,
    plan: o.plan,
    support: o.support,
    support_template: o.supportTemplate,
    skills: o.skills,
    formation_mode: o.formationMode,
    formation_id: o.formationId,
    formation_fallback_auto: o.formationFallbackAuto,
    formation_fallback_builtin: o.formationFallbackBuiltin,
    quest_title: questTitle,
  };
}

function hit(ctx: FlowContext, name: string, threshold: number, roi: Rect): Hit | null {
  return ctx.match(name, threshold, roi);
}

function tapHit(ctx: FlowContext, name: string, threshold: number, roi: Rect): boolean {
  const h = ctx.match(name, threshold, roi);
  if (!h) return false;
  ctx.tapHit(h);
  return true;
}

function intersectRect(a: Rect, b: Rect): Rect | null {
  const x0 = Math.max(a.x, b.x);
  const y0 = Math.max(a.y, b.y);
  const x1 = Math.min(a.x + a.w, b.x + b.w);
  const y1 = Math.min(a.y + a.h, b.y + b.h);
  if (x1 <= x0 || y1 <= y0) return null;
  return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
}

function swipeRect(ctx: FlowContext, roi: Rect, fromRatio: number, toRatio: number, ms: number, holdMs: number): void {
  const x = (roi.x + roi.w / 2) / 1280;
  const y1 = (roi.y + roi.h * fromRatio) / 720;
  const y2 = (roi.y + roi.h * toRatio) / 720;
  ctx.swipe(x, y1, x, y2, ms, holdMs);
}

function isListPage(ctx: FlowContext): boolean {
  return hit(ctx, "rankup/page_title", TH.pageTitle, ROI.listTitle) !== null;
}

function isGatePage(ctx: FlowContext): boolean {
  return hit(ctx, "chaldea_gate/标题-迦勒底之门", TH.gateTitle, ROI.gateTitle) !== null;
}

function isMainInterface(ctx: FlowContext): boolean {
  return hit(ctx, "menu", TH.menu, ROI.mainMenu) !== null || hit(ctx, "menu_cn", TH.menu, ROI.mainMenu) !== null;
}

function isSupportSelect(ctx: FlowContext): boolean {
  return hit(ctx, "support/header_select", TH.support, ROI.supportHeader) !== null;
}

function isFormationConfirm(ctx: FlowContext): boolean {
  return hit(ctx, "battlebegin", TH.formation, ROI.formationBegin) !== null;
}

function isBattleScreen(ctx: FlowContext): boolean {
  if (hit(ctx, "attack", TH.battle, ROI.turnAttack) !== null) return true;
  const colors = ["arts", "quick", "buster"];
  for (let i = 0; i < 5; i++) {
    const x = 80 + 257 * i;
    const roi = { x, y: 537, w: 51, h: 44 };
    if (ctx.matchAny(colors, TH.cardColor, roi) !== null) return true;
  }
  return false;
}

function isNonSettlePage(ctx: FlowContext): boolean {
  return (
    isListPage(ctx) ||
    isGatePage(ctx) ||
    isMainInterface(ctx) ||
    isSupportSelect(ctx) ||
    isFormationConfirm(ctx) ||
    isBattleScreen(ctx)
  );
}

/// 结算/奖励全屏横幅的强标题证据（阈值拒绝列表/助战页误命中）。
function hasSettleTitle(ctx: FlowContext): boolean {
  if (hit(ctx, "settle/result_title_text", TH.resultTitle, ROI.resultTitle)) return true;
  if (hit(ctx, "settle/loot_title", TH.loot, ROI.lootTitle)) return true;
  if (hit(ctx, "settle/continue_title", TH.settleTitle, ROI.continueTitle)) return true;
  // 标题模板实拍正样本 <=0.004、非结算负样本最低 0.023（旧 0.06/0.10 会在战斗帧误判结算），收紧到 0.02。
  if (hit(ctx, "settle/quest_done_title", 0.02, ROI.rewardTitleLeft)) return true;
  if (hit(ctx, "settle/reward_got_title", 0.02, ROI.rewardTitleRight)) return true;
  if (hit(ctx, "settle/skill_power_up_title", TH.skillPowerTitle, ROI.skillPowerTitle)) return true;
  if (hit(ctx, "settle/bond_level_up_title", 0.02, ROI.upTitle)) return true;
  if (hit(ctx, "settle/level_up_title", 0.02, ROI.upTitle)) return true;
  return false;
}

/// 底部「请点击游戏界面」：列表/助战/编队等页面上的青色描边提示文案会误命中，
/// 必须排除已识别页面（与 Zig hasTapHint 同口径）。
function hasSettleTapHint(ctx: FlowContext): boolean {
  if (isNonSettlePage(ctx)) return false;
  // 「请点击游戏界面」固定出现在底部居中（x=642，y=649~674）；窄 ROI 排除白屏/公告/地图同色块误命中。
  return hit(ctx, "settle/tap_hint_core", TH.settleHint, { x: 489, y: 600, w: 306, h: 110 }) !== null;
}

function isSettleLike(ctx: FlowContext): boolean {
  if (hasSettleTapHint(ctx)) return true;
  if (isNonSettlePage(ctx)) return false;
  return hasSettleTitle(ctx);
}

function detectScreen(ctx: FlowContext): string {
  // 先判强特征页面：列表标题 / 助战页头 / 编队开战按钮 / 主界面菜单。
  // 结算标题模板在助战页等背景上可能有 0.10~0.16 的误匹配，不能抢先于它们。
  if (isListPage(ctx)) return "list";
  if (isGatePage(ctx)) return "gate";
  if (isMainInterface(ctx)) return "main";
  if (isSupportSelect(ctx)) return "support";
  if (isFormationConfirm(ctx)) return "formation";
  if (isBattleScreen(ctx)) return "battle";
  if (isSettleLike(ctx)) return "settle";
  return "unknown";
}

function findBack(ctx: FlowContext): Hit | null {
  return (
    hit(ctx, "后退按钮", TH.back, ROI.back) ||
    hit(ctx, "support/back_text", TH.backText, ROI.back) ||
    hit(ctx, "enhance/detail_close", TH.close, ROI.back)
  );
}

function findTopRightClose(ctx: FlowContext): Hit | null {
  return (
    hit(ctx, "lottery/draw100_help_close_cn", TH.close, ROI.topClose) ||
    hit(ctx, "cross", TH.closeText, ROI.topClose)
  );
}

function findCenterClose(ctx: FlowContext): Hit | null {
  return (
    hit(ctx, "enhance/close_btn", TH.close, ROI.centerClose) ||
    hit(ctx, "settle/continue_close", TH.close, ROI.centerClose) ||
    hit(ctx, "popup/close_text", TH.closeText, ROI.popupWide) ||
    hit(ctx, "popup/exit_text", TH.closeText, ROI.popupWide) ||
    hit(ctx, "popup/cancel_text2", TH.closeText, ROI.popupWide)
  );
}

function tapConfirmYes(ctx: FlowContext): boolean {
  return tapHit(ctx, "battle/是", TH.confirmYes, ROI.confirmYes);
}

function dismissNavDialogs(ctx: FlowContext): boolean {
  let acted = false;
  for (let i = 0; i < 6; i++) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    ctx.refresh();
    // 状态弹窗（从者「状态数值·状态变化」/ 敌方「状态变化详细」）：cross 预检 + 标题 OCR 确认后点叉号，
    // 与 Zig findEnemyStatusClose 同口径；关闭后重新识别画面（战斗中则接管战斗）。
    const stCross = ctx.match("cross", TH.close, { x: 970, y: 30, w: 180, h: 120 });
    if (stCross) {
      // ctx.ocr 是单行 rec-only：必须给单行标题区域（从者弹窗顶部页签 / 敌方弹窗标题行），
      // 不能整块多行 ROI（会对多行区域只输出乱码数字）。
      let tabText = "";
      let enemyTitle = "";
      try {
        tabText = ctx.ocr({ x: 220, y: 42, w: 450, h: 55 });
        enemyTitle = ctx.ocr({ x: 300, y: 150, w: 680, h: 60 });
      } catch (e) {
        ctx.log("warn", "状态弹窗标题 OCR 失败: " + String(e));
      }
      if (tabText.includes("状态数值") || tabText.includes("状态变化") || enemyTitle.includes("状态变化")) {
        ctx.log("warn", "检测到状态弹窗（状态变化/状态数值），点击右上角叉号关闭");
        ctx.tapHit(stCross);
        ctx.sleep(320);
        acted = true;
        continue;
      }
    }
    const yes = ctx.match("battle/是", TH.confirmYes, ROI.confirmYes);
    if (yes) {
      ctx.tapHit(yes);
      ctx.sleep(420);
      acted = true;
      continue;
    }
    const close = findCenterClose(ctx);
    if (close) {
      ctx.tapHit(close);
      ctx.sleep(350);
      acted = true;
      continue;
    }
    const top = findTopRightClose(ctx);
    if (top) {
      ctx.tapHit(top);
      ctx.sleep(350);
      acted = true;
      continue;
    }
    break;
  }
  return acted;
}

function getLayout(ctx: FlowContext): number[] {
  const ys: number[] = [];
  for (const a of ctx.matchAll("rankup/row_anchor", TH.rowAnchor, ROI.listAnchors, 16)) ys.push(Math.round(a.y));
  for (const l of ctx.matchAll("rankup/locked_anchor", TH.lockedAnchor, ROI.listAnchors, 16)) ys.push(Math.round(l.y));
  ys.sort((a, b) => a - b);
  return ys;
}

function sameLayout(a: number[], b: number[]): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    if (Math.abs(a[i] - b[i]) > 2) return false;
  }
  return true;
}

function scanList(ctx: FlowContext): { rows: RowHit[]; layout: number[] } {
  const anchors = ctx.matchAll("rankup/row_anchor", TH.rowAnchor, ROI.listAnchors, 16);
  const locked = ctx.matchAll("rankup/locked_anchor", TH.lockedAnchor, ROI.listAnchors, 16);
  const rows: RowHit[] = [];
  for (const a of anchors) {
    const row: Rect = {
      x: a.x + ROW_FROM_ANCHOR.dx,
      y: a.y + ROW_FROM_ANCHOR.dy,
      w: ROW_FROM_ANCHOR.w,
      h: ROW_FROM_ANCHOR.h,
    };
    // 整卡发灰判定：整片发灰的卡片不能进入（不论标题文字），用信息区亮度直接排除。
    const bodyRoi: Rect = {
      x: row.x + ROW_CARD_BODY.dx,
      y: row.y + ROW_CARD_BODY.dy,
      w: ROW_CARD_BODY.w,
      h: ROW_CARD_BODY.h,
    };
    const safe = intersectRect(
      bodyRoi,
      { x: 0, y: 0, w: 1280, h: 720 },
    );
    if (!safe) continue;
    const st = ctx.imageStats(safe);
    if (st.medianVal < ACTIONABLE_MIN_MEDIAN_VAL) continue;
    if (st.meanLuma < ACTIONABLE_MIN_MEAN_LUMA) continue;
    // 任务进行度：最右箭头蓝色（高饱和）说明 3 格进度已打满，跳过；仍为灰色则还有未打进度。
    const progRoi = intersectRect(
      {
        x: row.x + ROW_PROGRESS_RIGHT.dx,
        y: row.y + ROW_PROGRESS_RIGHT.dy,
        w: ROW_PROGRESS_RIGHT.w,
        h: ROW_PROGRESS_RIGHT.h,
      },
      { x: 0, y: 0, w: 1280, h: 720 },
    );
    if (!progRoi) continue;
    const pst = ctx.imageStats(progRoi);
    if (pst.medianSat >= PROGRESS_DONE_MIN_MEDIAN_SAT) continue;
    rows.push({
      anchor: a,
      row,
      bodyVal: st.medianVal,
      bodyLuma: st.meanLuma,
      progressSat: pst.medianSat,
    });
  }
  rows.sort((u, v) => u.anchor.y - v.anchor.y);
  // 滚动签名：可挑战行锚点 + 锁定行标题锚点的纵向位置（避开图标/闪光动画，不能用整帧像素哈希）。
  const ys: number[] = [];
  for (const a of anchors) ys.push(Math.round(a.y));
  for (const l of locked) ys.push(Math.round(l.y));
  ys.sort((p, q) => p - q);
  return { rows, layout: ys };
}

function rowKey(rows: RowHit[]): string {
  if (rows.length === 0) return "empty";
  return rows
    .slice(0, 4)
    .map((r) => Math.round(r.anchor.x) + ":" + Math.round(r.anchor.y))
    .join("|");
}

function readQuestName(ctx: FlowContext, row: RowHit): string {
  const roi: Rect = {
    x: row.row.x + ROW_NAME_FROM_ROW.dx,
    y: row.row.y + ROW_NAME_FROM_ROW.dy,
    w: ROW_NAME_FROM_ROW.w,
    h: ROW_NAME_FROM_ROW.h,
  };
  const safe = intersectRect(roi, { x: 0, y: 0, w: 1280, h: 720 });
  if (!safe) return "";
  try {
    const text = ctx.ocr(safe);
    return (text || "").replace(/\s+/g, " ").trim();
  } catch (e) {
    ctx.log("warn", "行名称 OCR 失败（不阻塞）：" + String(e));
    return "";
  }
}

function ensureTop(ctx: FlowContext): void {
  ctx.log("info", "强化任务列表：回顶复位");
  const res = scrollToTop(ctx, {
    shouldContinue: () => isGatePage(ctx) || isListPage(ctx),
  });
  if (res === "reached" || res === "left_page") return;

  // 兜底：无滑块或拖动未到位时，沿用列表内容滑动 + 行锚点布局签名双帧稳定判定。
  let stable = 0;
  let prev: number[] | null = getLayout(ctx);
  for (let i = 0; i < 64; i++) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    swipeRect(ctx, ROI.listContent, 0.12, 0.86, 200, 40);
    ctx.sleep(500);
    ctx.refresh();
    if (!isGatePage(ctx) && !isListPage(ctx)) return;
    if (isScrollbarAtTop(ctx)) return;
    const cur = getLayout(ctx);
    if (sameLayout(prev, cur)) {
      stable += 1;
      if (stable >= 2) break;
    } else {
      stable = 0;
    }
    prev = cur;
  }
}

function swipeListDown(ctx: FlowContext): void {
  swipeRect(ctx, ROI.listContent, 0.86, 0.12, 200, 40);
}

async function waitDeparture(ctx: FlowContext, timeoutMs: number): Promise<string> {
  const deadline = Date.now() + timeoutMs;
  let stillList = 0;
  while (Date.now() < deadline) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    ctx.refresh();
    if (tapHit(ctx, "battle/开始", TH.startConfirm, ROI.startConfirm)) {
      ctx.sleep(900);
      continue;
    }
    if (hit(ctx, "apempty", TH.apEmpty, ROI.apEmpty)) return "apempty";
    if (isSupportSelect(ctx)) return "support";
    if (isFormationConfirm(ctx)) return "formation";
    if (isBattleScreen(ctx)) return "battle";
    if (isSettleLike(ctx)) return "settle";
    if (isListPage(ctx)) {
      stillList += 1;
      if (stillList >= 8) throw new Error("点击强化任务后仍停留在列表，无法确认进入关卡");
    } else {
      stillList = 0;
    }
    ctx.sleep(250);
  }
  throw new Error("点击强化任务后等待进入战斗超时");
}

async function settleUntilList(ctx: FlowContext, timeoutMs: number): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  let idle = 0;
  let titleOnlyTicks = 0;
  while (Date.now() < deadline) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    ctx.refresh();

    // 已回到强化任务列表（非结算页）→ 结束结算接管。
    if (isListPage(ctx)) {
      ctx.log("info", "结算完成，已确认回到强化任务列表");
      return;
    }
    // 结算过程中若识别到助战/编队/战斗/迦门/主界面，说明状态异常，fail-closed 保留现场。
    const s = detectScreen(ctx);
    if (s === "support" || s === "formation" || s === "battle" || s === "gate" || s === "main") {
      throw new Error("战后结算过程中出现非结算界面: " + s + "（fail-closed 保留现场）");
    }

    // 0) 强化任务奖励插页（技能获得强化等）优先推进：
    //    settle/dialog_close 在该插页 ROI 内实测 0.1546，紧贴 0.15 阈值，
    //    动画帧抖动会误命中并点在技能面板上吞掉推进（90s 超时卡死的根因之一）。
    //    先用专用标题模板确认插页，再走底部提示推进，绕开通用关闭分支。
    const rewardBanner = hit(ctx, "settle/skill_power_up_title", TH.skillPowerTitle, ROI.skillPowerTitle);
    if (rewardBanner) {
      const hint = hit(ctx, "settle/tap_hint_core", TH.settleHint, ROI.tapHint);
      if (hint) {
        ctx.tapHit(hint);
        ctx.sleep(220);
        idle = 0;
        continue;
      }
      // 提示暂未出现时，用已识别标题推进（仍有模板识别证据，不写死坐标）。
      ctx.tapHit(rewardBanner);
      ctx.sleep(260);
      idle = 0;
      continue;
    }

    // 1) 连续出击对话框 -> 关闭（不连续）
    if (hit(ctx, "settle/continue_title", TH.settleTitle, ROI.continueTitle)) {
      if (tapHit(ctx, "settle/continue_close", TH.settleTitle, ROI.continueClose)) {
        ctx.sleep(180);
        continue;
      }
    }
    // 2) 好友申请弹窗 -> 结束
    if (tapHit(ctx, "popup/friend_end_text", TH.settleHint, ROI.friendEnd)) {
      ctx.sleep(180);
      continue;
    }
    // 3) 战利品/奖励详情弹窗 -> 关闭
    if (tapHit(ctx, "settle/dialog_close", TH.dialogClose, ROI.dialogClose)) {
      ctx.sleep(150);
      continue;
    }
    // 4) 底部「请点击游戏界面」提示（已排除列表/助战/编队等页面，避免误点）
    if (hasSettleTapHint(ctx)) {
      if (tapHit(ctx, "settle/tap_hint_core", TH.settleHint, ROI.tapHint)) {
        ctx.sleep(160);
        continue;
      }
    }
    // 5) 战利品页 -> 下一步
    if (hit(ctx, "settle/loot_title", TH.loot, ROI.lootTitle)) {
      if (
        tapHit(ctx, "settle/next_step_text", TH.settleHint, ROI.nextStep) ||
        tapHit(ctx, "settle/next_step_text2", TH.settleHint, ROI.nextStep) ||
        tapHit(ctx, "settle/next_step", TH.nextStep, ROI.nextStep)
      ) {
        ctx.sleep(180);
        continue;
      }
    }
    // 6) 牵绊/等级提升横幅（立绘可能遮挡底部提示时兜底）
    const up =
      hit(ctx, "settle/bond_level_up_title", TH.settleUp, ROI.upTitle) ||
      hit(ctx, "settle/level_up_title", TH.settleUp, ROI.upTitle);
    if (up) {
      titleOnlyTicks += 1;
      if (titleOnlyTicks >= 4) {
        ctx.tapHit(up);
        titleOnlyTicks = 0;
        ctx.sleep(250);
        continue;
      }
    }
    // 7) 任务完成/获得报酬/战斗结果标题：先等 tap_hint；若长时间只有标题则点标题推进
    const title =
      hit(ctx, "settle/result_title_text", TH.resultTitle, ROI.resultTitle) ||
      hit(ctx, "settle/quest_done_title", TH.rewardTitle, ROI.rewardTitleLeft) ||
      hit(ctx, "settle/reward_got_title", TH.rewardTitle, ROI.rewardTitleRight);
    if (title) {
      titleOnlyTicks += 1;
      if (titleOnlyTicks >= 8) {
        ctx.tapHit(title);
        titleOnlyTicks = 0;
        ctx.sleep(350);
        continue;
      }
    } else if (!up) {
      titleOnlyTicks = 0;
    }
    // 8) 通用关闭/确认弹窗（含强化关卡开放/从者资料更新等提示）
    const close =
      hit(ctx, "enhance/close_btn", TH.close, ROI.centerClose) ||
      hit(ctx, "popup/close_text", TH.closeText, ROI.popupWide) ||
      hit(ctx, "popup/exit_text", TH.closeText, ROI.popupWide) ||
      hit(ctx, "popup/cancel_text2", TH.closeText, ROI.popupWide) ||
      hit(ctx, "enhance/close_btn", TH.close, ROI.leftClose) ||
      hit(ctx, "popup/close_text", TH.closeText, ROI.leftClose) ||
      hit(ctx, "popup/confirm_text2", TH.settleHint, ROI.popupBtnRow);
    if (close) {
      ctx.tapHit(close);
      ctx.sleep(300);
      continue;
    }
    const yes = hit(ctx, "battle/是", TH.confirmYes, ROI.confirmYes);
    if (yes) {
      ctx.tapHit(yes);
      ctx.sleep(350);
      continue;
    }
    // 暗/白过场帧不累计空转，但必须在所有识别分支之后判断：
    // 战利品页的半透明黑色遮罩整体偏暗（实测 meanLuma<60），若先跳过就永远点不到「下一步」。
    // 只有既无结算标题也无底部提示时才当作过场；深蓝转场帧 meanLuma~34 也在此跳过。
    const frameStats = ctx.imageStats({ x: 80, y: 80, w: 1120, h: 560 });
    if (!hasSettleTitle(ctx) && !hasSettleTapHint(ctx) && (frameStats.meanLuma < 60 || frameStats.meanLuma > 246)) {
      ctx.sleep(250);
      continue;
    }
    // 已识别为结算页（如「任务完成/获得报酬」圣晶石动画）时只等可点提示出现，
    // 不累计空转；该动画实测 >14s，外层 90s 截止时间负责兜底。
    if (s !== "settle") {
      idle += 1;
      if (idle % 32 === 0) {
        ctx.log("warn", "结算等待 " + idle + " 轮无可推进证据，当前画面=" + s);
      }
      if (idle >= 160) {
        ctx.log("warn", "结算连续 160 轮无可推进证据，当前画面=" + s + "（fail-closed 保留现场）");
        throw new Error("战后结算停滞：连续 160 轮未找到可推进的结算证据");
      }
    }
    ctx.sleep(280);
  }
  throw new Error("战后结算超时，未确认返回强化任务列表");
}

async function enterGateFromMain(ctx: FlowContext): Promise<string> {
  ctx.log("info", "导航：主界面 -> 迦勒底之门");
  for (let i = 0; i < 18; i++) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    ctx.refresh();
    const s = detectScreen(ctx);
    if (s === "gate" || s === "list") return s;
    if (s !== "main") return s;
    const tab = ctx.match("chaldea_gate/主界面页签-迦勒底之门", TH.gateTab, ROI.gateTabArea);
    if (tab) {
      ctx.tapHit(tab);
      ctx.sleep(1100);
      continue;
    }
    // 主界面页签可能需滚动查找：先把页签区滚到顶，再向下逐屏找
    if (i < 2) {
      swipeRect(ctx, ROI.gateTabArea, 0.30, 0.70, 350, 90);
    } else {
      swipeRect(ctx, ROI.gateTabArea, 0.72, 0.30, 350, 90);
    }
    ctx.sleep(650);
  }
  throw new Error("未能从主界面进入迦勒底之门");
}

async function enterRankupFromGate(ctx: FlowContext): Promise<string> {
  ctx.log("info", "导航：迦勒底之门 -> 强化任务");
  for (let i = 0; i < 16; i++) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    ctx.refresh();
    const s = detectScreen(ctx);
    if (s === "list") return "list";
    if (s !== "gate") return s;
    const entry = ctx.match("rankup/gate_entry", TH.gateEntry, ROI.gateArea);
    if (entry) {
      ctx.tapHit(entry);
      ctx.sleep(1100);
      continue;
    }
    swipeRect(ctx, ROI.gateArea, 0.72, 0.28, 400, 100);
    ctx.sleep(750);
  }
  throw new Error("迦勒底之门未识别到「强化任务」入口");
}

async function ensureRankupList(ctx: FlowContext): Promise<string> {
  const deadline = Date.now() + 45000;
  let unknownTicks = 0;
  while (Date.now() < deadline) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    ctx.refresh();
    const s = detectScreen(ctx);
    if (s === "list") return "list";
    if (s === "support" || s === "formation" || s === "battle" || s === "settle") return s;
    if (s === "gate") {
      const after = await enterRankupFromGate(ctx);
      if (after === "list") return "list";
      if (after === "support" || after === "formation" || after === "battle" || after === "settle") return after;
      continue;
    }
    if (s === "main") {
      const after = await enterGateFromMain(ctx);
      if (after === "list") return "list";
      if (after === "gate") {
        const after2 = await enterRankupFromGate(ctx);
        if (after2 === "list") return "list";
        if (after2 === "support" || after2 === "formation" || after2 === "battle" || after2 === "settle") return after2;
        continue;
      }
      if (after === "support" || after === "formation" || after === "battle" || after === "settle") return after;
      continue;
    }
    if (dismissNavDialogs(ctx)) {
      unknownTicks = 0;
      continue;
    }
    const back = findBack(ctx);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(700);
      unknownTicks = 0;
      continue;
    }
    unknownTicks += 1;
    if (unknownTicks > 30) {
      throw new Error("当前界面无法识别，未能进入强化任务列表（fail-closed 保留现场）");
    }
    ctx.sleep(400);
  }
  throw new Error("进入强化任务列表超时");
}

async function runBattleAndSettle(ctx: FlowContext, opts: Opts, questTitle: string): Promise<void> {
  const args = buildBattleArgs(opts, questTitle);
  ctx.log("info", "调用 Zig 编队战斗" + (questTitle ? "：" + questTitle : ""));
  ctx.runNative("fgo.rankup-battle", JSON.stringify(args));
  ctx.log("info", "Zig 战斗结束，TS 接管战后结算");
  await settleUntilList(ctx, Math.max(90000, opts.settleMs + 30000));
}

export default {
  async run(ctx: FlowContext): Promise<void> {
    const opts = readOpts(ctx);
    ctx.log(
      "info",
      "强化任务（TS）启动 runId=" + ctx.runId +
        " limit=" + opts.maxChallenges +
        " strategy=" + opts.strategy +
        " profile=" + opts.battleProfile,
    );

    let completed = 0;
    const limitReached = (): boolean => opts.maxChallenges > 0 && completed >= opts.maxChallenges;

    // 启动画面判定：已选关卡（助战/编队/战斗/结算）直接接管；否则导航到强化任务列表。
    if (ctx.cancelled()) throw new Error("flow cancelled");
    ctx.refresh();
    let screen = detectScreen(ctx);
    ctx.log("info", "启动画面识别: " + screen);

    if (screen === "support" || screen === "formation" || screen === "battle") {
      ctx.log("info", "检测到已选强化任务，接管当前关卡编队战斗");
      await runBattleAndSettle(ctx, opts, "");
      completed += 1;
      ctx.log("info", "已接管并完成 1 个小关");
    } else if (screen === "settle") {
      ctx.log("info", "检测到强化任务结算界面，接管结算");
      await settleUntilList(ctx, Math.max(90000, opts.settleMs + 30000));
      completed += 1;
      ctx.log("info", "已接管结算并计 1 个小关");
    }

    if (!limitReached()) {
      const reached = await ensureRankupList(ctx);
      if (reached === "support" || reached === "formation" || reached === "battle") {
        ctx.log("info", "导航期间进入已选关卡，接管当前关卡");
        await runBattleAndSettle(ctx, opts, "");
        completed += 1;
      } else if (reached === "settle") {
        await settleUntilList(ctx, Math.max(90000, opts.settleMs + 30000));
        completed += 1;
      }
    }

    if (!limitReached()) {
      ensureTop(ctx);
      ctx.log("info", "开始扫描强化任务列表");
      let stableKey = "";
      let stableCount = 0;
      let clickedInPass = false;
      let stalledSwipes = 0;
      let pendingLayout: number[] | null = null;

      while (!ctx.cancelled() && !limitReached()) {
        ctx.refresh();
        if (!isListPage(ctx)) {
          // 列表上出现弹窗/意外界面：先按结算/清理，再复核；仍非列表则 fail-closed
          if (dismissNavDialogs(ctx)) {
            stableKey = "";
            stableCount = 0;
            pendingLayout = null;
            continue;
          }
          const s = detectScreen(ctx);
          if (s === "support" || s === "formation" || s === "battle") {
            ctx.log("warn", "列表循环中意外进入关卡画面，接管当前关卡");
            await runBattleAndSettle(ctx, opts, "");
            completed += 1;
            clickedInPass = true;
            stableKey = "";
            stableCount = 0;
            stalledSwipes = 0;
            pendingLayout = null;
            if (!limitReached()) ensureTop(ctx);
            continue;
          }
          ctx.fail("当前已离开强化任务列表，无法继续选关（fail-closed 保留现场）");
        }

        const scan = scanList(ctx);
        // 上一轮发出的翻页手势本轮结算：用行锚点纵向位置签名判断列表是否移动。
        if (pendingLayout !== null) {
          if (sameLayout(pendingLayout, scan.layout)) stalledSwipes += 1;
          else stalledSwipes = 0;
          pendingLayout = null;
          if (stalledSwipes >= 2) {
            if (clickedInPass) {
              ctx.log("info", "列表已到底，回顶复扫确认是否还有未打满进度的强化任务");
              ensureTop(ctx);
              clickedInPass = false;
              stalledSwipes = 0;
              stableKey = "";
              stableCount = 0;
              continue;
            }
            ctx.log("info", "已扫描强化任务列表，没有仍有未完成进度的可挑战关卡");
            break;
          }
        }

        const rows = scan.rows;
        if (rows.length > 0) {
          const key = rowKey(rows);
          if (key === stableKey) stableCount += 1;
          else {
            stableKey = key;
            stableCount = 1;
          }
          if (stableCount < 2) {
            ctx.sleep(220);
            continue;
          }

          const row = rows[0];
          const questName = readQuestName(ctx, row);
          ctx.log(
            "info",
            "选择强化任务 #" + (completed + 1) + "：" + (questName || "(名称未识别)") +
              " anchor=(" + row.anchor.x + "," + row.anchor.y + ") 整卡亮度=" +
              row.bodyLuma.toFixed(0) + "/" + row.bodyVal.toFixed(0) +
              " 进度饱和度=" + row.progressSat.toFixed(0),
          );
          ctx.tapHit(row.anchor);
          const next = await waitDeparture(ctx, Math.min(opts.timeoutMs, 45000));
          ctx.log("info", "已进入关卡准备阶段: " + next);
          if (next === "settle") {
            await settleUntilList(ctx, Math.max(90000, opts.settleMs + 30000));
          } else {
            await runBattleAndSettle(ctx, opts, questName);
          }
          completed += 1;
          clickedInPass = true;
          stalledSwipes = 0;
          stableKey = "";
          stableCount = 0;
          pendingLayout = null;
          ctx.log(
            "info",
            "已完成 " + completed + " 个小关" +
              (opts.maxChallenges > 0 ? "/" + opts.maxChallenges : "") +
              "，已回到强化任务列表",
          );
          if (!limitReached()) ensureTop(ctx);
          continue;
        }

        // 当前屏没有可挑战行：向下翻页，下轮用行位置签名判断是否到底。
        stableKey = "";
        stableCount = 0;
        pendingLayout = scan.layout;
        swipeListDown(ctx);
        ctx.sleep(500);
      }
    }

    if (ctx.cancelled()) {
      ctx.log("warn", "强化任务流程已取消");
      return;
    }
    ctx.log(
      "info",
      "强化任务（TS）结束：完成 " + completed + " 个小关" +
        (opts.maxChallenges > 0 && completed >= opts.maxChallenges ? "（达到次数上限）" : ""),
    );
  },
};
