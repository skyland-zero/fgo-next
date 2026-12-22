-- 背包盘点计数（纯逻辑，无模板/OCR/native 依赖）：逐格实例跨帧去重与副本计数。
-- 平移 flows/_shared/collection_count.ts。输入命中字段兼容 native 字段
-- (collection_no / hitId / label_ok / ...) 与 Lua snake_case / TS camelCase 别名；
-- 输出保留输入字段并追加 snake_case 的 global_y / status_conflict 等字段。

local json = require("shared.json")

local M = {}

M.ROW_PITCH_PX = 149

local function truthy(v)
    if v == nil or v == false or v == json.null then return false end
    if type(v) == "number" then return v ~= 0 and v == v end
    if type(v) == "string" then return #v > 0 end
    return true
end

local function js_or(a, b)
    if truthy(a) then return a end
    return b
end

local function js_nco(a, b)
    if a == nil or a == json.null then return b end
    return a
end

local HIT_ALIASES = {
    id = { "id" },
    name = { "name" },
    class_name = { "class_name", "className", "class" },
    rarity = { "rarity" },
    collection_no = { "collection_no", "collectionNo" },
    score = { "score" },
    template = { "template" },
    cx = { "cx" },
    cy = { "cy" },
    col = { "col" },
    row = { "row" },
    hit_id = { "hitId", "hit_id" },
    label_ok = { "label_ok", "labelOk" },
    level = { "level" },
    level_cap = { "level_cap", "levelCap" },
    bond_level = { "bond_level", "bondLevel" },
    np_level = { "np_level", "npLevel" },
    label_raw = { "label_raw", "labelRaw" },
    locked_known = { "locked_known", "lockedKnown" },
    locked = { "locked" },
    equipped_known = { "equipped_known", "equippedKnown" },
    equipped = { "equipped" },
    mlb_known = { "mlb_known", "mlbKnown" },
    mlb = { "mlb" },
    status_conflict = { "status_conflict", "statusConflict" },
    unknown_art = { "unknown_art", "unknownArt" },
    fingerprint = { "fingerprint" },
    row_hint = { "row_hint", "rowHint" },
    global_y = { "global_y", "globalY" },
}

local function hit_get(h, field)
    local aliases = HIT_ALIASES[field]
    for _, k in ipairs(aliases) do
        local v = h[k]
        if v ~= nil and v ~= json.null then return v end
    end
    return nil
end

local function hit_set(h, field, val)
    local aliases = HIT_ALIASES[field]
    local wrote = false
    for _, k in ipairs(aliases) do
        if h[k] ~= nil then
            h[k] = val
            wrote = true
        end
    end
    if not wrote and val ~= nil then
        h[aliases[1]] = val
    end
end

local function copy_hit(h)
    local c = {}
    for k, v in pairs(h) do c[k] = v end
    return c
end

local function num_key(n)
    if type(n) == "number" then
        if n == math.floor(n) then
            return string.format("%d", n)
        end
        return tostring(n)
    end
    return tostring(n)
end

--- 双帧稳定交集：同 id+col 且中心漂移 <=delta 视为同格两次确认（沿用 Zig stableHits 口径）。
function M.stable_intersect(a, b, delta)
    if delta == nil or delta == json.null then delta = 6 end
    local out = {}
    for _, ha in ipairs(a or {}) do
        for _, hb in ipairs(b or {}) do
            if ha.id == hb.id and ha.col == hb.col
                and math.abs(ha.cx - hb.cx) <= delta
                and math.abs(ha.cy - hb.cy) <= delta then
                out[#out + 1] = ha
                break
            end
        end
    end
    return out
end

local function copy_origins(src)
    local out = {}
    if type(src) == "table" and src ~= json.null then
        for i = 1, #src do out[i] = src[i] end
    end
    return out
end

--- 创建逐格实例计数器（对应 TS InstanceCounter）。
--- 方法：counter.add_frame(hits, origins) / counter.counts_by_id() /
--- counter.first_hit_by_id() / counter.all_entries() / counter.reset()
--- 只读字段：id / pitch_px / position_dedupe / total / scroll_y。
function M.instance_counter_new(id_key, pitch_px, position_dedupe)
    local pitch = pitch_px
    if pitch == nil or pitch == json.null then pitch = M.ROW_PITCH_PX end
    local position = position_dedupe == true

    local obj = {
        id = id_key,
        pitch_px = pitch,
        position_dedupe = position,
        total = 0,
        scroll_y = 0,
    }

    local seen = {}
    local seen_order = {}
    local seen_count = 0
    local by_cell = {}
    local next_seq = 0
    local prev = nil
    local prev_origins = {}
    local cum_scroll = 0

    local function estimate_shift(prev_hits, cur_hits, prev_orig, cur_orig)
        if #cur_hits > 0 then
            local still_matches = 0
            for _, c in ipairs(cur_hits) do
                for _, p in ipairs(prev_hits) do
                    if p.id == c.id and p.col == c.col and math.abs(p.cy - c.cy) <= 6 then
                        still_matches = still_matches + 1
                        break
                    end
                end
            end
            if still_matches >= 0.8 * #cur_hits then return 0 end
        end
        local dys = {}
        for _, c in ipairs(cur_hits) do
            for _, p in ipairs(prev_hits) do
                if c.id == p.id and c.col == p.col then
                    local dy = c.cy - p.cy
                    if dy < -20 and dy > -900 then dys[#dys + 1] = dy end
                end
            end
        end
        if #dys > 0 then
            local groups = {}
            local order = {}
            for _, dy in ipairs(dys) do
                local rows = math.floor(-dy / pitch + 0.5)
                local arr = groups[rows]
                if arr == nil then
                    arr = {}
                    groups[rows] = arr
                    order[#order + 1] = rows
                end
                arr[#arr + 1] = dy
            end
            local max_count = 0
            for _, rows in ipairs(order) do
                local n = #groups[rows]
                if n > max_count then max_count = n end
            end
            local best_rows = 2
            local best_dist = math.huge
            local best_count = -1
            for _, rows in ipairs(order) do
                local arr = groups[rows]
                if #arr >= 0.45 * max_count then
                    local dist = math.abs(rows - 2)
                    if dist < best_dist or (dist == best_dist and #arr > best_count) then
                        best_dist = dist
                        best_count = #arr
                        best_rows = rows
                    end
                end
            end
            local src = groups[best_rows] or dys
            local arr = {}
            for i = 1, #src do arr[i] = src[i] end
            table.sort(arr)
            return arr[math.floor(#arr / 2) + 1]
        end
        if #prev_orig > 0 and #cur_orig > 0 then
            if prev_orig[1] == cur_orig[1] then return 0 end
            local d_phase = (prev_orig[1] - cur_orig[1]) % pitch
            return -(pitch + d_phase)
        end
        return -pitch * 2
    end

    local function is_same_page(prev_hits, cur_hits)
        if #cur_hits == 0 then return false end
        local matches = 0
        for _, c in ipairs(cur_hits) do
            for _, p in ipairs(prev_hits) do
                if p.id == c.id and p.col == c.col and math.abs(p.cy - c.cy) <= 12 then
                    matches = matches + 1
                    break
                end
            end
        end
        return matches >= 0.8 * #cur_hits
    end

    local function add_frame_impl(hits_in, origins_in)
        local hits = hits_in
        if type(hits) ~= "table" or hits == json.null then hits = {} end
        local origins = origins_in
        if type(origins) ~= "table" or origins == json.null then origins = {} end

        if prev ~= nil and #prev > 0 and #hits > 0 then
            if is_same_page(prev, hits) then return 0 end
            local dy = estimate_shift(prev, hits, prev_origins, origins)
            cum_scroll = cum_scroll - dy
            obj.scroll_y = cum_scroll
        end
        prev_origins = copy_origins(origins)

        local added = 0
        local tolerance = pitch * (position and 0.5 or 0.4)
        for _, h in ipairs(hits) do
            local global_y = h.cy + cum_scroll
            local base
            if position then
                base = "col" .. num_key(h.col)
            else
                base = tostring(h.id) .. "|" .. num_key(h.col)
            end
            local list = by_cell[base]
            if list == nil then
                list = {}
                by_cell[base] = list
            end
            local matched_key = nil
            for _, e in ipairs(list) do
                if math.abs(e.global_y - global_y) < tolerance then
                    matched_key = e.key
                    break
                end
            end
            if matched_key == nil then
                local key = base .. "|" .. num_key(next_seq)
                next_seq = next_seq + 1
                list[#list + 1] = { key = key, global_y = global_y }
                local copy = copy_hit(h)
                hit_set(copy, "global_y", global_y)
                seen[key] = copy
                seen_order[#seen_order + 1] = key
                seen_count = seen_count + 1
                added = added + 1
            else
                local old = seen[matched_key]
                if old ~= nil then
                    local old_unknown = truthy(hit_get(old, "unknown_art"))
                    local new_unknown = truthy(hit_get(h, "unknown_art"))
                    if position and old_unknown and not new_unknown then
                        hit_set(old, "id", hit_get(h, "id"))
                        hit_set(old, "name", js_or(hit_get(h, "name"), hit_get(old, "name")))
                        hit_set(old, "rarity", js_or(hit_get(h, "rarity"), hit_get(old, "rarity")))
                        hit_set(old, "collection_no", js_nco(hit_get(h, "collection_no"), hit_get(old, "collection_no")))
                        hit_set(old, "template", js_or(hit_get(h, "template"), hit_get(old, "template")))
                        local old_score = js_nco(hit_get(old, "score"), 0)
                        local new_score = js_nco(hit_get(h, "score"), 0)
                        if new_score > old_score then old_score = new_score end
                        hit_set(old, "score", old_score)
                        hit_set(old, "unknown_art", false)
                        hit_set(old, "fingerprint", "")
                    elseif position and not old_unknown and not new_unknown
                        and hit_get(old, "id") ~= hit_get(h, "id") then
                        hit_set(old, "status_conflict", true)
                    elseif not truthy(hit_get(old, "name")) and truthy(hit_get(h, "name")) then
                        hit_set(old, "name", hit_get(h, "name"))
                    end

                    local function merge_bool(known_field, value_field)
                        if not truthy(hit_get(h, known_field)) then return end
                        if not truthy(hit_get(old, known_field)) then
                            hit_set(old, known_field, true)
                            hit_set(old, value_field, hit_get(h, value_field))
                        elseif hit_get(old, value_field) ~= hit_get(h, value_field) then
                            hit_set(old, "status_conflict", true)
                        end
                    end
                    merge_bool("locked_known", "locked")
                    merge_bool("equipped_known", "equipped")
                    merge_bool("mlb_known", "mlb")

                    local old_rarity = hit_get(old, "rarity")
                    local new_rarity = hit_get(h, "rarity")
                    if (not truthy(old_rarity) or old_rarity <= 0) and truthy(new_rarity) then
                        hit_set(old, "rarity", new_rarity)
                    end
                    if not truthy(hit_get(old, "collection_no")) and truthy(hit_get(h, "collection_no")) then
                        hit_set(old, "collection_no", hit_get(h, "collection_no"))
                    end
                    local old_s = js_nco(hit_get(old, "score"), 0)
                    local new_s = js_nco(hit_get(h, "score"), 0)
                    if old_s < new_s then
                        hit_set(old, "score", hit_get(h, "score"))
                    end
                end
            end
        end

        local p = {}
        for i = 1, #hits do p[i] = hits[i] end
        prev = p
        obj.total = seen_count
        return added
    end

    -- 同时支持 counter.add_frame(hits, origins) 与 counter:add_frame(hits, origins)。
    function obj.add_frame(a, b, c)
        if a == obj then
            return add_frame_impl(b, c)
        end
        return add_frame_impl(a, b)
    end

    function obj.counts_by_id()
        local m = {}
        for _, key in ipairs(seen_order) do
            local h = seen[key]
            local id = hit_get(h, "id")
            m[id] = (m[id] or 0) + 1
        end
        return m
    end

    function obj.first_hit_by_id()
        local m = {}
        for _, key in ipairs(seen_order) do
            local h = seen[key]
            local id = hit_get(h, "id")
            if m[id] == nil then m[id] = h end
        end
        return m
    end

    function obj.all_entries()
        local out = {}
        for _, key in ipairs(seen_order) do
            out[#out + 1] = copy_hit(seen[key])
        end
        return out
    end

    function obj.reset()
        seen = {}
        seen_order = {}
        seen_count = 0
        by_cell = {}
        next_seq = 0
        prev = nil
        prev_origins = {}
        cum_scroll = 0
        obj.total = 0
        obj.scroll_y = 0
    end

    return obj
end

--- 全量去重实例的兼容别名构造器。
M.new_instance_counter = M.instance_counter_new

--- 道具角标数字解析：取第一个整数（千分位逗号容忍），无数字返回 nil。
function M.parse_count_text(text)
    local s = tostring(text or ""):gsub(",", "")
    local digits = s:match("%d+")
    if not digits then return nil end
    local n = tonumber(digits)
    if n == nil then return nil end
    if n ~= n or n == math.huge or n == -math.huge then return nil end
    return n
end

--- 「等级顺序降序」排序检查文本（与 Zig roster-scan 同口径：两个 ROI 分别含关键词）。
function M.is_level_desc_sort(t1, t2)
    local a = tostring(t1 or "")
    local b = tostring(t2 or "")
    return a:find("等级顺序", 1, true) ~= nil and b:find("降序", 1, true) ~= nil
end

return M
