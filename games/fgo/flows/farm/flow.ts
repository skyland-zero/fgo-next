import type { FlowContext, FlowModule, Rect } from "../../types/fgo";
import { asBool, asInt, asStr } from "../_shared/opts";
import { runQuestBattleTS } from "../_shared/quest_prep";
import { isMainInterface } from "../_shared/screen";
import { advanceSettlement } from "../_shared/settle";

// 自动刷本（TS 外层 + Zig 纯战斗热循环 fgo.battle-once）。
// 战前 AP/苹果、助战、编队与战后结算均在 TS 可热重载；战斗期间零 JS 开销。

const SUPPORT_HEADER_ROI: Rect = { x: 900, y: 0, w: 380, h: 95 };
const ATTACK_ROI: Rect = { x: 1155, y: 635, w: 55, h: 47 };
const QUEST_ENTER_ROI: Rect = { x: 850, y: 120, w: 420, h: 180 };

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const times = Math.max(0, asInt(ctx.options.times, 1));
    const maxTurn = Math.max(1, asInt(ctx.options.max_turn, 40));
    const settleMs = Math.max(10_000, asInt(ctx.options.settle_ms, 60_000));
    let applesLeft = Math.max(0, asInt(ctx.options.apples, 0));
    const appleKind = asInt(ctx.options.apple_kind, 0);
    const questTitle = asStr(ctx.options.quest_title, "");
    const strategy = asStr(ctx.options.strategy, "auto");
    const battleProfile = asStr(ctx.options.battle_profile, "fast");
    const config = asStr(ctx.options.config, "");
    const plan = asStr(ctx.options.plan, "");
    const preset = asStr(ctx.options.preset, "");
    const supportTemplate = asStr(ctx.options.support_template, "");
    const skills = asStr(ctx.options.skills, "");
    const formationMode = asStr(ctx.options.formation_mode, "smart");
    const formationId = asStr(ctx.options.formation_id, "1");
    const formationFallbackAuto = asBool(ctx.options.formation_fallback_auto, false);
    const formationFallbackBuiltin = asBool(ctx.options.formation_fallback_builtin, false);

    let done = 0;
    ctx.log("info", `flow:farm 启动 times=${times} strategy=${strategy} profile=${battleProfile} apples=${applesLeft}`);
    while (!ctx.cancelled() && (times === 0 || done < times)) {
      const br = runQuestBattleTS(ctx, {
        questTitle,
        strategy,
        battleProfile,
        maxTurn,
        config,
        plan,
        preset,
        supportTemplate,
        skills,
        apples: applesLeft,
        appleKind,
        formationMode,
        formationId,
        formationFallbackAuto,
        formationFallbackBuiltin,
      });
      applesLeft = br.applesLeft;
      if (br.outcome === "ap_empty") {
        ctx.log("info", `flow:farm AP 不足且无可用苹果，完成 ${done} 场后结束`);
        break;
      }
      if (br.outcome === "cancelled") break;
      if (br.outcome !== "won") {
        ctx.fail(`flow:farm 第 ${done + 1} 场战前准备/战斗未完成: ${br.outcome}`);
      }
      done++;
      advanceSettlement(ctx, {
        timeoutMs: settleMs,
        doneLabel: "主界面/关卡界面/助战界面",
        isDonePage: (c) =>
          isMainInterface(c) ||
          c.match("map/quest_enter", 0.04, QUEST_ENTER_ROI) !== null ||
          c.match("support/header_select", 0.08, SUPPORT_HEADER_ROI) !== null,
        isNonSettlePage: (c) =>
          isMainInterface(c) ||
          c.match("support/header_select", 0.08, SUPPORT_HEADER_ROI) !== null ||
          c.match("attack", 0.05, ATTACK_ROI) !== null,
      });
      ctx.log("info", `flow:farm 已完成 ${done}${times > 0 ? `/${times}` : ""} 场`);
    }
  },
};

export default flow;
