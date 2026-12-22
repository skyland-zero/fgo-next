-- 战斗宿主 RPC 客户端（shared 层；供 battle/ 模块使用，绝不 require battle/）。
-- 统一走 H.rpc(Q) JSON 通道；所有查询返回 `{"ok":true,"v":...}`，动作统一走 op="act"。
-- 约定：Lua 侧槽位/位置/技能序号均为 1 基：
--   * 从者位 1..3、敌方位 1..6（双排 6 敌）、技能 1..3、御主技能按钮 idx 0..3
--     （0=展开御主技能菜单，1..3=菜单内三枚技能）、手卡 1..5、宝具位 1..3、
--     换人槽位 1..6、目标列 1..N（由识别列数决定，tap_skill_target 内部转 0 基）。
--   * 枚举值保持 0 基：卡色 0=Arts/1=Quick/2=Buster；相性 0=普通/1=弱点/2=抗性；
--     职阶 ID 0..；宝具类型 0=单体/1=光炮/2=辅助。
-- 安全：本模块不暴露任意坐标点击；所有点击由宿主 Act.* 或 `act` 语义校验后执行，
-- 失败码 0 成功 / -1 证据或帧代际无效 / -2 界面状态不符 / -3 参数越界 / -4 设备失败。
--
-- API（查询）：
--   flags: is_turn_begin / is_battle_finished / is_battle_result / is_battle_defeated /
--          are_command_cards_visible / is_special_drop_suspended / is_special_drop_rainbow_box /
--          is_choose_friend / is_skill_cast_failed / is_skill_none / is_battle_continue /
--          is_main_interface / is_ap_empty / is_battle_formation / is_network_error /
--          is_add_friend / is_no_friend / is_terminal / is_battle_speed_2x /
--          has_skill_selection_overlay / has_skill_option_menu / has_story_continue_mark /
--          has_dialogue_box_text / has_tap_hint_bottom / has_tap_hint / is_skip_disabled /
--          is_interlude_list / is_on_map / is_gate_page / has_frame
--   find_*（返回同帧证据 token，0=未命中）: find_back / find_confirm_yes /
--          find_skill_modal_close / find_battle_menu_close / find_enemy_status_close /
--          find_battle_menu_btn / find_battle_speed_1x / find_top_right_cross /
--          find_screen_advance_hint / find_tap_hint / find_tap_hint_bottom /
--          find_skip / find_story_choice /
--          find_tutorial_advance / find_attack
--   数值/状态: setup_enemy_grid() -> 0|2；enemy_grid() -> 0|2；
--          stage()/stage_total()/ap()/team_index()（未知 nil）；
--          enemy_hp(pos)/enemy_hp_all()/enemy_np(pos)->{cur,max}/
--          enemy_class(pos)（nil=未知）/enemy_name(pos)（局部 ROI OCR 文本）/
--          is_enemy_targeted(pos)；
--          field_servant_hp(pos)/field_servant_np(pos)/field_servant_hp_list(positions)/
--          field_servant_np_list(positions)（positions 为 1 基数组，结果表按 1..3 位）/
--          field_servant_class_rank(pos)（nil=未知）/field_servant_id(pos, cls)；
--          is_servant_friend(pos)/is_servant_dead(pos, friend_now)/update_servant_watch(pos, friend_now)/
--          setup_servant_dead(friends[1..3])；
--          card_color()[5] 0..2 / card_crit()[5] 0..10 / card_resist()[8] 0..2 /
--          is_card_sealed()[5] bool / card_group()[5] / card_servant_slot(hint[1..3])[5]；
--          is_skill_ready(pos, skill) / is_hougu_ready()[3] / is_hougu_ready_at_cards()[3] /
--          skill_target_count() / skill_target_columns()（中心 x 列表）/
--          check_skill_confirm_dialog() -> {state,confirm_tok,close_tok,cannot_act} /
--          master_menu_open() -> true|false|nil / master_skill_cooldown(idx 1..3) -> true|false|nil /
--          is_battle_toggle_on(roi) / match(name, th, roi) -> host match 结果或 nil,err；
--   服务: team_get() / team_update(patch) / support_is_meta(id) /
--          support_update_from_battle({ids,classes,friends,enemy_class}) /
--          formation_active_override({formation_id,has_quest_rule,is_forced_npc}) /
--          presets_list() / plan_read(path) / frame_gen() / frame_motion_cells() /
--          take_perf() / record_cycle(total_ms, phase_ms, counters) /
--          log(level,msg) / tech_log(level,msg) / refresh() / tap_roi_token(tok,roi)
-- API（动作，返回错误码 rc；除 tap_card/tap_attack/tap_detected 走既有 C 绑定外均经 act）：
--   tap_back / tap_esc / tap_cancel / tap_attack_rect / tap_story_dialogue /
--   tap_servant_skill(pos,skill) / tap_master_skill(idx 0..3) / tap_order_skill /
--   tap_order_slot(slot 1..6) / tap_order_confirm / tap_skill_target(col 1..N) /
--   tap_enemy(pos 1..6) / tap_np(slot 1..3) / tap_card(card 1..5) / tap_attack /
--   tap_detected(tok)

local json = require("shared.json")

local M = {}

local function call(op, args)
    local raw, rc = H.rpc(op, json.encode(args or {}))
    if raw == nil then
        return nil, "rpc unavailable rc=" .. tostring(rc)
    end
    local v, err = json.decode(raw)
    if v == nil then
        return nil, "rpc decode: " .. tostring(err)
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

local function qbool(op)
    return call_v(op, {}) == true
end

local function qnum(op, args)
    return tonumber(call_v(op, args))
end

-- ---- 界面/战斗标志 ----
function M.has_frame() return qbool("has_frame") end
function M.is_turn_begin() return qbool("is_turn_begin") end
function M.is_battle_finished() return qbool("is_battle_finished") end
function M.is_battle_result() return qbool("is_battle_result") end
function M.is_battle_defeated() return qbool("is_battle_defeated") end
function M.are_command_cards_visible() return qbool("are_command_cards_visible") end
function M.is_special_drop_suspended() return qbool("is_special_drop_suspended") end
function M.is_special_drop_rainbow_box() return qbool("is_special_drop_rainbow_box") end
function M.is_choose_friend() return qbool("is_choose_friend") end
function M.is_skill_cast_failed() return qbool("is_skill_cast_failed") end
function M.is_skill_none() return qbool("is_skill_none") end
function M.is_battle_continue() return qbool("is_battle_continue") end
function M.is_main_interface() return qbool("is_main_interface") end
function M.is_ap_empty() return qbool("is_ap_empty") end
function M.is_battle_formation() return qbool("is_battle_formation") end
function M.is_network_error() return qbool("is_network_error") end
function M.is_add_friend() return qbool("is_add_friend") end
function M.is_no_friend() return qbool("is_no_friend") end
function M.is_terminal() return qbool("is_terminal") end
function M.is_battle_speed_2x() return qbool("is_battle_speed_2x") end
function M.has_skill_selection_overlay() return qbool("has_skill_selection_overlay") end
function M.has_skill_option_menu() return qbool("has_skill_option_menu") end
function M.has_story_continue_mark() return qbool("has_story_continue_mark") end
function M.has_dialogue_box_text() return qbool("has_dialogue_box_text") end
function M.has_tap_hint_bottom() return qbool("has_tap_hint_bottom") end
function M.has_tap_hint() return qbool("has_tap_hint") end
function M.is_skip_disabled() return qbool("is_skip_disabled") end
function M.is_interlude_list() return qbool("is_interlude_list") end
function M.is_on_map() return qbool("is_on_map") end
function M.is_gate_page() return qbool("is_gate_page") end

-- ---- 识别命中 token（同帧证据） ----
local function find0(op, args)
    return qnum(op, args) or 0
end
function M.find_back() return find0("find_back", {}) end
function M.find_confirm_yes() return find0("find_confirm_yes", {}) end
function M.find_skill_modal_close() return find0("find_skill_modal_close", {}) end
function M.find_battle_menu_close() return find0("find_battle_menu_close", {}) end
function M.find_enemy_status_close() return find0("find_enemy_status_close", {}) end
function M.find_battle_menu_btn() return find0("find_battle_menu_btn", {}) end
function M.find_battle_speed_1x() return find0("find_battle_speed_1x", {}) end
function M.find_top_right_cross() return find0("find_top_right_cross", {}) end
function M.find_screen_advance_hint() return find0("find_screen_advance_hint", {}) end
function M.find_tap_hint() return find0("find_tap_hint", {}) end
function M.find_tap_hint_bottom() return find0("find_tap_hint_bottom", {}) end
function M.find_skip() return find0("find_skip", {}) end
function M.find_story_choice() return find0("find_story_choice", {}) end
function M.find_tutorial_advance() return find0("find_tutorial_advance", {}) end
function M.find_attack() return find0("find_attack", {}) end

-- ---- 回合/敌人/从者/卡牌查询 ----
function M.setup_enemy_grid() return qnum("setup_enemy_grid", {}) end
function M.enemy_grid() return qnum("enemy_grid", {}) end
function M.stage() return qnum("get_stage", {}) end
function M.stage_total() return qnum("get_stage_total", {}) end
function M.ap() return qnum("get_ap", {}) end
function M.team_index()
    local v = qnum("get_team_index", {})
    if v == nil or v < 0 then return nil end
    return v
end

function M.enemy_hp(pos) return qnum("get_enemy_hp", { pos = pos - 1 }) end
function M.enemy_hp_all() return call_v("get_enemy_hp_all", {}) end
function M.enemy_np(pos)
    local v = call_v("get_enemy_np", { pos = pos - 1 })
    if type(v) ~= "table" then return { 0, 0 } end
    return { v[1] or 0, v[2] or 0 }
end
function M.enemy_class(pos)
    local v = qnum("get_enemy_class", { pos = pos - 1 })
    if v == nil or v < 0 then return nil end
    return v
end
function M.enemy_name(pos)
    local v = call_v("get_enemy_name", { pos = pos - 1 })
    if type(v) ~= "string" then return "" end
    return (v:gsub("^%s+", ""):gsub("%s+$", ""))
end
function M.is_enemy_targeted(pos)
    local v, err = call("is_enemy_targeted", { pos = pos - 1 })
    if not v then error("battle_host is_enemy_targeted: " .. tostring(err), 2) end
    return v.v == true
end

-- 内部：pos 1..N -> pos-1
function M.field_servant_hp(pos) return qnum("get_field_servant_hp", { pos = pos - 1 }) end
function M.field_servant_np(pos) return qnum("get_field_servant_np", { pos = pos - 1 }) end

local function positions_arg(positions)
    local out = {}
    for i = 1, #positions do out[i] = positions[i] - 1 end
    return out
end
function M.field_servant_hp_list(positions)
    return call_v("get_field_servant_hp_list", { positions = positions_arg(positions) })
end
function M.field_servant_np_list(positions)
    return call_v("get_field_servant_np_list", { positions = positions_arg(positions) })
end
function M.field_servant_class_rank(pos)
    local v = qnum("get_field_servant_class_rank", { pos = pos - 1 })
    if v == nil or v < 0 then return nil end
    return v
end
function M.field_servant_id(pos, cls)
    return qnum("get_field_servant_id", { pos = pos - 1, cls = cls or -1 }) or 0
end
function M.is_servant_friend(pos)
    local v, err = call("is_servant_friend", { pos = pos - 1 })
    if not v then error("battle_host is_servant_friend: " .. tostring(err), 2) end
    return v.v == true
end
function M.is_servant_dead(pos, friend_now)
    local args = { pos = pos - 1 }
    if friend_now ~= nil then args.friend = friend_now == true end
    local v, err = call("is_servant_dead", args)
    if not v then error("battle_host is_servant_dead: " .. tostring(err), 2) end
    return v.v == true
end
function M.update_servant_watch(pos, friend_now)
    local v, err = call("update_servant_watch", { pos = pos - 1, friend = friend_now == true })
    if not v then error("battle_host update_servant_watch: " .. tostring(err), 2) end
end
function M.setup_servant_dead(friends)
    local v, err = call("setup_servant_dead", { friends = friends })
    if not v then error("battle_host setup_servant_dead: " .. tostring(err), 2) end
end

function M.card_color() return call_v("get_card_color", {}) end
function M.card_crit() return call_v("get_card_crit", {}) end
function M.card_resist() return call_v("get_card_resist", {}) end
function M.is_card_sealed() return call_v("is_card_sealed", {}) end
function M.card_group() return call_v("get_card_group", {}) end
function M.card_servant_slot(hint) return call_v("get_card_servant_slot", { hint = hint }) end

function M.is_skill_ready(pos, skill)
    local v, err = call("is_skill_ready", { pos = pos - 1, skill = skill - 1 })
    if not v then error("battle_host is_skill_ready: " .. tostring(err), 2) end
    return v.v == true
end
function M.is_hougu_ready() return call_v("is_hougu_ready", {}) end
function M.is_hougu_ready_at_cards() return call_v("is_hougu_ready_at_cards", {}) end
function M.skill_target_count() return qnum("get_skill_target_count", {}) or 0 end
function M.skill_target_columns() return call_v("get_skill_target_columns", {}) end
function M.check_skill_confirm_dialog()
    local v = call_v("check_skill_confirm_dialog", {})
    local out = {
        state = type(v.state) == "string" and v.state or "none",
        cannot_act = v.cannot_act == true,
        confirm_tok = (tonumber(v.confirm_tok) or 0) > 0 and tonumber(v.confirm_tok) or nil,
        close_tok = (tonumber(v.close_tok) or 0) > 0 and tonumber(v.close_tok) or nil,
    }
    return out
end
function M.master_menu_open()
    local v = call_v("master_menu_open", {})
    if not v.known then return nil end
    return v.open == true
end
function M.master_skill_cooldown(idx)
    local v = call_v("master_skill_cooldown", { idx = idx - 1 })
    if not v.known then return nil end
    return v.cooldown == true
end
function M.is_battle_toggle_on(roi)
    return call_v("is_battle_toggle_on", { roi = roi }) == true
end
function M.match(name, th, roi)
    local v, err = call("match", { name = name, th = th or 0, roi = roi })
    if not v then return nil, err end
    return v, nil
end
function M.tap_roi_token(tok, roi)
    local v, err = call("tap_roi", { tok = tok, roi = roi })
    if not v then return false, err end
    return true, nil
end

-- ---- 服务 ----
function M.team_get() return call_v("get_team_cache", {}) end
function M.team_update(patch)
    local v, err = call("team_update", patch)
    if not v then return false, err end
    return true, nil
end
function M.support_is_meta(id) return call_v("support_is_meta", { id = id }) == true end
function M.support_update_from_battle(args)
    local v, err = call("support_update_from_battle", args)
    if not v then return false, err end
    return true, nil
end
function M.formation_active_override(args) return call_v("formation_active_override", args) end
function M.presets_list() return call_v("presets_list", {}) end
function M.plan_read(path)
    local v = call_v("plan_read", { path = path })
    if v == nil or v == json.null then return nil end
    return v
end
function M.frame_gen()
    local v, err = call("frame_gen", {})
    if not v then return nil, err end
    return v.gen, nil
end
function M.frame_motion_cells() return qnum("frame_motion_cells", {}) or 0 end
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
    local _, err = call("log", { level = level or "info", msg = tostring(msg) })
    return err
end
function M.tech_log(level, msg)
    local _, err = call("tech_log", { level = level or "info", msg = tostring(msg) })
    return err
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
    local v, err = call("refresh", {})
    if not v then return nil, err end
    return v.gen, nil
end

-- ---- 动作 ----
local function act(name, args)
    args = args or {}
    args.name = name
    local v, err = call("act", args)
    if not v then error("battle_host act " .. tostring(name) .. ": " .. tostring(err), 2) end
    return tonumber(v.rc) or 0
end

function M.tap_detected(tok)
    if tok == nil or tok == 0 then return -1 end
    return Act.tap_detected(tok)
end
function M.tap_card(card_idx) return Act.tap_card(card_idx - 1) end
function M.tap_attack() return Act.tap_attack() end

function M.tap_back() return act("tap_back") end
function M.tap_esc() return act("tap_esc") end
function M.tap_cancel() return act("tap_cancel") end
function M.tap_attack_rect() return act("tap_attack_rect") end
function M.tap_story_dialogue() return act("tap_story_dialogue") end
function M.tap_servant_skill(pos, skill) return act("tap_servant_skill", { pos = pos - 1, skill = skill - 1 }) end
function M.tap_master_skill(idx) return act("tap_master_skill", { idx = idx }) end
function M.tap_order_skill() return act("tap_order_skill") end
function M.tap_order_slot(slot) return act("tap_order_slot", { slot = slot - 1 }) end
function M.tap_order_confirm() return act("tap_order_confirm") end
function M.tap_skill_target(col) return act("tap_skill_target", { col = col - 1 }) end
function M.tap_enemy(pos) return act("tap_enemy", { pos = pos - 1 }) end
function M.tap_np(slot) return act("tap_np", { slot = slot - 1 }) end

return M
