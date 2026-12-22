-- FGO 每周御主任务自动规划与执行（Lua 版，平移 flows/_shared/weekly_missions.ts）。
-- 规则：账号进度无需手填，遇到未开放/不可导航关卡自动加入黑名单并重规划；
-- 默认 apples=0（绝不吃苹果），支持可选 max_ap_budget。

local host = require("shared.host")
local map_nav = require("shared.map_nav")
local mission_claim = require("shared.mission_claim")
local mission_planner = require("shared.mission_planner")
local screen = require("shared.screen")
local settle = require("shared.settle")
local quest_prep = require("shared.quest_prep")

local M = {}

local SUPPORT_HEADER_ROI = { x = 900, y = 0, w = 380, h = 95 }
local MAP_QUEST_ENTER_ROI = { x = 850, y = 120, w = 420, h = 180 }

local function cancelled()
    return Svc.cancelled() ~= 0
end

local function copy_array(src)
    local out = {}
    for i = 1, #(src or {}) do out[i] = src[i] end
    return out
end

local function match_hit(name, threshold, roi)
    local hit, err = host.match(name, threshold, roi)
    if err then
        host.log("warn", "weekly_missions: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function is_non_settle_after_battle()
    if screen.is_main_interface() then return true end
    if mission_claim.is_mission_page() then return true end
    return match_hit("support/header_select", 0.05, SUPPORT_HEADER_ROI) ~= nil
end

local function last_name_segment(name)
    local s = tostring(name or "")
    local pos = 1
    local needle = "·"
    local nlen = #needle
    while true do
        local p = string.find(s, needle, pos, true)
        if not p then break end
        pos = p + nlen
    end
    return string.sub(s, pos)
end

local function run_one_quest_battle(quest_title, opts)
    local strategy = opts.strategy
    if strategy == nil or strategy == false or strategy == "" then strategy = "auto" end
    local max_turn = opts.max_turn
    if max_turn == nil then max_turn = 40 end
    local br = quest_prep.run_quest_battle({
        quest_title = quest_title,
        strategy = strategy,
        max_turn = max_turn,
        apples = 0,
        formation_mode = opts.formation_mode,
        formation_id = opts.formation_id,
    })
    if not br or br.outcome ~= "won" then
        error("weekly_missions: 战前准备/战斗未完成 (" .. tostring(br and br.outcome) .. ")")
    end
    settle.advance_settlement({
        is_done_page = function()
            if screen.is_main_interface() then return true end
            return match_hit("map/quest_enter", 0.04, MAP_QUEST_ENTER_ROI) ~= nil
        end,
        is_non_settle_page = is_non_settle_after_battle,
        done_label = "主界面/关卡界面",
        timeout_ms = 90000,
    })
end

--- 执行每周/每日御主任务最小 AP 规划与刷本。
--- opts（snake_case）：dry_run, max_replan_skips, max_ap_budget, formation_mode,
---   formation_id, strategy, max_turn。
function M.run_weekly_missions(opts)
    opts = opts or {}
    local dry_run = opts.dry_run == true
    local max_skips = math.max(0, tonumber(opts.max_replan_skips) or 20)
    local max_ap_budget = math.max(0, tonumber(opts.max_ap_budget) or 0)

    local read = mission_claim.read_daily_and_weekly_missions()
    if not read or not read.ok then
        return {
            ok = false,
            battles_done = 0,
            estimated_ap_spent = 0,
            daily_snapshot = {},
            weekly_snapshot = {},
            reason = (read and read.reason) or "read_missions_failed",
        }
    end

    local daily = copy_array(read.daily)
    local weekly = copy_array(read.weekly)
    local excluded = {}
    local skip_count = 0
    local battles_done = 0
    local estimated_ap_spent = 0

    local function cancelled_result()
        return {
            ok = false,
            battles_done = battles_done,
            estimated_ap_spent = estimated_ap_spent,
            daily_snapshot = copy_array(daily),
            weekly_snapshot = copy_array(weekly),
            reason = "cancelled",
        }
    end

    for _round = 1, 3 do
        if cancelled() then return cancelled_result() end

        local plan = mission_planner.plan_weekly_missions(weekly, { excluded_quest_ids = excluded })
        host.log(
            "info",
            string.format(
                "weekly_missions: 规划 %d 关，预计 %s AP，搜索 %s 节点，未纳入 %d 条",
                #plan.items,
                tostring(plan.total_ap),
                tostring(plan.search_nodes),
                #plan.unsolvable
            )
        )
        for _, it in ipairs(plan.items) do
            host.log(
                "info",
                string.format(
                    "  [计划] %s %s x%d (%s AP)",
                    tostring(it.quest.pl),
                    tostring(it.quest.n),
                    it.times,
                    tostring(it.total_ap)
                )
            )
        end
        for _, u in ipairs(plan.unsolvable) do
            host.log(
                "info",
                string.format("  [跳过] %s (%s)", tostring(u.mission.raw.desc), tostring(u.reason))
            )
        end
        if dry_run or #plan.items == 0 then break end

        local batch_battles = 0
        local need_replan = false
        local stop_reason = "none"

        -- 按规划一次性连续执行完本批关卡（同关连刷不退出任务页），避免每场往返任务栏。
        for _, item in ipairs(plan.items) do
            for _r = 1, item.times do
                if cancelled() then return cancelled_result() end
                if max_ap_budget > 0 and estimated_ap_spent + item.quest.ap > max_ap_budget then
                    host.log(
                        "info",
                        string.format(
                            "weekly_missions: 下一关 %s (%s AP) 超出剩余预算 %s AP，停止",
                            tostring(item.quest.n),
                            tostring(item.quest.ap),
                            tostring(max_ap_budget - estimated_ap_spent)
                        )
                    )
                    stop_reason = "budget"
                    break
                end

                local nav_res = map_nav.navigate_to_quest({
                    quest_id = item.quest.id,
                    chapter = item.quest.ch,
                    place = item.quest.pl,
                    quest_name = last_name_segment(item.quest.n),
                })
                if nav_res == "cancelled" then return cancelled_result() end
                if nav_res == "unavailable" then
                    excluded[item.quest.id] = true
                    skip_count = skip_count + 1
                    host.log(
                        "warn",
                        string.format(
                            "weekly_missions: 关卡 %s %s 未开放/不可达，拉黑并重规划 (%d/%d)",
                            tostring(item.quest.pl),
                            tostring(item.quest.n),
                            skip_count,
                            max_skips
                        )
                    )
                    if skip_count >= max_skips then
                        host.log("warn", "weekly_missions: 跳过关卡数达上限，结束本轮周常规划")
                        stop_reason = "skip_limit"
                    else
                        need_replan = true
                    end
                    break
                end
                if nav_res ~= "arrived" then
                    host.log(
                        "warn",
                        "weekly_missions: 导航 "
                            .. tostring(item.quest.pl)
                            .. " 失败（可能 AP 不足或界面异常），安全结束"
                    )
                    stop_reason = "nav_failed"
                    break
                end

                run_one_quest_battle(item.quest.n, opts)
                battles_done = battles_done + 1
                batch_battles = batch_battles + 1
                estimated_ap_spent = estimated_ap_spent + item.quest.ap
            end
            if stop_reason ~= "none" or need_replan then break end
        end

        if stop_reason ~= "none" then break end
        -- 本批尚未打任何本就遇到不可达关卡时，直接沿用当前快照重规划，不额外往返任务栏。
        if need_replan and batch_battles == 0 then
            -- 直接进入下一轮规划
        else
            -- 整批执行完（或中途打完若干场后需重规划）才回任务栏复核一次真实进度。
            local recheck = mission_claim.read_daily_and_weekly_missions()
            if not recheck or not recheck.ok then
                host.log("warn", "weekly_missions: 战后复核任务栏失败，安全结束周常循环")
                break
            end
            daily = copy_array(recheck.daily)
            weekly = copy_array(recheck.weekly)
        end
    end

    return {
        ok = true,
        battles_done = battles_done,
        estimated_ap_spent = estimated_ap_spent,
        daily_snapshot = daily,
        weekly_snapshot = weekly,
    }
end

-- 兼容 snake_case 别名（对应 TS runWeeklyMissions）。
M.run = M.run_weekly_missions

return M
