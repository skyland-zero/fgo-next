import type { FlowContext, Hit, Rect } from "../../types/fgo";
import { swipePoints } from "./list_nav";
import { dismissSafePopups } from "./popup";
import { findScrollbarThumb, isScrollbarAtBottom, scrollToTop } from "./scrollbar";
import { handleNetworkError, isMainInterface, returnToMain } from "./screen";
import { advanceSettlement } from "./settle";
import { runQuestBattleTS } from "./quest_prep";

// FGO 通用冠位戴冠战（纯 TS 编排，独立可运行 & 可被 daily_routine 调度）。
// 进本流程参考 MaaFgo `assets/resource/base/pipeline/冠位戴冠战.json`（AGPL-3.0）
// 及 fgo-davinci-workshop `docs/grand-battle-auto-strategy.md`（MIT）：
//   主界面左下读罐数 X/9 → 右侧滚动找冠位入口 → 切换目标职阶 → 检出「未开放」即安全跳过 →
//   点「挑战」→ 精确匹配首选(100★★★ / Ⅶ)或次选(100★★ / Ⅵ)钻研战蓝卡（严禁盲点底部冠位认定战红卡！）→
//   检出概念礼装超上限即停机 → 核验风暴罐消耗(0/1)与策略准入 → 交 fgo.quest-battle → 结算。
//
// 安全红线：
//   - 消耗 0 vs 1 一律走静态模板 + 弹窗 OCR 核验；读不清返回 "unknown"，保守视为消耗 1（绝不误判为免罐期）。
//   - 绝不盲点列表最底部（实机底部是 5 AP 红色「冠位认定战」，不是钻研战）。
//   - 默认 apples=0（不吃苹果、绝不碰圣晶石）；默认 stopOnDefeat=true（单次失败即熔断）。

export const GRAND_CLASSES = [
  "saber",
  "archer",
  "lancer",
  "rider",
  "caster",
  "assassin",
  "berserker",
  "ex1",
  "ex2",
] as const;

export type GrandClass = (typeof GRAND_CLASSES)[number];

/** 刷取档位：primary=首选(100★★★/Ⅶ)，secondary=次选(100★★/Ⅵ)；保留旧别名 100*** / 100**。 */
export const GRAND_DIFFICULTIES = ["primary", "secondary", "100***", "100**", "last"] as const;
export type GrandDifficulty = (typeof GRAND_DIFFICULTIES)[number];

export const GRAND_VARIANTS = ["auto", "water", "wind", "fire", "earth"] as const;
export type GrandVariant = (typeof GRAND_VARIANTS)[number];

/** 战斗节奏开关：speed=全程速刷，balanced=T1爆发T2+稳健（默认），safe=全程稳过保命。 */
export const GRAND_TEMPOS = ["balanced", "speed", "safe"] as const;
export type GrandTempo = (typeof GRAND_TEMPOS)[number];

export interface GrandDifficultyProfile {
  readonly tier: "primary" | "secondary";
  readonly label: string;
  readonly levelTag: string;
  readonly romanTag: string;
  readonly ap: number;
  readonly estimatedBondBase: string;
  readonly estimatedQpRange: string;
  readonly dropsSummary: string;
  readonly whenToPick: string;
}

/** 首选/次选档位收益与说明（UI 选项文案与运行日志共用单一事实源）。 */
export const GRAND_DIFFICULTY_PROFILES: Record<"primary" | "secondary", GrandDifficultyProfile> = {
  primary: {
    tier: "primary",
    label: "首选 · 100★★★（Ⅶ）",
    levelTag: "100★★★",
    romanTag: "Ⅶ",
    ap: 40,
    estimatedBondBase: "~4,748（8加成上限更高）",
    estimatedQpRange: "~340~430 万",
    dropsSummary: "星冠结晶最多（约 44 个/局量级）、金银铜素材与遗灵箱掉率最高",
    whenToPick: "默认首选；只要编队或高配冠位助战能稳定 1~3T 通关就刷这一档",
  },
  secondary: {
    tier: "secondary",
    label: "次选 · 100★★（Ⅵ）",
    levelTag: "100★★",
    romanTag: "Ⅵ",
    ap: 40,
    estimatedBondBase: "略低于 100★★★（仍享冠位 3 礼装位）",
    estimatedQpRange: "略低于 100★★★",
    dropsSummary: "同样掉落星冠结晶与素材，但敌方血量与机制压力显著更低",
    whenToPick: "100★★★ 翻车率偏高，或想用更宽松配置稳定 1~2T 提速时选择",
  },
};

export function normalizeGrandDifficulty(diff: GrandDifficulty): "primary" | "secondary" {
  if (diff === "secondary" || diff === "100**") return "secondary";
  return "primary";
}

export type GrandPodPolicy = "any" | "zero_only" | "min_pods";
export type GrandPodCost = "zero" | "one" | "unknown";

// 2026-12-19 MuMu 国服实机采模与 MIT 参考 fixture（见 games/fgo/templates/README.md）。
export const GRAND_TMPL = {
  /** 主界面右侧「冠位戴冠战」入口卡片。 */
  entry: "grand/entry",
  /** 冠位戴冠战主页标题。 */
  pageTitle: "grand/page_title",
  /** 冠位职阶页上下切换箭头。 */
  classUp: "grand/class_up",
  classDown: "grand/class_down",
  /** 9 职阶标识模板：grand/class_<class>（已全齐）。 */
  classIcon: (cls: GrandClass) => `grand/class_${cls}`,
  /** 「挑战」按钮（红）与「未开放」按钮（暗灰）。 */
  challengeBtn: "grand/challenge_btn",
  lockedBtn: "grand/locked_btn",
  /** 「无消耗」免风暴罐标识（出现在挑战按钮与职阶卡片下方）。 */
  podZeroBanner: "grand/pod_zero_banner",
  /** 钻研战卡片右上难度标：100★★★（首选） / 100★★（次选）。 */
  diff100_3: "grand/diff_100_3",
  diff100_2: "grand/diff_100_2",
  /** 钻研战卡片上「风暴罐 0」图标数字。 */
  podCostZero: "grand/pod_cost_zero",
  /** 确认出击弹窗内左侧「取消」与右侧「任务开始」按钮。 */
  popupCancel: "grand/popup_cancel",
  popupEnter: "grand/popup_enter",
  /** 「概念礼装数已超上限。」弹窗标题。 */
  ceFullTitle: "grand/ce_full_title",
  /** 风暴罐持有量 HUD 图标（主界面与钻研战列表左下角均显示 X/9）。 */
  podHudIcon: "grand/pod_hud_icon",
  /** 冠位戴冠战左上「返回」按钮（与通用后退按钮不同，实机得分差异 0.105）。 */
  backBtn: "grand/back_btn",
  /** 体力不足弹窗（「行动力恢复」：复用 tree/ 模板，实测正样本 <=0.00002 / 负样本 0.975）。 */
  apSaplingBtn: "tree/sapling_btn",
  apPanelClose: "tree/panel_close",
  /** 通用取消/关闭按钮。 */
  popupCancelText: "popup/cancel_text2",
  closeBtn: "enhance/close_btn",
} as const;

// 2026-12-19 MuMu 国服实机校准 ROI（1280x720 坐标）。
export const GRAND_ROI = {
  mainRightList: { x: 700, y: 80, w: 560, h: 580 } as Rect,
  backBtn: { x: 0, y: 0, w: 200, h: 90 } as Rect,
  pageTitle: { x: 940, y: 0, w: 340, h: 80 } as Rect,
  classIcon: { x: 30, y: 290, w: 150, h: 140 } as Rect,
  classArrows: { x: 140, y: 180, w: 160, h: 360 } as Rect,
  challengeBtn: { x: 900, y: 520, w: 230, h: 100 } as Rect,
  podZeroBanner: { x: 890, y: 580, w: 240, h: 55 } as Rect,
  diffCol: { x: 1110, y: 80, w: 100, h: 590 } as Rect,
  questList: { x: 700, y: 90, w: 560, h: 560 } as Rect,
  popup: { x: 260, y: 100, w: 760, h: 540 } as Rect,
  popupTitle: { x: 400, y: 120, w: 480, h: 100 } as Rect,
  popupEnter: { x: 680, y: 510, w: 320, h: 120 } as Rect,
  popupCancel: { x: 280, y: 500, w: 340, h: 140 } as Rect,
  ceClose: { x: 450, y: 480, w: 380, h: 200 } as Rect,
  apSaplingBtn: { x: 780, y: 570, w: 210, h: 100 } as Rect,
  apPanelClose: { x: 520, y: 580, w: 240, h: 80 } as Rect,
  /** 风暴罐持有量 HUD 图标（实机中心约 336,673，紧邻右侧 X/9）。 */
  podHud: { x: 300, y: 640, w: 100, h: 65 } as Rect,
  supportHeader: { x: 900, y: 0, w: 380, h: 95 } as Rect,
  swipeMainDownFrom: { x: 930, y: 500 },
  swipeMainDownTo: { x: 930, y: 140 },
  swipeQuestDownFrom: { x: 960, y: 520 },
  swipeQuestDownTo: { x: 960, y: 200 },
  swipeQuestUpFrom: { x: 960, y: 200 },
  swipeQuestUpTo: { x: 960, y: 520 },
} as const;

export const GRAND_TH = {
  entry: 0.03,
  back: 0.03,
  ui: 0.06,
  diff: 0.08,
  classIcon: 0.03,
  arrow: 0.03,
  podCost: 0.05,
} as const;

const VARIANT_CN: Record<Exclude<GrandVariant, "auto">, string> = {
  water: "水",
  wind: "风",
  fire: "火",
  earth: "土",
};

export interface GrandDuelOptions {
  readonly grandClass: GrandClass;
  readonly difficulty: GrandDifficulty;
  /** 仅 EX1(火/土) / EX2(风/水) 区分变体；auto 匹配任一目标档位钻研战蓝卡。 */
  readonly variant?: GrandVariant;
  /** 计划刷取次数（0 = 不限，直到罐子/AP/预算不够）。 */
  readonly runs: number;
  readonly podPolicy: GrandPodPolicy;
  /** podPolicy === "min_pods" 时要求当前持有罐数 >= minPods。 */
  readonly minPods: number;
  /** 至少保留多少个风暴罐不动（仅在非免罐期生效）。 */
  readonly reservePods: number;
  /** 只探测罐数和消耗 0/1，不进本战斗。 */
  readonly probeOnly?: boolean;
  /** 本次最多允许消耗的估算 AP（0 = 不设上限）。 */
  readonly maxApBudget?: number;
  /** 单场估算 AP（常态 40，用于预算扣减）。 */
  readonly estimatedApPerRun?: number;
  /** 项目内编队模式（"" 沿用记住队 / "specified" 指定编号 / "smart" / "auto" / "builtin"）。 */
  readonly formationMode?: string;
  /** 指定编队编号（如 "1".."10"）。 */
  readonly formationId?: string;
  readonly strategy?: string;
  /** 战斗节奏：balanced(默认) / speed(全程速刷) / safe(全程稳过)。 */
  readonly tempo?: GrandTempo;
  readonly plan?: string;
  readonly support?: string;
  readonly supportTemplate?: string;
  readonly maxTurn?: number;
  /** 苹果数量（默认 0，严禁乱吃；仅显式指定时透传）。 */
  readonly apples?: number;
  readonly appleKind?: number;
  readonly stopOnDefeat?: boolean;
  /** 可选复用已探测到的状态（避免调度器探测后重复进页）。 */
  readonly preProbed?: GrandProbeInfo;
}

export interface GrandProbeInfo {
  readonly ok: boolean;
  readonly podCost: GrandPodCost;
  readonly podCount: number | null;
  readonly selectedCardText?: string;
  readonly reason?: string;
}

export type GrandDuelOutcome =
  | "completed"
  | "probed"
  | "skipped_zero_pod"
  | "skipped_low_pod"
  | "skipped_budget"
  | "unavailable"
  | "failed_battle"
  | "failed";

export interface GrandDuelResult {
  readonly ok: boolean;
  readonly outcome: GrandDuelOutcome;
  readonly battlesDone: number;
  readonly estimatedApSpent: number;
  readonly podCost: GrandPodCost;
  readonly podCount: number | null;
  readonly reason?: string;
}

function isAtSupport(ctx: FlowContext): boolean {
  return ctx.match("support/header_select", 0.05, GRAND_ROI.supportHeader) !== null;
}

function parsePodCount(text: string): number | null {
  const s = text.replace(/\s+/g, "").replace(/[０-９]/g, (ch) =>
    String.fromCharCode(ch.charCodeAt(0) - 0xff10 + 48),
  );
  const slash = s.match(/(\d+)\s*\/\s*9/);
  if (slash) {
    const n = Number.parseInt(slash[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= 9) return n;
  }
  const fuzzy = s.match(/^(\d)[\/\\|lI1]9$/);
  if (fuzzy) {
    const n = Number.parseInt(fuzzy[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= 9) return n;
  }
  const plain = s.match(/^(\d)$/);
  if (plain) {
    const n = Number.parseInt(plain[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= 9) return n;
  }
  return null;
}

function readPodCount(ctx: FlowContext): number | null {
  const icon = ctx.match(GRAND_TMPL.podHudIcon, GRAND_TH.podCost, GRAND_ROI.podHud);
  if (!icon) return null;
  const roi: Rect = {
    x: Math.min(1260, Math.max(0, icon.x + Math.floor(icon.w / 2) - 1)),
    y: Math.max(0, icon.y - Math.floor(icon.h / 2)),
    w: 48,
    h: 28,
  };
  if (roi.x + roi.w > 1280) roi.w = 1280 - roi.x;
  if (roi.w <= 10) return null;
  const txt = ctx.ocr(roi);
  return parsePodCount(txt);
}

function parsePopupPodCost(ctx: FlowContext): GrandPodCost {
  const lines = ctx.ocrLines(GRAND_ROI.popup);
  for (const ln of lines) {
    const s = ln.text.replace(/\s+/g, "").replace(/[０-９]/g, (ch) =>
      String.fromCharCode(ch.charCodeAt(0) - 0xff10 + 48),
    );
    const m = s.match(/风暴罐消耗[:：]?(\d)/);
    if (m) {
      if (m[1] === "0") return "zero";
      if (m[1] === "1") return "one";
    }
  }
  return "unknown";
}

function isCeStorageFull(ctx: FlowContext): boolean {
  return ctx.match(GRAND_TMPL.ceFullTitle, GRAND_TH.ui, GRAND_ROI.popupTitle) !== null;
}

function closeCeFullPopup(ctx: FlowContext): void {
  const close = ctx.match(GRAND_TMPL.closeBtn, GRAND_TH.ui, GRAND_ROI.ceClose);
  if (close) {
    ctx.tapHit(close);
    ctx.sleep(600);
  }
}

function isApRecoveryOpen(ctx: FlowContext): boolean {
  return (
    ctx.match(GRAND_TMPL.apSaplingBtn, GRAND_TH.ui, GRAND_ROI.apSaplingBtn) !== null &&
    ctx.match(GRAND_TMPL.apPanelClose, GRAND_TH.ui, GRAND_ROI.apPanelClose) !== null
  );
}

function closeApRecoveryPopup(ctx: FlowContext): void {
  const close = ctx.match(GRAND_TMPL.apPanelClose, GRAND_TH.ui, GRAND_ROI.apPanelClose);
  if (close) {
    ctx.tapHit(close);
    ctx.sleep(600);
  }
}

function closeQuestPopup(ctx: FlowContext): void {
  const cancel =
    ctx.match(GRAND_TMPL.popupCancel, GRAND_TH.ui, GRAND_ROI.popupCancel) ||
    ctx.match(GRAND_TMPL.popupCancelText, 0.12, GRAND_ROI.popupCancel) ||
    ctx.match(GRAND_TMPL.closeBtn, GRAND_TH.ui, GRAND_ROI.ceClose);
  if (cancel) {
    ctx.tapHit(cancel);
    ctx.sleep(500);
  }
}

/** 实机：AP 不足时点卡片会弹出「当前AP不足，无法开始该关卡」确认框（取消 / 回复AP），
 *  不是正常的「取消 / 任务开始」弹窗，也不带树苗兑换面板模板；须识别后点取消，避免留弹窗或误点回复AP。 */
function isApInsufficientConfirm(ctx: FlowContext): boolean {
  if (ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter) !== null) return false;
  const cancel =
    ctx.match(GRAND_TMPL.popupCancel, GRAND_TH.ui, GRAND_ROI.popupCancel) ||
    ctx.match(GRAND_TMPL.popupCancelText, 0.12, GRAND_ROI.popupCancel);
  if (!cancel) return false;
  // ctx.ocr(大 ROI) 可能只返回单段；AP 不足文案跨行，必须用 ocrLines 汇总。
  const text = ctx
    .ocrLines(GRAND_ROI.popup)
    .map((ln) => ln.text)
    .join("")
    .replace(/\s+/g, "");
  return (
    text.indexOf("AP不足") >= 0 ||
    text.indexOf("无法开始") >= 0 ||
    text.indexOf("行动力不足") >= 0 ||
    text.indexOf("回复AP") >= 0
  );
}

/** 从冠位页面（含体力不足/礼装满/出击确认弹窗）安全退回主界面。 */
export function returnFromGrandToMain(ctx: FlowContext, maxSteps = 5): boolean {
  for (let i = 0; i < maxSteps && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (isApRecoveryOpen(ctx)) {
      closeApRecoveryPopup(ctx);
      continue;
    }
    if (isApInsufficientConfirm(ctx)) {
      closeQuestPopup(ctx);
      continue;
    }
    if (isCeStorageFull(ctx)) {
      closeCeFullPopup(ctx);
      continue;
    }
    if (ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter) !== null) {
      closeQuestPopup(ctx);
      continue;
    }
    const onGrand = ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null;
    if (!onGrand && isMainInterface(ctx)) return true;
    const back = ctx.match(GRAND_TMPL.backBtn, GRAND_TH.back, GRAND_ROI.backBtn);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(1100);
      continue;
    }
    return returnToMain(ctx, { maxSteps: 2 });
  }
  ctx.refresh();
  return (
    ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null &&
    isMainInterface(ctx)
  );
}

function isGrandSelectorReady(ctx: FlowContext): boolean {
  if (ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null) return false;
  return (
    ctx.match(GRAND_TMPL.challengeBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null ||
    ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null ||
    ctx.match(GRAND_TMPL.classUp, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null ||
    ctx.match(GRAND_TMPL.classDown, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null
  );
}

function isQuestListReady(ctx: FlowContext): boolean {
  if (ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null) return false;
  if (ctx.match(GRAND_TMPL.challengeBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null) return false;
  if (ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null) return false;
  if (ctx.match(GRAND_TMPL.classUp, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null) return false;
  if (ctx.match(GRAND_TMPL.classDown, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null) return false;
  return (
    ctx.match(GRAND_TMPL.podHudIcon, GRAND_TH.podCost, GRAND_ROI.podHud) !== null ||
    findScrollbarThumb(ctx) !== null
  );
}

function findGrandEntryFromMain(ctx: FlowContext): { entered: boolean; podCount: number | null } {
  ctx.refresh();
  if (isCeStorageFull(ctx)) {
    closeCeFullPopup(ctx);
    ctx.refresh();
  }
  const onGrandPage = ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null;
  if (onGrandPage && isGrandSelectorReady(ctx)) {
    return { entered: true, podCount: readPodCount(ctx) };
  }
  if (onGrandPage) {
    // 已在某个职阶的钻研战列表内：点冠位专属「返回」回到职阶轮播页。
    const back = ctx.match(GRAND_TMPL.backBtn, GRAND_TH.back, GRAND_ROI.backBtn);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(1200);
      ctx.refresh();
      if (isGrandSelectorReady(ctx)) {
        return { entered: true, podCount: readPodCount(ctx) };
      }
    }
    ctx.log("error", "grand_duel: 在冠位页但未回到职阶选择页（fail-closed）");
    return { entered: false, podCount: readPodCount(ctx) };
  }
  if (!isMainInterface(ctx)) {
    dismissSafePopups(ctx, { maxSteps: 3, allowConfirmYes: false });
    if (!returnToMain(ctx, { maxSteps: 4 })) {
      ctx.log("error", "grand_duel: 未能回到主界面（fail-closed）");
      return { entered: false, podCount: null };
    }
  }
  // 实机：先将主界面右侧滚动条拖回顶部，再逐屏下滑识别冠位入口。
  const podCount = readPodCount(ctx);
  scrollToTop(ctx, {
    shouldContinue: () =>
      ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null,
  });
  for (let i = 0; i < 10 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx)) continue;
    const entry = ctx.match(GRAND_TMPL.entry, GRAND_TH.entry, GRAND_ROI.mainRightList);
    if (entry) {
      ctx.tapHit(entry);
      ctx.sleep(1200);
      // 冠位入口有入场动画；等待主页标题与职阶页/列表页元素就绪后再多留出动画收尾时间。
      for (let w = 0; w < 12 && !ctx.cancelled(); w++) {
        ctx.refresh();
        if (handleNetworkError(ctx)) continue;
        if (isCeStorageFull(ctx)) {
          closeCeFullPopup(ctx);
          continue;
        }
        if (isGrandSelectorReady(ctx) || isQuestListReady(ctx)) {
          ctx.sleep(1500);
          return { entered: true, podCount };
        }
        ctx.sleep(500);
      }
      ctx.log("warn", "grand_duel: 点击入口后未等到冠位页面就绪（fail-closed）");
      return { entered: false, podCount };
    }
    if (isScrollbarAtBottom(ctx)) break;
    swipePoints(ctx, GRAND_ROI.swipeMainDownFrom, GRAND_ROI.swipeMainDownTo, 260, 150);
    ctx.sleep(500);
  }
  ctx.log("warn", "grand_duel: 主界面右侧未识别到冠位戴冠战入口（主线未开放或入口被遮挡）");
  return { entered: false, podCount };
}

function selectGrandClass(ctx: FlowContext, target: GrandClass): boolean {
  const tmpl = GRAND_TMPL.classIcon(target);
  ctx.refresh();
  if (ctx.match(tmpl, GRAND_TH.classIcon, GRAND_ROI.classIcon)) return true;

  // 实机：职阶切换过渡动画较长，1100ms 容易吞掉点击，改为 2200ms。
  for (const dir of ["down", "up"] as const) {
    const arrowTmpl = dir === "down" ? GRAND_TMPL.classDown : GRAND_TMPL.classUp;
    for (let i = 0; i < 10 && !ctx.cancelled(); i++) {
      ctx.refresh();
      if (ctx.match(tmpl, GRAND_TH.classIcon, GRAND_ROI.classIcon)) return true;
      const arrow = ctx.match(arrowTmpl, GRAND_TH.arrow, GRAND_ROI.classArrows);
      if (!arrow) break;
      ctx.tapHit(arrow);
      ctx.sleep(2200);
    }
  }
  ctx.log("warn", `grand_duel: 未找到职阶 ${target}（${tmpl}）`);
  return false;
}

/** 校验并读取命中难度星标所在钻研战卡片的标题/AP/免罐信息。 */
function inspectCardRow(
  ctx: FlowContext,
  diffHit: Hit,
  variant: GrandVariant,
): { ok: boolean; text: string; zeroPodCard: boolean } {
  const cardTop = Math.max(0, diffHit.y - 42);
  const cardRoi: Rect = {
    x: 750,
    y: cardTop,
    w: 365,
    h: Math.min(115, 720 - cardTop),
  };
  const lines = ctx.ocrLines(cardRoi);
  const joined = lines.map((l) => l.text.trim()).join(" ");
  const compact = joined.replace(/\s+/g, "");

  // 硬护栏：严禁误入 5 AP 的冠位认定战 / 冠位解放战。
  if (compact.indexOf("认定战") >= 0 || compact.indexOf("解放战") >= 0) {
    return { ok: false, text: joined, zeroPodCard: false };
  }
  if (variant !== "auto") {
    const token = VARIANT_CN[variant];
    if (compact.indexOf(token) < 0) {
      return { ok: false, text: joined, zeroPodCard: false };
    }
  }
  const zeroRoi: Rect = {
    x: 840,
    y: Math.max(0, diffHit.y),
    w: 145,
    h: Math.min(100, 720 - Math.max(0, diffHit.y)),
  };
  const zeroPodCard =
    ctx.match(GRAND_TMPL.podCostZero, GRAND_TH.podCost, zeroRoi) !== null ||
    compact.indexOf("不消耗风暴罐") >= 0;
  return { ok: true, text: joined, zeroPodCard };
}

function openQuestPopup(
  ctx: FlowContext,
  difficulty: GrandDifficulty,
  variant: GrandVariant,
): { ok: boolean; reason?: string; cardText?: string; zeroPodCard?: boolean } {
  // 点击「挑战」后须确认已真正切入钻研战列表（避免入场动画吞点击导致在职阶页空扫）。
  let tappedChallenge = false;
  let enterStatus: "ready" | "class_locked" | "ce_storage_full" | "not_entered" = "not_entered";
  for (let attempt = 0; attempt < 6 && !ctx.cancelled(); attempt++) {
    ctx.refresh();
    if (handleNetworkError(ctx)) continue;
    if (isCeStorageFull(ctx)) {
      closeCeFullPopup(ctx);
      enterStatus = "ce_storage_full";
      break;
    }
    if (isQuestListReady(ctx)) {
      enterStatus = "ready";
      break;
    }
    if (ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn)) {
      ctx.log("warn", "grand_duel: 当前职阶显示「未开放」，安全跳过");
      enterStatus = "class_locked";
      break;
    }
    const challenge = ctx.match(GRAND_TMPL.challengeBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn);
    if (challenge) {
      if (tappedChallenge) {
        ctx.log("info", `grand_duel: 「挑战」尚未进入钻研战列表（可能仍在入场动画），第 ${attempt + 1} 次重试`);
      }
      tappedChallenge = true;
      ctx.tapHit(challenge);
      for (let w = 0; w < 5 && !ctx.cancelled(); w++) {
        ctx.sleep(500);
        ctx.refresh();
        if (isCeStorageFull(ctx)) {
          closeCeFullPopup(ctx);
          enterStatus = "ce_storage_full";
          break;
        }
        if (isQuestListReady(ctx)) {
          enterStatus = "ready";
          break;
        }
      }
      if (enterStatus === "ready" || enterStatus === "ce_storage_full") break;
      continue;
    }
    ctx.sleep(500);
  }
  if (enterStatus !== "ready") {
    if (enterStatus === "not_entered") {
      ctx.log("warn", "grand_duel: 未能进入钻研战列表（可能仍在入场动画或未识别到「挑战」按钮）");
      return { ok: false, reason: "challenge_btn_missing" };
    }
    return { ok: false, reason: enterStatus };
  }
  if (tappedChallenge) {
    ctx.sleep(400);
  }

  const tier = normalizeGrandDifficulty(difficulty);
  const profile = GRAND_DIFFICULTY_PROFILES[tier];
  const targetTmpl = tier === "primary" ? GRAND_TMPL.diff100_3 : GRAND_TMPL.diff100_2;
  ctx.log("info", `grand_duel: 目标档位=${profile.label} (AP ${profile.ap}, 羁绊${profile.estimatedBondBase}, QP${profile.estimatedQpRange})`);

  const tryOpenVisible = (): { ok: boolean; reason?: string; cardText?: string; zeroPodCard?: boolean } | null => {
    ctx.refresh();
    if (isCeStorageFull(ctx)) {
      closeCeFullPopup(ctx);
      return { ok: false, reason: "ce_storage_full" };
    }
    const hits = ctx.matchAll(targetTmpl, GRAND_TH.diff, GRAND_ROI.diffCol, 8);
    for (const h of hits) {
      const check = inspectCardRow(ctx, h, variant);
      if (!check.ok) continue;
      ctx.log("info", `grand_duel: 命中目标钻研战 (${profile.levelTag}) 「${check.text}」`);
      // 基于已识别星标中心向左偏移点击钻研战卡片主体
      const tapX = Math.max(760, h.x - 210);
      const tapY = Math.max(80, Math.min(680, h.y + 8));
      ctx.tapRoi({ x: tapX - 60, y: tapY - 18, w: 120, h: 36 });
      ctx.sleep(1100);
      ctx.refresh();
      if (isApRecoveryOpen(ctx)) {
        closeApRecoveryPopup(ctx);
        ctx.log("info", "grand_duel: AP 不足弹出「行动力恢复」，已安全关闭（不吃苹果/石头）");
        return { ok: false, reason: "insufficient_ap", cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      if (isApInsufficientConfirm(ctx)) {
        closeQuestPopup(ctx);
        ctx.log("info", "grand_duel: 当前AP不足，已取消出击确认（不吃苹果/石头）");
        return { ok: false, reason: "insufficient_ap", cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      if (isCeStorageFull(ctx)) {
        closeCeFullPopup(ctx);
        return { ok: false, reason: "ce_storage_full", cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      if (
        ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter) !== null ||
        isAtSupport(ctx)
      ) {
        return { ok: true, cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      return { ok: false, reason: "popup_not_opened", cardText: check.text, zeroPodCard: check.zeroPodCard };
    }
    return null;
  };

  // 优化：进来先识别一次当前屏（游戏会记忆上次执行滚动位置），命中直接进入；未命中再拖回顶部按原逻辑逐屏扫描。
  const immediate = tryOpenVisible();
  if (immediate) return immediate;

  scrollToTop(ctx, {
    shouldContinue: () => isQuestListReady(ctx),
  });
  let lastFp = "";
  let sameFp = 0;
  for (let step = 0; step < 12 && !ctx.cancelled(); step++) {
    const found = tryOpenVisible();
    if (found) return found;
    if (!isQuestListReady(ctx)) {
      ctx.log("warn", "grand_duel: 扫描期间离开钻研战列表，停止下滑");
      break;
    }
    if (isScrollbarAtBottom(ctx)) {
      ctx.log("info", "grand_duel: 滚动条已到底部，停止下滑");
      break;
    }
    const fp = ctx.imageFingerprint(GRAND_ROI.questList);
    if (fp === lastFp) {
      sameFp++;
      if (sameFp >= 2) break;
    } else {
      sameFp = 0;
      lastFp = fp;
    }
    swipePoints(ctx, GRAND_ROI.swipeQuestDownFrom, GRAND_ROI.swipeQuestDownTo, 280, 150);
    ctx.sleep(450);
  }
  ctx.log("warn", `grand_duel: 钻研战列表中未找到 ${profile.levelTag}${variant !== "auto" ? `(${VARIANT_CN[variant]})` : ""}`);
  return { ok: false, reason: "difficulty_not_found" };
}

function resolveStrategyQuestTitle(
  grandClass: GrandClass,
  difficulty: GrandDifficulty,
  cardText?: string,
  variant?: GrandVariant,
  tempo: GrandTempo = "balanced",
): string {
  const tier = normalizeGrandDifficulty(difficulty);
  let varTag = "";
  if (variant && variant !== "auto") {
    varTag = `-${variant}`;
  } else if (cardText) {
    if (cardText.indexOf("水") >= 0) varTag = "-water";
    else if (cardText.indexOf("风") >= 0) varTag = "-wind";
    else if (cardText.indexOf("火") >= 0) varTag = "-fire";
    else if (cardText.indexOf("土") >= 0 || cardText.indexOf("地") >= 0) varTag = "-earth";
  }
  return `冠位戴冠战-${grandClass}${varTag}-${tier}-${tempo}`;
}

function buildBattleArgs(opts: GrandDuelOptions, questTitle: string, tempo: GrandTempo): string {
  const payload: Record<string, unknown> = {
    quest_title: questTitle,
    strategy: opts.strategy || "smart",
    battle_profile: tempo === "safe" ? "safe" : "fast",
    max_turn: opts.maxTurn ?? 40,
    apples: Math.max(0, opts.apples ?? 0),
    apple_kind: opts.appleKind ?? 0,
  };
  if (opts.formationMode) payload.formation_mode = opts.formationMode;
  if (opts.formationId) payload.formation_id = opts.formationId;
  if (opts.plan) payload.plan = opts.plan;
  if (opts.support) payload.support = opts.support;
  if (opts.supportTemplate) payload.support_template = opts.supportTemplate;
  return JSON.stringify(payload);
}

/** 独立探测当前职阶的风暴罐持有数与消耗 0/1 状态。 */
export function probeGrandDuel(
  ctx: FlowContext,
  grandClass: GrandClass,
  difficulty: GrandDifficulty,
  variant: GrandVariant = "auto",
): GrandProbeInfo {
  const { entered, podCount: mainPods } = findGrandEntryFromMain(ctx);
  if (!entered) {
    return { ok: false, podCost: "unknown", podCount: mainPods, reason: "entry_missing" };
  }
  if (!selectGrandClass(ctx, grandClass)) {
    return { ok: false, podCost: "unknown", podCount: mainPods, reason: "class_unavailable" };
  }
  if (ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn)) {
    return { ok: false, podCost: "unknown", podCount: mainPods, reason: "class_locked" };
  }
  // 免罐横幅就在「挑战」按钮正下方，优先读一次。
  const pageZero = ctx.match(GRAND_TMPL.podZeroBanner, GRAND_TH.podCost, GRAND_ROI.podZeroBanner) !== null;
  const openRes = openQuestPopup(ctx, difficulty, variant);
  ctx.refresh();
  const listPods = readPodCount(ctx);
  const podCount = listPods ?? mainPods;
  if (!openRes.ok) {
    return {
      ok: false,
      podCost: pageZero || openRes.zeroPodCard ? "zero" : "unknown",
      podCount,
      selectedCardText: openRes.cardText,
      reason: openRes.reason ?? "quest_popup_missing",
    };
  }
  const popupCost = parsePopupPodCost(ctx);
  const podCost: GrandPodCost =
    popupCost !== "unknown"
      ? popupCost
      : pageZero || openRes.zeroPodCard
        ? "zero"
        : "unknown";
  return { ok: true, podCost, podCount, selectedCardText: openRes.cardText };
}

/**
 * 通用冠位戴冠战执行入口：
 *   - 独立 `flow:grand_duel` 直接透传用户选项；
 *   - `flow:daily_routine` 根据罐数/免罐策略决定 `podPolicy`/`runs`/`apples=0` 后调用。
 */
export function runGrandDuel(ctx: FlowContext, opts: GrandDuelOptions): GrandDuelResult {
  const variant: GrandVariant = opts.variant ?? "auto";
  const tempo: GrandTempo = opts.tempo ?? "balanced";
  const tier = normalizeGrandDifficulty(opts.difficulty);
  const profile = GRAND_DIFFICULTY_PROFILES[tier];
  const apPerRun = Math.max(1, opts.estimatedApPerRun ?? profile.ap);
  const maxApBudget = Math.max(0, opts.maxApBudget ?? 0);
  const stopOnDefeat = opts.stopOnDefeat ?? true;

  ctx.log(
    "info",
    `grand_duel: class=${opts.grandClass} tier=${tier}(${profile.levelTag}) variant=${variant} tempo=${tempo} runs=${opts.runs} policy=${opts.podPolicy} formation=${opts.formationMode || "(keep)"}${opts.formationId ? ":" + opts.formationId : ""}`,
  );

  const probe = opts.preProbed ?? probeGrandDuel(ctx, opts.grandClass, opts.difficulty, variant);
  if (!probe.ok) {
    const isHardBlock = probe.reason === "ce_storage_full";
    ctx.log(isHardBlock ? "error" : "warn", `grand_duel: 探测中止 (${probe.reason ?? "unknown"})`);
    return {
      ok: !isHardBlock,
      outcome: isHardBlock ? "failed" : "unavailable",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount,
      reason: probe.reason,
    };
  }
  const questTitle = resolveStrategyQuestTitle(
    opts.grandClass,
    opts.difficulty,
    probe.selectedCardText,
    variant,
    tempo,
  );
  ctx.log(
    "info",
    `grand_duel: 探测完成 strategyKey=${questTitle} podCount=${probe.podCount ?? "未知"} podCost=${probe.podCost}`,
  );

  if (opts.probeOnly) {
    closeQuestPopup(ctx);
    return {
      ok: true,
      outcome: "probed",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount,
    };
  }

  // 策略准入检查
  if (opts.podPolicy === "zero_only" && probe.podCost !== "zero") {
    ctx.log("info", `grand_duel: 仅免罐期执行，但当前消耗=${probe.podCost}，安全跳过`);
    closeQuestPopup(ctx);
    return {
      ok: true,
      outcome: "skipped_low_pod",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount,
      reason: "not_zero_pod",
    };
  }
  if (opts.podPolicy === "min_pods" && probe.podCost !== "zero") {
    if (probe.podCount === null || probe.podCount < opts.minPods) {
      ctx.log(
        "info",
        `grand_duel: 当前罐数=${probe.podCount ?? "未知"} < 阈值 ${opts.minPods}，跳过本次清罐`,
      );
      closeQuestPopup(ctx);
      return {
        ok: true,
        outcome: "skipped_low_pod",
        battlesDone: 0,
        estimatedApSpent: 0,
        podCost: probe.podCost,
        podCount: probe.podCount,
        reason: "pod_below_threshold",
      };
    }
  }

  if (maxApBudget > 0 && apPerRun > maxApBudget) {
    ctx.log("info", `grand_duel: 剩余 AP 预算 ${maxApBudget} < 单场 ${apPerRun}，跳过`);
    closeQuestPopup(ctx);
    return {
      ok: true,
      outcome: "skipped_budget",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount,
      reason: "ap_budget_exceeded",
    };
  }

  const maxRuns = opts.runs > 0 ? opts.runs : 50;
  let battlesDone = 0;
  let estimatedApSpent = 0;
  let remainingPods = probe.podCount;

  for (let i = 0; i < maxRuns && !ctx.cancelled(); i++) {
    if (maxApBudget > 0 && estimatedApSpent + apPerRun > maxApBudget) {
      ctx.log("info", `grand_duel: 达到 AP 预算上限 (${estimatedApSpent}/${maxApBudget})，停止`);
      break;
    }
    if (
      probe.podCost !== "zero" &&
      remainingPods !== null &&
      remainingPods - 1 < opts.reservePods
    ) {
      ctx.log("info", `grand_duel: 达到风暴罐保留底线 (${remainingPods}/${opts.reservePods})，停止`);
      break;
    }

    if (i > 0) {
      const nextOpen = openQuestPopup(ctx, opts.difficulty, variant);
      if (!nextOpen.ok) {
        if (nextOpen.reason === "ce_storage_full") {
          ctx.log("error", "grand_duel: 概念礼装已满，停止连刷");
          return {
            ok: false,
            outcome: "failed",
            battlesDone,
            estimatedApSpent,
            podCost: probe.podCost,
            podCount: remainingPods,
            reason: "ce_storage_full",
          };
        }
        ctx.log("warn", `grand_duel: 再次打开副本弹窗失败 (${nextOpen.reason ?? "unknown"})，结束连刷`);
        break;
      }
      ctx.refresh();
      const curCost = parsePopupPodCost(ctx);
      if (opts.podPolicy === "zero_only" && curCost !== "zero" && !nextOpen.zeroPodCard) {
        ctx.log("info", `grand_duel: 消耗状态变为 ${curCost}，结束免罐连刷`);
        closeQuestPopup(ctx);
        break;
      }
    }

    const enter = ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter);
    if (!enter && !isAtSupport(ctx)) {
      ctx.log("error", "grand_duel: 未识别到「任务开始」按钮或助战界面，fail-closed");
      return {
        ok: false,
        outcome: "failed",
        battlesDone,
        estimatedApSpent,
        podCost: probe.podCost,
        podCount: remainingPods,
        reason: "enter_btn_missing",
      };
    }
    if (enter) {
      ctx.tapHit(enter);
      ctx.sleep(1500);
      ctx.refresh();
      if (isCeStorageFull(ctx)) {
        closeCeFullPopup(ctx);
        ctx.log("error", "grand_duel: 点击任务开始后弹出「概念礼装数已超上限」，停机");
        return {
          ok: false,
          outcome: "failed",
          battlesDone,
          estimatedApSpent,
          podCost: probe.podCost,
          podCount: remainingPods,
          reason: "ce_storage_full",
        };
      }
    }

    try {
      const br = runQuestBattleTS(ctx, {
        questTitle,
        strategy: opts.strategy || "smart",
        battleProfile: tempo === "safe" ? "safe" : "fast",
        maxTurn: opts.maxTurn ?? 40,
        apples: Math.max(0, opts.apples ?? 0),
        appleKind: opts.appleKind ?? 0,
        formationMode: opts.formationMode,
        formationId: opts.formationId,
        plan: opts.plan,
        supportTemplate: opts.supportTemplate,
      });
      if (br.outcome !== "won") throw new Error(`quest_battle_${br.outcome}`);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      ctx.log("warn", `grand_duel: 第 ${i + 1} 场战斗异常/未通过: ${msg}`);
      if (stopOnDefeat) {
        return {
          ok: true,
          outcome: "failed_battle",
          battlesDone,
          estimatedApSpent,
          podCost: probe.podCost,
          podCount: remainingPods,
          reason: msg,
        };
      }
      continue;
    }

    advanceSettlement(ctx, {
      isDonePage: (c) =>
        isMainInterface(c) ||
        c.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null,
      isNonSettlePage: (c) =>
        isMainInterface(c) ||
        isAtSupport(c) ||
        c.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null,
      doneLabel: "冠位戴冠战界面",
      timeoutMs: 90_000,
    });

    battlesDone++;
    estimatedApSpent += apPerRun;
    if (probe.podCost !== "zero" && remainingPods !== null && remainingPods > 0) {
      remainingPods--;
    }
    ctx.log("info", `grand_duel: 已完成第 ${battlesDone}/${maxRuns} 场（估算已用 ${estimatedApSpent} AP）`);
  }

  return {
    ok: true,
    outcome: "completed",
    battlesDone,
    estimatedApSpent,
    podCost: probe.podCost,
    podCount: remainingPods,
  };
}
