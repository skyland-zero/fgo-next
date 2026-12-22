-- 冠位戴冠战（Lua 版，对应原 flows/grand_duel/flow.ts）。
-- 选项解析后交 shared/grand_duel.lua 执行探测/连刷；结束或失败后尝试安全返回主界面。
-- 全部点击走同帧识别证据（Act.tap_detected / host.tap_roi），缺证据 fail-closed。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local grand_duel = require("shared.grand_duel")

local M = {}

local POD_POLICIES = { "any", "zero_only", "min_pods" }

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
    local grand_class = opts_mod.as_enum(options.class, grand_duel.GRAND_CLASSES, "ex2")
    local difficulty = opts_mod.as_enum(options.difficulty, grand_duel.GRAND_DIFFICULTIES, "primary")
    local variant = opts_mod.as_enum(options.variant, grand_duel.GRAND_VARIANTS, "auto")
    local tempo = opts_mod.as_enum(options.tempo, grand_duel.GRAND_TEMPOS, "balanced")
    local pod_policy = opts_mod.as_enum(options.pod_policy, POD_POLICIES, "any")

    local call_ok, res = pcall(grand_duel.run_grand_duel, {
        grand_class = grand_class,
        difficulty = difficulty,
        variant = variant,
        tempo = tempo,
        runs = math.max(0, opts_mod.as_int(options.runs, 3)),
        pod_policy = pod_policy,
        min_pods = math.max(0, opts_mod.as_int(options.min_pods, 7)),
        reserve_pods = math.max(0, opts_mod.as_int(options.reserve_pods, 0)),
        probe_only = opts_mod.as_bool(options.probe_only, false),
        formation_mode = opts_mod.as_str(options.formation_mode, "smart"),
        formation_id = opts_mod.as_non_empty_str(options.formation_id, "1"),
        strategy = opts_mod.as_non_empty_str(options.strategy, "smart"),
        plan = opts_mod.as_str(options.plan, ""),
        support = opts_mod.as_str(options.support, ""),
        support_template = opts_mod.as_str(options.support_template, ""),
        max_turn = opts_mod.as_int(options.max_turn, 40),
        apples = math.max(0, opts_mod.as_int(options.apples, 0)),
        apple_kind = opts_mod.as_int(options.apple_kind, 2),
        stop_on_defeat = opts_mod.as_bool(options.stop_on_defeat, true),
    })

    if not call_ok then
        if Svc.cancelled() ~= 0 then return result.CANCELLED end
        host.log("error", "冠位戴冠战异常: " .. tostring(res))
        STATE.ok = false
        return result.FAILED
    end
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if type(res) ~= "table" then
        host.log("error", "冠位戴冠战失败: run_grand_duel 返回非法结果")
        STATE.ok = false
        return result.FAILED
    end

    STATE.outcome = res.outcome
    if not res.ok then
        host.log("error", string.format("冠位戴冠战失败: %s", tostring(res.reason or res.outcome)))
        STATE.ok = false
        return result.FAILED
    end
    host.log("info", string.format(
        "冠位戴冠战结束: outcome=%s battles=%s estAp=%s podCount=%s podCost=%s",
        tostring(res.outcome),
        tostring(res.battles_done),
        tostring(res.estimated_ap_spent),
        res.pod_count == nil and "未知" or tostring(res.pod_count),
        tostring(res.pod_cost)))

    local back_ok, back_err = pcall(grand_duel.return_from_grand_to_main, 4)
    if not back_ok then
        if Svc.cancelled() ~= 0 then return result.CANCELLED end
        host.log("error", "冠位戴冠战返回主界面异常: " .. tostring(back_err))
        STATE.ok = false
        return result.FAILED
    end
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    STATE.ok = true
    return result.DONE
end

return M
