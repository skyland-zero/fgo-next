//! 从者详情页 OCR 文本解析（2026-12-17）。
//!
//! 输入为详情页「能力」页签滚动过程中 PP-OCRv4 det+rec 收集的多行文本（阅读顺序），
//! 解析：
//!   - 3 个持有技能等级（skills[0..3]，0=未解放/未读出）
//!   - 5 个追加技能等级（append_skills[0..5]，0=未解放/未读出）
//!   - 宝具等级（np_level 1..5，0=未读出）
//! 文本行来自 Ocr.area（det 分行 + rec），含重叠帧重复行，解析按状态机容错。

const std = @import("std");

pub const Extracted = struct {
    skills: [3]i64 = .{ 0, 0, 0 },
    append_skills: [5]i64 = .{ 0, 0, 0, 0, 0 },
    /// 持有技能槽是否读到「开放条件：灵基再临突破第N阶段」（未解放时输出 null 合法）。
    skills_locked: [3]bool = .{ false, false, false },
    np_level: i64 = 0,
};

fn contains(hay: []const u8, needle: []const u8) bool {
    return std.mem.indexOf(u8, hay, needle) != null;
}

/// 去掉空白（ASCII 空白与 UTF-8 全角空格）。
fn stripSpacesAlloc(alloc: std.mem.Allocator, s: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == ' ' or s[i] == '\t' or s[i] == '\r' or s[i] == '\n') {
            i += 1;
            continue;
        }
        if (i + 2 < s.len and s[i] == 0xE3 and s[i + 1] == 0x80 and s[i + 2] == 0x80) {
            i += 3;
            continue;
        }
        try out.append(alloc, s[i]);
        i += 1;
    }
    return out.toOwnedSlice(alloc);
}

/// 关键词（如「等级」）之后 0..2 个分隔字符内的整数（最多 3 位）。
fn numberAfter(ns: []const u8, keyword: []const u8) ?i64 {
    const p = std.mem.indexOf(u8, ns, keyword) orelse return null;
    var i = p + keyword.len;
    const limit = @min(ns.len, i + 3);
    while (i < limit and (ns[i] < '0' or ns[i] > '9')) : (i += 1) {}
    if (i >= ns.len or ns[i] < '0' or ns[i] > '9') return null;
    var v: i64 = 0;
    var digits: usize = 0;
    while (i < ns.len and ns[i] >= '0' and ns[i] <= '9' and digits < 3) : (i += 1) {
        v = v * 10 + @as(i64, ns[i] - '0');
        digits += 1;
    }
    return v;
}

/// 行首「技能N」标签（N=1..5）。
fn parseSlotLabel(ns: []const u8) ?usize {
    if (!std.mem.startsWith(u8, ns, "技能")) return null;
    const rest = ns[6..];
    if (rest.len == 0) return null;
    if (rest[0] >= '1' and rest[0] <= '5') {
        if (rest.len >= 2 and rest[1] >= '0' and rest[1] <= '9') return null;
        return @intCast(rest[0] - '0');
    }
    return null;
}

/// 在文本中查找「N/5」（宝具等级），N=1..5。
fn parseNpFraction(s: []const u8) ?i64 {
    var i: usize = 0;
    while (i + 2 < s.len) : (i += 1) {
        if (s[i] >= '1' and s[i] <= '5' and s[i + 1] == '/' and s[i + 2] == '5') {
            if (i > 0 and s[i - 1] >= '0' and s[i - 1] <= '9') continue;
            if (i + 3 < s.len and s[i + 3] >= '0' and s[i + 3] <= '9') continue;
            return @intCast(s[i] - '0');
        }
    }
    return null;
}

fn hasBracket(s: []const u8) bool {
    return std.mem.indexOf(u8, s, "[") != null or std.mem.indexOf(u8, s, "]") != null or
        std.mem.indexOf(u8, s, "【") != null or std.mem.indexOf(u8, s, "】") != null;
}

/// 3 位数等级 OCR 偶尔丢掉前导 1（实测 120/120 读成 20/120、108/108 读成 08/108；
/// 等级上限 100+ 只能由 100 级继续圣杯转临得到，因此 level+100<=cap 时可还原）。
pub fn normalizeLevel(level: i64, cap: i64) i64 {
    if (cap >= 100 and level < 100 and level + 100 <= cap) return level + 100;
    return level;
}

const Section = enum { none, active, class_skill, append, other };

pub fn extractLines(alloc: std.mem.Allocator, lines: []const []const u8) Extracted {
    var out = Extracted{};
    var state: Section = .none;
    var cur_slot: usize = 0;
    var i: usize = 0;
    while (i < lines.len) : (i += 1) {
        if (lines[i].len == 0) continue;
        const ns = stripSpacesAlloc(alloc, lines[i]) catch continue;
        defer alloc.free(ns);
        if (ns.len == 0) continue;

        // 页面区块切换（先判区块，再判槽位/等级）。
        if (contains(ns, "持有技能") or (contains(ns, "有技能") and !contains(ns, "强化") and !contains(ns, "发动"))) {
            state = .active;
            cur_slot = 0;
            continue;
        }
        if (contains(ns, "职阶技能") or contains(ns, "阶技能")) {
            if (!contains(ns, "强化") and !contains(ns, "解放")) {
                state = .class_skill;
                cur_slot = 0;
                continue;
            }
        }
        if (contains(ns, "追加技能") or contains(ns, "加技能")) {
            if (!contains(ns, "强化") and !contains(ns, "前往") and !contains(ns, "解放") and
                !contains(ns, "开放条件") and ns.len <= 12)
            {
                state = .append;
                cur_slot = 0;
                continue;
            }
        }
        if (std.mem.eql(u8, ns, "宝具") or std.mem.eql(u8, ns, "具") or std.mem.eql(u8, ns, "宝贝")) {
            state = .other;
            cur_slot = 0;
            continue;
        }

        // 未解放技能的「开放条件」：持有技能是「灵基再临突破第N阶段」，追加技能是
        // 「请前往追加技能强化…」。追加技能开放条件也可在「加技能」标题被 OCR 漏掉时切入该段；
        // 持有技能未解放则只标记对应槽位锁定（保留当前 state，避免把后续职阶/追加区并错）。
        if (contains(ns, "前往追加技能强化") or contains(ns, "进行追加技能的解放")) {
            if (state != .other) {
                state = .append;
                cur_slot = 0;
            }
            continue;
        }
        if (contains(ns, "开放条件")) {
            const own_lock = contains(ns, "灵基再临") or contains(ns, "再临突破") or contains(ns, "突破第");
            var next_is_own_lock = own_lock;
            var next_is_append = false;
            if (!own_lock) {
                var k = i + 1;
                var looked: usize = 0;
                while (k < lines.len and looked < 2) : ({
                    k += 1;
                    looked += 1;
                }) {
                    const nsx = stripSpacesAlloc(alloc, lines[k]) catch continue;
                    defer alloc.free(nsx);
                    if (nsx.len == 0) continue;
                    if (contains(nsx, "灵基再临") or contains(nsx, "再临突破") or contains(nsx, "突破第")) {
                        next_is_own_lock = true;
                        break;
                    }
                    if (contains(nsx, "追加技能强化") or contains(nsx, "追加技能的解放") or contains(nsx, "解放")) {
                        next_is_append = true;
                        break;
                    }
                }
            }
            if (next_is_own_lock or state == .active) {
                if (state == .active and cur_slot >= 1 and cur_slot <= 3) {
                    out.skills_locked[cur_slot - 1] = true;
                }
                continue;
            }
            if (state != .other and next_is_append) {
                state = .append;
                cur_slot = 0;
            }
            continue;
        }

        if (state != .active and state != .append) continue;

        // 槽位标签：技能N / 被拆成「技能」+ 下一行单个数字。
        var slot: usize = 0;
        var consumed_next = false;
        if (parseSlotLabel(ns)) |s| {
            slot = s;
        } else if (std.mem.eql(u8, ns, "技能") or std.mem.eql(u8, ns, "技")) {
            if (i + 1 < lines.len) {
                const ns2 = stripSpacesAlloc(alloc, lines[i + 1]) catch "";
                defer alloc.free(ns2);
                if (ns2.len == 1 and ns2[0] >= '1' and ns2[0] <= '5') {
                    slot = @intCast(ns2[0] - '0');
                    consumed_next = true;
                }
            }
        }
        if (slot != 0) {
            // 持有技能只有 1..3；若小节标题被 OCR 漏掉，4/5 槽位属于后续区块（职阶/追加技能）。
            if (state == .active and slot > 3) state = .append;
            if (state == .active and slot <= 3) {
                cur_slot = slot;
            } else if (state == .append and slot <= 5) {
                cur_slot = slot;
            } else {
                cur_slot = 0;
            }
            // det 偶发把左侧「技能N」标签与右侧标题合成一行（如「技能1空前绝后EX等级10」）：
            // 标签后的剩余文本里若含「等级N」直接记入该槽。
            if (cur_slot != 0 and ns.len > 6) {
                if (numberAfter(ns[6..], "等级")) |lv| {
                    if (lv >= 1 and lv <= 10) {
                        if (state == .active and cur_slot <= 3) {
                            if (out.skills[cur_slot - 1] == 0) out.skills[cur_slot - 1] = lv;
                        } else if (state == .append and cur_slot <= 5) {
                            if (out.append_skills[cur_slot - 1] == 0) out.append_skills[cur_slot - 1] = lv;
                        }
                    }
                }
            }
            if (consumed_next) i += 1;
            continue;
        }
        if (cur_slot == 0) continue;

        // 技能标题行形如「领袖气质B等级5」：不含括号，取标签后首个「等级N」。
        // 注意不可用 std.mem.indexOfAny(u8, ns, "[]【】")：多字节中文按字节集合会误命中
        // 常见字符里的 0x80 字节，导致大量技能标题行被跳过。
        if (hasBracket(ns)) continue;
        if (numberAfter(ns, "等级")) |lv| {
            if (lv < 1 or lv > 10) continue;
            if (state == .active and cur_slot <= 3) {
                if (out.skills[cur_slot - 1] == 0) out.skills[cur_slot - 1] = lv;
            } else if (state == .append and cur_slot <= 5) {
                if (out.append_skills[cur_slot - 1] == 0) out.append_skills[cur_slot - 1] = lv;
            }
        }
    }

    // 宝具等级：det 常把标签与值分成两行（"宝具等级" 后紧跟 "3/5"）。
    i = 0;
    while (i < lines.len) : (i += 1) {
        if (lines[i].len == 0) continue;
        const ns = stripSpacesAlloc(alloc, lines[i]) catch continue;
        defer alloc.free(ns);
        const p = std.mem.indexOf(u8, ns, "宝具等级") orelse continue;
        if (parseNpFraction(ns[p + "宝具等级".len ..])) |v| {
            out.np_level = v;
            break;
        }
        var j = i + 1;
        while (j < lines.len and j <= i + 3) : (j += 1) {
            const ns2 = stripSpacesAlloc(alloc, lines[j]) catch continue;
            defer alloc.free(ns2);
            if (ns2.len == 0) continue;
            if (parseNpFraction(ns2)) |v| {
                out.np_level = v;
                break;
            }
        }
        if (out.np_level != 0) break;
    }
    // 兜底：OCR 可能把「宝具等级」标签误读（实测「玉具寺级」），或标签行被漏检；
    // 在「能量条 / 最大值100%」之前的有限窗口内找独立的 N/5。
    if (out.np_level == 0) {
        i = 0;
        while (i < lines.len) : (i += 1) {
            if (lines[i].len == 0) continue;
            const ns = stripSpacesAlloc(alloc, lines[i]) catch continue;
            defer alloc.free(ns);
            if (!contains(ns, "能量条") and !contains(ns, "最大值100") and !contains(ns, "最大值10")) continue;
            var back: usize = 1;
            while (back <= 16 and back <= i) : (back += 1) {
                const ns2 = stripSpacesAlloc(alloc, lines[i - back]) catch continue;
                defer alloc.free(ns2);
                if (parseNpFraction(ns2)) |v| {
                    out.np_level = v;
                    break;
                }
            }
            if (out.np_level != 0) break;
        }
    }
    return out;
}

/// 文本中首个「数字/数字」分数（用于等级、羁绊等单行 ROI OCR）。
pub fn firstFraction(text: []const u8) ?[2]i64 {
    var i: usize = 0;
    while (i < text.len) {
        if (text[i] < '0' or text[i] > '9') {
            i += 1;
            continue;
        }
        var a: i64 = 0;
        var da: usize = 0;
        var j = i;
        while (j < text.len and text[j] >= '0' and text[j] <= '9' and da < 4) : (j += 1) {
            a = a * 10 + @as(i64, text[j] - '0');
            da += 1;
        }
        var k = j;
        while (k < text.len and (text[k] == ' ' or text[k] == '\t')) : (k += 1) {}
        if (k < text.len and text[k] == '/') {
            k += 1;
            while (k < text.len and (text[k] == ' ' or text[k] == '\t')) : (k += 1) {}
            var b: i64 = 0;
            var db: usize = 0;
            while (k < text.len and text[k] >= '0' and text[k] <= '9' and db < 4) : (k += 1) {
                b = b * 10 + @as(i64, text[k] - '0');
                db += 1;
            }
            if (da > 0 and db > 0) return .{ a, b };
        }
        i = j;
    }
    return null;
}

/// 从详情页 OCR 行中兜底找等级分数（上限属于合法等级档 20..120）。
/// 允许 level=0：OCR 丢前导 1 时 100/100 会读成 00/100，随后由 normalizeLevel 还原。
pub fn fallbackLevel(alloc: std.mem.Allocator, lines: []const []const u8) ?[2]i64 {
    for (lines) |raw| {
        const ns = stripSpacesAlloc(alloc, raw) catch continue;
        defer alloc.free(ns);
        const f = firstFraction(ns) orelse continue;
        if (f[0] < 0 or f[0] > f[1] or f[1] > 120) continue;
        const cap_ok = f[1] == 20 or f[1] == 25 or f[1] == 30 or f[1] == 35 or f[1] == 40 or
            f[1] == 50 or f[1] == 60 or f[1] == 70 or f[1] == 80 or f[1] == 90 or
            (f[1] >= 100 and f[1] <= 120 and @mod(f[1], 2) == 0);
        if (!cap_ok) continue;
        if (f[0] == 0 and f[1] < 100) continue;
        return f;
    }
    return null;
}
