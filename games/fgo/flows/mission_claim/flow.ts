import type { FlowContext, FlowModule } from "../../types/fgo";
import {
  ALL_MISSION_TABS,
  claimAllMissions,
  readDailyAndWeeklyMissions,
  type MissionTab,
} from "../_shared/mission_claim";
import { asBool, asNonEmptyStr } from "../_shared/opts";
import { returnToMain } from "../_shared/screen";

function parseTabs(raw: string): MissionTab[] {
  const valid = new Set<string>(ALL_MISSION_TABS);
  const out: MissionTab[] = [];
  for (const part of raw.split(",")) {
    const t = part.trim().toLowerCase();
    if (valid.has(t) && out.indexOf(t as MissionTab) < 0) out.push(t as MissionTab);
  }
  return out.length > 0 ? out : [...ALL_MISSION_TABS];
}

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const readOnly = asBool(ctx.options.read_only, false);
    const tabs = parseTabs(asNonEmptyStr(ctx.options.tabs, ALL_MISSION_TABS.join(",")));

    if (readOnly) {
      const res = readDailyAndWeeklyMissions(ctx);
      if (!res.ok) ctx.fail(`读取御主任务失败: ${res.reason ?? "unknown"}`);
      ctx.log("info", `每日任务 ${res.daily.length} 条，每周任务 ${res.weekly.length} 条`);
      for (const m of res.daily) ctx.log("info", `[每日] ${m.current}/${m.target} ${m.desc}`);
      for (const m of res.weekly) ctx.log("info", `[每周] ${m.current}/${m.target} ${m.desc}`);
      return;
    }

    const res = claimAllMissions(ctx, tabs);
    if (!res.ok) {
      ctx.fail(`任务栏领取失败: ${res.reason ?? "unknown"}`);
    }
    ctx.log("info", `任务栏领取完成，已领取页签: ${res.claimedTabs.join(",") || "无"}`);
    returnToMain(ctx, { maxSteps: 4 });
  },
};

export default flow;
