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

// games/fgo/flows/prism_shop/flow.ts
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
function mergePurchaseRules(rules) {
  const order = [];
  const maxByKey = {};
  for (const rule of rules) {
    const key = rule.key.trim().toLowerCase();
    if (!key)
      continue;
    const qty = Number.isFinite(rule.maxQuantity) ? Math.max(0, Math.trunc(rule.maxQuantity)) : 0;
    if (maxByKey[key] === undefined) {
      order.push(key);
      maxByKey[key] = qty;
    } else if (qty > maxByKey[key]) {
      maxByKey[key] = qty;
    }
  }
  return order.map((key) => ({ key, maxQuantity: maxByKey[key] }));
}
function nonNegInt(n, def) {
  if (n === undefined || n === null || !Number.isFinite(n))
    return def;
  return Math.max(0, Math.trunc(n));
}
function planWhitelistPurchases(quote, rules, opts) {
  if (quote.balance === null || !Number.isFinite(quote.balance) || quote.balance < 0) {
    return { ok: false, items: [], totalCost: 0, error: "balance_unknown" };
  }
  const reserve = nonNegInt(opts?.reserveBalance, 0);
  const maxTotal = nonNegInt(opts?.maxTotalCost, 0);
  let spendableByBalance = Math.max(0, Math.trunc(quote.balance) - reserve);
  let spendableByTotal = maxTotal > 0 ? maxTotal : Number.POSITIVE_INFINITY;
  const items = [];
  let totalCost = 0;
  for (const rule of mergePurchaseRules(rules)) {
    const maxQty = Math.max(0, Math.trunc(rule.maxQuantity));
    const already = nonNegInt(opts?.alreadyPurchased?.[rule.key], 0);
    const product = quote.products.find((p) => p.key === rule.key);
    if (!product) {
      items.push({
        key: rule.key,
        label: rule.key,
        quantity: 0,
        unitPrice: 0,
        totalCost: 0,
        reason: "product_not_found"
      });
      continue;
    }
    const label = product.label || rule.key;
    if (product.unitPrice === null || !Number.isFinite(product.unitPrice) || product.unitPrice <= 0) {
      items.push({ key: rule.key, label, quantity: 0, unitPrice: 0, totalCost: 0, reason: "price_unknown" });
      continue;
    }
    const unitPrice = Math.trunc(product.unitPrice);
    if (product.remaining === null || !Number.isFinite(product.remaining) || product.remaining < 0) {
      items.push({
        key: rule.key,
        label,
        quantity: 0,
        unitPrice,
        totalCost: 0,
        reason: "stock_unknown"
      });
      continue;
    }
    if (product.soldOut || Math.trunc(product.remaining) <= 0) {
      items.push({ key: rule.key, label, quantity: 0, unitPrice, totalCost: 0, reason: "sold_out" });
      continue;
    }
    const monthlyLeft = Math.max(0, maxQty - already);
    if (monthlyLeft <= 0) {
      items.push({ key: rule.key, label, quantity: 0, unitPrice, totalCost: 0, reason: "month_limit" });
      continue;
    }
    let qty = Math.min(monthlyLeft, Math.trunc(product.remaining));
    qty = Math.min(qty, Math.floor(spendableByBalance / unitPrice));
    if (spendableByTotal !== Number.POSITIVE_INFINITY) {
      qty = Math.min(qty, Math.floor(spendableByTotal / unitPrice));
    }
    if (qty <= 0) {
      items.push({
        key: rule.key,
        label,
        quantity: 0,
        unitPrice,
        totalCost: 0,
        reason: "budget_or_balance"
      });
      continue;
    }
    const cost = qty * unitPrice;
    spendableByBalance -= cost;
    if (spendableByTotal !== Number.POSITIVE_INFINITY)
      spendableByTotal -= cost;
    totalCost += cost;
    items.push({ key: rule.key, label, quantity: qty, unitPrice, totalCost: cost, reason: "planned" });
  }
  return { ok: true, items, totalCost };
}
function monthKeyFromDate(d) {
  const y = d.getFullYear();
  const m = d.getMonth() + 1;
  return `${y}-${m < 10 ? "0" + String(m) : String(m)}`;
}
function createEmptyShopLedger() {
  return { version: 1, months: {} };
}
function safeInt(v) {
  return typeof v === "number" && Number.isFinite(v) && v > 0 ? Math.trunc(v) : 0;
}
function normalizeShopLedger(raw) {
  if (!raw || typeof raw !== "object")
    return createEmptyShopLedger();
  const obj = raw;
  const monthsRaw = obj.months;
  if (!monthsRaw || typeof monthsRaw !== "object")
    return createEmptyShopLedger();
  const months = {};
  for (const month of Object.keys(monthsRaw)) {
    if (!/^\d{4}-\d{2}$/.test(month))
      continue;
    const m = monthsRaw[month];
    if (!m || typeof m !== "object")
      continue;
    const mo = m;
    const purchased = {};
    const p = mo.purchased;
    if (p && typeof p === "object") {
      for (const k of Object.keys(p)) {
        const n = safeInt(p[k]);
        if (n > 0)
          purchased[k] = n;
      }
    }
    months[month] = { purchased, spent: safeInt(mo.spent) };
  }
  return { version: 1, months };
}
function getMonthLedger(ledger, month) {
  const m = ledger.months[month];
  return m ?? { purchased: {}, spent: 0 };
}

// games/fgo/flows/_shared/prism_shop.ts
var PRISM_SHOP_LEDGER_FILE = "prism_shop_ledger.json";
var PRISM_SHOP_PRODUCTS = [
  { key: "storm_pod", label: "风暴罐", aliases: ["风暴罐", "storm pod", "storm_pod"] },
  { key: "ticket", label: "呼符", aliases: ["呼符", "ticket"] },
  { key: "footprint", label: "兽之足迹", aliases: ["兽之足迹", "兽足", "footprint"] },
  { key: "dreamfire", label: "迦勒底梦火", aliases: ["迦勒底梦火", "梦火", "dreamfire"] },
  { key: "lore", label: "传承结晶", aliases: ["传承结晶", "lore"] }
];
function resolvePrismProductKey(raw) {
  const t = raw.trim().toLowerCase();
  for (const p of PRISM_SHOP_PRODUCTS) {
    if (p.key === t)
      return p.key;
    for (const a of p.aliases) {
      if (a.toLowerCase() === t)
        return p.key;
    }
  }
  return null;
}
function parsePrismShopOptions(raw) {
  const itemsText = asStr(raw.items, "storm_pod:1");
  const parsed = parsePurchaseRules(itemsText);
  const rules = [];
  const errors = [...parsed.errors];
  for (const rule of parsed.rules) {
    const canonical = resolvePrismProductKey(rule.key);
    if (!canonical) {
      errors.push(`未登记的商品白名单: ${rule.key}`);
      continue;
    }
    rules.push({ key: canonical, maxQuantity: rule.maxQuantity });
  }
  return {
    itemsText,
    rules: mergePurchaseRules(rules),
    ruleErrors: errors,
    maxTotalPrism: Math.max(0, asInt(raw.max_total_prism, 0)),
    reservePrism: Math.max(0, asInt(raw.reserve_prism, 0)),
    dryRun: asBool(raw.dry_run, true),
    maxScrolls: Math.max(0, asInt(raw.max_scrolls, 24))
  };
}
var PRISM_SHOP_TMPL = {
  entry: "prism_shop/entry",
  pageTitle: "prism_shop/page_title",
  productCard: "prism_shop/product_card",
  quantityDialogTitle: "prism_shop/quantity_dialog_title",
  confirmButton: "prism_shop/confirm_button",
  cancelButton: "prism_shop/cancel_button",
  successClose: "prism_shop/success_close",
  soldOutBadge: "prism_shop/sold_out_badge",
  balanceLabel: "prism_shop/balance_label"
};
var PRISM_SHOP_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 },
  list: { x: 560, y: 80, w: 680, h: 560 },
  balance: { x: 260, y: 640, w: 160, h: 50 }
};
var PRISM_SHOP_TH = {
  ui: 0.08
};
function loadLedger(ctx) {
  const raw = ctx.readData(PRISM_SHOP_LEDGER_FILE);
  if (!raw)
    return createEmptyShopLedger();
  try {
    return normalizeShopLedger(JSON.parse(raw));
  } catch (_e) {
    return createEmptyShopLedger();
  }
}
function probeTemplates(ctx) {
  try {
    ctx.refresh();
    ctx.match(PRISM_SHOP_TMPL.entry, PRISM_SHOP_TH.ui, PRISM_SHOP_ROI.probe);
  } catch (e) {
    return String(e);
  }
  return null;
}
function readPrismShopQuote(_ctx, _keys) {
  return null;
}
function runPrismShop(ctx, opts) {
  const month = monthKeyFromDate(new Date);
  const ledger = loadLedger(ctx);
  const monthLedger = getMonthLedger(ledger, month);
  ctx.log("info", `prism_shop: month=${month} items="${opts.itemsText}" rules=${opts.rules.map((r) => `${r.key}:${r.maxQuantity}`).join(",") || "(none)"} max_total_prism=${opts.maxTotalPrism} reserve_prism=${opts.reservePrism} dry_run=${opts.dryRun}`);
  ctx.log("info", `prism_shop: 本月已购 ${Object.keys(monthLedger.purchased).length} 项，已花费魔力棱镜 ${monthLedger.spent}`);
  if (opts.ruleErrors.length > 0) {
    ctx.log("error", `prism_shop: 配置错误: ${opts.ruleErrors.join("; ")}`);
    return { ok: false, outcome: "invalid_config", reason: opts.ruleErrors.join("; ") };
  }
  if (opts.rules.length === 0) {
    return { ok: false, outcome: "invalid_config", reason: "白名单为空（items 未配置任何商品）" };
  }
  const missing = probeTemplates(ctx);
  if (missing) {
    if (opts.dryRun) {
      ctx.log("info", `prism_shop: dry_run（prism_shop/ 模板待实机采集，仅验证配置与账本，不读取商店报价、不点击）: ${missing}`);
      return { ok: true, outcome: "dry_run", reason: "templates_pending_quote_unavailable" };
    }
    ctx.log("warn", `prism_shop: 模板预检未通过（prism_shop/* 待实机采集，fail-closed，不点击）：${missing}`);
    return { ok: false, outcome: "pending_templates", reason: missing };
  }
  const quote = readPrismShopQuote(ctx, opts.rules.map((r) => r.key));
  if (!quote) {
    ctx.log("warn", "prism_shop: 商店报价读取适配器尚未实机校准，骨架阶段停止且不点击");
    return { ok: false, outcome: "pending_calibration", reason: "prism_shop 报价/购买适配层待实机校准" };
  }
  const plan = planWhitelistPurchases(quote, opts.rules, {
    maxTotalCost: opts.maxTotalPrism,
    reserveBalance: opts.reservePrism,
    alreadyPurchased: monthLedger.purchased
  });
  if (!plan.ok) {
    ctx.log("warn", `prism_shop: 购买规划失败（fail-closed）: ${plan.error ?? "unknown"}`);
    return { ok: false, outcome: "failed", reason: plan.error };
  }
  for (const item of plan.items) {
    ctx.log("info", `prism_shop: ${item.label}(${item.key}) 计划 ${item.quantity} 个 × ${item.unitPrice} = ${item.totalCost}（${item.reason}）`);
  }
  if (opts.dryRun) {
    return { ok: true, outcome: "dry_run", plannedCost: plan.totalCost };
  }
  const buyable = plan.items.filter((i) => i.quantity > 0);
  if (buyable.length === 0) {
    ctx.log("info", "prism_shop: 没有满足预算/库存/月限度的可购买项，幂等结束");
    return { ok: true, outcome: "skipped", plannedCost: 0 };
  }
  ctx.log("warn", "prism_shop: 购买执行适配层尚未实机校准，骨架阶段不执行确认点击、不写账本");
  return { ok: false, outcome: "pending_calibration", plannedCost: plan.totalCost, reason: "purchase_adapter_pending" };
}

// games/fgo/flows/prism_shop/flow.ts
var flow = {
  run(ctx) {
    const opts = parsePrismShopOptions(ctx.options);
    const res = runPrismShop(ctx, opts);
    if (!res.ok) {
      ctx.fail(`flow:prism_shop 未完成（${res.outcome}）${res.reason ? ": " + res.reason : ""}`);
    }
    ctx.log("info", `flow:prism_shop 完成 outcome=${res.outcome} planned_cost=${res.plannedCost ?? 0}`);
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
