// 下载从者立绘卡图的源 PNG 到 games/fgo/assets/cards-src（转换由 games/fgo/tools/convert_cards.ps1 做，输出 games/fgo/cards/<id>.jpg）。
// 数据源：Atlas Academy JP CharaGraph（ascension 1，与图鉴首张脸图同节点美术）。
// 规律优先：https://static.atlasacademy.io/JP/CharaGraph/{id}/{id}a@1.png
// 规律未命中时回退官方 nice 接口 extraAssets.charaGraph.ascension 首个可用 URL。
// 可重复执行：已下载且校验通过的文件自动跳过；失败清单见 games/fgo/assets/cards-missing.txt。
import { readFile, writeFile, mkdir, stat } from 'node:fs/promises';
import { existsSync } from 'node:fs';

const ROOT = new URL('..', import.meta.url).pathname.replace(/^\/(.:)/, '$1');
const OUT = ROOT + '/games/fgo/assets/cards-src';
const UA = { 'user-agent': 'automation/dev-download_cards (personal automation project)' };

async function getBytes(url, tries = 3) {
  let lastErr = null;
  for (let i = 0; i < tries; i++) {
    try {
      const r = await fetch(url, { headers: UA });
      if (r.status === 404) return null;
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return new Uint8Array(await r.arrayBuffer());
    } catch (e) { lastErr = e; await new Promise(s => setTimeout(s, 500 * 2 ** i)); }
  }
  throw lastErr || new Error('fetch failed: ' + url);
}

function isPng(b) { return b && b.length > 8000 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47; }

async function niceCardUrl(id) {
  const r = await fetch('https://api.atlasacademy.io/nice/JP/servant/' + id, { headers: UA });
  if (!r.ok) return null;
  const j = await r.json();
  const asc = j?.extraAssets?.charaGraph?.ascension || {};
  return asc['1'] || asc['2'] || asc['3'] || asc['4'] || null;
}

async function one(id) {
  const dest = OUT + '/' + id + '.png';
  if (existsSync(dest)) { const s = await stat(dest); if (s.size > 8000) return 'skip'; }
  const direct = 'https://static.atlasacademy.io/JP/CharaGraph/' + id + '/' + id + 'a@1.png';
  let bytes = await getBytes(direct);
  if (!isPng(bytes)) {
    const u = await niceCardUrl(id).catch(() => null);
    if (!u) return 'fail';
    bytes = await getBytes(u);
  }
  if (!isPng(bytes)) return 'fail';
  await writeFile(dest, bytes);
  return 'ok';
}

const tsv = await readFile(ROOT + '/games/fgo/tables/servantlist.tsv', 'utf8');
const ids = tsv.split(/\r?\n/).slice(1).map(l => l.split('\t')[0].trim()).filter(x => /^\d+$/.test(x));
await mkdir(OUT, { recursive: true });
console.log('servants=' + ids.length + ' out=' + OUT);
let ok = 0, skip = 0; const failed = [];
const CONC = 14; let idx = 0;
async function worker() {
  while (idx < ids.length) {
    const id = ids[idx++];
    try { const r = await one(id); if (r === 'ok') ok++; else if (r === 'skip') skip++; else failed.push(id); }
    catch (e) { failed.push(id + ' (' + (e.message || e) + ')'); }
    if ((ok + skip + failed.length) % 50 === 0) console.log('progress ok=' + ok + ' skip=' + skip + ' fail=' + failed.length);
  }
}
await Promise.all(Array.from({ length: CONC }, worker));
await writeFile(ROOT + '/games/fgo/assets/cards-missing.txt', failed.join('\n') + (failed.length ? '\n' : ''));
console.log('DONE ok=' + ok + ' skip=' + skip + ' fail=' + failed.length);
if (failed.length) console.log('FAILED: ' + failed.slice(0, 20).join(', '));
