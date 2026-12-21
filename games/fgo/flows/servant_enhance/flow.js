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

// games/fgo/flows/servant_enhance/flow.ts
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
function asNonEmptyStr(v, def) {
  return typeof v === "string" && v !== "" ? v : def;
}
function asEnum(v, allowed, def) {
  if (typeof v === "string" && allowed.indexOf(v) >= 0)
    return v;
  return def;
}

// games/fgo/flows/_shared/list_nav.ts
function pointInRect(r, fx, fy) {
  return { x: r.x + Math.trunc(r.w * fx), y: r.y + Math.trunc(r.h * fy) };
}
function swipePoints(ctx, a, b, ms, holdMs) {
  if (holdMs !== undefined) {
    ctx.swipe(a.x / 1280, a.y / 720, b.x / 1280, b.y / 720, ms, holdMs);
  } else {
    ctx.swipe(a.x / 1280, a.y / 720, b.x / 1280, b.y / 720, ms);
  }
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
function isRegionStill(ctx, snapshotId, roi, maxDiffRatio = 0.01) {
  return ctx.diffRatio(snapshotId, roi) < maxDiffRatio;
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
function ensureDenseList(ctx) {
  let unknown = 0;
  for (let i = 0;i < 8; i++) {
    if (ctx.cancelled())
      return false;
    ctx.refresh();
    const d = detectScaleHit(ctx);
    if (d.scale === "dense" || d.scale === "finest")
      return true;
    if (d.scale === "unknown") {
      unknown++;
      if (unknown >= 2) {
        ctx.log("warn", "列表图标大小按钮状态无法确认（密排/大图模板均未命中），按非密排继续");
        return false;
      }
      ctx.sleep(500);
      continue;
    }
    unknown = 0;
    if (d.hit)
      ctx.tapHit(d.hit);
    ctx.sleep(900);
  }
  ctx.refresh();
  const last = detectScaleHit(ctx).scale;
  return last === "dense" || last === "finest";
}

// games/fgo/flows/_shared/giftbox.ts
var R = {
  giftboxMark: { x: 189, y: 5, w: 328, h: 145 },
  allReceiveBtn: { x: 1047, y: 193, w: 120, h: 53 },
  giftFullRoi: { x: 785, y: 389, w: 287, h: 130 },
  fullTextRoi: { x: 400, y: 230, w: 460, h: 80 },
  receiveOkRoi: { x: 700, y: 518, w: 271, h: 79 },
  filterExpRoi: { x: 438, y: 214, w: 192, h: 71 },
  emptyTextRoi: { x: 216, y: 385, w: 590, h: 75 },
  dfIconCol: { x: 100, y: 183, w: 107, h: 537 },
  listRegion: { x: 73, y: 166, w: 847, h: 554 },
  filterPanel: { x: 180, y: 130, w: 920, h: 480 },
  filterBtnCenter: { x: 1157, y: 128, w: 1, h: 1 },
  filterResetBtn: { x: 100, y: 590, w: 300, h: 90 },
  filterBottomBar: { x: 0, y: 580, w: 1280, h: 130 },
  filterExpCenter: { x: 534, y: 248, w: 1, h: 1 },
  giftIconCenter: { x: 429, y: 671, w: 1, h: 1 },
  selectedReceiveCenter: { x: 1150, y: 372, w: 1, h: 1 },
  giftFullCloseCenter: { x: 640, y: 560, w: 1, h: 1 },
  networkOkCenter: { x: 835, y: 557, w: 1, h: 1 },
  backBtn: { x: 0, y: 0, w: 230, h: 100 },
  backMenu: { x: 0, y: 0, w: 260, h: 110 },
  closeBtn: { x: 0, y: 0, w: 260, h: 110 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  networkError: { x: 703, y: 529, w: 271, h: 68 }
};
var STAR_CENTERS = [
  { x: 640, y: 483, w: 1, h: 1 },
  { x: 453, y: 483, w: 1, h: 1 },
  { x: 265, y: 483, w: 1, h: 1 }
];
var STAR_NAMES = ["giftbox/3星未选中", "giftbox/4星未选中", "giftbox/5星未选中"];
var STAR_ICON_NAMES = ["giftbox/三星狗粮图标", "giftbox/四星狗粮图标", "giftbox/五星狗粮图标"];
var STACK_MARKS = ["mail/1", "mail/2", "mail/3", "mail/4", "mail/5", "mail/6", "mail/unused/7", "mail/unused/8", "mail/unused/9"];
var TH_ICON = 0.12;
var TH_CHECKBOX = 0.1;
var TH_BUTTON = 0.12;
var MIN_ROW_HEIGHT = 57;
var MAX_ROWS_PER_PAGE = 12;
var ROW_EXCLUDE = 36;
var NUM_DX = 179;
var NUM_DY = -51;
var NUM_W = 79;
var NUM_H = 38;
var CHOSEN_DX = 667;
var CHOSEN_DY = 29;
var CHOSEN_W = 60;
var CHOSEN_H = 60;
function resolveOpts(o) {
  const src = o || {};
  const kind = src.kind === "fou" ? "fou" : "exp";
  return {
    kind,
    all: kind === "fou" ? true : src.mode === "all",
    maxStack: asInt(src.maxStack, 10),
    maxSelect: asInt(src.maxSelect, 99),
    star1: asBool(src.star1, kind === "fou"),
    star2: asBool(src.star2, kind === "fou"),
    star3: asBool(src.star3, true),
    star4: kind === "fou" ? false : asBool(src.star4, true),
    star5: kind === "fou" ? false : asBool(src.star5, true),
    scrollsPerBatch: asInt(src.scrollsPerBatch, 10),
    maxBatches: asInt(src.maxBatches, 20),
    label: asNonEmptyStr(src.label, kind === "fou" ? "礼物盒(芙芙)" : "礼物盒"),
    dryRun: asBool(src.dryRun, false)
  };
}
function ocrText(ctx, roi) {
  try {
    return ctx.ocr(roi);
  } catch (e) {
    return "";
  }
}
function ocrHas(ctx, roi, needle) {
  return ocrText(ctx, roi).indexOf(needle) >= 0;
}
function avgColorU8(ctx, roi) {
  const c = ctx.avgColor(roi);
  return { r: Math.floor(c.r), g: Math.floor(c.g), b: Math.floor(c.b) };
}
function parseStackCount(s) {
  const t = s.replace(/\s/g, "");
  const p = Math.max(t.lastIndexOf("×"), t.lastIndexOf("x"), t.lastIndexOf("X"));
  const start = p >= 0 ? p + 1 : 0;
  let digits = "";
  for (let i = start;i < t.length; i++) {
    const c = t[i];
    if (c >= "0" && c <= "9")
      digits += c;
    else if (digits.length > 0)
      break;
  }
  if (digits.length > 0) {
    const n = parseInt(digits, 10);
    if (!isNaN(n))
      return n;
  }
  const runs = t.match(/[0-9]+/g);
  if (runs && runs.length > 0) {
    const n = parseInt(runs[runs.length - 1], 10);
    if (!isNaN(n))
      return n;
  }
  return null;
}
function isHoldingFullText(s) {
  const t = s.replace(/\s/g, "");
  return t.indexOf("已达上限") >= 0 || t.indexOf("上限に達") >= 0 || t.indexOf("所持上限") >= 0;
}
function buttonSelected(r, g, b) {
  const mx = Math.max(r, g, b);
  const mn = Math.min(r, g, b);
  return mx - mn < 50;
}
function checkboxChosen(r, _g, b) {
  return r - b > 70 && r > 150;
}
function clampRect(r) {
  const x0 = Math.max(0, r.x);
  const y0 = Math.max(0, r.y);
  const x1 = Math.min(1280, r.x + r.w);
  const y1 = Math.min(720, r.y + r.h);
  if (x1 <= x0 || y1 <= y0)
    return null;
  return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
}
function rowCheckBox(row) {
  return { x: row.cx + CHOSEN_DX, y: row.cy + CHOSEN_DY, w: CHOSEN_W, h: CHOSEN_H };
}
function rowCountRegion(row) {
  return { x: row.cx + NUM_DX, y: row.cy + NUM_DY, w: NUM_W, h: NUM_H };
}
function runGiftbox(ctx, optsIn) {
  const opts = resolveOpts(optsIn);
  const result = { ok: false, claimedStacks: 0, claimedRounds: 0, stoppedFull: false };
  const tag = "[" + opts.label + "] ";
  const log = (level, msg) => ctx.log(level, tag + msg);
  if (opts.kind === "fou") {
    if (!opts.star1 && !opts.star2 && !opts.star3) {
      log("error", "芙芙模式没有选择任何星级（star1/2/3 至少开一个）");
      return result;
    }
  } else if (!opts.star3 && !opts.star4 && !opts.star5) {
    log("error", "没有选择任何星级（star3/4/5 至少开一个）");
    return result;
  }
  const refresh = () => {
    try {
      ctx.refresh();
      return true;
    } catch (e) {
      log("warn", "截图失败");
      return false;
    }
  };
  const inGiftbox = () => ctx.match("giftbox/礼物盒界面标志", TH_BUTTON, R.giftboxMark) !== null;
  const isMainInterface2 = () => isMainInterface(ctx);
  const navigateGiftbox = () => {
    if (!refresh())
      return false;
    if (inGiftbox()) {
      log("info", "已在礼物盒界面");
      return true;
    }
    if (!isMainInterface2()) {
      if (!returnToMain(ctx, { maxSteps: 4, stepSleepMs: 1200, refresh })) {
        log("error", "当前既非主界面/礼物盒，也无可用返回入口，请手动进入礼物盒");
        return false;
      }
    }
    for (let attempt = 0;attempt < 3; attempt++) {
      if (ctx.cancelled())
        return false;
      ctx.tapRoi(R.giftIconCenter);
      ctx.sleep(1200);
      for (let i = 0;i < 6; i++) {
        if (ctx.cancelled())
          return false;
        if (!refresh())
          return false;
        if (inGiftbox()) {
          log("info", "已进入礼物盒界面");
          return true;
        }
        ctx.sleep(500);
      }
      log("warn", "第 " + (attempt + 1) + " 次点击礼物盒图标未进入，重试");
      if (!refresh() || !isMainInterface2())
        break;
    }
    log("error", "无法进入礼物盒，停机");
    return false;
  };
  const filterPanelOpen = () => ctx.match("giftbox/筛选面板决定按钮", TH_BUTTON, R.filterBottomBar) !== null;
  const setStar = (idx, want) => {
    const name = STAR_NAMES[idx];
    const c = STAR_CENTERS[idx];
    const roi = { x: c.x - 30, y: c.y - 30, w: 60, h: 60 };
    for (let i = 0;i < 3; i++) {
      if (ctx.cancelled())
        return false;
      if (!refresh())
        return false;
      const rgb = avgColorU8(ctx, roi);
      const selected = buttonSelected(rgb.r, rgb.g, rgb.b);
      if (selected === want)
        return true;
      const hit = ctx.match(name, TH_BUTTON, roi);
      if (hit)
        ctx.tapHit(hit);
      else
        ctx.tapRoi(c);
      ctx.sleep(400);
    }
    if (!refresh())
      return false;
    const rgb = avgColorU8(ctx, roi);
    if (buttonSelected(rgb.r, rgb.g, rgb.b) === want)
      return true;
    log("error", "星级 " + (idx + 3) + " 筛选状态调整失败");
    return false;
  };
  const hitRect = (h) => ({
    x: Math.max(0, Math.round(h.x - h.w / 2)),
    y: Math.max(0, Math.round(h.y - h.h / 2)),
    w: Math.max(1, Math.round(h.w)),
    h: Math.max(1, Math.round(h.h))
  });
  const isSelectedBtn = (roi) => {
    const rgb = avgColorU8(ctx, roi);
    return buttonSelected(rgb.r, rgb.g, rgb.b);
  };
  const scrollFilterPanel = (toTop) => {
    const diffRoi = { x: 180, y: 130, w: 920, h: 460 };
    const from = toTop ? pointInRect(R.filterPanel, 0.988, 0.25) : pointInRect(R.filterPanel, 0.988, 0.81);
    const to = toTop ? pointInRect(R.filterPanel, 0.988, 0.979) : pointInRect(R.filterPanel, 0.988, 0.15);
    for (let i = 0;i < 4; i++) {
      if (ctx.cancelled())
        return false;
      const before = ctx.snapshot(diffRoi);
      swipePoints(ctx, from, to, 400);
      ctx.sleep(650);
      if (!refresh())
        return false;
      if (isRegionStill(ctx, before, diffRoi, 0.002))
        break;
    }
    return true;
  };
  const applyFouFilter = () => {
    const fouRoi = { x: 600, y: 185, w: 300, h: 95 };
    const starRowRoi = { x: 180, y: 420, w: 920, h: 120 };
    for (let pass = 0;pass < 2; pass++) {
      if (!scrollFilterPanel(true))
        return false;
      const fouHit = ctx.match("archive/fou_btn", 0.015, fouRoi);
      if (!fouHit) {
        if (pass === 0) {
          const rh = ctx.match("enhance/filter_reset", 0.14, R.filterResetBtn) || ctx.match("giftbox/初始设定按钮", 0.25, R.filterResetBtn);
          if (rh) {
            ctx.tapHit(rh);
            ctx.sleep(600);
            if (!refresh())
              return false;
            continue;
          }
        }
        log("error", "礼物盒筛选面板未找到未选中态「芙芙」按钮（拒绝在旧筛选上领取）");
        return false;
      }
      const fouBtnRect = hitRect(fouHit);
      if (isSelectedBtn(fouBtnRect)) {
        log("error", "礼物盒重置后「芙芙」按钮仍为选中态，拒绝继续");
        return false;
      }
      ctx.tapHit(fouHit);
      ctx.sleep(450);
      if (!refresh())
        return false;
      if (!isSelectedBtn(fouBtnRect)) {
        log("error", "礼物盒「芙芙」按钮点击后未切换为白底选中态，拒绝继续");
        return false;
      }
      break;
    }
    if (!scrollFilterPanel(false))
      return false;
    const starSpecs = [
      { tpl: "archive/star5", star: 5, want: false },
      { tpl: "archive/star4", star: 4, want: false },
      { tpl: "archive/star3", star: 3, want: opts.star3 },
      { tpl: "archive/star2", star: 2, want: opts.star2 },
      { tpl: "archive/star1", star: 1, want: opts.star1 }
    ];
    const rects = [];
    for (const s of starSpecs) {
      const h = ctx.match(s.tpl, 0.03, starRowRoi);
      if (!h) {
        log("error", "礼物盒筛选面板未找到星级按钮 " + s.tpl + "，拒绝继续");
        return false;
      }
      const r = hitRect(h);
      if (isSelectedBtn(r)) {
        log("error", "礼物盒重置后 ★" + s.star + " 仍为选中态，拒绝继续");
        return false;
      }
      rects.push({ star: s.star, want: s.want, rect: r });
    }
    for (const item of rects) {
      if (!item.want)
        continue;
      ctx.tapRoi(item.rect);
      ctx.sleep(320);
      if (!refresh())
        return false;
      if (!isSelectedBtn(item.rect)) {
        log("error", "礼物盒 ★" + item.star + " 点击后未切换为白底选中态，拒绝继续");
        return false;
      }
    }
    for (const item of rects) {
      const sel = isSelectedBtn(item.rect);
      if (item.star >= 4 && sel) {
        log("error", "安全拦截：检测到礼物盒 ★" + item.star + " 处于选中态，立即中止");
        return false;
      }
      if (item.star <= 3 && sel !== item.want) {
        log("error", "礼物盒 ★" + item.star + " 最终选中态校验失败，立即中止");
        return false;
      }
    }
    log("info", "礼物盒已严格校验筛选：芙芙 + ★[" + (opts.star1 ? "1" : "") + (opts.star2 ? "2" : "") + (opts.star3 ? "3" : "") + "]（排除 4★/5★）");
    return true;
  };
  const applyFilter = () => {
    log("info", opts.kind === "fou" ? "设置筛选：1~3★芙芙（排除 4★/5★）" : "设置筛选：从者经验值 + 星级");
    if (!refresh())
      return false;
    ctx.tapRoi(R.filterBtnCenter);
    ctx.sleep(1200);
    let open = false;
    for (let i = 0;i < 2; i++) {
      if (!refresh())
        return false;
      if (filterPanelOpen()) {
        open = true;
        break;
      }
      ctx.tapRoi(R.filterBtnCenter);
      ctx.sleep(1000);
    }
    if (!open) {
      log("error", "筛选面板打不开，终止整理");
      return false;
    }
    ctx.sleep(300);
    if (!refresh())
      return false;
    let resetDone = false;
    for (let i = 0;i < 4; i++) {
      const hit = ctx.match("enhance/filter_reset", 0.14, R.filterResetBtn) || ctx.match("giftbox/初始设定按钮", 0.25, R.filterResetBtn);
      if (!hit) {
        if (resetDone)
          break;
        ctx.sleep(400);
        if (!refresh())
          return false;
        continue;
      }
      ctx.tapHit(hit);
      ctx.sleep(600);
      if (!refresh())
        return false;
      resetDone = true;
      log("info", "筛选已重置（回到初始设定）");
      break;
    }
    if (!resetDone) {
      log("error", "筛选面板未找到「回到初始设定」按钮，拒绝在旧筛选上领取");
      return false;
    }
    if (opts.kind === "fou") {
      if (!applyFouFilter())
        return false;
    } else {
      if (!scrollFilterPanel(true))
        return false;
      ctx.tapRoi(R.filterExpCenter);
      ctx.sleep(500);
      if (!refresh())
        return false;
      const expRgb = avgColorU8(ctx, R.filterExpRoi);
      const expOcr = ocrText(ctx, R.filterExpRoi);
      const expSel = buttonSelected(expRgb.r, expRgb.g, expRgb.b);
      log("debug", "筛选-经验值核对：ocr=[" + expOcr + "] rgb=(" + expRgb.r + "," + expRgb.g + "," + expRgb.b + ") selected=" + expSel);
      const expTextOk = expOcr.indexOf("经") >= 0 || expOcr.indexOf("验") >= 0 || expOcr.indexOf("值") >= 0;
      if (!expTextOk || !expSel) {
        log("error", "筛选面板位置异常：未读到/未选中「经验值」，终止");
        return false;
      }
      if (!scrollFilterPanel(false))
        return false;
      const want = [opts.star3, opts.star4, opts.star5];
      for (let i = 0;i < 3; i++) {
        if (!setStar(i, want[i]))
          return false;
      }
    }
    const decide = ctx.match("giftbox/筛选面板决定按钮", TH_BUTTON, R.filterBottomBar);
    if (!decide) {
      log("error", "未找到筛选决定按钮，停机");
      return false;
    }
    ctx.tapHit(decide);
    ctx.sleep(1000);
    if (!refresh())
      return false;
    if (filterPanelOpen()) {
      log("error", "筛选面板仍未关闭，停机");
      return false;
    }
    return true;
  };
  const findAll = (name, region, thr, out) => {
    const reg = clampRect(region);
    if (!reg)
      return;
    if (out.length >= MAX_ROWS_PER_PAGE || reg.h < MIN_ROW_HEIGHT || reg.w < 10)
      return;
    const hit = ctx.match(name, thr, reg);
    if (!hit)
      return;
    out.push({ x: hit.x, y: hit.y });
    const topH = hit.y - ROW_EXCLUDE - reg.y;
    if (topH >= MIN_ROW_HEIGHT) {
      findAll(name, { x: reg.x, y: reg.y, w: reg.w, h: topH }, thr, out);
    }
    const botY = hit.y + ROW_EXCLUDE;
    const botH = reg.y + reg.h - botY;
    if (botH >= MIN_ROW_HEIGHT) {
      findAll(name, { x: reg.x, y: botY, w: reg.w, h: botH }, thr, out);
    }
  };
  const rowCandidates = () => {
    const rows = [];
    for (let star = 0;star < 3; star++) {
      const enabled = star === 0 ? opts.star3 : star === 1 ? opts.star4 : opts.star5;
      if (!enabled)
        continue;
      const hits = [];
      findAll(STAR_ICON_NAMES[star], R.dfIconCol, TH_ICON, hits);
      for (const p of hits) {
        let dup = false;
        for (const r of rows) {
          if (Math.abs(r.cy - p.y) < ROW_EXCLUDE) {
            dup = true;
            break;
          }
        }
        if (!dup)
          rows.push({ star, cx: p.x, cy: p.y });
      }
    }
    rows.sort((a, b) => a.cy - b.cy);
    return rows;
  };
  const isChosen = (row) => {
    const cb = clampRect(rowCheckBox(row));
    if (!cb)
      return true;
    if (ctx.match("giftbox/勾选框已选中", TH_CHECKBOX, cb))
      return true;
    const rgb = avgColorU8(ctx, cb);
    return checkboxChosen(rgb.r, rgb.g, rgb.b);
  };
  const rowCount = (row) => {
    const roi = clampRect(rowCountRegion(row));
    if (!roi)
      return null;
    const text = ocrText(ctx, roi);
    if (text !== "") {
      const m = text.replace(/,/g, "").match(/[0-9]+/);
      if (m) {
        const n = parseInt(m[0], 10);
        if (!isNaN(n) && n > 0)
          return n;
      }
      const p = parseStackCount(text);
      if (p !== null)
        return p;
    }
    for (let i = 0;i < STACK_MARKS.length; i++) {
      if (ctx.match(STACK_MARKS[i], 0.05, roi))
        return i + 1;
    }
    return null;
  };
  const holdingFull = () => {
    if (ctx.match("giftbox/礼物盒已满提示", TH_BUTTON, R.giftFullRoi))
      return true;
    const text = ocrText(ctx, R.fullTextRoi);
    if (isHoldingFullText(text)) {
      log("debug", "持有上限弹窗 OCR=" + text);
      return true;
    }
    return false;
  };
  const confirmDialog = () => ctx.match("giftbox/领取确认按钮", TH_BUTTON, R.receiveOkRoi) !== null;
  const handleClaim = () => {
    for (let i = 0;i < 8; i++) {
      if (ctx.cancelled())
        return "none";
      if (!refresh())
        return "none";
      if (holdingFull()) {
        log("warn", "所持道具数量已达上限，关闭弹窗并停止");
        ctx.tapRoi(R.giftFullCloseCenter);
        ctx.sleep(800);
        result.stoppedFull = true;
        return "full";
      }
      if (handleNetworkError(ctx, { okRoi: R.networkOkCenter, waitMs: 2000 })) {
        log("warn", "网络错误，点击重连确认");
        continue;
      }
      if (confirmDialog()) {
        const hit = ctx.match("giftbox/领取确认按钮", TH_BUTTON, R.receiveOkRoi);
        if (hit)
          ctx.tapHit(hit);
        else
          ctx.tapRoi(R.receiveOkRoi);
        ctx.sleep(1200);
        result.claimedRounds++;
        for (let k = 0;k < 4; k++) {
          if (!refresh())
            break;
          if (holdingFull()) {
            log("warn", "所持数量已达上限：已领取一部分，关闭提示并停止继续领");
            ctx.tapRoi(R.giftFullCloseCenter);
            ctx.sleep(700);
            result.stoppedFull = true;
            break;
          }
          if (!confirmDialog())
            break;
          ctx.sleep(500);
        }
        return "claimed";
      }
      ctx.sleep(400);
    }
    return "none";
  };
  const scanPage = (limit, dry) => {
    const rows = rowCandidates();
    let picked = 0;
    for (const row of rows) {
      if (picked >= limit)
        break;
      if (isChosen(row))
        continue;
      const n = rowCount(row);
      if (n === null) {
        log("warn", "第 " + row.cy + " 行堆叠数识别失败，跳过");
        continue;
      }
      if (n > opts.maxStack)
        continue;
      const cbRaw = rowCheckBox(row);
      if (cbRaw.x < 0 || cbRaw.y < 0 || cbRaw.x + cbRaw.w > 1280 || cbRaw.y + cbRaw.h > 720) {
        log("debug", "第 " + row.cy + " 行勾选框超出画面，跳过");
        continue;
      }
      if (dry) {
        picked++;
        log("info", "[dry_run] 可领取第 " + row.cy + " 行（×" + n + "）");
        continue;
      }
      const cb = cbRaw;
      const hit = ctx.match("giftbox/勾选框未选中", TH_CHECKBOX, cb);
      if (hit) {
        ctx.tapHit(hit);
      } else {
        const rgb = avgColorU8(ctx, cb);
        if (buttonSelected(rgb.r, rgb.g, rgb.b))
          continue;
        ctx.tapRoi(cb);
      }
      picked++;
      log("info", "勾选第 " + row.cy + " 行（×" + n + "）");
      ctx.sleep(150);
    }
    return picked;
  };
  const runStack = () => {
    const batches = Math.max(1, opts.maxBatches);
    const scrolls = Math.max(0, opts.scrollsPerBatch);
    const selectLimit = Math.max(1, Math.min(99, opts.maxSelect));
    for (let batch = 0;batch < batches; batch++) {
      if (ctx.cancelled())
        return false;
      let pickedTotal = 0;
      let still = 0;
      for (let page = 0;page <= scrolls; page++) {
        if (ctx.cancelled())
          return false;
        if (!refresh())
          return false;
        if (holdingFull()) {
          ctx.tapRoi(R.giftFullCloseCenter);
          result.stoppedFull = true;
          return true;
        }
        if (ocrHas(ctx, R.emptyTextRoi, "没有符合")) {
          log("info", "筛选后没有符合条件的礼物，整理完成");
          return true;
        }
        pickedTotal += scanPage(selectLimit - pickedTotal, opts.dryRun);
        if (pickedTotal >= selectLimit || page === scrolls)
          break;
        const before = ctx.snapshot(R.listRegion);
        swipePoints(ctx, pointInRect(R.listRegion, 0.622, 0.711), pointInRect(R.listRegion, 0.622, 0.061), 400);
        ctx.sleep(900);
        if (!refresh())
          return false;
        if (isRegionStill(ctx, before, R.listRegion, 0.01)) {
          still++;
          if (still >= 2)
            break;
        } else {
          still = 0;
        }
      }
      if (opts.dryRun) {
        log("info", "[dry_run] 本批可领取 " + pickedTotal + " 堆（未勾选/未领取）");
        return true;
      }
      if (pickedTotal === 0) {
        log("info", "第 " + (batch + 1) + " 批未找到堆叠 <= " + opts.maxStack + " 的狗粮，整理完成");
        return true;
      }
      log("info", "第 " + (batch + 1) + " 批勾选 " + pickedTotal + " 堆，领取选中项目");
      ctx.tapRoi(R.selectedReceiveCenter);
      ctx.sleep(1000);
      const claim = handleClaim();
      if (claim === "full")
        return true;
      if (claim === "claimed")
        result.claimedStacks += pickedTotal;
      else {
        log("error", "点击领取后未见确认弹窗，停止以免重复点击");
        return false;
      }
    }
    log("warn", "达到最大批次数 " + batches + "，停止整理");
    return true;
  };
  const runAll = () => {
    if (opts.dryRun) {
      if (!refresh())
        return false;
      if (holdingFull()) {
        log("warn", "[dry_run] 礼物盒已满提示可见");
        return true;
      }
      if (ctx.match("giftbox/全部领取按钮可领取", TH_BUTTON, R.allReceiveBtn)) {
        log("info", "[dry_run] 全部领取按钮可领取（未点击）");
      } else if (ctx.match("giftbox/全部领取按钮已领完", TH_BUTTON, R.allReceiveBtn)) {
        log("info", "[dry_run] 全部领取按钮已领完");
      } else {
        log("warn", "[dry_run] 未识别到全部领取按钮状态");
      }
      return true;
    }
    let streak = 0;
    for (let i = 0;i < 200; i++) {
      if (ctx.cancelled())
        return false;
      if (!refresh())
        return false;
      if (holdingFull()) {
        ctx.tapRoi(R.giftFullCloseCenter);
        result.stoppedFull = true;
        return true;
      }
      const allHit = ctx.match("giftbox/全部领取按钮可领取", TH_BUTTON, R.allReceiveBtn);
      if (allHit) {
        ctx.tapHit(allHit);
        ctx.sleep(2000);
        const claim = handleClaim();
        if (claim === "full")
          return true;
        if (claim === "claimed") {
          result.claimedStacks++;
          streak = 0;
        } else {
          if (ctx.match("giftbox/全部领取按钮已领完", TH_BUTTON, R.allReceiveBtn)) {
            log("info", "「全部领取」已不可用，筛选范围内狗粮领完");
            return true;
          }
          streak++;
          log("warn", "点击全部领取后未见弹窗（" + streak + "/2）");
          if (streak >= 2)
            return false;
        }
      } else {
        if (ctx.match("giftbox/全部领取按钮已领完", TH_BUTTON, R.allReceiveBtn)) {
          log("info", "「全部领取」已领完，整理完成");
          return true;
        }
        streak++;
        if (streak >= 2)
          return false;
      }
      ctx.sleep(500);
    }
    log("warn", "全部领取达到最大轮次，停止");
    return true;
  };
  log("info", "开始整理礼物盒：模式=" + (opts.all ? "all" : "stack") + " 堆叠上限=" + opts.maxStack + " 每轮最多勾选=" + opts.maxSelect);
  if (!navigateGiftbox())
    return result;
  if (!ensureDenseList(ctx)) {
    log("warn", "礼物盒列表未能确认密排（图标缩放按钮未识别），按当前布局继续（待真机校准）");
  }
  if (!applyFilter())
    return result;
  const completed = opts.all ? runAll() : runStack();
  if (!completed) {
    log("warn", "整理礼物盒未正常完成，已领取 " + result.claimedStacks + " 堆（" + result.claimedRounds + " 轮）");
    result.ok = false;
    return result;
  }
  if (result.stoppedFull) {
    log("warn", "整理礼物盒中止：所持数量已达上限，已领取 " + result.claimedStacks + " 堆（" + result.claimedRounds + " 轮）");
  } else {
    log("info", "整理礼物盒完成：领取 " + result.claimedStacks + " 堆（" + result.claimedRounds + " 轮领取）");
  }
  result.ok = true;
  return result;
}

// games/fgo/flows/_shared/archive_nav.ts
var R2 = {
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  formationEntry: { x: 185, y: 521, w: 235, h: 178 },
  entry: { x: 600, y: 300, w: 680, h: 400 },
  title: { x: 900, y: 0, w: 380, h: 100 },
  dirTop: { x: 1050, y: 175, w: 200, h: 120 },
  filterBtn: { x: 800, y: 80, w: 300, h: 110 },
  filterReset: { x: 100, y: 590, w: 320, h: 90 },
  filterDecide: { x: 900, y: 580, w: 350, h: 120 }
};
var TH2 = {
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
    const menuHit = ctx.match("menu", TH2.menu, R2.mainMenu) || ctx.match("menu_cn", TH2.menu, R2.mainMenu);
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
    openedMenu = ctx.match("inventory/formation", TH2.button, R2.formationEntry) !== null || ctx.match("archive/entry", TH2.entry, R2.entry) !== null;
  }
  if (!openedMenu)
    return fail("主界面菜单未能打开");
  const formHit = ctx.match("inventory/formation", TH2.button, R2.formationEntry);
  if (!formHit)
    return fail("菜单中未找到「编队」入口");
  ctx.tapHit(formHit);
  ctx.sleep(1500);
  if (!refresh())
    return fail("截图失败");
  let entryHit = ctx.match("archive/entry", TH2.entry, R2.entry);
  for (let i = 0;i < 5 && !entryHit; i++) {
    ctx.sleep(600);
    if (!refresh())
      return fail("截图失败");
    entryHit = ctx.match("archive/entry", TH2.entry, R2.entry);
  }
  if (!entryHit)
    return fail("编队菜单未找到「灵基保管室」入口");
  ctx.tapHit(entryHit);
  ctx.sleep(1800);
  let onArchive = false;
  for (let i = 0;i < 8; i++) {
    if (!refresh())
      return fail("截图失败");
    if (ctx.match("archive/title", TH2.title, R2.title) !== null) {
      onArchive = true;
      break;
    }
    ctx.sleep(500);
  }
  if (!onArchive)
    return fail("未进入灵基保管室页面");
  const dirActive = () => ctx.match("archive/dir_active", TH2.dirActive, R2.dirTop) !== null;
  if (direction === "toHeld") {
    for (let i = 0;i < 4; i++) {
      if (!refresh())
        return fail("截图失败");
      if (dirActive())
        break;
      const blue = ctx.match("archive/dir_btn", TH2.button, R2.dirTop);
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
      const blue = ctx.match("archive/dir_btn", TH2.button, R2.dirTop);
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

// games/fgo/flows/_shared/archive_embers.ts
var R3 = {
  dialogConfirm: { x: 650, y: 520, w: 500, h: 170 },
  giftboxFull: { x: 300, y: 180, w: 680, h: 360 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  formationEntry: { x: 185, y: 521, w: 235, h: 178 },
  entry: { x: 600, y: 300, w: 680, h: 400 },
  dirTop: { x: 1050, y: 175, w: 200, h: 120 },
  filterBtn: { x: 800, y: 80, w: 300, h: 110 },
  filterReset: { x: 100, y: 590, w: 320, h: 90 },
  emptyText: { x: 100, y: 380, w: 900, h: 140 },
  listLabels: { x: 50, y: 160, w: 1000, h: 560 },
  selectedCount: { x: 370, y: 105, w: 280, h: 45 },
  panelRegion: { x: 200, y: 150, w: 900, h: 470 },
  filterPanel: { x: 150, y: 130, w: 980, h: 480 },
  starRow: { x: 180, y: 130, w: 940, h: 200 },
  filterDecide: { x: 900, y: 580, w: 350, h: 120 },
  mainDecide: { x: 1010, y: 615, w: 250, h: 95 }
};
var TH3 = {
  title: 0.08,
  dirActive: 0.03,
  entry: 0.1,
  menu: 0.05,
  button: 0.14,
  reset: 0.25,
  decide: 0.02,
  star: 0.02,
  kind: 0.015,
  empty: 0.15,
  expLabel: 0.12
};
var CLASS_TEMPLATE = {
  saber: "archive/class_saber",
  archer: "archive/class_archer",
  lancer: "archive/class_lancer",
  rider: "archive/class_rider",
  caster: "archive/class_caster",
  assassin: "archive/class_assassin",
  berserker: "archive/class_berserker",
  shielder: "archive/class_shielder",
  ruler: "archive/class_ruler",
  avenger: "archive/class_avenger",
  mooncancer: "archive/class_mooncancer",
  alterego: "archive/class_alterego",
  foreigner: "archive/class_foreigner",
  pretender: "archive/class_pretender",
  beast: "archive/class_beast"
};
function runArchiveEmbers(ctx, optsIn) {
  const kind = optsIn.kind === "fou" ? "fou" : "exp";
  const opts = {
    kind,
    servantClass: (optsIn.servantClass || "").toLowerCase(),
    star1: kind === "fou" ? optsIn.star1 !== false : false,
    star2: kind === "fou" ? optsIn.star2 !== false : false,
    star3: optsIn.star3 !== false,
    star4: kind === "fou" ? false : optsIn.star4 !== false,
    star5: kind === "fou" ? false : optsIn.star5 !== false,
    maxSelect: Math.max(1, Math.min(15, Math.trunc(optsIn.maxSelect ?? 15))),
    label: optsIn.label || (kind === "fou" ? "保管室(芙芙)" : "保管室")
  };
  const tag = "[" + opts.label + "] ";
  const log = (level, msg) => ctx.log(level, tag + msg);
  const result = { ok: false, moved: 0, empty: false, reason: "" };
  if (opts.kind === "fou") {
    if (!opts.star1 && !opts.star2 && !opts.star3) {
      result.reason = "未选择任何芙芙星级（1/2/3）";
      log("error", result.reason);
      return result;
    }
    result.reason = "灵基保管室 1~3★ 芙芙取出尚未实机标定（已跳过，避免误选）";
    log("warn", result.reason);
    return result;
  }
  if (!opts.star3 && !opts.star4 && !opts.star5) {
    result.reason = "未选择任何星级";
    log("error", result.reason);
    return result;
  }
  const classTpl = CLASS_TEMPLATE[opts.servantClass];
  if (!classTpl) {
    result.reason = "未知职阶: " + (opts.servantClass || "(空)");
    log("error", result.reason);
    return result;
  }
  const refresh = () => {
    try {
      ctx.refresh();
      return true;
    } catch (e) {
      log("warn", "截图失败");
      return false;
    }
  };
  const nav = openArchive(ctx, { direction: "toHeld", label: opts.label });
  if (!nav.ok) {
    result.reason = nav.reason;
    log("error", result.reason);
    return result;
  }
  log("info", "已切到「灵基保管室 → 所持栏位」方向");
  let panelOpen = false;
  for (let i = 0;i < 3 && !panelOpen; i++) {
    const fb = ctx.match("enhance/filter_btn_active", 0.01, R3.filterBtn) || ctx.match("enhance/filter_btn", TH3.button, R3.filterBtn);
    if (!fb) {
      ctx.sleep(300);
      if (!refresh())
        return result;
      continue;
    }
    ctx.tapHit(fb);
    ctx.sleep(1000);
    if (!refresh())
      return result;
    panelOpen = ctx.match("archive/decide_btn", TH3.decide, R3.filterDecide) !== null;
  }
  if (!panelOpen) {
    result.reason = "保管室筛选面板未打开";
    log("error", result.reason);
    return result;
  }
  let resetDone = false;
  for (let i = 0;i < 4; i++) {
    const rh = ctx.match("giftbox/初始设定按钮", TH3.reset, R3.filterReset);
    if (!rh) {
      if (resetDone)
        break;
      ctx.sleep(350);
      if (!refresh())
        return result;
      continue;
    }
    ctx.tapHit(rh);
    ctx.sleep(500);
    if (!refresh())
      return result;
    resetDone = true;
    log("info", "筛选已重置（回到初始设定）");
    break;
  }
  if (!resetDone) {
    result.reason = "筛选面板未找到「回到初始设定」按钮";
    log("error", result.reason);
    return result;
  }
  let prev = ctx.snapshot(R3.panelRegion);
  for (let i = 0;i < 8; i++) {
    ctx.swipe(700 / 1280, 180 / 720, 700 / 1280, 520 / 720, 500);
    ctx.sleep(450);
    if (!refresh())
      return result;
    const now = ctx.snapshot(R3.panelRegion);
    if (ctx.diffRatio(prev, R3.panelRegion) < 0.01)
      break;
    prev = now;
  }
  const stars = [
    [opts.star5, "archive/star5"],
    [opts.star4, "archive/star4"],
    [opts.star3, "archive/star3"]
  ];
  for (const [want, tpl] of stars) {
    if (!want)
      continue;
    let hit = ctx.match(tpl, TH3.star, R3.starRow);
    if (!hit) {
      ctx.swipe(700 / 1280, 480 / 720, 700 / 1280, 380 / 720, 300);
      ctx.sleep(300);
      if (!refresh())
        return result;
      hit = ctx.match(tpl, TH3.star, R3.starRow);
    }
    if (!hit) {
      result.reason = "筛选面板未找到星级按钮 " + tpl;
      log("error", result.reason);
      return result;
    }
    ctx.tapHit(hit);
    ctx.sleep(220);
    if (!refresh())
      return result;
    if (ctx.match(tpl, TH3.star, R3.starRow) !== null) {
      result.reason = "星级按钮点击后仍为未选中态 " + tpl;
      log("error", result.reason);
      return result;
    }
  }
  let classHit = null;
  for (let i = 0;i < 5 && !classHit; i++) {
    if (!refresh())
      return result;
    classHit = ctx.match(classTpl, TH3.kind, R3.filterPanel);
    if (!classHit) {
      ctx.swipe(700 / 1280, 480 / 720, 700 / 1280, 360 / 720, 300);
      ctx.sleep(300);
    }
  }
  if (!classHit) {
    result.reason = "筛选面板未找到职阶按钮 " + opts.servantClass;
    log("error", result.reason);
    return result;
  }
  ctx.tapHit(classHit);
  ctx.sleep(220);
  if (!refresh())
    return result;
  if (ctx.match(classTpl, TH3.kind, R3.filterPanel) !== null) {
    result.reason = "职阶按钮点击后仍为未选中态 " + opts.servantClass;
    log("error", result.reason);
    return result;
  }
  let expHit = null;
  for (let i = 0;i < 18 && !expHit; i++) {
    if (!refresh())
      return result;
    expHit = ctx.match("archive/exp_btn", TH3.kind, R3.filterPanel);
    if (!expHit) {
      ctx.swipe(700 / 1280, 480 / 720, 700 / 1280, 240 / 720, 300);
      ctx.sleep(280);
    }
  }
  if (!expHit) {
    result.reason = "筛选面板未找到「经验值」种类按钮";
    log("error", result.reason);
    return result;
  }
  ctx.tapHit(expHit);
  ctx.sleep(250);
  if (!refresh())
    return result;
  if (ctx.match("archive/exp_btn", TH3.kind, R3.filterPanel) !== null) {
    result.reason = "「经验值」种类按钮点击后仍为未选中态";
    log("error", result.reason);
    return result;
  }
  const decideHit = (() => {
    if (!refresh())
      return null;
    return ctx.match("archive/decide_btn", TH3.decide, R3.filterDecide);
  })();
  if (!decideHit) {
    result.reason = "筛选面板未找到「决定」按钮";
    log("error", result.reason);
    return result;
  }
  ctx.tapHit(decideHit);
  ctx.sleep(1000);
  if (!refresh())
    return result;
  if (ctx.match("archive/decide_btn", TH3.decide, R3.filterDecide) !== null) {
    result.reason = "筛选面板关闭失败";
    log("error", result.reason);
    return result;
  }
  log("info", "已应用筛选：经验值 + " + opts.servantClass + " + 星级[" + (opts.star5 ? "5" : "") + (opts.star4 ? "4" : "") + (opts.star3 ? "3" : "") + "]");
  if (ctx.match("archive/empty_text", TH3.empty, R3.emptyText) !== null) {
    result.ok = true;
    result.empty = true;
    result.reason = "保管室没有符合条件的种火";
    log("info", result.reason);
    return result;
  }
  const labels = ctx.matchAll("archive/exp_label", TH3.expLabel, R3.listLabels, opts.maxSelect);
  if (labels.length === 0) {
    result.reason = "筛选结果中未识别到经验值种火标签";
    log("warn", result.reason);
    return result;
  }
  let tapped = 0;
  for (const lb of labels.slice(0, opts.maxSelect)) {
    if (ctx.cancelled())
      return result;
    const cx = lb.x;
    const cy = lb.y - 82;
    if (cy < 180 || cy > 620)
      continue;
    ctx.tapRoi({ x: cx, y: cy, w: 1, h: 1 });
    ctx.sleep(160);
    tapped++;
  }
  if (tapped === 0) {
    result.reason = "没有可勾选的经验值种火";
    log("warn", result.reason);
    return result;
  }
  if (!refresh())
    return result;
  let selected = -1;
  try {
    const txt = ctx.ocr(R3.selectedCount);
    const m = txt.replace(/\s/g, "").match(/(\d+)\/(\d+)/);
    if (m)
      selected = parseInt(m[1], 10);
    log("info", "已勾选计数 OCR=[" + txt + "] selected=" + selected + " tapped=" + tapped);
  } catch (e) {
    log("warn", "已选中计数 OCR 失败");
  }
  if (selected <= 0) {
    result.reason = "勾选后已选中计数未确认（OCR=" + selected + "），拒绝点决定";
    log("error", result.reason);
    return result;
  }
  const mainDecide = ctx.match("archive/main_decide_active", TH3.decide, R3.mainDecide);
  if (!mainDecide) {
    result.reason = "保管室主界面未找到已激活的「决定」按钮";
    log("error", result.reason);
    return result;
  }
  ctx.tapHit(mainDecide);
  ctx.sleep(1200);
  if (!refresh())
    return result;
  for (let i = 0;i < 3; i++) {
    const okHit = ctx.match("enhance/confirm_btn", TH3.button, R3.dialogConfirm) || ctx.match("giftbox/领取确认按钮", TH3.button, { x: 700, y: 518, w: 271, h: 79 });
    if (okHit) {
      ctx.tapHit(okHit);
      ctx.sleep(1200);
      if (!refresh())
        return result;
      break;
    }
    if (ctx.match("archive/main_decide_active", TH3.decide, R3.mainDecide) === null)
      break;
    ctx.sleep(400);
  }
  if (!refresh())
    return result;
  if (ctx.match("giftbox/礼物盒已满提示", TH3.button, R3.giftboxFull) !== null) {
    result.reason = "所持栏位已达上限，无法继续取出";
    log("warn", result.reason);
    ctx.tapRoi({ x: 640, y: 560, w: 1, h: 1 });
    ctx.sleep(600);
    return result;
  }
  result.ok = true;
  result.moved = selected;
  result.reason = "已取出 " + selected + " 张";
  log("info", result.reason);
  return result;
}

// games/fgo/flows/_shared/ember_plan.ts
function cumulativeServantExp(level) {
  if (!Number.isFinite(level) || level < 1 || level > 120)
    return null;
  const n = Math.trunc(level);
  if (n <= 90)
    return (n - 1) * n * (n + 1) * 100 / 6;
  const tail90to99 = [
    12567000,
    13021900,
    13532000,
    14116500,
    14795000,
    15587500,
    16514400,
    17596500,
    18855000
  ];
  if (n <= 99)
    return tail90to99[n - 91];
  return tail90to99[8] + (n - 99) * 20311500;
}
function expBetweenLevels(current, target) {
  const a = cumulativeServantExp(current);
  const b = cumulativeServantExp(target);
  if (a === null || b === null || target < current)
    return null;
  return b - a;
}
function emberCardExp(stars, matchingClass, eventMult = 1) {
  const s = Math.max(1, Math.min(5, Math.trunc(stars)));
  const base = Math.pow(3, s - 1) * (matchingClass ? 1200 : 1000);
  return Math.round(base * (eventMult > 0 ? eventMult : 1));
}
function estimateEmberNeed(current, target, stars, matchingClass, eventMult = 1) {
  const needExp = expBetweenLevels(current, target);
  if (needExp === null)
    return null;
  const y = emberCardExp(stars, matchingClass, eventMult);
  return { needExp, needCards: y > 0 ? Math.ceil(needExp / y) : 0, yieldPerCard: y };
}
function parseFirstIntLoose(text) {
  const m = text.replace(/,/g, "").match(/\d+/);
  if (!m)
    return null;
  const v = parseInt(m[0], 10);
  return Number.isFinite(v) ? v : null;
}

// games/fgo/flows/_shared/ember_refill_plan.ts
function planEmberRefill(input) {
  const cost = Math.max(1, Math.trunc(input.battleApCost));
  const maxRuns = Math.max(0, Math.trunc(input.maxRuns));
  if (maxRuns <= 0)
    return { ok: true, runs: 0, spendApples: 0, reason: "max_runs_zero" };
  if (input.ap === null || !Number.isFinite(input.ap) || input.ap < 0) {
    return { ok: false, runs: 0, spendApples: 0, reason: "ap_unknown" };
  }
  const ap = Math.trunc(input.ap);
  const budget = input.maxApBudget !== undefined && input.maxApBudget > 0 ? Math.trunc(input.maxApBudget) : 0;
  let allowedRuns = maxRuns;
  if (budget > 0)
    allowedRuns = Math.min(allowedRuns, Math.floor(budget / cost));
  if (allowedRuns <= 0)
    return { ok: true, runs: 0, spendApples: 0, reason: "ap_budget_exhausted" };
  let runs = Math.min(allowedRuns, Math.floor(ap / cost));
  let spendApples = 0;
  if (runs < allowedRuns) {
    const allowApples = input.allowApples === true;
    const applesLeft = Math.max(0, Math.trunc(input.applesLeft));
    if (allowApples && applesLeft > 0) {
      const extra = Math.min(allowedRuns - runs, applesLeft);
      runs += extra;
      spendApples = extra;
    }
  }
  if (runs <= 0) {
    return { ok: true, runs: 0, spendApples: 0, reason: "ap_or_apple_empty" };
  }
  return { ok: true, runs, spendApples, reason: spendApples > 0 ? "planned_with_apples" : "planned" };
}

// games/fgo/flows/_shared/ember_farm.ts
var EMBER_DIFFICULTIES = ["extreme", "super", "senior", "intermediate", "beginner"];
var EMBER_DIFFICULTY_AP = {
  extreme: 40,
  super: 40,
  senior: 30,
  intermediate: 20,
  beginner: 10
};
function parseEmberFarmOptions(raw) {
  return {
    difficulty: asEnum(raw.ember_difficulty, EMBER_DIFFICULTIES, "extreme"),
    runsPerRefill: Math.max(1, asInt(raw.ember_runs_per_refill, 1)),
    allowApples: asBool(raw.ember_allow_apples, false),
    apples: Math.max(0, asInt(raw.ember_apples, 0)),
    appleKind: asInt(raw.ember_apple_kind, 0),
    maxApBudget: Math.max(0, asInt(raw.ember_max_ap_budget, 0)),
    maxTurn: Math.max(1, asInt(raw.max_turn, 40)),
    settleMs: Math.max(1e4, asInt(raw.settle_ms, 60000)),
    strategy: asStr(raw.strategy, "auto"),
    battleProfile: asStr(raw.battle_profile, "fast"),
    config: asStr(raw.config, ""),
    plan: asStr(raw.plan, ""),
    battlePreset: asStr(raw.battle_preset, ""),
    formationMode: asStr(raw.formation_mode, "smart"),
    formationId: asStr(raw.formation_id, "1"),
    formationFallbackAuto: asBool(raw.formation_fallback_auto, false),
    formationFallbackBuiltin: asBool(raw.formation_fallback_builtin, false)
  };
}
var EMBER_FARM_TMPL = {
  gateTab: "chaldea_gate/主界面页签-迦勒底之门",
  gateTitle: "chaldea_gate/标题-迦勒底之门",
  emberCategory: "ember_loop/ember_category",
  difficultyRow: "ember_loop/difficulty_row",
  startButton: "ember_loop/start_btn",
  apRecovery: "tree/sapling_btn"
};
var EMBER_FARM_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 }
};
var EMBER_FARM_TH = {
  ui: 0.08
};
function probeEmberFarmTemplates(ctx) {
  try {
    ctx.refresh();
    ctx.match(EMBER_FARM_TMPL.gateTab, EMBER_FARM_TH.ui, EMBER_FARM_ROI.probe);
    ctx.match(EMBER_FARM_TMPL.emberCategory, EMBER_FARM_TH.ui, EMBER_FARM_ROI.probe);
    ctx.match(EMBER_FARM_TMPL.difficultyRow, EMBER_FARM_TH.ui, EMBER_FARM_ROI.probe);
    return null;
  } catch (e) {
    return String(e);
  }
}
function runEmberFarm(ctx, opts, apNow = null) {
  const missing = probeEmberFarmTemplates(ctx);
  if (missing) {
    return { ok: false, outcome: "pending_templates", runsDone: 0, applesLeft: opts.apples, reason: missing };
  }
  if (apNow === null) {
    ctx.log("warn", "ember_farm: AP 读取适配层尚未实机校准，无法执行种火补给规划（fail-closed，不点击）");
    return {
      ok: false,
      outcome: "pending_calibration",
      runsDone: 0,
      applesLeft: opts.apples,
      reason: "ember_loop AP 读取适配层待实机校准"
    };
  }
  const plan = planEmberRefill({
    ap: apNow,
    battleApCost: EMBER_DIFFICULTY_AP[opts.difficulty],
    applesLeft: opts.apples,
    maxRuns: opts.runsPerRefill,
    maxApBudget: opts.maxApBudget,
    allowApples: opts.allowApples
  });
  if (!plan.ok) {
    ctx.log("warn", `ember_farm: ${plan.reason}，无法规划种火补给（fail-closed）`);
    return { ok: false, outcome: "failed", runsDone: 0, applesLeft: opts.apples, reason: plan.reason };
  }
  ctx.log("warn", `ember_farm: ember_loop/ 模板预检通过，但导航/难度选择/AP 读取适配层尚未实机校准，骨架阶段不点击（planned_runs=${plan.runs}）`);
  return {
    ok: false,
    outcome: "pending_calibration",
    runsDone: 0,
    applesLeft: opts.apples,
    reason: "ember_loop 导航与种火本适配层待实机校准"
  };
}
function runFpSummonRefill(ctx, opts) {
  if (opts?.confirmed !== true) {
    return { ok: true, outcome: "skipped", draws: 0, reason: "fp_paid_not_confirmed" };
  }
  return {
    ok: false,
    outcome: "pending_calibration",
    draws: 0,
    reason: "友情池导航/付费友情按钮适配层待实机校准（ember_loop/ 模板）"
  };
}

// games/fgo/flows/servant_enhance/flow.ts
var ROI = {
  synthTitle: { x: 1100, y: 0, w: 180, h: 110 },
  skillTitle: { x: 900, y: 0, w: 380, h: 120 },
  enhanceMark: { x: 77, y: 293, w: 240, h: 216 },
  enhanceJudge: { x: 40, y: 85, w: 170, h: 90 },
  bars: { x: 620, y: 80, w: 620, h: 620 },
  filterPanel: { x: 150, y: 130, w: 980, h: 480 },
  menuIcon: { x: 300, y: 500, w: 400, h: 220 },
  noticeClose: { x: 1180, y: 0, w: 100, h: 110 },
  closeBtn: { x: 0, y: 0, w: 260, h: 110 },
  closeBtnWide: { x: 0, y: 0, w: 220, h: 110 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  invMenu: { x: 1089, y: 599, w: 191, h: 86 },
  synthTopTip: { x: 1230, y: 84, w: 50, h: 44 },
  confirmAction: { x: 650, y: 520, w: 500, h: 170 },
  centerMessage: { x: 240, y: 160, w: 800, h: 520 },
  ascendBtn: { x: 880, y: 500, w: 320, h: 130 },
  completeMark: { x: 0, y: 480, w: 560, h: 240 },
  allDoneSlot: { x: 40, y: 250, w: 340, h: 320 },
  level: { x: 396, y: 450, w: 200, h: 47 },
  levelNumber: { x: 442, y: 451, w: 152, h: 46 },
  slot: { x: 394, y: 194, w: 80, h: 84 },
  resultTouch: { x: 390, y: 640, w: 525, h: 65 },
  upgradeBtn: { x: 1000, y: 600, w: 260, h: 100 },
  goto: { x: 900, y: 280, w: 340, h: 120 },
  breakthroughDone: { x: 850, y: 200, w: 400, h: 175 },
  backMenu: { x: 0, y: 0, w: 260, h: 110 },
  tapHint: { x: 340, y: 610, w: 600, h: 110 },
  selectedCount: { x: 405, y: 100, w: 275, h: 50 },
  clearAll: { x: 1040, y: 170, w: 240, h: 80 },
  overflow: { x: 480, y: 520, w: 360, h: 140 },
  detail: { x: 180, y: 520, w: 700, h: 140 },
  itemShort: { x: 330, y: 60, w: 400, h: 100 },
  recommend: { x: 1000, y: 110, w: 170, h: 70 },
  recommendClose: { x: 300, y: 590, w: 320, h: 90 },
  toggle: { x: 750, y: 390, w: 110, h: 100 },
  selectPlusPanel: { x: 0, y: 80, w: 430, h: 630 },
  backBtn: { x: 0, y: 0, w: 230, h: 100 },
  predictedLevel: { x: 1150, y: 538, w: 120, h: 40 },
  qpCost: { x: 1130, y: 325, w: 140, h: 45 },
  fouHp: { x: 425, y: 550, w: 170, h: 45 },
  fouAtk: { x: 615, y: 550, w: 170, h: 45 },
  firstCard: { x: 70, y: 185, w: 130, h: 140 },
  previewHp: { x: 1165, y: 574, w: 115, h: 22 },
  previewAtk: { x: 1165, y: 590, w: 115, h: 24 },
  previewHpLeft: { x: 1050, y: 582, w: 110, h: 22 },
  previewAtkLeft: { x: 1050, y: 598, w: 110, h: 24 },
  filterDecide: { x: 900, y: 580, w: 350, h: 120 },
  mainDecide: { x: 1010, y: 615, w: 250, h: 95 },
  starRow: { x: 180, y: 130, w: 940, h: 200 },
  filterCancel: { x: 650, y: 580, w: 600, h: 130 }
};
var TH4 = {
  synthTitle: 0.02,
  bar: 0.02,
  skillTitle: 0.02,
  pageTitleServant: 0.02,
  enhanceMark: 0.14,
  enhanceJudge: 0.08,
  menuIcon: 0.14,
  noticeClose: 0.02,
  closeBtn: 0.14,
  menu: 0.05,
  invMenu: 0.14,
  default: 0.14,
  overflow: 0.05,
  detail: 0.05,
  clearAllNav: 0.3,
  backMenu: 0.05,
  tapHint: 0.05,
  tapHintCore: 0.1,
  allDone: 0.08,
  itemShort: 0.14,
  recommendClose: 0.04,
  networkError: 0.03,
  confirmWide: 0.08,
  cardUnselectable: 0.03
};
var GRID_COLS = 7;
var GRID_ROWS = 4;
var GRID_COL0_X = 132;
var GRID_COL_PITCH = 120;
var GRID_ROW0_Y = 253;
var GRID_ROW_PITCH = 130;
var EXP_SAMPLE_DELAYS_MS = [0, 420, 570, 430, 580];
function readOpts(ctx) {
  const o = ctx.options || {};
  const star = (k, def) => asBool(o[k], def);
  return {
    stopAfter: asNonEmptyStr(o.stop_after, "all"),
    servantId: asNonEmptyStr(o.servant_id, ""),
    materialMode: (() => {
      const mm = asNonEmptyStr(o.material_mode, "auto");
      return mm === "manual" || mm === "plan" ? mm : "auto";
    })(),
    targetLevel: Math.max(0, asInt(o.target_level, 0)),
    maxRounds: Math.max(1, asInt(o.max_rounds, 120)),
    stopAtCap: asBool(o.stop_at_cap, false),
    useStar: [false, star("use_star1", false), star("use_star2", false), star("use_star3", true), star("use_star4", true), star("use_star5", true)],
    includeFou: false,
    useFou3: asBool(o.use_fou3, false),
    refillGiftbox: asBool(o.refill_giftbox, true),
    refillArchive: asBool(o.refill_archive, true),
    refillFpSummon: asBool(o.refill_fp_summon, false),
    refillFarm: asBool(o.refill_farm, false),
    refillOrder: asNonEmptyStr(o.refill_order, "giftbox,archive,fp,farm").split(",").map((s) => s.trim().toLowerCase()).filter((s) => s !== ""),
    refillMaxRounds: Math.max(0, asInt(o.refill_max_rounds, 20)),
    mailMode: asNonEmptyStr(o.mail_mode, "all") === "stack" ? "stack" : "all",
    mailMaxStack: asInt(o.mail_max_stack, 99),
    mailMaxSelect: asInt(o.mail_max_select, 99),
    mailStar3: asBool(o.mail_star3, true),
    mailStar4: asBool(o.mail_star4, true),
    mailStar5: asBool(o.mail_star5, true),
    mailScrollsPerBatch: asInt(o.mail_scrolls_per_batch, 10),
    mailMaxBatches: asInt(o.mail_max_batches, 20),
    archiveStar3: asBool(o.archive_star3, true),
    archiveStar4: asBool(o.archive_star4, true),
    archiveStar5: asBool(o.archive_star5, true),
    archiveMaxSelect: Math.max(1, asInt(o.archive_max_select, 15)),
    budgetMaxCards: Math.max(0, asInt(o.budget_max_cards, 0)),
    budgetMaxQp: Math.max(0, asInt(o.budget_max_qp, 0))
  };
}
function check(ctx) {
  if (ctx.cancelled())
    throw new Error("flow cancelled");
}
function refreshOk(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}
function hit(ctx, name, thr, roi) {
  return ctx.match(name, thr, roi);
}
function tap(ctx, name, thr, roi) {
  const h = ctx.match(name, thr, roi);
  if (!h)
    return false;
  ctx.tapHit(h);
  return true;
}
function ocrSafe(ctx, roi) {
  try {
    return ctx.ocr(roi);
  } catch (e) {
    return "";
  }
}
function isSynthPage(ctx) {
  return hit(ctx, "enhance/synth_title", TH4.synthTitle, ROI.synthTitle) !== null;
}
function isSkillPage(ctx) {
  return hit(ctx, "enhance/skill_interface", TH4.skillTitle, ROI.skillTitle) !== null;
}
function isMaterialScreen(ctx) {
  return hit(ctx, "enhance/clear_all", TH4.default, ROI.clearAll) !== null;
}
function isEnhancePage(ctx) {
  return hit(ctx, "enhance/interface_mark", TH4.enhanceMark, ROI.enhanceMark) !== null || hit(ctx, "enhance/interface_judge", TH4.enhanceJudge, ROI.enhanceJudge) !== null || hit(ctx, "enhance/page_title_servant", TH4.pageTitleServant, ROI.skillTitle) !== null;
}
function onAscendPage(ctx) {
  return hit(ctx, "enhance/back_menu_btn", TH4.backMenu, ROI.backMenu) !== null;
}
function tapAscendDirect(ctx) {
  const btn = hit(ctx, "enhance/breakthrough_done", TH4.default, ROI.breakthroughDone);
  if (!btn)
    return false;
  ctx.tapHit(btn);
  ctx.sleep(1500);
  if (!refreshOk(ctx))
    return false;
  if (isEnhancePage(ctx)) {
    ctx.log("info", "已通过「前往强化从者」直接返回强化页");
    return true;
  }
  return false;
}
function onTapHint(ctx) {
  if (hit(ctx, "enhance/tap_hint", TH4.tapHint, ROI.tapHint) !== null)
    return true;
  return hit(ctx, "settle/tap_hint_core", TH4.tapHintCore, ROI.resultTouch) !== null;
}
function navigateToSynth(ctx) {
  const deadline = Date.now() + 25000;
  for (;; ) {
    check(ctx);
    if (Date.now() > deadline)
      ctx.fail("未能进入强化菜单，停机保留现场");
    ctx.refresh();
    if (hit(ctx, "enhance/overflow_close", TH4.overflow, ROI.overflow) !== null) {
      tap(ctx, "enhance/overflow_close", TH4.overflow, ROI.overflow);
      ctx.sleep(800);
      continue;
    }
    if (tap(ctx, "enhance/recommend_close", TH4.recommendClose, ROI.recommendClose)) {
      ctx.sleep(800);
      continue;
    }
    if (hit(ctx, "enhance/clear_all", TH4.clearAllNav, ROI.clearAll) !== null) {
      tap(ctx, "enhance/close_btn", TH4.default, ROI.closeBtnWide);
      ctx.sleep(1000);
      continue;
    }
    if (isSkillPage(ctx)) {
      tap(ctx, "enhance/close_btn", TH4.closeBtn, ROI.closeBtn);
      ctx.sleep(1200);
      continue;
    }
    if (hit(ctx, "giftbox/礼物盒界面标志", 0.12, { x: 189, y: 5, w: 328, h: 145 }) !== null) {
      tap(ctx, "后退按钮", 0.03, ROI.backBtn);
      ctx.sleep(1200);
      continue;
    }
    if (onTapHint(ctx)) {
      if (!tap(ctx, "enhance/tap_hint", TH4.tapHint, ROI.tapHint))
        ctx.tapRoi(ROI.resultTouch);
      ctx.sleep(800);
      continue;
    }
    if (isEnhancePage(ctx))
      return "enhance";
    if (isSynthPage(ctx))
      return "synth";
    if (onAscendPage(ctx)) {
      if (tapAscendDirect(ctx))
        continue;
      if (!tap(ctx, "enhance/back_menu_btn", TH4.backMenu, ROI.backMenu)) {
        tap(ctx, "enhance/goto_enhance_text", TH4.default, ROI.goto);
      }
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "enhance/menu_enhance_icon", TH4.menuIcon, ROI.menuIcon)) {
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "enhance/notice_close", TH4.noticeClose, ROI.noticeClose)) {
      ctx.sleep(1000);
      continue;
    }
    if (tap(ctx, "后退按钮", 0.03, ROI.backBtn)) {
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "menu_cn", TH4.menu, ROI.mainMenu) || tap(ctx, "inventory/menu", TH4.invMenu, ROI.invMenu)) {
      ctx.sleep(800);
      continue;
    }
    ctx.sleep(500);
  }
}
function navigateToEnhancePage(ctx) {
  const deadline = Date.now() + 25000;
  for (;; ) {
    check(ctx);
    if (Date.now() > deadline) {
      ctx.log("error", "未能进入从者强化界面，停机保留现场");
      return false;
    }
    if (!refreshOk(ctx))
      return false;
    if (hit(ctx, "enhance/overflow_close", TH4.overflow, ROI.overflow) !== null) {
      tap(ctx, "enhance/overflow_close", TH4.overflow, ROI.overflow);
      ctx.sleep(800);
      continue;
    }
    if (tap(ctx, "enhance/recommend_close", TH4.recommendClose, ROI.recommendClose)) {
      ctx.sleep(800);
      continue;
    }
    if (hit(ctx, "enhance/clear_all", TH4.clearAllNav, ROI.clearAll) !== null) {
      tap(ctx, "enhance/close_btn", TH4.default, ROI.closeBtnWide);
      ctx.sleep(1000);
      continue;
    }
    if (isSkillPage(ctx)) {
      tap(ctx, "enhance/close_btn", TH4.closeBtn, ROI.closeBtn);
      ctx.sleep(1200);
      continue;
    }
    if (hit(ctx, "giftbox/礼物盒界面标志", 0.12, { x: 189, y: 5, w: 328, h: 145 }) !== null) {
      tap(ctx, "后退按钮", 0.03, ROI.backBtn);
      ctx.sleep(1200);
      continue;
    }
    if (onTapHint(ctx)) {
      if (!tap(ctx, "enhance/tap_hint", TH4.tapHint, ROI.tapHint))
        ctx.tapRoi(ROI.resultTouch);
      ctx.sleep(800);
      continue;
    }
    if (isEnhancePage(ctx))
      return true;
    if (onAscendPage(ctx)) {
      if (tapAscendDirect(ctx))
        continue;
      if (!tap(ctx, "enhance/back_menu_btn", TH4.backMenu, ROI.backMenu)) {
        tap(ctx, "enhance/goto_enhance_text", TH4.default, ROI.goto);
      }
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "enhance/menu_enhance_icon", TH4.menuIcon, ROI.menuIcon)) {
      ctx.sleep(1200);
      continue;
    }
    if (isSynthPage(ctx)) {
      const bar = hit(ctx, "enhance/servant_up_bar", TH4.bar, ROI.bars);
      if (bar) {
        ctx.tapHit(bar);
        ctx.sleep(1200);
        continue;
      }
      const sx = 950 / 1280;
      ctx.swipe(sx, 240 / 720, sx, 520 / 720, 800);
      ctx.sleep(600);
      continue;
    }
    if (tap(ctx, "enhance/notice_close", TH4.noticeClose, ROI.noticeClose)) {
      ctx.sleep(1000);
      continue;
    }
    if (tap(ctx, "后退按钮", 0.03, ROI.backBtn)) {
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "menu_cn", TH4.menu, ROI.mainMenu) || tap(ctx, "inventory/menu", TH4.invMenu, ROI.invMenu)) {
      ctx.sleep(800);
      continue;
    }
    ctx.sleep(500);
  }
}
function ensureServantBar(ctx) {
  for (let attempt = 0;attempt < 4; attempt++) {
    check(ctx);
    ctx.refresh();
    const bar = hit(ctx, "enhance/servant_up_bar", TH4.bar, ROI.bars);
    if (bar)
      return bar;
    const r = scrollToTop(ctx, { topTipRoi: ROI.synthTopTip, shouldContinue: () => isSynthPage(ctx) });
    if (r === "left_page")
      ctx.fail("回顶过程中离开了强化菜单，停机保留现场");
    if (r === "fallback") {
      const x = (ROI.bars.x + ROI.bars.w / 2) / 1280;
      ctx.swipe(x, (ROI.bars.y + 160) / 720, x, (ROI.bars.y + 440) / 720, 600, 100);
      ctx.sleep(600);
    }
  }
  ctx.refresh();
  const last = hit(ctx, "enhance/servant_up_bar", TH4.bar, ROI.bars);
  if (!last)
    ctx.fail("回顶后仍未识别到「从者强化」条，停机保留现场");
  return last;
}
function enterEnhancePage(ctx) {
  ctx.refresh();
  const bar = hit(ctx, "enhance/servant_up_bar", TH4.bar, ROI.bars);
  if (!bar)
    ctx.fail("进入从者强化页前未识别到「从者强化」条，停机保留现场");
  ctx.tapHit(bar);
  const deadline = Date.now() + 8000;
  while (Date.now() < deadline) {
    check(ctx);
    ctx.sleep(600);
    ctx.refresh();
    if (isEnhancePage(ctx))
      return;
  }
  ctx.fail("点击「从者强化」条后未进入从者强化页，停机保留现场");
}
var SEL = {
  panel: { x: 0, y: 80, w: 430, h: 630 },
  reselect: { x: 170, y: 8, w: 170, h: 80 },
  zoom: { x: 2, y: 598, w: 110, h: 122 },
  filterBtn: { x: 860, y: 90, w: 170, h: 70 },
  filterReset: { x: 80, y: 590, w: 300, h: 90 },
  filterDecide: { x: 900, y: 590, w: 300, h: 90 },
  list: { x: 70, y: 165, w: 1160, h: 530 }
};
var SELECT_SCROLL_OPTS = {
  trackRoi: { x: 985, y: 145, w: 55, h: 530 },
  topTipRoi: { x: 985, y: 185, w: 55, h: 75 },
  bottomTipRoi: { x: 985, y: 555, w: 55, h: 95 },
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 450,
  settleMs: 500
};
var SERVANT_CLASS_TPL = {
  saber: "archive/class_saber",
  archer: "archive/class_archer",
  lancer: "archive/class_lancer",
  rider: "archive/class_rider",
  caster: "archive/class_caster",
  assassin: "archive/class_assassin",
  berserker: "archive/class_berserker",
  shielder: "archive/class_shielder",
  ruler: "archive/class_ruler",
  avenger: "archive/class_avenger",
  mooncancer: "archive/class_mooncancer",
  alterego: "archive/class_alterego",
  foreigner: "archive/class_foreigner",
  pretender: "archive/class_pretender",
  beast: "archive/class_beast"
};
function isListOpen(ctx) {
  return hit(ctx, "bond_fill/icon_scale_dense", TH4.default, SEL.zoom) !== null || hit(ctx, "bond_fill/icon_scale_large", TH4.default, SEL.zoom) !== null || hit(ctx, "inventory/icon_scale_small", TH4.default, SEL.zoom) !== null;
}
function openSelectList(ctx) {
  ctx.refresh();
  if (isListOpen(ctx))
    return true;
  if (!(tap(ctx, "enhance/servant_select_plus", TH4.default, SEL.panel) || tap(ctx, "enhance/reselect_btn", TH4.default, SEL.reselect))) {
    return false;
  }
  ctx.sleep(1500);
  ctx.refresh();
  return isListOpen(ctx);
}
function applyServantSelectFilter(ctx, info) {
  const rarity = info.rarity;
  if (rarity < 1 || rarity > 5)
    ctx.fail("目标从者稀有度异常（" + rarity + "），无法应用选人筛选");
  const cls = (info.class || "").toLowerCase();
  const classTpl = SERVANT_CLASS_TPL[cls];
  if (!classTpl)
    ctx.fail("目标从者职阶未识别（" + info.class + "），无法应用选人筛选");
  const starTpl = "archive/star" + rarity;
  ctx.refresh();
  if (!openFilterPanelFast(ctx, SEL.filterBtn))
    ctx.fail("未能打开选人筛选面板，停机保留现场");
  if (!resetFilterPanelFast(ctx))
    ctx.fail("选人筛选面板未找到「回到初始设定」按钮，拒绝在旧筛选上选人");
  if (!scrollFilterPanelTop(ctx))
    ctx.fail("选人筛选面板滚动条回顶失败，停机保留现场");
  let starHit = null;
  for (let pass = 0;pass < 2; pass++) {
    starHit = hit(ctx, starTpl, 0.02, ROI.starRow);
    if (starHit && !hitIsLight(ctx, starHit))
      break;
    if (pass === 0) {
      ctx.log("warn", "选人筛选重置后 " + starTpl + " 仍为选中/不可见态，重试一次重置");
      if (!resetFilterPanelFast(ctx))
        ctx.fail("选人筛选面板重试重置失败，停机保留现场");
      if (!scrollFilterPanelTop(ctx))
        ctx.fail("选人筛选面板滚动条回顶失败，停机保留现场");
    } else {
      starHit = null;
    }
  }
  if (!starHit)
    ctx.fail("选人筛选面板未找到星级按钮 " + starTpl + "（重试重置后仍未复位），停机保留现场");
  if (hitIsLight(ctx, starHit))
    ctx.fail("选人筛选重置后星级按钮仍为选中态 " + starTpl + "，停机保留现场");
  ctx.tapHit(starHit);
  if (!waitUntil(ctx, () => hit(ctx, starTpl, 0.02, ROI.starRow) === null, 900, 70)) {
    ctx.fail("选人筛选星级按钮未确认切换为选中态 " + starTpl + "，停机保留现场");
  }
  if (!waitUntil(ctx, () => hitIsLight(ctx, starHit), 600, 70)) {
    ctx.fail("选人筛选星级按钮颜色未变亮 " + starTpl + "，停机保留现场");
  }
  const clsHit = hit(ctx, classTpl, 0.015, ROI.filterPanel);
  if (!clsHit)
    ctx.fail("选人筛选面板未找到职阶按钮 " + classTpl + "，停机保留现场");
  if (hitIsLight(ctx, clsHit))
    ctx.fail("选人筛选重置后职阶按钮仍为选中态 " + classTpl + "，停机保留现场");
  ctx.tapHit(clsHit);
  if (!waitUntil(ctx, () => hit(ctx, classTpl, 0.015, ROI.filterPanel) === null, 900, 70)) {
    ctx.fail("选人筛选职阶按钮未确认切换为选中态 " + classTpl + "，停机保留现场");
  }
  if (!waitUntil(ctx, () => hitIsLight(ctx, clsHit), 600, 70)) {
    ctx.fail("选人筛选职阶按钮颜色未变亮 " + classTpl + "，停机保留现场");
  }
  if (!decideFilterPanelFast(ctx))
    ctx.fail("选人筛选面板决定失败/未关闭，停机保留现场");
  ctx.log("info", "选人筛选已应用：★" + rarity + " + " + cls);
}
function scrollSelectListTop(ctx) {
  if (!refreshOk(ctx))
    return false;
  if (!isScrollbarAtTop(ctx, SELECT_SCROLL_OPTS) && hit(ctx, "scrollbar/thumb_top", 0.02, SELECT_SCROLL_OPTS.trackRoi) === null && hit(ctx, "scrollbar/thumb_bottom", 0.02, SELECT_SCROLL_OPTS.trackRoi) === null) {
    return true;
  }
  for (let t = 0;t < 3; t++) {
    if (isScrollbarAtTop(ctx, SELECT_SCROLL_OPTS))
      return true;
    const r = scrollToTop(ctx, SELECT_SCROLL_OPTS);
    if (r === "reached")
      return true;
    if (r === "left_page")
      return false;
    ctx.sleep(450);
    if (!refreshOk(ctx))
      return false;
  }
  ctx.log("warn", "选人列表滚动条回顶未能确认，回退内容滑动回顶");
  let prev = ctx.snapshot(SEL.list);
  for (let i = 0;i < 6; i++) {
    if (isScrollbarAtTop(ctx, SELECT_SCROLL_OPTS))
      return true;
    swipeList(ctx, 0.12, 0.78, 600);
    ctx.sleep(450);
    if (!refreshOk(ctx))
      return false;
    const now = ctx.snapshot(SEL.list);
    if (ctx.diffRatio(prev, SEL.list) < 0.01)
      break;
    prev = now;
  }
  isScrollbarAtTop(ctx, SELECT_SCROLL_OPTS);
  return true;
}
function swipeList(ctx, fromRatio, toRatio, ms) {
  swipeRect(ctx, SEL.list, fromRatio, toRatio, ms);
}
function callLocate(ctx, servantId, banned) {
  const args = JSON.stringify({ servant_id: servantId, banned, layout: "enhance" });
  try {
    return ctx.callNative("fgo.servant-locate", args);
  } catch (e) {
    ctx.fail("fgo.servant-locate 查询失败: " + String(e));
    throw e;
  }
}
function callVerify(ctx, servantId) {
  try {
    return ctx.callNative("fgo.servant-verify", JSON.stringify({ servant_id: servantId }));
  } catch (e) {
    ctx.fail("fgo.servant-verify 查询失败: " + String(e));
    throw e;
  }
}
function callInfo(ctx, servantId) {
  try {
    return ctx.callNative("fgo.servant-info", JSON.stringify({ servant_id: servantId }));
  } catch (e) {
    ctx.fail("fgo.servant-info 查询失败: " + String(e));
    throw e;
  }
}
function normalizeOcrText(t) {
  return t.replace(/[\s:：·.,，。()（）]/g, "");
}
function enhanceServantName(ctx) {
  const rois = [
    { x: 150, y: 625, w: 110, h: 20 },
    { x: 135, y: 623, w: 140, h: 24 },
    { x: 115, y: 623, w: 180, h: 24 }
  ];
  for (const roi of rois) {
    const t = normalizeOcrText(ocrSafe(ctx, roi));
    if (t.length >= 2)
      return t;
  }
  return "";
}
function verifySelectedTarget(ctx, servantId) {
  const v = callVerify(ctx, servantId);
  if (v.ok)
    return true;
  if (!v.level_ok || v.plus_present)
    return false;
  const info = callInfo(ctx, servantId);
  const want = normalizeOcrText(info.name || "");
  if (!want)
    return false;
  const got = enhanceServantName(ctx);
  if (!got)
    return false;
  if (got === want)
    return true;
  if (Math.abs(got.length - want.length) <= 1 && got.length >= Math.max(3, want.length - 1) && (want.indexOf(got) >= 0 || got.indexOf(want) >= 0))
    return true;
  return false;
}
function selectServant(ctx, servantId) {
  ctx.refresh();
  const onEnhance = isEnhancePage(ctx) && !isListOpen(ctx) && !isMaterialScreen(ctx);
  if (onEnhance) {
    const noServant = hit(ctx, "enhance/servant_select_plus", TH4.default, SEL.panel) !== null;
    if (!noServant) {
      let ok = false;
      for (let tryN = 0;tryN < 3 && !ok; tryN++) {
        if (tryN > 0) {
          ctx.sleep(450);
          if (!refreshOk(ctx))
            break;
        }
        ok = verifySelectedTarget(ctx, servantId);
      }
      if (ok) {
        ctx.log("info", "当前已选中目标从者，跳过选人");
        return;
      }
      ctx.fail("强化页已选从者但身份/数值核验重试 3 次仍失败，为避免误清空已选从者停机保留现场");
    }
  }
  if (!openSelectList(ctx))
    ctx.fail("未能打开从者选择列表（「+」/重新选择均未命中），停机保留现场");
  const info = callInfo(ctx, servantId);
  applyServantSelectFilter(ctx, info);
  if (!ensureFinestList(ctx))
    ctx.fail("从者选择列表未能切到最密档（4x4），停机保留现场");
  if (!scrollSelectListTop(ctx))
    ctx.log("warn", "选人列表回顶未确认，从当前可见页开始查找");
  const banned = [];
  let lastClick = null;
  for (let page = 0;page < 40; page++) {
    check(ctx);
    if (!refreshOk(ctx))
      ctx.fail("选人列表刷新失败，停机保留现场");
    let located = null;
    for (const delay of EXP_SAMPLE_DELAYS_MS) {
      if (delay > 0)
        ctx.sleep(delay);
      check(ctx);
      const r = callLocate(ctx, servantId, banned);
      if (r.found) {
        located = r;
        break;
      }
    }
    if (located) {
      if (typeof located.hitId !== "number")
        ctx.fail("头像定位命中但缺少可点击 hitId，停机保留现场");
      ctx.log("info", "选人候选 score=" + located.score.toFixed(3) + " second=" + located.second.toFixed(3) + " at (" + located.center.x + "," + located.center.y + ")");
      ctx.tapHit({ id: located.hitId });
      lastClick = { x: located.center.x, y: located.center.y };
      let verified = false;
      let leftList = false;
      for (let t = 0;t < 8 && !verified; t++) {
        ctx.sleep(450);
        if (!refreshOk(ctx))
          ctx.fail("核验刷新画面失败，停机保留现场");
        if (isListOpen(ctx))
          continue;
        leftList = true;
        if (!isMaterialScreen(ctx) && verifySelectedTarget(ctx, servantId)) {
          verified = true;
          break;
        }
      }
      if (verified)
        return;
      if (leftList) {
        ctx.fail("点击从者后已离开列表但目标从者核验失败，停机保留现场");
      }
      if (lastClick)
        banned.push({ x: lastClick.x, y: lastClick.y });
      if (!openSelectList(ctx))
        ctx.fail("选错从者后无法重新打开列表，停机保留现场");
      if (!ensureFinestList(ctx))
        ctx.fail("重新打开列表后未能切到最密档（4x4），停机保留现场");
      continue;
    }
    if (isScrollbarAtBottom(ctx, SELECT_SCROLL_OPTS)) {
      ctx.fail("选人列表已滚动到底部仍未定位到目标从者（筛选 " + info.rarity + "★/" + info.class + "），停机保留现场");
    }
    const before = ctx.snapshot(SEL.list);
    swipeList(ctx, 0.75, 0.07, 800);
    ctx.sleep(500);
    if (!refreshOk(ctx))
      ctx.fail("选人列表翻页刷新失败，停机保留现场");
    if (ctx.diffRatio(before, SEL.list) < 0.01) {
      ctx.fail("选人列表翻页后画面无变化（已到底），仍未定位到目标从者，停机保留现场");
    }
  }
  ctx.fail("选人列表翻页 40 轮仍未定位到目标从者，停机保留现场");
}
function parseFirstInt(text) {
  let value = -1;
  let seen = false;
  for (let i = 0;i < text.length; i++) {
    const c = text[i];
    if (c >= "0" && c <= "9") {
      if (value < 0)
        value = 0;
      value = value * 10 + (c.charCodeAt(0) - 48);
      seen = true;
      if (value > 1e6)
        return null;
    } else if (seen && c !== "," && c !== ".") {
      break;
    }
  }
  if (!seen)
    return null;
  return value;
}
function ocrLevel(ctx, roi) {
  let text = "";
  try {
    text = ctx.ocr(roi);
  } catch (e) {
    return null;
  }
  const v = parseFirstInt(text);
  if (v === null || v < 1 || v > 120)
    return null;
  return v;
}
function parseSelectedCountText(text) {
  const slash = text.indexOf("/");
  if (slash < 0)
    return null;
  const head = text.slice(0, slash).trim();
  let begin = head.length;
  while (begin > 0 && head[begin - 1] >= "0" && head[begin - 1] <= "9")
    begin--;
  if (begin === head.length)
    return null;
  const v = parseInt(head.slice(begin), 10);
  if (isNaN(v) || v < 0 || v > 20)
    return null;
  return v;
}
function selectedCount(ctx) {
  let text = "";
  try {
    text = ctx.ocr(ROI.selectedCount);
  } catch (e) {
    return null;
  }
  return parseSelectedCountText(text);
}
function emberStarFromName(text) {
  if (text.indexOf("业火") >= 0)
    return 5;
  if (text.indexOf("猛火") >= 0)
    return 4;
  if (text.indexOf("大火") >= 0)
    return 3;
  if (text.indexOf("灯火") >= 0)
    return 2;
  if (text.indexOf("种火") >= 0)
    return 1;
  return null;
}
function starEnabled(opts, star) {
  if (star < 1 || star > 5)
    return false;
  return opts.useStar[star];
}
function ascendCaps(rarity) {
  switch (rarity) {
    case 5:
      return [50, 60, 70, 80, 90];
    case 4:
      return [40, 50, 60, 70, 80];
    case 3:
      return [30, 40, 50, 60, 70];
    case 2:
      return [25, 35, 45, 55, 65];
    case 1:
      return [20, 30, 40, 50, 60];
    case 0:
      return [25, 35, 45, 55, 65];
    default:
      return [60, 60, 60, 60, 60];
  }
}
function rarityCap(rarity) {
  switch (rarity) {
    case 0:
      return 65;
    case 1:
      return 60;
    case 2:
      return 65;
    case 3:
      return 70;
    case 4:
      return 80;
    case 5:
      return 90;
    default:
      return 90;
  }
}
function resolveTargetLevel(opts, rarity) {
  if (opts.targetLevel >= 1)
    return Math.min(120, opts.targetLevel);
  if (rarity !== null)
    return rarityCap(rarity);
  return 90;
}
function openMaterialScreen(ctx) {
  if (!refreshOk(ctx))
    return false;
  const slotHit = hit(ctx, "enhance/slot_mark", TH4.default, ROI.slot);
  if (slotHit) {
    ctx.tapHit(slotHit);
  } else {
    ctx.tapRoi(ROI.slot);
  }
  return waitUntil(ctx, () => hit(ctx, "enhance/clear_all", TH4.default, ROI.clearAll) !== null || selectedCount(ctx) !== null, 3200, 100);
}
function clearPreselected(ctx) {
  if (!refreshOk(ctx))
    return false;
  if (hit(ctx, "enhance/slot_mark", TH4.default, ROI.slot))
    return true;
  if (!openMaterialScreen(ctx)) {
    ctx.log("error", "未能进入素材选择页确认预选素材，停机；请在游戏中点「清除全部选择」后重试");
    return false;
  }
  ensureDenseList(ctx);
  if (!tap(ctx, "enhance/clear_all", TH4.default, ROI.clearAll)) {
    ctx.log("error", "素材选择页未命中「清除全部选择」按钮，无法确认已清空预选素材，停机");
    return false;
  }
  ctx.sleep(700);
  if (!refreshOk(ctx))
    return false;
  const n = selectedCount(ctx);
  if (n !== 0) {
    ctx.log("error", "清除预选素材后未能确认计数为 0（OCR=" + n + "），停机；请在游戏中手动清除后重试");
    return false;
  }
  if (!tap(ctx, "enhance/confirm_btn", TH4.default, ROI.confirmAction)) {
    tap(ctx, "enhance/close_btn", TH4.default, ROI.closeBtnWide);
  }
  ctx.sleep(1000);
  if (!refreshOk(ctx))
    return false;
  if (hit(ctx, "enhance/clear_all", TH4.default, ROI.clearAll)) {
    ctx.log("error", "清除后仍停留在素材选择页，停机保留现场");
    return false;
  }
  return hit(ctx, "enhance/page_title_servant", TH4.pageTitleServant, ROI.skillTitle) !== null;
}
function isFirstCardUnselectable(ctx) {
  if (hit(ctx, "enhance/card_cap_unselectable", TH4.cardUnselectable, ROI.firstCard) !== null)
    return "已达上限/不可选对象";
  if (hit(ctx, "enhance/card_unselectable", TH4.cardUnselectable, ROI.firstCard) !== null)
    return "非选择对象";
  return null;
}
function selectMaterialsManual(ctx, opts) {
  if (!openMaterialScreen(ctx)) {
    ctx.log("error", "手动选材未能进入素材选择页，停机");
    return "failed";
  }
  if (!ensureFinestList(ctx)) {
    ctx.log("error", "手动选材未能切到最密档（4x4 / 7 列），停机");
    return "failed";
  }
  if (!scrollMaterialListTop(ctx)) {
    ctx.log("warn", "手动选材：素材列表回顶未确认，继续按当前显示扫描");
  }
  const unsel = isFirstCardUnselectable(ctx);
  if (unsel) {
    ctx.log("info", "手动选材：左上角首格显示「" + unsel + "」，已无合适素材，返回补给");
    if (!closeMaterialScreen(ctx))
      return "failed";
    return "empty";
  }
  if (tap(ctx, "enhance/clear_all", TH4.default, ROI.clearAll)) {
    ctx.sleep(700);
    if (!refreshOk(ctx))
      return "failed";
  }
  const initial = selectedCount(ctx);
  if (initial !== 0) {
    ctx.log("error", "手动选材前未能确认预选素材已清空（OCR=" + initial + "），停机");
    return "failed";
  }
  let selected = 0;
  let swipes = 0;
  let emptyRounds = 0;
  const listRoi = { x: 80, y: 170, w: 920, h: 520 };
  while (selected < 20 && swipes <= 30 && !ctx.cancelled()) {
    let progressed = false;
    for (let row = 0;row < GRID_ROWS; row++) {
      if (selected >= 20 || ctx.cancelled())
        break;
      for (let col = 0;col < GRID_COLS; col++) {
        if (selected >= 20 || ctx.cancelled())
          break;
        const cx = GRID_COL0_X + col * GRID_COL_PITCH;
        const cy = GRID_ROW0_Y + row * GRID_ROW_PITCH;
        const nameRoi = { x: cx - 52, y: cy + 32, w: 104, h: 28 };
        const text = ocrSafe(ctx, nameRoi);
        const star = emberStarFromName(text);
        const allowed = star !== null && starEnabled(opts, star);
        if (!allowed)
          continue;
        ctx.tapRoi({ x: cx, y: cy, w: 1, h: 1 });
        ctx.sleep(350);
        if (!refreshOk(ctx))
          return "failed";
        const nc = selectedCount(ctx);
        if (nc !== null) {
          if (nc > selected)
            progressed = true;
          selected = nc;
        } else {
          selected += 1;
          progressed = true;
        }
      }
    }
    if (ctx.cancelled())
      return "failed";
    if (selected >= 20)
      break;
    if (!progressed) {
      emptyRounds++;
      if (emptyRounds >= 3)
        break;
    } else {
      emptyRounds = 0;
    }
    const before = ctx.snapshot(listRoi);
    const x = 600 / 1280;
    ctx.swipe(x, 560 / 720, x, 200 / 720, 800);
    ctx.sleep(500);
    if (!refreshOk(ctx))
      return "failed";
    if (ctx.diffRatio(before, listRoi) < 0.01)
      break;
    swipes++;
  }
  if (ctx.cancelled())
    return "failed";
  if (selected === 0)
    return "empty";
  ctx.log("info", "手动选材完成：已选 " + selected + " 张，点决定");
  if (!tap(ctx, "enhance/confirm_btn", TH4.default, ROI.confirmAction)) {
    ctx.log("error", "手动选材后未找到决定按钮，停机保留现场");
    return "failed";
  }
  ctx.sleep(1000);
  refreshOk(ctx);
  return "ok";
}
function predictedLevel(ctx) {
  const texts = [
    ocrSafe(ctx, ROI.predictedLevel),
    ocrSafe(ctx, { x: 1100, y: 530, w: 170, h: 50 }),
    ocrSafe(ctx, { x: 1050, y: 520, w: 230, h: 70 })
  ];
  for (const t of texts) {
    const runs = t.replace(/,/g, "").match(/[0-9]+/g);
    if (!runs)
      continue;
    const v = parseInt(runs[runs.length - 1], 10);
    if (v >= 1 && v <= 120)
      return v;
  }
  return null;
}
function qpCostPreview(ctx) {
  const text = ocrSafe(ctx, ROI.qpCost);
  return parseFirstIntLoose(text);
}
function selectMaterialsPlan(ctx, opts, target, maxCardsAllowed, qpSpent) {
  if (!openMaterialScreen(ctx)) {
    ctx.log("error", "plan 选材未能进入素材选择页，停机");
    return { outcome: "failed", cards: 0, qp: 0 };
  }
  if (!ensureFinestList(ctx)) {
    ctx.log("error", "plan 选材未能切到最密档（4x4 / 7 列），停机");
    return { outcome: "failed", cards: 0, qp: 0 };
  }
  if (!scrollMaterialListTop(ctx)) {
    ctx.log("warn", "plan 选材：素材列表回顶未确认，继续按当前显示扫描");
  }
  const unsel = isFirstCardUnselectable(ctx);
  if (unsel) {
    ctx.log("info", "plan 选材：左上角首格显示「" + unsel + "」，已无合适素材，返回补给");
    if (!closeMaterialScreen(ctx))
      return { outcome: "failed", cards: 0, qp: 0 };
    return { outcome: "empty", cards: 0, qp: 0 };
  }
  if (tap(ctx, "enhance/clear_all", TH4.default, ROI.clearAll)) {
    ctx.sleep(700);
    if (!refreshOk(ctx))
      return { outcome: "failed", cards: 0, qp: 0 };
  }
  const initial = selectedCount(ctx);
  if (initial !== 0) {
    ctx.log("error", "plan 选材前未能确认预选素材已清空（OCR=" + initial + "），停机");
    return { outcome: "failed", cards: 0, qp: 0 };
  }
  const cap = Math.max(1, Math.min(20, maxCardsAllowed));
  let selected = 0;
  let swipes = 0;
  let emptyRounds = 0;
  let targetReached = false;
  const listRoi = { x: 80, y: 170, w: 920, h: 520 };
  const beforePred = predictedLevel(ctx);
  ctx.log("info", "plan 选材：目标 Lv." + target + "，预测等级=" + (beforePred === null ? "未知" : "Lv." + beforePred) + "，本批上限=" + cap + " 张");
  while (selected < cap && swipes <= 30 && !ctx.cancelled()) {
    const pred = predictedLevel(ctx);
    if (pred !== null && pred >= target) {
      targetReached = true;
      break;
    }
    const cands = [];
    for (let row = 0;row < GRID_ROWS; row++) {
      for (let col = 0;col < GRID_COLS; col++) {
        const cx = GRID_COL0_X + col * GRID_COL_PITCH;
        const cy = GRID_ROW0_Y + row * GRID_ROW_PITCH;
        const nameRoi = { x: cx - 52, y: cy + 32, w: 104, h: 28 };
        const text = ocrSafe(ctx, nameRoi);
        const star = emberStarFromName(text);
        if (star !== null && starEnabled(opts, star))
          cands.push({ cx, cy, star });
      }
    }
    cands.sort((a, b) => b.star - a.star);
    let progressed = false;
    for (const c of cands) {
      if (selected >= cap || ctx.cancelled())
        break;
      const p = predictedLevel(ctx);
      if (p !== null && p >= target) {
        targetReached = true;
        break;
      }
      ctx.tapRoi({ x: c.cx, y: c.cy, w: 1, h: 1 });
      ctx.sleep(350);
      if (!refreshOk(ctx))
        return { outcome: "failed", cards: 0, qp: 0 };
      const nc = selectedCount(ctx);
      if (nc !== null) {
        if (nc > selected)
          progressed = true;
        selected = nc;
      } else {
        selected += 1;
        progressed = true;
      }
      const np = predictedLevel(ctx);
      if (np !== null && np >= target) {
        targetReached = true;
        break;
      }
    }
    if (ctx.cancelled())
      return { outcome: "failed", cards: 0, qp: 0 };
    if (targetReached || selected >= cap)
      break;
    if (!progressed) {
      emptyRounds++;
      if (emptyRounds >= 3)
        break;
    } else {
      emptyRounds = 0;
    }
    const before = ctx.snapshot(listRoi);
    const x = 600 / 1280;
    ctx.swipe(x, 560 / 720, x, 200 / 720, 800);
    ctx.sleep(500);
    if (!refreshOk(ctx))
      return { outcome: "failed", cards: 0, qp: 0 };
    if (ctx.diffRatio(before, listRoi) < 0.01)
      break;
    swipes++;
  }
  if (ctx.cancelled())
    return { outcome: "failed", cards: 0, qp: 0 };
  if (selected === 0) {
    if (targetReached) {
      if (!closeMaterialScreen(ctx))
        return { outcome: "failed", cards: 0, qp: 0 };
      return { outcome: "reached", cards: 0, qp: 0 };
    }
    return { outcome: "empty", cards: 0, qp: 0 };
  }
  const qpOpt = qpCostPreview(ctx);
  if (opts.budgetMaxQp > 0 && qpOpt === null) {
    ctx.log("error", "plan 选材：已配置 QP 预算上限但未能读取预计消耗 QP（fail-closed），取消本批");
    if (!closeMaterialScreen(ctx))
      ctx.fail("plan 选材取消后未能回到强化页，停机保留现场");
    return { outcome: "failed", cards: 0, qp: 0 };
  }
  const qp = qpOpt ?? 0;
  if (opts.budgetMaxQp > 0 && qp > 0 && qpSpent + qp > opts.budgetMaxQp) {
    ctx.log("warn", "plan 选材：QP 预算不足（已花 " + qpSpent + " + 本批 " + qp + " > 上限 " + opts.budgetMaxQp + "），取消本批");
    if (!closeMaterialScreen(ctx))
      ctx.fail("plan 选材超预算取消后未能回到强化页，停机保留现场");
    return { outcome: "budget", cards: 0, qp: 0 };
  }
  ctx.log("info", "plan 选材完成：已选 " + selected + " 张，预测等级=" + (targetReached ? "达标" : "未达标") + "，预计消耗 QP=" + qp + "，点决定");
  if (!tap(ctx, "enhance/confirm_btn", TH4.default, ROI.confirmAction)) {
    ctx.log("error", "plan 选材后未找到决定按钮，停机保留现场");
    return { outcome: "failed", cards: 0, qp: 0 };
  }
  ctx.sleep(1000);
  refreshOk(ctx);
  return { outcome: "ok", cards: selected, qp };
}
function parseFouValue(text) {
  const t = text.replace(/[Oo]/g, "0").replace(/[,\s]/g, "");
  const m = t.match(/(\d+)\/(\d+)/);
  if (m)
    return parseInt(m[1], 10);
  const runs = t.match(/[0-9]+/g);
  if (!runs)
    return null;
  for (const r of runs) {
    const v = parseInt(r, 10);
    if (v <= 2000)
      return v;
  }
  return null;
}
function readFouBonus(ctx) {
  return {
    hp: parseFouValue(ocrSafe(ctx, ROI.fouHp)),
    atk: parseFouValue(ocrSafe(ctx, ROI.fouAtk))
  };
}
function hitRect(h) {
  return {
    x: Math.max(0, Math.round(h.x - h.w / 2)),
    y: Math.max(0, Math.round(h.y - h.h / 2)),
    w: Math.max(1, Math.round(h.w)),
    h: Math.max(1, Math.round(h.h))
  };
}
function hitIsLight(ctx, h) {
  const c = ctx.avgColor(hitRect(h));
  const mn = Math.min(c.r, c.g, c.b);
  return mn >= 120;
}
function fouFirstCardRedBorder(ctx) {
  const cx = GRID_COL0_X;
  const cy = GRID_ROW0_Y;
  const strips = [
    { x: cx - 54, y: cy - 68, w: 108, h: 6 },
    { x: cx - 54, y: cy + 62, w: 108, h: 6 },
    { x: cx - 60, y: cy - 59, w: 6, h: 118 },
    { x: cx + 54, y: cy - 59, w: 6, h: 118 }
  ];
  let sr = 0;
  let sg = 0;
  let sb = 0;
  for (const r of strips) {
    const c = ctx.avgColor(r);
    sr += c.r;
    sg += c.g;
    sb += c.b;
  }
  const r = sr / strips.length;
  const g = sg / strips.length;
  const b = sb / strips.length;
  return r > 160 && g < 120 && b < 120 && r - g > 80 && r - b > 80;
}
function parseDeltaInt(text) {
  const raw = text.replace(/[Oo]/g, "0").replace(/,/g, "").replace(/\s/g, "");
  const m = raw.match(/[0-9]+/g);
  if (m && m.length > 0) {
    const v = parseInt(m[m.length - 1], 10);
    if (!Number.isFinite(v) || v < 0 || v > 1000)
      return null;
    return v;
  }
  if (raw.indexOf("强化") >= 0 || raw.indexOf("化") >= 0)
    return 0;
  return null;
}
function readPreviewDelta(ctx, side = "right") {
  const hpRoi = side === "right" ? ROI.previewHp : ROI.previewHpLeft;
  const atkRoi = side === "right" ? ROI.previewAtk : ROI.previewAtkLeft;
  for (let i = 0;i < 4; i++) {
    const hp = parseDeltaInt(ocrSafe(ctx, hpRoi));
    const atk = parseDeltaInt(ocrSafe(ctx, atkRoi));
    if (hp !== null && atk !== null)
      return { hp, atk };
    if (i < 3) {
      ctx.sleep(90);
      refreshOk(ctx);
    }
  }
  return null;
}
function selectedCountRobust(ctx) {
  const text = ocrSafe(ctx, ROI.selectedCount).replace(/\s/g, "");
  const m = text.match(/(\d+)\/(\d+)/);
  if (m)
    return parseInt(m[1], 10);
  return selectedCount(ctx);
}
var STAR_BLUE_TH = 0.02;
var KIND_BLUE_TH = 0.015;
var PANEL_SCROLL_OPTS = {
  trackRoi: { x: 1090, y: 80, w: 100, h: 580 },
  topTipRoi: { x: 1090, y: 95, w: 100, h: 40 },
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 240,
  settleMs: 180
};
var MATERIAL_SCROLL_OPTS = {
  trackRoi: { x: 985, y: 150, w: 55, h: 520 },
  topTipRoi: { x: 985, y: 190, w: 55, h: 40 },
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 300,
  settleMs: 200
};
function waitUntil(ctx, cond, timeoutMs, intervalMs = 80) {
  const deadline = Date.now() + timeoutMs;
  for (;; ) {
    if (!refreshOk(ctx))
      return false;
    if (cond())
      return true;
    if (Date.now() >= deadline)
      return false;
    ctx.sleep(intervalMs);
  }
}
function waitStable(ctx, roi, timeoutMs = 800, intervalMs = 60) {
  const deadline = Date.now() + timeoutMs;
  let prev = ctx.snapshot(roi);
  for (;; ) {
    if (Date.now() >= deadline)
      return true;
    ctx.sleep(intervalMs);
    if (!refreshOk(ctx))
      return false;
    const now = ctx.snapshot(roi);
    if (ctx.diffRatio(prev, roi) < 0.008)
      return true;
    prev = now;
  }
}
function scrollFilterPanelTop(ctx) {
  if (!refreshOk(ctx))
    return false;
  if (isScrollbarAtTop(ctx, PANEL_SCROLL_OPTS))
    return true;
  const r = scrollToTop(ctx, PANEL_SCROLL_OPTS);
  if (r === "reached")
    return true;
  if (isScrollbarAtTop(ctx, PANEL_SCROLL_OPTS))
    return true;
  ctx.log("warn", "筛选面板滚动条回顶结果=" + r + "，回退内容滑动回顶");
  for (let i = 0;i < 4; i++) {
    if (isScrollbarAtTop(ctx, PANEL_SCROLL_OPTS))
      return true;
    ctx.swipe(700 / 1280, 180 / 720, 700 / 1280, 500 / 720, 350);
    waitStable(ctx, { x: 200, y: 150, w: 900, h: 470 }, 350, 60);
  }
  return isScrollbarAtTop(ctx, PANEL_SCROLL_OPTS);
}
function scrollFilterPanelToKinds(ctx) {
  if (!refreshOk(ctx))
    return false;
  if (hit(ctx, "archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel) !== null)
    return true;
  for (let attempt = 0;attempt < 3; attempt++) {
    const thumb = hit(ctx, "scrollbar/thumb_top", 0.02, PANEL_SCROLL_OPTS.trackRoi);
    if (!thumb) {
      ctx.log("warn", "筛选面板滚动到种类：未识别到滚动条滑块");
      return false;
    }
    const targetY = 243 + attempt * 8;
    ctx.log("info", "筛选面板滚动到种类：滑块中心=(" + thumb.x + "," + thumb.y + ") 目标 y=" + targetY);
    ctx.swipe(thumb.x / 1280, thumb.y / 720, thumb.x / 1280, targetY / 720, 320, 70);
    if (waitUntil(ctx, () => hit(ctx, "archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel) !== null, 600, 60))
      return true;
    const t2 = hit(ctx, "scrollbar/thumb_top", 0.02, PANEL_SCROLL_OPTS.trackRoi);
    ctx.log("info", "筛选面板滚动到种类：拖动后滑块中心=" + (t2 ? "(" + t2.x + "," + t2.y + ")" : "null"));
  }
  return false;
}
function scrollMaterialListTop(ctx) {
  if (!refreshOk(ctx))
    return false;
  for (let t = 0;t < 2; t++) {
    if (isScrollbarAtTop(ctx, MATERIAL_SCROLL_OPTS))
      return true;
    const r = scrollToTop(ctx, MATERIAL_SCROLL_OPTS);
    if (r === "reached")
      return true;
    if (r === "left_page")
      return false;
  }
  if (ctx.match("scrollbar/thumb_top", 0.02, MATERIAL_SCROLL_OPTS.trackRoi) === null)
    return true;
  ctx.log("warn", "素材列表滚动条回顶未确认，回退内容滑动回顶");
  for (let i = 0;i < 4; i++) {
    ctx.swipe(600 / 1280, 220 / 720, 600 / 1280, 560 / 720, 320);
    waitStable(ctx, { x: 80, y: 170, w: 920, h: 520 }, 320, 60);
  }
  return true;
}
function panelOpen(ctx) {
  return hit(ctx, "archive/decide_btn", KIND_BLUE_TH, ROI.filterDecide) !== null || hit(ctx, "enhance/filter_decide", TH4.default, SEL.filterDecide) !== null;
}
function openFilterPanelFast(ctx, filterBtnRoi) {
  const fb = hit(ctx, "enhance/filter_btn_active", 0.01, filterBtnRoi) || hit(ctx, "enhance/filter_btn", TH4.default, filterBtnRoi);
  if (!fb)
    return false;
  ctx.tapHit(fb);
  if (!waitUntil(ctx, () => panelOpen(ctx), 1400, 70))
    return false;
  waitStable(ctx, { x: 180, y: 130, w: 920, h: 470 }, 600, 60);
  ctx.sleep(150);
  return refreshOk(ctx);
}
function resetFilterPanelFast(ctx) {
  const rh = hit(ctx, "enhance/filter_reset", TH4.default, SEL.filterReset) || hit(ctx, "giftbox/初始设定按钮", 0.25, { x: 100, y: 590, w: 320, h: 90 });
  if (!rh)
    return false;
  const roi = { x: 180, y: 130, w: 920, h: 470 };
  const before = ctx.snapshot(roi);
  ctx.tapHit(rh);
  waitUntil(ctx, () => ctx.diffRatio(before, roi) > 0.008, 450, 50);
  waitStable(ctx, roi, 450, 50);
  return refreshOk(ctx);
}
function decideFilterPanelFast(ctx) {
  const decide = hit(ctx, "enhance/filter_decide", TH4.default, SEL.filterDecide) || hit(ctx, "archive/decide_btn", KIND_BLUE_TH, ROI.filterDecide);
  if (!decide)
    return false;
  ctx.tapHit(decide);
  return waitUntil(ctx, () => !panelOpen(ctx), 1300, 70);
}
function applyFou3Filter(ctx) {
  if (!openFilterPanelFast(ctx, { x: 800, y: 80, w: 300, h: 110 })) {
    ctx.log("error", "1~3★芙芙：素材筛选面板未能打开");
    return false;
  }
  if (!resetFilterPanelFast(ctx)) {
    ctx.log("error", "1~3★芙芙：筛选面板未找到「回到初始设定」按钮");
    return false;
  }
  if (!scrollFilterPanelTop(ctx)) {
    ctx.log("error", "1~3★芙芙：筛选面板滚动条回顶失败");
    return false;
  }
  const starTpls = ["archive/star5", "archive/star4", "archive/star3", "archive/star2", "archive/star1"];
  for (let pass = 0;pass < 2; pass++) {
    let ok = true;
    for (const tpl of starTpls) {
      const h = hit(ctx, tpl, STAR_BLUE_TH, ROI.starRow);
      if (!h || hitIsLight(ctx, h)) {
        ctx.log("warn", "1~3★芙芙：重置后星级按钮状态异常（" + tpl + "）" + (pass === 0 ? "，重试一次重置" : "，拒绝继续"));
        ok = false;
        break;
      }
    }
    if (ok)
      break;
    if (pass === 0) {
      resetFilterPanelFast(ctx);
      scrollFilterPanelTop(ctx);
    } else {
      return false;
    }
  }
  for (const tpl of ["archive/star3", "archive/star2", "archive/star1"]) {
    const hNow = hit(ctx, tpl, STAR_BLUE_TH, ROI.starRow);
    if (!hNow) {
      ctx.log("error", "1~3★芙芙：点击前未能重新定位 " + tpl + " 按钮，拒绝继续");
      return false;
    }
    ctx.tapHit(hNow);
    if (!waitUntil(ctx, () => hit(ctx, tpl, STAR_BLUE_TH, ROI.starRow) === null, 900, 70)) {
      ctx.log("error", "1~3★芙芙：" + tpl + " 稀有度未确认切换为选中态，拒绝继续");
      return false;
    }
    if (!waitUntil(ctx, () => hitIsLight(ctx, hNow), 600, 70)) {
      const c = ctx.avgColor(hitRect(hNow));
      ctx.log("error", "1~3★芙芙：" + tpl + " 按钮颜色未变亮，拒绝继续（rgb=" + Math.round(c.r) + "," + Math.round(c.g) + "," + Math.round(c.b) + "）");
      return false;
    }
  }
  for (const tpl of ["archive/star5", "archive/star4"]) {
    if (hit(ctx, tpl, STAR_BLUE_TH, ROI.starRow) === null) {
      ctx.log("error", "1~3★芙芙：安全拦截，检测到高星按钮状态异常（" + tpl + "），立即中止");
      return false;
    }
  }
  if (!scrollFilterPanelToKinds(ctx)) {
    ctx.log("error", "1~3★芙芙：筛选面板未能滚动到「种类」区");
    return false;
  }
  if (!refreshOk(ctx))
    return false;
  const expHit = hit(ctx, "archive/exp_btn", KIND_BLUE_TH, ROI.filterPanel);
  const svtHit = hit(ctx, "archive/servant_btn", KIND_BLUE_TH, ROI.filterPanel);
  const fouHit = hit(ctx, "archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel);
  if (!expHit || !svtHit || !fouHit) {
    ctx.log("error", "1~3★芙芙：未定位到未选中态从者/经验值/芙芙种类按钮，拒绝继续");
    return false;
  }
  if (hitIsLight(ctx, expHit) || hitIsLight(ctx, svtHit) || hitIsLight(ctx, fouHit)) {
    ctx.log("error", "1~3★芙芙：重置后从者/经验值/芙芙仍为选中态，拒绝继续");
    return false;
  }
  ctx.tapHit(fouHit);
  if (!waitUntil(ctx, () => hit(ctx, "archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel) === null, 900, 70)) {
    ctx.log("error", "1~3★芙芙：芙芙种类未确认切换为选中态，拒绝继续");
    return false;
  }
  if (!waitUntil(ctx, () => hitIsLight(ctx, fouHit), 600, 70)) {
    ctx.log("error", "1~3★芙芙：芙芙种类按钮颜色未变亮，拒绝继续");
    return false;
  }
  if (hit(ctx, "archive/exp_btn", KIND_BLUE_TH, ROI.filterPanel) === null || hit(ctx, "archive/servant_btn", KIND_BLUE_TH, ROI.filterPanel) === null) {
    ctx.log("error", "1~3★芙芙：从者/经验值状态发生异常，立即中止");
    return false;
  }
  if (!decideFilterPanelFast(ctx)) {
    ctx.log("error", "1~3★芙芙：筛选面板决定失败/未关闭");
    return false;
  }
  ctx.log("info", "1~3★芙芙：筛选已重置并仅应用 稀有度★1+★2+★3 + 种类芙芙（已排除 4★/5★）");
  return true;
}
function closeMaterialScreen(ctx) {
  for (let attempt = 0;attempt < 6; attempt++) {
    if (!refreshOk(ctx))
      return false;
    if (panelOpen(ctx)) {
      const cancel = hit(ctx, "archive/cancel_btn", 0.02, ROI.filterCancel);
      if (cancel) {
        ctx.tapHit(cancel);
        waitUntil(ctx, () => !panelOpen(ctx), 900, 60);
        continue;
      }
      ctx.log("error", "关闭筛选面板失败：未识别到「取消」按钮");
      return false;
    }
    if (!isMaterialScreen(ctx) && !isListOpen(ctx))
      return waitUntil(ctx, () => isEnhancePage(ctx), 1500, 70);
    if (isMaterialScreen(ctx)) {
      const n = selectedCountRobust(ctx);
      if (n !== null && n > 0) {
        if (tap(ctx, "enhance/clear_all", TH4.default, ROI.clearAll)) {
          waitUntil(ctx, () => {
            const nn = selectedCountRobust(ctx);
            return nn === null || nn === 0;
          }, 1200, 90);
          continue;
        }
      }
      const close = hit(ctx, "enhance/close_btn", TH4.default, ROI.closeBtnWide) || hit(ctx, "enhance/close_btn", TH4.closeBtn, ROI.closeBtn);
      if (!close) {
        ctx.log("error", "关闭素材选择页失败：未识别到「关闭」按钮");
        return false;
      }
      ctx.tapHit(close);
      if (waitUntil(ctx, () => !isMaterialScreen(ctx), 1500, 70))
        continue;
    }
  }
  return refreshOk(ctx) && !isMaterialScreen(ctx) && !isListOpen(ctx) && isEnhancePage(ctx);
}
function runFou3Phase(ctx, opts, actionsLeft) {
  let actionsUsed = 0;
  let prevHp = -1;
  let prevAtk = -1;
  for (let round = 0;round < 16; round++) {
    if (ctx.cancelled())
      return { ok: false, actionsUsed };
    if (!refreshOk(ctx))
      ctx.fail("读取芙芙进度刷新失败，停机保留现场");
    const cur = readFouBonus(ctx);
    if (cur.hp === null || cur.atk === null) {
      ctx.log("error", "3★芙芙：无法读取当前强化进度（HP=" + cur.hp + " ATK=" + cur.atk + "），停机");
      return { ok: false, actionsUsed };
    }
    if (cur.hp >= 1000 && cur.atk >= 1000) {
      ctx.log("info", "3★芙芙强化已完成：HP " + cur.hp + "/1000，ATK " + cur.atk + "/1000，开始用狗粮升级");
      return { ok: true, actionsUsed };
    }
    if (prevHp === cur.hp && prevAtk === cur.atk && actionsUsed > 0) {
      ctx.log("warn", "3★芙芙：上一轮强化后 HP/ATK 未发生变化，停止芙芙阶段避免空耗");
      return { ok: false, actionsUsed };
    }
    if (actionsUsed >= actionsLeft) {
      ctx.log("warn", "3★芙芙：强化次数达到上限仍未满 1000");
      return { ok: false, actionsUsed };
    }
    prevHp = cur.hp;
    prevAtk = cur.atk;
    ctx.log("info", "3★芙芙：当前 HP 强化 " + cur.hp + "/1000，ATK 强化 " + cur.atk + "/1000");
    if (!openMaterialScreen(ctx)) {
      ctx.log("error", "3★芙芙：未能进入素材选择页");
      return { ok: false, actionsUsed };
    }
    if (!ensureFinestList(ctx)) {
      ctx.log("error", "3★芙芙：未能切到最密档（4x4 / 7 列），退出芙芙阶段");
      if (!closeMaterialScreen(ctx))
        ctx.fail("芙芙阶段退出素材页失败，停机保留现场");
      return { ok: false, actionsUsed };
    }
    if (!refreshOk(ctx))
      return { ok: false, actionsUsed };
    if ((selectedCountRobust(ctx) ?? 0) !== 0) {
      if (tap(ctx, "enhance/clear_all", TH4.default, ROI.clearAll)) {
        ctx.sleep(700);
        refreshOk(ctx);
      }
    }
    if (!refreshOk(ctx))
      return { ok: false, actionsUsed };
    const startSel = selectedCountRobust(ctx);
    if (startSel !== 0) {
      ctx.log("error", "3★芙芙：进入素材页时仍有已选素材（" + startSel + "），停机保留现场");
      return { ok: false, actionsUsed };
    }
    if (!applyFou3Filter(ctx)) {
      if (!closeMaterialScreen(ctx))
        ctx.fail("芙芙阶段退出素材页失败，停机保留现场");
      return { ok: false, actionsUsed };
    }
    if (!refreshOk(ctx))
      return { ok: false, actionsUsed };
    if (!scrollMaterialListTop(ctx)) {
      ctx.log("warn", "3★芙芙：素材列表回顶未确认，继续按当前显示选卡");
    }
    if (!refreshOk(ctx))
      return { ok: false, actionsUsed };
    const firstUnsel = isFirstCardUnselectable(ctx);
    if (firstUnsel) {
      ctx.log("warn", "3★芙芙：左上角首格显示「" + firstUnsel + "」，已无可用 3★ 芙芙素材，关闭素材页");
      if (!closeMaterialScreen(ctx))
        ctx.fail("芙芙阶段退出素材页失败，停机保留现场");
      return { ok: false, noMaterial: true, actionsUsed };
    }
    const initPv = readPreviewDelta(ctx, "left");
    if (!initPv || initPv.hp !== cur.hp || initPv.atk !== cur.atk) {
      ctx.log("warn", "3★芙芙：清空状态预览基线 OCR 不一致（预览=" + (initPv ? initPv.hp + "/" + initPv.atk : "null") + "，实际=" + cur.hp + "/" + cur.atk + "），继续按已识别进度执行");
    }
    const sx0 = GRID_COL0_X;
    const sy0 = GRID_ROW0_Y;
    const yEnd = GRID_ROW0_Y + 2 * GRID_ROW_PITCH;
    ctx.log("info", "3★芙芙：长按首张并等待红框（" + sx0 + "," + sy0 + "）");
    let redSeen = false;
    let released = false;
    const releaseTouch = () => {
      if (released)
        return;
      released = true;
      try {
        ctx.touchUp();
      } catch (_e) {}
    };
    ctx.touchDown(sx0 / 1280, sy0 / 720);
    try {
      const redDeadline = Date.now() + 3400;
      while (Date.now() < redDeadline && !ctx.cancelled()) {
        ctx.sleep(70);
        if (!refreshOk(ctx))
          break;
        if (fouFirstCardRedBorder(ctx)) {
          redSeen = true;
          break;
        }
      }
      if (!redSeen) {
        releaseTouch();
        ctx.log("warn", "3★芙芙：长按约 3 秒未识别到卡片红框，放弃拖选并退出芙芙阶段");
        const closed = closeMaterialScreen(ctx);
        if (!closed)
          ctx.fail("芙芙阶段清理素材页失败，停机保留现场");
        return { ok: false, actionsUsed };
      }
      ctx.log("info", "3★芙芙：已识别红框，直接往下拖动覆盖三行卡片");
      const steps = 32;
      for (let st = 1;st <= steps; st++) {
        check(ctx);
        const yy = sy0 + (yEnd - sy0) * st / steps;
        ctx.touchMove(sx0 / 1280, yy / 720);
        ctx.sleep(15);
      }
      ctx.sleep(120);
    } finally {
      releaseTouch();
    }
    waitUntil(ctx, () => {
      const n = selectedCountRobust(ctx);
      return n !== null && n > 0;
    }, 1800, 80);
    if (!refreshOk(ctx))
      return { ok: false, actionsUsed };
    const selectedNow = selectedCountRobust(ctx);
    const pv = readPreviewDelta(ctx, "right");
    ctx.log("info", "3★芙芙：拖选完成，已选中=" + (selectedNow === null ? "OCR失败" : selectedNow + " 张") + (pv ? "，预览 HP=" + pv.hp + " ATK=" + pv.atk : "，预览 OCR 不可用"));
    const mdNow = hit(ctx, "archive/main_decide_active", 0.02, ROI.mainDecide);
    if (selectedNow === 0 || !mdNow && selectedNow === null) {
      ctx.log("warn", "3★芙芙：拖选后未确认已选中（OCR=" + selectedNow + "），清理并退出芙芙阶段");
      const closed = closeMaterialScreen(ctx);
      if (!closed)
        ctx.fail("芙芙阶段清理素材页失败，停机保留现场");
      return { ok: false, actionsUsed };
    }
    let decided = false;
    for (let tries = 0;tries < 4 && !decided; tries++) {
      if (!refreshOk(ctx))
        return { ok: false, actionsUsed };
      if (!isMaterialScreen(ctx) && !isListOpen(ctx) && isEnhancePage(ctx)) {
        decided = true;
        break;
      }
      const md = hit(ctx, "archive/main_decide_active", 0.02, ROI.mainDecide);
      if (md) {
        ctx.tapHit(md);
      } else if (tries > 0) {
        ctx.log("warn", "3★芙芙：未找到可点的「决定」按钮（第 " + (tries + 1) + " 次），重试");
      }
      decided = waitUntil(ctx, () => !isMaterialScreen(ctx) && !isListOpen(ctx) && isEnhancePage(ctx), 1400, 70);
    }
    if (!decided) {
      ctx.log("error", "3★芙芙：点击决定后未能回到从者强化页");
      const closed = closeMaterialScreen(ctx);
      if (!closed)
        ctx.fail("芙芙阶段决定失败且无法回到强化页，停机保留现场");
      return { ok: false, actionsUsed };
    }
    ctx.log("info", "3★芙芙：第 " + (actionsUsed + 1) + " 次强化（已回到强化页）");
    const outcome = upgradeOnce(ctx);
    if (outcome === "failed") {
      ctx.log("error", "3★芙芙：强化步骤未得到预期证据，停机保留现场");
      return { ok: false, actionsUsed };
    }
    actionsUsed++;
    if (outcome === "material_short" || outcome === "all_done") {
      ctx.log("warn", "3★芙芙：强化步骤返回 " + outcome);
      return { ok: false, actionsUsed };
    }
    if (!waitUntil(ctx, () => !isMaterialScreen(ctx) && !isListOpen(ctx) && isEnhancePage(ctx), 2500, 100)) {
      ctx.log("warn", "3★芙芙：强化后未确认回到强化页，尝试关闭残余页面");
      if (!navigateToEnhancePage(ctx))
        ctx.fail("芙芙阶段强化后未能回到从者强化页，停机保留现场");
    }
  }
  ctx.log("warn", "3★芙芙：达到最大轮次仍未满 1000");
  return { ok: false, actionsUsed };
}
function skipResult(ctx) {
  for (let i = 0;i < 90; i++) {
    if (ctx.cancelled())
      return;
    ctx.sleep(500);
    if (ctx.cancelled())
      return;
    if (!refreshOk(ctx))
      return;
    if (hit(ctx, "enhance/overflow_close", TH4.overflow, ROI.overflow) !== null) {
      tap(ctx, "enhance/overflow_close", TH4.overflow, ROI.overflow);
      continue;
    }
    if (hit(ctx, "enhance/detail_close", TH4.detail, ROI.detail) !== null) {
      tap(ctx, "enhance/detail_close", TH4.detail, ROI.detail);
      continue;
    }
    if (i >= 8 && hit(ctx, "enhance/slot_mark", TH4.default, ROI.slot) !== null && hit(ctx, "enhance/page_title_servant", TH4.pageTitleServant, ROI.skillTitle) !== null && !onTapHint(ctx)) {
      return;
    }
    if (i >= 8 && onAscendPage(ctx))
      return;
    if (i >= 8 && isSkillPage(ctx) && !onTapHint(ctx))
      return;
    ctx.tapRoi(ROI.resultTouch);
  }
}
function materialStop(ctx, includeNoMaterial = true) {
  if (includeNoMaterial && hit(ctx, "enhance/no_material", TH4.default, ROI.upgradeBtn))
    return "material_short";
  if (hit(ctx, "enhance/item_short", TH4.default, ROI.itemShort))
    return "material_short";
  if (hit(ctx, "enhance/level_full", TH4.default, ROI.centerMessage))
    return "level_full";
  return null;
}
function upgradeOnce(ctx) {
  if (!tap(ctx, "enhance/upgrade_btn", TH4.default, ROI.upgradeBtn) && !tap(ctx, "enhance/upgrade_btn2", TH4.default, ROI.upgradeBtn)) {
    if (hit(ctx, "enhance/no_material", TH4.default, ROI.upgradeBtn))
      return "material_short";
    return "failed";
  }
  ctx.sleep(1000);
  let confirmed = false;
  for (let t = 0;t < 6 && !confirmed; t++) {
    if (!refreshOk(ctx))
      return "failed";
    confirmed = tap(ctx, "enhance/confirm_btn", TH4.default, ROI.confirmAction);
    if (!confirmed)
      ctx.sleep(700);
  }
  if (!confirmed) {
    const wide = hit(ctx, "enhance/confirm_btn_wide", TH4.confirmWide, ROI.confirmAction);
    if (wide) {
      ctx.tapHit(wide);
      confirmed = true;
    }
  }
  if (!confirmed)
    return "failed";
  ctx.sleep(1200);
  if (!refreshOk(ctx))
    return "failed";
  tap(ctx, "enhance/execute_btn", TH4.default, ROI.confirmAction);
  skipResult(ctx);
  if (!refreshOk(ctx))
    return "failed";
  if (hit(ctx, "enhance/all_done", TH4.allDone, ROI.allDoneSlot))
    return "all_done";
  if (hit(ctx, "enhance/complete_mark", TH4.default, ROI.completeMark) || hit(ctx, "enhance/breakthrough_done", TH4.default, ROI.breakthroughDone))
    return "reached";
  const why = materialStop(ctx, false);
  if (why)
    return why;
  if (isNetworkError(ctx, { template: "summon/network_error", threshold: TH4.networkError, roi: ROI.centerMessage })) {
    ctx.log("warn", "疑似断网弹窗（严格阈值命中），停机保留现场");
    return "failed";
  }
  return "none";
}
var flow_default = {
  run(ctx) {
    const opts = readOpts(ctx);
    const emberFarmOpts = parseEmberFarmOptions(ctx.options);
    const fpRefillConfirmed = asBool(ctx.options.confirm_paid_fp, false);
    const fpRefillTimes = Math.max(1, asInt(ctx.options.refill_fp_times, 1));
    ctx.log("info", "强化从者流程启动 stop_after=" + opts.stopAfter);
    const nav = navigateToSynth(ctx);
    if (nav === "synth") {
      const bar = ensureServantBar(ctx);
      ctx.log("info", "合成页「从者强化」条已就位 score=" + bar.score.toFixed(4));
      enterEnhancePage(ctx);
    } else {
      ctx.log("info", "已在从者强化页，跳过合成页入口");
    }
    if (opts.stopAfter === "enter")
      return;
    if (opts.servantId === "") {
      ctx.log("info", "未指定 servant_id，沿用当前已选从者");
    } else {
      selectServant(ctx, opts.servantId);
    }
    if (opts.stopAfter === "select")
      return;
    let rarity = null;
    let servantClass = "";
    if (opts.servantId !== "") {
      const si = callInfo(ctx, opts.servantId);
      rarity = si.rarity;
      servantClass = si.class || "";
    }
    const cap = Math.max(1, opts.maxRounds);
    let actions = 0;
    let refillCycles = 0;
    let levelMisses = 0;
    let cardsUsed = 0;
    let qpSpent = 0;
    if (!clearPreselected(ctx))
      ctx.fail("未能清理预选素材，停机保留现场");
    if (opts.useFou3) {
      ctx.log("info", "启用 1~3★芙芙强化阶段（只用 1~3★芙芙，4/5★绝不选用；满 1000 后转种火升级）");
      let fouDone = false;
      for (;; ) {
        check(ctx);
        const left = Math.max(0, cap - actions);
        const fr = runFou3Phase(ctx, opts, left);
        actions += fr.actionsUsed;
        if (fr.ok) {
          fouDone = true;
          break;
        }
        if (!fr.noMaterial) {
          ctx.fail("1~3★芙芙强化阶段未完成（为避免先升级提高 QP 消耗，停机保留现场）");
        }
        if (refillCycles >= opts.refillMaxRounds) {
          ctx.log("warn", "1~3★芙芙补给轮数已达上限 " + opts.refillMaxRounds + "，安全停在强化页");
          return;
        }
        refillCycles++;
        ctx.log("info", "1~3★芙芙无可用素材，开始第 " + refillCycles + " 轮芙芙补给（顺序=" + opts.refillOrder.join(">") + "）");
        let supplied = false;
        for (const src of opts.refillOrder) {
          check(ctx);
          if (supplied)
            break;
          if (src === "giftbox") {
            if (!opts.refillGiftbox)
              continue;
            ctx.log("info", "芙芙补给源[礼物盒]：筛选 1~3★芙芙（排除 4★/5★）并领取");
            const gr = runGiftbox(ctx, {
              kind: "fou",
              mode: "all",
              star1: true,
              star2: true,
              star3: true,
              star4: false,
              star5: false,
              label: "芙芙补领"
            });
            if (gr.ok && (gr.claimedStacks > 0 || gr.claimedRounds > 0)) {
              ctx.log("info", "芙芙补给源[礼物盒]：领取成功（" + gr.claimedStacks + " 次/" + gr.claimedRounds + " 轮）");
              supplied = true;
            } else {
              ctx.log("warn", "芙芙补给源[礼物盒]：未领取到可用 1~3★芙芙" + (gr.stoppedFull ? "（持有上限）" : ""));
            }
          } else if (src === "archive") {
            if (!opts.refillArchive)
              continue;
            ctx.log("info", "芙芙补给源[保管室]：尝试取出 1~3★芙芙");
            const ar = runArchiveEmbers(ctx, {
              kind: "fou",
              star1: true,
              star2: true,
              star3: true,
              star4: false,
              star5: false,
              maxSelect: opts.archiveMaxSelect,
              label: "芙芙补领"
            });
            if (ar.ok && ar.moved > 0) {
              ctx.log("info", "芙芙补给源[保管室]：取出成功（" + ar.moved + " 张）");
              supplied = true;
            } else {
              ctx.log("warn", "芙芙补给源[保管室]：" + (ar.reason || "未取到可用 1~3★芙芙"));
            }
          } else if (src === "fp") {
            if (!opts.refillFpSummon)
              continue;
            ctx.log("info", "芙芙补给源[友情召唤]：尝试友情池抽卡");
            const fr = runFpSummonRefill(ctx, { confirmed: fpRefillConfirmed, times: fpRefillTimes });
            if (fr.ok && fr.outcome === "drawn" && fr.draws > 0) {
              ctx.log("info", `芙芙补给源[友情召唤]：抽卡完成 draws=${fr.draws}`);
              supplied = true;
            } else if (fr.outcome === "skipped") {
              ctx.log("warn", `芙芙补给源[友情召唤]：${fr.reason ?? "skipped"}`);
            } else {
              ctx.fail(`芙芙补给源[友情召唤]未完成（${fr.outcome}）: ${fr.reason ?? "unknown"}`);
            }
          } else if (src === "farm") {
            if (!opts.refillFarm)
              continue;
            ctx.log("info", "芙芙补给源[种火本]不产出芙芙，跳过");
          }
        }
        if (!supplied) {
          ctx.log("warn", "1~3★芙芙耗尽：已启用补给源均未补到可用芙芙，返回强化页结束（避免先升级提高 QP 消耗）");
          if (refreshOk(ctx) && !isEnhancePage(ctx))
            navigateToEnhancePage(ctx);
          return;
        }
        if (!refreshOk(ctx))
          ctx.fail("芙芙补给后刷新失败，停机保留现场");
        if (!isEnhancePage(ctx) && !navigateToEnhancePage(ctx)) {
          ctx.fail("芙芙补给后未能返回从者强化页，停机保留现场");
        }
        if (opts.servantId !== "")
          selectServant(ctx, opts.servantId);
        if (!clearPreselected(ctx))
          ctx.fail("芙芙补给后未能清理预选素材，停机保留现场");
      }
      if (!fouDone)
        return;
      if (!refreshOk(ctx))
        ctx.fail("芙芙阶段后刷新失败，停机保留现场");
      if (!isEnhancePage(ctx) || isMaterialScreen(ctx) || isListOpen(ctx)) {
        if (!navigateToEnhancePage(ctx))
          ctx.fail("芙芙阶段后未能回到从者强化页，停机保留现场");
        if (!refreshOk(ctx))
          ctx.fail("芙芙阶段回强化页后刷新失败，停机保留现场");
      }
      if (!isEnhancePage(ctx) || isMaterialScreen(ctx) || isListOpen(ctx)) {
        ctx.fail("芙芙阶段后仍不在从者强化页，停机保留现场");
      }
      if (opts.servantId !== "") {
        if (!verifySelectedTarget(ctx, opts.servantId)) {
          const noServant = hit(ctx, "enhance/servant_select_plus", TH4.default, SEL.panel) !== null;
          if (noServant) {
            ctx.log("warn", "强化页当前未选从者，重新选择目标从者");
            selectServant(ctx, opts.servantId);
          } else {
            ctx.fail("芙芙阶段后目标从者核验失败（强化页已有其他已选从者），停机保留现场");
          }
        }
      }
      if (!clearPreselected(ctx))
        ctx.fail("芙芙阶段后未能清理预选素材，停机保留现场");
      if (!isEnhancePage(ctx) || isMaterialScreen(ctx) || isListOpen(ctx)) {
        ctx.fail("芙芙阶段清理素材后不在从者强化页，停机保留现场");
      }
    }
    const target = resolveTargetLevel(opts, rarity);
    const est = estimateEmberNeed(1, target, 5, true, 1);
    ctx.log("info", "开始强化从者：目标 Lv." + target + "，最多 " + cap + " 次强化，素材模式=" + opts.materialMode + (est ? "（5★同职阶满级估算 " + est.needCards + " 张 / " + est.needExp + " EXP，不含活动加成）" : ""));
    while (actions < cap) {
      check(ctx);
      if (!refreshOk(ctx))
        ctx.fail("刷新画面失败，停机保留现场");
      const levelOpt = ocrLevel(ctx, ROI.levelNumber) ?? ocrLevel(ctx, ROI.level);
      if (levelOpt === null) {
        levelMisses++;
        if (levelMisses >= 10)
          ctx.fail("等级 OCR 多次未能读出，停机保留现场");
        ctx.log("warn", "等级 OCR 未读出，等待画面稳定");
        ctx.sleep(600);
        continue;
      }
      levelMisses = 0;
      const level = levelOpt;
      if (level >= target) {
        ctx.log("info", "当前 Lv." + level + " 已达到目标 Lv." + target);
        break;
      }
      const caps = rarity !== null ? ascendCaps(rarity) : null;
      const atCap = caps !== null && caps.indexOf(level) >= 0 && level < target;
      if (atCap && hit(ctx, "enhance/ascend_btn", TH4.default, ROI.ascendBtn)) {
        if (opts.stopAtCap) {
          ctx.log("info", "已达当前再临阶段上限，按设置停机（stop_at_cap）");
          break;
        }
        if (!tap(ctx, "enhance/ascend_btn", TH4.default, ROI.ascendBtn))
          break;
        if (!waitUntil(ctx, () => onAscendPage(ctx), 3000, 100)) {
          ctx.fail("点击灵基再临按钮后未确认进入再临页，停机保留现场");
        }
        if (hit(ctx, "enhance/item_short", TH4.itemShort, ROI.itemShort) || hit(ctx, "enhance/no_material", TH4.default, ROI.upgradeBtn)) {
          ctx.log("warn", "再临所需素材不足，强化停止（保留再临页面，请补足素材后重试）");
          break;
        }
        if (!tap(ctx, "enhance/upgrade_btn", TH4.default, ROI.upgradeBtn) && !tap(ctx, "enhance/upgrade_btn2", TH4.default, ROI.upgradeBtn)) {
          ctx.fail("再临页未找到「升级」按钮，停机保留现场");
        }
        ctx.sleep(1000);
        let ascConfirmed = false;
        for (let t = 0;t < 6 && !ascConfirmed; t++) {
          if (!refreshOk(ctx))
            ctx.fail("再临确认刷新失败，停机保留现场");
          ascConfirmed = tap(ctx, "enhance/confirm_btn", TH4.default, ROI.confirmAction);
          if (!ascConfirmed)
            ctx.sleep(700);
        }
        if (!ascConfirmed) {
          const wide = hit(ctx, "enhance/confirm_btn_wide", TH4.confirmWide, ROI.confirmAction);
          if (wide) {
            ctx.tapHit(wide);
            ascConfirmed = true;
          }
        }
        if (!ascConfirmed)
          ctx.fail("再临确认未命中「决定」，停机保留现场");
        ctx.sleep(1500);
        skipResult(ctx);
        let directReturn = false;
        if (onAscendPage(ctx)) {
          if (tapAscendDirect(ctx)) {
            directReturn = true;
            if (opts.servantId !== "" && !verifySelectedTarget(ctx, opts.servantId)) {
              ctx.log("warn", "前往强化从者返回后未能核验已选目标，回退重新选人");
              directReturn = false;
            }
          }
          if (!directReturn) {
            if (!tap(ctx, "enhance/back_menu_btn", TH4.backMenu, ROI.backMenu)) {
              tap(ctx, "enhance/goto_enhance_text", TH4.default, ROI.goto);
            }
            ctx.sleep(1500);
            if (!refreshOk(ctx))
              ctx.fail("再临后刷新失败，停机保留现场");
            if (!navigateToEnhancePage(ctx))
              ctx.fail("再临后未能回到从者强化页，停机保留现场");
          }
        }
        if (!directReturn && opts.servantId !== "") {
          selectServant(ctx, opts.servantId);
          if (!clearPreselected(ctx))
            ctx.fail("再临后重新选人时未能清理预选素材，停机保留现场");
        }
        continue;
      }
      let dogfoodEmpty = false;
      let cardsThis = 0;
      let qpThis = 0;
      if (opts.materialMode === "manual") {
        const r = selectMaterialsManual(ctx, opts);
        if (r === "empty")
          dogfoodEmpty = true;
        else if (r === "failed")
          ctx.fail("手动选材失败，停机保留现场");
      } else if (opts.materialMode === "plan") {
        if (opts.budgetMaxCards > 0 && cardsUsed >= opts.budgetMaxCards) {
          ctx.log("warn", "plan 选材：已达素材预算上限 " + opts.budgetMaxCards + " 张，强化停止");
          break;
        }
        const allow = opts.budgetMaxCards > 0 ? opts.budgetMaxCards - cardsUsed : 20;
        const pr = selectMaterialsPlan(ctx, opts, target, allow, qpSpent);
        if (pr.outcome === "reached") {
          ctx.log("info", "plan 选材：当前预测等级已达目标 Lv." + target + "，停止强化");
          break;
        }
        if (pr.outcome === "empty")
          dogfoodEmpty = true;
        else if (pr.outcome === "failed")
          ctx.fail("plan 选材失败，停机保留现场");
        else if (pr.outcome === "budget") {
          ctx.log("warn", "plan 选材：达到 QP 预算上限，强化停止");
          break;
        } else {
          cardsThis = pr.cards;
          qpThis = pr.qp;
        }
      } else {
        if (hit(ctx, "enhance/slot_mark", TH4.default, ROI.slot)) {
          const rec = hit(ctx, "enhance/recommend_btn_on", 0.08, ROI.recommend) || hit(ctx, "enhance/recommend_btn", TH4.default, ROI.recommend);
          if (!rec)
            ctx.fail("auto 模式未识别到「推荐选择」按钮，停机保留现场");
          ctx.tapHit(rec);
          ctx.sleep(1200);
          if (!refreshOk(ctx))
            ctx.fail("推荐选择刷新失败，停机保留现场");
          const toggle = hit(ctx, "enhance/auto_toggle_off", TH4.default, ROI.toggle);
          if (toggle) {
            ctx.tapHit(toggle);
            ctx.sleep(700);
            if (!refreshOk(ctx))
              ctx.fail("自动配置刷新失败，停机保留现场");
          }
          const exec = hit(ctx, "enhance/recommend_execute", TH4.default, ROI.confirmAction);
          if (exec) {
            ctx.tapHit(exec);
            ctx.sleep(1200);
            if (!refreshOk(ctx))
              ctx.fail("推荐填充刷新失败，停机保留现场");
          } else if (hit(ctx, "enhance/overflow_close", TH4.overflow, ROI.overflow) === null && hit(ctx, "enhance/recommend_close", TH4.recommendClose, ROI.recommendClose) === null) {
            ctx.fail("auto 模式未识别到推荐填充确认按钮（也无狗粮不足/关闭弹窗），停机保留现场");
          }
        }
        if (!refreshOk(ctx))
          ctx.fail("素材刷新失败，停机保留现场");
        if (hit(ctx, "enhance/overflow_close", TH4.overflow, ROI.overflow) !== null) {
          tap(ctx, "enhance/overflow_close", TH4.overflow, ROI.overflow);
          ctx.sleep(700);
          if (!refreshOk(ctx))
            ctx.fail("关闭狗粮不足提示后刷新失败，停机保留现场");
        }
        if (hit(ctx, "enhance/recommend_close", TH4.recommendClose, ROI.recommendClose) !== null) {
          tap(ctx, "enhance/recommend_close", TH4.recommendClose, ROI.recommendClose);
          ctx.sleep(800);
          if (!refreshOk(ctx))
            ctx.fail("关闭推荐选择对话框后刷新失败，停机保留现场");
        }
        if (hit(ctx, "enhance/slot_mark", TH4.default, ROI.slot))
          dogfoodEmpty = true;
      }
      if (dogfoodEmpty) {
        if (refillCycles >= opts.refillMaxRounds) {
          ctx.log("warn", "狗粮补给轮数已达上限 " + opts.refillMaxRounds + "，强化停止");
          break;
        }
        refillCycles++;
        ctx.log("info", "狗粮已用完，开始第 " + refillCycles + " 轮补给（顺序=" + opts.refillOrder.join(">") + "）");
        let supplied = false;
        for (const src of opts.refillOrder) {
          check(ctx);
          if (supplied)
            break;
          if (src === "giftbox") {
            if (!opts.refillGiftbox)
              continue;
            ctx.log("info", "补给源[礼物盒]：筛选从者经验值并领取");
            const gopts = {
              mode: opts.mailMode,
              maxStack: opts.mailMaxStack,
              maxSelect: opts.mailMaxSelect,
              star3: opts.mailStar3,
              star4: opts.mailStar4,
              star5: opts.mailStar5,
              scrollsPerBatch: opts.mailScrollsPerBatch,
              maxBatches: opts.mailMaxBatches
            };
            let gr = runGiftbox(ctx, { ...gopts, label: "强化补领" });
            if (gr.ok && gr.stoppedFull && gr.claimedStacks === 0 && gr.claimedRounds === 0 && opts.mailMode === "all") {
              ctx.log("info", "补给源[礼物盒]：全部领取被持有上限阻塞，改用按堆叠上限领取（maxStack=" + opts.mailMaxStack + "）");
              gr = runGiftbox(ctx, { ...gopts, mode: "stack", maxSelect: 1, label: "强化补领" });
            }
            if (gr.ok && (gr.claimedStacks > 0 || gr.claimedRounds > 0)) {
              ctx.log("info", "补给源[礼物盒]：领取成功（" + gr.claimedStacks + " 堆/" + gr.claimedRounds + " 轮）");
              supplied = true;
            } else {
              ctx.log("warn", "补给源[礼物盒]：未领取到可用狗粮" + (gr.stoppedFull ? "（持有上限）" : ""));
            }
          } else if (src === "archive") {
            if (!opts.refillArchive)
              continue;
            if (servantClass === "") {
              ctx.log("warn", "补给源[保管室]：未指定 servant_id，无法确定目标职阶，跳过");
              continue;
            }
            ctx.log("info", "补给源[保管室]：取对应职阶(" + servantClass + ")经验值种火");
            const ar = runArchiveEmbers(ctx, {
              servantClass,
              star3: opts.archiveStar3,
              star4: opts.archiveStar4,
              star5: opts.archiveStar5,
              maxSelect: opts.archiveMaxSelect,
              label: "强化补领"
            });
            if (ar.ok && ar.moved > 0) {
              ctx.log("info", "补给源[保管室]：取出成功（" + ar.moved + " 张）");
              supplied = true;
            } else {
              ctx.log("warn", "补给源[保管室]：" + (ar.reason || "未取到可用种火"));
            }
          } else if (src === "fp") {
            if (!opts.refillFpSummon)
              continue;
            ctx.log("info", "补给源[友情召唤]：尝试友情池抽卡");
            const fr = runFpSummonRefill(ctx, { confirmed: fpRefillConfirmed, times: fpRefillTimes });
            if (fr.ok && fr.outcome === "drawn" && fr.draws > 0) {
              ctx.log("info", `补给源[友情召唤]：抽卡完成 draws=${fr.draws}`);
              supplied = true;
            } else if (fr.outcome === "skipped") {
              ctx.log("warn", `补给源[友情召唤]：${fr.reason ?? "skipped"}`);
            } else {
              ctx.fail(`补给源[友情召唤]未完成（${fr.outcome}）: ${fr.reason ?? "unknown"}`);
            }
          } else if (src === "farm") {
            if (!opts.refillFarm)
              continue;
            ctx.log("info", `补给源[种火本]：尝试刷种火本（难度=${emberFarmOpts.difficulty} 场数=${emberFarmOpts.runsPerRefill}）`);
            const er = runEmberFarm(ctx, emberFarmOpts);
            if (er.ok && er.outcome === "farmed" && er.runsDone > 0) {
              ctx.log("info", `补给源[种火本]：完成 ${er.runsDone} 场`);
              supplied = true;
            } else if (er.outcome === "ap_empty" || er.outcome === "skipped") {
              ctx.log("warn", `补给源[种火本]：${er.reason ?? er.outcome}`);
            } else {
              ctx.fail(`补给源[种火本]未完成（${er.outcome}）: ${er.reason ?? "unknown"}`);
            }
          } else {
            ctx.log("warn", "未知补给源: " + src + "，跳过");
          }
        }
        if (!supplied) {
          ctx.log("warn", "狗粮耗尽：所有已启用补给源均未补到可用狗粮，强化停止");
          break;
        }
        if (!refreshOk(ctx))
          ctx.fail("补给后刷新失败，停机保留现场");
        if (!isEnhancePage(ctx) && !navigateToEnhancePage(ctx)) {
          ctx.log("error", "补给后未能返回从者强化页，停机");
          break;
        }
        if (opts.servantId !== "")
          selectServant(ctx, opts.servantId);
        if (!clearPreselected(ctx))
          ctx.fail("补给后未能清理预选素材，停机保留现场");
        continue;
      }
      if (opts.stopAfter === "prep") {
        ctx.log("info", "素材已就绪，按 stop_after=prep 在点强化前停止");
        break;
      }
      actions++;
      if (cardsThis > 0)
        cardsUsed += cardsThis;
      if (qpThis > 0)
        qpSpent += qpThis;
      ctx.log("info", "强化从者中：第 " + actions + " 次" + (cardsThis > 0 ? "（本批 " + cardsThis + " 张，累计 " + cardsUsed + " 张）" : ""));
      const outcome = upgradeOnce(ctx);
      if (outcome === "none")
        continue;
      if (outcome === "reached") {
        if (opts.stopAtCap) {
          ctx.log("info", "已达当前再临阶段上限，按设置停机（stop_at_cap）");
          break;
        }
        continue;
      }
      if (outcome === "failed")
        ctx.fail("强化步骤未得到预期证据，停机保留现场");
      ctx.log("info", "强化停点：" + outcome);
      break;
    }
    ctx.log("info", "强化从者结束（强化 " + actions + " 次）");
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
