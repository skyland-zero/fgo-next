// 背包盘点计数（纯逻辑，无模板/OCR/native 依赖）：逐格实例跨帧去重与副本计数。
// 页面扫描能力每页返回当前可见格子的全部命中（含同 id 副本）；翻页后同一实例会
// 在新帧以更靠上的屏幕坐标重复出现。本模块用相邻帧同 (id,col) 命中的纵移中位数
// 估计滚动量，累积成全局坐标后以行距半距分桶生成实例键，避免重叠区重复计数。

export interface PageHitInfo {
  id: string;
  name?: string;
  className?: string;
  rarity?: number;
  collectionNo?: number;
  score?: number;
  template?: string;
  cx: number;
  cy: number;
  col: number;
  row: number;
  hitId?: number;
}

export const ROW_PITCH_PX = 149;

/** 双帧稳定交集：同 id+col 且中心漂移 <=delta 视为同格两次确认（沿用 Zig stableHits 口径）。 */
export function stableIntersect(a: readonly PageHitInfo[], b: readonly PageHitInfo[], delta = 6): PageHitInfo[] {
  const out: PageHitInfo[] = [];
  for (const ha of a) {
    for (const hb of b) {
      if (ha.id === hb.id && ha.col === hb.col && Math.abs(ha.cx - hb.cx) <= delta && Math.abs(ha.cy - hb.cy) <= delta) {
        out.push(ha);
        break;
      }
    }
  }
  return out;
}

export class InstanceCounter {
  private seen = new Map<string, PageHitInfo>();
  private prev: PageHitInfo[] | null = null;
  private cumScroll = 0;
  readonly id: string;
  /** 行距桶宽：从者/种火/芙芙 149，礼装 142（实测图带顶边距），混用会逐行漂移撞桶。 */
  readonly pitchPx: number;

  constructor(idKey: string, pitchPx: number = ROW_PITCH_PX) {
    this.id = idKey;
    this.pitchPx = pitchPx;
  }

  private estimateShift(prev: readonly PageHitInfo[], cur: readonly PageHitInfo[], prevOrigins: readonly number[], curOrigins: readonly number[]): number {
    // 静止守卫：当前帧命中与上一帧同 id 同列同位置大面积重合 = 列表没动（到底空滑）。
    // 同图卡在静止时会配出 ±pitch*k 假位移，逐帧虚增滚动量重复计数（实测赤爪区原地 +7/页）。
    if (cur.length > 0) {
      let stillMatches = 0;
      for (const c of cur) {
        for (const p of prev) {
          if (p.id === c.id && p.col === c.col && Math.abs(p.cy - c.cy) <= 6) {
            stillMatches++;
            break;
          }
        }
      }
      if (stillMatches >= 0.8 * cur.length) return 0;
    }
    const dys: number[] = [];
    for (const c of cur) {
      for (const p of prev) {
        if (c.id !== p.id || c.col !== p.col) continue;
        const dy = c.cy - p.cy;
        if (dy < -20 && dy > -900) dys.push(dy);
      }
    }
    if (dys.length > 0) {
      // 同 id 同列在相邻行间也会配对出 ±pitch*k 的假位移：按折算行数分组。
      // 同图卡（种火/经验卡）假配对各档配对数只差边界一行，且重复检测会放大配对总数，
      // 绝对罚分压不住；改为相对选取：配对数 >=45% 最高档的组中取行数最接近标称
      // 滑动 2 行者（同距取配对多者），组内中位为位移。
      const groups = new Map<number, number[]>();
      for (const dy of dys) {
        const rows = Math.round(-dy / this.pitchPx);
        const arr = groups.get(rows);
        if (arr) arr.push(dy);
        else groups.set(rows, [dy]);
      }
      let maxCount = 0;
      for (const arr of groups.values()) maxCount = Math.max(maxCount, arr.length);
      let bestRows = 2;
      let bestDist = Infinity;
      let bestCount = -1;
      for (const [rows, arr] of groups) {
        if (arr.length < 0.45 * maxCount) continue;
        const dist = Math.abs(rows - 2);
        if (dist < bestDist || (dist === bestDist && arr.length > bestCount)) {
          bestDist = dist;
          bestCount = arr.length;
          bestRows = rows;
        }
      }
      const arr = (groups.get(bestRows) ?? dys).slice().sort((x, y) => x - y);
      return arr[Math.floor(arr.length / 2)];
    }
    // 无重叠候选：相位未变=列表没动（到底空滑时 prevOrigins 与 curOrigins 全等，位移记 0，
    // 否则虚假累积滚动会把同一实例拆成新键重复计数）；相位变了则按约 1~2 行估算。
    if (prevOrigins.length > 0 && curOrigins.length > 0) {
      if (prevOrigins[0] === curOrigins[0]) return 0;
      const dPhase = (((prevOrigins[0] - curOrigins[0]) % this.pitchPx) + this.pitchPx) % this.pitchPx;
      return -(this.pitchPx + dPhase);
    }
    return -this.pitchPx * 2;
  }

  /** 加入一帧（应为双帧稳定后的实例集）；返回本次新增实例数。origins 为 native 返回的行原点。 */
  /** 相邻帧同 id+同列且纵向漂移 <=12px 视为同一屏（触底回弹/微小抖动，绝不能按相位回落估算整行位移）。 */
  private isSamePage(prev: readonly PageHitInfo[], cur: readonly PageHitInfo[]): boolean {
    if (cur.length === 0) return false;
    let matches = 0;
    for (const c of cur) {
      for (const p of prev) {
        if (p.id === c.id && p.col === c.col && Math.abs(p.cy - c.cy) <= 12) {
          matches++;
          break;
        }
      }
    }
    return matches >= 0.8 * cur.length;
  }

  addFrame(hits: readonly PageHitInfo[], origins: readonly number[] = []): number {
    if (this.prev !== null && this.prev.length > 0 && hits.length > 0) {
      if (this.isSamePage(this.prev, hits)) return 0;
      const dy = this.estimateShift(this.prev, hits, this.prevOrigins, origins);
      this.cumScroll += -dy;
    }
    this.prevOrigins = origins.slice();
    let added = 0;
    for (const h of hits) {
      const globalY = h.cy + this.cumScroll;
      const key = h.id + "|" + h.col + "|" + Math.round(globalY / this.pitchPx);
      if (!this.seen.has(key)) {
        this.seen.set(key, { ...h });
        added++;
      }
    }
    this.prev = hits.slice();
    return added;
  }

  get total(): number {
    return this.seen.size;
  }

  /** 累积滚动量（诊断用）。 */
  get scrollY(): number {
    return this.cumScroll;
  }

  /** 每 id 副本数（按图鉴号排序输出的列表由调用方拼装）。 */
  countsById(): Map<string, number> {
    const m = new Map<string, number>();
    for (const h of this.seen.values()) m.set(h.id, (m.get(h.id) ?? 0) + 1);
    return m;
  }

  /** 每 id 首见实例信息（名称/星级等），供汇总输出取元数据。 */
  firstHitById(): Map<string, PageHitInfo> {
    const m = new Map<string, PageHitInfo>();
    for (const h of this.seen.values()) {
      if (!m.has(h.id)) m.set(h.id, h);
    }
    return m;
  }

  reset(): void {
    this.seen.clear();
    this.prev = null;
    this.cumScroll = 0;
    this.prevOrigins = [];
  }
}

/** 道具角标数字解析：取第一个整数（千分位逗号容忍），无数字返回 null。 */
export function parseCountText(text: string): number | null {
  const m = text.replace(/,/g, "").match(/\d+/);
  if (!m) return null;
  const n = parseInt(m[0], 10);
  return isFinite(n) ? n : null;
}

/** 「等级顺序降序」排序检查文本（与 Zig roster-scan 同口径：两个 ROI 分别含关键词）。 */
export function isLevelDescSort(t1: string, t2: string): boolean {
  return t1.indexOf("等级顺序") >= 0 && t2.indexOf("降序") >= 0;
}
