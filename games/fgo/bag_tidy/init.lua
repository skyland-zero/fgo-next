-- 仓库安全整理流程（bag_tidy，Lua 版，平移 flows/bag_tidy/flow.ts）：
--   - 严格白名单制：不在任何白名单内一律不碰。
--   - dry_run=true 仅生成 cleanup_plan.json（零点击）。
--   - dry_run=false + confirm_burn=true 才允许实机执行：
--       phase=np   : 对计划 FEED_NP 项执行「从者宝具强化」（只吃同 ID、Lv.1 副本，保留份不动）
--       phase=burn : 对计划 BURN 项执行「灵基变还」（只选同 ID、Lv.1 副本，先逐卡核验再二次确认）
--     两阶段之间必须重新运行 flow:bag_scan 复扫确认 NP=5，再生成新的 BURN 计划。
--   - 所有点击来自模板命中 / 原生头像定位命中 / 已识别卡片中心（同帧页面证据 token + host.tap_roi）；
--     静态 UI 全部模板化，动态数值用 OCR 校验；缺证据 fail-closed。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local screen = require("shared.screen")
local scrollbar = require("shared.scrollbar")
local list_scale = require("shared.list_scale")
local cleanup_policy = require("shared.cleanup_policy")

local LIST_ROI = { x = 70, y = 170, w = 1160, h = 520 }

local R = {
    mainMenu = { x = 1089, y = 599, w = 191, h = 86 },
    npTitle = { x = 960, y = 0, w = 320, h = 120 },
    dialogCancel = { x = 240, y = 520, w = 500, h = 170 },
    dialogConfirm = { x = 650, y = 520, w = 500, h = 170 },
    completeMark = { x = 0, y = 480, w = 560, h = 240 },
    allDoneSlot = { x = 40, y = 250, w = 340, h = 320 },
    menuEnhance = { x = 300, y = 500, w = 400, h = 220 },
    menuShop = { x = 700, y = 500, w = 220, h = 180 },
    menuClose = { x = 1050, y = 400, w = 230, h = 130 },
    noticeClose = { x = 1180, y = 0, w = 100, h = 110 },
    npEntry = { x = 620, y = 120, w = 620, h = 580 },
    burnEntry = { x = 640, y = 250, w = 220, h = 170 },
    close = { x = 0, y = 0, w = 260, h = 110 },
    hintLeft = { x = 100, y = 0, w = 500, h = 80 },
    npPick = { x = 20, y = 430, w = 360, h = 220 },
    npSlot = { x = 370, y = 420, w = 760, h = 200 },
    npDecide = { x = 1000, y = 600, w = 280, h = 120 },
    upgradeBtn = { x = 1000, y = 600, w = 260, h = 100 },
    confirmBtn = { x = 660, y = 545, w = 360, h = 125 },
    tapHint = { x = 340, y = 600, w = 600, h = 120 },
    resultTouch = { x = 430, y = 620, w = 420, h = 80 },
    npMatHeader = { x = 10, y = 100, w = 300, h = 55 },
    npSelected = { x = 420, y = 100, w = 290, h = 55 },
    npConfirmNp = { x = 380, y = 370, w = 360, h = 80 },
    burnTitle = { x = 990, y = 0, w = 290, h = 100 },
    burnClear = { x = 1000, y = 170, w = 260, h = 100 },
    burnDecide = { x = 1000, y = 600, w = 280, h = 120 },
    burnSelected = { x = 680, y = 100, w = 270, h = 55 },
    burnDialogRewards = { x = 320, y = 490, w = 640, h = 32 },
}

local TH = {
    mainMenu = 0.14,
    menuIcon = 0.14,
    menuShop = 0.05,
    menuClose = 0.04,
    noticeClose = 0.02,
    npEntry = 0.05,
    burnEntry = 0.03,
    npTitle = 0.02,
    npPick = 0.05,
    npBaseHint = 0.012,
    npMatHint = 0.01,
    npSlot = 0.03,
    npDecide = 0.04,
    upgrade = 0.05,
    confirm = 0.05,
    cancel = 0.03,
    backMenu = 0.03,
    close = 0.14,
    burnTitle = 0.03,
    burnDecide = 0.04,
    burnClear = 0.04,
    burnConfirm = 0.04,
    tapHint = 0.05,
    tapHintCore = 0.10,
    complete = 0.14,
    allDone = 0.08,
    manageRoom = 0.10,
}

-- 宝具强化基底/素材列表右侧滚动条（x≈1000，非全宽任务列表的 x≈1235）：
-- 实测顶部 thumb_top tl=(1000,204)，顶部 ROI 收紧到 195..230 避免欠拖被误判为已在顶部。
local NP_LIST_SCROLL_OPTS = {
    track_roi = { x = 985, y = 145, w = 55, h = 550 },
    top_tip_roi = { x = 985, y = 195, w = 55, h = 35 },
    bottom_tip_roi = { x = 985, y = 555, w = 55, h = 95 },
    threshold = 0.02,
    max_drags = 3,
    swipe_ms = 400,
    settle_ms = 400,
}

-- 灵基变还列表滚动条略靠右（x≈1009），顶部 thumb_top tl=(1009,169)。
-- 强化菜单（全宽右侧滚动条 x≈1242）：实测顶部 thumb_top tl=(1242,100)。
local ENHANCE_MENU_SCROLL_OPTS = {
    track_roi = { x = 1235, y = 84, w = 44, h = 540 },
    top_tip_roi = { x = 1235, y = 90, w = 44, h = 40 },
    threshold = 0.02,
    max_drags = 3,
    swipe_ms = 350,
    settle_ms = 350,
}

-- 筛选面板右侧滚动条（x≈1124）：实测顶部 thumb_top tl=(1124,101)，滚到底 tl=(1124,305)。
local FILTER_PANEL_SCROLL_OPTS = {
    track_roi = { x = 1090, y = 80, w = 100, h = 580 },
    top_tip_roi = { x = 1090, y = 95, w = 100, h = 40 },
    threshold = 0.02,
    max_drags = 3,
    swipe_ms = 280,
    settle_ms = 280,
}

local BURN_LIST_SCROLL_OPTS = {
    track_roi = { x = 990, y = 140, w = 60, h = 560 },
    top_tip_roi = { x = 990, y = 158, w = 60, h = 40 },
    bottom_tip_roi = { x = 990, y = 600, w = 60, h = 100 },
    threshold = 0.02,
    max_drags = 3,
    swipe_ms = 400,
    settle_ms = 400,
}

local BURN_FILTER = {
    starRow = { x = 150, y = 200, w = 1000, h = 100 },
    panelInner = { x = 200, y = 120, w = 880, h = 460 },
    filterBtnSearch = { x = 800, y = 80, w = 300, h = 110 },
    filterReset = { x = 80, y = 585, w = 340, h = 105 },
    filterDecide = { x = 880, y = 580, w = 380, h = 120 },
    filterCancel = { x = 650, y = 580, w = 350, h = 120 },
    kindArea = { x = 200, y = 100, w = 900, h = 500 },
}

local BURN_FILTER_TH = {
    star = 0.02,
}

local M = {}

-- ------------------------------------------------------------------ 基础工具

local warned = {}

local function warn_once(key, msg)
    if warned[key] then return end
    warned[key] = true
    host.log("warn", msg)
end

local function round_js(v)
    return math.floor(v + 0.5)
end

local function trim_ws(s)
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    local ide = "\227\128\128"
    while s:sub(1, #ide) == ide do s = s:sub(#ide + 1) end
    while #s >= #ide and s:sub(-#ide) == ide do s = s:sub(1, #s - #ide) end
    return s
end

local function ends_with(s, suffix)
    if #suffix > #s then return false end
    return s:sub(#s - #suffix + 1) == suffix
end

local function refresh_ok()
    local ok = host.refresh()
    return ok == true
end

local function match_hit(name, th, roi)
    if not roi or roi.w == nil or roi.h == nil then
        host.log("error", "bag_tidy: 识别调用缺少显式局部 ROI: " .. tostring(name))
        return nil
    end
    local hit, err = host.match(name, th, roi)
    if err then
        warn_once("match|" .. tostring(name) .. "|" .. tostring(err),
            "bag_tidy: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if hit and hit.found == true then return hit end
    return nil
end

local function tap_hit(hit, what)
    if not hit or hit.tok == nil then return false end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "bag_tidy: tap_detected 失败 rc=" .. tostring(rc)
            .. (what and ("（" .. tostring(what) .. "）") or ""))
        return false
    end
    return true
end

local function tap_template(name, th, roi)
    local h = match_hit(name, th, roi)
    if not h then return false end
    return tap_hit(h, name)
end

local function wait_for(pred, timeout_ms, interval_ms)
    interval_ms = interval_ms or 350
    local deadline = Svc.now_ms() + timeout_ms
    while true do
        if Svc.cancelled() ~= 0 then return false end
        if not refresh_ok() then return false end
        if pred() then return true end
        if Svc.now_ms() >= deadline then return false end
        Svc.sleep(interval_ms)
    end
end

local function wall_now_ms()
    local ms = host.now_ms()
    if type(ms) == "number" then return ms end
    return Svc.now_ms()
end

-- ------------------------------------------------------------------ OCR 文本解析

local function normalize_ocr(s)
    if type(s) ~= "string" then return "" end
    s = s:gsub("\239\188\144", "0")
    s = s:gsub("\239\188\145", "1")
    s = s:gsub("\239\188\146", "2")
    s = s:gsub("\239\188\147", "3")
    s = s:gsub("\239\188\148", "4")
    s = s:gsub("\239\188\149", "5")
    s = s:gsub("\239\188\150", "6")
    s = s:gsub("\239\188\151", "7")
    s = s:gsub("\239\188\152", "8")
    s = s:gsub("\239\188\153", "9")
    s = s:gsub("\239\188\143", "/") -- ／
    s = s:gsub("\226\129\132", "/") -- ⁄
    s = s:gsub("\239\188\154", ":") -- ：
    s = s:gsub("\226\136\182", ":") -- ∶
    return s
end

local function ocr_text(roi)
    local text, err = host.ocr_text(roi)
    if text == nil then return "" end
    if type(text) ~= "string" then return "" end
    return normalize_ocr(text)
end

local function last_index_of(s, needle)
    if type(s) ~= "string" or needle == "" then return nil end
    local best = nil
    local start = 1
    while true do
        local i = s:find(needle, start, true)
        if not i then break end
        best = i
        start = i + 1
    end
    return best
end

local function last_index_any(s, needles)
    local best = nil
    for _, n in ipairs(needles) do
        local i = last_index_of(s, n)
        if i and (best == nil or i > best) then best = i end
    end
    return best
end

local function parse_pair(text)
    if type(text) ~= "string" then return nil end
    local t = text:gsub("丨", "|")
    local a, b = t:match("(%d+)%s*[/|]%s*(%d+)")
    if not a then return nil end
    local na, nb = tonumber(a), tonumber(b)
    if na == nil or nb == nil then return nil end
    if na ~= na or nb ~= nb or na == math.huge or nb == math.huge then return nil end
    return { na, nb }
end

--- 宽容解析 "X/Y"：OCR 偶尔吞掉斜杠（如 7/7 -> 77、0/999 -> 0999），用已知分母兜底。
local function parse_pair_loose(text, expected_second)
    local p = parse_pair(text)
    if p then return p end
    local idx = last_index_any(text, { ":", "：", "：" })
    local tail = idx and text:sub(idx + 1) or text
    local digits = tail:gsub("%D", "")
    if #digits == 0 then return nil end
    if expected_second ~= nil then
        local s = tostring(expected_second)
        if digits == s .. s then return { expected_second, expected_second } end
        -- 斜杠被 OCR 误读为单个数字（如 7/7 -> 717、2/2 -> 212）：首尾都必须是期望值，中间仅 1 位分隔符。
        if #digits == #s * 2 + 1 and digits:sub(1, #s) == s and digits:sub(-#s) == s then
            return { expected_second, expected_second }
        end
    end
    if #digits >= 2 and #digits % 2 == 0 then
        local half = #digits / 2
        local a, b = tonumber(digits:sub(1, half)), tonumber(digits:sub(half + 1))
        if a and b then return { a, b } end
    end
    return nil
end

--- 宝具强化素材页「已选中: X/4」专用解析：OCR 常把斜杠读成 0/1 或吞掉（如 1/4 -> 104）。
local function parse_selected_np(text)
    local pair = parse_pair(text)
    if pair and pair[2] == 4 and pair[1] >= 0 and pair[1] <= 4 then return pair[1] end
    local idx = last_index_any(text, { ":", "：", "选中" })
    local tail = idx and text:sub(idx + 1) or text
    local digits = tail:gsub("%D", "")
    if #digits == 0 then return nil end
    if digits:sub(-1) == "4" and #digits >= 2 then
        local first = digits:sub(1, 1)
        if first >= "0" and first <= "4" then return tonumber(first) end
    end
    return nil
end

local function parse_level_text(text)
    local p = parse_pair(text)
    if p then return p[1] end
    local m = text:match("(%d+)")
    return m and tonumber(m) or nil
end

local function parse_np_text(text)
    if type(text) ~= "string" then return nil end
    local clean = text:gsub("%s+", ""):gsub("\227\128\128", ""):gsub("丨", "|")
    local m = clean:match("([1-5])[/|]5")
    if m then return tonumber(m) end
    local p = parse_pair(clean)
    if p and p[2] == 5 and p[1] >= 1 and p[1] <= 5 then return p[1] end
    -- OCR 常把斜杠误读为 4/7 或吞掉（如 1/5 -> 145、15）；分母固定为 5，
    -- 分子是「等级」后的首位数字，只接受 X5 / X?5 两种形态，其余 fail-closed。
    local idx = last_index_of(clean, "等级")
    local tail = idx and clean:sub(idx + 6) or clean
    local digits = tail:gsub("%D", "")
    if #digits >= 2 and #digits <= 3 and digits:sub(-1) == "5" then
        local first = digits:sub(1, 1)
        if first >= "1" and first <= "5" then return tonumber(first) end
    end
    return nil
end

local function parse_card_level_strict(text, rarity)
    local cap = 0
    if rarity == 1 then cap = 20 elseif rarity == 2 then cap = 25 elseif rarity == 3 then cap = 30 end
    local pair = parse_pair(text)
    if pair and pair[1] >= 1 and pair[1] <= 90 and pair[2] >= pair[1] and pair[2] <= 120 then
        return pair[1]
    end
    local idx = text:find("等级", 1, true)
    local tail = idx and text:sub(idx + 6) or text
    local digits = tail:gsub("%D", "")
    if #digits == 0 or cap == 0 then return nil end
    -- 斜杠被吞/误读（如 25/25 -> 25125、1/30 -> 130）：上限固定为 cap，尝试「等级值 + 可选1位分隔符 + cap」。
    local s = tostring(cap)
    if ends_with(digits, s) and #digits > #s then
        local prefix = digits:sub(1, #digits - #s)
        local as_whole = tonumber(prefix)
        local whole_ok = #prefix >= 1 and #prefix <= 2 and as_whole ~= nil and as_whole >= 1 and as_whole <= cap
        local trimmed = #prefix >= 2 and prefix:sub(1, #prefix - 1) or ""
        local as_trim = trimmed ~= "" and tonumber(trimmed) or nil
        local trim_ok = #trimmed >= 1 and #trimmed <= 2 and as_trim ~= nil and as_trim >= 1 and as_trim <= cap
        if whole_ok and trim_ok then
            -- 如 1125 可能是 11/25（吞斜杠）或 1/25（斜杠误读为 1）：有歧义，交给重试/下次识别。
            if as_whole ~= as_trim then return nil end
            return as_whole
        end
        if whole_ok then return as_whole end
        if trim_ok then return as_trim end
    end
    return nil
end

local function burn_count_candidates(text)
    local out = {}
    local pair = parse_pair(text)
    if pair and pair[2] == 999 then return { pair[1] } end
    local idx = last_index_any(text, { ":", "：", "选中" })
    local tail = idx and text:sub(idx + 1) or text
    local digits = tail:gsub("%D", "")
    if ends_with(digits, "999") then
        local prefix = digits:sub(1, #digits - 3)
        if #prefix == 1 then
            out[#out + 1] = tonumber(prefix)
        elseif #prefix > 1 then
            if prefix:sub(1, 1) == "0" then
                out[#out + 1] = 0
            else
                out[#out + 1] = tonumber(prefix)
                out[#out + 1] = tonumber(prefix:sub(1, #prefix - 1))
            end
        end
    end
    local res = {}
    for _, n in ipairs(out) do
        if type(n) == "number" and n == n and n >= 0 and n <= 999 then
            res[#res + 1] = n
        end
    end
    return res
end

local function parse_ocr_int(s)
    local d = s:gsub("%D", "")
    if d == "" then return nil end
    local n = tonumber(d)
    if n == nil or n ~= n or n == math.huge or n == -math.huge then return nil end
    return n
end

local function contains_value(list, value)
    for _, v in ipairs(list or {}) do
        if v == value then return true end
    end
    return false
end

local function join_ints(list)
    local parts = {}
    for i = 1, #list do parts[i] = tostring(list[i]) end
    return table.concat(parts, ",")
end

-- ------------------------------------------------------------------ 证据绑定几何点击

local function page_evidence_token(kind)
    if kind == "burn" then
        local h = match_hit("shop/burn_title", TH.burnTitle, R.burnTitle)
        if h and h.tok ~= nil then return h.tok end
        return nil
    end
    local h = match_hit("enhance/np_title", TH.npTitle, R.npTitle)
    if h and h.tok ~= nil then return h.tok end
    h = match_hit("enhance/back_menu_btn", TH.backMenu, R.close)
    if h and h.tok ~= nil then return h.tok end
    return nil
end

local function tap_roi_with_page_evidence(kind, roi, what)
    local tok = page_evidence_token(kind)
    if tok == nil then
        host.log("warn", "bag_tidy: 缺少同帧页面证据，拒绝几何点击（" .. tostring(what) .. "）")
        return false
    end
    local ok, err = host.tap_roi(tok, roi)
    if not ok then
        host.log("warn", "bag_tidy: tap_roi 失败（" .. tostring(what) .. "）: " .. tostring(err))
        return false
    end
    return true
end

local function tap_located(kind, loc, what)
    if not loc or not loc.center then return false end
    local cx = round_js(loc.center.x)
    local cy = round_js(loc.center.y)
    return tap_roi_with_page_evidence(kind, { x = cx - 4, y = cy - 4, w = 8, h = 8 }, what or "located")
end

local function tap_roi_with_hit(hit, roi, what)
    if not hit or hit.tok == nil then
        host.log("warn", "bag_tidy: 缺少同帧命中证据（" .. tostring(what) .. "）")
        return false
    end
    local ok, err = host.tap_roi(hit.tok, roi)
    if not ok then
        host.log("warn", "bag_tidy: tap_roi 失败（" .. tostring(what) .. "）: " .. tostring(err))
        return false
    end
    return true
end

local function take_snapshot(roi)
    local id, err = host.snapshot(roi)
    if id == nil then
        host.log("warn", "bag_tidy: snapshot 失败: " .. tostring(err))
        return nil
    end
    return id
end

local function diff_ratio(id, roi)
    if id == nil then return nil end
    local ratio, err = host.diff_ratio(id, roi)
    if ratio == nil then
        host.log("warn", "bag_tidy: diff_ratio 失败: " .. tostring(err))
        return nil
    end
    return ratio
end

-- ------------------------------------------------------------------ 原生头像定位

local function locate_servant(id, layout, banned, threshold, fixed_grid)
    threshold = threshold or 0.86
    fixed_grid = fixed_grid == true
    local ok, res, err = pcall(host.call_native, "fgo.servant-locate", {
        servant_id = id,
        layout = layout,
        banned = banned or {},
        require_margin = false,
        threshold = threshold,
        margin = 0,
        fixed_grid = fixed_grid,
    })
    if not ok then
        host.log("warn", "fgo.servant-locate 查询失败: " .. tostring(res))
        return nil
    end
    if err then
        host.log("warn", "fgo.servant-locate 查询失败: " .. tostring(err))
        return nil
    end
    if type(res) ~= "table" or res == json.null then return nil end
    if res.found ~= true then return nil end
    if type(res.center) ~= "table" or type(res.rect) ~= "table" then return nil end
    return res
end

-- ------------------------------------------------------------------ 主界面/终端与菜单

local function is_terminal()
    return screen.is_main_interface()
end

local function is_drawer_open()
    return match_hit("shop/menu_shop_icon", TH.menuShop, R.menuShop) ~= nil
end

local function burn_filter_modal_open()
    return match_hit("archive/decide_btn", 0.02, BURN_FILTER.filterDecide) ~= nil
end

local function ensure_terminal()
    for i = 0, 11 do
        if Svc.cancelled() ~= 0 then return false end
        if not refresh_ok() then return false end
        if is_terminal() then return true end
        host.log("info", "[终端恢复] iter=" .. tostring(i) .. " 非终端，尝试识别可返回/弹窗入口")
        local handled = false
        -- 游戏公告弹窗（右上角 X）：必须在其它判定前处理，避免误点通知。
        if tap_template("enhance/notice_close", TH.noticeClose, R.noticeClose) then
            host.log("info", "[终端恢复] 关闭游戏公告")
            Svc.sleep(1000)
            handled = true
        elseif tap_template("enhance/np_confirm_cancel", TH.cancel, R.dialogCancel) then
            host.log("info", "[终端恢复] 取消宝具强化确认框")
            Svc.sleep(700)
            handled = true
        elseif tap_template("shop/burn_confirm_cancel", TH.burnConfirm, R.dialogCancel) then
            host.log("info", "[终端恢复] 取消灵基变还确认框")
            Svc.sleep(700)
            handled = true
        elseif burn_filter_modal_open() and tap_template("archive/cancel_btn", 0.02, BURN_FILTER.filterCancel) then
            host.log("info", "[终端恢复] 取消筛选面板")
            Svc.sleep(600)
            handled = true
        end
        if not handled then
            local center_close = match_hit("enhance/close_btn", 0.05, { x = 450, y = 560, w = 400, h = 150 })
            if center_close then
                host.log("info", "[终端恢复] 关闭居中结果弹窗")
                tap_hit(center_close)
                Svc.sleep(900)
                handled = true
            end
        end
        if not handled then
            if is_drawer_open() and tap_template("shop/menu_close", TH.menuClose, R.menuClose) then
                host.log("info", "[终端恢复] 关闭主菜单抽屉")
                Svc.sleep(800)
                handled = true
            end
        end
        if not handled then
            if tap_template("enhance/tap_hint", TH.tapHint, R.tapHint) then
                host.log("info", "[终端恢复] 点击结果页提示")
                Svc.sleep(700)
                handled = true
            end
        end
        if not handled then
            local back = match_hit("后退按钮", 0.03, { x = 0, y = 0, w = 230, h = 100 })
            if back then
                host.log("info", "[终端恢复] 点击左上后退按钮")
                tap_hit(back)
                Svc.sleep(1000)
                handled = true
            end
        end
        if not handled then
            local back_menu = match_hit("enhance/back_menu_btn", 0.03, R.close)
            if back_menu then
                host.log("info", "[终端恢复] 点击返回强化菜单")
                tap_hit(back_menu)
                Svc.sleep(1000)
                handled = true
            end
        end
        if not handled then
            if screen.return_to_main({
                max_steps = 3,
                step_sleep_ms = 900,
                refresh = function() return refresh_ok() end,
            }) then
                return true
            end
        end
        if not handled then
            Svc.sleep(600)
        end
    end
    return is_terminal()
end

local function enter_enhance_menu()
    for _ = 1, 4 do
        if not ensure_terminal() then
            host.log("warn", "进入强化菜单前未能回到终端")
            return false
        end
        Svc.sleep(700)
        if not refresh_ok() then return false end
        local drawer_ok = true
        if not is_drawer_open() then
            if not tap_template("inventory/menu", TH.mainMenu, R.mainMenu) then
                host.log("warn", "未找到终端菜单按钮")
                Svc.sleep(500)
                drawer_ok = false
            else
                Svc.sleep(400)
            end
        end
        if drawer_ok then
            if not wait_for(function()
                return match_hit("enhance/menu_enhance_icon", TH.menuIcon, R.menuEnhance) ~= nil
            end, 3000) then
                host.log("warn", "菜单抽屉未出现强化入口")
                if is_drawer_open() then
                    tap_template("shop/menu_close", TH.menuClose, R.menuClose)
                    Svc.sleep(500)
                end
            elseif tap_template("enhance/menu_enhance_icon", TH.menuIcon, R.menuEnhance) then
                if wait_for(function()
                    return match_hit("enhance/close_btn", TH.close, R.close) ~= nil
                        and match_hit("shop/menu_shop_icon", TH.menuShop, R.menuShop) == nil
                end, 5000) then
                    return true
                end
                host.log("warn", "点击强化入口后未进入强化菜单")
            end
        end
    end
    return false
end

local function is_np_title()
    return match_hit("enhance/np_title", TH.npTitle, R.npTitle) ~= nil
end

local function is_np_empty()
    return is_np_title() and match_hit("enhance/np_pick_servant", TH.npPick, R.npPick) ~= nil
end

local function is_np_base_select()
    return is_np_title() and match_hit("enhance/np_base_hint", TH.npBaseHint, R.hintLeft) ~= nil
end

local function is_np_base_selected()
    return is_np_title()
        and match_hit("enhance/back_menu_btn", TH.backMenu, R.close) ~= nil
        and not is_np_base_select()
end

local function is_np_material_select()
    return is_np_title() and match_hit("enhance/np_material_hint", TH.npMatHint, R.hintLeft) ~= nil
end

local function is_np_confirm()
    return match_hit("enhance/np_confirm_cancel", TH.cancel, R.dialogCancel) ~= nil
        and match_hit("enhance/confirm_btn", TH.confirm, R.confirmBtn) ~= nil
end

local function enter_np_screen()
    if not enter_enhance_menu() then
        host.log("warn", "进入强化菜单失败")
        return false
    end
    -- 强化菜单可能保留上次滚动位置：拖动右侧滚动条回顶（有滚动条时禁止连续内容滑动回顶）。
    if not scrollbar.is_scrollbar_at_top(ENHANCE_MENU_SCROLL_OPTS) then
        for _ = 1, 3 do
            if scrollbar.is_scrollbar_at_top(ENHANCE_MENU_SCROLL_OPTS) then break end
            local sr = scrollbar.scroll_to_top(ENHANCE_MENU_SCROLL_OPTS)
            if sr == "reached" or sr == "left_page" then break end
            Svc.sleep(250)
            if not refresh_ok() then return false end
        end
    end
    Svc.sleep(500)
    local found = false
    for i = 0, 9 do
        if not refresh_ok() then return false end
        local h = match_hit("enhance/np_entry_text", TH.npEntry, R.npEntry)
        if not h then
            Svc.sleep(450)
            if not refresh_ok() then return false end
            h = match_hit("enhance/np_entry_text", TH.npEntry, R.npEntry)
        end
        if h then
            host.log("info", "找到从者宝具强化入口 iter=" .. tostring(i)
                .. " score=" .. string.format("%.3f", h.score or 0))
            found = true
            break
        end
        host.swipe(900 / 1280, 600 / 720, 900 / 1280, 150 / 720, 350, 0)
        Svc.sleep(900)
    end
    if not found then
        host.log("warn", "未找到从者宝具强化入口")
        return false
    end
    if not tap_template("enhance/np_entry_text", TH.npEntry, R.npEntry) then return false end
    return wait_for(is_np_empty, 6000)
end

local function swipe_list_down()
    -- 慢拖 + 末端停顿（无惯性甩动）：单次约 2.5 行（360px），相邻页保持重叠，避免惯性翻页跳过目标卡。
    host.swipe(600 / 1280, 600 / 720, 600 / 1280, 240 / 720, 850, 300)
end

local function swipe_list_up()
    host.swipe(600 / 1280, 220 / 720, 600 / 1280, 620 / 720, 350, 0)
end

--- 回顶优先直接拖动右侧滚动条（复用 shared/scrollbar）；无滚动条（条目不足一屏）天然在顶部。
--- 仅当滚动条识别/拖动异常时才回退少量内容滑动（最多 6 次），绝不无限刷下滑。
local function scroll_list_top(opts)
    opts = opts or NP_LIST_SCROLL_OPTS
    if not refresh_ok() then return end
    if scrollbar.is_scrollbar_at_top(opts) then return end
    if not scrollbar.find_scrollbar_thumb(opts, false) then
        -- 列表刷新/缩放动画期间滚动条可能短暂未渲染：稍等再识别；仍无滑块视为条目不足一屏。
        Svc.sleep(400)
        if not refresh_ok() then return end
        if not scrollbar.find_scrollbar_thumb(opts, false) then return end
    end
    for _ = 1, 3 do
        if scrollbar.is_scrollbar_at_top(opts) then break end
        local r = scrollbar.scroll_to_top(opts)
        if r == "reached" or r == "left_page" then break end
        Svc.sleep(300)
        if not refresh_ok() then return end
    end
    if not scrollbar.is_scrollbar_at_top(opts) then
        host.log("warn", "列表滚动条回顶未确认，回退少量内容滑动")
        for _ = 1, 6 do
            if scrollbar.is_scrollbar_at_top(opts) then break end
            local snap = take_snapshot(LIST_ROI)
            swipe_list_up()
            Svc.sleep(400)
            if not refresh_ok() then return end
            if snap == nil then break end
            local ratio = diff_ratio(snap, LIST_ROI)
            if ratio == nil then break end
            if ratio < 0.004 then break end
        end
    end
    -- 回顶后等待列表惯性稳定，避免定位/读角标时行相位漂移。
    Svc.sleep(450)
    refresh_ok()
end

-- ------------------------------------------------------------------ 卡片/宝具 OCR 读取

local function read_np_level(rect, layout)
    local rx = round_js(rect.x)
    local ry = round_js(rect.y)
    local rois
    if layout == "np" then
        rois = {
            { x = rx + 45, y = ry + 95, w = 155, h = 48 },
        }
    else
        rois = {
            { x = rx + 20, y = ry + 76, w = 100, h = 30 },
            { x = rx + 18, y = ry + 74, w = 104, h = 32 },
            { x = rx + 22, y = ry + 78, w = 96, h = 28 },
        }
    end
    for i = 1, #rois do
        if i > 1 then
            Svc.sleep(120)
            if not refresh_ok() then return nil end
        end
        local t = ocr_text(rois[i])
        local np = parse_np_text(t)
        host.log("debug", "角标OCR 宝具 layout=" .. tostring(layout) .. " try=" .. tostring(i - 1)
            .. " ROI=" .. json.encode(rois[i]) .. " text=[" .. t .. "] np=" .. tostring(np))
        if np ~= nil then return np end
    end
    return nil
end

local function read_card_level(layout, rect, rarity)
    local rx = round_js(rect.x)
    local ry = round_js(rect.y)
    -- OCR 对裁剪偏移极敏感（同一张卡不同偏移可能把 1/25 读成 1725），失败/歧义时换 ROI 偏移重试。
    local rois
    if layout == "np" then
        rois = {
            { x = rx + 35, y = ry + 2, w = 130, h = 38 },
        }
    else
        rois = {
            { x = rx + 18, y = ry + 2, w = 96, h = 30 },
            { x = rx + 12, y = ry + 0, w = 96, h = 28 },
            { x = rx + 12, y = ry + 6, w = 96, h = 32 },
            { x = rx + 16, y = ry + 4, w = 96, h = 28 },
            { x = rx + 14, y = ry + 2, w = 104, h = 28 },
            { x = rx + 22, y = ry + 4, w = 96, h = 32 },
            { x = rx + 12, y = ry + 0, w = 88, h = 28 },
            { x = rx + 12, y = ry + 0, w = 96, h = 32 },
            { x = rx + 12, y = ry + 6, w = 104, h = 32 },
            { x = rx + 20, y = ry + 2, w = 104, h = 28 },
            { x = rx + 14, y = ry + 4, w = 96, h = 32 },
            { x = rx + 16, y = ry + 2, w = 88, h = 30 },
        }
    end
    local no_slash = nil
    local no_slash_conflict = false
    local last_text = ""
    for i = 1, #rois do
        if i > 1 then
            Svc.sleep(120)
            if not refresh_ok() then return nil end
        end
        local t = ocr_text(rois[i])
        last_text = t
        local lvl = parse_card_level_strict(t, rarity)
        host.log("debug", "卡片等级OCR layout=" .. tostring(layout) .. " try=" .. tostring(i - 1)
            .. " ROI=" .. json.encode(rois[i]) .. " text=[" .. t .. "] lv=" .. tostring(lvl))
        if lvl ~= nil then
            -- 有斜杠的解析直接信任；无斜杠的保守解析需第二次一致才返回，出现不一致则 fail-closed。
            if t:find("/", 1, true) or t:find("／", 1, true) then return lvl end
            if no_slash == lvl then return lvl end
            if no_slash == nil then
                no_slash = lvl
            else
                no_slash_conflict = true
            end
        end
    end
    if no_slash ~= nil and not no_slash_conflict then return no_slash end
    host.log("warn", "卡片等级OCR无法确认 layout=" .. tostring(layout)
        .. " ROI=" .. json.encode(rois[1]) .. " rarity=" .. tostring(rarity)
        .. " last=[" .. last_text .. "]")
    return nil
end

local function read_np_selected()
    for i = 0, 3 do
        if i > 0 then
            Svc.sleep(250)
            if not refresh_ok() then return nil end
        end
        local t = ocr_text(R.npSelected)
        local n = parse_selected_np(t)
        if n ~= nil then
            host.log("info", "已选中OCR text=[" .. t .. "] -> " .. tostring(n) .. "/4")
            return n
        end
        host.log("debug", "已选中OCR失败 text=[" .. t .. "]")
    end
    return nil
end

local function read_burn_candidates()
    for i = 0, 2 do
        if i > 0 then
            Svc.sleep(180)
            if not refresh_ok() then return nil end
        end
        local t = ocr_text(R.burnSelected)
        local c = burn_count_candidates(t)
        if #c > 0 then return c end
    end
    return nil
end

local function read_burn_selected(expected)
    for i = 0, 4 do
        if i > 0 then
            Svc.sleep(220)
            if not refresh_ok() then return nil end
        end
        local t = ocr_text(R.burnSelected)
        local c = burn_count_candidates(t)
        if #c > 0 then
            local msg = "变还已选中OCR text=[" .. t .. "] cands=" .. join_ints(c)
            if expected ~= nil then msg = msg .. " expect=" .. tostring(expected) end
            host.log("info", msg)
            if expected ~= nil then
                if contains_value(c, expected) then return expected end
            else
                return c[1]
            end
        end
    end
    return nil
end

local function wait_burn_count_change(before, timeout_ms)
    timeout_ms = timeout_ms or 2200
    local deadline = Svc.now_ms() + timeout_ms
    while true do
        if Svc.cancelled() ~= 0 then return nil end
        local c = read_burn_candidates()
        if not c then return nil end
        if contains_value(c, before + 1) then return before + 1 end
        if contains_value(c, before - 1) then return before - 1 end
        if Svc.now_ms() >= deadline then
            if contains_value(c, before) then return before end
            return c[1]
        end
        Svc.sleep(200)
        if not refresh_ok() then return nil end
    end
end

-- ------------------------------------------------------------------ 宝具强化阶段

local function find_np_base_card(item)
    scroll_list_top()
    local still = 0
    local max_level_seen = 0
    local fallback = nil
    for _ = 0, 39 do
        if Svc.cancelled() ~= 0 then return nil end
        if not refresh_ok() then return nil end
        local banned = {}
        local page_cands = {}
        for _ = 0, 15 do
            local loc = locate_servant(item.id, "enhance", banned, 0.86)
            if not loc then break end
            local cx = round_js(loc.center.x)
            local cy = round_js(loc.center.y)
            banned[#banned + 1] = { x = cx, y = cy }
            local lvl = read_card_level("enhance", loc.rect, item.rarity)
            local np = read_np_level(loc.rect, "enhance")
            page_cands[#page_cands + 1] = { loc = loc, lvl = lvl, np = np }
            host.log("debug", "NP基座候选 id=" .. tostring(item.id)
                .. " center=(" .. tostring(cx) .. "," .. tostring(cy) .. ") score="
                .. string.format("%.3f", loc.score or 0)
                .. " lv=" .. tostring(lvl) .. " np=" .. tostring(np)
                .. " expect=" .. tostring(item.np_level))
        end
        for _, c in ipairs(page_cands) do
            if c.lvl ~= nil and c.lvl > max_level_seen then max_level_seen = c.lvl end
        end
        for _, c in ipairs(page_cands) do
            if c.np ~= nil and c.np == item.np_level then
                -- 优先最高等级副本作为基底：避免把 Lv1 副本强化成 NP5 基底、留下高等级 NP1 副本导致变还误判，
                -- 也避免基底卡本身混进素材候选（素材页基底卡不可选，选 Lv1 基底会白白少一份可用素材）。
                if c.lvl ~= nil and c.lvl >= max_level_seen then
                    return { loc = c.loc, np = c.np }
                end
                local lv = c.lvl or 0
                if not fallback or lv > fallback.level then
                    fallback = { loc = c.loc, np = c.np, level = lv }
                end
            end
        end
        local before = take_snapshot(LIST_ROI)
        swipe_list_down()
        Svc.sleep(800)
        if not refresh_ok() then return nil end
        if before == nil then return nil end
        local ratio = diff_ratio(before, LIST_ROI)
        if ratio == nil then return nil end
        if ratio < 0.004 then
            still = still + 1
            if still >= 2 then break end
        else
            still = 0
        end
    end
    if fallback then
        host.log("warn", "未找到最高等级匹配基底，回退最高等级候选 lv="
            .. tostring(fallback.level) .. " np=" .. tostring(fallback.np))
        return { loc = fallback.loc, np = fallback.np }
    end
    return nil
end

local function wait_selected_change(read_fn, before, timeout_ms)
    timeout_ms = timeout_ms or 2000
    local deadline = Svc.now_ms() + timeout_ms
    while true do
        if Svc.cancelled() ~= 0 then return nil end
        local now = read_fn()
        if now == nil then return nil end
        if now ~= before then return now end
        if Svc.now_ms() >= deadline then return now end
        Svc.sleep(250)
        if not refresh_ok() then return nil end
    end
end

local function select_np_materials(item)
    local total_text = ocr_text(R.npMatHeader)
    local total_pair = parse_pair_loose(total_text, item.copies)
    if not total_pair then
        host.log("error", "素材页持有卡牌数量 OCR 失败: [" .. total_text .. "]")
        return false
    end
    if total_pair[1] ~= item.copies then
        host.log("error", "素材页持有卡牌数量不符: 实际=" .. tostring(total_pair[1])
            .. " 计划=" .. tostring(item.copies) .. " text=[" .. total_text .. "]")
        return false
    end
    local selected = read_np_selected()
    if selected == nil or selected ~= 0 then
        host.log("error", "素材页初始已选中数异常: " .. tostring(selected))
        return false
    end
    -- 先枚举本页全部同 ID 卡（选中后绿框会干扰网格检测，所以必须在点击前定位完）。
    local candidates = {}
    local banned = {}
    for _ = 0, 15 do
        if Svc.cancelled() ~= 0 then return false end
        local loc = locate_servant(item.id, "np_finest", banned, 0.86, true)
        if not loc then break end
        local cx = round_js(loc.center.x)
        local cy = round_js(loc.center.y)
        banned[#banned + 1] = { x = cx, y = cy }
        local lvl = read_card_level("np_finest", loc.rect, item.rarity)
        host.log("info", "素材候选 id=" .. tostring(item.id)
            .. " center=(" .. tostring(cx) .. "," .. tostring(cy) .. ") score="
            .. string.format("%.3f", loc.score or 0) .. " lv=" .. tostring(lvl))
        if lvl == 1 then candidates[#candidates + 1] = loc end
    end
    host.log("info", "素材候选合计: id=" .. tostring(item.id)
        .. " lv1=" .. tostring(#candidates) .. " need=" .. tostring(item.count)
        .. " total=" .. tostring(total_pair[1]))
    for _, loc in ipairs(candidates) do
        if selected >= item.count then break end
        if Svc.cancelled() ~= 0 then return false end
        local cx = round_js(loc.center.x)
        local cy = round_js(loc.center.y)
        local before = selected
        tap_located("np", loc, "宝具强化素材卡")
        local now = wait_selected_change(read_np_selected, before, 2200)
        if now == before then
            -- 页面切换/动画未结束时首次点击可能被吞：重试一次再判定不可选。
            Svc.sleep(350)
            if not refresh_ok() then return false end
            tap_located("np", loc, "宝具强化素材卡重试")
            now = wait_selected_change(read_np_selected, before, 2200)
        end
        if now == nil then
            host.log("error", "素材选择后已选中数 OCR 失败")
            return false
        end
        if now == before + 1 then
            selected = now
            host.log("info", "素材已选中: id=" .. tostring(item.id) .. " "
                .. tostring(selected) .. "/" .. tostring(item.count)
                .. " center=(" .. tostring(cx) .. "," .. tostring(cy) .. ")")
        elseif now == before - 1 then
            tap_roi_with_page_evidence("np", { x = cx - 5, y = cy - 5, w = 10, h = 10 }, "素材卡取消选中恢复")
            Svc.sleep(450)
            refresh_ok()
            local restored = read_np_selected()
            host.log("warn", "素材卡已处于选中态，已恢复: count=" .. tostring(restored))
            if restored ~= before then return false end
        else
            host.log("warn", "素材卡不可选，跳过: id=" .. tostring(item.id)
                .. " center=(" .. tostring(cx) .. "," .. tostring(cy) .. ") count=" .. tostring(now))
        end
    end
    return selected == item.count
end

local function verify_np_confirm(old_np, new_np, material_count)
    -- 基底卡随素材数左移：1~2 素材居中（x≈430..620）；3 素材在 x≈300..480；4 素材在 x≈245..420。
    local rois
    if material_count >= 4 then
        rois = {
            { x = 245, y = 392, w = 175, h = 40 },
            { x = 240, y = 390, w = 185, h = 45 },
            { x = 300, y = 390, w = 190, h = 45 },
        }
    elseif material_count == 3 then
        rois = {
            { x = 300, y = 388, w = 190, h = 45 },
            { x = 310, y = 390, w = 180, h = 42 },
            { x = 285, y = 390, w = 200, h = 45 },
            { x = 430, y = 385, w = 190, h = 45 },
        }
    else
        rois = {
            { x = 430, y = 385, w = 190, h = 45 },
            R.npConfirmNp,
            { x = 410, y = 355, w = 420, h = 115 },
        }
    end
    local old_s = tostring(old_np)
    local new_s = tostring(new_np)
    for _, roi in ipairs(rois) do
        local t = ocr_text(roi)
        local digits = t:gsub("%D", "")
        local i_old = digits:find(old_s, 1, true)
        local i_new = nil
        if i_old then i_new = digits:find(new_s, i_old + 1, true) end
        local ok = i_old ~= nil and i_new ~= nil and i_new > i_old
        host.log("info", "宝具强化确认 OCR roi=" .. json.encode(roi)
            .. " text=[" .. t .. "] old=" .. old_s .. " new=" .. new_s
            .. " ok=" .. tostring(ok))
        if ok then return true end
    end
    return false
end

local function wait_np_upgrade_result()
    for _ = 0, 59 do
        if Svc.cancelled() ~= 0 then return false end
        if not refresh_ok() then return false end
        if is_np_base_select() or is_np_empty() or is_np_base_selected() or is_terminal() then
            return true
        end
        -- 宝具等级提升结果页：「请点击游戏界面」由 settle/tap_hint_core 识别，点击后回到宝具强化空页。
        local core = match_hit("settle/tap_hint_core", TH.tapHintCore, R.resultTouch)
        if core then
            tap_hit(core, "宝具强化结果提示")
            Svc.sleep(900)
        elseif tap_template("enhance/tap_hint", TH.tapHint, R.tapHint) then
            Svc.sleep(700)
        else
            local done_hit = match_hit("enhance/complete_mark", TH.complete, R.completeMark)
            if not done_hit then
                done_hit = match_hit("enhance/all_done", TH.allDone, R.allDoneSlot)
            end
            if done_hit then
                tap_roi_with_hit(done_hit, R.resultTouch, "宝具强化结果页触摸")
                Svc.sleep(700)
            else
                Svc.sleep(500)
            end
        end
    end
    return false
end

local function num_or_zero(v)
    if type(v) == "number" then return v end
    return 0
end

local function execute_one_np_upgrade(item)
    if not enter_np_screen() then
        host.log("error", "进入宝具强化页失败: id=" .. tostring(item.id))
        return false
    end
    if not tap_template("enhance/np_pick_servant", TH.npPick, R.npPick) then
        host.log("error", "未能点击选择强化从者入口")
        return false
    end
    if not wait_for(is_np_base_select, 6000) then
        host.log("error", "未进入宝具强化从者选择列表")
        return false
    end
    if not list_scale.ensure_finest_list() then
        host.log("error", "宝具强化从者列表未能切到最密档（fail-closed）")
        return false
    end
    Svc.sleep(500)
    if not refresh_ok() then return false end
    local base = find_np_base_card(item)
    if not base then
        host.log("error", "未找到期望 NP 的基座卡: id=" .. tostring(item.id)
            .. " expectNp=" .. tostring(item.np_level))
        return false
    end
    host.log("info", "宝具强化基座命中: " .. tostring(item.name)
        .. " id=" .. tostring(item.id) .. " NP=" .. tostring(base.np)
        .. " score=" .. string.format("%.3f", base.loc.score or 0))
    tap_located("np", base.loc, "宝具强化基座卡")
    if not wait_for(is_np_base_selected, 6000) then
        host.log("error", "选择基座后未进入素材槽页面")
        return false
    end
    if not tap_template("enhance/np_material_slot", TH.npSlot, R.npSlot) then
        host.log("error", "未找到强化用素材槽")
        return false
    end
    if not wait_for(is_np_material_select, 6000) then
        host.log("error", "未进入宝具强化素材选择列表")
        return false
    end
    if not list_scale.ensure_finest_list() then
        host.log("error", "宝具强化素材列表未能切到最密档（fail-closed）")
        return false
    end
    Svc.sleep(700)
    if not refresh_ok() then return false end
    if not select_np_materials(item) then
        host.log("error", "素材选择失败: id=" .. tostring(item.id) .. " need=" .. tostring(item.count))
        return false
    end
    if not tap_template("enhance/np_decide", TH.npDecide, R.npDecide) then
        host.log("error", "未找到素材决定按钮")
        return false
    end
    if not wait_for(function()
        return match_hit("enhance/upgrade_btn", TH.upgrade, R.upgradeBtn) ~= nil
    end, 6000) then
        host.log("error", "素材决定后未回到强化确认页")
        return false
    end
    if not tap_template("enhance/upgrade_btn", TH.upgrade, R.upgradeBtn) then
        host.log("error", "未找到强化按钮")
        return false
    end
    if not wait_for(is_np_confirm, 6000) then
        host.log("error", "未弹出宝具强化二次确认框")
        return false
    end
    local old_np = num_or_zero(item.np_level)
    local new_np = math.min(5, old_np + item.count)
    if not verify_np_confirm(old_np, new_np, item.count) then
        tap_template("enhance/np_confirm_cancel", TH.cancel, R.dialogCancel)
        Svc.sleep(700)
        host.log("error", "宝具强化确认框 NP 结果校验失败，已取消")
        return false
    end
    if not tap_template("enhance/confirm_btn", TH.confirm, R.confirmBtn) then
        host.log("error", "未找到宝具强化确认按钮")
        return false
    end
    Svc.sleep(1200)
    if not wait_np_upgrade_result() then
        host.log("error", "宝具强化结果页未回到已知界面")
        return false
    end
    return true
end

local function push_action(report, id, name, action, count, status, detail)
    report.actions[#report.actions + 1] = {
        id = id,
        name = name,
        action = action,
        count = count,
        status = status,
        detail = detail,
    }
end

local function execute_np_phase(plan, report)
    local items = {}
    for _, x in ipairs(plan.servants or {}) do
        if type(x) == "table" and x.action == "FEED_NP" then items[#items + 1] = x end
    end
    host.log("info", "开始宝具强化阶段: " .. tostring(#items) .. " 名 / 共 "
        .. tostring(plan.summary.servants_feed_np) .. " 份素材")
    for _, item in ipairs(items) do
        if Svc.cancelled() ~= 0 then return false end
        local ok = execute_one_np_upgrade(item)
        push_action(report, item.id, item.name, "FEED_NP", item.count,
            ok and "done" or "failed",
            "NP" .. tostring(item.np_level) .. "->"
                .. tostring(math.min(5, num_or_zero(item.np_level) + item.count))
                .. " feed=" .. tostring(item.count))
        if not ok then
            report.warnings[#report.warnings + 1] = "宝具强化失败，已停机保留现场: "
                .. tostring(item.id) .. " " .. tostring(item.name)
            return false
        end
        host.log("info", "宝具强化完成: " .. tostring(item.id) .. " "
            .. tostring(item.name) .. " feed=" .. tostring(item.count))
        if not ensure_terminal() then
            host.log("error", "宝具强化后未能回到终端")
            return false
        end
    end
    return true
end

-- ------------------------------------------------------------------ 灵基变还阶段

local function is_burn_title()
    return match_hit("shop/burn_title", TH.burnTitle, R.burnTitle) ~= nil
end

local function is_burn_confirm()
    return match_hit("shop/burn_confirm_cancel", TH.burnConfirm, R.dialogCancel) ~= nil
        and match_hit("shop/burn_confirm_exec", TH.burnConfirm, R.dialogConfirm) ~= nil
end

local function enter_burn_screen()
    for _ = 1, 4 do
        if not ensure_terminal() then
            host.log("warn", "进入灵基变还前未能回到终端")
            return false
        end
        Svc.sleep(700)
        if not refresh_ok() then return false end
        local drawer_ok = true
        if not is_drawer_open() then
            if not tap_template("inventory/menu", TH.mainMenu, R.mainMenu) then
                host.log("warn", "未找到终端菜单按钮")
                Svc.sleep(500)
                drawer_ok = false
            else
                Svc.sleep(400)
            end
        end
        if drawer_ok then
            if not wait_for(function()
                return match_hit("shop/menu_shop_icon", TH.menuShop, R.menuShop) ~= nil
            end, 3000) then
                host.log("warn", "菜单抽屉未出现商店入口")
                if is_drawer_open() then
                    tap_template("shop/menu_close", TH.menuClose, R.menuClose)
                    Svc.sleep(500)
                end
            elseif tap_template("shop/menu_shop_icon", TH.menuShop, R.menuShop) then
                if not wait_for(function()
                    return match_hit("shop/burn_entry", TH.burnEntry, R.burnEntry) ~= nil
                end, 10000) then
                    host.log("warn", "商店页未找到灵基变还入口")
                elseif tap_template("shop/burn_entry", TH.burnEntry, R.burnEntry) then
                    if wait_for(is_burn_title, 10000) then
                        if not list_scale.ensure_finest_list() then
                            host.log("warn", "灵基变还列表未能确认最密档")
                            return false
                        end
                        Svc.sleep(700)
                        return refresh_ok()
                    end
                    host.log("warn", "点击灵基变还入口后未进入列表页")
                end
            end
        end
    end
    return false
end

local function open_burn_filter_modal()
    if burn_filter_modal_open() then return true end
    for _ = 1, 4 do
        if not refresh_ok() then return false end
        if burn_filter_modal_open() then return true end
        local btn = match_hit("enhance/filter_btn_active", 0.05, BURN_FILTER.filterBtnSearch)
        if not btn then btn = match_hit("inventory/filter_btn_blue", 0.06, BURN_FILTER.filterBtnSearch) end
        if not btn then btn = match_hit("enhance/filter_btn", 0.10, BURN_FILTER.filterBtnSearch) end
        if not btn then
            Svc.sleep(300)
        else
            tap_hit(btn, "变还筛选按钮")
            for _ = 1, 8 do
                Svc.sleep(200)
                if not refresh_ok() then return false end
                if burn_filter_modal_open() then return true end
            end
        end
    end
    return false
end

local function reset_burn_filter_modal()
    for _ = 1, 4 do
        if not refresh_ok() then return false end
        local h = match_hit("inventory/filter_reset", 0.05, BURN_FILTER.filterReset)
        if not h then h = match_hit("giftbox/初始设定按钮", 0.25, BURN_FILTER.filterReset) end
        if not h then
            Svc.sleep(250)
        else
            tap_hit(h, "筛选回初始设定")
            Svc.sleep(350)
            return refresh_ok()
        end
    end
    return false
end

local function confirm_burn_filter_modal()
    if not refresh_ok() then return false end
    local h = match_hit("archive/decide_btn", 0.02, BURN_FILTER.filterDecide)
    if not h then return false end
    tap_hit(h, "筛选决定")
    for _ = 1, 10 do
        Svc.sleep(200)
        if not refresh_ok() then return false end
        if not burn_filter_modal_open() then return true end
    end
    return false
end

local function cancel_burn_filter_modal()
    if not refresh_ok() then return false end
    local h = match_hit("archive/cancel_btn", 0.02, BURN_FILTER.filterCancel)
    if not h then return false end
    tap_hit(h, "筛选取消")
    for _ = 1, 8 do
        Svc.sleep(180)
        if not refresh_ok() then return false end
        if not burn_filter_modal_open() then return true end
    end
    return false
end

local function hit_rect_of(h)
    return {
        x = math.max(0, round_js(h.x - h.w / 2)),
        y = math.max(0, round_js(h.y - h.h / 2)),
        w = math.max(1, round_js(h.w)),
        h = math.max(1, round_js(h.h)),
    }
end

local function hit_is_light(h)
    local c, err = host.avg_color(hit_rect_of(h))
    if not c then
        host.log("warn", "bag_tidy: avg_color 失败: " .. tostring(err))
        return nil
    end
    local mn = math.min(c.r, c.g, c.b)
    -- 未选中为蓝底（min≈50），选中后变亮白/高亮（min≥120）。
    return mn >= 120
end

local function scroll_burn_filter_top()
    if not refresh_ok() then return false end
    if scrollbar.is_scrollbar_at_top(FILTER_PANEL_SCROLL_OPTS) then return true end
    for _ = 1, 3 do
        if scrollbar.is_scrollbar_at_top(FILTER_PANEL_SCROLL_OPTS) then return true end
        local r = scrollbar.scroll_to_top(FILTER_PANEL_SCROLL_OPTS)
        if r == "reached" or r == "left_page" then return true end
        Svc.sleep(250)
        if not refresh_ok() then return false end
    end
    -- 回退：仅当滚动条识别/拖动异常时，少量内容滑动（最多 4 次）。
    host.log("warn", "筛选面板滚动条回顶未确认，回退少量内容滑动")
    for _ = 1, 4 do
        if scrollbar.is_scrollbar_at_top(FILTER_PANEL_SCROLL_OPTS) then return true end
        local before = take_snapshot(BURN_FILTER.panelInner)
        host.swipe(700 / 1280, 190 / 720, 700 / 1280, 520 / 720, 380, 0)
        Svc.sleep(350)
        if not refresh_ok() then return false end
        if before == nil then return false end
        local ratio = diff_ratio(before, BURN_FILTER.panelInner)
        if ratio == nil then return false end
        if ratio < 0.01 then return true end
    end
    return true
end

--- 灵基变还前强制在游戏筛选面板里只勾选 ★1/★2/★3，并二次确认 ★4/★5 未被选中（fail-closed）。
--- 这样列表里根本不显示 4★/5★，即使定位异常也不可能误选高星从者。
local function apply_burn_rarity_filter()
    if not open_burn_filter_modal() then
        host.log("error", "变还筛选面板未打开")
        return false
    end
    if not reset_burn_filter_modal() then
        host.log("error", "变还筛选未找到「回到初始设定」按钮")
        cancel_burn_filter_modal()
        return false
    end
    Svc.sleep(300)
    if not refresh_ok() then return false end
    if not scroll_burn_filter_top() then return false end
    Svc.sleep(200)
    if not refresh_ok() then return false end
    local all_stars = { "archive/star5", "archive/star4", "archive/star3", "archive/star2", "archive/star1" }
    for _, tpl in ipairs(all_stars) do
        local h = match_hit(tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow)
        if not h or hit_is_light(h) ~= false then
            host.log("error", "变还筛选重置后星级按钮状态异常: " .. tpl)
            cancel_burn_filter_modal()
            return false
        end
    end
    for _, tpl in ipairs({ "archive/star3", "archive/star2", "archive/star1" }) do
        local h_now = match_hit(tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow)
        if not h_now then
            host.log("error", "变还筛选未找到星级按钮: " .. tpl)
            cancel_burn_filter_modal()
            return false
        end
        tap_hit(h_now, "变还筛选星级 " .. tpl)
        local unselected_blue_gone = false
        for _ = 1, 8 do
            Svc.sleep(150)
            if not refresh_ok() then return false end
            if match_hit(tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow) == nil then
                unselected_blue_gone = true
                break
            end
        end
        if not unselected_blue_gone then
            host.log("error", "变还筛选点击后仍为未选中态: " .. tpl)
            cancel_burn_filter_modal()
            return false
        end
        local light = false
        for _ = 1, 6 do
            if hit_is_light(h_now) == true then
                light = true
                break
            end
            Svc.sleep(120)
            if not refresh_ok() then return false end
        end
        if not light then
            host.log("error", "变还筛选星级按钮未确认变亮: " .. tpl)
            cancel_burn_filter_modal()
            return false
        end
    end
    -- 安全拦截：★4/★5 必须保持未选中蓝底模板。
    for _, tpl in ipairs({ "archive/star5", "archive/star4" }) do
        if match_hit(tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow) == nil then
            host.log("error", "变还筛选安全拦截: 检测到高星按钮被选中 " .. tpl)
            cancel_burn_filter_modal()
            return false
        end
    end
    -- 滚动到「种类」区：只勾选「从者」，排除经验值（种火）/芙芙。
    local kind_found = false
    for _ = 1, 14 do
        if Svc.cancelled() ~= 0 then return false end
        if not refresh_ok() then return false end
        if match_hit("archive/servant_btn", 0.02, BURN_FILTER.kindArea) ~= nil then
            kind_found = true
            break
        end
        local before = take_snapshot(BURN_FILTER.panelInner)
        host.swipe(700 / 1280, 520 / 720, 700 / 1280, 340 / 720, 400, 100)
        Svc.sleep(450)
        if not refresh_ok() then return false end
        if match_hit("archive/servant_btn", 0.02, BURN_FILTER.kindArea) ~= nil then
            kind_found = true
            break
        end
        if before == nil then break end
        local ratio = diff_ratio(before, BURN_FILTER.panelInner)
        if ratio == nil or ratio < 0.008 then break end
    end
    if not kind_found then
        host.log("error", "变还筛选未找到种类区（从者/经验值/芙芙）")
        cancel_burn_filter_modal()
        return false
    end
    for _, tpl in ipairs({ "archive/servant_btn", "archive/exp_btn", "archive/fou_btn" }) do
        local h = match_hit(tpl, 0.02, BURN_FILTER.kindArea)
        if not h or hit_is_light(h) ~= false then
            host.log("error", "变还筛选重置后种类按钮状态异常: " .. tpl)
            cancel_burn_filter_modal()
            return false
        end
    end
    local svt = match_hit("archive/servant_btn", 0.02, BURN_FILTER.kindArea)
    if not svt then
        host.log("error", "变还筛选未定位到种类「从者」按钮")
        cancel_burn_filter_modal()
        return false
    end
    tap_hit(svt, "变还筛选种类从者")
    local svt_selected = false
    for _ = 1, 8 do
        Svc.sleep(150)
        if not refresh_ok() then return false end
        if match_hit("archive/servant_btn", 0.02, BURN_FILTER.kindArea) == nil then
            svt_selected = true
            break
        end
    end
    if not svt_selected then
        host.log("error", "变还筛选点击种类「从者」后仍为未选中态")
        cancel_burn_filter_modal()
        return false
    end
    local svt_light = false
    for _ = 1, 6 do
        if hit_is_light(svt) == true then
            svt_light = true
            break
        end
        Svc.sleep(120)
        if not refresh_ok() then return false end
    end
    if not svt_light then
        host.log("error", "变还筛选种类「从者」未确认变亮")
        cancel_burn_filter_modal()
        return false
    end
    -- 安全拦截：经验值/芙芙必须保持未选中蓝底模板。
    for _, tpl in ipairs({ "archive/exp_btn", "archive/fou_btn" }) do
        if match_hit(tpl, 0.02, BURN_FILTER.kindArea) == nil then
            host.log("error", "变还筛选安全拦截: 检测到非从者种类被选中 " .. tpl)
            cancel_burn_filter_modal()
            return false
        end
    end
    if not confirm_burn_filter_modal() then
        host.log("error", "变还筛选决定关闭失败")
        return false
    end
    Svc.sleep(700)
    if not refresh_ok() then return false end
    host.log("info", "灵基变还筛选已应用: 稀有度仅 ★1/★2/★3 + 种类仅 从者（已确认 ★4/★5、经验值、芙芙未选中）")
    return true
end

local function enumerate_burn_lv1_on_page(item)
    local out = {}
    local banned = {}
    for _ = 0, 27 do
        if Svc.cancelled() ~= 0 then break end
        local loc = locate_servant(item.id, "burn", banned, 0.86, false)
        if not loc then break end
        local cx = round_js(loc.center.x)
        local cy = round_js(loc.center.y)
        banned[#banned + 1] = { x = cx, y = cy }
        local lvl = read_card_level("burn", loc.rect, item.rarity)
        host.log("debug", "变还候选 id=" .. tostring(item.id)
            .. " center=(" .. tostring(cx) .. "," .. tostring(cy) .. ") score="
            .. string.format("%.3f", loc.score or 0) .. " lv=" .. tostring(lvl))
        if lvl == 1 then out[#out + 1] = loc end
    end
    return out
end

local function select_burn_card_copies(item, selected_start)
    local remaining = item.count
    local selected = selected_start
    scroll_list_top(BURN_LIST_SCROLL_OPTS)
    local still = 0
    for _ = 0, 39 do
        if remaining <= 0 then break end
        if Svc.cancelled() ~= 0 then return nil end
        if not refresh_ok() then return nil end
        local lv1 = enumerate_burn_lv1_on_page(item)
        for _, loc in ipairs(lv1) do
            if remaining <= 0 then break end
            if Svc.cancelled() ~= 0 then return nil end
            local cx = round_js(loc.center.x)
            local cy = round_js(loc.center.y)
            local before = selected
            tap_located("burn", loc, "灵基变还卡")
            local now = wait_burn_count_change(before, 2200)
            if now == before then
                Svc.sleep(350)
                if not refresh_ok() then return nil end
                tap_located("burn", loc, "灵基变还卡重试")
                now = wait_burn_count_change(before, 2200)
            end
            if now == nil then
                host.log("error", "变还选择后已选中数 OCR 失败")
                return nil
            end
            if now == before + 1 then
                selected = now
                remaining = remaining - 1
                host.log("info", "变还已选中: id=" .. tostring(item.id) .. " "
                    .. tostring(item.count - remaining) .. "/" .. tostring(item.count)
                    .. " center=(" .. tostring(cx) .. "," .. tostring(cy) .. ")")
            elseif now == before - 1 then
                tap_roi_with_page_evidence("burn", { x = cx - 5, y = cy - 5, w = 10, h = 10 }, "变还卡取消选中恢复")
                Svc.sleep(400)
                if not refresh_ok() then return nil end
                local restored = read_burn_selected(before)
                if restored == nil then return nil end
            else
                host.log("warn", "变还卡不可选，跳过: id=" .. tostring(item.id)
                    .. " center=(" .. tostring(cx) .. "," .. tostring(cy) .. ") count=" .. tostring(now))
            end
        end
        if remaining <= 0 then break end
        local snap = take_snapshot(LIST_ROI)
        swipe_list_down()
        Svc.sleep(800)
        if not refresh_ok() then return nil end
        if snap == nil then return nil end
        local ratio = diff_ratio(snap, LIST_ROI)
        if ratio == nil then return nil end
        if ratio < 0.004 then
            still = still + 1
            if still >= 2 then break end
        else
            still = 0
        end
    end
    local added = selected - selected_start
    if remaining > 0 then
        host.log("warn", "变还可选副本不足，按实际可选数量继续: id=" .. tostring(item.id)
            .. " 计划=" .. tostring(item.count) .. " 实际可选=" .. tostring(added)
            .. " 还差=" .. tostring(remaining))
    end
    return { total = selected, added = added }
end

local function clean_ocr_line(raw)
    local s = raw:gsub("\227\128\128", " ")
    s = s:gsub("%s+", " ")
    s = trim_ws(s)
    return s
end

local function verify_burn_dialog(expected_qp, expected_prisms)
    -- 整段大 ROI 多行 OCR 会返回空串，改为对「收益」单行做小 ROI 多次识别（OCR 对裁剪偏移敏感）。
    local rois = {
        R.burnDialogRewards,
        { x = 330, y = 492, w = 620, h = 28 },
        { x = 320, y = 488, w = 640, h = 34 },
        { x = 330, y = 495, w = 620, h = 26 },
    }
    for attempt = 1, 3 do
        if attempt > 1 then
            Svc.sleep(300)
            if not refresh_ok() then return false end
        end
        for _, roi in ipairs(rois) do
            local raw = ocr_text(roi)
            local clean = clean_ocr_line(raw)
            if #clean > 0 then
                local parsed = clean:gsub("：", ":"):gsub("，", ",")
                local qp_m = parsed:match("量子%s*:?%s*([0-9][0-9,]*)%s*量子")
                local rare_m = parsed:match("稀有魔力棱镜%s*:?%s*([0-9][0-9,]*)")
                local rare_idx = clean:find("稀有魔力棱镜", 1, true)
                local before_rare = clean
                if rare_idx then
                    before_rare = clean:sub(1, rare_idx - 1):gsub("：", ":"):gsub("，", ",")
                end
                local pr_m = before_rare:match("魔力棱镜%s*:?%s*([0-9][0-9,]*)")
                local qp = qp_m and parse_ocr_int(qp_m) or nil
                local pr = pr_m and parse_ocr_int(pr_m) or nil
                local rare = rare_m and parse_ocr_int(rare_m) or nil
                local ok = qp == expected_qp and pr == expected_prisms and rare == 0
                host.log("info", "灵基变还确认框 OCR[" .. json.encode(roi)
                    .. "]: [" .. clean .. "] qp=" .. tostring(qp) .. "/" .. tostring(expected_qp)
                    .. " prisms=" .. tostring(pr) .. "/" .. tostring(expected_prisms)
                    .. " rare=" .. tostring(rare) .. " ok=" .. tostring(ok))
                if ok then return true end
            end
        end
    end
    return false
end

local function wait_after_burn_confirm()
    for _ = 0, 59 do
        if Svc.cancelled() ~= 0 then return false end
        if not refresh_ok() then return false end
        if is_burn_title() and not is_burn_confirm() then return true end
        if is_terminal() then return true end
        local core = match_hit("settle/tap_hint_core", TH.tapHintCore, R.resultTouch)
        if core then
            tap_hit(core, "变还结果提示")
            Svc.sleep(900)
        elseif tap_template("enhance/tap_hint", TH.tapHint, R.tapHint) then
            Svc.sleep(700)
        else
            local done_hit = match_hit("enhance/complete_mark", TH.complete, R.completeMark)
            if not done_hit then
                done_hit = match_hit("enhance/all_done", TH.allDone, R.allDoneSlot)
            end
            if done_hit then
                tap_roi_with_hit(done_hit, R.resultTouch, "变还结果页触摸")
                Svc.sleep(700)
            else
                -- 灵基变还结果弹窗（「已变还对象。」+ 底部居中「关闭」按钮）→ 点击关闭回到变还列表。
                local close_btn = match_hit("enhance/close_btn", 0.05, { x = 450, y = 560, w = 400, h = 150 })
                if close_btn then
                    tap_hit(close_btn, "灵基变还结果关闭")
                    Svc.sleep(900)
                else
                    Svc.sleep(500)
                end
            end
        end
    end
    return false
end

local function execute_burn_phase(plan, audit, report)
    local items = {}
    local total = 0
    for _, x in ipairs(plan.servants or {}) do
        if type(x) == "table" and x.action == "BURN" then
            items[#items + 1] = x
            total = total + (x.count or 0)
        end
    end
    host.log("info", "开始灵基变还阶段: " .. tostring(#items) .. " 名 / 共 "
        .. tostring(total) .. " 份多余副本")
    if total <= 0 then return true end
    if total > 500 then
        host.log("error", "变还总数超过单批硬上限: " .. tostring(total))
        return false
    end
    local audit_level = {}
    local held = nil
    if type(audit) == "table" and audit ~= json.null then held = audit.held_servants end
    if type(held) == "table" and held ~= json.null then
        for _, s in ipairs(held) do
            if type(s) == "table" and s ~= json.null and type(s.id) == "string" then
                local lv = -1
                if type(s.level) == "number" then
                    if s.level >= 0 then lv = math.floor(s.level) else lv = math.ceil(s.level) end
                end
                audit_level[s.id] = lv
            end
        end
    end
    for _, item in ipairs(items) do
        local lv = audit_level[item.id]
        if lv == nil then lv = -1 end
        if lv <= 1 then
            host.log("error", "拒绝变还基底等级<=1的从者（无法区分Lv1基底与多余副本）: "
                .. tostring(item.id) .. " lv=" .. tostring(lv))
            return false
        end
    end
    -- 灵基变还收益（实测 2026-12-21）：3★ = 1,000 QP + 3 魔力棱镜/张；2★ = 500 QP + 0 魔力棱镜/张。
    if not enter_burn_screen() then
        host.log("error", "进入灵基变还页面失败")
        return false
    end
    if not apply_burn_rarity_filter() then
        host.log("error", "灵基变还稀有度筛选未确认，拒绝选卡（fail-closed）")
        return false
    end
    local selected = read_burn_selected(0)
    if selected == nil then
        host.log("error", "灵基变还已选中数 OCR 失败（期望 0）")
        return false
    end
    if selected ~= 0 then
        if not tap_template("shop/burn_clear_all", TH.burnClear, R.burnClear) then
            host.log("error", "灵基变还初始已选中数非 0 且无法清除: " .. tostring(selected))
            return false
        end
        Svc.sleep(600)
        if not refresh_ok() then return false end
        selected = read_burn_selected(0)
        if selected ~= 0 then
            host.log("error", "清除全部选择后已选中数仍非 0: " .. tostring(selected))
            return false
        end
    end
    local actual_total = 0
    local actual_prisms = 0
    local actual_qp = 0
    for _, item in ipairs(items) do
        if Svc.cancelled() ~= 0 then return false end
        local picked = select_burn_card_copies(item, selected)
        if picked == nil then
            push_action(report, item.id, item.name, "BURN", 0, "failed",
                "selected=0/" .. tostring(item.count))
            report.warnings[#report.warnings + 1] = "灵基变还选卡失败，已停机保留现场: "
                .. tostring(item.id) .. " " .. tostring(item.name)
            return false
        end
        selected = picked.total
        local added = picked.added
        actual_total = actual_total + added
        actual_prisms = actual_prisms + added * (item.rarity == 3 and 3 or 0)
        actual_qp = actual_qp + added * (item.rarity >= 3 and 1000 or 500)
        push_action(report, item.id, item.name, "BURN", added,
            added > 0 and "done" or "skipped",
            "selected=" .. tostring(added) .. "/" .. tostring(item.count))
        if added < item.count then
            report.warnings[#report.warnings + 1] = "变还可选副本不足，按实际可选数量处理: "
                .. tostring(item.id) .. " " .. tostring(item.name)
                .. " 实际=" .. tostring(added) .. "/计划=" .. tostring(item.count)
        end
        if added > 0 then
            host.log("info", "灵基变还已选中: " .. tostring(item.id) .. " "
                .. tostring(item.name) .. " x" .. tostring(added)
                .. "（计划 " .. tostring(item.count) .. "）")
        else
            host.log("warn", "变还无可选 Lv1 副本，跳过: " .. tostring(item.id) .. " " .. tostring(item.name))
        end
    end
    if actual_total <= 0 then
        host.log("warn", "本批没有实际可选的变还副本，跳过确认执行")
        return true
    end
    local final_selected = read_burn_selected(actual_total)
    if final_selected == nil then
        host.log("error", "灵基变还最终已选中数 OCR 无法确认期望值: " .. tostring(actual_total))
        return false
    end
    if not tap_template("shop/burn_decide", TH.burnDecide, R.burnDecide) then
        host.log("error", "未找到灵基变还决定按钮")
        return false
    end
    -- 二次确认框有两种：普通确认框（取消+变还）；若选中项含「已强化」灵基，会弹出
    -- 「灵基变还对象确认(已强化)」警告框（取消+锁定决定+滑动条），必须取消并停机（fail-closed）。
    local dialog_kind = "none"
    local enhanced_streak = 0
    local confirm_deadline = Svc.now_ms() + 9000
    while true do
        if Svc.cancelled() ~= 0 then return false end
        if not refresh_ok() then return false end
        if is_burn_confirm() then
            dialog_kind = "normal"
            break
        end
        local cancel_only = match_hit("shop/burn_confirm_cancel", TH.burnConfirm, R.dialogCancel) ~= nil
            and match_hit("shop/burn_confirm_exec", TH.burnConfirm, R.dialogConfirm) == nil
        if cancel_only then
            enhanced_streak = enhanced_streak + 1
            if enhanced_streak >= 2 then
                dialog_kind = "enhanced"
                break
            end
        else
            enhanced_streak = 0
        end
        if Svc.now_ms() >= confirm_deadline then break end
        Svc.sleep(300)
    end
    if dialog_kind == "enhanced" then
        host.log("error", "灵基变还弹出「包含已经完成强化的灵基」警告：选中项含已强化副本（可能误选 Lv1 NP5 基底），已取消并停机")
        if tap_template("shop/burn_confirm_cancel", TH.burnConfirm, R.dialogCancel) then
            Svc.sleep(700)
        end
        return false
    end
    if dialog_kind ~= "normal" then
        host.log("error", "未弹出灵基变还二次确认框")
        return false
    end
    if not verify_burn_dialog(actual_qp, actual_prisms) then
        host.log("error", "灵基变还确认框数量/收益校验失败，已取消")
        if tap_template("shop/burn_confirm_cancel", TH.burnConfirm, R.dialogCancel) then
            Svc.sleep(700)
        end
        return false
    end
    if not tap_template("shop/burn_confirm_exec", TH.burnConfirm, R.dialogConfirm) then
        host.log("error", "未找到灵基变还确认执行按钮")
        return false
    end
    Svc.sleep(1200)
    if not wait_after_burn_confirm() then
        host.log("error", "灵基变还确认后未回到列表页")
        return false
    end
    if is_burn_title() then
        local after = read_burn_selected(0)
        if after == nil then
            host.log("warn", "灵基变还完成后已选中数未确认归零")
        end
    end
    if not ensure_terminal() then
        host.log("warn", "灵基变还完成后未能自动回到终端")
    end
    return true
end

-- ------------------------------------------------------------------ 输出 JSON 整理

local function mark_array(t)
    if type(t) == "table" then setmetatable(t, json.array_mt) end
    return t
end

local function normalize_plan_for_json(plan)
    plan.warnings = mark_array(plan.warnings or {})
    plan.notes = mark_array(plan.notes or {})
    plan.servants = mark_array(plan.servants or {})
    for _, item in ipairs(plan.servants) do
        if type(item) == "table" then
            if item.np_level == nil then item.np_level = json.null end
            item.require_runtime_checks = mark_array(item.require_runtime_checks or {})
        end
    end
    for _, key in ipairs({ "embers", "equips" }) do
        local arr = mark_array(plan[key] or {})
        plan[key] = arr
        for _, item in ipairs(arr) do
            if type(item) == "table" then
                item.require_runtime_checks = mark_array(item.require_runtime_checks or {})
            end
        end
    end
    if plan.audit_generated_at_epoch == nil then plan.audit_generated_at_epoch = json.null end
end

-- ------------------------------------------------------------------ 主流程

local function run_bag_tidy(raw_options)
    local o = raw_options
    if type(raw_options) == "table" and raw_options ~= json.null
        and type(raw_options.opts) == "table" and raw_options.opts ~= json.null then
        o = raw_options.opts
    end
    if type(o) ~= "table" or o == json.null then o = {} end
    local dry_run = opts_mod.as_bool(o.dry_run, true)
    local confirm_burn = opts_mod.as_bool(o.confirm_burn, false)
    local phase_raw = "np"
    if type(o.phase) == "string" then
        phase_raw = trim_ws(o.phase):lower()
    end
    local phase = ""
    if phase_raw == "burn" then phase = "burn" elseif phase_raw == "np" then phase = "np" end
    local max_override_raw = opts_mod.as_int(o.max_per_run, 0)
    local max_per_run_override = nil
    if max_override_raw > 0 then max_per_run_override = max_override_raw end

    if not dry_run and not confirm_burn then
        host.log("error", "实机执行必须同时设置 dry_run=false 且 confirm_burn=true（显式确认强化/变还），拒绝盲点")
        return false
    end
    if not dry_run and phase == "" then
        host.log("error", "phase 仅支持 np / burn（两阶段之间必须重跑 flow:bag_scan 复扫确认 NP=5）")
        return false
    end

    local audit_file = cleanup_policy.COLLECTION_AUDIT_FILE
    local policy_file = cleanup_policy.CLEANUP_POLICY_FILE
    local plan_file = cleanup_policy.CLEANUP_PLAN_FILE

    local audit_raw, audit_rerr = host.read_data(audit_file)
    if audit_raw == false then
        host.log("error", "读取 " .. audit_file .. " 失败: " .. tostring(audit_rerr))
        return false
    end
    if audit_raw == nil or audit_raw == json.null then
        host.log("error", "未找到 " .. audit_file .. "，请先运行 flow:bag_scan 生成盘点审计")
        return false
    end

    local audit, audit_jerr = json.decode(audit_raw)
    if audit == nil or audit == json.null or type(audit) ~= "table" then
        host.log("error", "解析 " .. audit_file .. " 失败: " .. tostring(audit_jerr or "audit 非对象"))
        return false
    end

    local policy_raw, policy_rerr = host.read_data(policy_file)
    if policy_raw == false then
        host.log("warn", "读取 " .. policy_file .. " 失败，改用全空白名单默认策略（不碰任何资产）: "
            .. tostring(policy_rerr))
        policy_raw = nil
    elseif policy_raw == json.null then
        policy_raw = nil
    end

    local parsed_policy = nil
    local policy_warnings = {}
    if not policy_raw then
        host.log("info", "未找到 " .. policy_file .. "，使用全空白名单默认策略（不会规划任何归还/变还）；配置方法见 docs/cleanup-policy.md")
        parsed_policy = cleanup_policy.create_default_policy()
    else
        local decoded, decode_err = json.decode(policy_raw)
        if decoded == nil then
            policy_warnings[#policy_warnings + 1] = "cleanup_policy.json 解析失败，fail-closed 改用全空白名单（不碰任何资产）: "
                .. tostring(decode_err)
            parsed_policy = cleanup_policy.create_default_policy()
        else
            parsed_policy = decoded
        end
    end

    local normalized = cleanup_policy.normalize_policy(parsed_policy)
    local plan = cleanup_policy.plan_cleanup(audit, normalized.policy, {
        max_per_run_override = max_per_run_override,
    })
    local merged_warnings = {}
    for _, w in ipairs(policy_warnings) do merged_warnings[#merged_warnings + 1] = w end
    for _, w in ipairs(normalized.warnings or {}) do merged_warnings[#merged_warnings + 1] = w end
    for _, w in ipairs(plan.warnings or {}) do merged_warnings[#merged_warnings + 1] = w end
    plan.warnings = merged_warnings
    if #plan.warnings > 0 then plan.executable = false end

    normalize_plan_for_json(plan)
    local plan_ok, plan_err = host.write_data(plan_file, json.encode(plan))
    if not plan_ok then
        host.log("error", "写入 " .. plan_file .. " 失败: " .. tostring(plan_err))
        return false
    end

    local s = plan.summary
    host.log("info",
        "整理规划已写入 " .. plan_file .. ": "
            .. "从者[BURN=" .. tostring(s.servants_burn)
            .. " FEED_NP=" .. tostring(s.servants_feed_np)
            .. " 满宝后预估BURN=" .. tostring(s.servants_burn_after_np5_est)
            .. " DEFER=" .. tostring(s.servants_deferred_cap)
            .. " KEEP项=" .. tostring(s.servants_keep_entries) .. "] "
            .. "种火[BURN=" .. tostring(s.embers_burn)
            .. " DEFER=" .. tostring(s.embers_deferred_cap) .. "] "
            .. "礼装[BURN=" .. tostring(s.equips_burn)
            .. " BOMB=" .. tostring(s.equips_bomb)
            .. " REVIEW_MLB=" .. tostring(s.equips_review_mlb)
            .. " DEFER=" .. tostring(s.equips_deferred_cap) .. "] "
            .. "预计腾格(从者页=" .. tostring(s.estimated_slots_freed_held_servant_tab)
            .. " 礼装页=" .. tostring(s.estimated_slots_freed_held_equip_tab) .. ") "
            .. "预计绿方块=" .. tostring(s.estimated_mana_prisms)
            .. " warnings=" .. tostring(#plan.warnings))
    for _, w in ipairs(plan.warnings) do
        host.log("warn", "[规划告警] " .. tostring(w))
    end

    if dry_run then return true end
    if not plan.executable then
        host.log("error", "整理计划 executable=false（存在告警或审计不完整），拒绝实机执行")
        return false
    end
    if phase == "np" and s.servants_feed_np <= 0 then
        host.log("info", "计划无 FEED_NP 项，无需执行宝具强化阶段")
        return true
    end
    if phase == "burn" and s.servants_burn <= 0 then
        host.log("info", "计划无 BURN 项，无需执行灵基变还阶段")
        return true
    end

    local audit_gen = nil
    if type(audit.generated_at_epoch) == "number" then
        audit_gen = audit.generated_at_epoch
    else
        audit_gen = json.null
    end
    local report = {
        schema_version = 1,
        kind = "cleanup_exec_report",
        phase = phase,
        audit_generated_at_epoch = audit_gen,
        started_at_epoch = math.floor(wall_now_ms() / 1000),
        finished_at_epoch = 0,
        ok = false,
        actions = {},
        warnings = {},
    }
    local ok
    if phase == "np" then
        ok = execute_np_phase(plan, report)
    else
        ok = execute_burn_phase(plan, audit, report)
    end
    report.ok = ok
    report.finished_at_epoch = math.floor(wall_now_ms() / 1000)
    mark_array(report.actions)
    mark_array(report.warnings)
    local report_ok, report_err = host.write_data("cleanup_exec_report.json", json.encode(report))
    if not report_ok then
        host.log("warn", "写入 cleanup_exec_report.json 失败: " .. tostring(report_err))
    end
    if not ok then
        host.log("error", "整理执行未完成（phase=" .. tostring(phase) .. "），详见 cleanup_exec_report.json")
        return false
    end
    host.log("info", "整理执行阶段完成: phase=" .. tostring(phase)
        .. " actions=" .. tostring(#report.actions))
    return true
end

local function parse_cfg(cfg)
    local opts = {}
    if type(cfg) == "string" and #cfg > 0 then
        local v = json.decode(cfg)
        if type(v) == "table" and v ~= json.null then opts = v end
    elseif type(cfg) == "table" and cfg ~= json.null then
        opts = cfg
    end
    return opts
end

function M.start(cfg)
    STATE.options = parse_cfg(cfg)
    STATE.ran = false
    STATE.ok = false
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.ran then
        if STATE.ok then return result.DONE end
        return result.FAILED
    end
    STATE.ran = true
    local call_ok, res = pcall(run_bag_tidy, STATE.options or {})
    if not call_ok then
        if Svc.cancelled() ~= 0 then return result.CANCELLED end
        local msg = tostring(res)
        if msg:find("flow cancelled", 1, true) ~= nil then return result.CANCELLED end
        host.log("error", "bag_tidy 异常: " .. msg)
        STATE.ok = false
        return result.FAILED
    end
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    STATE.ok = res == true
    if STATE.ok then return result.DONE end
    return result.FAILED
end

return M
