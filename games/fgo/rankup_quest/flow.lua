-- 强化任务（Rank Up Quest）Lua 编排（平移 flows/rankup_quest/flow.ts）。
-- 导航/列表扫描/选关/战前准备/循环与战后结算；战斗热循环交 shared.quest_prep -> fgo.battle-once（Lua 战斗引擎）。
-- 识别原则：静态 UI 用自采 mask 模板；动态关卡名称才用 OCR；不写死点击坐标。
-- 点击纪律：全部点击来自同帧识别证据 token（Act.tap_detected），缺证据/异常 fail-closed。

local host = require("shared.host")
local opts_mod = require("shared.opts")
local screen = require("shared.screen")
local popup = require("shared.popup")
local settle = require("shared.settle")
local scrollbar = require("shared.scrollbar")
local list_nav = require("shared.list_nav")
local quest_prep = require("shared.quest_prep")

local M = {}

local ROI = {
    list_title = { x = 1000, y = 0, w = 280, h = 100 },
    list_anchors = { x = 624, y = 95, w = 610, h = 610 },
    list_content = { x = 624, y = 95, w = 610, h = 610 },
    gate_title = { x = 940, y = 0, w = 340, h = 90 },
    gate_area = { x = 620, y = 95, w = 615, h = 605 },
    gate_entry = { x = 850, y = 160, w = 320, h = 120 },
    gate_tab_area = { x = 620, y = 90, w = 615, h = 620 },
    main_menu = { x = 1104, y = 613, w = 163, h = 63 },
    support_header = { x = 900, y = 0, w = 380, h = 95 },
    formation_begin = { x = 1070, y = 632, w = 200, h = 78 },
    turn_attack = { x = 1155, y = 635, w = 55, h = 47 },
    start_confirm = { x = 680, y = 500, w = 300, h = 120 },
    ap_empty = { x = 522, y = 582, w = 236, h = 70 },
    back = { x = 0, y = 0, w = 230, h = 100 },
    top_close = { x = 1130, y = 0, w = 150, h = 120 },
    center_close = { x = 450, y = 480, w = 380, h = 200 },
    popup_wide = { x = 290, y = 480, w = 700, h = 200 },
    popup_btn_row = { x = 290, y = 540, w = 700, h = 110 },
    left_close = { x = 290, y = 515, w = 290, h = 100 },
    confirm_yes = { x = 756, y = 535, w = 144, h = 49 },
    skip = { x = 1120, y = 8, w = 160, h = 64 },
    -- settlement
    continue_title = { x = 0, y = 0, w = 1280, h = 200 },
    continue_close = { x = 250, y = 530, w = 350, h = 120 },
    friend_end = { x = 160, y = 570, w = 345, h = 95 },
    dialog_close = { x = 450, y = 500, w = 400, h = 150 },
    tap_hint = { x = 350, y = 580, w = 580, h = 120 },
    up_title = { x = 470, y = 50, w = 570, h = 160 },
    loot_title = { x = 0, y = 20, w = 900, h = 100 },
    next_step = { x = 950, y = 580, w = 300, h = 120 },
    result_title = { x = 500, y = 20, w = 300, h = 100 },
    reward_title_left = { x = 150, y = 40, w = 450, h = 150 },
    reward_title_right = { x = 680, y = 40, w = 470, h = 150 },
    -- 强化任务奖励插页「技能 获得强化 / SKILL POWER UP」标题（自采字芯 mask，
    -- 正样本 0.0004、列表/战斗/公告负样本 >=0.087，thr 0.02）。
    skill_power_title = { x = 540, y = 120, w = 540, h = 120 },
    -- 状态弹窗（从者「状态数值·状态变化」/ 敌方「状态变化详细」）专用局部 ROI。
    status_cross = { x = 970, y = 30, w = 180, h = 120 },
    status_tab_text = { x = 220, y = 42, w = 450, h = 55 },
    status_enemy_title = { x = 300, y = 150, w = 680, h = 60 },
}

local TH = {
    page_title = 0.08,
    row_anchor = 0.08,
    locked_anchor = 0.05,
    gate_title = 0.08,
    gate_entry = 0.08,
    gate_tab = 0.08,
    menu = 0.05,
    support = 0.05,
    formation = 0.05,
    battle = 0.05,
    card_color = 0.2,
    back = 0.04,
    back_text = 0.10,
    close = 0.08,
    close_text = 0.15,
    confirm_yes = 0.08,
    start_confirm = 0.08,
    ap_empty = 0.05,
    settle_title = 0.15,
    settle_hint = 0.10,
    settle_up = 0.10,
    loot = 0.15,
    next_step = 0.18,
    dialog_close = 0.15,
    result_title = 0.08,
    reward_title = 0.06,
    skill_power_title = 0.02,
}

-- row_anchor 模板中心相对卡片矩形的位置（自采实机校准：模板 76x21，卡片 610x144）
local ROW_FROM_ANCHOR = { dx = -192, dy = -25, w = 610, h = 144 }
-- 整卡信息区（不含左侧从者立绘与右侧奖励图标）：用于判定整片发灰的不可进入卡片。
-- 实测亮色可进入卡 meanLuma~156-159 / medianVal~198-200；
-- 整片发灰锁定卡（不论标题为何）meanLuma~80 / medianVal~93-100，阈值取中间值。
local ROW_CARD_BODY = { dx = 164, dy = 9, w = 290, h = 115 }
local ACTIONABLE_MIN_MEAN_LUMA = 120
local ACTIONABLE_MIN_MEDIAN_VAL = 150
-- 行标题/名称 OCR 区（动态文本，允许 OCR）
local ROW_NAME_FROM_ROW = { dx = 152, dy = 12, w = 330, h = 28 }
-- 「任务进行度」最右侧进度箭头区（相对卡片矩形；自采实机校准）：
-- 3 个箭头左到右填充，蓝=已打进度，灰=未打进度；最右箭头仍为灰色说明该任务进度未完成。
-- imageStats 中位饱和度实测：蓝色箭头 ~101、灰色箭头 ~43，阈值取 68。
local ROW_PROGRESS_RIGHT = { dx = 330, dy = 72, w = 34, h = 38 }
local PROGRESS_DONE_MIN_MEDIAN_SAT = 68

-- ---------------------------------------------------------------- 基础辅助

local function is_cancelled()
    return Svc.cancelled() ~= 0
end

local function refresh()
    local ok, err = host.refresh()
    if not ok then
        error("强化任务 refresh 失败: " .. tostring(err))
    end
end

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        error("强化任务 match 失败(" .. tostring(name) .. "): " .. tostring(err))
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function match_any_hit(names, th, roi)
    local hit, err = host.match_any(names, th, roi)
    if err then
        error("强化任务 match_any 失败: " .. tostring(err))
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function match_all_hits(name, th, roi, limit)
    local hits, err = host.match_all(name, th, roi, limit or 64)
    if err then
        error("强化任务 match_all 失败(" .. tostring(name) .. "): " .. tostring(err))
    end
    return hits or {}
end

local function image_stats(roi)
    local st, err = host.image_stats(roi)
    if err then
        error("强化任务 image_stats 失败: " .. tostring(err))
    end
    if not st then
        error("强化任务 image_stats 返回空结果")
    end
    return st
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then
        error("强化任务 tap_hit 缺少同帧识别证据 token")
    end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "强化任务: tap_detected 失败 rc=" .. tostring(rc))
        error("强化任务 tap_detected 失败 rc=" .. tostring(rc))
    end
    return true
end

local function tap_hit_by_name(name, th, roi)
    local hit = match_hit(name, th, roi)
    if not hit then return false end
    tap_hit(hit)
    return true
end

-- ---------------------------------------------------------------- 页面判定

local function is_list_page()
    return match_hit("rankup/page_title", TH.page_title, ROI.list_title) ~= nil
end

local function is_gate_page()
    return match_hit("chaldea_gate/标题-迦勒底之门", TH.gate_title, ROI.gate_title) ~= nil
end

local function is_support_select()
    return match_hit("support/header_select", TH.support, ROI.support_header) ~= nil
end

local function is_formation_confirm()
    return match_hit("battlebegin", TH.formation, ROI.formation_begin) ~= nil
end

local function is_battle_screen()
    if match_hit("attack", TH.battle, ROI.turn_attack) ~= nil then return true end
    local colors = { "arts", "quick", "buster" }
    for i = 0, 4 do
        local roi = { x = 80 + 257 * i, y = 537, w = 51, h = 44 }
        if match_any_hit(colors, TH.card_color, roi) ~= nil then return true end
    end
    return false
end

local function is_non_settle_page()
    return is_list_page()
        or is_gate_page()
        or screen.is_main_interface()
        or is_support_select()
        or is_formation_confirm()
        or is_battle_screen()
end

local function is_settle_like()
    return settle.is_settle_like(is_non_settle_page)
end

local function detect_screen()
    -- 先判强特征页面：列表标题 / 助战页头 / 编队开战按钮 / 主界面菜单。
    -- 结算标题模板在助战页等背景上可能有 0.10~0.16 的误匹配，不能抢先于它们。
    if is_list_page() then return "list" end
    if is_gate_page() then return "gate" end
    if screen.is_main_interface() then return "main" end
    if is_support_select() then return "support" end
    if is_formation_confirm() then return "formation" end
    if is_battle_screen() then return "battle" end
    if is_settle_like() then return "settle" end
    return "unknown"
end

local function find_back()
    local hit, err = screen.find_back({
        include_support_back = true,
        include_detail_close = true,
        roi = ROI.back,
        back_threshold = TH.back,
    })
    if err then
        error("强化任务 find_back 失败: " .. tostring(err))
    end
    return hit
end

local function is_selected_screen(s)
    return s == "support" or s == "formation" or s == "battle" or s == "settle"
end

-- ---------------------------------------------------------------- 弹窗清理

local function dismiss_nav_dialogs()
    local acted = false
    for _ = 1, 6 do
        if is_cancelled() then error("flow cancelled") end
        refresh()
        -- 状态弹窗（从者「状态数值·状态变化」/ 敌方「状态变化详细」）：cross 预检 + 标题 OCR 确认后点叉号，
        -- 与 Zig findEnemyStatusClose 同口径；关闭后重新识别画面（战斗中则接管战斗）。
        local st_cross = match_hit("cross", TH.close, ROI.status_cross)
        local status_closed = false
        if st_cross then
            -- ocr 是单行 rec-only：必须给单行标题区域（从者弹窗顶部页签 / 敌方弹窗标题行），
            -- 不能整块多行 ROI（会对多行区域只输出乱码数字）。
            local tab_text = ""
            local enemy_title = ""
            local ocr_ok, ocr_err = pcall(function()
                local t, terr = host.ocr_text(ROI.status_tab_text)
                if terr then error(terr) end
                tab_text = t or ""
                local et, eerr = host.ocr_text(ROI.status_enemy_title)
                if eerr then error(eerr) end
                enemy_title = et or ""
            end)
            if not ocr_ok then
                host.log("warn", "状态弹窗标题 OCR 失败: " .. tostring(ocr_err))
            end
            if string.find(tab_text, "状态数值", 1, true) ~= nil
                or string.find(tab_text, "状态变化", 1, true) ~= nil
                or string.find(enemy_title, "状态变化", 1, true) ~= nil then
                host.log("warn", "检测到状态弹窗（状态变化/状态数值），点击右上角叉号关闭")
                tap_hit(st_cross)
                Svc.sleep(320)
                acted = true
                status_closed = true
            end
        end
        if not status_closed then
            if popup.tap_confirm_yes() then
                Svc.sleep(420)
                acted = true
            else
                local close = popup.find_center_close()
                if close then
                    tap_hit(close)
                    Svc.sleep(350)
                    acted = true
                else
                    local top = popup.find_top_right_close()
                    if top then
                        tap_hit(top)
                        Svc.sleep(350)
                        acted = true
                    else
                        break
                    end
                end
            end
        end
    end
    return acted
end

-- ---------------------------------------------------------------- 列表扫描

local function get_layout()
    local ys = {}
    for _, a in ipairs(match_all_hits("rankup/row_anchor", TH.row_anchor, ROI.list_anchors, 16)) do
        ys[#ys + 1] = math.floor(a.y + 0.5)
    end
    for _, l in ipairs(match_all_hits("rankup/locked_anchor", TH.locked_anchor, ROI.list_anchors, 16)) do
        ys[#ys + 1] = math.floor(l.y + 0.5)
    end
    table.sort(ys)
    return ys
end

local function build_row(anchor, order)
    local row = {
        x = anchor.x + ROW_FROM_ANCHOR.dx,
        y = anchor.y + ROW_FROM_ANCHOR.dy,
        w = ROW_FROM_ANCHOR.w,
        h = ROW_FROM_ANCHOR.h,
    }
    -- 整卡发灰判定：整片发灰的卡片不能进入（不论标题文字），用信息区亮度直接排除。
    local body_roi = {
        x = row.x + ROW_CARD_BODY.dx,
        y = row.y + ROW_CARD_BODY.dy,
        w = ROW_CARD_BODY.w,
        h = ROW_CARD_BODY.h,
    }
    local safe = list_nav.intersect_rect(body_roi, { x = 0, y = 0, w = 1280, h = 720 })
    if not safe then return nil end
    local st = image_stats(safe)
    if st.median_val < ACTIONABLE_MIN_MEDIAN_VAL then return nil end
    if st.mean_luma < ACTIONABLE_MIN_MEAN_LUMA then return nil end
    -- 任务进行度：最右箭头蓝色（高饱和）说明 3 格进度已打满，跳过；仍为灰色则还有未打进度。
    local prog_roi = list_nav.intersect_rect({
        x = row.x + ROW_PROGRESS_RIGHT.dx,
        y = row.y + ROW_PROGRESS_RIGHT.dy,
        w = ROW_PROGRESS_RIGHT.w,
        h = ROW_PROGRESS_RIGHT.h,
    }, { x = 0, y = 0, w = 1280, h = 720 })
    if not prog_roi then return nil end
    local pst = image_stats(prog_roi)
    if pst.median_sat >= PROGRESS_DONE_MIN_MEDIAN_SAT then return nil end
    return {
        anchor = anchor,
        row = row,
        body_val = st.median_val,
        body_luma = st.mean_luma,
        progress_sat = pst.median_sat,
        order = order,
    }
end

local function scan_list()
    local anchors = match_all_hits("rankup/row_anchor", TH.row_anchor, ROI.list_anchors, 16)
    local locked = match_all_hits("rankup/locked_anchor", TH.locked_anchor, ROI.list_anchors, 16)
    local rows = {}
    for i, a in ipairs(anchors) do
        local row = build_row(a, i)
        if row then rows[#rows + 1] = row end
    end
    table.sort(rows, function(u, v)
        if u.anchor.y ~= v.anchor.y then return u.anchor.y < v.anchor.y end
        return u.order < v.order
    end)
    -- 滚动签名：可挑战行锚点 + 锁定行标题锚点的纵向位置（避开图标/闪光动画，不能用整帧像素哈希）。
    local ys = {}
    for _, a in ipairs(anchors) do
        ys[#ys + 1] = math.floor(a.y + 0.5)
    end
    for _, l in ipairs(locked) do
        ys[#ys + 1] = math.floor(l.y + 0.5)
    end
    table.sort(ys)
    return { rows = rows, layout = ys }
end

local function row_key(rows)
    if #rows == 0 then return "empty" end
    local parts = {}
    local limit = math.min(#rows, 4)
    for i = 1, limit do
        local a = rows[i].anchor
        parts[#parts + 1] = string.format("%d:%d", math.floor(a.x + 0.5), math.floor(a.y + 0.5))
    end
    return table.concat(parts, "|")
end

local function trim_ascii(s)
    s = string.gsub(s, "^%s+", "")
    s = string.gsub(s, "%s+$", "")
    return s
end

local function read_quest_name(row)
    local roi = {
        x = row.row.x + ROW_NAME_FROM_ROW.dx,
        y = row.row.y + ROW_NAME_FROM_ROW.dy,
        w = ROW_NAME_FROM_ROW.w,
        h = ROW_NAME_FROM_ROW.h,
    }
    local safe = list_nav.intersect_rect(roi, { x = 0, y = 0, w = 1280, h = 720 })
    if not safe then return "" end
    local ok, text = pcall(function()
        local t, err = host.ocr_text(safe)
        if err then error(err) end
        return t or ""
    end)
    if not ok then
        host.log("warn", "行名称 OCR 失败（不阻塞）: " .. tostring(text))
        return ""
    end
    local normalized = string.gsub(tostring(text or ""), "%s+", " ")
    return trim_ascii(normalized)
end

-- ---------------------------------------------------------------- 导航与等待

local function ensure_top()
    host.log("info", "强化任务列表：回顶复位")
    local res = scrollbar.scroll_to_top({
        should_continue = function()
            return is_gate_page() or is_list_page()
        end,
    })
    if res == "reached" or res == "left_page" then return end

    -- 兜底：无滑块或拖动未到位时，沿用列表内容滑动 + 行锚点布局签名双帧稳定判定。
    local stable = 0
    local prev = get_layout()
    for _ = 1, 64 do
        if is_cancelled() then error("flow cancelled") end
        list_nav.swipe_rect(ROI.list_content, 0.12, 0.86, 200, 40)
        Svc.sleep(500)
        refresh()
        if not is_gate_page() and not is_list_page() then return end
        if scrollbar.is_scrollbar_at_top() then return end
        local cur = get_layout()
        if list_nav.same_layout(prev, cur) then
            stable = stable + 1
            if stable >= 2 then break end
        else
            stable = 0
        end
        prev = cur
    end
end

local function swipe_list_down()
    list_nav.swipe_rect(ROI.list_content, 0.86, 0.12, 200, 40)
end

local function wait_departure(timeout_ms)
    local deadline = Svc.now_ms() + timeout_ms
    local still_list = 0
    while Svc.now_ms() < deadline do
        if is_cancelled() then error("flow cancelled") end
        refresh()
        if tap_hit_by_name("battle/开始", TH.start_confirm, ROI.start_confirm) then
            Svc.sleep(900)
        else
            if match_hit("apempty", TH.ap_empty, ROI.ap_empty) ~= nil then return "apempty" end
            if is_support_select() then return "support" end
            if is_formation_confirm() then return "formation" end
            if is_battle_screen() then return "battle" end
            if is_settle_like() then return "settle" end
            if is_list_page() then
                still_list = still_list + 1
                if still_list >= 8 then
                    error("点击强化任务后仍停留在列表，无法确认进入关卡")
                end
            else
                still_list = 0
            end
            Svc.sleep(250)
        end
    end
    error("点击强化任务后等待进入战斗超时")
end

local function settle_until_list(opts, timeout_ms)
    settle.advance_settlement({
        is_done_page = is_list_page,
        is_non_settle_page = is_non_settle_page,
        detect_unexpected_screen = function()
            local s = detect_screen()
            if s == "support" or s == "formation" or s == "battle" or s == "gate" or s == "main" then
                return s
            end
            return nil
        end,
        timeout_ms = timeout_ms,
        max_idle_ticks = 160,
        done_label = "强化任务列表",
    })
end

local function enter_gate_from_main()
    host.log("info", "导航：主界面 -> 迦勒底之门")
    for i = 0, 17 do
        if is_cancelled() then error("flow cancelled") end
        refresh()
        local s = detect_screen()
        if s == "gate" or s == "list" then return s end
        if s ~= "main" then return s end
        local tab = match_hit("chaldea_gate/主界面页签-迦勒底之门", TH.gate_tab, ROI.gate_tab_area)
        if tab then
            tap_hit(tab)
            Svc.sleep(1100)
        else
            -- 主界面页签可能需滚动查找：先把页签区滚到顶，再向下逐屏找
            if i < 2 then
                list_nav.swipe_rect(ROI.gate_tab_area, 0.30, 0.70, 350, 90)
            else
                list_nav.swipe_rect(ROI.gate_tab_area, 0.72, 0.30, 350, 90)
            end
            Svc.sleep(650)
        end
    end
    error("未能从主界面进入迦勒底之门")
end

local function enter_rankup_from_gate()
    host.log("info", "导航：迦勒底之门 -> 强化任务")
    for _ = 1, 16 do
        if is_cancelled() then error("flow cancelled") end
        refresh()
        local s = detect_screen()
        if s == "list" then return "list" end
        if s ~= "gate" then return s end
        local entry = match_hit("rankup/gate_entry", TH.gate_entry, ROI.gate_area)
        if entry then
            tap_hit(entry)
            Svc.sleep(1100)
        else
            list_nav.swipe_rect(ROI.gate_area, 0.72, 0.28, 400, 100)
            Svc.sleep(750)
        end
    end
    error("迦勒底之门未识别到「强化任务」入口")
end

local function ensure_rankup_list()
    local deadline = Svc.now_ms() + 45000
    local unknown_ticks = 0
    while Svc.now_ms() < deadline do
        if is_cancelled() then error("flow cancelled") end
        refresh()
        local s = detect_screen()
        if s == "list" then return "list" end
        if is_selected_screen(s) then return s end
        if s == "gate" then
            local after = enter_rankup_from_gate()
            if after == "list" then return "list" end
            if is_selected_screen(after) then return after end
        elseif s == "main" then
            local after = enter_gate_from_main()
            if after == "list" then
                return "list"
            elseif after == "gate" then
                local after2 = enter_rankup_from_gate()
                if after2 == "list" then return "list" end
                if is_selected_screen(after2) then return after2 end
            elseif is_selected_screen(after) then
                return after
            end
        elseif dismiss_nav_dialogs() then
            unknown_ticks = 0
        else
            local back = find_back()
            if back then
                tap_hit(back)
                Svc.sleep(700)
                unknown_ticks = 0
            else
                unknown_ticks = unknown_ticks + 1
                if unknown_ticks > 30 then
                    error("当前界面无法识别，未能进入强化任务列表（fail-closed 保留现场）")
                end
                Svc.sleep(400)
            end
        end
    end
    error("进入强化任务列表超时")
end

-- ---------------------------------------------------------------- 战前/战斗/结算

local function run_battle_and_settle(opts, quest_title)
    host.log("info", "Lua 战前准备 + Zig 纯战斗热循环" .. (quest_title ~= "" and ("：" .. quest_title) or ""))
    local res = quest_prep.run_quest_battle({
        quest_title = quest_title,
        strategy = opts.strategy,
        battle_profile = opts.battle_profile,
        max_turn = opts.max_turn,
        timeout_ms = opts.timeout_ms,
        skip_story = opts.skip_story,
        apples = opts.apples,
        apple_kind = opts.apple_kind,
        preset = opts.preset,
        config = opts.config,
        plan = opts.plan,
        support_template = opts.support_template,
        skills = opts.skills,
        formation_mode = opts.formation_mode,
        formation_id = opts.formation_id,
        formation_fallback_auto = opts.formation_fallback_auto,
        formation_fallback_builtin = opts.formation_fallback_builtin,
    })
    if type(res) ~= "table" or res.outcome ~= "won" then
        local outcome = type(res) == "table" and tostring(res.outcome) or "invalid"
        host.log("error", "强化任务战前准备/战斗未完成: " .. outcome)
        return false
    end
    host.log("info", "战斗结束，Lua 接管战后结算")
    settle_until_list(opts, math.max(90000, opts.settle_ms + 30000))
    return true
end

-- ---------------------------------------------------------------- 选项与主流程

local function read_opts(raw)
    local o = raw
    if type(o) ~= "table" then o = {} end
    return {
        max_challenges = opts_mod.as_int(o.max_challenges, 0),
        skip_story = opts_mod.as_bool(o.skip_story, true),
        auto_handle_restrictions = opts_mod.as_bool(o.auto_handle_restrictions, true),
        strategy = opts_mod.as_str(o.strategy, "auto"),
        battle_profile = opts_mod.as_str(o.battle_profile, "fast"),
        max_turn = opts_mod.as_int(o.max_turn, 40),
        settle_ms = opts_mod.as_int(o.settle_ms, 60000),
        timeout_ms = opts_mod.as_int(o.timeout_ms, 90000),
        apples = opts_mod.as_int(o.apples, 0),
        apple_kind = opts_mod.as_int(o.apple_kind, 0),
        preset = opts_mod.as_str(o.preset, ""),
        config = opts_mod.as_str(o.config, ""),
        plan = opts_mod.as_str(o.plan, ""),
        support = opts_mod.as_str(o.support, ""),
        support_template = opts_mod.as_str(o.support_template, ""),
        skills = opts_mod.as_str(o.skills, ""),
        formation_mode = opts_mod.as_str(o.formation_mode, "smart"),
        formation_id = opts_mod.as_str(o.formation_id, "1"),
        formation_fallback_auto = opts_mod.as_bool(o.formation_fallback_auto, false),
        formation_fallback_builtin = opts_mod.as_bool(o.formation_fallback_builtin, false),
    }
end

function M.run(raw_opts)
    local opts = read_opts(raw_opts)
    host.log(
        "info",
        "强化任务（Lua）启动 limit=" .. tostring(opts.max_challenges) ..
            " strategy=" .. opts.strategy ..
            " profile=" .. opts.battle_profile
    )

    local completed = 0
    local function limit_reached()
        return opts.max_challenges > 0 and completed >= opts.max_challenges
    end

    -- 启动画面判定：已选关卡（助战/编队/战斗/结算）直接接管；否则导航到强化任务列表。
    if is_cancelled() then return "cancelled" end
    refresh()
    local start_screen = detect_screen()
    host.log("info", "启动画面识别: " .. tostring(start_screen))

    if start_screen == "support" or start_screen == "formation" or start_screen == "battle" then
        host.log("info", "检测到已选强化任务，接管当前关卡编队战斗")
        if not run_battle_and_settle(opts, "") then
            if is_cancelled() then return "cancelled" end
            return "failed"
        end
        completed = completed + 1
        host.log("info", "已接管并完成 1 个小关")
    elseif start_screen == "settle" then
        host.log("info", "检测到强化任务结算界面，接管结算")
        settle_until_list(opts, math.max(90000, opts.settle_ms + 30000))
        completed = completed + 1
        host.log("info", "已接管结算并计 1 个小关")
    end

    if not limit_reached() then
        local reached = ensure_rankup_list()
        if reached == "support" or reached == "formation" or reached == "battle" then
            host.log("info", "导航期间进入已选关卡，接管当前关卡")
            if not run_battle_and_settle(opts, "") then
                if is_cancelled() then return "cancelled" end
                return "failed"
            end
            completed = completed + 1
        elseif reached == "settle" then
            settle_until_list(opts, math.max(90000, opts.settle_ms + 30000))
            completed = completed + 1
        end
    end

    if not limit_reached() then
        ensure_top()
        host.log("info", "开始扫描强化任务列表")
        local stable_key = ""
        local stable_count = 0
        local clicked_in_pass = false
        local stalled_swipes = 0
        local pending_layout = nil

        while not is_cancelled() and not limit_reached() do
            refresh()
            if not is_list_page() then
                -- 列表上出现弹窗/意外界面：先按结算/清理，再复核；仍非列表则 fail-closed
                if dismiss_nav_dialogs() then
                    stable_key = ""
                    stable_count = 0
                    pending_layout = nil
                else
                    local s = detect_screen()
                    if s == "support" or s == "formation" or s == "battle" then
                        host.log("warn", "列表循环中意外进入关卡画面，接管当前关卡")
                        if not run_battle_and_settle(opts, "") then
                            if is_cancelled() then return "cancelled" end
                            return "failed"
                        end
                        completed = completed + 1
                        clicked_in_pass = true
                        stable_key = ""
                        stable_count = 0
                        stalled_swipes = 0
                        pending_layout = nil
                        if not limit_reached() then ensure_top() end
                    else
                        host.log("error", "当前已离开强化任务列表，无法继续选关（fail-closed 保留现场）")
                        return "failed"
                    end
                end
            else
                local scan = scan_list()
                -- 上一轮发出的翻页手势本轮结算：用行锚点纵向位置签名判断列表是否移动。
                local skip_rows = false
                if pending_layout ~= nil then
                    if list_nav.same_layout(pending_layout, scan.layout) then
                        stalled_swipes = stalled_swipes + 1
                    else
                        stalled_swipes = 0
                    end
                    pending_layout = nil
                    if stalled_swipes >= 2 then
                        if clicked_in_pass then
                            host.log("info", "列表已到底，回顶复扫确认是否还有未打满进度的强化任务")
                            ensure_top()
                            clicked_in_pass = false
                            stalled_swipes = 0
                            stable_key = ""
                            stable_count = 0
                            skip_rows = true
                        else
                            host.log("info", "已扫描强化任务列表，没有仍有未完成进度的可挑战关卡")
                            break
                        end
                    end
                end

                if not skip_rows then
                    local rows = scan.rows
                    if #rows > 0 then
                        local key = row_key(rows)
                        if key == stable_key then
                            stable_count = stable_count + 1
                        else
                            stable_key = key
                            stable_count = 1
                        end
                        if stable_count < 2 then
                            Svc.sleep(220)
                        else
                            local row = rows[1]
                            local quest_name = read_quest_name(row)
                            host.log(
                                "info",
                                "选择强化任务 #" .. tostring(completed + 1) .. "：" ..
                                    (quest_name ~= "" and quest_name or "(名称未识别)") ..
                                    " anchor=(" .. tostring(row.anchor.x) .. "," .. tostring(row.anchor.y) ..
                                    ") 整卡亮度=" ..
                                    string.format("%.0f", row.body_luma) .. "/" ..
                                    string.format("%.0f", row.body_val) ..
                                    " 进度饱和度=" .. string.format("%.0f", row.progress_sat)
                            )
                            tap_hit(row.anchor)
                            local next_screen = wait_departure(math.min(opts.timeout_ms, 45000))
                            host.log("info", "已进入关卡准备阶段: " .. tostring(next_screen))
                            if next_screen == "settle" then
                                settle_until_list(opts, math.max(90000, opts.settle_ms + 30000))
                            else
                                if not run_battle_and_settle(opts, quest_name) then
                                    if is_cancelled() then return "cancelled" end
                                    return "failed"
                                end
                            end
                            completed = completed + 1
                            clicked_in_pass = true
                            stalled_swipes = 0
                            stable_key = ""
                            stable_count = 0
                            pending_layout = nil
                            local limit_suffix = ""
                            if opts.max_challenges > 0 then
                                limit_suffix = "/" .. tostring(opts.max_challenges)
                            end
                            host.log(
                                "info",
                                "已完成 " .. tostring(completed) .. " 个小关" ..
                                    limit_suffix .. "，已回到强化任务列表"
                            )
                            if not limit_reached() then ensure_top() end
                        end
                    else
                        -- 当前屏没有可挑战行：向下翻页，下轮用行位置签名判断是否到底。
                        stable_key = ""
                        stable_count = 0
                        pending_layout = scan.layout
                        swipe_list_down()
                        Svc.sleep(500)
                    end
                end
            end
        end
    end

    if is_cancelled() then
        host.log("warn", "强化任务流程已取消")
        return "cancelled"
    end
    local limit_note = ""
    if opts.max_challenges > 0 and completed >= opts.max_challenges then
        limit_note = "（达到次数上限）"
    end
    host.log(
        "info",
        "强化任务（Lua）结束：完成 " .. tostring(completed) .. " 个小关" .. limit_note
    )
    return "done"
end

return M
