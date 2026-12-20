import type { FlowContext, Rect } from "../../types/fgo";
import { findBack } from "./screen";
import { smallIconsVisible } from "./collection_nav";
import {
  extractLines,
  fallbackLevel,
  firstFraction,
  normalizeLevel,
  skillsReadable,
  type ServantDetailExtracted,
} from "./servant_detail";

// 从者详情捕获（自 task_scan.zig scanDetailPage 移植）：点开目标卡 → 能力页签确认 →
// 等级/羁绊 ROI OCR → 右侧面板逐屏 OCR 拼接解析（读出宝具等级即停滚）→ 返回列表。
// TS 无缩放 OCR，Zig 的 2x 放大 NP 兜底重试省略（解析器窗口兜底仍在）。

export interface ServantDetailRecord extends ServantDetailExtracted {
  level: number;
  level_cap: number;
  bond_level: number;
}

export interface CaptureResult {
  record: ServantDetailRecord;
  closed: boolean;
}

const PANEL_ROI: Rect = { x: 530, y: 165, w: 690, h: 545 };
const DETAIL_TAB_ROI: Rect = { x: 480, y: 80, w: 800, h: 110 };
const LEVEL_ROIS: readonly Rect[] = [
  { x: 760, y: 215, w: 330, h: 78 },
  { x: 800, y: 215, w: 290, h: 78 },
  { x: 830, y: 215, w: 260, h: 78 },
];
const BOND_ROIS: readonly Rect[] = [
  { x: 745, y: 440, w: 280, h: 80 },
  { x: 745, y: 495, w: 280, h: 75 },
];
const BACK_ROI: Rect = { x: 0, y: 0, w: 230, h: 100 };

function refreshOk(ctx: FlowContext): boolean {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}

export function matchDetailTab(ctx: FlowContext): boolean {
  return ctx.match("inventory/detail_tab_ability", 0.14, DETAIL_TAB_ROI) !== null;
}

function openDetailPage(ctx: FlowContext, name: string, tapTarget: () => void): boolean {
  for (let attempt = 0; attempt < 2; attempt++) {
    if (!refreshOk(ctx)) return false;
    if (matchDetailTab(ctx)) return true;
    if (!smallIconsVisible(ctx)) {
      ctx.log("warn", "打开详情前不在小图标灵基一览列表，跳过 " + name);
      return false;
    }
    ctx.log("debug", "点击从者卡 " + name);
    tapTarget();
    for (let tries = 0; tries < 20; tries++) {
      if (ctx.cancelled()) return false;
      ctx.sleep(180);
      if (!refreshOk(ctx)) return false;
      if (matchDetailTab(ctx)) return true;
    }
  }
  return false;
}

function closeDetailToList(ctx: FlowContext): boolean {
  // 详情页左上「关闭」按钮：实测根模板 close 得分 0.006（308px? ROI 内最佳），
  // enhance/detail_close 与后退按钮在此页均 >0.16 不可用；逐轮尝试 tap 后复核列表。
  for (let tries = 0; tries < 18; tries++) {
    if (ctx.cancelled()) return false;
    if (smallIconsVisible(ctx)) return true;
    const closeHit =
      ctx.match("close", 0.05, BACK_ROI) ??
      ctx.match("enhance/detail_close", 0.08, BACK_ROI) ??
      findBack(ctx, { backThreshold: 0.03 });
    if (closeHit) ctx.tapHit(closeHit);
    ctx.sleep(180);
    if (!refreshOk(ctx)) return false;
  }
  return smallIconsVisible(ctx);
}

function readDetailLevel(ctx: FlowContext): [number, number] | null {
  for (let attempt = 0; attempt < 6; attempt++) {
    if (attempt > 0) {
      ctx.sleep(240);
      if (!refreshOk(ctx)) return null;
    }
    for (const roi of LEVEL_ROIS) {
      let text = "";
      try {
        text = ctx.ocr(roi);
      } catch (e) {
        continue;
      }
      const f = fallbackLevel([text]);
      if (f && f[0] <= f[1]) return f;
    }
  }
  return null;
}

function readDetailBond(ctx: FlowContext): number {
  for (const roi of BOND_ROIS) {
    let text = "";
    try {
      text = ctx.ocr(roi);
    } catch (e) {
      continue;
    }
    const f = firstFraction(text);
    if (f && f[0] >= 1 && f[0] <= 15 && f[1] >= 10 && f[1] <= 15) return f[0];
  }
  return 0;
}

/// 详情字段是否完整（已解放技能须有等级；宝具与等级须读出），口径同 Zig rosterRecordValid+skillsReadable。
export function detailRecordValid(r: ServantDetailRecord): boolean {
  return r.level > 0 && r.np_level > 0 && skillsReadable(r);
}

/**
 * 打开并读取一页详情。tapTarget 必须在本帧刚完成页面扫描后立即执行
 * （hitId token 绑定帧序号，中间不得 refresh）。
 */
export function captureServantDetail(ctx: FlowContext, targetId: string, tapTarget: () => void): CaptureResult | null {
  if (!openDetailPage(ctx, targetId, tapTarget)) {
    ctx.log("error", "未能打开从者详情 " + targetId + "，跳过该名");
    return null;
  }
  ctx.sleep(120);
  if (!refreshOk(ctx)) return null;
  let levelOpt = readDetailLevel(ctx);
  const bondLevel = readDetailBond(ctx);

  const lines: string[] = [];
  let samePanel = 0;
  for (let step = 0; step < 24; step++) {
    if (ctx.cancelled()) return null;
    let panelLines: string[] = [];
    try {
      panelLines = ctx.ocrLines(PANEL_ROI).map((l) => l.text);
    } catch (e) {
      ctx.log("warn", "详情页面板 OCR 失败，停止滚动（已收集文本继续解析）");
      break;
    }
    for (const t of panelLines) lines.push(t);
    if (extractLines(lines).np_level > 0) break;
    const before = ctx.snapshot(PANEL_ROI);
    ctx.swipe(1000 / 1280, 620 / 720, 1000 / 1280, 140 / 720, 260, 110);
    ctx.sleep(90);
    if (!refreshOk(ctx)) return null;
    if (ctx.diffRatio(before, PANEL_ROI) <= 0.015) samePanel++;
    else samePanel = 0;
    if (samePanel >= 2) break;
  }

  const ex = extractLines(lines);
  const detLevel = fallbackLevel(lines);
  if (detLevel) levelOpt = detLevel;
  const record: ServantDetailRecord = {
    level: levelOpt ? normalizeLevel(levelOpt[0], levelOpt[1]) : 0,
    level_cap: levelOpt ? levelOpt[1] : 0,
    bond_level: bondLevel,
    np_level: ex.np_level,
    skills: ex.skills,
    append_skills: ex.append_skills,
    skills_locked: ex.skills_locked,
  };
  ctx.log(
    "debug",
    "roster " + targetId + ": Lv." + record.level + "/" + record.level_cap + " NP" + record.np_level +
      " 技能[" + record.skills.join(",") + "] 追加[" + record.append_skills.join(",") + "] 羁绊" + record.bond_level,
  );
  const closed = closeDetailToList(ctx);
  if (!closed) ctx.log("error", "关闭从者详情返回列表失败 " + targetId);
  return { record, closed };
}
