import type { Rect } from "../../types/fgo";
import { asBool, asEnum, asInt, clamp } from "./opts";

// 搓丸子 / 概念礼装强化：纯策略、规则、低星目录与动态文本解析。
// 页面适配（导航/模板/OCR/提交）在 craft_essence_runner.ts；本文件不直接点击。
// 参考：MaaFgo expball_policy.py / expball_action.py（AGPL-3.0，思路与目录数据）、
// fgo-davinci-workshop craft-essence-enhancement（MIT，fast/qp_efficient 语义）。
// 安全底线：只操作 1★/2★ 未强化礼装与显式允许的锁定 1★ 满破底卡；不碰 3★ 以上（除非显式 eat3/eat4）、
// 已强化/锁定/标记素材；绝不解锁。

export const CRAFT_ESSENCE_MODES = ["fast", "qp_efficient"] as const;
export type CraftEssenceMode = (typeof CRAFT_ESSENCE_MODES)[number];

export const CRAFT_ESSENCE_RULES = {
  bombRarity: 1,
  bombLimitBreak: 4,
  bombMaxLevel: 50,
  /** 2★ 满破等级上限（MaaFgo 1★ 50 / 2★ 55）。 */
  bombMaxLevel2Star: 55,
  materialRarities: [1, 2] as readonly number[],
  packetRarities: [1] as readonly number[],
  /** 1★ 突破 1~4 次的合法上限（经验包）。 */
  packetMaxLevels: [20, 30, 40, 50] as readonly number[],
  maxMaterialsPerBatch: 20,
  qpEfficientBombCount: 8,
  /** 单批最多释放格数估算（喂满 20 张素材，底卡保留）。 */
  perBatchFreedEstimate: 19,
} as const;

/** 合法等级上限（1★: 10..50，2★: 15..55，步长 10）。 */
export const LOW_STAR_MAX_LEVELS = [10, 15, 20, 25, 30, 35, 40, 45, 50, 55] as const;

export interface LowStarEquip {
  readonly id: string;
  readonly name: string;
  readonly rarity: number;
}

/**
 * 1★/2★ 低星礼装目录（20 条，来源 MaaFgo expball_catalog.json，AGPL-3.0）。
 * 与 games/fgo/tables/equiplist_lowstar.tsv 同步；equiplist.tsv 只含 3★+，低星必须用本表核验详情。
 */
export const LOW_STAR_EQUIPS: readonly LowStarEquip[] = [
  { id: "9400010", name: "顽强", rarity: 1 },
  { id: "9400020", name: "冥想", rarity: 1 },
  { id: "9400030", name: "技巧", rarity: 1 },
  { id: "9400040", name: "先制", rarity: 1 },
  { id: "9400050", name: "破坏", rarity: 1 },
  { id: "9400060", name: "闪光", rarity: 2 },
  { id: "9400070", name: "良机", rarity: 2 },
  { id: "9400080", name: "丰收", rarity: 2 },
  { id: "9400090", name: "集中", rarity: 2 },
  { id: "9400100", name: "天启", rarity: 2 },
  { id: "9403040", name: "斗争", rarity: 1 },
  { id: "9403050", name: "连锁", rarity: 1 },
  { id: "9403060", name: "断绝", rarity: 1 },
  { id: "9403070", name: "觉醒", rarity: 1 },
  { id: "9403080", name: "饥饿", rarity: 1 },
  { id: "9403090", name: "慈爱", rarity: 2 },
  { id: "9403100", name: "繁荣", rarity: 2 },
  { id: "9403110", name: "欺瞒", rarity: 2 },
  { id: "9403120", name: "同调", rarity: 2 },
  { id: "9403130", name: "暗澹", rarity: 2 },
];

export function normalizeEquipName(raw: string): string {
  return String(raw ?? "")
    .normalize("NFKC")
    .replace(/[\s\u3000]+/g, "")
    .replace(/[·・•.,，。:：;；!！?？'"“”‘’()（）\[\]【】「」『』<>《》\-—_/\\|]/g, "")
    .trim();
}

/** 详情名称 OCR 文本 → 唯一低星礼装；命中 0 或 >1 均返回 null（fail-closed）。 */
export function matchLowStarEquipByName(raw: string): LowStarEquip | null {
  const norm = normalizeEquipName(raw);
  if (!norm) return null;
  const hits = LOW_STAR_EQUIPS.filter((e) => normalizeEquipName(e.name) === norm);
  if (hits.length === 1) return hits[0];
  if (hits.length > 1) return null;
  // OCR 有时把相邻备注/换行一起读入：仅当全文只包含一个目录名且不产生歧义时接受。
  const partial = LOW_STAR_EQUIPS.filter((e) => {
    const n = normalizeEquipName(e.name);
    return n.length >= 2 && norm.indexOf(n) >= 0;
  });
  return partial.length === 1 ? partial[0] : null;
}

export function lowStarEquipById(id: string): LowStarEquip | null {
  for (const e of LOW_STAR_EQUIPS) if (e.id === id) return e;
  return null;
}

/** 全角数字/数字标点归一化。 */
export function normalizeDigitsText(raw: string): string {
  return String(raw ?? "")
    .normalize("NFKC")
    .replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 0xff10 + 48))
    .replace(/[，、]/g, ",")
    .trim();
}

/** 动态数字 OCR 解析（支持千分位逗号/空格；allowSingleO 允许单个 o/O 视作 0）。 */
export function parseNumberText(raw: string, allowSingleO = false): number | null {
  const s = normalizeDigitsText(raw).replace(/\s+/g, "");
  if (!s) return null;
  if (allowSingleO && /^[oO○]$/.test(s)) return 0;
  const m = s.match(/^-?\d{1,3}(?:,\d{3})+$|^-?\d+$/);
  if (!m) {
    const loose = s.replace(/,/g, "").match(/^\d+$/);
    if (!loose) return null;
    return parseInt(loose[0], 10);
  }
  return parseInt(s.replace(/,/g, ""), 10);
}

export interface ParsedLevel {
  readonly current: number;
  readonly max: number;
}

export function isValidLowStarMax(max: number): boolean {
  return (LOW_STAR_MAX_LEVELS as readonly number[]).indexOf(max) >= 0;
}

/**
 * 解析「等级 47/50」「Lv.1/10」「47150」（斜杠被 OCR 吞掉）等动态等级文本。
 * 只接受合法低星上限集合 {10,15,...,55} 且 1<=current<=max；无法唯一判断返回 null。
 */
export function parseLevelText(raw: string): ParsedLevel | null {
  const s = normalizeDigitsText(raw)
    .replace(/等级|等級|Lv\.?|LV\.?|级|級/gi, "")
    .replace(/\s+/g, "");
  if (!s) return null;
  const slash = s.match(/^(\d{1,3})\/(\d{1,3})$/);
  if (slash) {
    const current = parseInt(slash[1], 10);
    const max = parseInt(slash[2], 10);
    if (current >= 1 && current <= max && isValidLowStarMax(max)) return { current, max };
    return null;
  }
  // 斜杠缺失：按合法上限后缀反推；必须唯一。例如 47150 -> 47/50，110 -> 1/10。
  if (!/^\d{2,6}$/.test(s)) return null;
  const cands: ParsedLevel[] = [];
  for (const max of LOW_STAR_MAX_LEVELS) {
    const ms = String(max);
    if (s.length <= ms.length || !s.endsWith(ms)) continue;
    const prefix = s.slice(0, s.length - ms.length);
    if (prefix.length < 1 || prefix.length > 2) continue;
    const current = parseInt(prefix, 10);
    if (current >= 1 && current <= max) cands.push({ current, max });
  }
  const uniq = new Map<string, ParsedLevel>();
  for (const c of cands) uniq.set(c.current + "/" + c.max, c);
  if (uniq.size !== 1) return null;
  return Array.from(uniq.values())[0];
}

export function rarityFromMaxLevel(max: number): number | null {
  if ([10, 20, 30, 40, 50].indexOf(max) >= 0) return 1;
  if ([15, 25, 35, 45, 55].indexOf(max) >= 0) return 2;
  return null;
}

/** 1★/2★ 合法突破次数 0..4 对应的上限。 */
export function maxLevelFor(rarity: number, limitBreak: number): number {
  const base = rarity === 2 ? 15 : 10;
  const step = clamp(limitBreak, 0, 4);
  return base + step * 10;
}

export function limitBreakFromMax(rarity: number, max: number): number | null {
  const base = rarity === 2 ? 15 : 10;
  const d = max - base;
  if (d < 0 || d % 10 !== 0) return null;
  const lb = d / 10;
  return lb >= 0 && lb <= 4 ? lb : null;
}

export function isCompletedBombByMax(rarity: number, current: number, max: number): boolean {
  if (rarity === 1) return max === 50 && current === 50;
  if (rarity === 2) return max === 55 && current === 55;
  return false;
}

/** 锁定、未满级的满破丸子底卡：1★ 上限 50 / 2★ 上限 55，level < targetLevel。 */
export function isIncompleteMlbBomb(card: CraftEssenceCard, ballStar = 1, targetLevel?: number): boolean {
  const finalMax = ballStar === 2 ? 55 : 50;
  const target = clamp(targetLevel ?? finalMax, 1, finalMax);
  return (
    card.rarity === ballStar &&
    card.maxLevel === finalMax &&
    card.limitBreak === 4 &&
    card.level >= 1 &&
    card.level < target &&
    card.locked === true &&
    card.marked !== true &&
    card.isExpCard !== true
  );
}

export interface CraftEssenceOptions {
  readonly mode: CraftEssenceMode;
  readonly ballStar: number;
  readonly targetLevel: number;
  readonly maxRounds: number;
  /** 单次运行最多强化批数（默认 10，含底卡突破/经验包制作/转移各批）。 */
  readonly maxBatches: number;
  /** QP 预算上限（0 = 不设预算，仅由 maxBatches 限制；默认 100000）。 */
  readonly maxQp: number;
  /** 没有可用底卡时是否自动用 5 张同名 1★ 制作满破底卡。 */
  readonly buildBase: boolean;
  /** 允许把 3★/4★ 礼装当素材（破坏性选项，默认 false；日常恒为 false）。 */
  readonly eat3: boolean;
  readonly eat4: boolean;
  readonly dryRun: boolean;
  /** 仅探测/预检（不进入强化消费），但允许导航验证模板；dry_run 的别称由 runner 使用。 */
  readonly probeOnly?: boolean;
  /** 面向日常清理：达到该批数/预算时提前退出；0=不限。 */
  readonly maxCompletedBombs?: number;
}

export function parseCraftEssenceOptions(raw: Record<string, unknown>): CraftEssenceOptions {
  const mode = asEnum(raw.mode, CRAFT_ESSENCE_MODES, "fast");
  const ballStar = clamp(asInt(raw.ball_star, 1), 1, 2);
  const finalMax = ballStar === 2 ? 55 : 50;
  const maxBatches = clamp(asInt(raw.max_batches, asInt(raw.max_rounds, 10)), 1, 9999);
  const maxQp = Math.max(0, asInt(raw.max_qp, 100000));
  return {
    mode,
    ballStar,
    targetLevel: clamp(asInt(raw.target_level, finalMax), 1, finalMax),
    maxRounds: maxBatches,
    maxBatches,
    maxQp,
    buildBase: asBool(raw.build_base, true),
    // 3★/4★ 素材默认关闭；日常入口固定传 false。
    eat3: asBool(raw.eat3, false),
    eat4: asBool(raw.eat4, false),
    dryRun: asBool(raw.dry_run, true),
    probeOnly: asBool(raw.probe_only, false),
    maxCompletedBombs: Math.max(0, asInt(raw.max_bombs, mode === "qp_efficient" ? CRAFT_ESSENCE_RULES.qpEfficientBombCount : 1)),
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
  readonly marked?: boolean;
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
export function canUseAsMaterial(card: CraftEssenceCard, eat3 = false, eat4 = false): boolean {
  const allowed = eat3 || eat4 ? [1, 2, 3, 4] : (CRAFT_ESSENCE_RULES.materialRarities as readonly number[]);
  if (allowed.indexOf(card.rarity) < 0) return false;
  if (card.rarity === 3 && !eat3) return false;
  if (card.rarity === 4 && !eat4) return false;
  return (
    card.locked === false &&
    card.marked !== true &&
    card.isExpCard !== true &&
    card.upgraded !== true &&
    card.level === 1 &&
    card.limitBreak === 0 &&
    card.maxLevel === maxLevelFor(card.rarity, 0)
  );
}

/** 经验包：未锁定、未标记、1★、已突破 1~4、上限 20/30/40/50、未满级。 */
export function isValidExpPacket(card: CraftEssenceCard): boolean {
  return (
    card.locked === false &&
    card.marked !== true &&
    card.isExpCard !== true &&
    CRAFT_ESSENCE_RULES.packetRarities.indexOf(card.rarity) >= 0 &&
    card.limitBreak >= 1 &&
    card.limitBreak <= 4 &&
    CRAFT_ESSENCE_RULES.packetMaxLevels.indexOf(card.maxLevel) >= 0 &&
    card.level >= 1 &&
    card.level < card.maxLevel
  );
}

/** 经验包（含已满级）：用于登记/转移经验包素材的白名单。 */
export function isExpPacketMaterial(card: CraftEssenceCard): boolean {
  return (
    card.locked === false &&
    card.marked !== true &&
    card.isExpCard !== true &&
    card.rarity === 1 &&
    card.limitBreak >= 1 &&
    card.limitBreak <= 4 &&
    CRAFT_ESSENCE_RULES.packetMaxLevels.indexOf(card.maxLevel) >= 0 &&
    card.level >= 1 &&
    card.level <= card.maxLevel
  );
}

function rawOneStar(card: CraftEssenceCard): boolean {
  return (
    card.rarity === 1 &&
    card.locked === false &&
    card.marked !== true &&
    card.isExpCard !== true &&
    card.upgraded !== true &&
    card.level === 1 &&
    card.limitBreak === 0 &&
    card.maxLevel === 10
  );
}

/** 原始 1★ 未锁卡（用于建底卡/经验包底卡）。 */
export function isRawOneStar(card: CraftEssenceCard): boolean {
  return rawOneStar(card);
}

/**
 * 素材白名单（移植 MaaFgo material_allowed）：
 * - 只允许配置的星级（默认 1/2★）；未锁、未标记、非保护 ID；
 * - 素材必须 Lv1 且未强化过（current == 1 且 maxLevel 为初始 10/15）；
 * - 底卡未满破（max < 目标满破上限）时只允许同名同 ID 副本用于突破；
 * - 底卡满破后允许任意 1/2★ 未强化素材。
 */
export function materialAllowed(
  card: CraftEssenceCard,
  base: CraftEssenceCard,
  eat3 = false,
  eat4 = false,
  protectedIds: readonly string[] = [],
): boolean {
  const allowed = [1, 2];
  if (eat3) allowed.push(3);
  if (eat4) allowed.push(4);
  if (allowed.indexOf(card.rarity) < 0) return false;
  if (card.locked || card.marked === true || card.isExpCard === true) return false;
  if (protectedIds.indexOf(card.id) >= 0) return false;
  if (card.level !== 1 || card.maxLevel !== maxLevelFor(card.rarity, 0)) return false;
  if (card.limitBreak !== 0 || card.upgraded === true) return false;
  const finalMax = base.rarity === 2 ? 55 : 50;
  if (base.maxLevel >= finalMax) return true;
  // 未满破阶段只允许同名副本（同 id 或同 name；名称缺失时仅同 id）。
  if (card.id && base.id && card.id === base.id) return true;
  const bn = base.name ? normalizeEquipName(base.name) : "";
  const cn = card.name ? normalizeEquipName(card.name) : "";
  return bn !== "" && bn === cn;
}

/** 5 张同名 1★ 原始卡 → 满破底卡组。 */
export function findBaseBuildGroup(materials: readonly CraftEssenceCard[]): CraftEssenceCard[] | null {
  const groups = new Map<string, CraftEssenceCard[]>();
  for (const card of materials) {
    if (!rawOneStar(card)) continue;
    const key = card.name ? normalizeEquipName(card.name) : card.id;
    if (!key) continue;
    const arr = groups.get(key) ?? [];
    arr.push(card);
    groups.set(key, arr);
  }
  const keys = Array.from(groups.keys()).sort();
  for (const key of keys) {
    const arr = (groups.get(key) ?? []).slice().sort((a, b) => a.id.localeCompare(b.id));
    if (arr.length >= 5) return arr.slice(0, 5);
  }
  return null;
}

/** 同名 1★ 原始卡对（底卡 + 素材），用于制作 1★ 经验包。 */
export function findPacketPair(materials: readonly CraftEssenceCard[]): string[] | null {
  const groups = new Map<string, CraftEssenceCard[]>();
  for (const card of materials) {
    if (!rawOneStar(card)) continue;
    const key = card.name ? normalizeEquipName(card.name) : card.id;
    if (!key) continue;
    const arr = groups.get(key) ?? [];
    arr.push(card);
    groups.set(key, arr);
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
  const targetLevel = clamp(opts.targetLevel, 1, opts.ballStar === 2 ? 55 : 50);
  const targets = snapshot.bombs
    .filter((c) => isIncompleteMlbBomb(c, opts.ballStar, targetLevel))
    .slice()
    .sort((a, b) => b.level - a.level || a.id.localeCompare(b.id));
  const materials = snapshot.materials
    .filter((c) => canUseAsMaterial(c, opts.eat3, opts.eat4))
    .slice()
    .sort((a, b) => b.rarity - a.rarity || a.id.localeCompare(b.id));

  if (opts.mode === "fast") {
    const target = targets[0];
    if (!target) return stopStep("no_bomb_target");
    if (materials.length === 0) return stopStep("no_material");
    return {
      action: "feed_direct",
      targetId: target.id,
      materialIds: materials.slice(0, CRAFT_ESSENCE_RULES.maxMaterialsPerBatch).map((c) => c.id),
      reason: "fast_feed_raw_low_rarity_materials",
    };
  }

  const completed = snapshot.completedBombs ?? snapshot.bombs.filter(isCompletedBomb).length;
  if (completed >= CRAFT_ESSENCE_RULES.qpEfficientBombCount) {
    return { action: "complete", materialIds: [], reason: "qp_efficient_targets_complete" };
  }

  const target = targets[0];
  if (!target) {
    const group = findBaseBuildGroup(snapshot.materials);
    if (group) {
      return {
        action: "build_base",
        materialIds: group.map((c) => c.id),
        reason: "no_bomb_target_build_locked_base",
      };
    }
    return stopStep("no_bomb_target");
  }

  const packets = (snapshot.packets ?? [])
    .filter(isExpPacketMaterial)
    .slice()
    .sort((a, b) => b.level - a.level || b.maxLevel - a.maxLevel || a.id.localeCompare(b.id));
  if (packets.length > 0) {
    return {
      action: "feed_packet",
      targetId: target.id,
      materialIds: packets.slice(0, CRAFT_ESSENCE_RULES.maxMaterialsPerBatch).map((c) => c.id),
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

/** 日常清理批数换算：每批最多释放 perBatchFreedEstimate 格，截断到 maxBatches。 */
export function computeReliefBatches(
  freeSlots: number,
  targetFreeSlots: number,
  maxBatches: number,
  perBatch = CRAFT_ESSENCE_RULES.perBatchFreedEstimate,
): number {
  const gap = Math.max(0, targetFreeSlots - freeSlots);
  if (gap <= 0 || maxBatches <= 0) return 0;
  const per = perBatch > 0 ? perBatch : 19;
  return clamp(Math.ceil(gap / per), 0, maxBatches);
}

// ---------------------------------------------------------------------------
// 页面常量（实机 MuMu 国服 1280×720 校准；ROI 仅局部，禁止全屏）
// ---------------------------------------------------------------------------

export const CRAFT_ESSENCE_TMPL = {
  // 导航/页面
  ceUpBar: "craft_essence/ce_up_bar",
  pageTitle: "craft_essence/page_title",
  materialTitle: "craft_essence/material_title",
  listMark: "craft_essence/list_mark",
  detailClose: "craft_essence/detail_close",
  lockOn: "craft_essence/lock_on",
  lockOff: "craft_essence/lock_off",
  // 底卡/素材详情
  cardEmptyA: "craft_essence/card_empty_a",
  cardEmptyB: "craft_essence/card_empty_b",
  cardMarked: "craft_essence/card_marked",
  // 强化页
  recommendBtn: "craft_essence/recommend_btn",
  recommendTitle: "craft_essence/recommend_title",
  recommendClose: "craft_essence/recommend_close",
  recommendExecute: "enhance/recommend_execute",
  recommendEmpty: "craft_essence/recommend_empty",
  autoToggleOff: "enhance/auto_toggle_off",
  autoToggleOn: "enhance/auto_toggle_on",
  upgradeBtn: "craft_essence/upgrade_btn",
  clearBtn: "craft_essence/clear_btn",
  decideBtn: "craft_essence/decide_btn",
  decideAlt: "craft_essence/decide_alt",
  confirmCancel: "craft_essence/confirm_cancel",
  warnSliderLocked: "craft_essence/warn_slider_locked",
  warnSliderUnlocked: "craft_essence/warn_slider_unlocked",
  warnDecide: "craft_essence/warn_decide",
  warnCancel: "craft_essence/warn_cancel",
  noMaterial: "craft_essence/no_material",
  // 复用
  slotMark: "enhance/slot_mark",
  clearAll: "enhance/clear_all",
  backMenu: "enhance/back_menu_btn",
  reselect: "enhance/reselect_btn",
  interfaceMark: "enhance/interface_mark",
  closeBtn: "enhance/close_btn",
  filterActive: "enhance/filter_btn_active",
  filterBlue: "inventory/filter_btn_blue",
  filterDecide: "enhance/filter_decide",
  filterReset: "enhance/filter_reset",
  star1Off: "giftbox/1星未选中",
  star2Off: "giftbox/2星未选中",
  star1On: "craft_essence/star1_selected",
  star2On: "craft_essence/star2_selected",
  popupCloseText: "popup/close_text",
  ceFullTitle: "grand/ce_full_title",
  scrollBottom: "craft_essence/scroll_bottom",
  highStarConfirm: "craft_essence/high_star_confirm",
} as const;

export const CRAFT_ESSENCE_ROI = {
  // 合成页入口（MaaFgo 搓丸子-制作一轮）
  ceUpBar: { x: 700, y: 350, w: 500, h: 220 } as Rect,
  // 标题/入口
  pageTitle: { x: 740, y: 0, w: 540, h: 90 } as Rect,
  materialTitle: { x: 165, y: 0, w: 470, h: 78 } as Rect,
  // 列表左侧标志/按钮
  listMark: { x: 0, y: 300, w: 90, h: 115 } as Rect,
  headerCount: { x: 30, y: 95, w: 380, h: 62 } as Rect,
  filterBtn: { x: 860, y: 85, w: 210, h: 85 } as Rect,
  filterBottomBar: { x: 0, y: 580, w: 1280, h: 130 } as Rect,
  filterReset: { x: 80, y: 590, w: 320, h: 115 } as Rect,
  filterDecide: { x: 900, y: 590, w: 340, h: 115 } as Rect,
  starRow: { x: 180, y: 190, w: 1000, h: 120 } as Rect,
  // 星级按钮列搜索窗：上下覆盖面板滚动偏移（底卡列表 y≈223，素材列表 y≈148）
  star1Off: { x: 930, y: 100, w: 200, h: 330 } as Rect,
  star2Off: { x: 740, y: 100, w: 190, h: 330 } as Rect,
  star1On: { x: 930, y: 100, w: 200, h: 330 } as Rect,
  star2On: { x: 740, y: 100, w: 190, h: 330 } as Rect,
  // 底卡列表（左面板）
  basePanelPlus: { x: 77, y: 293, w: 240, h: 216 } as Rect,
  baseBackMenu: { x: 0, y: 0, w: 260, h: 110 } as Rect,
  reselect: { x: 180, y: 0, w: 160, h: 100 } as Rect,
  basePreviewCenter: { x: 180, y: 300, w: 1, h: 1 } as Rect,
  // 强化页材料槽/推荐/清除/强化
  slotMark: { x: 380, y: 180, w: 890, h: 430 } as Rect,
  recommendBtn: { x: 1020, y: 135, w: 180, h: 50 } as Rect,
  clearBtn: { x: 1140, y: 135, w: 140, h: 55 } as Rect,
  upgradeBtn: { x: 1000, y: 610, w: 280, h: 110 } as Rect,
  // 动态 OCR（强化页）
  levelBanner: { x: 396, y: 444, w: 210, h: 58 } as Rect,
  levelTight: { x: 460, y: 432, w: 150, h: 52 } as Rect,
  remainExp: { x: 660, y: 459, w: 170, h: 34 } as Rect,
  qpCost: { x: 700, y: 628, w: 190, h: 44 } as Rect,
  // 推荐弹窗
  recommendTitle: { x: 520, y: 30, w: 250, h: 56 } as Rect,
  recommendClose: { x: 740, y: 600, w: 170, h: 70 } as Rect,
  recommendExecute: { x: 900, y: 590, w: 300, h: 110 } as Rect,
  autoToggle: { x: 720, y: 470, w: 180, h: 120 } as Rect,
  recommendEmpty: { x: 380, y: 230, w: 520, h: 320 } as Rect,
  popupCloseCenter: { x: 400, y: 480, w: 480, h: 200 } as Rect,
  // 强化二次确认弹窗（国服实拍：标题/取消/决定/费用）
  confirmTitle: { x: 520, y: 100, w: 260, h: 70 } as Rect,
  confirmCancel: { x: 300, y: 550, w: 300, h: 80 } as Rect,
  confirmDecide: { x: 680, y: 545, w: 320, h: 90 } as Rect,
  confirmCost: { x: 620, y: 365, w: 200, h: 50 } as Rect,
  resultTapHint: { x: 440, y: 620, w: 400, h: 90 } as Rect,
  // 已强化素材「灵基确认」滑块弹窗（国服实拍）
  upgradedWarning: { x: 440, y: 10, w: 420, h: 80 } as Rect,
  warnSlider: { x: 300, y: 460, w: 700, h: 130 } as Rect,
  warnDecide: { x: 680, y: 560, w: 330, h: 110 } as Rect,
  warnCancel: { x: 300, y: 560, w: 320, h: 110 } as Rect,
  // 素材选择页
  materialCount: { x: 560, y: 100, w: 150, h: 52 } as Rect,
  clearAll: { x: 1020, y: 150, w: 260, h: 100 } as Rect,
  materialDecide: { x: 1000, y: 610, w: 280, h: 110 } as Rect,
  // 详情预览
  detailLock: { x: 0, y: 120, w: 90, h: 110 } as Rect,
  detailName: { x: 1030, y: 0, w: 250, h: 115 } as Rect,
  detailLevel: { x: 700, y: 235, w: 300, h: 75 } as Rect,
  detailClose: { x: 0, y: 0, w: 120, h: 100 } as Rect,
  detailMarked: { x: 0, y: 270, w: 100, h: 240 } as Rect,
  // 满包弹窗
  ceFullTitle: { x: 400, y: 120, w: 480, h: 100 } as Rect,
  ceFullClose: { x: 450, y: 480, w: 380, h: 200 } as Rect,
} as const;

export const CRAFT_ESSENCE_TH = {
  ui: 0.08,
  entry: 0.05,
  pageTitle: 0.02,
  materialTitle: 0.006,
  filterBlue: 0.05,
  filterActive: 0.05,
  filterText: 0.05,
  starOn: 0.08,
  starOff: 0.05,
  listMark: 0.06,
  detailLock: 0.06,
  detailClose: 0.05,
  recommendBtn: 0.05,
  recommendTitle: 0.004,
  recommendClose: 0.06,
  recommendExecute: 0.18,
  recommendEmpty: 0.003,
  autoToggle: 0.05,
  upgradeBtn: 0.15,
  clearBtn: 0.05,
  confirmTitle: 0.05,
  confirmCancel: 0.05,
  upgradedWarning: 0.05,
  warnSlider: 0.03,
  warnDecide: 0.05,
  warnCancel: 0.05,
  decide: 0.14,
  noMaterial: 0.08,
  closeBtn: 0.14,
  backMenu: 0.05,
  reselect: 0.14,
  interfaceMark: 0.08,
  slotMark: 0.08,
  clearAll: 0.08,
  ceFull: 0.06,
  popupClose: 0.15,
} as const;

/** 列表 7 列 × 4 行网格（1280×720）。前 3 行完整可见；第 4 行底部略贴边，中心仍可点。 */
export const CRAFT_GRID = {
  xs: [74, 207, 341, 474, 607, 741, 874] as readonly number[],
  ys: [190, 332, 474, 616] as readonly number[],
  w: 117,
  h: 128,
  headerH: 38,
} as const;

export function gridCellRect(row: number, col: number): Rect {
  const y = CRAFT_GRID.ys[row];
  // 第 4 行底部贴屏幕下沿（616+128=744）：模板匹配/ROI 必须裁剪到 720 内，否则 invalid roi。
  const h = Math.max(1, Math.min(CRAFT_GRID.h, 720 - y));
  return { x: CRAFT_GRID.xs[col], y, w: CRAFT_GRID.w, h };
}

export function gridCellCenter(row: number, col: number): { x: number; y: number } {
  const r = gridCellRect(row, col);
  return { x: r.x + Math.floor(r.w / 2), y: r.y + Math.floor(r.h / 2) };
}

export function gridCellHeaderRoi(row: number, col: number): Rect {
  const r = gridCellRect(row, col);
  return { x: r.x, y: r.y, w: r.w, h: CRAFT_GRID.headerH };
}
