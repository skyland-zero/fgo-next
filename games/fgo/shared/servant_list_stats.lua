-- 列表直读从者数值（等级/牵绊等级/宝具等级）的纯逻辑与检查点 v2（平移 flows/_shared/servant_list_stats.ts）。
-- 不依赖模板/OCR/native；供 bag_scan 合并三趟排序扫描结果与断点续扫。
-- 输入 PageHitInfo 兼容 native 字段 (collection_no / label_ok / level_cap / bond_level / np_level)
-- 与 Lua snake_case / TS camelCase 别名；输出条目字段统一 snake_case。

local json = require("shared.json")

local M = {}

M.STAT_MODES = { "level", "bond", "np" }

local function is_finite_number(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function as_finite_int(v)
    if not is_finite_number(v) then return nil end
    if v >= 0 then return math.floor(v) end
    return math.ceil(v)
end

local function get_alias(t, ...)
    if type(t) ~= "table" or t == json.null then return nil end
    local n = select("#", ...)
    for i = 1, n do
        local k = select(i, ...)
        local v = t[k]
        if v ~= nil and v ~= json.null then return v end
    end
    return nil
end

function M.empty_stat_checkpoint()
    return { version = 2, modes = { level = false, bond = false, np = false }, entries = {} }
end

function M.load_stat_checkpoint(raw)
    local cp = M.empty_stat_checkpoint()
    if raw == nil or raw == json.null or raw == "" then
        return { cp = cp, entries = 0, legacy_ignored = false }
    end
    local parsed = nil
    if type(raw) == "string" then
        local v, err = json.decode(raw)
        if v == nil then
            if err then return { cp = cp, entries = 0, legacy_ignored = false } end
            return { cp = cp, entries = 0, legacy_ignored = false }
        end
        parsed = v
    elseif type(raw) == "table" then
        parsed = raw
    else
        return { cp = cp, entries = 0, legacy_ignored = false }
    end
    if parsed == nil or parsed == json.null or type(parsed) ~= "table" then
        return { cp = cp, entries = 0, legacy_ignored = false }
    end
    if parsed.version ~= 2 then
        return { cp = cp, entries = 0, legacy_ignored = true }
    end
    local modes = parsed.modes
    if type(modes) == "table" and modes ~= json.null then
        cp.modes.level = modes.level == true
        cp.modes.bond = modes.bond == true
        cp.modes.np = modes.np == true
    end
    local raw_entries = parsed.entries
    if type(raw_entries) == "table" and raw_entries ~= json.null then
        for id, v in pairs(raw_entries) do
            if type(id) == "string" and id ~= "" and type(v) == "table" and v ~= json.null then
                local o = v
                local e = {
                    id = id,
                    collection_no = as_finite_int(o.collection_no) or 0,
                    name = type(o.name) == "string" and o.name or "",
                    class = type(o.class) == "string" and o.class or "",
                    rarity = as_finite_int(o.rarity) or 0,
                    copies = math.max(0, as_finite_int(o.copies) or 0),
                    score = is_finite_number(o.score) and o.score or 0,
                    template = type(o.template) == "string" and o.template or "",
                }
                local lv = as_finite_int(o.level)
                local lv_cap = as_finite_int(o.level_cap)
                local bond = as_finite_int(o.bond_level)
                local np = as_finite_int(o.np_level)
                if lv ~= nil and lv > 0 then e.level = lv end
                if lv_cap ~= nil and lv_cap > 0 then e.level_cap = lv_cap end
                if bond ~= nil and bond >= 0 then e.bond_level = bond end
                if np ~= nil and np > 0 then e.np_level = np end
                cp.entries[id] = e
            end
        end
    end
    local count = 0
    for _ in pairs(cp.entries) do count = count + 1 end
    return { cp = cp, entries = count, legacy_ignored = false }
end

function M.merge_labeled_hit(entries, hit, mode)
    if type(hit) ~= "table" or hit == json.null then return false end
    local id = get_alias(hit, "id")
    if type(id) ~= "string" or id == "" then return false end
    if get_alias(hit, "label_ok", "labelOk") ~= true then return false end
    local e = entries[id]
    if e == nil then
        e = {
            id = id,
            collection_no = get_alias(hit, "collection_no", "collectionNo") or 0,
            name = get_alias(hit, "name") or "",
            class = get_alias(hit, "class_name", "className", "class") or "",
            rarity = get_alias(hit, "rarity") or 0,
            copies = 0,
            score = get_alias(hit, "score") or 0,
            template = get_alias(hit, "template") or "",
        }
        entries[id] = e
    end
    if mode == "level" then
        local lv = get_alias(hit, "level")
        local cap = get_alias(hit, "level_cap", "levelCap")
        if type(lv) ~= "number" or type(cap) ~= "number" then return false end
        local cur_lv = e.level
        if cur_lv == nil or cur_lv == json.null then cur_lv = 0 end
        local cur_cap = e.level_cap
        if cur_cap == nil or cur_cap == json.null then cur_cap = 0 end
        e.level = math.max(cur_lv, lv)
        e.level_cap = math.max(cur_cap, cap)
        return true
    end
    if mode == "bond" then
        local bond = get_alias(hit, "bond_level", "bondLevel")
        if type(bond) ~= "number" then return false end
        local cur = e.bond_level
        if cur == nil or cur == json.null then cur = 0 end
        e.bond_level = math.max(cur, bond)
        return true
    end
    local np = get_alias(hit, "np_level", "npLevel")
    if type(np) ~= "number" then return false end
    local cur = e.np_level
    if cur == nil or cur == json.null then cur = 0 end
    e.np_level = math.max(cur, np)
    return true
end

function M.entry_complete(e)
    if type(e) ~= "table" or e == json.null then return false end
    return type(e.level) == "number" and e.level >= 1 and e.level <= 120
        and type(e.level_cap) == "number" and e.level_cap >= 1 and e.level_cap <= 120
        and e.level <= e.level_cap
        and type(e.bond_level) == "number" and e.bond_level >= 0 and e.bond_level <= 15
        and type(e.np_level) == "number" and e.np_level >= 1 and e.np_level <= 5
end

function M.has_mode_value(e, mode)
    if type(e) ~= "table" or e == json.null then return false end
    if mode == "level" then
        return type(e.level) == "number" and type(e.level_cap) == "number"
    end
    if mode == "bond" then
        return type(e.bond_level) == "number"
    end
    return type(e.np_level) == "number"
end

return M
