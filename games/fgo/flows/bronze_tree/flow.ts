import type { FlowContext, FlowModule } from "../../types/fgo";
import { runBronzeTree } from "../_shared/bronze_tree";
import { asBool } from "../_shared/opts";
import { returnToMain } from "../_shared/screen";

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const dryRun = asBool(ctx.options.dry_run, false);
    const res = runBronzeTree(ctx, dryRun);
    if (!res.ok) {
      ctx.fail(`种树失败: ${res.reason ?? res.outcome}`);
    }
    ctx.log("info", `种树完成: ${res.outcome}`);
    returnToMain(ctx, { maxSteps: 3 });
  },
};

export default flow;
