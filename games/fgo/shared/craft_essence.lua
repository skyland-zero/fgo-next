-- 搓丸子 / 概念礼装强化：纯策略、规则、低星目录与动态文本解析（Lua 版）。
-- 平移 flows/_shared/craft_essence.ts；页面适配在 shared/craft_essence_runner.lua，本文件不直接点击。
-- 安全底线：只操作 1★/2★ 未强化礼装与显式允许的锁定 1★ 满破底卡；不碰 3★ 以上（除非显式 eat3/eat4）、
-- 已强化/锁定/标记素材；绝不解锁。

local opts_mod = require("shared.opts")

local M = {}

M.CRAFT_ESSENCE_MODES = { "fast", "qp_efficient" }

M.CRAFT_ESSENCE_RULES = {
    bomb_rarity = 1,
    bomb_limit_break = 4,
    bomb_max_level = 50,
    -- 2★ 满破等级上限（MaaFgo 1★ 50 / 2★ 55）。
    bomb_max_level_2star = 55,
    material_rarities = { 1, 2 },
    packet_rarities = { 1 },
    -- 1★ 突破 1~4 次的合法上限（经验包）。
    packet_max_levels = { 20, 30, 40, 50 },
    max_materials_per_batch = 20,
    qp_efficient_bomb_count = 8,
    -- 单批最多释放格数估算（喂满 20 张素材，底卡保留）。
    per_batch_freed_estimate = 19,
}

-- 合法等级上限（1★: 10..50，2★: 15..55，步长 10）。
M.LOW_STAR_MAX_LEVELS = { 10, 15, 20, 25, 30, 35, 40, 45, 50, 55 }

-- 1★/2★ 低星礼装目录（20 条，来源 MaaFgo expball_catalog.json，AGPL-3.0）。
-- 与 games/fgo/tables/equiplist_lowstar.tsv 同步；equiplist.tsv 只含 3★+，低星必须用本表核验详情。
M.LOW_STAR_EQUIPS = {
    { id = "9400010", name = "顽强", rarity = 1 },
    { id = "9400020", name = "冥想", rarity = 1 },
    { id = "9400030", name = "技巧", rarity = 1 },
    { id = "9400040", name = "先制", rarity = 1 },
    { id = "9400050", name = "破坏", rarity = 1 },
    { id = "9400060", name = "闪光", rarity = 2 },
    { id = "9400070", name = "良机", rarity = 2 },
    { id = "9400080", name = "丰收", rarity = 2 },
    { id = "9400090", name = "集中", rarity = 2 },
    { id = "9400100", name = "天启", rarity = 2 },
    { id = "9403040", name = "斗争", rarity = 1 },
    { id = "9403050", name = "连锁", rarity = 1 },
    { id = "9403060", name = "断绝", rarity = 1 },
    { id = "9403070", name = "觉醒", rarity = 1 },
    { id = "9403080", name = "饥饿", rarity = 1 },
    { id = "9403090", name = "慈爱", rarity = 2 },
    { id = "9403100", name = "繁荣", rarity = 2 },
    { id = "9403110", name = "欺瞒", rarity = 2 },
    { id = "9403120", name = "同调", rarity = 2 },
    { id = "9403130", name = "暗澹", rarity = 2 },
}

-- ------------------------------------------------------------------ UTF-8 / NFKC-lite

local function utf8_codepoints(s)
    local cps = {}
    local i = 1
    local n = #s
    while i <= n do
        local b = string.byte(s, i)
        local cp = b
        local size = 1
        if b < 0x80 then
            -- ASCII
        elseif b >= 0xC2 and b <= 0xDF and i + 1 <= n then
            local b2 = string.byte(s, i + 1)
            if b2 >= 0x80 and b2 <= 0xBF then
                cp = (b - 0xC0) * 0x40 + (b2 - 0x80)
                size = 2
            end
        elseif b >= 0xE0 and b <= 0xEF and i + 2 <= n then
            local b2, b3 = string.byte(s, i + 1, i + 2)
            if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then
                local v = (b - 0xE0) * 0x1000 + (b2 - 0x80) * 0x40 + (b3 - 0x80)
                if v >= 0x800 then
                    cp = v
                    size = 3
                end
            end
        elseif b >= 0xF0 and b <= 0xF4 and i + 3 <= n then
            local b2, b3, b4 = string.byte(s, i + 1, i + 3)
            if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                local v = (b - 0xF0) * 0x40000 + (b2 - 0x80) * 0x1000 + (b3 - 0x80) * 0x40 + (b4 - 0x80)
                if v >= 0x10000 and v <= 0x10FFFF then
                    cp = v
                    size = 4
                end
            end
        end
        cps[#cps + 1] = { cp = cp, raw = string.sub(s, i, i + size - 1) }
        i = i + size
    end
    return cps
end

local function utf8_encode(cp)
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    elseif cp < 0x10000 then
        return string.char(
            0xE0 + math.floor(cp / 0x1000),
            0x80 + math.floor(cp / 0x40) % 0x40,
            0x80 + cp % 0x40
        )
    end
    return string.char(
        0xF0 + math.floor(cp / 0x40000),
        0x80 + math.floor(cp / 0x1000) % 0x40,
        0x80 + math.floor(cp / 0x40) % 0x40,
        0x80 + cp % 0x40
    )
end

local function utf8_len(s)
    return #utf8_codepoints(s)
end

-- NFKC 近似：全角 ASCII（U+FF01..U+FF5E）→ 半角、U+3000→空格、U+00A0→空格、顿号→逗号。
local function nfkc_lite(s)
    local out = {}
    for _, item in ipairs(utf8_codepoints(s)) do
        local cp = item.cp
        if cp >= 0xFF01 and cp <= 0xFF5E then
            cp = cp - 0xFEE0
        elseif cp == 0x3000 or cp == 0x00A0 then
            cp = 0x20
        elseif cp == 0x3001 then
            cp = 0x2C
        end
        out[#out + 1] = utf8_encode(cp)
    end
    return table.concat(out)
end

local function is_ws_cp(cp)
    if cp == 0x09 or cp == 0x0A or cp == 0x0B or cp == 0x0C or cp == 0x0D or cp == 0x20 then return true end
    if cp == 0x85 or cp == 0xA0 or cp == 0x1680 then return true end
    if cp >= 0x2000 and cp <= 0x200A then return true end
    if cp == 0x2028 or cp == 0x2029 or cp == 0x202F or cp == 0x205F or cp == 0x3000 or cp == 0xFEFF then
        return true
    end
    return false
end

local function trim_ws_unicode(s)
    local cps = utf8_codepoints(s)
    local a = 1
    local b = #cps
    while a <= b and is_ws_cp(cps[a].cp) do a = a + 1 end
    while b >= a and is_ws_cp(cps[b].cp) do b = b - 1 end
    local out = {}
    for i = a, b do out[#out + 1] = cps[i].raw end
    return table.concat(out)
end

local function strip_ws_unicode(s)
    local out = {}
    for _, item in ipairs(utf8_codepoints(s)) do
        if not is_ws_cp(item.cp) then out[#out + 1] = item.raw end
    end
    return table.concat(out)
end

local STRIP_PUNCT = {
    [0x2E] = true, -- .
    [0x2C] = true, -- ,
    [0x3A] = true, -- :
    [0x3B] = true, -- ;
    [0x21] = true, -- !
    [0x3F] = true, -- ?
    [0x27] = true, -- '
    [0x22] = true, -- "
    [0x28] = true, -- (
    [0x29] = true, -- )
    [0x5B] = true, -- [
    [0x5D] = true, -- ]
    [0x3C] = true, -- <
    [0x3E] = true, -- >
    [0x2D] = true, -- -
    [0x2014] = true, -- —
    [0x5F] = true, -- _
    [0x2F] = true, -- /
    [0x5C] = true, -- \
    [0x7C] = true, -- |
    [0x00B7] = true, -- ·
    [0x30FB] = true, -- ・
    [0x2022] = true, -- •
    [0x3002] = true, -- 。
    [0xFF0C] = true, -- ，
    [0xFF1A] = true, -- ：
    [0xFF1B] = true, -- ；
    [0xFF01] = true, -- ！
    [0xFF1F] = true, -- ？
    [0x201C] = true, -- “
    [0x201D] = true, -- ”
    [0x2018] = true, -- ‘
    [0x2019] = true, -- ’
    [0xFF08] = true, -- （
    [0xFF09] = true, -- ）
    [0x3010] = true, -- 【
    [0x3011] = true, -- 】
    [0x300C] = true, -- 「
    [0x300D] = true, -- 」
    [0x300E] = true, -- 『
    [0x300F] = true, -- 』
    [0x300A] = true, -- 《
    [0x300B] = true, -- 》
}

function M.normalize_equip_name(raw)
    local s = nfkc_lite(tostring(raw or ""))
    local out = {}
    for _, item in ipairs(utf8_codepoints(s)) do
        if not is_ws_cp(item.cp) and not STRIP_PUNCT[item.cp] then
            out[#out + 1] = item.raw
        end
    end
    return table.concat(out)
end

--- 详情名称 OCR 文本 → 唯一低星礼装；命中 0 或 >1 均返回 nil（fail-closed）。
function M.match_low_star_equip_by_name(raw)
    local norm = M.normalize_equip_name(raw)
    if norm == "" then return nil end
    local hits = {}
    for _, e in ipairs(M.LOW_STAR_EQUIPS) do
        if M.normalize_equip_name(e.name) == norm then hits[#hits + 1] = e end
    end
    if #hits == 1 then return hits[1] end
    if #hits > 1 then return nil end
    -- OCR 有时把相邻备注/换行一起读入：仅当全文只包含一个目录名且不产生歧义时接受。
    local partial = {}
    for _, e in ipairs(M.LOW_STAR_EQUIPS) do
        local n = M.normalize_equip_name(e.name)
        if utf8_len(n) >= 2 and string.find(norm, n, 1, true) ~= nil then
            partial[#partial + 1] = e
        end
    end
    if #partial == 1 then return partial[1] end
    return nil
end

function M.low_star_equip_by_id(id)
    for _, e in ipairs(M.LOW_STAR_EQUIPS) do
        if e.id == id then return e end
    end
    return nil
end

--- 全角数字/数字标点归一化。
function M.normalize_digits_text(raw)
    local s = nfkc_lite(tostring(raw or ""))
    s = s:gsub("\239\188\140", ",") -- ，
    s = s:gsub("\227\128\129", ",") -- 、
    return trim_ws_unicode(s)
end

local function parse_grouped_number(body)
    local n = #body
    if n < 5 then return nil end
    local dcount = 0
    while dcount < 3 and dcount + 1 <= n do
        local c = string.sub(body, dcount + 1, dcount + 1)
        if c >= "0" and c <= "9" then
            dcount = dcount + 1
        else
            break
        end
    end
    if dcount < 1 then return nil end
    for k = dcount, 1, -1 do
        local p = k + 1
        local groups = 0
        local ok = true
        while p <= n do
            if string.sub(body, p, p) ~= "," then
                ok = false
                break
            end
            local g = string.sub(body, p + 1, p + 3)
            if #g ~= 3 or not g:match("^%d%d%d$") then
                ok = false
                break
            end
            p = p + 4
            groups = groups + 1
        end
        if ok and groups >= 1 and p == n + 1 then
            local all = string.sub(body, 1, k) .. string.gsub(string.sub(body, k + 1), ",", "")
            return tonumber(all)
        end
    end
    return nil
end

--- 动态数字 OCR 解析（支持千分位逗号/空格；allow_single_o 允许单个 o/O 视作 0）。
function M.parse_number_text(raw, allow_single_o)
    local s = strip_ws_unicode(M.normalize_digits_text(raw))
    if s == "" then return nil end
    if allow_single_o and (s == "o" or s == "O" or s == "○") then return 0 end
    local neg = false
    local body = s
    if string.sub(body, 1, 1) == "-" then
        neg = true
        body = string.sub(body, 2)
    end
    local v = nil
    local grouped = parse_grouped_number(body)
    if grouped ~= nil then
        v = neg and -grouped or grouped
    elseif body:match("^%d+$") then
        local n = tonumber(body)
        v = neg and -n or n
    else
        local loose = string.gsub(s, ",", "")
        if loose:match("^%d+$") then v = tonumber(loose) end
    end
    if v == nil then return nil end
    if v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
end

function M.is_valid_low_star_max(max)
    for _, m in ipairs(M.LOW_STAR_MAX_LEVELS) do
        if m == max then return true end
    end
    return false
end

--- 解析「等级 47/50」「Lv.1/10」「47150」（斜杠被 OCR 吞掉）等动态等级文本。
function M.parse_level_text(raw)
    local s = M.normalize_digits_text(raw)
    s = string.gsub(s, "等级", "")
    s = string.gsub(s, "等級", "")
    s = string.gsub(s, "级", "")
    s = string.gsub(s, "級", "")
    s = string.gsub(s, "[Ll][Vv]%.", "")
    s = string.gsub(s, "[Ll][Vv]", "")
    s = strip_ws_unicode(s)
    if s == "" then return nil end
    local cur_s, max_s = s:match("^(%d+)/(%d+)$")
    if cur_s ~= nil then
        if #cur_s > 3 or #max_s > 3 then return nil end
        local current = tonumber(cur_s)
        local max = tonumber(max_s)
        if current ~= nil and max ~= nil and current >= 1 and current <= max
            and M.is_valid_low_star_max(max) then
            return { current = current, max = max }
        end
        return nil
    end
    if #s < 2 or #s > 6 or not s:match("^%d+$") then return nil end
    local cands = {}
    local seen = {}
    for _, max in ipairs(M.LOW_STAR_MAX_LEVELS) do
        local ms = tostring(max)
        if #s > #ms and string.sub(s, #s - #ms + 1) == ms then
            local prefix = string.sub(s, 1, #s - #ms)
            if #prefix >= 1 and #prefix <= 2 and prefix:match("^%d+$") then
                local current = tonumber(prefix)
                if current ~= nil and current >= 1 and current <= max then
                    local key = tostring(current) .. "/" .. tostring(max)
                    if not seen[key] then
                        seen[key] = true
                        cands[#cands + 1] = { current = current, max = max }
                    end
                end
            end
        end
    end
    if #cands ~= 1 then return nil end
    return cands[1]
end

function M.rarity_from_max_level(max)
    for _, v in ipairs({ 10, 20, 30, 40, 50 }) do
        if max == v then return 1 end
    end
    for _, v in ipairs({ 15, 25, 35, 45, 55 }) do
        if max == v then return 2 end
    end
    return nil
end

--- 1★/2★ 合法突破次数 0..4 对应的上限。
function M.max_level_for(rarity, limit_break)
    local base = rarity == 2 and 15 or 10
    local step = opts_mod.clamp(limit_break, 0, 4)
    return base + step * 10
end

function M.limit_break_from_max(rarity, max)
    local base = rarity == 2 and 15 or 10
    local d = max - base
    if d < 0 or d % 10 ~= 0 then return nil end
    local lb = d / 10
    if lb >= 0 and lb <= 4 then return lb end
    return nil
end

function M.is_completed_bomb_by_max(rarity, current, max)
    if rarity == 1 then return max == 50 and current == 50 end
    if rarity == 2 then return max == 55 and current == 55 end
    return false
end

local function truthy(v)
    return v ~= nil and v ~= false
end

--- 锁定、未满级的满破丸子底卡：1★ 上限 50 / 2★ 上限 55，level < targetLevel。
function M.is_incomplete_mlb_bomb(card, ball_star, target_level)
    ball_star = ball_star or 1
    local final_max = ball_star == 2 and 55 or 50
    local target = opts_mod.clamp(target_level or final_max, 1, final_max)
    return card.rarity == ball_star
        and card.max_level == final_max
        and card.limit_break == 4
        and card.level >= 1
        and card.level < target
        and card.locked == true
        and card.marked ~= true
        and card.is_exp_card ~= true
end

function M.parse_craft_essence_options(raw)
    raw = raw or {}
    local mode = opts_mod.as_enum(raw.mode, M.CRAFT_ESSENCE_MODES, "fast")
    local ball_star = opts_mod.clamp(opts_mod.as_int(raw.ball_star, 1), 1, 2)
    local final_max = ball_star == 2 and 55 or 50
    local max_batches = opts_mod.clamp(
        opts_mod.as_int(raw.max_batches, opts_mod.as_int(raw.max_rounds, 10)),
        1,
        9999
    )
    local max_qp = math.max(0, opts_mod.as_int(raw.max_qp, 100000))
    local target_level = opts_mod.clamp(opts_mod.as_int(raw.target_level, final_max), 1, final_max)
    return {
        mode = mode,
        ball_star = ball_star,
        target_level = target_level,
        max_rounds = max_batches,
        max_batches = max_batches,
        max_qp = max_qp,
        build_base = opts_mod.as_bool(raw.build_base, true),
        -- 3★/4★ 素材默认关闭；日常入口固定传 false。
        eat3 = opts_mod.as_bool(raw.eat3, false),
        eat4 = opts_mod.as_bool(raw.eat4, false),
        dry_run = opts_mod.as_bool(raw.dry_run, true),
        probe_only = opts_mod.as_bool(raw.probe_only, false),
        max_completed_bombs = math.max(
            0,
            opts_mod.as_int(
                raw.max_bombs,
                mode == "qp_efficient" and M.CRAFT_ESSENCE_RULES.qp_efficient_bomb_count or 1
            )
        ),
    }
end

local function in_list(list, v)
    for _, x in ipairs(list) do
        if x == v then return true end
    end
    return false
end

--- 底卡：锁定、1★、满破(4)、上限 50、未达目标等级、非礼装经验卡。
function M.is_valid_bomb_target(card, target_level)
    target_level = target_level or 50
    return card.rarity == M.CRAFT_ESSENCE_RULES.bomb_rarity
        and card.limit_break == M.CRAFT_ESSENCE_RULES.bomb_limit_break
        and card.max_level == M.CRAFT_ESSENCE_RULES.bomb_max_level
        and card.level >= 1
        and card.level < opts_mod.clamp(target_level, 1, M.CRAFT_ESSENCE_RULES.bomb_max_level)
        and truthy(card.locked)
        and card.is_exp_card ~= true
end

function M.is_completed_bomb(card)
    return card.rarity == M.CRAFT_ESSENCE_RULES.bomb_rarity
        and card.limit_break == M.CRAFT_ESSENCE_RULES.bomb_limit_break
        and card.max_level == M.CRAFT_ESSENCE_RULES.bomb_max_level
        and card.level >= M.CRAFT_ESSENCE_RULES.bomb_max_level
        and truthy(card.locked)
        and card.is_exp_card ~= true
end

--- 可直接作素材：未锁定、1/2★、原始 Lv1、未突破、未强化、非礼装经验卡。
function M.can_use_as_material(card, eat3, eat4)
    eat3 = eat3 == true
    eat4 = eat4 == true
    local allowed = (eat3 or eat4) and { 1, 2, 3, 4 } or M.CRAFT_ESSENCE_RULES.material_rarities
    if not in_list(allowed, card.rarity) then return false end
    if card.rarity == 3 and not eat3 then return false end
    if card.rarity == 4 and not eat4 then return false end
    return card.locked == false
        and card.marked ~= true
        and card.is_exp_card ~= true
        and card.upgraded ~= true
        and card.level == 1
        and card.limit_break == 0
        and card.max_level == M.max_level_for(card.rarity, 0)
end

--- 经验包：未锁定、未标记、1★、已突破 1~4、上限 20/30/40/50、未满级。
function M.is_valid_exp_packet(card)
    return card.locked == false
        and card.marked ~= true
        and card.is_exp_card ~= true
        and in_list(M.CRAFT_ESSENCE_RULES.packet_rarities, card.rarity)
        and card.limit_break >= 1
        and card.limit_break <= 4
        and in_list(M.CRAFT_ESSENCE_RULES.packet_max_levels, card.max_level)
        and card.level >= 1
        and card.level < card.max_level
end

--- 经验包（含已满级）：用于登记/转移经验包素材的白名单。
function M.is_exp_packet_material(card)
    return card.locked == false
        and card.marked ~= true
        and card.is_exp_card ~= true
        and card.rarity == 1
        and card.limit_break >= 1
        and card.limit_break <= 4
        and in_list(M.CRAFT_ESSENCE_RULES.packet_max_levels, card.max_level)
        and card.level >= 1
        and card.level <= card.max_level
end

local function raw_one_star(card)
    return card.rarity == 1
        and card.locked == false
        and card.marked ~= true
        and card.is_exp_card ~= true
        and card.upgraded ~= true
        and card.level == 1
        and card.limit_break == 0
        and card.max_level == 10
end

--- 原始 1★ 未锁卡（用于建底卡/经验包底卡）。
function M.is_raw_one_star(card)
    return raw_one_star(card)
end

local function id_less(a, b)
    local sa = tostring(a)
    local sb = tostring(b)
    return sa < sb
end

--- 素材白名单（移植 MaaFgo material_allowed）：
--- - 只允许配置的星级（默认 1/2★）；未锁、未标记、非保护 ID；
--- - 素材必须 Lv1 且未强化过（current == 1 且 maxLevel 为初始 10/15）；
--- - 底卡未满破（max < 目标满破上限）时只允许同名同 ID 副本用于突破；
--- - 底卡满破后允许任意 1/2★ 未强化素材。
function M.material_allowed(card, base, eat3, eat4, protected_ids)
    eat3 = eat3 == true
    eat4 = eat4 == true
    protected_ids = protected_ids or {}
    local allowed = { 1, 2 }
    if eat3 then allowed[#allowed + 1] = 3 end
    if eat4 then allowed[#allowed + 1] = 4 end
    if not in_list(allowed, card.rarity) then return false end
    if truthy(card.locked) or card.marked == true or card.is_exp_card == true then return false end
    if in_list(protected_ids, card.id) then return false end
    if card.level ~= 1 or card.max_level ~= M.max_level_for(card.rarity, 0) then return false end
    if card.limit_break ~= 0 or card.upgraded == true then return false end
    local final_max = base.rarity == 2 and 55 or 50
    if base.max_level >= final_max then return true end
    -- 未满破阶段只允许同名副本（同 id 或同 name；名称缺失时仅同 id）。
    if truthy(card.id) and truthy(base.id) and card.id == base.id then return true end
    local bn = truthy(base.name) and M.normalize_equip_name(base.name) or ""
    local cn = truthy(card.name) and M.normalize_equip_name(card.name) or ""
    return bn ~= "" and bn == cn
end

local function group_raw_one_stars(materials)
    local groups = {}
    local keys = {}
    for _, card in ipairs(materials or {}) do
        if raw_one_star(card) then
            local key = truthy(card.name) and M.normalize_equip_name(card.name) or card.id
            if key ~= nil and key ~= "" then
                if not groups[key] then
                    groups[key] = {}
                    keys[#keys + 1] = key
                end
                local arr = groups[key]
                arr[#arr + 1] = card
            end
        end
    end
    table.sort(keys)
    return groups, keys
end

--- 5 张同名 1★ 原始卡 → 满破底卡组。
function M.find_base_build_group(materials)
    local groups, keys = group_raw_one_stars(materials)
    for _, key in ipairs(keys) do
        local arr = {}
        for i, c in ipairs(groups[key]) do arr[i] = c end
        table.sort(arr, function(a, b)
            return id_less(a.id, b.id)
        end)
        if #arr >= 5 then
            local out = {}
            for i = 1, 5 do out[i] = arr[i] end
            return out
        end
    end
    return nil
end

--- 同名 1★ 原始卡对（底卡 + 素材），用于制作 1★ 经验包。
function M.find_packet_pair(materials)
    local groups, keys = group_raw_one_stars(materials)
    for _, key in ipairs(keys) do
        local arr = {}
        for i, c in ipairs(groups[key]) do arr[i] = c end
        table.sort(arr, function(a, b)
            return id_less(a.id, b.id)
        end)
        if #arr >= 2 then return { arr[1].id, arr[2].id } end
    end
    return nil
end

local function stop_step(reason)
    return { action = "stop", material_ids = {}, reason = reason }
end

--- 纯规划：根据当前库存快照给出下一步动作；不替代实机筛选/点击适配层。
function M.plan_next_craft_essence_step(opts, snapshot)
    opts = opts or {}
    snapshot = snapshot or {}
    local ball_star = opts.ball_star or 1
    local target_level = opts_mod.clamp(opts.target_level or 50, 1, ball_star == 2 and 55 or 50)
    local targets = {}
    for _, c in ipairs(snapshot.bombs or {}) do
        if M.is_incomplete_mlb_bomb(c, ball_star, target_level) then targets[#targets + 1] = c end
    end
    table.sort(targets, function(a, b)
        if a.level ~= b.level then return a.level > b.level end
        return id_less(a.id, b.id)
    end)
    local materials = {}
    for _, c in ipairs(snapshot.materials or {}) do
        if M.can_use_as_material(c, opts.eat3, opts.eat4) then materials[#materials + 1] = c end
    end
    table.sort(materials, function(a, b)
        if a.rarity ~= b.rarity then return a.rarity > b.rarity end
        return id_less(a.id, b.id)
    end)

    if opts.mode == "fast" then
        local target = targets[1]
        if not target then return stop_step("no_bomb_target") end
        if #materials == 0 then return stop_step("no_material") end
        local ids = {}
        for i = 1, math.min(#materials, M.CRAFT_ESSENCE_RULES.max_materials_per_batch) do
            ids[#ids + 1] = materials[i].id
        end
        return {
            action = "feed_direct",
            target_id = target.id,
            material_ids = ids,
            reason = "fast_feed_raw_low_rarity_materials",
        }
    end

    local completed = snapshot.completed_bombs
    if completed == nil then
        completed = 0
        for _, c in ipairs(snapshot.bombs or {}) do
            if M.is_completed_bomb(c) then completed = completed + 1 end
        end
    end
    if completed >= M.CRAFT_ESSENCE_RULES.qp_efficient_bomb_count then
        return { action = "complete", material_ids = {}, reason = "qp_efficient_targets_complete" }
    end

    local target = targets[1]
    if not target then
        local group = M.find_base_build_group(snapshot.materials)
        if group then
            local ids = {}
            for i, c in ipairs(group) do ids[i] = c.id end
            return {
                action = "build_base",
                material_ids = ids,
                reason = "no_bomb_target_build_locked_base",
            }
        end
        return stop_step("no_bomb_target")
    end

    local packets = {}
    for _, c in ipairs(snapshot.packets or {}) do
        if M.is_exp_packet_material(c) then packets[#packets + 1] = c end
    end
    table.sort(packets, function(a, b)
        if a.level ~= b.level then return a.level > b.level end
        if a.max_level ~= b.max_level then return a.max_level > b.max_level end
        return id_less(a.id, b.id)
    end)
    if #packets > 0 then
        local ids = {}
        for i = 1, math.min(#packets, M.CRAFT_ESSENCE_RULES.max_materials_per_batch) do
            ids[#ids + 1] = packets[i].id
        end
        return {
            action = "feed_packet",
            target_id = target.id,
            material_ids = ids,
            reason = "feed_existing_exp_packets",
        }
    end

    if #materials == 0 then return stop_step("no_material") end
    local pair = M.find_packet_pair(snapshot.materials)
    if pair then
        return {
            action = "make_packet",
            material_ids = pair,
            reason = "make_exp_packet_before_transfer",
        }
    end
    return stop_step("no_packet_material")
end

--- 日常清理批数换算：每批最多释放 perBatchFreedEstimate 格，截断到 maxBatches。
function M.compute_relief_batches(free_slots, target_free_slots, max_batches, per_batch)
    if per_batch == nil then per_batch = M.CRAFT_ESSENCE_RULES.per_batch_freed_estimate end
    local gap = math.max(0, target_free_slots - free_slots)
    if gap <= 0 or max_batches <= 0 then return 0 end
    local per = per_batch > 0 and per_batch or 19
    return opts_mod.clamp(math.ceil(gap / per), 0, max_batches)
end

-- ---------------------------------------------------------------------------
-- 页面常量（实机 MuMu 国服 1280×720 校准；ROI 仅局部，禁止全屏）
-- ---------------------------------------------------------------------------

M.CRAFT_ESSENCE_TMPL = {
    -- 导航/页面
    ce_up_bar = "craft_essence/ce_up_bar",
    page_title = "craft_essence/page_title",
    material_title = "craft_essence/material_title",
    list_mark = "craft_essence/list_mark",
    detail_close = "craft_essence/detail_close",
    lock_on = "craft_essence/lock_on",
    lock_off = "craft_essence/lock_off",
    -- 底卡/素材详情
    card_empty_a = "craft_essence/card_empty_a",
    card_empty_b = "craft_essence/card_empty_b",
    card_marked = "craft_essence/card_marked",
    -- 强化页
    recommend_btn = "craft_essence/recommend_btn",
    recommend_title = "craft_essence/recommend_title",
    recommend_close = "craft_essence/recommend_close",
    recommend_execute = "enhance/recommend_execute",
    recommend_empty = "craft_essence/recommend_empty",
    auto_toggle_off = "enhance/auto_toggle_off",
    auto_toggle_on = "enhance/auto_toggle_on",
    upgrade_btn = "craft_essence/upgrade_btn",
    clear_btn = "craft_essence/clear_btn",
    decide_btn = "craft_essence/decide_btn",
    decide_alt = "craft_essence/decide_alt",
    confirm_cancel = "craft_essence/confirm_cancel",
    warn_slider_locked = "craft_essence/warn_slider_locked",
    warn_slider_unlocked = "craft_essence/warn_slider_unlocked",
    warn_decide = "craft_essence/warn_decide",
    warn_cancel = "craft_essence/warn_cancel",
    no_material = "craft_essence/no_material",
    -- 复用
    slot_mark = "enhance/slot_mark",
    clear_all = "enhance/clear_all",
    back_menu = "enhance/back_menu_btn",
    reselect = "enhance/reselect_btn",
    interface_mark = "enhance/interface_mark",
    close_btn = "enhance/close_btn",
    filter_active = "enhance/filter_btn_active",
    filter_blue = "inventory/filter_btn_blue",
    filter_decide = "enhance/filter_decide",
    filter_reset = "enhance/filter_reset",
    star1_off = "giftbox/1星未选中",
    star2_off = "giftbox/2星未选中",
    star1_on = "craft_essence/star1_selected",
    star2_on = "craft_essence/star2_selected",
    popup_close_text = "popup/close_text",
    ce_full_title = "grand/ce_full_title",
    scroll_bottom = "craft_essence/scroll_bottom",
    high_star_confirm = "craft_essence/high_star_confirm",
}

M.CRAFT_ESSENCE_ROI = {
    -- 合成页入口（MaaFgo 搓丸子-制作一轮）
    ce_up_bar = { x = 700, y = 350, w = 500, h = 220 },
    -- 标题/入口
    page_title = { x = 740, y = 0, w = 540, h = 90 },
    material_title = { x = 165, y = 0, w = 470, h = 78 },
    -- 列表左侧标志/按钮
    list_mark = { x = 0, y = 300, w = 90, h = 115 },
    header_count = { x = 30, y = 95, w = 380, h = 62 },
    filter_btn = { x = 860, y = 85, w = 210, h = 85 },
    filter_bottom_bar = { x = 0, y = 580, w = 1280, h = 130 },
    filter_reset = { x = 80, y = 590, w = 320, h = 115 },
    filter_decide = { x = 900, y = 590, w = 340, h = 115 },
    star_row = { x = 180, y = 190, w = 1000, h = 120 },
    -- 星级按钮列搜索窗：上下覆盖面板滚动偏移（底卡列表 y≈223，素材列表 y≈148）
    star1_off = { x = 930, y = 100, w = 200, h = 330 },
    star2_off = { x = 740, y = 100, w = 190, h = 330 },
    star1_on = { x = 930, y = 100, w = 200, h = 330 },
    star2_on = { x = 740, y = 100, w = 190, h = 330 },
    -- 底卡列表（左面板）
    base_panel_plus = { x = 77, y = 293, w = 240, h = 216 },
    base_back_menu = { x = 0, y = 0, w = 260, h = 110 },
    reselect = { x = 180, y = 0, w = 160, h = 100 },
    base_preview_center = { x = 180, y = 300, w = 1, h = 1 },
    -- 强化页材料槽/推荐/清除/强化
    slot_mark = { x = 380, y = 180, w = 890, h = 430 },
    recommend_btn = { x = 1020, y = 135, w = 180, h = 50 },
    clear_btn = { x = 1140, y = 135, w = 140, h = 55 },
    upgrade_btn = { x = 1000, y = 610, w = 280, h = 110 },
    -- 动态 OCR（强化页）
    level_banner = { x = 396, y = 444, w = 210, h = 58 },
    level_tight = { x = 460, y = 432, w = 150, h = 52 },
    remain_exp = { x = 660, y = 459, w = 170, h = 34 },
    qp_cost = { x = 700, y = 628, w = 190, h = 44 },
    -- 推荐弹窗
    recommend_title = { x = 520, y = 30, w = 250, h = 56 },
    recommend_close = { x = 740, y = 600, w = 170, h = 70 },
    recommend_execute = { x = 900, y = 590, w = 300, h = 110 },
    auto_toggle = { x = 720, y = 470, w = 180, h = 120 },
    recommend_empty = { x = 380, y = 230, w = 520, h = 320 },
    popup_close_center = { x = 400, y = 480, w = 480, h = 200 },
    -- 强化二次确认弹窗（国服实拍：标题/取消/决定/费用）
    confirm_title = { x = 520, y = 100, w = 260, h = 70 },
    confirm_cancel = { x = 300, y = 550, w = 300, h = 80 },
    confirm_decide = { x = 680, y = 545, w = 320, h = 90 },
    confirm_cost = { x = 620, y = 365, w = 200, h = 50 },
    result_tap_hint = { x = 440, y = 620, w = 400, h = 90 },
    -- 已强化素材「灵基确认」滑块弹窗（国服实拍）
    upgraded_warning = { x = 440, y = 10, w = 420, h = 80 },
    warn_slider = { x = 300, y = 460, w = 700, h = 130 },
    warn_decide = { x = 680, y = 560, w = 330, h = 110 },
    warn_cancel = { x = 300, y = 560, w = 320, h = 110 },
    -- 素材选择页
    material_count = { x = 560, y = 100, w = 150, h = 52 },
    clear_all = { x = 1020, y = 150, w = 260, h = 100 },
    material_decide = { x = 1000, y = 610, w = 280, h = 110 },
    -- 详情预览
    detail_lock = { x = 0, y = 120, w = 90, h = 110 },
    detail_name = { x = 1030, y = 0, w = 250, h = 115 },
    detail_level = { x = 700, y = 235, w = 300, h = 75 },
    detail_close = { x = 0, y = 0, w = 120, h = 100 },
    detail_marked = { x = 0, y = 270, w = 100, h = 240 },
    -- 满包弹窗
    ce_full_title = { x = 400, y = 120, w = 480, h = 100 },
    ce_full_close = { x = 450, y = 480, w = 380, h = 200 },
}

M.CRAFT_ESSENCE_TH = {
    ui = 0.08,
    entry = 0.05,
    page_title = 0.02,
    material_title = 0.006,
    filter_blue = 0.05,
    filter_active = 0.05,
    filter_text = 0.05,
    star_on = 0.08,
    star_off = 0.05,
    list_mark = 0.06,
    detail_lock = 0.06,
    detail_close = 0.05,
    recommend_btn = 0.05,
    recommend_title = 0.004,
    recommend_close = 0.06,
    recommend_execute = 0.18,
    recommend_empty = 0.003,
    auto_toggle = 0.05,
    upgrade_btn = 0.15,
    clear_btn = 0.05,
    confirm_title = 0.05,
    confirm_cancel = 0.05,
    upgraded_warning = 0.05,
    warn_slider = 0.03,
    warn_decide = 0.05,
    warn_cancel = 0.05,
    decide = 0.14,
    no_material = 0.08,
    close_btn = 0.14,
    back_menu = 0.05,
    reselect = 0.14,
    interface_mark = 0.08,
    slot_mark = 0.08,
    clear_all = 0.08,
    ce_full = 0.06,
    popup_close = 0.15,
}

--- 列表 7 列 × 4 行网格（1280×720）。前 3 行完整可见；第 4 行底部略贴边，中心仍可点。
M.CRAFT_GRID = {
    xs = { 74, 207, 341, 474, 607, 741, 874 },
    ys = { 190, 332, 474, 616 },
    w = 117,
    h = 128,
    header_h = 38,
}

function M.grid_cell_rect(row, col)
    local y = M.CRAFT_GRID.ys[row + 1]
    local x = M.CRAFT_GRID.xs[col + 1]
    -- 第 4 行底部贴屏幕下沿（616+128=744）：模板匹配/ROI 必须裁剪到 720 内，否则 invalid roi。
    local h = math.max(1, math.min(M.CRAFT_GRID.h, 720 - y))
    return { x = x, y = y, w = M.CRAFT_GRID.w, h = h }
end

function M.grid_cell_center(row, col)
    local r = M.grid_cell_rect(row, col)
    return { x = r.x + math.floor(r.w / 2), y = r.y + math.floor(r.h / 2) }
end

function M.grid_cell_header_roi(row, col)
    local r = M.grid_cell_rect(row, col)
    return { x = r.x, y = r.y, w = r.w, h = M.CRAFT_GRID.header_h }
end

return M
