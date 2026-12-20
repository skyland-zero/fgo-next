import type { FlowContext, FlowModule } from "../../types/fgo";
import { parseEventQuestOptions, runEventQuest } from "../_shared/event_quest";

// 通用活动流程（TS 骨架）：活动入口/任务/选关适配待按当期活动实机校准；
// 战斗部分走 _shared/quest_prep.ts → Zig fgo.battle-once，战后结算走 _shared/settle.ts。
const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const opts = parseEventQuestOptions(ctx.options);
    const res = runEventQuest(ctx, opts);
    if (!res.ok) {
      ctx.fail(
        `flow:event_quest 未完成（${res.outcome}）${res.reason ? ": " + res.reason : ""}`,
      );
    }
    ctx.log("info", `flow:event_quest 完成 outcome=${res.outcome} battles=${res.battlesDone}`);
  },
};

export default flow;
