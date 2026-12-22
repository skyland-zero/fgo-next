-- 每日任务全流程（Lua 版，对应原 flows/daily_routine/flow.ts）。
-- 纯开关调度器：按独立开关依次调用 登录、每日免费召唤(全卡池多池绕圈)、
-- 搓丸子礼装栏位守卫、冠位戴冠战、每周任务、冬木3AP补足、任务栏全部领取、种树存体力。
-- 所有子任务均可独立运行，默认严禁吃苹果与有偿石；dry_run 仅探测规划。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local screen = require("shared.screen")
local settle = require("shared.settle")
local daily_summon = require("shared.daily_summon")
local grand_duel = require("shared.grand_duel")
local map_nav = require("shared.map_nav")
local mission_claim = require("shared.mission_claim")
local weekly_missions = require("shared.weekly_missions")
local quest_prep = require("shared.quest_prep")
local craft_runner = require("shared.craft_essence_runner")
local login_mod = require("login")
local tree_mod = require("bronze_tree")

local M = {}

local SUPPORT_HEADER_ROI = { x = 900, y = 0, w = 380, h = 95 }
local MAP_QUEST_ENTER_ROI = { x = 850, y = 120, w = 420, h = 180 }

local FUYUKI_XA = {
    quest_id = 93000001,
    chapter = "1-0",
    place = "1-0-0",
    quest_name = "宅邸残迹",
    expected_max_ap = 3,
}

local FLOW_FAIL_PREFIX = "__daily_flow_fail__:"

local function flow_fail(msg)
    error(FLOW_FAIL_PREFIX .. tostring(msg), 0)
end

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

local function match(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "daily_routine: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function parse_tabs(raw)
    local valid = {}
    for _, t in ipairs(mission_claim.ALL_MISSION_TABS) do valid[t] = true end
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
    for i, t in ipairs(mission_claim.ALL_MISSION_TABS) do copy[i] = t end
    return copy
end

local function has_desc_clear_pattern(s)
    local function seq(a, b)
        local p = string.find(s, a, 1, true)
        if not p then return false end
        return string.find(s, b, p + #a, true) ~= nil
    end
    return seq("通关", "关卡") or seq("进行", "关卡")
end

local function compute_remaining_daily_clears(daily)
    local max_rem = 0
    for _, m in ipairs(daily or {}) do
        if not m.completed then
            local rem = math.max(0, (m.target or 0) - (m.current or 0))
            local s = string.gsub(tostring(m.desc or ""), "%s+", "")
            s = string.gsub(s, "\227\128\128", "")
            if has_desc_clear_pattern(s) and rem > max_rem then max_rem = rem end
        end
    end
    return math.min(max_rem, 3)
end

local function is_non_settle_after_battle()
    if screen.is_main_interface() then return true end
    if mission_claim.is_mission_page() then return true end
    return match("support/header_select", 0.05, SUPPORT_HEADER_ROI) ~= nil
end

local function run_flow(options)
    local dry_run = opts_mod.as_bool(options.dry_run, false)
    local daily_max_ap = math.max(0, opts_mod.as_int(options.daily_max_ap, 0))

    local enable_login = opts_mod.as_bool(options.enable_login, true)
    local enable_summon = opts_mod.as_bool(options.enable_summon, true)
    local enable_craft_essence = opts_mod.as_bool(options.enable_craft_essence, true)
    local craft_trigger_free_slots = math.max(0, opts_mod.as_int(options.craft_trigger_free_slots, 15))
    local craft_target_free_slots = math.max(0, opts_mod.as_int(options.craft_target_free_slots, 40))
    local craft_max_batches = math.max(1, opts_mod.as_int(options.craft_max_batches, 3))
    local craft_max_qp = math.max(0, opts_mod.as_int(options.craft_max_qp, 100000))
    local craft_cfg = {
        trigger_free_slots = craft_trigger_free_slots,
        target_free_slots = craft_target_free_slots,
        max_batches = craft_max_batches,
        max_qp = craft_max_qp,
    }
    local enable_grand = opts_mod.as_bool(options.enable_grand, false)
    local enable_weekly = opts_mod.as_bool(options.enable_weekly, true)
    local enable_fuyuki = opts_mod.as_bool(options.enable_fuyuki_fallback, true)
    local enable_claim = opts_mod.as_bool(options.enable_claim, true)
    local enable_tree = opts_mod.as_bool(options.enable_tree, true)

    local grand_on_zero_pod = opts_mod.as_enum(
        options.grand_on_zero_pod, { "skip", "natural_ap", "runs" }, "skip")
    local grand_on_normal_pod = opts_mod.as_enum(
        options.grand_on_normal_pod, { "skip", "clear_on_threshold", "always" }, "clear_on_threshold")
    local grand_pod_threshold = math.max(0, opts_mod.as_int(options.grand_pod_threshold, 7))
    local grand_daily_runs = math.max(1, opts_mod.as_int(options.grand_daily_runs, 3))
    local grand_class = opts_mod.as_enum(options.grand_class, grand_duel.GRAND_CLASSES, "ex2")
    local grand_diff = opts_mod.as_enum(options.grand_difficulty, grand_duel.GRAND_DIFFICULTIES, "primary")
    local grand_variant = opts_mod.as_enum(options.grand_variant, grand_duel.GRAND_VARIANTS, "auto")
    local grand_tempo = opts_mod.as_enum(options.grand_tempo, grand_duel.GRAND_TEMPOS, "balanced")
    local grand_formation_mode = opts_mod.as_str(options.grand_formation_mode, "smart")
    local grand_formation_id = opts_mod.as_non_empty_str(options.grand_formation_id, "1")
    local grand_strategy = opts_mod.as_non_empty_str(options.grand_strategy, "smart")
    local grand_plan = opts_mod.as_str(options.grand_plan, "")

    local fuyuki_formation_mode = opts_mod.as_str(options.fuyuki_formation_mode, "smart")
    local fuyuki_formation_id = opts_mod.as_non_empty_str(options.fuyuki_formation_id, "1")
    local strategy = opts_mod.as_non_empty_str(options.strategy, "auto")
    local max_turn = opts_mod.as_int(options.max_turn, 40)
    local max_skips = math.max(0, opts_mod.as_int(options.max_replan_skips, 20))
    local claim_tabs = parse_tabs(
        opts_mod.as_non_empty_str(options.claim_tabs, table.concat(mission_claim.ALL_MISSION_TABS, ",")))

    local est_ap_spent = 0
    local total_battles_done = 0
    local daily_snapshot = nil
    local craft_guard_done = false

    local function run_craft_guard(label)
        craft_guard_done = true
        local rr = craft_runner.run_space_relief_if_needed(craft_cfg)
        if not rr.attempted then
            host.log("info", string.format(
                "daily_routine [%s]: 搓丸子未触发 (%s)", tostring(label), tostring(rr.reason)))
            return
        end
        if not rr.ok then
            host.log("warn", string.format(
                "daily_routine [%s]: 搓丸子未完全成功 (%s)，继续后续步骤 (batches=%s qp=%s)",
                tostring(label), tostring(rr.reason), tostring(rr.batches or 0), tostring(rr.committed_qp or 0)))
            return
        end
        host.log("info", string.format(
            "daily_routine [%s]: 搓丸子完成 batches=%s qp=%s 空闲=%s→%s",
            tostring(label), tostring(rr.batches or 0), tostring(rr.committed_qp or 0),
            rr.before and tostring(rr.before.free) or "?",
            rr.after and tostring(rr.after.free) or "?"))
    end

    local function remaining_budget()
        if daily_max_ap <= 0 then return 0 end
        return math.max(0, daily_max_ap - est_ap_spent)
    end

    local function budget_exhausted()
        return daily_max_ap > 0 and est_ap_spent >= daily_max_ap
    end

    -- 1) 登录
    if enable_login and not dry_run then
        host.log("info", "daily_routine [1/8]: 登录")
        if not login_mod.run_login() then flow_fail("登录未抵达主界面") end
    end

    -- 2) 每日免费召唤（全卡池多友情池/多免费单抽绕圈）
    if enable_summon and not dry_run then
        host.log("info", "daily_routine [2/8]: 每日免费召唤")
        local s = daily_summon.run_all_daily_free_summons()
        if not s.ok and s.reason == "storage_full" and enable_craft_essence then
            host.log("warn", "daily_routine: 免费召唤遇满包弹窗，先搓丸子清理礼装栏位后重试一次")
            local rr = craft_runner.run_space_relief_if_needed(craft_cfg)
            craft_guard_done = true
            if rr.attempted then
                host.log("info", string.format(
                    "daily_routine: 满包应急搓丸子 attempted=true ok=%s reason=%s batches=%s qp=%s 空闲=%s→%s",
                    tostring(rr.ok), tostring(rr.reason), tostring(rr.batches or 0), tostring(rr.committed_qp or 0),
                    rr.before and tostring(rr.before.free) or "?",
                    rr.after and tostring(rr.after.free) or "?"))
            else
                host.log("info", string.format(
                    "daily_routine: 满包应急未触发搓丸子 (%s)", tostring(rr.reason)))
            end
            if rr.ok then
                s = daily_summon.run_all_daily_free_summons()
            end
        end
        if not s.ok then
            flow_fail("每日免费召唤失败: " .. tostring(s.reason or s.outcome))
        end
        host.log("info", string.format(
            "daily_routine: 免费召唤 fp10=%s single=%s banners=%s",
            tostring(s.fp_draws or 0), tostring(s.single_draws or 0), tostring(s.banners_scanned or 0)))
    end

    -- 3) 搓丸子礼装栏位守卫（空闲 ≤ 触发阈值时 fast 清理到目标空闲；失败仅 warn 不阻断日常）
    if enable_craft_essence and not dry_run then
        if craft_guard_done then
            host.log("info", "daily_routine [3/8]: 搓丸子守卫已在免费召唤满包应急中执行，跳过重复清理")
        else
            host.log("info", "daily_routine [3/8]: 搓丸子礼装栏位守卫")
            run_craft_guard("3/8")
        end
    end

    -- 4) 冠位戴冠战调度（任何异常/跳过/免罐不想刷都不阻断后续领奖与种树）
    if enable_grand and not (grand_on_zero_pod == "skip" and grand_on_normal_pod == "skip") then
        host.log("info", string.format(
            "daily_routine [4/8]: 冠位戴冠战探测 (%s %s)", tostring(grand_class), tostring(grand_diff)))
        local probe = grand_duel.probe_grand_duel(grand_class, grand_diff, grand_variant)
        if not probe.ok then
            host.log("warn", string.format(
                "daily_routine: 冠位探测失败 (%s)，跳过", tostring(probe.reason or "unknown")))
        else
            host.log("info", string.format(
                "daily_routine: 冠位状态 podCount=%s podCost=%s",
                probe.pod_count == nil and "未知" or tostring(probe.pod_count),
                tostring(probe.pod_cost)))
            local policy = nil
            local runs = grand_daily_runs
            if probe.pod_cost == "zero" then
                if grand_on_zero_pod == "skip" then
                    host.log("info", "daily_routine: 检测到免罐期，但 grand_on_zero_pod=skip（节省体力），跳过")
                else
                    policy = "zero_only"
                    runs = grand_on_zero_pod == "natural_ap" and 0 or grand_daily_runs
                end
            else
                if grand_on_normal_pod == "skip" then
                    host.log("info", "daily_routine: 非免罐期且 grand_on_normal_pod=skip，跳过")
                elseif grand_on_normal_pod == "clear_on_threshold" then
                    policy = "min_pods"
                    runs = grand_daily_runs
                else
                    policy = "any"
                    runs = grand_daily_runs
                end
            end

            if policy and not dry_run and not budget_exhausted() then
                local gr = grand_duel.run_grand_duel({
                    grand_class = grand_class,
                    difficulty = grand_diff,
                    variant = grand_variant,
                    tempo = grand_tempo,
                    runs = runs,
                    pod_policy = policy,
                    min_pods = grand_pod_threshold,
                    reserve_pods = 0,
                    max_ap_budget = remaining_budget(),
                    formation_mode = grand_formation_mode,
                    formation_id = grand_formation_id,
                    strategy = grand_strategy,
                    plan = grand_plan,
                    max_turn = max_turn,
                    apples = 0,
                    stop_on_defeat = true,
                    pre_probed = probe,
                })
                total_battles_done = total_battles_done + (gr.battles_done or 0)
                est_ap_spent = est_ap_spent + (gr.estimated_ap_spent or 0)
                host.log("info", string.format(
                    "daily_routine: 冠位结束 outcome=%s battles=%s estAp=%s",
                    tostring(gr.outcome), tostring(gr.battles_done or 0), tostring(gr.estimated_ap_spent or 0)))
            elseif policy and dry_run then
                host.log("info", string.format(
                    "daily_routine: dry_run=true，若实跑将执行冠位 policy=%s runs=%s",
                    tostring(policy), tostring(runs)))
            end
        end
        -- 无论探测成功/跳过/体力不足，先用冠位专属返回退回主界面，再交接给后续步骤。
        grand_duel.return_from_grand_to_main(5)
    elseif enable_grand then
        host.log("info", "daily_routine [4/8]: 免罐与非免罐均设为 skip，免进冠位页直接跳过")
    end

    -- 5) 每周御主任务自动规划（未开放跳过重规划）
    if enable_weekly and not budget_exhausted() then
        host.log("info", "daily_routine [5/8]: 每周任务识别与规划")
        local wr = weekly_missions.run_weekly_missions({
            dry_run = dry_run,
            max_replan_skips = max_skips,
            max_ap_budget = remaining_budget(),
            formation_mode = fuyuki_formation_mode,
            formation_id = fuyuki_formation_id,
            strategy = strategy,
            max_turn = max_turn,
        })
        if not wr.ok then
            host.log("warn", string.format(
                "daily_routine: 每周任务阶段未完成 (%s)，继续后续步骤", tostring(wr.reason or "unknown")))
        else
            daily_snapshot = wr.daily_snapshot
            total_battles_done = total_battles_done + (wr.battles_done or 0)
            est_ap_spent = est_ap_spent + (wr.estimated_ap_spent or 0)
            host.log("info", string.format(
                "daily_routine: 每周任务完成 battles=%s estAp=%s",
                tostring(wr.battles_done or 0), tostring(wr.estimated_ap_spent or 0)))
        end
    end

    -- 6) 冬木 3 AP 补足剩余每日通关次数（冠位与周常场次会自动抵扣）
    if enable_fuyuki and not dry_run and not budget_exhausted() then
        if not daily_snapshot then
            local read = mission_claim.read_daily_and_weekly_missions()
            if read and read.ok then daily_snapshot = read.daily end
        end
        local need = daily_snapshot and compute_remaining_daily_clears(daily_snapshot) or 0
        if need > 0 then
            host.log("info", string.format(
                "daily_routine [6/8]: 每日通关差 %d 次，补刷冬木 X-A (<=3 AP)", need))
            for i = 1, need do
                if Svc.cancelled() ~= 0 then break end
                if daily_max_ap > 0 and est_ap_spent + FUYUKI_XA.expected_max_ap > daily_max_ap then
                    host.log("info", string.format(
                        "daily_routine: 达到每日 AP 预算 (%d/%d)，停止冬木补关", est_ap_spent, daily_max_ap))
                    break
                end
                local nav_res = map_nav.navigate_to_quest({
                    quest_id = FUYUKI_XA.quest_id,
                    chapter = FUYUKI_XA.chapter,
                    place = FUYUKI_XA.place,
                    quest_name = FUYUKI_XA.quest_name,
                    expected_max_ap = FUYUKI_XA.expected_max_ap,
                })
                if nav_res ~= "arrived" then
                    host.log("warn", string.format(
                        "daily_routine: 冬木 X-A 第 %d 次导航=%s，停止补关", i, tostring(nav_res)))
                    break
                end
                local br = quest_prep.run_quest_battle({
                    quest_title = FUYUKI_XA.quest_name,
                    strategy = strategy,
                    max_turn = max_turn,
                    apples = 0,
                    formation_mode = fuyuki_formation_mode,
                    formation_id = fuyuki_formation_id,
                })
                if not br or br.outcome ~= "won" then
                    host.log("warn", string.format(
                        "daily_routine: 冬木 X-A 第 %d 次战斗=%s，停止补关",
                        i, tostring(br and br.outcome or "nil")))
                    break
                end
                settle.advance_settlement({
                    is_done_page = function()
                        if screen.is_main_interface() then return true end
                        return match("map/quest_enter", 0.04, MAP_QUEST_ENTER_ROI) ~= nil
                    end,
                    is_non_settle_page = is_non_settle_after_battle,
                    done_label = "主界面/关卡界面",
                    timeout_ms = 90000,
                })
                total_battles_done = total_battles_done + 1
                est_ap_spent = est_ap_spent + FUYUKI_XA.expected_max_ap
            end
        else
            host.log("info", "daily_routine [6/8]: 每日通关任务已达成或未读到待补项，无需冬木补关")
        end
    end

    -- 7) 全部领取御主任务栏奖励（默认 daily/weekly/limited/extra）
    if enable_claim and not dry_run then
        host.log("info", string.format(
            "daily_routine [7/8]: 任务栏全部领取 (%s)", table.concat(claim_tabs, ",")))
        local cr = mission_claim.claim_all_missions(claim_tabs)
        if not cr.ok then
            flow_fail("任务栏领取中止: " .. tostring(cr.reason or "unknown"))
        end
        local claimed = #(cr.claimed_tabs or {}) > 0 and table.concat(cr.claimed_tabs, ",") or "无"
        host.log("info", "daily_routine: 已领取页签=" .. claimed)
    end

    -- 8) 种树存体力（剩余自然 AP 全换青铜果实）
    if enable_tree and not dry_run then
        host.log("info", "daily_routine [8/8]: 种树存体力")
        local tr = tree_mod.run_bronze_tree(false)
        if not tr.ok then
            flow_fail("种树中止: " .. tostring(tr.reason or tr.outcome))
        end
        host.log("info", "daily_routine: 种树结果=" .. tostring(tr.outcome))
    end

    if not dry_run then screen.return_to_main({ max_steps = 4 }) end
    host.log(
        "info",
        string.format(
            "%s (battles=%s, estAp=%s)",
            dry_run and "daily_routine: dry_run 完成" or "daily_routine: 每日全流程完成",
            tostring(total_battles_done),
            tostring(est_ap_spent)
        )
    )
    return true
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

    local ok, res = pcall(run_flow, STATE.options or {})
    if Svc.cancelled() ~= 0 then
        return result.CANCELLED
    end
    if not ok then
        local msg = tostring(res)
        if string.sub(msg, 1, #FLOW_FAIL_PREFIX) == FLOW_FAIL_PREFIX then
            host.log("error", string.sub(msg, #FLOW_FAIL_PREFIX + 1))
            STATE.ok = false
            return result.FAILED
        end
        host.log("error", "每日任务全流程异常: " .. msg)
        STATE.ok = false
        return result.FAILED
    end
    STATE.ok = true
    return result.DONE
end

return M
