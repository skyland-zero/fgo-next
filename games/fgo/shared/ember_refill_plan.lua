-- 种火补给闭环纯规划（Lua 版，平移 flows/_shared/ember_refill_plan.ts）。

local M = {}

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

local function parse_leading_uint4(s)
    local digits = s:match("^(%d%d?%d?%d?)")
    if not digits then return nil end
    -- 后面只能是行尾或 "/数字"（允许空白）
    local rest = s:sub(#digits + 1)
    if rest:match("^%s*$") or rest:match("^%s*/%s*%d%d?%d?%d?%s*$") then
        local n = tonumber(digits)
        if n and n >= 0 then return n end
    end
    return nil
end

local function parse_after_label(s, word)
    local pos = 1
    while true do
        local f, e = s:find(word, pos, true)
        if not f then return nil end
        local prev = f > 1 and s:sub(f - 1, f - 1) or ""
        local prev_ok = (prev == "") or not prev:match("[A-Za-z]")
        if prev_ok then
            local tail = s:sub(e + 1)
            -- 去掉可选冒号（半角/全角）
            tail = tail:gsub("^%s*", "")
            if tail:sub(1, 1) == ":" then tail = tail:sub(2) end
            if tail:sub(1, 3) == "\239\188\154" then tail = tail:sub(4) end
            tail = tail:gsub("^%s*", "")
            local n = parse_leading_uint4(tail)
            if n ~= nil then return n end
        end
        pos = e + 1
    end
end

--- 从 OCR 文本解析 AP 数值（支持 "AP 123/140" / "行动力 5" / 纯数字行 / 全角数字与斜杠）。
function M.parse_ap_number(text)
    local s = fullwidth_digits(tostring(text or ""))
    s = s:gsub("\239\188\143", "/") -- ／
    s = s:gsub("%s+", " ")
    s = s:match("^%s*(.-)%s*$")
    -- 仅在明确的 AP/行动力 标签后读取，避免把 Lv.162 / QP 123456 等误当 AP
    local n = parse_after_label(s, "AP")
    if n == nil then n = parse_after_label(s, "ap") end
    if n == nil then n = parse_after_label(s, "行动力") end
    if n == nil then
        n = parse_leading_uint4(s)
    end
    return n
end

--- 纯规划：按当前 AP / 苹果 / 场次 / AP 预算计算可刷场次。
function M.plan_ember_refill(input)
    local cost = math.max(1, math.floor(input.battle_ap_cost or 1))
    local max_runs = math.max(0, math.floor(input.max_runs or 0))
    if max_runs <= 0 then
        return { ok = true, runs = 0, spend_apples = 0, reason = "max_runs_zero" }
    end
    if input.ap == nil or type(input.ap) ~= "number" or input.ap ~= input.ap or input.ap < 0 then
        return { ok = false, runs = 0, spend_apples = 0, reason = "ap_unknown" }
    end
    local ap = math.floor(input.ap)
    local budget = 0
    if type(input.max_ap_budget) == "number" and input.max_ap_budget > 0 then
        budget = math.floor(input.max_ap_budget)
    end
    local allowed_runs = max_runs
    if budget > 0 then allowed_runs = math.min(allowed_runs, math.floor(budget / cost)) end
    if allowed_runs <= 0 then
        return { ok = true, runs = 0, spend_apples = 0, reason = "ap_budget_exhausted" }
    end

    local runs = math.min(allowed_runs, math.floor(ap / cost))
    local spend_apples = 0
    if runs < allowed_runs then
        local allow_apples = input.allow_apples == true
        local apples_left = math.max(0, math.floor(input.apples_left or 0))
        if allow_apples and apples_left > 0 then
            local extra = math.min(allowed_runs - runs, apples_left)
            runs = runs + extra
            spend_apples = extra
        end
    end
    if runs <= 0 then
        return { ok = true, runs = 0, spend_apples = 0, reason = "ap_or_apple_empty" }
    end
    return {
        ok = true,
        runs = runs,
        spend_apples = spend_apples,
        reason = spend_apples > 0 and "planned_with_apples" or "planned",
    }
end

return M
