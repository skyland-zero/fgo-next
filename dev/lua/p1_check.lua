-- P1 纯逻辑与策略模块自检（zig build lua-check -- --entry dev/lua/p1_check.lua）。
-- 期望值来自原 Zig 单测手算样例与 TS 策略 hook 行为；断言失败计数作为 run() 返回值。

local json = require("shared.json")
local cards = require("battle.cards")
local planner = require("battle.planner")
local belief = require("battle.belief")
local directive = require("battle.directive")
local strategy = require("battle.strategy")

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

local function approx(actual, expected, eps, msg)
    if type(actual) ~= "number" or math.abs(actual - expected) > eps then
        report(msg .. ": expected≈" .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function list_eq(a, b, msg)
    if type(a) ~= "table" or #a ~= #b then
        report(msg .. ": list length mismatch")
        return
    end
    for i = 1, #b do
        if a[i] ~= b[i] then
            report(msg .. "[" .. i .. "]: expected=" .. tostring(b[i]) .. " actual=" .. tostring(a[i]))
            return
        end
    end
end

local function contains(t, needle, msg)
    if type(t) ~= "table" then
        report(msg .. ": not a table")
        return
    end
    for i = 1, #t do
        if t[i] == needle then return end
    end
    report(msg .. ": missing " .. tostring(needle))
end

-- ------------------------------------------------------------ JSON
local function test_json()
    local v, err = json.decode('{"a":1,"b":[true,null,"x\\n\\u4e2d"],"c":-2.5}')
    check(v ~= nil, "json decode failed: " .. tostring(err))
    eq(v.a, 1, "json a")
    eq(v.b[1], true, "json b1")
    check(v.b[2] == json.null, "json b2 null")
    eq(v.b[3], "x\n中", "json b3")
    eq(v.c, -2.5, "json c")
    local enc = json.encode({ a = 1, b = { true, "x" } })
    eq(enc, '{"a":1,"b":[true,"x"]}', "json encode")
    local d2 = json.decode(enc)
    eq(d2.a, 1, "json roundtrip a")
    eq(d2.b[2], "x", "json roundtrip b2")
    local bad, berr = json.decode("{bad}")
    check(bad == nil and berr ~= nil, "json bad input must fail")
    local empty, eerr = json.decode("{}")
    check(empty ~= nil, "json empty object: " .. tostring(eerr))
    local n, nrc = nil, nil
    n, nrc = json.decode("[1,2]")
    check(n ~= nil and n[2] == 2, "json array")
    local rt = json.decode(json.encode({ k = 'a"b\\c' }))
    check(rt ~= nil, "json escape roundtrip decode")
    if rt then eq(rt.k, 'a"b\\c', "json escape roundtrip") end
end

-- ------------------------------------------------------------ cards
local function test_cards()
    local hand1 = {
        { color = 2, group = 0 },
        { color = 0, group = 1 },
        { color = 1, group = 2 },
        { color = 0, group = 0 },
        { color = 1, group = 1 },
    }
    approx(cards.combo_score(hand1, { 1, 2, 3 }), 4.36, 1e-9, "comboScore 异色无连锁(首Buster)")
    approx(cards.combo_score(hand1, { 3, 1, 2 }), 3.44, 1e-9, "comboScore 异色无连锁(首Quick)")

    local same_color = {
        { color = 2, group = 0 },
        { color = 2, group = 1 },
        { color = 2, group = 2 },
        { color = 0, group = 0 },
        { color = 1, group = 1 },
    }
    approx(cards.combo_score(same_color, { 1, 2, 3 }), 9.66, 1e-9, "comboScore 同色链不同组")
    local linked = {
        { color = 2, group = 0 },
        { color = 2, group = 0 },
        { color = 2, group = 0 },
        { color = 0, group = 1 },
        { color = 1, group = 2 },
    }
    approx(cards.combo_score(linked, { 1, 2, 3 }), 13.56, 1e-9, "comboScore 同色同组连携")

    local buster3 = {
        { color = 2, resist = 1, group = 0 },
        { color = 2, resist = 1, group = 0 },
        { color = 2, resist = 1, group = 0 },
        { color = 0, group = 1 },
        { color = 0, group = 2 },
    }
    list_eq(cards.choose(buster3), { 1, 2, 3 }, "chooseCards 选同色爆破三卡")

    local first_buster = {
        { color = 0, group = 0 },
        { color = 1, group = 1 },
        { color = 0, group = 2 },
        { color = 1, group = 0 },
        { color = 2, group = 1 },
    }
    eq(cards.choose(first_buster)[1], 5, "chooseCards 红卡置首")

    local sealed_hand = {
        { color = 2, resist = 1, sealed = true, group = 0 },
        { color = 2, group = 0 },
        { color = 2, group = 1 },
        { color = 2, group = 2 },
        { color = 0, group = 0 },
    }
    local pick = cards.choose(sealed_hand)
    for i = 1, 3 do check(pick[i] ~= 1, "chooseCards 避开封印卡") end

    local crit_hand = {
        { color = 0, crit_stars = 9, group = 0 },
        { color = 0, resist = 1, group = 1 },
        { color = 0, group = 2 },
        { color = 1, group = 0 },
        { color = 1, group = 1 },
    }
    local pick2 = cards.choose(crit_hand)
    local has0, has1 = false, false
    for i = 1, 3 do
        if pick2[i] == 1 then has0 = true end
        if pick2[i] == 2 then has1 = true end
    end
    check(has0 and has1, "chooseCards 暴击与弱点加权")

    -- single_score（turn.zig singleScore）
    local colors = { 0, 1, 2, 2, 0 }
    local resists = { 0, 0, 0, 0, 0 }
    local crits = { 0, 0, 0, 0, 0 }
    local sealed = { false, false, false, false, false }
    approx(cards.single_score(colors, resists, crits, sealed, 1), 0.8, 1e-9, "singleScore arts")
    approx(cards.single_score(colors, resists, crits, sealed, 3), 1.1, 1e-9, "singleScore buster")
    local crits2 = { 5, 0, 0, 0, 0 }
    approx(cards.single_score(colors, resists, crits2, sealed, 1), 1.2, 1e-9, "singleScore crit")
    local sealed2 = { true, false, false, false, false }
    eq(cards.single_score(colors, resists, crits, sealed2, 1), 0.0, "singleScore sealed")
    list_eq(cards.parse_combo("202"), { 2, 0, 2 }, "parse_combo valid")
    eq(cards.parse_combo("203"), nil, "parse_combo invalid digit")
    eq(cards.parse_combo("20"), nil, "parse_combo short")
end

-- ------------------------------------------------------------ planner
local function test_planner()
    local a = planner.estimate_np_damage(12000, 300, 1.0, 1.0, 0.0, false)
    local b = planner.estimate_np_damage(12000, 450, 1.0, 1.0, 0.0, false)
    check(b > a, "np dmg mult monotonic")
    local adv2 = planner.estimate_np_damage(12000, 300, 2.0, 1.0, 0.0, false)
    local neu = planner.estimate_np_damage(12000, 300, 1.0, 1.0, 0.0, false)
    check(adv2 > neu, "np dmg adv monotonic")
    local cons = planner.estimate_np_damage(12000, 300, 1.0, 1.0, 0.0, true)
    check(cons < a, "np dmg conservative lower")
    eq(planner.estimate_np_damage(12000, 0, 2.0, 1.0, 0.0, false), 0, "np dmg zero mult")
    local buff = planner.estimate_np_damage(12000, 300, 1.0, 1.0, 0.5, false)
    check(buff > a, "np dmg buff higher")
    eq(a, 8280, "np dmg exact 12000/300")
    eq(cons, 7452, "np dmg exact conservative")
    -- detailed: Quick/Buster np color mod
    eq(planner.estimate_np_damage_detailed(10000, 300, 1, 1, 1.0, 1.0, 0.0, false), 5520, "np dmg quick 0.8")
    eq(planner.estimate_np_damage_detailed(10000, 300, 2, 1, 1.0, 1.0, 0.0, false), 10350, "np dmg buster 1.5")

    check(planner.np_gain_score(0, 0, false) > planner.np_gain_score(1, 0, false), "npGain arts>quick")
    eq(planner.np_gain_score(2, 0, false), 0.0, "npGain buster 0")
    check(planner.np_gain_score(0, 2, false) > planner.np_gain_score(0, 0, false), "npGain pos mult")
    check(planner.np_gain_score(0, 0, true) > planner.np_gain_score(0, 0, false), "npGain artsFirst add")
    eq(planner.np_gain_score(0, 0, false), 3.0, "npGain arts pos0")
    eq(planner.np_gain_score(0, 1, true), 6.0, "npGain arts first pos1")
    eq(planner.np_gain_score(1, 2, true), 4.0, "npGain quick first pos2")
    check(planner.hand_np_gain({ 0, 2, 1, 2, 0 }, { 1, 2, 3 }, false) > 0.0, "handNpGain basic")
    eq(planner.hand_np_gain({ 0, 1, 2, 2, 2 }, { 6, 7, 8 }, true), 0.0, "handNpGain oob")
    approx(planner.hand_np_gain({ 0, 1, 2, 2, 2, 0, 2, 2 }, { 6, 2, 3 }, true), 3.0, 1e-9, "handNpGain arts np first")
    approx(planner.hand_np_gain({ 0, 1, 2, 2, 2, 2, 2, 2 }, { 6, 2, 3 }, true), 1.5, 1e-9, "handNpGain buster np first")

    eq(planner.apply_bar_damage(10000, 25000), 0, "bar damage overkill")
    eq(planner.apply_bar_damage(10000, 6000), 4000, "bar damage remain")
    eq(planner.apply_bar_damage(0, 6000), 0, "bar damage dead")

    eq(planner.target_column_for_active({ true, true, true }, 1), 1, "target column slot1")
    eq(planner.target_column_for_active({ true, true, true }, 3), 3, "target column slot3")
    eq(planner.target_column_for_active({ true, false, true }, 1), 1, "target column gap slot1")
    eq(planner.target_column_for_active({ true, false, true }, 3), 2, "target column gap slot3")
    eq(planner.target_column_for_active({ true, false, true }, 2), 1, "target column fallback first active")
    eq(planner.target_column_for_active({ false, false, true }, 3), 1, "target column only last active")
    eq(planner.target_column_for_active({ false, false, false }, 2), 1, "target column none active")

    local o1 = planner.observe_immortal(100000, 100000, true, 0)
    eq(o1.streak, 1, "immortal streak 1"); check(not o1.mark, "immortal not marked at 1")
    local o2 = planner.observe_immortal(100000, 100000, true, 1)
    eq(o2.streak, 2, "immortal streak 2"); check(o2.mark, "immortal marked at 2")
    local o3 = planner.observe_immortal(100000, 80000, true, 2)
    check(o3.clear and o3.streak == 0, "immortal clear on hp drop")
    local o4 = planner.observe_immortal(50000, 60000, false, 2)
    check(not o4.mark, "immortal single enemy not marked")
end

-- ------------------------------------------------------------ belief
local function test_belief()
    local b = belief.new()
    belief.reset_stage(b, 1)
    belief.record_cast(b, 1, 1, 1, 3, true, 3)
    belief.record_cast(b, 1, 2, 0, 1, true, 1)
    approx(belief.offense_buff_bonus(b, 3, 1), 0.25, 1e-9, "belief bonus turn1")
    approx(belief.offense_buff_bonus(b, 3, 3), 0.25, 1e-9, "belief bonus turn3")
    eq(belief.offense_buff_bonus(b, 3, 4), 0.0, "belief bonus expired")
    eq(belief.offense_buff_bonus(b, 1, 2), 0.0, "belief 1T expired")
    eq(belief.casts_on_turn(b, 1), 2, "belief casts on turn")
    local s = belief.format_summary(b, 3, 1)
    check(string.find(s, "信念", 1, true) ~= nil, "belief summary contains 信念")
    check(string.find(s, "共记录2次施放", 1, true) ~= nil, "belief summary counts")
    belief.reset_stage(b, 2)
    eq(b.cast_len, 0, "belief reset on new stage")
    -- 容量裁剪：48 条后丢弃最旧一半
    local b2 = belief.new()
    belief.reset_stage(b2, 1)
    for i = 1, 49 do belief.record_cast(b2, i, 1, 1, 1, true, 1) end
    check(b2.cast_len < 49, "belief cap trim")
    check(b2.cast_len >= 24, "belief cap keeps tail")
end

-- ------------------------------------------------------------ directive
local function test_directive()
    local p
    p = directive.validate_patch({})
    check(p ~= nil, "patch empty ok")
    p = directive.validate_patch({ target_mode = "adds_first", force_safe = true, hold_np_turns = 0, max_skills_per_turn = 255, card_combo = "202", limited_mystic_code = "ares", name_priority = { "a" } })
    check(p ~= nil, "patch full valid")
    eq(p.target_mode, "adds_first", "patch target_mode")
    eq(directive.validate_patch({ target_mode = "x" }), nil, "patch bad target_mode")
    eq(directive.validate_patch({ force_safe = 1 }), nil, "patch bool type")
    eq(directive.validate_patch({ hold_np_turns = 256 }), nil, "patch hold range")
    eq(directive.validate_patch({ hold_np_turns = 2.5 }), nil, "patch int check")
    eq(directive.validate_patch({ unknown = 1 }), nil, "patch unknown field")
    eq(directive.validate_patch({ name_priority = { "a", "" } }), nil, "patch empty name item")
    eq(directive.validate_patch({ card_combo = "203" }), nil, "patch bad combo")
    check(directive.validate_patch({ card_combo = "" }) ~= nil, "patch empty combo ok")
    eq(directive.validate_patch({ limited_mystic_code = "x" }), nil, "patch bad mc")
    eq(directive.validate_patch({ target_mode = json.null }), nil, "patch null rejected")
    eq(directive.validate_patch("x"), nil, "patch non-table rejected")
    eq(directive.validate_patch({ 1, 2 }), nil, "patch array rejected")

    local d = directive.new_directive()
    eq(d.force_safe, false, "new directive force_safe")
    eq(d.target_mode, "auto", "new directive target_mode")
    check(directive.apply_patch(d, { force_safe = true }) == true, "apply_patch changed")
    eq(d.force_safe, true, "apply_patch set")
    check(directive.apply_patch(d, { force_safe = true }) == false, "apply_patch unchanged")
    check(directive.apply_patch(d, { card_combo = "202" }) == true, "apply_patch combo")
    check(directive.apply_patch(d, { card_combo = "" }) == true, "apply_patch combo clear")
    check(directive.apply_patch(d, { name_priority = { "a" } }) == true, "apply_patch name_priority")
    check(directive.apply_patch(d, { name_priority = { "a" } }) == false, "apply_patch name_priority same")

    local norm = directive.normalize({ id = "x", keys = { "k" }, formation_tiers = { { id = "t" } }, onTurn = function() end }, "general")
    eq(norm.category, "general", "normalize default category")
    eq(norm.force_safe, true, "normalize default force_safe")
    eq(norm.target_mode, "auto", "normalize default target_mode")
    eq(norm.keys[1], "k", "normalize keys")
    eq(norm.hooks.onTurn, true, "normalize hook onTurn")
    eq(norm.hooks.onWaveStart, false, "normalize hook onWaveStart")
    eq(norm.formation_tiers, nil, "normalize drops formation_tiers")
    local norm2 = directive.normalize({ id = "y", category = "advanced", keys = {} }, "general")
    eq(norm2.category, "advanced", "normalize keeps explicit category")
    eq(norm2.formation, nil, "normalize formation nil")
    local norm3 = directive.normalize({ id = "z", formation = { servants = { "1" }, equips = {}, noSupport = true } }, "general")
    eq(norm3.formation.noSupport, true, "normalize formation noSupport")
    eq(norm3.formation.servants[1], "1", "normalize formation servants")

    local df = directive.directive_for(nil, true)
    eq(df.guide_category, "npc", "directive_for npc category")
    eq(df.target_mode, "multi_class_sweep", "directive_for npc target_mode")
    eq(df.force_safe, true, "directive_for npc force_safe")
    eq(df.guide_status, "fail_safe", "directive_for npc status")
    local df0 = directive.directive_for(nil, false)
    eq(df0.target_mode, "auto", "directive_for default")
    eq(df0.guide_category, "", "directive_for default guide_category")
    local rule = { target_mode = "adds_first", force_safe = false, prefer_arts_charge = true, no_wave_hold = true, hold_np_turns = 2, category = "main_story", name = "N", status = "auto" }
    local df1 = directive.directive_for(rule, false)
    eq(df1.target_mode, "adds_first", "directive_for rule target_mode")
    eq(df1.force_safe, false, "directive_for rule force_safe")
    eq(df1.prefer_arts_charge, true, "directive_for rule prefer_arts_charge")
    eq(df1.hold_np_turns, 2, "directive_for rule hold")
    eq(df1.guide_category, "main_story", "directive_for rule category")
    local df2 = directive.directive_for(rule, true)
    eq(df2.force_safe, true, "directive_for forced npc forces safe")

    -- variants / stage overrides
    local variants = {
        { max_enemy_hp = 100000, target_mode = "rush_break", force_safe = false },
        { min_enemy_hp = 200000, target_mode = "stall_survive", name = "big" },
    }
    local v = directive.match_variant(variants, 2, 80000)
    check(v ~= nil and v.max_enemy_hp == 100000, "match_variant first")
    local v2 = directive.match_variant(variants, 2, 300000)
    check(v2 ~= nil and v2.name == "big", "match_variant second")
    eq(directive.match_variant(variants, 0, 0), nil, "match_variant none")

    local base = directive.new_directive()
    base.target_mode = "auto"
    base.force_safe = false
    base.stage_overrides = { { stage = 2, target_mode = "adds_first", force_safe = true } }
    base.variants = variants
    local d_stage, applied = directive.stage_directive(base, { stage = 2, limited_adaptive = false })
    check(applied == true, "stage_directive applied flag")
    eq(d_stage.target_mode, "adds_first", "stage_directive override target")
    eq(d_stage.force_safe, true, "stage_directive override force_safe")
    eq(base.target_mode, "auto", "stage_directive must not mutate base")
    local d_lim, applied2 = directive.stage_directive(base, { stage = 1, limited_adaptive = true })
    check(applied2 == false, "stage_directive no override")
    eq(d_lim.force_safe, true, "stage_directive limited forces safe")
    eq(d_lim.prefer_arts_charge, true, "stage_directive limited forces charge")
    eq(d_lim.focus_danger_np, true, "stage_directive limited forces danger")
    local d_wave, _ = directive.stage_directive(base, { stage = 3, wave_patch = { hold_np_turns = 5 }, wave_patch_stage = 3 })
    eq(d_wave.hold_np_turns, 5, "stage_directive wave patch same stage")
    local d_wave2, _ = directive.stage_directive(base, { stage = 3, wave_patch = { hold_np_turns = 5 }, wave_patch_stage = 2 })
    eq(d_wave2.hold_np_turns, 0, "stage_directive wave patch other stage")

    -- validate_rule 负样本
    local okr = directive.validate_rule(directive.normalize({ id = "a:b", keys = { "k" }, variants = { { min_enemies = 2, target_mode = "adds_first", force_safe = nil } }, stage_overrides = { { stage = 2, target_mode = json.null, force_safe = false } } }, "general"))
    check(okr ~= nil, "validate_rule valid sample")
    local bad = directive.validate_rule(directive.normalize({ id = "", keys = { "k" } }, "general"))
    eq(bad, nil, "validate_rule empty id rejected")
    local bad2 = directive.validate_rule({ id = "a", keys = { "k" }, unknown_field = 1 })
    eq(bad2, nil, "validate_rule unknown field rejected")
    local bad3 = directive.validate_rule({ id = "a", keys = { "k" }, target_mode = "nope" })
    eq(bad3, nil, "validate_rule bad target_mode rejected")
    local bad4 = directive.validate_rule({ id = "a", keys = { "k" }, variants = { { min_enemies = 9 } } })
    eq(bad4, nil, "validate_rule bad variant rejected")
    local bad5 = directive.validate_rule({ id = "a", keys = { "k" }, stage_overrides = { { target_mode = "auto" } } })
    eq(bad5, nil, "validate_rule stage override missing stage rejected")
end

-- ------------------------------------------------------------ strategy
local function test_strategy()
    eq(strategy.count(), 176, "strategy count 176")
    local errs = strategy.validate()
    eq(#errs, 0, "strategy validate errors: " .. table.concat(errs, "; "))

    -- 简单匹配（最长 key 命中）
    local p1, e1 = strategy.match("沙盘魔女", "")
    check(p1 ~= nil and e1 == nil, "match advanced 沙盘魔女: " .. tostring(e1))
    if p1 then
        eq(p1.id, "advanced:沙盘魔女", "match advanced id")
        eq(p1.rule.target_mode, "adds_first", "match advanced rule target_mode")
        eq(p1.rule.category, "advanced", "match advanced category")
        eq(p1.hooks.on_turn, false, "match advanced hooks flags")
    end

    -- secondary 优先（pass 1）
    local p2 = strategy.match("与标题无关", "终章_序")
    check(p2 ~= nil, "match secondary pass")
    if p2 then eq(p2.id, "grand_duel:lib_caster", "match secondary id") end

    -- primary 匹配 + 最长 key
    local p3 = strategy.match("冠位戴冠战-saber", "")
    check(p3 ~= nil, "match primary grand duel saber")
    if p3 then
        eq(p3.id, "grand_duel:saber", "match primary id")
        eq(p3.hooks.on_battle_start, true, "match grand hooks battle start")
        eq(p3.hooks.on_turn, true, "match grand hooks turn")
    end

    local p4, e4 = strategy.match("不存在的关卡名xyz", "")
    check(p4 == nil and e4 == nil, "match unknown returns nil")

    -- find_by_id
    local s = strategy.find_by_id("general:fast_fuyuki_xa")
    check(s ~= nil and s.category == "general", "find_by_id fast_fuyuki_xa")
    eq(strategy.find_by_id("no:such"), nil, "find_by_id missing")

    -- fast_quests hook：低血确认 / 高血回退
    local patch, herr = strategy.invoke_hook(s, "onWaveStart", { turn = 1, enemies = { { hp = 800, alive = true } } })
    check(patch ~= nil and herr == nil, "fast hook low hp: " .. tostring(herr))
    if patch then
        eq(patch.target_mode, "auto", "fast low hp target_mode")
        eq(patch.force_safe, false, "fast low hp force_safe")
        eq(patch.avoid_buff_skills, true, "fast low hp avoid_buff")
        eq(patch.disable_master_skills, true, "fast low hp disable_master")
        eq(patch.hold_np_turns, 3, "fast low hp hold_np_turns")
    end
    local patch_hi = strategy.invoke_hook(s, "onWaveStart", { turn = 1, enemies = { { hp = 50000, alive = true } } })
    check(patch_hi ~= nil, "fast hook high hp patch")
    if patch_hi then
        eq(patch_hi.disable_master_skills, false, "fast high hp disable_master false")
        eq(patch_hi.avoid_buff_skills, false, "fast high hp avoid_buff false")
        eq(patch_hi.hold_np_turns, 0, "fast high hp hold_np_turns 0")
        eq(patch_hi.target_mode, nil, "fast high hp target_mode not set")
    end
    local s_low = strategy.find_by_id("general:fast_orleans_low_ap")
    local pl = strategy.invoke_hook(s_low, "onWaveStart", { enemies = { { hp = 5000 }, { hp = 8000 } } })
    eq(pl ~= nil and pl.avoid_buff_skills, true, "low ap <=10000 avoid buff")
    eq(pl.hold_np_turns, nil, "low ap no hold_np_turns key")
    eq(strategy.invoke_hook(s_low, "onTurn", { turn = 1 }), nil, "low ap no onTurn hook returns error")
    local _, nohook_err = strategy.invoke_hook(s_low, "onTurn", { turn = 1 })
    check(nohook_err ~= nil, "missing hook reports err")

    -- grand_duel hook：tempo 解析 + 回合分支
    local gs = strategy.find_by_id("grand_duel:saber")
    local key = gs.keys[1]
    local bs = strategy.invoke_hook(gs, "onBattleStart", { title = key .. "-speed" })
    check(bs ~= nil, "grand onBattleStart patch")
    if bs then
        eq(bs.target_mode, "focus_boss_first", "grand speed t1 target_mode")
        eq(bs.force_safe, false, "grand speed t1 force_safe")
        eq(bs.sync_buff_with_np, true, "grand speed t1 sync_buff")
        eq(bs.hold_np_turns, 0, "grand speed t1 hold 0")
    end
    local bt2 = strategy.invoke_hook(gs, "onTurn", { turn = 2, enemies = { { hp = 100000, alive = true } } })
    check(bt2 ~= nil, "grand onTurn turn2")
    if bt2 then
        eq(bt2.force_safe, false, "grand speed t2 force_safe false")
        eq(bt2.sync_buff_with_np, false, "grand speed skip finish np")
        eq(bt2.hold_np_turns, 2, "grand speed skip finish hold=turn")
    end
    local gs2 = strategy.find_by_id("grand_duel:lib_saber")
    local bs2 = strategy.invoke_hook(gs2, "onBattleStart", { title = gs2.keys[1] })
    if bs2 then
        eq(bs2.target_mode, "focus_boss_first", "grand safe default target_mode")
        eq(bs2.force_safe, true, "grand safe default force_safe")
        eq(bs2.prefer_arts_charge, true, "grand safe prefer_arts_charge")
        eq(bs2.focus_danger_np, true, "grand safe focus_danger")
        eq(bs2.sync_buff_with_np, true, "grand safe t1 sync_buff")
    else
        report("grand lib_saber onBattleStart nil")
    end
    local gc = strategy.find_by_id("grand_duel:caster")
    local bc = strategy.invoke_hook(gc, "onBattleStart", { title = gc.keys[1] .. "-speed" })
    check(bc ~= nil, "grand caster aoe patch")
    if bc then
        eq(bc.target_mode, "multi_class_sweep", "grand caster aoe target_mode")
        eq(bc.force_safe, true, "grand caster aoe force_safe")
        eq(bc.sync_buff_with_np, true, "grand caster aoe sync_buff")
        eq(bc.hold_np_turns, 0, "grand caster aoe hold 0")
    end

    -- advanced hook
    local adv = strategy.find_by_id("advanced:神秘干眼")
    eq(strategy.invoke_hook(adv, "onTurn", { turn = 2 }).hold_np_turns, 255, "mystic dry eye turn2 rain")
    eq(strategy.invoke_hook(adv, "onTurn", { turn = 3 }).hold_np_turns, 255, "mystic dry eye turn3 rain")
    eq(strategy.invoke_hook(adv, "onTurn", { turn = 4 }).hold_np_turns, 0, "mystic dry eye turn4 clear")
    eq(strategy.invoke_hook(adv, "onTurn", { turn = 7 }).hold_np_turns, 255, "mystic dry eye turn7 rain")
    local sh = strategy.find_by_id("advanced:斯卡哈队长的特别指导")
    local sp = strategy.invoke_hook(sh, "onTurn", { turn = 1 })
    eq(sp.card_combo, "111", "shakha turn1 combo")
    eq(sp.hold_np_turns, 3, "shakha turn1 hold")
    eq(strategy.invoke_hook(sh, "onTurn", { turn = 4 }).card_combo, "", "shakha turn4 empty combo")
    eq(strategy.invoke_hook(sh, "onTurn", { turn = 6 }).hold_np_turns, nil, "shakha turn6 hold unset")
    local pp = strategy.find_by_id("advanced:机关人偶阵型")
    list_eq(strategy.invoke_hook(pp, "onTurn", { turn = 3 }).name_priority, { "装置人偶" }, "puppet turn3 priority")
    list_eq(strategy.invoke_hook(pp, "onTurn", { turn = 2 }).name_priority, { "演奏人偶", "装置人偶" }, "puppet turn2 priority")
    list_eq(strategy.invoke_hook(pp, "onTurn", { turn = 5 }).name_priority, { "报时人偶" }, "puppet turn5 priority")

    -- apply_hook 合并
    local d = directive.directive_for(p1.rule, false)
    local changed, patch2, aerr = strategy.apply_hook(d, p1.strategy, "onTurn", { turn = 1 })
    -- 沙盘魔女无 hook → hook not defined err
    check(changed == false and aerr ~= nil, "apply_hook missing hook error")

    local dg = directive.directive_for(p3.rule, false)
    local ch2 = strategy.apply_hook(dg, p3.strategy, "onTurn", { turn = 2, enemies = { { hp = 100000 } } })
    eq(ch2, true, "apply_hook grand changes directive")
    eq(dg.hold_np_turns, 2, "apply_hook grand hold merged")
end

local M = {}

function M.run()
    test_json()
    test_cards()
    test_planner()
    test_belief()
    test_directive()
    test_strategy()
    return fails
end

return M
