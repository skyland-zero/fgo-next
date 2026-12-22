-- 御主任务栏自动领取（Lua 版，对应原 flows/mission_claim/flow.ts）。
-- read_only 时仅读取每日/每周任务进度日志；否则按 tabs 领取并返回主界面。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local screen = require("shared.screen")
local mission_claim = require("shared.mission_claim")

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

local function parse_tabs(raw)
    local valid = {}
    local all = mission_claim.ALL_MISSION_TABS
    for _, t in ipairs(all) do valid[t] = true end
    local out = {}
    local seen = {}
    for part in (tostring(raw) .. ","):gmatch("(.-),") do
        local t = string.lower((string.gsub(part, "^%s*(.-)%s*$", "%1")))
        if valid[t] and not seen[t] then
            seen[t] = true
            out[#out + 1] = t
        end
    end
    if #out > 0 then return out end
    local copy = {}
    for i, t in ipairs(all) do copy[i] = t end
    return copy
end

function M.start(cfg)
    STATE.options = parse_cfg(cfg)
    STATE.ran = false
    STATE.ok = false
    STATE.tabs = nil
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.ran then
        if STATE.ok then return result.DONE end
        return result.FAILED
    end
    STATE.ran = true

    local options = STATE.options or {}
    local read_only = opts_mod.as_bool(options.read_only, false)
    local tabs = parse_tabs(opts_mod.as_non_empty_str(options.tabs, table.concat(mission_claim.ALL_MISSION_TABS, ",")))
    STATE.tabs = tabs

    if read_only then
        local res = mission_claim.read_daily_and_weekly_missions()
        if not res.ok then
            host.log("error", "读取御主任务失败: " .. tostring(res.reason or "unknown"))
            STATE.ok = false
            return result.FAILED
        end
        host.log("info", string.format("每日任务 %d 条，每周任务 %d 条", #res.daily, #res.weekly))
        for _, m in ipairs(res.daily) do
            host.log("info", string.format("[每日] %s/%s %s", tostring(m.current), tostring(m.target), tostring(m.desc)))
        end
        for _, m in ipairs(res.weekly) do
            host.log("info", string.format("[每周] %s/%s %s", tostring(m.current), tostring(m.target), tostring(m.desc)))
        end
        STATE.ok = true
        return result.DONE
    end

    local res = mission_claim.claim_all_missions(tabs)
    if not res.ok then
        host.log("error", "任务栏领取失败: " .. tostring(res.reason or "unknown"))
        STATE.ok = false
        return result.FAILED
    end
    local claimed_text = #res.claimed_tabs > 0 and table.concat(res.claimed_tabs, ",") or "无"
    host.log("info", "任务栏领取完成，已领取页签: " .. claimed_text)
    screen.return_to_main({ max_steps = 4 })
    STATE.ok = true
    return result.DONE
end

return M
