// 全量下载各从者各阶段/服装官方立绘到 games/fgo/assets/portraits-src/<stem>.png（备源）。
// 清单来自 games/fgo/tables/servantlist.tsv 的 images 列；URL 来自 Atlas nice API extraAssets.charaGraph：
// ascension["1".."4"]（及可能["5"]）对应阶段 0..3（及4），costume 以服装 id 为 key 对应 f_<服装id>0。
// 已存在且为合法 PNG 则跳过；无 URL/失败进 games/fgo/assets/portraits-missing.txt（阶段4官方仅4档时为预期缺失，保留现有模板）。
import { readFile, writeFile, mkdir, stat } from 'node:fs/promises';
import { existsSync } from 'node:fs';
const ROOT = new URL('..', import.meta.url).pathname.replace(/^\/(.:)/, '$1');
const OUT = ROOT + '/games/fgo/assets/portraits-src';
const UA = { 'user-agent': 'automation/dev-download_faces (personal automation project)' };
const sleep = ms => new Promise(r => setTimeout(r, ms));
await mkdir(OUT, { recursive: true });
const tsv = await readFile(ROOT + '/games/fgo/tables/servantlist.tsv', 'utf8');
const rows = tsv.split(/\r?\n/).slice(1).filter(Boolean).map(l => l.split('\t'));
async function getJson(url) {
  for (let i = 0; i < 5; i++) {
    try { const r = await fetch(url, { headers: UA }); if (r.status === 429) { await sleep(2000 * (i + 1)); continue; } if (!r.ok) throw new Error('HTTP ' + r.status); return await r.json(); }
    catch (e) { if (i === 4) throw e; await sleep(800 * 2 ** i); }
  }
  throw new Error('retry exhausted');
}
async function getBytes(url) {
  for (let i = 0; i < 5; i++) {
    try { const r = await fetch(url, { headers: UA }); if (r.status === 404) return null; if (r.status === 429) { await sleep(2000 * (i + 1)); continue; } if (!r.ok) throw new Error('HTTP ' + r.status); return new Uint8Array(await r.arrayBuffer()); }
    catch (e) { if (i === 4) throw e; await sleep(800 * 2 ** i); }
  }
  return null;
}
function isPng(b) { return b && b.length > 8000 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47; }
function stemUrlMap(id, j) {
  const cg = j?.extraAssets?.charaGraph || {};
  const map = {};
  const asc = cg.ascension || {};
  for (let s = 0; s <= 4; s++) { const u = asc[String(s + 1)]; if (u) map['f_' + id + s] = u; }
  for (const [k, u] of Object.entries(cg.costume || {})) { if (typeof u === 'string') map['f_' + k + '0'] = u; }
  return map;
}
const tasks = rows.map(cols => ({ id: cols[0], images: (cols[5] || '').split(',').filter(Boolean) }));
let done = 0, downloaded = 0, skipped = 0; const missing = [];
async function handleServant({ id, images }) {
  let j = null;
  try { j = await getJson('https://api.atlasacademy.io/nice/JP/servant/' + id); }
  catch (e) { for (const stem of images) missing.push(stem + ' (nice: ' + e.message + ')'); done += images.length; return; }
  const map = stemUrlMap(id, j);
  for (const stem of images) {
    const dest = OUT + '/' + stem + '.png';
    if (existsSync(dest)) { try { const s = await stat(dest); if (s.size > 8000) { skipped++; done++; continue; } } catch {} }
    const url = map[stem];
    if (!url) { missing.push(stem + ' (no url)'); done++; continue; }
    try {
      const bytes = await getBytes(url);
      if (!isPng(bytes)) { missing.push(stem + ' (bad png)'); done++; continue; }
      await writeFile(dest, bytes); downloaded++;
    } catch (e) { missing.push(stem + ' (' + e.message + ')'); }
    done++;
    await sleep(120);
  }
  if (done % 200 < 5) console.log('progress done=' + done + ' downloaded=' + downloaded + ' skipped=' + skipped + ' missing=' + missing.length);
}
let idx = 0;
async function worker() { while (idx < tasks.length) { const t = tasks[idx++]; await handleServant(t); await sleep(150); } }
await Promise.all([worker(), worker()]);
await writeFile(ROOT + '/games/fgo/assets/portraits-missing.txt', missing.join('\n') + '\n');
console.log('ALL DONE downloaded=' + downloaded + ' skipped=' + skipped + ' missing=' + missing.length);
