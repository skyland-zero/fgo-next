-- 概念礼装全面盘点（Lua 版，对应原 flows/equip_scan/flow.ts）。
-- 协议入口：{ start(cfg), step() -> result_code }；选项解析与主流程在 task-local flow.lua。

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

    local ok, success, reason = pcall(flow.run, STATE.options or {})
    if Svc.cancelled() ~= 0 then
        host.log("warn", "礼装盘点已取消")
        STATE.outcome = "cancelled"
        STATE.ok = false
        return result.CANCELLED
    end
    if not ok then
        local msg = tostring(success)
        if msg:find("flow cancelled", 1, true) ~= nil then
            host.log("warn", "礼装盘点已取消")
            STATE.outcome = "cancelled"
            STATE.ok = false
            return result.CANCELLED
        end
        host.log("error", "礼装盘点异常: " .. msg)
        STATE.outcome = "failed"
        STATE.ok = false
        return result.FAILED
    end
    if success == false then
        STATE.outcome = "failed"
        STATE.ok = false
        return result.FAILED
    end
    STATE.outcome = reason or "done"
    STATE.ok = true
    return result.DONE
end

return M
