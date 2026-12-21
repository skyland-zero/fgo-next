import type { FlowContext, Hit, OcrLine, Rect } from "../../types/fgo";
import { swipePoints } from "./list_nav";
import { normalizeMissionText, parseProgressText, type RawMissionEntry } from "./mission_planner";
import { dismissSafePopups } from "./popup";
import { isScrollbarAtBottom, scrollToTop } from "./scrollbar";
import { handleNetworkError, isMainInterface, returnToMain } from "./screen";
import { SETTLE_ROI, SETTLE_TH } from "./settle";

// FGO 御主任务栏：读每日/每周任务列表（动态文本用 ctx.ocrLines）+ 全部领取奖励（纯静态模板）。
// 架构约束：
//   - 静态 UI（入口/标题/页签/全部领取/灰态/完成弹窗）一律走自采 alpha mask 模板，禁止 OCR。
//   - 所有待阶段 2 在 MuMu 实拍制作的模板名集中放在 MISSION_TMPL；缺失/未命中 fail-closed。
//   - 默认领取范围：每日 / 每周 / 限定 / 额外 全部领取（若实机存在全局「全部领取」总按钮则优先点总按钮）。

export type MissionTab = "daily" | "weekly" | "limited" | "extra";

export const ALL_MISSION_TABS: readonly MissionTab[] = ["daily", "weekly", "limited", "extra"];

// TODO(阶段2实拍采模): 全部需在 MuMu 国服实拍制作带 alpha mask 的模板并做正负样本对拍。
export const MISSION_TMPL = {
  /** 主界面右下御主任务入口按钮。 */
  entry: "mission/entry",
  /** 御主任务界面标题。 */
  pageTitle: "mission/page_title",
  /** 统一领取按钮：亮绿可点击态 / 暗绿已领完灰态。 */
  claimAllReady: "mission/claim_all_ready",
  claimAllDisabled: "mission/claim_all_disabled",
  /** 统一领取弹出的「领取确认」弹窗标题与右侧「领取」确认按钮。 */
  claimConfirmTitle: "mission/claim_confirm_title",
  claimConfirmBtn: "mission/claim_confirm_btn",
  /** 「领取结果」弹窗标题与右半「闭」按钮（防左下玛修对话气泡遮挡左侧「关」字）。 */
  claimResultTitle: "mission/claim_result_title",
  claimResultCloseR: "mission/claim_result_close_r",
  /** 页签模板（选中态与未选中态）；日常/周常/特殊/限定。 */
  tab: {
    daily: ["mission/tab_daily_on", "mission/tab_daily_off"],
    weekly: ["mission/tab_weekly_on", "mission/tab_weekly_off"],
    extra: ["mission/tab_special_on", "mission/tab_special_off"],
    limited: ["mission/tab_limited_on", "mission/tab_limited_off"],
  } as Record<MissionTab, string[]>,
  /** 复用已实拍的礼物盒持有上限提示模板。 */
  storageFull: "giftbox/礼物盒已满提示",
} as const;

// 2026-12-19 MuMu 国服实机校准 ROI（1280x720 坐标）。
export const MISSION_ROI = {
  entry: { x: 455, y: 615, w: 120, h: 100 } as Rect,
  title: { x: 1020, y: 0, w: 260, h: 75 } as Rect,
  tabs: { x: 560, y: 105, w: 545, h: 70 } as Rect,
  // 每个页签用专属窄 ROI，避免蓝色选中态底色在其他页签上误匹配。
  tabByKey: {
    daily: { x: 580, y: 112, w: 105, h: 55 } as Rect,
    weekly: { x: 714, y: 112, w: 105, h: 55 } as Rect,
    extra: { x: 848, y: 112, w: 105, h: 55 } as Rect,
    limited: { x: 984, y: 112, w: 105, h: 55 } as Rect,
  } as Record<MissionTab, Rect>,
  claimAll: { x: 1090, y: 175, w: 170, h: 68 } as Rect,
  claimConfirmTitle: { x: 400, y: 10, w: 220, h: 80 } as Rect,
  claimConfirmBtn: { x: 700, y: 580, w: 280, h: 95 } as Rect,
  claimResultTitle: { x: 500, y: 60, w: 280, h: 95 } as Rect,
  claimResultCloseR: { x: 600, y: 500, w: 220, h: 120 } as Rect,
  // 实机：进度 x/y 位于卡片左下角，与任务文案同列，一次 ocrLines 全拿到。
  listText: { x: 588, y: 215, w: 530, h: 495 } as Rect,
  headerSummary: { x: 575, y: 175, w: 365, h: 48 } as Rect,
  storageFull: { x: 300, y: 180, w: 680, h: 360 } as Rect,
  swipeFrom: { x: 960, y: 590 },
  swipeTo: { x: 960, y: 280 },
} as const;

// 御主任务列表右侧金白滚动条轨道（实机顶部 thumb_top center y=266, tl.y≈256）。
export const MISSION_SCROLLBAR_OPTS = {
  trackRoi: { x: 1235, y: 245, w: 44, h: 465 } as Rect,
  topTipRoi: { x: 1235, y: 245, w: 44, h: 40 } as Rect,
  // 实测底部 thumb_bottom tl.y=651，上沿放宽至 635 留足 16px 余量（覆盖到底沿 710）。
  bottomTipRoi: { x: 1235, y: 635, w: 44, h: 75 } as Rect,
  maxDrags: 4,
} as const;

export const MISSION_TH = {
  ui: 0.05,
  claimAll: 0.05,
  tab: 0.05,
  badge: 0.06,
} as const;

export interface MissionClaimResult {
  readonly ok: boolean;
  readonly reason?: string;
  readonly claimedTabs: MissionTab[];
  readonly blockedByStorage: boolean;
}

export interface MissionReadResult {
  readonly ok: boolean;
  readonly reason?: string;
  readonly daily: RawMissionEntry[];
  readonly weekly: RawMissionEntry[];
}

export function isMissionPage(ctx: FlowContext): boolean {
  return ctx.match(MISSION_TMPL.pageTitle, MISSION_TH.ui, MISSION_ROI.title) !== null;
}

/** 从主界面进入御主任务栏；模板缺失或未命中立即 fail-closed 返回 false。 */
export function openMissionPage(ctx: FlowContext): boolean {
  ctx.refresh();
  if (isMissionPage(ctx)) return true;
  if (!isMainInterface(ctx)) {
    dismissSafePopups(ctx, { maxSteps: 3, allowConfirmYes: false });
    if (!returnToMain(ctx, { maxSteps: 4 })) {
      ctx.log("error", "mission: 未能回到主界面（fail-closed）");
      return false;
    }
  }
  // 从冠位页等子页返回主界面时，左下角 HUD 与任务图标存在短暂滑入动画，轮询等待其落定（最多 5s）。
  let entry: Hit | null = null;
  for (let i = 0; i < 12 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx)) continue;
    entry = ctx.match(MISSION_TMPL.entry, MISSION_TH.ui, MISSION_ROI.entry);
    if (entry) break;
    ctx.sleep(400);
  }
  if (!entry) {
    ctx.log("error", "mission: 未识别到主界面御主任务入口（mission/entry）");
    return false;
  }
  // 返回主界面时 HUD 刚落定可能仍在入场过渡中，留出缓冲；若点击被吞仍停在主界面则自动补点。
  ctx.sleep(600);
  for (let attempt = 0; attempt < 3 && !ctx.cancelled(); attempt++) {
    ctx.refresh();
    if (isMissionPage(ctx)) return true;
    const hit = ctx.match(MISSION_TMPL.entry, MISSION_TH.ui, MISSION_ROI.entry) ?? entry;
    ctx.tapHit(hit);
    const deadline = Date.now() + 3000;
    while (!ctx.cancelled() && Date.now() < deadline) {
      ctx.sleep(400);
      ctx.refresh();
      if (handleNetworkError(ctx)) continue;
      if (isMissionPage(ctx)) return true;
    }
  }
  ctx.log("error", "mission: 点击御主任务入口后未确认进入任务页");
  return false;
}

/** 切页签后等待卡片与右侧滚动条过渡动画落定，避免半透明帧误导 OCR 与滚动条识别。 */
function waitTabSettled(ctx: FlowContext): void {
  ctx.sleep(450);
  const deadline = Date.now() + 1200;
  let prev = ctx.snapshot(MISSION_ROI.listText);
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.sleep(180);
    ctx.refresh();
    if (ctx.diffRatio(prev, MISSION_ROI.listText) < 0.008) return;
    prev = ctx.snapshot(MISSION_ROI.listText);
  }
}

function switchTab(ctx: FlowContext, tab: MissionTab): boolean {
  const [onName, offName] = MISSION_TMPL.tab[tab];
  const roi = MISSION_ROI.tabByKey[tab];
  // 实机进入任务页后首次切页签可能仍在入场过渡，点击被吞或选中态尚未刷新；
  // 仅在命中 off 模板时才点击，切后轮询 on 模板最多 1.8s 并等待列表/滚动条动画落定，必要时最多重试 2 次。
  for (let attempt = 0; attempt < 3 && !ctx.cancelled(); attempt++) {
    ctx.refresh();
    if (ctx.match(onName, MISSION_TH.tab, roi)) return true;
    const offHit: Hit | null = ctx.match(offName, MISSION_TH.tab, roi);
    if (!offHit) {
      if (attempt === 2) {
        ctx.log("warn", `mission: 未识别到页签 ${tab}（${onName}/${offName}）`);
        return false;
      }
      ctx.sleep(300);
      continue;
    }
    ctx.tapHit(offHit);
    const deadline = Date.now() + 1800;
    while (!ctx.cancelled() && Date.now() < deadline) {
      ctx.sleep(220);
      ctx.refresh();
      if (handleNetworkError(ctx)) continue;
      if (ctx.match(onName, MISSION_TH.tab, roi)) {
        waitTabSettled(ctx);
        return true;
      }
    }
  }
  return false;
}

/**
 * 将同屏 ocrLines 聚类为任务条目（利用 1280x720 坐标按行对齐描述与进度 x/y）。
 */
export function groupMissionLines(lines: readonly OcrLine[]): RawMissionEntry[] {
  const sorted = lines
    .filter((ln) => ln.text.trim().length > 0 && ln.confidence >= 0.4)
    .slice()
    .sort((a, b) => a.y - b.y || a.x - b.x);

  const entries: RawMissionEntry[] = [];
  const used = new Uint8Array(sorted.length);

  for (let i = 0; i < sorted.length; i++) {
    if (used[i]) continue;
    const prog = parseProgressText(sorted[i].text);
    if (!prog) continue;
    used[i] = 1;
    // 向上/同行寻找所属任务描述（y 差距在单张卡片高度内）
    const py = sorted[i].y + sorted[i].h / 2;
    const descParts: OcrLine[] = [];
    for (let j = 0; j < sorted.length; j++) {
      if (used[j]) continue;
      const cy = sorted[j].y + sorted[j].h / 2;
      // 实机卡片：描述位于进度 x/y 上方约 40~115px（同一张卡片宽列内，跳过「目标进行度/已完成/-完成-」及举办期间标签）。
      const t = sorted[j].text.replace(/\s+/g, "");
      if (/^([目自]标进行度?|已完成|已获取|已自动领取|可领取|-?完成-?|Mission|举办期间.*)$/i.test(t)) continue;
      if (cy >= py - 115 && cy <= py - 12 && sorted[j].x < 1080) {
        descParts.push(sorted[j]);
        used[j] = 1;
      }
    }
    descParts.sort((a, b) => a.y - b.y || a.x - b.x);
    const desc = descParts.map((p) => p.text.trim()).join("");
    const cjkCount = (desc.match(/[\u4e00-\u9fff]/g) ?? []).length;
    if (desc.length >= 4 && cjkCount >= 2) {
      entries.push({ desc, current: prog.current, target: prog.target });
    }
  }
  return entries;
}

/** 扫描当前页签所有可见+滚动任务条目（按归一化文案去重，带静止帧触底兜底）。 */
export function scanCurrentTabMissions(ctx: FlowContext, maxScrolls = 6): RawMissionEntry[] {
  const seen = new Map<string, RawMissionEntry>();
  scrollToTop(ctx, MISSION_SCROLLBAR_OPTS);
  let stillCount = 0;
  for (let i = 0; i <= maxScrolls && !ctx.cancelled(); i++) {
    ctx.refresh();
    const lines = ctx.ocrLines(MISSION_ROI.listText);
    const batch = groupMissionLines(lines);
    for (const item of batch) {
      const key = normalizeMissionText(item.desc);
      const prev = seen.get(key);
      if (!prev || item.current > prev.current) seen.set(key, item);
    }
    if (isScrollbarAtBottom(ctx, MISSION_SCROLLBAR_OPTS)) break;
    if (i < maxScrolls) {
      const before = ctx.snapshot(MISSION_ROI.listText);
      swipePoints(ctx, MISSION_ROI.swipeFrom, MISSION_ROI.swipeTo, 380, 140);
      ctx.sleep(750);
      ctx.refresh();
      if (ctx.diffRatio(before, MISSION_ROI.listText) < 0.01) {
        stillCount++;
        if (stillCount >= 2) break;
      } else {
        stillCount = 0;
      }
    }
  }
  return Array.from(seen.values());
}

/** 读取每日与每周页签的实时任务进度（供规划器与冬木补关使用）。 */
export function readDailyAndWeeklyMissions(ctx: FlowContext): MissionReadResult {
  if (!openMissionPage(ctx)) {
    return { ok: false, reason: "open_mission_page_failed", daily: [], weekly: [] };
  }
  const daily: RawMissionEntry[] = [];
  const weekly: RawMissionEntry[] = [];
  if (switchTab(ctx, "daily")) {
    daily.push(...scanCurrentTabMissions(ctx, 3));
  } else {
    ctx.log("warn", "mission: 无法切换每日页签，每日任务列表为空");
  }
  if (switchTab(ctx, "weekly")) {
    weekly.push(...scanCurrentTabMissions(ctx, 6));
  } else {
    ctx.log("warn", "mission: 无法切换每周页签，每周任务列表为空");
  }
  return { ok: daily.length > 0 || weekly.length > 0, daily, weekly };
}

function claimCurrentTab(ctx: FlowContext): "claimed" | "none" | "storage_full" | "missing" {
  ctx.refresh();
  if (ctx.match(MISSION_TMPL.storageFull, MISSION_TH.ui, MISSION_ROI.storageFull)) {
    return "storage_full";
  }
  const ready = ctx.match(MISSION_TMPL.claimAllReady, MISSION_TH.claimAll, MISSION_ROI.claimAll);
  if (ready) {
    ctx.tapHit(ready);
    ctx.sleep(900);
    ctx.refresh();
    if (ctx.match(MISSION_TMPL.storageFull, MISSION_TH.ui, MISSION_ROI.storageFull)) {
      ctx.log("error", "mission: 领取时触发仓库/礼物盒上限，立即停机");
      return "storage_full";
    }
    if (ctx.match(MISSION_TMPL.claimConfirmTitle, MISSION_TH.ui, MISSION_ROI.claimConfirmTitle)) {
      const btn = ctx.match(MISSION_TMPL.claimConfirmBtn, MISSION_TH.ui, MISSION_ROI.claimConfirmBtn);
      if (!btn) {
        ctx.log("error", "mission: 检测到领取确认弹窗但未命中「领取」按钮，fail-closed");
        return "missing";
      }
      ctx.tapHit(btn);
      ctx.sleep(1500);
      ctx.refresh();
      if (ctx.match(MISSION_TMPL.storageFull, MISSION_TH.ui, MISSION_ROI.storageFull)) {
        ctx.log("error", "mission: 确认领取后触发仓库/礼物盒上限，立即停机");
        return "storage_full";
      }
    }
    dismissSafePopups(ctx, {
      maxSteps: 10,
      allowConfirmYes: false,
      beforeClose: (c) => {
        // 传承结晶等稀有奖励会插入全屏获得横幅（底部「请点击游戏界面」），需先点过才会弹出「领取结果」。
        const hint = c.match("settle/tap_hint_core", SETTLE_TH.settleHint, SETTLE_ROI.tapHintNarrow);
        if (hint) {
          c.tapHit(hint);
          c.sleep(1000);
          return true;
        }
        // 「领取结果」弹窗出现时，左下角玛修对话气泡可能暂时遮住「关闭」左半字；
        // 先走常规关闭，若未命中再匹配右半「闭」模板（仅在 claim_result_title 确认在场时）。
        if (c.match(MISSION_TMPL.claimResultTitle, MISSION_TH.ui, MISSION_ROI.claimResultTitle)) {
          const fullClose = c.match("enhance/close_btn", 0.08, { x: 450, y: 480, w: 380, h: 200 });
          if (fullClose) {
            c.tapHit(fullClose);
            c.sleep(600);
            return true;
          }
          const rightClose = c.match(MISSION_TMPL.claimResultCloseR, 0.03, MISSION_ROI.claimResultCloseR);
          if (rightClose) {
            c.tapHit(rightClose);
            c.sleep(600);
            return true;
          }
          c.sleep(450);
          return true;
        }
        return false;
      },
    });
    // 关闭「领取结果」后客户端会短暂刷新任务状态（中央菱形旋转），稍等片刻再切下一页签。
    ctx.sleep(1200);
    return "claimed";
  }
  const disabled = ctx.match(MISSION_TMPL.claimAllDisabled, MISSION_TH.claimAll, MISSION_ROI.claimAll);
  if (disabled) return "none";
  return "missing";
}

/**
 * 全部领取御主任务栏奖励（默认覆盖 daily / weekly / limited / extra）。
 * 若存在全局「全部领取」总按钮则优先一次领完；否则逐页签处理。
 */
export function claimAllMissions(
  ctx: FlowContext,
  tabs: readonly MissionTab[] = ALL_MISSION_TABS,
): MissionClaimResult {
  if (!openMissionPage(ctx)) {
    return { ok: false, reason: "open_mission_page_failed", claimedTabs: [], blockedByStorage: false };
  }

  const claimedTabs: MissionTab[] = [];
  for (const tab of tabs) {
    if (ctx.cancelled()) {
      return { ok: false, reason: "cancelled", claimedTabs, blockedByStorage: false };
    }
    if (!switchTab(ctx, tab)) {
      ctx.log("warn", `mission: 跳过未识别的页签 ${tab}`);
      continue;
    }
    // 国服「日常」页签实机为自动领取，无统一领取按钮，不报缺失警告。
    if (tab === "daily") {
      const s = claimCurrentTab(ctx);
      if (s === "storage_full") return { ok: false, reason: "storage_full", claimedTabs, blockedByStorage: true };
      if (s === "claimed") {
        ctx.log("info", "mission: 页签 daily 已全部领取");
        claimedTabs.push(tab);
      } else {
        ctx.log("info", "mission: 日常页签为自动领取（无统一领取按钮），跳过");
      }
      continue;
    }
    const status = claimCurrentTab(ctx);
    if (status === "storage_full") {
      return { ok: false, reason: "storage_full", claimedTabs, blockedByStorage: true };
    }
    if (status === "claimed") {
      ctx.log("info", `mission: 页签 ${tab} 已全部领取`);
      claimedTabs.push(tab);
    } else if (status === "none") {
      ctx.log("info", `mission: 页签 ${tab} 无可领取奖励`);
    } else {
      ctx.log("warn", `mission: 页签 ${tab} 未识别到全部领取按钮（待实拍模板），保守跳过`);
    }
  }
  return { ok: true, claimedTabs, blockedByStorage: false };
}
