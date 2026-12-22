-- FGO 御主任务栏：读每日/每周任务列表（动态文本用 ocr_lines）+ 全部领取奖励（纯静态模板）。
-- 平移 flows/_shared/mission_claim.ts：
--   - 静态 UI（入口/标题/页签/全部领取/灰态/完成弹窗）一律走模板，禁止 OCR。
--   - 所有点击均来自同帧识别命中 token（Act.tap_detected），失败 fail-closed。
--   - 默认领取范围：每日 / 每周 / 限定 / 额外 全部领取。

local host = require("shared.host")
local popup = require("shared.popup")
local screen = require("shared.screen")
local settle = require("shared.settle")
local scrollbar = require("shared.scrollbar")
local list_nav = require("shared.list_nav")
local planner = require("shared.mission_planner")

local M = {}

local ALL_TABS = { "daily", "weekly", "limited", "extra" }

-- TODO(阶段2实拍采模): 全部需在 MuMu 国服实拍制作带 alpha mask 的模板并做正负样本对拍。
local TMPL = {
    entry = "mission/entry",
    page_title = "mission/page_title",
    claim_all_ready = "mission/claim_all_ready",
    claim_all_disabled = "mission/claim_all_disabled",
    claim_confirm_title = "mission/claim_confirm_title",
    claim_confirm_btn = "mission/claim_confirm_btn",
    claim_result_title = "mission/claim_result_title",
    claim_result_close_r = "mission/claim_result_close_r",
    tab = {
        daily = { "mission/tab_daily_on", "mission/tab_daily_off" },
        weekly = { "mission/tab_weekly_on", "mission/tab_weekly_off" },
        extra = { "mission/tab_special_on", "mission/tab_special_off" },
        limited = { "mission/tab_limited_on", "mission/tab_limited_off" },
    },
    storage_full = "giftbox/礼物盒已满提示",
}

-- 2026-12-19 MuMu 国服实机校准 ROI（1280x720 坐标）。
local ROI = {
    entry = { x = 455, y = 615, w = 120, h = 100 },
    title = { x = 1020, y = 0, w = 260, h = 75 },
    tabs = { x = 560, y = 105, w = 545, h = 70 },
    tab_by_key = {
        daily = { x = 580, y = 112, w = 105, h = 55 },
        weekly = { x = 714, y = 112, w = 105, h = 55 },
        extra = { x = 848, y = 112, w = 105, h = 55 },
        limited = { x = 984, y = 112, w = 105, h = 55 },
    },
    claim_all = { x = 1090, y = 175, w = 170, h = 68 },
    claim_confirm_title = { x = 400, y = 10, w = 220, h = 80 },
    claim_confirm_btn = { x = 700, y = 580, w = 280, h = 95 },
    claim_result_title = { x = 500, y = 60, w = 280, h = 95 },
    claim_result_close_r = { x = 600, y = 500, w = 220, h = 120 },
    list_text = { x = 588, y = 215, w = 530, h = 495 },
    header_summary = { x = 575, y = 175, w = 365, h = 48 },
    storage_full = { x = 300, y = 180, w = 680, h = 360 },
    swipe_from = { x = 960, y = 590 },
    swipe_to = { x = 960, y = 280 },
}

-- 御主任务列表右侧金白滚动条轨道（实机顶部 thumb_top center y=266, tl.y≈256）。
local SCROLLBAR_OPTS = {
    track_roi = { x = 1235, y = 245, w = 44, h = 465 },
    top_tip_roi = { x = 1235, y = 245, w = 44, h = 40 },
    -- 实测底部 thumb_bottom tl.y=651，上沿放宽至 635 留足 16px 余量（覆盖到底沿 710）。
    bottom_tip_roi = { x = 1235, y = 635, w = 44, h = 75 },
    max_drags = 4,
}

local TH = {
    ui = 0.05,
    claim_all = 0.05,
    tab = 0.05,
    badge = 0.06,
}

local CLAIM_RESULT_FULL_CLOSE_ROI = { x = 450, y = 480, w = 380, h = 200 }

M.ALL_TABS = ALL_TABS
M.ALL_MISSION_TABS = ALL_TABS
M.TMPL = TMPL
M.ROI = ROI
M.SCROLLBAR_OPTS = SCROLLBAR_OPTS
M.TH = TH
M.MISSION_TMPL = TMPL
M.MISSION_ROI = ROI
M.MISSION_SCROLLBAR_OPTS = SCROLLBAR_OPTS
M.MISSION_TH = TH

-- ------------------------------------------------------------------ primitives

local function cancelled()
    return Svc.cancelled() ~= 0
end

local function match(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "mission: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then
        host.log("warn", "mission: 点击缺少识别证据 token")
        return false
    end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "mission: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

local function snapshot_id(roi)
    local id, err = host.snapshot(roi)
    if not id then
        host.log("debug", "mission: snapshot 失败: " .. tostring(err))
        return nil
    end
    return id
end

local function snapshot_diff(id, roi)
    if not id then return nil end
    local ratio, err = host.diff_ratio(id, roi)
    if ratio == nil then
        host.log("debug", "mission: diff_ratio 失败: " .. tostring(err))
        return nil
    end
    return ratio
end

local function trim_ws(s)
    s = string.gsub(s, "\227\128\128", " ")
    s = string.gsub(s, "\194\160", " ")
    return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

local function strip_ws(s)
    s = string.gsub(s, "\227\128\128", "")
    s = string.gsub(s, "\194\160", "")
    return (string.gsub(s, "%s+", ""))
end

-- ------------------------------------------------------------------ page state

function M.is_mission_page()
    return match(TMPL.page_title, TH.ui, ROI.title) ~= nil
end

--- 从主界面进入御主任务栏；模板缺失或未命中立即 fail-closed 返回 false。
function M.open_mission_page()
    host.refresh()
    if M.is_mission_page() then return true end
    if not screen.is_main_interface() then
        popup.dismiss_safe_popups({ max_steps = 3, allow_confirm_yes = false })
        if not screen.return_to_main({ max_steps = 4 }) then
            host.log("error", "mission: 未能回到主界面（fail-closed）")
            return false
        end
    end
    -- 从冠位页等子页返回主界面时，左下角 HUD 与任务图标存在短暂滑入动画，轮询等待其落定（最多 5s）。
    local entry = nil
    for _ = 1, 12 do
        if cancelled() then break end
        host.refresh()
        if not screen.handle_network_error() then
            entry = match(TMPL.entry, TH.ui, ROI.entry)
            if entry then break end
            Svc.sleep(400)
        end
    end
    if not entry then
        host.log("error", "mission: 未识别到主界面御主任务入口（mission/entry）")
        return false
    end
    -- 返回主界面时 HUD 刚落定可能仍在入场过渡中，留出缓冲；若点击被吞仍停在主界面则自动补点。
    Svc.sleep(600)
    for attempt = 1, 3 do
        if cancelled() then break end
        host.refresh()
        if M.is_mission_page() then return true end
        local hit = match(TMPL.entry, TH.ui, ROI.entry) or entry
        if tap_hit(hit) then
            local deadline = Svc.now_ms() + 3000
            while not cancelled() and Svc.now_ms() < deadline do
                Svc.sleep(400)
                host.refresh()
                if not screen.handle_network_error() and M.is_mission_page() then
                    return true
                end
            end
        else
            host.log("warn", "mission: 点击御主任务入口失败，重试 attempt=" .. tostring(attempt))
        end
    end
    host.log("error", "mission: 点击御主任务入口后未确认进入任务页")
    return false
end

--- 切页签后等待卡片与右侧滚动条过渡动画落定，避免半透明帧误导 OCR 与滚动条识别。
local function wait_tab_settled()
    Svc.sleep(450)
    local deadline = Svc.now_ms() + 1200
    local prev = snapshot_id(ROI.list_text)
    while not cancelled() and Svc.now_ms() < deadline do
        Svc.sleep(180)
        host.refresh()
        local ratio = snapshot_diff(prev, ROI.list_text)
        if ratio ~= nil and ratio < 0.008 then return end
        prev = snapshot_id(ROI.list_text)
    end
end

local function switch_tab(tab)
    local names = TMPL.tab[tab]
    local roi = ROI.tab_by_key[tab]
    if not names or not roi then
        host.log("warn", "mission: 未知页签 " .. tostring(tab))
        return false
    end
    local on_name, off_name = names[1], names[2]
    -- 实机进入任务页后首次切页签可能仍在入场过渡，点击被吞或选中态尚未刷新；
    -- 仅在命中 off 模板时才点击，切后轮询 on 模板最多 1.8s 并等待列表/滚动条动画落定，必要时最多重试 2 次。
    for attempt = 1, 3 do
        if cancelled() then break end
        host.refresh()
        if match(on_name, TH.tab, roi) then return true end
        local off_hit = match(off_name, TH.tab, roi)
        if not off_hit then
            if attempt == 3 then
                host.log("warn", string.format("mission: 未识别到页签 %s（%s/%s）", tab, on_name, off_name))
                return false
            end
            Svc.sleep(300)
        elseif tap_hit(off_hit) then
            local deadline = Svc.now_ms() + 1800
            while not cancelled() and Svc.now_ms() < deadline do
                Svc.sleep(220)
                host.refresh()
                if not screen.handle_network_error() and match(on_name, TH.tab, roi) then
                    wait_tab_settled()
                    return true
                end
            end
        else
            Svc.sleep(200)
        end
    end
    return false
end

-- ------------------------------------------------------------------ OCR grouping

local function utf8_stats(s)
    local i = 1
    local n = #s
    local length = 0
    local cjk = 0
    while i <= n do
        local b = string.byte(s, i)
        local cp = b
        local size = 1
        if b < 0x80 then
            -- ASCII
        elseif b >= 0xC2 and b <= 0xDF and i + 1 <= n then
            local b2 = string.byte(s, i + 1)
            if b2 >= 0x80 and b2 <= 0xBF then
                cp = (b - 0xC0) * 0x40 + (b2 - 0x80)
                size = 2
            end
        elseif b >= 0xE0 and b <= 0xEF and i + 2 <= n then
            local b2, b3 = string.byte(s, i + 1, i + 2)
            if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then
                local v = (b - 0xE0) * 0x1000 + (b2 - 0x80) * 0x40 + (b3 - 0x80)
                if v >= 0x800 then
                    cp = v
                    size = 3
                end
            end
        elseif b >= 0xF0 and b <= 0xF4 and i + 3 <= n then
            local b2, b3, b4 = string.byte(s, i + 1, i + 3)
            if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                local v = (b - 0xF0) * 0x40000 + (b2 - 0x80) * 0x1000 + (b3 - 0x80) * 0x40 + (b4 - 0x80)
                if v >= 0x10000 and v <= 0x10FFFF then
                    cp = v
                    size = 4
                end
            end
        end
        if cp >= 0x10000 then
            length = length + 2
        else
            length = length + 1
        end
        if cp >= 0x4E00 and cp <= 0x9FFF then
            cjk = cjk + 1
        end
        i = i + size
    end
    return length, cjk
end

local function is_mission_progress_label(t)
    if t == "目标进行" or t == "目标进行度" or t == "自标进行" or t == "自标进行度" then return true end
    if t == "已完成" or t == "已获取" or t == "已自动领取" or t == "可领取" then return true end
    if t == "完成" or t == "-完成" or t == "完成-" or t == "-完成-" then return true end
    if string.lower(t) == "mission" then return true end
    if string.sub(t, 1, 12) == "举办期间" then return true end -- 举办期间 = 12 UTF-8 bytes
    return false
end

--- 将同屏 ocrLines 聚类为任务条目（利用 1280x720 坐标按行对齐描述与进度 x/y）。
function M.group_mission_lines(lines)
    local sorted = {}
    for i, ln in ipairs(lines or {}) do
        local text = tostring(ln.text or "")
        local trimmed = trim_ws(text)
        local conf = ln.conf
        if conf == nil then conf = ln.confidence end
        if #trimmed > 0 and type(conf) == "number" and conf >= 0.4 then
            sorted[#sorted + 1] = { line = ln, idx = i }
        end
    end
    table.sort(sorted, function(a, b)
        if a.line.y ~= b.line.y then return a.line.y < b.line.y end
        if a.line.x ~= b.line.x then return a.line.x < b.line.x end
        return a.idx < b.idx
    end)

    local entries = {}
    local used = {}
    for i = 1, #sorted do
        if not used[i] then
            local line = sorted[i].line
            local prog = planner.parse_progress_text(line.text)
            if prog then
                used[i] = true
                -- 向上/同行寻找所属任务描述（y 差距在单张卡片高度内）
                local py = line.y + line.h / 2
                local desc_parts = {}
                for j = 1, #sorted do
                    if not used[j] then
                        local lj = sorted[j].line
                        local cy = lj.y + lj.h / 2
                        -- 实机卡片：描述位于进度 x/y 上方约 40~115px（同一张卡片宽列内，跳过「目标进行度/已完成/-完成-」及举办期间标签）。
                        local t = strip_ws(tostring(lj.text or ""))
                        if not is_mission_progress_label(t)
                            and cy >= py - 115 and cy <= py - 12
                            and lj.x < 1080 then
                            desc_parts[#desc_parts + 1] = { line = lj, idx = sorted[j].idx }
                            used[j] = true
                        end
                    end
                end
                table.sort(desc_parts, function(a, b)
                    if a.line.y ~= b.line.y then return a.line.y < b.line.y end
                    if a.line.x ~= b.line.x then return a.line.x < b.line.x end
                    return a.idx < b.idx
                end)
                local parts = {}
                for _, p in ipairs(desc_parts) do
                    parts[#parts + 1] = trim_ws(tostring(p.line.text or ""))
                end
                local desc = table.concat(parts)
                local desc_len, cjk_count = utf8_stats(desc)
                if desc_len >= 4 and cjk_count >= 2 then
                    entries[#entries + 1] = { desc = desc, current = prog.current, target = prog.target }
                end
            end
        end
    end
    return entries
end

local function is_ctx_like(v)
    return type(v) == "table" and (v.match ~= nil or v.refresh ~= nil or v.tapHit ~= nil
        or v.tap_hit ~= nil or v.ocrLines ~= nil or v.ocr_lines ~= nil or v.options ~= nil)
end

--- 扫描当前页签所有可见+滚动任务条目（按归一化文案去重，带静止帧触底兜底）。
function M.scan_current_tab_missions(first, second)
    local max_scrolls = second
    if max_scrolls == nil then
        if type(first) == "number" then max_scrolls = first end
    end
    if max_scrolls == nil then max_scrolls = 6 end
    local seen = {}
    local seen_order = {}
    scrollbar.scroll_to_top(SCROLLBAR_OPTS)
    local still_count = 0
    for i = 0, max_scrolls do
        if cancelled() then break end
        host.refresh()
        local lines, err = host.ocr_lines(ROI.list_text)
        if not lines then
            host.log("warn", "mission: ocr_lines 失败: " .. tostring(err))
            lines = {}
        end
        local batch = M.group_mission_lines(lines)
        for _, item in ipairs(batch) do
            local key = planner.normalize_mission_text(item.desc)
            local prev = seen[key]
            if not prev or item.current > prev.current then
                if not prev then seen_order[#seen_order + 1] = key end
                seen[key] = item
            end
        end
        if scrollbar.is_scrollbar_at_bottom(SCROLLBAR_OPTS) then break end
        if i < max_scrolls then
            local before = snapshot_id(ROI.list_text)
            list_nav.swipe_points(ROI.swipe_from, ROI.swipe_to, 380, 140)
            Svc.sleep(750)
            host.refresh()
            local ratio = snapshot_diff(before, ROI.list_text)
            if ratio ~= nil and ratio < 0.01 then
                still_count = still_count + 1
                if still_count >= 2 then break end
            else
                still_count = 0
            end
        end
    end
    local out = {}
    for _, key in ipairs(seen_order) do
        out[#out + 1] = seen[key]
    end
    return out
end

--- 读取每日与每周页签的实时任务进度（供规划器与冬木补关使用）。
function M.read_daily_and_weekly_missions()
    if not M.open_mission_page() then
        return { ok = false, reason = "open_mission_page_failed", daily = {}, weekly = {} }
    end
    local daily = {}
    local weekly = {}
    if switch_tab("daily") then
        for _, item in ipairs(M.scan_current_tab_missions(3)) do
            daily[#daily + 1] = item
        end
    else
        host.log("warn", "mission: 无法切换每日页签，每日任务列表为空")
    end
    if switch_tab("weekly") then
        for _, item in ipairs(M.scan_current_tab_missions(6)) do
            weekly[#weekly + 1] = item
        end
    else
        host.log("warn", "mission: 无法切换每周页签，每周任务列表为空")
    end
    return { ok = (#daily > 0 or #weekly > 0), daily = daily, weekly = weekly }
end

-- ------------------------------------------------------------------ claim

local function claim_current_tab()
    host.refresh()
    if match(TMPL.storage_full, TH.ui, ROI.storage_full) then
        return "storage_full"
    end
    local ready = match(TMPL.claim_all_ready, TH.claim_all, ROI.claim_all)
    if ready then
        if not tap_hit(ready) then
            host.log("error", "mission: 点击全部领取按钮失败，fail-closed")
            return "missing"
        end
        Svc.sleep(900)
        host.refresh()
        if match(TMPL.storage_full, TH.ui, ROI.storage_full) then
            host.log("error", "mission: 领取时触发仓库/礼物盒上限，立即停机")
            return "storage_full"
        end
        if match(TMPL.claim_confirm_title, TH.ui, ROI.claim_confirm_title) then
            local btn = match(TMPL.claim_confirm_btn, TH.ui, ROI.claim_confirm_btn)
            if not btn then
                host.log("error", "mission: 检测到领取确认弹窗但未命中「领取」按钮，fail-closed")
                return "missing"
            end
            if not tap_hit(btn) then
                host.log("error", "mission: 点击领取确认按钮失败，fail-closed")
                return "missing"
            end
            Svc.sleep(1500)
            host.refresh()
            if match(TMPL.storage_full, TH.ui, ROI.storage_full) then
                host.log("error", "mission: 确认领取后触发仓库/礼物盒上限，立即停机")
                return "storage_full"
            end
        end
        popup.dismiss_safe_popups({
            max_steps = 10,
            allow_confirm_yes = false,
            before_close = function()
                -- 传承结晶等稀有奖励会插入全屏获得横幅（底部「请点击游戏界面」），需先点过才会弹出「领取结果」。
                local hint = match("settle/tap_hint_core", settle.TH.settle_hint, settle.ROI.tap_hint_narrow)
                if hint then
                    tap_hit(hint)
                    Svc.sleep(1000)
                    return true
                end
                -- 「领取结果」弹窗出现时，左下角玛修对话气泡可能暂时遮住「关闭」左半字；
                -- 先走常规关闭，若未命中再匹配右半「闭」模板（仅在 claim_result_title 确认在场时）。
                if match(TMPL.claim_result_title, TH.ui, ROI.claim_result_title) then
                    local full_close = match("enhance/close_btn", 0.08, CLAIM_RESULT_FULL_CLOSE_ROI)
                    if full_close then
                        tap_hit(full_close)
                        Svc.sleep(600)
                        return true
                    end
                    local right_close = match(TMPL.claim_result_close_r, 0.03, ROI.claim_result_close_r)
                    if right_close then
                        tap_hit(right_close)
                        Svc.sleep(600)
                        return true
                    end
                    Svc.sleep(450)
                    return true
                end
                return false
            end,
        })
        -- 关闭「领取结果」后客户端会短暂刷新任务状态（中央菱形旋转），稍等片刻再切下一页签。
        Svc.sleep(1200)
        return "claimed"
    end
    local disabled = match(TMPL.claim_all_disabled, TH.claim_all, ROI.claim_all)
    if disabled then return "none" end
    return "missing"
end

--- 全部领取御主任务栏奖励（默认覆盖 daily / weekly / limited / extra）。
-- 若存在全局「全部领取」总按钮则优先一次领完；否则逐页签处理。
function M.claim_all_missions(first, second)
    local tabs = second
    if tabs == nil then
        if is_ctx_like(first) then
            tabs = nil
        else
            tabs = first
        end
    end
    if tabs == nil then tabs = ALL_TABS end
    if not M.open_mission_page() then
        return { ok = false, reason = "open_mission_page_failed", claimed_tabs = {}, blocked_by_storage = false }
    end

    local claimed_tabs = {}
    for _, tab in ipairs(tabs) do
        if cancelled() then
            return { ok = false, reason = "cancelled", claimed_tabs = claimed_tabs, blocked_by_storage = false }
        end
        if not switch_tab(tab) then
            host.log("warn", "mission: 跳过未识别的页签 " .. tostring(tab))
        elseif tab == "daily" then
            -- 国服「日常」页签实机为自动领取，无统一领取按钮，不报缺失警告。
            local s = claim_current_tab()
            if s == "storage_full" then
                return { ok = false, reason = "storage_full", claimed_tabs = claimed_tabs, blocked_by_storage = true }
            end
            if s == "claimed" then
                host.log("info", "mission: 页签 daily 已全部领取")
                claimed_tabs[#claimed_tabs + 1] = tab
            else
                host.log("info", "mission: 日常页签为自动领取（无统一领取按钮），跳过")
            end
        else
            local status = claim_current_tab()
            if status == "storage_full" then
                return { ok = false, reason = "storage_full", claimed_tabs = claimed_tabs, blocked_by_storage = true }
            end
            if status == "claimed" then
                host.log("info", "mission: 页签 " .. tostring(tab) .. " 已全部领取")
                claimed_tabs[#claimed_tabs + 1] = tab
            elseif status == "none" then
                host.log("info", "mission: 页签 " .. tostring(tab) .. " 无可领取奖励")
            else
                host.log("warn", "mission: 页签 " .. tostring(tab) .. " 未识别到全部领取按钮（待实拍模板），保守跳过")
            end
        end
    end
    return { ok = true, claimed_tabs = claimed_tabs, blocked_by_storage = false }
end

return M
