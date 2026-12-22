-- 战后结算统计与掉落计数停纯逻辑（Lua 版，平移 flows/_shared/settlement_report.ts）。

local M = {}

function M.create_empty_stats()
    return { version = 1, battles = 0, totals = {} }
end

local function fullwidth_digits(s)
    local out = {}
    local i = 1
    local n = #s
    while i <= n do
        local b0, b1, b2 = string.byte(s, i, i + 2)
        if b0 == 0xEF and b1 == 0xBC and b2 and b2 >= 0x90 and b2 <= 0x99 then
            out[#out + 1] = string.char(48 + (b2 - 0x90))
            i = i + 3
        else
            out[#out + 1] = string.sub(s, i, i)
            i = i + 1
        end
    end
    return table.concat(out)
end

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function normalize_name(raw)
    local s = raw
    -- 去掉结尾 [×xX*] 数量
    s = s:gsub("[×xX*]%s*%d+%s*$", "")
    s = s:gsub("%s+", " ")
    return trim(s)
end

local function utf8_len(s)
    local n = 0
    local i = 1
    while i <= #s do
        local b = string.byte(s, i)
        if b < 0x80 then i = i + 1
        elseif b < 0xE0 then i = i + 2
        elseif b < 0xF0 then i = i + 3
        else i = i + 4 end
        n = n + 1
    end
    return n
end

--- 从战利品页 OCR 行解析掉落条目（"凶骨 ×3" / "凶骨 x 3" / "凶骨 3"）。
function M.parse_drop_lines(lines)
    local out = {}
    local by_name = {}
    for _, raw in ipairs(lines or {}) do
        local s = trim(fullwidth_digits(tostring(raw or "")))
        if #s > 0 then
            local skip = s:find("合计", 1, true) or s:find("总计", 1, true)
                or s:find("报酬", 1, true) or s:find("获得", 1, true)
                or s:find("战利品", 1, true) or s:find("经验", 1, true)
                or s:find("羁绊", 1, true) or s:find("QP", 1, true)
            if not skip then
                local name_part, count_part
                local seps = { "×", "x", "X", "*" }
                for _, sep in ipairs(seps) do
                    local last = nil
                    local pos = 1
                    while true do
                        local f = s:find(sep, pos, true)
                        if not f then break end
                        last = f
                        pos = f + #sep
                    end
                    if last then
                        local tail = trim(s:sub(last + #sep))
                        if tail:match("^%d+$") then
                            name_part = trim(s:sub(1, last - 1))
                            count_part = tail
                            break
                        end
                    end
                end
                if not name_part then
                    local a2, b2 = s:match("^(.-)%s+(%d+)$")
                    if a2 then name_part, count_part = a2, b2 end
                end
                if name_part then
                    local name = normalize_name(trim(name_part:gsub("%s+", " ")))
                    local count = tonumber(count_part)
                    if #name > 0 and utf8_len(name) <= 24 and count and count > 0 and count <= 9999 then
                        if by_name[name] == nil then
                            by_name[name] = 0
                            out[#out + 1] = { name = name, count = 0 }
                        end
                        by_name[name] = by_name[name] + count
                    end
                end
            end
        end
    end
    for _, e in ipairs(out) do e.count = by_name[e.name] end
    return out
end

--- 解析 "凶骨>=20,龙之牙>=10" 形式的掉落计数停规则。
function M.parse_drop_stop_rules(text)
    local rules = {}
    local errors = {}
    local s = tostring(text or "")
    -- 统一分隔符：全角逗号/分号 → 半角
    s = s:gsub("\239\188\140", ","):gsub("\239\188\155", ";")
    -- ≥ → >=
    s = s:gsub("\226\137\165", ">=")
    local parts = {}
    for part in s:gmatch("[^\n,;]+") do
        local t = trim(part)
        if #t > 0 then parts[#parts + 1] = t end
    end
    local function has_name(name)
        for _, r in ipairs(rules) do
            if r.name == name then return true end
        end
        return false
    end
    for _, part in ipairs(parts) do
        local name_part, count_part
        -- 最右侧 >= 或 : 作为分隔
        local cut = nil
        local pos = 1
        while true do
            local f = part:find(">=", pos, true)
            if not f then break end
            cut = { f, f + 1 }
            pos = f + 2
        end
        if cut then
            name_part = trim(part:sub(1, cut[1] - 1))
            count_part = trim(part:sub(cut[2] + 1))
        else
            local colon = nil
            pos = 1
            while true do
                local f = part:find(":", pos, true)
                if not f then break end
                colon = f
                pos = f + 1
            end
            if colon then
                name_part = trim(part:sub(1, colon - 1))
                count_part = trim(part:sub(colon + 1))
            end
        end
        local min_count = count_part and count_part:match("^%d%d?%d?%d?%d?$") and tonumber(count_part) or nil
        if not name_part or #name_part == 0 or not min_count or min_count <= 0 then
            errors[#errors + 1] = "非法掉落规则: " .. part
        elseif has_name(name_part) then
            errors[#errors + 1] = "掉落规则重复: " .. name_part
        else
            rules[#rules + 1] = { name = name_part, min_count = min_count }
        end
    end
    return { rules = rules, errors = errors }
end

--- 任意一条规则达到阈值即命中停止。
function M.evaluate_drop_stop(totals, rules)
    local matched = {}
    for _, rule in ipairs(rules or {}) do
        local cur = (totals and totals[rule.name]) or 0
        if cur >= rule.min_count then
            matched[#matched + 1] = string.format("%s>=%d(当前%d)", rule.name, rule.min_count, cur)
        end
    end
    return { stop = #matched > 0, matched = matched }
end

function M.normalize_stats(raw)
    if type(raw) ~= "table" then return M.create_empty_stats() end
    local battles = 0
    if type(raw.battles) == "number" and raw.battles == raw.battles and raw.battles > 0 then
        battles = math.floor(raw.battles)
    end
    local totals = {}
    if type(raw.totals) == "table" then
        for k, v in pairs(raw.totals) do
            if type(v) == "number" and v == v and v > 0 then
                totals[k] = math.floor(v)
            end
        end
    end
    return {
        version = 1,
        battles = battles,
        totals = totals,
        updated_at = type(raw.updatedAt) == "string" and raw.updatedAt or nil,
    }
end

function M.merge_report(stats, items, updated_at)
    local totals = {}
    for k, v in pairs(stats.totals or {}) do totals[k] = v end
    for _, item in ipairs(items or {}) do
        if item.count > 0 then
            totals[item.name] = (totals[item.name] or 0) + item.count
        end
    end
    return {
        version = 1,
        battles = (stats.battles or 0) + 1,
        totals = totals,
        updated_at = updated_at,
    }
end

-- 将 JSON 输出的 snake_case updated_at 也保留兼容（JSON 编码时仍写 updatedAt 由调用方处理）
function M.to_json_table(stats)
    return {
        version = 1,
        battles = stats.battles or 0,
        totals = stats.totals or {},
        updatedAt = stats.updated_at,
    }
end

return M
