-- 满羁绊停（Lua 版，平移 flows/_shared/bond_stop.ts）。
-- 只观察结算画面，不修改战斗帧循环，不点击任何按钮；默认 off，启用缺模板/号位映射 fail-closed。

local host = require("shared.host")

local M = {}

M.MODES = { "off", "all", "slots" }

function M.parse_mode(v)
    if v == "all" or v == "slots" or v == "off" then return v end
    return "off"
end

--- 解析 1~6 号位选择（支持字符串 "1,2,3" 或数组）；非法/空返回空数组。
function M.parse_slots(v)
    local out = {}
    local seen = {}
    local function push(n)
        local x = math.floor(tonumber(n) or -1)
        if x >= 1 and x <= 6 and not seen[x] then
            out[#out + 1] = x
            seen[x] = true
        end
    end
    local tv = type(v)
    if tv == "number" then
        push(v)
    elseif tv == "string" then
        for part in v:gmatch("%d+") do
            if #part > 0 then push(tonumber(part)) end
        end
    elseif tv == "table" then
        for _, item in ipairs(v) do
            if type(item) == "number" or type(item) == "string" then push(item) end
        end
    end
    table.sort(out)
    return out
end

--- 纯函数：编队 1~6 号位映射到羁绊结算栏位。
function M.map_formation_to_settlement(party, selected_slots)
    local own = {}
    for _, s in ipairs(party or {}) do
        if s.occupied and not s.is_support then own[#own + 1] = s end
    end
    table.sort(own, function(a, b) return a.slot < b.slot end)
    local map = {}
    for i, s in ipairs(own) do map[s.slot] = i end
    local missing = {}
    for _, slot in ipairs(selected_slots or {}) do
        if map[slot] == nil then missing[#missing + 1] = slot end
    end
    return { settlement_columns = map, missing_slots = missing }
end

--- 纯决策：观察结果 → 立即停 / 下场复核 / 末场放行。
function M.decide_observation(obs)
    local target_all = obs.target_columns == "all"
    if not target_all and (not obs.target_columns or #obs.target_columns == 0) then
        return { action = "error", pending_recheck = obs.pending_recheck, reason = "no_target_columns" }
    end
    local function is_target(col)
        if target_all then return true end
        for _, c in ipairs(obs.target_columns) do
            if c == col then return true end
        end
        return false
    end
    if obs.page == "normal" then
        local hit = {}
        for _, col in ipairs(obs.max_columns or {}) do
            if is_target(col) then hit[#hit + 1] = col end
        end
        if #hit > 0 then
            return { action = "stop_max", pending_recheck = false, reason = "max_columns:" .. table.concat(hit, ",") }
        end
        return {
            action = obs.pending_recheck and "resolved_no_max" or "continue",
            pending_recheck = false,
            reason = "bond_page_no_target_max",
        }
    end
    if obs.page == "level_up" then
        if obs.has_more_battles then
            return { action = "defer_recheck", pending_recheck = true, reason = "level_up_occluded_defer" }
        end
        return { action = "final_skip", pending_recheck = false, reason = "level_up_final_battle" }
    end
    return { action = "continue", pending_recheck = obs.pending_recheck, reason = "not_bond_result_page" }
end

M.TMPL = {
    page_title = "bond_stop/page_title",
    level_up_title = "bond_stop/level_up_title",
    max_badge = "bond_stop/max_badge",
}

M.ROI = {
    page_title = { x = 0, y = 0, w = 640, h = 140 },
    level_up_title = { x = 640, y = 0, w = 640, h = 220 },
    max_badge_row = { x = 80, y = 540, w = 1120, h = 160 },
}

M.TH = { ui = 0.08, max_badge = 0.08 }

local function match(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then return nil, err end
    if not hit or not hit.found then return nil end
    return hit
end

function M.probe_templates()
    local ok, err = host.refresh()
    if not ok then return tostring(err) end
    local h1, e1 = match(M.TMPL.page_title, M.TH.ui, M.ROI.page_title)
    if e1 then return tostring(e1) end
    local h2, e2 = match(M.TMPL.level_up_title, M.TH.ui, M.ROI.level_up_title)
    if e2 then return tostring(e2) end
    local h3, e3 = match(M.TMPL.max_badge, M.TH.max_badge, M.ROI.max_badge_row)
    if e3 then return tostring(e3) end
    return nil
end

--- create_guard(opts): opts.mode, opts.target_settlement_columns?, opts.has_more_battles(),
-- opts.battle_key(), opts.observation_window_ms?, opts.on_target_max?(ctx, event)->bool
function M.create_guard(opts)
    if opts.mode == "off" then return nil end
    if opts.mode == "slots" and (not opts.target_settlement_columns or #opts.target_settlement_columns == 0) then
        return function()
            error("bond_stop: 指定号位模式尚缺编队槽位映射/结算栏位定位（骨架待实机校准），fail-closed")
        end
    end
    local target = opts.mode == "all" and "all" or (opts.target_settlement_columns or {})
    local window_ms = math.max(0, opts.observation_window_ms or 4000)
    local probed = false
    local pending_recheck = false
    local observed_key = -1
    local max_reported_key = -1

    return function()
        if not probed then
            local missing = M.probe_templates()
            if missing then
                error("bond_stop: 羁绊结算模板缺失/未校准（bond_stop/*），fail-closed: " .. missing)
            end
            probed = true
        end

        local function is_normal()
            return match(M.TMPL.page_title, M.TH.ui, M.ROI.page_title) ~= nil
        end
        local function is_level_up()
            return match(M.TMPL.level_up_title, M.TH.ui, M.ROI.level_up_title) ~= nil
        end
        local function read_max_columns()
            local hits, err = host.match_all(M.TMPL.max_badge, M.TH.max_badge, M.ROI.max_badge_row, 8)
            if err then error("bond_stop: matchAll 失败: " .. tostring(err)) end
            if not hits or #hits == 0 then return {} end
            if target == "all" then
                local cols = {}
                for i = 1, #hits do cols[i] = i end
                return cols
            end
            error("bond_stop: 指定号位的结算栏位几何尚未实机校准，fail-closed")
        end
        local function handle_max(columns, reason)
            local key_local = opts.battle_key()
            if opts.on_target_max then
                if max_reported_key == key_local then return "continue" end
                max_reported_key = key_local
                local ok, cont = pcall(opts.on_target_max, { columns = columns, reason = reason, battle_key = key_local })
                if not ok then error(cont) end
                if cont then
                    host.log("info", string.format("bond_stop: 命中目标满羁绊（%s），已记录事件并交外层处理", reason))
                    return "continue"
                end
            end
            host.log("info", string.format("bond_stop: 命中目标满羁绊（%s），停止任务并保留现场", reason))
            return "stop"
        end

        local key = opts.battle_key()
        local page = is_normal() and "normal" or (is_level_up() and "level_up" or "other")
        if page == "other" then return "continue" end

        if page == "normal" then
            if observed_key == key then
                local cols = read_max_columns()
                local dec = M.decide_observation({
                    page = "normal",
                    max_columns = cols,
                    target_columns = target,
                    has_more_battles = opts.has_more_battles(),
                    pending_recheck = pending_recheck,
                })
                pending_recheck = dec.pending_recheck
                return dec.action == "stop_max" and handle_max(cols, dec.reason) or "continue"
            end

            local start = host.now_ms() or 0
            local saw_upgrade = false
            while true do
                if is_normal() then
                    local cols = read_max_columns()
                    local dec = M.decide_observation({
                        page = "normal",
                        max_columns = cols,
                        target_columns = target,
                        has_more_battles = opts.has_more_battles(),
                        pending_recheck = pending_recheck,
                    })
                    if dec.action == "stop_max" then
                        observed_key = key
                        pending_recheck = false
                        return handle_max(cols, dec.reason)
                    end
                elseif is_level_up() then
                    saw_upgrade = true
                else
                    break
                end
                if (host.now_ms() or 0) - start >= window_ms then break end
                if Svc.cancelled() ~= 0 then return "continue" end
                Svc.sleep(280)
                host.refresh()
            end

            observed_key = key
            local dec = M.decide_observation({
                page = saw_upgrade and "level_up" or "normal",
                max_columns = {},
                target_columns = target,
                has_more_battles = opts.has_more_battles(),
                pending_recheck = pending_recheck,
            })
            pending_recheck = dec.pending_recheck
            if dec.action == "defer_recheck" then
                host.log("info", "bond_stop: 羁绊升级提示遮挡目标栏位，本场放行并在下一场结算复核")
            elseif dec.action == "final_skip" then
                host.log("info", "bond_stop: 末场羁绊升级提示遮挡，不额外加场，正常完成结算")
            end
            return "continue"
        end

        local dec = M.decide_observation({
            page = "level_up",
            max_columns = {},
            target_columns = target,
            has_more_battles = opts.has_more_battles(),
            pending_recheck = pending_recheck,
        })
        pending_recheck = dec.pending_recheck
        host.log("info", string.format("bond_stop: %s pendingRecheck=%s", dec.reason, tostring(pending_recheck)))
        return "continue"
    end
end

return M
