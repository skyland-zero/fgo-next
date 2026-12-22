-- 通用活动流程（Lua 版，平移 flows/_shared/event_quest.ts）。
-- - 活动入口/任务页/选关识别等实机模板与适配器待按当期活动校准；
-- - 战斗复用 shared/quest_prep.lua → Zig fgo.battle-once，战后复用 shared/settle.lua；
-- - 不自动进活动商店兑换、不消耗活动货币；只允许识别明确的「领取」按钮。
-- 使用方 meta.lua 的 templates 除共享依赖外需包含 "event_quest/"。

local host = require("shared.host")
local opts_mod = require("shared.opts")
local shop_plan = require("shared.shop_plan")
local quest_prep = require("shared.quest_prep")
local screen = require("shared.screen")
local settle = require("shared.settle")

local M = {}

M.PRESETS = { "generic", "hell_trial", "raid" }

M.TMPL = {
    entry_anchor = "event_quest/entry_anchor",
    page_anchor = "event_quest/page_anchor",
    mission_entry = "event_quest/mission_entry",
    claim_button = "event_quest/claim_button",
    claim_all_button = "event_quest/claim_all_button",
    quest_locked = "event_quest/quest_locked",
}

M.ROI = {
    probe = { x = 80, y = 60, w = 1120, h = 600 },
    attack_btn = { x = 1155, y = 635, w = 55, h = 47 },
}

M.TH = { ui = 0.08 }

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function match_found(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then error(tostring(err), 0) end
    return hit ~= nil and hit.found == true
end

--- 解析活动流程选项（对应 parseEventQuestOptions）。
function M.parse_options(raw)
    if type(raw) ~= "table" then raw = {} end
    local shop_items_text = opts_mod.as_str(raw.shop_items, "")
    local shop_parsed = shop_plan.parse_purchase_rules(shop_items_text)
    local rules = {}
    for i, r in ipairs(shop_parsed.rules or {}) do
        rules[i] = { key = r.key, max_quantity = r.max_quantity }
    end
    local errors = {}
    for i, e in ipairs(shop_parsed.errors or {}) do
        errors[i] = e
    end
    return {
        event_preset = opts_mod.as_enum(raw.event_preset, M.PRESETS, "generic"),
        quest_id = math.max(0, opts_mod.as_int(raw.quest_id, 0)),
        quest_title = trim(opts_mod.as_str(raw.quest_title, "")),
        runs = math.max(0, opts_mod.as_int(raw.runs, 1)),
        apples = math.max(0, opts_mod.as_int(raw.apples, 0)),
        apple_kind = opts_mod.as_int(raw.apple_kind, 0),
        claim_event_missions = opts_mod.as_bool(raw.claim_event_missions, true),
        claim_reward_board = opts_mod.as_bool(raw.claim_reward_board, true),
        claim_event_shop = opts_mod.as_bool(raw.claim_event_shop, false),
        shop_items_text = shop_items_text,
        shop_rules = rules,
        shop_rule_errors = errors,
        max_shop_currency = math.max(0, opts_mod.as_int(raw.max_shop_currency, 0)),
        reserve_currency = math.max(0, opts_mod.as_int(raw.reserve_currency, 0)),
        shop_dry_run = opts_mod.as_bool(raw.shop_dry_run, true),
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

--- 只读预检：目标参数 + 活动页锚点模板；缺模板 fail-closed，不点击。
function M.probe_event_quest(opts)
    opts = opts or {}
    local quest_id = opts.quest_id or 0
    local quest_title = opts.quest_title or ""
    if quest_id <= 0 and quest_title == "" then
        return {
            ok = false,
            reason = "missing_target",
            detail = "需提供 quest_id 或 quest_title 以定位活动关卡",
        }
    end
    local ok, err = pcall(function()
        local rok, rerr = host.refresh()
        if not rok then error(tostring(rerr), 0) end
        local _hit, merr = host.match(M.TMPL.page_anchor, M.TH.ui, M.ROI.probe)
        if merr then error(tostring(merr), 0) end
        return true
    end)
    if not ok then
        return { ok = false, reason = "templates_pending", detail = tostring(err) }
    end
    return {
        ok = false,
        reason = "calibration_pending",
        detail = "活动入口/任务页/活动选关适配器待按当期活动实机校准",
    }
end

local function event_page_visible()
    local ok, res = pcall(function()
        local hit, err = host.match(M.TMPL.page_anchor, M.TH.ui, M.ROI.probe)
        if err then error(tostring(err), 0) end
        return hit ~= nil and hit.found == true
    end)
    return ok and res == true
end

--- 活动战斗外层循环骨架：
--- 活动选关适配器 → quest_prep.run_quest_battle → settle（可选满羁绊守卫）→ 领活动任务。
--- 当前不走活动商店兑换（仅显式 claim_event_shop=true 且非 dry_run 时交适配器）。
function M.run_event_quest_battle_loop(opts, adapters, bond_guard)
    opts = opts or {}
    adapters = type(adapters) == "table" and adapters or {}
    local apples_left = opts.apples or 0
    local done = 0
    while Svc.cancelled() == 0 and (opts.runs == 0 or done < opts.runs) do
        local open_fn = adapters.open_or_select_quest
        local selected = false
        if type(open_fn) == "function" then selected = open_fn(opts) end
        if not selected then
            return {
                ok = false,
                outcome = "failed",
                battles_done = done,
                reason = "event_quest_select_failed",
            }
        end

        local br = quest_prep.run_quest_battle({
            quest_title = opts.quest_title,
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
            }
        end
        apples_left = br.apples_left
        if br.outcome == "ap_empty" then
            return { ok = true, outcome = "ap_empty", battles_done = done }
        end
        if br.outcome == "cancelled" then
            return { ok = true, outcome = "cancelled", battles_done = done }
        end
        if br.outcome ~= "won" then
            return {
                ok = false,
                outcome = "failed",
                battles_done = done,
                reason = "battle_" .. tostring(br.outcome),
            }
        end
        done = done + 1

        local settle_res = settle.advance_settlement({
            timeout_ms = opts.settle_ms,
            done_label = "活动关卡列表/主界面",
            is_done_page = function()
                return screen.is_main_interface() or event_page_visible()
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
            }
        end

        if opts.claim_event_missions then
            local claim_fn = adapters.claim_event_missions
            local claimed = false
            if type(claim_fn) == "function" then claimed = claim_fn(opts) end
            if not claimed then
                host.log("warn", "event_quest: 活动任务领取未执行/未识别到可领按钮，继续后续战斗")
            end
        end
        if opts.claim_reward_board then
            local reward_fn = adapters.claim_reward_board
            local claimed = false
            if type(reward_fn) == "function" then claimed = reward_fn(opts) end
            if not claimed then
                host.log("warn", "event_quest: 活动点数/奖励阶梯领取未执行/未识别到可领按钮，继续后续战斗")
            end
        end
    end

    if Svc.cancelled() ~= 0 then
        return { ok = true, outcome = "cancelled", battles_done = done }
    end

    if opts.claim_event_shop then
        local rule_errors = opts.shop_rule_errors or {}
        if #rule_errors > 0 then
            return {
                ok = false,
                outcome = "failed",
                battles_done = done,
                reason = "shop_rules_invalid:" .. table.concat(rule_errors, ";"),
            }
        end
        local shop_rules = opts.shop_rules or {}
        if #shop_rules == 0 then
            return {
                ok = false,
                outcome = "failed",
                battles_done = done,
                reason = "event_shop_empty_whitelist",
            }
        end
        if opts.shop_dry_run then
            local rule_parts = {}
            for _, r in ipairs(shop_rules) do
                rule_parts[#rule_parts + 1] = tostring(r.key) .. ":" .. tostring(r.max_quantity)
            end
            host.log("info", string.format(
                "event_quest: shop dry_run（活动白名单 %s；max_shop_currency=%s reserve_currency=%s），不执行兑换",
                table.concat(rule_parts, ","),
                tostring(opts.max_shop_currency),
                tostring(opts.reserve_currency)))
        else
            local shop_fn = adapters.run_event_shop
            local shop_ok = false
            if type(shop_fn) == "function" then shop_ok = shop_fn(opts) end
            if not shop_ok then
                return {
                    ok = false,
                    outcome = "failed",
                    battles_done = done,
                    reason = "event_shop_adapter_not_ready",
                }
            end
        end
    end
    return { ok = true, outcome = "completed", battles_done = done }
end

--- 骨架入口：只做预检，未完成实机校准前不执行任何点击。
function M.run_event_quest(opts)
    opts = opts or {}
    host.log("info", string.format(
        "event_quest: preset=%s quest_id=%s quest_title=\"%s\" runs=%s strategy=%s profile=%s apples=%s dry_run=%s",
        tostring(opts.event_preset),
        tostring(opts.quest_id),
        tostring(opts.quest_title),
        tostring(opts.runs),
        tostring(opts.strategy),
        tostring(opts.battle_profile),
        tostring(opts.apples),
        tostring(opts.dry_run)))
    local ready = M.probe_event_quest(opts)
    if not ready.ok then
        if ready.reason == "templates_pending" then
            host.log("warn", "event_quest: 活动模板预检未通过（待实机采集 event_quest/ 模板，fail-closed）："
                .. tostring(ready.detail or ""))
            return {
                ok = false,
                outcome = "pending_templates",
                battles_done = 0,
                reason = ready.detail,
            }
        end
        if ready.reason == "calibration_pending" then
            host.log("warn", "event_quest: "
                .. tostring(ready.detail or "活动适配器待实机校准")
                .. "，骨架阶段不点击")
            return {
                ok = false,
                outcome = "pending_calibration",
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
    return {
        ok = false,
        outcome = "pending_calibration",
        battles_done = 0,
        reason = ready.detail,
    }
end

return M
