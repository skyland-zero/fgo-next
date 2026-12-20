// 通用商店白名单购买规划器（纯逻辑，无模板/OCR/native 依赖）。
// 供 flow:prism_shop 与 flow:event_quest 白名单商店复用：
// 只购买调用方明确列出的商品，余额/库存/价格不明或超预算一律不买；账本按自然月幂等累计。

export interface ShopProductQuote {
  readonly key: string;
  readonly label: string;
  /** 单价（商店货币，取整）；null/<=0 视为价格未识别。 */
  readonly unitPrice: number | null;
  /** 可购买剩余数量；null 视为库存未识别。 */
  readonly remaining: number | null;
  readonly soldOut: boolean;
}

export interface ShopQuote {
  /** 当前持有商店货币；null 视为余额未识别。 */
  readonly balance: number | null;
  readonly products: readonly ShopProductQuote[];
}

export interface PurchaseRule {
  readonly key: string;
  /** 本次（含本月已购）允许购买的最大总数量。 */
  readonly maxQuantity: number;
}

export interface WhitelistPurchaseOptions {
  /** 本次运行最多花费的总货币（<=0 表示不另设上限，仅受余额/保留约束）。 */
  readonly maxTotalCost?: number;
  /** 至少保留不动的货币余额。 */
  readonly reserveBalance?: number;
  /** 本自然月已购买数量（键为商品 key）。 */
  readonly alreadyPurchased?: Readonly<Record<string, number>>;
}

export interface PurchasePlanItem {
  readonly key: string;
  readonly label: string;
  readonly quantity: number;
  readonly unitPrice: number;
  readonly totalCost: number;
  readonly reason: string;
}

export interface PurchasePlan {
  readonly ok: boolean;
  readonly items: readonly PurchasePlanItem[];
  readonly totalCost: number;
  readonly error?: string;
}

/** 解析 "key:数量, key2:数量" 形式的购买白名单；支持中文/Unicode 商品名与全角冒号/数字；未知 key 由调用方校验。 */
export function parsePurchaseRules(text: string): { rules: PurchaseRule[]; errors: string[] } {
  const rules: PurchaseRule[] = [];
  const errors: string[] = [];
  const seen: Record<string, number> = {};
  const normalized = text.replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 0xff10 + 48));
  const parts = normalized
    .split(/[\s,，;；]+/)
    .map((s) => s.trim())
    .filter((s) => s.length > 0);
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
      // 同一商品重复配置取较大上限，避免误把多次条目叠加成超量购买。
      const idx = rules.findIndex((r) => r.key === key);
      const merged = Math.max(seen[key], qty);
      seen[key] = merged;
      if (idx >= 0) rules[idx] = { key, maxQuantity: merged };
      continue;
    }
    seen[key] = qty;
    rules.push({ key, maxQuantity: qty });
  }
  return { rules, errors };
}

/** 合并同 key 规则（取较大上限，保留首次出现顺序）；供别名归一化与防御性规划使用。 */
export function mergePurchaseRules(rules: readonly PurchaseRule[]): PurchaseRule[] {
  const order: string[] = [];
  const maxByKey: Record<string, number> = {};
  for (const rule of rules) {
    const key = rule.key.trim().toLowerCase();
    if (!key) continue;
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

function nonNegInt(n: number | undefined | null, def: number): number {
  if (n === undefined || n === null || !Number.isFinite(n)) return def;
  return Math.max(0, Math.trunc(n));
}

/**
 * 纯函数：根据商店报价、白名单与预算生成购买计划。
 * - 报价余额未知返回 ok=false；
 * - 单商品价格未知/库存未知不猜，数量记 0 并保留 reason；
 * - 同时受库存、本月剩余额度、余额-保留、本次总预算约束。
 */
export function planWhitelistPurchases(
  quote: ShopQuote,
  rules: readonly PurchaseRule[],
  opts?: WhitelistPurchaseOptions,
): PurchasePlan {
  if (quote.balance === null || !Number.isFinite(quote.balance) || quote.balance < 0) {
    return { ok: false, items: [], totalCost: 0, error: "balance_unknown" };
  }
  const reserve = nonNegInt(opts?.reserveBalance, 0);
  const maxTotal = nonNegInt(opts?.maxTotalCost, 0);
  let spendableByBalance = Math.max(0, Math.trunc(quote.balance) - reserve);
  let spendableByTotal = maxTotal > 0 ? maxTotal : Number.POSITIVE_INFINITY;
  const items: PurchasePlanItem[] = [];
  let totalCost = 0;

  // 同 key 多条规则必须合并，否则每条都会按同一 alreadyPurchased 独立计算额度而突破月限。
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
        reason: "product_not_found",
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
        reason: "stock_unknown",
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
        reason: "budget_or_balance",
      });
      continue;
    }
    const cost = qty * unitPrice;
    spendableByBalance -= cost;
    if (spendableByTotal !== Number.POSITIVE_INFINITY) spendableByTotal -= cost;
    totalCost += cost;
    items.push({ key: rule.key, label, quantity: qty, unitPrice, totalCost: cost, reason: "planned" });
  }
  return { ok: true, items, totalCost };
}

export interface ShopLedgerMonth {
  readonly purchased: Readonly<Record<string, number>>;
  readonly spent: number;
}

export interface ShopLedger {
  readonly version: number;
  readonly months: Readonly<Record<string, ShopLedgerMonth>>;
}

/** 本地自然月键 YYYY-MM。 */
export function monthKeyFromDate(d: Date): string {
  const y = d.getFullYear();
  const m = d.getMonth() + 1;
  return `${y}-${m < 10 ? "0" + String(m) : String(m)}`;
}

export function createEmptyShopLedger(): ShopLedger {
  return { version: 1, months: {} };
}

function safeInt(v: unknown): number {
  return typeof v === "number" && Number.isFinite(v) && v > 0 ? Math.trunc(v) : 0;
}

/** 宽容解析磁盘账本，只保留合法结构，避免坏文件导致异常购买。 */
export function normalizeShopLedger(raw: unknown): ShopLedger {
  if (!raw || typeof raw !== "object") return createEmptyShopLedger();
  const obj = raw as Record<string, unknown>;
  const monthsRaw = obj.months;
  if (!monthsRaw || typeof monthsRaw !== "object") return createEmptyShopLedger();
  const months: Record<string, ShopLedgerMonth> = {};
  for (const month of Object.keys(monthsRaw as Record<string, unknown>)) {
    if (!/^\d{4}-\d{2}$/.test(month)) continue;
    const m = (monthsRaw as Record<string, unknown>)[month];
    if (!m || typeof m !== "object") continue;
    const mo = m as Record<string, unknown>;
    const purchased: Record<string, number> = {};
    const p = mo.purchased;
    if (p && typeof p === "object") {
      for (const k of Object.keys(p as Record<string, unknown>)) {
        const n = safeInt((p as Record<string, unknown>)[k]);
        if (n > 0) purchased[k] = n;
      }
    }
    months[month] = { purchased, spent: safeInt(mo.spent) };
  }
  return { version: 1, months };
}

export function getMonthLedger(ledger: ShopLedger, month: string): ShopLedgerMonth {
  const m = ledger.months[month];
  return m ?? { purchased: {}, spent: 0 };
}

/** 记录一笔已由游戏画面确认成功的购买，返回新账本。 */
export function recordShopPurchase(
  ledger: ShopLedger,
  month: string,
  key: string,
  quantity: number,
  cost: number,
): ShopLedger {
  const qty = safeInt(quantity);
  const c = safeInt(cost);
  if (qty <= 0) return ledger;
  const cur = getMonthLedger(ledger, month);
  const purchased: Record<string, number> = { ...cur.purchased };
  purchased[key] = safeInt(purchased[key]) + qty;
  const months: Record<string, ShopLedgerMonth> = { ...ledger.months };
  months[month] = { purchased, spent: cur.spent + c };
  return { version: 1, months };
}
