-- 通用弹窗关闭与危险弹窗护栏（对应原 flows/_shared/popup.ts）。
-- 静态模板优先；点击全部来自命中 token（Act.tap_detected）。

local host = require("shared.host")
local screen = require("shared.screen")

local M = {}

M.ROI = {
    top_close = { x = 1130, y = 0, w = 150, h = 120 },
    center_close = { x = 450, y = 480, w = 380, h = 200 },
    left_close = { x = 290, y = 515, w = 290, h = 100 },
    popup_wide = { x = 290, y = 480, w = 700, h = 200 },
    popup_btn_row = { x = 290, y = 540, w = 700, h = 110 },
    confirm_yes = { x = 756, y = 535, w = 144, h = 49 },
}

M.TH = {
    close = 0.08,
    close_text = 0.15,
    confirm_text = 0.10,
    confirm_yes = 0.08,
}

local AP_DANGER_WORDS = { "体力恢复", "恢复AP", "行动力恢复", "AP恢复", "golden_apple" }
local REVIVE_DANGER_WORDS = { "圣晶石", "令咒", "灵脉石", "撤退", "续关", "继续挑战" }

function M.classify_danger_text(text)
    local s = tostring(text or ""):gsub("%s+", "")
    for _, w in ipairs(REVIVE_DANGER_WORDS) do
        if string.find(s, w, 1, true) then return "defeat_or_revive" end
    end
    for _, w in ipairs(AP_DANGER_WORDS) do
        if string.find(s, w, 1, true) then return "ap_recovery" end
    end
    return nil
end

local function try_tap(name, th, roi)
    local hit, err = host.match_tap(name, th, roi)
    if err then
        host.log("warn", "popup: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return false
    end
    return hit ~= false and hit ~= nil
end

function M.find_top_right_close()
    local h = host.match("lottery/draw100_help_close_cn", M.TH.close, M.ROI.top_close)
    if h and h.found then return h end
    h = host.match("cross", M.TH.close_text, M.ROI.top_close)
    if h and h.found then return h end
    return nil
end

function M.find_center_close(opts)
    opts = opts or {}
    local h = host.match("enhance/close_btn", M.TH.close, M.ROI.center_close)
    if h and h.found then return h end
    if opts.include_continue_close ~= false then
        h = host.match("settle/continue_close", M.TH.close, M.ROI.center_close)
        if h and h.found then return h end
    end
    for _, name in ipairs({ "popup/close_text", "popup/exit_text", "popup/cancel_text2" }) do
        h = host.match(name, M.TH.close_text, M.ROI.popup_wide)
        if h and h.found then return h end
    end
    if opts.include_left_close then
        h = host.match("enhance/close_btn", M.TH.close, M.ROI.left_close)
        if h and h.found then return h end
        h = host.match("popup/close_text", M.TH.close_text, M.ROI.left_close)
        if h and h.found then return h end
    end
    if opts.include_confirm_text then
        h = host.match("popup/confirm_text2", M.TH.confirm_text, M.ROI.popup_btn_row)
        if h and h.found then return h end
    end
    return nil
end

function M.tap_confirm_yes()
    local h = host.match("battle/是", M.TH.confirm_yes, M.ROI.confirm_yes)
    if not h or not h.found then return false end
    local rc = Act.tap_detected(h.tok)
    return rc == 0
end

--- 连续关闭安全弹窗；返回是否有实际点击动作。
function M.dismiss_safe_popups(opts)
    opts = opts or {}
    local max_steps = opts.max_steps or 6
    local allow_confirm_yes = opts.allow_confirm_yes
    if allow_confirm_yes == nil then allow_confirm_yes = true end
    local include_top_right = opts.include_top_right
    if include_top_right == nil then include_top_right = true end
    local acted = false
    for _ = 1, max_steps do
        if Svc.cancelled() ~= 0 then break end
        host.refresh()
        if opts.check_danger then
            local danger = opts.check_danger()
            if danger then
                host.log("warn", "检测到危险弹窗（" .. tostring(danger) .. "），拒绝按普通弹窗关闭")
                return acted
            end
        end
        if opts.before_close and opts.before_close() then
            acted = true
        elseif allow_confirm_yes and M.tap_confirm_yes() then
            Svc.sleep(420)
            acted = true
        else
            local close = M.find_center_close({ include_continue_close = true })
            if close then
                Act.tap_detected(close.tok)
                Svc.sleep(350)
                acted = true
            elseif include_top_right then
                local top = M.find_top_right_close()
                if top then
                    Act.tap_detected(top.tok)
                    Svc.sleep(350)
                    acted = true
                else
                    break
                end
            else
                break
            end
        end
    end
    return acted
end

return M
