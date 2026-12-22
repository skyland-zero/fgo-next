-- 0 AP 自由本多章连清纯规划（Lua 版，平移 flows/_shared/free_clear_plan.ts）。
-- 数据源：shared/data/mission_data.lua 的 free_quests。
-- 台账：first_clear_ledger.json（按 questId 记录已 CLEAR/奖励已领）。

local mission_data = require("shared.data.mission_data")

local M = {}

M.LEDGER_FILE = "first_clear_ledger.json"

local function build_chapters()
    local order = {}
    local by_ch = {}
    for _, q in ipairs(mission_data.free_quests or {}) do
        local ch = tostring(q.ch)
        if not by_ch[ch] then
            by_ch[ch] = {}
            order[#order + 1] = ch
        end
        by_ch[ch][#by_ch[ch] + 1] = {
            quest_id = q.id,
            chapter = ch,
            place = q.pl,
            name = q.n,
            ap = type(q.ap) == "number" and q.ap == q.ap and q.ap ~= math.huge and q.ap ~= -math.huge and q.ap or nil,
        }
    end
    local out = {}
    for _, key in ipairs(order) do
        out[#out + 1] = { key = key, quests = by_ch[key] }
    end
    return out
end

M.CHAPTERS = build_chapters()

function M.list_chapter_keys()
    local keys = {}
    for _, c in ipairs(M.CHAPTERS) do keys[#keys + 1] = c.key end
    return keys
end

local function chapter_pos(key)
    for i, c in ipairs(M.CHAPTERS) do
        if c.key == key then return i end
    end
    return nil
end

--- 解析章节筛选："all" 或逗号分隔章节键；非法键返回 errors。
function M.parse_chapter_filter(text)
    local all = M.list_chapter_keys()
    local t = tostring(text or ""):lower()
    t = t:gsub("\239\188\140", ","):gsub("\239\188\155", ";")
    t = t:match("^%s*(.-)%s*$")
    if t == "" or t == "all" or t == "*" then return { keys = all, errors = {} } end
    local errors = {}
    local keys = {}
    local seen = {}
    for raw in t:gmatch("[^%s,;]+") do
        local k = raw:match("^%s*(.-)%s*$")
        if #k > 0 then
            if chapter_pos(k) == nil then
                errors[#errors + 1] = "未登记的自由关章节键: " .. k
            elseif not seen[k] then
                seen[k] = true
                keys[#keys + 1] = k
            end
        end
    end
    table.sort(keys, function(a, b) return chapter_pos(a) < chapter_pos(b) end)
    return { keys = keys, errors = errors }
end

function M.create_empty_ledger()
    return { version = 1, cleared = {} }
end

function M.normalize_ledger(raw)
    if type(raw) ~= "table" then return M.create_empty_ledger() end
    local cleared_raw = raw.cleared
    if type(cleared_raw) ~= "table" then return M.create_empty_ledger() end
    local cleared = {}
    for k, rec in pairs(cleared_raw) do
        local ks = tostring(k)
        if ks:match("^%d+$") and type(rec) == "table" then
            local claimed = rec.reward_claimed == true or rec.rewardClaimed == true
            if claimed then
                cleared[ks] = {
                    reward_claimed = true,
                    cleared_at = type(rec.cleared_at) == "string" and rec.cleared_at
                        or (type(rec.clearedAt) == "string" and rec.clearedAt or nil),
                }
            end
        end
    end
    return { version = 1, cleared = cleared }
end

function M.is_quest_first_cleared(ledger, quest_id)
    return ledger and ledger.cleared and ledger.cleared[tostring(quest_id)] ~= nil
end

--- 标记首通奖励已确认，返回新账本（幂等）。
function M.mark_quest_first_cleared(ledger, quest_id, cleared_at)
    local key = tostring(quest_id)
    if ledger.cleared[key] then return ledger end
    local cleared = {}
    for k, v in pairs(ledger.cleared) do cleared[k] = v end
    cleared[key] = { reward_claimed = true, cleared_at = cleared_at }
    return { version = 1, cleared = cleared }
end

function M.summarize(chapter_keys, ledger)
    local wanted = {}
    for _, k in ipairs(chapter_keys or {}) do wanted[k] = true end
    local total, remaining, chapters_remaining = 0, 0, 0
    for _, chapter in ipairs(M.CHAPTERS) do
        if wanted[chapter.key] then
            total = total + #chapter.quests
            local left = 0
            for _, q in ipairs(chapter.quests) do
                if not M.is_quest_first_cleared(ledger, q.quest_id) then left = left + 1 end
            end
            remaining = remaining + left
            if left > 0 then chapters_remaining = chapters_remaining + 1 end
        end
    end
    return { total_quests = total, remaining_quests = remaining, chapters_remaining = chapters_remaining }
end

--- 按章节顺序找下一个未清且未被跳过/黑名单的 Free 本。
function M.select_next(chapter_keys, ledger, skipped_quest_ids)
    local wanted = {}
    for _, k in ipairs(chapter_keys or {}) do wanted[k] = true end
    local skipped = {}
    for _, id in ipairs(skipped_quest_ids or {}) do skipped[id] = true end
    for _, chapter in ipairs(M.CHAPTERS) do
        if wanted[chapter.key] then
            for _, quest in ipairs(chapter.quests) do
                if not M.is_quest_first_cleared(ledger, quest.quest_id) and not skipped[quest.quest_id] then
                    return { kind = "quest", chapter = chapter.key, quest = quest }
                end
            end
        end
    end
    return { kind = "done", reason = "no_remaining_free_quest" }
end

--- 0 AP 硬门控：必须实读 AP 且为 0 才允许进入；非 0 跳过；未识别暂停。
function M.evaluate_ap_gate(ap)
    if ap == nil or type(ap) ~= "number" or ap ~= ap or ap == math.huge or ap == -math.huge or ap < 0 then
        return { action = "pause", reason = "ap_unknown" }
    end
    if math.floor(ap) == 0 then return { action = "enter", reason = "zero_ap" } end
    return { action = "skip", reason = "nonzero_ap" }
end

--- 连续非 0 AP 计数达到阈值（默认 3）应暂停。
function M.should_pause_on_consecutive_non_zero(count, limit)
    if limit == nil then limit = 3 end
    return count >= math.max(1, math.floor(limit))
end

return M
