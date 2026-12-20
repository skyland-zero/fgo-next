import type { FlowContext, FlowModule, Rect } from "../../types/fgo";
import { asBool, asEnum, asInt, asStr } from "../_shared/opts";
import { classifyDangerText } from "../_shared/popup";
import { advanceSettlement } from "../_shared/settle";
import { runQuestBattleTS } from "../_shared/quest_prep";
import {
  createStoryRoute,
  markBattleCompleted,
  MAX_CONSECUTIVE_SAME_QUEST_PHASES,
  phaseNext,
  scrollSignature,
  selectNextStoryRow,
  verifyStoryProgressAdvanced,
  type StoryPhaseObservation,
  type StoryQuestListView,
  type StoryQuestRow,
} from "../_shared/story_phase";

// 自动推主线 / 自由关（TS 移植自 story_observe.zig + task_story.zig）。
// 战斗委托 fgo.quest-battle，结算复用 _shared/settle.ts。
// 注：story/{start_confirm,skip,skip_yes,reward_continue} 模板待维护后实拍补齐；缺失时 fail-closed 不盲点。

const FULL: Rect = { x: 0, y: 0, w: 1280, h: 720 };
const LIST_HEADER_ROI: Rect = { x: 0, y: 0, w: 400, h: 110 };
const LIST_BODY: Rect = { x: 600, y: 95, w: 640, h: 470 };
const LIST_BOTTOM_ROI: Rect = { x: 0, y: 600, w: 1280, h: 120 };
const ROW_STEP = 62;
const ROW_TOP_MIN = 105;
const ROW_TOP_MAX = 555;
const TITLE_ROI_W = 560;
const TITLE_ROI_H = 58;
const AP_ROI_X = 742;
const AP_ROI_W = 170;
const PROGRESS_ROI_W = 120;

function hasAny(text: string, needles: readonly string[]): boolean {
  for (const n of needles) {
    if (text.includes(n)) return true;
  }
  return false;
}

function parseDigits(text: string): number | null {
  let out = "";
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (ch >= "0" && ch <= "9") out += ch;
    else if (out.length > 0) break;
  }
  if (!out) return null;
  const v = Number.parseInt(out, 10);
  return Number.isFinite(v) ? v : null;
}

function parseProgress(text: string): { p: number | null; t: number | null } {
  const m = text.match(/(\d+)\s*\/\s*(\d+)/);
  if (!m) return { p: null, t: null };
  return { p: Number.parseInt(m[1], 10), t: Number.parseInt(m[2], 10) };
}

function scanStoryList(ctx: FlowContext): StoryQuestListView | null {
  const header = ctx.ocr(LIST_HEADER_ROI);
  const body = ctx.ocr(LIST_BODY);
  if (!hasAny(header, ["主线物语", "剧情", "物语"]) && !hasAny(body, ["AP", "行动力", "报酬"])) {
    return null;
  }
  const rows: StoryQuestRow[] = [];
  const maxRows = Math.trunc((ROW_TOP_MAX - ROW_TOP_MIN) / ROW_STEP) + 1;
  for (let i = 0; i < maxRows; i++) {
    const top = ROW_TOP_MIN + i * ROW_STEP;
    const titleRect: Rect = { x: LIST_BODY.x, y: top, w: TITLE_ROI_W, h: TITLE_ROI_H };
    const title = ctx.ocr(titleRect).trim();
    if (!title) continue;
    const apText = ctx.ocr({ x: AP_ROI_X, y: top, w: AP_ROI_W, h: 46 });
    const progText = ctx.ocr({
      x: LIST_BODY.x + TITLE_ROI_W - PROGRESS_ROI_W,
      y: top,
      w: PROGRESS_ROI_W,
      h: TITLE_ROI_H,
    });
    const clearHit = ctx.match("free_quest/clear", 0.1, titleRect) !== null;
    const doneWord = hasAny(title, ["完成", "CLEAR", "已获取"]);
    const locked = hasAny(title, ["未开放", "条件未达成", "未解锁"]);
    const isFree = hasAny(title, ["自由关卡", "Free Quest", "FREE"]);
    const ap = parseDigits(apText);
    const prog = parseProgress(progText);
    rows.push({
      title,
      ap,
      progress: prog.p,
      total: prog.t,
      cleared: clearHit || doneWord ? true : prog.p !== null && prog.t !== null && prog.p < prog.t ? false : null,
      isFreeQuest: isFree,
      locked,
      tapX: titleRect.x,
      tapY: titleRect.y,
      rowTop: top,
      evidence: `row ${top}`,
    });
  }
  if (rows.length === 0) return null;
  const bottom = ctx.ocr(LIST_BOTTOM_ROI);
  return {
    rows,
    atBottom: hasAny(bottom, ["没有", "无任务", "已到底"]),
  };
}

function observe(ctx: FlowContext): StoryPhaseObservation {
  const obs: StoryPhaseObservation = {
    screen: "unknown",
    defeatPrompt: false,
    startConfirm: null,
    storySkip: null,
    storySkipYes: null,
    completionTap: null,
    rewardContinueOnly: null,
    listVisible: false,
  };
  const fullText = ctx.ocr(FULL);
  if (classifyDangerText(fullText) !== null || hasAny(fullText, ["续关", "复活"])) {
    obs.defeatPrompt = true;
    return obs;
  }
  if (hasAny(fullText, ["AP 恢复", "行动力恢复", "体力恢复"])) {
    obs.screen = "ap_recovery";
    return obs;
  }
  if (ctx.match("support/header_select", 0.08, { x: 0, y: 0, w: 450, h: 120 }) !== null) {
    obs.screen = "support_select";
    return obs;
  }
  if (ctx.match("attack", 0.05, { x: 1155, y: 635, w: 55, h: 47 }) !== null) {
    obs.screen = "attack";
    return obs;
  }
  if (hasAny(fullText, ["跳过", "SKIP"])) {
    obs.screen = "interlude_story";
    const skip = ctx.match("story/skip", 0.05, { x: 1000, y: 0, w: 280, h: 90 });
    if (skip) obs.storySkip = { x: skip.x - Math.trunc(skip.w / 2), y: skip.y - Math.trunc(skip.h / 2), w: skip.w, h: skip.h };
    const yes = ctx.match("story/skip_yes", 0.05, { x: 600, y: 450, w: 300, h: 160 });
    if (yes) obs.storySkipYes = { x: yes.x - Math.trunc(yes.w / 2), y: yes.y - Math.trunc(yes.h / 2), w: yes.w, h: yes.h };
    return obs;
  }
  const start = ctx.match("story/start_confirm", 0.05, { x: 600, y: 450, w: 400, h: 180 });
  if (start) {
    obs.startConfirm = { x: start.x - Math.trunc(start.w / 2), y: start.y - Math.trunc(start.h / 2), w: start.w, h: start.h };
  }
  const mid = ctx.ocr({ x: 300, y: 80, w: 700, h: 560 });
  if (hasAny(mid, ["通关", "获得", "完成"])) {
    obs.screen = "interlude_completion";
    const cont = ctx.match("story/reward_continue", 0.05, { x: 400, y: 500, w: 500, h: 180 });
    if (cont) {
      obs.completionTap = {
        point: { x: cont.x - Math.trunc(cont.w / 2), y: cont.y - Math.trunc(cont.h / 2), w: cont.w, h: cont.h },
        message: "按通关提示继续",
      };
    }
  }
  const header = ctx.ocr(LIST_HEADER_ROI);
  if (hasAny(header, ["主线物语", "剧情", "物语"])) {
    obs.listVisible = true;
    obs.screen = "interlude_list";
  }
  return obs;
}

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const raw = ctx.options as Record<string, unknown>;
    const o: Record<string, unknown> =
      raw && typeof raw.opts === "object" && raw.opts !== null ? (raw.opts as Record<string, unknown>) : raw;

    const mode = asEnum(o.mode, ["story_push", "free_quest"] as const, "story_push");
    const limit = Math.max(0, asInt(o.max_battles, 10));
    const battleArgsBase = {
      times: 1,
      max_turn: Math.max(1, asInt(o.max_turn, 40)),
      apples: 0, // 0 AP 剧情/自由关严禁吃苹果
      strategy: asStr(o.strategy, "auto"),
      battle_profile: asStr(o.battle_profile, "fast"),
      config: asStr(o.config, ""),
      formation_mode: asStr(o.formation_mode, "smart"),
      formation_id: asStr(o.formation_id, "1"),
      formation_fallback_auto: asBool(o.formation_fallback_auto, false),
      formation_fallback_builtin: asBool(o.formation_fallback_builtin, false),
    };

    const visited: string[] = [];
    let activeTitle: string | null = null;
    let consecutiveTitle: string | null = null;
    let consecutiveCount = 0;
    let completed = 0;
    let battles = 0;

    ctx.log("info", `story_push 启动（mode=${mode}, max_battles=${limit}）`);

    while (!ctx.cancelled() && (limit === 0 || completed < limit)) {
      ctx.refresh();
      const rawView = scanStoryList(ctx);
      if (!rawView) {
        ctx.fail("未识别到剧情/自由关列表，停机保留现场（请手动停在列表页）");
      }
      const view: StoryQuestListView =
        mode === "free_quest"
          ? {
              rows: rawView.rows.filter((r) => r.isFreeQuest).map((r) => ({ ...r, isFreeQuest: false })),
              atBottom: rawView.atBottom,
            }
          : rawView;

      const dec = selectNextStoryRow(view, activeTitle, visited);
      if (dec.kind === "pause") ctx.fail(`剧情推进暂停: ${dec.reason}`);
      if (dec.kind === "done") {
        ctx.log("info", "列表已扫完/到底，剧情推进结束");
        break;
      }
      if (dec.kind === "scroll_down") {
        visited.push(scrollSignature(view));
        ctx.swipe(920 / 1280, 500 / 720, 920 / 1280, 170 / 720, 450);
        ctx.sleep(750);
        continue;
      }

      const row = dec.row;
      if (consecutiveTitle === row.title) {
        consecutiveCount++;
        if (consecutiveCount > MAX_CONSECUTIVE_SAME_QUEST_PHASES) {
          ctx.fail("同一关卡连续进入超限，停机");
        }
      } else {
        consecutiveTitle = row.title;
        consecutiveCount = 0;
      }
      activeTitle = row.title;
      ctx.log("info", `进入剧情关卡: ${row.title}`);
      ctx.tapRoi({ x: row.tapX, y: row.tapY, w: TITLE_ROI_W, h: TITLE_ROI_H });
      ctx.sleep(600);

      const route = createStoryRoute();
      let settled = false;
      for (let step = 0; step < 200 && !ctx.cancelled() && !settled; step++) {
        ctx.refresh();
        const obs = observe(ctx);
        const act = phaseNext(route, obs);
        if (act.kind === "pause") ctx.fail(`剧情推进暂停: ${act.reason}`);
        if (act.kind === "tap") {
          if (act.isBranchChoice || !act.point) {
            ctx.fail(act.message);
          }
          ctx.log("info", act.message);
          ctx.tapRoi(act.point);
          ctx.sleep(600);
          continue;
        }
        if (act.kind === "wait") {
          ctx.sleep(300);
          continue;
        }
        if (act.kind === "hand_off_battle") {
          const br = runQuestBattleTS(ctx, {
            questTitle: activeTitle ?? "",
            strategy: battleArgsBase.strategy,
            battleProfile: battleArgsBase.battle_profile,
            maxTurn: battleArgsBase.max_turn,
            apples: 0,
            config: battleArgsBase.config,
            formationMode: battleArgsBase.formation_mode,
            formationId: battleArgsBase.formation_id,
            formationFallbackAuto: battleArgsBase.formation_fallback_auto,
            formationFallbackBuiltin: battleArgsBase.formation_fallback_builtin,
          });
          if (br.outcome !== "won") ctx.fail(`剧情/自由关战前准备或战斗未完成: ${br.outcome}`);
          battles++;
          markBattleCompleted(route);
          const isStoryList = (c: FlowContext): boolean => hasAny(c.ocr(LIST_HEADER_ROI), ["主线物语", "剧情", "物语"]);
          advanceSettlement(ctx, {
            timeoutMs: 60_000,
            isDonePage: isStoryList,
            isNonSettlePage: (c) =>
              isStoryList(c) ||
              c.match("support/header_select", 0.08, { x: 0, y: 0, w: 450, h: 120 }) !== null ||
              c.match("attack", 0.05, { x: 1155, y: 635, w: 55, h: 47 }) !== null,
          });
          continue;
        }
        if (act.kind === "settled") {
          ctx.refresh();
          const after = scanStoryList(ctx);
          const outcome = after ? verifyStoryProgressAdvanced(row, after) : { kind: "completed" as const };
          if (outcome.kind === "pause") ctx.fail(`进度核对暂停: ${outcome.reason}`);
          if (outcome.kind === "completed") {
            completed++;
            activeTitle = null;
          } else {
            ctx.log("info", "本阶段已推进，继续下一阶段");
          }
          settled = true;
        }
      }
      if (!settled) ctx.fail("单阶段步数超限，停机保留现场");
    }
    ctx.log("info", `story_push 结束（完成 ${completed} 个，战斗 ${battles} 场）`);
  },
};

export default flow;
