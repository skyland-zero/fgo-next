import type { FlowContext, FlowModule } from "../../types/fgo";
import { parseOrdealCallOptions, runOrdealCall, type OrdealCallAdapters, type OrdealCallPodProbe } from "../_shared/ordeal_call";

// 白纸化地球 / Ordeal Call（TS 骨架）：
// TS 导航 + 风暴罐预算 → _shared/quest_prep.ts（TS 战前 + Zig fgo.battle-once）→ _shared/settle.ts。
// 当前 ORDEAL_SPOT_OVERRIDES 为空且模板未采集，预检 fail-closed；风暴罐探针适配器待实机校准后替换。
const adapters: OrdealCallAdapters = {
  probePod(_ctx: FlowContext, _opts): OrdealCallPodProbe {
    return {
      ok: false,
      podCount: null,
      podCost: "unknown",
      reason: "storm_pod_probe_adapter_pending",
    };
  },
};

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const opts = parseOrdealCallOptions(ctx.options);
    const res = runOrdealCall(ctx, opts, adapters);
    if (!res.ok) {
      ctx.fail(
        `flow:ordeal_call 未完成（${res.outcome}）${res.reason ? ": " + res.reason : ""}`,
      );
    }
    ctx.log("info", `flow:ordeal_call 完成 outcome=${res.outcome} battles=${res.battlesDone}`);
  },
};

export default flow;
