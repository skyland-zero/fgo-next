import type { FlowContext } from "../../types/fgo";
import { navigateToQuest } from "./map_nav";
import { isMissionPage, readDailyAndWeeklyMissions } from "./mission_claim";
import { planWeeklyMissions, type RawMissionEntry } from "./mission_planner";
import { isMainInterface } from "./screen";
import { advanceSettlement } from "./settle";
import { runQuestBattleTS } from "./quest_prep";

// FGO 每周御主任务自动规划与执行（纯 TS，独立可运行 & 可被 daily_routine 调度）。
// 规则：账号进度无需手填，遇到未开放/不可导航关卡自动加入黑名单并重规划；
// 默认 apples=0（绝不吃苹果），支持可选 maxApBudget。

export interface WeeklyMissionsOptions {
  readonly dryRun?: boolean;
  readonly maxReplanSkips?: number;
  /** 本阶段最多允许消耗的估算 AP（0 = 不限）。 */
  readonly maxApBudget?: number;
  readonly formationMode?: string;
  readonly formationId?: string;
  readonly strategy?: string;
  readonly maxTurn?: number;
}

export interface WeeklyMissionsResult {
  readonly ok: boolean;
  readonly battlesDone: number;
  readonly estimatedApSpent: number;
  readonly dailySnapshot: RawMissionEntry[];
  readonly weeklySnapshot: RawMissionEntry[];
  readonly reason?: string;
}

function isNonSettleAfterBattle(ctx: FlowContext): boolean {
  return (
    isMainInterface(ctx) ||
    isMissionPage(ctx) ||
    ctx.match("support/header_select", 0.05, { x: 900, y: 0, w: 380, h: 95 }) !== null
  );
}

function runOneQuestBattle(
  ctx: FlowContext,
  questTitle: string,
  opts: WeeklyMissionsOptions,
): void {
  const br = runQuestBattleTS(ctx, {
    questTitle,
    strategy: opts.strategy || "auto",
    maxTurn: opts.maxTurn ?? 40,
    apples: 0,
    formationMode: opts.formationMode,
    formationId: opts.formationId,
  });
  if (br.outcome !== "won") {
    throw new Error(`weekly_missions: 战前准备/战斗未完成 (${br.outcome})`);
  }
  advanceSettlement(ctx, {
    isDonePage: (c) =>
      isMainInterface(c) || c.match("map/quest_enter", 0.04, { x: 850, y: 120, w: 420, h: 180 }) !== null,
    isNonSettlePage: isNonSettleAfterBattle,
    doneLabel: "主界面/关卡界面",
    timeoutMs: 90_000,
  });
}

export function runWeeklyMissions(
  ctx: FlowContext,
  opts?: WeeklyMissionsOptions,
): WeeklyMissionsResult {
  const dryRun = opts?.dryRun ?? false;
  const maxSkips = Math.max(0, opts?.maxReplanSkips ?? 20);
  const maxApBudget = Math.max(0, opts?.maxApBudget ?? 0);

  const read = readDailyAndWeeklyMissions(ctx);
  if (!read.ok) {
    return {
      ok: false,
      battlesDone: 0,
      estimatedApSpent: 0,
      dailySnapshot: [],
      weeklySnapshot: [],
      reason: read.reason ?? "read_missions_failed",
    };
  }

  const daily = read.daily.slice();
  const weekly = read.weekly.slice();
  const excluded = new Set<number>();
  let skipCount = 0;
  let battlesDone = 0;
  let estimatedApSpent = 0;

  for (;;) {
    if (ctx.cancelled()) {
      return {
        ok: false,
        battlesDone,
        estimatedApSpent,
        dailySnapshot: daily,
        weeklySnapshot: weekly,
        reason: "cancelled",
      };
    }

    const plan = planWeeklyMissions(weekly, { excludedQuestIds: excluded });
    ctx.log(
      "info",
      `weekly_missions: 规划 ${plan.items.length} 关，预计 ${plan.totalAp} AP，搜索 ${plan.searchNodes} 节点，未纳入 ${plan.unsolvable.length} 条`,
    );
    for (const it of plan.items) {
      ctx.log("info", `  [计划] ${it.quest.pl} ${it.quest.n} x${it.times} (${it.totalAp} AP)`);
    }
    for (const u of plan.unsolvable) {
      ctx.log("info", `  [跳过] ${u.mission.raw.desc} (${u.reason})`);
    }
    if (dryRun || plan.items.length === 0) break;

    const next = plan.items[0];
    if (maxApBudget > 0 && estimatedApSpent + next.quest.ap > maxApBudget) {
      ctx.log(
        "info",
        `weekly_missions: 下一关 ${next.quest.n} (${next.quest.ap} AP) 超出剩余预算 ${maxApBudget - estimatedApSpent} AP，停止`,
      );
      break;
    }

    const navRes = navigateToQuest(ctx, {
      questId: next.quest.id,
      chapter: next.quest.ch,
      place: next.quest.pl,
      questName: next.quest.n.split("·").pop(),
    });
    if (navRes === "cancelled") {
      return {
        ok: false,
        battlesDone,
        estimatedApSpent,
        dailySnapshot: daily,
        weeklySnapshot: weekly,
        reason: "cancelled",
      };
    }
    if (navRes === "unavailable") {
      excluded.add(next.quest.id);
      skipCount++;
      ctx.log(
        "warn",
        `weekly_missions: 关卡 ${next.quest.pl} ${next.quest.n} 未开放/不可达，拉黑并重规划 (${skipCount}/${maxSkips})`,
      );
      if (skipCount >= maxSkips) {
        ctx.log("warn", "weekly_missions: 跳过关卡数达上限，结束本轮周常规划");
        break;
      }
      continue;
    }
    if (navRes !== "arrived") {
      ctx.log("warn", `weekly_missions: 导航 ${next.quest.pl} 失败（可能 AP 不足或界面异常），安全结束`);
      break;
    }

    runOneQuestBattle(ctx, next.quest.n, opts ?? {});
    battlesDone++;
    estimatedApSpent += next.quest.ap;

    // 战后回任务栏复核真实进度，防止多刷/漏刷
    const recheck = readDailyAndWeeklyMissions(ctx);
    if (!recheck.ok) {
      ctx.log("warn", "weekly_missions: 战后复核任务栏失败，安全结束周常循环");
      break;
    }
    daily.splice(0, daily.length, ...recheck.daily);
    weekly.splice(0, weekly.length, ...recheck.weekly);
  }

  return {
    ok: true,
    battlesDone,
    estimatedApSpent,
    dailySnapshot: daily,
    weeklySnapshot: weekly,
  };
}
