-- 战斗指令与策略校验（字段白名单/类型/范围契约）。
-- 字段白名单/类型/范围校验失败返回 nil, err（调用方 fail-closed，保留当前指令）。

local json = require("shared.json")

local M = {}

M.TARGET_MODES = {
    auto = true,
    multi_class_sweep = true,
    adds_first = true,
    focus_boss_first = true,
    rush_break = true,
    stall_survive = true,
}

M.BOOL_FIELDS = {
    "force_safe",
    "prefer_arts_charge",
    "no_wave_hold",
    "allow_support_np",
    "detect_immortal_boss",
    "focus_danger_np",
    "avoid_aoe_when_adds",
    "focus_immortal_for_guts",
    "prefer_same_color_chain",
    "protect_support",
    "protect_shielder",
    "support_main_dps",
    "disable_order_change",
    "stagger_aoe_np",
    "boss_copies_last_buff",
    "avoid_buff_skills",
    "disable_master_skills",
    "buff_remove_on_boss",
    "sync_buff_with_np",
    "no_easy_kill_skip",
    "skip_copyable_buff",
    "prefer_stripper",
    "no_revive",
}

local BOOL_KEY = {}
for _, k in ipairs(M.BOOL_FIELDS) do BOOL_KEY[k] = true end

M.DIRECTIVE_KEYS = {
    "target_mode",
    "max_skills_per_turn",
    "hold_np_turns",
    "boss_charge_per_turn",
    "enemy_bars_total",
    "enemy_phase",
    "card_combo",
    "limited_mystic_code",
    "name_priority",
}
for _, k in ipairs(M.BOOL_FIELDS) do M.DIRECTIVE_KEYS[#M.DIRECTIVE_KEYS + 1] = k end

local DIRECTIVE_KEY = {}
for _, k in ipairs(M.DIRECTIVE_KEYS) do DIRECTIVE_KEY[k] = true end

-- 策略规则默认值。
M.DEFAULTS = {
    category = "general",
    name = "",
    target_mode = "auto",
    force_safe = true,
    prefer_arts_charge = false,
    no_wave_hold = false,
    allow_support_np = false,
    detect_immortal_boss = false,
    focus_danger_np = false,
    avoid_aoe_when_adds = false,
    focus_immortal_for_guts = false,
    prefer_same_color_chain = false,
    protect_support = false,
    protect_shielder = false,
    support_main_dps = false,
    disable_order_change = false,
    stagger_aoe_np = false,
    boss_copies_last_buff = false,
    max_skills_per_turn = 0,
    hold_np_turns = 0,
    avoid_buff_skills = false,
    disable_master_skills = false,
    buff_remove_on_boss = false,
    sync_buff_with_np = false,
    no_easy_kill_skip = false,
    skip_copyable_buff = false,
    prefer_stripper = false,
    no_revive = false,
    boss_charge_per_turn = 1,
    enemy_bars_total = 0,
    enemy_phase = 0,
    card_combo = "",
    limited_mystic_code = "",
    support_servant_id = 0,
    support_template = "",
    support_force_npc = false,
    formation_skip = false,
    status = "",
    source = "",
    notes = "",
}

local MAX_FORMATION_SLOTS = 5
local MAX_FORMATION_ID_LEN = 24
local MAX_NAME_PRIORITY = 16

local function is_null(v)
    return v == nil or v == json.null
end

local function is_int(v)
    return type(v) == "number" and v == math.floor(v) and v == v and v ~= math.huge and v ~= -math.huge
end

local function is_string(v)
    return type(v) == "string"
end

local function is_bool(v)
    return type(v) == "boolean"
end

--- 判断是否为 1..n 纯数组表（无其他键）。
local function is_sequence(t)
    if type(t) ~= "table" then return false end
    local n = #t
    local count = 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k > n or math.floor(k) ~= k then return false end
        count = count + 1
    end
    return count == n
end

M.is_sequence = is_sequence

local function is_array_table(v)
    if type(v) ~= "table" then return false end
    local mt = getmetatable(v)
    if mt == json.array_mt then return true end
    if mt == json.object_mt then return false end
    if next(v) == nil then return true end
    return is_sequence(v)
end

local function is_object_table(v)
    if type(v) ~= "table" then return false end
    local mt = getmetatable(v)
    if mt == json.object_mt then return true end
    if mt == json.array_mt then return false end
    if next(v) == nil then return true end
    return not is_sequence(v)
end

local function clone_array(v)
    if type(v) == "table" and is_sequence(v) then
        local out = {}
        for i = 1, #v do out[i] = v[i] end
        return out
    end
    return {}
end

local function is_card_combo(s)
    if type(s) ~= "string" or #s ~= 3 then return false end
    for i = 1, 3 do
        local b = string.byte(s, i)
        if b < 48 or b > 50 then return false end
    end
    return true
end

local function is_formation_id(s)
    if type(s) ~= "string" or #s == 0 or #s > MAX_FORMATION_ID_LEN then return false end
    for i = 1, #s do
        local b = string.byte(s, i)
        if b < 48 or b > 57 then return false end
    end
    return true
end

local function parse_string_array(v, field, non_empty_items, max_items)
    if not is_array_table(v) or not is_sequence(v) then return nil, field .. " 必须是字符串数组" end
    if #v > max_items then return nil, field .. " 条目过多" end
    local out = {}
    for i = 1, #v do
        local it = v[i]
        if type(it) ~= "string" then return nil, string.format("%s[%d] 必须是字符串", field, i - 1) end
        if non_empty_items and #it == 0 then return nil, string.format("%s[%d] 不能为空", field, i - 1) end
        if #it > 256 then return nil, string.format("%s[%d] 过长", field, i - 1) end
        out[i] = it
    end
    return out
end

--- 按键排序以保证报错确定性。
local function sorted_keys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

--- 校验单个指令字段写入 out；allow_null 为 true 时 null 表示“不覆盖”。
local function apply_directive_field(out, key, val, allow_null)
    if is_null(val) then
        if not allow_null then return false, key .. " 不能为 null" end
        if DIRECTIVE_KEY[key] then return true, nil end
        return false, nil
    end
    if key == "target_mode" then
        if type(val) ~= "string" then return false, "target_mode 必须是字符串" end
        if not M.TARGET_MODES[val] then return false, "target_mode 非法: " .. val end
        out.target_mode = val
        return true, nil
    end
    if type(val) == "boolean" and BOOL_KEY[key] then
        out[key] = val
        return true, nil
    end
    if key == "max_skills_per_turn" or key == "hold_np_turns" then
        if not is_int(val) or val < 0 or val > 255 then return false, key .. " 必须是 0..255 整数" end
        out[key] = val
        return true, nil
    end
    if key == "boss_charge_per_turn" then
        if not is_int(val) or val < 0 or val > 5 then return false, "boss_charge_per_turn 必须是 0..5 整数" end
        out[key] = val
        return true, nil
    end
    if key == "enemy_bars_total" then
        if not is_int(val) or val < 0 or val > 12 then return false, "enemy_bars_total 必须是 0..12 整数" end
        out[key] = val
        return true, nil
    end
    if key == "enemy_phase" then
        if not is_int(val) or val < 0 or val > 7 then return false, "enemy_phase 必须是 0..7 整数" end
        out[key] = val
        return true, nil
    end
    if key == "card_combo" then
        if type(val) ~= "string" then return false, "card_combo 必须是字符串" end
        if #val ~= 0 and not is_card_combo(val) then return false, "card_combo 必须是 3 位 0..2 色序或空串" end
        out.card_combo = val
        return true, nil
    end
    if key == "limited_mystic_code" then
        if type(val) ~= "string" then return false, "limited_mystic_code 必须是字符串" end
        if #val ~= 0 and val ~= "ares" then return false, "limited_mystic_code 仅支持 ares 或空串" end
        out.limited_mystic_code = val
        return true, nil
    end
    if key == "name_priority" then
        local arr, aerr = parse_string_array(val, "name_priority", true, MAX_NAME_PRIORITY)
        if not arr then return false, aerr end
        out.name_priority = arr
        return true, nil
    end
    if BOOL_KEY[key] then return false, key .. " 必须是 bool" end
    return false, nil
end

--- 解析/校验 hook 返回的 patch（null 字段非法）。
function M.validate_patch(patch)
    if not is_object_table(patch) then
        return nil, "patch 必须是对象"
    end
    local p = {}
    for _, k in ipairs(sorted_keys(patch)) do
        if type(k) ~= "string" then return nil, "patch 含未知字段 " .. tostring(k) end
        local handled, err = apply_directive_field(p, k, patch[k], false)
        if not handled then
            if err then return nil, err end
            return nil, "patch 含未知字段 " .. k
        end
    end
    return p
end

local function set_if_changed_bool(d, key, v)
    if v ~= nil and d[key] ~= v then
        d[key] = v
        return true
    end
    return false
end

local function list_eq(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end

--- 将 patch 原子合并进指令；返回是否有实际字段变化。
function M.apply_patch(d, p)
    local changed = false
    if p.target_mode ~= nil and d.target_mode ~= p.target_mode then
        d.target_mode = p.target_mode
        changed = true
    end
    for _, k in ipairs(M.BOOL_FIELDS) do
        if set_if_changed_bool(d, k, p[k]) then changed = true end
    end
    if set_if_changed_bool(d, "max_skills_per_turn", p.max_skills_per_turn) then changed = true end
    if set_if_changed_bool(d, "hold_np_turns", p.hold_np_turns) then changed = true end
    if set_if_changed_bool(d, "boss_charge_per_turn", p.boss_charge_per_turn) then changed = true end
    if set_if_changed_bool(d, "enemy_bars_total", p.enemy_bars_total) then changed = true end
    if set_if_changed_bool(d, "enemy_phase", p.enemy_phase) then changed = true end
    if p.card_combo ~= nil and d.card_combo ~= p.card_combo then
        d.card_combo = p.card_combo
        changed = true
    end
    if p.limited_mystic_code ~= nil and d.limited_mystic_code ~= p.limited_mystic_code then
        d.limited_mystic_code = p.limited_mystic_code
        changed = true
    end
    if p.name_priority ~= nil then
        if not list_eq(d.name_priority or {}, p.name_priority) then
            d.name_priority = p.name_priority
            changed = true
        end
    end
    return changed
end

--- normalize：只保留 DEFAULTS + keys/name_priority/variants/stage_overrides/formation/hooks。
-- 注意：formation_tiers 等非 DEFAULTS 字段被丢弃（由构建期攻略数据另行消费）。
function M.normalize(s, bundle_category)
    if type(s) ~= "table" or is_null(s) then return nil end
    local o = {}
    o.id = type(s.id) == "string" and s.id or ""
    for k, def in pairs(M.DEFAULTS) do
        if s[k] == nil or s[k] == json.null then
            o[k] = def
        else
            o[k] = s[k]
        end
    end
    if (s.category == nil or s.category == json.null) and bundle_category and #bundle_category > 0 then
        o.category = bundle_category
    end
    o.keys = clone_array(s.keys)
    o.name_priority = clone_array(s.name_priority)
    if type(s.variants) == "table" and is_sequence(s.variants) then o.variants = s.variants else o.variants = {} end
    if type(s.stage_overrides) == "table" and is_sequence(s.stage_overrides) then o.stage_overrides = s.stage_overrides else o.stage_overrides = {} end
    o.formation = nil
    if s.formation ~= nil and s.formation ~= json.null and type(s.formation) == "table" then
        local f = s.formation
        o.formation = {
            servants = clone_array(f.servants),
            equips = clone_array(f.equips),
            noSupport = f.noSupport == true,
        }
    end
    o.hooks = {
        onBattleStart = type(s.onBattleStart) == "function",
        onWaveStart = type(s.onWaveStart) == "function",
        onTurn = type(s.onTurn) == "function",
    }
    return o
end

local function parse_formation(v)
    if is_null(v) then return {}, nil end
    if not is_object_table(v) then return nil, "formation 必须是对象或 null" end
    local servants_v = v.servants
    if servants_v == nil then return nil, "formation.servants 缺失" end
    if not is_array_table(servants_v) or not is_sequence(servants_v) or #servants_v > MAX_FORMATION_SLOTS then
        return nil, "formation.servants 必须是最多 5 个 ID 的数组"
    end
    local servants = {}
    for i = 1, #servants_v do
        if not is_formation_id(servants_v[i]) then
            return nil, string.format("formation.servants[%d] 非法 ID", i - 1)
        end
        servants[i] = servants_v[i]
    end
    local equips = {}
    if v.equips ~= nil and v.equips ~= json.null then
        local eqv = v.equips
        if type(eqv) ~= "table" or not is_array_table(eqv) or not is_sequence(eqv) or #eqv > MAX_FORMATION_SLOTS then
            return nil, "formation.equips 必须是最多 5 个 ID 的数组"
        end
        for i = 1, #eqv do
            if not is_formation_id(eqv[i]) then
                return nil, string.format("formation.equips[%d] 非法 ID", i - 1)
            end
            equips[i] = eqv[i]
        end
    end
    local no_support = false
    if v.noSupport ~= nil and v.noSupport ~= json.null then
        if type(v.noSupport) ~= "boolean" then return nil, "formation.noSupport 必须是 bool" end
        no_support = v.noSupport
    end
    for _, k in ipairs(sorted_keys(v)) do
        if k ~= "servants" and k ~= "equips" and k ~= "noSupport" then
            return nil, "formation 含未知字段 " .. tostring(k)
        end
    end
    return { servants = servants, equips = equips, no_support = no_support }, nil
end

local function parse_variant(v)
    if not is_object_table(v) then return nil, "variants 数组元素必须是对象" end
    local out = {}
    local p = {}
    for _, k in ipairs(sorted_keys(v)) do
        local val = v[k]
        if k == "min_enemy_hp" or k == "max_enemy_hp" then
            if not is_int(val) or val < 0 then return nil, k .. " 必须是 >=0 整数" end
            out[k] = val
        elseif k == "min_enemies" or k == "max_enemies" then
            if not is_int(val) or val < 0 or val > 6 then return nil, k .. " 必须是 0..6 整数" end
            out[k] = val
        elseif k == "name" then
            if type(val) ~= "string" then return nil, "variant.name 必须是字符串" end
            out.name = val
        elseif k == "guide_id" then
            if type(val) ~= "string" then return nil, "variant.guide_id 必须是字符串" end
            out.guide_id = val
        elseif k == "target_mode" then
            if is_null(val) then
                -- 保持未设置
            else
                if type(val) ~= "string" then return nil, "variant.target_mode 必须是字符串" end
                if not M.TARGET_MODES[val] then return nil, "variant.target_mode 非法" end
                out.target_mode = val
            end
        else
            local handled, err = apply_directive_field(p, k, val, true)
            if not handled then
                if err then return nil, err end
                return nil, "variants 含未知字段 " .. tostring(k)
            end
        end
    end
    for _, k in ipairs(M.BOOL_FIELDS) do out[k] = p[k] end
    out.max_skills_per_turn = p.max_skills_per_turn
    out.hold_np_turns = p.hold_np_turns
    out.boss_charge_per_turn = p.boss_charge_per_turn
    out.enemy_bars_total = p.enemy_bars_total
    out.enemy_phase = p.enemy_phase
    out.card_combo = p.card_combo
    out.limited_mystic_code = p.limited_mystic_code
    return out, nil
end

local function parse_stage_override(v)
    if not is_object_table(v) then return nil, "stage_overrides 数组元素必须是对象" end
    local out = {}
    local p = {}
    local stage_set = false
    local mode_set = false
    for _, k in ipairs(sorted_keys(v)) do
        local val = v[k]
        if k == "stage" then
            if not is_int(val) or val <= 0 then return nil, "stage_overrides.stage 必须是 >0 整数" end
            out.stage = val
            stage_set = true
        elseif k == "target_mode" then
            if is_null(val) then
                out.target_mode = "auto"
                mode_set = true
            else
                if type(val) ~= "string" then return nil, "stage_overrides.target_mode 必须是字符串" end
                if not M.TARGET_MODES[val] then return nil, "stage_overrides.target_mode 非法" end
                out.target_mode = val
                mode_set = true
            end
        else
            local handled, err = apply_directive_field(p, k, val, true)
            if not handled then
                if err then return nil, err end
                return nil, "stage_overrides 含未知字段 " .. tostring(k)
            end
        end
    end
    if not stage_set then return nil, "stage_overrides 缺少 stage" end
    if not mode_set then out.target_mode = "auto" end
    for _, k in ipairs(M.BOOL_FIELDS) do out[k] = p[k] end
    out.max_skills_per_turn = p.max_skills_per_turn
    out.hold_np_turns = p.hold_np_turns
    out.boss_charge_per_turn = p.boss_charge_per_turn
    out.enemy_bars_total = p.enemy_bars_total
    out.enemy_phase = p.enemy_phase
    out.card_combo = p.card_combo
    return out, nil
end

--- 解析/校验已归一化的规则对象（与 strategy_types.parseRule 对齐）。
function M.validate_rule(val)
    if not is_object_table(val) then return nil, "matched 必须是对象" end
    local out = {}
    local r = {
        category = "",
        keys = {},
        name = "",
        target_mode = "auto",
        force_safe = true,
        prefer_arts_charge = false,
        no_wave_hold = false,
        allow_support_np = false,
        detect_immortal_boss = false,
        focus_danger_np = false,
        avoid_aoe_when_adds = false,
        focus_immortal_for_guts = false,
        prefer_same_color_chain = false,
        protect_support = false,
        protect_shielder = false,
        support_main_dps = false,
        disable_order_change = false,
        stagger_aoe_np = false,
        boss_copies_last_buff = false,
        max_skills_per_turn = 0,
        hold_np_turns = 0,
        avoid_buff_skills = false,
        disable_master_skills = false,
        buff_remove_on_boss = false,
        sync_buff_with_np = false,
        card_combo = "",
        limited_mystic_code = "",
        name_priority = {},
        support_servant_id = 0,
        support_template = "",
        support_force_npc = false,
        variants = {},
        stage_overrides = {},
        formation = {},
        formation_skip = false,
        status = "",
        source = "",
        notes = "",
    }
    local hooks = { on_battle_start = false, on_wave_start = false, on_turn = false }
    for _, k in ipairs(sorted_keys(val)) do
        local v = val[k]
        if k == "id" then
            if type(v) ~= "string" or #v == 0 then return nil, "id 必须是非空字符串" end
            out.id = v
        elseif k == "hooks" then
            if is_null(v) then
                -- 保持全 false
            else
                if not is_object_table(v) then return nil, "hooks 必须是对象" end
                for hk, hv in pairs(v) do
                    if type(hv) ~= "boolean" then return nil, "hooks." .. tostring(hk) .. " 必须是 bool" end
                    if hk == "onBattleStart" then hooks.on_battle_start = hv
                    elseif hk == "onWaveStart" then hooks.on_wave_start = hv
                    elseif hk == "onTurn" then hooks.on_turn = hv
                    else return nil, "hooks 含未知字段 " .. tostring(hk) end
                end
            end
        elseif k == "keys" then
            local arr, err = parse_string_array(v, "keys", true, 64)
            if not arr then return nil, err end
            r.keys = arr
        elseif k == "name_priority" then
            local arr, err = parse_string_array(v, "name_priority", true, MAX_NAME_PRIORITY)
            if not arr then return nil, err end
            r.name_priority = arr
        elseif k == "target_mode" then
            if type(v) ~= "string" then return nil, "target_mode 必须是字符串" end
            if not M.TARGET_MODES[v] then return nil, "target_mode 非法" end
            r.target_mode = v
        elseif k == "card_combo" then
            if type(v) ~= "string" then return nil, "card_combo 必须是字符串" end
            if #v ~= 0 and not is_card_combo(v) then return nil, "card_combo 非法" end
            r.card_combo = v
        elseif k == "limited_mystic_code" then
            if type(v) ~= "string" then return nil, "limited_mystic_code 必须是字符串" end
            if #v ~= 0 and v ~= "ares" then return nil, "limited_mystic_code 非法" end
            r.limited_mystic_code = v
        elseif k == "max_skills_per_turn" or k == "hold_np_turns" then
            if not is_int(v) or v < 0 or v > 255 then return nil, k .. " 必须是 0..255 整数" end
            r[k] = v
        elseif k == "boss_charge_per_turn" then
            if not is_int(v) or v < 0 or v > 5 then return nil, "boss_charge_per_turn 必须是 0..5 整数" end
            r[k] = v
        elseif k == "enemy_bars_total" then
            if not is_int(v) or v < 0 or v > 12 then return nil, "enemy_bars_total 必须是 0..12 整数" end
            r[k] = v
        elseif k == "enemy_phase" then
            if not is_int(v) or v < 0 or v > 7 then return nil, "enemy_phase 必须是 0..7 整数" end
            r[k] = v
        elseif k == "support_servant_id" then
            if not is_int(v) or v < 0 or v > 2000000000 then return nil, "support_servant_id 非法" end
            r.support_servant_id = v
        elseif k == "variants" then
            if not is_array_table(v) or not is_sequence(v) then return nil, "variants 必须是数组" end
            local arr = {}
            for i = 1, #v do
                local item, err = parse_variant(v[i])
                if not item then return nil, err end
                arr[i] = item
            end
            r.variants = arr
        elseif k == "stage_overrides" then
            if not is_array_table(v) or not is_sequence(v) then return nil, "stage_overrides 必须是数组" end
            local arr = {}
            for i = 1, #v do
                local item, err = parse_stage_override(v[i])
                if not item then return nil, err end
                arr[i] = item
            end
            r.stage_overrides = arr
        elseif k == "formation" then
            local f, err = parse_formation(v)
            if not f then return nil, err end
            r.formation = f
        elseif k == "formation_skip" then
            if type(v) ~= "boolean" then return nil, "formation_skip 必须是 bool" end
            r.formation_skip = v
        elseif k == "support_force_npc" then
            if type(v) ~= "boolean" then return nil, "support_force_npc 必须是 bool" end
            r.support_force_npc = v
        elseif k == "support_template" then
            if type(v) ~= "string" then return nil, "support_template 必须是字符串" end
            r.support_template = v
        elseif BOOL_KEY[k] then
            if type(v) ~= "boolean" then return nil, k .. " 必须是 bool" end
            r[k] = v
        elseif k == "category" or k == "name" or k == "status" or k == "source" or k == "notes" then
            if type(v) ~= "string" then return nil, k .. " 必须是字符串" end
            r[k] = v
        else
            return nil, "规则含未知字段 " .. tostring(k)
        end
    end
    if #r.category == 0 then r.category = "general" end
    out.rule = r
    out.hooks = hooks
    return out, nil
end

--- 默认战斗指令。
function M.new_directive()
    return {
        target_mode = "auto",
        force_safe = false,
        prefer_arts_charge = false,
        no_wave_hold = false,
        allow_support_np = false,
        detect_immortal_boss = false,
        focus_danger_np = false,
        avoid_aoe_when_adds = false,
        focus_immortal_for_guts = false,
        prefer_same_color_chain = false,
        protect_support = false,
        protect_shielder = false,
        support_main_dps = false,
        disable_order_change = false,
        stagger_aoe_np = false,
        boss_copies_last_buff = false,
        max_skills_per_turn = 0,
        hold_np_turns = 0,
        avoid_buff_skills = false,
        disable_master_skills = false,
        buff_remove_on_boss = false,
        sync_buff_with_np = false,
        no_easy_kill_skip = false,
        skip_copyable_buff = false,
        prefer_stripper = false,
        no_revive = false,
        boss_charge_per_turn = 1,
        enemy_bars_total = 0,
        enemy_phase = 0,
        card_combo = "",
        name_priority = {},
        limited_mystic_code = "",
        variants = {},
        stage_overrides = {},
        guide_id = "",
        guide_category = "",
        guide_name = "",
        guide_status = "",
        guide_source = "",
        guide_notes = "",
    }
end

--- 由已匹配攻略 + 是否限编/剧情固定NPC 产出战斗指令（strategy_types.directiveFor）。
function M.directive_for(rule, is_forced_npc)
    if rule then
        local r = rule
        return {
            target_mode = r.target_mode or "auto",
            force_safe = (r.force_safe == true) or is_forced_npc,
            prefer_arts_charge = (r.prefer_arts_charge == true) or is_forced_npc,
            no_wave_hold = r.no_wave_hold == true,
            allow_support_np = (r.allow_support_np == true) or is_forced_npc,
            detect_immortal_boss = (r.detect_immortal_boss == true) or is_forced_npc,
            focus_danger_np = (r.focus_danger_np == true) or is_forced_npc,
            avoid_aoe_when_adds = r.avoid_aoe_when_adds == true,
            focus_immortal_for_guts = r.focus_immortal_for_guts == true,
            prefer_same_color_chain = r.prefer_same_color_chain == true,
            protect_support = r.protect_support == true,
            protect_shielder = r.protect_shielder == true,
            support_main_dps = r.support_main_dps == true,
            disable_order_change = r.disable_order_change == true,
            stagger_aoe_np = r.stagger_aoe_np == true,
            boss_copies_last_buff = r.boss_copies_last_buff == true,
            max_skills_per_turn = r.max_skills_per_turn or 0,
            hold_np_turns = r.hold_np_turns or 0,
            avoid_buff_skills = r.avoid_buff_skills == true,
            disable_master_skills = r.disable_master_skills == true,
            buff_remove_on_boss = r.buff_remove_on_boss == true,
            sync_buff_with_np = r.sync_buff_with_np == true,
            no_easy_kill_skip = r.no_easy_kill_skip == true,
            skip_copyable_buff = r.skip_copyable_buff == true,
            prefer_stripper = r.prefer_stripper == true,
            no_revive = r.no_revive == true,
            boss_charge_per_turn = r.boss_charge_per_turn or 1,
            enemy_bars_total = r.enemy_bars_total or 0,
            enemy_phase = r.enemy_phase or 0,
            card_combo = r.card_combo or "",
            name_priority = r.name_priority or {},
            limited_mystic_code = r.limited_mystic_code or "",
            variants = r.variants or {},
            stage_overrides = r.stage_overrides or {},
            guide_id = r.id or "",
            guide_category = r.category or "",
            guide_name = r.name or "",
            guide_status = r.status or "",
            guide_source = r.source or "",
            guide_notes = r.notes or "",
        }
    end
    if is_forced_npc then
        local d = M.new_directive()
        d.target_mode = "multi_class_sweep"
        d.force_safe = true
        d.prefer_arts_charge = true
        d.no_wave_hold = true
        d.allow_support_np = true
        d.detect_immortal_boss = true
        d.focus_danger_np = true
        d.avoid_aoe_when_adds = false
        d.guide_category = "npc"
        d.guide_name = "限编/强制NPC通用安全策略"
        d.guide_status = "fail_safe"
        d.guide_source = "builtin"
        d.guide_notes = "未命中专项规则时的限编/强制NPC保守兜底"
        return d
    end
    return M.new_directive()
end

-- ------------------------------------------------------------ 阶段/变体纯逻辑

--- 返回首个命中的变体，无则 nil。
function M.match_variant(variants, alive, max_hp)
    -- 与原 resolveVariant 一致：开场 HP 尚未读到（alive==0）不解析变体。
    if alive == 0 then return nil end
    for _, v in ipairs(variants or {}) do
        local ok = true
        if (v.min_enemy_hp or 0) > 0 and max_hp < v.min_enemy_hp then ok = false end
        if ok and (v.max_enemy_hp or 0) > 0 and max_hp > v.max_enemy_hp then ok = false end
        if ok and (v.min_enemies or 0) > 0 and alive < v.min_enemies then ok = false end
        if ok and (v.max_enemies or 0) > 0 and alive > v.max_enemies then ok = false end
        if ok then return v end
    end
    return nil
end

--- 把变体覆盖字段写入指令（仅非 nil 字段；字段集合同 applyVariantOverrides）。
function M.apply_variant(d, v)
    if not v then return end
    if v.target_mode ~= nil then d.target_mode = v.target_mode end
    if v.name ~= nil and v.name ~= "" then d.guide_name = v.name end
    if v.guide_id ~= nil and v.guide_id ~= "" then d.guide_id = v.guide_id end
    local fields = {
        "force_safe", "prefer_arts_charge", "no_wave_hold", "allow_support_np",
        "detect_immortal_boss", "focus_danger_np", "avoid_aoe_when_adds",
        "focus_immortal_for_guts", "prefer_same_color_chain", "protect_support",
        "protect_shielder", "support_main_dps",
        "disable_order_change", "stagger_aoe_np", "boss_copies_last_buff",
        "no_easy_kill_skip", "skip_copyable_buff", "prefer_stripper", "no_revive",
        "boss_charge_per_turn", "enemy_bars_total", "enemy_phase",
        "max_skills_per_turn", "hold_np_turns", "avoid_buff_skills",
        "disable_master_skills", "buff_remove_on_boss", "sync_buff_with_np",
        "card_combo", "limited_mystic_code",
    }
    for _, k in ipairs(fields) do
        if v[k] ~= nil then d[k] = v[k] end
    end
end

--- 查找当前波次的 stage 覆盖项（首个匹配）。
function M.find_stage_override(stage_overrides, stage)
    for _, o in ipairs(stage_overrides or {}) do
        if o.stage == stage then return o end
    end
    return nil
end

--- 套用波次覆盖：target_mode 总被覆盖（缺省 auto），其余仅非 nil 覆盖。
function M.apply_stage_override(d, o)
    if not o then return end
    d.target_mode = o.target_mode or "auto"
    local fields = {
        "force_safe", "prefer_arts_charge", "no_wave_hold", "allow_support_np",
        "detect_immortal_boss", "focus_danger_np", "avoid_aoe_when_adds",
        "focus_immortal_for_guts", "prefer_same_color_chain", "protect_support",
        "protect_shielder", "support_main_dps",
        "disable_order_change", "stagger_aoe_np", "boss_copies_last_buff",
        "no_easy_kill_skip", "skip_copyable_buff", "prefer_stripper", "no_revive",
        "boss_charge_per_turn", "enemy_bars_total", "enemy_phase",
        "max_skills_per_turn", "hold_np_turns", "avoid_buff_skills",
        "disable_master_skills", "buff_remove_on_boss", "sync_buff_with_np",
        "card_combo",
    }
    for _, k in ipairs(fields) do
        if o[k] ~= nil then d[k] = o[k] end
    end
end

--- 计算当前生效指令的纯函数版本。
-- base 为不含有限编自适应的基础指令；opts = { limited_adaptive=bool, stage=int,
-- stage_overrides=表, wave_patch=patch, wave_patch_stage=int }
-- 返回 { directive=新指令表, applied=是否命中 stage 覆盖 }。
function M.stage_directive(base, opts)
    local d = {}
    for k, v in pairs(base) do
        if type(v) == "table" then
            local copy = {}
            for i = 1, #v do copy[i] = v[i] end
            d[k] = copy
        else
            d[k] = v
        end
    end
    local limited = opts.limited_adaptive == true
    if limited then
        d.force_safe = true
        d.prefer_arts_charge = true
        d.no_wave_hold = true
        d.focus_danger_np = true
    end
    local applied = false
    local o = M.find_stage_override(d.stage_overrides, opts.stage)
    if o then
        M.apply_stage_override(d, o)
        applied = true
    end
    if limited and not applied then
        d.force_safe = true
        d.prefer_arts_charge = true
        d.no_wave_hold = true
        d.focus_danger_np = true
    end
    if opts.wave_patch and opts.wave_patch_stage == opts.stage then
        M.apply_patch(d, opts.wave_patch)
    end
    return d, applied
end

return M
