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

// games/fgo/flows/grand_duel/flow.ts
var exports_flow = {};
__export(exports_flow, {
  default: () => flow_default
});
module.exports = __toCommonJS(exports_flow);

// games/fgo/flows/_shared/list_nav.ts
function swipePoints(ctx, a, b, ms, holdMs) {
  if (holdMs !== undefined) {
    ctx.swipe(a.x / 1280, a.y / 720, b.x / 1280, b.y / 720, ms, holdMs);
  } else {
    ctx.swipe(a.x / 1280, a.y / 720, b.x / 1280, b.y / 720, ms);
  }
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
function dismissSafePopups(ctx, opts) {
  const maxSteps = opts?.maxSteps ?? 6;
  const allowConfirmYes = opts?.allowConfirmYes ?? true;
  const includeTopRight = opts?.includeTopRight ?? true;
  let acted = false;
  for (let i = 0;i < maxSteps; i++) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    if (opts?.checkDanger) {
      const danger = opts.checkDanger(ctx);
      if (danger) {
        ctx.log("warn", "检测到危险弹窗（" + danger + "），拒绝按普通弹窗关闭");
        return acted;
      }
    }
    if (opts?.beforeClose && opts.beforeClose(ctx)) {
      acted = true;
      continue;
    }
    if (allowConfirmYes && tapConfirmYes(ctx)) {
      ctx.sleep(420);
      acted = true;
      continue;
    }
    const close = findCenterClose(ctx, { includeContinueClose: true });
    if (close) {
      ctx.tapHit(close);
      ctx.sleep(350);
      acted = true;
      continue;
    }
    if (includeTopRight) {
      const top = findTopRightClose(ctx);
      if (top) {
        ctx.tapHit(top);
        ctx.sleep(350);
        acted = true;
        continue;
      }
    }
    break;
  }
  return acted;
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
function isScrollbarAtBottom(ctx, opts) {
  const o = resolve(opts);
  return ctx.match(FGO_SCROLLBAR_BOTTOM_TEMPLATE, o.threshold, o.bottomTipRoi) !== null;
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
function returnToMain(ctx, opts) {
  const maxSteps = opts?.maxSteps ?? 4;
  const stepSleepMs = opts?.stepSleepMs ?? 1200;
  const checkManageRoom = opts?.includeManageRoom === true;
  const doRefresh = opts?.refresh ?? (() => {
    try {
      ctx.refresh();
      return true;
    } catch (_e) {
      return false;
    }
  });
  const isAtMain = () => {
    if (!isMainInterface(ctx))
      return false;
    if (checkManageRoom && ctx.match("popup/manage_room_text", SCREEN_TH.manageRoom, SCREEN_ROI.backBtn) !== null) {
      return false;
    }
    return true;
  };
  const waitMain = (ms) => {
    const end = Date.now() + ms;
    for (;; ) {
      if (ctx.cancelled())
        return false;
      if (!doRefresh())
        return false;
      if (isAtMain())
        return true;
      if (Date.now() >= end)
        return false;
      ctx.sleep(350);
    }
  };
  if (!doRefresh())
    return false;
  if (isAtMain())
    return true;
  for (let i = 0;i < maxSteps; i++) {
    if (ctx.cancelled())
      return false;
    const back = findBack(ctx, {
      includeSupportBack: opts?.includeSupportBack,
      includeManageRoom: checkManageRoom,
      includeDetailClose: opts?.includeDetailClose,
      backThreshold: SCREEN_TH.backExclude
    });
    if (!back) {
      if (waitMain(3000))
        return true;
      if (ctx.cancelled())
        return false;
      continue;
    }
    ctx.tapHit(back);
    ctx.sleep(stepSleepMs);
    if (waitMain(6000))
      return true;
  }
  return isAtMain();
}
function isNetworkError(ctx, opts) {
  const name = opts?.template ?? "networkerror";
  const th = opts?.threshold ?? SCREEN_TH.networkError;
  const roi = opts?.roi ?? SCREEN_ROI.networkError;
  return ctx.match(name, th, roi) !== null;
}
function handleNetworkError(ctx, opts) {
  if (!isNetworkError(ctx, opts))
    return false;
  ctx.tapRoi(opts?.okRoi ?? SCREEN_ROI.networkOkCenter);
  ctx.sleep(opts?.waitMs ?? 2000);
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
    const lootMatched = ctx.match("settle/loot_title", SETTLE_TH.loot, SETTLE_ROI.lootTitle) !== null;
    if (lootMatched || !opts.isNonSettlePage(ctx)) {
      if (tapMatch(ctx, "settle/next_step_text", SETTLE_TH.settleHint, SETTLE_ROI.nextStep) || tapMatch(ctx, "settle/next_step_text2", SETTLE_TH.settleHint, SETTLE_ROI.nextStep) || lootMatched && tapMatch(ctx, "settle/next_step", SETTLE_TH.nextStep, SETTLE_ROI.nextStep)) {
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

// games/fgo/flows/_shared/list_scale.ts
var ZOOM_ROI = { x: 2, y: 598, w: 110, h: 122 };
var TH = 0.14;
var SCALES = [
  ["finest", "inventory/icon_scale_small"],
  ["dense", "bond_fill/icon_scale_dense"],
  ["large", "bond_fill/icon_scale_large"]
];
function detectScaleHit(ctx) {
  let best = null;
  let scale = "unknown";
  for (const [s, name] of SCALES) {
    const h = ctx.match(name, TH, ZOOM_ROI);
    if (h && (best === null || h.score < best.score)) {
      best = h;
      scale = s;
    }
  }
  return { scale, hit: best };
}
function ensureFinestList(ctx) {
  let unknown = 0;
  for (let i = 0;i < 6; i++) {
    if (ctx.cancelled())
      return false;
    ctx.refresh();
    const d = detectScaleHit(ctx);
    if (d.scale === "finest")
      return true;
    if (d.scale !== "unknown" && d.hit) {
      unknown = 0;
      ctx.log("debug", "列表缩放按钮命中 " + d.scale + "，切换最大密度");
      ctx.tapHit(d.hit);
      ctx.sleep(900);
      continue;
    }
    unknown++;
    if (unknown >= 2) {
      ctx.log("warn", "列表图标缩放按钮三档模板均未命中，保持当前布局（fail-closed）");
      return false;
    }
    ctx.sleep(500);
  }
  ctx.refresh();
  return detectScaleHit(ctx).scale === "finest";
}

// games/fgo/flows/_shared/formation.ts
var FORMATION_ROI = {
  confirmBtn: { x: 160, y: 640, w: 125, h: 75 },
  decideBtn: { x: 1070, y: 620, w: 200, h: 95 },
  teamIndex: { x: 452, y: 34, w: 376, h: 28 },
  cancelRestore: { x: 680, y: 580, w: 340, h: 120 },
  equipConfirm: { x: 1020, y: 250, w: 230, h: 110 },
  unequip: { x: 30, y: 350, w: 1220, h: 365 },
  cost: { x: 915, y: 671, w: 154, h: 43 },
  filterToggle: { x: 972, y: 122, w: 19, h: 10 },
  filterPanelTop: { x: 1135, y: 99, w: 1, h: 1 },
  back: { x: 0, y: 0, w: 300, h: 140 },
  autoFormation: { x: 0, y: 400, w: 720, h: 320 }
};
var SERVANT_SLOTS = [
  { x: 41, y: 160, w: 187, h: 276 },
  { x: 241, y: 160, w: 187, h: 276 },
  { x: 440, y: 160, w: 187, h: 276 },
  { x: 654, y: 160, w: 187, h: 276 },
  { x: 854, y: 160, w: 187, h: 276 },
  { x: 1055, y: 160, w: 188, h: 276 }
];
var EQUIP_SLOTS = [
  { x: 41, y: 436, w: 187, h: 120 },
  { x: 241, y: 436, w: 187, h: 120 },
  { x: 440, y: 436, w: 187, h: 120 },
  { x: 654, y: 436, w: 187, h: 120 },
  { x: 854, y: 436, w: 187, h: 120 },
  { x: 1055, y: 436, w: 188, h: 120 }
];
var BTN_TH = 0.06;
var FILTER_TH = 0.14;
var SMART_SLOT = 10;
function tapHit(ctx, name, roi, th = BTN_TH) {
  const h = ctx.match(name, th, roi);
  if (!h)
    return false;
  ctx.tapHit(h);
  return true;
}
function onFormationConfirmPage(ctx) {
  return ctx.match("bond_fill/config_change", BTN_TH, FORMATION_ROI.confirmBtn) !== null;
}
function onFormationEditPage(ctx) {
  if (onFormationConfirmPage(ctx))
    return false;
  return ctx.match("bond_fill/formation_confirm", BTN_TH, FORMATION_ROI.decideBtn) !== null;
}
function getGameTeamIndex(ctx) {
  const hit = ctx.match("teamindex", 0.05, FORMATION_ROI.teamIndex);
  if (!hit)
    return null;
  return Math.trunc((hit.x - 452) / 25);
}
function teamTabRect(index) {
  const cx = 465 + 25 * Math.min(14, Math.max(0, index));
  return { x: cx - 6, y: 40, w: 12, h: 20 };
}
function switchGameTeamTab(ctx, slot) {
  const cur = getGameTeamIndex(ctx);
  if (cur !== null && cur + 1 === slot)
    return true;
  if (cur === null && !onFormationConfirmPage(ctx) && !onFormationEditPage(ctx))
    return false;
  ctx.tapRoi(teamTabRect(slot - 1));
  for (let i = 0;i < 8 && !ctx.cancelled(); i++) {
    ctx.sleep(220);
    ctx.refresh();
    const now = getGameTeamIndex(ctx);
    if (now !== null && now + 1 === slot) {
      ctx.sleep(900);
      ctx.refresh();
      const confirmed = getGameTeamIndex(ctx);
      if (confirmed !== null && confirmed + 1 === slot)
        return true;
    }
  }
  ctx.log("warn", `formation: 切换游戏编队栏 ${slot} 失败`);
  return false;
}
function parseFormationSlotId(cfg, raw) {
  const t = raw.trim();
  if (!t)
    return null;
  const n = Number.parseInt(t, 10);
  if (Number.isFinite(n) && String(n) === t && n >= 1 && n < SMART_SLOT)
    return n;
  for (const f of cfg.formations) {
    if (f.slot >= 1 && f.slot < SMART_SLOT && f.name && f.name === t)
      return f.slot;
  }
  return null;
}
function parseSupportServantId(raw) {
  const t = raw.trim();
  if (!t)
    return 0;
  const n = Number.parseInt(t, 10);
  if (!Number.isFinite(n) || n <= 0)
    return 0;
  return n;
}
function resolveFormationSupport(ctx, opts) {
  const mode = (opts?.mode ?? "").trim();
  if (!mode || mode === "builtin")
    return null;
  const cfg = loadFormationsConfig(ctx);
  if (!cfg)
    return null;
  const extractFromSlot = (slotNo) => {
    const entry = cfg.formations.find((f) => f.slot === slotNo);
    if (!entry || !Array.isArray(entry.slots))
      return null;
    const sp = entry.slots.find((s) => s && s.support === true);
    if (!sp)
      return null;
    const servantId = parseSupportServantId(sp.servant_id ?? "");
    const equipId = (sp.equip_id ?? "").trim();
    if (servantId <= 0 && !equipId)
      return null;
    return { servantId, equipId };
  };
  if (mode === "smart" || mode === "auto") {
    const smartSpec = extractFromSlot(SMART_SLOT);
    if (smartSpec)
      return smartSpec;
  }
  const targetSlot = parseFormationSlotId(cfg, opts?.formationId ?? "1");
  if (targetSlot === null)
    return null;
  return extractFromSlot(targetSlot);
}
function loadFormationsConfig(ctx) {
  try {
    const raw = ctx.readData("formations.json");
    if (!raw)
      return null;
    const obj = JSON.parse(raw);
    if (!obj || !Array.isArray(obj.formations))
      return null;
    return obj;
  } catch {
    return null;
  }
}
function loadOwnedIds(ctx, file, field) {
  try {
    const raw = ctx.readData(file);
    if (!raw)
      return null;
    const obj = JSON.parse(raw);
    if (!obj || obj.scan_complete !== true)
      return null;
    const arr = obj[field];
    if (!Array.isArray(arr))
      return null;
    const set = new Set;
    for (const item of arr) {
      if (item && typeof item === "object" && typeof item.id === "string") {
        set.add(item.id);
      }
    }
    return set;
  } catch {
    return null;
  }
}
function readCost(ctx) {
  const m = ctx.ocr(FORMATION_ROI.cost).replace(/,/g, "").match(/(\d+)\s*\/\s*(\d+)/);
  if (!m)
    return null;
  const used = Number.parseInt(m[1], 10);
  const max = Number.parseInt(m[2], 10);
  if (!Number.isFinite(used) || !Number.isFinite(max) || max <= 0 || used > max)
    return null;
  return { used, max };
}
function abortEditSafely(ctx) {
  ctx.log("warn", "formation: 放弃编队变更（未提交）");
  for (let i = 0;i < 4 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (onFormationConfirmPage(ctx))
      return;
    if (tapHit(ctx, "bond_fill/cancel_restore_confirm", FORMATION_ROI.cancelRestore, BTN_TH)) {
      ctx.sleep(1000);
      continue;
    }
    if (tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH)) {
      ctx.sleep(800);
      continue;
    }
    ctx.sleep(500);
  }
}
function detectSupportSlotIndex(ctx) {
  let bestIdx = null;
  let bestScore = 1;
  for (let i = 0;i < SERVANT_SLOTS.length; i++) {
    const h = ctx.match("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i]);
    if (h && h.score < bestScore) {
      bestScore = h.score;
      bestIdx = i;
    }
  }
  if (bestIdx !== null && bestScore <= 0.05)
    return bestIdx;
  for (let i = 0;i < SERVANT_SLOTS.length; i++) {
    const s = SERVANT_SLOTS[i];
    const roi = { x: s.x, y: s.y + 110, w: s.w, h: 70 };
    if (ctx.match("formation/support_slot_text", 0.1, roi) !== null || ctx.match("battle/slot_select_text", 0.08, roi) !== null) {
      return i;
    }
  }
  return null;
}
function chooseServantInList(ctx, servantId, maxSwipes = 18) {
  if (!ensureFinestList(ctx))
    return false;
  scrollToTop(ctx, { maxDrags: 4 });
  for (let s = 0;s <= maxSwipes && !ctx.cancelled(); s++) {
    const loc = ctx.callNative("fgo.servant-locate", JSON.stringify({ servant_id: servantId, layout: "formation" }));
    if (loc && loc.found && typeof loc.hitId === "number") {
      ctx.tapHit({ id: loc.hitId });
      ctx.sleep(900);
      return true;
    }
    ctx.swipe(600 / 1280, 560 / 720, 600 / 1280, 240 / 720, 400, 120);
    ctx.sleep(500);
  }
  return false;
}
function chooseEquipInList(ctx, equipId, maxSwipes = 20) {
  if (!ensureFinestList(ctx))
    return false;
  scrollToTop(ctx, { maxDrags: 4 });
  for (let s = 0;s <= maxSwipes && !ctx.cancelled(); s++) {
    const loc = ctx.callNative("fgo.equip-locate", JSON.stringify({ equip_id: equipId, threshold: 0.82 }));
    if (loc && loc.found && typeof loc.hitId === "number") {
      ctx.tapHit({ id: loc.hitId });
      ctx.sleep(800);
      return true;
    }
    ctx.swipe(600 / 1280, 640 / 720, 600 / 1280, 400 / 720, 300, 120);
    ctx.sleep(500);
  }
  return false;
}
function clearEquipSlot(ctx, slot) {
  ctx.tapRoi(slot);
  ctx.sleep(900);
  ctx.refresh();
  if (onFormationEditPage(ctx))
    return true;
  if (!tapHit(ctx, "bond_fill/unequip", FORMATION_ROI.unequip, 0.22)) {
    tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH);
    return false;
  }
  ctx.sleep(500);
  ctx.refresh();
  if (onFormationEditPage(ctx))
    return true;
  tapHit(ctx, "bond_fill/equip_confirm", FORMATION_ROI.equipConfirm, BTN_TH);
  for (let i = 0;i < 8 && !ctx.cancelled(); i++) {
    ctx.sleep(300);
    ctx.refresh();
    if (onFormationEditPage(ctx))
      return true;
  }
  return false;
}
function applyLineup(ctx, gameSlot, lineup) {
  ctx.refresh();
  if (!onFormationConfirmPage(ctx) && !onFormationEditPage(ctx))
    return false;
  if (!switchGameTeamTab(ctx, gameSlot))
    return false;
  if (onFormationConfirmPage(ctx)) {
    if (!tapHit(ctx, "bond_fill/config_change", FORMATION_ROI.confirmBtn, BTN_TH))
      return false;
    ctx.sleep(900);
    ctx.refresh();
  }
  if (!onFormationEditPage(ctx))
    return false;
  const cur = ctx.callNative("fgo.formation-read-slots", JSON.stringify({ reuse_frame: true, include_equips: true }));
  const supportIdx = detectSupportSlotIndex(ctx);
  for (let i = 0;i < SERVANT_SLOTS.length && i < lineup.slots.length && !ctx.cancelled(); i++) {
    const want = lineup.slots[i];
    if (want.support || supportIdx === i)
      continue;
    const haveServant = cur?.ok ? cur.slots?.[i]?.servant_id ?? "" : "";
    if (want.servant_id && want.servant_id !== haveServant) {
      ctx.tapRoi(SERVANT_SLOTS[i]);
      ctx.sleep(900);
      if (!chooseServantInList(ctx, want.servant_id)) {
        abortEditSafely(ctx);
        return false;
      }
      ctx.refresh();
      if (!onFormationEditPage(ctx))
        tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH);
      ctx.sleep(700);
    }
    const haveEquip = cur?.ok ? cur.slots?.[i]?.equip_id ?? "" : "";
    const haveEquipEmpty = cur?.ok ? cur.slots?.[i]?.equip_empty ?? false : false;
    if (want.equip_id && want.equip_id !== haveEquip) {
      if (!haveEquipEmpty && haveEquip)
        clearEquipSlot(ctx, EQUIP_SLOTS[i]);
      ctx.tapRoi(EQUIP_SLOTS[i]);
      ctx.sleep(900);
      if (!chooseEquipInList(ctx, want.equip_id)) {
        ctx.log("warn", `formation: 槽位 ${i + 1} 礼装 ${want.equip_id} 未找到，保留原状`);
      }
      ctx.refresh();
      if (!onFormationEditPage(ctx))
        tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH);
      ctx.sleep(700);
    }
  }
  ctx.refresh();
  const cost = readCost(ctx);
  if (!cost || cost.used > cost.max) {
    ctx.log("error", "formation: 最终 COST 读取失败或超限，放弃提交");
    abortEditSafely(ctx);
    return false;
  }
  if (!tapHit(ctx, "bond_fill/formation_confirm", FORMATION_ROI.decideBtn, BTN_TH)) {
    abortEditSafely(ctx);
    return false;
  }
  ctx.sleep(900);
  return true;
}
function useBuiltinAutoFormation(ctx) {
  if (!switchGameTeamTab(ctx, SMART_SLOT))
    return false;
  ctx.refresh();
  if (onFormationConfirmPage(ctx)) {
    if (!tapHit(ctx, "bond_fill/config_change", FORMATION_ROI.confirmBtn, BTN_TH))
      return false;
    ctx.sleep(900);
    ctx.refresh();
  }
  if (!onFormationEditPage(ctx))
    return false;
  if (!tapHit(ctx, "formation/auto_formation", FORMATION_ROI.autoFormation, FILTER_TH)) {
    abortEditSafely(ctx);
    return false;
  }
  ctx.sleep(700);
  ctx.refresh();
  tapHit(ctx, "bond_fill/equip_confirm", FORMATION_ROI.equipConfirm, BTN_TH);
  ctx.sleep(900);
  ctx.refresh();
  if (!tapHit(ctx, "bond_fill/formation_confirm", FORMATION_ROI.decideBtn, BTN_TH)) {
    abortEditSafely(ctx);
    return false;
  }
  ctx.sleep(900);
  return true;
}
function cacheCurrentFormationProfile(ctx, reuseFrame = true, meta) {
  try {
    const payload = { reuse_frame: reuseFrame };
    if (meta?.formationSlot && meta.formationSlot > 0)
      payload.formation_slot = meta.formationSlot;
    if (meta?.expectedMysticCodeId && meta.expectedMysticCodeId >= 0) {
      payload.expected_mystic_code_id = meta.expectedMysticCodeId;
    }
    ctx.callNative("fgo.formation-cache", JSON.stringify(payload));
  } catch {}
}
function tryEnsureMysticCode(ctx, mysticCodeId) {
  const id = Number(mysticCodeId ?? 0);
  if (!Number.isFinite(id) || id <= 0)
    return;
  try {
    const res = ctx.callNative("fgo.mystic-code-ensure", JSON.stringify({ id: Math.trunc(id) }));
    if (res && res.ok === false) {
      ctx.log("warn", `formation: 御主服装(${id})未能自动切换，将按实际穿戴自适应战斗`);
    }
  } catch {
    ctx.log("warn", `formation: 调用御主服装自动切换失败(${id})，继续执行`);
  }
}
function prepareFormation(ctx, opts) {
  const mode = (opts?.mode ?? "").trim();
  if (opts?.skipWrite || !mode) {
    cacheCurrentFormationProfile(ctx, true);
    return true;
  }
  const cfg = loadFormationsConfig(ctx);
  if (mode === "builtin") {
    const ok = useBuiltinAutoFormation(ctx);
    if (ok)
      cacheCurrentFormationProfile(ctx, false);
    return ok;
  }
  if (mode === "specified") {
    if (!cfg) {
      ctx.log("error", "formation: 未找到 formations.json，无法应用指定编队");
      return false;
    }
    const slot = parseFormationSlotId(cfg, opts?.formationId ?? "1");
    if (slot === null) {
      ctx.log("error", `formation: 无效的指定编队 ${opts?.formationId ?? ""}`);
      return false;
    }
    const entry = cfg.formations.find((f) => f.slot === slot);
    const hasConfiguredServant = Boolean(entry?.slots?.some((s) => !s.support && Boolean((s.servant_id ?? "").trim())));
    const ok = entry && hasConfiguredServant ? applyLineup(ctx, slot, entry) : switchGameTeamTab(ctx, slot);
    if (!ok)
      return false;
    tryEnsureMysticCode(ctx, entry?.mystic_code_id);
    cacheCurrentFormationProfile(ctx, false, {
      formationSlot: slot,
      expectedMysticCodeId: Number(entry?.mystic_code_id ?? 0)
    });
    return true;
  }
  if (mode === "smart" && opts?.recommendedServants && opts.recommendedServants.length > 0) {
    const ownedS = loadOwnedIds(ctx, "servant_inventory.json", "servants");
    const ownedE = loadOwnedIds(ctx, "servant_inventory_equips.json", "equips");
    const allOwned = ownedS ? opts.recommendedServants.every((id) => !id || ownedS.has(id)) : false;
    if (allOwned) {
      const slots = [];
      let ri = 0;
      for (let i = 0;i < 6; i++) {
        if (i === 2) {
          slots.push({ servant_id: "", equip_id: "", support: true });
          continue;
        }
        const sid = opts.recommendedServants[ri] ?? "";
        const eidRaw = opts.recommendedEquips?.[ri] ?? "";
        const eid = eidRaw && (!ownedE || ownedE.has(eidRaw)) ? eidRaw : "";
        slots.push({ servant_id: sid, equip_id: eid, support: false });
        ri++;
      }
      if (applyLineup(ctx, SMART_SLOT, { slot: SMART_SLOT, name: "smart", slots })) {
        cacheCurrentFormationProfile(ctx, false, { formationSlot: SMART_SLOT });
        return true;
      }
    }
  }
  if (cfg) {
    const fallbackSlot = parseFormationSlotId(cfg, opts?.formationId ?? "1");
    if (fallbackSlot !== null && switchGameTeamTab(ctx, fallbackSlot)) {
      const entry = cfg.formations.find((f) => f.slot === fallbackSlot);
      tryEnsureMysticCode(ctx, entry?.mystic_code_id);
      cacheCurrentFormationProfile(ctx, false, {
        formationSlot: fallbackSlot,
        expectedMysticCodeId: Number(entry?.mystic_code_id ?? 0)
      });
      return true;
    }
  }
  if (opts?.fallbackBuiltin && useBuiltinAutoFormation(ctx)) {
    cacheCurrentFormationProfile(ctx, false);
    return true;
  }
  if (opts?.fallbackAuto) {
    ctx.log("warn", "formation: 当前无可用程序自动编队候选，回退至当前编队");
  }
  cacheCurrentFormationProfile(ctx, false);
  return true;
}

// games/fgo/flows/_shared/quest_prep.ts
var AP_EMPTY_ROI = { x: 522, y: 582, w: 236, h: 70 };
var NO_FRIEND_ROI = { x: 245, y: 362, w: 29, h: 30 };
var SUPPORT_HEADER_ROI = { x: 900, y: 0, w: 380, h: 95 };
var SUPPORT_REFRESH_ROI = { x: 897, y: 111, w: 60, h: 40 };
var START_RECT = { x: 1000, y: 580, w: 280, h: 140 };
var ATTACK_ROI = { x: 1155, y: 635, w: 55, h: 47 };
var APPLE_CONFIRM_ROI = { x: 851, y: 548, w: 80, h: 50 };
var APPLE_BLUE_ROI = { x: 979, y: 478, w: 70, h: 44 };
var APPLE_NONE_ROI = { x: 595, y: 604, w: 90, h: 50 };
var APPLE_PTS = [
  { x: 867, y: 292, w: 80, h: 50 },
  { x: 835, y: 415, w: 80, h: 50 },
  { x: 761, y: 548, w: 80, h: 50 },
  { x: 835, y: 415, w: 80, h: 50 },
  { x: 867, y: 292, w: 80, h: 50 }
];
var TAB_X = [91, 159, 228, 296, 362, 434, 497, 565, 629, 698];
var TAB_Y = 130;
function isSupportPage(ctx) {
  if (isMainInterface(ctx) || onFormationConfirmPage(ctx))
    return false;
  return ctx.match("support/header_select", 0.05, SUPPORT_HEADER_ROI) !== null || ctx.match("support/header_select", 0.05, { x: 0, y: 0, w: 450, h: 120 }) !== null;
}
function isBattlePage(ctx) {
  return ctx.match("attack", 0.05, ATTACK_ROI) !== null;
}
function isApEmptyPopup(ctx) {
  return ctx.match("apempty", 0.08, AP_EMPTY_ROI) !== null;
}
function isNoFriend(ctx) {
  return ctx.match("nofriend", 0.08, NO_FRIEND_ROI) !== null;
}
function eatApple(ctx, appleKind) {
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
function switchSupportTab(ctx, tabIdx) {
  if (tabIdx < 0 || tabIdx >= TAB_X.length)
    return;
  ctx.tapRoi({ x: TAB_X[tabIdx] - 24, y: TAB_Y - 14, w: 48, h: 28 });
  ctx.sleep(450);
  ctx.refresh();
}
function isExactSupportMatch(resp, wantServant, wantEquip) {
  if (!resp.found || typeof resp.hitId !== "number")
    return false;
  if (resp.kind === "npc" || resp.kind === "guest_npc" || resp.kind === "template")
    return true;
  if (resp.kind === "servant_equip")
    return true;
  if (wantServant && !wantEquip && resp.kind === "servant_id")
    return true;
  if (!wantServant && wantEquip && resp.kind === "equip_id")
    return true;
  return false;
}
function supportLocatePayload(opts, effectiveServantId, effectiveEquipId) {
  return JSON.stringify({
    template: opts.supportTemplate || "",
    servant_id: effectiveServantId,
    equip_id: effectiveEquipId,
    force_npc: opts.forceNpc === true,
    reuse_frame: true
  });
}
function manualFallbackRank(resp) {
  if (resp.kind === "servant_equip")
    return 3;
  if (resp.servant_match || resp.kind === "servant_id")
    return 2;
  if (resp.equip_match || resp.kind === "equip_id")
    return 1;
  return 0;
}
function pickSupportOnce(ctx, opts, effectiveServantId, effectiveEquipId) {
  const wantServant = effectiveServantId > 0;
  const wantEquip = effectiveEquipId.length > 0;
  const wantManual = wantServant || wantEquip;
  const payload = supportLocatePayload(opts, effectiveServantId, effectiveEquipId);
  const first = ctx.callNative("fgo.support-locate", payload);
  if (!first)
    return { picked: false, forcedNpc: false };
  if (isExactSupportMatch(first, wantServant, wantEquip)) {
    ctx.log("info", `quest_prep: 助战命中 ${first.kind}${first.name ? ` (${first.name})` : ""}${first.ce_name ? ` + ${first.ce_name}` : ""}`);
    ctx.tapHit({ id: first.hitId });
    ctx.sleep(300);
    return { picked: true, forcedNpc: first.kind === "npc" || first.kind === "guest_npc" };
  }
  if (!first.has_ref)
    return { picked: false, forcedNpc: false };
  const tabs = first.preferred_tabs.length > 0 ? first.preferred_tabs : [first.active_tab ?? 0];
  let bestRank = first.found ? manualFallbackRank(first) : -1;
  let bestScore = first.found ? first.score : -1;
  let bestTab = first.found ? first.active_tab : null;
  let bestHit = first.found ? first.hitId : undefined;
  for (let ti = 0;ti < tabs.length && !ctx.cancelled(); ti++) {
    const tab = tabs[ti];
    if (ti > 0 || tab !== first.active_tab)
      switchSupportTab(ctx, tab);
    const maxSwipes = ti <= 1 ? 1 : 0;
    for (let sw = 0;sw <= maxSwipes && !ctx.cancelled(); sw++) {
      const resp = ctx.callNative("fgo.support-locate", payload);
      if (resp && resp.found && typeof resp.hitId === "number") {
        if (isExactSupportMatch(resp, wantServant, wantEquip)) {
          ctx.log("info", `quest_prep: 助战定向命中 ${resp.kind}${resp.name ? ` (${resp.name})` : ""}${resp.ce_name ? ` + ${resp.ce_name}` : ""}`);
          ctx.tapHit({ id: resp.hitId });
          ctx.sleep(300);
          return { picked: true, forcedNpc: resp.kind === "npc" || resp.kind === "guest_npc" };
        }
        if (!wantManual && resp.score >= 165) {
          ctx.log("info", `quest_prep: 智能助战命中「${resp.name ?? resp.kind}」分=${resp.score}`);
          ctx.tapHit({ id: resp.hitId });
          ctx.sleep(300);
          return { picked: true, forcedNpc: false };
        }
        const rank = manualFallbackRank(resp);
        if (rank > bestRank || rank === bestRank && resp.score > bestScore) {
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
  if (bestTab !== null) {
    switchSupportTab(ctx, bestTab);
    const live = ctx.callNative("fgo.support-locate", payload);
    if (live && live.found && typeof live.hitId === "number") {
      ctx.log("info", `quest_prep: ${wantManual ? "助战降级择优" : "择优助战"}「${live.name ?? live.kind}」${live.ce_name ? ` + ${live.ce_name}` : ""} 分=${live.score}`);
      ctx.tapHit({ id: live.hitId });
      ctx.sleep(300);
      return { picked: true, forcedNpc: live.kind === "npc" || live.kind === "guest_npc" };
    }
  }
  if (typeof bestHit === "number") {
    const fallback = ctx.callNative("fgo.support-locate", JSON.stringify({ reuse_frame: true }));
    if (fallback && fallback.found && typeof fallback.hitId === "number") {
      ctx.tapHit({ id: fallback.hitId });
      ctx.sleep(300);
      return { picked: true, forcedNpc: fallback.kind === "npc" || fallback.kind === "guest_npc" };
    }
  }
  return { picked: false, forcedNpc: false };
}
function runQuestBattleTS(ctx, opts) {
  const timeoutMs = opts.timeoutMs && opts.timeoutMs > 0 ? opts.timeoutMs : 90000;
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
  if (effectiveSupportServantId <= 0 && !effectiveSupportEquipId && !opts.supportTemplate && !opts.forceNpc && opts.formationMode && opts.formationMode !== "builtin") {
    const spec = resolveFormationSupport(ctx, {
      mode: opts.formationMode,
      formationId: opts.formationId
    });
    if (spec) {
      effectiveSupportServantId = spec.servantId;
      effectiveSupportEquipId = spec.equipId;
      ctx.log("info", `quest_prep: 从编队读取助战配置 servant_id=${effectiveSupportServantId} equip_id=${effectiveSupportEquipId || "-"}`);
    }
  }
  const isNonSettle = (c) => isSupportPage(c) || onFormationConfirmPage(c) || isBattlePage(c);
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
        if (sp.forcedNpc)
          forcedNpc = true;
        ctx.sleep(500);
        continue;
      }
      ctx.sleep(300);
      continue;
    }
    if (onFormationConfirmPage(ctx)) {
      if (!formationApplied) {
        const fOpts = {
          mode: opts.formationMode,
          formationId: opts.formationId,
          fallbackAuto: opts.formationFallbackAuto,
          fallbackBuiltin: opts.formationFallbackBuiltin,
          recommendedServants: opts.recommendedServants,
          recommendedEquips: opts.recommendedEquips,
          skipWrite: opts.formationSkip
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
        if (beginTaps >= 15)
          return { outcome: "failed", applesLeft, forcedNpc };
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
  if (ctx.cancelled())
    return { outcome: "cancelled", applesLeft, forcedNpc };
  if (!isBattlePage(ctx)) {
    ctx.log("error", "quest_prep: 等待进入战斗超时，停机保留现场");
    return { outcome: "failed", applesLeft, forcedNpc };
  }
  const battleArgs = {
    strategy: opts.strategy || "auto",
    max_turns: Math.max(0, opts.maxTurn ?? 0),
    profile: opts.battleProfile || "fast",
    skip_story: opts.skipStory !== false,
    forced_npc: forcedNpc
  };
  if (opts.questTitle)
    battleArgs.quest_title = opts.questTitle;
  if (opts.config)
    battleArgs.config = opts.config;
  if (opts.plan)
    battleArgs.plan = opts.plan;
  if (opts.preset)
    battleArgs.preset = opts.preset;
  if (opts.skills)
    battleArgs.skills = opts.skills;
  ctx.runNative("fgo.battle-once", JSON.stringify(battleArgs));
  return { outcome: "won", applesLeft, forcedNpc };
}

// games/fgo/flows/_shared/grand_duel.ts
var GRAND_CLASSES = [
  "saber",
  "archer",
  "lancer",
  "rider",
  "caster",
  "assassin",
  "berserker",
  "ex1",
  "ex2"
];
var GRAND_DIFFICULTIES = ["primary", "secondary", "100***", "100**", "last"];
var GRAND_VARIANTS = ["auto", "water", "wind", "fire", "earth"];
var GRAND_TEMPOS = ["balanced", "speed", "safe"];
var GRAND_DIFFICULTY_PROFILES = {
  primary: {
    tier: "primary",
    label: "首选 · 100★★★（Ⅶ）",
    levelTag: "100★★★",
    romanTag: "Ⅶ",
    ap: 40,
    estimatedBondBase: "~4,748（8加成上限更高）",
    estimatedQpRange: "~340~430 万",
    dropsSummary: "星冠结晶最多（约 44 个/局量级）、金银铜素材与遗灵箱掉率最高",
    whenToPick: "默认首选；只要编队或高配冠位助战能稳定 1~3T 通关就刷这一档"
  },
  secondary: {
    tier: "secondary",
    label: "次选 · 100★★（Ⅵ）",
    levelTag: "100★★",
    romanTag: "Ⅵ",
    ap: 40,
    estimatedBondBase: "略低于 100★★★（仍享冠位 3 礼装位）",
    estimatedQpRange: "略低于 100★★★",
    dropsSummary: "同样掉落星冠结晶与素材，但敌方血量与机制压力显著更低",
    whenToPick: "100★★★ 翻车率偏高，或想用更宽松配置稳定 1~2T 提速时选择"
  }
};
function normalizeGrandDifficulty(diff) {
  if (diff === "secondary" || diff === "100**")
    return "secondary";
  return "primary";
}
var GRAND_TMPL = {
  entry: "grand/entry",
  pageTitle: "grand/page_title",
  classUp: "grand/class_up",
  classDown: "grand/class_down",
  classIcon: (cls) => `grand/class_${cls}`,
  challengeBtn: "grand/challenge_btn",
  lockedBtn: "grand/locked_btn",
  podZeroBanner: "grand/pod_zero_banner",
  diff100_3: "grand/diff_100_3",
  diff100_2: "grand/diff_100_2",
  podCostZero: "grand/pod_cost_zero",
  popupCancel: "grand/popup_cancel",
  popupEnter: "grand/popup_enter",
  ceFullTitle: "grand/ce_full_title",
  podHudIcon: "grand/pod_hud_icon",
  backBtn: "grand/back_btn",
  apSaplingBtn: "tree/sapling_btn",
  apPanelClose: "tree/panel_close",
  popupCancelText: "popup/cancel_text2",
  closeBtn: "enhance/close_btn"
};
var GRAND_ROI = {
  mainRightList: { x: 700, y: 80, w: 560, h: 580 },
  backBtn: { x: 0, y: 0, w: 200, h: 90 },
  pageTitle: { x: 940, y: 0, w: 340, h: 80 },
  classIcon: { x: 30, y: 290, w: 150, h: 140 },
  classArrows: { x: 140, y: 180, w: 160, h: 360 },
  challengeBtn: { x: 900, y: 520, w: 230, h: 100 },
  podZeroBanner: { x: 890, y: 580, w: 240, h: 55 },
  diffCol: { x: 1110, y: 80, w: 100, h: 590 },
  questList: { x: 700, y: 90, w: 560, h: 560 },
  popup: { x: 260, y: 100, w: 760, h: 540 },
  popupTitle: { x: 400, y: 120, w: 480, h: 100 },
  popupEnter: { x: 680, y: 510, w: 320, h: 120 },
  popupCancel: { x: 280, y: 500, w: 340, h: 140 },
  ceClose: { x: 450, y: 480, w: 380, h: 200 },
  apSaplingBtn: { x: 780, y: 570, w: 210, h: 100 },
  apPanelClose: { x: 520, y: 580, w: 240, h: 80 },
  podHud: { x: 300, y: 640, w: 100, h: 65 },
  supportHeader: { x: 900, y: 0, w: 380, h: 95 },
  swipeMainDownFrom: { x: 930, y: 500 },
  swipeMainDownTo: { x: 930, y: 140 },
  swipeQuestDownFrom: { x: 960, y: 520 },
  swipeQuestDownTo: { x: 960, y: 200 },
  swipeQuestUpFrom: { x: 960, y: 200 },
  swipeQuestUpTo: { x: 960, y: 520 }
};
var GRAND_TH = {
  entry: 0.03,
  back: 0.03,
  ui: 0.06,
  diff: 0.08,
  classIcon: 0.03,
  arrow: 0.03,
  podCost: 0.05
};
var VARIANT_CN = {
  water: "水",
  wind: "风",
  fire: "火",
  earth: "土"
};
function isAtSupport(ctx) {
  return ctx.match("support/header_select", 0.05, GRAND_ROI.supportHeader) !== null;
}
function parsePodCount(text) {
  const s = text.replace(/\s+/g, "").replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65296 + 48));
  const slash = s.match(/(\d+)\s*\/\s*9/);
  if (slash) {
    const n = Number.parseInt(slash[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= 9)
      return n;
  }
  const fuzzy = s.match(/^(\d)[\/\\|lI1]9$/);
  if (fuzzy) {
    const n = Number.parseInt(fuzzy[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= 9)
      return n;
  }
  const plain = s.match(/^(\d)$/);
  if (plain) {
    const n = Number.parseInt(plain[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= 9)
      return n;
  }
  return null;
}
function readPodCount(ctx) {
  const icon = ctx.match(GRAND_TMPL.podHudIcon, GRAND_TH.podCost, GRAND_ROI.podHud);
  if (!icon)
    return null;
  const roi = {
    x: Math.min(1260, Math.max(0, icon.x + Math.floor(icon.w / 2) - 1)),
    y: Math.max(0, icon.y - Math.floor(icon.h / 2)),
    w: 48,
    h: 28
  };
  if (roi.x + roi.w > 1280)
    roi.w = 1280 - roi.x;
  if (roi.w <= 10)
    return null;
  const txt = ctx.ocr(roi);
  return parsePodCount(txt);
}
function parsePopupPodCost(ctx) {
  const lines = ctx.ocrLines(GRAND_ROI.popup);
  for (const ln of lines) {
    const s = ln.text.replace(/\s+/g, "").replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65296 + 48));
    const m = s.match(/风暴罐消耗[:：]?(\d)/);
    if (m) {
      if (m[1] === "0")
        return "zero";
      if (m[1] === "1")
        return "one";
    }
  }
  return "unknown";
}
function isCeStorageFull(ctx) {
  return ctx.match(GRAND_TMPL.ceFullTitle, GRAND_TH.ui, GRAND_ROI.popupTitle) !== null;
}
function closeCeFullPopup(ctx) {
  const close = ctx.match(GRAND_TMPL.closeBtn, GRAND_TH.ui, GRAND_ROI.ceClose);
  if (close) {
    ctx.tapHit(close);
    ctx.sleep(600);
  }
}
function isApRecoveryOpen(ctx) {
  return ctx.match(GRAND_TMPL.apSaplingBtn, GRAND_TH.ui, GRAND_ROI.apSaplingBtn) !== null && ctx.match(GRAND_TMPL.apPanelClose, GRAND_TH.ui, GRAND_ROI.apPanelClose) !== null;
}
function closeApRecoveryPopup(ctx) {
  const close = ctx.match(GRAND_TMPL.apPanelClose, GRAND_TH.ui, GRAND_ROI.apPanelClose);
  if (close) {
    ctx.tapHit(close);
    ctx.sleep(600);
  }
}
function closeQuestPopup(ctx) {
  const cancel = ctx.match(GRAND_TMPL.popupCancel, GRAND_TH.ui, GRAND_ROI.popupCancel) || ctx.match(GRAND_TMPL.popupCancelText, 0.12, GRAND_ROI.popupCancel) || ctx.match(GRAND_TMPL.closeBtn, GRAND_TH.ui, GRAND_ROI.ceClose);
  if (cancel) {
    ctx.tapHit(cancel);
    ctx.sleep(500);
  }
}
function isApInsufficientConfirm(ctx) {
  if (ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter) !== null)
    return false;
  const cancel = ctx.match(GRAND_TMPL.popupCancel, GRAND_TH.ui, GRAND_ROI.popupCancel) || ctx.match(GRAND_TMPL.popupCancelText, 0.12, GRAND_ROI.popupCancel);
  if (!cancel)
    return false;
  const text = ctx.ocrLines(GRAND_ROI.popup).map((ln) => ln.text).join("").replace(/\s+/g, "");
  return text.indexOf("AP不足") >= 0 || text.indexOf("无法开始") >= 0 || text.indexOf("行动力不足") >= 0 || text.indexOf("回复AP") >= 0;
}
function returnFromGrandToMain(ctx, maxSteps = 5) {
  for (let i = 0;i < maxSteps && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (isApRecoveryOpen(ctx)) {
      closeApRecoveryPopup(ctx);
      continue;
    }
    if (isApInsufficientConfirm(ctx)) {
      closeQuestPopup(ctx);
      continue;
    }
    if (isCeStorageFull(ctx)) {
      closeCeFullPopup(ctx);
      continue;
    }
    if (ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter) !== null) {
      closeQuestPopup(ctx);
      continue;
    }
    const onGrand = ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null;
    if (!onGrand && isMainInterface(ctx))
      return true;
    const back = ctx.match(GRAND_TMPL.backBtn, GRAND_TH.back, GRAND_ROI.backBtn);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(1100);
      continue;
    }
    return returnToMain(ctx, { maxSteps: 2 });
  }
  ctx.refresh();
  return ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null && isMainInterface(ctx);
}
function isGrandSelectorReady(ctx) {
  if (ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null)
    return false;
  return ctx.match(GRAND_TMPL.challengeBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null || ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null || ctx.match(GRAND_TMPL.classUp, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null || ctx.match(GRAND_TMPL.classDown, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null;
}
function isQuestListReady(ctx) {
  if (ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null)
    return false;
  if (ctx.match(GRAND_TMPL.challengeBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null)
    return false;
  if (ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null)
    return false;
  if (ctx.match(GRAND_TMPL.classUp, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null)
    return false;
  if (ctx.match(GRAND_TMPL.classDown, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null)
    return false;
  return ctx.match(GRAND_TMPL.podHudIcon, GRAND_TH.podCost, GRAND_ROI.podHud) !== null || findScrollbarThumb(ctx) !== null;
}
function findGrandEntryFromMain(ctx) {
  ctx.refresh();
  if (isCeStorageFull(ctx)) {
    closeCeFullPopup(ctx);
    ctx.refresh();
  }
  const onGrandPage = ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null;
  if (onGrandPage && isGrandSelectorReady(ctx)) {
    return { entered: true, podCount: readPodCount(ctx) };
  }
  if (onGrandPage) {
    const back = ctx.match(GRAND_TMPL.backBtn, GRAND_TH.back, GRAND_ROI.backBtn);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(1200);
      ctx.refresh();
      if (isGrandSelectorReady(ctx)) {
        return { entered: true, podCount: readPodCount(ctx) };
      }
    }
    ctx.log("error", "grand_duel: 在冠位页但未回到职阶选择页（fail-closed）");
    return { entered: false, podCount: readPodCount(ctx) };
  }
  if (!isMainInterface(ctx)) {
    dismissSafePopups(ctx, { maxSteps: 3, allowConfirmYes: false });
    if (!returnToMain(ctx, { maxSteps: 4 })) {
      ctx.log("error", "grand_duel: 未能回到主界面（fail-closed）");
      return { entered: false, podCount: null };
    }
  }
  const podCount = readPodCount(ctx);
  scrollToTop(ctx, {
    shouldContinue: () => ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null
  });
  for (let i = 0;i < 10 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    const entry = ctx.match(GRAND_TMPL.entry, GRAND_TH.entry, GRAND_ROI.mainRightList);
    if (entry) {
      ctx.tapHit(entry);
      ctx.sleep(1200);
      for (let w = 0;w < 12 && !ctx.cancelled(); w++) {
        ctx.refresh();
        if (handleNetworkError(ctx))
          continue;
        if (isCeStorageFull(ctx)) {
          closeCeFullPopup(ctx);
          continue;
        }
        if (isGrandSelectorReady(ctx) || isQuestListReady(ctx)) {
          ctx.sleep(1500);
          return { entered: true, podCount };
        }
        ctx.sleep(500);
      }
      ctx.log("warn", "grand_duel: 点击入口后未等到冠位页面就绪（fail-closed）");
      return { entered: false, podCount };
    }
    if (isScrollbarAtBottom(ctx))
      break;
    swipePoints(ctx, GRAND_ROI.swipeMainDownFrom, GRAND_ROI.swipeMainDownTo, 260, 150);
    ctx.sleep(500);
  }
  ctx.log("warn", "grand_duel: 主界面右侧未识别到冠位戴冠战入口（主线未开放或入口被遮挡）");
  return { entered: false, podCount };
}
function selectGrandClass(ctx, target) {
  const tmpl = GRAND_TMPL.classIcon(target);
  ctx.refresh();
  if (ctx.match(tmpl, GRAND_TH.classIcon, GRAND_ROI.classIcon))
    return true;
  for (const dir of ["down", "up"]) {
    const arrowTmpl = dir === "down" ? GRAND_TMPL.classDown : GRAND_TMPL.classUp;
    for (let i = 0;i < 10 && !ctx.cancelled(); i++) {
      ctx.refresh();
      if (ctx.match(tmpl, GRAND_TH.classIcon, GRAND_ROI.classIcon))
        return true;
      const arrow = ctx.match(arrowTmpl, GRAND_TH.arrow, GRAND_ROI.classArrows);
      if (!arrow)
        break;
      ctx.tapHit(arrow);
      ctx.sleep(2200);
    }
  }
  ctx.log("warn", `grand_duel: 未找到职阶 ${target}（${tmpl}）`);
  return false;
}
function inspectCardRow(ctx, diffHit, variant) {
  const cardTop = Math.max(0, diffHit.y - 42);
  const cardRoi = {
    x: 750,
    y: cardTop,
    w: 365,
    h: Math.min(115, 720 - cardTop)
  };
  const lines = ctx.ocrLines(cardRoi);
  const joined = lines.map((l) => l.text.trim()).join(" ");
  const compact = joined.replace(/\s+/g, "");
  if (compact.indexOf("认定战") >= 0 || compact.indexOf("解放战") >= 0) {
    return { ok: false, text: joined, zeroPodCard: false };
  }
  if (variant !== "auto") {
    const token = VARIANT_CN[variant];
    if (compact.indexOf(token) < 0) {
      return { ok: false, text: joined, zeroPodCard: false };
    }
  }
  const zeroRoi = {
    x: 840,
    y: Math.max(0, diffHit.y),
    w: 145,
    h: Math.min(100, 720 - Math.max(0, diffHit.y))
  };
  const zeroPodCard = ctx.match(GRAND_TMPL.podCostZero, GRAND_TH.podCost, zeroRoi) !== null || compact.indexOf("不消耗风暴罐") >= 0;
  return { ok: true, text: joined, zeroPodCard };
}
function openQuestPopup(ctx, difficulty, variant) {
  let tappedChallenge = false;
  let enterStatus = "not_entered";
  for (let attempt = 0;attempt < 6 && !ctx.cancelled(); attempt++) {
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    if (isCeStorageFull(ctx)) {
      closeCeFullPopup(ctx);
      enterStatus = "ce_storage_full";
      break;
    }
    if (isQuestListReady(ctx)) {
      enterStatus = "ready";
      break;
    }
    if (ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn)) {
      ctx.log("warn", "grand_duel: 当前职阶显示「未开放」，安全跳过");
      enterStatus = "class_locked";
      break;
    }
    const challenge = ctx.match(GRAND_TMPL.challengeBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn);
    if (challenge) {
      if (tappedChallenge) {
        ctx.log("info", `grand_duel: 「挑战」尚未进入钻研战列表（可能仍在入场动画），第 ${attempt + 1} 次重试`);
      }
      tappedChallenge = true;
      ctx.tapHit(challenge);
      for (let w = 0;w < 5 && !ctx.cancelled(); w++) {
        ctx.sleep(500);
        ctx.refresh();
        if (isCeStorageFull(ctx)) {
          closeCeFullPopup(ctx);
          enterStatus = "ce_storage_full";
          break;
        }
        if (isQuestListReady(ctx)) {
          enterStatus = "ready";
          break;
        }
      }
      if (enterStatus === "ready" || enterStatus === "ce_storage_full")
        break;
      continue;
    }
    ctx.sleep(500);
  }
  if (enterStatus !== "ready") {
    if (enterStatus === "not_entered") {
      ctx.log("warn", "grand_duel: 未能进入钻研战列表（可能仍在入场动画或未识别到「挑战」按钮）");
      return { ok: false, reason: "challenge_btn_missing" };
    }
    return { ok: false, reason: enterStatus };
  }
  if (tappedChallenge) {
    ctx.sleep(400);
  }
  const tier = normalizeGrandDifficulty(difficulty);
  const profile = GRAND_DIFFICULTY_PROFILES[tier];
  const targetTmpl = tier === "primary" ? GRAND_TMPL.diff100_3 : GRAND_TMPL.diff100_2;
  ctx.log("info", `grand_duel: 目标档位=${profile.label} (AP ${profile.ap}, 羁绊${profile.estimatedBondBase}, QP${profile.estimatedQpRange})`);
  const tryOpenVisible = () => {
    ctx.refresh();
    if (isCeStorageFull(ctx)) {
      closeCeFullPopup(ctx);
      return { ok: false, reason: "ce_storage_full" };
    }
    const hits = ctx.matchAll(targetTmpl, GRAND_TH.diff, GRAND_ROI.diffCol, 8);
    for (const h of hits) {
      const check = inspectCardRow(ctx, h, variant);
      if (!check.ok)
        continue;
      ctx.log("info", `grand_duel: 命中目标钻研战 (${profile.levelTag}) 「${check.text}」`);
      const tapX = Math.max(760, h.x - 210);
      const tapY = Math.max(80, Math.min(680, h.y + 8));
      ctx.tapRoi({ x: tapX - 60, y: tapY - 18, w: 120, h: 36 });
      ctx.sleep(1100);
      ctx.refresh();
      if (isApRecoveryOpen(ctx)) {
        closeApRecoveryPopup(ctx);
        ctx.log("info", "grand_duel: AP 不足弹出「行动力恢复」，已安全关闭（不吃苹果/石头）");
        return { ok: false, reason: "insufficient_ap", cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      if (isApInsufficientConfirm(ctx)) {
        closeQuestPopup(ctx);
        ctx.log("info", "grand_duel: 当前AP不足，已取消出击确认（不吃苹果/石头）");
        return { ok: false, reason: "insufficient_ap", cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      if (isCeStorageFull(ctx)) {
        closeCeFullPopup(ctx);
        return { ok: false, reason: "ce_storage_full", cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      if (ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter) !== null || isAtSupport(ctx)) {
        return { ok: true, cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      return { ok: false, reason: "popup_not_opened", cardText: check.text, zeroPodCard: check.zeroPodCard };
    }
    return null;
  };
  const immediate = tryOpenVisible();
  if (immediate)
    return immediate;
  scrollToTop(ctx, {
    shouldContinue: () => isQuestListReady(ctx)
  });
  let lastFp = "";
  let sameFp = 0;
  for (let step = 0;step < 12 && !ctx.cancelled(); step++) {
    const found = tryOpenVisible();
    if (found)
      return found;
    if (!isQuestListReady(ctx)) {
      ctx.log("warn", "grand_duel: 扫描期间离开钻研战列表，停止下滑");
      break;
    }
    if (isScrollbarAtBottom(ctx)) {
      ctx.log("info", "grand_duel: 滚动条已到底部，停止下滑");
      break;
    }
    const fp = ctx.imageFingerprint(GRAND_ROI.questList);
    if (fp === lastFp) {
      sameFp++;
      if (sameFp >= 2)
        break;
    } else {
      sameFp = 0;
      lastFp = fp;
    }
    swipePoints(ctx, GRAND_ROI.swipeQuestDownFrom, GRAND_ROI.swipeQuestDownTo, 280, 150);
    ctx.sleep(450);
  }
  ctx.log("warn", `grand_duel: 钻研战列表中未找到 ${profile.levelTag}${variant !== "auto" ? `(${VARIANT_CN[variant]})` : ""}`);
  return { ok: false, reason: "difficulty_not_found" };
}
function resolveStrategyQuestTitle(grandClass, difficulty, cardText, variant, tempo = "balanced") {
  const tier = normalizeGrandDifficulty(difficulty);
  let varTag = "";
  if (variant && variant !== "auto") {
    varTag = `-${variant}`;
  } else if (cardText) {
    if (cardText.indexOf("水") >= 0)
      varTag = "-water";
    else if (cardText.indexOf("风") >= 0)
      varTag = "-wind";
    else if (cardText.indexOf("火") >= 0)
      varTag = "-fire";
    else if (cardText.indexOf("土") >= 0 || cardText.indexOf("地") >= 0)
      varTag = "-earth";
  }
  return `冠位戴冠战-${grandClass}${varTag}-${tier}-${tempo}`;
}
function probeGrandDuel(ctx, grandClass, difficulty, variant = "auto") {
  const { entered, podCount: mainPods } = findGrandEntryFromMain(ctx);
  if (!entered) {
    return { ok: false, podCost: "unknown", podCount: mainPods, reason: "entry_missing" };
  }
  if (!selectGrandClass(ctx, grandClass)) {
    return { ok: false, podCost: "unknown", podCount: mainPods, reason: "class_unavailable" };
  }
  if (ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn)) {
    return { ok: false, podCost: "unknown", podCount: mainPods, reason: "class_locked" };
  }
  const pageZero = ctx.match(GRAND_TMPL.podZeroBanner, GRAND_TH.podCost, GRAND_ROI.podZeroBanner) !== null;
  const openRes = openQuestPopup(ctx, difficulty, variant);
  ctx.refresh();
  const listPods = readPodCount(ctx);
  const podCount = listPods ?? mainPods;
  if (!openRes.ok) {
    return {
      ok: false,
      podCost: pageZero || openRes.zeroPodCard ? "zero" : "unknown",
      podCount,
      selectedCardText: openRes.cardText,
      reason: openRes.reason ?? "quest_popup_missing"
    };
  }
  const popupCost = parsePopupPodCost(ctx);
  const podCost = popupCost !== "unknown" ? popupCost : pageZero || openRes.zeroPodCard ? "zero" : "unknown";
  return { ok: true, podCost, podCount, selectedCardText: openRes.cardText };
}
function runGrandDuel(ctx, opts) {
  const variant = opts.variant ?? "auto";
  const tempo = opts.tempo ?? "balanced";
  const tier = normalizeGrandDifficulty(opts.difficulty);
  const profile = GRAND_DIFFICULTY_PROFILES[tier];
  const apPerRun = Math.max(1, opts.estimatedApPerRun ?? profile.ap);
  const maxApBudget = Math.max(0, opts.maxApBudget ?? 0);
  const stopOnDefeat = opts.stopOnDefeat ?? true;
  ctx.log("info", `grand_duel: class=${opts.grandClass} tier=${tier}(${profile.levelTag}) variant=${variant} tempo=${tempo} runs=${opts.runs} policy=${opts.podPolicy} formation=${opts.formationMode || "(keep)"}${opts.formationId ? ":" + opts.formationId : ""}`);
  const probe = opts.preProbed ?? probeGrandDuel(ctx, opts.grandClass, opts.difficulty, variant);
  if (!probe.ok) {
    const isHardBlock = probe.reason === "ce_storage_full";
    ctx.log(isHardBlock ? "error" : "warn", `grand_duel: 探测中止 (${probe.reason ?? "unknown"})`);
    return {
      ok: !isHardBlock,
      outcome: isHardBlock ? "failed" : "unavailable",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount,
      reason: probe.reason
    };
  }
  const questTitle = resolveStrategyQuestTitle(opts.grandClass, opts.difficulty, probe.selectedCardText, variant, tempo);
  ctx.log("info", `grand_duel: 探测完成 strategyKey=${questTitle} podCount=${probe.podCount ?? "未知"} podCost=${probe.podCost}`);
  if (opts.probeOnly) {
    closeQuestPopup(ctx);
    return {
      ok: true,
      outcome: "probed",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount
    };
  }
  if (opts.podPolicy === "zero_only" && probe.podCost !== "zero") {
    ctx.log("info", `grand_duel: 仅免罐期执行，但当前消耗=${probe.podCost}，安全跳过`);
    closeQuestPopup(ctx);
    return {
      ok: true,
      outcome: "skipped_low_pod",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount,
      reason: "not_zero_pod"
    };
  }
  if (opts.podPolicy === "min_pods" && probe.podCost !== "zero") {
    if (probe.podCount === null || probe.podCount < opts.minPods) {
      ctx.log("info", `grand_duel: 当前罐数=${probe.podCount ?? "未知"} < 阈值 ${opts.minPods}，跳过本次清罐`);
      closeQuestPopup(ctx);
      return {
        ok: true,
        outcome: "skipped_low_pod",
        battlesDone: 0,
        estimatedApSpent: 0,
        podCost: probe.podCost,
        podCount: probe.podCount,
        reason: "pod_below_threshold"
      };
    }
  }
  if (maxApBudget > 0 && apPerRun > maxApBudget) {
    ctx.log("info", `grand_duel: 剩余 AP 预算 ${maxApBudget} < 单场 ${apPerRun}，跳过`);
    closeQuestPopup(ctx);
    return {
      ok: true,
      outcome: "skipped_budget",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount,
      reason: "ap_budget_exceeded"
    };
  }
  const maxRuns = opts.runs > 0 ? opts.runs : 50;
  let battlesDone = 0;
  let estimatedApSpent = 0;
  let remainingPods = probe.podCount;
  for (let i = 0;i < maxRuns && !ctx.cancelled(); i++) {
    if (maxApBudget > 0 && estimatedApSpent + apPerRun > maxApBudget) {
      ctx.log("info", `grand_duel: 达到 AP 预算上限 (${estimatedApSpent}/${maxApBudget})，停止`);
      break;
    }
    if (probe.podCost !== "zero" && remainingPods !== null && remainingPods - 1 < opts.reservePods) {
      ctx.log("info", `grand_duel: 达到风暴罐保留底线 (${remainingPods}/${opts.reservePods})，停止`);
      break;
    }
    if (i > 0) {
      const nextOpen = openQuestPopup(ctx, opts.difficulty, variant);
      if (!nextOpen.ok) {
        if (nextOpen.reason === "ce_storage_full") {
          ctx.log("error", "grand_duel: 概念礼装已满，停止连刷");
          return {
            ok: false,
            outcome: "failed",
            battlesDone,
            estimatedApSpent,
            podCost: probe.podCost,
            podCount: remainingPods,
            reason: "ce_storage_full"
          };
        }
        ctx.log("warn", `grand_duel: 再次打开副本弹窗失败 (${nextOpen.reason ?? "unknown"})，结束连刷`);
        break;
      }
      ctx.refresh();
      const curCost = parsePopupPodCost(ctx);
      if (opts.podPolicy === "zero_only" && curCost !== "zero" && !nextOpen.zeroPodCard) {
        ctx.log("info", `grand_duel: 消耗状态变为 ${curCost}，结束免罐连刷`);
        closeQuestPopup(ctx);
        break;
      }
    }
    const enter = ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter);
    if (!enter && !isAtSupport(ctx)) {
      ctx.log("error", "grand_duel: 未识别到「任务开始」按钮或助战界面，fail-closed");
      return {
        ok: false,
        outcome: "failed",
        battlesDone,
        estimatedApSpent,
        podCost: probe.podCost,
        podCount: remainingPods,
        reason: "enter_btn_missing"
      };
    }
    if (enter) {
      ctx.tapHit(enter);
      ctx.sleep(1500);
      ctx.refresh();
      if (isCeStorageFull(ctx)) {
        closeCeFullPopup(ctx);
        ctx.log("error", "grand_duel: 点击任务开始后弹出「概念礼装数已超上限」，停机");
        return {
          ok: false,
          outcome: "failed",
          battlesDone,
          estimatedApSpent,
          podCost: probe.podCost,
          podCount: remainingPods,
          reason: "ce_storage_full"
        };
      }
    }
    try {
      const br = runQuestBattleTS(ctx, {
        questTitle,
        strategy: opts.strategy || "smart",
        battleProfile: tempo === "safe" ? "safe" : "fast",
        maxTurn: opts.maxTurn ?? 40,
        apples: Math.max(0, opts.apples ?? 0),
        appleKind: opts.appleKind ?? 0,
        formationMode: opts.formationMode,
        formationId: opts.formationId,
        plan: opts.plan,
        supportTemplate: opts.supportTemplate
      });
      if (br.outcome !== "won")
        throw new Error(`quest_battle_${br.outcome}`);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      ctx.log("warn", `grand_duel: 第 ${i + 1} 场战斗异常/未通过: ${msg}`);
      if (stopOnDefeat) {
        return {
          ok: true,
          outcome: "failed_battle",
          battlesDone,
          estimatedApSpent,
          podCost: probe.podCost,
          podCount: remainingPods,
          reason: msg
        };
      }
      continue;
    }
    advanceSettlement(ctx, {
      isDonePage: (c) => isMainInterface(c) || c.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null,
      isNonSettlePage: (c) => isMainInterface(c) || isAtSupport(c) || c.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null,
      doneLabel: "冠位戴冠战界面",
      timeoutMs: 90000
    });
    battlesDone++;
    estimatedApSpent += apPerRun;
    if (probe.podCost !== "zero" && remainingPods !== null && remainingPods > 0) {
      remainingPods--;
    }
    ctx.log("info", `grand_duel: 已完成第 ${battlesDone}/${maxRuns} 场（估算已用 ${estimatedApSpent} AP）`);
  }
  return {
    ok: true,
    outcome: "completed",
    battlesDone,
    estimatedApSpent,
    podCost: probe.podCost,
    podCount: remainingPods
  };
}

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
function asNonEmptyStr(v, def) {
  return typeof v === "string" && v !== "" ? v : def;
}
function asEnum(v, allowed, def) {
  if (typeof v === "string" && allowed.indexOf(v) >= 0)
    return v;
  return def;
}

// games/fgo/flows/grand_duel/flow.ts
var flow = {
  run(ctx) {
    const grandClass = asEnum(ctx.options.class, GRAND_CLASSES, "ex2");
    const difficulty = asEnum(ctx.options.difficulty, GRAND_DIFFICULTIES, "primary");
    const variant = asEnum(ctx.options.variant, GRAND_VARIANTS, "auto");
    const tempo = asEnum(ctx.options.tempo, GRAND_TEMPOS, "balanced");
    const podPolicy = asEnum(ctx.options.pod_policy, ["any", "zero_only", "min_pods"], "any");
    const res = runGrandDuel(ctx, {
      grandClass,
      difficulty,
      variant,
      tempo,
      runs: Math.max(0, asInt(ctx.options.runs, 3)),
      podPolicy,
      minPods: Math.max(0, asInt(ctx.options.min_pods, 7)),
      reservePods: Math.max(0, asInt(ctx.options.reserve_pods, 0)),
      probeOnly: asBool(ctx.options.probe_only, false),
      formationMode: asStr(ctx.options.formation_mode, "smart"),
      formationId: asNonEmptyStr(ctx.options.formation_id, "1"),
      strategy: asNonEmptyStr(ctx.options.strategy, "smart"),
      plan: asStr(ctx.options.plan, ""),
      support: asStr(ctx.options.support, ""),
      supportTemplate: asStr(ctx.options.support_template, ""),
      maxTurn: asInt(ctx.options.max_turn, 40),
      apples: Math.max(0, asInt(ctx.options.apples, 0)),
      appleKind: asInt(ctx.options.apple_kind, 2),
      stopOnDefeat: asBool(ctx.options.stop_on_defeat, true)
    });
    if (!res.ok) {
      ctx.fail(`冠位戴冠战失败: ${res.reason ?? res.outcome}`);
    }
    ctx.log("info", `冠位戴冠战结束: outcome=${res.outcome} battles=${res.battlesDone} estAp=${res.estimatedApSpent} podCount=${res.podCount ?? "未知"} podCost=${res.podCost}`);
    returnFromGrandToMain(ctx, 4);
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
