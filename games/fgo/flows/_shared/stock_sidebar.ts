import type { FlowContext, Hit, Rect } from "../../types/fgo";
import { isMainInterface, returnToMain } from "./screen";

// 从者强化选择页右侧「所持栏位」矩阵直读（exp/atk/hp 三页签 8×5）与左上「持有从者 X/Y」。
// 全程模板命中驱动导航与页签确认，矩阵数值由只读能力 fgo.stock-sidebar-read 提供
// （暗态 0 零 OCR，非零白字黑描边格隔离放大后 OCR，任一格无法解析即 fail-closed）。

export type StockTab = "exp" | "atk" | "hp";

export interface StockTabRead {
  ok: boolean;
  tab: StockTab;
  total: number;
  nonzero_cells: number;
  ocr_cells: number;
  unreadable: Array<{ row: number; col: number; raw: string }>;
  rows: number[][];
}

export interface HeldStockSnapshot {
  ok: boolean;
  reason: string;
  heldServantsTotal: number | null;
  heldServantsCap: number | null;
  exp: StockTabRead | null;
  atkFou: StockTabRead | null;
  hpFou: StockTabRead | null;
}

const R = {
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 } as Rect,
  enhanceIcon: { x: 300, y: 500, w: 400, h: 220 } as Rect,
  servantUpBar: { x: 620, y: 80, w: 620, h: 620 } as Rect,
  interfaceMark: { x: 77, y: 293, w: 240, h: 216 } as Rect,
  stockHeader: { x: 1020, y: 170, w: 200, h: 50 } as Rect,
  stockTabs: { x: 1030, y: 200, w: 250, h: 65 } as Rect,
  heldServantCount: { x: 200, y: 98, w: 230, h: 54 } as Rect,
  closeBtn: { x: 0, y: 0, w: 230, h: 100 } as Rect,
} as const;

const TH = {
  menu: 0.05,
  enhanceIcon: 0.14,
  bar: 0.08,
  interfaceMark: 0.14,
  header: 0.05,
  tabActive: 0.015,
  tabInactive: 0.03,
  close: 0.06,
} as const;

function refreshOk(ctx: FlowContext): boolean {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}

export function stockSidebarVisible(ctx: FlowContext): boolean {
  return ctx.match("stock/header", TH.header, R.stockHeader) !== null;
}

export function parseFractionPair(text: string): { count: number; cap: number } | null {
  const m = text.replace(/[,\s\u3000]/g, "").match(/(\d+)\/(\d+)/);
  if (!m) return null;
  const count = parseInt(m[1], 10);
  const cap = parseInt(m[2], 10);
  if (!isFinite(count) || !isFinite(cap) || cap <= 0 || count < 0 || count > cap + 500) return null;
  return { count, cap };
}

export function readHeldServantsHeader(ctx: FlowContext): { count: number; cap: number } | null {
  for (let i = 0; i < 3; i++) {
    try {
      const text = ctx.ocr(R.heldServantCount);
      const parsed = parseFractionPair(text);
      if (parsed) return parsed;
    } catch (e) {
      // retry once after short settle
    }
    ctx.sleep(200);
    if (!refreshOk(ctx)) return null;
  }
  return null;
}

/// 导航至「从者强化 → 从者选择页」并确认右侧「所持栏位」标题锚点可见。
export function enterEnhanceServantSelect(ctx: FlowContext): boolean {
  if (!refreshOk(ctx)) return false;
  if (stockSidebarVisible(ctx)) return true;

  const tryDirect = (): boolean => {
    const mark = ctx.match("enhance/interface_mark", TH.interfaceMark, R.interfaceMark);
    if (mark) {
      ctx.tapHit(mark);
      for (let i = 0; i < 15; i++) {
        ctx.sleep(250);
        if (!refreshOk(ctx)) return false;
        if (stockSidebarVisible(ctx)) return true;
      }
    }
    return false;
  };
  if (tryDirect()) return true;

  if (!isMainInterface(ctx)) {
    if (!returnToMain(ctx, { maxSteps: 6, stepSleepMs: 900, refresh: () => refreshOk(ctx) })) {
      ctx.log("warn", "[所持栏位] 未能回到主界面");
      return false;
    }
  }
  let enhanceIcon: Hit | null = null;
  for (let i = 0; i < 3 && !enhanceIcon; i++) {
    const menuHit = ctx.match("menu", TH.menu, R.mainMenu) || ctx.match("menu_cn", TH.menu, R.mainMenu);
    if (!menuHit) {
      ctx.sleep(450);
      if (!refreshOk(ctx)) return false;
      continue;
    }
    ctx.tapHit(menuHit);
    for (let j = 0; j < 8; j++) {
      ctx.sleep(250);
      if (!refreshOk(ctx)) return false;
      enhanceIcon = ctx.match("enhance/menu_enhance_icon", TH.enhanceIcon, R.enhanceIcon);
      if (enhanceIcon) break;
    }
  }
  if (!enhanceIcon) {
    ctx.log("warn", "[所持栏位] 未找到「强化」菜单入口");
    return false;
  }
  ctx.tapHit(enhanceIcon);
  let upBar: Hit | null = null;
  for (let i = 0; i < 12 && !upBar; i++) {
    ctx.sleep(250);
    if (!refreshOk(ctx)) return false;
    upBar = ctx.match("enhance/servant_up_bar", TH.bar, R.servantUpBar);
  }
  if (!upBar) {
    ctx.log("warn", "[所持栏位] 未找到「从者强化」入口");
    return false;
  }
  ctx.tapHit(upBar);
  for (let i = 0; i < 14; i++) {
    ctx.sleep(250);
    if (!refreshOk(ctx)) return false;
    if (ctx.match("enhance/interface_mark", TH.interfaceMark, R.interfaceMark)) {
      return tryDirect();
    }
  }
  ctx.log("warn", "[所持栏位] 未进入从者强化主界面");
  return false;
}

function ensureTabActive(ctx: FlowContext, tab: StockTab): boolean {
  const activeTpl = "stock/tab_" + tab + "_active";
  const inactiveTpl = "stock/tab_" + tab + "_inactive";
  for (let attempt = 0; attempt < 3; attempt++) {
    if (!refreshOk(ctx)) return false;
    if (ctx.match(activeTpl, TH.tabActive, R.stockTabs) !== null) return true;
    const hit = ctx.match(inactiveTpl, TH.tabInactive, R.stockTabs);
    if (!hit) {
      ctx.sleep(300);
      continue;
    }
    ctx.tapHit(hit);
    for (let j = 0; j < 8; j++) {
      ctx.sleep(200);
      if (!refreshOk(ctx)) return false;
      if (ctx.match(activeTpl, TH.tabActive, R.stockTabs) !== null) return true;
    }
  }
  return false;
}

function readActiveTab(ctx: FlowContext, tab: StockTab): StockTabRead | null {
  let last: StockTabRead | null = null;
  for (let attempt = 0; attempt < 2; attempt++) {
    if (attempt > 0) {
      ctx.sleep(350);
      if (!refreshOk(ctx)) return last;
    }
    let raw: unknown = null;
    try {
      raw = ctx.callNative("fgo.stock-sidebar-read", JSON.stringify({ reuse_frame: true }));
    } catch (e) {
      ctx.log("warn", "[所持栏位] read(" + tab + ") 失败: " + String(e));
      continue;
    }
    if (!raw || typeof raw !== "object") continue;
    const r = raw as StockTabRead;
    if (r.tab !== tab || !Array.isArray(r.rows)) continue;
    last = r;
    if (r.ok && r.unreadable.length === 0) return r;
    ctx.log("warn", "[所持栏位] 页签 " + tab + " 存在未读格(" + r.unreadable.length + "): " + JSON.stringify(r.unreadable));
  }
  return last;
}

/// 读取「从者强化 → 从者选择页」的真从者总数及三个「所持栏位」矩阵页签。
export function readEnhanceStock(ctx: FlowContext): HeldStockSnapshot {
  const fail = (reason: string): HeldStockSnapshot => ({
    ok: false,
    reason,
    heldServantsTotal: null,
    heldServantsCap: null,
    exp: null,
    atkFou: null,
    hpFou: null,
  });
  if (!refreshOk(ctx) || !stockSidebarVisible(ctx)) {
    return fail("当前不在从者强化选择页（未见所持栏位锚点）");
  }
  const header = readHeldServantsHeader(ctx);
  if (!header) {
    ctx.log("warn", "[所持栏位] 左上「持有从者」总数 OCR 失败");
  }
  const results: Record<StockTab, StockTabRead | null> = { exp: null, atk: null, hp: null };
  for (const tab of ["exp", "atk", "hp"] as const) {
    if (ctx.cancelled()) return fail("已取消");
    if (!ensureTabActive(ctx, tab)) {
      return {
        ok: false,
        reason: "未能切换到所持栏位页签 " + tab,
        heldServantsTotal: header ? header.count : null,
        heldServantsCap: header ? header.cap : null,
        exp: results.exp,
        atkFou: results.atk,
        hpFou: results.hp,
      };
    }
    const read = readActiveTab(ctx, tab);
    results[tab] = read;
    if (!read || !read.ok) {
      return {
        ok: false,
        reason: "所持栏位页签 " + tab + " 读数不完整",
        heldServantsTotal: header ? header.count : null,
        heldServantsCap: header ? header.cap : null,
        exp: results.exp,
        atkFou: results.atk,
        hpFou: results.hp,
      };
    }
    ctx.log("info", "[所持栏位] " + tab + "=" + read.total + " (非零格=" + read.nonzero_cells + ", OCR=" + read.ocr_cells + ")");
  }
  return {
    ok: header !== null,
    reason: header ? "" : "持有从者总数 OCR 失败",
    heldServantsTotal: header ? header.count : null,
    heldServantsCap: header ? header.cap : null,
    exp: results.exp,
    atkFou: results.atk,
    hpFou: results.hp,
  };
}

export function exitEnhanceToMain(ctx: FlowContext): boolean {
  try {
    for (let step = 0; step < 9; step++) {
      if (ctx.cancelled()) return false;
      if (!refreshOk(ctx)) return false;
      if (isMainInterface(ctx)) return true;
      const closeHit = ctx.match("stock/select_close", 0.01, R.closeBtn);
      if (closeHit) {
        ctx.tapHit(closeHit);
        ctx.sleep(800);
        continue;
      }
      // 关闭顶层页后切回终端主界面会有数秒黑屏/加载过渡；此时既无关闭也无返回模板，
      // 不能立刻判失败。先原地轮询等待主界面出现，期间若又回到可关闭页则交由上层继续点。
      let sawClose = false;
      for (let i = 0; i < 20; i++) {
        ctx.sleep(350);
        if (ctx.cancelled()) return false;
        if (!refreshOk(ctx)) continue;
        if (isMainInterface(ctx)) return true;
        if (ctx.match("stock/select_close", 0.01, R.closeBtn)) {
          sawClose = true;
          break;
        }
      }
      if (sawClose) continue;
      if (returnToMain(ctx, { maxSteps: 4, stepSleepMs: 800, refresh: () => refreshOk(ctx) })) return true;
      break;
    }
    return refreshOk(ctx) && isMainInterface(ctx);
  } catch (e) {
    ctx.log("warn", "[所持栏位] 退出强化页异常: " + String(e));
    return false;
  }
}
