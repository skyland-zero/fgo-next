-- 无限池 / 活动奖池连抽与自动重置（平移 flows/_shared/lottery.ts）。
-- 仅活动池抽奖，不含概念礼装强化（搓丸子见 craft_essence）。
-- 静态模板优先；亮像素门控走 host.count_pixels（等价旧 ctx.countPixels）；
-- 静态标签 OCR 为 TS 既有 TODO(template) 占位（待补实拍 mask 模板），未新增 OCR 路径。
-- 点击全部同帧证据：模板命中走 Act.tap_detected(hit.tok)；OCR 门控走 host.ocr_lines 行 token + host.tap_roi(tok, roi)。
-- 原 TS 为同步长循环；引擎单次 step 调用有 30s 超时，故拆成可恢复状态机 new()/step()（每步至多一次等待/轮询），
-- run_lottery()/draw_pool_loop() 为同步包装（短流程/离线对拍用；任务入口必须用 new()/step() 分步驱动）。

local host = require("shared.host")
local screen = require("shared.screen")

local M = {}

M.ROI = {
    detail = { x = 234, y = 607, w = 365, h = 113 },
    remainLabel = { x = 545, y = 116, w = 300, h = 80 },
    ticket = { x = 983, y = 51, w = 110, h = 27 },
    single = { x = 63, y = 397, w = 211, h = 130 },
    ten = { x = 322, y = 394, w = 224, h = 126 },
    hundred = { x = 299, y = 386, w = 258, h = 134 },
    singleBright = { x = 65, y = 418, w = 190, h = 87 },
    batchBright = { x = 327, y = 419, w = 218, h = 87 },
    resultBack = { x = 12, y = 4, w = 165, h = 80 },
    resultBackBright = { x = 18, y = 8, w = 153, h = 64 },
    boxFull = { x = 730, y = 508, w = 320, h = 92 },
    activityEntry = { x = 1080, y = 0, w = 200, h = 105 },
    activityBright = { x = 1108, y = 5, w = 150, h = 69 },
    choiceTitle = { x = 395, y = 30, w = 490, h = 68 },
    poolCandidate = { x = 358, y = 103, w = 562, h = 468 },
    supplyBanner = { x = 356, y = 101, w = 580, h = 473 },
    prizeZero = { x = 749, y = 136, w = 206, h = 54 },
    resetButton = { x = 977, y = 125, w = 285, h = 195 },
    resetConfirm = { x = 722, y = 491, w = 263, h = 132 },
    resetTip = { x = 236, y = 129, w = 807, h = 363 },
    commonClose = { x = 501, y = 496, w = 275, h = 136 },
    listUpdateTitle = { x = 492, y = 148, w = 303, h = 85 },
    listUpdateClose = { x = 500, y = 488, w = 280, h = 76 },
    hundredTutorial = { x = 351, y = 601, w = 577, h = 57 },
    tutorialX = { x = 1204, y = 0, w = 76, h = 79 },
}

M.TH = {
    template = 0.15,
    brightLevel = 218,
    entryBrightLevel = 220,
    singleMinPixels = 180,
    batchMinPixels = 190,
    backMinPixels = 1500,
    entryMinPixels = 65,
}

-- 文案 needles（与 TS 逐条一致）。
local DETAIL_NEEDLES = { "抽奖详情", "抽選詳細" }
local REMAIN_NEEDLES = { "剩余生成数", "剩余奖品", "剩余礼物", "景品残り", "残り" }
local BOX_FULL_NEEDLES = { "移动至礼物盒", "移動至禮物盒", "前往礼物盒", "プレゼントボックス" }
local LIST_UPDATE_TITLE_NEEDLES = { "清单列表的更新", "清單列表的更新" }
local LIST_UPDATE_CLOSE_NEEDLES = { "点击界面关闭", "點擊界面關閉" }
local HUNDRED_TUTORIAL_NEEDLES = { "100个生成的功能", "100 個生成的功能" }
local ACTIVITY_ENTRY_NEEDLES = { "活动报酬", "活動報酬", "イベント報酬", "交换道具" }
local CHOICE_TITLE_NEEDLES = { "活动奖励画面选择", "活動獎勵畫面選擇", "イベント報酬画面選択" }
local POOL_CANDIDATE_NEEDLES = {
    "无限池",
    "無限池",
    "资源生成",
    "資源生成",
    "活动抽奖",
    "活動抽獎",
    "ボックスガチャ",
    "ボックス抽選",
}
local RESET_BUTTON_NEEDLES = { "重置", "生成清单更新", "更新生成清单", "景品リセット", "プレゼントリセット" }
local RESET_CONFIRM_NEEDLES = { "执行", "執行", "実行", "重置", "リセット", "更新" }
local RESET_TIP_NEEDLES = { "已重置", "重置完成", "重置成功", "已更新生成", "リセット完了" }
local COMMON_CLOSE_NEEDLES = { "关闭", "關閉", "确定", "確定", "OK" }

local function is_finite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function opt_int(v, def)
    local n = tonumber(v)
    if not is_finite(n) then return def end
    return math.floor(n)
end

local function cancelled()
    return Svc.cancelled() ~= 0
end

local function now_ms()
    return Svc.now_ms()
end

-- ---------------------------------------------------------------- 纯文本工具

function M.parse_ticket_digits(text)
    if type(text) ~= "string" then return nil end
    local digits = {}
    for i = 1, #text do
        local b = string.byte(text, i)
        if b >= 48 and b <= 57 then
            digits[#digits + 1] = string.char(b)
        end
    end
    if #digits == 0 then return nil end
    local n = tonumber(table.concat(digits))
    if not is_finite(n) or n < 0 then return nil end
    return n
end

function M.is_prize_remaining_zero_text(text)
    if type(text) ~= "string" then return false end
    local digits = 0
    for i = 1, #text do
        local b = string.byte(text, i)
        if b >= 48 and b <= 57 then digits = digits + 1 end
    end
    return digits == 1 and string.find(text, "0", 1, true) ~= nil
end

-- ---------------------------------------------------------------- 识别辅助

local function match(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "lottery: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function ocr_text(roi)
    local text, err = host.ocr_text(roi)
    if err then
        host.log("warn", "lottery: ocr 失败: " .. tostring(err))
        return nil
    end
    return text
end

local function ocr_has_any(roi, needles)
    local text = ocr_text(roi)
    if not text then return false end
    for _, n in ipairs(needles) do
        if string.find(text, n, 1, true) then return true end
    end
    return false
end

local function bright_count(roi, level)
    local lv = level or M.TH.brightLevel
    local n, err = host.count_pixels(roi, lv, lv, lv)
    if n == nil then
        host.log("warn", "lottery: count_pixels 失败: " .. tostring(err))
        return 0
    end
    return n
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then return false end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "lottery: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

--- OCR 证据门控点击 ROI 中心：对 ROI 做行 OCR 取同帧 token，再用 host.tap_roi(tok, roi)。
--- 行文本命中 needles 优先；检测把短语拆行时，用 rec 文本复核同帧命中后仍取行 token。
--- 失败 fail-closed（不点击）。
local function tap_ocr_roi(roi, needles)
    local lines, err = host.ocr_lines(roi)
    if not lines then
        host.log("warn", "lottery: ocr_lines 失败: " .. tostring(err))
        return false
    end
    for _, ln in ipairs(lines) do
        local text = tostring(ln.text or "")
        for _, n in ipairs(needles) do
            if string.find(text, n, 1, true) then
                local tok = ln.tok
                if tok == nil then
                    host.log("warn", "lottery: OCR 行缺少证据 token，拒绝点击")
                    return false
                end
                local ok, terr = host.tap_roi(tok, roi)
                if not ok then
                    host.log("warn", "lottery: tap_roi 失败: " .. tostring(terr))
                    return false
                end
                return true
            end
        end
    end
    local tok = nil
    local parts = {}
    for _, ln in ipairs(lines) do
        if tok == nil and ln.tok ~= nil then tok = ln.tok end
        parts[#parts + 1] = tostring(ln.text or "")
    end
    if tok ~= nil then
        local joined = table.concat(parts)
        for _, n in ipairs(needles) do
            if string.find(joined, n, 1, true) then
                local ok, terr = host.tap_roi(tok, roi)
                if not ok then
                    host.log("warn", "lottery: tap_roi 失败: " .. tostring(terr))
                    return false
                end
                return true
            end
        end
        if ocr_has_any(roi, needles) then
            local ok, terr = host.tap_roi(tok, roi)
            if not ok then
                host.log("warn", "lottery: tap_roi 失败: " .. tostring(terr))
                return false
            end
            return true
        end
    end
    host.log("warn", "lottery: OCR 未取得匹配行证据，拒绝点击 ROI")
    return false
end

-- ---------------------------------------------------------------- 奖池判定（与 TS 同序同阈值）

local function in_pool()
    -- TODO(template): 补剩余奖品标签 mask 模板替代下方静态 OCR（沿用 TS 占位）。
    local detail = match("lottery/lottery_details_cn", M.TH.template, M.ROI.detail) ~= nil
        or ocr_has_any(M.ROI.detail, DETAIL_NEEDLES)
    if not detail then return false end
    return ocr_has_any(M.ROI.remainLabel, REMAIN_NEEDLES)
end

local function read_ticket_count()
    return M.parse_ticket_digits(ocr_text(M.ROI.ticket))
end

local function box_full()
    -- TODO(template): 补满盒弹窗按钮 mask 模板替代静态 OCR（沿用 TS 占位）。
    return ocr_has_any(M.ROI.boxFull, BOX_FULL_NEEDLES)
end

local function result_back_visible()
    if not match("lottery/result_return_cn", M.TH.template, M.ROI.resultBack) then return false end
    return bright_count(M.ROI.resultBackBright) >= M.TH.backMinPixels
end

local function tap_result_back()
    local hit = match("lottery/result_return_cn", M.TH.template, M.ROI.resultBack)
    if not hit then return false end
    return tap_hit(hit)
end

local function pick_draw()
    if match("lottery/draw100_ch", M.TH.template, M.ROI.hundred)
        and bright_count(M.ROI.batchBright) >= M.TH.batchMinPixels then
        return { name = "lottery/draw100_ch", roi = M.ROI.hundred }
    end
    if match("lottery/draw_ten_cn", M.TH.template, M.ROI.ten)
        and bright_count(M.ROI.batchBright) >= M.TH.batchMinPixels then
        return { name = "lottery/draw_ten_cn", roi = M.ROI.ten }
    end
    if match("lottery/draw_one_cn", M.TH.template, M.ROI.single)
        and bright_count(M.ROI.singleBright) >= M.TH.singleMinPixels then
        return { name = "lottery/draw_one_cn", roi = M.ROI.single }
    end
    return nil
end

-- ---------------------------------------------------------------- 连抽状态机

local function new_draw(max_taps, timeout_ms)
    local cap = math.max(1, opt_int(max_taps, 1))
    host.log("info", string.format("lottery: 开始连抽（点击上限 %d）", cap))
    return {
        cap = cap,
        timeout_ms = timeout_ms,
        taps = 0,
        unchanged = 0,
        before = nil,
        state = "loop",
        wait_start = 0,
        recover = nil,
        after_recover = nil,
    }
end

-- 每步执行一次有界动作；返回 nil 继续，或 { outcome, taps } 终态。
local function step_draw(d)
    if d.state == "loop" then
        if cancelled() then return { outcome = "cancelled", taps = d.taps } end
        if d.taps >= d.cap or d.unchanged >= 5 then
            return { outcome = "stopped", taps = d.taps }
        end
        host.refresh()
        if box_full() then
            host.log("warn", "lottery: 礼物盒已满，停机（请先运行 flow:mail）")
            return { outcome = "full", taps = d.taps }
        end
        if result_back_visible() then
            if not tap_result_back() then return { outcome = "failed", taps = d.taps } end
            Svc.sleep(320)
            d.recover = { start_ms = now_ms(), i = 0 }
            d.after_recover = "result_tap"
            d.state = "recover"
            return nil
        end
        if not in_pool() then
            Svc.sleep(220)
            d.recover = { start_ms = now_ms(), i = 0 }
            d.after_recover = "not_pool"
            d.state = "recover"
            return nil
        end
        local before = read_ticket_count()
        d.before = before
        if before == nil then
            d.unchanged = d.unchanged + 1
            host.log("warn", string.format("lottery: 抽奖券读数失败（%d/5）", d.unchanged))
            Svc.sleep(200)
            return nil
        end
        if before <= 1 then
            host.log("info", string.format("lottery: 剩余抽奖券 %d 个，结束连抽", before))
            return { outcome = "exhausted", taps = d.taps }
        end
        local draw = pick_draw()
        if not draw then
            d.unchanged = d.unchanged + 1
            host.log("warn", string.format("lottery: 未识别到可用抽取按钮（%d/5）", d.unchanged))
            Svc.sleep(200)
            return nil
        end
        local hit = match(draw.name, M.TH.template, draw.roi)
        if not hit then
            d.unchanged = d.unchanged + 1
            Svc.sleep(200)
            return nil
        end
        if not tap_hit(hit) then
            host.log("warn", "lottery: 抽取按钮点击失败（同帧证据失效），停机")
            return { outcome = "failed", taps = d.taps }
        end
        d.taps = d.taps + 1
        d.wait_start = now_ms()
        d.state = "wait_change"
        return nil
    elseif d.state == "wait_change" then
        if cancelled() then
            d.state = "loop"
            return { outcome = "cancelled", taps = d.taps }
        end
        local ch = nil
        if d.timeout_ms > 0 and now_ms() - d.wait_start > d.timeout_ms then
            ch = "timeout"
        else
            host.refresh()
            if box_full() then
                ch = "full"
            elseif result_back_visible() then
                ch = "result"
            elseif in_pool() then
                local n = read_ticket_count()
                if n ~= nil and n < d.before then ch = "decreased" end
            end
            if ch == nil then
                Svc.sleep(110)
                return nil
            end
        end
        if ch == "decreased" then
            d.unchanged = 0
            d.state = "loop"
            return nil
        elseif ch == "result" then
            d.recover = { start_ms = now_ms(), i = 0 }
            d.after_recover = "ch_result"
            d.state = "recover"
            return nil
        elseif ch == "full" then
            host.log("warn", "lottery: 礼物盒已满，停机")
            return { outcome = "full", taps = d.taps }
        elseif ch == "timeout" then
            d.unchanged = d.unchanged + 1
            host.log("warn", string.format("lottery: 抽取后票数未变化（%d/5）", d.unchanged))
            d.state = "loop"
            return nil
        end
        return { outcome = "cancelled", taps = d.taps }
    elseif d.state == "recover" then
        local r = d.recover
        local ok = nil
        if r.i >= 3 or cancelled() then
            ok = false
        else
            r.i = r.i + 1
            host.refresh()
            if in_pool() or box_full() then
                ok = true
            elseif result_back_visible() and not tap_result_back() then
                ok = false
            else
                Svc.sleep(240)
                if d.timeout_ms > 0 and now_ms() - r.start_ms > d.timeout_ms then
                    ok = false
                end
            end
        end
        if ok == true then
            d.recover = nil
            d.after_recover = nil
            d.state = "loop"
            return nil
        elseif ok == false then
            local after = d.after_recover
            d.recover = nil
            d.after_recover = nil
            if after == "result_tap" then
                host.log("error", "lottery: 抽取结果页未能返回奖池，停机保留现场")
            elseif after == "not_pool" then
                host.log("error", "lottery: 奖池页面暂不可操作，停机保留现场")
            else
                host.log("error", "lottery: 结果页未能返回奖池，停机")
            end
            return { outcome = "failed", taps = d.taps }
        end
        return nil
    end
    return { outcome = "failed", taps = d.taps }
end

--- 同步连抽（平移原导出 drawPoolLoop；任务内用状态机分步，不要在一次 step 里调用）。
function M.draw_pool_loop(max_taps, timeout_ms)
    local d = new_draw(max_taps, timeout_ms or 90000)
    while true do
        local done = step_draw(d)
        if done then return done end
    end
end

-- ---------------------------------------------------------------- 入池 / 提示关闭

local function clear_notices_once()
    if ocr_has_any(M.ROI.listUpdateTitle, LIST_UPDATE_TITLE_NEEDLES)
        and ocr_has_any(M.ROI.listUpdateClose, LIST_UPDATE_CLOSE_NEEDLES) then
        if not tap_ocr_roi(M.ROI.listUpdateClose, LIST_UPDATE_CLOSE_NEEDLES) then
            host.log("warn", "lottery: 清单更新提示关闭按钮 OCR 证据缺失，未点击")
            return false
        end
        Svc.sleep(220)
        return true
    end
    if ocr_has_any(M.ROI.hundredTutorial, HUNDRED_TUTORIAL_NEEDLES) then
        local x = match("lottery/draw100_help_close_cn", M.TH.template, M.ROI.tutorialX)
        if not x then return false end
        if not tap_hit(x) then
            host.log("warn", "lottery: 100 连教程关闭按钮点击失败")
            return false
        end
        Svc.sleep(220)
        return true
    end
    if result_back_visible() then
        if not tap_result_back() then return false end
        Svc.sleep(320)
        return true
    end
    return false
end

local function new_enter(timeout_ms)
    return { timeout_ms = timeout_ms, start_ms = now_ms() }
end

-- 每步执行入池循环的一次迭代；返回 nil 继续，true 已入池，false 失败/取消。
local function step_enter(e)
    if cancelled() then return false end
    host.refresh()
    if in_pool() then return true end
    if box_full() then
        host.log("warn", "infinity_pool: 已进入礼物盒满状态，停止")
        return false
    end
    if clear_notices_once() then return nil end
    -- TODO(template): 补活动报酬入口与奖励选择标题 mask 模板（沿用 TS 占位）。
    if ocr_has_any(M.ROI.activityEntry, ACTIVITY_ENTRY_NEEDLES)
        and bright_count(M.ROI.activityBright, M.TH.entryBrightLevel) >= M.TH.entryMinPixels then
        if not tap_ocr_roi(M.ROI.activityEntry, ACTIVITY_ENTRY_NEEDLES) then
            host.log("warn", "lottery: 活动报酬入口 OCR 证据缺失，未点击")
        end
        Svc.sleep(220)
        return nil
    end
    if ocr_has_any(M.ROI.choiceTitle, CHOICE_TITLE_NEEDLES) then
        if ocr_has_any(M.ROI.poolCandidate, POOL_CANDIDATE_NEEDLES) then
            if not tap_ocr_roi(M.ROI.poolCandidate, POOL_CANDIDATE_NEEDLES) then
                host.log("warn", "lottery: 无限池候选入口 OCR 证据缺失，未点击")
            end
        else
            local banner = match("lottery/final_supply_banner", M.TH.template, M.ROI.supplyBanner)
                or match("lottery/final_supply_banner_top", M.TH.template, M.ROI.supplyBanner)
            if not banner then
                host.log("error", "infinity_pool: 活动奖励选择中未定位到无限池入口，停机")
                return false
            end
            if not tap_hit(banner) then
                host.log("error", "infinity_pool: 无限池入口点击失败（同帧证据失效），停机")
                return false
            end
        end
        Svc.sleep(280)
        return nil
    end
    if screen.is_main_interface() then
        host.log("warn", "infinity_pool: 在主界面但未找到活动报酬入口，请手动打开活动页")
        return false
    end
    if e.timeout_ms > 0 and now_ms() - e.start_ms > e.timeout_ms then
        host.log("error", "infinity_pool: 进入无限池超时，停机保留现场")
        return false
    end
    Svc.sleep(180)
    return nil
end

-- ---------------------------------------------------------------- 奖池重置状态机

local function new_reset()
    return { state = "check_zero", tip_left = 0 }
end

-- 每步执行重置流程的一段；返回 nil 继续，true 已重置，false 失败。
local function step_reset(r)
    if r.state == "check_zero" then
        host.refresh()
        if not M.is_prize_remaining_zero_text(ocr_text(M.ROI.prizeZero)) then
            host.log("warn", "infinity_pool: 奖池剩余数不是明确的 0，不重置")
            return false
        end
        -- TODO(template): 补重置/确认重置/完成关闭 mask 模板（沿用 TS 占位）。
        if not ocr_has_any(M.ROI.resetButton, RESET_BUTTON_NEEDLES) then
            host.log("warn", "infinity_pool: 未识别到重置按钮，停机")
            return false
        end
        if not tap_ocr_roi(M.ROI.resetButton, RESET_BUTTON_NEEDLES) then
            host.log("warn", "infinity_pool: 重置按钮 OCR 证据缺失，停机")
            return false
        end
        Svc.sleep(250)
        r.state = "confirm"
        return nil
    elseif r.state == "confirm" then
        host.refresh()
        if not ocr_has_any(M.ROI.resetConfirm, RESET_CONFIRM_NEEDLES) then
            host.log("error", "infinity_pool: 重置确认弹窗未出现，停机")
            return false
        end
        if not tap_ocr_roi(M.ROI.resetConfirm, RESET_CONFIRM_NEEDLES) then
            host.log("error", "infinity_pool: 重置确认按钮 OCR 证据缺失，停机")
            return false
        end
        Svc.sleep(360)
        r.state = "tip"
        r.tip_left = 4
        return nil
    elseif r.state == "tip" then
        if r.tip_left <= 0 or cancelled() then
            r.state = "final"
            return nil
        end
        r.tip_left = r.tip_left - 1
        host.refresh()
        if ocr_has_any(M.ROI.resetTip, RESET_TIP_NEEDLES) then
            if ocr_has_any(M.ROI.commonClose, COMMON_CLOSE_NEEDLES) then
                if not tap_ocr_roi(M.ROI.commonClose, COMMON_CLOSE_NEEDLES) then
                    host.log("warn", "lottery: 重置完成弹窗关闭按钮 OCR 证据缺失，未点击")
                end
            end
            r.state = "final"
            return nil
        end
        Svc.sleep(160)
        return nil
    elseif r.state == "final" then
        host.refresh()
        if not in_pool() then
            host.log("error", "infinity_pool: 重置后未回到奖池页，停机")
            return false
        end
        local n = read_ticket_count()
        if n == nil or n <= 0 then
            host.log("warn", "infinity_pool: 重置后抽奖券不足或不可读，停止")
            return false
        end
        host.log("info", "infinity_pool: 奖池已重置，继续下一箱")
        return true
    end
    return false
end

-- ---------------------------------------------------------------- 主驱动（runLottery 状态机）

function M.new(opts)
    opts = type(opts) == "table" and opts or {}
    local mode = type(opts.mode) == "string" and opts.mode or "single_pool"
    return {
        mode = mode,
        max_taps = math.max(1, opt_int(opts.max_taps, 20000)),
        max_rounds = math.max(0, opt_int(opts.max_rounds, 0)),
        timeout_ms = math.max(1000, opt_int(opts.timeout_ms, 90000)),
        phase = "init",
        finished = false,
        status = "running",
        draw = nil,
        enter = nil,
        reset = nil,
        rounds = 0,
        total_taps = 0,
    }
end

local function finish(st, status)
    st.finished = true
    st.status = status
end

local function finish_inf(st, status)
    host.log("info", string.format("无限池结束（抽取 %d 次，重置 %d 箱）", st.total_taps, st.rounds))
    finish(st, status)
end

--- 推进状态机一步：返回 "running" / "done" / "failed" / "cancelled"。
function M.step(st)
    if st.finished then return st.status end

    if st.phase == "init" then
        if st.mode == "single_pool" then
            host.refresh()
            if not in_pool() then
                host.log("error", "lottery: 当前不是无限池奖池页面，请先手动进入奖池后重试")
                finish(st, "failed")
                return st.status
            end
            st.draw = new_draw(st.max_taps, st.timeout_ms)
            st.phase = "single_draw"
            return "running"
        end
        host.log("info", string.format("开始无限池：最多 %d 箱（0=抽空为止）", st.max_rounds))
        st.enter = new_enter(st.timeout_ms)
        st.phase = "inf_enter"
        return "running"
    end

    if st.phase == "single_draw" then
        local got = step_draw(st.draw)
        if not got then return "running" end
        st.draw = nil
        local left = read_ticket_count()
        local left_text = left ~= nil and string.format("，剩余抽奖券 %d", left) or ""
        host.log("info", string.format("搓丸子结束（点击 %d 次%s，outcome=%s）", got.taps, left_text, got.outcome))
        if got.outcome == "failed" then
            finish(st, "failed")
        elseif got.outcome == "cancelled" then
            finish(st, "cancelled")
        else
            finish(st, "done")
        end
        return st.status
    end

    if st.phase == "inf_enter" then
        local r = step_enter(st.enter)
        if r == nil then return "running" end
        st.enter = nil
        if r ~= true then
            if cancelled() then
                finish(st, "cancelled")
            else
                finish(st, "failed")
            end
            return st.status
        end
        st.draw = new_draw(st.max_taps, st.timeout_ms)
        st.phase = "inf_draw"
        return "running"
    end

    if st.phase == "inf_draw" then
        local got = step_draw(st.draw)
        if not got then return "running" end
        st.draw = nil
        st.total_taps = st.total_taps + got.taps
        if got.outcome == "exhausted" then
            if not M.is_prize_remaining_zero_text(ocr_text(M.ROI.prizeZero)) then
                host.log("info", "infinity_pool: 抽奖券不足，结束")
                finish_inf(st, "done")
                return st.status
            end
            st.rounds = st.rounds + 1
            if st.max_rounds > 0 and st.rounds >= st.max_rounds then
                host.log("info", "infinity_pool: 达到箱数上限，结束")
                finish_inf(st, "done")
                return st.status
            end
            st.reset = new_reset()
            st.phase = "inf_reset"
            return "running"
        end
        if got.outcome == "full" then
            host.log("warn", "infinity_pool: 礼物盒已满，停机（可先运行 flow:mail）")
            finish_inf(st, "done")
            return st.status
        end
        if got.outcome == "failed" then
            host.log("error", "infinity_pool: 连抽失败，停机保留现场")
            finish(st, "failed")
            return st.status
        end
        if got.outcome == "cancelled" then
            finish_inf(st, "cancelled")
            return st.status
        end
        finish_inf(st, "done")
        return st.status
    end

    if st.phase == "inf_reset" then
        local r = step_reset(st.reset)
        if r == nil then return "running" end
        st.reset = nil
        if r ~= true then
            host.log("error", "infinity_pool: 奖池已抽空但未能重置，停机保留现场")
            if cancelled() then
                finish(st, "cancelled")
            else
                finish(st, "failed")
            end
            return st.status
        end
        st.enter = new_enter(st.timeout_ms)
        st.phase = "inf_enter"
        return "running"
    end

    finish(st, "failed")
    return st.status
end

--- 同步包装（等价原 runLottery 返回 boolean；任务入口用 new()/step() 分步）。
function M.run_lottery(opts)
    local st = M.new(opts)
    while true do
        local status = M.step(st)
        if status == "failed" then return false end
        if status == "done" or status == "cancelled" then return true end
        if cancelled() then return true end
    end
end

return M
