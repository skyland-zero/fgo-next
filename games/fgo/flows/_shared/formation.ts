import type { FlowContext, NativeHit, Rect } from "../../types/fgo";
import { ensureFinestList } from "./list_scale";
import { scrollToTop } from "./scrollbar";

// FGO 统一 TS 编队模块（策略规划 + 切栏 + 槽位读写 + 内置自动编队 + COST 复核）。
// 存储真源为 <安装目录>\formations.json（与 /api/formations、MCP 共用，由 app_paths 解析）。
// 密集头像/礼装匹配走只读 native 查询 fgo.formation-read-slots / fgo.servant-locate / fgo.equip-locate；
// 选定编队后调用 fgo.formation-cache 把御主礼装/NP/技能等级写入 Zig 战斗上下文缓存。

export const FORMATION_ROI = {
  confirmBtn: { x: 160, y: 640, w: 125, h: 75 } as Rect,
  decideBtn: { x: 1070, y: 620, w: 200, h: 95 } as Rect,
  teamIndex: { x: 452, y: 34, w: 376, h: 28 } as Rect,
  cancelRestore: { x: 680, y: 580, w: 340, h: 120 } as Rect,
  equipConfirm: { x: 1020, y: 250, w: 230, h: 110 } as Rect,
  unequip: { x: 30, y: 350, w: 1220, h: 365 } as Rect,
  cost: { x: 915, y: 671, w: 154, h: 43 } as Rect,
  filterToggle: { x: 972, y: 122, w: 19, h: 10 } as Rect,
  filterPanelTop: { x: 1135, y: 99, w: 1, h: 1 } as Rect,
  back: { x: 0, y: 0, w: 300, h: 140 } as Rect,
  autoFormation: { x: 0, y: 400, w: 720, h: 320 } as Rect,
} as const;

const SERVANT_SLOTS: readonly Rect[] = [
  { x: 41, y: 160, w: 187, h: 276 },
  { x: 241, y: 160, w: 187, h: 276 },
  { x: 440, y: 160, w: 187, h: 276 },
  { x: 654, y: 160, w: 187, h: 276 },
  { x: 854, y: 160, w: 187, h: 276 },
  { x: 1055, y: 160, w: 188, h: 276 },
];
const EQUIP_SLOTS: readonly Rect[] = [
  { x: 41, y: 436, w: 187, h: 120 },
  { x: 241, y: 436, w: 187, h: 120 },
  { x: 440, y: 436, w: 187, h: 120 },
  { x: 654, y: 436, w: 187, h: 120 },
  { x: 854, y: 436, w: 187, h: 120 },
  { x: 1055, y: 436, w: 188, h: 120 },
];

const BTN_TH = 0.06;
const FILTER_TH = 0.14;
export const SMART_SLOT = 10;

export interface FormationSlot {
  servant_id: string;
  equip_id: string;
  support: boolean;
}

export interface FormationEntry {
  slot: number;
  name: string;
  preset_id?: string;
  mystic_code_id?: number;
  slots: FormationSlot[];
}

export interface FormationsConfig {
  version: number;
  formations: FormationEntry[];
}

export interface PrepareFormationOptions {
  /** "": 保持当前编队不切换；specified / smart / auto / builtin */
  readonly mode?: string;
  /** 指定或回退编队槽位（1..9 字符串或名称）。 */
  readonly formationId?: string;
  readonly fallbackAuto?: boolean;
  readonly fallbackBuiltin?: boolean;
  /** 攻略推荐（智能编队优先读取，可选）。 */
  readonly recommendedServants?: readonly string[];
  readonly recommendedEquips?: readonly string[];
  readonly skipWrite?: boolean;
}

function tapHit(ctx: FlowContext, name: string, roi: Rect, th = BTN_TH): boolean {
  const h = ctx.match(name, th, roi);
  if (!h) return false;
  ctx.tapHit(h);
  return true;
}

export function onFormationConfirmPage(ctx: FlowContext): boolean {
  return ctx.match("bond_fill/config_change", BTN_TH, FORMATION_ROI.confirmBtn) !== null;
}

export function onFormationEditPage(ctx: FlowContext): boolean {
  if (onFormationConfirmPage(ctx)) return false;
  return ctx.match("bond_fill/formation_confirm", BTN_TH, FORMATION_ROI.decideBtn) !== null;
}

export function getGameTeamIndex(ctx: FlowContext): number | null {
  const hit = ctx.match("teamindex", 0.05, FORMATION_ROI.teamIndex);
  if (!hit) return null;
  return Math.trunc((hit.x - 452) / 25);
}

function teamTabRect(index: number): Rect {
  const cx = 465 + 25 * Math.min(14, Math.max(0, index));
  return { x: cx - 6, y: 40, w: 12, h: 20 };
}

export function switchGameTeamTab(ctx: FlowContext, slot: number): boolean {
  const cur = getGameTeamIndex(ctx);
  if (cur !== null && cur + 1 === slot) return true;
  if (cur === null && !onFormationConfirmPage(ctx) && !onFormationEditPage(ctx)) return false;
  ctx.tapRoi(teamTabRect(slot - 1));
  for (let i = 0; i < 8 && !ctx.cancelled(); i++) {
    ctx.sleep(220);
    ctx.refresh();
    const now = getGameTeamIndex(ctx);
    if (now !== null && now + 1 === slot) {
      ctx.sleep(900);
      ctx.refresh();
      const confirmed = getGameTeamIndex(ctx);
      if (confirmed !== null && confirmed + 1 === slot) return true;
    }
  }
  ctx.log("warn", `formation: 切换游戏编队栏 ${slot} 失败`);
  return false;
}

export function parseFormationSlotId(cfg: FormationsConfig, raw: string): number | null {
  const t = raw.trim();
  if (!t) return null;
  const n = Number.parseInt(t, 10);
  if (Number.isFinite(n) && String(n) === t && n >= 1 && n < SMART_SLOT) return n;
  for (const f of cfg.formations) {
    if (f.slot >= 1 && f.slot < SMART_SLOT && f.name && f.name === t) return f.slot;
  }
  return null;
}

export interface FormationSupportSpec {
  readonly servantId: number;
  readonly equipId: string;
}

/** 将图鉴/配置 ID 解析为正整数助战从者 ID（与 core/support.zig resolveManualServant 一致）。 */
function parseSupportServantId(raw: string): number {
  const t = raw.trim();
  if (!t) return 0;
  const n = Number.parseInt(t, 10);
  if (!Number.isFinite(n) || n <= 0) return 0;
  return n;
}

/**
 * 从 formations.json 读取指定编队（或智能编队）的助战位预期从者/礼装。
 * 若mode为空/builtin，或助战位两者都留空，返回 null（沿用自动助战筛选）。
 */
export function resolveFormationSupport(
  ctx: FlowContext,
  opts?: { readonly mode?: string; readonly formationId?: string },
): FormationSupportSpec | null {
  const mode = (opts?.mode ?? "").trim();
  if (!mode || mode === "builtin") return null;
  const cfg = loadFormationsConfig(ctx);
  if (!cfg) return null;

  const extractFromSlot = (slotNo: number): FormationSupportSpec | null => {
    const entry = cfg.formations.find((f) => f.slot === slotNo);
    if (!entry || !Array.isArray(entry.slots)) return null;
    const sp = entry.slots.find((s) => s && s.support === true);
    if (!sp) return null;
    const servantId = parseSupportServantId(sp.servant_id ?? "");
    const equipId = (sp.equip_id ?? "").trim();
    if (servantId <= 0 && !equipId) return null;
    return { servantId, equipId };
  };

  if (mode === "smart" || mode === "auto") {
    const smartSpec = extractFromSlot(SMART_SLOT);
    if (smartSpec) return smartSpec;
  }
  const targetSlot = parseFormationSlotId(cfg, opts?.formationId ?? "1");
  if (targetSlot === null) return null;
  return extractFromSlot(targetSlot);
}

function loadFormationsConfig(ctx: FlowContext): FormationsConfig | null {
  try {
    const raw = ctx.readData("formations.json");
    if (!raw) return null;
    const obj = JSON.parse(raw) as FormationsConfig;
    if (!obj || !Array.isArray(obj.formations)) return null;
    return obj;
  } catch {
    return null;
  }
}

function loadOwnedIds(ctx: FlowContext, file: string, field: "servants" | "equips"): Set<string> | null {
  try {
    const raw = ctx.readData(file);
    if (!raw) return null;
    const obj = JSON.parse(raw) as { scan_complete?: boolean; [k: string]: unknown };
    if (!obj || obj.scan_complete !== true) return null;
    const arr = obj[field];
    if (!Array.isArray(arr)) return null;
    const set = new Set<string>();
    for (const item of arr) {
      if (item && typeof item === "object" && typeof (item as { id?: unknown }).id === "string") {
        set.add((item as { id: string }).id);
      }
    }
    return set;
  } catch {
    return null;
  }
}

function readCost(ctx: FlowContext): { used: number; max: number } | null {
  const m = ctx.ocr(FORMATION_ROI.cost).replace(/,/g, "").match(/(\d+)\s*\/\s*(\d+)/);
  if (!m) return null;
  const used = Number.parseInt(m[1], 10);
  const max = Number.parseInt(m[2], 10);
  if (!Number.isFinite(used) || !Number.isFinite(max) || max <= 0 || used > max) return null;
  return { used, max };
}

function abortEditSafely(ctx: FlowContext): void {
  ctx.log("warn", "formation: 放弃编队变更（未提交）");
  for (let i = 0; i < 4 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (onFormationConfirmPage(ctx)) return;
    if (tapHit(ctx, "bond_fill/cancel_restore_confirm", FORMATION_ROI.cancelRestore, BTN_TH)) {
      ctx.sleep(1000);
      continue;
    }
    if (tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH)) {
      ctx.sleep(800);
      continue;
    }
    ctx.sleep(500);
  }
}

function detectSupportSlotIndex(ctx: FlowContext): number | null {
  let bestIdx: number | null = null;
  let bestScore = 1.0;
  for (let i = 0; i < SERVANT_SLOTS.length; i++) {
    const h = ctx.match("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i]);
    if (h && h.score < bestScore) {
      bestScore = h.score;
      bestIdx = i;
    }
  }
  if (bestIdx !== null && bestScore <= 0.05) return bestIdx;
  for (let i = 0; i < SERVANT_SLOTS.length; i++) {
    const s = SERVANT_SLOTS[i];
    const roi: Rect = { x: s.x, y: s.y + 110, w: s.w, h: 70 };
    if (
      ctx.match("formation/support_slot_text", 0.10, roi) !== null ||
      ctx.match("battle/slot_select_text", 0.08, roi) !== null
    ) {
      return i;
    }
  }
  return null;
}

function chooseServantInList(ctx: FlowContext, servantId: string, maxSwipes = 18): boolean {
  if (!ensureFinestList(ctx)) return false;
  scrollToTop(ctx, { maxDrags: 4 });
  for (let s = 0; s <= maxSwipes && !ctx.cancelled(); s++) {
    const loc = ctx.callNative(
      "fgo.servant-locate",
      JSON.stringify({ servant_id: servantId, layout: "formation" }),
    ) as { found?: boolean; hitId?: number } | null;
    if (loc && loc.found && typeof loc.hitId === "number") {
      ctx.tapHit({ id: loc.hitId } as NativeHit);
      ctx.sleep(900);
      return true;
    }
    ctx.swipe(600 / 1280, 560 / 720, 600 / 1280, 240 / 720, 400, 120);
    ctx.sleep(500);
  }
  return false;
}

function chooseEquipInList(ctx: FlowContext, equipId: string, maxSwipes = 20): boolean {
  if (!ensureFinestList(ctx)) return false;
  scrollToTop(ctx, { maxDrags: 4 });
  for (let s = 0; s <= maxSwipes && !ctx.cancelled(); s++) {
    const loc = ctx.callNative(
      "fgo.equip-locate",
      JSON.stringify({ equip_id: equipId, threshold: 0.82 }),
    ) as { found?: boolean; hitId?: number } | null;
    if (loc && loc.found && typeof loc.hitId === "number") {
      ctx.tapHit({ id: loc.hitId } as NativeHit);
      ctx.sleep(800);
      return true;
    }
    ctx.swipe(600 / 1280, 640 / 720, 600 / 1280, 400 / 720, 300, 120);
    ctx.sleep(500);
  }
  return false;
}

function clearEquipSlot(ctx: FlowContext, slot: Rect): boolean {
  ctx.tapRoi(slot);
  ctx.sleep(900);
  ctx.refresh();
  if (onFormationEditPage(ctx)) return true;
  if (!tapHit(ctx, "bond_fill/unequip", FORMATION_ROI.unequip, 0.22)) {
    tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH);
    return false;
  }
  ctx.sleep(500);
  ctx.refresh();
  if (onFormationEditPage(ctx)) return true;
  tapHit(ctx, "bond_fill/equip_confirm", FORMATION_ROI.equipConfirm, BTN_TH);
  for (let i = 0; i < 8 && !ctx.cancelled(); i++) {
    ctx.sleep(300);
    ctx.refresh();
    if (onFormationEditPage(ctx)) return true;
  }
  return false;
}

/** 将指定 lineup 写入游戏对应编队栏（仅在编辑页有识别证据时提交，失败回滚）。 */
export function applyLineup(ctx: FlowContext, gameSlot: number, lineup: FormationEntry): boolean {
  ctx.refresh();
  if (!onFormationConfirmPage(ctx) && !onFormationEditPage(ctx)) return false;
  if (!switchGameTeamTab(ctx, gameSlot)) return false;
  if (onFormationConfirmPage(ctx)) {
    if (!tapHit(ctx, "bond_fill/config_change", FORMATION_ROI.confirmBtn, BTN_TH)) return false;
    ctx.sleep(900);
    ctx.refresh();
  }
  if (!onFormationEditPage(ctx)) return false;

  const cur = ctx.callNative(
    "fgo.formation-read-slots",
    JSON.stringify({ reuse_frame: true, include_equips: true }),
  ) as { ok?: boolean; slots?: { servant_id: string; equip_id: string; equip_empty: boolean }[] } | null;
  const supportIdx = detectSupportSlotIndex(ctx);

  for (let i = 0; i < SERVANT_SLOTS.length && i < lineup.slots.length && !ctx.cancelled(); i++) {
    const want = lineup.slots[i];
    if (want.support || supportIdx === i) continue;
    const haveServant = cur?.ok ? (cur.slots?.[i]?.servant_id ?? "") : "";
    if (want.servant_id && want.servant_id !== haveServant) {
      ctx.tapRoi(SERVANT_SLOTS[i]);
      ctx.sleep(900);
      if (!chooseServantInList(ctx, want.servant_id)) {
        abortEditSafely(ctx);
        return false;
      }
      ctx.refresh();
      if (!onFormationEditPage(ctx)) tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH);
      ctx.sleep(700);
    }
    const haveEquip = cur?.ok ? (cur.slots?.[i]?.equip_id ?? "") : "";
    const haveEquipEmpty = cur?.ok ? (cur.slots?.[i]?.equip_empty ?? false) : false;
    if (want.equip_id && want.equip_id !== haveEquip) {
      if (!haveEquipEmpty && haveEquip) clearEquipSlot(ctx, EQUIP_SLOTS[i]);
      ctx.tapRoi(EQUIP_SLOTS[i]);
      ctx.sleep(900);
      if (!chooseEquipInList(ctx, want.equip_id)) {
        ctx.log("warn", `formation: 槽位 ${i + 1} 礼装 ${want.equip_id} 未找到，保留原状`);
      }
      ctx.refresh();
      if (!onFormationEditPage(ctx)) tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH);
      ctx.sleep(700);
    }
  }

  ctx.refresh();
  const cost = readCost(ctx);
  if (!cost || cost.used > cost.max) {
    ctx.log("error", "formation: 最终 COST 读取失败或超限，放弃提交");
    abortEditSafely(ctx);
    return false;
  }
  if (!tapHit(ctx, "bond_fill/formation_confirm", FORMATION_ROI.decideBtn, BTN_TH)) {
    abortEditSafely(ctx);
    return false;
  }
  ctx.sleep(900);
  return true;
}

/** 切换到第 10 栏并触发游戏内置自动编成（仅识别到确认按钮时点击）。 */
export function useBuiltinAutoFormation(ctx: FlowContext): boolean {
  if (!switchGameTeamTab(ctx, SMART_SLOT)) return false;
  ctx.refresh();
  if (onFormationConfirmPage(ctx)) {
    if (!tapHit(ctx, "bond_fill/config_change", FORMATION_ROI.confirmBtn, BTN_TH)) return false;
    ctx.sleep(900);
    ctx.refresh();
  }
  if (!onFormationEditPage(ctx)) return false;
  if (!tapHit(ctx, "formation/auto_formation", FORMATION_ROI.autoFormation, FILTER_TH)) {
    abortEditSafely(ctx);
    return false;
  }
  ctx.sleep(700);
  ctx.refresh();
  tapHit(ctx, "bond_fill/equip_confirm", FORMATION_ROI.equipConfirm, BTN_TH);
  ctx.sleep(900);
  ctx.refresh();
  if (!tapHit(ctx, "bond_fill/formation_confirm", FORMATION_ROI.decideBtn, BTN_TH)) {
    abortEditSafely(ctx);
    return false;
  }
  ctx.sleep(900);
  return true;
}

export function cacheCurrentFormationProfile(
  ctx: FlowContext,
  reuseFrame = true,
  meta?: { readonly formationSlot?: number; readonly expectedMysticCodeId?: number },
): void {
  try {
    const payload: Record<string, unknown> = { reuse_frame: reuseFrame };
    if (meta?.formationSlot && meta.formationSlot > 0) payload.formation_slot = meta.formationSlot;
    if (meta?.expectedMysticCodeId && meta.expectedMysticCodeId >= 0) {
      payload.expected_mystic_code_id = meta.expectedMysticCodeId;
    }
    ctx.callNative("fgo.formation-cache", JSON.stringify(payload));
  } catch {
    // 非关键告警，不阻断战斗
  }
}

function tryEnsureMysticCode(ctx: FlowContext, mysticCodeId: number | undefined): void {
  const id = Number(mysticCodeId ?? 0);
  if (!Number.isFinite(id) || id <= 0) return;
  try {
    const res = ctx.callNative("fgo.mystic-code-ensure", JSON.stringify({ id: Math.trunc(id) })) as
      | { ok?: boolean }
      | null;
    if (res && res.ok === false) {
      ctx.log("warn", `formation: 御主服装(${id})未能自动切换，将按实际穿戴自适应战斗`);
    }
  } catch {
    ctx.log("warn", `formation: 调用御主服装自动切换失败(${id})，继续执行`);
  }
}

/**
 * 统一编队准备入口（对齐 core/formation.zig prepareAtFormationPage）。
 * 返回 true = 已确认并准备好可点开战；false = fail-closed 停机。
 */
export function prepareFormation(ctx: FlowContext, opts?: PrepareFormationOptions): boolean {
  const mode = (opts?.mode ?? "").trim();
  if (opts?.skipWrite || !mode) {
    cacheCurrentFormationProfile(ctx, true);
    return true;
  }
  const cfg = loadFormationsConfig(ctx);
  if (mode === "builtin") {
    const ok = useBuiltinAutoFormation(ctx);
    if (ok) cacheCurrentFormationProfile(ctx, false);
    return ok;
  }
  if (mode === "specified") {
    if (!cfg) {
      ctx.log("error", "formation: 未找到 formations.json，无法应用指定编队");
      return false;
    }
    const slot = parseFormationSlotId(cfg, opts?.formationId ?? "1");
    if (slot === null) {
      ctx.log("error", `formation: 无效的指定编队 ${opts?.formationId ?? ""}`);
      return false;
    }
    const entry = cfg.formations.find((f) => f.slot === slot);
    const hasConfiguredServant = Boolean(
      entry?.slots?.some((s) => !s.support && Boolean((s.servant_id ?? "").trim())),
    );
    const ok = entry && hasConfiguredServant
      ? applyLineup(ctx, slot, entry)
      : switchGameTeamTab(ctx, slot);
    if (!ok) return false;
    tryEnsureMysticCode(ctx, entry?.mystic_code_id);
    cacheCurrentFormationProfile(ctx, false, {
      formationSlot: slot,
      expectedMysticCodeId: Number(entry?.mystic_code_id ?? 0),
    });
    return true;
  }

  // smart / auto：优先攻略推荐（库存校验）→ 回退指定槽 → 可选自动 / 内置自动编成
  if (mode === "smart" && opts?.recommendedServants && opts.recommendedServants.length > 0) {
    const ownedS = loadOwnedIds(ctx, "servant_inventory.json", "servants");
    const ownedE = loadOwnedIds(ctx, "servant_inventory_equips.json", "equips");
    const allOwned = ownedS ? opts.recommendedServants.every((id) => !id || ownedS.has(id)) : false;
    if (allOwned) {
      const slots: FormationSlot[] = [];
      let ri = 0;
      for (let i = 0; i < 6; i++) {
        if (i === 2) {
          slots.push({ servant_id: "", equip_id: "", support: true });
          continue;
        }
        const sid = opts.recommendedServants[ri] ?? "";
        const eidRaw = opts.recommendedEquips?.[ri] ?? "";
        const eid = eidRaw && (!ownedE || ownedE.has(eidRaw)) ? eidRaw : "";
        slots.push({ servant_id: sid, equip_id: eid, support: false });
        ri++;
      }
      if (applyLineup(ctx, SMART_SLOT, { slot: SMART_SLOT, name: "smart", slots })) {
        cacheCurrentFormationProfile(ctx, false, { formationSlot: SMART_SLOT });
        return true;
      }
    }
  }

  if (cfg) {
    const fallbackSlot = parseFormationSlotId(cfg, opts?.formationId ?? "1");
    if (fallbackSlot !== null && switchGameTeamTab(ctx, fallbackSlot)) {
      const entry = cfg.formations.find((f) => f.slot === fallbackSlot);
      tryEnsureMysticCode(ctx, entry?.mystic_code_id);
      cacheCurrentFormationProfile(ctx, false, {
        formationSlot: fallbackSlot,
        expectedMysticCodeId: Number(entry?.mystic_code_id ?? 0),
      });
      return true;
    }
  }
  if (opts?.fallbackBuiltin && useBuiltinAutoFormation(ctx)) {
    cacheCurrentFormationProfile(ctx, false);
    return true;
  }
  if (opts?.fallbackAuto) {
    ctx.log("warn", "formation: 当前无可用程序自动编队候选，回退至当前编队");
  }
  cacheCurrentFormationProfile(ctx, false);
  return true;
}
