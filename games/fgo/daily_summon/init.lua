-- 召唤任务（Lua 版，对应原 flows/daily_summon/flow.ts）。
-- 默认 mode=free 只使用免费资源；付费路径必须显式选项确认，未确认按 skipped 幂等结束。
-- 每步只做一次任务运行；点击全部来自模板命中证据（Act.tap_detected / host.tap_roi）。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local daily_summon = require("shared.daily_summon")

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

    local options = STATE.options or {}
    local mode = opts_mod.as_enum(options.mode, { "free", "paid_story", "fp_paid", "talisman" }, "free")
    local res
    if mode == "paid_story" then
        res = daily_summon.run_daily_paid_story({
            paid_story = opts_mod.as_bool(options.paid_story, false),
            max_banners = opts_mod.as_int(options.max_banners, 14),
        })
    elseif mode == "fp_paid" then
        res = daily_summon.run_fp_paid_loop({
            confirmed = opts_mod.as_bool(options.confirm_paid_fp, false),
            times = opts_mod.as_int(options.times, 10),
        })
    elseif mode == "talisman" then
        res = daily_summon.run_talisman_summon({
            confirmed = opts_mod.as_bool(options.confirm_tickets, false),
            times = opts_mod.as_int(options.times, 10),
        })
    else
        res = daily_summon.run_all_daily_free_summons({
            draw_free_fp = opts_mod.as_bool(options.draw_free_fp, true),
            draw_free_single = opts_mod.as_bool(options.draw_free_single, true),
            max_banners = opts_mod.as_int(options.max_banners, 15),
            max_draws_per_banner = opts_mod.as_int(options.max_draws_per_banner, 10),
            max_total_draws = opts_mod.as_int(options.max_total_draws, 30),
        })
    end

    if Svc.cancelled() ~= 0 then return result.CANCELLED end

    STATE.outcome = res.outcome
    STATE.ok = res.ok and res.outcome ~= "failed"
    if not res.ok then
        host.log("error", string.format("召唤任务(%s)失败: %s", mode, tostring(res.reason or res.outcome)))
        return result.FAILED
    end
    local msg = string.format(
        "召唤任务(%s)完成: outcome=%s fp=%d single=%d banners=%d",
        mode, tostring(res.outcome), res.fp_draws or 0, res.single_draws or 0, res.banners_scanned or 0)
    if res.reason then
        msg = msg .. " reason=" .. tostring(res.reason)
    end
    host.log("info", msg)
    return result.DONE
end

return M
