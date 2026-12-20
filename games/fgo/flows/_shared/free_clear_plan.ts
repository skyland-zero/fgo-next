import { FREE_QUESTS } from "./data/mission_data";

// 0 AP 自由本多章连清纯规划（无模板/OCR/native 依赖）。
// 数据源：_shared/data/mission_data.ts 的 FREE_QUESTS（Chaldea/Atlas 生成的离线自由关表）。
// 台账：first_clear_ledger.json（按 questId 记录已 CLEAR/奖励已领）。

export const FREE_CLEAR_LEDGER_FILE = "first_clear_ledger.json";

export interface FreeClearQuest {
  readonly questId: number;
  readonly chapter: string;
  readonly place: string;
  readonly name: string;
  readonly ap: number | null;
}

export interface FreeClearChapter {
  readonly key: string;
  readonly quests: readonly FreeClearQuest[];
}

function buildChapters(): FreeClearChapter[] {
  const order: string[] = [];
  const byCh: Record<string, FreeClearQuest[]> = {};
  for (const q of FREE_QUESTS) {
    if (!byCh[q.ch]) {
      byCh[q.ch] = [];
      order.push(q.ch);
    }
    byCh[q.ch].push({
      questId: q.id,
      chapter: q.ch,
      place: q.pl,
      name: q.n,
      ap: Number.isFinite(q.ap) ? q.ap : null,
    });
  }
  return order.map((key) => ({ key, quests: byCh[key] }));
}

/** 离线自由关章节队列（顺序按 mission_data 原始章节顺序）。 */
export const FREE_CLEAR_CHAPTERS: readonly FreeClearChapter[] = buildChapters();

export function listFreeClearChapterKeys(): string[] {
  return FREE_CLEAR_CHAPTERS.map((c) => c.key);
}

/** 解析章节筛选："all" 或逗号分隔章节键；非法键返回 errors。 */
export function parseChapterFilter(text: string): { keys: string[]; errors: string[] } {
  const all = listFreeClearChapterKeys();
  const t = text.trim().toLowerCase();
  if (!t || t === "all" || t === "*") return { keys: all, errors: [] };
  const errors: string[] = [];
  const keys: string[] = [];
  for (const raw of t.split(/[\s,，;；]+/)) {
    const k = raw.trim();
    if (!k) continue;
    if (all.indexOf(k) < 0) {
      errors.push(`未登记的自由关章节键: ${k}`);
      continue;
    }
    if (keys.indexOf(k) < 0) keys.push(k);
  }
  // 保持全局章节顺序
  keys.sort((a, b) => all.indexOf(a) - all.indexOf(b));
  return { keys, errors };
}

export interface FirstClearRecord {
  readonly rewardClaimed: boolean;
  readonly clearedAt?: string;
}

export interface FirstClearLedger {
  readonly version: number;
  readonly cleared: Readonly<Record<string, FirstClearRecord>>;
}

export function createEmptyFirstClearLedger(): FirstClearLedger {
  return { version: 1, cleared: {} };
}

export function normalizeFirstClearLedger(raw: unknown): FirstClearLedger {
  if (!raw || typeof raw !== "object") return createEmptyFirstClearLedger();
  const o = raw as Record<string, unknown>;
  const clearedRaw = o.cleared;
  if (!clearedRaw || typeof clearedRaw !== "object") return createEmptyFirstClearLedger();
  const cleared: Record<string, FirstClearRecord> = {};
  for (const k of Object.keys(clearedRaw as Record<string, unknown>)) {
    if (!/^\d+$/.test(k)) continue;
    const rec = (clearedRaw as Record<string, unknown>)[k];
    if (!rec || typeof rec !== "object") continue;
    const ro = rec as Record<string, unknown>;
    if (ro.rewardClaimed !== true) continue; // 未确认奖励领取的不算已清，避免漏领首通
    cleared[k] = {
      rewardClaimed: true,
      clearedAt: typeof ro.clearedAt === "string" ? ro.clearedAt : undefined,
    };
  }
  return { version: 1, cleared };
}

export function isQuestFirstCleared(ledger: FirstClearLedger, questId: number): boolean {
  return ledger.cleared[String(questId)] !== undefined;
}

/** 标记首通奖励已确认，返回新账本（幂等）。 */
export function markQuestFirstCleared(
  ledger: FirstClearLedger,
  questId: number,
  clearedAt?: string,
): FirstClearLedger {
  const key = String(questId);
  if (ledger.cleared[key]) return ledger;
  const cleared: Record<string, FirstClearRecord> = { ...ledger.cleared };
  cleared[key] = { rewardClaimed: true, clearedAt };
  return { version: 1, cleared };
}

export interface FreeClearSummary {
  readonly totalQuests: number;
  readonly remainingQuests: number;
  readonly chaptersRemaining: number;
}

export function summarizeFreeClear(
  chapterKeys: readonly string[],
  ledger: FirstClearLedger,
): FreeClearSummary {
  let total = 0;
  let remaining = 0;
  let chaptersRemaining = 0;
  for (const chapter of FREE_CLEAR_CHAPTERS) {
    if (chapterKeys.indexOf(chapter.key) < 0) continue;
    total += chapter.quests.length;
    const left = chapter.quests.filter((q) => !isQuestFirstCleared(ledger, q.questId)).length;
    remaining += left;
    if (left > 0) chaptersRemaining++;
  }
  return { totalQuests: total, remainingQuests: remaining, chaptersRemaining };
}

export type NextFreeClearTarget =
  | { readonly kind: "quest"; readonly chapter: string; readonly quest: FreeClearQuest }
  | { readonly kind: "done"; readonly reason: string };

/** 按章节顺序找下一个未清且未被跳过/黑名单的 Free 本。 */
export function selectNextFreeClearQuest(
  chapterKeys: readonly string[],
  ledger: FirstClearLedger,
  skippedQuestIds: readonly number[],
): NextFreeClearTarget {
  for (const chapter of FREE_CLEAR_CHAPTERS) {
    if (chapterKeys.indexOf(chapter.key) < 0) continue;
    for (const quest of chapter.quests) {
      if (isQuestFirstCleared(ledger, quest.questId)) continue;
      if (skippedQuestIds.indexOf(quest.questId) >= 0) continue;
      return { kind: "quest", chapter: chapter.key, quest };
    }
  }
  return { kind: "done", reason: "no_remaining_free_quest" };
}

export type ApGateResult =
  | { readonly action: "enter"; readonly reason: "zero_ap" }
  | { readonly action: "skip"; readonly reason: "nonzero_ap" }
  | { readonly action: "pause"; readonly reason: "ap_unknown" };

/** 0 AP 硬门控：必须实读 AP 且为 0 才允许进入；非 0 跳过；未识别暂停。 */
export function evaluateFreeClearApGate(ap: number | null): ApGateResult {
  if (ap === null || !Number.isFinite(ap) || ap < 0) {
    return { action: "pause", reason: "ap_unknown" };
  }
  if (Math.trunc(ap) === 0) return { action: "enter", reason: "zero_ap" };
  return { action: "skip", reason: "nonzero_ap" };
}

/** 连续非 0 AP 计数达到阈值（默认 3）应暂停，防误跳/数据异常。 */
export function shouldPauseOnConsecutiveNonZero(count: number, limit = 3): boolean {
  return count >= Math.max(1, Math.trunc(limit));
}
