import type { FlowContext, Rect } from "../../types/fgo";
import { isMainInterface, returnToMain } from "./screen";

// 灵基保管室导航（自 archive_embers 抽出共用）：主界面 → 菜单 → 编队 → 灵基保管室，
// 并切到指定转移方向。全程模板命中驱动，失败 fail-closed 返回原因，绝不盲点。
// direction="toHeld"：保管室 → 所持栏位（列表源侧=保管室，扫保管室内容/取种火）；
// direction="toArchive"：所持栏位 → 保管室（列表源侧=所持栏位，扫所持种火）；
// 以 dir_active 模板有无作方向确认（两态互斥切换按钮）。

const R = {
  full: { x: 0, y: 0, w: 1280, h: 720 } as Rect,
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 } as Rect,
  formationEntry: { x: 185, y: 521, w: 235, h: 178 } as Rect,
  entry: { x: 600, y: 300, w: 680, h: 400 } as Rect,
  title: { x: 900, y: 0, w: 380, h: 100 } as Rect,
  dirTop: { x: 1050, y: 175, w: 200, h: 120 } as Rect,
  filterBtn: { x: 800, y: 80, w: 300, h: 110 } as Rect,
  filterReset: { x: 100, y: 590, w: 320, h: 90 } as Rect,
  filterDecide: { x: 900, y: 580, w: 350, h: 120 } as Rect,
} as const;

const TH = {
  title: 0.05,
  dirActive: 0.03,
  entry: 0.1,
  menu: 0.05,
  button: 0.14,
  filterBlue: 0.03,
  filterActive: 0.01,
  reset: 0.25,
  decide: 0.02,
} as const;

export function archiveTitleVisible(ctx: FlowContext): boolean {
  return ctx.match("archive/title", TH.title, R.title) !== null;
}

export interface ArchiveNavResult {
  ok: boolean;
  reason: string;
}

const ok = (): ArchiveNavResult => ({ ok: true, reason: "" });
const fail = (reason: string): ArchiveNavResult => ({ ok: false, reason });

export interface OpenArchiveOptions {
  direction?: "toHeld" | "toArchive";
  label?: string;
}

export function openArchive(ctx: FlowContext, optsIn?: OpenArchiveOptions): ArchiveNavResult {
  const direction = optsIn?.direction ?? "toHeld";
  const tag = "[" + (optsIn?.label ?? "保管室") + "] ";
  const log = (level: "debug" | "info" | "warn" | "error", msg: string): void => ctx.log(level, tag + msg);
  const refresh = (): boolean => {
    try {
      ctx.refresh();
      return true;
    } catch (e) {
      log("warn", "截图失败");
      return false;
    }
  };

  if (!refresh()) return fail("截图失败");
  if (!isMainInterface(ctx)) {
    if (!returnToMain(ctx, { maxSteps: 6, stepSleepMs: 1000, refresh })) {
      return fail("未能回到主界面");
    }
  }
  let openedMenu = false;
  for (let i = 0; i < 3 && !openedMenu; i++) {
    const menuHit = ctx.match("menu", TH.menu, R.mainMenu) || ctx.match("menu_cn", TH.menu, R.mainMenu);
    if (!menuHit) {
      ctx.sleep(500);
      if (!refresh()) return fail("截图失败");
      continue;
    }
    ctx.tapHit(menuHit);
    ctx.sleep(1200);
    if (!refresh()) return fail("截图失败");
    openedMenu = ctx.match("inventory/formation", TH.button, R.formationEntry) !== null || ctx.match("archive/entry", TH.entry, R.entry) !== null;
  }
  if (!openedMenu) return fail("主界面菜单未能打开");
  const formHit = ctx.match("inventory/formation", TH.button);
  if (!formHit) return fail("菜单中未找到「编队」入口");
  ctx.tapHit(formHit);
  ctx.sleep(1500);
  if (!refresh()) return fail("截图失败");
  let entryHit = ctx.match("archive/entry", TH.entry, R.entry);
  for (let i = 0; i < 5 && !entryHit; i++) {
    ctx.sleep(600);
    if (!refresh()) return fail("截图失败");
    entryHit = ctx.match("archive/entry", TH.entry, R.entry);
  }
  if (!entryHit) return fail("编队菜单未找到「灵基保管室」入口");
  ctx.tapHit(entryHit);
  ctx.sleep(1800);
  let onArchive = false;
  for (let i = 0; i < 8; i++) {
    if (!refresh()) return fail("截图失败");
    if (ctx.match("archive/title", TH.title, R.title) !== null) {
      onArchive = true;
      break;
    }
    ctx.sleep(500);
  }
  if (!onArchive) return fail("未进入灵基保管室页面");

  const dirActive = (): boolean => ctx.match("archive/dir_active", TH.dirActive, R.dirTop) !== null;
  if (direction === "toHeld") {
    for (let i = 0; i < 4; i++) {
      if (!refresh()) return fail("截图失败");
      if (dirActive()) break;
      const blue = ctx.match("archive/dir_btn", TH.button, R.dirTop);
      if (!blue) return fail("未识别到保管室方向切换按钮");
      ctx.tapHit(blue);
      ctx.sleep(900);
    }
    if (!refresh()) return fail("截图失败");
    if (!dirActive()) return fail("未能切到「灵基保管室 → 所持栏位」方向");
    log("info", "已切到「灵基保管室 → 所持栏位」方向");
  } else {
    for (let i = 0; i < 4; i++) {
      if (!refresh()) return fail("截图失败");
      if (!dirActive()) break;
      const blue = ctx.match("archive/dir_btn", TH.button, R.dirTop);
      if (!blue) return fail("未识别到保管室方向切换按钮");
      ctx.tapHit(blue);
      ctx.sleep(900);
    }
    if (!refresh()) return fail("截图失败");
    if (dirActive()) return fail("未能切到「所持栏位 → 灵基保管室」方向");
    log("info", "已切到「所持栏位 → 灵基保管室」方向");
  }
  return ok();
}

/// 保管室筛选重置：打开筛选面板 → 回到初始设定 → 决定关闭并复核面板已关。
/// 与 archive_embers 的重置段同模板同 ROI；重置失败 fail-closed，禁止未知筛选扫描。
export function resetArchiveFilter(ctx: FlowContext, label?: string): ArchiveNavResult {
  const tag = "[" + (label ?? "保管室") + "] ";
  const log = (level: "debug" | "info" | "warn" | "error", msg: string): void => ctx.log(level, tag + msg);
  const refresh = (): boolean => {
    try {
      ctx.refresh();
      return true;
    } catch (e) {
      log("warn", "截图失败");
      return false;
    }
  };
  const panelOpen = (): boolean => ctx.match("archive/decide_btn", TH.decide, R.filterDecide) !== null;

  if (!refresh()) return fail("截图失败");
  let opened = panelOpen();
  for (let i = 0; i < 3 && !opened; i++) {
    const fb =
      ctx.match("enhance/filter_btn_active", TH.filterActive, R.filterBtn) ||
      ctx.match("inventory/filter_btn_blue", TH.filterBlue, R.filterBtn) ||
      ctx.match("enhance/filter_btn", TH.button, R.filterBtn);
    if (!fb) {
      ctx.sleep(300);
      if (!refresh()) return fail("截图失败");
      continue;
    }
    ctx.tapHit(fb);
    ctx.sleep(1000);
    if (!refresh()) return fail("截图失败");
    opened = panelOpen();
  }
  if (!opened) return fail("保管室筛选面板未打开");

  let resetDone = false;
  for (let i = 0; i < 4; i++) {
    const rh = ctx.match("giftbox/初始设定按钮", TH.reset, R.filterReset);
    if (!rh) {
      if (resetDone) break;
      ctx.sleep(350);
      if (!refresh()) return fail("截图失败");
      continue;
    }
    ctx.tapHit(rh);
    ctx.sleep(500);
    if (!refresh()) return fail("截图失败");
    resetDone = true;
    log("info", "保管室筛选已重置（回到初始设定）");
    break;
  }
  if (!resetDone) return fail("筛选面板未找到「回到初始设定」按钮");

  const decideHit = ctx.match("archive/decide_btn", TH.decide, R.filterDecide);
  if (!decideHit) return fail("筛选面板未找到「决定」按钮");
  ctx.tapHit(decideHit);
  ctx.sleep(1000);
  if (!refresh()) return fail("截图失败");
  if (panelOpen()) return fail("筛选面板关闭失败");
  return ok();
}
