import type { FlowContext, Rect } from "../../types/fgo";
import { asEnum, clamp } from "./opts";

// 风暴罐统一预算（TS 骨架）。
// - 纯规划函数用于所有消耗风暴罐的流程（白纸化地球 / 之后的 grand_duel 收敛）；
// - 罐数/消耗 0/1 不明确时一律不得进本（fail-closed）；
// - 每日登录 +3、上限 9；免费期（消耗 0）不扣罐，但仍受 runs/AP 约束。
// 使用方 flow.json 的 capabilities.templates 需包含 "storm_pod/"，且 ocr=true。

export const STORM_POD_CAP = 9;
export const STORM_POD_DAILY_GAIN = 3;

export const STORM_POD_POLICIES = ["any", "free_only", "min_pods"] as const;
export type StormPodPolicy = (typeof STORM_POD_POLICIES)[number];
export function parseStormPodPolicy(v: unknown, def: StormPodPolicy = "any"): StormPodPolicy {
  return asEnum(v, STORM_POD_POLICIES, def);
}

export const STORM_POD_COSTS = ["zero", "one", "unknown"] as const;
export type StormPodCost = (typeof STORM_POD_COSTS)[number];

/** 从 OCR 文本解析风暴罐数量（0~9），兼容全角数字与斜杠误读。 */
export function parsePodCount(text: string): number | null {
  const s = text
    .replace(/\s+/g, "")
    .replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 0xff10 + 48));
  const slash = s.match(/(\d+)\s*\/\s*9/);
  if (slash) {
    const n = Number.parseInt(slash[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= STORM_POD_CAP) return n;
  }
  const fuzzy = s.match(/^(\d)[\/\\|lI1]9$/);
  if (fuzzy) {
    const n = Number.parseInt(fuzzy[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= STORM_POD_CAP) return n;
  }
  const plain = s.match(/^(\d)$/);
  if (plain) {
    const n = Number.parseInt(plain[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= STORM_POD_CAP) return n;
  }
  return null;
}

export interface StormPodBudgetInput {
  readonly held: number | null;
  readonly cost: StormPodCost;
  readonly policy: StormPodPolicy;
  /** min_pods：非免罐期要求当前持有数量 >= minPods 才开刷。 */
  readonly minPods?: number;
  /** 至少保留不动的罐数（仅非免罐期生效）。 */
  readonly reservePods?: number;
  /** 计划场次，0 = 直到预算/罐/AP 用尽。 */
  readonly requestedRuns: number;
}

export interface StormPodBudgetPlan {
  /** 允许执行场次；0 且 skip=false 只在 requestedRuns=0 且无消耗限制时出现（由 AP/外层停止）。 */
  readonly allowedRuns: number;
  readonly spendPods: number;
  readonly freeRuns: number;
  readonly remainingPods: number | null;
  readonly skip: boolean;
  readonly reason: string;
}

/** 纯函数：根据持有罐数、消耗 0/1、策略与保留底线计算可执行场次。 */
export function planStormPodBudget(input: StormPodBudgetInput): StormPodBudgetPlan {
  const requested = Math.max(0, Math.trunc(input.requestedRuns));
  const reserve = clamp(Math.trunc(input.reservePods ?? 0), 0, STORM_POD_CAP);
  const minPods = Math.max(0, Math.trunc(input.minPods ?? 0));
  const held = input.held;

  const fail = (reason: string): StormPodBudgetPlan => ({
    allowedRuns: 0,
    spendPods: 0,
    freeRuns: 0,
    remainingPods: held,
    skip: true,
    reason,
  });

  if (input.cost === "unknown") return fail("pod_cost_unknown");

  if (input.cost === "zero") {
    return {
      allowedRuns: requested,
      spendPods: 0,
      freeRuns: requested,
      remainingPods: held,
      skip: false,
      reason: "free_period",
    };
  }

  if (input.policy === "free_only") return fail("not_free_period");
  if (held === null || !Number.isFinite(held)) return fail("pod_count_unknown");
  const count = Math.trunc(held);
  if (count < 0 || count > STORM_POD_CAP) return fail(`pod_count_out_of_range:${count}`);
  if (input.policy === "min_pods" && count < minPods) {
    return { ...fail("below_min_pods"), remainingPods: count };
  }
  const usable = Math.max(0, count - reserve);
  if (usable <= 0) return { ...fail("reserve_kept"), remainingPods: count };
  const allowed = requested === 0 ? usable : Math.min(requested, usable);
  if (allowed <= 0) return { ...fail("no_budget"), remainingPods: count };
  return {
    allowedRuns: allowed,
    spendPods: allowed,
    freeRuns: 0,
    remainingPods: count - allowed,
    skip: false,
    reason: "allowed",
  };
}

export const STORM_POD_TMPL = {
  hudIcon: "storm_pod/hud_icon",
} as const;

export const STORM_POD_ROI = {
  /** 初值参考 grand_duel 的风暴罐 HUD 位置；白纸化地球页面 ROI 待实机校准。 */
  hud: { x: 300, y: 640, w: 100, h: 65 } as Rect,
} as const;

export const STORM_POD_TH = {
  /** 待实机校准。 */
  icon: 0.05,
} as const;

export interface StormPodReadResult {
  readonly ok: boolean;
  readonly count: number | null;
  readonly reason?: string;
}

/** 读取当前帧风暴罐持有数（只读，无点击）；模板缺失/图标或数字无法识别返回 ok=false。 */
export function readStormPodCount(ctx: FlowContext): StormPodReadResult {
  try {
    ctx.refresh();
    const icon = ctx.match(STORM_POD_TMPL.hudIcon, STORM_POD_TH.icon, STORM_POD_ROI.hud);
    if (!icon) return { ok: false, count: null, reason: "hud_icon_not_found" };
    const roi: Rect = {
      x: Math.min(1260, Math.max(0, icon.x + Math.floor(icon.w / 2) - 1)),
      y: Math.max(0, icon.y - Math.floor(icon.h / 2)),
      w: 48,
      h: 28,
    };
    if (roi.x + roi.w > 1280) roi.w = 1280 - roi.x;
    if (roi.w <= 10) return { ok: false, count: null, reason: "hud_text_roi_invalid" };
    const txt = ctx.ocr(roi);
    const n = parsePodCount(txt);
    if (n === null) return { ok: false, count: null, reason: `pod_count_unreadable:${txt}` };
    return { ok: true, count: n };
  } catch (e) {
    return { ok: false, count: null, reason: `templates_pending_or_error:${String(e)}` };
  }
}
