// 从者经验表与种火收益估算（Mooncell 游戏数据基础公式）。
// 仅用于估算/预算/日志；实际选卡以游戏显示的经验预览与等级预测为准。

export function cumulativeServantExp(level: number): number | null {
  if (!Number.isFinite(level) || level < 1 || level > 120) return null;
  const n = Math.trunc(level);
  if (n <= 90) return ((n - 1) * n * (n + 1) * 100) / 6;
  const tail90to99 = [
    12567000, 13021900, 13532000, 14116500, 14795000, 15587500, 16514400, 17596500, 18855000,
  ];
  if (n <= 99) return tail90to99[n - 91];
  return tail90to99[8] + (n - 99) * 20311500;
}

export function expBetweenLevels(current: number, target: number): number | null {
  const a = cumulativeServantExp(current);
  const b = cumulativeServantExp(target);
  if (a === null || b === null || target < current) return null;
  return b - a;
}

/// 单张种火经验：3^(星-1) × (同职阶/ALL ? 1200 : 1000) × 活动倍率（默认 1）。
export function emberCardExp(stars: number, matchingClass: boolean, eventMult = 1): number {
  const s = Math.max(1, Math.min(5, Math.trunc(stars)));
  const base = Math.pow(3, s - 1) * (matchingClass ? 1200 : 1000);
  return Math.round(base * (eventMult > 0 ? eventMult : 1));
}

export interface EmberEstimate {
  needExp: number;
  needCards: number;
  yieldPerCard: number;
}

export function estimateEmberNeed(
  current: number,
  target: number,
  stars: number,
  matchingClass: boolean,
  eventMult = 1,
): EmberEstimate | null {
  const needExp = expBetweenLevels(current, target);
  if (needExp === null) return null;
  const y = emberCardExp(stars, matchingClass, eventMult);
  return { needExp, needCards: y > 0 ? Math.ceil(needExp / y) : 0, yieldPerCard: y };
}

export function parseFirstIntLoose(text: string): number | null {
  const m = text.replace(/,/g, "").match(/\d+/);
  if (!m) return null;
  const v = parseInt(m[0], 10);
  return Number.isFinite(v) ? v : null;
}

export function parseLastIntLoose(text: string): number | null {
  const m = text.replace(/,/g, "").match(/\d+/g);
  if (!m || m.length === 0) return null;
  const v = parseInt(m[m.length - 1], 10);
  return Number.isFinite(v) ? v : null;
}
