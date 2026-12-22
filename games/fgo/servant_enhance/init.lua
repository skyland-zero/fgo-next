-- 强化从者（Lua 版，对应原 flows/servant_enhance/flow.ts）：入口协议 { start(cfg), step() -> result_code }。
-- 选项解析后交任务内 flow.lua 执行导航/选人/素材/再临/强化循环/芙芙阶段/补给；
-- 所有点击走同帧识别证据 token（Act.tap_detected / host.tap_roi），缺证据 fail-closed。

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
        host.log("warn", "强化从者流程已取消")
        STATE.outcome = "cancelled"
        STATE.ok = false
        return result.CANCELLED
    end
    if not ok then
        local msg
        if type(outcome) == "table" and outcome.msg ~= nil then
            msg = tostring(outcome.msg)
        else
            msg = tostring(outcome)
        end
        if string.find(msg, "flow cancelled", 1, true) ~= nil then
            host.log("warn", "强化从者流程已取消")
            STATE.outcome = "cancelled"
            STATE.ok = false
            return result.CANCELLED
        end
        if not (type(outcome) == "table" and outcome.flow_fail) then
            host.log("error", "强化从者任务异常: " .. msg)
        end
        STATE.outcome = "failed"
        STATE.ok = false
        return result.FAILED
    end

    STATE.outcome = outcome
    if outcome == "cancelled" then
        STATE.ok = false
        return result.CANCELLED
    end
    if outcome == "failed" then
        host.log("error", "强化从者任务未完成")
        STATE.ok = false
        return result.FAILED
    end
    STATE.ok = true
    return result.DONE
end

return M
