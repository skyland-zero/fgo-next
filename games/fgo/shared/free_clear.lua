-- 0 AP 自由本多章连清（Lua 版，平移 flows/_shared/free_clear.ts）。
-- 流程：台账选关 → map_nav 导航（Atlas questId）→ 进本前 0 AP 硬门控 → quest_prep → Zig fgo.battle-once
--        → settle → 确认 CLEAR/奖励领取 → 写 first_clear_ledger.json → 下一关。
-- 缺 free_clear/ 模板或地图/标注未校准：非 dry_run 预检 fail-closed，不点击。

local host = require("shared.host")
local json = require("shared.json")
local opts_mod = require("shared.opts")
local map_nav = require("shared.map_nav")
local quest_prep = require("shared.quest_prep")
local screen = require("shared.screen")
local settle = require("shared.settle")
local plan = require("shared.free_clear_plan")

local M = {}

M.FREE_CLEAR_LEDGER_FILE = plan.LEDGER_FILE
M.LEDGER_FILE = plan.LEDGER_FILE

M.TMPL = {
    -- 关卡详情/列表锚点与 0 AP 标识、CLEAR/首通已领标识（待实机采集）。
    quest_detail_anchor = "free_clear/quest_detail_anchor",
    ap_zero_badge = "free_clear/ap_zero_badge",
    cleared_badge = "free_clear/cleared_badge",
    claim_button = "free_clear/claim_button",
}

M.ROI = {
    probe = { x = 80, y = 60, w = 1120, h = 600 },
    attack_btn = { x = 1155, y = 635, w = 55, h = 47 },
}

M.TH = {
    -- 待实机正/负样本对拍后校准（SQDIFF_NORMED）。
    ui = 0.08,
}

local function match_hit(name, threshold, roi)
    local hit, err = host.match(name, threshold, roi)
    if err then
        host.log("warn", "free_clear: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function iso_from_epoch_ms(ms)
    if type(ms) ~= "number" or ms ~= ms or ms == math.huge or ms == -math.huge then return nil end
    local total_s = math.floor(ms / 1000)
    local days = math.floor(total_s / 86400)
    local sec = total_s % 86400
    local hh = math.floor(sec / 3600)
    local mm = math.floor((sec % 3600) / 60)
    local ss = sec % 60
    -- civil_from_days (Howard Hinnant)
    local z = days + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp + (mp < 10 and 3 or -9)
    if m <= 2 then y = y + 1 end
    return string.format("%04d-%02d-%02dT%02d:%02d:%02d.000Z", y, m, d, hh, mm, ss)
end

local function load_ledger()
    local raw = host.read_data(M.LEDGER_FILE)
    if raw == nil or raw == false or raw == "" or type(raw) ~= "string" then
        return plan.create_empty_ledger()
    end
    local parsed = json.decode(raw)
    if parsed == nil then return plan.create_empty_ledger() end
    return plan.normalize_ledger(parsed)
end

local function save_ledger(ledger)
    local ok, err = host.write_data(M.LEDGER_FILE, json.encode(ledger))
    if not ok then
        host.log("error", "free_clear: 写入首通台账失败: " .. tostring(err))
        return false
    end
    return true
end

--- 解析任务选项（raw 为 start(cfg) 解码后的选项表）。
function M.parse_free_clear_options(raw)
    raw = raw or {}
    local chapters_text = opts_mod.as_str(raw.chapters, "all")
    local parsed = plan.parse_chapter_filter(chapters_text)
    return {
        chapters_text = chapters_text,
        chapter_keys = parsed.keys,
        chapter_errors = parsed.errors,
        max_battles = math.max(0, opts_mod.as_int(raw.max_battles, 10)),
        max_consecutive_non_zero_ap = math.max(1, opts_mod.as_int(raw.max_consecutive_nonzero_ap, 3)),
        dry_run = opts_mod.as_bool(raw.dry_run, false),
        strategy = opts_mod.as_str(raw.strategy, "auto"),
        battle_profile = opts_mod.as_str(raw.battle_profile, "fast"),
        max_turn = math.max(1, opts_mod.as_int(raw.max_turn, 40)),
        config = opts_mod.as_str(raw.config, ""),
        plan = opts_mod.as_str(raw.plan, ""),
        battle_preset = opts_mod.as_str(raw.battle_preset, ""),
        formation_mode = opts_mod.as_str(raw.formation_mode, "smart"),
        formation_id = opts_mod.as_str(raw.formation_id, "1"),
        formation_fallback_auto = opts_mod.as_bool(raw.formation_fallback_auto, false),
        formation_fallback_builtin = opts_mod.as_bool(raw.formation_fallback_builtin, false),
        settle_ms = math.max(10000, opts_mod.as_int(raw.settle_ms, 60000)),
    }
end

M.parse_options = M.parse_free_clear_options

--- 只读预检 free_clear/* 模板可加载；缺失返回错误文本。
function M.probe_free_clear_templates()
    local ok, err = host.refresh()
    if not ok then return tostring(err) end
    local names = {
        M.TMPL.quest_detail_anchor,
        M.TMPL.ap_zero_badge,
        M.TMPL.cleared_badge,
    }
    for _, name in ipairs(names) do
        local hit, merr = host.match(name, M.TH.ui, M.ROI.probe)
        if merr then return tostring(merr) end
        if not hit then return "match 返回空: " .. tostring(name) end
    end
    return nil
end

M.probe_templates = M.probe_free_clear_templates

--- 骨架战斗循环（适配层校准后启用）：
--- adapters: read_ap() -> number|nil, has_zero_ap_badge() -> bool,
---   confirm_first_clear_reward() -> bool。
function M.run_free_clear_battle_loop(opts, adapters, ledger)
    local skipped = {}
    local battles_done = 0
    local consecutive_nonzero = 0
    while Svc.cancelled() == 0 and (opts.max_battles == 0 or battles_done < opts.max_battles) do
        local next_item = plan.select_next(opts.chapter_keys, ledger, skipped)
        if next_item.kind == "done" then
            return {
                ok = true,
                outcome = "completed",
                battles_done = battles_done,
                skipped = #skipped,
                reason = next_item.reason,
            }
        end
        local q = next_item.quest
        local nav = map_nav.navigate_to_quest({
            quest_id = q.quest_id,
            quest_name = q.name,
            expected_max_ap = q.ap,
        })
        if nav == "cancelled" then
            return { ok = true, outcome = "cancelled", battles_done = battles_done, skipped = #skipped }
        end
        if nav == "unavailable" then
            skipped[#skipped + 1] = q.quest_id
            host.log(
                "warn",
                "free_clear: 关卡 " .. tostring(q.quest_id) .. "「" .. tostring(q.name) .. "」导航不可用，跳过"
            )
        elseif nav ~= "arrived" then
            return {
                ok = false,
                outcome = "failed",
                battles_done = battles_done,
                skipped = #skipped,
                reason = "nav_" .. tostring(nav),
            }
        else
            -- 进本前 0 AP 硬门控：AP 未识别暂停；非 0 跳过关卡并计入连续熔断。
            local ap = adapters.read_ap()
            local gate = plan.evaluate_ap_gate(ap)
            if gate.action == "pause" then
                return {
                    ok = false,
                    outcome = "paused",
                    battles_done = battles_done,
                    skipped = #skipped,
                    reason = gate.reason,
                }
            end
            if gate.action == "skip" or not adapters.has_zero_ap_badge() then
                skipped[#skipped + 1] = q.quest_id
                consecutive_nonzero = consecutive_nonzero + 1
                host.log(
                    "warn",
                    "free_clear: 关卡 "
                        .. tostring(q.quest_id)
                        .. "「"
                        .. tostring(q.name)
                        .. "」非 0 AP 或缺少 0 AP 标识，跳过（连续 "
                        .. tostring(consecutive_nonzero)
                        .. "）"
                )
                if plan.should_pause_on_consecutive_non_zero(consecutive_nonzero, opts.max_consecutive_non_zero_ap) then
                    return {
                        ok = false,
                        outcome = "paused",
                        battles_done = battles_done,
                        skipped = #skipped,
                        reason = "consecutive_nonzero_ap",
                    }
                end
            else
                consecutive_nonzero = 0

                local br = quest_prep.run_quest_battle({
                    quest_title = q.name,
                    strategy = opts.strategy,
                    battle_profile = opts.battle_profile,
                    max_turn = opts.max_turn,
                    config = opts.config,
                    plan = opts.plan,
                    preset = opts.battle_preset,
                    apples = 0, -- 0 AP 连清严禁吃苹果
                    formation_mode = opts.formation_mode,
                    formation_id = opts.formation_id,
                    formation_fallback_auto = opts.formation_fallback_auto,
                    formation_fallback_builtin = opts.formation_fallback_builtin,
                })
                if br.outcome == "cancelled" then
                    return { ok = true, outcome = "cancelled", battles_done = battles_done, skipped = #skipped }
                end
                if br.outcome ~= "won" then
                    return {
                        ok = false,
                        outcome = "failed",
                        battles_done = battles_done,
                        skipped = #skipped,
                        reason = "battle_" .. tostring(br.outcome),
                    }
                end
                battles_done = battles_done + 1
                local settle_res = settle.advance_settlement({
                    timeout_ms = opts.settle_ms,
                    done_label = "自由关列表/主界面",
                    is_done_page = function() return screen.is_main_interface() end,
                    is_non_settle_page = function()
                        if screen.is_main_interface() then return true end
                        return match_hit("attack", 0.05, M.ROI.attack_btn) ~= nil
                    end,
                })
                if settle_res == "stopped" then
                    return {
                        ok = false,
                        outcome = "failed",
                        battles_done = battles_done,
                        skipped = #skipped,
                        reason = "settle_stopped",
                    }
                end
                if not adapters.confirm_first_clear_reward() then
                    return {
                        ok = false,
                        outcome = "failed",
                        battles_done = battles_done,
                        skipped = #skipped,
                        reason = "reward_confirm_missing",
                    }
                end
                ledger = plan.mark_quest_first_cleared(ledger, q.quest_id, iso_from_epoch_ms(host.now_ms()))
                if not save_ledger(ledger) then
                    return {
                        ok = false,
                        outcome = "failed",
                        battles_done = battles_done,
                        skipped = #skipped,
                        reason = "ledger_write_failed",
                    }
                end
                host.log(
                    "info",
                    "free_clear: 已完成首通 quest=" .. tostring(q.quest_id) .. "「" .. tostring(q.name) .. "」"
                )
            end
        end
    end
    if Svc.cancelled() ~= 0 then
        return { ok = true, outcome = "cancelled", battles_done = battles_done, skipped = #skipped }
    end
    return { ok = true, outcome = "completed", battles_done = battles_done, skipped = #skipped }
end

M.run_battle_loop = M.run_free_clear_battle_loop

--- 骨架入口：校验配置 + 台账/队列预检；非 dry_run 缺模板 fail-closed，模板存在但适配未校准仍需后续接入。
function M.run_free_clear(opts)
    host.log(
        "info",
        string.format(
            "free_clear: chapters=\"%s\" parsed=%s max_battles=%d max_consecutive_nonzero_ap=%d dry_run=%s",
            tostring(opts.chapters_text),
            #opts.chapter_keys > 0 and table.concat(opts.chapter_keys, ",") or "(none)",
            opts.max_battles,
            opts.max_consecutive_non_zero_ap,
            tostring(opts.dry_run)
        )
    )
    if #opts.chapter_errors > 0 then
        local reason = table.concat(opts.chapter_errors, "; ")
        host.log("error", "free_clear: 配置错误: " .. reason)
        return { ok = false, outcome = "invalid_config", battles_done = 0, skipped = 0, reason = reason }
    end
    if #opts.chapter_keys == 0 then
        return {
            ok = false,
            outcome = "invalid_config",
            battles_done = 0,
            skipped = 0,
            reason = "章节筛选为空",
        }
    end
    local ledger = load_ledger()
    local summary = plan.summarize(opts.chapter_keys, ledger)
    host.log(
        "info",
        string.format(
            "free_clear: 队列 %d 关，台账已清 %d，剩余 %d（涉及 %d 章）；离线表共 %d 章",
            summary.total_quests,
            summary.total_quests - summary.remaining_quests,
            summary.remaining_quests,
            summary.chapters_remaining,
            #plan.CHAPTERS
        )
    )

    local missing = M.probe_free_clear_templates()
    if opts.dry_run then
        if missing then
            host.log(
                "info",
                "free_clear: dry_run（free_clear/ 模板待实机采集，仅校验配置与台账，不点击）：" .. tostring(missing)
            )
        else
            local next_item = plan.select_next(opts.chapter_keys, ledger, {})
            if next_item.kind == "quest" then
                local ap_text = next_item.quest.ap == nil and "?" or tostring(next_item.quest.ap)
                host.log(
                    "info",
                    string.format(
                        "free_clear: dry_run 下一个目标 chapter=%s quest=%s「%s」ap=%s",
                        tostring(next_item.chapter),
                        tostring(next_item.quest.quest_id),
                        tostring(next_item.quest.name),
                        ap_text
                    )
                )
            else
                host.log(
                    "info",
                    string.format("free_clear: dry_run 无可清关卡（%s）", tostring(next_item.reason))
                )
            end
        end
        return { ok = true, outcome = "dry_run", battles_done = 0, skipped = 0 }
    end
    if missing then
        host.log(
            "warn",
            "free_clear: 模板预检未通过（free_clear/* 待实机采集，fail-closed，不点击）：" .. tostring(missing)
        )
        return {
            ok = false,
            outcome = "pending_templates",
            battles_done = 0,
            skipped = 0,
            reason = missing,
        }
    end
    host.log(
        "warn",
        "free_clear: 模板预检通过，但 0 AP 读取/奖励确认与多章导航适配层尚未实机校准，骨架阶段不点击"
    )
    return {
        ok = false,
        outcome = "pending_calibration",
        battles_done = 0,
        skipped = 0,
        reason = "free_clear 0 AP/奖励确认适配层待实机校准",
    }
end

M.run = M.run_free_clear
M._is_ledger_done = plan.is_quest_first_cleared

return M
