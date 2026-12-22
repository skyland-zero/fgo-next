-- 灵基一览 & 灵基保管室共用的筛选面板前置隔离 helpers（平移 flows/_shared/collection_filter.ts）：
-- 模板驱动、fail-closed；从者页签复用 archive/{servant,exp,fou}_btn，礼装页签用 ce_filter/ 8 个按钮模板。
-- 筛选按钮模板是未选中蓝底；点击后以「该蓝底模板消失」确认已选中（白底），避免盲点。

local host = require("shared.host")
local scrollbar = require("shared.scrollbar")

local M = {}

local R = {
    filter_btn_search = { x = 800, y = 80, w = 300, h = 110 },
    filter_bottom_bar = { x = 0, y = 580, w = 1280, h = 120 },
    filter_reset = { x = 80, y = 585, w = 340, h = 105 },
    filter_decide = { x = 880, y = 580, w = 380, h = 120 },
    filter_inner = { x = 200, y = 120, w = 880, h = 460 },
    servant_kind_area = { x = 240, y = 90, w = 820, h = 500 },
    ce_kind_area = { x = 250, y = 330, w = 790, h = 210 },
}

local TH = {
    filter_btn_active = 0.01,
    filter_btn_blue = 0.03,
    filter_btn_legacy = 0.06,
    decide = 0.02,
    reset = 0.25,
    servant_kind = 0.015,
    ce_normal = 0.01,
    ce_other = 0.015,
}

M.ROI = R
M.TH = TH

local CE_NON_EXP_SPECS = {
    { tpl = "ce_filter/normal", th = TH.ce_normal, label = "通常" },
    { tpl = "ce_filter/bond", th = TH.ce_other, label = "牵绊礼装" },
    { tpl = "ce_filter/prism_adv", th = TH.ce_other, label = "魔力棱镜兑换·进阶关卡礼装" },
    { tpl = "ce_filter/event", th = TH.ce_other, label = "活动礼装" },
    { tpl = "ce_filter/event_summon", th = TH.ce_other, label = "活动召唤礼装" },
    { tpl = "ce_filter/event_reward", th = TH.ce_other, label = "活动报酬礼装" },
    { tpl = "ce_filter/choco", th = TH.ce_other, label = "巧克力·回礼" },
}

-- 筛选设定面板右侧滚动条（x≈1124）：实测顶部 thumb_top tl=(1124,101)，滚到底 tl=(1124,305)。
local FILTER_PANEL_SCROLL_OPTS = {
    track_roi = { x = 1090, y = 80, w = 100, h = 580 },
    top_tip_roi = { x = 1090, y = 95, w = 100, h = 40 },
    threshold = 0.02,
    max_drags = 3,
    swipe_ms = 280,
    settle_ms = 280,
}

local function refresh_ok()
    local ok = host.refresh()
    return ok == true
end

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "collection_filter: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil, err
    end
    if hit and hit.found then return hit, nil end
    return nil, nil
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then return false end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "collection_filter: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

local function take_snapshot(roi)
    local id, err = host.snapshot(roi)
    if err or id == nil then
        host.log("warn", "collection_filter: snapshot 失败: " .. tostring(err))
        return nil
    end
    return id
end

local function diff_ratio(id, roi)
    if id == nil then return nil end
    local ratio, err = host.diff_ratio(id, roi)
    if err or ratio == nil then
        host.log("warn", "collection_filter: diff_ratio 失败: " .. tostring(err))
        return nil
    end
    return ratio
end

function M.filter_modal_open()
    return match_hit("archive/decide_btn", TH.decide, R.filter_decide) ~= nil
end

function M.find_filter_button()
    local hit = match_hit("enhance/filter_btn_active", TH.filter_btn_active, R.filter_btn_search)
    if hit then return hit end
    hit = match_hit("inventory/filter_btn_blue", TH.filter_btn_blue, R.filter_btn_search)
    if hit then return hit end
    hit = match_hit("enhance/filter_btn", TH.filter_btn_legacy, R.filter_btn_search)
    return hit
end

function M.open_filter_modal()
    if M.filter_modal_open() then return true end
    for _ = 1, 4 do
        if not refresh_ok() then return false end
        if M.filter_modal_open() then return true end
        local btn = M.find_filter_button()
        if not btn then
            Svc.sleep(300)
        else
            if not tap_hit(btn) then return false end
            for _ = 1, 8 do
                Svc.sleep(200)
                if not refresh_ok() then return false end
                if M.filter_modal_open() then return true end
            end
        end
    end
    return false
end

function M.reset_filter_modal()
    for _ = 1, 4 do
        if not refresh_ok() then return false end
        local reset_hit = match_hit("inventory/filter_reset", 0.05, R.filter_reset)
        if not reset_hit then
            reset_hit = match_hit("giftbox/初始设定按钮", TH.reset, R.filter_reset)
        end
        if not reset_hit then
            Svc.sleep(250)
        else
            if not tap_hit(reset_hit) then return false end
            Svc.sleep(350)
            return refresh_ok()
        end
    end
    return false
end

function M.confirm_filter_modal()
    if not refresh_ok() then return false end
    local decide_hit = match_hit("archive/decide_btn", TH.decide, R.filter_decide)
    if not decide_hit then return false end
    if not tap_hit(decide_hit) then return false end
    for _ = 1, 10 do
        Svc.sleep(200)
        if not refresh_ok() then return false end
        if not M.filter_modal_open() then return true end
    end
    return false
end

local function wait_panel_still(max_tries)
    if max_tries == nil then max_tries = 6 end
    for _ = 1, max_tries do
        local snap = take_snapshot(R.filter_inner)
        if snap == nil then return end
        Svc.sleep(220)
        if not refresh_ok() then return end
        local ratio = diff_ratio(snap, R.filter_inner)
        if ratio == nil then return end
        if ratio < 0.01 then return end
    end
end

--- 回顶统一拖动筛选面板右侧滚动条（AGENTS.md 硬规则）；仅滚动条识别/拖动异常时少量回退滑动。
local function scroll_filter_to_top()
    if not refresh_ok() then return false end
    if scrollbar.is_scrollbar_at_top(FILTER_PANEL_SCROLL_OPTS) then return true end
    for _ = 1, 3 do
        if scrollbar.is_scrollbar_at_top(FILTER_PANEL_SCROLL_OPTS) then return true end
        local r = scrollbar.scroll_to_top(FILTER_PANEL_SCROLL_OPTS)
        if r == "reached" or r == "left_page" then return true end
        Svc.sleep(250)
        if not refresh_ok() then return false end
    end
    host.log("warn", "筛选面板滚动条回顶未确认，回退少量内容滑动")
    for _ = 1, 4 do
        if scrollbar.is_scrollbar_at_top(FILTER_PANEL_SCROLL_OPTS) then return true end
        local before = take_snapshot(R.filter_inner)
        if before == nil then return false end
        local ok = host.swipe(700 / 1280, 190 / 720, 700 / 1280, 520 / 720, 380)
        if not ok then return false end
        Svc.sleep(350)
        if not refresh_ok() then return false end
        local ratio = diff_ratio(before, R.filter_inner)
        if ratio == nil then return false end
        if ratio < 0.01 then return true end
    end
    return true
end

local function click_unselected_button(tpl, th, roi, label)
    if not refresh_ok() then return false end
    local hit, herr = match_hit(tpl, th, roi)
    if herr or not hit then
        host.log("error", "[筛选] 未找到未选中按钮: " .. label .. " (" .. tpl .. ")")
        return false
    end
    if not tap_hit(hit) then return false end
    for _ = 1, 6 do
        Svc.sleep(160)
        if not refresh_ok() then return false end
        local again, aerr = match_hit(tpl, th, roi)
        if aerr then return false end
        if again == nil then return true end
    end
    host.log("error", "[筛选] 点击后仍为未选中态: " .. label)
    return false
end

function M.cancel_filter_modal()
    if not refresh_ok() then return false end
    local cancel_hit = match_hit("archive/cancel_btn", 0.02, { x = 650, y = 580, w = 350, h = 120 })
    if not cancel_hit then return false end
    if not tap_hit(cancel_hit) then return false end
    for _ = 1, 8 do
        Svc.sleep(180)
        if not refresh_ok() then return false end
        if not M.filter_modal_open() then return true end
    end
    return false
end

--- 打开从者筛选面板 → 回到初始设定 → 仅选「种类 = servant|exp|fou」（或 all 保持全选）→ 决定并确认弹窗关闭。
function M.apply_servant_kind_filter(kind, label)
    if type(label) ~= "string" then label = "从者筛选" end
    if not M.open_filter_modal() then return { ok = false, reason = label .. ": 筛选面板未打开" } end
    if not M.reset_filter_modal() then return { ok = false, reason = label .. ": 未找到「回到初始设定」" } end
    if kind == "all" then
        if M.confirm_filter_modal() then return { ok = true, reason = "" } end
        return { ok = false, reason = label .. ": 决定关闭失败" }
    end
    local tpl
    if kind == "servant" then
        tpl = "archive/servant_btn"
    elseif kind == "exp" then
        tpl = "archive/exp_btn"
    else
        tpl = "archive/fou_btn"
    end
    local found = false
    -- 先滚到顶再向下小步慢滑，避免因惯性停在中间漏过「种类」行。
    if not scroll_filter_to_top() then return { ok = false, reason = label .. ": 截图失败" } end
    for _ = 1, 18 do
        if Svc.cancelled() ~= 0 then return { ok = false, reason = "已取消" } end
        wait_panel_still(4)
        if match_hit(tpl, TH.servant_kind, R.servant_kind_area) ~= nil then
            found = true
            break
        end
        local before = take_snapshot(R.filter_inner)
        if before == nil then return { ok = false, reason = label .. ": 截图失败" } end
        local ok = host.swipe(700 / 1280, 500 / 720, 700 / 1280, 230 / 720, 380, 100)
        if not ok then return { ok = false, reason = label .. ": 截图失败" } end
        Svc.sleep(360)
        if not refresh_ok() then return { ok = false, reason = label .. ": 截图失败" } end
        wait_panel_still(4)
        if match_hit(tpl, TH.servant_kind, R.servant_kind_area) ~= nil then
            found = true
            break
        end
        local ratio = diff_ratio(before, R.filter_inner)
        if ratio ~= nil and ratio < 0.008 then break end
    end
    if not found then
        M.cancel_filter_modal()
        return { ok = false, reason = label .. ": 筛选面板未找到 " .. tpl }
    end
    if not click_unselected_button(tpl, TH.servant_kind, R.servant_kind_area, kind) then
        M.cancel_filter_modal()
        return { ok = false, reason = label .. ": 选中 " .. tostring(kind) .. " 失败" }
    end
    if not M.confirm_filter_modal() then return { ok = false, reason = label .. ": 决定关闭失败" } end
    host.log("info", "[" .. label .. "] 已应用种类筛选=" .. tostring(kind))
    return { ok = true, reason = "" }
end

--- 打开礼装筛选面板 → 回到初始设定 → 选中「real」（排除经验值礼装）或「exp」（仅经验值礼装）或「all」→ 决定并确认弹窗关闭。
function M.apply_equip_kind_filter(mode, label)
    if type(label) ~= "string" then label = "礼装筛选" end
    if not M.open_filter_modal() then return { ok = false, reason = label .. ": 筛选面板未打开" } end
    if not M.reset_filter_modal() then return { ok = false, reason = label .. ": 未找到「回到初始设定」" } end
    if mode == "all" then
        if M.confirm_filter_modal() then return { ok = true, reason = "" } end
        return { ok = false, reason = label .. ": 决定关闭失败" }
    end
    -- 礼装筛选首屏即含 8 个种类按钮，回顶防记忆滚位偏下。
    if not scroll_filter_to_top() then return { ok = false, reason = label .. ": 截图失败" } end
    wait_panel_still(4)
    if mode == "exp" then
        if not click_unselected_button("ce_filter/exp", TH.ce_other, R.ce_kind_area, "经验值礼装") then
            M.cancel_filter_modal()
            return { ok = false, reason = label .. ": 选中经验值礼装失败" }
        end
    else
        for _, spec in ipairs(CE_NON_EXP_SPECS) do
            if Svc.cancelled() ~= 0 then
                M.cancel_filter_modal()
                return { ok = false, reason = "已取消" }
            end
            if not click_unselected_button(spec.tpl, spec.th, R.ce_kind_area, spec.label) then
                M.cancel_filter_modal()
                return { ok = false, reason = label .. ": 选中 " .. spec.label .. " 失败" }
            end
        end
    end
    if not M.confirm_filter_modal() then return { ok = false, reason = label .. ": 决定关闭失败" } end
    host.log("info", "[" .. label .. "] 已应用礼装种类筛选=" .. tostring(mode))
    return { ok = true, reason = "" }
end

return M
