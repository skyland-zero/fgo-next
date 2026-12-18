import type { StrategyDef } from "../types";

export const rules: StrategyDef[] = [
  {
    "id": "liberation:奥伯龙·伏提庚",
    "category": "liberation",
    "keys": [
      "奥伯龙·伏提庚"
    ],
    "name": "灵基解放关卡：多血条睡眠/强解/耐性切换速攻续航",
    "target_mode": "rush_break",
    "force_safe": true,
    "prefer_arts_charge": true,
    "no_wave_hold": true,
    "allow_support_np": true,
    "focus_danger_np": true,
    "status": "partial",
    "source": "Mooncell",
    "notes": "灵基解放关卡：多血条睡眠/强解/耐性切换速攻续航"
  },
  {
    "id": "liberation:阿斯克拉波斯",
    "category": "liberation",
    "keys": [
      "阿斯克拉波斯"
    ],
    "name": "阿斯克拉波斯灵基解放：侍从无限战续+被眩晕越多boss耐性越高，只打boss",
    "target_mode": "focus_boss_first",
    "force_safe": true,
    "prefer_arts_charge": false,
    "no_wave_hold": true,
    "allow_support_np": false,
    "detect_immortal_boss": false,
    "focus_danger_np": false,
    "avoid_aoe_when_adds": true,
    "status": "auto",
    "source": "Mooncell",
    "notes": "侍从无限战续+被眩晕越多boss耐性越高，只打boss"
  }
];
