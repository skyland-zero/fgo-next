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

// games/fgo/flows/equip_scan/flow.ts
var exports_flow = {};
__export(exports_flow, {
  run: () => run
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
function clamp(n, min, max) {
  if (n < min)
    return min;
  if (n > max)
    return max;
  return n;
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

// games/fgo/flows/_shared/list_nav.ts
function swipeRect(ctx, roi, fromRatio, toRatio, ms, holdMs = 0) {
  const x = (roi.x + roi.w / 2) / 1280;
  const y1 = (roi.y + roi.h * fromRatio) / 720;
  const y2 = (roi.y + roi.h * toRatio) / 720;
  if (holdMs > 0)
    ctx.swipe(x, y1, x, y2, ms, holdMs);
  else
    ctx.swipe(x, y1, x, y2, ms);
}
function isRegionStill(ctx, snapshotId, roi, maxDiffRatio = 0.01) {
  return ctx.diffRatio(snapshotId, roi) < maxDiffRatio;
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

// games/fgo/flows/_shared/collection_nav.ts
var R = {
  menu: { x: 1089, y: 599, w: 191, h: 86 },
  formation: { x: 185, y: 521, w: 235, h: 178 },
  servantEntry: { x: 640, y: 67, w: 598, h: 526 },
  iconSmall: { x: 2, y: 598, w: 110, h: 122 },
  iconScaleBtn: { x: 19, y: 670, w: 11, h: 10 },
  filterToggle: { x: 972, y: 122, w: 19, h: 10 },
  filterBtnSearch: { x: 800, y: 80, w: 300, h: 110 },
  filterPanelTop: { x: 1135, y: 99, w: 1, h: 1 },
  filterBottomBar: { x: 0, y: 590, w: 1280, h: 100 },
  listResetBtn: { x: 1231, y: 186, w: 21, h: 6 },
  equipTab: { x: 269, y: 118, w: 46, h: 21 },
  equipTabRoi: { x: 202, y: 98, w: 168, h: 61 },
  servantTab: { x: 81, y: 118, w: 46, h: 21 },
  servantTabRoi: { x: 14, y: 98, w: 168, h: 61 },
  closeBtn: { x: 8, y: 8, w: 262, h: 68 },
  listRegion: { x: 70, y: 165, w: 1160, h: 530 }
};
var INV_TAB_COUNT_ROIS = {
  servant: { x: 14, y: 126, w: 168, h: 32 },
  equip: { x: 202, y: 126, w: 168, h: 32 }
};
var TH2 = {
  template: 0.14,
  menu: 0.03,
  formation: 0.05,
  servantEntry: 0.03,
  panelButton: 0.05,
  filterActive: 0.01,
  filterBlue: 0.03
};
function refreshOk(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}
function smallIconsVisible(ctx) {
  return ctx.match("inventory/icon_scale_small", TH2.template, R.iconSmall) !== null;
}
function enterServantList(ctx) {
  const start = Date.now();
  let entered = false;
  while (!ctx.cancelled()) {
    if (Date.now() - start > 20000) {
      ctx.log("error", "进入灵基一览超时（已进入但缩放未确认），保留现场");
      return false;
    }
    if (!refreshOk(ctx))
      return false;
    if (smallIconsVisible(ctx))
      return true;
    if (entered) {
      ctx.tapRoi(R.iconScaleBtn);
      ctx.sleep(1000);
      continue;
    }
    const formHit = ctx.match("inventory/formation", TH2.formation, R.formation);
    if (formHit) {
      ctx.tapHit(formHit);
      ctx.sleep(1000);
      continue;
    }
    const entryHit = ctx.match("inventory/servant_list_entry", TH2.servantEntry, R.servantEntry);
    if (entryHit) {
      ctx.tapHit(entryHit);
      entered = true;
      ctx.sleep(1500);
      continue;
    }
    const menuHit = ctx.match("inventory/menu", TH2.menu, R.menu);
    if (menuHit) {
      ctx.tapHit(menuHit);
      ctx.sleep(1000);
      continue;
    }
    if (isMainInterface(ctx) && !entered) {
      ctx.log("warn", "主界面未识别到 MENU 抽屉，无法进入灵基一览");
      return false;
    }
    if (Date.now() - start > 20000) {
      ctx.log("error", "进入灵基一览超时，保留现场");
      return false;
    }
    ctx.sleep(500);
  }
  return false;
}
function closeServantList(ctx) {
  if (!refreshOk(ctx) || !smallIconsVisible(ctx))
    return false;
  ctx.tapRoi(R.closeBtn);
  ctx.sleep(1200);
  return refreshOk(ctx);
}
function ensureFinestIcons(ctx) {
  if (!refreshOk(ctx))
    return false;
  if (smallIconsVisible(ctx))
    return true;
  if (!ensureFinestList(ctx)) {
    ctx.log("error", "紧密度未能切到最密档（小图标），保留现场");
    return false;
  }
  ctx.refresh();
  return smallIconsVisible(ctx);
}
function equipTabSelected(ctx) {
  const c = ctx.avgColor(R.equipTabRoi);
  ctx.log("debug", "礼装页签均色 r=" + Math.round(c.r) + " g=" + Math.round(c.g) + " b=" + Math.round(c.b));
  return c.r > 140 && c.r - c.b > 35;
}
function switchToEquipPage(ctx) {
  if (!smallIconsVisible(ctx))
    return false;
  for (let i = 0;i < 12; i++) {
    if (ctx.cancelled())
      return false;
    ctx.tapRoi(R.equipTab);
    ctx.sleep(1200);
    if (!refreshOk(ctx))
      return false;
    if (smallIconsVisible(ctx) && equipTabSelected(ctx))
      return true;
  }
  ctx.log("error", "未能切换到礼装仓库页，保留现场");
  return false;
}

// games/fgo/flows/_shared/archive_nav.ts
var R2 = {
  full: { x: 0, y: 0, w: 1280, h: 720 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  formationEntry: { x: 185, y: 521, w: 235, h: 178 },
  entry: { x: 600, y: 300, w: 680, h: 400 },
  title: { x: 900, y: 0, w: 380, h: 100 },
  dirTop: { x: 1050, y: 175, w: 200, h: 120 },
  filterBtn: { x: 800, y: 80, w: 300, h: 110 },
  filterReset: { x: 100, y: 590, w: 320, h: 90 },
  filterDecide: { x: 900, y: 580, w: 350, h: 120 }
};
var TH3 = {
  title: 0.05,
  dirActive: 0.03,
  entry: 0.1,
  menu: 0.05,
  button: 0.14,
  filterBlue: 0.03,
  filterActive: 0.01,
  reset: 0.25,
  decide: 0.02
};
function archiveTitleVisible(ctx) {
  return ctx.match("archive/title", TH3.title, R2.title) !== null;
}
var ok = () => ({ ok: true, reason: "" });
var fail = (reason) => ({ ok: false, reason });
function openArchive(ctx, optsIn) {
  const direction = optsIn?.direction ?? "toHeld";
  const tag = "[" + (optsIn?.label ?? "保管室") + "] ";
  const log = (level, msg) => ctx.log(level, tag + msg);
  const refresh = () => {
    try {
      ctx.refresh();
      return true;
    } catch (e) {
      log("warn", "截图失败");
      return false;
    }
  };
  if (!refresh())
    return fail("截图失败");
  if (!isMainInterface(ctx)) {
    if (!returnToMain(ctx, { maxSteps: 6, stepSleepMs: 1000, refresh })) {
      return fail("未能回到主界面");
    }
  }
  let openedMenu = false;
  for (let i = 0;i < 3 && !openedMenu; i++) {
    const menuHit = ctx.match("menu", TH3.menu, R2.mainMenu) || ctx.match("menu_cn", TH3.menu, R2.mainMenu);
    if (!menuHit) {
      ctx.sleep(500);
      if (!refresh())
        return fail("截图失败");
      continue;
    }
    ctx.tapHit(menuHit);
    ctx.sleep(1200);
    if (!refresh())
      return fail("截图失败");
    openedMenu = ctx.match("inventory/formation", TH3.button, R2.formationEntry) !== null || ctx.match("archive/entry", TH3.entry, R2.entry) !== null;
  }
  if (!openedMenu)
    return fail("主界面菜单未能打开");
  const formHit = ctx.match("inventory/formation", TH3.button);
  if (!formHit)
    return fail("菜单中未找到「编队」入口");
  ctx.tapHit(formHit);
  ctx.sleep(1500);
  if (!refresh())
    return fail("截图失败");
  let entryHit = ctx.match("archive/entry", TH3.entry, R2.entry);
  for (let i = 0;i < 5 && !entryHit; i++) {
    ctx.sleep(600);
    if (!refresh())
      return fail("截图失败");
    entryHit = ctx.match("archive/entry", TH3.entry, R2.entry);
  }
  if (!entryHit)
    return fail("编队菜单未找到「灵基保管室」入口");
  ctx.tapHit(entryHit);
  ctx.sleep(1800);
  let onArchive = false;
  for (let i = 0;i < 8; i++) {
    if (!refresh())
      return fail("截图失败");
    if (ctx.match("archive/title", TH3.title, R2.title) !== null) {
      onArchive = true;
      break;
    }
    ctx.sleep(500);
  }
  if (!onArchive)
    return fail("未进入灵基保管室页面");
  const dirActive = () => ctx.match("archive/dir_active", TH3.dirActive, R2.dirTop) !== null;
  if (direction === "toHeld") {
    for (let i = 0;i < 4; i++) {
      if (!refresh())
        return fail("截图失败");
      if (dirActive())
        break;
      const blue = ctx.match("archive/dir_btn", TH3.button, R2.dirTop);
      if (!blue)
        return fail("未识别到保管室方向切换按钮");
      ctx.tapHit(blue);
      ctx.sleep(900);
    }
    if (!refresh())
      return fail("截图失败");
    if (!dirActive())
      return fail("未能切到「灵基保管室 → 所持栏位」方向");
    log("info", "已切到「灵基保管室 → 所持栏位」方向");
  } else {
    for (let i = 0;i < 4; i++) {
      if (!refresh())
        return fail("截图失败");
      if (!dirActive())
        break;
      const blue = ctx.match("archive/dir_btn", TH3.button, R2.dirTop);
      if (!blue)
        return fail("未识别到保管室方向切换按钮");
      ctx.tapHit(blue);
      ctx.sleep(900);
    }
    if (!refresh())
      return fail("截图失败");
    if (dirActive())
      return fail("未能切到「所持栏位 → 灵基保管室」方向");
    log("info", "已切到「所持栏位 → 灵基保管室」方向");
  }
  return ok();
}

// games/fgo/flows/_shared/collection_filter.ts
var R3 = {
  filterBtnSearch: { x: 800, y: 80, w: 300, h: 110 },
  filterBottomBar: { x: 0, y: 580, w: 1280, h: 120 },
  filterReset: { x: 80, y: 585, w: 340, h: 105 },
  filterDecide: { x: 880, y: 580, w: 380, h: 120 },
  filterInner: { x: 200, y: 120, w: 880, h: 460 },
  servantKindArea: { x: 240, y: 90, w: 820, h: 500 },
  ceKindArea: { x: 250, y: 330, w: 790, h: 210 }
};
var TH4 = {
  filterBtnActive: 0.01,
  filterBtnBlue: 0.03,
  filterBtnLegacy: 0.06,
  decide: 0.02,
  reset: 0.25,
  servantKind: 0.015,
  ceNormal: 0.01,
  ceOther: 0.015
};
var CE_NON_EXP_SPECS = [
  { tpl: "ce_filter/normal", th: TH4.ceNormal, label: "通常" },
  { tpl: "ce_filter/bond", th: TH4.ceOther, label: "牵绊礼装" },
  { tpl: "ce_filter/prism_adv", th: TH4.ceOther, label: "魔力棱镜兑换·进阶关卡礼装" },
  { tpl: "ce_filter/event", th: TH4.ceOther, label: "活动礼装" },
  { tpl: "ce_filter/event_summon", th: TH4.ceOther, label: "活动召唤礼装" },
  { tpl: "ce_filter/event_reward", th: TH4.ceOther, label: "活动报酬礼装" },
  { tpl: "ce_filter/choco", th: TH4.ceOther, label: "巧克力·回礼" }
];
function refreshOk2(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}
function filterModalOpen(ctx) {
  return ctx.match("archive/decide_btn", TH4.decide, R3.filterDecide) !== null;
}
function findFilterButton(ctx) {
  return ctx.match("enhance/filter_btn_active", TH4.filterBtnActive, R3.filterBtnSearch) || ctx.match("inventory/filter_btn_blue", TH4.filterBtnBlue, R3.filterBtnSearch) || ctx.match("enhance/filter_btn", TH4.filterBtnLegacy, R3.filterBtnSearch);
}
function openFilterModal(ctx) {
  if (filterModalOpen(ctx))
    return true;
  for (let i = 0;i < 4; i++) {
    if (!refreshOk2(ctx))
      return false;
    if (filterModalOpen(ctx))
      return true;
    const btn = findFilterButton(ctx);
    if (!btn) {
      ctx.sleep(300);
      continue;
    }
    ctx.tapHit(btn);
    for (let j = 0;j < 8; j++) {
      ctx.sleep(200);
      if (!refreshOk2(ctx))
        return false;
      if (filterModalOpen(ctx))
        return true;
    }
  }
  return false;
}
function resetFilterModal(ctx) {
  for (let i = 0;i < 4; i++) {
    if (!refreshOk2(ctx))
      return false;
    const resetHit = ctx.match("inventory/filter_reset", 0.05, R3.filterReset) || ctx.match("giftbox/初始设定按钮", TH4.reset, R3.filterReset);
    if (!resetHit) {
      ctx.sleep(250);
      continue;
    }
    ctx.tapHit(resetHit);
    ctx.sleep(350);
    return refreshOk2(ctx);
  }
  return false;
}
function confirmFilterModal(ctx) {
  if (!refreshOk2(ctx))
    return false;
  const decideHit = ctx.match("archive/decide_btn", TH4.decide, R3.filterDecide);
  if (!decideHit)
    return false;
  ctx.tapHit(decideHit);
  for (let i = 0;i < 10; i++) {
    ctx.sleep(200);
    if (!refreshOk2(ctx))
      return false;
    if (!filterModalOpen(ctx))
      return true;
  }
  return false;
}
function waitPanelStill(ctx, maxTries = 6) {
  for (let i = 0;i < maxTries; i++) {
    const snap = ctx.snapshot(R3.filterInner);
    ctx.sleep(220);
    if (!refreshOk2(ctx))
      return;
    if (ctx.diffRatio(snap, R3.filterInner) < 0.01)
      return;
  }
}
var FILTER_PANEL_SCROLL_OPTS = {
  trackRoi: { x: 1090, y: 80, w: 100, h: 580 },
  topTipRoi: { x: 1090, y: 95, w: 100, h: 40 },
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 280,
  settleMs: 280
};
function scrollFilterToTop(ctx) {
  if (!refreshOk2(ctx))
    return false;
  if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS))
    return true;
  for (let t = 0;t < 3; t++) {
    if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS))
      return true;
    const r = scrollToTop(ctx, FILTER_PANEL_SCROLL_OPTS);
    if (r === "reached" || r === "left_page")
      return true;
    ctx.sleep(250);
    if (!refreshOk2(ctx))
      return false;
  }
  ctx.log("warn", "筛选面板滚动条回顶未确认，回退少量内容滑动");
  for (let i = 0;i < 4; i++) {
    if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS))
      return true;
    const before = ctx.snapshot(R3.filterInner);
    ctx.swipe(700 / 1280, 190 / 720, 700 / 1280, 520 / 720, 380);
    ctx.sleep(350);
    if (!refreshOk2(ctx))
      return false;
    if (ctx.diffRatio(before, R3.filterInner) < 0.01)
      return true;
  }
  return true;
}
function clickUnselectedButton(ctx, tpl, th, roi, label) {
  if (!refreshOk2(ctx))
    return false;
  const hit = ctx.match(tpl, th, roi);
  if (!hit) {
    ctx.log("error", "[筛选] 未找到未选中按钮: " + label + " (" + tpl + ")");
    return false;
  }
  ctx.tapHit(hit);
  for (let i = 0;i < 6; i++) {
    ctx.sleep(160);
    if (!refreshOk2(ctx))
      return false;
    if (ctx.match(tpl, th, roi) === null)
      return true;
  }
  ctx.log("error", "[筛选] 点击后仍为未选中态: " + label);
  return false;
}
function cancelFilterModal(ctx) {
  if (!refreshOk2(ctx))
    return false;
  const cancelHit = ctx.match("archive/cancel_btn", 0.02, { x: 650, y: 580, w: 350, h: 120 });
  if (!cancelHit)
    return false;
  ctx.tapHit(cancelHit);
  for (let i = 0;i < 8; i++) {
    ctx.sleep(180);
    if (!refreshOk2(ctx))
      return false;
    if (!filterModalOpen(ctx))
      return true;
  }
  return false;
}
function applyEquipKindFilter(ctx, mode, label = "礼装筛选") {
  if (!openFilterModal(ctx))
    return { ok: false, reason: label + ": 筛选面板未打开" };
  if (!resetFilterModal(ctx))
    return { ok: false, reason: label + ": 未找到「回到初始设定」" };
  if (mode === "all") {
    return confirmFilterModal(ctx) ? { ok: true, reason: "" } : { ok: false, reason: label + ": 决定关闭失败" };
  }
  if (!scrollFilterToTop(ctx))
    return { ok: false, reason: label + ": 截图失败" };
  waitPanelStill(ctx, 4);
  if (mode === "exp") {
    if (!clickUnselectedButton(ctx, "ce_filter/exp", TH4.ceOther, R3.ceKindArea, "经验值礼装")) {
      cancelFilterModal(ctx);
      return { ok: false, reason: label + ": 选中经验值礼装失败" };
    }
  } else {
    for (const spec of CE_NON_EXP_SPECS) {
      if (ctx.cancelled()) {
        cancelFilterModal(ctx);
        return { ok: false, reason: "已取消" };
      }
      if (!clickUnselectedButton(ctx, spec.tpl, spec.th, R3.ceKindArea, spec.label)) {
        cancelFilterModal(ctx);
        return { ok: false, reason: label + ": 选中 " + spec.label + " 失败" };
      }
    }
  }
  if (!confirmFilterModal(ctx))
    return { ok: false, reason: label + ": 决定关闭失败" };
  ctx.log("info", "[" + label + "] 已应用礼装种类筛选=" + mode);
  return { ok: true, reason: "" };
}

// games/fgo/flows/_shared/stock_sidebar.ts
function parseFractionPair(text) {
  const m = text.replace(/[,\s\u3000]/g, "").match(/(\d+)\/(\d+)/);
  if (!m)
    return null;
  const count = parseInt(m[1], 10);
  const cap = parseInt(m[2], 10);
  if (!isFinite(count) || !isFinite(cap) || cap <= 0 || count < 0 || count > cap + 500)
    return null;
  return { count, cap };
}

// games/fgo/flows/_shared/collection_count.ts
var ROW_PITCH_PX = 149;
class InstanceCounter {
  seen = new Map;
  byCell = new Map;
  nextSeq = 0;
  prev = null;
  prevOrigins = [];
  cumScroll = 0;
  addedThisFrame = [];
  id;
  pitchPx;
  originAnchor;
  constructor(idKey, pitchPx = ROW_PITCH_PX, originAnchor = false) {
    this.id = idKey;
    this.pitchPx = pitchPx;
    this.originAnchor = originAnchor;
  }
  originShift(prev, cur) {
    if (prev.length < 2 || cur.length < 2)
      return null;
    let bestScore = 0;
    let bestErr = 1e9;
    let bestS = null;
    const minS = -this.pitchPx * 4;
    const maxS = Math.round(this.pitchPx / 2);
    for (let s = minS;s <= maxS; s++) {
      let matches = 0;
      let err = 0;
      for (const c of cur) {
        let nearest = 1e9;
        for (const p of prev) {
          const d = Math.abs(p + s - c);
          if (d < nearest)
            nearest = d;
        }
        if (nearest <= 4) {
          matches++;
          err += nearest;
        }
      }
      if (matches >= 2 && (matches > bestScore || matches === bestScore && err < bestErr)) {
        bestScore = matches;
        bestErr = err;
        bestS = s;
      }
    }
    return bestS;
  }
  estimateShift(prev, cur, prevOrigins, curOrigins) {
    if (cur.length > 0) {
      let stillMatches = 0;
      for (const c of cur) {
        for (const p of prev) {
          if (p.id === c.id && p.col === c.col && Math.abs(p.cy - c.cy) <= 6) {
            stillMatches++;
            break;
          }
        }
      }
      if (stillMatches >= 0.8 * cur.length)
        return 0;
    }
    const dys = [];
    for (const c of cur) {
      for (const p of prev) {
        if (c.id !== p.id || c.col !== p.col)
          continue;
        const dy = c.cy - p.cy;
        if (dy < -20 && dy > -900)
          dys.push(dy);
      }
    }
    if (dys.length > 0) {
      const groups = new Map;
      for (const dy of dys) {
        const rows = Math.round(-dy / this.pitchPx);
        const arr = groups.get(rows);
        if (arr)
          arr.push(dy);
        else
          groups.set(rows, [dy]);
      }
      let maxCount = 0;
      for (const arr of groups.values())
        maxCount = Math.max(maxCount, arr.length);
      let bestRows = 2;
      let bestDist = Infinity;
      let bestCount = -1;
      for (const [rows, arr] of groups) {
        if (arr.length < 0.45 * maxCount)
          continue;
        const dist = Math.abs(rows - 2);
        if (dist < bestDist || dist === bestDist && arr.length > bestCount) {
          bestDist = dist;
          bestCount = arr.length;
          bestRows = rows;
        }
      }
      const arr = (groups.get(bestRows) ?? dys).slice().sort((x, y) => x - y);
      return arr[Math.floor(arr.length / 2)];
    }
    if (prevOrigins.length > 0 && curOrigins.length > 0) {
      if (prevOrigins[0] === curOrigins[0])
        return 0;
      const dPhase = ((prevOrigins[0] - curOrigins[0]) % this.pitchPx + this.pitchPx) % this.pitchPx;
      return -(this.pitchPx + dPhase);
    }
    return -this.pitchPx * 2;
  }
  isSamePage(prev, cur) {
    if (cur.length === 0)
      return false;
    let matches = 0;
    for (const c of cur) {
      for (const p of prev) {
        if (p.id === c.id && p.col === c.col && Math.abs(p.cy - c.cy) <= 12) {
          matches++;
          break;
        }
      }
    }
    return matches >= 0.8 * cur.length;
  }
  addFrame(hits, origins = []) {
    if (this.prev !== null && this.prev.length > 0 && hits.length > 0) {
      if (this.isSamePage(this.prev, hits))
        return 0;
      const anchored = this.originAnchor ? this.originShift(this.prevOrigins, origins) : null;
      const dy = anchored !== null ? anchored : this.estimateShift(this.prev, hits, this.prevOrigins, origins);
      this.cumScroll += -dy;
    }
    this.prevOrigins = origins.slice();
    let added = 0;
    const addedHits = [];
    const tolerance = this.pitchPx * 0.5;
    for (const h of hits) {
      const globalY = h.cy + this.cumScroll;
      const base = "col" + h.col;
      const list = this.byCell.get(base) ?? [];
      let matchedKey = null;
      for (const e of list) {
        if (Math.abs(e.globalY - globalY) < tolerance) {
          matchedKey = e.key;
          break;
        }
      }
      if (matchedKey === null) {
        const key = base + "|" + this.nextSeq++;
        list.push({ key, globalY });
        this.byCell.set(base, list);
        const copy = { ...h, globalY };
        this.seen.set(key, copy);
        addedHits.push(copy);
        added++;
      } else {
        const old = this.seen.get(matchedKey);
        if (old) {
          if (old.unknownArt && !h.unknownArt) {
            old.id = h.id;
            old.name = h.name || old.name;
            old.rarity = h.rarity || old.rarity;
            old.collectionNo = h.collectionNo ?? old.collectionNo;
            old.template = h.template || old.template;
            old.score = Math.max(old.score ?? 0, h.score ?? 0);
            old.unknownArt = false;
            old.fingerprint = "";
          } else if (!old.unknownArt && !h.unknownArt && old.id !== h.id) {
            old.statusConflict = true;
          } else if (!old.name && h.name) {
            old.name = h.name;
          }
          const mergeBool = (knownField, valueField) => {
            if (!h[knownField])
              return;
            if (!old[knownField]) {
              old[knownField] = true;
              old[valueField] = h[valueField];
            } else if (old[valueField] !== h[valueField]) {
              old.statusConflict = true;
            }
          };
          mergeBool("lockedKnown", "locked");
          mergeBool("equippedKnown", "equipped");
          mergeBool("mlbKnown", "mlb");
          if ((!old.rarity || old.rarity <= 0) && h.rarity)
            old.rarity = h.rarity;
          if (!old.collectionNo && h.collectionNo)
            old.collectionNo = h.collectionNo;
          if ((old.score ?? 0) < (h.score ?? 0))
            old.score = h.score;
        }
      }
    }
    this.prev = hits.slice();
    this.addedThisFrame = addedHits;
    return added;
  }
  get lastAdded() {
    return this.addedThisFrame;
  }
  get total() {
    return this.seen.size;
  }
  get scrollY() {
    return this.cumScroll;
  }
  countsById() {
    const m = new Map;
    for (const h of this.seen.values())
      m.set(h.id, (m.get(h.id) ?? 0) + 1);
    return m;
  }
  firstHitById() {
    const m = new Map;
    for (const h of this.seen.values()) {
      if (!m.has(h.id))
        m.set(h.id, h);
    }
    return m;
  }
  allEntries() {
    return Array.from(this.seen.values(), (h) => ({ ...h }));
  }
  reset() {
    this.seen.clear();
    this.byCell.clear();
    this.nextSeq = 0;
    this.prev = null;
    this.cumScroll = 0;
    this.prevOrigins = [];
  }
}

// games/fgo/flows/equip_scan/flow.ts
var FULL = { x: 0, y: 0, w: 1280, h: 720 };
var LIST_REGION = { x: 70, y: 165, w: 1160, h: 530 };
var ARCHIVE_LIST_REGION = { x: 50, y: 160, w: 1000, h: 560 };
var HELD_COLS = [83, 223, 362, 502, 642, 781, 921, 1061];
var ARCHIVE_COLS = [80, 212, 344, 476, 608, 744, 876];
var HELD_PITCH = 149;
var ARCHIVE_PITCH = 142;
var HELD_STAR_RIGHT = 119;
var ARCHIVE_STAR_RIGHT = 112;
var HELD_MLB_DX = 86;
var ARCHIVE_MLB_DX = 83;
var STAR_Y_TO_LOCK = -39;
var STAR_Y_TO_EQUIP = 22;
var STAR_Y_TO_MLB = -16;
var SCAN_SWIPE = { y1: 575, y2: 275, ms: 700, holdMs: 220, sleepMs: 650 };
var AUDIT_FILE = "equip_audit.json";
var CHECKLIST_FILE = "equip_checklist.md";
var HELD_SCROLL_OPTS = {
  trackRoi: { x: 1216, y: 190, w: 64, h: 520 },
  topTipRoi: { x: 1216, y: 190, w: 64, h: 45 },
  bottomTipRoi: { x: 1216, y: 650, w: 64, h: 60 },
  threshold: 0.03,
  maxDrags: 4,
  swipeMs: 420,
  settleMs: 450
};
var ARCHIVE_SCROLL_OPTS = {
  trackRoi: { x: 970, y: 150, w: 80, h: 480 },
  topTipRoi: { x: 970, y: 155, w: 80, h: 40 },
  threshold: 0.03,
  maxDrags: 4,
  swipeMs: 420,
  settleMs: 450
};
var STAR_TH = {
  star1: 0.025,
  star2: 0.03,
  star3: 0.025,
  star4: 0.025,
  star5: 0.025
};
var LOCK_TH = 0.04;
var EQUIP_TH = 0.03;
var MLB_TH = 0.03;
var DETAIL_TH = 0.03;
var SIG_MATCH_L1 = 10;

class SignatureBank {
  groups = [];
  static vec(sig) {
    if (sig.length !== 24)
      return null;
    const v = [];
    for (const ch of sig) {
      const n = parseInt(ch, 16);
      if (Number.isNaN(n))
        return null;
      v.push(n);
    }
    return v;
  }
  match(rarity, sig) {
    const v = SignatureBank.vec(sig);
    if (!v)
      return "unk_" + rarity + "_bad";
    let best = null;
    for (const g of this.groups) {
      if (g.rarity !== rarity)
        continue;
      let d = 0;
      for (let i = 0;i < v.length; i++)
        d += Math.abs(v[i] - g.centroid[i]);
      if (d <= SIG_MATCH_L1 && (best === null || d < best.d))
        best = { g, d };
    }
    if (best !== null) {
      const g = best.g;
      for (let i = 0;i < v.length; i++)
        g.centroid[i] = (g.centroid[i] * g.count + v[i]) / (g.count + 1);
      g.count++;
      return g.id;
    }
    const id = "unk_" + rarity + "_g" + (this.groups.length + 1);
    this.groups.push({ rarity, id, centroid: v, count: 1 });
    return id;
  }
}
function refreshOk3(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}
function dismissFilterModal(ctx) {
  if (!refreshOk3(ctx))
    return false;
  if (!filterModalOpen(ctx))
    return true;
  for (let i = 0;i < 3; i++) {
    if (cancelFilterModal(ctx))
      break;
    ctx.sleep(400);
    if (!refreshOk3(ctx))
      return false;
  }
  ctx.sleep(300);
  if (!refreshOk3(ctx))
    return false;
  return !filterModalOpen(ctx);
}
function readTabCount(ctx, roi) {
  for (let i = 0;i < 4; i++) {
    try {
      const txt = ctx.ocr(roi);
      const pair = parseFractionPair(txt);
      if (pair)
        return pair;
    } catch (e) {}
    ctx.sleep(180);
    if (!refreshOk3(ctx))
      return null;
  }
  return null;
}
function normHits(raw) {
  if (!raw || typeof raw !== "object")
    return [];
  const hits = raw.hits;
  if (!Array.isArray(hits))
    return [];
  return hits.map((h) => {
    const o = h;
    return {
      id: typeof o.id === "string" ? o.id : "",
      name: typeof o.name === "string" ? o.name : undefined,
      className: typeof o.class === "string" ? o.class : undefined,
      rarity: typeof o.rarity === "number" ? o.rarity : undefined,
      collectionNo: typeof o.collection_no === "number" ? o.collection_no : undefined,
      score: typeof o.score === "number" ? o.score : undefined,
      template: typeof o.template === "string" ? o.template : undefined,
      cx: typeof o.cx === "number" ? o.cx : 0,
      cy: typeof o.cy === "number" ? o.cy : 0,
      col: typeof o.col === "number" ? o.col : 0,
      row: typeof o.row === "number" ? o.row : 0,
      hitId: typeof o.hitId === "number" ? o.hitId : undefined
    };
  });
}
function callEquipPageScan(ctx, layout) {
  const args = { kind: "equips", reuse_frame: true };
  if (layout === "archive7")
    args.layout = "archive7";
  try {
    const raw = ctx.callNative("fgo.collection-page-scan", JSON.stringify(args));
    if (!raw || typeof raw !== "object")
      return null;
    const o = raw;
    if (typeof o.found !== "boolean")
      return null;
    return {
      found: o.found,
      kind: typeof o.kind === "string" ? o.kind : undefined,
      error: typeof o.error === "string" ? o.error : undefined,
      origins: Array.isArray(o.origins) ? o.origins : [],
      hits: normHits(raw)
    };
  } catch (e) {
    ctx.log("warn", "礼装页面扫描调用失败: " + String(e));
    return null;
  }
}
function waitRegionSettled(ctx, region, maxTries = 4) {
  for (let i = 0;i < maxTries; i++) {
    const snap = ctx.snapshot(region);
    ctx.sleep(200);
    if (!refreshOk3(ctx))
      return false;
    if (ctx.diffRatio(snap, region) < 0.015)
      return true;
  }
  return false;
}
function starRightFor(location) {
  return location === "held" ? HELD_STAR_RIGHT : ARCHIVE_STAR_RIGHT;
}
function colsFor(location) {
  return location === "held" ? HELD_COLS : ARCHIVE_COLS;
}
function mlbDxFor(location) {
  return location === "held" ? HELD_MLB_DX : ARCHIVE_MLB_DX;
}
function nearestCol(cardLeftEst, cols, tolerance = 28) {
  let best = -1;
  let bestD = 1e9;
  for (let i = 0;i < cols.length; i++) {
    const d = Math.abs(cols[i] - cardLeftEst);
    if (d < bestD) {
      bestD = d;
      best = i;
    }
  }
  return best >= 0 && bestD <= tolerance ? best : null;
}
function starTemplateForRarity(rarity) {
  if (rarity === 1)
    return { name: "equip_ui/stars1", th: STAR_TH.star1 };
  if (rarity === 2)
    return { name: "equip_ui/stars2", th: STAR_TH.star2 };
  if (rarity === 3)
    return { name: "equip_ui/stars3", th: STAR_TH.star3 };
  if (rarity === 4)
    return { name: "equip_ui/stars4", th: STAR_TH.star4 };
  if (rarity === 5)
    return { name: "equip_ui/stars5", th: STAR_TH.star5 };
  return null;
}
function artSignature(ctx, cardLeft, starY) {
  const x0 = cardLeft + 22;
  const y0 = starY - 62;
  const cw = 23;
  const ch = 15;
  const cells = [];
  let lumMean = 0;
  for (let gy = 0;gy < 2; gy++) {
    for (let gx = 0;gx < 4; gx++) {
      try {
        const c = ctx.avgColor({ x: x0 + gx * cw, y: y0 + gy * ch, w: cw, h: ch });
        const lum = (c.r + c.g + c.b) / 3;
        cells.push([c.r, c.g, c.b, lum]);
        lumMean += lum;
      } catch (e) {
        cells.push([0, 0, 0, 0]);
      }
    }
  }
  lumMean /= cells.length > 0 ? cells.length : 1;
  let fine = "";
  for (const [r, g, b, lum] of cells) {
    const sum = r + g + b + 1;
    const rf = Math.max(0, Math.min(15, Math.round(r / sum * 15)));
    const gf = Math.max(0, Math.min(15, Math.round(g / sum * 15)));
    const rel = lumMean > 0 ? lum / lumMean : 1;
    const lf = Math.max(0, Math.min(15, Math.round(rel * 8)));
    fine += rf.toString(16) + gf.toString(16) + lf.toString(16);
  }
  return fine;
}
function overlapRatio(a, b) {
  const al = a.hit.x - a.hit.w / 2;
  const ar = a.hit.x + a.hit.w / 2;
  const bl = b.hit.x - b.hit.w / 2;
  const br = b.hit.x + b.hit.w / 2;
  const inter = Math.max(0, Math.min(ar, br) - Math.max(al, bl));
  const minW = Math.min(a.hit.w, b.hit.w);
  return minW > 0 ? inter / minW : 0;
}
function detectStarSlots(ctx, location, region, nativeOrigins = []) {
  const cols = colsFor(location);
  const starRight = starRightFor(location);
  const bandYs = [];
  if (location === "held") {
    for (const oy of nativeOrigins) {
      const y = oy + 259;
      if (y >= region.y - 6 && y <= region.y + region.h + 6)
        bandYs.push(y);
    }
  }
  const inBand = (y) => {
    if (bandYs.length === 0)
      return true;
    for (const by of bandYs) {
      if (Math.abs(y - by) <= 10)
        return true;
    }
    return false;
  };
  const raw = [];
  for (const rarity of [5, 4, 3, 2]) {
    const tpl = starTemplateForRarity(rarity);
    if (!tpl)
      continue;
    let hits = [];
    try {
      hits = ctx.matchAll(tpl.name, tpl.th, region, 64);
    } catch (e) {
      ctx.log("warn", "星级行模板失败 " + tpl.name + ": " + String(e));
    }
    for (const hit of hits)
      raw.push({ hit, rarity, template: tpl.name });
  }
  const single = starTemplateForRarity(1);
  for (let c = 0;c < cols.length; c++) {
    let hits = [];
    try {
      hits = ctx.matchAll(single.name, single.th, { x: cols[c] + 36, y: region.y, w: 96, h: region.h }, 64);
    } catch (e) {}
    for (const hit of hits) {
      if (inBand(hit.y))
        raw.push({ hit, rarity: 1, template: single.name });
    }
  }
  const aligned = [];
  for (const r of raw) {
    const leftEst = r.hit.x + r.hit.w / 2 - starRight;
    const col = nearestCol(leftEst, cols, 6);
    if (col === null)
      continue;
    aligned.push(r);
  }
  aligned.sort((a, b) => b.hit.w - a.hit.w || b.hit.y - a.hit.y);
  const accepted = [];
  for (const r of aligned) {
    if (r.rarity === 1)
      continue;
    let covered = false;
    for (const a of accepted) {
      if (Math.abs(r.hit.y - a.hit.y) <= 7) {
        const ov = overlapRatio(a, r);
        if (ov >= 0.35 || Math.abs(r.hit.x - a.hit.x) <= Math.min(a.hit.w, r.hit.w) * 0.6) {
          covered = true;
          break;
        }
      }
    }
    if (!covered)
      accepted.push(r);
  }
  const singles = [];
  for (const r of aligned) {
    if (r.rarity !== 1)
      continue;
    let covered = false;
    for (const a of accepted) {
      const al = a.hit.x - a.hit.w / 2 - 8;
      const ar = a.hit.x + a.hit.w / 2 + 8;
      if (Math.abs(r.hit.y - a.hit.y) <= 7 && r.hit.x >= al && r.hit.x <= ar) {
        covered = true;
        break;
      }
    }
    if (!covered)
      singles.push(r);
  }
  singles.sort((a, b) => {
    const ca = nearestCol(a.hit.x + a.hit.w / 2 - starRight, cols, 28) ?? -1;
    const cb = nearestCol(b.hit.x + b.hit.w / 2 - starRight, cols, 28) ?? -1;
    return ca - cb || a.hit.y - b.hit.y || a.hit.x - b.hit.x;
  });
  const used = new Set;
  for (let i = 0;i < singles.length; i++) {
    if (used.has(i))
      continue;
    const a = singles[i];
    const colA = nearestCol(a.hit.x + a.hit.w / 2 - starRight, cols, 28);
    if (colA === null)
      continue;
    const group = [a];
    used.add(i);
    for (let j = i + 1;j < singles.length; j++) {
      if (used.has(j))
        continue;
      const b = singles[j];
      const colB = nearestCol(b.hit.x + b.hit.w / 2 - starRight, cols, 28);
      if (colB !== colA)
        break;
      if (Math.abs(a.hit.y - b.hit.y) <= 6 && Math.abs(a.hit.x - b.hit.x) <= 22) {
        group.push(b);
        used.add(j);
        break;
      }
    }
    const rarity = Math.min(5, Math.max(1, group.length));
    let sx = 0;
    let sy = 0;
    let score = 1;
    for (const g of group) {
      sx += g.hit.x;
      sy += g.hit.y;
      score = Math.min(score, g.hit.score);
    }
    accepted.push({
      hit: {
        id: 0,
        name: starTemplateForRarity(rarity)?.name ?? "",
        score,
        x: sx / group.length,
        y: sy / group.length,
        w: Math.max(...group.map((g) => g.hit.w)),
        h: Math.max(...group.map((g) => g.hit.h))
      },
      rarity,
      template: starTemplateForRarity(rarity)?.name ?? ""
    });
  }
  const slots = [];
  for (const r of accepted) {
    const leftEst = r.hit.x + r.hit.w / 2 - starRight;
    const col = nearestCol(leftEst, cols, 6);
    if (col === null)
      continue;
    slots.push({
      cardLeft: cols[col],
      col,
      starY: r.hit.y,
      starX: r.hit.x,
      rarity: r.rarity,
      score: r.hit.score ?? 0,
      template: r.template
    });
  }
  const dedup = [];
  for (const s of slots) {
    let cov = -1;
    for (let i = 0;i < dedup.length; i++) {
      const d = dedup[i];
      if (d.col === s.col && Math.abs(d.starY - s.starY) <= 22) {
        cov = i;
        break;
      }
    }
    if (cov >= 0) {
      if (s.starY > dedup[cov].starY)
        dedup[cov] = s;
      continue;
    }
    dedup.push(s);
  }
  return dedup;
}
function inRect(centerX, centerY, halfW, halfH, rect) {
  return centerX - halfW >= rect.x && centerX + halfW <= rect.x + rect.w && centerY - halfH >= rect.y && centerY + halfH <= rect.y + rect.h;
}
function nearHit(hits, cx, cy, tolX, tolY) {
  let best = null;
  let bestD = 1e9;
  for (const h of hits) {
    const dx = Math.abs(h.x - cx);
    const dy = Math.abs(h.y - cy);
    if (dx <= tolX && dy <= tolY) {
      const d = dx + dy;
      if (d < bestD) {
        best = h;
        bestD = d;
      }
    }
  }
  return best;
}
function frameStatusMatches(ctx, region, withEquipped) {
  const safeMatchAll = (name, th) => {
    try {
      return ctx.matchAll(name, th, region, 64);
    } catch (e) {
      return [];
    }
  };
  return {
    lock: safeMatchAll("equip_ui/lock", LOCK_TH),
    equ: withEquipped ? safeMatchAll("equip_ui/equipped", EQUIP_TH) : [],
    mlb: [...safeMatchAll("equip_ui/mlb_row", MLB_TH), ...safeMatchAll("equip_ui/mlb_low", MLB_TH)]
  };
}
function statusForSlot(ctx, s, location, region, m) {
  const mlbDx = mlbDxFor(location);
  const lockC = { x: s.cardLeft, y: s.starY + STAR_Y_TO_LOCK };
  const equipC = { x: s.cardLeft + 62, y: s.starY + STAR_Y_TO_EQUIP };
  const mlbC = { x: s.cardLeft + mlbDx, y: s.starY + STAR_Y_TO_MLB };
  const lockKnown = inRect(lockC.x, lockC.y, 11, 16, region);
  const locked = lockKnown ? nearHit(m.lock, lockC.x, lockC.y, 9, 12) !== null : undefined;
  const equipKnown = location === "held" && inRect(equipC.x, equipC.y, 32, 14, { ...region, h: Math.min(region.h, 720 - region.y) });
  const equipped = equipKnown ? nearHit(m.equ, equipC.x, equipC.y, 14, 10) !== null : undefined;
  const mlbKnown = inRect(mlbC.x, mlbC.y, 30, 9, region);
  const mlb = mlbKnown ? nearHit(m.mlb, mlbC.x, mlbC.y, 9, 9) !== null : undefined;
  return {
    locked,
    lockedKnown: lockKnown,
    equipped,
    equippedKnown: equipKnown,
    mlb,
    mlbKnown
  };
}
function buildFrameHits(ctx, slots, nativeHits, opts) {
  const { location, category } = opts;
  const statusMatches = frameStatusMatches(ctx, opts.region, location === "held");
  const out = [];
  const unknownNew = [];
  const rowPitch = location === "held" ? HELD_PITCH : ARCHIVE_PITCH;
  const minStarY = slots.length > 0 ? Math.min(...slots.map((s) => s.starY)) : 0;
  let unmatchedNative = 0;
  let fingerprintMiss = 0;
  let partialSkipped = 0;
  const matchedNative = new Set;
  const nativeToStarDy = 58;
  for (const s of slots) {
    let native = null;
    let bestD = 1e9;
    if (opts.hasNative) {
      for (const h of nativeHits) {
        if (h.col !== s.col || matchedNative.has(h))
          continue;
        const d = Math.abs(h.cy + nativeToStarDy - s.starY);
        if (d <= 22 && d < bestD) {
          bestD = d;
          native = h;
        }
      }
    }
    const status = statusForSlot(ctx, s, location, opts.region, statusMatches);
    let rowHint = Math.max(0, Math.min(3, Math.round((s.starY - minStarY) / rowPitch)));
    let id;
    let name = "";
    let rarity = s.rarity;
    let collectionNo = 0;
    let score = s.score;
    let template = s.template;
    let unknownArt = false;
    let fingerprint = "";
    if (native) {
      matchedNative.add(native);
      id = native.id;
      name = native.name ?? "";
      if (native.rarity && native.rarity !== s.rarity) {
        ctx.log("debug", "礼装星级行与图鉴不一致: id=" + native.id + " 图鉴=" + native.rarity + " 星级行=" + s.rarity);
      }
      if (native.rarity)
        rarity = native.rarity;
      if (typeof native.row === "number" && native.row >= 0)
        rowHint = native.row;
      collectionNo = native.collectionNo ?? 0;
      score = native.score ?? score;
      template = native.template ?? template;
    } else if (category === "exp") {
      id = "exp_r" + s.rarity;
      unknownArt = true;
    } else {
      const artRoi = { x: s.cardLeft + 20, y: s.starY - 64, w: 96, h: 34 };
      if (!inRect(artRoi.x + artRoi.w / 2, artRoi.y + artRoi.h / 2, artRoi.w / 2, artRoi.h / 2, FULL)) {
        partialSkipped++;
        continue;
      }
      fingerprint = artSignature(ctx, s.cardLeft, s.starY);
      if (!fingerprint) {
        fingerprintMiss++;
        continue;
      }
      id = opts.sigBank.match(s.rarity, fingerprint);
      unknownArt = true;
      name = opts.unknownNames.get(id) ?? "";
    }
    const hit = {
      id,
      name,
      rarity,
      collectionNo,
      score,
      template,
      cx: s.cardLeft + 62,
      cy: s.starY,
      col: s.col,
      row: rowHint,
      rowHint,
      unknownArt,
      fingerprint,
      locked: status.locked,
      lockedKnown: status.lockedKnown,
      equipped: status.equipped,
      equippedKnown: status.equippedKnown,
      mlb: status.mlb,
      mlbKnown: status.mlbKnown
    };
    out.push(hit);
    if (unknownArt && category === "real" && opts.resolveUnknown && !opts.unknownNames.has(id)) {
      unknownNew.push({ id, star: s, hit });
    }
  }
  if (opts.hasNative) {
    for (const h of nativeHits) {
      if (matchedNative.has(h))
        continue;
      if (h.col < 0 || h.col >= colsFor(location).length) {
        unmatchedNative++;
        continue;
      }
      const col = h.col;
      const starY = h.cy + nativeToStarDy;
      let dup = false;
      for (const o of out) {
        if (o.col === col && Math.abs(o.cy - starY) <= 60) {
          dup = true;
          break;
        }
      }
      if (dup)
        continue;
      out.push({
        id: h.id,
        name: h.name ?? "",
        rarity: h.rarity ?? 0,
        collectionNo: h.collectionNo ?? 0,
        score: h.score ?? 0,
        template: h.template ?? "",
        cx: colsFor(location)[col] + 62,
        cy: starY,
        col,
        row: h.row ?? 0,
        rowHint: h.row ?? 0,
        unknownArt: false,
        lockedKnown: false,
        equippedKnown: false,
        mlbKnown: false
      });
      unmatchedNative++;
    }
  }
  return { hits: out, unknownNew, unmatchedNative, fingerprintMiss, partialSkipped };
}
function readDetailName(ctx) {
  const clean = (s) => s.replace(/概念礼装/g, "").replace(/^\s+|\s+$/g, "");
  for (const roi of [
    { x: 590, y: 4, w: 680, h: 72 },
    { x: 820, y: 4, w: 450, h: 66 },
    { x: 980, y: 4, w: 290, h: 60 }
  ]) {
    try {
      const lines = ctx.ocrLines(roi);
      let txt = "";
      for (const l of lines) {
        if (!l.text)
          continue;
        if (l.y < 62 && l.h >= 10)
          txt += l.text.trim();
      }
      txt = clean(txt);
      if (txt.length > 0)
        return txt;
    } catch (e) {}
  }
  for (const roi of [
    { x: 980, y: 4, w: 290, h: 60 },
    { x: 1050, y: 4, w: 220, h: 60 }
  ]) {
    try {
      const txt = clean(ctx.ocr(roi));
      if (txt.length > 0)
        return txt;
    } catch (e) {}
  }
  return "";
}
function closeDetail(ctx, guard) {
  const closeRoi = { x: 0, y: 0, w: 220, h: 90 };
  for (let i = 0;i < 4; i++) {
    if (!refreshOk3(ctx))
      return false;
    const closeHit = ctx.match("close", 0.03, closeRoi);
    if (closeHit) {
      ctx.tapHit(closeHit);
    } else {
      ctx.tapRoi({ x: 0, y: 8, w: 100, h: 64 });
    }
    ctx.sleep(650);
    if (!refreshOk3(ctx))
      return false;
    if (guard() && ctx.match("equip_ui/detail_ability", DETAIL_TH) === null)
      return true;
  }
  return false;
}
function tryResolveUnknown(ctx, u, opts, guard) {
  if (opts.tapBudget.used >= opts.tapBudget.max)
    return false;
  const tapX = u.cx;
  const tapY = u.cy - 55;
  if (tapY < opts.region.y + 20 || tapY > 720 - 20 || tapX < 20 || tapX > 1260)
    return false;
  ctx.tapRoi({ x: tapX - 18, y: tapY - 18, w: 36, h: 36 });
  let detailOpen = false;
  for (let i = 0;i < 4; i++) {
    ctx.sleep(260);
    if (!refreshOk3(ctx))
      return false;
    if (ctx.match("equip_ui/detail_ability", DETAIL_TH) !== null) {
      detailOpen = true;
      break;
    }
  }
  if (!detailOpen) {
    ctx.log("warn", "未收录礼装详情页未打开，跳过名称识别: " + u.id);
    return false;
  }
  opts.tapBudget.used++;
  const name = readDetailName(ctx);
  if (name) {
    opts.unknownNames.set(u.id, name);
    ctx.log("info", "未收录礼装名称识别: " + u.id + " => " + name + "（" + (u.rarity ?? 0) + "★）");
  } else {
    opts.unknownNames.set(u.id, "");
    ctx.log("warn", "未收录礼装详情页 OCR 名称为空: " + u.id);
  }
  if (!closeDetail(ctx, guard)) {
    throw new Error("未收录礼装详情页关闭失败");
  }
  return name.length > 0;
}
function ensureTopCustom(ctx, opts, region, guard) {
  if (!refreshOk3(ctx))
    return false;
  if (isScrollbarAtTop(ctx, opts))
    return guard();
  for (let i = 0;i < 3; i++) {
    const r = scrollToTop(ctx, { ...opts, shouldContinue: guard });
    if (r === "left_page")
      return false;
    if (r === "reached")
      return guard();
    ctx.sleep(250);
    if (!refreshOk3(ctx))
      return false;
    if (isScrollbarAtTop(ctx, opts))
      return guard();
  }
  ctx.log("warn", "列表滚动条回顶未确认，回退有限内容滑动");
  let still = 0;
  for (let i = 0;i < 30; i++) {
    if (ctx.cancelled())
      return false;
    if (!refreshOk3(ctx) || !guard())
      return false;
    if (isScrollbarAtTop(ctx, opts))
      return true;
    const before = ctx.snapshot(region);
    swipeRect(ctx, region, 0.18, 0.82, 400);
    ctx.sleep(550);
    if (!refreshOk3(ctx))
      return false;
    if (isRegionStill(ctx, before, region, 0.01)) {
      still++;
      if (still >= 2)
        break;
    } else
      still = 0;
  }
  return guard();
}
function swipeDown(ctx, swipeX) {
  ctx.swipe(swipeX / 1280, SCAN_SWIPE.y1 / 720, swipeX / 1280, SCAN_SWIPE.y2 / 720, SCAN_SWIPE.ms, SCAN_SWIPE.holdMs);
}
function thumbNearBottom(ctx, location) {
  return isScrollbarAtBottom(ctx, location === "held" ? HELD_SCROLL_OPTS : ARCHIVE_SCROLL_OPTS);
}
function scanCategory(ctx, o) {
  const cols = colsFor(o.location);
  const counter = new InstanceCounter(o.location + "_" + o.category, o.location === "held" ? HELD_PITCH : ARCHIVE_PITCH);
  const sigBank = new SignatureBank;
  const label = "[" + o.location + "/" + o.category + "] ";
  const guard = o.location === "held" ? () => smallIconsVisible(ctx) && !filterModalOpen(ctx) : () => archiveTitleVisible(ctx) && !filterModalOpen(ctx);
  const entries = [];
  const warnings = [];
  let pages = 0;
  let stillStreak = 0;
  let nullStreak = 0;
  let zeroAddedStreak = 0;
  let positiveZeroStreak = 0;
  let firstPageHits = 0;
  let fingerprintMiss = 0;
  let partialSkipped = 0;
  let unmatchedNative = 0;
  let duplicateShifts = 0;
  let failed = false;
  const useNative = o.category === "real";
  const pageScanAllCategories = true;
  const firstPageZeroOk = o.location === "archive";
  while (pages < o.maxPages && !ctx.cancelled()) {
    if (!refreshOk3(ctx)) {
      failed = true;
      break;
    }
    if (!guard()) {
      ctx.log("warn", label + "页面守卫丢失，停止该段");
      warnings.push("页面守卫丢失（" + o.location + "/" + o.category + "）");
      failed = true;
      break;
    }
    const settled = waitRegionSettled(ctx, o.region, 4);
    if (!settled) {}
    const page = pageScanAllCategories ? callEquipPageScan(ctx, o.layout) : null;
    const nativeHits = page && page.found && useNative ? page.hits ?? [] : [];
    if (useNative && !page) {
      ctx.log("warn", label + "native 礼装页扫描失败，当前页只做卡面指纹与状态");
    }
    const slots = detectStarSlots(ctx, o.location, o.region, page?.origins ?? []);
    if (slots.length === 0) {
      nullStreak++;
      if (pages === 0 && nullStreak >= 3) {
        if (firstPageZeroOk) {
          ctx.log("info", label + "首屏零卡（筛选段为空）");
          return {
            location: o.location,
            category: o.category,
            complete: true,
            pages: 0,
            entries: [],
            fingerprintMiss,
            partialSkipped,
            unmatchedNative,
            duplicateShifts,
            warnings
          };
        }
        ctx.log("warn", label + "首屏零命中（筛选或布局异常），停该段");
        warnings.push("首屏零命中");
        failed = true;
        break;
      }
      if (nullStreak >= 6) {
        warnings.push("连续 6 帧未识别到礼装星行");
        failed = true;
        break;
      }
      ctx.sleep(600);
      continue;
    }
    nullStreak = 0;
    const built = buildFrameHits(ctx, slots, nativeHits, {
      location: o.location,
      category: o.category,
      hasNative: useNative,
      unknownNames: o.unknownNames,
      tapBudget: o.tapBudget,
      resolveUnknown: o.resolveUnknown,
      region: o.region,
      layout: o.layout,
      sigBank
    });
    fingerprintMiss += built.fingerprintMiss;
    partialSkipped += built.partialSkipped;
    unmatch: {
      if (!built.unmatchedNative)
        break unmatch;
      if (built.unmatchedNative > 0)
        unmatchedNative += built.unmatchedNative;
    }
    if (pages === 0) {
      firstPageHits = built.hits.length;
      if (firstPageHits === 0 && !firstPageZeroOk) {
        warnings.push("首屏零卡");
        failed = true;
        break;
      }
    }
    const added = counter.addFrame(built.hits, page?.origins ?? []);
    if (added === 0)
      zeroAddedStreak++;
    else
      zeroAddedStreak = 0;
    if (added === 0 && built.hits.length > 0)
      positiveZeroStreak++;
    else if (added > 0 || built.hits.length === 0)
      positiveZeroStreak = 0;
    pages++;
    let thumbTopY = -1;
    let thumbBotY = -1;
    if (o.location === "held") {
      try {
        const tt = ctx.match("scrollbar/thumb_top", 0.03, HELD_SCROLL_OPTS.trackRoi);
        const tb = ctx.match("scrollbar/thumb_bottom", 0.03, HELD_SCROLL_OPTS.trackRoi);
        if (tt)
          thumbTopY = Math.round(tt.y);
        if (tb)
          thumbBotY = Math.round(tb.y);
      } catch (e) {}
    }
    ctx.log("info", label + "page=" + pages + " slots=" + slots.length + " hits=" + built.hits.length + " native=" + nativeHits.length + " origins=" + JSON.stringify(page?.origins ?? []) + " thumb=" + thumbTopY + "/" + thumbBotY + " added=" + added + " total=" + counter.total + " scrollY=" + Math.round(counter.scrollY));
    for (const u of counter.lastAdded) {
      if (o.category !== "real" || !u.unknownArt)
        continue;
      if (o.tapBudget.used >= o.tapBudget.max)
        break;
      if (o.unknownNames.has(u.id))
        continue;
      try {
        if (!tryResolveUnknown(ctx, u, {
          location: o.location,
          category: o.category,
          hasNative: useNative,
          unknownNames: o.unknownNames,
          tapBudget: o.tapBudget,
          resolveUnknown: o.resolveUnknown,
          region: o.region,
          layout: o.layout,
          sigBank
        }, guard)) {}
      } catch (e) {
        ctx.log("warn", label + "未收录礼装识别异常: " + String(e));
        warnings.push("未收录礼装详情识别异常: " + String(e));
        try {
          closeDetail(ctx, guard);
        } catch (e2) {
          throw e2;
        }
      }
    }
    if (!refreshOk3(ctx)) {
      failed = true;
      break;
    }
    const before = ctx.snapshot(o.region);
    swipeDown(ctx, o.location === "held" ? 640 : 550);
    ctx.sleep(SCAN_SWIPE.sleepMs);
    if (!refreshOk3(ctx)) {
      failed = true;
      break;
    }
    if (isRegionStill(ctx, before, o.region, 0.012))
      stillStreak++;
    else
      stillStreak = 0;
    const atBottom = thumbNearBottom(ctx, o.location);
    if (stillStreak >= 2 || positiveZeroStreak >= 3 || atBottom && zeroAddedStreak >= 2) {
      return {
        location: o.location,
        category: o.category,
        complete: true,
        pages,
        entries: counter.allEntries(),
        fingerprintMiss,
        partialSkipped,
        unmatchedNative,
        duplicateShifts,
        warnings
      };
    }
    if (zeroAddedStreak >= 4 && stillStreak === 0) {
      ctx.log("warn", label + "连续 4 页零新增且画面仍在滚动（识别异常）");
      warnings.push("连续 4 页零新增且画面仍在滚动");
      failed = true;
      break;
    }
    if (pages >= o.maxPages)
      break;
  }
  if (!failed && pages >= o.maxPages) {
    warnings.push("达到 max_pages 上限");
    failed = true;
  }
  return {
    location: o.location,
    category: o.category,
    complete: !failed,
    pages,
    entries: counter.allEntries(),
    fingerprintMiss,
    partialSkipped,
    unmatchedNative,
    duplicateShifts,
    warnings
  };
}
function summarize(result, unknownNames) {
  const byId = new Map;
  for (const e of result.entries) {
    if (e.id === "")
      continue;
    let row = byId.get(e.id);
    if (!row) {
      row = {
        id: e.id,
        name: e.name ?? (e.unknownArt ? unknownNames.get(e.id) ?? "" : ""),
        rarity: e.rarity ?? 0,
        copies: 0,
        unknownArt: false,
        matchedTemplate: e.template ?? "",
        score: e.score ?? 0,
        locked: 0,
        unlocked: 0,
        lockUnknown: 0,
        equipped: 0,
        unequipped: 0,
        equipUnknown: 0,
        mlb: 0,
        notMlb: 0,
        mlbUnknown: 0,
        conflicts: 0
      };
      byId.set(e.id, row);
    }
    row.copies++;
    if (e.unknownArt)
      row.unknownArt = true;
    if (!row.name)
      row.name = e.name ?? unknownNames.get(e.id) ?? "";
    if (e.rarity && e.rarity > row.rarity)
      row.rarity = e.rarity;
    if (e.score && e.score > row.score)
      row.score = e.score;
    if (e.statusConflict)
      row.conflicts++;
    if (e.lockedKnown) {
      if (e.locked)
        row.locked++;
      else
        row.unlocked++;
    } else
      row.lockUnknown++;
    if (e.equippedKnown) {
      if (e.equipped)
        row.equipped++;
      else
        row.unequipped++;
    } else
      row.equipUnknown++;
    if (e.mlbKnown) {
      if (e.mlb)
        row.mlb++;
      else
        row.notMlb++;
    } else
      row.mlbUnknown++;
  }
  const kindsList = Array.from(byId.values()).sort((a, b) => {
    if (a.rarity !== b.rarity)
      return b.rarity - a.rarity;
    if (a.copies !== b.copies)
      return b.copies - a.copies;
    return a.name < b.name ? -1 : a.name > b.name ? 1 : a.id < b.id ? -1 : 1;
  });
  const sum = {
    locked: 0,
    unlocked: 0,
    lockUnknown: 0,
    equipped: 0,
    unequipped: 0,
    equipUnknown: 0,
    mlb: 0,
    notMlb: 0,
    mlbUnknown: 0,
    conflicts: 0,
    unknownKinds: 0
  };
  for (const k of kindsList) {
    sum.locked += k.locked;
    sum.unlocked += k.unlocked;
    sum.lockUnknown += k.lockUnknown;
    sum.equipped += k.equipped;
    sum.unequipped += k.unequipped;
    sum.equipUnknown += k.equipUnknown;
    sum.mlb += k.mlb;
    sum.notMlb += k.notMlb;
    sum.mlbUnknown += k.mlbUnknown;
    sum.conflicts += k.conflicts;
    if (k.unknownArt)
      sum.unknownKinds++;
  }
  return {
    location: result.location,
    category: result.category,
    complete: result.complete,
    pages: result.pages,
    copies: result.entries.length,
    kinds: kindsList.length,
    locked: sum.locked,
    unlocked: sum.unlocked,
    lockUnknown: sum.lockUnknown,
    equipped: sum.equipped,
    unequipped: sum.unequipped,
    equipUnknown: sum.equipUnknown,
    mlb: sum.mlb,
    notMlb: sum.notMlb,
    mlbUnknown: sum.mlbUnknown,
    conflicts: sum.conflicts,
    unknownKinds: sum.unknownKinds,
    fingerprintMiss: result.fingerprintMiss,
    partialSkipped: result.partialSkipped,
    unmatchedNative: result.unmatchedNative,
    warnings: result.warnings,
    kindsList,
    instances: result.entries
  };
}
function clampForMd(s) {
  return s.replace(/\|/g, "/");
}
function nameForRow(k, category) {
  const n = k.name.trim();
  if (n)
    return clampForMd(n);
  if (category === "exp")
    return "礼装经验卡（未辨种类）";
  return "未识别名称";
}
function idForRow(k, category) {
  if (category === "exp")
    return "exp-" + k.rarity + "★";
  if (k.unknownArt) {
    const fp = k.id.replace(/^unk_\d+_/, "");
    return "未收录:" + (fp.length > 16 ? fp.slice(0, 16) : fp);
  }
  return k.id;
}
function renderChecklist(opts, heldTab, archiveTab, summaries, notes) {
  const lines = [];
  const s = (loc, cat) => summaries.find((x) => x.location === loc && x.category === cat);
  lines.push("# 概念礼装盘点清单");
  lines.push("");
  const now = new Date().toISOString();
  lines.push("- 生成时间: " + now);
  lines.push("- 选项: scan_held=" + opts.scanHeld + " scan_archive=" + opts.scanArchive + " resolve_unknown=" + opts.resolveUnknown + " max_pages=" + opts.maxPages + " max_unknown_taps=" + opts.maxUnknownTaps);
  const heldR = s("held", "real");
  const heldE = s("held", "exp");
  const archR = s("archive", "real");
  const archE = s("archive", "exp");
  const heldSum = (heldR?.copies ?? 0) + (heldE?.copies ?? 0);
  const archSum = (archR?.copies ?? 0) + (archE?.copies ?? 0);
  if (heldTab) {
    lines.push("- 所持页签校验: " + heldSum + " / " + heldTab.count + "（真礼装 " + (heldR?.copies ?? 0) + " + 经验值礼装 " + (heldE?.copies ?? 0) + "）" + (heldSum === heldTab.count ? " ✅" : " ⚠️"));
  }
  if (archiveTab) {
    lines.push("- 保管室页签校验: " + archSum + " / " + archiveTab.count + "（真礼装 " + (archR?.copies ?? 0) + " + 经验值礼装 " + (archE?.copies ?? 0) + "）" + (archSum === archiveTab.count ? " ✅" : " ⚠️"));
  }
  lines.push("");
  lines.push("## 汇总");
  lines.push("");
  lines.push("| 区域 | 类别 | 份数 | 种数 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 | 装备中 | 未装备 | 装备未知 |");
  lines.push("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|");
  for (const x of summaries) {
    lines.push("| " + (x.location === "held" ? "所持" : "保管室") + " | " + (x.category === "real" ? "真礼装" : "礼装经验卡") + " | " + x.copies + " | " + x.kinds + " | " + x.mlb + " | " + x.notMlb + " | " + x.mlbUnknown + " | " + x.locked + " | " + x.unlocked + " | " + x.lockUnknown + " | " + (x.location === "held" ? x.equipped : "—") + " | " + (x.location === "held" ? x.unequipped : "—") + " | " + (x.location === "held" ? x.equipUnknown : "—") + " |");
  }
  lines.push("");
  lines.push("> 状态列格式为「是/否/?未知」；「满破」按卡面 4 个满破菱形图标命中判定。");
  lines.push("");
  const realHeld = heldR?.kindsList ?? [];
  if (realHeld.length > 0) {
    lines.push("## 所持真礼装（按星级/份数）");
    lines.push("");
    lines.push("| 图鉴ID | 名称 | 星级 | 份数 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 | 装备中 | 未装备 | 装备未知 |");
    lines.push("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|");
    for (const k of realHeld) {
      lines.push("| " + idForRow(k, "real") + " | " + nameForRow(k, "real") + " | " + k.rarity + " | " + k.copies + " | " + k.mlb + " | " + k.notMlb + " | " + k.mlbUnknown + " | " + k.locked + " | " + k.unlocked + " | " + k.lockUnknown + " | " + k.equipped + " | " + k.unequipped + " | " + k.equipUnknown + " |");
    }
    lines.push("");
  }
  const expHeld = heldE?.kindsList ?? [];
  if (expHeld.length > 0) {
    lines.push("## 所持礼装经验卡（按星级）");
    lines.push("");
    lines.push("| 星级 | 份数 | 种数/卡面组 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 | 装备中 | 未装备 | 装备未知 |");
    lines.push("|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|");
    const byR = new Map;
    for (const k of expHeld) {
      let r = byR.get(k.rarity);
      if (!r) {
        r = { copies: 0, kinds: 0, mlb: 0, not: 0, mu: 0, l: 0, u: 0, lu: 0, e: 0, ue: 0, eu: 0 };
        byR.set(k.rarity, r);
      }
      r.copies += k.copies;
      r.kinds++;
      r.mlb += k.mlb;
      r.not += k.notMlb;
      r.mu += k.mlbUnknown;
      r.l += k.locked;
      r.u += k.unlocked;
      r.lu += k.lockUnknown;
      r.e += k.equipped;
      r.ue += k.unequipped;
      r.eu += k.equipUnknown;
    }
    for (const [rarity, r] of Array.from(byR.entries()).sort((a, b) => b[0] - a[0])) {
      lines.push("| " + rarity + "★ | " + r.copies + " | " + r.kinds + " | " + r.mlb + " | " + r.not + " | " + r.mu + " | " + r.l + " | " + r.u + " | " + r.lu + " | " + r.e + " | " + r.ue + " | " + r.eu + " |");
    }
    lines.push("");
  }
  const realArch = archR?.kindsList ?? [];
  if (realArch.length > 0) {
    lines.push("## 保管室真礼装");
    lines.push("");
    lines.push("| 图鉴ID | 名称 | 星级 | 份数 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 |");
    lines.push("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|");
    for (const k of realArch) {
      lines.push("| " + idForRow(k, "real") + " | " + nameForRow(k, "real") + " | " + k.rarity + " | " + k.copies + " | " + k.mlb + " | " + k.notMlb + " | " + k.mlbUnknown + " | " + k.locked + " | " + k.unlocked + " | " + k.lockUnknown + " |");
    }
    lines.push("");
  }
  if (archE && archE.copies > 0) {
    lines.push("## 保管室礼装经验卡");
    lines.push("");
    lines.push("- 份数: " + archE.copies + "；锁定/未锁定/未知: " + archE.locked + "/" + archE.unlocked + "/" + archE.lockUnknown + "；满破/未满破/未知: " + archE.mlb + "/" + archE.notMlb + "/" + archE.mlbUnknown);
    lines.push("");
  }
  lines.push("## 备注");
  lines.push("");
  for (const n of notes)
    lines.push("- " + n);
  lines.push("- 保管室礼装不显示「装备中」：在保管室内不可装备，清单按不适用处理。");
  lines.push("- 未收录在 EquipFaces 图鉴的礼装按卡面指纹分组；若详情页 OCR 名称为空，请在游戏中手动核对名称。");
  lines.push("");
  return lines.join(`
`);
}
function runEquipScan(ctx) {
  const rawOpts = ctx.options;
  const o = rawOpts && typeof rawOpts.opts === "object" && rawOpts.opts !== null ? rawOpts.opts : rawOpts;
  const opts = {
    scanHeld: asBool(o.scan_held, true),
    scanArchive: asBool(o.scan_archive, true),
    resolveUnknown: asBool(o.resolve_unknown, true),
    maxPages: Math.max(1, asInt(o.max_pages, 400)),
    maxUnknownTaps: clamp(asInt(o.max_unknown_taps, 80), 0, 500)
  };
  const notes = [
    "只读盘点：未执行强化、变还、锁定/解除锁定或任何道具消耗。",
    "真礼装 = 种类筛选中除「经验值礼装」外的 7 类；星级/锁定/装备中/满破由卡面图标识别。"
  ];
  const unknownNames = new Map;
  const tapBudget = { used: 0, max: opts.maxUnknownTaps };
  const summaries = [];
  let heldTab = null;
  let archiveTab = null;
  let heldGuard = () => smallIconsVisible(ctx);
  let archiveGuard = () => archiveTitleVisible(ctx);
  try {
    if (!dismissFilterModal(ctx)) {
      notes.push("残留筛选面板关闭失败，本次不扫描（fail-closed）");
      ctx.log("error", "残留筛选面板关闭失败，本次不扫描");
      opts.scanHeld = false;
      opts.scanArchive = false;
    }
    if (opts.scanHeld) {
      if (!enterServantList(ctx)) {
        notes.push("进入灵基一览失败，所持礼装段未扫");
        ctx.log("error", "进入灵基一览失败，所持礼装未扫");
      } else if (!ensureFinestIcons(ctx)) {
        notes.push("所持礼装最密布局未确认");
        ctx.log("error", "所持礼装最密布局未确认");
      } else if (!switchToEquipPage(ctx)) {
        notes.push("切到概念礼装页签失败，所持礼装段未扫");
        ctx.log("error", "切到概念礼装页签失败，所持礼装未扫");
      } else {
        heldGuard = () => smallIconsVisible(ctx) && !filterModalOpen(ctx);
        heldTab = readTabCount(ctx, INV_TAB_COUNT_ROIS.equip);
        ctx.log("info", "所持礼装页签: " + (heldTab ? heldTab.count + "/" + heldTab.cap : "未读出"));
        const rf = applyEquipKindFilter(ctx, "real", "礼装盘点·所持真礼装");
        if (!rf.ok) {
          notes.push("所持真礼装筛选失败: " + rf.reason);
          ctx.log("error", "所持真礼装筛选失败: " + rf.reason);
          if (!dismissFilterModal(ctx))
            notes.push("所持真礼装筛选后残留面板关闭失败");
        } else {
          const top = ensureTopCustom(ctx, HELD_SCROLL_OPTS, LIST_REGION, heldGuard);
          if (!top) {
            notes.push("所持真礼装列表回顶失败");
            ctx.log("warn", "所持真礼装列表回顶失败，继续尝试扫描");
          }
          const rr = scanCategory(ctx, {
            location: "held",
            category: "real",
            layout: "inventory8",
            region: LIST_REGION,
            maxPages: opts.maxPages,
            resolveUnknown: opts.resolveUnknown,
            unknownNames,
            tapBudget
          });
          summaries.push(summarize(rr, unknownNames));
          ctx.log("info", "所持真礼装扫描: 份数=" + rr.entries.length + " 页=" + rr.pages + " 完整=" + rr.complete + " 指纹缺失=" + rr.fingerprintMiss + " 裁切跳过=" + rr.partialSkipped + " native未匹配=" + rr.unmatchedNative);
          for (const w of rr.warnings)
            notes.push("所持真礼装: " + w);
        }
        const ef = applyEquipKindFilter(ctx, "exp", "礼装盘点·所持经验值礼装");
        if (!ef.ok) {
          notes.push("所持经验值礼装筛选失败: " + ef.reason);
          ctx.log("error", "所持经验值礼装筛选失败: " + ef.reason);
          if (!dismissFilterModal(ctx))
            notes.push("所持经验值礼装筛选后残留面板关闭失败");
        } else {
          const top = ensureTopCustom(ctx, HELD_SCROLL_OPTS, LIST_REGION, heldGuard);
          if (!top) {
            notes.push("所持经验值礼装列表回顶失败");
            ctx.log("warn", "所持经验值礼装列表回顶失败，继续尝试扫描");
          }
          const er = scanCategory(ctx, {
            location: "held",
            category: "exp",
            layout: "inventory8",
            region: LIST_REGION,
            maxPages: opts.maxPages,
            resolveUnknown: false,
            unknownNames,
            tapBudget
          });
          summaries.push(summarize(er, unknownNames));
          ctx.log("info", "所持经验值礼装扫描: 份数=" + er.entries.length + " 页=" + er.pages + " 完整=" + er.complete + " 裁切跳过=" + er.partialSkipped);
          for (const w of er.warnings)
            notes.push("所持经验值礼装: " + w);
        }
        try {
          const af = applyEquipKindFilter(ctx, "all", "礼装盘点·复位筛选");
          if (!af.ok) {
            notes.push("所持礼装筛选复位失败: " + af.reason);
            if (!dismissFilterModal(ctx))
              notes.push("所持礼装复位后残留面板关闭失败");
          }
        } catch (e) {
          notes.push("所持礼装筛选复位异常: " + String(e));
          dismissFilterModal(ctx);
        }
      }
    }
    if (opts.scanArchive) {
      const nav = openArchive(ctx, { direction: "toHeld", label: "礼装盘点·保管室" });
      if (!nav.ok) {
        notes.push("保管室进入失败: " + nav.reason);
        ctx.log("warn", "保管室进入失败: " + nav.reason);
      } else {
        archiveGuard = () => archiveTitleVisible(ctx) && !filterModalOpen(ctx);
        ctx.tapRoi({ x: 269, y: 118, w: 46, h: 21 });
        ctx.sleep(1000);
        if (!refreshOk3(ctx)) {
          notes.push("保管室礼装页切换后截图失败");
        } else {
          const equipTabColor = ctx.avgColor({ x: 202, y: 98, w: 168, h: 61 });
          const tabOk = equipTabColor.r > 140 && equipTabColor.r - equipTabColor.b > 35;
          if (!tabOk)
            notes.push("保管室礼装页签未确认选中");
          ctx.log("info", "保管室礼装页签选中=" + tabOk);
          if (!ensureFinestList(ctx))
            notes.push("保管室礼装最密布局未确认");
          archiveTab = readTabCount(ctx, { x: 202, y: 126, w: 168, h: 32 });
          ctx.log("info", "保管室礼装页签: " + (archiveTab ? archiveTab.count + "/" + archiveTab.cap : "未读出"));
          const rf = applyEquipKindFilter(ctx, "real", "礼装盘点·保管室真礼装");
          if (!rf.ok) {
            notes.push("保管室真礼装筛选失败: " + rf.reason);
            ctx.log("error", "保管室真礼装筛选失败: " + rf.reason);
            if (!dismissFilterModal(ctx))
              notes.push("保管室真礼装筛选后残留面板关闭失败");
          } else {
            const top = ensureTopCustom(ctx, ARCHIVE_SCROLL_OPTS, ARCHIVE_LIST_REGION, archiveGuard);
            if (!top)
              notes.push("保管室真礼装列表回顶失败");
            const rr = scanCategory(ctx, {
              location: "archive",
              category: "real",
              layout: "archive7",
              region: ARCHIVE_LIST_REGION,
              maxPages: opts.maxPages,
              resolveUnknown: opts.resolveUnknown,
              unknownNames,
              tapBudget
            });
            summaries.push(summarize(rr, unknownNames));
            ctx.log("info", "保管室真礼装扫描: 份数=" + rr.entries.length + " 页=" + rr.pages + " 完整=" + rr.complete + " 指纹缺失=" + rr.fingerprintMiss + " 裁切跳过=" + rr.partialSkipped + " native未匹配=" + rr.unmatchedNative);
            for (const w of rr.warnings)
              notes.push("保管室真礼装: " + w);
          }
          const ef = applyEquipKindFilter(ctx, "exp", "礼装盘点·保管室经验值礼装");
          if (!ef.ok) {
            notes.push("保管室经验值礼装筛选失败: " + ef.reason);
            ctx.log("error", "保管室经验值礼装筛选失败: " + ef.reason);
            if (!dismissFilterModal(ctx))
              notes.push("保管室经验值礼装筛选后残留面板关闭失败");
          } else {
            const top = ensureTopCustom(ctx, ARCHIVE_SCROLL_OPTS, ARCHIVE_LIST_REGION, archiveGuard);
            if (!top)
              notes.push("保管室经验值礼装列表回顶失败");
            const er = scanCategory(ctx, {
              location: "archive",
              category: "exp",
              layout: "archive7",
              region: ARCHIVE_LIST_REGION,
              maxPages: opts.maxPages,
              resolveUnknown: false,
              unknownNames,
              tapBudget
            });
            summaries.push(summarize(er, unknownNames));
            ctx.log("info", "保管室经验值礼装扫描: 份数=" + er.entries.length + " 页=" + er.pages + " 完整=" + er.complete);
            for (const w of er.warnings)
              notes.push("保管室经验值礼装: " + w);
          }
          try {
            const af = applyEquipKindFilter(ctx, "all", "礼装盘点·保管室复位筛选");
            if (!af.ok) {
              notes.push("保管室筛选复位失败: " + af.reason);
              if (!dismissFilterModal(ctx))
                notes.push("保管室复位后残留面板关闭失败");
            }
          } catch (e) {
            notes.push("保管室筛选复位异常: " + String(e));
            dismissFilterModal(ctx);
          }
        }
      }
    }
  } catch (e) {
    ctx.log("error", "礼装盘点流程异常: " + String(e));
    notes.push("流程异常: " + String(e));
  }
  const heldReal = summaries.find((x) => x.location === "held" && x.category === "real");
  const heldExp = summaries.find((x) => x.location === "held" && x.category === "exp");
  const archReal = summaries.find((x) => x.location === "archive" && x.category === "real");
  const archExp = summaries.find((x) => x.location === "archive" && x.category === "exp");
  const heldSum = (heldReal?.copies ?? 0) + (heldExp?.copies ?? 0);
  const archSum = (archReal?.copies ?? 0) + (archExp?.copies ?? 0);
  const heldOk = heldTab ? heldSum === heldTab.count : false;
  const archiveOk = archiveTab ? archSum === archiveTab.count : false;
  if (heldTab && !heldOk)
    notes.push("所持礼装校验和不一致: 扫描 " + heldSum + " vs 页签 " + heldTab.count);
  if (archiveTab && !archiveOk)
    notes.push("保管室礼装校验和不一致: 扫描 " + archSum + " vs 页签 " + archiveTab.count);
  const unknownResolved = Array.from(unknownNames.values()).filter((x) => x.length > 0).length;
  const audit = {
    schema_version: 1,
    kind: "equip_scan",
    generated_at_epoch: Math.floor(Date.now() / 1000),
    options: opts,
    scan_complete: {
      held_real: heldReal?.complete ?? false,
      held_exp: heldExp?.complete ?? false,
      archive_real: archReal?.complete ?? false,
      archive_exp: archExp?.complete ?? false,
      held_sum_ok: heldOk,
      archive_sum_ok: archiveOk
    },
    checksums: {
      held_tab: heldTab?.count ?? null,
      held_cap: heldTab?.cap ?? null,
      held_real_copies: heldReal?.copies ?? 0,
      held_exp_copies: heldExp?.copies ?? 0,
      held_sum: heldSum,
      held_sum_ok: heldOk,
      archive_tab: archiveTab?.count ?? null,
      archive_cap: archiveTab?.cap ?? null,
      archive_real_copies: archReal?.copies ?? 0,
      archive_exp_copies: archExp?.copies ?? 0,
      archive_sum: archSum,
      archive_sum_ok: archiveOk,
      unknown_name_resolved: unknownResolved,
      unknown_taps_used: tapBudget.used
    },
    held_real: heldReal ?? null,
    held_exp: heldExp ?? null,
    archive_real: archReal ?? null,
    archive_exp: archExp ?? null,
    notes
  };
  let wroteAudit = false;
  try {
    ctx.writeData(AUDIT_FILE, JSON.stringify(audit));
    wroteAudit = true;
  } catch (e) {
    ctx.log("error", "equip_audit 写入失败: " + String(e));
    notes.push("equip_audit 写入失败: " + String(e));
  }
  let wroteChecklist = false;
  try {
    const md = renderChecklist(opts, heldTab, archiveTab, summaries, notes);
    ctx.writeData(CHECKLIST_FILE, md);
    wroteChecklist = true;
  } catch (e) {
    ctx.log("error", "equip_checklist 写入失败: " + String(e));
  }
  ctx.log("info", "礼装盘点结束: 所持[页签=" + (heldTab?.count ?? "?") + " 真礼装=" + (heldReal?.copies ?? 0) + " 经验值=" + (heldExp?.copies ?? 0) + " 合计=" + heldSum + " 校验=" + heldOk + " 未收录种=" + ((heldReal?.unknownKinds ?? 0) + (archReal?.unknownKinds ?? 0)) + "] " + "保管室[页签=" + (archiveTab?.count ?? "?") + " 真礼装=" + (archReal?.copies ?? 0) + " 经验值=" + (archExp?.copies ?? 0) + " 合计=" + archSum + " 校验=" + archiveOk + "] " + "未收录名称识别=" + unknownResolved + "/" + unknownNames.size + " taps=" + tapBudget.used + " wrote=" + wroteAudit + "/" + wroteChecklist);
  ctx.log("info", "礼装盘点产物: " + AUDIT_FILE + (wroteAudit ? " ✓" : " ✗") + " / " + CHECKLIST_FILE + (wroteChecklist ? " ✓" : " ✗"));
  try {
    if (smallIconsVisible(ctx))
      closeServantList(ctx);
    for (let step = 0;step < 3; step++) {
      if (!refreshOk3(ctx))
        break;
      const closeHit = ctx.match("stock/select_close", 0.01, { x: 0, y: 0, w: 220, h: 90 });
      if (!closeHit)
        break;
      ctx.tapHit(closeHit);
      ctx.sleep(800);
    }
    returnToMain(ctx, { maxSteps: 6, stepSleepMs: 900, refresh: () => refreshOk3(ctx) });
  } catch (e) {}
}
function run(ctx) {
  runEquipScan(ctx);
}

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
