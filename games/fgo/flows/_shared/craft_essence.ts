import type { FlowContext, Rect } from "../../types/fgo";
import { asBool, asEnum, asInt, clamp } from "./opts";

// 搓丸子 / 概念礼装强化（TS 骨架，参考 MaaFgo 搓丸子 + 达·芬奇 craft-essence-enhancement + FGA AutoCEBomb）。
// 纯规划与安全约束现在完成；页面适配层等实机采集 craft_essence/ 模板后接入。
// 安全底线：只操作 1★/2★ 未强化礼装与显式锁定的 1★ 满破底卡；不碰 3★ 以上、礼装经验卡、已锁定素材；绝不自动解锁。
// 使用方 flow.json 的 capabilities.templates 需包含 "craft_essence/"，且 ocr=true。

export const CRAFT_ESSENCE_MODES = ["fast", "qp_efficient"] as const;
export type CraftEssenceMode = (typeof CRAFT_ESSENCE_MODES)[number];

export const CRAFT_ESSENCE_RULES = {
  bombRarity: 1,
  bombLimitBreak: 4,
  bombMaxLevel: 50,
  materialRarities: [1, 2] as readonly number[],
  packetRarities: [1] as readonly number[],
  packetMaxLevels: [20, 30, 40, 50] as readonly number[],
  maxPacketsPerTransfer: 20,
  qpEfficientBombCount: 8,
} as const;

export interface CraftEssenceOptions {
  readonly mode: CraftEssenceMode;
  readonly targetLevel: number;
  readonly maxRounds: number;
  /** 骨架阶段默认 true：仅验证入口/规划，不执行强化消费。 */
  readonly dryRun: boolean;
}

export function parseCraftEssenceOptions(raw: Record<string, unknown>): CraftEssenceOptions {
  return {
    mode: asEnum(raw.mode, CRAFT_ESSENCE_MODES, "fast"),
    targetLevel: clamp(asInt(raw.target_level, 50), 1, CRAFT_ESSENCE_RULES.bombMaxLevel),
    maxRounds: Math.max(1, asInt(raw.max_rounds, 1)),
    dryRun: asBool(raw.dry_run, true),
  };
}

export interface CraftEssenceCard {
  readonly id: string;
  readonly name?: string;
  readonly rarity: number;
  /** 限界突破次数 0..4（4 = 满破）。 */
  readonly limitBreak: number;
  readonly level: number;
  readonly maxLevel: number;
  readonly locked: boolean;
  readonly isExpCard?: boolean;
  /** 是否已强化过（非原始 1 级卡）。 */
  readonly upgraded?: boolean;
}

/** 底卡：锁定、1★、满破(4)、上限 50、未达目标等级、非礼装经验卡。 */
export function isValidBombTarget(card: CraftEssenceCard, targetLevel = 50): boolean {
  return (
    card.rarity === CRAFT_ESSENCE_RULES.bombRarity &&
    card.limitBreak === CRAFT_ESSENCE_RULES.bombLimitBreak &&
    card.maxLevel === CRAFT_ESSENCE_RULES.bombMaxLevel &&
    card.level >= 1 &&
    card.level < clamp(targetLevel, 1, CRAFT_ESSENCE_RULES.bombMaxLevel) &&
    card.locked &&
    card.isExpCard !== true
  );
}

export function isCompletedBomb(card: CraftEssenceCard): boolean {
  return (
    card.rarity === CRAFT_ESSENCE_RULES.bombRarity &&
    card.limitBreak === CRAFT_ESSENCE_RULES.bombLimitBreak &&
    card.maxLevel === CRAFT_ESSENCE_RULES.bombMaxLevel &&
    card.level >= CRAFT_ESSENCE_RULES.bombMaxLevel &&
    card.locked &&
    card.isExpCard !== true
  );
}

/** 可直接作素材：未锁定、1/2★、原始 Lv1、未突破、未强化、非礼装经验卡。 */
export function canUseAsMaterial(card: CraftEssenceCard): boolean {
  return (
    card.locked === false &&
    card.isExpCard !== true &&
    card.upgraded !== true &&
    card.level === 1 &&
    card.limitBreak === 0 &&
    CRAFT_ESSENCE_RULES.materialRarities.indexOf(card.rarity) >= 0
  );
}

/** 经验包：未锁定、1★、已突破 1~4、上限 20/30/40/50、未满级。 */
export function isValidExpPacket(card: CraftEssenceCard): boolean {
  return (
    card.locked === false &&
    card.isExpCard !== true &&
    CRAFT_ESSENCE_RULES.packetRarities.indexOf(card.rarity) >= 0 &&
    card.limitBreak >= 1 &&
    card.limitBreak <= 4 &&
    CRAFT_ESSENCE_RULES.packetMaxLevels.indexOf(card.maxLevel) >= 0 &&
    card.level >= 1 &&
    card.level < card.maxLevel
  );
}

function rawOneStar(card: CraftEssenceCard): boolean {
  return (
    card.rarity === 1 &&
    card.locked === false &&
    card.isExpCard !== true &&
    card.upgraded !== true &&
    card.level === 1 &&
    card.limitBreak === 0
  );
}

/** 5 张同名 1★ 原始卡 → 满破底卡。 */
export function findBaseBuildGroup(materials: readonly CraftEssenceCard[]): string[] | null {
  const groups = new Map<string, CraftEssenceCard[]>();
  for (const card of materials) {
    if (!rawOneStar(card) || !card.name) continue;
    const arr = groups.get(card.name) ?? [];
    arr.push(card);
    groups.set(card.name, arr);
  }
  const names = Array.from(groups.keys()).sort();
  for (const name of names) {
    const arr = groups.get(name) ?? [];
    if (arr.length >= 5) {
      return arr
        .slice()
        .sort((a, b) => a.id.localeCompare(b.id))
        .slice(0, 5)
        .map((c) => c.id);
    }
  }
  return null;
}

/** 同名 1★ 原始卡对（底卡 + 素材），用于制作 1★ 经验包。 */
export function findPacketPair(materials: readonly CraftEssenceCard[]): string[] | null {
  const groups = new Map<string, CraftEssenceCard[]>();
  for (const card of materials) {
    if (!rawOneStar(card) || !card.name) continue;
    const arr = groups.get(card.name) ?? [];
    arr.push(card);
    groups.set(card.name, arr);
  }
  const names = Array.from(groups.keys()).sort();
  for (const name of names) {
    const arr = (groups.get(name) ?? []).slice().sort((a, b) => a.id.localeCompare(b.id));
    if (arr.length >= 2) return [arr[0].id, arr[1].id];
  }
  return null;
}

export interface CraftEssenceSnapshot {
  readonly bombs: readonly CraftEssenceCard[];
  readonly materials: readonly CraftEssenceCard[];
  readonly packets?: readonly CraftEssenceCard[];
  /** 已完成锁定 50 级丸子数量（qp_efficient 目标 8 个）。 */
  readonly completedBombs?: number;
}

export type CraftEssenceAction =
  | "feed_direct"
  | "feed_packet"
  | "make_packet"
  | "build_base"
  | "complete"
  | "stop";

export interface CraftEssenceStep {
  readonly action: CraftEssenceAction;
  readonly targetId?: string;
  readonly materialIds: readonly string[];
  readonly reason: string;
}

function stopStep(reason: string): CraftEssenceStep {
  return { action: "stop", materialIds: [], reason };
}

/** 纯规划：根据当前库存快照给出下一步动作；不替代实机筛选/点击适配层。 */
export function planNextCraftEssenceStep(
  opts: CraftEssenceOptions,
  snapshot: CraftEssenceSnapshot,
): CraftEssenceStep {
  const targetLevel = clamp(opts.targetLevel, 1, CRAFT_ESSENCE_RULES.bombMaxLevel);
  const targets = snapshot.bombs
    .filter((c) => isValidBombTarget(c, targetLevel))
    .slice()
    .sort((a, b) => b.level - a.level || a.id.localeCompare(b.id));
  const materials = snapshot.materials
    .filter(canUseAsMaterial)
    .slice()
    .sort((a, b) => b.rarity - a.rarity || a.id.localeCompare(b.id));

  if (opts.mode === "fast") {
    const target = targets[0];
    if (!target) return stopStep("no_bomb_target");
    if (materials.length === 0) return stopStep("no_material");
    return {
      action: "feed_direct",
      targetId: target.id,
      materialIds: materials
        .slice(0, CRAFT_ESSENCE_RULES.maxPacketsPerTransfer)
        .map((c) => c.id),
      reason: "fast_feed_raw_low_rarity_materials",
    };
  }

  const completed =
    snapshot.completedBombs ?? snapshot.bombs.filter(isCompletedBomb).length;
  if (completed >= CRAFT_ESSENCE_RULES.qpEfficientBombCount) {
    return { action: "complete", materialIds: [], reason: "qp_efficient_targets_complete" };
  }

  const target = targets[0];
  if (!target) {
    const group = findBaseBuildGroup(snapshot.materials);
    if (group) {
      return {
        action: "build_base",
        materialIds: group,
        reason: "no_bomb_target_build_locked_base",
      };
    }
    return stopStep("no_bomb_target");
  }

  const packets = (snapshot.packets ?? [])
    .filter(isValidExpPacket)
    .slice()
    .sort((a, b) => b.level - a.level || b.maxLevel - a.maxLevel || a.id.localeCompare(b.id));
  if (packets.length > 0) {
    return {
      action: "feed_packet",
      targetId: target.id,
      materialIds: packets
        .slice(0, CRAFT_ESSENCE_RULES.maxPacketsPerTransfer)
        .map((c) => c.id),
      reason: "feed_existing_exp_packets",
    };
  }

  if (materials.length === 0) return stopStep("no_material");
  const pair = findPacketPair(snapshot.materials);
  if (pair) {
    return {
      action: "make_packet",
      materialIds: pair,
      reason: "make_exp_packet_before_transfer",
    };
  }
  return stopStep("no_packet_material");
}

export const CRAFT_ESSENCE_TMPL = {
  entry: "craft_essence/entry",
  enhanceTitle: "craft_essence/enhance_title",
  targetRow: "craft_essence/target_row",
  filterOneStar: "craft_essence/filter_1star",
  filterUnstrengthened: "craft_essence/filter_unstrengthened",
  sortButton: "craft_essence/sort_btn",
  lockedBadge: "craft_essence/locked_badge",
  selectButton: "craft_essence/select_btn",
  recommendButton: "craft_essence/recommend_btn",
  confirmButton: "craft_essence/confirm_btn",
  resultClose: "craft_essence/result_close",
} as const;

export const CRAFT_ESSENCE_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 } as Rect,
} as const;

export const CRAFT_ESSENCE_TH = {
  /** 待实机正/负样本对拍后校准（SQDIFF_NORMED）。 */
  ui: 0.08,
} as const;

export type CraftEssenceOutcome =
  | "pending_templates"
  | "pending_calibration"
  | "dry_run"
  | "completed"
  | "stopped"
  | "failed";

export interface CraftEssenceRunResult {
  readonly ok: boolean;
  readonly outcome: CraftEssenceOutcome;
  readonly reason?: string;
}

/**
 * 骨架运行入口：
 * - 缺 craft_essence/* 模板时返回 pending_templates（fail-closed，不点击）；
 * - 模板预检通过后仍需实机校准页面适配层，骨架阶段同样不执行任何点击。
 */
export function runCraftEssence(ctx: FlowContext, opts: CraftEssenceOptions): CraftEssenceRunResult {
  ctx.log(
    "info",
    `craft_essence: mode=${opts.mode} target_level=${opts.targetLevel} max_rounds=${opts.maxRounds} dry_run=${opts.dryRun}（TS 骨架，战斗无关）`,
  );
  let probeError = "";
  try {
    ctx.match(CRAFT_ESSENCE_TMPL.entry, CRAFT_ESSENCE_TH.ui, CRAFT_ESSENCE_ROI.probe);
  } catch (e) {
    probeError = String(e);
  }
  if (probeError) {
    ctx.log(
      "warn",
      `craft_essence: 模板预检未通过（待实机采集 craft_essence/ 模板，fail-closed，不点击）：${probeError}`,
    );
    return {
      ok: false,
      outcome: "pending_templates",
      reason: "craft_essence/entry 等模板待实机采集",
    };
  }
  ctx.log(
    "warn",
    "craft_essence: 模板预检通过，但礼装选择/强化适配层尚未实机校准，骨架阶段停止且不点击",
  );
  return {
    ok: false,
    outcome: "pending_calibration",
    reason: "概念礼装强化页面适配层待实机校准",
  };
}
