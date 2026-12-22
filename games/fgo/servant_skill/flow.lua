-- 从者技能与追加技能升级（Lua 编排，平移 games/fgo/flows/servant_skill/flow.ts）。
-- 仅依赖只读 native 查询 fgo.servant-locate / fgo.servant-verify (mode="skill") / fgo.servant-info。
-- 阈值、ROI、点击偏移、OCR 语义、循环与 fail-closed 规则逐字平移自 TS，禁止顺手放宽。
-- 点击纪律：全部点击来自同帧识别证据（模板/OCR token -> Act.tap_detected / host.tap_roi）；无证据 fail-closed。

local host = require("shared.host")
local opts_mod = require("shared.opts")
local list_scale = require("shared.list_scale")
local json = require("shared.json")

local M = {}

local TH = 0.14

local MENU_ROI = { x = 1089, y = 599, w = 191, h = 86 }
local ENHANCE_MARK_ROI = { x = 77, y = 293, w = 240, h = 216 }
local ENHANCE_JUDGE_ROI = { x = 40, y = 85, w = 170, h = 90 }
local SLOT_ROI = { x = 394, y = 194, w = 80, h = 84 }
local RESULT_TOUCH_ROI = { x = 390, y = 640, w = 525, h = 65 }
local UPGRADE_BTN_ROI = { x = 1000, y = 600, w = 260, h = 100 }
local GOTO_ROI = { x = 900, y = 280, w = 340, h = 120 }
local BACKMENU_ROI = { x = 0, y = 0, w = 260, h = 110 }
local SKILL_TITLE_ROI = { x = 900, y = 0, w = 380, h = 120 }
local TAP_HINT_ROI = { x = 340, y = 610, w = 600, h = 110 }
local CLEAR_ALL_ROI = { x = 1040, y = 170, w = 240, h = 80 }
local OVERFLOW_ROI = { x = 480, y = 520, w = 360, h = 140 }
local DETAIL_CLOSE_ROI = { x = 180, y = 520, w = 700, h = 140 }
local BARS_ROI = { x = 650, y = 60, w = 630, h = 640 }
local SYNTH_TITLE_ROI = { x = 1100, y = 0, w = 180, h = 110 }
local MENU_ICON_ROI = { x = 300, y = 500, w = 400, h = 220 }
local NOTICE_CLOSE_ROI = { x = 1180, y = 0, w = 100, h = 110 }
local ZOOM_ROI = { x = 2, y = 598, w = 110, h = 122 }
local PANEL_ROI = { x = 0, y = 80, w = 430, h = 630 }
local RESELECT_ROI = { x = 170, y = 8, w = 170, h = 80 }
local FILTER_ROI = { x = 860, y = 90, w = 170, h = 70 }
local RESET_ROI = { x = 80, y = 590, w = 300, h = 90 }
local DECIDE_ROI = { x = 900, y = 590, w = 300, h = 90 }
local ITEM_SHORT_ROI = { x = 330, y = 60, w = 400, h = 100 }
local CONFIRM_ACTION_ROI = { x = 650, y = 520, w = 500, h = 170 }
local CENTER_MESSAGE_ROI = { x = 240, y = 160, w = 800, h = 520 }
local HELP_MARK_ROI = { x = 0, y = 480, w = 560, h = 240 }
local ALL_DONE_ROI = { x = 40, y = 250, w = 340, h = 320 }
local BREAKTHROUGH_DONE_ROI = { x = 850, y = 200, w = 400, h = 175 }
local CLOSE_BTN_ROI = { x = 0, y = 0, w = 220, h = 110 }

local SKILL_LEVEL_ROIS = {
    { x = 535, y = 291, w = 138, h = 34 },
    { x = 822, y = 293, w = 135, h = 30 },
    { x = 1113, y = 294, w = 142, h = 30 },
}
local SKILL_CLICK_OFFSETS = {
    { -130, -50 },
    { -125, -48 },
    { -142, -50 },
}

local APPEND_LEVEL_ROIS = {
    { x = 453, y = 293, w = 75, h = 21 },
    { x = 646, y = 292, w = 58, h = 22 },
    { x = 826, y = 293, w = 56, h = 21 },
    { x = 999, y = 293, w = 60, h = 20 },
    { x = 1178, y = 294, w = 59, h = 20 },
}
local APPEND_CLICK_OFFSETS = {
    { -17, -45 },
    { -29, -42 },
    { -29, -44 },
    { -26, -39 },
    { -20, -40 },
}

local EXP_SAMPLE_DELAYS_MS = { 0, 420, 570, 430, 580 }

-- ---------------------------------------------------------------- 基础辅助

local function fail(msg)
    local text = tostring(msg)
    host.log("error", text)
    error({ __servant_skill_fail = true, message = text }, 0)
end

local function trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- 对应 TS ctx.sleep：取消/异常时抛出取消错误（LuaJIT 侧由 flow.run 收口）。
local function sleep(ms)
    local rc = Svc.sleep(ms)
    if rc ~= 0 or Svc.cancelled() ~= 0 then
        error("flow cancelled", 0)
    end
end

local function refresh()
    local ok, err = host.refresh()
    if not ok then
        error("servant_skill: refresh 失败: " .. tostring(err), 0)
    end
end

local function swipe(x1, y1, x2, y2, ms, hold_ms)
    local ok, err = host.swipe(x1, y1, x2, y2, ms, hold_ms)
    if not ok then
        error("servant_skill: swipe 失败: " .. tostring(err), 0)
    end
end

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        error("servant_skill: match " .. tostring(name) .. " 失败: " .. tostring(err), 0)
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function tap_evidence(hit, label)
    if not hit or hit.tok == nil then
        error("servant_skill: 点击缺少同帧识别证据（" .. tostring(label or "") .. "）", 0)
    end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "servant_skill: tap_detected 失败 rc=" .. tostring(rc)
            .. "（" .. tostring(label or "") .. "）")
        error("servant_skill: tap_detected 失败 rc=" .. tostring(rc), 0)
    end
    return true
end

local function tap_named(name, roi, threshold)
    local hit = match_hit(name, threshold or TH, roi)
    if not hit then return false end
    return tap_evidence(hit, name)
end

local function call_native(task_id, args)
    local res, err = host.call_native(task_id, args)
    return res, err
end

local function parse_first_int(text)
    local value = -1
    local seen = false
    for i = 1, #text do
        local c = string.byte(text, i)
        if c >= 48 and c <= 57 then
            if value < 0 then value = 0 end
            value = value * 10 + (c - 48)
            seen = true
            if value > 1000000 then return nil end
        elseif seen and c ~= 44 and c ~= 46 then
            break
        end
    end
    if seen then return value end
    return nil
end

local function ocr_level(roi)
    local text, err = host.ocr_text(roi)
    if err then
        error("servant_skill: ocr 失败: " .. tostring(err), 0)
    end
    if text == nil or text == json.null then text = "" end
    local v = parse_first_int(tostring(text))
    if v == nil or v < 1 or v > 120 then return nil end
    return v
end

-- ---------------------------------------------------------------- 页面判定与提示

local function on_enhance_page()
    return match_hit("enhance/interface_mark", TH, ENHANCE_MARK_ROI) ~= nil
        or match_hit("enhance/interface_judge", 0.08, ENHANCE_JUDGE_ROI) ~= nil
        or match_hit("enhance/page_title_servant", 0.02, SKILL_TITLE_ROI) ~= nil
end

local function on_ascend_page()
    return match_hit("enhance/back_menu_btn", 0.05, BACKMENU_ROI) ~= nil
end

local function find_tap_hint()
    local hit = match_hit("enhance/tap_hint", 0.05, TAP_HINT_ROI)
    if hit then return hit, "enhance/tap_hint" end
    hit = match_hit("settle/tap_hint_core", 0.10, RESULT_TOUCH_ROI)
    if hit then return hit, "settle/tap_hint_core" end
    return nil, nil
end

local function on_tap_hint()
    local hit = find_tap_hint()
    return hit ~= nil
end

--- 为 TS ctx.tapRoi(RESULT_TOUCH_ROI) 取同帧证据 token（提示模板 / OCR 行 / 当前页静态模板）。
--- 无证据返回 nil，由调用方 fail-closed 拒绝点击。
local function find_result_touch_evidence()
    local hint, hint_kind = find_tap_hint()
    if hint and hint.tok ~= nil then return hint.tok, hint_kind end

    local lines, lerr = host.ocr_lines(RESULT_TOUCH_ROI)
    if lines == nil then
        if lerr then
            host.log("debug", "servant_skill: ocr_lines 获取结果点击证据失败: " .. tostring(lerr))
        end
    elseif type(lines) == "table" then
        for _, ln in ipairs(lines) do
            if type(ln) == "table" and ln.tok ~= nil then
                return ln.tok, "ocr_line"
            end
        end
    end

    local checks = {
        { "enhance/slot_mark", TH, SLOT_ROI },
        { "enhance/page_title_servant", TH, SKILL_TITLE_ROI },
        { "enhance/skill_interface", 0.02, SKILL_TITLE_ROI },
        { "enhance/append_interface", 0.02, SKILL_TITLE_ROI },
        { "enhance/back_menu_btn", 0.05, BACKMENU_ROI },
        { "enhance/interface_mark", TH, ENHANCE_MARK_ROI },
        { "enhance/interface_judge", 0.08, ENHANCE_JUDGE_ROI },
    }
    for _, c in ipairs(checks) do
        local h = match_hit(c[1], c[2], c[3])
        if h and h.tok ~= nil then return h.tok, c[1] end
    end
    return nil, nil
end

local function tap_result_touch()
    local tok, kind = find_result_touch_evidence()
    if tok == nil then
        fail("servant_skill: 缺少同帧识别证据，拒绝点击结果区域（fail-closed）")
    end
    local ok, err = host.tap_roi(tok, RESULT_TOUCH_ROI)
    if not ok then
        host.log("warn", "servant_skill: tap_roi 结果区域失败(" .. tostring(kind) .. "): " .. tostring(err))
        error("servant_skill: tap_roi 失败: " .. tostring(err), 0)
    end
end

--- 对应 TS tapDerived：通过当前技能/追加页的同帧页面证据 token 点击槽位派生 16x16 区域。
local function tap_derived(roi, dx, dy, interface_name)
    local evidence = match_hit(interface_name, 0.08, SKILL_TITLE_ROI)
    if not evidence then
        evidence = match_hit("enhance/page_title_servant", TH, SKILL_TITLE_ROI)
    end
    if not evidence then
        evidence = match_hit("enhance/slot_mark", TH, SLOT_ROI)
    end
    if not evidence or evidence.tok == nil then
        fail("servant_skill: 技能槽位点击缺少同帧页面证据，拒绝点击（fail-closed）")
    end
    local cx = roi.x + math.floor(roi.w / 2) + dx
    local cy = roi.y + math.floor(roi.h / 2) + dy
    local target = { x = cx - 8, y = cy - 8, w = 16, h = 16 }
    local ok, err = host.tap_roi(evidence.tok, target)
    if not ok then
        host.log("warn", "servant_skill: tap_roi 槽位派生点击失败: " .. tostring(err))
        error("servant_skill: tap_roi 失败: " .. tostring(err), 0)
    end
end

-- ---------------------------------------------------------------- 导航

local function navigate_to_skill_like(kind)
    local deadline = Svc.now_ms() + 25000
    local title_name = kind == "skill" and "enhance/skill_interface" or "enhance/append_interface"
    local bar_name = kind == "skill" and "enhance/skill_bar" or "enhance/append_bar"
    while Svc.cancelled() == 0 do
        refresh()
        if Svc.now_ms() > deadline then
            host.log("error", "未能进入技能/追加技能界面，停机保留现场")
            return false
        end
        if match_hit(title_name, 0.02, SKILL_TITLE_ROI) ~= nil then return true end

        local acted = false
        if tap_named("enhance/overflow_close", OVERFLOW_ROI, 0.05) then
            sleep(800)
            acted = true
        end
        if not acted and match_hit("enhance/clear_all", 0.30, CLEAR_ALL_ROI) ~= nil then
            tap_named("enhance/close_btn", CLOSE_BTN_ROI)
            sleep(1000)
            acted = true
        end
        if not acted then
            local hint, hint_kind = find_tap_hint()
            if hint then
                if hint_kind == "enhance/tap_hint" then
                    tap_evidence(hint, "enhance/tap_hint")
                else
                    local ok, err = host.tap_roi(hint.tok, RESULT_TOUCH_ROI)
                    if not ok then
                        host.log("warn", "servant_skill: tap_roi 结果提示失败: " .. tostring(err))
                        error("servant_skill: tap_roi 失败: " .. tostring(err), 0)
                    end
                end
                sleep(800)
                acted = true
            end
        end
        if not acted and on_ascend_page() then
            if not tap_named("enhance/back_menu_btn", BACKMENU_ROI) then
                tap_named("enhance/goto_enhance_text", GOTO_ROI)
            end
            sleep(1200)
            acted = true
        end
        if not acted and on_enhance_page() and tap_named("enhance/back_menu_btn", BACKMENU_ROI) then
            sleep(1200)
            acted = true
        end
        if not acted and tap_named("enhance/menu_enhance_icon", MENU_ICON_ROI) then
            sleep(1200)
            acted = true
        end
        if not acted and match_hit("enhance/synth_title", 0.05, SYNTH_TITLE_ROI) ~= nil then
            if tap_named(bar_name, BARS_ROI, 0.05) then
                sleep(1500)
            else
                if kind == "append" then
                    swipe(950 / 1280, 520 / 720, 950 / 1280, 240 / 720, 800)
                else
                    swipe(950 / 1280, 240 / 720, 950 / 1280, 520 / 720, 800)
                end
                sleep(600)
            end
            acted = true
        end
        if not acted and tap_named("enhance/notice_close", NOTICE_CLOSE_ROI, 0.02) then
            sleep(1000)
            acted = true
        end
        if not acted and tap_named("inventory/menu", MENU_ROI) then
            sleep(800)
            acted = true
        end
        if not acted then
            sleep(500)
        end
    end
    return false
end

-- ---------------------------------------------------------------- 选人

local function verify_skill_servant(servant_id, reuse_frame)
    reuse_frame = reuse_frame == true
    local res, err = call_native("fgo.servant-verify", {
        servant_id = servant_id,
        mode = "skill",
        reuse_frame = reuse_frame,
    })
    if err then
        error("servant_skill: fgo.servant-verify 调用失败: " .. tostring(err), 0)
    end
    if type(res) ~= "table" or res == json.null then
        return { ok = false }
    end
    return res
end

local function on_servant_list()
    return match_hit("inventory/icon_scale_small", TH, ZOOM_ROI) ~= nil
        or match_hit("bond_fill/icon_scale_dense", TH, ZOOM_ROI) ~= nil
        or match_hit("bond_fill/icon_scale_large", TH, ZOOM_ROI) ~= nil
end

local function select_servant(servant_id, name, kind, exp_bonus)
    if match_hit("enhance/clear_all", 0.30, CLEAR_ALL_ROI) ~= nil then
        tap_named("enhance/close_btn", CLOSE_BTN_ROI)
        sleep(1200)
    end
    refresh()
    local list_open = match_hit("bond_fill/icon_scale_dense", TH, ZOOM_ROI) ~= nil
        or match_hit("bond_fill/icon_scale_large", TH, ZOOM_ROI) ~= nil
        or match_hit("inventory/icon_scale_small", TH, ZOOM_ROI) ~= nil
    if not list_open then
        local opened = tap_named("enhance/reselect_btn", RESELECT_ROI)
        if not opened then
            opened = tap_named("enhance/servant_select_plus", PANEL_ROI)
        end
        if not opened and match_hit("enhance/servant_up_bar", 0.02, BARS_ROI) ~= nil then
            tap_named("enhance/servant_up_bar", BARS_ROI)
            sleep(1500)
            refresh()
            opened = tap_named("enhance/servant_select_plus", PANEL_ROI)
        end
        if not opened then
            host.log("error", "未能打开从者选择列表（停机保留现场）")
            return false
        end
        sleep(1500)
    end

    -- 重置筛选为全部
    refresh()
    if tap_named("enhance/filter_btn", FILTER_ROI) then
        sleep(1200)
        refresh()
        if tap_named("enhance/filter_reset", RESET_ROI) then
            sleep(600)
            refresh()
        end
        if tap_named("enhance/filter_decide", DECIDE_ROI) then
            sleep(1500)
        end
    end

    if not list_scale.ensure_finest_list() then
        host.log("error", "从者选择列表未能切到最密档（4x4），停机保留现场")
        return false
    end

    -- 先滑回顶部
    for _ = 1, 8 do
        if Svc.cancelled() ~= 0 then break end
        swipe(600 / 1280, 200 / 720, 600 / 1280, 560 / 720, 800)
        sleep(350)
    end

    local banned = json.array({})
    local max_rounds = exp_bonus and (80 * #EXP_SAMPLE_DELAYS_MS) or 80
    local exp_phase = 0
    local interface_name = kind == "skill" and "enhance/skill_interface" or "enhance/append_interface"

    for _ = 1, max_rounds do
        if Svc.cancelled() ~= 0 then break end
        local loc, lerr = call_native("fgo.servant-locate", {
            servant_id = servant_id,
            banned = banned,
            layout = "enhance",
        })
        if lerr then
            error("servant_skill: fgo.servant-locate 调用失败: " .. tostring(lerr), 0)
        end
        if type(loc) == "table" and loc ~= json.null and loc.found == true and type(loc.hitId) == "number" then
            local rc = Act.tap_detected(loc.hitId)
            if rc ~= 0 then
                host.log("warn", "servant_skill: 原生命中 tap_detected 失败 rc=" .. tostring(rc))
                error("servant_skill: tap_detected 失败 rc=" .. tostring(rc), 0)
            end
            sleep(1200)
            local vr = verify_skill_servant(servant_id, false)
            if vr.ok then
                host.log("info", "已选中目标从者 " .. tostring(name)
                    .. "（score=" .. string.format("%.3f", loc.score) .. "）")
                return true
            end
            refresh()
            if on_servant_list() then
                sleep(500)
                refresh()
                if on_servant_list() then
                    host.log("warn", "目标从者卡片不可选（持有技能/追加技能可能已满或未解锁），停止定位 "
                        .. tostring(name) .. " (" .. tostring(servant_id) .. ")")
                    return false
                end
            end
            if type(loc.center) == "table" and loc.center ~= json.null and #banned < 32 then
                banned[#banned + 1] = { x = loc.center.x, y = loc.center.y }
            end
            refresh()
            if match_hit(interface_name, 0.08, SKILL_TITLE_ROI) ~= nil then
                if tap_named("enhance/reselect_btn", RESELECT_ROI)
                    or tap_named("enhance/servant_select_plus", PANEL_ROI) then
                    sleep(1200)
                else
                    host.log("warn", "重新打开列表未命中（可能仍在列表页），继续搜索")
                end
            end
        end
        local skipped = false
        if exp_bonus then
            exp_phase = exp_phase + 1
            if exp_phase < #EXP_SAMPLE_DELAYS_MS then
                sleep(EXP_SAMPLE_DELAYS_MS[exp_phase + 1])
                skipped = true
            else
                exp_phase = 0
            end
        end
        if not skipped then
            swipe(600 / 1280, 560 / 720, 600 / 1280, 200 / 720, 800)
            sleep(400)
        end
    end
    host.log("error", "列表翻页 80 轮仍未定位到目标从者，停机保留现场")
    return false
end

-- ---------------------------------------------------------------- 结果跳过与强化

local function skip_result()
    for i = 0, 89 do
        if Svc.cancelled() ~= 0 then break end
        sleep(500)
        if Svc.cancelled() ~= 0 then return end
        refresh()
        local handled = false
        if tap_named("enhance/overflow_close", OVERFLOW_ROI, 0.05) then
            handled = true
        end
        if not handled and tap_named("enhance/detail_close", DETAIL_CLOSE_ROI, 0.05) then
            handled = true
        end
        if not handled then
            if i >= 8
                and match_hit("enhance/slot_mark", TH, SLOT_ROI) ~= nil
                and match_hit("enhance/page_title_servant", TH, SKILL_TITLE_ROI) ~= nil
                and not on_tap_hint() then
                return
            end
            if i >= 8 and on_ascend_page() then return end
            if i >= 8
                and match_hit("enhance/skill_interface", 0.02, SKILL_TITLE_ROI) ~= nil
                and not on_tap_hint() then
                return
            end
            tap_result_touch()
        end
    end
end

local function material_stop(kind)
    if match_hit("enhance/no_material", TH, UPGRADE_BTN_ROI) ~= nil then return "material_short" end
    if match_hit("enhance/item_short", TH, ITEM_SHORT_ROI) ~= nil then return "material_short" end
    if match_hit("enhance/level_full", TH, CENTER_MESSAGE_ROI) ~= nil then return "level_full" end
    if kind == "append" and match_hit("enhance/coin_short", TH, CENTER_MESSAGE_ROI) ~= nil then
        return "material_short"
    end
    return nil
end

local function upgrade_once(kind)
    if not tap_named("enhance/upgrade_btn", UPGRADE_BTN_ROI)
        and not tap_named("enhance/upgrade_btn2", UPGRADE_BTN_ROI) then
        if match_hit("enhance/no_material", TH, UPGRADE_BTN_ROI) ~= nil then
            return "material_short"
        end
        return "failed"
    end
    sleep(1000)
    local confirmed = false
    for _ = 1, 6 do
        if confirmed then break end
        if Svc.cancelled() ~= 0 then break end
        refresh()
        confirmed = tap_named("enhance/confirm_btn", CONFIRM_ACTION_ROI)
        if not confirmed then sleep(700) end
    end
    if not confirmed then
        confirmed = tap_named("enhance/confirm_btn_wide", CONFIRM_ACTION_ROI, 0.08)
    end
    if not confirmed then return "failed" end
    sleep(1200)
    skip_result()
    refresh()
    if match_hit("enhance/all_done", 0.08, ALL_DONE_ROI) ~= nil then return "all_done" end
    if match_hit("enhance/complete_mark", TH, HELP_MARK_ROI) ~= nil
        or match_hit("enhance/breakthrough_done", TH, BREAKTHROUGH_DONE_ROI) ~= nil then
        return "reached"
    end
    local stop = material_stop(kind)
    if stop then return stop end
    if match_hit("summon/network_error", 0.03, CENTER_MESSAGE_ROI) ~= nil then
        host.log("warn", "疑似断网弹窗（严格阈值命中），停机保留现场")
        return "failed"
    end
    return "none"
end

-- ---------------------------------------------------------------- 主流程

local function lv_text(v)
    if v == nil then return "-1" end
    return tostring(v)
end

local function run_servant_skill(raw_opts)
    local raw = raw_opts
    local o = raw
    if type(raw) == "table" and raw ~= json.null
        and type(raw.opts) == "table" and raw.opts ~= json.null then
        o = raw.opts
    end
    if type(o) ~= "table" or o == json.null then o = {} end

    local kind = opts_mod.as_enum(o.kind, { "skill", "append" }, "skill")
    local servant_id = trim(opts_mod.as_str(o.servant_id, ""))
    local mode = opts_mod.as_enum(o.mode, { "all", "custom" }, "all")
    local custom = mode == "custom"
    local all_target = opts_mod.clamp(opts_mod.as_int(o.target_level, 10), 1, 10)
    local unlock_allowed = custom or opts_mod.as_bool(o.unlock_skills, false)
    local exp_bonus = opts_mod.as_bool(o.exp_bonus, false)
    local check_only = opts_mod.as_bool(o.check_only, false)
    local cap = math.max(1, opts_mod.as_int(o.max_upgrades, 120))

    local level_rois = kind == "skill" and SKILL_LEVEL_ROIS or APPEND_LEVEL_ROIS
    local offsets = kind == "skill" and SKILL_CLICK_OFFSETS or APPEND_CLICK_OFFSETS
    local slot_label = kind == "skill" and "技能" or "追加技能"
    local interface_name = kind == "skill" and "enhance/skill_interface" or "enhance/append_interface"

    local targets = {}
    for i = 1, #level_rois do
        if not custom then
            targets[i] = all_target
        else
            local key = (kind == "skill" and "skill" or "append") .. tostring(i) .. "_level"
            targets[i] = opts_mod.clamp(opts_mod.as_int(o[key], 0), 0, 10)
        end
    end

    if #servant_id > 0 then
        local info, ierr = call_native("fgo.servant-info", { servant_id = servant_id })
        if ierr or type(info) ~= "table" or info == json.null
            or type(info.id) ~= "string" or info.id == "" then
            fail("图鉴表中没有从者 id " .. servant_id)
        end
        local info_name = tostring(info.name)
        if not navigate_to_skill_like(kind) then
            fail("未能进入" .. slot_label .. "强化界面")
        end
        local already = verify_skill_servant(servant_id, false)
        if already.ok then
            host.log("info", "已在" .. slot_label .. "页选中目标从者 " .. info_name .. "（数值配对核验通过）")
        elseif not select_servant(servant_id, info_name, kind, exp_bonus) then
            fail("未能选中目标从者 " .. info_name .. " (" .. servant_id .. ")")
        end
    else
        refresh()
        if match_hit(interface_name, TH, SKILL_TITLE_ROI) == nil then
            fail("当前不在" .. slot_label .. "强化界面且未指定 servant_id，停机保留现场")
        end
    end

    if check_only then
        for i = 1, #level_rois do
            refresh()
            local lv = ocr_level(level_rois[i])
            if lv ~= nil then
                host.log("info", "只读检查：" .. slot_label .. tostring(i)
                    .. " 当前 Lv." .. tostring(lv) .. "（目标 " .. tostring(targets[i]) .. "）")
            else
                host.log("warn", "只读检查：" .. slot_label .. tostring(i)
                    .. " 等级未读出（目标 " .. tostring(targets[i]) .. "）")
            end
        end
        host.log("info", "技能只读检查结束（未强化、未消耗材料）")
        return "done"
    end

    local any_target = false
    for i = 1, #targets do
        if targets[i] > 0 then
            any_target = true
            break
        end
    end
    if not any_target then
        fail("所有槽位目标均为 0（关闭/不解锁），没有可强化的技能")
    end

    local actions = 0
    local stop_all = false
    host.log("info", "开始" .. slot_label .. "升级：模式=" .. mode .. "，最多 " .. tostring(cap) .. " 次操作")

    for i = 1, #level_rois do
        if stop_all or actions >= cap or Svc.cancelled() ~= 0 then break end
        local roi = level_rois[i]
        local off = offsets[i]
        local dx, dy = off[1], off[2]
        local target = targets[i]
        if target == 0 then
            host.log("info", slot_label .. tostring(i) .. " 目标 0，跳过")
        else
            local start_lv = nil
            local last_lv = nil
            local reason = "done"
            local miss = 0
            while actions < cap and Svc.cancelled() == 0 do
                refresh()
                if match_hit("enhance/all_done", 0.08, ALL_DONE_ROI) ~= nil then
                    reason = "all_done"
                    stop_all = true
                    break
                end
                local lv = ocr_level(roi)
                if lv == nil then
                    miss = miss + 1
                    if miss >= 10 then
                        reason = "unread"
                        break
                    end
                    sleep(600)
                else
                    miss = 0
                    if start_lv == nil then start_lv = lv end
                    last_lv = lv
                    if lv >= target then
                        reason = "target"
                        break
                    end

                    tap_derived(roi, dx, dy, interface_name)
                    sleep(900)
                    refresh()
                    if match_hit("enhance/no_material", TH, UPGRADE_BTN_ROI) ~= nil then
                        host.log("info", slot_label .. tostring(i) .. " 所需道具不足，停在该槽（Lv."
                            .. tostring(lv) .. "，目标 " .. tostring(target) .. "）")
                        reason = "item_short"
                        break
                    end
                    if kind == "append" and match_hit("enhance/unlock_btn", TH, CENTER_MESSAGE_ROI) ~= nil then
                        if not unlock_allowed then
                            host.log("info", "追加技能未解锁且未开启解放，跳过该技能")
                            reason = "locked_skip"
                            break
                        end
                        tap_named("enhance/unlock_btn", CENTER_MESSAGE_ROI)
                        sleep(500)
                        refresh()
                        tap_named("enhance/confirm_btn", CONFIRM_ACTION_ROI)
                        sleep(800)
                        refresh()
                    end

                    local before = lv
                    actions = actions + 1
                    local res = upgrade_once(kind)
                    if res == "none" or res == "reached" then
                        local after = ocr_level(roi)
                        if after ~= nil then
                            local stable = after
                            for _ = 1, 5 do
                                if stable ~= before or Svc.cancelled() ~= 0 then break end
                                sleep(600)
                                refresh()
                                local v = ocr_level(roi)
                                if v ~= nil then stable = v end
                            end
                            last_lv = stable
                            if stable - before ~= 1 then
                                host.log("warn", slot_label .. tostring(i) .. " 升级后等级 "
                                    .. tostring(before) .. "→" .. tostring(stable) .. " 非恰好 +1，停该槽")
                                reason = "no_plus1"
                                break
                            end
                        else
                            host.log("warn", slot_label .. tostring(i) .. " 升级后等级未读出，继续下一轮复读")
                        end
                    elseif res == "all_done" then
                        reason = "all_done"
                        stop_all = true
                        break
                    elseif res == "material_short" or res == "level_full" then
                        reason = "material_stop"
                        break
                    else
                        host.log("info", slot_label .. tostring(i) .. " 小结：Lv." .. lv_text(start_lv)
                            .. "→Lv." .. lv_text(last_lv) .. "（目标 " .. tostring(target) .. "）原因=failed")
                        fail(slot_label .. "强化步骤未得到预期证据，停机保留现场")
                    end
                end
            end
            host.log("info", slot_label .. tostring(i) .. " 小结：Lv." .. lv_text(start_lv)
                .. "→Lv." .. lv_text(last_lv) .. "（目标 " .. tostring(target) .. "）原因=" .. reason)
        end
    end
    host.log("info", slot_label .. "升级结束（操作 " .. tostring(actions) .. " 次）")
    return "done"
end

--- 入口：返回 "done" | "failed" | "cancelled"；ctx.fail 等价路径已由 fail() 记录 error 日志。
function M.run(raw_opts)
    local ok, res = pcall(run_servant_skill, raw_opts)
    if Svc.cancelled() ~= 0 then return "cancelled" end
    if ok then
        if res == "done" or res == "failed" or res == "cancelled" then return res end
        return "done"
    end
    if type(res) == "table" and res.__servant_skill_fail == true then
        return "failed"
    end
    local msg = tostring(res)
    if string.find(msg, "flow cancelled", 1, true) ~= nil then
        return "cancelled"
    end
    error(msg, 0)
end

return M
