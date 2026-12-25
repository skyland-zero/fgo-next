-- 终章结构化关卡规格 QuestSpec（纯 Lua，属于 shared 层，禁止 require battle）。
-- 供 formation / quest_prep / story_push / team_solver 共用：
--   * 精确消歧：2-7 vs 2-8（通关台账）、5-2 vs 5-3 vs 7-2（章节/排除词/优先级/台账）；
--   * 明确 5-3 胜负条件：survive_turns / 8 回合存活即通关（禁止续关资源）；
--   * 为多账号 TeamSolver 提供禁编/必编/职阶限制/能力需求/路线定义。

local M = {}

local CH2_CTX = { "起源特异点", "原初特异点", "终章", "第2节" }
local CH5_CTX = { "第5节", "空洞天球", "阿尼玛", "5/5", "3/5", "2/5" }
local CH7_CTX = { "第7节", "逆光", "人理诈称", "2/4" }

local function contains_any(text, list)
    if type(text) ~= "string" or text == "" or type(list) ~= "table" then return false end
    for i = 1, #list do
        local k = list[i]
        if type(k) == "string" and k ~= "" and string.find(text, k, 1, true) then
            return true
        end
    end
    return false
end

local function longest_match(text, list)
    if type(text) ~= "string" or text == "" or type(list) ~= "table" then return 0 end
    local best = 0
    for i = 1, #list do
        local k = list[i]
        if type(k) == "string" and #k > best and string.find(text, k, 1, true) then
            best = #k
        end
    end
    return best
end

M.SPECS = {
    {
        id = "final_chapter:prologue_caster",
        strategy_id = "grand_duel:lib_caster",
        name = "终章_序 / 冠位解放战 术",
        map_level = 0,
        priority = 10,
        keys = {
            "终章_序", "终章序",
            "冠位解放战[魔术师]", "冠位解放战[术]", "冠位解放战〔Caster〕", "冠位解放战 术",
            "冠位钻研战[魔术师]", "冠位钻研战[术]", "冠位钻研战〔Caster〕",
            "冠位戴冠战-caster", "冠位戴冠战-caster-lib", "冠位戴冠战:Caster", "编入魔术师",
        },
        win_mode = "normal",
        bars = 2,
        enemy_classes = { 13 }, -- Pretender 所罗门 + 护卫
        boss_charge_per_turn = 1,
        allowed_classes = { 5 }, -- 仅限 Caster
        max_party = 6,
        recommended_party_size = 6,
        no_support = false,
        force_npc = false,
        no_revive = false,
        formation_skip = false,
        default_route = "aoe_sweep_support",
        preferred_mystic_codes = { 210, 40 },
        routes = {
            {
                id = "aoe_sweep_support",
                label = "借满配术阶光炮越嘲讽 + 自持充能/保命拐",
                support_classes = { 5 },
                support_np_types = { 1 },
                preferred_support_ids = { 505300, 503000, 503500, 505500, 501200, 504900 },
                required_caps = { "np_charge", "cleanse", "guts" },
                role_slots = { "sub_dps", "charge_sup", "charge_sup", "sustain_sup", "sub_dps" },
            },
        },
    },
    {
        id = "final_chapter:2_1_xe",
        name = "第2节 1/8 X-E：玛修单挑空想树种子",
        map_level = 83,
        priority = 10,
        keys = { "未确认坐标X-E", "未确认坐标 X - E", "未确认坐标X - E", "未确认坐标 X-E", "未确认坐标Ｘ－Ｅ" },
        context_keys = CH2_CTX,
        win_mode = "normal",
        bars = 1,
        enemy_classes = { 12 }, -- 6 Foreigner 种子
        boss_charge_per_turn = 0,
        forced_servants = { 800100 },
        max_party = 1,
        recommended_party_size = 1,
        no_support = true,
        force_npc = false,
        no_revive = false,
        formation_skip = true,
        default_route = "mash_solo",
        routes = {
            { id = "mash_solo", label = "固定玛修单挑", role_slots = {} },
        },
    },
    {
        id = "final_chapter:2_2_xd",
        name = "第2节 2/8 X-D：Rider 狂猎",
        map_level = 89,
        priority = 10,
        keys = { "未确认坐标X-D", "未确认坐标 X - D", "未确认坐标X - D", "未确认坐标 X-D", "未确认坐标Ｘ－Ｄ" },
        context_keys = CH2_CTX,
        win_mode = "normal",
        bars = 3,
        enemy_classes = { 4 }, -- Rider
        boss_charge_per_turn = 1,
        forced_servants = { 800100 },
        max_party = 6,
        recommended_party_size = 6,
        no_support = false,
        force_npc = false,
        no_revive = false,
        formation_skip = false,
        default_route = "support_assassin_st",
        preferred_mystic_codes = { 210, 40 },
        routes = {
            {
                id = "support_assassin_st",
                label = "玛修首发 + 借杀阶单体主DPS破次数减伤",
                support_classes = { 6 },
                support_np_types = { 0 },
                preferred_support_ids = { 605100, 603700, 604200, 601700, 600900, 603300 },
                required_caps = { "np_charge", "survive", "hits_up" },
                role_slots = { "charge_sup", "charge_sup", "sustain_sup", "sub_dps" },
            },
        },
    },
    {
        id = "final_chapter:2_3_xc",
        name = "第2节 3/8 X-C：固定NPC库·丘林 + Assassin 敌群",
        map_level = 85,
        priority = 10,
        keys = { "未确认坐标X-C", "未确认坐标 X - C", "未确认坐标X - C", "未确认坐标 X-C", "未确认坐标Ｘ－Ｃ" },
        context_keys = CH2_CTX,
        win_mode = "normal",
        bars = 2,
        enemy_classes = { 6 }, -- Assassin 敌群
        boss_charge_per_turn = 1,
        max_party = 6,
        recommended_party_size = 6,
        no_support = false,
        force_npc = true,
        no_revive = false,
        formation_skip = false,
        default_route = "owned_caster_aoe",
        preferred_mystic_codes = { 210, 40 },
        routes = {
            {
                id = "owned_caster_aoe",
                label = "NPC库·丘林首发 + 自持术阶光炮清场",
                required_caps = { "cleanse", "np_charge", "survive" },
                role_slots = { "main_dps_aoe", "charge_sup", "sustain_sup", "sub_dps", "charge_sup" },
            },
        },
    },
    {
        id = "final_chapter:2_4_xa",
        name = "第2节 4/8 X-A：Lancer 大流士 + 不死队",
        map_level = 87,
        priority = 10,
        keys = { "未确认坐标X-A", "未确认坐标 X - A", "未确认坐标X - A", "未确认坐标 X-A", "未确认坐标Ｘ－Ａ" },
        context_keys = CH2_CTX,
        win_mode = "kill_boss_only",
        bars = 3,
        enemy_classes = { 3 }, -- Lancer 大流士 + 剑枪弓不死队
        boss_charge_per_turn = 1,
        max_party = 6,
        recommended_party_size = 6,
        no_support = false,
        force_npc = false,
        no_revive = false,
        formation_skip = false,
        default_route = "support_aoe_stagger",
        preferred_mystic_codes = { 210, 40 },
        routes = {
            {
                id = "support_aoe_stagger",
                label = "借狂/剑/仇光炮错峰清场压大流士",
                support_classes = { 7, 1, 9 },
                support_np_types = { 1 },
                required_caps = { "np_charge", "pierce_invincible", "survive" },
                role_slots = { "charge_sup", "charge_sup", "sustain_sup", "sub_dps", "charge_sup" },
            },
        },
    },
    {
        id = "final_chapter:2_5_xb",
        name = "第2节 5/8 X-B：Archer 卫宫〔Alter〕",
        map_level = 89,
        priority = 10,
        keys = { "未确认坐标X-B", "未确认坐标 X - B", "未确认坐标X - B", "未确认坐标 X-B", "未确认坐标Ｘ－Ｂ" },
        context_keys = CH2_CTX,
        win_mode = "normal",
        bars = 2,
        enemy_classes = { 2 }, -- Archer
        boss_charge_per_turn = 1,
        max_party = 6,
        recommended_party_size = 6,
        no_support = false,
        force_npc = false,
        no_revive = false,
        formation_skip = false,
        default_route = "support_lancer_odd_burst",
        preferred_mystic_codes = { 210, 40 },
        routes = {
            {
                id = "support_lancer_odd_burst",
                label = "借枪阶单体主DPS，奇数回合爆发/偶数回合攒NP拆盾",
                support_classes = { 3 },
                support_np_types = { 0 },
                required_caps = { "anti_purge", "np_charge", "survive" },
                role_slots = { "charge_sup", "sustain_sup", "charge_sup", "sub_dps", "sustain_sup" },
            },
        },
    },
    {
        id = "final_chapter:2_6_xg",
        name = "第2节 6/8 X-G：Berserker 梅菲斯托 + 种子",
        map_level = 87,
        priority = 10,
        keys = { "未确认坐标X-G", "未确认坐标 X - G", "未确认坐标X - G", "未确认坐标 X-G", "未确认坐标Ｘ－Ｇ" },
        context_keys = CH2_CTX,
        win_mode = "normal",
        bars = 2,
        enemy_classes = { 7 }, -- Berserker
        boss_charge_per_turn = 1,
        max_party = 6,
        recommended_party_size = 6,
        no_support = false,
        force_npc = false,
        no_revive = false,
        formation_skip = false,
        default_route = "support_aoe_seeds",
        preferred_mystic_codes = { 210, 40 },
        routes = {
            {
                id = "support_aoe_seeds",
                label = "借满配光炮错峰清种子压Boss",
                support_classes = { 14, 7, 12, 5 },
                support_np_types = { 1 },
                preferred_support_ids = { 4000100, 704300, 505300 },
                required_caps = { "np_charge", "anti_purge", "survive" },
                role_slots = { "charge_sup", "sustain_sup", "charge_sup", "sub_dps", "sustain_sup" },
            },
        },
    },
    {
        id = "final_chapter:2_7_abyss_saber",
        name = "第2节 7/8 变动坐标点0号：Saber 人理的守护者",
        map_level = 90,
        priority = 12,
        keys = { "变动坐标点0号", "变动坐标点０号", "变动坐标点 0 号", "变动坐标点 ０ 号" },
        context_keys = CH2_CTX,
        exclude_keys = { "言峰绮礼", "格里戈里·拉斯普京", "拉斯普京", "8/8" },
        win_mode = "normal",
        bars = 1,
        enemy_classes = { 1 }, -- Saber
        boss_charge_per_turn = 1,
        forced_servants = { 800100 },
        max_skills_per_turn = 2,
        max_party = 6,
        recommended_party_size = 6,
        no_support = false,
        force_npc = false,
        no_revive = false,
        formation_skip = false,
        default_route = "mash_support_archer_2skill",
        preferred_mystic_codes = { 40, 210 },
        routes = {
            {
                id = "mash_support_archer_2skill",
                label = "玛修首发 + 借弓阶单体 + 每回合最多2技能规避卑王铁锤",
                support_classes = { 2 },
                support_np_types = { 0, 2 },
                preferred_support_ids = { 203800, 204600, 201500, 203100 },
                required_caps = { "survive", "heal", "np_charge" },
                role_slots = { "sustain_sup", "charge_sup", "sustain_sup", "sub_dps" },
            },
        },
    },
    {
        id = "final_chapter:2_8_abyss_kirei",
        name = "第2节 8/8 变动坐标点0号：AlterEgo 言峰绮礼",
        map_level = 90,
        priority = 15,
        keys = { "言峰绮礼", "格里戈里·拉斯普京", "拉斯普京", "8/8", "变动坐标点0号", "变动坐标点０号", "变动坐标点 0 号", "变动坐标点 ０ 号" },
        context_keys = CH2_CTX,
        after_cleared = "final_chapter:2_7_abyss_saber",
        win_mode = "normal",
        bars = 3,
        enemy_classes = { 10 }, -- AlterEgo
        boss_charge_per_turn = 1,
        max_party = 6,
        recommended_party_size = 6,
        no_support = false,
        force_npc = false,
        no_revive = false,
        formation_skip = false,
        default_route = "pretender_strip_guts",
        preferred_mystic_codes = { 210, 40 },
        routes = {
            {
                id = "pretender_strip_guts",
                label = "借狂/Pretender主DPS + 强化解除/毅力解除降毅力触发率 + 弱解保命",
                support_classes = { 13, 7 },
                support_np_types = { 0, 1 },
                preferred_support_ids = { 704300, 704700, 2801200, 2801000, 2800100, 2800400 },
                required_caps = { "buff_strip", "cleanse", "np_charge", "anti_purge" },
                role_slots = { "charge_sup", "buff_stripper", "sustain_sup", "sub_dps", "charge_sup" },
            },
        },
    },
    {
        id = "final_chapter:5_2_mainsystem",
        name = "第5节 2/5 主系统（Beast VII）",
        map_level = 100,
        priority = 20,
        keys = { "主系统", "迦勒底亚斯内部外围", "阿尼玛·阿尼姆斯菲亚", "阿尼玛" },
        context_keys = CH5_CTX,
        exclude_keys = { "马里斯", "第7节", "逆光", "人理诈称", "3/5", "2/4" },
        win_mode = "normal",
        bars = 2,
        enemy_classes = { 14 }, -- Beast VII
        boss_charge_per_turn = 1,
        forced_servants = { 800100, 2801200 },
        max_party = 4,
        recommended_party_size = 4,
        no_support = true,
        force_npc = false,
        no_revive = false,
        formation_skip = true,
        default_route = "owned_4_pierce",
        preferred_mystic_codes = { 210, 40 },
        routes = {
            {
                id = "owned_4_pierce",
                label = "玛修+所罗门固定 + 自持主力与辅助（最多4骑，禁助战）",
                required_caps = { "pierce_invincible", "np_charge", "anti_purge" },
                role_slots = { "main_dps", "charge_sup" },
            },
        },
    },
    {
        id = "final_chapter:5_3_maris",
        name = "第5节 3/5 马里斯·迦勒底亚斯（8回合存活即通关）",
        map_level = 100,
        priority = 18,
        keys = { "第5节 3/5", "马里斯·迦勒底亚斯", "马里斯", "空洞天球理论" },
        context_keys = CH5_CTX,
        exclude_keys = { "第7节", "逆光", "人理诈称", "2/4", "主系统", "2/5" },
        win_mode = "survive_turns",
        win_turns = 8,
        bars = 1,
        enemy_classes = { 14 }, -- Beast
        boss_charge_per_turn = 1,
        banned_servants = { 800100 }, -- 禁玛修
        cost_unlimited = true,
        grand_slots = 1,
        max_party = 6,
        recommended_party_size = 3,
        no_support = true,
        force_npc = false,
        no_revive = true, -- 8回合结束触发「虚空存之以神」即为通关，严禁续关
        formation_skip = true,
        default_route = "survive_8t",
        preferred_mystic_codes = { 40, 210 },
        routes = {
            {
                id = "survive_8t",
                label = "默认通用：稳健续航存活 8 回合触发通关演出（推荐 3 骑触发反应力场CD-10）",
                required_caps = { "anti_purge", "invincible", "guts", "heal", "np_charge" },
                role_slots = { "sustain_sup", "charge_sup", "sustain_sup" },
            },
            {
                id = "burst_3_reaction",
                label = "高配可选：3 骑无替补触发反应力场 CD-10，8 回合内强杀",
                required_caps = { "np_charge", "atk_up", "special_mod" },
                role_slots = { "main_dps", "sub_dps", "charge_sup" },
            },
        },
    },
    {
        id = "final_chapter:7_2_maris_seven",
        name = "第7节 2/4 马里斯·迦勒底亚斯 7 形态",
        map_level = 0,
        priority = 25,
        keys = { "第7节", "逆光", "人理诈称天球", "人理诈称", "2/4", "马里斯·迦勒底亚斯", "马里斯" },
        context_keys = CH7_CTX,
        exclude_keys = { "第5节", "空洞天球", "主系统", "3/5", "5/5", "2/5" },
        win_mode = "normal",
        bars = 10, -- 4 单槽 + 3 双槽
        enemy_classes = { 14 },
        boss_charge_per_turn = 2,
        cost_unlimited = true,
        grand_slots = 6,
        max_party = 6,
        recommended_party_size = 6,
        no_support = true,
        force_npc = false,
        no_revive = false,
        formation_skip = true,
        default_route = "owned_grand_6_copy_guard",
        preferred_mystic_codes = { 210, 40 },
        routes = {
            {
                id = "owned_grand_6_copy_guard",
                label = "6 骑冠位自持持久战 + 万象解析 EX 防复制守卫",
                required_caps = { "np_charge", "anti_purge", "cleanse", "heal" },
                role_slots = { "main_dps", "sub_dps", "sustain_sup", "charge_sup", "sub_dps", "sustain_sup" },
            },
        },
    },
}

local BY_ID = {}
for i = 1, #M.SPECS do
    BY_ID[M.SPECS[i].id] = M.SPECS[i]
end

function M.get(id)
    if type(id) ~= "string" then return nil end
    return BY_ID[id]
end

function M.is_no_revive(id)
    local sp = M.get(id)
    return sp ~= nil and sp.no_revive == true
end

--- 判断 titles ({ primary, secondary, ... }) 与通关台账是否匹配指定 QuestSpec。
--- 返回 hit(bool), score(number)
function M.spec_score(spec, titles, cleared)
    local joined = ""
    if type(titles) == "table" then
        local parts = {}
        for i = 1, #titles do
            if type(titles[i]) == "string" and titles[i] ~= "" then
                parts[#parts + 1] = titles[i]
            end
        end
        joined = table.concat(parts, "\n")
    elseif type(titles) == "string" then
        joined = titles
    end
    if joined == "" then return false, 0 end

    if contains_any(joined, spec.exclude_keys) then
        return false, 0
    end
    local key_len = longest_match(joined, spec.keys)
    if key_len == 0 then return false, 0 end

    local ctx_hit = false
    if spec.context_keys and #spec.context_keys > 0 then
        ctx_hit = contains_any(joined, spec.context_keys)
    else
        ctx_hit = true
    end

    -- 2-8 必须在 2-7 通关后（或标题直接写明言峰绮礼/8/8）才抢占同名「变动坐标点0号」。
    if spec.id == "final_chapter:2_8_abyss_kirei" then
        local explicit = contains_any(joined, { "言峰绮礼", "格里戈里·拉斯普京", "拉斯普京", "8/8" })
        local prev_cleared = type(cleared) == "table" and cleared[spec.after_cleared] == true
        if not explicit and not prev_cleared then
            return false, 0
        end
    end

    -- 5-3 vs 7-2 裸标题「马里斯·迦勒底亚斯」消歧：
    -- 若上下文没写明第5节或第7节，未通关 5-3 时优先 5-3，已通关 5-3 时自动进 7-2。
    if spec.id == "final_chapter:5_3_maris" and not ctx_hit then
        if type(cleared) == "table" and cleared["final_chapter:5_3_maris"] == true then
            return false, 0
        end
    elseif spec.id == "final_chapter:7_2_maris_seven" and not ctx_hit then
        local explicit = contains_any(joined, { "第7节", "逆光", "人理诈称", "2/4" })
        local prev_cleared = type(cleared) == "table" and cleared["final_chapter:5_3_maris"] == true
        if not explicit and not prev_cleared then
            return false, 0
        end
    end

    local score = (spec.priority or 0) * 100 + key_len + (ctx_hit and 500 or 0)
    if spec.after_cleared and type(cleared) == "table" and cleared[spec.after_cleared] == true then
        score = score + 200
    end
    return true, score
end

--- 返回命中的最佳 QuestSpec 及分数（无命中返回 nil, 0）。
function M.match_spec(titles, cleared)
    local best = nil
    local best_score = 0
    for i = 1, #M.SPECS do
        local sp = M.SPECS[i]
        local ok, sc = M.spec_score(sp, titles, cleared)
        if ok and sc > best_score then
            best = sp
            best_score = sc
        end
    end
    return best, best_score
end

return M
