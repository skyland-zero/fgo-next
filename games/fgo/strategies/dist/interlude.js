// Generated from games/fgo/strategies/interlude/index.ts by games/fgo/tools/build_strategies.ts. DO NOT EDIT.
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

// games/fgo/strategies/interlude/index.ts
var exports_interlude = {};
__export(exports_interlude, {
  default: () => interlude_default
});
module.exports = __toCommonJS(exports_interlude);

// games/fgo/strategies/interlude/rules.ts
var rules = [
  {
    id: "interlude:鬼之腕",
    category: "interlude",
    keys: [
      "鬼之腕",
      "鬼之右腕",
      "鬼之左腕",
      "茨木童子"
    ],
    name: "红阎魔幕间3/3：只清鬼之左右腕，无视无限战续的茨木童子",
    target_mode: "adds_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "红阎魔幕间3/3：只清鬼之左右腕，无视无限战续的茨木童子",
    formation: {
      servants: [
        "1100900",
        "901500",
        "1001400",
        "501500",
        "800100"
      ],
      equips: [
        "9401640",
        "9405320",
        "9405210",
        "9401970",
        "9400780"
      ]
    }
  },
  {
    id: "interlude:阎魔帐的秘密",
    category: "interlude",
    keys: [
      "阎魔帐的秘密",
      "阎魔帐"
    ],
    name: "红阎魔幕间2/3：三异职阶各10万血，按克制集火禁均摊（攻略：Arts/Brave链攒NP、回避留充能攻击）",
    target_mode: "multi_class_sweep",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: true,
    focus_danger_np: true,
    stage_overrides: [
      {
        stage: 3,
        target_mode: "adds_first",
        force_safe: true,
        no_wave_hold: true,
        detect_immortal_boss: true
      }
    ],
    status: "auto",
    source: "Mooncell",
    notes: "红阎魔幕间2/3：三异职阶各10万血，按克制集火；3/3鬼之腕由 stage_overrides 切换",
    formation: {
      servants: [
        "1100900",
        "901500",
        "1001400",
        "501500",
        "800100"
      ],
      equips: [
        "9401640",
        "9405320",
        "9405210",
        "9401970",
        "9400780"
      ]
    }
  },
  {
    id: "interlude:没有质量",
    category: "interlude",
    keys: [
      "没有质量",
      "存在之物"
    ],
    name: "齐格鲁德幕间：3节7回合限期破血条",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "齐格鲁德幕间：3节7回合限期破条",
    formation: {
      servants: [
        "2300900",
        "604200",
        "505300",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:阿耳戈船英雄",
    category: "interlude",
    keys: [
      "阿耳戈船英雄",
      "第三届阿耳戈",
      "第二、或是第三届"
    ],
    name: "伊阿宋幕间：多高危Boss集火速杀",
    target_mode: "multi_class_sweep",
    force_safe: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "伊阿宋幕间：多高危Boss集火速杀",
    formation: {
      servants: [
        "4000100",
        "604200",
        "2300900",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:王后〇〇",
    category: "interlude",
    keys: [
      "王后〇〇",
      "王后OO",
      "王后00",
      "王后的",
      "拉克什米"
    ],
    name: "拉克什米幕间：无御主单挑续航",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell",
    notes: "拉克什米幕间：无御主单挑续航",
    formation_skip: true
  },
  {
    id: "interlude:圣枪曰",
    category: "interlude",
    keys: [
      "圣枪曰",
      "骑士啊，不要迷茫",
      "不要迷茫"
    ],
    name: "珀西瓦尔幕间：无御主限编稳健防暴击",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "珀西瓦尔幕间：无御主限编稳健防暴击",
    formation_skip: true
  },
  {
    id: "interlude:邪龙小姐，宣泄压力",
    category: "interlude",
    keys: [
      "邪龙小姐，宣泄压力",
      "宣泄压力"
    ],
    name: "弗栗多幕间：玩家侧3次毅力叠NP，4~5回合速杀高文（敌无小怪/无不死）",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "弗栗多幕间：玩家侧3次毅力叠NP，4~5回合速杀高文（敌无小怪/无不死）",
    formation: {
      servants: [
        "2300900",
        "604200",
        "505300",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:畅所欲言虞美人",
    category: "interlude",
    keys: [
      "畅所欲言虞美人",
      "午后迦勒底"
    ],
    name: "虞美人幕间：强编奥特瑙斯/兰陵王耐久控充",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "虞美人幕间：强编奥特瑙斯/兰陵王耐久控充",
    formation_skip: true
  },
  {
    id: "interlude:少女狼",
    category: "interlude",
    keys: [
      "少女狼",
      "即便如此，少女狼"
    ],
    name: "加雷斯幕间：满充能破条速攻",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "加雷斯幕间：满充能破条速攻",
    formation: {
      servants: [
        "704100",
        "901400",
        "1101600",
        "1001400",
        "403400"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9400780"
      ]
    }
  },
  {
    id: "interlude:太公望，于异乡封神",
    category: "interlude",
    keys: [
      "太公望，于异乡封神",
      "于异乡封神"
    ],
    name: "太公望幕间：5回合自动胜，怪异无限战续（玩家编队不可带太公望）",
    target_mode: "stall_survive",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: true,
    status: "auto",
    source: "Mooncell",
    notes: "太公望幕间：5回合自动胜，怪异无限战续（玩家编队不可带太公望）",
    formation: {
      servants: [
        "2300900",
        "800100",
        "1001400",
        "505300",
        "604200"
      ],
      equips: [
        "9405210",
        "9405200",
        "9405190",
        "9401970",
        "9400780"
      ]
    }
  },
  {
    id: "interlude:人曰画龙",
    category: "interlude",
    keys: [
      "人曰画龙",
      "画龙理应不点睛"
    ],
    name: "兰陵王幕间：无御主战续耐久撑回合",
    target_mode: "stall_survive",
    force_safe: true,
    prefer_arts_charge: true,
    allow_support_np: true,
    detect_immortal_boss: true,
    status: "auto",
    source: "Mooncell",
    notes: "兰陵王幕间：无御主战续耐久撑回合",
    formation: {
      servants: [
        "2300900",
        "800100",
        "1001400",
        "505300",
        "604200"
      ],
      equips: [
        "9405210",
        "9405200",
        "9405190",
        "9401970",
        "9400780"
      ]
    }
  },
  {
    id: "interlude:由神创造",
    category: "interlude",
    keys: [
      "由神创造",
      "由人编织",
      "回归泥土"
    ],
    name: "恩奇都II幕间：敌方恩奇都首管41万血击破即结束（莫德雷德为限定助战；单挑用BAB Brave+魔力放出）",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell/Kamigame",
    notes: "恩奇都II幕间 1/3：限定NPC莫德雷德单挑，常驻攻UP+防DOWN，首管41万血击破结束；推荐BAB(Buster-Arts-Buster) Brave链，NP满后魔力放出+宝具BB。同名I/II及其他进行度按基础规则走；用开场敌方最大HP>=40万且单敌匹配1/3变体。",
    variants: [
      {
        min_enemy_hp: 400000,
        max_enemies: 1,
        name: "恩奇都II 1/3 单挑莫德雷德",
        target_mode: "rush_break",
        force_safe: true,
        prefer_arts_charge: false,
        no_wave_hold: true,
        card_combo: "202",
        sync_buff_with_np: true
      }
    ],
    formation_skip: true
  },
  {
    id: "interlude:于终有一天",
    category: "interlude",
    keys: [
      "于终有一天",
      "终有一天的天空"
    ],
    name: "魔神总司幕间：每回合自充至满，高压充能集火",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "魔神总司幕间：每回合自充至满，高压充能集火",
    formation: {
      servants: [
        "2300900",
        "604200",
        "505300",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:愿闻吾爱之名",
    category: "interlude",
    keys: [
      "愿闻吾爱之名",
      "在此，愿闻"
    ],
    name: "幕间强编首领速攻压制",
    target_mode: "focus_boss_first",
    force_safe: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "幕间强编首领速攻压制",
    formation_skip: true
  },
  {
    id: "interlude:奥德赛之梦",
    category: "interlude",
    keys: [
      "奥德赛之梦"
    ],
    name: "奥德修斯幕间：喀耳刻首回合满充能破条",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "奥德修斯幕间：喀耳刻首回合满充能破条",
    formation: {
      servants: [
        "2300900",
        "604200",
        "505300",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:绝望性的过去",
    category: "interlude",
    keys: [
      "绝望性的过去",
      "希望性的未来"
    ],
    name: "安娜塔西亚幕间：3节单挑续航",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell",
    notes: "安娜塔西亚幕间：3节单挑续航",
    formation_skip: true
  },
  {
    id: "interlude:大熊猫大作战",
    category: "interlude",
    keys: [
      "大熊猫大作战"
    ],
    name: "秦良玉幕间：高压暴击与异职防翻车",
    target_mode: "auto",
    force_safe: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "秦良玉幕间：高压暴击与异职防翻车",
    formation: {
      servants: [
        "4000100",
        "604200",
        "2300900",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:即便此身并无记忆",
    category: "interlude",
    keys: [
      "即便此身并无记忆",
      "此身并无记忆"
    ],
    name: "伊吹童子幕间：优先压制主目标破无敌贯通",
    target_mode: "focus_boss_first",
    force_safe: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "伊吹童子幕间：优先压制主目标破无敌贯通",
    formation: {
      servants: [
        "2300900",
        "604200",
        "505300",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:堕落常伴汝身",
    category: "interlude",
    keys: [
      "堕落常伴汝身",
      "常伴汝身侧"
    ],
    name: "迦摩幕间：强编前排蓝卡充能爆发",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell",
    notes: "迦摩幕间：强编前排蓝卡充能爆发",
    formation_skip: true
  },
  {
    id: "interlude:所谓挂念你",
    category: "interlude",
    keys: [
      "所谓挂念你"
    ],
    name: "曼迪卡尔多幕间：强编前排续航保护",
    target_mode: "auto",
    force_safe: true,
    no_wave_hold: true,
    allow_support_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "曼迪卡尔多幕间：强编前排续航保护",
    formation_skip: true
  },
  {
    id: "interlude:仰望白月",
    category: "interlude",
    keys: [
      "仰望白月"
    ],
    name: "水少纳言幕间：无御主限编充能续航",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell",
    notes: "水少纳言幕间：无御主限编充能续航",
    formation_skip: true
  },
  {
    id: "interlude:带感的我们",
    category: "interlude",
    keys: [
      "带感的我们",
      "超脱世俗的她们"
    ],
    name: "泳装清少纳言幕间：限编机制安全通关",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: true,
    status: "partial",
    source: "Mooncell",
    notes: "泳装清少纳言幕间：限编机制安全通关",
    formation_skip: true
  },
  {
    id: "interlude:夜访名家",
    category: "interlude",
    keys: [
      "夜访名家"
    ],
    name: "梵高幕间：哥伦布战续与加充能防翻车",
    target_mode: "auto",
    force_safe: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "梵高幕间：哥伦布战续与加充能防翻车",
    formation: {
      servants: [
        "2300900",
        "604200",
        "505300",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:伟大的亚历山大恐怖的伊凡",
    category: "interlude",
    keys: [
      "伟大的亚历山大恐怖的伊凡",
      "呜呼，伟大的亚历山大",
      "呜呼,伟大的亚历山大",
      "鸣呼,伟大的亚历山大",
      "恐怖的伊凡"
    ],
    name: "伊凡雷帝幕间：强化解除有效；先拆4本咒书解除60%特殊耐性/战续，再打读书达人",
    target_mode: "adds_first",
    force_safe: false,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    buff_remove_on_boss: true,
    name_priority: [
      "疾风",
      "雷电",
      "火焰",
      "冰雪"
    ],
    status: "partial",
    source: "Mooncell/Kamigame",
    notes: "4本咒书各约5万HP，每存活1本给读书达人+15%特殊耐性(共60%)；强化解除有效；风/雷书带1次战续(回复1.5万)，Boss每回合给无战续的书补战续；绿书(风/疾风)每回合回全体1万、雷书加伤害、红书灼伤、蓝书掉星，杀掉对应书停用技能；先对Boss用强化解除或按名字优先级(疾风→雷电→火焰→冰雪)清书；限定助战伊斯坎达尔。",
    formation: {
      servants: [
        "4000100",
        "604200",
        "2300900",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:致不灭之物",
    category: "interlude",
    keys: [
      "致不灭之物",
      "君士坦丁堡的亡灵"
    ],
    name: "君士坦丁十一世幕间：两管血Boss(232138/241066)，rush_break留NP；破条扣50%NP，带君士坦丁十一世触发专属强化",
    target_mode: "rush_break",
    force_safe: false,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: true,
    detect_immortal_boss: false,
    focus_danger_np: false,
    status: "partial",
    source: "Mooncell/Kamigame",
    notes: "1/3选渡边纲助战并放前排(双数回合即死敌方单体)；2/3首选项悄悄隐匿潜入敌人更少；3/3亡灵开战降攻30%/3T、破条扣我方全体50%NP+自身降防20%，君士坦丁十一世在场会触发解弱化+每回合25%NP+减伤1200；旧代码无规则时误套通用fail_safe被保守拖输。",
    formation: {
      servants: [
        "2300900",
        "604200",
        "505300",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:鬼灯之朱夏",
    category: "interlude",
    keys: [
      "鬼灯之朱夏"
    ],
    name: "宇津见绘里世幕间：限编机制续航",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell",
    notes: "宇津见绘里世幕间：限编机制续航",
    formation_skip: true
  },
  {
    id: "interlude:间隙中窥见",
    category: "interlude",
    keys: [
      "间隙中窥见",
      "过去之碎片"
    ],
    name: "凯妮斯幕间：前半阿周那高压宝具，后半宙斯三部件轮转+限定御主礼装ARES",
    target_mode: "auto",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell/Kamigame",
    notes: "1/2 阿周那Alter三管血315483/325169/360453；开场充能+3，一破攻/暴击UP，二破宝具威力UP+充能+3，最坏T2放全体宝具，优先无敌/回避/魅惑/眩晕/宝具封印。2/2 宙斯三部件(宙斯92380/97814/108682、乌拉诺斯28326、盖亚31308)仅高亮部件可选中；推荐乌拉诺斯→盖亚→宙斯，ARES技能可切换部件；开场最大HP<=15万时切ares礼装表并启用其技能。",
    variants: [
      {
        max_enemy_hp: 150000,
        name: "凯妮斯2/2 宙斯三部件/ARES",
        target_mode: "auto",
        force_safe: true,
        prefer_arts_charge: false,
        no_wave_hold: true,
        limited_mystic_code: "ares",
        disable_master_skills: false
      }
    ],
    formation: {
      servants: [
        "4000100",
        "604200",
        "2300900",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:拜启，祖先",
    category: "interlude",
    keys: [
      "拜启，祖先",
      "拜启祖先"
    ],
    name: "太岁幕间：限编高压攻防节奏",
    target_mode: "auto",
    force_safe: true,
    no_wave_hold: true,
    status: "partial",
    source: "Mooncell",
    notes: "太岁幕间：限编高压攻防节奏",
    formation_skip: true
  },
  {
    id: "interlude:新月之下",
    category: "interlude",
    keys: [
      "新月之下"
    ],
    name: "特斯卡特利波卡幕间：限编机制集火",
    target_mode: "auto",
    force_safe: true,
    no_wave_hold: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "特斯卡特利波卡幕间：限编机制集火",
    formation_skip: true
  },
  {
    id: "interlude:无限复活",
    category: "interlude",
    keys: [
      "无限复活"
    ],
    name: "安哥拉曼纽幕间：击败其壳(卫宫)三段血即结束，99残骸非通关条件",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: true,
    status: "auto",
    source: "Mooncell",
    notes: "安哥拉曼纽幕间：击败其壳(卫宫)三段血即结束，99残骸非通关条件",
    formation: {
      servants: [
        "2300900",
        "604200",
        "505300",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:静かなる時を求めて",
    category: "interlude",
    keys: [
      "静かなる時を求めて",
      "追求静谧之时",
      "新宿的Archer"
    ],
    name: "莫里亚蒂幕间1/3：魔本404,939HP，3回合后结束，敌无限战续(回复1万不可解)",
    target_mode: "stall_survive",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: true,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell",
    notes: "莫里亚蒂幕间1/3：魔本404,939HP，3回合后结束，敌无限战续(回复1万不可解)",
    formation: {
      servants: [
        "2300900",
        "800100",
        "1001400",
        "505300",
        "604200"
      ],
      equips: [
        "9405210",
        "9405200",
        "9405190",
        "9401970",
        "9400780"
      ]
    }
  },
  {
    id: "interlude:烹饪·尼基季奇",
    category: "interlude",
    keys: [
      "烹饪·尼基季奇",
      "尼基季奇"
    ],
    name: "尼基季奇幕间：1号位固定，break后敌方全体眩晕1回合+解1强化，4/4开场防御UP",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: true,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell",
    notes: "1号位固定；break后敌方全体眩晕1回合+解1强化，4/4开场防御UP",
    formation_skip: true
  },
  {
    id: "interlude:加拉泰亚",
    category: "interlude",
    keys: [
      "加拉泰亚"
    ],
    name: "加拉泰亚幕间1：玩家侧可重叠毅力(全回复)且毅力发动NP+攻UP，勿标敌方不死",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    status: "auto",
    source: "Mooncell",
    notes: "玩家侧可重叠毅力(全回复)且毅力发动NP+攻UP，勿标敌方不死",
    formation: {
      servants: [
        "2300900",
        "604200",
        "505300",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  },
  {
    id: "interlude:帕里斯",
    category: "interlude",
    keys: [
      "帕里斯"
    ],
    name: "帕里斯幕间1：通关条件是触发敌方战续（ガッツ発動），优先打疑似无限战续目标直到触发",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: false,
    allow_support_np: false,
    detect_immortal_boss: true,
    focus_danger_np: false,
    avoid_aoe_when_adds: false,
    focus_immortal_for_guts: true,
    status: "auto",
    source: "Mooncell",
    notes: "通关条件是触发敌方战续，优先打疑似无限战续目标直到触发",
    formation: {
      servants: [
        "2300900",
        "604200",
        "505300",
        "1001400",
        "800100"
      ],
      equips: [
        "9401640",
        "9401970",
        "9405320",
        "9405210",
        "9403990"
      ]
    }
  }
];

// games/fgo/strategies/interlude/index.ts
var strategies = [...rules];
var interlude_default = strategies;

  var __api = module.exports && (module.exports.default || module.exports);
  var __list = Array.isArray(__api) ? __api : (__api && Array.isArray(__api.strategies) ? __api.strategies : null);
  if (!__list) throw new Error("strategy bundle must export default StrategyDef[]");
  var __bundles = globalThis.__fgoStrategyBundles || (globalThis.__fgoStrategyBundles = []);
  __bundles.push({ category: "interlude", strategies: __list });
})();
