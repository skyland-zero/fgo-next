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
function asNonEmptyStr(v, def) {
  return typeof v === "string" && v !== "" ? v : def;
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
var FULL_SCREEN = { x: 0, y: 0, w: 1280, h: 720 };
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
function returnToMain(ctx, opts) {
  const maxSteps = opts?.maxSteps ?? 4;
  const stepSleepMs = opts?.stepSleepMs ?? 1200;
  const doRefresh = opts?.refresh ?? (() => {
    try {
      ctx.refresh();
      return true;
    } catch (_e) {
      return false;
    }
  });
  if (isMainInterface(ctx))
    return true;
  for (let i = 0;i < maxSteps; i++) {
    if (ctx.cancelled())
      return false;
    const back = ctx.match("后退按钮", SCREEN_TH.backExclude, SCREEN_ROI.backBtn) || ctx.match("enhance/back_menu_btn", SCREEN_TH.backMenu, SCREEN_ROI.backMenu);
    if (!back)
      return false;
    ctx.tapHit(back);
    ctx.sleep(stepSleepMs);
    if (!doRefresh())
      return false;
    if (isMainInterface(ctx))
      return true;
  }
  return isMainInterface(ctx);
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
var FULL = { x: 0, y: 0, w: 1280, h: 720 };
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
  return {
    all: src.mode === "all",
    maxStack: asInt(src.maxStack, 10),
    maxSelect: asInt(src.maxSelect, 99),
    star3: asBool(src.star3, true),
    star4: asBool(src.star4, true),
    star5: asBool(src.star5, true),
    scrollsPerBatch: asInt(src.scrollsPerBatch, 10),
    maxBatches: asInt(src.maxBatches, 20),
    label: asNonEmptyStr(src.label, "礼物盒"),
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
  if (!opts.star3 && !opts.star4 && !opts.star5) {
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
  const filterPanelOpen = () => ctx.match("giftbox/筛选面板决定按钮", TH_BUTTON, FULL) !== null;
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
  const applyFilter = () => {
    log("info", "设置筛选：从者经验值 + 星级");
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
    const diffRoi = { x: 180, y: 130, w: 920, h: 460 };
    for (let i = 0;i < 3; i++) {
      const before = ctx.snapshot(diffRoi);
      swipePoints(ctx, pointInRect(R.filterPanel, 0.988, 0.5625), pointInRect(R.filterPanel, 0.988, 0.979), 400);
      ctx.sleep(700);
      if (!refresh())
        return false;
      if (isRegionStill(ctx, before, diffRoi, 0.002))
        break;
    }
    for (let i = 0;i < 3; i++) {
      const hit = ctx.match("giftbox/初始设定按钮", 0.25, R.filterResetBtn);
      if (!hit)
        break;
      ctx.tapHit(hit);
      ctx.sleep(400);
      if (!refresh())
        return false;
    }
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
    swipePoints(ctx, pointInRect(R.filterPanel, 0.988, 0.81), pointInRect(R.filterPanel, 0.976, 0.283), 400);
    ctx.sleep(1000);
    const want = [opts.star3, opts.star4, opts.star5];
    for (let i = 0;i < 3; i++) {
      if (!setStar(i, want[i]))
        return false;
    }
    const decide = ctx.match("giftbox/筛选面板决定按钮", TH_BUTTON, FULL);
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
      if (handleNetworkError(ctx, { okRoi: R.networkOkCenter, waitMs: 2000 })) {
        log("warn", "网络错误，点击重连确认");
        continue;
      }
      if (holdingFull()) {
        log("warn", "所持道具数量已达上限，关闭弹窗并停止");
        ctx.tapRoi(R.giftFullCloseCenter);
        ctx.sleep(800);
        result.stoppedFull = true;
        return "full";
      }
      if (confirmDialog()) {
        const hit = ctx.match("giftbox/领取确认按钮", TH_BUTTON, R.receiveOkRoi);
        if (hit)
          ctx.tapHit(hit);
        else
          ctx.tapRoi(R.receiveOkRoi);
        ctx.sleep(1200);
        result.claimedRounds++;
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
        return;
      let pickedTotal = 0;
      let still = 0;
      for (let page = 0;page <= scrolls; page++) {
        if (ctx.cancelled())
          return;
        if (!refresh())
          return;
        if (holdingFull()) {
          ctx.tapRoi(R.giftFullCloseCenter);
          result.stoppedFull = true;
          return;
        }
        if (ocrHas(ctx, R.emptyTextRoi, "没有符合")) {
          log("info", "筛选后没有符合条件的礼物，整理完成");
          return;
        }
        pickedTotal += scanPage(selectLimit - pickedTotal, opts.dryRun);
        if (pickedTotal >= selectLimit || page === scrolls)
          break;
        const before = ctx.snapshot(R.listRegion);
        swipePoints(ctx, pointInRect(R.listRegion, 0.622, 0.711), pointInRect(R.listRegion, 0.622, 0.061), 400);
        ctx.sleep(900);
        if (!refresh())
          return;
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
        return;
      }
      if (pickedTotal === 0) {
        log("info", "第 " + (batch + 1) + " 批未找到堆叠 <= " + opts.maxStack + " 的狗粮，整理完成");
        return;
      }
      log("info", "第 " + (batch + 1) + " 批勾选 " + pickedTotal + " 堆，领取选中项目");
      ctx.tapRoi(R.selectedReceiveCenter);
      ctx.sleep(1000);
      const claim = handleClaim();
      if (claim === "full")
        return;
      if (claim === "claimed")
        result.claimedStacks += pickedTotal;
      else {
        log("error", "点击领取后未见确认弹窗，停止以免重复点击");
        return;
      }
    }
    log("warn", "达到最大批次数 " + batches + "，停止整理");
  };
  const runAll = () => {
    if (opts.dryRun) {
      if (!refresh())
        return;
      if (holdingFull()) {
        log("warn", "[dry_run] 礼物盒已满提示可见");
        return;
      }
      if (ctx.match("giftbox/全部领取按钮可领取", TH_BUTTON, R.allReceiveBtn)) {
        log("info", "[dry_run] 全部领取按钮可领取（未点击）");
      } else if (ctx.match("giftbox/全部领取按钮已领完", TH_BUTTON, R.allReceiveBtn)) {
        log("info", "[dry_run] 全部领取按钮已领完");
      } else {
        log("warn", "[dry_run] 未识别到全部领取按钮状态");
      }
      return;
    }
    let streak = 0;
    for (let i = 0;i < 200; i++) {
      if (ctx.cancelled())
        return;
      if (!refresh())
        return;
      if (holdingFull()) {
        ctx.tapRoi(R.giftFullCloseCenter);
        result.stoppedFull = true;
        return;
      }
      const allHit = ctx.match("giftbox/全部领取按钮可领取", TH_BUTTON, R.allReceiveBtn);
      if (allHit) {
        ctx.tapHit(allHit);
        ctx.sleep(2000);
        const claim = handleClaim();
        if (claim === "full")
          return;
        if (claim === "claimed") {
          result.claimedStacks++;
          streak = 0;
        } else {
          if (ctx.match("giftbox/全部领取按钮已领完", TH_BUTTON, R.allReceiveBtn)) {
            log("info", "「全部领取」已不可用，筛选范围内狗粮领完");
            return;
          }
          streak++;
          log("warn", "点击全部领取后未见弹窗（" + streak + "/2）");
          if (streak >= 2)
            return;
        }
      } else {
        if (ctx.match("giftbox/全部领取按钮已领完", TH_BUTTON, R.allReceiveBtn)) {
          log("info", "「全部领取」已领完，整理完成");
          return;
        }
        streak++;
        if (streak >= 2)
          return;
      }
      ctx.sleep(500);
    }
    log("warn", "全部领取达到最大轮次，停止");
  };
  log("info", "开始整理礼物盒：模式=" + (opts.all ? "all" : "stack") + " 堆叠上限=" + opts.maxStack + " 每轮最多勾选=" + opts.maxSelect);
  if (!navigateGiftbox())
    return result;
  if (!ensureDenseList(ctx)) {
    log("warn", "礼物盒列表未能确认密排（图标缩放按钮未识别），按当前布局继续（待真机校准）");
  }
  if (!applyFilter())
    return result;
  if (opts.all)
    runAll();
  else
    runStack();
  if (result.stoppedFull) {
    log("warn", "整理礼物盒中止：所持数量已达上限，已领取 " + result.claimedStacks + " 堆（" + result.claimedRounds + " 轮）");
  } else {
    log("info", "整理礼物盒完成：领取 " + result.claimedStacks + " 堆（" + result.claimedRounds + " 轮领取）");
  }
  result.ok = true;
  return result;
}

// games/fgo/flows/servant_enhance/flow.ts
var ROI = {
  synthTitle: { x: 1100, y: 0, w: 180, h: 110 },
  skillTitle: { x: 900, y: 0, w: 380, h: 120 },
  enhanceMark: { x: 77, y: 293, w: 240, h: 216 },
  bars: { x: 620, y: 80, w: 620, h: 620 },
  menuIcon: { x: 300, y: 500, w: 400, h: 220 },
  noticeClose: { x: 1180, y: 0, w: 100, h: 110 },
  closeBtn: { x: 0, y: 0, w: 260, h: 110 },
  closeBtnWide: { x: 0, y: 0, w: 220, h: 110 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  invMenu: { x: 1089, y: 599, w: 191, h: 86 },
  synthTopTip: { x: 1230, y: 84, w: 50, h: 44 },
  full: { x: 0, y: 0, w: 1280, h: 720 },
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
  backBtn: { x: 0, y: 0, w: 230, h: 100 }
};
var TH2 = {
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
  recommendClose: 0.04,
  networkError: 0.03,
  confirmWide: 0.08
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
    materialMode: asNonEmptyStr(o.material_mode, "auto") === "manual" ? "manual" : "auto",
    targetLevel: Math.max(0, asInt(o.target_level, 0)),
    maxRounds: Math.max(1, asInt(o.max_rounds, 120)),
    stopAtCap: asBool(o.stop_at_cap, false),
    useStar: [false, star("use_star1", false), star("use_star2", false), star("use_star3", true), star("use_star4", true), star("use_star5", true)],
    includeFou: asBool(o.include_fou, false),
    tidyGiftbox: asBool(o.tidy_giftbox, false),
    mailMode: asNonEmptyStr(o.mail_mode, "stack") === "all" ? "all" : "stack",
    mailMaxStack: asInt(o.mail_max_stack, 10),
    mailMaxSelect: asInt(o.mail_max_select, 99),
    mailStar3: asBool(o.mail_star3, true),
    mailStar4: asBool(o.mail_star4, true),
    mailStar5: asBool(o.mail_star5, true),
    mailScrollsPerBatch: asInt(o.mail_scrolls_per_batch, 10),
    mailMaxBatches: asInt(o.mail_max_batches, 20)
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
  return hit(ctx, "enhance/synth_title", TH2.synthTitle, ROI.synthTitle) !== null;
}
function isSkillPage(ctx) {
  return hit(ctx, "enhance/skill_interface", TH2.skillTitle, ROI.skillTitle) !== null;
}
function isEnhancePage(ctx) {
  return hit(ctx, "enhance/interface_mark", TH2.enhanceMark, ROI.enhanceMark) !== null || hit(ctx, "enhance/interface_judge", TH2.enhanceJudge, ROI.full) !== null || hit(ctx, "enhance/page_title_servant", TH2.pageTitleServant, ROI.full) !== null;
}
function onAscendPage(ctx) {
  return hit(ctx, "enhance/back_menu_btn", TH2.backMenu, ROI.backMenu) !== null;
}
function tapAscendDirect(ctx) {
  const btn = hit(ctx, "enhance/breakthrough_done", TH2.default, ROI.breakthroughDone);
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
  if (hit(ctx, "enhance/tap_hint", TH2.tapHint, ROI.tapHint) !== null)
    return true;
  return hit(ctx, "settle/tap_hint_core", TH2.tapHintCore, ROI.resultTouch) !== null;
}
function navigateToSynth(ctx) {
  const deadline = Date.now() + 25000;
  for (;; ) {
    check(ctx);
    if (Date.now() > deadline)
      ctx.fail("未能进入强化菜单，停机保留现场");
    ctx.refresh();
    if (hit(ctx, "enhance/overflow_close", TH2.overflow, ROI.overflow) !== null) {
      tap(ctx, "enhance/overflow_close", TH2.overflow, ROI.overflow);
      ctx.sleep(800);
      continue;
    }
    if (tap(ctx, "enhance/recommend_close", TH2.recommendClose, ROI.recommendClose)) {
      ctx.sleep(800);
      continue;
    }
    if (hit(ctx, "enhance/clear_all", TH2.clearAllNav, ROI.clearAll) !== null) {
      tap(ctx, "enhance/close_btn", TH2.default, ROI.closeBtnWide);
      ctx.sleep(1000);
      continue;
    }
    if (isSkillPage(ctx)) {
      tap(ctx, "enhance/close_btn", TH2.closeBtn, ROI.closeBtn);
      ctx.sleep(1200);
      continue;
    }
    if (onTapHint(ctx)) {
      if (!tap(ctx, "enhance/tap_hint", TH2.tapHint, ROI.tapHint))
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
      if (!tap(ctx, "enhance/back_menu_btn", TH2.backMenu, ROI.backMenu)) {
        tap(ctx, "enhance/goto_enhance_text", TH2.default, ROI.goto);
      }
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "enhance/menu_enhance_icon", TH2.menuIcon, ROI.menuIcon)) {
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "enhance/notice_close", TH2.noticeClose, ROI.noticeClose)) {
      ctx.sleep(1000);
      continue;
    }
    if (tap(ctx, "后退按钮", 0.03, ROI.backBtn)) {
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "menu_cn", TH2.menu, ROI.mainMenu) || tap(ctx, "inventory/menu", TH2.invMenu, ROI.invMenu)) {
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
    if (hit(ctx, "enhance/overflow_close", TH2.overflow, ROI.overflow) !== null) {
      tap(ctx, "enhance/overflow_close", TH2.overflow, ROI.overflow);
      ctx.sleep(800);
      continue;
    }
    if (tap(ctx, "enhance/recommend_close", TH2.recommendClose, ROI.recommendClose)) {
      ctx.sleep(800);
      continue;
    }
    if (hit(ctx, "enhance/clear_all", TH2.clearAllNav, ROI.clearAll) !== null) {
      tap(ctx, "enhance/close_btn", TH2.default, ROI.closeBtnWide);
      ctx.sleep(1000);
      continue;
    }
    if (isSkillPage(ctx)) {
      tap(ctx, "enhance/close_btn", TH2.closeBtn, ROI.closeBtn);
      ctx.sleep(1200);
      continue;
    }
    if (onTapHint(ctx)) {
      if (!tap(ctx, "enhance/tap_hint", TH2.tapHint, ROI.tapHint))
        ctx.tapRoi(ROI.resultTouch);
      ctx.sleep(800);
      continue;
    }
    if (isEnhancePage(ctx))
      return true;
    if (onAscendPage(ctx)) {
      if (tapAscendDirect(ctx))
        continue;
      if (!tap(ctx, "enhance/back_menu_btn", TH2.backMenu, ROI.backMenu)) {
        tap(ctx, "enhance/goto_enhance_text", TH2.default, ROI.goto);
      }
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "enhance/menu_enhance_icon", TH2.menuIcon, ROI.menuIcon)) {
      ctx.sleep(1200);
      continue;
    }
    if (isSynthPage(ctx)) {
      const bar = hit(ctx, "enhance/servant_up_bar", TH2.bar, ROI.full);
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
    if (tap(ctx, "enhance/notice_close", TH2.noticeClose, ROI.noticeClose)) {
      ctx.sleep(1000);
      continue;
    }
    if (tap(ctx, "后退按钮", 0.03, ROI.backBtn)) {
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "menu_cn", TH2.menu, ROI.mainMenu) || tap(ctx, "inventory/menu", TH2.invMenu, ROI.invMenu)) {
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
    const bar = hit(ctx, "enhance/servant_up_bar", TH2.bar, ROI.bars);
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
  const last = hit(ctx, "enhance/servant_up_bar", TH2.bar, ROI.bars);
  if (!last)
    ctx.fail("回顶后仍未识别到「从者强化」条，停机保留现场");
  return last;
}
function enterEnhancePage(ctx) {
  ctx.refresh();
  const bar = hit(ctx, "enhance/servant_up_bar", TH2.bar, ROI.bars);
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
function isListOpen(ctx) {
  return hit(ctx, "bond_fill/icon_scale_dense", TH2.default, SEL.zoom) !== null || hit(ctx, "bond_fill/icon_scale_large", TH2.default, SEL.zoom) !== null || hit(ctx, "inventory/icon_scale_small", TH2.default, SEL.zoom) !== null;
}
function openSelectList(ctx) {
  ctx.refresh();
  if (isListOpen(ctx))
    return true;
  if (!(tap(ctx, "enhance/servant_select_plus", TH2.default, SEL.panel) || tap(ctx, "enhance/reselect_btn", TH2.default, SEL.reselect))) {
    return false;
  }
  ctx.sleep(1500);
  ctx.refresh();
  return isListOpen(ctx);
}
function openFilterPanel(ctx) {
  const normal = hit(ctx, "enhance/filter_btn", TH2.default, SEL.filterBtn);
  if (normal) {
    ctx.tapHit(normal);
    return true;
  }
  const active = hit(ctx, "enhance/filter_btn_active", 0.006, SEL.filterBtn);
  if (active) {
    ctx.tapHit(active);
    return true;
  }
  return false;
}
function resetFilter(ctx) {
  ctx.refresh();
  if (!openFilterPanel(ctx))
    return;
  ctx.sleep(1200);
  ctx.refresh();
  if (tap(ctx, "enhance/filter_reset", TH2.default, SEL.filterReset)) {
    ctx.sleep(600);
    ctx.refresh();
  }
  if (tap(ctx, "enhance/filter_decide", TH2.default, SEL.filterDecide))
    ctx.sleep(1500);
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
function selectServant(ctx, servantId) {
  ctx.refresh();
  if (isEnhancePage(ctx) && callVerify(ctx, servantId).ok) {
    ctx.log("info", "当前已选中目标从者，跳过选人");
    return;
  }
  if (!openSelectList(ctx))
    ctx.fail("未能打开从者选择列表（「+」/重新选择均未命中），停机保留现场");
  resetFilter(ctx);
  if (!ensureFinestList(ctx))
    ctx.fail("从者选择列表未能切到最密档（4x4），停机保留现场");
  for (let i = 0;i < 6; i++) {
    check(ctx);
    swipeList(ctx, 0.07, 0.75, 800);
    ctx.sleep(350);
  }
  const banned = [];
  let lastClick = null;
  for (let page = 0;page < 80; page++) {
    check(ctx);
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
      ctx.sleep(1200);
      if (!refreshOk(ctx))
        ctx.fail("核验刷新画面失败，停机保留现场");
      if (callVerify(ctx, servantId).ok)
        return;
      if (lastClick)
        banned.push({ x: lastClick.x, y: lastClick.y });
      if (!openSelectList(ctx))
        ctx.fail("选错从者后无法重新打开列表，停机保留现场");
      if (!ensureFinestList(ctx))
        ctx.fail("重新打开列表后未能切到最密档（4x4），停机保留现场");
      continue;
    }
    swipeList(ctx, 0.75, 0.07, 800);
    ctx.sleep(400);
  }
  ctx.fail("列表翻页 80 轮仍未定位到目标从者，停机保留现场");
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
function isFouName(text) {
  return text.indexOf("英灵结晶") >= 0 || text.indexOf("芙芙") >= 0;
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
    default:
      return [60, 60, 60, 60, 60];
  }
}
function rarityCap(rarity) {
  switch (rarity) {
    case 0:
      return 60;
    case 1:
      return 65;
    case 2:
      return 70;
    case 3:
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
  if (hit(ctx, "enhance/slot_mark", TH2.default, ROI.slot)) {
    tap(ctx, "enhance/slot_mark", TH2.default, ROI.slot);
  } else {
    ctx.tapRoi(ROI.slot);
  }
  for (let attempt = 0;attempt < 7; attempt++) {
    ctx.sleep(800);
    if (!refreshOk(ctx))
      return false;
    if (hit(ctx, "enhance/clear_all", TH2.default, ROI.clearAll))
      return true;
    if (selectedCount(ctx) !== null)
      return true;
  }
  return false;
}
function clearPreselected(ctx) {
  if (!refreshOk(ctx))
    return false;
  if (hit(ctx, "enhance/slot_mark", TH2.default, ROI.slot))
    return true;
  if (!openMaterialScreen(ctx)) {
    ctx.log("error", "未能进入素材选择页确认预选素材，停机；请在游戏中点「清除全部选择」后重试");
    return false;
  }
  ensureDenseList(ctx);
  if (tap(ctx, "enhance/clear_all", TH2.default, ROI.clearAll)) {
    ctx.sleep(700);
    refreshOk(ctx);
    const n = selectedCount(ctx);
    if (n !== null && n !== 0) {
      ctx.log("error", "清除预选素材后仍有已选素材，停机；请在游戏中手动清除后重试");
      return false;
    }
  }
  if (!tap(ctx, "enhance/confirm_btn", TH2.default, ROI.full)) {
    tap(ctx, "enhance/close_btn", TH2.default, ROI.closeBtnWide);
  }
  ctx.sleep(1000);
  if (!refreshOk(ctx))
    return false;
  if (hit(ctx, "enhance/clear_all", TH2.default, ROI.clearAll)) {
    ctx.log("error", "清除后仍停留在素材选择页，停机保留现场");
    return false;
  }
  return hit(ctx, "enhance/page_title_servant", TH2.pageTitleServant, ROI.full) !== null;
}
function selectMaterialsManual(ctx, opts) {
  if (!openMaterialScreen(ctx)) {
    ctx.log("error", "手动选材未能进入素材选择页，停机");
    return "failed";
  }
  if (!ensureDenseList(ctx)) {
    ctx.log("error", "手动选材未能切到密排列表，停机");
    return "failed";
  }
  if (tap(ctx, "enhance/clear_all", TH2.default, ROI.clearAll)) {
    ctx.sleep(700);
    refreshOk(ctx);
  }
  let selected = selectedCount(ctx) ?? 0;
  const initial = selectedCount(ctx);
  if (initial !== null) {
    if (initial !== 0) {
      ctx.log("error", "手动选材前未能清空预选素材，停机");
      return "failed";
    }
    selected = initial;
  }
  let swipes = 0;
  let emptyRounds = 0;
  while (selected < 20 && swipes <= 30 && !ctx.cancelled()) {
    let progressed = false;
    for (let row = 0;row < GRID_ROWS; row++) {
      if (selected >= 20)
        break;
      for (let col = 0;col < GRID_COLS; col++) {
        if (selected >= 20)
          break;
        const cx = GRID_COL0_X + col * GRID_COL_PITCH;
        const cy = GRID_ROW0_Y + row * GRID_ROW_PITCH;
        const nameRoi = { x: cx - 52, y: cy + 32, w: 104, h: 28 };
        const text = ocrSafe(ctx, nameRoi);
        const star = emberStarFromName(text);
        const fou = isFouName(text);
        const allowed = star !== null && starEnabled(opts, star) || fou && opts.includeFou;
        if (!allowed)
          continue;
        ctx.tapRoi({ x: cx, y: cy, w: 1, h: 1 });
        ctx.sleep(350);
        if (!refreshOk(ctx))
          return "failed";
        const nc = selectedCount(ctx);
        if (nc !== null) {
          if (nc > selected) {
            selected = nc;
            progressed = true;
          }
        } else {
          selected += 1;
          progressed = true;
        }
      }
    }
    if (selected >= 20)
      break;
    if (!progressed) {
      emptyRounds++;
      if (emptyRounds >= 3)
        break;
    } else {
      emptyRounds = 0;
    }
    const x = 600 / 1280;
    ctx.swipe(x, 560 / 720, x, 200 / 720, 800);
    ctx.sleep(500);
    if (!refreshOk(ctx))
      return "failed";
    swipes++;
  }
  if (selected === 0)
    return "empty";
  ctx.log("info", "手动选材完成：已选 " + selected + " 张，点决定");
  if (!tap(ctx, "enhance/confirm_btn", TH2.default, ROI.full)) {
    ctx.log("error", "手动选材后未找到决定按钮，停机保留现场");
    return "failed";
  }
  ctx.sleep(1000);
  refreshOk(ctx);
  return "ok";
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
    if (hit(ctx, "enhance/overflow_close", TH2.overflow, ROI.overflow) !== null) {
      tap(ctx, "enhance/overflow_close", TH2.overflow, ROI.overflow);
      continue;
    }
    if (hit(ctx, "enhance/detail_close", TH2.detail, ROI.detail) !== null) {
      tap(ctx, "enhance/detail_close", TH2.detail, ROI.detail);
      continue;
    }
    if (i >= 8 && hit(ctx, "enhance/slot_mark", TH2.default, ROI.slot) !== null && hit(ctx, "enhance/page_title_servant", TH2.pageTitleServant, ROI.full) !== null && !onTapHint(ctx)) {
      return;
    }
    if (i >= 8 && onAscendPage(ctx))
      return;
    if (i >= 8 && isSkillPage(ctx) && !onTapHint(ctx))
      return;
    ctx.tapRoi(ROI.resultTouch);
  }
}
function materialStop(ctx) {
  if (hit(ctx, "enhance/no_material", TH2.default, ROI.upgradeBtn))
    return "material_short";
  if (hit(ctx, "enhance/item_short", TH2.default, ROI.itemShort))
    return "material_short";
  if (hit(ctx, "enhance/level_full", TH2.default, ROI.full))
    return "level_full";
  return null;
}
function upgradeOnce(ctx) {
  if (!tap(ctx, "enhance/upgrade_btn", TH2.default, ROI.upgradeBtn) && !tap(ctx, "enhance/upgrade_btn2", TH2.default, ROI.upgradeBtn)) {
    if (hit(ctx, "enhance/no_material", TH2.default, ROI.upgradeBtn))
      return "material_short";
    return "failed";
  }
  ctx.sleep(1000);
  let confirmed = false;
  for (let t = 0;t < 6 && !confirmed; t++) {
    if (!refreshOk(ctx))
      return "failed";
    confirmed = tap(ctx, "enhance/confirm_btn", TH2.default, ROI.full);
    if (!confirmed)
      ctx.sleep(700);
  }
  if (!confirmed) {
    const wide = hit(ctx, "enhance/confirm_btn_wide", TH2.confirmWide, ROI.full);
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
  tap(ctx, "enhance/execute_btn", TH2.default, ROI.full);
  skipResult(ctx);
  if (!refreshOk(ctx))
    return "failed";
  if (hit(ctx, "enhance/all_done", TH2.allDone, ROI.full))
    return "all_done";
  if (hit(ctx, "enhance/complete_mark", TH2.default, ROI.full) || hit(ctx, "enhance/breakthrough_done", TH2.default, ROI.full))
    return "reached";
  const why = materialStop(ctx);
  if (why)
    return why;
  if (isNetworkError(ctx, { template: "summon/network_error", threshold: TH2.networkError, roi: FULL_SCREEN })) {
    ctx.log("warn", "疑似断网弹窗（严格阈值命中），停机保留现场");
    return "failed";
  }
  return "none";
}
var flow_default = {
  run(ctx) {
    const opts = readOpts(ctx);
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
    if (opts.servantId !== "") {
      const si = callInfo(ctx, opts.servantId);
      rarity = si.rarity;
    }
    if (!clearPreselected(ctx))
      ctx.fail("未能清理预选素材，停机保留现场");
    const target = resolveTargetLevel(opts, rarity);
    const cap = Math.max(1, opts.maxRounds);
    let actions = 0;
    let refillCycles = 0;
    let levelMisses = 0;
    ctx.log("info", "开始强化从者：目标 Lv." + target + "，最多 " + cap + " 次强化，素材模式=" + opts.materialMode);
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
      if (atCap && hit(ctx, "enhance/ascend_btn", TH2.default, ROI.full)) {
        if (opts.stopAtCap) {
          ctx.log("info", "已达当前再临阶段上限，按设置停机（stop_at_cap）");
          break;
        }
        if (!tap(ctx, "enhance/ascend_btn", TH2.default, ROI.full))
          break;
        ctx.sleep(1500);
        if (!refreshOk(ctx))
          ctx.fail("再临页刷新失败，停机保留现场");
        if (!tap(ctx, "enhance/upgrade_btn", TH2.default, ROI.upgradeBtn) && !tap(ctx, "enhance/upgrade_btn2", TH2.default, ROI.upgradeBtn)) {
          ctx.fail("再临页未找到「强化」按钮（素材不足？），停机保留现场");
        }
        ctx.sleep(1000);
        let ascConfirmed = false;
        for (let t = 0;t < 6 && !ascConfirmed; t++) {
          if (!refreshOk(ctx))
            ctx.fail("再临确认刷新失败，停机保留现场");
          ascConfirmed = tap(ctx, "enhance/confirm_btn", TH2.default, ROI.full);
          if (!ascConfirmed)
            ctx.sleep(700);
        }
        if (!ascConfirmed) {
          const wide = hit(ctx, "enhance/confirm_btn_wide", TH2.confirmWide, ROI.full);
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
            if (opts.servantId !== "" && !callVerify(ctx, opts.servantId).ok) {
              ctx.log("warn", "前往强化从者返回后未能核验已选目标，回退重新选人");
              directReturn = false;
            }
          }
          if (!directReturn) {
            if (!tap(ctx, "enhance/back_menu_btn", TH2.backMenu, ROI.backMenu)) {
              tap(ctx, "enhance/goto_enhance_text", TH2.default, ROI.goto);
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
      if (opts.materialMode === "manual") {
        const r = selectMaterialsManual(ctx, opts);
        if (r === "empty")
          dogfoodEmpty = true;
        else if (r === "failed")
          ctx.fail("手动选材失败，停机保留现场");
      } else {
        if (hit(ctx, "enhance/slot_mark", TH2.default, ROI.slot)) {
          const rec = hit(ctx, "enhance/recommend_btn_on", 0.08, ROI.recommend) || hit(ctx, "enhance/recommend_btn", TH2.default, ROI.recommend);
          if (rec) {
            ctx.tapHit(rec);
            ctx.sleep(1200);
            if (!refreshOk(ctx))
              ctx.fail("推荐选择刷新失败，停机保留现场");
            const toggle = hit(ctx, "enhance/auto_toggle_off", TH2.default, ROI.toggle);
            if (toggle) {
              ctx.tapHit(toggle);
              ctx.sleep(700);
              if (!refreshOk(ctx))
                ctx.fail("自动配置刷新失败，停机保留现场");
            }
            const exec = hit(ctx, "enhance/recommend_execute", TH2.default, ROI.full);
            if (exec) {
              ctx.tapHit(exec);
              ctx.sleep(1200);
              if (!refreshOk(ctx))
                ctx.fail("推荐填充刷新失败，停机保留现场");
            }
          }
        }
        if (!refreshOk(ctx))
          ctx.fail("素材刷新失败，停机保留现场");
        if (hit(ctx, "enhance/overflow_close", TH2.overflow, ROI.overflow) !== null) {
          tap(ctx, "enhance/overflow_close", TH2.overflow, ROI.overflow);
          ctx.sleep(700);
          if (!refreshOk(ctx))
            ctx.fail("关闭狗粮不足提示后刷新失败，停机保留现场");
        }
        if (hit(ctx, "enhance/recommend_close", TH2.recommendClose, ROI.recommendClose) !== null) {
          tap(ctx, "enhance/recommend_close", TH2.recommendClose, ROI.recommendClose);
          ctx.sleep(800);
          if (!refreshOk(ctx))
            ctx.fail("关闭推荐选择对话框后刷新失败，停机保留现场");
        }
        if (hit(ctx, "enhance/slot_mark", TH2.default, ROI.slot))
          dogfoodEmpty = true;
      }
      if (dogfoodEmpty) {
        if (opts.tidyGiftbox && refillCycles < 10) {
          refillCycles++;
          ctx.log("info", "狗粮已用完，去礼物盒补领（第 " + refillCycles + " 轮）");
          const gr = runGiftbox(ctx, {
            mode: opts.mailMode,
            maxStack: opts.mailMaxStack,
            maxSelect: opts.mailMaxSelect,
            star3: opts.mailStar3,
            star4: opts.mailStar4,
            star5: opts.mailStar5,
            scrollsPerBatch: opts.mailScrollsPerBatch,
            maxBatches: opts.mailMaxBatches,
            label: "强化补领"
          });
          if (!gr.ok) {
            ctx.log("warn", "礼物盒补领未成功，强化停止");
            break;
          }
          if (!refreshOk(ctx))
            ctx.fail("补领后刷新失败，停机保留现场");
          if (!isEnhancePage(ctx) && !navigateToEnhancePage(ctx)) {
            ctx.log("error", "礼物盒补领后未能返回从者强化页，停机");
            break;
          }
          if (opts.servantId !== "")
            selectServant(ctx, opts.servantId);
          if (!clearPreselected(ctx))
            ctx.fail("补领后未能清理预选素材，停机保留现场");
          continue;
        }
        ctx.log("info", "狗粮/素材已耗尽，强化停止");
        break;
      }
      if (opts.stopAfter === "prep") {
        ctx.log("info", "素材已就绪，按 stop_after=prep 在点强化前停止");
        break;
      }
      actions++;
      ctx.log("info", "强化从者中：第 " + actions + " 次");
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
