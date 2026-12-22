-- 概念礼装容量探针（平移 flows/_shared/equip_capacity.ts）：
-- 灵基一览 → 礼装页签顶部「持有概念礼装：used/cap」OCR 与「概念礼装数已超上限」弹窗识别。
-- 日常 / 搓丸子共用；只读容量，不改变库存。

local host = require("shared.host")
local json = require("shared.json")
local screen = require("shared.screen")
local collection_nav = require("shared.collection_nav")

local M = {}

local EQUIP_FULL_ROI = {
    title = { x = 400, y = 120, w = 480, h = 100 },
    close = { x = 450, y = 480, w = 380, h = 200 },
}

local EQUIP_FULL_TH = {
    title = 0.06,
    close = 0.08,
}

M.EQUIP_FULL_ROI = EQUIP_FULL_ROI
M.EQUIP_FULL_TH = EQUIP_FULL_TH

local function refresh_ok()
    local ok = host.refresh()
    return ok == true
end

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "equip_capacity: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil, err
    end
    if hit and hit.found then return hit, nil end
    return nil, nil
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then return false end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "equip_capacity: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

-- NFKC 近似：全角数字 ０-９ → 0-9、全角逗号 → ','、全角斜杠 → '/'、全角空格 → ' '。
local function nfkc_lite(s)
    local out = {}
    local i = 1
    local n = #s
    while i <= n do
        local b0, b1, b2 = string.byte(s, i, i + 2)
        if b0 == 0xEF and b1 == 0xBC and b2 ~= nil then
            if b2 >= 0x90 and b2 <= 0x99 then
                out[#out + 1] = string.char(48 + (b2 - 0x90))
                i = i + 3
            elseif b2 == 0x8C then
                out[#out + 1] = ","
                i = i + 3
            elseif b2 == 0x8F then
                out[#out + 1] = "/"
                i = i + 3
            else
                out[#out + 1] = string.sub(s, i, i)
                i = i + 1
            end
        elseif b0 == 0xE3 and b1 == 0x80 and b2 == 0x80 then
            out[#out + 1] = " "
            i = i + 3
        else
            out[#out + 1] = string.sub(s, i, i)
            i = i + 1
        end
    end
    return table.concat(out)
end

local function parse_number_at(s, i)
    local n = #s
    local run_end = i
    while run_end <= n do
        local c = s:sub(run_end, run_end)
        if c >= "0" and c <= "9" then
            run_end = run_end + 1
        else
            break
        end
    end
    local run_len = run_end - i
    if run_len <= 0 then return nil, nil end
    -- 第一分支：\d{1,3}(?:,\d{3})+
    local max_k = math.min(3, run_len)
    for k = max_k, 1, -1 do
        if s:sub(i + k, i + k) == "," then
            local pos = i + k
            local groups = 0
            while s:sub(pos, pos) == "," do
                local g = s:sub(pos + 1, pos + 3)
                if #g == 3 and g:match("^%d%d%d$") then
                    pos = pos + 4
                    groups = groups + 1
                else
                    break
                end
            end
            if groups >= 1 then
                return s:sub(i, pos - 1), pos
            end
        end
    end
    -- 第二分支：\d+
    return s:sub(i, run_end - 1), run_end
end

local function match_fraction_string(s)
    local n = #s
    for i = 1, n do
        local c = s:sub(i, i)
        if c >= "0" and c <= "9" then
            local num, after = parse_number_at(s, i)
            if num ~= nil and s:sub(after, after) == "/" then
                local den = parse_number_at(s, after + 1)
                if den ~= nil then
                    return num, den
                end
            end
        end
    end
    return nil, nil
end

--- 解析 OCR 的 used/cap 文本（支持全角/逗号/前后缀文案）。
function M.parse_capacity_fraction(raw)
    local s
    if raw == nil then
        s = ""
    else
        s = tostring(raw)
    end
    s = nfkc_lite(s)
    s = s:gsub("%s", "")
    s = s:gsub("\227\128\129", "") -- 顿号 、
    local num, den = match_fraction_string(s)
    if num == nil then return nil end
    local used = tonumber((num:gsub(",", "")))
    local cap = tonumber((den:gsub(",", "")))
    if used == nil or cap == nil then return nil end
    if used ~= used or cap ~= cap then return nil end
    if used == math.huge or used == -math.huge or cap == math.huge or cap == -math.huge then return nil end
    if cap <= 0 or used < 0 or used > cap then return nil end
    return { used = used, cap = cap }
end

--- 读取当前已打开的灵基一览礼装页签容量（要求 small_icons_visible，OCR 最多重试 4 次）。
function M.read_equip_tab_count()
    if not refresh_ok() or not collection_nav.small_icons_visible() then return nil end
    for _ = 1, 4 do
        local txt, err = host.ocr_text(collection_nav.INV_TAB_COUNT_ROIS.equip)
        if not err and txt ~= nil then
            txt = tostring(txt)
            local pair = M.parse_capacity_fraction(txt)
            host.log("debug", "礼装容量 OCR=" .. json.encode(txt) .. " => "
                .. (pair and (tostring(pair.used) .. "/" .. tostring(pair.cap)) or "未解析"))
            if pair then
                return { used = pair.used, cap = pair.cap, free = pair.cap - pair.used }
            end
        end
        Svc.sleep(180)
        if not refresh_ok() then return nil end
    end
    return nil
end

--- 从任意界面探测礼装栏位容量：确保主界面 → 灵基一览 → 礼装页签 → OCR → 关闭列表回主界面。
function M.probe_equip_capacity()
    if not refresh_ok() then return nil end
    if not screen.is_main_interface() then
        if not screen.return_to_main({ max_steps = 6, step_sleep_ms = 900, refresh = refresh_ok }) then
            host.log("warn", "equip_capacity: 未能回到主界面，跳过容量探测")
            return nil
        end
    end
    if not collection_nav.enter_servant_list() then
        host.log("warn", "equip_capacity: 未能进入灵基一览，跳过容量探测")
        screen.return_to_main({ max_steps = 4, step_sleep_ms = 900, refresh = refresh_ok })
        return nil
    end
    local cap = nil
    if collection_nav.switch_to_equip_page() then
        cap = M.read_equip_tab_count()
    else
        host.log("warn", "equip_capacity: 未能切换到礼装页签")
    end
    if collection_nav.small_icons_visible() then
        collection_nav.close_servant_list()
    end
    if not screen.is_main_interface() then
        screen.return_to_main({ max_steps = 6, step_sleep_ms = 900, refresh = refresh_ok })
    end
    if cap then
        host.log("info", string.format("equip_capacity: 礼装栏位 %d/%d（空闲 %d）", cap.used, cap.cap, cap.free))
    end
    return cap
end

--- 「概念礼装数已超上限。」弹窗标题识别（局部模板）。
function M.is_equip_storage_full_popup()
    return match_hit("grand/ce_full_title", EQUIP_FULL_TH.title, EQUIP_FULL_ROI.title) ~= nil
end

--- 关闭礼装满包弹窗（只点识别到的关闭按钮；未命中不盲点）。
function M.dismiss_equip_storage_full_popup()
    local close = match_hit("enhance/close_btn", EQUIP_FULL_TH.close, EQUIP_FULL_ROI.close)
    if not close then
        close = match_hit("popup/close_text", 0.15, EQUIP_FULL_ROI.close)
    end
    if not close then return false end
    if not tap_hit(close) then return false end
    Svc.sleep(700)
    return true
end

return M
