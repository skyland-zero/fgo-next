import type { FlowContext, Rect } from "../../types/fgo";
import { asBool, asEnum, asInt, asStr } from "./opts";
import { planEmberRefill } from "./ember_refill_plan";

// 种火补给闭环（TS 骨架）：
//   强化页 → 主界面 → 迦勒底之门 → 种火收集本 → 战斗（_shared/quest_prep.ts → Zig fgo.battle-once）
//   → 结算（_shared/settle.ts）→ 返回强化页由调用方继续强化。
// 友情召唤补给：主界面 → 召唤页 → 友情池循环抽卡（_shared/daily_summon.ts → runFpPaidLoop）→ 返回强化页。
// 缺 ember_loop/ 模板或适配层未校准时明确 fail-closed，不点击。
// 使用方 flow.json 需声明模板 "ember_loop/" 与 "chaldea_gate/" 等依赖（经 capabilities.json 校验）。

export const EMBER_DIFFICULTIES = ["extreme", "super", "senior", "intermediate", "beginner"] as const;
export type EmberDifficulty = (typeof EMBER_DIFFICULTIES)[number];

/** 种火收集本标准单场 AP 消耗（国服 1280×720 难度对应；如遇 AP 减半活动以实际画面为准）。 */
export const EMBER_DIFFICULTY_AP: Readonly<Record<EmberDifficulty, number>> = {
  extreme: 40,
  super: 40,
  senior: 30,
  intermediate: 20,
  beginner: 10,
};

export interface EmberFarmOptions {
  readonly difficulty: EmberDifficulty;
  readonly runsPerRefill: number;
  readonly allowApples: boolean;
  readonly apples: number;
  readonly appleKind: number;
  readonly maxApBudget: number;
  readonly maxTurn: number;
  readonly settleMs: number;
  readonly strategy: string;
  readonly battleProfile: string;
  readonly config: string;
  readonly plan: string;
  readonly battlePreset: string;
  readonly formationMode: string;
  readonly formationId: string;
  readonly formationFallbackAuto: boolean;
  readonly formationFallbackBuiltin: boolean;
}

export function parseEmberFarmOptions(raw: Record<string, unknown>): EmberFarmOptions {
  return {
    difficulty: asEnum(raw.ember_difficulty, EMBER_DIFFICULTIES, "extreme"),
    runsPerRefill: Math.max(1, asInt(raw.ember_runs_per_refill, 1)),
    allowApples: asBool(raw.ember_allow_apples, false),
    apples: Math.max(0, asInt(raw.ember_apples, 0)),
    appleKind: asInt(raw.ember_apple_kind, 0),
    maxApBudget: Math.max(0, asInt(raw.ember_max_ap_budget, 0)),
    maxTurn: Math.max(1, asInt(raw.max_turn, 40)),
    settleMs: Math.max(10_000, asInt(raw.settle_ms, 60_000)),
    strategy: asStr(raw.strategy, "auto"),
    battleProfile: asStr(raw.battle_profile, "fast"),
    config: asStr(raw.config, ""),
    plan: asStr(raw.plan, ""),
    battlePreset: asStr(raw.battle_preset, ""),
    formationMode: asStr(raw.formation_mode, "smart"),
    formationId: asStr(raw.formation_id, "1"),
    formationFallbackAuto: asBool(raw.formation_fallback_auto, false),
    formationFallbackBuiltin: asBool(raw.formation_fallback_builtin, false),
  };
}

export const EMBER_FARM_TMPL = {
  /** 迦勒底之门页签与标题（已有模板，仅用于确认所在页面）。 */
  gateTab: "chaldea_gate/主界面页签-迦勒底之门",
  gateTitle: "chaldea_gate/标题-迦勒底之门",
  /** 种火收集分类入口（待实机采集）。 */
  emberCategory: "ember_loop/ember_category",
  /** 种火本难度行/开始按钮/AP 不足弹窗（待实机采集）。 */
  difficultyRow: "ember_loop/difficulty_row",
  startButton: "ember_loop/start_btn",
  apRecovery: "tree/sapling_btn",
} as const;

export const EMBER_FARM_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 } as Rect,
} as const;

export const EMBER_FARM_TH = {
  /** 待实机正/负样本对拍后校准（SQDIFF_NORMED）。 */
  ui: 0.08,
} as const;

export type EmberRefillOutcome =
  | "farmed"
  | "pending_templates"
  | "pending_calibration"
  | "ap_empty"
  | "skipped"
  | "cancelled"
  | "failed";

export interface EmberRefillResult {
  readonly ok: boolean;
  readonly outcome: EmberRefillOutcome;
  readonly runsDone: number;
  readonly applesLeft: number;
  readonly reason?: string;
}

/** 只读预检：模板能否加载；缺失返回错误文本。 */
export function probeEmberFarmTemplates(ctx: FlowContext): string | null {
  try {
    ctx.refresh();
    ctx.match(EMBER_FARM_TMPL.gateTab, EMBER_FARM_TH.ui, EMBER_FARM_ROI.probe);
    ctx.match(EMBER_FARM_TMPL.emberCategory, EMBER_FARM_TH.ui, EMBER_FARM_ROI.probe);
    ctx.match(EMBER_FARM_TMPL.difficultyRow, EMBER_FARM_TH.ui, EMBER_FARM_ROI.probe);
    return null;
  } catch (e) {
    return String(e);
  }
}

/**
 * 骨架循环（适配层校准后启用）：
 * 当前调用前先由 probeEmberFarmTemplates 通过；导航适配函数 openEmberQuest 尚未实机校准，
 * 因此当前永远返回 pending_calibration，不执行任何导航/战斗点击。
 */
export function runEmberFarm(
  ctx: FlowContext,
  opts: EmberFarmOptions,
  apNow: number | null = null,
): EmberRefillResult {
  const missing = probeEmberFarmTemplates(ctx);
  if (missing) {
    return { ok: false, outcome: "pending_templates", runsDone: 0, applesLeft: opts.apples, reason: missing };
  }
  if (apNow === null) {
    ctx.log("warn", "ember_farm: AP 读取适配层尚未实机校准，无法执行种火补给规划（fail-closed，不点击）");
    return {
      ok: false,
      outcome: "pending_calibration",
      runsDone: 0,
      applesLeft: opts.apples,
      reason: "ember_loop AP 读取适配层待实机校准",
    };
  }
  const plan = planEmberRefill({
    ap: apNow,
    battleApCost: EMBER_DIFFICULTY_AP[opts.difficulty],
    applesLeft: opts.apples,
    maxRuns: opts.runsPerRefill,
    maxApBudget: opts.maxApBudget,
    allowApples: opts.allowApples,
  });
  if (!plan.ok) {
    ctx.log("warn", `ember_farm: ${plan.reason}，无法规划种火补给（fail-closed）`);
    return { ok: false, outcome: "failed", runsDone: 0, applesLeft: opts.apples, reason: plan.reason };
  }
  ctx.log(
    "warn",
    `ember_farm: ember_loop/ 模板预检通过，但导航/难度选择/AP 读取适配层尚未实机校准，骨架阶段不点击（planned_runs=${plan.runs}）`,
  );
  return {
    ok: false,
    outcome: "pending_calibration",
    runsDone: 0,
    applesLeft: opts.apples,
    reason: "ember_loop 导航与种火本适配层待实机校准",
  };
}

/** 友情召唤补给骨架：导航到友情池后复用 runFpPaidLoop；当前预检/适配层未校准前不点击。 */
export function runFpSummonRefill(
  ctx: FlowContext,
  opts?: { readonly confirmed?: boolean; readonly times?: number },
): { readonly ok: boolean; readonly outcome: "drawn" | "pending_calibration" | "skipped" | "failed"; readonly draws: number; readonly reason?: string } {
  if (opts?.confirmed !== true) {
    return { ok: true, outcome: "skipped", draws: 0, reason: "fp_paid_not_confirmed" };
  }
  return {
    ok: false,
    outcome: "pending_calibration",
    draws: 0,
    reason: "友情池导航/付费友情按钮适配层待实机校准（ember_loop/ 模板）",
  };
}
