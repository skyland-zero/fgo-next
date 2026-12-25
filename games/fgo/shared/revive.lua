-- 战败续关（令咒 / 灵脉石）状态机。
-- 安全边界：
--   * 仅显式开启且仍有本关额度时点击；令咒优先，其次灵脉石；
--   * 绝不点击圣晶石、苹果、撤退；
--   * 静态 UI 全部走带 mask 模板 + 局部 ROI；只有灵脉石库存数字用局部 OCR；
--   * 点击入口后只等待一次二次确认或直接回战斗，绝不重复点击入口/确认。

local host = require("shared.host")
local quest_prep = require("shared.quest_prep")
local bh = require("shared.battle_host")

local M = {}

M.TH = {
    page = 0.05,
    offer = 0.06,
    confirm_title = 0.06,
    decide = 0.05,
}

M.ROI = {
    title = { x = 520, y = 80, w = 240, h = 110 },
    offer_spell = { x = 480, y = 250, w = 320, h = 120 },
    offer_leyline = { x = 180, y = 250, w = 320, h = 120 },
    offer_quartz = { x = 800, y = 250, w = 320, h = 120 },
    leyline_stock = { x = 1040, y = 141, w = 75, h = 36 },
    confirm_leyline = { x = 450, y = 255, w = 390, h = 65 },
    confirm_decide = { x = 700, y = 330, w = 360, h = 150 },
}

M.TRANSITION_TIMEOUT_MS = 15000
M.BATTLE_RESUME_TIMEOUT_MS = 60000

local warned = {}

local function warn_once(key, msg)
    if warned[key] then return end
    warned[key] = true
    host.log("warn", msg)
end

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        warn_once("match|" .. tostring(name) .. "|" .. tostring(err),
            "revive: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil, err
    end
    if not hit or hit.found ~= true then return nil, nil end
    return hit, nil
end

local function clamp_box(x, y, w, h)
    if x < 0 then x = 0 end
    if y < 0 then y = 0 end
    if x + w > 1280 then x = 1280 - w end
    if y + h > 720 then y = 720 - h end
    if x < 0 then x = 0 end
    if y < 0 then y = 0 end
    return { x = x, y = y, w = w, h = h }
end

--- 按钮命中中心周围必须有亮色按钮底（拒绝黑屏/压暗背景/置灰按钮）。
local function bright_ratio_around(hit, w, h, min_luma)
    if not hit or type(hit.x) ~= "number" or type(hit.y) ~= "number" then return 0 end
    local x = math.floor(hit.x - w / 2)
    local y = math.floor(hit.y - h / 2)
    local roi = clamp_box(x, y, w, h)
    local count = host.count_pixels(roi, min_luma, min_luma, min_luma)
    if not count then return 0 end
    return count / (roi.w * roi.h)
end

local function button_bright(hit, w, h, min_ratio)
    return bright_ratio_around(hit, w, h, 175) >= (min_ratio or 0.18)
end

local function offer_hit(name, roi)
    local hit, err = match_hit(name, M.TH.offer, roi)
    if err then return nil, err end
    if not hit then return nil, nil end
    if not button_bright(hit, 240, 58, 0.18) then return nil, nil end
    return hit, nil
end

local function decide_hit()
    local hit, err = match_hit("revive/decide", M.TH.decide, M.ROI.confirm_decide)
    if err then return nil, err end
    if not hit then return nil, nil end
    if not button_bright(hit, 170, 50, 0.20) then return nil, nil end
    return hit, nil
end

local function is_battle_screen()
    if quest_prep.is_battle_page() then return true end
    local ok, res = pcall(function()
        return bh.is_turn_begin() or bh.are_command_cards_visible() or bh.is_battle_formation()
    end)
    return ok and res == true
end

local function parse_stock(text)
    if type(text) ~= "string" then return nil, "灵脉石库存读不清" end
    -- OCR 有时返回全角空格（U+3000）或不间断空格（U+00A0），需一并剔除再校验纯数字。
    local s = text:gsub("\227\128\128", ""):gsub("\194\160", ""):gsub("%s+", "")
    if s == "" or not s:match("^%d+$") then
        return nil, "灵脉石库存读不清（OCR=" .. tostring(text) .. "）"
    end
    local n = tonumber(s)
    if not n or n ~= n or n == math.huge or n == -math.huge then
        return nil, "灵脉石库存数值非法（OCR=" .. tostring(text) .. "）"
    end
    if n <= 0 then
        return nil, "灵脉石库存为 0"
    end
    return n, nil
end

function M.new_state()
    return {
        command_spell_used = 0,
        leyline_stone_used = 0,
    }
end

function M.any_enabled(policy)
    if type(policy) ~= "table" then return false end
    return (tonumber(policy.command_spell_max) or 0) > 0
        or (tonumber(policy.leyline_stone_max) or 0) > 0
end

local function label_of(resource)
    if resource == "command_spell" then return "使用令咒" end
    return "使用灵脉石"
end

local function record_use(state, resource)
    if resource == "command_spell" then
        state.command_spell_used = (state.command_spell_used or 0) + 1
    else
        state.leyline_stone_used = (state.leyline_stone_used or 0) + 1
    end
end

local function wait_battle_resume()
    local deadline = Svc.now_ms() + M.BATTLE_RESUME_TIMEOUT_MS
    while Svc.now_ms() < deadline do
        if Svc.cancelled() ~= 0 then
            return { kind = "stop", reason = "已取消" }
        end
        host.refresh()
        if is_battle_screen() then
            return { kind = "revived" }
        end
        Svc.sleep(300)
    end
    return { kind = "stop", reason = "已点击续关确认但未返回战斗，停机保留现场（不会重复消费）" }
end

--- 处理一次战败画面。返回：
---   { kind = "not_defeat" }                     当前不是续关页
---   { kind = "revived", resource = "..." }       已确认续关并回到战斗
---   { kind = "stop", reason = "..." }            停止并保留现场
function M.attempt(policy, state, opts)
    opts = opts or {}
    policy = policy or {}
    state = state or M.new_state()
    local spell_max = tonumber(policy.command_spell_max) or 0
    local stone_max = tonumber(policy.leyline_stone_max) or 0
    if spell_max <= 0 and stone_max <= 0 then
        return { kind = "not_defeat" }
    end

    host.refresh()
    local title, title_err = match_hit("defeated", M.TH.page, M.ROI.title)
    if title_err then
        return { kind = "not_defeat", reason = "续关标题模板不可用: " .. tostring(title_err) }
    end
    if not title then return { kind = "not_defeat" } end

    -- 入口点击前若已有确认弹窗（非本次受控流程），不猜测资源类型，直接停止。
    local pre_decide, pre_decide_err = decide_hit()
    if pre_decide_err then
        return { kind = "stop", reason = "读取续关确认按钮失败: " .. tostring(pre_decide_err) }
    end
    if pre_decide then
        return { kind = "stop", reason = "检测到已打开的续关确认弹窗（非本次受控点击），停机保留现场" }
    end

    local spell_hit, spell_err
    if spell_max > 0 then
        spell_hit, spell_err = offer_hit("revive/command_spell_btn", M.ROI.offer_spell)
    end
    local stone_hit, stone_err
    if stone_max > 0 then
        stone_hit, stone_err = offer_hit("revive/leyline_btn", M.ROI.offer_leyline)
    end

    local spell_available = false
    local spell_why = nil
    if spell_max <= 0 then
        spell_why = "未启用"
    elseif (state.command_spell_used or 0) >= spell_max then
        spell_why = string.format("本关已达上限 %d 次", spell_max)
    elseif spell_err then
        spell_why = "识别异常: " .. tostring(spell_err)
    elseif not spell_hit then
        spell_why = "未识别到可用的「使用令咒」入口"
    else
        spell_available = true
    end

    local stone_available = false
    local stone_why = nil
    if stone_max <= 0 then
        stone_why = "未启用"
    elseif (state.leyline_stone_used or 0) >= stone_max then
        stone_why = string.format("本关已达上限 %d 次", stone_max)
    elseif stone_err then
        stone_why = "识别异常: " .. tostring(stone_err)
    elseif not stone_hit then
        stone_why = "未识别到可用的「使用灵脉石」入口"
    else
        local stock_text, ocr_err = host.ocr_text(M.ROI.leyline_stock)
        if ocr_err then
            stone_why = "灵脉石库存识别失败: " .. tostring(ocr_err)
        else
            local n, stock_why = parse_stock(stock_text)
            if not n then
                stone_why = stock_why
            else
                stone_available = true
            end
        end
    end

    local resource, hit
    if spell_available then
        resource = "command_spell"
        hit = spell_hit
    elseif stone_available then
        resource = "leyline_stone"
        hit = stone_hit
    else
        local parts = {}
        if spell_max > 0 then parts[#parts + 1] = "令咒: " .. tostring(spell_why) end
        if stone_max > 0 then parts[#parts + 1] = "灵脉石: " .. tostring(stone_why) end
        local detail = #parts > 0 and table.concat(parts, "；") or "未启用续关选项"
        return { kind = "stop", reason = "续关停止（" .. detail .. "），未使用圣晶石，停机保留现场" }
    end

    local label = label_of(resource)
    local limit = resource == "command_spell" and spell_max or stone_max
    local already
    if resource == "command_spell" then
        already = state.command_spell_used or 0
    else
        already = state.leyline_stone_used or 0
    end
    local next_count = already + 1
    local tap_rc = Act.tap_detected(hit.tok)
    if tap_rc ~= 0 then
        return { kind = "stop", reason = "点击「" .. label .. "」入口失败 rc=" .. tostring(tap_rc) }
    end
    host.log("info", string.format("续关: 点击「%s」入口（本关第 %d/%d 次）", label, next_count, limit))

    -- 点击入口后只等待：二次确认弹窗，或直接返回战斗。绝不重复点击入口。
    local deadline = Svc.now_ms() + (tonumber(opts.transition_timeout_ms) or M.TRANSITION_TIMEOUT_MS)
    while Svc.now_ms() < deadline do
        if Svc.cancelled() ~= 0 then
            return { kind = "stop", reason = "已取消" }
        end
        host.refresh()
        if is_battle_screen() then
            record_use(state, resource)
            host.log("info", string.format("续关: 已通过「%s」返回战斗（本关第 %d/%d 次）",
                label, next_count, limit))
            return { kind = "revived", resource = resource }
        end
        local decide, decide_err = decide_hit()
        if decide_err then
            return { kind = "stop", reason = "读取续关确认按钮失败: " .. tostring(decide_err) }
        end
        if decide then
            if resource == "leyline_stone" then
                local confirm_title, cterr = match_hit("revive/leyline_confirm",
                    M.TH.confirm_title, M.ROI.confirm_leyline)
                if cterr then
                    return { kind = "stop", reason = "读取灵脉石确认标题失败: " .. tostring(cterr) }
                end
                if not confirm_title then
                    return { kind = "stop", reason = "点击灵脉石入口后出现的确认框不是灵脉石续关确认，拒绝点击决定" }
                end
            else
                -- 令咒确认框：已受控点击令咒入口，并要求不是灵脉石确认框。
                local stone_title, sterr = match_hit("revive/leyline_confirm",
                    M.TH.confirm_title, M.ROI.confirm_leyline)
                if sterr then
                    return { kind = "stop", reason = "读取续关确认标题失败: " .. tostring(sterr) }
                end
                if stone_title then
                    return { kind = "stop", reason = "点击令咒入口后出现灵脉石确认框，拒绝点击决定" }
                end
            end
            local confirm_rc = Act.tap_detected(decide.tok)
            if confirm_rc ~= 0 then
                return { kind = "stop", reason = "点击续关确认「决定」失败 rc=" .. tostring(confirm_rc) }
            end
            record_use(state, resource)
            host.log("info", string.format("续关: 已确认「%s」（本关第 %d/%d 次），等待返回战斗",
                label, next_count, limit))
            local waited = wait_battle_resume()
            if waited.kind == "revived" then
                return { kind = "revived", resource = resource }
            end
            return waited
        end
        Svc.sleep(300)
    end
    return { kind = "stop", reason = "点击「" .. label .. "」后未出现续关确认或返回战斗，停机保留现场（不会重复点击）" }
end

return M
