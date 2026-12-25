-- P4 终章主线修复、多账号配队求解器与战术规则引擎离线校验。
-- 用法：zig build lua-check -- --entry dev/lua/p4_check.lua

local strategy = require("battle.strategy")
local directive = require("battle.directive")
local battle = require("battle.battle")
local planner = require("battle.planner")
local tactical = require("battle.tactical")
local skills = require("battle.skills")
local quest_specs = require("shared.quest_specs")
local team_solver = require("shared.team_solver")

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
    -- 1. 策略注册表校验 & match_by_id
    local errs = strategy.validate()
    eq(#errs, 0, "strategy.validate errors: " .. table.concat(errs, "; "))
    local r28, e28 = strategy.match_by_id("final_chapter:2_8_abyss_kirei")
    check(r28 ~= nil and e28 == nil, "match_by_id 2_8")
    if r28 then
        eq(r28.rule.enemy_bars_total, 3, "2_8 bars")
        eq(r28.rule.no_easy_kill_skip, true, "2_8 no_easy_kill_skip")
        eq(r28.rule.prefer_stripper, true, "2_8 prefer_stripper")
    end

    -- 2. 终章关键消歧（strategy.match + quest_specs.match_spec）
    local m52 = strategy.match("主系统", "终章 第5节 空洞天球理论")
    check(m52 ~= nil and m52.id == "final_chapter:5_2_mainsystem", "match 5-2 got=" .. tostring(m52 and m52.id))
    local m53 = strategy.match("马里斯·迦勒底亚斯", "终章 第5节 空洞天球理论")
    check(m53 ~= nil and m53.id == "final_chapter:5_3_maris", "match 5-3 got=" .. tostring(m53 and m53.id))
    local m72 = strategy.match("马里斯·迦勒底亚斯", "终章 第7节 逆光")
    check(m72 ~= nil and m72.id == "final_chapter:7_2_maris_seven", "match 7-2 got=" .. tostring(m72 and m72.id))

    local s27 = quest_specs.match_spec({ "变动坐标点0号", "起源特异点" }, {})
    eq(s27 and s27.id, "final_chapter:2_7_abyss_saber", "spec 2-7 before clear")
    local s28 = quest_specs.match_spec({ "变动坐标点0号", "起源特异点" }, { ["final_chapter:2_7_abyss_saber"] = true })
    eq(s28 and s28.id, "final_chapter:2_8_abyss_kirei", "spec 2-8 after 2-7 clear")
    local s52 = quest_specs.match_spec({ "主系统", "终章 第5节 空洞天球理论" }, {})
    eq(s52 and s52.id, "final_chapter:5_2_mainsystem", "spec 5-2")
    local s53 = quest_specs.match_spec({ "马里斯·迦勒底亚斯", "终章 第5节 空洞天球理论" }, {})
    eq(s53 and s53.id, "final_chapter:5_3_maris", "spec 5-3")
    local s72 = quest_specs.match_spec({ "马里斯·迦勒底亚斯", "终章 第7节 逆光" }, {})
    eq(s72 and s72.id, "final_chapter:7_2_maris_seven", "spec 7-2")
    local s53_bare = quest_specs.match_spec({ "马里斯·迦勒底亚斯", "终章" }, {})
    eq(s53_bare and s53_bare.id, "final_chapter:5_3_maris", "spec 5-3 bare before clear")
    local s72_bare = quest_specs.match_spec({ "马里斯·迦勒底亚斯", "终章" }, { ["final_chapter:5_3_maris"] = true })
    eq(s72_bare and s72_bare.id, "final_chapter:7_2_maris_seven", "spec 7-2 bare after 5-3 clear")

    -- 3. 5-3 胜负条件：8 回合存活通关 + 禁续关
    check(s53 ~= nil and s53.win_mode == "survive_turns" and s53.win_turns == 8 and s53.no_revive == true, "5-3 spec win_mode/turns/no_revive")
    eq(quest_specs.is_no_revive("final_chapter:5_3_maris"), true, "5-3 is_no_revive")
    eq(quest_specs.is_no_revive("final_chapter:7_2_maris_seven"), false, "7-2 allow revive flag false")
    if m53 then
        eq(m53.rule.target_mode, "stall_survive", "5-3 target_mode")
        eq(m53.rule.force_safe, true, "5-3 force_safe")
        eq(m53.rule.no_revive, true, "5-3 no_revive")
        local p6, p6err = strategy.invoke_hook(m53.strategy, "onTurn", { turn = 6 })
        check(p6 ~= nil and p6err == nil, "5-3 onTurn t6: " .. tostring(p6err))
        if p6 then
            eq(p6.target_mode, "stall_survive", "5-3 t6 stays stall_survive")
            eq(p6.force_safe, true, "5-3 t6 stays force_safe")
            eq(p6.no_revive, true, "5-3 t6 stays no_revive")
        end
    end

    -- 4. directive 新字段校验
    local vp, vperr = directive.validate_patch({
        boss_charge_per_turn = 2,
        enemy_bars_total = 10,
        enemy_phase = 6,
        no_easy_kill_skip = true,
        skip_copyable_buff = true,
        prefer_stripper = true,
        no_revive = true,
    })
    check(vp ~= nil and vperr == nil, "directive validate new fields: " .. tostring(vperr))
    check(directive.validate_patch({ boss_charge_per_turn = 9 }) == nil, "reject boss_charge_per_turn=9")
    check(directive.validate_patch({ enemy_phase = 8 }) == nil, "reject enemy_phase=8")

    -- 5. battle.parse_opts 支持 guide_id
    local bo, boerr = battle.parse_opts('{"guide_id":"final_chapter:2_8_abyss_kirei"}')
    check(bo ~= nil and boerr == nil and bo.guide_id == "final_chapter:2_8_abyss_kirei", "battle parse_opts guide_id")

    -- 6. planner 单体战续观察 & 多格充能预判
    local o1 = planner.observe_immortal(1701, 1701, false, 1, false)
    eq(o1.mark, false, "observe_immortal solo blocked by default")
    local o2 = planner.observe_immortal(1701, 1701, false, 1, true)
    eq(o2.mark, true, "observe_immortal solo allowed when allow_solo=true")
    eq(planner.is_enemy_np_imminent(3, 5, 2), true, "7-2 charge_per_turn=2 imminent at 3/5")
    eq(planner.is_enemy_np_imminent(2, 5, 2), false, "7-2 charge_per_turn=2 not imminent at 2/5")

    -- 7. tactical 万象解析 EX 复制位 & 条件规则 & 职阶特殊倍率
    local SB = tactical.SB
    eq(tactical.is_copyable_buff(SB.card_up), false, "pure card_up not copyable")
    eq(tactical.is_copyable_buff(SB.special_mod), true, "special_mod copyable")
    eq(tactical.is_copyable_buff(SB.dmg_plus), true, "dmg_plus copyable")
    eq(tactical.is_copyable_buff(SB.hits_up), true, "hits_up copyable")
    local tp = tactical.eval_rules(r28.strategy.tactical_rules, {
        turn = 3,
        enemies = { { slot = 1, hp = 1701, bar = 2, alive = true, just_broke = true, suspected_guts = true, np_full = true } },
    })
    check(tactical.skill_prio_for_tags(tp, SB.guts_remove) == 1, "2-8 guts_remove boosted to 1")
    check(tactical.skill_prio_for_tags(tp, SB.anti_purge) == 1, "2-8 anti_purge boosted to 1")
    check(tactical.skill_prio_for_tags(tp, SB.cleanse) == 4, "2-8 turn 3 mud rain cleanse boosted to 4")

    -- 7-2 阶段倍率 & 377/444 特殊倍率
    eq(skills.class_advantage_for_servant(7, 14, 0, 1), 3.0, "7-2 phase 1 Berserker 3.0x")
    eq(skills.class_advantage_for_servant(11, 14, 0, 1), 0.5, "7-2 phase 1 MoonCancer 0.5x")
    eq(skills.class_advantage_for_servant(14, 7, 377, 0), 2.0, "Draco vs Berserker 2.0x")
    eq(skills.class_advantage_for_servant(14, 1, 377, 0), 1.5, "Draco vs Saber 1.5x")
    eq(skills.class_advantage_for_servant(14, 10, 444, 0), 2.0, "U-Olga vs AlterEgo 2.0x")
    eq(skills.class_advantage_for_servant(14, 11, 444, 0), 0.5, "U-Olga vs MoonCancer 0.5x")

    -- 8. TeamSolver 多账号配队求解
    local acc = {
        owned_servants = {
            ["800100"] = true, -- 玛修
            ["504500"] = true, -- C呆
            ["604200"] = true, -- 光高扬
            ["2300900"] = true, -- C.I.E.L (含 guts_remove!)
            ["4000100"] = true, -- U-奥
            ["505300"] = true, -- 梣
            ["100100"] = true, -- 阿尔托莉雅 Saber (用于验证术阶限定过滤)
        },
        servant_details = {
            ["504500"] = { id = "504500", level = 90, np_level = 1, skills = { 10, 10, 10 } },
            ["604200"] = { id = "604200", level = 90, np_level = 1, skills = { 10, 10, 10 } },
            ["2300900"] = { id = "2300900", level = 100, np_level = 3, skills = { 10, 10, 10 } },
            ["4000100"] = { id = "4000100", level = 120, np_level = 3, skills = { 10, 10, 10 } },
            ["505300"] = { id = "505300", level = 90, np_level = 2, skills = { 10, 10, 10 } },
            ["100100"] = { id = "100100", level = 90, np_level = 1, skills = { 10, 10, 10 } },
        },
    }
    local p53, p53e = team_solver.solve(s53, acc)
    check(p53 ~= nil and p53e == nil, "solver 5-3: " .. tostring(p53e))
    if p53 then
        eq(#p53.servants, 3, "solver 5-3 recommends 3 servants")
        eq(p53.no_revive, true, "solver 5-3 no_revive")
        for _, sid in ipairs(p53.servants) do
            check(sid ~= "800100", "solver 5-3 must ban Mash (800100)")
        end
    end

    local s21 = quest_specs.get("final_chapter:2_1_xe")
    local p21 = team_solver.solve(s21, acc)
    check(p21 ~= nil and #p21.servants == 1 and p21.servants[1] == "800100", "solver 2-1 Mash solo")

    local s_pro = quest_specs.get("final_chapter:prologue_caster")
    local p_pro = team_solver.solve(s_pro, acc)
    if p_pro then
        for _, sid in ipairs(p_pro.servants) do
            check(sid ~= "100100", "solver prologue_caster must exclude Saber 100100")
        end
    end

    local s28_spec = quest_specs.get("final_chapter:2_8_abyss_kirei")
    local p28 = team_solver.solve(s28_spec, acc)
    check(p28 ~= nil and #p28.servants >= 2, "solver 2-8 generated team")
    if p28 then
        local has_ciel = false
        for _, sid in ipairs(p28.servants) do
            if sid == "2300900" then has_ciel = true end
        end
        eq(has_ciel, true, "solver 2-8 selects C.I.E.L for guts_remove/buff_strip")
    end

    local p52 = team_solver.solve(s52, acc)
    check(p52 ~= nil and p52.servants[1] == "800100" and p52.servants[2] == "2801200" and #p52.servants == 4, "solver 5-2 fixed Mash+Solomon max 4")

    -- 9. 验证 formation 依赖的 quest_specs 与 general_rules 所有策略 id 对应（支持 strategy_id 别名）
    for _, sp in ipairs(quest_specs.SPECS) do
        local sid = sp.strategy_id or sp.id
        local r = strategy.match_by_id(sid)
        check(r ~= nil, "missing battle strategy for QuestSpec " .. tostring(sp.id) .. " -> " .. tostring(sid))
    end

    -- 10. 确认 5-3 / 7-2 / 2-8 tactical_rules 结构合法（所有 patch 可过 directive.validate_patch）
    for _, id in ipairs({ "final_chapter:2_2_xd", "final_chapter:2_5_xb", "final_chapter:2_7_abyss_saber", "final_chapter:2_8_abyss_kirei", "final_chapter:5_2_mainsystem", "final_chapter:5_3_maris", "final_chapter:7_2_maris_seven" }) do
        local r = strategy.match_by_id(id)
        check(r ~= nil, "strategy exists: " .. id)
        local rules = r and r.strategy and r.strategy.tactical_rules
        check(type(rules) == "table" and #rules > 0, "tactical_rules populated: " .. id)
        if type(rules) == "table" then
            for i = 1, #rules do
                if type(rules[i].patch) == "table" then
                    local vp2, verr = directive.validate_patch(rules[i].patch)
                    check(vp2 ~= nil and verr == nil, id .. " rule#" .. tostring(i) .. " patch invalid: " .. tostring(verr))
                end
            end
        end
    end

    -- 11. 2-7 变体命中 2-8 时同步更新 guide_id / guide_name
    local v28 = directive.match_variant(strategy.match_by_id("final_chapter:2_7_abyss_saber").rule.variants, 1, 197498)
    check(v28 ~= nil and v28.guide_id == "final_chapter:2_8_abyss_kirei" and v28.no_easy_kill_skip == true, "2-7 variant matches 2-8 hp<=600000")
    local d_tmp = directive.directive_for(strategy.match_by_id("final_chapter:2_7_abyss_saber").rule, false)
    directive.apply_variant(d_tmp, v28)
    eq(d_tmp.guide_id, "final_chapter:2_8_abyss_kirei", "apply_variant updates guide_id")
    eq(d_tmp.max_skills_per_turn, 0, "apply_variant clears 2-7 skill cap for 2-8")
    eq(d_tmp.enemy_bars_total, 3, "apply_variant sets 2-8 bars=3")

    return fails
end

return M
