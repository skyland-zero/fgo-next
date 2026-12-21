import type { FlowContext, NativeHit, Rect } from "../../types/fgo";
import {
  onFormationConfirmPage,
  prepareFormation,
  resolveFormationSupport,
  type PrepareFormationOptions,
} from "./formation";
import { dismissSafePopups } from "./popup";
import { isMainInterface } from "./screen";
import { isSettleLike } from "./settle";

// FGO 通用战前准备 + 战斗交接（替代 Zig 胖黑盒 fgo.quest-battle / task_interlude.runBattleOnly）。
// 职责：AP/苹果弹窗 → 助战选择（fgo.support-locate）→ 编队准备（_shared/formation.ts）→
//       点开战确认 → 调用纯净的 Zig 热循环 fgo.battle-once，抵达结算页立即返回（不结算）。

// 与 Zig detect.isApEmpty/isNoFriend 同款小 ROI：避免对全屏跑 SQDIFF 产生大块 OpenCV 临时缓冲。
const AP_EMPTY_ROI: Rect = { x: 522, y: 582, w: 236, h: 70 };
const NO_FRIEND_ROI: Rect = { x: 245, y: 362, w: 29, h: 30 };
const SUPPORT_HEADER_ROI: Rect = { x: 900, y: 0, w: 380, h: 95 };
const SUPPORT_REFRESH_ROI: Rect = { x: 897, y: 111, w: 60, h: 40 };
const START_RECT: Rect = { x: 1000, y: 580, w: 280, h: 140 };
const ATTACK_ROI: Rect = { x: 1155, y: 635, w: 55, h: 47 };
const APPLE_CONFIRM_ROI: Rect = { x: 851, y: 548, w: 80, h: 50 };
const APPLE_BLUE_ROI: Rect = { x: 979, y: 478, w: 70, h: 44 };
const APPLE_NONE_ROI: Rect = { x: 595, y: 604, w: 90, h: 50 };
const APPLE_PTS: readonly Rect[] = [
  { x: 867, y: 292, w: 80, h: 50 }, // 金苹果 0
  { x: 835, y: 415, w: 80, h: 50 }, // 银苹果 1
  { x: 761, y: 548, w: 80, h: 50 }, // 铜苹果 2
  { x: 835, y: 415, w: 80, h: 50 }, // 蓝苹果 3
  { x: 867, y: 292, w: 80, h: 50 }, // 彩苹果 4（仅显式 apple_kind=4）
];
const TAB_X: readonly number[] = [91, 159, 228, 296, 362, 434, 497, 565, 629, 698];
const TAB_Y = 130;

export interface QuestBattleOptions {
  readonly questTitle?: string;
  readonly strategy?: string;
  readonly battleProfile?: string;
  readonly maxTurn?: number;
  readonly skipStory?: boolean;
  readonly config?: string;
  readonly plan?: string;
  readonly preset?: string;
  readonly skills?: string;
  readonly apples?: number;
  readonly appleKind?: number;
  readonly supportTemplate?: string;
  readonly supportServantId?: number;
  readonly supportEquipId?: string;
  readonly forceNpc?: boolean;
  readonly maxRefresh?: number;
  readonly timeoutMs?: number;
  readonly formationMode?: string;
  readonly formationId?: string;
  readonly formationFallbackAuto?: boolean;
  readonly formationFallbackBuiltin?: boolean;
  readonly recommendedServants?: readonly string[];
  readonly recommendedEquips?: readonly string[];
  readonly formationSkip?: boolean;
  /** 可选：编队确认页、点击「开始战斗」前的一次性钩子（如茶壶检查）；返回 false 则停机保留现场。 */
  readonly beforeBattleStart?: (ctx: FlowContext) => boolean;
}

export interface QuestBattleResult {
  readonly outcome: "won" | "ap_empty" | "failed" | "cancelled";
  readonly applesLeft: number;
  readonly forcedNpc: boolean;
}

interface SupportLocateResp {
  found: boolean;
  kind: string;
  has_ref: boolean;
  score: number;
  name?: string;
  np_lv?: number;
  card_lv?: number;
  skills_ten?: number;
  ce_name?: string;
  ce_mlb?: boolean;
  servant_match?: boolean;
  equip_match?: boolean;
  active_tab: number | null;
  preferred_tabs: number[];
  hitId?: number;
}

function isSupportPage(ctx: FlowContext): boolean {
  // 主界面「终端」与队伍确认页顶部「队伍确认」会被 support/header_select 误命中（实机 0.054~0.074 < 0.08）；
  // 收紧到 0.05 并先排除主界面/编队确认页。
  if (isMainInterface(ctx) || onFormationConfirmPage(ctx)) return false;
  return ctx.match("support/header_select", 0.05, SUPPORT_HEADER_ROI) !== null ||
    ctx.match("support/header_select", 0.05, { x: 0, y: 0, w: 450, h: 120 }) !== null;
}

function isBattlePage(ctx: FlowContext): boolean {
  return ctx.match("attack", 0.05, ATTACK_ROI) !== null;
}

function isApEmptyPopup(ctx: FlowContext): boolean {
  return ctx.match("apempty", 0.08, AP_EMPTY_ROI) !== null;
}

function isNoFriend(ctx: FlowContext): boolean {
  return ctx.match("nofriend", 0.08, NO_FRIEND_ROI) !== null;
}

function eatApple(ctx: FlowContext, appleKind: number): void {
  const k = Math.max(0, Math.min(4, Math.trunc(appleKind)));
  if (k === 3) {
    ctx.tapRoi(APPLE_BLUE_ROI);
    ctx.sleep(200);
  }
  ctx.tapRoi(APPLE_PTS[k]);
  ctx.sleep(200);
  ctx.tapRoi(APPLE_CONFIRM_ROI);
  ctx.sleep(450);
  ctx.log("warn", `quest_prep: 已按配置消耗苹果 (kind=${k})`);
}

function switchSupportTab(ctx: FlowContext, tabIdx: number): void {
  if (tabIdx < 0 || tabIdx >= TAB_X.length) return;
  ctx.tapRoi({ x: TAB_X[tabIdx] - 24, y: TAB_Y - 14, w: 48, h: 28 });
  ctx.sleep(450);
  ctx.refresh();
}

function isExactSupportMatch(
  resp: SupportLocateResp,
  wantServant: boolean,
  wantEquip: boolean,
): boolean {
  if (!resp.found || typeof resp.hitId !== "number") return false;
  if (resp.kind === "npc" || resp.kind === "guest_npc" || resp.kind === "template") return true;
  if (resp.kind === "servant_equip") return true;
  if (wantServant && !wantEquip && resp.kind === "servant_id") return true;
  if (!wantServant && wantEquip && resp.kind === "equip_id") return true;
  return false;
}

function supportLocatePayload(
  opts: QuestBattleOptions,
  effectiveServantId: number,
  effectiveEquipId: string,
): string {
  return JSON.stringify({
    template: opts.supportTemplate || "",
    servant_id: effectiveServantId,
    equip_id: effectiveEquipId,
    force_npc: opts.forceNpc === true,
    reuse_frame: true,
  });
}

function manualFallbackRank(resp: SupportLocateResp): number {
  if (resp.kind === "servant_equip") return 3;
  if (resp.servant_match || resp.kind === "servant_id") return 2;
  if (resp.equip_match || resp.kind === "equip_id") return 1;
  return 0;
}

function pickSupportOnce(
  ctx: FlowContext,
  opts: QuestBattleOptions,
  effectiveServantId: number,
  effectiveEquipId: string,
): { picked: boolean; forcedNpc: boolean } {
  const wantServant = effectiveServantId > 0;
  const wantEquip = effectiveEquipId.length > 0;
  const wantManual = wantServant || wantEquip;
  const payload = supportLocatePayload(opts, effectiveServantId, effectiveEquipId);

  const first = ctx.callNative("fgo.support-locate", payload) as SupportLocateResp | null;
  if (!first) return { picked: false, forcedNpc: false };
  if (isExactSupportMatch(first, wantServant, wantEquip)) {
    ctx.log(
      "info",
      `quest_prep: 助战命中 ${first.kind}${first.name ? ` (${first.name})` : ""}${first.ce_name ? ` + ${first.ce_name}` : ""}`,
    );
    ctx.tapHit({ id: first.hitId! } as NativeHit);
    ctx.sleep(300);
    return { picked: true, forcedNpc: first.kind === "npc" || first.kind === "guest_npc" };
  }
  if (!first.has_ref) return { picked: false, forcedNpc: false };

  const tabs = first.preferred_tabs.length > 0 ? first.preferred_tabs : [first.active_tab ?? 0];
  let bestRank = first.found ? manualFallbackRank(first) : -1;
  let bestScore = first.found ? first.score : -1;
  let bestTab = first.found ? first.active_tab : null;
  let bestHit = first.found ? first.hitId : undefined;

  for (let ti = 0; ti < tabs.length && !ctx.cancelled(); ti++) {
    const tab = tabs[ti];
    if (ti > 0 || tab !== first.active_tab) switchSupportTab(ctx, tab);
    const maxSwipes = ti <= 1 ? 1 : 0;
    for (let sw = 0; sw <= maxSwipes && !ctx.cancelled(); sw++) {
      const resp = ctx.callNative("fgo.support-locate", payload) as SupportLocateResp | null;
      if (resp && resp.found && typeof resp.hitId === "number") {
        if (isExactSupportMatch(resp, wantServant, wantEquip)) {
          ctx.log(
            "info",
            `quest_prep: 助战定向命中 ${resp.kind}${resp.name ? ` (${resp.name})` : ""}${resp.ce_name ? ` + ${resp.ce_name}` : ""}`,
          );
          ctx.tapHit({ id: resp.hitId } as NativeHit);
          ctx.sleep(300);
          return { picked: true, forcedNpc: resp.kind === "npc" || resp.kind === "guest_npc" };
        }
        if (!wantManual && resp.score >= 165) {
          ctx.log("info", `quest_prep: 智能助战命中「${resp.name ?? resp.kind}」分=${resp.score}`);
          ctx.tapHit({ id: resp.hitId } as NativeHit);
          ctx.sleep(300);
          return { picked: true, forcedNpc: false };
        }
        const rank = manualFallbackRank(resp);
        if (rank > bestRank || (rank === bestRank && resp.score > bestScore)) {
          bestRank = rank;
          bestScore = resp.score;
          bestTab = tab;
          bestHit = resp.hitId;
        }
      }
      if (sw < maxSwipes) {
        ctx.swipe(640 / 1280, 560 / 720, 640 / 1280, 216 / 720, 280);
        ctx.sleep(280);
        ctx.refresh();
      }
    }
  }

  // 切回最佳 tab 重扫当前帧并点击新鲜 hitId（绝不点击过期坐标）
  if (bestTab !== null) {
    switchSupportTab(ctx, bestTab);
    const live = ctx.callNative("fgo.support-locate", payload) as SupportLocateResp | null;
    if (live && live.found && typeof live.hitId === "number") {
      ctx.log(
        "info",
        `quest_prep: ${wantManual ? "助战降级择优" : "择优助战"}「${live.name ?? live.kind}」${live.ce_name ? ` + ${live.ce_name}` : ""} 分=${live.score}`,
      );
      ctx.tapHit({ id: live.hitId } as NativeHit);
      ctx.sleep(300);
      return { picked: true, forcedNpc: live.kind === "npc" || live.kind === "guest_npc" };
    }
  }
  if (typeof bestHit === "number") {
    const fallback = ctx.callNative("fgo.support-locate", JSON.stringify({ reuse_frame: true })) as SupportLocateResp | null;
    if (fallback && fallback.found && typeof fallback.hitId === "number") {
      ctx.tapHit({ id: fallback.hitId } as NativeHit);
      ctx.sleep(300);
      return { picked: true, forcedNpc: fallback.kind === "npc" || fallback.kind === "guest_npc" };
    }
  }
  return { picked: false, forcedNpc: false };
}

/**
 * 执行完整「战前准备 → 纯战斗热循环 fgo.battle-once」：
 * 到达结算页立即返回，交由调用方走 settle.advanceSettlement。
 */
export function runQuestBattleTS(ctx: FlowContext, opts: QuestBattleOptions): QuestBattleResult {
  const timeoutMs = opts.timeoutMs && opts.timeoutMs > 0 ? opts.timeoutMs : 90_000;
  let applesLeft = Math.max(0, opts.apples ?? 0);
  const maxRefresh = Math.max(0, opts.maxRefresh ?? 3);
  let refreshes = 0;
  let forcedNpc = opts.forceNpc === true;
  let formationApplied = false;
  let beforeBattleDone = false;
  let beginTaps = 0;
  const deadline = Date.now() + timeoutMs;

  let effectiveSupportServantId = opts.supportServantId || 0;
  let effectiveSupportEquipId = (opts.supportEquipId ?? "").trim();
  if (
    effectiveSupportServantId <= 0 &&
    !effectiveSupportEquipId &&
    !opts.supportTemplate &&
    !opts.forceNpc &&
    opts.formationMode &&
    opts.formationMode !== "builtin"
  ) {
    const spec = resolveFormationSupport(ctx, {
      mode: opts.formationMode,
      formationId: opts.formationId,
    });
    if (spec) {
      effectiveSupportServantId = spec.servantId;
      effectiveSupportEquipId = spec.equipId;
      ctx.log(
        "info",
        `quest_prep: 从编队读取助战配置 servant_id=${effectiveSupportServantId} equip_id=${effectiveSupportEquipId || "-"}`,
      );
    }
  }

  const isNonSettle = (c: FlowContext): boolean => isSupportPage(c) || onFormationConfirmPage(c) || isBattlePage(c);

  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.refresh();
    if (isBattlePage(ctx)) {
      break;
    }
    if (isSettleLike(ctx, isNonSettle)) {
      return { outcome: "won", applesLeft, forcedNpc };
    }
    if (isApEmptyPopup(ctx)) {
      if (applesLeft <= 0) {
        ctx.tapRoi(APPLE_NONE_ROI);
        ctx.sleep(350);
        return { outcome: "ap_empty", applesLeft, forcedNpc };
      }
      eatApple(ctx, opts.appleKind ?? 0);
      applesLeft--;
      continue;
    }
    if (isNoFriend(ctx)) {
      if (refreshes >= maxRefresh) {
        ctx.log("error", "quest_prep: 助战刷新达到上限仍无好友，停机");
        return { outcome: "failed", applesLeft, forcedNpc };
      }
      ctx.tapRoi(SUPPORT_REFRESH_ROI);
      refreshes++;
      ctx.sleep(400);
      continue;
    }
    if (isSupportPage(ctx)) {
      const sp = pickSupportOnce(ctx, opts, effectiveSupportServantId, effectiveSupportEquipId);
      if (sp.picked) {
        if (sp.forcedNpc) forcedNpc = true;
        ctx.sleep(500);
        continue;
      }
      ctx.sleep(300);
      continue;
    }
    if (onFormationConfirmPage(ctx)) {
      if (!formationApplied) {
        const fOpts: PrepareFormationOptions = {
          mode: opts.formationMode,
          formationId: opts.formationId,
          fallbackAuto: opts.formationFallbackAuto,
          fallbackBuiltin: opts.formationFallbackBuiltin,
          recommendedServants: opts.recommendedServants,
          recommendedEquips: opts.recommendedEquips,
          skipWrite: opts.formationSkip,
        };
        if (!prepareFormation(ctx, fOpts)) {
          return { outcome: "failed", applesLeft, forcedNpc };
        }
        formationApplied = true;
        ctx.refresh();
      }
      if (!beforeBattleDone) {
        if (opts.beforeBattleStart) {
          if (!opts.beforeBattleStart(ctx)) {
            ctx.log("error", "quest_prep: 战前钩子失败，停机保留现场");
            return { outcome: "failed", applesLeft, forcedNpc };
          }
          ctx.refresh();
        }
        beforeBattleDone = true;
      }
      const begin = ctx.match("battlebegin", 0.05, START_RECT);
      if (begin) {
        ctx.tapHit(begin);
        beginTaps++;
        if (beginTaps >= 15) return { outcome: "failed", applesLeft, forcedNpc };
        ctx.sleep(600);
        continue;
      }
      ctx.sleep(300);
      continue;
    }
    if (dismissSafePopups(ctx)) {
      ctx.sleep(350);
      continue;
    }
    ctx.sleep(300);
  }

  if (ctx.cancelled()) return { outcome: "cancelled", applesLeft, forcedNpc };
  if (!isBattlePage(ctx)) {
    ctx.log("error", "quest_prep: 等待进入战斗超时，停机保留现场");
    return { outcome: "failed", applesLeft, forcedNpc };
  }

  const battleArgs: Record<string, unknown> = {
    strategy: opts.strategy || "auto",
    max_turns: Math.max(0, opts.maxTurn ?? 0),
    profile: opts.battleProfile || "fast",
    skip_story: opts.skipStory !== false,
    forced_npc: forcedNpc,
  };
  if (opts.questTitle) battleArgs.quest_title = opts.questTitle;
  if (opts.config) battleArgs.config = opts.config;
  if (opts.plan) battleArgs.plan = opts.plan;
  if (opts.preset) battleArgs.preset = opts.preset;
  if (opts.skills) battleArgs.skills = opts.skills;

  ctx.runNative("fgo.battle-once", JSON.stringify(battleArgs));
  return { outcome: "won", applesLeft, forcedNpc };
}
