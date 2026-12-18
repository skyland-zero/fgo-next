import type { StrategyDef } from "../types";

export const heraGlory: StrategyDef = {
  "id": "advanced:赫拉的荣耀",
  "category": "advanced",
  "keys": [
    "赫拉的荣耀"
  ],
  "name": "进阶·赫拉的荣耀：赫拉克勒斯11次满血毅力+受击叠色卡耐性，第13回合撤退",
  "target_mode": "stall_survive",
  "force_safe": true,
  "prefer_arts_charge": true,
  "no_wave_hold": true,
  "detect_immortal_boss": true,
  "status": "partial",
  "source": "Mooncell 迦勒底之门/进阶关卡",
  "notes": "每回合解锁新技能(第12回合满充能+无敌贯通)，第13回合撤退；以撑回合为主，避免交空资源",
  onTurn(state) {
    if ((state.turn ?? 0) >= 5) {
      return {
        force_safe: true,
        prefer_arts_charge: true,
        no_wave_hold: true,
        focus_danger_np: true,
      };
    }
    return null;
  },
};
