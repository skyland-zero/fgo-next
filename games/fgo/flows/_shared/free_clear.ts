import type { FlowContext, Rect } from "../../types/fgo";
import { asBool, asInt, asStr } from "./opts";
import { navigateToQuest } from "./map_nav";
import { runQuestBattleTS } from "./quest_prep";
import { isMainInterface } from "./screen";
import { advanceSettlement } from "./settle";
import {
  FREE_CLEAR_CHAPTERS,
  FREE_CLEAR_LEDGER_FILE,
  createEmptyFirstClearLedger,
  evaluateFreeClearApGate,
  isQuestFirstCleared,
  markQuestFirstCleared,
  normalizeFirstClearLedger,
  parseChapterFilter,
  selectNextFreeClearQuest,
  shouldPauseOnConsecutiveNonZero,
  summarizeFreeClear,
  type FirstClearLedger,
  type FreeClearQuest,
} from "./free_clear_plan";

// 0 AP 自由本多章连清（TS 骨架，参考达·芬奇工房 cn_chapter_clear 流程）。
// 流程：台账选关 → map_nav 导航（Atlas questId）→ 进本前 0 AP 硬门控 → quest_prep → Zig fgo.battle-once
//       → settle → 确认 CLEAR/奖励领取 → 写 first_clear_ledger.json → 下一关。
// 缺 free_clear/ 模板或地图/标注未校准：非 dry_run 预检 fail-closed，不点击。
// 使用方 flow.json 需声明 "free_clear/" 等模板与 fgo.atlas-locate/fgo.nav-query/fgo.battle-once 等 native 白名单。

export interface FreeClearOptions {
  readonly chaptersText: string;
  readonly chapterKeys: readonly string[];
  readonly chapterErrors: readonly string[];
  readonly maxBattles: number;
  readonly maxConsecutiveNonZeroAp: number;
  readonly dryRun: boolean;
  readonly strategy: string;
  readonly battleProfile: string;
  readonly maxTurn: number;
  readonly config: string;
  readonly plan: string;
  readonly battlePreset: string;
  readonly formationMode: string;
  readonly formationId: string;
  readonly formationFallbackAuto: boolean;
  readonly formationFallbackBuiltin: boolean;
  readonly settleMs: number;
}

export function parseFreeClearOptions(raw: Record<string, unknown>): FreeClearOptions {
  const chaptersText = asStr(raw.chapters, "all");
  const parsed = parseChapterFilter(chaptersText);
  return {
    chaptersText,
    chapterKeys: parsed.keys,
    chapterErrors: parsed.errors,
    maxBattles: Math.max(0, asInt(raw.max_battles, 10)),
    maxConsecutiveNonZeroAp: Math.max(1, asInt(raw.max_consecutive_nonzero_ap, 3)),
    dryRun: asBool(raw.dry_run, false),
    strategy: asStr(raw.strategy, "auto"),
    battleProfile: asStr(raw.battle_profile, "fast"),
    maxTurn: Math.max(1, asInt(raw.max_turn, 40)),
    config: asStr(raw.config, ""),
    plan: asStr(raw.plan, ""),
    battlePreset: asStr(raw.battle_preset, ""),
    formationMode: asStr(raw.formation_mode, "smart"),
    formationId: asStr(raw.formation_id, "1"),
    formationFallbackAuto: asBool(raw.formation_fallback_auto, false),
    formationFallbackBuiltin: asBool(raw.formation_fallback_builtin, false),
    settleMs: Math.max(10_000, asInt(raw.settle_ms, 60_000)),
  };
}

export const FREE_CLEAR_TMPL = {
  /** 关卡详情/列表锚点与 0 AP 标识、CLEAR/首通已领标识（待实机采集）。 */
  questDetailAnchor: "free_clear/quest_detail_anchor",
  apZeroBadge: "free_clear/ap_zero_badge",
  clearedBadge: "free_clear/cleared_badge",
  claimButton: "free_clear/claim_button",
} as const;

export const FREE_CLEAR_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 } as Rect,
  attackBtn: { x: 1155, y: 635, w: 55, h: 47 } as Rect,
} as const;

export const FREE_CLEAR_TH = {
  /** 待实机正/负样本对拍后校准（SQDIFF_NORMED）。 */
  ui: 0.08,
} as const;

export type FreeClearOutcome =
  | "pending_templates"
  | "pending_calibration"
  | "invalid_config"
  | "dry_run"
  | "completed"
  | "paused"
  | "cancelled"
  | "failed";

export interface FreeClearRunResult {
  readonly ok: boolean;
  readonly outcome: FreeClearOutcome;
  readonly battlesDone: number;
  readonly skipped: number;
  readonly reason?: string;
}

function loadLedger(ctx: FlowContext): FirstClearLedger {
  const raw = ctx.readData(FREE_CLEAR_LEDGER_FILE);
  if (!raw) return createEmptyFirstClearLedger();
  try {
    return normalizeFirstClearLedger(JSON.parse(raw));
  } catch (_e) {
    return createEmptyFirstClearLedger();
  }
}

function saveLedger(ctx: FlowContext, ledger: FirstClearLedger): void {
  ctx.writeData(FREE_CLEAR_LEDGER_FILE, JSON.stringify(ledger));
}

/** 只读预检 free_clear/* 模板可加载；缺失返回错误文本。 */
export function probeFreeClearTemplates(ctx: FlowContext): string | null {
  try {
    ctx.refresh();
    ctx.match(FREE_CLEAR_TMPL.questDetailAnchor, FREE_CLEAR_TH.ui, FREE_CLEAR_ROI.probe);
    ctx.match(FREE_CLEAR_TMPL.apZeroBadge, FREE_CLEAR_TH.ui, FREE_CLEAR_ROI.probe);
    ctx.match(FREE_CLEAR_TMPL.clearedBadge, FREE_CLEAR_TH.ui, FREE_CLEAR_ROI.probe);
    return null;
  } catch (e) {
    return String(e);
  }
}

export interface FreeClearAdapters {
  /** 在当前帧实读 AP；无法识别返回 null。 */
  readAp(ctx: FlowContext): number | null;
  /** 在进入战斗前核验关卡详情 0 AP 标识（辅助确认）。 */
  hasZeroApBadge(ctx: FlowContext): boolean;
  /** 结算后确认关卡已 CLEAR / 首通奖励已领。 */
  confirmFirstClearReward(ctx: FlowContext): boolean;
}

/**
 * 骨架战斗循环（适配层校准后启用）：当前 runFreeClear 在预检后仍返回 pending_calibration。
 * 每关：navigateToQuest → 0 AP 硬门控 → quest_prep（Zig fgo.battle-once）→ settle → 奖励确认 → 写台账。
 */
export function runFreeClearBattleLoop(
  ctx: FlowContext,
  opts: FreeClearOptions,
  adapters: FreeClearAdapters,
  ledger: FirstClearLedger,
): FreeClearRunResult {
  const skipped: number[] = [];
  let battlesDone = 0;
  let consecutiveNonZero = 0;
  while (!ctx.cancelled() && (opts.maxBattles === 0 || battlesDone < opts.maxBattles)) {
    const next = selectNextFreeClearQuest(opts.chapterKeys, ledger, skipped);
    if (next.kind === "done") {
      return { ok: true, outcome: "completed", battlesDone, skipped: skipped.length, reason: next.reason };
    }
    const q = next.quest;
    const nav = navigateToQuest(ctx, {
      questId: q.questId,
      questName: q.name,
      expectedMaxAp: q.ap ?? undefined,
    });
    if (nav === "cancelled") return { ok: true, outcome: "cancelled", battlesDone, skipped: skipped.length };
    if (nav === "unavailable") {
      skipped.push(q.questId);
      ctx.log("warn", `free_clear: 关卡 ${q.questId}「${q.name}」导航不可用，跳过`);
      continue;
    }
    if (nav !== "arrived") {
      return { ok: false, outcome: "failed", battlesDone, skipped: skipped.length, reason: `nav_${nav}` };
    }

    // 进本前 0 AP 硬门控：AP 未识别暂停；非 0 跳过关卡并计入连续熔断。
    const ap = adapters.readAp(ctx);
    const gate = evaluateFreeClearApGate(ap);
    if (gate.action === "pause") {
      return { ok: false, outcome: "paused", battlesDone, skipped: skipped.length, reason: gate.reason };
    }
    if (gate.action === "skip" || !adapters.hasZeroApBadge(ctx)) {
      skipped.push(q.questId);
      consecutiveNonZero++;
      ctx.log("warn", `free_clear: 关卡 ${q.questId}「${q.name}」非 0 AP 或缺少 0 AP 标识，跳过（连续 ${consecutiveNonZero}）`);
      if (shouldPauseOnConsecutiveNonZero(consecutiveNonZero, opts.maxConsecutiveNonZeroAp)) {
        return { ok: false, outcome: "paused", battlesDone, skipped: skipped.length, reason: "consecutive_nonzero_ap" };
      }
      continue;
    }
    consecutiveNonZero = 0;

    const br = runQuestBattleTS(ctx, {
      questTitle: q.name,
      strategy: opts.strategy,
      battleProfile: opts.battleProfile,
      maxTurn: opts.maxTurn,
      config: opts.config,
      plan: opts.plan,
      preset: opts.battlePreset,
      apples: 0, // 0 AP 连清严禁吃苹果
      formationMode: opts.formationMode,
      formationId: opts.formationId,
      formationFallbackAuto: opts.formationFallbackAuto,
      formationFallbackBuiltin: opts.formationFallbackBuiltin,
    });
    if (br.outcome === "cancelled") return { ok: true, outcome: "cancelled", battlesDone, skipped: skipped.length };
    if (br.outcome !== "won") {
      return { ok: false, outcome: "failed", battlesDone, skipped: skipped.length, reason: `battle_${br.outcome}` };
    }
    battlesDone++;
    const settleRes = advanceSettlement(ctx, {
      timeoutMs: opts.settleMs,
      doneLabel: "自由关列表/主界面",
      isDonePage: (c) => isMainInterface(c),
      isNonSettlePage: (c) =>
        isMainInterface(c) || c.match("attack", 0.05, FREE_CLEAR_ROI.attackBtn) !== null,
    });
    if (settleRes === "stopped") {
      return { ok: false, outcome: "failed", battlesDone, skipped: skipped.length, reason: "settle_stopped" };
    }
    if (!adapters.confirmFirstClearReward(ctx)) {
      return { ok: false, outcome: "failed", battlesDone, skipped: skipped.length, reason: "reward_confirm_missing" };
    }
    ledger = markQuestFirstCleared(ledger, q.questId, new Date().toISOString());
    saveLedger(ctx, ledger);
    ctx.log("info", `free_clear: 已完成首通 quest=${q.questId}「${q.name}」`);
  }
  if (ctx.cancelled()) return { ok: true, outcome: "cancelled", battlesDone, skipped: skipped.length };
  return { ok: true, outcome: "completed", battlesDone, skipped: skipped.length };
}

/** 骨架入口：校验配置 + 台账/队列预检；非 dry_run 缺模板 fail-closed，模板存在但适配未校准仍需后续接入。 */
export function runFreeClear(ctx: FlowContext, opts: FreeClearOptions): FreeClearRunResult {
  ctx.log(
    "info",
    `free_clear: chapters="${opts.chaptersText}" parsed=${opts.chapterKeys.join(",") || "(none)"} max_battles=${opts.maxBattles} max_consecutive_nonzero_ap=${opts.maxConsecutiveNonZeroAp} dry_run=${opts.dryRun}`,
  );
  if (opts.chapterErrors.length > 0) {
    ctx.log("error", `free_clear: 配置错误: ${opts.chapterErrors.join("; ")}`);
    return { ok: false, outcome: "invalid_config", battlesDone: 0, skipped: 0, reason: opts.chapterErrors.join("; ") };
  }
  if (opts.chapterKeys.length === 0) {
    return { ok: false, outcome: "invalid_config", battlesDone: 0, skipped: 0, reason: "章节筛选为空" };
  }
  const ledger = loadLedger(ctx);
  const summary = summarizeFreeClear(opts.chapterKeys, ledger);
  ctx.log(
    "info",
    `free_clear: 队列 ${summary.totalQuests} 关，台账已清 ${summary.totalQuests - summary.remainingQuests}，剩余 ${summary.remainingQuests}（涉及 ${summary.chaptersRemaining} 章）；离线表共 ${FREE_CLEAR_CHAPTERS.length} 章`,
  );

  const missing = probeFreeClearTemplates(ctx);
  if (opts.dryRun) {
    if (missing) {
      ctx.log("info", `free_clear: dry_run（free_clear/ 模板待实机采集，仅校验配置与台账，不点击）：${missing}`);
    } else {
      const next = selectNextFreeClearQuest(opts.chapterKeys, ledger, []);
      ctx.log(
        "info",
        next.kind === "quest"
          ? `free_clear: dry_run 下一个目标 chapter=${next.chapter} quest=${next.quest.questId}「${next.quest.name}」ap=${next.quest.ap ?? "?"}`
          : `free_clear: dry_run 无可清关卡（${next.reason}）`,
      );
    }
    return { ok: true, outcome: "dry_run", battlesDone: 0, skipped: 0 };
  }
  if (missing) {
    ctx.log("warn", `free_clear: 模板预检未通过（free_clear/* 待实机采集，fail-closed，不点击）：${missing}`);
    return { ok: false, outcome: "pending_templates", battlesDone: 0, skipped: 0, reason: missing };
  }
  ctx.log("warn", "free_clear: 模板预检通过，但 0 AP 读取/奖励确认与多章导航适配层尚未实机校准，骨架阶段不点击");
  return {
    ok: false,
    outcome: "pending_calibration",
    battlesDone: 0,
    skipped: 0,
    reason: "free_clear 0 AP/奖励确认适配层待实机校准",
  };
}

export { isQuestFirstCleared as _freeClearIsLedgerDone };
