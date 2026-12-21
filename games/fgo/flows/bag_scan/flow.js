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

// games/fgo/flows/_shared/collection_sort.ts
var SORT_MODES = ["level", "bond", "np"];
var SORT_LABELS = {
  level: "等级顺序",
  bond: "牵绊等级顺序",
  np: "宝具等级顺序"
};
var R5 = {
  sortBtn: { x: 1030, y: 95, w: 210, h: 80 },
  dialogTitle: { x: 480, y: 40, w: 320, h: 100 },
  dialogOptions: { x: 230, y: 145, w: 620, h: 80 },
  dialogDecide: { x: 715, y: 600, w: 290, h: 90 },
  dialogCancel: { x: 290, y: 600, w: 280, h: 90 }
};
var TH6 = {
  sortBtn: 0.03,
  dialogTitle: 0.05,
  optBlue: 0.03,
  decide: 0.03,
  cancel: 0.03
};
var BTN_TPL = {
  level: "inventory/sort_btn_level",
  bond: "inventory/sort_btn_bond",
  np: "inventory/sort_btn_np"
};
var OPT_TPL = {
  level: "inventory/sort_opt_level",
  bond: "inventory/sort_opt_bond",
  np: "inventory/sort_opt_np"
};
function refreshOk4(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}
function findSortModeHit(ctx) {
  let best = null;
  for (const mode of SORT_MODES) {
    const hit = ctx.match(BTN_TPL[mode], TH6.sortBtn, R5.sortBtn);
    if (hit && (!best || hit.score < best.hit.score))
      best = { mode, hit };
  }
  return best;
}
function detectSortMode(ctx) {
  return findSortModeHit(ctx)?.mode ?? null;
}
function sortDialogOpen(ctx) {
  return ctx.match("inventory/sort_dialog_title", TH6.dialogTitle, R5.dialogTitle) !== null;
}
function openSortDialog(ctx) {
  if (sortDialogOpen(ctx))
    return true;
  for (let i = 0;i < 4; i++) {
    if (!refreshOk4(ctx))
      return false;
    if (sortDialogOpen(ctx))
      return true;
    const cur = findSortModeHit(ctx);
    if (!cur) {
      ctx.sleep(300);
      continue;
    }
    ctx.tapHit(cur.hit);
    for (let j = 0;j < 8; j++) {
      ctx.sleep(200);
      if (!refreshOk4(ctx))
        return false;
      if (sortDialogOpen(ctx))
        return true;
    }
  }
  return false;
}
function selectSortOption(ctx, mode) {
  if (!refreshOk4(ctx))
    return false;
  if (!sortDialogOpen(ctx))
    return false;
  const tpl = OPT_TPL[mode];
  const hit = ctx.match(tpl, TH6.optBlue, R5.dialogOptions);
  if (hit) {
    ctx.tapHit(hit);
    for (let i = 0;i < 8; i++) {
      ctx.sleep(160);
      if (!refreshOk4(ctx))
        return false;
      if (ctx.match(tpl, TH6.optBlue, R5.dialogOptions) === null)
        return true;
    }
    ctx.log("error", "[排序] 点击后仍为蓝底未选中态: " + SORT_LABELS[mode]);
    return false;
  }
  for (const other of SORT_MODES) {
    if (other === mode)
      continue;
    if (ctx.match(OPT_TPL[other], TH6.optBlue, R5.dialogOptions) !== null)
      return true;
  }
  ctx.log("error", "[排序] 弹窗内未找到排序选项模板: " + tpl);
  return false;
}
function confirmSortDialog(ctx) {
  if (!refreshOk4(ctx))
    return false;
  const hit = ctx.match("inventory/sort_decide", TH6.decide, R5.dialogDecide);
  if (!hit) {
    ctx.log("error", "[排序] 未找到「决定」按钮");
    return false;
  }
  ctx.tapHit(hit);
  for (let i = 0;i < 12; i++) {
    ctx.sleep(200);
    if (!refreshOk4(ctx))
      return false;
    if (!sortDialogOpen(ctx))
      return true;
  }
  ctx.log("error", "[排序] 点击决定后弹窗未关闭");
  return false;
}
function cancelSortDialog(ctx) {
  if (!refreshOk4(ctx))
    return false;
  const hit = ctx.match("inventory/sort_cancel", TH6.cancel, R5.dialogCancel);
  if (!hit)
    return false;
  ctx.tapHit(hit);
  for (let i = 0;i < 10; i++) {
    ctx.sleep(180);
    if (!refreshOk4(ctx))
      return false;
    if (!sortDialogOpen(ctx))
      return true;
  }
  return false;
}
function switchSortMode(ctx, target) {
  if (!refreshOk4(ctx))
    return { ok: false, reason: "截图失败" };
  const cur = detectSortMode(ctx);
  if (!cur)
    return { ok: false, reason: "未识别到当前排序按钮（等级/牵绊等级/宝具等级顺序模板均未命中）" };
  if (cur === target)
    return { ok: true, reason: "" };
  if (!openSortDialog(ctx))
    return { ok: false, reason: "排序弹窗未打开" };
  if (!selectSortOption(ctx, target)) {
    cancelSortDialog(ctx);
    return { ok: false, reason: "选中「" + SORT_LABELS[target] + "」失败" };
  }
  if (!confirmSortDialog(ctx)) {
    cancelSortDialog(ctx);
    return { ok: false, reason: "排序弹窗决定关闭失败" };
  }
  for (let i = 0;i < 12; i++) {
    if (!refreshOk4(ctx))
      return { ok: false, reason: "决定后截图失败" };
    if (detectSortMode(ctx) === target) {
      ctx.log("info", "[排序] 已切换到 " + SORT_LABELS[target]);
      return { ok: true, reason: "" };
    }
    ctx.sleep(180);
  }
  return { ok: false, reason: "决定后排序按钮未切换为「" + SORT_LABELS[target] + "」" };
}

// games/fgo/flows/_shared/servant_list_stats.ts
var STAT_MODES = ["level", "bond", "np"];
function emptyStatCheckpoint() {
  return { version: 2, modes: { level: false, bond: false, np: false }, entries: {} };
}
function asFiniteInt(v) {
  if (typeof v !== "number" || !isFinite(v))
    return;
  return Math.trunc(v);
}
function loadStatCheckpoint(raw) {
  const cp = emptyStatCheckpoint();
  if (!raw)
    return { cp, entries: 0, legacyIgnored: false };
  try {
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object")
      return { cp, entries: 0, legacyIgnored: false };
    if (parsed.version !== 2)
      return { cp, entries: 0, legacyIgnored: true };
    const modes = parsed.modes;
    if (modes && typeof modes === "object") {
      cp.modes.level = modes.level === true;
      cp.modes.bond = modes.bond === true;
      cp.modes.np = modes.np === true;
    }
    const rawEntries = parsed.entries;
    if (rawEntries && typeof rawEntries === "object") {
      for (const [id, v] of Object.entries(rawEntries)) {
        if (!v || typeof v !== "object")
          continue;
        const o = v;
        if (!id)
          continue;
        const e = {
          id,
          collection_no: asFiniteInt(o.collection_no) ?? 0,
          name: typeof o.name === "string" ? o.name : "",
          class: typeof o.class === "string" ? o.class : "",
          rarity: asFiniteInt(o.rarity) ?? 0,
          copies: Math.max(0, asFiniteInt(o.copies) ?? 0),
          score: typeof o.score === "number" && isFinite(o.score) ? o.score : 0,
          template: typeof o.template === "string" ? o.template : ""
        };
        const lv = asFiniteInt(o.level);
        const lvCap = asFiniteInt(o.level_cap);
        const bond = asFiniteInt(o.bond_level);
        const np = asFiniteInt(o.np_level);
        if (lv !== undefined && lv > 0)
          e.level = lv;
        if (lvCap !== undefined && lvCap > 0)
          e.level_cap = lvCap;
        if (bond !== undefined && bond >= 0)
          e.bond_level = bond;
        if (np !== undefined && np > 0)
          e.np_level = np;
        cp.entries[id] = e;
      }
    }
    return { cp, entries: Object.keys(cp.entries).length, legacyIgnored: false };
  } catch (e) {
    return { cp, entries: 0, legacyIgnored: false };
  }
}
function mergeLabeledHit(entries, hit, mode) {
  if (!hit.id || hit.labelOk !== true)
    return false;
  let e = entries[hit.id];
  if (!e) {
    e = {
      id: hit.id,
      collection_no: hit.collectionNo ?? 0,
      name: hit.name ?? "",
      class: hit.className ?? "",
      rarity: hit.rarity ?? 0,
      copies: 0,
      score: hit.score ?? 0,
      template: hit.template ?? ""
    };
    entries[hit.id] = e;
  }
  if (mode === "level") {
    if (typeof hit.level !== "number" || typeof hit.levelCap !== "number")
      return false;
    e.level = Math.max(e.level ?? 0, hit.level);
    e.level_cap = Math.max(e.level_cap ?? 0, hit.levelCap);
    return true;
  }
  if (mode === "bond") {
    if (typeof hit.bondLevel !== "number")
      return false;
    e.bond_level = Math.max(e.bond_level ?? 0, hit.bondLevel);
    return true;
  }
  if (typeof hit.npLevel !== "number")
    return false;
  e.np_level = Math.max(e.np_level ?? 0, hit.npLevel);
  return true;
}
function entryComplete(e) {
  if (!e)
    return false;
  return typeof e.level === "number" && e.level >= 1 && e.level <= 120 && typeof e.level_cap === "number" && e.level_cap >= 1 && e.level_cap <= 120 && e.level <= e.level_cap && typeof e.bond_level === "number" && e.bond_level >= 0 && e.bond_level <= 15 && typeof e.np_level === "number" && e.np_level >= 1 && e.np_level <= 5;
}
function hasModeValue(e, mode) {
  if (!e)
    return false;
  if (mode === "level")
    return typeof e.level === "number" && typeof e.level_cap === "number";
  if (mode === "bond")
    return typeof e.bond_level === "number";
  return typeof e.np_level === "number";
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
    hitId: typeof h.hitId === "number" ? h.hitId : undefined,
    labelOk: typeof h.label_ok === "boolean" ? h.label_ok : undefined,
    level: typeof h.level === "number" ? h.level : undefined,
    levelCap: typeof h.level_cap === "number" ? h.level_cap : undefined,
    bondLevel: typeof h.bond_level === "number" ? h.bond_level : undefined,
    npLevel: typeof h.np_level === "number" ? h.np_level : undefined,
    labelRaw: typeof h.label_raw === "string" ? h.label_raw : undefined
  }));
}
function callPageScan(ctx, kind, layout, reuseFrame = false, labels) {
  const args = { kind };
  if (layout)
    args.layout = layout;
  if (labels)
    args.labels = labels;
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
function settledScan(ctx, kind, region, layout, labels) {
  waitRegionSettled(ctx, region);
  let res = callPageScan(ctx, kind, layout, true, labels);
  for (let attempt = 0;attempt < 2 && res && res.found && (res.hits?.length ?? 0) <= 2; attempt++) {
    ctx.sleep(240);
    if (!refreshOk5(ctx))
      break;
    waitRegionSettled(ctx, region, 2);
    res = callPageScan(ctx, kind, layout, true, labels);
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
    const scan = settledScan(ctx, opts.kind, opts.region, opts.layout, opts.labels);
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
    ctx.log("debug", opts.label + " page=" + pages + " hits=" + (hits.length + pseudoHits.length) + " added=" + added + " total=" + opts.counter.total + " scrollY=" + Math.round(opts.counter.scrollY) + " origins=" + scan.origins.slice(0, 4).join(","));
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
function loadStatsCheckpoint(ctx, enabled) {
  if (!enabled)
    return emptyStatCheckpoint();
  try {
    const raw = ctx.readData(CHECKPOINT_FILE);
    const r = loadStatCheckpoint(raw);
    if (r.legacyIgnored) {
      ctx.log("info", "检查点 v1（旧详情格式）已忽略，将重新列表直读");
    } else if (r.entries > 0) {
      const done = STAT_MODES.filter((m) => r.cp.modes[m]);
      ctx.log("info", "从检查点恢复 " + r.entries + " 名从者数值（已完成排序: " + (done.length > 0 ? done.join(",") : "无") + "）");
    }
    return r.cp;
  } catch (e) {
    ctx.log("warn", "检查点读取失败，忽略: " + String(e));
    return emptyStatCheckpoint();
  }
}
function writeStatsCheckpoint(ctx, cp) {
  try {
    ctx.writeData(CHECKPOINT_FILE, JSON.stringify(cp));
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
    readServantStats: asBool(o.read_servant_stats, asBool(o.include_detail, true)),
    minRarity: clamp(asInt(o.min_rarity, 1), 1, 5),
    maxPages: Math.max(1, asInt(o.max_pages, 400)),
    resume: asBool(o.resume, true)
  };
  const notes = [
    "筛选口径：前置按种类隔离（从者页签筛「从者/芙芙」；礼装页签排除「经验值礼装」）；所持种火/芙芙直读从者强化选择页右侧「所持栏位」三页签 8×5 矩阵"
  ];
  const statCp = loadStatsCheckpoint(ctx, opts.resume);
  const statEntries = statCp.entries;
  let statAborted = false;
  let statsConsistent = true;
  let failedStatsIds = [];
  let statsPassesRun = 0;
  const statsSkippedPasses = [];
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
  const writeCp = () => writeStatsCheckpoint(ctx, { version: 2, modes: statCp.modes, entries: statEntries });
  const runStatPass = (mode, counter, label) => {
    const sw = switchSortMode(ctx, mode);
    if (!sw.ok) {
      ctx.log("error", "[" + label + "] 切换排序 " + SORT_LABELS[mode] + " 失败: " + sw.reason);
      notes.push(label + " 切换排序 " + SORT_LABELS[mode] + " 失败: " + sw.reason);
      statAborted = true;
      return { complete: false, pages: 0, firstPageHits: 0, failed: true };
    }
    if (!ensureListTop(ctx)) {
      ctx.log("error", "[" + label + "] 回顶失败");
      notes.push(label + " 回顶失败");
      statAborted = true;
      return { complete: false, pages: 0, firstPageHits: 0, failed: true };
    }
    let passOk = 0;
    let passFail = 0;
    const r = scanListPages(ctx, {
      kind: "servants",
      labels: mode,
      colX0: 83,
      colPitch: 140,
      counter,
      guard: () => smallIconsVisible(ctx) && !filterModalOpen(ctx) && detectSortMode(ctx) === mode,
      guardLabel: "小图标列表/" + SORT_LABELS[mode],
      maxPages: opts.maxPages,
      firstPageZeroOk: false,
      region: LIST_REGION,
      label,
      onPageHits: (hits) => {
        for (const h of hits) {
          if (mergeLabeledHit(statEntries, h, mode))
            passOk++;
          else
            passFail++;
        }
        writeCp();
        return true;
      }
    });
    if (r.complete && !r.failed)
      statCp.modes[mode] = true;
    if (r.failed)
      statAborted = true;
    writeCp();
    ctx.log("debug", "[" + label + "] 趟完成: pages=" + r.pages + " hits=" + r.firstPageHits + " complete=" + r.complete + " failed=" + r.failed + " 角标ok=" + passOk + " 角标失败=" + passFail);
    return r;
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
        notes.push("未能进入灵基一览，所持从者/礼装/数值未扫");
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
          const expectedServ = heldStock?.heldServantsTotal ?? null;
          let copiesOk = true;
          if (!opts.readServantStats) {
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
              label: "[盘点·所持从者]"
            });
            copiesOk = expectedServ === null || heldCounter.total === expectedServ;
            if (!copiesOk) {
              ctx.log("warn", "校验差异：所持从者实扫副本=" + heldCounter.total + " vs 持有从者=" + expectedServ + "（差 " + ((expectedServ ?? 0) - heldCounter.total) + "）");
              notes.push("所持从者副本校验差异：实扫 " + heldCounter.total + " vs 持有从者 " + expectedServ + "（差异可能含图鉴缺头像模板的新从者，保持 fail-closed 不猜 ID）");
            }
            sections.held_servants = r.complete && copiesOk;
            notes.push("read_servant_stats=false，未读从者数值");
            ctx.log("info", "所持从者扫描完成: 页=" + r.pages + " 种类=" + heldCounter.countsById().size + " 副本=" + heldCounter.total + " 完整=" + sections.held_servants);
          } else {
            const initialSort = detectSortMode(ctx);
            if (!initialSort)
              notes.push("未识别到初始排序按钮（切换排序时复核）");
            const rLevel = runStatPass("level", heldCounter, "[盘点·所持从者·等级]");
            statsPassesRun++;
            copiesOk = expectedServ === null || heldCounter.total === expectedServ;
            if (!copiesOk) {
              ctx.log("warn", "校验差异：所持从者实扫副本=" + heldCounter.total + " vs 持有从者=" + expectedServ + "（差 " + ((expectedServ ?? 0) - heldCounter.total) + "）");
              notes.push("所持从者副本校验差异：实扫 " + heldCounter.total + " vs 持有从者 " + expectedServ + "（差异可能含图鉴缺头像模板的新从者，保持 fail-closed 不猜 ID）");
            }
            sections.held_servants = rLevel.complete && !rLevel.failed && copiesOk;
            let passesOk = rLevel.complete && !rLevel.failed;
            const currentIds = new Set(heldCounter.countsById().keys());
            const syncEntryMeta = () => {
              const counts = heldCounter.countsById();
              const firstHits = heldCounter.firstHitById();
              for (const [id, c] of counts) {
                let e = statEntries[id];
                const fh = firstHits.get(id);
                if (!e) {
                  e = {
                    id,
                    collection_no: fh?.collectionNo ?? 0,
                    name: fh?.name ?? "",
                    class: fh?.className ?? "",
                    rarity: fh?.rarity ?? 0,
                    copies: c,
                    score: fh?.score ?? 0,
                    template: fh?.template ?? ""
                  };
                  statEntries[id] = e;
                } else {
                  e.copies = c;
                  if (fh) {
                    e.collection_no = fh.collectionNo ?? e.collection_no;
                    e.name = fh.name ?? e.name;
                    e.class = fh.className ?? e.class;
                    e.rarity = fh.rarity ?? e.rarity;
                    e.score = fh.score ?? e.score;
                    e.template = fh.template ?? e.template;
                  }
                }
              }
            };
            syncEntryMeta();
            for (const mode of ["bond", "np"]) {
              if (!passesOk)
                break;
              const haveAll = currentIds.size > 0 && Array.from(currentIds).every((id) => hasModeValue(statEntries[id], mode));
              if (opts.resume && statCp.modes[mode] && haveAll) {
                statsSkippedPasses.push(mode);
                ctx.log("info", "[盘点·所持从者·" + SORT_LABELS[mode] + "] 检查点已覆盖全部当前从者，跳过该排序趟");
                continue;
              }
              const passCounter = new InstanceCounter("held_servants_" + mode);
              const rMode = runStatPass(mode, passCounter, "[盘点·所持从者·" + SORT_LABELS[mode] + "]");
              statsPassesRun++;
              if (!rMode.complete || rMode.failed) {
                passesOk = false;
                notes.push("所持从者 " + SORT_LABELS[mode] + " 排序趟未完成/失败");
                break;
              }
              const passIds = new Set(passCounter.countsById().keys());
              let sameSet = passIds.size === currentIds.size;
              if (sameSet) {
                for (const id of currentIds) {
                  if (!passIds.has(id)) {
                    sameSet = false;
                    break;
                  }
                }
              }
              if (!sameSet || passCounter.total !== heldCounter.total) {
                statsConsistent = false;
                const msg = "所持从者 " + SORT_LABELS[mode] + " 趟与等级趟不一致: 副本 " + passCounter.total + " vs " + heldCounter.total + " 种类 " + passIds.size + " vs " + currentIds.size;
                ctx.log("warn", msg);
                notes.push(msg);
              }
              syncEntryMeta();
              writeCp();
            }
            syncEntryMeta();
            const requiredIds = [];
            for (const id of currentIds) {
              const e = statEntries[id];
              if (e && e.rarity >= opts.minRarity)
                requiredIds.push(id);
            }
            failedStatsIds = requiredIds.filter((id) => !entryComplete(statEntries[id]));
            if (initialSort) {
              const restore = switchSortMode(ctx, initialSort);
              if (!restore.ok) {
                ctx.log("warn", "恢复初始排序 " + SORT_LABELS[initialSort] + " 失败: " + restore.reason);
                notes.push("恢复初始排序失败: " + restore.reason);
              }
            }
            const allModesDone = STAT_MODES.every((m) => statCp.modes[m]);
            sections.detail = !statAborted && passesOk && statsConsistent && rLevel.complete && !rLevel.failed && allModesDone && failedStatsIds.length === 0;
            if (failedStatsIds.length > 0)
              notes.push("列表直读数值缺失 " + failedStatsIds.length + " 名（见 detail_failures）");
            ctx.log("info", "所持从者数值直读完成: 页(等级)=" + rLevel.pages + " 种类=" + heldCounter.countsById().size + " 副本=" + heldCounter.total + " 完成排序=" + STAT_MODES.filter((m) => statCp.modes[m]).join(",") + " 跳过=" + (statsSkippedPasses.join(",") || "无") + " 趟数=" + statsPassesRun + " 缺失=" + failedStatsIds.length + " 一致=" + statsConsistent + " 完整=" + sections.detail);
            writeCp();
          }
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
  const buildServants = (counter, withStats) => {
    const counts = counter.countsById();
    const first = counter.firstHitById();
    const arr = Array.from(first.values()).sort((a, b) => (a.collectionNo ?? 0) - (b.collectionNo ?? 0) || (a.id < b.id ? -1 : 1));
    return arr.map((h) => {
      const e = withStats ? statEntries[h.id] : undefined;
      const ok = withStats && entryComplete(e);
      return {
        id: h.id,
        collection_no: h.collectionNo ?? 0,
        name: h.name ?? "",
        class: h.className ?? "",
        rarity: h.rarity ?? 0,
        copies: counts.get(h.id) ?? 0,
        level: e?.level ?? 0,
        level_cap: e?.level_cap ?? 0,
        np_level: e?.np_level ?? null,
        bond_level: e?.bond_level ?? 0,
        detail_read: ok,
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
    held_servants: buildServants(heldCounter, opts.readServantStats),
    held_equips: buildEquips(heldEquipCounter),
    archive_servants: buildServants(archiveCounter, false),
    archive_equips: buildEquips(archiveEquipCounter),
    archive_embers_total: archiveEmbersTotal,
    archive_fou_total: archiveFouTotal,
    held_embers_total: heldEmbersTotal,
    held_fou_total: heldFouTotal,
    items: [],
    detail_failures: failedStatsIds,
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
  if (opts.readServantStats && sections.detail && sections.held_servants) {
    try {
      writeStatsCheckpoint(ctx, emptyStatCheckpoint());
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
    returnToMain(ctx, { maxSteps: 6, stepSleepMs: 900, refresh: () => refreshOk5(ctx) });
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
