import type { OcrLine } from "../../types/fgo";

// 从者详情页 OCR 文本解析（自 games/fgo/core/servant_detail.zig 移植，逻辑逐字对齐）。
// 输入为详情页「能力」页签滚动收集的多行文本（阅读顺序），解析：
//   - 3 个持有技能等级（skills，0=未解放/未读出）
//   - 5 个追加技能等级（append_skills，0=未解放/未读出）
//   - 宝具等级（np_level 1..5，0=未读出）
//   - 持有技能槽未解放标记（skills_locked，开放条件：灵基再临突破）

export interface ServantDetailExtracted {
  skills: [number, number, number];
  append_skills: [number, number, number, number, number];
  skills_locked: [boolean, boolean, boolean];
  np_level: number;
}

export function emptyExtracted(): ServantDetailExtracted {
  return { skills: [0, 0, 0], append_skills: [0, 0, 0, 0, 0], skills_locked: [false, false, false], np_level: 0 };
}

function stripSpaces(s: string): string {
  return s.replace(/[\s\u3000]/g, "");
}

function contains(hay: string, needle: string): boolean {
  return hay.indexOf(needle) >= 0;
}

/// 关键词之后 0..2 个分隔字符内的整数（最多 3 位）。
function numberAfter(ns: string, keyword: string): number | null {
  const p = ns.indexOf(keyword);
  if (p < 0) return null;
  let i = p + keyword.length;
  const limit = Math.min(ns.length, i + 3);
  while (i < limit && (ns[i] < "0" || ns[i] > "9")) i++;
  if (i >= ns.length || ns[i] < "0" || ns[i] > "9") return null;
  let v = 0;
  let digits = 0;
  while (i < ns.length && ns[i] >= "0" && ns[i] <= "9" && digits < 3) {
    v = v * 10 + (ns.charCodeAt(i) - 48);
    i++;
    digits++;
  }
  return v;
}

/// 行首「技能N」标签（N=1..5）。
function parseSlotLabel(ns: string): number {
  if (!ns.startsWith("技能")) return 0;
  const rest = ns.slice(2);
  if (rest.length === 0) return 0;
  const c = rest[0];
  if (c < "1" || c > "5") return 0;
  if (rest.length >= 2 && rest[1] >= "0" && rest[1] <= "9") return 0;
  return c.charCodeAt(0) - 48;
}

/// 在文本中查找「N/5」（宝具等级），N=1..5。
function parseNpFraction(s: string): number {
  for (let i = 0; i + 2 < s.length; i++) {
    const c = s[i];
    if (c < "1" || c > "5" || s[i + 1] !== "/" || s[i + 2] !== "5") continue;
    if (i > 0 && s[i - 1] >= "0" && s[i - 1] <= "9") continue;
    if (i + 3 < s.length && s[i + 3] >= "0" && s[i + 3] <= "9") continue;
    return c.charCodeAt(0) - 48;
  }
  return 0;
}

function hasBracket(s: string): boolean {
  return s.indexOf("[") >= 0 || s.indexOf("]") >= 0 || s.indexOf("【") >= 0 || s.indexOf("】") >= 0;
}

/// 3 位数等级 OCR 偶尔丢掉前导 1（120/120 读成 20/120）：level+100<=cap 时还原。
export function normalizeLevel(level: number, cap: number): number {
  if (cap >= 100 && level < 100 && level + 100 <= cap) return level + 100;
  return level;
}

type Section = "none" | "active" | "class_skill" | "append" | "other";

export function extractLines(lines: readonly string[]): ServantDetailExtracted {
  const out = emptyExtracted();
  let state: Section = "none";
  let curSlot = 0;
  for (let i = 0; i < lines.length; i++) {
    if (lines[i].length === 0) continue;
    const ns = stripSpaces(lines[i]);
    if (ns.length === 0) continue;

    if (contains(ns, "持有技能") || (contains(ns, "有技能") && !contains(ns, "强化") && !contains(ns, "发动"))) {
      state = "active";
      curSlot = 0;
      continue;
    }
    if (contains(ns, "职阶技能") || contains(ns, "阶技能")) {
      if (!contains(ns, "强化") && !contains(ns, "解放")) {
        state = "class_skill";
        curSlot = 0;
        continue;
      }
    }
    if (contains(ns, "追加技能") || contains(ns, "加技能")) {
      if (!contains(ns, "强化") && !contains(ns, "前往") && !contains(ns, "解放") && !contains(ns, "开放条件") && ns.length <= 12) {
        state = "append";
        curSlot = 0;
        continue;
      }
    }
    if (ns === "宝具" || ns === "具" || ns === "宝贝") {
      state = "other";
      curSlot = 0;
      continue;
    }

    if (contains(ns, "前往追加技能强化") || contains(ns, "进行追加技能的解放")) {
      if (state !== "other") {
        state = "append";
        curSlot = 0;
      }
      continue;
    }
    if (contains(ns, "开放条件")) {
      const ownLock = contains(ns, "灵基再临") || contains(ns, "再临突破") || contains(ns, "突破第");
      let nextIsOwnLock = ownLock;
      let nextIsAppend = false;
      if (!ownLock) {
        let looked = 0;
        for (let k = i + 1; k < lines.length && looked < 2; k++) {
          const nsx = stripSpaces(lines[k]);
          if (nsx.length === 0) continue;
          looked++;
          if (contains(nsx, "灵基再临") || contains(nsx, "再临突破") || contains(nsx, "突破第")) {
            nextIsOwnLock = true;
            break;
          }
          if (contains(nsx, "追加技能强化") || contains(nsx, "追加技能的解放") || contains(nsx, "解放")) {
            nextIsAppend = true;
            break;
          }
        }
      }
      if (nextIsOwnLock || state === "active") {
        if (state === "active" && curSlot >= 1 && curSlot <= 3) out.skills_locked[curSlot - 1] = true;
        continue;
      }
      if (state !== "other" && nextIsAppend) {
        state = "append";
        curSlot = 0;
      }
      continue;
    }

    if (state !== "active" && state !== "append") continue;

    let slot = parseSlotLabel(ns);
    let consumedNext = false;
    if (slot === 0 && (ns === "技能" || ns === "技") && i + 1 < lines.length) {
      const ns2 = stripSpaces(lines[i + 1]);
      if (ns2.length === 1 && ns2[0] >= "1" && ns2[0] <= "5") {
        slot = ns2.charCodeAt(0) - 48;
        consumedNext = true;
      }
    }
    if (slot !== 0) {
      if (state === "active" && slot > 3) state = "append";
      if (state === "active" && slot <= 3) curSlot = slot;
      else if (state === "append" && slot <= 5) curSlot = slot;
      else curSlot = 0;
      if (curSlot !== 0 && ns.length > 2) {
        const lv = numberAfter(ns.slice(2), "等级");
        if (lv !== null && lv >= 1 && lv <= 10) {
          if (state === "active" && curSlot <= 3) {
            if (out.skills[curSlot - 1] === 0) out.skills[curSlot - 1] = lv;
          } else if (state === "append" && curSlot <= 5) {
            if (out.append_skills[curSlot - 1] === 0) out.append_skills[curSlot - 1] = lv;
          }
        }
      }
      if (consumedNext) i++;
      continue;
    }
    if (curSlot === 0) continue;
    if (hasBracket(ns)) continue;
    const lv = numberAfter(ns, "等级");
    if (lv === null || lv < 1 || lv > 10) continue;
    if (state === "active" && curSlot <= 3) {
      if (out.skills[curSlot - 1] === 0) out.skills[curSlot - 1] = lv;
    } else if (state === "append" && curSlot <= 5) {
      if (out.append_skills[curSlot - 1] === 0) out.append_skills[curSlot - 1] = lv;
    }
  }

  // 宝具等级：标签与值常被拆成两行（「宝具等级」后紧跟若干行内 N/5）。
  for (let i = 0; i < lines.length; i++) {
    if (lines[i].length === 0) continue;
    const ns = stripSpaces(lines[i]);
    const p = ns.indexOf("宝具等级");
    if (p < 0) continue;
    const v = parseNpFraction(ns.slice(p + 4));
    if (v !== 0) {
      out.np_level = v;
      break;
    }
    for (let j = i + 1; j < lines.length && j <= i + 3; j++) {
      const ns2 = stripSpaces(lines[j]);
      if (ns2.length === 0) continue;
      const v2 = parseNpFraction(ns2);
      if (v2 !== 0) {
        out.np_level = v2;
        break;
      }
    }
    if (out.np_level !== 0) break;
  }
  // 兜底：标签误读或漏检时在「能量条/最大值100%」之前 16 行内找独立 N/5。
  if (out.np_level === 0) {
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].length === 0) continue;
      const ns = stripSpaces(lines[i]);
      if (!contains(ns, "能量条") && !contains(ns, "最大值100") && !contains(ns, "最大值10")) continue;
      for (let back = 1; back <= 16 && back <= i; back++) {
        const v = parseNpFraction(stripSpaces(lines[i - back]));
        if (v !== 0) {
          out.np_level = v;
          break;
        }
      }
      if (out.np_level !== 0) break;
    }
  }
  return out;
}

/// 文本中首个「数字/数字」分数（等级、羁绊等单行 ROI OCR）。
export function firstFraction(text: string): [number, number] | null {
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (c < "0" || c > "9") continue;
    let a = 0;
    let da = 0;
    let j = i;
    while (j < text.length && text[j] >= "0" && text[j] <= "9" && da < 4) {
      a = a * 10 + (text.charCodeAt(j) - 48);
      j++;
      da++;
    }
    let k = j;
    while (k < text.length && (text[k] === " " || text[k] === "\t")) k++;
    if (k < text.length && text[k] === "/") {
      k++;
      while (k < text.length && (text[k] === " " || text[k] === "\t")) k++;
      let b = 0;
      let db = 0;
      while (k < text.length && text[k] >= "0" && text[k] <= "9" && db < 4) {
        b = b * 10 + (text.charCodeAt(k) - 48);
        k++;
        db++;
      }
      if (da > 0 && db > 0) return [a, b];
    }
    i = j - 1;
  }
  return null;
}

const LEVEL_CAPS: ReadonlySet<number> = new Set([20, 25, 30, 35, 40, 50, 60, 70, 80, 90]);

/// 从详情页 OCR 行中兜底找等级分数（上限须为合法等级档，允许 level=0 待 normalize 还原）。
export function fallbackLevel(lines: readonly string[]): [number, number] | null {
  for (const raw of lines) {
    const ns = stripSpaces(raw);
    const f = firstFraction(ns);
    if (!f) continue;
    if (f[0] < 0 || f[0] > f[1] || f[1] > 120) continue;
    const capOk = LEVEL_CAPS.has(f[1]) || (f[1] >= 100 && f[1] <= 120 && f[1] % 2 === 0);
    if (!capOk) continue;
    if (f[0] === 0 && f[1] < 100) continue;
    return f;
  }
  return null;
}

/// OCR 行对象转纯文本行（保序），供 extractLines 使用。
export function ocrLineTexts(lines: readonly OcrLine[]): string[] {
  return lines.map((l) => l.text);
}

/// 已解放的持有技能槽必须读出等级；未解放（开放条件：灵基再临突破）槽位为 0 合法。
export function skillsReadable(e: ServantDetailExtracted): boolean {
  for (let i = 0; i < 3; i++) {
    if (e.skills[i] <= 0 && !e.skills_locked[i]) return false;
  }
  return true;
}
