import type { FlowContext, FlowModule } from "../../types/fgo";
import { parseBondCycleOptions, runBondCycle } from "../_shared/bond_cycle";

// 梦火续杯 / 羁绊轮换（TS 骨架）：复用 bond_stop 结算观察 + quest_prep → Zig fgo.battle-once → settle。
const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const opts = parseBondCycleOptions(ctx.options);
    const res = runBondCycle(ctx, opts);
    if (!res.ok) {
      ctx.fail(`flow:bond_cycle 未完成（${res.outcome}）${res.reason ? ": " + res.reason : ""}`);
    }
    ctx.log(
      "info",
      `flow:bond_cycle 完成 outcome=${res.outcome} battles=${res.battlesDone} actions=${res.actionsDone}`,
    );
  },
};

export default flow;
