// 背包盘点计数（纯逻辑，无模板/OCR/native 依赖）：逐格实例跨帧去重与副本计数。
// 页面扫描能力每页返回当前可见格子的全部命中（含同 id 副本）；翻页后同一实例会
// 在新帧以更靠上的屏幕坐标重复出现。本模块用相邻帧同 (id,col) 命中的纵移中位数
// 估计滚动量，累积成全局坐标后按同 id+列最近实例（<0.4 行距）去重，避免重叠区与
// 分桶边界抖动导致的重复计数。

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
  /** 列表直读数值（fgo.collection-page-scan labels 模式）：角标解析是否成功与对应字段。 */
  labelOk?: boolean;
  level?: number;
  levelCap?: number;
  bondLevel?: number;
  npLevel?: number;
  labelRaw?: string;
  /**
   * 概念礼装盘点扩展状态（其他列表扫描不使用）：
   * locked/equipped/mlb 只在 *Known=true 时有效；同一实例跨帧合并时若两帧状态矛盾置 statusConflict。
   */
  locked?: boolean;
  lockedKnown?: boolean;
  equipped?: boolean;
  equippedKnown?: boolean;
  mlb?: boolean;
  mlbKnown?: boolean;
  statusConflict?: boolean;
  /** true = 该卡未命中 EquipFaces 图鉴，只能按卡面指纹分组。 */
  unknownArt?: boolean;
  fingerprint?: string;
  /** 卡在当前帧的可见行序号（0=最上一行）；用于 originAnchor 计数时推算跨页行位移。 */
  rowHint?: number;
  /** 去重累计的绝对行位置（像素，新增时写入；排障用）。 */
  globalY?: number;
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
  private byCell = new Map<string, Array<{ key: string; globalY: number }>>();
  private nextSeq = 0;
  private prev: PageHitInfo[] | null = null;
  private prevOrigins: number[] = [];
  private cumScroll = 0;
  private addedThisFrame: PageHitInfo[] = [];
  readonly id: string;
  /** 行距桶宽：从者/种火/芙芙 149，礼装 142（实测图带顶边距），混用会逐行漂移撞桶。 */
  readonly pitchPx: number;
  /** true 时用 native 行原点做跨页位移配准（礼装盘点多行同图、ID 大量重复时更稳）。 */
  readonly originAnchor: boolean;

  constructor(idKey: string, pitchPx: number = ROW_PITCH_PX, originAnchor = false) {
    this.id = idKey;
    this.pitchPx = pitchPx;
    this.originAnchor = originAnchor;
  }

  /// 用相邻帧的行原点集合做一维配准：查找平移 s 使 cur ≈ prev + s 的匹配数最大。
  /// 命中 >=2 行时返回 s（内容下滚为负），否则 null 回退到 ID 配对估计。
  private originShift(prev: readonly number[], cur: readonly number[]): number | null {
    if (prev.length < 2 || cur.length < 2) return null;
    let bestScore = 0;
    let bestErr = 1e9;
    let bestS: number | null = null;
    const minS = -this.pitchPx * 4;
    const maxS = Math.round(this.pitchPx / 2);
    for (let s = minS; s <= maxS; s++) {
      let matches = 0;
      let err = 0;
      for (const c of cur) {
        let nearest = 1e9;
        for (const p of prev) {
          const d = Math.abs(p + s - c);
          if (d < nearest) nearest = d;
        }
        if (nearest <= 4) {
          matches++;
          err += nearest;
        }
      }
      if (matches >= 2 && (matches > bestScore || (matches === bestScore && err < bestErr))) {
        bestScore = matches;
        bestErr = err;
        bestS = s;
      }
    }
    return bestS;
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
      const anchored = this.originAnchor ? this.originShift(this.prevOrigins, origins) : null;
      const dy = anchored !== null ? anchored : this.estimateShift(this.prev, hits, this.prevOrigins, origins);
      this.cumScroll += -dy;
    }
    this.prevOrigins = origins.slice();
    let added = 0;
    const addedHits: PageHitInfo[] = [];
    // 半行距：吸收跨页星级行相位/滚动估计的 ±10px 抖动，又不会碰到相邻物理行（整行距）。
    const tolerance = this.pitchPx * 0.5;
    for (const h of hits) {
      const globalY = h.cy + this.cumScroll;
      // 同一物理格跨页可能一次命中图鉴、一次未命中（低星/闪光/裁切），按 id 去重会把
      // 同一张卡拆成「已知 + 未收录」两份；统一按「列 + 全局行位置」去重。
      const base = "col" + h.col;
      const list = this.byCell.get(base) ?? [];
      let matchedKey: string | null = null;
      for (const e of list) {
        if (Math.abs(e.globalY - globalY) < tolerance) {
          matchedKey = e.key;
          break;
        }
      }
      if (matchedKey === null) {
        const key = base + "|" + this.nextSeq++;
        list.push({ key, globalY });
        this.byCell.set(base, list);
        const copy = { ...h, globalY };
        this.seen.set(key, copy);
        addedHits.push(copy);
        added++;
      } else {
        // 概念礼装边行首次出现时可能仍在裁切区（状态未知）：同一实例第二次以完整状态
        // 出现时补全 locked/equipped/mlb；两帧都已知但矛盾则打 statusConflict（外层 fail-closed 报告）。
        const old = this.seen.get(matchedKey);
        if (old) {
          // 同一物理格的身份升级：任意一页 native 命中都应覆盖未收录分组。
          if (old.unknownArt && !h.unknownArt) {
            old.id = h.id;
            old.name = h.name || old.name;
            old.rarity = h.rarity || old.rarity;
            old.collectionNo = h.collectionNo ?? old.collectionNo;
            old.template = h.template || old.template;
            old.score = Math.max(old.score ?? 0, h.score ?? 0);
            old.unknownArt = false;
            old.fingerprint = "";
          } else if (!old.unknownArt && !h.unknownArt && old.id !== h.id) {
            // 同一格两页命中不同图鉴 ID：识别冲突，保留首个并标记。
            old.statusConflict = true;
          } else if (!old.name && h.name) {
            old.name = h.name;
          }
          const mergeBool = (knownField: "lockedKnown" | "equippedKnown" | "mlbKnown", valueField: "locked" | "equipped" | "mlb"): void => {
            if (!h[knownField]) return;
            if (!old[knownField]) {
              old[knownField] = true;
              old[valueField] = h[valueField];
            } else if (old[valueField] !== h[valueField]) {
              old.statusConflict = true;
            }
          };
          mergeBool("lockedKnown", "locked");
          mergeBool("equippedKnown", "equipped");
          mergeBool("mlbKnown", "mlb");
          if ((!old.rarity || old.rarity <= 0) && h.rarity) old.rarity = h.rarity;
          if (!old.collectionNo && h.collectionNo) old.collectionNo = h.collectionNo;
          if ((old.score ?? 0) < (h.score ?? 0)) old.score = h.score;
        }
      }
    }
    this.prev = hits.slice();
    this.addedThisFrame = addedHits;
    return added;
  }

  /** 本帧新增的实例（addFrame 后读取）：未收录礼装只读详情识别只对这些新物理格执行。 */
  get lastAdded(): PageHitInfo[] {
    return this.addedThisFrame;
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

  /** 全部去重后的实例（含概念礼装状态扩展字段）；调用方按需聚合，不修改内部表。 */
  allEntries(): PageHitInfo[] {
    return Array.from(this.seen.values(), (h) => ({ ...h }));
  }

  reset(): void {
    this.seen.clear();
    this.byCell.clear();
    this.nextSeq = 0;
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
