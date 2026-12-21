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

// games/fgo/flows/craft_essence/flow.ts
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
function asEnum(v, allowed, def) {
  if (typeof v === "string" && allowed.indexOf(v) >= 0)
    return v;
  return def;
}
function clamp(n, min, max) {
  if (n < min)
    return min;
  if (n > max)
    return max;
  return n;
}

// games/fgo/flows/_shared/craft_essence.ts
var CRAFT_ESSENCE_MODES = ["fast", "qp_efficient"];
var CRAFT_ESSENCE_RULES = {
  bombRarity: 1,
  bombLimitBreak: 4,
  bombMaxLevel: 50,
  materialRarities: [1, 2],
  packetRarities: [1],
  packetMaxLevels: [20, 30, 40, 50],
  maxPacketsPerTransfer: 20,
  qpEfficientBombCount: 8
};
function parseCraftEssenceOptions(raw) {
  return {
    mode: asEnum(raw.mode, CRAFT_ESSENCE_MODES, "fast"),
    targetLevel: clamp(asInt(raw.target_level, 50), 1, CRAFT_ESSENCE_RULES.bombMaxLevel),
    maxRounds: Math.max(1, asInt(raw.max_rounds, 1)),
    dryRun: asBool(raw.dry_run, true)
  };
}
var CRAFT_ESSENCE_TMPL = {
  entry: "craft_essence/entry",
  enhanceTitle: "craft_essence/enhance_title",
  targetRow: "craft_essence/target_row",
  filterOneStar: "craft_essence/filter_1star",
  filterUnstrengthened: "craft_essence/filter_unstrengthened",
  sortButton: "craft_essence/sort_btn",
  lockedBadge: "craft_essence/locked_badge",
  selectButton: "craft_essence/select_btn",
  recommendButton: "craft_essence/recommend_btn",
  confirmButton: "craft_essence/confirm_btn",
  resultClose: "craft_essence/result_close"
};
var CRAFT_ESSENCE_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 }
};
var CRAFT_ESSENCE_TH = {
  ui: 0.08
};
function runCraftEssence(ctx, opts) {
  ctx.log("info", `craft_essence: mode=${opts.mode} target_level=${opts.targetLevel} max_rounds=${opts.maxRounds} dry_run=${opts.dryRun}（TS 骨架，战斗无关）`);
  let probeError = "";
  try {
    ctx.match(CRAFT_ESSENCE_TMPL.entry, CRAFT_ESSENCE_TH.ui, CRAFT_ESSENCE_ROI.probe);
  } catch (e) {
    probeError = String(e);
  }
  if (probeError) {
    ctx.log("warn", `craft_essence: 模板预检未通过（待实机采集 craft_essence/ 模板，fail-closed，不点击）：${probeError}`);
    return {
      ok: false,
      outcome: "pending_templates",
      reason: "craft_essence/entry 等模板待实机采集"
    };
  }
  ctx.log("warn", "craft_essence: 模板预检通过，但礼装选择/强化适配层尚未实机校准，骨架阶段停止且不点击");
  return {
    ok: false,
    outcome: "pending_calibration",
    reason: "概念礼装强化页面适配层待实机校准"
  };
}

// games/fgo/flows/craft_essence/flow.ts
var flow = {
  run(ctx) {
    const opts = parseCraftEssenceOptions(ctx.options);
    const res = runCraftEssence(ctx, opts);
    if (!res.ok) {
      ctx.fail(`flow:craft_essence 未执行（${res.outcome}）${res.reason ? ": " + res.reason : ""}`);
    }
    ctx.log("info", `flow:craft_essence 完成 outcome=${res.outcome}`);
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
