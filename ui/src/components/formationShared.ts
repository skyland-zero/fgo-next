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
