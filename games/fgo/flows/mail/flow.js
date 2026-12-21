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

// games/fgo/flows/mail/flow.ts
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

// games/fgo/flows/mail/flow.ts
var flow_default = {
  run(ctx) {
    const o = ctx.options || {};
    const res = runGiftbox(ctx, {
      mode: asNonEmptyStr(o.mode, "stack") === "all" ? "all" : "stack",
      maxStack: asInt(o.max_stack, 10),
      maxSelect: asInt(o.max_select, 99),
      star3: asBool(o.star3, true),
      star4: asBool(o.star4, true),
      star5: asBool(o.star5, true),
      scrollsPerBatch: asInt(o.scrolls_per_batch, 10),
      maxBatches: asInt(o.max_batches, 20),
      label: "礼物盒",
      dryRun: asBool(o.dry_run, false)
    });
    if (!res.ok)
      ctx.fail("整理礼物盒失败，停机保留现场");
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
