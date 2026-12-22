-- 搓丸子 / 概念礼装强化（Lua 版，对应原 flows/craft_essence/flow.ts）。
-- 模板缺失/未校准/身份或费用不明一律 fail-closed；默认 dry_run=true（显式关闭才执行强化）。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local craft_essence = require("shared.craft_essence")
local craft_runner = require("shared.craft_essence_runner")

local M = {}

local function parse_cfg(cfg)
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

    local opts = craft_essence.parse_craft_essence_options(STATE.options or {})
    local call_ok, res = pcall(craft_runner.run_craft_essence, opts)
    if not call_ok then
        if Svc.cancelled() ~= 0 then return result.CANCELLED end
        host.log("error", "flow:craft_essence 异常: " .. tostring(res))
        STATE.ok = false
        return result.FAILED
    end
    if Svc.cancelled() ~= 0 then
        return result.CANCELLED
    end
    if type(res) ~= "table" then
        host.log("error", "flow:craft_essence 失败: run_craft_essence 返回非法结果")
        STATE.ok = false
        return result.FAILED
    end
    STATE.outcome = res.outcome
    if res.reason == "cancelled" then
        return result.CANCELLED
    end
    if not res.ok then
        host.log(
            "error",
            string.format(
                "flow:craft_essence 未完成（%s）%s",
                tostring(res.outcome),
                res.reason and (": " .. tostring(res.reason)) or ""
            )
        )
        STATE.ok = false
        return result.FAILED
    end
    host.log(
        "info",
        string.format(
            "flow:craft_essence 完成 outcome=%s batches=%s bombs=%s qp=%s%s",
            tostring(res.outcome),
            tostring(res.batches or 0),
            tostring(res.completed_bombs or 0),
            tostring(res.committed_qp or 0),
            res.reason and (" reason=" .. tostring(res.reason)) or ""
        )
    )
    STATE.ok = true
    return result.DONE
end

return M
