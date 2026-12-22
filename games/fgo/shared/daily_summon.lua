-- FGO 每日免费召唤（Lua 版，平移 flows/_shared/daily_summon.ts，零有偿石风险）。
-- 支持活动期多免费友情池、同池多次免费 10 连与多个免费单抽池（绕圈全扫，耗尽才切池）。
-- 免费路径严禁触碰 `summon/paid_1`；免费按钮阈值锁死 0.05，
-- 用于拒绝付费「召唤×10次」按钮对免费模板约 0.10 的误匹配（幂等核心）。
-- 所有点击均带同帧模板命中 token 证据（Act.tap_detected / host.tap_roi）；无证据不盲点。

local host = require("shared.host")
local screen = require("shared.screen")

local M = {}

local ROI = {
    entry = { x = 480, y = 490, w = 340, h = 220 },
    entry_wide = { x = 340, y = 440, w = 620, h = 280 },
    buttons = { x = 200, y = 460, w = 1080, h = 260 },
    title = { x = 600, y = 0, w = 300, h = 100 },
    banner_fp = { x = 260, y = 120, w = 760, h = 240 },
    story_badge = { x = 560, y = 450, w = 200, h = 110 },
    -- 剧情召唤蓝色「剧情」铭牌（2026-12-19 实机校准：x=696..896, y=278..322）。
    story_badge_pill = { x = 650, y = 245, w = 280, h = 100 },
    decide = { x = 700, y = 462, w = 330, h = 179 },
    result_buttons = { x = 620, y = 600, w = 400, h = 120 },
    result_enhance = { x = 300, y = 600, w = 320, h = 120 },
    -- 召唤演出推进安全区（顶部中央空白特效区，避开所有弹窗底部按钮；仅在 decided>0 且离开卡池/结果页时点击）。
    reveal_skip = { x = 560, y = 120, w = 160, h = 90 },
    back = { x = 0, y = 0, w = 300, h = 140 },
    storage_full = { x = 300, y = 180, w = 680, h = 360 },
    -- 切卡池左箭头（2026-12-19 实机校准：x=14..68, y=316..394）。
    prev_arrow = { x = 0, y = 280, w = 100, h = 140 },
}

local TH = {
    button = 0.05,
    entry_wide = 0.08,
    title = 0.10,
    decide = 0.15,
    back = 0.05,
    storage_full = 0.08,
    prev_arrow = 0.08,
    story_badge = 0.08,
}

local DISMISS_CENTER_ROI = { x = 450, y = 480, w = 380, h = 200 }
local EQUIP_STORAGE_FULL_ROI = { x = 400, y = 120, w = 480, h = 100 }

M.ROI = ROI
M.TH = TH

local function cancelled()
    return Svc.cancelled() ~= 0
end

local function now_ms()
    return Svc.now_ms()
end

local function refresh()
    local ok = host.refresh()
    return ok
end

local function match(name, threshold, roi)
    local hit, err = host.match(name, threshold, roi)
    if err then
        host.log("warn", "daily_summon: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function match_any(names, threshold, roi)
    local hit, err = host.match_any(names, threshold, roi)
    if err then
        host.log("warn", "daily_summon: match_any 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then
        host.log("warn", "daily_summon: 点击缺少识别证据 token")
        return false
    end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "daily_summon: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

local function make_summary(ok, outcome, fp_draws, single_draws, banners_scanned, reason)
    return {
        ok = ok,
        outcome = outcome,
        fp_draws = fp_draws,
        single_draws = single_draws,
        banners_scanned = banners_scanned,
        reason = reason,
    }
end

local function is_summon_main()
    if match("summon/back", TH.back, ROI.back) ~= nil then return false end
    return screen.is_main_interface()
end

local function is_summon_page()
    if match("summon/back", TH.back, ROI.back) ~= nil then return true end
    if match("fpsummon", TH.title, ROI.title) ~= nil then return true end
    if match("summon/story_badge", TH.story_badge, ROI.story_badge_pill) ~= nil then return true end
    if match("storysummon", TH.title, ROI.story_badge) ~= nil then return true end
    if match_any({ "summon/free_fp10", "summon/free_1", "summon/free_1_alt" }, TH.button, ROI.buttons) ~= nil then
        return true
    end
    return false
end

local function is_storage_full()
    return match("giftbox/礼物盒已满提示", TH.storage_full, ROI.storage_full) ~= nil
end

local function is_equip_storage_full()
    return match("grand/ce_full_title", 0.06, EQUIP_STORAGE_FULL_ROI) ~= nil
end

local function dismiss_storage_full_popup()
    local close = match("enhance/close_btn", 0.08, DISMISS_CENTER_ROI)
    if not close then close = match("popup/close_text", 0.15, DISMISS_CENTER_ROI) end
    if not close then close = match("enhance/close_btn", 0.08, ROI.storage_full) end
    if not close then close = match("popup/close_text", 0.15, ROI.storage_full) end
    if not close then return false end
    tap_hit(close)
    Svc.sleep(700)
    return true
end

local function is_result_page()
    if match("summon/result", TH.button, ROI.result_enhance) ~= nil then return true end
    if match_any({ "fpcontinue", "summonfinish" }, TH.button, ROI.result_buttons) ~= nil then return true end
    return false
end

local function is_stone_shortage()
    return match("summon/stone_shortage", TH.storage_full, ROI.storage_full) ~= nil
end

--- 抽卡结束返回主界面：严禁点击 summon/decide 或 fpcontinue（实机为「继续进行100次召唤」会消耗友情点！）。
function M.return_from_summon_to_main(max_steps)
    max_steps = max_steps or 10
    for _ = 1, max_steps do
        if cancelled() then break end
        refresh()
        if is_summon_main() then return true end
        if not screen.handle_network_error() then
            local back = match("summon/back", TH.back, ROI.back)
            if back then
                tap_hit(back)
                Svc.sleep(1000)
            else
                Svc.sleep(400)
            end
        end
    end
    refresh()
    return is_summon_main()
end

local function stop_for_storage_full(draws)
    host.log("warn", "daily_summon: 检测到仓库/礼物盒/礼装满提示，关闭弹窗并返回主界面（storage_full）")
    if is_equip_storage_full() or is_storage_full() then dismiss_storage_full_popup() end
    M.return_from_summon_to_main(8)
    return make_summary(false, "failed", draws.fp_draws or 0, draws.single_draws or 0, draws.banners_scanned or 0, "storage_full")
end

local function wait_main(timeout_ms)
    local deadline = now_ms() + timeout_ms
    while not cancelled() and now_ms() < deadline do
        refresh()
        if is_summon_main() then return true end
        if not screen.handle_network_error() then
            Svc.sleep(300)
        end
    end
    return false
end

--- 主界面 → MENU → 召唤页。
function M.open_summon_page()
    refresh()
    if not is_summon_main() then
        if not M.return_from_summon_to_main(6) and not wait_main(8000) then
            host.log("error", "daily_summon: 未能回到主界面（fail-closed）")
            return false
        end
    end
    local menu_hit = match("menu", screen.TH.menu, screen.ROI.main_menu)
    if not menu_hit then
        menu_hit = match("menu_cn", screen.TH.menu, screen.ROI.main_menu)
    end
    if not menu_hit then
        host.log("error", "daily_summon: 主界面 MENU 未识别")
        return false
    end
    tap_hit(menu_hit)
    Svc.sleep(1000)

    local entry = nil
    for attempt = 0, 1 do
        if entry or cancelled() then break end
        if attempt > 0 then
            refresh()
            local again = match("menu", screen.TH.menu, screen.ROI.main_menu)
            if not again then
                again = match("menu_cn", screen.TH.menu, screen.ROI.main_menu)
            end
            if again then tap_hit(again) end
            Svc.sleep(1000)
        end
        for _ = 1, 10 do
            if entry or cancelled() then break end
            refresh()
            entry = match("summon/entry", TH.button, ROI.entry)
            if not entry then
                entry = match("summon/entry", TH.entry_wide, ROI.entry_wide)
            end
            if not entry then Svc.sleep(350) end
        end
    end
    if not entry then
        host.log("error", "daily_summon: MENU 抽屉未识别到召唤入口")
        return false
    end
    tap_hit(entry)
    local summon_deadline = now_ms() + 8000
    while not cancelled() do
        Svc.sleep(500)
        refresh()
        if is_summon_page() then return true end
        if not screen.handle_network_error() then
            if now_ms() >= summon_deadline then break end
        end
    end
    host.log("error", "daily_summon: 点击召唤入口后未确认到召唤页")
    return false
end

--- 抽完一次后回到当前卡池按钮页（点左上「关闭」退回本池；严禁点 fpcontinue 以免误耗 20000 友情点进行 100 连！）。
local function return_to_current_banner()
    for _ = 1, 8 do
        if cancelled() then break end
        refresh()
        if not screen.handle_network_error() then
            if is_storage_full() or is_equip_storage_full() then
                host.log("warn", "daily_summon: 返回卡池时检测到持有上限提示，关闭弹窗后返回 storage_full")
                dismiss_storage_full_popup()
                M.return_from_summon_to_main(8)
                return "storage_full"
            end
            local on_banner = match("summon/prev_arrow", TH.prev_arrow, ROI.prev_arrow) ~= nil
            if on_banner and not is_result_page() then
                return "ok"
            end
            local back = match("summon/back", TH.back, ROI.back)
            if back then
                tap_hit(back)
                Svc.sleep(1000)
            else
                Svc.sleep(400)
            end
        end
    end
    refresh()
    local ok = match("summon/prev_arrow", TH.prev_arrow, ROI.prev_arrow) ~= nil and not is_result_page()
    if ok then return "ok" end
    return "failed"
end

--- TS 原实现用 tapRoi(revealSkip) 盲点顶部安全区；Lua 宿主禁止无证据坐标点击。
--- 这里仅在当前帧仍命中召唤相关模板时，用同帧 token 作为证据调用 host.tap_roi；
--- 无同帧证据则不盲点（fail-closed，等待演出自动结束）。
local function try_tap_reveal_skip()
    local evidence = match("summon/decide", TH.decide, ROI.decide)
    if not evidence then
        evidence = match("summon/story_badge", TH.story_badge, ROI.story_badge_pill)
    end
    if not evidence then
        evidence = match("fpsummon", TH.title, ROI.title)
    end
    if not evidence then
        evidence = match("storysummon", TH.title, ROI.story_badge)
    end
    if not evidence then return false end
    local ok, err = host.tap_roi(evidence.tok, ROI.reveal_skip)
    if not ok then
        host.log("warn", "daily_summon: 翻牌快进 tap_roi 失败: " .. tostring(err))
        return false
    end
    return true
end

local function confirm_and_wait_result()
    local decided = 0
    local start_ms = now_ms()
    local deadline = start_ms + 45000
    local reveal_skip_logged = false
    while not cancelled() and now_ms() < deadline do
        refresh()
        if not screen.handle_network_error() then
            if is_storage_full() or is_equip_storage_full() then return "storage_full" end
            if is_result_page() then return "result" end
            if is_summon_main() then return "main" end
            local tapped_decide = false
            if decided < 8 then
                local decide = match("summon/decide", TH.decide, ROI.decide)
                if decide then
                    tap_hit(decide)
                    decided = decided + 1
                    Svc.sleep(1200)
                    tapped_decide = true
                end
            end
            if not tapped_decide then
                local elapsed = now_ms() - start_ms
                local on_banner = match("summon/prev_arrow", TH.prev_arrow, ROI.prev_arrow) ~= nil
                if not on_banner then
                    on_banner = match("summon/back", TH.back, ROI.back) ~= nil
                end
                -- 确认后已离开卡池页且未到结果页，说明处于逐张翻牌演出中；有同帧证据时点击顶部安全区快进。
                if not on_banner and (decided > 0 or elapsed >= 2500) then
                    if try_tap_reveal_skip() then
                        Svc.sleep(650)
                    else
                        if not reveal_skip_logged then
                            reveal_skip_logged = true
                            host.log("info", "daily_summon: 翻牌演出无同帧模板证据，不执行盲点快进（等待自动结束）")
                        end
                        Svc.sleep(400)
                    end
                else
                    Svc.sleep(400)
                end
            end
        end
    end
    return "timeout"
end

local function find_eligible_free_button(draw_free_fp, draw_free_single)
    if draw_free_fp then
        local fp = match("summon/free_fp10", TH.button, ROI.buttons)
        if fp then
            if not fp.name then fp.name = "summon/free_fp10" end
            return { kind = "fp", hit = fp }
        end
    end
    if draw_free_single then
        local single = match_any({ "summon/free_1", "summon/free_1_alt" }, TH.button, ROI.buttons)
        if single then
            if not single.name then single.name = "summon/free_1" end
            return { kind = "single", hit = single }
        end
    end
    return nil
end

--- 绕圈巡检全部召唤卡池，抽光所有免费友情 10 连与免费单抽（绝不触碰有偿 1 石）。
--- 同一卡池若活动期间有多次免费抽，会留在当前池抽到免费按钮消失后再切下一个卡池。
function M.run_all_daily_free_summons(opts)
    opts = opts or {}
    local draw_free_fp = opts.draw_free_fp
    if draw_free_fp == nil then draw_free_fp = true end
    local draw_free_single = opts.draw_free_single
    if draw_free_single == nil then draw_free_single = true end
    local max_banners = math.max(1, opts.max_banners or 15)
    local max_per_banner = math.max(1, opts.max_draws_per_banner or 10)
    local max_total = math.max(1, opts.max_total_draws or 30)

    if not draw_free_fp and not draw_free_single then
        return make_summary(true, "skipped", 0, 0, 0)
    end

    host.log("info", string.format(
        "daily_summon: 开始全卡池免费扫描 (fp=%s, single=%s, maxBanners=%d)",
        tostring(draw_free_fp), tostring(draw_free_single), max_banners))
    if not M.open_summon_page() then
        return make_summary(false, "failed", 0, 0, 0, "open_summon_page_failed")
    end

    local fp_draws = 0
    local single_draws = 0
    local banners_scanned = 0
    local empty_streak = 0
    local start_fp = nil
    local drew_this_banner = false

    while not cancelled() and banners_scanned < max_banners * 2 and (fp_draws + single_draws) < max_total do
        refresh()
        if not screen.handle_network_error() then
            if is_storage_full() or is_equip_storage_full() then
                return stop_for_storage_full({ fp_draws = fp_draws, single_draws = single_draws, banners_scanned = banners_scanned })
            end
            if not is_summon_page() then
                host.log("error", "daily_summon: 巡检卡池时离开召唤页，fail-closed")
                return make_summary(false, "failed", fp_draws, single_draws, banners_scanned, "left_summon_page")
            end

            local banner_hash = host.image_fingerprint(ROI.banner_fp)
            if banner_hash == nil then banner_hash = "" end
            if start_fp == nil then start_fp = banner_hash end

            -- 1) 同池连抽直到确认不再存在免费按钮
            local banner_draws = 0
            drew_this_banner = false
            while not cancelled() and banner_draws < max_per_banner and (fp_draws + single_draws) < max_total do
                local found = find_eligible_free_button(draw_free_fp, draw_free_single)
                if not found then break end
                host.log("info", "daily_summon: 命中免费" .. (found.kind == "fp" and "10连" or "1抽")
                    .. " (" .. tostring(found.hit.name) .. ")")
                tap_hit(found.hit)
                Svc.sleep(1000)
                local res = confirm_and_wait_result()
                if res == "storage_full" then
                    return stop_for_storage_full({ fp_draws = fp_draws, single_draws = single_draws, banners_scanned = banners_scanned })
                end
                if res == "timeout" then
                    host.log("error", "daily_summon: 等待抽卡结果超时")
                    return make_summary(false, "failed", fp_draws, single_draws, banners_scanned, "draw_timeout")
                end
                if found.kind == "fp" then
                    fp_draws = fp_draws + 1
                else
                    single_draws = single_draws + 1
                end
                banner_draws = banner_draws + 1
                drew_this_banner = true

                if res == "main" then
                    if not M.open_summon_page() then
                        return make_summary(false, "failed", fp_draws, single_draws, banners_scanned, "reopen_summon_failed")
                    end
                    break
                end
                local banner_ret = return_to_current_banner()
                if banner_ret == "storage_full" then
                    return make_summary(false, "failed", fp_draws, single_draws, banners_scanned, "storage_full")
                end
                if banner_ret ~= "ok" then
                    return make_summary(false, "failed", fp_draws, single_draws, banners_scanned, "return_banner_failed")
                end
                refresh()
            end

            banners_scanned = banners_scanned + 1
            if drew_this_banner then
                -- 本页抽过卡，重置空扫计数以保证后续所有卡池都能被复核完整一圈
                empty_streak = 0
            else
                empty_streak = empty_streak + 1
            end

            local stopped = false
            -- 识别到剧情召唤蓝色「剧情」铭牌且已检查/抽完其免费1抽后，立即停止向左切换（不再空扫全部卡池）。
            if match("summon/story_badge", TH.story_badge, ROI.story_badge_pill) ~= nil then
                host.log("info", string.format(
                    "daily_summon: 已识别到剧情召唤并完成检查，停止向左切换（扫描 %d 页，免费10连 %d 次，免费1抽 %d 次）",
                    banners_scanned, fp_draws, single_draws))
                stopped = true
            end

            -- 兜底停止条件：连续空扫达 maxBanners 或回到起始卡池指纹
            if not stopped and (empty_streak >= max_banners
                or (banners_scanned >= 3 and not drew_this_banner and empty_streak >= 2 and banner_hash == start_fp)) then
                host.log("info", string.format(
                    "daily_summon: 卡池巡检完成（扫描 %d 页，免费10连 %d 次，免费1抽 %d 次）",
                    banners_scanned, fp_draws, single_draws))
                stopped = true
            end

            if stopped then
                break
            end

            -- 优先命中左箭头模板点击（切池过渡或箭头呼吸动画可能短暂丢帧，最多重试 6 次），未命中则 fail-closed。
            local arrow = nil
            for t = 1, 6 do
                if arrow or cancelled() then break end
                if t > 1 then
                    Svc.sleep(350)
                    refresh()
                end
                arrow = match("summon/prev_arrow", TH.prev_arrow, ROI.prev_arrow)
            end
            if not arrow then
                host.log("error", "daily_summon: 未识别到左侧切卡池箭头 summon/prev_arrow，fail-closed")
                return make_summary(false, "failed", fp_draws, single_draws, banners_scanned, "prev_arrow_missing")
            end
            tap_hit(arrow)
            Svc.sleep(850)
        end
    end

    local returned = M.return_from_summon_to_main()
    if not returned then
        return make_summary(false, "failed", fp_draws, single_draws, banners_scanned, "return_main_failed")
    end
    local total = fp_draws + single_draws
    return make_summary(true, total > 0 and "drawn" or "already_done", fp_draws, single_draws, banners_scanned)
end

--- 兼容入口：仅抽免费友情 10 连（全卡池多池/同池多次）。
function M.run_daily_free_fp()
    local res = M.run_all_daily_free_summons({ draw_free_fp = true, draw_free_single = false })
    return res.outcome
end

--- 兼容入口：仅抽免费 1 抽（全卡池多池）。
function M.run_daily_free_permanent()
    local res = M.run_all_daily_free_summons({ draw_free_fp = false, draw_free_single = true })
    return res.outcome
end

--- 每日 1 石（有偿石单抽；移植自 task_daily.zig runDailyStory）。
--- 硬门控：仅当 opts.paid_story === true 时执行；默认拒绝触碰有偿石。
function M.run_daily_paid_story(opts)
    opts = opts or {}
    if opts.paid_story ~= true then
        host.log("warn", "daily_summon: 未显式启用 paid_story=true，拒绝消耗有偿圣晶石")
        return make_summary(true, "skipped", 0, 0, 0, "paid_story_disabled")
    end
    local max_banners = math.max(1, opts.max_banners or 14)
    host.log("warn", "daily_summon: 执行每日 1 石（将消耗 1 个有偿圣晶石）")
    if not M.open_summon_page() then
        return make_summary(false, "failed", 0, 0, 0, "open_summon_page_failed")
    end
    local banners_scanned = 0
    local paid_hit = nil
    for _ = 1, max_banners do
        if cancelled() then break end
        refresh()
        if not screen.handle_network_error() then
            if is_storage_full() then
                return make_summary(false, "failed", 0, 0, banners_scanned, "storage_full")
            end
            banners_scanned = banners_scanned + 1
            paid_hit = match("summon/paid_1", TH.button, ROI.buttons)
            if paid_hit then break end
            local arrow = match("summon/prev_arrow", TH.prev_arrow, ROI.prev_arrow)
            if not arrow then break end
            tap_hit(arrow)
            Svc.sleep(850)
        end
    end
    if not paid_hit then
        host.log("info", "daily_summon: 未发现每日 1 石按钮，幂等跳过")
        local ret = M.return_from_summon_to_main()
        return make_summary(ret, ret and "already_done" or "failed", 0, 0, banners_scanned)
    end
    tap_hit(paid_hit)
    Svc.sleep(1000)
    local res = confirm_and_wait_result()
    if is_stone_shortage() then
        local ret = M.return_from_summon_to_main()
        return make_summary(ret, ret and "skipped" or "failed", 0, 0, banners_scanned, "stone_shortage")
    end
    if res == "storage_full" or res == "timeout" then
        return make_summary(false, "failed", 0, 0, banners_scanned, res)
    end
    local ret
    if res == "main" then
        ret = true
    else
        ret = M.return_from_summon_to_main()
    end
    return make_summary(ret, ret and "drawn" or "failed", 0, 1, banners_scanned)
end

--- 友情池循环抽卡（需用户停在友情池页面；原 task_daily.runFp 为 stub，模板待维护后实机校准）。
function M.run_fp_paid_loop(opts)
    opts = opts or {}
    if opts.confirmed ~= true then
        host.log("warn", "daily_summon: 未显式确认 confirmed=true，拒绝消耗友情点")
        return make_summary(true, "skipped", 0, 0, 0, "fp_paid_not_confirmed")
    end
    local times = math.max(1, opts.times or 10)
    local draws = 0
    local i = 0
    while i < times and not cancelled() do
        refresh()
        if not screen.handle_network_error() then
            if is_storage_full() then
                return make_summary(false, "failed", draws, 0, 1, "storage_full")
            end
            if match("fpsummon", TH.title, ROI.title) == nil then
                host.log("error", "daily_summon: 当前不在友情池页面，停机保留现场（fail-closed）")
                return make_summary(false, "failed", draws, 0, 0, "not_on_fp_banner")
            end
            local btn = match("summon/fp1", TH.button, ROI.buttons)
            if not btn then
                host.log("warn", "daily_summon: 未命中友情池付费按钮 summon/fp1（待维护后实拍校准阈值），停机")
                return make_summary(draws > 0, draws > 0 and "drawn" or "failed", draws, 0, 1, "fp1_button_missing")
            end
            tap_hit(btn)
            Svc.sleep(1000)
            local res = confirm_and_wait_result()
            if res == "storage_full" or res == "timeout" then
                return make_summary(false, "failed", draws, 0, 1, res)
            end
            draws = draws + 1
            if res == "main" or return_to_current_banner() ~= "ok" then
                return make_summary(false, "failed", draws, 0, 1, "return_banner_failed")
            end
            i = i + 1
        end
    end
    return make_summary(true, draws > 0 and "drawn" or "skipped", draws, 0, 1)
end

--- 当前卡池自动抽呼符（原 task_daily.runTalisman 为骨架，不自动切池，模板待维护后实机校准）。
function M.run_talisman_summon(opts)
    opts = opts or {}
    if opts.confirmed ~= true then
        host.log("warn", "daily_summon: 未显式确认 confirmed=true，拒绝消耗呼符")
        return make_summary(true, "skipped", 0, 0, 0, "talisman_not_confirmed")
    end
    local times = math.max(1, opts.times or 10)
    local draws = 0
    local i = 0
    while i < times and not cancelled() do
        refresh()
        if not screen.handle_network_error() then
            if is_storage_full() then
                return make_summary(false, "failed", 0, draws, 1, "storage_full")
            end
            if is_stone_shortage() then
                return make_summary(true, draws > 0 and "drawn" or "skipped", 0, draws, 1, "ticket_or_stone_shortage")
            end
            if not is_summon_page() then
                host.log("error", "daily_summon: 当前不在召唤卡池页面，停机保留现场（fail-closed）")
                return make_summary(false, "failed", 0, draws, 0, "not_on_summon_page")
            end
            local btn = match_any({ "summon/one_ticket", "summon/ticket1", "summon/ticket2" }, TH.button, ROI.buttons)
            if not btn then
                host.log("warn", "daily_summon: 未命中呼符召唤按钮（待维护后实拍校准阈值），停机")
                return make_summary(draws > 0, draws > 0 and "drawn" or "failed", 0, draws, 1, "ticket_button_missing")
            end
            tap_hit(btn)
            Svc.sleep(1000)
            local res = confirm_and_wait_result()
            if is_stone_shortage() then
                return make_summary(true, draws > 0 and "drawn" or "skipped", 0, draws, 1, "ticket_or_stone_shortage")
            end
            if res == "storage_full" or res == "timeout" then
                return make_summary(false, "failed", 0, draws, 1, res)
            end
            draws = draws + 1
            if res == "main" or return_to_current_banner() ~= "ok" then
                return make_summary(false, "failed", 0, draws, 1, "return_banner_failed")
            end
            i = i + 1
        end
    end
    return make_summary(true, draws > 0 and "drawn" or "skipped", 0, draws, 1)
end

return M
