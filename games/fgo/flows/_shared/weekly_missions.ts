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

  for (let round = 0; round < 3; round++) {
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

    let batchBattles = 0;
    let needReplan = false;
    let stopReason: "none" | "budget" | "skip_limit" | "nav_failed" = "none";

    // 按规划一次性连续执行完本批关卡（同关连刷不退出任务页），避免每场往返任务栏。
    for (const item of plan.items) {
      for (let r = 0; r < item.times; r++) {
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
        if (maxApBudget > 0 && estimatedApSpent + item.quest.ap > maxApBudget) {
          ctx.log(
            "info",
            `weekly_missions: 下一关 ${item.quest.n} (${item.quest.ap} AP) 超出剩余预算 ${maxApBudget - estimatedApSpent} AP，停止`,
          );
          stopReason = "budget";
          break;
        }

        const navRes = navigateToQuest(ctx, {
          questId: item.quest.id,
          chapter: item.quest.ch,
          place: item.quest.pl,
          questName: item.quest.n.split("·").pop(),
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
          excluded.add(item.quest.id);
          skipCount++;
          ctx.log(
            "warn",
            `weekly_missions: 关卡 ${item.quest.pl} ${item.quest.n} 未开放/不可达，拉黑并重规划 (${skipCount}/${maxSkips})`,
          );
          if (skipCount >= maxSkips) {
            ctx.log("warn", "weekly_missions: 跳过关卡数达上限，结束本轮周常规划");
            stopReason = "skip_limit";
            break;
          }
          needReplan = true;
          break;
        }
        if (navRes !== "arrived") {
          ctx.log("warn", `weekly_missions: 导航 ${item.quest.pl} 失败（可能 AP 不足或界面异常），安全结束`);
          stopReason = "nav_failed";
          break;
        }

        runOneQuestBattle(ctx, item.quest.n, opts ?? {});
        battlesDone++;
        batchBattles++;
        estimatedApSpent += item.quest.ap;
      }
      if (stopReason !== "none" || needReplan) break;
    }

    if (stopReason !== "none") break;
    // 本批尚未打任何本就遇到不可达关卡时，直接沿用当前快照重规划，不额外往返任务栏。
    if (needReplan && batchBattles === 0) continue;

    // 整批执行完（或中途打完若干场后需重规划）才回任务栏复核一次真实进度。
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
