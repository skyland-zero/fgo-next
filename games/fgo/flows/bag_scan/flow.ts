import type { FlowContext, Rect } from "../../types/fgo";
import { asBool, asInt, clamp } from "../_shared/opts";
import { returnToMain } from "../_shared/screen";
import { isScrollbarAtBottom } from "../_shared/scrollbar";
import { isRegionStill } from "../_shared/list_nav";
import {
  enterServantList,
  switchToEquipPage,
  ensureListTop,
  smallIconsVisible,
  closeServantList,
  INV_TAB_COUNT_ROIS,
} from "../_shared/collection_nav";
import { archiveTitleVisible, openArchive } from "../_shared/archive_nav";
import { applyServantKindFilter, applyEquipKindFilter, filterModalOpen } from "../_shared/collection_filter";
import {
  enterEnhanceServantSelect,
  readEnhanceStock,
  parseFractionPair,
  exitEnhanceToMain,
  stockSidebarVisible,
  type HeldStockSnapshot,
} from "../_shared/stock_sidebar";
import { InstanceCounter, type PageHitInfo } from "../_shared/collection_count";
import { ensureFinestList } from "../_shared/list_scale";
import { detectSortMode, switchSortMode, SORT_LABELS, type SortMode } from "../_shared/collection_sort";
import {
  emptyStatCheckpoint,
  loadStatCheckpoint,
  mergeLabeledHit,
  entryComplete,
  hasModeValue,
  STAT_MODES,
  type StatMode,
  type StatCheckpoint,
  type ServantStatEntry,
} from "../_shared/servant_list_stats";

// 全面盘点 v2（只读，绝不点击取出/贩卖，不消耗任何道具）：
// 1. 从者强化选择页：直读左上「持有从者 X/Y」与右侧「所持栏位」三页签 8×5 矩阵
//    （exp/atk/hp，3 帧搞定，零扫卡，精确到职阶×星级×攻防）。
// 2. 灵基一览从者页签：前置筛选「种类=从者」彻底跳过种火/芙芙；依次切换 等级顺序/牵绊等级顺序/
//    宝具等级顺序 排序，从卡片角标列表直读等级、牵绊等级、宝具等级（不打开详情页、不读技能）；
//    以「实扫副本数 == 持有从者」与「总数恒等式」闭环校验，结束后恢复初始排序。
// 3. 灵基一览礼装页签：前置筛选排除「经验值礼装」扫真礼装，另查「仅经验值礼装」是否为空/计数。
// 4. 灵基保管室：读顶部页签总数（从者/礼装），从者页前置筛选「种类=从者」与「种类=芙芙」，
//    用互补减法精确算种火总数（零扫种火）；礼装页前置筛选排除「经验值礼装」扫真礼装。

const LIST_REGION: Rect = { x: 70, y: 165, w: 1160, h: 530 };
const ARCHIVE_LIST_REGION: Rect = { x: 50, y: 160, w: 1000, h: 560 };
const ARCHIVE_EMPTY_ROI: Rect = { x: 100, y: 380, w: 900, h: 140 };
const ARCHIVE_COL_X = [80, 212, 344, 476, 608, 744, 876] as const;
const ARCHIVE_TAB_COUNT_ROIS = {
  servant: { x: 14, y: 126, w: 168, h: 32 } as Rect,
  equip: { x: 202, y: 126, w: 168, h: 32 } as Rect,
} as const;
const AUDIT_FILE = "collection_audit.json";
const CHECKPOINT_FILE = "collection_checkpoint.json";
// 零惯性轻拖 300px（≈2.0 行，保留 2 行重叠避免跳过 4★ 行）：搭配单帧静止门控仍较旧版快 ~2×。
const SCAN_SWIPE = { y1: 575, y2: 275, ms: 700, holdMs: 220, sleepMs: 650 } as const;

const EQUIP_EXP_SPECS = [
  { tpl: "equip_exp/dragon", id: "equip_exp_dragon", name: "礼装经验卡（紫龙）", rarity: 5, th: 0.08 },
  { tpl: "equip_exp/sun", id: "equip_exp_sun", name: "礼装经验卡（金阳）", rarity: 5, th: 0.08 },
  { tpl: "equip_exp/stairs", id: "equip_exp_stairs", name: "礼装经验卡（蓝阶）", rarity: 5, th: 0.08 },
  { tpl: "equip_exp/claw", id: "equip_exp_claw", name: "礼装经验卡（赤爪）", rarity: 5, th: 0.08 },
] as const;

interface PageScanResult {
  found: boolean;
  kind?: string;
  error?: string;
  origins?: number[];
  hits?: PageHitInfo[];
}

function refreshOk(ctx: FlowContext): boolean {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}

function readTabCount(ctx: FlowContext, roi: Rect): { count: number; cap: number } | null {
  for (let i = 0; i < 3; i++) {
    try {
      const txt = ctx.ocr(roi);
      const pair = parseFractionPair(txt);
      if (pair) return pair;
    } catch (e) {
      // retry once
    }
    ctx.sleep(180);
    if (!refreshOk(ctx)) return null;
  }
  return null;
}

function normalizeHits(rawHits: unknown[]): PageHitInfo[] {
  return (rawHits as Array<Record<string, unknown>>).map((h) => ({
    id: typeof h.id === "string" ? h.id : "",
    name: typeof h.name === "string" ? h.name : undefined,
    className: typeof h.class === "string" ? h.class : undefined,
    rarity: typeof h.rarity === "number" ? h.rarity : undefined,
    collectionNo: typeof h.collection_no === "number" ? h.collection_no : undefined,
    score: typeof h.score === "number" ? h.score : undefined,
    template: typeof h.template === "string" ? h.template : undefined,
    cx: typeof h.cx === "number" ? h.cx : 0,
    cy: typeof h.cy === "number" ? h.cy : 0,
    col: typeof h.col === "number" ? h.col : 0,
    row: typeof h.row === "number" ? h.row : 0,
    hitId: typeof h.hitId === "number" ? h.hitId : undefined,
    labelOk: typeof h.label_ok === "boolean" ? h.label_ok : undefined,
    level: typeof h.level === "number" ? h.level : undefined,
    levelCap: typeof h.level_cap === "number" ? h.level_cap : undefined,
    bondLevel: typeof h.bond_level === "number" ? h.bond_level : undefined,
    npLevel: typeof h.np_level === "number" ? h.np_level : undefined,
    labelRaw: typeof h.label_raw === "string" ? h.label_raw : undefined,
  }));
}

function callPageScan(ctx: FlowContext, kind: string, layout?: string, reuseFrame = false, labels?: string): PageScanResult | null {
  const args: Record<string, unknown> = { kind };
  if (layout) args.layout = layout;
  if (labels) args.labels = labels;
  if (reuseFrame) args.reuse_frame = true;
  let raw: unknown = null;
  try {
    raw = ctx.callNative("fgo.collection-page-scan", JSON.stringify(args));
  } catch (e) {
    ctx.log("warn", "page-scan(" + kind + ") 调用失败: " + String(e));
    return null;
  }
  if (!raw || typeof raw !== "object") return null;
  const r = raw as PageScanResult;
  if (typeof r.found !== "boolean" || !Array.isArray(r.hits)) return null;
  if (!Array.isArray(r.origins)) r.origins = [];
  r.hits = normalizeHits(r.hits);
  return r;
}

/** 静止门控：用廉价 diffRatio 确认列表像素不再变化后再取帧识别。 */
function waitRegionSettled(ctx: FlowContext, region: Rect, maxTries = 4): boolean {
  for (let i = 0; i < maxTries; i++) {
    const snap = ctx.snapshot(region);
    ctx.sleep(200);
    if (!refreshOk(ctx)) return false;
    if (ctx.diffRatio(snap, region) < 0.015) return true;
  }
  return false;
}

function settledScan(ctx: FlowContext, kind: string, region: Rect, layout?: string, labels?: string): { found: boolean; hits: PageHitInfo[]; origins: number[] } {
  waitRegionSettled(ctx, region);
  let res = callPageScan(ctx, kind, layout, true, labels);
  // 翻页后列表可能已停在目标位置，但新进入视口的卡面图标尚未加载完成（空白/半加载帧会整页
  // 0 命中）。此时绝不能直接翻下一页，否则既漏计实例又污染跨帧滚动量估计；保持原位重试到
  // 卡面可识别（或重试耗尽后按识别结果继续由外层 fail-closed 收口）。
  for (let attempt = 0; attempt < 2 && res && res.found && (res.hits?.length ?? 0) <= 2; attempt++) {
    ctx.sleep(240);
    if (!refreshOk(ctx)) break;
    waitRegionSettled(ctx, region, 2);
    res = callPageScan(ctx, kind, layout, true, labels);
    ctx.log("debug", "scan " + kind + " 低命中重试 " + (attempt + 1) + ": hits=" + (res?.hits?.length ?? 0));
  }
  if (!res || !res.found) return { found: false, hits: [], origins: [] };
  ctx.log(
    "debug",
    "scan " + kind + (layout ? "(" + layout + ")" : "") + ": hits=" + (res.hits?.length ?? 0) +
      " origins=" + (res.origins ?? []).slice(0, 4).join(","),
  );
  return { found: true, hits: res.hits ?? [], origins: res.origins ?? [] };
}

function swipeScanDown(ctx: FlowContext, x = 1204): void {
  ctx.swipe(x / 1280, SCAN_SWIPE.y1 / 720, x / 1280, SCAN_SWIPE.y2 / 720, SCAN_SWIPE.ms, SCAN_SWIPE.holdMs);
}

function thumbNearBottom(ctx: FlowContext): boolean {
  for (const y of [668, 684, 698]) {
    const c = ctx.avgColor({ x: 1238, y, w: 36, h: 12 });
    if (c.r > 120 && c.g > 130) return true;
  }
  return false;
}

function ensureTopBySwipes(ctx: FlowContext, region: Rect, guard: () => boolean): boolean {
  let still = 0;
  for (let i = 0; i < 12; i++) {
    if (ctx.cancelled()) return false;
    const before = ctx.snapshot(region);
    ctx.swipe(640 / 1280, 200 / 720, 640 / 1280, 560 / 720, 380);
    ctx.sleep(500);
    if (!refreshOk(ctx)) return false;
    if (!guard()) return false;
    if (isRegionStill(ctx, before, region, 0.01)) {
      still++;
      if (still >= 2) break;
    } else still = 0;
  }
  return guard();
}

function tabSelectedOrange(ctx: FlowContext, roi: Rect): boolean {
  const c = ctx.avgColor(roi);
  return c.r > 140 && c.r - c.b > 35;
}

interface ListScanOptions {
  kind: string;
  layout?: string;
  labels?: string;
  swipeX?: number;
  pseudo?: readonly { tpl: string; id: string; name: string; rarity: number; th: number }[];
  colX0?: number;
  colPitch?: number;
  counter: InstanceCounter;
  guard: () => boolean;
  guardLabel: string;
  maxPages: number;
  firstPageZeroOk: boolean;
  region: Rect;
  label: string;
  onPageHits?: (hits: PageHitInfo[]) => boolean;
}

interface ListScanResult {
  complete: boolean;
  pages: number;
  firstPageHits: number;
  failed: boolean;
}

function scanListPages(ctx: FlowContext, opts: ListScanOptions): ListScanResult {
  let pages = 0;
  let firstPageHits = 0;
  let stillStreak = 0;
  let nullStreak = 0;
  let zeroAddedStreak = 0;
  let positiveZeroStreak = 0;
  while (pages < opts.maxPages && !ctx.cancelled()) {
    if (!refreshOk(ctx)) return { complete: false, pages, firstPageHits, failed: true };
    if (!opts.guard()) {
      ctx.log("warn", opts.label + " 页面守卫丢失（" + opts.guardLabel + "），停该段扫描");
      return { complete: false, pages, firstPageHits, failed: true };
    }
    const scan = settledScan(ctx, opts.kind, opts.region, opts.layout, opts.labels);
    if (!scan.found) {
      nullStreak++;
      if (pages === 0 && nullStreak >= 3) {
        ctx.log("warn", opts.label + " 未识别到网格相位（no_grid），停该段");
        return { complete: false, pages, firstPageHits, failed: true };
      }
      if (nullStreak >= 8) {
        ctx.log("error", opts.label + " 连续 8 次未识别到网格相位，停该段");
        return { complete: false, pages, firstPageHits, failed: true };
      }
      ctx.sleep(600);
      continue;
    }
    nullStreak = 0;
    const hits = scan.hits;
    const pseudoHits: PageHitInfo[] = [];
    if (opts.pseudo) {
      for (const spec of opts.pseudo) {
        for (const h of ctx.matchAll(spec.tpl, spec.th, opts.region, 64)) {
          pseudoHits.push({
            id: spec.id,
            name: spec.name,
            rarity: spec.rarity,
            collectionNo: 0,
            score: h.score,
            template: spec.tpl,
            cx: h.x,
            cy: h.y,
            col: Math.round((h.x - (opts.colX0 ?? 80)) / (opts.colPitch ?? 132)),
            row: 0,
          });
        }
      }
    }
    const added = opts.counter.addFrame([...hits, ...pseudoHits], scan.origins);
    if (added === 0) zeroAddedStreak++;
    else zeroAddedStreak = 0;
    // 画面静止且本页有命中但零新增：触底回弹时滚动条/像素仍可能抖动，连续 3 页即可确认到底。
    if (added === 0 && hits.length + pseudoHits.length > 0) positiveZeroStreak++;
    else if (added > 0 || hits.length + pseudoHits.length === 0) positiveZeroStreak = 0;
    if (pages === 0) {
      firstPageHits = hits.length + pseudoHits.length;
      if (firstPageHits === 0 && !opts.firstPageZeroOk) {
        ctx.log("error", opts.label + " 首屏零命中（筛选或布局异常），停该段");
        return { complete: false, pages, firstPageHits, failed: true };
      }
    }
    if (opts.onPageHits && !opts.onPageHits(hits)) {
      return { complete: false, pages: pages + 1, firstPageHits, failed: true };
    }
    pages++;
    ctx.log(
      "debug",
      opts.label + " page=" + pages + " hits=" + (hits.length + pseudoHits.length) + " added=" + added +
        " total=" + opts.counter.total + " scrollY=" + Math.round(opts.counter.scrollY) +
        " origins=" + scan.origins.slice(0, 4).join(","),
    );
    const before = ctx.snapshot(opts.region);
    swipeScanDown(ctx, opts.swipeX);
    ctx.sleep(SCAN_SWIPE.sleepMs);
    if (!refreshOk(ctx)) return { complete: false, pages, firstPageHits, failed: true };
    if (isRegionStill(ctx, before, opts.region, 0.012)) stillStreak++;
    else stillStreak = 0;
    const atBottom = isScrollbarAtBottom(ctx) || thumbNearBottom(ctx);
    if (stillStreak >= 2 || positiveZeroStreak >= 3 || (atBottom && zeroAddedStreak >= 2)) {
      return { complete: true, pages, firstPageHits, failed: false };
    }
    if (zeroAddedStreak >= 4 && stillStreak === 0) {
      ctx.log("warn", opts.label + " 连续 " + zeroAddedStreak + " 页零新增且画面仍在滚动（识别异常），该段不完整");
      return { complete: false, pages, firstPageHits, failed: true };
    }
  }
  ctx.log("warn", opts.label + " 未在页数上限内确认到底，标记不完整");
  return { complete: false, pages, firstPageHits, failed: false };
}

/** 对已筛选「种类=芙芙」的保管室页面按可见卡片槽位计数（不调用人脸库）。 */
function scanArchiveFouCount(ctx: FlowContext, maxPages: number, guard: () => boolean): { total: number; exact: boolean; pages: number; complete: boolean } {
  if (!refreshOk(ctx) || !guard()) return { total: 0, exact: false, pages: 0, complete: false };
  if (ctx.match("archive/empty_text", 0.15, ARCHIVE_EMPTY_ROI) !== null) {
    return { total: 0, exact: true, pages: 1, complete: true };
  }
  // 保管室 7×4 网格（首行顶 y≈170, 行距 149, 卡高 136）。用「卡片亮色/星级带」与蓝底区分。
  const fouCounter = new InstanceCounter("archive_fou_slots");
  let pages = 0;
  let stillStreak = 0;
  let zeroAdded = 0;
  let singleScreen = false;
  while (pages < maxPages && !ctx.cancelled()) {
    if (!refreshOk(ctx) || !guard()) return { total: fouCounter.total, exact: false, pages, complete: false };
    waitRegionSettled(ctx, ARCHIVE_LIST_REGION, 3);
    const hits: PageHitInfo[] = [];
    // 保管室 4 行满屏行心 y≈238,387,536,685；仅用图鉴占位统计非空槽，按色相粗分避免同图死撞。
    const rowY0s = [170, 319, 468, 617];
    for (let r = 0; r < rowY0s.length; r++) {
      const y0 = rowY0s[r];
      for (let c = 0; c < ARCHIVE_COL_X.length; c++) {
        const x0 = ARCHIVE_COL_X[c];
        const h = Math.min(82, 708 - (y0 + 18));
        if (h < 30) continue;
        const st = ctx.imageStats({ x: x0 + 18, y: y0 + 18, w: 86, h });
        const avg = ctx.avgColor({ x: x0 + 18, y: y0 + 18, w: 86, h });
        // 空槽位为平滑浅蓝背景（avg.b - avg.r 高且亮度标准差低）；真实芙芙卡含金/白/橙/紫边框。
        const isEmpty = avg.b - avg.r > 40 && st.meanSat < 0.45 && st.meanLuma > 100 && st.meanLuma < 175;
        if (isEmpty) continue;
        const bucket = avg.r > avg.b + 15 ? "atk" : "hp";
        hits.push({
          id: "fou_" + bucket,
          cx: x0 + 61,
          cy: y0 + 61,
          col: c,
          row: r,
        });
      }
    }
    if (pages === 0 && hits.length < 28) singleScreen = true;
    const added = fouCounter.addFrame(hits, []);
    if (added === 0) zeroAdded++;
    else zeroAdded = 0;
    pages++;
    if (singleScreen && hits.length < 28) {
      return { total: hits.length, exact: true, pages: 1, complete: true };
    }
    const before = ctx.snapshot(ARCHIVE_LIST_REGION);
    swipeScanDown(ctx, 550);
    ctx.sleep(SCAN_SWIPE.sleepMs);
    if (!refreshOk(ctx)) return { total: fouCounter.total, exact: false, pages, complete: false };
    if (isRegionStill(ctx, before, ARCHIVE_LIST_REGION, 0.012)) stillStreak++;
    else stillStreak = 0;
    if (stillStreak >= 2 || zeroAdded >= 3) {
      // 多屏扫描已确认到底（连续页无新增）：累计占位数即精确值；单屏路径在首屏已提前返回。
      return { total: fouCounter.total, exact: true, pages, complete: true };
    }
  }
  return { total: fouCounter.total, exact: false, pages, complete: false };
}

function loadStatsCheckpoint(ctx: FlowContext, enabled: boolean): StatCheckpoint {
  if (!enabled) return emptyStatCheckpoint();
  try {
    const raw = ctx.readData(CHECKPOINT_FILE);
    const r = loadStatCheckpoint(raw);
    if (r.legacyIgnored) {
      ctx.log("info", "检查点 v1（旧详情格式）已忽略，将重新列表直读");
    } else if (r.entries > 0) {
      const done = STAT_MODES.filter((m) => r.cp.modes[m]);
      ctx.log("info", "从检查点恢复 " + r.entries + " 名从者数值（已完成排序: " + (done.length > 0 ? done.join(",") : "无") + "）");
    }
    return r.cp;
  } catch (e) {
    ctx.log("warn", "检查点读取失败，忽略: " + String(e));
    return emptyStatCheckpoint();
  }
}

function writeStatsCheckpoint(ctx: FlowContext, cp: StatCheckpoint): void {
  try {
    ctx.writeData(CHECKPOINT_FILE, JSON.stringify(cp));
  } catch (e) {
    ctx.log("warn", "检查点写入失败: " + String(e));
  }
}

interface BagOptions {
  scanHeld: boolean;
  scanArchive: boolean;
  scanItems: boolean;
  readServantStats: boolean;
  minRarity: number;
  maxPages: number;
  resume: boolean;
}

function runBagScan(ctx: FlowContext): void {
  const rawOpts = ctx.options as Record<string, unknown>;
  const o: Record<string, unknown> =
    rawOpts && typeof rawOpts.opts === "object" && rawOpts.opts !== null ? (rawOpts.opts as Record<string, unknown>) : rawOpts;
  const opts: BagOptions = {
    scanHeld: asBool(o.scan_held, true),
    scanArchive: asBool(o.scan_archive, true),
    scanItems: asBool(o.scan_items, true),
    readServantStats: asBool(o.read_servant_stats, asBool(o.include_detail, true)),
    minRarity: clamp(asInt(o.min_rarity, 1), 1, 5),
    maxPages: Math.max(1, asInt(o.max_pages, 400)),
    resume: asBool(o.resume, true),
  };

  const notes: string[] = [
    "筛选口径：前置按种类隔离（从者页签筛「从者/芙芙」；礼装页签排除「经验值礼装」）；所持种火/芙芙直读从者强化选择页右侧「所持栏位」三页签 8×5 矩阵",
  ];
  const statCp = loadStatsCheckpoint(ctx, opts.resume);
  const statEntries = statCp.entries;
  let statAborted = false;
  let statsConsistent = true;
  let failedStatsIds: string[] = [];
  let statsPassesRun = 0;
  const statsSkippedPasses: StatMode[] = [];

  let heldStock: HeldStockSnapshot | null = null;
  let heldServantsTab: { count: number; cap: number } | null = null;
  let heldEquipsTab: { count: number; cap: number } | null = null;
  let heldEquipExpEmpty = false;
  let archiveServantsTab: { count: number; cap: number } | null = null;
  let archiveEquipsTab: { count: number; cap: number } | null = null;
  let archiveFouTotal = 0;
  let archiveFouExact = false;
  let archiveEmbersTotal = 0;
  let archiveMaterialsTotal = 0;
  let archiveEquipExpTotal = 0;

  const heldCounter = new InstanceCounter("held_servants");
  const heldEquipCounter = new InstanceCounter("held_equips");
  const heldEquipExpCounter = new InstanceCounter("held_equip_exp", 142);
  const archiveCounter = new InstanceCounter("archive_servants");
  const archiveEquipCounter = new InstanceCounter("archive_equips", 142);

  const sections = {
    held_stock: false,
    held_servants: false,
    held_equips: false,
    detail: false,
    archive_servants: false,
    archive_equips: false,
    archive_embers: false,
    items: false,
  };

  const writeCp = (): void => writeStatsCheckpoint(ctx, { version: 2, modes: statCp.modes, entries: statEntries });

  // 单趟排序扫描：切换排序 → 回顶 → 列表逐页身份+角标直读（失败 fail-closed 记入缺失）。
  const runStatPass = (mode: StatMode, counter: InstanceCounter, label: string): { complete: boolean; pages: number; firstPageHits: number; failed: boolean } => {
    const sw = switchSortMode(ctx, mode);
    if (!sw.ok) {
      ctx.log("error", "[" + label + "] 切换排序 " + SORT_LABELS[mode] + " 失败: " + sw.reason);
      notes.push(label + " 切换排序 " + SORT_LABELS[mode] + " 失败: " + sw.reason);
      statAborted = true;
      return { complete: false, pages: 0, firstPageHits: 0, failed: true };
    }
    if (!ensureListTop(ctx)) {
      ctx.log("error", "[" + label + "] 回顶失败");
      notes.push(label + " 回顶失败");
      statAborted = true;
      return { complete: false, pages: 0, firstPageHits: 0, failed: true };
    }
    let passOk = 0;
    let passFail = 0;
    const r = scanListPages(ctx, {
      kind: "servants",
      labels: mode,
      colX0: 83,
      colPitch: 140,
      counter,
      guard: () => smallIconsVisible(ctx) && !filterModalOpen(ctx) && detectSortMode(ctx) === mode,
      guardLabel: "小图标列表/" + SORT_LABELS[mode],
      maxPages: opts.maxPages,
      firstPageZeroOk: false,
      region: LIST_REGION,
      label,
      onPageHits: (hits) => {
        for (const h of hits) {
          if (mergeLabeledHit(statEntries, h, mode)) passOk++;
          else passFail++;
        }
        writeCp();
        return true;
      },
    });
    if (r.complete && !r.failed) statCp.modes[mode] = true;
    if (r.failed) statAborted = true;
    writeCp();
    ctx.log(
      "debug",
      "[" + label + "] 趟完成: pages=" + r.pages + " hits=" + r.firstPageHits + " complete=" + r.complete + " failed=" + r.failed +
        " 角标ok=" + passOk + " 角标失败=" + passFail,
    );
    return r;
  };

  try {
    // ---------- Phase 1: 从者强化选择页「所持栏位」三页签 ----------
    if (opts.scanHeld) {
      if (enterEnhanceServantSelect(ctx)) {
        heldStock = readEnhanceStock(ctx);
        sections.held_stock = heldStock.ok;
        if (heldStock.ok) {
          ctx.log(
            "info",
            "所持栏位读取完成: 持有从者=" + heldStock.heldServantsTotal +
              " 种火=" + (heldStock.exp?.total ?? 0) +
              " ATK芙芙=" + (heldStock.atkFou?.total ?? 0) +
              " HP芙芙=" + (heldStock.hpFou?.total ?? 0),
          );
        } else {
          ctx.log("warn", "所持栏位读取不完整: " + heldStock.reason);
          notes.push("所持栏位读取失败/不完整: " + heldStock.reason);
        }
        const exited = exitEnhanceToMain(ctx);
        if (!exited) {
          ctx.log("warn", "未能从强化选择页退回主界面");
          notes.push("强化选择页退出失败");
        }
      } else {
        ctx.log("warn", "未能进入从者强化选择页，跳过所持栏位直读");
        notes.push("未能进入从者强化选择页，未读取所持栏位矩阵");
      }

      // ---------- Phase 2: 灵基一览（前置筛选「种类=从者」+ 三趟排序列表直读数值） ----------
      if (refreshOk(ctx) && stockSidebarVisible(ctx)) {
        ctx.log("error", "仍停留在从者强化选择页，拒绝误进灵基一览段");
        notes.push("仍停留在从者强化选择页，跳过灵基一览");
      } else if (!enterServantList(ctx) || stockSidebarVisible(ctx) || archiveTitleVisible(ctx)) {
        ctx.log("error", "未能进入灵基一览小图标页，所持段跳过");
        notes.push("未能进入灵基一览，所持从者/礼装/数值未扫");
      } else {
        if (refreshOk(ctx)) {
          heldServantsTab = readTabCount(ctx, INV_TAB_COUNT_ROIS.servant);
          heldEquipsTab = readTabCount(ctx, INV_TAB_COUNT_ROIS.equip);
          ctx.log(
            "info",
            "灵基一览顶部总数: 从者=" + (heldServantsTab ? heldServantsTab.count + "/" + heldServantsTab.cap : "未读出") +
              " 礼装=" + (heldEquipsTab ? heldEquipsTab.count + "/" + heldEquipsTab.cap : "未读出"),
          );
        }
        const fRes = applyServantKindFilter(ctx, "servant", "盘点·所持从者");
        if (!fRes.ok) {
          ctx.log("error", "所持从者筛选失败: " + fRes.reason);
          notes.push("所持从者前置筛选失败: " + fRes.reason);
        } else if (!ensureListTop(ctx)) {
          ctx.log("error", "所持从者页回顶失败");
          notes.push("所持从者页回顶失败");
        } else {
          const expectedServ = heldStock?.heldServantsTotal ?? null;
          let copiesOk = true;
          if (!opts.readServantStats) {
            const r = scanListPages(ctx, {
              kind: "servants",
              colX0: 83,
              colPitch: 140,
              counter: heldCounter,
              guard: () => smallIconsVisible(ctx) && !filterModalOpen(ctx),
              guardLabel: "小图标列表",
              maxPages: opts.maxPages,
              firstPageZeroOk: false,
              region: LIST_REGION,
              label: "[盘点·所持从者]",
            });
            copiesOk = expectedServ === null || heldCounter.total === expectedServ;
            if (!copiesOk) {
              ctx.log("warn", "校验差异：所持从者实扫副本=" + heldCounter.total + " vs 持有从者=" + expectedServ + "（差 " + ((expectedServ ?? 0) - heldCounter.total) + "）");
              notes.push(
                "所持从者副本校验差异：实扫 " + heldCounter.total + " vs 持有从者 " + expectedServ +
                  "（差异可能含图鉴缺头像模板的新从者，保持 fail-closed 不猜 ID）",
              );
            }
            sections.held_servants = r.complete && copiesOk;
            notes.push("read_servant_stats=false，未读从者数值");
            ctx.log("info", "所持从者扫描完成: 页=" + r.pages + " 种类=" + heldCounter.countsById().size + " 副本=" + heldCounter.total + " 完整=" + sections.held_servants);
          } else {
            const initialSort = detectSortMode(ctx);
            if (!initialSort) notes.push("未识别到初始排序按钮（切换排序时复核）");
            const rLevel = runStatPass("level", heldCounter, "[盘点·所持从者·等级]");
            statsPassesRun++;
            copiesOk = expectedServ === null || heldCounter.total === expectedServ;
            if (!copiesOk) {
              ctx.log("warn", "校验差异：所持从者实扫副本=" + heldCounter.total + " vs 持有从者=" + expectedServ + "（差 " + ((expectedServ ?? 0) - heldCounter.total) + "）");
              notes.push(
                "所持从者副本校验差异：实扫 " + heldCounter.total + " vs 持有从者 " + expectedServ +
                  "（差异可能含图鉴缺头像模板的新从者，保持 fail-closed 不猜 ID）",
              );
            }
            sections.held_servants = rLevel.complete && !rLevel.failed && copiesOk;
            let passesOk = rLevel.complete && !rLevel.failed;
            const currentIds = new Set(heldCounter.countsById().keys());
            const syncEntryMeta = (): void => {
              const counts = heldCounter.countsById();
              const firstHits = heldCounter.firstHitById();
              for (const [id, c] of counts) {
                let e = statEntries[id];
                const fh = firstHits.get(id);
                if (!e) {
                  e = {
                    id,
                    collection_no: fh?.collectionNo ?? 0,
                    name: fh?.name ?? "",
                    class: fh?.className ?? "",
                    rarity: fh?.rarity ?? 0,
                    copies: c,
                    score: fh?.score ?? 0,
                    template: fh?.template ?? "",
                  };
                  statEntries[id] = e;
                } else {
                  e.copies = c;
                  if (fh) {
                    e.collection_no = fh.collectionNo ?? e.collection_no;
                    e.name = fh.name ?? e.name;
                    e.class = fh.className ?? e.class;
                    e.rarity = fh.rarity ?? e.rarity;
                    e.score = fh.score ?? e.score;
                    e.template = fh.template ?? e.template;
                  }
                }
              }
            };
            syncEntryMeta();
            for (const mode of ["bond", "np"] as const) {
              if (!passesOk) break;
              const haveAll = currentIds.size > 0 && Array.from(currentIds).every((id) => hasModeValue(statEntries[id], mode));
              if (opts.resume && statCp.modes[mode] && haveAll) {
                statsSkippedPasses.push(mode);
                ctx.log("info", "[盘点·所持从者·" + SORT_LABELS[mode] + "] 检查点已覆盖全部当前从者，跳过该排序趟");
                continue;
              }
              const passCounter = new InstanceCounter("held_servants_" + mode);
              const rMode = runStatPass(mode, passCounter, "[盘点·所持从者·" + SORT_LABELS[mode] + "]");
              statsPassesRun++;
              if (!rMode.complete || rMode.failed) {
                passesOk = false;
                notes.push("所持从者 " + SORT_LABELS[mode] + " 排序趟未完成/失败");
                break;
              }
              const passIds = new Set(passCounter.countsById().keys());
              let sameSet = passIds.size === currentIds.size;
              if (sameSet) {
                for (const id of currentIds) {
                  if (!passIds.has(id)) {
                    sameSet = false;
                    break;
                  }
                }
              }
              if (!sameSet || passCounter.total !== heldCounter.total) {
                statsConsistent = false;
                const msg = "所持从者 " + SORT_LABELS[mode] + " 趟与等级趟不一致: 副本 " + passCounter.total + " vs " + heldCounter.total + " 种类 " + passIds.size + " vs " + currentIds.size;
                ctx.log("warn", msg);
                notes.push(msg);
              }
              syncEntryMeta();
              writeCp();
            }
            syncEntryMeta();
            const requiredIds: string[] = [];
            for (const id of currentIds) {
              const e = statEntries[id];
              if (e && e.rarity >= opts.minRarity) requiredIds.push(id);
            }
            failedStatsIds = requiredIds.filter((id) => !entryComplete(statEntries[id]));
            if (initialSort) {
              const restore = switchSortMode(ctx, initialSort);
              if (!restore.ok) {
                ctx.log("warn", "恢复初始排序 " + SORT_LABELS[initialSort] + " 失败: " + restore.reason);
                notes.push("恢复初始排序失败: " + restore.reason);
              }
            }
            const allModesDone = STAT_MODES.every((m) => statCp.modes[m]);
            sections.detail = !statAborted && passesOk && statsConsistent && rLevel.complete && !rLevel.failed && allModesDone && failedStatsIds.length === 0;
            if (failedStatsIds.length > 0) notes.push("列表直读数值缺失 " + failedStatsIds.length + " 名（见 detail_failures）");
            ctx.log(
              "info",
              "所持从者数值直读完成: 页(等级)=" + rLevel.pages + " 种类=" + heldCounter.countsById().size + " 副本=" + heldCounter.total +
                " 完成排序=" + STAT_MODES.filter((m) => statCp.modes[m]).join(",") +
                " 跳过=" + (statsSkippedPasses.join(",") || "无") + " 趟数=" + statsPassesRun +
                " 缺失=" + failedStatsIds.length + " 一致=" + statsConsistent + " 完整=" + sections.detail,
            );
            writeCp();
          }
        }

        // ---------- Phase 3: 灵基一览礼装（排除「经验值礼装」） ----------
        if (smallIconsVisible(ctx) && switchToEquipPage(ctx)) {
          const ef = applyEquipKindFilter(ctx, "real", "盘点·所持礼装");
          if (!ef.ok) {
            ctx.log("warn", "所持礼装筛选失败: " + ef.reason);
            notes.push("所持礼装筛选失败: " + ef.reason);
          } else if (!ensureListTop(ctx)) {
            ctx.log("warn", "所持礼装页回顶失败");
            notes.push("所持礼装页回顶失败");
          } else {
            const er = scanListPages(ctx, {
              kind: "equips",
              colX0: 83,
              colPitch: 140,
              counter: heldEquipCounter,
              guard: () => smallIconsVisible(ctx) && !filterModalOpen(ctx),
              guardLabel: "小图标列表",
              maxPages: opts.maxPages,
              firstPageZeroOk: true,
              region: LIST_REGION,
              label: "[盘点·所持礼装]",
            });
            sections.held_equips = er.complete;
            ctx.log(
              er.complete ? "info" : "warn",
              "所持真礼装扫描完成: 页=" + er.pages + " 种类=" + heldEquipCounter.countsById().size + " 副本=" + heldEquipCounter.total + " 完整=" + er.complete,
            );
            if (!er.complete) {
              notes.push("所持真礼装扫描不完整（EquipFaces 未覆盖的 3★ 等卡面或识别异常），实扫副本=" + heldEquipCounter.total);
            }
          }
          // 快速检查「仅经验值礼装」是否为空（1 帧判空）。
          const exf = applyEquipKindFilter(ctx, "exp", "盘点·所持礼装经验卡");
          if (exf.ok) {
            ctx.sleep(250);
            refreshOk(ctx);
            if (ctx.match("archive/empty_text", 0.15, ARCHIVE_EMPTY_ROI) !== null) {
              heldEquipExpEmpty = true;
            } else {
              const exr = scanListPages(ctx, {
                kind: "equips",
                pseudo: EQUIP_EXP_SPECS,
                colX0: 83,
                colPitch: 140,
                counter: heldEquipExpCounter,
                guard: () => smallIconsVisible(ctx) && !filterModalOpen(ctx),
                guardLabel: "小图标列表",
                maxPages: 12,
                firstPageZeroOk: true,
                region: LIST_REGION,
                label: "[盘点·所持礼装经验卡]",
              });
              ctx.log("info", "所持礼装经验卡扫描: 页=" + exr.pages + " 命中=" + heldEquipExpCounter.total);
              if (heldEquipExpCounter.total === 0 && !heldEquipExpEmpty) {
                notes.push("所持经验值礼装未命中任何模板（equip_exp 模板采自保管室卡面，未适配所持页卡面），经验卡数量未计入");
              }
            }
          } else if (!heldEquipExpEmpty) {
            notes.push("所持经验值礼装筛选未成功，经验卡数量未计入");
          }
        } else {
          ctx.log("warn", "未能切到礼装页，所持礼装段跳过");
          notes.push("礼装页切换失败，所持礼装未扫");
        }
      }
    }

    // ---------- Phase 4: 灵基保管室（前置筛选 + 互补减法） ----------
    if (opts.scanArchive) {
      const nav = openArchive(ctx, { direction: "toHeld", label: "盘点·保管室" });
      if (!nav.ok) {
        ctx.log("warn", "保管室导航失败: " + nav.reason);
        notes.push("保管室未进入：" + nav.reason);
      } else {
        const guard = (): boolean => archiveTitleVisible(ctx) && !filterModalOpen(ctx);
        if (!tabSelectedOrange(ctx, { x: 14, y: 98, w: 168, h: 61 })) {
          ctx.tapRoi({ x: 81, y: 118, w: 46, h: 21 });
          ctx.sleep(900);
          refreshOk(ctx);
        }
        archiveServantsTab = readTabCount(ctx, ARCHIVE_TAB_COUNT_ROIS.servant);
        archiveEquipsTab = readTabCount(ctx, ARCHIVE_TAB_COUNT_ROIS.equip);
        ctx.log(
          "info",
          "保管室顶部总数: 从者页=" + (archiveServantsTab ? archiveServantsTab.count + "/" + archiveServantsTab.cap : "未读出") +
            " 礼装页=" + (archiveEquipsTab ? archiveEquipsTab.count + "/" + archiveEquipsTab.cap : "未读出"),
        );
        if (!ensureFinestList(ctx) && !smallIconsVisible(ctx)) {
          ctx.log("warn", "保管室未能确认最密布局");
          notes.push("保管室最密布局未确认");
        }

        // 4a. 保管室真从者（通常极少，仅 1 屏）
        const sf = applyServantKindFilter(ctx, "servant", "盘点·保管室从者");
        if (!sf.ok) {
          notes.push("保管室从者筛选失败：" + sf.reason);
        } else {
          ctx.sleep(250);
          refreshOk(ctx);
          if (ctx.match("archive/empty_text", 0.15, ARCHIVE_EMPTY_ROI) !== null) {
            sections.archive_servants = true;
          } else {
            ensureTopBySwipes(ctx, ARCHIVE_LIST_REGION, guard);
            const sr = scanListPages(ctx, {
              kind: "servants",
              layout: "archive7",
              swipeX: 550,
              colX0: 80,
              colPitch: 132,
              counter: archiveCounter,
              guard,
              guardLabel: "保管室标题",
              maxPages: opts.maxPages,
              firstPageZeroOk: true,
              region: ARCHIVE_LIST_REGION,
              label: "[盘点·保管室从者]",
            });
            sections.archive_servants = sr.complete;
          }
          ctx.log("info", "保管室真从者扫描完成: 种类=" + archiveCounter.countsById().size + " 副本=" + archiveCounter.total);
        }

        // 4b. 保管室芙芙（前置筛选「种类=芙芙」，槽位占用计数，不调人脸库）
        const ff = applyServantKindFilter(ctx, "fou", "盘点·保管室芙芙");
        let fouOk = false;
        if (!ff.ok) {
          notes.push("保管室芙芙筛选失败：" + ff.reason);
        } else {
          ctx.sleep(250);
          refreshOk(ctx);
          ensureTopBySwipes(ctx, ARCHIVE_LIST_REGION, guard);
          const fr = scanArchiveFouCount(ctx, 40, guard);
          archiveFouTotal = fr.total;
          archiveFouExact = fr.exact;
          fouOk = fr.complete;
          ctx.log("info", "保管室芙芙计数完成: total=" + archiveFouTotal + " exact=" + archiveFouExact + " pages=" + fr.pages);
        }

        // 4c. 保管室种火（互补减法：总数 - 真从者 - 芙芙，零扫 600+ 张种火）
        if (archiveServantsTab !== null && sections.archive_servants) {
          archiveMaterialsTotal = Math.max(0, archiveServantsTab.count - archiveCounter.total);
          if (fouOk) {
            archiveEmbersTotal = Math.max(0, archiveMaterialsTotal - archiveFouTotal);
            sections.archive_embers = true;
            if (!archiveFouExact) {
              notes.push("保管室芙芙超过单屏，种火=顶部总数(" + archiveServantsTab.count + ")-真从者(" + archiveCounter.total + ")-芙芙估计(" + archiveFouTotal + ")=" + archiveEmbersTotal + "；种火+芙芙合计(" + archiveMaterialsTotal + ")精确");
            }
          } else {
            notes.push("保管室芙芙未完成，仅确认种火+芙芙合计=" + archiveMaterialsTotal);
          }
        }

        // 4d. 保管室礼装（切页签 → 排除「经验值礼装」扫描真礼装）
        ctx.tapRoi({ x: 269, y: 118, w: 46, h: 21 });
        ctx.sleep(1000);
        refreshOk(ctx);
        if (!tabSelectedOrange(ctx, { x: 202, y: 98, w: 168, h: 61 })) {
          ctx.log("warn", "保管室礼装页签未确认选中");
          notes.push("保管室礼装页签未能切换");
        } else {
          if (!ensureFinestList(ctx)) ctx.log("warn", "保管室礼装页未能确认最密布局");
          const ef = applyEquipKindFilter(ctx, "real", "盘点·保管室礼装");
          if (!ef.ok) {
            notes.push("保管室礼装筛选失败：" + ef.reason);
          } else {
            ctx.sleep(250);
            refreshOk(ctx);
            if (ctx.match("archive/empty_text", 0.15, ARCHIVE_EMPTY_ROI) !== null) {
              sections.archive_equips = true;
            } else {
              ensureTopBySwipes(ctx, ARCHIVE_LIST_REGION, guard);
              const er = scanListPages(ctx, {
                kind: "equips",
                layout: "archive7",
                swipeX: 550,
                colX0: 80,
                colPitch: 132,
                counter: archiveEquipCounter,
                guard,
                guardLabel: "保管室标题",
                maxPages: opts.maxPages,
                firstPageZeroOk: true,
                region: ARCHIVE_LIST_REGION,
                label: "[盘点·保管室礼装]",
              });
              sections.archive_equips = er.complete;
              if (!er.complete) {
                notes.push("保管室真礼装扫描不完整（EquipFaces 未覆盖卡面或识别异常），实扫副本=" + archiveEquipCounter.total + "，经验卡未推算");
              }
            }
            if (archiveEquipsTab !== null && sections.archive_equips) {
              archiveEquipExpTotal = Math.max(0, archiveEquipsTab.count - archiveEquipCounter.total);
            }
            ctx.log("info", "保管室真礼装扫描完成: 种类=" + archiveEquipCounter.countsById().size + " 副本=" + archiveEquipCounter.total + " 推算经验卡=" + archiveEquipExpTotal);
          }
        }
      }
    }

    if (opts.scanItems) {
      sections.items = false;
      notes.push("道具一览（背包素材页）入口与网格尚未实机标定，本轮未扫，items_complete=false");
      ctx.log("warn", "道具一览未标定，跳过道具段");
    }
  } catch (e) {
    ctx.log("error", "盘点流程异常（已写部分审计）: " + String(e));
    notes.push("流程异常: " + String(e));
  }

  // ---------- 汇总输出 ----------
  const heldEmbersTotal = heldStock?.exp?.total ?? 0;
  const heldAtkFouTotal = heldStock?.atkFou?.total ?? 0;
  const heldHpFouTotal = heldStock?.hpFou?.total ?? 0;
  const heldFouTotal = heldAtkFouTotal + heldHpFouTotal;
  const heldServantsExpected = heldStock?.heldServantsTotal ?? null;
  const heldSum = heldServantsExpected !== null ? heldServantsExpected + heldEmbersTotal + heldFouTotal : null;
  const heldTabOk = heldSum !== null && heldServantsTab !== null && heldSum === heldServantsTab.count;
  const heldCopiesOk = heldServantsExpected !== null && heldCounter.total === heldServantsExpected;

  if (heldSum !== null && heldServantsTab !== null && !heldTabOk) {
    notes.push("所持总数校验未过: 持有从者(" + heldServantsExpected + ")+种火(" + heldEmbersTotal + ")+ATK芙芙(" + heldAtkFouTotal + ")+HP芙芙(" + heldHpFouTotal + ")=" + heldSum + " vs 灵基一览=" + heldServantsTab.count);
  }

  const buildServants = (counter: InstanceCounter, withStats: boolean) => {
    const counts = counter.countsById();
    const first = counter.firstHitById();
    const arr = Array.from(first.values()).sort((a, b) => (a.collectionNo ?? 0) - (b.collectionNo ?? 0) || (a.id < b.id ? -1 : 1));
    return arr.map((h) => {
      const e: ServantStatEntry | undefined = withStats ? statEntries[h.id] : undefined;
      // detail_read 反映该从者三项数值是否实际读全；min_rarity 只控制是否计入缺失失败项。
      // 未读全时保留已知的单项数值（np_level 未读出为 null），供审计与 fail-closed 策略使用。
      const ok = withStats && entryComplete(e);
      return {
        id: h.id,
        collection_no: h.collectionNo ?? 0,
        name: h.name ?? "",
        class: h.className ?? "",
        rarity: h.rarity ?? 0,
        copies: counts.get(h.id) ?? 0,
        level: e?.level ?? 0,
        level_cap: e?.level_cap ?? 0,
        np_level: e?.np_level ?? null,
        bond_level: e?.bond_level ?? 0,
        detail_read: ok,
        matched_template: h.template ?? "",
        match_score: h.score ?? 0,
      };
    });
  };
  const buildEquips = (counter: InstanceCounter) => {
    const counts = counter.countsById();
    const first = counter.firstHitById();
    const arr = Array.from(first.values()).sort((a, b) => (a.collectionNo ?? 0) - (b.collectionNo ?? 0) || (a.id < b.id ? -1 : 1));
    return arr.map((h) => ({
      id: h.id,
      collection_no: h.collectionNo ?? 0,
      name: h.name ?? "",
      rarity: h.rarity ?? 0,
      copies: counts.get(h.id) ?? 0,
      matched_template: h.template ?? "",
      match_score: h.score ?? 0,
    }));
  };

  const audit = {
    schema_version: 1,
    kind: "bag_scan",
    generated_at_epoch: Math.floor(Date.now() / 1000),
    filter_policy: "category_prefiltered_with_sidebar",
    scan_complete: sections,
    held_stock: heldStock
      ? {
          held_servants_expected: heldStock.heldServantsTotal,
          held_servants_cap: heldStock.heldServantsCap,
          exp: heldStock.exp,
          atk_fou: heldStock.atkFou,
          hp_fou: heldStock.hpFou,
        }
      : null,
    checksums: {
      held_servants_tab: heldServantsTab?.count ?? null,
      held_servants_expected: heldServantsExpected,
      held_sum: heldSum,
      held_tab_ok: heldTabOk,
      held_servants_copies_ok: heldCopiesOk,
      held_equips_tab: heldEquipsTab?.count ?? null,
      held_equip_exp_empty: heldEquipExpEmpty,
      held_equip_exp_scanned: heldEquipExpCounter.total,
      archive_servants_tab: archiveServantsTab?.count ?? null,
      archive_equips_tab: archiveEquipsTab?.count ?? null,
      archive_materials_total: archiveMaterialsTotal,
      archive_fou_exact: archiveFouExact,
      archive_equip_exp_total: archiveEquipExpTotal,
    },
    held_servants: buildServants(heldCounter, opts.readServantStats),
    held_equips: buildEquips(heldEquipCounter),
    archive_servants: buildServants(archiveCounter, false),
    archive_equips: buildEquips(archiveEquipCounter),
    archive_embers_total: archiveEmbersTotal,
    archive_fou_total: archiveFouTotal,
    held_embers_total: heldEmbersTotal,
    held_fou_total: heldFouTotal,
    items: [] as unknown[],
    detail_failures: failedStatsIds,
    notes,
    totals: {
      held_servants_tab: heldServantsTab?.count ?? null,
      held_servants_expected: heldServantsExpected,
      held_servant_copies: heldCounter.total,
      held_servant_kinds: heldCounter.countsById().size,
      held_equips_tab: heldEquipsTab?.count ?? null,
      held_equip_copies: heldEquipCounter.total,
      held_equip_kinds: heldEquipCounter.countsById().size,
      held_equip_exp_scanned: heldEquipExpCounter.total,
      archive_servants_tab: archiveServantsTab?.count ?? null,
      archive_servant_copies: archiveCounter.total,
      archive_equips_tab: archiveEquipsTab?.count ?? null,
      archive_equip_copies: archiveEquipCounter.total,
      archive_equip_exp_total: archiveEquipExpTotal,
      held_embers: heldEmbersTotal,
      held_atk_fou: heldAtkFouTotal,
      held_hp_fou: heldHpFouTotal,
      held_fou: heldFouTotal,
      archive_materials_total: archiveMaterialsTotal,
      archive_embers: archiveEmbersTotal,
      archive_fou: archiveFouTotal,
    },
  };

  let wrote = false;
  try {
    ctx.writeData(AUDIT_FILE, JSON.stringify(audit));
    wrote = true;
  } catch (e) {
    ctx.log("error", "审计文件写入失败: " + String(e));
  }
  if (opts.readServantStats && sections.detail && sections.held_servants) {
    try {
      writeStatsCheckpoint(ctx, emptyStatCheckpoint());
    } catch (e) {
      // 检查点清理失败不影响审计
    }
  }

  ctx.log(
    "info",
    "盘点结束: 所持[tab=" + (heldServantsTab?.count ?? "?") + " expected=" + (heldServantsExpected ?? "?") +
      " 实扫=" + heldCounter.total + "/" + heldCounter.countsById().size + "种 种火=" + heldEmbersTotal +
      " 芙芙=" + heldAtkFouTotal + "+" + heldHpFouTotal + " 校验=" + heldTabOk + "] " +
      "所持礼装[tab=" + (heldEquipsTab?.count ?? "?") + " 实扫=" + heldEquipCounter.total + "] " +
      "保管室[tab=" + (archiveServantsTab?.count ?? "?") + " 从者=" + archiveCounter.total +
      " 芙芙=" + archiveFouTotal + " 种火=" + archiveEmbersTotal + " 礼装tab=" + (archiveEquipsTab?.count ?? "?") +
      " 真礼装=" + archiveEquipCounter.total + " 推算经验卡=" + archiveEquipExpTotal + "] wrote=" + wrote,
  );
  try {
    closeServantList(ctx);
    for (let step = 0; step < 3; step++) {
      if (!refreshOk(ctx)) break;
      const closeHit = ctx.match("stock/select_close", 0.01, { x: 0, y: 0, w: 220, h: 90 });
      if (!closeHit) break;
      ctx.tapHit(closeHit);
      ctx.sleep(800);
    }
    returnToMain(ctx, { maxSteps: 6, stepSleepMs: 900, refresh: () => refreshOk(ctx) });
  } catch (e) {
    // 回主界面失败不影响审计结论
  }
  if (!wrote) ctx.fail("审计文件写入失败");
  const anyData =
    (heldStock?.ok ?? false) || heldCounter.total + heldEquipCounter.total + archiveCounter.total + archiveEquipCounter.total > 0;
  if (!anyData && (opts.scanHeld || opts.scanArchive)) ctx.fail("盘点无有效结果（见日志）");
}

export default {
  run(ctx: FlowContext): void {
    runBagScan(ctx);
  },
  resume(ctx: FlowContext, _state: unknown): void {
    runBagScan(ctx);
  },
};
