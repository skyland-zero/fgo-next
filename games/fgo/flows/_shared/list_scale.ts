import type { FlowContext, Hit } from "../../types/fgo";

// FGO 列表左下角图标缩放按钮三档：finest(4x4 最密) / dense(3x3 中图标) / large(2x2 大图)。
// 与 Zig games/fgo/core/list_scale.zig 同模板/同 ROI/同阈值（0.14），流程侧纯 TS 编排。

const ZOOM_ROI = { x: 2, y: 598, w: 110, h: 122 };
const TH = 0.14;

export type ListScale = "finest" | "dense" | "large" | "unknown";

const SCALES: readonly (readonly [ListScale, string])[] = [
  ["finest", "inventory/icon_scale_small"],
  ["dense", "bond_fill/icon_scale_dense"],
  ["large", "bond_fill/icon_scale_large"],
];

export function detectScaleHit(ctx: FlowContext): { scale: ListScale; hit: Hit | null } {
  let best: Hit | null = null;
  let scale: ListScale = "unknown";
  for (const [s, name] of SCALES) {
    const h = ctx.match(name, TH, ZOOM_ROI);
    if (h && (best === null || h.score < best.score)) {
      best = h;
      scale = s;
    }
  }
  return { scale, hit: best };
}

/// 确保选择列表为最密档（4x4）：只认 inventory/icon_scale_small 精确命中；其它已知档点按钮继续切换；
/// 三档都无法确认时 fail-closed 返回 false。
export function ensureFinestList(ctx: FlowContext): boolean {
  let unknown = 0;
  for (let i = 0; i < 6; i++) {
    if (ctx.cancelled()) return false;
    ctx.refresh();
    const d = detectScaleHit(ctx);
    if (d.scale === "finest") return true;
    if (d.scale !== "unknown" && d.hit) {
      unknown = 0;
      ctx.log("debug", "列表缩放按钮命中 " + d.scale + "，切换最大密度");
      ctx.tapHit(d.hit);
      ctx.sleep(900);
      continue;
    }
    unknown++;
    if (unknown >= 2) {
      ctx.log("warn", "列表图标缩放按钮三档模板均未命中，保持当前布局（fail-closed）");
      return false;
    }
    ctx.sleep(500);
  }
  ctx.refresh();
  return detectScaleHit(ctx).scale === "finest";
}

/// 确保列表为密排（4x4 最密或 3x3 中图标）：礼物盒/素材页等只需密排的场景使用。
export function ensureDenseList(ctx: FlowContext): boolean {
  let unknown = 0;
  for (let i = 0; i < 8; i++) {
    if (ctx.cancelled()) return false;
    ctx.refresh();
    const d = detectScaleHit(ctx);
    if (d.scale === "dense" || d.scale === "finest") return true;
    if (d.scale === "unknown") {
      unknown++;
      if (unknown >= 2) {
        ctx.log("warn", "列表图标大小按钮状态无法确认（密排/大图模板均未命中），按非密排继续");
        return false;
      }
      ctx.sleep(500);
      continue;
    }
    unknown = 0;
    if (d.hit) ctx.tapHit(d.hit);
    ctx.sleep(900);
  }
  ctx.refresh();
  const last = detectScaleHit(ctx).scale;
  return last === "dense" || last === "finest";
}
