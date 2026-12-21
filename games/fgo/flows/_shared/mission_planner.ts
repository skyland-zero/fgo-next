import {
  FREE_QUESTS,
  MISSION_PATTERNS,
  type MissionCondCompact,
  type MissionQuestCompact,
} from "./data/mission_data";

// FGO 每周/每日御主任务解析与最小 AP Free 本规划器（纯 TS，零外部求解器）。
// 条件匹配语义对齐 MaaFgo `agent/mission_solver/matcher.py` 与 Chaldea `MissionSolver`（AGPL-3.0）。

export const TRAIT_SERVANT = 1000;
export const TRAIT_NOT_BASED_ON_SERVANT = 2666;

export type MissionKind =
  | "done"
  | "meta"
  | "any_quest"
  | "kill_or_quest"
  | "drop_prob"
  | "fp_summon"
  | "enhance"
  | "party_trait"
  | "unknown";

export interface RawMissionEntry {
  readonly desc: string;
  readonly current: number;
  readonly target: number;
  /** 面板上识别为已完成/可领取时为 true（模板证据优先）。 */
  readonly completed?: boolean;
}

export interface ClassifiedMission {
  readonly raw: RawMissionEntry;
  readonly remaining: number;
  readonly kind: MissionKind;
  readonly patternDesc?: string;
  readonly conds?: readonly MissionCondCompact[];
  /** true = 概率掉落类，仅作候选提示，刷后必须回任务栏复核真实进度。 */
  readonly probabilistic?: boolean;
}

export interface QuestPlanItem {
  readonly quest: MissionQuestCompact;
  readonly times: number;
  readonly totalAp: number;
}

export interface WeeklyPlanResult {
  readonly items: QuestPlanItem[];
  readonly totalAp: number;
  readonly covered: ClassifiedMission[];
  readonly unsolvable: { mission: ClassifiedMission; reason: string }[];
  readonly searchNodes: number;
}

export interface PlanOptions {
  /** 运行时确认未开放或无法导航的关卡 id 黑名单（按“能刷就刷，没开跳过”动态排除）。 */
  readonly excludedQuestIds?: ReadonlySet<number>;
  /** 可选章节白名单（如 ["1-0", "1-1"]）；不传默认全部已映射章节开放。 */
  readonly allowedChapters?: ReadonlySet<string>;
  /** 是否把概率掉落类任务纳入刷本计划（默认 false，先稳定刷必出任务）。 */
  readonly includeProbabilistic?: boolean;
  /** 分支限界节点预算（默认 2500）。 */
  readonly maxNodes?: number;
  /** 单个关卡最大重复次数（防止异常输入死循环，默认 15）。 */
  readonly maxRunsPerQuest?: number;
}

/** 归一化任务文本用于匹配 MISSION_PATTERNS（保留【善】等属性词，兼容 OCR 混用 【/「/』）。 */
export function normalizeMissionText(raw: string): string {
  return raw
    .replace(/\[[0-9A-Fa-f]{6}\]/g, "")
    .replace(/\[-\]/g, "")
    .replace(/\s+/g, "")
    .replace(/^\s*【[^】]*(?:纪念|活动|前夕|Project|突破|应援|联动|复刻)[^】]*】/i, "")
    .replace(/[（(][^）)]*[）)]/g, "")
    .replace(/[【】『』「」《》〈〉"'“”‘’·、，。！？!?,.:：；;\-—]/g, "")
    .replace(/[殺杀]/g, "暗")
    .replace(/骑/g, "个")
    .replace(/\d+/g, "#");
}

/**
 * 解析进度文本（如 "2/3"、"0 / 15"）。
 * 容错 OCR 丢斜杠场景（参考 FGO-py：奇数位中间字符视作误读，如 "1|2" -> 1/2）。
 * 解析不可靠时返回 null，严禁把模糊文本猜成 0。
 */
export function parseProgressText(raw: string): { current: number; target: number } | null {
  const s = raw.replace(/\s+/g, "").replace(/[／｜|]/g, "/");
  const m = s.match(/(\d+)\/(\d+)/);
  if (m) {
    const current = Number.parseInt(m[1], 10);
    const target = Number.parseInt(m[2], 10);
    if (Number.isFinite(current) && Number.isFinite(target) && target > 0 && current <= target * 2) {
      return { current: Math.min(current, target), target };
    }
    return null;
  }
  const digitsOnly = s.match(/^\d{2,4}$/);
  if (digitsOnly) {
    const d = digitsOnly[0];
    const half = d.length >> 1;
    const left = d.slice(0, half);
    const right = d.slice((d.length + 1) >> 1);
    const current = Number.parseInt(left, 10);
    const target = Number.parseInt(right, 10);
    if (Number.isFinite(current) && Number.isFinite(target) && target > 0 && current <= target) {
      return { current, target };
    }
  }
  return null;
}

const PATTERN_INDEX = new Map<string, readonly [string, string, readonly MissionCondCompact[]]>();
for (const entry of MISSION_PATTERNS) {
  // 对 sampleDescription 重新运行统一归一化，保证与运行时完全同口径。
  const k = normalizeMissionText(entry[1]);
  if (!PATTERN_INDEX.has(k)) PATTERN_INDEX.set(k, entry);
  if (!PATTERN_INDEX.has(entry[0])) PATTERN_INDEX.set(entry[0], entry);
}

/** 识别单条御主任务的类型与结构化条件。 */
export function classifyMission(raw: RawMissionEntry): ClassifiedMission {
  const remaining = raw.completed ? 0 : Math.max(0, raw.target - raw.current);
  if (remaining <= 0) {
    return { raw, remaining: 0, kind: "done" };
  }
  const compact = raw.desc.replace(/\s+/g, "").replace(/[殺杀]/g, "暗");
  if (/(所有|全部).*(任务|御主任务)/.test(compact) && /完成|通关/.test(compact)) {
    return { raw, remaining, kind: "meta" };
  }
  if (/友情点召唤/.test(compact)) {
    return { raw, remaining, kind: "fp_summon" };
  }
  if (/强化.*(从者|概念礼装|礼装)/.test(compact) || /进行.*强化/.test(compact)) {
    return { raw, remaining, kind: "enhance" };
  }
  if (/编[入人].*(出击|完成任意关卡)|队伍.*出击|编成/.test(compact)) {
    return { raw, remaining, kind: "party_trait" };
  }
  if (/通关.*(自由关卡|任务|关卡)/.test(compact) && !/(场地|拥有|处于)/.test(compact)) {
    return { raw, remaining, kind: "any_quest" };
  }
  if (/获得战利品|获得道具/.test(compact)) {
    const pat = PATTERN_INDEX.get(normalizeMissionText(raw.desc));
    return {
      raw,
      remaining,
      kind: "drop_prob",
      patternDesc: pat?.[1],
      conds: pat?.[2],
      probabilistic: true,
    };
  }
  const key = normalizeMissionText(raw.desc);
  const pat = PATTERN_INDEX.get(key);
  if (pat) {
    return {
      raw,
      remaining,
      kind: "kill_or_quest",
      patternDesc: pat[1],
      conds: pat[2],
    };
  }
  return { raw, remaining, kind: "unknown" };
}

function hasAny(hay: readonly number[], needles: readonly number[]): boolean {
  for (let i = 0; i < needles.length; i++) {
    if (hay.indexOf(needles[i]) >= 0) return true;
  }
  return false;
}

function hasAll(hay: readonly number[], needles: readonly number[]): boolean {
  for (let i = 0; i < needles.length; i++) {
    if (hay.indexOf(needles[i]) < 0) return false;
  }
  return true;
}

function isQuestCond(t: string): boolean {
  return t === "quest" || t === "questTrait";
}

function matchQuestCond(cond: MissionCondCompact, quest: MissionQuestCompact): boolean {
  if (cond.t === "quest") return cond.ids.indexOf(quest.id) >= 0;
  if (cond.t === "questTrait") {
    const ind = quest.ind ?? [];
    return cond.a === 1 ? hasAll(ind, cond.ids) : hasAny(ind, cond.ids);
  }
  return false;
}

function matchEnemyCond(
  cond: MissionCondCompact,
  svtId: number,
  classId: number,
  traits: readonly number[],
): boolean {
  switch (cond.t) {
    case "trait":
      return cond.a === 1 ? hasAll(traits, cond.ids) : hasAny(traits, cond.ids);
    case "enemy":
      return cond.ids.indexOf(svtId) >= 0;
    case "enemyClass":
      return cond.ids.indexOf(classId) >= 0;
    case "servantClass":
      return traits.indexOf(TRAIT_SERVANT) >= 0 && cond.ids.indexOf(classId) >= 0;
    case "enemyNotServantClass":
      return traits.indexOf(TRAIT_NOT_BASED_ON_SERVANT) >= 0 && cond.ids.indexOf(classId) >= 0;
    default:
      return false;
  }
}

/** 计算单次通关某 Free 本对某组条件的贡献值（整数）。 */
export function countMissionContribution(
  conds: readonly MissionCondCompact[],
  quest: MissionQuestCompact,
  condAnd = false,
): number {
  if (conds.length === 0) return 0;
  if (isQuestCond(conds[0].t)) {
    let matched = condAnd;
    for (let i = 0; i < conds.length; i++) {
      const r = matchQuestCond(conds[i], quest);
      if (condAnd && !r) return 0;
      if (!condAnd && r) {
        matched = true;
        break;
      }
    }
    return matched ? 1 : 0;
  }
  let total = 0;
  for (let ei = 0; ei < quest.e.length; ei++) {
    const [svtId, classId, count, traits] = quest.e[ei];
    let matched = condAnd;
    for (let ci = 0; ci < conds.length; ci++) {
      const r = matchEnemyCond(conds[ci], svtId, classId, traits);
      if (condAnd && !r) {
        matched = false;
        break;
      }
      if (!condAnd && r) {
        matched = true;
        break;
      }
    }
    if (matched) total += count;
  }
  return total;
}

/**
 * 为未完成的每周战斗任务求最小/近最小 AP 组合（剪枝 + 贪心初解 + 有界分支限界）。
 * 无法通过当前可用 Free 本满足的任务放进 `unsolvable`，绝不报错阻断其他可完成任务。
 */
export function planWeeklyMissions(
  missions: readonly RawMissionEntry[],
  opts?: PlanOptions,
): WeeklyPlanResult {
  const excluded = opts?.excludedQuestIds;
  const allowed = opts?.allowedChapters;
  const includeProb = opts?.includeProbabilistic ?? false;
  const maxNodes = opts?.maxNodes ?? 2500;
  const maxRuns = opts?.maxRunsPerQuest ?? 15;

  const unsolvable: { mission: ClassifiedMission; reason: string }[] = [];
  const candidates: ClassifiedMission[] = [];

  for (const raw of missions) {
    const c = classifyMission(raw);
    if (c.kind === "done") continue;
    if (c.kind === "kill_or_quest" && c.conds && c.conds.length > 0) {
      candidates.push(c);
    } else if (c.kind === "drop_prob" && includeProb && c.conds && c.conds.length > 0) {
      candidates.push(c);
    } else if (c.kind === "any_quest") {
      // 任意关卡不主动抢占规划：剩余不足由 daily_routine 用冬木 3 AP 补足。
      unsolvable.push({ mission: c, reason: "any_quest_deferred" });
    } else {
      unsolvable.push({ mission: c, reason: c.kind });
    }
  }

  if (candidates.length === 0) {
    return { items: [], totalAp: 0, covered: [], unsolvable, searchNodes: 0 };
  }

  const questsPool = FREE_QUESTS.filter((q) => {
    if (q.ap <= 0) return false;
    if (excluded && excluded.has(q.id)) return false;
    if (allowed && !allowed.has(q.ch)) return false;
    return true;
  });

  // 计算每条任务在候选池内是否至少存在一个可贡献的关卡；否则移入 unsolvable。
  const covered: ClassifiedMission[] = [];
  const contribsByTask: number[][] = [];
  for (const m of candidates) {
    const row = questsPool.map((q) => countMissionContribution(m.conds!, q));
    let anyPos = false;
    for (let i = 0; i < row.length; i++) {
      if (row[i] > 0) {
        anyPos = true;
        break;
      }
    }
    if (!anyPos) {
      unsolvable.push({ mission: m, reason: "no_available_quest" });
      continue;
    }
    covered.push(m);
    contribsByTask.push(row);
  }

  if (covered.length === 0) {
    return { items: [], totalAp: 0, covered: [], unsolvable, searchNodes: 0 };
  }

  const T = covered.length;
  const targets = covered.map((m) => m.remaining);

  // 1) 剪除对所有任务贡献均为 0 的关卡列
  interface Col {
    quest: MissionQuestCompact;
    ap: number;
    gain: number[];
  }
  let cols: Col[] = [];
  for (let qi = 0; qi < questsPool.length; qi++) {
    const gain = new Array<number>(T);
    let any = false;
    for (let ti = 0; ti < T; ti++) {
      const g = contribsByTask[ti][qi];
      gain[ti] = g;
      if (g > 0) any = true;
    }
    if (any) cols.push({ quest: questsPool[qi], ap: questsPool[qi].ap, gain });
  }

  // 2) 支配剪枝：如果 col A 的 AP <= col B 且对所有任务贡献 >= col B，丢弃 B
  const dominated = new Uint8Array(cols.length);
  for (let i = 0; i < cols.length; i++) {
    if (dominated[i]) continue;
    for (let j = 0; j < cols.length; j++) {
      if (i === j || dominated[j]) continue;
      if (cols[i].ap > cols[j].ap) continue;
      let geAll = true;
      let strictlyBetter = cols[i].ap < cols[j].ap;
      for (let ti = 0; ti < T; ti++) {
        if (cols[i].gain[ti] < cols[j].gain[ti]) {
          geAll = false;
          break;
        }
        if (cols[i].gain[ti] > cols[j].gain[ti]) strictlyBetter = true;
      }
      if (geAll && (strictlyBetter || i < j)) dominated[j] = 1;
    }
  }
  cols = cols.filter((_, idx) => dominated[idx] === 0);

  // 3) 贪心初解（每次选“有效覆盖度/AP”最高者）
  const greedyRuns = new Array<number>(cols.length).fill(0);
  const remG = targets.slice();
  let greedyAp = 0;
  for (let step = 0; step < 60; step++) {
    let bestIdx = -1;
    let bestScore = 0;
    for (let ci = 0; ci < cols.length; ci++) {
      if (greedyRuns[ci] >= maxRuns) continue;
      const col = cols[ci];
      let eff = 0;
      for (let ti = 0; ti < T; ti++) {
        if (remG[ti] > 0 && col.gain[ti] > 0) {
          eff += Math.min(col.gain[ti], remG[ti]) / targets[ti];
        }
      }
      const score = eff / col.ap;
      if (score > bestScore + 1e-12) {
        bestScore = score;
        bestIdx = ci;
      }
    }
    if (bestIdx < 0) break;
    greedyRuns[bestIdx] += 1;
    greedyAp += cols[bestIdx].ap;
    for (let ti = 0; ti < T; ti++) remG[ti] = Math.max(0, remG[ti] - cols[bestIdx].gain[ti]);
    if (remG.every((v) => v === 0)) break;
  }

  let bestAp = remG.every((v) => v === 0) ? greedyAp : Number.POSITIVE_INFINITY;
  let bestRuns = greedyRuns.slice();

  // 预计算每个任务在剩余候选中的“单位 AP 最大贡献”，用于乐观下界剪枝。
  const maxRate = new Array<number>(T).fill(0);
  for (let ti = 0; ti < T; ti++) {
    let mr = 0;
    for (let ci = 0; ci < cols.length; ci++) {
      const r = cols[ci].gain[ti] / cols[ci].ap;
      if (r > mr) mr = r;
    }
    maxRate[ti] = mr;
  }

  // 按最大覆盖效率排序，优先搜好列。
  const order = cols.map((_, i) => i).sort((a, b) => {
    let sa = 0;
    let sb = 0;
    for (let ti = 0; ti < T; ti++) {
      sa += Math.min(cols[a].gain[ti], targets[ti]) / targets[ti];
      sb += Math.min(cols[b].gain[ti], targets[ti]) / targets[ti];
    }
    return sb / cols[b].ap - sa / cols[a].ap;
  });

  // 4) 有界分支限界搜索（基于贪心上界进一步压低 AP）
  let nodes = 0;
  const curRuns = new Array<number>(cols.length).fill(0);
  const rem = targets.slice();

  function lowerBound(): number {
    let lb = 0;
    for (let ti = 0; ti < T; ti++) {
      if (rem[ti] > 0) {
        const mr = maxRate[ti];
        if (mr <= 0) return Number.POSITIVE_INFINITY;
        const need = rem[ti] / mr;
        if (need > lb) lb = need;
      }
    }
    return lb;
  }

  function dfs(apSoFar: number, lastOrderPos: number): void {
    if (++nodes > maxNodes) return;
    if (apSoFar >= bestAp) return;
    if (apSoFar + Math.floor(lowerBound() - 1e-9) >= bestAp) return;

    // 选当前剩余量/最大单次贡献比值最大的最紧任务
    let pivot = -1;
    let pivotNeed = -1;
    for (let ti = 0; ti < T; ti++) {
      if (rem[ti] <= 0) continue;
      if (rem[ti] > pivotNeed) {
        pivotNeed = rem[ti];
        pivot = ti;
      }
    }
    if (pivot < 0) {
      bestAp = apSoFar;
      bestRuns = curRuns.slice();
      return;
    }

    for (let oi = lastOrderPos; oi < order.length; oi++) {
      if (nodes > maxNodes) return;
      const ci = order[oi];
      const col = cols[ci];
      if (col.gain[pivot] <= 0) continue;
      if (curRuns[ci] >= maxRuns) continue;
      if (apSoFar + col.ap >= bestAp) continue;
      curRuns[ci] += 1;
      const saved = rem.slice();
      for (let ti = 0; ti < T; ti++) rem[ti] = Math.max(0, rem[ti] - col.gain[ti]);
      dfs(apSoFar + col.ap, oi);
      for (let ti = 0; ti < T; ti++) rem[ti] = saved[ti];
      curRuns[ci] -= 1;
    }
  }

  if (Number.isFinite(bestAp) && cols.length > 0) {
    dfs(0, 0);
  }

  const items: QuestPlanItem[] = [];
  if (Number.isFinite(bestAp)) {
    for (let ci = 0; ci < cols.length; ci++) {
      if (bestRuns[ci] > 0) {
        items.push({
          quest: cols[ci].quest,
          times: bestRuns[ci],
          totalAp: cols[ci].ap * bestRuns[ci],
        });
      }
    }
  }
  items.sort((a, b) => a.quest.ap - b.quest.ap || a.quest.id - b.quest.id);

  return {
    items,
    totalAp: Number.isFinite(bestAp) ? bestAp : 0,
    covered,
    unsolvable,
    searchNodes: nodes,
  };
}
