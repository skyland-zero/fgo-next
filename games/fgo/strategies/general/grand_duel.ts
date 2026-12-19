import { defineStrategy } from "../helpers";
import type { BattleState, DirectivePatch, QuestInfo, StrategyDef } from "../types";

// 冠位戴冠战（Grand Duel）全职阶、全关卡类型内置自动战斗策略。
// 覆盖范围：
//   - 9 大职阶：剑(Saber) / 弓(Archer) / 枪(Lancer) / 骑(Rider) / 术(Caster) / 杀(Assassin) / 狂(Berserker) / EX1 / EX2
//   - 3 类关卡：钻研战（Ⅰ~Ⅶ / 100~100★★★）、解放战（前置解锁）、认定战（5 AP 高难单次）
//   - EX 属性变体：EX1（火 / 地[土]）、EX2（风 / 水）
//
// 资料来源（2026-12-19 核验）：
//   - Mooncell (fgo.wiki) / AppMedia / KamiGame / GameWith
//   - fgo-davinci-workshop docs/grand-battle-auto-strategy.md（MIT）：
//     区分「1主+2小」（枪/骑/术/EX1-地/EX2-水）与「单体高血」（剑/弓/杀/狂/EX1-火/EX2-风）
//
// 节奏开关 tempo（从 quest_title 后缀 -speed / -balanced / -safe 解析；钻研战默认 balanced，解放战/认定战默认 safe）：
//   - speed    ：全程强攻（force_safe=false，不开 prefer_arts_charge；小怪全死且 turn>=2 关辅助宝具；
//                单敌残血 <=150,000 跳过攻击宝具改平 A/暴击收尾，高血保留宝具防拖回合）
//   - balanced ：T1 全力爆发抢 1T，T2+ 切稳健回充保命收割
//   - safe     ：全程稳过保命（force_safe=true + focus_danger_np=true）
//
// 注：不强行设置 card_combo，避免 turn.zig 的 NP+BB 加分误伤蓝卡/绿卡冠位打手。

const SOURCE = "Mooncell + AppMedia + KamiGame + fgo-davinci-workshop (MIT)";

type GrandTempo = "speed" | "balanced" | "safe";
type GrandTargetMode = "adds_first" | "focus_boss_first" | "rush_break";

function parseTempo(title: string, fallback: GrandTempo): GrandTempo {
  if (title.indexOf("-speed") >= 0) return "speed";
  if (title.indexOf("-safe") >= 0) return "safe";
  if (title.indexOf("-balanced") >= 0) return "balanced";
  return fallback;
}

function enemySummary(state: BattleState | null): { aliveCount: number; maxHp: number } {
  if (!state || !Array.isArray(state.enemies) || state.enemies.length === 0) {
    return { aliveCount: -1, maxHp: -1 };
  }
  let aliveCount = 0;
  let maxHp = 0;
  for (const e of state.enemies) {
    if (e.alive === false) continue;
    if (e.hp !== undefined && e.hp <= 0) continue;
    aliveCount++;
    if (e.hp !== undefined && e.hp > maxHp) maxHp = e.hp;
  }
  return { aliveCount, maxHp };
}

function resolveTargetMode(
  aliveCount: number,
  opts: { defaultMode: GrandTargetMode; addsFirst: boolean },
): GrandTargetMode {
  if (!opts.addsFirst) return opts.defaultMode;
  return aliveCount < 0 || aliveCount > 1 ? "adds_first" : "focus_boss_first";
}

// 残血收尾阈值：只剩 1 名敌人且 HP <= 该值时，speed 档跳过宝具演出直接平 A 收尾，节省 ~12~15s 宝具动画。
const SPEED_FINISH_NO_NP_HP = 150_000;

interface GrandRuleConfig {
  id: string;
  keys: string[];
  name: string;
  targetMode: GrandTargetMode;
  addsFirst: boolean;
  rechargeOnT2: boolean;
  defaultTempo?: GrandTempo;
  protectSupport?: boolean;
  notes: string;
}

function buildGrandPatch(
  tempo: GrandTempo,
  turn: number,
  state: BattleState | null,
  cfg: GrandRuleConfig,
): DirectivePatch {
  const { aliveCount, maxHp } = enemySummary(state);
  const targetMode = resolveTargetMode(aliveCount, {
    defaultMode: cfg.targetMode,
    addsFirst: cfg.addsFirst,
  });
  const singleRemaining = aliveCount === 1;
  const protect = cfg.protectSupport === true;

  if (tempo === "speed") {
    const skipFinishNp = singleRemaining && maxHp > 0 && maxHp <= SPEED_FINISH_NO_NP_HP;
    const allowSupportNp = !(cfg.addsFirst && singleRemaining && turn >= 2);
    return {
      target_mode: targetMode,
      force_safe: false,
      no_wave_hold: true,
      allow_support_np: allowSupportNp,
      sync_buff_with_np: !skipFinishNp,
      prefer_same_color_chain: true,
      focus_danger_np: false,
      prefer_arts_charge: false,
      protect_support: false,
      hold_np_turns: skipFinishNp ? Math.min(255, Math.max(1, turn)) : 0,
    };
  }
  if (tempo === "safe") {
    return {
      target_mode: targetMode,
      force_safe: true,
      no_wave_hold: true,
      allow_support_np: true,
      sync_buff_with_np: turn <= 1,
      prefer_same_color_chain: true,
      focus_danger_np: true,
      prefer_arts_charge: cfg.rechargeOnT2,
      protect_support: protect,
      hold_np_turns: 0,
    };
  }
  // balanced（钻研战默认）：T1 爆发抢 1T，T2+ 切稳健回充保命收割。
  if (turn <= 1) {
    return {
      target_mode: targetMode,
      force_safe: false,
      no_wave_hold: true,
      allow_support_np: true,
      sync_buff_with_np: true,
      prefer_same_color_chain: true,
      focus_danger_np: true,
      prefer_arts_charge: false,
      protect_support: protect,
      hold_np_turns: 0,
    };
  }
  return {
    target_mode: targetMode,
    force_safe: true,
    no_wave_hold: true,
    allow_support_np: true,
    sync_buff_with_np: false,
    prefer_same_color_chain: true,
    focus_danger_np: true,
    prefer_arts_charge: cfg.rechargeOnT2,
    protect_support: protect,
    hold_np_turns: 0,
  };
}

function makeGrandRule(cfg: GrandRuleConfig): StrategyDef {
  const defaultTempo: GrandTempo = cfg.defaultTempo ?? "balanced";
  let activeTempo: GrandTempo = defaultTempo;
  return defineStrategy({
    id: cfg.id,
    category: "general",
    keys: cfg.keys,
    name: cfg.name,
    target_mode: cfg.targetMode,
    force_safe: defaultTempo === "safe",
    no_wave_hold: true,
    allow_support_np: true,
    sync_buff_with_np: true,
    prefer_same_color_chain: true,
    focus_danger_np: true,
    prefer_arts_charge: defaultTempo === "safe" ? cfg.rechargeOnT2 : false,
    protect_support: cfg.protectSupport === true,
    status: "partial",
    source: SOURCE,
    notes: cfg.notes,
    onBattleStart: (info: QuestInfo) => {
      activeTempo = parseTempo(info.title || "", defaultTempo);
      return buildGrandPatch(activeTempo, 1, null, cfg);
    },
    onTurn: (state: BattleState) => buildGrandPatch(activeTempo, state.turn, state, cfg),
  });
}

// 匹配遵循「最长子串命中优先」；更具体键（EX 变体、认定战、解放战）同时排在通用键之前以防同长竞争。
export const grandDuelRules: StrategyDef[] = [
  // =========================================================================
  // 一、冠位钻研战（Ⅰ~Ⅶ / 100~100★★★；AP 40，默认 balanced）
  // =========================================================================
  makeGrandRule({
    id: "grand_duel:ex2_water",
    keys: [
      "冠位戴冠战-ex2-water",
      "冠位钻研战[额外职阶Ⅱ]水",
      "冠位钻研战〔ExtraⅡ〕水",
      "冠位钻研战-EX2-水",
    ],
    name: "冠位钻研战 EX2（水）：1主+2小防减伤速刷",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    notes: "Ⅶ级实测：水玛丽(Lv.100 HP 3,000,672，人/中立/善/女性/人型/从者) + 2×水碎片(各 654,246，地/魔性，每只提供 100 万不可贯通减伤且击破直扣本体 100 万 HP)；场地 EX2 +100% 特攻。多敌优先 adds_first，小怪全死切 focus_boss_first；speed 下残血<=15万跳过宝具动画。",
  }),
  makeGrandRule({
    id: "grand_duel:ex2_wind",
    keys: [
      "冠位戴冠战-ex2-wind",
      "冠位钻研战[额外职阶Ⅱ]风",
      "冠位钻研战〔ExtraⅡ〕风",
      "冠位钻研战-EX2-风",
    ],
    name: "冠位钻研战 EX2（风）：单体免控爆发速刷",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    notes: "风玛丽（星玛丽）：单体高血且免疫眩晕/精神异常，场地 EX2 +100% 特攻；集中全部 buff 与宝具爆发抢 1~2T，勿依赖控制。",
  }),
  makeGrandRule({
    id: "grand_duel:ex1_earth",
    keys: [
      "冠位戴冠战-ex1-earth",
      "冠位钻研战[额外职阶Ⅰ]地",
      "冠位钻研战[额外职阶Ⅰ]土",
      "冠位钻研战〔ExtraⅠ〕地",
      "冠位钻研战〔ExtraⅠ〕土",
    ],
    name: "冠位钻研战 EX1（地/土）：1主+2小先破小怪降耐性",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    notes: "地玛丽（土玛丽）：1主+2小，击破小怪削减本体耐性；优先 adds_first 清杂，仅剩本体后自动切 focus_boss_first。",
  }),
  makeGrandRule({
    id: "grand_duel:ex1_fire",
    keys: [
      "冠位戴冠战-ex1-fire",
      "冠位钻研战[额外职阶Ⅰ]火",
      "冠位钻研战〔ExtraⅠ〕火",
    ],
    name: "冠位钻研战 EX1（火）：单体爆发速刷",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    notes: "火玛丽（烈焰玛丽）：单体高血（约 300 万级，灼伤转回复），无复杂小怪机制；T1 全爆发抢 1~2T，避免灼伤型输出拖长战线。",
  }),
  makeGrandRule({
    id: "grand_duel:ex2",
    keys: ["冠位戴冠战-ex2", "冠位钻研战[额外职阶Ⅱ]", "冠位钻研战〔ExtraⅡ〕"],
    name: "冠位钻研战 EX2（通用）：默认按1主+2小处理",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    notes: "未识别风水变体时保守按水（1主+2小）清杂防减伤；若指定 variant=wind 则命中单体策略。",
  }),
  makeGrandRule({
    id: "grand_duel:ex1",
    keys: ["冠位戴冠战-ex1", "冠位钻研战[额外职阶Ⅰ]", "冠位钻研战〔ExtraⅠ〕"],
    name: "冠位钻研战 EX1（通用）：默认按1主+2小处理",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    notes: "未识别火地变体时保守按地（1主+2小）先破小怪降耐性；若指定 variant=fire 则命中单体策略。",
  }),
  makeGrandRule({
    id: "grand_duel:saber",
    keys: [
      "冠位戴冠战-saber",
      "冠位钻研战[剑兵]",
      "冠位钻研战[剑]",
      "冠位钻研战〔Saber〕",
    ],
    name: "冠位钻研战 剑（Saber）：空位·宫本武藏单体爆发",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    notes: "空位·宫本武藏 Lv.100（Ⅰ级约 352,130 起至Ⅶ级数百万；人/混沌/善/女性/人型/神性/从者）；宝具带无敌贯通与全体强化解除。单面不留技能，优先同色/三色 Brave 连携抢 1~2T 避免吃宝具。",
  }),
  makeGrandRule({
    id: "grand_duel:archer",
    keys: [
      "冠位戴冠战-archer",
      "冠位钻研战[弓兵]",
      "冠位钻研战[弓]",
      "冠位钻研战〔Archer〕",
    ],
    name: "冠位钻研战 弓（Archer）：吉尔伽美什单体速刷",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    notes: "吉尔伽美什 Lv.100（天/混沌/善/男性/人型/神性/王；高暴击与随机充能/王律之键），多为单体高血；推荐单体主 C 配合必中/特攻，T1 全爆发抢 1~2T。",
  }),
  makeGrandRule({
    id: "grand_duel:lancer",
    keys: [
      "冠位戴冠战-lancer",
      "冠位钻研战[枪兵]",
      "冠位钻研战[枪]",
      "冠位钻研战〔Lancer〕",
    ],
    name: "冠位钻研战 枪（Lancer）：因陀罗1主+2小清杂",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    notes: "因陀罗·摩迦婆（Ⅰ级 271,548 起）+ 2×伐折罗·摩耶（约 7~9 万起）；场地〔雷轰〕每回合固伤无回避单体，本体带与小怪联动的特殊耐性与卡封干扰。多敌优先 adds_first，清完小怪自动切 focus_boss_first。",
  }),
  makeGrandRule({
    id: "grand_duel:rider",
    keys: [
      "冠位戴冠战-rider",
      "冠位钻研战[骑兵]",
      "冠位钻研战[骑]",
      "冠位钻研战〔Rider〕",
    ],
    name: "冠位钻研战 骑（Rider）：诺亚·佐哈尔先清随从",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    notes: "诺亚·佐哈尔（星/秩序/善/男性/人型/骑乘/神性/爱人/人科）+ 随从（地/猛兽）。随从存活期间抬高 Boss 最大 HP/耐久；多敌优先 adds_first 配合全体宝具清随从，单敌自动切 focus_boss_first 配合 T2 蓝卡回充连发。",
  }),
  makeGrandRule({
    id: "grand_duel:caster",
    keys: [
      "冠位戴冠战-caster",
      "冠位钻研战[魔术师]",
      "冠位钻研战[术]",
      "冠位钻研战〔Caster〕",
    ],
    name: "冠位钻研战 术（Caster）：先破领主洛格雷斯再打所罗门",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    notes: "需终章_序进度 1 后开放。伪典·所罗门（地/混沌/恶/男/从者/王）+ 领主洛格雷斯（星/秩序/善/女/人型/龙/王/骑乘/阿尔托莉雅脸/圆卓）；洛格雷斯存活时给所罗门 20% 特殊耐性 + 60% 单体宝具耐性！务必 adds_first（或全体宝具卷死）后再打所罗门。",
  }),
  makeGrandRule({
    id: "grand_duel:assassin",
    keys: [
      "冠位戴冠战-assassin",
      "冠位钻研战[暗匿者]",
      "冠位钻研战[杀]",
      "冠位钻研战〔Assassin〕",
    ],
    name: "冠位钻研战 杀（Assassin）：苍之亚兹拉尔防即死速刷",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: false,
    notes: "苍之亚兹拉尔（Ⅶ级约 315 万）：开场/暴击带即死机制 + 需即死触发/破除的特殊毅力 + 魅惑/弱化高耐性。不要依赖控制链；T1 全力爆发抢速刷，balanced/safe 档保持危急宝具优先。",
  }),
  makeGrandRule({
    id: "grand_duel:berserker",
    keys: [
      "冠位戴冠战-berserker",
      "冠位钻研战[狂战士]",
      "冠位钻研战[狂]",
      "冠位钻研战〔Berserker〕",
    ],
    name: "冠位钻研战 狂（Berserker）：赫拉克勒斯·神之血速破",
    targetMode: "rush_break",
    addsFirst: false,
    rechargeOnT2: false,
    notes: "赫拉克勒斯·神之血 Lv.100（单体高血，狂阶高承受伤压力）；配合狂阶星图〔标的破坏〕降防红卡/同色连携抢 1~2T 速破（rush_break + 不留技能）。",
  }),

  // =========================================================================
  // 二、冠位解放战（前置一次性解锁，默认 safe 保稳）
  // =========================================================================
  makeGrandRule({
    id: "grand_duel:lib_saber",
    keys: ["冠位戴冠战-saber-lib", "冠位解放战[剑兵]", "冠位解放战[剑]", "冠位解放战〔Saber〕"],
    name: "冠位解放战 剑（Saber）：宫本武藏多血条稳过",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "前置解锁战（仅一次）：空位·宫本武藏多血条 + 五轮天象增益；默认 safe 档，关注宝具强解与无敌贯通。",
  }),
  makeGrandRule({
    id: "grand_duel:lib_archer",
    keys: ["冠位戴冠战-archer-lib", "冠位解放战[弓兵]", "冠位解放战[弓]", "冠位解放战〔Archer〕"],
    name: "冠位解放战 弓（Archer）：吉尔伽美什稳过",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "前置解锁战（仅一次）：吉尔伽美什随机充能/王律之键高爆伤；默认 safe 档并优先处理危险宝具。",
  }),
  makeGrandRule({
    id: "grand_duel:lib_lancer",
    keys: ["冠位戴冠战-lancer-lib", "冠位解放战[枪兵]", "冠位解放战[枪]", "冠位解放战〔Lancer〕"],
    name: "冠位解放战 枪（Lancer）：因陀罗清杂稳过",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "前置解锁战（仅一次）：因陀罗 + 伐折罗随从，雷轰固伤+耐性联动；默认 adds_first + safe 档。",
  }),
  makeGrandRule({
    id: "grand_duel:lib_rider",
    keys: ["冠位戴冠战-rider-lib", "冠位解放战[骑兵]", "冠位解放战[骑]", "冠位解放战〔Rider〕"],
    name: "冠位解放战 骑（Rider）：诺亚·佐哈尔清随从稳过",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "前置解锁战（仅一次）：诺亚·佐哈尔（770,268）+ 马(约7万)/狼(约1.1万)/鸡/蛇随从；默认 adds_first + safe 档。",
  }),
  makeGrandRule({
    id: "grand_duel:lib_caster",
    keys: ["冠位戴冠战-caster-lib", "冠位解放战[魔术师]", "冠位解放战[术]", "冠位解放战〔Caster〕"],
    name: "冠位解放战 术（Caster）：先破洛格雷斯再打所罗门",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "前置解锁战（仅一次）：所罗门(251,337/300,355) + 领主洛格雷斯(540,755)；洛格雷斯存活时给所罗门耐性，默认 adds_first + safe 档。",
  }),
  makeGrandRule({
    id: "grand_duel:lib_assassin",
    keys: ["冠位戴冠战-assassin-lib", "冠位解放战[暗匿者]", "冠位解放战[杀]", "冠位解放战〔Assassin〕"],
    name: "冠位解放战 杀（Assassin）：亚兹拉尔稳过",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "前置解锁战（仅一次）：亚兹拉尔(318,426)，含即死与特殊毅力机制；默认 safe 档 + 危急宝具优先。",
  }),
  makeGrandRule({
    id: "grand_duel:lib_berserker",
    keys: ["冠位戴冠战-berserker-lib", "冠位解放战[狂战士]", "冠位解放战[狂]", "冠位解放战〔Berserker〕"],
    name: "冠位解放战 狂（Berserker）：赫拉克勒斯稳过",
    targetMode: "rush_break",
    addsFirst: false,
    rechargeOnT2: false,
    defaultTempo: "safe",
    notes: "前置解锁战（仅一次）：赫拉克勒斯·神之血(390,413 起多血条)；狂阶高伤压力，默认 rush_break + safe 档。",
  }),
  makeGrandRule({
    id: "grand_duel:lib_ex",
    keys: [
      "冠位戴冠战-ex1-lib",
      "冠位戴冠战-ex2-lib",
      "冠位解放战[额外职阶",
      "冠位解放战〔Extra〕",
    ],
    name: "冠位解放战 EX：U-行星·奥尔加玛丽稳过",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "前置解锁战（仅一次）：U-行星·奥尔加玛丽（UnBeast，总统令与满充能强化机制）；默认 safe 档 + 蓝卡回充。",
  }),

  // =========================================================================
  // 三、冠位认定战（5 AP 红卡高难，仅一次，默认 safe 严防翻车）
  // =========================================================================
  makeGrandRule({
    id: "grand_duel:cert_saber",
    keys: ["冠位戴冠战-saber-cert", "冠位认定战[剑兵]", "冠位认定战[剑]", "冠位认定战〔Saber〕"],
    name: "冠位认定战 剑（Saber）：终槽5T无限毅力稳过",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "高难单次（5 AP）：空位·宫本武藏 4 血条，第 3 破槽后展开 5T 无限毅力与暴击/无敌贯通；默认 safe 档，建议带延迟/无敌贯通对策。",
  }),
  makeGrandRule({
    id: "grand_duel:cert_archer",
    keys: ["冠位戴冠战-archer-cert", "冠位认定战[弓兵]", "冠位认定战[弓]", "冠位认定战〔Archer〕"],
    name: "冠位认定战 弓（Archer）：破槽满充能+贯通稳过",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "高难单次（5 AP）：1 break 1T 宝具耐性，2 break 满充能+无敌贯通；默认 safe 档（当前无耐性图标识别，标注 partial），建议备眩晕/对肃正防御。",
  }),
  makeGrandRule({
    id: "grand_duel:cert_lancer",
    keys: ["冠位戴冠战-lancer-cert", "冠位认定战[枪兵]", "冠位认定战[枪]", "冠位认定战〔Lancer〕"],
    name: "冠位认定战 枪（Lancer）：难所高耐性+卡封稳过",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "高难单次（5 AP，难所）：高倍率特殊耐性 + 每回合 2 次随机卡封 + 伐折罗联动与毅力；默认 adds_first + safe 档 + 蓝卡回充。",
  }),
  makeGrandRule({
    id: "grand_duel:cert_rider",
    keys: ["冠位戴冠战-rider-cert", "冠位认定战[骑兵]", "冠位认定战[骑]", "冠位认定战〔Rider〕"],
    name: "冠位认定战 骑（Rider）：随从5次毅力+献祭复活稳过",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "高难单次（5 AP）：诺亚·佐哈尔会献祭随从复活，随从带 5 次/5T 毅力；默认 adds_first + safe 档 + 蓝卡回充。",
  }),
  makeGrandRule({
    id: "grand_duel:cert_caster",
    keys: ["冠位戴冠战-caster-cert", "冠位认定战[魔术师]", "冠位认定战[术]", "冠位认定战〔Caster〕"],
    name: "冠位认定战 术（Caster）：2骑限定+先破洛格雷斯稳过",
    targetMode: "adds_first",
    addsFirst: true,
    rechargeOnT2: true,
    defaultTempo: "safe",
    protectSupport: true,
    notes: "高难单次（5 AP，难所）：仅限 2 骑出击！洛格雷斯嘲讽+贯通充能；所罗门受宝具触发 3T 全体宝具耐性且宝具带强解。默认 adds_first + safe + protect_support。",
  }),
  makeGrandRule({
    id: "grand_duel:cert_assassin",
    keys: ["冠位戴冠战-assassin-cert", "冠位认定战[暗匿者]", "冠位认定战[杀]", "冠位认定战〔Assassin〕"],
    name: "冠位认定战 杀（Assassin）：即死与特殊毅力稳过",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "高难单次（5 AP）：开场/攻击带即死与需即死削减的特殊毅力，弱化/魅惑高耐性；默认 safe 档，建议带即死耐性/前排炮灰与即死技能。",
  }),
  makeGrandRule({
    id: "grand_duel:cert_berserker",
    keys: ["冠位戴冠战-berserker-cert", "冠位认定战[狂战士]", "冠位认定战[狂]", "冠位认定战〔Berserker〕"],
    name: "冠位认定战 狂（Berserker）：破槽封技+终槽毅力稳过",
    targetMode: "rush_break",
    addsFirst: false,
    rechargeOnT2: false,
    defaultTempo: "safe",
    notes: "高难单次（5 AP）：1 break 触发技能封印（直至发动宝具），终 break 1 次毅力（可眩晕延迟）；默认 rush_break + safe 档。",
  }),
  makeGrandRule({
    id: "grand_duel:cert_ex1",
    keys: ["冠位戴冠战-ex1-cert", "冠位认定战[额外职阶Ⅰ]", "冠位认定战〔ExtraⅠ〕"],
    name: "冠位认定战 EX1：U-行星·奥尔加玛丽稳过",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "高难单次（5 AP）：U-行星·奥尔加玛丽 Lv.150（HP 813,573+）；开场高额降攻 + 随机满充能即发宝具 + 总统令。默认 safe 档 + 蓝卡回充，建议带弱解/充能减少。",
  }),
  makeGrandRule({
    id: "grand_duel:cert_ex2",
    keys: ["冠位戴冠战-ex2-cert", "冠位认定战[额外职阶Ⅱ]", "冠位认定战〔ExtraⅡ〕"],
    name: "冠位认定战 EX2：U-行星·奥尔加玛丽稳过",
    targetMode: "focus_boss_first",
    addsFirst: false,
    rechargeOnT2: true,
    defaultTempo: "safe",
    notes: "高难单次（5 AP）：U-行星·奥尔加玛丽 Lv.150；开场高额降攻 + 随机满充能即发宝具 + 总统令。默认 safe 档 + 蓝卡回充，建议带弱解/充能减少。",
  }),
];
