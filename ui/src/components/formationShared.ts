// 编队页共享常量与纯函数（归一化 / 校验 / 默认值）。

import type {
  EquipCatalogItem,
  Formation,
  FormationPreset,
  FormationSlot,
  MysticCodeSkillMeta,
  ServantCatalogItem,
} from "../types";

export const SMART_SLOT = 10;
const SUPPORT_DEFAULT_INDEX = 2;
export const POSITION_LABELS = ["第一", "第二", "第三", "第四", "第五", "第六"];
export const CARD_INDICES = [0, 1, 2, 3, 4, 5];
export const EMPTY_SLOT: FormationSlot = { servant_id: "", equip_id: "", support: false };

function emptySlots(): FormationSlot[] {
  const slots: FormationSlot[] = [];
  for (let i = 0; i < 6; i++) {
    slots.push({
      servant_id: "",
      equip_id: "",
      support: i === SUPPORT_DEFAULT_INDEX,
    });
  }
  return slots;
}

export function defaultFormation(slot: number): Formation {
  return {
    slot,
    name: slot === SMART_SLOT ? "智能编队" : `编队 ${slot}`,
    preset_id: "",
    mystic_code_id: 0,
    slots: emptySlots(),
  };
}

export function cloneSlot(s: FormationSlot): FormationSlot {
  return {
    servant_id: String(s.servant_id ?? ""),
    equip_id: String(s.equip_id ?? ""),
    support: Boolean(s.support),
  };
}

export function cloneFormation(f: Formation): Formation {
  const mcRaw = Number(f.mystic_code_id ?? 0);
  return {
    slot: Number(f.slot) || 1,
    name: String(f.name ?? "").trim() || (Number(f.slot) === SMART_SLOT ? "智能编队" : `编队 ${Number(f.slot) || 1}`),
    preset_id: String(f.preset_id ?? "").trim().slice(0, 64),
    mystic_code_id: Number.isFinite(mcRaw) && mcRaw > 0 ? Math.trunc(mcRaw) : 0,
    slots: Array.from({ length: 6 }, (_, i) => {
      const raw = f.slots?.[i];
      return raw ? cloneSlot(raw) : { servant_id: "", equip_id: "", support: false };
    }),
  };
}

export function sanitizeFileNamePart(raw: string): string {
  const cleaned = raw.trim().replace(/[\\/:*?"<>|\u0000-\u001f]+/g, "_").replace(/\s+/g, "_");
  return cleaned.slice(0, 32);
}

export function exportSingleFormationJson(formation: Formation): string {
  return JSON.stringify(cloneFormation(formation), null, 2);
}

export function exportAllFormationsJson(
  formations: Formation[],
  version = 1,
): string {
  const ver = Number.isFinite(version) && version >= 1 && version <= 1000 ? Math.trunc(version) : 1;
  return JSON.stringify(
    {
      version: ver,
      formations: normalizeFormations(formations),
    },
    null,
    2,
  );
}

export interface FormationEntryCounts {
  servants: number;
  equips: number;
  supportIndex: number;
  hasAny: boolean;
}

export function countFormationEntries(f: Formation): FormationEntryCounts {
  let servants = 0;
  let equips = 0;
  let supportIndex = -1;
  for (let i = 0; i < f.slots.length; i++) {
    const s = f.slots[i];
    if (s.support && supportIndex === -1) supportIndex = i;
    if (s.servant_id) servants += 1;
    if (s.equip_id) equips += 1;
  }
  return { servants, equips, supportIndex, hasAny: servants > 0 || equips > 0 };
}

export type ParsedFormationImport =
  | {
      kind: "single";
      formation: Formation;
    }
  | {
      kind: "all";
      version: number | null;
      formations: Formation[];
      includedSlots: number[];
      hasSmartSlot: boolean;
    };

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function parseSlotId(v: unknown, label: string): string | { error: string } {
  if (v === undefined || v === null || v === "") return "";
  if (typeof v === "string") return v.trim();
  if (typeof v === "number" && Number.isFinite(v) && v >= 0) return String(Math.trunc(v));
  return { error: `${label}必须是字符串或非负整数` };
}

function parseRawFormation(
  raw: unknown,
  fallbackSlot: number,
  label: string,
): { formation: Formation } | { error: string } {
  if (!isRecord(raw)) return { error: `${label}格式无效，应为 JSON 对象` };
  if (!Array.isArray(raw.slots)) return { error: `${label}缺少 slots 数组` };
  if (raw.slots.length === 0 || raw.slots.length > 6) {
    return { error: `${label}的 slots 数量应为 1–6 个（当前 ${raw.slots.length} 个）` };
  }

  let slotNo = fallbackSlot;
  if (raw.slot !== undefined && raw.slot !== null) {
    const n = Number(raw.slot);
    if (!Number.isInteger(n) || n < 1 || n > SMART_SLOT) {
      return { error: `${label}的 slot 必须是 1–${SMART_SLOT} 的整数` };
    }
    slotNo = n;
  }

  if (raw.name !== undefined && raw.name !== null && typeof raw.name !== "string") {
    return { error: `${label}的 name 必须是字符串` };
  }
  if (
    raw.preset_id !== undefined &&
    raw.preset_id !== null &&
    typeof raw.preset_id !== "string"
  ) {
    return { error: `${label}的 preset_id 必须是字符串` };
  }

  let mcId = 0;
  if (raw.mystic_code_id !== undefined && raw.mystic_code_id !== null && raw.mystic_code_id !== "") {
    const mc = Number(raw.mystic_code_id);
    if (!Number.isInteger(mc) || mc < 0) {
      return { error: `${label}的 mystic_code_id 必须是非负整数` };
    }
    mcId = mc;
  }

  const slots: FormationSlot[] = [];
  let supportCount = 0;
  for (let i = 0; i < 6; i++) {
    const item = raw.slots[i];
    if (item === undefined || item === null) {
      slots.push({ servant_id: "", equip_id: "", support: false });
      continue;
    }
    if (!isRecord(item)) return { error: `${label}第 ${i + 1} 位格式无效，应为 JSON 对象` };
    const sv = parseSlotId(item.servant_id, `${label}第 ${i + 1} 位 servant_id `);
    if (typeof sv !== "string") return sv;
    const eq = parseSlotId(item.equip_id, `${label}第 ${i + 1} 位 equip_id `);
    if (typeof eq !== "string") return eq;
    if (item.support !== undefined && typeof item.support !== "boolean") {
      return { error: `${label}第 ${i + 1} 位 support 必须是布尔值` };
    }
    const isSup = Boolean(item.support);
    if (isSup) supportCount += 1;
    slots.push({ servant_id: sv, equip_id: eq, support: isSup });
  }
  if (supportCount > 1) return { error: `${label}只能有一个助战位` };

  const fallbackName = slotNo === SMART_SLOT ? "智能编队" : `编队 ${slotNo}`;
  const formation: Formation = {
    slot: slotNo,
    name: typeof raw.name === "string" ? raw.name.trim() || fallbackName : fallbackName,
    preset_id: typeof raw.preset_id === "string" ? raw.preset_id.trim().slice(0, 64) : "",
    mystic_code_id: mcId,
    slots,
  };
  const dupErr = validateFormations([formation]);
  if (dupErr) return { error: dupErr };
  return { formation };
}

/**
 * 解析导入的编队 JSON：
 * 1. `{ version?, formations: Formation[] }`（与 backend formations.json 一致）
 * 2. `Formation[]`（纯数组）
 * 3. `Formation`（单队对象，含 `slots`）
 */
export function parseImportedFormations(
  raw: string,
): ParsedFormationImport | { error: string } {
  const trimmed = raw.trim();
  if (!trimmed) return { error: "JSON 内容为空" };
  let parsed: unknown;
  try {
    parsed = JSON.parse(trimmed);
  } catch (e) {
    return { error: `JSON 解析失败：${errText(e)}` };
  }

  let listRaw: unknown[] | null = null;
  let version: number | null = null;
  if (Array.isArray(parsed)) {
    listRaw = parsed;
  } else if (isRecord(parsed) && Array.isArray(parsed.formations)) {
    listRaw = parsed.formations;
    if (parsed.version !== undefined && parsed.version !== null) {
      const v = Number(parsed.version);
      if (Number.isInteger(v) && v >= 1 && v <= 1000) version = v;
    }
  } else if (isRecord(parsed) && Array.isArray(parsed.slots)) {
    const single = parseRawFormation(parsed, 1, "编队");
    if ("error" in single) return single;
    return { kind: "single", formation: single.formation };
  } else {
    return {
      error: "无法识别的编队 JSON 格式（支持单队对象、编队数组或包含 formations 的配置对象）",
    };
  }

  if (listRaw.length === 0) return { error: "formations 列表为空" };
  if (listRaw.length > SMART_SLOT) {
    return { error: `formations 数量超出上限（最多 ${SMART_SLOT} 栏）` };
  }

  const seenSlots = new Set<number>();
  const collected: Formation[] = [];
  let hasSmartSlot = false;
  for (let i = 0; i < listRaw.length; i++) {
    const res = parseRawFormation(listRaw[i], i + 1, `第 ${i + 1} 条编队`);
    if ("error" in res) return res;
    if (seenSlots.has(res.formation.slot)) {
      return { error: `JSON 中存在重复的编队栏位：slot=${res.formation.slot}` };
    }
    seenSlots.add(res.formation.slot);
    if (res.formation.slot === SMART_SLOT) hasSmartSlot = true;
    collected.push(res.formation);
  }

  const normalized = normalizeFormations(collected);
  const includedSlots = collected
    .map((f) => f.slot)
    .filter((n) => n >= 1 && n < SMART_SLOT)
    .sort((a, b) => a - b);

  return {
    kind: "all",
    version,
    formations: normalized,
    includedSlots,
    hasSmartSlot,
  };
}

export function defaultFormations(): Formation[] {
  const list: Formation[] = [];
  for (let slot = 1; slot <= 10; slot++) list.push(defaultFormation(slot));
  return list;
}

/** 归一化后端响应：始终补齐 10 个编队、每队 6 个卡位，助战位只保留一个（保留其预期从者与礼装 ID）。 */
export function normalizeFormations(input: Formation[] | null | undefined): Formation[] {
  const source = Array.isArray(input) ? input : [];
  const out: Formation[] = [];
  for (let slot = 1; slot <= 10; slot++) {
    const found = source.find((f) => Number(f?.slot) === slot);
    if (!found) {
      out.push(defaultFormation(slot));
      continue;
    }
    const rawSlots = Array.isArray(found.slots) ? found.slots : [];
    const slots: FormationSlot[] = [];
    let supportSeen = false;
    for (let i = 0; i < 6; i++) {
      if (rawSlots.length === 0) {
        slots.push({ servant_id: "", equip_id: "", support: i === SUPPORT_DEFAULT_INDEX });
        continue;
      }
      const raw = rawSlots[i];
      const wantSupport = Boolean(raw?.support);
      if (wantSupport) {
        if (!supportSeen) {
          supportSeen = true;
          slots.push({
            servant_id: String(raw?.servant_id ?? ""),
            equip_id: String(raw?.equip_id ?? ""),
            support: true,
          });
        } else {
          slots.push({ servant_id: "", equip_id: "", support: false });
        }
      } else {
        slots.push({
          servant_id: String(raw?.servant_id ?? ""),
          equip_id: String(raw?.equip_id ?? ""),
          support: false,
        });
      }
    }
    const fallbackName = slot === SMART_SLOT ? "智能编队" : `编队 ${slot}`;
    const mcRaw = Number(found.mystic_code_id ?? 0);
    out.push({
      slot,
      name: String(found.name ?? "").trim() || fallbackName,
      preset_id: String(found.preset_id ?? "").trim(),
      mystic_code_id: Number.isFinite(mcRaw) && mcRaw > 0 ? Math.trunc(mcRaw) : 0,
      slots,
    });
  }
  return out;
}

export function errText(e: unknown): string {
  return e instanceof Error ? e.message : String(e);
}

export function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

export function starText(rarity: number): string {
  const n = Math.max(0, Math.min(5, Math.round(Number(rarity) || 0)));
  return "★".repeat(n);
}

export function validateFormations(list: Formation[]): string | null {
  for (const f of list) {
    let supportCount = 0;
    const seen = new Map<string, number>();
    for (let i = 0; i < f.slots.length; i++) {
      const s = f.slots[i];
      if (s.support) {
        supportCount += 1;
      } else if (s.servant_id) {
        const prev = seen.get(s.servant_id);
        if (prev !== undefined) {
          return `编队 ${f.slot} 中第${prev}位与第${i + 1}位重复选择了同一从者`;
        }
        seen.set(s.servant_id, i + 1);
      }
    }
    if (supportCount > 1) return `编队 ${f.slot} 只能有一个助战位`;
  }
  return null;
}

export const PRESET_CATEGORY_LABELS: Record<string, string> = {
  all: "全部",
  farm: "周回 / 90++",
  event: "活动 / 无限池",
  daily: "种火 / QP",
  challenge: "高难",
  f2p: "平民",
};

export const PRESET_COLOR_LABELS: Record<string, string> = {
  all: "全部色卡",
  buster: "红卡",
  arts: "蓝卡",
  quick: "绿卡",
};

/** 按 battlemeta.zig SkillBits 渲染御主服装单技能简短摘要。 */
export function mysticCodeSkillSummary(sk: MysticCodeSkillMeta, isSwap: boolean): string {
  if (isSwap) return "换人";
  const parts: string[] = [];
  const t = Number(sk.tags) || 0;
  if (sk.charge_np > 0) parts.push(`充能${sk.charge_np}`);
  else if (t & (1 << 4)) parts.push("充能");
  if (t & (1 << 0)) parts.push("加攻");
  if (t & (1 << 1)) parts.push("魔放");
  if (t & (1 << 2)) parts.push("宝威");
  if (t & (1 << 3)) parts.push("暴伤");
  if (t & (1 << 6)) parts.push("出星");
  if (t & (1 << 7)) parts.push("生存");
  if (t & (1 << 8)) parts.push("回血");
  if (t & (1 << 14)) parts.push("解弱");
  if (t & (1 << 9)) parts.push("控场");
  if (t & (1 << 12)) parts.push("贯通");
  if (parts.length === 0) parts.push("辅助");
  return parts.slice(0, 2).join("/");
}

export interface PresetInventoryEval {
  status: "ready" | "missing_equip" | "missing_servant" | "unknown";
  missingServants: number;
  missingEquips: number;
}

/** 评估热门编队相对当前个人图鉴库存的可用状态（助战位不计入己方缺失）。 */
export function evaluatePresetInventory(
  preset: FormationPreset,
  servantMap: Map<string, ServantCatalogItem>,
  equipMap: Map<string, EquipCatalogItem>,
  inventoryReady: boolean,
): PresetInventoryEval {
  if (!inventoryReady) {
    return { status: "unknown", missingServants: 0, missingEquips: 0 };
  }
  let missingServants = 0;
  let missingEquips = 0;
  for (const s of preset.slots) {
    if (s.support) continue;
    if (s.servant_id) {
      const sv = servantMap.get(s.servant_id);
      if (!sv || !sv.owned) missingServants += 1;
    }
    if (s.equip_id) {
      const eq = equipMap.get(s.equip_id);
      if (!eq || !eq.owned) missingEquips += 1;
    }
  }
  if (missingServants > 0) {
    return { status: "missing_servant", missingServants, missingEquips };
  }
  if (missingEquips > 0) {
    return { status: "missing_equip", missingServants: 0, missingEquips };
  }
  return { status: "ready", missingServants: 0, missingEquips: 0 };
}
