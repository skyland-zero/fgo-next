// 生成可读的 4/5★ 从者详情清单（Markdown）。
// 用法：node games/fgo/tools/roster_report.mjs [servant_details.json] [out.md]
// 默认读取开发便携目录 zig-out/bin/servant_details.json，写出 docs/servant-details.md。
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const inPath = path.resolve(process.argv[2] || path.join(root, 'zig-out', 'bin', 'servant_details.json'));
const outPath = path.resolve(process.argv[3] || path.join(root, 'docs', 'servant-details.md'));
const data = JSON.parse(fs.readFileSync(inPath, 'utf8'));
const servants = Array.isArray(data.servants) ? data.servants.slice() : [];

const CLASS_CN = {
  saber: '剑士', archer: '弓兵', lancer: '枪兵', rider: '骑兵', caster: '术士',
  assassin: '暗匿者', berserker: '狂战士', shielder: '盾兵', ruler: '裁定者',
  avenger: '复仇者', moonCancer: '月之癌', alterego: '他人格', foreigner: '降临者',
  pretender: '伪阶', beast: '兽', unBeast: 'UnBeast', beastEresh: '兽',
};
const fmtSkill = v => (v === null || v === undefined || v <= 0 ? '—' : String(v));
const fmtLevel = s => (s.level > 0 ? (s.level === s.level_cap ? `Lv.${s.level}` : `Lv.${s.level}/${s.level_cap}`) : '—');
const esc = s => String(s ?? '').replace(/\|/g, '\\|');

const byRarity = { 5: [], 4: [] };
for (const s of servants) {
  const r = s.rarity === 5 ? 5 : s.rarity === 4 ? 4 : null;
  if (r) byRarity[r].push(s);
}
for (const r of [5, 4]) byRarity[r].sort((a, b) => (a.collection_no ?? 0) - (b.collection_no ?? 0) || String(a.id).localeCompare(String(b.id)));

const npDist = [0, 0, 0, 0, 0, 0];
let withLevel = 0, withNp = 0, fullSkill3 = 0, appendUnlocked = 0, bondMax = 0, nullSkillCells = 0;
for (const s of servants) {
  if (s.level > 0) withLevel++;
  if (s.np_level > 0) withNp++;
  if (s.np_level >= 1 && s.np_level <= 5) npDist[s.np_level]++;
  if ((s.skills || []).every(v => v > 0)) fullSkill3++;
  if ((s.skills || []).some(v => v === null || v === 0)) nullSkillCells++;
  if ((s.append_skills || []).some(v => v > 0)) appendUnlocked++;
  if (s.bond_level > bondMax) bondMax = s.bond_level;
}
const c5 = byRarity[5].length, c4 = byRarity[4].length;
const generated = data.generated_at_epoch ? new Date(data.generated_at_epoch * 1000).toISOString().replace('T', ' ').replace(/\.\d+Z$/, ' UTC') : '—';

const lines = [];
lines.push('# 持有 4★/5★ 从者详情清单');
lines.push('');
lines.push(`> 由 \`games/fgo/tools/roster_report.mjs\` 从 \`${path.basename(inPath)}\` 生成（数据时间 ${generated}）。`);
lines.push('> 数据来源：游戏内「灵基一览」筛选（稀有度 ★5/★4 + 种类=从者，排除强化素材）后逐名进入从者详情页 OCR 读取。');
lines.push('> `—` 表示该技能未解放（开放条件未达成）或 OCR 未读出；追加技能未解放同样记为 `—`。');
lines.push('');
lines.push('## 汇总');
lines.push('');
lines.push(`- 4/5★ 从者总数：**${servants.length}**（★5：${c5}，★4：${c4}）`);
lines.push(`- 等级读出：${withLevel}/${servants.length}；宝具等级读出：${withNp}/${servants.length}`);
lines.push(`- 持有技能三槽全部读出：${fullSkill3}/${servants.length}（其余含未解放技能，输出 null）`);
lines.push(`- 已解放任意追加技能：${appendUnlocked}/${servants.length}；最高羁绊等级：${bondMax}`);
lines.push(`- 宝具等级分布：Lv.1=${npDist[1]}，Lv.2=${npDist[2]}，Lv.3=${npDist[3]}，Lv.4=${npDist[4]}，Lv.5=${npDist[5]}`);
lines.push(`- JSON 统计：scan_complete=${data.scan_complete}，pages=${data.pages}，by_rarity=${JSON.stringify(data.by_rarity || {})}`);
lines.push('');
for (const r of [5, 4]) {
  const rows = byRarity[r];
  if (rows.length === 0) continue;
  lines.push(`## ★${r}（${rows.length} 名）`);
  lines.push('');
  lines.push('| # | 编号 | 从者 | 职阶 | 等级 | 宝具 | 技能 1/2/3 | 追加 1-5 | 羁绊 |');
  lines.push('|---:|---:|---|---|---|---|---|---|---|');
  for (const s of rows) {
    const sk = (s.skills || []).map(fmtSkill).join('/');
    const ap = (s.append_skills || []).map(fmtSkill).join('/');
    const cls = CLASS_CN[s.class] || s.class || '—';
    lines.push(`| ${s.collection_no ?? ''} | ${s.id} | ${esc(s.name)} | ${esc(cls)} | ${fmtLevel(s)} | Lv.${s.np_level > 0 ? s.np_level : '—'} | ${sk} | ${ap} | ${s.bond_level ?? 0} |`);
  }
  lines.push('');
}
fs.mkdirSync(path.dirname(outPath), { recursive: true });
fs.writeFileSync(outPath, lines.join('\n') + '\n', 'utf8');
console.log(`wrote ${outPath}: ${servants.length} servants (${c5} × 5★, ${c4} × 4★)`);
