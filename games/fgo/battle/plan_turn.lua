-- Plan 模式：手动操作序列解析 + PlanTurn。
-- plan JSON: { "turns": [ { "servant_skills":"1-1,2-1", "master_skills":"1",
--   "swap_skill":"", "noble_phantasm":1, "target":6, "cards":"1,3,5" }, ... ] }
-- 语义：turns[i] 对应第 i+1 回合，超出长度回落评分；字符串/整数字段缺省默认；
-- noble_phantasm 0..3，target 仅 0 或 6..8（显式越界拒绝，fail-closed）。
-- 说明：宝具卡仅在选卡界面可见；本实现顺序为 enterCommandCards 后、选普通卡前点宝具，
-- 以满足 Act 证据门控。

local bh = require("shared.battle_host")
local json = require("shared.json")
local skills = require("battle.skills")

local M = {}

local function trim(s)
    return (string.gsub(s, "^%s+", ""):gsub("%s+$", ""))
end

local function is_json_object(v)
    if type(v) ~= "table" or v == json.null then return false end
    local mt = getmetatable(v)
    return mt ~= json.array_mt and mt ~= json.object_mt or mt == json.object_mt
end

local function parse_turn_obj(o)
    if not is_json_object(o) then return nil end
    local t = {
        servant_skills = type(o.servant_skills) == "string" and o.servant_skills or "",
        master_skills = type(o.master_skills) == "string" and o.master_skills or "",
        swap_skill = type(o.swap_skill) == "string" and o.swap_skill or "",
        noble_phantasm = 0,
        target = 0,
        cards = type(o.cards) == "string" and o.cards or "",
        skip_mc_probe = o.skip_mc_probe == true,
    }
    if type(o.noble_phantasm) == "number" and o.noble_phantasm == math.floor(o.noble_phantasm) then
        t.noble_phantasm = o.noble_phantasm
    end
    if type(o.target) == "number" and o.target == math.floor(o.target) then
        t.target = o.target
    end
    if t.noble_phantasm < 0 or t.noble_phantasm > 3 then return nil, "InvalidPlan" end
    if t.target ~= 0 and (t.target < 6 or t.target > 8) then return nil, "InvalidPlan" end
    return t
end

--- 从已解码的 Lua table 归一化 plan（兼容 flat turns[] 与 FGA 风格波次 waves[w][t]）。
function M.parse_plan_table(v)
    if not is_json_object(v) then return nil, "InvalidPlan" end
    local turns = {}
    if type(v.turns) == "table" and v.turns ~= json.null and getmetatable(v.turns) ~= json.object_mt then
        for i = 1, #v.turns do
            local item = v.turns[i]
            if is_json_object(item) then
                local t, terr = parse_turn_obj(item)
                if not t then return nil, terr end
                turns[#turns + 1] = t
            end
        end
    end
    local waves = {}
    if type(v.waves) == "table" and v.waves ~= json.null and getmetatable(v.waves) ~= json.object_mt then
        for w = 1, #v.waves do
            local warr = v.waves[w]
            if type(warr) == "table" and warr ~= json.null and getmetatable(warr) ~= json.object_mt then
                local wturns = {}
                for ti = 1, #warr do
                    local item = warr[ti]
                    if is_json_object(item) then
                        local t, terr = parse_turn_obj(item)
                        if not t then return nil, terr end
                        wturns[#wturns + 1] = t
                    end
                end
                waves[w] = wturns
            end
        end
    end
    if #turns == 0 and #waves == 0 then
        if type(v.turns) ~= "table" or v.turns == json.null or getmetatable(v.turns) == json.object_mt then
            return nil, "InvalidPlan"
        end
    end
    return {
        turns = turns,
        waves = waves,
        skip_mc_probe = v.skip_mc_probe == true,
        timing = type(v.timing) == "table" and v.timing ~= json.null and v.timing or nil,
    }, nil
end

--- 解析 plan JSON 文本；失败返回 nil, err（与 plan.parsePlanJson 校验一致）。
function M.parse_plan_json(text)
    if type(text) ~= "string" then return nil, "InvalidPlan" end
    local v, err = json.decode(text)
    if v == nil then return nil, err or "BadJson" end
    return M.parse_plan_table(v)
end

--- 由宿主 presets_list 条目构造 plan（字段已是解析后的 Lua 表）。
function M.plan_from_preset(p)
    if type(p) ~= "table" or type(p.turns) ~= "table" then return { turns = {} } end
    local turns = {}
    for i = 1, #p.turns do
        local o = p.turns[i]
        turns[i] = {
            servant_skills = type(o.servant_skills) == "string" and o.servant_skills or "",
            master_skills = type(o.master_skills) == "string" and o.master_skills or "",
            swap_skill = type(o.swap_skill) == "string" and o.swap_skill or "",
            noble_phantasm = tonumber(o.noble_phantasm) or 0,
            target = tonumber(o.target) or 0,
            cards = type(o.cards) == "string" and o.cards or "",
        }
    end
    return { turns = turns }
end

function M.load_plan_file(path)
    local text = bh.plan_read(path)
    if not text then return nil end
    return M.parse_plan_json(text)
end

function M.load_preset(id)
    if type(id) ~= "string" or id == "" then return nil end
    local list = bh.presets_list()
    if type(list) ~= "table" then return nil end
    for i = 1, #list do
        if list[i].id == id then return list[i], M.plan_from_preset(list[i]) end
    end
    return nil
end

-- ---------------------------------------------------------------- PlanTurn

local PlanTurn = {}
PlanTurn.__index = PlanTurn

function M.new(plan, profile, telemetry)
    local self = setmetatable({}, PlanTurn)
    self.plan = plan or { turns = {}, waves = {} }
    self.profile = profile or "fast"
    self.speed_checked = false
    self.telemetry = telemetry or nil
    self.last_wave = 0
    self.wave_turn = 0
    return self
end

function M.turn_for_wave(plan, turn_no, wave_no, wave_turn_no)
    if not plan then return nil end
    if type(plan.waves) == "table" and wave_no and wave_no >= 1 then
        local w = plan.waves[wave_no]
        if type(w) == "table" and #w > 0 then
            local wt = wave_turn_no or 1
            if w[wt] then return w[wt] end
        end
    end
    if type(turn_no) ~= "number" or turn_no < 1 then return nil end
    return plan.turns and plan.turns[turn_no] or nil
end

function PlanTurn:turn_for(turn_no, wave_no, wave_turn_no)
    return M.turn_for_wave(self.plan, turn_no, wave_no, wave_turn_no)
end

function PlanTurn:cast_one_skill(pos, skill, target)
    local rc = bh.tap_servant_skill(pos, skill)
    if rc ~= 0 then
        skills.tech_logf("warn", "计划技能点击被宿主拒绝 从者%d-技能%d rc=%d", pos, skill, rc)
        return
    end
    skills.sleep(self.profile == "fast" and 260 or 420)
    skills.refresh_or_log()
    if skills.handle_skill_modal_or_failure(self.profile, pos, skill, nil) then return end
    if bh.skill_target_count() > 0 then
        local col
        if target >= 6 and target <= 8 then
            col = target - 6
        else
            col = pos - 1
        end
        skills.tap_skill_target(col)
        skills.sleep(160)
    end
    skills.accelerate_skill_anim(self.profile)
    skills.wait_turn_begin_fast(self.profile)
end

function PlanTurn:run_servant_skills(spec, target)
    for tok_raw in string.gmatch(spec or "", "([^,]*)") do
        local tok = trim(tok_raw)
        if tok ~= "" then
            if tok == "all" then
                for p = 1, 3 do
                    for s = 1, 3 do
                        self:cast_one_skill(p, s, target)
                    end
                end
            else
                local dash = string.find(tok, "-", 1, true)
                if dash then
                    local p = tonumber(string.sub(tok, 1, dash - 1))
                    local s = tonumber(string.sub(tok, dash + 1))
                    if p and s then
                        p = math.floor(p)
                        s = math.floor(s)
                        if p < 1 or p > 3 or s < 1 or s > 3 then
                            bh.log("warn", "计划项非法（从者/技能越界）: " .. tok)
                        else
                            self:cast_one_skill(p, s, target)
                        end
                    end
                end
            end
        end
    end
end

function PlanTurn:run_master_skills(spec)
    for tok_raw in string.gmatch(spec or "", "([^,]*)") do
        local tok = trim(tok_raw)
        if tok ~= "" then
            local idx = tonumber(tok)
            if idx then
                idx = math.floor(idx)
                if idx < 1 or idx > 3 then
                    bh.log("warn", "计划御主技能越界: " .. tok)
                else
                    local rc = bh.tap_master_skill(0)
                    if rc ~= 0 then
                        skills.tech_logf("warn", "计划御主技能菜单点击被宿主拒绝 rc=%d", rc)
                    else
                        skills.sleep(300)
                        local rc2 = bh.tap_master_skill(idx)
                        if rc2 ~= 0 then
                            skills.tech_logf("warn", "计划御主技能%d点击被宿主拒绝 rc=%d", idx, rc2)
                        else
                            skills.sleep(300)
                            skills.refresh_or_log()
                            if bh.skill_target_count() > 0 then
                                skills.tap_skill_target(0)
                            end
                            skills.sleep(300)
                            skills.accelerate_skill_anim(self.profile)
                            skills.wait_turn_begin_fast(self.profile)
                        end
                    end
                end
            end
        end
    end
end

function PlanTurn:run_swap(spec)
    local tok = trim(spec or "")
    local dash = string.find(tok, "-", 1, true)
    if not dash then
        bh.log("warn", "计划换人格式非法: " .. tok)
        return
    end
    local from = tonumber(string.sub(tok, 1, dash - 1))
    local to = tonumber(string.sub(tok, dash + 1))
    if not from or not to then return end
    from = math.floor(from)
    to = math.floor(to)
    if from < 1 or from > 6 or to < 1 or to > 6 then
        bh.log("warn", "计划换人越界: " .. tok)
        return
    end
    local rc0 = bh.tap_master_skill(0)
    if rc0 ~= 0 then
        skills.tech_logf("warn", "计划换人菜单点击被宿主拒绝 rc=%d", rc0)
        return
    end
    skills.sleep(240)
    local rc1 = bh.tap_order_skill()
    if rc1 ~= 0 then
        skills.tech_logf("warn", "计划换人技能点击被宿主拒绝 rc=%d", rc1)
        return
    end
    skills.sleep(240)
    local a = bh.tap_order_slot(from)
    skills.sleep(200)
    local b = bh.tap_order_slot(to)
    skills.sleep(200)
    local c = bh.tap_order_confirm()
    if a ~= 0 or b ~= 0 or c ~= 0 then
        skills.tech_logf("warn", "计划换人槽位/确认点击被宿主拒绝 rc=%d/%d/%d", a, b, c)
        return
    end
    skills.sleep(1800)
    skills.accelerate_skill_anim(self.profile)
    skills.wait_turn_begin_fast(self.profile)
end

function PlanTurn:run_turn(turn_no)
    if not bh.has_frame() then skills.refresh_or_log() end
    local wave = math.max(1, tonumber(bh.stage()) or 1)
    if wave ~= self.last_wave then
        if self.last_wave > 0 and wave < self.last_wave and self.telemetry then
            self.telemetry.wave_mismatch = true
        end
        self.last_wave = wave
        self.wave_turn = 1
    else
        self.wave_turn = self.wave_turn + 1
    end
    local tp = self:turn_for(turn_no, wave, self.wave_turn)
    if not tp then
        bh.tech_logf("info", "回合 %d（波 %d）无计划，回落评分打法", turn_no, wave)
        skills.ensure_battle_settings_optimal()
        if skills.enter_command_cards(self.profile) then
            skills.ensure_battle_speed_2x(self.profile, self)
            skills.score_and_tap_cards(self.profile)
        end
        return
    end
    bh.tech_logf("info", "回合 %d（波 %d-%d）执行计划（技能 %s，宝具 %d，卡 %s）", turn_no, wave, self.wave_turn, tp.servant_skills, tp.noble_phantasm, tp.cards)
    skills.ensure_battle_settings_optimal()
    self:run_servant_skills(tp.servant_skills, tp.target)
    if (not self.plan.skip_mc_probe) and (not tp.skip_mc_probe) then
        self:run_master_skills(tp.master_skills)
        if tp.master_skills ~= "" and self.telemetry then
            self.telemetry.mc_used_count = (self.telemetry.mc_used_count or 0) + 1
            self.telemetry.mc_used_turns[#self.telemetry.mc_used_turns + 1] = turn_no
        end
    end
    if tp.swap_skill ~= "" then
        self:run_swap(tp.swap_skill)
        if self.telemetry then
            self.telemetry.mc_used_count = (self.telemetry.mc_used_count or 0) + 1
            self.telemetry.mc_used_turns[#self.telemetry.mc_used_turns + 1] = turn_no
        end
    end
    local t_wc0 = Svc.now_ms()
    if not skills.enter_command_cards(self.profile) then return end
    if self.telemetry then
        self.telemetry.wait_cards_ms[#self.telemetry.wait_cards_ms + 1] = math.max(0, math.floor(Svc.now_ms() - t_wc0))
    end
    skills.refresh_or_log()
    skills.ensure_battle_speed_2x(self.profile, self)
    if tp.noble_phantasm > 0 then
        local ready = bh.is_hougu_ready()
        local slot = tp.noble_phantasm
        if ready[slot] then
            local tgt
            if tp.target >= 6 and tp.target <= 8 then
                tgt = tp.target - 5 -- 6/7/8 -> 敌位 1/2/3
            else
                tgt = 1
                local best = -1
                local hps = bh.enemy_hp_all()
                for i = 1, 6 do
                    local v = tonumber(hps[i]) or 0
                    if v > best then
                        best = v
                        tgt = i
                    end
                end
            end
            skills.ensure_enemy_targeted(tgt)
            skills.sleep(self.profile == "fast" and 70 or 160)
            local rc = bh.tap_np(slot)
            if rc ~= 0 then
                skills.tech_logf("warn", "计划宝具%d点击被宿主拒绝 rc=%d", slot, rc)
            else
                skills.sleep(self.profile == "fast" and 100 or 180)
            end
        else
            bh.logf("warn", "计划宝具 %d 未就绪，跳过（不猜）", tp.noble_phantasm)
            if self.telemetry then self.telemetry.wave_mismatch = true end
        end
    end
    if tp.cards ~= "" then
        local pick_delay = skills.tm(self.profile, "card_pick_delay_ms")
        local tapped = 0
        for tok_raw in string.gmatch(tp.cards, "([^,]*)") do
            local tok = trim(tok_raw)
            if tok ~= "" then
                local n = tonumber(tok)
                if n then
                    local idx = math.floor(n)
                    if idx < 1 or idx > 5 then
                        bh.log("warn", "计划卡下标越界: " .. tok)
                    else
                        bh.tap_card(idx)
                        tapped = tapped + 1
                        if tapped == 3 then break end
                        skills.sleep(pick_delay)
                    end
                end
            end
        end
        skills.sleep(skills.tm(self.profile, "card_tail_delay_ms"))
    else
        skills.score_and_tap_cards(self.profile)
    end
end

PlanTurn.runTurn = PlanTurn.run_turn

return M
