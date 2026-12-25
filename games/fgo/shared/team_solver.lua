-- 多账号通用配队求解器 TeamSolver（纯 Lua，shared 层，零设备依赖）。
-- 输入：
--   spec    : quest_specs.lua 中的 QuestSpec（或兼容精简表）
--   account : { owned_servants = { [id]=true } | { id, ... }, servant_details = { [id]={level,np_level,skills,class,rarity,...} } }
--   opts    : { route_id = "...", fallback_servants = { ... } }
-- 输出：
--   TeamPlan = {
--     route_id, route_label, servants = { "800100", ... }, servant_ids = { 800100, ... },
--     mystic_code_id, recommended_party_size, support_classes, support_servant_ids,
--     coverage = { cap = count }, score, reasons = { ... },
--   }

local battlemeta = require("gen.tables.battlemeta")
local servantdata = require("gen.tables.servantdata")
local servantlist = require("gen.tables.servantlist")
local mysticcode = require("gen.tables.mysticcode")

local M = {}

-- 与 games/fgo/core/battlemeta.zig SkillBits 0..26 完全一致（shared 不可 require battle）。
local SB = {
    atk_up = 1,
    card_up = 2,
    np_dmg = 4,
    crit_up = 8,
    np_charge = 16,
    np_gain = 32,
    star = 64,
    survive = 128,
    heal = 256,
    control = 512,
    team_ally = 1024,
    short_1t = 2048,
    pierce_invincible = 4096,
    ignore_defence = 8192,
    cleanse = 16384,
    enemy_charge_down = 32768,
    debuff = 65536,
    sure_hit = 131072,
    enemy_buff_remove = 262144,
    guts = 524288,
    anti_purge = 1048576,
    taunt = 2097152,
    special_mod = 4194304,
    dmg_plus = 8388608,
    hits_up = 16777216,
    guts_remove = 33554432,
    invincible = 67108864,
}

local CAP_MASKS = {
    atk_up = SB.atk_up + SB.card_up + SB.np_dmg + SB.crit_up,
    special_mod = SB.special_mod,
    np_charge = SB.np_charge,
    np_gain = SB.np_gain,
    survive = SB.survive + SB.anti_purge + SB.invincible + SB.guts + SB.taunt,
    anti_purge = SB.anti_purge,
    invincible = SB.invincible,
    guts = SB.guts,
    heal = SB.heal,
    control = SB.control + SB.enemy_charge_down,
    cleanse = SB.cleanse,
    pierce_invincible = SB.pierce_invincible,
    buff_strip = SB.enemy_buff_remove + SB.guts_remove,
    enemy_buff_remove = SB.enemy_buff_remove,
    guts_remove = SB.guts_remove,
    hits_up = SB.hits_up,
    taunt = SB.taunt,
}

-- 将 servantlist 中的游戏内部 id (e.g. 504500) 映射到 collection_no (e.g. 284)。
local GAME_ID_TO_COL = {}
local COL_TO_GAME_ID = {}
local COL_RARITY = {}
for gid, row in pairs(servantlist) do
    local col = row.collection_no or row.id
    local ngid = tonumber(gid)
    local ncol = tonumber(col)
    if ngid and ncol then
        GAME_ID_TO_COL[ngid] = ncol
        if not COL_TO_GAME_ID[ncol] then COL_TO_GAME_ID[ncol] = ngid end
        if row.rarity then COL_RARITY[ncol] = tonumber(row.rarity) or 0 end
    end
end

local function normalize_game_id(id)
    local n = tonumber(id)
    if not n or n <= 0 then return nil end
    if GAME_ID_TO_COL[n] then return n end
    if COL_TO_GAME_ID[n] then return COL_TO_GAME_ID[n] end
    return n
end

local function col_of(gid)
    return GAME_ID_TO_COL[gid] or gid
end

local function union_skill_tags(col)
    local bm = battlemeta[col]
    if not bm or type(bm.skills) ~= "table" then return 0, 0, 0, 2 end
    local tags = 0
    local max_charge = 0
    for i = 1, 3 do
        local s = bm.skills[i]
        if s then
            tags = bit.bor(tags, s.tags or 0)
            if (s.charge_np or 0) > max_charge then max_charge = s.charge_np end
        end
    end
    return tags, max_charge, bm.atk or 0, bm.np_type or 2
end

local function class_adv(atk_cls, def_cls, col)
    if def_cls == nil or def_cls < 0 or atk_cls == nil or atk_cls < 0 then return 1.0 end
    if col == 377 then
        if def_cls == 7 then return 2.0 end
        if def_cls >= 1 and def_cls <= 6 then return 1.5 end
        return 1.0
    end
    if col == 444 then
        if def_cls == 7 or def_cls == 9 or def_cls == 10 then return 2.0 end
        if def_cls == 12 then return 1.5 end
        if def_cls == 11 then return 0.5 end
        return 1.0
    end
    if atk_cls == 7 then
        if def_cls == 12 then return 0.5 end
        if def_cls == 0 then return 1.0 end
        return 1.5
    end
    if atk_cls == 1 then
        return (def_cls == 3 or def_cls == 7) and 2.0 or ((def_cls == 2 or def_cls == 8) and 0.5 or 1.0)
    elseif atk_cls == 2 then
        return (def_cls == 1 or def_cls == 7) and 2.0 or ((def_cls == 3 or def_cls == 8) and 0.5 or 1.0)
    elseif atk_cls == 3 then
        return (def_cls == 2 or def_cls == 7) and 2.0 or ((def_cls == 1 or def_cls == 8) and 0.5 or 1.0)
    elseif atk_cls == 4 then
        return (def_cls == 5 or def_cls == 7 or def_cls == 14) and 2.0 or ((def_cls == 6 or def_cls == 8) and 0.5 or 1.0)
    elseif atk_cls == 5 then
        return (def_cls == 6 or def_cls == 7 or def_cls == 14) and 2.0 or ((def_cls == 4 or def_cls == 8) and 0.5 or 1.0)
    elseif atk_cls == 6 then
        return (def_cls == 4 or def_cls == 7 or def_cls == 14) and 2.0 or ((def_cls == 5 or def_cls == 8) and 0.5 or 1.0)
    elseif atk_cls == 8 then
        return (def_cls == 11 or def_cls == 7) and 2.0 or (def_cls == 9 and 0.5 or 1.0)
    elseif atk_cls == 9 then
        return (def_cls == 8 or def_cls == 7 or def_cls == 14) and 2.0 or (def_cls == 11 and 0.5 or 1.0)
    elseif atk_cls == 10 then
        if def_cls == 4 or def_cls == 5 or def_cls == 6 then return 1.5 end
        if def_cls == 12 or def_cls == 7 then return 2.0 end
        if def_cls == 1 or def_cls == 2 or def_cls == 3 or def_cls == 13 then return 0.5 end
        return 1.0
    elseif atk_cls == 11 then
        return (def_cls == 9 or def_cls == 7) and 2.0 or (def_cls == 8 and 0.5 or 1.0)
    elseif atk_cls == 12 then
        return (def_cls == 7 or def_cls == 12 or def_cls == 13) and 2.0 or (def_cls == 10 and 0.5 or 1.0)
    elseif atk_cls == 13 then
        if def_cls == 1 or def_cls == 2 or def_cls == 3 then return 1.5 end
        if def_cls == 10 or def_cls == 7 then return 2.0 end
        if def_cls == 4 or def_cls == 5 or def_cls == 6 or def_cls == 12 then return 0.5 end
        return 1.0
    end
    return def_cls == 7 and 1.5 or 1.0
end

local function make_set(list)
    local s = {}
    if type(list) ~= "table" then return s end
    for k, v in pairs(list) do
        if type(k) == "number" and (type(v) == "number" or type(v) == "string") then
            local gid = normalize_game_id(v)
            if gid then s[gid] = true end
        elseif v == true then
            local gid = normalize_game_id(k)
            if gid then s[gid] = true end
        end
    end
    return s
end

local function extract_details(account)
    local details = {}
    if type(account) ~= "table" or type(account.servant_details) ~= "table" then
        return details
    end
    for k, d in pairs(account.servant_details) do
        if type(d) == "table" then
            local gid = normalize_game_id(d.id or k)
            if gid then details[gid] = d end
        end
    end
    return details
end

local function avg_skill_lv(detail)
    if type(detail) ~= "table" or type(detail.skills) ~= "table" then return 6 end
    local sum, n = 0, 0
    for i = 1, 3 do
        local v = tonumber(detail.skills[i])
        if v and v > 0 then sum = sum + v; n = n + 1 end
    end
    return n > 0 and (sum / n) or 6
end

local function servant_profile(gid, detail)
    local col = col_of(gid)
    local sd = servantdata[col]
    local tags, max_charge, atk, np_type = union_skill_tags(col)
    local cls = (sd and sd.class) or (detail and tonumber(detail.class)) or -1
    local rarity = COL_RARITY[col] or (detail and tonumber(detail.rarity)) or 0
    local level = detail and tonumber(detail.level) or (gid == 800100 and 80 or (rarity >= 4 and 80 or 65))
    local np_lv = detail and tonumber(detail.np_level) or (rarity <= 3 and 5 or 1)
    local sk_avg = avg_skill_lv(detail)
    return {
        gid = gid,
        col = col,
        cls = cls,
        rarity = rarity,
        level = level,
        np_lv = np_lv,
        sk_avg = sk_avg,
        tags = tags,
        max_charge = max_charge,
        atk = atk,
        np_type = np_type,
    }
end

local function pick_route(spec, route_id)
    local routes = spec and spec.routes
    if type(routes) ~= "table" or #routes == 0 then return nil end
    if type(route_id) == "string" and route_id ~= "" then
        for i = 1, #routes do
            if routes[i].id == route_id then return routes[i] end
        end
    end
    local def_id = spec.default_route
    if def_id then
        for i = 1, #routes do
            if routes[i].id == def_id then return routes[i] end
        end
    end
    return routes[1]
end

local function avg_enemy_adv(prof, enemy_classes)
    if type(enemy_classes) ~= "table" or #enemy_classes == 0 then return 1.0 end
    local sum, n = 0, 0
    for i = 1, #enemy_classes do
        local ec = enemy_classes[i]
        if type(ec) == "number" and ec >= 0 then
            sum = sum + class_adv(prof.cls, ec, prof.col)
            n = n + 1
        end
    end
    return n > 0 and (sum / n) or 1.0
end

local function role_score(prof, role, enemy_classes, missing_caps, spec)
    local adv = avg_enemy_adv(prof, enemy_classes)
    local inv = (prof.level / 90.0) * 18 + math.min(5, prof.np_lv) * 3 + prof.sk_avg * 1.8
    local tags = prof.tags
    local s = inv
    local has_anti_purge = bit.band(tags, SB.anti_purge) ~= 0
    local has_inv = bit.band(tags, SB.invincible) ~= 0
    local has_guts = bit.band(tags, SB.guts) ~= 0
    local has_surv = bit.band(tags, SB.survive) ~= 0
    local has_heal = bit.band(tags, SB.heal) ~= 0
    local has_charge = bit.band(tags, SB.np_charge) ~= 0
    local has_cleanse = bit.band(tags, SB.cleanse) ~= 0
    local has_strip = bit.band(tags, SB.enemy_buff_remove + SB.guts_remove) ~= 0
    local has_pierce = bit.band(tags, SB.pierce_invincible) ~= 0
    local has_offense = bit.band(tags, SB.atk_up + SB.card_up + SB.np_dmg + SB.crit_up + SB.special_mod) ~= 0
    local team_charge = has_charge and bit.band(tags, SB.team_ally) ~= 0

    if role == "main_dps" or role == "main_dps_aoe" then
        if prof.np_type == 2 then s = s - 35 end
        if role == "main_dps_aoe" and prof.np_type == 1 then s = s + 28 end
        if role == "main_dps" and prof.np_type == 0 then s = s + 18 end
        s = s + (prof.atk / 1000.0) * 2.5 + adv * 30.0
        if has_charge then s = s + math.min(50, prof.max_charge) * 0.4 end
        if has_offense then s = s + 10 end
        if has_pierce and spec and spec.id == "final_chapter:5_2_mainsystem" then s = s + 22 end
    elseif role == "sub_dps" then
        if prof.np_type == 2 then s = s - 15 end
        s = s + (prof.atk / 1000.0) * 1.8 + adv * 22.0
        if has_charge then s = s + 12 end
        if has_offense then s = s + 8 end
    elseif role == "charge_sup" then
        if team_charge then s = s + 42 elseif has_charge then s = s + 22 end
        if has_offense then s = s + 12 end
        if has_anti_purge then s = s + 22 elseif has_inv then s = s + 14 elseif has_surv then s = s + 8 end
        if prof.max_charge >= 50 then s = s + 16 elseif prof.max_charge >= 30 then s = s + 10 end
    elseif role == "sustain_sup" then
        if has_anti_purge then s = s + 40 end
        if has_inv then s = s + 26 end
        if has_guts then s = s + 18 end
        if has_heal then s = s + 24 end
        if has_cleanse then s = s + 16 end
        if has_surv then s = s + 12 end
        if team_charge then s = s + 16 elseif has_charge then s = s + 8 end
    elseif role == "buff_stripper" then
        if bit.band(tags, SB.guts_remove) ~= 0 then s = s + 55 end
        if bit.band(tags, SB.enemy_buff_remove) ~= 0 then s = s + 42 end
        if has_cleanse then s = s + 12 end
        if has_charge then s = s + 10 end
    end

    -- 覆盖当前队伍尚缺的关键机制能力。
    for cap, needed in pairs(missing_caps) do
        if needed then
            local m = CAP_MASKS[cap]
            if m and bit.band(tags, m) ~= 0 then
                s = s + (cap == "buff_strip" and 28 or (cap == "anti_purge" and 24 or 16))
            end
        end
    end

    -- 5-3 默认 8T 存活路线下，强化防御续航权重。
    if spec and spec.win_mode == "survive_turns" then
        if has_anti_purge then s = s + 25 end
        if has_inv or has_guts then s = s + 16 end
        if has_heal then s = s + 14 end
    end

    return s
end

local function pick_mystic_code(spec, route)
    local preferred = (spec and spec.preferred_mystic_codes) or {}
    if #preferred > 0 then
        local first = preferred[1]
        if mysticcode[first] then return first end
    end
    if spec and spec.win_mode == "survive_turns" and mysticcode[40] then return 40 end
    if route and route.id == "mash_support_archer_2skill" and mysticcode[40] then return 40 end
    if mysticcode[210] then return 210 end
    return 1
end

--- 从账号库存求解最优队伍（纯函数，无副作用）。
function M.solve(spec, account, opts)
    if type(spec) ~= "table" then return nil, "spec missing" end
    opts = type(opts) == "table" and opts or {}
    local route = pick_route(spec, opts.route_id)
    local owned_set = make_set(account and account.owned_servants)
    local details = extract_details(account)
    for gid in pairs(details) do owned_set[gid] = true end

    local banned = make_set(spec.banned_servants)
    local allowed_cls = nil
    if type(spec.allowed_classes) == "table" and #spec.allowed_classes > 0 then
        allowed_cls = {}
        for i = 1, #spec.allowed_classes do allowed_cls[spec.allowed_classes[i]] = true end
    end

    local forced_list = {}
    local forced_set = {}
    if type(spec.forced_servants) == "table" then
        for i = 1, #spec.forced_servants do
            local gid = normalize_game_id(spec.forced_servants[i])
            if gid and not forced_set[gid] and not banned[gid] then
                forced_list[#forced_list + 1] = gid
                forced_set[gid] = true
            end
        end
    end

    local no_support = spec.no_support == true
    local max_total = spec.recommended_party_size or spec.max_party or 6
    local own_limit = no_support and max_total or math.max(0, max_total - 1)
    if spec.force_npc then
        own_limit = math.max(0, max_total - 1)
    end

    -- 收集候选从者并做硬过滤。
    local candidates = {}
    for gid in pairs(owned_set) do
        if not forced_set[gid] and not banned[gid] then
            local det = details[gid]
            local prof = servant_profile(gid, det)
            local level_ok = prof.level >= 20 or gid == 800100
            local cls_ok = (allowed_cls == nil) or (allowed_cls[prof.cls] == true)
            if level_ok and cls_ok then
                candidates[#candidates + 1] = prof
            end
        end
    end

    -- 选定结果：先放强制位，再按路线角色需求贪心覆盖。
    local chosen = {}
    local chosen_set = {}
    local coverage = {}
    local missing_caps = {}
    if route and type(route.required_caps) == "table" then
        for i = 1, #route.required_caps do missing_caps[route.required_caps[i]] = true end
    end

    local function mark_caps(prof)
        for cap, mask in pairs(CAP_MASKS) do
            if bit.band(prof.tags or 0, mask) ~= 0 then
                coverage[cap] = (coverage[cap] or 0) + 1
                missing_caps[cap] = nil
            end
        end
    end

    local reasons = {}
    local total_score = 0
    for i = 1, #forced_list do
        if #chosen >= own_limit then break end
        local gid = forced_list[i]
        local prof = servant_profile(gid, details[gid])
        chosen[#chosen + 1] = prof
        chosen_set[gid] = true
        mark_caps(prof)
        reasons[#reasons + 1] = string.format("固定位 %d", gid)
    end

    local roles = (route and route.role_slots) or {}
    local slot_idx = 0
    while #chosen < own_limit and #candidates > 0 do
        slot_idx = slot_idx + 1
        local role = roles[slot_idx] or "sub_dps"
        local best_i = nil
        local best_sc = -1e9
        for i = 1, #candidates do
            local p = candidates[i]
            if not chosen_set[p.gid] then
                local sc = role_score(p, role, spec.enemy_classes, missing_caps, spec)
                if sc > best_sc then
                    best_sc = sc
                    best_i = i
                end
            end
        end
        if not best_i then break end
        local picked = candidates[best_i]
        chosen[#chosen + 1] = picked
        chosen_set[picked.gid] = true
        mark_caps(picked)
        total_score = total_score + best_sc
        reasons[#reasons + 1] = string.format("角色[%s] 选 %d(Lv%d/宝%d, 分=%.1f)", role, picked.gid, picked.level, picked.np_lv, best_sc)
    end

    local servants_str = {}
    local servant_ids = {}
    for i = 1, #chosen do
        servants_str[i] = tostring(chosen[i].gid)
        servant_ids[i] = chosen[i].gid
    end

    return {
        spec_id = spec.id,
        route_id = route and route.id or "default",
        route_label = route and route.label or "",
        servants = servants_str,
        servant_ids = servant_ids,
        mystic_code_id = pick_mystic_code(spec, route),
        recommended_party_size = max_total,
        no_support = no_support,
        no_revive = spec.no_revive == true,
        support_classes = (route and route.support_classes) or {},
        support_servant_ids = (route and route.preferred_support_ids) or {},
        coverage = coverage,
        missing_caps = missing_caps,
        score = total_score,
        reasons = reasons,
    }, nil
end

return M
