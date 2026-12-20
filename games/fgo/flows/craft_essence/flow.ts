import type { FlowContext, FlowModule } from "../../types/fgo";
import { parseCraftEssenceOptions, runCraftEssence } from "../_shared/craft_essence";

// 搓丸子 / 概念礼装强化（TS 骨架，不涉及战斗）。
// 当前只完成选项/纯规划器/安全约束与模板预检；截图采集 craft_essence/ 模板后再接入页面适配层。
const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const opts = parseCraftEssenceOptions(ctx.options);
    const res = runCraftEssence(ctx, opts);
    if (!res.ok) {
      ctx.fail(
        `flow:craft_essence 未执行（${res.outcome}）${res.reason ? ": " + res.reason : ""}`,
      );
    }
    ctx.log("info", `flow:craft_essence 完成 outcome=${res.outcome}`);
  },
};

export default flow;
