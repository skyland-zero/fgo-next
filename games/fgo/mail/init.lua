-- 整理礼物盒（Lua 版，对应原 flows/mail/flow.ts）：复用 shared/giftbox.lua
-- （与强化从者 tidy_giftbox 同一实现）。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local giftbox = require("shared.giftbox")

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

local function build_giftbox_opts(o)
    local mode = "stack"
    if opts_mod.as_non_empty_str(o.mode, "stack") == "all" then mode = "all" end
    return {
        mode = mode,
        max_stack = opts_mod.as_int(o.max_stack, 10),
        max_select = opts_mod.as_int(o.max_select, 99),
        star3 = opts_mod.as_bool(o.star3, true),
        star4 = opts_mod.as_bool(o.star4, true),
        star5 = opts_mod.as_bool(o.star5, true),
        scrolls_per_batch = opts_mod.as_int(o.scrolls_per_batch, 10),
        max_batches = opts_mod.as_int(o.max_batches, 20),
        label = "礼物盒",
        dry_run = opts_mod.as_bool(o.dry_run, false),
    }
end

function M.start(cfg)
    local opts = parse_options(cfg)
    STATE.giftbox_opts = build_giftbox_opts(opts)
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
    local res = giftbox.run_giftbox(STATE.giftbox_opts or {})
    STATE.claimed_stacks = res.claimed_stacks
    STATE.claimed_rounds = res.claimed_rounds
    STATE.stopped_full = res.stopped_full
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if not res.ok then
        STATE.ok = false
        host.log("error", "整理礼物盒失败，停机保留现场")
        return result.FAILED
    end
    STATE.ok = true
    return result.DONE
end

return M
