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

// games/fgo/flows/farm/flow.ts
var exports_flow = {};
__export(exports_flow, {
  default: () => flow_default
});
module.exports = __toCommonJS(exports_flow);

// games/fgo/flows/_shared/bond_stop.ts
function parseBondStopMode(v) {
  if (v === "all" || v === "slots" || v === "off")
    return v;
  return "off";
}
function parseBondStopSlots(v) {
  const out = [];
  const push = (n) => {
    const x = Math.trunc(n);
    if (Number.isFinite(x) && x >= 1 && x <= 6 && out.indexOf(x) < 0)
      out.push(x);
  };
  if (typeof v === "number") {
    push(v);
  } else if (typeof v === "string") {
    for (const part of v.split(/[^0-9]+/)) {
      if (part.length > 0)
        push(Number(part));
    }
  } else if (Array.isArray(v)) {
    for (const item of v) {
      if (typeof item === "number" || typeof item === "string")
        push(Number(item));
    }
  }
  out.sort((a, b) => a - b);
  return out;
}
function decideBondObservation(obs) {
  if (obs.targetColumns !== "all" && obs.targetColumns.length === 0) {
    return { action: "error", pendingRecheck: obs.pendingRecheck, reason: "no_target_columns" };
  }
  const isTarget = (col) => obs.targetColumns === "all" || obs.targetColumns.indexOf(col) >= 0;
  if (obs.page === "normal") {
    const hit = obs.maxColumns.filter(isTarget);
    if (hit.length > 0) {
      return { action: "stop_max", pendingRecheck: false, reason: `max_columns:${hit.join(",")}` };
    }
    return {
      action: obs.pendingRecheck ? "resolved_no_max" : "continue",
      pendingRecheck: false,
      reason: "bond_page_no_target_max"
    };
  }
  if (obs.page === "level_up") {
    if (obs.hasMoreBattles) {
      return { action: "defer_recheck", pendingRecheck: true, reason: "level_up_occluded_defer" };
    }
    return { action: "final_skip", pendingRecheck: false, reason: "level_up_final_battle" };
  }
  return { action: "continue", pendingRecheck: obs.pendingRecheck, reason: "not_bond_result_page" };
}
var BOND_STOP_TMPL = {
  pageTitle: "bond_stop/page_title",
  levelUpTitle: "bond_stop/level_up_title",
  maxBadge: "bond_stop/max_badge"
};
var BOND_STOP_ROI = {
  pageTitle: { x: 0, y: 0, w: 640, h: 140 },
  levelUpTitle: { x: 640, y: 0, w: 640, h: 220 },
  maxBadgeRow: { x: 80, y: 540, w: 1120, h: 160 }
};
var BOND_STOP_TH = {
  ui: 0.08,
  maxBadge: 0.08
};
function probeBondStopTemplates(ctx) {
  try {
    ctx.refresh();
    ctx.match(BOND_STOP_TMPL.pageTitle, BOND_STOP_TH.ui, BOND_STOP_ROI.pageTitle);
    ctx.match(BOND_STOP_TMPL.levelUpTitle, BOND_STOP_TH.ui, BOND_STOP_ROI.levelUpTitle);
    ctx.match(BOND_STOP_TMPL.maxBadge, BOND_STOP_TH.maxBadge, BOND_STOP_ROI.maxBadgeRow);
    return null;
  } catch (e) {
    return String(e);
  }
}
function createBondStopGuard(opts) {
  if (opts.mode === "off")
    return;
  if (opts.mode === "slots" && (!opts.targetSettlementColumns || opts.targetSettlementColumns.length === 0)) {
    return (_ctx) => {
      throw new Error("bond_stop: 指定号位模式尚缺编队槽位映射/结算栏位定位（骨架待实机校准），fail-closed");
    };
  }
  const target = opts.mode === "all" ? "all" : opts.targetSettlementColumns ?? [];
  const windowMs = Math.max(0, opts.observationWindowMs ?? 4000);
  let probed = false;
  let pendingRecheck = false;
  let observedKey = -1;
  let maxReportedKey = -1;
  return (ctx) => {
    if (!probed) {
      const missing = probeBondStopTemplates(ctx);
      if (missing) {
        throw new Error("bond_stop: 羁绊结算模板缺失/未校准（bond_stop/*），fail-closed: " + missing);
      }
      probed = true;
    }
    const isNormal = () => ctx.match(BOND_STOP_TMPL.pageTitle, BOND_STOP_TH.ui, BOND_STOP_ROI.pageTitle) !== null;
    const isLevelUp = () => ctx.match(BOND_STOP_TMPL.levelUpTitle, BOND_STOP_TH.ui, BOND_STOP_ROI.levelUpTitle) !== null;
    const readMaxColumns = () => {
      const hits = ctx.matchAll(BOND_STOP_TMPL.maxBadge, BOND_STOP_TH.maxBadge, BOND_STOP_ROI.maxBadgeRow, 8);
      if (hits.length === 0)
        return [];
      if (target === "all")
        return hits.map((_h, i) => i + 1);
      throw new Error("bond_stop: 指定号位的结算栏位几何尚未实机校准，fail-closed");
    };
    const key = opts.battleKey();
    let page = isNormal() ? "normal" : isLevelUp() ? "level_up" : "other";
    if (page === "other")
      return "continue";
    const handleMax = (columns, reason) => {
      if (opts.onTargetMax) {
        if (maxReportedKey === key)
          return "continue";
        maxReportedKey = key;
        const cont = opts.onTargetMax(ctx, { columns, reason, battleKey: key });
        if (cont) {
          ctx.log("info", `bond_stop: 命中目标满羁绊（${reason}），已记录事件并交外层处理`);
          return "continue";
        }
      }
      ctx.log("info", `bond_stop: 命中目标满羁绊（${reason}），停止任务并保留现场`);
      return "stop";
    };
    if (page === "normal") {
      if (observedKey === key) {
        const cols = readMaxColumns();
        const dec = decideBondObservation({
          page: "normal",
          maxColumns: cols,
          targetColumns: target,
          hasMoreBattles: opts.hasMoreBattles(),
          pendingRecheck
        });
        pendingRecheck = dec.pendingRecheck;
        return dec.action === "stop_max" ? handleMax(cols, dec.reason) : "continue";
      }
      const start = Date.now();
      let sawUpgrade = false;
      for (;; ) {
        if (isNormal()) {
          const cols = readMaxColumns();
          const dec = decideBondObservation({
            page: "normal",
            maxColumns: cols,
            targetColumns: target,
            hasMoreBattles: opts.hasMoreBattles(),
            pendingRecheck
          });
          if (dec.action === "stop_max") {
            observedKey = key;
            pendingRecheck = false;
            return handleMax(cols, dec.reason);
          }
        } else if (isLevelUp()) {
          sawUpgrade = true;
        } else {
          break;
        }
        if (Date.now() - start >= windowMs)
          break;
        if (ctx.cancelled())
          return "continue";
        ctx.sleep(280);
        ctx.refresh();
      }
      observedKey = key;
      const dec = decideBondObservation({
        page: sawUpgrade ? "level_up" : "normal",
        maxColumns: [],
        targetColumns: target,
        hasMoreBattles: opts.hasMoreBattles(),
        pendingRecheck
      });
      pendingRecheck = dec.pendingRecheck;
      if (dec.action === "defer_recheck") {
        ctx.log("info", "bond_stop: 羁绊升级提示遮挡目标栏位，本场放行并在下一场结算复核");
      } else if (dec.action === "final_skip") {
        ctx.log("info", "bond_stop: 末场羁绊升级提示遮挡，不额外加场，正常完成结算");
      }
      return "continue";
    }
    const dec = decideBondObservation({
      page: "level_up",
      maxColumns: [],
      targetColumns: target,
      hasMoreBattles: opts.hasMoreBattles(),
      pendingRecheck
    });
    pendingRecheck = dec.pendingRecheck;
    ctx.log("info", `bond_stop: ${dec.reason} pendingRecheck=${pendingRecheck}`);
    return "continue";
  };
}

// games/fgo/flows/_shared/settlement_report.ts
function createEmptySettlementStats() {
  return { version: 1, battles: 0, totals: {} };
}
function normalizeName(raw) {
  return raw.replace(/[×xX*]\s*\d+\s*$/g, "").replace(/\s+/g, " ").trim();
}
function parseDropLines(lines) {
  const out = [];
  const byName = {};
  for (const raw of lines) {
    const s = raw.replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65296 + 48)).trim();
    if (!s)
      continue;
    if (/合计|总计|报酬|获得|战利品|经验|羁绊|QP/i.test(s))
      continue;
    let m = s.match(/^(.+?)\s*[×xX*]\s*(\d{1,5})$/);
    if (!m)
      m = s.match(/^(.+?)\s+(\d{1,5})$/);
    if (!m)
      continue;
    let name = m[1].replace(/\s+/g, " ").trim();
    name = normalizeName(name);
    const count = Number.parseInt(m[2], 10);
    if (!name || name.length > 24 || !Number.isFinite(count) || count <= 0 || count > 9999)
      continue;
    if (byName[name] === undefined) {
      byName[name] = 0;
      out.push({ name, count: 0 });
    }
    byName[name] += count;
  }
  return out.map((e) => ({ name: e.name, count: byName[e.name] }));
}
function parseDropStopRules(text) {
  const rules = [];
  const errors = [];
  const parts = text.split(/[\n,，;；]+/).map((s) => s.trim()).filter((s) => s.length > 0);
  for (const part of parts) {
    const m = part.match(/^(.+?)\s*(?:>=|≥|:)\s*(\d{1,5})$/);
    if (!m) {
      errors.push(`非法掉落规则: ${part}`);
      continue;
    }
    const name = m[1].trim();
    const minCount = Number.parseInt(m[2], 10);
    if (!name || !Number.isFinite(minCount) || minCount <= 0) {
      errors.push(`掉落规则数量必须为正整数: ${part}`);
      continue;
    }
    if (rules.some((r) => r.name === name)) {
      errors.push(`掉落规则重复: ${name}`);
      continue;
    }
    rules.push({ name, minCount });
  }
  return { rules, errors };
}
function evaluateDropStop(totals, rules) {
  const matched = [];
  for (const rule of rules) {
    const cur = totals[rule.name] ?? 0;
    if (cur >= rule.minCount)
      matched.push(`${rule.name}>=${rule.minCount}(当前${cur})`);
  }
  return { stop: matched.length > 0, matched };
}
function normalizeSettlementStats(raw) {
  if (!raw || typeof raw !== "object")
    return createEmptySettlementStats();
  const o = raw;
  const battles = typeof o.battles === "number" && Number.isFinite(o.battles) && o.battles > 0 ? Math.trunc(o.battles) : 0;
  const totals = {};
  if (o.totals && typeof o.totals === "object") {
    for (const k of Object.keys(o.totals)) {
      const v = o.totals[k];
      if (typeof v === "number" && Number.isFinite(v) && v > 0)
        totals[k] = Math.trunc(v);
    }
  }
  return {
    version: 1,
    battles,
    totals,
    updatedAt: typeof o.updatedAt === "string" ? o.updatedAt : undefined
  };
}
function mergeSettlementReport(stats, items, updatedAt) {
  const totals = { ...stats.totals };
  for (const item of items) {
    if (item.count <= 0)
      continue;
    totals[item.name] = (totals[item.name] ?? 0) + item.count;
  }
  return { version: 1, battles: stats.battles + 1, totals, updatedAt };
}

// games/fgo/flows/_shared/drop_tracker.ts
var SETTLEMENT_STATS_FILE = "settlement_stats.json";
var DROP_TRACKER_TMPL = {
  lootTitle: "settle/loot_title",
  gridAnchor: "drop_tracker/grid_anchor"
};
var DROP_TRACKER_ROI = {
  lootTitle: { x: 0, y: 20, w: 900, h: 100 },
  lootGrid: { x: 80, y: 120, w: 1120, h: 470 },
  full: { x: 0, y: 0, w: 1280, h: 720 }
};
var DROP_TRACKER_TH = {
  ui: 0.15,
  anchor: 0.08
};
function probeDropTrackerTemplates(ctx) {
  try {
    ctx.refresh();
    ctx.match(DROP_TRACKER_TMPL.lootTitle, DROP_TRACKER_TH.ui, DROP_TRACKER_ROI.lootTitle);
    ctx.match(DROP_TRACKER_TMPL.gridAnchor, DROP_TRACKER_TH.anchor, DROP_TRACKER_ROI.full);
    return null;
  } catch (e) {
    return String(e);
  }
}
function loadStats(ctx, file) {
  const raw = ctx.readData(file);
  if (!raw)
    return createEmptySettlementStats();
  try {
    return normalizeSettlementStats(JSON.parse(raw));
  } catch (_e) {
    return createEmptySettlementStats();
  }
}
function createDropTrackerGuard(opts) {
  const enabled = opts.recordStats || opts.rules.length > 0;
  const statsFile = opts.statsFile ?? SETTLEMENT_STATS_FILE;
  let lastRecordedKey = -1;
  let stopReason = null;
  let lastItems = [];
  let lastStats = null;
  let localTotals = {};
  const getState = () => ({ stopReason, lastItems, lastStats });
  if (!enabled) {
    return { guard: undefined, getState };
  }
  const guard = (ctx) => {
    if (stopReason)
      return "stop";
    if (ctx.match(DROP_TRACKER_TMPL.lootTitle, DROP_TRACKER_TH.ui, DROP_TRACKER_ROI.lootTitle) === null) {
      return "continue";
    }
    const key = opts.battleKey();
    if (lastRecordedKey === key)
      return "continue";
    ctx.match(DROP_TRACKER_TMPL.gridAnchor, DROP_TRACKER_TH.anchor, DROP_TRACKER_ROI.full);
    let rawLines = [];
    let items = [];
    let titleGone = false;
    for (let attempt = 0;attempt < 4; attempt++) {
      rawLines = ctx.ocrLines(DROP_TRACKER_ROI.lootGrid).map((l) => l.text);
      items = parseDropLines(rawLines);
      if (items.length > 0 || attempt >= 3)
        break;
      if (ctx.cancelled())
        return "continue";
      ctx.sleep(250);
      try {
        ctx.refresh();
      } catch (_e) {
        break;
      }
      if (ctx.match(DROP_TRACKER_TMPL.lootTitle, DROP_TRACKER_TH.ui, DROP_TRACKER_ROI.lootTitle) === null) {
        titleGone = true;
        break;
      }
    }
    if (items.length === 0 && titleGone) {
      ctx.log("warn", "drop_tracker: 战利品页在 OCR 完成前已离开，本场跳过统计");
      return "continue";
    }
    if (items.length === 0) {
      ctx.log("warn", `drop_tracker: 战利品页 OCR 未解析出掉落条目（raw=${rawLines.length}），本场按空掉落记录`);
    }
    lastItems = items;
    lastRecordedKey = key;
    let stats = loadStats(ctx, statsFile);
    if (opts.recordStats) {
      stats = mergeSettlementReport(stats, items, new Date().toISOString());
      ctx.writeData(statsFile, JSON.stringify(stats));
      lastStats = stats;
    }
    for (const it of items) {
      localTotals[it.name] = (localTotals[it.name] ?? 0) + it.count;
    }
    const ev = evaluateDropStop(localTotals, opts.rules);
    if (ev.stop) {
      stopReason = ev.matched.join(", ");
      ctx.log("info", `drop_tracker: 达到掉落停止规则: ${stopReason}（本场 ${items.length} 条掉落，保留现场）`);
      return "stop";
    }
    return "continue";
  };
  return { guard, getState };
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
function asEnum(v, allowed, def) {
  if (typeof v === "string" && allowed.indexOf(v) >= 0)
    return v;
  return def;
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
  back: { x: 0, y: 0, w: 300, h: 140 }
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
var FULL = { x: 0, y: 0, w: 1280, h: 720 };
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
function parseSlotId(cfg, raw) {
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
  if (!tapHit(ctx, "formation/auto_formation", FULL, FILTER_TH)) {
    abortEditSafely(ctx);
    return false;
  }
  ctx.sleep(700);
  ctx.refresh();
  tapHit(ctx, "bond_fill/equip_confirm", FULL, BTN_TH);
  ctx.sleep(900);
  ctx.refresh();
  if (!tapHit(ctx, "bond_fill/formation_confirm", FORMATION_ROI.decideBtn, BTN_TH)) {
    abortEditSafely(ctx);
    return false;
  }
  ctx.sleep(900);
  return true;
}
function cacheCurrentFormationProfile(ctx, reuseFrame = true) {
  try {
    ctx.callNative("fgo.formation-cache", JSON.stringify({ reuse_frame: reuseFrame }));
  } catch {}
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
    const slot = parseSlotId(cfg, opts?.formationId ?? "1");
    if (slot === null) {
      ctx.log("error", `formation: 无效的指定编队 ${opts?.formationId ?? ""}`);
      return false;
    }
    const ok = switchGameTeamTab(ctx, slot);
    if (ok)
      cacheCurrentFormationProfile(ctx, false);
    return ok;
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
        cacheCurrentFormationProfile(ctx, false);
        return true;
      }
    }
  }
  if (cfg) {
    const fallbackSlot = parseSlotId(cfg, opts?.formationId ?? "1");
    if (fallbackSlot !== null && switchGameTeamTab(ctx, fallbackSlot)) {
      cacheCurrentFormationProfile(ctx, false);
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
    if (ctx.match("settle/loot_title", SETTLE_TH.loot, SETTLE_ROI.lootTitle)) {
      if (tapMatch(ctx, "settle/next_step_text", SETTLE_TH.settleHint, SETTLE_ROI.nextStep) || tapMatch(ctx, "settle/next_step_text2", SETTLE_TH.settleHint, SETTLE_ROI.nextStep) || tapMatch(ctx, "settle/next_step", SETTLE_TH.nextStep, SETTLE_ROI.nextStep)) {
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

// games/fgo/flows/_shared/quest_prep.ts
var FULL2 = { x: 0, y: 0, w: 1280, h: 720 };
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
  if (onFormationConfirmPage(ctx))
    return false;
  return ctx.match("support/header_select", 0.08, SUPPORT_HEADER_ROI) !== null || ctx.match("support/header_select", 0.08, { x: 0, y: 0, w: 450, h: 120 }) !== null;
}
function isBattlePage(ctx) {
  return ctx.match("attack", 0.05, ATTACK_ROI) !== null;
}
function isApEmptyPopup(ctx) {
  return ctx.match("apempty", 0.08, FULL2) !== null;
}
function isNoFriend(ctx) {
  return ctx.match("nofriend", 0.08, FULL2) !== null;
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
function pickSupportOnce(ctx, opts) {
  const first = ctx.callNative("fgo.support-locate", JSON.stringify({
    template: opts.supportTemplate || "",
    servant_id: opts.supportServantId || 0,
    force_npc: opts.forceNpc === true,
    reuse_frame: true
  }));
  if (!first)
    return { picked: false, forcedNpc: false };
  if (first.found && typeof first.hitId === "number") {
    if (first.kind === "npc" || first.kind === "guest_npc" || first.kind === "template" || first.kind === "servant_id") {
      ctx.log("info", `quest_prep: 助战命中 ${first.kind}${first.name ? ` (${first.name})` : ""}`);
      ctx.tapHit({ id: first.hitId });
      ctx.sleep(300);
      return { picked: true, forcedNpc: first.kind === "npc" || first.kind === "guest_npc" };
    }
  }
  if (!first.has_ref)
    return { picked: false, forcedNpc: false };
  const tabs = first.preferred_tabs.length > 0 ? first.preferred_tabs : [first.active_tab ?? 0];
  let bestScore = first.found ? first.score : -1;
  let bestTab = first.active_tab;
  let bestHit = first.found ? first.hitId : undefined;
  for (let ti = 0;ti < tabs.length && !ctx.cancelled(); ti++) {
    const tab = tabs[ti];
    if (ti > 0 || tab !== first.active_tab)
      switchSupportTab(ctx, tab);
    const maxSwipes = ti <= 1 ? 1 : 0;
    for (let sw = 0;sw <= maxSwipes && !ctx.cancelled(); sw++) {
      const resp = ctx.callNative("fgo.support-locate", JSON.stringify({
        template: opts.supportTemplate || "",
        servant_id: opts.supportServantId || 0,
        force_npc: opts.forceNpc === true,
        reuse_frame: true
      }));
      if (resp && resp.found && typeof resp.hitId === "number") {
        if (resp.score >= 165 || resp.kind === "npc" || resp.kind === "guest_npc") {
          ctx.log("info", `quest_prep: 智能助战命中「${resp.name ?? resp.kind}」分=${resp.score}`);
          ctx.tapHit({ id: resp.hitId });
          ctx.sleep(300);
          return { picked: true, forcedNpc: resp.kind === "npc" || resp.kind === "guest_npc" };
        }
        if (resp.score > bestScore) {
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
    const live = ctx.callNative("fgo.support-locate", JSON.stringify({
      template: opts.supportTemplate || "",
      servant_id: opts.supportServantId || 0,
      force_npc: opts.forceNpc === true,
      reuse_frame: true
    }));
    if (live && live.found && typeof live.hitId === "number") {
      ctx.log("info", `quest_prep: 择优助战「${live.name ?? live.kind}」分=${live.score}`);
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
      const sp = pickSupportOnce(ctx, opts);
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
    max_turns: Math.max(1, opts.maxTurn ?? 40),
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

// games/fgo/flows/_shared/quest_list_select.ts
var QUEST_LIST_TEMPLATE = "map/quest_enter";
var QUEST_LIST_THRESHOLD = 0.04;
var QUEST_LIST_ROI = { x: 600, y: 88, w: 640, h: 562 };
var QUEST_LIST_VIEWPORT = QUEST_LIST_ROI;
var QUEST_ROW = {
  topOffset: 99,
  bottomOffset: 42,
  dedupeDy: 48,
  stablePx: 12
};
function questRowBounds(centerY) {
  return {
    top: centerY - QUEST_ROW.topOffset,
    bottom: centerY + QUEST_ROW.bottomOffset
  };
}
function isCompleteVisibleQuestRow(hit, viewport = QUEST_LIST_VIEWPORT) {
  const bounds = questRowBounds(hit.y);
  return bounds.top >= viewport.y && bounds.bottom <= viewport.y + viewport.h && hit.x >= viewport.x && hit.x <= viewport.x + viewport.w;
}
function pickTopmostCompleteQuestRow(hits, viewport = QUEST_LIST_VIEWPORT) {
  const complete = hits.filter((h) => isCompleteVisibleQuestRow(h, viewport));
  if (complete.length === 0)
    return null;
  complete.sort((a, b) => a.y - b.y || a.score - b.score);
  const rows = [];
  for (const h of complete) {
    const last = rows[rows.length - 1];
    if (last && Math.abs(h.y - last.y) < QUEST_ROW.dedupeDy) {
      if (h.score < last.score)
        rows[rows.length - 1] = h;
      continue;
    }
    rows.push(h);
  }
  return rows[0] ?? null;
}
function scanQuestList(ctx) {
  try {
    const hits = ctx.matchAll(QUEST_LIST_TEMPLATE, QUEST_LIST_THRESHOLD, QUEST_LIST_ROI, 16);
    if (hits.length === 0)
      return { status: "none", hit: null, total: 0 };
    if (isMainInterface(ctx))
      return { status: "none", hit: null, total: 0 };
    const top = pickTopmostCompleteQuestRow(hits);
    if (!top)
      return { status: "clipped", hit: null, total: hits.length };
    return { status: "ready", hit: top, total: hits.length };
  } catch (err) {
    return {
      status: "error",
      hit: null,
      total: 0,
      reason: err instanceof Error ? err.message : String(err)
    };
  }
}
function isOnQuestList(ctx) {
  const scan = scanQuestList(ctx);
  return scan.status === "ready" || scan.status === "clipped";
}
function selectTopmostVisibleQuest(ctx, opts) {
  const attempts = Math.max(1, Math.trunc(opts?.attempts ?? 3));
  const intervalMs = Math.max(0, Math.trunc(opts?.intervalMs ?? 120));
  let lastReady = null;
  let lastStatus = "none";
  let lastTotal = 0;
  let lastReason;
  for (let i = 0;i < attempts; i++) {
    if (ctx.cancelled())
      return { status: "cancelled", hit: null, total: lastTotal };
    try {
      ctx.refresh();
    } catch (err) {
      return {
        status: "error",
        hit: null,
        total: 0,
        reason: err instanceof Error ? err.message : String(err)
      };
    }
    const scan = scanQuestList(ctx);
    lastStatus = scan.status;
    lastTotal = scan.total;
    lastReason = scan.reason;
    if (scan.status === "none")
      return { status: "none", hit: null, total: 0 };
    if (scan.status === "error") {
      return { status: "error", hit: null, total: 0, reason: scan.reason };
    }
    if (scan.status === "ready" && scan.hit) {
      if (lastReady && Math.abs(scan.hit.y - lastReady.y) <= QUEST_ROW.stablePx && Math.abs(scan.hit.x - lastReady.x) <= QUEST_ROW.stablePx) {
        return { status: "selected", hit: scan.hit, total: scan.total };
      }
      lastReady = scan.hit;
    } else {
      lastReady = null;
    }
    if (i + 1 < attempts)
      ctx.sleep(intervalMs);
  }
  if (lastStatus === "clipped")
    return { status: "clipped", hit: null, total: lastTotal };
  if (lastStatus === "error") {
    return { status: "error", hit: null, total: 0, reason: lastReason };
  }
  return { status: "unstable", hit: null, total: lastTotal, reason: lastReason };
}

// games/fgo/flows/_shared/teapot.ts
var TEAPOT_MODES = ["skip", "use", "avoid"];
function parseTeapotMode(v) {
  return asEnum(v, TEAPOT_MODES, "skip");
}
var TEAPOT_TMPL = {
  barOn: "teapot/bar_toggle_on",
  barOff: "teapot/bar_toggle_off",
  emptyBar: "teapot/empty_auto_items",
  popupTitle: "teapot/popup_title",
  switchOn: "teapot/switch_on",
  switchOff: "teapot/switch_off",
  popupClose: "teapot/popup_close"
};
var TEAPOT_ROI = {
  autoItems: { x: 750, y: 640, w: 185, h: 77 },
  full: { x: 0, y: 0, w: 1280, h: 720 }
};
var TEAPOT_TH = {
  ui: 0.08
};
var confirmedTarget = null;
function tryMatch(ctx, name, th, roi) {
  try {
    return { ok: true, hit: ctx.match(name, th, roi) };
  } catch (_e) {
    return { ok: false, hit: null };
  }
}
function probeTeapotTemplates(ctx) {
  try {
    ctx.refresh();
  } catch (e) {
    return `refresh_failed: ${String(e)}`;
  }
  return probeTemplates(ctx);
}
function probeTemplates(ctx) {
  const checks = [
    { name: TEAPOT_TMPL.barOn, roi: TEAPOT_ROI.autoItems },
    { name: TEAPOT_TMPL.barOff, roi: TEAPOT_ROI.autoItems },
    { name: TEAPOT_TMPL.emptyBar, roi: TEAPOT_ROI.autoItems },
    { name: TEAPOT_TMPL.popupTitle, roi: TEAPOT_ROI.full },
    { name: TEAPOT_TMPL.switchOn, roi: TEAPOT_ROI.full },
    { name: TEAPOT_TMPL.switchOff, roi: TEAPOT_ROI.full },
    { name: TEAPOT_TMPL.popupClose, roi: TEAPOT_ROI.full }
  ];
  for (const c of checks) {
    const p = tryMatch(ctx, c.name, TEAPOT_TH.ui, c.roi);
    if (!p.ok)
      return `templates_pending: ${c.name}`;
  }
  return null;
}
function closePopup(ctx) {
  const close = tryMatch(ctx, TEAPOT_TMPL.popupClose, TEAPOT_TH.ui, TEAPOT_ROI.full);
  if (!close.ok || !close.hit)
    return false;
  ctx.tapHit(close.hit);
  ctx.sleep(350);
  return true;
}
function ensureTeapotForBattle(ctx, mode) {
  if (mode === "skip")
    return { ok: true, outcome: "skipped" };
  if (confirmedTarget === mode)
    return { ok: true, outcome: "already" };
  try {
    ctx.refresh();
  } catch (e) {
    return { ok: false, outcome: "failed", reason: `refresh_failed: ${String(e)}` };
  }
  const missing = probeTemplates(ctx);
  if (missing) {
    return { ok: false, outcome: "failed", reason: missing };
  }
  const barOn = ctx.match(TEAPOT_TMPL.barOn, TEAPOT_TH.ui, TEAPOT_ROI.autoItems);
  const barOff = ctx.match(TEAPOT_TMPL.barOff, TEAPOT_TH.ui, TEAPOT_ROI.autoItems);
  if (!barOn && !barOff) {
    if (ctx.match(TEAPOT_TMPL.emptyBar, TEAPOT_TH.ui, TEAPOT_ROI.autoItems)) {
      ctx.log("info", "teapot: 当前关卡无自动道具栏，跳过茶壶设置");
      return { ok: true, outcome: "empty_bar" };
    }
    return { ok: false, outcome: "failed", reason: "unknown_auto_item_bar" };
  }
  if (barOn && barOff) {
    return { ok: false, outcome: "failed", reason: "conflict_bar_on_off" };
  }
  const wantOn = mode === "use";
  const firstOn = barOn !== null;
  if (firstOn === wantOn) {
    confirmedTarget = mode;
    return { ok: true, outcome: "already" };
  }
  const barHit = firstOn ? barOn : barOff;
  if (!barHit)
    return { ok: false, outcome: "failed", reason: "bar_hit_missing" };
  ctx.tapHit(barHit);
  ctx.sleep(450);
  ctx.refresh();
  const popupTitle = ctx.match(TEAPOT_TMPL.popupTitle, TEAPOT_TH.ui, TEAPOT_ROI.full);
  if (popupTitle) {
    const swOn = tryMatch(ctx, TEAPOT_TMPL.switchOn, TEAPOT_TH.ui, TEAPOT_ROI.full);
    const swOff = tryMatch(ctx, TEAPOT_TMPL.switchOff, TEAPOT_TH.ui, TEAPOT_ROI.full);
    if (!swOn.ok || !swOff.ok) {
      closePopup(ctx);
      return { ok: false, outcome: "failed", reason: "templates_pending: teapot/switch_*" };
    }
    if (swOn.hit && swOff.hit) {
      closePopup(ctx);
      return { ok: false, outcome: "failed", reason: "conflict_switch_on_off" };
    }
    if (!swOn.hit && !swOff.hit) {
      closePopup(ctx);
      return { ok: false, outcome: "failed", reason: "teapot_switch_missing" };
    }
    const swIsOn = swOn.hit !== null;
    if (swIsOn !== wantOn) {
      const swHit = swIsOn ? swOn.hit : swOff.hit;
      if (!swHit) {
        closePopup(ctx);
        return { ok: false, outcome: "failed", reason: "switch_hit_missing" };
      }
      ctx.tapHit(swHit);
      ctx.sleep(450);
      ctx.refresh();
      const reOn = ctx.match(TEAPOT_TMPL.switchOn, TEAPOT_TH.ui, TEAPOT_ROI.full);
      const reOff = ctx.match(TEAPOT_TMPL.switchOff, TEAPOT_TH.ui, TEAPOT_ROI.full);
      if (reOn !== null === (reOff !== null) || reOn !== null !== wantOn) {
        closePopup(ctx);
        return { ok: false, outcome: "failed", reason: "switch_verify_failed" };
      }
    }
    if (!closePopup(ctx)) {
      return { ok: false, outcome: "failed", reason: "popup_close_missing" };
    }
    ctx.sleep(350);
    ctx.refresh();
  }
  const verifyOn = ctx.match(TEAPOT_TMPL.barOn, TEAPOT_TH.ui, TEAPOT_ROI.autoItems);
  const verifyOff = ctx.match(TEAPOT_TMPL.barOff, TEAPOT_TH.ui, TEAPOT_ROI.autoItems);
  if (verifyOn !== null === (verifyOff !== null)) {
    return { ok: false, outcome: "failed", reason: "bar_verify_conflict" };
  }
  const finalOn = verifyOn !== null;
  if (finalOn !== wantOn) {
    return { ok: false, outcome: "failed", reason: "bar_verify_failed" };
  }
  confirmedTarget = mode;
  return { ok: true, outcome: "changed" };
}

// games/fgo/flows/farm/flow.ts
var SUPPORT_HEADER_ROI2 = { x: 900, y: 0, w: 380, h: 95 };
var ATTACK_ROI2 = { x: 1155, y: 635, w: 55, h: 47 };
var flow = {
  run(ctx) {
    const times = Math.max(0, asInt(ctx.options.times, 1));
    const maxTurn = Math.max(1, asInt(ctx.options.max_turn, 40));
    const settleMs = Math.max(1e4, asInt(ctx.options.settle_ms, 60000));
    let applesLeft = Math.max(0, asInt(ctx.options.apples, 0));
    const appleKind = asInt(ctx.options.apple_kind, 0);
    const questTitle = asStr(ctx.options.quest_title, "");
    const strategy = asStr(ctx.options.strategy, "auto");
    const battleProfile = asStr(ctx.options.battle_profile, "fast");
    const config = asStr(ctx.options.config, "");
    const plan = asStr(ctx.options.plan, "");
    const preset = asStr(ctx.options.preset, "");
    const supportTemplate = asStr(ctx.options.support_template, "");
    const skills = asStr(ctx.options.skills, "");
    const formationMode = asStr(ctx.options.formation_mode, "smart");
    const formationId = asStr(ctx.options.formation_id, "1");
    const formationFallbackAuto = asBool(ctx.options.formation_fallback_auto, false);
    const formationFallbackBuiltin = asBool(ctx.options.formation_fallback_builtin, false);
    const teapotMode = parseTeapotMode(ctx.options.teapot);
    const bondStopMode = parseBondStopMode(ctx.options.bond_stop);
    const bondStopSlots = parseBondStopSlots(ctx.options.bond_stop_slots);
    const recordStats = asBool(ctx.options.record_stats, false);
    const dropRuleText = asStr(ctx.options.drop_stop_rules, "");
    const dropRuleParsed = parseDropStopRules(dropRuleText);
    if (dropRuleParsed.errors.length > 0) {
      ctx.fail(`flow:farm drop_stop_rules 配置错误: ${dropRuleParsed.errors.join("; ")}`);
    }
    const dropRules = dropRuleParsed.rules;
    const dropTrackingEnabled = recordStats || dropRules.length > 0;
    if (teapotMode !== "skip") {
      const missingTeapot = probeTeapotTemplates(ctx);
      if (missingTeapot) {
        ctx.fail(`flow:farm teapot=${teapotMode} 模板未就绪（teapot/* 待实机采集，fail-closed）: ${missingTeapot}`);
      }
    }
    if (bondStopMode === "slots") {
      ctx.log("warn", `flow:farm bond_stop=slots 请求号位 [${bondStopSlots.join(",")}]，编队槽位采集/结算栏位几何待实机校准`);
      ctx.fail("flow:farm bond_stop=slots 骨架尚未接入编队槽位映射与结算栏位定位；当前请使用 bond_stop=all 或 off");
    }
    if (bondStopMode !== "off") {
      const missing = probeBondStopTemplates(ctx);
      if (missing) {
        ctx.fail(`flow:farm bond_stop=${bondStopMode} 模板未就绪（bond_stop/* 待实机采集，fail-closed）: ${missing}`);
      }
    }
    if (dropTrackingEnabled) {
      const missingDrop = probeDropTrackerTemplates(ctx);
      if (missingDrop) {
        ctx.fail(`flow:farm 结算统计/掉落停模板未就绪（drop_tracker/* 待实机采集，fail-closed）: ${missingDrop}`);
      }
    }
    let done = 0;
    const beforeBattleStart = teapotMode === "skip" ? undefined : (c) => {
      const tp = ensureTeapotForBattle(c, teapotMode);
      if (!tp.ok) {
        c.log("error", `flow:farm 茶壶检查失败 outcome=${tp.outcome} reason=${tp.reason ?? "unknown"}，停机保留现场`);
        return false;
      }
      c.log("info", `flow:farm 茶壶检查通过 outcome=${tp.outcome}`);
      return true;
    };
    const bondGuard = createBondStopGuard({
      mode: bondStopMode,
      targetSettlementColumns: bondStopSlots.length > 0 ? bondStopSlots : undefined,
      hasMoreBattles: () => times === 0 || done < times,
      battleKey: () => done
    });
    const tracker = createDropTrackerGuard({
      recordStats,
      rules: dropRules,
      battleKey: () => done
    });
    const dropGuard = tracker.guard;
    const settleGuard = bondGuard && dropGuard ? (c) => bondGuard(c) === "stop" ? "stop" : dropGuard(c) : bondGuard ?? dropGuard;
    ctx.log("info", `flow:farm 启动 times=${times} strategy=${strategy} profile=${battleProfile} apples=${applesLeft} teapot=${teapotMode} bond_stop=${bondStopMode} record_stats=${recordStats} drop_rules=${dropRules.map((r) => `${r.name}>=${r.minCount}`).join(",") || "(none)"}`);
    const enterTopVisibleQuestIfOnList = () => {
      const sel = selectTopmostVisibleQuest(ctx);
      if (sel.status === "selected") {
        ctx.log("info", `flow:farm 关卡列表选最上方完整可见关卡 @y=${sel.hit.y} (hits=${sel.total})，不滑动列表`);
        ctx.tapHit(sel.hit);
        ctx.sleep(1500);
        return;
      }
      if (sel.status === "cancelled")
        return;
      if (sel.status === "clipped" || sel.status === "unstable") {
        ctx.fail(`flow:farm 关卡列表无完整可见行或布局未稳定 (status=${sel.status}, hits=${sel.total})，停机保留现场（不滑动列表）`);
      }
      if (sel.status === "error") {
        ctx.log("warn", `flow:farm 关卡列表选关识别不可用: ${sel.reason ?? "unknown"}（继续按当前界面试探，缺模板会 fail-closed）`);
      }
    };
    while (!ctx.cancelled() && (times === 0 || done < times)) {
      enterTopVisibleQuestIfOnList();
      if (ctx.cancelled())
        break;
      const br = runQuestBattleTS(ctx, {
        questTitle,
        strategy,
        battleProfile,
        maxTurn,
        config,
        plan,
        preset,
        supportTemplate,
        skills,
        apples: applesLeft,
        appleKind,
        formationMode,
        formationId,
        formationFallbackAuto,
        formationFallbackBuiltin,
        beforeBattleStart
      });
      applesLeft = br.applesLeft;
      if (br.outcome === "ap_empty") {
        ctx.log("info", `flow:farm AP 不足且无可用苹果，完成 ${done} 场后结束`);
        break;
      }
      if (br.outcome === "cancelled")
        break;
      if (br.outcome !== "won") {
        ctx.fail(`flow:farm 第 ${done + 1} 场战前准备/战斗未完成: ${br.outcome}`);
      }
      done++;
      const settleRes = advanceSettlement(ctx, {
        timeoutMs: settleMs,
        doneLabel: "主界面/关卡界面/助战界面",
        isDonePage: (c) => isMainInterface(c) || isOnQuestList(c) || c.match("support/header_select", 0.08, SUPPORT_HEADER_ROI2) !== null,
        isNonSettlePage: (c) => isMainInterface(c) || c.match("support/header_select", 0.08, SUPPORT_HEADER_ROI2) !== null || c.match("attack", 0.05, ATTACK_ROI2) !== null,
        beforeAdvance: settleGuard
      });
      if (settleRes === "stopped") {
        const dropStop = tracker.getState().stopReason;
        if (dropStop) {
          ctx.log("info", `flow:farm 掉落计数停触发（${dropStop}），已完成 ${done} 场后停止并保留现场`);
        } else {
          ctx.log("info", `flow:farm 满羁绊停触发，已完成 ${done} 场后停止并保留现场`);
        }
        break;
      }
      ctx.log("info", `flow:farm 已完成 ${done}${times > 0 ? `/${times}` : ""} 场`);
    }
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
