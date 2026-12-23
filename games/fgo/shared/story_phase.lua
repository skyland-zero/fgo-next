-- 剧情/自由关推进纯决策层（Lua 版，平移 flows/_shared/story_phase.ts，零设备依赖）。
-- Lua 端口字段统一 snake_case：route/row/obs/action 等。

local json = require("shared.json")

local M = {}

M.MAX_TOTAL_STEPS = 160
M.MAX_UNKNOWN_WAITS = 44
M.MAX_LIST_SETTLE_WAITS = 8
M.MAX_SKIP_TAPS_WITHOUT_CONFIRM = 6
M.MAX_CONSECUTIVE_SAME_QUEST_PHASES = 16
M.MAX_SCROLL_PAGES = 10
M.MAX_MAP_SKIPS = 40
M.ROW_BUCKET = 13
M.ROW_TOLERANCE = 16
M.MIN_FUZZY_CHARS = 5

local ROMAN_MAP = {
    ["Ⅰ"] = "i", ["Ⅱ"] = "ii", ["Ⅲ"] = "iii", ["Ⅳ"] = "iv", ["Ⅴ"] = "v",
    ["Ⅵ"] = "vi", ["Ⅶ"] = "vii", ["Ⅷ"] = "viii", ["Ⅸ"] = "ix", ["Ⅹ"] = "x",
    ["ⅰ"] = "i", ["ⅱ"] = "ii", ["ⅲ"] = "iii", ["ⅳ"] = "iv", ["ⅴ"] = "v",
    ["ⅵ"] = "vi", ["ⅶ"] = "vii", ["ⅷ"] = "viii", ["ⅸ"] = "ix", ["ⅹ"] = "x",
}

local function is_null(v)
    return v == nil or (json and v == json.null)
end
M._is_null = is_null

local function norm(v)
    if is_null(v) then return nil end
    return v
end

local function is_ascii_alnum_byte(b)
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
end

local function ascii_alnum_only(s)
    local out = {}
    local n = #s
    local i = 1
    while i <= n do
        local b = string.byte(s, i)
        if b < 0x80 then
            if is_ascii_alnum_byte(b) then out[#out + 1] = string.char(b) end
            i = i + 1
        else
            if b < 0xE0 then i = i + 2
            elseif b < 0xF0 then i = i + 3
            else i = i + 4 end
        end
    end
    return table.concat(out)
end

function M.canonical_title(s)
    return ascii_alnum_only(tostring(s or ""))
end

local function iter_utf8(s)
    local n = #s
    local i = 1
    return function()
        if i > n then return nil end
        local b = string.byte(s, i)
        local len = 1
        if b >= 0xF0 then len = 4 elseif b >= 0xE0 then len = 3 elseif b >= 0xC0 then len = 2 end
        local c = string.sub(s, i, i + len - 1)
        i = i + len
        return c
    end
end
M._iter_utf8 = iter_utf8

function M.canonical_story_title(s)
    local out = {}
    for ch in iter_utf8(tostring(s or "")) do
        local mapped = ROMAN_MAP[ch]
        if mapped then
            out[#out + 1] = mapped
        elseif #ch == 1 and is_ascii_alnum_byte(string.byte(ch)) then
            out[#out + 1] = string.lower(ch)
        end
    end
    return table.concat(out)
end

function M.display_title(row)
    local t = tostring(row.title or ""):match("^%s*(.-)%s*$")
    if #t > 0 then return t end
    return "列表第 " .. tostring(row.row_top or 0) .. " 像素行关卡"
end

function M.scroll_signature(view)
    local parts = {}
    for _, r in ipairs(view.rows or {}) do
        local bucket = math.floor((r.row_top or 0) / M.ROW_BUCKET)
        parts[#parts + 1] = M.canonical_title(r.title) .. "@" .. tostring(bucket) .. "|"
    end
    return table.concat(parts)
end

function M.validate_story_row_eligible(row)
    local label = M.display_title(row)
    if row.is_free_quest then return "「" .. label .. "」是自由关卡，剧情模式已跳过" end
    if row.locked then return "「" .. label .. "」尚未开放（前置条件未达成），已跳过" end
    if is_null(row.ap) then return "未能读清 AP" end
    if row.ap ~= 0 then return "当前消耗 " .. tostring(row.ap) .. " AP，只推进 0 AP" end
    if is_null(row.cleared) or row.cleared then return "未能确认未通关状态" end
    if not is_null(row.progress) and not is_null(row.total) and row.total > 0 and row.progress < row.total then
        return nil
    end
    return "未能读清剩余阶段数"
end

function M.story_titles_fuzzy_same(a, b)
    local ca = M.canonical_story_title(a)
    local cb = M.canonical_story_title(b)
    if #ca == 0 or #cb == 0 then return false end
    if ca == cb then return true end
    local short, long
    if #ca <= #cb then short, long = ca, cb else short, long = cb, ca end
    if #short < M.MIN_FUZZY_CHARS then return false end
    if long:sub(1, #short) ~= short then return false end
    local suffix = long:sub(#short + 1)
    if #suffix < 1 or #suffix > 2 then return false end
    for i = 1, #suffix do
        if not is_ascii_alnum_byte(string.byte(suffix, i)) then return false end
    end
    return true
end

function M.match_story_row(rows, target)
    local canon = M.canonical_story_title(target.title)
    if #canon > 0 then
        local first = nil
        for _, row in ipairs(rows or {}) do
            if not row.is_free_quest and M.canonical_story_title(row.title) == canon then
                if not first then first = row else return { kind = "ambiguous" } end
            end
        end
        if first then return { kind = "unique", row = first } end
        for _, row in ipairs(rows or {}) do
            if not row.is_free_quest and M.story_titles_fuzzy_same(row.title, target.title) then
                if not first then first = row else return { kind = "ambiguous" } end
            end
        end
        if first then return { kind = "unique", row = first } end
        return { kind = "absent" }
    end
    local first = nil
    for _, row in ipairs(rows or {}) do
        if not row.is_free_quest and math.abs((row.row_top or 0) - (target.row_top or 0)) <= M.ROW_TOLERANCE then
            if not first then first = row else return { kind = "ambiguous" } end
        end
    end
    if first then return { kind = "unique", row = first } end
    return { kind = "absent" }
end

function M.select_next_story_row(view, active_title, visited_scrolls)
    local picked = nil
    for _, row in ipairs(view.rows or {}) do
        if not row.is_free_quest and not row.locked and row.cleared ~= true then
            if not picked then picked = row end
            if active_title and M.story_titles_fuzzy_same(row.title, active_title) then
                picked = row
                break
            end
        end
    end
    if picked then
        local why = M.validate_story_row_eligible(picked)
        if why then return { kind = "pause", reason = why } end
        return { kind = "enter", row = picked }
    end
    if #(view.rows or {}) == 0 and #(visited_scrolls or {}) == 0 then
        return { kind = "pause", reason = "未识别到剧情关卡列表，请手动停在列表页" }
    end
    local sig = M.scroll_signature(view)
    if view.at_bottom or #(visited_scrolls or {}) >= M.MAX_SCROLL_PAGES then return { kind = "done" } end
    for _, s in ipairs(visited_scrolls or {}) do
        if s == sig then return { kind = "done" } end
    end
    return { kind = "scroll_down" }
end

function M.verify_story_progress_advanced(before, after)
    local m = M.match_story_row(after.rows, before)
    if m.kind == "ambiguous" then return { kind = "pause", reason = "多个同名/近似标题，无法唯一核对进度" } end
    if m.kind == "absent" then return { kind = "completed" } end
    local row = m.row
    if row.cleared == true then return { kind = "completed" } end
    if row.ap ~= before.ap then
        if not is_null(before.progress) and not is_null(before.total) and before.progress + 1 >= before.total then
            return { kind = "completed" }
        end
        return { kind = "pause", reason = "同标题关卡费用变化，已安全暂停核对" }
    end
    if not is_null(before.progress) and not is_null(row.progress) and row.progress > before.progress then
        return { kind = "advanced" }
    end
    return { kind = "pause", reason = "尚未读到剧情进度变化" }
end

function M.create_route()
    return {
        start_confirmed = false,
        story_seen = false,
        battle_started = false,
        battle_completed = false,
        completion_seen = false,
        skip_confirm_sent = false,
        story_skip_taps_without_confirm = 0,
        story_choice_taps = 0,
        unknown_waits = 0,
        list_settle_waits = 0,
        total_steps = 0,
        map_entry_tapped = false,
        map_node_tapped = false,
        map_skips = 0,
    }
end

function M.reset_phase_route(route)
    route.start_confirmed = false
    route.story_seen = false
    route.battle_started = false
    route.battle_completed = false
    route.completion_seen = false
    route.skip_confirm_sent = false
    route.story_skip_taps_without_confirm = 0
    route.story_choice_taps = 0
    route.unknown_waits = 0
    route.list_settle_waits = 0
    route.total_steps = 0
    route.map_entry_tapped = false
    route.map_node_tapped = false
end

function M.mark_battle_completed(route)
    route.battle_completed = true
    route.unknown_waits = 0
    route.list_settle_waits = 0
    route.skip_confirm_sent = false
    route.story_skip_taps_without_confirm = 0
    route.story_choice_taps = 0
    route.map_entry_tapped = false
    route.map_node_tapped = false
end

local function activity_seen(route)
    return route.story_seen or route.battle_completed or route.completion_seen
end

function M.phase_next(route, obs)
    route.total_steps = route.total_steps + 1
    if route.total_steps > M.MAX_TOTAL_STEPS then return { kind = "pause", reason = "单阶段步数超出上限" } end
    if obs.defeat_prompt then return { kind = "pause", reason = "败北/续关画面，停机保留现场（不在当前推进阶段自动处理）" } end
    if obs.screen == "ap_recovery" then return { kind = "pause", reason = "AP 恢复弹窗，绝不消耗苹果或圣晶石" } end
    if obs.transition then
        route.unknown_waits = route.unknown_waits + 1
        return { kind = "wait", reason = "过场/过渡帧，等待画面稳定" }
    end

    if obs.summary_skip then
        route.map_entry_tapped = false
        route.map_node_tapped = false
        route.completion_seen = true
        route.unknown_waits = 0
        route.list_settle_waits = 0
        route.map_skips = route.map_skips + 1
        if route.map_skips > M.MAX_MAP_SKIPS then return { kind = "pause", reason = "概要版跳过次数超限，停机核对" } end
        return { kind = "tap", point = obs.summary_skip, message = "跳过概要版关卡（0 AP，不计入通关）" }
    end

    if obs.map_start_confirm then
        route.map_entry_tapped = false
        route.map_node_tapped = false
        route.start_confirmed = true
        route.unknown_waits = 0
        route.list_settle_waits = 0
        return { kind = "tap", point = obs.map_start_confirm, message = "确认开始 0 AP 地图关卡" }
    end

    if obs.screen == "map_next" then
        route.story_skip_taps_without_confirm = 0
        route.story_choice_taps = 0
        if activity_seen(route) then return { kind = "settled" } end
        -- 地图节点版式分两步：先点下方节点标签展开关卡卡片，再点卡片上的「下一个」进入确认弹窗。
        if obs.map_next_kind == "map_node" then
            if route.map_node_tapped then
                route.unknown_waits = route.unknown_waits + 1
                if route.unknown_waits >= M.MAX_UNKNOWN_WAITS then
                    return { kind = "pause", reason = "点击地图节点后未出现关卡卡片" }
                end
                return { kind = "wait", reason = "等待地图节点关卡卡片" }
            end
            if not obs.map_next_entry then return { kind = "pause", reason = "识别到地图节点但无命中中心" } end
            route.map_node_tapped = true
            route.unknown_waits = 0
            return { kind = "tap", point = obs.map_next_entry, message = "点击地图「下一个」节点入口" }
        end
        if route.map_entry_tapped then
            route.unknown_waits = route.unknown_waits + 1
            if route.unknown_waits >= M.MAX_UNKNOWN_WAITS then
                return { kind = "pause", reason = "点击「下一个」后未出现确认弹窗" }
            end
            return { kind = "wait", reason = "等待「下一个」关卡确认弹窗" }
        end
        if not obs.map_next_entry then return { kind = "pause", reason = "识别到地图入口但无命中中心" } end
        route.map_entry_tapped = true
        route.unknown_waits = 0
        return { kind = "tap", point = obs.map_next_entry, message = "点击地图「下一个」所在关卡入口" }
    end

    if obs.start_confirm then
        route.start_confirmed = true
        route.unknown_waits = 0
        route.list_settle_waits = 0
        return { kind = "tap", point = obs.start_confirm, message = "确认开始 0 AP 剧情关卡" }
    end

    if obs.screen == "interlude_story" then
        route.story_seen = true
        route.unknown_waits = 0
        route.list_settle_waits = 0
        if obs.story_skip_yes then
            route.story_skip_taps_without_confirm = 0
            route.story_choice_taps = 0
            if not route.skip_confirm_sent then
                route.skip_confirm_sent = true
                return { kind = "tap", point = obs.story_skip_yes, message = "确认跳过剧情" }
            end
            return { kind = "wait", reason = "等待跳过剧情生效" }
        end
        route.skip_confirm_sent = false
        if obs.story_skip then
            if route.story_skip_taps_without_confirm >= M.MAX_SKIP_TAPS_WITHOUT_CONFIRM then
                route.story_skip_taps_without_confirm = 0
                route.story_choice_taps = route.story_choice_taps + 1
                if route.story_choice_taps < 2 then
                    return { kind = "wait", reason = "跳过点击后画面未切换，等待当前状态重新识别" }
                end
                return {
                    kind = "tap",
                    point = nil,
                    message = "检测到剧情分支选项，无识别命中中心，停机留现场",
                    is_branch_choice = true,
                }
            end
            route.story_skip_taps_without_confirm = route.story_skip_taps_without_confirm + 1
            return { kind = "tap", point = obs.story_skip, message = "跳过剧情" }
        end
        return { kind = "wait", reason = "等待剧情按钮就绪" }
    end
    route.story_skip_taps_without_confirm = 0

    if obs.screen == "support_select" or obs.screen == "team_confirm"
        or obs.screen == "battle" or obs.screen == "attack" then
        route.story_skip_taps_without_confirm = 0
        route.story_choice_taps = 0
        route.unknown_waits = 0
        route.list_settle_waits = 0
        if route.battle_completed then
            return { kind = "pause", reason = "战斗已完成但再次回到助战/编队或战斗页" }
        end
        route.battle_started = true
        return {
            kind = "hand_off_battle",
            direct_battle = obs.screen == "battle" or obs.screen == "attack",
        }
    end

    if obs.completion_tap then
        route.completion_seen = true
        route.unknown_waits = 0
        route.list_settle_waits = 0
        return { kind = "tap", point = obs.completion_tap.point, message = obs.completion_tap.message }
    end

    if obs.list_visible then
        if activity_seen(route) then return { kind = "settled" } end
        route.list_settle_waits = route.list_settle_waits + 1
        if route.list_settle_waits >= M.MAX_LIST_SETTLE_WAITS then
            return { kind = "pause", reason = "点选后未进入剧情或助战" }
        end
        return { kind = "wait", reason = "等待剧情关卡打开" }
    end

    if obs.screen == "unknown" and obs.reward_continue_only then
        route.completion_seen = true
        route.unknown_waits = 0
        return { kind = "tap", point = obs.reward_continue_only, message = "按通关提示继续" }
    end

    route.unknown_waits = route.unknown_waits + 1
    if route.unknown_waits >= M.MAX_UNKNOWN_WAITS then return { kind = "pause", reason = "未识别画面/特殊过场" } end
    return { kind = "wait", reason = "等待剧情或过场画面切换" }
end

return M
