import type { FlowContext, FlowModule } from "../../types/fgo";
import {
  runAllDailyFreeSummons,
  runDailyPaidStory,
  runFpPaidLoop,
  runTalismanSummon,
} from "../_shared/daily_summon";
import { asBool, asEnum, asInt } from "../_shared/opts";

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const mode = asEnum(
      ctx.options.mode,
      ["free", "paid_story", "fp_paid", "talisman"] as const,
      "free",
    );
    const res =
      mode === "paid_story"
        ? runDailyPaidStory(ctx, {
            paidStory: asBool(ctx.options.paid_story, false),
            maxBanners: asInt(ctx.options.max_banners, 14),
          })
        : mode === "fp_paid"
          ? runFpPaidLoop(ctx, {
              confirmed: asBool(ctx.options.confirm_paid_fp, false),
              times: asInt(ctx.options.times, 10),
            })
          : mode === "talisman"
            ? runTalismanSummon(ctx, {
                confirmed: asBool(ctx.options.confirm_tickets, false),
                times: asInt(ctx.options.times, 10),
              })
            : runAllDailyFreeSummons(ctx, {
                drawFreeFp: asBool(ctx.options.draw_free_fp, true),
                drawFreeSingle: asBool(ctx.options.draw_free_single, true),
                maxBanners: asInt(ctx.options.max_banners, 15),
                maxDrawsPerBanner: asInt(ctx.options.max_draws_per_banner, 10),
                maxTotalDraws: asInt(ctx.options.max_total_draws, 30),
              });
    if (!res.ok) {
      ctx.fail(`召唤任务(${mode})失败: ${res.reason ?? res.outcome}`);
    }
    ctx.log(
      "info",
      `召唤任务(${mode})完成: outcome=${res.outcome} fp=${res.fpDraws} single=${res.singleDraws} banners=${res.bannersScanned}${res.reason ? ` reason=${res.reason}` : ""}`,
    );
  },
};

export default flow;
