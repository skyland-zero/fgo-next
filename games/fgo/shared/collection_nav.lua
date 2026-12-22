-- 灵基一览（小图标仓库页）导航与列表准备（平移 flows/_shared/collection_nav.ts）：
-- 进池 → 筛选重置（回到初始设定）→ 决定 → 回顶部。筛选重置失败一律 fail-closed。
-- 全部点击走同一帧识别证据 token：模板命中切中心用 Act.tap_detected，固定 ROI 中心用 host.tap_roi。

local host = require("shared.host")
local screen = require("shared.screen")
local scrollbar = require("shared.scrollbar")
local list_nav = require("shared.list_nav")
local list_scale = require("shared.list_scale")

local M = {}

local R = {
    menu = { x = 1089, y = 599, w = 191, h = 86 },
    formation = { x = 185, y = 521, w = 235, h = 178 },
    servant_entry = { x = 640, y = 67, w = 598, h = 526 },
    icon_small = { x = 2, y = 598, w = 110, h = 122 },
    icon_scale_btn = { x = 19, y = 670, w = 11, h = 10 },
    filter_toggle = { x = 972, y = 122, w = 19, h = 10 },
    filter_btn_search = { x = 800, y = 80, w = 300, h = 110 },
    filter_panel_top = { x = 1135, y = 99, w = 1, h = 1 },
    filter_bottom_bar = { x = 0, y = 590, w = 1280, h = 100 },
    list_reset_btn = { x = 1231, y = 186, w = 21, h = 6 },
    equip_tab = { x = 269, y = 118, w = 46, h = 21 },
    equip_tab_roi = { x = 202, y = 98, w = 168, h = 61 },
    servant_tab = { x = 81, y = 118, w = 46, h = 21 },
    servant_tab_roi = { x = 14, y = 98, w = 168, h = 61 },
    close_btn = { x = 8, y = 8, w = 262, h = 68 },
    list_region = { x = 70, y = 165, w = 1160, h = 530 },
}

M.ROI = R

M.INV_TAB_COUNT_ROIS = {
    servant = { x = 14, y = 126, w = 168, h = 32 },
    equip = { x = 202, y = 126, w = 168, h = 32 },
}

local TH = {
    template = 0.14,
    menu = 0.03,
    formation = 0.05,
    servant_entry = 0.03,
    panel_button = 0.05,
    filter_active = 0.01,
    filter_blue = 0.03,
}

M.TH = TH

local function refresh_ok()
    local ok = host.refresh()
    return ok == true
end

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "collection_nav: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil, err
    end
    if hit and hit.found then return hit, nil end
    return nil, nil
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then return false end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "collection_nav: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

local function tap_roi_evidenced(ev, roi, what)
    if not ev or ev.tok == nil then
        host.log("error", "collection_nav: 缺少同帧识别证据，拒绝点击 " .. tostring(what))
        return false
    end
    local ok, err = host.tap_roi(ev.tok, roi)
    if not ok then
        host.log("warn", "collection_nav: tap_roi 失败(" .. tostring(what) .. "): " .. tostring(err))
        return false
    end
    return true
end

local function take_snapshot(roi)
    local id, err = host.snapshot(roi)
    if err or id == nil then
        host.log("warn", "collection_nav: snapshot 失败: " .. tostring(err))
        return nil
    end
    return id
end

local function now_wall_ms()
    local ms = host.now_ms()
    if type(ms) == "number" then return ms end
    return Svc.now_ms()
end

local function small_icons_hit()
    return match_hit("inventory/icon_scale_small", TH.template, R.icon_small)
end

function M.small_icons_visible()
    return small_icons_hit() ~= nil
end

--- 主界面 → MENU 抽屉 → 编队 → 灵基一览，并切到小图标；已在列表页时直接返回 true。
function M.enter_servant_list()
    local start = now_wall_ms()
    local entered = false
    while Svc.cancelled() == 0 do
        if now_wall_ms() - start > 20000 then
            host.log("error", "进入灵基一览超时（已进入但缩放未确认），保留现场")
            return false
        end
        if not refresh_ok() then return false end
        if M.small_icons_visible() then return true end
        if entered then
            -- 已进入列表页但未确认小图标：用当前帧缩放按钮模板作同帧证据点按钮中心；加载过渡帧无证据则等待。
            local d = list_scale.detect_scale_hit()
            if d and d.hit and d.hit.tok ~= nil then
                if not tap_roi_evidenced(d.hit, R.icon_scale_btn, "列表缩放按钮") then return false end
                Svc.sleep(1000)
            else
                Svc.sleep(500)
            end
        else
            local form_hit = match_hit("inventory/formation", TH.formation, R.formation)
            if form_hit then
                if not tap_hit(form_hit) then return false end
                Svc.sleep(1000)
            else
                local entry_hit = match_hit("inventory/servant_list_entry", TH.servant_entry, R.servant_entry)
                if entry_hit then
                    if not tap_hit(entry_hit) then return false end
                    entered = true
                    Svc.sleep(1500)
                else
                    local menu_hit = match_hit("inventory/menu", TH.menu, R.menu)
                    if menu_hit then
                        if not tap_hit(menu_hit) then return false end
                        Svc.sleep(1000)
                    elseif screen.is_main_interface() and not entered then
                        host.log("warn", "主界面未识别到 MENU 抽屉，无法进入灵基一览")
                        return false
                    else
                        if now_wall_ms() - start > 20000 then
                            host.log("error", "进入灵基一览超时，保留现场")
                            return false
                        end
                        Svc.sleep(500)
                    end
                end
            end
        end
    end
    return false
end

--- 筛选面板可见判定：底部按钮条内同时严格命中「回到初始设定」+「决定」。
function M.inventory_filter_panel_visible()
    if match_hit("inventory/filter_reset", TH.panel_button, R.filter_bottom_bar) == nil then return false end
    if match_hit("inventory/filter_confirm", TH.panel_button, R.filter_bottom_bar) == nil then return false end
    return true
end

function M.open_inventory_filter_panel()
    if M.inventory_filter_panel_visible() then return true end
    local hit = match_hit("enhance/filter_btn_active", TH.filter_active, R.filter_btn_search)
    if not hit then
        hit = match_hit("inventory/filter_btn_blue", TH.filter_blue, R.filter_btn_search)
    end
    if hit then
        if not tap_hit(hit) then return false end
    else
        -- ctx.tapRoi 等价：用当前列表页同帧模板命中 token 作证据，点筛选开关 ROI 中心。
        local ev = small_icons_hit()
        if not ev then
            local d = list_scale.detect_scale_hit()
            if d then ev = d.hit end
        end
        if not tap_roi_evidenced(ev, R.filter_toggle, "筛选开关") then return false end
    end
    Svc.sleep(1000)
    if not refresh_ok() then return false end
    if not M.inventory_filter_panel_visible() then
        Svc.sleep(700)
        if not refresh_ok() then return false end
    end
    return M.inventory_filter_panel_visible()
end

--- 已打开筛选面板时执行「回到初始设定 → 决定」并复核面板关闭。
function M.reset_inventory_filter()
    local ev = match_hit("inventory/filter_confirm", TH.template, R.filter_bottom_bar)
    if not ev then
        ev = match_hit("inventory/filter_reset", TH.template, R.filter_bottom_bar)
    end
    if not tap_roi_evidenced(ev, R.filter_panel_top, "筛选面板顶部") then return false end
    Svc.sleep(500)
    if not refresh_ok() then return false end
    local reset_hit = match_hit("inventory/filter_reset", TH.template, R.filter_bottom_bar)
    if not reset_hit then
        host.log("error", "筛选面板未找到「回到初始设定」按钮，保留现场")
        return false
    end
    if not tap_hit(reset_hit) then return false end
    Svc.sleep(500)
    if not refresh_ok() then return false end
    local confirm_hit = match_hit("inventory/filter_confirm", TH.template, R.filter_bottom_bar)
    if not confirm_hit then
        host.log("error", "筛选面板未找到「决定」按钮，保留现场")
        return false
    end
    if not tap_hit(confirm_hit) then return false end
    Svc.sleep(1000)
    if not refresh_ok() then return false end
    return not M.inventory_filter_panel_visible()
end

--- 滚动条滑块贴顶均色证据：滑块为亮金白条（顶部实测均色约 R155/G167），轨道背景约 R42-91。
local function thumb_near_top()
    for _, y in ipairs({ 176, 192, 206 }) do
        local c = host.avg_color({ x = 1238, y = y, w = 36, h = 12 })
        if c and c.r > 120 and c.g > 130 then return true end
    end
    return false
end

--- 列表回顶部：先点顶部复位小条，再用滚动条拖动（可用时），最后内容上滑循环到滑块贴顶/静止。
function M.ensure_list_top()
    local ev = small_icons_hit()
    if not ev then
        local d = list_scale.detect_scale_hit()
        if d then ev = d.hit end
    end
    if not tap_roi_evidenced(ev, R.list_reset_btn, "列表回顶复位小条") then return false end
    Svc.sleep(1200)
    if not refresh_ok() then return false end
    local r = scrollbar.scroll_to_top({
        should_continue = function() return M.small_icons_visible() end,
    })
    if r == "left_page" then return false end
    if r == "reached" then return M.small_icons_visible() end
    local still = 0
    for _ = 1, 80 do
        if Svc.cancelled() ~= 0 then return false end
        if not refresh_ok() then return false end
        if thumb_near_top() then return M.small_icons_visible() end
        local before = take_snapshot(R.list_region)
        if before == nil then return false end
        list_nav.swipe_rect(R.list_region, 0.18, 0.82, 400)
        Svc.sleep(600)
        if not refresh_ok() then return false end
        if list_nav.is_region_still(before, R.list_region, 0.01) then
            still = still + 1
            if still >= 3 then break end
        else
            still = 0
        end
    end
    if not refresh_ok() then return false end
    return M.small_icons_visible() and (thumb_near_top() or still >= 3)
end

local function servant_tab_selected()
    local c = host.avg_color(R.servant_tab_roi)
    if not c then return false end
    return c.r > 140 and c.r - c.b > 35
end

--- 确保当前在「从者」页签（上次停留在礼装页时自动切回；页签中心由已确认列表页布局派生）。
function M.ensure_servant_tab()
    if not M.small_icons_visible() then return false end
    if servant_tab_selected() then return true end
    for _ = 1, 6 do
        if Svc.cancelled() ~= 0 then return false end
        local ev = small_icons_hit()
        if not tap_roi_evidenced(ev, R.servant_tab, "从者页签") then
            host.log("error", "未能切到从者页签，保留现场")
            return false
        end
        Svc.sleep(1200)
        if not refresh_ok() then return false end
        if M.small_icons_visible() and servant_tab_selected() then return true end
    end
    host.log("error", "未能切到从者页签，保留现场")
    return false
end

--- 关闭灵基一览回上一层（左上「关闭」按钮；列表页已由小图标模板确认后才点）。
function M.close_servant_list()
    if not refresh_ok() then return false end
    local ev = small_icons_hit()
    if not ev then return false end
    if not tap_roi_evidenced(ev, R.close_btn, "关闭灵基一览") then return false end
    Svc.sleep(1200)
    return refresh_ok()
end

--- 确保最密档（左下角紧密度切换到最密再识别）：小图标模板命中即确认；
function M.ensure_finest_icons()
    if not refresh_ok() then return false end
    if M.small_icons_visible() then return true end
    if not list_scale.ensure_finest_list() then
        host.log("error", "紧密度未能切到最密档（小图标），保留现场")
        return false
    end
    if not refresh_ok() then return false end
    return M.small_icons_visible()
end

--- 从者页准备：小图标确认 → 切从者页签 → 打开筛选 → 重置 → 回顶部（Zig prepareList 同序）。
function M.prepare_servant_list()
    if not refresh_ok() or not M.small_icons_visible() then
        host.log("error", "当前不是小图标灵基一览仓库页，保留现场")
        return false
    end
    if not M.ensure_finest_icons() then return false end
    if not M.ensure_servant_tab() then return false end
    if not M.open_inventory_filter_panel() then
        host.log("error", "筛选面板未能打开，保留现场")
        return false
    end
    if not M.reset_inventory_filter() then return false end
    if not refresh_ok() or not M.small_icons_visible() then
        host.log("error", "筛选后小图标布局丢失，保留现场")
        return false
    end
    return M.ensure_list_top()
end

--- 礼装页准备：同从者页重置链（Zig prepareEquipList 同序；羁绊筛选未校准，按全部四五星页口径）。
function M.prepare_equip_list()
    if not refresh_ok() or not M.small_icons_visible() then
        host.log("error", "当前不是小图标灵基一览礼装页，保留现场")
        return false
    end
    if not M.ensure_finest_icons() then return false end
    if not M.open_inventory_filter_panel() then
        host.log("error", "礼装筛选面板未能打开，保留现场")
        return false
    end
    if not M.reset_inventory_filter() then return false end
    if not refresh_ok() or not M.small_icons_visible() then return false end
    return M.ensure_list_top()
end

local function equip_tab_selected()
    -- Zig 用 HSV 橙色像素占比>=0.35；TS 只有区域均色近似：选中页签为橙金底（R 高且 R-B 大）。
    local c = host.avg_color(R.equip_tab_roi)
    if not c then return false end
    host.log("debug", "礼装页签均色 r=" .. tostring(math.floor(c.r + 0.5))
        .. " g=" .. tostring(math.floor(c.g + 0.5))
        .. " b=" .. tostring(math.floor(c.b + 0.5)))
    return c.r > 140 and c.r - c.b > 35
end

--- 切到礼装仓库页签（顶部页签中心已识别矩形派生；切换后以页签选中色 + 小图标复核）。
function M.switch_to_equip_page()
    if not M.small_icons_visible() then return false end
    for _ = 1, 12 do
        if Svc.cancelled() ~= 0 then return false end
        local ev = small_icons_hit()
        if not tap_roi_evidenced(ev, R.equip_tab, "礼装仓库页签") then
            host.log("error", "未能切换到礼装仓库页，保留现场")
            return false
        end
        Svc.sleep(1200)
        if not refresh_ok() then return false end
        if M.small_icons_visible() and equip_tab_selected() then return true end
    end
    host.log("error", "未能切换到礼装仓库页，保留现场")
    return false
end

return M
