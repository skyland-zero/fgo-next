import type { FlowContext, FlowModule } from "../../types/fgo";
import { runBronzeTree } from "../_shared/bronze_tree";
import { runSpaceReliefIfNeeded } from "../_shared/craft_essence_runner";
import { runAllDailyFreeSummons } from "../_shared/daily_summon";
import {
  GRAND_CLASSES,
  GRAND_DIFFICULTIES,
  GRAND_TEMPOS,
  GRAND_VARIANTS,
  probeGrandDuel,
  returnFromGrandToMain,
  runGrandDuel,
} from "../_shared/grand_duel";
import { runLogin } from "../_shared/login";
import { navigateToQuest } from "../_shared/map_nav";
import {
  ALL_MISSION_TABS,
  claimAllMissions,
  isMissionPage,
  readDailyAndWeeklyMissions,
  type MissionTab,
} from "../_shared/mission_claim";
import type { RawMissionEntry } from "../_shared/mission_planner";
import { asBool, asEnum, asInt, asNonEmptyStr, asStr } from "../_shared/opts";
import { isMainInterface, returnToMain } from "../_shared/screen";
import { advanceSettlement } from "../_shared/settle";
import { runQuestBattleTS } from "../_shared/quest_prep";
import { runWeeklyMissions } from "../_shared/weekly_missions";

// 每日任务纯开关调度器（所有子能力均可作为独立 flow 单独运行）：
//   1. login    → fgo.login
//   2. summon   → _shared/daily_summon（全卡池多友情池绕圈全扫，严禁碰有偿石）
//   3. craft    → _shared/craft_essence_runner（礼装栏位空闲 ≤ 阈值时 fast 清理；仅 1★/2★ 未强化，受 QP 预算限制）
//   4. grand    → _shared/grand_duel（独立职阶/编队，支持免罐跳过与罐数阈值防溢出）
//   5. weekly   → _shared/weekly_missions（最小 AP 规划，未开放自动跳过重规划）
//   6. fuyuki   → 冬木 1-0-0 (强校验 AP<=3) 补足每日 3 次通关差额
//   7. claim    → _shared/mission_claim（默认全部领取 4 个页签）
//   8. tree     → _shared/bronze_tree（剩余自然 AP 全换青铜果实）

const FUYUKI_XA = {
  questId: 93000001,
  chapter: "1-0",
  place: "1-0-0",
  questName: "宅邸残迹",
  expectedMaxAp: 3,
} as const;

function parseTabs(raw: string): MissionTab[] {
  const valid = new Set<string>(ALL_MISSION_TABS);
  const out: MissionTab[] = [];
  for (const part of raw.split(",")) {
    const t = part.trim().toLowerCase();
    if (valid.has(t) && out.indexOf(t as MissionTab) < 0) out.push(t as MissionTab);
  }
  return out.length > 0 ? out : [...ALL_MISSION_TABS];
}

function computeRemainingDailyClears(daily: readonly RawMissionEntry[]): number {
  let maxRem = 0;
  for (const m of daily) {
    if (m.completed) continue;
    const rem = Math.max(0, m.target - m.current);
    const s = m.desc.replace(/\s+/g, "");
    if (/通关.*关卡|进行.*关卡/.test(s) && rem > maxRem) maxRem = rem;
  }
  return Math.min(maxRem, 3);
}

function isNonSettleAfterBattle(ctx: FlowContext): boolean {
  return (
    isMainInterface(ctx) ||
    isMissionPage(ctx) ||
    ctx.match("support/header_select", 0.05, { x: 900, y: 0, w: 380, h: 95 }) !== null
  );
}

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const dryRun = asBool(ctx.options.dry_run, false);
    const dailyMaxAp = Math.max(0, asInt(ctx.options.daily_max_ap, 0));

    const enableLogin = asBool(ctx.options.enable_login, true);
    const enableSummon = asBool(ctx.options.enable_summon, true);
    const enableCraftEssence = asBool(ctx.options.enable_craft_essence, false);
    const craftTriggerFreeSlots = Math.max(0, asInt(ctx.options.craft_trigger_free_slots, 15));
    const craftTargetFreeSlots = Math.max(0, asInt(ctx.options.craft_target_free_slots, 40));
    const craftMaxBatches = Math.max(1, asInt(ctx.options.craft_max_batches, 3));
    const craftMaxQp = Math.max(0, asInt(ctx.options.craft_max_qp, 100000));
    const craftCfg = {
      triggerFreeSlots: craftTriggerFreeSlots,
      targetFreeSlots: craftTargetFreeSlots,
      maxBatches: craftMaxBatches,
      maxQp: craftMaxQp,
    };
    const enableGrand = asBool(ctx.options.enable_grand, false);
    const enableWeekly = asBool(ctx.options.enable_weekly, true);
    const enableFuyuki = asBool(ctx.options.enable_fuyuki_fallback, true);
    const enableClaim = asBool(ctx.options.enable_claim, true);
    const enableTree = asBool(ctx.options.enable_tree, true);

    const grandOnZeroPod = asEnum(ctx.options.grand_on_zero_pod, ["skip", "natural_ap", "runs"] as const, "skip");
    const grandOnNormalPod = asEnum(
      ctx.options.grand_on_normal_pod,
      ["skip", "clear_on_threshold", "always"] as const,
      "clear_on_threshold",
    );
    const grandPodThreshold = Math.max(0, asInt(ctx.options.grand_pod_threshold, 7));
    const grandDailyRuns = Math.max(1, asInt(ctx.options.grand_daily_runs, 3));
    const grandClass = asEnum(ctx.options.grand_class, GRAND_CLASSES, "ex2");
    const grandDiff = asEnum(ctx.options.grand_difficulty, GRAND_DIFFICULTIES, "primary");
    const grandVariant = asEnum(ctx.options.grand_variant, GRAND_VARIANTS, "auto");
    const grandTempo = asEnum(ctx.options.grand_tempo, GRAND_TEMPOS, "balanced");
    const grandFormationMode = asStr(ctx.options.grand_formation_mode, "smart");
    const grandFormationId = asNonEmptyStr(ctx.options.grand_formation_id, "1");
    const grandStrategy = asNonEmptyStr(ctx.options.grand_strategy, "smart");
    const grandPlan = asStr(ctx.options.grand_plan, "");

    const fuyukiFormationMode = asStr(ctx.options.fuyuki_formation_mode, "smart");
    const fuyukiFormationId = asNonEmptyStr(ctx.options.fuyuki_formation_id, "1");
    const strategy = asNonEmptyStr(ctx.options.strategy, "auto");
    const maxTurn = asInt(ctx.options.max_turn, 40);
    const maxSkips = Math.max(0, asInt(ctx.options.max_replan_skips, 20));
    const claimTabs = parseTabs(asNonEmptyStr(ctx.options.claim_tabs, ALL_MISSION_TABS.join(",")));

    let estApSpent = 0;
    let totalBattlesDone = 0;
    let dailySnapshot: RawMissionEntry[] | null = null;
    let craftGuardDone = false;

    const runCraftGuard = (label: string): void => {
      craftGuardDone = true;
      const rr = runSpaceReliefIfNeeded(ctx, craftCfg);
      if (!rr.attempted) {
        ctx.log("info", `daily_routine [${label}]: 搓丸子未触发 (${rr.reason})`);
        return;
      }
      if (!rr.ok) {
        ctx.log(
          "warn",
          `daily_routine [${label}]: 搓丸子未完全成功 (${rr.reason})，继续后续步骤 (batches=${rr.batches} qp=${rr.committedQp})`,
        );
        return;
      }
      ctx.log(
        "info",
        `daily_routine [${label}]: 搓丸子完成 batches=${rr.batches} qp=${rr.committedQp} 空闲=${rr.before?.free ?? "?"}→${rr.after?.free ?? "?"}`,
      );
    };

    const remainingBudget = (): number => {
      if (dailyMaxAp <= 0) return 0;
      return Math.max(0, dailyMaxAp - estApSpent);
    };
    const budgetExhausted = (): boolean => dailyMaxAp > 0 && estApSpent >= dailyMaxAp;

    // 1) 登录
    if (enableLogin && !dryRun) {
      ctx.log("info", "daily_routine [1/8]: 登录");
      if (!runLogin(ctx)) ctx.fail("登录未抵达主界面");
    }

    // 2) 每日免费召唤（全卡池多友情池/多免费单抽绕圈）
    if (enableSummon && !dryRun) {
      ctx.log("info", "daily_routine [2/8]: 每日免费召唤");
      let s = runAllDailyFreeSummons(ctx);
      if (!s.ok && s.reason === "storage_full" && enableCraftEssence) {
        ctx.log("warn", "daily_routine: 免费召唤遇满包弹窗，先搓丸子清理礼装栏位后重试一次");
        const rr = runSpaceReliefIfNeeded(ctx, craftCfg);
        craftGuardDone = true;
        if (rr.attempted) {
          ctx.log(
            "info",
            `daily_routine: 满包应急搓丸子 attempted=true ok=${rr.ok} reason=${rr.reason} batches=${rr.batches} qp=${rr.committedQp} 空闲=${rr.before?.free ?? "?"}→${rr.after?.free ?? "?"}`,
          );
        } else {
          ctx.log("info", `daily_routine: 满包应急未触发搓丸子 (${rr.reason})`);
        }
        if (rr.ok) {
          s = runAllDailyFreeSummons(ctx);
        }
      }
      if (!s.ok) ctx.fail(`每日免费召唤失败: ${s.reason ?? s.outcome}`);
      ctx.log("info", `daily_routine: 免费召唤 fp10=${s.fpDraws} single=${s.singleDraws} banners=${s.bannersScanned}`);
    }

    // 3) 搓丸子礼装栏位守卫（空闲 ≤ 触发阈值时 fast 清理到目标空闲；失败仅 warn 不阻断日常）
    if (enableCraftEssence && !dryRun) {
      if (craftGuardDone) {
        ctx.log("info", "daily_routine [3/8]: 搓丸子守卫已在免费召唤满包应急中执行，跳过重复清理");
      } else {
        ctx.log("info", "daily_routine [3/8]: 搓丸子礼装栏位守卫");
        runCraftGuard("3/8");
      }
    }

    // 4) 冠位戴冠战调度（任何异常/跳过/免罐不想刷都不阻断后续领奖与种树）
    if (enableGrand && !(grandOnZeroPod === "skip" && grandOnNormalPod === "skip")) {
      ctx.log("info", `daily_routine [4/8]: 冠位戴冠战探测 (${grandClass} ${grandDiff})`);
      const probe = probeGrandDuel(ctx, grandClass, grandDiff, grandVariant);
      if (!probe.ok) {
        ctx.log("warn", `daily_routine: 冠位探测失败 (${probe.reason ?? "unknown"})，跳过`);
      } else {
        ctx.log("info", `daily_routine: 冠位状态 podCount=${probe.podCount ?? "未知"} podCost=${probe.podCost}`);
        let policy: "any" | "zero_only" | "min_pods" | null = null;
        let runs = grandDailyRuns;

        if (probe.podCost === "zero") {
          if (grandOnZeroPod === "skip") {
            ctx.log("info", "daily_routine: 检测到免罐期，但 grand_on_zero_pod=skip（节省体力），跳过");
          } else {
            policy = "zero_only";
            runs = grandOnZeroPod === "natural_ap" ? 0 : grandDailyRuns;
          }
        } else {
          if (grandOnNormalPod === "skip") {
            ctx.log("info", "daily_routine: 非免罐期且 grand_on_normal_pod=skip，跳过");
          } else if (grandOnNormalPod === "clear_on_threshold") {
            policy = "min_pods";
            runs = grandDailyRuns;
          } else {
            policy = "any";
            runs = grandDailyRuns;
          }
        }

        if (policy && !dryRun && !budgetExhausted()) {
          const gr = runGrandDuel(ctx, {
            grandClass,
            difficulty: grandDiff,
            variant: grandVariant,
            tempo: grandTempo,
            runs,
            podPolicy: policy,
            minPods: grandPodThreshold,
            reservePods: 0,
            maxApBudget: remainingBudget(),
            formationMode: grandFormationMode,
            formationId: grandFormationId,
            strategy: grandStrategy,
            plan: grandPlan,
            maxTurn,
            apples: 0,
            stopOnDefeat: true,
            preProbed: probe,
          });
          totalBattlesDone += gr.battlesDone;
          estApSpent += gr.estimatedApSpent;
          ctx.log("info", `daily_routine: 冠位结束 outcome=${gr.outcome} battles=${gr.battlesDone} estAp=${gr.estimatedApSpent}`);
        } else if (policy && dryRun) {
          ctx.log("info", `daily_routine: dry_run=true，若实跑将执行冠位 policy=${policy} runs=${runs}`);
        }
      }
      // 无论探测成功/跳过/体力不足，先用冠位专属返回退回主界面，再交接给后续步骤。
      returnFromGrandToMain(ctx, 5);
    } else if (enableGrand) {
      ctx.log("info", "daily_routine [4/8]: 免罐与非免罐均设为 skip，免进冠位页直接跳过");
    }

    // 5) 每周御主任务自动规划（未开放跳过重规划）
    if (enableWeekly && !budgetExhausted()) {
      ctx.log("info", "daily_routine [5/8]: 每周任务识别与规划");
      const wr = runWeeklyMissions(ctx, {
        dryRun,
        maxReplanSkips: maxSkips,
        maxApBudget: remainingBudget(),
        formationMode: fuyukiFormationMode,
        formationId: fuyukiFormationId,
        strategy,
        maxTurn,
      });
      if (!wr.ok) {
        ctx.log("warn", `daily_routine: 每周任务阶段未完成 (${wr.reason ?? "unknown"})，继续后续步骤`);
      } else {
        dailySnapshot = wr.dailySnapshot;
        totalBattlesDone += wr.battlesDone;
        estApSpent += wr.estimatedApSpent;
        ctx.log("info", `daily_routine: 每周任务完成 battles=${wr.battlesDone} estAp=${wr.estimatedApSpent}`);
      }
    }

    // 6) 冬木 3 AP 补足剩余每日通关次数（冠位与周常场次会自动抵扣）
    if (enableFuyuki && !dryRun && !budgetExhausted()) {
      if (!dailySnapshot) {
        const read = readDailyAndWeeklyMissions(ctx);
        if (read.ok) dailySnapshot = read.daily;
      }
      const need = dailySnapshot ? computeRemainingDailyClears(dailySnapshot) : 0;
      if (need > 0) {
        ctx.log("info", `daily_routine [6/8]: 每日通关差 ${need} 次，补刷冬木 X-A (<=3 AP)`);
        for (let i = 0; i < need && !ctx.cancelled(); i++) {
          if (dailyMaxAp > 0 && estApSpent + FUYUKI_XA.expectedMaxAp > dailyMaxAp) {
            ctx.log("info", `daily_routine: 达到每日 AP 预算 (${estApSpent}/${dailyMaxAp})，停止冬木补关`);
            break;
          }
          const navRes = navigateToQuest(ctx, FUYUKI_XA);
          if (navRes !== "arrived") {
            ctx.log("warn", `daily_routine: 冬木 X-A 第 ${i + 1} 次导航=${navRes}，停止补关`);
            break;
          }
          const br = runQuestBattleTS(ctx, {
            questTitle: FUYUKI_XA.questName,
            strategy,
            maxTurn,
            apples: 0,
            formationMode: fuyukiFormationMode,
            formationId: fuyukiFormationId,
          });
          if (br.outcome !== "won") {
            ctx.log("warn", `daily_routine: 冬木 X-A 第 ${i + 1} 次战斗=${br.outcome}，停止补关`);
            break;
          }
          advanceSettlement(ctx, {
            isDonePage: (c) =>
              isMainInterface(c) || c.match("map/quest_enter", 0.04, { x: 850, y: 120, w: 420, h: 180 }) !== null,
            isNonSettlePage: isNonSettleAfterBattle,
            doneLabel: "主界面/关卡界面",
            timeoutMs: 90_000,
          });
          totalBattlesDone++;
          estApSpent += FUYUKI_XA.expectedMaxAp;
        }
      } else {
        ctx.log("info", "daily_routine [6/8]: 每日通关任务已达成或未读到待补项，无需冬木补关");
      }
    }

    // 7) 全部领取御主任务栏奖励（默认 daily/weekly/limited/extra）
    if (enableClaim && !dryRun) {
      ctx.log("info", `daily_routine [7/8]: 任务栏全部领取 (${claimTabs.join(",")})`);
      const cr = claimAllMissions(ctx, claimTabs);
      if (!cr.ok) ctx.fail(`任务栏领取中止: ${cr.reason ?? "unknown"}`);
      ctx.log("info", `daily_routine: 已领取页签=${cr.claimedTabs.join(",") || "无"}`);
    }

    // 8) 种树存体力（剩余自然 AP 全换青铜果实）
    if (enableTree && !dryRun) {
      ctx.log("info", "daily_routine [8/8]: 种树存体力");
      const tr = runBronzeTree(ctx, false);
      if (!tr.ok) ctx.fail(`种树中止: ${tr.reason ?? tr.outcome}`);
      ctx.log("info", `daily_routine: 种树结果=${tr.outcome}`);
    }

    if (!dryRun) returnToMain(ctx, { maxSteps: 4 });
    ctx.log(
      "info",
      `${dryRun ? "daily_routine: dry_run 完成" : "daily_routine: 每日全流程完成"} (battles=${totalBattlesDone}, estAp=${estApSpent})`,
    );
  },
};

export default flow;
