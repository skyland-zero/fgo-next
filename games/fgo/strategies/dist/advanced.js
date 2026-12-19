// Generated from games/fgo/strategies/advanced/index.ts by games/fgo/tools/build_strategies.ts. DO NOT EDIT.
(function () {
  var module = { exports: {} };
  var exports = module.exports;
var __defProp = Object.defineProperty;
var __getOwnPropNames = Object.getOwnPropertyNames;
var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
var __hasOwnProp = Object.prototype.hasOwnProperty;
function __accessProp(key) {
  return this[key];
}
var __toCommonJS = (from) => {
  var entry = (__moduleCache ??= new WeakMap).get(from), desc;
  if (entry)
    return entry;
  entry = __defProp({}, "__esModule", { value: true });
  if (from && typeof from === "object" || typeof from === "function") {
    for (var key of __getOwnPropNames(from))
      if (!__hasOwnProp.call(entry, key))
        __defProp(entry, key, {
          get: __accessProp.bind(from, key),
          enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable
        });
  }
  __moduleCache.set(from, entry);
  return entry;
};
var __moduleCache;
var __returnValue = (v) => v;
function __exportSetter(name, newValue) {
  this[name] = __returnValue.bind(null, newValue);
}
var __export = (target, all) => {
  for (var name in all)
    __defProp(target, name, {
      get: all[name],
      enumerable: true,
      configurable: true,
      set: __exportSetter.bind(all, name)
    });
};

// games/fgo/strategies/advanced/index.ts
var exports_advanced = {};
__export(exports_advanced, {
  default: () => advanced_default
});
module.exports = __toCommonJS(exports_advanced);

// games/fgo/strategies/advanced/rules.ts
var rules = [
  {
    id: "advanced:沙盘魔女",
    category: "advanced",
    keys: [
      "沙盘魔女",
      "魔女的沙盒"
    ],
    name: "进阶·沙盘魔女：龙牙兵在场时美狄亚无视贯通回避，龙牙兵带战续，先清从属",
    target_mode: "adds_first",
    force_safe: true,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: true,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "进阶·沙盘魔女：龙牙兵在场时美狄亚无视贯通回避，龙牙兵带战续，先清从属"
  },
  {
    id: "advanced:小小的王",
    category: "advanced",
    keys: [
      "小小的王"
    ],
    name: "进阶·小小的王：13只多职阶巴西利斯克+毒/死亡补位，无战续",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "进阶·小小的王：13只多职阶巴西利斯克+毒/死亡补位，无战续"
  },
  {
    id: "advanced:五色之鬼",
    category: "advanced",
    keys: [
      "五色之鬼"
    ],
    name: "进阶·五色之鬼：二波击杀瞋恚之饿鬼引出青鬼，先清从属（饿鬼退场给青鬼+20万HP）",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: true,
    focus_danger_np: false,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "进阶·五色之鬼：二波击杀瞋恚之饿鬼引出青鬼，先清从属（饿鬼退场给青鬼+20万HP）"
  },
  {
    id: "advanced:头盔闪亮的赫克托耳",
    category: "advanced",
    keys: [
      "头盔闪亮的赫克托耳"
    ],
    name: "进阶·赫克托耳：15次伤害削减+每回合1次无敌，破防集火（无战续）",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: true,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "进阶·赫克托耳：15次伤害削减+每回合1次无敌，破防集火（无战续）"
  },
  {
    id: "advanced:邪龙小姐测验",
    category: "advanced",
    keys: [
      "邪龙小姐测验"
    ],
    name: "进阶·邪龙小姐测验：单敌90%全攻击耐性，优先Q/A/B同色三连携逐色解除（具体耐性颜色需识别，未实现）",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    prefer_same_color_chain: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "进阶·邪龙小姐测验：单敌90%全攻击耐性，优先Q/A/B同色三连携逐色解除（具体耐性颜色需识别，未实现）"
  },
  {
    id: "advanced:战斗训练程序",
    category: "advanced",
    keys: [
      "战斗训练程序",
      "战斗训练程序 总集篇",
      "战斗训练程序总集篇"
    ],
    name: "进阶·战斗训练程序总集篇：开场90%特殊耐性，宝具命中才换职阶并-15%耐性，先全体宝具剥耐性",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "进阶·战斗训练程序总集篇：开场90%特殊耐性，宝具命中才换职阶并-15%耐性，先全体宝具剥耐性"
  },
  {
    id: "advanced:赐予那灵魂安息",
    category: "advanced",
    keys: [
      "赐予那灵魂安息"
    ],
    name: "进阶·赐予那灵魂安息：稳健机制战（无明确战续证据）",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "进阶·赐予那灵魂安息：稳健机制战（无明确战续证据）"
  },
  {
    id: "advanced:八大蛇王",
    category: "advanced",
    keys: [
      "八大蛇王"
    ],
    name: "进阶·八大蛇王：各带增益、灼伤可无效化，无战续",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "进阶·八大蛇王：各带增益、灼伤可无效化，无战续"
  },
  {
    id: "advanced:谜之末日装置破坏指令",
    category: "advanced",
    keys: [
      "谜之末日装置破坏指令",
      "谜之末日装置"
    ],
    name: "进阶·末日装置：1次回避/宝具耐性+击杀色耐性+7回合限时，无战续",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "进阶·末日装置：1次回避/宝具耐性+击杀色耐性+7回合限时，无战续"
  },
  {
    id: "advanced:为爱而生的少女",
    category: "advanced",
    keys: [
      "为爱而生的少女",
      "清姬"
    ],
    name: "第10弹·清姬：637k HP+30次1次无敌，3女性在场NP-50%，避免多回合用礼装技能",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "第10弹·清姬：637k HP+30次1次无敌，3女性在场NP-50%；御主技能会触发强解/满充/宝具耐性，避免连续用礼装技能"
  },
  {
    id: "advanced:无敌之力与神之智慧",
    category: "advanced",
    keys: [
      "无敌之力与神之智慧"
    ],
    name: "第17弹·齐格鲁德：三血条2倍血，单体集火速破",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "第17弹·齐格鲁德：三血条，每次break补4~6次无敌，无技能封印/行动不能时每回合重挂4次无敌，需多段/贯通速破"
  },
  {
    id: "advanced:战斗训练程序 三骑士篇",
    category: "advanced",
    keys: [
      "战斗训练程序 三骑士篇",
      "战斗训练程序三骑士篇"
    ],
    name: "进阶·三骑士篇：训练程序职阶相性变更，克制伤害3倍/被克6倍",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "按克制集火并优先击杀残血；克制识别依赖选卡启发式"
  },
  {
    id: "advanced:骨骨强健",
    category: "advanced",
    keys: [
      "骨骨强健"
    ],
    name: "进阶·骨骨强健：三狂各带Q/A/B骨折耐性下降，叠层后易伤",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    prefer_same_color_chain: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "同色连携可叠对应骨折耐性下降；具体色卡分配未识别"
  },
  {
    id: "advanced:战斗训练程序 四骑士篇",
    category: "advanced",
    keys: [
      "战斗训练程序 四骑士篇",
      "战斗训练程序四骑士篇"
    ],
    name: "进阶·四骑士篇：杀/术/骑相性变更，Assassin? 变狂阶时改写相性",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "下三骑相性变更且杀阶可变狂；按克制与残血保守选卡"
  },
  {
    id: "advanced:粉骨碎骨",
    category: "advanced",
    keys: [
      "粉骨碎骨"
    ],
    name: "进阶·粉骨碎骨：击败大流士即胜，不死队死亡解除其全攻击耐性层",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "大流士带30层5%全耐性且每回合补满不死队；清从属解层，但需防无限清小怪"
  },
  {
    id: "advanced:虽然话才说到一半",
    category: "advanced",
    keys: [
      "虽然话才说到一半",
      "虽然话才说一半"
    ],
    name: "进阶·虽然话才说到一半：无限补充飞龙+首回合满充能风暴飞龙",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "敌人被击倒立刻补充，风暴飞龙登场首回合满充能；无特殊胜利条件，稳健清场"
  },
  {
    id: "advanced:救国的英雄",
    category: "advanced",
    keys: [
      "救国的英雄"
    ],
    name: "进阶·救国的英雄：4波，元帅/士兵死亡互相强化",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "元帅死亡给全军+10万HP/1500伤害/毅力，士兵死亡强化元帅；优先压高危"
  },
  {
    id: "advanced:CRUSH!!",
    category: "advanced",
    keys: [
      "CRUSH!!",
      "CRUSH"
    ],
    name: "进阶·CRUSH!!：emeth 99%特殊耐性，击杀e可-12万HP",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "emeth受击4%叠CRUSH招e，e死亡使emeth-12万HP；e满充能放宝具，先清e"
  },
  {
    id: "advanced:疯狂的夜晚",
    category: "advanced",
    keys: [
      "疯狂的夜晚"
    ],
    name: "进阶·疯狂的夜晚：击败兰斯洛特即胜，小怪被投掷造成封印/眩晕",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "小怪每回合补充，兰斯洛特会即死小怪并投掷施加宝具/技能封印或眩晕；集火本体"
  },
  {
    id: "advanced:正在写作中",
    category: "advanced",
    keys: [
      "正在写作中"
    ],
    name: "进阶·正在写作中：安徒生无敌+90%防，需清红舞鞋/人鱼公主解除",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "红舞鞋登场解无敌，人鱼公主登场解除防御/眩晕与宝具封印；先清从属再打安徒生"
  },
  {
    id: "advanced:鸟类恐慌",
    category: "advanced",
    keys: [
      "鸟类恐慌"
    ],
    name: "进阶·鸟类恐慌：绯红勇者20层生命，杀鸡解层但会招更多鸡",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "勇者自带1次3万毅力；初始鸡与召唤鸡死亡各解1层生命并招4只鸡，3回合后鸡被激怒一次解5层"
  },
  {
    id: "advanced:法规之城",
    category: "advanced",
    keys: [
      "法规之城"
    ],
    name: "进阶·法规之城：强化禁止令+每3n回合有强化即全体强解/攻降50%/束缚",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    avoid_buff_skills: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "每3n回合若敌我存在强化则触发违规惩罚；开启 avoid_buff_skills 避免主动增益，优先击杀坏父"
  },
  {
    id: "advanced:禁忌的魔导书",
    category: "advanced",
    keys: [
      "禁忌的魔导书"
    ],
    name: "进阶·禁忌的魔导书：蓝胡子12次2500减伤+每回合充能1，击杀后书每回合回1万/满充能",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "蓝胡子死亡后召唤螺湮城教本，书每回合回血1万且满充能；先压蓝胡子再迅速清书"
  },
  {
    id: "advanced:战斗训练程序 额外职阶篇Ⅰ",
    category: "advanced",
    keys: [
      "战斗训练程序 额外职阶篇Ⅰ",
      "战斗训练程序 额外职阶篇I",
      "战斗训练程序 额外职阶篇 1"
    ],
    name: "进阶·额外职阶篇Ⅰ：他/降/披相性变更，击杀分别加充能/降暴/宝具封印",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "他阶死亡给全队每回合+1充能，降阶降暴，披阶封宝具3回合；按克制顺序击杀"
  },
  {
    id: "advanced:丧尸危机",
    category: "advanced",
    keys: [
      "丧尸危机"
    ],
    name: "进阶·丧尸危机：6阶段，感染≥7即死并解毅力，医疗组可解感染",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "感染每回合-300HP，≥7触发紧急退去(强解毅力+即死)；医疗组可解1个感染，感染计数未识别"
  },
  {
    id: "advanced:铮铮骨气",
    category: "advanced",
    keys: [
      "铮铮骨气"
    ],
    name: "进阶·铮铮骨气：茨木151万+双臂提供25%防/暴击耐性，手臂再生",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "双臂在场各给25%防与暴击耐性；手臂死亡三回合后可再生，双臂皆死茨木每回合+5充能；保守集火本体"
  },
  {
    id: "advanced:狼游戏",
    category: "advanced",
    keys: [
      "狼游戏"
    ],
    name: "进阶·狼游戏：随机6恶狼混在善狼中，需身份推理",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "fail_safe",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "恶狼随机配置且需根据红光/提示推理，误杀善狼会失败；自动不保证推理，仅保守"
  },
  {
    id: "advanced:Chivalry",
    category: "advanced",
    keys: [
      "Chivalry"
    ],
    name: "进阶·Chivalry：6骑士每回合随机阵型给两职阶80%耐性并满充能",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "击杀3名后敌方宝具威力+30%；阵型耐性未识别，按克制与残血保守选卡"
  },
  {
    id: "advanced:爱林的守护者",
    category: "advanced",
    keys: [
      "爱林的守护者"
    ],
    name: "进阶·爱林的守护者：芬恩每回合回1万×5、最大HP+10万、50%宝具耐性+魅惑",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "芬恩毒无效、Arts性能/耐性+30%，每回合回血5次；集火速攻并防魅惑"
  },
  {
    id: "advanced:吾渴望并控诉",
    category: "advanced",
    keys: [
      "吾渴望并控诉"
    ],
    name: "进阶·吾渴望并控诉：3波恶魔，契约恶魔强化崇拜者并即死队友",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "崇拜者开场召唤恶魔并退场；契约恶魔给崇拜者攻/耐性/弱化无效，3回合即死崇拜者并强化自身；优先清契约恶魔"
  },
  {
    id: "advanced:半人马娶亲",
    category: "advanced",
    keys: [
      "半人马娶亲"
    ],
    name: "进阶·半人马娶亲：无魅惑时90%特殊耐性+500%即死耐性，女性被特攻",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "fail_safe",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "需魅惑破90%耐性与即死耐性；女性/性别不明触发敌方强化，魅惑链未自动"
  },
  {
    id: "advanced:天地天空大旋转",
    category: "advanced",
    keys: [
      "天地天空大旋转",
      "天地天空大回転"
    ],
    name: "进阶·天地天空大旋转：弗格斯2血条，每次宝具后地形循环",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "地形循环：干枯大地NP-30%、水底强化无效、火碎弹灼伤、天之福音宝具封印/回血、平静大地无效果；地形未识别"
  },
  {
    id: "advanced:迦勒底式战术教学",
    category: "advanced",
    keys: [
      "迦勒底式战术教学"
    ],
    name: "进阶·迦勒底式战术教学：教官/魔鬼教官每回合随机90%耐性两种色卡",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "不同教官分别耐性两种色卡，魔鬼教官每回合随机；按克制与残血保守选卡，避免被高耐性卡拖回合"
  },
  {
    id: "advanced:战斗训练程序 额外职阶篇Ⅱ",
    category: "advanced",
    keys: [
      "战斗训练程序 额外职阶篇Ⅱ",
      "战斗训练程序 额外职阶篇II",
      "战斗训练程序 额外职阶篇 2"
    ],
    name: "进阶·额外职阶篇Ⅱ：裁/仇/月相性变更，BBbreak1强解+满充能",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "仇阶死亡给全队回避3次，裁阶死亡给最大HP+50%；BBbreak1强解+NP-100%+无敌贯通，优先破条"
  },
  {
    id: "advanced:诅咒之宅",
    category: "advanced",
    keys: [
      "诅咒之宅"
    ],
    name: "进阶·诅咒之宅：6杀阶亡灵，死亡给全队诅咒；每回合随机单体无敌",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "带无敌目标受击会触发额外降攻/降防/眩晕/咒厄并叠诅咒；随机无敌未识别，稳健清场"
  },
  {
    id: "advanced:森林女王，奋力制定战术",
    category: "advanced",
    keys: [
      "森林女王，奋力制定战术",
      "森林女王"
    ],
    name: "进阶·森林女王，奋力制定战术：先清三队护卫(前卫给45%宝具耐性)再打女王",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "前卫在场给全体45%宝具耐性，中卫普攻拆强化，后卫高暴击；清完护卫后女王登场每回合+1充能并叠攻"
  },
  {
    id: "advanced:以武制天下",
    category: "advanced",
    keys: [
      "以武制天下"
    ],
    name: "进阶·以武制天下：第六天魔王13次1万减伤；break1给2次10%毅力+强解+灼伤",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "每回合+1充能、受击叠暴击率；break1强解+灼伤+2次毅力，速破血条防宝具"
  },
  {
    id: "advanced:被创造者之梦",
    category: "advanced",
    keys: [
      "被创造者之梦"
    ],
    name: "进阶·被创造者之梦：人工生命体即死队友叠攻/耐性/2次毅力",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "每即死2名队友回1万并叠攻/耐性/2次毅力；每回合召唤亡灵，集火本体"
  },
  {
    id: "advanced:沙滩上的炙热一刻",
    category: "advanced",
    keys: [
      "沙滩上的炙热一刻"
    ],
    name: "进阶·沙滩上的炙热一刻：亲卫队给梅芙45%宝具/暴击耐性并在受宝具时给自己毅力",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "先清两名亲卫队再打梅芙；梅芙开局魅惑+精神耐性下降，库丘林在场会触发额外眩晕/满充"
  },
  {
    id: "advanced:不可满足的欲望",
    category: "advanced",
    keys: [
      "不可满足的欲望"
    ],
    name: "进阶·不可满足的欲望：奇美拉捕食队友叠buff并进化",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "奇美拉每回合捕食队友获得增益并解空腹，空腹≤7变白、0变超级奇美拉；速杀本体阻止饱腹进化"
  },
  {
    id: "advanced:书籍的故事 迦勒底版",
    category: "advanced",
    keys: [
      "书籍的故事 迦勒底版",
      "书籍的故事"
    ],
    name: "进阶·书籍的故事 迦勒底版：黄金冠军500%耐性+100万减伤，每本咒书死亡-10万HP",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "三色咒书分别耐物理/Arts/Quick并有高额色卡耐性；每死一本冠军-10万HP，先清书再打本体"
  },
  {
    id: "advanced:死牙之兽",
    category: "advanced",
    keys: [
      "死牙之兽"
    ],
    name: "进阶·死牙之兽：鏖杀狂王3条血+4层宝具耐性(宝具命中解除)",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "宝具命中解1层宝具耐性；break1每回合+2充能+暴击耐性，break2满充能+攻防+宝具后自充，速破"
  },
  {
    id: "advanced:与无聊精灵们的嬉戏",
    category: "advanced",
    keys: [
      "与无聊精灵们的嬉戏"
    ],
    name: "进阶·与无聊精灵们的嬉戏：需按Q/A/B计数避免坏计数/极坏计数",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "fail_safe",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "刷好计数(9次)消日常，坏计数3次或宝具极坏会强化敌方；隐藏计数未识别，仅保守"
  },
  {
    id: "advanced:蒸汽式究极解析装置",
    category: "advanced",
    keys: [
      "蒸汽式究极解析装置"
    ],
    name: "进阶·蒸汽式究极解析装置：蒸汽科学家191万；锅炉/冷却手交替给解析与灼伤",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "每回合解析叠充能/随机增益，9解析后回满+无敌贯通；锅炉手降攻防/灼伤，冷却手回血；手部机制未识别"
  },
  {
    id: "advanced:欢迎来到龙沙龙",
    category: "advanced",
    keys: [
      "欢迎来到龙沙龙",
      "龙沙龙"
    ],
    name: "进阶·欢迎来到龙沙龙：需控制VIP龙「照顾」层数决定break后强度/奖励",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "fail_safe",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "攻击/受击/普攻叠照顾，10/15/25/30层触发回血/解除/拒绝离店毅力；精确计数未识别"
  },
  {
    id: "advanced:向暴风雨咆哮",
    category: "advanced",
    keys: [
      "向暴风雨咆哮"
    ],
    name: "进阶·向暴风雨咆哮：击杀身披暴风雨的狮子即胜并使狂犬撤退",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "无阳光时狂犬会退场并召唤狮子；狮子登场后场景锁定暴雨，击杀狮子后全部狂犬撤退"
  },
  {
    id: "advanced:闪耀的王冠",
    category: "advanced",
    keys: [
      "闪耀的王冠"
    ],
    name: "进阶·闪耀的王冠：阿周那每回合轮换75%色卡/宝具或暴击耐性",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    status: "fail_safe",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "每回合随机耐性Q/A/B与宝具/暴击，并按受击色卡自强化；轮换耐性未识别，仅保守"
  },
  {
    id: "advanced:灵魂暴食者",
    category: "advanced",
    keys: [
      "灵魂暴食者"
    ],
    name: "进阶·灵魂暴食者：无每回合回血时敌方吸收HP且对宝具/暴击高耐性",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "boss首次行动前给强化无效3次并拆3个强化；对无回血目标宝具/暴击90%耐性；回血状态未识别"
  },
  {
    id: "advanced:应避讳的实验",
    category: "advanced",
    keys: [
      "应避讳的实验"
    ],
    name: "进阶·应避讳的实验：6受检体各1~3次毅力，触发后变形+3回合强制即死",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell 迦勒底之门/进阶关卡",
    notes: "受检体α/β毅力触发后变形并叠攻/防/充能，3回合后强制即死；每回合防弹给未变形者目标集中，需AOE与续航"
  }
];

// games/fgo/strategies/advanced/hera_glory.ts
var heraGlory = {
  id: "advanced:赫拉的荣耀",
  category: "advanced",
  keys: [
    "赫拉的荣耀"
  ],
  name: "进阶·赫拉的荣耀：赫拉克勒斯11次满血毅力+受击叠色卡耐性，第13回合撤退",
  target_mode: "stall_survive",
  force_safe: true,
  prefer_arts_charge: true,
  no_wave_hold: true,
  detect_immortal_boss: true,
  status: "partial",
  source: "Mooncell 迦勒底之门/进阶关卡",
  notes: "每回合解锁新技能(第12回合满充能+无敌贯通)，第13回合撤退；以撑回合为主，避免交空资源",
  onTurn(state) {
    if ((state.turn ?? 0) >= 5) {
      return {
        force_safe: true,
        prefer_arts_charge: true,
        no_wave_hold: true,
        focus_danger_np: true
      };
    }
    return null;
  }
};

// games/fgo/strategies/advanced/mystic_dry_eye.ts
var mysticDryEye = {
  id: "advanced:神秘干眼",
  category: "advanced",
  keys: [
    "神秘干眼"
  ],
  name: "进阶·神秘干眼：50%特殊耐性+10层魔术泪液，晴天攻击解层、雨天转水边",
  target_mode: "focus_boss_first",
  force_safe: true,
  prefer_arts_charge: true,
  no_wave_hold: true,
  status: "partial",
  source: "Mooncell 迦勒底之门/进阶关卡",
  notes: "泪液每层+5%耐性；晴天普攻解1/宝具解2，雨天停手蓄NP；天气未识别",
  onTurn(state) {
    const turn = state.turn ?? 0;
    const rainy = turn >= 2 && ((turn - 2) % 5 === 0 || (turn - 2) % 5 === 1);
    return { hold_np_turns: rainy ? 255 : 0 };
  }
};

// games/fgo/strategies/advanced/shakha_training.ts
var shakhaTraining = {
  id: "advanced:斯卡哈队长的特别指导",
  category: "advanced",
  keys: [
    "斯卡哈队长的特别指导",
    "斯卡哈队长的特別指导"
  ],
  name: "进阶·斯卡哈队长的特别指导：99%耐性+3次10万毅力，第3次行动后宝具窗口",
  target_mode: "focus_boss_first",
  force_safe: true,
  prefer_arts_charge: true,
  no_wave_hold: true,
  hold_np_turns: 3,
  status: "auto",
  source: "Mooncell 迦勒底之门/进阶关卡",
  notes: "前3回合按Q/A/B顺序减特训并增伤；第3次行动后2回合宝具耐性-75%，前3回合留宝具后在窗口爆发",
  onTurn(state) {
    const turn = state.turn ?? 0;
    if (turn === 1)
      return { card_combo: "111", hold_np_turns: 3 };
    if (turn === 2)
      return { card_combo: "000", hold_np_turns: 3 };
    if (turn === 3)
      return { card_combo: "222", hold_np_turns: 3 };
    if (turn === 4 || turn === 5)
      return { card_combo: "", hold_np_turns: 0 };
    return { card_combo: "" };
  }
};

// games/fgo/strategies/advanced/poison_paradise.ts
var poisonParadise = {
  id: "advanced:毒药☆天堂",
  category: "advanced",
  keys: [
    "毒药☆天堂",
    "毒药天堂"
  ],
  name: "进阶·毒药☆天堂：全体毒1000/10T，缩壳怪1回合99%宝具耐性",
  target_mode: "multi_class_sweep",
  force_safe: true,
  prefer_arts_charge: true,
  no_wave_hold: true,
  status: "partial",
  source: "Mooncell 迦勒底之门/进阶关卡",
  notes: "每波6只毒寄居蟹，死亡解我方1个毒；缩壳怪需等1回合再交宝具",
  onTurn(state) {
    const turn = state.turn ?? 0;
    return { hold_np_turns: turn <= 1 ? 255 : 0 };
  }
};

// games/fgo/strategies/advanced/puppet_formation.ts
var puppetFormation = {
  id: "advanced:机关人偶阵型",
  category: "advanced",
  keys: [
    "机关人偶阵型"
  ],
  name: "进阶·机关人偶阵型：6只杀阶人偶，装置降攻防/演奏加攻/报时给充能眩晕",
  target_mode: "multi_class_sweep",
  force_safe: true,
  prefer_arts_charge: false,
  no_wave_hold: true,
  status: "partial",
  source: "Mooncell 迦勒底之门/进阶关卡",
  notes: "装置人偶每3回合降攻防，演奏人偶2倍数回合加护卫攻，报时人偶给充能/眩晕；优先高危",
  onTurn(state) {
    const turn = state.turn ?? 0;
    if (turn === 1 || turn % 3 === 0)
      return { name_priority: ["装置人偶"] };
    if (turn % 2 === 0)
      return { name_priority: ["演奏人偶", "装置人偶"] };
    return { name_priority: ["报时人偶"] };
  }
};

// games/fgo/strategies/advanced/index.ts
var strategies = [...rules, heraGlory, mysticDryEye, shakhaTraining, poisonParadise, puppetFormation];
var advanced_default = strategies;

  var __api = module.exports && (module.exports.default || module.exports);
  var __list = Array.isArray(__api) ? __api : (__api && Array.isArray(__api.strategies) ? __api.strategies : null);
  if (!__list) throw new Error("strategy bundle must export default StrategyDef[]");
  var __bundles = globalThis.__fgoStrategyBundles || (globalThis.__fgoStrategyBundles = []);
  __bundles.push({ category: "advanced", strategies: __list });
})();
