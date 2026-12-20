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

// games/fgo/flows/bag_scan/flow.ts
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
function thumbNearTop(ctx) {
  for (const y of [176, 192, 206]) {
    const c = ctx.avgColor({ x: 1238, y, w: 36, h: 12 });
    if (c.r > 120 && c.g > 130)
      return true;
  }
  return false;
}
function ensureListTop(ctx) {
  ctx.tapRoi(R.listResetBtn);
  ctx.sleep(1200);
  if (!refreshOk(ctx))
    return false;
  const r = scrollToTop(ctx, { shouldContinue: () => smallIconsVisible(ctx) });
  if (r === "left_page")
    return false;
  if (r === "reached")
    return smallIconsVisible(ctx);
  let still = 0;
  for (let i = 0;i < 80; i++) {
    if (ctx.cancelled())
      return false;
    ctx.refresh();
    if (thumbNearTop(ctx))
      return smallIconsVisible(ctx);
    const before = ctx.snapshot(R.listRegion);
    swipeRect(ctx, R.listRegion, 0.18, 0.82, 400);
    ctx.sleep(600);
    if (!refreshOk(ctx))
      return false;
    if (isRegionStill(ctx, before, R.listRegion, 0.01)) {
      still++;
      if (still >= 3)
        break;
    } else {
      still = 0;
    }
  }
  ctx.refresh();
  return smallIconsVisible(ctx) && (thumbNearTop(ctx) || still >= 3);
}
function closeServantList(ctx) {
  if (!refreshOk(ctx) || !smallIconsVisible(ctx))
    return false;
  ctx.tapRoi(R.closeBtn);
  ctx.sleep(1200);
  return refreshOk(ctx);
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
function scrollFilterToTop(ctx) {
  for (let i = 0;i < 8; i++) {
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
function applyServantKindFilter(ctx, kind, label = "从者筛选") {
  if (!openFilterModal(ctx))
    return { ok: false, reason: label + ": 筛选面板未打开" };
  if (!resetFilterModal(ctx))
    return { ok: false, reason: label + ": 未找到「回到初始设定」" };
  if (kind === "all") {
    return confirmFilterModal(ctx) ? { ok: true, reason: "" } : { ok: false, reason: label + ": 决定关闭失败" };
  }
  const tpl = kind === "servant" ? "archive/servant_btn" : kind === "exp" ? "archive/exp_btn" : "archive/fou_btn";
  let found = false;
  if (!scrollFilterToTop(ctx))
    return { ok: false, reason: label + ": 截图失败" };
  for (let step = 0;step < 18; step++) {
    if (ctx.cancelled())
      return { ok: false, reason: "已取消" };
    waitPanelStill(ctx, 4);
    if (ctx.match(tpl, TH4.servantKind, R3.servantKindArea) !== null) {
      found = true;
      break;
    }
    const before = ctx.snapshot(R3.filterInner);
    ctx.swipe(700 / 1280, 500 / 720, 700 / 1280, 230 / 720, 380, 100);
    ctx.sleep(360);
    if (!refreshOk2(ctx))
      return { ok: false, reason: label + ": 截图失败" };
    waitPanelStill(ctx, 4);
    if (ctx.match(tpl, TH4.servantKind, R3.servantKindArea) !== null) {
      found = true;
      break;
    }
    if (ctx.diffRatio(before, R3.filterInner) < 0.008)
      break;
  }
  if (!found) {
    cancelFilterModal(ctx);
    return { ok: false, reason: label + ": 筛选面板未找到 " + tpl };
  }
  if (!clickUnselectedButton(ctx, tpl, TH4.servantKind, R3.servantKindArea, kind)) {
    cancelFilterModal(ctx);
    return { ok: false, reason: label + ": 选中 " + kind + " 失败" };
  }
  if (!confirmFilterModal(ctx))
    return { ok: false, reason: label + ": 决定关闭失败" };
  ctx.log("info", "[" + label + "] 已应用种类筛选=" + kind);
  return { ok: true, reason: "" };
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
var R4 = {
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  enhanceIcon: { x: 300, y: 500, w: 400, h: 220 },
  servantUpBar: { x: 620, y: 80, w: 620, h: 620 },
  interfaceMark: { x: 77, y: 293, w: 240, h: 216 },
  stockHeader: { x: 1020, y: 170, w: 200, h: 50 },
  stockTabs: { x: 1030, y: 200, w: 250, h: 65 },
  heldServantCount: { x: 200, y: 98, w: 230, h: 54 },
  closeBtn: { x: 0, y: 0, w: 230, h: 100 }
};
var TH5 = {
  menu: 0.05,
  enhanceIcon: 0.14,
  bar: 0.08,
  interfaceMark: 0.14,
  header: 0.05,
  tabActive: 0.015,
  tabInactive: 0.03,
  close: 0.06
};
function refreshOk3(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}
function stockSidebarVisible(ctx) {
  return ctx.match("stock/header", TH5.header, R4.stockHeader) !== null;
}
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
function readHeldServantsHeader(ctx) {
  for (let i = 0;i < 3; i++) {
    try {
      const text = ctx.ocr(R4.heldServantCount);
      const parsed = parseFractionPair(text);
      if (parsed)
        return parsed;
    } catch (e) {}
    ctx.sleep(200);
    if (!refreshOk3(ctx))
      return null;
  }
  return null;
}
function enterEnhanceServantSelect(ctx) {
  if (!refreshOk3(ctx))
    return false;
  if (stockSidebarVisible(ctx))
    return true;
  const tryDirect = () => {
    const mark = ctx.match("enhance/interface_mark", TH5.interfaceMark, R4.interfaceMark);
    if (mark) {
      ctx.tapHit(mark);
      for (let i = 0;i < 15; i++) {
        ctx.sleep(250);
        if (!refreshOk3(ctx))
          return false;
        if (stockSidebarVisible(ctx))
          return true;
      }
    }
    return false;
  };
  if (tryDirect())
    return true;
  if (!isMainInterface(ctx)) {
    if (!returnToMain(ctx, { maxSteps: 6, stepSleepMs: 900, refresh: refreshOk3 })) {
      ctx.log("warn", "[所持栏位] 未能回到主界面");
      return false;
    }
  }
  let enhanceIcon = null;
  for (let i = 0;i < 3 && !enhanceIcon; i++) {
    const menuHit = ctx.match("menu", TH5.menu, R4.mainMenu) || ctx.match("menu_cn", TH5.menu, R4.mainMenu);
    if (!menuHit) {
      ctx.sleep(450);
      if (!refreshOk3(ctx))
        return false;
      continue;
    }
    ctx.tapHit(menuHit);
    for (let j = 0;j < 8; j++) {
      ctx.sleep(250);
      if (!refreshOk3(ctx))
        return false;
      enhanceIcon = ctx.match("enhance/menu_enhance_icon", TH5.enhanceIcon, R4.enhanceIcon);
      if (enhanceIcon)
        break;
    }
  }
  if (!enhanceIcon) {
    ctx.log("warn", "[所持栏位] 未找到「强化」菜单入口");
    return false;
  }
  ctx.tapHit(enhanceIcon);
  let upBar = null;
  for (let i = 0;i < 12 && !upBar; i++) {
    ctx.sleep(250);
    if (!refreshOk3(ctx))
      return false;
    upBar = ctx.match("enhance/servant_up_bar", TH5.bar, R4.servantUpBar);
  }
  if (!upBar) {
    ctx.log("warn", "[所持栏位] 未找到「从者强化」入口");
    return false;
  }
  ctx.tapHit(upBar);
  for (let i = 0;i < 14; i++) {
    ctx.sleep(250);
    if (!refreshOk3(ctx))
      return false;
    if (ctx.match("enhance/interface_mark", TH5.interfaceMark, R4.interfaceMark)) {
      return tryDirect();
    }
  }
  ctx.log("warn", "[所持栏位] 未进入从者强化主界面");
  return false;
}
function ensureTabActive(ctx, tab) {
  const activeTpl = "stock/tab_" + tab + "_active";
  const inactiveTpl = "stock/tab_" + tab + "_inactive";
  for (let attempt = 0;attempt < 3; attempt++) {
    if (!refreshOk3(ctx))
      return false;
    if (ctx.match(activeTpl, TH5.tabActive, R4.stockTabs) !== null)
      return true;
    const hit = ctx.match(inactiveTpl, TH5.tabInactive, R4.stockTabs);
    if (!hit) {
      ctx.sleep(300);
      continue;
    }
    ctx.tapHit(hit);
    for (let j = 0;j < 8; j++) {
      ctx.sleep(200);
      if (!refreshOk3(ctx))
        return false;
      if (ctx.match(activeTpl, TH5.tabActive, R4.stockTabs) !== null)
        return true;
    }
  }
  return false;
}
function readActiveTab(ctx, tab) {
  let last = null;
  for (let attempt = 0;attempt < 2; attempt++) {
    if (attempt > 0) {
      ctx.sleep(350);
      if (!refreshOk3(ctx))
        return last;
    }
    let raw = null;
    try {
      raw = ctx.callNative("fgo.stock-sidebar-read", JSON.stringify({ reuse_frame: true }));
    } catch (e) {
      ctx.log("warn", "[所持栏位] read(" + tab + ") 失败: " + String(e));
      continue;
    }
    if (!raw || typeof raw !== "object")
      continue;
    const r = raw;
    if (r.tab !== tab || !Array.isArray(r.rows))
      continue;
    last = r;
    if (r.ok && r.unreadable.length === 0)
      return r;
    ctx.log("warn", "[所持栏位] 页签 " + tab + " 存在未读格(" + r.unreadable.length + "): " + JSON.stringify(r.unreadable));
  }
  return last;
}
function readEnhanceStock(ctx) {
  const fail = (reason) => ({
    ok: false,
    reason,
    heldServantsTotal: null,
    heldServantsCap: null,
    exp: null,
    atkFou: null,
    hpFou: null
  });
  if (!refreshOk3(ctx) || !stockSidebarVisible(ctx)) {
    return fail("当前不在从者强化选择页（未见所持栏位锚点）");
  }
  const header = readHeldServantsHeader(ctx);
  if (!header) {
    ctx.log("warn", "[所持栏位] 左上「持有从者」总数 OCR 失败");
  }
  const results = { exp: null, atk: null, hp: null };
  for (const tab of ["exp", "atk", "hp"]) {
    if (ctx.cancelled())
      return fail("已取消");
    if (!ensureTabActive(ctx, tab)) {
      return {
        ok: false,
        reason: "未能切换到所持栏位页签 " + tab,
        heldServantsTotal: header ? header.count : null,
        heldServantsCap: header ? header.cap : null,
        exp: results.exp,
        atkFou: results.atk,
        hpFou: results.hp
      };
    }
    const read = readActiveTab(ctx, tab);
    results[tab] = read;
    if (!read || !read.ok) {
      return {
        ok: false,
        reason: "所持栏位页签 " + tab + " 读数不完整",
        heldServantsTotal: header ? header.count : null,
        heldServantsCap: header ? header.cap : null,
        exp: results.exp,
        atkFou: results.atk,
        hpFou: results.hp
      };
    }
    ctx.log("info", "[所持栏位] " + tab + "=" + read.total + " (非零格=" + read.nonzero_cells + ", OCR=" + read.ocr_cells + ")");
  }
  return {
    ok: header !== null,
    reason: header ? "" : "持有从者总数 OCR 失败",
    heldServantsTotal: header ? header.count : null,
    heldServantsCap: header ? header.cap : null,
    exp: results.exp,
    atkFou: results.atk,
    hpFou: results.hp
  };
}
function exitEnhanceToMain(ctx) {
  try {
    for (let step = 0;step < 9; step++) {
      if (ctx.cancelled())
        return false;
      if (!refreshOk3(ctx))
        return false;
      if (isMainInterface(ctx))
        return true;
      const closeHit = ctx.match("stock/select_close", 0.01, R4.closeBtn);
      if (closeHit) {
        ctx.tapHit(closeHit);
        ctx.sleep(800);
        continue;
      }
      let sawClose = false;
      for (let i = 0;i < 20; i++) {
        ctx.sleep(350);
        if (ctx.cancelled())
          return false;
        if (!refreshOk3(ctx))
          continue;
        if (isMainInterface(ctx))
          return true;
        if (ctx.match("stock/select_close", 0.01, R4.closeBtn)) {
          sawClose = true;
          break;
        }
      }
      if (sawClose)
        continue;
      if (returnToMain(ctx, { maxSteps: 4, stepSleepMs: 800, refresh: refreshOk3 }))
        return true;
      break;
    }
    return refreshOk3(ctx) && isMainInterface(ctx);
  } catch (e) {
    ctx.log("warn", "[所持栏位] 退出强化页异常: " + String(e));
    return false;
  }
}

// games/fgo/flows/_shared/collection_count.ts
var ROW_PITCH_PX = 149;
class InstanceCounter {
  seen = new Map;
  prev = null;
  cumScroll = 0;
  id;
  pitchPx;
  constructor(idKey, pitchPx = ROW_PITCH_PX) {
    this.id = idKey;
    this.pitchPx = pitchPx;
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
      const dy = this.estimateShift(this.prev, hits, this.prevOrigins, origins);
      this.cumScroll += -dy;
    }
    this.prevOrigins = origins.slice();
    let added = 0;
    for (const h of hits) {
      const globalY = h.cy + this.cumScroll;
      const key = h.id + "|" + h.col + "|" + Math.round(globalY / this.pitchPx);
      if (!this.seen.has(key)) {
        this.seen.set(key, { ...h });
        added++;
      }
    }
    this.prev = hits.slice();
    return added;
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
  reset() {
    this.seen.clear();
    this.prev = null;
    this.cumScroll = 0;
    this.prevOrigins = [];
  }
}

// games/fgo/flows/_shared/servant_detail.ts
function emptyExtracted() {
  return { skills: [0, 0, 0], append_skills: [0, 0, 0, 0, 0], skills_locked: [false, false, false], np_level: 0 };
}
function stripSpaces(s) {
  return s.replace(/[\s\u3000]/g, "");
}
function contains(hay, needle) {
  return hay.indexOf(needle) >= 0;
}
function numberAfter(ns, keyword) {
  const p = ns.indexOf(keyword);
  if (p < 0)
    return null;
  let i = p + keyword.length;
  const limit = Math.min(ns.length, i + 3);
  while (i < limit && (ns[i] < "0" || ns[i] > "9"))
    i++;
  if (i >= ns.length || ns[i] < "0" || ns[i] > "9")
    return null;
  let v = 0;
  let digits = 0;
  while (i < ns.length && ns[i] >= "0" && ns[i] <= "9" && digits < 3) {
    v = v * 10 + (ns.charCodeAt(i) - 48);
    i++;
    digits++;
  }
  return v;
}
function parseSlotLabel(ns) {
  if (!ns.startsWith("技能"))
    return 0;
  const rest = ns.slice(2);
  if (rest.length === 0)
    return 0;
  const c = rest[0];
  if (c < "1" || c > "5")
    return 0;
  if (rest.length >= 2 && rest[1] >= "0" && rest[1] <= "9")
    return 0;
  return c.charCodeAt(0) - 48;
}
function parseNpFraction(s) {
  for (let i = 0;i + 2 < s.length; i++) {
    const c = s[i];
    if (c < "1" || c > "5" || s[i + 1] !== "/" || s[i + 2] !== "5")
      continue;
    if (i > 0 && s[i - 1] >= "0" && s[i - 1] <= "9")
      continue;
    if (i + 3 < s.length && s[i + 3] >= "0" && s[i + 3] <= "9")
      continue;
    return c.charCodeAt(0) - 48;
  }
  return 0;
}
function hasBracket(s) {
  return s.indexOf("[") >= 0 || s.indexOf("]") >= 0 || s.indexOf("【") >= 0 || s.indexOf("】") >= 0;
}
function normalizeLevel(level, cap) {
  if (cap >= 100 && level < 100 && level + 100 <= cap)
    return level + 100;
  return level;
}
function extractLines(lines) {
  const out = emptyExtracted();
  let state = "none";
  let curSlot = 0;
  for (let i = 0;i < lines.length; i++) {
    if (lines[i].length === 0)
      continue;
    const ns = stripSpaces(lines[i]);
    if (ns.length === 0)
      continue;
    if (contains(ns, "持有技能") || contains(ns, "有技能") && !contains(ns, "强化") && !contains(ns, "发动")) {
      state = "active";
      curSlot = 0;
      continue;
    }
    if (contains(ns, "职阶技能") || contains(ns, "阶技能")) {
      if (!contains(ns, "强化") && !contains(ns, "解放")) {
        state = "class_skill";
        curSlot = 0;
        continue;
      }
    }
    if (contains(ns, "追加技能") || contains(ns, "加技能")) {
      if (!contains(ns, "强化") && !contains(ns, "前往") && !contains(ns, "解放") && !contains(ns, "开放条件") && ns.length <= 12) {
        state = "append";
        curSlot = 0;
        continue;
      }
    }
    if (ns === "宝具" || ns === "具" || ns === "宝贝") {
      state = "other";
      curSlot = 0;
      continue;
    }
    if (contains(ns, "前往追加技能强化") || contains(ns, "进行追加技能的解放")) {
      if (state !== "other") {
        state = "append";
        curSlot = 0;
      }
      continue;
    }
    if (contains(ns, "开放条件")) {
      const ownLock = contains(ns, "灵基再临") || contains(ns, "再临突破") || contains(ns, "突破第");
      let nextIsOwnLock = ownLock;
      let nextIsAppend = false;
      if (!ownLock) {
        let looked = 0;
        for (let k = i + 1;k < lines.length && looked < 2; k++) {
          const nsx = stripSpaces(lines[k]);
          if (nsx.length === 0)
            continue;
          looked++;
          if (contains(nsx, "灵基再临") || contains(nsx, "再临突破") || contains(nsx, "突破第")) {
            nextIsOwnLock = true;
            break;
          }
          if (contains(nsx, "追加技能强化") || contains(nsx, "追加技能的解放") || contains(nsx, "解放")) {
            nextIsAppend = true;
            break;
          }
        }
      }
      if (nextIsOwnLock || state === "active") {
        if (state === "active" && curSlot >= 1 && curSlot <= 3)
          out.skills_locked[curSlot - 1] = true;
        continue;
      }
      if (state !== "other" && nextIsAppend) {
        state = "append";
        curSlot = 0;
      }
      continue;
    }
    if (state !== "active" && state !== "append")
      continue;
    let slot = parseSlotLabel(ns);
    let consumedNext = false;
    if (slot === 0 && (ns === "技能" || ns === "技") && i + 1 < lines.length) {
      const ns2 = stripSpaces(lines[i + 1]);
      if (ns2.length === 1 && ns2[0] >= "1" && ns2[0] <= "5") {
        slot = ns2.charCodeAt(0) - 48;
        consumedNext = true;
      }
    }
    if (slot !== 0) {
      if (state === "active" && slot > 3)
        state = "append";
      if (state === "active" && slot <= 3)
        curSlot = slot;
      else if (state === "append" && slot <= 5)
        curSlot = slot;
      else
        curSlot = 0;
      if (curSlot !== 0 && ns.length > 2) {
        const lv = numberAfter(ns.slice(2), "等级");
        if (lv !== null && lv >= 1 && lv <= 10) {
          if (state === "active" && curSlot <= 3) {
            if (out.skills[curSlot - 1] === 0)
              out.skills[curSlot - 1] = lv;
          } else if (state === "append" && curSlot <= 5) {
            if (out.append_skills[curSlot - 1] === 0)
              out.append_skills[curSlot - 1] = lv;
          }
        }
      }
      if (consumedNext)
        i++;
      continue;
    }
    if (curSlot === 0)
      continue;
    if (hasBracket(ns))
      continue;
    const lv = numberAfter(ns, "等级");
    if (lv === null || lv < 1 || lv > 10)
      continue;
    if (state === "active" && curSlot <= 3) {
      if (out.skills[curSlot - 1] === 0)
        out.skills[curSlot - 1] = lv;
    } else if (state === "append" && curSlot <= 5) {
      if (out.append_skills[curSlot - 1] === 0)
        out.append_skills[curSlot - 1] = lv;
    }
  }
  for (let i = 0;i < lines.length; i++) {
    if (lines[i].length === 0)
      continue;
    const ns = stripSpaces(lines[i]);
    const p = ns.indexOf("宝具等级");
    if (p < 0)
      continue;
    const v = parseNpFraction(ns.slice(p + 4));
    if (v !== 0) {
      out.np_level = v;
      break;
    }
    for (let j = i + 1;j < lines.length && j <= i + 3; j++) {
      const ns2 = stripSpaces(lines[j]);
      if (ns2.length === 0)
        continue;
      const v2 = parseNpFraction(ns2);
      if (v2 !== 0) {
        out.np_level = v2;
        break;
      }
    }
    if (out.np_level !== 0)
      break;
  }
  if (out.np_level === 0) {
    for (let i = 0;i < lines.length; i++) {
      if (lines[i].length === 0)
        continue;
      const ns = stripSpaces(lines[i]);
      if (!contains(ns, "能量条") && !contains(ns, "最大值100") && !contains(ns, "最大值10"))
        continue;
      for (let back = 1;back <= 16 && back <= i; back++) {
        const v = parseNpFraction(stripSpaces(lines[i - back]));
        if (v !== 0) {
          out.np_level = v;
          break;
        }
      }
      if (out.np_level !== 0)
        break;
    }
  }
  return out;
}
function firstFraction(text) {
  for (let i = 0;i < text.length; i++) {
    const c = text[i];
    if (c < "0" || c > "9")
      continue;
    let a = 0;
    let da = 0;
    let j = i;
    while (j < text.length && text[j] >= "0" && text[j] <= "9" && da < 4) {
      a = a * 10 + (text.charCodeAt(j) - 48);
      j++;
      da++;
    }
    let k = j;
    while (k < text.length && (text[k] === " " || text[k] === "\t"))
      k++;
    if (k < text.length && text[k] === "/") {
      k++;
      while (k < text.length && (text[k] === " " || text[k] === "\t"))
        k++;
      let b = 0;
      let db = 0;
      while (k < text.length && text[k] >= "0" && text[k] <= "9" && db < 4) {
        b = b * 10 + (text.charCodeAt(k) - 48);
        k++;
        db++;
      }
      if (da > 0 && db > 0)
        return [a, b];
    }
    i = j - 1;
  }
  return null;
}
var LEVEL_CAPS = new Set([20, 25, 30, 35, 40, 50, 60, 70, 80, 90]);
function fallbackLevel(lines) {
  for (const raw of lines) {
    const ns = stripSpaces(raw);
    const f = firstFraction(ns);
    if (!f)
      continue;
    if (f[0] < 0 || f[0] > f[1] || f[1] > 120)
      continue;
    const capOk = LEVEL_CAPS.has(f[1]) || f[1] >= 100 && f[1] <= 120 && f[1] % 2 === 0;
    if (!capOk)
      continue;
    if (f[0] === 0 && f[1] < 100)
      continue;
    return f;
  }
  return null;
}
function skillsReadable(e) {
  for (let i = 0;i < 3; i++) {
    if (e.skills[i] <= 0 && !e.skills_locked[i])
      return false;
  }
  return true;
}

// games/fgo/flows/_shared/servant_detail_capture.ts
var PANEL_ROI = { x: 530, y: 165, w: 690, h: 545 };
var DETAIL_TAB_ROI = { x: 480, y: 80, w: 800, h: 110 };
var LEVEL_ROIS = [
  { x: 760, y: 215, w: 330, h: 78 },
  { x: 800, y: 215, w: 290, h: 78 },
  { x: 830, y: 215, w: 260, h: 78 }
];
var BOND_ROIS = [
  { x: 745, y: 440, w: 280, h: 80 },
  { x: 745, y: 495, w: 280, h: 75 }
];
var BACK_ROI = { x: 0, y: 0, w: 230, h: 100 };
function refreshOk4(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}
function matchDetailTab(ctx) {
  return ctx.match("inventory/detail_tab_ability", 0.14, DETAIL_TAB_ROI) !== null;
}
function openDetailPage(ctx, name, tapTarget) {
  for (let attempt = 0;attempt < 2; attempt++) {
    if (!refreshOk4(ctx))
      return false;
    if (matchDetailTab(ctx))
      return true;
    if (!smallIconsVisible(ctx)) {
      ctx.log("warn", "打开详情前不在小图标灵基一览列表，跳过 " + name);
      return false;
    }
    ctx.log("debug", "点击从者卡 " + name);
    tapTarget();
    for (let tries = 0;tries < 20; tries++) {
      if (ctx.cancelled())
        return false;
      ctx.sleep(180);
      if (!refreshOk4(ctx))
        return false;
      if (matchDetailTab(ctx))
        return true;
    }
  }
  return false;
}
function closeDetailToList(ctx) {
  for (let tries = 0;tries < 18; tries++) {
    if (ctx.cancelled())
      return false;
    if (smallIconsVisible(ctx))
      return true;
    const closeHit = ctx.match("close", 0.05, BACK_ROI) ?? ctx.match("enhance/detail_close", 0.08, BACK_ROI) ?? findBack(ctx, { backThreshold: 0.03 });
    if (closeHit)
      ctx.tapHit(closeHit);
    ctx.sleep(180);
    if (!refreshOk4(ctx))
      return false;
  }
  return smallIconsVisible(ctx);
}
function readDetailLevel(ctx) {
  for (let attempt = 0;attempt < 6; attempt++) {
    if (attempt > 0) {
      ctx.sleep(240);
      if (!refreshOk4(ctx))
        return null;
    }
    for (const roi of LEVEL_ROIS) {
      let text = "";
      try {
        text = ctx.ocr(roi);
      } catch (e) {
        continue;
      }
      const f = fallbackLevel([text]);
      if (f && f[0] <= f[1])
        return f;
    }
  }
  return null;
}
function readDetailBond(ctx) {
  for (const roi of BOND_ROIS) {
    let text = "";
    try {
      text = ctx.ocr(roi);
    } catch (e) {
      continue;
    }
    const f = firstFraction(text);
    if (f && f[0] >= 1 && f[0] <= 15 && f[1] >= 10 && f[1] <= 15)
      return f[0];
  }
  return 0;
}
function detailRecordValid(r) {
  return r.level > 0 && r.np_level > 0 && skillsReadable(r);
}
function captureServantDetail(ctx, targetId, tapTarget) {
  if (!openDetailPage(ctx, targetId, tapTarget)) {
    ctx.log("error", "未能打开从者详情 " + targetId + "，跳过该名");
    return null;
  }
  ctx.sleep(120);
  if (!refreshOk4(ctx))
    return null;
  let levelOpt = readDetailLevel(ctx);
  const bondLevel = readDetailBond(ctx);
  const lines = [];
  let samePanel = 0;
  for (let step = 0;step < 24; step++) {
    if (ctx.cancelled())
      return null;
    let panelLines = [];
    try {
      panelLines = ctx.ocrLines(PANEL_ROI).map((l) => l.text);
    } catch (e) {
      ctx.log("warn", "详情页面板 OCR 失败，停止滚动（已收集文本继续解析）");
      break;
    }
    for (const t of panelLines)
      lines.push(t);
    if (extractLines(lines).np_level > 0)
      break;
    const before = ctx.snapshot(PANEL_ROI);
    ctx.swipe(1000 / 1280, 620 / 720, 1000 / 1280, 140 / 720, 260, 110);
    ctx.sleep(90);
    if (!refreshOk4(ctx))
      return null;
    if (ctx.diffRatio(before, PANEL_ROI) <= 0.015)
      samePanel++;
    else
      samePanel = 0;
    if (samePanel >= 2)
      break;
  }
  const ex = extractLines(lines);
  const detLevel = fallbackLevel(lines);
  if (detLevel)
    levelOpt = detLevel;
  const record = {
    level: levelOpt ? normalizeLevel(levelOpt[0], levelOpt[1]) : 0,
    level_cap: levelOpt ? levelOpt[1] : 0,
    bond_level: bondLevel,
    np_level: ex.np_level,
    skills: ex.skills,
    append_skills: ex.append_skills,
    skills_locked: ex.skills_locked
  };
  ctx.log("debug", "roster " + targetId + ": Lv." + record.level + "/" + record.level_cap + " NP" + record.np_level + " 技能[" + record.skills.join(",") + "] 追加[" + record.append_skills.join(",") + "] 羁绊" + record.bond_level);
  const closed = closeDetailToList(ctx);
  if (!closed)
    ctx.log("error", "关闭从者详情返回列表失败 " + targetId);
  return { record, closed };
}

// games/fgo/flows/bag_scan/flow.ts
var LIST_REGION = { x: 70, y: 165, w: 1160, h: 530 };
var ARCHIVE_LIST_REGION = { x: 50, y: 160, w: 1000, h: 560 };
var ARCHIVE_EMPTY_ROI = { x: 100, y: 380, w: 900, h: 140 };
var ARCHIVE_COL_X = [80, 212, 344, 476, 608, 744, 876];
var ARCHIVE_TAB_COUNT_ROIS = {
  servant: { x: 14, y: 126, w: 168, h: 32 },
  equip: { x: 202, y: 126, w: 168, h: 32 }
};
var AUDIT_FILE = "collection_audit.json";
var CHECKPOINT_FILE = "collection_checkpoint.json";
var SCAN_SWIPE = { y1: 575, y2: 275, ms: 700, holdMs: 220, sleepMs: 650 };
var EQUIP_EXP_SPECS = [
  { tpl: "equip_exp/dragon", id: "equip_exp_dragon", name: "礼装经验卡（紫龙）", rarity: 5, th: 0.08 },
  { tpl: "equip_exp/sun", id: "equip_exp_sun", name: "礼装经验卡（金阳）", rarity: 5, th: 0.08 },
  { tpl: "equip_exp/stairs", id: "equip_exp_stairs", name: "礼装经验卡（蓝阶）", rarity: 5, th: 0.08 },
  { tpl: "equip_exp/claw", id: "equip_exp_claw", name: "礼装经验卡（赤爪）", rarity: 5, th: 0.08 }
];
function refreshOk5(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}
function readTabCount(ctx, roi) {
  for (let i = 0;i < 3; i++) {
    try {
      const txt = ctx.ocr(roi);
      const pair = parseFractionPair(txt);
      if (pair)
        return pair;
    } catch (e) {}
    ctx.sleep(180);
    if (!refreshOk5(ctx))
      return null;
  }
  return null;
}
function normalizeHits(rawHits) {
  return rawHits.map((h) => ({
    id: typeof h.id === "string" ? h.id : "",
    name: typeof h.name === "string" ? h.name : undefined,
    className: typeof h.class === "string" ? h.class : undefined,
    rarity: typeof h.rarity === "number" ? h.rarity : undefined,
    collectionNo: typeof h.collection_no === "number" ? h.collection_no : undefined,
    score: typeof h.score === "number" ? h.score : undefined,
    template: typeof h.template === "string" ? h.template : undefined,
    cx: typeof h.cx === "number" ? h.cx : 0,
    cy: typeof h.cy === "number" ? h.cy : 0,
    col: typeof h.col === "number" ? h.col : 0,
    row: typeof h.row === "number" ? h.row : 0,
    hitId: typeof h.hitId === "number" ? h.hitId : undefined
  }));
}
function callPageScan(ctx, kind, layout, reuseFrame = false) {
  const args = { kind };
  if (layout)
    args.layout = layout;
  if (reuseFrame)
    args.reuse_frame = true;
  let raw = null;
  try {
    raw = ctx.callNative("fgo.collection-page-scan", JSON.stringify(args));
  } catch (e) {
    ctx.log("warn", "page-scan(" + kind + ") 调用失败: " + String(e));
    return null;
  }
  if (!raw || typeof raw !== "object")
    return null;
  const r = raw;
  if (typeof r.found !== "boolean" || !Array.isArray(r.hits))
    return null;
  if (!Array.isArray(r.origins))
    r.origins = [];
  r.hits = normalizeHits(r.hits);
  return r;
}
function verifyCell(ctx, id, cx, cy) {
  let raw = null;
  try {
    raw = ctx.callNative("fgo.collection-page-scan", JSON.stringify({ kind: "servants", reuse_frame: true, verify: { id, cx, cy } }));
  } catch (e) {
    return false;
  }
  if (!raw || typeof raw !== "object")
    return false;
  const r = raw;
  return r.found === true && r.matched === true;
}
function waitRegionSettled(ctx, region, maxTries = 4) {
  for (let i = 0;i < maxTries; i++) {
    const snap = ctx.snapshot(region);
    ctx.sleep(200);
    if (!refreshOk5(ctx))
      return false;
    if (ctx.diffRatio(snap, region) < 0.015)
      return true;
  }
  return false;
}
function settledScan(ctx, kind, region, layout) {
  waitRegionSettled(ctx, region);
  let res = callPageScan(ctx, kind, layout, true);
  for (let attempt = 0;attempt < 2 && res && res.found && (res.hits?.length ?? 0) <= 2; attempt++) {
    ctx.sleep(240);
    if (!refreshOk5(ctx))
      break;
    waitRegionSettled(ctx, region, 2);
    res = callPageScan(ctx, kind, layout, true);
    ctx.log("debug", "scan " + kind + " 低命中重试 " + (attempt + 1) + ": hits=" + (res?.hits?.length ?? 0));
  }
  if (!res || !res.found)
    return { found: false, hits: [], origins: [] };
  ctx.log("debug", "scan " + kind + (layout ? "(" + layout + ")" : "") + ": hits=" + (res.hits?.length ?? 0) + " origins=" + (res.origins ?? []).slice(0, 4).join(","));
  return { found: true, hits: res.hits ?? [], origins: res.origins ?? [] };
}
function swipeScanDown(ctx, x = 1204) {
  ctx.swipe(x / 1280, SCAN_SWIPE.y1 / 720, x / 1280, SCAN_SWIPE.y2 / 720, SCAN_SWIPE.ms, SCAN_SWIPE.holdMs);
}
function thumbNearBottom(ctx) {
  for (const y of [668, 684, 698]) {
    const c = ctx.avgColor({ x: 1238, y, w: 36, h: 12 });
    if (c.r > 120 && c.g > 130)
      return true;
  }
  return false;
}
function ensureTopBySwipes(ctx, region, guard) {
  let still = 0;
  for (let i = 0;i < 12; i++) {
    if (ctx.cancelled())
      return false;
    const before = ctx.snapshot(region);
    ctx.swipe(640 / 1280, 200 / 720, 640 / 1280, 560 / 720, 380);
    ctx.sleep(500);
    if (!refreshOk5(ctx))
      return false;
    if (!guard())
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
function tabSelectedOrange(ctx, roi) {
  const c = ctx.avgColor(roi);
  return c.r > 140 && c.r - c.b > 35;
}
function scanListPages(ctx, opts) {
  let pages = 0;
  let firstPageHits = 0;
  let stillStreak = 0;
  let nullStreak = 0;
  let zeroAddedStreak = 0;
  let positiveZeroStreak = 0;
  while (pages < opts.maxPages && !ctx.cancelled()) {
    if (!refreshOk5(ctx))
      return { complete: false, pages, firstPageHits, failed: true };
    if (!opts.guard()) {
      ctx.log("warn", opts.label + " 页面守卫丢失（" + opts.guardLabel + "），停该段扫描");
      return { complete: false, pages, firstPageHits, failed: true };
    }
    const scan = settledScan(ctx, opts.kind, opts.region, opts.layout);
    if (!scan.found) {
      nullStreak++;
      if (pages === 0 && nullStreak >= 3) {
        ctx.log("warn", opts.label + " 未识别到网格相位（no_grid），停该段");
        return { complete: false, pages, firstPageHits, failed: true };
      }
      if (nullStreak >= 8) {
        ctx.log("error", opts.label + " 连续 8 次未识别到网格相位，停该段");
        return { complete: false, pages, firstPageHits, failed: true };
      }
      ctx.sleep(600);
      continue;
    }
    nullStreak = 0;
    const hits = scan.hits;
    const pseudoHits = [];
    if (opts.pseudo) {
      for (const spec of opts.pseudo) {
        for (const h of ctx.matchAll(spec.tpl, spec.th, opts.region, 64)) {
          pseudoHits.push({
            id: spec.id,
            name: spec.name,
            rarity: spec.rarity,
            collectionNo: 0,
            score: h.score,
            template: spec.tpl,
            cx: h.x,
            cy: h.y,
            col: Math.round((h.x - (opts.colX0 ?? 80)) / (opts.colPitch ?? 132)),
            row: 0
          });
        }
      }
    }
    const added = opts.counter.addFrame([...hits, ...pseudoHits], scan.origins);
    if (added === 0)
      zeroAddedStreak++;
    else
      zeroAddedStreak = 0;
    if (added === 0 && hits.length + pseudoHits.length > 0)
      positiveZeroStreak++;
    else if (added > 0 || hits.length + pseudoHits.length === 0)
      positiveZeroStreak = 0;
    if (pages === 0) {
      firstPageHits = hits.length + pseudoHits.length;
      if (firstPageHits === 0 && !opts.firstPageZeroOk) {
        ctx.log("error", opts.label + " 首屏零命中（筛选或布局异常），停该段");
        return { complete: false, pages, firstPageHits, failed: true };
      }
    }
    if (opts.onPageHits && !opts.onPageHits(hits)) {
      return { complete: false, pages: pages + 1, firstPageHits, failed: true };
    }
    pages++;
    const before = ctx.snapshot(opts.region);
    swipeScanDown(ctx, opts.swipeX);
    ctx.sleep(SCAN_SWIPE.sleepMs);
    if (!refreshOk5(ctx))
      return { complete: false, pages, firstPageHits, failed: true };
    if (isRegionStill(ctx, before, opts.region, 0.012))
      stillStreak++;
    else
      stillStreak = 0;
    const atBottom = isScrollbarAtBottom(ctx) || thumbNearBottom(ctx);
    if (stillStreak >= 2 || positiveZeroStreak >= 3 || atBottom && zeroAddedStreak >= 2) {
      return { complete: true, pages, firstPageHits, failed: false };
    }
    if (zeroAddedStreak >= 4 && stillStreak === 0) {
      ctx.log("warn", opts.label + " 连续 " + zeroAddedStreak + " 页零新增且画面仍在滚动（识别异常），该段不完整");
      return { complete: false, pages, firstPageHits, failed: true };
    }
  }
  ctx.log("warn", opts.label + " 未在页数上限内确认到底，标记不完整");
  return { complete: false, pages, firstPageHits, failed: false };
}
function scanArchiveFouCount(ctx, maxPages, guard) {
  if (!refreshOk5(ctx) || !guard())
    return { total: 0, exact: false, pages: 0, complete: false };
  if (ctx.match("archive/empty_text", 0.15, ARCHIVE_EMPTY_ROI) !== null) {
    return { total: 0, exact: true, pages: 1, complete: true };
  }
  const fouCounter = new InstanceCounter("archive_fou_slots");
  let pages = 0;
  let stillStreak = 0;
  let zeroAdded = 0;
  let singleScreen = false;
  while (pages < maxPages && !ctx.cancelled()) {
    if (!refreshOk5(ctx) || !guard())
      return { total: fouCounter.total, exact: false, pages, complete: false };
    waitRegionSettled(ctx, ARCHIVE_LIST_REGION, 3);
    const hits = [];
    const rowY0s = [170, 319, 468, 617];
    for (let r = 0;r < rowY0s.length; r++) {
      const y0 = rowY0s[r];
      for (let c = 0;c < ARCHIVE_COL_X.length; c++) {
        const x0 = ARCHIVE_COL_X[c];
        const h = Math.min(82, 708 - (y0 + 18));
        if (h < 30)
          continue;
        const st = ctx.imageStats({ x: x0 + 18, y: y0 + 18, w: 86, h });
        const avg = ctx.avgColor({ x: x0 + 18, y: y0 + 18, w: 86, h });
        const isEmpty = avg.b - avg.r > 40 && st.meanSat < 0.45 && st.meanLuma > 100 && st.meanLuma < 175;
        if (isEmpty)
          continue;
        const bucket = avg.r > avg.b + 15 ? "atk" : "hp";
        hits.push({
          id: "fou_" + bucket,
          cx: x0 + 61,
          cy: y0 + 61,
          col: c,
          row: r
        });
      }
    }
    if (pages === 0 && hits.length < 28)
      singleScreen = true;
    const added = fouCounter.addFrame(hits, []);
    if (added === 0)
      zeroAdded++;
    else
      zeroAdded = 0;
    pages++;
    if (singleScreen && hits.length < 28) {
      return { total: hits.length, exact: true, pages: 1, complete: true };
    }
    const before = ctx.snapshot(ARCHIVE_LIST_REGION);
    swipeScanDown(ctx, 550);
    ctx.sleep(SCAN_SWIPE.sleepMs);
    if (!refreshOk5(ctx))
      return { total: fouCounter.total, exact: false, pages, complete: false };
    if (isRegionStill(ctx, before, ARCHIVE_LIST_REGION, 0.012))
      stillStreak++;
    else
      stillStreak = 0;
    if (stillStreak >= 2 || zeroAdded >= 3) {
      return { total: fouCounter.total, exact: true, pages, complete: true };
    }
  }
  return { total: fouCounter.total, exact: false, pages, complete: false };
}
function loadCheckpoint(ctx, enabled) {
  if (!enabled)
    return {};
  try {
    const raw = ctx.readData(CHECKPOINT_FILE);
    if (!raw)
      return {};
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === "object" && parsed.details && typeof parsed.details === "object") {
      const kept = {};
      let dropped = 0;
      for (const [id, rec] of Object.entries(parsed.details)) {
        if (rec && rec.np_level > 0 && rec.level > 0)
          kept[id] = rec;
        else
          dropped++;
      }
      ctx.log("info", "从检查点恢复 " + Object.keys(kept).length + " 名已读详情" + (dropped > 0 ? "（丢弃 " + dropped + " 条不完整重读）" : ""));
      return kept;
    }
  } catch (e) {
    ctx.log("warn", "检查点解析失败，忽略: " + String(e));
  }
  return {};
}
function writeCheckpoint(ctx, details) {
  try {
    ctx.writeData(CHECKPOINT_FILE, JSON.stringify({ version: 1, details }));
  } catch (e) {
    ctx.log("warn", "检查点写入失败: " + String(e));
  }
}
function runBagScan(ctx) {
  const rawOpts = ctx.options;
  const o = rawOpts && typeof rawOpts.opts === "object" && rawOpts.opts !== null ? rawOpts.opts : rawOpts;
  const opts = {
    scanHeld: asBool(o.scan_held, true),
    scanArchive: asBool(o.scan_archive, true),
    scanItems: asBool(o.scan_items, true),
    includeDetail: asBool(o.include_detail, true),
    minRarity: clamp(asInt(o.min_rarity, 1), 1, 5),
    maxPages: Math.max(1, asInt(o.max_pages, 400)),
    resume: asBool(o.resume, true)
  };
  const notes = [
    "筛选口径：前置按种类隔离（从者页签筛「从者/芙芙」；礼装页签排除「经验值礼装」）；所持种火/芙芙直读从者强化选择页右侧「所持栏位」三页签 8×5 矩阵"
  ];
  const details = loadCheckpoint(ctx, opts.resume);
  const failedDetailIds = new Set;
  let detailAborted = false;
  let doneSinceCheckpoint = 0;
  let heldStock = null;
  let heldServantsTab = null;
  let heldEquipsTab = null;
  let heldEquipExpEmpty = false;
  let archiveServantsTab = null;
  let archiveEquipsTab = null;
  let archiveFouTotal = 0;
  let archiveFouExact = false;
  let archiveEmbersTotal = 0;
  let archiveMaterialsTotal = 0;
  let archiveEquipExpTotal = 0;
  const heldCounter = new InstanceCounter("held_servants");
  const heldEquipCounter = new InstanceCounter("held_equips");
  const heldEquipExpCounter = new InstanceCounter("held_equip_exp", 142);
  const archiveCounter = new InstanceCounter("archive_servants");
  const archiveEquipCounter = new InstanceCounter("archive_equips", 142);
  const sections = {
    held_stock: false,
    held_servants: false,
    held_equips: false,
    detail: false,
    archive_servants: false,
    archive_equips: false,
    archive_embers: false,
    items: false
  };
  const capturePageDetails = (pageHits) => {
    let queue = [];
    const queuedIds = new Set;
    for (const h of pageHits) {
      if ((h.rarity ?? 0) < opts.minRarity)
        continue;
      if (details[h.id] || failedDetailIds.has(h.id) || queuedIds.has(h.id))
        continue;
      queuedIds.add(h.id);
      queue.push(h);
    }
    if (queue.length === 0)
      return true;
    queue.sort((a, b) => a.cy - b.cy || a.cx - b.cx);
    let needVerify = false;
    while (queue.length > 0 && !ctx.cancelled()) {
      let target = queue[0];
      if (needVerify) {
        if (!refreshOk5(ctx) || !smallIconsVisible(ctx) || filterModalOpen(ctx)) {
          ctx.log("error", "详情返回后不在灵基一览列表，停详情段");
          writeCheckpoint(ctx, details);
          detailAborted = true;
          return false;
        }
        if (!verifyCell(ctx, target.id, target.cx, target.cy)) {
          ctx.log("warn", "单格锚点核对未匹配(" + target.id + ")，重扫当页视口刷新坐标");
          const rescan = settledScan(ctx, "servants", LIST_REGION);
          if (!rescan.found) {
            detailAborted = true;
            return false;
          }
          const refreshed = [];
          const seen = new Set;
          for (const h of rescan.hits) {
            if ((h.rarity ?? 0) < opts.minRarity)
              continue;
            if (details[h.id] || failedDetailIds.has(h.id) || seen.has(h.id))
              continue;
            seen.add(h.id);
            refreshed.push(h);
          }
          refreshed.sort((a, b) => a.cy - b.cy || a.cx - b.cx);
          queue = refreshed;
          needVerify = false;
          if (queue.length === 0)
            break;
          target = queue[0];
        }
      }
      const tap = () => {
        ctx.tapRoi({ x: target.cx, y: target.cy, w: 1, h: 1 });
      };
      let cap = captureServantDetail(ctx, target.id, tap);
      if (cap && cap.closed && !detailRecordValid(cap.record)) {
        ctx.log("warn", "详情字段不完整（" + target.id + " Lv" + cap.record.level + " NP" + cap.record.np_level + "），重开补扫一次");
        cap = captureServantDetail(ctx, target.id, tap);
      }
      if (cap && !cap.closed) {
        if (!details[target.id])
          details[target.id] = cap.record;
        writeCheckpoint(ctx, details);
        detailAborted = true;
        return false;
      }
      if (cap) {
        details[target.id] = cap.record;
        doneSinceCheckpoint++;
        if (doneSinceCheckpoint >= 10) {
          doneSinceCheckpoint = 0;
          writeCheckpoint(ctx, details);
          try {
            ctx.checkpoint({ phase: "detail", done: Object.keys(details).length });
          } catch (e) {}
        }
      } else {
        failedDetailIds.add(target.id);
        ctx.log("warn", "详情读取失败，标记不完整: " + target.id);
      }
      queue.shift();
      needVerify = true;
    }
    return true;
  };
  try {
    if (opts.scanHeld) {
      if (enterEnhanceServantSelect(ctx)) {
        heldStock = readEnhanceStock(ctx);
        sections.held_stock = heldStock.ok;
        if (heldStock.ok) {
          ctx.log("info", "所持栏位读取完成: 持有从者=" + heldStock.heldServantsTotal + " 种火=" + (heldStock.exp?.total ?? 0) + " ATK芙芙=" + (heldStock.atkFou?.total ?? 0) + " HP芙芙=" + (heldStock.hpFou?.total ?? 0));
        } else {
          ctx.log("warn", "所持栏位读取不完整: " + heldStock.reason);
          notes.push("所持栏位读取失败/不完整: " + heldStock.reason);
        }
        const exited = exitEnhanceToMain(ctx);
        if (!exited) {
          ctx.log("warn", "未能从强化选择页退回主界面");
          notes.push("强化选择页退出失败");
        }
      } else {
        ctx.log("warn", "未能进入从者强化选择页，跳过所持栏位直读");
        notes.push("未能进入从者强化选择页，未读取所持栏位矩阵");
      }
      if (refreshOk5(ctx) && stockSidebarVisible(ctx)) {
        ctx.log("error", "仍停留在从者强化选择页，拒绝误进灵基一览段");
        notes.push("仍停留在从者强化选择页，跳过灵基一览");
      } else if (!enterServantList(ctx) || stockSidebarVisible(ctx) || archiveTitleVisible(ctx)) {
        ctx.log("error", "未能进入灵基一览小图标页，所持段跳过");
        notes.push("未能进入灵基一览，所持从者/礼装/详情未扫");
      } else {
        if (refreshOk5(ctx)) {
          heldServantsTab = readTabCount(ctx, INV_TAB_COUNT_ROIS.servant);
          heldEquipsTab = readTabCount(ctx, INV_TAB_COUNT_ROIS.equip);
          ctx.log("info", "灵基一览顶部总数: 从者=" + (heldServantsTab ? heldServantsTab.count + "/" + heldServantsTab.cap : "未读出") + " 礼装=" + (heldEquipsTab ? heldEquipsTab.count + "/" + heldEquipsTab.cap : "未读出"));
        }
        const fRes = applyServantKindFilter(ctx, "servant", "盘点·所持从者");
        if (!fRes.ok) {
          ctx.log("error", "所持从者筛选失败: " + fRes.reason);
          notes.push("所持从者前置筛选失败: " + fRes.reason);
        } else if (!ensureListTop(ctx)) {
          ctx.log("error", "所持从者页回顶失败");
          notes.push("所持从者页回顶失败");
        } else {
          const r = scanListPages(ctx, {
            kind: "servants",
            colX0: 83,
            colPitch: 140,
            counter: heldCounter,
            guard: () => smallIconsVisible(ctx) && !filterModalOpen(ctx),
            guardLabel: "小图标列表",
            maxPages: opts.maxPages,
            firstPageZeroOk: false,
            region: LIST_REGION,
            label: "[盘点·所持从者]",
            onPageHits: opts.includeDetail ? capturePageDetails : undefined
          });
          const expectedServ = heldStock?.heldServantsTotal ?? null;
          const copiesOk = expectedServ === null || heldCounter.total === expectedServ;
          if (!copiesOk) {
            ctx.log("warn", "校验差异：所持从者实扫副本=" + heldCounter.total + " vs 持有从者=" + expectedServ + "（差 " + (expectedServ - heldCounter.total) + "）");
            notes.push("所持从者副本校验差异：实扫 " + heldCounter.total + " vs 持有从者 " + expectedServ + "（差异可能含图鉴缺头像模板的新从者，保持 fail-closed 不猜 ID）");
          }
          sections.held_servants = r.complete && copiesOk;
          if (opts.includeDetail) {
            sections.detail = !detailAborted && failedDetailIds.size === 0 && r.complete;
            if (!detailAborted)
              writeCheckpoint(ctx, details);
            ctx.log("info", "详情原地扫描完成: 已读=" + Object.keys(details).length + " 失败=" + failedDetailIds.size + " 完整=" + sections.detail);
          } else {
            notes.push("include_detail=false，未读从者详情");
          }
          ctx.log("info", "所持从者扫描完成: 页=" + r.pages + " 种类=" + heldCounter.countsById().size + " 副本=" + heldCounter.total + " 完整=" + sections.held_servants);
        }
        if (smallIconsVisible(ctx) && switchToEquipPage(ctx)) {
          const ef = applyEquipKindFilter(ctx, "real", "盘点·所持礼装");
          if (!ef.ok) {
            ctx.log("warn", "所持礼装筛选失败: " + ef.reason);
            notes.push("所持礼装筛选失败: " + ef.reason);
          } else if (!ensureListTop(ctx)) {
            ctx.log("warn", "所持礼装页回顶失败");
            notes.push("所持礼装页回顶失败");
          } else {
            const er = scanListPages(ctx, {
              kind: "equips",
              colX0: 83,
              colPitch: 140,
              counter: heldEquipCounter,
              guard: () => smallIconsVisible(ctx) && !filterModalOpen(ctx),
              guardLabel: "小图标列表",
              maxPages: opts.maxPages,
              firstPageZeroOk: true,
              region: LIST_REGION,
              label: "[盘点·所持礼装]"
            });
            sections.held_equips = er.complete;
            ctx.log(er.complete ? "info" : "warn", "所持真礼装扫描完成: 页=" + er.pages + " 种类=" + heldEquipCounter.countsById().size + " 副本=" + heldEquipCounter.total + " 完整=" + er.complete);
            if (!er.complete) {
              notes.push("所持真礼装扫描不完整（EquipFaces 未覆盖的 3★ 等卡面或识别异常），实扫副本=" + heldEquipCounter.total);
            }
          }
          const exf = applyEquipKindFilter(ctx, "exp", "盘点·所持礼装经验卡");
          if (exf.ok) {
            ctx.sleep(250);
            refreshOk5(ctx);
            if (ctx.match("archive/empty_text", 0.15, ARCHIVE_EMPTY_ROI) !== null) {
              heldEquipExpEmpty = true;
            } else {
              const exr = scanListPages(ctx, {
                kind: "equips",
                pseudo: EQUIP_EXP_SPECS,
                colX0: 83,
                colPitch: 140,
                counter: heldEquipExpCounter,
                guard: () => smallIconsVisible(ctx) && !filterModalOpen(ctx),
                guardLabel: "小图标列表",
                maxPages: 12,
                firstPageZeroOk: true,
                region: LIST_REGION,
                label: "[盘点·所持礼装经验卡]"
              });
              ctx.log("info", "所持礼装经验卡扫描: 页=" + exr.pages + " 命中=" + heldEquipExpCounter.total);
              if (heldEquipExpCounter.total === 0 && !heldEquipExpEmpty) {
                notes.push("所持经验值礼装未命中任何模板（equip_exp 模板采自保管室卡面，未适配所持页卡面），经验卡数量未计入");
              }
            }
          } else if (!heldEquipExpEmpty) {
            notes.push("所持经验值礼装筛选未成功，经验卡数量未计入");
          }
        } else {
          ctx.log("warn", "未能切到礼装页，所持礼装段跳过");
          notes.push("礼装页切换失败，所持礼装未扫");
        }
      }
    }
    if (opts.scanArchive) {
      const nav = openArchive(ctx, { direction: "toHeld", label: "盘点·保管室" });
      if (!nav.ok) {
        ctx.log("warn", "保管室导航失败: " + nav.reason);
        notes.push("保管室未进入：" + nav.reason);
      } else {
        const guard = () => archiveTitleVisible(ctx) && !filterModalOpen(ctx);
        if (!tabSelectedOrange(ctx, { x: 14, y: 98, w: 168, h: 61 })) {
          ctx.tapRoi({ x: 81, y: 118, w: 46, h: 21 });
          ctx.sleep(900);
          refreshOk5(ctx);
        }
        archiveServantsTab = readTabCount(ctx, ARCHIVE_TAB_COUNT_ROIS.servant);
        archiveEquipsTab = readTabCount(ctx, ARCHIVE_TAB_COUNT_ROIS.equip);
        ctx.log("info", "保管室顶部总数: 从者页=" + (archiveServantsTab ? archiveServantsTab.count + "/" + archiveServantsTab.cap : "未读出") + " 礼装页=" + (archiveEquipsTab ? archiveEquipsTab.count + "/" + archiveEquipsTab.cap : "未读出"));
        if (!ensureFinestList(ctx) && !smallIconsVisible(ctx)) {
          ctx.log("warn", "保管室未能确认最密布局");
          notes.push("保管室最密布局未确认");
        }
        const sf = applyServantKindFilter(ctx, "servant", "盘点·保管室从者");
        if (!sf.ok) {
          notes.push("保管室从者筛选失败：" + sf.reason);
        } else {
          ctx.sleep(250);
          refreshOk5(ctx);
          if (ctx.match("archive/empty_text", 0.15, ARCHIVE_EMPTY_ROI) !== null) {
            sections.archive_servants = true;
          } else {
            ensureTopBySwipes(ctx, ARCHIVE_LIST_REGION, guard);
            const sr = scanListPages(ctx, {
              kind: "servants",
              layout: "archive7",
              swipeX: 550,
              colX0: 80,
              colPitch: 132,
              counter: archiveCounter,
              guard,
              guardLabel: "保管室标题",
              maxPages: opts.maxPages,
              firstPageZeroOk: true,
              region: ARCHIVE_LIST_REGION,
              label: "[盘点·保管室从者]"
            });
            sections.archive_servants = sr.complete;
          }
          ctx.log("info", "保管室真从者扫描完成: 种类=" + archiveCounter.countsById().size + " 副本=" + archiveCounter.total);
        }
        const ff = applyServantKindFilter(ctx, "fou", "盘点·保管室芙芙");
        let fouOk = false;
        if (!ff.ok) {
          notes.push("保管室芙芙筛选失败：" + ff.reason);
        } else {
          ctx.sleep(250);
          refreshOk5(ctx);
          ensureTopBySwipes(ctx, ARCHIVE_LIST_REGION, guard);
          const fr = scanArchiveFouCount(ctx, 40, guard);
          archiveFouTotal = fr.total;
          archiveFouExact = fr.exact;
          fouOk = fr.complete;
          ctx.log("info", "保管室芙芙计数完成: total=" + archiveFouTotal + " exact=" + archiveFouExact + " pages=" + fr.pages);
        }
        if (archiveServantsTab !== null && sections.archive_servants) {
          archiveMaterialsTotal = Math.max(0, archiveServantsTab.count - archiveCounter.total);
          if (fouOk) {
            archiveEmbersTotal = Math.max(0, archiveMaterialsTotal - archiveFouTotal);
            sections.archive_embers = true;
            if (!archiveFouExact) {
              notes.push("保管室芙芙超过单屏，种火=顶部总数(" + archiveServantsTab.count + ")-真从者(" + archiveCounter.total + ")-芙芙估计(" + archiveFouTotal + ")=" + archiveEmbersTotal + "；种火+芙芙合计(" + archiveMaterialsTotal + ")精确");
            }
          } else {
            notes.push("保管室芙芙未完成，仅确认种火+芙芙合计=" + archiveMaterialsTotal);
          }
        }
        ctx.tapRoi({ x: 269, y: 118, w: 46, h: 21 });
        ctx.sleep(1000);
        refreshOk5(ctx);
        if (!tabSelectedOrange(ctx, { x: 202, y: 98, w: 168, h: 61 })) {
          ctx.log("warn", "保管室礼装页签未确认选中");
          notes.push("保管室礼装页签未能切换");
        } else {
          if (!ensureFinestList(ctx))
            ctx.log("warn", "保管室礼装页未能确认最密布局");
          const ef = applyEquipKindFilter(ctx, "real", "盘点·保管室礼装");
          if (!ef.ok) {
            notes.push("保管室礼装筛选失败：" + ef.reason);
          } else {
            ctx.sleep(250);
            refreshOk5(ctx);
            if (ctx.match("archive/empty_text", 0.15, ARCHIVE_EMPTY_ROI) !== null) {
              sections.archive_equips = true;
            } else {
              ensureTopBySwipes(ctx, ARCHIVE_LIST_REGION, guard);
              const er = scanListPages(ctx, {
                kind: "equips",
                layout: "archive7",
                swipeX: 550,
                colX0: 80,
                colPitch: 132,
                counter: archiveEquipCounter,
                guard,
                guardLabel: "保管室标题",
                maxPages: opts.maxPages,
                firstPageZeroOk: true,
                region: ARCHIVE_LIST_REGION,
                label: "[盘点·保管室礼装]"
              });
              sections.archive_equips = er.complete;
              if (!er.complete) {
                notes.push("保管室真礼装扫描不完整（EquipFaces 未覆盖卡面或识别异常），实扫副本=" + archiveEquipCounter.total + "，经验卡未推算");
              }
            }
            if (archiveEquipsTab !== null && sections.archive_equips) {
              archiveEquipExpTotal = Math.max(0, archiveEquipsTab.count - archiveEquipCounter.total);
            }
            ctx.log("info", "保管室真礼装扫描完成: 种类=" + archiveEquipCounter.countsById().size + " 副本=" + archiveEquipCounter.total + " 推算经验卡=" + archiveEquipExpTotal);
          }
        }
      }
    }
    if (opts.scanItems) {
      sections.items = false;
      notes.push("道具一览（背包素材页）入口与网格尚未实机标定，本轮未扫，items_complete=false");
      ctx.log("warn", "道具一览未标定，跳过道具段");
    }
  } catch (e) {
    ctx.log("error", "盘点流程异常（已写部分审计）: " + String(e));
    notes.push("流程异常: " + String(e));
  }
  const heldEmbersTotal = heldStock?.exp?.total ?? 0;
  const heldAtkFouTotal = heldStock?.atkFou?.total ?? 0;
  const heldHpFouTotal = heldStock?.hpFou?.total ?? 0;
  const heldFouTotal = heldAtkFouTotal + heldHpFouTotal;
  const heldServantsExpected = heldStock?.heldServantsTotal ?? null;
  const heldSum = heldServantsExpected !== null ? heldServantsExpected + heldEmbersTotal + heldFouTotal : null;
  const heldTabOk = heldSum !== null && heldServantsTab !== null && heldSum === heldServantsTab.count;
  const heldCopiesOk = heldServantsExpected !== null && heldCounter.total === heldServantsExpected;
  if (heldSum !== null && heldServantsTab !== null && !heldTabOk) {
    notes.push("所持总数校验未过: 持有从者(" + heldServantsExpected + ")+种火(" + heldEmbersTotal + ")+ATK芙芙(" + heldAtkFouTotal + ")+HP芙芙(" + heldHpFouTotal + ")=" + heldSum + " vs 灵基一览=" + heldServantsTab.count);
  }
  const buildServants = (counter, withDetail) => {
    const counts = counter.countsById();
    const first = counter.firstHitById();
    if (withDetail) {
      let unionAdded = 0;
      for (const id of Object.keys(details)) {
        if (!first.has(id)) {
          unionAdded++;
          let nm = "";
          let cls = "";
          let rar = 0;
          try {
            const info = ctx.callNative("fgo.servant-info", JSON.stringify({ servant_id: id }));
            nm = typeof info?.name === "string" ? info.name : "";
            cls = typeof info?.class === "string" ? info.class : "";
            rar = typeof info?.rarity === "number" ? info.rarity : 0;
          } catch (e) {}
          first.set(id, { id, name: nm, className: cls, rarity: rar, collectionNo: 0, score: 0, template: "", cx: 0, cy: 0, col: 0, row: 0 });
        }
      }
      if (unionAdded > 0)
        notes.push("检查点并集补回 " + unionAdded + " 名本轮未扫到实例的从者（copies=0）");
    }
    const arr = Array.from(first.values()).sort((a, b) => (a.collectionNo ?? 0) - (b.collectionNo ?? 0) || (a.id < b.id ? -1 : 1));
    return arr.map((h) => {
      const d = withDetail ? details[h.id] : undefined;
      return {
        id: h.id,
        collection_no: h.collectionNo ?? 0,
        name: h.name ?? "",
        class: h.className ?? "",
        rarity: h.rarity ?? 0,
        copies: counts.get(h.id) ?? 0,
        level: d ? d.level : 0,
        level_cap: d ? d.level_cap : 0,
        np_level: d ? d.np_level : null,
        skills: d ? d.skills : [0, 0, 0],
        skills_locked: d ? d.skills_locked : [false, false, false],
        append_skills: d ? d.append_skills : [0, 0, 0, 0, 0],
        bond_level: d ? d.bond_level : 0,
        detail_read: !!d,
        matched_template: h.template ?? "",
        match_score: h.score ?? 0
      };
    });
  };
  const buildEquips = (counter) => {
    const counts = counter.countsById();
    const first = counter.firstHitById();
    const arr = Array.from(first.values()).sort((a, b) => (a.collectionNo ?? 0) - (b.collectionNo ?? 0) || (a.id < b.id ? -1 : 1));
    return arr.map((h) => ({
      id: h.id,
      collection_no: h.collectionNo ?? 0,
      name: h.name ?? "",
      rarity: h.rarity ?? 0,
      copies: counts.get(h.id) ?? 0,
      matched_template: h.template ?? "",
      match_score: h.score ?? 0
    }));
  };
  const audit = {
    schema_version: 1,
    kind: "bag_scan",
    generated_at_epoch: Math.floor(Date.now() / 1000),
    filter_policy: "category_prefiltered_with_sidebar",
    scan_complete: sections,
    held_stock: heldStock ? {
      held_servants_expected: heldStock.heldServantsTotal,
      held_servants_cap: heldStock.heldServantsCap,
      exp: heldStock.exp,
      atk_fou: heldStock.atkFou,
      hp_fou: heldStock.hpFou
    } : null,
    checksums: {
      held_servants_tab: heldServantsTab?.count ?? null,
      held_servants_expected: heldServantsExpected,
      held_sum: heldSum,
      held_tab_ok: heldTabOk,
      held_servants_copies_ok: heldCopiesOk,
      held_equips_tab: heldEquipsTab?.count ?? null,
      held_equip_exp_empty: heldEquipExpEmpty,
      held_equip_exp_scanned: heldEquipExpCounter.total,
      archive_servants_tab: archiveServantsTab?.count ?? null,
      archive_equips_tab: archiveEquipsTab?.count ?? null,
      archive_materials_total: archiveMaterialsTotal,
      archive_fou_exact: archiveFouExact,
      archive_equip_exp_total: archiveEquipExpTotal
    },
    held_servants: buildServants(heldCounter, true),
    held_equips: buildEquips(heldEquipCounter),
    archive_servants: buildServants(archiveCounter, false),
    archive_equips: buildEquips(archiveEquipCounter),
    archive_embers_total: archiveEmbersTotal,
    archive_fou_total: archiveFouTotal,
    held_embers_total: heldEmbersTotal,
    held_fou_total: heldFouTotal,
    items: [],
    detail_failures: Array.from(failedDetailIds),
    notes,
    totals: {
      held_servants_tab: heldServantsTab?.count ?? null,
      held_servants_expected: heldServantsExpected,
      held_servant_copies: heldCounter.total,
      held_servant_kinds: heldCounter.countsById().size,
      held_equips_tab: heldEquipsTab?.count ?? null,
      held_equip_copies: heldEquipCounter.total,
      held_equip_kinds: heldEquipCounter.countsById().size,
      held_equip_exp_scanned: heldEquipExpCounter.total,
      archive_servants_tab: archiveServantsTab?.count ?? null,
      archive_servant_copies: archiveCounter.total,
      archive_equips_tab: archiveEquipsTab?.count ?? null,
      archive_equip_copies: archiveEquipCounter.total,
      archive_equip_exp_total: archiveEquipExpTotal,
      held_embers: heldEmbersTotal,
      held_atk_fou: heldAtkFouTotal,
      held_hp_fou: heldHpFouTotal,
      held_fou: heldFouTotal,
      archive_materials_total: archiveMaterialsTotal,
      archive_embers: archiveEmbersTotal,
      archive_fou: archiveFouTotal
    }
  };
  let wrote = false;
  try {
    ctx.writeData(AUDIT_FILE, JSON.stringify(audit));
    wrote = true;
  } catch (e) {
    ctx.log("error", "审计文件写入失败: " + String(e));
  }
  if (opts.includeDetail && Object.keys(details).length > 0 && sections.detail && sections.held_servants) {
    try {
      ctx.writeData(CHECKPOINT_FILE, JSON.stringify({ version: 1, details: {} }));
    } catch (e) {}
  }
  ctx.log("info", "盘点结束: 所持[tab=" + (heldServantsTab?.count ?? "?") + " expected=" + (heldServantsExpected ?? "?") + " 实扫=" + heldCounter.total + "/" + heldCounter.countsById().size + "种 种火=" + heldEmbersTotal + " 芙芙=" + heldAtkFouTotal + "+" + heldHpFouTotal + " 校验=" + heldTabOk + "] " + "所持礼装[tab=" + (heldEquipsTab?.count ?? "?") + " 实扫=" + heldEquipCounter.total + "] " + "保管室[tab=" + (archiveServantsTab?.count ?? "?") + " 从者=" + archiveCounter.total + " 芙芙=" + archiveFouTotal + " 种火=" + archiveEmbersTotal + " 礼装tab=" + (archiveEquipsTab?.count ?? "?") + " 真礼装=" + archiveEquipCounter.total + " 推算经验卡=" + archiveEquipExpTotal + "] wrote=" + wrote);
  try {
    closeServantList(ctx);
    for (let step = 0;step < 3; step++) {
      if (!refreshOk5(ctx))
        break;
      const closeHit = ctx.match("stock/select_close", 0.01, { x: 0, y: 0, w: 220, h: 90 });
      if (!closeHit)
        break;
      ctx.tapHit(closeHit);
      ctx.sleep(800);
    }
    returnToMain(ctx, { maxSteps: 6, stepSleepMs: 900, refresh: refreshOk5 });
  } catch (e) {}
  if (!wrote)
    ctx.fail("审计文件写入失败");
  const anyData = (heldStock?.ok ?? false) || heldCounter.total + heldEquipCounter.total + archiveCounter.total + archiveEquipCounter.total > 0;
  if (!anyData && (opts.scanHeld || opts.scanArchive))
    ctx.fail("盘点无有效结果（见日志）");
}
var flow_default = {
  run(ctx) {
    runBagScan(ctx);
  },
  resume(ctx, _state) {
    runBagScan(ctx);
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
