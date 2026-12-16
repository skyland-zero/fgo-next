// 编队页共享常量与纯函数（归一化 / 校验 / 默认值）。

import type { Formation, FormationSlot } from "../types";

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

/** 归一化后端响应：始终补齐 10 个编队、每队 6 个卡位，助战位只保留一个且清空固定 ID。 */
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
          slots.push({ servant_id: "", equip_id: "", support: true });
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
    out.push({
      slot,
      name: String(found.name ?? "").trim() || fallbackName,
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
        if (s.servant_id || s.equip_id) {
          return `编队 ${f.slot} 第${i + 1}位助战位不能设置固定从者或礼装`;
        }
      }
      if (s.servant_id) {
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
