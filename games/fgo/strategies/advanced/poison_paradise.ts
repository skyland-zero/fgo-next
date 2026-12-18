import type { StrategyDef } from "../types";

export const poisonParadise: StrategyDef = {
  "id": "advanced:毒药☆天堂",
  "category": "advanced",
  "keys": [
    "毒药☆天堂",
    "毒药天堂"
  ],
  "name": "进阶·毒药☆天堂：全体毒1000/10T，缩壳怪1回合99%宝具耐性",
  "target_mode": "multi_class_sweep",
  "force_safe": true,
  "prefer_arts_charge": true,
  "no_wave_hold": true,
  "status": "partial",
  "source": "Mooncell 迦勒底之门/进阶关卡",
  "notes": "每波6只毒寄居蟹，死亡解我方1个毒；缩壳怪需等1回合再交宝具",
  onTurn(state) {
    const turn = state.turn ?? 0;
    // 缩壳怪登场首回合带 99% 宝具耐性，首回合留宝具，下一回合再放。
    return { hold_np_turns: turn <= 1 ? 255 : 0 };
  },
};
