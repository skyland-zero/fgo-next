import type { PageHitInfo } from "./collection_count";

// 列表直读从者数值（等级/牵绊等级/宝具等级）的纯逻辑与检查点 v2。
// 不依赖模板/OCR/native；供 bag_scan 合并三趟排序扫描结果与断点续扫。

export type StatMode = "level" | "bond" | "np";
export const STAT_MODES: readonly StatMode[] = ["level", "bond", "np"];

export interface ServantStatEntry {
  id: string;
  collection_no: number;
  name: string;
  class: string;
  rarity: number;
  copies: number;
  score: number;
  template: string;
  level?: number;
  level_cap?: number;
  bond_level?: number;
  np_level?: number;
}

export interface StatCheckpoint {
  version: 2;
  modes: Record<StatMode, boolean>;
  entries: Record<string, ServantStatEntry>;
}

export function emptyStatCheckpoint(): StatCheckpoint {
  return { version: 2, modes: { level: false, bond: false, np: false }, entries: {} };
}

function asFiniteInt(v: unknown): number | undefined {
  if (typeof v !== "number" || !isFinite(v)) return undefined;
  return Math.trunc(v);
}

export function loadStatCheckpoint(raw: string | null): { cp: StatCheckpoint; entries: number; legacyIgnored: boolean } {
  const cp = emptyStatCheckpoint();
  if (!raw) return { cp, entries: 0, legacyIgnored: false };
  try {
    const parsed = JSON.parse(raw) as Record<string, unknown>;
    if (!parsed || typeof parsed !== "object") return { cp, entries: 0, legacyIgnored: false };
    if (parsed.version !== 2) return { cp, entries: 0, legacyIgnored: true };
    const modes = parsed.modes as Record<string, unknown> | undefined;
    if (modes && typeof modes === "object") {
      cp.modes.level = modes.level === true;
      cp.modes.bond = modes.bond === true;
      cp.modes.np = modes.np === true;
    }
    const rawEntries = parsed.entries as Record<string, unknown> | undefined;
    if (rawEntries && typeof rawEntries === "object") {
      for (const [id, v] of Object.entries(rawEntries)) {
        if (!v || typeof v !== "object") continue;
        const o = v as Record<string, unknown>;
        if (!id) continue;
        const e: ServantStatEntry = {
          id,
          collection_no: asFiniteInt(o.collection_no) ?? 0,
          name: typeof o.name === "string" ? o.name : "",
          class: typeof o.class === "string" ? o.class : "",
          rarity: asFiniteInt(o.rarity) ?? 0,
          copies: Math.max(0, asFiniteInt(o.copies) ?? 0),
          score: typeof o.score === "number" && isFinite(o.score) ? o.score : 0,
          template: typeof o.template === "string" ? o.template : "",
        };
        const lv = asFiniteInt(o.level);
        const lvCap = asFiniteInt(o.level_cap);
        const bond = asFiniteInt(o.bond_level);
        const np = asFiniteInt(o.np_level);
        if (lv !== undefined && lv > 0) e.level = lv;
        if (lvCap !== undefined && lvCap > 0) e.level_cap = lvCap;
        if (bond !== undefined && bond >= 0) e.bond_level = bond;
        if (np !== undefined && np > 0) e.np_level = np;
        cp.entries[id] = e;
      }
    }
    return { cp, entries: Object.keys(cp.entries).length, legacyIgnored: false };
  } catch (e) {
    return { cp, entries: 0, legacyIgnored: false };
  }
}

export function mergeLabeledHit(entries: Record<string, ServantStatEntry>, hit: PageHitInfo, mode: StatMode): boolean {
  if (!hit.id || hit.labelOk !== true) return false;
  let e = entries[hit.id];
  if (!e) {
    e = {
      id: hit.id,
      collection_no: hit.collectionNo ?? 0,
      name: hit.name ?? "",
      class: hit.className ?? "",
      rarity: hit.rarity ?? 0,
      copies: 0,
      score: hit.score ?? 0,
      template: hit.template ?? "",
    };
    entries[hit.id] = e;
  }
  if (mode === "level") {
    if (typeof hit.level !== "number" || typeof hit.levelCap !== "number") return false;
    e.level = Math.max(e.level ?? 0, hit.level);
    e.level_cap = Math.max(e.level_cap ?? 0, hit.levelCap);
    return true;
  }
  if (mode === "bond") {
    if (typeof hit.bondLevel !== "number") return false;
    e.bond_level = Math.max(e.bond_level ?? 0, hit.bondLevel);
    return true;
  }
  if (typeof hit.npLevel !== "number") return false;
  e.np_level = Math.max(e.np_level ?? 0, hit.npLevel);
  return true;
}

export function entryComplete(e: ServantStatEntry | undefined): boolean {
  if (!e) return false;
  return (
    typeof e.level === "number" && e.level >= 1 && e.level <= 120 &&
    typeof e.level_cap === "number" && e.level_cap >= 1 && e.level_cap <= 120 &&
    e.level <= e.level_cap &&
    typeof e.bond_level === "number" && e.bond_level >= 0 && e.bond_level <= 15 &&
    typeof e.np_level === "number" && e.np_level >= 1 && e.np_level <= 5
  );
}

export function hasModeValue(e: ServantStatEntry | undefined, mode: StatMode): boolean {
  if (!e) return false;
  if (mode === "level") return typeof e.level === "number" && typeof e.level_cap === "number";
  if (mode === "bond") return typeof e.bond_level === "number";
  return typeof e.np_level === "number";
}
