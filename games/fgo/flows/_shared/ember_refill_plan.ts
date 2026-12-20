// 种火补给闭环纯规划（无模板/OCR/native 依赖）。

export interface EmberRefillInput {
  /** 当前 AP；null 表示未识别。 */
  readonly ap: number | null;
  /** 单场种火本消耗 AP。 */
  readonly battleApCost: number;
  /** 当前可用苹果数量（仅 allowApples=true 时参与规划）。 */
  readonly applesLeft: number;
  /** 本次补给最多刷几场（必须为正）。 */
  readonly maxRuns: number;
  /** 本次补给最多消耗的等效 AP（<=0 不另设上限）。 */
  readonly maxApBudget?: number;
  /** 是否允许在 AP 不足时吃苹果。 */
  readonly allowApples?: boolean;
}

export interface EmberRefillPlan {
  readonly ok: boolean;
  readonly runs: number;
  readonly spendApples: number;
  readonly reason: string;
}

/** 从 OCR 文本解析 AP 数值（支持 "AP 123/140" / "行动力 5" / 纯数字行 / 全角数字与斜杠）；无法确认返回 null。 */
export function parseApNumber(text: string): number | null {
  const s = text
    .replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 0xff10 + 48))
    .replace(/／/g, "/")
    .replace(/\s+/g, " ")
    .trim();
  // 仅在明确的 AP/行动力 标签后读取，避免把 Lv.162 / QP 123456 等任意数字误当 AP。
  const labeled = s.match(/(?:^|[^A-Za-z])(?:AP|行动力)\s*[:：]?\s*(\d{1,4})(?:\s*\/\s*\d{1,4})?/i);
  const m = labeled ?? s.match(/^(\d{1,4})(?:\s*\/\s*\d{1,4})?$/);
  if (!m) return null;
  const n = Number.parseInt(m[1], 10);
  return Number.isFinite(n) && n >= 0 ? n : null;
}

/**
 * 纯规划：按当前 AP / 苹果 / 场次 / AP 预算计算可刷场次。
 * - AP 未识别：fail-closed 返回 ok=false（不猜 AP、不贸然吃苹果）；
 * - 仅在显式 allowApples=true 且 AP 不足时用苹果补齐，最多补到 maxRuns。
 */
export function planEmberRefill(input: EmberRefillInput): EmberRefillPlan {
  const cost = Math.max(1, Math.trunc(input.battleApCost));
  const maxRuns = Math.max(0, Math.trunc(input.maxRuns));
  if (maxRuns <= 0) return { ok: true, runs: 0, spendApples: 0, reason: "max_runs_zero" };
  if (input.ap === null || !Number.isFinite(input.ap) || input.ap < 0) {
    return { ok: false, runs: 0, spendApples: 0, reason: "ap_unknown" };
  }
  const ap = Math.trunc(input.ap);
  const budget = input.maxApBudget !== undefined && input.maxApBudget > 0 ? Math.trunc(input.maxApBudget) : 0;
  let allowedRuns = maxRuns;
  if (budget > 0) allowedRuns = Math.min(allowedRuns, Math.floor(budget / cost));
  if (allowedRuns <= 0) return { ok: true, runs: 0, spendApples: 0, reason: "ap_budget_exhausted" };

  let runs = Math.min(allowedRuns, Math.floor(ap / cost));
  let spendApples = 0;
  if (runs < allowedRuns) {
    const allowApples = input.allowApples === true;
    const applesLeft = Math.max(0, Math.trunc(input.applesLeft));
    if (allowApples && applesLeft > 0) {
      const extra = Math.min(allowedRuns - runs, applesLeft);
      runs += extra;
      spendApples = extra;
    }
  }
  if (runs <= 0) {
    return { ok: true, runs: 0, spendApples: 0, reason: "ap_or_apple_empty" };
  }
  return { ok: true, runs, spendApples, reason: spendApples > 0 ? "planned_with_apples" : "planned" };
}
