-- 强化任务（Lua 版，对应原 flows/rankup_quest/flow.ts）：入口协议 { start(cfg), step() -> result_code }。
-- 选项解析后交任务内 flow.lua 执行导航/扫描/选关/循环；点击均走同帧识别证据。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local flow = require("flow")

local M = {}

local function parse_options(cfg)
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
    STATE.options = parse_options(cfg)
    STATE.ran = false
    STATE.ok = false
    STATE.outcome = nil
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.ran then
        if STATE.outcome == "cancelled" then return result.CANCELLED end
        if STATE.ok then return result.DONE end
        return result.FAILED
    end
    STATE.ran = true

    local ok, outcome = pcall(flow.run, STATE.options or {})
    if Svc.cancelled() ~= 0 then
        host.log("warn", "强化任务流程已取消")
        STATE.outcome = "cancelled"
        STATE.ok = false
        return result.CANCELLED
    end
    if not ok then
        local msg = tostring(outcome)
        if string.find(msg, "flow cancelled", 1, true) ~= nil then
            host.log("warn", "强化任务流程已取消")
            STATE.outcome = "cancelled"
            STATE.ok = false
            return result.CANCELLED
        end
        host.log("error", "强化任务异常: " .. msg)
        STATE.outcome = "failed"
        STATE.ok = false
        return result.FAILED
    end

    STATE.outcome = outcome
    if outcome == "cancelled" then
        STATE.ok = false
        return result.CANCELLED
    end
    if outcome == "done" then
        STATE.ok = true
        return result.DONE
    end
    STATE.ok = false
    return result.FAILED
end

return M
