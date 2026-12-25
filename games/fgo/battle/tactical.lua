-- 声明式战术规则引擎（纯 Lua，零设备/宿主依赖，可离线单测）。
-- 支持按回合、血条、Break、疑似毅力、敌方宝具满槽/即将满槽、我方低血量、
-- 当回合剩余技能次数等条件动态输出指令 patch 与技能优先级覆盖。

local M = {}

-- 技能 tags 位（与 games/fgo/core/battlemeta.zig SkillBits 0..26 完全对齐）。
M.SB = {
    atk_up = 1,                 -- 1 << 0
    card_up = 2,                -- 1 << 1
    np_dmg = 4,                 -- 1 << 2
    crit_up = 8,                -- 1 << 3
    np_charge = 16,             -- 1 << 4
    np_gain = 32,               -- 1 << 5
    star = 64,                  -- 1 << 6
    survive = 128,              -- 1 << 7
    heal = 256,                 -- 1 << 8
    control = 512,              -- 1 << 9
    team_ally = 1024,           -- 1 << 10
    short_1t = 2048,            -- 1 << 11
    pierce_invincible = 4096,   -- 1 << 12
    ignore_defence = 8192,      -- 1 << 13
    cleanse = 16384,            -- 1 << 14
    enemy_charge_down = 32768,  -- 1 << 15
    debuff = 65536,             -- 1 << 16
    sure_hit = 131072,          -- 1 << 17
    enemy_buff_remove = 262144, -- 1 << 18
    guts = 524288,              -- 1 << 19
    anti_purge = 1048576,       -- 1 << 20
    taunt = 2097152,            -- 1 << 21
    special_mod = 4194304,      -- 1 << 22
    dmg_plus = 8388608,         -- 1 << 23
    hits_up = 16777216,         -- 1 << 24
    guts_remove = 33554432,     -- 1 << 25
    invincible = 67108864,      -- 1 << 26
}

local SB = M.SB

-- 通用进攻增益位（兼容旧 SB_OFFENSE = 15）。
M.SB_OFFENSE = SB.atk_up + SB.card_up + SB.np_dmg + SB.crit_up

-- 7-2「万象解析 EX」可复制状态：攻击/特攻/特殊威力/伤害附加/宝威/暴击威力/Hits 数；
-- 不含单纯指令卡性能提升（card_up），避免把纯色卡拐误拦。
M.SB_COPYABLE_BUFF = SB.atk_up + SB.np_dmg + SB.crit_up + SB.special_mod + SB.dmg_plus + SB.hits_up

-- 敌方强化/毅力对策位（2-8 言峰绮礼机制：强化解除/毅力解除降低毅力触发概率）。
M.SB_STRIP = SB.enemy_buff_remove + SB.guts_remove

-- 关键防御生存位。
M.SB_DEFENSE = SB.anti_purge + SB.invincible + SB.survive + SB.guts + SB.taunt

local function is_enemy_alive(e)
    return type(e) == "table" and e.alive ~= false and (e.hp == nil or e.hp > 0)
end

local function matches_enemies(enemies, pred)
    if type(enemies) ~= "table" then return false end
    for i = 1, #enemies do
        local e = enemies[i]
        if is_enemy_alive(e) and pred(e) then return true end
    end
    return false
end

local function min_party_hp(party)
    if type(party) ~= "table" then return nil end
    local min_hp = nil
    for i = 1, #party do
        local p = party[i]
        if type(p) == "table" and p.alive ~= false and type(p.hp) == "number" and p.hp > 0 then
            if min_hp == nil or p.hp < min_hp then min_hp = p.hp end
        end
    end
    return min_hp
end

--- 判断单条战术规则的 when 条件是否命中。
function M.matches(when, state)
    if when == nil then return true end
    if type(when) ~= "table" or type(state) ~= "table" then return false end
    local turn = tonumber(state.turn) or 0
    if when.turn ~= nil and turn ~= when.turn then return false end
    if when.turn_min ~= nil and turn < when.turn_min then return false end
    if when.turn_max ~= nil and turn > when.turn_max then return false end
    if type(when.turn_mod) == "table" and #when.turn_mod == 2 then
        local m, rem = when.turn_mod[1], when.turn_mod[2]
        if type(m) ~= "number" or m <= 0 or turn <= 0 or (turn % m) ~= rem then
            return false
        end
    end
    if when.stage ~= nil and (tonumber(state.stage) or 0) ~= when.stage then return false end
    if when.stage_turn ~= nil and (tonumber(state.stage_turn) or 0) ~= when.stage_turn then return false end
    if when.enemy_phase ~= nil and (tonumber(state.enemy_phase) or 0) ~= when.enemy_phase then return false end

    local enemies = state.enemies
    if when.bar ~= nil then
        local ok = matches_enemies(enemies, function(e) return (tonumber(e.bar) or 1) == when.bar end)
        if not ok then return false end
    end
    if when.bar_min ~= nil then
        local ok = matches_enemies(enemies, function(e) return (tonumber(e.bar) or 1) >= when.bar_min end)
        if not ok then return false end
    end
    if when.bar_max ~= nil then
        local ok = matches_enemies(enemies, function(e) return (tonumber(e.bar) or 1) <= when.bar_max end)
        if not ok then return false end
    end
    if when.alive_eq ~= nil or when.alive_min ~= nil or when.alive_max ~= nil then
        local alive = 0
        if type(enemies) == "table" then
            for i = 1, #enemies do
                if is_enemy_alive(enemies[i]) then alive = alive + 1 end
            end
        end
        if when.alive_eq ~= nil and alive ~= when.alive_eq then return false end
        if when.alive_min ~= nil and alive < when.alive_min then return false end
        if when.alive_max ~= nil and alive > when.alive_max then return false end
    end
    if when.just_broke ~= nil then
        local hit = matches_enemies(enemies, function(e) return e.just_broke == true end)
        if hit ~= when.just_broke then return false end
    end
    if when.suspected_guts ~= nil then
        local hit = matches_enemies(enemies, function(e) return e.suspected_guts == true end)
        if hit ~= when.suspected_guts then return false end
    end
    if when.enemy_np_full ~= nil then
        local hit = state.enemy_np_full == true or matches_enemies(enemies, function(e) return e.np_full == true end)
        if hit ~= when.enemy_np_full then return false end
    end
    if when.enemy_np_imminent ~= nil then
        local hit = state.enemy_np_imminent == true or matches_enemies(enemies, function(e) return e.np_next_full == true end)
        if hit ~= when.enemy_np_imminent then return false end
    end
    if when.party_low_hp ~= nil then
        local mh = min_party_hp(state.party)
        if mh == nil or mh >= when.party_low_hp then return false end
    end
    if when.casts_remaining_max ~= nil then
        local cap = tonumber(state.skill_cap) or 0
        if cap <= 0 then return false end
        local rem = cap - (tonumber(state.casts_this_turn) or 0)
        if rem > when.casts_remaining_max then return false end
    end
    if when.predicate ~= nil then
        if type(when.predicate) ~= "function" then return false end
        local ok, res = pcall(when.predicate, state)
        if not ok or not res then return false end
    end
    return true
end

local function resolve_bit(name_or_bit)
    if type(name_or_bit) == "number" then return name_or_bit end
    if type(name_or_bit) == "string" then return SB[name_or_bit] end
    return nil
end

--- 评估一组战术规则并合并本回合结果。
--- 返回 { matched = {...}, directive_patch = {}, skill_boosts = { [bit] = prio }, hold_mask = 0, skip_copyable_buff = bool }
function M.eval_rules(rules, state)
    local out = {
        matched = {},
        directive_patch = {},
        skill_boosts = {},
        hold_mask = 0,
        skip_copyable_buff = false,
    }
    if type(rules) ~= "table" then return out end
    for i = 1, #rules do
        local r = rules[i]
        if type(r) == "table" and M.matches(r.when, state) then
            out.matched[#out.matched + 1] = r.name or ("rule#" .. tostring(i))
            if type(r.patch) == "table" then
                for k, v in pairs(r.patch) do
                    out.directive_patch[k] = v
                end
            end
            if type(r.skill_priorities) == "table" then
                for k, prio in pairs(r.skill_priorities) do
                    local b = resolve_bit(k)
                    if b and type(prio) == "number" then
                        local prev = out.skill_boosts[b]
                        if prev == nil or prio < prev then
                            out.skill_boosts[b] = prio
                        end
                    end
                end
            end
            if type(r.hold_tags) == "table" then
                for j = 1, #r.hold_tags do
                    local b = resolve_bit(r.hold_tags[j])
                    if b then out.hold_mask = bit.bor(out.hold_mask, b) end
                end
            end
            if r.skip_copyable_buff ~= nil then
                out.skip_copyable_buff = r.skip_copyable_buff == true
            end
        end
    end
    return out
end

--- 查询某技能 tags 在本回合战术计划下的最佳优先级覆盖（越小越优先）。
function M.skill_prio_for_tags(plan, tags)
    if type(plan) ~= "table" or type(plan.skill_boosts) ~= "table" then return nil end
    local t = tonumber(tags) or 0
    if t == 0 then return nil end
    local best = nil
    for b, prio in pairs(plan.skill_boosts) do
        if bit.band(t, b) ~= 0 then
            if best == nil or prio < best then best = prio end
        end
    end
    return best
end

function M.should_hold_tags(plan, tags)
    if type(plan) ~= "table" or (plan.hold_mask or 0) == 0 then return false end
    return bit.band(tonumber(tags) or 0, plan.hold_mask) ~= 0
end

--- 判断技能是否属于「万象解析 EX」可复制的增益。
function M.is_copyable_buff(tags)
    return bit.band(tonumber(tags) or 0, M.SB_COPYABLE_BUFF) ~= 0
end

--- 7-2 马里斯 7 形态各阶段职阶相性表（1..7）。
--- boss_adv_vs: Boss 攻击优势职阶（玩家应避开）
--- boss_weak_vs: Boss 防御劣势职阶（玩家应优先进攻，受击 3 倍）
M.MARIS_SEVEN_PHASES = {
    [1] = { name = "俄罗斯", boss_adv_vs = { [11] = true }, boss_weak_vs = { [7] = true, [9] = true } },
    [2] = { name = "北欧", boss_adv_vs = { [2] = true, [7] = true, [13] = true }, boss_weak_vs = { [1] = true, [10] = true } },
    [3] = { name = "中国", boss_adv_vs = { [5] = true, [9] = true }, boss_weak_vs = { [6] = true, [8] = true } },
    [4] = { name = "印度", boss_adv_vs = { [1] = true, [8] = true }, boss_weak_vs = { [3] = true, [11] = true } },
    [5] = { name = "大西洋/希腊", boss_adv_vs = { [3] = true, [6] = true }, boss_weak_vs = { [2] = true, [4] = true } },
    [6] = { name = "不列颠", boss_adv_vs = { [4] = true, [12] = true }, boss_weak_vs = { [5] = true, [13] = true } },
    [7] = { name = "南美", boss_adv_vs = { [10] = true }, boss_weak_vs = { [12] = true, [14] = true } },
}

--- 按 7-2 阶段计算进攻职阶对马里斯的克制倍率（0=未知阶段返回 nil）。
function M.maris_seven_advantage(phase, atk_cls)
    local p = M.MARIS_SEVEN_PHASES[phase]
    if not p then return nil end
    if p.boss_weak_vs[atk_cls] then return 3.0 end
    if p.boss_adv_vs[atk_cls] then return 0.5 end
    return 1.0
end

--- 按从者 id 修正特殊职阶(14=Beast/UnBeast)的进攻克制倍率；非特殊职阶返回 nil。
function M.special_servant_advantage(atk_id, def_cls)
    if def_cls < 0 then return 1.0 end
    if atk_id == 377 then
        -- 所多玛之兽／德拉科 (Beast)：对七骑士 1.5x、狂 2.0x、Extra 1.0x
        if def_cls == 7 then return 2.0 end
        if def_cls >= 1 and def_cls <= 6 then return 1.5 end
        return 1.0
    end
    if atk_id == 444 then
        -- U-奥尔加玛丽 (UnBeast/Unknown)：对狂/仇/AE 2.0x、降临 1.5x、月癌 0.5x，其余 1.0x
        if def_cls == 7 or def_cls == 9 or def_cls == 10 then return 2.0 end
        if def_cls == 12 then return 1.5 end
        if def_cls == 11 then return 0.5 end
        return 1.0
    end
    return nil
end

return M
