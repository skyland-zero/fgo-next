// Generated from flow.ts by dev/build_flows.ts. DO NOT EDIT.
(function () {
  var module = { exports: {} };
var __defProp = Object.defineProperty;
var __getOwnPropNames = Object.getOwnPropertyNames;
var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
var __hasOwnProp = Object.prototype.hasOwnProperty;
function __accessProp(key) {
  return this[key];
}
var __toCommonJS = (from) => {
  var entry = (__moduleCache ??= new WeakMap).get(from), desc;
  if (entry)
    return entry;
  entry = __defProp({}, "__esModule", { value: true });
  if (from && typeof from === "object" || typeof from === "function") {
    for (var key of __getOwnPropNames(from))
      if (!__hasOwnProp.call(entry, key))
        __defProp(entry, key, {
          get: __accessProp.bind(from, key),
          enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable
        });
  }
  __moduleCache.set(from, entry);
  return entry;
};
var __moduleCache;
var __returnValue = (v) => v;
function __exportSetter(name, newValue) {
  this[name] = __returnValue.bind(null, newValue);
}
var __export = (target, all) => {
  for (var name in all)
    __defProp(target, name, {
      get: all[name],
      enumerable: true,
      configurable: true,
      set: __exportSetter.bind(all, name)
    });
};

// games/fgo/flows/story_push/flow.ts
var exports_flow = {};
__export(exports_flow, {
  default: () => flow_default
});
module.exports = __toCommonJS(exports_flow);

// games/fgo/flows/_shared/opts.ts
function asInt(v, def) {
  if (typeof v === "number" && isFinite(v))
    return Math.trunc(v);
  if (typeof v === "string" && v.trim() !== "") {
    const n = Number(v);
    if (isFinite(n))
      return Math.trunc(n);
  }
  return def;
}
function asBool(v, def) {
  if (typeof v === "boolean")
    return v;
  if (typeof v === "number")
    return v !== 0;
  if (typeof v === "string") {
    const s = v.trim().toLowerCase();
    if (s === "true" || s === "1" || s === "yes" || s === "on")
      return true;
    if (s === "false" || s === "0" || s === "no" || s === "off")
      return false;
  }
  return def;
}
function asStr(v, def) {
  return typeof v === "string" ? v : def;
}
function asEnum(v, allowed, def) {
  if (typeof v === "string" && allowed.indexOf(v) >= 0)
    return v;
  return def;
}

// games/fgo/flows/_shared/popup.ts
var POPUP_ROI = {
  topClose: { x: 1130, y: 0, w: 150, h: 120 },
  centerClose: { x: 450, y: 480, w: 380, h: 200 },
  leftClose: { x: 290, y: 515, w: 290, h: 100 },
  popupWide: { x: 290, y: 480, w: 700, h: 200 },
  popupBtnRow: { x: 290, y: 540, w: 700, h: 110 },
  confirmYes: { x: 756, y: 535, w: 144, h: 49 }
};
var POPUP_TH = {
  close: 0.08,
  closeText: 0.15,
  confirmText: 0.1,
  confirmYes: 0.08
};
var AP_DANGER_WORDS = ["体力恢复", "恢复AP", "行动力恢复", "AP恢复", "golden_apple"];
var REVIVE_DANGER_WORDS = ["圣晶石", "令咒", "撤退", "续关", "继续挑战"];
function classifyDangerText(text) {
  const s = text.replace(/\s+/g, "");
  for (let i = 0;i < REVIVE_DANGER_WORDS.length; i++) {
    if (s.indexOf(REVIVE_DANGER_WORDS[i]) >= 0)
      return "defeat_or_revive";
  }
  for (let i = 0;i < AP_DANGER_WORDS.length; i++) {
    if (s.indexOf(AP_DANGER_WORDS[i]) >= 0)
      return "ap_recovery";
  }
  return null;
}
function findCenterClose(ctx, opts) {
  const h1 = ctx.match("enhance/close_btn", POPUP_TH.close, POPUP_ROI.centerClose);
  if (h1)
    return h1;
  if (opts?.includeContinueClose !== false) {
    const c = ctx.match("settle/continue_close", POPUP_TH.close, POPUP_ROI.centerClose);
    if (c)
      return c;
  }
  const h2 = ctx.match("popup/close_text", POPUP_TH.closeText, POPUP_ROI.popupWide) || ctx.match("popup/exit_text", POPUP_TH.closeText, POPUP_ROI.popupWide) || ctx.match("popup/cancel_text2", POPUP_TH.closeText, POPUP_ROI.popupWide);
  if (h2)
    return h2;
  if (opts?.includeLeftClose) {
    const l = ctx.match("enhance/close_btn", POPUP_TH.close, POPUP_ROI.leftClose) || ctx.match("popup/close_text", POPUP_TH.closeText, POPUP_ROI.leftClose);
    if (l)
      return l;
  }
  if (opts?.includeConfirmText) {
    return ctx.match("popup/confirm_text2", POPUP_TH.confirmText, POPUP_ROI.popupBtnRow);
  }
  return null;
}
function tapConfirmYes(ctx) {
  const h = ctx.match("battle/是", POPUP_TH.confirmYes, POPUP_ROI.confirmYes);
  if (!h)
    return false;
  ctx.tapHit(h);
  return true;
}

// games/fgo/flows/_shared/settle.ts
var SETTLE_ROI = {
  continueTitle: { x: 0, y: 0, w: 1280, h: 200 },
  continueClose: { x: 250, y: 530, w: 350, h: 120 },
  friendEnd: { x: 160, y: 570, w: 345, h: 95 },
  dialogClose: { x: 450, y: 500, w: 400, h: 150 },
  tapHint: { x: 350, y: 580, w: 580, h: 120 },
  tapHintNarrow: { x: 489, y: 600, w: 306, h: 110 },
  upTitle: { x: 470, y: 50, w: 570, h: 160 },
  lootTitle: { x: 0, y: 20, w: 900, h: 100 },
  nextStep: { x: 950, y: 580, w: 300, h: 120 },
  resultTitle: { x: 500, y: 20, w: 300, h: 100 },
  rewardTitleLeft: { x: 150, y: 40, w: 450, h: 150 },
  rewardTitleRight: { x: 680, y: 40, w: 470, h: 150 },
  skillPowerTitle: { x: 540, y: 120, w: 540, h: 120 },
  darkCheck: { x: 80, y: 80, w: 1120, h: 560 }
};
var SETTLE_TH = {
  settleTitle: 0.15,
  settleHint: 0.1,
  settleUp: 0.1,
  strictTitle: 0.02,
  loot: 0.15,
  nextStep: 0.18,
  dialogClose: 0.15,
  resultTitle: 0.08,
  rewardTitle: 0.06,
  skillPowerTitle: 0.02
};
function tapMatch(ctx, name, th, roi) {
  const h = ctx.match(name, th, roi);
  if (!h)
    return false;
  ctx.tapHit(h);
  return true;
}
function hasSettleTitle(ctx) {
  if (ctx.match("settle/result_title_text", SETTLE_TH.resultTitle, SETTLE_ROI.resultTitle))
    return true;
  if (ctx.match("settle/loot_title", SETTLE_TH.loot, SETTLE_ROI.lootTitle))
    return true;
  if (ctx.match("settle/continue_title", SETTLE_TH.settleTitle, SETTLE_ROI.continueTitle))
    return true;
  if (ctx.match("settle/quest_done_title", SETTLE_TH.strictTitle, SETTLE_ROI.rewardTitleLeft))
    return true;
  if (ctx.match("settle/reward_got_title", SETTLE_TH.strictTitle, SETTLE_ROI.rewardTitleRight))
    return true;
  if (ctx.match("settle/skill_power_up_title", SETTLE_TH.skillPowerTitle, SETTLE_ROI.skillPowerTitle))
    return true;
  if (ctx.match("settle/bond_level_up_title", SETTLE_TH.strictTitle, SETTLE_ROI.upTitle))
    return true;
  if (ctx.match("settle/level_up_title", SETTLE_TH.strictTitle, SETTLE_ROI.upTitle))
    return true;
  return false;
}
function hasSettleTapHint(ctx, isNonSettlePage) {
  if (isNonSettlePage(ctx))
    return false;
  return ctx.match("settle/tap_hint_core", SETTLE_TH.settleHint, SETTLE_ROI.tapHintNarrow) !== null;
}
function isSettleLike(ctx, isNonSettlePage) {
  if (hasSettleTapHint(ctx, isNonSettlePage))
    return true;
  if (isNonSettlePage(ctx))
    return false;
  return hasSettleTitle(ctx);
}
function advanceSettlement(ctx, opts) {
  const timeoutMs = opts.timeoutMs ?? 90000;
  const maxIdleTicks = opts.maxIdleTicks ?? 160;
  const doneLabel = opts.doneLabel ?? "目标列表";
  const deadline = Date.now() + timeoutMs;
  let idle = 0;
  let titleOnlyTicks = 0;
  while (Date.now() < deadline) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    if (opts.isDonePage(ctx)) {
      ctx.log("info", "结算完成，已确认回到" + doneLabel);
      return;
    }
    if (opts.detectUnexpectedScreen) {
      const unexpected = opts.detectUnexpectedScreen(ctx);
      if (unexpected) {
        throw new Error("战后结算过程中出现非结算界面: " + unexpected + "（fail-closed 保留现场）");
      }
    }
    const rewardBanner = ctx.match("settle/skill_power_up_title", SETTLE_TH.skillPowerTitle, SETTLE_ROI.skillPowerTitle);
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
    if (ctx.match("settle/continue_title", SETTLE_TH.settleTitle, SETTLE_ROI.continueTitle)) {
      if (tapMatch(ctx, "settle/continue_close", SETTLE_TH.settleTitle, SETTLE_ROI.continueClose)) {
        ctx.sleep(180);
        continue;
      }
    }
    if (tapMatch(ctx, "popup/friend_end_text", SETTLE_TH.settleHint, SETTLE_ROI.friendEnd)) {
      ctx.sleep(180);
      continue;
    }
    if (tapMatch(ctx, "settle/dialog_close", SETTLE_TH.dialogClose, SETTLE_ROI.dialogClose)) {
      ctx.sleep(150);
      continue;
    }
    if (hasSettleTapHint(ctx, opts.isNonSettlePage)) {
      if (tapMatch(ctx, "settle/tap_hint_core", SETTLE_TH.settleHint, SETTLE_ROI.tapHint)) {
        ctx.sleep(160);
        continue;
      }
    }
    if (ctx.match("settle/loot_title", SETTLE_TH.loot, SETTLE_ROI.lootTitle)) {
      if (tapMatch(ctx, "settle/next_step_text", SETTLE_TH.settleHint, SETTLE_ROI.nextStep) || tapMatch(ctx, "settle/next_step_text2", SETTLE_TH.settleHint, SETTLE_ROI.nextStep) || tapMatch(ctx, "settle/next_step", SETTLE_TH.nextStep, SETTLE_ROI.nextStep)) {
        ctx.sleep(180);
        continue;
      }
    }
    const up = ctx.match("settle/bond_level_up_title", SETTLE_TH.settleUp, SETTLE_ROI.upTitle) || ctx.match("settle/level_up_title", SETTLE_TH.settleUp, SETTLE_ROI.upTitle);
    if (up) {
      titleOnlyTicks += 1;
      if (titleOnlyTicks >= 4) {
        ctx.tapHit(up);
        titleOnlyTicks = 0;
        ctx.sleep(250);
        continue;
      }
    }
    const title = ctx.match("settle/result_title_text", SETTLE_TH.resultTitle, SETTLE_ROI.resultTitle) || ctx.match("settle/quest_done_title", SETTLE_TH.rewardTitle, SETTLE_ROI.rewardTitleLeft) || ctx.match("settle/reward_got_title", SETTLE_TH.rewardTitle, SETTLE_ROI.rewardTitleRight);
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
    const close = findCenterClose(ctx, {
      includeContinueClose: false,
      includeLeftClose: true,
      includeConfirmText: true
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
    const frameStats = ctx.imageStats(SETTLE_ROI.darkCheck);
    if (!hasSettleTitle(ctx) && !hasSettleTapHint(ctx, opts.isNonSettlePage) && (frameStats.meanLuma < 60 || frameStats.meanLuma > 246)) {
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

// games/fgo/flows/_shared/story_phase.ts
function createStoryRoute() {
  return {
    startConfirmed: false,
    storySeen: false,
    battleStarted: false,
    battleCompleted: false,
    completionSeen: false,
    skipConfirmSent: false,
    storySkipTapsWithoutConfirm: 0,
    storyChoiceTaps: 0,
    unknownWaits: 0,
    listSettleWaits: 0,
    totalSteps: 0
  };
}
function markBattleCompleted(route) {
  route.battleCompleted = true;
  route.unknownWaits = 0;
  route.listSettleWaits = 0;
  route.skipConfirmSent = false;
  route.storySkipTapsWithoutConfirm = 0;
  route.storyChoiceTaps = 0;
}
function activitySeen(route) {
  return route.storySeen || route.battleCompleted || route.completionSeen;
}
var MAX_TOTAL_STEPS = 160;
var MAX_UNKNOWN_WAITS = 44;
var MAX_LIST_SETTLE_WAITS = 8;
var MAX_SKIP_TAPS_WITHOUT_CONFIRM = 3;
var MAX_CONSECUTIVE_SAME_QUEST_PHASES = 16;
var MAX_SCROLL_PAGES = 10;
var ROW_BUCKET = 13;
var ROW_TOLERANCE = 16;
var MIN_FUZZY_CHARS = 5;
var ROMAN_MAP = {
  "Ⅰ": "i",
  "Ⅱ": "ii",
  "Ⅲ": "iii",
  "Ⅳ": "iv",
  "Ⅴ": "v",
  "Ⅵ": "vi",
  "Ⅶ": "vii",
  "Ⅷ": "viii",
  "Ⅸ": "ix",
  "Ⅹ": "x",
  "ⅰ": "i",
  "ⅱ": "ii",
  "ⅲ": "iii",
  "ⅳ": "iv",
  "ⅴ": "v",
  "ⅵ": "vi",
  "ⅶ": "vii",
  "ⅷ": "viii",
  "ⅸ": "ix",
  "ⅹ": "x"
};
function isAsciiAlnum(ch) {
  const c = ch.charCodeAt(0);
  return c >= 48 && c <= 57 || c >= 65 && c <= 90 || c >= 97 && c <= 122;
}
function canonicalTitle(s) {
  let out = "";
  for (const ch of s) {
    if (ch.length === 1 && isAsciiAlnum(ch))
      out += ch;
  }
  return out;
}
function canonicalStoryTitle(s) {
  let out = "";
  for (const ch of s) {
    const mapped = ROMAN_MAP[ch];
    if (mapped) {
      out += mapped;
      continue;
    }
    if (ch.length === 1 && isAsciiAlnum(ch))
      out += ch.toLowerCase();
  }
  return out;
}
function displayTitle(row) {
  const t = row.title.trim();
  return t.length > 0 ? t : `列表第 ${row.rowTop} 像素行关卡`;
}
function scrollSignature(view) {
  return view.rows.map((r) => `${canonicalTitle(r.title)}@${Math.trunc(r.rowTop / ROW_BUCKET)}|`).join("");
}
function validateStoryRowEligible(row) {
  const label = displayTitle(row);
  if (row.isFreeQuest)
    return `「${label}」是自由关卡，剧情模式已跳过`;
  if (row.locked)
    return `「${label}」尚未开放（前置条件未达成），已跳过`;
  if (row.ap === null)
    return "未能读清 AP";
  if (row.ap !== 0)
    return `当前消耗 ${row.ap} AP，只推进 0 AP`;
  if (row.cleared === null || row.cleared)
    return "未能确认未通关状态";
  if (row.progress !== null && row.total !== null && row.total > 0 && row.progress < row.total) {
    return null;
  }
  return "未能读清剩余阶段数";
}
function storyTitlesFuzzySame(a, b) {
  const ca = canonicalStoryTitle(a);
  const cb = canonicalStoryTitle(b);
  if (!ca || !cb)
    return false;
  if (ca === cb)
    return true;
  const short = ca.length <= cb.length ? ca : cb;
  const long = short === ca ? cb : ca;
  if (short.length < MIN_FUZZY_CHARS)
    return false;
  if (!long.startsWith(short))
    return false;
  const suffix = long.slice(short.length);
  if (suffix.length < 1 || suffix.length > 2)
    return false;
  for (const ch of suffix) {
    if (!isAsciiAlnum(ch))
      return false;
  }
  return true;
}
function matchStoryRow(rows, target) {
  const canon = canonicalStoryTitle(target.title);
  if (canon.length > 0) {
    let first = null;
    for (const row of rows) {
      if (row.isFreeQuest)
        continue;
      if (canonicalStoryTitle(row.title) !== canon)
        continue;
      if (!first)
        first = row;
      else
        return { kind: "ambiguous" };
    }
    if (first)
      return { kind: "unique", row: first };
    for (const row of rows) {
      if (row.isFreeQuest)
        continue;
      if (!storyTitlesFuzzySame(row.title, target.title))
        continue;
      if (!first)
        first = row;
      else
        return { kind: "ambiguous" };
    }
    return first ? { kind: "unique", row: first } : { kind: "absent" };
  }
  let first = null;
  for (const row of rows) {
    if (row.isFreeQuest)
      continue;
    if (Math.abs(row.rowTop - target.rowTop) > ROW_TOLERANCE)
      continue;
    if (!first)
      first = row;
    else
      return { kind: "ambiguous" };
  }
  return first ? { kind: "unique", row: first } : { kind: "absent" };
}
function selectNextStoryRow(view, activeTitle, visitedScrolls) {
  let picked = null;
  for (const row of view.rows) {
    if (row.isFreeQuest || row.locked || row.cleared === true)
      continue;
    if (!picked)
      picked = row;
    if (activeTitle && storyTitlesFuzzySame(row.title, activeTitle)) {
      picked = row;
      break;
    }
  }
  if (picked) {
    const why = validateStoryRowEligible(picked);
    if (why)
      return { kind: "pause", reason: why };
    return { kind: "enter", row: picked };
  }
  if (view.rows.length === 0 && visitedScrolls.length === 0) {
    return { kind: "pause", reason: "未识别到剧情关卡列表，请手动停在列表页" };
  }
  const sig = scrollSignature(view);
  if (view.atBottom || visitedScrolls.length >= MAX_SCROLL_PAGES)
    return { kind: "done" };
  if (visitedScrolls.includes(sig))
    return { kind: "done" };
  return { kind: "scroll_down" };
}
function verifyStoryProgressAdvanced(before, after) {
  const m = matchStoryRow(after.rows, before);
  if (m.kind === "ambiguous")
    return { kind: "pause", reason: "多个同名/近似标题，无法唯一核对进度" };
  if (m.kind === "absent")
    return { kind: "completed" };
  const row = m.row;
  if (row.cleared === true)
    return { kind: "completed" };
  if (row.ap !== before.ap) {
    if (before.progress !== null && before.total !== null && before.progress + 1 >= before.total) {
      return { kind: "completed" };
    }
    return { kind: "pause", reason: "同标题关卡费用变化，已安全暂停核对" };
  }
  if (before.progress !== null && row.progress !== null && row.progress > before.progress) {
    return { kind: "advanced" };
  }
  return { kind: "pause", reason: "尚未读到剧情进度变化" };
}
function phaseNext(route, obs) {
  route.totalSteps++;
  if (route.totalSteps > MAX_TOTAL_STEPS)
    return { kind: "pause", reason: "单阶段步数超出上限" };
  if (obs.defeatPrompt)
    return { kind: "pause", reason: "败北/续关，绝不消耗圣晶石或令咒" };
  if (obs.screen === "ap_recovery")
    return { kind: "pause", reason: "AP 恢复弹窗，绝不消耗苹果或圣晶石" };
  if (obs.startConfirm) {
    route.startConfirmed = true;
    route.unknownWaits = 0;
    route.listSettleWaits = 0;
    return { kind: "tap", point: obs.startConfirm, message: "确认开始 0 AP 剧情关卡" };
  }
  if (obs.screen === "interlude_story") {
    route.storySeen = true;
    route.unknownWaits = 0;
    route.listSettleWaits = 0;
    if (obs.storySkipYes) {
      route.storySkipTapsWithoutConfirm = 0;
      route.storyChoiceTaps = 0;
      if (!route.skipConfirmSent) {
        route.skipConfirmSent = true;
        return { kind: "tap", point: obs.storySkipYes, message: "确认跳过剧情" };
      }
      return { kind: "wait", reason: "等待跳过剧情生效" };
    }
    route.skipConfirmSent = false;
    if (obs.storySkip) {
      if (route.storySkipTapsWithoutConfirm >= MAX_SKIP_TAPS_WITHOUT_CONFIRM) {
        route.storySkipTapsWithoutConfirm = 0;
        route.storyChoiceTaps++;
        return {
          kind: "tap",
          point: null,
          message: "检测到剧情分支选项，无识别命中中心，停机留现场",
          isBranchChoice: true
        };
      }
      route.storySkipTapsWithoutConfirm++;
      return { kind: "tap", point: obs.storySkip, message: "跳过剧情" };
    }
    return { kind: "wait", reason: "等待剧情按钮就绪" };
  }
  route.storySkipTapsWithoutConfirm = 0;
  if (obs.screen === "support_select" || obs.screen === "team_confirm" || obs.screen === "battle" || obs.screen === "attack") {
    route.unknownWaits = 0;
    route.listSettleWaits = 0;
    if (route.battleCompleted)
      return { kind: "pause", reason: "战斗已完成但再次回到助战/编队或战斗页" };
    route.battleStarted = true;
    return { kind: "hand_off_battle", directBattle: obs.screen === "battle" || obs.screen === "attack" };
  }
  if (obs.completionTap) {
    route.completionSeen = true;
    route.unknownWaits = 0;
    route.listSettleWaits = 0;
    return { kind: "tap", point: obs.completionTap.point, message: obs.completionTap.message };
  }
  if (obs.listVisible) {
    if (activitySeen(route))
      return { kind: "settled" };
    route.listSettleWaits++;
    if (route.listSettleWaits >= MAX_LIST_SETTLE_WAITS)
      return { kind: "pause", reason: "点选后未进入剧情或助战" };
    return { kind: "wait", reason: "等待剧情关卡打开" };
  }
  if (obs.screen === "unknown" && obs.rewardContinueOnly) {
    route.completionSeen = true;
    route.unknownWaits = 0;
    return { kind: "tap", point: obs.rewardContinueOnly, message: "按通关提示继续" };
  }
  route.unknownWaits++;
  if (route.unknownWaits >= MAX_UNKNOWN_WAITS)
    return { kind: "pause", reason: "未识别画面/特殊过场" };
  return { kind: "wait", reason: "等待剧情或过场画面切换" };
}

// games/fgo/flows/story_push/flow.ts
var FULL = { x: 0, y: 0, w: 1280, h: 720 };
var LIST_HEADER_ROI = { x: 0, y: 0, w: 400, h: 110 };
var LIST_BODY = { x: 600, y: 95, w: 640, h: 470 };
var LIST_BOTTOM_ROI = { x: 0, y: 600, w: 1280, h: 120 };
var ROW_STEP = 62;
var ROW_TOP_MIN = 105;
var ROW_TOP_MAX = 555;
var TITLE_ROI_W = 560;
var TITLE_ROI_H = 58;
var AP_ROI_X = 742;
var AP_ROI_W = 170;
var PROGRESS_ROI_W = 120;
function hasAny(text, needles) {
  for (const n of needles) {
    if (text.includes(n))
      return true;
  }
  return false;
}
function parseDigits(text) {
  let out = "";
  for (let i = 0;i < text.length; i++) {
    const ch = text[i];
    if (ch >= "0" && ch <= "9")
      out += ch;
    else if (out.length > 0)
      break;
  }
  if (!out)
    return null;
  const v = Number.parseInt(out, 10);
  return Number.isFinite(v) ? v : null;
}
function parseProgress(text) {
  const m = text.match(/(\d+)\s*\/\s*(\d+)/);
  if (!m)
    return { p: null, t: null };
  return { p: Number.parseInt(m[1], 10), t: Number.parseInt(m[2], 10) };
}
function scanStoryList(ctx) {
  const header = ctx.ocr(LIST_HEADER_ROI);
  const body = ctx.ocr(LIST_BODY);
  if (!hasAny(header, ["主线物语", "剧情", "物语"]) && !hasAny(body, ["AP", "行动力", "报酬"])) {
    return null;
  }
  const rows = [];
  const maxRows = Math.trunc((ROW_TOP_MAX - ROW_TOP_MIN) / ROW_STEP) + 1;
  for (let i = 0;i < maxRows; i++) {
    const top = ROW_TOP_MIN + i * ROW_STEP;
    const titleRect = { x: LIST_BODY.x, y: top, w: TITLE_ROI_W, h: TITLE_ROI_H };
    const title = ctx.ocr(titleRect).trim();
    if (!title)
      continue;
    const apText = ctx.ocr({ x: AP_ROI_X, y: top, w: AP_ROI_W, h: 46 });
    const progText = ctx.ocr({
      x: LIST_BODY.x + TITLE_ROI_W - PROGRESS_ROI_W,
      y: top,
      w: PROGRESS_ROI_W,
      h: TITLE_ROI_H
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
      evidence: `row ${top}`
    });
  }
  if (rows.length === 0)
    return null;
  const bottom = ctx.ocr(LIST_BOTTOM_ROI);
  return {
    rows,
    atBottom: hasAny(bottom, ["没有", "无任务", "已到底"])
  };
}
function observe(ctx) {
  const obs = {
    screen: "unknown",
    defeatPrompt: false,
    startConfirm: null,
    storySkip: null,
    storySkipYes: null,
    completionTap: null,
    rewardContinueOnly: null,
    listVisible: false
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
    if (skip)
      obs.storySkip = { x: skip.x - Math.trunc(skip.w / 2), y: skip.y - Math.trunc(skip.h / 2), w: skip.w, h: skip.h };
    const yes = ctx.match("story/skip_yes", 0.05, { x: 600, y: 450, w: 300, h: 160 });
    if (yes)
      obs.storySkipYes = { x: yes.x - Math.trunc(yes.w / 2), y: yes.y - Math.trunc(yes.h / 2), w: yes.w, h: yes.h };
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
        message: "按通关提示继续"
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
var flow = {
  run(ctx) {
    const raw = ctx.options;
    const o = raw && typeof raw.opts === "object" && raw.opts !== null ? raw.opts : raw;
    const mode = asEnum(o.mode, ["story_push", "free_quest"], "story_push");
    const limit = Math.max(0, asInt(o.max_battles, 10));
    const battleArgsBase = {
      times: 1,
      max_turn: Math.max(1, asInt(o.max_turn, 40)),
      apples: 0,
      strategy: asStr(o.strategy, "auto"),
      battle_profile: asStr(o.battle_profile, "fast"),
      config: asStr(o.config, ""),
      formation_mode: asStr(o.formation_mode, "smart"),
      formation_id: asStr(o.formation_id, "1"),
      formation_fallback_auto: asBool(o.formation_fallback_auto, false),
      formation_fallback_builtin: asBool(o.formation_fallback_builtin, false)
    };
    const visited = [];
    let activeTitle = null;
    let consecutiveTitle = null;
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
      const view = mode === "free_quest" ? {
        rows: rawView.rows.filter((r) => r.isFreeQuest).map((r) => ({ ...r, isFreeQuest: false })),
        atBottom: rawView.atBottom
      } : rawView;
      const dec = selectNextStoryRow(view, activeTitle, visited);
      if (dec.kind === "pause")
        ctx.fail(`剧情推进暂停: ${dec.reason}`);
      if (dec.kind === "done") {
        ctx.log("info", "列表已扫完/到底，剧情推进结束");
        break;
      }
      if (dec.kind === "scroll_down") {
        visited.push(scrollSignature(view));
        ctx.swipe(920, 500, 920, 170, 450);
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
      for (let step = 0;step < 200 && !ctx.cancelled() && !settled; step++) {
        ctx.refresh();
        const obs = observe(ctx);
        const act = phaseNext(route, obs);
        if (act.kind === "pause")
          ctx.fail(`剧情推进暂停: ${act.reason}`);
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
          ctx.runNative("fgo.quest-battle", JSON.stringify({ ...battleArgsBase, quest_title: activeTitle }));
          battles++;
          markBattleCompleted(route);
          const isStoryList = (c) => hasAny(c.ocr(LIST_HEADER_ROI), ["主线物语", "剧情", "物语"]);
          advanceSettlement(ctx, {
            timeoutMs: 60000,
            isDonePage: isStoryList,
            isNonSettlePage: (c) => isStoryList(c) || c.match("support/header_select", 0.08, { x: 0, y: 0, w: 450, h: 120 }) !== null || c.match("attack", 0.05, { x: 1155, y: 635, w: 55, h: 47 }) !== null
          });
          continue;
        }
        if (act.kind === "settled") {
          ctx.refresh();
          const after = scanStoryList(ctx);
          const outcome = after ? verifyStoryProgressAdvanced(row, after) : { kind: "completed" };
          if (outcome.kind === "pause")
            ctx.fail(`进度核对暂停: ${outcome.reason}`);
          if (outcome.kind === "completed") {
            completed++;
            activeTitle = null;
          } else {
            ctx.log("info", "本阶段已推进，继续下一阶段");
          }
          settled = true;
        }
      }
      if (!settled)
        ctx.fail("单阶段步数超限，停机保留现场");
    }
    ctx.log("info", `story_push 结束（完成 ${completed} 个，战斗 ${battles} 场）`);
  }
};
var flow_default = flow;

  var __flow = module.exports && (module.exports.default || module.exports);
  if (!__flow || typeof __flow.run !== "function") throw new Error("flow.ts must export default { run(ctx) }");
  function __wrap(ctx) {
    var wrapped = Object.create(ctx);
    wrapped.fail = function (msg) { throw new Error(String(msg)); };
    wrapped.matchAny = function (names, threshold, roi) {
      for (var i = 0; i < names.length; i++) { var h = ctx.match(names[i], threshold, roi); if (h) return h; }
      return null;
    };
    wrapped.waitFor = function (names, opts) {
      opts = opts || {};
      var timeout = (opts.timeout === undefined || opts.timeout === null) ? 10000 : opts.timeout;
      var interval = opts.interval === undefined ? 200 : opts.interval;
      var deadline = Date.now() + timeout;
      for (;;) {
        ctx.refresh();
        var hit = wrapped.matchAny(names, opts.threshold, opts.roi);
        if (hit) return hit;
        if (ctx.cancelled()) throw new Error("flow cancelled");
        if (Date.now() >= deadline) return null;
        ctx.sleep(interval);
      }
    };
    return wrapped;
  }
  globalThis.run = function (ctx) { return __flow.run(__wrap(ctx)); };
  globalThis.resume = function (ctx, state) {
    if (typeof __flow.resume !== "function") throw new Error("flow has no resume(ctx, state) for checkpoint migration");
    return __flow.resume(__wrap(ctx), state);
  };
  // 原生 Zig 循环反向调用的 hooks：export const hooks 或命名导出函数（如 onTurn）。
  var __hookFns = {};
  function __collectHooks(src, skip) {
    if (!src) return;
    var keys = Object.keys(src);
    for (var i = 0; i < keys.length; i++) {
      var key = keys[i];
      if (skip && skip.indexOf(key) >= 0) continue;
      if (typeof src[key] === "function") __hookFns[key] = src[key];
    }
  }
  __collectHooks(__flow.hooks);
  __collectHooks(__flow, ["run", "resume", "hooks"]);
  if (module.exports && module.exports !== __flow) __collectHooks(module.exports, ["default", "run", "resume", "hooks"]);
  globalThis.__flowHooks = {};
  Object.keys(__hookFns).forEach(function (name) {
    var fn = __hookFns[name];
    globalThis.__flowHooks[name] = function (ctx, state) {
      return fn.call(__flow.hooks || __flow, __wrap(ctx), state);
    };
  });
})();
