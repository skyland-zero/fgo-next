#!/usr/bin/env node
/**
 * 离线生成 FGO 国服导航单文件二进制表：games/fgo/tables/nav/world_nav.fnav
 *
 * 数据源：Atlas Academy CN `export/CN/nice_war.json`
 * 格式：FNAV v2（小端，头部 12B + gzip-9 流；全局字符串池 + 差分 zigzag varint）
 *   - 实测全量 231 wars / 5,209 spots / 15,353 quests：~225 KB 落盘（比 JSON.gz 小 ~65 KB，比逐 war 分块小 ~245 KB）
 *   - Zig 侧（games/fgo/core/nav_world.zig）首次查询懒加载一次线性解码，建有序 wars / quest_index 表，
 *     后续所有查询均为 O(log N) 二分，启动期零内存/零 IO 开销。
 *
 * 用法：
 *   node games/fgo/tools/gen_world_nav.mjs
 *   node games/fgo/tools/gen_world_nav.mjs --input nice_war.json --out games/fgo/tables/nav/world_nav.fnav
 */
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const ATLAS_CN_WAR_URL = "https://api.atlasacademy.io/export/CN/nice_war.json";
const SCRIPT_DIR = path.dirname(fileURLToPath(import.meta.url));
const DEFAULT_OUT = path.resolve(SCRIPT_DIR, "../tables/nav/world_nav.fnav");

const MAGIC = Buffer.from("FNAV", "ascii");
const VERSION = 2;

// War flags
const WF_UNRELEASED_CN = 1 << 0;
const WF_HAS_2D_MAP = 1 << 1;
const WF_BLANK_EARTH = 1 << 2;
const WF_HAS_FREE_QUEST = 1 << 3;
const WF_IS_EVENT = 1 << 4;
const WF_MAIN_SCENARIO = 1 << 5;

// Map flags
const MF_HAS_IMAGE = 1 << 0;

// Spot flags
const SF_BLANK_EARTH = 1 << 0;
const SF_GEO_DEG1000 = 1 << 1;
const SF_DUP_NAME_ON_MAP = 1 << 2;

// Quest flags
const QF_RAID = 1 << 0;
const QF_NO_CONTINUE = 1 << 1;
const QF_HIGH_DIFF = 1 << 2;
const QF_GRAND = 1 << 3;

const QTYPE_CODE = {
  main: 0,
  free: 1,
  event: 2,
  friendship: 3,
  heroBallad: 4,
  warBoard: 5,
};

const AFTER_CLEAR_CODE = {
  close: 0,
  repeatFirst: 1,
  repeatLast: 2,
  resetInterval: 3,
};

function parseArgs(argv) {
  let input = null;
  let out = DEFAULT_OUT;
  for (let i = 2; i < argv.length; i++) {
    if (argv[i] === "--input" && argv[i + 1]) input = path.resolve(argv[++i]);
    else if (argv[i] === "--out" && argv[i + 1]) out = path.resolve(argv[++i]);
    else if (argv[i] === "--help" || argv[i] === "-h") {
      console.log("Usage: node gen_world_nav.mjs [--input nice_war.json] [--out world_nav.fnav]");
      process.exit(0);
    }
  }
  return { input, out };
}

function cleanText(raw) {
  if (typeof raw !== "string") return "";
  return raw.replace(/\r/g, "").replace(/\n+/g, " ").replace(/\t+/g, " ").trim();
}

function clampI32(v) {
  if (!Number.isFinite(v)) return 0;
  return Math.max(-2147483648, Math.min(2147483647, Math.round(v)));
}

function parseRecommendLv(raw) {
  if (typeof raw === "number" && Number.isFinite(raw) && raw > 0) return Math.min(65535, Math.round(raw));
  if (typeof raw === "string") {
    const m = raw.match(/\d+/);
    if (m) return Math.min(65535, Number.parseInt(m[0], 10));
  }
  return 0;
}

class VarintWriter {
  constructor() {
    this.bytes = [];
  }
  u(v) {
    let x = v >>> 0;
    while (x >= 0x80) {
      this.bytes.push((x & 0x7f) | 0x80);
      x >>>= 7;
    }
    this.bytes.push(x);
  }
  s(v) {
    const i = clampI32(v) | 0;
    const z = ((i << 1) ^ (i >> 31)) >>> 0;
    this.u(z);
  }
  toBuffer() {
    return Buffer.from(this.bytes);
  }
}

class GlobalStringPool {
  constructor() {
    this.map = new Map();
    this.chunks = [];
    this.lens = [];
    this.totalBytes = 0;
  }
  intern(raw) {
    const s = cleanText(raw);
    if (!s) return 0;
    const existing = this.map.get(s);
    if (existing !== undefined) return existing;
    const buf = Buffer.from(s, "utf8");
    const id = this.lens.length + 1; // 0 reserved for ""
    this.map.set(s, id);
    this.chunks.push(buf);
    this.lens.push(buf.length);
    this.totalBytes += buf.length;
    return id;
  }
}

function extractAliases(spot, primaryName) {
  const seen = new Set();
  if (primaryName) seen.add(primaryName);
  const out = [];
  for (const add of spot.spotAdds ?? []) {
    if (add?.overrideType !== "name") continue;
    const txt = cleanText(add.targetText);
    if (!txt || seen.has(txt)) continue;
    seen.add(txt);
    out.push(txt);
  }
  return out;
}

function computeWarFlags(war) {
  const wflags = Array.isArray(war.flags) ? war.flags : [];
  const maps = Array.isArray(war.maps) ? war.maps : [];
  const spots = Array.isArray(war.spots) ? war.spots : [];
  let flags = 0;
  if (war.id === 401) flags |= WF_BLANK_EARTH;
  if (wflags.includes("isEvent")) flags |= WF_IS_EVENT;
  if (wflags.includes("mainScenario")) flags |= WF_MAIN_SCENARIO;
  if (maps.some((m) => (m?.mapImageW ?? 0) > 0 && (m?.mapImageH ?? 0) > 0 && !!m?.mapImage)) {
    flags |= WF_HAS_2D_MAP;
  }
  if (spots.some((s) => (s.quests ?? []).some((q) => q?.type === "free"))) {
    flags |= WF_HAS_FREE_QUEST;
  }
  if (war.id < 1000 && spots.length === 0 && (maps.length > 0 || wflags.includes("mainScenario"))) {
    flags |= WF_UNRELEASED_CN;
  }
  return flags;
}

async function loadWars(inputPath) {
  if (inputPath) return JSON.parse(fs.readFileSync(inputPath, "utf8"));
  console.log(`fetching ${ATLAS_CN_WAR_URL} ...`);
  const res = await fetch(ATLAS_CN_WAR_URL, {
    headers: { "User-Agent": "fgo-next-nav-builder/2.0" },
  });
  if (!res.ok) throw new Error(`HTTP ${res.status} fetching nice_war.json`);
  return await res.json();
}

function verifyPayload(rawBuf) {
  let pos = 0;
  const readU = () => {
    let shift = 0;
    let res = 0;
    while (true) {
      if (pos >= rawBuf.length) throw new Error("EOF in varint");
      const b = rawBuf[pos++];
      res |= (b & 0x7f) << shift;
      if ((b & 0x80) === 0) return res >>> 0;
      shift += 7;
      if (shift > 35) throw new Error("varint overflow");
    }
  };
  const readS = () => {
    const z = readU();
    return ((z >>> 1) ^ -(z & 1)) | 0;
  };

  const strCount = readU();
  const strDataLen = readU();
  const strLens = new Array(strCount);
  for (let i = 0; i < strCount; i++) strLens[i] = readU();
  const strStart = pos;
  pos += strDataLen;
  if (pos > rawBuf.length) throw new Error("string pool truncated");
  const getStr = (sid) => {
    if (sid === 0) return "";
    let off = strStart;
    for (let i = 0; i < sid - 1; i++) off += strLens[i];
    return rawBuf.subarray(off, off + strLens[sid - 1]).toString("utf8");
  };

  const warCount = readU();
  let prevWid = 0;
  let spotsChecked = 0;
  let questsChecked = 0;
  let foundFuyuki = false;
  let foundOc4 = false;
  for (let wi = 0; wi < warCount; wi++) {
    const wid = prevWid + readU();
    prevWid = wid;
    const _parent = readU();
    const wflags = readU();
    const nameSid = readU();
    const _longNameSid = readU();
    const mapCount = readU();
    let pmid = 0;
    for (let mi = 0; mi < mapCount; mi++) {
      pmid += readS();
      const _mw = readU();
      const _mh = readU();
      const _mf = readU();
    }
    const spotCount = readU();
    let psid = 0, pmap = 0, px = 0, py = 0;
    for (let si = 0; si < spotCount; si++) {
      psid += readS();
      pmap += readS();
      px += readS();
      py += readS();
      const _sf = readU();
      const _sname = readU();
      const ac = readU();
      for (let ai = 0; ai < ac; ai++) readU();
      const qc = readU();
      let pqid = 0;
      for (let qi = 0; qi < qc; qi++) {
        pqid += readS();
        const _qn = readU();
        const _c = readS();
        const _cid = readU();
        const _csid = readU();
        const _rlv = readU();
        const _qf = readU();
        const _qa = readU();
        const pc = readU();
        let pp = 0;
        for (let pi = 0; pi < pc; pi++) pp += readS();
        questsChecked++;
      }
      spotsChecked++;
    }
    const roadCount = readU();
    let rmid = 0, rsrc = 0, rdst = 0;
    for (let ri = 0; ri < roadCount; ri++) {
      rmid += readS();
      rsrc += readS();
      rdst += readS();
    }
    if (wid === 100 && getStr(nameSid).includes("特异点")) foundFuyuki = true;
    if (wid === 405 && (wflags & WF_HAS_2D_MAP) !== 0) foundOc4 = true;
  }
  if (pos !== rawBuf.length) throw new Error(`trailing bytes: ${rawBuf.length - pos}`);
  if (!foundFuyuki || !foundOc4) throw new Error("sanity check failed for war 100 / 405");
  return { warCount, strCount, spotsChecked, questsChecked };
}

async function main() {
  const { input, out } = parseArgs(process.argv);
  const wars = await loadWars(input);
  if (!Array.isArray(wars) || wars.length === 0) {
    throw new Error("Invalid nice_war.json: expected non-empty array");
  }
  wars.sort((a, b) => (a.id >>> 0) - (b.id >>> 0));

  const pool = new GlobalStringPool();
  const bodyW = new VarintWriter();
  let totalMaps = 0;
  let totalSpots = 0;
  let totalAliases = 0;
  let totalQuests = 0;
  let totalRoads = 0;
  let dupSpots = 0;

  bodyW.u(wars.length);
  let prevWid = 0;
  for (const war of wars) {
    const wid = war.id >>> 0;
    const wflags = computeWarFlags(war);
    const warName = cleanText(war.name);
    const isBlankEarth = (wflags & WF_BLANK_EARTH) !== 0;
    const isGrandWar = warName.startsWith("冠位戴冠战");
    const maps = Array.isArray(war.maps) ? war.maps : [];
    const spots = Array.isArray(war.spots) ? war.spots : [];
    const roads = Array.isArray(war.spotRoads) ? war.spotRoads : [];

    bodyW.u(wid - prevWid);
    prevWid = wid;
    bodyW.u((war.parentWarId ?? 0) >>> 0);
    bodyW.u(wflags);
    bodyW.u(pool.intern(warName));
    bodyW.u(pool.intern(war.longName));

    bodyW.u(maps.length);
    let pmid = 0;
    for (const m of maps) {
      const mid = (m.id ?? 0) | 0;
      bodyW.s(mid - pmid);
      pmid = mid;
      bodyW.u(m.mapImageW ?? 0);
      bodyW.u(m.mapImageH ?? 0);
      bodyW.u(m.mapImage ? MF_HAS_IMAGE : 0);
      totalMaps++;
    }

    const mapNameCount = new Map();
    const prepared = spots.map((s) => {
      const primary = cleanText(s.name);
      const aliases = extractAliases(s, primary);
      const mapId = (s.mapId ?? 0) | 0;
      const keys = [primary, ...aliases].filter(Boolean);
      for (const k of keys) {
        const ck = `${mapId}\0${k}`;
        mapNameCount.set(ck, (mapNameCount.get(ck) ?? 0) + 1);
      }
      return { s, primary, aliases, mapId, keys };
    });

    bodyW.u(prepared.length);
    let psid = 0, pmap = 0, px = 0, py = 0;
    const coordScale = isBlankEarth ? 1000 : 10;
    for (const { s, primary, aliases, mapId, keys } of prepared) {
      const sid = s.id | 0;
      bodyW.s(sid - psid); psid = sid;
      bodyW.s(mapId - pmap); pmap = mapId;
      const x = clampI32((s.x ?? 0) * coordScale);
      const y = clampI32((s.y ?? 0) * coordScale);
      bodyW.s(x - px); px = x;
      bodyW.s(y - py); py = y;

      let sf = 0;
      if (s.blankEarth === true) sf |= SF_BLANK_EARTH;
      if (isBlankEarth) sf |= SF_GEO_DEG1000;
      if (keys.some((k) => (mapNameCount.get(`${mapId}\0${k}`) ?? 0) > 1)) {
        sf |= SF_DUP_NAME_ON_MAP;
        dupSpots++;
      }
      bodyW.u(sf);
      bodyW.u(pool.intern(primary));
      bodyW.u(aliases.length);
      for (const al of aliases) {
        bodyW.u(pool.intern(al));
        totalAliases++;
      }

      const qs = Array.isArray(s.quests) ? s.quests : [];
      bodyW.u(qs.length);
      let pqid = 0;
      for (const q of qs) {
        const qid = q.id | 0;
        bodyW.s(qid - pqid); pqid = qid;
        const qName = cleanText(q.name);
        bodyW.u(pool.intern(qName));
        bodyW.s(q.consumeType === "ap" ? clampI32(q.consume ?? 0) : -1);
        bodyW.u((q.chapterId ?? 0) >>> 0);
        bodyW.u((q.chapterSubId ?? 0) >>> 0);
        const recLv = parseRecommendLv(q.recommendLv);
        bodyW.u(recLv);
        const qfl = Array.isArray(q.flags) ? q.flags : [];
        let qf = 0;
        if (qfl.includes("raid") && q.afterClear === "repeatLast") qf |= QF_RAID;
        if (qfl.includes("noContinue")) qf |= QF_NO_CONTINUE;
        if (recLv >= 90 || qName.includes("高难")) qf |= QF_HIGH_DIFF;
        if (isGrandWar && qName.startsWith("冠位钻研战")) qf |= QF_GRAND;
        bodyW.u(qf);
        const qt = QTYPE_CODE[q.type] ?? 9;
        const ac = AFTER_CLEAR_CODE[q.afterClear] ?? 9;
        bodyW.u((qt & 0x0f) | ((ac & 0x0f) << 4));

        const pre = [];
        for (const rc of q.releaseConditions ?? []) {
          if (rc?.type === "questClear" && (rc.targetId ?? 0) > 0) {
            const tid = rc.targetId | 0;
            if (!pre.includes(tid)) pre.push(tid);
          }
        }
        bodyW.u(pre.length);
        let pp = 0;
        for (const tid of pre) {
          bodyW.s(tid - pp);
          pp = tid;
        }
        totalQuests++;
      }
      totalSpots++;
    }

    bodyW.u(roads.length);
    let rmid = 0, rsrc = 0, rdst = 0;
    for (const r of roads) {
      const mid = (r.mapId ?? 0) | 0;
      const src = (r.srcSpotId ?? 0) | 0;
      const dst = (r.dstSpotId ?? 0) | 0;
      bodyW.s(mid - rmid); rmid = mid;
      bodyW.s(src - rsrc); rsrc = src;
      bodyW.s(dst - rdst); rdst = dst;
      totalRoads++;
    }
  }

  const strHeaderW = new VarintWriter();
  strHeaderW.u(pool.lens.length);
  strHeaderW.u(pool.totalBytes);
  for (const l of pool.lens) strHeaderW.u(l);

  const payload = Buffer.concat([
    strHeaderW.toBuffer(),
    Buffer.concat(pool.chunks, pool.totalBytes),
    bodyW.toBuffer(),
  ]);

  const chk = verifyPayload(payload);
  const comp = zlib.gzipSync(payload, { level: 9 });

  const header = Buffer.allocUnsafe(12);
  MAGIC.copy(header, 0);
  header.writeUInt16LE(VERSION, 4);
  header.writeUInt16LE(0, 6);
  header.writeUInt32LE(payload.length, 8);

  const finalBuf = Buffer.concat([header, comp]);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, finalBuf);

  console.log(`wrote ${out}`);
  console.log(`  size on disk   : ${(finalBuf.length / 1024).toFixed(1)} KB (${finalBuf.length} bytes, raw ${(payload.length / 1024).toFixed(1)} KB)`);
  console.log(`  strings        : ${chk.strCount} (${(pool.totalBytes / 1024).toFixed(1)} KB utf8)`);
  console.log(`  wars/maps      : ${chk.warCount} wars, ${totalMaps} maps`);
  console.log(`  spots/aliases  : ${totalSpots} spots, ${totalAliases} aliases, ${dupSpots} dup-name spots`);
  console.log(`  quests/roads   : ${totalQuests} quests, ${totalRoads} roads`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
