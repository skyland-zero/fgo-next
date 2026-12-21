import type { FlowContext, FlowModule, Rect } from "../../types/fgo";
import { createBondStopGuard, parseBondStopMode, parseBondStopSlots, probeBondStopTemplates } from "../_shared/bond_stop";
import { createDropTrackerGuard, probeDropTrackerTemplates } from "../_shared/drop_tracker";
import { asBool, asInt, asStr } from "../_shared/opts";
import { navigateToQuest } from "../_shared/map_nav";
import { runQuestBattleTS } from "../_shared/quest_prep";
import { isOnQuestList, selectTopmostVisibleQuest } from "../_shared/quest_list_select";
import { isMainInterface } from "../_shared/screen";
import { advanceSettlement, type SettlementGuard } from "../_shared/settle";
import { parseDropStopRules } from "../_shared/settlement_report";
import { ensureTeapotForBattle, parseTeapotMode, probeTeapotTemplates } from "../_shared/teapot";

// 自动刷本（TS 外层 + Zig 纯战斗热循环 fgo.battle-once）。
// 战前 AP/苹果、助战、编队、茶壶检查与战后结算/满羁绊停均在 TS 可热重载；战斗期间零 JS 开销。

const SUPPORT_HEADER_ROI: Rect = { x: 900, y: 0, w: 380, h: 95 };
const ATTACK_ROI: Rect = { x: 1155, y: 635, w: 55, h: 47 };

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const times = Math.max(0, asInt(ctx.options.times, 1));
    const maxTurn = Math.max(0, asInt(ctx.options.max_turn, 0));
    const settleMs = Math.max(10_000, asInt(ctx.options.settle_ms, 60_000));
    let applesLeft = Math.max(0, asInt(ctx.options.apples, 0));
    const appleKind = asInt(ctx.options.apple_kind, 0);
    const questMode = asStr(ctx.options.quest_mode, "topmost");
    const warId = Math.max(0, asInt(ctx.options.war_id, 0));
    const spotId = Math.max(0, asInt(ctx.options.spot_id, 0));
    const questId = Math.max(0, asInt(ctx.options.quest_id, 0));
    const spotName = asStr(ctx.options.spot_name, "").trim();
    const questName = asStr(ctx.options.quest_name, "").trim();
    const rawQuestTitle = asStr(ctx.options.quest_title, "").trim();
    const questTitle = rawQuestTitle || questName || spotName;
    if (questMode === "specific" && warId === 0 && questId === 0 && !questName) {
      ctx.fail("flow:farm 已选「指定关卡」，但尚未选择具体关卡（请先点击「选择关卡」）");
    }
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
    const teapotMode = parseTeapotMode(ctx.options.teapot);
    const bondStopMode = parseBondStopMode(ctx.options.bond_stop);
    const bondStopSlots = parseBondStopSlots(ctx.options.bond_stop_slots);
    const recordStats = asBool(ctx.options.record_stats, false);
    const dropRuleText = asStr(ctx.options.drop_stop_rules, "");
    const dropRuleParsed = parseDropStopRules(dropRuleText);
    if (dropRuleParsed.errors.length > 0) {
      ctx.fail(`flow:farm drop_stop_rules 配置错误: ${dropRuleParsed.errors.join("; ")}`);
    }
    const dropRules = dropRuleParsed.rules;
    const dropTrackingEnabled = recordStats || dropRules.length > 0;

    if (teapotMode !== "skip") {
      // 开战前预检茶壶模板，避免走到编队确认页（可能已扣 AP）才失败。
      const missingTeapot = probeTeapotTemplates(ctx);
      if (missingTeapot) {
        ctx.fail(`flow:farm teapot=${teapotMode} 模板未就绪（teapot/* 待实机采集，fail-closed）: ${missingTeapot}`);
      }
    }

    if (bondStopMode === "slots") {
      ctx.log(
        "warn",
        `flow:farm bond_stop=slots 请求号位 [${bondStopSlots.join(",")}]，编队槽位采集/结算栏位几何待实机校准`,
      );
      ctx.fail("flow:farm bond_stop=slots 骨架尚未接入编队槽位映射与结算栏位定位；当前请使用 bond_stop=all 或 off");
    }

    if (bondStopMode !== "off") {
      // 开战前只读预检模板，避免消耗 AP 后到结算页才发现模板缺失。
      const missing = probeBondStopTemplates(ctx);
      if (missing) {
        ctx.fail(`flow:farm bond_stop=${bondStopMode} 模板未就绪（bond_stop/* 待实机采集，fail-closed）: ${missing}`);
      }
    }

    if (dropTrackingEnabled) {
      const missingDrop = probeDropTrackerTemplates(ctx);
      if (missingDrop) {
        ctx.fail(`flow:farm 结算统计/掉落停模板未就绪（drop_tracker/* 待实机采集，fail-closed）: ${missingDrop}`);
      }
    }

    let done = 0;
    const beforeBattleStart =
      teapotMode === "skip"
        ? undefined
        : (c: FlowContext): boolean => {
            const tp = ensureTeapotForBattle(c, teapotMode);
            if (!tp.ok) {
              c.log(
                "error",
                `flow:farm 茶壶检查失败 outcome=${tp.outcome} reason=${tp.reason ?? "unknown"}，停机保留现场`,
              );
              return false;
            }
            c.log("info", `flow:farm 茶壶检查通过 outcome=${tp.outcome}`);
            return true;
          };
    const bondGuard = createBondStopGuard({
      mode: bondStopMode,
      targetSettlementColumns: bondStopSlots.length > 0 ? bondStopSlots : undefined,
      hasMoreBattles: () => times === 0 || done < times,
      battleKey: () => done,
    });
    const tracker = createDropTrackerGuard({
      recordStats,
      rules: dropRules,
      battleKey: () => done,
    });
    const dropGuard = tracker.guard;
    const settleGuard: SettlementGuard | undefined =
      bondGuard && dropGuard
        ? (c) => (bondGuard(c) === "stop" ? "stop" : dropGuard(c))
        : (bondGuard ?? dropGuard);

    ctx.log(
      "info",
      `flow:farm 启动 times=${times} quest_mode=${questMode}${questMode === "specific" ? ` target=${questName || questId}` : ""} strategy=${strategy} profile=${battleProfile} apples=${applesLeft} teapot=${teapotMode} bond_stop=${bondStopMode} record_stats=${recordStats} drop_rules=${dropRules.map((r) => `${r.name}>=${r.minCount}`).join(",") || "(none)"}`,
    );
    // 起手或战后回到主界面/关卡列表时：
    //   - topmost（默认）：只选当前可视最上方完整可见关卡（绝不滑动列表）；
    //   - specific：自动导航至指定关卡（未开放/失败直接 fail-closed 停机，不改刷其他本）。
    const isAlreadyInQuestOrBattle = (): boolean => {
      ctx.refresh();
      if (isMainInterface(ctx)) return false;
      return (
        ctx.match("support/header_select", 0.05, SUPPORT_HEADER_ROI) !== null ||
        ctx.match("attack", 0.05, ATTACK_ROI) !== null
      );
    };
    const ensureQuestReady = (): boolean => {
      if (questMode === "specific") {
        if (isAlreadyInQuestOrBattle()) return true;
        const navRes = navigateToQuest(ctx, {
          warId: warId > 0 ? warId : undefined,
          spotId: spotId > 0 ? spotId : undefined,
          questId: questId > 0 ? questId : undefined,
          spotName: spotName || undefined,
          questName: questName || undefined,
        });
        if (navRes === "arrived") return true;
        if (navRes === "cancelled") return false;
        ctx.fail(
          `flow:farm 导航至指定关卡「${questName || questId}」失败 (outcome=${navRes})，停机保留现场`,
        );
      }
      const sel = selectTopmostVisibleQuest(ctx);
      if (sel.status === "selected") {
        ctx.log(
          "info",
          `flow:farm 关卡列表选最上方完整可见关卡 @y=${sel.hit.y} (hits=${sel.total})，不滑动列表`,
        );
        ctx.tapHit(sel.hit);
        ctx.sleep(1500);
        return true;
      }
      if (sel.status === "cancelled") return false;
      if (sel.status === "clipped" || sel.status === "unstable") {
        ctx.fail(
          `flow:farm 关卡列表无完整可见行或布局未稳定 (status=${sel.status}, hits=${sel.total})，停机保留现场（不滑动列表）`,
        );
      }
      if (sel.status === "error") {
        ctx.log(
          "warn",
          `flow:farm 关卡列表选关识别不可用: ${sel.reason ?? "unknown"}（继续按当前界面试探，缺模板会 fail-closed）`,
        );
      }
      return true;
    };

    while (!ctx.cancelled() && (times === 0 || done < times)) {
      if (!ensureQuestReady()) break;
      if (ctx.cancelled()) break;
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
        beforeBattleStart,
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
      const settleRes = advanceSettlement(ctx, {
        timeoutMs: settleMs,
        doneLabel: "主界面/关卡界面/助战界面",
        isDonePage: (c) =>
          isMainInterface(c) ||
          isOnQuestList(c) ||
          c.match("support/header_select", 0.05, SUPPORT_HEADER_ROI) !== null,
        isNonSettlePage: (c) =>
          isMainInterface(c) ||
          c.match("support/header_select", 0.05, SUPPORT_HEADER_ROI) !== null ||
          c.match("attack", 0.05, ATTACK_ROI) !== null,
        beforeAdvance: settleGuard,
      });
      if (settleRes === "stopped") {
        const dropStop = tracker.getState().stopReason;
        if (dropStop) {
          ctx.log("info", `flow:farm 掉落计数停触发（${dropStop}），已完成 ${done} 场后停止并保留现场`);
        } else {
          ctx.log("info", `flow:farm 满羁绊停触发，已完成 ${done} 场后停止并保留现场`);
        }
        break;
      }
      ctx.log("info", `flow:farm 已完成 ${done}${times > 0 ? `/${times}` : ""} 场`);
    }
  },
};

export default flow;
