import type { FlowContext, FlowModule } from "../../types/fgo";
import { runAllDailyFreeSummons } from "../_shared/daily_summon";
import { asBool, asInt } from "../_shared/opts";

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const res = runAllDailyFreeSummons(ctx, {
      drawFreeFp: asBool(ctx.options.draw_free_fp, true),
      drawFreeSingle: asBool(ctx.options.draw_free_single, true),
      maxBanners: asInt(ctx.options.max_banners, 15),
      maxDrawsPerBanner: asInt(ctx.options.max_draws_per_banner, 10),
      maxTotalDraws: asInt(ctx.options.max_total_draws, 30),
    });
    if (!res.ok) {
      ctx.fail(`每日免费召唤失败: ${res.reason ?? res.outcome}`);
    }
    ctx.log(
      "info",
      `每日免费召唤完成: outcome=${res.outcome} fp10=${res.fpDraws} single=${res.singleDraws} banners=${res.bannersScanned}`,
    );
  },
};

export default flow;
