import type { FlowContext, Rect } from "../../types/fgo";
import { asBool, asInt, asStr } from "./opts";
import {
  createEmptyShopLedger,
  getMonthLedger,
  mergePurchaseRules,
  monthKeyFromDate,
  normalizeShopLedger,
  parsePurchaseRules,
  planWhitelistPurchases,
  type PurchaseRule,
  type ShopLedger,
  type ShopQuote,
} from "./shop_plan";

// 达·芬奇工房 魔力棱镜商店白名单购买（TS 骨架，参考达·芬奇工房 cn_storm_pod_shop 的报价/单次确认/账本思路）。
// - 先支持风暴罐补货，白名单可显式追加呼符/兽足/梦火等固定商品；
// - 余额/库存/价格不明不买；默认 dry_run=true，关闭前必须显式传 dry_run=false；
// - 账本 prism_shop_ledger.json 按自然月幂等累计，只在购买确认成功后写入；
// - 缺 prism_shop/ 模板时非 dry_run 预检 fail-closed，不点击。
// 使用方 flow.json 的 capabilities.templates 需包含 "prism_shop/"，data 含 "prism_shop_ledger.json"，ocr=true。

export const PRISM_SHOP_LEDGER_FILE = "prism_shop_ledger.json";

export interface PrismProductDef {
  readonly key: string;
  readonly label: string;
  readonly aliases: readonly string[];
}

/** 固定白名单商品表（key 为账本/配置键；展示名用于 OCR/模板匹配参考，价格与库存一律实读）。 */
export const PRISM_SHOP_PRODUCTS: readonly PrismProductDef[] = [
  { key: "storm_pod", label: "风暴罐", aliases: ["风暴罐", "storm pod", "storm_pod"] },
  { key: "ticket", label: "呼符", aliases: ["呼符", "ticket"] },
  { key: "footprint", label: "兽之足迹", aliases: ["兽之足迹", "兽足", "footprint"] },
  { key: "dreamfire", label: "迦勒底梦火", aliases: ["迦勒底梦火", "梦火", "dreamfire"] },
  { key: "lore", label: "传承结晶", aliases: ["传承结晶", "lore"] },
];

export function resolvePrismProductKey(raw: string): string | null {
  const t = raw.trim().toLowerCase();
  for (const p of PRISM_SHOP_PRODUCTS) {
    if (p.key === t) return p.key;
    for (const a of p.aliases) {
      if (a.toLowerCase() === t) return p.key;
    }
  }
  return null;
}

export interface PrismShopOptions {
  readonly itemsText: string;
  readonly rules: readonly PurchaseRule[];
  readonly ruleErrors: readonly string[];
  readonly maxTotalPrism: number;
  readonly reservePrism: number;
  readonly dryRun: boolean;
  readonly maxScrolls: number;
}

export function parsePrismShopOptions(raw: Record<string, unknown>): PrismShopOptions {
  const itemsText = asStr(raw.items, "storm_pod:1");
  const parsed = parsePurchaseRules(itemsText);
  const rules: PurchaseRule[] = [];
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
    maxScrolls: Math.max(0, asInt(raw.max_scrolls, 24)),
  };
}

export const PRISM_SHOP_TMPL = {
  /** 主界面「商店/达·芬奇工房」入口。 */
  entry: "prism_shop/entry",
  /** 魔力棱镜交换页标题（静态 UI 模板）。 */
  pageTitle: "prism_shop/page_title",
  /** 商品卡片行锚点（用于定位可点击商品区域）。 */
  productCard: "prism_shop/product_card",
  /** 数量确认弹窗标题与确认/取消按钮。 */
  quantityDialogTitle: "prism_shop/quantity_dialog_title",
  confirmButton: "prism_shop/confirm_button",
  cancelButton: "prism_shop/cancel_button",
  /** 购买成功弹窗关闭按钮。 */
  successClose: "prism_shop/success_close",
  /** 售罄/已达上限角标。 */
  soldOutBadge: "prism_shop/sold_out_badge",
  /** 余额区锚点（实际数字由动态 OCR 读取）。 */
  balanceLabel: "prism_shop/balance_label",
} as const;

export const PRISM_SHOP_ROI = {
  probe: { x: 80, y: 60, w: 1120, h: 600 } as Rect,
  list: { x: 560, y: 80, w: 680, h: 560 } as Rect,
  balance: { x: 260, y: 640, w: 160, h: 50 } as Rect,
} as const;

export const PRISM_SHOP_TH = {
  /** 待实机正/负样本对拍后校准（SQDIFF_NORMED）。 */
  ui: 0.08,
} as const;

export type PrismShopOutcome =
  | "pending_templates"
  | "pending_calibration"
  | "invalid_config"
  | "dry_run"
  | "completed"
  | "skipped"
  | "failed";

export interface PrismShopRunResult {
  readonly ok: boolean;
  readonly outcome: PrismShopOutcome;
  readonly plannedCost?: number;
  readonly reason?: string;
}

function loadLedger(ctx: FlowContext): ShopLedger {
  const raw = ctx.readData(PRISM_SHOP_LEDGER_FILE);
  if (!raw) return createEmptyShopLedger();
  try {
    return normalizeShopLedger(JSON.parse(raw));
  } catch (_e) {
    return createEmptyShopLedger();
  }
}

function probeTemplates(ctx: FlowContext): string | null {
  try {
    ctx.refresh();
    ctx.match(PRISM_SHOP_TMPL.entry, PRISM_SHOP_TH.ui, PRISM_SHOP_ROI.probe);
  } catch (e) {
    return String(e);
  }
  return null;
}

/**
 * 骨架阶段页面适配占位：实机模板与导航校准后在此实现
 * 商店导航 → 定位白名单商品 → 读余额/库存/价格生成 ShopQuote → 确认弹窗 → 成功复核 → 返回新报价。
 * 未完成前返回 null，由上层 fail-closed 停止，绝不点击。
 */
export function readPrismShopQuote(_ctx: FlowContext, _keys: readonly string[]): ShopQuote | null {
  return null;
}

/** 骨架入口：校验配置 + 读账本 + 模板预检；未校准前只做 dry_run，不点击。 */
export function runPrismShop(ctx: FlowContext, opts: PrismShopOptions): PrismShopRunResult {
  const month = monthKeyFromDate(new Date());
  const ledger = loadLedger(ctx);
  const monthLedger = getMonthLedger(ledger, month);
  ctx.log(
    "info",
    `prism_shop: month=${month} items="${opts.itemsText}" rules=${opts.rules.map((r) => `${r.key}:${r.maxQuantity}`).join(",") || "(none)"} max_total_prism=${opts.maxTotalPrism} reserve_prism=${opts.reservePrism} dry_run=${opts.dryRun}`,
  );
  ctx.log(
    "info",
    `prism_shop: 本月已购 ${Object.keys(monthLedger.purchased).length} 项，已花费魔力棱镜 ${monthLedger.spent}`,
  );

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
      ctx.log(
        "info",
        `prism_shop: dry_run（prism_shop/ 模板待实机采集，仅验证配置与账本，不读取商店报价、不点击）: ${missing}`,
      );
      return { ok: true, outcome: "dry_run", reason: "templates_pending_quote_unavailable" };
    }
    ctx.log("warn", `prism_shop: 模板预检未通过（prism_shop/* 待实机采集，fail-closed，不点击）：${missing}`);
    return { ok: false, outcome: "pending_templates", reason: missing };
  }

  // 模板存在后仍须按实机完成导航/报价/单次确认校准；先只做只读规划，绝不盲点。
  const quote = readPrismShopQuote(ctx, opts.rules.map((r) => r.key));
  if (!quote) {
    ctx.log("warn", "prism_shop: 商店报价读取适配器尚未实机校准，骨架阶段停止且不点击");
    return { ok: false, outcome: "pending_calibration", reason: "prism_shop 报价/购买适配层待实机校准" };
  }
  const plan = planWhitelistPurchases(quote, opts.rules, {
    maxTotalCost: opts.maxTotalPrism,
    reserveBalance: opts.reservePrism,
    alreadyPurchased: monthLedger.purchased,
  });
  if (!plan.ok) {
    ctx.log("warn", `prism_shop: 购买规划失败（fail-closed）: ${plan.error ?? "unknown"}`);
    return { ok: false, outcome: "failed", reason: plan.error };
  }
  for (const item of plan.items) {
    ctx.log(
      "info",
      `prism_shop: ${item.label}(${item.key}) 计划 ${item.quantity} 个 × ${item.unitPrice} = ${item.totalCost}（${item.reason}）`,
    );
  }
  if (opts.dryRun) {
    return { ok: true, outcome: "dry_run", plannedCost: plan.totalCost };
  }
  const buyable = plan.items.filter((i) => i.quantity > 0);
  if (buyable.length === 0) {
    ctx.log("info", "prism_shop: 没有满足预算/库存/月限度的可购买项，幂等结束");
    return { ok: true, outcome: "skipped", plannedCost: 0 };
  }
  // 写入账本必须发生在“画面确认购买成功”之后；骨架阶段尚未接入确认点击，保持 fail-closed。
  ctx.log("warn", "prism_shop: 购买执行适配层尚未实机校准，骨架阶段不执行确认点击、不写账本");
  return { ok: false, outcome: "pending_calibration", plannedCost: plan.totalCost, reason: "purchase_adapter_pending" };
}
