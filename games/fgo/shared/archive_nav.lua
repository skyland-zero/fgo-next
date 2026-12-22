-- 灵基保管室导航（平移 flows/_shared/archive_nav.ts）：
-- 主界面 → 菜单 → 编队 → 灵基保管室，并切到指定转移方向。全程模板命中驱动，失败 fail-closed 返回原因。
-- direction="toHeld"：保管室 → 所持栏位；direction="toArchive"：所持栏位 → 保管室。
-- 以 dir_active 模板有无作方向确认（两态互斥切换按钮）。

local host = require("shared.host")
local screen = require("shared.screen")

local M = {}

local R = {
    main_menu = { x = 1104, y = 613, w = 163, h = 63 },
    formation_entry = { x = 185, y = 521, w = 235, h = 178 },
    entry = { x = 600, y = 300, w = 680, h = 400 },
    title = { x = 900, y = 0, w = 380, h = 100 },
    dir_top = { x = 1050, y = 175, w = 200, h = 120 },
    filter_btn = { x = 800, y = 80, w = 300, h = 110 },
    filter_reset = { x = 100, y = 590, w = 320, h = 90 },
    filter_decide = { x = 900, y = 580, w = 350, h = 120 },
}

local TH = {
    title = 0.05,
    dir_active = 0.03,
    entry = 0.1,
    menu = 0.05,
    button = 0.14,
    filter_blue = 0.03,
    filter_active = 0.01,
    reset = 0.25,
    decide = 0.02,
}

M.ROI = R
M.TH = TH

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "archive_nav: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil, err
    end
    if hit and hit.found then return hit, nil end
    return nil, nil
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then return false end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "archive_nav: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

local function ok()
    return { ok = true, reason = "" }
end

local function fail(reason)
    return { ok = false, reason = reason }
end

function M.archive_title_visible()
    return match_hit("archive/title", TH.title, R.title) ~= nil
end

function M.open_archive(opts_in)
    if type(opts_in) ~= "table" then opts_in = {} end
    local direction = opts_in.direction
    if type(direction) ~= "string" then direction = "toHeld" end
    local label = opts_in.label
    if type(label) ~= "string" then label = "保管室" end
    local tag = "[" .. label .. "] "
    local function log(level, msg)
        host.log(level, tag .. msg)
    end
    local function refresh()
        local okr = host.refresh()
        if not okr then
            log("warn", "截图失败")
            return false
        end
        return true
    end

    if not refresh() then return fail("截图失败") end
    if not screen.is_main_interface() then
        if not screen.return_to_main({ max_steps = 6, step_sleep_ms = 1000, refresh = refresh }) then
            return fail("未能回到主界面")
        end
    end
    local opened_menu = false
    for _ = 1, 3 do
        if opened_menu then break end
        local menu_hit = match_hit("menu", TH.menu, R.main_menu)
        if not menu_hit then menu_hit = match_hit("menu_cn", TH.menu, R.main_menu) end
        if not menu_hit then
            Svc.sleep(500)
            if not refresh() then return fail("截图失败") end
        else
            if not tap_hit(menu_hit) then return fail("主界面菜单未能打开") end
            Svc.sleep(1200)
            if not refresh() then return fail("截图失败") end
            opened_menu = match_hit("inventory/formation", TH.button, R.formation_entry) ~= nil
                or match_hit("archive/entry", TH.entry, R.entry) ~= nil
        end
    end
    if not opened_menu then return fail("主界面菜单未能打开") end
    local form_hit = match_hit("inventory/formation", TH.button, R.formation_entry)
    if not form_hit then return fail("菜单中未找到「编队」入口") end
    if not tap_hit(form_hit) then return fail("点击「编队」入口失败") end
    Svc.sleep(1500)
    if not refresh() then return fail("截图失败") end
    local entry_hit = match_hit("archive/entry", TH.entry, R.entry)
    for _ = 1, 5 do
        if entry_hit then break end
        Svc.sleep(600)
        if not refresh() then return fail("截图失败") end
        entry_hit = match_hit("archive/entry", TH.entry, R.entry)
    end
    if not entry_hit then return fail("编队菜单未找到「灵基保管室」入口") end
    if not tap_hit(entry_hit) then return fail("点击「灵基保管室」入口失败") end
    Svc.sleep(1800)
    local on_archive = false
    for _ = 1, 8 do
        if not refresh() then return fail("截图失败") end
        if match_hit("archive/title", TH.title, R.title) ~= nil then
            on_archive = true
            break
        end
        Svc.sleep(500)
    end
    if not on_archive then return fail("未进入灵基保管室页面") end

    local function dir_active()
        return match_hit("archive/dir_active", TH.dir_active, R.dir_top) ~= nil
    end
    if direction == "toHeld" then
        for _ = 1, 4 do
            if not refresh() then return fail("截图失败") end
            if dir_active() then break end
            local blue = match_hit("archive/dir_btn", TH.button, R.dir_top)
            if not blue then return fail("未识别到保管室方向切换按钮") end
            if not tap_hit(blue) then return fail("点击保管室方向切换按钮失败") end
            Svc.sleep(900)
        end
        if not refresh() then return fail("截图失败") end
        if not dir_active() then return fail("未能切到「灵基保管室 → 所持栏位」方向") end
        log("info", "已切到「灵基保管室 → 所持栏位」方向")
    else
        for _ = 1, 4 do
            if not refresh() then return fail("截图失败") end
            if not dir_active() then break end
            local blue = match_hit("archive/dir_btn", TH.button, R.dir_top)
            if not blue then return fail("未识别到保管室方向切换按钮") end
            if not tap_hit(blue) then return fail("点击保管室方向切换按钮失败") end
            Svc.sleep(900)
        end
        if not refresh() then return fail("截图失败") end
        if dir_active() then return fail("未能切到「所持栏位 → 灵基保管室」方向") end
        log("info", "已切到「所持栏位 → 灵基保管室」方向")
    end
    return ok()
end

--- 保管室筛选重置：打开筛选面板 → 回到初始设定 → 决定关闭并复核面板已关。
function M.reset_archive_filter(label)
    if type(label) ~= "string" then label = "保管室" end
    local tag = "[" .. label .. "] "
    local function log(level, msg)
        host.log(level, tag .. msg)
    end
    local function refresh()
        local okr = host.refresh()
        if not okr then
            log("warn", "截图失败")
            return false
        end
        return true
    end
    local function panel_open()
        return match_hit("archive/decide_btn", TH.decide, R.filter_decide) ~= nil
    end

    if not refresh() then return fail("截图失败") end
    local opened = panel_open()
    for _ = 1, 3 do
        if opened then break end
        local fb = match_hit("enhance/filter_btn_active", TH.filter_active, R.filter_btn)
        if not fb then fb = match_hit("inventory/filter_btn_blue", TH.filter_blue, R.filter_btn) end
        if not fb then fb = match_hit("enhance/filter_btn", TH.button, R.filter_btn) end
        if not fb then
            Svc.sleep(300)
            if not refresh() then return fail("截图失败") end
        else
            if not tap_hit(fb) then return fail("点击保管室筛选按钮失败") end
            Svc.sleep(1000)
            if not refresh() then return fail("截图失败") end
            opened = panel_open()
        end
    end
    if not opened then return fail("保管室筛选面板未打开") end

    local reset_done = false
    for _ = 1, 4 do
        local rh = match_hit("giftbox/初始设定按钮", TH.reset, R.filter_reset)
        if not rh then
            if reset_done then break end
            Svc.sleep(350)
            if not refresh() then return fail("截图失败") end
        else
            if not tap_hit(rh) then return fail("点击「回到初始设定」失败") end
            Svc.sleep(500)
            if not refresh() then return fail("截图失败") end
            reset_done = true
            log("info", "保管室筛选已重置（回到初始设定）")
            break
        end
    end
    if not reset_done then return fail("筛选面板未找到「回到初始设定」按钮") end

    local decide_hit = match_hit("archive/decide_btn", TH.decide, R.filter_decide)
    if not decide_hit then return fail("筛选面板未找到「决定」按钮") end
    if not tap_hit(decide_hit) then return fail("点击筛选「决定」失败") end
    Svc.sleep(1000)
    if not refresh() then return fail("截图失败") end
    if panel_open() then return fail("筛选面板关闭失败") end
    return ok()
end

return M
