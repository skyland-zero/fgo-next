-- 地图导航任务（Lua 版，平移 flows/map_nav/flow.ts）。
-- 只负责导航并停在助战选择界面；不消耗 AP、不进入战斗。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local util = require("shared.util")
local map_nav = require("shared.map_nav")

local M = {}

local function parse_options(cfg)
    local opts = {}
    if type(cfg) == "string" and #cfg > 0 then
        local v = json.decode(cfg)
        if type(v) == "table" then opts = v end
    elseif type(cfg) == "table" then
        opts = cfg
    end
    return opts
end

local function nonempty_trim(raw)
    local s = util.trim(opts_mod.as_str(raw, ""))
    if s ~= "" then return s end
    return nil
end

local function build_nav_opts(opts)
    local war_raw = opts_mod.as_int(opts.war_id, 0)
    local quest_raw = opts_mod.as_int(opts.quest_id, 0)
    local spot_raw = opts_mod.as_int(opts.spot_id, 0)
    local max_ap_raw = opts_mod.as_int(opts.expected_max_ap, 0)
    return {
        chapter = nonempty_trim(opts.chapter),
        place = nonempty_trim(opts.place),
        war_id = war_raw > 0 and war_raw or nil,
        quest_id = quest_raw > 0 and quest_raw or nil,
        spot_id = spot_raw > 0 and spot_raw or nil,
        spot_name = nonempty_trim(opts.spot_name),
        quest_name = nonempty_trim(opts.quest_name),
        expected_max_ap = max_ap_raw > 0 and max_ap_raw or nil,
    }
end

function M.start(cfg)
    STATE.opts = parse_options(cfg)
    STATE.nav_opts = build_nav_opts(STATE.opts)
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
    local res = map_nav.navigate_to_quest(STATE.nav_opts)
    if res ~= "arrived" then
        if res == "cancelled" then
            host.log("info", "地图导航已取消")
            STATE.ok = false
            return result.CANCELLED
        end
        host.log("error", "地图导航未抵达助战页: " .. tostring(res))
        STATE.ok = false
        return result.FAILED
    end
    host.log("info", "地图导航已抵达助战选择界面")
    STATE.ok = true
    return result.DONE
end

return M
