-- 每周御主任务自动清理（Lua 版，对应原 flows/weekly_missions/flow.ts）。
-- 读取每日/每周任务进度，按最小 AP 规划并导航刷本；打完后安全返回主界面。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local screen = require("shared.screen")
local weekly_missions = require("shared.weekly_missions")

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
    local opts = {
        dry_run = opts_mod.as_bool(options.dry_run, false),
        max_ap_budget = math.max(0, opts_mod.as_int(options.max_ap_budget, 0)),
        max_replan_skips = math.max(0, opts_mod.as_int(options.max_replan_skips, 20)),
        formation_mode = opts_mod.as_str(options.formation_mode, "smart"),
        formation_id = opts_mod.as_non_empty_str(options.formation_id, "1"),
        strategy = opts_mod.as_non_empty_str(options.strategy, "auto"),
        max_turn = opts_mod.as_int(options.max_turn, 40),
    }

    local call_ok, res = pcall(weekly_missions.run_weekly_missions, opts)
    if not call_ok then
        if Svc.cancelled() ~= 0 then return result.CANCELLED end
        host.log("error", "每周御主任务清理异常: " .. tostring(res))
        STATE.ok = false
        return result.FAILED
    end
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if type(res) ~= "table" then
        host.log("error", "每周御主任务清理失败: run_weekly_missions 返回非法结果")
        STATE.ok = false
        return result.FAILED
    end
    if not res.ok then
        if res.reason == "cancelled" then return result.CANCELLED end
        host.log("error", "每周御主任务清理失败: " .. tostring(res.reason or "unknown"))
        STATE.ok = false
        return result.FAILED
    end
    host.log(
        "info",
        string.format(
            "每周御主任务清理完成: battles=%s estAp=%s",
            tostring(res.battles_done or 0),
            tostring(res.estimated_ap_spent or 0)
        )
    )
    screen.return_to_main({ max_steps = 4 })
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    STATE.ok = true
    return result.DONE
end

return M
