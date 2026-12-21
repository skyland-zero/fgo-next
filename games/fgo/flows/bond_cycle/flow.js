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

// games/fgo/flows/bond_cycle/flow.ts
var exports_flow = {};
__export(exports_flow, {
  default: () => flow_default
});
module.exports = __toCommonJS(exports_flow);

// games/fgo/flows/_shared/bond_stop.ts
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

// games/fgo/flows/_shared/bond_cycle.ts
var BOND_CYCLE_LEDGER_FILE = "bond_cycle_ledger.json";
var BOND_CYCLE_ACTIONS = ["dreamfire", "rotate"];
function parseIdList(text) {
  const out = [];
  for (const part of text.split(/[^0-9A-Za-z_]+/)) {
    const k = part.trim();
    if (k && /^[0-9]+$/.test(k) && out.indexOf(k) < 0)
      out.push(k);
  }
  return out;
}
function parseBondCycleOptions(raw) {
  return {
    action: asEnum(raw.bond_action, BOND_CYCLE_ACTIONS, "dreamfire"),
    allowedServants: parseIdList(asStr(raw.bond_servants, "")),
    rotateCandidates: parseIdList(asStr(raw.bond_rotate_candidates, "")),
    dreamfireMax: Math.max(1, asInt(raw.dreamfire_max, 1)),
    dreamfireReserve: Math.max(0, asInt(raw.dreamfire_reserve, 0)),
    stopOnBondCe: asBool(raw.stop_on_bond_ce, true),
    maxBattles: Math.max(0, asInt(raw.max_battles, 1)),
    questTitle: asStr(raw.quest_title, ""),
    settleMs: Math.max(1e4, asInt(raw.settle_ms, 60000)),
    maxTurn: Math.max(1, asInt(raw.max_turn, 40)),
    strategy: asStr(raw.strategy, "auto"),
    battleProfile: asStr(raw.battle_profile, "fast"),
    config: asStr(raw.config, ""),
    plan: asStr(raw.plan, ""),
    battlePreset: asStr(raw.battle_preset, ""),
    supportTemplate: asStr(raw.support_template, ""),
    skills: asStr(raw.skills, ""),
    formationMode: asStr(raw.formation_mode, "smart"),
    formationId: asStr(raw.formation_id, "1"),
    formationFallbackAuto: asBool(raw.formation_fallback_auto, false),
    formationFallbackBuiltin: asBool(raw.formation_fallback_builtin, false)
  };
}
function createEmptyBondCycleLedger() {
  return { version: 1, dreamfire: {}, rotations: [] };
}
function normalizeBondCycleLedger(raw) {
  if (!raw || typeof raw !== "object")
    return createEmptyBondCycleLedger();
  const o = raw;
  const dreamfire = {};
  if (o.dreamfire && typeof o.dreamfire === "object") {
    for (const k of Object.keys(o.dreamfire)) {
      if (!/^\d+$/.test(k))
        continue;
      const v = o.dreamfire[k];
      if (typeof v === "number" && Number.isFinite(v) && v > 0)
        dreamfire[k] = Math.trunc(v);
    }
  }
  const rotations = [];
  if (Array.isArray(o.rotations)) {
    for (const item of o.rotations) {
      if (!item || typeof item !== "object")
        continue;
      const ro = item;
      if (typeof ro.from === "string" && typeof ro.to === "string") {
        rotations.push({ from: ro.from, to: ro.to });
      }
    }
  }
  return { version: 1, dreamfire, rotations };
}
var BOND_CYCLE_TMPL = {
  bondCapUnlock: "bond_cycle/bond_cap_unlock_btn",
  dreamfireUse: "bond_cycle/dreamfire_use_btn",
  dreamfireConfirm: "bond_cycle/dreamfire_confirm_btn",
  bondCapRaised: "bond_cycle/bond_cap_raised",
  formationEdit: "bond_cycle/formation_edit",
  servantSelect: "bond_cycle/servant_select",
  servantConfirm: "bond_cycle/servant_confirm"
};
var BOND_CYCLE_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 },
  attackBtn: { x: 1155, y: 635, w: 55, h: 47 }
};
var BOND_CYCLE_TH = {
  ui: 0.08
};
function probeBondCycleTemplates(ctx, action) {
  try {
    ctx.refresh();
    if (action === "dreamfire") {
      ctx.match(BOND_CYCLE_TMPL.bondCapUnlock, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
      ctx.match(BOND_CYCLE_TMPL.dreamfireUse, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
      ctx.match(BOND_CYCLE_TMPL.dreamfireConfirm, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
      ctx.match(BOND_CYCLE_TMPL.bondCapRaised, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
    } else {
      ctx.match(BOND_CYCLE_TMPL.formationEdit, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
      ctx.match(BOND_CYCLE_TMPL.servantSelect, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
      ctx.match(BOND_CYCLE_TMPL.servantConfirm, BOND_CYCLE_TH.ui, BOND_CYCLE_ROI.probe);
    }
    return null;
  } catch (e) {
    return String(e);
  }
}
function loadLedger(ctx) {
  const raw = ctx.readData(BOND_CYCLE_LEDGER_FILE);
  if (!raw)
    return createEmptyBondCycleLedger();
  try {
    return normalizeBondCycleLedger(JSON.parse(raw));
  } catch (_e) {
    return createEmptyBondCycleLedger();
  }
}
function runBondCycle(ctx, opts) {
  ctx.log("info", `bond_cycle: action=${opts.action} allowed_servants=[${opts.allowedServants.join(",")}] rotate_candidates=[${opts.rotateCandidates.join(",")}] dreamfire_max=${opts.dreamfireMax} reserve=${opts.dreamfireReserve} stop_on_bond_ce=${opts.stopOnBondCe} max_battles=${opts.maxBattles}`);
  if (opts.action === "dreamfire" && opts.allowedServants.length === 0) {
    return { ok: false, outcome: "invalid_config", battlesDone: 0, actionsDone: 0, reason: "dreamfire 模式必须显式配置 bond_servants 白名单" };
  }
  if (opts.action === "rotate" && opts.rotateCandidates.length === 0) {
    return { ok: false, outcome: "invalid_config", battlesDone: 0, actionsDone: 0, reason: "rotate 模式必须显式配置 bond_rotate_candidates" };
  }
  const ledger = loadLedger(ctx);
  ctx.log("info", `bond_cycle: 账本已记录梦火使用 ${Object.keys(ledger.dreamfire).length} 名从者、轮换 ${ledger.rotations.length} 次`);
  const missing = probeBondCycleTemplates(ctx, opts.action);
  if (missing) {
    ctx.log("warn", `bond_cycle: 模板预检未通过（bond_cycle/* 待实机采集，fail-closed，不点击）：${missing}`);
    return { ok: false, outcome: "pending_templates", battlesDone: 0, actionsDone: 0, reason: missing };
  }
  const missingStop = probeBondStopTemplates(ctx);
  if (missingStop) {
    ctx.log("warn", `bond_cycle: bond_stop/* 模板预检未通过（fail-closed，不点击）：${missingStop}`);
    return { ok: false, outcome: "pending_templates", battlesDone: 0, actionsDone: 0, reason: missingStop };
  }
  ctx.log("warn", "bond_cycle: 模板预检通过，但梦火/轮换页面适配层尚未实机校准，骨架阶段不点击");
  return {
    ok: false,
    outcome: "pending_calibration",
    battlesDone: 0,
    actionsDone: 0,
    reason: "梦火续杯/羁绊轮换页面适配层待实机校准"
  };
}

// games/fgo/flows/bond_cycle/flow.ts
var flow = {
  run(ctx) {
    const opts = parseBondCycleOptions(ctx.options);
    const res = runBondCycle(ctx, opts);
    if (!res.ok) {
      ctx.fail(`flow:bond_cycle 未完成（${res.outcome}）${res.reason ? ": " + res.reason : ""}`);
    }
    ctx.log("info", `flow:bond_cycle 完成 outcome=${res.outcome} battles=${res.battlesDone} actions=${res.actionsDone}`);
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
