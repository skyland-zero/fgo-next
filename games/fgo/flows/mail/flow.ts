import type { FlowContext } from "../../types/fgo";
import { asBool, asInt, asNonEmptyStr } from "../_shared/opts";
import { runGiftbox } from "../_shared/giftbox";

// 整理礼物盒（TS 流程）：复用 _shared/giftbox.ts（与强化从者 tidy_giftbox 同一实现）。

export default {
  run(ctx: FlowContext): void {
    const o = ctx.options || {};
    const res = runGiftbox(ctx, {
      mode: asNonEmptyStr(o.mode, "stack") === "all" ? "all" : "stack",
      maxStack: asInt(o.max_stack, 10),
      maxSelect: asInt(o.max_select, 99),
      star3: asBool(o.star3, true),
      star4: asBool(o.star4, true),
      star5: asBool(o.star5, true),
      scrollsPerBatch: asInt(o.scrolls_per_batch, 10),
      maxBatches: asInt(o.max_batches, 20),
      label: "礼物盒",
      dryRun: asBool(o.dry_run, false),
    });
    if (!res.ok) ctx.fail("整理礼物盒失败，停机保留现场");
  },
};
