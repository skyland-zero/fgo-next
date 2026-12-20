import type { FlowContext, FlowModule } from "../../types/fgo";
import { parseFreeClearOptions, runFreeClear } from "../_shared/free_clear";

// 0 AP 自由本多章连清（TS 骨架）：台账选关 → map_nav → 0 AP 硬门控 → quest_prep + Zig fgo.battle-once → settle。
const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const opts = parseFreeClearOptions(ctx.options);
    const res = runFreeClear(ctx, opts);
    if (!res.ok) {
      ctx.fail(`flow:free_clear 未完成（${res.outcome}）${res.reason ? ": " + res.reason : ""}`);
    }
    ctx.log(
      "info",
      `flow:free_clear 完成 outcome=${res.outcome} battles=${res.battlesDone} skipped=${res.skipped}`,
    );
  },
};

export default flow;
