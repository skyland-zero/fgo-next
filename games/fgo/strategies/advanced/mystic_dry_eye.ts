import type { StrategyDef } from "../types";

export const mysticDryEye: StrategyDef = {
  "id": "advanced:神秘干眼",
  "category": "advanced",
  "keys": [
    "神秘干眼"
  ],
  "name": "进阶·神秘干眼：50%特殊耐性+10层魔术泪液，晴天攻击解层、雨天转水边",
  "target_mode": "focus_boss_first",
  "force_safe": true,
  "prefer_arts_charge": true,
  "no_wave_hold": true,
  "status": "partial",
  "source": "Mooncell 迦勒底之门/进阶关卡",
  "notes": "泪液每层+5%耐性；晴天普攻解1/宝具解2，雨天停手蓄NP；天气未识别",
  onTurn(state) {
    const turn = state.turn ?? 0;
    // 第 2/7/12 回合开始下雨并持续 2 回合（2-3、7-8、12-13）；水边攻击会叠魔术泪液，留 NP 到晴天清除。
    const rainy = turn >= 2 && ((turn - 2) % 5 === 0 || (turn - 2) % 5 === 1);
    return { hold_np_turns: rainy ? 255 : 0 };
  },
};
