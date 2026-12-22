-- 从者强化选择页右侧「所持栏位」矩阵直读（exp/atk/hp 三页签 8×5）与左上「持有从者 X/Y」。
-- 平移 flows/_shared/stock_sidebar.ts：全程模板命中驱动导航与页签确认，矩阵数值由只读能力
-- fgo.stock-sidebar-read 提供（暗态 0 零 OCR，白字黑描边格隔离放大后 OCR，任一格无法解析 fail-closed）。

local host = require("shared.host")
local json = require("shared.json")
local screen = require("shared.screen")

local M = {}

local R = {
    main_menu = { x = 1104, y = 613, w = 163, h = 63 },
    enhance_icon = { x = 300, y = 500, w = 400, h = 220 },
    servant_up_bar = { x = 620, y = 80, w = 620, h = 620 },
    interface_mark = { x = 77, y = 293, w = 240, h = 216 },
    stock_header = { x = 1020, y = 170, w = 200, h = 50 },
    stock_tabs = { x = 1030, y = 200, w = 250, h = 65 },
    held_servant_count = { x = 200, y = 98, w = 230, h = 54 },
    close_btn = { x = 0, y = 0, w = 230, h = 100 },
}

local TH = {
    menu = 0.05,
    enhance_icon = 0.14,
    bar = 0.08,
    interface_mark = 0.14,
    header = 0.05,
    tab_active = 0.015,
    tab_inactive = 0.03,
    close = 0.06,
}

M.ROI = R
M.TH = TH

local function refresh_ok()
    local ok = host.refresh()
    return ok == true
end

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "stock_sidebar: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil, err
    end
    if hit and hit.found then return hit, nil end
    return nil, nil
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then return false end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "stock_sidebar: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

function M.stock_sidebar_visible()
    return match_hit("stock/header", TH.header, R.stock_header) ~= nil
end

function M.parse_fraction_pair(text)
    local s = tostring(text or "")
    s = s:gsub(",", ""):gsub("%s", ""):gsub("\227\128\128", "")
    local a, b = s:match("(%d+)/(%d+)")
    if not a then return nil end
    local count = tonumber(a)
    local cap = tonumber(b)
    if count == nil or cap == nil then return nil end
    if count ~= count or cap ~= cap then return nil end
    if count == math.huge or count == -math.huge or cap == math.huge or cap == -math.huge then return nil end
    if cap <= 0 or count < 0 or count > cap + 500 then return nil end
    return { count = count, cap = cap }
end

function M.read_held_servants_header()
    for _ = 1, 3 do
        local text, err = host.ocr_text(R.held_servant_count)
        if not err and text ~= nil then
            local parsed = M.parse_fraction_pair(text)
            if parsed then return parsed end
        end
        Svc.sleep(200)
        if not refresh_ok() then return nil end
    end
    return nil
end

--- 导航至「从者强化 → 从者选择页」并确认右侧「所持栏位」标题锚点可见。
function M.enter_enhance_servant_select()
    if not refresh_ok() then return false end
    if M.stock_sidebar_visible() then return true end

    local function try_direct()
        local mark = match_hit("enhance/interface_mark", TH.interface_mark, R.interface_mark)
        if mark then
            if not tap_hit(mark) then return false end
            for _ = 1, 15 do
                Svc.sleep(250)
                if not refresh_ok() then return false end
                if M.stock_sidebar_visible() then return true end
            end
        end
        return false
    end
    if try_direct() then return true end

    if not screen.is_main_interface() then
        if not screen.return_to_main({ max_steps = 6, step_sleep_ms = 900, refresh = refresh_ok }) then
            host.log("warn", "[所持栏位] 未能回到主界面")
            return false
        end
    end
    local enhance_icon = nil
    for _ = 1, 3 do
        if enhance_icon then break end
        local menu_hit = match_hit("menu", TH.menu, R.main_menu)
        if not menu_hit then menu_hit = match_hit("menu_cn", TH.menu, R.main_menu) end
        if not menu_hit then
            Svc.sleep(450)
            if not refresh_ok() then return false end
        else
            if not tap_hit(menu_hit) then return false end
            for _ = 1, 8 do
                Svc.sleep(250)
                if not refresh_ok() then return false end
                enhance_icon = match_hit("enhance/menu_enhance_icon", TH.enhance_icon, R.enhance_icon)
                if enhance_icon then break end
            end
        end
    end
    if not enhance_icon then
        host.log("warn", "[所持栏位] 未找到「强化」菜单入口")
        return false
    end
    if not tap_hit(enhance_icon) then return false end
    local up_bar = nil
    for _ = 1, 12 do
        if up_bar then break end
        Svc.sleep(250)
        if not refresh_ok() then return false end
        up_bar = match_hit("enhance/servant_up_bar", TH.bar, R.servant_up_bar)
    end
    if not up_bar then
        host.log("warn", "[所持栏位] 未找到「从者强化」入口")
        return false
    end
    if not tap_hit(up_bar) then return false end
    for _ = 1, 14 do
        Svc.sleep(250)
        if not refresh_ok() then return false end
        if match_hit("enhance/interface_mark", TH.interface_mark, R.interface_mark) then
            return try_direct()
        end
    end
    host.log("warn", "[所持栏位] 未进入从者强化主界面")
    return false
end

local function ensure_tab_active(tab)
    local active_tpl = "stock/tab_" .. tab .. "_active"
    local inactive_tpl = "stock/tab_" .. tab .. "_inactive"
    for _ = 1, 3 do
        if not refresh_ok() then return false end
        if match_hit(active_tpl, TH.tab_active, R.stock_tabs) ~= nil then return true end
        local hit = match_hit(inactive_tpl, TH.tab_inactive, R.stock_tabs)
        if not hit then
            Svc.sleep(300)
        else
            if not tap_hit(hit) then return false end
            for _ = 1, 8 do
                Svc.sleep(200)
                if not refresh_ok() then return false end
                if match_hit(active_tpl, TH.tab_active, R.stock_tabs) ~= nil then return true end
            end
        end
    end
    return false
end

local function read_active_tab(tab)
    local last = nil
    for attempt = 1, 2 do
        if attempt > 1 then
            Svc.sleep(350)
            if not refresh_ok() then return last end
        end
        local raw, err = host.call_native("fgo.stock-sidebar-read", { reuse_frame = true })
        if err or raw == nil then
            host.log("warn", "[所持栏位] read(" .. tab .. ") 失败: " .. tostring(err))
        elseif type(raw) ~= "table" or raw == json.null then
            -- 非对象响应：按失败重试
        elseif raw.tab ~= tab or type(raw.rows) ~= "table" or raw.rows == json.null then
            -- 页签不匹配或 rows 异常：按失败重试
        else
            last = raw
            local unreadable = raw.unreadable
            local unreadable_ok = type(unreadable) == "table" and unreadable ~= json.null
            if raw.ok == true and unreadable_ok and #unreadable == 0 then
                return raw
            end
            if unreadable_ok then
                host.log("warn", "[所持栏位] 页签 " .. tab .. " 存在未读格(" .. tostring(#unreadable)
                    .. "): " .. json.encode(unreadable))
            else
                host.log("warn", "[所持栏位] 页签 " .. tab .. " 响应缺少未读格列表")
            end
        end
    end
    return last
end

--- 读取「从者强化 → 从者选择页」的真从者总数及三个「所持栏位」矩阵页签。
function M.read_enhance_stock()
    local function fail(reason)
        return {
            ok = false,
            reason = reason,
            held_servants_total = nil,
            held_servants_cap = nil,
            exp = nil,
            atk_fou = nil,
            hp_fou = nil,
        }
    end
    local function partial(okb, reason, header, results)
        local total, cap = nil, nil
        if header ~= nil then
            total = header.count
            cap = header.cap
        end
        return {
            ok = okb,
            reason = reason,
            held_servants_total = total,
            held_servants_cap = cap,
            exp = results.exp,
            atk_fou = results.atk,
            hp_fou = results.hp,
        }
    end
    if not refresh_ok() or not M.stock_sidebar_visible() then
        return fail("当前不在从者强化选择页（未见所持栏位锚点）")
    end
    local header = M.read_held_servants_header()
    if not header then
        host.log("warn", "[所持栏位] 左上「持有从者」总数 OCR 失败")
    end
    local results = {}
    for _, tab in ipairs({ "exp", "atk", "hp" }) do
        if Svc.cancelled() ~= 0 then return fail("已取消") end
        if not ensure_tab_active(tab) then
            return partial(false, "未能切换到所持栏位页签 " .. tab, header, results)
        end
        local read = read_active_tab(tab)
        results[tab] = read
        if not read or read.ok ~= true then
            return partial(false, "所持栏位页签 " .. tab .. " 读数不完整", header, results)
        end
        host.log("info", "[所持栏位] " .. tab .. "=" .. tostring(read.total)
            .. " (非零格=" .. tostring(read.nonzero_cells) .. ", OCR=" .. tostring(read.ocr_cells) .. ")")
    end
    if header ~= nil then
        return partial(true, "", header, results)
    end
    return partial(false, "持有从者总数 OCR 失败", header, results)
end

local function exit_enhance_body()
    for _ = 1, 9 do
        if Svc.cancelled() ~= 0 then return false end
        if not refresh_ok() then return false end
        if screen.is_main_interface() then return true end
        local close_hit = match_hit("stock/select_close", 0.01, R.close_btn)
        if close_hit then
            if not tap_hit(close_hit) then return false end
            Svc.sleep(800)
        else
            -- 关闭顶层页后切回终端主界面会有数秒黑屏/加载过渡；此时既无关闭也无返回模板，
            -- 不能立刻判失败。先原地轮询等待主界面出现，期间若又回到可关闭页则交由上层继续点。
            local saw_close = false
            for _ = 1, 20 do
                Svc.sleep(350)
                if Svc.cancelled() ~= 0 then return false end
                if refresh_ok() then
                    if screen.is_main_interface() then return true end
                    if match_hit("stock/select_close", 0.01, R.close_btn) then
                        saw_close = true
                        break
                    end
                end
            end
            if not saw_close then
                if screen.return_to_main({ max_steps = 4, step_sleep_ms = 800, refresh = refresh_ok }) then
                    return true
                end
                break
            end
        end
    end
    return refresh_ok() and screen.is_main_interface()
end

function M.exit_enhance_to_main()
    local ok, res = pcall(exit_enhance_body)
    if not ok then
        host.log("warn", "[所持栏位] 退出强化页异常: " .. tostring(res))
        return false
    end
    return res == true
end

return M
