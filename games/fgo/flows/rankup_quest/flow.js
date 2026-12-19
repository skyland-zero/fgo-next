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

// games/fgo/flows/rankup_quest/flow.ts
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

// games/fgo/flows/_shared/list_nav.ts
function intersectRect(a, b) {
  const x0 = Math.max(a.x, b.x);
  const y0 = Math.max(a.y, b.y);
  const x1 = Math.min(a.x + a.w, b.x + b.w);
  const y1 = Math.min(a.y + a.h, b.y + b.h);
  if (x1 <= x0 || y1 <= y0)
    return null;
  return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
}
function swipeRect(ctx, roi, fromRatio, toRatio, ms, holdMs = 0) {
  const x = (roi.x + roi.w / 2) / 1280;
  const y1 = (roi.y + roi.h * fromRatio) / 720;
  const y2 = (roi.y + roi.h * toRatio) / 720;
  if (holdMs > 0)
    ctx.swipe(x, y1, x, y2, ms, holdMs);
  else
    ctx.swipe(x, y1, x, y2, ms);
}
function sameLayout(a, b, tolerancePx = 2) {
  if (a.length !== b.length)
    return false;
  for (let i = 0;i < a.length; i++) {
    if (Math.abs(a[i] - b[i]) > tolerancePx)
      return false;
  }
  return true;
}

// games/fgo/flows/_shared/screen.ts
var SCREEN_ROI = {
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  backBtn: { x: 0, y: 0, w: 230, h: 100 },
  backMenu: { x: 0, y: 0, w: 260, h: 110 },
  networkError: { x: 703, y: 529, w: 271, h: 68 },
  networkOkCenter: { x: 835, y: 557, w: 1, h: 1 }
};
var SCREEN_TH = {
  menu: 0.05,
  backExclude: 0.03,
  back: 0.04,
  backMenu: 0.03,
  manageRoom: 0.1,
  networkError: 0.05
};
function isMainInterface(ctx) {
  const menu = ctx.match("menu", SCREEN_TH.menu, SCREEN_ROI.mainMenu) !== null || ctx.match("menu_cn", SCREEN_TH.menu, SCREEN_ROI.mainMenu) !== null;
  if (!menu)
    return false;
  if (ctx.match("后退按钮", SCREEN_TH.backExclude, SCREEN_ROI.backBtn) !== null)
    return false;
  if (ctx.match("enhance/back_menu_btn", SCREEN_TH.backExclude, SCREEN_ROI.backMenu) !== null)
    return false;
  return true;
}
function findBack(ctx, opts) {
  const roi = opts?.roi ?? SCREEN_ROI.backBtn;
  const backTh = opts?.backThreshold ?? SCREEN_TH.back;
  const h = ctx.match("后退按钮", backTh, roi);
  if (h)
    return h;
  if (opts?.includeSupportBack) {
    const s = ctx.match("support/back_text", 0.1, roi);
    if (s)
      return s;
  }
  if (opts?.includeManageRoom) {
    const m = ctx.match("popup/manage_room_text", SCREEN_TH.manageRoom, roi);
    if (m)
      return m;
  }
  if (opts?.includeDetailClose) {
    const d = ctx.match("enhance/detail_close", 0.08, roi);
    if (d)
      return d;
  }
  return ctx.match("enhance/back_menu_btn", SCREEN_TH.backMenu, SCREEN_ROI.backMenu);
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
function findTopRightClose(ctx) {
  return ctx.match("lottery/draw100_help_close_cn", POPUP_TH.close, POPUP_ROI.topClose) || ctx.match("cross", POPUP_TH.closeText, POPUP_ROI.topClose);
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

// games/fgo/flows/_shared/scrollbar.ts
var FGO_SCROLLBAR_TOP_TEMPLATE = "scrollbar/thumb_top";
var FGO_SCROLLBAR_BOTTOM_TEMPLATE = "scrollbar/thumb_bottom";
var FGO_SCROLLBAR_THRESHOLD = 0.02;
var FGO_SCROLLBAR_ROI = {
  track: { x: 1235, y: 84, w: 44, h: 520 },
  topTip: { x: 1235, y: 84, w: 44, h: 34 },
  bottomTip: { x: 1235, y: 550, w: 44, h: 54 }
};
function resolve(opts) {
  return {
    trackRoi: opts?.trackRoi ?? FGO_SCROLLBAR_ROI.track,
    topTipRoi: opts?.topTipRoi ?? FGO_SCROLLBAR_ROI.topTip,
    bottomTipRoi: opts?.bottomTipRoi ?? FGO_SCROLLBAR_ROI.bottomTip,
    threshold: opts?.threshold ?? FGO_SCROLLBAR_THRESHOLD,
    maxDrags: opts?.maxDrags ?? 4,
    swipeMs: opts?.swipeMs ?? 500,
    holdMs: opts?.holdMs ?? 120,
    settleMs: opts?.settleMs ?? 500,
    shouldContinue: opts?.shouldContinue
  };
}
function isScrollbarAtTop(ctx, opts) {
  const o = resolve(opts);
  return ctx.match(FGO_SCROLLBAR_TOP_TEMPLATE, o.threshold, o.topTipRoi) !== null;
}
function findScrollbarThumb(ctx, opts, preferBottom = false) {
  const o = resolve(opts);
  const first = preferBottom ? FGO_SCROLLBAR_BOTTOM_TEMPLATE : FGO_SCROLLBAR_TOP_TEMPLATE;
  const second = preferBottom ? FGO_SCROLLBAR_TOP_TEMPLATE : FGO_SCROLLBAR_BOTTOM_TEMPLATE;
  return ctx.match(first, o.threshold, o.trackRoi) || ctx.match(second, o.threshold, o.trackRoi);
}
function scrollToTop(ctx, opts) {
  const o = resolve(opts);
  ctx.refresh();
  if (o.shouldContinue && !o.shouldContinue())
    return "left_page";
  if (isScrollbarAtTop(ctx, o))
    return "reached";
  const targetY = o.topTipRoi.y / 720;
  for (let i = 0;i < o.maxDrags; i++) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    const thumb = findScrollbarThumb(ctx, o, false);
    if (!thumb) {
      ctx.log("info", "未识别到 FGO 右侧滚动条滑块，回退内容滑动回顶");
      return "fallback";
    }
    ctx.log("info", "识别到滚动条滑块 " + thumb.name + "=(" + thumb.x + "," + thumb.y + ") score=" + thumb.score.toFixed(4) + "，拖动回顶");
    ctx.swipe(thumb.x / 1280, thumb.y / 720, thumb.x / 1280, targetY, o.swipeMs, o.holdMs);
    ctx.sleep(o.settleMs);
    ctx.refresh();
    if (o.shouldContinue && !o.shouldContinue())
      return "left_page";
    if (isScrollbarAtTop(ctx, o))
      return "reached";
  }
  return isScrollbarAtTop(ctx, o) ? "reached" : "fallback";
}

// games/fgo/flows/rankup_quest/flow.ts
var ROI = {
  listTitle: { x: 1000, y: 0, w: 280, h: 100 },
  listAnchors: { x: 624, y: 95, w: 610, h: 610 },
  listContent: { x: 624, y: 95, w: 610, h: 610 },
  gateTitle: { x: 940, y: 0, w: 340, h: 90 },
  gateArea: { x: 620, y: 95, w: 615, h: 605 },
  gateEntry: { x: 850, y: 160, w: 320, h: 120 },
  gateTabArea: { x: 620, y: 90, w: 615, h: 620 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  supportHeader: { x: 900, y: 0, w: 380, h: 95 },
  formationBegin: { x: 1070, y: 632, w: 200, h: 78 },
  turnAttack: { x: 1155, y: 635, w: 55, h: 47 },
  startConfirm: { x: 680, y: 500, w: 300, h: 120 },
  apEmpty: { x: 522, y: 582, w: 236, h: 70 },
  back: { x: 0, y: 0, w: 230, h: 100 },
  topClose: { x: 1130, y: 0, w: 150, h: 120 },
  centerClose: { x: 450, y: 480, w: 380, h: 200 },
  popupWide: { x: 290, y: 480, w: 700, h: 200 },
  popupBtnRow: { x: 290, y: 540, w: 700, h: 110 },
  leftClose: { x: 290, y: 515, w: 290, h: 100 },
  confirmYes: { x: 756, y: 535, w: 144, h: 49 },
  skip: { x: 1120, y: 8, w: 160, h: 64 },
  continueTitle: { x: 0, y: 0, w: 1280, h: 200 },
  continueClose: { x: 250, y: 530, w: 350, h: 120 },
  friendEnd: { x: 160, y: 570, w: 345, h: 95 },
  dialogClose: { x: 450, y: 500, w: 400, h: 150 },
  tapHint: { x: 350, y: 580, w: 580, h: 120 },
  upTitle: { x: 470, y: 50, w: 570, h: 160 },
  lootTitle: { x: 0, y: 20, w: 900, h: 100 },
  nextStep: { x: 950, y: 580, w: 300, h: 120 },
  resultTitle: { x: 500, y: 20, w: 300, h: 100 },
  rewardTitleLeft: { x: 150, y: 40, w: 450, h: 150 },
  rewardTitleRight: { x: 680, y: 40, w: 470, h: 150 },
  skillPowerTitle: { x: 540, y: 120, w: 540, h: 120 }
};
var TH = {
  pageTitle: 0.08,
  rowAnchor: 0.08,
  lockedAnchor: 0.05,
  gateTitle: 0.08,
  gateEntry: 0.08,
  gateTab: 0.08,
  menu: 0.05,
  support: 0.05,
  formation: 0.05,
  battle: 0.05,
  cardColor: 0.2,
  back: 0.04,
  backText: 0.1,
  close: 0.08,
  closeText: 0.15,
  confirmYes: 0.08,
  startConfirm: 0.08,
  apEmpty: 0.05,
  settleTitle: 0.15,
  settleHint: 0.1,
  settleUp: 0.1,
  loot: 0.15,
  nextStep: 0.18,
  dialogClose: 0.15,
  resultTitle: 0.08,
  rewardTitle: 0.06,
  skillPowerTitle: 0.02
};
var ROW_FROM_ANCHOR = { dx: -192, dy: -25, w: 610, h: 144 };
var ROW_CARD_BODY = { dx: 164, dy: 9, w: 290, h: 115 };
var ACTIONABLE_MIN_MEAN_LUMA = 120;
var ACTIONABLE_MIN_MEDIAN_VAL = 150;
var ROW_NAME_FROM_ROW = { dx: 152, dy: 12, w: 330, h: 28 };
var ROW_PROGRESS_RIGHT = { dx: 330, dy: 72, w: 34, h: 38 };
var PROGRESS_DONE_MIN_MEDIAN_SAT = 68;
function readOpts(ctx) {
  const o = ctx.options || {};
  return {
    maxChallenges: asInt(o.max_challenges, 0),
    skipStory: asBool(o.skip_story, true),
    autoHandleRestrictions: asBool(o.auto_handle_restrictions, true),
    strategy: asStr(o.strategy, "auto"),
    battleProfile: asStr(o.battle_profile, "fast"),
    maxTurn: asInt(o.max_turn, 40),
    settleMs: asInt(o.settle_ms, 60000),
    timeoutMs: asInt(o.timeout_ms, 90000),
    apples: asInt(o.apples, 0),
    appleKind: asInt(o.apple_kind, 0),
    preset: asStr(o.preset, ""),
    config: asStr(o.config, ""),
    plan: asStr(o.plan, ""),
    support: asStr(o.support, ""),
    supportTemplate: asStr(o.support_template, ""),
    skills: asStr(o.skills, ""),
    formationMode: asStr(o.formation_mode, "smart"),
    formationId: asStr(o.formation_id, "1"),
    formationFallbackAuto: asBool(o.formation_fallback_auto, false),
    formationFallbackBuiltin: asBool(o.formation_fallback_builtin, false)
  };
}
function buildBattleArgs(o, questTitle) {
  return {
    strategy: o.strategy,
    battle_profile: o.battleProfile,
    max_turn: o.maxTurn,
    settle_ms: o.settleMs,
    timeout_ms: o.timeoutMs,
    skip_story: o.skipStory,
    auto_handle_restrictions: o.autoHandleRestrictions,
    apples: o.apples,
    apple_kind: o.appleKind,
    preset: o.preset,
    config: o.config,
    plan: o.plan,
    support: o.support,
    support_template: o.supportTemplate,
    skills: o.skills,
    formation_mode: o.formationMode,
    formation_id: o.formationId,
    formation_fallback_auto: o.formationFallbackAuto,
    formation_fallback_builtin: o.formationFallbackBuiltin,
    quest_title: questTitle
  };
}
function hit(ctx, name, threshold, roi) {
  return ctx.match(name, threshold, roi);
}
function tapHit(ctx, name, threshold, roi) {
  const h = ctx.match(name, threshold, roi);
  if (!h)
    return false;
  ctx.tapHit(h);
  return true;
}
function isListPage(ctx) {
  return hit(ctx, "rankup/page_title", TH.pageTitle, ROI.listTitle) !== null;
}
function isGatePage(ctx) {
  return hit(ctx, "chaldea_gate/标题-迦勒底之门", TH.gateTitle, ROI.gateTitle) !== null;
}
function isSupportSelect(ctx) {
  return hit(ctx, "support/header_select", TH.support, ROI.supportHeader) !== null;
}
function isFormationConfirm(ctx) {
  return hit(ctx, "battlebegin", TH.formation, ROI.formationBegin) !== null;
}
function isBattleScreen(ctx) {
  if (hit(ctx, "attack", TH.battle, ROI.turnAttack) !== null)
    return true;
  const colors = ["arts", "quick", "buster"];
  for (let i = 0;i < 5; i++) {
    const x = 80 + 257 * i;
    const roi = { x, y: 537, w: 51, h: 44 };
    if (ctx.matchAny(colors, TH.cardColor, roi) !== null)
      return true;
  }
  return false;
}
function isNonSettlePage(ctx) {
  return isListPage(ctx) || isGatePage(ctx) || isMainInterface(ctx) || isSupportSelect(ctx) || isFormationConfirm(ctx) || isBattleScreen(ctx);
}
function isSettleLike2(ctx) {
  return isSettleLike(ctx, isNonSettlePage);
}
function detectScreen(ctx) {
  if (isListPage(ctx))
    return "list";
  if (isGatePage(ctx))
    return "gate";
  if (isMainInterface(ctx))
    return "main";
  if (isSupportSelect(ctx))
    return "support";
  if (isFormationConfirm(ctx))
    return "formation";
  if (isBattleScreen(ctx))
    return "battle";
  if (isSettleLike2(ctx))
    return "settle";
  return "unknown";
}
function findBack2(ctx) {
  return findBack(ctx, { includeSupportBack: true, includeDetailClose: true, roi: ROI.back, backThreshold: TH.back });
}
function dismissNavDialogs(ctx) {
  let acted = false;
  for (let i = 0;i < 6; i++) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    const stCross = ctx.match("cross", TH.close, { x: 970, y: 30, w: 180, h: 120 });
    if (stCross) {
      let tabText = "";
      let enemyTitle = "";
      try {
        tabText = ctx.ocr({ x: 220, y: 42, w: 450, h: 55 });
        enemyTitle = ctx.ocr({ x: 300, y: 150, w: 680, h: 60 });
      } catch (e) {
        ctx.log("warn", "状态弹窗标题 OCR 失败: " + String(e));
      }
      if (tabText.includes("状态数值") || tabText.includes("状态变化") || enemyTitle.includes("状态变化")) {
        ctx.log("warn", "检测到状态弹窗（状态变化/状态数值），点击右上角叉号关闭");
        ctx.tapHit(stCross);
        ctx.sleep(320);
        acted = true;
        continue;
      }
    }
    if (tapConfirmYes(ctx)) {
      ctx.sleep(420);
      acted = true;
      continue;
    }
    const close = findCenterClose(ctx);
    if (close) {
      ctx.tapHit(close);
      ctx.sleep(350);
      acted = true;
      continue;
    }
    const top = findTopRightClose(ctx);
    if (top) {
      ctx.tapHit(top);
      ctx.sleep(350);
      acted = true;
      continue;
    }
    break;
  }
  return acted;
}
function getLayout(ctx) {
  const ys = [];
  for (const a of ctx.matchAll("rankup/row_anchor", TH.rowAnchor, ROI.listAnchors, 16))
    ys.push(Math.round(a.y));
  for (const l of ctx.matchAll("rankup/locked_anchor", TH.lockedAnchor, ROI.listAnchors, 16))
    ys.push(Math.round(l.y));
  ys.sort((a, b) => a - b);
  return ys;
}
function scanList(ctx) {
  const anchors = ctx.matchAll("rankup/row_anchor", TH.rowAnchor, ROI.listAnchors, 16);
  const locked = ctx.matchAll("rankup/locked_anchor", TH.lockedAnchor, ROI.listAnchors, 16);
  const rows = [];
  for (const a of anchors) {
    const row = {
      x: a.x + ROW_FROM_ANCHOR.dx,
      y: a.y + ROW_FROM_ANCHOR.dy,
      w: ROW_FROM_ANCHOR.w,
      h: ROW_FROM_ANCHOR.h
    };
    const bodyRoi = {
      x: row.x + ROW_CARD_BODY.dx,
      y: row.y + ROW_CARD_BODY.dy,
      w: ROW_CARD_BODY.w,
      h: ROW_CARD_BODY.h
    };
    const safe = intersectRect(bodyRoi, { x: 0, y: 0, w: 1280, h: 720 });
    if (!safe)
      continue;
    const st = ctx.imageStats(safe);
    if (st.medianVal < ACTIONABLE_MIN_MEDIAN_VAL)
      continue;
    if (st.meanLuma < ACTIONABLE_MIN_MEAN_LUMA)
      continue;
    const progRoi = intersectRect({
      x: row.x + ROW_PROGRESS_RIGHT.dx,
      y: row.y + ROW_PROGRESS_RIGHT.dy,
      w: ROW_PROGRESS_RIGHT.w,
      h: ROW_PROGRESS_RIGHT.h
    }, { x: 0, y: 0, w: 1280, h: 720 });
    if (!progRoi)
      continue;
    const pst = ctx.imageStats(progRoi);
    if (pst.medianSat >= PROGRESS_DONE_MIN_MEDIAN_SAT)
      continue;
    rows.push({
      anchor: a,
      row,
      bodyVal: st.medianVal,
      bodyLuma: st.meanLuma,
      progressSat: pst.medianSat
    });
  }
  rows.sort((u, v) => u.anchor.y - v.anchor.y);
  const ys = [];
  for (const a of anchors)
    ys.push(Math.round(a.y));
  for (const l of locked)
    ys.push(Math.round(l.y));
  ys.sort((p, q) => p - q);
  return { rows, layout: ys };
}
function rowKey(rows) {
  if (rows.length === 0)
    return "empty";
  return rows.slice(0, 4).map((r) => Math.round(r.anchor.x) + ":" + Math.round(r.anchor.y)).join("|");
}
function readQuestName(ctx, row) {
  const roi = {
    x: row.row.x + ROW_NAME_FROM_ROW.dx,
    y: row.row.y + ROW_NAME_FROM_ROW.dy,
    w: ROW_NAME_FROM_ROW.w,
    h: ROW_NAME_FROM_ROW.h
  };
  const safe = intersectRect(roi, { x: 0, y: 0, w: 1280, h: 720 });
  if (!safe)
    return "";
  try {
    const text = ctx.ocr(safe);
    return (text || "").replace(/\s+/g, " ").trim();
  } catch (e) {
    ctx.log("warn", "行名称 OCR 失败（不阻塞）：" + String(e));
    return "";
  }
}
function ensureTop(ctx) {
  ctx.log("info", "强化任务列表：回顶复位");
  const res = scrollToTop(ctx, {
    shouldContinue: () => isGatePage(ctx) || isListPage(ctx)
  });
  if (res === "reached" || res === "left_page")
    return;
  let stable = 0;
  let prev = getLayout(ctx);
  for (let i = 0;i < 64; i++) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    swipeRect(ctx, ROI.listContent, 0.12, 0.86, 200, 40);
    ctx.sleep(500);
    ctx.refresh();
    if (!isGatePage(ctx) && !isListPage(ctx))
      return;
    if (isScrollbarAtTop(ctx))
      return;
    const cur = getLayout(ctx);
    if (sameLayout(prev, cur)) {
      stable += 1;
      if (stable >= 2)
        break;
    } else {
      stable = 0;
    }
    prev = cur;
  }
}
function swipeListDown(ctx) {
  swipeRect(ctx, ROI.listContent, 0.86, 0.12, 200, 40);
}
async function waitDeparture(ctx, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  let stillList = 0;
  while (Date.now() < deadline) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    if (tapHit(ctx, "battle/开始", TH.startConfirm, ROI.startConfirm)) {
      ctx.sleep(900);
      continue;
    }
    if (hit(ctx, "apempty", TH.apEmpty, ROI.apEmpty))
      return "apempty";
    if (isSupportSelect(ctx))
      return "support";
    if (isFormationConfirm(ctx))
      return "formation";
    if (isBattleScreen(ctx))
      return "battle";
    if (isSettleLike2(ctx))
      return "settle";
    if (isListPage(ctx)) {
      stillList += 1;
      if (stillList >= 8)
        throw new Error("点击强化任务后仍停留在列表，无法确认进入关卡");
    } else {
      stillList = 0;
    }
    ctx.sleep(250);
  }
  throw new Error("点击强化任务后等待进入战斗超时");
}
async function settleUntilList(ctx, timeoutMs) {
  advanceSettlement(ctx, {
    isDonePage: isListPage,
    isNonSettlePage,
    detectUnexpectedScreen: (c) => {
      const s = detectScreen(c);
      return s === "support" || s === "formation" || s === "battle" || s === "gate" || s === "main" ? s : null;
    },
    timeoutMs,
    maxIdleTicks: 160,
    doneLabel: "强化任务列表"
  });
}
async function enterGateFromMain(ctx) {
  ctx.log("info", "导航：主界面 -> 迦勒底之门");
  for (let i = 0;i < 18; i++) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    const s = detectScreen(ctx);
    if (s === "gate" || s === "list")
      return s;
    if (s !== "main")
      return s;
    const tab = ctx.match("chaldea_gate/主界面页签-迦勒底之门", TH.gateTab, ROI.gateTabArea);
    if (tab) {
      ctx.tapHit(tab);
      ctx.sleep(1100);
      continue;
    }
    if (i < 2) {
      swipeRect(ctx, ROI.gateTabArea, 0.3, 0.7, 350, 90);
    } else {
      swipeRect(ctx, ROI.gateTabArea, 0.72, 0.3, 350, 90);
    }
    ctx.sleep(650);
  }
  throw new Error("未能从主界面进入迦勒底之门");
}
async function enterRankupFromGate(ctx) {
  ctx.log("info", "导航：迦勒底之门 -> 强化任务");
  for (let i = 0;i < 16; i++) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    const s = detectScreen(ctx);
    if (s === "list")
      return "list";
    if (s !== "gate")
      return s;
    const entry = ctx.match("rankup/gate_entry", TH.gateEntry, ROI.gateArea);
    if (entry) {
      ctx.tapHit(entry);
      ctx.sleep(1100);
      continue;
    }
    swipeRect(ctx, ROI.gateArea, 0.72, 0.28, 400, 100);
    ctx.sleep(750);
  }
  throw new Error("迦勒底之门未识别到「强化任务」入口");
}
async function ensureRankupList(ctx) {
  const deadline = Date.now() + 45000;
  let unknownTicks = 0;
  while (Date.now() < deadline) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    const s = detectScreen(ctx);
    if (s === "list")
      return "list";
    if (s === "support" || s === "formation" || s === "battle" || s === "settle")
      return s;
    if (s === "gate") {
      const after = await enterRankupFromGate(ctx);
      if (after === "list")
        return "list";
      if (after === "support" || after === "formation" || after === "battle" || after === "settle")
        return after;
      continue;
    }
    if (s === "main") {
      const after = await enterGateFromMain(ctx);
      if (after === "list")
        return "list";
      if (after === "gate") {
        const after2 = await enterRankupFromGate(ctx);
        if (after2 === "list")
          return "list";
        if (after2 === "support" || after2 === "formation" || after2 === "battle" || after2 === "settle")
          return after2;
        continue;
      }
      if (after === "support" || after === "formation" || after === "battle" || after === "settle")
        return after;
      continue;
    }
    if (dismissNavDialogs(ctx)) {
      unknownTicks = 0;
      continue;
    }
    const back = findBack2(ctx);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(700);
      unknownTicks = 0;
      continue;
    }
    unknownTicks += 1;
    if (unknownTicks > 30) {
      throw new Error("当前界面无法识别，未能进入强化任务列表（fail-closed 保留现场）");
    }
    ctx.sleep(400);
  }
  throw new Error("进入强化任务列表超时");
}
async function runBattleAndSettle(ctx, opts, questTitle) {
  const args = buildBattleArgs(opts, questTitle);
  ctx.log("info", "调用 Zig 编队战斗" + (questTitle ? "：" + questTitle : ""));
  ctx.runNative("fgo.quest-battle", JSON.stringify(args));
  ctx.log("info", "Zig 战斗结束，TS 接管战后结算");
  await settleUntilList(ctx, Math.max(90000, opts.settleMs + 30000));
}
var flow_default = {
  async run(ctx) {
    const opts = readOpts(ctx);
    ctx.log("info", "强化任务（TS）启动 runId=" + ctx.runId + " limit=" + opts.maxChallenges + " strategy=" + opts.strategy + " profile=" + opts.battleProfile);
    let completed = 0;
    const limitReached = () => opts.maxChallenges > 0 && completed >= opts.maxChallenges;
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    let screen = detectScreen(ctx);
    ctx.log("info", "启动画面识别: " + screen);
    if (screen === "support" || screen === "formation" || screen === "battle") {
      ctx.log("info", "检测到已选强化任务，接管当前关卡编队战斗");
      await runBattleAndSettle(ctx, opts, "");
      completed += 1;
      ctx.log("info", "已接管并完成 1 个小关");
    } else if (screen === "settle") {
      ctx.log("info", "检测到强化任务结算界面，接管结算");
      await settleUntilList(ctx, Math.max(90000, opts.settleMs + 30000));
      completed += 1;
      ctx.log("info", "已接管结算并计 1 个小关");
    }
    if (!limitReached()) {
      const reached = await ensureRankupList(ctx);
      if (reached === "support" || reached === "formation" || reached === "battle") {
        ctx.log("info", "导航期间进入已选关卡，接管当前关卡");
        await runBattleAndSettle(ctx, opts, "");
        completed += 1;
      } else if (reached === "settle") {
        await settleUntilList(ctx, Math.max(90000, opts.settleMs + 30000));
        completed += 1;
      }
    }
    if (!limitReached()) {
      ensureTop(ctx);
      ctx.log("info", "开始扫描强化任务列表");
      let stableKey = "";
      let stableCount = 0;
      let clickedInPass = false;
      let stalledSwipes = 0;
      let pendingLayout = null;
      while (!ctx.cancelled() && !limitReached()) {
        ctx.refresh();
        if (!isListPage(ctx)) {
          if (dismissNavDialogs(ctx)) {
            stableKey = "";
            stableCount = 0;
            pendingLayout = null;
            continue;
          }
          const s = detectScreen(ctx);
          if (s === "support" || s === "formation" || s === "battle") {
            ctx.log("warn", "列表循环中意外进入关卡画面，接管当前关卡");
            await runBattleAndSettle(ctx, opts, "");
            completed += 1;
            clickedInPass = true;
            stableKey = "";
            stableCount = 0;
            stalledSwipes = 0;
            pendingLayout = null;
            if (!limitReached())
              ensureTop(ctx);
            continue;
          }
          ctx.fail("当前已离开强化任务列表，无法继续选关（fail-closed 保留现场）");
        }
        const scan = scanList(ctx);
        if (pendingLayout !== null) {
          if (sameLayout(pendingLayout, scan.layout))
            stalledSwipes += 1;
          else
            stalledSwipes = 0;
          pendingLayout = null;
          if (stalledSwipes >= 2) {
            if (clickedInPass) {
              ctx.log("info", "列表已到底，回顶复扫确认是否还有未打满进度的强化任务");
              ensureTop(ctx);
              clickedInPass = false;
              stalledSwipes = 0;
              stableKey = "";
              stableCount = 0;
              continue;
            }
            ctx.log("info", "已扫描强化任务列表，没有仍有未完成进度的可挑战关卡");
            break;
          }
        }
        const rows = scan.rows;
        if (rows.length > 0) {
          const key = rowKey(rows);
          if (key === stableKey)
            stableCount += 1;
          else {
            stableKey = key;
            stableCount = 1;
          }
          if (stableCount < 2) {
            ctx.sleep(220);
            continue;
          }
          const row = rows[0];
          const questName = readQuestName(ctx, row);
          ctx.log("info", "选择强化任务 #" + (completed + 1) + "：" + (questName || "(名称未识别)") + " anchor=(" + row.anchor.x + "," + row.anchor.y + ") 整卡亮度=" + row.bodyLuma.toFixed(0) + "/" + row.bodyVal.toFixed(0) + " 进度饱和度=" + row.progressSat.toFixed(0));
          ctx.tapHit(row.anchor);
          const next = await waitDeparture(ctx, Math.min(opts.timeoutMs, 45000));
          ctx.log("info", "已进入关卡准备阶段: " + next);
          if (next === "settle") {
            await settleUntilList(ctx, Math.max(90000, opts.settleMs + 30000));
          } else {
            await runBattleAndSettle(ctx, opts, questName);
          }
          completed += 1;
          clickedInPass = true;
          stalledSwipes = 0;
          stableKey = "";
          stableCount = 0;
          pendingLayout = null;
          ctx.log("info", "已完成 " + completed + " 个小关" + (opts.maxChallenges > 0 ? "/" + opts.maxChallenges : "") + "，已回到强化任务列表");
          if (!limitReached())
            ensureTop(ctx);
          continue;
        }
        stableKey = "";
        stableCount = 0;
        pendingLayout = scan.layout;
        swipeListDown(ctx);
        ctx.sleep(500);
      }
    }
    if (ctx.cancelled()) {
      ctx.log("warn", "强化任务流程已取消");
      return;
    }
    ctx.log("info", "强化任务（TS）结束：完成 " + completed + " 个小关" + (opts.maxChallenges > 0 && completed >= opts.maxChallenges ? "（达到次数上限）" : ""));
  }
};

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
