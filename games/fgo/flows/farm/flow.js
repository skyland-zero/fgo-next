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
  lootGrid: { x: 80, y: 120, w: 1120, h: 470 }
};
var DROP_TRACKER_TH = {
  ui: 0.15,
  anchor: 0.08
};
function probeDropTrackerTemplates(ctx) {
  try {
    ctx.refresh();
    ctx.match(DROP_TRACKER_TMPL.lootTitle, DROP_TRACKER_TH.ui, DROP_TRACKER_ROI.lootTitle);
    ctx.match(DROP_TRACKER_TMPL.gridAnchor, DROP_TRACKER_TH.anchor, DROP_TRACKER_ROI.lootGrid);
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
    ctx.match(DROP_TRACKER_TMPL.gridAnchor, DROP_TRACKER_TH.anchor, DROP_TRACKER_ROI.lootGrid);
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

// games/fgo/flows/_shared/data/places_data.ts
var PLACES = [{ k: "list", p: "0" }, { k: "list", p: "1" }, { k: "list", p: "2" }, { k: "list", p: "4" }, { k: "list", p: "5" }, { k: "list", p: "0-0" }, { k: "list", p: "1-0" }, { k: "list", p: "1-1" }, { k: "list", p: "1-2" }, { k: "list", p: "1-3" }, { k: "list", p: "1-4" }, { k: "list", p: "1-5" }, { k: "list", p: "1-6" }, { k: "list", p: "1-7" }, { k: "list", p: "2-0" }, { k: "list", p: "2-1" }, { k: "list", p: "2-2" }, { k: "list", p: "2-3" }, { k: "list", p: "3-0" }, { k: "list", p: "3-1" }, { k: "list", p: "3-2" }, { k: "list", p: "3-3" }, { k: "list", p: "3-4" }, { k: "list", p: "3-5" }, { k: "list", p: "3-6" }, { k: "list", p: "3-7" }, { k: "list", p: "4-0" }, { k: "list", p: "4-1" }, { k: "ordael", p: "5-1", x: 1103, y: 183 }, { k: "map", p: "1-0-0", x: 770, y: 415 }, { k: "map", p: "1-0-1", x: 898, y: 910 }, { k: "map", p: "1-0-2", x: 1397, y: 635 }, { k: "map", p: "1-0-3", x: 1483, y: 318 }, { k: "map", p: "1-0-4", x: 1941, y: 869 }, { k: "map", p: "1-0-5", x: 582, y: 748 }, { k: "map", p: "1-0-6", x: 374, y: 1006 }, { k: "map", p: "1-0-7", x: 382, y: 552 }, { k: "map", p: "1-1-0", x: 1689, y: 385 }, { k: "map", p: "1-1-1", x: 1536, y: 314 }, { k: "map", p: "1-1-2", x: 1227, y: 557 }, { k: "map", p: "1-1-3", x: 1576, y: 634 }, { k: "map", p: "1-1-4", x: 1554, y: 883 }, { k: "map", p: "1-1-5", x: 1030, y: 780 }, { k: "map", p: "1-1-6", x: 864, y: 424 }, { k: "map", p: "1-1-7", x: 1030, y: 212 }, { k: "map", p: "1-1-8", x: 1754, y: 1086 }, { k: "map", p: "1-1-9", x: 504, y: 933 }, { k: "map", p: "1-2-0", x: 1696, y: 888 }, { k: "map", p: "1-2-1", x: 1408, y: 843 }, { k: "map", p: "1-2-2", x: 1268, y: 680 }, { k: "map", p: "1-2-3", x: 1067, y: 557 }, { k: "map", p: "1-2-4", x: 793, y: 676 }, { k: "map", p: "1-2-5", x: 721, y: 381 }, { k: "map", p: "1-2-6", x: 941, y: 923 }, { k: "map", p: "1-2-7", x: 430, y: 923 }, { k: "map", p: "1-2-8", x: 1538, y: 1121 }, { k: "map", p: "1-2-9", x: 534, y: 208 }, { k: "map", p: "1-2-10", x: 1341, y: 273 }, { k: "map", p: "1-3-0", x: 1301, y: 1101 }, { k: "map", p: "1-3-1", x: 1634, y: 1054 }, { k: "map", p: "1-3-2", x: 1958, y: 747 }, { k: "map", p: "1-3-3", x: 1523, y: 311 }, { k: "map", p: "1-3-4", x: 978, y: 328 }, { k: "map", p: "1-3-5", x: 586, y: 211 }, { k: "map", p: "1-3-6", x: 820, y: 714 }, { k: "map", p: "1-3-7", x: 290, y: 911 }, { k: "map", p: "1-3-8", x: 1944, y: 277 }, { k: "map", p: "1-3-9", x: 247, y: 418 }, { k: "map", p: "1-3-10", x: 798, y: 1173 }, { k: "map", p: "1-4-0", x: 1858, y: 247 }, { k: "map", p: "1-4-1", x: 1990, y: 546 }, { k: "map", p: "1-4-2", x: 1504, y: 593 }, { k: "map", p: "1-4-3", x: 703, y: 630 }, { k: "map", p: "1-4-4", x: 680, y: 1066 }, { k: "map", p: "1-4-5", x: 660, y: 268 }, { k: "map", p: "1-4-6", x: 1387, y: 274 }, { k: "map", p: "1-4-7", x: 1553, y: 1017 }, { k: "map", p: "1-4-8", x: 201, y: 766 }, { k: "map", p: "1-5-0", x: 960, y: 380 }, { k: "map", p: "1-5-1", x: 760, y: 451 }, { k: "map", p: "1-5-2", x: 910, y: 633 }, { k: "map", p: "1-5-3", x: 797, y: 970 }, { k: "map", p: "1-5-4", x: 1044, y: 950 }, { k: "map", p: "1-5-5", x: 1223, y: 984 }, { k: "map", p: "1-5-6", x: 1413, y: 1046 }, { k: "map", p: "1-5-7", x: 208, y: 727 }, { k: "map", p: "1-5-8", x: 1366, y: 503 }, { k: "map", p: "1-5-9", x: 1146, y: 570 }, { k: "map", p: "1-5-10", x: 1647, y: 1014 }, { k: "map", p: "1-5-11", x: 1883, y: 874 }, { k: "map", p: "1-5-12", x: 2031, y: 658 }, { k: "map", p: "1-5-13", x: 1623, y: 540 }, { k: "map", p: "1-6-0", x: 733, y: 988 }, { k: "map", p: "1-6-1", x: 996, y: 886 }, { k: "map", p: "1-6-2", x: 1340, y: 710 }, { k: "map", p: "1-6-3", x: 1254, y: 331 }, { k: "map", p: "1-6-4", x: 1008, y: 604 }, { k: "map", p: "1-6-5", x: 1093, y: 191 }, { k: "map", p: "1-6-6", x: 763, y: 326 }, { k: "map", p: "1-6-7", x: 397, y: 753 }, { k: "map", p: "1-6-8", x: 414, y: 498 }, { k: "map", p: "1-6-9", x: 458, y: 1070 }, { k: "map", p: "1-6-10", x: 1724, y: 776 }, { k: "map", p: "1-6-11", x: 1591, y: 891 }, { k: "map", p: "1-6-12", x: 1740, y: 980 }, { k: "map", p: "1-6-13", x: 1740, y: 474 }, { k: "map", p: "1-7-0", x: 652, y: 653 }, { k: "map", p: "1-7-1", x: 447, y: 545 }, { k: "map", p: "1-7-2", x: 263, y: 456 }, { k: "map", p: "1-7-3", x: 660, y: 961 }, { k: "map", p: "1-7-4", x: 1184, y: 1030 }, { k: "map", p: "1-7-5", x: 1334, y: 1253 }, { k: "map", p: "1-7-6", x: 1418, y: 1456 }, { k: "map", p: "1-7-7", x: 1675, y: 1107 }, { k: "map", p: "1-7-8", x: 1240, y: 581 }, { k: "map", p: "1-7-9", x: 1392, y: 518 }, { k: "map", p: "1-7-10", x: 989, y: 608 }, { k: "map", p: "1-7-11", x: 860, y: 530 }, { k: "map", p: "1-7-12", x: 1678, y: 256 }, { k: "map", p: "1-7-13", x: 400, y: 239 }, { k: "map", p: "2-0-0", x: 430, y: 1303 }, { k: "map", p: "2-0-1", x: 695, y: 1028 }, { k: "map", p: "2-0-2", x: 1274, y: 991 }, { k: "map", p: "2-0-3", x: 1989, y: 1169 }, { k: "map", p: "2-0-4", x: 1787, y: 715 }, { k: "map", p: "2-0-5", x: 632, y: 743 }, { k: "map", p: "2-0-6", x: 314, y: 966 }, { k: "map", p: "2-0-7", x: 527, y: 134 }, { k: "map", p: "2-0-8", x: 2160, y: 1386 }, { k: "map", p: "2-0-9", x: 2209, y: 1032 }, { k: "map", p: "2-1-0", x: 1384, y: 1212 }, { k: "map", p: "2-1-1", x: 1359, y: 1398 }, { k: "map", p: "2-1-2", x: 1234, y: 1546 }, { k: "map", p: "2-1-3", x: 1555, y: 2039 }, { k: "map", p: "2-1-4", x: 1868, y: 1308 }, { k: "map", p: "2-1-5", x: 1320, y: 887 }, { k: "map", p: "2-1-6", x: 1082, y: 648 }, { k: "map", p: "2-1-7", x: 753, y: 1789 }, { k: "map", p: "2-1-8", x: 970, y: 1402 }, { k: "map", p: "2-1-9", x: 2009, y: 1608 }, { k: "map", p: "2-1-10", x: 347, y: 1281 }, { k: "map", p: "2-1-11", x: 672, y: 944 }, { k: "map", p: "2-2-0", x: 1146, y: 791 }, { k: "map", p: "2-2-1", x: 1075, y: 549 }, { k: "map", p: "2-2-2", x: 1369, y: 443 }, { k: "map", p: "2-2-3", x: 1746, y: 1237 }, { k: "map", p: "2-2-4", x: 1330, y: 1355 }, { k: "map", p: "2-2-5", x: 1895, y: 1072 }, { k: "map", p: "2-2-6", x: 1215, y: 237 }, { k: "map", p: "2-2-7", x: 397, y: 742 }, { k: "map", p: "2-3-0", x: 880, y: 1345 }, { k: "map", p: "2-3-1", x: 544, y: 1258 }, { k: "map", p: "2-3-2", x: 1201, y: 657 }, { k: "map", p: "2-3-3", x: 1538, y: 637 }, { k: "map", p: "2-3-4", x: 2029, y: 206 }, { k: "map", p: "2-3-5", x: 769, y: 257 }, { k: "map", p: "2-3-6", x: 1767, y: 385 }, { k: "map", p: "2-3-7", x: 460, y: 528 }, { k: "map", p: "2-3-8", x: 1275, y: 1342 }, { k: "map", p: "2-3-9", x: 1018, y: 962 }, { k: "map", p: "2-3-10", x: 443, y: 1023 }, { k: "map", p: "3-0-0", x: 254, y: 1216 }, { k: "map", p: "3-0-1", x: 414, y: 947 }, { k: "map", p: "3-0-2", x: 283, y: 696 }, { k: "map", p: "3-0-3", x: 610, y: 435 }, { k: "map", p: "3-0-4", x: 884, y: 481 }, { k: "map", p: "3-0-5", x: 1070, y: 598 }, { k: "map", p: "3-0-6", x: 946, y: 769 }, { k: "map", p: "3-0-7", x: 806, y: 1041 }, { k: "map", p: "3-0-8", x: 1646, y: 1172 }, { k: "map", p: "3-0-9", x: 1157, y: 1295 }, { k: "map", p: "3-0-10", x: 1014, y: 299 }, { k: "map", p: "3-0-11", x: 1643, y: 549 }, { k: "map", p: "3-0-12", x: 1643, y: 367 }, { k: "map", p: "3-0-13", x: 2052, y: 1064 }, { k: "map", p: "3-1-0", x: 1944, y: 1329 }, { k: "map", p: "3-1-1", x: 1627, y: 1355 }, { k: "map", p: "3-1-2", x: 1749, y: 995 }, { k: "map", p: "3-1-3", x: 1389, y: 1161 }, { k: "map", p: "3-1-4", x: 1283, y: 909 }, { k: "map", p: "3-1-5", x: 898, y: 964 }, { k: "map", p: "3-1-6", x: 484, y: 889 }, { k: "map", p: "3-1-7", x: 535, y: 252 }, { k: "map", p: "3-1-8", x: 932, y: 1252 }, { k: "map", p: "3-1-9", x: 1490, y: 556 }, { k: "map", p: "3-1-10", x: 829, y: 529 }, { k: "map", p: "3-2-0", x: 1572, y: 1086 }, { k: "map", p: "3-2-1", x: 1386, y: 1284 }, { k: "map", p: "3-2-2", x: 1114, y: 1229 }, { k: "map", p: "3-2-3", x: 1838, y: 1135 }, { k: "map", p: "3-2-4", x: 1452, y: 929 }, { k: "map", p: "3-2-5", x: 1280, y: 795 }, { k: "map", p: "3-2-6", x: 863, y: 1079 }, { k: "map", p: "3-2-7", x: 589, y: 913 }, { k: "map", p: "3-2-8", x: 564, y: 649 }, { k: "map", p: "3-2-9", x: 847, y: 336 }, { k: "map", p: "3-2-10", x: 1632, y: 552 }, { k: "map", p: "3-3-0", x: 749, y: 472 }, { k: "map", p: "3-3-1", x: 1070, y: 759 }, { k: "map", p: "3-3-2", x: 1320, y: 686 }, { k: "map", p: "3-3-3", x: 1424, y: 332 }, { k: "map", p: "3-3-4", x: 752, y: 775 }, { k: "map", p: "3-3-5", x: 1192, y: 964 }, { k: "map", p: "3-3-6", x: 489, y: 1204 }, { k: "map", p: "3-3-7", x: 1187, y: 1332 }, { k: "map", p: "3-3-8", x: 2020, y: 842 }, { k: "map", p: "3-3-9", x: 1677, y: 689 }, { k: "map", p: "3-4-0", x: 2123, y: 936 }, { k: "map", p: "3-4-1", x: 1827, y: 844 }, { k: "map", p: "3-4-2", x: 1500, y: 396 }, { k: "map", p: "3-4-3", x: 895, y: 286 }, { k: "map", p: "3-4-4", x: 658, y: 492 }, { k: "map", p: "3-4-5", x: 394, y: 430 }, { k: "map", p: "3-4-6", x: 643, y: 1282 }, { k: "map", p: "3-4-7", x: 1203, y: 1050 }, { k: "map", p: "3-4-8", x: 809, y: 822 }, { k: "map", p: "3-5-0", x: 412, y: 830 }, { k: "map", p: "3-5-1", x: 786, y: 961 }, { k: "map", p: "3-5-2", x: 1052, y: 1158 }, { k: "map", p: "3-5-3", x: 1724, y: 1132 }, { k: "map", p: "3-5-4", x: 1204, y: 1084 }, { k: "map", p: "3-5-5", x: 1204, y: 1215 }, { k: "map", p: "3-5-6", x: 1206, y: 1352 }, { k: "map", p: "3-5-7", x: 1204, y: 806 }, { k: "map", p: "3-5-8", x: 1206, y: 622 }, { k: "map", p: "3-5-9", x: 1207, y: 450 }, { k: "map", p: "3-5-10", x: 2024, y: 982 }, { k: "map", p: "4-0-0", x: 492, y: 966 }, { k: "map", p: "4-0-1", x: 817, y: 970 }, { k: "map", p: "4-0-2", x: 1083, y: 904 }, { k: "map", p: "4-0-3", x: 1884, y: 341 }, { k: "map", p: "4-0-4", x: 1200, y: 496 }, { k: "map", p: "4-0-5", x: 1198, y: 350 }, { k: "map", p: "4-0-6", x: 1201, y: 698 }, { k: "map", p: "4-0-7", x: 1470, y: 1142 }, { k: "map", p: "4-0-8", x: 1395, y: 552 }, { k: "map", p: "4-0-9", x: 1435, y: 341 }, { k: "map", p: "4-0-10", x: 2087, y: 789 }, { k: "map", p: "4-0-11", x: 447, y: 242 }, { k: "map", p: "4-0-12", x: 740, y: 556 }, { k: "map", p: "3-6-0", x: 444, y: 1341 }, { k: "map", p: "3-6-1", x: 684, y: 1342 }, { k: "map", p: "3-6-2", x: 1341, y: 1104 }, { k: "map", p: "3-6-3", x: 1149, y: 866 }, { k: "map", p: "3-6-4", x: 1770, y: 962 }, { k: "map", p: "3-6-5", x: 2120, y: 919 }, { k: "map", p: "3-6-6", x: 1409, y: 787 }, { k: "map", p: "3-6-7", x: 1883, y: 1139 }, { k: "map", p: "3-6-8", x: 1095, y: 649 }, { k: "map", p: "3-6-9", x: 1043, y: 361 }, { k: "map", p: "3-6-10", x: 1055, y: 246 }, { k: "map", p: "3-6-11", x: 1197, y: 172 }, { k: "map", p: "3-6-12", x: 1234, y: 318 }, { k: "map", p: "3-6-13", x: 1757, y: 775 }, { k: "map", p: "3-6-14", x: 1540, y: 1002 }, { k: "map", p: "3-6-15", x: 2234, y: 1184 }, { k: "map", p: "4-1-0", x: 1474, y: 864 }, { k: "map", p: "4-1-1", x: 1760, y: 762 }, { k: "map", p: "4-1-2", x: 1226, y: 1033 }, { k: "map", p: "4-1-3", x: 778, y: 702 }, { k: "map", p: "4-1-4", x: 886, y: 1198 }, { k: "map", p: "4-1-5", x: 374, y: 1227 }, { k: "map", p: "4-1-6", x: 894, y: 919 }, { k: "map", p: "4-1-7", x: 1375, y: 678 }, { k: "map", p: "4-1-8", x: 1683, y: 1198 }, { k: "map", p: "4-1-9", x: 1272, y: 1289 }, { k: "map", p: "4-1-10", x: 2086, y: 1307 }, { k: "map", p: "4-1-11", x: 1178, y: 433 }, { k: "map", p: "4-1-12", x: 1192, y: 272 }, { k: "map", p: "4-1-13", x: 1170, y: 815 }, { k: "map", p: "4-1-14", x: 197, y: 949 }, { k: "map", p: "4-1-15", x: 581, y: 301 }, { k: "mictlan", p: "3-7-0", x: 822, y: 507 }, { k: "mictlan", p: "3-7-1", x: 743, y: 375 }, { k: "mictlan", p: "3-7-2", x: 665, y: 494, f: 1 }, { k: "mictlan", p: "3-7-3", x: 566, y: 356, f: 1 }, { k: "mictlan", p: "3-7-10", x: 923, y: 376, f: 2 }, { k: "mictlan", p: "3-7-5", x: 638, y: 360, f: 2 }, { k: "mictlan", p: "3-7-4", x: 572, y: 293, f: 2 }, { k: "mictlan", p: "3-7-6", x: 517, y: 461, f: 3 }, { k: "mictlan", p: "3-7-7", x: 638, y: 350, f: 3 }, { k: "mictlan", p: "3-7-8", x: 823, y: 360, f: 4 }, { k: "mictlan", p: "3-7-9", x: 494, y: 302, f: 4 }, { k: "mictlan", p: "3-7-11", x: 638, y: 323, f: 5 }, { k: "mictlan", p: "3-7-15", x: 896, y: 371, f: 6 }, { k: "mictlan", p: "3-7-12", x: 638, y: 460, f: 7 }, { k: "mictlan", p: "3-7-13", x: 638, y: 342, f: 7 }, { k: "mictlan", p: "3-7-14", x: 638, y: 360, f: 8 }, { k: "ordael", p: "5-0-0", x: 652, y: 188, l: 1 }, { k: "ordael", p: "5-0-1", x: 596, y: 222, l: 1 }, { k: "ordael", p: "5-0-2", x: 918, y: 342, l: 2 }, { k: "ordael", p: "5-0-3", x: 378, y: 264 }, { k: "ordael", p: "5-0-4", x: 732, y: 620, l: 2 }, { k: "ordael", p: "5-0-5", x: 566, y: 165, l: 1 }, { k: "ordael", p: "5-0-6", x: 437, y: 473 }, { k: "ordael", p: "5-0-7", x: 905, y: 238, l: 1 }, { k: "ordael", p: "5-0-8", x: 401, y: 338 }, { k: "ordael", p: "5-0-9", x: 604, y: 640, l: 1 }, { k: "ordael", p: "5-0-10", x: 873, y: 357, l: 1 }, { k: "ordael", p: "5-0-11" }, { k: "ordael", p: "5-0-12", x: 475, y: 332 }, { k: "ordael", p: "5-0-13", x: 670, y: 627, l: 2, m: [0, 1, 0, 0] }, { k: "ordael", p: "5-0-14", x: 838, y: 467 }, { k: "map", p: "5-1-0", x: 805, y: 1684 }, { k: "map", p: "5-1-1", x: 1222, y: 1723 }, { k: "map", p: "5-1-2", x: 1197, y: 1321 }, { k: "map", p: "5-1-3", x: 980, y: 1046 }, { k: "map", p: "5-1-4", x: 1010, y: 1238 }, { k: "map", p: "5-1-5", x: 1391, y: 1055 }, { k: "map", p: "5-1-6", x: 824, y: 930 }, { k: "map", p: "5-1-7", x: 1830, y: 1355 }, { k: "map", p: "5-1-8", x: 1654, y: 1176 }, { k: "map", p: "5-1-9", x: 562, y: 1373 }, { k: "map", p: "5-1-10", x: 793, y: 1121 }];
var PLACE_INDEX = new Map(PLACES.map((e) => [e.k + ":" + e.p, e]));
function findPlace(kind, path) {
  return PLACE_INDEX.get(kind + ":" + path) ?? null;
}

// games/fgo/flows/_shared/nav_data.ts
var WF_UNRELEASED_CN = 1 << 0;
var WF_HAS_2D_MAP = 1 << 1;
var WF_BLANK_EARTH = 1 << 2;
var WF_HAS_FREE_QUEST = 1 << 3;
var WF_IS_EVENT = 1 << 4;
var WF_MAIN_SCENARIO = 1 << 5;
var SF_BLANK_EARTH = 1 << 0;
var SF_GEO_DEG1000 = 1 << 1;
var SF_DUP_NAME_ON_MAP = 1 << 2;
var QF_RAID = 1 << 0;
var QF_NO_CONTINUE = 1 << 1;
var QF_HIGH_DIFF = 1 << 2;
var QF_GRAND = 1 << 3;
var warCache = new Map;
var questCache = new Map;
function callNavQuery(ctx, args) {
  try {
    const raw = ctx.callNative("fgo.nav-query", JSON.stringify(args));
    if (!raw || typeof raw !== "object")
      return null;
    return raw;
  } catch (err) {
    ctx.log("warn", `nav_data: fgo.nav-query 失败: ${err instanceof Error ? err.message : String(err)}`);
    return null;
  }
}
function getNavWar(ctx, warId, opts) {
  const key = `${warId}:${opts?.mapId ?? ""}:${opts?.includeQuests ? 1 : 0}:${opts?.includeRoads ? 1 : 0}:${opts?.offset ?? 0}:${opts?.limit ?? 160}`;
  const cached = warCache.get(key);
  if (cached)
    return cached;
  const res = callNavQuery(ctx, {
    op: "war",
    warId,
    mapId: opts?.mapId,
    includeQuests: opts?.includeQuests === true,
    includeRoads: opts?.includeRoads === true,
    offset: opts?.offset ?? 0,
    limit: opts?.limit ?? 160
  });
  if (!res)
    return null;
  const typed = res;
  if (typed.found)
    warCache.set(key, typed);
  return typed;
}
function getAllWarSpots(ctx, warId, mapId) {
  const spots = [];
  let war;
  let maps = [];
  let offset = 0;
  for (let page = 0;page < 16; page++) {
    const res = getNavWar(ctx, warId, { mapId, includeQuests: false, offset, limit: 160 });
    if (!res || !res.found || !res.war)
      return null;
    war = res.war;
    maps = res.maps ?? [];
    const batch = res.spots ?? [];
    if (batch.length === 0)
      break;
    for (const s of batch)
      spots.push(s);
    if (!res.truncated)
      break;
    offset += batch.length;
  }
  return war ? { war, maps, spots } : null;
}
function findNavSpotsByName(ctx, warId, name, mapId, includeQuests = true) {
  const res = callNavQuery(ctx, { op: "find_spots", warId, name: name.trim(), mapId, includeQuests });
  if (!res || res.found !== true || !Array.isArray(res.spots))
    return [];
  return res.spots;
}
function getNavQuest(ctx, questId) {
  const cached = questCache.get(questId);
  if (cached)
    return cached;
  const res = callNavQuery(ctx, { op: "quest", questId });
  if (!res)
    return null;
  const typed = res;
  if (typed.found)
    questCache.set(questId, typed);
  return typed;
}
function getSpotDisplayNames(spot) {
  const out = [];
  if (spot.name)
    out.push(spot.name);
  for (const al of spot.aliases) {
    if (al && !out.includes(al))
      out.push(al);
  }
  return out;
}
function normalizeSpotLabel(raw) {
  return raw.replace(/\s+/g, "").replace(/[！-～]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65248)).replace(/[－—–‐‑]/g, "-").toUpperCase();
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
function getScrollbarThumbPos(ctx, opts) {
  const o = resolve(opts);
  const top = ctx.match(FGO_SCROLLBAR_TOP_TEMPLATE, o.threshold, o.trackRoi);
  const bottom = ctx.match(FGO_SCROLLBAR_BOTTOM_TEMPLATE, o.threshold, o.trackRoi);
  if (!top && !bottom)
    return null;
  const x = top ? top.x : bottom.x;
  const centerY = top && bottom && bottom.y >= top.y ? (top.y + bottom.y) / 2 : top ? top.y : bottom.y;
  const trackTop = o.topTipRoi.y;
  const trackBottom = o.bottomTipRoi.y + o.bottomTipRoi.h;
  const span = Math.max(1, trackBottom - trackTop);
  const ratio = Math.max(0, Math.min(1, (centerY - trackTop) / span));
  return { x, centerY, ratio };
}
function jumpScrollbarToRatio(ctx, ratio, opts) {
  const o = resolve(opts);
  const trackTop = o.topTipRoi.y;
  const trackBottom = o.bottomTipRoi.y + o.bottomTipRoi.h;
  const clamped = Math.max(0, Math.min(1, ratio));
  const rawY = trackTop + clamped * Math.max(1, trackBottom - trackTop);
  const targetY = Math.round(Math.max(trackTop + 10, Math.min(trackBottom - 10, rawY)));
  let moved = false;
  for (let i = 0;i < 2; i++) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    if (o.shouldContinue && !o.shouldContinue())
      return false;
    const cur = getScrollbarThumbPos(ctx, o);
    if (!cur)
      return moved;
    if (Math.abs(cur.centerY - targetY) <= 28)
      return true;
    ctx.swipe(cur.x / 1280, cur.centerY / 720, cur.x / 1280, targetY / 720, o.swipeMs, o.holdMs);
    moved = true;
    ctx.sleep(o.settleMs);
  }
  ctx.refresh();
  return moved;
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

// games/fgo/flows/_shared/special_nav.ts
var ATLAS_MAP_BINDINGS = {
  100: { atlasKey: "1-0", mapId: 100, sx: 1.2504, ox: -77.7, sy: 1.2378, oy: -81.8 },
  101: { atlasKey: "1-1", mapId: 101, sx: 1.2452, ox: -75.1, sy: 1.2375, oy: -84 },
  102: { atlasKey: "1-2", mapId: 102, sx: 1.2471, ox: -77.1, sy: 1.2421, oy: -82.9 },
  103: { atlasKey: "1-3", mapId: 103, sx: 1.2515, ox: -83.8, sy: 1.2443, oy: -87.6 },
  104: { atlasKey: "1-4", mapId: 104, sx: 1.2491, ox: -77.9, sy: 1.2477, oy: -105.1 },
  105: { atlasKey: "1-5", mapId: 105, sx: 1.2525, ox: -82.1, sy: 1.2566, oy: -95.8 },
  106: { atlasKey: "1-6", mapId: 106, sx: 1.2491, ox: -79, sy: 1.2438, oy: -84.6 },
  107: { atlasKey: "1-7", mapId: 107, sx: 1.2519, ox: -80.3, sy: 1.2569, oy: -92.1 },
  201: { atlasKey: "2-0", mapId: 201, sx: 1.2525, ox: -82.2, sy: 1.2726, oy: -115.4 },
  202: { atlasKey: "2-1", mapId: 20201, sx: 1.2493, ox: -78.8, sy: 1.2518, oy: -90.3 },
  203: { atlasKey: "2-2", mapId: 20301, sx: 1.2495, ox: -78.3, sy: 1.2423, oy: -81.3 },
  204: { atlasKey: "2-3", mapId: 20401, sx: 1.2506, ox: -79, sy: 1.2496, oy: -84.9 },
  301: { atlasKey: "3-0", mapId: 301, sx: 1.2498, ox: -79.1, sy: 1.2569, oy: -89 },
  302: { atlasKey: "3-1", mapId: 30201, sx: 1.252, ox: -81.7, sy: 1.2675, oy: -100.1 },
  303: { atlasKey: "3-2", mapId: 30301, sx: 1.2471, ox: -75.9, sy: 1.2601, oy: -90.1 },
  304: { atlasKey: "3-3", mapId: 30401, sx: 1.2525, ox: -82.5, sy: 1.2447, oy: -78.4 },
  305: { atlasKey: "3-4", mapId: 30501, sx: 1.2528, ox: -82.1, sy: 1.2596, oy: -109.2 },
  306: { atlasKey: "3-5", mapId: 30601, sx: 1.2497, ox: -79, sy: 1.2435, oy: -85.7 },
  307: { atlasKey: "4-0", mapId: 30702, sx: 1.2512, ox: -81.1, sy: 1.2564, oy: -87 },
  308: { atlasKey: "3-6", mapId: 30801, sx: 1.2505, ox: -80.8, sy: 1.2532, oy: -86.5 },
  310: { atlasKey: "4-1", mapId: 31001, sx: 1.2523, ox: -81.6, sy: 1.2556, oy: -90.9 },
  402: { atlasKey: "5-1", mapId: 402, sx: 1.2482, ox: -77.3, sy: 1.2622, oy: -148 }
};
var ATLAS_KEY_TO_WAR_ID = {
  ...Object.fromEntries(Object.entries(ATLAS_MAP_BINDINGS).map(([wid, b]) => [b.atlasKey, Number(wid)])),
  "3-7": 311,
  "5": 401
};
var CHAPTER_ENTRANCE_KEYS = {
  311: "3-7",
  401: "5"
};
var DEFAULT_ATLAS_TO_SCREEN_SCALE = 1.25;
var MICTLAN_ELEVATOR = {
  rightBarMinX: 1088,
  tapX: 1215,
  tapY(layer) {
    return 560 - 54 * (layer - 1);
  }
};
var MICTLAN_SPOT_LAYERS = {
  31102: { layer: 1 },
  31104: { layer: 1 },
  31105: { layer: 1 },
  31106: { layer: 2 },
  31108: { layer: 3 },
  31109: { layer: 3, x: 638, y: 360 },
  31111: { layer: 3 },
  31115: { layer: 3, x: 923, y: 376 },
  31112: { layer: 4 },
  31116: { layer: 5 },
  31114: { layer: 5 },
  31169: { layer: 5 },
  31117: { layer: 6 },
  31119: { layer: 7 },
  31124: { layer: 8 },
  31125: { layer: 9 }
};
var ORDEAL_SPOT_OVERRIDES = {};
var SPECIAL_WAR_MODES = {
  311: "mictlan",
  401: "ordeal",
  9088: "list_only",
  9136: "list_only",
  9145: "list_only",
  8354: "list",
  9999: "list",
  8395: "list",
  8396: "list",
  8398: "list",
  8399: "list",
  8401: "list",
  8402: "list",
  8403: "list",
  8404: "list",
  8405: "list",
  8406: "list",
  8407: "list"
};
function resolveWarNavMode(warId, parentWarId, has2dMap) {
  const override = SPECIAL_WAR_MODES[warId];
  if (override)
    return override;
  if (warId >= 8395 && warId <= 8407)
    return "list";
  if (has2dMap === false && parentWarId === 0)
    return "list";
  return "map";
}
function atlasToPlaceCoord(binding, atlasX, atlasY) {
  return {
    x: binding.sx * atlasX + binding.ox,
    y: binding.sy * atlasY + binding.oy
  };
}

// games/fgo/flows/_shared/map_nav.ts
var NAV_ROI = {
  chapterSearch: { x: 640, y: 90, w: 590, h: 510 },
  chapterFallback: { x: 1000, y: 100, w: 280, h: 360 },
  manageRoom: { x: 0, y: 0, w: 200, h: 90 },
  nodeSearch: { x: 0, y: 80, w: 1000, h: 620 },
  enterBtn: { x: 850, y: 120, w: 420, h: 180 },
  questFreeCol: { x: 1075, y: 115, w: 36, h: 460 },
  supportHeader: { x: 900, y: 0, w: 380, h: 95 },
  questListAp: { x: 720, y: 100, w: 380, h: 540 },
  mapBody: { x: 32, y: 82, w: 1216, h: 600 },
  listSwipeFrom: { x: 950, y: 520 },
  listSwipeTo: { x: 950, y: 200 },
  mictlanBar: { x: 1088, y: 80, w: 192, h: 520 },
  chapterHeader: { x: 640, y: 0, w: 640, h: 85 }
};
var NAV_TH = {
  chapterEntrance: 0.05,
  atlas: 0.5,
  freeIcon: 0.05,
  nodeMark: 0.08,
  questEnter: 0.04,
  manageRoom: 0.1,
  supportHeader: 0.05
};
var MAP_POLY = [
  { x: 230, y: 40 },
  { x: 230, y: 200 },
  { x: 40, y: 200 },
  { x: 40, y: 450 },
  { x: 150, y: 450 },
  { x: 220, y: 520 },
  { x: 630, y: 520 },
  { x: 630, y: 680 },
  { x: 980, y: 680 },
  { x: 980, y: 570 },
  { x: 1240, y: 570 },
  { x: 1240, y: 40 }
];
function inMapPolygon(px, py) {
  let inside = false;
  for (let i = 0, j = MAP_POLY.length - 1;i < MAP_POLY.length; j = i++) {
    const pi = MAP_POLY[i];
    const pj = MAP_POLY[j];
    if (pi.y > py !== pj.y > py) {
      const xCross = (pj.x - pi.x) * (py - pi.y) / (pj.y - pi.y) + pi.x;
      if (px < xCross)
        inside = !inside;
    }
  }
  return inside;
}
function computePanDrag(camX, camY, tgtX, tgtY) {
  let vx = tgtX - camX;
  let vy = tgtY - camY;
  let scale = 0.5;
  if (vx !== 0)
    scale = Math.min(scale, 590 / Math.abs(vx));
  if (vy !== 0)
    scale = Math.min(scale, 310 / Math.abs(vy));
  vx *= scale;
  vy *= scale;
  return { fromX: 640 + vx, fromY: 360 + vy, toX: 640 - vx, toY: 360 - vy, boosted: false };
}
function boostPanDrag(drag) {
  const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
  const halfX = clamp((drag.fromX - drag.toX) * 0.675, -0.3 * 1280, 0.3 * 1280);
  const halfY = clamp((drag.fromY - drag.toY) * 0.675, -0.34 * 720, 0.34 * 720);
  return {
    fromX: 640 + halfX,
    fromY: 360 + halfY,
    toX: 640 - halfX,
    toY: 360 - halfY,
    boosted: true
  };
}
function isAtSupport(ctx) {
  return ctx.match("support/header_select", NAV_TH.supportHeader, NAV_ROI.supportHeader) !== null;
}
function locateAtlas(ctx, atlasKey) {
  try {
    const raw = ctx.callNative("fgo.atlas-locate", JSON.stringify({ atlas: atlasKey, threshold: NAV_TH.atlas }));
    if (!raw || typeof raw !== "object")
      return null;
    const obj = raw;
    return {
      found: obj.found === true,
      score: typeof obj.score === "number" ? obj.score : 1,
      x: typeof obj.x === "number" ? obj.x : undefined,
      y: typeof obj.y === "number" ? obj.y : undefined,
      coord_w: typeof obj.coord_w === "number" ? obj.coord_w : undefined,
      coord_h: typeof obj.coord_h === "number" ? obj.coord_h : undefined,
      error: typeof obj.error === "string" ? obj.error : undefined
    };
  } catch (err) {
    ctx.log("warn", `map_nav: fgo.atlas-locate 调用失败: ${err instanceof Error ? err.message : String(err)}`);
    return null;
  }
}
function parseDisplayedAp(lines, targetY) {
  const candidates = [];
  for (const ln of lines) {
    if (targetY !== undefined && (ln.y < targetY - 15 || ln.y > targetY + 125))
      continue;
    const norm = ln.text.replace(/\s+/g, "").replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65296 + 48));
    const m = norm.match(/^(?:消耗)?AP:?(\d+)$/i);
    if (m) {
      candidates.push(Number.parseInt(m[1], 10));
    } else if (/^(?:消耗)?AP[OQD]?$/i.test(norm)) {
      return null;
    }
  }
  if (candidates.length === 1)
    return candidates[0];
  return null;
}
function findEntranceOnScreen(ctx, templateName) {
  return ctx.match(templateName, NAV_TH.chapterEntrance, NAV_ROI.chapterSearch) || ctx.match(templateName, NAV_TH.chapterEntrance, NAV_ROI.chapterFallback);
}
function waitChapterAreaSettled(ctx, initialMs = 350) {
  if (initialMs > 0)
    ctx.sleep(initialMs);
  const deadline = Date.now() + 1800;
  ctx.refresh();
  let prev = ctx.snapshot(NAV_ROI.chapterSearch);
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.sleep(200);
    ctx.refresh();
    if (ctx.diffRatio(prev, NAV_ROI.chapterSearch) < 0.008)
      return;
    prev = ctx.snapshot(NAV_ROI.chapterSearch);
  }
}
function tapEntranceConfirmed(ctx, templateName, initialHit) {
  let hit = initialHit;
  for (let attempt = 0;attempt < 3 && !ctx.cancelled(); attempt++) {
    waitChapterAreaSettled(ctx, attempt === 0 ? 350 : 150);
    ctx.refresh();
    const cur = findEntranceOnScreen(ctx, templateName);
    if (!cur && attempt > 0)
      return true;
    if (cur)
      hit = cur;
    if (!hit)
      return true;
    ctx.tapHit(hit);
    const deadline = Date.now() + 2600;
    while (!ctx.cancelled() && Date.now() < deadline) {
      ctx.sleep(260);
      ctx.refresh();
      if (handleNetworkError(ctx))
        continue;
      if (!findEntranceOnScreen(ctx, templateName)) {
        waitChapterAreaSettled(ctx, 500);
        return true;
      }
    }
  }
  return findEntranceOnScreen(ctx, templateName) === null;
}
var TERMINAL_SCROLL_CACHE_FILE = "terminal_scrollbar_cache.json";
var DEFAULT_TERMINAL_SCROLL_RATIOS = {
  "map/entrance/0": 0.205,
  "chaldea_gate/主界面页签-迦勒底之门": 0.2035,
  "grand/entry": 0.2328,
  "map/entrance/5": 0.4088,
  "map/entrance/3-7": 0.4414,
  "map/entrance/3-6": 0.476,
  "map/entrance/3-5": 0.5106,
  "map/entrance/3-4": 0.5452,
  "map/entrance/3-3": 0.5792,
  "map/entrance/3-2": 0.614,
  "map/entrance/3-1": 0.6484,
  "map/entrance/3-0": 0.683,
  "map/entrance/2": 0.7539,
  "map/entrance/1": 0.7878,
  "map/entrance/4": 0.8214,
  "map/entrance/1-0": 0.6904
};
function readScrollCache(ctx) {
  try {
    const raw = ctx.readData(TERMINAL_SCROLL_CACHE_FILE);
    if (!raw)
      return { version: 1, entries: {} };
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object" || !parsed.entries || typeof parsed.entries !== "object") {
      return { version: 1, entries: {} };
    }
    return { version: 1, entries: { ...parsed.entries } };
  } catch {
    return { version: 1, entries: {} };
  }
}
function saveScrollCacheEntry(ctx, templateName, hit) {
  const pos = getScrollbarThumbPos(ctx);
  if (!pos || !Number.isFinite(pos.ratio))
    return;
  const store = readScrollCache(ctx);
  const prev = store.entries[templateName];
  const centerDist = Math.abs(hit.y - 360);
  const prevDist = prev && Number.isFinite(prev.hitY) ? Math.abs(prev.hitY - 360) : Number.POSITIVE_INFINITY;
  const shifted = prev ? Math.abs(pos.ratio - prev.ratio) > 0.08 : true;
  if (!prev || shifted || centerDist < prevDist - 12) {
    store.entries[templateName] = {
      ratio: Number(pos.ratio.toFixed(4)),
      hitY: Math.round(hit.y),
      updatedAt: Date.now()
    };
    try {
      ctx.writeData(TERMINAL_SCROLL_CACHE_FILE, JSON.stringify(store));
      ctx.log("info", `map_nav: 记录入口 ${templateName} 滚动条位置 ratio=${pos.ratio.toFixed(3)} (hitY=${Math.round(hit.y)})`);
    } catch {}
  }
}
function tryTapChapter(ctx, templateName, maxScrolls) {
  waitChapterAreaSettled(ctx, 200);
  const pollEnd = Date.now() + 1000;
  while (!ctx.cancelled()) {
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    const immediate = findEntranceOnScreen(ctx, templateName);
    if (immediate) {
      saveScrollCacheEntry(ctx, templateName, immediate);
      if (tapEntranceConfirmed(ctx, templateName, immediate))
        return "tapped";
      ctx.log("warn", `map_nav: 点击入口 ${templateName} 后未确认进入，继续重试`);
      return "missing";
    }
    if (Date.now() >= pollEnd)
      break;
    ctx.sleep(250);
  }
  const cached = readScrollCache(ctx).entries[templateName];
  const validCached = cached && Number.isFinite(cached.ratio) && cached.ratio >= 0 && cached.ratio <= 1 ? cached.ratio : undefined;
  const targetRatio = validCached ?? DEFAULT_TERMINAL_SCROLL_RATIOS[templateName];
  if (targetRatio !== undefined && Number.isFinite(targetRatio) && targetRatio >= 0 && targetRatio <= 1) {
    const srcLabel = validCached !== undefined ? "缓存" : "默认";
    ctx.log("info", `map_nav: 尝试跳转到 ${templateName} ${srcLabel}滚动条位置 ratio=${targetRatio.toFixed(3)}`);
    if (jumpScrollbarToRatio(ctx, targetRatio, { swipeMs: 320, holdMs: 120, settleMs: 400 })) {
      waitChapterAreaSettled(ctx, 200);
      const jumped = findEntranceOnScreen(ctx, templateName);
      if (jumped) {
        saveScrollCacheEntry(ctx, templateName, jumped);
        if (tapEntranceConfirmed(ctx, templateName, jumped))
          return "tapped";
        ctx.log("warn", `map_nav: 跳转后点击入口 ${templateName} 未确认进入，继续回顶扫描`);
      } else {
        ctx.log("info", `map_nav: ${srcLabel}位置未见 ${templateName}，回退回顶往下扫描`);
      }
    }
  }
  scrollToTop(ctx);
  let lastFp = "";
  let sameFp = 0;
  for (let i = 0;i <= maxScrolls; i++) {
    if (ctx.cancelled())
      return "cancelled";
    ctx.refresh();
    if (handleNetworkError(ctx)) {
      i--;
      continue;
    }
    const hit = findEntranceOnScreen(ctx, templateName);
    if (hit) {
      saveScrollCacheEntry(ctx, templateName, hit);
      if (tapEntranceConfirmed(ctx, templateName, hit))
        return "tapped";
      ctx.log("warn", `map_nav: 点击入口 ${templateName} 后原入口仍在屏幕上`);
      return "missing";
    }
    if (isScrollbarAtBottom(ctx))
      return "missing";
    const fp = ctx.imageFingerprint(NAV_ROI.chapterSearch);
    if (fp === lastFp) {
      sameFp++;
      if (sameFp >= 2)
        return "missing";
    } else {
      sameFp = 0;
      lastFp = fp;
    }
    if (i < maxScrolls) {
      ctx.swipe(NAV_ROI.listSwipeFrom.x / 1280, NAV_ROI.listSwipeFrom.y / 720, NAV_ROI.listSwipeTo.x / 1280, NAV_ROI.listSwipeTo.y / 720, 260, 150);
      ctx.sleep(550);
    }
  }
  return "missing";
}
function panAndTapPlace(ctx, atlasKey, targetX, targetY, placeKey, allowAnchorFallback = false) {
  let maxPans = 16;
  let pans = 0;
  let locateFailures = 0;
  let lastCamX = null;
  let lastCamY = null;
  let lastDrag = null;
  let boosted = false;
  for (let step = 0;step < 36; step++) {
    if (ctx.cancelled())
      return "cancelled";
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    const loc = locateAtlas(ctx, atlasKey);
    if (!loc || !loc.found || loc.x === undefined || loc.y === undefined) {
      if (loc?.error === "AtlasMissing") {
        ctx.log("warn", `map_nav: 缺少地图模板 map/atlas/${atlasKey}.png，标记 unavailable`);
        return "unavailable";
      }
      locateFailures++;
      if (locateFailures >= 6) {
        ctx.log(allowAnchorFallback ? "warn" : "error", `map_nav: atlas(${atlasKey}) 连续定位失败（score=${loc?.score.toFixed(3) ?? "err"}）${allowAnchorFallback ? "，尝试地名锚点回退" : "，fail-closed"}`);
        return "failed";
      }
      ctx.sleep(400);
      continue;
    }
    locateFailures = 0;
    if (step === 0 && loc.coord_w && loc.coord_h) {
      const maxDim = Math.max(loc.coord_w, loc.coord_h);
      maxPans = Math.min(Math.max(Math.floor(maxDim / 110), 16), 30);
      ctx.log("info", `map_nav: atlas(${atlasKey}) 定位成功 score=${loc.score.toFixed(3)} cam=(${Math.round(loc.x)},${Math.round(loc.y)})`);
    }
    const screenX = 640 + (targetX - loc.x);
    const screenY = 360 + (targetY - loc.y);
    if (inMapPolygon(screenX, screenY)) {
      const tx = Math.round(screenX);
      const ty = Math.round(screenY);
      ctx.log("info", `map_nav: 地点 ${placeKey} 在可点区域内，点击 (${tx},${ty})`);
      ctx.tapRoi({ x: tx - 20, y: ty - 20, w: 40, h: 40 });
      ctx.sleep(1300);
      return "tapped";
    }
    if (lastCamX !== null && lastCamY !== null) {
      const moved = Math.hypot(loc.x - lastCamX, loc.y - lastCamY);
      if (moved < 4) {
        if (!boosted) {
          boosted = true;
          pans++;
          const d = boostPanDrag(lastDrag ?? computePanDrag(loc.x, loc.y, targetX, targetY));
          lastDrag = d;
          lastCamX = loc.x;
          lastCamY = loc.y;
          ctx.swipe(d.fromX / 1280, d.fromY / 720, d.toX / 1280, d.toY / 720, 260, 140);
          ctx.sleep(400);
          continue;
        }
        ctx.log("error", `map_nav: 地图平移停滞，无法把 ${placeKey} 移入可点区域`);
        return "failed";
      }
    }
    boosted = false;
    if (pans >= maxPans) {
      ctx.log("error", `map_nav: 地图平移达到上限 (${maxPans})，无法抵达 ${placeKey}`);
      return "failed";
    }
    pans++;
    const d = computePanDrag(loc.x, loc.y, targetX, targetY);
    lastDrag = d;
    lastCamX = loc.x;
    lastCamY = loc.y;
    ctx.swipe(d.fromX / 1280, d.fromY / 720, d.toX / 1280, d.toY / 720, 260, 140);
    ctx.sleep(400);
  }
  ctx.log("error", `map_nav: 地图平移步数超限，无法抵达 ${placeKey}`);
  return "failed";
}
function isQuestListVisible(ctx, part) {
  if (isMainInterface(ctx))
    return false;
  const iconPart = part === "4" || !part ? "3" : part;
  if (ctx.match(`map/${iconPart}`, NAV_TH.freeIcon, NAV_ROI.questFreeCol) !== null)
    return true;
  return ctx.match("map/quest_enter", NAV_TH.questEnter, QUEST_LIST_ROI) !== null;
}
function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
}
function findMatchingOcrLines(lines, targetNames, excludeRightBarX) {
  const norms = targetNames.map(normalizeSpotLabel).filter(Boolean);
  if (norms.length === 0)
    return [];
  const hits = [];
  for (const ln of lines) {
    if (excludeRightBarX !== undefined && ln.x >= excludeRightBarX)
      continue;
    const txt = normalizeSpotLabel(ln.text);
    if (!txt)
      continue;
    if (norms.some((n) => txt === n))
      hits.push(ln);
  }
  return hits;
}
function panWithLabelAnchors(ctx, warId, target, maxPans = 18) {
  const bundle = getAllWarSpots(ctx, warId, target.mapId);
  if (!bundle || bundle.spots.length === 0) {
    ctx.log("warn", `map_nav: Atlas war=${warId} map=${target.mapId} 无地点几何数据`);
    return "unavailable";
  }
  const nameToSpots = new Map;
  for (const sp of bundle.spots) {
    for (const nm of getSpotDisplayNames(sp)) {
      const k = normalizeSpotLabel(nm);
      if (!k)
        continue;
      let arr = nameToSpots.get(k);
      if (!arr) {
        arr = [];
        nameToSpots.set(k, arr);
      }
      arr.push(sp);
    }
  }
  const targetNames = getSpotDisplayNames(target);
  const scale = DEFAULT_ATLAS_TO_SCREEN_SCALE;
  let lastSig = "";
  let stagnant = 0;
  for (let pan = 0;pan <= maxPans; pan++) {
    if (ctx.cancelled())
      return "cancelled";
    ctx.refresh();
    if (handleNetworkError(ctx)) {
      pan--;
      continue;
    }
    const lines = ctx.ocrLines(NAV_ROI.mapBody);
    const sig = lines.map((l) => `${normalizeSpotLabel(l.text)}@${Math.round(l.x / 20)}:${Math.round(l.y / 20)}`).join("|");
    const offX = [];
    const offY = [];
    for (const ln of lines) {
      const key = normalizeSpotLabel(ln.text);
      const cands = nameToSpots.get(key);
      if (!cands || cands.length !== 1)
        continue;
      const a = cands[0];
      if (a.id === target.id && target.dupName)
        continue;
      offX.push(ln.x + ln.w / 2 - a.x * scale);
      offY.push(ln.y + ln.h / 2 - a.y * scale);
    }
    const directHits = findMatchingOcrLines(lines, targetNames);
    if (directHits.length > 0) {
      let chosen = null;
      if (!target.dupName && directHits.length === 1) {
        chosen = directHits[0];
      } else if (offX.length > 0) {
        const predX = target.x * scale + median(offX);
        const predY = target.y * scale + median(offY);
        let bestDist = Infinity;
        for (const h of directHits) {
          const cx = h.x + h.w / 2;
          const cy = h.y + h.h / 2;
          const d = Math.hypot(cx - predX, cy - predY);
          if (d < 140 && d < bestDist) {
            bestDist = d;
            chosen = h;
          }
        }
      }
      if (chosen) {
        const cx = chosen.x + chosen.w / 2;
        const cy = chosen.y + chosen.h / 2;
        if (inMapPolygon(cx, cy)) {
          ctx.log("info", `map_nav: 锚点导航命中「${chosen.text}」(spot=${target.id}, dup=${target.dupName}) (${Math.round(cx)},${Math.round(cy)})`);
          ctx.tapRoi({ x: chosen.x, y: chosen.y, w: Math.max(20, chosen.w), h: Math.max(20, chosen.h) });
          ctx.sleep(1300);
          return "tapped";
        }
      } else if (target.dupName) {
        ctx.log("warn", `map_nav: 重名地点「${target.name}」缺乏唯一邻近锚点，暂不盲点`);
      }
    }
    if (pan >= maxPans)
      break;
    if (sig && sig === lastSig) {
      stagnant++;
      if (stagnant >= 2) {
        ctx.log("error", `map_nav: 锚点拖图连续停滞，未能定位 spot=${target.id}（${target.name}）`);
        return "failed";
      }
    } else {
      stagnant = 0;
      lastSig = sig;
    }
    if (offX.length === 0) {
      ctx.log("warn", `map_nav: 当前屏未找到唯一锚点（war=${warId} map=${target.mapId}），暂不盲拖`);
      return "unavailable";
    }
    const predX = target.x * scale + median(offX);
    const predY = target.y * scale + median(offY);
    const d = computePanDrag(640, 360, predX, predY);
    ctx.swipe(d.fromX / 1280, d.fromY / 720, d.toX / 1280, d.toY / 720, 260, 140);
    ctx.sleep(450);
  }
  ctx.log("error", `map_nav: 锚点拖图超上限 (${maxPans})，未能定位 spot=${target.id}`);
  return "failed";
}
function navigateMictlanSpot(ctx, spot) {
  const ov = MICTLAN_SPOT_LAYERS[spot.id];
  if (!ov) {
    ctx.log("warn", `map_nav: LB7 spot=${spot.id}（${spot.name}）未登记所在层，标记 unavailable`);
    return "unavailable";
  }
  if (ctx.cancelled())
    return "cancelled";
  let barReady = false;
  for (let w = 0;w < 12 && !ctx.cancelled(); w++) {
    ctx.refresh();
    const barTxt = ctx.ocrLines(NAV_ROI.mictlanBar).map((l) => l.text).join(" ");
    if (/第九层|第八层|第一层/.test(barTxt)) {
      barReady = true;
      break;
    }
    ctx.sleep(500);
  }
  if (!barReady) {
    ctx.log("warn", "map_nav: LB7 右侧电梯栏未在超时内出现，fail-closed");
    return "unavailable";
  }
  const ty = MICTLAN_ELEVATOR.tapY(ov.layer);
  ctx.log("info", `map_nav: LB7 切换至第 ${ov.layer} 层（spot=${spot.id} ${spot.name}）`);
  ctx.tapRoi({ x: MICTLAN_ELEVATOR.tapX - 18, y: ty - 16, w: 36, h: 32 });
  ctx.sleep(2600);
  if (ctx.cancelled())
    return "cancelled";
  ctx.refresh();
  const names = getSpotDisplayNames(spot);
  const lines = ctx.ocrLines({ x: 32, y: 82, w: MICTLAN_ELEVATOR.rightBarMinX - 32, h: 600 });
  const hits = findMatchingOcrLines(lines, names, MICTLAN_ELEVATOR.rightBarMinX);
  if (hits.length === 1) {
    const h = hits[0];
    ctx.tapRoi({ x: h.x, y: h.y, w: Math.max(20, h.w), h: Math.max(20, h.h) });
    ctx.sleep(1300);
    return "tapped";
  }
  if (ov.x !== undefined && ov.y !== undefined) {
    ctx.tapRoi({ x: ov.x - 20, y: ov.y - 20, w: 40, h: 40 });
    ctx.sleep(1300);
    return "tapped";
  }
  if (hits.length === 0) {
    const dump = lines.map((l) => `${l.text}@(${l.x},${l.y},${l.w}x${l.h})`).join(" | ");
    ctx.log("warn", `map_nav: LB7 第 ${ov.layer} 层未唯一识别到「${spot.name}」（hits=0）lines=[${dump}]`);
  } else {
    ctx.log("warn", `map_nav: LB7 第 ${ov.layer} 层「${spot.name}」命中歧义（hits=${hits.length}），fail-closed`);
  }
  return "unavailable";
}
function navigateToQuest(ctx, opts) {
  let warId = opts.warId;
  let questName = opts.questName?.trim() || "";
  let expectedMaxAp = opts.expectedMaxAp;
  let atlasSpot = null;
  if (opts.questId !== undefined) {
    const ql = getNavQuest(ctx, opts.questId);
    if (!ql || !ql.found || !ql.quest || !ql.spot || ql.warId === undefined) {
      ctx.log("warn", `map_nav: world_nav 未找到 questId=${opts.questId}，标记 unavailable`);
      return "unavailable";
    }
    warId = warId ?? ql.warId;
    atlasSpot = ql.spot;
    if (!questName)
      questName = ql.quest.name;
    if (expectedMaxAp === undefined && ql.quest.consume >= 0) {
      expectedMaxAp = ql.quest.consume;
    }
  }
  let ch = opts.chapter?.trim() || "";
  if (warId === undefined && ch) {
    warId = ATLAS_KEY_TO_WAR_ID[ch];
  }
  const binding = warId !== undefined ? ATLAS_MAP_BINDINGS[warId] : undefined;
  if (!ch && binding)
    ch = binding.atlasKey;
  if (!ch && warId !== undefined && CHAPTER_ENTRANCE_KEYS[warId]) {
    ch = CHAPTER_ENTRANCE_KEYS[warId];
  }
  if (!ch && warId === undefined) {
    ctx.log("error", "map_nav: chapter 与 warId/questId 不能同时为空");
    return "failed";
  }
  const warRes = warId !== undefined ? getNavWar(ctx, warId, { includeQuests: false, limit: 1 }) : null;
  const warMeta = warRes?.found ? warRes.war : undefined;
  if (warMeta?.unreleasedCn) {
    ctx.log("warn", `map_nav: war=${warId}（${warMeta.name}）在国服数据中尚未开放，跳过`);
    return "unavailable";
  }
  const navMode = warId !== undefined ? resolveWarNavMode(warId, warMeta?.parentWarId, warMeta?.has2dMap) : "map";
  if (navMode === "list") {
    ctx.log("warn", `map_nav: war=${warId} 属于列表型 UI（如冠位/圣诞/迦勒底之门），不走章节地图`);
    return "unavailable";
  }
  if (!atlasSpot && warId !== undefined) {
    if (opts.spotId !== undefined) {
      const all = getAllWarSpots(ctx, warId);
      atlasSpot = all?.spots.find((s) => s.id === opts.spotId) ?? null;
    } else if (opts.spotName) {
      const matches = findNavSpotsByName(ctx, warId, opts.spotName, undefined, false);
      if (matches.length === 1) {
        atlasSpot = matches[0];
      } else if (matches.length > 1) {
        ctx.log("warn", `map_nav: war=${warId} 地点名「${opts.spotName}」重名（${matches.length} 处），请传 spotId/questId 消歧`);
        return "unavailable";
      }
    }
  }
  const part = ch ? ch.split("-")[0] : "";
  const placeKey = opts.place?.trim() || "";
  const placeEntry = placeKey ? findPlace("map", placeKey) || findPlace("mictlan", placeKey) || findPlace("ordael", placeKey) : null;
  ctx.log("info", `map_nav: 导航目标 war=${warId ?? "-"} mode=${navMode} ch=${ch || "-"} place=${placeKey || "-"} spot=${atlasSpot?.id ?? "-"} quest=${questName || ""}`);
  ctx.refresh();
  if (isAtSupport(ctx))
    return "arrived";
  if (navMode === "list_only" && !isQuestListVisible(ctx, part)) {
    ctx.log("warn", `map_nav: war=${warId} 为迷宫/机关常驻物语（list_only），请先手动停在目标房间/列表`);
    return "unavailable";
  }
  const alreadyOnQuestList = !opts._skipExistingQuestList && isQuestListVisible(ctx, part);
  const onMapHeader = !alreadyOnQuestList && ctx.match("popup/manage_room_text", NAV_TH.manageRoom, NAV_ROI.manageRoom) !== null;
  let alreadyOnTargetMap = false;
  if (onMapHeader && navMode === "mictlan") {
    const barText = ctx.ocrLines(NAV_ROI.mictlanBar).map((l) => l.text).join(" ");
    alreadyOnTargetMap = /第九层|第八层|第一层/.test(barText);
    if (alreadyOnTargetMap) {
      ctx.log("info", "map_nav: 已确认当前位于 LB7（纳维·米克特兰）地图");
    }
  } else if (onMapHeader && ch && binding) {
    const loc = locateAtlas(ctx, ch);
    ctx.log("info", `map_nav: 检测到地图「管理室」，atlas(${ch}) found=${loc?.found ?? false} score=${loc?.score.toFixed(3) ?? "null"} pos=(${loc?.x ?? "?"},${loc?.y ?? "?"}) err=${loc?.error ?? ""}`);
    alreadyOnTargetMap = loc?.found === true;
  } else if (!alreadyOnQuestList && !isMainInterface(ctx) && navMode === "map" && !ch && warMeta) {
    const headerTxt = normalizeSpotLabel(ctx.ocrLines(NAV_ROI.chapterHeader).map((l) => l.text).join(""));
    const titleKey = normalizeSpotLabel(warMeta.name);
    if (titleKey && headerTxt.indexOf(titleKey) >= 0) {
      alreadyOnTargetMap = true;
      ctx.log("info", `map_nav: 标题核验已位于 ${warMeta.name}（war=${warId}）地图，直接走锚点平移`);
    }
  }
  if (!alreadyOnQuestList && !alreadyOnTargetMap) {
    if (!ch) {
      ctx.log("warn", `map_nav: war=${warId} 无章节入口模板（chapter），请先手动进入该章节地图`);
      return "unavailable";
    }
    const directCh = findEntranceOnScreen(ctx, `map/entrance/${ch}`);
    if (directCh) {
      ctx.tapHit(directCh);
      ctx.sleep(1800);
    } else {
      if (!isMainInterface(ctx) || onMapHeader) {
        dismissSafePopups(ctx, { maxSteps: 3, allowConfirmYes: false });
        if (!returnToMain(ctx, { maxSteps: 4, includeManageRoom: true })) {
          ctx.log("error", "map_nav: 未回到主界面，中止导航");
          return "failed";
        }
      }
      const maxScrolls = opts.maxChapterScrolls ?? 16;
      if (part && part !== ch) {
        const partRes = tryTapChapter(ctx, `map/entrance/${part}`, 16);
        if (partRes === "cancelled")
          return "cancelled";
        if (partRes === "missing") {
          ctx.log("warn", `map_nav: 主界面未找到部入口 map/entrance/${part}，继续直接检索 ${ch}`);
        } else {
          ctx.log("info", `map_nav: 已进入部入口 map/entrance/${part}`);
        }
      }
      const chRes = tryTapChapter(ctx, `map/entrance/${ch}`, maxScrolls);
      if (chRes === "cancelled")
        return "cancelled";
      if (chRes === "missing") {
        ctx.log("warn", `map_nav: 未找到章节入口 map/entrance/${ch}（可能主线未开放），标记 unavailable`);
        return "unavailable";
      }
    }
  }
  if (!alreadyOnQuestList) {
    ctx.refresh();
    if (isAtSupport(ctx))
      return "arrived";
    if (navMode === "ordeal") {
      if (!atlasSpot || !ORDEAL_SPOT_OVERRIDES[atlasSpot.id]) {
        ctx.log("warn", `map_nav: 白纸化地球 spot=${atlasSpot?.id ?? placeKey} 尚未登记实机地标覆写，标记 unavailable`);
        return "unavailable";
      }
      const ov = ORDEAL_SPOT_OVERRIDES[atlasSpot.id];
      const lx = 1142;
      const ly = [230, 175, 120][ov.landmark];
      ctx.tapRoi({ x: lx - 20, y: ly - 18, w: 40, h: 36 });
      ctx.sleep(1600);
      if (ov.x === undefined || ov.y === undefined) {
        ctx.log("warn", `map_nav: 白纸化地球 spot=${atlasSpot.id} 缺少落点坐标`);
        return "unavailable";
      }
      ctx.tapRoi({ x: ov.x - 20, y: ov.y - 20, w: 40, h: 40 });
      ctx.sleep(1300);
    } else if (navMode === "mictlan") {
      if (!atlasSpot) {
        ctx.log("warn", `map_nav: LB7 未提供 Atlas spot（请传 questId/spotId/spotName），标记 unavailable`);
        return "unavailable";
      }
      const micRes = navigateMictlanSpot(ctx, atlasSpot);
      if (micRes !== "tapped")
        return micRes;
    } else if (binding && ch && atlasSpot && atlasSpot.mapId === binding.mapId) {
      const pt = atlasToPlaceCoord(binding, atlasSpot.x, atlasSpot.y);
      const panRes = panAndTapPlace(ctx, ch, pt.x, pt.y, `${atlasSpot.id}:${atlasSpot.name}`, warId !== undefined);
      if (panRes === "failed" && warId !== undefined) {
        const anchorRes = panWithLabelAnchors(ctx, warId, atlasSpot);
        if (anchorRes !== "tapped")
          return anchorRes;
      } else if (panRes !== "tapped") {
        return panRes;
      }
    } else if (placeEntry && placeEntry.k === "map" && placeEntry.x !== undefined && placeEntry.y !== undefined && ch) {
      const panRes = panAndTapPlace(ctx, ch, placeEntry.x, placeEntry.y, placeKey);
      if (panRes !== "tapped")
        return panRes;
    } else if (warId !== undefined && atlasSpot) {
      const panRes = panWithLabelAnchors(ctx, warId, atlasSpot);
      if (panRes !== "tapped")
        return panRes;
    } else {
      const nodeHit = ctx.match("map/quest_node_mark", NAV_TH.nodeMark, NAV_ROI.nodeSearch) || ctx.match("map/quest_node", NAV_TH.nodeMark, NAV_ROI.nodeSearch);
      if (!nodeHit) {
        ctx.log("warn", `map_nav: 未在地图识别到可点击地点/atlas（${placeKey || ch || warId}），标记 unavailable`);
        return "unavailable";
      }
      ctx.tapHit(nodeHit);
      ctx.sleep(1200);
    }
  }
  let sawList = false;
  for (let w = 0;w < 8 && !ctx.cancelled(); w++) {
    ctx.refresh();
    if (isAtSupport(ctx))
      return "arrived";
    if (isQuestListVisible(ctx, part)) {
      sawList = true;
      break;
    }
    ctx.sleep(400);
  }
  if (!sawList) {
    ctx.log("warn", `map_nav: 点击地点 ${placeKey || atlasSpot?.name || ch} 后未识别到自由关卡列表，标记 unavailable`);
    return "unavailable";
  }
  if (questName) {
    const lines = ctx.ocrLines(NAV_ROI.questListAp);
    const targetNorm = questName.replace(/\s+/g, "");
    const matchLine = lines.find((ln) => ln.text.replace(/\s+/g, "").indexOf(targetNorm) >= 0);
    if (!matchLine) {
      if (alreadyOnQuestList && !opts._skipExistingQuestList) {
        ctx.log("info", `map_nav: 当前关卡列表未识别到「${questName}」，退出残留列表后重新导航`);
        returnToMain(ctx, { maxSteps: 4, includeManageRoom: true, includeSupportBack: true });
        return navigateToQuest(ctx, { ...opts, _skipExistingQuestList: true });
      }
      ctx.log("warn", `map_nav: 关卡列表未识别到「${questName}」（可能未开放），标记 unavailable`);
      return "unavailable";
    }
    if (expectedMaxAp !== undefined) {
      const ap = parseDisplayedAp(lines, matchLine.y);
      if (ap === null || ap > expectedMaxAp) {
        const dump = lines.map((l) => `${l.text}@y${l.y}`).join(" | ");
        ctx.log("error", `map_nav: 「${questName}」(@y${matchLine.y}) AP=${ap ?? "未知"} 不满足 <= ${expectedMaxAp}，fail-closed [${dump}]`);
        return "failed";
      }
      ctx.log("info", `map_nav: 核验「${questName}」AP=${ap} <= ${expectedMaxAp}，点击进入`);
    }
    ctx.tapRoi({
      x: matchLine.x,
      y: matchLine.y,
      w: Math.max(20, matchLine.w),
      h: Math.max(20, matchLine.h)
    });
    ctx.sleep(1500);
  } else {
    const picked = selectTopmostVisibleQuest(ctx);
    if (picked.status === "cancelled")
      return "cancelled";
    if (picked.status === "error") {
      ctx.log("error", `map_nav: 关卡列表选关识别失败: ${picked.reason ?? "unknown"}，fail-closed`);
      return "failed";
    }
    if (picked.status === "none") {
      ctx.log("warn", "map_nav: 未识别到自由关卡进入按钮，标记 unavailable");
      return "unavailable";
    }
    if (picked.status !== "selected") {
      ctx.log("error", `map_nav: 关卡列表无完整可见行或布局未稳定 (status=${picked.status}, hits=${picked.total})，fail-closed（不滑动列表）`);
      return "failed";
    }
    if (expectedMaxAp !== undefined) {
      const lines = ctx.ocrLines(NAV_ROI.questListAp);
      const row = questRowBounds(picked.hit.y);
      const ap = parseDisplayedAp(lines, row.top);
      if (ap === null) {
        ctx.log("error", "map_nav: 启用了 expectedMaxAp 但未能可靠读取所选关卡 AP，fail-closed");
        return "failed";
      }
      if (ap > expectedMaxAp) {
        ctx.log("error", `map_nav: 所选关卡显示 AP=${ap} 超过上限 ${expectedMaxAp}，拒绝进本`);
        return "failed";
      }
      ctx.log("info", `map_nav: 最上方完整可见关卡 AP=${ap} <= ${expectedMaxAp}，点击进入`);
    }
    ctx.log("info", `map_nav: 关卡列表默认选择最上方完整可见关卡 @y=${picked.hit.y}（不滑动列表）`);
    ctx.tapHit(picked.hit);
    ctx.sleep(1500);
  }
  const deadline = Date.now() + 8000;
  let retried = false;
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.refresh();
    if (isAtSupport(ctx))
      return "arrived";
    if (handleNetworkError(ctx))
      continue;
    if (!retried && Date.now() > deadline - 5500 && isQuestListVisible(ctx, part)) {
      if (!questName) {
        const again = selectTopmostVisibleQuest(ctx, { attempts: 2, intervalMs: 120 });
        if (again.status === "selected" && again.hit) {
          ctx.log("info", `map_nav: 复核点击最上方完整可见关卡 @y=${again.hit.y}`);
          ctx.tapHit(again.hit);
        } else if (again.status === "error") {
          ctx.log("warn", `map_nav: 复核选关识别失败: ${again.reason ?? "unknown"}`);
        }
        retried = true;
      } else {
        retried = true;
      }
    }
    ctx.sleep(350);
  }
  ctx.log("warn", "map_nav: 点选关卡后未确认进入助战页（可能 AP 不足或弹窗拦截）");
  return "failed";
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
  popup: { x: 250, y: 100, w: 780, h: 520 }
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
    { name: TEAPOT_TMPL.popupTitle, roi: TEAPOT_ROI.popup },
    { name: TEAPOT_TMPL.switchOn, roi: TEAPOT_ROI.popup },
    { name: TEAPOT_TMPL.switchOff, roi: TEAPOT_ROI.popup },
    { name: TEAPOT_TMPL.popupClose, roi: TEAPOT_ROI.popup }
  ];
  for (const c of checks) {
    const p = tryMatch(ctx, c.name, TEAPOT_TH.ui, c.roi);
    if (!p.ok)
      return `templates_pending: ${c.name}`;
  }
  return null;
}
function closePopup(ctx) {
  const close = tryMatch(ctx, TEAPOT_TMPL.popupClose, TEAPOT_TH.ui, TEAPOT_ROI.popup);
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
  const popupTitle = ctx.match(TEAPOT_TMPL.popupTitle, TEAPOT_TH.ui, TEAPOT_ROI.popup);
  if (popupTitle) {
    const swOn = tryMatch(ctx, TEAPOT_TMPL.switchOn, TEAPOT_TH.ui, TEAPOT_ROI.popup);
    const swOff = tryMatch(ctx, TEAPOT_TMPL.switchOff, TEAPOT_TH.ui, TEAPOT_ROI.popup);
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
      const reOn = ctx.match(TEAPOT_TMPL.switchOn, TEAPOT_TH.ui, TEAPOT_ROI.popup);
      const reOff = ctx.match(TEAPOT_TMPL.switchOff, TEAPOT_TH.ui, TEAPOT_ROI.popup);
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
    const maxTurn = Math.max(0, asInt(ctx.options.max_turn, 0));
    const settleMs = Math.max(1e4, asInt(ctx.options.settle_ms, 60000));
    let applesLeft = Math.max(0, asInt(ctx.options.apples, 0));
    const appleKind = asInt(ctx.options.apple_kind, 0);
    const questMode = asStr(ctx.options.quest_mode, "topmost");
    const warId = Math.max(0, asInt(ctx.options.war_id, 0));
    const spotId = Math.max(0, asInt(ctx.options.spot_id, 0));
    const questId = Math.max(0, asInt(ctx.options.quest_id, 0));
    const spotName = asStr(ctx.options.spot_name, "").trim();
    const questName = asStr(ctx.options.quest_name, "").trim();
    const rawQuestTitle = asStr(ctx.options.quest_title, "").trim();
    const questTitle = rawQuestTitle || questName || spotName;
    if (questMode === "specific" && warId === 0 && questId === 0 && !questName) {
      ctx.fail("flow:farm 已选「指定关卡」，但尚未选择具体关卡（请先点击「选择关卡」）");
    }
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
    ctx.log("info", `flow:farm 启动 times=${times} quest_mode=${questMode}${questMode === "specific" ? ` target=${questName || questId}` : ""} strategy=${strategy} profile=${battleProfile} apples=${applesLeft} teapot=${teapotMode} bond_stop=${bondStopMode} record_stats=${recordStats} drop_rules=${dropRules.map((r) => `${r.name}>=${r.minCount}`).join(",") || "(none)"}`);
    const isAlreadyInQuestOrBattle = () => {
      ctx.refresh();
      if (isMainInterface(ctx))
        return false;
      return ctx.match("support/header_select", 0.05, SUPPORT_HEADER_ROI2) !== null || ctx.match("attack", 0.05, ATTACK_ROI2) !== null;
    };
    const ensureQuestReady = () => {
      if (questMode === "specific") {
        if (isAlreadyInQuestOrBattle())
          return true;
        const navRes = navigateToQuest(ctx, {
          warId: warId > 0 ? warId : undefined,
          spotId: spotId > 0 ? spotId : undefined,
          questId: questId > 0 ? questId : undefined,
          spotName: spotName || undefined,
          questName: questName || undefined
        });
        if (navRes === "arrived")
          return true;
        if (navRes === "cancelled")
          return false;
        ctx.fail(`flow:farm 导航至指定关卡「${questName || questId}」失败 (outcome=${navRes})，停机保留现场`);
      }
      const sel = selectTopmostVisibleQuest(ctx);
      if (sel.status === "selected") {
        ctx.log("info", `flow:farm 关卡列表选最上方完整可见关卡 @y=${sel.hit.y} (hits=${sel.total})，不滑动列表`);
        ctx.tapHit(sel.hit);
        ctx.sleep(1500);
        return true;
      }
      if (sel.status === "cancelled")
        return false;
      if (sel.status === "clipped" || sel.status === "unstable") {
        ctx.fail(`flow:farm 关卡列表无完整可见行或布局未稳定 (status=${sel.status}, hits=${sel.total})，停机保留现场（不滑动列表）`);
      }
      if (sel.status === "error") {
        ctx.log("warn", `flow:farm 关卡列表选关识别不可用: ${sel.reason ?? "unknown"}（继续按当前界面试探，缺模板会 fail-closed）`);
      }
      return true;
    };
    while (!ctx.cancelled() && (times === 0 || done < times)) {
      if (!ensureQuestReady())
        break;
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
        isDonePage: (c) => isMainInterface(c) || isOnQuestList(c) || c.match("support/header_select", 0.05, SUPPORT_HEADER_ROI2) !== null,
        isNonSettlePage: (c) => isMainInterface(c) || c.match("support/header_select", 0.05, SUPPORT_HEADER_ROI2) !== null || c.match("attack", 0.05, ATTACK_ROI2) !== null,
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
