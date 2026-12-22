-- 登录流程（task-local，平移 flows/_shared/login.ts；供 daily_routine 调度器调用）。
-- 启动进程后轮询主界面/公告/指引/开始/点击屏幕/断网；点击全部来自模板命中 token。

local host = require("shared.host")

local MENU_ROI = { x = 1104, y = 613, w = 163, h = 63 }
local START_ROI = { x = 291, y = 568, w = 684, h = 152 }
local TAP_HINT_ROI = { x = 450, y = 600, w = 380, h = 110 }
local NOTICE_TITLE_ROI = { x = 500, y = 0, w = 280, h = 80 }
local NOTICE_CLOSE_ROI = { x = 1190, y = 0, w = 90, h = 80 }
local GUIDE_CLOSE_ROI = { x = 1180, y = 0, w = 100, h = 90 }
local NETWORK_ROI = { x = 703, y = 529, w = 271, h = 68 }

local TH = {
    menu = 0.05,
    start = 0.02,
    tap_hint = 0.04,
    notice = 0.04,
    notice_close = 0.05,
    guide_close = 0.05,
    network = 0.05,
}

local M = {}

local function js_trim(s)
    s = string.gsub(s, "^%s*(.-)%s*$", "%1")
    local ws = "\227\128\128"
    while string.sub(s, 1, 3) == ws do s = string.sub(s, 4) end
    while #s >= 3 and string.sub(s, #s - 2) == ws do s = string.sub(s, 1, #s - 3) end
    return s
end

local function match(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "login: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function tap_match(name, th, roi)
    local hit = match(name, th, roi)
    if not hit then return false end
    if hit.tok == nil then
        host.log("warn", "login: 点击缺少识别证据 token (" .. tostring(name) .. ")")
        return false
    end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "login: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    host.log("info", "login: 已点击 " .. tostring(name))
    return true
end

function M.run_login(opts)
    opts = opts or {}
    local pkg = ""
    if type(opts.pkg) == "string" then pkg = js_trim(opts.pkg) end
    if pkg == "" then pkg = "com.bilibili.fatego" end
    local timeout_ms = tonumber(opts.timeout_ms) or 150000
    if timeout_ms <= 0 then timeout_ms = 150000 end

    local launched, lerr = host.launch_app(pkg)
    if launched then
        host.log("info", "login: 已请求启动 " .. pkg .. "，等待主界面")
    else
        host.log("warn", "login: 启动游戏不可用（" .. tostring(lerr) .. "），按已打开游戏继续等待主界面")
    end

    local deadline = Svc.now_ms() + timeout_ms
    while Svc.cancelled() == 0 do
        if Svc.now_ms() > deadline then
            host.log("error", "login: 登录超时（" .. tostring(timeout_ms) .. "ms）")
            return false
        end
        host.refresh()
        if match("menu", TH.menu, MENU_ROI) ~= nil then
            host.log("info", "login: 已登录到主界面")
            return true
        end
        if match("login/notice", TH.notice, NOTICE_TITLE_ROI) ~= nil then
            if tap_match("login/notice_close", TH.notice_close, NOTICE_CLOSE_ROI) then
                Svc.sleep(1500)
                goto login_continue
            end
        end
        if tap_match("login/guide_close", TH.guide_close, GUIDE_CLOSE_ROI) then
            Svc.sleep(1500)
            goto login_continue
        end
        if tap_match("login/start", TH.start, START_ROI) then
            Svc.sleep(2000)
            goto login_continue
        end
        if tap_match("login/tap_hint", TH.tap_hint, TAP_HINT_ROI) then
            Svc.sleep(1500)
            goto login_continue
        end
        if tap_match("networkerror", TH.network, NETWORK_ROI) then
            Svc.sleep(1200)
            goto login_continue
        end
        Svc.sleep(800)
        ::login_continue::
    end
    return false
end

return M
