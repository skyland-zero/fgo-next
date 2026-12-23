-- FGO 通用战后结算推进（平移 flows/_shared/settle.ts）。
-- 使用方 meta.lua templates 需包含："settle/", "popup/", "enhance/", "battle/是"。

local host = require("shared.host")
local popup = require("shared.popup")

local M = {}

M.ROI = {
    continue_title = { x = 0, y = 0, w = 1280, h = 200 },
    continue_close = { x = 250, y = 530, w = 350, h = 120 },
    friend_end = { x = 160, y = 570, w = 345, h = 95 },
    dialog_close = { x = 450, y = 500, w = 400, h = 150 },
    tap_hint = { x = 350, y = 580, w = 580, h = 120 },
    tap_hint_narrow = { x = 489, y = 600, w = 306, h = 110 },
    up_title = { x = 470, y = 50, w = 570, h = 160 },
    loot_title = { x = 0, y = 20, w = 900, h = 100 },
    next_step = { x = 950, y = 580, w = 300, h = 120 },
    result_title = { x = 500, y = 20, w = 300, h = 100 },
    reward_title_left = { x = 150, y = 40, w = 450, h = 150 },
    reward_title_right = { x = 680, y = 40, w = 470, h = 150 },
    skill_power_title = { x = 540, y = 120, w = 540, h = 120 },
    dark_check = { x = 80, y = 80, w = 1120, h = 560 },
}

M.TH = {
    settle_title = 0.15,
    settle_hint = 0.10,
    settle_up = 0.10,
    strict_title = 0.02,
    loot = 0.15,
    next_step = 0.18,
    dialog_close = 0.15,
    result_title = 0.08,
    reward_title = 0.06,
    skill_power_title = 0.02,
}

local function find(name, th, roi)
    local h = host.match(name, th, roi)
    if h and h.found then return h end
    return nil
end

local function tap_match(name, th, roi)
    local h = host.match_tap(name, th, roi)
    return h ~= nil and h ~= false
end

function M.has_settle_title()
    if find("settle/result_title_text", M.TH.result_title, M.ROI.result_title) then return true end
    if find("settle/loot_title", M.TH.loot, M.ROI.loot_title) then return true end
    if find("settle/continue_title", M.TH.settle_title, M.ROI.continue_title) then return true end
    if find("settle/quest_done_title", M.TH.strict_title, M.ROI.reward_title_left) then return true end
    if find("settle/reward_got_title", M.TH.strict_title, M.ROI.reward_title_right) then return true end
    if find("settle/skill_power_up_title", M.TH.skill_power_title, M.ROI.skill_power_title) then return true end
    if find("settle/bond_level_up_title", M.TH.strict_title, M.ROI.up_title) then return true end
    if find("settle/level_up_title", M.TH.strict_title, M.ROI.up_title) then return true end
    return false
end

function M.has_settle_tap_hint(is_non_settle_page)
    if is_non_settle_page and is_non_settle_page() then return false end
    return find("settle/tap_hint_core", M.TH.settle_hint, M.ROI.tap_hint_narrow) ~= nil
end

function M.is_settle_like(is_non_settle_page)
    if M.has_settle_tap_hint(is_non_settle_page) then return true end
    if is_non_settle_page and is_non_settle_page() then return false end
    return M.has_settle_title()
end

--- advance_settlement(opts): opts.is_done_page(), opts.is_non_settle_page(),
-- opts.detect_unexpected_screen?(), opts.before_advance?(), timeout_ms?, max_idle_ticks?, done_label?
function M.advance_settlement(opts)
    local timeout_ms = opts.timeout_ms or 90000
    local max_idle_ticks = opts.max_idle_ticks or 160
    local done_label = opts.done_label or "目标列表"
    local deadline = Svc.now_ms() + timeout_ms
    local idle = 0
    local title_only_ticks = 0
    local is_non_settle = opts.is_non_settle_page or function() return false end

    -- Lua 5.1/LuaJIT 兼容：不使用 goto，以内部函数 + return 模拟 continue。
    local function tick_else_branch()
        -- 0) 额外流程处理（例如战后剧情跳过/确认）：返回 "handled" 表示本轮已点击。
        if opts.extra_tick then
            if opts.extra_tick() == "handled" then
                idle = 0
                return
            end
        end
        -- 1) 连续出击对话框 -> 关闭（不连续）
        if find("settle/continue_title", M.TH.settle_title, M.ROI.continue_title) then
            if tap_match("settle/continue_close", M.TH.settle_title, M.ROI.continue_close) then
                Svc.sleep(180)
                return
            end
        end
        -- 2) 好友申请弹窗 -> 结束
        if tap_match("popup/friend_end_text", M.TH.settle_hint, M.ROI.friend_end) then
            Svc.sleep(180)
            return
        end
        -- 3) 战利品/奖励详情弹窗 -> 关闭
        if tap_match("settle/dialog_close", M.TH.dialog_close, M.ROI.dialog_close) then
            Svc.sleep(150)
            return
        end
        -- 4) 底部「请点击游戏界面」提示
        if M.has_settle_tap_hint(is_non_settle) then
            if tap_match("settle/tap_hint_core", M.TH.settle_hint, M.ROI.tap_hint) then
                Svc.sleep(160)
                return
            end
        end
        -- 5) 战利品页 -> 下一步
        local loot_matched = find("settle/loot_title", M.TH.loot, M.ROI.loot_title) ~= nil
        if loot_matched or not is_non_settle() then
            if tap_match("settle/next_step_text", M.TH.settle_hint, M.ROI.next_step)
                or tap_match("settle/next_step_text2", M.TH.settle_hint, M.ROI.next_step)
                or (loot_matched and tap_match("settle/next_step", M.TH.next_step, M.ROI.next_step)) then
                Svc.sleep(180)
                return
            end
        end
        -- 6) 牵绊/等级提升横幅
        local up = find("settle/bond_level_up_title", M.TH.settle_up, M.ROI.up_title)
            or find("settle/level_up_title", M.TH.settle_up, M.ROI.up_title)
        if up then
            title_only_ticks = title_only_ticks + 1
            if title_only_ticks >= 4 then
                Act.tap_detected(up.tok)
                title_only_ticks = 0
                Svc.sleep(250)
                return
            end
        end
        -- 7) 任务完成/获得报酬/战斗结果标题
        local title = find("settle/result_title_text", M.TH.result_title, M.ROI.result_title)
            or find("settle/quest_done_title", M.TH.reward_title, M.ROI.reward_title_left)
            or find("settle/reward_got_title", M.TH.reward_title, M.ROI.reward_title_right)
        if title then
            title_only_ticks = title_only_ticks + 1
            if title_only_ticks >= 8 then
                Act.tap_detected(title.tok)
                title_only_ticks = 0
                Svc.sleep(350)
                return
            end
        elseif not up then
            title_only_ticks = 0
        end
        -- 8) 通用关闭/确认弹窗
        local close = popup.find_center_close({
            include_continue_close = false,
            include_left_close = true,
            include_confirm_text = true,
        })
        if close then
            Act.tap_detected(close.tok)
            Svc.sleep(300)
            return
        end
        if popup.tap_confirm_yes() then
            Svc.sleep(350)
            return
        end
        -- 暗/白过场帧不累计空转
        local stats = host.image_stats(M.ROI.dark_check)
        if stats and not M.has_settle_title() and not M.has_settle_tap_hint(is_non_settle)
            and (stats.mean_luma < 60 or stats.mean_luma > 246) then
            Svc.sleep(250)
            return
        end
        if not M.is_settle_like(is_non_settle) then
            idle = idle + 1
            if idle % 32 == 0 then
                host.log("warn", "结算等待 " .. idle .. " 轮无可推进证据")
            end
            if idle >= max_idle_ticks then
                host.log("warn", "结算连续 " .. max_idle_ticks .. " 轮无可推进证据（fail-closed 保留现场）")
                error("战后结算停滞：连续 " .. max_idle_ticks .. " 轮未找到可推进的结算证据")
            end
        end
        Svc.sleep(280)
    end

    while Svc.now_ms() < deadline do
        if Svc.cancelled() ~= 0 then error("flow cancelled") end
        host.refresh()

        if opts.is_done_page and opts.is_done_page() then
            host.log("info", "结算完成，已确认回到" .. done_label)
            return "done"
        end
        if opts.detect_unexpected_screen then
            local unexpected = opts.detect_unexpected_screen()
            if unexpected then
                error("战后结算过程中出现非结算界面: " .. tostring(unexpected) .. "（fail-closed 保留现场）")
            end
        end
        if opts.before_advance and opts.before_advance() == "stop" then
            host.log("info", "结算推进被流程守卫停止（保留现场，不继续点击）")
            return "stopped"
        end

        -- 0) 技能强化奖励插页优先推进
        local reward_banner = find("settle/skill_power_up_title", M.TH.skill_power_title, M.ROI.skill_power_title)
        if reward_banner then
            local hint = find("settle/tap_hint_core", M.TH.settle_hint, M.ROI.tap_hint)
            if hint then
                Act.tap_detected(hint.tok)
                Svc.sleep(220)
            else
                Act.tap_detected(reward_banner.tok)
                Svc.sleep(260)
            end
            idle = 0
        else
            tick_else_branch()
        end
    end
    error("战后结算超时，未确认返回" .. done_label)
end

return M
