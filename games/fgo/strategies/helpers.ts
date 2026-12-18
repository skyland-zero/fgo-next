import type { StrategyDef } from "./types";

/** 定义策略的轻量辅助，保留字面量类型供编辑器提示。 */
export function defineStrategy<T extends StrategyDef>(strategy: T): T {
  return strategy;
}
