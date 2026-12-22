// 从 Atlas Academy CN（nice_equip.json）抓取 5★ / 4★ / 3★ 概念礼装完整卡面，
// 直接转码为 WebP 360x509 (q65, compression_level 6) 落盘到 games/fgo/templates/equip_card_cn/<rarity>/<id>.webp（已入库跟踪），
// 并为每个星级生成 __meta__.json（供打包进 equip_cards_<rarity>.bin 后在「卡面欣赏」离线显示中文名/图鉴号/分类）。
// 仅在国服新增礼装或手动刷新时运行；日常构建与 CI 发布直接从仓库内的 equip_card_cn/ 离线打包。
// 1★ 与 2★ 礼装按需求跳过；支持断点续传（已存在的 .webp 自动跳过）。
//
// 用法：
//   bun games/fgo/tools/fetch_equip_cards.mjs [--rarities 5,4,3] [--jobs 8] [--q 65] [--force] [--limit N]

import { mkdirSync, existsSync, writeFileSync, renameSync, rmSync, statSync } from "node:fs";
import { resolve } from "node:path";

const ROOT = resolve(import.meta.dirname, "../../..");
const OUT_ROOT = resolve(ROOT, "games/fgo/templates/equip_card_cn");
const NICE_EQUIP_URL = "https://api.atlasacademy.io/export/CN/nice_equip.json";
const FFMPEG = process.env.FFMPEG || "ffmpeg";
// 见 docs/atlas-assets.md：9408380（我的小小龙）在 Atlas CN 404，使用同路径 JP 兜底。
const FALLBACK_URLS = {
  "9408380": "https://static.atlasacademy.io/JP/CharaGraph/9408380/9408380a.png",
};

const FLAG_LABELS = {
  normal: "通常",
  svtEquipEvent: "活动",
  svtEquipEventReward: "活动报酬",
  svtEquipFriendShip: "羁绊礼装",
  svtEquipChocolate: "情人节",
  svtEquipCampaign: "纪念配布",
  svtEquipManaExchange: "达芬奇工坊",
  svtEquipExp: "礼装强化",
  unknown: "其他",
};

function parseArgs(argv) {
  const opts = {
    rarities: new Set([5, 4, 3]),
    jobs: 8,
    quality: 65,
    force: false,
    limit: 0,
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--rarities" && i + 1 < argv.length) {
      const next = new Set();
      for (const s of argv[++i].split(",")) {
        const n = Number(s.trim());
        if (n === 3 || n === 4 || n === 5) next.add(n);
      }
      if (next.size > 0) opts.rarities = next;
    } else if (a === "--jobs" && i + 1 < argv.length) {
      opts.jobs = Math.max(1, Math.min(16, Number(argv[++i]) || 8));
    } else if (a === "--q" && i + 1 < argv.length) {
      opts.quality = Math.max(1, Math.min(100, Number(argv[++i]) || 65));
    } else if (a === "--limit" && i + 1 < argv.length) {
      opts.limit = Math.max(0, Number(argv[++i]) || 0);
    } else if (a === "--force") {
      opts.force = true;
    } else if (a === "--help" || a === "-h") {
      console.log("Usage: bun games/fgo/tools/fetch_equip_cards.mjs [--rarities 5,4,3] [--jobs 8] [--q 65] [--force] [--limit N]");
      process.exit(0);
    } else {
      throw new Error(`Unknown arg: ${a}`);
    }
  }
  return opts;
}

function firstCharaGraphUrl(equip) {
  const cg = equip?.extraAssets?.charaGraph?.equip;
  if (!cg || typeof cg !== "object") return "";
  const vals = Object.values(cg);
  for (const v of vals) {
    if (typeof v === "string" && v.startsWith("https://")) return v;
  }
  return "";
}

async function fetchWithRetry(url, retries = 3) {
  let lastErr;
  for (let i = 0; i < retries; i++) {
    try {
      const res = await fetch(url, {
        headers: { "User-Agent": "automation/fetch_equip_cards (personal automation project)" },
      });
      if (!res.ok) throw new Error(`HTTP ${res.status} for ${url}`);
      return new Uint8Array(await res.arrayBuffer());
    } catch (err) {
      lastErr = err;
      if (i + 1 < retries) {
        await Bun.sleep(600 * (i + 1));
      }
    }
  }
  throw lastErr;
}

async function convertPngToWebp(pngBytes, outPath, quality) {
  const tmpPath = `${outPath}.tmp`;
  const proc = Bun.spawn(
    [
      FFMPEG,
      "-loglevel", "error",
      "-y",
      "-i", "pipe:0",
      "-vf", "scale=360:509:flags=lanczos",
      "-c:v", "libwebp",
      "-compression_level", "6",
      "-q:v", String(quality),
      "-f", "webp",
      tmpPath,
    ],
    {
      stdin: "pipe",
      stdout: "ignore",
      stderr: "pipe",
    },
  );
  proc.stdin.write(pngBytes);
  proc.stdin.end();
  const [exitCode, stderrText] = await Promise.all([
    proc.exited,
    new Response(proc.stderr).text(),
  ]);
  if (exitCode !== 0 || !existsSync(tmpPath) || statSync(tmpPath).size === 0) {
    try { rmSync(tmpPath, { force: true }); } catch {}
    throw new Error(`ffmpeg exit ${exitCode}: ${stderrText.trim()}`);
  }
  renameSync(tmpPath, outPath);
}

const opts = parseArgs(process.argv.slice(2));
console.log(`[equip-cards] fetching ${NICE_EQUIP_URL}...`);
const res = await fetch(NICE_EQUIP_URL, {
  headers: { "User-Agent": "automation/fetch_equip_cards (personal automation project)" },
});
if (!res.ok) throw new Error(`HTTP ${res.status} fetching nice_equip.json`);
const allEquips = await res.json();

/** @type {Map<number, Array<{ id: string, no: number, name: string, rarity: number, flag: string, tag: string, url: string }>>} */
const byRarity = new Map([[5, []], [4, []], [3, []]]);
for (const e of allEquips) {
  const r = Number(e?.rarity || 0);
  if (!opts.rarities.has(r)) continue;
  const url = firstCharaGraphUrl(e);
  if (!url) continue;
  const flag = String(e?.flag || "unknown");
  byRarity.get(r).push({
    id: String(e.id),
    no: Number(e.collectionNo || 0),
    name: String(e.name || e.id).replace(/[\t\r\n]+/g, " ").trim(),
    rarity: r,
    flag,
    tag: FLAG_LABELS[flag] || "其他",
    url,
  });
}

for (const r of [5, 4, 3]) {
  if (!opts.rarities.has(r)) continue;
  let items = byRarity.get(r) || [];
  items.sort((a, b) => (a.no !== b.no ? a.no - b.no : a.id.localeCompare(b.id)));
  if (opts.limit > 0) items = items.slice(0, opts.limit);

  const dir = resolve(OUT_ROOT, String(r));
  mkdirSync(dir, { recursive: true });
  console.log(`[equip-cards] rarity=${r}: ${items.length} cards -> ${dir}`);

  let nextIdx = 0;
  let downloaded = 0;
  let skipped = 0;
  let failed = 0;
  const succeeded = [];
  const t0 = performance.now();

  async function worker() {
    while (true) {
      const i = nextIdx++;
      if (i >= items.length) break;
      const it = items[i];
      const outPath = resolve(dir, `${it.id}.webp`);
      if (!opts.force && existsSync(outPath) && statSync(outPath).size > 0) {
        skipped++;
        succeeded.push({ id: it.id, no: it.no, name: it.name, rarity: it.rarity, tag: it.tag, flag: it.flag });
        continue;
      }
      try {
        let pngBytes;
        try {
          pngBytes = await fetchWithRetry(it.url, 3);
        } catch (err) {
          const fb = FALLBACK_URLS[it.id];
          if (!fb) throw err;
          pngBytes = await fetchWithRetry(fb, 3);
        }
        await convertPngToWebp(pngBytes, outPath, opts.quality);
        downloaded++;
        succeeded.push({ id: it.id, no: it.no, name: it.name, rarity: it.rarity, tag: it.tag, flag: it.flag });
      } catch (err) {
        failed++;
        console.error(`  [FAIL] r=${r} id=${it.id} (${it.name}): ${err.message}`);
      }
      const done = downloaded + skipped + failed;
      if (done % 50 === 0 || done === items.length) {
        const sec = ((performance.now() - t0) / 1000).toFixed(1);
        console.log(`  r=${r}: ${done}/${items.length} (dl=${downloaded} skip=${skipped} fail=${failed}, ${sec}s)`);
      }
    }
  }

  const workers = [];
  const n = Math.min(opts.jobs, Math.max(1, items.length));
  for (let w = 0; w < n; w++) workers.push(worker());
  await Promise.all(workers);

  succeeded.sort((a, b) => (a.no !== b.no ? a.no - b.no : a.id.localeCompare(b.id)));
  const metaPath = resolve(dir, "__meta__.json");
  writeFileSync(metaPath, JSON.stringify(succeeded), "utf8");
  const totalBytes = succeeded.reduce((sum, it) => {
    try { return sum + statSync(resolve(dir, `${it.id}.webp`)).size; } catch { return sum; }
  }, 0);
  console.log(`[equip-cards] r=${r} done: ok=${succeeded.length} fail=${failed} size=${(totalBytes / (1024 * 1024)).toFixed(2)} MiB`);
  if (failed > 0 && opts.limit === 0) {
    console.warn(`[equip-cards] WARNING: rarity=${r} had ${failed} failures`);
  }
}
