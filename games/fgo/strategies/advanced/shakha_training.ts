import type { StrategyDef } from "../types";

export const shakhaTraining: StrategyDef = {
  "id": "advanced:斯卡哈队长的特别指导",
  "category": "advanced",
  "keys": [
    "斯卡哈队长的特别指导",
    "斯卡哈队长的特別指导"
  ],
  "name": "进阶·斯卡哈队长的特别指导：99%耐性+3次10万毅力，第3次行动后宝具窗口",
  "target_mode": "focus_boss_first",
  "force_safe": true,
  "prefer_arts_charge": true,
  "no_wave_hold": true,
  "hold_np_turns": 3,
  "status": "auto",
  "source": "Mooncell 迦勒底之门/进阶关卡",
  "notes": "前3回合按Q/A/B顺序减特训并增伤；第3次行动后2回合宝具耐性-75%，前3回合留宝具后在窗口爆发",
  onTurn(state) {
    const turn = state.turn ?? 0;
    // 前三回合 Q/A/B 特训（色序 1=Quick、0=Arts、2=Buster）；第 3 次行动后进入 2 回合宝具窗口。
    if (turn === 1) return { card_combo: "111", hold_np_turns: 3 };
    if (turn === 2) return { card_combo: "000", hold_np_turns: 3 };
    if (turn === 3) return { card_combo: "222", hold_np_turns: 3 };
    if (turn === 4 || turn === 5) return { card_combo: "", hold_np_turns: 0 };
    return { card_combo: "" };
  },
};
