-- 战斗低层动作助手 + 智能模式技能/御主技能/换人/目标/宝具估算（1 基槽位）。
-- 依赖：shared.battle_host（宿主 RPC）、generated 表、纯逻辑模块 cards/planner/belief/directive。
-- 注意：本模块不 require battle.turn；turn.lua 调用 install_turn_methods 安装方法到自身元表。

local bh = require("shared.battle_host")
local cards = require("battle.cards")
local planner = require("battle.planner")
local belief_mod = require("battle.belief")
local tactical = require("battle.tactical")
local timing_mod = require("battle.timing")
local json = require("shared.json")

local servantdata = require("gen.tables.servantdata")
local skillmeta = require("gen.tables.skillmeta")
local battlemeta_tbl = require("gen.tables.battlemeta")
local mysticcode_tbl = require("gen.tables.mysticcode")

local M = {}

local active_timing = nil
local active_telemetry = nil

function M.set_runtime_timing(t)
    active_timing = type(t) == "table" and t or nil
end

function M.set_runtime_telemetry(t)
    active_telemetry = type(t) == "table" and t or nil
end

function M.tm(profile, key)
    if active_timing and active_timing[key] ~= nil then
        return active_timing[key]
    end
    return timing_mod.defaults_for(profile)[key]
end

local function inc_tel(field, delta)
    if not active_telemetry then return end
    active_telemetry[field] = (tonumber(active_telemetry[field]) or 0) + (delta or 1)
end

function M.record_telemetry_event(field, delta)
    inc_tel(field, delta)
end

-- 技能 tags 位（与 battlemeta SkillBits 0..26 对齐，复用 tactical.SB 单一来源）。
local SB = tactical.SB
local SB_OFFENSE = tactical.SB_OFFENSE -- 15
local SB_NON_DEFENSE = SB_OFFENSE + SB.np_charge + SB.np_gain + SB.star

local META_ARES = {
    id = 9001,
    name = "战神阿瑞斯 ARES",
    order_change = false,
    skills = {
        { tags = SB.atk_up + SB.debuff, charge_np = 0, cd = 5, target_kind = 2, turns = 3 },
        { tags = SB.enemy_charge_down, charge_np = 0, cd = 5, target_kind = 2, turns = 0 },
        { tags = SB.enemy_buff_remove + SB.atk_up + SB.np_charge, charge_np = 20, cd = 8, target_kind = 0, turns = 1 },
    },
}

local function has_tag(sm, mask)
    if not sm then return false end
    return bit.band(sm.tags or 0, mask) ~= 0
end

local function is_pure_defensive_or_heal(sm)
    local def = has_tag(sm, SB.survive + SB.heal)
    local off = has_tag(sm, SB_OFFENSE + SB.np_charge + SB.np_gain + SB.star)
    return def and not off
end

local function clamp(n, lo, hi)
    if n < lo then return lo end
    if n > hi then return hi end
    return n
end
M.clamp = clamp

local function sleep(ms)
    if ms and ms > 0 then Svc.sleep(math.floor(ms)) end
end
M.sleep = sleep

local function cancelled()
    return Svc.cancelled() ~= 0
end
M.cancelled = cancelled

local function log(level, msg)
    bh.log(level, msg)
end

local function tech_log(level, msg)
    bh.tech_log(level, msg)
end

local function fmt(f, ...)
    local ok, s = pcall(string.format, f, ...)
    if ok then return s end
    return tostring(f)
end

-- 前向声明（供 install_turn_methods 内方法引用；Lua 局部函数须先声明作用域）。
local classify_advantage
local count_alive
local max_alive_hp
local highest_alive
local lowest_alive
local replace_state

local function logf(level, f, ...) log(level, fmt(f, ...)) end
local function tech_logf(level, f, ...) tech_log(level, fmt(f, ...)) end
M.log = log
M.tech_log = tech_log
M.logf = logf
M.tech_logf = tech_logf
M.fmt = fmt

local function refresh_or_log()
    local gen, err = bh.refresh()
    if not gen then
        tech_logf("warn", "截图失败: %s", tostring(err or "RefreshFailed"))
        return false
    end
    return true
end
M.refresh_or_log = refresh_or_log

function M.np_dmg_scale(lv)
    if lv == 2 then return 1.33 end
    if lv == 3 then return 1.50 end
    if lv == 4 then return 1.58 end
    if lv == 5 then return 1.67 end
    return 1.00
end

function M.skill_dmg_scale(sk)
    local sum = (sk[1] or 0) + (sk[2] or 0) + (sk[3] or 0)
    if sum == 0 then return 1.0 end
    local avg = sum / 3.0
    return clamp(0.78 + 0.022 * avg, 0.78, 1.0)
end

--- 逻辑槽位（1..3）→ 当前实际可点击友方目标列（0 基，与 tapSkillTarget col_idx 一致）。
function M.target_column_for_active(active, slot)
    local any = false
    for i = 1, 3 do if active[i] then any = true end end
    if not any then return 0 end
    local target = slot
    if type(target) ~= "number" or target < 1 or target > 3 or not active[target] then
        target = 1
        for i = 1, 3 do
            if active[i] then target = i break end
        end
    end
    local col = 0
    for i = 1, target - 1 do
        if active[i] then col = col + 1 end
    end
    return col
end

function M.stage_gate(skill_stage, stage_total, stage, stage_turn_of_skill, stage_turn)
    local left = math.min(skill_stage, stage_total) * 256 + math.max(0, stage_turn_of_skill)
    local right = stage * 256 + stage_turn
    return left <= right
end

function M.lookup_servant(id)
    if type(id) ~= "number" or id <= 0 then return nil end
    return servantdata[id]
end
function M.lookup_meta(id)
    if type(id) ~= "number" or id <= 0 then return nil end
    return skillmeta[id]
end
function M.lookup_battle_meta(id)
    if type(id) ~= "number" or id <= 0 then return nil end
    return battlemeta_tbl[id]
end
function M.lookup_mystic_code(id)
    if type(id) ~= "number" or id <= 0 then return nil end
    return mysticcode_tbl[id]
end

-- ---------------------------------------------------------------- 动作助手

function M.tap_attack()
    local tok = bh.find_attack()
    if tok ~= 0 then
        return bh.tap_detected(tok) == 0
    end
    return bh.tap_attack_rect() == 0
end

function M.close_enemy_status_popup()
    local tok = bh.find_enemy_status_close()
    if tok ~= 0 then
        tech_log("warn", "检测到状态弹窗（敌方状态变化/从者状态），点击识别叉号关闭")
        bh.tap_detected(tok)
        sleep(120)
        return true
    end
    return false
end

--- 幂等选择敌方目标（1 基 pos；蓝框已选中禁止重复点击）。
function M.ensure_enemy_targeted(pos)
    local grid = bh.enemy_grid()
    if grid == 2 then
        if pos < 1 or pos > 6 then return false end
    else
        if pos < 1 or pos > 3 then return false end
    end
    if M.close_enemy_status_popup() then
        refresh_or_log()
        if bh.is_enemy_targeted(pos) then
            logf("debug", "敌位%d已在选中态（蓝框），跳过点击", pos)
            return true
        end
    end
    if bh.is_enemy_targeted(pos) then
        logf("debug", "敌位%d已选中（蓝框），跳过点击", pos)
        return true
    end
    local rc = bh.tap_enemy(pos)
    if rc ~= 0 then
        tech_logf("warn", "敌位%d点击被宿主拒绝 rc=%d（不重复点击）", pos, rc)
        return false
    end
    local polls = 0
    while polls < 6 and not cancelled() do
        sleep(polls == 0 and 90 or 55)
        refresh_or_log()
        if bh.is_enemy_targeted(pos) then
            logf("debug", "敌位%d选中已确认（蓝框）", pos)
            return true
        end
        if polls == 0 or polls == 2 then
            local tok = bh.find_enemy_status_close()
            if tok ~= 0 then
                tech_logf("warn", "选择敌位%d时误触状态变化详细弹窗，已关闭（不重复点击）", pos)
                bh.tap_detected(tok)
                sleep(100)
                refresh_or_log()
                return bh.is_enemy_targeted(pos)
            end
        end
        polls = polls + 1
    end
    tech_logf("warn", "点击敌位%d后未确认蓝框选中态，沿用当前目标（不重复点击）", pos)
    return false
end

--- 技能选目标点击（col0 为 0 基列号，与 detect 列组序一致）。
function M.tap_skill_target(col0)
    if not bh.has_skill_selection_overlay() then
        tech_log("warn", "技能选目标未检测到「请选择对象」覆盖层，放弃点击（fail-closed）")
        return false
    end
    local centers = bh.skill_target_columns()
    local n = #centers
    if n == 0 then return false end
    local idx = math.min(n - 1, math.max(0, col0 or 0))
    local cx = centers[idx + 1]
    local cy = 320 + math.floor(227 / 2)
    tech_logf("debug", "技能选目标点击 列%d/%d 屏幕(%d,%d)", idx + 1, n, cx, cy)
    local rc = bh.tap_skill_target(idx + 1)
    return rc == 0
end

--- 只点击实际选中的牌/宝具（最多 3 张），seq 为 '1'..'5' / '6'..'8' 字符串。
function M.tap_selected_only(seq, profile)
    local pick_delay = M.tm(profile, "card_pick_delay_ms")
    local tail_delay = M.tm(profile, "card_tail_delay_ms")
    for i = 1, #seq do
        local c = string.sub(seq, i, i)
        local b = string.byte(c)
        if b and b >= 49 and b <= 53 then
            bh.tap_card(b - 48)
        elseif b and b >= 54 and b <= 56 then
            bh.tap_np(b - 53)
        end
        if i < #seq then
            sleep(pick_delay)
        elseif tail_delay > 0 then
            sleep(tail_delay)
        end
    end
end

function M.accelerate_skill_anim(profile)
    local gap = M.tm(profile, "skill_anim_gap_ms")
    bh.tap_back()
    sleep(gap)
    bh.tap_back()
end

--- 处理技能确认弹窗/禁用叉号/施放失败弹窗（pos/skill 为 1 基展示号）。
function M.handle_skill_modal_or_failure(profile, pos, skill, cd_row)
    local dlg = bh.check_skill_confirm_dialog()
    if dlg.state == "confirm" then
        if dlg.confirm_tok then
            bh.tap_detected(dlg.confirm_tok)
            sleep(profile == "fast" and 120 or 200)
            refresh_or_log()
        end
    elseif dlg.state == "already_used" then
        if dlg.close_tok then
            bh.tap_detected(dlg.close_tok)
            sleep(120)
            refresh_or_log()
        end
        if cd_row then
            if dlg.cannot_act then
                cd_row[1] = 1
                cd_row[2] = 1
                cd_row[3] = 1
                tech_logf("warn", "从者%d处于无法行动状态，本回合跳过其余技能", pos)
            else
                cd_row[skill] = 1
            end
        end
        return true
    end
    local modal_tok = bh.find_skill_modal_close()
    if modal_tok ~= 0 then
        tech_logf("warn", "从者%d技能%d不可用(X)，关闭弹窗", pos, skill)
        inc_tel("unexpected_modal", 1)
        bh.tap_detected(modal_tok)
        sleep(120)
        refresh_or_log()
        if cd_row then cd_row[skill] = 1 end
        return true
    end
    if bh.is_skill_cast_failed() then
        tech_logf("warn", "从者%d技能%d施放失败", pos, skill)
        inc_tel("unexpected_modal", 1)
        if cd_row then cd_row[skill] = 1 end
        bh.tap_cancel()
        sleep(120)
        refresh_or_log()
        return true
    end
    return false
end

--- 等待攻击按钮回到视野，并处理延迟弹窗（绝不带弹窗退出）。
function M.wait_turn_begin_fast(profile)
    local poll = M.tm(profile, "wait_turn_poll_ms")
    local settle = profile == "fast" and 0 or 30
    sleep(M.tm(profile, "wait_turn_init_ms"))
    local ticks = 0
    while ticks < 300 and not cancelled() do
        local ok = refresh_or_log()
        if not ok then
            sleep(poll)
        else
            local handled = false
            local dlg = bh.check_skill_confirm_dialog()
            if dlg.state == "confirm" then
                if dlg.confirm_tok then
                    bh.tap_detected(dlg.confirm_tok)
                    sleep(95)
                    M.accelerate_skill_anim(profile)
                    handled = true
                end
            elseif dlg.state == "already_used" then
                if dlg.close_tok then
                    bh.tap_detected(dlg.close_tok)
                    sleep(110)
                    handled = true
                end
            end
            if not handled then
                local tok = bh.find_skill_modal_close()
                if tok ~= 0 then
                    bh.tap_detected(tok)
                    sleep(110)
                    handled = true
                end
            end
            if not handled then
                local tok = bh.find_enemy_status_close()
                if tok ~= 0 then
                    tech_log("warn", "等待回合界面期间检测到状态弹窗（敌方状态变化/从者状态），点击叉号关闭")
                    bh.tap_detected(tok)
                    sleep(110)
                    handled = true
                end
            end
            if not handled then
                if bh.is_turn_begin() then break end
                if ticks > 0 and ticks % 3 == 0 then
                    bh.tap_back()
                end
                sleep(poll)
            end
        end
        ticks = ticks + 1
    end
    if settle > 0 then sleep(settle) end
end

--- 点完 Attack 后动态等待指令卡入场。返回 visible, tries。
function M.wait_command_cards_with_tries(profile)
    sleep(M.tm(profile, "wait_cards_init_ms"))
    local poll = M.tm(profile, "wait_cards_poll_ms")
    local tries = 0
    local visible = false
    local attack_retaps = 0
    while tries < 30 and not cancelled() do
        refresh_or_log()
        if bh.are_command_cards_visible() then
            visible = true
            break
        end
        if tries >= 10 and tries % 10 == 0 and attack_retaps < 2 and bh.is_turn_begin() then
            tech_log("warn", "等待选卡期间仍在回合开始界面，重点攻击")
            M.tap_attack()
            attack_retaps = attack_retaps + 1
            inc_tel("attack_retaps", 1)
        end
        local skipped = false
        if tries % 4 == 0 then
            local tok = bh.find_enemy_status_close()
            if tok ~= 0 then
                tech_log("warn", "检测到状态弹窗（敌方状态变化/从者状态），关闭后继续等选卡")
                bh.tap_detected(tok)
                inc_tel("unexpected_modal", 1)
                sleep(100)
                skipped = true
            end
        end
        if not skipped then sleep(poll) end
        tries = tries + 1
    end
    local tries_out = tries + 1
    if not visible then return false, tries_out end
    sleep(M.tm(profile, "wait_cards_settle_ms"))
    refresh_or_log()
    return bh.are_command_cards_visible(), tries_out
end

--- 点击攻击并确认进入选卡；被延迟弹窗拦截时先关弹窗重试一次。
function M.enter_command_cards_with_tries(profile)
    M.tap_attack()
    local ok, tries = M.wait_command_cards_with_tries(profile)
    if ok then return true, tries end
    refresh_or_log()
    local dlg = bh.check_skill_confirm_dialog()
    if dlg.state == "already_used" then
        if dlg.close_tok then
            bh.tap_detected(dlg.close_tok)
            sleep(140)
            refresh_or_log()
        end
    else
        local tok = bh.find_skill_modal_close()
        if tok ~= 0 then
            bh.tap_detected(tok)
            sleep(140)
            refresh_or_log()
        end
    end
    if bh.is_turn_begin() then
        M.tap_attack()
        local ok2, tries2 = M.wait_command_cards_with_tries(profile)
        if ok2 then return true, tries2 end
        tries = tries2 or tries
    end
    tech_log("warn", "未能进入选卡界面，跳过本拍选卡交由主循环恢复")
    return false, tries or 0
end

function M.enter_command_cards(profile)
    local ok = M.enter_command_cards_with_tries(profile)
    return ok
end

--- 若本会话尚未核对战斗菜单，打开并应用最优加速配置。
function M.ensure_battle_settings_optimal()
    local tc = bh.team_get()
    if tc.battle_settings_ok then return end
    local menu_tok = bh.find_battle_menu_btn()
    if menu_tok == 0 then return end
    bh.tap_detected(menu_tok)
    sleep(240)
    local close_tok = 0
    local tries = 0
    while tries < 14 and not cancelled() do
        refresh_or_log()
        local tok = bh.find_battle_menu_close()
        if tok ~= 0 then
            close_tok = tok
            break
        end
        sleep(150)
        tries = tries + 1
    end
    if close_tok == 0 then
        local cross_tok = bh.find_top_right_cross()
        if cross_tok ~= 0 then
            log("warn", "未能确认「战斗菜单」标题，但检测到关闭叉号，尝试关闭菜单")
            bh.tap_detected(cross_tok)
            local ct = 0
            while ct < 8 and not cancelled() do
                sleep(120)
                refresh_or_log()
                if bh.find_top_right_cross() == 0 then break end
                if ct == 2 then
                    local c2 = bh.find_top_right_cross()
                    if c2 ~= 0 then bh.tap_detected(c2) end
                end
                ct = ct + 1
            end
        else
            log("warn", "未能确认打开「战斗菜单」，跳过本次战斗设置调整")
        end
        bh.team_update({ battle_settings_ok = true })
        return
    end
    local rules = {
        { name = "技能使用确认", label = "battle/setting_skill", label_roi = { x = 650, y = 340, w = 240, h = 80 }, btn_roi = { x = 875, y = 360, w = 46, h = 40 }, want_on = false },
        { name = "宝具动画匀速", label = "battle/setting_np", label_roi = { x = 900, y = 340, w = 220, h = 80 }, btn_roi = { x = 1105, y = 360, w = 46, h = 40 }, want_on = false },
        { name = "缩短敌人消失时间", label = "battle/setting_shorten", label_roi = { x = 620, y = 405, w = 270, h = 80 }, btn_roi = { x = 875, y = 425, w = 46, h = 40 }, want_on = true },
    }
    local changed = false
    local verified_any = false
    for _, rule in ipairs(rules) do
        local hit, err = bh.match(rule.label, 0.10, rule.label_roi)
        if hit and hit.found then
            verified_any = true
            local cur_on = bh.is_battle_toggle_on(rule.btn_roi)
            if cur_on ~= rule.want_on then
                local ok = bh.tap_roi_token(hit.tok, rule.btn_roi)
                if ok then
                    sleep(180)
                    changed = true
                    logf("info", "战斗设置已调整：%s -> %s", rule.name, rule.want_on and "开" or "关")
                else
                    tech_logf("warn", "战斗设置切换点击失败（%s）", rule.name)
                end
            end
        elseif err then
            tech_logf("warn", "battle: setting label match %s 失败: %s", rule.label, tostring(err))
        end
    end
    if changed then refresh_or_log() end
    if verified_any then
        log("info", "战斗设置核对完成（技能使用确认=关, 宝具动画匀速=关, 缩短敌人消失时间=开）")
    else
        log("warn", "战斗菜单已打开但三行设置标签模板均未命中（保留原设置）")
    end
    local close_now = bh.find_battle_menu_close()
    if close_now == 0 then close_now = close_tok end
    bh.tap_detected(close_now)
    sleep(160)
    local close_tries = 0
    while close_tries < 10 and not cancelled() do
        refresh_or_log()
        if bh.find_battle_menu_close() == 0 and bh.is_turn_begin() then break end
        if close_tries == 2 then
            local ctok = bh.find_battle_menu_close()
            if ctok ~= 0 then bh.tap_detected(ctok) end
        end
        sleep(120)
        close_tries = close_tries + 1
    end
    bh.team_update({ battle_settings_ok = true })
end

--- 选卡界面检查并确保 2x 战斗倍速（owner 带 speed_checked 字段）。
function M.ensure_battle_speed_2x(profile, owner)
    if owner.speed_checked then return end
    owner.speed_checked = true
    if bh.is_battle_speed_2x() then return end
    local tok = bh.find_battle_speed_1x()
    if tok == 0 then return end
    bh.tap_detected(tok)
    log("info", "检测到 1x 战斗倍速，切换为 2x")
    sleep(400)
    refresh_or_log()
    if not bh.is_battle_speed_2x() then
        tech_log("warn", "倍速切换后仍未确认 2x，本回合不再补点（避免把 2x 反向切回 1x）")
        return
    end
    log("info", "倍速已确认为 2x，标记下一回合复查战斗设置")
    local tc = bh.team_get()
    if tc.battle_settings_ok then
        bh.team_update({ battle_settings_ok = false })
    end
end

--- 评分选卡（Classic 无宝具分支 / Plan 回落共用）。
function M.score_and_tap_cards(profile)
    local colors = bh.card_color()
    local resists = bh.card_resist()
    local crits = bh.card_crit()
    local sealed = bh.is_card_sealed()
    local groups = bh.card_group()
    local inputs = {}
    for i = 1, 5 do
        inputs[i] = {
            color = colors[i] or 0,
            resist = resists[i] or 0,
            crit_stars = crits[i] or 0,
            sealed = sealed[i] == true,
            group = groups[i] or 0,
        }
    end
    local combo = cards.choose(inputs)
    tech_logf("info", "选卡 %d%d%d", combo[1], combo[2], combo[3])
    local pick_delay = M.tm(profile, "card_pick_delay_ms")
    for i = 1, #combo do
        bh.tap_card(combo[i])
        if i < #combo then sleep(pick_delay) end
    end
    sleep(M.tm(profile, "card_tail_delay_ms"))
end

--- 选卡停滞兜底补选（只点普通指令卡）。
function M.recover_card_selection(profile, attempt)
    local colors = bh.card_color()
    local resists = bh.card_resist()
    local crits = bh.card_crit()
    local sealed = bh.is_card_sealed()
    local groups = bh.card_group()
    local inputs = {}
    for i = 1, 5 do
        inputs[i] = {
            color = colors[i] or 0,
            resist = resists[i] or 0,
            crit_stars = crits[i] or 0,
            sealed = sealed[i] == true,
            group = groups[i] or 0,
        }
    end
    local combo = cards.choose(inputs)
    local gap = profile == "fast" and 110 or 180
    if attempt == 0 then
        tech_logf("info", "选卡兜底补选 %d%d%d", combo[1], combo[2], combo[3])
        for i = 1, #combo do
            bh.tap_card(combo[i])
            if i < #combo then sleep(gap) end
        end
    else
        tech_log("info", "选卡兜底补全剩余普通卡")
        local used = { false, false, false, false, false }
        for i = 1, #combo do used[combo[i]] = true end
        for idx = 1, 5 do
            if not used[idx] then
                bh.tap_card(idx)
                sleep(gap)
            end
        end
        for i = 1, #combo do
            bh.tap_card(combo[i])
            sleep(gap)
        end
    end
    sleep(profile == "fast" and 60 or 100)
end

function M.cancel_skill_option_menu()
    bh.tap_back()
    sleep(140)
    refresh_or_log()
    if bh.has_skill_option_menu() then
        bh.tap_back()
        sleep(160)
        refresh_or_log()
    end
end

-- ---------------------------------------------------------------- Turn 方法安装

--- 将 Turn 的技能/目标/估算方法安装到 Turn 元表（1 基槽位/敌位）。
function M.install_turn_methods(Turn)
    function Turn:metaOf(pos)
        local id = self.servant_id[pos]
        return id ~= 0 and skillmeta[id] or nil
    end
    function Turn:rowOf(pos)
        local id = self.servant_id[pos]
        return id ~= 0 and servantdata[id] or nil
    end
    function Turn:battleMetaOf(pos)
        local id = self.servant_id[pos]
        return id ~= 0 and battlemeta_tbl[id] or nil
    end
    function Turn:npTypeOf(pos)
        local m = self:metaOf(pos)
        if m then return m.np_type or 1 end
        local r = self:rowOf(pos)
        if r and r.np then return clamp(r.np[1] or 0, 0, 2) end
        return 1
    end
    function Turn:npColorOf(pos)
        local m = self:metaOf(pos)
        if m then return m.np_color or 0 end
        local r = self:rowOf(pos)
        if r and r.np then return clamp(r.np[2] or 0, 0, 2) end
        return 2
    end
    function Turn:atkOf(pos)
        local m = self:metaOf(pos)
        if m then return m.atk or 10000 end
        return 10000
    end
    function Turn:slotActive(pos)
        return self.servant_id[pos] ~= 0 or self.servant_class[pos] >= 0
    end
    function Turn:currentMysticCode()
        if self.directive.limited_mystic_code == "ares" then return META_ARES end
        local tc = bh.team_get()
        local mc_id = tc and tc.mystic_code_id or 0
        if mc_id <= 0 then return nil end
        return mysticcode_tbl[mc_id]
    end
    function Turn:allyTargetColumn(slot)
        local active = { self:slotActive(1), self:slotActive(2), self:slotActive(3) }
        return M.target_column_for_active(active, slot)
    end
    function Turn:activeFrontCount()
        local n = 0
        for i = 1, 3 do if self:slotActive(i) then n = n + 1 end end
        return n
    end
    function Turn:effectiveChargeAmt(pos, skill, base_np)
        local amount = base_np
        local bm = self:battleMetaOf(pos)
        if bm and bm.skills and bm.skills[skill] then
            local bp = bm.skills[skill].charge_np or 0
            if bp > 0 then amount = bp end
        end
        if amount <= 0 then return 0 end
        local lv = self.servant_skill_lv[pos][skill] or 0
        if lv >= 1 and lv < 10 then
            return math.floor(amount * (lv + 8) / 18)
        end
        return amount
    end

    function Turn:ensureServantHp(st)
        if st.hp_scanned then return end
        st.hp_scanned = true
        local positions = {}
        for i = 1, 3 do
            if self:slotActive(i) then positions[#positions + 1] = i end
        end
        if #positions > 0 then
            local hp_all = bh.field_servant_hp_list(positions)
            for _, i in ipairs(positions) do
                st.hp[i] = hp_all[i] or 0
            end
        end
    end

    function Turn:ensureEnemyNpFull(st)
        if st.enemy_np_scanned then return end
        st.enemy_np_scanned = true
        local max_slots = bh.enemy_grid() == 2 and 6 or 3
        for i = 1, max_slots do
            if st.hp_readable and self.enemy_hp[i] <= 0 then goto continue_e end
            local en = (self.enemy_np_cache and self.enemy_np_cache[i]) or bh.enemy_np(i)
            local cur = tonumber(en[1]) or 0
            local mx = tonumber(en[2]) or 0
            if mx > 0 and cur >= mx then
                st.enemy_np_full = true
                return
            end
            ::continue_e::
        end
    end

    function Turn:bestAdvantageForServant(pos, st)
        local atk_cls = self.servant_class[pos]
        if atk_cls < 0 then return 1.0 end
        local atk_id = self.servant_id[pos] or 0
        local phase = self.directive and self.directive.enemy_phase or 0
        local sum_adv = 0.0
        local count = 0
        local max_hp = -1
        local boss_adv = 1.0
        local max_slots = bh.enemy_grid() == 2 and 6 or 3
        for e = 1, max_slots do
            if st.hp_readable and self.enemy_hp[e] <= 0 then goto continue_adv end
            local ec = self.enemy_class[e]
            if ec < 0 then goto continue_adv end
            local adv = M.class_advantage_for_servant(atk_cls, ec, atk_id, phase)
            sum_adv = sum_adv + adv
            count = count + 1
            if self.enemy_hp[e] > max_hp then
                max_hp = self.enemy_hp[e]
                boss_adv = adv
            end
            ::continue_adv::
        end
        if count == 0 then return 1.0 end
        if self:npTypeOf(pos) == 0 then return boss_adv end
        return sum_adv / count
    end

    function Turn:npMultiplierPct(pos)
        local bm = self:battleMetaOf(pos)
        if not bm then return 0 end
        local m1 = bm.np_mult1 or 0
        local m5 = bm.np_mult5 or 0
        if m1 <= 0 then return 0 end
        local lv = clamp(self.servant_np_lv[pos] or 1, 1, 5)
        if lv <= 1 or m5 <= m1 then return m1 end
        if lv >= 5 then return m5 end
        local ratio = (M.np_dmg_scale(lv) - 1.0) / (M.np_dmg_scale(5) - 1.0)
        return math.floor((m1 + (m5 - m1) * clamp(ratio, 0.0, 1.0)) + 0.5)
    end

    function Turn:estAoeNpDmg(pos, conservative)
        local atk_f = math.max(6000, self:atkOf(pos)) / 10000.0
        local adv_sum = 0.0
        local count = 0
        local max_slots = bh.enemy_grid() == 2 and 6 or 3
        local atk_id = self.servant_id[pos] or 0
        local phase = self.directive and self.directive.enemy_phase or 0
        for e = 1, max_slots do
            if self.enemy_hp[e] <= 0 then goto continue_aoe end
            local ec = self.enemy_class[e]
            if ec >= 0 then
                adv_sum = adv_sum + M.class_advantage_for_servant(self.servant_class[pos], ec, atk_id, phase)
                count = count + 1
            end
            ::continue_aoe::
        end
        local avg_adv = count > 0 and (adv_sum / count) or 1.0
        local sk_m = M.skill_dmg_scale(self.servant_skill_lv[pos])
        local mult = self:npMultiplierPct(pos)
        if mult > 0 then
            return planner.estimate_np_damage_detailed(
                self:atkOf(pos), mult, self:npColorOf(pos), self.servant_class[pos],
                avg_adv, sk_m, belief_mod.offense_buff_bonus(self.belief, pos - 1, self.total_turn), conservative
            )
        end
        local base = conservative and 16000.0 or 22000.0
        local np_m = M.np_dmg_scale(self.servant_np_lv[pos] or 1)
        return math.floor(base * avg_adv * atk_f * np_m * sk_m + 0.5)
    end

    function Turn:estSingleNpDmg(pos, target_pos, conservative)
        local atk_f = math.max(6000, self:atkOf(pos)) / 10000.0
        local adv = M.class_advantage_for_servant(
            self.servant_class[pos], self.enemy_class[target_pos],
            self.servant_id[pos] or 0, self.directive and self.directive.enemy_phase or 0
        )
        local sk_m = M.skill_dmg_scale(self.servant_skill_lv[pos])
        local mult = self:npMultiplierPct(pos)
        if mult > 0 then
            return planner.estimate_np_damage_detailed(
                self:atkOf(pos), mult, self:npColorOf(pos), self.servant_class[pos],
                adv, sk_m, belief_mod.offense_buff_bonus(self.belief, pos - 1, self.total_turn), conservative
            )
        end
        local base = conservative and 34000.0 or 46000.0
        local np_m = M.np_dmg_scale(self.servant_np_lv[pos] or 1)
        return math.floor(base * adv * atk_f * np_m * sk_m + 0.5)
    end

    function Turn:hasNonImmortalAlive(hp)
        local max_slots = bh.enemy_grid() == 2 and 6 or 3
        for e = 1, max_slots do
            if (hp[e] or 0) > 0 and not self.immortal_mask[e] then return true end
        end
        return false
    end

    function Turn:enemyDangerRatings(hp)
        local danger = { 0, 0, 0, 0, 0, 0 }
        if count_alive(hp) < 2 then return danger end
        if not (self.directive.focus_danger_np or self.directive.force_safe or self.profile == "safe") then
            return danger
        end
        local max_slots = bh.enemy_grid() == 2 and 6 or 3
        for e = 1, max_slots do
            if (hp[e] or 0) <= 0 then goto continue_dng end
            local en = bh.enemy_np(e)
            if en[2] > 0 then
                if en[1] >= en[2] then
                    danger[e] = 2
                elseif en[1] + 1 == en[2] then
                    danger[e] = 1
                end
            end
            ::continue_dng::
        end
        return danger
    end

    function Turn:bestSingleNpTarget(pos, hp, danger)
        local max_slots = bh.enemy_grid() == 2 and 6 or 3
        local skip_immortal = self:hasNonImmortalAlive(hp)
        local best_e = nil
        local best_score = -1
        for e = 1, max_slots do
            if (hp[e] or 0) <= 0 or (skip_immortal and self.immortal_mask[e]) then goto continue_bs end
            local dmg = self:estSingleNpDmg(pos, e, false)
            local sc = dmg
            if dmg * 11 >= hp[e] * 10 then
                sc = sc + 24000 + math.floor(hp[e] / 20)
            end
            if danger[e] >= 2 then sc = sc + 12000
            elseif danger[e] == 1 then sc = sc + 4000 end
            if sc > best_score then
                best_score = sc
                best_e = e
            end
            ::continue_bs::
        end
        return best_e
    end

    function Turn:bestTargetSlot(hp, st_carrier, danger)
        local max_slots = bh.enemy_grid() == 2 and 6 or 3
        local skip_immortal = self:hasNonImmortalAlive(hp) and not self.directive.focus_immortal_for_guts
        local max_hp = math.max(1, max_alive_hp(hp, 6))
        if st_carrier then
            if self.directive.target_mode ~= "adds_first" and self.directive.target_mode ~= "focus_boss_first" then
                local e = self:bestSingleNpTarget(st_carrier, hp, danger)
                if e then return e end
            end
        end
        local best_tgt = nil
        local best_sc = -1e9
        for e = 1, max_slots do
            if (hp[e] or 0) <= 0 or (skip_immortal and self.immortal_mask[e]) then goto continue_bt end
            local ec = self.enemy_class[e]
            local carry_adv = 1.0
            local team_adv = 0.0
            local team_n = 0
            local phase = self.directive and self.directive.enemy_phase or 0
            for p = 1, 3 do
                if not self:slotActive(p) or self.servant_class[p] < 0 or ec < 0 then goto continue_p end
                local adv = M.class_advantage_for_servant(self.servant_class[p], ec, self.servant_id[p] or 0, phase)
                if p == self.main_carry then carry_adv = adv end
                team_adv = team_adv + adv
                team_n = team_n + 1
                ::continue_p::
            end
            local avg_adv = team_n > 0 and (team_adv / team_n) or 1.0
            local hp_ratio = hp[e] / max_hp
            local danger_bonus = danger[e] >= 2 and 42.0 or (danger[e] == 1 and 16.0 or 0.0)
            local tm = self.directive.target_mode
            local sc
            if tm == "adds_first" then
                sc = (1.0 - hp_ratio) * 60.0 + carry_adv * 16.0 + danger_bonus * 0.4
            elseif tm == "focus_boss_first" then
                sc = hp_ratio * 55.0 + carry_adv * 22.0 + danger_bonus * 0.5
            elseif tm == "multi_class_sweep" then
                sc = 88.0 * carry_adv + 10.0 * avg_adv + hp_ratio * 20.0 + danger_bonus * 0.9
            elseif tm == "rush_break" then
                sc = 46.0 * carry_adv + hp_ratio * 42.0 + danger_bonus * 0.7
            else
                sc = 35.0 * carry_adv + 12.0 * avg_adv + 24.0 * (1.0 - hp_ratio) + danger_bonus
            end
            sc = sc + M.enemy_name_priority_bonus(self, e)
            if self.directive.focus_immortal_for_guts and self.immortal_mask[e] then
                sc = sc + 120.0
            end
            if sc > best_sc then
                best_sc = sc
                best_tgt = e
            end
            ::continue_bt::
        end
        if best_sc > -1e8 then return best_tgt end
        return highest_alive(hp, 6) or 1
    end

    function Turn:findShielderSlot()
        for i = 1, 3 do
            if self:slotActive(i) and self.servant_class[i] == 0 then return i end
        end
        return nil
    end

    function Turn:minAllyHpSlot(st)
        local best_slot = self.main_carry
        local best_hp = 999999
        for j = 1, 3 do
            if self:slotActive(j) and st.hp[j] < best_hp then
                best_hp = st.hp[j]
                best_slot = j
            end
        end
        return { slot = best_slot, hp = best_hp }
    end

    function Turn:effectiveChargeAmtForMc(base)
        return base
    end

    function Turn:pickAllyForBattery(caster, charge_amt, st, allow_full_if_boss)
        local best_j = nil
        local best_score = -9999.0
        local charge_f = math.max(10, charge_amt)
        for j = 1, 3 do
            if not self:slotActive(j) then goto continue_pb end
            local np_t = self:npTypeOf(j)
            local sc = 0.0
            if st.np[j] >= 100 then
                if not allow_full_if_boss then goto continue_pb end
                sc = sc - 60.0
            elseif st.np[j] + charge_f >= 100 then
                sc = sc + 60.0
            else
                sc = sc + st.np[j] * 0.35
            end
            if j == self.main_carry then sc = sc + 45.0 end
            local is_support_dps = self.directive.support_main_dps == true and bh.is_servant_friend(j)
            if is_support_dps then
                -- 助战主 DPS 即使宝具是支援型（如超人俄里翁自强化宝具）也要优先吃充能。
                sc = sc + 25.0
            elseif np_t == 2 then
                if self.profile == "fast" and ((not st.is_final_wave) or charge_amt >= 30) then
                    sc = sc - 120.0
                else
                    sc = sc - 40.0
                end
            elseif np_t == 1 and st.enemy_alive >= 2 then
                sc = sc + 25.0
            elseif np_t == 0 and (st.enemy_alive <= 1 or st.enemy_hp_max >= 55000) then
                sc = sc + 25.0
            end
            if j == caster then sc = sc - 2.0 end
            if sc > best_score then
                best_score = sc
                best_j = j
            end
            ::continue_pb::
        end
        return best_j
    end

    function Turn:isHoldingNp()
        local hold = self.directive.hold_np_turns or 0
        return hold > 0 and self.total_turn <= hold
    end

    function Turn:hasReadyAttackNp(st)
        -- hold_np_turns 生效的回合不把宝具视为“本回合可用”，
        -- 让 sync_buff_with_np 跳过 1 回合增伤/充能技能，避免在留 NP 回合浪费。
        if self:isHoldingNp() then return false end
        for i = 1, 3 do
            if self:slotActive(i) and st.np[i] >= 100 then
                if self:npTypeOf(i) ~= 2 then return true end
                -- 助战主 DPS 即使宝具是支援型（自强化/功能宝具），满 NP 也视为输出窗口。
                if self.directive.support_main_dps and bh.is_servant_friend(i) then return true end
            end
        end
        return false
    end

    function Turn:anyDpsNeedsNp(st)
        for i = 1, 3 do
            if self:slotActive(i) and st.np[i] < 100 then
                if self:npTypeOf(i) ~= 2 then return true end
                if self.directive.support_main_dps and bh.is_servant_friend(i) then return true end
            end
        end
        return false
    end

    function Turn:canReadyAoeClearWave(st)
        if not st.hp_readable or st.enemy_hp_max <= 0 then return false end
        for i = 1, 3 do
            if not self:slotActive(i) or st.np[i] < 100 then goto continue_cr end
            if self:npTypeOf(i) ~= 1 then goto continue_cr end
            if self:estAoeNpDmg(i, true) >= st.enemy_hp_max then return true end
            ::continue_cr::
        end
        return false
    end

    function Turn:decideSkillCastLegacy(pos, typ, par, st, enemy_easy, is_boss_wave)
        if typ == 1 then
            if self.profile == "fast" and enemy_easy and st.waves_left >= 2 then return nil end
            return pos
        elseif typ == 2 then
            local np = { st.np[1], st.np[2], st.np[3] }
            if par == 0 then
                if self:anyDpsNeedsNp(st) then return 1 end
            elseif par == 1 then
                if self.profile == "fast" and enemy_easy and self:hasReadyAttackNp(st) then return nil end
                local tgt = self:pickAllyForBattery(pos, 30, st, false)
                if tgt then return tgt end
            elseif par == 2 then
                np[pos] = 100
                if np[1] < 100 or np[2] < 100 or np[3] < 100 then return 1 end
            elseif par == 3 or par == 4 then
                if st.stage_turn <= 1 and not enemy_easy then return 1 end
            elseif par == 5 then
                if np[pos] < 100 and not (self.profile == "fast" and enemy_easy and self:hasReadyAttackNp(st)) then
                    return pos
                end
            else
                return 1
            end
            return nil
        elseif typ == 3 then
            if par == 0 or par == 3 or par == 4 then
                if st.np[1] >= 100 or st.np[2] >= 100 or st.np[3] >= 100 then return 1 end
            elseif par == 1 then
                if st.np[self.main_carry] >= 100 then return self.main_carry end
                local tgt = 1
                for i = 1, 3 do
                    if st.np[i] > st.np[tgt] then tgt = i end
                end
                if st.np[tgt] >= 100 then return tgt end
            elseif par == 2 then
                for i = 1, 3 do
                    if i ~= pos and st.np[i] >= 100 then return 1 end
                end
            elseif par == 5 then
                if st.np[pos] >= 100 then return pos end
            else
                return 1
            end
            return nil
        elseif typ == 4 or typ == 5 or typ == 6 then
            if self.profile == "fast" and enemy_easy and not st.is_final_wave then return nil end
            return self.main_carry
        elseif typ == 7 then
            self:ensureServantHp(st)
            local thresh = self.profile == "fast" and 2800 or 6600
            if par == 0 then
                if st.hp[1] < thresh or st.hp[2] < thresh or st.hp[3] < thresh then return 1 end
            elseif par == 1 then
                local tgt = 1
                for i = 1, 3 do
                    if st.hp[i] < st.hp[tgt] then tgt = i end
                end
                if st.hp[tgt] < thresh then return tgt end
            elseif par == 2 then
                for i = 1, 3 do
                    if i ~= pos and st.hp[i] < thresh then return 1 end
                end
            elseif par == 5 then
                if st.hp[pos] < thresh then return pos end
            end
            return nil
        elseif typ == 8 then
            self:ensureEnemyNpFull(st)
            if st.enemy_np_full and (self.profile == "safe" or is_boss_wave) then return pos end
            return nil
        elseif typ == 9 then
            self:ensureServantHp(st)
            self:ensureEnemyNpFull(st)
            if st.hp[pos] < (self.profile == "fast" and 2800 or 3500) then return pos end
            if st.enemy_np_full and (self.profile == "safe" or is_boss_wave) then return pos end
            return nil
        end
        return nil
    end

    function Turn:decideSkillCastSmart(pos, skill, st)
        -- 奥伯龙(316) 3 技能「梦之终结」：目标在回合结束会被强化解除并永久睡眠，
        -- 不能作为常规增伤技能自动施放（仅适合确定斩杀回合手动使用）。
        if self.servant_id[pos] == 316 and skill == 3 then return nil end
        local bm = self:battleMetaOf(pos)
        if bm and bm.skills and bm.skills[skill] then
            local min_np = bm.skills[skill].min_np or 0
            if min_np > 0 and st.np[pos] < min_np then
                logf("debug", "跳过从者%d技能%d：当前NP=%d%% < 最低需求%d%%", pos, skill, st.np[pos], min_np)
                return nil
            end
            -- 需要满 NP 才能发动且会清空 NP 的增益技（如 U-奥尔加玛丽 3 技能）：
            -- 满 NP 时优先保留给攻击宝具清场/输出，不把 100%+ NP 换成 buff。
            if min_np >= 100 and self:npTypeOf(pos) ~= 2 then
                logf("debug", "跳过从者%d技能%d：满NP消耗型技能，保留NP给宝具（当前NP=%d%%）",
                    pos, skill, st.np[pos])
                return nil
            end
        end
        local d = self.directive
        local fast = self.profile == "fast"
        local no_hold = d.no_wave_hold or d.target_mode == "rush_break"
        local final_sweep_easy
        if no_hold then
            final_sweep_easy = st.is_final_wave and st.hp_readable and st.enemy_hp_sum <= 4000 and st.enemy_hp_max <= 3000
        else
            local sum_lim = fast and 15000 or 6000
            local max_lim = fast and 10000 or 5000
            final_sweep_easy = st.is_final_wave and st.hp_readable and st.enemy_hp_sum <= sum_lim and st.enemy_hp_max <= max_lim
        end
        local enemy_easy
        if no_hold then
            enemy_easy = false
        else
            local sum_lim = fast and 28000 or 18000
            local max_lim = fast and 18000 or 12000
            enemy_easy = final_sweep_easy or ((not st.is_final_wave) and st.hp_readable and st.enemy_hp_sum <= sum_lim and st.enemy_hp_max <= max_lim)
        end
        local is_boss_wave = (not final_sweep_easy) and (no_hold or st.is_final_wave or (not st.hp_readable) or st.enemy_hp_max >= (fast and 55000 or 35000))

        local m = self:metaOf(pos)
        if not m then
            local r = self:rowOf(pos)
            if r then
                local typ = r.skills[skill][1] or 0
                local par = r.skills[skill][2] or 0
                if typ == 0 then return nil end
                if (final_sweep_easy or d.avoid_buff_skills) and typ ~= 7 and typ ~= 8 and typ ~= 9 then return nil end
                local tgt = self:decideSkillCastLegacy(pos, typ, par, st, enemy_easy, is_boss_wave)
                if tgt then
                    return {
                        target_slot = tgt,
                        prio = typ == 2 and 10 or ((typ == 1 or typ == 3) and 20 or 40),
                        untargeted_known = false,
                        is_control = false,
                        enemy_target = nil,
                    }
                end
                return nil
            end
            if st.is_final_wave or ((not enemy_easy) and st.enemy_hp_max >= 40000) then
                return { target_slot = self.main_carry, prio = 45, untargeted_known = false, is_control = false, enemy_target = nil }
            end
            return nil
        end

        local smeta = m.skills[skill]
        if (smeta.tags or 0) == 0 then
            local r = self:rowOf(pos)
            if r then
                local typ = r.skills[skill][1] or 0
                local par = r.skills[skill][2] or 0
                if typ ~= 0 then
                    if (final_sweep_easy or d.avoid_buff_skills) and typ ~= 7 and typ ~= 8 and typ ~= 9 then return nil end
                    local tgt = self:decideSkillCastLegacy(pos, typ, par, st, enemy_easy, is_boss_wave)
                    if tgt then
                        return {
                            target_slot = tgt,
                            prio = typ == 2 and 10 or 25,
                            untargeted_known = smeta.target_kind == 0,
                            is_control = false,
                            enemy_target = nil,
                        }
                    end
                    return nil
                end
            end
            if is_boss_wave then
                return { target_slot = self.main_carry, prio = 45, untargeted_known = smeta.target_kind == 0, is_control = false, enemy_target = nil }
            end
            return nil
        end

        local untargeted = smeta.target_kind == 0 or smeta.target_kind == 2
        local opt_slot = clamp(m.np_color or 0, 0, 2) + 1
        local extra_tags = 0
        local bm_pos = self:battleMetaOf(pos)
        if bm_pos and bm_pos.skills[skill] then extra_tags = bm_pos.skills[skill].tags or 0 end
        local combined_tags = bit.bor(smeta.tags or 0, extra_tags)
        local tac_prio = tactical.skill_prio_for_tags(self.tactical_plan, combined_tags)

        -- 通用保护：带 survive/anti_purge/invincible/guts/taunt 的混合技能
        -- 在敌宝具已满/即将满槽或受保护对象血线告急时，优先于充能/增伤施放；
        -- 避免被 sync_buff_with_np 或单回合技能上限挤掉，导致关键保命技能没交。
        if bit.band(combined_tags, tactical.SB_DEFENSE) ~= 0 and not final_sweep_easy then
            self:ensureServantHp(st)
            self:ensureEnemyNpFull(st)
            local shielder = nil
            if d.protect_shielder then shielder = self:findShielderSlot() end
            local base_thresh = d.force_safe and 5800 or (fast and 3000 or 4200)
            local shielder_low = shielder ~= nil and (st.hp[shielder] or 999999) < (base_thresh + 6000)
            local enemy_urgent = st.enemy_np_full and (self.profile == "safe" or is_boss_wave or d.force_safe)
            local own_low = self.profile == "safe" and (st.hp[pos] or 999999) < 4500
            local tac_def = tac_prio ~= nil and tac_prio <= 10
            if enemy_urgent or shielder_low or own_low or tac_def then
                local tgt = pos
                if smeta.target_kind == 1 then
                    tgt = shielder or self.main_carry
                end
                local prio = tac_prio or 8
                if shielder ~= nil and pos == shielder then
                    prio = math.min(prio, 2)
                elseif shielder ~= nil and smeta.target_kind == 1 then
                    prio = math.min(prio, 4)
                end
                return {
                    target_slot = tgt,
                    prio = prio,
                    untargeted_known = untargeted,
                    is_control = false,
                    enemy_target = nil,
                }
            end
            -- protect_shielder：把玛修自身/单体的保护技能保留给危险回合，
            -- 不因附带的增伤/充能提前交掉（自强化混合技能如俄里翁 S2 不受限）。
            if d.protect_shielder then
                local shielder2 = self:findShielderSlot()
                if shielder2 ~= nil and (pos == shielder2 or smeta.target_kind == 1) then
                    return nil
                end
            end
        end

        -- 战术规则显式指定暂留标签（如偶数回合暂留 1T 增伤）
        if tactical.should_hold_tags(self.tactical_plan, combined_tags) and not self:hasReadyAttackNp(st) then
            if bit.band(combined_tags, tactical.SB_DEFENSE + SB.heal + SB.cleanse) == 0 then
                return nil
            end
        end

        -- sync_buff_with_np：只暂留 1T 增伤类（含混合充能的短期爆发）；
        -- 不拦截纯充能技能，避免「没充能放不出宝具 -> 宝具没就绪拦住充能」死锁。
        if d.sync_buff_with_np and not final_sweep_easy and not self:hasReadyAttackNp(st)
            and has_tag(smeta, SB.short_1t) and has_tag(smeta, SB_OFFENSE) then
            return nil
        end

        -- 战术规则命中高优功能技（如解弱/控场/减充能/贯通/强化解除/毅力解除）
        if (d.buff_remove_on_boss or d.prefer_stripper) and bit.band(combined_tags, tactical.SB_STRIP) ~= 0
            and not final_sweep_easy and (st.is_final_wave or is_boss_wave or st.enemy_hp_max >= 30000) then
            return {
                target_slot = smeta.target_kind == 1 and self.main_carry or pos,
                prio = tac_prio or (bit.band(combined_tags, SB.guts_remove) ~= 0 and 5 or 7),
                untargeted_known = untargeted,
                is_control = false,
                enemy_target = smeta.target_kind == 2 and self.main_carry or nil,
            }
        end

        if tac_prio ~= nil and not final_sweep_easy and bit.band(combined_tags, SB.cleanse + SB.enemy_charge_down + SB.control + SB.pierce_invincible) ~= 0 then
            return {
                target_slot = smeta.target_kind == 1 and self.main_carry or pos,
                prio = tac_prio,
                untargeted_known = untargeted,
                is_control = bit.band(combined_tags, SB.enemy_charge_down + SB.control) ~= 0,
                enemy_target = nil,
            }
        end

        if d.avoid_buff_skills and has_tag(smeta, SB_OFFENSE) then return nil end

        if (not d.avoid_buff_skills) and bit.band(extra_tags, 4096 + 8192 + 131072) ~= 0
            and not final_sweep_easy and (st.is_final_wave or is_boss_wave) then
            return {
                target_slot = smeta.target_kind == 1 and self.main_carry or pos,
                prio = 28,
                untargeted_known = untargeted,
                is_control = false,
                enemy_target = nil,
            }
        end

        -- 1. 纯生存 / 治疗类
        if is_pure_defensive_or_heal(smeta) then
            if has_tag(smeta, SB.heal) then
                self:ensureServantHp(st)
                local min_hp = 999999
                local min_pos = pos
                for j = 1, 3 do
                    if not self:slotActive(j) then goto continue_heal end
                    local key_hp = st.hp[j]
                    if d.protect_support and self:isSlotFriend(j) then key_hp = key_hp - 6000 end
                    if d.protect_shielder and self.servant_class[j] == 0 then key_hp = key_hp - 12000 end
                    if key_hp < min_hp then
                        min_hp = key_hp
                        min_pos = j
                    end
                    ::continue_heal::
                end
                local thresh = d.force_safe and 7500 or (fast and 2800 or 6600)
                if min_hp < thresh then
                    return {
                        target_slot = smeta.target_kind == 1 and min_pos or self.main_carry,
                        prio = 55,
                        untargeted_known = untargeted,
                        is_control = false,
                        enemy_target = nil,
                    }
                end
            end
            if has_tag(smeta, SB.survive) then
                self:ensureServantHp(st)
                self:ensureEnemyNpFull(st)
                local protect_bonus = 0
                if d.protect_support and self:isSlotFriend(pos) then protect_bonus = protect_bonus + 4000 end
                if d.protect_shielder and self.servant_class[pos] == 0 then protect_bonus = protect_bonus + 6000 end
                local base_thresh = d.force_safe and 5800 or (fast and 3000 or 4200)
                local low_hp = st.hp[pos] < (base_thresh + protect_bonus)
                local urgent = st.enemy_np_full and (self.profile == "safe" or (st.is_final_wave and st.enemy_hp_max >= 60000))
                local stall_rotate = d.target_mode == "stall_survive" and (self.stage_turn >= 2 or st.enemy_alive >= 1) and st.hp[pos] < 9500
                if low_hp or urgent or stall_rotate then
                    return {
                        target_slot = smeta.target_kind == 1 and self.main_carry or pos,
                        prio = 52,
                        untargeted_known = untargeted,
                        is_control = false,
                        enemy_target = nil,
                    }
                end
            end
            return nil
        end

        -- 2. 纯控场类
        if has_tag(smeta, SB.control) and not has_tag(smeta, SB_OFFENSE + SB.np_charge) then
            self:ensureEnemyNpFull(st)
            if st.enemy_np_full and (self.profile == "safe" or is_boss_wave) then
                return { target_slot = pos, prio = 50, untargeted_known = untargeted, is_control = true, enemy_target = nil }
            end
            return nil
        end

        local final_wave_np_guaranteed = fast and not no_hold and not d.force_safe and st.is_final_wave and self:canReadyAoeClearWave(st)

        -- 3. 充能类
        if has_tag(smeta, SB.np_charge) then
            if final_sweep_easy or final_wave_np_guaranteed then return nil end
            if self.profile == "fast" and d.avoid_buff_skills and enemy_easy then return nil end
            local has_offense = has_tag(smeta, SB_OFFENSE)
            if smeta.target_kind == 1 then
                if fast and enemy_easy and self:hasReadyAttackNp(st) then return nil end
                local allow_full = has_offense and st.is_final_wave and st.enemy_hp_max >= 50000
                local charge_est = self:effectiveChargeAmt(pos, skill, smeta.charge_np or 0)
                local tgt = self:pickAllyForBattery(pos, charge_est, st, allow_full)
                if tgt then
                    return { target_slot = tgt, prio = 10, untargeted_known = false, is_control = false, enemy_target = nil }
                end
                return nil
            end
            if has_tag(smeta, SB.team_ally) then
                if final_sweep_easy then return nil end
                if fast and enemy_easy and self:hasReadyAttackNp(st) and not has_offense then return nil end
                if self:anyDpsNeedsNp(st) or (has_offense and (st.is_final_wave or not enemy_easy)) then
                    local tgt = smeta.target_kind == 3 and opt_slot or self.main_carry
                    return { target_slot = tgt, prio = 12, untargeted_known = untargeted, is_control = false, enemy_target = nil }
                end
                return nil
            end
            if st.np[pos] >= 100 then
                if not (has_offense and (st.is_final_wave or is_boss_wave) and pos == self.main_carry) then return nil end
            end
            if fast and enemy_easy and self:hasReadyAttackNp(st) then return nil end
            if has_tag(smeta, SB.short_1t) and not st.is_final_wave and enemy_easy and self.main_carry ~= pos then return nil end
            local tgt = smeta.target_kind == 3 and opt_slot or pos
            return { target_slot = tgt, prio = 14, untargeted_known = untargeted, is_control = false, enemy_target = nil }
        end

        -- 4. 增伤/攻防混合类
        if has_tag(smeta, SB_OFFENSE) then
            if d.avoid_buff_skills then return nil end
            if final_sweep_easy or final_wave_np_guaranteed then return nil end
            local is_1t = has_tag(smeta, SB.short_1t)
            if d.sync_buff_with_np and is_1t and not self:hasReadyAttackNp(st) then return nil end
            if is_1t then
                if no_hold then
                    -- 限编/竞速破条不留 1T 爆发技能
                elseif fast and not st.is_final_wave then
                    local high_wave = (not st.hp_readable) or st.enemy_hp_max >= 32000 or st.enemy_hp_sum >= 45000
                    local carrying_np = st.hp_readable and st.enemy_hp_max >= 26000 and
                        ((smeta.target_kind == 1 and st.np[self.main_carry] >= 100) or (smeta.target_kind ~= 1 and st.np[pos] >= 100))
                    if not high_wave and not carrying_np then return nil end
                elseif enemy_easy and not st.is_final_wave then
                    return nil
                end
            elseif (not no_hold) and fast and enemy_easy and st.waves_left >= 2 then
                return nil
            end
            if smeta.target_kind == 1 then
                local tgt = self.main_carry
                if fast and self:npTypeOf(tgt) == 2 and not is_boss_wave then return nil end
                return { target_slot = tgt, prio = is_1t and 30 or 20, untargeted_known = false, is_control = false, enemy_target = nil }
            end
            local tgt = smeta.target_kind == 3 and opt_slot or pos
            return { target_slot = tgt, prio = is_1t and 32 or 22, untargeted_known = untargeted, is_control = false, enemy_target = nil }
        end

        -- 5. NP 回收率 / 产星辅助类
        if has_tag(smeta, SB.np_gain + SB.star) then
            if d.avoid_buff_skills then return nil end
            if enemy_easy or final_wave_np_guaranteed then return nil end
            if smeta.target_kind == 1 then
                if st.np[self.main_carry] < 100 or is_boss_wave then
                    return { target_slot = self.main_carry, prio = 36, untargeted_known = false, is_control = false, enemy_target = nil }
                end
                return nil
            end
            if st.np[pos] < 100 or is_boss_wave then
                local tgt = smeta.target_kind == 3 and opt_slot or pos
                return { target_slot = tgt, prio = 38, untargeted_known = untargeted, is_control = false, enemy_target = nil }
            end
            return nil
        end

        -- 6. 剩余携带 survive 混合类
        if has_tag(smeta, SB.survive) then
            self:ensureServantHp(st)
            self:ensureEnemyNpFull(st)
            if st.enemy_np_full or (self.profile == "safe" and st.hp[pos] < 4500) then
                return {
                    target_slot = smeta.target_kind == 1 and self.main_carry or pos,
                    prio = 52,
                    untargeted_known = untargeted,
                    is_control = false,
                    enemy_target = nil,
                }
            end
            return nil
        end
        return nil
    end

    function Turn:dispatchSkill(st)
        for i = 1, 3 do
            for s = 1, 3 do
                self.countdown_s[i][s] = math.max(0, self.countdown_s[i][s] - 1)
            end
        end
        local cast_count = 0
        local skill_cap = self.directive.max_skills_per_turn or 0
        local copy_guard = self.directive.boss_copies_last_buff == true
        local force_skip_copy = (self.directive.skip_copyable_buff == true)
            or (self.tactical_plan ~= nil and self.tactical_plan.skip_copyable_buff == true)
        while not cancelled() do
            -- max_skills_per_turn 必须使用 belief 统一计数（从者技能 + 御主技能共享上限）。
            if skill_cap > 0 and belief_mod.casts_on_turn(self.belief, self.total_turn) >= skill_cap then break end
            local best_pos, best_skill, best_dec, best_copyable = nil, nil, nil, false
            local cands = {}
            local has_safe = false
            for pos = 1, 3 do
                if self:slotActive(pos) then
                    for skill = 1, 3 do
                        local prune_key = string.format("%d-%d", pos, skill)
                        local is_pruned = self.pruned_skills and self.pruned_skills[prune_key] == true
                        if (not is_pruned) and self.countdown_s[pos][skill] == 0 and bh.is_skill_ready(pos, skill) then
                            local dec = self:decideSkillCastSmart(pos, skill, st)
                            if dec then
                                local copyable = false
                                if copy_guard or force_skip_copy then
                                    local bm_p = self:battleMetaOf(pos)
                                    local tags_p = 0
                                    if bm_p and bm_p.skills and bm_p.skills[skill] then
                                        tags_p = bm_p.skills[skill].tags or 0
                                    else
                                        local meta_p = self:metaOf(pos)
                                        if meta_p and meta_p.skills and meta_p.skills[skill] then
                                            tags_p = meta_p.skills[skill].tags or 0
                                        end
                                    end
                                    copyable = tactical.is_copyable_buff(tags_p)
                                end
                                cands[#cands + 1] = { pos = pos, skill = skill, dec = dec, copyable = copyable }
                                if not copyable then has_safe = true end
                            end
                        end
                    end
                end
            end
            if #cands == 0 then break end
            local best_eff = nil
            for _, c in ipairs(cands) do
                -- 7-2 万象解析 EX：Boss 会复制本回合我方最后使用的增伤/特攻/伤附/宝威/暴伤/Hits 技能；
                -- 1) 若明确要求跳过或当前没有任何安全收尾技能（not has_safe），跳过可复制增益技能，绝不裸送；
                -- 2) 有安全收尾技能时，先把可复制技能放掉，把安全技能留到本回合最后一个。
                if (force_skip_copy or (copy_guard and not has_safe)) and c.copyable then
                    goto continue_cand
                end
                local eff = c.dec.prio
                if copy_guard and has_safe and not c.copyable then eff = eff + 1000 end
                if best_eff == nil or eff < best_eff then
                    best_eff = eff
                    best_pos = c.pos
                    best_skill = c.skill
                    best_dec = c.dec
                    best_copyable = c.copyable
                end
                ::continue_cand::
            end
            if not best_dec then break end
            bh.log("debug", fmt(
                "决策trace: 从者%d技能%d target_slot=%d prio=%d copyable=%s enemy_tgt=%s",
                best_pos, best_skill, best_dec.target_slot, best_dec.prio, tostring(best_copyable), tostring(best_dec.enemy_target ~= nil)
            ))
            if self:castServantSkillFast(best_pos, best_skill, best_dec.target_slot, best_dec.untargeted_known) then
                cast_count = cast_count + 1
                if self._turn_servant_skills then
                    self._turn_servant_skills[#self._turn_servant_skills + 1] = string.format("%d-%d", best_pos, best_skill)
                end
                self.last_cast_copyable = best_copyable
                local bm = self:battleMetaOf(best_pos)
                local offense_buff = false
                local dur = 0
                local rec_target = best_dec.target_slot
                if bm and bm.skills[best_skill] then
                    offense_buff = bit.band(bm.skills[best_skill].tags or 0, 15) ~= 0
                    dur = bm.skills[best_skill].turns or 0
                    if bm.skills[best_skill].target_kind == 1 then
                        rec_target = best_dec.target_slot
                    else
                        rec_target = best_pos
                    end
                end
                belief_mod.record_cast(self.belief, self.total_turn, best_pos - 1, best_skill - 1, rec_target - 1, offense_buff, dur)
            end
            local has_more_ready = false
            for p = 1, 3 do
                if self:slotActive(p) then
                    for s = 1, 3 do
                        if self.countdown_s[p][s] == 0 and bh.is_skill_ready(p, s) then
                            has_more_ready = true
                            break
                        end
                    end
                end
                if has_more_ready then break end
            end
            if not has_more_ready then break end
            local prev_enemy_np_scanned = st.enemy_np_scanned
            local prev_enemy_np_full = st.enemy_np_full
            local ns = self:captureTurnState()
            replace_state(st, ns)
            if (not best_dec.is_control) and prev_enemy_np_scanned then
                st.enemy_np_scanned = true
                st.enemy_np_full = prev_enemy_np_full
            end
            self:updateTeamPlan(st)
        end
        return cast_count
    end

    function Turn:castServantSkillFast(pos, skill, target_slot, untargeted_known)
        local rc = bh.tap_servant_skill(pos, skill)
        if rc ~= 0 then
            tech_logf("warn", "从者%d技能%d点击被宿主拒绝 rc=%d", pos, skill, rc)
            if rc == -2 then inc_tel("rc_neg2", 1) end
            self.countdown_s[pos][skill] = 1
            return false
        end
        sleep(self.profile == "fast" and 95 or 260)
        refresh_or_log()
        if M.handle_skill_modal_or_failure(self.profile, pos, skill, self.countdown_s[pos]) then
            return false
        end
        local target_kind = 0
        local bm = self:battleMetaOf(pos)
        if bm and bm.skills[skill] then
            target_kind = bm.skills[skill].target_kind or 0
        else
            local meta = self:metaOf(pos)
            if meta and meta.skills[skill] then target_kind = meta.skills[skill].target_kind or 0 end
        end
        if target_kind == 3 and bh.has_skill_option_menu() then
            tech_logf("warn", "从者%d技能%d出现选项菜单，当前安全取消本回合该技能", pos, skill)
            M.cancel_skill_option_menu()
            self.countdown_s[pos][skill] = 1
            M.wait_turn_begin_fast(self.profile)
            return false
        end
        if target_kind == 2 then
            local danger = self:enemyDangerRatings(self.enemy_hp)
            local desired = self:bestTargetSlot(self.enemy_hp, nil, danger)
            if M.close_enemy_status_popup() then refresh_or_log() end
            if bh.has_skill_selection_overlay() then
                M.ensure_enemy_targeted(desired)
                sleep(self.profile == "fast" and 80 or 160)
                refresh_or_log()
                logf("debug", "敌方目标技能 %d-%d -> 敌位 %d", pos, skill, desired)
            end
            self.countdown_s[pos][skill] = 1
            M.accelerate_skill_anim(self.profile)
            M.wait_turn_begin_fast(self.profile)
            return true
        end
        if target_kind == 1 then
            local columns = bh.skill_target_columns()
            local n = #columns
            if n > 0 then
                local col = math.min(n - 1, self:allyTargetColumn(target_slot))
                M.tap_skill_target(col)
                sleep(self.profile == "fast" and 60 or 150)
                logf("debug", "友方目标技能 %d-%d 槽位%d -> 目标列%d/%d", pos, skill, target_slot, col + 1, n)
            else
                tech_logf("debug", "友方目标技能 %d-%d 未检测到选人覆盖层，跳过目标点击（fail-closed）", pos, skill)
            end
        else
            local n_targets = bh.skill_target_count()
            if n_targets > 0 then
                local col = math.min(n_targets - 1, self:allyTargetColumn(target_slot))
                M.tap_skill_target(col)
                sleep(self.profile == "fast" and 60 or 150)
                logf("debug", "技能 %d-%d 出现选人覆盖层 -> 目标列%d/%d", pos, skill, col + 1, n_targets)
            end
        end
        self.countdown_s[pos][skill] = 1
        M.accelerate_skill_anim(self.profile)
        M.wait_turn_begin_fast(self.profile)
        return true
    end

    function Turn:openMasterMenu()
        local before = bh.master_menu_sig()
        local rc = bh.tap_master_skill(0)
        if rc ~= 0 then
            tech_logf("warn", "御主技能菜单按钮点击被宿主拒绝 rc=%d", rc)
            return false
        end
        -- 展开动画约 0.3~0.6s：单次 220ms 采样会落在动画中（模板分 0.17~0.25）而误判未展开。
        sleep(self.profile == "fast" and 180 or 280)
        local open = nil
        for attempt = 1, 10 do
            refresh_or_log()
            open = bh.master_menu_open()
            if open == true then return true end
            if attempt < 10 then
                sleep(self.profile == "fast" and 70 or 110)
            end
        end
        if before then
            local after = bh.master_menu_sig()
            if after and #after == #before then
                local diff_sum = 0.0
                for i = 1, #before do
                    diff_sum = diff_sum + math.abs((after[i] or 0) - (before[i] or 0))
                end
                local diff = diff_sum / #before
                if diff >= 10.0 and open == nil then
                    tech_logf("info", "御主技能菜单已展开（模板不可用，画面变化 diff=%.1f）", diff)
                    return true
                elseif diff >= 10.0 then
                    tech_logf("warn", "御主技能菜单疑似展开但探测均未命中（画面变化 diff=%.1f），按未展开处理", diff)
                    return false
                end
                tech_logf("debug", "御主技能菜单未展开（画面变化 diff=%.1f）", diff)
            end
        end
        return false
    end

    function Turn:supportSwapScore(sid, st, prefer_id)
        if not bh.support_is_meta(sid) then return 0 end
        local score = 0
        if prefer_id > 0 and sid == prefer_id then score = score + 200 end
        if sid == 316 then
            if not st.is_final_wave and st.waves_left >= 2 then return 0 end
            score = score + 140
        else
            local color = self:npColorOf(self.main_carry)
            if sid == 314 then score = score + (color == 2 and 120 or 65)
            elseif sid == 284 then score = score + (color == 0 and 125 or 80)
            elseif sid == 357 then score = score + (color == 1 and 120 or 60)
            elseif sid == 215 then score = score + (color == 1 and 110 or 55)
            elseif sid == 353 then score = score + (color == 0 and 100 or 50)
            elseif sid == 150 then score = score + (color == 2 and 100 or 50)
            elseif sid == 426 then score = score + (color == 1 and 95 or 45)
            elseif sid == 37 or sid == 241 or sid == 371 then score = score + 85
            elseif sid == 62 or sid == 404 then score = score + (color == 0 and 80 or 40)
            else score = score + 40 end
        end
        return score
    end

    function Turn:orderChangeCandidate(st)
        local mc = self:currentMysticCode()
        if not mc or not mc.order_change or self.order_changed then return nil end
        if self.directive.disable_order_change then return nil end
        local no_hold = self.directive.no_wave_hold or self.directive.target_mode == "rush_break"
        if self.profile == "fast" and not no_hold and not self.directive.force_safe and st.hp_readable then
            if (not st.is_final_wave) and st.enemy_hp_sum <= 28000 and st.enemy_hp_max <= 18000 then return nil end
            if st.is_final_wave and st.enemy_hp_sum <= 15000 and st.enemy_hp_max <= 10000 then return nil end
            if st.is_final_wave and self:canReadyAoeClearWave(st) then return nil end
        end
        local tc = bh.team_get()
        if not tc.valid then return nil end
        if tc.swap_min_stage > 0 and self.stage > 0 and self.stage < tc.swap_min_stage then return nil end

        local best_sup_back = nil
        local best_sup_score = 0
        for k = 4, 6 do
            local sid = tc.servant_ids[k]
            if sid ~= 0 then
                local sc = self:supportSwapScore(sid, st, tc.swap_prefer_support_id)
                if sc > best_sup_score then
                    best_sup_score = sc
                    best_sup_back = k
                end
            end
        end
        if best_sup_back then
            local front_sup = nil
            local max_spent = 0
            for i = 1, 3 do
                if self:slotActive(i) and i ~= self.main_carry then
                    local fsid = self.servant_id[i]
                    if fsid ~= 0 and bh.support_is_meta(fsid) then
                        if not (fsid == 316 and st.is_final_wave) then
                            local spent = 0
                            for s = 1, 3 do
                                if self.countdown_s[i][s] > 0 then spent = spent + 1 end
                            end
                            local need_spent = st.is_final_wave and 1 or 2
                            if spent >= need_spent and (front_sup == nil or spent > max_spent) then
                                max_spent = spent
                                front_sup = i
                            end
                        end
                    end
                end
            end
            if front_sup then
                return { front = front_sup, back = best_sup_back }
            end
        end

        local front_worst = 1
        local front_worst_score = 1e9
        local back_best = nil
        local back_best_score = -1.0
        for i = 1, 3 do
            if self:slotActive(i) then
                local atk_f = math.max(1000, self:atkOf(i)) / 10000.0
                local adv = self:bestAdvantageForServant(i, st)
                local nt = self:npTypeOf(i)
                local role = nt == 2 and 0.45 or (nt == 0 and 1.25 or 1.1)
                local sc = atk_f * adv * role * (self.servant_np_lv[i] or 1)
                if sc < front_worst_score then
                    front_worst_score = sc
                    front_worst = i
                end
            end
        end
        for k = 4, 6 do
            local sid = tc.servant_ids[k]
            if sid ~= 0 then
                local m = skillmeta[sid]
                if m and m.np_type ~= 2 then
                    local adv = 1.0
                    local cls = tc.servant_classes[k]
                    if cls >= 0 then
                        local max_slots = bh.enemy_grid() == 2 and 6 or 3
                        local sum = 0.0
                        local cnt = 0
                        for e = 1, max_slots do
                            local ec = self.enemy_class[e]
                            if ec >= 0 and not (st.hp_readable and self.enemy_hp[e] <= 0) then
                                sum = sum + classify_advantage(cls, ec)
                                cnt = cnt + 1
                            end
                        end
                        if cnt > 0 then adv = sum / cnt end
                    end
                    local atk_f2 = math.max(1000, m.atk or 10000) / 10000.0
                    local role2 = m.np_type == 0 and 1.25 or 1.1
                    local np_lv = math.max(1, tc.servant_np_lvs[k] or 0)
                    local sc2 = atk_f2 * adv * role2 * np_lv
                    if sc2 > back_best_score then
                        back_best_score = sc2
                        back_best = k
                    end
                end
            end
        end
        if not back_best then return nil end
        if back_best_score < front_worst_score * 1.15 then return nil end
        return { front = front_worst, back = back_best }
    end

    function Turn:performOrderChange(front_slot, back_slot)
        local tc = bh.team_get()
        tech_logf("info", "Order Change：前排位%d -> 后排位%d（换人服技能3）", front_slot, back_slot)
        local rc = bh.tap_order_skill()
        if rc ~= 0 then
            tech_logf("warn", "换人技能点击被宿主拒绝 rc=%d", rc)
            return false
        end
        sleep(self.profile == "fast" and 220 or 320)
        refresh_or_log()
        local rc1 = bh.tap_order_slot(front_slot)
        sleep(180)
        local rc2 = bh.tap_order_slot(back_slot)
        sleep(180)
        local rc3 = bh.tap_order_confirm()
        if rc1 ~= 0 or rc2 ~= 0 or rc3 ~= 0 then
            tech_logf("warn", "换人槽位/确认点击被宿主拒绝 rc=%d/%d/%d", rc1, rc2, rc3)
            return false
        end
        sleep(self.profile == "fast" and 1400 or 1900)
        refresh_or_log()
        M.accelerate_skill_anim(self.profile)
        M.wait_turn_begin_fast(self.profile)
        refresh_or_log()
        tc.servant_ids[front_slot], tc.servant_ids[back_slot] = tc.servant_ids[back_slot], tc.servant_ids[front_slot]
        tc.servant_classes[front_slot], tc.servant_classes[back_slot] = tc.servant_classes[back_slot], tc.servant_classes[front_slot]
        tc.servant_np_lvs[front_slot], tc.servant_np_lvs[back_slot] = tc.servant_np_lvs[back_slot], tc.servant_np_lvs[front_slot]
        tc.servant_skill_lvs[front_slot], tc.servant_skill_lvs[back_slot] = tc.servant_skill_lvs[back_slot], tc.servant_skill_lvs[front_slot]
        local fs0 = front_slot - 1
        local bs0 = back_slot - 1
        if tc.support_slot == fs0 then
            tc.support_slot = bs0
        elseif tc.support_slot == bs0 then
            tc.support_slot = fs0
        end
        bh.team_update({
            servant_ids = tc.servant_ids,
            servant_classes = tc.servant_classes,
            servant_np_lvs = tc.servant_np_lvs,
            servant_skill_lvs = tc.servant_skill_lvs,
            support_slot = tc.support_slot,
        })
        self.servant_id[front_slot] = tc.servant_ids[front_slot]
        self.servant_class[front_slot] = tc.servant_classes[front_slot]
        self.servant_np_lv[front_slot] = math.max(1, tc.servant_np_lvs[front_slot] or 1)
        self.servant_skill_lv[front_slot] = tc.servant_skill_lvs[front_slot]
        self.countdown_s[front_slot] = { 0, 0, 0 }
        if self.servant_is_friend then
            self.servant_is_friend[front_slot] = (tc.support_slot == fs0)
        end
        bh.update_servant_watch(front_slot, self.servant_is_friend and self.servant_is_friend[front_slot] or bh.is_servant_friend(front_slot))
        self.order_changed = true
        tech_logf("info", "Order Change 完成，前排位%d 预计从者 %d", front_slot, self.servant_id[front_slot])
        return true
    end

    function Turn:dispatchAresMasterSkills(st)
        local mc = META_ARES
        local casts = 0
        while casts < 3 and not cancelled() do
            if not self:openMasterMenu() then break end
            local ready = { false, false, false }
            for idx = 1, 3 do
                if self.master_used_turn[idx] ~= self.total_turn then
                    local tracked_cd = self.master_cd_until_turn and (self.master_cd_until_turn[idx] or 0) > self.total_turn
                    if not tracked_cd then
                        local cd = bh.master_skill_cooldown(idx)
                        if cd ~= nil then ready[idx] = not cd end
                    end
                end
            end
            local pick = nil
            if ready[3] then
                pick = 3
            elseif ready[1] then
                pick = 1
            elseif ready[2] then
                self:ensureEnemyNpFull(st)
                if st.enemy_np_full then pick = 2 end
            end
            if not pick then
                bh.tap_master_skill(0)
                sleep(80)
                break
            end
            local sm = mc.skills[pick]
            tech_logf("info", "ARES 御主技能：技能%d -> 目标敌位%d (CD%d)", pick, self.target, sm.cd)
            local tap_rc = bh.tap_master_skill(pick)
            if tap_rc ~= 0 then
                tech_logf("warn", "ARES 御主技能%d点击被宿主拒绝 rc=%d（菜单探测/界面状态不符），保持不点击", pick, tap_rc)
                break
            end
            sleep(self.profile == "fast" and 110 or 200)
            refresh_or_log()
            local mc_cd = { 0, 0, 0 }
            if M.handle_skill_modal_or_failure(self.profile, 10, pick, mc_cd) then
                if self.master_cd_until_turn and mc_cd[pick] > 0 then
                    self.master_cd_until_turn[pick] = self.total_turn + 2
                end
                bh.tap_master_skill(0)
                sleep(80)
                break
            end
            if sm.target_kind == 2 then
                local danger = self:enemyDangerRatings(self.enemy_hp)
                local desired = self:bestTargetSlot(self.enemy_hp, nil, danger)
                if M.close_enemy_status_popup() then refresh_or_log() end
                if bh.has_skill_selection_overlay() then
                    M.ensure_enemy_targeted(desired)
                    sleep(self.profile == "fast" and 80 or 160)
                end
            end
            self.master_used_turn[pick] = self.total_turn
            if self.master_cd_until_turn then
                self.master_cd_until_turn[pick] = self.total_turn + math.max(1, sm.cd or 5)
            end
            belief_mod.record_cast(self.belief, self.total_turn, 7, 19 + pick, self.target - 1, pick == 3 or pick == 1, sm.turns or 0)
            M.accelerate_skill_anim(self.profile)
            M.wait_turn_begin_fast(self.profile)
            casts = casts + 1
            refresh_or_log()
            self.enemy_hp = bh.enemy_hp_all()
            local ns = self:captureTurnState()
            replace_state(st, ns)
            self:updateTeamPlan(st)
        end
        return casts
    end

    function Turn:dispatchMasterSkills(st, turn_no)
        local d = self.directive
        if d.disable_master_skills then return 0 end
        if self.skip_mc_probe or (self.skip_mc_turns and self.skip_mc_turns[turn_no] == true) then
            return 0
        end
        if d.limited_mystic_code == "ares" then return self:dispatchAresMasterSkills(st) end
        local mc = self:currentMysticCode()
        if not mc then return 0 end
        if belief_mod.casts_on_turn(self.belief, self.total_turn) >= 24 then return 0 end
        if not self:openMasterMenu() then return 0 end

        local ready = { false, false, false }
        local allow_cd_override = (d.enemy_phase or 0) == 6 -- 7-2 第6阶段奥伯龙 NPC 可触发御主技能 CD-20
        for idx = 1, 3 do
            local tracked_cd = self.master_cd_until_turn and (self.master_cd_until_turn[idx] or 0) > self.total_turn
            if tracked_cd and not allow_cd_override then
                ready[idx] = false
            else
                local cd = bh.master_skill_cooldown(idx)
                if cd ~= nil then ready[idx] = not cd end
            end
        end
        local did_any = false

        if mc.order_change and ready[3] and not self.order_changed then
            local cand = self:orderChangeCandidate(st)
            if cand and self:performOrderChange(cand.front, cand.back) then
                ready[3] = false
                did_any = true
                if self._turn_swap ~= nil then
                    self._turn_swap = string.format("%d-%d", cand.front, cand.back)
                end
                inc_tel("mc_used_count", 1)
                if active_telemetry and active_telemetry.mc_used_turns then
                    active_telemetry.mc_used_turns[#active_telemetry.mc_used_turns + 1] = turn_no
                end
                local ns = self:captureTurnState()
                replace_state(st, ns)
                self:updateTeamPlan(st)
                return 1
            end
        end

        local cap = d.max_skills_per_turn or 0
        if cap > 0 and belief_mod.casts_on_turn(self.belief, self.total_turn) >= cap then
            if not did_any then bh.tap_master_skill(0) end
            return 0
        end
        local fast = self.profile == "fast"
        local safe = self.profile == "safe"
        local final_sweep_easy = st.is_final_wave and st.hp_readable and
            ((fast and st.enemy_hp_sum <= 15000 and st.enemy_hp_max <= 10000) or
                (safe and st.enemy_hp_sum <= 6000 and st.enemy_hp_max <= 5000))
        local enemy_easy = (not st.is_final_wave) and st.hp_readable and st.enemy_hp_sum <= (fast and 28000 or 18000) and st.enemy_hp_max <= (fast and 18000 or 12000)

        local best_idx = nil
        local best_prio = 999
        local best_target = self.main_carry
        local best_offense = false
        local best_turns = 0

        for idx = 1, 3 do
            if ready[idx] then
                if self.master_used_turn[idx] ~= self.total_turn then
                    if not (mc.order_change and idx == 3) then
                        local sm = mc.skills[idx]
                        local tags = sm.tags or 0
                        local skip = d.avoid_buff_skills and bit.band(tags, 15) ~= 0
                        -- 7-2 万象解析：Boss 会复制本回合我方最后一个技能付与的可复制增益；
                        -- 御主技能在从者技能之后发动，因此复制守卫下直接跳过可复制类御主技能。
                        if (d.boss_copies_last_buff or d.skip_copyable_buff) and tactical.is_copyable_buff(tags) then skip = true end
                        if not skip then
                            local prio = 999
                            local target = self.main_carry
                            local offense = false
                            if bit.band(tags, 256) ~= 0 then
                                self:ensureServantHp(st)
                                local mh = self:minAllyHpSlot(st)
                                local thresh = d.force_safe and 7500 or (fast and 2800 or 6600)
                                if mh.hp < thresh then
                                    prio = 55
                                    target = mh.slot
                                end
                            end
                            if bit.band(tags, 128) ~= 0 then
                                self:ensureServantHp(st)
                                self:ensureEnemyNpFull(st)
                                local mh = self:minAllyHpSlot(st)
                                local low = d.force_safe and 5800 or (fast and 3000 or 4200)
                                if st.enemy_np_full or mh.hp < low then
                                    if 50 < prio then
                                        prio = 50
                                        target = mh.slot
                                    end
                                end
                            end
                            if bit.band(tags, 16) ~= 0 and (sm.charge_np or 0) > 0 and not final_sweep_easy then
                                local amount = self:effectiveChargeAmtForMc(sm.charge_np)
                                local tgt = self:pickAllyForBattery(9, amount, st, false)
                                if tgt and 10 < prio then
                                    prio = 10
                                    target = tgt
                                end
                            end
                            if bit.band(tags, 15) ~= 0 then
                                if not (final_sweep_easy or (fast and enemy_easy)) then
                                    if 20 < prio then
                                        prio = bit.band(tags, 2048) ~= 0 and 30 or 20
                                        target = self.main_carry
                                        offense = true
                                    end
                                end
                            end
                            if bit.band(tags, 16384) ~= 0 and not final_sweep_easy and (st.is_final_wave or safe) then
                                if 35 < prio then
                                    prio = 35
                                    target = self.main_carry
                                end
                            end
                            if bit.band(tags, 32 + 64) ~= 0 and not enemy_easy and not final_sweep_easy and (st.is_final_wave or safe) then
                                if 36 < prio then
                                    prio = 36
                                    target = self.main_carry
                                end
                            end
                            if prio < best_prio then
                                best_prio = prio
                                best_idx = idx
                                best_target = target
                                best_offense = offense
                                best_turns = sm.turns or 0
                            end
                        end
                    end
                end
            end
        end

        if not best_idx then
            if not did_any then
                bh.tap_master_skill(0)
                sleep(80)
            end
            return 0
        end
        local sm = mc.skills[best_idx]
        tech_logf("info", "御主技能：%s 技能%d -> 位%d (礼装 %d:%s)", self.profile, best_idx, best_target, mc.id, mc.name)
        local tap_rc = bh.tap_master_skill(best_idx)
        if tap_rc ~= 0 then
            tech_logf("warn", "御主技能%d点击被宿主拒绝 rc=%d（菜单探测/界面状态不符），保持不点击", best_idx, tap_rc)
            if tap_rc == -2 then inc_tel("rc_neg2", 1) end
            return 0
        end
        sleep(fast and 110 or 200)
        refresh_or_log()
        local mc_cd = { 0, 0, 0 }
        if M.handle_skill_modal_or_failure(self.profile, 9, best_idx, mc_cd) then
            if self.master_cd_until_turn and mc_cd[best_idx] > 0 then
                self.master_cd_until_turn[best_idx] = self.total_turn + 2
                tech_logf("warn", "御主技能%d实测不可用/冷却中，跳过至第%d回合后再检测", best_idx, self.master_cd_until_turn[best_idx])
            end
            bh.tap_master_skill(0)
            sleep(80)
            return 0
        end
        if sm.target_kind == 1 then
            local columns = bh.skill_target_columns()
            local n = #columns
            if n > 0 then
                local col = math.min(n - 1, self:allyTargetColumn(best_target))
                M.tap_skill_target(col)
                sleep(fast and 70 or 150)
            end
        elseif sm.target_kind == 2 then
            local danger = self:enemyDangerRatings(self.enemy_hp)
            local desired = self:bestTargetSlot(self.enemy_hp, nil, danger)
            if M.close_enemy_status_popup() then refresh_or_log() end
            if bh.has_skill_selection_overlay() then
                M.ensure_enemy_targeted(desired)
                sleep(fast and 80 or 160)
            end
        end
        self.master_used_turn[best_idx] = self.total_turn
        if self.master_cd_until_turn then
            self.master_cd_until_turn[best_idx] = self.total_turn + math.max(1, sm.cd or 10)
        end
        if self._turn_master_skills then
            self._turn_master_skills[#self._turn_master_skills + 1] = tostring(best_idx)
        end
        inc_tel("mc_used_count", 1)
        if active_telemetry and active_telemetry.mc_used_turns then
            active_telemetry.mc_used_turns[#active_telemetry.mc_used_turns + 1] = turn_no
        end
        self.last_cast_copyable = tactical.is_copyable_buff(sm.tags or 0)
        belief_mod.record_cast(self.belief, self.total_turn, 7, 19 + best_idx, best_target - 1, best_offense, best_turns)
        M.accelerate_skill_anim(self.profile)
        M.wait_turn_begin_fast(self.profile)
        return 1
    end
end

-- ---------------------------------------------------------------- 局部纯函数

function M.enemy_name_priority_bonus(turn, pos)
    local keys = turn.directive.name_priority or {}
    local nm = turn.enemy_name[pos]
    if #keys == 0 or not nm or nm == "" then return 0 end
    for i = 1, #keys do
        local key = keys[i]
        if key and key ~= "" and string.find(nm, key, 1, true) then
            return 120.0 - math.min(i - 1, 8) * 10.0
        end
    end
    return 0
end

replace_state = function(dst, src)
    for k in pairs(dst) do dst[k] = nil end
    for k, v in pairs(src) do dst[k] = v end
end
M.replace_state = replace_state

count_alive = function(hp)
    local c = 0
    for i = 1, 6 do if (hp[i] or 0) > 0 then c = c + 1 end end
    return c
end
M.count_alive = count_alive

max_alive_hp = function(hp, n)
    local mx = 0
    for i = 1, (n or 6) do if (hp[i] or 0) > mx then mx = hp[i] end end
    return mx
end
M.max_alive_hp = max_alive_hp

highest_alive = function(hp, n)
    local best = nil
    local best_hp = 0
    for i = 1, (n or 6) do
        if (hp[i] or 0) > best_hp then
            best_hp = hp[i]
            best = i
        end
    end
    return best
end
M.highest_alive = highest_alive

lowest_alive = function(hp)
    local best = nil
    local best_hp = math.huge
    for i = 1, 6 do
        if (hp[i] or 0) > 0 and hp[i] < best_hp then
            best_hp = hp[i]
            best = i
        end
    end
    return best
end
M.lowest_alive = lowest_alive

function M.any_alive(hp)
    for i = 1, 6 do if (hp[i] or 0) > 0 then return true end end
    return false
end

--- 职阶克制（与 detect.classAdvantage 逐项平移；0..14）。
classify_advantage = function(atk_cls, def_cls)
    if atk_cls < 0 or def_cls < 0 then return 1.0 end
    if atk_cls == 7 then
        if def_cls == 12 then return 0.5 end
        if def_cls == 0 then return 1.0 end
        return 1.5
    end
    if atk_cls == 1 then
        if def_cls == 3 or def_cls == 7 then return 2.0 end
        if def_cls == 2 or def_cls == 8 then return 0.5 end
        return 1.0
    elseif atk_cls == 2 then
        if def_cls == 1 or def_cls == 7 then return 2.0 end
        if def_cls == 3 or def_cls == 8 then return 0.5 end
        return 1.0
    elseif atk_cls == 3 then
        if def_cls == 2 or def_cls == 7 then return 2.0 end
        if def_cls == 1 or def_cls == 8 then return 0.5 end
        return 1.0
    elseif atk_cls == 4 then
        if def_cls == 5 or def_cls == 7 or def_cls == 14 then return 2.0 end
        if def_cls == 6 or def_cls == 8 then return 0.5 end
        return 1.0
    elseif atk_cls == 5 then
        if def_cls == 6 or def_cls == 7 or def_cls == 14 then return 2.0 end
        if def_cls == 4 or def_cls == 8 then return 0.5 end
        return 1.0
    elseif atk_cls == 6 then
        if def_cls == 4 or def_cls == 7 or def_cls == 14 then return 2.0 end
        if def_cls == 5 or def_cls == 8 then return 0.5 end
        return 1.0
    elseif atk_cls == 8 then
        if def_cls == 11 or def_cls == 7 then return 2.0 end
        if def_cls == 9 then return 0.5 end
        return 1.0
    elseif atk_cls == 9 then
        if def_cls == 8 or def_cls == 7 or def_cls == 14 then return 2.0 end
        if def_cls == 11 then return 0.5 end
        return 1.0
    elseif atk_cls == 10 then
        if def_cls == 4 or def_cls == 5 or def_cls == 6 then return 1.5 end
        if def_cls == 12 or def_cls == 7 then return 2.0 end
        if def_cls == 1 or def_cls == 2 or def_cls == 3 or def_cls == 13 then return 0.5 end
        return 1.0
    elseif atk_cls == 11 then
        if def_cls == 9 or def_cls == 7 then return 2.0 end
        if def_cls == 8 then return 0.5 end
        return 1.0
    elseif atk_cls == 12 then
        if def_cls == 7 or def_cls == 12 or def_cls == 13 then return 2.0 end
        if def_cls == 10 then return 0.5 end
        return 1.0
    elseif atk_cls == 13 then
        if def_cls == 1 or def_cls == 2 or def_cls == 3 then return 1.5 end
        if def_cls == 10 or def_cls == 7 then return 2.0 end
        if def_cls == 4 or def_cls == 5 or def_cls == 6 or def_cls == 12 then return 0.5 end
        return 1.0
    end
    if def_cls == 7 then return 1.5 end
    return 1.0
end
M.class_advantage = classify_advantage

--- 带从者 id 与 7-2 阶段修正的职阶克制倍率（兼容 class_advantage）。
function M.class_advantage_for_servant(atk_cls, def_cls, atk_id, enemy_phase)
    if type(enemy_phase) == "number" and enemy_phase >= 1 and enemy_phase <= 7 then
        local pm = tactical.maris_seven_advantage(enemy_phase, atk_cls)
        if pm ~= nil then return pm end
    end
    if type(atk_id) == "number" and atk_id > 0 then
        local sm = tactical.special_servant_advantage(atk_id, def_cls)
        if sm ~= nil then return sm end
    end
    return classify_advantage(atk_cls, def_cls)
end

return M
