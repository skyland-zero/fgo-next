import type { FlowContext, FlowModule, Rect } from "../../types/fgo";

// 只读读取游戏内 10 个编队栏（TS 移植自 games/fgo/core/formation_ui.zig importFromGame）。
// 密集特征匹配走只读 native 查询 fgo.formation-read-slots（带进程内缓存）；
// 切栏、助战位判定、去重、校验与落盘 formations.json 全部在 TS。

const CONFIRM_BTN_ROI: Rect = { x: 160, y: 640, w: 125, h: 75 };
const DECIDE_BTN_ROI: Rect = { x: 1070, y: 620, w: 200, h: 95 };
const TEAM_INDEX_ROI: Rect = { x: 452, y: 34, w: 828 - 452, h: 62 - 34 };
const TH = 0.06;
const FORMATION_COUNT = 10;
const SLOT_COUNT = 6;

const SERVANT_SLOTS: readonly Rect[] = [
  { x: 41, y: 160, w: 187, h: 276 },
  { x: 241, y: 160, w: 187, h: 276 },
  { x: 440, y: 160, w: 187, h: 276 },
  { x: 654, y: 160, w: 187, h: 276 },
  { x: 854, y: 160, w: 187, h: 276 },
  { x: 1055, y: 160, w: 188, h: 276 },
];

interface ReadSlot {
  index: number;
  servant_id: string;
  servant_score: number;
  servant_second: number;
  servant_empty: boolean;
  equip_id: string;
  equip_score: number;
  equip_second: number;
  equip_empty: boolean;
}

interface ReadSlotsResp {
  ok: boolean;
  error?: string;
  serv_groups?: number;
  equip_groups?: number;
  equips_ready?: boolean;
  slots?: ReadSlot[];
}

interface FormationSlotJson {
  servant_id: string;
  equip_id: string;
  support: boolean;
}

interface FormationEntryJson {
  slot: number;
  name: string;
  slots: FormationSlotJson[];
}

interface FormationsConfigJson {
  version: number;
  formations: FormationEntryJson[];
}

function onConfirmPage(ctx: FlowContext): boolean {
  return ctx.match("bond_fill/config_change", TH, CONFIRM_BTN_ROI) !== null;
}

function onEditPage(ctx: FlowContext): boolean {
  if (onConfirmPage(ctx)) return false;
  return ctx.match("bond_fill/formation_confirm", TH, DECIDE_BTN_ROI) !== null;
}

function getTeamIndex(ctx: FlowContext): number | null {
  const hit = ctx.match("teamindex", 0.05, TEAM_INDEX_ROI);
  if (!hit) return null;
  return Math.trunc((hit.x - 452) / 25);
}

function teamTabRect(index: number): Rect {
  const cx = 465 + 25 * Math.min(14, Math.max(0, index));
  return { x: cx - 6, y: 50 - 10, w: 12, h: 20 };
}

function switchTabVerified(ctx: FlowContext, slot: number): boolean {
  const cur = getTeamIndex(ctx);
  if (cur !== null && cur + 1 === slot) return true;
  if (cur === null && !onConfirmPage(ctx) && !onEditPage(ctx)) {
    ctx.log("error", `formation_import: 不在编队页，拒绝切换编队栏 ${slot}`);
    return false;
  }
  ctx.tapRoi(teamTabRect(slot - 1));
  for (let i = 0; i < 8 && !ctx.cancelled(); i++) {
    ctx.sleep(220);
    ctx.refresh();
    const now = getTeamIndex(ctx);
    if (now !== null && now + 1 === slot) {
      ctx.sleep(950);
      ctx.refresh();
      const confirmed = getTeamIndex(ctx);
      if (confirmed !== null && confirmed + 1 === slot) return true;
    }
  }
  ctx.log("error", `formation_import: 切换游戏编队栏 ${slot} 失败`);
  return false;
}

function detectSupportSlot(ctx: FlowContext): number | null {
  let bestIdx: number | null = null;
  let bestScore = 1.0;
  for (let i = 0; i < SERVANT_SLOTS.length; i++) {
    const hit = ctx.match("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i]);
    if (hit && hit.score < bestScore) {
      bestScore = hit.score;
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

function defaultConfig(): FormationsConfigJson {
  const formations: FormationEntryJson[] = [];
  for (let s = 1; s <= FORMATION_COUNT; s++) {
    const slots: FormationSlotJson[] = [];
    for (let i = 0; i < SLOT_COUNT; i++) {
      slots.push({ servant_id: "", equip_id: "", support: false });
    }
    formations.push({ slot: s, name: "", slots });
  }
  return { version: 1, formations };
}

function loadExistingNames(): FormationsConfigJson {
  return defaultConfig();
}

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    ctx.refresh();
    if (!onConfirmPage(ctx) && !onEditPage(ctx)) {
      ctx.fail("读取编队需要停在游戏「队伍确认」或「编队编辑」页面（未识别到当前界面）");
    }

    let cfg = loadExistingNames();
    const preservedSupport: ({ servant_id: string; equip_id: string } | null)[] = Array.from(
      { length: FORMATION_COUNT },
      () => null,
    );
    try {
      const existing = ctx.readData("formations.json");
      if (existing) {
        const parsed = JSON.parse(existing) as Partial<FormationsConfigJson>;
        if (parsed && Array.isArray(parsed.formations)) {
          for (const f of parsed.formations) {
            if (typeof f.slot === "number" && f.slot >= 1 && f.slot <= FORMATION_COUNT) {
              if (typeof f.name === "string") {
                cfg.formations[f.slot - 1].name = f.name;
              }
              if (Array.isArray(f.slots)) {
                const sp = f.slots.find((s) => s && s.support === true);
                if (sp && (sp.servant_id || sp.equip_id)) {
                  preservedSupport[f.slot - 1] = {
                    servant_id: typeof sp.servant_id === "string" ? sp.servant_id : "",
                    equip_id: typeof sp.equip_id === "string" ? sp.equip_id : "",
                  };
                }
              }
            }
          }
        }
      }
    } catch {
      ctx.log("warn", "formation_import: 读取现有 formations.json 名称/助战配置失败，使用默认值");
    }

    let totalServants = 0;
    let totalEquips = 0;
    for (let slot = 1; slot <= FORMATION_COUNT && !ctx.cancelled(); slot++) {
      ctx.refresh();
      if (!switchTabVerified(ctx, slot)) {
        ctx.fail(`切换游戏编队栏 ${slot} 失败，未覆盖本地配置`);
      }
      ctx.refresh();
      const resp = ctx.callNative(
        "fgo.formation-read-slots",
        JSON.stringify({ reuse_frame: true, include_equips: true }),
      ) as ReadSlotsResp | null;
      if (!resp || !resp.ok || !Array.isArray(resp.slots) || resp.slots.length !== SLOT_COUNT) {
        ctx.fail(`读取编队栏 ${slot} 槽位失败: ${resp?.error ?? "invalid_response"}`);
      }
      if (slot === 1) {
        ctx.log(
          "info",
          `formation_import: 候选特征从者 ${resp.serv_groups ?? 0} 组 / 礼装 ${resp.equip_groups ?? 0} 组 (equips_ready=${String(resp.equips_ready)})`,
        );
      }

      const supportIdx = detectSupportSlot(ctx);
      const entry = cfg.formations[slot - 1];
      const seenServants = new Set<string>();
      let tabServants = 0;
      let tabEquips = 0;

      for (let i = 0; i < SLOT_COUNT; i++) {
        const rs = resp.slots[i];
        if (supportIdx === i) {
          const keep = preservedSupport[slot - 1];
          entry.slots[i] = {
            servant_id: keep?.servant_id ?? "",
            equip_id: keep?.equip_id ?? "",
            support: true,
          };
          continue;
        }
        let sid = rs.servant_id || "";
        if (sid && seenServants.has(sid)) {
          sid = "";
        } else if (sid) {
          seenServants.add(sid);
          tabServants++;
        } else if (!rs.servant_empty) {
          ctx.log("warn", `formation_import: 栏 ${slot} 槽 ${i + 1} 从者低置信未识别，留空`);
        }
        const eid = rs.equip_id || "";
        if (eid) tabEquips++;
        entry.slots[i] = { servant_id: sid, equip_id: eid, support: false };
      }
      if (supportIdx === null) {
        ctx.log("warn", `formation_import: 编队栏 ${slot} 未识别到助战位，保留第 3 格原识别结果`);
      }
      totalServants += tabServants;
      totalEquips += tabEquips;
      ctx.log("info", `读取游戏编队栏 ${slot}：从者 ${tabServants}、礼装 ${tabEquips}`);
    }

    ctx.writeData("formations.json", JSON.stringify(cfg, null, 2));
    ctx.log("info", `游戏编队读取完成：10 栏，共识别从者 ${totalServants}、礼装 ${totalEquips}，已写入 formations.json`);
  },
};

export default flow;
