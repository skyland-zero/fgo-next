import type { FlowContext, FlowModule } from "../../types/fgo";
import { navigateToQuest } from "../_shared/map_nav";
import { asInt, asStr } from "../_shared/opts";

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const warIdRaw = asInt(ctx.options.war_id, 0);
    const questIdRaw = asInt(ctx.options.quest_id, 0);
    const spotIdRaw = asInt(ctx.options.spot_id, 0);
    const maxApRaw = asInt(ctx.options.expected_max_ap, 0);

    const res = navigateToQuest(ctx, {
      chapter: asStr(ctx.options.chapter, "").trim() || undefined,
      place: asStr(ctx.options.place, "").trim() || undefined,
      warId: warIdRaw > 0 ? warIdRaw : undefined,
      questId: questIdRaw > 0 ? questIdRaw : undefined,
      spotId: spotIdRaw > 0 ? spotIdRaw : undefined,
      spotName: asStr(ctx.options.spot_name, "").trim() || undefined,
      questName: asStr(ctx.options.quest_name, "").trim() || undefined,
      expectedMaxAp: maxApRaw > 0 ? maxApRaw : undefined,
    });
    if (res !== "arrived") {
      ctx.fail(`地图导航未抵达助战页: ${res}`);
    }
    ctx.log("info", "地图导航已抵达助战选择界面");
  },
};

export default flow;
