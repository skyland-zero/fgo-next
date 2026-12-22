-- 梦火续杯 / 羁绊轮换（Lua 版，对应原 flows/bond_cycle/flow.ts）。
-- 解析选项后交 shared/bond_cycle.lua；骨架阶段模板预检未通过即 fail-closed。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local bond_cycle = require("shared.bond_cycle")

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

    local opts = bond_cycle.parse_bond_cycle_options(STATE.options or {})
    local call_ok, res = pcall(bond_cycle.run_bond_cycle, opts)
    if not call_ok then
        if Svc.cancelled() ~= 0 then return result.CANCELLED end
        host.log("error", "flow:bond_cycle 异常: " .. tostring(res))
        STATE.ok = false
        return result.FAILED
    end
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if type(res) ~= "table" then
        host.log("error", "flow:bond_cycle 失败: run_bond_cycle 返回非法结果")
        STATE.ok = false
        return result.FAILED
    end
    STATE.outcome = res.outcome
    if not res.ok then
        local msg = "flow:bond_cycle 未完成（" .. tostring(res.outcome) .. "）"
        if res.reason then msg = msg .. ": " .. tostring(res.reason) end
        host.log("error", msg)
        STATE.ok = false
        return result.FAILED
    end
    host.log(
        "info",
        string.format(
            "flow:bond_cycle 结束: outcome=%s battles=%s actions=%s",
            tostring(res.outcome),
            tostring(res.battles_done or 0),
            tostring(res.actions_done or 0)
        )
    )
    if Svc.cancelled() ~= 0 or res.outcome == "cancelled" then return result.CANCELLED end
    STATE.ok = true
    return result.DONE
end

return M
