import type { FlowContext, FlowModule } from "../../types/fgo";
import { parseCraftEssenceOptions } from "../_shared/craft_essence";
import { runCraftEssence } from "../_shared/craft_essence_runner";

// 搓丸子 / 概念礼装强化（fast 直喂 + qp_efficient 经验包；不涉及战斗）。
// 模板缺失/未校准/身份或费用不明一律 fail-closed；默认 dry_run=true（显式关闭才执行强化）。
const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const opts = parseCraftEssenceOptions(ctx.options);
    const res = runCraftEssence(ctx, opts);
    if (!res.ok) {
      ctx.fail(
        `flow:craft_essence 未完成（${res.outcome}）${res.reason ? ": " + res.reason : ""}`,
      );
    }
    ctx.log(
      "info",
      `flow:craft_essence 完成 outcome=${res.outcome} batches=${res.batches} bombs=${res.completedBombs} qp=${res.committedQp}${res.reason ? " reason=" + res.reason : ""}`,
    );
  },
};

export default flow;
