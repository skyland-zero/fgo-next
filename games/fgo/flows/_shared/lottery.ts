import type { FlowContext, Rect } from "../../types/fgo";
import { isMainInterface } from "./screen";

// 搓丸子 / 无限池连抽（TS 移植自 games/fgo/core/task_lottery.zig + task_infinity_pool.zig）。
// 亮像素门控调用只读 native 查询 fgo.bright-count；其余识别与状态机全部在 TS。
// 阈值/ROI 逐字平移；原有静态文案 OCR 以 TODO(template) 标明，待维护/活动期补实拍 mask 模板替换。

export const LOTTERY_ROI = {
  detail: { x: 234, y: 607, w: 365, h: 113 } as Rect,
  remainLabel: { x: 545, y: 116, w: 300, h: 80 } as Rect,
  ticket: { x: 983, y: 51, w: 110, h: 27 } as Rect,
  single: { x: 63, y: 397, w: 211, h: 130 } as Rect,
  ten: { x: 322, y: 394, w: 224, h: 126 } as Rect,
  hundred: { x: 299, y: 386, w: 258, h: 134 } as Rect,
  singleBright: { x: 65, y: 418, w: 190, h: 87 } as Rect,
  batchBright: { x: 327, y: 419, w: 218, h: 87 } as Rect,
  resultBack: { x: 12, y: 4, w: 165, h: 80 } as Rect,
  resultBackBright: { x: 18, y: 8, w: 153, h: 64 } as Rect,
  boxFull: { x: 730, y: 508, w: 320, h: 92 } as Rect,
  activityEntry: { x: 1080, y: 0, w: 200, h: 105 } as Rect,
  activityBright: { x: 1108, y: 5, w: 150, h: 69 } as Rect,
  choiceTitle: { x: 395, y: 30, w: 490, h: 68 } as Rect,
  poolCandidate: { x: 358, y: 103, w: 562, h: 468 } as Rect,
  supplyBanner: { x: 356, y: 101, w: 580, h: 473 } as Rect,
  prizeZero: { x: 749, y: 136, w: 206, h: 54 } as Rect,
  resetButton: { x: 977, y: 125, w: 285, h: 195 } as Rect,
  resetConfirm: { x: 722, y: 491, w: 263, h: 132 } as Rect,
  resetTip: { x: 236, y: 129, w: 807, h: 363 } as Rect,
  commonClose: { x: 501, y: 496, w: 275, h: 136 } as Rect,
  listUpdateTitle: { x: 492, y: 148, w: 303, h: 85 } as Rect,
  listUpdateClose: { x: 500, y: 488, w: 280, h: 76 } as Rect,
  hundredTutorial: { x: 351, y: 601, w: 577, h: 57 } as Rect,
  tutorialX: { x: 1204, y: 0, w: 76, h: 79 } as Rect,
} as const;

export const LOTTERY_TH = {
  template: 0.15,
  brightLevel: 218,
  entryBrightLevel: 220,
  singleMinPixels: 180,
  batchMinPixels: 190,
  backMinPixels: 1500,
  entryMinPixels: 65,
} as const;

export type DrawOutcome = "exhausted" | "full" | "stopped" | "cancelled" | "failed";

export interface DrawResult {
  outcome: DrawOutcome;
  taps: number;
}

export interface LotteryRunOptions {
  readonly mode?: "single_pool" | "infinity_pool";
  readonly maxTaps?: number;
  readonly maxRounds?: number;
  readonly timeoutMs?: number;
}

export function parseTicketDigits(text: string): number | null {
  let digits = "";
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (ch === "," || ch === "，") continue;
    if (ch >= "0" && ch <= "9") digits += ch;
  }
  if (digits.length === 0) return null;
  const n = Number.parseInt(digits, 10);
  return Number.isFinite(n) && n >= 0 ? n : null;
}

export function isPrizeRemainingZeroText(text: string): boolean {
  let digits = 0;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (ch >= "0" && ch <= "9") digits++;
  }
  return digits === 1 && text.includes("0");
}

function ocrHasAny(ctx: FlowContext, roi: Rect, needles: readonly string[]): boolean {
  const t = ctx.ocr(roi);
  if (!t) return false;
  for (const n of needles) {
    if (t.includes(n)) return true;
  }
  return false;
}

function brightCount(ctx: FlowContext, roi: Rect, level = LOTTERY_TH.brightLevel): number {
  const res = ctx.callNative(
    "fgo.bright-count",
    JSON.stringify({ roi, min_r: level, min_g: level, min_b: level, reuse_frame: true }),
  ) as { ok?: boolean; count?: number } | null;
  return res && res.ok && typeof res.count === "number" ? res.count : 0;
}

function inPool(ctx: FlowContext): boolean {
  // TODO(template): 补剩余奖品标签 mask 模板替代下方静态 OCR。
  const detail =
    ctx.match("lottery/lottery_details_cn", LOTTERY_TH.template, LOTTERY_ROI.detail) !== null ||
    ocrHasAny(ctx, LOTTERY_ROI.detail, ["抽奖详情", "抽選詳細"]);
  if (!detail) return false;
  return ocrHasAny(ctx, LOTTERY_ROI.remainLabel, ["剩余生成数", "剩余奖品", "剩余礼物", "景品残り", "残り"]);
}

function readTicketCount(ctx: FlowContext): number | null {
  return parseTicketDigits(ctx.ocr(LOTTERY_ROI.ticket));
}

function boxFull(ctx: FlowContext): boolean {
  // TODO(template): 补满盒弹窗按钮 mask 模板替代静态 OCR。
  return ocrHasAny(ctx, LOTTERY_ROI.boxFull, ["移动至礼物盒", "移動至禮物盒", "前往礼物盒", "プレゼントボックス"]);
}

function resultBackVisible(ctx: FlowContext): boolean {
  if (ctx.match("lottery/result_return_cn", LOTTERY_TH.template, LOTTERY_ROI.resultBack) === null) return false;
  return brightCount(ctx, LOTTERY_ROI.resultBackBright) >= LOTTERY_TH.backMinPixels;
}

function tapResultBack(ctx: FlowContext): boolean {
  const hit = ctx.match("lottery/result_return_cn", LOTTERY_TH.template, LOTTERY_ROI.resultBack);
  if (!hit) return false;
  ctx.tapHit(hit);
  return true;
}

function pickDraw(ctx: FlowContext): { name: string; roi: Rect } | null {
  if (
    ctx.match("lottery/draw100_ch", LOTTERY_TH.template, LOTTERY_ROI.hundred) !== null &&
    brightCount(ctx, LOTTERY_ROI.batchBright) >= LOTTERY_TH.batchMinPixels
  ) {
    return { name: "lottery/draw100_ch", roi: LOTTERY_ROI.hundred };
  }
  if (
    ctx.match("lottery/draw_ten_cn", LOTTERY_TH.template, LOTTERY_ROI.ten) !== null &&
    brightCount(ctx, LOTTERY_ROI.batchBright) >= LOTTERY_TH.batchMinPixels
  ) {
    return { name: "lottery/draw_ten_cn", roi: LOTTERY_ROI.ten };
  }
  if (
    ctx.match("lottery/draw_one_cn", LOTTERY_TH.template, LOTTERY_ROI.single) !== null &&
    brightCount(ctx, LOTTERY_ROI.singleBright) >= LOTTERY_TH.singleMinPixels
  ) {
    return { name: "lottery/draw_one_cn", roi: LOTTERY_ROI.single };
  }
  return null;
}

function recoverResult(ctx: FlowContext, timeoutMs: number): boolean {
  const start = Date.now();
  for (let i = 0; i < 3 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (inPool(ctx) || boxFull(ctx)) return true;
    if (resultBackVisible(ctx) && !tapResultBack(ctx)) return false;
    ctx.sleep(240);
    if (timeoutMs > 0 && Date.now() - start > timeoutMs) return false;
  }
  return false;
}

function waitChange(ctx: FlowContext, before: number, timeoutMs: number): "decreased" | "result" | "full" | "timeout" | "cancelled" {
  const start = Date.now();
  while (!ctx.cancelled()) {
    if (timeoutMs > 0 && Date.now() - start > timeoutMs) return "timeout";
    ctx.refresh();
    if (boxFull(ctx)) return "full";
    if (resultBackVisible(ctx)) return "result";
    if (inPool(ctx)) {
      const n = readTicketCount(ctx);
      if (n !== null && n < before) return "decreased";
    }
    ctx.sleep(110);
  }
  return "cancelled";
}

export function drawPoolLoop(ctx: FlowContext, maxTaps: number, timeoutMs: number): DrawResult {
  const cap = Math.max(1, maxTaps);
  let taps = 0;
  let unchanged = 0;
  ctx.log("info", `lottery: 开始连抽（点击上限 ${cap}）`);
  while (!ctx.cancelled() && taps < cap && unchanged < 5) {
    ctx.refresh();
    if (boxFull(ctx)) {
      ctx.log("warn", "lottery: 礼物盒已满，停机（请先运行 flow:mail）");
      return { outcome: "full", taps };
    }
    if (resultBackVisible(ctx)) {
      if (!tapResultBack(ctx)) return { outcome: "failed", taps };
      ctx.sleep(320);
      if (!recoverResult(ctx, timeoutMs)) {
        ctx.log("error", "lottery: 抽取结果页未能返回奖池，停机保留现场");
        return { outcome: "failed", taps };
      }
      continue;
    }
    if (!inPool(ctx)) {
      ctx.sleep(220);
      if (!recoverResult(ctx, timeoutMs)) {
        ctx.log("error", "lottery: 奖池页面暂不可操作，停机保留现场");
        return { outcome: "failed", taps };
      }
      continue;
    }
    const before = readTicketCount(ctx);
    if (before === null) {
      unchanged++;
      ctx.log("warn", `lottery: 抽奖券读数失败（${unchanged}/5）`);
      ctx.sleep(200);
      continue;
    }
    if (before <= 1) {
      ctx.log("info", `lottery: 剩余抽奖券 ${before} 个，结束连抽`);
      return { outcome: "exhausted", taps };
    }
    const draw = pickDraw(ctx);
    if (!draw) {
      unchanged++;
      ctx.log("warn", `lottery: 未识别到可用抽取按钮（${unchanged}/5）`);
      ctx.sleep(200);
      continue;
    }
    const hit = ctx.match(draw.name, LOTTERY_TH.template, draw.roi);
    if (!hit) {
      unchanged++;
      ctx.sleep(200);
      continue;
    }
    ctx.tapHit(hit);
    taps++;
    const ch = waitChange(ctx, before, timeoutMs);
    if (ch === "decreased") unchanged = 0;
    else if (ch === "result") {
      if (!recoverResult(ctx, timeoutMs)) {
        ctx.log("error", "lottery: 结果页未能返回奖池，停机");
        return { outcome: "failed", taps };
      }
    } else if (ch === "full") {
      ctx.log("warn", "lottery: 礼物盒已满，停机");
      return { outcome: "full", taps };
    } else if (ch === "timeout") {
      unchanged++;
      ctx.log("warn", `lottery: 抽取后票数未变化（${unchanged}/5）`);
    } else {
      return { outcome: "cancelled", taps };
    }
  }
  return { outcome: ctx.cancelled() ? "cancelled" : "stopped", taps };
}

function clearNotices(ctx: FlowContext): boolean {
  if (
    ocrHasAny(ctx, LOTTERY_ROI.listUpdateTitle, ["清单列表的更新", "清單列表的更新"]) &&
    ocrHasAny(ctx, LOTTERY_ROI.listUpdateClose, ["点击界面关闭", "點擊界面關閉"])
  ) {
    ctx.tapRoi(LOTTERY_ROI.listUpdateClose);
    ctx.sleep(220);
    return true;
  }
  if (ocrHasAny(ctx, LOTTERY_ROI.hundredTutorial, ["100个生成的功能", "100 個生成的功能"])) {
    const x = ctx.match("lottery/draw100_help_close_cn", LOTTERY_TH.template, LOTTERY_ROI.tutorialX);
    if (!x) return false;
    ctx.tapHit(x);
    ctx.sleep(220);
    return true;
  }
  if (resultBackVisible(ctx)) {
    if (!tapResultBack(ctx)) return false;
    ctx.sleep(320);
    return true;
  }
  return false;
}

function enterPool(ctx: FlowContext, timeoutMs: number): boolean {
  const start = Date.now();
  while (!ctx.cancelled()) {
    ctx.refresh();
    if (inPool(ctx)) return true;
    if (boxFull(ctx)) {
      ctx.log("warn", "infinity_pool: 已进入礼物盒满状态，停止");
      return false;
    }
    if (clearNotices(ctx)) continue;
    // TODO(template): 补活动报酬入口与奖励选择标题 mask 模板。
    if (
      ocrHasAny(ctx, LOTTERY_ROI.activityEntry, ["活动报酬", "活動報酬", "イベント報酬", "交换道具"]) &&
      brightCount(ctx, LOTTERY_ROI.activityBright, LOTTERY_TH.entryBrightLevel) >= LOTTERY_TH.entryMinPixels
    ) {
      ctx.tapRoi(LOTTERY_ROI.activityEntry);
      ctx.sleep(220);
      continue;
    }
    if (ocrHasAny(ctx, LOTTERY_ROI.choiceTitle, ["活动奖励画面选择", "活動獎勵畫面選擇", "イベント報酬画面選択"])) {
      if (
        ocrHasAny(ctx, LOTTERY_ROI.poolCandidate, [
          "无限池",
          "無限池",
          "资源生成",
          "資源生成",
          "活动抽奖",
          "活動抽獎",
          "ボックスガチャ",
          "ボックス抽選",
        ])
      ) {
        ctx.tapRoi(LOTTERY_ROI.poolCandidate);
      } else {
        const banner =
          ctx.match("lottery/final_supply_banner", LOTTERY_TH.template, LOTTERY_ROI.supplyBanner) ||
          ctx.match("lottery/final_supply_banner_top", LOTTERY_TH.template, LOTTERY_ROI.supplyBanner);
        if (!banner) {
          ctx.log("error", "infinity_pool: 活动奖励选择中未定位到无限池入口，停机");
          return false;
        }
        ctx.tapHit(banner);
      }
      ctx.sleep(280);
      continue;
    }
    if (isMainInterface(ctx)) {
      ctx.log("warn", "infinity_pool: 在主界面但未找到活动报酬入口，请手动打开活动页");
      return false;
    }
    if (timeoutMs > 0 && Date.now() - start > timeoutMs) {
      ctx.log("error", "infinity_pool: 进入无限池超时，停机保留现场");
      return false;
    }
    ctx.sleep(180);
  }
  return false;
}

function resetBox(ctx: FlowContext): boolean {
  ctx.refresh();
  if (!isPrizeRemainingZeroText(ctx.ocr(LOTTERY_ROI.prizeZero))) {
    ctx.log("warn", "infinity_pool: 奖池剩余数不是明确的 0，不重置");
    return false;
  }
  // TODO(template): 补重置/确认重置/完成关闭 mask 模板。
  if (!ocrHasAny(ctx, LOTTERY_ROI.resetButton, ["重置", "生成清单更新", "更新生成清单", "景品リセット", "プレゼントリセット"])) {
    ctx.log("warn", "infinity_pool: 未识别到重置按钮，停机");
    return false;
  }
  ctx.tapRoi(LOTTERY_ROI.resetButton);
  ctx.sleep(250);
  ctx.refresh();
  if (!ocrHasAny(ctx, LOTTERY_ROI.resetConfirm, ["执行", "執行", "実行", "重置", "リセット", "更新"])) {
    ctx.log("error", "infinity_pool: 重置确认弹窗未出现，停机");
    return false;
  }
  ctx.tapRoi(LOTTERY_ROI.resetConfirm);
  ctx.sleep(360);
  for (let i = 0; i < 4 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (ocrHasAny(ctx, LOTTERY_ROI.resetTip, ["已重置", "重置完成", "重置成功", "已更新生成", "リセット完了"])) {
      if (ocrHasAny(ctx, LOTTERY_ROI.commonClose, ["关闭", "關閉", "确定", "確定", "OK"])) {
        ctx.tapRoi(LOTTERY_ROI.commonClose);
      }
      break;
    }
    ctx.sleep(160);
  }
  ctx.refresh();
  if (!inPool(ctx)) {
    ctx.log("error", "infinity_pool: 重置后未回到奖池页，停机");
    return false;
  }
  const n = readTicketCount(ctx);
  if (n === null || n <= 0) {
    ctx.log("warn", "infinity_pool: 重置后抽奖券不足或不可读，停止");
    return false;
  }
  ctx.log("info", "infinity_pool: 奖池已重置，继续下一箱");
  return true;
}

export function runLottery(ctx: FlowContext, opts?: LotteryRunOptions): boolean {
  const mode = opts?.mode ?? "single_pool";
  const maxTaps = Math.max(1, opts?.maxTaps ?? 20000);
  const maxRounds = Math.max(0, opts?.maxRounds ?? 0);
  const timeoutMs = Math.max(1000, opts?.timeoutMs ?? 90_000);

  if (mode === "single_pool") {
    ctx.refresh();
    if (!inPool(ctx)) {
      ctx.log("error", "lottery: 当前不是无限池奖池页面，请先手动进入奖池后重试");
      return false;
    }
    const got = drawPoolLoop(ctx, maxTaps, timeoutMs);
    const left = readTicketCount(ctx);
    ctx.log("info", `搓丸子结束（点击 ${got.taps} 次${left !== null ? `，剩余抽奖券 ${left}` : ""}，outcome=${got.outcome}）`);
    return got.outcome !== "failed";
  }

  let rounds = 0;
  let totalTaps = 0;
  ctx.log("info", `开始无限池：最多 ${maxRounds} 箱（0=抽空为止）`);
  while (!ctx.cancelled()) {
    if (!enterPool(ctx, timeoutMs)) return false;
    const got = drawPoolLoop(ctx, maxTaps, timeoutMs);
    totalTaps += got.taps;
    if (got.outcome === "exhausted") {
      if (!isPrizeRemainingZeroText(ctx.ocr(LOTTERY_ROI.prizeZero))) {
        ctx.log("info", "infinity_pool: 抽奖券不足，结束");
        break;
      }
      rounds++;
      if (maxRounds > 0 && rounds >= maxRounds) {
        ctx.log("info", "infinity_pool: 达到箱数上限，结束");
        break;
      }
      if (!resetBox(ctx)) {
        ctx.log("error", "infinity_pool: 奖池已抽空但未能重置，停机保留现场");
        return false;
      }
      continue;
    }
    if (got.outcome === "full") {
      ctx.log("warn", "infinity_pool: 礼物盒已满，停机（可先运行 flow:mail）");
      break;
    }
    if (got.outcome === "failed") {
      ctx.log("error", "infinity_pool: 连抽失败，停机保留现场");
      return false;
    }
    break;
  }
  ctx.log("info", `无限池结束（抽取 ${totalTaps} 次，重置 ${rounds} 箱）`);
  return true;
}
