-- 战斗宿主客户端（shared 层；供 battle/ 模块使用，绝不 require battle/）。
-- 热路径（标志、find_*、HP/NP/卡牌/技能/动作、match、refresh、log、frame_gen）
-- 全部直连零 JSON FFI 绑定；仅变长/低频结构（enemy_name、team_cache、presets、formation）
-- 走 C 原生 host.callv / 裸字节 host.call。
-- 约定：Lua 侧槽位/位置/技能序号均为 1 基；枚举值保持 0 基。

local json = require("shared.json")

local M = {}

local LOG_LEVELS = {
    info = 0,
    warn = 1,
    error = 2,
    err = 2,
    debug = 4,
    trace = 5,
    perf = 6,
}

local function log_level(level)
    if type(level) == "number" then return level end
    return LOG_LEVELS[string.lower(tostring(level or "info"))] or 0
end

local function call(op, args)
    local v, rc = host.callv(op, args or {})
    if rc ~= 0 then
        return nil, "rpc unavailable rc=" .. tostring(rc)
    end
    if type(v) ~= "table" then
        return nil, "rpc bad response"
    end
    if v.ok == false then
        return nil, tostring(v.error or "rpc error")
    end
    return v, nil
end

local function call_v(op, args)
    local v, err = call(op, args)
    if not v then
        error("battle_host " .. tostring(op) .. ": " .. tostring(err), 2)
    end
    return v.v
end

-- ---- 界面/战斗标志（直连 FFI，零 JSON） ----
function M.has_frame() return H.battle_flag(0) end
function M.is_turn_begin() return H.is_turn_begin() ~= 0 end
function M.is_battle_finished() return H.is_battle_finished() ~= 0 end
function M.is_battle_result() return H.is_battle_result() ~= 0 end
function M.is_battle_defeated() return H.is_battle_defeated() ~= 0 end
function M.are_command_cards_visible() return H.are_command_cards_visible() ~= 0 end
function M.is_special_drop_suspended() return H.battle_flag(6) end
function M.is_special_drop_rainbow_box() return H.battle_flag(7) end
function M.is_choose_friend() return H.battle_flag(8) end
function M.is_skill_cast_failed() return H.battle_flag(9) end
function M.is_skill_none() return H.battle_flag(10) end
function M.is_battle_continue() return H.battle_flag(11) end
function M.is_main_interface() return H.battle_flag(12) end
function M.is_ap_empty() return H.battle_flag(13) end
function M.is_battle_formation() return H.battle_flag(14) end
function M.is_network_error() return H.battle_flag(15) end
function M.is_add_friend() return H.battle_flag(16) end
function M.is_no_friend() return H.battle_flag(17) end
function M.is_terminal() return H.battle_flag(18) end
function M.is_battle_speed_2x() return H.battle_flag(19) end
function M.has_skill_selection_overlay() return H.battle_flag(20) end
function M.has_skill_option_menu() return H.battle_flag(21) end
function M.has_story_continue_mark() return H.battle_flag(22) end
function M.has_dialogue_box_text() return H.battle_flag(23) end
function M.has_tap_hint_bottom() return H.battle_flag(24) end
function M.has_tap_hint() return H.battle_flag(25) end
function M.is_skip_disabled() return H.battle_flag(26) end
function M.is_interlude_list() return H.battle_flag(27) end
function M.is_on_map() return H.battle_flag(28) end
function M.is_gate_page() return H.battle_flag(29) end

-- ---- 识别命中 token（直连 FFI，零 JSON；同帧证据） ----
function M.find_back() return H.find_back() end
function M.find_confirm_yes() return H.find_confirm_yes() end
function M.find_skip() return H.battle_find(2) end
function M.find_story_choice() return H.battle_find(3) end
function M.find_tutorial_advance() return H.battle_find(4) end
function M.find_skill_modal_close() return H.find_skill_modal_close() end
function M.find_battle_menu_close() return H.find_battle_menu_close() end
function M.find_enemy_status_close() return H.battle_find(7) end
function M.find_battle_menu_btn() return H.battle_find(8) end
function M.find_battle_speed_1x() return H.battle_find(9) end
function M.find_top_right_cross() return H.battle_find(10) end
function M.find_screen_advance_hint() return H.battle_find(11) end
function M.find_tap_hint() return H.battle_find(12) end
function M.find_tap_hint_bottom() return H.battle_find(13) end
function M.find_attack() return H.battle_find(14) end

-- ---- 回合/敌人/从者/卡牌查询 ----
function M.setup_enemy_grid() return H.battle_scalar(0) end
function M.enemy_grid() return H.battle_scalar(1) end
function M.stage() return H.get_stage() end
function M.stage_total() return H.get_stage_total() end
function M.ap() return H.battle_scalar(2) end
function M.team_index()
    local v = H.battle_scalar(3)
    if v < 0 then return nil end
    return v
end

function M.enemy_hp(pos) return H.get_enemy_hp(pos - 1) end
function M.enemy_hp_all() return H.enemy_hp_all() end
function M.enemy_np(pos)
    local cur, max = H.enemy_np(pos - 1)
    return { cur or 0, max or 0 }
end
function M.enemy_class(pos)
    local v = H.battle_scalar(4, pos - 1)
    if v < 0 then return nil end
    return v
end
function M.enemy_name(pos)
    local v = call_v("get_enemy_name", { pos = pos - 1 })
    if type(v) ~= "string" then return "" end
    return (v:gsub("^%s+", ""):gsub("%s+$", ""))
end
function M.is_enemy_targeted(pos)
    return H.battle_scalar(5, pos - 1) ~= 0
end

-- 内部：pos 1..N -> pos-1
function M.field_servant_hp(pos) return H.get_field_servant_hp(pos - 1) end
function M.field_servant_np(pos) return H.battle_scalar(6, pos - 1) end

function M.field_servant_hp_list(positions)
    local out = { 0, 0, 0 }
    for i = 1, #positions do
        local p = positions[i]
        if p >= 1 and p <= 3 then out[p] = H.get_field_servant_hp(p - 1) end
    end
    return out
end
function M.field_servant_np_list(positions)
    local out = { 0, 0, 0 }
    for i = 1, #positions do
        local p = positions[i]
        if p >= 1 and p <= 3 then out[p] = H.battle_scalar(6, p - 1) end
    end
    return out
end
function M.field_servant_class_rank(pos)
    local v = H.battle_scalar(7, pos - 1)
    if v < 0 then return nil end
    return v
end
function M.field_servant_id(pos, cls)
    return H.battle_scalar(8, pos - 1, cls or -1)
end
function M.is_servant_friend(pos)
    return H.battle_scalar(9, pos - 1) ~= 0
end
function M.is_servant_dead(pos, friend_now)
    local f = (friend_now == nil) and -1 or (friend_now and 1 or 0)
    return H.battle_scalar(10, pos - 1, f) ~= 0
end
function M.update_servant_watch(pos, friend_now)
    local rc = H.battle_scalar(12, pos - 1, friend_now and 1 or 0)
    if rc ~= 0 then error("battle_host update_servant_watch: rc=" .. tostring(rc), 2) end
end
function M.setup_servant_dead(friends)
    local rc = H.setup_servant_dead(friends[1] == true, friends[2] == true, friends[3] == true)
    if rc ~= 0 then error("battle_host setup_servant_dead: rc=" .. tostring(rc), 2) end
end

function M.card_color() return H.battle_ints(1) end
function M.card_crit() return H.battle_ints(2) end
function M.card_resist() return H.battle_ints(3) end
function M.is_card_sealed() return H.battle_bools(4) end
function M.card_group() return H.battle_ints(5) end
function M.card_servant_slot(hint)
    return H.card_servant_slot(hint and hint[1] or -1, hint and hint[2] or -1, hint and hint[3] or -1)
end

function M.is_skill_ready(pos, skill)
    return H.battle_scalar(11, pos - 1, skill - 1) ~= 0
end
function M.is_hougu_ready() return H.battle_bools(6) end
function M.is_hougu_ready_at_cards() return H.battle_bools(7) end
function M.skill_target_count() return H.battle_scalar(15) end
function M.skill_target_columns() return H.battle_ints(8) end
function M.check_skill_confirm_dialog()
    local st, cannot_act, ctok, xtok = H.check_skill_confirm_dialog()
    return {
        state = (st == 1 and "confirm") or (st == 2 and "already_used") or "none",
        cannot_act = cannot_act == true,
        confirm_tok = (ctok and ctok > 0) and ctok or nil,
        close_tok = (xtok and xtok > 0) and xtok or nil,
    }
end
function M.master_menu_open()
    local v = H.battle_scalar(13)
    if v < 0 then return nil end
    return v ~= 0
end
function M.master_skill_cooldown(idx)
    local v = H.battle_scalar(14, idx - 1)
    if v < 0 then return nil end
    return v ~= 0
end
function M.is_battle_toggle_on(roi)
    return H.is_battle_toggle_on(roi.x, roi.y, roi.w, roi.h)
end
function M.match(name, th, roi)
    local ok, x, y, w, h, score, tok = H.match(name, th or 0, roi.x, roi.y, roi.w, roi.h)
    if ok == nil then return nil, "match rc=" .. tostring(x) end
    if not ok then return { found = false }, nil end
    return { found = true, x = x, y = y, w = w, h = h, score = score, tok = tok }, nil
end
function M.tap_roi_token(tok, roi)
    local rc = H.tap_roi(tok, roi.x, roi.y, roi.w, roi.h)
    if rc ~= 0 then return false, "tap_roi rc=" .. tostring(rc) end
    return true, nil
end

-- ---- 服务 ----
function M.team_get() return call_v("get_team_cache", {}) end
function M.team_update(patch)
    local v, err = call("team_update", patch)
    if not v then return false, err end
    return true, nil
end
function M.support_is_meta(id) return H.battle_scalar(16, id) ~= 0 end
function M.support_update_from_battle(args)
    local v, err = call("support_update_from_battle", args)
    if not v then return false, err end
    return true, nil
end
function M.formation_active_override(args) return call_v("formation_active_override", args) end
function M.presets_list() return call_v("presets_list", {}) end
function M.plan_read(path)
    local raw, rc = host.call("plan_read:" .. tostring(path), "")
    if raw == nil then
        if rc == -11 then return nil end
        return nil
    end
    return raw
end
function M.frame_gen() return H.frame_gen(), nil end
function M.frame_motion_cells() return H.frame_motion_cells() end
function M.master_menu_sig()
    local v, err = call("master_menu_sig", {})
    if not v then return nil, err end
    if type(v.v) ~= "table" then return nil end
    return v.v
end
function M.take_perf() return call_v("take_perf", {}) end
function M.record_cycle(total_ms, phases, counters)
    local v, err = call("record_cycle", { total_ms = total_ms, phase_ms = phases or {}, counters = counters or {} })
    if not v then return false, err end
    return true, nil
end
function M.log(level, msg)
    H.log(log_level(level), tostring(msg))
    return nil
end
function M.tech_log(level, msg)
    H.tech_log(log_level(level), tostring(msg))
    return nil
end
local function fmt_text(f, ...)
    local ok, s = pcall(string.format, f, ...)
    if ok then return s end
    return tostring(f)
end
function M.logf(level, f, ...)
    return M.log(level, fmt_text(f, ...))
end
function M.tech_logf(level, f, ...)
    return M.tech_log(level, fmt_text(f, ...))
end
function M.refresh()
    local g = H.refresh()
    if g < 0 then return nil, "RefreshFailed rc=" .. tostring(g) end
    return g, nil
end

-- ---- 动作（直连 FFI，零 JSON） ----
function M.tap_detected(tok)
    if tok == nil or tok == 0 then return -1 end
    return Act.tap_detected(tok)
end
function M.tap_card(card_idx) return Act.tap_card(card_idx - 1) end
function M.tap_attack() return Act.tap_attack() end

function M.tap_back() return H.battle_act(0) end
function M.tap_esc() return H.battle_act(1) end
function M.tap_cancel() return H.battle_act(2) end
function M.tap_attack_rect() return H.battle_act(3) end
function M.tap_story_dialogue() return H.battle_act(4) end
function M.tap_servant_skill(pos, skill) return H.battle_act(5, pos - 1, skill - 1) end
function M.tap_master_skill(idx) return H.battle_act(6, idx) end
function M.tap_order_skill() return H.battle_act(7) end
function M.tap_order_slot(slot) return H.battle_act(8, slot - 1) end
function M.tap_order_confirm() return H.battle_act(9) end
function M.tap_skill_target(col) return H.battle_act(10, col - 1) end
function M.tap_enemy(pos) return H.battle_act(11, pos - 1) end
function M.tap_np(slot) return H.battle_act(12, slot - 1) end

return M
