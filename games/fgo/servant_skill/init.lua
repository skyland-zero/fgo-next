-- 从者技能/追加技能升级（Lua 版，对应原 flows/servant_skill/flow.ts）：入口协议 { start(cfg), step() -> result_code }。
-- 选项解析后交任务内 flow.lua 执行导航/选人/OCR 读级/强化循环；所有点击均绑定同帧识别证据。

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
    STATE.outcome = nil
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.ran then
        if STATE.outcome == "cancelled" then return result.CANCELLED end
        if STATE.outcome == "done" then return result.DONE end
        return result.FAILED
    end
    STATE.ran = true

    local ok, outcome = pcall(flow.run, STATE.options or {})
    if Svc.cancelled() ~= 0 then
        host.log("warn", "servant_skill: 任务已取消")
        STATE.outcome = "cancelled"
        return result.CANCELLED
    end
    if not ok then
        local msg = tostring(outcome)
        if type(outcome) == "table" and outcome.__servant_skill_fail == true then
            -- fail() 路径已记录 error 日志；按失败收口。
            STATE.outcome = "failed"
            return result.FAILED
        end
        if string.find(msg, "flow cancelled", 1, true) ~= nil then
            host.log("warn", "servant_skill: 任务已取消")
            STATE.outcome = "cancelled"
            return result.CANCELLED
        end
        host.log("error", "servant_skill: 任务异常: " .. msg)
        STATE.outcome = "failed"
        return result.FAILED
    end
    if outcome == "cancelled" then
        host.log("warn", "servant_skill: 任务已取消")
        STATE.outcome = "cancelled"
        return result.CANCELLED
    end
    if outcome == "done" then
        STATE.outcome = "done"
        return result.DONE
    end
    if outcome == "failed" then
        STATE.outcome = "failed"
        return result.FAILED
    end
    host.log("error", "servant_skill: 非法返回结果: " .. tostring(outcome))
    STATE.outcome = "failed"
    return result.FAILED
end

return M
