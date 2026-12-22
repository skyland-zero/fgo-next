-- 高频常驻低血周回本速刷策略 hook（逐字平移原 games/fgo/strategies/general/fast_quests.ts）。
-- 返回 { [strategy_id] = { onWaveStart = fn, onTurn = fn } }；静态规则数据见 general_rules.lua。

local M = {}

local function wave_max_hp(state)
    if type(state) ~= "table" or type(state.enemies) ~= "table" or #state.enemies == 0 then
        return -1, -1, -1
    end
    local alive = 0
    local max_hp = 0
    local sum_hp = 0
    for i = 1, #state.enemies do
        local e = state.enemies[i]
        if e and e.alive ~= false and e.hp ~= nil and e.hp > 0 then
            alive = alive + 1
            sum_hp = sum_hp + e.hp
            if e.hp > max_hp then max_hp = e.hp end
        end
    end
    return alive, (alive > 0) and max_hp or -1, (alive > 0) and sum_hp or -1
end

local function make_trivial_fast_patch(state, max_allow_hp, max_allow_sum)
    local _, max_hp, sum_hp = wave_max_hp(state)
    local confirmed = max_hp > 0 and max_hp <= max_allow_hp and sum_hp <= max_allow_sum
    if not confirmed then
        -- 血量不可读或遇到同名高血怪：立即恢复正常速刷（允许技能与宝具，仅保持不强制保命）。
        return {
            force_safe = false,
            allow_support_np = false,
            avoid_buff_skills = false,
            disable_master_skills = false,
            hold_np_turns = 0,
        }
    end
    local turn = 1
    if state and type(state.turn) == "number" then turn = state.turn end
    if turn < 1 then turn = 1 end
    local hold = math.min(255, math.max(turn + 1, 3))
    return {
        target_mode = "auto",
        force_safe = false,
        no_wave_hold = false,
        allow_support_np = false,
        prefer_arts_charge = false,
        prefer_same_color_chain = false,
        protect_support = false,
        avoid_buff_skills = true,
        disable_master_skills = true,
        hold_np_turns = hold,
    }
end

local function make_low_ap_no_swap_patch(state, max_allow_hp)
    local _, max_hp = wave_max_hp(state)
    local confirmed = max_hp > 0 and max_hp <= max_allow_hp
    if not confirmed then
        return {
            force_safe = false,
            allow_support_np = false,
            avoid_buff_skills = false,
            disable_master_skills = false,
        }
    end
    return {
        target_mode = "auto",
        force_safe = false,
        no_wave_hold = false,
        allow_support_np = false,
        prefer_arts_charge = false,
        prefer_same_color_chain = false,
        protect_support = false,
        avoid_buff_skills = max_hp <= 10000,
        disable_master_skills = true,
    }
end

local function trivial_hooks()
    return {
        onWaveStart = function(state) return make_trivial_fast_patch(state, 6000, 15000) end,
        onTurn = function(state) return make_trivial_fast_patch(state, 6000, 15000) end,
    }
end

local function low_ap_hooks(max_hp)
    return {
        onWaveStart = function(state) return make_low_ap_no_swap_patch(state, max_hp) end,
    }
end

M["general:fast_fuyuki_xa"] = trivial_hooks()
M["general:fast_fuyuki_xb"] = trivial_hooks()
M["general:fast_fuyuki_xc"] = trivial_hooks()
M["general:fast_fuyuki_xd"] = trivial_hooks()
M["general:fast_fuyuki_xe_xf"] = low_ap_hooks(30000)
M["general:fast_orleans_low_ap"] = low_ap_hooks(25000)

return M
