import type { FlowContext, FlowModule } from "../../types/fgo";
import { parsePrismShopOptions, runPrismShop } from "../_shared/prism_shop";

// 魔力棱镜商店白名单购买（TS 骨架，先支持风暴罐补货）。
// 默认 dry_run=true；缺 prism_shop/ 模板时非 dry_run 预检 fail-closed，不点击。
const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const opts = parsePrismShopOptions(ctx.options);
    const res = runPrismShop(ctx, opts);
    if (!res.ok) {
      ctx.fail(`flow:prism_shop 未完成（${res.outcome}）${res.reason ? ": " + res.reason : ""}`);
    }
    ctx.log("info", `flow:prism_shop 完成 outcome=${res.outcome} planned_cost=${res.plannedCost ?? 0}`);
  },
};

export default flow;
