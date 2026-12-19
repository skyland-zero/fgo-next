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

// games/fgo/flows/servant_enhance/flow.ts
var ROI = {
  synthTitle: { x: 1100, y: 0, w: 180, h: 110 },
  skillTitle: { x: 900, y: 0, w: 380, h: 120 },
  enhanceMark: { x: 77, y: 293, w: 240, h: 216 },
  bars: { x: 620, y: 80, w: 620, h: 620 },
  menuIcon: { x: 300, y: 500, w: 400, h: 220 },
  noticeClose: { x: 1180, y: 0, w: 100, h: 110 },
  closeBtn: { x: 0, y: 0, w: 260, h: 110 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  invMenu: { x: 1089, y: 599, w: 191, h: 86 },
  synthTopTip: { x: 1230, y: 84, w: 50, h: 44 }
};
var BANNER = {
  left: { dx: -349, dy: 34, w: 430, h: 42 },
  right: { dx: 61, dy: 34, w: 170, h: 42 }
};
var TH = {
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
  invMenu: 0.14
};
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
function asStr(v, def) {
  return typeof v === "string" && v !== "" ? v : def;
}
function readOpts(ctx) {
  const o = ctx.options || {};
  return {
    stopAfter: asStr(o.stop_after, "all"),
    watchMs: Math.max(0, asInt(o.campaign_watch_ms, 12000)),
    expBonus: asStr(o.exp_bonus, "auto"),
    servantId: asStr(o.servant_id, "")
  };
}
function check(ctx) {
  if (ctx.cancelled())
    throw new Error("flow cancelled");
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
function isSynthPage(ctx) {
  return hit(ctx, "enhance/synth_title", TH.synthTitle, ROI.synthTitle) !== null;
}
function isSkillPage(ctx) {
  return hit(ctx, "enhance/skill_interface", TH.skillTitle, ROI.skillTitle) !== null;
}
function isEnhancePage(ctx) {
  return hit(ctx, "enhance/interface_mark", TH.enhanceMark, ROI.enhanceMark) !== null || hit(ctx, "enhance/interface_judge", TH.enhanceJudge) !== null || hit(ctx, "enhance/page_title_servant", TH.pageTitleServant) !== null;
}
function navigateToSynth(ctx) {
  const deadline = Date.now() + 25000;
  for (;; ) {
    check(ctx);
    if (Date.now() > deadline)
      ctx.fail("未能进入强化菜单，停机保留现场");
    ctx.refresh();
    if (isSkillPage(ctx)) {
      tap(ctx, "enhance/close_btn", TH.closeBtn, ROI.closeBtn);
      ctx.sleep(1200);
      continue;
    }
    if (isEnhancePage(ctx))
      return "enhance";
    if (isSynthPage(ctx))
      return "synth";
    if (tap(ctx, "enhance/menu_enhance_icon", TH.menuIcon, ROI.menuIcon)) {
      ctx.sleep(1200);
      continue;
    }
    if (tap(ctx, "enhance/notice_close", TH.noticeClose, ROI.noticeClose)) {
      ctx.sleep(1000);
      continue;
    }
    if (tap(ctx, "menu_cn", TH.menu, ROI.mainMenu) || tap(ctx, "inventory/menu", TH.invMenu, ROI.invMenu)) {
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
    const bar = hit(ctx, "enhance/servant_up_bar", TH.bar, ROI.bars);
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
  const last = hit(ctx, "enhance/servant_up_bar", TH.bar, ROI.bars);
  if (!last)
    ctx.fail("回顶后仍未识别到「从者强化」条，停机保留现场");
  return last;
}
function classify(text) {
  const t = text.replace(/\s/g, "");
  if (t === "")
    return null;
  const m = t.match(/(\d+)倍/);
  const mult = m ? Number(m[1]) : 0;
  if (t.indexOf("经验") >= 0)
    return { kind: "exp", text: t, mult: mult || 2 };
  if (t.indexOf("成功") >= 0)
    return { kind: "great_success", text: t, mult };
  if (t.indexOf("量子") >= 0)
    return { kind: "qp_discount", text: t, mult: 0 };
  return null;
}
function parseRemainMs(text) {
  const t = text.replace(/\s/g, "");
  const m = t.match(/(\d+)(小|日|天|分)/);
  if (!m)
    return null;
  const n = Number(m[1]);
  const unit = m[2];
  const ms = unit === "小" ? n * 3600000 : unit === "分" ? n * 60000 : n * 86400000;
  return { text: m[1] + (unit === "小" ? "小时" : unit === "分" ? "分钟" : "日"), ms };
}
function ocrSafe(ctx, roi) {
  try {
    return ctx.ocr(roi);
  } catch (e) {
    ctx.log("warn", "横幅 OCR 失败: " + String(e));
    return "";
  }
}
function watchCampaign(ctx, bar, watchMs) {
  const left = { x: bar.x + BANNER.left.dx, y: bar.y + BANNER.left.dy, w: BANNER.left.w, h: BANNER.left.h };
  const right = { x: bar.x + BANNER.right.dx, y: bar.y + BANNER.right.dy, w: BANNER.right.w, h: BANNER.right.h };
  const found = {};
  let remain = null;
  const start = Date.now();
  let samples = 0;
  let empty = 0;
  while (Date.now() - start < watchMs) {
    check(ctx);
    ctx.refresh();
    const entry = classify(ocrSafe(ctx, left));
    if (entry) {
      const prev = found[entry.kind];
      if (!prev)
        ctx.log("info", "入口横幅：" + entry.text);
      found[entry.kind] = entry;
      empty = 0;
    } else {
      empty++;
    }
    const r = parseRemainMs(ocrSafe(ctx, right));
    if (r && (remain === null || r.ms < remain.ms))
      remain = r;
    samples++;
    if (samples >= 5 && Object.keys(found).length === 0 && empty >= 5)
      break;
    if (Object.keys(found).length >= 3 && remain !== null)
      break;
    ctx.sleep(900);
  }
  const campaigns = [];
  for (const k of Object.keys(found))
    campaigns.push(found[k]);
  return { campaigns, remainText: remain ? remain.text : "", remainMs: remain ? remain.ms : 0 };
}
function saveCampaignCache(ctx, info) {
  const now = Date.now();
  const payload = {
    page: "servant_enhance",
    observed_at_ms: now,
    remaining_text: info.remainText,
    remaining_ms: info.remainMs,
    expires_at_ms: info.remainMs > 0 ? now + info.remainMs : 0,
    campaigns: info.campaigns
  };
  ctx.runNative("fgo.enhance-campaign-save", JSON.stringify(payload));
}
function resolveExpBonus(opts, info) {
  if (opts.expBonus === "on")
    return true;
  if (opts.expBonus === "off")
    return false;
  if (!info)
    return false;
  for (const c of info.campaigns)
    if (c.kind === "exp" && c.mult >= 2)
      return true;
  return false;
}
function enterEnhancePage(ctx) {
  ctx.refresh();
  const bar = hit(ctx, "enhance/servant_up_bar", TH.bar, ROI.bars);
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
function tryNative(ctx, id, args) {
  try {
    ctx.runNative(id, JSON.stringify(args));
    return true;
  } catch (e) {
    if (ctx.cancelled())
      throw e;
    return false;
  }
}
function isListOpen(ctx) {
  return hit(ctx, "bond_fill/icon_scale_dense", 0.14, SEL.zoom) !== null || hit(ctx, "bond_fill/icon_scale_large", 0.14, SEL.zoom) !== null || hit(ctx, "inventory/icon_scale_small", 0.14, SEL.zoom) !== null;
}
function openSelectList(ctx) {
  ctx.refresh();
  if (isListOpen(ctx))
    return true;
  if (!(tap(ctx, "enhance/servant_select_plus", 0.14, SEL.panel) || tap(ctx, "enhance/reselect_btn", 0.14, SEL.reselect))) {
    return false;
  }
  ctx.sleep(1500);
  ctx.refresh();
  return isListOpen(ctx);
}
function resetFilter(ctx) {
  ctx.refresh();
  if (!tap(ctx, "enhance/filter_btn", 0.14, SEL.filterBtn))
    return;
  ctx.sleep(1200);
  ctx.refresh();
  if (tap(ctx, "enhance/filter_reset", 0.14, SEL.filterReset)) {
    ctx.sleep(600);
    ctx.refresh();
  }
  if (tap(ctx, "enhance/filter_decide", 0.14, SEL.filterDecide))
    ctx.sleep(1500);
}
function swipeList(ctx, fromRatio, toRatio, ms) {
  const x = (SEL.list.x + SEL.list.w / 2) / 1280;
  ctx.swipe(x, (SEL.list.y + SEL.list.h * fromRatio) / 720, x, (SEL.list.y + SEL.list.h * toRatio) / 720, ms);
}
function selectServant(ctx, servantId, expBonus) {
  ctx.refresh();
  if (isEnhancePage(ctx) && tryNative(ctx, "fgo.servant-verify", { servant_id: servantId })) {
    ctx.log("info", "当前已选中目标从者，跳过选人");
    return;
  }
  if (!openSelectList(ctx))
    ctx.fail("未能打开从者选择列表（「+」/重新选择均未命中），停机保留现场");
  resetFilter(ctx);
  if (!tryNative(ctx, "fgo.list-dense", {}))
    ctx.fail("从者选择列表未能切到最密档（4x4），停机保留现场");
  for (let i = 0;i < 6; i++) {
    check(ctx);
    swipeList(ctx, 0.07, 0.75, 800);
    ctx.sleep(350);
  }
  let first = true;
  for (let page = 0;page < 80; page++) {
    check(ctx);
    ctx.refresh();
    if (tryNative(ctx, "fgo.servant-pick", { servant_id: servantId, exp_bonus: expBonus, reset: first })) {
      first = false;
      ctx.refresh();
      if (tryNative(ctx, "fgo.servant-verify", { servant_id: servantId }))
        return;
      if (!openSelectList(ctx))
        ctx.fail("选错从者后无法重新打开列表，停机保留现场");
      continue;
    }
    first = false;
    swipeList(ctx, 0.75, 0.07, 800);
    ctx.sleep(400);
  }
  ctx.fail("列表翻页 80 轮仍未定位到目标从者，停机保留现场");
}
var flow_default = {
  run(ctx) {
    const opts = readOpts(ctx);
    ctx.log("info", "强化从者流程启动 stop_after=" + opts.stopAfter + " exp_bonus=" + opts.expBonus);
    const nav = navigateToSynth(ctx);
    let info = null;
    if (nav === "synth") {
      const bar = ensureServantBar(ctx);
      ctx.log("info", "合成页「从者强化」条已就位 score=" + bar.score.toFixed(4));
      info = watchCampaign(ctx, bar, opts.watchMs);
      const desc = info.campaigns.map((c) => c.kind + (c.mult ? "x" + c.mult : "")).join(",");
      ctx.log("info", "入口活动：" + (desc || "无") + "；剩余 " + (info.remainText || "未知") + "；经验加成采样=" + (resolveExpBonus(opts, info) ? "开" : "关"));
      saveCampaignCache(ctx, info);
      if (opts.stopAfter === "campaign")
        return;
      enterEnhancePage(ctx);
    } else {
      ctx.log("info", "已在从者强化页，跳过横幅观察");
    }
    if (opts.stopAfter === "enter")
      return;
    const expBonus = resolveExpBonus(opts, info);
    if (opts.servantId === "") {
      ctx.log("info", "未指定 servant_id，沿用当前已选从者");
    } else {
      selectServant(ctx, opts.servantId, expBonus);
    }
    if (opts.stopAfter === "select")
      return;
    ctx.log("warn", "强化循环尚未迁移到 TS（阶段 3），流程在此结束");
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
