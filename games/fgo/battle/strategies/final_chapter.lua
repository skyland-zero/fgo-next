-- 终章主线专属战斗 hook（静态规则见 general_rules.lua）。
-- 总原则：
--   * 普通关卡主 DPS 一律借好友助战（support_main_dps：充能/增伤/保护优先助战位）；
--   * 默认禁止通用换人（避免把自持充能拐换下场；固定 NPC/禁助战例外按关卡覆盖）；
--   * 详细机制在该关卡 hook 内按回合动态下发，失败时保持原指令（fail-closed）。

local M = {}

local function base_patch()
    return {
        force_safe = true,
        no_wave_hold = true,
        allow_support_np = true,
        sync_buff_with_np = true,
        prefer_same_color_chain = true,
        focus_danger_np = true,
        protect_support = true,
        support_main_dps = true,
        disable_order_change = true,
    }
end

local function with(base, extra)
    local out = {}
    for k, v in pairs(base) do out[k] = v end
    if type(extra) == "table" then
        for k, v in pairs(extra) do out[k] = v end
    end
    return out
end

local function alive_enemy_count(state)
    if type(state) ~= "table" or type(state.enemies) ~= "table" then return -1 end
    local n = 0
    for i = 1, #state.enemies do
        local e = state.enemies[i]
        if type(e) == "table" and e.alive ~= false and (e.hp == nil or e.hp > 0) then
            n = n + 1
        end
    end
    return n
end

-- 2-1 X-E：仅玛修固定单人，无充能槽；保留玛修血线，宝具连发即可。
M["final_chapter:2_1_xe"] = {
    onBattleStart = function(_)
        return {
            target_mode = "adds_first",
            force_safe = true,
            prefer_arts_charge = false,
            no_wave_hold = true,
            allow_support_np = true,
            sync_buff_with_np = false,
            prefer_same_color_chain = true,
            focus_danger_np = false,
            protect_shielder = true,
            support_main_dps = false,
            protect_support = false,
            disable_order_change = true,
        }
    end,
}

-- 2-2 X-D：Rider 狂猎 3 血条 + 高额次数减伤；借杀阶单体主 DPS，C呆/玛修保命。
-- 减伤按被击次数消耗（5/3/1 次），多段宝具/连续攻击快速磨层；
-- 攻击时会解除我方最新攻击强化 -> sync_buff_with_np=true 把增益集中在宝具同回合。
M["final_chapter:2_2_xd"] = {
    onBattleStart = function(_)
        return with(base_patch(), {
            target_mode = "rush_break",
            prefer_arts_charge = true,
            protect_support = true,
            disable_order_change = true,
            support_main_dps = true,
            enemy_bars_total = 3,
        })
    end,
    tactical_rules = {
        {
            name = "xd_np_defense",
            when = { enemy_np_full = true },
            skill_priorities = { anti_purge = 1, invincible = 2, survive = 3, taunt = 5, enemy_charge_down = 4 },
        },
    },
}

-- 2-3 X-C：固定 NPC 库·丘林 + Assassin 敌群；无好友助战槽，主 DPS 为自持术阶光炮。
-- 禁用 support_main_dps（NPC 位不是好友主 DPS）；AOE 清 3 敌 + break1 召唤土蜘蛛。
M["final_chapter:2_3_xc"] = {
    onBattleStart = function(_)
        return {
            target_mode = "multi_class_sweep",
            force_safe = true,
            prefer_arts_charge = false,
            no_wave_hold = true,
            allow_support_np = true,
            sync_buff_with_np = true,
            prefer_same_color_chain = true,
            focus_danger_np = true,
            avoid_aoe_when_adds = false,
            protect_support = false,
            protect_shielder = false,
            support_main_dps = false,
            disable_order_change = true,
            stagger_aoe_np = false,
        }
    end,
}

-- 2-4 X-A：大流士 3 血条 + 30 不死队循环补位；借狂/仇阶 AOE 光炮越小怪压 Boss。
-- 光炮错峰释放（每回合最多 1 个攻击光炮），既持续清场又避免过快耗尽 30 只不死队
-- 触发第三血条「全不死队阵亡 -> 大流士回满血+充能+5」；break1 无敌(2次)用连续攻击消耗。
M["final_chapter:2_4_xa"] = {
    onBattleStart = function(_)
        return with(base_patch(), {
            target_mode = "rush_break",
            prefer_arts_charge = false,
            avoid_aoe_when_adds = false,
            stagger_aoe_np = true,
            protect_support = true,
            disable_order_change = true,
            support_main_dps = true,
            enemy_bars_total = 3,
        })
    end,
    onTurn = function(state)
        local alive = alive_enemy_count(state)
        if alive == 1 then
            return { target_mode = "focus_boss_first", avoid_aoe_when_adds = false, stagger_aoe_np = false }
        end
        return { target_mode = "rush_break", avoid_aoe_when_adds = false, stagger_aoe_np = true }
    end,
}

-- 2-5 X-B：卫宫〔Alter〕奇数回合满充能宝具 3 连（无敌贯通+无视毅力），
-- 偶数回合 0 行动 + 60% 特殊耐性 + 选卡后防御+50%(3次)/减伤500(3次) 护盾。
-- 策略：奇数回合宝具爆发；偶数回合留 NP（hold_np_turns=255）并出 3 张普卡消耗护盾层，
-- 同时用充能/防御技能准备下一奇数回合；sync_buff_with_np 跳过留 NP 回合的 1T 增伤。
M["final_chapter:2_5_xb"] = {
    onBattleStart = function(_)
        return with(base_patch(), {
            target_mode = "rush_break",
            prefer_arts_charge = false,
            hold_np_turns = 0,
            protect_support = true,
            disable_order_change = true,
            support_main_dps = true,
            enemy_bars_total = 2,
        })
    end,
    tactical_rules = {
        {
            name = "xb_even_turn_shield",
            when = { turn_mod = { 2, 0 } },
            patch = { hold_np_turns = 255, prefer_arts_charge = true, sync_buff_with_np = true, force_safe = true },
            hold_tags = { "short_1t" },
        },
        {
            name = "xb_odd_turn_burst",
            when = { turn_mod = { 2, 1 } },
            patch = { hold_np_turns = 0, prefer_arts_charge = false, sync_buff_with_np = true, force_safe = true },
            skill_priorities = { anti_purge = 1, invincible = 2, survive = 4 },
        },
    },
    onTurn = function(state)
        local turn = (type(state) == "table" and tonumber(state.turn)) or 0
        if turn > 0 and turn % 2 == 0 then
            -- 偶数回合：留 NP 给下一奇数回合；用普卡消耗投影魔术护盾层数，Arts 卡回充。
            return {
                hold_np_turns = 255,
                prefer_arts_charge = true,
                sync_buff_with_np = true,
                force_safe = true,
            }
        end
        return {
            hold_np_turns = 0,
            prefer_arts_charge = false,
            sync_buff_with_np = true,
            force_safe = true,
        }
    end,
}

-- 2-6 X-G：每回合 5 种子 + 目标集中 + 死亡按剩余 HP 自爆；AOE 光炮清种子压 Boss。
-- 满 NP 时禁止用消耗 NP 的增益技（skills.lua 通用保护）；禁止换人换下充能拐；
-- 光炮错峰释放，保证连续回合都有清场宝具；C呆宝具/对肃正防御挡自爆。
M["final_chapter:2_6_xg"] = {
    onBattleStart = function(_)
        return with(base_patch(), {
            target_mode = "multi_class_sweep",
            prefer_arts_charge = false,
            avoid_aoe_when_adds = false,
            protect_support = true,
            disable_order_change = true,
            stagger_aoe_np = true,
            support_main_dps = true,
            enemy_bars_total = 2,
        })
    end,
}

-- 2-7 变动坐标点0号（Saber 人理的守护者）：玛修必须首发且阵亡即败；
-- 单回合使用 3/6/9 次技能会触发「卑王铁锤」给 Boss 充能+2/宝威+30%/特耐+25%，
-- 因此强制 max_skills_per_turn=2（含御主技能，belief 统一计数）；
-- 借弓阶单体主 DPS 输出，protect_shielder 优先治疗/防御玛修。
-- 2-8 言峰绮礼同名节点由 general_rules 里的 variant（max_enemy_hp<=600000）切换。
M["final_chapter:2_7_abyss_saber"] = {
    onBattleStart = function(_)
        return with(base_patch(), {
            target_mode = "focus_boss_first",
            prefer_arts_charge = false,
            protect_shielder = true,
            protect_support = true,
            disable_order_change = true,
            support_main_dps = true,
            max_skills_per_turn = 2,
            hold_np_turns = 0,
            enemy_bars_total = 1,
        })
    end,
    tactical_rules = {
        {
            name = "2_7_danger_defense",
            when = { enemy_np_full = true },
            skill_priorities = { anti_purge = 1, invincible = 2, survive = 3, taunt = 4 },
        },
        {
            name = "2_7_mash_low_hp",
            when = { party_low_hp = 5500 },
            skill_priorities = { heal = 2, survive = 3, invincible = 1 },
        },
    },
}

-- 2-8 同名「变动坐标点0号」备用入口（正常由 2-7 variant 命中言峰绮礼）。
-- AlterEgo 言峰绮礼 3 血条 + break 毅力/概率毅力；借狂/ Pretender 主 DPS 多段宝具破毅力，
-- 3 倍数回合黑泥+诅咒靠 C呆/弱解与 force_safe 血线管理；关闭 2-7 的 2 技能上限。
M["final_chapter:2_8_abyss_kirei"] = {
    onBattleStart = function(_)
        return with(base_patch(), {
            target_mode = "focus_boss_first",
            force_safe = true,
            prefer_arts_charge = true,
            no_wave_hold = true,
            allow_support_np = true,
            sync_buff_with_np = true,
            prefer_same_color_chain = true,
            focus_danger_np = true,
            protect_support = true,
            protect_shielder = false,
            disable_order_change = true,
            support_main_dps = true,
            max_skills_per_turn = 0,
            hold_np_turns = 0,
            enemy_bars_total = 3,
            focus_immortal_for_guts = true,
            detect_immortal_boss = true,
            buff_remove_on_boss = true,
            prefer_stripper = true,
            no_easy_kill_skip = true,
        })
    end,
    tactical_rules = {
        {
            name = "2_8_mud_rain_cleanse",
            when = { turn_mod = { 3, 0 } },
            skill_priorities = { cleanse = 4, heal = 5, anti_purge = 2, survive = 3 },
        },
        {
            name = "2_8_break_strip_guts",
            when = { just_broke = true },
            patch = { buff_remove_on_boss = true, prefer_stripper = true },
            skill_priorities = { guts_remove = 1, enemy_buff_remove = 2, cleanse = 6 },
        },
        {
            name = "2_8_suspected_guts_strip",
            when = { suspected_guts = true },
            patch = { buff_remove_on_boss = true, prefer_stripper = true },
            skill_priorities = { guts_remove = 1, enemy_buff_remove = 2, hits_up = 4 },
        },
        {
            name = "2_8_np_defense",
            when = { enemy_np_full = true },
            skill_priorities = { anti_purge = 1, invincible = 2, survive = 3 },
        },
    },
}

-- 5-2 主系统：禁助战；玛修+所罗门必须首发、最多 4 骑。
-- 记忆召回会因我方 NP≥10% / 暴击星≥10 吞 NP/清星，但给 Boss 对宝具/暴击耐性 -100%（2T）；
-- break1 后 30 次无敌 + 强化解除耐性 80%：用高充能多段宝具/暴击窗口处理。
-- 禁通用换人（不能换下固定玛修/所罗门），prefer_arts_charge 帮助被吸 NP 后快速回充。
M["final_chapter:5_2_mainsystem"] = {
    onBattleStart = function(_)
        return with(base_patch(), {
            target_mode = "focus_boss_first",
            force_safe = true,
            prefer_arts_charge = true,
            no_wave_hold = true,
            allow_support_np = true,
            sync_buff_with_np = true,
            prefer_same_color_chain = true,
            focus_danger_np = true,
            protect_support = false,
            protect_shielder = true,
            support_main_dps = false,
            disable_order_change = true,
            focus_immortal_for_guts = true,
            detect_immortal_boss = true,
            no_easy_kill_skip = true,
            enemy_bars_total = 2,
            avoid_aoe_when_adds = false,
            max_skills_per_turn = 0,
            hold_np_turns = 0,
        })
    end,
    tactical_rules = {
        {
            name = "5_2_bar2_invincible_pierce",
            when = { bar_min = 2 },
            skill_priorities = { pierce_invincible = 2, anti_purge = 1, np_charge = 5 },
        },
        {
            name = "5_2_np_defense",
            when = { enemy_np_full = true },
            skill_priorities = { anti_purge = 1, invincible = 2, survive = 3 },
        },
    },
}

-- 5-3 马里斯：禁玛修/禁助战、可 1 骑冠位、COST 无上限。
-- 已多源确认胜负条件：Boss 死亡时或第 8 回合以后行动开始前触发《虚空存之以神》剧情演出并直接胜利通关（不是失败）。
-- 默认通用策略：stall_survive + force_safe=true 稳健存活 8 回合，严禁消耗续关资源（no_revive=true）。
M["final_chapter:5_3_maris"] = {
    onBattleStart = function(_)
        return {
            target_mode = "stall_survive",
            force_safe = true,
            prefer_arts_charge = true,
            no_wave_hold = true,
            allow_support_np = true,
            sync_buff_with_np = true,
            prefer_same_color_chain = true,
            focus_danger_np = true,
            protect_support = false,
            protect_shielder = false,
            support_main_dps = false,
            disable_order_change = true,
            focus_immortal_for_guts = false,
            detect_immortal_boss = false,
            no_easy_kill_skip = true,
            no_revive = true,
            enemy_bars_total = 1,
            avoid_aoe_when_adds = false,
            max_skills_per_turn = 0,
            hold_np_turns = 0,
        }
    end,
    tactical_rules = {
        {
            name = "5_3_np_survive",
            when = { enemy_np_imminent = true },
            skill_priorities = { anti_purge = 1, invincible = 2, guts = 3, survive = 4, heal = 6, np_charge = 7 },
        },
        {
            name = "5_3_low_hp_heal",
            when = { party_low_hp = 8000 },
            skill_priorities = { heal = 2, anti_purge = 1, invincible = 3, guts = 4 },
        },
    },
    onTurn = function(_)
        return {
            target_mode = "stall_survive",
            force_safe = true,
            prefer_arts_charge = true,
            allow_support_np = true,
            no_revive = true,
            no_easy_kill_skip = true,
            hold_np_turns = 0,
        }
    end,
}

-- 7-2 马里斯 7 形态：禁助战、6 骑冠位、COST 无上限；7 阶段（前 4 每阶段 2,000,000，
-- 第 5~7 阶段双槽 1,000,000+2,000,000），每阶段切换职阶相性/宝具/场地效果。
-- 每回合充能+2、固定高额伤害减免、Buster 完全对肃正贯通；
-- 万象解析 EX 会复制我方本回合最后使用的可复制增益技能：
-- 使用 boss_copies_last_buff（无安全收尾技能时跳过可复制技能，有安全技能时安全技能留最后）。
M["final_chapter:7_2_maris_seven"] = {
    onBattleStart = function(_)
        return with(base_patch(), {
            target_mode = "rush_break",
            force_safe = true,
            prefer_arts_charge = true,
            no_wave_hold = true,
            allow_support_np = true,
            sync_buff_with_np = true,
            prefer_same_color_chain = true,
            focus_danger_np = true,
            protect_support = false,
            protect_shielder = false,
            support_main_dps = false,
            disable_order_change = false,
            boss_copies_last_buff = true,
            focus_immortal_for_guts = true,
            detect_immortal_boss = true,
            no_easy_kill_skip = true,
            boss_charge_per_turn = 2,
            enemy_bars_total = 10,
            avoid_aoe_when_adds = false,
            max_skills_per_turn = 0,
            hold_np_turns = 0,
        })
    end,
    tactical_rules = {
        {
            name = "7_2_np_imminent_guard",
            when = { enemy_np_imminent = true },
            skill_priorities = { anti_purge = 1, invincible = 2, survive = 3, cleanse = 6, heal = 5 },
        },
    },
    onTurn = function(_)
        return {
            boss_copies_last_buff = true,
            boss_charge_per_turn = 2,
            no_easy_kill_skip = true,
            hold_np_turns = 0,
        }
    end,
}

return M
