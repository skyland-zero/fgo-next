-- 无限池 / 活动奖池（Lua 版，对应原 flows/lottery/flow.ts + flows/_shared/lottery.ts）。
-- 选项解析与 TS 一致：mode 枚举默认 single_pool，max_taps 默认 20000，max_rounds 默认 0，timeout_ms 默认 90000。
-- 引擎单次 step 有 30s 超时：连抽/入池/重置状态机放 shared.lottery（STATE.driver），每次 step 只推进一段有界动作。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local lottery = require("shared.lottery")

local MODES = { "single_pool", "infinity_pool" }

local M = {}

local function parse_cfg(cfg)
    if type(cfg) == "string" and #cfg > 0 then
        local v, err = json.decode(cfg)
        if type(v) == "table" then return v end
        host.log("warn", "lottery: 选项 JSON 解析失败，按默认值运行: " .. tostring(err))
    elseif type(cfg) == "table" then
        return cfg
    end
    return {}
end

function M.start(cfg)
    local raw = parse_cfg(cfg)
    local mode = opts_mod.as_enum(raw.mode, MODES, "single_pool")
    STATE.mode = mode
    STATE.opts = {
        mode = mode,
        max_taps = opts_mod.as_int(raw.max_taps, 20000),
        max_rounds = opts_mod.as_int(raw.max_rounds, 0),
        timeout_ms = opts_mod.as_int(raw.timeout_ms, 90000),
    }
    STATE.driver = lottery.new(STATE.opts)
    STATE.final_status = nil
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.final_status ~= nil then
        if STATE.final_status == "done" then return result.DONE end
        if STATE.final_status == "cancelled" then return result.CANCELLED end
        return result.FAILED
    end
    if type(STATE.driver) ~= "table" then
        STATE.final_status = "failed"
        host.log("error", "奖池任务(" .. tostring(STATE.mode) .. ")未初始化，失败")
        return result.FAILED
    end

    local status = lottery.step(STATE.driver)
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if status == "running" then return result.RUNNING end

    STATE.final_status = status
    if status == "done" then return result.DONE end
    if status == "cancelled" then return result.CANCELLED end

    host.log("error", "奖池任务(" .. tostring(STATE.mode) .. ")失败或停机保留现场")
    return result.FAILED
end

return M
