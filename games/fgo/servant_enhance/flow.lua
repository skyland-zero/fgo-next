-- 强化从者（Lua 编排，平移 flows/servant_enhance/flow.ts）。
-- Zig 仅保留只读识别查询 fgo.servant-locate / fgo.servant-verify / fgo.servant-info；
-- 导航、列表缩放、选人编排/黑名单/翻页、素材选择、再临、强化循环、芙芙阶段与补给循环均在 Lua。
-- 识别原则：静态 UI 用 enhance/ 等 mask 模板；动态文本才用 OCR；不写死点击坐标。
-- 点击纪律：模板命中走 Act.tap_detected(hit.tok)；native hitId 走 Act.tap_detected(hitId)；
-- 几何点击（slot/素材格/结果区）必须有同帧模板或 OCR 行 token 再走 host.tap_roi(tok, roi)，缺证据 fail-closed。

local host = require("shared.host")
local json = require("shared.json")
local opts_mod = require("shared.opts")
local screen = require("shared.screen")
local scrollbar = require("shared.scrollbar")
local list_nav = require("shared.list_nav")
local list_scale = require("shared.list_scale")
local giftbox = require("shared.giftbox")
local archive_embers = require("shared.archive_embers")
local ember_plan = require("shared.ember_plan")
local ember_farm = require("shared.ember_farm")

local M = {}

local ROI = {
    synthTitle = { x = 1100, y = 0, w = 180, h = 110 },
    skillTitle = { x = 900, y = 0, w = 380, h = 120 },
    enhanceMark = { x = 77, y = 293, w = 240, h = 216 },
    enhanceJudge = { x = 40, y = 85, w = 170, h = 90 },
    bars = { x = 620, y = 80, w = 620, h = 620 },
    filterPanel = { x = 150, y = 130, w = 980, h = 480 },
    menuIcon = { x = 300, y = 500, w = 400, h = 220 },
    noticeClose = { x = 1180, y = 0, w = 100, h = 110 },
    closeBtn = { x = 0, y = 0, w = 260, h = 110 },
    closeBtnWide = { x = 0, y = 0, w = 220, h = 110 },
    mainMenu = { x = 1104, y = 613, w = 163, h = 63 },
    invMenu = { x = 1089, y = 599, w = 191, h = 86 },
    -- 合成页（短列表，仅约 85px 滚动量）滑块上沿实测 tl.y=100（强化任务列表为 94），
    -- 默认 topTip 装不下，放宽到 tl.y<=108；顶部/底部滑块相距 85px，不会和滚动态混淆。
    synthTopTip = { x = 1230, y = 84, w = 50, h = 44 },
    confirmAction = { x = 650, y = 520, w = 500, h = 170 },
    centerMessage = { x = 240, y = 160, w = 800, h = 520 },
    ascendBtn = { x = 880, y = 500, w = 320, h = 130 },
    completeMark = { x = 0, y = 480, w = 560, h = 240 },
    allDoneSlot = { x = 40, y = 250, w = 340, h = 320 },
    level = { x = 396, y = 450, w = 200, h = 47 },
    levelNumber = { x = 442, y = 451, w = 152, h = 46 },
    slot = { x = 394, y = 194, w = 80, h = 84 },
    resultTouch = { x = 390, y = 640, w = 525, h = 65 },
    upgradeBtn = { x = 1000, y = 600, w = 260, h = 100 },
    goto = { x = 900, y = 280, w = 340, h = 120 },
    -- 再临结果页「前往强化从者」按钮（MaaFgo 突破完成标记 ROI [850,200,400,175]）：点击直接回增强页并保留已选从者。
    breakthroughDone = { x = 850, y = 200, w = 400, h = 175 },
    backMenu = { x = 0, y = 0, w = 260, h = 110 },
    tapHint = { x = 340, y = 610, w = 600, h = 110 },
    selectedCount = { x = 405, y = 100, w = 275, h = 50 },
    clearAll = { x = 1040, y = 170, w = 240, h = 80 },
    overflow = { x = 480, y = 520, w = 360, h = 140 },
    detail = { x = 180, y = 520, w = 700, h = 140 },
    itemShort = { x = 330, y = 60, w = 400, h = 100 },
    recommend = { x = 1000, y = 110, w = 170, h = 70 },
    recommendClose = { x = 300, y = 590, w = 320, h = 90 },
    toggle = { x = 750, y = 390, w = 110, h = 100 },
    selectPlusPanel = { x = 0, y = 80, w = 430, h = 630 },
    backBtn = { x = 0, y = 0, w = 230, h = 100 },
    -- 素材选择页右侧强化结果预测：等级数字（动态 OCR）
    predictedLevel = { x = 1150, y = 538, w = 120, h = 40 },
    qpCost = { x = 1130, y = 325, w = 140, h = 45 },
    -- 强化页 HP/ATK 芙芙强化进度（动态 OCR，留足宽度避免 1,000/2,000 末尾裁字）
    fouHp = { x = 425, y = 550, w = 170, h = 45 },
    fouAtk = { x = 615, y = 550, w = 170, h = 45 },
    -- 素材选择页左上角首格卡片区（用于检测「已达上限/不可选对象」或「非选择对象」）
    firstCard = { x = 70, y = 185, w = 130, h = 140 },
    -- 素材选择页「强化结果预测」右列：生命值/攻击力强化增量（动态 OCR，数字供 parseDeltaInt 解析）
    previewHp = { x = 1165, y = 574, w = 115, h = 22 },
    previewAtk = { x = 1165, y = 590, w = 115, h = 24 },
    previewHpLeft = { x = 1050, y = 582, w = 110, h = 22 },
    previewAtkLeft = { x = 1050, y = 598, w = 110, h = 24 },
    filterDecide = { x = 900, y = 580, w = 350, h = 120 },
    mainDecide = { x = 1010, y = 615, w = 250, h = 95 },
    starRow = { x = 180, y = 130, w = 940, h = 200 },
    filterCancel = { x = 650, y = 580, w = 600, h = 130 },
}

local TH = {
    synthTitle = 0.02,
    bar = 0.02,
    skillTitle = 0.02,
    pageTitleServant = 0.02,
    enhanceMark = 0.14,
    enhanceJudge = 0.08,
    menuIcon = 0.14,
    noticeClose = 0.02,
    closeBtn = 0.14,
    menu = 0.05,
    invMenu = 0.14,
    default = 0.14,
    overflow = 0.05,
    detail = 0.05,
    clearAllNav = 0.30,
    backMenu = 0.05,
    tapHint = 0.05,
    tapHintCore = 0.10,
    allDone = 0.08,
    itemShort = 0.14,
    recommendClose = 0.04,
    networkError = 0.03,
    confirmWide = 0.08,
    cardUnselectable = 0.03,
}

-- 密排素材网格（7 列 × 4 行可见）：与 Zig task_enhance.zig 同常量。
local GRID_COLS = 7
local GRID_ROWS = 4
local GRID_COL0_X = 132
local GRID_COL_PITCH = 120
local GRID_ROW0_Y = 253
local GRID_ROW_PITCH = 130

-- 选人头像多帧采样（零成本兜底）：首帧命中即停；未命中时按相位多采几帧，
-- 仅用于叠字/动画帧遮挡眼部特征的极端情况，不依赖任何活动识别。
local EXP_SAMPLE_DELAYS_MS = { 0, 420, 570, 430, 580 }

local SEL = {
    panel = { x = 0, y = 80, w = 430, h = 630 },
    reselect = { x = 170, y = 8, w = 170, h = 80 },
    zoom = { x = 2, y = 598, w = 110, h = 122 },
    filterBtn = { x = 860, y = 90, w = 170, h = 70 },
    filterReset = { x = 80, y = 590, w = 300, h = 90 },
    filterDecide = { x = 900, y = 590, w = 300, h = 90 },
    list = { x = 70, y = 165, w = 1160, h = 530 },
}

-- 从者选择列表右侧滚动条与素材列表同位置（x≈1000），复用同一组回顶/到底判定参数。
local SELECT_SCROLL_OPTS = {
    track_roi = { x = 985, y = 145, w = 55, h = 530 },
    top_tip_roi = { x = 985, y = 185, w = 55, h = 75 },
    bottom_tip_roi = { x = 985, y = 555, w = 55, h = 95 },
    threshold = 0.02,
    max_drags = 3,
    swipe_ms = 450,
    settle_ms = 500,
}

local SERVANT_CLASS_TPL = {
    saber = "archive/class_saber",
    archer = "archive/class_archer",
    lancer = "archive/class_lancer",
    rider = "archive/class_rider",
    caster = "archive/class_caster",
    assassin = "archive/class_assassin",
    berserker = "archive/class_berserker",
    shielder = "archive/class_shielder",
    ruler = "archive/class_ruler",
    avenger = "archive/class_avenger",
    mooncancer = "archive/class_mooncancer",
    alterego = "archive/class_alterego",
    foreigner = "archive/class_foreigner",
    pretender = "archive/class_pretender",
    beast = "archive/class_beast",
}

local STAR_BLUE_TH = 0.02
local KIND_BLUE_TH = 0.015
-- 筛选面板右侧滚动条（x≈1124）：顶部时 thumb_top 约在 y=101，种类区可见时约在 y=212。
local PANEL_SCROLL_OPTS = {
    track_roi = { x = 1090, y = 80, w = 100, h = 580 },
    top_tip_roi = { x = 1090, y = 95, w = 100, h = 40 },
    threshold = 0.02,
    max_drags = 3,
    swipe_ms = 240,
    settle_ms = 180,
}
-- 素材/选人列表右侧滚动条（位于 x≈1000，与任务列表最右滚动条不同）回顶参数。
local MATERIAL_SCROLL_OPTS = {
    track_roi = { x = 985, y = 150, w = 55, h = 520 },
    top_tip_roi = { x = 985, y = 190, w = 55, h = 40 },
    threshold = 0.02,
    max_drags = 3,
    swipe_ms = 300,
    settle_ms = 200,
}

local MATERIAL_LIST_ROI = { x = 80, y = 170, w = 920, h = 520 }

-- ---------------------------------------------------------------------------
-- 基础辅助
-- ---------------------------------------------------------------------------

local function is_cancelled()
    return Svc.cancelled() ~= 0
end

local function check()
    if is_cancelled() then error("flow cancelled", 0) end
end

local function fail(msg)
    host.log("error", msg)
    error({ flow_fail = true, msg = msg }, 0)
end

local function sleep(ms)
    local rc = Svc.sleep(ms)
    if rc ~= 0 then
        if is_cancelled() then error("flow cancelled", 0) end
        error("sleep 失败 rc=" .. tostring(rc), 0)
    end
end

local function refresh()
    local ok, err = host.refresh()
    if not ok then
        error("强化从者 refresh 失败: " .. tostring(err), 0)
    end
end

local function refresh_ok()
    local ok, err = host.refresh()
    if err then return false end
    return ok ~= false and ok ~= nil
end

local function hit(name, th, roi)
    local h, err = host.match(name, th, roi)
    if err then
        error("强化从者 match 失败(" .. tostring(name) .. "): " .. tostring(err), 0)
    end
    if not h or not h.found then return nil end
    return h
end

local function tap_hit(h)
    if not h or h.tok == nil then
        host.log("error", "强化从者: tap_hit 缺少同帧识别证据 token，拒绝点击（fail-closed）")
        error("tap_hit 缺少同帧识别证据 token", 0)
    end
    local rc = Act.tap_detected(h.tok)
    if rc ~= 0 then
        host.log("warn", "强化从者: tap_detected 失败 rc=" .. tostring(rc))
        error("强化从者 tap_detected 失败 rc=" .. tostring(rc), 0)
    end
    return true
end

local function tap_token(tok, what)
    if type(tok) ~= "number" then
        host.log("error", "强化从者: " .. tostring(what or "tap") .. " 缺少同帧识别证据 token，拒绝点击（fail-closed）")
        error("缺少同帧识别证据 token", 0)
    end
    local rc = Act.tap_detected(tok)
    if rc ~= 0 then
        host.log("warn", "强化从者: tap_detected 失败(" .. tostring(what or "tap") .. ") rc=" .. tostring(rc))
        error("强化从者 tap_detected 失败 rc=" .. tostring(rc), 0)
    end
    return true
end

local function tap(name, th, roi)
    local h = hit(name, th, roi)
    if not h then return false end
    tap_hit(h)
    return true
end

local function tap_roi_evidenced(tok, roi, what)
    if tok == nil then
        host.log("error", "强化从者: 缺少同帧识别证据 token，拒绝点击 " .. tostring(what))
        return false
    end
    local ok, err = host.tap_roi(tok, roi)
    if not ok then
        host.log("warn", "强化从者: tap_roi 失败(" .. tostring(what) .. "): " .. tostring(err))
        return false
    end
    return true
end

local function ocr_safe(roi)
    local text, err = host.ocr_text(roi)
    if err or text == nil then return "" end
    return tostring(text)
end

local function ocr_line_token(roi)
    local lines, err = host.ocr_lines(roi)
    if err then
        host.log("warn", "强化从者: ocr_lines 失败: " .. tostring(err))
        return nil
    end
    if not lines then return nil end
    for _, ln in ipairs(lines) do
        if ln.tok ~= nil then return ln.tok end
    end
    return nil
end

local function swipe_checked(x1, y1, x2, y2, ms, hold_ms)
    local ok, err = host.swipe(x1, y1, x2, y2, ms, hold_ms)
    if not ok then
        error("强化从者 swipe 失败: " .. tostring(err), 0)
    end
    return true
end

local function snapshot_checked(roi)
    local id, err = host.snapshot(roi)
    if id == nil then
        error("强化从者 snapshot 失败: " .. tostring(err), 0)
    end
    return id
end

local function diff_ratio_checked(id, roi)
    local ratio, err = host.diff_ratio(id, roi)
    if ratio == nil then
        error("强化从者 diff_ratio 失败: " .. tostring(err), 0)
    end
    return ratio
end

local function avg_color_checked(roi)
    local c, err = host.avg_color(roi)
    if c == nil then
        error("强化从者 avg_color 失败: " .. tostring(err), 0)
    end
    return c
end

local function js_round(n)
    if n >= 0 then return math.floor(n + 0.5) end
    return math.ceil(n - 0.5)
end

local function utf16_len(s)
    local n = 0
    local i = 1
    local len = #s
    while i <= len do
        local b = string.byte(s, i)
        if b < 0x80 then
            i = i + 1
            n = n + 1
        elseif b < 0xE0 then
            i = i + 2
            n = n + 1
        elseif b < 0xF0 then
            i = i + 3
            n = n + 1
        else
            i = i + 4
            n = n + 2
        end
    end
    return n
end

local function trim(s)
    return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

local function contains_value(list, value)
    for _, v in ipairs(list) do
        if v == value then return true end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- 页面判定与导航
-- ---------------------------------------------------------------------------

local function is_synth_page()
    return hit("enhance/synth_title", TH.synthTitle, ROI.synthTitle) ~= nil
end

local function is_skill_page()
    return hit("enhance/skill_interface", TH.skillTitle, ROI.skillTitle) ~= nil
end

--- 从者强化页（含未选人/已选人）：与 Zig onEnhancePage 同口径。
local function is_material_screen()
    return hit("enhance/clear_all", TH.default, ROI.clearAll) ~= nil
end

local function is_enhance_page()
    return hit("enhance/interface_mark", TH.enhanceMark, ROI.enhanceMark) ~= nil
        or hit("enhance/interface_judge", TH.enhanceJudge, ROI.enhanceJudge) ~= nil
        or hit("enhance/page_title_servant", TH.pageTitleServant, ROI.skillTitle) ~= nil
end

local function enhance_page_evidence()
    local h = hit("enhance/interface_mark", TH.enhanceMark, ROI.enhanceMark)
    if h then return h end
    h = hit("enhance/interface_judge", TH.enhanceJudge, ROI.enhanceJudge)
    if h then return h end
    return hit("enhance/page_title_servant", TH.pageTitleServant, ROI.skillTitle)
end

local function on_ascend_page()
    return hit("enhance/back_menu_btn", TH.backMenu, ROI.backMenu) ~= nil
end

--- 再临结果页「前往强化从者」按钮：识别命中后点击，直接回强化页并保留已选从者（不绕回顶层菜单）。
local function tap_ascend_direct()
    local btn = hit("enhance/breakthrough_done", TH.default, ROI.breakthroughDone)
    if not btn then return false end
    tap_hit(btn)
    sleep(1500)
    if not refresh_ok() then return false end
    if is_enhance_page() then
        host.log("info", "已通过「前往强化从者」直接返回强化页")
        return true
    end
    return false
end

--- 返回命中（enhance/tap_hint 或 settle/tap_hint_core）；调用方可复用其同帧 token。
local function on_tap_hint_hit()
    local h = hit("enhance/tap_hint", TH.tapHint, ROI.tapHint)
    if h then return h end
    return hit("settle/tap_hint_core", TH.tapHintCore, ROI.resultTouch)
end

--- 从任意界面导航到强化合成页（或已在从者强化页）。含残留素材页/结果页/再临页处理。
local function navigate_to_synth()
    local deadline = Svc.now_ms() + 25000
    while true do
        check()
        if Svc.now_ms() > deadline then fail("未能进入强化菜单，停机保留现场") end
        refresh()
        if hit("enhance/overflow_close", TH.overflow, ROI.overflow) ~= nil then
            tap("enhance/overflow_close", TH.overflow, ROI.overflow)
            sleep(800)
        else
            if tap("enhance/recommend_close", TH.recommendClose, ROI.recommendClose) then
                sleep(800)
            else
                if hit("enhance/clear_all", TH.clearAllNav, ROI.clearAll) ~= nil then
                    tap("enhance/close_btn", TH.default, ROI.closeBtnWide)
                    sleep(1000)
                elseif is_skill_page() then
                    -- 误入技能强化页：点左上「关闭」回合成页（须在 enhance 页判定前，两页标题模板相似）。
                    tap("enhance/close_btn", TH.closeBtn, ROI.closeBtn)
                    sleep(1200)
                elseif hit("giftbox/礼物盒界面标志", 0.12, { x = 189, y = 5, w = 328, h = 145 }) ~= nil then
                    -- 礼物盒页底层透明文字会误命中 tap_hint：须在 onTapHint 前优先识别并点左上「关闭」。
                    tap("后退按钮", 0.03, ROI.backBtn)
                    sleep(1200)
                else
                    local hint = on_tap_hint_hit()
                    if hint then
                        if not tap("enhance/tap_hint", TH.tapHint, ROI.tapHint) then
                            if not tap_roi_evidenced(hint.tok, ROI.resultTouch, "点击提示继续") then
                                error("强化菜单点击提示继续失败", 0)
                            end
                        end
                        sleep(800)
                    elseif is_enhance_page() then
                        return "enhance"
                    elseif is_synth_page() then
                        return "synth"
                    elseif on_ascend_page() then
                        if not tap_ascend_direct() then
                            if not tap("enhance/back_menu_btn", TH.backMenu, ROI.backMenu) then
                                tap("enhance/goto_enhance_text", TH.default, ROI.goto)
                            end
                        end
                        sleep(1200)
                    elseif tap("enhance/menu_enhance_icon", TH.menuIcon, ROI.menuIcon) then
                        -- 图标行菜单浮层打开时先点「强化」入口。
                        sleep(1200)
                    elseif tap("enhance/notice_close", TH.noticeClose, ROI.noticeClose) then
                        -- 公告弹窗：紧阈值，且必须晚于已知页面判定，避免页面标题字芯误命中。
                        sleep(1000)
                    elseif tap("后退按钮", 0.03, ROI.backBtn) then
                        -- 通用「关闭」按钮（礼物盒/强化顶层等；主界面「通知」实测 0.078，0.03 紧阈值不误触）。
                        sleep(1200)
                    else
                        local a = tap("menu_cn", TH.menu, ROI.mainMenu)
                        local b = false
                        if not a then b = tap("inventory/menu", TH.invMenu, ROI.invMenu) end
                        if a or b then
                            sleep(800)
                        else
                            sleep(500)
                        end
                    end
                end
            end
        end
    end
end

--- 阶段 3 用：从任意界面回到从者强化页（再临页/礼物盒/结果页/合成页等残页，对齐 Zig navigateToEnhance）。
local function navigate_to_enhance_page()
    local deadline = Svc.now_ms() + 25000
    while true do
        check()
        if Svc.now_ms() > deadline then
            host.log("error", "未能进入从者强化界面，停机保留现场")
            return false
        end
        if not refresh_ok() then return false end
        if hit("enhance/overflow_close", TH.overflow, ROI.overflow) ~= nil then
            tap("enhance/overflow_close", TH.overflow, ROI.overflow)
            sleep(800)
        elseif tap("enhance/recommend_close", TH.recommendClose, ROI.recommendClose) then
            sleep(800)
        elseif hit("enhance/clear_all", TH.clearAllNav, ROI.clearAll) ~= nil then
            tap("enhance/close_btn", TH.default, ROI.closeBtnWide)
            sleep(1000)
        elseif is_skill_page() then
            tap("enhance/close_btn", TH.closeBtn, ROI.closeBtn)
            sleep(1200)
        elseif hit("giftbox/礼物盒界面标志", 0.12, { x = 189, y = 5, w = 328, h = 145 }) ~= nil then
            -- 礼物盒页底层透明文字会误命中 tap_hint：须在 onTapHint 前优先识别并点左上「关闭」。
            tap("后退按钮", 0.03, ROI.backBtn)
            sleep(1200)
        else
            local hint = on_tap_hint_hit()
            if hint then
                if not tap("enhance/tap_hint", TH.tapHint, ROI.tapHint) then
                    if not tap_roi_evidenced(hint.tok, ROI.resultTouch, "点击提示继续") then
                        error("返回强化页点击提示继续失败", 0)
                    end
                end
                sleep(800)
            elseif is_enhance_page() then
                return true
            elseif on_ascend_page() then
                if not tap_ascend_direct() then
                    if not tap("enhance/back_menu_btn", TH.backMenu, ROI.backMenu) then
                        tap("enhance/goto_enhance_text", TH.default, ROI.goto)
                    end
                end
                sleep(1200)
            elseif tap("enhance/menu_enhance_icon", TH.menuIcon, ROI.menuIcon) then
                sleep(1200)
            elseif is_synth_page() then
                local bar = hit("enhance/servant_up_bar", TH.bar, ROI.bars)
                if bar then
                    tap_hit(bar)
                    sleep(1200)
                else
                    local sx = 950 / 1280
                    swipe_checked(sx, 240 / 720, sx, 520 / 720, 800)
                    sleep(600)
                end
            elseif tap("enhance/notice_close", TH.noticeClose, ROI.noticeClose) then
                sleep(1000)
            elseif tap("后退按钮", 0.03, ROI.backBtn) then
                sleep(1200)
            else
                local a = tap("menu_cn", TH.menu, ROI.mainMenu)
                local b = false
                if not a then b = tap("inventory/menu", TH.invMenu, ROI.invMenu) end
                if a or b then
                    sleep(800)
                else
                    sleep(500)
                end
            end
        end
    end
end

--- 确保「从者强化」条可见（合成页顶部）：优先拖滚动条回顶，识别不到滑块才回退内容滑动。
local function ensure_servant_bar()
    for _ = 1, 4 do
        check()
        refresh()
        local bar = hit("enhance/servant_up_bar", TH.bar, ROI.bars)
        if bar then return bar end
        local r = scrollbar.scroll_to_top({
            top_tip_roi = ROI.synthTopTip,
            should_continue = function() return is_synth_page() end,
        })
        if r == "left_page" then fail("回顶过程中离开了强化菜单，停机保留现场") end
        if r == "fallback" then
            -- 内容下拉回顶（端点来自列表区矩形）。
            local x = (ROI.bars.x + ROI.bars.w / 2) / 1280
            swipe_checked(x, (ROI.bars.y + 160) / 720, x, (ROI.bars.y + 440) / 720, 600, 100)
            sleep(600)
        end
    end
    refresh()
    local last = hit("enhance/servant_up_bar", TH.bar, ROI.bars)
    if not last then fail("回顶后仍未识别到「从者强化」条，停机保留现场") end
    return last
end

local function enter_enhance_page()
    refresh()
    local bar = hit("enhance/servant_up_bar", TH.bar, ROI.bars)
    if not bar then fail("进入从者强化页前未识别到「从者强化」条，停机保留现场") end
    tap_hit(bar)
    local deadline = Svc.now_ms() + 8000
    while Svc.now_ms() < deadline do
        check()
        sleep(600)
        refresh()
        if is_enhance_page() then return end
    end
    fail("点击「从者强化」条后未进入从者强化页，停机保留现场")
end

-- ---------------------------------------------------------------------------
-- 选人
-- ---------------------------------------------------------------------------

local function is_list_open()
    return hit("bond_fill/icon_scale_dense", TH.default, SEL.zoom) ~= nil
        or hit("bond_fill/icon_scale_large", TH.default, SEL.zoom) ~= nil
        or hit("inventory/icon_scale_small", TH.default, SEL.zoom) ~= nil
end

--- 从强化页（未选人「+」/已选人「重新选择」）打开从者选择列表。
local function open_select_list()
    refresh()
    if is_list_open() then return true end
    local a = tap("enhance/servant_select_plus", TH.default, SEL.panel)
    local b = false
    if not a then b = tap("enhance/reselect_btn", TH.default, SEL.reselect) end
    if not (a or b) then return false end
    sleep(1500)
    refresh()
    return is_list_open()
end

-- ---------------------------------------------------------------------------
-- OCR / 文本解析
-- ---------------------------------------------------------------------------

local function parse_first_int(text)
    local value = -1
    local seen = false
    for i = 1, #text do
        local c = string.sub(text, i, i)
        local b = string.byte(c)
        if b >= 48 and b <= 57 then
            if value < 0 then value = 0 end
            value = value * 10 + (b - 48)
            seen = true
            if value > 1000000 then return nil end
        elseif seen and c ~= "," and c ~= "." then
            break
        end
    end
    if not seen then return nil end
    return value
end

local function ocr_level(roi)
    local text = ocr_safe(roi)
    local v = parse_first_int(text)
    if v == nil or v < 1 or v > 120 then return nil end
    return v
end

local function parse_selected_count_text(text)
    local slash = string.find(text, "/", 1, true)
    if not slash then return nil end
    local head = trim(string.sub(text, 1, slash - 1))
    local begin = #head
    while begin > 0 do
        local c = string.sub(head, begin, begin)
        if c >= "0" and c <= "9" then
            begin = begin - 1
        else
            break
        end
    end
    if begin == #head then return nil end
    local v = tonumber(string.sub(head, begin + 1))
    if v == nil or v < 0 or v > 20 then return nil end
    return v
end

local function selected_count()
    local text = ocr_safe(ROI.selectedCount)
    return parse_selected_count_text(text)
end

local function selected_count_robust()
    local text = string.gsub(ocr_safe(ROI.selectedCount), "%s", "")
    local m = string.match(text, "(%d+)/(%d+)")
    if m then return tonumber(m) end
    return selected_count()
end

local function ember_star_from_name(text)
    if string.find(text, "业火", 1, true) then return 5 end
    if string.find(text, "猛火", 1, true) then return 4 end
    if string.find(text, "大火", 1, true) then return 3 end
    if string.find(text, "灯火", 1, true) then return 2 end
    if string.find(text, "种火", 1, true) then return 1 end
    return nil
end

local function is_fou_name(text)
    return string.find(text, "英灵结晶", 1, true) ~= nil
        or string.find(text, "芙芙", 1, true) ~= nil
end

local function star_enabled(opts, star)
    if star < 1 or star > 5 then return false end
    return opts.useStar[star] == true
end

local function ascend_caps(rarity)
    if rarity == 5 then return { 50, 60, 70, 80, 90 } end
    if rarity == 4 then return { 40, 50, 60, 70, 80 } end
    if rarity == 3 then return { 30, 40, 50, 60, 70 } end
    if rarity == 2 then return { 25, 35, 45, 55, 65 } end
    if rarity == 1 then return { 20, 30, 40, 50, 60 } end
    if rarity == 0 then return { 25, 35, 45, 55, 65 } end
    return { 60, 60, 60, 60, 60 }
end

local function rarity_cap(rarity)
    if rarity == 0 then return 65 end
    if rarity == 1 then return 60 end
    if rarity == 2 then return 65 end
    if rarity == 3 then return 70 end
    if rarity == 4 then return 80 end
    if rarity == 5 then return 90 end
    return 90
end

local function resolve_target_level(opts, rarity)
    if opts.targetLevel >= 1 then return math.min(120, opts.targetLevel) end
    if rarity ~= nil then return rarity_cap(rarity) end
    return 90
end

local function predicted_level()
    local rois = {
        ROI.predictedLevel,
        { x = 1100, y = 530, w = 170, h = 50 },
        { x = 1050, y = 520, w = 230, h = 70 },
    }
    for _, roi in ipairs(rois) do
        local t = string.gsub(ocr_safe(roi), ",", "")
        local last = nil
        for run in string.gmatch(t, "%d+") do last = run end
        if last then
            local v = tonumber(last)
            if v ~= nil and v >= 1 and v <= 120 then return v end
        end
    end
    return nil
end

local function qp_cost_preview()
    local text = ocr_safe(ROI.qpCost)
    return ember_plan.parse_first_int_loose(text)
end

local function parse_fou_value(text)
    -- 去掉千分位逗号与空白（如「1,000/2,000」或末尾少读一位的「1,000/2,00」），避免把 1,000 误读成 0。
    local t = string.gsub(text, "[Oo]", "0")
    t = string.gsub(t, "[,%s]", "")
    local m1 = string.match(t, "(%d+)/(%d+)")
    if m1 then return tonumber(m1) end
    for run in string.gmatch(t, "%d+") do
        local v = tonumber(run)
        if v ~= nil and v <= 2000 then return v end
    end
    return nil
end

local function read_fou_bonus()
    return {
        hp = parse_fou_value(ocr_safe(ROI.fouHp)),
        atk = parse_fou_value(ocr_safe(ROI.fouAtk)),
    }
end

local function hit_rect(h)
    return {
        x = math.max(0, js_round(h.x - h.w / 2)),
        y = math.max(0, js_round(h.y - h.h / 2)),
        w = math.max(1, js_round(h.w)),
        h = math.max(1, js_round(h.h)),
    }
end

local function hit_is_light(h)
    local c = avg_color_checked(hit_rect(h))
    local mn = math.min(c.r, c.g, c.b)
    -- 未选中为蓝底（min≈50），选中后变亮白/高亮（min≥120）；用最小通道区分蓝底。
    return mn >= 120
end

--- 第一张素材卡长按后红框检测（红框为动态状态：采样卡片四周边缘条带平均红色占比）。
local function fou_first_card_red_border()
    local cx = GRID_COL0_X
    local cy = GRID_ROW0_Y
    local strips = {
        { x = cx - 54, y = cy - 68, w = 108, h = 6 },
        { x = cx - 54, y = cy + 62, w = 108, h = 6 },
        { x = cx - 60, y = cy - 59, w = 6, h = 118 },
        { x = cx + 54, y = cy - 59, w = 6, h = 118 },
    }
    local sr, sg, sb = 0, 0, 0
    for _, r in ipairs(strips) do
        local c = avg_color_checked(r)
        sr = sr + c.r
        sg = sg + c.g
        sb = sb + c.b
    end
    local r = sr / #strips
    local g = sg / #strips
    local b = sb / #strips
    return r > 160 and g < 120 and b < 120 and (r - g) > 80 and (r - b) > 80
end

local function parse_delta_int(text)
    local raw = string.gsub(text, "[Oo]", "0")
    raw = string.gsub(raw, ",", "")
    raw = string.gsub(raw, "%s", "")
    local last = nil
    for run in string.gmatch(raw, "%d+") do last = run end
    if last then
        local v = tonumber(last)
        if v == nil or v ~= v or v == math.huge or v < 0 or v > 1000 then return nil end
        return v
    end
    -- 极小字号下 0 常被 OCR 忽略；只有读到强化标签文字时才按 0 处理。
    if string.find(raw, "强化", 1, true) or string.find(raw, "化", 1, true) then return 0 end
    return nil
end

--- 读「强化结果预测」的 生命值强化/攻击力强化 数值（选中>0 时看右列预测；选中=0 时只有左列当前值）。
local function read_preview_delta(side)
    if side == nil then side = "right" end
    local hp_roi = side == "right" and ROI.previewHp or ROI.previewHpLeft
    local atk_roi = side == "right" and ROI.previewAtk or ROI.previewAtkLeft
    for i = 0, 3 do
        local hp = parse_delta_int(ocr_safe(hp_roi))
        local atk = parse_delta_int(ocr_safe(atk_roi))
        if hp ~= nil and atk ~= nil then return { hp = hp, atk = atk } end
        if i < 3 then
            sleep(90)
            refresh_ok()
        end
    end
    return nil
end

--- 状态轮询：刷新画面直到 cond 成立或超时（替代固定 sleep）。
local function wait_until(cond, timeout_ms, interval_ms)
    if interval_ms == nil then interval_ms = 80 end
    local deadline = Svc.now_ms() + timeout_ms
    while true do
        if not refresh_ok() then return false end
        if cond() then return true end
        if Svc.now_ms() >= deadline then return false end
        sleep(interval_ms)
    end
end

--- 等待区域画面稳定（连续两帧 diff 小于阈值），避免固定 long sleep。
local function wait_stable(roi, timeout_ms, interval_ms)
    if timeout_ms == nil then timeout_ms = 800 end
    if interval_ms == nil then interval_ms = 60 end
    local deadline = Svc.now_ms() + timeout_ms
    local prev = snapshot_checked(roi)
    while true do
        if Svc.now_ms() >= deadline then return true end
        sleep(interval_ms)
        if not refresh_ok() then return false end
        local now = snapshot_checked(roi)
        if diff_ratio_checked(prev, roi) < 0.008 then return true end
        prev = now
    end
end

local function normalize_ocr_text(t)
    return (string.gsub(string.gsub(string.gsub(string.gsub(string.gsub(string.gsub(
        string.gsub(string.gsub(string.gsub(string.gsub(string.gsub(string.gsub(
            t, "%s", ""), ":", ""), "：", ""), "·", ""), "%.", ""), ",", ""),
        "，", ""), "。", ""), "%(", ""), "%)", ""), "（", ""), "）", ""))
end

--- 强化页左侧从者名（动态文本，OCR）；用于数值核验因芙芙加成/OCR 抖动失败时确认身份。
local function enhance_servant_name()
    local rois = {
        { x = 150, y = 625, w = 110, h = 20 },
        { x = 135, y = 623, w = 140, h = 24 },
        { x = 115, y = 623, w = 180, h = 24 },
    }
    for _, roi in ipairs(rois) do
        local t = normalize_ocr_text(ocr_safe(roi))
        if utf16_len(t) >= 2 then return t end
    end
    return ""
end

-- ---------------------------------------------------------------------------
-- native 查询封装与身份核验
-- ---------------------------------------------------------------------------

local function call_locate(servant_id, banned)
    local args = { servant_id = servant_id, banned = json.array(banned), layout = "enhance" }
    local pok, res, err = pcall(host.call_native, "fgo.servant-locate", args)
    if not pok then
        fail("fgo.servant-locate 查询失败: " .. tostring(res))
    end
    if err ~= nil or type(res) ~= "table" then
        fail("fgo.servant-locate 查询失败: " .. tostring(err or "empty result"))
    end
    return res
end

local function call_verify(servant_id)
    local pok, res, err = pcall(host.call_native, "fgo.servant-verify", { servant_id = servant_id })
    if not pok then
        fail("fgo.servant-verify 查询失败: " .. tostring(res))
    end
    if err ~= nil or type(res) ~= "table" then
        fail("fgo.servant-verify 查询失败: " .. tostring(err or "empty result"))
    end
    return res
end

local function call_info(servant_id)
    local pok, res, err = pcall(host.call_native, "fgo.servant-info", { servant_id = servant_id })
    if not pok then
        fail("fgo.servant-info 查询失败: " .. tostring(res))
    end
    if err ~= nil or type(res) ~= "table" then
        fail("fgo.servant-info 查询失败: " .. tostring(err or "empty result"))
    end
    return res
end

--- 目标从者核验：优先原生数值核验；若强化页已选人且等级通过但数值因芙芙加成不匹配，用左下列表名复核身份。
local function verify_selected_target(servant_id)
    local v = call_verify(servant_id)
    if v.ok == true then return true end
    if v.level_ok ~= true or v.plus_present == true then return false end
    local info = call_info(servant_id)
    local name_raw = info.name
    if type(name_raw) ~= "string" then name_raw = "" end
    local want = normalize_ocr_text(name_raw)
    if want == "" then return false end
    local got = enhance_servant_name()
    if got == "" then return false end
    if got == want then return true end
    -- OCR 可能漏字/错一字：仅在长度接近（差值 ≤1）时允许包含匹配，避免把「原版〔Alter〕」误当「原版」。
    if math.abs(utf16_len(got) - utf16_len(want)) <= 1
        and utf16_len(got) >= math.max(3, utf16_len(want) - 1)
        and (string.find(want, got, 1, true) ~= nil or string.find(got, want, 1, true) ~= nil) then
        return true
    end
    return false
end

-- ---------------------------------------------------------------------------
-- 筛选面板与滚动条辅助
-- ---------------------------------------------------------------------------

--- 把筛选面板右侧滚动条拖回顶部（状态驱动：已在顶部零滑动）。
local function scroll_filter_panel_top()
    if not refresh_ok() then return false end
    if scrollbar.is_scrollbar_at_top(PANEL_SCROLL_OPTS) then return true end
    local r = scrollbar.scroll_to_top(PANEL_SCROLL_OPTS)
    if r == "reached" then return true end
    if scrollbar.is_scrollbar_at_top(PANEL_SCROLL_OPTS) then return true end
    -- 找不到滑块时回退内容下滑（实测极少见），仍用短状态轮询。
    host.log("warn", "筛选面板滚动条回顶结果=" .. tostring(r) .. "，回退内容滑动回顶")
    for _ = 1, 4 do
        if scrollbar.is_scrollbar_at_top(PANEL_SCROLL_OPTS) then return true end
        swipe_checked(700 / 1280, 180 / 720, 700 / 1280, 500 / 720, 350)
        wait_stable({ x = 200, y = 150, w = 900, h = 470 }, 350, 60)
    end
    return scrollbar.is_scrollbar_at_top(PANEL_SCROLL_OPTS)
end

--- 把筛选面板滚动条拖到「种类」区位置（thumb_top 约 y=212），并轮询等芙芙按钮可见。
local function scroll_filter_panel_to_kinds()
    if not refresh_ok() then return false end
    if hit("archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel) ~= nil then return true end
    for attempt = 0, 2 do
        local thumb = hit("scrollbar/thumb_top", 0.02, PANEL_SCROLL_OPTS.track_roi)
        if not thumb then
            host.log("warn", "筛选面板滚动到种类：未识别到滚动条滑块")
            return false
        end
        local targetY = 243 + attempt * 8
        host.log("info", "筛选面板滚动到种类：滑块中心=(" .. tostring(thumb.x) .. "," .. tostring(thumb.y)
            .. ") 目标 y=" .. tostring(targetY))
        swipe_checked(thumb.x / 1280, thumb.y / 720, thumb.x / 1280, targetY / 720, 320, 70)
        if wait_until(function()
            return hit("archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel) ~= nil
        end, 600, 60) then
            return true
        end
        local t2 = hit("scrollbar/thumb_top", 0.02, PANEL_SCROLL_OPTS.track_roi)
        local desc = "null"
        if t2 then desc = "(" .. tostring(t2.x) .. "," .. tostring(t2.y) .. ")" end
        host.log("info", "筛选面板滚动到种类：拖动后滑块中心=" .. desc)
    end
    return false
end

--- 将素材选择列表滚动条拖回顶部；无滚动条时回退内容下滑。
local function scroll_material_list_top()
    if not refresh_ok() then return false end
    for _ = 1, 2 do
        if scrollbar.is_scrollbar_at_top(MATERIAL_SCROLL_OPTS) then return true end
        local r = scrollbar.scroll_to_top(MATERIAL_SCROLL_OPTS)
        if r == "reached" then return true end
        if r == "left_page" then return false end
    end
    -- 卡片极少时可能不显示滚动条（天然在顶）；此时简单探测是否已无可滚。
    if hit("scrollbar/thumb_top", 0.02, MATERIAL_SCROLL_OPTS.track_roi) == nil then return true end
    host.log("warn", "素材列表滚动条回顶未确认，回退内容滑动回顶")
    for _ = 1, 4 do
        swipe_checked(600 / 1280, 220 / 720, 600 / 1280, 560 / 720, 320)
        wait_stable({ x = 80, y = 170, w = 920, h = 520 }, 320, 60)
    end
    return true
end

--- 在素材/选人筛选面板内按：重置 → 滚动条回顶 → 选星级/职阶/种类 → 决定。
--- 任一状态不符合即 fail-closed 返回错误原因。
local function panel_open()
    return hit("archive/decide_btn", KIND_BLUE_TH, ROI.filterDecide) ~= nil
        or hit("enhance/filter_decide", TH.default, SEL.filterDecide) ~= nil
end

local function open_filter_panel_fast(filter_btn_roi)
    local fb = hit("enhance/filter_btn_active", 0.01, filter_btn_roi)
    if not fb then fb = hit("enhance/filter_btn", TH.default, filter_btn_roi) end
    if not fb then return false end
    tap_hit(fb)
    if not wait_until(panel_open, 1400, 70) then return false end
    -- 等弹窗入场动画完全稳定，避免紧随其后的「回到初始设定」点击被动画吞掉。
    wait_stable({ x = 180, y = 130, w = 920, h = 470 }, 600, 60)
    sleep(150)
    return refresh_ok()
end

local function reset_filter_panel_fast()
    local rh = hit("enhance/filter_reset", TH.default, SEL.filterReset)
    if not rh then rh = hit("giftbox/初始设定按钮", 0.25, { x = 100, y = 590, w = 320, h = 90 }) end
    if not rh then return false end
    local roi = { x = 180, y = 130, w = 920, h = 470 }
    local before = snapshot_checked(roi)
    tap_hit(rh)
    -- 等重置动画真正改变面板像素后再继续（本来就全默认时最多等 450ms）。
    wait_until(function() return diff_ratio_checked(before, roi) > 0.008 end, 450, 50)
    wait_stable(roi, 450, 50)
    return refresh_ok()
end

local function decide_filter_panel_fast()
    local decide = hit("enhance/filter_decide", TH.default, SEL.filterDecide)
    if not decide then decide = hit("archive/decide_btn", KIND_BLUE_TH, ROI.filterDecide) end
    if not decide then return false end
    tap_hit(decide)
    return wait_until(function() return not panel_open() end, 1300, 70)
end

--- 按目标从者的星级 + 职阶应用选人筛选：先回到初始设定，再只选目标星级/职阶，最后决定。
--- 任何一步识别/状态校验失败都 fail-closed，不在未筛选列表上盲找。
local function apply_servant_select_filter(info)
    local rarity = info.rarity
    if type(rarity) ~= "number" or rarity < 1 or rarity > 5 then
        fail("目标从者稀有度异常（" .. tostring(rarity) .. "），无法应用选人筛选")
    end
    local class_raw = info["class"]
    if type(class_raw) ~= "string" then class_raw = "" end
    local cls = string.lower(class_raw)
    local class_tpl = SERVANT_CLASS_TPL[cls]
    if not class_tpl then
        fail("目标从者职阶未识别（" .. tostring(info["class"]) .. "），无法应用选人筛选")
    end
    local star_tpl = "archive/star" .. tostring(rarity)

    refresh()
    if not open_filter_panel_fast(SEL.filterBtn) then fail("未能打开选人筛选面板，停机保留现场") end
    if not reset_filter_panel_fast() then fail("选人筛选面板未找到「回到初始设定」按钮，拒绝在旧筛选上选人") end
    if not scroll_filter_panel_top() then fail("选人筛选面板滚动条回顶失败，停机保留现场") end

    -- 选目标星级（未选中蓝底紧裁模板 → 点击 → 蓝底模板消失且按钮变亮）；
    -- 弹窗刚入场时重置点击偶发被动画吞掉，未命中蓝底模板时重试一次重置。
    local star_hit = nil
    for pass = 0, 1 do
        star_hit = hit(star_tpl, 0.02, ROI.starRow)
        if star_hit and not hit_is_light(star_hit) then break end
        if pass == 0 then
            host.log("warn", "选人筛选重置后 " .. star_tpl .. " 仍为选中/不可见态，重试一次重置")
            if not reset_filter_panel_fast() then fail("选人筛选面板重试重置失败，停机保留现场") end
            if not scroll_filter_panel_top() then fail("选人筛选面板滚动条回顶失败，停机保留现场") end
        else
            star_hit = nil
        end
    end
    if not star_hit then fail("选人筛选面板未找到星级按钮 " .. star_tpl .. "（重试重置后仍未复位），停机保留现场") end
    if hit_is_light(star_hit) then fail("选人筛选重置后星级按钮仍为选中态 " .. star_tpl .. "，停机保留现场") end
    tap_hit(star_hit)
    if not wait_until(function() return hit(star_tpl, 0.02, ROI.starRow) == nil end, 900, 70) then
        fail("选人筛选星级按钮未确认切换为选中态 " .. star_tpl .. "，停机保留现场")
    end
    if not wait_until(function() return hit_is_light(star_hit) end, 600, 70) then
        fail("选人筛选星级按钮颜色未变亮 " .. star_tpl .. "，停机保留现场")
    end

    -- 选目标职阶（当前视图内全部职阶按钮可见；仍直接状态校验）
    local cls_hit = hit(class_tpl, 0.015, ROI.filterPanel)
    if not cls_hit then fail("选人筛选面板未找到职阶按钮 " .. class_tpl .. "，停机保留现场") end
    if hit_is_light(cls_hit) then fail("选人筛选重置后职阶按钮仍为选中态 " .. class_tpl .. "，停机保留现场") end
    tap_hit(cls_hit)
    if not wait_until(function() return hit(class_tpl, 0.015, ROI.filterPanel) == nil end, 900, 70) then
        fail("选人筛选职阶按钮未确认切换为选中态 " .. class_tpl .. "，停机保留现场")
    end
    if not wait_until(function() return hit_is_light(cls_hit) end, 600, 70) then
        fail("选人筛选职阶按钮颜色未变亮 " .. class_tpl .. "，停机保留现场")
    end

    if not decide_filter_panel_fast() then fail("选人筛选面板决定失败/未关闭，停机保留现场") end
    host.log("info", "选人筛选已应用：★" .. tostring(rarity) .. " + " .. cls)
end

--- 使用右侧滚动条将选人列表拖回顶部；失败则回退短距离内容下滑并复核。
local function swipe_list(from_ratio, to_ratio, ms)
    list_nav.swipe_rect(SEL.list, from_ratio, to_ratio, ms)
end

local function scroll_select_list_top()
    if not refresh_ok() then return false end
    -- 筛选后条目极少（如仅 1 名从者）时无滚动条，天然在顶部，直接返回。
    if not scrollbar.is_scrollbar_at_top(SELECT_SCROLL_OPTS)
        and hit("scrollbar/thumb_top", 0.02, SELECT_SCROLL_OPTS.track_roi) == nil
        and hit("scrollbar/thumb_bottom", 0.02, SELECT_SCROLL_OPTS.track_roi) == nil then
        return true
    end
    -- 列表刷新/缩放动画期间滚动条可能短暂未渲染：稍等再识别，最多重试 3 次。
    for _ = 1, 3 do
        if scrollbar.is_scrollbar_at_top(SELECT_SCROLL_OPTS) then return true end
        local r = scrollbar.scroll_to_top(SELECT_SCROLL_OPTS)
        if r == "reached" then return true end
        if r == "left_page" then return false end
        sleep(450)
        if not refresh_ok() then return false end
    end
    host.log("warn", "选人列表滚动条回顶未能确认，回退内容滑动回顶")
    local prev = snapshot_checked(SEL.list)
    for _ = 1, 6 do
        if scrollbar.is_scrollbar_at_top(SELECT_SCROLL_OPTS) then return true end
        swipe_list(0.12, 0.78, 600)
        sleep(450)
        if not refresh_ok() then return false end
        local now = snapshot_checked(SEL.list)
        if diff_ratio_checked(prev, SEL.list) < 0.01 then break end
        prev = now
    end
    scrollbar.is_scrollbar_at_top(SELECT_SCROLL_OPTS)
    return true
end

--- 在从者强化页选中目标从者：头像定位/身份核验在 Zig 只读查询，翻页/黑名单/多帧采样/点击在 Lua。
local function select_servant(servant_id)
    refresh()
    local on_enhance = is_enhance_page() and not is_list_open() and not is_material_screen()
    if on_enhance then
        -- 空槽（有「+」）说明尚未选人，直接打开列表，避免白跑 3 次核验。
        local no_servant = hit("enhance/servant_select_plus", TH.default, SEL.panel) ~= nil
        if not no_servant then
            -- 已在强化页且已选从者：先复用当前选择，不轻易点「重新选择从者」清空已选目标。
            local ok = false
            for try_n = 0, 2 do
                if ok then break end
                if try_n > 0 then
                    sleep(450)
                    if not refresh_ok() then break end
                end
                ok = verify_selected_target(servant_id)
            end
            if ok then
                host.log("info", "当前已选中目标从者，跳过选人")
                return
            end
            fail("强化页已选从者但身份/数值核验重试 3 次仍失败，为避免误清空已选从者停机保留现场")
        end
    end
    if not open_select_list() then fail("未能打开从者选择列表（「+」/重新选择均未命中），停机保留现场") end
    local info = call_info(servant_id)
    apply_servant_select_filter(info)
    if not list_scale.ensure_finest_list() then fail("从者选择列表未能切到最密档（4x4），停机保留现场") end
    -- 用右侧滚动条拖回顶部，不再盲滑。
    if not scroll_select_list_top() then host.log("warn", "选人列表回顶未确认，从当前可见页开始查找") end
    local banned = {}
    local last_click = nil
    for _ = 0, 39 do
        check()
        if not refresh_ok() then fail("选人列表刷新失败，停机保留现场") end
        local located = nil
        for _, delay in ipairs(EXP_SAMPLE_DELAYS_MS) do
            if delay > 0 then sleep(delay) end
            check()
            local r = call_locate(servant_id, banned)
            if r.found == true then
                located = r
                break
            end
        end
        if located then
            if type(located.hitId) ~= "number" then
                fail("头像定位命中但缺少可点击 hitId，停机保留现场")
            end
            host.log("info", string.format("选人候选 score=%.3f second=%.3f at (%s,%s)",
                located.score, located.second, tostring(located.center.x), tostring(located.center.y)))
            tap_token(located.hitId, "头像定位")
            last_click = { x = located.center.x, y = located.center.y }
            -- 点击后等待转场到强化页并核验目标（OCR 偶发失败时多试几次，避免把成功点击误判为选错）。
            local verified = false
            local left_list = false
            for _ = 1, 8 do
                if verified then break end
                sleep(450)
                if not refresh_ok() then fail("核验刷新画面失败，停机保留现场") end
                if not is_list_open() then
                    left_list = true
                    if not is_material_screen() and verify_selected_target(servant_id) then
                        verified = true
                        break
                    end
                end
            end
            if verified then return end
            if left_list then
                fail("点击从者后已离开列表但目标从者核验失败，停机保留现场")
            end
            -- 仍在列表页：把最近一次点击位置加入黑名单，在同一页继续（不翻页）。
            if last_click then
                banned[#banned + 1] = { x = last_click.x, y = last_click.y }
            end
            if not open_select_list() then fail("选错从者后无法重新打开列表，停机保留现场") end
            if not list_scale.ensure_finest_list() then
                fail("重新打开列表后未能切到最密档（4x4），停机保留现场")
            end
        else
            -- 未找到：先判断是否已经到底；到底后不再重复空滑。
            if scrollbar.is_scrollbar_at_bottom(SELECT_SCROLL_OPTS) then
                local cls_info = info["class"]
                fail("选人列表已滚动到底部仍未定位到目标从者（筛选 " .. tostring(info.rarity) .. "★/"
                    .. tostring(cls_info) .. "），停机保留现场")
            end
            local before = snapshot_checked(SEL.list)
            swipe_list(0.75, 0.07, 800)
            sleep(500)
            if not refresh_ok() then fail("选人列表翻页刷新失败，停机保留现场") end
            if diff_ratio_checked(before, SEL.list) < 0.01 then
                fail("选人列表翻页后画面无变化（已到底），仍未定位到目标从者，停机保留现场")
            end
        end
    end
    fail("选人列表翻页 40 轮仍未定位到目标从者，停机保留现场")
end

-- ---------------------------------------------------------------------------
-- 素材页辅助
-- ---------------------------------------------------------------------------

--- 打开素材选择页并确认已进入（已选计数可读或清除按钮可见）。
local function open_material_screen()
    if not refresh_ok() then return false end
    local slot_hit = hit("enhance/slot_mark", TH.default, ROI.slot)
    if slot_hit then
        tap_hit(slot_hit)
    else
        -- 几何点击素材槽位：须有同帧强化页识别证据 token，缺证据 fail-closed。
        local ev = enhance_page_evidence()
        if not ev then
            host.log("error", "强化从者: openMaterialScreen 缺少同帧强化页识别证据，拒绝点击素材槽位")
            return false
        end
        if not tap_roi_evidenced(ev.tok, ROI.slot, "素材槽位") then
            return false
        end
    end
    return wait_until(function()
        return hit("enhance/clear_all", TH.default, ROI.clearAll) ~= nil or selected_count() ~= nil
    end, 3200, 100)
end

--- 清空预选素材并确认槽位为空（对齐 MaaFgo：清不掉就停机让用户手动清）。
local function clear_preselected()
    if not refresh_ok() then return false end
    -- enhance/slot_mark 匹配的是空槽位「+」：命中说明已为空，未命中说明有预选素材待清除。
    if hit("enhance/slot_mark", TH.default, ROI.slot) then return true end
    if not open_material_screen() then
        host.log("error", "未能进入素材选择页确认预选素材，停机；请在游戏中点「清除全部选择」后重试")
        return false
    end
    list_scale.ensure_dense_list()
    if not tap("enhance/clear_all", TH.default, ROI.clearAll) then
        host.log("error", "素材选择页未命中「清除全部选择」按钮，无法确认已清空预选素材，停机")
        return false
    end
    sleep(700)
    if not refresh_ok() then return false end
    local n = selected_count()
    if n ~= 0 then
        host.log("error", "清除预选素材后未能确认计数为 0（OCR=" .. tostring(n) .. "），停机；请在游戏中手动清除后重试")
        return false
    end
    if not tap("enhance/confirm_btn", TH.default, ROI.confirmAction) then
        -- 无预选时「决定」置灰不命中模板：点左上「关闭」退出素材页。
        tap("enhance/close_btn", TH.default, ROI.closeBtnWide)
    end
    sleep(1000)
    if not refresh_ok() then return false end
    if hit("enhance/clear_all", TH.default, ROI.clearAll) then
        host.log("error", "清除后仍停留在素材选择页，停机保留现场")
        return false
    end
    -- slot_mark 匹配的是空槽位「+」，回到强化页必然命中，不能用作已清空判据；以强化页标题命中为准。
    return hit("enhance/page_title_servant", TH.pageTitleServant, ROI.skillTitle) ~= nil
end

local function is_first_card_unselectable()
    if hit("enhance/card_cap_unselectable", TH.cardUnselectable, ROI.firstCard) ~= nil then
        return "已达上限/不可选对象"
    end
    if hit("enhance/card_unselectable", TH.cardUnselectable, ROI.firstCard) ~= nil then
        return "非选择对象"
    end
    return nil
end

local function grid_card_name_roi(cx, cy)
    return { x = cx - 52, y = cy + 32, w = 104, h = 28 }
end

--- 网格素材卡片几何点击：用卡片名区域同帧 OCR 行 token 作为证据，缺失时退回同帧素材页模板 token；
--- 仍无同帧识别证据则 fail-closed 拒绝点击。
local function tap_grid_card(cx, cy, what)
    local name_roi = grid_card_name_roi(cx, cy)
    local tok = ocr_line_token(name_roi)
    if tok == nil then
        local page_hit = hit("enhance/clear_all", TH.default, ROI.clearAll)
        if page_hit then tok = page_hit.tok end
    end
    if tok == nil then
        host.log("error", "强化从者: " .. tostring(what) .. " 缺少同帧识别证据 token，拒绝点击（fail-closed）")
        return false
    end
    return tap_roi_evidenced(tok, { x = cx, y = cy, w = 1, h = 1 }, what)
end

--- 在素材选择页筛选面板内只选「★1 + ★2 + ★3 + 芙芙」，多重校验排除 4★/5★ 与其他种类，任一异常 fail-closed。
local function apply_fou3_filter()
    if not open_filter_panel_fast({ x = 800, y = 80, w = 300, h = 110 }) then
        host.log("error", "1~3★芙芙：素材筛选面板未能打开")
        return false
    end
    -- 1) 先「回到初始设定」重置旧筛选
    if not reset_filter_panel_fast() then
        host.log("error", "1~3★芙芙：筛选面板未找到「回到初始设定」按钮")
        return false
    end
    -- 2) 滚动条回到顶部，再从最上方选稀有度
    if not scroll_filter_panel_top() then
        host.log("error", "1~3★芙芙：筛选面板滚动条回顶失败")
        return false
    end
    local star_tpls = { "archive/star5", "archive/star4", "archive/star3", "archive/star2", "archive/star1" }
    for pass = 0, 1 do
        local ok = true
        for _, tpl in ipairs(star_tpls) do
            local h = hit(tpl, STAR_BLUE_TH, ROI.starRow)
            if not h or hit_is_light(h) then
                host.log("warn", "1~3★芙芙：重置后星级按钮状态异常（" .. tpl .. "）"
                    .. (pass == 0 and "，重试一次重置" or "，拒绝继续"))
                ok = false
                break
            end
        end
        if ok then break end
        if pass == 0 then
            reset_filter_panel_fast()
            scroll_filter_panel_top()
        else
            return false
        end
    end
    for _, tpl in ipairs({ "archive/star3", "archive/star2", "archive/star1" }) do
        local h_now = hit(tpl, STAR_BLUE_TH, ROI.starRow)
        if not h_now then
            host.log("error", "1~3★芙芙：点击前未能重新定位 " .. tpl .. " 按钮，拒绝继续")
            return false
        end
        tap_hit(h_now)
        if not wait_until(function() return hit(tpl, STAR_BLUE_TH, ROI.starRow) == nil end, 900, 70) then
            host.log("error", "1~3★芙芙：" .. tpl .. " 稀有度未确认切换为选中态，拒绝继续")
            return false
        end
        if not wait_until(function() return hit_is_light(h_now) end, 600, 70) then
            local c = avg_color_checked(hit_rect(h_now))
            host.log("error", "1~3★芙芙：" .. tpl .. " 按钮颜色未变亮，拒绝继续（rgb="
                .. tostring(js_round(c.r)) .. "," .. tostring(js_round(c.g)) .. "," .. tostring(js_round(c.b)) .. "）")
            return false
        end
    end
    -- 严禁 4★/5★ 被选中
    for _, tpl in ipairs({ "archive/star5", "archive/star4" }) do
        if hit(tpl, STAR_BLUE_TH, ROI.starRow) == nil then
            host.log("error", "1~3★芙芙：安全拦截，检测到高星按钮状态异常（" .. tpl .. "），立即中止")
            return false
        end
    end
    -- 3) 用滚动条拖到「种类」区（thumb 约 y=212），只选芙芙
    if not scroll_filter_panel_to_kinds() then
        host.log("error", "1~3★芙芙：筛选面板未能滚动到「种类」区")
        return false
    end
    if not refresh_ok() then return false end
    local exp_hit = hit("archive/exp_btn", KIND_BLUE_TH, ROI.filterPanel)
    local svt_hit = hit("archive/servant_btn", KIND_BLUE_TH, ROI.filterPanel)
    local fou_hit = hit("archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel)
    if not exp_hit or not svt_hit or not fou_hit then
        host.log("error", "1~3★芙芙：未定位到未选中态从者/经验值/芙芙种类按钮，拒绝继续")
        return false
    end
    if hit_is_light(exp_hit) or hit_is_light(svt_hit) or hit_is_light(fou_hit) then
        host.log("error", "1~3★芙芙：重置后从者/经验值/芙芙仍为选中态，拒绝继续")
        return false
    end
    tap_hit(fou_hit)
    if not wait_until(function() return hit("archive/fou_btn", KIND_BLUE_TH, ROI.filterPanel) == nil end, 900, 70) then
        host.log("error", "1~3★芙芙：芙芙种类未确认切换为选中态，拒绝继续")
        return false
    end
    if not wait_until(function() return hit_is_light(fou_hit) end, 600, 70) then
        host.log("error", "1~3★芙芙：芙芙种类按钮颜色未变亮，拒绝继续")
        return false
    end
    if hit("archive/exp_btn", KIND_BLUE_TH, ROI.filterPanel) == nil
        or hit("archive/servant_btn", KIND_BLUE_TH, ROI.filterPanel) == nil then
        host.log("error", "1~3★芙芙：从者/经验值状态发生异常，立即中止")
        return false
    end
    if not decide_filter_panel_fast() then
        host.log("error", "1~3★芙芙：筛选面板决定失败/未关闭")
        return false
    end
    host.log("info", "1~3★芙芙：筛选已重置并仅应用 稀有度★1+★2+★3 + 种类芙芙（已排除 4★/5★）")
    return true
end

--- 确保从素材选择页/筛选面板离开并回到强化页；全程状态轮询，失败返回 false（调用方停机）。
local function close_material_screen()
    for _ = 1, 6 do
        if not refresh_ok() then return false end
        if panel_open() then
            local cancel = hit("archive/cancel_btn", 0.02, ROI.filterCancel)
            if cancel then
                tap_hit(cancel)
                wait_until(function() return not panel_open() end, 900, 60)
                -- continue
            else
                host.log("error", "关闭筛选面板失败：未识别到「取消」按钮")
                return false
            end
        elseif not is_material_screen() and not is_list_open() then
            return wait_until(is_enhance_page, 1500, 70)
        elseif is_material_screen() then
            local handled = false
            local n = selected_count_robust()
            if n ~= nil and n > 0 then
                if tap("enhance/clear_all", TH.default, ROI.clearAll) then
                    wait_until(function()
                        local nn = selected_count_robust()
                        return nn == nil or nn == 0
                    end, 1200, 90)
                    handled = true
                end
            end
            if not handled then
                local close = hit("enhance/close_btn", TH.default, ROI.closeBtnWide)
                if not close then close = hit("enhance/close_btn", TH.closeBtn, ROI.closeBtn) end
                if not close then
                    host.log("error", "关闭素材选择页失败：未识别到「关闭」按钮")
                    return false
                end
                tap_hit(close)
                if wait_until(function() return not is_material_screen() end, 1500, 70) then
                    -- continue
                end
            end
        end
    end
    return refresh_ok() and not is_material_screen() and not is_list_open() and is_enhance_page()
end

-- ---------------------------------------------------------------------------
-- 素材选择（manual / plan）
-- ---------------------------------------------------------------------------

--- 手动筛选选材：最密 4×4（7 列）网格逐格 OCR 名字，只点允许星级种火，点「决定」返回。
local function select_materials_manual(opts)
    if not open_material_screen() then
        host.log("error", "手动选材未能进入素材选择页，停机")
        return "failed"
    end
    if not list_scale.ensure_finest_list() then
        host.log("error", "手动选材未能切到最密档（4x4 / 7 列），停机")
        return "failed"
    end
    if not scroll_material_list_top() then
        host.log("warn", "手动选材：素材列表回顶未确认，继续按当前显示扫描")
    end
    local unsel = is_first_card_unselectable()
    if unsel then
        host.log("info", "手动选材：左上角首格显示「" .. unsel .. "」，已无合适素材，返回补给")
        if not close_material_screen() then return "failed" end
        return "empty"
    end
    if tap("enhance/clear_all", TH.default, ROI.clearAll) then
        sleep(700)
        if not refresh_ok() then return "failed" end
    end
    local initial = selected_count()
    if initial ~= 0 then
        host.log("error", "手动选材前未能确认预选素材已清空（OCR=" .. tostring(initial) .. "），停机")
        return "failed"
    end
    local selected = 0
    local swipes = 0
    local empty_rounds = 0
    local list_roi = MATERIAL_LIST_ROI
    while selected < 20 and swipes <= 30 and not is_cancelled() do
        local progressed = false
        for row = 0, GRID_ROWS - 1 do
            if selected >= 20 or is_cancelled() then break end
            for col = 0, GRID_COLS - 1 do
                if selected >= 20 or is_cancelled() then break end
                local cx = GRID_COL0_X + col * GRID_COL_PITCH
                local cy = GRID_ROW0_Y + row * GRID_ROW_PITCH
                local name_roi = grid_card_name_roi(cx, cy)
                local text = ocr_safe(name_roi)
                local star = ember_star_from_name(text)
                -- 手动/自动种火选材均禁止选芙芙（4/5★芙芙绝不可自动化；3★芙芙走 use_fou3 独立阶段）
                local allowed = star ~= nil and star_enabled(opts, star)
                if allowed then
                    if not tap_grid_card(cx, cy, "手动选材素材卡片") then return "failed" end
                    sleep(350)
                    if not refresh_ok() then return "failed" end
                    local nc = selected_count()
                    if nc ~= nil then
                        if nc > selected then progressed = true end
                        selected = nc
                    else
                        selected = selected + 1
                        progressed = true
                    end
                end
            end
        end
        if is_cancelled() then return "failed" end
        if selected >= 20 then break end
        if not progressed then
            empty_rounds = empty_rounds + 1
            if empty_rounds >= 3 then break end
        else
            empty_rounds = 0
        end
        local before = snapshot_checked(list_roi)
        local x = 600 / 1280
        swipe_checked(x, 560 / 720, x, 200 / 720, 800)
        sleep(500)
        if not refresh_ok() then return "failed" end
        if diff_ratio_checked(before, list_roi) < 0.01 then break end
        swipes = swipes + 1
    end
    if is_cancelled() then return "failed" end
    if selected == 0 then return "empty" end
    host.log("info", "手动选材完成：已选 " .. tostring(selected) .. " 张，点决定")
    if not tap("enhance/confirm_btn", TH.default, ROI.confirmAction) then
        host.log("error", "手动选材后未找到决定按钮，停机保留现场")
        return "failed"
    end
    sleep(1000)
    refresh_ok()
    return "ok"
end

--- plan 模式：逐张选星数最高的可用种火，读游戏「强化结果预测」等级，达到目标即停。
local function select_materials_plan(opts, target, max_cards_allowed, qp_spent)
    local fail_result = { outcome = "failed", cards = 0, qp = 0 }
    if not open_material_screen() then
        host.log("error", "plan 选材未能进入素材选择页，停机")
        return fail_result
    end
    if not list_scale.ensure_finest_list() then
        host.log("error", "plan 选材未能切到最密档（4x4 / 7 列），停机")
        return fail_result
    end
    if not scroll_material_list_top() then
        host.log("warn", "plan 选材：素材列表回顶未确认，继续按当前显示扫描")
    end
    local unsel = is_first_card_unselectable()
    if unsel then
        host.log("info", "plan 选材：左上角首格显示「" .. unsel .. "」，已无合适素材，返回补给")
        if not close_material_screen() then return fail_result end
        return { outcome = "empty", cards = 0, qp = 0 }
    end
    if tap("enhance/clear_all", TH.default, ROI.clearAll) then
        sleep(700)
        if not refresh_ok() then return fail_result end
    end
    local initial = selected_count()
    if initial ~= 0 then
        host.log("error", "plan 选材前未能确认预选素材已清空（OCR=" .. tostring(initial) .. "），停机")
        return fail_result
    end
    local cap = math.max(1, math.min(20, max_cards_allowed))
    local selected = 0
    local swipes = 0
    local empty_rounds = 0
    local target_reached = false
    local list_roi = MATERIAL_LIST_ROI
    local before_pred = predicted_level()
    host.log("info", "plan 选材：目标 Lv." .. tostring(target) .. "，预测等级="
        .. (before_pred == nil and "未知" or ("Lv." .. tostring(before_pred)))
        .. "，本批上限=" .. tostring(cap) .. " 张")
    while selected < cap and swipes <= 30 and not is_cancelled() do
        local pred = predicted_level()
        if pred ~= nil and pred >= target then
            target_reached = true
            break
        end
        local cands = {}
        for row = 0, GRID_ROWS - 1 do
            for col = 0, GRID_COLS - 1 do
                local cx = GRID_COL0_X + col * GRID_COL_PITCH
                local cy = GRID_ROW0_Y + row * GRID_ROW_PITCH
                local name_roi = grid_card_name_roi(cx, cy)
                local text = ocr_safe(name_roi)
                local star = ember_star_from_name(text)
                if star ~= nil and star_enabled(opts, star) then
                    cands[#cands + 1] = { cx = cx, cy = cy, star = star, idx = #cands }
                end
            end
        end
        table.sort(cands, function(a, b)
            if a.star ~= b.star then return a.star > b.star end
            return a.idx < b.idx
        end)
        local progressed = false
        for _, c in ipairs(cands) do
            if selected >= cap or is_cancelled() then break end
            local p = predicted_level()
            if p ~= nil and p >= target then
                target_reached = true
                break
            end
            if not tap_grid_card(c.cx, c.cy, "plan 选材素材卡片") then return fail_result end
            sleep(350)
            if not refresh_ok() then return fail_result end
            local nc = selected_count()
            if nc ~= nil then
                if nc > selected then progressed = true end
                selected = nc
            else
                -- OCR 失败时仍以画面刷新确认点击已生效，避免重复点；
                selected = selected + 1
                progressed = true
            end
            local np = predicted_level()
            if np ~= nil and np >= target then
                target_reached = true
                break
            end
        end
        if is_cancelled() then return fail_result end
        if target_reached or selected >= cap then break end
        if not progressed then
            empty_rounds = empty_rounds + 1
            if empty_rounds >= 3 then break end
        else
            empty_rounds = 0
        end
        local before = snapshot_checked(list_roi)
        local x = 600 / 1280
        swipe_checked(x, 560 / 720, x, 200 / 720, 800)
        sleep(500)
        if not refresh_ok() then return fail_result end
        if diff_ratio_checked(before, list_roi) < 0.01 then break end
        swipes = swipes + 1
    end
    if is_cancelled() then return fail_result end
    if selected == 0 then
        if target_reached then
            if not close_material_screen() then return fail_result end
            return { outcome = "reached", cards = 0, qp = 0 }
        end
        return { outcome = "empty", cards = 0, qp = 0 }
    end
    local qp_opt = qp_cost_preview()
    if opts.budgetMaxQp > 0 and qp_opt == nil then
        host.log("error", "plan 选材：已配置 QP 预算上限但未能读取预计消耗 QP（fail-closed），取消本批")
        if not close_material_screen() then fail("plan 选材取消后未能回到强化页，停机保留现场") end
        return fail_result
    end
    local qp = qp_opt or 0
    if opts.budgetMaxQp > 0 and qp > 0 and qp_spent + qp > opts.budgetMaxQp then
        host.log("warn", "plan 选材：QP 预算不足（已花 " .. tostring(qp_spent) .. " + 本批 "
            .. tostring(qp) .. " > 上限 " .. tostring(opts.budgetMaxQp) .. "），取消本批")
        if not close_material_screen() then fail("plan 选材超预算取消后未能回到强化页，停机保留现场") end
        return { outcome = "budget", cards = 0, qp = 0 }
    end
    host.log("info", "plan 选材完成：已选 " .. tostring(selected) .. " 张，预测等级="
        .. (target_reached and "达标" or "未达标") .. "，预计消耗 QP=" .. tostring(qp) .. "，点决定")
    if not tap("enhance/confirm_btn", TH.default, ROI.confirmAction) then
        host.log("error", "plan 选材后未找到决定按钮，停机保留现场")
        return fail_result
    end
    sleep(1000)
    refresh_ok()
    return { outcome = "ok", cards = selected, qp = qp }
end

-- ---------------------------------------------------------------------------
-- 结果跳过 / 强化与再临 / 芙芙阶段
-- ---------------------------------------------------------------------------

--- 结果跳过时用于几何点击的补充同帧证据（结果/完成标题或突破完成标记）。
local function result_tap_evidence()
    local h = hit("enhance/complete_mark", TH.default, ROI.completeMark)
    if h then return h end
    h = hit("enhance/all_done", TH.allDone, ROI.allDoneSlot)
    if h then return h end
    h = hit("enhance/breakthrough_done", TH.default, ROI.breakthroughDone)
    if h then return h end
    h = hit("settle/result_title_text", 0.08, { x = 500, y = 20, w = 300, h = 100 })
    if h then return h end
    h = hit("settle/loot_title", 0.15, { x = 0, y = 20, w = 900, h = 100 })
    if h then return h end
    h = hit("settle/quest_done_title", 0.02, { x = 150, y = 40, w = 450, h = 150 })
    if h then return h end
    return hit("settle/reward_got_title", 0.06, { x = 680, y = 40, w = 470, h = 150 })
end

local function skip_result()
    local logged_no_evidence = false
    -- 结果动画期间先等回强化页（空槽 slot_mark 命中 = 已落回），期间见「请点击」就点掉（含溢出提示弹窗）。
    for i = 0, 89 do
        if is_cancelled() then return end
        sleep(500)
        if is_cancelled() then return end
        if not refresh_ok() then return end
        local acted = false
        if hit("enhance/overflow_close", TH.overflow, ROI.overflow) ~= nil then
            tap("enhance/overflow_close", TH.overflow, ROI.overflow)
            acted = true
        end
        if not acted and hit("enhance/detail_close", TH.detail, ROI.detail) ~= nil then
            tap("enhance/detail_close", TH.detail, ROI.detail)
            acted = true
        end
        if not acted then
            local hint = on_tap_hint_hit()
            if i >= 8
                and hit("enhance/slot_mark", TH.default, ROI.slot) ~= nil
                and hit("enhance/page_title_servant", TH.pageTitleServant, ROI.skillTitle) ~= nil
                and not hint then
                return
            end
            if i >= 8 and on_ascend_page() then return end -- 再临结果页/再临页（下一步走「返回强化菜单」回顶层菜单）
            if i >= 8 and is_skill_page() and not hint then return end -- 已落回技能页
            -- 结果动画/结果页无「请点击」文字时也每轮轻点结果区推进（动画可跳过、结果页点任意处继续）。
            -- 几何点击必须有同帧模板/OCR 证据 token；无证据时本轮不盲点，继续等待下一帧证据。
            local tok = nil
            if hint then
                tok = hint.tok
            else
                local ev = result_tap_evidence()
                if ev then tok = ev.tok end
            end
            if tok ~= nil then
                if not tap_roi_evidenced(tok, ROI.resultTouch, "结果区点击继续") then
                    error("结果区点击继续失败", 0)
                end
            elseif not logged_no_evidence then
                logged_no_evidence = true
                host.log("debug", "强化从者：结果动画帧缺少同帧识别证据 token，跳过本轮结果区点击（fail-closed 不盲点）")
            end
        end
    end
end

local function material_stop(include_no_material)
    if include_no_material == nil then include_no_material = true end
    -- no_material = 置灰态「强化」按钮本身：限按钮区（2026-12-17 实测灰态 0.001、可用态 0.45）。
    -- 仅在提交前/点不到强化按钮时检测；skipResult 回到空槽强化页后按钮必然置灰，不可误判。
    if include_no_material and hit("enhance/no_material", TH.default, ROI.upgradeBtn) then
        return "material_short"
    end
    if hit("enhance/item_short", TH.default, ROI.itemShort) then return "material_short" end
    if hit("enhance/level_full", TH.default, ROI.centerMessage) then return "level_full" end
    return nil
end

--- 一次「点升级按钮 → 二次确认 → 等结果」，返回停机原因。
local function upgrade_once()
    local tapped = tap("enhance/upgrade_btn", TH.default, ROI.upgradeBtn)
    if not tapped then tapped = tap("enhance/upgrade_btn2", TH.default, ROI.upgradeBtn) end
    if not tapped then
        -- 「强化」置灰（no_material）：素材不足，属预期停点而非失败。
        if hit("enhance/no_material", TH.default, ROI.upgradeBtn) then return "material_short" end
        return "failed"
    end
    sleep(1000)
    local confirmed = false
    for _ = 1, 6 do
        if confirmed then break end
        if not refresh_ok() then return "failed" end
        confirmed = tap("enhance/confirm_btn", TH.default, ROI.confirmAction)
        if not confirmed then sleep(700) end
    end
    if not confirmed then
        local wide = hit("enhance/confirm_btn_wide", TH.confirmWide, ROI.confirmAction)
        if wide then
            tap_hit(wide)
            confirmed = true
        end
    end
    if not confirmed then return "failed" end
    sleep(1200)
    if not refresh_ok() then return "failed" end
    -- 限时从者等二次确认框：先刷新画面避免匹配旧帧。
    tap("enhance/execute_btn", TH.default, ROI.confirmAction)
    skip_result()
    if not refresh_ok() then return "failed" end
    if hit("enhance/all_done", TH.allDone, ROI.allDoneSlot) then return "all_done" end
    if hit("enhance/complete_mark", TH.default, ROI.completeMark)
        or hit("enhance/breakthrough_done", TH.default, ROI.breakthroughDone) then
        return "reached"
    end
    local why = material_stop(false)
    if why then return why end
    if screen.is_network_error({ template = "summon/network_error", threshold = TH.networkError, roi = ROI.centerMessage }) then
        host.log("warn", "疑似断网弹窗（严格阈值命中），停机保留现场")
        return "failed"
    end
    return "none"
end

--- 3★芙芙强化：筛选并回顶后，长按第一张约 3 秒待红框出现、下拉三行多选一批，
--- 直接决定让游戏按当前强化结果预览结算；不放宽筛选、绝不触碰 4/5★ 芙芙。
local function run_fou3_phase(opts, actions_left)
    local actions_used = 0
    local prev_hp = -1
    local prev_atk = -1
    for _ = 0, 15 do
        if is_cancelled() then return { ok = false, actionsUsed = actions_used } end
        if not refresh_ok() then fail("读取芙芙进度刷新失败，停机保留现场") end
        local cur = read_fou_bonus()
        if cur.hp == nil or cur.atk == nil then
            host.log("error", "3★芙芙：无法读取当前强化进度（HP=" .. tostring(cur.hp)
                .. " ATK=" .. tostring(cur.atk) .. "），停机")
            return { ok = false, actionsUsed = actions_used }
        end
        if cur.hp >= 1000 and cur.atk >= 1000 then
            host.log("info", "3★芙芙强化已完成：HP " .. tostring(cur.hp) .. "/1000，ATK "
                .. tostring(cur.atk) .. "/1000，开始用狗粮升级")
            return { ok = true, actionsUsed = actions_used }
        end
        if prev_hp == cur.hp and prev_atk == cur.atk and actions_used > 0 then
            host.log("warn", "3★芙芙：上一轮强化后 HP/ATK 未发生变化，停止芙芙阶段避免空耗")
            return { ok = false, actionsUsed = actions_used }
        end
        if actions_used >= actions_left then
            host.log("warn", "3★芙芙：强化次数达到上限仍未满 1000")
            return { ok = false, actionsUsed = actions_used }
        end
        prev_hp = cur.hp
        prev_atk = cur.atk
        host.log("info", "3★芙芙：当前 HP 强化 " .. tostring(cur.hp) .. "/1000，ATK 强化 "
            .. tostring(cur.atk) .. "/1000")
        if not open_material_screen() then
            host.log("error", "3★芙芙：未能进入素材选择页")
            return { ok = false, actionsUsed = actions_used }
        end
        if not list_scale.ensure_finest_list() then
            host.log("error", "3★芙芙：未能切到最密档（4x4 / 7 列），退出芙芙阶段")
            if not close_material_screen() then fail("芙芙阶段退出素材页失败，停机保留现场") end
            return { ok = false, actionsUsed = actions_used }
        end
        if not refresh_ok() then return { ok = false, actionsUsed = actions_used } end
        if (selected_count_robust() or 0) ~= 0 then
            if tap("enhance/clear_all", TH.default, ROI.clearAll) then
                sleep(700)
                refresh_ok()
            end
        end
        if not refresh_ok() then return { ok = false, actionsUsed = actions_used } end
        local start_sel = selected_count_robust()
        if start_sel ~= 0 then
            host.log("error", "3★芙芙：进入素材页时仍有已选素材（" .. tostring(start_sel) .. "），停机保留现场")
            return { ok = false, actionsUsed = actions_used }
        end
        if not apply_fou3_filter() then
            if not close_material_screen() then fail("芙芙阶段退出素材页失败，停机保留现场") end
            return { ok = false, actionsUsed = actions_used }
        end
        if not refresh_ok() then return { ok = false, actionsUsed = actions_used } end
        if not scroll_material_list_top() then
            host.log("warn", "3★芙芙：素材列表回顶未确认，继续按当前显示选卡")
        end
        if not refresh_ok() then return { ok = false, actionsUsed = actions_used } end
        local first_unsel = is_first_card_unselectable()
        if first_unsel then
            host.log("warn", "3★芙芙：左上角首格显示「" .. first_unsel .. "」，已无可用 3★ 芙芙素材，关闭素材页")
            if not close_material_screen() then fail("芙芙阶段退出素材页失败，停机保留现场") end
            return { ok = false, no_material = true, actionsUsed = actions_used }
        end
        -- 左侧当前强化值基线仅作日志/诊断，不因 OCR 抖动否决拖选。
        local init_pv = read_preview_delta("left")
        if not init_pv or init_pv.hp ~= cur.hp or init_pv.atk ~= cur.atk then
            local pv_desc = "null"
            if init_pv then pv_desc = tostring(init_pv.hp) .. "/" .. tostring(init_pv.atk) end
            host.log("warn", "3★芙芙：清空状态预览基线 OCR 不一致（预览=" .. pv_desc
                .. "，实际=" .. tostring(cur.hp) .. "/" .. tostring(cur.atk) .. "），继续按已识别进度执行")
        end
        -- 长按第一张，轮询识别红框出现后直接竖直往下拖动覆盖三行卡片，松开决定。
        local sx0 = GRID_COL0_X
        local sy0 = GRID_ROW0_Y
        local y_end = GRID_ROW0_Y + 2 * GRID_ROW_PITCH
        host.log("info", "3★芙芙：长按首张并等待红框（" .. tostring(sx0) .. "," .. tostring(sy0) .. "）")
        local red_seen = false
        local released = false
        local function release_touch()
            if released then return end
            released = true
            pcall(host.touch_up)
        end
        local ok_down, down_err = host.touch_down(sx0 / 1280, sy0 / 720)
        if not ok_down then
            release_touch()
            error("3★芙芙：touch_down 失败: " .. tostring(down_err), 0)
        end
        local drag_ok, drag_res = pcall(function()
            local red_deadline = Svc.now_ms() + 3400
            while Svc.now_ms() < red_deadline and not is_cancelled() do
                sleep(70)
                if not refresh_ok() then break end
                if fou_first_card_red_border() then
                    red_seen = true
                    break
                end
            end
            if not red_seen then
                release_touch()
                host.log("warn", "3★芙芙：长按约 3 秒未识别到卡片红框，放弃拖选并退出芙芙阶段")
                local closed = close_material_screen()
                if not closed then fail("芙芙阶段清理素材页失败，停机保留现场") end
                return "no_red"
            end
            host.log("info", "3★芙芙：已识别红框，直接往下拖动覆盖三行卡片")
            local steps = 32
            for st = 1, steps do
                check()
                local yy = sy0 + ((y_end - sy0) * st) / steps
                local ok_move, move_err = host.touch_move(sx0 / 1280, yy / 720)
                if not ok_move then
                    error("3★芙芙：touch_move 失败: " .. tostring(move_err), 0)
                end
                sleep(15)
            end
            sleep(120)
            return "dragged"
        end)
        release_touch()
        if not drag_ok then
            error(drag_res, 0)
        end
        if drag_res == "no_red" then
            return { ok = false, actionsUsed = actions_used }
        end
        wait_until(function()
            local n = selected_count_robust()
            return n ~= nil and n > 0
        end, 1800, 80)
        if not refresh_ok() then return { ok = false, actionsUsed = actions_used } end
        local selected_now = selected_count_robust()
        local pv = read_preview_delta("right")
        host.log("info", "3★芙芙：拖选完成，已选中="
            .. (selected_now == nil and "OCR失败" or (tostring(selected_now) .. " 张"))
            .. (pv and ("，预览 HP=" .. tostring(pv.hp) .. " ATK=" .. tostring(pv.atk)) or "，预览 OCR 不可用"))
        -- 是否存在可点的「决定」是比预览 OCR 更直接的勾选证据；但 OCR 明确读到 0 时拒绝继续。
        local md_now = hit("archive/main_decide_active", 0.02, ROI.mainDecide)
        if selected_now == 0 or (not md_now and selected_now == nil) then
            host.log("warn", "3★芙芙：拖选后未确认已选中（OCR=" .. tostring(selected_now) .. "），清理并退出芙芙阶段")
            local closed = close_material_screen()
            if not closed then fail("芙芙阶段清理素材页失败，停机保留现场") end
            return { ok = false, actionsUsed = actions_used }
        end
        -- 点决定并等待回到强化页（强化页特征 + 非素材页）；绝不在这里触发选人。
        local decided = false
        for tries = 0, 3 do
            if decided then break end
            if not refresh_ok() then return { ok = false, actionsUsed = actions_used } end
            if not is_material_screen() and not is_list_open() and is_enhance_page() then
                decided = true
                break
            end
            local md = hit("archive/main_decide_active", 0.02, ROI.mainDecide)
            if md then
                tap_hit(md)
            elseif tries > 0 then
                host.log("warn", "3★芙芙：未找到可点的「决定」按钮（第 " .. tostring(tries + 1) .. " 次），重试")
            end
            decided = wait_until(function()
                return not is_material_screen() and not is_list_open() and is_enhance_page()
            end, 1400, 70)
        end
        if not decided then
            host.log("error", "3★芙芙：点击决定后未能回到从者强化页")
            local closed = close_material_screen()
            if not closed then fail("芙芙阶段决定失败且无法回到强化页，停机保留现场") end
            return { ok = false, actionsUsed = actions_used }
        end
        host.log("info", "3★芙芙：第 " .. tostring(actions_used + 1) .. " 次强化（已回到强化页）")
        local outcome = upgrade_once()
        if outcome == "failed" then
            host.log("error", "3★芙芙：强化步骤未得到预期证据，停机保留现场")
            return { ok = false, actionsUsed = actions_used }
        end
        actions_used = actions_used + 1
        if outcome == "material_short" or outcome == "all_done" then
            host.log("warn", "3★芙芙：强化步骤返回 " .. tostring(outcome))
            return { ok = false, actionsUsed = actions_used }
        end
        -- 等回到强化页再进入下一轮读 HP/ATK。
        if not wait_until(function()
            return not is_material_screen() and not is_list_open() and is_enhance_page()
        end, 2500, 100) then
            host.log("warn", "3★芙芙：强化后未确认回到强化页，尝试关闭残余页面")
            if not navigate_to_enhance_page() then
                fail("芙芙阶段强化后未能回到从者强化页，停机保留现场")
            end
        end
    end
    host.log("warn", "3★芙芙：达到最大轮次仍未满 1000")
    return { ok = false, actionsUsed = actions_used }
end

-- ---------------------------------------------------------------------------
-- 选项解析
-- ---------------------------------------------------------------------------

local function split_refill_order(text)
    local out = {}
    local padded = text .. ","
    for part in string.gmatch(padded, "([^,]*),") do
        local t = string.lower(trim(part))
        if t ~= "" then out[#out + 1] = t end
    end
    return out
end

local function read_opts(raw)
    local o = raw
    if type(o) ~= "table" or o == json.null then o = {} end
    local function star(k, def)
        return opts_mod.as_bool(o[k], def)
    end
    local material_mode = opts_mod.as_non_empty_str(o.material_mode, "auto")
    if material_mode ~= "manual" and material_mode ~= "plan" then material_mode = "auto" end
    return {
        stopAfter = opts_mod.as_non_empty_str(o.stop_after, "all"),
        servantId = opts_mod.as_non_empty_str(o.servant_id, ""),
        materialMode = material_mode,
        targetLevel = math.max(0, opts_mod.as_int(o.target_level, 0)),
        maxRounds = math.max(1, opts_mod.as_int(o.max_rounds, 120)),
        stopAtCap = opts_mod.as_bool(o.stop_at_cap, false),
        useStar = {
            false,
            star("use_star1", false),
            star("use_star2", false),
            star("use_star3", true),
            star("use_star4", true),
            star("use_star5", true),
        },
        includeFou = false,
        useFou3 = opts_mod.as_bool(o.use_fou3, false),
        refillGiftbox = opts_mod.as_bool(o.refill_giftbox, true),
        refillArchive = opts_mod.as_bool(o.refill_archive, true),
        refillFpSummon = opts_mod.as_bool(o.refill_fp_summon, false),
        refillFarm = opts_mod.as_bool(o.refill_farm, false),
        refillOrder = split_refill_order(opts_mod.as_non_empty_str(o.refill_order, "giftbox,archive,fp,farm")),
        refillMaxRounds = math.max(0, opts_mod.as_int(o.refill_max_rounds, 20)),
        mailMode = (opts_mod.as_non_empty_str(o.mail_mode, "all") == "stack") and "stack" or "all",
        mailMaxStack = opts_mod.as_int(o.mail_max_stack, 99),
        mailMaxSelect = opts_mod.as_int(o.mail_max_select, 99),
        mailStar3 = opts_mod.as_bool(o.mail_star3, true),
        mailStar4 = opts_mod.as_bool(o.mail_star4, true),
        mailStar5 = opts_mod.as_bool(o.mail_star5, true),
        mailScrollsPerBatch = opts_mod.as_int(o.mail_scrolls_per_batch, 10),
        mailMaxBatches = opts_mod.as_int(o.mail_max_batches, 20),
        archiveStar3 = opts_mod.as_bool(o.archive_star3, true),
        archiveStar4 = opts_mod.as_bool(o.archive_star4, true),
        archiveStar5 = opts_mod.as_bool(o.archive_star5, true),
        archiveMaxSelect = math.max(1, opts_mod.as_int(o.archive_max_select, 15)),
        budgetMaxCards = math.max(0, opts_mod.as_int(o.budget_max_cards, 0)),
        budgetMaxQp = math.max(0, opts_mod.as_int(o.budget_max_qp, 0)),
    }
end

local function refund_join(order)
    return table.concat(order, ">")
end

local function source_order_has(order, src)
    for _, v in ipairs(order) do
        if v == src then return true end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- 主流程
-- ---------------------------------------------------------------------------

local function run(raw_options)
    local options = raw_options
    if type(options) ~= "table" or options == json.null then options = {} end
    local opts = read_opts(options)
    local ember_farm_opts = ember_farm.parse_options(options)
    local fp_refill_confirmed = opts_mod.as_bool(options.confirm_paid_fp, false)
    local fp_refill_times = math.max(1, opts_mod.as_int(options.refill_fp_times, 1))
    host.log("info", "强化从者流程启动 stop_after=" .. tostring(opts.stopAfter))

    local nav = navigate_to_synth()
    if nav == "synth" then
        local bar = ensure_servant_bar()
        host.log("info", string.format("合成页「从者强化」条已就位 score=%.4f", bar.score))
        enter_enhance_page()
    else
        host.log("info", "已在从者强化页，跳过合成页入口")
    end
    if opts.stopAfter == "enter" then return end

    if opts.servantId == "" then
        host.log("info", "未指定 servant_id，沿用当前已选从者")
    else
        select_servant(opts.servantId)
    end
    if opts.stopAfter == "select" then return end

    -- ---- 阶段 3：强化循环 ----
    local rarity = nil
    local servant_class = ""
    if opts.servantId ~= "" then
        local si = call_info(opts.servantId)
        rarity = si.rarity
        local cls = si["class"]
        if type(cls) == "string" then servant_class = cls else servant_class = "" end
    end
    local cap = math.max(1, opts.maxRounds)
    local actions = 0
    local refill_cycles = 0
    local level_misses = 0
    local cards_used = 0
    local qp_spent = 0

    if not clear_preselected() then fail("未能清理预选素材，停机保留现场") end
    -- ---- 1~3★芙芙强化阶段（可选）：只允许 ★1/★2/★3 芙芙，HP/ATK 均满 1000 后再用种火升级；缺素材自动按补给顺序补领 ----
    if opts.useFou3 then
        host.log("info", "启用 1~3★芙芙强化阶段（只用 1~3★芙芙，4/5★绝不选用；满 1000 后转种火升级）")
        local fou_done = false
        while true do
            check()
            local left = math.max(0, cap - actions)
            local fr = run_fou3_phase(opts, left)
            actions = actions + (fr.actionsUsed or 0)
            if fr.ok then
                fou_done = true
                break
            end
            if not fr.no_material then
                fail("1~3★芙芙强化阶段未完成（为避免先升级提高 QP 消耗，停机保留现场）")
            end
            if refill_cycles >= opts.refillMaxRounds then
                host.log("warn", "1~3★芙芙补给轮数已达上限 " .. tostring(opts.refillMaxRounds) .. "，安全停在强化页")
                return
            end
            refill_cycles = refill_cycles + 1
            host.log("info", "1~3★芙芙无可用素材，开始第 " .. tostring(refill_cycles) .. " 轮芙芙补给（顺序="
                .. refund_join(opts.refillOrder) .. "）")
            local supplied = false
            for _, src in ipairs(opts.refillOrder) do
                check()
                if supplied then break end
                if src == "giftbox" then
                    if opts.refillGiftbox then
                        host.log("info", "芙芙补给源[礼物盒]：筛选 1~3★芙芙（排除 4★/5★）并领取")
                        local gr = giftbox.run_giftbox({
                            kind = "fou",
                            mode = "all",
                            star1 = true,
                            star2 = true,
                            star3 = true,
                            star4 = false,
                            star5 = false,
                            label = "芙芙补领",
                        })
                        local stacks = gr.claimed_stacks or 0
                        local rounds = gr.claimed_rounds or 0
                        if gr.ok and (stacks > 0 or rounds > 0) then
                            host.log("info", "芙芙补给源[礼物盒]：领取成功（" .. tostring(stacks) .. " 次/"
                                .. tostring(rounds) .. " 轮）")
                            supplied = true
                        else
                            host.log("warn", "芙芙补给源[礼物盒]：未领取到可用 1~3★芙芙"
                                .. (gr.stopped_full and "（持有上限）" or ""))
                        end
                    end
                elseif src == "archive" then
                    if opts.refillArchive then
                        host.log("info", "芙芙补给源[保管室]：尝试取出 1~3★芙芙")
                        local ar = archive_embers.run_archive_embers({
                            kind = "fou",
                            star1 = true,
                            star2 = true,
                            star3 = true,
                            star4 = false,
                            star5 = false,
                            max_select = opts.archiveMaxSelect,
                            label = "芙芙补领",
                        })
                        if ar.ok and (ar.moved or 0) > 0 then
                            host.log("info", "芙芙补给源[保管室]：取出成功（" .. tostring(ar.moved) .. " 张）")
                            supplied = true
                        else
                            local reason = ar.reason
                            if reason == nil or reason == "" then reason = "未取到可用 1~3★芙芙" end
                            host.log("warn", "芙芙补给源[保管室]：" .. tostring(reason))
                        end
                    end
                elseif src == "fp" then
                    if opts.refillFpSummon then
                        host.log("info", "芙芙补给源[友情召唤]：尝试友情池抽卡")
                        local fr2 = ember_farm.run_fp_summon_refill({
                            confirmed = fp_refill_confirmed,
                            times = fp_refill_times,
                        })
                        if fr2.ok and fr2.outcome == "drawn" and (fr2.draws or 0) > 0 then
                            host.log("info", "芙芙补给源[友情召唤]：抽卡完成 draws=" .. tostring(fr2.draws))
                            supplied = true
                        elseif fr2.outcome == "skipped" then
                            host.log("warn", "芙芙补给源[友情召唤]：" .. tostring(fr2.reason or "skipped"))
                        else
                            fail("芙芙补给源[友情召唤]未完成（" .. tostring(fr2.outcome) .. "）: "
                                .. tostring(fr2.reason or "unknown"))
                        end
                    end
                elseif src == "farm" then
                    if opts.refillFarm then
                        host.log("info", "芙芙补给源[种火本]不产出芙芙，跳过")
                    end
                end
            end
            if not supplied then
                host.log("warn", "1~3★芙芙耗尽：已启用补给源均未补到可用芙芙，返回强化页结束（避免先升级提高 QP 消耗）")
                if refresh_ok() and not is_enhance_page() then navigate_to_enhance_page() end
                return
            end
            if not refresh_ok() then fail("芙芙补给后刷新失败，停机保留现场") end
            if not is_enhance_page() and not navigate_to_enhance_page() then
                fail("芙芙补给后未能返回从者强化页，停机保留现场")
            end
            if opts.servantId ~= "" then select_servant(opts.servantId) end
            if not clear_preselected() then fail("芙芙补给后未能清理预选素材，停机保留现场") end
        end
        if not fou_done then return end
        if not refresh_ok() then fail("芙芙阶段后刷新失败，停机保留现场") end
        -- 只允许在确认的强化页继续；素材页/选人列表一律先回到强化页，绝不误触发选人。
        if not is_enhance_page() or is_material_screen() or is_list_open() then
            if not navigate_to_enhance_page() then fail("芙芙阶段后未能回到从者强化页，停机保留现场") end
            if not refresh_ok() then fail("芙芙阶段回强化页后刷新失败，停机保留现场") end
        end
        if not is_enhance_page() or is_material_screen() or is_list_open() then
            fail("芙芙阶段后仍不在从者强化页，停机保留现场")
        end
        if opts.servantId ~= "" then
            if not verify_selected_target(opts.servantId) then
                local no_servant = hit("enhance/servant_select_plus", TH.default, SEL.panel) ~= nil
                if no_servant then
                    host.log("warn", "强化页当前未选从者，重新选择目标从者")
                    select_servant(opts.servantId)
                else
                    fail("芙芙阶段后目标从者核验失败（强化页已有其他已选从者），停机保留现场")
                end
            end
        end
        if not clear_preselected() then fail("芙芙阶段后未能清理预选素材，停机保留现场") end
        if not is_enhance_page() or is_material_screen() or is_list_open() then
            fail("芙芙阶段清理素材后不在从者强化页，停机保留现场")
        end
    end

    local target = resolve_target_level(opts, rarity)
    local est = ember_plan.estimate_ember_need(1, target, 5, true, 1)
    host.log("info", "开始强化从者：目标 Lv." .. tostring(target) .. "，最多 " .. tostring(cap)
        .. " 次强化，素材模式=" .. tostring(opts.materialMode)
        .. (est and ("（5★同职阶满级估算 " .. tostring(est.need_cards) .. " 张 / "
            .. tostring(est.need_exp) .. " EXP，不含活动加成）") or ""))

    while actions < cap do
        local stop = false
        repeat
            check()
            if not refresh_ok() then fail("刷新画面失败，停机保留现场") end
            local level_opt = ocr_level(ROI.levelNumber)
            if level_opt == nil then level_opt = ocr_level(ROI.level) end
            if level_opt == nil then
                level_misses = level_misses + 1
                if level_misses >= 10 then fail("等级 OCR 多次未能读出，停机保留现场") end
                host.log("warn", "等级 OCR 未读出，等待画面稳定")
                sleep(600)
                break
            end
            level_misses = 0
            local level = level_opt
            if level >= target then
                host.log("info", "当前 Lv." .. tostring(level) .. " 已达到目标 Lv." .. tostring(target))
                stop = true
                break
            end

            local caps = nil
            if rarity ~= nil then caps = ascend_caps(rarity) end
            local at_cap = caps ~= nil and contains_value(caps, level) and level < target
            if at_cap and hit("enhance/ascend_btn", TH.default, ROI.ascendBtn) then
                if opts.stopAtCap then
                    host.log("info", "已达当前再临阶段上限，按设置停机（stop_at_cap）")
                    stop = true
                    break
                end
                if not tap("enhance/ascend_btn", TH.default, ROI.ascendBtn) then
                    stop = true
                    break
                end
                if not wait_until(on_ascend_page, 3000, 100) then
                    fail("点击灵基再临按钮后未确认进入再临页，停机保留现场")
                end
                if hit("enhance/item_short", TH.itemShort, ROI.itemShort)
                    or hit("enhance/no_material", TH.default, ROI.upgradeBtn) then
                    host.log("warn", "再临所需素材不足，强化停止（保留再临页面，请补足素材后重试）")
                    stop = true
                    break
                end
                local up1 = tap("enhance/upgrade_btn", TH.default, ROI.upgradeBtn)
                if not up1 then up1 = tap("enhance/upgrade_btn2", TH.default, ROI.upgradeBtn) end
                if not up1 then fail("再临页未找到「升级」按钮，停机保留现场") end
                sleep(1000)
                local asc_confirmed = false
                for _ = 1, 6 do
                    if asc_confirmed then break end
                    if not refresh_ok() then fail("再临确认刷新失败，停机保留现场") end
                    asc_confirmed = tap("enhance/confirm_btn", TH.default, ROI.confirmAction)
                    if not asc_confirmed then sleep(700) end
                end
                if not asc_confirmed then
                    local wide = hit("enhance/confirm_btn_wide", TH.confirmWide, ROI.confirmAction)
                    if wide then
                        tap_hit(wide)
                        asc_confirmed = true
                    end
                end
                if not asc_confirmed then fail("再临确认未命中「决定」，停机保留现场") end
                sleep(1500)
                skip_result()
                local direct_return = false
                if on_ascend_page() then
                    if tap_ascend_direct() then
                        direct_return = true
                        if opts.servantId ~= "" and not verify_selected_target(opts.servantId) then
                            host.log("warn", "前往强化从者返回后未能核验已选目标，回退重新选人")
                            direct_return = false
                        end
                    end
                    if not direct_return then
                        if not tap("enhance/back_menu_btn", TH.backMenu, ROI.backMenu) then
                            tap("enhance/goto_enhance_text", TH.default, ROI.goto)
                        end
                        sleep(1500)
                        if not refresh_ok() then fail("再临后刷新失败，停机保留现场") end
                        if not navigate_to_enhance_page() then fail("再临后未能回到从者强化页，停机保留现场") end
                    end
                end
                if not direct_return and opts.servantId ~= "" then
                    select_servant(opts.servantId)
                    if not clear_preselected() then fail("再临后重新选人时未能清理预选素材，停机保留现场") end
                end
                break
            end

            local dogfood_empty = false
            local cards_this = 0
            local qp_this = 0
            if opts.materialMode == "manual" then
                local r = select_materials_manual(opts)
                if r == "empty" then
                    dogfood_empty = true
                elseif r == "failed" then
                    fail("手动选材失败，停机保留现场")
                end
            elseif opts.materialMode == "plan" then
                if opts.budgetMaxCards > 0 and cards_used >= opts.budgetMaxCards then
                    host.log("warn", "plan 选材：已达素材预算上限 " .. tostring(opts.budgetMaxCards) .. " 张，强化停止")
                    stop = true
                    break
                end
                local allow = 20
                if opts.budgetMaxCards > 0 then allow = opts.budgetMaxCards - cards_used end
                local pr = select_materials_plan(opts, target, allow, qp_spent)
                if pr.outcome == "reached" then
                    host.log("info", "plan 选材：当前预测等级已达目标 Lv." .. tostring(target) .. "，停止强化")
                    stop = true
                    break
                elseif pr.outcome == "empty" then
                    dogfood_empty = true
                elseif pr.outcome == "failed" then
                    fail("plan 选材失败，停机保留现场")
                elseif pr.outcome == "budget" then
                    host.log("warn", "plan 选材：达到 QP 预算上限，强化停止")
                    stop = true
                    break
                else
                    cards_this = pr.cards
                    qp_this = pr.qp
                end
            else
                if hit("enhance/slot_mark", TH.default, ROI.slot) then
                    local rec = hit("enhance/recommend_btn_on", 0.08, ROI.recommend)
                    if not rec then rec = hit("enhance/recommend_btn", TH.default, ROI.recommend) end
                    if not rec then fail("auto 模式未识别到「推荐选择」按钮，停机保留现场") end
                    tap_hit(rec)
                    sleep(1200)
                    if not refresh_ok() then fail("推荐选择刷新失败，停机保留现场") end
                    local toggle = hit("enhance/auto_toggle_off", TH.default, ROI.toggle)
                    if toggle then
                        tap_hit(toggle)
                        sleep(700)
                        if not refresh_ok() then fail("自动配置刷新失败，停机保留现场") end
                    end
                    local exec = hit("enhance/recommend_execute", TH.default, ROI.confirmAction)
                    if exec then
                        tap_hit(exec)
                        sleep(1200)
                        if not refresh_ok() then fail("推荐填充刷新失败，停机保留现场") end
                    elseif hit("enhance/overflow_close", TH.overflow, ROI.overflow) == nil
                        and hit("enhance/recommend_close", TH.recommendClose, ROI.recommendClose) == nil then
                        fail("auto 模式未识别到推荐填充确认按钮（也无狗粮不足/关闭弹窗），停机保留现场")
                    end
                end
                if not refresh_ok() then fail("素材刷新失败，停机保留现场") end
                if hit("enhance/overflow_close", TH.overflow, ROI.overflow) ~= nil then
                    tap("enhance/overflow_close", TH.overflow, ROI.overflow)
                    sleep(700)
                    if not refresh_ok() then fail("关闭狗粮不足提示后刷新失败，停机保留现场") end
                end
                if hit("enhance/recommend_close", TH.recommendClose, ROI.recommendClose) ~= nil then
                    tap("enhance/recommend_close", TH.recommendClose, ROI.recommendClose)
                    sleep(800)
                    if not refresh_ok() then fail("关闭推荐选择对话框后刷新失败，停机保留现场") end
                end
                if hit("enhance/slot_mark", TH.default, ROI.slot) then dogfood_empty = true end
            end

            if dogfood_empty then
                if refill_cycles >= opts.refillMaxRounds then
                    host.log("warn", "狗粮补给轮数已达上限 " .. tostring(opts.refillMaxRounds) .. "，强化停止")
                    stop = true
                    break
                end
                refill_cycles = refill_cycles + 1
                host.log("info", "狗粮已用完，开始第 " .. tostring(refill_cycles) .. " 轮补给（顺序="
                    .. refund_join(opts.refillOrder) .. "）")
                local supplied = false
                for _, src in ipairs(opts.refillOrder) do
                    check()
                    if supplied then break end
                    if src == "giftbox" then
                        if opts.refillGiftbox then
                            host.log("info", "补给源[礼物盒]：筛选从者经验值并领取")
                            local gopts = {
                                mode = opts.mailMode,
                                max_stack = opts.mailMaxStack,
                                max_select = opts.mailMaxSelect,
                                star3 = opts.mailStar3,
                                star4 = opts.mailStar4,
                                star5 = opts.mailStar5,
                                scrolls_per_batch = opts.mailScrollsPerBatch,
                                max_batches = opts.mailMaxBatches,
                            }
                            local g1 = {}
                            for k, v in pairs(gopts) do g1[k] = v end
                            g1.label = "强化补领"
                            local gr = giftbox.run_giftbox(g1)
                            local stacks = gr.claimed_stacks or 0
                            local rounds = gr.claimed_rounds or 0
                            if gr.ok and gr.stopped_full and stacks == 0 and rounds == 0 and opts.mailMode == "all" then
                                host.log("info", "补给源[礼物盒]：全部领取被持有上限阻塞，改用按堆叠上限领取（maxStack="
                                    .. tostring(opts.mailMaxStack) .. "）")
                                local g2 = {}
                                for k, v in pairs(gopts) do g2[k] = v end
                                g2.mode = "stack"
                                g2.max_select = 1
                                g2.label = "强化补领"
                                gr = giftbox.run_giftbox(g2)
                                stacks = gr.claimed_stacks or 0
                                rounds = gr.claimed_rounds or 0
                            end
                            if gr.ok and (stacks > 0 or rounds > 0) then
                                host.log("info", "补给源[礼物盒]：领取成功（" .. tostring(stacks) .. " 堆/"
                                    .. tostring(rounds) .. " 轮）")
                                supplied = true
                            else
                                host.log("warn", "补给源[礼物盒]：未领取到可用狗粮"
                                    .. (gr.stopped_full and "（持有上限）" or ""))
                            end
                        end
                    elseif src == "archive" then
                        if opts.refillArchive then
                            if servant_class == "" then
                                host.log("warn", "补给源[保管室]：未指定 servant_id，无法确定目标职阶，跳过")
                            else
                                host.log("info", "补给源[保管室]：取对应职阶(" .. tostring(servant_class) .. ")经验值种火")
                                local ar = archive_embers.run_archive_embers({
                                    servant_class = servant_class,
                                    star3 = opts.archiveStar3,
                                    star4 = opts.archiveStar4,
                                    star5 = opts.archiveStar5,
                                    max_select = opts.archiveMaxSelect,
                                    label = "强化补领",
                                })
                                if ar.ok and (ar.moved or 0) > 0 then
                                    host.log("info", "补给源[保管室]：取出成功（" .. tostring(ar.moved) .. " 张）")
                                    supplied = true
                                else
                                    local reason = ar.reason
                                    if reason == nil or reason == "" then reason = "未取到可用种火" end
                                    host.log("warn", "补给源[保管室]：" .. tostring(reason))
                                end
                            end
                        end
                    elseif src == "fp" then
                        if opts.refillFpSummon then
                            host.log("info", "补给源[友情召唤]：尝试友情池抽卡")
                            local fr2 = ember_farm.run_fp_summon_refill({
                                confirmed = fp_refill_confirmed,
                                times = fp_refill_times,
                            })
                            if fr2.ok and fr2.outcome == "drawn" and (fr2.draws or 0) > 0 then
                                host.log("info", "补给源[友情召唤]：抽卡完成 draws=" .. tostring(fr2.draws))
                                supplied = true
                            elseif fr2.outcome == "skipped" then
                                host.log("warn", "补给源[友情召唤]：" .. tostring(fr2.reason or "skipped"))
                            else
                                fail("补给源[友情召唤]未完成（" .. tostring(fr2.outcome) .. "）: "
                                    .. tostring(fr2.reason or "unknown"))
                            end
                        end
                    elseif src == "farm" then
                        if opts.refillFarm then
                            host.log("info", "补给源[种火本]：尝试刷种火本（难度="
                                .. tostring(ember_farm_opts.difficulty) .. " 场数="
                                .. tostring(ember_farm_opts.runs_per_refill) .. "）")
                            local er = ember_farm.run_ember_farm(ember_farm_opts, nil)
                            if er.ok and er.outcome == "farmed" and (er.runs_done or 0) > 0 then
                                host.log("info", "补给源[种火本]：完成 " .. tostring(er.runs_done) .. " 场")
                                supplied = true
                            elseif er.outcome == "ap_empty" or er.outcome == "skipped" then
                                host.log("warn", "补给源[种火本]：" .. tostring(er.reason or er.outcome))
                            else
                                fail("补给源[种火本]未完成（" .. tostring(er.outcome) .. "）: "
                                    .. tostring(er.reason or "unknown"))
                            end
                        end
                    else
                        host.log("warn", "未知补给源: " .. tostring(src) .. "，跳过")
                    end
                end
                if not supplied then
                    host.log("warn", "狗粮耗尽：所有已启用补给源均未补到可用狗粮，强化停止")
                    stop = true
                    break
                end
                if not refresh_ok() then fail("补给后刷新失败，停机保留现场") end
                if not is_enhance_page() and not navigate_to_enhance_page() then
                    host.log("error", "补给后未能返回从者强化页，停机")
                    stop = true
                    break
                end
                if opts.servantId ~= "" then select_servant(opts.servantId) end
                if not clear_preselected() then fail("补给后未能清理预选素材，停机保留现场") end
                break
            end

            if opts.stopAfter == "prep" then
                host.log("info", "素材已就绪，按 stop_after=prep 在点强化前停止")
                stop = true
                break
            end

            actions = actions + 1
            if cards_this > 0 then cards_used = cards_used + cards_this end
            if qp_this > 0 then qp_spent = qp_spent + qp_this end
            host.log("info", "强化从者中：第 " .. tostring(actions) .. " 次"
                .. (cards_this > 0 and ("（本批 " .. tostring(cards_this) .. " 张，累计 "
                    .. tostring(cards_used) .. " 张）") or ""))
            local outcome = upgrade_once()
            if outcome == "none" then break end
            if outcome == "reached" then
                if opts.stopAtCap then
                    host.log("info", "已达当前再临阶段上限，按设置停机（stop_at_cap）")
                    stop = true
                    break
                end
                break
            end
            if outcome == "failed" then fail("强化步骤未得到预期证据，停机保留现场") end
            host.log("info", "强化停点：" .. tostring(outcome))
            stop = true
            break
        until true
        if stop then break end
    end
    host.log("info", "强化从者结束（强化 " .. tostring(actions) .. " 次）")
end

M.run = run

return M
