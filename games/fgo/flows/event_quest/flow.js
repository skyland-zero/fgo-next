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

// games/fgo/flows/event_quest/flow.ts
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
function asEnum(v, allowed, def) {
  if (typeof v === "string" && allowed.indexOf(v) >= 0)
    return v;
  return def;
}

// games/fgo/flows/_shared/shop_plan.ts
function parsePurchaseRules(text) {
  const rules = [];
  const errors = [];
  const seen = {};
  const normalized = text.replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65296 + 48));
  const parts = normalized.split(/[\s,，;；]+/).map((s) => s.trim()).filter((s) => s.length > 0);
  for (const part of parts) {
    const m = part.match(/^([^\s,，;；:=：＝]+)(?:[:=：＝](\d+))?$/);
    if (!m) {
      errors.push(`非法条目: ${part}`);
      continue;
    }
    const key = m[1].toLowerCase();
    const qty = m[2] === undefined ? 1 : Number.parseInt(m[2], 10);
    if (!Number.isFinite(qty) || qty <= 0) {
      errors.push(`数量必须为正整数: ${part}`);
      continue;
    }
    if (seen[key] !== undefined) {
      const idx = rules.findIndex((r) => r.key === key);
      const merged = Math.max(seen[key], qty);
      seen[key] = merged;
      if (idx >= 0)
        rules[idx] = { key, maxQuantity: merged };
      continue;
    }
    seen[key] = qty;
    rules.push({ key, maxQuantity: qty });
  }
  return { rules, errors };
}

// games/fgo/flows/_shared/event_quest.ts
var EVENT_QUEST_PRESETS = ["generic", "hell_trial", "raid"];
function parseEventQuestOptions(raw) {
  const shopItemsText = asStr(raw.shop_items, "");
  const shopParsed = parsePurchaseRules(shopItemsText);
  return {
    eventPreset: asEnum(raw.event_preset, EVENT_QUEST_PRESETS, "generic"),
    questId: Math.max(0, asInt(raw.quest_id, 0)),
    questTitle: asStr(raw.quest_title, "").trim(),
    runs: Math.max(0, asInt(raw.runs, 1)),
    apples: Math.max(0, asInt(raw.apples, 0)),
    appleKind: asInt(raw.apple_kind, 0),
    claimEventMissions: asBool(raw.claim_event_missions, true),
    claimRewardBoard: asBool(raw.claim_reward_board, true),
    claimEventShop: asBool(raw.claim_event_shop, false),
    shopItemsText,
    shopRules: shopParsed.rules,
    shopRuleErrors: shopParsed.errors,
    maxShopCurrency: Math.max(0, asInt(raw.max_shop_currency, 0)),
    reserveCurrency: Math.max(0, asInt(raw.reserve_currency, 0)),
    shopDryRun: asBool(raw.shop_dry_run, true),
    dryRun: asBool(raw.dry_run, false),
    strategy: asStr(raw.strategy, "auto"),
    battleProfile: asStr(raw.battle_profile, "fast"),
    maxTurn: Math.max(1, asInt(raw.max_turn, 40)),
    config: asStr(raw.config, ""),
    plan: asStr(raw.plan, ""),
    battlePreset: asStr(raw.battle_preset, ""),
    skills: asStr(raw.skills, ""),
    supportTemplate: asStr(raw.support_template, ""),
    formationMode: asStr(raw.formation_mode, "smart"),
    formationId: asStr(raw.formation_id, "1"),
    formationFallbackAuto: asBool(raw.formation_fallback_auto, false),
    formationFallbackBuiltin: asBool(raw.formation_fallback_builtin, false),
    settleMs: Math.max(1e4, asInt(raw.settle_ms, 60000))
  };
}
var EVENT_QUEST_TMPL = {
  entryAnchor: "event_quest/entry_anchor",
  pageAnchor: "event_quest/page_anchor",
  missionEntry: "event_quest/mission_entry",
  claimButton: "event_quest/claim_button",
  claimAllButton: "event_quest/claim_all_button",
  questLocked: "event_quest/quest_locked"
};
var EVENT_QUEST_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 },
  attackBtn: { x: 1155, y: 635, w: 55, h: 47 }
};
var EVENT_QUEST_TH = {
  ui: 0.08
};
function probeEventQuest(ctx, opts) {
  if (opts.questId <= 0 && !opts.questTitle) {
    return {
      ok: false,
      reason: "missing_target",
      detail: "需提供 quest_id 或 quest_title 以定位活动关卡"
    };
  }
  try {
    ctx.refresh();
    ctx.match(EVENT_QUEST_TMPL.pageAnchor, EVENT_QUEST_TH.ui, EVENT_QUEST_ROI.probe);
  } catch (e) {
    return { ok: false, reason: "templates_pending", detail: String(e) };
  }
  return {
    ok: false,
    reason: "calibration_pending",
    detail: "活动入口/任务页/活动选关适配器待按当期活动实机校准"
  };
}
function runEventQuest(ctx, opts) {
  ctx.log("info", `event_quest: preset=${opts.eventPreset} quest_id=${opts.questId} quest_title="${opts.questTitle}" runs=${opts.runs} strategy=${opts.strategy} profile=${opts.battleProfile} apples=${opts.apples} dry_run=${opts.dryRun}`);
  const ready = probeEventQuest(ctx, opts);
  if (!ready.ok) {
    if (ready.reason === "templates_pending") {
      ctx.log("warn", `event_quest: 活动模板预检未通过（待实机采集 event_quest/ 模板，fail-closed）：${ready.detail ?? ""}`);
      return { ok: false, outcome: "pending_templates", battlesDone: 0, reason: ready.detail };
    }
    if (ready.reason === "calibration_pending") {
      ctx.log("warn", `event_quest: ${ready.detail ?? "活动适配器待实机校准"}，骨架阶段不点击`);
      return { ok: false, outcome: "pending_calibration", battlesDone: 0, reason: ready.detail };
    }
    return { ok: false, outcome: "failed", battlesDone: 0, reason: ready.detail };
  }
  return { ok: false, outcome: "pending_calibration", battlesDone: 0, reason: ready.detail };
}

// games/fgo/flows/event_quest/flow.ts
var flow = {
  run(ctx) {
    const opts = parseEventQuestOptions(ctx.options);
    const res = runEventQuest(ctx, opts);
    if (!res.ok) {
      ctx.fail(`flow:event_quest 未完成（${res.outcome}）${res.reason ? ": " + res.reason : ""}`);
    }
    ctx.log("info", `flow:event_quest 完成 outcome=${res.outcome} battles=${res.battlesDone}`);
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
