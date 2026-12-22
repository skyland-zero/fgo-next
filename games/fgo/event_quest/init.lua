-- 通用活动流程（Lua 骨架，对应原 flows/event_quest/flow.ts）。
-- 活动入口/任务/选关适配待按当期活动实机校准；骨架只做只读预检，fail-closed 不点击。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local event_quest = require("shared.event_quest")

local M = {}

local function parse_cfg(cfg)
    local opts = {}
    if type(cfg) == "string" and #cfg > 0 then
        local v = json.decode(cfg)
        if type(v) == "table" then opts = v end
    elseif type(cfg) == "table" then
        opts = cfg
    end
    return opts
end

local function format_reason(reason)
    if reason == nil or reason == "" then return "" end
    return ": " .. tostring(reason)
end

function M.start(cfg)
    STATE.options = parse_cfg(cfg)
    STATE.ran = false
    STATE.ok = false
    STATE.outcome = nil
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.ran then
        if STATE.ok then return result.DONE end
        return result.FAILED
    end
    STATE.ran = true

    local pok, opts_or_err = pcall(event_quest.parse_options, STATE.options or {})
    if not pok then
        if Svc.cancelled() ~= 0 then return result.CANCELLED end
        host.log("error", "flow:event_quest 选项解析异常: " .. tostring(opts_or_err))
        STATE.ok = false
        return result.FAILED
    end
    local rok, res_or_err = pcall(event_quest.run_event_quest, opts_or_err)
    if not rok then
        if Svc.cancelled() ~= 0 then return result.CANCELLED end
        host.log("error", "flow:event_quest 异常终止: " .. tostring(res_or_err))
        STATE.ok = false
        return result.FAILED
    end
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    local res = res_or_err
    if type(res) ~= "table" then
        host.log("error", "flow:event_quest 返回非法结果")
        STATE.ok = false
        return result.FAILED
    end
    STATE.outcome = res.outcome
    if not res.ok then
        host.log("error", "flow:event_quest 未完成（" .. tostring(res.outcome) .. "）"
            .. format_reason(res.reason))
        STATE.ok = false
        return result.FAILED
    end
    host.log("info", "flow:event_quest 完成 outcome=" .. tostring(res.outcome)
        .. " battles=" .. tostring(res.battles_done))
    STATE.ok = true
    return result.DONE
end

return M
