-- 搓丸子页面适配状态机（fast + qp_efficient，Lua 版，平移 flows/_shared/craft_essence_runner.ts）。
-- 模板/ROI 来源：MaaFgo expball_action.py + 搓丸子*.json（AGPL-3.0）与
-- fgo-davinci-workshop craft-essence-enhancement（MIT）语义；MuMu 国服 1280x720 实机校准。
-- 安全：静态 UI 只用局部模板；OCR 仅读动态名称/等级/数值/计数；所有点击由命中 token 或
-- 同帧识别证据 token 绑定（Act.tap_detected / host.tap_roi(tok, 局部 ROI)）；
-- 预算/身份/费用/增长任一无法确认即 fail-closed。

local host = require("shared.host")
local json = require("shared.json")
local screen = require("shared.screen")
local scrollbar = require("shared.scrollbar")
local list_scale = require("shared.list_scale")
local equip_capacity = require("shared.equip_capacity")
local ce = require("shared.craft_essence")

local T = ce.CRAFT_ESSENCE_TMPL
local R = ce.CRAFT_ESSENCE_ROI
local TH = ce.CRAFT_ESSENCE_TH
local grid_cell_rect = ce.grid_cell_rect
local grid_cell_center = ce.grid_cell_center
local grid_cell_header_roi = ce.grid_cell_header_roi

local M = {}

local X = {
    synth_title = { x = 1100, y = 0, w = 180, h = 110 },
    menu_icon = { x = 300, y = 500, w = 400, h = 220 },
    main_menu = { x = 1104, y = 613, w = 163, h = 63 },
    back_btn = { x = 0, y = 0, w = 230, h = 100 },
    close_top_left = { x = 0, y = 0, w = 260, h = 110 },
    zoom = { x = 2, y = 598, w = 110, h = 122 },
    center_popup = { x = 240, y = 120, w = 800, h = 480 },
    popup_decide = { x = 620, y = 480, w = 520, h = 210 },
    overflow_close = { x = 480, y = 520, w = 360, h = 140 },
    recommend_close_nav = { x = 300, y = 590, w = 320, h = 90 },
    text_region = { x = 240, y = 120, w = 850, h = 420 },
    list_region = { x = 70, y = 170, w = 930, h = 530 },
    list_bottom_marker = { x = 985, y = 660, w = 60, h = 55 },
    synth_scroll = {
        track_roi = { x = 1216, y = 80, w = 64, h = 250 },
        top_tip_roi = { x = 1230, y = 84, w = 50, h = 44 },
        bottom_tip_roi = { x = 1230, y = 520, w = 50, h = 44 },
        threshold = 0.02,
        max_drags = 2,
        swipe_ms = 300,
        settle_ms = 300,
    },
    list_scroll = {
        track_roi = { x = 985, y = 145, w = 55, h = 530 },
        top_tip_roi = { x = 985, y = 185, w = 55, h = 75 },
        bottom_tip_roi = { x = 985, y = 600, w = 55, h = 75 },
        threshold = 0.02,
        max_drags = 3,
        swipe_ms = 450,
        settle_ms = 500,
    },
    panel_scroll = {
        track_roi = { x = 1090, y = 80, w = 100, h = 580 },
        top_tip_roi = { x = 1090, y = 95, w = 100, h = 40 },
        bottom_tip_roi = { x = 1090, y = 620, w = 100, h = 40 },
        threshold = 0.02,
        max_drags = 3,
        swipe_ms = 240,
        settle_ms = 180,
    },
}

local EXTRA_T = {
    confirm_title = "craft_essence/confirm_title",
    confirm_title_compact = "craft_essence/confirm_title_compact",
    upgraded_warning = "craft_essence/upgraded_warning",
    tap_hint = "craft_essence/tap_hint",
    filter_title = "craft_essence/filter_title",
    recommend_title_alt = "craft_essence/recommend_title_alt",
    recommend_empty_alt = "craft_essence/recommend_empty_alt",
    selected_frame = "craft_essence/selected_frame",
    scroll_bottom = "craft_essence/scroll_bottom",
}

-- ---------------------------------------------------------------------------
-- 基础工具
-- ---------------------------------------------------------------------------

local function now_ms()
    return Svc.now_ms()
end

local function refresh_ok()
    local ok = host.refresh()
    return ok == true
end

local function check()
    if Svc.cancelled() ~= 0 then error("cancelled", 0) end
end

local function match(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "craft_essence: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then
        host.log("warn", "craft_essence: 点击缺少识别证据 token")
        return false
    end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "craft_essence: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

local function ocr_text(roi)
    local txt = host.ocr_text(roi)
    if txt == nil then return nil end
    return tostring(txt)
end

local function ocr_lines(roi)
    local lines = host.ocr_lines(roi)
    if lines == nil then return nil end
    return lines
end

local function utf8_chars(s)
    local chars = {}
    local i = 1
    local n = #s
    while i <= n do
        local b = string.byte(s, i)
        local size = 1
        if b >= 0xF0 and i + 3 <= n then
            local b2, b3, b4 = string.byte(s, i + 1, i + 3)
            if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                size = 4
            end
        elseif b >= 0xE0 and i + 2 <= n then
            local b2, b3 = string.byte(s, i + 1, i + 2)
            if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then size = 3 end
        elseif b >= 0xC2 and i + 1 <= n then
            local b2 = string.byte(s, i + 1)
            if b2 >= 0x80 and b2 <= 0xBF then size = 2 end
        end
        chars[#chars + 1] = string.sub(s, i, i + size - 1)
        i = i + size
    end
    return chars
end

local function js_trim(s)
    s = string.gsub(s, "^%s*(.-)%s*$", "%1")
    local ws = "\227\128\128"
    while string.sub(s, 1, 3) == ws do s = string.sub(s, 4) end
    while #s >= 3 and string.sub(s, #s - 2) == ws do s = string.sub(s, 1, #s - 3) end
    return s
end

local function short_text(raw, max_len)
    max_len = max_len or 80
    local s = tostring(raw == nil and "" or raw)
    s = string.gsub(s, "%s+", " ")
    s = js_trim(s)
    local chars = utf8_chars(s)
    if #chars > max_len then
        return table.concat(chars, "", 1, max_len) .. "…"
    end
    return s
end

local function wait_for(cond, timeout_ms, interval_ms)
    interval_ms = interval_ms or 120
    local deadline = now_ms() + timeout_ms
    while true do
        check()
        if not refresh_ok() then return false end
        if screen.handle_network_error() then
            -- continue
        else
            if cond() then return true end
            if now_ms() >= deadline then return false end
            Svc.sleep(interval_ms)
        end
    end
end

local function tap_template(name, th, roi)
    local hit = match(name, th, roi)
    if not hit then return nil end
    tap_hit(hit)
    return hit
end

local function long_press_at(cx, cy, hold_ms)
    hold_ms = hold_ms or 1500
    local nx = cx / 1280
    local ny = cy / 720
    -- MuMu swipeHold：按下->原地两步->保持 holdMs->抬手；等价长按预览。
    host.swipe(nx, ny, nx, ny, 32, hold_ms)
end

-- ---------------------------------------------------------------------------
-- 模板预检
-- ---------------------------------------------------------------------------

local PREFLIGHT = {
    { T.ce_up_bar, R.ce_up_bar },
    { T.page_title, R.page_title },
    { T.material_title, R.material_title },
    { T.list_mark, R.list_mark },
    { T.detail_close, R.detail_close },
    { T.lock_on, R.detail_lock },
    { T.lock_off, R.detail_lock },
    { T.card_empty_a, grid_cell_rect(0, 0) },
    { T.card_empty_b, grid_cell_rect(0, 0) },
    { EXTRA_T.selected_frame, grid_cell_rect(0, 0) },
    { T.card_marked, R.detail_marked },
    { T.recommend_btn, R.recommend_btn },
    { T.recommend_title, R.recommend_title },
    { T.recommend_close, R.recommend_close },
    { T.recommend_execute, R.recommend_execute },
    { T.auto_toggle_off, R.auto_toggle },
    { T.auto_toggle_on, R.auto_toggle },
    { T.recommend_empty, R.recommend_empty },
    { T.upgrade_btn, R.upgrade_btn },
    { T.clear_btn, R.clear_btn },
    { T.decide_btn, R.material_decide },
    { T.decide_alt, R.material_decide },
    { T.no_material, X.center_popup },
    { T.star1_off, R.star1_off },
    { T.star2_off, R.star2_off },
    { T.star1_on, R.star1_on },
    { T.star2_on, R.star2_on },
    { T.filter_active, R.filter_btn },
    { T.filter_blue, R.filter_btn },
    { T.filter_decide, R.filter_decide },
    { T.filter_reset, R.filter_reset },
    { T.slot_mark, R.slot_mark },
    { T.clear_all, R.clear_all },
    { T.back_menu, R.base_back_menu },
    { T.reselect, R.reselect },
    { T.interface_mark, R.base_panel_plus },
    { T.close_btn, X.close_top_left },
    { "enhance/menu_enhance_icon", X.menu_icon },
    { "enhance/synth_title", X.synth_title },
    { "enhance/overflow_close", X.overflow_close },
    { "menu", X.main_menu },
    { "menu_cn", X.main_menu },
    { "后退按钮", X.back_btn },
    { "networkerror", { x = 703, y = 529, w = 271, h = 68 } },
    { "inventory/icon_scale_small", X.zoom },
    { "scrollbar/thumb_top", X.list_scroll.track_roi },
    { T.ce_full_title, R.ce_full_title },
    { EXTRA_T.confirm_title, R.confirm_title },
    { T.confirm_cancel, R.confirm_cancel },
    { EXTRA_T.upgraded_warning, R.upgraded_warning },
    { T.warn_slider_locked, R.warn_slider },
    { T.warn_slider_unlocked, R.warn_slider },
    { T.warn_decide, R.warn_decide },
    { T.warn_cancel, R.warn_cancel },
    { EXTRA_T.tap_hint, R.result_tap_hint },
    { EXTRA_T.scroll_bottom, X.list_bottom_marker },
}

local function preflight_templates()
    local missing = {}
    local seen = {}
    for _, spec in ipairs(PREFLIGHT) do
        local name, roi = spec[1], spec[2]
        local ok, hit = pcall(host.match, name, 1.0, roi)
        if not ok or hit == nil then
            if not seen[name] then
                seen[name] = true
                missing[#missing + 1] = name
            end
        end
    end
    return missing
end

-- ---------------------------------------------------------------------------
-- 页面识别 / 导航
-- ---------------------------------------------------------------------------

local function is_craft_title()
    return match(T.page_title, TH.page_title, R.page_title) ~= nil
end

local function is_craft_selected_page()
    return is_craft_title() and match(T.recommend_btn, TH.recommend_btn, R.recommend_btn) ~= nil
end

local function is_empty_ce_page()
    return is_craft_title() and match(T.interface_mark, TH.interface_mark, R.base_panel_plus) ~= nil
end

local function is_base_or_material_list()
    return match(T.list_mark, TH.list_mark, R.list_mark) ~= nil
end

local function is_material_list_page()
    return is_base_or_material_list() and match(T.material_title, TH.material_title, R.material_title) ~= nil
end

local function is_base_list_page()
    return is_base_or_material_list() and match(T.material_title, TH.material_title, R.material_title) == nil
end

local function is_synth_page()
    return match("enhance/synth_title", 0.05, X.synth_title) ~= nil
end

local function is_any_craft_page()
    return is_craft_title() and (is_craft_selected_page() or is_empty_ce_page() or is_base_or_material_list())
end

local function filter_panel_open()
    return match(T.filter_decide, 0.08, R.filter_decide) ~= nil
        and match(T.filter_reset, 0.08, R.filter_reset) ~= nil
end

local open_filter_panel
local reset_filter_panel
local confirm_filter_panel
local dismiss_stray_filter_panel

local function ensure_at_craft_root()
    if not refresh_ok() then error("刷新画面失败", 0) end
    if is_any_craft_page() then return end
    local deadline = now_ms() + 90000
    local menu_tapped_at = 0
    while true do
        check()
        if not refresh_ok() then error("刷新画面失败", 0) end
        if screen.handle_network_error() then
            goto root_continue
        end
        if is_any_craft_page() then return end
        if filter_panel_open() then
            host.log("info", "craft_essence: 检测到残留筛选面板，恢复初始筛选并关闭")
            dismiss_stray_filter_panel()
            goto root_continue
        end
        if is_synth_page() then
            local bar = match(T.ce_up_bar, TH.entry, R.ce_up_bar)
            if bar then
                tap_hit(bar)
                Svc.sleep(1700)
                goto root_continue
            end
            if tap_template("enhance/notice_close", 0.05, { x = 1180, y = 0, w = 100, h = 110 }) then
                Svc.sleep(700)
                goto root_continue
            end
            local r = scrollbar.scroll_to_top(X.synth_scroll)
            if r == "fallback" then
                host.swipe(900 / 1280, 220 / 720, 900 / 1280, 520 / 720, 450)
                Svc.sleep(500)
            else
                Svc.sleep(250)
            end
            goto root_continue
        end
        -- 菜单抽屉已打开：强化入口优先于主界面菜单按钮，避免反复开关抽屉
        do
            local ei = match("enhance/menu_enhance_icon", 0.14, X.menu_icon)
            if ei then
                tap_hit(ei)
                Svc.sleep(1600)
                goto root_continue
            end
        end
        -- 残留弹窗/推荐对话框
        if tap_template("enhance/overflow_close", 0.05, X.overflow_close) then
            Svc.sleep(700)
            goto root_continue
        end
        if tap_template(T.recommend_close, TH.recommend_close, R.recommend_close) then
            Svc.sleep(700)
            goto root_continue
        end
        if tap_template("enhance/recommend_close", 0.04, X.recommend_close_nav) then
            Svc.sleep(700)
            goto root_continue
        end
        if tap_template(T.close_btn, TH.close_btn, X.center_popup) then
            Svc.sleep(600)
            goto root_continue
        end
        if tap_template(T.back_menu, TH.back_menu, R.base_back_menu) then
            Svc.sleep(1000)
            goto root_continue
        end
        if tap_template("后退按钮", 0.04, X.back_btn) then
            Svc.sleep(1000)
            goto root_continue
        end
        if screen.is_main_interface() and now_ms() - menu_tapped_at > 2500 then
            local m = match("inventory/menu", 0.03, { x = 1089, y = 599, w = 191, h = 86 })
            if not m then m = match("menu_cn", 0.05, X.main_menu) end
            if not m then m = match("menu", 0.05, X.main_menu) end
            if m then
                menu_tapped_at = now_ms()
                tap_hit(m)
                Svc.sleep(800)
                wait_for(function()
                    return match("enhance/menu_enhance_icon", 0.14, X.menu_icon) ~= nil
                end, 2200, 180)
                goto root_continue
            end
        end
        if not is_synth_page() and not screen.is_main_interface() and not is_any_craft_page()
            and now_ms() - menu_tapped_at > 6000 then
            -- 其它子页：逐级返回主界面
            local back = match("enhance/back_menu_btn", 0.03, X.back_btn)
            if not back then back = match("enhance/close_btn", 0.05, X.back_btn) end
            if not back then back = match("后退按钮", 0.04, X.back_btn) end
            if back then
                tap_hit(back)
                Svc.sleep(1000)
                goto root_continue
            end
        end
        if now_ms() >= deadline then error("未能在时限内进入概念礼装强化页", 0) end
        Svc.sleep(400)
        ::root_continue::
    end
end

-- ---------------------------------------------------------------------------
-- 列表/筛选/滚动
-- ---------------------------------------------------------------------------

local function ensure_list_icons()
    if not refresh_ok() then return false end
    if match("inventory/icon_scale_small", 0.06, X.zoom) then return true end
    if not list_scale.ensure_finest_list() then return false end
    refresh_ok()
    return match("inventory/icon_scale_small", 0.06, X.zoom) ~= nil
end

local function scroll_craft_list_top()
    if not refresh_ok() then return false end
    if scrollbar.is_scrollbar_at_top(X.list_scroll) then return true end
    local any_thumb = match("scrollbar/thumb_top", 0.02, X.list_scroll.track_roi) ~= nil
        or match("scrollbar/thumb_bottom", 0.02, X.list_scroll.track_roi) ~= nil
    if not any_thumb then return true end -- 短列表无滚动条，天然在顶部
    for _ = 1, 3 do
        check()
        if scrollbar.is_scrollbar_at_top(X.list_scroll) then return true end
        local r = scrollbar.scroll_to_top(X.list_scroll)
        if r == "reached" then return true end
        if r == "left_page" then return false end
        Svc.sleep(300)
        refresh_ok()
    end
    host.log("warn", "craft_essence: 列表滚动条回顶未确认，回退内容滑动")
    for _ = 1, 4 do
        check()
        if scrollbar.is_scrollbar_at_top(X.list_scroll) then return true end
        host.swipe(600 / 1280, 250 / 720, 600 / 1280, 600 / 720, 350)
        Svc.sleep(400)
        refresh_ok()
    end
    return true
end

local function scroll_craft_list_down()
    if match(EXTRA_T.scroll_bottom, 0.10, X.list_bottom_marker) then return false end
    -- 短列表（无滚动条滑块）禁止翻页：否则滑动回弹/背景动画会被误判为翻页并重复扫描同一批卡。
    if not scrollbar.find_scrollbar_thumb(X.list_scroll) then return false end
    local before = host.snapshot(X.list_region)
    if before == nil then
        host.log("warn", "craft_essence: 列表翻页前快照失败")
        return false
    end
    host.swipe(600 / 1280, 570 / 720, 600 / 1280, 230 / 720, 700, 220)
    Svc.sleep(550)
    if not refresh_ok() then return false end
    local ratio = host.diff_ratio(before, X.list_region)
    if ratio == nil then return false end
    return ratio >= 0.06
end

open_filter_panel = function()
    if not refresh_ok() then return false end
    if filter_panel_open() then return true end
    local fb = match(T.filter_active, TH.filter_active, R.filter_btn)
    if not fb then fb = match(T.filter_blue, TH.filter_blue, R.filter_btn) end
    if not fb then fb = match("enhance/filter_btn", TH.filter_text, R.filter_btn) end
    if not fb then return false end
    tap_hit(fb)
    Svc.sleep(900)
    return wait_for(function() return filter_panel_open() end, 3500, 180)
end

reset_filter_panel = function()
    local h = match(T.filter_reset, 0.08, R.filter_reset)
    if not h then h = match("inventory/filter_reset", 0.08, R.filter_reset) end
    if not h then return false end
    tap_hit(h)
    Svc.sleep(550)
    refresh_ok()
    return true
end

local function scroll_filter_panel_top()
    if not refresh_ok() then return false end
    if match(T.star1_off, TH.star_off, R.star1_off) or match(T.star2_off, TH.star_off, R.star2_off) then
        return true
    end
    local r = scrollbar.scroll_to_top(X.panel_scroll)
    if r == "reached" then return true end
    for _ = 1, 4 do
        check()
        host.swipe(700 / 1280, 180 / 720, 700 / 1280, 500 / 720, 350)
        Svc.sleep(350)
        if not refresh_ok() then return false end
        if match(T.star1_off, TH.star_off, R.star1_off) or match(T.star2_off, TH.star_off, R.star2_off) then
            return true
        end
    end
    return false
end

local function select_filter_star(star)
    local off_tpl = star == 2 and T.star2_off or T.star1_off
    local on_tpl = star == 2 and T.star2_on or T.star1_on
    local off_roi = star == 2 and R.star2_off or R.star1_off
    local on_roi = star == 2 and R.star2_on or R.star1_on
    for _ = 1, 3 do
        check()
        refresh_ok()
        if match(on_tpl, TH.star_on, on_roi) and match(off_tpl, TH.star_off, off_roi) == nil then
            return true
        end
        local off = match(off_tpl, TH.star_off, off_roi)
        if not off then
            Svc.sleep(250)
        else
            tap_hit(off)
            Svc.sleep(550)
            refresh_ok()
            if match(on_tpl, TH.star_on, on_roi) and match(off_tpl, TH.star_off, off_roi) == nil then
                return true
            end
        end
    end
    return false
end

confirm_filter_panel = function()
    local h = match(T.filter_decide, 0.08, R.filter_decide)
    if not h then h = match("inventory/filter_confirm", 0.08, R.filter_decide) end
    if not h then return false end
    tap_hit(h)
    Svc.sleep(700)
    local closed = wait_for(function() return not filter_panel_open() end, 3500, 180)
    Svc.sleep(350)
    refresh_ok()
    return closed
end

dismiss_stray_filter_panel = function()
    if not filter_panel_open() then return true end
    if not reset_filter_panel() then return false end
    local closed = confirm_filter_panel()
    return closed and not filter_panel_open()
end

local function apply_rarity_filter(star)
    if not ensure_list_icons() then error("列表图标未能切到最密档", 0) end
    if not open_filter_panel() then error("筛选面板未能打开", 0) end
    if not reset_filter_panel() then error("筛选面板未找到回到初始设定", 0) end
    if not scroll_filter_panel_top() then error("筛选面板回到顶部失败，星级区未就绪", 0) end
    if not select_filter_star(star) then error("筛选面板未能确认选中 " .. tostring(star) .. "★", 0) end
    if not confirm_filter_panel() then error("筛选面板决定失败/未关闭", 0) end
    Svc.sleep(500)
    if not refresh_ok() or not is_base_or_material_list() then error("筛选后列表身份未确认", 0) end
    host.log("info", "craft_essence: 已应用筛选 " .. tostring(star) .. "★")
end

-- ---------------------------------------------------------------------------
-- 详情预览 / 卡片观测
-- ---------------------------------------------------------------------------

local function detail_lock_state()
    local on = match(T.lock_on, TH.detail_lock, R.detail_lock)
    local off = match(T.lock_off, TH.detail_lock, R.detail_lock)
    if on and off then
        return { locked = on.score <= off.score }
    end
    if on then return { locked = true } end
    if off then return { locked = false } end
    return nil
end

local function wait_detail_open(timeout_ms)
    return wait_for(function() return detail_lock_state() ~= nil end, timeout_ms, 150)
end

local function wait_detail_closed(timeout_ms)
    return wait_for(function() return detail_lock_state() == nil end, timeout_ms, 150)
end

local function read_detail_level()
    local rois = {
        R.detail_level,
        { x = 700, y = 230, w = 320, h = 90 },
        { x = 690, y = 225, w = 350, h = 100 },
    }
    for _, roi in ipairs(rois) do
        for _ = 1, 2 do
            local txt = ocr_text(roi)
            if txt ~= nil then
                local lv = ce.parse_level_text(txt)
                if lv then return lv end
            end
            Svc.sleep(120)
            refresh_ok()
        end
    end
    return nil
end

local function read_detail()
    local name_raw = ""
    local lv = nil
    local locked = nil
    for _ = 1, 4 do
        check()
        if not refresh_ok() then error("详情页刷新失败", 0) end
        local st = detail_lock_state()
        if not st then
            Svc.sleep(150)
        else
            locked = st.locked
            local txt = ocr_text(R.detail_name)
            name_raw = txt or ""
            lv = read_detail_level()
            if js_trim(name_raw) ~= "" and lv then break end
            Svc.sleep(150)
        end
    end
    if locked == nil then error("详情页锁定状态无法确认", 0) end
    if not lv then error("详情页等级 OCR 失败", 0) end
    local equip = ce.match_low_star_equip_by_name(name_raw)
    if not equip and js_trim(name_raw) == "" then error("详情页名称 OCR 为空", 0) end
    local rarity = equip and equip.rarity or ce.rarity_from_max_level(lv.max) or 0
    local lb = ce.limit_break_from_max(rarity > 0 and rarity or 1, lv.max) or 0
    local marked = match(T.card_marked, 0.10, R.detail_marked) ~= nil
    return {
        name = equip and equip.name or ce.normalize_equip_name(name_raw),
        equip_id = equip and equip.id or "",
        rarity = rarity,
        current = lv.current,
        max_level = lv.max,
        limit_break = lb,
        locked = locked,
        marked = marked,
    }
end

local function close_detail()
    for _ = 1, 3 do
        check()
        if not refresh_ok() then error("详情页刷新失败", 0) end
        local hit = match(T.detail_close, TH.detail_close, R.detail_close)
        if detail_lock_state() == nil and hit == nil then return end
        if not hit then
            -- 某些详情关闭按钮与列表关闭不同：仅当详情已关时返回
            if detail_lock_state() == nil then return end
            error("详情页关闭按钮未命中", 0)
        end
        tap_hit(hit)
        Svc.sleep(650)
        if wait_detail_closed(1500) then
            -- 详情关闭动画/输入锁：稍等再允许下一次长按或点击
            Svc.sleep(400)
            return
        end
    end
    error("详情页未能关闭", 0)
end

local function preview_at(cx, cy)
    refresh_ok()
    long_press_at(cx, cy, 1500)
    if not wait_detail_open(4500) then return nil end
    Svc.sleep(180)
    if not refresh_ok() then error("详情页刷新失败", 0) end
    local ok, res = pcall(read_detail)
    local cok, cerr = pcall(close_detail)
    if not cok then error(cerr, 0) end
    if not ok then error(res, 0) end
    return res
end

local function cell_empty(row, col)
    local r = grid_cell_rect(row, col)
    if match(T.card_empty_a, 0.08, r) then return true end
    if match(T.card_empty_b, 0.08, r) then return true end
    return false
end

local function cell_selected(row, col)
    return match(EXTRA_T.selected_frame, 0.10, grid_cell_rect(row, col)) ~= nil
end

local function header_level_at(row, col)
    for _ = 1, 2 do
        local raw = ocr_text(grid_cell_header_roi(row, col))
        if raw ~= nil then
            local lv = ce.parse_level_text(raw)
            if lv then return lv end
        end
        Svc.sleep(70)
    end
    return nil
end

local function preview_cell(row, col)
    local c = grid_cell_center(row, col)
    return preview_at(c.x, c.y)
end

local function preview_current_base()
    refresh_ok()
    long_press_at(190, 320, 1500)
    if not wait_detail_open(5000) then error("长按当前底卡未打开详情", 0) end
    Svc.sleep(180)
    if not refresh_ok() then error("当前底卡详情刷新失败", 0) end
    local ok, res = pcall(read_detail)
    local cok, cerr = pcall(close_detail)
    if not cok then error(cerr, 0) end
    if not ok then error(res, 0) end
    return res
end

local function same_card(a, b)
    return a.equip_id == b.equip_id
        and a.name == b.name
        and a.rarity == b.rarity
        and a.current == b.current
        and a.max_level == b.max_level
        and a.locked == b.locked
        and a.marked == b.marked
end

local function same_identity(a, b)
    return a.equip_id == b.equip_id and a.name == b.name and a.rarity == b.rarity
end

-- ---------------------------------------------------------------------------
-- 页面切换：底卡列表 / 素材列表
-- ---------------------------------------------------------------------------

local function read_material_count()
    for _ = 1, 4 do
        local txt = ocr_text(R.material_count)
        if txt ~= nil then
            local s = string.gsub(ce.normalize_digits_text(txt), "%s+", "")
            local m = s:match("(%d%d?)/20")
            if m then
                local n = tonumber(m)
                if n and n >= 0 and n <= 20 then return n end
            end
        end
        Svc.sleep(140)
        if not refresh_ok() then return nil end
    end
    return nil
end

local function clear_selected_page_materials()
    if not refresh_ok() then return false end
    -- 有任何已选素材时「清除」按钮为高亮可用态（clear_btn 模板只匹配高亮态）；
    -- 空槽标志（slot_mark）只能证明存在空槽，不能证明 0 张已选（自动配置可能只填了部分槽）。
    for _ = 1, 4 do
        check()
        if not refresh_ok() then return false end
        local cb = match(T.clear_btn, TH.clear_btn, R.clear_btn)
        if cb then
            tap_hit(cb)
            Svc.sleep(750)
            refresh_ok()
            if match(T.clear_btn, TH.clear_btn, R.clear_btn) == nil then
                if match(T.slot_mark, TH.slot_mark, R.slot_mark) then return true end
            end
        elseif match(T.slot_mark, TH.slot_mark, R.slot_mark) then
            return true
        else
            Svc.sleep(200)
        end
    end
    return false
end

local function clear_material_list_selection()
    local n = read_material_count()
    if n == nil then error("素材已选数量 OCR 失败", 0) end
    if n == 0 then return end
    local h = match(T.clear_all, TH.clear_all, R.clear_all)
    if not h then error("素材选择页未命中清除全部选择", 0) end
    tap_hit(h)
    Svc.sleep(750)
    if not wait_for(function() return read_material_count() == 0 end, 3000, 200) then
        error("清除全部选择后已选数量未归零", 0)
    end
end

local function restore_default_filter_impl()
    if not is_base_or_material_list() then return end
    if not open_filter_panel() then return end
    if not reset_filter_panel() then return end
    confirm_filter_panel()
    host.log("info", "craft_essence: 已恢复列表初始筛选")
end

local function close_material_list()
    refresh_ok()
    if not is_material_list_page() then return end
    local n = read_material_count()
    if n ~= nil and n > 0 then
        local ok, err = pcall(clear_material_list_selection)
        if not ok then
            host.log("warn", "craft_essence: 关闭素材页前清除已选失败: " .. short_text(tostring(err)))
        end
    end
    if is_base_or_material_list() then
        local ok, err = pcall(restore_default_filter_impl)
        if not ok then
            host.log("warn", "craft_essence: 恢复列表筛选失败: " .. short_text(tostring(err)))
        end
    end
    local close = match(T.close_btn, TH.close_btn, X.close_top_left)
    if not close then close = match("后退按钮", 0.04, X.back_btn) end
    if not close then error("素材选择页关闭按钮未命中", 0) end
    tap_hit(close)
    Svc.sleep(1000)
    if not wait_for(function() return is_craft_selected_page() or is_empty_ce_page() end, 5000, 200) then
        error("关闭素材选择页后未回到概念礼装强化页", 0)
    end
end

local function open_base_list()
    refresh_ok()
    if is_material_list_page() then
        close_material_list()
        refresh_ok()
    end
    if is_base_list_page() then
        scroll_craft_list_top()
        return
    end
    if is_craft_selected_page() then
        local r = match(T.reselect, TH.reselect, R.reselect)
        if not r then error("未命中「重新选择概念礼装」按钮", 0) end
        tap_hit(r)
    elseif is_empty_ce_page() then
        local plus = match(T.interface_mark, TH.interface_mark, R.base_panel_plus)
        if not plus then error("未命中底卡选择区「+」按钮", 0) end
        tap_hit(plus)
    else
        error("当前不在概念礼装强化页，无法打开底卡列表", 0)
    end
    Svc.sleep(1400)
    if not wait_for(function() return is_base_or_material_list() end, 5000, 200) then
        error("底卡列表未能打开", 0)
    end
    if is_material_list_page() then error("打开底卡列表却处于素材选择页", 0) end
    scroll_craft_list_top()
end

local function clear_selected_page_materials_pcall()
    local ok, err = pcall(clear_selected_page_materials)
    if not ok then
        host.log("warn", "craft_essence: 清除强化页材料失败: " .. short_text(tostring(err)))
    end
end

local function open_material_list()
    refresh_ok()
    if is_material_list_page() then return end
    if not is_craft_selected_page() then error("当前不在已选底卡的强化页，无法打开素材列表", 0) end
    if not clear_selected_page_materials() then error("强化页材料槽非空且清除失败", 0) end
    local slot = match(T.slot_mark, TH.slot_mark, R.slot_mark)
    if not slot then error("未命中强化页空材料槽", 0) end
    tap_hit(slot)
    Svc.sleep(1300)
    if not wait_for(function() return is_material_list_page() end, 5000, 200) then
        error("素材选择页未能打开", 0)
    end
    if not ensure_list_icons() then error("素材列表未能切到最密档", 0) end
    scroll_craft_list_top()
end

-- ---------------------------------------------------------------------------
-- 网格扫描与选卡
-- ---------------------------------------------------------------------------

local function scan_list(header_filter, on_obs)
    for page = 0, 11 do
        check()
        if not is_base_or_material_list() then error("列表扫描时列表身份丢失", 0) end
        for row = 0, 3 do
            for col = 0, 6 do
                check()
                if not refresh_ok() then error("列表扫描刷新失败", 0) end
                if not cell_empty(row, col) then
                    local lv = header_level_at(row, col)
                    -- 表头 OCR 偶发漏读：lv=nil 时也长按预览核验，避免漏扫同格导致重复/缺组。
                    if lv == nil or header_filter(lv) then
                        local obs = preview_cell(row, col)
                        if not obs then
                            host.log("warn", string.format(
                                "craft_essence: 格子 (%d,%d) 长按未打开详情，跳过", row, col))
                        else
                            if on_obs({ page = page, row = row, col = col, obs = obs }) then return true end
                        end
                    end
                end
            end
        end
        if not scroll_craft_list_down() then return false end
    end
    error("列表扫描达到 12 页上限，未能确认已无更多对象", 0)
end

local function goto_list_page(page_idx)
    if not scroll_craft_list_top() then error("列表回顶失败", 0) end
    for _ = 1, page_idx do
        if not scroll_craft_list_down() then break end
    end
end

local function find_on_current_page(header_filter, accept)
    local found = nil
    scan_list(header_filter, function(c)
        if accept(c.obs) then
            found = c
            return true
        end
        return false
    end)
    return found
end

local function select_list_cell(cell)
    local now = preview_cell(cell.row, cell.col)
    if not now then error("底卡候选复核长按失败", 0) end
    if not same_card(now, cell.obs) then error("底卡候选在点击前发生变化", 0) end
    Svc.sleep(350)
    -- 原 TS ctx.tapRoi(gridCellRect)：Lua 必须用同帧列表证据 token 绑定点击。
    if not refresh_ok() then error("底卡点击前刷新失败", 0) end
    local ev = match(T.list_mark, TH.list_mark, R.list_mark)
    if not ev or ev.tok == nil then
        error("底卡点击缺少同帧列表页证据（fail-closed）", 0)
    end
    local tapped, terr = host.tap_roi(ev.tok, grid_cell_rect(cell.row, cell.col))
    if not tapped then
        error("底卡点击 tap_roi 失败: " .. tostring(terr), 0)
    end
    Svc.sleep(1400)
    if not wait_for(function() return is_craft_selected_page() end, 7000, 200) then
        error("点击底卡后未确认进入已选底卡强化页", 0)
    end
    local base = preview_current_base()
    if not same_card(base, cell.obs) then error("已选底卡详情与候选不一致", 0) end
    return base
end

local function select_material_cells(picks, expected_start)
    if #picks == 0 then return end
    local expected = expected_start
    for _, pick in ipairs(picks) do
        check()
        refresh_ok()
        if not is_material_list_page() then error("选素材时离开素材选择页", 0) end
        if cell_selected(pick.row, pick.col) then
            -- 已经选中：只接受计数已包含它的情况，避免误点取消
            host.log("debug", string.format(
                "craft_essence: 格子 (%d,%d) 已是选中态，跳过点击", pick.row, pick.col))
        else
            local now = preview_cell(pick.row, pick.col)
            if not now then error("素材候选复核长按失败", 0) end
            if not same_card(now, pick.obs) then error("素材候选在点击前发生变化", 0) end
            Svc.sleep(350)
            -- 原 TS ctx.tapRoi(gridCellRect)：素材页同帧 material_title 证据 token。
            if not refresh_ok() then error("素材点击前刷新失败", 0) end
            local ev = match(T.material_title, TH.material_title, R.material_title)
            if not ev or ev.tok == nil then
                error("素材点击缺少同帧素材页证据（fail-closed）", 0)
            end
            local tapped, terr = host.tap_roi(ev.tok, grid_cell_rect(pick.row, pick.col))
            if not tapped then
                error("素材点击 tap_roi 失败: " .. tostring(terr), 0)
            end
            expected = expected + 1
            local ok_count = wait_for(function()
                local n = read_material_count()
                return n ~= nil and n == expected
            end, 2600, 180)
            if not ok_count then
                local n = read_material_count()
                error(string.format(
                    "已选数量未按预期递增：期望 %d，OCR=%s",
                    expected,
                    n == nil and "null" or tostring(n)
                ), 0)
            end
        end
    end
end

local function match_any_in(specs, roi)
    for _, spec in ipairs(specs) do
        local h = match(spec[1], spec[2], roi)
        if h then return h end
    end
    return nil
end

local DECIDE_SPECS = {
    { T.decide_btn, TH.decide },
    { T.decide_alt, TH.decide },
    { "enhance/confirm_btn_wide", 0.08 },
    { "enhance/confirm_btn", 0.14 },
    { "enhance/execute_btn", 0.14 },
}

local CONFIRM_DECIDE_SPECS = {
    { "enhance/confirm_btn_wide", 0.05 },
    { T.decide_alt, 0.08 },
    { "enhance/confirm_btn", 0.08 },
    { T.decide_btn, TH.decide },
    { "enhance/execute_btn", TH.decide },
}

-- ---------------------------------------------------------------------------
-- 推荐选择（自动配置）
-- ---------------------------------------------------------------------------

local TYPE_TOGGLES = {
    { label = "通常", roi = { x = 301, y = 188, w = 108, h = 38 } },
    { label = "魔力棱镜兑换", roi = { x = 479, y = 188, w = 108, h = 38 } },
    { label = "纪念活动", roi = { x = 655, y = 188, w = 108, h = 38 } },
    { label = "活动召唤", roi = { x = 830, y = 188, w = 108, h = 38 } },
    { label = "活动报酬", roi = { x = 1006, y = 188, w = 108, h = 38 } },
    { label = "经验值礼装", roi = { x = 301, y = 266, w = 108, h = 38 } },
    { label = "巧克力回礼", roi = { x = 479, y = 266, w = 108, h = 38 } },
}
local RARITY_TOGGLES = {
    { label = "★1", roi = { x = 301, y = 345, w = 108, h = 38 } },
    { label = "★2", roi = { x = 479, y = 345, w = 108, h = 38 } },
    { label = "★3", roi = { x = 655, y = 345, w = 108, h = 38 } },
    { label = "★4", roi = { x = 830, y = 345, w = 108, h = 38 } },
    { label = "★5", roi = { x = 1006, y = 345, w = 108, h = 38 } },
}
local STRENGTH_TOGGLES = {
    { label = "未强化", roi = { x = 301, y = 423, w = 108, h = 38 } },
    { label = "已强化", roi = { x = 479, y = 423, w = 108, h = 38 } },
}

--- 推荐弹窗开关：白底=选中(on)，蓝底=未选中(off)；均值亮度居中视为未知，fail-closed。
local function classify_toggle(roi)
    local c = host.avg_color(roi)
    if not c then return "unknown" end
    local lum = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
    if lum >= 178 then return "on" end
    if lum <= 150 then return "off" end
    return "unknown"
end

local function set_toggle(spec, want_on, label)
    for _ = 1, 3 do
        check()
        if not refresh_ok() then return false end
        local st = classify_toggle(spec.roi)
        if st == "unknown" then
            host.log("warn", string.format(
                "craft_essence: 推荐筛选「%s/%s」状态无法确认（亮度灰区），fail-closed",
                tostring(label), tostring(spec.label)))
            return false
        end
        if (st == "on") == want_on then return true end
        -- 原 TS ctx.tapRoi(spec.roi)：同帧推荐弹窗证据 token 绑定几何点击。
        local ev = match(T.recommend_title, TH.recommend_title, R.recommend_title)
        if not ev then ev = match(T.recommend_close, TH.recommend_close, R.recommend_close) end
        if not ev or ev.tok == nil then
            host.log("warn", string.format(
                "craft_essence: 推荐筛选「%s/%s」开关点击缺少同帧推荐弹窗证据，fail-closed",
                tostring(label), tostring(spec.label)))
            return false
        end
        local tapped, terr = host.tap_roi(ev.tok, spec.roi)
        if not tapped then
            host.log("warn", string.format(
                "craft_essence: 推荐筛选「%s/%s」tap_roi 失败: %s",
                tostring(label), tostring(spec.label), tostring(terr)))
            return false
        end
        Svc.sleep(420)
    end
    refresh_ok()
    local st = classify_toggle(spec.roi)
    return st ~= "unknown" and ((st == "on") == want_on)
end

local function fast_profile(opts)
    return {
        label = "fast",
        rarities = { true, true, opts.eat3 == true, opts.eat4 == true, false },
    }
end

local PROFILE_TWO = { label = "two", rarities = { false, true, false, false, false } }
local PROFILE_ONE = { label = "one", rarities = { true, false, false, false, false } }

local function recommend_dialog_open()
    return match(T.recommend_title, TH.recommend_title, R.recommend_title) ~= nil
        and match(T.recommend_close, TH.recommend_close, R.recommend_close) ~= nil
end

local function configure_recommend_dialog(profile)
    -- 种类：仅「通常」ON，其余 6 类 OFF（安全白名单）
    for i = 1, #TYPE_TOGGLES do
        if not set_toggle(TYPE_TOGGLES[i], i == 1, "种类") then
            error("推荐选择种类筛选无法设为安全状态: " .. TYPE_TOGGLES[i].label, 0)
        end
    end
    for i = 1, #RARITY_TOGGLES do
        if not set_toggle(RARITY_TOGGLES[i], profile.rarities[i] == true, "稀有度") then
            error("推荐选择稀有度筛选无法设为预期状态: " .. RARITY_TOGGLES[i].label, 0)
        end
    end
    for i = 1, #STRENGTH_TOGGLES do
        if not set_toggle(STRENGTH_TOGGLES[i], i == 1, "强化状况") then
            error("推荐选择强化状况筛选无法设为预期状态: " .. STRENGTH_TOGGLES[i].label, 0)
        end
    end
    -- 自动配置必须 ON
    local on_ok = false
    for _ = 1, 3 do
        refresh_ok()
        if match(T.auto_toggle_on, TH.auto_toggle, R.auto_toggle) then
            on_ok = true
            break
        end
        local off = match(T.auto_toggle_off, TH.auto_toggle, R.auto_toggle)
        if not off then error("推荐弹窗自动配置开关状态未知", 0) end
        tap_hit(off)
        Svc.sleep(450)
    end
    if not on_ok then
        refresh_ok()
        if not match(T.auto_toggle_on, TH.auto_toggle, R.auto_toggle) then
            error("推荐弹窗自动配置未能切换为开", 0)
        end
    end
    refresh_ok()
    -- 最终整体复核：重新逐项确认，防止中途动画吞点击
    for i = 1, #TYPE_TOGGLES do
        if (classify_toggle(TYPE_TOGGLES[i].roi) == "on") ~= (i == 1) then
            error("推荐选择种类筛选最终复核不一致", 0)
        end
    end
    for i = 1, #RARITY_TOGGLES do
        if (classify_toggle(RARITY_TOGGLES[i].roi) == "on") ~= (profile.rarities[i] == true) then
            error("推荐选择稀有度筛选最终复核不一致", 0)
        end
    end
    for i = 1, #STRENGTH_TOGGLES do
        if (classify_toggle(STRENGTH_TOGGLES[i].roi) == "on") ~= (i == 1) then
            error("推荐选择强化状况筛选最终复核不一致", 0)
        end
    end
end

local function close_recommend_dialog()
    for _ = 1, 3 do
        check()
        if not refresh_ok() then error("推荐弹窗刷新失败", 0) end
        if match(T.recommend_close, TH.recommend_close, R.recommend_close) == nil then
            -- 无匹配素材提示等前景弹窗：先关它
            if match(T.recommend_empty, TH.recommend_empty, R.recommend_empty) then
                local c = match(T.close_btn, TH.close_btn, R.popup_close_center)
                if c then
                    tap_hit(c)
                    Svc.sleep(700)
                    goto close_recommend_continue
                end
            end
            return
        end
        do
            local h = match(T.recommend_close, TH.recommend_close, R.recommend_close)
            if h then
                tap_hit(h)
                Svc.sleep(750)
                refresh_ok()
                if match(T.recommend_close, TH.recommend_close, R.recommend_close) == nil then return end
            end
        end
        ::close_recommend_continue::
    end
    error("推荐选择弹窗未能关闭", 0)
end

local function run_recommend_auto_fill(profile)
    if not refresh_ok() or not is_craft_selected_page() then
        error("推荐填充前不在已选底卡强化页", 0)
    end
    local btn = match(T.recommend_btn, TH.recommend_btn, R.recommend_btn)
    if not btn then error("未命中推荐选择按钮", 0) end
    tap_hit(btn)
    Svc.sleep(1000)
    if not wait_for(function() return recommend_dialog_open() end, 4000, 180) then
        error("推荐选择弹窗未打开", 0)
    end
    local fill_result = nil
    local ok, err = pcall(function()
        configure_recommend_dialog(profile)
        refresh_ok()
        local exec = match(T.recommend_execute, TH.recommend_execute, R.recommend_execute)
        if not exec then error("推荐弹窗未命中执行按钮", 0) end
        tap_hit(exec)
        Svc.sleep(800)
        local deadline = now_ms() + 7000
        while true do
            check()
            if not refresh_ok() then error("推荐执行后刷新失败", 0) end
            if screen.handle_network_error() then
                -- continue
            else
                if match(T.recommend_empty, TH.recommend_empty, R.recommend_empty) then
                    local close_empty = match(T.close_btn, TH.close_btn, R.popup_close_center)
                    if not close_empty then error("推荐无匹配提示未命中关闭按钮", 0) end
                    tap_hit(close_empty)
                    Svc.sleep(700)
                    if not wait_for(function() return recommend_dialog_open() end, 2500, 180) then
                        error("关闭无匹配提示后未回到推荐弹窗", 0)
                    end
                    local close_dlg = match(T.recommend_close, TH.recommend_close, R.recommend_close)
                    if close_dlg then tap_hit(close_dlg) end
                    Svc.sleep(700)
                    wait_for(function() return not recommend_dialog_open() end, 2500, 180)
                    fill_result = "empty"
                    return
                end
                if not recommend_dialog_open() and is_craft_selected_page() then
                    Svc.sleep(350)
                    refresh_ok()
                    fill_result = "filled"
                    return
                end
                if now_ms() >= deadline then
                    error("推荐执行后未确认返回强化页或空提示", 0)
                end
                Svc.sleep(250)
            end
        end
    end)
    if not ok then
        pcall(close_recommend_dialog)
        error(err, 0)
    end
    return fill_result
end

-- ---------------------------------------------------------------------------
-- 动态数值
-- ---------------------------------------------------------------------------

local function read_level_on_selected_page()
    local rois = {
        R.level_tight,
        R.level_banner,
        { x = 390, y = 440, w = 300, h = 70 },
    }
    for _, roi in ipairs(rois) do
        for _ = 1, 2 do
            local txt = ocr_text(roi)
            if txt ~= nil then
                local lv = ce.parse_level_text(txt)
                if lv then return lv end
            end
            Svc.sleep(120)
            refresh_ok()
        end
    end
    return nil
end

local function read_remain_exp()
    for _ = 1, 3 do
        local raw = ocr_text(R.remain_exp)
        if raw ~= nil then
            local v = ce.parse_number_text(raw, false)
            if v ~= nil and v >= 0 then return v end
        end
        Svc.sleep(140)
        refresh_ok()
    end
    return nil
end

local function extract_last_number(text)
    local norm = string.gsub(ce.normalize_digits_text(text), "%s+", "")
    if norm == "" then return nil end
    -- 优先按千分位分组匹配（逗号或 OCR 误读的句点）
    local last_grouped = nil
    local i = 1
    local n = #norm
    while i <= n do
        local c = string.sub(norm, i, i)
        if c >= "0" and c <= "9" then
            local matched_end = nil
            local matched_str = nil
            for dlen = 3, 1, -1 do
                local digits = string.sub(norm, i, i + dlen - 1)
                if #digits == dlen and digits:match("^%d+$") then
                    local p = i + dlen
                    local groups = 0
                    while true do
                        local sep = string.sub(norm, p, p)
                        if sep == "," or sep == "." then
                            local g = string.sub(norm, p + 1, p + 3)
                            if #g == 3 and g:match("^%d%d%d$") then
                                p = p + 4
                                groups = groups + 1
                            else
                                break
                            end
                        else
                            break
                        end
                    end
                    if groups >= 1 then
                        matched_end = p - 1
                        matched_str = string.sub(norm, i, matched_end)
                        break
                    end
                end
            end
            if matched_str then
                local v = tonumber(string.gsub(matched_str, "[.,]", ""))
                if v ~= nil and v == v and v ~= math.huge and v ~= -math.huge then
                    last_grouped = v
                end
                i = matched_end + 1
            else
                i = i + 1
            end
        else
            i = i + 1
        end
    end
    if last_grouped ~= nil then return last_grouped end
    local last_run = nil
    for m in string.gmatch(norm, "%d+") do last_run = m end
    if not last_run then return nil end
    local v = tonumber(last_run)
    if v ~= nil and v == v and v ~= math.huge and v ~= -math.huge then return v end
    return nil
end

local function read_qp_cost(allow_zero)
    local rois = {
        R.qp_cost,
        { x = 690, y = 625, w = 220, h = 50 },
        { x = 650, y = 620, w = 300, h = 60 },
    }
    local diag = {}
    for ri = 1, #rois do
        local roi = rois[ri]
        for _ = 1, 2 do
            local raw = ocr_text(roi)
            if raw ~= nil then
                local v = ce.parse_number_text(raw, true)
                if v == nil then v = extract_last_number(raw) end
                diag[#diag + 1] = string.format(
                    "r%d:%s->%s",
                    ri - 1,
                    json.encode(short_text(raw, 24)),
                    v == nil and "null" or tostring(v)
                )
                if v ~= nil and v >= 0 and (allow_zero or v > 0) then return v end
            else
                diag[#diag + 1] = string.format("r%d:ERR", ri - 1)
            end
            Svc.sleep(120)
            refresh_ok()
        end
    end
    local lines = ocr_lines({ x = 560, y = 590, w = 720, h = 130 })
    if lines then
        local parts = {}
        for _, l in ipairs(lines) do
            parts[#parts + 1] = string.format("\"%s\"@%s,%s", short_text(l.text, 20), tostring(l.x), tostring(l.y))
        end
        host.log("warn", "craft_essence: QP读数失败 diag=[" .. table.concat(diag, ";")
            .. "] lines=" .. table.concat(parts, " | "))
    else
        host.log("warn", "craft_essence: QP读数失败 diag=[" .. table.concat(diag, ";") .. "]")
    end
    return nil
end

local function read_confirm_cost()
    local dialog_area = { x = 340, y = 300, w = 600, h = 190 }
    local lines = ocr_lines(dialog_area)
    if lines and #lines > 0 then
        local desc_parts = {}
        for _, l in ipairs(lines) do
            desc_parts[#desc_parts + 1] = string.format(
                "\"%s\"@%s,%s,%s,%s",
                short_text(l.text, 30), tostring(l.x), tostring(l.y), tostring(l.w), tostring(l.h))
        end
        host.log("debug", "craft_essence: confirm_ocr " .. table.concat(desc_parts, " | "))
        local label = nil
        local numeric = {}
        for _, l in ipairs(lines) do
            local compact = string.gsub(ce.normalize_digits_text(l.text), "%s+", "")
            local cy = l.y + l.h / 2
            if not label
                and (string.find(compact, "所需", 1, true) or string.find(compact, "所須", 1, true))
                and not (string.find(compact, "持有", 1, true) or string.find(compact, "所持", 1, true)) then
                label = { line = l, cy = cy }
            end
            local value = extract_last_number(l.text)
            if value ~= nil then
                numeric[#numeric + 1] = { line = l, cy = cy, value = value, idx = #numeric + 1 }
            end
        end
        if label then
            local function is_hold(t)
                return string.find(tostring(t or ""), "持有", 1, true) ~= nil
                    or string.find(tostring(t or ""), "所持", 1, true) ~= nil
            end
            if not is_hold(label.line.text) then
                local same_line_val = extract_last_number(label.line.text)
                if same_line_val ~= nil then
                    return { value = same_line_val, raw = label.line.text, via = "label_line" }
                end
            end
            local candidates = {}
            for _, n in ipairs(numeric) do
                if not is_hold(n.line.text) then candidates[#candidates + 1] = n end
            end
            table.sort(candidates, function(a, b)
                local da = math.abs(a.cy - label.cy)
                local db = math.abs(b.cy - label.cy)
                if da ~= db then return da < db end
                return a.idx < b.idx
            end)
            if #candidates > 0 and math.abs(candidates[1].cy - label.cy) <= 32 then
                return { value = candidates[1].value, raw = candidates[1].line.text, via = "nearest_number" }
            end
        end
    end
    local raw = ocr_text(R.confirm_cost)
    if raw ~= nil then
        local value = ce.parse_number_text(raw, true)
        if value == nil then value = extract_last_number(raw) end
        if value ~= nil and value >= 0 then
            return { value = value, raw = raw, via = "roi" }
        end
    end
    return nil
end

--- 确认框身份：标题模板 + 至少一个底部「取消/决定」按钮（避免亮色背景上标题模板假阳性）。
local function confirm_dialog_parts()
    local title = match(EXTRA_T.confirm_title, TH.confirm_title, R.confirm_title)
    if not title then return nil end
    local cancel = match(T.confirm_cancel, TH.confirm_cancel, R.confirm_cancel)
    local decide = match_any_in(CONFIRM_DECIDE_SPECS, R.confirm_decide)
    if not cancel and not decide then return nil end
    return { title = title, cancel = cancel, decide = decide }
end

local function ocr_text_area(roi)
    local lines = ocr_lines(roi)
    if lines and #lines > 0 then
        local parts = {}
        for _, l in ipairs(lines) do parts[#parts + 1] = tostring(l.text or "") end
        return table.concat(parts, "")
    end
    local txt = ocr_text(roi)
    return txt or ""
end

local function find_first_pos(s, needles)
    local best = nil
    for _, n in ipairs(needles) do
        local p = string.find(s, n, 1, true)
        if p and (best == nil or p < best) then best = p end
    end
    return best
end

local function is_qp_insufficient_text(text)
    local s = string.gsub(ce.normalize_digits_text(text), "%s+", "")
    local lower = string.lower(s)
    local qp_pos = find_first_pos(lower, { "qp", "量子" })
    local short_pos = find_first_pos(s, { "不足", "不够", "不夠", "足りません" })
    if qp_pos and short_pos and qp_pos <= short_pos then return true end
    local short_pos2 = find_first_pos(s, { "不足", "不够", "不夠", "足りません" })
    local qp_pos2 = find_first_pos(lower, { "qp", "量子" })
    return short_pos2 ~= nil and qp_pos2 ~= nil and short_pos2 <= qp_pos2
end

local function dismiss_center_popup()
    local c = match(T.close_btn, TH.close_btn, R.popup_close_center)
    if not c then c = match(T.popup_close_text, TH.popup_close, R.popup_close_center) end
    if c then
        tap_hit(c)
        Svc.sleep(700)
    end
end

--- 取消强化二次确认弹窗（只点识别到的「取消」模板，未命中不盲点）。
local function cancel_confirm_dialog()
    local c = match(T.confirm_cancel, TH.confirm_cancel, R.confirm_cancel)
    if c then
        tap_hit(c)
        Svc.sleep(700)
    end
end

--- 已强化素材「强化用素材的灵基确认」红色标题弹窗（国服）。
local function is_upgraded_warning_dialog()
    return match(EXTRA_T.upgraded_warning, TH.upgraded_warning, R.upgraded_warning) ~= nil
end

--- 关闭「灵基确认」弹窗：只点识别到的「取消」模板，未命中不盲点。
local function cancel_upgraded_warning()
    local c = match(T.warn_cancel, TH.warn_cancel, R.warn_cancel)
    if not c then c = match(T.confirm_cancel, TH.confirm_cancel, R.confirm_cancel) end
    if c then
        tap_hit(c)
        Svc.sleep(850)
    end
end

--- 已强化素材白名单：把「灵基确认」滑块从锁定端拖到解锁端，复核开锁图标后再点弹窗内命中的「决定」。
local function confirm_upgraded_warning_dialog()
    for _ = 1, 2 do
        if match(T.warn_slider_unlocked, TH.warn_slider, R.warn_slider) then break end
        local lock = match(T.warn_slider_locked, TH.warn_slider, R.warn_slider)
        if not lock then return false end
        local cx = lock.x + lock.w / 2
        local cy = lock.y + lock.h / 2
        host.swipe(cx / 1280, cy / 720, 1000 / 1280, cy / 720, 900)
        Svc.sleep(700)
        if not refresh_ok() then return false end
    end
    if not match(T.warn_slider_unlocked, TH.warn_slider, R.warn_slider) then return false end
    local decide = match(T.warn_decide, TH.warn_decide, R.warn_decide)
    if not decide then return false end
    tap_hit(decide)
    Svc.sleep(950)
    return true
end

-- ---------------------------------------------------------------------------
-- 提交强化
-- ---------------------------------------------------------------------------

local function submit_enhancement(expected_cost, opts, allow_upgraded_warning)
    allow_upgraded_warning = allow_upgraded_warning == true
    if not refresh_ok() or not is_craft_selected_page() then
        error("提交强化前不在已选底卡强化页", 0)
    end
    -- 选完素材返回强化页后按钮由灰转亮有短暂动画：识别到高亮强化按钮才继续（最多等 1.6s）。
    local up = match(T.upgrade_btn, TH.upgrade_btn, R.upgrade_btn)
    local tries = 0
    while not up and tries < 8 do
        Svc.sleep(200)
        if not refresh_ok() then break end
        up = match(T.upgrade_btn, TH.upgrade_btn, R.upgrade_btn)
        tries = tries + 1
    end
    if not up then
        local any = match(T.upgrade_btn, 1.0, R.upgrade_btn)
        local clear_diag = match(T.clear_btn, 1.0, R.clear_btn)
        local rec_diag = match(T.recommend_btn, 1.0, R.recommend_btn)
        local cost_txt
        local raw_cost = ocr_text(R.qp_cost)
        if raw_cost == nil then cost_txt = "ERR" else cost_txt = raw_cost end
        host.log("warn", string.format(
            "强化按钮未命中: upgradeBest=%s clearBest=%s recBest=%s qp=\"%s\"",
            any and string.format("%.3f", any.score) or "none",
            clear_diag and string.format("%.3f", clear_diag.score) or "none",
            rec_diag and string.format("%.3f", rec_diag.score) or "none",
            short_text(cost_txt, 30)
        ))
        error("未命中概念礼装强化按钮", 0)
    end
    tap_hit(up)
    Svc.sleep(800)
    local deadline = now_ms() + 45000
    local confirmed = false
    local accepted_via_warning = false
    local last_ocr_at = nil
    local title_diag_logged = nil
    local now = 0
    while true do
        check()
        if not refresh_ok() then error("强化提交后刷新失败", 0) end
        if screen.handle_network_error() then
            goto submit_continue
        end
        now = now_ms()
        if last_ocr_at == nil or now - last_ocr_at >= 1500 then
            last_ocr_at = now
            local text = ocr_text_area(X.text_region)
            if is_qp_insufficient_text(text) then
                dismiss_center_popup()
                return { state = "qp_insufficient" }
            end
        end
        -- 高星素材警告默认拒绝（fast/qp 都不应产生高星素材）
        if match(T.high_star_confirm, 0.10, X.center_popup) then
            cancel_upgraded_warning()
            return { state = "blocked", reason = "high_star_material_warning" }
        end
        if is_upgraded_warning_dialog() then
            if not allow_upgraded_warning then
                cancel_upgraded_warning()
                return { state = "blocked", reason = "upgraded_material_warning" }
            end
            -- 仅 qp_efficient 转移经验包允许「已强化 1★ 经验包」白名单：拖滑块解锁后只点弹窗内识别到的决定。
            if not confirm_upgraded_warning_dialog() then
                cancel_upgraded_warning()
                return { state = "blocked", reason = "upgraded_warning_confirm_failed" }
            end
            accepted_via_warning = true
            goto submit_continue
        end
        -- 普通二次确认框：标题 + 取消/决定按钮（标题模板在亮色背景可能假阳性，必须组合判定）
        local confirm = confirm_dialog_parts()
        if confirm then
            if confirmed then
                Svc.sleep(300)
                goto submit_continue
            end
            if not confirm.decide then
                cancel_confirm_dialog()
                return { state = "blocked", reason = "confirm_decide_missing" }
            end
            local cost_read = read_confirm_cost()
            if cost_read == nil then
                if title_diag_logged == nil or now_ms() - title_diag_logged > 3000 then
                    title_diag_logged = now_ms()
                    host.log("warn", "craft_essence: 确认框费用OCR未读出，暂不点击，继续等待确认框/结果")
                end
                Svc.sleep(300)
                goto submit_continue
            end
            if cost_read.value ~= expected_cost then
                cancel_confirm_dialog()
                return {
                    state = "blocked",
                    reason = string.format(
                        "confirm_cost_mismatch: expected=%s ocr=%s via=%s raw=%s",
                        tostring(expected_cost), tostring(cost_read.value), tostring(cost_read.via),
                        short_text(cost_read.raw, 40)),
                }
            end
            tap_hit(confirm.decide)
            confirmed = true
            Svc.sleep(900)
            goto submit_continue
        end
        if match(T.no_material, TH.no_material, X.center_popup) then
            dismiss_center_popup()
            return { state = "no_material" }
        end
        -- 成功结果页「请点击游戏界面」：命中才点
        local hint = match(EXTRA_T.tap_hint, 0.05, R.result_tap_hint)
        if hint then
            tap_hit(hint)
            Svc.sleep(550)
            goto submit_continue
        end
        -- 返还经验等带关闭按钮的提示
        if not is_craft_selected_page() then
            local c = match(T.close_btn, TH.close_btn, X.center_popup)
            if c and (confirmed or accepted_via_warning) then
                tap_hit(c)
                Svc.sleep(700)
                goto submit_continue
            end
        end
        if is_craft_selected_page() then
            if not confirmed and not accepted_via_warning then
                -- 强化按钮点击后未出现确认框且仍停在强化页：可能点击被吞（按钮未命中）或已直接完成；仅接受有明确结果，否则停止。
                if now_ms() + 3000 > deadline then error("提交强化后未出现确认框", 0) end
                Svc.sleep(300)
                goto submit_continue
            end
            -- 回强化页后再次确认没有残留确认框
            if confirm_dialog_parts() then goto submit_continue end
            return { state = "returned" }
        end
        if now_ms() >= deadline then error("等待强化结果超时（45s）", 0) end
        Svc.sleep(350)
        ::submit_continue::
    end
end

local function click_material_decide(allow_upgraded_warning)
    local decide = match_any_in(DECIDE_SPECS, R.material_decide)
    if not decide then error("素材选择页未命中决定按钮（可能未选中任何素材）", 0) end
    tap_hit(decide)
    Svc.sleep(900)
    for _ = 1, 8 do
        check()
        if not refresh_ok() then error("素材决定后刷新失败", 0) end
        if screen.handle_network_error() then
            goto decide_continue
        end
        if is_craft_selected_page() then return end
        if is_upgraded_warning_dialog() then
            if not allow_upgraded_warning then
                cancel_upgraded_warning()
                error("出现未授权的已强化素材警告，拒绝确认", 0)
            end
            if not confirm_upgraded_warning_dialog() then
                cancel_upgraded_warning()
                error("已强化素材灵基确认滑块解锁/决定失败", 0)
            end
            goto decide_continue
        end
        if match(T.high_star_confirm, 0.10, X.center_popup) then
            cancel_upgraded_warning()
            error("出现高星素材警告，拒绝确认", 0)
        end
        if is_material_list_page() then
            -- 还在素材页：可能计数/列表刷新，重试等待
            Svc.sleep(300)
        else
            Svc.sleep(300)
        end
        ::decide_continue::
    end
    error("点击素材决定后未回到已选底卡强化页", 0)
end

-- ---------------------------------------------------------------------------
-- 锁定保护 / 造底卡 / 经验包
-- ---------------------------------------------------------------------------

local function obs_as_card(obs)
    return {
        id = (obs.equip_id ~= "" and obs.equip_id) or obs.name,
        name = obs.name,
        rarity = obs.rarity,
        limit_break = obs.limit_break,
        level = obs.current,
        max_level = obs.max_level,
        locked = obs.locked,
        marked = obs.marked,
    }
end

--- 当前已选底卡长按详情：若未锁则点详情锁图标一次并复核；只接受已核验的当前底卡。
local function ensure_current_base_locked(expected)
    refresh_ok()
    long_press_at(190, 320, 1500)
    if not wait_detail_open(5000) then error("锁定保护：长按当前底卡未打开详情", 0) end
    Svc.sleep(180)
    if not refresh_ok() then error("锁定保护：详情刷新失败", 0) end
    local ok, res = pcall(function()
        local obs = read_detail()
        if not same_identity(obs, expected) then
            error("锁定保护：当前底卡身份与预期不一致", 0)
        end
        if obs.locked then return obs end
        local off = match(T.lock_off, TH.detail_lock, R.detail_lock)
        if not off or match(T.lock_on, TH.detail_lock, R.detail_lock) then
            error("锁定保护：未唯一确认详情锁图标为未锁定", 0)
        end
        tap_hit(off)
        Svc.sleep(700)
        if not wait_for(function()
            local on = match(T.lock_on, TH.detail_lock, R.detail_lock)
            local o2 = match(T.lock_off, TH.detail_lock, R.detail_lock)
            return on ~= nil and o2 == nil
        end, 2500, 150) then
            error("锁定保护：点击锁定后未确认锁图标变为已锁定（绝不重复点击）", 0)
        end
        if not refresh_ok() then error("锁定保护：刷新失败", 0) end
        obs = read_detail()
        if not obs.locked then error("锁定保护：复核仍显示未锁定", 0) end
        return obs
    end)
    local cok, cerr = pcall(close_detail)
    if not cok then error(cerr, 0) end
    if not ok then error(res, 0) end
    return res
end

local function raw_header_filter(ball_star)
    local init_max = ce.max_level_for(ball_star, 0)
    -- 原始未强化卡必为 Lv.1/初始上限（isUsableRawObs 同条件），表头即可排除已强化/已突破卡。
    return function(lv)
        return lv ~= nil and lv.current == 1 and lv.max == init_max
    end
end

local function is_usable_raw_obs(obs, ball_star)
    return obs.equip_id ~= ""
        and obs.rarity == ball_star
        and obs.current == 1
        and obs.max_level == ce.max_level_for(ball_star, 0)
        and obs.limit_break == 0
        and obs.locked == false
        and obs.marked == false
end

--- 扫描当前（已筛选到 ballStar 的）列表全部页，按 equipId 汇总未锁原始卡。
local function collect_raw_groups(ball_star)
    local groups = {}
    if not scroll_craft_list_top() then error("原始底卡扫描回顶失败", 0) end
    scan_list(raw_header_filter(ball_star), function(c)
        if not is_usable_raw_obs(c.obs, ball_star) then return false end
        local key = c.obs.equip_id ~= "" and c.obs.equip_id or c.obs.name
        if not groups[key] then groups[key] = {} end
        local arr = groups[key]
        arr[#arr + 1] = c
        return false
    end)
    local keys = {}
    for k in pairs(groups) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = { key = k, cells = groups[k] } end
    return out
end

local function find_raw_cell_on_page(ball_star, key)
    return find_on_current_page(raw_header_filter(ball_star), function(obs)
        if not is_usable_raw_obs(obs, ball_star) then return false end
        local k = obs.equip_id ~= "" and obs.equip_id or obs.name
        return k == key
    end)
end

local function sort_raw_groups(groups)
    table.sort(groups, function(a, b)
        if #a.cells ~= #b.cells then return #a.cells > #b.cells end
        return a.key < b.key
    end)
end

local function build_new_base(opts, state, ball_star)
    local groups = collect_raw_groups(ball_star)
    sort_raw_groups(groups)
    local chosen = nil
    for _, g in ipairs(groups) do
        if #g.cells >= 5 and g.cells[1].obs.equip_id ~= "" then
            chosen = g
            break
        end
    end
    if not chosen then
        host.log("info", string.format(
            "craft_essence: %d★ 未找到 ≥5 张同名未锁原始礼装，无法制作新底卡", ball_star))
        return nil
    end
    host.log("info", string.format(
        "craft_essence: 选定同名原始底卡组 %s（%d 张）", chosen.key, #chosen.cells))
    -- 回到组内第一张所在页并重新定位
    local first = chosen.cells[1]
    goto_list_page(first.page)
    local base_cell = find_raw_cell_on_page(ball_star, chosen.key)
    if not base_cell then error("造底卡：回页后未重新定位到同名原始卡", 0) end
    local base = select_list_cell(base_cell)
    if not is_usable_raw_obs(base, ball_star) then error("造底卡：已选底卡不是未锁原始卡", 0) end

    -- 素材页选 4 张同名原始卡
    open_material_list()
    apply_rarity_filter(ball_star)
    if not ensure_list_icons() then error("造底卡：素材列表未能切最密档", 0) end
    scroll_craft_list_top()
    clear_material_list_selection()
    local picks = {}
    scan_list(raw_header_filter(ball_star), function(c)
        if not is_usable_raw_obs(c.obs, ball_star) then return false end
        local k = c.obs.equip_id ~= "" and c.obs.equip_id or c.obs.name
        if k ~= chosen.key then return false end
        -- 底卡已选入强化页，素材列表本来就不含该底卡；同名同级副本是突破所需材料，不能按身份排除。
        picks[#picks + 1] = c
        return #picks >= 4
    end)
    if #picks < 4 then
        pcall(function()
            clear_material_list_selection()
            close_material_list()
        end)
        error(string.format("造底卡：同名素材不足 4 张（仅找到 %d）", #picks), 0)
    end
    select_material_cells(picks, 0)
    click_material_decide(false)
    local cost = read_qp_cost(false)
    if cost == nil then
        pcall(clear_selected_page_materials)
        error("造底卡：未能读出所需 QP", 0)
    end
    if opts.max_qp > 0 and state.committed_qp + cost > opts.max_qp then
        clear_selected_page_materials()
        state.batches = state.batches + 1
        state.committed_qp = state.committed_qp + cost
        error("造底卡批次超出 QP 预算（已清空素材，未提交）", 0)
    end
    if state.batches >= opts.max_batches then
        clear_selected_page_materials()
        return nil
    end
    local sub = submit_enhancement(cost, opts)
    if sub.state == "qp_insufficient" then
        state.batches = state.batches + 1
        error("造底卡：QP 不足", 0)
    end
    if sub.state ~= "returned" then
        error("造底卡提交被阻止: " .. tostring(sub.reason or sub.state), 0)
    end
    state.batches = state.batches + 1
    state.committed_qp = state.committed_qp + cost
    state.freed_estimate = state.freed_estimate + 4
    local after = preview_current_base()
    if not same_identity(after, base) then error("造底卡：强化后底卡身份变化", 0) end
    local final_max = ce.max_level_for(ball_star, 4)
    if after.max_level ~= final_max or after.limit_break ~= 4 then
        -- 未满破：锁定半成品保护后停止（绝不作为普通素材被吃掉）
        local prot = ensure_current_base_locked(after)
        host.log("warn", string.format(
            "craft_essence: 造底卡后上限=%d 非满破，已锁半成品保护并停止", prot.max_level))
        return nil
    end
    local locked = ensure_current_base_locked(after)
    if not locked.locked then error("造底卡：锁定后复核仍未锁定", 0) end
    host.log("info", string.format(
        "craft_essence: 新底卡 %s 满破上限 %d 已锁定，当前 Lv.%d/%d",
        locked.name, locked.max_level, locked.current, locked.max_level))
    return locked
end

--- 取得一个可喂养的锁定丸子目标：优先已有半成品丸子，其次造新底卡。
local function acquire_target_base(opts, state, ball_star)
    local final_max = ce.max_level_for(ball_star, 4)
    local target_level = math.min(opts.target_level, final_max)
    refresh_ok()
    if is_craft_selected_page() then
        local cur = preview_current_base()
        if ce.is_incomplete_mlb_bomb(obs_as_card(cur), ball_star, target_level) then
            -- 允许复用当前已锁定丸子（例如换底卡后或连续运行）
            host.log("info", string.format(
                "craft_essence: 复用当前锁定丸子 %s Lv.%d/%d", cur.name, cur.current, cur.max_level))
            return cur
        end
    end
    open_base_list()
    apply_rarity_filter(ball_star)
    if not ensure_list_icons() then error("底卡列表未能切最密档", 0) end
    scroll_craft_list_top()
    local found = nil
    scan_list(
        -- 未完成丸子必为 level < targetLevel，表头直接排除满级 50/50 锁定卡，避免逐张长按。
        function(lv) return lv ~= nil and lv.max == final_max and lv.current < target_level end,
        function(c)
            if ce.is_incomplete_mlb_bomb(obs_as_card(c.obs), ball_star, target_level)
                and c.obs.equip_id ~= "" then
                found = c
                return true
            end
            return false
        end
    )
    if found then
        local base = select_list_cell(found)
        if not ce.is_incomplete_mlb_bomb(obs_as_card(base), ball_star, target_level) then
            error("选定目标丸子复核不满足未满级锁定满破条件", 0)
        end
        host.log("info", string.format(
            "craft_essence: 选定已有锁定丸子 %s Lv.%d/%d", base.name, base.current, base.max_level))
        return base
    end
    if not opts.build_base then return nil end
    -- 回顶后扫描原始卡组造底卡
    if not scroll_craft_list_top() then error("底卡列表回顶失败", 0) end
    return build_new_base(opts, state, ball_star)
end

local function finish(state, ok, outcome, reason)
    return {
        ok = ok,
        outcome = outcome,
        reason = reason,
        batches = state.batches,
        completed_bombs = state.completed_bombs,
        committed_qp = state.committed_qp,
        freed_estimate = state.freed_estimate,
    }
end

-- ---------------------------------------------------------------------------
-- fast 模式
-- ---------------------------------------------------------------------------

local function submit_auto_batch_and_verify(opts, state, before, prev_remain, cost)
    if state.batches >= opts.max_batches then
        clear_selected_page_materials()
        error("_batch_limit_precheck", 0)
    end
    local sub = submit_enhancement(cost, opts)
    if sub.state == "qp_insufficient" then error("_qp_insufficient", 0) end
    if sub.state == "no_material" then error("_no_material", 0) end
    if sub.state ~= "returned" then
        error("强化提交被阻止: " .. tostring(sub.reason or sub.state), 0)
    end
    if not refresh_ok() or not is_craft_selected_page() then
        error("强化返回后不在已选底卡强化页", 0)
    end
    local after = preview_current_base()
    if not same_identity(after, before) then error("强化后底卡身份变化", 0) end
    if after.locked ~= true then error("强化后底卡未处于锁定状态", 0) end
    if after.max_level < before.max_level then error("强化后底卡上限异常下降", 0) end
    local after_remain = read_remain_exp()
    local grew = after.current > before.current
        or after.max_level > before.max_level
        or (prev_remain ~= nil and after_remain ~= nil and after_remain > 0 and after_remain < prev_remain)
    if not grew then error("已提交强化但未确认等级/上限/剩余经验增长", 0) end
    state.batches = state.batches + 1
    state.committed_qp = state.committed_qp + cost
    state.freed_estimate = state.freed_estimate + 19 -- 自动填充单批最多 20 张，按 19 保守估算
    return after
end

local function run_fast(opts, state)
    ensure_at_craft_root()
    local ball_star = opts.ball_star
    local target_level = math.min(opts.target_level, ce.max_level_for(ball_star, 4))
    local base = acquire_target_base(opts, state, ball_star)
    if not base then return finish(state, false, "stopped", "no_target_or_base") end

    while true do
        check()
        if state.batches >= opts.max_batches then
            return finish(state, state.batches > 0, "stopped", "batch_limit")
        end
        if base.current >= target_level
            or ce.is_completed_bomb_by_max(base.rarity, base.current, base.max_level) then
            host.log("info", string.format(
                "craft_essence: 丸子完成 %s Lv.%d/%d（已完成 %d）",
                base.name, base.current, base.max_level, state.completed_bombs + 1))
            state.completed_bombs = state.completed_bombs + 1
            local max_bombs = opts.max_completed_bombs or 1
            if max_bombs < 1 then max_bombs = 1 end
            if state.completed_bombs >= max_bombs then
                return finish(state, true, "completed")
            end
            base = acquire_target_base(opts, state, ball_star)
            if not base then return finish(state, true, "completed", "no_more_targets") end
            if state.batches >= opts.max_batches then
                return finish(state, state.batches > 0, "stopped", "batch_limit")
            end
        end
        if not clear_selected_page_materials() then error("强化页预选素材无法清空", 0) end
        local cur = preview_current_base()
        if not same_identity(cur, base) or not cur.locked or cur.max_level ~= ce.max_level_for(ball_star, 4) then
            error("喂养前底卡身份/锁定/上限复核失败", 0)
        end
        local prev_remain = read_remain_exp()
        if cur.current < cur.max_level and (prev_remain == nil or prev_remain <= 0) then
            error("未能读出底卡升级剩余经验，拒绝提交", 0)
        end
        local fill = run_recommend_auto_fill(fast_profile(opts))
        if fill == "empty" then
            return finish(state, state.batches > 0, "stopped", "materials_exhausted")
        end
        local cost = read_qp_cost(false)
        if cost == nil then
            clear_selected_page_materials()
            error("未能读出本批所需 QP，已清空素材并停止", 0)
        end
        if opts.max_qp > 0 and state.committed_qp + cost > opts.max_qp then
            clear_selected_page_materials()
            return finish(state, state.batches > 0, "stopped", "qp_budget")
        end
        if state.batches >= opts.max_batches then
            clear_selected_page_materials()
            return finish(state, state.batches > 0, "stopped", "batch_limit")
        end
        base = submit_auto_batch_and_verify(opts, state, cur, prev_remain, cost)
    end
end

-- ---------------------------------------------------------------------------
-- qp_efficient 模式（1★ 经验包 → 喂给锁定丸子）
-- ---------------------------------------------------------------------------

local function packet_header_filter(lv)
    return lv ~= nil and (lv.max == 20 or lv.max == 30 or lv.max == 40 or lv.max == 50)
end

--- 在已选目标丸子页尝试把库存中的 1★ 经验包转移到丸子（最多 20 张）。
local function try_transfer_packets(target, opts, state)
    open_material_list()
    apply_rarity_filter(1)
    if not ensure_list_icons() then error("转移经验包：素材列表未能切最密档", 0) end
    scroll_craft_list_top()
    clear_material_list_selection()
    local picks = {}
    scan_list(packet_header_filter, function(c)
        if c.obs.rarity ~= 1 or c.obs.equip_id == "" then return false end
        if not ce.is_exp_packet_material(obs_as_card(c.obs)) then return false end
        -- 同名经验包是喂给同名锁定丸子的主要来源（底卡不在素材列表内），只排除与目标完全同一张卡。
        if same_card(c.obs, target) then return false end
        picks[#picks + 1] = c
        return #picks >= 20
    end)
    if #picks == 0 then
        close_material_list()
        return { status = "empty" }
    end
    local pick_desc = {}
    for _, p in ipairs(picks) do
        pick_desc[#pick_desc + 1] = string.format(
            "%s Lv.%d/%d r%dc%d", p.obs.name, p.obs.current, p.obs.max_level, p.row, p.col)
    end
    host.log("info", "craft_essence: 素材列表找到 " .. tostring(#picks)
        .. " 张可转移经验包: " .. table.concat(pick_desc, ", "))
    select_material_cells(picks, 0)
    click_material_decide(true)
    local cost = read_qp_cost(false)
    if cost == nil then
        clear_selected_page_materials()
        error("转移经验包：未能读出所需 QP，已清空素材", 0)
    end
    if opts.max_qp > 0 and state.committed_qp + cost > opts.max_qp then
        clear_selected_page_materials()
        return { status = "stop", reason = "qp_budget" }
    end
    if state.batches >= opts.max_batches then
        clear_selected_page_materials()
        return { status = "stop", reason = "batch_limit" }
    end
    local prev_remain = read_remain_exp()
    if target.current < target.max_level and (prev_remain == nil or prev_remain <= 0) then
        clear_selected_page_materials()
        error("转移经验包：未能读出底卡升级剩余经验", 0)
    end
    local sub = submit_enhancement(cost, opts, true)
    if sub.state == "qp_insufficient" then return { status = "stop", reason = "qp_insufficient" } end
    if sub.state == "no_material" then return { status = "stop", reason = "materials_exhausted" } end
    if sub.state ~= "returned" then
        error("转移经验包被阻止: " .. tostring(sub.reason or sub.state), 0)
    end
    if not refresh_ok() or not is_craft_selected_page() then
        error("转移经验包后不在强化页", 0)
    end
    local after = preview_current_base()
    if not same_identity(after, target) then error("转移经验包后底卡身份变化", 0) end
    if not after.locked then error("转移经验包后底卡未锁定", 0) end
    local after_remain = read_remain_exp()
    local grew = after.current > target.current
        or after.max_level > target.max_level
        or (prev_remain ~= nil and after_remain ~= nil and after_remain > 0 and after_remain < prev_remain)
    if not grew then error("已提交经验包转移但未确认等级/剩余经验增长", 0) end
    state.batches = state.batches + 1
    state.committed_qp = state.committed_qp + cost
    state.freed_estimate = state.freed_estimate + #picks
    return { status = "submitted", after = after }
end

--- 制作一个 1★ 经验包。
local function make_exp_packet(opts, state)
    -- 此时应处于已选目标丸子页（transfer 发现无经验包后已关闭素材页）
    refresh_ok()
    if not is_craft_selected_page() then error("制作经验包前不在已选底卡强化页", 0) end
    open_base_list()
    apply_rarity_filter(1)
    if not ensure_list_icons() then error("制作经验包：底卡列表未能切最密档", 0) end
    scroll_craft_list_top()
    local groups = collect_raw_groups(1)
    sort_raw_groups(groups)
    local chosen = nil
    for _, g in ipairs(groups) do
        if #g.cells >= 2 and g.cells[1].obs.equip_id ~= "" then
            chosen = g
            break
        end
    end
    if not chosen then return "empty" end
    host.log("info", string.format(
        "craft_essence: 制作经验包底卡组 %s（%d 张）", chosen.key, #chosen.cells))
    local first = chosen.cells[1]
    goto_list_page(first.page)
    local base_cell = find_raw_cell_on_page(1, chosen.key)
    if not base_cell then error("制作经验包：回页后未重新定位同名原始卡", 0) end
    local base = select_list_cell(base_cell)
    if not is_usable_raw_obs(base, 1) then error("制作经验包：底卡不是未锁原始 1★", 0) end

    open_material_list()
    apply_rarity_filter(1)
    if not ensure_list_icons() then error("制作经验包：素材列表未能切最密档", 0) end
    scroll_craft_list_top()
    clear_material_list_selection()
    local pick = nil
    scan_list(raw_header_filter(1), function(c)
        if not is_usable_raw_obs(c.obs, 1) then return false end
        local k = c.obs.equip_id ~= "" and c.obs.equip_id or c.obs.name
        if k ~= chosen.key then return false end
        pick = c
        return true
    end)
    if not pick then
        close_material_list()
        return "empty"
    end
    local base_card = obs_as_card(base)
    if not ce.material_allowed(obs_as_card(pick.obs), base_card, false, false) then
        clear_material_list_selection()
        error("制作经验包：同名副本未通过材料白名单", 0)
    end
    select_material_cells({ pick }, 0)
    click_material_decide(false)
    local cost1 = read_qp_cost(false)
    if cost1 == nil then
        clear_selected_page_materials()
        error("制作经验包：未能读出突破批所需 QP", 0)
    end
    if opts.max_qp > 0 and state.committed_qp + cost1 > opts.max_qp then
        clear_selected_page_materials()
        return "qp_budget"
    end
    if state.batches >= opts.max_batches then
        clear_selected_page_materials()
        return "batch_limit"
    end
    local sub1 = submit_enhancement(cost1, opts)
    if sub1.state == "qp_insufficient" then return "qp_insufficient" end
    if sub1.state == "no_material" then return "materials_exhausted" end
    if sub1.state ~= "returned" then
        error("经验包同名突破被阻止: " .. tostring(sub1.reason or sub1.state), 0)
    end
    if not refresh_ok() or not is_craft_selected_page() then
        error("经验包同名突破后不在强化页", 0)
    end
    state.batches = state.batches + 1
    state.committed_qp = state.committed_qp + cost1
    state.freed_estimate = state.freed_estimate + 1
    local packet = preview_current_base()
    if not same_identity(packet, base) then error("经验包同名突破后底卡身份变化", 0) end
    if packet.max_level ~= 20 or packet.limit_break ~= 1 then
        error(string.format(
            "经验包同名突破后上限异常: %d/%d", packet.current, packet.max_level), 0)
    end
    host.log("info", string.format(
        "craft_essence: 经验包底卡突破成功 %s Lv.%d/%d", packet.name, packet.current, packet.max_level))
    -- 自动配置喂料：优先仅 2★+未强化，无匹配再仅 1★+未强化（均只允许通常+未强化）
    if state.batches >= opts.max_batches then return "made" end
    if not clear_selected_page_materials() then error("经验包自动强化前清空素材失败", 0) end
    local prev_remain = read_remain_exp()
    local fill = run_recommend_auto_fill(PROFILE_TWO)
    if fill == "empty" then
        fill = run_recommend_auto_fill(PROFILE_ONE)
        if fill == "empty" then
            host.log("info", "craft_essence: 经验包无可用 1/2★ 未强化素材，保留上限 20 底卡作为经验包")
            return "made"
        end
    end
    local cost2 = read_qp_cost(false)
    if cost2 == nil then
        clear_selected_page_materials()
        error("经验包自动强化：未能读出所需 QP，已清空素材", 0)
    end
    if opts.max_qp > 0 and state.committed_qp + cost2 > opts.max_qp then
        clear_selected_page_materials()
        return "qp_budget"
    end
    if state.batches >= opts.max_batches then
        clear_selected_page_materials()
        return "batch_limit"
    end
    local sub2 = submit_enhancement(cost2, opts)
    if sub2.state == "qp_insufficient" then return "qp_insufficient" end
    if sub2.state == "no_material" then return "materials_exhausted" end
    if sub2.state ~= "returned" then
        error("经验包自动强化被阻止: " .. tostring(sub2.reason or sub2.state), 0)
    end
    if not refresh_ok() or not is_craft_selected_page() then
        error("经验包自动强化后不在强化页", 0)
    end
    local after = preview_current_base()
    if not same_identity(after, packet) then error("经验包自动强化后身份变化", 0) end
    if after.max_level ~= 20 and after.max_level ~= 30 and after.max_level ~= 40 and after.max_level ~= 50 then
        error(string.format(
            "经验包自动强化后上限非法: %d/%d", after.current, after.max_level), 0)
    end
    local after_remain = read_remain_exp()
    local grew = after.current > packet.current
        or after.max_level > packet.max_level
        or (prev_remain ~= nil and after_remain ~= nil and after_remain > 0 and after_remain < prev_remain)
    if not grew then error("经验包自动强化后未确认等级/经验增长", 0) end
    state.batches = state.batches + 1
    state.committed_qp = state.committed_qp + cost2
    state.freed_estimate = state.freed_estimate + 19
    packet = after
    host.log("info", string.format(
        "craft_essence: 经验包完成 %s Lv.%d/%d", packet.name, packet.current, packet.max_level))
    return "made"
end

local function run_qp_efficient(opts, state)
    ensure_at_craft_root()
    local max_bombs = opts.max_completed_bombs or 8
    if max_bombs < 1 then max_bombs = 1 end
    local cur = acquire_target_base(opts, state, 1)
    if not cur then return finish(state, false, "stopped", "no_target_or_base") end
    local loops = 0
    local max_loops = math.max(16, opts.max_batches * 6 + 16)
    while true do
        check()
        if loops > max_loops then error("qp_efficient 循环超出安全上限", 0) end
        loops = loops + 1
        if state.batches >= opts.max_batches then
            return finish(state, state.batches > 0, "stopped", "batch_limit")
        end
        if cur.current >= opts.target_level
            or ce.is_completed_bomb_by_max(cur.rarity, cur.current, cur.max_level) then
            host.log("info", string.format(
                "craft_essence: 丸子完成 %s Lv.%d/%d（已完成 %d）",
                cur.name, cur.current, cur.max_level, state.completed_bombs + 1))
            state.completed_bombs = state.completed_bombs + 1
            if state.completed_bombs >= max_bombs then return finish(state, true, "completed") end
            cur = acquire_target_base(opts, state, 1)
            if not cur then return finish(state, true, "completed", "no_more_targets") end
            goto qp_continue
        end
        -- 1) 尝试转移库存经验包
        local tr = try_transfer_packets(cur, opts, state)
        if tr.status == "stop" then
            return finish(state, state.batches > 0, "stopped", tr.reason)
        end
        if tr.status == "submitted" then
            cur = tr.after
            goto qp_continue
        end
        -- 2) 无经验包 → 制作一个经验包
        if state.batches >= opts.max_batches then
            return finish(state, state.batches > 0, "stopped", "batch_limit")
        end
        local mk = make_exp_packet(opts, state)
        if mk == "made" then
            -- 制作经验包后当前已选底卡是经验包；重新定位锁定丸子目标
            cur = acquire_target_base(opts, state, 1)
            if not cur then
                return finish(state, state.completed_bombs > 0 or state.batches > 0, "stopped", "no_target")
            end
            goto qp_continue
        end
        if mk == "qp_budget" or mk == "batch_limit" or mk == "qp_insufficient" or mk == "materials_exhausted" then
            return finish(state, state.batches > 0, "stopped", mk)
        end
        if mk == "empty" then
            return finish(state, state.batches > 0, "stopped", "materials_exhausted")
        end
        do
            return finish(state, state.batches > 0, "stopped", mk)
        end
        ::qp_continue::
    end
end

-- ---------------------------------------------------------------------------
-- 入口
-- ---------------------------------------------------------------------------

local function safe_return_main()
    local ok = pcall(function()
        if not refresh_ok() then return end
        if filter_panel_open() then dismiss_stray_filter_panel() end
        if is_any_craft_page() or is_base_or_material_list() then
            -- 若在列表/素材页，先清掉预选并返回；失败不阻断 finally
            if is_material_list_page() then
                pcall(function()
                    local n = read_material_count()
                    if n ~= nil and n > 0 then clear_material_list_selection() end
                end)
            end
            if is_base_or_material_list() then
                pcall(restore_default_filter_impl)
            end
        end
        screen.return_to_main({
            max_steps = 10,
            step_sleep_ms = 900,
            refresh = function() return refresh_ok() end,
        })
    end)
    return ok
end

--- 独立入口（flow:craft_essence 与日常清理共用）。
--- dry_run=true：仅做模板预检，不导航不点击。
function M.run_craft_essence(opts)
    opts = opts or {}
    local state = {
        batches = 0,
        committed_qp = 0,
        freed_estimate = 0,
        completed_bombs = 0,
        manual_selections = 0,
    }
    host.log("info", string.format(
        "craft_essence: mode=%s ball_star=%s target=%s max_batches=%s max_qp=%s build_base=%s eat3=%s eat4=%s dry_run=%s",
        tostring(opts.mode), tostring(opts.ball_star), tostring(opts.target_level),
        tostring(opts.max_batches), tostring(opts.max_qp), tostring(opts.build_base == true),
        tostring(opts.eat3 == true), tostring(opts.eat4 == true), tostring(opts.dry_run == true)))
    local missing = preflight_templates()
    if #missing > 0 then
        local preview = {}
        for i = 1, math.min(8, #missing) do preview[i] = missing[i] end
        local joined = table.concat(preview, ",")
        host.log("warn", "craft_essence: 模板预检失败（fail-closed，不点击）：" .. table.concat(preview, ", "))
        return finish(state, false, "pending_templates", "missing_templates: " .. joined)
    end
    if opts.dry_run or opts.probe_only then
        host.log("info", "craft_essence: dry_run 模板预检通过（未导航、未点击、未消耗）")
        return finish(state, true, "dry_run")
    end
    local result
    local ok, res = pcall(function()
        -- 安全硬约束：qp_efficient 仅支持 1★；3★/4★ 日常入口外部恒传 false
        local effective = opts
        if opts.mode == "qp_efficient" then
            effective = {}
            for k, v in pairs(opts) do effective[k] = v end
            effective.ball_star = 1
        end
        if effective.mode == "qp_efficient" then
            return run_qp_efficient(effective, state)
        end
        return run_fast(effective, state)
    end)
    if ok then
        result = res
    else
        local msg = type(res) == "string" and res or tostring(res)
        if msg == "cancelled" then
            result = finish(state, false, "stopped", "cancelled")
        elseif msg == "_qp_insufficient" then
            result = finish(state, state.batches > 0, "stopped", "qp_insufficient")
        elseif msg == "_no_material" then
            result = finish(state, state.batches > 0, "stopped", "materials_exhausted")
        elseif msg == "_batch_limit_precheck" then
            result = finish(state, state.batches > 0, "stopped", "batch_limit")
        else
            host.log("error", "craft_essence 失败: " .. short_text(msg, 300))
            result = finish(state, false, "failed", msg)
        end
    end
    safe_return_main()
    host.log("info", string.format(
        "craft_essence 结束 outcome=%s ok=%s reason=%s batches=%s bombs=%s qp=%s freed_est=%s",
        tostring(result.outcome), tostring(result.ok), tostring(result.reason or "-"),
        tostring(result.batches), tostring(result.completed_bombs),
        tostring(result.committed_qp), tostring(result.freed_estimate)))
    return result
end

-- ---------------------------------------------------------------------------
-- 日常清理守卫
-- ---------------------------------------------------------------------------

--- 日常礼装背包守卫：探针读礼装栏位，空闲 ≤ trigger 时用 fast 模式清理到 target 空闲。
--- 仅在确实触发时进入强化页；未触发/探针失败直接返回（不阻断日常）。
function M.run_space_relief_if_needed(cfg)
    cfg = cfg or {}
    local trigger_free_slots = cfg.trigger_free_slots or 0
    local target_free_slots = cfg.target_free_slots or 0
    local max_batches = cfg.max_batches or 0
    local max_qp = cfg.max_qp or 0
    local before = equip_capacity.probe_equip_capacity()
    if not before then
        return {
            attempted = false,
            ok = false,
            reason = "capacity_probe_failed",
            batches = 0,
            committed_qp = 0,
        }
    end
    if before.free > trigger_free_slots then
        host.log("info", string.format(
            "daily_craft: 礼装空闲 %s > 触发阈值 %s，无需搓丸子",
            tostring(before.free), tostring(trigger_free_slots)))
        return {
            attempted = false,
            ok = true,
            reason = "free_slots_above_trigger",
            before = before,
            batches = 0,
            committed_qp = 0,
        }
    end
    local batches = ce.compute_relief_batches(before.free, target_free_slots, max_batches)
    if batches <= 0 then
        return {
            attempted = false,
            ok = true,
            reason = "target_already_met",
            before = before,
            batches = 0,
            committed_qp = 0,
        }
    end
    host.log("info", string.format(
        "daily_craft: 礼装空闲 %s/%s ≤ %s，触发搓丸子清理 → 目标空闲 %s，计划 %s 批，QP 预算 %s",
        tostring(before.free), tostring(before.cap), tostring(trigger_free_slots),
        tostring(target_free_slots), tostring(batches), tostring(max_qp)))
    local opts = {
        mode = "fast",
        ball_star = 1,
        target_level = 50,
        max_rounds = batches,
        max_batches = batches,
        max_qp = max_qp,
        build_base = true,
        eat3 = false,
        eat4 = false,
        dry_run = false,
        probe_only = false,
        max_completed_bombs = 99,
    }
    local craft = M.run_craft_essence(opts)
    local after = equip_capacity.probe_equip_capacity()
    if after then
        host.log("info", string.format(
            "daily_craft: 清理后礼装栏位 %s/%s（空闲 %s，实际释放 %s 格）",
            tostring(after.used), tostring(after.cap), tostring(after.free),
            tostring(after.free - before.free)))
    else
        host.log("warn", "daily_craft: 清理后容量复测失败")
    end
    return {
        attempted = true,
        ok = craft.ok,
        reason = craft.reason or craft.outcome,
        before = before,
        after = after,
        batches = craft.batches,
        committed_qp = craft.committed_qp,
        craft = craft,
    }
end

return M
