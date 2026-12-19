#!/usr/bin/env bun
/**
 * Generate compact FGO CN weekly mission & free quest data for TS flows.
 *
 * Sources (AGPL-3.0 compatible; recorded in THIRD_PARTY_NOTICES.md):
 *   - Chaldea Data (`https://data.chaldea.center/questPhases.{1..4}.json`)
 *   - Atlas Academy CN API (`https://api.atlasacademy.io/nice/CN/war/{id}` & `/export/CN/nice_master_mission.json`)
 *   - Condition mapping follows MaaFgo `tools/update_quest_data.py` & Chaldea `MissionSolver`.
 *
 * Run: bun games/fgo/tools/gen_mission_data.ts
 */
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";

const CHALDEA_HOST = "https://data.chaldea.center";
const ATLAS_HOST = "https://api.atlasacademy.io";

const root = resolve(import.meta.dir, "../../..");
const outTsPath = join(root, "games/fgo/flows/_shared/data/mission_data.ts");

// Exact mapping verified against games/fgo/tables/places.tsv & templates/map/entrance/*.png
const WAR_TO_CHAPTER: Record<number, string> = {
  100: "1-0",
  101: "1-1",
  102: "1-2",
  103: "1-3",
  104: "1-4",
  105: "1-5",
  106: "1-6",
  107: "1-7",
  201: "2-0",
  202: "2-1",
  203: "2-2",
  204: "2-3",
  301: "3-0",
  302: "3-1",
  303: "3-2",
  304: "3-3",
  305: "3-4",
  306: "3-5",
  308: "3-6",
  311: "3-7",
  307: "4-0",
  310: "4-1",
};

const TRAIT_CLASS_MAP: Record<number, number> = {
  100: 1, // Saber
  101: 3, // Lancer
  102: 2, // Archer
  103: 4, // Rider
  104: 5, // Caster
  105: 6, // Assassin
  106: 7, // Berserker
  107: 9, // Ruler
  108: 8, // Shielder
  109: 10, // Avenger
  110: 11, // AlterEgo
  111: 12, // MoonCancer
  112: 13, // Foreigner
  113: 14, // Pretender
};

const COND_TYPE_MAP: Record<number, string> = {
  1: "trait", // enemyKillNum (AND)
  2: "trait", // enemyIndividualityKillNum (OR)
  6: "enemy",
  7: "enemy",
  9: "quest",
  10: "quest",
  13: "trait", // allIndividualityInEnemyKillNum (AND)
  14: "enemyClass",
  15: "servantClass",
  16: "enemyNotServantClass",
  24: "quest",
  28: "questTrait",
};

const KEEP_FIXED_TRAITS = new Set([1000, 2666]);

interface RawTrait { id?: number }
interface RawEnemy {
  svt?: { id?: number };
  traits?: (RawTrait | number)[];
  deck?: string;
}
interface RawQuestPhase {
  id: number;
  name?: string;
  type?: string;
  consume?: number;
  afterClear?: string;
  spotId?: number;
  warId?: number;
  individuality?: (RawTrait | number)[];
  stages?: { enemies?: RawEnemy[] }[];
}
interface RawWar {
  id: number;
  name?: string;
  longName?: string;
  spots?: {
    id: number;
    name?: string;
    quests?: { id: number; name?: string; type?: string; afterClear?: string }[];
  }[];
}
interface RawMissionCondDetail {
  missionCondType?: number;
  targetIds?: number[];
}
interface RawMissionCond {
  missionProgressType?: string;
  condType?: string;
  conditionMessage?: string;
  targetNum?: number;
  details?: RawMissionCondDetail[];
}
interface RawEventMission {
  id?: number;
  name?: string;
  conds?: RawMissionCond[];
}
interface RawMasterMission {
  id?: number;
  startedAt?: number;
  endedAt?: number;
  missions?: RawEventMission[];
}

export interface MissionCondCompact {
  /** trait | enemy | enemyClass | servantClass | enemyNotServantClass | quest | questTrait */
  t: string;
  ids: number[];
  a?: 1; // useAnd
}

export interface MissionRuleCompact {
  /** Normalized description template (counts replaced or original text). */
  d: string;
  n: number;
  c: MissionCondCompact[];
  ca?: 1; // condAnd
}

function normalizeDate(sec: number | undefined): string {
  if (!sec || !Number.isFinite(sec)) return "";
  return new Date(sec * 1000).toISOString().slice(0, 10);
}

function stripRichText(raw: string): string {
  return raw
    .replace(/\[[0-9A-Fa-f]{6}\]/g, "")
    .replace(/\[-\]/g, "")
    .replace(/\s+/g, "")
    .trim();
}

function normDescKey(raw: string): string {
  return stripRichText(raw)
    .replace(/【[^】]*】/g, "")
    .replace(/[（(][^）)]*[）)]/g, "")
    .replace(/[『』「」《》〈〉"'“”‘’·、，。！？!?,.:：；;\-—]/g, "")
    .replace(/[殺杀]/g, "暗")
    .replace(/\d+/g, "#");
}

function extractTraitIds(list: (RawTrait | number)[] | undefined): number[] {
  if (!list) return [];
  const out: number[] = [];
  for (const item of list) {
    const id = typeof item === "number" ? item : item?.id;
    if (typeof id === "number" && Number.isFinite(id)) out.push(id);
  }
  return out;
}

function extractClassId(traits: number[]): number {
  for (const tid of traits) {
    const cid = TRAIT_CLASS_MAP[tid];
    if (cid) return cid;
  }
  return 0;
}

async function fetchJson<T>(url: string): Promise<T> {
  const res = await fetch(url, { headers: { "User-Agent": "fgo-next/1.0" } });
  if (!res.ok) throw new Error(`HTTP ${res.status} for ${url}`);
  return (await res.json()) as T;
}

function parseEventMission(em: RawEventMission): MissionRuleCompact | null {
  for (const cond of em.conds ?? []) {
    if (cond.missionProgressType !== "clear") continue;
    if (cond.condType !== "missionConditionDetail") continue;
    const details = cond.details ?? [];
    if (details.length === 0) continue;
    const conds: MissionCondCompact[] = [];
    for (const d of details) {
      const mct = d.missionCondType ?? 0;
      const t = COND_TYPE_MAP[mct];
      if (!t) continue;
      const ids = (d.targetIds ?? []).filter((x) => typeof x === "number");
      if (t === "quest" && ids.length === 1 && ids[0] === 0) continue;
      if (ids.length === 0) continue;
      const c: MissionCondCompact = { t, ids };
      if (t === "trait" && (mct === 1 || mct === 13)) c.a = 1;
      conds.push(c);
    }
    if (conds.length > 0) {
      const desc = stripRichText(cond.conditionMessage || em.name || "");
      const count = cond.targetNum ?? 0;
      if (!desc || count <= 0) return null;
      return { d: desc, n: count, c: conds };
    }
  }
  return null;
}

async function main() {
  console.log("1. Fetching Atlas CN master missions...");
  const rawMissions = await fetchJson<RawMasterMission[]>(`${ATLAS_HOST}/export/CN/nice_master_mission.json`);

  const referencedTraits = new Set<number>(KEEP_FIXED_TRAITS);
  const referencedQuestTraits = new Set<number>();
  const patternMap = new Map<string, MissionRuleCompact>();
  let weekCount = 0;

  for (const mm of rawMissions) {
    const id = mm.id ?? 0;
    const start = normalizeDate(mm.startedAt);
    const end = normalizeDate(mm.endedAt);
    if (id === 10001) continue; // permanent novice missions
    if (end.startsWith("2037-")) continue; // placeholder JP entries
    // Focus on weekly master missions (100xxx).
    if (id < 100000 || id >= 200000) continue;
    let hasRule = false;
    for (const em of mm.missions ?? []) {
      const parsed = parseEventMission(em);
      if (!parsed) continue;
      hasRule = true;
      for (const c of parsed.c) {
        if (c.t === "trait") {
          for (const tid of c.ids) referencedTraits.add(tid);
        } else if (c.t === "questTrait") {
          for (const tid of c.ids) referencedQuestTraits.add(tid);
        }
      }
      // Keep canonical pattern keyed by description with numbers normalized.
      // Same description semantics always share identical conds in weekly missions.
      const key = normDescKey(parsed.d);
      if (!patternMap.has(key)) {
        patternMap.set(key, parsed);
      }
    }
    if (hasRule && start) weekCount++;
  }
  console.log(
    `   weekly sets=${weekCount}, unique patterns=${patternMap.size}, refTraits=${referencedTraits.size}, refQuestTraits=${referencedQuestTraits.size}`,
  );

  console.log("2. Fetching Chaldea questPhases.1..4.json...");
  const phaseArrays = await Promise.all(
    [1, 2, 3, 4].map((i) => fetchJson<RawQuestPhase[]>(`${CHALDEA_HOST}/questPhases.${i}.json`)),
  );
  const freeRaw = phaseArrays
    .flat()
    .filter((q) => q.afterClear === "repeatLast" && q.type === "free" && (q.warId ?? 9999) < 500 && (q.consume ?? 0) > 0 && q.stages?.length);
  console.log(`   free main quests=${freeRaw.length}`);

  console.log("3. Fetching Atlas CN war metadata for Chinese names & spot ordering...");
  const warIds = Object.keys(WAR_TO_CHAPTER).map(Number);
  const warMap = new Map<number, { spotIdx: Map<number, number>; spotName: Map<number, string>; questName: Map<number, string>; warName: string }>();
  await Promise.all(
    warIds.map(async (wid) => {
      const w = await fetchJson<RawWar>(`${ATLAS_HOST}/nice/CN/war/${wid}`);
      const spotIdx = new Map<number, number>();
      const spotName = new Map<number, string>();
      const questName = new Map<number, string>();
      const freeSpots = (w.spots ?? []).filter((s) =>
        (s.quests ?? []).some((q) => q.afterClear === "repeatLast" && q.type === "free"),
      );
      freeSpots.forEach((s, idx) => {
        spotIdx.set(s.id, idx);
        spotName.set(s.id, s.name ?? "");
        for (const q of s.quests ?? []) {
          if (q.name) questName.set(q.id, q.name);
        }
      });
      warMap.set(wid, {
        spotIdx,
        spotName,
        questName,
        warName: (w.longName && w.longName !== "-" ? w.longName : w.name) ?? `War${wid}`,
      });
    }),
  );

  // Build compact free quests array: keep only referenced traits, merge identical enemies.
  interface CompactQuest {
    id: number;
    ch: string; // e.g. "1-0"
    pl: string; // e.g. "1-0-0"
    ap: number;
    n: string; // "spot · quest" or quest CN name
    ind?: number[]; // filtered quest traits
    /** Grouped enemy tuples: [svtId, classId, count, filteredTraits] */
    e: [number, number, number, number[]][];
  }

  const quests: CompactQuest[] = [];
  for (const q of freeRaw) {
    const wid = q.warId ?? 0;
    const ch = WAR_TO_CHAPTER[wid];
    if (!ch) continue; // skip wars without entrance/places mapping yet
    const wm = warMap.get(wid);
    if (!wm || q.spotId == null) continue;
    const sidx = wm.spotIdx.get(q.spotId);
    if (sidx == null) continue;
    const pl = `${ch}-${sidx}`;
    const qName = wm.questName.get(q.id) || q.name || String(q.id);
    const sName = wm.spotName.get(q.spotId) || "";
    const label = sName && sName !== qName ? `${sName}·${qName}` : qName;

    const ind = extractTraitIds(q.individuality)
      .filter((t) => referencedQuestTraits.has(t))
      .sort((a, b) => a - b);

    const enemyAgg = new Map<string, [number, number, number, number[]]>();
    for (const stage of q.stages ?? []) {
      for (const en of stage.enemies ?? []) {
        if (en.deck && en.deck !== "enemy") continue;
        const allTraits = extractTraitIds(en.traits);
        const classId = extractClassId(allTraits);
        const svtId = en.svt?.id ?? 0;
        const traits = Array.from(new Set(allTraits.filter((t) => referencedTraits.has(t)))).sort((a, b) => a - b);
        const sig = `${svtId}|${classId}|${traits.join(",")}`;
        const prev = enemyAgg.get(sig);
        if (prev) prev[2] += 1;
        else enemyAgg.set(sig, [svtId, classId, 1, traits]);
      }
    }

    const entry: CompactQuest = {
      id: q.id,
      ch,
      pl,
      ap: q.consume ?? 0,
      n: label,
      e: Array.from(enemyAgg.values()),
    };
    if (ind.length > 0) entry.ind = ind;
    quests.push(entry);
  }

  quests.sort((a, b) => a.ap - b.ap || a.id - b.id);

  // Verify Fuyuki X-A mapping sanity.
  const fuyuki0 = quests.find((q) => q.pl === "1-0-0");
  console.log(`   mapped navigable quests=${quests.length}; 1-0-0=${fuyuki0 ? `${fuyuki0.id} ${fuyuki0.n} (${fuyuki0.ap} AP)` : "MISSING!"}`);

  const patterns = Array.from(patternMap.entries())
    .sort((a, b) => a[0].localeCompare(b[0]))
    .map(([k, v]) => [k, v.d, v.c] as [string, string, MissionCondCompact[]]);

  const jsonQuests = JSON.stringify(quests);
  const jsonPatterns = JSON.stringify(patterns);

  const ts = `// Generated by \`bun games/fgo/tools/gen_mission_data.ts\`.
// Sources: Chaldea Data (questPhases) + Atlas Academy CN API (nice_master_mission, nice/CN/war).
// Condition semantics follow MaaFgo / Chaldea MissionSolver (AGPL-3.0). See THIRD_PARTY_NOTICES.md.
// DO NOT EDIT MANUALLY.

export interface MissionCondCompact {
  /** trait | enemy | enemyClass | servantClass | enemyNotServantClass | quest | questTrait */
  readonly t: string;
  readonly ids: readonly number[];
  /** 1 = AND across ids; omitted = OR */
  readonly a?: 1;
}

export interface MissionQuestCompact {
  readonly id: number;
  /** Chapter key matching map/entrance/<ch>.png (e.g. "1-0"). */
  readonly ch: string;
  /** Place path matching places_data.ts (e.g. "1-0-0"). */
  readonly pl: string;
  /** Base AP cost (nominal; runtime UI AP still takes precedence). */
  readonly ap: number;
  readonly n: string;
  readonly ind?: readonly number[];
  /** Grouped enemies: [svtId, classId, count, filteredTraits] */
  readonly e: readonly (readonly [number, number, number, readonly number[]])[];
}

/** [normalizedDescKey, sampleDescription, conditions] */
export const MISSION_PATTERNS: readonly (readonly [string, string, readonly MissionCondCompact[]])[] = ${jsonPatterns};

export const FREE_QUESTS: readonly MissionQuestCompact[] = ${jsonQuests};
`;

  mkdirSync(dirname(outTsPath), { recursive: true });
  writeFileSync(outTsPath, ts, "utf8");
  console.log(`4. Wrote ${outTsPath} (${ts.length} bytes; patterns=${jsonPatterns.length} B, quests=${jsonQuests.length} B)`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
