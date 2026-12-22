-- Plan 模式：手动操作序列解析 + PlanTurn（逐字平移 core/plan.zig 与 turn.zig PlanTurn）。
-- plan JSON: { "turns": [ { "servant_skills":"1-1,2-1", "master_skills":"1",
--   "swap_skill":"", "noble_phantasm":1, "target":6, "cards":"1,3,5" }, ... ] }
-- 语义：turns[i] 对应第 i+1 回合，超出长度回落评分；字符串/整数字段缺省默认；
-- noble_phantasm 0..3，target 仅 0 或 6..8（显式越界拒绝，fail-closed）。
-- 说明：源 Zig PlanTurn 在 enterCommandCards 前直接点宝具矩形；为满足 Act 证据门控
-- （宝具卡仅在选卡界面可见），Lua 版顺序调整为 enterCommandCards 后、选普通卡前点宝具。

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

--- 解析 plan JSON 文本；失败返回 nil, err（与 plan.parsePlanJson 校验一致）。
function M.parse_plan_json(text)
    if type(text) ~= "string" then return nil, "InvalidPlan" end
    local v, err = json.decode(text)
    if v == nil then return nil, err or "BadJson" end
    if not is_json_object(v) then return nil, "InvalidPlan" end
    if type(v.turns) ~= "table" or v.turns == json.null or getmetatable(v.turns) == json.object_mt then
        return nil, "InvalidPlan"
    end
    local turns = {}
    for i = 1, #v.turns do
        local item = v.turns[i]
        if is_json_object(item) then
            local t, terr = parse_turn_obj(item)
            if not t then return nil, terr end
            turns[#turns + 1] = t
        elseif type(item) == "table" and item ~= json.null and getmetatable(item) == json.array_mt then
            -- 与 plan.zig 文本扫描一致：turns 中非对象项被忽略
        elseif type(item) ~= "table" or item == json.null then
            -- 非对象标量同样忽略（Zig 解析器只收集顶层对象）
        end
    end
    return { turns = turns }, nil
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

function M.new(plan, profile)
    local self = setmetatable({}, PlanTurn)
    self.plan = plan or { turns = {} }
    self.profile = profile or "fast"
    self.speed_checked = false
    return self
end

function PlanTurn:turn_for(turn_no)
    if type(turn_no) ~= "number" or turn_no < 1 then return nil end
    return self.plan.turns[turn_no]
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
    local tp = self:turn_for(turn_no)
    if not tp then
        bh.tech_logf("info", "回合 %d 无计划，回落评分打法", turn_no)
        skills.ensure_battle_settings_optimal()
        if skills.enter_command_cards(self.profile) then
            skills.ensure_battle_speed_2x(self.profile, self)
            skills.score_and_tap_cards(self.profile)
        end
        return
    end
    bh.tech_logf("info", "回合 %d 执行计划（技能 %s，宝具 %d，卡 %s）", turn_no, tp.servant_skills, tp.noble_phantasm, tp.cards)
    skills.ensure_battle_settings_optimal()
    self:run_servant_skills(tp.servant_skills, tp.target)
    self:run_master_skills(tp.master_skills)
    if tp.swap_skill ~= "" then self:run_swap(tp.swap_skill) end
    if not skills.enter_command_cards(self.profile) then return end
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
        end
    end
    if tp.cards ~= "" then
        local pick_delay = self.profile == "fast" and 110 or 180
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
        skills.sleep(self.profile == "fast" and 40 or 90)
    else
        skills.score_and_tap_cards(self.profile)
    end
end

return M
