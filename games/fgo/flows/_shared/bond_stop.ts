import type { FlowContext, Rect } from "../../types/fgo";

// 满羁绊停（TS 骨架，参考 MaaFgo 满羁绊停止方案 + BBC FullFriendship）。
// - 只观察结算画面，不修改 Zig 战斗帧循环，不点击任何按钮；
// - 默认 bond_stop=off；启用后缺模板/号位映射/栏位几何不明确一律 fail-closed；
// - 判定以目标栏位显示 MAX 徽标为准，升级提示遮挡仅推迟到下一场复核，末场正常结算。
// 使用方 flow.json 的 capabilities.templates 需包含 "bond_stop/"。

export const BOND_STOP_MODES = ["off", "all", "slots"] as const;
export type BondStopMode = (typeof BOND_STOP_MODES)[number];

export function parseBondStopMode(v: unknown): BondStopMode {
  if (v === "all" || v === "slots" || v === "off") return v;
  return "off";
}

/** 解析 1~6 号位选择（支持字符串 "1,2,3" 或数组）；非法/空返回空数组。 */
export function parseBondStopSlots(v: unknown): number[] {
  const out: number[] = [];
  const push = (n: number): void => {
    const x = Math.trunc(n);
    if (Number.isFinite(x) && x >= 1 && x <= 6 && out.indexOf(x) < 0) out.push(x);
  };
  if (typeof v === "number") {
    push(v);
  } else if (typeof v === "string") {
    for (const part of v.split(/[^0-9]+/)) {
      if (part.length > 0) push(Number(part));
    }
  } else if (Array.isArray(v)) {
    for (const item of v) {
      if (typeof item === "number" || typeof item === "string") push(Number(item));
    }
  }
  out.sort((a, b) => a - b);
  return out;
}

export interface PartySlotInfo {
  /** 编队 1~6 号位。 */
  readonly slot: number;
  readonly occupied: boolean;
  readonly isSupport: boolean;
}

export interface BondSlotMapping {
  /** 编队号位 → 结算栏位（1 起，助战与空位不计入结算栏）。 */
  readonly settlementColumns: Readonly<Record<number, number>>;
  /** 所选号位中无占用/为助战/不存在的号位。 */
  readonly missingSlots: readonly number[];
}

/** 纯函数：编队 1~6 号位映射到羁绊结算栏位（结算页只显示非助战从者）。 */
export function mapFormationToSettlement(
  party: readonly PartySlotInfo[],
  selectedSlots: readonly number[],
): BondSlotMapping {
  const own = party
    .filter((s) => s.occupied && !s.isSupport)
    .slice()
    .sort((a, b) => a.slot - b.slot);
  const map: Record<number, number> = {};
  own.forEach((s, i) => {
    map[s.slot] = i + 1;
  });
  const missing = selectedSlots.filter((s) => map[s] === undefined);
  return { settlementColumns: map, missingSlots: missing };
}

export type BondPageKind = "normal" | "level_up" | "other";
export type BondTargetColumns = "all" | readonly number[];

export interface BondObservation {
  readonly page: BondPageKind;
  /** 当前帧识别到的 MAX 徽标所在结算栏位（1 起）。 */
  readonly maxColumns: readonly number[];
  readonly targetColumns: BondTargetColumns;
  /** 本任务后面是否还有既定战斗预算（不额外加场）。 */
  readonly hasMoreBattles: boolean;
  readonly pendingRecheck: boolean;
}

export type BondDecisionAction =
  | "continue"
  | "stop_max"
  | "defer_recheck"
  | "final_skip"
  | "resolved_no_max"
  | "error";

export interface BondDecision {
  readonly action: BondDecisionAction;
  readonly pendingRecheck: boolean;
  readonly reason: string;
}

/** 纯决策：观察结果 → 立即停 / 下场复核 / 末场放行。 */
export function decideBondObservation(obs: BondObservation): BondDecision {
  if (obs.targetColumns !== "all" && obs.targetColumns.length === 0) {
    return { action: "error", pendingRecheck: obs.pendingRecheck, reason: "no_target_columns" };
  }
  const isTarget = (col: number): boolean =>
    obs.targetColumns === "all" || obs.targetColumns.indexOf(col) >= 0;

  if (obs.page === "normal") {
    const hit = obs.maxColumns.filter(isTarget);
    if (hit.length > 0) {
      return { action: "stop_max", pendingRecheck: false, reason: `max_columns:${hit.join(",")}` };
    }
    return {
      action: obs.pendingRecheck ? "resolved_no_max" : "continue",
      pendingRecheck: false,
      reason: "bond_page_no_target_max",
    };
  }
  if (obs.page === "level_up") {
    if (obs.hasMoreBattles) {
      return { action: "defer_recheck", pendingRecheck: true, reason: "level_up_occluded_defer" };
    }
    return { action: "final_skip", pendingRecheck: false, reason: "level_up_final_battle" };
  }
  return { action: "continue", pendingRecheck: obs.pendingRecheck, reason: "not_bond_result_page" };
}

export const BOND_STOP_TMPL = {
  /** 普通羁绊结算页标题（静态 UI mask 模板）。 */
  pageTitle: "bond_stop/page_title",
  /** 羁绊升级说明横幅（遮挡羁绊栏时使用）。 */
  levelUpTitle: "bond_stop/level_up_title",
  /** 单栏 MAX 徽标（多栏用 matchAll 命中）。 */
  maxBadge: "bond_stop/max_badge",
} as const;

export const BOND_STOP_ROI = {
  /** 初始 ROI 为骨架占位，必须按国服 1280×720 实拍校准。 */
  pageTitle: { x: 0, y: 0, w: 640, h: 140 } as Rect,
  levelUpTitle: { x: 640, y: 0, w: 640, h: 220 } as Rect,
  maxBadgeRow: { x: 80, y: 540, w: 1120, h: 160 } as Rect,
} as const;

export const BOND_STOP_TH = {
  /** 待实机正/负样本对拍校准（SQDIFF_NORMED）。 */
  ui: 0.08,
  maxBadge: 0.08,
} as const;

export type BondStopGuard = (ctx: FlowContext) => "continue" | "stop";

export interface BondMaxEvent {
  /** 识别到的 MAX 徽标栏位（all 模式为命中序号，1 起）。 */
  readonly columns: readonly number[];
  readonly reason: string;
  readonly battleKey: number;
}

/** 只读预检 bond_stop/* 模板是否可加载（不要求当前帧命中任何页面元素）；缺失返回错误文本。 */
export function probeBondStopTemplates(ctx: FlowContext): string | null {
  try {
    ctx.refresh();
    ctx.match(BOND_STOP_TMPL.pageTitle, BOND_STOP_TH.ui, BOND_STOP_ROI.pageTitle);
    ctx.match(BOND_STOP_TMPL.levelUpTitle, BOND_STOP_TH.ui, BOND_STOP_ROI.levelUpTitle);
    ctx.match(BOND_STOP_TMPL.maxBadge, BOND_STOP_TH.maxBadge, BOND_STOP_ROI.maxBadgeRow);
    return null;
  } catch (e) {
    return String(e);
  }
}

export interface BondStopGuardOptions {
  readonly mode: BondStopMode;
  /** slots 模式下已在编队页采集并映射好的结算栏位；骨架阶段为空则 fail-closed。 */
  readonly targetSettlementColumns?: readonly number[];
  /** 本场之后是否还有既定战斗预算。 */
  readonly hasMoreBattles: () => boolean;
  /** 当前场次键（递增即可），用于确保每场只做一次观察窗口。 */
  readonly battleKey: () => number;
  readonly observationWindowMs?: number;
  /**
   * 可选：检测到目标 MAX 时的回调。返回 true 表示外层接管（结算继续推进、不留停现场），
   * 返回 false/未提供则按暂停处理。用于 bond_cycle 在结算结束后执行梦火续杯/轮换。
   */
  readonly onTargetMax?: (ctx: FlowContext, event: BondMaxEvent) => boolean;
}

/**
 * 生成传入 advanceSettlement({ beforeAdvance }) 的守卫。
 * 开启后若 bond_stop/* 模板不存在，首次调用直接抛错（保留现场 fail-closed）。
 */
export function createBondStopGuard(opts: BondStopGuardOptions): BondStopGuard | undefined {
  if (opts.mode === "off") return undefined;

  if (opts.mode === "slots" && (!opts.targetSettlementColumns || opts.targetSettlementColumns.length === 0)) {
    return (_ctx: FlowContext): "continue" | "stop" => {
      throw new Error("bond_stop: 指定号位模式尚缺编队槽位映射/结算栏位定位（骨架待实机校准），fail-closed");
    };
  }
  const target: BondTargetColumns =
    opts.mode === "all" ? "all" : (opts.targetSettlementColumns ?? []);
  const windowMs = Math.max(0, opts.observationWindowMs ?? 4000);
  let probed = false;
  let pendingRecheck = false;
  let observedKey = -1;
  let maxReportedKey = -1;

  return (ctx: FlowContext): "continue" | "stop" => {
    if (!probed) {
      const missing = probeBondStopTemplates(ctx);
      if (missing) {
        throw new Error("bond_stop: 羁绊结算模板缺失/未校准（bond_stop/*），fail-closed: " + missing);
      }
      probed = true;
    }

    const isNormal = (): boolean =>
      ctx.match(BOND_STOP_TMPL.pageTitle, BOND_STOP_TH.ui, BOND_STOP_ROI.pageTitle) !== null;
    const isLevelUp = (): boolean =>
      ctx.match(BOND_STOP_TMPL.levelUpTitle, BOND_STOP_TH.ui, BOND_STOP_ROI.levelUpTitle) !== null;

    const readMaxColumns = (): number[] => {
      const hits = ctx.matchAll(
        BOND_STOP_TMPL.maxBadge,
        BOND_STOP_TH.maxBadge,
        BOND_STOP_ROI.maxBadgeRow,
        8,
      );
      if (hits.length === 0) return [];
      if (target === "all") return hits.map((_h, i) => i + 1);
      // 指定号位需要按结算栏位几何划分命中；未校准前绝不按 x 猜栏位。
      throw new Error("bond_stop: 指定号位的结算栏位几何尚未实机校准，fail-closed");
    };

    const key = opts.battleKey();
    let page: BondPageKind = isNormal() ? "normal" : isLevelUp() ? "level_up" : "other";
    if (page === "other") return "continue";

    const handleMax = (columns: readonly number[], reason: string): "continue" | "stop" => {
      if (opts.onTargetMax) {
        // 同一场结算可能被 beforeAdvance 多次调用：回调只触发一次，避免重复消耗梦火/轮换。
        if (maxReportedKey === key) return "continue";
        maxReportedKey = key;
        const cont = opts.onTargetMax(ctx, { columns, reason, battleKey: key });
        if (cont) {
          ctx.log("info", `bond_stop: 命中目标满羁绊（${reason}），已记录事件并交外层处理`);
          return "continue";
        }
      }
      ctx.log("info", `bond_stop: 命中目标满羁绊（${reason}），停止任务并保留现场`);
      return "stop";
    };

    if (page === "normal") {
      if (observedKey === key) {
        const cols = readMaxColumns();
        const dec = decideBondObservation({
          page: "normal",
          maxColumns: cols,
          targetColumns: target,
          hasMoreBattles: opts.hasMoreBattles(),
          pendingRecheck,
        });
        pendingRecheck = dec.pendingRecheck;
        return dec.action === "stop_max" ? handleMax(cols, dec.reason) : "continue";
      }

      // 首次确认普通羁绊页：本场单一观察窗口，到点新帧仍无 MAX 则放行。
      const start = Date.now();
      let sawUpgrade = false;
      for (;;) {
        if (isNormal()) {
          const cols = readMaxColumns();
          const dec = decideBondObservation({
            page: "normal",
            maxColumns: cols,
            targetColumns: target,
            hasMoreBattles: opts.hasMoreBattles(),
            pendingRecheck,
          });
          if (dec.action === "stop_max") {
            observedKey = key;
            pendingRecheck = false;
            return handleMax(cols, dec.reason);
          }
        } else if (isLevelUp()) {
          sawUpgrade = true;
        } else {
          break;
        }
        if (Date.now() - start >= windowMs) break;
        if (ctx.cancelled()) return "continue";
        ctx.sleep(280);
        ctx.refresh();
      }

      observedKey = key;
      const dec = decideBondObservation({
        page: sawUpgrade ? "level_up" : "normal",
        maxColumns: [],
        targetColumns: target,
        hasMoreBattles: opts.hasMoreBattles(),
        pendingRecheck,
      });
      pendingRecheck = dec.pendingRecheck;
      if (dec.action === "defer_recheck") {
        ctx.log("info", "bond_stop: 羁绊升级提示遮挡目标栏位，本场放行并在下一场结算复核");
      } else if (dec.action === "final_skip") {
        ctx.log("info", "bond_stop: 末场羁绊升级提示遮挡，不额外加场，正常完成结算");
      }
      return "continue";
    }

    // 升级说明页：按是否有后续预算决定下场复核或末场正常结算。
    const dec = decideBondObservation({
      page: "level_up",
      maxColumns: [],
      targetColumns: target,
      hasMoreBattles: opts.hasMoreBattles(),
      pendingRecheck,
    });
    pendingRecheck = dec.pendingRecheck;
    ctx.log("info", `bond_stop: ${dec.reason} pendingRecheck=${pendingRecheck}`);
    return "continue";
  };
}
