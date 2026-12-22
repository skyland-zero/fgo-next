-- 0 AP 自由本多章连清（Lua 版，对应原 flows/free_clear/flow.ts）。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local free_clear = require("shared.free_clear")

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

    local opts = free_clear.parse_free_clear_options(STATE.options or {})
    local call_ok, res = pcall(free_clear.run_free_clear, opts)
    if not call_ok then
        if Svc.cancelled() ~= 0 then return result.CANCELLED end
        host.log("error", "flow:free_clear 异常: " .. tostring(res))
        STATE.ok = false
        return result.FAILED
    end
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if type(res) ~= "table" then
        host.log("error", "flow:free_clear 失败: run_free_clear 返回非法结果")
        STATE.ok = false
        return result.FAILED
    end
    STATE.outcome = res.outcome
    if not res.ok then
        local msg = "flow:free_clear 未完成（" .. tostring(res.outcome) .. "）"
        if res.reason then msg = msg .. ": " .. tostring(res.reason) end
        host.log("error", msg)
        STATE.ok = false
        return result.FAILED
    end
    host.log(
        "info",
        string.format(
            "flow:free_clear 结束: outcome=%s battles=%s skipped=%s",
            tostring(res.outcome),
            tostring(res.battles_done or 0),
            tostring(res.skipped or 0)
        )
    )
    if Svc.cancelled() ~= 0 or res.outcome == "cancelled" then return result.CANCELLED end
    STATE.ok = true
    return result.DONE
end

return M
