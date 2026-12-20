// 战后结算统计与掉落计数停纯逻辑（无模板/OCR/native 依赖）。
// 掉落名称/数量来自动态 OCR；静态页面仍由 settle/ 与 drop_tracker/ 模板驱动。

export interface DropEntry {
  readonly name: string;
  readonly count: number;
}

export interface DropStopRule {
  readonly name: string;
  readonly minCount: number;
}

export interface DropStopRuleParseResult {
  readonly rules: DropStopRule[];
  readonly errors: string[];
}

export interface SettlementStats {
  readonly version: number;
  readonly battles: number;
  readonly totals: Readonly<Record<string, number>>;
  readonly updatedAt?: string;
}

export function createEmptySettlementStats(): SettlementStats {
  return { version: 1, battles: 0, totals: {} };
}

function normalizeName(raw: string): string {
  return raw
    .replace(/[×xX*]\s*\d+\s*$/g, "")
    .replace(/\s+/g, " ")
    .trim();
}

/**
 * 从战利品页 OCR 行解析掉落条目（"凶骨 ×3" / "凶骨 x 3" / "凶骨 3"）。
 * 过滤明显 UI 文案；同名条目在单场内合并。
 */
export function parseDropLines(lines: readonly string[]): DropEntry[] {
  const out: DropEntry[] = [];
  const byName: Record<string, number> = {};
  for (const raw of lines) {
    const s = raw.replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 0xff10 + 48)).trim();
    if (!s) continue;
    if (/合计|总计|报酬|获得|战利品|经验|羁绊|QP/i.test(s)) continue;
    let m = s.match(/^(.+?)\s*[×xX*]\s*(\d{1,5})$/);
    if (!m) m = s.match(/^(.+?)\s+(\d{1,5})$/);
    if (!m) continue;
    let name = m[1].replace(/\s+/g, " ").trim();
    name = normalizeName(name);
    const count = Number.parseInt(m[2], 10);
    if (!name || name.length > 24 || !Number.isFinite(count) || count <= 0 || count > 9999) continue;
    if (byName[name] === undefined) {
      byName[name] = 0;
      out.push({ name, count: 0 });
    }
    byName[name] += count;
  }
  return out.map((e) => ({ name: e.name, count: byName[e.name] }));
}

/** 解析 "凶骨>=20,龙之牙>=10" 形式的掉落计数停规则；不支持/非法条目返回 errors。 */
export function parseDropStopRules(text: string): DropStopRuleParseResult {
  const rules: DropStopRule[] = [];
  const errors: string[] = [];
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

/** 任意一条规则达到阈值即命中停止（matched 返回命中的规则描述）。 */
export function evaluateDropStop(
  totals: Readonly<Record<string, number>>,
  rules: readonly DropStopRule[],
): { stop: boolean; matched: string[] } {
  const matched: string[] = [];
  for (const rule of rules) {
    const cur = totals[rule.name] ?? 0;
    if (cur >= rule.minCount) matched.push(`${rule.name}>=${rule.minCount}(当前${cur})`);
  }
  return { stop: matched.length > 0, matched };
}

export function normalizeSettlementStats(raw: unknown): SettlementStats {
  if (!raw || typeof raw !== "object") return createEmptySettlementStats();
  const o = raw as Record<string, unknown>;
  const battles = typeof o.battles === "number" && Number.isFinite(o.battles) && o.battles > 0 ? Math.trunc(o.battles) : 0;
  const totals: Record<string, number> = {};
  if (o.totals && typeof o.totals === "object") {
    for (const k of Object.keys(o.totals as Record<string, unknown>)) {
      const v = (o.totals as Record<string, unknown>)[k];
      if (typeof v === "number" && Number.isFinite(v) && v > 0) totals[k] = Math.trunc(v);
    }
  }
  return {
    version: 1,
    battles,
    totals,
    updatedAt: typeof o.updatedAt === "string" ? o.updatedAt : undefined,
  };
}

export function mergeSettlementReport(
  stats: SettlementStats,
  items: readonly DropEntry[],
  updatedAt?: string,
): SettlementStats {
  const totals: Record<string, number> = { ...stats.totals };
  for (const item of items) {
    if (item.count <= 0) continue;
    totals[item.name] = (totals[item.name] ?? 0) + item.count;
  }
  return { version: 1, battles: stats.battles + 1, totals, updatedAt };
}
