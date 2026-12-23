-- 冠位戴冠战（Grand Duel）内置自动战斗策略 hook。
-- 静态规则数据见 general_rules.lua；本模块按 id 返回 { onBattleStart, onTurn }。
-- 每条策略有独立的 active_tempo 状态（闭包表保存）。

local M = {}

local FINISH_NO_NP_HP = 150000

-- 每规则 cfg：targetMode / addsFirst / rechargeOnT2 / defaultTempo(默认 balanced) / protectSupport / aoeBurst
local CFG = {
    ["grand_duel:ex2_water"] = { targetMode = "adds_first", addsFirst = true, rechargeOnT2 = true },
    ["grand_duel:ex2_wind"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true },
    ["grand_duel:ex1_earth"] = { targetMode = "adds_first", addsFirst = true, rechargeOnT2 = true },
    ["grand_duel:ex1_fire"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true },
    ["grand_duel:ex2"] = { targetMode = "adds_first", addsFirst = true, rechargeOnT2 = true },
    ["grand_duel:ex1"] = { targetMode = "adds_first", addsFirst = true, rechargeOnT2 = true },
    ["grand_duel:saber"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true },
    ["grand_duel:archer"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true },
    ["grand_duel:lancer"] = { targetMode = "adds_first", addsFirst = true, rechargeOnT2 = true },
    ["grand_duel:rider"] = { targetMode = "adds_first", addsFirst = true, rechargeOnT2 = true },
    ["grand_duel:caster"] = { targetMode = "multi_class_sweep", addsFirst = false, rechargeOnT2 = true, aoeBurst = true },
    ["grand_duel:assassin"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = false },
    ["grand_duel:berserker"] = { targetMode = "rush_break", addsFirst = false, rechargeOnT2 = false },
    ["grand_duel:lib_saber"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:lib_archer"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:lib_lancer"] = { targetMode = "adds_first", addsFirst = true, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:lib_rider"] = { targetMode = "adds_first", addsFirst = true, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:lib_caster"] = { targetMode = "multi_class_sweep", addsFirst = false, rechargeOnT2 = true, defaultTempo = "safe", aoeBurst = true },
    ["grand_duel:lib_assassin"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:lib_berserker"] = { targetMode = "rush_break", addsFirst = false, rechargeOnT2 = false, defaultTempo = "safe" },
    ["grand_duel:lib_ex"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:cert_saber"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:cert_archer"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:cert_lancer"] = { targetMode = "adds_first", addsFirst = true, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:cert_rider"] = { targetMode = "adds_first", addsFirst = true, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:cert_caster"] = { targetMode = "adds_first", addsFirst = true, rechargeOnT2 = true, defaultTempo = "safe", protectSupport = true },
    ["grand_duel:cert_assassin"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:cert_berserker"] = { targetMode = "rush_break", addsFirst = false, rechargeOnT2 = false, defaultTempo = "safe" },
    ["grand_duel:cert_ex1"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true, defaultTempo = "safe" },
    ["grand_duel:cert_ex2"] = { targetMode = "focus_boss_first", addsFirst = false, rechargeOnT2 = true, defaultTempo = "safe" },
}

local function parse_tempo(title, fallback)
    if string.find(title, "-speed", 1, true) then return "speed" end
    if string.find(title, "-safe", 1, true) then return "safe" end
    if string.find(title, "-balanced", 1, true) then return "balanced" end
    return fallback
end

local function enemy_summary(state)
    if type(state) ~= "table" or type(state.enemies) ~= "table" or #state.enemies == 0 then
        return -1, -1
    end
    local alive_count = 0
    local max_hp = 0
    for i = 1, #state.enemies do
        local e = state.enemies[i]
        if e and e.alive ~= false and (e.hp == nil or e.hp > 0) then
            alive_count = alive_count + 1
            if e.hp ~= nil and e.hp > max_hp then max_hp = e.hp end
        end
    end
    return alive_count, max_hp
end

local function resolve_target_mode(alive_count, default_mode, adds_first)
    if not adds_first then return default_mode end
    if alive_count < 0 or alive_count > 1 then return "adds_first" end
    return "focus_boss_first"
end

local function build_grand_patch(tempo, turn, state, cfg)
    -- 嘲讽护卫型 Boss：固定 AOE 光炮越嘲讽一波带走。
    if cfg.aoeBurst then
        -- 嘲讽护卫型 Boss（含终章_序/冠位解放战术）：主 DPS 借好友助战光炮，
        -- 保护助战位并禁止通用换人换下充能拐。
        return {
            target_mode = cfg.targetMode,
            force_safe = true,
            no_wave_hold = true,
            allow_support_np = true,
            sync_buff_with_np = true,
            prefer_same_color_chain = true,
            focus_danger_np = true,
            prefer_arts_charge = cfg.rechargeOnT2,
            avoid_aoe_when_adds = false,
            protect_support = true,
            support_main_dps = true,
            disable_order_change = true,
            hold_np_turns = 0,
        }
    end
    local alive_count, max_hp = enemy_summary(state)
    local target_mode = resolve_target_mode(alive_count, cfg.targetMode, cfg.addsFirst)
    local single_remaining = alive_count == 1
    local protect = cfg.protectSupport == true

    if tempo == "speed" then
        local skip_finish_np = single_remaining and max_hp > 0 and max_hp <= FINISH_NO_NP_HP
        local allow_support_np = not (cfg.addsFirst and single_remaining and turn >= 2)
        local hold = 0
        if skip_finish_np then hold = math.min(255, math.max(1, turn)) end
        return {
            target_mode = target_mode,
            force_safe = false,
            no_wave_hold = true,
            allow_support_np = allow_support_np,
            sync_buff_with_np = not skip_finish_np,
            prefer_same_color_chain = true,
            focus_danger_np = false,
            prefer_arts_charge = false,
            protect_support = false,
            support_main_dps = true,
            hold_np_turns = hold,
        }
    end
    if tempo == "safe" then
        return {
            target_mode = target_mode,
            force_safe = true,
            no_wave_hold = true,
            allow_support_np = true,
            sync_buff_with_np = turn <= 1,
            prefer_same_color_chain = true,
            focus_danger_np = true,
            prefer_arts_charge = cfg.rechargeOnT2,
            protect_support = protect,
            support_main_dps = true,
            hold_np_turns = 0,
        }
    end
    -- balanced（钻研战默认）：T1 爆发抢 1T，T2+ 切稳健回充保命收割。
    if turn <= 1 then
        return {
            target_mode = target_mode,
            force_safe = false,
            no_wave_hold = true,
            allow_support_np = true,
            sync_buff_with_np = true,
            prefer_same_color_chain = true,
            focus_danger_np = true,
            prefer_arts_charge = false,
            protect_support = protect,
            support_main_dps = true,
            hold_np_turns = 0,
        }
    end
    return {
        target_mode = target_mode,
        force_safe = true,
        no_wave_hold = true,
        allow_support_np = true,
        sync_buff_with_np = false,
        prefer_same_color_chain = true,
        focus_danger_np = true,
        prefer_arts_charge = cfg.rechargeOnT2,
        protect_support = protect,
        support_main_dps = true,
        hold_np_turns = 0,
    }
end

for id, cfg0 in pairs(CFG) do
    local cfg = cfg0
    local active = { tempo = cfg.defaultTempo or "balanced" }
    M[id] = {
        onBattleStart = function(info)
            local title = (type(info) == "table" and type(info.title) == "string") and info.title or ""
            active.tempo = parse_tempo(title, cfg.defaultTempo or "balanced")
            return build_grand_patch(active.tempo, 1, nil, cfg)
        end,
        onTurn = function(state)
            local turn = (type(state) == "table" and state.turn) or 0
            return build_grand_patch(active.tempo, turn, state, cfg)
        end,
    }
end

return M
