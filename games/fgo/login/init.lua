-- 登录任务（Lua 版，对应原 flows/_shared/login.ts）：启动游戏并轮询直至主界面。
-- 每个 step 只刷新一帧并执行至多一次点击；点击全部来自模板命中证据（Act.tap_detected）。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")

local ROIS = {
    menu = { x = 1104, y = 613, w = 163, h = 63 },
    start = { x = 291, y = 568, w = 684, h = 152 },
    tap_hint = { x = 450, y = 600, w = 380, h = 110 },
    notice = { x = 500, y = 0, w = 280, h = 80 },
    notice_close = { x = 1190, y = 0, w = 90, h = 80 },
    guide_close = { x = 1180, y = 0, w = 100, h = 90 },
    network = { x = 703, y = 529, w = 271, h = 68 },
}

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

local function parse_options(cfg)
    local opts = {}
    if type(cfg) == "string" and #cfg > 0 then
        local v = json.decode(cfg)
        if type(v) == "table" then opts = v end
    elseif type(cfg) == "table" then
        opts = cfg
    end
    return opts
end

local function tap_match(name, threshold, roi)
    local hit, err = host.match_tap(name, threshold, roi)
    if err then
        host.log("warn", "login: match " .. name .. " 失败: " .. tostring(err))
        return false
    end
    if not hit then return false end
    host.log("info", "login: 已点击 " .. name)
    return true
end

function M.start(cfg)
    local opts = parse_options(cfg)
    local pkg = type(opts.pkg) == "string" and opts.pkg:match("^%s*(.-)%s*$") or ""
    if #pkg == 0 then pkg = "com.bilibili.fatego" end
    local timeout_ms = tonumber(opts.timeout_ms) or 150000
    if timeout_ms <= 0 then timeout_ms = 150000 end

    STATE.pkg = pkg
    STATE.timeout_ms = timeout_ms
    STATE.deadline = Svc.now_ms() + timeout_ms
    STATE.done = false

    local ok, err = host.launch_app(pkg)
    if ok then
        host.log("info", "login: 已请求启动 " .. pkg .. "，等待主界面")
    else
        host.log("warn", "login: 启动游戏不可用（" .. tostring(err) .. "），按已打开游戏继续等待主界面")
    end
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.done then return result.DONE end
    if Svc.now_ms() > STATE.deadline then
        host.log("error", "login: 登录超时（" .. tostring(STATE.timeout_ms) .. "ms）")
        return result.FAILED
    end
    local ok, err = host.refresh()
    if not ok then
        host.log("debug", "login: refresh 失败: " .. tostring(err))
        Svc.sleep(800)
        return result.RUNNING
    end
    if host.match("menu", TH.menu, ROIS.menu) then
        host.log("info", "login: 已登录到主界面")
        STATE.done = true
        return result.DONE
    end
    if host.match("login/notice", TH.notice, ROIS.notice) then
        if tap_match("login/notice_close", TH.notice_close, ROIS.notice_close) then
            Svc.sleep(1500)
            return result.RUNNING
        end
    end
    if tap_match("login/guide_close", TH.guide_close, ROIS.guide_close) then
        Svc.sleep(1500)
        return result.RUNNING
    end
    if tap_match("login/start", TH.start, ROIS.start) then
        Svc.sleep(2000)
        return result.RUNNING
    end
    if tap_match("login/tap_hint", TH.tap_hint, ROIS.tap_hint) then
        Svc.sleep(1500)
        return result.RUNNING
    end
    if tap_match("networkerror", TH.network, ROIS.network) then
        Svc.sleep(1200)
        return result.RUNNING
    end
    Svc.sleep(800)
    return result.RUNNING
end

return M
