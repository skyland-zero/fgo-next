-- 白纸化地球（Ordeal Call）日常战斗（Lua 骨架，平移 flows/_shared/ordeal_call.ts）。
-- 编排：shared/map_nav.lua + Atlas 定位到白纸化地球地标/关卡 → 风暴罐预算门控 →
--       shared/quest_prep.lua（战前 + Zig fgo.battle-once）→ shared/settle.lua（可选满羁绊守卫）→ 下一场。
-- 当前白纸化地球地标覆写表 ORDEAL_SPOT_OVERRIDES 为空且专用模板未采集，
-- 预检会 fail-closed 停止，不执行任何战斗/导航点击。
-- 使用方 meta.lua 的 templates 除共享依赖外需包含 "ordeal_call/" 与 "storm_pod/"。

local host = require("shared.host")
local opts_mod = require("shared.opts")
local nav_data = require("shared.nav_data")
local map_nav = require("shared.map_nav")
local quest_prep = require("shared.quest_prep")
local screen = require("shared.screen")
local settle = require("shared.settle")
local special_nav = require("shared.special_nav")
local storm_pod = require("shared.storm_pod")

local M = {}

M.DEFAULT_WAR_ID = 401

M.TMPL = {
    entry_anchor = "ordeal_call/entry_anchor",
    quest_list_anchor = "ordeal_call/quest_list_anchor",
    pod_popup_title = "ordeal_call/pod_popup_title",
    pod_confirm = "ordeal_call/pod_confirm",
    pod_cancel = "ordeal_call/pod_cancel",
}

M.ROI = {
    probe = { x = 80, y = 60, w = 1120, h = 600 },
    attack_btn = { x = 1155, y = 635, w = 55, h = 47 },
}

M.TH = { ui = 0.08 }

local QUEST_ENTER_DONE_ROI = { x = 850, y = 120, w = 420, h = 180 }

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function match_found(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then error(tostring(err), 0) end
    return hit ~= nil and hit.found == true
end

--- 解析白纸化地球选项（对应 parseOrdealCallOptions）。
function M.parse_options(raw)
    if type(raw) ~= "table" then raw = {} end
    return {
        war_id = math.max(1, opts_mod.as_int(raw.war_id, M.DEFAULT_WAR_ID)),
        quest_id = math.max(0, opts_mod.as_int(raw.quest_id, 0)),
        spot_id = math.max(0, opts_mod.as_int(raw.spot_id, 0)),
        spot_name = trim(opts_mod.as_str(raw.spot_name, "")),
        quest_title = trim(opts_mod.as_str(raw.quest_title, "")),
        runs = math.max(0, opts_mod.as_int(raw.runs, 0)),
        pod_policy = storm_pod.parse_policy(raw.pod_policy, "any"),
        min_pods = math.max(0, opts_mod.as_int(raw.min_pods, 3)),
        reserve_pods = math.max(0, opts_mod.as_int(raw.reserve_pods, 0)),
        apples = math.max(0, opts_mod.as_int(raw.apples, 0)),
        apple_kind = opts_mod.as_int(raw.apple_kind, 0),
        dry_run = opts_mod.as_bool(raw.dry_run, false),
        strategy = opts_mod.as_str(raw.strategy, "auto"),
        battle_profile = opts_mod.as_str(raw.battle_profile, "fast"),
        max_turn = math.max(1, opts_mod.as_int(raw.max_turn, 40)),
        config = opts_mod.as_str(raw.config, ""),
        plan = opts_mod.as_str(raw.plan, ""),
        battle_preset = opts_mod.as_str(raw.battle_preset, ""),
        skills = opts_mod.as_str(raw.skills, ""),
        support_template = opts_mod.as_str(raw.support_template, ""),
        formation_mode = opts_mod.as_str(raw.formation_mode, "smart"),
        formation_id = opts_mod.as_str(raw.formation_id, "1"),
        formation_fallback_auto = opts_mod.as_bool(raw.formation_fallback_auto, false),
        formation_fallback_builtin = opts_mod.as_bool(raw.formation_fallback_builtin, false),
        settle_ms = math.max(10000, opts_mod.as_int(raw.settle_ms, 60000)),
    }
end

local function probe_templates()
    local ok, err = pcall(function()
        local rok, rerr = host.refresh()
        if not rok then error(tostring(rerr), 0) end
        local _hit, merr = host.match(M.TMPL.quest_list_anchor, M.TH.ui, M.ROI.probe)
        if merr then error(tostring(merr), 0) end
        return true
    end)
    if not ok then return tostring(err) end
    return nil
end

--- 只读预检：解析 Atlas questId/spotId、核验白纸化地球地标覆写与模板。
--- 任何一步缺失都返回 ok=false；不执行点击。
function M.probe_ordeal_call_readiness(opts)
    opts = opts or {}
    local war_id = opts.war_id or M.DEFAULT_WAR_ID
    local spot_id = opts.spot_id or 0
    local quest_name = opts.quest_title or ""
    local expected_max_ap = nil
    local quest_id = opts.quest_id or 0

    if quest_id > 0 then
        local ql = nav_data.get_nav_quest(quest_id)
        if not ql or ql.found ~= true or not ql.quest or not ql.spot then
            return {
                ok = false,
                reason = "quest_not_found",
                detail = "world_nav 未找到 quest_id=" .. tostring(quest_id),
                war_id = war_id,
                spot_id = spot_id,
                quest_name = quest_name,
            }
        end
        spot_id = ql.spot.id
        if ql.warId ~= nil then war_id = ql.warId end
        if quest_name == "" then quest_name = ql.quest.name or "" end
        if type(ql.quest.consume) == "number" and ql.quest.consume >= 0 then
            expected_max_ap = ql.quest.consume
        end
    end

    if spot_id <= 0 and quest_name == "" then
        return {
            ok = false,
            reason = "missing_target",
            detail = "需提供 quest_id 或 spot_id/quest_title 以定位白纸化地球关卡",
            war_id = war_id,
            spot_id = spot_id,
            quest_name = quest_name,
        }
    end
    if spot_id <= 0 then
        return {
            ok = false,
            reason = "spot_override_pending",
            detail = "未解析到 spotId，无法核验白纸化地球地标覆写（请传 quest_id 或 spot_id）",
            war_id = war_id,
            spot_id = spot_id,
            quest_name = quest_name,
            expected_max_ap = expected_max_ap,
        }
    end
    if not special_nav.ORDEAL_SPOT_OVERRIDES[spot_id] then
        host.log("warn", string.format(
            "ordeal_call: 白纸化地球 spot=%s 尚未登记 ORDEAL_SPOT_OVERRIDES，fail-closed（待实机校准）",
            tostring(spot_id)))
        return {
            ok = false,
            reason = "spot_override_pending",
            detail = "spot=" .. tostring(spot_id) .. " 尚未登记 ORDEAL_SPOT_OVERRIDES",
            war_id = war_id,
            spot_id = spot_id,
            quest_name = quest_name,
            expected_max_ap = expected_max_ap,
        }
    end

    local missing = probe_templates()
    if missing then
        return {
            ok = false,
            reason = "templates_pending",
            detail = missing,
            war_id = war_id,
            spot_id = spot_id,
            quest_name = quest_name,
            expected_max_ap = expected_max_ap,
        }
    end
    return {
        ok = false,
        reason = "calibration_pending",
        detail = "白纸化地球选关/风暴罐消耗弹窗适配待实机校准",
        war_id = war_id,
        spot_id = spot_id,
        quest_name = quest_name,
        expected_max_ap = expected_max_ap,
    }
end

--- 白纸化地球战斗外层循环骨架：
--- map_nav（Atlas 白纸化地球覆写）→ 风暴罐预算门控 → quest_prep.run_quest_battle
--- → settle（可选满羁绊守卫）→ 下一场重新导航。
function M.run_ordeal_call_battle_loop(opts, readiness, adapters, bond_guard)
    opts = opts or {}
    readiness = readiness or {}
    adapters = type(adapters) == "table" and adapters or {}
    local apples_left = opts.apples or 0
    local done = 0
    while Svc.cancelled() == 0 and (opts.runs == 0 or done < opts.runs) do
        local nav = map_nav.navigate_to_quest({
            war_id = readiness.war_id,
            quest_id = (opts.quest_id or 0) > 0 and opts.quest_id or nil,
            spot_id = (readiness.spot_id or 0) > 0 and readiness.spot_id or nil,
            spot_name = (opts.spot_name ~= nil and opts.spot_name ~= "") and opts.spot_name or nil,
            quest_name = (readiness.quest_name ~= nil and readiness.quest_name ~= "")
                and readiness.quest_name or nil,
            expected_max_ap = readiness.expected_max_ap,
        })
        if nav == "unavailable" then
            return {
                ok = false,
                outcome = "unavailable",
                battles_done = done,
                reason = "ordeal_nav_unavailable",
            }
        end
        if nav == "cancelled" then
            return { ok = true, outcome = "cancelled", battles_done = done }
        end
        if nav ~= "arrived" then
            return {
                ok = false,
                outcome = "failed",
                battles_done = done,
                reason = "ordeal_nav_" .. tostring(nav),
            }
        end

        local probe_fn = adapters.probe_pod
        local pod = nil
        if type(probe_fn) == "function" then pod = probe_fn(opts) end
        if type(pod) ~= "table" or pod.ok ~= true then
            return {
                ok = false,
                outcome = "failed",
                battles_done = done,
                reason = (type(pod) == "table" and pod.reason) or "pod_probe_failed",
            }
        end
        local remaining = opts.runs == 0 and 0 or (opts.runs - done)
        local plan = storm_pod.plan_budget({
            held = pod.pod_count,
            cost = pod.pod_cost,
            policy = opts.pod_policy,
            min_pods = opts.min_pods,
            reserve_pods = opts.reserve_pods,
            requested_runs = remaining,
        })
        local held_label = pod.pod_count == nil and "未知" or tostring(pod.pod_count)
        if plan.skip then
            host.log("info", string.format(
                "ordeal_call: 风暴罐策略跳过 reason=%s held=%s cost=%s",
                tostring(plan.reason), held_label, tostring(pod.pod_cost)))
            return {
                ok = true,
                outcome = "skipped",
                battles_done = done,
                reason = plan.reason,
                pod_plan = plan,
            }
        end
        if opts.dry_run then
            host.log("info", string.format(
                "ordeal_call: dry_run held=%s cost=%s allowedRuns=%s reason=%s",
                held_label, tostring(pod.pod_cost), tostring(plan.allowed_runs), tostring(plan.reason)))
            return {
                ok = true,
                outcome = "dry_run",
                battles_done = done,
                pod_plan = plan,
            }
        end

        local br = quest_prep.run_quest_battle({
            quest_title = (opts.quest_title ~= nil and opts.quest_title ~= "" and opts.quest_title)
                or readiness.quest_name,
            strategy = opts.strategy,
            battle_profile = opts.battle_profile,
            max_turn = opts.max_turn,
            config = opts.config,
            plan = opts.plan,
            preset = opts.battle_preset,
            skills = opts.skills,
            support_template = opts.support_template,
            apples = apples_left,
            apple_kind = opts.apple_kind,
            formation_mode = opts.formation_mode,
            formation_id = opts.formation_id,
            formation_fallback_auto = opts.formation_fallback_auto,
            formation_fallback_builtin = opts.formation_fallback_builtin,
        })
        if type(br) ~= "table" then
            return {
                ok = false,
                outcome = "failed",
                battles_done = done,
                reason = "battle_invalid_result",
                pod_plan = plan,
            }
        end
        apples_left = br.apples_left
        if br.outcome == "ap_empty" then
            return { ok = true, outcome = "ap_empty", battles_done = done, pod_plan = plan }
        end
        if br.outcome == "cancelled" then
            return { ok = true, outcome = "cancelled", battles_done = done, pod_plan = plan }
        end
        if br.outcome ~= "won" then
            return {
                ok = false,
                outcome = "failed",
                battles_done = done,
                reason = "battle_" .. tostring(br.outcome),
                pod_plan = plan,
            }
        end
        done = done + 1

        local settle_res = settle.advance_settlement({
            timeout_ms = opts.settle_ms,
            done_label = "白纸化地球关卡列表/主界面",
            is_done_page = function()
                return screen.is_main_interface()
                    or match_found("map/quest_enter", 0.04, QUEST_ENTER_DONE_ROI)
            end,
            is_non_settle_page = function()
                return screen.is_main_interface()
                    or match_found("attack", 0.05, M.ROI.attack_btn)
            end,
            before_advance = bond_guard,
        })
        if settle_res == "stopped" then
            return {
                ok = true,
                outcome = "stopped",
                battles_done = done,
                reason = "bond_stop",
                pod_plan = plan,
            }
        end
    end
    if Svc.cancelled() ~= 0 then
        return { ok = true, outcome = "cancelled", battles_done = done }
    end
    return { ok = true, outcome = "completed", battles_done = done }
end

--- 骨架入口：只做只读预检，未实机校准前不执行任何导航/战斗点击。
function M.run_ordeal_call(opts, adapters, bond_guard)
    opts = opts or {}
    host.log("info", string.format(
        "ordeal_call: war_id=%s quest_id=%s spot_id=%s spot_name=\"%s\" quest_title=\"%s\" runs=%s pod_policy=%s min_pods=%s reserve_pods=%s apples=%s dry_run=%s",
        tostring(opts.war_id),
        tostring(opts.quest_id),
        tostring(opts.spot_id),
        tostring(opts.spot_name),
        tostring(opts.quest_title),
        tostring(opts.runs),
        tostring(opts.pod_policy),
        tostring(opts.min_pods),
        tostring(opts.reserve_pods),
        tostring(opts.apples),
        tostring(opts.dry_run)))
    local ready = M.probe_ordeal_call_readiness(opts)
    if not ready.ok then
        if ready.reason == "templates_pending" then
            host.log("warn", "ordeal_call: 白纸化地球模板预检未通过（待实机采集 ordeal_call/ 与 storm_pod/ 模板，fail-closed）："
                .. tostring(ready.detail or ""))
            return {
                ok = false,
                outcome = "pending_templates",
                battles_done = 0,
                reason = ready.detail,
            }
        end
        if ready.reason == "calibration_pending" then
            host.log("warn", "ordeal_call: "
                .. tostring(ready.detail or "白纸化地球适配器待实机校准")
                .. "，骨架阶段不点击")
            return {
                ok = false,
                outcome = "pending_calibration",
                battles_done = 0,
                reason = ready.detail,
            }
        end
        if ready.reason == "spot_override_pending" then
            return {
                ok = false,
                outcome = "unavailable",
                battles_done = 0,
                reason = ready.detail,
            }
        end
        return {
            ok = false,
            outcome = "failed",
            battles_done = 0,
            reason = ready.detail,
        }
    end
    return M.run_ordeal_call_battle_loop(opts, ready, adapters, bond_guard)
end

return M
