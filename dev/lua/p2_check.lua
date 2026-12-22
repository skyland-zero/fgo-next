-- P2 战斗引擎 Lua 模块离线检查（zig build lua-check -- --entry dev/lua/p2_check.lua）
-- 只校验不含设备/宿主 RPC 的解析、配置、计划与选卡评分纯逻辑；
-- 真实战斗与 H/Act/Svc 桥接由实机/回放覆盖。

local json = require("shared.json")
local battle = require("battle.battle")
local classic = require("battle.classic")
local plan_turn = require("battle.plan_turn")
local turn = require("battle.turn")
local skills = require("battle.skills")
local strategy = require("battle.strategy")
local directive = require("battle.directive")

local fails = 0
local function report(msg)
    if host and host.call then host.call("fail", msg) end
    fails = fails + 1
end
local function check(cond, msg)
    if not cond then report(msg) end
end
local function eq(actual, expected, msg)
    if actual ~= expected then
        report(msg .. ": expected=" .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local M = {}
function M.run()
    -- battle.parse_opts（原 runBattleOnce 参数校验）
    local o, err = battle.parse_opts("{}")
    check(o ~= nil, "parse empty opts: " .. tostring(err))
    if o then
        eq(o.mode, "smart", "default mode")
        eq(o.strategy, "smart", "default strategy name")
        eq(o.max_turns, 0, "default max turns")
        eq(o.profile, "fast", "default profile")
        eq(o.skip_story, true, "default skip story")
        eq(o.forced_npc, false, "default forced_npc")
    end
    local o2, err2 = battle.parse_opts('{"strategy":"classic","max_turns":5,"profile":"safe","skip_story":false,"forced_npc":true,"quest_title":"q","skills":"abc"}')
    check(o2 ~= nil, "parse classic opts: " .. tostring(err2))
    if o2 then
        eq(o2.mode, "classic", "classic mode")
        eq(o2.max_turns, 5, "classic max turns")
        eq(o2.profile, "safe", "classic profile")
        eq(o2.skip_story, false, "classic skip story")
        eq(o2.forced_npc, true, "classic forced npc")
        eq(o2.quest_title, "q", "classic quest title")
    end
    local o3 = battle.parse_opts('{"strategy":"cards","max_turn":3,"battle_profile":"safe"}')
    check(o3 ~= nil and o3.mode == "classic" and o3.max_turns == 3 and o3.profile == "safe", "parse aliases")
    check(battle.parse_opts('{"strategy":"bad"}') == nil, "reject bad strategy")
    check(battle.parse_opts('{"max_turns":-1}') == nil, "reject negative max_turns")
    check(battle.parse_opts('{"max_turns":1001}') == nil, "reject max_turns >1000")
    check(battle.parse_opts('{"profile":"turbo"}') == nil, "reject bad profile")
    check(battle.parse_opts('{"skip_story":1}') == nil, "reject non-bool skip_story")
    check(battle.parse_opts("[]") == nil, "reject non-object")
    local inst = battle.create({ strategy = "smart" })
    check(inst ~= nil and inst.opts ~= nil and inst.opts.mode == "smart", "create instance")
    eq(type(battle.run_code), "function", "run_code exported")
    eq(type(battle.run_once), "function", "run_once exported")

    -- classic.parse_config
    local dc = classic.default_config()
    eq(dc.skill_info[1][1].prio, 7, "classic default prio")
    eq(dc.hougu_info[6].stage, 1, "classic default hougu stage")
    eq(dc.master_skill[3].prio, 7, "classic default master prio")
    local cfg = classic.parse_config('{"skillInfo":[[[1,2,0,3]],[[2,0,0,4]]],"masterSkill":[[1,2,0,0,4],[3,1,0,0,5]],"houguInfo":[[2,5]],"friendSkill":[[1,2,3,4]],"friendHougu":[1,2]}')
    eq(cfg.skill_info[1][1].stage, 1, "classic json skill stage")
    eq(cfg.skill_info[1][1].turn, 2, "classic json skill turn")
    eq(cfg.skill_info[1][1].target, 0, "classic json skill target")
    eq(cfg.skill_info[1][1].prio, 3, "classic json skill prio")
    eq(cfg.skill_info[2][1].prio, 4, "classic json skill row2")
    eq(cfg.master_skill[1].prio, 4, "classic json master prio")
    eq(cfg.master_skill[2].stage, 3, "classic json master stage")
    eq(cfg.hougu_info[1].stage, 2, "classic json hougu stage")
    eq(cfg.hougu_info[1].prio, 5, "classic json hougu prio")
    eq(cfg.friend_skill[1][4], 4, "classic json friend skill")
    eq(cfg.friend_hougu[1], 1, "classic json friend hougu 1")
    eq(cfg.friend_hougu[2], 2, "classic json friend hougu 2")
    local ds = classic.parse_config("")
    eq(ds.skill_info[1][1].prio, 7, "classic empty config default")
    local ct = classic.new(cfg, "safe")
    eq(ct.profile, "safe", "classic instance profile")

    -- plan_turn.parse_plan_json / plan_from_preset
    local p, perr = plan_turn.parse_plan_json('{"turns":[{"servant_skills":"1-1,2-1","master_skills":"1","swap_skill":"1-4","noble_phantasm":2,"target":7,"cards":"1,3,5"}]}')
    check(p ~= nil, "parse plan: " .. tostring(perr))
    if p then
        eq(#p.turns, 1, "plan turn count")
        eq(p.turns[1].servant_skills, "1-1,2-1", "plan servant_skills")
        eq(p.turns[1].master_skills, "1", "plan master_skills")
        eq(p.turns[1].swap_skill, "1-4", "plan swap_skill")
        eq(p.turns[1].noble_phantasm, 2, "plan np")
        eq(p.turns[1].target, 7, "plan target")
        eq(p.turns[1].cards, "1,3,5", "plan cards")
    end
    check(plan_turn.parse_plan_json('{"turns":[{"noble_phantasm":9}]}') == nil, "reject plan np out of range")
    check(plan_turn.parse_plan_json('{"turns":[{"target":4}]}') == nil, "reject plan target out of range")
    check(plan_turn.parse_plan_json("{}") == nil, "reject plan without turns")
    local pj = plan_turn.plan_from_preset({ turns = { { servant_skills = "all", noble_phantasm = 1, target = 6, cards = "" } } })
    eq(#pj.turns, 1, "plan_from_preset turn count")
    eq(pj.turns[1].servant_skills, "all", "plan_from_preset skills")
    eq(pj.turns[1].target, 6, "plan_from_preset target")

    -- turn.evaluate 纯评分（不访问宿主）
    local colors = { 2, 0, 1, 0, 1, 0, 1, 2 }
    local crit = { 0, 0, 0, 0, 0 }
    local sealed = { false, false, false, false, false }
    local resist = { 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0 }
    local group8 = { 0, 1, 2, 0, 1, 0, 1, 2 }
    local np_not_ready = { true, true, true }
    local eval_ctx = {
        multi_kill = false,
        prefers_np_recharge = false,
        first_buster = false,
        prefer_same_color_chain = false,
        preferred_combo = nil,
        servant_atk = { 10000, 10000, 10000 },
        finish_low_hp = false,
    }
    local s1 = turn.evaluate({ 1, 2, 3 }, colors, sealed, resist, crit, group8, np_not_ready, eval_ctx)
    check(type(s1) == "number" and s1 > 0, "turn.evaluate returns positive score")
    local s2 = turn.evaluate({ 6, 7, 8 }, colors, sealed, resist, crit, group8, np_not_ready, eval_ctx)
    check(type(s2) == "number", "turn.evaluate NP chain")
    eq(turn.parse_card_combo("202")[1], 2, "parse_card_combo first")
    eq(turn.parse_card_combo("202")[3], 2, "parse_card_combo third")
    eq(turn.parse_card_combo("203"), nil, "parse_card_combo rejects 3")
    eq(skills.np_dmg_scale(5), 1.67, "np_dmg_scale")
    eq(skills.stage_gate(1, 3, 1, 0, 1), true, "stage_gate true")
    eq(skills.stage_gate(2, 3, 1, 0, 1), false, "stage_gate false")
    eq(skills.target_column_for_active({ true, false, true }, 3), 1, "target_column_for_active")

    -- strategy bundle sanity（p1 已覆盖规则，这里确认 p2 依赖仍可用）
    eq(strategy.count(), 176, "strategy count")
    eq(#strategy.validate(), 0, "strategy validate")
    local rule = strategy.match("冠位钻研战[魔术师]", "")
    check(rule ~= nil, "strategy match grand duel caster")
    if rule then
        local d = directive.directive_for(rule.rule, false)
        eq(d.target_mode, "multi_class_sweep", "grand duel caster target mode")
    end

    -- strategy_match MCP 发布通道（stub H.rpc 捕获 __result）
    local saved_h = rawget(_G, "H")
    local captured = nil
    _G.H = {
        rpc = function(op, args)
            if op == "__result" then captured = args end
            return '{"ok":true}', 0
        end,
    }
    local pub_rc = battle.strategy_match_publish('{"primary":"冠位钻研战[魔术师]","secondary":""}')
    eq(pub_rc, 1, "strategy_match_publish rc")
    check(type(captured) == "string", "strategy_match_publish captured")
    if type(captured) == "string" then
        local resp = json.decode(captured)
        eq(resp.matched, true, "strategy_match_publish matched")
        check(type(resp.name) == "string" and #resp.name > 0, "strategy_match_publish name")
        eq(resp.target_mode, "multi_class_sweep", "strategy_match_publish target_mode")
        eq(resp.rule_count, 176, "strategy_match_publish rule_count")
        check(type(resp.keys) == "table" and #resp.keys > 0, "strategy_match_publish keys")
    end
    local captured_none = nil
    _G.H = {
        rpc = function(op, args)
            if op == "__result" then captured_none = args end
            return '{"ok":true}', 0
        end,
    }
    local pub_none = battle.strategy_match_publish('{"primary":"不存在的关卡标题xyz","secondary":""}')
    eq(pub_none, 1, "strategy_match_publish no match rc")
    if type(captured_none) == "string" then
        local resp2 = json.decode(captured_none)
        eq(resp2.matched, false, "strategy_match_publish no match")
        eq(resp2.reason, "no_key_matched", "strategy_match_publish no match reason")
    end
    _G.H = saved_h
    return fails
end
return M
