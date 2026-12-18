import type { StrategyDef } from "../types";

export const puppetFormation: StrategyDef = {
  "id": "advanced:机关人偶阵型",
  "category": "advanced",
  "keys": [
    "机关人偶阵型"
  ],
  "name": "进阶·机关人偶阵型：6只杀阶人偶，装置降攻防/演奏加攻/报时给充能眩晕",
  "target_mode": "multi_class_sweep",
  "force_safe": true,
  "prefer_arts_charge": false,
  "no_wave_hold": true,
  "status": "partial",
  "source": "Mooncell 迦勒底之门/进阶关卡",
  "notes": "装置人偶每3回合降攻防，演奏人偶2倍数回合加护卫攻，报时人偶给充能/眩晕；优先高危",
  onTurn(state) {
    const turn = state.turn ?? 0;
    // 装置人偶在 1 及 3 的倍数回合发动颓势的装置；演奏人偶偶数回合强化护卫；报时人偶奇数给充能/偶数给眩晕。
    if (turn === 1 || turn % 3 === 0) return { name_priority: ["装置人偶"] };
    if (turn % 2 === 0) return { name_priority: ["演奏人偶", "装置人偶"] };
    return { name_priority: ["报时人偶"] };
  },
};
