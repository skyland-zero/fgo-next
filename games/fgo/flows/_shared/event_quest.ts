import type { FlowContext, Rect } from "../../types/fgo";
import { asBool, asEnum, asInt, asStr } from "./opts";
import { runQuestBattleTS } from "./quest_prep";
import { parsePurchaseRules, type PurchaseRule } from "./shop_plan";
import { isMainInterface } from "./screen";
import { advanceSettlement, type SettlementGuard, type SettlementAdvanceResult } from "./settle";

// 通用活动流程（TS 骨架）。
// - 活动入口/任务页/选关识别等实机模板与适配器待按当期活动校准；
// - 战斗部分复用 _shared/quest_prep.ts → Zig fgo.battle-once，战后复用 _shared/settle.ts；
// - 不自动进活动商店兑换、不消耗活动货币；只允许识别明确的「领取」按钮。
// 使用方 flow.json 的 capabilities.templates 除共享依赖外需包含 "event_quest/"。

export const EVENT_QUEST_PRESETS = ["generic", "hell_trial", "raid"] as const;
export type EventQuestPreset = (typeof EVENT_QUEST_PRESETS)[number];

export interface EventQuestOptions {
  readonly eventPreset: EventQuestPreset;
  readonly questId: number;
  readonly questTitle: string;
  readonly runs: number;
  readonly apples: number;
  readonly appleKind: number;
  readonly claimEventMissions: boolean;
  readonly claimRewardBoard: boolean;
  readonly claimEventShop: boolean;
  readonly shopItemsText: string;
  readonly shopRules: readonly PurchaseRule[];
  readonly shopRuleErrors: readonly string[];
  readonly maxShopCurrency: number;
  readonly reserveCurrency: number;
  readonly shopDryRun: boolean;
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

export function parseEventQuestOptions(raw: Record<string, unknown>): EventQuestOptions {
  const shopItemsText = asStr(raw.shop_items, "");
  const shopParsed = parsePurchaseRules(shopItemsText);
  return {
    eventPreset: asEnum(raw.event_preset, EVENT_QUEST_PRESETS, "generic"),
    questId: Math.max(0, asInt(raw.quest_id, 0)),
    questTitle: asStr(raw.quest_title, "").trim(),
    runs: Math.max(0, asInt(raw.runs, 1)),
    apples: Math.max(0, asInt(raw.apples, 0)),
    appleKind: asInt(raw.apple_kind, 0),
    claimEventMissions: asBool(raw.claim_event_missions, true),
    claimRewardBoard: asBool(raw.claim_reward_board, true),
    claimEventShop: asBool(raw.claim_event_shop, false),
    shopItemsText,
    shopRules: shopParsed.rules,
    shopRuleErrors: shopParsed.errors,
    maxShopCurrency: Math.max(0, asInt(raw.max_shop_currency, 0)),
    reserveCurrency: Math.max(0, asInt(raw.reserve_currency, 0)),
    shopDryRun: asBool(raw.shop_dry_run, true),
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

export const EVENT_QUEST_TMPL = {
  /** 主界面/活动页事件入口锚点（待实机采集）。 */
  entryAnchor: "event_quest/entry_anchor",
  /** 当前活动页/活动关卡列表锚点。 */
  pageAnchor: "event_quest/page_anchor",
  /** 活动任务页入口与可领取奖励按钮。 */
  missionEntry: "event_quest/mission_entry",
  claimButton: "event_quest/claim_button",
  claimAllButton: "event_quest/claim_all_button",
  /** 活动关卡锁定/未开放标识（不可点击）。 */
  questLocked: "event_quest/quest_locked",
} as const;

export const EVENT_QUEST_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 } as Rect,
  attackBtn: { x: 1155, y: 635, w: 55, h: 47 } as Rect,
} as const;

export const EVENT_QUEST_TH = {
  /** 待实机正/负样本对拍后校准（SQDIFF_NORMED）。 */
  ui: 0.08,
} as const;

export type EventQuestReadinessReason =
  | "ok"
  | "missing_target"
  | "templates_pending"
  | "calibration_pending";

export interface EventQuestReadiness {
  readonly ok: boolean;
  readonly reason: EventQuestReadinessReason;
  readonly detail?: string;
}

/** 只读预检：目标参数 + 活动页锚点模板；缺模板 fail-closed，不点击。 */
export function probeEventQuest(ctx: FlowContext, opts: EventQuestOptions): EventQuestReadiness {
  if (opts.questId <= 0 && !opts.questTitle) {
    return {
      ok: false,
      reason: "missing_target",
      detail: "需提供 quest_id 或 quest_title 以定位活动关卡",
    };
  }
  try {
    ctx.refresh();
    ctx.match(EVENT_QUEST_TMPL.pageAnchor, EVENT_QUEST_TH.ui, EVENT_QUEST_ROI.probe);
  } catch (e) {
    return { ok: false, reason: "templates_pending", detail: String(e) };
  }
  return {
    ok: false,
    reason: "calibration_pending",
    detail: "活动入口/任务页/活动选关适配器待按当期活动实机校准",
  };
}

export interface EventQuestAdapters {
  /** 从当前活动页/关卡列表选目标关卡；必须有识别证据，失败返回 false。 */
  openOrSelectQuest(ctx: FlowContext, opts: EventQuestOptions): boolean;
  /** 仅点击明确识别的活动任务领取按钮；商店兑换不在此接口范围。 */
  claimEventMissions(ctx: FlowContext): boolean;
  /** 可选：活动点数/奖励阶梯明确领取按钮逐页领取（缺模板/未校准不得伪造实现）。 */
  claimRewardBoard?: (ctx: FlowContext, opts: EventQuestOptions) => boolean;
  /** 可选：活动白名单商店购买（复用 _shared/shop_plan.ts；默认关闭，必须显式开启且非 dry_run）。 */
  runEventShop?: (ctx: FlowContext, opts: EventQuestOptions) => boolean;
}

export type EventQuestOutcome =
  | "pending_templates"
  | "pending_calibration"
  | "completed"
  | "ap_empty"
  | "stopped"
  | "cancelled"
  | "failed";

export interface EventQuestRunResult {
  readonly ok: boolean;
  readonly outcome: EventQuestOutcome;
  readonly battlesDone: number;
  readonly reason?: string;
}

function eventPageVisible(ctx: FlowContext): boolean {
  try {
    return ctx.match(EVENT_QUEST_TMPL.pageAnchor, EVENT_QUEST_TH.ui, EVENT_QUEST_ROI.probe) !== null;
  } catch (_e) {
    return false;
  }
}

/**
 * 活动战斗外层循环骨架：
 * 活动选关适配器 → runQuestBattleTS（战前 TS + Zig fgo.battle-once）→ settle（可选满羁绊守卫）→ 领活动任务。
 * 当前不走活动商店兑换。
 */
export function runEventQuestBattleLoop(
  ctx: FlowContext,
  opts: EventQuestOptions,
  adapters: EventQuestAdapters,
  bondGuard?: SettlementGuard,
): EventQuestRunResult {
  let applesLeft = opts.apples;
  let done = 0;
  while (!ctx.cancelled() && (opts.runs === 0 || done < opts.runs)) {
    if (!adapters.openOrSelectQuest(ctx, opts)) {
      return { ok: false, outcome: "failed", battlesDone: done, reason: "event_quest_select_failed" };
    }

    const br = runQuestBattleTS(ctx, {
      questTitle: opts.questTitle,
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
    if (br.outcome === "ap_empty") return { ok: true, outcome: "ap_empty", battlesDone: done };
    if (br.outcome === "cancelled") return { ok: true, outcome: "cancelled", battlesDone: done };
    if (br.outcome !== "won") {
      return { ok: false, outcome: "failed", battlesDone: done, reason: `battle_${br.outcome}` };
    }
    done++;

    const settleRes: SettlementAdvanceResult = advanceSettlement(ctx, {
      timeoutMs: opts.settleMs,
      doneLabel: "活动关卡列表/主界面",
      isDonePage: (c) => isMainInterface(c) || eventPageVisible(c),
      isNonSettlePage: (c) =>
        isMainInterface(c) ||
        c.match("attack", 0.05, EVENT_QUEST_ROI.attackBtn) !== null,
      beforeAdvance: bondGuard,
    });
    if (settleRes === "stopped") {
      return { ok: true, outcome: "stopped", battlesDone: done, reason: "bond_stop" };
    }
    if (opts.claimEventMissions) {
      if (!adapters.claimEventMissions(ctx)) {
        ctx.log("warn", "event_quest: 活动任务领取未执行/未识别到可领按钮，继续后续战斗");
      }
    }
    if (opts.claimRewardBoard) {
      if (!adapters.claimRewardBoard || !adapters.claimRewardBoard(ctx, opts)) {
        ctx.log("warn", "event_quest: 活动点数/奖励阶梯领取未执行/未识别到可领按钮，继续后续战斗");
      }
    }
  }
  if (ctx.cancelled()) return { ok: true, outcome: "cancelled", battlesDone: done };

  if (opts.claimEventShop) {
    if (opts.shopRuleErrors.length > 0) {
      return { ok: false, outcome: "failed", battlesDone: done, reason: `shop_rules_invalid:${opts.shopRuleErrors.join(";")}` };
    }
    if (opts.shopRules.length === 0) {
      return { ok: false, outcome: "failed", battlesDone: done, reason: "event_shop_empty_whitelist" };
    }
    if (opts.shopDryRun) {
      ctx.log(
        "info",
        `event_quest: shop dry_run（活动白名单 ${opts.shopRules.map((r) => `${r.key}:${r.maxQuantity}`).join(",")}；max_shop_currency=${opts.maxShopCurrency} reserve_currency=${opts.reserveCurrency}），不执行兑换`,
      );
    } else if (!adapters.runEventShop || !adapters.runEventShop(ctx, opts)) {
      return { ok: false, outcome: "failed", battlesDone: done, reason: "event_shop_adapter_not_ready" };
    }
  }
  return { ok: true, outcome: "completed", battlesDone: done };
}

/** 骨架入口：只做预检，未完成实机校准前不执行任何点击。 */
export function runEventQuest(ctx: FlowContext, opts: EventQuestOptions): EventQuestRunResult {
  ctx.log(
    "info",
    `event_quest: preset=${opts.eventPreset} quest_id=${opts.questId} quest_title="${opts.questTitle}" runs=${opts.runs} strategy=${opts.strategy} profile=${opts.battleProfile} apples=${opts.apples} dry_run=${opts.dryRun}`,
  );
  const ready = probeEventQuest(ctx, opts);
  if (!ready.ok) {
    if (ready.reason === "templates_pending") {
      ctx.log("warn", `event_quest: 活动模板预检未通过（待实机采集 event_quest/ 模板，fail-closed）：${ready.detail ?? ""}`);
      return { ok: false, outcome: "pending_templates", battlesDone: 0, reason: ready.detail };
    }
    if (ready.reason === "calibration_pending") {
      ctx.log("warn", `event_quest: ${ready.detail ?? "活动适配器待实机校准"}，骨架阶段不点击`);
      return { ok: false, outcome: "pending_calibration", battlesDone: 0, reason: ready.detail };
    }
    return { ok: false, outcome: "failed", battlesDone: 0, reason: ready.detail };
  }
  return { ok: false, outcome: "pending_calibration", battlesDone: 0, reason: ready.detail };
}
