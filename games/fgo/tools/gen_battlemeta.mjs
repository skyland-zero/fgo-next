#!/usr/bin/env node
// 结构化战斗元数据生成器（M1 数据层）
//
// 数据来源（只读，只提取数据不拷贝代码）：
//   - MaaFgo agent/battle_editor/data/catalog.json（AGPL-3.0）
//   - MaaFgo agent/custom/mystic_code_data.json（AGPL-3.0）
//
// 产出（UTF-8 TSV，首行表头）：
//   - games/fgo/tables/battlemeta.tsv   每行一个从者（按 collectionNo 升序，collectionNo<=0 跳过）
//   - games/fgo/tables/mysticcode.tsv   每行一个御主礼装（按 id 升序，28 套）
//
// 技能 tags 位映射（u32，十进制输出，与 games/fgo/core/battlemeta.zig SkillBits 完全一致）：
//   bit0   1       atk_up             upAtk / 对敌 downDefence / 特攻(upDamage 等)
//   bit1   2       card_up            upCommandall / upCommandatk / 对敌 downDefencecommandall
//   bit2   4       np_dmg             upNpdamage
//   bit3   8       crit_up            upCriticaldamage / upStarweight / upCriticalpoint
//   bit4   16      np_charge          gainNp（charge_np 取己方/自身 gainNp 的最高 skill_level 末值四舍五入）
//   bit5   32      np_gain            upNp / regainNp / upDropnp（NP 获得/每回合获得类）
//   bit6   64      star               gainStar / regainStar / upCriticalpoint
//   bit7   128     survive            invincible/avoidance/upDefence/upHate/avoidState/upToleranceSubstate/
//                                      subSelfdamage/addMaxhp/guts/弱化无效/对肃正防御/目标集中/pierceDefence 等
//   bit8   256     heal               gainHp / regainHp
//   bit9   512     control            对敌 delayNpturn/donotAct/donotNoble/donotSkill/instantDeath 等控制或 detail 控制词
//   bit10  1024    team_ally          效果 target 为 ptAll/ptOne/ptOther/party（含 ptOneOther）或 targets 含这些
//   bit11  2048    short_1t           有 turns 的 effect 最大 turns==1，无结构化 turns 时 detail 明确 1 回合且无 2+ 回合
//   bit12  4096    pierce_invincible   pierceInvincible / pierceSpecialInvincible / 无敌贯通 / 对肃正防御贯通
//   bit13  8192    ignore_defence      pierceDefence / 无视防御
//   bit14  16384   cleanse            解除弱化 / 弱化状态解除 / 精神异常解除 / 对己方 subState 等
//   bit15  32768   enemy_charge_down   delayNpturn（对敌）/ detail 充能减少
//   bit16  65536   debuff             对敌任意 down* / 控制 / 即死 / 灼烧/毒/诅咒/魅惑/封印等
//   bit17  131072  sure_hit           breakAvoidance（必中）/ detail 必中
//   bit18  262144  enemy_buff_remove  对敌强化解除：detail 敌方上下文的“解除强化状态/解除...强化”
//
// 宝具 np_flags 位掩码：
//   bit0 1 = 有伤害宝具（damageNp / damageNpPierce / damageNpIndividual 或 detail 明确攻击）
//   bit1 2 = 含对己方增益效果（self/ally target 的正向 buff，或 detail 明显带己方/自身增益）
//   bit2 4 = 含对敌方减益/控制（enemy target 的 down*/控制/即死/持续伤害，或 detail 明确敌方 debuff）
//
// 技能选项分类码（opt_kinds，分号分隔；无菜单填 -）：
//   1=Arts/技/蓝  2=Buster/力/红  3=Quick/迅/绿  4=crit/暴击  5=np_dmg/宝具威力
//   6=全体宝具  7=单体宝具  8=毅力/HP/回复  9=无/不赋予/不消耗  0=其他
//
// 用法：node games/fgo/tools/gen_battlemeta.mjs

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..');

const CATALOG_PATH = process.env.AUTOMATION_CATALOG || 'D:\\Coding\\fgo-refs\\MaaFgo\\agent\\battle_editor\\data\\catalog.json';
const MC_DATA_PATH = process.env.AUTOMATION_MC_DATA || 'D:\\Coding\\fgo-refs\\MaaFgo\\agent\\custom\\mystic_code_data.json';
const SERVANTLIST_PATH = path.join(REPO_ROOT, 'tables', 'servantlist.tsv');
const OUT_BATTLEMETA = path.join(REPO_ROOT, 'tables', 'battlemeta.tsv');
const OUT_MYSTICCODE = path.join(REPO_ROOT, 'tables', 'mysticcode.tsv');

const BITS = {
  atk_up: 1 << 0,
  card_up: 1 << 1,
  np_dmg: 1 << 2,
  crit_up: 1 << 3,
  np_charge: 1 << 4,
  np_gain: 1 << 5,
  star: 1 << 6,
  survive: 1 << 7,
  heal: 1 << 8,
  control: 1 << 9,
  team_ally: 1 << 10,
  short_1t: 1 << 11,
  pierce_invincible: 1 << 12,
  ignore_defence: 1 << 13,
  cleanse: 1 << 14,
  enemy_charge_down: 1 << 15,
  debuff: 1 << 16,
  sure_hit: 1 << 17,
  enemy_buff_remove: 1 << 18,
};

const NP_FLAG = { damage: 1, ally_buff: 2, enemy_debuff: 4 };

const TEAM_TARGETS = new Set(['ptAll', 'ptOne', 'ptOther', 'party', 'ptOneOther']);
const ALLY_TARGETS = new Set(['self', 'ptAll', 'ptOne', 'ptOther', 'party', 'ptOneOther', 'ptFull']);

const SKILL_HEADER = [
  'id', 'atk', 'np_type', 'np_color', 'np_mult1', 'np_mult5', 'np_flags',
  's1_tags', 's1_charge', 's1_cd', 's1_target', 's1_opt_count', 's1_opt_kinds', 's1_turns', 's1_min_np',
  's2_tags', 's2_charge', 's2_cd', 's2_target', 's2_opt_count', 's2_opt_kinds', 's2_turns', 's2_min_np',
  's3_tags', 's3_charge', 's3_cd', 's3_target', 's3_opt_count', 's3_opt_kinds', 's3_turns', 's3_min_np',
];

const MC_HEADER = [
  'id', 'name', 'order_change', 'male_icon', 'female_icon',
  's1_tags', 's1_charge', 's1_cd', 's1_target',
  's2_tags', 's2_charge', 's2_cd', 's2_target',
  's3_tags', 's3_charge', 's3_cd', 's3_target',
];

function cleanField(s) {
  return String(s ?? '').replace(/[\t\r\n]+/g, ' ').trim();
}

function splitDetailClauses(detail) {
  return String(detail ?? '')
    .split(/[＆＋\n]/)
    .map((s) => s.trim())
    .filter((s) => s.length > 0);
}

// 逐分句跟踪"敌方 / 己方"上下文，避免把自身负面效果（【负面效果】、自身防御力降低）
// 当成对敌 debuff；敌方分句后省略主语的后续分句沿用敌方上下文。
function detailEnemyContextMatch(detail, re) {
  let ctx = 'neutral';
  for (const c of splitDetailClauses(detail)) {
    const hasEnemy = /敌方|敵/.test(c);
    const hasAlly = /自身|己方|我方|味方|除自身|【负面效果】|【デメリット】/.test(c);
    if (hasEnemy) ctx = 'enemy';
    else if (hasAlly) ctx = 'ally';
    if (ctx === 'enemy' && re.test(c)) return true;
  }
  return false;
}

function isEnemyTarget(t) {
  const s = String(t ?? '');
  return s === 'enemy' || s === 'enemyAll' || /^enemy/i.test(s) || /敌/.test(s);
}

function numericLast(v) {
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  if (Array.isArray(v)) {
    for (let i = v.length - 1; i >= 0; i--) {
      if (typeof v[i] === 'number' && Number.isFinite(v[i])) return v[i];
    }
    return null;
  }
  if (v && typeof v === 'object') {
    if (Array.isArray(v.skill_level) && v.skill_level.length) return numericLast(v.skill_level);
    if (typeof v.number === 'number' && Number.isFinite(v.number)) return v.number;
    if (Array.isArray(v.np_level) && v.np_level.length) return numericLast(v.np_level);
  }
  return null;
}

function classifyOption(opt) {
  const raw = typeof opt === 'string' ? opt : String(opt?.name ?? opt?.title ?? '');
  const name = raw.trim();
  if (!name) return 0;
  // 9 = 无/不赋予/不消耗
  if (/不付与|不赋予|付与しない|不消耗|入れ替えない|^不|^无|^無|^なし/.test(name)) return 9;
  // 4 = crit
  if (/暴击|暴撃|クリティカル|crit/i.test(name)) return 4;
  // 5 = np_dmg
  if (/宝具威力|宝具伤害|宝具强化|np_dmg/i.test(name)) return 5;
  // 6 = 全体宝具
  if (/全体宝具|全体攻击|全体类型|全体化/.test(name)) return 6;
  // 7 = 单体宝具
  if (/单体宝具|单体攻击|单体类型|单体化/.test(name)) return 7;
  // 8 = 毅力/HP/回复
  if (/毅力|ガッツ|guts|HP|回复|回復|生命/i.test(name)) return 8;
  // 1 = Arts/技/蓝
  if (/Arts|アーツ|技|蓝|藍/i.test(name)) return 1;
  // 3 = Quick/迅/绿
  if (/Quick|クイック|迅|绿|緑/i.test(name)) return 3;
  // 2 = Buster/力/红（避免把"威力提升〔天之力〕"的"力提升"误判成 Buster）
  if (/Buster|バスター|力指令|力攻击|力强化|(?:^|[(（〔\s])力提升(?:$|[(（〔\s）)])|^力提升$|红|紅/i.test(name)) return 2;
  return 0;
}

// 从 detail 中提取充能描述所在分句，避免"大量暴击星"等词干扰幅度判断
function detailNpChargeClause(detail) {
  const clauses = detail.split(/[＆＋\n]/);
  for (const c of clauses) {
    if (/宝具值[^。]*?(?:增加|上升|提升)|NP[^。]*?増や/.test(c)) return c;
  }
  return '';
}

function inferChargeFromDetail(detail) {
  const clause = detailNpChargeClause(detail);
  if (/小幅|略微|少し|少量|些许/.test(clause)) return 10;
  if (/大幅|大量|すごく|ものすごく|超大幅|极大/.test(clause)) return 50;
  return 20;
}

function analyzeSkill(variant) {
  const v = variant || {};
  const detail = String(v.detail ?? '');

  // cd：coolDown 最后一值，缺省 6
  let cd = 6;
  if (Array.isArray(v.coolDown) && v.coolDown.length > 0) {
    const last = Number(v.coolDown[v.coolDown.length - 1]);
    if (Number.isFinite(last)) cd = Math.round(last);
  }

  // target：interaction.kind ally=1/enemy=2/option=3/其余=0；interaction 缺失时 target=ally 判 1
  let targetKind = 0;
  const interaction = v.interaction && typeof v.interaction === 'object' ? v.interaction : null;
  if (interaction && interaction.kind) {
    switch (interaction.kind) {
      case 'ally': targetKind = 1; break;
      case 'enemy': targetKind = 2; break;
      case 'option': targetKind = 3; break;
      default: targetKind = 0; break;
    }
  } else if (v.target === 'ally') {
    targetKind = 1;
  }

  // 选项菜单
  const opts = interaction && Array.isArray(interaction.options) ? interaction.options : [];
  const optCount = opts.length;
  const optKinds = optCount > 0 ? opts.map(classifyOption).join(';') : '-';

  const effects = Array.isArray(v.effects) ? v.effects : [];
  let tags = 0;
  const add = (mask) => { tags |= mask; };
  let chargeVal = 0;
  const positiveTurns = [];

  if (Array.isArray(v.targets)) {
    for (const t of v.targets) {
      if (TEAM_TARGETS.has(String(t))) add(BITS.team_ally);
    }
  }

  for (const e of effects) {
    if (!e) continue;
    const type = String(e.type ?? '');
    const orig = String(e.original_type ?? '');
    const target = String(e.target ?? '');
    const enemy = isEnemyTarget(target);
    const allyTeam = TEAM_TARGETS.has(target);
    if (allyTeam) add(BITS.team_ally);

    const turns = Number(e.turns);
    if (Number.isFinite(turns) && turns > 0) positiveTurns.push(turns);

    switch (type) {
      case 'upAtk':
        add(BITS.atk_up);
        break;
      case 'downDefence':
        if (enemy) add(BITS.atk_up);
        if (enemy) add(BITS.debuff);
        break;
      case 'upDamage':
      case 'upDamageIndividuality':
      case 'upDamageIndividualityActiveonly':
        add(BITS.atk_up); // 特攻类增伤
        break;
      case 'upCommandall':
      case 'upCommandatk':
        add(BITS.card_up);
        break;
      case 'downDefencecommandall':
        add(BITS.card_up);
        if (enemy) add(BITS.debuff);
        break;
      case 'upNpdamage':
        add(BITS.np_dmg);
        break;
      case 'upCriticaldamage':
      case 'upStarweight':
        add(BITS.crit_up);
        break;
      case 'upCriticalpoint':
        add(BITS.crit_up | BITS.star);
        break;
      case 'gainNp': {
        add(BITS.np_charge);
        if (!enemy) {
          const val = numericLast(e.value);
          if (val !== null) chargeVal = Math.max(chargeVal, Math.round(val));
        }
        break;
      }
      case 'upNp':
      case 'regainNp':
      case 'upDropnp':
        add(BITS.np_gain);
        break;
      case 'gainStar':
      case 'regainStar':
        add(BITS.star);
        break;
      case 'invincible':
      case 'avoidance':
      case 'upDefence':
      case 'upHate':
      case 'avoidState':
      case 'upToleranceSubstate':
      case 'subSelfdamage':
      case 'addMaxhp':
        add(BITS.survive);
        break;
      case 'upTolerance':
        if (!enemy) add(BITS.survive);
        break;
      case 'downCriticalRateDamageTaken':
        if (!enemy) add(BITS.survive);
        break;
      case 'pierceDefence':
        add(BITS.ignore_defence | BITS.survive);
        break;
      case 'pierceInvincible':
        add(BITS.pierce_invincible);
        break;
      case 'breakAvoidance':
        add(BITS.sure_hit);
        break;
      case 'gainHp':
      case 'regainHp':
        add(BITS.heal);
        break;
      case 'delayNpturn':
        add(BITS.control);
        if (enemy) {
          add(BITS.enemy_charge_down);
          add(BITS.debuff);
        }
        break;
      case 'donotAct':
      case 'donotNoble':
      case 'donotSkill':
      case 'instantDeath':
        if (enemy) {
          add(BITS.control);
          add(BITS.debuff);
        }
        break;
      case 'reduceHp':
        if (enemy) add(BITS.debuff);
        break;
      case 'subState':
        if (!enemy && Array.isArray(e.function_traits) && e.function_traits.includes('buffNegativeEffect')) add(BITS.cleanse);
        break;
      default:
        break;
    }

    if (enemy && type.startsWith('down')) add(BITS.debuff);

    if (orig) {
      const o = orig.toLowerCase();
      if (/pierceinvincible/.test(o) || /piercespecialinvincible/.test(o)) add(BITS.pierce_invincible);
      if (/piercedefence/.test(o)) add(BITS.ignore_defence | BITS.survive);
      if (/breakavoidance/.test(o) || /surehit/.test(o)) add(BITS.sure_hit);
      if (/guts/.test(o)) add(BITS.survive);
      if (/(?:^|\/)specialinvincible/.test(o)) add(BITS.survive);
      if (/substate/.test(o) && !enemy && Array.isArray(e.function_traits) && e.function_traits.includes('buffNegativeEffect')) add(BITS.cleanse);
      if (/upcommandall/.test(o)) add(BITS.card_up);
      if (/upnpdamage/.test(o)) add(BITS.np_dmg);
      if (/upcriticaldamage/.test(o)) add(BITS.crit_up);
      if (/upatk/.test(o)) add(BITS.atk_up);
    }
  }

  // ---------- detail 兜底（覆盖无结构化 effects 的旧/新从者与礼装） ----------
  const hasEnemyWord = /敌方|敵/.test(detail);
  const clauses = splitDetailClauses(detail);

  // atk_up：攻击力提升（己方/自身）或对敌防御力降低 / 特攻
  if (/(?:攻击力|攻撃力)[^，。＆＋\n]{0,8}?(?:提升|アップ|上升)/.test(detail)) add(BITS.atk_up);
  if (hasEnemyWord && /防御力[^，。＆＋\n]{0,8}?(?:降低|下降|ダウン)/.test(detail)) add(BITS.atk_up);
  if (/特攻/.test(detail)) add(BITS.atk_up);

  // card_up：指令卡性能提升 / 敌方指令卡耐性降低
  const cardResistDownRe = /(?:指令卡|技攻击|力攻击|迅攻击|カード|Arts|Buster|Quick)[^。＆＋\n]{0,6}?耐性[^。＆＋\n]{0,8}?(?:降低|下降|ダウン)/;
  if (/(?:指令卡|技指令卡|力指令卡|迅指令卡|カード|Arts|Buster|Quick)[^。＆＋\n]{0,12}?性能[^。＆＋\n]{0,8}?(?:提升|アップ|上升)|(?:指令卡|カード)性能(?:提升|アップ)/.test(detail)) {
    add(BITS.card_up);
  }
  if (cardResistDownRe.test(detail)) add(BITS.card_up);

  // np_dmg / crit_up / star / heal / np_charge / np_gain 的常规句式
  if (/宝具威力[^。＆＋\n]{0,10}?(?:提升|アップ|上升)|宝具伤害[^。＆＋\n]{0,8}?提升/.test(detail)) add(BITS.np_dmg);
  if (/暴击威力[^。＆＋\n]{0,10}?(?:提升|アップ|上升)|クリティカル威力[^。＆＋\n]{0,10}?アップ/.test(detail)) add(BITS.crit_up);
  if (/(?:暴击星|スター)集中度[^。＆＋\n]{0,10}?(?:提升|アップ|上升)/.test(detail)) add(BITS.crit_up);
  if (/(?:暴击星掉落率|スター発生率)[^。＆＋\n]{0,10}?(?:提升|アップ|上升)/.test(detail)) add(BITS.crit_up | BITS.star);
  const starRe = /获得[^。＆＋\n】]{0,12}?暴击星|暴击星[^。＆＋\n]{0,2}?(?:获得|獲得)|每回合[^。＆＋\n]{0,12}?暴击星|(?:暴击星掉落率|スター発生率)[^。＆＋\n]{0,10}?(?:提升|アップ|上升)|スター[^。＆＋\n]{0,8}?(?:獲得|発生)/;
  if (starRe.test(detail)) add(BITS.star);
  if (/生命值[^，。＆＋\n]{0,8}?(?:回复|回復)(?!量)|HP[^，。＆＋\n]{0,8}?(?:回復|回复)|回复[^，。＆＋\n]{0,6}?生命值|回復[^，。＆＋\n]{0,6}?生命值/.test(detail)) {
    add(BITS.heal);
  }
  if (/宝具值[^，。＆＋\n]{0,10}?(?:增加|上升)|NPを[^，。＆＋\n]{0,10}?増や/.test(detail)) {
    add(BITS.np_charge);
    if (chargeVal === 0) chargeVal = inferChargeFromDetail(detail);
  }
  if (/宝具值获得量[^。＆＋\n]{0,10}?(?:提升|アップ|上升)|宝具值获得量(?:提升|アップ)|NP獲得量[^。＆＋\n]{0,10}?アップ|毎ターン[^。＆＋\n]{0,8}?NP|宝具值回充|NPをリチャージ/.test(detail)) {
    add(BITS.np_gain);
  }

  // 复合句式（如"暴击威力与宝具值获得量与弱化耐性与生命值回复量提升"）：按分句整体判断
  for (const c of clauses) {
    const isUp = /(?:提升|アップ|上升)/.test(c);
    if (isUp && /攻击力|攻撃力/.test(c)) add(BITS.atk_up);
    if (isUp && /(?:指令卡|カード|Arts|Buster|Quick|Extra)[^。＆＋\n]{0,12}?性能/.test(c)) add(BITS.card_up);
    if (isUp && /宝具威力/.test(c)) add(BITS.np_dmg);
    if (isUp && /暴击威力|クリティカル威力|集中度/.test(c)) add(BITS.crit_up);
    if (isUp && /暴击星掉落率|スター発生率/.test(c)) add(BITS.crit_up | BITS.star);
    if (/(?:生命值|HP)/.test(c) && /(?:回复|回復)(?!量)/.test(c)) add(BITS.heal);
    if (/(?:宝具值|NP)/.test(c) && /(?:增加|提升|上升|増や)/.test(c) && !/获得量|回充|每回合|毎ターン/.test(c)) {
      add(BITS.np_charge);
      if (chargeVal === 0) chargeVal = inferChargeFromDetail(detail);
    }
    if (/(?:宝具值|NP)/.test(c) && /(?:宝具值获得量|NP獲得量|NP获得量|宝具值回充|每回合|毎ターン)/.test(c) && /(?:提升|アップ|增加|増え|回复|回復|获得|獲得|回充)/.test(c)) {
      add(BITS.np_gain);
    }
    if (starRe.test(c)) add(BITS.star);
  }

  // survive（过滤"对回避或无敌状态敌人"这类描述）
  const surviveText = detail
    .replace(/无法贯通回避|貫通回避/g, '')
    .replace(/对[^，。＆＋\n]{0,20}?敌人/g, '')
    .replace(/解除[^，。＆＋\n]{0,12}?敌方[^，。＆＋\n]{0,12}?(?:回避|无敌)状态/g, '');
  if (/无敌(?!贯通|穿透|无效)|無敵(?!貫通)|回避|ガッツ|毅力|防御力[^，。＆＋\n]{0,8}?(?:提升|アップ|上升)|目标集中|目標集中|ターゲット集中|对肃正防御(?!贯通)|対粛正防御(?!貫通)|特殊耐性|弱化无效|弱体無効|魅惑无效|魅了無効|即死无效|即死無効|精神异常无效|精神异常耐性|精神異常耐性|强化解除耐性|強化解除耐性|(?:被伤害减免|伤害减免)(?!贯通|貫通)|ダメージ軽減|最大生命值[^，。＆＋\n]{0,8}?(?:提升|アップ|増加|增加)|最大HP[^。＆＋\n]{0,8}?(?:アップ|提升|増加|增加)|毒[^。＆＋\n]{0,8}?無効|呪い[^。＆＋\n]{0,8}?無効|やけど[^。＆＋\n]{0,8}?無効|ガード/.test(surviveText)) {
    add(BITS.survive);
  }

  // control / enemy_charge_down / debuff 词表（用分句上下文，排除自身负面效果）
  const chargeDownRe = /充能量?[^。＆＋\n]{0,8}?(?:减少|降低|下降|减)|(?:减少|降低|削减)[^。＆＋\n]{0,12}?充能量?|チャージを[^。＆＋\n]{0,10}?減ら|チャージを[^。＆＋\n]{0,10}?ダウン|チャージダウン/;
  const controlRe = /充能量?[^。＆＋\n]{0,8}?(?:减少|降低|下降|减)|(?:减少|降低|削减)[^。＆＋\n]{0,12}?充能量?|チャージを[^。＆＋\n]{0,10}?減ら|チャージを[^。＆＋\n]{0,10}?ダウン|チャージダウン|封印|眩晕|晕眩|スタン|魅惑|魅了|束缚|拘束|即死|睡眠|恐怖|混乱|猪化|无法行动|行动不能|行动不可|无法使用技能/;
  const debuffRe = /(?:防御力|攻击力|暴击率|宝具威力|攻击耐性|弱化(?:状态)?耐性|精神弱化耐性|(?:指令卡|カード|技攻击|力攻击|迅攻击))[^，。＆＋\n]{0,8}?(?:降低|下降|ダウン)|暴击星集中度[^，。＆＋\n]{0,8}?(?:降低|下降|ダウン)|(?:强化成功率|被强化成功率)[^，。＆＋\n]{0,8}?(?:降低|下降)|(?:生命值|HP)[^，。＆＋\n]{0,6}?(?:回复|回復)量[^，。＆＋\n]{0,6}?(?:降低|下降|ダウン)|クリティカル発生率[^，。＆＋\n]{0,8}?ダウン|弱体耐性[^，。＆＋\n]{0,8}?ダウン|攻撃耐性[^，。＆＋\n]{0,8}?ダウン|ダウン|充能量?[^。＆＋\n]{0,8}?(?:减少|降低|下降|减)|(?:减少|降低|削减)[^。＆＋\n]{0,12}?充能量?|チャージを[^。＆＋\n]{0,10}?減ら|チャージを[^。＆＋\n]{0,10}?ダウン|チャージダウン|技能封印|宝具封印|封印状态|晕眩|眩晕|魅惑|魅了|即死(?:效果|状态)?|诅咒|呪い|灼伤|やけど|毒状态|毒状態|付与[^，。＆＋\n]{0,8}?毒|睡眠|恐怖|混乱|猪化|强化无效|无法行动|行动不能|无法使用技能|束缚|拘束|スタン/;

  if (detailEnemyContextMatch(detail, controlRe)) add(BITS.control);
  if (detailEnemyContextMatch(detail, chargeDownRe)) add(BITS.enemy_charge_down);
  if (detailEnemyContextMatch(detail, debuffRe)) add(BITS.debuff);

  // short_1t
  if (positiveTurns.length > 0) {
    if (Math.max(...positiveTurns) === 1) add(BITS.short_1t);
  } else {
    const hasOne = /[(（][^)）]*?(?<!\d)1\s*(?:回合|ターン)/.test(detail);
    const hasMany = /[(（][^)）]*?(?:[2-9]|\d{2,})\s*(?:回合|ターン)/.test(detail);
    if (hasOne && !hasMany) add(BITS.short_1t);
  }

  // enemy_buff_remove：对敌强化解除（排除己方“解除自身强化”和“强化解除耐性”）
  const enemyBuffRemoveRe = /解除[^，。＆＋\n]{0,24}?强化(?:状态|状態)?(?!耐性)|(?:强化|強化)(?:状态|状態)?[^，。＆＋\n]{0,4}?解除(?!耐性)/;
  const enemyTargetSkill = targetKind === 2 || isEnemyTarget(v.target);
  if (detailEnemyContextMatch(detail, enemyBuffRemoveRe) ||
      (enemyTargetSkill && enemyBuffRemoveRe.test(detail) && !/自身|己方|我方|味方/.test(detail))) {
    add(BITS.enemy_buff_remove);
  }

  // pierce_invincible / ignore_defence / sure_hit
  if (/无敌贯通|無敵貫通|无敌穿透|对肃正防御贯通|対粛正防御貫通|肃正防御贯通/.test(detail)) add(BITS.pierce_invincible);
  if (/无视防御|無視防御|无视防御力|防御力无视/.test(detail)) add(BITS.ignore_defence);
  if (/必中/.test(detail)) add(BITS.sure_hit);

  // cleanse（按分句匹配，避免跨分句误判）
  const cleanseRe = /解除[^，。＆＋\n]{0,10}?弱化|弱化[^，。＆＋\n]{0,6}?解除|弱体(?:状態)?を(?:1つ|すべて|全て)?解除|弱体(?:状態)?解除|精神异常[^，。＆＋\n]{0,6}?解除|精神異常[^，。＆＋\n]{0,6}?解除|解除[^，。＆＋\n]{0,16}?(?:毒|诅咒|灼伤|无法行动|封印|精神异常|精神異常|弱化|弱体)[^，。＆＋\n]{0,12}?状态/;
  if (clauses.some((c) => cleanseRe.test(c))) add(BITS.cleanse);

  return {
    tags,
    charge: chargeVal,
    cd,
    target: targetKind,
    opt_count: optCount,
    opt_kinds: optKinds,
    turns: positiveTurns.length > 0 ? Math.max(...positiveTurns) : 0,
    min_np: extractMinNp(detail),
  };
}

function extractMinNp(detail) {
  const m = String(detail ?? '').match(/【仅限宝具值在(\d+)%[^】]*以上时能使用】/);
  if (!m) return 0;
  const val = Number.parseInt(m[1], 10);
  return Number.isFinite(val) && val > 0 ? Math.min(val, 1000) : 0;
}

function isDamageEffectType(type) {
  // damageNp / damageNpPierce 为标准伤害宝具；damageNpIndividual 为特攻宝具（同 np_level 结构），
  // 一并纳入避免特攻类伤害宝具倍率被判为 0。
  return type === 'damageNp' || type === 'damageNpPierce' || type === 'damageNpIndividual';
}

function analyzeNp(servant) {
  const np = pickLatestNpVariant(servant);
  const baseNp = servant.np && typeof servant.np === 'object' ? servant.np : {};
  const cardRaw = Number(baseNp.cardType ?? np?.cardType ?? 1);
  const npColor = cardRaw === 1 ? 0 : cardRaw === 3 ? 1 : cardRaw === 2 ? 2 : 0;

  let npType = 2;
  const rawType = np && np.npType != null ? String(np.npType) : '';
  const detail = String(np?.detail ?? '');
  if (rawType === 'single') npType = 0;
  else if (rawType === 'aoe') npType = 1;
  else if (rawType === 'support') npType = 2;
  else if (/敌方全体|敵全体/.test(detail)) npType = 1;
  else if (/敌方单体|敵単体/.test(detail)) npType = 0;

  let mult1 = 0;
  let mult5 = 0;
  let hasDmgEffect = false;
  const effects = Array.isArray(np?.effects) ? np.effects : [];
  for (const e of effects) {
    if (!e) continue;
    const type = String(e.type ?? '');
    if (!isDamageEffectType(type)) continue;
    hasDmgEffect = true;
    const arr = e.value && Array.isArray(e.value.np_level) ? e.value.np_level : null;
    if (arr && arr.length > 0) {
      const first = Number(arr[0]);
      const last = Number(arr.length >= 5 ? arr[4] : arr[arr.length - 1]);
      if (Number.isFinite(first)) mult1 = Math.max(mult1, Math.round(first));
      if (Number.isFinite(last)) mult5 = Math.max(mult5, Math.round(last));
    }
  }

  let flags = 0;
  const addFlag = (f) => { flags |= f; };

  // 1 = 有伤害宝具（结构化或 detail 明确攻击）
  const detailAttack = /(?:对敌方|敌方|敵)[^。\n＋]*?(?:攻击(?!力|耐性|强化|状态)|攻撃)/.test(detail);
  if (hasDmgEffect || detailAttack) addFlag(NP_FLAG.damage);

  // 2 = 含对己方增益
  const positiveTypes = new Set([
    'upAtk', 'upCommandall', 'upCommandatk', 'upNpdamage', 'upCriticaldamage', 'upCriticalpoint',
    'upStarweight', 'upDropnp', 'gainNp', 'gainHp', 'regainHp', 'regainNp', 'regainStar', 'gainStar',
    'avoidance', 'invincible', 'upDefence', 'upHate', 'upTolerance', 'upToleranceSubstate', 'upChagetd',
    'avoidState', 'addMaxhp', 'subSelfdamage', 'pierceInvincible', 'pierceDefence', 'breakAvoidance',
    'upDamage', 'upDamageIndividuality', 'upDamageIndividualityActiveonly', 'shortenSkill', 'addIndividuality',
    'downCriticalRateDamageTaken', 'upGrantInstantdeath', 'subState',
  ]);
  let hasAllyBuffEffect = false;
  for (const e of effects) {
    if (!e) continue;
    const t = String(e.type ?? '');
    const tgt = String(e.target ?? '');
    if (!ALLY_TARGETS.has(tgt)) continue;
    let positive = positiveTypes.has(t);
    if (t === 'subState' && isEnemyTarget(tgt)) positive = false;
    if (t.startsWith('down') && t !== 'downCriticalRateDamageTaken') positive = false;
    if (t === 'lossHpSafe') positive = false;
    if (positive) hasAllyBuffEffect = true;
  }
  const detailAllyBuff = /(?:己方|味方|自身|我方|除自身以外)[^。\n＋]{0,28}?(?:提升|アップ|增加|回復|回复|獲得|获得|付与[^。\n＋]{0,8}?(?:无敌|回避|毅力|必中|贯通|无视防御|弱化无效|强化解除耐性|伤害减免|充能阶段))|(?:每回合|毎ターン)[^。\n＋]{0,12}?(?:回复|回復|获得|獲得)|宝具值[^。\n＋]{0,8}?(?:增加|回充)|NP[^。\n＋]{0,8}?増や|生命值(?:大幅|小幅)?(?:回复|回復)|回复[^。\n＋]{0,6}?生命值|解除[^。\n＋]{0,12}?弱化|技能冷却减少|スキルチャージを|无敌状态|回避状态|毅力状态|必中状态|弱化无效状态|对肃正防御|被伤害减免|伤害减免|最大生命值[^。\n＋]{0,6}?提升|攻击力提升|防御力提升|宝具威力提升|暴击威力提升|暴击星集中度提升|暴击星掉落率[^。\n＋]{0,6}?提升|获得[^。\n＋]{0,8}?暴击星|スター[^。\n＋]{0,8}?獲得|每回合[^。\n＋]{0,10}?暴击星/;
  if (hasAllyBuffEffect || detailAllyBuff.test(detail)) addFlag(NP_FLAG.ally_buff);

  // 4 = 含对敌减益/控制
  let hasEnemyDebuffEffect = false;
  const controlTypes = new Set(['donotAct', 'donotNoble', 'donotSkill', 'instantDeath', 'delayNpturn', 'reduceHp']);
  for (const e of effects) {
    if (!e) continue;
    const t = String(e.type ?? '');
    const tgt = String(e.target ?? '');
    if (!isEnemyTarget(tgt)) continue;
    if (t.startsWith('down') || controlTypes.has(t)) hasEnemyDebuffEffect = true;
  }
  const npDebuffRe = /(?:防御力|攻击力|暴击率|宝具威力|攻击耐性|弱化(?:状态)?耐性|精神弱化耐性|(?:指令卡|カード|技攻击|力攻击|迅攻击))[^，。＆＋\n]{0,8}?(?:降低|下降|ダウン)|暴击星集中度[^，。＆＋\n]{0,8}?(?:降低|下降|ダウン)|(?:强化成功率|被强化成功率)[^，。＆＋\n]{0,8}?(?:降低|下降)|クリティカル発生率[^，。＆＋\n]{0,8}?ダウン|弱体耐性[^，。＆＋\n]{0,8}?ダウン|攻撃耐性[^，。＆＋\n]{0,8}?ダウン|ダウン|充能量?[^。＆＋\n]{0,8}?(?:减少|降低|下降|减)|(?:减少|降低|削减)[^，。＆＋\n]{0,12}?充能量?|チャージを[^。＆＋\n]{0,10}?減ら|チャージを[^。＆＋\n]{0,10}?ダウン|チャージダウン|技能封印|宝具封印|封印状态|晕眩|眩晕|魅惑|魅了|即死(?:效果|状态)?|诅咒|呪い|灼伤|やけど|毒状态|毒状態|付与[^，。＆＋\n]{0,8}?毒|睡眠|恐怖|混乱|猪化|强化无效|无法行动|行动不能|无法使用技能|束缚|拘束|スタン/;
  if (hasEnemyDebuffEffect || detailEnemyContextMatch(detail, npDebuffRe)) addFlag(NP_FLAG.enemy_debuff);

  return {
    np_type: npType,
    np_color: npColor,
    np_mult1: mult1,
    np_mult5: mult5,
    np_flags: flags,
  };
}

function loadServantListRarity() {
  const map = new Map();
  try {
    const text = fs.readFileSync(SERVANTLIST_PATH, 'utf8');
    const lines = text.split(/\r?\n/);
    for (let i = 1; i < lines.length; i++) {
      const line = lines[i].trim();
      if (!line) continue;
      const cols = line.split('\t');
      const cno = Number.parseInt(cols[1], 10);
      const rarity = Number.parseInt(cols[4], 10);
      if (Number.isFinite(cno) && cno > 0 && Number.isFinite(rarity) && !map.has(cno)) {
        map.set(cno, rarity);
      }
    }
  } catch {
    // 缺失时回退稀有度 4
  }
  return map;
}

function pickLatestSkillVariant(servant, slotNum) {
  const variants = (Array.isArray(servant.skillVariants) ? servant.skillVariants : []).filter((v) => v && v.num === slotNum);
  if (variants.length === 0) return null;
  let best = null;
  for (const v of variants) {
    if (!best || (Number(v.priority) || 0) >= (Number(best.priority) || 0)) best = v;
  }
  return best;
}

function pickLatestNpVariant(servant) {
  const variants = Array.isArray(servant.npVariants) ? servant.npVariants : [];
  // "不明"/空 detail 是数据占位符（如 405 宮本伊織 的高优先级占位变体）；
  // 优先在可用变体中取 priority 最大者，避免整行宝具信息被占位符吞掉。
  const usable = variants.filter((v) => {
    const d = String(v?.detail ?? '').trim();
    return d.length > 0 && d !== '不明' && d !== '未知';
  });
  const pool = usable.length > 0 ? usable : variants;
  let best = null;
  for (const v of pool) {
    if (!best || (Number(v.priority) || 0) >= (Number(best.priority) || 0)) best = v;
  }
  return best;
}

function buildBattleMeta(catalog, servantRarity) {
  const servants = (catalog.servants || []).filter((s) => Number(s.collectionNo) > 0);
  servants.sort((a, b) => Number(a.collectionNo) - Number(b.collectionNo));

  const rows = [];
  const errors = [];
  const seenIds = new Set();
  let missingVariantServants = 0;

  for (const s of servants) {
    const id = Math.trunc(Number(s.collectionNo));
    if (seenIds.has(id)) errors.push(`battlemeta: duplicate collectionNo ${id}`);
    seenIds.add(id);

    let atk;
    if (s.combat && Number.isFinite(Number(s.combat.atkMax))) {
      atk = Math.trunc(Number(s.combat.atkMax));
    } else {
      const rarity = s.rarity != null ? Number(s.rarity) : (servantRarity.get(id) ?? 4);
      atk = rarity === 5 ? 11200 : rarity === 4 ? 9300 : 7000;
    }

    const np = analyzeNp(s);
    const skills = [];
    for (let n = 1; n <= 3; n++) {
      const v = pickLatestSkillVariant(s, n);
      if (!v) missingVariantServants++;
      skills.push(analyzeSkill(v));
    }

    const row = [id, atk, np.np_type, np.np_color, np.np_mult1, np.np_mult5, np.np_flags];
    for (const sk of skills) {
      row.push(sk.tags, sk.charge, sk.cd, sk.target, sk.opt_count, sk.opt_kinds, sk.turns, sk.min_np);
    }
    rows.push({ id, row });
  }

  return { rows, errors, missingVariantServants, servantCount: servants.length };
}

function buildMysticCodes(catalog, mcData) {
  const dataById = new Map();
  for (const entry of (mcData.mysticCodes || [])) {
    if (entry && entry.id != null) dataById.set(Number(entry.id), entry);
  }
  const mcs = [...(catalog.mysticCodes || [])].sort((a, b) => Number(a.id) - Number(b.id));
  const rows = [];
  const errors = [];
  const seenIds = new Set();

  for (const mc of mcs) {
    const id = Math.trunc(Number(mc.id));
    if (seenIds.has(id)) errors.push(`mysticcode: duplicate id ${id}`);
    seenIds.add(id);

    const name = cleanField(mc.name ?? mc.nameJp ?? '');
    const orderChange = mc.orderChange ? 1 : 0;
    const fallbackImage = cleanField(mc.image ?? '');
    const d = dataById.get(id);
    const fmtIcon = (imageId) => `mystic_codes/masterequip${String(Number(imageId)).padStart(5, '0')}.png`;
    const maleIcon = d && d.maleImageId != null ? fmtIcon(d.maleImageId) : fallbackImage;
    const femaleIcon = d && d.femaleImageId != null ? fmtIcon(d.femaleImageId) : fallbackImage;
    if (!maleIcon) errors.push(`mysticcode: missing male icon for id ${id}`);
    if (!femaleIcon) errors.push(`mysticcode: missing female icon for id ${id}`);

    const row = [id, name, orderChange, maleIcon, femaleIcon];
    const baseSkills = Array.isArray(mc.skills) ? mc.skills : [];
    for (let n = 1; n <= 3; n++) {
      let skill = null;
      for (const sk of baseSkills) {
        if (sk && sk.num === n) skill = sk;
      }
      if (!skill) errors.push(`mysticcode: id ${id} missing skill slot ${n}`);
      const meta = analyzeSkill(skill);
      row.push(meta.tags, meta.charge, meta.cd, meta.target);
    }
    rows.push({ id, row });
  }

  if (rows.length !== 28) errors.push(`mysticcode: expected 28 rows, got ${rows.length}`);
  return { rows, errors };
}

function validateAndWrite(outPath, header, rows, expectedCols, label, errors) {
  const lines = [header.join('\t')];
  for (const { row } of rows) {
    if (row.length !== expectedCols) {
      errors.push(`${label}: row has ${row.length} cols, expected ${expectedCols}`);
    }
    for (const cell of row) {
      const s = String(cell);
      if (s.includes('\t') || s.includes('\n') || s.includes('\r')) {
        errors.push(`${label}: cell contains tab/newline: ${JSON.stringify(s)}`);
      }
    }
    lines.push(row.map((x) => String(x)).join('\t'));
  }
  fs.writeFileSync(outPath, lines.join('\n') + '\n', 'utf8');
  // 写后复读校验列数恒定
  const content = fs.readFileSync(outPath, 'utf8');
  const readLines = content.split(/\r?\n/).filter((l) => l.length > 0);
  let colErrors = 0;
  for (let i = 0; i < readLines.length; i++) {
    const cols = readLines[i].split('\t');
    if (cols.length !== expectedCols) {
      colErrors++;
      errors.push(`${label}: line ${i + 1} has ${cols.length} cols, expected ${expectedCols}`);
    }
  }
  return { dataRows: readLines.length - 1, colErrors };
}

function main() {
  const catalog = JSON.parse(fs.readFileSync(CATALOG_PATH, 'utf8'));
  const mcData = JSON.parse(fs.readFileSync(MC_DATA_PATH, 'utf8'));
  const servantRarity = loadServantListRarity();

  const errors = [];
  const battle = buildBattleMeta(catalog, servantRarity);
  const mc = buildMysticCodes(catalog, mcData);
  errors.push(...battle.errors, ...mc.errors);

  if (battle.rows.length < 450) errors.push(`battlemeta: expected ~477 rows, got ${battle.rows.length}`);
  if (battle.missingVariantServants > 0) {
    console.log(`[info] servants with missing skillVariants slots: ${battle.missingVariantServants} (filled defaults cd=6,target=0,tags=0)`);
  }

  const battleResult = validateAndWrite(OUT_BATTLEMETA, SKILL_HEADER, battle.rows, SKILL_HEADER.length, 'battlemeta', errors);
  const mcResult = validateAndWrite(OUT_MYSTICCODE, MC_HEADER, mc.rows, MC_HEADER.length, 'mysticcode', errors);

  console.log(`${OUT_BATTLEMETA}: ${battleResult.dataRows} data rows x ${SKILL_HEADER.length} cols (errors: ${battleResult.colErrors})`);
  console.log(`${OUT_MYSTICCODE}: ${mcResult.dataRows} data rows x ${MC_HEADER.length} cols (errors: ${mcResult.colErrors})`);

  if (errors.length > 0) {
    console.error(`FAILED with ${errors.length} error(s):`);
    for (const e of errors) console.error('  - ' + e);
    process.exitCode = 1;
    return;
  }
  console.log('OK: battlemeta/mysticcode generated and validated (columns constant, ids unique, row counts sane).');
}

if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  main();
}

export { BITS, NP_FLAG, classifyOption, analyzeSkill, analyzeNp, pickLatestSkillVariant, pickLatestNpVariant };
