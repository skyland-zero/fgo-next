import type { FlowContext, FlowModule } from "../../types/fgo";
import { runLottery } from "../_shared/lottery";
import { asEnum, asInt } from "../_shared/opts";

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const mode = asEnum(ctx.options.mode, ["single_pool", "infinity_pool"] as const, "single_pool");
    const ok = runLottery(ctx, {
      mode,
      maxTaps: asInt(ctx.options.max_taps, 20000),
      maxRounds: asInt(ctx.options.max_rounds, 0),
      timeoutMs: asInt(ctx.options.timeout_ms, 90_000),
    });
    if (!ok) {
      ctx.fail(`奖池任务(${mode})失败或停机保留现场`);
    }
  },
};

export default flow;
