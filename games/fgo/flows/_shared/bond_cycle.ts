import type { FlowContext, Rect } from "../../types/fgo";
import {
  createBondStopGuard,
  probeBondStopTemplates,
  type BondMaxEvent,
} from "./bond_stop";
import { asBool, asEnum, asInt, asStr } from "./opts";
import { runQuestBattleTS } from "./quest_prep";
import { isMainInterface } from "./screen";
import { advanceSettlement } from "./settle";

// 梦火续杯 / 羁绊轮换（TS 骨架，参考达·芬奇工房 cn_bond_rotation / cn_bond_game / cn_bond_workflow）。
// - 复用 bond_stop 结算观察：命中目标 MAX 时不立即停，由 onTargetMax 记录事件并继续推进结算；
// - 结算结束后执行动作：dreamfire（显式白名单 + 梦火库存/保留 + 使用上限）或 rotate（按候选顺序换人）；
// - 任意资格不明、模板缺失、动作复核失败均 fail-closed，保留现场；
// - 账本 bond_cycle_ledger.json 记录梦火使用与轮换历史。
// 使用方 flow.json 模板需包含 "bond_cycle/" 与 "bond_stop/"。

export const BOND_CYCLE_LEDGER_FILE = "bond_cycle_ledger.json";
export const BOND_CYCLE_ACTIONS = ["dreamfire", "rotate"] as const;
export type BondCycleAction = (typeof BOND_CYCLE_ACTIONS)[number];

/** 解析显式从者 ID 列表（逗号/空格分隔，仅保留数字串）。 */
export function parseIdList(text: string): string[] {
  const out: string[] = [];
  for (const part of text.split(/[^0-9A-Za-z_]+/)) {
    const k = part.trim();
    if (k && /^[0-9]+$/.test(k) && out.indexOf(k) < 0) out.push(k);
  }
  return out;
}

export interface BondCycleOptions {
  readonly action: BondCycleAction;
  readonly allowedServants: readonly string[];
  readonly rotateCandidates: readonly string[];
  readonly dreamfireMax: number;
  readonly dreamfireReserve: number;
  readonly stopOnBondCe: boolean;
  readonly maxBattles: number;
  readonly questTitle: string;
  readonly settleMs: number;
  readonly maxTurn: number;
  readonly strategy: string;
  readonly battleProfile: string;
  readonly config: string;
  readonly plan: string;
  readonly battlePreset: string;
  readonly supportTemplate: string;
  readonly skills: string;
  readonly formationMode: string;
  readonly formationId: string;
  readonly formationFallbackAuto: boolean;
  readonly formationFallbackBuiltin: boolean;
}

export function parseBondCycleOptions(raw: Record<string, unknown>): BondCycleOptions {
  return {
    action: asEnum(raw.bond_action, BOND_CYCLE_ACTIONS, "dreamfire"),
    allowedServants: parseIdList(asStr(raw.bond_servants, "")),
    rotateCandidates: parseIdList(asStr(raw.bond_rotate_candidates, "")),
    dreamfireMax: Math.max(1, asInt(raw.dreamfire_max, 1)),
    dreamfireReserve: Math.max(0, asInt(raw.dreamfire_reserve, 0)),
    stopOnBondCe: asBool(raw.stop_on_bond_ce, true),
    maxBattles: Math.max(0, asInt(raw.max_battles, 1)),
    questTitle: asStr(raw.quest_title, ""),
    settleMs: Math.max(10_000, asInt(raw.settle_ms, 60_000)),
    maxTurn: Math.max(1, asInt(raw.max_turn, 40)),
    strategy: asStr(raw.strategy, "auto"),
    battleProfile: asStr(raw.battle_profile, "fast"),
    config: asStr(raw.config, ""),
    plan: asStr(raw.plan, ""),
    battlePreset: asStr(raw.battle_preset, ""),
    supportTemplate: asStr(raw.support_template, ""),
    skills: asStr(raw.skills, ""),
    formationMode: asStr(raw.formation_mode, "smart"),
    formationId: asStr(raw.formation_id, "1"),
    formationFallbackAuto: asBool(raw.formation_fallback_auto, false),
    formationFallbackBuiltin: asBool(raw.formation_fallback_builtin, false),
  };
}

export interface BondCycleLedger {
  readonly version: number;
  readonly dreamfire: Readonly<Record<string, number>>;
  readonly rotations: readonly { readonly from: string; readonly to: string }[];
}

export function createEmptyBondCycleLedger(): BondCycleLedger {
  return { version: 1, dreamfire: {}, rotations: [] };
}

export function normalizeBondCycleLedger(raw: unknown): BondCycleLedger {
  if (!raw || typeof raw !== "object") return createEmptyBondCycleLedger();
  const o = raw as Record<string, unknown>;
  const dreamfire: Record<string, number> = {};
  if (o.dreamfire && typeof o.dreamfire === "object") {
    for (const k of Object.keys(o.dreamfire as Record<string, unknown>)) {
      if (!/^\d+$/.test(k)) continue;
      const v = (o.dreamfire as Record<string, unknown>)[k];
      if (typeof v === "number" && Number.isFinite(v) && v > 0) dreamfire[k] = Math.trunc(v);
    }
  }
  const rotations: { from: string; to: string }[] = [];
  if (Array.isArray(o.rotations)) {
    for (const item of o.rotations) {
      if (!item || typeof item !== "object") continue;
      const ro = item as Record<string, unknown>;
      if (typeof ro.from === "string" && typeof ro.to === "string") {
        rotations.push({ from: ro.from, to: ro.to });
      }
    }
  }
  return { version: 1, dreamfire, rotations };
}

export function recordDreamfireUsed(ledger: BondCycleLedger, servantId: string): BondCycleLedger {
  const dreamfire: Record<string, number> = { ...ledger.dreamfire };
  dreamfire[servantId] = (dreamfire[servantId] ?? 0) + 1;
  return { version: 1, dreamfire, rotations: ledger.rotations };
}

export function recordRotation(ledger: BondCycleLedger, from: string, to: string): BondCycleLedger {
  return {
    version: 1,
    dreamfire: ledger.dreamfire,
    rotations: [...ledger.rotations, { from, to }],
  };
}

export interface DreamfireEligibilityInput {
  readonly servantId: string;
  readonly allowedServantIds: readonly string[];
  readonly usedCount: number;
  readonly maxPerServant: number;
  readonly dreamfireOwned: number | null;
  readonly dreamfireReserve: number;
  readonly bondCeBlocked: boolean;
  readonly stopOnBondCe: boolean;
}

export interface DreamfireDecision {
  readonly allowed: boolean;
  readonly reason: string;
}

/** 纯决策：是否允许对目标从者使用梦火续杯。 */
export function decideDreamfireEligibility(input: DreamfireEligibilityInput): DreamfireDecision {
  if (input.allowedServantIds.indexOf(input.servantId) < 0) {
    return { allowed: false, reason: "servant_not_whitelisted" };
  }
  if (input.bondCeBlocked && input.stopOnBondCe) {
    return { allowed: false, reason: "bond_ce_unclaimed" };
  }
  const used = Math.max(0, Math.trunc(input.usedCount));
  const maxPer = Math.max(1, Math.trunc(input.maxPerServant));
  if (used >= maxPer) return { allowed: false, reason: "dreamfire_max_reached" };
  if (input.dreamfireOwned === null || !Number.isFinite(input.dreamfireOwned) || input.dreamfireOwned < 0) {
    return { allowed: false, reason: "dreamfire_inventory_unknown" };
  }
  const reserve = Math.max(0, Math.trunc(input.dreamfireReserve));
  if (Math.trunc(input.dreamfireOwned) <= reserve) {
    return { allowed: false, reason: "dreamfire_reserve_kept" };
  }
  return { allowed: true, reason: "allowed" };
}

/** 纯选择：按候选列表顺序选第一个不在当前队伍中的轮换从者 ID。 */
export function selectRotationCandidate(
  candidates: readonly string[],
  currentPartyIds: readonly string[],
): string | null {
  for (const id of candidates) {
    if (currentPartyIds.indexOf(id) < 0) return id;
  }
  return null;
}

export const BOND_CYCLE_TMPL = {
  bondCapUnlock: "bond_cycle/bond_cap_unlock_btn",
  dreamfireUse: "bond_cycle/dreamfire_use_btn",
  dreamfireConfirm: "bond_cycle/dreamfire_confirm_btn",
  bondCapRaised: "bond_cycle/bond_cap_raised",
  formationEdit: "bond_cycle/formation_edit",
  servantSelect: "bond_cycle/servant_select",
  servantConfirm: "bond_cycle/servant_confirm",
} as const;

export const BOND_CYCLE_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 } as Rect,
  attackBtn: { x: 1155, y: 635, w: 55, h: 47 } as Rect,
} as const;

export const BOND_CYCLE_TH = {
  /** 待实机正/负样本对拍后校准（SQDIFF_NORMED）。 */
  ui: 0.08,
} as const;

function probeBondCycleTemplates(ctx: FlowContext, action: BondCycleAction): string | null {
  try {
    ctx.refresh();
    if (action === "dreamfire") {
      ctx.match(BOND_CYCLE_TMPL.bondCapUnlock, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
      ctx.match(BOND_CYCLE_TMPL.dreamfireUse, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
      ctx.match(BOND_CYCLE_TMPL.dreamfireConfirm, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
      ctx.match(BOND_CYCLE_TMPL.bondCapRaised, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
    } else {
      ctx.match(BOND_CYCLE_TMPL.formationEdit, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
      ctx.match(BOND_CYCLE_TMPL.servantSelect, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
      ctx.match(BOND_CYCLE_TMPL.servantConfirm, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
    }
    return null;
  } catch (e) {
    return String(e);
  }
}

export interface BondCycleAdapters {
  /** 读当前梦火库存；无法识别返回 null。 */
  readDreamfireOwned(ctx: FlowContext): number | null;
  /** 是否检测到目标从者羁绊礼装未领取/未领取提示；无法判断时返回 true（fail-closed）。 */
  isBondCeBlocked(ctx: FlowContext): boolean;
  /** 命中 MAX 事件后解析对应从者 ID；无法确认返回 null。 */
  resolveTargetServant(ctx: FlowContext, event: BondMaxEvent): string | null;
  /** 读当前队伍从者 ID 列表（用于轮换去重）。 */
  readCurrentPartyIds(ctx: FlowContext): readonly string[];
  /** 执行梦火续杯（从者详情 → 羁绊上限解放 → 梦火确认 → 复核上限提升）。 */
  useDreamfire(ctx: FlowContext, servantId: string): boolean;
  /** 执行轮换（编队编辑 → 替换从者 → 确认 → 复核）。 */
  rotateServant(ctx: FlowContext, fromId: string, toId: string): boolean;
}

export type BondCycleOutcome =
  | "pending_templates"
  | "pending_calibration"
  | "invalid_config"
  | "completed"
  | "stopped"
  | "cancelled"
  | "failed";

export interface BondCycleRunResult {
  readonly ok: boolean;
  readonly outcome: BondCycleOutcome;
  readonly battlesDone: number;
  readonly actionsDone: number;
  readonly reason?: string;
}

function loadLedger(ctx: FlowContext): BondCycleLedger {
  const raw = ctx.readData(BOND_CYCLE_LEDGER_FILE);
  if (!raw) return createEmptyBondCycleLedger();
  try {
    return normalizeBondCycleLedger(JSON.parse(raw));
  } catch (_e) {
    return createEmptyBondCycleLedger();
  }
}

function saveLedger(ctx: FlowContext, ledger: BondCycleLedger): void {
  ctx.writeData(BOND_CYCLE_LEDGER_FILE, JSON.stringify(ledger));
}

/** 执行一次事件的梦火/轮换动作；任何资格不明或操作失败返回 false。 */
export function handleBondCycleEvent(
  ctx: FlowContext,
  opts: BondCycleOptions,
  event: BondMaxEvent,
  ledger: BondCycleLedger,
  adapters: BondCycleAdapters,
): { ok: boolean; ledger: BondCycleLedger; action: boolean; reason?: string } {
  if (opts.action === "dreamfire") {
    const servantId = adapters.resolveTargetServant(ctx, event);
    if (!servantId) return { ok: false, ledger, action: false, reason: "target_servant_unknown" };
    const dec = decideDreamfireEligibility({
      servantId,
      allowedServantIds: opts.allowedServants,
      usedCount: ledger.dreamfire[servantId] ?? 0,
      maxPerServant: opts.dreamfireMax,
      dreamfireOwned: adapters.readDreamfireOwned(ctx),
      dreamfireReserve: opts.dreamfireReserve,
      bondCeBlocked: adapters.isBondCeBlocked(ctx),
      stopOnBondCe: opts.stopOnBondCe,
    });
    if (!dec.allowed) {
      ctx.log("info", `bond_cycle: 梦火续杯未获准（${dec.reason}），停机保留现场`);
      return { ok: true, ledger, action: false, reason: dec.reason };
    }
    if (!adapters.useDreamfire(ctx, servantId)) {
      return { ok: false, ledger, action: false, reason: "dreamfire_action_failed" };
    }
    const next = recordDreamfireUsed(ledger, servantId);
    saveLedger(ctx, next);
    ctx.log("info", `bond_cycle: 已对从者 ${servantId} 使用梦火续杯`);
    return { ok: true, ledger: next, action: true };
  }

  const fromId = adapters.resolveTargetServant(ctx, event);
  if (!fromId) return { ok: false, ledger, action: false, reason: "target_servant_unknown" };
  const toId = selectRotationCandidate(opts.rotateCandidates, adapters.readCurrentPartyIds(ctx));
  if (!toId || toId === fromId) {
    ctx.log("info", "bond_cycle: 没有可用轮换候选，停机保留现场");
    return { ok: true, ledger, action: false, reason: "no_rotation_candidate" };
  }
  if (!adapters.rotateServant(ctx, fromId, toId)) {
    return { ok: false, ledger, action: false, reason: "rotate_action_failed" };
  }
  const next = recordRotation(ledger, fromId, toId);
  saveLedger(ctx, next);
  ctx.log("info", `bond_cycle: 已轮换从者 ${fromId} → ${toId}`);
  return { ok: true, ledger: next, action: true };
}

/**
 * 骨架战斗循环（适配层校准后启用）：
 * 开战（_shared/quest_prep.ts → Zig fgo.battle-once）→ settle（bond_stop 守卫记录 MAX 事件并继续）
 * → 结算结束后按 action 执行梦火续杯/轮换 → 下一场。
 */
export function runBondCycleBattleLoop(
  ctx: FlowContext,
  opts: BondCycleOptions,
  adapters: BondCycleAdapters,
): BondCycleRunResult {
  let ledger = loadLedger(ctx);
  let done = 0;
  let actionsDone = 0;
  let pending: BondMaxEvent[] = [];
  const guard = createBondStopGuard({
    mode: "all",
    hasMoreBattles: () => opts.maxBattles === 0 || done < opts.maxBattles,
    battleKey: () => done,
    onTargetMax: (_c, ev) => {
      pending.push(ev);
      return true;
    },
  });

  while (!ctx.cancelled() && (opts.maxBattles === 0 || done < opts.maxBattles)) {
    pending = [];
    const br = runQuestBattleTS(ctx, {
      questTitle: opts.questTitle,
      strategy: opts.strategy,
      battleProfile: opts.battleProfile,
      maxTurn: opts.maxTurn,
      config: opts.config,
      plan: opts.plan,
      preset: opts.battlePreset,
      supportTemplate: opts.supportTemplate,
      skills: opts.skills,
      apples: 0,
      formationMode: opts.formationMode,
      formationId: opts.formationId,
      formationFallbackAuto: opts.formationFallbackAuto,
      formationFallbackBuiltin: opts.formationFallbackBuiltin,
    });
    if (br.outcome === "cancelled") return { ok: true, outcome: "cancelled", battlesDone: done, actionsDone };
    if (br.outcome === "ap_empty") return { ok: true, outcome: "completed", battlesDone: done, actionsDone, reason: "ap_empty" };
    if (br.outcome !== "won") {
      return { ok: false, outcome: "failed", battlesDone: done, actionsDone, reason: `battle_${br.outcome}` };
    }
    done++;

    const settleRes = advanceSettlement(ctx, {
      timeoutMs: opts.settleMs,
      doneLabel: "主界面/助战界面",
      isDonePage: (c) => isMainInterface(c) || c.match("support/header_select", 0.05, { x: 900, y: 0, w: 380, h: 95 }) !== null,
      isNonSettlePage: (c) =>
        isMainInterface(c) || c.match("attack", 0.05, BOND_CYCLE_ROI.attackBtn) !== null,
      beforeAdvance: guard,
    });
    if (settleRes === "stopped") {
      return { ok: true, outcome: "stopped", battlesDone: done, actionsDone, reason: "bond_stop_guard_stopped" };
    }

    for (const ev of pending) {
      const res = handleBondCycleEvent(ctx, opts, ev, ledger, adapters);
      ledger = res.ledger;
      if (!res.ok) {
        return { ok: false, outcome: "failed", battlesDone: done, actionsDone, reason: res.reason };
      }
      if (res.action) actionsDone++;
      else {
        return { ok: true, outcome: "stopped", battlesDone: done, actionsDone, reason: res.reason ?? "action_not_allowed" };
      }
    }
    if (pending.length === 0) {
      // 本场未命中 MAX：动作型任务无需空转加场；如需复核可循环到 max_battles。
      if (opts.maxBattles !== 0 && done >= opts.maxBattles) break;
    }
  }
  return { ok: true, outcome: "completed", battlesDone: done, actionsDone };
}

/** 骨架入口：校验配置 + 台账读取 + 模板预检；未校准前 fail-closed，不点击。 */
export function runBondCycle(ctx: FlowContext, opts: BondCycleOptions): BondCycleRunResult {
  ctx.log(
    "info",
    `bond_cycle: action=${opts.action} allowed_servants=[${opts.allowedServants.join(",")}] rotate_candidates=[${opts.rotateCandidates.join(",")}] dreamfire_max=${opts.dreamfireMax} reserve=${opts.dreamfireReserve} stop_on_bond_ce=${opts.stopOnBondCe} max_battles=${opts.maxBattles}`,
  );
  if (opts.action === "dreamfire" && opts.allowedServants.length === 0) {
    return { ok: false, outcome: "invalid_config", battlesDone: 0, actionsDone: 0, reason: "dreamfire 模式必须显式配置 bond_servants 白名单" };
  }
  if (opts.action === "rotate" && opts.rotateCandidates.length === 0) {
    return { ok: false, outcome: "invalid_config", battlesDone: 0, actionsDone: 0, reason: "rotate 模式必须显式配置 bond_rotate_candidates" };
  }
  const ledger = loadLedger(ctx);
  ctx.log(
    "info",
    `bond_cycle: 账本已记录梦火使用 ${Object.keys(ledger.dreamfire).length} 名从者、轮换 ${ledger.rotations.length} 次`,
  );
  const missing = probeBondCycleTemplates(ctx, opts.action);
  if (missing) {
    ctx.log("warn", `bond_cycle: 模板预检未通过（bond_cycle/* 待实机采集，fail-closed，不点击）：${missing}`);
    return { ok: false, outcome: "pending_templates", battlesDone: 0, actionsDone: 0, reason: missing };
  }
  const missingStop = probeBondStopTemplates(ctx);
  if (missingStop) {
    ctx.log("warn", `bond_cycle: bond_stop/* 模板预检未通过（fail-closed，不点击）：${missingStop}`);
    return { ok: false, outcome: "pending_templates", battlesDone: 0, actionsDone: 0, reason: missingStop };
  }
  ctx.log("warn", "bond_cycle: 模板预检通过，但梦火/轮换页面适配层尚未实机校准，骨架阶段不点击");
  return {
    ok: false,
    outcome: "pending_calibration",
    battlesDone: 0,
    actionsDone: 0,
    reason: "梦火续杯/羁绊轮换页面适配层待实机校准",
  };
}
