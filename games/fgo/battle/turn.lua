-- Smart 模式 Turn 状态机与选卡评分。
-- 槽位/敌位/卡位均为 1 基；颜色/相性/职阶枚举 0 基；dayayn 使用 Svc.*。

local bh = require("shared.battle_host")
local cards = require("battle.cards")
local planner = require("battle.planner")
local belief_mod = require("battle.belief")
local directive_mod = require("battle.directive")
local strategy_mod = require("battle.strategy")
local tactical = require("battle.tactical")
local skills = require("battle.skills")

local M = {}

local sleep = skills.sleep
local cancelled = skills.cancelled

local function copy_value(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do
        out[k] = copy_value(val)
    end
    return out
end

local function copy_array6(src)
    local out = {}
    for i = 1, 6 do out[i] = src[i] or 0 end
    return out
end

local function fetch_enemy_hp_all()
    local raw = bh.enemy_hp_all()
    local out = {}
    for i = 1, 6 do out[i] = tonumber(raw[i]) or 0 end
    return out
end

local function valid_perm(cur, need)
    for i = 1, need do
        if cur[i] >= 5 then return false end
        for j = i + 1, need do
            if cur[j] == cur[i] then return false end
        end
    end
    return true
end

local function advance_perm(cur, need)
    local pos = need
    while pos > 0 do
        pos = pos - 1
        cur[pos + 1] = cur[pos + 1] + 1
        if cur[pos + 1] < 5 then return true end
        cur[pos + 1] = 0
    end
    return false
end

local function parse_card_combo(raw)
    if type(raw) ~= "string" then return nil end
    if #raw ~= 3 then return nil end
    local out = {}
    for i = 1, 3 do
        local b = string.byte(raw, i)
        if b < 48 or b > 50 then return nil end
        out[i] = b - 48
    end
    return out
end

--- 选卡评分（1 基数组，picks 值 1..5 普通卡 / 6..8 宝具位）。
local function evaluate(picks, color8, sealed5, resist8, crit5, group8, np_not_ready, eval_ctx)
    local chain_error = false
    for i = 1, #picks do
        local p = picks[i]
        if p <= 5 and sealed5[p] then chain_error = true end
    end
    local seen = { false, false, false }
    local distinct = 0
    local only_color = 0
    for i = 1, #picks do
        local c = color8[picks[i]]
        if not seen[c + 1] then
            seen[c + 1] = true
            distinct = distinct + 1
            only_color = c
        end
    end
    local code
    if distinct == 1 then code = only_color
    elseif distinct == 3 then code = 3
    else code = -1 end
    local fb
    if code == 3 then fb = 7 else fb = bit.lshift(1, color8[picks[1]]) end
    local turn_color_w = { [0] = 1.0, [1] = 0.8, [2] = 1.5 }
    local score = 0.0
    for i = 1, #picks do
        local p = picks[i]
        if p <= 5 then
            local bonus = (bit.band(fb, 4) ~= 0 and 0.5 or 0) + (bit.band(fb, 1) ~= 0 and 0.1 or 0)
            local crit_boost = crit5[p]
            if bit.band(fb, 2) ~= 0 then crit_boost = crit_boost + 0.2 end
            local g = group8[p]
            local atk_w
            if g < 3 then
                atk_w = 0.85 + 0.15 * math.min(1.6, math.max(1000, eval_ctx.servant_atk[g + 1]) / 10000.0)
            else
                atk_w = 1.0
            end
            local term = (bonus + cards.position_weight[i] * turn_color_w[color8[p]]) * (1.0 + math.min(1.0, crit_boost))
                + ((code == 2) and 1.0 or 0.0)
            if eval_ctx.first_buster and code ~= 3 and i == 1 and color8[p] == 2 then term = term + 0.45 end
            if eval_ctx.finish_low_hp and color8[p] == 2 then term = term + 0.28 end
            score = score + term * resist8[p] * atk_w * (sealed5[p] and 0.0 or 1.0)
        end
    end
    if code == 3 then score = score + 2.6 end
    if eval_ctx.prefer_same_color_chain and code >= 0 and code <= 2 then score = score + 3.5 end
    if eval_ctx.preferred_combo then
        local pat = eval_ctx.preferred_combo
        if picks[1] <= 5 and picks[2] <= 5 and picks[3] <= 5 and
            color8[picks[1]] == pat[1] and color8[picks[2]] == pat[2] and color8[picks[3]] == pat[3] then
            score = score + 8.0
        end
        if pat[1] == 2 or pat[2] == 2 or pat[3] == 2 then
            local has_np = false
            local card_colors = {}
            local card_n = 0
            for i = 1, #picks do
                local p = picks[i]
                if p > 5 then
                    has_np = true
                elseif card_n < 2 then
                    card_n = card_n + 1
                    card_colors[card_n] = color8[p]
                end
            end
            if has_np and card_n == 2 and card_colors[1] == 2 and card_colors[2] == 2 then
                score = score + 6.0
            end
        end
    end
    local same_group = true
    local base_group = group8[picks[1]]
    for i = 2, #picks do
        if group8[picks[i]] ~= base_group then same_group = false end
    end
    if eval_ctx.multi_kill then
        local switches = 0
        local prev = nil
        for i = 1, #picks do
            local p = picks[i]
            if p <= 5 then
                local g = group8[p]
                if prev ~= nil and g ~= prev then switches = switches + 1 end
                prev = g
            end
        end
        score = score + 5.5 * switches
        if same_group then score = score - 4.5 end
    elseif (not chain_error) and same_group then
        local grp_bonus
        if code == -1 then grp_bonus = 2.4
        elseif code == 3 then grp_bonus = 4.4
        else grp_bonus = 3.8 end
        score = score + grp_bonus * resist8[picks[1]]
    end
    if code == 0 then
        local seen_groups = { false, false, false }
        local count = 0
        for i = 1, #picks do
            local p = picks[i]
            if p <= 5 then
                local g = group8[p]
                if g < 3 and np_not_ready[g + 1] and not seen_groups[g + 1] then
                    seen_groups[g + 1] = true
                    count = count + 1
                end
            end
        end
        local arts_w = eval_ctx.prefers_np_recharge and 3.2 or 2.1
        score = score + arts_w * count
    elseif eval_ctx.prefers_np_recharge then
        if color8[picks[1]] == 0 then score = score + 0.9 end
        for i = 1, #picks do
            local p = picks[i]
            if p <= 5 and color8[p] == 0 then
                local g = group8[p]
                if g < 3 and np_not_ready[g + 1] then score = score + 0.55 end
            end
        end
    end
    if code == 1 then score = score + 3.0 end
    if eval_ctx.prefers_np_recharge then
        local first_np = #picks > 0 and picks[1] > 5
        score = score + planner.hand_np_gain(color8, picks, first_np) * 0.18
    end
    return score
end

-- ---------------------------------------------------------------- Turn

local Turn = {}
Turn.__index = Turn

skills.install_turn_methods(Turn)

function M.new(opts)
    opts = opts or {}
    local self = setmetatable({}, Turn)
    self.profile = opts.profile or "fast"
    self.directive = opts.directive and copy_value(opts.directive) or directive_mod.new_directive()
    self.rule = opts.rule or nil
    self.servant_id = { 0, 0, 0 }
    self.servant_class = { -1, -1, -1 }
    self.servant_np_lv = { 1, 1, 1 }
    self.servant_skill_lv = { { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 } }
    self.enemy_class = { -1, -1, -1, -1, -1, -1 }
    self.stage = 0
    self.stage_turn = 0
    self.stage_total = 0
    self.enemy_hp = { 0, 0, 0, 0, 0, 0 }
    self.enemy_name = { "", "", "", "", "", "" }
    self.target = 3
    self.countdown_s = { { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 } }
    self.main_carry = 1
    self.speed_checked = false
    self.total_turn = 0
    self.override_applied_stage = 0
    self.prev_enemy_hp = { 0, 0, 0, 0, 0, 0 }
    self.immortal_mask = { false, false, false, false, false, false }
    self.immortal_zero_streak = { 0, 0, 0, 0, 0, 0 }
    self.last_target_damage_check = nil
    self.base_directive = nil
    self.directive_initialized = false
    self.variant_resolved = false
    self.wave_patch = nil
    self.wave_patch_stage = -1
    self.limited_adaptive = false
    self.belief = belief_mod.new()
    self.master_used_turn = { -1, -1, -1 }
    self.master_cd_until_turn = { 0, 0, 0 }
    self.servant_is_friend = { false, false, false }
    self.enemy_hp_max_seen = { 0, 0, 0, 0, 0, 0 }
    self.enemy_bar_index = { 1, 1, 1, 1, 1, 1 }
    self.enemy_just_broke = { false, false, false, false, false, false }
    self.enemy_guts_triggered = { false, false, false, false, false, false }
    self.enemy_np_cache = { { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 } }
    self.last_cast_copyable = false
    self.tactical_plan = nil
    self.order_changed = false
    self.skip_mc_probe = opts.skip_mc_probe == true
    self.skip_mc_turns = type(opts.skip_mc_turns) == "table" and opts.skip_mc_turns or {}
    self.pruned_skills = type(opts.pruned_skills) == "table" and opts.pruned_skills or {}
    self.telemetry = opts.telemetry or nil
    self._turn_servant_skills = {}
    self._turn_master_skills = {}
    self._turn_swap = ""
    self._turn_np = 0
    self._turn_target = 0
    self._turn_cards = ""
    return self
end

function Turn:isSlotFriend(pos)
    return self.servant_is_friend[pos] == true
end

function Turn:applyStageDirective()
    if not self.directive_initialized then
        self.base_directive = copy_value(self.directive)
        self.directive_initialized = true
    end
    self.directive = copy_value(self.base_directive)
    if self.limited_adaptive then
        self.directive.force_safe = true
        self.directive.prefer_arts_charge = true
        self.directive.no_wave_hold = true
        self.directive.focus_danger_np = true
    end
    local applied = false
    local o = directive_mod.find_stage_override(self.directive.stage_overrides, self.stage)
    if o then
        directive_mod.apply_stage_override(self.directive, o)
        applied = true
    end
    if self.limited_adaptive and not applied then
        self.directive.force_safe = true
        self.directive.prefer_arts_charge = true
        self.directive.no_wave_hold = true
        self.directive.focus_danger_np = true
    end
    if self.wave_patch and self.wave_patch_stage == self.stage then
        directive_mod.apply_patch(self.directive, self.wave_patch)
    end
    if self.override_applied_stage ~= self.stage then
        self.override_applied_stage = self.stage
        if applied then
            skills.tech_logf("info", "波次 %d 套用攻略波次覆盖: %s / %s", self.stage, self.directive.target_mode, self.directive.guide_name)
        end
    end
end

function Turn:applyVariantOverrides(v)
    if v.target_mode ~= nil then self.base_directive.target_mode = v.target_mode end
    if v.name ~= nil and v.name ~= "" then self.base_directive.guide_name = v.name end
    if v.guide_id ~= nil and v.guide_id ~= "" then self.base_directive.guide_id = v.guide_id end
    local fields = {
        "force_safe", "prefer_arts_charge", "no_wave_hold", "allow_support_np",
        "detect_immortal_boss", "focus_danger_np", "avoid_aoe_when_adds",
        "focus_immortal_for_guts", "prefer_same_color_chain", "protect_support",
        "disable_order_change",
        "stagger_aoe_np",
        "boss_copies_last_buff",
        "no_easy_kill_skip", "skip_copyable_buff", "prefer_stripper", "no_revive",
        "boss_charge_per_turn", "enemy_bars_total", "enemy_phase",
        "protect_shielder",
        "support_main_dps",
        "max_skills_per_turn", "hold_np_turns", "avoid_buff_skills",
        "disable_master_skills", "buff_remove_on_boss", "sync_buff_with_np",
        "card_combo", "limited_mystic_code",
    }
    for _, k in ipairs(fields) do
        if v[k] ~= nil then self.base_directive[k] = v[k] end
    end
end

function Turn:enemyNameSlotRoi(pos)
    if bh.enemy_grid() == 2 then
        local col = (pos - 1) % 3
        local row = math.floor((pos - 1) / 3)
        local x = 162 + col * 200 - row * 100
        local y = 2 + row * 99
        return x, y, 170, 26
    end
    local x = 70 + math.min(pos - 1, 2) * 250
    return x, 10, 200, 34
end

function Turn:refreshEnemyNames()
    local keys = self.directive.name_priority or {}
    if #keys == 0 then
        for i = 1, 6 do self.enemy_name[i] = "" end
        return
    end
    local max_slots = bh.enemy_grid() == 2 and 6 or 3
    for pos = 1, max_slots do
        if (self.enemy_hp[pos] or 0) <= 0 then
            self.enemy_name[pos] = ""
        else
            local name = bh.enemy_name(pos)
            local trimmed = (name:gsub("^%s+", ""):gsub("%s+$", ""))
            if trimmed == "" then
                self.enemy_name[pos] = ""
            else
                local changed = self.enemy_name[pos] ~= trimmed
                self.enemy_name[pos] = trimmed
                if changed then
                    local x, y, w, h = self:enemyNameSlotRoi(pos)
                    skills.tech_logf("info", "敌方名字: 位%d '%s' (roi=%d,%d,%d,%d)", pos, trimmed, x, y, w, h)
                end
            end
        end
    end
end

function Turn:anyAliveEnemyNamed()
    local max_slots = bh.enemy_grid() == 2 and 6 or 3
    for i = 1, max_slots do
        if (self.enemy_hp[i] or 0) > 0 and self.enemy_name[i] ~= "" then return true end
    end
    return false
end

function Turn:resolveVariant()
    if self.variant_resolved then return end
    local variants = self.base_directive and self.base_directive.variants or {}
    if #variants == 0 then
        self.variant_resolved = true
        return
    end
    local alive = 0
    local max_hp = 0
    for i = 1, 6 do
        local hp = self.enemy_hp[i] or 0
        if hp > 0 then
            alive = alive + 1
            if hp > max_hp then max_hp = hp end
        end
    end
    if alive == 0 then return end
    self.variant_resolved = true
    for _, v in ipairs(variants) do
        local skip = false
        if (v.min_enemy_hp or 0) > 0 and max_hp < v.min_enemy_hp then skip = true end
        if (not skip) and (v.max_enemy_hp or 0) > 0 and max_hp > v.max_enemy_hp then skip = true end
        if (not skip) and (v.min_enemies or 0) > 0 and alive < v.min_enemies then skip = true end
        if (not skip) and (v.max_enemies or 0) > 0 and alive > v.max_enemies then skip = true end
        if not skip then
            self:applyVariantOverrides(v)
            self:applyStageDirective()
            local nm
            if v.name and v.name ~= "" then nm = v.name
            elseif self.base_directive.guide_name and self.base_directive.guide_name ~= "" then nm = self.base_directive.guide_name
            else nm = "-" end
            local mc = (self.base_directive.limited_mystic_code and self.base_directive.limited_mystic_code ~= "") and self.base_directive.limited_mystic_code or "-"
            skills.tech_logf("info", "战斗变体命中: %s (hp_max=%d alive=%d mode=%s mc=%s)", nm, max_hp, alive, self.base_directive.target_mode, mc)
            return
        end
    end
end

function Turn:buildHookState(st)
    local charge_step = self.directive.boss_charge_per_turn or 1
    local bars_total = self.directive.enemy_bars_total or 0
    local enemy_np_full = st.enemy_np_full == true
    local enemy_np_imminent = false
    local master_ready = { false, false, false }
    for i = 1, 3 do
        master_ready[i] = self.total_turn >= (self.master_cd_until_turn[i] or 0)
    end
    local state = {
        turn = self.total_turn,
        stage = self.stage,
        stage_turn = self.stage_turn,
        is_final_wave = st.is_final_wave,
        enemy_phase = self.directive.enemy_phase or 0,
        casts_this_turn = belief_mod.casts_on_turn(self.belief, self.total_turn),
        skill_cap = self.directive.max_skills_per_turn or 0,
        last_cast_copyable = self.last_cast_copyable == true,
        master_ready = master_ready,
        party = {},
        enemies = {},
    }
    if self.stage_total > 0 then state.stage_total = self.stage_total end
    for i = 1, 3 do
        local sid = self.servant_id[i] or 0
        local po = {
            slot = i,
            id = sid,
            cls = self.servant_class[i],
            alive = self:slotActive(i),
            np = st.np[i],
            is_friend = self:isSlotFriend(i),
            is_main_carry = (i == self.main_carry),
        }
        if st.hp_scanned then po.hp = st.hp[i] end
        state.party[i] = po
    end
    local max_slots = bh.enemy_grid() == 2 and 6 or 3
    for i = 1, max_slots do
        local hp = self.enemy_hp[i] or 0
        local alive = hp > 0
        local en = self.enemy_np_cache[i] or { 0, 0 }
        local np_cur = tonumber(en[1]) or 0
        local np_max = tonumber(en[2]) or 0
        local np_full = alive and np_max > 0 and np_cur >= np_max
        local np_next_full = alive and planner.is_enemy_np_imminent(np_cur, np_max, charge_step)
        if np_full then enemy_np_full = true end
        if np_next_full then enemy_np_imminent = true end
        local bar_idx = self.enemy_bar_index[i] or 1
        local eo = {
            slot = i,
            hp = hp,
            max_hp = self.enemy_hp_max_seen[i] or hp,
            bar = bar_idx,
            bars_total = bars_total,
            bars_remaining = bars_total > 0 and math.max(1, bars_total - bar_idx + 1) or 0,
            np_cur = np_cur,
            np_max = np_max,
            np_full = np_full,
            np_next_full = np_next_full,
            just_broke = self.enemy_just_broke[i] == true,
            suspected_guts = self.enemy_guts_triggered[i] == true or self.immortal_mask[i] == true,
            alive = alive,
        }
        if self.enemy_class[i] >= 0 then eo.cls = self.enemy_class[i] end
        if self.enemy_name[i] ~= "" then eo.name = self.enemy_name[i] end
        state.enemies[i] = eo
    end
    state.enemy_np_full = enemy_np_full
    state.enemy_np_imminent = enemy_np_imminent
    if enemy_np_full then
        st.enemy_np_full = true
        st.enemy_np_scanned = true
    end
    return state
end

function Turn:logHookPatch(hook_name, changed)
    if not changed then return end
    local d = self.directive
    local id = self.rule and self.rule.id or ""
    skills.tech_logf(
        "info",
        "[TS] 策略 %s %s 指令已更新 target_mode=%s force_safe=%s prefer_arts_charge=%s hold_np=%d card_combo='%s' avoid_buff=%s name_priority=%d",
        id, hook_name, d.target_mode, tostring(d.force_safe), tostring(d.prefer_arts_charge), d.hold_np_turns or 0,
        d.card_combo or "", tostring(d.avoid_buff_skills), #(d.name_priority or {})
    )
end

function Turn:runStrategyHooks(st)
    self.tactical_plan = nil
    if not self.rule then return end
    local hooks = self.rule.hooks or {}
    local raw_strat = self.rule.strategy
    local tac_rules = type(raw_strat) == "table" and raw_strat.tactical_rules or nil
    if not hooks.on_wave_start and not hooks.on_turn and type(tac_rules) ~= "table" then return end
    local src = raw_strat or self.rule.id
    local state = self:buildHookState(st)
    if self.stage_turn == 1 then
        self.wave_patch = nil
        self.wave_patch_stage = self.stage
        if hooks.on_wave_start then
            local patch, err = strategy_mod.invoke_hook(src, "onWaveStart", state)
            if err then
                skills.tech_logf("error", "[TS] 策略 %s onWaveStart 调用失败: %s", self.rule.id or "", err)
            elseif patch then
                self.wave_patch = patch
                self.wave_patch_stage = self.stage
                local changed = directive_mod.apply_patch(self.directive, patch)
                self:logHookPatch("onWaveStart", changed)
            end
        end
    end
    if type(tac_rules) == "table" and #tac_rules > 0 then
        local tplan = tactical.eval_rules(tac_rules, state)
        self.tactical_plan = tplan
        if next(tplan.directive_patch) ~= nil then
            local valid, perr = directive_mod.validate_patch(tplan.directive_patch)
            if valid then
                local changed = directive_mod.apply_patch(self.directive, valid)
                self:logHookPatch("tactical", changed)
            else
                skills.tech_logf("error", "[TS] 策略 %s tactical_rules patch 非法: %s", self.rule.id or "", tostring(perr))
            end
        end
        if #tplan.matched > 0 then
            skills.tech_logf("debug", "[TS] 战术规则命中: %s", table.concat(tplan.matched, ","))
        end
    end
    if hooks.on_turn then
        local patch, err = strategy_mod.invoke_hook(src, "onTurn", state)
        if err then
            skills.tech_logf("error", "[TS] 策略 %s onTurn 调用失败: %s", self.rule.id or "", err)
        elseif patch then
            local changed = directive_mod.apply_patch(self.directive, patch)
            self:logHookPatch("onTurn", changed)
        end
    end
    if #(self.directive.name_priority or {}) > 0 and not self:anyAliveEnemyNamed() then
        self:refreshEnemyNames()
    end
end

function Turn:captureTurnState()
    local st = {
        np = { 0, 0, 0 },
        hp = { 999999, 999999, 999999 },
        hp_scanned = false,
        enemy_hp_max = 0,
        enemy_hp_sum = 0,
        enemy_alive = 0,
        hp_readable = false,
        enemy_np_full = false,
        enemy_np_scanned = false,
        waves_left = 0,
        is_final_wave = false,
    }
    local positions = {}
    for i = 1, 3 do
        if self:slotActive(i) then positions[#positions + 1] = i end
    end
    if #positions > 0 then
        local np_all = bh.field_servant_np_list(positions)
        for _, i in ipairs(positions) do st.np[i] = np_all[i] or -1 end
    end
    for i = 1, 6 do
        local hp = self.enemy_hp[i] or 0
        st.enemy_hp_sum = st.enemy_hp_sum + hp
        if hp > 0 then st.enemy_alive = st.enemy_alive + 1 end
        if hp > st.enemy_hp_max then st.enemy_hp_max = hp end
    end
    st.hp_readable = st.enemy_hp_sum > 0
    if not st.hp_readable then
        local alive_cls = 0
        for i = 1, 6 do
            if self.enemy_class[i] >= 0 then alive_cls = alive_cls + 1 end
        end
        if alive_cls > 0 then st.enemy_alive = alive_cls end
    end
    st.is_final_wave = self.stage_total > 0 and self.stage >= self.stage_total
    st.waves_left = self.stage_total > 0 and math.max(0, self.stage_total - self.stage) or 1
    return st
end

function Turn:updateTeamPlan(st)
    local best_pos = 1
    local best_score = -1000.0
    for i = 1, 3 do
        if self:slotActive(i) then
            local atk_f = math.max(1000, self:atkOf(i)) / 10000.0
            local adv = self:bestAdvantageForServant(i, st)
            local np_t = self:npTypeOf(i)
            local sid = self.servant_id[i]
            local is_meta_sup = sid ~= 0 and bh.support_is_meta(sid)
            local is_support_dps = self.directive.support_main_dps and self:isSlotFriend(i)
            local role_fit
            if is_meta_sup then
                role_fit = 0.45
            elseif np_t == 2 then
                -- 支援型宝具不等于支援从者（如超人俄里翁以暴击/普攻为主 DPS）。
                role_fit = is_support_dps and 1.25 or 0.35
            elseif np_t == 0 then
                if st.enemy_alive <= 1 or (st.enemy_hp_max >= 55000 and st.is_final_wave) then role_fit = 1.35 else role_fit = 0.95 end
            else
                if st.enemy_alive >= 2 then role_fit = 1.35 else role_fit = 1.05 end
            end
            local np_ready_bonus
            if st.np[i] >= 100 then np_ready_bonus = 0.65
            elseif st.np[i] >= 50 then np_ready_bonus = 0.25
            else np_ready_bonus = 0.0 end
            local meta = self:metaOf(i)
            local np_s = meta and ((meta.np_score or 0) / 40.0) or 0.0
            local np_mult = skills.np_dmg_scale(self.servant_np_lv[i] or 1)
            local sk_mult = skills.skill_dmg_scale(self.servant_skill_lv[i])
            local score = atk_f * adv * role_fit * np_mult * sk_mult + np_ready_bonus + np_s
            -- 助战主 DPS 优先：终章等关卡明确借好友主 DPS 时，把充能/增伤/减益目标锁定助战位。
            if is_support_dps then
                score = score + 8.0
            end
            if score > best_score then
                best_score = score
                best_pos = i
            end
        end
    end
    self.main_carry = best_pos
end

function Turn:syncServantStatsFromTeam(friend)
    local tc = bh.team_get()
    if not tc or not tc.valid then return end
    for i = 1, 3 do
        if friend[i] then
            if tc.support_np_lv > 0 then self.servant_np_lv[i] = tc.support_np_lv end
            if tc.support_skills_ten == 3 then
                self.servant_skill_lv[i] = { 10, 10, 10 }
            elseif tc.support_skills_ten > 0 then
                self.servant_skill_lv[i] = { 8, 8, 8 }
            end
        else
            local tc_skill = tc.servant_skill_lvs and tc.servant_skill_lvs[i]
            if tc.servant_classes[i] == self.servant_class[i] or (tc.servant_ids[i] ~= 0 and tc.servant_ids[i] == self.servant_id[i]) then
                if tc.servant_np_lvs[i] > 0 then self.servant_np_lv[i] = tc.servant_np_lvs[i] end
                if tc_skill and (tc_skill[1] > 0 or tc_skill[2] > 0 or tc_skill[3] > 0) then
                    self.servant_skill_lv[i] = { tc_skill[1], tc_skill[2], tc_skill[3] }
                end
            end
        end
    end
    local s = self.servant_skill_lv
    bh.log("debug", skills.fmt(
        "前排宝具/技能感知：宝具=%d,%d,%d 技能=[%d/%d/%d | %d/%d/%d | %d/%d/%d]",
        self.servant_np_lv[1], self.servant_np_lv[2], self.servant_np_lv[3],
        s[1][1], s[1][2], s[1][3], s[2][1], s[2][2], s[2][3], s[3][1], s[3][2], s[3][3]
    ))
end

function Turn:syncSubstituteStats(pos, is_friend)
    local tc = bh.team_get()
    if not tc or not tc.valid then return end
    if is_friend then
        if tc.support_np_lv > 0 then self.servant_np_lv[pos] = tc.support_np_lv end
        return
    end
    for k = 4, 6 do
        local cond = (self.servant_id[pos] ~= 0 and tc.servant_ids[k] == self.servant_id[pos]) or
            (tc.servant_classes[k] >= 0 and tc.servant_classes[k] == self.servant_class[pos] and (tc.servant_np_lvs[k] or 0) > 0)
        if cond then
            if (tc.servant_np_lvs[k] or 0) > 0 then self.servant_np_lv[pos] = tc.servant_np_lvs[k] end
            local sk = tc.servant_skill_lvs[k]
            if sk and (sk[1] or 0) > 0 then
                self.servant_skill_lv[pos] = { sk[1], sk[2], sk[3] }
            end
            break
        end
    end
end

function Turn:resolveServantSlot(pos)
    local tries = 0
    local cls = -1
    while tries < 3 and not cancelled() do
        local c = bh.field_servant_class_rank(pos)
        if c ~= nil then cls = c end
        if cls >= 0 then
            local id = bh.field_servant_id(pos, cls)
            if id ~= 0 then
                self.servant_id[pos] = id
                self.servant_class[pos] = cls
                return
            end
            if tries >= 1 then break end
        elseif tries >= 1 then
            break
        end
        sleep(self.profile == "fast" and 100 or 160)
        skills.refresh_or_log()
        tries = tries + 1
    end
    self.servant_id[pos] = 0
    self.servant_class[pos] = cls
    if cls >= 0 then
        local r = self:rowOf(pos)
        if r then self.servant_class[pos] = r.class or cls end
    end
end

function Turn:chooseTacticalTarget(st, skills_cast)
    if not st.hp_readable or st.enemy_alive == 0 then return end
    if skills_cast then
        local positions = {}
        for i = 1, 3 do
            if self:slotActive(i) and st.np[i] < 100 and self:npTypeOf(i) == 0 then
                positions[#positions + 1] = i
            end
        end
        if #positions > 0 then
            local np_all = bh.field_servant_np_list(positions)
            for _, i in ipairs(positions) do st.np[i] = np_all[i] or -1 end
        end
    end
    local carrier = nil
    local carrier_atk = -1
    for i = 1, 3 do
        if self:slotActive(i) and st.np[i] >= 100 and self:npTypeOf(i) == 0 then
            local atk = self:atkOf(i)
            if carrier == nil or atk > carrier_atk then
                carrier = i
                carrier_atk = atk
            end
        end
    end
    local danger = self:enemyDangerRatings(self.enemy_hp)
    local best_tgt = self:bestTargetSlot(self.enemy_hp, carrier, danger)
    local prev = self.target
    self.target = best_tgt
    if self.stage_turn == 1 or self.target ~= prev or (self.enemy_hp[prev] or 0) <= 0 or self.immortal_mask[prev] then
        if skills.close_enemy_status_popup() then skills.refresh_or_log() end
        if bh.is_turn_begin() or bh.are_command_cards_visible() or bh.has_skill_selection_overlay() then
            skills.ensure_enemy_targeted(self.target)
            sleep(self.profile == "fast" and 60 or 120)
        else
            skills.tech_log("warn", "当前未确认可点击敌位的战斗界面，跳过敌位预选")
        end
    end
end

function Turn:anyDpsStillCharging(ready)
    for i = 1, 3 do
        if self:slotActive(i) and self:npTypeOf(i) ~= 2 and not ready[i] then return true end
    end
    return false
end

function Turn:selectCard()
    skills.ensure_battle_speed_2x(self.profile, self)
    local ready = bh.is_hougu_ready_at_cards()
    local support_buf, area_buf, targeted_buf = {}, {}, {}
    local np_hold = self:isHoldingNp()
    if not np_hold then
        for j = 1, 3 do
            if ready[j] and self:slotActive(j) then
                if self.servant_id[j] == 0 then
                    area_buf[#area_buf + 1] = j
                else
                    local cat = self:npTypeOf(j)
                    if cat == 0 then
                        targeted_buf[#targeted_buf + 1] = j
                    elseif cat == 1 then
                        area_buf[#area_buf + 1] = j
                    else
                        support_buf[#support_buf + 1] = j
                    end
                end
            end
        end
    end
    local sum_hp, alive, max_hp = 0, 0, 0
    for i = 1, 6 do
        local hp = self.enemy_hp[i] or 0
        sum_hp = sum_hp + hp
        if hp > 0 then alive = alive + 1 end
        if hp > max_hp then max_hp = hp end
    end
    local hp_readable = sum_hp > 0
    local is_final = self.stage_total > 0 and self.stage >= self.stage_total
    local fast = self.profile == "fast"
    local safe = self.profile == "safe"
    local conservative = safe or is_final
    local break_uncertain = self.directive.target_mode == "focus_boss_first" or
        self.directive.target_mode == "rush_break" or self.directive.detect_immortal_boss

    if #area_buf > 1 then
        for a = 1, #area_buf do
            for b = a + 1, #area_buf do
                if self:estAoeNpDmg(area_buf[b], conservative) > self:estAoeNpDmg(area_buf[a], conservative) then
                    area_buf[a], area_buf[b] = area_buf[b], area_buf[a]
                end
            end
        end
    end

    local has_multi_bars = false
    local bars_total = self.directive.enemy_bars_total or 0
    if bars_total > 1 then
        for i = 1, 6 do
            if (self.enemy_hp[i] or 0) > 0 and (self.enemy_bar_index[i] or 1) < bars_total then
                has_multi_bars = true
                break
            end
        end
    end
    local suppress_easy_kill = self.directive.no_easy_kill_skip
        or self.directive.focus_immortal_for_guts
        or self.directive.detect_immortal_boss
        or has_multi_bars
    local final_easy_kill = (not suppress_easy_kill) and is_final and hp_readable and
        ((alive == 1 and max_hp <= (fast and 12000 or 5000)) or
            (alive <= 3 and sum_hp <= (fast and 15000 or 6000)))
    local area_sum_thresh = fast and 10000 or 14000
    local area_solo_thresh = fast and 24000 or 28000
    local block_aoe_adds = self.directive.avoid_aoe_when_adds and hp_readable and alive >= 2
    local keep_area = (not final_easy_kill) and (not block_aoe_adds) and
        (is_final or (not hp_readable) or (alive >= 2 and sum_hp > area_sum_thresh) or (alive == 1 and max_hp > area_solo_thresh))
    local sim_hp = copy_array6(self.enemy_hp)
    local kept_area = {}
    if keep_area then
        -- stagger_aoe_np：多敌（X-G 种子回合）时每回合只排 1 个攻击光炮，
        -- 把其余已就绪光炮留到下一回合继续清种子/压 Boss，避免下回合断档。
        local max_area_np = (self.directive.stagger_aoe_np and alive >= 2) and 1 or 99
        for _, j in ipairs(area_buf) do
            if #kept_area >= max_area_np then break end
            local skip = false
            if hp_readable and #kept_area > 0 and not break_uncertain then
                local left_hp = skills.max_alive_hp(sim_hp, 6)
                if fast and left_hp <= 4000 then break end
                if not (is_final and safe) and left_hp <= 2500 then break end
            end
            kept_area[#kept_area + 1] = j
            if hp_readable then
                local dmg = self:estAoeNpDmg(j, conservative)
                for e = 1, 6 do sim_hp[e] = math.max(0, sim_hp[e] - dmg) end
            end
        end
    end
    area_buf = kept_area

    local st_base = fast and 18000 or 22000
    local keep_targeted = (not final_easy_kill) and (is_final or (not hp_readable) or max_hp > st_base + 12000 * #area_buf)
    if not keep_targeted then targeted_buf = {} end

    local keep_support
    if final_easy_kill then
        keep_support = false
    elseif self.directive.allow_support_np or self.directive.target_mode == "stall_survive" then
        keep_support = true
    elseif fast then
        keep_support = (is_final and ((not hp_readable) or max_hp >= 45000)) or (hp_readable and max_hp >= 85000)
    else
        keep_support = (is_final and ((not hp_readable) or max_hp >= 22000)) or (not hp_readable) or
            (alive >= 2 and sum_hp >= 50000) or max_hp >= 55000
    end
    if not keep_support then support_buf = {} end

    local danger = self:enemyDangerRatings(self.enemy_hp)
    local prev_target = self.target
    local tgt_before = prev_target
    if hp_readable then
        if #targeted_buf > 0 or (self.enemy_hp[prev_target] or 0) <= 0 or self.immortal_mask[prev_target] or
            self.directive.target_mode == "adds_first" or self.directive.target_mode == "focus_boss_first" then
            local hp_ref = skills.any_alive(sim_hp) and sim_hp or self.enemy_hp
            local sc_pos = #targeted_buf > 0 and targeted_buf[1] or nil
            tgt_before = self:bestTargetSlot(hp_ref, sc_pos, danger)
        end
    end
    self.target = tgt_before
    if hp_readable and (self.target ~= prev_target or (self.enemy_hp[prev_target] or 0) <= 0) then
        skills.ensure_enemy_targeted(self.target)
        sleep(fast and 70 or 150)
        skills.refresh_or_log()
    end

    local kept_st = {}
    local sim_tgt = self.target
    for _, j in ipairs(targeted_buf) do
        local skip_j = false
        if hp_readable and #kept_st > 0 and not break_uncertain then
            if not skills.any_alive(sim_hp) then break end
            if sim_hp[sim_tgt] <= 0 or (self:hasNonImmortalAlive(sim_hp) and self.immortal_mask[sim_tgt]) then
                sim_tgt = self:bestTargetSlot(sim_hp, j, danger)
            end
            if fast and sim_hp[sim_tgt] <= 4000 then break end
        end
        if hp_readable and sim_hp[sim_tgt] <= 0 and not is_final then
            skip_j = true
        end
        if not skip_j then
            kept_st[#kept_st + 1] = j
            if hp_readable then
                local dmg = self:estSingleNpDmg(j, sim_tgt, conservative)
                sim_hp[sim_tgt] = math.max(0, sim_hp[sim_tgt] - dmg)
                if skills.any_alive(sim_hp) and sim_hp[sim_tgt] == 0 then
                    sim_tgt = self:bestTargetSlot(sim_hp, nil, danger)
                end
            end
        end
    end
    targeted_buf = kept_st
    self.target = sim_tgt

    local hougu_picks = {}
    for _, j in ipairs(support_buf) do
        if #hougu_picks < 3 then hougu_picks[#hougu_picks + 1] = j + 5 end
    end
    for _, j in ipairs(area_buf) do
        if #hougu_picks < 3 then hougu_picks[#hougu_picks + 1] = j + 5 end
    end
    for _, j in ipairs(targeted_buf) do
        if #hougu_picks < 3 then hougu_picks[#hougu_picks + 1] = j + 5 end
    end
    local hougu_len = #hougu_picks
    local need = 3 - hougu_len
    local best_picks = { 1, 2, 3 }
    if need > 0 then
        local colors5 = bh.card_color()
        local color8 = {}
        for i = 1, 5 do color8[i] = colors5[i] or 0 end
        for i = 1, 3 do
            local m = self:metaOf(i)
            if m then
                color8[5 + i] = skills.clamp(m.np_color or 0, 0, 2)
            else
                local r = self:rowOf(i)
                if r and r.np then color8[5 + i] = skills.clamp(r.np[2] or 0, 0, 2) else color8[5 + i] = 0 end
            end
        end
        local sealed5 = bh.is_card_sealed()
        local np_not_ready = { not ready[1], not ready[2], not ready[3] }
        local resist_raw = bh.card_resist()
        local resist8 = {}
        for i = 1, 8 do resist8[i] = cards.resist_weight[resist_raw[i] or 0] end
        local crit_raw = bh.card_crit()
        local crit5 = {}
        for i = 1, 5 do crit5[i] = (crit_raw[i] or 0) / 10.0 end
        local hint = { self.servant_id[1], self.servant_id[2], self.servant_id[3] }
        local groups5 = bh.card_servant_slot(hint)
        local group8 = {}
        for i = 1, 5 do group8[i] = groups5[i] or 0 end
        group8[6] = 0
        group8[7] = 1
        group8[8] = 2

        local sim_alive_post = hp_readable and skills.count_alive(sim_hp) or 1
        local post_min_hp = 999999
        if hp_readable then
            local lp = skills.lowest_alive(sim_hp)
            post_min_hp = lp and sim_hp[lp] or 0
        end
        local kill_thresh = fast and 24000 or 18000
        local multi_kill = hp_readable and sim_alive_post >= 2 and post_min_hp > 0 and post_min_hp < kill_thresh
        local eval_ctx = {
            multi_kill = multi_kill,
            prefers_np_recharge = (self.directive.prefer_arts_charge or (not is_final) or (hp_readable and max_hp >= 75000)) and self:anyDpsStillCharging(ready),
            first_buster = fast and multi_kill,
            prefer_same_color_chain = self.directive.prefer_same_color_chain,
            preferred_combo = parse_card_combo(self.directive.card_combo or ""),
            servant_atk = { self:atkOf(1), self:atkOf(2), self:atkOf(3) },
            finish_low_hp = is_final and hp_readable and max_hp <= 18000,
        }
        local best_score = -math.huge
        local cur = { 0, 0, 0 }
        local started, done = false, false
        while not done do
            local perm = nil
            if not started then
                started = true
                if need == 0 or valid_perm(cur, need) then
                    if need == 0 then done = true end
                    perm = { cur[1] + 1, cur[2] + 1, cur[3] + 1 }
                end
            end
            if not perm then
                while not done do
                    if not advance_perm(cur, need) then
                        done = true
                        break
                    end
                    if valid_perm(cur, need) then
                        perm = { cur[1] + 1, cur[2] + 1, cur[3] + 1 }
                        break
                    end
                end
            end
            if not perm then break end
            local all = {}
            for i = 1, hougu_len do all[#all + 1] = hougu_picks[i] end
            for i = 1, need do all[#all + 1] = perm[i] end
            local s = evaluate(all, color8, sealed5, resist8, crit5, group8, np_not_ready, eval_ctx)
            if s > best_score then
                best_score = s
                best_picks = perm
            end
            if need == 0 then break end
        end
    end

    local pick_names = {}
    for k = 1, hougu_len do
        pick_names[#pick_names + 1] = string.char(48 + hougu_picks[k])
    end
    for k = 1, need do
        if hougu_len + k <= 3 then
            pick_names[#pick_names + 1] = string.char(48 + best_picks[k])
        end
    end
    skills.logf("debug", "决策trace: 选卡 宝具=%d 目标敌位=%d 卡序=%s 规则=%s", hougu_len, self.target, table.concat(pick_names), self.directive.guide_name or "")
    local seq = {}
    for i = 1, hougu_len do seq[#seq + 1] = string.char(48 + hougu_picks[i]) end
    for i = 1, need do seq[#seq + 1] = string.char(48 + best_picks[i]) end
    self._turn_np = hougu_len > 0 and math.max(0, hougu_picks[1] - 5) or 0
    self._turn_target = (self.target >= 1 and self.target <= 3) and (self.target + 5) or 0
    local normal_idx = {}
    for k = 1, need do
        if hougu_len + k <= 3 and best_picks[k] >= 1 and best_picks[k] <= 5 then
            normal_idx[#normal_idx + 1] = tostring(best_picks[k])
        end
    end
    self._turn_cards = table.concat(normal_idx, ",")
    if self.telemetry and self.stage == self.stage_total and hougu_len == 0 and self.total_turn >= 3 then
        self.telemetry.extra_cards_needed = true
    end
    skills.tap_selected_only(table.concat(seq), self.profile)
end

function Turn:runTurn(turn_no)
    local t_turn0 = Svc.now_ms()
    if turn_no == 1 then
        sleep(self.profile == "fast" and 260 or 500)
        skills.refresh_or_log()
    else
        sleep(self.profile == "fast" and 55 or 140)
        skills.refresh_or_log()
    end
    local t_settle1 = Svc.now_ms()
    local stage_new = bh.stage()
    if stage_new >= 0 and stage_new ~= self.stage then
        self.stage_turn = 0
        self.prev_enemy_hp = { 0, 0, 0, 0, 0, 0 }
        self.enemy_hp_max_seen = { 0, 0, 0, 0, 0, 0 }
        self.enemy_bar_index = { 1, 1, 1, 1, 1, 1 }
        self.enemy_just_broke = { false, false, false, false, false, false }
        self.enemy_guts_triggered = { false, false, false, false, false, false }
        self.enemy_np_cache = { { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 } }
        self.immortal_mask = { false, false, false, false, false, false }
        self.immortal_zero_streak = { 0, 0, 0, 0, 0, 0 }
        self.last_target_damage_check = nil
    end
    if stage_new >= 0 then self.stage = stage_new end
    self.stage_turn = 1 + self.stage_turn
    self.total_turn = turn_no
    self.last_cast_copyable = false
    if turn_no == 1 then belief_mod.reset_stage(self.belief, self.stage) end
    self:applyStageDirective()
    if turn_no == 1 then
        local friend = { false, false, false }
        local tc = bh.team_get()
        local sup_slot = (tc and tc.valid and type(tc.support_slot) == "number" and tc.support_slot >= 0) and (tc.support_slot + 1) or -1
        for i = 1, 3 do
            friend[i] = (i == sup_slot) or bh.is_servant_friend(i)
            self.servant_is_friend[i] = friend[i]
        end
        bh.setup_servant_dead(friend)
        local total = bh.stage_total()
        if total >= 0 then self.stage_total = total end
        for i = 1, 3 do self:resolveServantSlot(i) end
        self:syncServantStatsFromTeam(friend)
    else
        for i = 1, 3 do
            local friend_now = self.servant_is_friend[i]
            if self:slotActive(i) and bh.is_servant_dead(i, friend_now) then
                sleep(220)
                skills.refresh_or_log()
                local friend_chk = self.servant_is_friend[i]
                if bh.is_servant_dead(i, friend_chk) then
                    self:resolveServantSlot(i)
                    local sub_friend = bh.is_servant_friend(i)
                    self.servant_is_friend[i] = sub_friend
                    self.countdown_s[i] = { 0, 0, 0 }
                    self.servant_np_lv[i] = 1
                    self.servant_skill_lv[i] = { 0, 0, 0 }
                    self:syncSubstituteStats(i, sub_friend)
                    bh.update_servant_watch(i, sub_friend)
                end
            end
        end
    end
    if self.stage_turn == 1 then
        local grid = bh.setup_enemy_grid()
        self.target = grid == 2 and 6 or 3
        self.enemy_class = { -1, -1, -1, -1, -1, -1 }
        local max_slots = grid == 2 and 6 or 3
        for i = 1, max_slots do
            local c = bh.enemy_class(i)
            self.enemy_class[i] = c or -1
        end
    end
    self.enemy_hp = fetch_enemy_hp_all()
    local enp_n = bh.enemy_grid() == 2 and 6 or 3
    for i = 1, enp_n do
        local prev_hp = self.prev_enemy_hp[i] or 0
        local cur_hp = self.enemy_hp[i] or 0
        self.enemy_just_broke[i] = false
        if cur_hp > (self.enemy_hp_max_seen[i] or 0) then
            self.enemy_hp_max_seen[i] = cur_hp
        end
        if self.stage_turn > 1 and prev_hp > 0 and cur_hp > 0 then
            local max_seen = self.enemy_hp_max_seen[i] or 0
            local break_floor = math.max(50000, math.floor(max_seen * 0.35))
            if cur_hp > prev_hp * 1.15 and cur_hp >= break_floor then
                -- HP 大幅反弹且达到高血量门槛视为 Break 换血条，重置战续标记。
                self.enemy_bar_index[i] = (self.enemy_bar_index[i] or 1) + 1
                self.enemy_just_broke[i] = true
                self.enemy_hp_max_seen[i] = cur_hp
                self.enemy_guts_triggered[i] = false
                skills.tech_logf("info", "检测到敌位%d Break 切换血条 -> 第%d管 (HP %d->%d)", i, self.enemy_bar_index[i], prev_hp, cur_hp)
            elseif cur_hp > prev_hp * 1.15 then
                -- 小幅回跳（如 11->1701、1->20000）判定为毅力/战续触发，不误增血条计数。
                self.enemy_guts_triggered[i] = true
                skills.tech_logf("info", "检测到敌位%d疑似毅力/战续触发 (HP %d->%d)", i, prev_hp, cur_hp)
            elseif self.last_target_damage_check == i and (cur_hp <= 2500 or (cur_hp >= prev_hp and (self.directive.focus_immortal_for_guts or self.directive.detect_immortal_boss))) then
                self.enemy_guts_triggered[i] = true
            elseif cur_hp < prev_hp * 0.9 then
                self.enemy_guts_triggered[i] = false
            end
        elseif cur_hp <= 0 then
            self.enemy_guts_triggered[i] = false
        end
        local en = bh.enemy_np(i)
        self.enemy_np_cache[i] = { tonumber(en[1]) or 0, tonumber(en[2]) or 0 }
    end
    self:resolveVariant()
    self:refreshEnemyNames()
    if turn_no == 1 then
        local friend_b = { self.servant_is_friend[1], self.servant_is_friend[2], self.servant_is_friend[3] }
        bh.support_update_from_battle({
            ids = { self.servant_id[1], self.servant_id[2], self.servant_id[3] },
            classes = { self.servant_class[1], self.servant_class[2], self.servant_class[3] },
            friends = friend_b,
            enemy_class = self.enemy_class[1],
        })
        local active_front = 0
        for i = 1, 3 do if self:slotActive(i) then active_front = active_front + 1 end end
        if active_front > 0 and active_front < 3 and not self.directive.force_safe then
            self.profile = "safe"
            self.limited_adaptive = true
            self.base_directive.force_safe = true
            self.base_directive.prefer_arts_charge = true
            self.base_directive.no_wave_hold = true
            self.base_directive.focus_danger_np = true
            self.directive.force_safe = true
            self.directive.prefer_arts_charge = true
            self.directive.no_wave_hold = true
            self.directive.focus_danger_np = true
            if (self.directive.guide_name or "") == "" then self.directive.guide_name = "单/双骑限编自适应" end
            skills.tech_logf("info", "检测到前排仅 %d 名从者，自动切换稳健续航", active_front)
        end
    end
    if self.directive.detect_immortal_boss and self.stage_turn > 1 then
        if self.last_target_damage_check then
            local prev_tgt = self.last_target_damage_check
            local prev_hp = self.prev_enemy_hp[prev_tgt] or 0
            local cur_hp = self.enemy_hp[prev_tgt] or 0
            local allow_solo = self.directive.focus_immortal_for_guts == true
            local obs = planner.observe_immortal(prev_hp, cur_hp, skills.count_alive(self.enemy_hp) >= 2, self.immortal_zero_streak[prev_tgt] or 0, allow_solo)
            self.immortal_zero_streak[prev_tgt] = obs.streak
            if obs.clear then self.immortal_mask[prev_tgt] = false end
            if obs.mark and not self.immortal_mask[prev_tgt] then
                self.immortal_mask[prev_tgt] = true
                skills.tech_logf("info", "目标 %d 连续 %d 回合受击 HP 未下降(%d->%d)，判定疑似无限战续/高概率毅力", prev_tgt, obs.streak, prev_hp, cur_hp)
            end
        end
    end
    local st = self:captureTurnState()
    self:updateTeamPlan(st)
    self:runStrategyHooks(st)
    local t_perceive1 = Svc.now_ms()
    skills.tech_logf(
        "info",
        "回合 %d 波次 %d/%d(T%d) [%s] 从者 %d,%d,%d 主C=位%d 敌HP=%d",
        turn_no, self.stage, self.stage_total, self.stage_turn, self.profile,
        self.servant_id[1], self.servant_id[2], self.servant_id[3], self.main_carry, st.enemy_hp_sum
    )
    bh.log("debug", belief_mod.format_summary(self.belief, self.main_carry - 1, turn_no))
    skills.ensure_battle_settings_optimal()
    local t_skill0 = Svc.now_ms()
    local enp_parts = {}
    for i = 1, enp_n do
        local en = self.enemy_np_cache[i] or { 0, 0 }
        enp_parts[#enp_parts + 1] = string.format("%d/%d", en[1] or 0, en[2] or 0)
    end
    skills.tech_logf("debug", "敌方充能: %s", table.concat(enp_parts, " "))
    local skills_cast = self:dispatchSkill(st)
    local master_cast = self:dispatchMasterSkills(st, turn_no)
    _ = master_cast
    local t_skill1 = Svc.now_ms()
    self:chooseTacticalTarget(st, skills_cast > 0)
    local entered, card_tries = skills.enter_command_cards_with_tries(self.profile)
    local t_cards1 = Svc.now_ms()
    if entered then self:selectCard() end
    self.prev_enemy_hp = copy_array6(self.enemy_hp)
    self.last_target_damage_check = self.target
    local t_end = Svc.now_ms()
    if self.telemetry then
        local wc_ms = math.max(0, math.floor(t_cards1 - t_skill1))
        self.telemetry.wait_cards_ms[#self.telemetry.wait_cards_ms + 1] = wc_ms
        if self.telemetry.enemy_sig == "" and self.stage == 1 then
            local parts = {}
            for i = 1, 6 do
                if (self.enemy_hp[i] or 0) > 0 then
                    parts[#parts + 1] = tostring(self.enemy_class[i] or -1) .. ":" .. tostring(math.floor(self.enemy_hp[i] or 0))
                end
            end
            self.telemetry.enemy_sig = table.concat(parts, ",")
        end
        self.telemetry.turn_seq[#self.telemetry.turn_seq + 1] = {
            wave = math.max(1, self.stage or 1),
            turn = turn_no,
            servant_skills = table.concat(self._turn_servant_skills or {}, ","),
            master_skills = table.concat(self._turn_master_skills or {}, ","),
            swap_skill = self._turn_swap or "",
            noble_phantasm = self._turn_np or 0,
            target = self._turn_target or 0,
            cards = self._turn_cards or "",
        }
        self._turn_servant_skills = {}
        self._turn_master_skills = {}
        self._turn_swap = ""
        self._turn_np = 0
        self._turn_target = 0
        self._turn_cards = ""
    end
    bh.record_cycle(t_end - t_turn0, {
        t_settle1 - t_turn0,
        t_perceive1 - t_settle1,
        t_skill1 - t_skill0,
        t_cards1 - t_skill1,
        t_end - t_cards1,
    }, { card_tries or 0, skills_cast })
    skills.logf(
        "debug",
        "[perf] T%d 决策=%dms (落定=%d 感知=%d 技能=%d[%d] 等卡=%d[%d轮] 选卡=%d)",
        turn_no, t_end - t_turn0, t_settle1 - t_turn0, t_perceive1 - t_settle1,
        t_skill1 - t_skill0, skills_cast, t_cards1 - t_skill1, card_tries or 0, t_end - t_cards1
    )
end

M.Turn = Turn
M.evaluate = evaluate
M.parse_card_combo = parse_card_combo

return M
