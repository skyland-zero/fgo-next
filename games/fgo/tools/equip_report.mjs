// 生成可核对的概念礼装清单（按 图鉴ID/名称/星级/份数/满破/锁定/装备中 汇总）。
// 用法：node games/fgo/tools/equip_report.mjs [equip_audit.json] [out.md]
// 默认读取 <仓库>/zig-out/bin/equip_audit.json（开发环境便携数据目录 = exe 同目录），
// 写出同目录 equip_checklist_enriched.md；可用参数或 AUTOMATION_DATA_DIR 覆盖。
// 未收录（EquipFaces 未覆盖）的卡面由盘点流程点击详情页 OCR 名称；本脚本用 MaaFgo catalog
// 反查图鉴 ID/collectionNo/星级（只读参考数据，不修改参考克隆）。
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const dataDir = process.env.AUTOMATION_DATA_DIR || path.join(root, 'zig-out', 'bin');
const inPath = path.resolve(process.argv[2] || path.join(dataDir, 'equip_audit.json'));
const outPath = path.resolve(process.argv[3] || path.join(path.dirname(inPath), 'equip_checklist_enriched.md'));
const catalogPath = process.env.FGO_EQUIP_CATALOG || 'D:/Coding/fgo-refs/MaaFgo/agent/battle_editor/data/catalog.json';

const audit = JSON.parse(fs.readFileSync(inPath, 'utf8'));
let catalog = [];
try {
  catalog = JSON.parse(fs.readFileSync(catalogPath, 'utf8')).equips || [];
} catch (e) {
  console.warn('catalog 读取失败，名称无法反查图鉴ID:', String(e));
}

const norm = (s) => String(s ?? '')
  .replace(/[\s\u3000]+/g, '')
  .replace(/[「」『』"“”]/g, '')
  .replace(/^[・·]+|[・·]+$/g, '');
const cjkOnly = (s) => String(s ?? '').replace(/[^\u3400-\u9fff]+/g, '');
const byName = new Map();
const byCjk = new Map();
for (const e of catalog) {
  if (!e.name) continue;
  const k = norm(e.name);
  if (k) {
    if (!byName.has(k)) byName.set(k, []);
    byName.get(k).push(e);
  }
  const c = cjkOnly(e.name);
  if (c.length >= 3) {
    if (!byCjk.has(c)) byCjk.set(c, []);
    byCjk.get(c).push(e);
  }
}

function editDistance(a, b) {
  if (a === b) return 0;
  const m = a.length, n = b.length;
  if (m === 0) return n;
  if (n === 0) return m;
  let prev = Array.from({ length: n + 1 }, (_, i) => i);
  for (let i = 1; i <= m; i++) {
    const cur = [i];
    for (let j = 1; j <= n; j++) {
      cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
    }
    prev = cur;
  }
  return prev[n];
}

function resolveName(name, rarity) {
  const k = norm(name);
  if (!k) return { kind: 'unnamed' };
  const exact = byName.get(k);
  if (exact) {
    const same = exact.filter((e) => e.rarity === rarity);
    if (same.length === 1) return { kind: 'id', entry: same[0] };
    if (same.length > 1) {
      // 图鉴里同一中文名有多个 ID（日服/国服两套编号，如 9311000 / 90086011）：
      // 稀有度一致时取最小 ID 作为清单图鉴 ID，并在备注里列出全部候选。
      const entry = same.reduce((a, b) => (a.id < b.id ? a : b));
      return { kind: 'id', entry, dupeIds: same.map((e) => e.id) };
    }
    if (exact.length === 1) return { kind: 'id', entry: exact[0], rarityMismatch: exact[0].rarity !== rarity };
    return { kind: 'ambiguous', candidates: exact };
  }
  // OCR 常吞掉/误读拉丁前缀（FGO→GC 等）：用 CJK 主体唯一匹配兜底。
  const ck = cjkOnly(k);
  if (ck.length >= 3) {
    const cjkHits = byCjk.get(ck);
    if (cjkHits && cjkHits.length === 1) {
      return { kind: 'fuzzy', entry: cjkHits[0], distance: 0, rarityMismatch: cjkHits[0].rarity !== rarity };
    }
    if (cjkHits && cjkHits.length > 1) {
      const same = cjkHits.filter((e) => e.rarity === rarity);
      if (same.length === 1) return { kind: 'fuzzy', entry: same[0], distance: 0, rarityMismatch: false };
    }
  }
  let best = null;
  for (const e of catalog) {
    const ck = norm(e.name);
    if (!ck) continue;
    let d = editDistance(k, ck);
    if (ck.includes(k) || k.includes(ck)) d = 0;
    if (e.rarity !== rarity) d += 1;
    if (best === null || d < best.d) best = { d, entry: e };
  }
  const limit = k.length <= 4 ? 1 : Math.max(2, Math.floor(k.length * 0.25));
  if (best && best.d <= limit) {
    return { kind: 'fuzzy', entry: best.entry, distance: best.d, rarityMismatch: best.entry.rarity !== rarity };
  }
  return { kind: 'unknown' };
}

const esc = (s) => String(s ?? '').replace(/\|/g, '／');
const fmtStatus = (yes, no, unknown) => (unknown > 0 ? `${yes}/${no}/?${unknown}` : `${yes}/${no}`);

function summaryTable(cat, label, isExp = false) {
  const lines = [];
  const rows = [];
  const notes = [];
  const byKey = new Map();
  for (const k of cat.kindsList || []) {
    if (k.id === '') continue;
    let rarity = k.rarity || 0;
    let displayId = k.id;
    let name = k.name || '';
    let resolved = null;
    let resolvedName = '';
    if (isExp) {
      name = '礼装经验卡';
    } else if (k.unknownArt) {
      resolved = resolveName(name, rarity);
      if (resolved.kind === 'id' || resolved.kind === 'fuzzy') {
        const e = resolved.entry;
        displayId = String(e.id);
        resolvedName = e.name;
        if (resolved.rarityMismatch) {
          notes.push(`名称「${name}」OCR 星级 ${rarity}★ 与图鉴 ${e.rarity}★ 不一致（${e.id} ${e.name}），清单按图鉴星级显示。`);
          rarity = e.rarity;
        } else {
          rarity = e.rarity;
        }
        if (resolved.kind === 'fuzzy' && resolved.distance > 0) {
          notes.push(`名称「${name}」近似匹配到 ${e.id}「${e.name}」（编辑距离 ${resolved.distance}），请核对。`);
        }
        if (resolved.dupeIds) {
          notes.push(`名称「${name}」在图鉴中有多个同星级 ID（${resolved.dupeIds.join(', ')}），清单取最小 ID ${e.id}。`);
        }
      } else if (resolved.kind === 'ambiguous') {
        notes.push(`名称「${name}」在图鉴中对应多个 ID（${resolved.candidates.map((e) => e.id).join(', ')}），保留分组行。`);
      } else if (resolved.kind === 'fuzzy' && resolved.distance > 0) {
        notes.push(`名称「${name}」近似匹配到 ${resolved.entry.id}「${resolved.entry.name}」（编辑距离 ${resolved.distance}），请核对。`);
      } else if (resolved.kind === 'unnamed') {
        notes.push(`未识别卡面组 ${k.id}（${rarity}★，${k.copies} 份）：详情页 OCR 名称未回填。`);
      } else {
        notes.push(`名称「${name}」未能匹配图鉴（${rarity}★，${k.copies} 份），保留分组行。`);
      }
      if (!name) name = '未识别名称';
    }
    if (isExp) {
      displayId = 'exp-r' + rarity;
      name = '礼装经验卡 ' + rarity + '★';
    }
    const key = displayId;
    let row = byKey.get(key);
    if (!row) {
      row = {
        id: displayId, name: resolvedName || name, rarity,
        copies: 0, mlb: 0, notMlb: 0, mlbUnknown: 0,
        locked: 0, unlocked: 0, lockUnknown: 0,
        equipped: 0, unequipped: 0, equipUnknown: 0, conflicts: 0,
        unresolved: resolved && resolved.kind !== 'id' ? 1 : 0,
        signatureGroup: k.unknownArt ? k.id : '',
      };
      byKey.set(key, row);
      rows.push(row);
    }
    row.copies += k.copies;
    row.mlb += k.mlb; row.notMlb += k.notMlb; row.mlbUnknown += k.mlbUnknown;
    row.locked += k.locked; row.unlocked += k.unlocked; row.lockUnknown += k.lockUnknown;
    row.equipped += k.equipped; row.unequipped += k.unequipped; row.equipUnknown += k.equipUnknown;
    row.conflicts += k.conflicts || 0;
    if (!row.name && (k.name || resolvedName)) row.name = resolvedName || k.name;
  }
  const list = [...rows].sort((a, b) =>
    b.rarity - a.rarity || b.copies - a.copies || String(a.name).localeCompare(String(b.name)) || String(a.id).localeCompare(String(b.id)),
  );
  lines.push(`## ${label}`);
  lines.push('');
  lines.push('| 图鉴ID | 名称 | 星级 | 份数 | 满破/未满破/未知 | 锁定/未锁定/未知 | 装备中/未装备/未知 |');
  lines.push('|---|---|---:|---:|---:|---:|---:|');
  for (const r of list) {
    lines.push(`| ${esc(r.id)} | ${esc(r.name || '未识别名称')} | ${r.rarity} | ${r.copies} | ${fmtStatus(r.mlb, r.notMlb, r.mlbUnknown)} | ${fmtStatus(r.locked, r.unlocked, r.lockUnknown)} | ${fmtStatus(r.equipped, r.unequipped, r.equipUnknown)} |`);
  }
  lines.push('');
  lines.push(`- 份数合计：**${list.reduce((s, r) => s + r.copies, 0)}**；种类：**${list.length}**；未完全解析名称/ID的组：${list.filter((r) => r.unresolved > 0).length}。`);
  if (notes.length > 0) {
    lines.push('');
    lines.push('> 名称/ID 待核对：');
    for (const n of notes) lines.push(`> - ${n}`);
  }
  lines.push('');
  return { lines, list };
}

const sections = [];
const header = [];
const now = audit.generated_at_epoch ? new Date(audit.generated_at_epoch * 1000).toISOString().replace('T', ' ').replace(/\.\d+Z$/, ' UTC') : '—';
header.push('# 概念礼装盘点清单（可核对）');
header.push('');
header.push(`> 由 \`games/fgo/tools/equip_report.mjs\` 从 \`${path.basename(inPath)}\` 生成（数据时间 ${now}）。`);
header.push('> 数据来源：游戏内「灵基一览 → 概念礼装」按种类筛选逐页扫描；星级/满破/锁定/装备中由卡面图标模板识别，未收录卡面点开详情页只读 OCR 名称。');
header.push('> `满破/锁定/装备中` 列格式为「是/否/?未知」；`装备中` 仅所持栏位适用，保管室记为 0/0/0。');
header.push('');
const checks = audit.checksums || {};
header.push('## 校验');
header.push('');
header.push(`- 所持页签总数：${checks.held_tab ?? '—'} / ${checks.held_cap ?? '—'}；实扫真礼装 ${checks.held_real_copies ?? 0} + 经验值礼装 ${checks.held_exp_copies ?? 0} = ${checks.held_sum ?? 0}（${checks.held_sum_ok ? '✅ 一致' : '⚠️ 不一致'}）。`);
if (checks.archive_tab !== null && checks.archive_tab !== undefined) {
  header.push(`- 保管室页签总数：${checks.archive_tab} / ${checks.archive_cap ?? '—'}；实扫真礼装 ${checks.archive_real_copies ?? 0} + 经验值礼装 ${checks.archive_exp_copies ?? 0} = ${checks.archive_sum ?? 0}（${checks.archive_sum_ok ? '✅ 一致' : '⚠️ 不一致'}）。`);
}
header.push(`- 未收录名称识别：${checks.unknown_name_resolved ?? 0} 组；详情页只读点击：${checks.unknown_taps_used ?? 0} 次。`);
const complete = audit.scan_complete || {};
header.push(`- 段完整：所持真礼装=${complete.held_real}，所持经验值=${complete.held_exp}，保管室真礼装=${complete.archive_real}，保管室经验值=${complete.archive_exp}。`);
if (Array.isArray(audit.notes) && audit.notes.length > 0) {
  header.push('');
  header.push('> 流程备注：');
  for (const n of audit.notes) header.push(`> - ${n}`);
}
header.push('');

for (const [key, label] of [
  ['held_real', '所持 · 真礼装'],
  ['held_exp', '所持 · 礼装经验卡'],
  ['archive_real', '灵基保管室 · 真礼装'],
  ['archive_exp', '灵基保管室 · 礼装经验卡'],
]) {
  const cat = audit[key];
  if (!cat) continue;
  sections.push(...summaryTable(cat, label, key.endsWith('_exp')).lines);
}

const out = [...header, ...sections].join('\n');
fs.writeFileSync(outPath, out, 'utf8');
console.log(`written ${outPath} (${out.length} chars)`);