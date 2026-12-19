// Generated from games/fgo/strategies/main_story/index.ts by games/fgo/tools/build_strategies.ts. DO NOT EDIT.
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

// games/fgo/strategies/main_story/index.ts
var exports_main_story = {};
__export(exports_main_story, {
  default: () => main_story_default
});
module.exports = __toCommonJS(exports_main_story);

// games/fgo/strategies/main_story/rules.ts
var rules = [
  {
    id: "main_story:叹息之壁",
    category: "main_story",
    keys: [
      "叹息之壁",
      "圣都正门",
      "光辉之银腕",
      "不夜的高文",
      "太阳骑士高文"
    ],
    name: "第6特异点·高文：50%全耐性与每回合+2充能防翻车",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "第6特异点·高文：50%全耐性与每回合+2充能防翻车"
  },
  {
    id: "main_story:狮子王",
    category: "main_story",
    keys: [
      "狮子王",
      "女神伦戈米尼亚德"
    ],
    name: "第6特异点·狮子王：高压无敌贯通光炮对策",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "第6特异点·狮子王：高压无敌贯通光炮对策"
  },
  {
    id: "main_story:羽蛇神",
    category: "main_story",
    keys: [
      "羽蛇神",
      "有翼之蛇",
      "你好，太阳女神"
    ],
    name: "第7特异点11-1羽蛇神：善属性攻击无效/中庸恶减半，撑5回合自动胜（禁善属性打手）",
    target_mode: "stall_survive",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "第7特异点11-1羽蛇神：善属性攻击无效/中庸恶减半，撑5回合自动胜（禁善属性打手）"
  },
  {
    id: "main_story:太阳的神殿",
    category: "main_story",
    keys: [
      "太阳的神殿",
      "魁札尔"
    ],
    name: "第7特异点12-4羽蛇神：善属性无效/中庸恶减半，高难选项攻击力+100%",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "partial",
    source: "Mooncell",
    notes: "第7特异点12-4羽蛇神：善属性无效/中庸恶减半，高难选项攻击力+100%"
  },
  {
    id: "main_story:魔兽母神",
    category: "main_story",
    keys: [
      "魔兽母神",
      "戈耳工",
      "提亚马特",
      "绝对魔兽战线美索不达米亚"
    ],
    name: "第7特异点提亚马特/戈耳工：魔眼A++等回合结束条件（非战续），多数节点撑回合",
    target_mode: "stall_survive",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "第7特异点提亚马特/戈耳工：魔眼A++等回合结束条件（非战续），多数节点撑回合"
  },
  {
    id: "main_story:魔神王盖提亚",
    category: "main_story",
    keys: [
      "魔神王盖提亚"
    ],
    name: "终章12-1魔神王盖提亚：100万血+弱化无效+毅力(100%HP)，满充能自动结束",
    target_mode: "stall_survive",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: true,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell",
    notes: "终章12-1魔神王盖提亚：100万血+弱化无效+毅力(100%HP)，满充能自动结束"
  },
  {
    id: "main_story:人王盖提亚",
    category: "main_story",
    keys: [
      "人王盖提亚",
      "盖提亚",
      "冠位时间神殿"
    ],
    name: "终局人王盖提亚：首回合人理装弹宝威+1000%×3+贯通，前3回合宝具耐性极高须不交宝具",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    hold_np_turns: 3,
    status: "auto",
    source: "Mooncell",
    notes: "终局人王盖提亚：首回合人理装弹宝威+1000%×3+贯通，前3回合宝具耐性极高须不交宝具"
  },
  {
    id: "main_story:梅加洛斯",
    category: "main_story",
    keys: [
      "梅加洛斯",
      "黄金乡的Berserker"
    ],
    name: "1.5部雅戈泰·梅加洛斯：耗掉3/4次战续(回50%HP)，每3回合目标集中+高伤",
    target_mode: "focus_boss_first",
    force_safe: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    detect_immortal_boss: false,
    status: "auto",
    source: "Mooncell",
    notes: "1.5部雅戈泰·梅加洛斯：耗掉3/4次战续(回50%HP)，每3回合目标集中+高伤"
  },
  {
    id: "main_story:英灵剑豪",
    category: "main_story",
    keys: [
      "英灵剑豪",
      "番胜负",
      "宝藏院胤舜",
      "巴御前",
      "望月千代女",
      "厌离秽土",
      "柳生但马守",
      "天草四郎",
      "宿业"
    ],
    name: "1.5部下总国剑豪决战：禁好友/武藏强制首发/多血条单体，优先助战宝具",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "1.5部下总国剑豪决战：禁好友/武藏强制首发/多血条单体，优先助战宝具"
  },
  {
    id: "main_story:阿比盖尔",
    category: "main_story",
    keys: [
      "阿比盖尔",
      "魔女审判",
      "虚空之扉"
    ],
    name: "1.5部塞勒姆·阿比盖尔：灭气恐惧+8-4三次满血复活(共杀4次)且NP先强解后伤害，勿用不死跳过",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "1.5部塞勒姆·阿比盖尔：灭气恐惧+8-4三次满血复活(共杀4次)且NP先强解后伤害，勿用不死跳过"
  },
  {
    id: "main_story:伊凡雷帝",
    category: "main_story",
    keys: [
      "伊凡雷帝",
      "米诺陶洛斯",
      "无间冰焰",
      "始皇帝"
    ],
    name: "第2部前半主线王：伊凡雷帝21-1撑4回合自动胜、21-2为3血条+强解；米诺陶洛斯仅高血无破条；始皇帝按常规集火",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "伊凡雷帝21-1撑4回合自动胜、21-2三血条+强解；米诺陶洛斯仅高血、无破条；始皇帝常规集火"
  },
  {
    id: "main_story:苏尔特尔",
    category: "main_story",
    keys: [
      "苏尔特尔"
    ],
    name: "2.2苏尔特尔：锁NPC齐格鲁德、3血条、break后强化无效/技能封印/精神弱化免疫",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "partial",
    source: "Mooncell 主线关卡配置",
    notes: "2.2苏尔特尔：锁NPC齐格鲁德、3血条、break后强化无效/技能封印/精神弱化免疫"
  },
  {
    id: "main_story:阿周那〔Alter〕",
    category: "main_story",
    keys: [
      "阿周那〔Alter〕",
      "超级迦尔纳",
      "阿什瓦塔曼",
      "创世灭亡轮回"
    ],
    name: "2.4创世灭亡轮回：阿周那Alter弱体无效+30%全耐不可解、break后强解+满充能；空想树/马嘶优先空想树",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 主线关卡配置",
    notes: "弱体无效+30%全耐不可解，break后强解+满充能；空想树/马嘶优先空想树"
  },
  {
    id: "main_story:海神波塞冬",
    category: "main_story",
    keys: [
      "海神波塞冬",
      "波塞冬核心",
      "宙斯"
    ],
    name: "2.5亚特兰蒂斯/奥林波斯·波塞冬/宙斯：先清核心部件再压本体",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 主线关卡配置",
    notes: "先清核心部件再压本体"
  },
  {
    id: "main_story:神明坠落之日",
    category: "main_story",
    keys: [
      "神明坠落之日",
      "德墨忒尔"
    ],
    name: "2.5.2奥林波斯·德墨忒尔：强制凯妮斯助战高回复限时爆破",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 主线关卡配置",
    notes: "强制凯妮斯助战，高回复限时爆破"
  },
  {
    id: "main_story:阿佛洛狄忒",
    category: "main_story",
    keys: [
      "阿佛洛狄忒",
      "基尔什塔利亚",
      "沃戴姆"
    ],
    name: "2.5.2阿佛洛狄忒/基尔什塔利亚：开局魅惑/NP-100%/即死耐性↓，break1技能封印+强解；基尔未杀回30%",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 主线关卡配置",
    notes: "开局魅惑/NP-100%/即死耐性↓，break1技能封印+强解"
  },
  {
    id: "main_story:芦屋道满",
    category: "main_story",
    keys: [
      "芦屋道满"
    ],
    name: "2.5.5芦屋道满：宝具高概率即死+道满之咒3回合100%即死，弱解/即死无效，勿叠debuff",
    target_mode: "focus_boss_first",
    force_safe: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell 主线关卡配置",
    notes: "宝具高概率即死+道满之咒3回合100%即死，弱解/即死无效，勿叠debuff"
  },
  {
    id: "main_story:凯尔努诺斯",
    category: "main_story",
    keys: [
      "凯尔努诺斯",
      "诅咒之手",
      "科尔努诺斯"
    ],
    name: "2.6凯尔努诺斯：速攻破咒层(开局7层)，普攻解层+弱体解除/对肃正防御，break1技能封印",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "2.6 凯尔努诺斯/科尔努诺斯：开局7层咒层，普攻解层+弱体解除/对肃正防御，break1技能封印"
  },
  {
    id: "main_story:妖精骑士",
    category: "main_story",
    keys: [
      "妖精骑士"
    ],
    name: "2.6 妖精骑士通用兜底：具体关键战见专条",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "原「妖精骑士/美露莘/芭班·希/伍德沃斯/女王摩根/伏提庚」合并规则拆分后的兜底；具体战由更长 key 优先命中"
  },
  {
    id: "main_story:卡玛佐兹",
    category: "main_story",
    keys: [
      "卡玛佐兹"
    ],
    name: "2.7卡玛佐兹：宝具耐性约50%，优先暴击；同回合≤2技能，先强解行动不能无效(3T)再眩晕",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: false,
    focus_danger_np: true,
    max_skills_per_turn: 2,
    status: "auto",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "宝具耐性约50%，优先暴击；同回合≤2技能，先强解行动不能无效再眩晕"
  },
  {
    id: "main_story:ORT",
    category: "main_story",
    keys: [
      "ORT",
      "奥尔特"
    ],
    name: "2.7 ORT总力战：16条血/从者用过不可再用/血量继承，低战力放21节、高战力留22节（跨场资源分配，单场仅集火）",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "partial",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "2.7 ORT总力战：从者用过不可再用/DATA LOST，低战力放21节、高战力留22节；单场集火，具体22-7/22-8见专条"
  },
  {
    id: "main_story:特拉洛克",
    category: "main_story",
    keys: [
      "特拉洛克",
      "杜尔迦",
      "迦梨",
      "难攻不落"
    ],
    name: "2.7特拉洛克：每回合全体非浮游眩晕，治疗/防御优先护NPC尼莫（嘲讽主体未实现），每回合回3万",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    protect_support: true,
    status: "auto",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "每回合全体非浮游眩晕，治疗/防御优先护NPC尼莫；每回合回3万"
  },
  {
    id: "main_story:梅塔特隆",
    category: "main_story",
    keys: [
      "梅塔特隆"
    ],
    name: "奏章IV梅塔特隆：固定NPC+10回合限时、选项改难度；杀小怪罚则不适用于此",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    avoid_aoe_when_adds: false,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "固定NPC+10回合限时，选项改难度；杀小怪罚则不适用于此"
  },
  {
    id: "main_story:岸波白野",
    category: "main_story",
    keys: [
      "岸波白野",
      "BB宇宙",
      "新灵长后继战"
    ],
    name: "奏章III：锁助战；13节break永续对肃正防御需岸波白野宝具解除，17节形态变化需BB宇宙skill2强解",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "奏章III：锁助战；13节break永续对肃正防御需岸波白野宝具解除，17节形态变化需BB宇宙skill2强解"
  },
  {
    id: "main_story:所罗门",
    category: "main_story",
    keys: [
      "所罗门"
    ],
    name: "终局11节所罗门：频繁回避，需必中/无敌贯通骑阶助战",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell",
    notes: "终局11节所罗门：频繁回避，需必中/无敌贯通骑阶助战"
  },
  {
    id: "main_story:高扬斯卡娅",
    category: "main_story",
    keys: [
      "高扬斯卡娅"
    ],
    name: "2.5.2高扬斯卡娅/队长：人科特攻、首发达无敌贯通、break强解",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell 主线关卡配置",
    notes: "2.5.2高扬斯卡娅/队长：人科特攻、首发达无敌贯通、break强解"
  },
  {
    id: "main_story:刻耳柏洛斯",
    category: "main_story",
    keys: [
      "刻耳柏洛斯",
      "喀戎",
      "科黛"
    ],
    name: "2.5.1刻耳柏洛斯/喀戎/科黛：多血条+break无敌/回避+击破后即死率大增",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: true,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell 主线关卡配置",
    notes: "2.5.1多血条+break无敌/回避+击破后即死率大增"
  },
  {
    id: "main_story:塔罗斯",
    category: "main_story",
    keys: [
      "塔罗斯",
      "欧罗巴"
    ],
    name: "2.5.2塔罗斯/欧罗巴：塔罗斯每回合回3000+5万战续，break后灼伤不可解；先塔罗斯",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell 主线关卡配置",
    notes: "2.5.2塔罗斯每回合回3000+5万战续，break后灼伤不可解；先塔罗斯"
  },
  {
    id: "main_story:妖精骑士兰斯洛特",
    category: "main_story",
    keys: [
      "妖精骑士兰斯洛特",
      "美露莘"
    ],
    name: "2.6妖精骑士兰斯洛特：每回合charge MAX+宝具威力UP，break1必中/break2无敌",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: true,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "每回合满充能+每回合+10格，break1必中/break2无敌；无御主强编，优先破条"
  },
  {
    id: "main_story:布里托玛特",
    category: "main_story",
    keys: [
      "布里托玛特",
      "卡利奥斯特罗",
      "玛丽Alter"
    ],
    name: "奏章II布里托玛特/卡利奥斯特罗+玛丽Alter：放宝具即结束；卡利不死则玛丽无限复活",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: true,
    status: "auto",
    source: "Mooncell 主线关卡配置",
    notes: "奏章II放宝具即结束；卡利不死则玛丽无限复活"
  },
  {
    id: "main_story:鲜花战争",
    category: "main_story",
    keys: [
      "鲜花战争"
    ],
    name: "2.7 15-6 鲜花战争·山之心脏特斯卡特利波卡：2血条，每回合3次无敌+攻UP，首条击破即结束",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "每回合结束刷新3次无敌+攻UP20%；首条击破后奥尔加玛丽结束战斗，需多段/宝具破条"
  },
  {
    id: "main_story:宇宙树",
    category: "main_story",
    keys: [
      "宇宙树"
    ],
    name: "2.7 19-2/19-3 宇宙树：烟雾镜多血条，每回合3次无敌，break充能/召小怪",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    avoid_aoe_when_adds: true,
    status: "partial",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "每回合3次无敌+充能+1；19-2第3条击破结束，19-3第4条后进天地支配；小怪死亡给boss break毅力，避免无谓AOE清怪"
  },
  {
    id: "main_story:第五太阳",
    category: "main_story",
    keys: [
      "第五太阳"
    ],
    name: "2.7 23节第五太阳：特斯卡特利波卡4血条+复活，复活后仅宝具可攻击",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "break1必中/break2无敌贯通/break3普攻90%耐性；首次退场复活并令我方仅可宝具攻击，需保留NP"
  },
  {
    id: "main_story:伊斯卡利",
    category: "main_story",
    keys: [
      "伊斯卡利"
    ],
    name: "2.7 19-1 伊斯卡利：第二血条起手，break2结束，受击回满+宝具锁NP",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "限定玛修首发2骑；break2即结束；受击回复100%HP(2回合)，宝具命中降50%受击NP率"
  },
  {
    id: "main_story:天使的遗物",
    category: "main_story",
    keys: [
      "天使的遗物"
    ],
    name: "2.7 19-4 天使的遗物：6只3血条，每回合3动，戴比特阶段强化+第6回合满充能",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "敌方数量等于出击数且多动；第1~5回合逐回合加无视防御/暴击/攻/宝威/无敌贯通，第6回合满充能+强解；速清并留保命"
  },
  {
    id: "main_story:ORT·希巴尔巴",
    category: "main_story",
    keys: [
      "ORT·希巴尔巴",
      "ORT・希巴尔巴",
      "ORT希巴尔巴",
      "希巴尔巴"
    ],
    name: "2.7 22-8 ORT·希巴尔巴：7血条，多动/强制即死/多阶段耐性",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "每回合4动；break追加Arts封印/无敌贯通/睡眠/强化解除；第6槽暴击强制即死，保留多骑"
  },
  {
    id: "main_story:人形ORT",
    category: "main_story",
    keys: [
      "人形ORT",
      "人形 ORT",
      "ORT 22-7"
    ],
    name: "2.7 22-7 人形ORT：300万单条，非ORT击杀触发50%毅力，宇宙线压缩最大HP",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "每回合多动并吸强化；非ORT效果击杀会50%毅力+公转银线，需二次爆发；第2~4回合NPC宝具支援"
  },
  {
    id: "main_story:空想树海决战",
    category: "main_story",
    keys: [
      "空想树海决战",
      "侵略型飞行生命体ORT"
    ],
    name: "2.7 空想树海决战/飞行ORT：7血条，第5回合解析强制解除强化并封印",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "7槽每槽120万(末两槽更高)；每槽追加耐性，第5回合解析强制解除强化+强化无效/技能封印；不可续关且DATA LOST跨场限制"
  },
  {
    id: "main_story:烟雾镜",
    category: "main_story",
    keys: [
      "烟雾镜"
    ],
    name: "2.7 烟雾镜通用：每回合结束3次无敌+攻UP，break后追加机制",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.7 关卡配置",
    notes: "通用兜底；具体节次以鲜花战争/宇宙树/第五太阳专条优先命中"
  },
  {
    id: "main_story:巴格斯特",
    category: "main_story",
    keys: [
      "巴格斯特",
      "妖精骑士高文",
      "散热大公"
    ],
    name: "2.6 24-1 巴格斯特：70%全耐性+首管不攻击，清女王军骑士即结束",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "首管带70%全耐性且不攻击；break后转狂阶并攻击；场上无女王军骑士时结束战斗，优先清骑士"
  },
  {
    id: "main_story:魔犬巴格斯特",
    category: "main_story",
    keys: [
      "魔犬巴格斯特",
      "兽之灾厄BARGHEST",
      "兽之灾厄 BARGHEST"
    ],
    name: "2.6 29-5 魔犬巴格斯特：3血条，魔力吞噬降50%属性，break强解+降即死耐性",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "开局魔力吞噬降全队50%HP/攻/防并宝具封印；玛修在场可免疫；break1强解+弱化/即死耐性下降"
  },
  {
    id: "main_story:女王摩根",
    category: "main_story",
    keys: [
      "女王摩根",
      "摩根"
    ],
    name: "2.6 24-4/24-6 女王摩根：3血条，break2攻击强解+每回合充能2/10",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "break1暴击+降攻/星；break2每回合充能+2(24-6为+10)、攻击强解、无敌贯通+10万毅力，速破"
  },
  {
    id: "main_story:伏提庚",
    category: "main_story",
    keys: [
      "伏提庚",
      "奈落之虫",
      "奥伯龙"
    ],
    name: "2.6 30-3 奈落之虫·奥伯龙：3血条，break1弱化特攻，break2满充能+无敌贯通+无视防御",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "5倍数回合睡眠+充能+1；break1攻击附带强化解除与弱化特攻；break2立即满充能+宝威增幅；优先速破"
  },
  {
    id: "main_story:祭神科尔努诺斯",
    category: "main_story",
    keys: [
      "祭神科尔努诺斯"
    ],
    name: "2.6 29-8 祭神科尔努诺斯：4血条，咒层提供耐性/攻击，受击解层回血",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "咒层≥8触发吸收/爆发；break2/3追加咒层与NP减；受击每次解1层但回血1万，需持续压制"
  },
  {
    id: "main_story:阿尔比恩的龙骸",
    category: "main_story",
    keys: [
      "阿尔比恩的龙骸"
    ],
    name: "2.6 29-2 阿尔比恩的龙骸：4血条，充能宝具扣Storm Border 25%耐久",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "fail_safe",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "龙气叠攻/宝威/减伤；宝具命中Storm Border扣25%耐久，耐久未识别，保守速攻"
  },
  {
    id: "main_story:兽之灾厄",
    category: "main_story",
    keys: [
      "兽之灾厄"
    ],
    name: "2.6 29-4 兽之灾厄：3血条，魔力吞噬降50%属性，玛修退场即败",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    protect_support: true,
    status: "partial",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "开局魔力吞噬降全队50%属性并宝具封印，玛修在场免疫且退场即败；break1强解+降即死耐性；优先护玛修并速破"
  },
  {
    id: "main_story:芭班·希",
    category: "main_story",
    keys: [
      "芭班·希"
    ],
    name: "2.6 芭班·希：从宽泛妖精骑士规则拆出的保守集火",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "保留原合并规则的保守集火；具体节次机制待补"
  },
  {
    id: "main_story:伍德沃斯",
    category: "main_story",
    keys: [
      "伍德沃斯"
    ],
    name: "2.6 伍德沃斯：从宽泛妖精骑士规则拆出的保守集火",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell Lostbelt No.6 关卡配置",
    notes: "保留原合并规则的保守集火；具体节次机制待补"
  }
];

// games/fgo/strategies/main_story/index.ts
var strategies = [...rules];
var main_story_default = strategies;

  var __api = module.exports && (module.exports.default || module.exports);
  var __list = Array.isArray(__api) ? __api : (__api && Array.isArray(__api.strategies) ? __api.strategies : null);
  if (!__list) throw new Error("strategy bundle must export default StrategyDef[]");
  var __bundles = globalThis.__fgoStrategyBundles || (globalThis.__fgoStrategyBundles = []);
  __bundles.push({ category: "main_story", strategies: __list });
})();
