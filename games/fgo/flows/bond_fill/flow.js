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

// games/fgo/flows/bond_fill/flow.ts
var exports_flow = {};
__export(exports_flow, {
  default: () => flow_default,
  parseCostText: () => parseCostText
});
module.exports = __toCommonJS(exports_flow);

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

// games/fgo/flows/bond_fill/flow.ts
var FILTER_PANEL_ROI = { x: 150, y: 130, w: 980, h: 480 };
var FILTER_BOTTOM_ROI = { x: 0, y: 580, w: 1280, h: 130 };
var UNEQUIP_ROI = { x: 30, y: 350, w: 1220, h: 365 };
var TH2 = 0.14;
var FILTER_TH = 0.14;
var CONFIRM_BTN_ROI = { x: 160, y: 640, w: 125, h: 75 };
var DECIDE_BTN_ROI = { x: 1070, y: 620, w: 200, h: 95 };
var CANCEL_RESTORE_ROI = { x: 680, y: 580, w: 340, h: 120 };
var EQUIP_CONFIRM_ROI = { x: 1020, y: 250, w: 230, h: 110 };
var COST_ROI = { x: 915, y: 671, w: 154, h: 43 };
var FILTER_TOGGLE = { x: 972, y: 122, w: 19, h: 10 };
var FILTER_PANEL_TOP = { x: 1135, y: 99, w: 1, h: 1 };
var ACTIVITY_CHIP = { x: 753, y: 118, w: 44, h: 17 };
var FILTER_ALL_ROI = { x: 624, y: 80, w: 276, h: 85 };
var CATEGORY_ROI = { x: 108, y: 28, w: 433, h: 617 };
var BACK_ROI = { x: 0, y: 0, w: 300, h: 140 };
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
function tapHit(ctx, name, roi, threshold = TH2) {
  const h = ctx.match(name, threshold, roi);
  if (!h)
    return false;
  ctx.tapHit(h);
  return true;
}
function onConfirmPage(ctx) {
  return ctx.match("bond_fill/config_change", 0.06, CONFIRM_BTN_ROI) !== null;
}
function onEditPage(ctx) {
  if (onConfirmPage(ctx))
    return false;
  return ctx.match("bond_fill/formation_confirm", 0.06, DECIDE_BTN_ROI) !== null;
}
function abortSafely(ctx) {
  ctx.log("warn", "bond_fill: 放弃本次变更（现场未提交）");
  for (let i = 0;i < 4 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (onConfirmPage(ctx))
      return;
    if (tapHit(ctx, "bond_fill/cancel_restore_confirm", CANCEL_RESTORE_ROI, 0.06)) {
      ctx.sleep(1000);
      continue;
    }
    if (tapHit(ctx, "summon/back", BACK_ROI, 0.06)) {
      ctx.sleep(800);
      continue;
    }
    ctx.sleep(500);
  }
}
function parseCostText(text) {
  const m = text.replace(/,/g, "").match(/(\d+)\s*\/\s*(\d+)/);
  if (!m)
    return null;
  const used = Number.parseInt(m[1], 10);
  const max = Number.parseInt(m[2], 10);
  if (!Number.isFinite(used) || !Number.isFinite(max) || max <= 0 || used > max)
    return null;
  return { used, max };
}
function readCost(ctx) {
  return parseCostText(ctx.ocr(COST_ROI));
}
function loadInventoryCandidates(ctx, fileName, kind) {
  let raw = null;
  try {
    raw = ctx.readData(fileName);
  } catch {
    return [];
  }
  if (!raw)
    return [];
  try {
    const obj = JSON.parse(raw);
    if (!obj || obj.scan_complete !== true) {
      ctx.log("warn", `bond_fill: ${fileName} scan_complete!=true，忽略`);
      return [];
    }
    const arr = kind === "servants" ? obj.servants : obj.equips;
    if (!Array.isArray(arr))
      return [];
    const out = [];
    for (const item of arr) {
      const id = typeof item.id === "string" ? item.id : "";
      if (!id)
        continue;
      out.push({
        id,
        rarity: typeof item.rarity === "number" ? Math.trunc(item.rarity) : 0,
        collection_no: typeof item.collection_no === "number" ? Math.trunc(item.collection_no) : 999999,
        filter_tag: typeof item.filter_tag === "string" ? item.filter_tag : ""
      });
    }
    out.sort((a, b) => {
      if (kind === "equips") {
        const ab = a.filter_tag === "羁绊礼装" ? 0 : 1;
        const bb = b.filter_tag === "羁绊礼装" ? 0 : 1;
        if (ab !== bb)
          return ab - bb;
      }
      if (a.rarity !== b.rarity)
        return b.rarity - a.rarity;
      return a.id.localeCompare(b.id);
    });
    return out;
  } catch {
    return [];
  }
}
function ensureListReady(ctx, categoryNeeded) {
  if (!ensureFinestList(ctx))
    return false;
  ctx.refresh();
  const allReady = ctx.match("inventory/filter_all", TH2, FILTER_ALL_ROI) !== null || ctx.match("inventory/filter_all_inventory", TH2, FILTER_ALL_ROI) !== null;
  if (!allReady) {
    for (let i = 0;i < 5 && !ctx.cancelled(); i++) {
      ctx.tapRoi(ACTIVITY_CHIP);
      ctx.sleep(800);
      ctx.refresh();
      if (ctx.match("inventory/filter_all", TH2, FILTER_ALL_ROI) !== null || ctx.match("inventory/filter_all_inventory", TH2, FILTER_ALL_ROI) !== null)
        break;
    }
  }
  if (categoryNeeded && ctx.match("inventory/filter_servant_unselected", TH2, CATEGORY_ROI) === null) {
    ctx.tapRoi(FILTER_TOGGLE);
    ctx.sleep(1000);
    ctx.tapRoi(FILTER_PANEL_TOP);
    ctx.sleep(500);
    tapHit(ctx, "inventory/filter_confirm", FILTER_BOTTOM_ROI);
    ctx.sleep(800);
  }
  ctx.sleep(300);
  ctx.refresh();
  return true;
}
function applyEquipFilter(ctx, rarity, filterTag) {
  const tag = filterTag.trim();
  const starTpl = rarity === 3 ? "giftbox/3星未选中" : rarity === 4 ? "giftbox/4星未选中" : rarity === 5 ? "giftbox/5星未选中" : "";
  if (!tag || !starTpl)
    return false;
  let opened = false;
  for (let i = 0;i < 2; i++) {
    ctx.refresh();
    if (ctx.match("inventory/filter_reset", FILTER_TH, FILTER_BOTTOM_ROI) !== null) {
      opened = true;
      break;
    }
    ctx.tapRoi(FILTER_TOGGLE);
    ctx.sleep(1000);
  }
  if (!opened)
    return false;
  ctx.tapRoi(FILTER_PANEL_TOP);
  ctx.sleep(500);
  ctx.refresh();
  if (!tapHit(ctx, "inventory/filter_reset", FILTER_BOTTOM_ROI, FILTER_TH))
    return false;
  ctx.sleep(700);
  ctx.refresh();
  if (!tapHit(ctx, starTpl, FILTER_PANEL_ROI, FILTER_TH))
    return false;
  ctx.sleep(500);
  ctx.refresh();
  if (!tapHit(ctx, `EquipFaces/礼装类别筛选项/${tag}`, FILTER_PANEL_ROI, FILTER_TH))
    return false;
  ctx.sleep(500);
  ctx.refresh();
  if (!tapHit(ctx, "inventory/filter_confirm", FILTER_BOTTOM_ROI, FILTER_TH) && !tapHit(ctx, "giftbox/筛选面板决定按钮", FILTER_BOTTOM_ROI, FILTER_TH)) {
    return false;
  }
  ctx.sleep(1000);
  return true;
}
function chooseServant(ctx, candidates, maxSwipes) {
  if (!ensureFinestList(ctx))
    return false;
  for (const c of candidates) {
    if (ctx.cancelled())
      return false;
    scrollToTop(ctx, { maxDrags: 4 });
    for (let s = 0;s <= maxSwipes && !ctx.cancelled(); s++) {
      const loc = ctx.callNative("fgo.servant-locate", JSON.stringify({ servant_id: c.id, layout: "formation" }));
      if (loc && loc.found && typeof loc.hitId === "number") {
        const hit = { id: loc.hitId };
        ctx.tapHit(hit);
        ctx.sleep(1000);
        return true;
      }
      ctx.swipe(600 / 1280, 560 / 720, 600 / 1280, (560 - 324) / 720, 400, 120);
      ctx.sleep(500);
    }
  }
  return false;
}
function chooseEquip(ctx, candidates, maxSwipes) {
  if (!ensureFinestList(ctx))
    return false;
  let lastKey = "";
  for (const c of candidates) {
    if (ctx.cancelled())
      return false;
    if (c.filter_tag) {
      const key = `${c.rarity}:${c.filter_tag}`;
      if (key !== lastKey) {
        if (!applyEquipFilter(ctx, c.rarity, c.filter_tag))
          continue;
        lastKey = key;
      }
    }
    scrollToTop(ctx, { maxDrags: 4 });
    for (let s = 0;s <= maxSwipes && !ctx.cancelled(); s++) {
      const loc = ctx.callNative("fgo.equip-locate", JSON.stringify({ equip_id: c.id, threshold: 0.82 }));
      if (loc && loc.found && typeof loc.hitId === "number") {
        const hit = { id: loc.hitId };
        ctx.tapHit(hit);
        ctx.sleep(1000);
        return true;
      }
      ctx.swipe(600 / 1280, 560 / 720, 600 / 1280, (560 - 156) / 720, 400, 120);
      ctx.sleep(500);
    }
  }
  return false;
}
var flow = {
  run(ctx) {
    const invFile = asStr(ctx.options.inventory_file, "servant_inventory.json");
    const equipFile = invFile.endsWith(".json") ? `${invFile.slice(0, -5)}_equips.json` : `${invFile}_equips.json`;
    const allowReplace = asBool(ctx.options.replace_existing, false);
    const maxFills = Math.max(1, asInt(ctx.options.max_fills, 5));
    ctx.refresh();
    if (!onConfirmPage(ctx)) {
      ctx.fail("当前不在编队确认页；本任务不自行从主界面导航");
    }
    if (!tapHit(ctx, "bond_fill/config_change", CONFIRM_BTN_ROI, 0.06)) {
      ctx.fail("未命中「配置变更」按钮");
    }
    ctx.sleep(1000);
    ctx.refresh();
    if (!onEditPage(ctx)) {
      ctx.fail("未能进入编队编辑页");
    }
    const servantCands = loadInventoryCandidates(ctx, invFile, "servants");
    const equipCands = loadInventoryCandidates(ctx, equipFile, "equips");
    const initCost = readCost(ctx);
    if (!initCost) {
      abortSafely(ctx);
      ctx.fail("COST 读取失败，已放弃补齐");
    }
    ctx.log("info", `bond_fill: 当前 COST ${initCost.used}/${initCost.max}，从者候选 ${servantCands.length}，礼装候选 ${equipCands.length}`);
    let fills = 0;
    const readEmpty = () => ctx.callNative("fgo.formation-read-slots", JSON.stringify({ reuse_frame: true, slot_empty_only: true }));
    for (let i = 0;i < SERVANT_SLOTS.length && fills < maxFills && !ctx.cancelled(); i++) {
      ctx.refresh();
      if (ctx.match("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i]) !== null)
        continue;
      const emp = readEmpty();
      if (!emp || !emp.ok || !emp.slots?.[i]?.servant_empty)
        continue;
      ctx.tapRoi(SERVANT_SLOTS[i]);
      ctx.sleep(1000);
      if (!ensureListReady(ctx, true)) {
        abortSafely(ctx);
        ctx.fail("从者选择列表未就绪");
      }
      const chosen = chooseServant(ctx, servantCands, 15);
      if (!onEditPage(ctx))
        tapHit(ctx, "summon/back", BACK_ROI, 0.06);
      ctx.sleep(1000);
      if (!chosen) {
        ctx.log("warn", `bond_fill: 槽 ${i + 1} 未找到可用从者候选，跳过`);
        continue;
      }
      ctx.refresh();
      const costNow = readCost(ctx);
      if (!costNow || costNow.used > costNow.max) {
        abortSafely(ctx);
        ctx.fail("COST 超限或读取失败，已放弃补齐");
      }
      fills++;
    }
    for (let i = 0;i < EQUIP_SLOTS.length && fills < maxFills && !ctx.cancelled(); i++) {
      ctx.refresh();
      if (ctx.match("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i]) !== null)
        continue;
      const emp = readEmpty();
      let isEmpty = emp?.ok === true && emp.slots?.[i]?.equip_empty === true;
      if (!isEmpty && allowReplace) {
        ctx.tapRoi(EQUIP_SLOTS[i]);
        ctx.sleep(900);
        if (tapHit(ctx, "bond_fill/unequip", UNEQUIP_ROI, 0.22)) {
          ctx.sleep(400);
          ctx.refresh();
          tapHit(ctx, "bond_fill/equip_confirm", EQUIP_CONFIRM_ROI, 0.06);
          ctx.sleep(900);
          ctx.refresh();
          const emp2 = readEmpty();
          isEmpty = emp2?.ok === true && emp2.slots?.[i]?.equip_empty === true;
        }
      }
      if (!isEmpty)
        continue;
      ctx.tapRoi(EQUIP_SLOTS[i]);
      ctx.sleep(1000);
      if (!ensureListReady(ctx, false)) {
        abortSafely(ctx);
        ctx.fail("礼装选择列表未就绪");
      }
      const chosen = chooseEquip(ctx, equipCands, 20);
      if (!onEditPage(ctx))
        tapHit(ctx, "summon/back", BACK_ROI, 0.06);
      ctx.sleep(1000);
      if (!chosen) {
        ctx.log("warn", `bond_fill: 礼装槽 ${i + 1} 未找到可用礼装候选，跳过`);
        continue;
      }
      ctx.refresh();
      const costNow = readCost(ctx);
      if (!costNow || costNow.used > costNow.max) {
        abortSafely(ctx);
        ctx.fail("COST 超限或读取失败，已放弃补齐");
      }
      fills++;
    }
    ctx.refresh();
    if (!onEditPage(ctx)) {
      abortSafely(ctx);
      ctx.fail("最终提交前不在编队编辑页");
    }
    const finalCost = readCost(ctx);
    if (!finalCost || finalCost.used > finalCost.max || finalCost.used < initCost.used) {
      abortSafely(ctx);
      ctx.fail("最终 COST 复核异常，已放弃提交");
    }
    if (!tapHit(ctx, "bond_fill/formation_confirm", DECIDE_BTN_ROI, 0.06)) {
      abortSafely(ctx);
      ctx.fail("未命中「编队决定」按钮");
    }
    ctx.sleep(1200);
    ctx.log("info", `bond_fill 完成：填入 ${fills} 个空位，COST ${finalCost.used}/${finalCost.max}`);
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
