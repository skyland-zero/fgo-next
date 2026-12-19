import type { FlowContext, Hit, Rect } from "../../types/fgo";
import { isMainInterface, returnToMain } from "./screen";

// 灵基保管室取对应职阶种火（TS 编排，公共模块）。
// 入口：主界面 → 菜单 → 编队 → 灵基保管室；切成「灵基保管室 → 所持栏位」方向，
// 先重置筛选，再只筛「经验值 + 目标职阶 + 配置星级」，逐张勾选可见种火并「决定」取出。
// 安全约束：筛选未确认/选中计数为 0/未识别到经验值标签时绝不点击决定；绝不贩卖、不改动从者/礼装。

const R = {
  full: { x: 0, y: 0, w: 1280, h: 720 } as Rect,
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 } as Rect,
  formationEntry: { x: 185, y: 521, w: 235, h: 178 } as Rect,
  entry: { x: 600, y: 300, w: 680, h: 400 } as Rect,
  dirTop: { x: 1050, y: 175, w: 200, h: 120 } as Rect,
  filterBtn: { x: 800, y: 80, w: 300, h: 110 } as Rect,
  filterReset: { x: 100, y: 590, w: 320, h: 90 } as Rect,
  emptyText: { x: 100, y: 380, w: 900, h: 140 } as Rect,
  listLabels: { x: 50, y: 160, w: 1000, h: 560 } as Rect,
  selectedCount: { x: 370, y: 105, w: 280, h: 45 } as Rect,
  panelRegion: { x: 200, y: 150, w: 900, h: 470 } as Rect,
  starRow: { x: 0, y: 0, w: 1280, h: 720 } as Rect,
  filterDecide: { x: 900, y: 580, w: 350, h: 120 } as Rect,
  mainDecide: { x: 1010, y: 615, w: 250, h: 95 } as Rect,
} as const;

const TH = {
  title: 0.08,
  dirActive: 0.03,
  entry: 0.10,
  menu: 0.05,
  button: 0.14,
  reset: 0.25,
  decide: 0.02,
  star: 0.02,
  kind: 0.015,
  empty: 0.15,
  expLabel: 0.12,
} as const;

const CLASS_TEMPLATE: { [k: string]: string } = {
  saber: "archive/class_saber",
  archer: "archive/class_archer",
  lancer: "archive/class_lancer",
  rider: "archive/class_rider",
  caster: "archive/class_caster",
  assassin: "archive/class_assassin",
  berserker: "archive/class_berserker",
  shielder: "archive/class_shielder",
  ruler: "archive/class_ruler",
  avenger: "archive/class_avenger",
  mooncancer: "archive/class_mooncancer",
  alterego: "archive/class_alterego",
  foreigner: "archive/class_foreigner",
  pretender: "archive/class_pretender",
  beast: "archive/class_beast",
};

export interface ArchiveOptions {
  /** 取出种类："exp"=经验值种火（默认），"fou"=1~3★芙芙（强制排除 4★/5★）。 */
  kind?: "exp" | "fou";
  servantClass?: string;
  star1?: boolean;
  star2?: boolean;
  star3?: boolean;
  star4?: boolean;
  star5?: boolean;
  maxSelect?: number;
  label?: string;
}

export interface ArchiveResult {
  ok: boolean;
  moved: number;
  empty: boolean;
  reason: string;
}

export function runArchiveEmbers(ctx: FlowContext, optsIn: ArchiveOptions): ArchiveResult {
  const kind: "exp" | "fou" = optsIn.kind === "fou" ? "fou" : "exp";
  const opts = {
    kind,
    servantClass: (optsIn.servantClass || "").toLowerCase(),
    star1: kind === "fou" ? optsIn.star1 !== false : false,
    star2: kind === "fou" ? optsIn.star2 !== false : false,
    star3: optsIn.star3 !== false,
    // 安全硬锁：芙芙模式严禁勾选 4★/5★。
    star4: kind === "fou" ? false : optsIn.star4 !== false,
    star5: kind === "fou" ? false : optsIn.star5 !== false,
    maxSelect: Math.max(1, Math.min(15, Math.trunc(optsIn.maxSelect ?? 15))),
    label: optsIn.label || (kind === "fou" ? "保管室(芙芙)" : "保管室"),
  };
  const tag = "[" + opts.label + "] ";
  const log = (level: "debug" | "info" | "warn" | "error", msg: string): void => ctx.log(level, tag + msg);
  const result: ArchiveResult = { ok: false, moved: 0, empty: false, reason: "" };

  if (opts.kind === "fou") {
    if (!opts.star1 && !opts.star2 && !opts.star3) {
      result.reason = "未选择任何芙芙星级（1/2/3）";
      log("error", result.reason);
      return result;
    }
    // 保管室芙芙列表卡片几何与勾选确认尚未实机标定，暂 fail-closed 不盲点。
    result.reason = "灵基保管室 1~3★ 芙芙取出尚未实机标定（已跳过，避免误选）";
    log("warn", result.reason);
    return result;
  }
  if (!opts.star3 && !opts.star4 && !opts.star5) {
    result.reason = "未选择任何星级";
    log("error", result.reason);
    return result;
  }
  const classTpl = CLASS_TEMPLATE[opts.servantClass];
  if (!classTpl) {
    result.reason = "未知职阶: " + (opts.servantClass || "(空)");
    log("error", result.reason);
    return result;
  }

  const refresh = (): boolean => {
    try {
      ctx.refresh();
      return true;
    } catch (e) {
      log("warn", "截图失败");
      return false;
    }
  };

  // ---- 导航到灵基保管室 ----
  if (!refresh()) return result;
  if (!isMainInterface(ctx)) {
    if (!returnToMain(ctx, { maxSteps: 6, stepSleepMs: 1000, refresh })) {
      result.reason = "未能回到主界面";
      log("error", result.reason);
      return result;
    }
  }
  let openedMenu = false;
  for (let i = 0; i < 3 && !openedMenu; i++) {
    const menuHit = ctx.match("menu", TH.menu, R.mainMenu) || ctx.match("menu_cn", TH.menu, R.mainMenu);
    if (!menuHit) {
      ctx.sleep(500);
      if (!refresh()) return result;
      continue;
    }
    ctx.tapHit(menuHit);
    ctx.sleep(1200);
    if (!refresh()) return result;
    openedMenu = ctx.match("inventory/formation", TH.button, R.formationEntry) !== null || ctx.match("archive/entry", TH.entry, R.entry) !== null;
  }
  if (!openedMenu) {
    result.reason = "主界面菜单未能打开";
    log("error", result.reason);
    return result;
  }
  const formHit = ctx.match("inventory/formation", TH.button);
  if (!formHit) {
    result.reason = "菜单中未找到「编队」入口";
    log("error", result.reason);
    return result;
  }
  ctx.tapHit(formHit);
  ctx.sleep(1500);
  if (!refresh()) return result;
  let entryHit: Hit | null = null;
  for (let i = 0; i < 5 && !entryHit; i++) {
    entryHit = ctx.match("archive/entry", TH.entry, R.entry);
    if (!entryHit) {
      ctx.sleep(600);
      if (!refresh()) return result;
    }
  }
  if (!entryHit) {
    result.reason = "编队菜单未找到「灵基保管室」入口";
    log("error", result.reason);
    return result;
  }
  ctx.tapHit(entryHit);
  ctx.sleep(1800);
  let onArchive = false;
  for (let i = 0; i < 8; i++) {
    if (!refresh()) return result;
    if (ctx.match("archive/title", TH.title, R.full) !== null) {
      onArchive = true;
      break;
    }
    ctx.sleep(500);
  }
  if (!onArchive) {
    result.reason = "未进入灵基保管室页面";
    log("error", result.reason);
    return result;
  }

  // ---- 切换方向为「灵基保管室 → 所持栏位」 ----
  for (let i = 0; i < 4; i++) {
    if (!refresh()) return result;
    if (ctx.match("archive/dir_active", TH.dirActive, R.dirTop) !== null) break;
    const blue = ctx.match("archive/dir_btn", TH.button, R.dirTop);
    if (!blue) {
      result.reason = "未识别到保管室方向切换按钮";
      log("error", result.reason);
      return result;
    }
    ctx.tapHit(blue);
    ctx.sleep(900);
  }
  if (!refresh()) return result;
  if (ctx.match("archive/dir_active", TH.dirActive, R.dirTop) === null) {
    result.reason = "未能切到「灵基保管室 → 所持栏位」方向";
    log("error", result.reason);
    return result;
  }
  log("info", "已切到「灵基保管室 → 所持栏位」方向");

  // ---- 打开筛选 ----
  let panelOpen = false;
  for (let i = 0; i < 3 && !panelOpen; i++) {
    const fb = ctx.match("enhance/filter_btn_active", 0.01, R.filterBtn) || ctx.match("enhance/filter_btn", TH.button, R.filterBtn);
    if (!fb) {
      ctx.sleep(300);
      if (!refresh()) return result;
      continue;
    }
    ctx.tapHit(fb);
    ctx.sleep(1000);
    if (!refresh()) return result;
    panelOpen = ctx.match("archive/decide_btn", TH.decide, R.filterDecide) !== null;
  }
  if (!panelOpen) {
    result.reason = "保管室筛选面板未打开";
    log("error", result.reason);
    return result;
  }

  // ---- 先重置筛选（回到初始设定），再按经验值 + 目标职阶 + 星级应用筛选 ----
  let resetDone = false;
  for (let i = 0; i < 4; i++) {
    const rh = ctx.match("giftbox/初始设定按钮", TH.reset, R.filterReset);
    if (!rh) {
      if (resetDone) break;
      ctx.sleep(350);
      if (!refresh()) return result;
      continue;
    }
    ctx.tapHit(rh);
    ctx.sleep(500);
    if (!refresh()) return result;
    resetDone = true;
    log("info", "筛选已重置（回到初始设定）");
    break;
  }
  if (!resetDone) {
    result.reason = "筛选面板未找到「回到初始设定」按钮";
    log("error", result.reason);
    return result;
  }

  // 回到筛选面板顶部（稀有度 / 职阶）
  let prev = ctx.snapshot(R.panelRegion);
  for (let i = 0; i < 8; i++) {
    ctx.swipe(700 / 1280, 180 / 720, 700 / 1280, 520 / 720, 500);
    ctx.sleep(450);
    if (!refresh()) return result;
    const now = ctx.snapshot(R.panelRegion);
    if (ctx.diffRatio(prev, R.panelRegion) < 0.01) break;
    prev = now;
  }

  // 选星级（重置后均为蓝底未选中，点一次变为选中）
  const stars: [boolean, string][] = [
    [opts.star5, "archive/star5"],
    [opts.star4, "archive/star4"],
    [opts.star3, "archive/star3"],
  ];
  for (const [want, tpl] of stars) {
    if (!want) continue;
    let hit = ctx.match(tpl, TH.star, R.starRow);
    if (!hit) {
      // 极少数布局下顶部少露一行：小幅上滑再找一次
      ctx.swipe(700 / 1280, 480 / 720, 700 / 1280, 380 / 720, 300);
      ctx.sleep(300);
      if (!refresh()) return result;
      hit = ctx.match(tpl, TH.star, R.starRow);
    }
    if (!hit) {
      result.reason = "筛选面板未找到星级按钮 " + tpl;
      log("error", result.reason);
      return result;
    }
    ctx.tapHit(hit);
    ctx.sleep(220);
    if (!refresh()) return result;
    if (ctx.match(tpl, TH.star, R.starRow) !== null) {
      result.reason = "星级按钮点击后仍为未选中态 " + tpl;
      log("error", result.reason);
      return result;
    }
  }

  // 选目标职阶
  let classHit: Hit | null = null;
  for (let i = 0; i < 5 && !classHit; i++) {
    if (!refresh()) return result;
    classHit = ctx.match(classTpl, TH.kind, R.full);
    if (!classHit) {
      ctx.swipe(700 / 1280, 480 / 720, 700 / 1280, 360 / 720, 300);
      ctx.sleep(300);
    }
  }
  if (!classHit) {
    result.reason = "筛选面板未找到职阶按钮 " + opts.servantClass;
    log("error", result.reason);
    return result;
  }
  ctx.tapHit(classHit);
  ctx.sleep(220);
  if (!refresh()) return result;
  if (ctx.match(classTpl, TH.kind, R.full) !== null) {
    result.reason = "职阶按钮点击后仍为未选中态 " + opts.servantClass;
    log("error", result.reason);
    return result;
  }

  // 向下找「经验值」种类按钮
  let expHit: Hit | null = null;
  for (let i = 0; i < 18 && !expHit; i++) {
    if (!refresh()) return result;
    expHit = ctx.match("archive/exp_btn", TH.kind, R.full);
    if (!expHit) {
      ctx.swipe(700 / 1280, 480 / 720, 700 / 1280, 240 / 720, 300);
      ctx.sleep(280);
    }
  }
  if (!expHit) {
    result.reason = "筛选面板未找到「经验值」种类按钮";
    log("error", result.reason);
    return result;
  }
  ctx.tapHit(expHit);
  ctx.sleep(250);
  if (!refresh()) return result;
  if (ctx.match("archive/exp_btn", TH.kind, R.full) !== null) {
    result.reason = "「经验值」种类按钮点击后仍为未选中态";
    log("error", result.reason);
    return result;
  }

  const decideHit = (() => {
    if (!refresh()) return null;
    return ctx.match("archive/decide_btn", TH.decide, R.filterDecide);
  })();
  if (!decideHit) {
    result.reason = "筛选面板未找到「决定」按钮";
    log("error", result.reason);
    return result;
  }
  ctx.tapHit(decideHit);
  ctx.sleep(1000);
  if (!refresh()) return result;
  if (ctx.match("archive/decide_btn", TH.decide, R.filterDecide) !== null) {
    result.reason = "筛选面板关闭失败";
    log("error", result.reason);
    return result;
  }
  log("info", "已应用筛选：经验值 + " + opts.servantClass + " + 星级[" + (opts.star5 ? "5" : "") + (opts.star4 ? "4" : "") + (opts.star3 ? "3" : "") + "]");

  if (ctx.match("archive/empty_text", TH.empty, R.emptyText) !== null) {
    result.ok = true;
    result.empty = true;
    result.reason = "保管室没有符合条件的种火";
    log("info", result.reason);
    return result;
  }

  // ---- 勾选可见的经验值种火 ----
  const labels = ctx.matchAll("archive/exp_label", TH.expLabel, R.listLabels, opts.maxSelect);
  if (labels.length === 0) {
    result.reason = "筛选结果中未识别到经验值种火标签";
    log("warn", result.reason);
    return result;
  }
  let tapped = 0;
  for (const lb of labels.slice(0, opts.maxSelect)) {
    if (ctx.cancelled()) return result;
    // 标签命中中心到整卡中心偏移（1280×720）：卡片中心在「经验」标签上方约 82px。
    const cx = lb.x;
    const cy = lb.y - 82;
    if (cy < 180 || cy > 620) continue;
    ctx.tapRoi({ x: cx, y: cy, w: 1, h: 1 });
    ctx.sleep(160);
    tapped++;
  }
  if (tapped === 0) {
    result.reason = "没有可勾选的经验值种火";
    log("warn", result.reason);
    return result;
  }
  if (!refresh()) return result;
  let selected = -1;
  try {
    const txt = ctx.ocr(R.selectedCount);
    const m = txt.replace(/\s/g, "").match(/(\d+)\/(\d+)/);
    if (m) selected = parseInt(m[1], 10);
    log("info", "已勾选计数 OCR=[" + txt + "] selected=" + selected + " tapped=" + tapped);
  } catch (e) {
    log("warn", "已选中计数 OCR 失败");
  }
  if (selected <= 0) {
    result.reason = "勾选后已选中计数未确认（OCR=" + selected + "），拒绝点决定";
    log("error", result.reason);
    return result;
  }

  const mainDecide = ctx.match("archive/main_decide_active", TH.decide, R.mainDecide);
  if (!mainDecide) {
    result.reason = "保管室主界面未找到已激活的「决定」按钮";
    log("error", result.reason);
    return result;
  }
  ctx.tapHit(mainDecide);
  ctx.sleep(1200);
  if (!refresh()) return result;

  // 取出确认弹窗（若存在）：只点确认模板，不盲点。
  for (let i = 0; i < 3; i++) {
    const okHit =
      ctx.match("enhance/confirm_btn", TH.button, R.full) ||
      ctx.match("giftbox/领取确认按钮", TH.button, { x: 700, y: 518, w: 271, h: 79 });
    if (okHit) {
      ctx.tapHit(okHit);
      ctx.sleep(1200);
      if (!refresh()) return result;
      break;
    }
    if (ctx.match("archive/main_decide_active", TH.decide, R.mainDecide) === null) break;
    ctx.sleep(400);
  }
  if (!refresh()) return result;

  // 持有栏位已满提示
  if (ctx.match("giftbox/礼物盒已满提示", TH.button, R.full) !== null) {
    result.reason = "所持栏位已达上限，无法继续取出";
    log("warn", result.reason);
    ctx.tapRoi({ x: 640, y: 560, w: 1, h: 1 });
    ctx.sleep(600);
    return result;
  }

  result.ok = true;
  result.moved = selected;
  result.reason = "已取出 " + selected + " 张";
  log("info", result.reason);
  return result;
}
