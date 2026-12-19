import type { FlowContext, Hit, Rect } from "../../types/fgo";
import { scrollToTop } from "../_shared/scrollbar";

// 强化从者（TS 编排）。阶段 1：导航 → 合成页回顶 → 观察「从者强化」入口横幅并缓存 → 进入从者强化页。
// 识别原则：静态 UI 用既有 enhance/ 自采模板；横幅文案/剩余时间是动态文本，才用 OCR；不写死点击坐标。

const ROI = {
  synthTitle: { x: 1100, y: 0, w: 180, h: 110 },
  skillTitle: { x: 900, y: 0, w: 380, h: 120 },
  enhanceMark: { x: 77, y: 293, w: 240, h: 216 },
  bars: { x: 620, y: 80, w: 620, h: 620 },
  menuIcon: { x: 300, y: 500, w: 400, h: 220 },
  noticeClose: { x: 1180, y: 0, w: 100, h: 110 },
  closeBtn: { x: 0, y: 0, w: 260, h: 110 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  invMenu: { x: 1089, y: 599, w: 191, h: 86 },
  // 合成页（短列表，仅约 85px 滚动量）滑块上沿实测 tl.y=100（强化任务列表为 94），
  // 默认 topTip 装不下，放宽到 tl.y<=108；顶部/底部滑块相距 85px，不会和滚动态混淆。
  synthTopTip: { x: 1230, y: 84, w: 50, h: 44 },
} as const;

// 横幅相对「从者强化」条命中中心的偏移（实测：条中心 (1009,176)，横幅文案 y=210..252）。
const BANNER = {
  left: { dx: -349, dy: 34, w: 430, h: 42 },
  right: { dx: 61, dy: 34, w: 170, h: 42 },
} as const;

const TH = {
  synthTitle: 0.02,
  bar: 0.02,
  skillTitle: 0.02,
  pageTitleServant: 0.02,
  enhanceMark: 0.14,
  enhanceJudge: 0.08,
  menuIcon: 0.14,
  noticeClose: 0.02,
  closeBtn: 0.14,
  menu: 0.05,
  invMenu: 0.14,
} as const;

type CampaignKind = "exp" | "great_success" | "qp_discount" | "other";

interface CampaignEntry {
  kind: CampaignKind;
  text: string;
  mult: number; // 倍率；无倍率为 0
}

interface Opts {
  stopAfter: string;
  watchMs: number;
  expBonus: string;
  servantId: string;
}

function asInt(v: unknown, def: number): number {
  if (typeof v === "number" && isFinite(v)) return Math.trunc(v);
  if (typeof v === "string" && v.trim() !== "") {
    const n = Number(v);
    if (isFinite(n)) return Math.trunc(n);
  }
  return def;
}

function asStr(v: unknown, def: string): string {
  return typeof v === "string" && v !== "" ? v : def;
}

function readOpts(ctx: FlowContext): Opts {
  const o = ctx.options || {};
  return {
    stopAfter: asStr(o.stop_after, "all"),
    watchMs: Math.max(0, asInt(o.campaign_watch_ms, 12000)),
    expBonus: asStr(o.exp_bonus, "auto"),
    servantId: asStr(o.servant_id, ""),
  };
}

function check(ctx: FlowContext): void {
  if (ctx.cancelled()) throw new Error("flow cancelled");
}

function hit(ctx: FlowContext, name: string, thr: number, roi?: Rect): Hit | null {
  return ctx.match(name, thr, roi);
}

function tap(ctx: FlowContext, name: string, thr: number, roi: Rect): boolean {
  const h = ctx.match(name, thr, roi);
  if (!h) return false;
  ctx.tapHit(h);
  return true;
}

function isSynthPage(ctx: FlowContext): boolean {
  return hit(ctx, "enhance/synth_title", TH.synthTitle, ROI.synthTitle) !== null;
}

function isSkillPage(ctx: FlowContext): boolean {
  return hit(ctx, "enhance/skill_interface", TH.skillTitle, ROI.skillTitle) !== null;
}

/// 从者强化页（含未选人/已选人）：与 Zig onEnhancePage 同口径。
function isEnhancePage(ctx: FlowContext): boolean {
  return (
    hit(ctx, "enhance/interface_mark", TH.enhanceMark, ROI.enhanceMark) !== null ||
    hit(ctx, "enhance/interface_judge", TH.enhanceJudge) !== null ||
    hit(ctx, "enhance/page_title_servant", TH.pageTitleServant) !== null
  );
}

type NavResult = "synth" | "enhance";

/// 从任意界面导航到强化合成页（或已在从者强化页）。
function navigateToSynth(ctx: FlowContext): NavResult {
  const deadline = Date.now() + 25000;
  for (;;) {
    check(ctx);
    if (Date.now() > deadline) ctx.fail("未能进入强化菜单，停机保留现场");
    ctx.refresh();
    // 误入技能强化页：点左上「关闭」回合成页（须在 enhance 页判定前，两页标题模板相似）。
    if (isSkillPage(ctx)) {
      tap(ctx, "enhance/close_btn", TH.closeBtn, ROI.closeBtn);
      ctx.sleep(1200);
      continue;
    }
    if (isEnhancePage(ctx)) return "enhance";
    if (isSynthPage(ctx)) return "synth";
    // 图标行菜单浮层打开时先点「强化」入口。
    if (tap(ctx, "enhance/menu_enhance_icon", TH.menuIcon, ROI.menuIcon)) {
      ctx.sleep(1200);
      continue;
    }
    // 公告弹窗：紧阈值，且必须晚于已知页面判定，避免页面标题字芯误命中。
    if (tap(ctx, "enhance/notice_close", TH.noticeClose, ROI.noticeClose)) {
      ctx.sleep(1000);
      continue;
    }
    if (tap(ctx, "menu_cn", TH.menu, ROI.mainMenu) || tap(ctx, "inventory/menu", TH.invMenu, ROI.invMenu)) {
      ctx.sleep(800);
      continue;
    }
    ctx.sleep(500);
  }
}

/// 确保「从者强化」条可见（合成页顶部）：优先拖滚动条回顶，识别不到滑块才回退内容滑动。
function ensureServantBar(ctx: FlowContext): Hit {
  for (let attempt = 0; attempt < 4; attempt++) {
    check(ctx);
    ctx.refresh();
    const bar = hit(ctx, "enhance/servant_up_bar", TH.bar, ROI.bars);
    if (bar) return bar;
    const r = scrollToTop(ctx, { topTipRoi: ROI.synthTopTip, shouldContinue: () => isSynthPage(ctx) });
    if (r === "left_page") ctx.fail("回顶过程中离开了强化菜单，停机保留现场");
    if (r === "fallback") {
      // 内容下拉回顶（端点来自列表区矩形）。
      const x = (ROI.bars.x + ROI.bars.w / 2) / 1280;
      ctx.swipe(x, (ROI.bars.y + 160) / 720, x, (ROI.bars.y + 440) / 720, 600, 100);
      ctx.sleep(600);
    }
  }
  ctx.refresh();
  const last = hit(ctx, "enhance/servant_up_bar", TH.bar, ROI.bars);
  if (!last) ctx.fail("回顶后仍未识别到「从者强化」条，停机保留现场");
  return last as Hit;
}

function classify(text: string): CampaignEntry | null {
  const t = text.replace(/\s/g, "");
  if (t === "") return null;
  const m = t.match(/(\d+)倍/);
  const mult = m ? Number(m[1]) : 0;
  if (t.indexOf("经验") >= 0) return { kind: "exp", text: t, mult: mult || 2 };
  if (t.indexOf("成功") >= 0) return { kind: "great_success", text: t, mult };
  if (t.indexOf("量子") >= 0) return { kind: "qp_discount", text: t, mult: 0 };
  return null;
}

/// 「还剩23小时 / 还剩15日 / 还剩30分」：OCR 会把「剩」读成「刺/利」，只认数字+单位。
function parseRemainMs(text: string): { text: string; ms: number } | null {
  const t = text.replace(/\s/g, "");
  const m = t.match(/(\d+)(小|日|天|分)/);
  if (!m) return null;
  const n = Number(m[1]);
  const unit = m[2];
  const ms = unit === "小" ? n * 3600000 : unit === "分" ? n * 60000 : n * 86400000;
  return { text: m[1] + (unit === "小" ? "小时" : unit === "分" ? "分钟" : "日"), ms };
}

function ocrSafe(ctx: FlowContext, roi: Rect): string {
  try {
    return ctx.ocr(roi);
  } catch (e) {
    ctx.log("warn", "横幅 OCR 失败: " + String(e));
    return "";
  }
}

interface CampaignInfo {
  campaigns: CampaignEntry[];
  remainText: string;
  remainMs: number;
}

/// 观察入口横幅：横幅每约 3.5s 轮换（经验/量子/大成功），一轮约 11s，需要停下来多次采样。
/// 前几次采样都读不到任何横幅文案则认为该入口没有活动，提前结束。
function watchCampaign(ctx: FlowContext, bar: Hit, watchMs: number): CampaignInfo {
  const left: Rect = { x: bar.x + BANNER.left.dx, y: bar.y + BANNER.left.dy, w: BANNER.left.w, h: BANNER.left.h };
  const right: Rect = { x: bar.x + BANNER.right.dx, y: bar.y + BANNER.right.dy, w: BANNER.right.w, h: BANNER.right.h };
  const found: { [k: string]: CampaignEntry } = {};
  let remain: { text: string; ms: number } | null = null;
  const start = Date.now();
  let samples = 0;
  let empty = 0;
  while (Date.now() - start < watchMs) {
    check(ctx);
    ctx.refresh();
    const entry = classify(ocrSafe(ctx, left));
    if (entry) {
      const prev = found[entry.kind];
      if (!prev) ctx.log("info", "入口横幅：" + entry.text);
      found[entry.kind] = entry;
      empty = 0;
    } else {
      empty++;
    }
    const r = parseRemainMs(ocrSafe(ctx, right));
    if (r && (remain === null || r.ms < remain.ms)) remain = r;
    samples++;
    // 无活动的入口没有横幅；前 5 次采样（约 4.5s，覆盖一次完整轮换间隙）全空则提前结束。
    if (samples >= 5 && Object.keys(found).length === 0 && empty >= 5) break;
    // 三类横幅都见过且已读到剩余时间则不必继续。
    if (Object.keys(found).length >= 3 && remain !== null) break;
    ctx.sleep(900);
  }
  const campaigns: CampaignEntry[] = [];
  for (const k of Object.keys(found)) campaigns.push(found[k]);
  return { campaigns, remainText: remain ? remain.text : "", remainMs: remain ? remain.ms : 0 };
}

function saveCampaignCache(ctx: FlowContext, info: CampaignInfo): void {
  const now = Date.now();
  const payload = {
    page: "servant_enhance",
    observed_at_ms: now,
    remaining_text: info.remainText,
    remaining_ms: info.remainMs,
    // 剩余时间向下取整到小时/日，过期时刻是上界估计。
    expires_at_ms: info.remainMs > 0 ? now + info.remainMs : 0,
    campaigns: info.campaigns,
  };
  ctx.runNative("fgo.enhance-campaign-save", JSON.stringify(payload));
}

function resolveExpBonus(opts: Opts, info: CampaignInfo | null): boolean {
  if (opts.expBonus === "on") return true;
  if (opts.expBonus === "off") return false;
  if (!info) return false;
  for (const c of info.campaigns) if (c.kind === "exp" && c.mult >= 2) return true;
  return false;
}

function enterEnhancePage(ctx: FlowContext): void {
  ctx.refresh();
  const bar = hit(ctx, "enhance/servant_up_bar", TH.bar, ROI.bars);
  if (!bar) ctx.fail("进入从者强化页前未识别到「从者强化」条，停机保留现场");
  ctx.tapHit(bar as Hit);
  const deadline = Date.now() + 8000;
  while (Date.now() < deadline) {
    check(ctx);
    ctx.sleep(600);
    ctx.refresh();
    if (isEnhancePage(ctx)) return;
  }
  ctx.fail("点击「从者强化」条后未进入从者强化页，停机保留现场");
}

const SEL = {
  panel: { x: 0, y: 80, w: 430, h: 630 },
  reselect: { x: 170, y: 8, w: 170, h: 80 },
  zoom: { x: 2, y: 598, w: 110, h: 122 },
  filterBtn: { x: 860, y: 90, w: 170, h: 70 },
  filterReset: { x: 80, y: 590, w: 300, h: 90 },
  filterDecide: { x: 900, y: 590, w: 300, h: 90 },
  list: { x: 70, y: 165, w: 1160, h: 530 },
} as const;

/// native 操作失败（返回 false）在 TS 里表现为异常；取消则继续抛，其余当作「未命中」。
function tryNative(ctx: FlowContext, id: string, args: unknown): boolean {
  try {
    ctx.runNative(id, JSON.stringify(args));
    return true;
  } catch (e) {
    if (ctx.cancelled()) throw e;
    return false;
  }
}

function isListOpen(ctx: FlowContext): boolean {
  return (
    hit(ctx, "bond_fill/icon_scale_dense", 0.14, SEL.zoom) !== null ||
    hit(ctx, "bond_fill/icon_scale_large", 0.14, SEL.zoom) !== null ||
    hit(ctx, "inventory/icon_scale_small", 0.14, SEL.zoom) !== null
  );
}

/// 从强化页（未选人「+」/已选人「重新选择」）打开从者选择列表。
function openSelectList(ctx: FlowContext): boolean {
  ctx.refresh();
  if (isListOpen(ctx)) return true;
  if (!(tap(ctx, "enhance/servant_select_plus", 0.14, SEL.panel) || tap(ctx, "enhance/reselect_btn", 0.14, SEL.reselect))) {
    return false;
  }
  ctx.sleep(1500);
  ctx.refresh();
  return isListOpen(ctx);
}

/// 游戏会记住上次筛选（如仅某职阶）：先打开筛选面板回到初始设定再决定。
function resetFilter(ctx: FlowContext): void {
  ctx.refresh();
  if (!tap(ctx, "enhance/filter_btn", 0.14, SEL.filterBtn)) return;
  ctx.sleep(1200);
  ctx.refresh();
  if (tap(ctx, "enhance/filter_reset", 0.14, SEL.filterReset)) {
    ctx.sleep(600);
    ctx.refresh();
  }
  if (tap(ctx, "enhance/filter_decide", 0.14, SEL.filterDecide)) ctx.sleep(1500);
}

function swipeList(ctx: FlowContext, fromRatio: number, toRatio: number, ms: number): void {
  const x = (SEL.list.x + SEL.list.w / 2) / 1280;
  ctx.swipe(x, (SEL.list.y + SEL.list.h * fromRatio) / 720, x, (SEL.list.y + SEL.list.h * toRatio) / 720, ms);
}

/// 在从者强化页选中目标从者（头像匹配/核验在 Zig，翻页与重试编排在 TS）。
function selectServant(ctx: FlowContext, servantId: string, expBonus: boolean): void {
  ctx.refresh();
  // 已选中的就是目标则直接复用。
  if (isEnhancePage(ctx) && tryNative(ctx, "fgo.servant-verify", { servant_id: servantId })) {
    ctx.log("info", "当前已选中目标从者，跳过选人");
    return;
  }
  if (!openSelectList(ctx)) ctx.fail("未能打开从者选择列表（「+」/重新选择均未命中），停机保留现场");
  resetFilter(ctx);
  if (!tryNative(ctx, "fgo.list-dense", {})) ctx.fail("从者选择列表未能切到最密档（4x4），停机保留现场");
  // 列表滚动位置会被游戏记住：先滑回顶部再从头搜索。
  for (let i = 0; i < 6; i++) {
    check(ctx);
    swipeList(ctx, 0.07, 0.75, 800);
    ctx.sleep(350);
  }
  let first = true;
  for (let page = 0; page < 80; page++) {
    check(ctx);
    ctx.refresh();
    if (tryNative(ctx, "fgo.servant-pick", { servant_id: servantId, exp_bonus: expBonus, reset: first })) {
      first = false;
      ctx.refresh();
      if (tryNative(ctx, "fgo.servant-verify", { servant_id: servantId })) return;
      // 核验失败：候选已进黑名单，重新打开列表后在同一页继续（不翻页）。
      if (!openSelectList(ctx)) ctx.fail("选错从者后无法重新打开列表，停机保留现场");
      continue;
    }
    first = false;
    swipeList(ctx, 0.75, 0.07, 800);
    ctx.sleep(400);
  }
  ctx.fail("列表翻页 80 轮仍未定位到目标从者，停机保留现场");
}

export default {
  run(ctx: FlowContext): void {
    const opts = readOpts(ctx);
    ctx.log("info", "强化从者流程启动 stop_after=" + opts.stopAfter + " exp_bonus=" + opts.expBonus);

    const nav = navigateToSynth(ctx);
    let info: CampaignInfo | null = null;
    if (nav === "synth") {
      const bar = ensureServantBar(ctx);
      ctx.log("info", "合成页「从者强化」条已就位 score=" + bar.score.toFixed(4));
      info = watchCampaign(ctx, bar, opts.watchMs);
      const desc = info.campaigns.map((c) => c.kind + (c.mult ? "x" + c.mult : "")).join(",");
      ctx.log(
        "info",
        "入口活动：" + (desc || "无") + "；剩余 " + (info.remainText || "未知") +
          "；经验加成采样=" + (resolveExpBonus(opts, info) ? "开" : "关"),
      );
      saveCampaignCache(ctx, info);
      if (opts.stopAfter === "campaign") return;
      enterEnhancePage(ctx);
    } else {
      ctx.log("info", "已在从者强化页，跳过横幅观察");
    }
    if (opts.stopAfter === "enter") return;

    const expBonus = resolveExpBonus(opts, info);
    if (opts.servantId === "") {
      ctx.log("info", "未指定 servant_id，沿用当前已选从者");
    } else {
      selectServant(ctx, opts.servantId, expBonus);
    }
    if (opts.stopAfter === "select") return;

    // 阶段 3 尚未迁移：强化循环。
    ctx.log("warn", "强化循环尚未迁移到 TS（阶段 3），流程在此结束");
  },
};
