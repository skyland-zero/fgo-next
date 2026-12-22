-- 基础界面判定、安全返回与断网检测（对应原 flows/_shared/screen.ts）。
-- 静态模板优先；点击全部来自命中 token（Act.tap_detected）。

local host = require("shared.host")

local M = {}

M.ROI = {
    main_menu = { x = 1104, y = 613, w = 163, h = 63 },
    back_btn = { x = 0, y = 0, w = 230, h = 100 },
    back_menu = { x = 0, y = 0, w = 260, h = 110 },
    network_error = { x = 703, y = 529, w = 271, h = 68 },
    network_ok_center = { x = 835, y = 557, w = 1, h = 1 },
}

M.TH = {
    menu = 0.05,
    back_exclude = 0.03,
    back = 0.04,
    back_menu = 0.03,
    manage_room = 0.10,
    network_error = 0.05,
}

local function match_tok(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "screen: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil, false end
    return hit, nil
end

local function tap_hit(hit)
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "screen: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

--- 严格主界面判定：右下角菜单命中，且左上无返回按钮。
function M.is_main_interface()
    local menu = match_tok("menu", M.TH.menu, M.ROI.main_menu)
    if not menu then
        menu = match_tok("menu_cn", M.TH.menu, M.ROI.main_menu)
    end
    if not menu then return false end
    if match_tok("后退按钮", M.TH.back_exclude, M.ROI.back_btn) then return false end
    if match_tok("enhance/back_menu_btn", M.TH.back_exclude, M.ROI.back_menu) then return false end
    return true
end

function M.find_back(opts)
    opts = opts or {}
    local roi = opts.roi or M.ROI.back_btn
    local th = opts.back_threshold or M.TH.back
    local h, err = match_tok("后退按钮", th, roi)
    if err then return nil, err end
    if h then return h end
    if opts.include_support_back then
        h, err = match_tok("support/back_text", 0.10, roi)
        if err then return nil, err end
        if h then return h end
    end
    if opts.include_manage_room then
        h, err = match_tok("popup/manage_room_text", M.TH.manage_room, roi)
        if err then return nil, err end
        if h then return h end
    end
    if opts.include_detail_close then
        h, err = match_tok("enhance/detail_close", 0.08, roi)
        if err then return nil, err end
        if h then return h end
    end
    h = match_tok("enhance/back_menu_btn", M.TH.back_menu, M.ROI.back_menu)
    return h
end

--- 逐级点击左上返回入口尝试回主界面；找不到入口或达上限 fail-closed 返回 false。
function M.return_to_main(opts)
    opts = opts or {}
    local max_steps = opts.max_steps or 4
    local step_sleep_ms = opts.step_sleep_ms or 1200
    local check_manage_room = opts.include_manage_room == true
    local do_refresh = opts.refresh or function()
        local ok = host.refresh()
        return ok
    end

    local function is_at_main()
        if not M.is_main_interface() then return false end
        if check_manage_room and match_tok("popup/manage_room_text", M.TH.manage_room, M.ROI.back_btn) then
            return false
        end
        return true
    end

    local function wait_main(ms)
        local deadline = Svc.now_ms() + ms
        while true do
            if Svc.cancelled() ~= 0 then return false end
            if not do_refresh() then return false end
            if is_at_main() then return true end
            if Svc.now_ms() >= deadline then return false end
            Svc.sleep(350)
        end
    end

    if not do_refresh() then return false end
    if is_at_main() then return true end
    for _ = 1, max_steps do
        if Svc.cancelled() ~= 0 then return false end
        local back = M.find_back({
            include_support_back = opts.include_support_back,
            include_manage_room = check_manage_room,
            include_detail_close = opts.include_detail_close,
            back_threshold = M.TH.back_exclude,
        })
        if not back then
            if wait_main(3000) then return true end
            if Svc.cancelled() ~= 0 then return false end
        else
            tap_hit(back)
            Svc.sleep(step_sleep_ms)
            if wait_main(6000) then return true end
        end
    end
    return is_at_main()
end

function M.is_network_error(opts)
    opts = opts or {}
    local name = opts.template or "networkerror"
    local th = opts.threshold or M.TH.network_error
    local roi = opts.roi or M.ROI.network_error
    return match_tok(name, th, roi) ~= nil
end

function M.handle_network_error(opts)
    opts = opts or {}
    if not M.is_network_error(opts) then return false end
    local roi = opts.ok_roi or M.ROI.network_ok_center
    local hit, err = host.match("networkerror", M.TH.network_error, roi)
    if not hit or not hit.found then
        -- 确认按钮无独立模板时按断网弹窗命中中心区域兜底：使用当前弹窗命中 token 点击。
        local popup = match_tok(opts.template or "networkerror", opts.threshold or M.TH.network_error, opts.roi or M.ROI.network_error)
        if popup then tap_hit(popup) end
    else
        tap_hit(hit)
    end
    Svc.sleep(opts.wait_ms or 2000)
    return true
end

return M
