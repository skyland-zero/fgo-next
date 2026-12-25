-- P5 周回编队级自动调速闭环（P1 farm_timing/farm_optimizer + P2 plan_turn waves + battle parse_opts）离线校验。
-- 用法：zig build lua-check -- --entry dev/lua/p5_farm_opt_check.lua

local farm_timing = require("shared.farm_timing")
local farm_optimizer = require("shared.farm_optimizer")
local plan_turn = require("battle.plan_turn")
local battle = require("battle.battle")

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
    -- 1. farm_timing 默认值、限幅、P95、AIMD
    local def = farm_timing.resolve("fast", { card_pick_delay_ms = 5, wait_cards_init_ms = 9999 })
    eq(def.card_pick_delay_ms, 35, "clamp min card_pick_delay_ms")
    eq(def.wait_cards_init_ms, 450, "clamp max wait_cards_init_ms")
    eq(farm_timing.percentile({ 100, 200, 300, 400, 500 }, 0.95), 500, "p95 nearest rank")

    local streak = 0
    local cur = farm_timing.defaults_for("fast")
    for _ = 1, 3 do
        local u = farm_timing.update_aimd(cur, "fast", streak, { 260, 270, 280 }, {})
        cur = u.timing
        streak = u.clean_streak
    end
    check(cur.card_pick_delay_ms < 55, "AIMD tightens card_pick_delay_ms after 3 clean runs")
    check(cur.wait_cards_init_ms < 260, "AIMD tightens wait_cards_init_ms toward p95-margin")
    eq(streak, 0, "streak resets after tighten")

    local bo = farm_timing.update_aimd(cur, "fast", 2, { 260 }, { attack_retaps = 1, card_stalls = 1 })
    eq(bo.backed_off, true, "AIMD backoff on anomaly")
    eq(bo.clean_streak, 0, "AIMD resets streak on anomaly")
    check(bo.timing.card_pick_delay_ms > cur.card_pick_delay_ms, "card_pick_delay_ms backed off")
    check(bo.timing.wait_cards_init_ms > cur.wait_cards_init_ms, "wait_cards_init_ms backed off")

    -- 2. 编队指纹隔离
    local k1 = farm_optimizer.build_lineup_key({
        quest_key = "自由关A", servants = { 504500, 4000100, 504500 }, equips = { 101, 102, 103 },
        support_collection_no = 284, mystic_code_id = 40, strategy = "auto", enemy_sig = "1:50000",
    })
    local k2 = farm_optimizer.build_lineup_key({
        quest_key = "自由关A", servants = { 504500, 4000100, 314000 }, equips = { 101, 102, 103 },
        support_collection_no = 284, mystic_code_id = 40, strategy = "auto", enemy_sig = "1:50000",
    })
    check(k1 ~= k2, "lineup_key changes when servant changes")
    local k1_same = farm_optimizer.build_lineup_key({
        quest_key = "自由关A", servants = { 504500, 4000100, 504500 }, equips = { 101, 102, 103 },
        support_collection_no = 284, mystic_code_id = 40, strategy = "auto", enemy_sig = "1:50000",
    })
    eq(k1, k1_same, "lineup_key deterministic")

    -- 3. 稳态 3T 自动固化 + skip_mc_probe + 异常回滚
    local store = farm_optimizer.empty_store()
    local seq3 = {
        { wave = 1, turn = 1, servant_skills = "1-1,2-1", master_skills = "", swap_skill = "", noble_phantasm = 2, target = 0, cards = "" },
        { wave = 2, turn = 2, servant_skills = "3-1", master_skills = "", swap_skill = "", noble_phantasm = 2, target = 0, cards = "" },
        { wave = 3, turn = 3, servant_skills = "2-3", master_skills = "", swap_skill = "", noble_phantasm = 2, target = 6, cards = "" },
    }
    local tel_ok = {
        won = true, turns = 3, elapsed_ms = 55000, wait_cards_ms = { 250, 260, 270 },
        attack_retaps = 0, card_stalls = 0, rc_neg2 = 0, unexpected_modal = 0,
        mc_used_count = 0, mc_used_turns = {}, turn_seq = seq3,
        servants = { 504500, 4000100, 504500 }, equips = { 101, 102, 103 }, mystic_code_id = 40,
    }
    for _ = 1, 3 do
        farm_optimizer.record_battle(store, k1, tel_ok, { quest_title = "自由关A", now_ms = 1000 })
    end
    local p1 = store.profiles[k1]
    eq(p1.battles, 3, "3 battles recorded")
    eq(p1.auto_plan_enabled, true, "auto_plan promoted after 3 identical clean runs")
    local patch = farm_optimizer.build_battle_args_patch(p1, { explicit_plan_or_preset = false })
    eq(patch.skip_mc_probe, true, "skip_mc_probe enabled after 3 zero-MC runs")
    check(patch.plan_data ~= nil and #patch.plan_data.waves == 3, "auto_plan carries 3 waves")

    -- 4. 离线剪枝合入 + 实机补刀回滚并永久拉黑
    local okp, added = farm_optimizer.apply_prune_suggestions(store, k1, {
        prunable_skills = { "2-3" }, estimated_saved_ms = 2400,
    })
    check(okp == true and added == 1, "apply_prune_suggestions adds 2-3")
    local patch2 = farm_optimizer.build_battle_args_patch(p1, {})
    eq(patch2.pruned_skills and patch2.pruned_skills[1], "2-3", "patch carries pruned skill 2-3")
    farm_optimizer.record_battle(store, k1, {
        won = true, turns = 4, elapsed_ms = 72000, wait_cards_ms = { 260 }, extra_cards_needed = true,
    }, { active_pruned_skills = { "2-3" }, used_auto_plan = true, now_ms = 2000 })
    eq(#p1.pruned_skills, 0, "pruned skill cleared on rollback")
    eq(p1.prune_blacklist[1], "2-3", "rolled-back skill added to blacklist")
    eq(p1.auto_plan_enabled, false, "auto_plan rolled back on turns>3")
    local _, added2 = farm_optimizer.apply_prune_suggestions(store, k1, { prunable_skills = { "2-3" } })
    eq(added2, 0, "blacklisted skill rejected on re-import")

    -- 5. plan_turn waves[w][t] 解析与选择
    local parsed_plan, perr = plan_turn.parse_plan_json('{"skip_mc_probe":true,"turns":[{"servant_skills":"1-1","noble_phantasm":1}],"waves":[[{"servant_skills":"1-1","noble_phantasm":1}],[{"servant_skills":"2-1","noble_phantasm":2,"target":6}]]}')
    check(parsed_plan ~= nil and perr == nil, "parse plan with waves: " .. tostring(perr))
    if parsed_plan then
        eq(parsed_plan.skip_mc_probe, true, "plan skip_mc_probe parsed")
        local w2t1 = plan_turn.turn_for_wave(parsed_plan, 2, 2, 1)
        eq(w2t1 and w2t1.servant_skills, "2-1", "turn_for_wave wave 2 turn 1")
        eq(w2t1 and w2t1.target, 6, "turn_for_wave target 6")
    end

    -- 6. battle.parse_opts 兼容新字段
    local bo2, berr = battle.parse_opts({
        strategy = "smart",
        timing = { card_pick_delay_ms = 45 },
        skip_mc_probe = true,
        skip_mc_turns = { 1, 2 },
        pruned_skills = { "2-3" },
        plan_data = { turns = { { servant_skills = "1-1", noble_phantasm = 1 } } },
    })
    check(bo2 ~= nil and berr == nil, "battle parse_opts accepts optimizer fields: " .. tostring(berr))
    if bo2 then
        eq(bo2.skip_mc_probe, true, "bo2.skip_mc_probe")
        eq(bo2.skip_mc_turns[2], true, "bo2.skip_mc_turns[2]")
        eq(bo2.pruned_skills["2-3"], true, "bo2.pruned_skills['2-3']")
    end

    return fails
end

return M
