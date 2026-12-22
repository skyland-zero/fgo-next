import type { FlowContext, Hit, Rect } from "../../types/fgo";
import { handleNetworkError, isMainInterface, SCREEN_ROI, SCREEN_TH } from "./screen";

// FGO 每日免费召唤（纯 TS 移植自 games/fgo/core/task_daily.zig，零有偿石风险）。
// 支持活动期多免费友情池、同池多次免费 10 连与多个免费单抽池（绕圈全扫，耗尽才切池）。
// 严禁在本模块内触碰 `summon/paid_1`；免费按钮阈值锁死 0.05，
// 用于拒绝付费「召唤×10次」按钮对免费模板约 0.10 的误匹配（幂等核心）。

export const SUMMON_ROI = {
  entry: { x: 480, y: 490, w: 340, h: 220 } as Rect,
  entryWide: { x: 340, y: 440, w: 620, h: 280 } as Rect,
  buttons: { x: 200, y: 460, w: 1080, h: 260 } as Rect,
  title: { x: 600, y: 0, w: 300, h: 100 } as Rect,
  bannerFp: { x: 260, y: 120, w: 760, h: 240 } as Rect,
  storyBadge: { x: 560, y: 450, w: 200, h: 110 } as Rect,
  /** 剧情召唤蓝色「剧情」铭牌（2026-12-19 实机校准：x=696..896, y=278..322）。 */
  storyBadgePill: { x: 650, y: 245, w: 280, h: 100 } as Rect,
  decide: { x: 700, y: 462, w: 330, h: 179 } as Rect,
  resultButtons: { x: 620, y: 600, w: 400, h: 120 } as Rect,
  resultEnhance: { x: 300, y: 600, w: 320, h: 120 } as Rect,
  /** 召唤演出推进安全区（顶部中央空白特效区，避开所有弹窗底部按钮；仅在 decided>0 且离开卡池/结果页时点击）。 */
  revealSkip: { x: 560, y: 120, w: 160, h: 90 } as Rect,
  back: { x: 0, y: 0, w: 300, h: 140 } as Rect,
  storageFull: { x: 300, y: 180, w: 680, h: 360 } as Rect,
  /** 切卡池左箭头（2026-12-19 实机校准：x=14..68, y=316..394）。 */
  prevArrow: { x: 0, y: 280, w: 100, h: 140 } as Rect,
} as const;

export const SUMMON_TH = {
  button: 0.05,
  entryWide: 0.08,
  title: 0.10,
  decide: 0.15,
  back: 0.05,
  storageFull: 0.08,
  prevArrow: 0.08,
  storyBadge: 0.08,
} as const;

export type SummonOutcome = "drawn" | "already_done" | "skipped" | "failed";

export interface DailySummonOptions {
  /** 是否抽取所有命中的「免费召唤10次」（友情池/活动免费友情池）。默认 true。 */
  readonly drawFreeFp?: boolean;
  /** 是否抽取所有命中的「免费召唤1次」（常驻/活动每日免费单抽）。默认 true。 */
  readonly drawFreeSingle?: boolean;
  /** 最大巡检卡池数（防无限转圈，默认 16）。 */
  readonly maxBanners?: number;
  /** 单个卡池最多连抽次数（同池活动多次免费 10 连，默认 10）。 */
  readonly maxDrawsPerBanner?: number;
  /** 本次任务最多总免费抽数（默认 20）。 */
  readonly maxTotalDraws?: number;
}

export interface DailySummonSummary {
  readonly ok: boolean;
  readonly outcome: SummonOutcome;
  readonly fpDraws: number;
  readonly singleDraws: number;
  readonly bannersScanned: number;
  readonly reason?: string;
}

function isSummonMain(ctx: FlowContext): boolean {
  if (ctx.match("summon/back", SUMMON_TH.back, SUMMON_ROI.back) !== null) return false;
  return isMainInterface(ctx);
}

function isSummonPage(ctx: FlowContext): boolean {
  if (ctx.match("summon/back", SUMMON_TH.back, SUMMON_ROI.back) !== null) return true;
  if (ctx.match("fpsummon", SUMMON_TH.title, SUMMON_ROI.title) !== null) return true;
  if (ctx.match("summon/story_badge", SUMMON_TH.storyBadge, SUMMON_ROI.storyBadgePill) !== null) return true;
  if (ctx.match("storysummon", SUMMON_TH.title, SUMMON_ROI.storyBadge) !== null) return true;
  if (
    ctx.matchAny(
      ["summon/free_fp10", "summon/free_1", "summon/free_1_alt"],
      SUMMON_TH.button,
      SUMMON_ROI.buttons,
    ) !== null
  ) {
    return true;
  }
  return false;
}

function isStorageFull(ctx: FlowContext): boolean {
  return ctx.match("giftbox/礼物盒已满提示", SUMMON_TH.storageFull, SUMMON_ROI.storageFull) !== null;
}

function isEquipStorageFull(ctx: FlowContext): boolean {
  return ctx.match("grand/ce_full_title", 0.06, { x: 400, y: 120, w: 480, h: 100 }) !== null;
}

function dismissStorageFullPopup(ctx: FlowContext): boolean {
  const center = { x: 450, y: 480, w: 380, h: 200 };
  const close =
    ctx.match("enhance/close_btn", 0.08, center) ||
    ctx.match("popup/close_text", 0.15, center) ||
    ctx.match("enhance/close_btn", 0.08, SUMMON_ROI.storageFull) ||
    ctx.match("popup/close_text", 0.15, SUMMON_ROI.storageFull);
  if (!close) return false;
  ctx.tapHit(close);
  ctx.sleep(700);
  return true;
}

/** 满包弹窗：仅点识别到的关闭按钮并尽力回主界面，返回结构化 storage_full 供上层触发清理后重试。 */
function stopForStorageFull(ctx: FlowContext, draws: { fpDraws: number; singleDraws: number; bannersScanned: number }): DailySummonSummary {
  ctx.log("warn", "daily_summon: 检测到仓库/礼物盒/礼装满提示，关闭弹窗并返回主界面（storage_full）");
  if (isEquipStorageFull(ctx) || isStorageFull(ctx)) dismissStorageFullPopup(ctx);
  returnFromSummonToMain(ctx, 8);
  return {
    ok: false,
    outcome: "failed",
    fpDraws: draws.fpDraws,
    singleDraws: draws.singleDraws,
    bannersScanned: draws.bannersScanned,
    reason: "storage_full",
  };
}

function waitMain(ctx: FlowContext, timeoutMs: number): boolean {
  const deadline = Date.now() + timeoutMs;
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.refresh();
    if (isSummonMain(ctx)) return true;
    if (handleNetworkError(ctx)) continue;
    ctx.sleep(300);
  }
  return false;
}

function isResultPage(ctx: FlowContext): boolean {
  if (ctx.match("summon/result", SUMMON_TH.button, SUMMON_ROI.resultEnhance) !== null) return true;
  if (ctx.matchAny(["fpcontinue", "summonfinish"], SUMMON_TH.button, SUMMON_ROI.resultButtons) !== null) return true;
  return false;
}

/** 抽卡结束返回主界面：严禁点击 summon/decide 或 fpcontinue（实机为「继续进行100次召唤」会消耗友情点！）。 */
export function returnFromSummonToMain(ctx: FlowContext, maxSteps = 10): boolean {
  for (let i = 0; i < maxSteps && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (isSummonMain(ctx)) return true;
    if (handleNetworkError(ctx)) continue;
    const back = ctx.match("summon/back", SUMMON_TH.back, SUMMON_ROI.back);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(1000);
      continue;
    }
    ctx.sleep(400);
  }
  ctx.refresh();
  return isSummonMain(ctx);
}

/** 主界面 → MENU → 召唤页。 */
export function openSummonPage(ctx: FlowContext): boolean {
  ctx.refresh();
  if (!isSummonMain(ctx)) {
    if (!returnFromSummonToMain(ctx, 6) && !waitMain(ctx, 8000)) {
      ctx.log("error", "daily_summon: 未能回到主界面（fail-closed）");
      return false;
    }
  }
  const menuHit =
    ctx.match("menu", SCREEN_TH.menu, SCREEN_ROI.mainMenu) ||
    ctx.match("menu_cn", SCREEN_TH.menu, SCREEN_ROI.mainMenu);
  if (!menuHit) {
    ctx.log("error", "daily_summon: 主界面 MENU 未识别");
    return false;
  }
  ctx.tapHit(menuHit);
  ctx.sleep(1000);

  let entry: Hit | null = null;
  for (let attempt = 0; attempt < 2 && !entry && !ctx.cancelled(); attempt++) {
    if (attempt > 0) {
      ctx.refresh();
      const again =
        ctx.match("menu", SCREEN_TH.menu, SCREEN_ROI.mainMenu) ||
        ctx.match("menu_cn", SCREEN_TH.menu, SCREEN_ROI.mainMenu);
      if (again) ctx.tapHit(again);
      ctx.sleep(1000);
    }
    for (let t = 0; t < 10 && !entry && !ctx.cancelled(); t++) {
      ctx.refresh();
      entry =
        ctx.match("summon/entry", SUMMON_TH.button, SUMMON_ROI.entry) ||
        ctx.match("summon/entry", SUMMON_TH.entryWide, SUMMON_ROI.entryWide);
      if (!entry) ctx.sleep(350);
    }
  }
  if (!entry) {
    ctx.log("error", "daily_summon: MENU 抽屉未识别到召唤入口");
    return false;
  }
  ctx.tapHit(entry);
  const summonDeadline = Date.now() + 8000;
  while (!ctx.cancelled()) {
    ctx.sleep(500);
    ctx.refresh();
    if (isSummonPage(ctx)) return true;
    if (handleNetworkError(ctx)) continue;
    if (Date.now() >= summonDeadline) break;
  }
  ctx.log("error", "daily_summon: 点击召唤入口后未确认到召唤页");
  return false;
}

/** 抽完一次后回到当前卡池按钮页（点左上「关闭」退回本池；严禁点 fpcontinue 以免误耗 20000 友情点进行 100 连！）。 */
function returnToCurrentBanner(ctx: FlowContext): "ok" | "storage_full" | "failed" {
  for (let i = 0; i < 8 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx)) continue;
    if (isStorageFull(ctx) || isEquipStorageFull(ctx)) {
      ctx.log("warn", "daily_summon: 返回卡池时检测到持有上限提示，关闭弹窗后返回 storage_full");
      dismissStorageFullPopup(ctx);
      returnFromSummonToMain(ctx, 8);
      return "storage_full";
    }
    const onBanner = ctx.match("summon/prev_arrow", SUMMON_TH.prevArrow, SUMMON_ROI.prevArrow) !== null;
    if (onBanner && !isResultPage(ctx)) {
      return "ok";
    }
    const back = ctx.match("summon/back", SUMMON_TH.back, SUMMON_ROI.back);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(1000);
      continue;
    }
    ctx.sleep(400);
  }
  ctx.refresh();
  const ok =
    ctx.match("summon/prev_arrow", SUMMON_TH.prevArrow, SUMMON_ROI.prevArrow) !== null &&
    !isResultPage(ctx);
  return ok ? "ok" : "failed";
}

function confirmAndWaitResult(ctx: FlowContext): "result" | "storage_full" | "main" | "timeout" {
  let decided = 0;
  let elapsed = 0;
  const startMs = Date.now();
  const deadline = startMs + 45_000;
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.refresh();
    if (handleNetworkError(ctx)) continue;
    if (isStorageFull(ctx) || isEquipStorageFull(ctx)) return "storage_full";
    if (isResultPage(ctx)) return "result";
    if (isSummonMain(ctx)) return "main";
    if (decided < 8) {
      const decide = ctx.match("summon/decide", SUMMON_TH.decide, SUMMON_ROI.decide);
      if (decide) {
        ctx.tapHit(decide);
        decided++;
        ctx.sleep(1200);
        continue;
      }
    }
    elapsed = Date.now() - startMs;
    const onBanner =
      ctx.match("summon/prev_arrow", SUMMON_TH.prevArrow, SUMMON_ROI.prevArrow) !== null ||
      ctx.match("summon/back", SUMMON_TH.back, SUMMON_ROI.back) !== null;
    // 确认后已离开卡池页且未到结果页，说明处于逐张翻牌演出中；点击顶部安全区快进。
    if (!onBanner && (decided > 0 || elapsed >= 2500)) {
      ctx.tapRoi(SUMMON_ROI.revealSkip);
      ctx.sleep(650);
      continue;
    }
    ctx.sleep(400);
  }
  return "timeout";
}

function findEligibleFreeButton(
  ctx: FlowContext,
  drawFreeFp: boolean,
  drawFreeSingle: boolean,
): { kind: "fp" | "single"; hit: Hit } | null {
  if (drawFreeFp) {
    const fp = ctx.match("summon/free_fp10", SUMMON_TH.button, SUMMON_ROI.buttons);
    if (fp) return { kind: "fp", hit: fp };
  }
  if (drawFreeSingle) {
    const single = ctx.matchAny(
      ["summon/free_1", "summon/free_1_alt"],
      SUMMON_TH.button,
      SUMMON_ROI.buttons,
    );
    if (single) return { kind: "single", hit: single };
  }
  return null;
}

/**
 * 绕圈巡检全部召唤卡池，抽光所有免费友情 10 连与免费单抽（绝不触碰有偿 1 石）。
 * 同一卡池若活动期间有多次免费抽，会留在当前池抽到免费按钮消失后再切下一个卡池。
 */
export function runAllDailyFreeSummons(
  ctx: FlowContext,
  opts?: DailySummonOptions,
): DailySummonSummary {
  const drawFreeFp = opts?.drawFreeFp ?? true;
  const drawFreeSingle = opts?.drawFreeSingle ?? true;
  const maxBanners = Math.max(1, opts?.maxBanners ?? 15);
  const maxPerBanner = Math.max(1, opts?.maxDrawsPerBanner ?? 10);
  const maxTotal = Math.max(1, opts?.maxTotalDraws ?? 30);

  if (!drawFreeFp && !drawFreeSingle) {
    return { ok: true, outcome: "skipped", fpDraws: 0, singleDraws: 0, bannersScanned: 0 };
  }

  ctx.log(
    "info",
    `daily_summon: 开始全卡池免费扫描 (fp=${drawFreeFp}, single=${drawFreeSingle}, maxBanners=${maxBanners})`,
  );
  if (!openSummonPage(ctx)) {
    return {
      ok: false,
      outcome: "failed",
      fpDraws: 0,
      singleDraws: 0,
      bannersScanned: 0,
      reason: "open_summon_page_failed",
    };
  }

  let fpDraws = 0;
  let singleDraws = 0;
  let bannersScanned = 0;
  let emptyStreak = 0;
  let startFp = "";
  let drewThisBanner = false;

  while (!ctx.cancelled() && bannersScanned < maxBanners * 2 && fpDraws + singleDraws < maxTotal) {
    ctx.refresh();
    if (handleNetworkError(ctx)) continue;
    if (isStorageFull(ctx) || isEquipStorageFull(ctx)) {
      return stopForStorageFull(ctx, { fpDraws, singleDraws, bannersScanned });
    }
    if (!isSummonPage(ctx)) {
      ctx.log("error", "daily_summon: 巡检卡池时离开召唤页，fail-closed");
      return {
        ok: false,
        outcome: "failed",
        fpDraws,
        singleDraws,
        bannersScanned,
        reason: "left_summon_page",
      };
    }

    const bannerHash = ctx.imageFingerprint(SUMMON_ROI.bannerFp);
    if (!startFp) startFp = bannerHash;

    // 1) 同池连抽直到确认不再存在免费按钮
    let bannerDraws = 0;
    drewThisBanner = false;
    while (!ctx.cancelled() && bannerDraws < maxPerBanner && fpDraws + singleDraws < maxTotal) {
      const found = findEligibleFreeButton(ctx, drawFreeFp, drawFreeSingle);
      if (!found) break;
      ctx.log("info", `daily_summon: 命中免费${found.kind === "fp" ? "10连" : "1抽"} (${found.hit.name})`);
      ctx.tapHit(found.hit);
      ctx.sleep(1000);
      const res = confirmAndWaitResult(ctx);
      if (res === "storage_full") {
        return stopForStorageFull(ctx, { fpDraws, singleDraws, bannersScanned });
      }
      if (res === "timeout") {
        ctx.log("error", "daily_summon: 等待抽卡结果超时");
        return {
          ok: false,
          outcome: "failed",
          fpDraws,
          singleDraws,
          bannersScanned,
          reason: "draw_timeout",
        };
      }
      if (found.kind === "fp") fpDraws++;
      else singleDraws++;
      bannerDraws++;
      drewThisBanner = true;

      if (res === "main") {
        if (!openSummonPage(ctx)) {
          return {
            ok: false,
            outcome: "failed",
            fpDraws,
            singleDraws,
            bannersScanned,
            reason: "reopen_summon_failed",
          };
        }
        break;
      }
      const bannerRet = returnToCurrentBanner(ctx);
      if (bannerRet === "storage_full") {
        return {
          ok: false,
          outcome: "failed",
          fpDraws,
          singleDraws,
          bannersScanned,
          reason: "storage_full",
        };
      }
      if (bannerRet !== "ok") {
        return {
          ok: false,
          outcome: "failed",
          fpDraws,
          singleDraws,
          bannersScanned,
          reason: "return_banner_failed",
        };
      }
      ctx.refresh();
    }

    bannersScanned++;
    if (drewThisBanner) {
      // 本页抽过卡，重置空扫计数以保证后续所有卡池都能被复核完整一圈
      emptyStreak = 0;
    } else {
      emptyStreak++;
    }

    // 识别到剧情召唤蓝色「剧情」铭牌且已检查/抽完其免费1抽后，立即停止向左切换（不再空扫全部卡池）。
    if (ctx.match("summon/story_badge", SUMMON_TH.storyBadge, SUMMON_ROI.storyBadgePill) !== null) {
      ctx.log(
        "info",
        `daily_summon: 已识别到剧情召唤并完成检查，停止向左切换（扫描 ${bannersScanned} 页，免费10连 ${fpDraws} 次，免费1抽 ${singleDraws} 次）`,
      );
      break;
    }

    // 兜底停止条件：连续空扫达 maxBanners 或回到起始卡池指纹
    if (emptyStreak >= maxBanners || (bannersScanned >= 3 && !drewThisBanner && emptyStreak >= 2 && bannerHash === startFp)) {
      ctx.log(
        "info",
        `daily_summon: 卡池巡检完成（扫描 ${bannersScanned} 页，免费10连 ${fpDraws} 次，免费1抽 ${singleDraws} 次）`,
      );
      break;
    }

    // 优先命中左箭头模板点击（切池过渡或箭头呼吸动画可能短暂丢帧，最多重试 6 次），未命中则 fail-closed。
    let arrow: Hit | null = null;
    for (let t = 0; t < 6 && !arrow && !ctx.cancelled(); t++) {
      if (t > 0) {
        ctx.sleep(350);
        ctx.refresh();
      }
      arrow = ctx.match("summon/prev_arrow", SUMMON_TH.prevArrow, SUMMON_ROI.prevArrow);
    }
    if (!arrow) {
      ctx.log("error", "daily_summon: 未识别到左侧切卡池箭头 summon/prev_arrow，fail-closed");
      return {
        ok: false,
        outcome: "failed",
        fpDraws,
        singleDraws,
        bannersScanned,
        reason: "prev_arrow_missing",
      };
    }
    ctx.tapHit(arrow);
    ctx.sleep(850);
  }

  const returned = returnFromSummonToMain(ctx);
  if (!returned) {
    return {
      ok: false,
      outcome: "failed",
      fpDraws,
      singleDraws,
      bannersScanned,
      reason: "return_main_failed",
    };
  }
  const total = fpDraws + singleDraws;
  return {
    ok: true,
    outcome: total > 0 ? "drawn" : "already_done",
    fpDraws,
    singleDraws,
    bannersScanned,
  };
}

/** 兼容入口：仅抽免费友情 10 连（全卡池多池/同池多次）。 */
export function runDailyFreeFp(ctx: FlowContext): SummonOutcome {
  return runAllDailyFreeSummons(ctx, { drawFreeFp: true, drawFreeSingle: false }).outcome;
}

/** 兼容入口：仅抽免费 1 抽（全卡池多池）。 */
export function runDailyFreePermanent(ctx: FlowContext): SummonOutcome {
  return runAllDailyFreeSummons(ctx, { drawFreeFp: false, drawFreeSingle: true }).outcome;
}

export interface PaidStoryOptions {
  /** 必须显式为 true 才允许消耗 1 个有偿圣晶石。 */
  readonly paidStory?: boolean;
  readonly maxBanners?: number;
}

export interface LoopSummonOptions {
  /** 必须显式为 true 才允许消耗友情点或呼符。 */
  readonly confirmed?: boolean;
  readonly times?: number;
}

function isStoneShortage(ctx: FlowContext): boolean {
  return ctx.match("summon/stone_shortage", SUMMON_TH.storageFull, SUMMON_ROI.storageFull) !== null;
}

/**
 * 每日 1 石（有偿石单抽；移植自 task_daily.zig runDailyStory）。
 * 硬门控：仅当 opts.paidStory === true 时执行；默认拒绝触碰有偿石。
 */
export function runDailyPaidStory(ctx: FlowContext, opts?: PaidStoryOptions): DailySummonSummary {
  if (opts?.paidStory !== true) {
    ctx.log("warn", "daily_summon: 未显式启用 paid_story=true，拒绝消耗有偿圣晶石");
    return {
      ok: true,
      outcome: "skipped",
      fpDraws: 0,
      singleDraws: 0,
      bannersScanned: 0,
      reason: "paid_story_disabled",
    };
  }
  const maxBanners = Math.max(1, opts.maxBanners ?? 14);
  ctx.log("warn", "daily_summon: 执行每日 1 石（将消耗 1 个有偿圣晶石）");
  if (!openSummonPage(ctx)) {
    return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: 0, bannersScanned: 0, reason: "open_summon_page_failed" };
  }
  let bannersScanned = 0;
  let paidHit: Hit | null = null;
  for (let i = 0; i < maxBanners && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx)) continue;
    if (isStorageFull(ctx)) {
      return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: 0, bannersScanned, reason: "storage_full" };
    }
    bannersScanned++;
    paidHit = ctx.match("summon/paid_1", SUMMON_TH.button, SUMMON_ROI.buttons);
    if (paidHit) break;
    const arrow = ctx.match("summon/prev_arrow", SUMMON_TH.prevArrow, SUMMON_ROI.prevArrow);
    if (!arrow) break;
    ctx.tapHit(arrow);
    ctx.sleep(850);
  }
  if (!paidHit) {
    ctx.log("info", "daily_summon: 未发现每日 1 石按钮，幂等跳过");
    const ret = returnFromSummonToMain(ctx);
    return { ok: ret, outcome: ret ? "already_done" : "failed", fpDraws: 0, singleDraws: 0, bannersScanned };
  }
  ctx.tapHit(paidHit);
  ctx.sleep(1000);
  const res = confirmAndWaitResult(ctx);
  if (isStoneShortage(ctx)) {
    const ret = returnFromSummonToMain(ctx);
    return { ok: ret, outcome: ret ? "skipped" : "failed", fpDraws: 0, singleDraws: 0, bannersScanned, reason: "stone_shortage" };
  }
  if (res === "storage_full" || res === "timeout") {
    return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: 0, bannersScanned, reason: res };
  }
  const ret = res === "main" ? true : returnFromSummonToMain(ctx);
  return { ok: ret, outcome: ret ? "drawn" : "failed", fpDraws: 0, singleDraws: 1, bannersScanned };
}

/**
 * 友情池循环抽卡（需用户停在友情池页面；原 task_daily.runFp 为 stub，模板待维护后实机校准）。
 */
export function runFpPaidLoop(ctx: FlowContext, opts?: LoopSummonOptions): DailySummonSummary {
  if (opts?.confirmed !== true) {
    ctx.log("warn", "daily_summon: 未显式确认 confirmed=true，拒绝消耗友情点");
    return { ok: true, outcome: "skipped", fpDraws: 0, singleDraws: 0, bannersScanned: 0, reason: "fp_paid_not_confirmed" };
  }
  const times = Math.max(1, opts.times ?? 10);
  let draws = 0;
  for (let i = 0; i < times && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx)) {
      i--;
      continue;
    }
    if (isStorageFull(ctx)) {
      return { ok: false, outcome: "failed", fpDraws: draws, singleDraws: 0, bannersScanned: 1, reason: "storage_full" };
    }
    if (ctx.match("fpsummon", SUMMON_TH.title, SUMMON_ROI.title) === null) {
      ctx.log("error", "daily_summon: 当前不在友情池页面，停机保留现场（fail-closed）");
      return { ok: false, outcome: "failed", fpDraws: draws, singleDraws: 0, bannersScanned: 0, reason: "not_on_fp_banner" };
    }
    const btn = ctx.match("summon/fp1", SUMMON_TH.button, SUMMON_ROI.buttons);
    if (!btn) {
      ctx.log("warn", "daily_summon: 未命中友情池付费按钮 summon/fp1（待维护后实拍校准阈值），停机");
      return { ok: draws > 0, outcome: draws > 0 ? "drawn" : "failed", fpDraws: draws, singleDraws: 0, bannersScanned: 1, reason: "fp1_button_missing" };
    }
    ctx.tapHit(btn);
    ctx.sleep(1000);
    const res = confirmAndWaitResult(ctx);
    if (res === "storage_full" || res === "timeout") {
      return { ok: false, outcome: "failed", fpDraws: draws, singleDraws: 0, bannersScanned: 1, reason: res };
    }
    draws++;
    if (res === "main" || returnToCurrentBanner(ctx) !== "ok") {
      return { ok: false, outcome: "failed", fpDraws: draws, singleDraws: 0, bannersScanned: 1, reason: "return_banner_failed" };
    }
  }
  return { ok: true, outcome: draws > 0 ? "drawn" : "skipped", fpDraws: draws, singleDraws: 0, bannersScanned: 1 };
}

/**
 * 当前卡池自动抽呼符（原 task_daily.runTalisman 为骨架，不自动切池，模板待维护后实机校准）。
 */
export function runTalismanSummon(ctx: FlowContext, opts?: LoopSummonOptions): DailySummonSummary {
  if (opts?.confirmed !== true) {
    ctx.log("warn", "daily_summon: 未显式确认 confirmed=true，拒绝消耗呼符");
    return { ok: true, outcome: "skipped", fpDraws: 0, singleDraws: 0, bannersScanned: 0, reason: "talisman_not_confirmed" };
  }
  const times = Math.max(1, opts.times ?? 10);
  let draws = 0;
  for (let i = 0; i < times && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx)) {
      i--;
      continue;
    }
    if (isStorageFull(ctx)) {
      return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: "storage_full" };
    }
    if (isStoneShortage(ctx)) {
      return { ok: true, outcome: draws > 0 ? "drawn" : "skipped", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: "ticket_or_stone_shortage" };
    }
    if (!isSummonPage(ctx)) {
      ctx.log("error", "daily_summon: 当前不在召唤卡池页面，停机保留现场（fail-closed）");
      return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: draws, bannersScanned: 0, reason: "not_on_summon_page" };
    }
    const btn = ctx.matchAny(["summon/one_ticket", "summon/ticket1", "summon/ticket2"], SUMMON_TH.button, SUMMON_ROI.buttons);
    if (!btn) {
      ctx.log("warn", "daily_summon: 未命中呼符召唤按钮（待维护后实拍校准阈值），停机");
      return { ok: draws > 0, outcome: draws > 0 ? "drawn" : "failed", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: "ticket_button_missing" };
    }
    ctx.tapHit(btn);
    ctx.sleep(1000);
    const res = confirmAndWaitResult(ctx);
    if (isStoneShortage(ctx)) {
      return { ok: true, outcome: draws > 0 ? "drawn" : "skipped", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: "ticket_or_stone_shortage" };
    }
    if (res === "storage_full" || res === "timeout") {
      return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: res };
    }
    draws++;
    if (res === "main" || returnToCurrentBanner(ctx) !== "ok") {
      return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: "return_banner_failed" };
    }
  }
  return { ok: true, outcome: draws > 0 ? "drawn" : "skipped", fpDraws: 0, singleDraws: draws, bannersScanned: 1 };
}
