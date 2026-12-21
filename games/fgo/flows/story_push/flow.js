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
var STORY_TMPL = {
  defeated: "defeated",
  battleContinue: "battlecontinue",
  apEmpty: "apempty",
  retreatDecide: "battle/retreat_decide",
  retreatedTitle: "battle/retreated_title",
  skip: "battle/跳过文字",
  skipYes: "story/skip_yes",
  startConfirm: "battle/开始",
  rewardContinue: "story/reward_continue",
  questDoneTitle: "settle/quest_done_title",
  rewardGotTitle: "settle/reward_got_title"
};
var STORY_ROI = {
  defeated: { x: 603, y: 100, w: 87, h: 76 },
  battleContinue: { x: 704, y: 530, w: 272, h: 88 },
  apEmpty: { x: 522, y: 582, w: 236, h: 70 },
  retreatDecide: { x: 700, y: 300, w: 420, h: 130 },
  retreatedTitle: { x: 420, y: 80, w: 450, h: 100 },
  skip: { x: 1148, y: 16, w: 118, h: 48 },
  skipYes: { x: 600, y: 450, w: 300, h: 160 },
  startConfirm: { x: 680, y: 500, w: 300, h: 120 },
  completionTitleLeft: { x: 150, y: 40, w: 450, h: 150 },
  completionTitleRight: { x: 680, y: 40, w: 470, h: 150 },
  rewardContinue: { x: 400, y: 500, w: 500, h: 180 },
  supportHeader: { x: 0, y: 0, w: 450, h: 120 },
  attack: { x: 1155, y: 635, w: 55, h: 47 }
};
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
function hitPoint(h) {
  return { x: h.x - Math.trunc(h.w / 2), y: h.y - Math.trunc(h.h / 2), w: h.w, h: h.h };
}
function observe(ctx, route) {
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
  if (ctx.match(STORY_TMPL.defeated, 0.05, STORY_ROI.defeated) !== null || ctx.match(STORY_TMPL.battleContinue, 0.05, STORY_ROI.battleContinue) !== null || ctx.match(STORY_TMPL.retreatDecide, 0.1, STORY_ROI.retreatDecide) !== null || ctx.match(STORY_TMPL.retreatedTitle, 0.1, STORY_ROI.retreatedTitle) !== null) {
    obs.defeatPrompt = true;
    return obs;
  }
  if (ctx.match(STORY_TMPL.apEmpty, 0.08, STORY_ROI.apEmpty) !== null) {
    obs.screen = "ap_recovery";
    return obs;
  }
  if (ctx.match("support/header_select", 0.08, STORY_ROI.supportHeader) !== null) {
    obs.screen = "support_select";
    return obs;
  }
  if (ctx.match("attack", 0.05, STORY_ROI.attack) !== null) {
    obs.screen = "attack";
    return obs;
  }
  if (route.skipConfirmSent || route.storySkipTapsWithoutConfirm > 0) {
    const yes = ctx.match(STORY_TMPL.skipYes, 0.05, STORY_ROI.skipYes);
    if (yes) {
      obs.screen = "interlude_story";
      obs.storySkipYes = hitPoint(yes);
      return obs;
    }
  }
  const skip = ctx.match(STORY_TMPL.skip, 0.015, STORY_ROI.skip);
  if (skip) {
    obs.screen = "interlude_story";
    obs.storySkip = hitPoint(skip);
    return obs;
  }
  const start = ctx.match(STORY_TMPL.startConfirm, 0.08, STORY_ROI.startConfirm);
  if (start) {
    obs.startConfirm = hitPoint(start);
  }
  const doneTitle = ctx.match(STORY_TMPL.questDoneTitle, 0.02, STORY_ROI.completionTitleLeft) || ctx.match(STORY_TMPL.rewardGotTitle, 0.02, STORY_ROI.completionTitleRight);
  if (doneTitle) {
    obs.screen = "interlude_completion";
    const cont = ctx.match(STORY_TMPL.rewardContinue, 0.05, STORY_ROI.rewardContinue);
    if (cont) {
      obs.completionTap = {
        point: hitPoint(cont),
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
      for (let step = 0;step < 200 && !ctx.cancelled() && !settled; step++) {
        ctx.refresh();
        const obs = observe(ctx, route);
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
            formationFallbackBuiltin: battleArgsBase.formation_fallback_builtin
          });
          if (br.outcome !== "won")
            ctx.fail(`剧情/自由关战前准备或战斗未完成: ${br.outcome}`);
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
