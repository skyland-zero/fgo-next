// 从 Atlas Academy CN（nice_servant_lore.json）提取灵衣中文名，生成 games/fgo/tables/costumes.tsv。
// 仅保留 servantlist.tsv 中实际存在的灵衣 stem（f_<costumeId>0），供编队卡面角标与卡面欣赏页展示。
// 用法：bun games/fgo/tools/gen_costumes.mjs

import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";

const ROOT = resolve(import.meta.dirname, "../../..");
const SERVANT_LIST_PATH = resolve(ROOT, "games/fgo/tables/servantlist.tsv");
const OUT_PATH = resolve(ROOT, "games/fgo/tables/costumes.tsv");
const LORE_URL = "https://api.atlasacademy.io/export/CN/nice_servant_lore.json";

function sanitizeCell(v) {
  return String(v ?? "")
    .replace(/[\t\r\n]+/g, " ")
    .trim();
}

function loadServantCostumeStems() {
  const raw = readFileSync(SERVANT_LIST_PATH, "utf8");
  const lines = raw.split(/\r?\n/);
  /** @type {Array<{ servantId: string, stem: string, costumeId: string }>} */
  const entries = [];
  for (let i = 1; i < lines.length; i++) {
    const line = lines[i];
    if (!line) continue;
    const cols = line.split("\t");
    if (cols.length < 6) continue;
    const sid = cols[0].trim();
    const basePrefix = `f_${sid}`;
    const stems = cols[5].split(",").map((s) => s.trim()).filter(Boolean);
    for (const stem of stems) {
      if (stem.startsWith(basePrefix) && stem.length === basePrefix.length + 1) continue;
      if (stem.startsWith("f_") && stem.endsWith("0") && stem.length > 3) {
        entries.push({
          servantId: sid,
          stem,
          costumeId: stem.slice(2, -1),
        });
      }
    }
  }
  return entries;
}

const wanted = loadServantCostumeStems();
console.log(`servantlist.tsv costume stems: ${wanted.length}`);

const res = await fetch(LORE_URL);
if (!res.ok) throw new Error(`HTTP ${res.status} fetching ${LORE_URL}`);
const loreList = await res.json();

/** @type {Map<string, { shortName: string, name: string }>} */
const byCostumeId = new Map();
for (const sv of loreList) {
  const cos = sv?.profile?.costume;
  if (!cos || typeof cos !== "object") continue;
  for (const [cid, info] of Object.entries(cos)) {
    const name = sanitizeCell(info?.name);
    const shortName = sanitizeCell(info?.shortName || name);
    if (!shortName && !name) continue;
    byCostumeId.set(String(cid), { shortName: shortName || name, name: name || shortName });
  }
}
console.log(`Atlas CN costumes loaded: ${byCostumeId.size}`);

// 补齐缺失项（若存在未进 bulk lore 的灵衣 ID）
const missingSids = new Set();
for (const w of wanted) {
  if (!byCostumeId.has(w.costumeId)) missingSids.add(w.servantId);
}
for (const sid of missingSids) {
  const r = await fetch(`https://api.atlasacademy.io/nice/CN/servant/${sid}?lore=true`);
  if (!r.ok) continue;
  const sv = await r.json();
  const cos = sv?.profile?.costume;
  if (!cos || typeof cos !== "object") continue;
  for (const [cid, info] of Object.entries(cos)) {
    const name = sanitizeCell(info?.name);
    const shortName = sanitizeCell(info?.shortName || name);
    if (!shortName && !name) continue;
    byCostumeId.set(String(cid), { shortName: shortName || name, name: name || shortName });
  }
}

const rows = [];
const stillMissing = [];
const seen = new Set();
for (const w of wanted) {
  if (seen.has(w.stem)) continue;
  seen.add(w.stem);
  const info = byCostumeId.get(w.costumeId);
  if (!info) {
    stillMissing.push(`${w.servantId}:${w.stem}`);
    continue;
  }
  rows.push(`${w.stem}\t${w.servantId}\t${w.costumeId}\t${info.shortName}\t${info.name}`);
}

rows.sort();
const content = ["stem\tservant_id\tcostume_id\tshort_name\tname", ...rows].join("\n") + "\n";
writeFileSync(OUT_PATH, content, "utf8");
console.log(`wrote ${rows.length} costumes -> ${OUT_PATH}`);
if (stillMissing.length > 0) {
  console.log(`still missing (${stillMissing.length}):`, stillMissing.slice(0, 20));
}
