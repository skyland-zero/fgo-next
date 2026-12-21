import type { FlowContext, Rect } from "../../types/fgo";
import { navigateToQuest } from "./map_nav";
import { getNavQuest } from "./nav_data";
import { asBool, asInt, asStr } from "./opts";
import { runQuestBattleTS } from "./quest_prep";
import { isMainInterface } from "./screen";
import { advanceSettlement, type SettlementGuard, type SettlementAdvanceResult } from "./settle";
import { ORDEAL_SPOT_OVERRIDES } from "./special_nav";
import {
  planStormPodBudget,
  parseStormPodPolicy,
  type StormPodBudgetPlan,
  type StormPodCost,
  type StormPodPolicy,
} from "./storm_pod";

// 白纸化地球（Ordeal Call）日常战斗（TS 骨架）。
// 编排：TS 用 map_nav + Atlas 定位到白纸化地球地标/关卡 → 风暴罐预算门控 →
//       runQuestBattleTS（TS 战前 + Zig fgo.battle-once）→ settle（可选满羁绊守卫）→ 下一场。
// 当前白纸化地球地标覆写表 ORDEAL_SPOT_OVERRIDES 为空且专用模板未采集，
// 预检会 fail-closed 停止，不执行任何战斗/导航点击。
// 使用方 flow.json 的 capabilities.templates 除共享依赖外需包含 "ordeal_call/" 与 "storm_pod/"。

export const ORDEAL_CALL_DEFAULT_WAR_ID = 401;

export interface OrdealCallOptions {
  readonly warId: number;
  readonly questId: number;
  readonly spotId: number;
  readonly spotName: string;
  readonly questTitle: string;
  readonly runs: number;
  readonly podPolicy: StormPodPolicy;
  readonly minPods: number;
  readonly reservePods: number;
  readonly apples: number;
  readonly appleKind: number;
  readonly dryRun: boolean;
  readonly strategy: string;
  readonly battleProfile: string;
  readonly maxTurn: number;
  readonly config: string;
  readonly plan: string;
  readonly battlePreset: string;
  readonly skills: string;
  readonly supportTemplate: string;
  readonly formationMode: string;
  readonly formationId: string;
  readonly formationFallbackAuto: boolean;
  readonly formationFallbackBuiltin: boolean;
  readonly settleMs: number;
}

export function parseOrdealCallOptions(raw: Record<string, unknown>): OrdealCallOptions {
  return {
    warId: Math.max(1, asInt(raw.war_id, ORDEAL_CALL_DEFAULT_WAR_ID)),
    questId: Math.max(0, asInt(raw.quest_id, 0)),
    spotId: Math.max(0, asInt(raw.spot_id, 0)),
    spotName: asStr(raw.spot_name, "").trim(),
    questTitle: asStr(raw.quest_title, "").trim(),
    runs: Math.max(0, asInt(raw.runs, 0)),
    podPolicy: parseStormPodPolicy(raw.pod_policy, "any"),
    minPods: Math.max(0, asInt(raw.min_pods, 3)),
    reservePods: Math.max(0, asInt(raw.reserve_pods, 0)),
    apples: Math.max(0, asInt(raw.apples, 0)),
    appleKind: asInt(raw.apple_kind, 0),
    dryRun: asBool(raw.dry_run, false),
    strategy: asStr(raw.strategy, "auto"),
    battleProfile: asStr(raw.battle_profile, "fast"),
    maxTurn: Math.max(1, asInt(raw.max_turn, 40)),
    config: asStr(raw.config, ""),
    plan: asStr(raw.plan, ""),
    battlePreset: asStr(raw.battle_preset, ""),
    skills: asStr(raw.skills, ""),
    supportTemplate: asStr(raw.support_template, ""),
    formationMode: asStr(raw.formation_mode, "smart"),
    formationId: asStr(raw.formation_id, "1"),
    formationFallbackAuto: asBool(raw.formation_fallback_auto, false),
    formationFallbackBuiltin: asBool(raw.formation_fallback_builtin, false),
    settleMs: Math.max(10_000, asInt(raw.settle_ms, 60_000)),
  };
}

export const ORDEAL_CALL_TMPL = {
  /** 白纸化地球/Ordeal Call 活动页入口锚点（待实机采集）。 */
  entryAnchor: "ordeal_call/entry_anchor",
  /** 白纸化地球自由关卡列表锚点。 */
  questListAnchor: "ordeal_call/quest_list_anchor",
  /** 风暴罐消耗确认弹窗标题与确认/取消按钮（待实机采集）。 */
  podPopupTitle: "ordeal_call/pod_popup_title",
  podConfirm: "ordeal_call/pod_confirm",
  podCancel: "ordeal_call/pod_cancel",
} as const;

export const ORDEAL_CALL_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 } as Rect,
  attackBtn: { x: 1155, y: 635, w: 55, h: 47 } as Rect,
} as const;

export const ORDEAL_CALL_TH = {
  /** 待实机正/负样本对拍后校准（SQDIFF_NORMED）。 */
  ui: 0.08,
} as const;

export type OrdealCallReadinessReason =
  | "ok"
  | "missing_target"
  | "quest_not_found"
  | "spot_override_pending"
  | "templates_pending"
  | "calibration_pending";

export interface OrdealCallReadiness {
  readonly ok: boolean;
  readonly reason: OrdealCallReadinessReason;
  readonly detail?: string;
  readonly warId: number;
  readonly spotId: number;
  readonly questName: string;
  readonly expectedMaxAp?: number;
}

/**
 * 只读预检：解析 Atlas questId/spotId、核验白纸化地球地标覆写与模板。
 * 任何一步缺失都返回 ok=false；不执行点击。
 */
export function probeOrdealCallReadiness(ctx: FlowContext, opts: OrdealCallOptions): OrdealCallReadiness {
  let warId = opts.warId;
  let spotId = opts.spotId;
  let questName = opts.questTitle;
  let expectedMaxAp: number | undefined;

  if (opts.questId > 0) {
    const ql = getNavQuest(ctx, opts.questId);
    if (!ql || !ql.found || !ql.quest || !ql.spot) {
      return {
        ok: false,
        reason: "quest_not_found",
        detail: `world_nav 未找到 quest_id=${opts.questId}`,
        warId,
        spotId,
        questName,
      };
    }
    spotId = ql.spot.id;
    if (ql.warId !== undefined) warId = ql.warId;
    if (!questName) questName = ql.quest.name;
    if (ql.quest.consume >= 0) expectedMaxAp = ql.quest.consume;
  }

  if (spotId <= 0 && !questName) {
    return {
      ok: false,
      reason: "missing_target",
      detail: "需提供 quest_id 或 spot_id/quest_title 以定位白纸化地球关卡",
      warId,
      spotId,
      questName,
    };
  }
  if (spotId <= 0) {
    return {
      ok: false,
      reason: "spot_override_pending",
      detail: "未解析到 spotId，无法核验白纸化地球地标覆写（请传 quest_id 或 spot_id）",
      warId,
      spotId,
      questName,
      expectedMaxAp,
    };
  }
  if (!ORDEAL_SPOT_OVERRIDES[spotId]) {
    ctx.log(
      "warn",
      `ordeal_call: 白纸化地球 spot=${spotId} 尚未登记 ORDEAL_SPOT_OVERRIDES，fail-closed（待实机校准）`,
    );
    return {
      ok: false,
      reason: "spot_override_pending",
      detail: `spot=${spotId} 尚未登记 ORDEAL_SPOT_OVERRIDES`,
      warId,
      spotId,
      questName,
      expectedMaxAp,
    };
  }

  try {
    ctx.refresh();
    ctx.match(ORDEAL_CALL_TMPL.questListAnchor, ORDEAL_CALL_TH.ui, ORDEAL_CALL_ROI.probe);
  } catch (e) {
    return {
      ok: false,
      reason: "templates_pending",
      detail: String(e),
      warId,
      spotId,
      questName,
      expectedMaxAp,
    };
  }
  return {
    ok: false,
    reason: "calibration_pending",
    detail: "白纸化地球选关/风暴罐消耗弹窗适配待实机校准",
    warId,
    spotId,
    questName,
    expectedMaxAp,
  };
}

export interface OrdealCallPodProbe {
  readonly ok: boolean;
  readonly podCount: number | null;
  readonly podCost: StormPodCost;
  readonly reason?: string;
}

export interface OrdealCallAdapters {
  /** 进本前探测当前风暴罐持有数与本次消耗 0/1；不明确必须返回 unknown/ok=false。 */
  probePod(ctx: FlowContext, opts: OrdealCallOptions): OrdealCallPodProbe;
}

export type OrdealCallOutcome =
  | "pending_templates"
  | "pending_calibration"
  | "unavailable"
  | "dry_run"
  | "completed"
  | "ap_empty"
  | "skipped"
  | "stopped"
  | "cancelled"
  | "failed";

export interface OrdealCallRunResult {
  readonly ok: boolean;
  readonly outcome: OrdealCallOutcome;
  readonly battlesDone: number;
  readonly reason?: string;
  readonly podPlan?: StormPodBudgetPlan;
}

/**
 * 白纸化地球战斗外层循环骨架：
 * map_nav（Atlas 白纸化地球覆写）→ 风暴罐预算门控 → runQuestBattleTS（TS 战前 + Zig fgo.battle-once）
 * → settle（可选满羁绊守卫）→ 下一场重新导航。
 */
export function runOrdealCallBattleLoop(
  ctx: FlowContext,
  opts: OrdealCallOptions,
  readiness: OrdealCallReadiness,
  adapters: OrdealCallAdapters,
  bondGuard?: SettlementGuard,
): OrdealCallRunResult {
  let applesLeft = opts.apples;
  let done = 0;
  while (!ctx.cancelled() && (opts.runs === 0 || done < opts.runs)) {
    const nav = navigateToQuest(ctx, {
      warId: readiness.warId,
      questId: opts.questId > 0 ? opts.questId : undefined,
      spotId: readiness.spotId > 0 ? readiness.spotId : undefined,
      spotName: opts.spotName || undefined,
      questName: readiness.questName || undefined,
      expectedMaxAp: readiness.expectedMaxAp,
    });
    if (nav === "unavailable") {
      return { ok: false, outcome: "unavailable", battlesDone: done, reason: "ordeal_nav_unavailable" };
    }
    if (nav === "cancelled") return { ok: true, outcome: "cancelled", battlesDone: done };
    if (nav !== "arrived") {
      return { ok: false, outcome: "failed", battlesDone: done, reason: `ordeal_nav_${nav}` };
    }

    const pod = adapters.probePod(ctx, opts);
    if (!pod.ok) {
      return { ok: false, outcome: "failed", battlesDone: done, reason: pod.reason ?? "pod_probe_failed" };
    }
    const remaining = opts.runs === 0 ? 0 : opts.runs - done;
    const plan = planStormPodBudget({
      held: pod.podCount,
      cost: pod.podCost,
      policy: opts.podPolicy,
      minPods: opts.minPods,
      reservePods: opts.reservePods,
      requestedRuns: remaining,
    });
    if (plan.skip) {
      ctx.log("info", `ordeal_call: 风暴罐策略跳过 reason=${plan.reason} held=${pod.podCount ?? "未知"} cost=${pod.podCost}`);
      return { ok: true, outcome: "skipped", battlesDone: done, reason: plan.reason, podPlan: plan };
    }
    if (opts.dryRun) {
      ctx.log(
        "info",
        `ordeal_call: dry_run held=${pod.podCount ?? "未知"} cost=${pod.podCost} allowedRuns=${plan.allowedRuns} reason=${plan.reason}`,
      );
      return { ok: true, outcome: "dry_run", battlesDone: done, podPlan: plan };
    }

    const br = runQuestBattleTS(ctx, {
      questTitle: opts.questTitle || readiness.questName,
      strategy: opts.strategy,
      battleProfile: opts.battleProfile,
      maxTurn: opts.maxTurn,
      config: opts.config,
      plan: opts.plan,
      preset: opts.battlePreset,
      skills: opts.skills,
      supportTemplate: opts.supportTemplate,
      apples: applesLeft,
      appleKind: opts.appleKind,
      formationMode: opts.formationMode,
      formationId: opts.formationId,
      formationFallbackAuto: opts.formationFallbackAuto,
      formationFallbackBuiltin: opts.formationFallbackBuiltin,
    });
    applesLeft = br.applesLeft;
    if (br.outcome === "ap_empty") return { ok: true, outcome: "ap_empty", battlesDone: done, podPlan: plan };
    if (br.outcome === "cancelled") return { ok: true, outcome: "cancelled", battlesDone: done, podPlan: plan };
    if (br.outcome !== "won") {
      return { ok: false, outcome: "failed", battlesDone: done, reason: `battle_${br.outcome}`, podPlan: plan };
    }
    done++;

    const settleRes: SettlementAdvanceResult = advanceSettlement(ctx, {
      timeoutMs: opts.settleMs,
      doneLabel: "白纸化地球关卡列表/主界面",
      isDonePage: (c) =>
        isMainInterface(c) ||
        c.match("map/quest_enter", 0.04, { x: 850, y: 120, w: 420, h: 180 }) !== null,
      isNonSettlePage: (c) =>
        isMainInterface(c) ||
        c.match("attack", 0.05, ORDEAL_CALL_ROI.attackBtn) !== null,
      beforeAdvance: bondGuard,
    });
    if (settleRes === "stopped") {
      return { ok: true, outcome: "stopped", battlesDone: done, reason: "bond_stop", podPlan: plan };
    }
  }
  if (ctx.cancelled()) return { ok: true, outcome: "cancelled", battlesDone: done };
  return { ok: true, outcome: "completed", battlesDone: done };
}

/** 骨架入口：只做只读预检，未实机校准前不执行任何导航/战斗点击。 */
export function runOrdealCall(
  ctx: FlowContext,
  opts: OrdealCallOptions,
  adapters: OrdealCallAdapters,
  bondGuard?: SettlementGuard,
): OrdealCallRunResult {
  ctx.log(
    "info",
    `ordeal_call: war_id=${opts.warId} quest_id=${opts.questId} spot_id=${opts.spotId} spot_name="${opts.spotName}" quest_title="${opts.questTitle}" runs=${opts.runs} pod_policy=${opts.podPolicy} min_pods=${opts.minPods} reserve_pods=${opts.reservePods} apples=${opts.apples} dry_run=${opts.dryRun}`,
  );
  const ready = probeOrdealCallReadiness(ctx, opts);
  if (!ready.ok) {
    if (ready.reason === "templates_pending") {
      ctx.log("warn", `ordeal_call: 白纸化地球模板预检未通过（待实机采集 ordeal_call/ 与 storm_pod/ 模板，fail-closed）：${ready.detail ?? ""}`);
      return { ok: false, outcome: "pending_templates", battlesDone: 0, reason: ready.detail };
    }
    if (ready.reason === "calibration_pending") {
      ctx.log("warn", `ordeal_call: ${ready.detail ?? "白纸化地球适配器待实机校准"}，骨架阶段不点击`);
      return { ok: false, outcome: "pending_calibration", battlesDone: 0, reason: ready.detail };
    }
    if (ready.reason === "spot_override_pending") {
      return { ok: false, outcome: "unavailable", battlesDone: 0, reason: ready.detail };
    }
    return { ok: false, outcome: "failed", battlesDone: 0, reason: ready.detail };
  }
  return runOrdealCallBattleLoop(ctx, opts, ready, adapters, bondGuard);
}
