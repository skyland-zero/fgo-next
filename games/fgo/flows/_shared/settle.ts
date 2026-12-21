import type { FlowContext, Rect } from "../../types/fgo";
import { findCenterClose, tapConfirmYes } from "./popup";

// FGO 通用战后结算推进（从 rankup_quest 抽出，适用于强化/幕间/自由本/活动等所有战斗 TS 流程）。
// 使用方 flow.json 的 capabilities.templates 需包含：
//   "settle/", "popup/", "enhance/", "battle/是"

export const SETTLE_ROI = {
  continueTitle: { x: 0, y: 0, w: 1280, h: 200 } as Rect,
  continueClose: { x: 250, y: 530, w: 350, h: 120 } as Rect,
  friendEnd: { x: 160, y: 570, w: 345, h: 95 } as Rect,
  dialogClose: { x: 450, y: 500, w: 400, h: 150 } as Rect,
  tapHint: { x: 350, y: 580, w: 580, h: 120 } as Rect,
  // 「请点击游戏界面」固定出现在底部居中（x=642，y=649~674）；窄 ROI 排除白屏/公告/地图同色块误命中。
  tapHintNarrow: { x: 489, y: 600, w: 306, h: 110 } as Rect,
  upTitle: { x: 470, y: 50, w: 570, h: 160 } as Rect,
  lootTitle: { x: 0, y: 20, w: 900, h: 100 } as Rect,
  nextStep: { x: 950, y: 580, w: 300, h: 120 } as Rect,
  resultTitle: { x: 500, y: 20, w: 300, h: 100 } as Rect,
  rewardTitleLeft: { x: 150, y: 40, w: 450, h: 150 } as Rect,
  rewardTitleRight: { x: 680, y: 40, w: 470, h: 150 } as Rect,
  skillPowerTitle: { x: 540, y: 120, w: 540, h: 120 } as Rect,
  darkCheck: { x: 80, y: 80, w: 1120, h: 560 } as Rect,
} as const;

export const SETTLE_TH = {
  settleTitle: 0.15,
  settleHint: 0.10,
  settleUp: 0.10,
  strictTitle: 0.02,
  loot: 0.15,
  nextStep: 0.18,
  dialogClose: 0.15,
  resultTitle: 0.08,
  rewardTitle: 0.06,
  skillPowerTitle: 0.02,
} as const;

function tapMatch(ctx: FlowContext, name: string, th: number, roi: Rect): boolean {
  const h = ctx.match(name, th, roi);
  if (!h) return false;
  ctx.tapHit(h);
  return true;
}

/** 结算/奖励全屏横幅的强标题证据（严格阈值拒绝列表/助战/战斗页误命中）。 */
export function hasSettleTitle(ctx: FlowContext): boolean {
  if (ctx.match("settle/result_title_text", SETTLE_TH.resultTitle, SETTLE_ROI.resultTitle)) return true;
  if (ctx.match("settle/loot_title", SETTLE_TH.loot, SETTLE_ROI.lootTitle)) return true;
  if (ctx.match("settle/continue_title", SETTLE_TH.settleTitle, SETTLE_ROI.continueTitle)) return true;
  // 标题模板实拍正样本 <=0.004、非结算负样本最低 0.023，收紧到 0.02。
  if (ctx.match("settle/quest_done_title", SETTLE_TH.strictTitle, SETTLE_ROI.rewardTitleLeft)) return true;
  if (ctx.match("settle/reward_got_title", SETTLE_TH.strictTitle, SETTLE_ROI.rewardTitleRight)) return true;
  if (ctx.match("settle/skill_power_up_title", SETTLE_TH.skillPowerTitle, SETTLE_ROI.skillPowerTitle)) return true;
  if (ctx.match("settle/bond_level_up_title", SETTLE_TH.strictTitle, SETTLE_ROI.upTitle)) return true;
  if (ctx.match("settle/level_up_title", SETTLE_TH.strictTitle, SETTLE_ROI.upTitle)) return true;
  return false;
}

/** 底部「请点击游戏界面」：调用方必须传入 isNonSettlePage 排除已识别的非结算页面。 */
export function hasSettleTapHint(ctx: FlowContext, isNonSettlePage: (c: FlowContext) => boolean): boolean {
  if (isNonSettlePage(ctx)) return false;
  return ctx.match("settle/tap_hint_core", SETTLE_TH.settleHint, SETTLE_ROI.tapHintNarrow) !== null;
}

export function isSettleLike(ctx: FlowContext, isNonSettlePage: (c: FlowContext) => boolean): boolean {
  if (hasSettleTapHint(ctx, isNonSettlePage)) return true;
  if (isNonSettlePage(ctx)) return false;
  return hasSettleTitle(ctx);
}

/** 结算推进结果：done = 正常回到目标页；stopped = 被 beforeAdvance 守卫主动停止（保留现场）。 */
export type SettlementAdvanceResult = "done" | "stopped";
export type SettlementGuard = (ctx: FlowContext) => "continue" | "stop";

export interface AdvanceSettlementOptions {
  /** 返回 true 表示已回到目标页面（例如任务列表），立即结束结算推进。 */
  isDonePage: (ctx: FlowContext) => boolean;
  /** 返回 true 表示当前处于明确的非结算页（列表/助战/编队/战斗/主界面等）。 */
  isNonSettlePage: (ctx: FlowContext) => boolean;
  /** 可选：返回异常界面名（如 "support" / "battle"），命中时 fail-closed 抛错保留现场。 */
  detectUnexpectedScreen?: (ctx: FlowContext) => string | null;
  /** 可选：每轮通用推进前调用；返回 "stop" 立即停止（不点击任何按钮），用于满羁绊停等守卫。 */
  beforeAdvance?: SettlementGuard;
  timeoutMs?: number;
  maxIdleTicks?: number;
  doneLabel?: string;
}

/**
 * 循环推进战后结算画面，直到 isDonePage(ctx) 成立。
 * 优先级：强化插页标题 -> 连续出击关闭 -> 好友申请结束 -> 奖励弹窗关闭 ->
 * 底部点击提示 -> 战利品下一步 -> 牵绊/等级提升 -> 结算/报酬标题 -> 通用关闭/确认 -> 暗/白过场等待。
 */
export function advanceSettlement(ctx: FlowContext, opts: AdvanceSettlementOptions): SettlementAdvanceResult {
  const timeoutMs = opts.timeoutMs ?? 90000;
  const maxIdleTicks = opts.maxIdleTicks ?? 160;
  const doneLabel = opts.doneLabel ?? "目标列表";
  const deadline = Date.now() + timeoutMs;
  let idle = 0;
  let titleOnlyTicks = 0;

  while (Date.now() < deadline) {
    if (ctx.cancelled()) throw new Error("flow cancelled");
    ctx.refresh();

    if (opts.isDonePage(ctx)) {
      ctx.log("info", "结算完成，已确认回到" + doneLabel);
      return "done";
    }
    if (opts.detectUnexpectedScreen) {
      const unexpected = opts.detectUnexpectedScreen(ctx);
      if (unexpected) {
        throw new Error("战后结算过程中出现非结算界面: " + unexpected + "（fail-closed 保留现场）");
      }
    }
    if (opts.beforeAdvance && opts.beforeAdvance(ctx) === "stop") {
      ctx.log("info", "结算推进被流程守卫停止（保留现场，不继续点击）");
      return "stopped";
    }

    // 0) 技能强化奖励插页优先推进：避开 dialog_close 在该插页边缘阈值误命中。
    const rewardBanner = ctx.match(
      "settle/skill_power_up_title",
      SETTLE_TH.skillPowerTitle,
      SETTLE_ROI.skillPowerTitle,
    );
    if (rewardBanner) {
      const hint = ctx.match("settle/tap_hint_core", SETTLE_TH.settleHint, SETTLE_ROI.tapHint);
      if (hint) {
        ctx.tapHit(hint);
        ctx.sleep(220);
      } else {
        ctx.tapHit(rewardBanner);
        ctx.sleep(260);
      }
      idle = 0;
      continue;
    }

    // 1) 连续出击对话框 -> 关闭（不连续）
    if (ctx.match("settle/continue_title", SETTLE_TH.settleTitle, SETTLE_ROI.continueTitle)) {
      if (tapMatch(ctx, "settle/continue_close", SETTLE_TH.settleTitle, SETTLE_ROI.continueClose)) {
        ctx.sleep(180);
        continue;
      }
    }
    // 2) 好友申请弹窗 -> 结束
    if (tapMatch(ctx, "popup/friend_end_text", SETTLE_TH.settleHint, SETTLE_ROI.friendEnd)) {
      ctx.sleep(180);
      continue;
    }
    // 3) 战利品/奖励详情弹窗 -> 关闭
    if (tapMatch(ctx, "settle/dialog_close", SETTLE_TH.dialogClose, SETTLE_ROI.dialogClose)) {
      ctx.sleep(150);
      continue;
    }
    // 4) 底部「请点击游戏界面」提示（排除非结算页面）
    if (hasSettleTapHint(ctx, opts.isNonSettlePage)) {
      if (tapMatch(ctx, "settle/tap_hint_core", SETTLE_TH.settleHint, SETTLE_ROI.tapHint)) {
        ctx.sleep(160);
        continue;
      }
    }
    // 5) 战利品页 -> 下一步（顶栏「御主任务完成」浮条会遮挡 loot_title，
    //    故在非结算页已排除的前提下直接用带掩膜文字模板 next_step_text/text2 判定，
    //    仅较宽松的 next_step 保留 loot_title 前置守卫）
    const lootMatched = ctx.match("settle/loot_title", SETTLE_TH.loot, SETTLE_ROI.lootTitle) !== null;
    if (lootMatched || !opts.isNonSettlePage(ctx)) {
      if (
        tapMatch(ctx, "settle/next_step_text", SETTLE_TH.settleHint, SETTLE_ROI.nextStep) ||
        tapMatch(ctx, "settle/next_step_text2", SETTLE_TH.settleHint, SETTLE_ROI.nextStep) ||
        (lootMatched && tapMatch(ctx, "settle/next_step", SETTLE_TH.nextStep, SETTLE_ROI.nextStep))
      ) {
        ctx.sleep(180);
        continue;
      }
    }
    // 6) 牵绊/等级提升横幅（立绘遮挡底部提示时兜底）
    const up =
      ctx.match("settle/bond_level_up_title", SETTLE_TH.settleUp, SETTLE_ROI.upTitle) ||
      ctx.match("settle/level_up_title", SETTLE_TH.settleUp, SETTLE_ROI.upTitle);
    if (up) {
      titleOnlyTicks += 1;
      if (titleOnlyTicks >= 4) {
        ctx.tapHit(up);
        titleOnlyTicks = 0;
        ctx.sleep(250);
        continue;
      }
    }
    // 7) 任务完成/获得报酬/战斗结果标题：先等 tap_hint；长时间只有标题则点标题推进
    const title =
      ctx.match("settle/result_title_text", SETTLE_TH.resultTitle, SETTLE_ROI.resultTitle) ||
      ctx.match("settle/quest_done_title", SETTLE_TH.rewardTitle, SETTLE_ROI.rewardTitleLeft) ||
      ctx.match("settle/reward_got_title", SETTLE_TH.rewardTitle, SETTLE_ROI.rewardTitleRight);
    if (title) {
      titleOnlyTicks += 1;
      if (titleOnlyTicks >= 8) {
        ctx.tapHit(title);
        titleOnlyTicks = 0;
        ctx.sleep(350);
        continue;
      }
    } else if (!up) {
      titleOnlyTicks = 0;
    }
    // 8) 通用关闭/确认弹窗
    const close = findCenterClose(ctx, {
      includeContinueClose: false,
      includeLeftClose: true,
      includeConfirmText: true,
    });
    if (close) {
      ctx.tapHit(close);
      ctx.sleep(300);
      continue;
    }
    if (tapConfirmYes(ctx)) {
      ctx.sleep(350);
      continue;
    }
    // 暗/白过场帧不累计空转（必须在所有识别分支之后判断，避免战利品暗遮罩被误跳过）。
    const frameStats = ctx.imageStats(SETTLE_ROI.darkCheck);
    if (
      !hasSettleTitle(ctx) &&
      !hasSettleTapHint(ctx, opts.isNonSettlePage) &&
      (frameStats.meanLuma < 60 || frameStats.meanLuma > 246)
    ) {
      ctx.sleep(250);
      continue;
    }
    if (!isSettleLike(ctx, opts.isNonSettlePage)) {
      idle += 1;
      if (idle % 32 === 0) {
        ctx.log("warn", "结算等待 " + idle + " 轮无可推进证据");
      }
      if (idle >= maxIdleTicks) {
        ctx.log("warn", "结算连续 " + maxIdleTicks + " 轮无可推进证据（fail-closed 保留现场）");
        throw new Error("战后结算停滞：连续 " + maxIdleTicks + " 轮未找到可推进的结算证据");
      }
    }
    ctx.sleep(280);
  }
  throw new Error("战后结算超时，未确认返回" + doneLabel);
}
