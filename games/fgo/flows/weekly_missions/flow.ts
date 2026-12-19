import type { FlowContext, FlowModule } from "../../types/fgo";
import { asBool, asInt, asNonEmptyStr, asStr } from "../_shared/opts";
import { returnToMain } from "../_shared/screen";
import { runWeeklyMissions } from "../_shared/weekly_missions";

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const res = runWeeklyMissions(ctx, {
      dryRun: asBool(ctx.options.dry_run, false),
      maxApBudget: Math.max(0, asInt(ctx.options.max_ap_budget, 0)),
      maxReplanSkips: Math.max(0, asInt(ctx.options.max_replan_skips, 20)),
      formationMode: asStr(ctx.options.formation_mode, "specified"),
      formationId: asNonEmptyStr(ctx.options.formation_id, "1"),
      strategy: asNonEmptyStr(ctx.options.strategy, "auto"),
      maxTurn: asInt(ctx.options.max_turn, 40),
    });
    if (!res.ok) {
      ctx.fail(`每周任务清理失败: ${res.reason ?? "unknown"}`);
    }
    ctx.log(
      "info",
      `每周任务清理完成: battles=${res.battlesDone} estAp=${res.estimatedApSpent}`,
    );
    returnToMain(ctx, { maxSteps: 4 });
  },
};

export default flow;
