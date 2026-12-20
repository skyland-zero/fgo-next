// 剧情/自由关推进纯决策层（零设备依赖，自 games/fgo/core/story_phase.zig 逐字平移）。
// 仅保留纯函数与常量，便于离线回归验证。

export interface StoryQuestRow {
  title: string;
  ap: number | null;
  progress: number | null;
  total: number | null;
  cleared: boolean | null;
  isFreeQuest: boolean;
  locked: boolean;
  tapX: number;
  tapY: number;
  rowTop: number;
  evidence: string;
}

export interface StoryQuestListView {
  rows: StoryQuestRow[];
  atBottom: boolean;
}

export type StoryScreen =
  | "interlude_list"
  | "interlude_story"
  | "interlude_completion"
  | "support_select"
  | "team_confirm"
  | "battle"
  | "attack"
  | "ap_recovery"
  | "unknown";

export interface StoryHitPoint {
  x: number;
  y: number;
  w: number;
  h: number;
}

export interface StoryPhaseObservation {
  screen: StoryScreen;
  defeatPrompt: boolean;
  startConfirm: StoryHitPoint | null;
  storySkip: StoryHitPoint | null;
  storySkipYes: StoryHitPoint | null;
  completionTap: { point: StoryHitPoint; message: string } | null;
  rewardContinueOnly: StoryHitPoint | null;
  listVisible: boolean;
}

export type StoryListDecision =
  | { kind: "enter"; row: StoryQuestRow }
  | { kind: "scroll_down" }
  | { kind: "done" }
  | { kind: "pause"; reason: string };

export type StoryRowMatch =
  | { kind: "unique"; row: StoryQuestRow }
  | { kind: "absent" }
  | { kind: "ambiguous" };

export type PhaseOutcome =
  | { kind: "completed" }
  | { kind: "advanced" }
  | { kind: "pause"; reason: string };

export type StoryPhaseAction =
  | { kind: "tap"; point: StoryHitPoint | null; message: string; isBranchChoice?: boolean }
  | { kind: "hand_off_battle"; directBattle: boolean }
  | { kind: "wait"; reason: string }
  | { kind: "settled" }
  | { kind: "pause"; reason: string };

export interface StoryPhaseRoute {
  startConfirmed: boolean;
  storySeen: boolean;
  battleStarted: boolean;
  battleCompleted: boolean;
  completionSeen: boolean;
  skipConfirmSent: boolean;
  storySkipTapsWithoutConfirm: number;
  storyChoiceTaps: number;
  unknownWaits: number;
  listSettleWaits: number;
  totalSteps: number;
}

export function createStoryRoute(): StoryPhaseRoute {
  return {
    startConfirmed: false,
    storySeen: false,
    battleStarted: false,
    battleCompleted: false,
    completionSeen: false,
    skipConfirmSent: false,
    storySkipTapsWithoutConfirm: 0,
    storyChoiceTaps: 0,
    unknownWaits: 0,
    listSettleWaits: 0,
    totalSteps: 0,
  };
}

export function markBattleCompleted(route: StoryPhaseRoute): void {
  route.battleCompleted = true;
  route.unknownWaits = 0;
  route.listSettleWaits = 0;
  route.skipConfirmSent = false;
  route.storySkipTapsWithoutConfirm = 0;
  route.storyChoiceTaps = 0;
}

function activitySeen(route: StoryPhaseRoute): boolean {
  return route.storySeen || route.battleCompleted || route.completionSeen;
}

export const MAX_TOTAL_STEPS = 160;
export const MAX_UNKNOWN_WAITS = 44;
export const MAX_LIST_SETTLE_WAITS = 8;
export const MAX_SKIP_TAPS_WITHOUT_CONFIRM = 3;
export const MAX_CONSECUTIVE_SAME_QUEST_PHASES = 16;
export const MAX_SCROLL_PAGES = 10;
export const ROW_BUCKET = 13;
export const ROW_TOLERANCE = 16;
export const MIN_FUZZY_CHARS = 5;

const ROMAN_MAP: Record<string, string> = {
  "Ⅰ": "i", "Ⅱ": "ii", "Ⅲ": "iii", "Ⅳ": "iv", "Ⅴ": "v",
  "Ⅵ": "vi", "Ⅶ": "vii", "Ⅷ": "viii", "Ⅸ": "ix", "Ⅹ": "x",
  "ⅰ": "i", "ⅱ": "ii", "ⅲ": "iii", "ⅳ": "iv", "ⅴ": "v",
  "ⅵ": "vi", "ⅶ": "vii", "ⅷ": "viii", "ⅸ": "ix", "ⅹ": "x",
};

function isAsciiAlnum(ch: string): boolean {
  const c = ch.charCodeAt(0);
  return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
}

export function canonicalTitle(s: string): string {
  let out = "";
  for (const ch of s) {
    if (ch.length === 1 && isAsciiAlnum(ch)) out += ch;
  }
  return out;
}

export function canonicalStoryTitle(s: string): string {
  let out = "";
  for (const ch of s) {
    const mapped = ROMAN_MAP[ch];
    if (mapped) {
      out += mapped;
      continue;
    }
    if (ch.length === 1 && isAsciiAlnum(ch)) out += ch.toLowerCase();
  }
  return out;
}

export function displayTitle(row: StoryQuestRow): string {
  const t = row.title.trim();
  return t.length > 0 ? t : `列表第 ${row.rowTop} 像素行关卡`;
}

export function scrollSignature(view: StoryQuestListView): string {
  return view.rows
    .map((r) => `${canonicalTitle(r.title)}@${Math.trunc(r.rowTop / ROW_BUCKET)}|`)
    .join("");
}

export function validateStoryRowEligible(row: StoryQuestRow): string | null {
  const label = displayTitle(row);
  if (row.isFreeQuest) return `「${label}」是自由关卡，剧情模式已跳过`;
  if (row.locked) return `「${label}」尚未开放（前置条件未达成），已跳过`;
  if (row.ap === null) return "未能读清 AP";
  if (row.ap !== 0) return `当前消耗 ${row.ap} AP，只推进 0 AP`;
  if (row.cleared === null || row.cleared) return "未能确认未通关状态";
  if (row.progress !== null && row.total !== null && row.total > 0 && row.progress < row.total) {
    return null;
  }
  return "未能读清剩余阶段数";
}

export function storyTitlesFuzzySame(a: string, b: string): boolean {
  const ca = canonicalStoryTitle(a);
  const cb = canonicalStoryTitle(b);
  if (!ca || !cb) return false;
  if (ca === cb) return true;
  const short = ca.length <= cb.length ? ca : cb;
  const long = short === ca ? cb : ca;
  if (short.length < MIN_FUZZY_CHARS) return false;
  if (!long.startsWith(short)) return false;
  const suffix = long.slice(short.length);
  if (suffix.length < 1 || suffix.length > 2) return false;
  for (const ch of suffix) {
    if (!isAsciiAlnum(ch)) return false;
  }
  return true;
}

export function matchStoryRow(rows: readonly StoryQuestRow[], target: StoryQuestRow): StoryRowMatch {
  const canon = canonicalStoryTitle(target.title);
  if (canon.length > 0) {
    let first: StoryQuestRow | null = null;
    for (const row of rows) {
      if (row.isFreeQuest) continue;
      if (canonicalStoryTitle(row.title) !== canon) continue;
      if (!first) first = row;
      else return { kind: "ambiguous" };
    }
    if (first) return { kind: "unique", row: first };
    for (const row of rows) {
      if (row.isFreeQuest) continue;
      if (!storyTitlesFuzzySame(row.title, target.title)) continue;
      if (!first) first = row;
      else return { kind: "ambiguous" };
    }
    return first ? { kind: "unique", row: first } : { kind: "absent" };
  }
  let first: StoryQuestRow | null = null;
  for (const row of rows) {
    if (row.isFreeQuest) continue;
    if (Math.abs(row.rowTop - target.rowTop) > ROW_TOLERANCE) continue;
    if (!first) first = row;
    else return { kind: "ambiguous" };
  }
  return first ? { kind: "unique", row: first } : { kind: "absent" };
}

export function selectNextStoryRow(
  view: StoryQuestListView,
  activeTitle: string | null,
  visitedScrolls: readonly string[],
): StoryListDecision {
  let picked: StoryQuestRow | null = null;
  for (const row of view.rows) {
    if (row.isFreeQuest || row.locked || row.cleared === true) continue;
    if (!picked) picked = row;
    if (activeTitle && storyTitlesFuzzySame(row.title, activeTitle)) {
      picked = row;
      break;
    }
  }
  if (picked) {
    const why = validateStoryRowEligible(picked);
    if (why) return { kind: "pause", reason: why };
    return { kind: "enter", row: picked };
  }
  if (view.rows.length === 0 && visitedScrolls.length === 0) {
    return { kind: "pause", reason: "未识别到剧情关卡列表，请手动停在列表页" };
  }
  const sig = scrollSignature(view);
  if (view.atBottom || visitedScrolls.length >= MAX_SCROLL_PAGES) return { kind: "done" };
  if (visitedScrolls.includes(sig)) return { kind: "done" };
  return { kind: "scroll_down" };
}

export function verifyStoryProgressAdvanced(before: StoryQuestRow, after: StoryQuestListView): PhaseOutcome {
  const m = matchStoryRow(after.rows, before);
  if (m.kind === "ambiguous") return { kind: "pause", reason: "多个同名/近似标题，无法唯一核对进度" };
  if (m.kind === "absent") return { kind: "completed" };
  const row = m.row;
  if (row.cleared === true) return { kind: "completed" };
  if (row.ap !== before.ap) {
    if (before.progress !== null && before.total !== null && before.progress + 1 >= before.total) {
      return { kind: "completed" };
    }
    return { kind: "pause", reason: "同标题关卡费用变化，已安全暂停核对" };
  }
  if (before.progress !== null && row.progress !== null && row.progress > before.progress) {
    return { kind: "advanced" };
  }
  return { kind: "pause", reason: "尚未读到剧情进度变化" };
}

export function phaseNext(route: StoryPhaseRoute, obs: StoryPhaseObservation): StoryPhaseAction {
  route.totalSteps++;
  if (route.totalSteps > MAX_TOTAL_STEPS) return { kind: "pause", reason: "单阶段步数超出上限" };
  if (obs.defeatPrompt) return { kind: "pause", reason: "败北/续关，绝不消耗圣晶石或令咒" };
  if (obs.screen === "ap_recovery") return { kind: "pause", reason: "AP 恢复弹窗，绝不消耗苹果或圣晶石" };

  if (obs.startConfirm) {
    route.startConfirmed = true;
    route.unknownWaits = 0;
    route.listSettleWaits = 0;
    return { kind: "tap", point: obs.startConfirm, message: "确认开始 0 AP 剧情关卡" };
  }

  if (obs.screen === "interlude_story") {
    route.storySeen = true;
    route.unknownWaits = 0;
    route.listSettleWaits = 0;
    if (obs.storySkipYes) {
      route.storySkipTapsWithoutConfirm = 0;
      route.storyChoiceTaps = 0;
      if (!route.skipConfirmSent) {
        route.skipConfirmSent = true;
        return { kind: "tap", point: obs.storySkipYes, message: "确认跳过剧情" };
      }
      return { kind: "wait", reason: "等待跳过剧情生效" };
    }
    route.skipConfirmSent = false;
    if (obs.storySkip) {
      if (route.storySkipTapsWithoutConfirm >= MAX_SKIP_TAPS_WITHOUT_CONFIRM) {
        route.storySkipTapsWithoutConfirm = 0;
        route.storyChoiceTaps++;
        return {
          kind: "tap",
          point: null,
          message: "检测到剧情分支选项，无识别命中中心，停机留现场",
          isBranchChoice: true,
        };
      }
      route.storySkipTapsWithoutConfirm++;
      return { kind: "tap", point: obs.storySkip, message: "跳过剧情" };
    }
    return { kind: "wait", reason: "等待剧情按钮就绪" };
  }
  route.storySkipTapsWithoutConfirm = 0;

  if (
    obs.screen === "support_select" ||
    obs.screen === "team_confirm" ||
    obs.screen === "battle" ||
    obs.screen === "attack"
  ) {
    route.unknownWaits = 0;
    route.listSettleWaits = 0;
    if (route.battleCompleted) return { kind: "pause", reason: "战斗已完成但再次回到助战/编队或战斗页" };
    route.battleStarted = true;
    return { kind: "hand_off_battle", directBattle: obs.screen === "battle" || obs.screen === "attack" };
  }

  if (obs.completionTap) {
    route.completionSeen = true;
    route.unknownWaits = 0;
    route.listSettleWaits = 0;
    return { kind: "tap", point: obs.completionTap.point, message: obs.completionTap.message };
  }

  if (obs.listVisible) {
    if (activitySeen(route)) return { kind: "settled" };
    route.listSettleWaits++;
    if (route.listSettleWaits >= MAX_LIST_SETTLE_WAITS) return { kind: "pause", reason: "点选后未进入剧情或助战" };
    return { kind: "wait", reason: "等待剧情关卡打开" };
  }

  if (obs.screen === "unknown" && obs.rewardContinueOnly) {
    route.completionSeen = true;
    route.unknownWaits = 0;
    return { kind: "tap", point: obs.rewardContinueOnly, message: "按通关提示继续" };
  }

  route.unknownWaits++;
  if (route.unknownWaits >= MAX_UNKNOWN_WAITS) return { kind: "pause", reason: "未识别画面/特殊过场" };
  return { kind: "wait", reason: "等待剧情或过场画面切换" };
}
