// 生成 games/fgo/tables/servantstats.tsv：从 Atlas Academy nice 接口拉取每骑 atkGrowth/hpGrowth（每级绝对值数组），
// 供选人身份核验（选中页 HP/攻击力指纹）。数据源：https://api.atlasacademy.io/nice/JP/servant/{id}
// 可重复执行：已生成文件存在则跳过整轮（删文件重跑）。
import { readFile, writeFile } from 'node:fs/promises';
import { existsSync } from 'node:fs';
const OUT = 'games/fgo/tables/servantstats.tsv';
if (existsSync(OUT)) { console.log('exists, skip'); process.exit(0); }
const UA = { 'user-agent': 'automation/dev-gen_servantstats (personal automation project)' };
const tsv = await readFile('games/fgo/tables/servantlist.tsv', 'utf8');
const ids = tsv.split(/\r?\n/).slice(1).map(l => l.split('\t')[0].trim()).filter(x => /^\d+$/.test(x));
console.log('servants=' + ids.length);
async function fetchNice(id, tries = 3) {
  for (let i = 0; i < tries; i++) {
    try {
      const r = await fetch('https://api.atlasacademy.io/nice/JP/servant/' + id, { headers: UA });
      if (r.status === 404) return null;
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return await r.json();
    } catch (e) { if (i === tries - 1) throw e; await new Promise(s => setTimeout(s, 600 * 2 ** i)); }
  }
}
const rows = new Map();
let idx = 0;
async function worker() {
  while (idx < ids.length) {
    const id = ids[idx++];
    try {
      const j = await fetchNice(id);
      if (j && Array.isArray(j.atkGrowth) && Array.isArray(j.hpGrowth)) {
        rows.set(id, j.atkGrowth.join(',') + '\t' + j.hpGrowth.join(','));
      }
    } catch (e) { console.log('fail', id, e.message); }
    if (rows.size % 50 === 0) console.log('progress rows=' + rows.size);
  }
}
await Promise.all(Array.from({ length: 8 }, worker));
const lines = ['id\tatk_growth\thp_growth'];
for (const id of ids) { const r = rows.get(id); if (r) lines.push(id + '\t' + r); }
await writeFile(OUT, lines.join('\n') + '\n');
console.log('DONE rows=' + rows.size + ' -> ' + OUT);