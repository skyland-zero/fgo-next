import type { FlowContext, FlowModule } from "../../types/fgo";
import {
  GRAND_CLASSES,
  GRAND_DIFFICULTIES,
  GRAND_TEMPOS,
  GRAND_VARIANTS,
  returnFromGrandToMain,
  runGrandDuel,
  type GrandPodPolicy,
} from "../_shared/grand_duel";
import { asBool, asEnum, asInt, asNonEmptyStr, asStr } from "../_shared/opts";

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const grandClass = asEnum(ctx.options.class, GRAND_CLASSES, "ex2");
    const difficulty = asEnum(ctx.options.difficulty, GRAND_DIFFICULTIES, "primary");
    const variant = asEnum(ctx.options.variant, GRAND_VARIANTS, "auto");
    const tempo = asEnum(ctx.options.tempo, GRAND_TEMPOS, "balanced");
    const podPolicy = asEnum(
      ctx.options.pod_policy,
      ["any", "zero_only", "min_pods"] as const,
      "any",
    ) as GrandPodPolicy;

    const res = runGrandDuel(ctx, {
      grandClass,
      difficulty,
      variant,
      tempo,
      runs: Math.max(0, asInt(ctx.options.runs, 3)),
      podPolicy,
      minPods: Math.max(0, asInt(ctx.options.min_pods, 7)),
      reservePods: Math.max(0, asInt(ctx.options.reserve_pods, 0)),
      probeOnly: asBool(ctx.options.probe_only, false),
      formationMode: asStr(ctx.options.formation_mode, "specified"),
      formationId: asNonEmptyStr(ctx.options.formation_id, "1"),
      strategy: asNonEmptyStr(ctx.options.strategy, "smart"),
      plan: asStr(ctx.options.plan, ""),
      support: asStr(ctx.options.support, ""),
      supportTemplate: asStr(ctx.options.support_template, ""),
      maxTurn: asInt(ctx.options.max_turn, 40),
      apples: Math.max(0, asInt(ctx.options.apples, 0)),
      appleKind: asInt(ctx.options.apple_kind, 2),
      stopOnDefeat: asBool(ctx.options.stop_on_defeat, true),
    });

    if (!res.ok) {
      ctx.fail(`冠位戴冠战失败: ${res.reason ?? res.outcome}`);
    }
    ctx.log(
      "info",
      `冠位戴冠战结束: outcome=${res.outcome} battles=${res.battlesDone} estAp=${res.estimatedApSpent} podCount=${res.podCount ?? "未知"} podCost=${res.podCost}`,
    );
    returnFromGrandToMain(ctx, 4);
  },
};

export default flow;
