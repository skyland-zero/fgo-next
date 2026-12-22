-- FGO 每周/每日御主任务解析与最小 AP Free 本规划器（Lua 版，平移 flows/_shared/mission_planner.ts）。
-- 纯逻辑：不访问宿主；数据源 shared/data/mission_data.lua。
-- 条件匹配语义对齐 MaaFgo `agent/mission_solver/matcher.py` 与 Chaldea `MissionSolver`（AGPL-3.0）。
-- 注意：Lua 字符类按字节匹配；中文归一化用 UTF-8 码点处理，保留与 TS 正则一致的字符集合语义。

local data = require("shared.data.mission_data")

local M = {}

M.TRAIT_SERVANT = 1000
M.TRAIT_NOT_BASED_ON_SERVANT = 2666

-- ------------------------------------------------------------------ UTF-8 helpers

local function utf8_decode(s)
    local cps = {}
    local i = 1
    local n = #s
    while i <= n do
        local b = string.byte(s, i)
        if b < 0x80 then
            cps[#cps + 1] = b
            i = i + 1
        elseif b >= 0xC2 and b <= 0xDF and i + 1 <= n then
            local b2 = string.byte(s, i + 1)
            if b2 >= 0x80 and b2 <= 0xBF then
                cps[#cps + 1] = (b - 0xC0) * 0x40 + (b2 - 0x80)
                i = i + 2
            else
                cps[#cps + 1] = -b
                i = i + 1
            end
        elseif b >= 0xE0 and b <= 0xEF and i + 2 <= n then
            local b2, b3 = string.byte(s, i + 1, i + 2)
            if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then
                local cp = (b - 0xE0) * 0x1000 + (b2 - 0x80) * 0x40 + (b3 - 0x80)
                if cp >= 0x800 then
                    cps[#cps + 1] = cp
                    i = i + 3
                else
                    cps[#cps + 1] = -b
                    i = i + 1
                end
            else
                cps[#cps + 1] = -b
                i = i + 1
            end
        elseif b >= 0xF0 and b <= 0xF4 and i + 3 <= n then
            local b2, b3, b4 = string.byte(s, i + 1, i + 3)
            if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                local cp = (b - 0xF0) * 0x40000 + (b2 - 0x80) * 0x1000 + (b3 - 0x80) * 0x40 + (b4 - 0x80)
                if cp >= 0x10000 and cp <= 0x10FFFF then
                    cps[#cps + 1] = cp
                    i = i + 4
                else
                    cps[#cps + 1] = -b
                    i = i + 1
                end
            else
                cps[#cps + 1] = -b
                i = i + 1
            end
        else
            cps[#cps + 1] = -b
            i = i + 1
        end
    end
    return cps
end

local function utf8_encode(cps)
    local out = {}
    for i = 1, #cps do
        local cp = cps[i]
        if cp < 0 then
            out[#out + 1] = string.char(-cp)
        elseif cp < 0x80 then
            out[#out + 1] = string.char(cp)
        elseif cp < 0x800 then
            out[#out + 1] = string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
        elseif cp < 0x10000 then
            out[#out + 1] = string.char(
                0xE0 + math.floor(cp / 0x1000),
                0x80 + math.floor(cp / 0x40) % 0x40,
                0x80 + cp % 0x40
            )
        else
            out[#out + 1] = string.char(
                0xF0 + math.floor(cp / 0x40000),
                0x80 + math.floor(cp / 0x1000) % 0x40,
                0x80 + math.floor(cp / 0x40) % 0x40,
                0x80 + cp % 0x40
            )
        end
    end
    return table.concat(out)
end

-- ECMAScript \s 集合：WhiteSpace（含 Zs）与 LineTerminator。
local JS_WHITESPACE = {
    [0x09] = true, [0x0A] = true, [0x0B] = true, [0x0C] = true, [0x0D] = true, [0x20] = true,
    [0xA0] = true, [0x1680] = true,
    [0x2000] = true, [0x2001] = true, [0x2002] = true, [0x2003] = true, [0x2004] = true,
    [0x2005] = true, [0x2006] = true, [0x2007] = true, [0x2008] = true, [0x2009] = true,
    [0x200A] = true, [0x2028] = true, [0x2029] = true, [0x202F] = true, [0x205F] = true,
    [0x3000] = true, [0xFEFF] = true,
}

local function decode_literal(s)
    return utf8_decode(s)
end

local function single_cp(s)
    return utf8_decode(s)[1]
end

local CP_OPEN_BRACKET = single_cp("【")
local CP_CLOSE_BRACKET = single_cp("】")
local CP_KILL1 = single_cp("殺")
local CP_KILL2 = single_cp("杀")
local CP_DARK = single_cp("暗")
local CP_RIDE = single_cp("骑")
local CP_INDIVIDUAL = single_cp("个")

local PREFIX_KEYWORDS = {
    decode_literal("纪念"),
    decode_literal("活动"),
    decode_literal("前夕"),
    decode_literal("project"), -- JS /i 忽略 ASCII 大小写
    decode_literal("突破"),
    decode_literal("应援"),
    decode_literal("联动"),
    decode_literal("复刻"),
}

local PUNCT_SET = {}
for _, cp in ipairs(decode_literal([==[【】『』「」《》〈〉"'“”‘’·、，。！？!?,.:：；;-—]==])) do
    PUNCT_SET[cp] = true
end

local OPEN_PAREN_SET = {}
for _, cp in ipairs(decode_literal("（(")) do
    OPEN_PAREN_SET[cp] = true
end

local CLOSE_PAREN_SET = {}
for _, cp in ipairs(decode_literal("）)")) do
    CLOSE_PAREN_SET[cp] = true
end

local SLASH_LIKE_SET = {}
for _, cp in ipairs(decode_literal("／｜|")) do
    SLASH_LIKE_SET[cp] = true
end
local CP_SLASH = string.byte("/")

local function ascii_lower_cp(cp)
    if cp >= 0x41 and cp <= 0x5A then return cp + 32 end
    return cp
end

local function cps_slice_contains(hay, first, last, needle)
    local nlen = #needle
    if nlen == 0 or last - first + 1 < nlen then return false end
    for i = first, last - nlen + 1 do
        local ok = true
        for k = 1, nlen do
            if ascii_lower_cp(hay[i + k - 1]) ~= needle[k] then
                ok = false
                break
            end
        end
        if ok then return true end
    end
    return false
end

local function strip_prefix_banner(cps)
    local n = #cps
    if n == 0 then return cps end
    local start = 1
    while start <= n and JS_WHITESPACE[cps[start]] do
        start = start + 1
    end
    if start > n or cps[start] ~= CP_OPEN_BRACKET then return cps end
    local close_idx = nil
    for j = start + 1, n do
        if cps[j] == CP_CLOSE_BRACKET then
            close_idx = j
            break
        end
    end
    if not close_idx then return cps end
    local matched = false
    for _, kw in ipairs(PREFIX_KEYWORDS) do
        if cps_slice_contains(cps, start + 1, close_idx - 1, kw) then
            matched = true
            break
        end
    end
    if not matched then return cps end
    local out = {}
    for i = close_idx + 1, n do
        out[#out + 1] = cps[i]
    end
    return out
end

local function strip_parentheses(cps)
    local out = {}
    local i = 1
    local n = #cps
    while i <= n do
        local cp = cps[i]
        if OPEN_PAREN_SET[cp] then
            local j = i + 1
            while j <= n and not CLOSE_PAREN_SET[cps[j]] do
                j = j + 1
            end
            if j <= n then
                i = j + 1
            else
                out[#out + 1] = cp
                i = i + 1
            end
        else
            out[#out + 1] = cp
            i = i + 1
        end
    end
    return out
end

-- ------------------------------------------------------------------ text normalization

--- 归一化任务文本用于匹配 MISSION_PATTERNS（保留【善】等属性词，兼容 OCR 混用 【/「/』）。
function M.normalize_mission_text(raw)
    local s = tostring(raw or "")
    -- JS: /\[[0-9A-Fa-f]{6}\]/g 与 /\[-\]/g（ASCII 字节模式安全）
    s = string.gsub(s, "%[%x%x%x%x%x%x%]", "")
    s = string.gsub(s, "%[%-%]", "")

    local cps = utf8_decode(s)
    local no_ws = {}
    for _, cp in ipairs(cps) do
        if not JS_WHITESPACE[cp] then
            no_ws[#no_ws + 1] = cp
        end
    end
    cps = strip_prefix_banner(no_ws)
    cps = strip_parentheses(cps)
    local filtered = {}
    for _, cp in ipairs(cps) do
        if not PUNCT_SET[cp] then
            filtered[#filtered + 1] = cp
        end
    end
    for i = 1, #filtered do
        local cp = filtered[i]
        if cp == CP_KILL1 or cp == CP_KILL2 then
            filtered[i] = CP_DARK
        elseif cp == CP_RIDE then
            filtered[i] = CP_INDIVIDUAL
        end
    end
    s = utf8_encode(filtered)
    return (string.gsub(s, "%d+", "#"))
end

local function compact_mission_text(desc)
    local cps = utf8_decode(tostring(desc or ""))
    local out = {}
    for _, cp in ipairs(cps) do
        if not JS_WHITESPACE[cp] then
            if cp == CP_KILL1 or cp == CP_KILL2 then
                out[#out + 1] = CP_DARK
            else
                out[#out + 1] = cp
            end
        end
    end
    return utf8_encode(out)
end

--- 解析进度文本（如 "2/3"、"0 / 15"）。
-- 容错 OCR 丢斜杠场景（参考 FGO-py：奇数位中间字符视作误读，如 "1|2" -> 1/2）。
-- 解析不可靠时返回 nil，严禁把模糊文本猜成 0。
function M.parse_progress_text(raw)
    local cps = utf8_decode(tostring(raw or ""))
    local out = {}
    for _, cp in ipairs(cps) do
        if not JS_WHITESPACE[cp] then
            if SLASH_LIKE_SET[cp] then
                out[#out + 1] = CP_SLASH
            else
                out[#out + 1] = cp
            end
        end
    end
    local s = utf8_encode(out)

    local cs, ts = string.match(s, "(%d+)/(%d+)")
    if cs then
        local current = tonumber(cs)
        local target = tonumber(ts)
        if current and target and current == current and target == target
            and current ~= math.huge and current ~= -math.huge
            and target ~= math.huge and target ~= -math.huge
            and target > 0 and current <= target * 2 then
            return { current = math.min(current, target), target = target }
        end
        return nil
    end
    local digits = string.match(s, "^%d+$")
    if digits then
        local len = #digits
        if len >= 2 and len <= 4 then
            local half = math.floor(len / 2)
            local left = string.sub(digits, 1, half)
            local right = string.sub(digits, math.floor((len + 1) / 2) + 1)
            local current = tonumber(left)
            local target = tonumber(right)
            if current and target and current == current and target == target
                and current ~= math.huge and current ~= -math.huge
                and target ~= math.huge and target ~= -math.huge
                and target > 0 and current <= target then
                return { current = current, target = target }
            end
        end
    end
    return nil
end

-- ------------------------------------------------------------------ regex-like helpers

local function contains_plain(s, needle)
    return string.find(s, needle, 1, true) ~= nil
end

local function contains_any_plain(s, needles)
    for _, needle in ipairs(needles) do
        if contains_plain(s, needle) then return true end
    end
    return false
end

--- 等价于 /a.*b/（集合形式）：存在 first 中某项出现在 second 中某项之前。
local function has_ordered(s, first_list, second_list)
    for _, a in ipairs(first_list) do
        local i = string.find(s, a, 1, true)
        if i then
            local after = i + #a
            for _, b in ipairs(second_list) do
                if string.find(s, b, after, true) then return true end
            end
        end
    end
    return false
end

-- ------------------------------------------------------------------ pattern index

local PATTERN_INDEX = {}
local function build_pattern_index()
    local patterns = data.mission_patterns or {}
    for _, entry in ipairs(patterns) do
        -- 对 sampleDescription 重新运行统一归一化，保证与运行时完全同口径。
        local k = M.normalize_mission_text(entry[2])
        if PATTERN_INDEX[k] == nil then PATTERN_INDEX[k] = entry end
        if PATTERN_INDEX[entry[1]] == nil then PATTERN_INDEX[entry[1]] = entry end
    end
end
build_pattern_index()

-- ------------------------------------------------------------------ classification

--- 识别单条御主任务的类型与结构化条件。
function M.classify_mission(raw)
    local remaining
    if raw.completed then
        remaining = 0
    else
        remaining = math.max(0, (raw.target or 0) - (raw.current or 0))
    end
    if remaining <= 0 then
        return { raw = raw, remaining = 0, kind = "done" }
    end

    local compact = compact_mission_text(raw.desc)
    if has_ordered(compact, { "所有", "全部" }, { "任务", "御主任务" })
        and contains_any_plain(compact, { "完成", "通关" }) then
        return { raw = raw, remaining = remaining, kind = "meta" }
    end
    if contains_plain(compact, "友情点召唤") then
        return { raw = raw, remaining = remaining, kind = "fp_summon" }
    end
    if has_ordered(compact, { "强化" }, { "从者", "概念礼装", "礼装" })
        or has_ordered(compact, { "进行" }, { "强化" }) then
        return { raw = raw, remaining = remaining, kind = "enhance" }
    end
    if has_ordered(compact, { "编入", "编人" }, { "出击", "完成任意关卡" })
        or has_ordered(compact, { "队伍" }, { "出击" })
        or contains_plain(compact, "编成") then
        return { raw = raw, remaining = remaining, kind = "party_trait" }
    end
    if has_ordered(compact, { "通关" }, { "自由关卡", "任务", "关卡" })
        and not contains_any_plain(compact, { "场地", "拥有", "处于" }) then
        return { raw = raw, remaining = remaining, kind = "any_quest" }
    end
    if contains_any_plain(compact, { "获得战利品", "获得道具" }) then
        local pat = PATTERN_INDEX[M.normalize_mission_text(raw.desc)]
        return {
            raw = raw,
            remaining = remaining,
            kind = "drop_prob",
            pattern_desc = pat and pat[2] or nil,
            conds = pat and pat[3] or nil,
            probabilistic = true,
        }
    end
    local key = M.normalize_mission_text(raw.desc)
    local pat = PATTERN_INDEX[key]
    if pat then
        return {
            raw = raw,
            remaining = remaining,
            kind = "kill_or_quest",
            pattern_desc = pat[2],
            conds = pat[3],
        }
    end
    return { raw = raw, remaining = remaining, kind = "unknown" }
end

-- ------------------------------------------------------------------ contribution

local function has_any(hay, needles)
    for i = 1, #needles do
        local needle = needles[i]
        for j = 1, #hay do
            if hay[j] == needle then return true end
        end
    end
    return false
end

local function has_all(hay, needles)
    for i = 1, #needles do
        local needle = needles[i]
        local found = false
        for j = 1, #hay do
            if hay[j] == needle then
                found = true
                break
            end
        end
        if not found then return false end
    end
    return true
end

local function array_contains(arr, value)
    for i = 1, #arr do
        if arr[i] == value then return true end
    end
    return false
end

local function is_quest_cond(t)
    return t == "quest" or t == "questTrait"
end

local function match_quest_cond(cond, quest)
    if cond.t == "quest" then
        return array_contains(cond.ids or {}, quest.id)
    end
    if cond.t == "questTrait" then
        local ind = quest.ind or {}
        if cond.a == 1 then return has_all(ind, cond.ids or {}) end
        return has_any(ind, cond.ids or {})
    end
    return false
end

local function match_enemy_cond(cond, svt_id, class_id, traits)
    local t = cond.t
    local ids = cond.ids or {}
    if t == "trait" then
        if cond.a == 1 then return has_all(traits, ids) end
        return has_any(traits, ids)
    elseif t == "enemy" then
        return array_contains(ids, svt_id)
    elseif t == "enemyClass" then
        return array_contains(ids, class_id)
    elseif t == "servantClass" then
        return array_contains(traits, M.TRAIT_SERVANT) and array_contains(ids, class_id)
    elseif t == "enemyNotServantClass" then
        return array_contains(traits, M.TRAIT_NOT_BASED_ON_SERVANT) and array_contains(ids, class_id)
    end
    return false
end

--- 计算单次通关某 Free 本对某组条件的贡献值（整数）。
function M.count_mission_contribution(conds, quest, cond_and)
    if cond_and == nil then cond_and = false end
    conds = conds or {}
    if #conds == 0 then return 0 end
    if is_quest_cond(conds[1].t) then
        local matched = cond_and
        for i = 1, #conds do
            local r = match_quest_cond(conds[i], quest)
            if cond_and and not r then return 0 end
            if not cond_and and r then
                matched = true
                break
            end
        end
        if matched then return 1 end
        return 0
    end
    local total = 0
    local enemies = quest.e or {}
    for ei = 1, #enemies do
        local e = enemies[ei]
        local svt_id, class_id, count, traits = e[1], e[2], e[3], e[4] or {}
        local matched = cond_and
        for ci = 1, #conds do
            local r = match_enemy_cond(conds[ci], svt_id, class_id, traits)
            if cond_and and not r then
                matched = false
                break
            end
            if not cond_and and r then
                matched = true
                break
            end
        end
        if matched then total = total + count end
    end
    return total
end

-- ------------------------------------------------------------------ planner

local function is_finite(n)
    return n == n and n ~= math.huge and n ~= -math.huge
end

local function array_copy(arr)
    local out = {}
    for i = 1, #arr do out[i] = arr[i] end
    return out
end

local function all_zero(arr)
    for i = 1, #arr do
        if arr[i] ~= 0 then return false end
    end
    return true
end

local function normalize_lookup(v)
    if type(v) ~= "table" then return nil end
    local set = {}
    for k, val in pairs(v) do
        if type(val) == "boolean" then
            if val then set[k] = true end
        elseif type(k) == "number" then
            -- 允许数组形式 { id, ... } / { chapter, ... }
            set[val] = true
        else
            set[k] = true
        end
    end
    return set
end

--- 为未完成的每周战斗任务求最小/近最小 AP 组合（剪枝 + 贪心初解 + 有界分支限界）。
-- 无法通过当前可用 Free 本满足的任务放进 `unsolvable`，绝不报错阻断其他可完成任务。
function M.plan_weekly_missions(missions, opts)
    opts = opts or {}
    local excluded = normalize_lookup(opts.excluded_quest_ids)
    local allowed = normalize_lookup(opts.allowed_chapters)
    local include_prob = opts.include_probabilistic == true
    local max_nodes = opts.max_nodes
    if max_nodes == nil then max_nodes = 2500 end
    local max_runs = opts.max_runs_per_quest
    if max_runs == nil then max_runs = 15 end

    local unsolvable = {}
    local candidates = {}

    for _, raw in ipairs(missions or {}) do
        local c = M.classify_mission(raw)
        if c.kind ~= "done" then
            if c.kind == "kill_or_quest" and c.conds and #c.conds > 0 then
                candidates[#candidates + 1] = c
            elseif c.kind == "drop_prob" and include_prob and c.conds and #c.conds > 0 then
                candidates[#candidates + 1] = c
            elseif c.kind == "any_quest" then
                -- 任意关卡不主动抢占规划：剩余不足由 daily_routine 用冬木 3 AP 补足。
                unsolvable[#unsolvable + 1] = { mission = c, reason = "any_quest_deferred" }
            else
                unsolvable[#unsolvable + 1] = { mission = c, reason = c.kind }
            end
        end
    end

    if #candidates == 0 then
        return { items = {}, total_ap = 0, covered = {}, unsolvable = unsolvable, search_nodes = 0 }
    end

    local quests_pool = {}
    for _, q in ipairs(data.free_quests or {}) do
        local keep = true
        if q.ap <= 0 then keep = false end
        if excluded and excluded[q.id] then keep = false end
        if allowed and not allowed[q.ch] then keep = false end
        if keep then quests_pool[#quests_pool + 1] = q end
    end

    -- 计算每条任务在候选池内是否至少存在一个可贡献的关卡；否则移入 unsolvable。
    local covered = {}
    local contribs_by_task = {}
    for _, m in ipairs(candidates) do
        local row = {}
        local any_pos = false
        for qi = 1, #quests_pool do
            local g = M.count_mission_contribution(m.conds, quests_pool[qi])
            row[qi] = g
            if g > 0 then any_pos = true end
        end
        if not any_pos then
            unsolvable[#unsolvable + 1] = { mission = m, reason = "no_available_quest" }
        else
            covered[#covered + 1] = m
            contribs_by_task[#contribs_by_task + 1] = row
        end
    end

    if #covered == 0 then
        return { items = {}, total_ap = 0, covered = {}, unsolvable = unsolvable, search_nodes = 0 }
    end

    local T = #covered
    local targets = {}
    for ti = 1, T do targets[ti] = covered[ti].remaining end

    -- 1) 剪除对所有任务贡献均为 0 的关卡列
    local cols = {}
    for qi = 1, #quests_pool do
        local gain = {}
        local any = false
        for ti = 1, T do
            local g = contribs_by_task[ti][qi]
            gain[ti] = g
            if g > 0 then any = true end
        end
        if any then
            cols[#cols + 1] = { quest = quests_pool[qi], ap = quests_pool[qi].ap, gain = gain }
        end
    end

    -- 2) 支配剪枝：如果 col A 的 AP <= col B 且对所有任务贡献 >= col B，丢弃 B
    local dominated = {}
    for i = 1, #cols do
        if not dominated[i] then
            for j = 1, #cols do
                if i ~= j and not dominated[j] and cols[i].ap <= cols[j].ap then
                    local ge_all = true
                    local strictly_better = cols[i].ap < cols[j].ap
                    for ti = 1, T do
                        if cols[i].gain[ti] < cols[j].gain[ti] then
                            ge_all = false
                            break
                        end
                        if cols[i].gain[ti] > cols[j].gain[ti] then
                            strictly_better = true
                        end
                    end
                    if ge_all and (strictly_better or i < j) then
                        dominated[j] = true
                    end
                end
            end
        end
    end
    local kept_cols = {}
    for i = 1, #cols do
        if not dominated[i] then kept_cols[#kept_cols + 1] = cols[i] end
    end
    cols = kept_cols

    -- 3) 贪心初解（每次选“有效覆盖度/AP”最高者）
    local greedy_runs = {}
    for ci = 1, #cols do greedy_runs[ci] = 0 end
    local rem_g = array_copy(targets)
    local greedy_ap = 0
    for _ = 1, 60 do
        local best_idx = nil
        local best_score = 0
        for ci = 1, #cols do
            if greedy_runs[ci] < max_runs then
                local col = cols[ci]
                local eff = 0
                for ti = 1, T do
                    if rem_g[ti] > 0 and col.gain[ti] > 0 then
                        eff = eff + math.min(col.gain[ti], rem_g[ti]) / targets[ti]
                    end
                end
                local score = eff / col.ap
                if score > best_score + 1e-12 then
                    best_score = score
                    best_idx = ci
                end
            end
        end
        if not best_idx then break end
        greedy_runs[best_idx] = greedy_runs[best_idx] + 1
        greedy_ap = greedy_ap + cols[best_idx].ap
        for ti = 1, T do
            local v = rem_g[ti] - cols[best_idx].gain[ti]
            if v < 0 then v = 0 end
            rem_g[ti] = v
        end
        if all_zero(rem_g) then break end
    end

    local best_ap = math.huge
    if all_zero(rem_g) then best_ap = greedy_ap end
    local best_runs = array_copy(greedy_runs)

    -- 预计算每个任务在剩余候选中的“单位 AP 最大贡献”，用于乐观下界剪枝。
    local max_rate = {}
    for ti = 1, T do
        local mr = 0
        for ci = 1, #cols do
            local r = cols[ci].gain[ti] / cols[ci].ap
            if r > mr then mr = r end
        end
        max_rate[ti] = mr
    end

    -- 按最大覆盖效率排序，优先搜好列（稳定排序：同效率保持原始顺序）。
    local order = {}
    for i = 1, #cols do order[i] = i end
    table.sort(order, function(a, b)
        local sa, sb = 0, 0
        for ti = 1, T do
            sa = sa + math.min(cols[a].gain[ti], targets[ti]) / targets[ti]
            sb = sb + math.min(cols[b].gain[ti], targets[ti]) / targets[ti]
        end
        local diff = sb / cols[b].ap - sa / cols[a].ap
        if diff == 0 then return a < b end
        return diff < 0
    end)

    -- 4) 有界分支限界搜索（基于贪心上界进一步压低 AP）
    local nodes = 0
    local cur_runs = {}
    for ci = 1, #cols do cur_runs[ci] = 0 end
    local rem = array_copy(targets)

    local function lower_bound()
        local lb = 0
        for ti = 1, T do
            if rem[ti] > 0 then
                local mr = max_rate[ti]
                if mr <= 0 then return math.huge end
                local need = rem[ti] / mr
                if need > lb then lb = need end
            end
        end
        return lb
    end

    local function dfs(ap_so_far, last_order_pos)
        nodes = nodes + 1
        if nodes > max_nodes then return end
        if ap_so_far >= best_ap then return end
        if ap_so_far + math.floor(lower_bound() - 1e-9) >= best_ap then return end

        -- 选当前剩余量最大的最紧任务
        local pivot = nil
        local pivot_need = -1
        for ti = 1, T do
            if rem[ti] > 0 and rem[ti] > pivot_need then
                pivot_need = rem[ti]
                pivot = ti
            end
        end
        if not pivot then
            best_ap = ap_so_far
            best_runs = array_copy(cur_runs)
            return
        end

        for oi = last_order_pos, #order do
            if nodes > max_nodes then return end
            local ci = order[oi]
            local col = cols[ci]
            if col.gain[pivot] > 0
                and cur_runs[ci] < max_runs
                and ap_so_far + col.ap < best_ap then
                cur_runs[ci] = cur_runs[ci] + 1
                local saved = array_copy(rem)
                for ti = 1, T do
                    local v = rem[ti] - col.gain[ti]
                    if v < 0 then v = 0 end
                    rem[ti] = v
                end
                dfs(ap_so_far + col.ap, oi)
                for ti = 1, T do rem[ti] = saved[ti] end
                cur_runs[ci] = cur_runs[ci] - 1
            end
        end
    end

    if is_finite(best_ap) and #cols > 0 then
        dfs(0, 1)
    end

    local items = {}
    if is_finite(best_ap) then
        for ci = 1, #cols do
            if best_runs[ci] > 0 then
                items[#items + 1] = {
                    quest = cols[ci].quest,
                    times = best_runs[ci],
                    total_ap = cols[ci].ap * best_runs[ci],
                }
            end
        end
    end
    table.sort(items, function(a, b)
        if a.quest.ap ~= b.quest.ap then return a.quest.ap < b.quest.ap end
        return a.quest.id < b.quest.id
    end)

    local total_ap = 0
    if is_finite(best_ap) then total_ap = best_ap end
    return {
        items = items,
        total_ap = total_ap,
        covered = covered,
        unsolvable = unsolvable,
        search_nodes = nodes,
    }
end

return M
