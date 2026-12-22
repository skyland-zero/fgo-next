-- Classic 模式（逐字平移 games/fgo/core/turn.zig 的 ClassicConfig/ClassicTurn）。
-- 技能/宝具表来自 farm 的 skills JSON（分节整数扫描或 JSON 解码，对齐 parseClassicConfig）。
-- 槽位/技能/波次坐标统一 1 基；order_change 值仍为 0..5 配置槽下标（与源一致）。

local bh = require("shared.battle_host")
local json = require("shared.json")
local cards = require("battle.cards")
local skills = require("battle.skills")

local M = {}

local function is_num(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function int_of(v)
    if is_num(v) then return math.floor(v) end
    if type(v) == "string" then
        local n = tonumber((string.gsub(v, "^%s+", ""):gsub("%s+$", "")))
        if is_num(n) then return math.floor(n) end
    end
    return nil
end

--- 默认 ClassicConfig（1 基表结构；order_change/配置槽数据 0 基值域）。
function M.default_config()
    local cfg = {
        skill_info = {},
        master_skill = {},
        hougu_info = {},
        friend_skill = {},
        friend_hougu = { -1, -1 },
    }
    for r = 1, 6 do
        cfg.skill_info[r] = {}
        for s = 1, 3 do
            cfg.skill_info[r][s] = { stage = 0, turn = 0, target = 0, prio = 7 }
        end
        cfg.hougu_info[r] = { stage = 1, prio = 7 }
    end
    for m = 1, 3 do
        cfg.master_skill[m] = { stage = 0, turn = 0, target = 0, prio = 7, swap_from = 0, swap_to = 0 }
    end
    for f = 1, 3 do
        cfg.friend_skill[f] = { -1, -1, -1, -1 }
    end
    return cfg
end

local function parse_json_config(raw)
    local v = json.decode(raw)
    if type(v) ~= "table" or v == json.null then return nil end
    local cfg = M.default_config()
    if type(v.skillInfo) == "table" and v.skillInfo ~= json.null then
        local k = 1
        for r = 1, 6 do
            for s = 1, 3 do
                local item = v.skillInfo[r] and v.skillInfo[r][s]
                if type(item) == "table" and item ~= json.null and #item >= 4 then
                    cfg.skill_info[r][s] = {
                        stage = int_of(item[1]) or 0,
                        turn = int_of(item[2]) or 0,
                        target = int_of(item[3]) or 0,
                        prio = int_of(item[4]) or 7,
                    }
                end
                k = k + 1
            end
        end
    end
    if type(v.masterSkill) == "table" and v.masterSkill ~= json.null then
        for mi = 1, 3 do
            local g = v.masterSkill[mi]
            if type(g) == "table" and g ~= json.null then
                if #g >= 5 then
                    cfg.master_skill[mi] = {
                        stage = int_of(g[1]) or 0,
                        turn = int_of(g[2]) or 0,
                        target = 0,
                        swap_from = int_of(g[3]) or 0,
                        swap_to = int_of(g[4]) or 0,
                        prio = int_of(g[5]) or 7,
                    }
                elseif #g >= 4 then
                    cfg.master_skill[mi] = {
                        stage = int_of(g[1]) or 0,
                        turn = int_of(g[2]) or 0,
                        target = int_of(g[3]) or 0,
                        prio = int_of(g[4]) or 7,
                        swap_from = 0,
                        swap_to = 0,
                    }
                end
            end
        end
    end
    if type(v.houguInfo) == "table" and v.houguInfo ~= json.null then
        for h = 1, 6 do
            local item = v.houguInfo[h]
            if type(item) == "table" and item ~= json.null and #item >= 2 then
                cfg.hougu_info[h] = { stage = int_of(item[1]) or 1, prio = int_of(item[2]) or 7 }
            end
        end
    end
    if type(v.friendSkill) == "table" and v.friendSkill ~= json.null then
        for f = 1, 3 do
            local row = v.friendSkill[f]
            if type(row) == "table" and row ~= json.null then
                for j = 1, 4 do
                    local n = int_of(row[j])
                    if n then cfg.friend_skill[f][j] = n end
                end
            end
        end
    end
    if type(v.friendHougu) == "table" and v.friendHougu ~= json.null and #v.friendHougu >= 2 then
        cfg.friend_hougu = { int_of(v.friendHougu[1]) or -1, int_of(v.friendHougu[2]) or -1 }
    end
    return cfg
end

local function ints_of(text)
    local out = {}
    for tok in string.gmatch(text, "%-?%d+") do
        local n = tonumber(tok)
        if n and n >= -2147483648 and n <= 2147483647 then
            out[#out + 1] = math.floor(n)
        end
    end
    return out
end

local function split_groups(text)
    local groups = {}
    local depth = 0
    local cur = {}
    local i = 1
    local n = #text
    while i <= n do
        local c = string.sub(text, i, i)
        if c == "[" then
            depth = depth + 1
            if depth == 2 then cur = {} end
            i = i + 1
        elseif c == "]" then
            if depth == 2 then
                groups[#groups + 1] = cur
                cur = {}
            end
            depth = depth - 1
            i = i + 1
        elseif c == "-" or (c >= "0" and c <= "9") then
            local j = i + 1
            if c == "-" then
                while j <= n do
                    local cj = string.sub(text, j, j)
                    if cj >= "0" and cj <= "9" then j = j + 1 else break end
                end
            else
                while j <= n do
                    local cj = string.sub(text, j, j)
                    if cj >= "0" and cj <= "9" then j = j + 1 else break end
                end
            end
            if depth >= 2 then
                local nval = tonumber(string.sub(text, i, j - 1))
                if nval then cur[#cur + 1] = math.floor(nval) end
            end
            i = j
        else
            i = i + 1
        end
    end
    return groups
end

--- 解析 farm skills JSON（与 turn.parseClassicConfig 同字段布局；缺节保持默认）。
function M.parse_config(raw)
    if type(raw) ~= "string" or #raw == 0 then return M.default_config() end
    local parsed = parse_json_config(raw)
    if parsed then return parsed end
    local cfg = M.default_config()
    local sections = { "skillInfo", "masterSkill", "houguInfo", "friendSkill", "friendHougu" }
    local spans = {}
    for si = 1, #sections do
        local pat = '"' .. sections[si] .. '"'
        local start = string.find(raw, pat, 1, true)
        if start then
            local from = start + #pat
            local finish = #raw + 1
            for ni = si + 1, #sections do
                local np = '"' .. sections[ni] .. '"'
                local rel = string.find(raw, np, from, true)
                if rel and rel < finish then finish = rel end
            end
            spans[si] = string.sub(raw, from, finish - 1)
        end
    end
    if spans[1] then
        local ints = ints_of(spans[1])
        local k = 1
        for r = 1, 6 do
            for s = 1, 3 do
                if k + 3 <= #ints then
                    cfg.skill_info[r][s] = { stage = ints[k], turn = ints[k + 1], target = ints[k + 2], prio = ints[k + 3] }
                    k = k + 4
                end
            end
        end
    end
    if spans[2] then
        local groups = split_groups(spans[2])
        for mi = 1, math.min(3, #groups) do
            local g = groups[mi]
            if #g >= 5 then
                cfg.master_skill[mi] = {
                    stage = g[1], turn = g[2], target = 0,
                    swap_from = g[3], swap_to = g[4], prio = g[5],
                }
            elseif #g >= 4 then
                cfg.master_skill[mi] = {
                    stage = g[1], turn = g[2], target = g[3], prio = g[4],
                    swap_from = 0, swap_to = 0,
                }
            end
        end
    end
    if spans[3] then
        local ints = ints_of(spans[3])
        local k = 1
        for h = 1, 6 do
            if k + 1 <= #ints then
                cfg.hougu_info[h] = { stage = ints[k], prio = ints[k + 1] }
                k = k + 2
            end
        end
    end
    if spans[4] then
        local ints = ints_of(spans[4])
        local k = 1
        for f = 1, 3 do
            for j = 1, 4 do
                if k <= #ints then
                    cfg.friend_skill[f][j] = ints[k]
                    k = k + 1
                end
            end
        end
    end
    if spans[5] then
        local ints = ints_of(spans[5])
        if #ints >= 2 then cfg.friend_hougu = { ints[1], ints[2] } end
    end
    return cfg
end

-- ---------------------------------------------------------------- ClassicTurn

local ClassicTurn = {}
ClassicTurn.__index = ClassicTurn

function M.new(cfg, profile)
    local self = setmetatable({}, ClassicTurn)
    self.cfg = cfg or M.default_config()
    self.profile = profile or "fast"
    self.stage = 0
    self.stage_turn = 0
    self.stage_total = 0
    self.servant = { 0, 1, 2 }
    self.order_change = { 0, 1, 2, 3, 4, 5 }
    self.friend = { false, false, false }
    self.countdown_s = { { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 } }
    self.countdown_m = { 0, 0, 0 }
    self.speed_checked = false
    return self
end

function ClassicTurn:getSkillInfo(pos, skill, arg)
    if self.friend[pos] then
        local fv = self.cfg.friend_skill[skill][arg + 1]
        if fv ~= nil and fv >= 0 then return fv end
    end
    local origin = self.order_change[self.servant[pos] + 1]
    local s = self.cfg.skill_info[origin + 1][skill]
    if arg == 0 then return s.stage end
    if arg == 1 then return s.turn end
    if arg == 2 then return s.target end
    return s.prio
end

function ClassicTurn:getHouguInfo(pos, arg)
    if self.friend[pos] then
        local fv = self.cfg.friend_hougu[arg + 1]
        if fv ~= nil and fv >= 0 then return fv end
    end
    local origin = self.order_change[self.servant[pos] + 1]
    local h = self.cfg.hougu_info[origin + 1]
    if arg == 0 then return h.stage end
    return h.prio
end

function ClassicTurn:runTurn(turn_no)
    if not bh.has_frame() then skills.refresh_or_log() end
    local stage_new = bh.stage()
    if stage_new >= 0 and stage_new ~= self.stage then
        self.stage_turn = 0
    end
    if stage_new >= 0 then self.stage = stage_new end
    self.stage_turn = 1 + self.stage_turn
    for i = 1, 3 do self.friend[i] = bh.is_servant_friend(i) end
    if turn_no == 1 then
        bh.setup_servant_dead(self.friend)
        local total = bh.stage_total()
        if total >= 0 then self.stage_total = total end
        for i = 1, 3 do
            if self.servant[i] >= 6 or bh.field_servant_class_rank(i) == nil then
                self.servant[i] = 6
            end
        end
    else
        for i = 1, 3 do
            if self.servant[i] < 6 and bh.is_servant_dead(i, self.friend[i]) then
                local mx = math.max(self.servant[1], self.servant[2], self.servant[3])
                self.servant[i] = mx + 1
                self.countdown_s[i] = { 0, 0, 0 }
                bh.update_servant_watch(i, self.friend[i])
            end
        end
    end
    skills.tech_logf("info", "回合 %d 波次 %d-%d 槽位 %d,%d,%d", turn_no, self.stage, self.stage_turn, self.servant[1], self.servant[2], self.servant[3])
    if self.stage_turn == 1 then bh.setup_enemy_grid() end
    skills.ensure_battle_settings_optimal()
    self:dispatchSkill()
    if skills.enter_command_cards(self.profile) then
        self:selectCard()
    end
end

function ClassicTurn:dispatchSkill()
    for i = 1, 3 do
        for s = 1, 3 do
            self.countdown_s[i][s] = math.max(0, self.countdown_s[i][s] - 1)
        end
    end
    for m = 1, 3 do self.countdown_m[m] = math.max(0, self.countdown_m[m] - 1) end
    while not skills.cancelled() do
        local best_prio = 2147483647
        local best_kind = nil
        local best_pos = 1
        local best_skill = 1
        for pos = 1, 3 do
            if self.servant[pos] < 6 then
                for skill = 1, 3 do
                    if self.countdown_s[pos][skill] == 0 then
                        local t = self:getSkillInfo(pos, skill, 0)
                        if t ~= 0 and skills.stage_gate(t, self.stage_total, self.stage, self:getSkillInfo(pos, skill, 1), self.stage_turn) and bh.is_skill_ready(pos, skill) then
                            local prio = self:getSkillInfo(pos, skill, 3)
                            if prio < best_prio then
                                best_prio = prio
                                best_kind = "servant"
                                best_pos = pos
                                best_skill = skill
                            end
                        end
                    end
                end
            end
        end
        for mi = 1, 3 do
            if self.countdown_m[mi] == 0 then
                local m = self.cfg.master_skill[mi]
                if m.stage ~= 0 and skills.stage_gate(m.stage, self.stage_total, self.stage, m.turn, self.stage_turn) and m.prio < best_prio then
                    best_prio = m.prio
                    best_kind = "master"
                    best_pos = mi
                end
            end
        end
        if not best_kind then break end
        if best_kind == "servant" then
            self:castServantSkill(best_pos, best_skill)
        else
            self:castMasterSkill(best_pos)
        end
        skills.accelerate_skill_anim(self.profile)
        skills.wait_turn_begin_fast(self.profile)
    end
end

function ClassicTurn:castServantSkill(pos, skill)
    local rc = bh.tap_servant_skill(pos, skill)
    if rc ~= 0 then
        skills.tech_logf("warn", "从者%d技能%d点击被宿主拒绝 rc=%d", pos, skill, rc)
        self.countdown_s[pos][skill] = 1
        return
    end
    skills.sleep(self.profile == "fast" and 140 or 300)
    skills.refresh_or_log()
    if skills.handle_skill_modal_or_failure(self.profile, pos, skill, self.countdown_s[pos]) then
        return
    end
    if bh.skill_target_count() > 0 then
        local tgt = math.max(0, math.min(3, self:getSkillInfo(pos, skill, 2)))
        skills.tap_skill_target(tgt)
        skills.sleep(self.profile == "fast" and 80 or 150)
    end
end

function ClassicTurn:castMasterSkill(idx)
    local m = self.cfg.master_skill[idx]
    self.countdown_m[idx] = 15
    local rc0 = bh.tap_master_skill(0)
    if rc0 ~= 0 then
        skills.tech_logf("warn", "御主技能菜单点击被宿主拒绝 rc=%d", rc0)
        self.countdown_m[idx] = 1
        return
    end
    skills.sleep(300)
    if idx == 3 and m.swap_to ~= 0 then
        local rc1 = bh.tap_order_skill()
        if rc1 ~= 0 then
            skills.tech_logf("warn", "换人服技能点击被宿主拒绝 rc=%d", rc1)
            self.countdown_m[idx] = 1
            return
        end
        skills.sleep(300)
        skills.refresh_or_log()
        local from_slot = m.swap_from - 1
        local to_slot = m.swap_to - 1
        if from_slot < 0 or from_slot > 5 or to_slot < 0 or to_slot > 5 then
            bh.tap_back()
            skills.sleep(300)
            return
        end
        local in_servant = self.servant[1] == from_slot or self.servant[2] == from_slot or self.servant[3] == from_slot
        local to_in = self.servant[1] == to_slot or self.servant[2] == to_slot or self.servant[3] == to_slot
        if not in_servant or to_in then
            bh.tap_back()
            skills.sleep(300)
            return
        end
        local p = 1
        for i = 1, 3 do
            if self.servant[i] == from_slot then p = i break end
        end
        local rcs = bh.tap_order_slot(p)
        skills.sleep(300)
        local rct = bh.tap_order_slot(to_slot + 1)
        skills.sleep(300)
        local rcc = bh.tap_order_confirm()
        if rcs ~= 0 or rct ~= 0 or rcc ~= 0 then
            skills.tech_logf("warn", "换人槽位/确认点击被宿主拒绝 rc=%d/%d/%d", rcs, rct, rcc)
            self.countdown_m[idx] = 1
            return
        end
        skills.sleep(2600)
        self.order_change[from_slot + 1], self.order_change[to_slot + 1] =
            self.order_change[to_slot + 1], self.order_change[from_slot + 1]
        bh.tap_back()
        skills.sleep(2300)
        skills.wait_turn_begin_fast("safe")
        for i = 1, 3 do self.friend[i] = bh.is_servant_friend(i) end
        bh.setup_servant_dead(self.friend)
    else
        local rc1 = bh.tap_master_skill(idx)
        if rc1 ~= 0 then
            skills.tech_logf("warn", "御主技能%d点击被宿主拒绝 rc=%d", idx, rc1)
            self.countdown_m[idx] = 1
            return
        end
        skills.sleep(300)
        skills.refresh_or_log()
        if bh.skill_target_count() > 0 then
            local tgt = math.max(0, math.min(3, m.target))
            skills.tap_skill_target(tgt)
            skills.sleep(300)
        end
    end
end

function ClassicTurn:selectCard()
    skills.ensure_battle_speed_2x(self.profile, self)
    local ready_flags = bh.is_hougu_ready_at_cards()
    local np_ready = { false, false, false }
    for i = 1, 3 do
        if self.servant[i] < 6 and ready_flags[i] then
            local t = self:getHouguInfo(i, 0)
            if t ~= 0 and self.stage >= math.min(t, self.stage_total) then
                np_ready[i] = true
            end
        end
    end
    local any_np = np_ready[1] or np_ready[2] or np_ready[3]
    if any_np or self.stage_turn == 1 then
        local target = 1
        local best_hp = -math.huge
        local hps = bh.enemy_hp_all()
        for i = 1, 6 do
            local hp = tonumber(hps[i]) or -math.huge
            if hp > best_hp then
                best_hp = hp
                target = i
            end
        end
        skills.ensure_enemy_targeted(target)
        skills.sleep(self.profile == "fast" and 60 or 120)
    end
    local seq = ""
    if any_np then
        local order = { 1, 2, 3 }
        local a = 2
        while a <= 3 do
            local b = a
            while b > 1 and np_ready[order[b]] and
                ((not np_ready[order[b - 1]]) or self:getHouguInfo(order[b], 1) < self:getHouguInfo(order[b - 1], 1)) do
                order[b - 1], order[b] = order[b], order[b - 1]
                b = b - 1
            end
            a = a + 1
        end
        for _, pos in ipairs(order) do
            if np_ready[pos] and #seq < 3 then
                seq = seq .. string.char(53 + pos) -- pos 1..3 -> '6'..'8'
            end
        end
        local colors = bh.card_color()
        local resists = bh.card_resist()
        local crits = bh.card_crit()
        local sealed = bh.is_card_sealed()
        local card_order = { 1, 2, 3, 4, 5 }
        local function sc(idx)
            return cards.single_score(colors, resists, crits, sealed, idx)
        end
        local x = 2
        while x <= 5 do
            local y = x
            while y > 1 and sc(card_order[y]) > sc(card_order[y - 1]) do
                card_order[y - 1], card_order[y] = card_order[y], card_order[y - 1]
                y = y - 1
            end
            x = x + 1
        end
        for _, idx in ipairs(card_order) do
            if #seq >= 3 then break end
            seq = seq .. string.char(48 + idx) -- idx 1..5 -> '1'..'5'
        end
    else
        skills.score_and_tap_cards(self.profile)
        return
    end
    skills.tap_selected_only(string.sub(seq, 1, math.min(3, #seq)), self.profile)
end

return M
