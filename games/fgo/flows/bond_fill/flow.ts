import type { FlowContext, FlowModule, NativeHit, Rect } from "../../types/fgo";
import { ensureFinestList } from "../_shared/list_scale";
import { asBool, asInt, asStr } from "../_shared/opts";
import { scrollToTop } from "../_shared/scrollbar";

// 自动补齐从者/礼装（TS 移植自 games/fgo/core/task_bond_fill.zig）。
// 仅依赖只读 native 查询 fgo.formation-read-slots / fgo.servant-locate / fgo.equip-locate。
// 任意一步缺识别证据即安全放弃变更（不提交半成品）。

const FILTER_PANEL_ROI: Rect = { x: 150, y: 130, w: 980, h: 480 };
const FILTER_BOTTOM_ROI: Rect = { x: 0, y: 580, w: 1280, h: 130 };
const UNEQUIP_ROI: Rect = { x: 30, y: 350, w: 1220, h: 365 };
const TH = 0.14;
const FILTER_TH = 0.14;
const CONFIRM_BTN_ROI: Rect = { x: 160, y: 640, w: 125, h: 75 };
const DECIDE_BTN_ROI: Rect = { x: 1070, y: 620, w: 200, h: 95 };
const CANCEL_RESTORE_ROI: Rect = { x: 680, y: 580, w: 340, h: 120 };
const EQUIP_CONFIRM_ROI: Rect = { x: 1020, y: 250, w: 230, h: 110 };
const COST_ROI: Rect = { x: 915, y: 671, w: 154, h: 43 };
const FILTER_TOGGLE: Rect = { x: 972, y: 122, w: 19, h: 10 };
const FILTER_PANEL_TOP: Rect = { x: 1135, y: 99, w: 1, h: 1 };
const ACTIVITY_CHIP: Rect = { x: 753, y: 118, w: 44, h: 17 };
const FILTER_ALL_ROI: Rect = { x: 624, y: 80, w: 276, h: 85 };
const CATEGORY_ROI: Rect = { x: 108, y: 28, w: 433, h: 617 };
const BACK_ROI: Rect = { x: 0, y: 0, w: 300, h: 140 };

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

interface InvCandidate {
  id: string;
  rarity: number;
  collection_no: number;
  filter_tag: string;
}

interface EmptyResp {
  ok: boolean;
  slots?: { index: number; servant_empty: boolean; equip_empty: boolean }[];
}

interface LocateResp {
  found: boolean;
  hitId?: number;
  score: number;
}

function tapHit(ctx: FlowContext, name: string, roi: Rect, threshold = TH): boolean {
  const h = ctx.match(name, threshold, roi);
  if (!h) return false;
  ctx.tapHit(h);
  return true;
}

function onConfirmPage(ctx: FlowContext): boolean {
  return ctx.match("bond_fill/config_change", 0.06, CONFIRM_BTN_ROI) !== null;
}

function onEditPage(ctx: FlowContext): boolean {
  if (onConfirmPage(ctx)) return false;
  return ctx.match("bond_fill/formation_confirm", 0.06, DECIDE_BTN_ROI) !== null;
}

function abortSafely(ctx: FlowContext): void {
  ctx.log("warn", "bond_fill: 放弃本次变更（现场未提交）");
  for (let i = 0; i < 4 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (onConfirmPage(ctx)) return;
    if (tapHit(ctx, "bond_fill/cancel_restore_confirm", CANCEL_RESTORE_ROI, 0.06)) {
      ctx.sleep(1000);
      continue;
    }
    if (tapHit(ctx, "summon/back", BACK_ROI, 0.06)) {
      ctx.sleep(800);
      continue;
    }
    ctx.sleep(500);
  }
}

export function parseCostText(text: string): { used: number; max: number } | null {
  const m = text.replace(/,/g, "").match(/(\d+)\s*\/\s*(\d+)/);
  if (!m) return null;
  const used = Number.parseInt(m[1], 10);
  const max = Number.parseInt(m[2], 10);
  if (!Number.isFinite(used) || !Number.isFinite(max) || max <= 0 || used > max) return null;
  return { used, max };
}

function readCost(ctx: FlowContext): { used: number; max: number } | null {
  return parseCostText(ctx.ocr(COST_ROI));
}

function loadInventoryCandidates(ctx: FlowContext, fileName: string, kind: "servants" | "equips"): InvCandidate[] {
  let raw: string | null = null;
  try {
    raw = ctx.readData(fileName);
  } catch {
    return [];
  }
  if (!raw) return [];
  try {
    const obj = JSON.parse(raw) as { scan_complete?: boolean; servants?: Record<string, unknown>[]; equips?: Record<string, unknown>[] };
    if (!obj || obj.scan_complete !== true) {
      ctx.log("warn", `bond_fill: ${fileName} scan_complete!=true，忽略`);
      return [];
    }
    const arr = kind === "servants" ? obj.servants : obj.equips;
    if (!Array.isArray(arr)) return [];
    const out: InvCandidate[] = [];
    for (const item of arr) {
      const id = typeof item.id === "string" ? item.id : "";
      if (!id) continue;
      out.push({
        id,
        rarity: typeof item.rarity === "number" ? Math.trunc(item.rarity) : 0,
        collection_no: typeof item.collection_no === "number" ? Math.trunc(item.collection_no) : 999999,
        filter_tag: typeof item.filter_tag === "string" ? item.filter_tag : "",
      });
    }
    out.sort((a, b) => {
      if (kind === "equips") {
        const ab = a.filter_tag === "羁绊礼装" ? 0 : 1;
        const bb = b.filter_tag === "羁绊礼装" ? 0 : 1;
        if (ab !== bb) return ab - bb;
      }
      if (a.rarity !== b.rarity) return b.rarity - a.rarity;
      return a.id.localeCompare(b.id);
    });
    return out;
  } catch {
    return [];
  }
}

function ensureListReady(ctx: FlowContext, categoryNeeded: boolean): boolean {
  if (!ensureFinestList(ctx)) return false;
  ctx.refresh();
  const allReady =
    ctx.match("inventory/filter_all", TH, FILTER_ALL_ROI) !== null ||
    ctx.match("inventory/filter_all_inventory", TH, FILTER_ALL_ROI) !== null;
  if (!allReady) {
    for (let i = 0; i < 5 && !ctx.cancelled(); i++) {
      ctx.tapRoi(ACTIVITY_CHIP);
      ctx.sleep(800);
      ctx.refresh();
      if (
        ctx.match("inventory/filter_all", TH, FILTER_ALL_ROI) !== null ||
        ctx.match("inventory/filter_all_inventory", TH, FILTER_ALL_ROI) !== null
      ) break;
    }
  }
  if (categoryNeeded && ctx.match("inventory/filter_servant_unselected", TH, CATEGORY_ROI) === null) {
    ctx.tapRoi(FILTER_TOGGLE);
    ctx.sleep(1000);
    ctx.tapRoi(FILTER_PANEL_TOP);
    ctx.sleep(500);
    tapHit(ctx, "inventory/filter_confirm", FILTER_BOTTOM_ROI);
    ctx.sleep(800);
  }
  ctx.sleep(300);
  ctx.refresh();
  return true;
}

function applyEquipFilter(ctx: FlowContext, rarity: number, filterTag: string): boolean {
  const tag = filterTag.trim();
  const starTpl = rarity === 3 ? "giftbox/3星未选中" : rarity === 4 ? "giftbox/4星未选中" : rarity === 5 ? "giftbox/5星未选中" : "";
  if (!tag || !starTpl) return false;
  let opened = false;
  for (let i = 0; i < 2; i++) {
    ctx.refresh();
    if (ctx.match("inventory/filter_reset", FILTER_TH, FILTER_BOTTOM_ROI) !== null) {
      opened = true;
      break;
    }
    ctx.tapRoi(FILTER_TOGGLE);
    ctx.sleep(1000);
  }
  if (!opened) return false;
  ctx.tapRoi(FILTER_PANEL_TOP);
  ctx.sleep(500);
  ctx.refresh();
  if (!tapHit(ctx, "inventory/filter_reset", FILTER_BOTTOM_ROI, FILTER_TH)) return false;
  ctx.sleep(700);
  ctx.refresh();
  if (!tapHit(ctx, starTpl, FILTER_PANEL_ROI, FILTER_TH)) return false;
  ctx.sleep(500);
  ctx.refresh();
  if (!tapHit(ctx, `EquipFaces/礼装类别筛选项/${tag}`, FILTER_PANEL_ROI, FILTER_TH)) return false;
  ctx.sleep(500);
  ctx.refresh();
  if (!tapHit(ctx, "inventory/filter_confirm", FILTER_BOTTOM_ROI, FILTER_TH) && !tapHit(ctx, "giftbox/筛选面板决定按钮", FILTER_BOTTOM_ROI, FILTER_TH)) {
    return false;
  }
  ctx.sleep(1000);
  return true;
}

function chooseServant(ctx: FlowContext, candidates: readonly InvCandidate[], maxSwipes: number): boolean {
  if (!ensureFinestList(ctx)) return false;
  for (const c of candidates) {
    if (ctx.cancelled()) return false;
    scrollToTop(ctx, { maxDrags: 4 });
    for (let s = 0; s <= maxSwipes && !ctx.cancelled(); s++) {
      const loc = ctx.callNative(
        "fgo.servant-locate",
        JSON.stringify({ servant_id: c.id, layout: "formation" }),
      ) as LocateResp | null;
      if (loc && loc.found && typeof loc.hitId === "number") {
        const hit: NativeHit = { id: loc.hitId };
        ctx.tapHit(hit);
        ctx.sleep(1000);
        return true;
      }
      ctx.swipe(600 / 1280, 560 / 720, 600 / 1280, (560 - 324) / 720, 400, 120);
      ctx.sleep(500);
    }
  }
  return false;
}

function chooseEquip(ctx: FlowContext, candidates: readonly InvCandidate[], maxSwipes: number): boolean {
  if (!ensureFinestList(ctx)) return false;
  let lastKey = "";
  for (const c of candidates) {
    if (ctx.cancelled()) return false;
    if (c.filter_tag) {
      const key = `${c.rarity}:${c.filter_tag}`;
      if (key !== lastKey) {
        if (!applyEquipFilter(ctx, c.rarity, c.filter_tag)) continue;
        lastKey = key;
      }
    }
    scrollToTop(ctx, { maxDrags: 4 });
    for (let s = 0; s <= maxSwipes && !ctx.cancelled(); s++) {
      const loc = ctx.callNative(
        "fgo.equip-locate",
        JSON.stringify({ equip_id: c.id, threshold: 0.82 }),
      ) as LocateResp | null;
      if (loc && loc.found && typeof loc.hitId === "number") {
        const hit: NativeHit = { id: loc.hitId };
        ctx.tapHit(hit);
        ctx.sleep(1000);
        return true;
      }
      ctx.swipe(600 / 1280, 560 / 720, 600 / 1280, (560 - 156) / 720, 400, 120);
      ctx.sleep(500);
    }
  }
  return false;
}

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const invFile = asStr(ctx.options.inventory_file, "servant_inventory.json");
    const equipFile = invFile.endsWith(".json")
      ? `${invFile.slice(0, -5)}_equips.json`
      : `${invFile}_equips.json`;
    const allowReplace = asBool(ctx.options.replace_existing, false);
    const maxFills = Math.max(1, asInt(ctx.options.max_fills, 5));

    ctx.refresh();
    if (!onConfirmPage(ctx)) {
      ctx.fail("当前不在编队确认页；本任务不自行从主界面导航");
    }
    if (!tapHit(ctx, "bond_fill/config_change", CONFIRM_BTN_ROI, 0.06)) {
      ctx.fail("未命中「配置变更」按钮");
    }
    ctx.sleep(1000);
    ctx.refresh();
    if (!onEditPage(ctx)) {
      ctx.fail("未能进入编队编辑页");
    }

    const servantCands = loadInventoryCandidates(ctx, invFile, "servants");
    const equipCands = loadInventoryCandidates(ctx, equipFile, "equips");
    const initCost = readCost(ctx);
    if (!initCost) {
      abortSafely(ctx);
      ctx.fail("COST 读取失败，已放弃补齐");
    }
    ctx.log("info", `bond_fill: 当前 COST ${initCost.used}/${initCost.max}，从者候选 ${servantCands.length}，礼装候选 ${equipCands.length}`);

    let fills = 0;
    const readEmpty = (): EmptyResp | null =>
      ctx.callNative("fgo.formation-read-slots", JSON.stringify({ reuse_frame: true, slot_empty_only: true })) as EmptyResp | null;

    // 1. 仅填真正空的从者槽
    for (let i = 0; i < SERVANT_SLOTS.length && fills < maxFills && !ctx.cancelled(); i++) {
      ctx.refresh();
      if (ctx.match("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i]) !== null) continue;
      const emp = readEmpty();
      if (!emp || !emp.ok || !emp.slots?.[i]?.servant_empty) continue;
      ctx.tapRoi(SERVANT_SLOTS[i]);
      ctx.sleep(1000);
      if (!ensureListReady(ctx, true)) {
        abortSafely(ctx);
        ctx.fail("从者选择列表未就绪");
      }
      const chosen = chooseServant(ctx, servantCands, 15);
      if (!onEditPage(ctx)) tapHit(ctx, "summon/back", BACK_ROI, 0.06);
      ctx.sleep(1000);
      if (!chosen) {
        ctx.log("warn", `bond_fill: 槽 ${i + 1} 未找到可用从者候选，跳过`);
        continue;
      }
      ctx.refresh();
      const costNow = readCost(ctx);
      if (!costNow || costNow.used > costNow.max) {
        abortSafely(ctx);
        ctx.fail("COST 超限或读取失败，已放弃补齐");
      }
      fills++;
    }

    // 2. 填空礼装槽（allowReplace=true 时可先卸下再重配）
    for (let i = 0; i < EQUIP_SLOTS.length && fills < maxFills && !ctx.cancelled(); i++) {
      ctx.refresh();
      if (ctx.match("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i]) !== null) continue;
      const emp = readEmpty();
      let isEmpty = emp?.ok === true && emp.slots?.[i]?.equip_empty === true;
      if (!isEmpty && allowReplace) {
        ctx.tapRoi(EQUIP_SLOTS[i]);
        ctx.sleep(900);
        if (tapHit(ctx, "bond_fill/unequip", UNEQUIP_ROI, 0.22)) {
          ctx.sleep(400);
          ctx.refresh();
          tapHit(ctx, "bond_fill/equip_confirm", EQUIP_CONFIRM_ROI, 0.06);
          ctx.sleep(900);
          ctx.refresh();
          const emp2 = readEmpty();
          isEmpty = emp2?.ok === true && emp2.slots?.[i]?.equip_empty === true;
        }
      }
      if (!isEmpty) continue;
      ctx.tapRoi(EQUIP_SLOTS[i]);
      ctx.sleep(1000);
      if (!ensureListReady(ctx, false)) {
        abortSafely(ctx);
        ctx.fail("礼装选择列表未就绪");
      }
      const chosen = chooseEquip(ctx, equipCands, 20);
      if (!onEditPage(ctx)) tapHit(ctx, "summon/back", BACK_ROI, 0.06);
      ctx.sleep(1000);
      if (!chosen) {
        ctx.log("warn", `bond_fill: 礼装槽 ${i + 1} 未找到可用礼装候选，跳过`);
        continue;
      }
      ctx.refresh();
      const costNow = readCost(ctx);
      if (!costNow || costNow.used > costNow.max) {
        abortSafely(ctx);
        ctx.fail("COST 超限或读取失败，已放弃补齐");
      }
      fills++;
    }

    ctx.refresh();
    if (!onEditPage(ctx)) {
      abortSafely(ctx);
      ctx.fail("最终提交前不在编队编辑页");
    }
    const finalCost = readCost(ctx);
    if (!finalCost || finalCost.used > finalCost.max || finalCost.used < initCost.used) {
      abortSafely(ctx);
      ctx.fail("最终 COST 复核异常，已放弃提交");
    }
    if (!tapHit(ctx, "bond_fill/formation_confirm", DECIDE_BTN_ROI, 0.06)) {
      abortSafely(ctx);
      ctx.fail("未命中「编队决定」按钮");
    }
    ctx.sleep(1200);
    ctx.log("info", `bond_fill 完成：填入 ${fills} 个空位，COST ${finalCost.used}/${finalCost.max}`);
  },
};

export default flow;
