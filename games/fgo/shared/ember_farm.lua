-- 种火补给闭环（Lua 版，平移 flows/_shared/ember_farm.ts，骨架 fail-closed）。
-- 强化页 → 种火 → 迦勒底之门 → 种火收集 → 战斗（quest_prep + fgo.battle-once）→ 结算。

local host = require("shared.host")
local opts_mod = require("shared.opts")
local refill = require("shared.ember_refill_plan")

local M = {}

M.DIFFICULTIES = { "extreme", "super", "senior", "intermediate", "beginner" }

M.DIFFICULTY_AP = {
    extreme = 40,
    super = 40,
    senior = 30,
    intermediate = 20,
    beginner = 10,
}

function M.parse_options(raw)
    raw = type(raw) == "table" and raw or {}
    return {
        difficulty = opts_mod.as_enum(raw.ember_difficulty, M.DIFFICULTIES, "extreme"),
        runs_per_refill = math.max(1, opts_mod.as_int(raw.ember_runs_per_refill, 1)),
        allow_apples = opts_mod.as_bool(raw.ember_allow_apples, false),
        apples = math.max(0, opts_mod.as_int(raw.ember_apples, 0)),
        apple_kind = opts_mod.as_int(raw.ember_apple_kind, 0),
        max_ap_budget = math.max(0, opts_mod.as_int(raw.ember_max_ap_budget, 0)),
        max_turn = math.max(1, opts_mod.as_int(raw.max_turn, 40)),
        settle_ms = math.max(10000, opts_mod.as_int(raw.settle_ms, 60000)),
        strategy = opts_mod.as_str(raw.strategy, "auto"),
        battle_profile = opts_mod.as_str(raw.battle_profile, "fast"),
        config = opts_mod.as_str(raw.config, ""),
        plan = opts_mod.as_str(raw.plan, ""),
        battle_preset = opts_mod.as_str(raw.battle_preset, ""),
        formation_mode = opts_mod.as_str(raw.formation_mode, "smart"),
        formation_id = opts_mod.as_str(raw.formation_id, "1"),
        formation_fallback_auto = opts_mod.as_bool(raw.formation_fallback_auto, false),
        formation_fallback_builtin = opts_mod.as_bool(raw.formation_fallback_builtin, false),
    }
end

M.TMPL = {
    gate_tab = "chaldea_gate/主界面页签-迦勒底之门",
    gate_title = "chaldea_gate/标题-迦勒底之门",
    ember_category = "ember_loop/ember_category",
    difficulty_row = "ember_loop/difficulty_row",
    start_button = "ember_loop/start_btn",
    ap_recovery = "tree/sapling_btn",
}

M.ROI = {
    probe = { x = 80, y = 60, w = 1120, h = 600 },
}

M.TH = { ui = 0.08 }

--- 只读预检：模板能否加载；缺失返回错误文本。
function M.probe_templates()
    local ok, err = host.refresh()
    if not ok then return tostring(err) end
    local _, e1 = host.match(M.TMPL.gate_tab, M.TH.ui, M.ROI.probe)
    if e1 then return tostring(e1) end
    local _, e2 = host.match(M.TMPL.ember_category, M.TH.ui, M.ROI.probe)
    if e2 then return tostring(e2) end
    local _, e3 = host.match(M.TMPL.difficulty_row, M.TH.ui, M.ROI.probe)
    if e3 then return tostring(e3) end
    return nil
end

--- 骨架循环（未校准）：当前只做模板预检与 AP 规划，不点击/不战斗。
function M.run_ember_farm(opts, ap_now)
    local missing = M.probe_templates()
    if missing then
        return { ok = false, outcome = "pending_templates", runs_done = 0, apples_left = opts.apples, reason = missing }
    end
    if ap_now == nil then
        host.log("warn", "ember_farm: AP 读取适配器尚未实机校准，无法执行种火补给规划（fail-closed，不点击）")
        return {
            ok = false,
            outcome = "pending_calibration",
            runs_done = 0,
            apples_left = opts.apples,
            reason = "ember_loop AP 读取适配器待实机校准",
        }
    end
    local plan = refill.plan_ember_refill({
        ap = ap_now,
        battle_ap_cost = M.DIFFICULTY_AP[opts.difficulty] or 40,
        apples_left = opts.apples,
        max_runs = opts.runs_per_refill,
        max_ap_budget = opts.max_ap_budget,
        allow_apples = opts.allow_apples,
    })
    if not plan.ok then
        host.log("warn", string.format("ember_farm: %s，无法规划种火补给（fail-closed）", tostring(plan.reason)))
        return { ok = false, outcome = "failed", runs_done = 0, apples_left = opts.apples, reason = plan.reason }
    end
    host.log("warn", string.format(
        "ember_farm: ember_loop/ 模板预检通过，但种火本入口/难度选择/AP 读取适配器尚未实机校准，骨架阶段不执行（planned_runs=%d）",
        plan.runs))
    return {
        ok = false,
        outcome = "pending_calibration",
        runs_done = 0,
        apples_left = opts.apples,
        reason = "ember_loop 种火本入口待实机校准",
    }
end

--- 友情点补给（骨架）：未校准前不抽。
function M.run_fp_summon_refill(opts)
    opts = opts or {}
    if opts.confirmed ~= true then
        return { ok = true, outcome = "skipped", draws = 0, reason = "fp_paid_not_confirmed" }
    end
    return {
        ok = false,
        outcome = "pending_calibration",
        draws = 0,
        reason = "友情点补给/确认按钮适配器待实机校准（ember_loop/ 模板）",
    }
end

return M
