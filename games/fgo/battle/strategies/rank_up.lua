-- 原 games/fgo/strategies/rank_up 规则（纯数据，无 hook）
-- 由原 TS 策略数据一次性导出（games/fgo/battle/strategies/rank_up），仅静态规则数据；hook 见对应装配模块。
return {
  {
    ["id"] = "rank_up:强化关卡安哥拉曼纽",
    ["category"] = "rank_up",
    ["keys"] = {"强化关卡安哥拉曼纽", "强化任务 安哥拉曼纽", "安哥拉曼纽"},
    ["name"] = "安哥拉曼纽强化本：双血条Beast连战全开保命与续航",
    ["target_mode"] = "focus_boss_first",
    ["force_safe"] = true,
    ["prefer_arts_charge"] = true,
    ["no_wave_hold"] = true,
    ["allow_support_np"] = true,
    ["focus_danger_np"] = true,
    ["status"] = "partial",
    ["source"] = "Mooncell",
    ["notes"] = "安哥拉曼纽强化本：双血条Beast连战全开保命与续航",
  },
  {
    ["id"] = "rank_up:阿摩耳〔卡莲〕",
    ["category"] = "rank_up",
    ["keys"] = {"强化关卡 阿摩耳〔卡莲〕", "强化关卡阿摩耳〔卡莲〕", "阿摩耳〔卡莲〕", "阿摩耳"},
    ["name"] = "阿摩耳〔卡莲〕强化本：最终战安哥拉曼纽双血条（70188→175202），影从者充能攻击与破槽四夜终末 EX",
    ["target_mode"] = "focus_boss_first",
    ["force_safe"] = true,
    ["prefer_arts_charge"] = true,
    ["no_wave_hold"] = true,
    ["focus_danger_np"] = true,
    ["status"] = "partial",
    ["source"] = "Mooncell",
    ["notes"] = "前两波常规敌人；最终战安哥拉曼纽两段血槽 70188→175202，黑暗星第一槽为影从者且以充能攻击代替宝具，摇滚明星第一槽击破触发四夜终末 EX；无战续/无固定助战，沿用智能编队。",
  },
}
