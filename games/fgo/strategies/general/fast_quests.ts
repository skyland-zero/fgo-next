import { defineStrategy } from "../helpers";
import type { BattleState, DirectivePatch, StrategyDef } from "../types";

// 高频常驻低血周回本（冬木 X-A~X-F / 奥尔良常用 Free 本）内置极速策略。
// 核心原则（对齐 Mooncell 实测敌方 HP 与速刷时间优化）：
//   1. 禁止在低血周回本浪费时间开御主礼装/换人（动画+黑屏+额外按键约 5~10s+）。
//   2. 动态守卫：仅当 onWaveStart 实读敌方 maxHp 确实低于安全阈值时才跳过 Buff / 宝具演出，
//      避免同名活动本/特殊关卡出现高血 Boss 时误关技能或宝具。
//   3. 不绑定固定 formation，尊重用户当前编队/智能编队设置。

const SOURCE = "Mooncell (fgo.wiki) + 实机观测";

function waveMaxHp(state: BattleState | null): { alive: number; maxHp: number; sumHp: number } {
  if (!state || !Array.isArray(state.enemies) || state.enemies.length === 0) {
    return { alive: -1, maxHp: -1, sumHp: -1 };
  }
  let alive = 0;
  let maxHp = 0;
  let sumHp = 0;
  for (const e of state.enemies) {
    if (e.alive === false) continue;
    if (e.hp === undefined || e.hp <= 0) continue;
    alive++;
    sumHp += e.hp;
    if (e.hp > maxHp) maxHp = e.hp;
  }
  return { alive, maxHp: alive > 0 ? maxHp : -1, sumHp: alive > 0 ? sumHp : -1 };
}

function makeTrivialFastPatch(state: BattleState | null, maxAllowHp: number, maxAllowSum: number): DirectivePatch {
  const { maxHp, sumHp } = waveMaxHp(state);
  const confirmedLowHp = maxHp > 0 && maxHp <= maxAllowHp && sumHp <= maxAllowSum;
  if (!confirmedLowHp) {
    // 血量不可读或遇到同名高血怪：立即恢复正常速刷（允许技能与宝具，仅保持不强制保命）。
    return {
      force_safe: false,
      allow_support_np: false,
      avoid_buff_skills: false,
      disable_master_skills: false,
      hold_np_turns: 0,
    };
  }
  const turn = Math.max(1, state?.turn ?? 1);
  return {
    target_mode: "auto",
    force_safe: false,
    no_wave_hold: false,
    allow_support_np: false,
    prefer_arts_charge: false,
    prefer_same_color_chain: false,
    protect_support: false,
    avoid_buff_skills: true,
    disable_master_skills: true,
    hold_np_turns: Math.min(255, Math.max(turn + 1, 3)),
  };
}

function makeLowApNoSwapPatch(state: BattleState | null, maxAllowHp: number): DirectivePatch {
  const { maxHp } = waveMaxHp(state);
  const confirmedLowHp = maxHp > 0 && maxHp <= maxAllowHp;
  if (!confirmedLowHp) {
    return {
      force_safe: false,
      allow_support_np: false,
      avoid_buff_skills: false,
      disable_master_skills: false,
    };
  }
  return {
    target_mode: "auto",
    force_safe: false,
    no_wave_hold: false,
    allow_support_np: false,
    prefer_arts_charge: false,
    prefer_same_color_chain: false,
    protect_support: false,
    avoid_buff_skills: maxHp <= 10_000,
    disable_master_skills: true,
  };
}

const fuyukiTrivialRule = (id: string, keys: string[], name: string, notes: string): StrategyDef =>
  defineStrategy({
    id,
    category: "general",
    keys,
    name,
    target_mode: "auto",
    force_safe: false,
    allow_support_np: false,
    disable_master_skills: true,
    status: "auto",
    source: SOURCE,
    notes,
    onWaveStart(state) {
      return makeTrivialFastPatch(state, 6_000, 15_000);
    },
    onTurn(state) {
      return makeTrivialFastPatch(state, 6_000, 15_000);
    },
  });

const lowApFastRule = (id: string, keys: string[], name: string, maxHp: number, notes: string): StrategyDef =>
  defineStrategy({
    id,
    category: "general",
    keys,
    name,
    target_mode: "auto",
    force_safe: false,
    allow_support_np: false,
    disable_master_skills: true,
    status: "auto",
    source: SOURCE,
    notes,
    onWaveStart(state) {
      return makeLowApNoSwapPatch(state, maxHp);
    },
  });

export const fastQuestRules: StrategyDef[] = [
  fuyukiTrivialRule(
    "general:fast_fuyuki_xa",
    ["未确认坐标Ｘ－Ａ", "宅邸残迹"],
    "冬木 X-A 极速纯平砍（3 AP，敌 HP ~920）",
    "纯低血骷髅兵 1 面，实读低血时零技能、零御主礼装、零宝具动画平砍收尾。",
  ),
  fuyukiTrivialRule(
    "general:fast_fuyuki_xb",
    ["未确认坐标Ｘ－Ｂ", "爆炸中心地"],
    "冬木 X-B 极速纯平砍（4 AP，敌 HP ~920~986）",
    "2 面低血骷髅兵，实读低血时禁用多余 Buff/御主礼装/宝具动画。",
  ),
  fuyukiTrivialRule(
    "general:fast_fuyuki_xc",
    ["未确认坐标Ｘ－Ｃ", "大桥"],
    "冬木 X-C 极速纯平砍（4 AP，敌 HP ~640~1000）",
    "实机验证 808 HP 骷髅兵；带 HP 上限守卫防同名活动本误关技能/宝具。",
  ),
  fuyukiTrivialRule(
    "general:fast_fuyuki_xd",
    ["未确认坐标Ｘ－Ｄ", "鲜红港口"],
    "冬木 X-D 极速纯平砍（5 AP，敌 HP ~1007~1807）",
    "2 面低血弓/剑骷髅兵，实读低血时纯平砍清场省动画。",
  ),
  lowApFastRule(
    "general:fast_fuyuki_xe_xf",
    ["未确认坐标Ｘ－Ｅ", "骸骨彷徨的教会", "未确认坐标Ｘ－Ｆ", "烧尽崩塌的校舍"],
    "冬木 X-E/X-F 速刷（禁用御主换人）",
    30_000,
    "含影从者，保留宝具清场，低血波禁用御主礼装与多余换人动画。",
  ),
  lowApFastRule(
    "general:fast_orleans_low_ap",
    [
      "卢瓦尔河畔",
      "拉沙里泰",
      "起始的堡垒",
      "沃库勒尔",
      "毗邻地中海",
      "马赛",
      "美酒，干杯",
      "波尔多",
    ],
    "奥尔良 7 AP 周常本速刷（禁御主换人/低血禁 Buff）",
    25_000,
    "实测卢瓦尔河畔 W2=2x5400/W3=21630；低血波禁多余增伤与换人，保留光炮清场以兼顾不同练度。",
  ),
];
