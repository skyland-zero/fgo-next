import type { FlowContext, Rect } from "../../types/fgo";
import {
  createEmptySettlementStats,
  evaluateDropStop,
  mergeSettlementReport,
  normalizeSettlementStats,
  parseDropLines,
  type DropEntry,
  type DropStopRule,
  type SettlementStats,
} from "./settlement_report";

// 战后掉落统计 + 掉落计数停（TS 骨架）。
// - 在 settle.ts 的 beforeAdvance 守卫中只读战利品页：识别到 settle/loot_title 后对动态掉落网格做 OCR；
// - 同一场只记录一次（battleKey 去重）；累计写入 settlement_stats.json；
// - 达到 drop_stop_rules 阈值时返回 "stop"（保留战利品页现场，由调用方结束任务）；
// - 缺 drop_tracker/ 模板或未校准 ROI 时，启用即预检 fail-closed，避免先耗 AP 再失败。
// 使用方 flow.json 模板需包含 "settle/" 与 "drop_tracker/"，data 含 "settlement_stats.json"，ocr=true。

export const SETTLEMENT_STATS_FILE = "settlement_stats.json";

export const DROP_TRACKER_TMPL = {
  /** 战利品页标题（复用 settle 模板）。 */
  lootTitle: "settle/loot_title",
  /** 掉落网格/列表锚点（待实机采集，用于确认掉落区布局版本）。 */
  gridAnchor: "drop_tracker/grid_anchor",
} as const;

export const DROP_TRACKER_ROI = {
  lootTitle: { x: 0, y: 20, w: 900, h: 100 } as Rect,
  /** 掉落条目 OCR 区域；初值占位，必须按 1280×720 实机战利品页校准。 */
  lootGrid: { x: 80, y: 120, w: 1120, h: 470 } as Rect,
  full: { x: 0, y: 0, w: 1280, h: 720 } as Rect,
} as const;

export const DROP_TRACKER_TH = {
  ui: 0.15,
  anchor: 0.08,
} as const;

/** 只读预检 settle/loot_title 与 drop_tracker/grid_anchor 模板可加载；缺失返回错误文本。 */
export function probeDropTrackerTemplates(ctx: FlowContext): string | null {
  try {
    ctx.refresh();
    ctx.match(DROP_TRACKER_TMPL.lootTitle, DROP_TRACKER_TH.ui, DROP_TRACKER_ROI.lootTitle);
    ctx.match(DROP_TRACKER_TMPL.gridAnchor, DROP_TRACKER_TH.anchor, DROP_TRACKER_ROI.full);
    return null;
  } catch (e) {
    return String(e);
  }
}

export interface DropTrackerOptions {
  readonly recordStats: boolean;
  readonly rules: readonly DropStopRule[];
  readonly battleKey: () => number;
  readonly statsFile?: string;
}

export interface DropTrackerState {
  readonly stopReason: string | null;
  readonly lastItems: readonly DropEntry[];
  readonly lastStats: SettlementStats | null;
}

export interface DropTracker {
  readonly guard: ((ctx: FlowContext) => "continue" | "stop") | undefined;
  readonly getState: () => DropTrackerState;
}

function loadStats(ctx: FlowContext, file: string): SettlementStats {
  const raw = ctx.readData(file);
  if (!raw) return createEmptySettlementStats();
  try {
    return normalizeSettlementStats(JSON.parse(raw));
  } catch (_e) {
    return createEmptySettlementStats();
  }
}

/**
 * 生成掉落观察守卫（传给 advanceSettlement({ beforeAdvance })）。
 * recordStats=false 且 rules 为空时返回 guard=undefined（零行为变化）。
 */
export function createDropTrackerGuard(opts: DropTrackerOptions): DropTracker {
  const enabled = opts.recordStats || opts.rules.length > 0;
  const statsFile = opts.statsFile ?? SETTLEMENT_STATS_FILE;
  let lastRecordedKey = -1;
  let stopReason: string | null = null;
  let lastItems: DropEntry[] = [];
  let lastStats: SettlementStats | null = null;
  let localTotals: Record<string, number> = {};

  const getState = (): DropTrackerState => ({ stopReason, lastItems, lastStats });

  if (!enabled) {
    return { guard: undefined, getState };
  }

  const guard = (ctx: FlowContext): "continue" | "stop" => {
    if (stopReason) return "stop";
    if (ctx.match(DROP_TRACKER_TMPL.lootTitle, DROP_TRACKER_TH.ui, DROP_TRACKER_ROI.lootTitle) === null) {
      return "continue";
    }
    const key = opts.battleKey();
    if (lastRecordedKey === key) return "continue";

    // 确认掉落网格锚点模板存在（预检已通过；仍在此强制校验一次，防漏配）。
    ctx.match(DROP_TRACKER_TMPL.gridAnchor, DROP_TRACKER_TH.anchor, DROP_TRACKER_ROI.full);

    // 战利品页刚出现时网格可能有渐显动画：短时间内空 OCR 多次重试，避免把本轮永久记成 0 掉落。
    let rawLines: string[] = [];
    let items: DropEntry[] = [];
    let titleGone = false;
    for (let attempt = 0; attempt < 4; attempt++) {
      rawLines = ctx.ocrLines(DROP_TRACKER_ROI.lootGrid).map((l) => l.text);
      items = parseDropLines(rawLines);
      if (items.length > 0 || attempt >= 3) break;
      if (ctx.cancelled()) return "continue";
      ctx.sleep(250);
      try {
        ctx.refresh();
      } catch (_e) {
        break;
      }
      if (ctx.match(DROP_TRACKER_TMPL.lootTitle, DROP_TRACKER_TH.ui, DROP_TRACKER_ROI.lootTitle) === null) {
        titleGone = true;
        break;
      }
    }
    if (items.length === 0 && titleGone) {
      ctx.log("warn", "drop_tracker: 战利品页在 OCR 完成前已离开，本场跳过统计");
      return "continue";
    }
    if (items.length === 0) {
      ctx.log("warn", `drop_tracker: 战利品页 OCR 未解析出掉落条目（raw=${rawLines.length}），本场按空掉落记录`);
    }
    lastItems = items;
    lastRecordedKey = key;

    let stats = loadStats(ctx, statsFile);
    if (opts.recordStats) {
      stats = mergeSettlementReport(stats, items, new Date().toISOString());
      ctx.writeData(statsFile, JSON.stringify(stats));
      lastStats = stats;
    }
    for (const it of items) {
      localTotals[it.name] = (localTotals[it.name] ?? 0) + it.count;
    }
    // 掉落停止阈值按“本次任务”累计，不受历史 settlement_stats.json 影响。
    const ev = evaluateDropStop(localTotals, opts.rules);
    if (ev.stop) {
      stopReason = ev.matched.join(", ");
      ctx.log("info", `drop_tracker: 达到掉落停止规则: ${stopReason}（本场 ${items.length} 条掉落，保留现场）`);
      return "stop";
    }
    return "continue";
  };

  return { guard, getState };
}
