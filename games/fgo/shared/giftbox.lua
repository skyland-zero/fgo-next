-- 礼物盒（整理邮箱）Lua 实现（平移 flows/_shared/giftbox.ts）：
-- 与 Zig games/fgo/core/task_mail.zig 同常量/同阈值/同流程。
-- 仅使用通用流程能力（match/tap_detected/tap_roi/ocr/avg_color/snapshot/diff_ratio/swipe）。
-- 点击纪律：固定中心点击也须带同帧识别证据 token（host.tap_roi），缺证据 fail-closed。

local host = require("shared.host")
local opts_mod = require("shared.opts")
local list_scale = require("shared.list_scale")
local list_nav = require("shared.list_nav")
local screen = require("shared.screen")

local M = {}

local R = {
    giftbox_mark = { x = 189, y = 5, w = 328, h = 145 },
    all_receive_btn = { x = 1047, y = 193, w = 120, h = 53 },
    gift_full_roi = { x = 785, y = 389, w = 287, h = 130 },
    full_text_roi = { x = 400, y = 230, w = 460, h = 80 },
    receive_ok_roi = { x = 700, y = 518, w = 271, h = 79 },
    filter_exp_roi = { x = 438, y = 214, w = 192, h = 71 },
    empty_text_roi = { x = 216, y = 385, w = 590, h = 75 },
    df_icon_col = { x = 100, y = 183, w = 107, h = 537 },
    list_region = { x = 73, y = 166, w = 847, h = 554 },
    filter_panel = { x = 180, y = 130, w = 920, h = 480 },
    filter_btn_center = { x = 1157, y = 128, w = 1, h = 1 },
    filter_reset_btn = { x = 100, y = 590, w = 300, h = 90 },
    filter_bottom_bar = { x = 0, y = 580, w = 1280, h = 130 },
    filter_exp_center = { x = 534, y = 248, w = 1, h = 1 },
    gift_icon_center = { x = 429, y = 671, w = 1, h = 1 },
    selected_receive_center = { x = 1150, y = 372, w = 1, h = 1 },
    gift_full_close_center = { x = 640, y = 560, w = 1, h = 1 },
    network_ok_center = { x = 835, y = 557, w = 1, h = 1 },
    back_btn = { x = 0, y = 0, w = 230, h = 100 },
    back_menu = { x = 0, y = 0, w = 260, h = 110 },
    close_btn = { x = 0, y = 0, w = 260, h = 110 },
    main_menu = { x = 1104, y = 613, w = 163, h = 63 },
    network_error = { x = 703, y = 529, w = 271, h = 68 },
}

local STAR_CENTERS = {
    { x = 640, y = 483, w = 1, h = 1 }, -- 3 星
    { x = 453, y = 483, w = 1, h = 1 }, -- 4 星
    { x = 265, y = 483, w = 1, h = 1 }, -- 5 星
}
local STAR_NAMES = { "giftbox/3星未选中", "giftbox/4星未选中", "giftbox/5星未选中" }
local STAR_ICON_NAMES = { "giftbox/三星狗粮图标", "giftbox/四星狗粮图标", "giftbox/五星狗粮图标" }
local STACK_MARKS = {
    "mail/1", "mail/2", "mail/3", "mail/4", "mail/5", "mail/6",
    "mail/unused/7", "mail/unused/8", "mail/unused/9",
}

local TH_ICON = 0.12
local TH_CHECKBOX = 0.10
local TH_BUTTON = 0.12
local TH_DEFAULT = 0.05
local MIN_ROW_HEIGHT = 57
local MAX_ROWS_PER_PAGE = 12
local ROW_EXCLUDE = 36
local NUM_DX = 179
local NUM_DY = -51
local NUM_W = 79
local NUM_H = 38
local CHOSEN_DX = 667
local CHOSEN_DY = 29
local CHOSEN_W = 60
local CHOSEN_H = 60

local function pick(o, snake, camel)
    if o[snake] ~= nil then return o[snake] end
    return o[camel]
end

local function resolve_opts(o)
    o = o or {}
    local kind = o.kind == "fou" and "fou" or "exp"
    local all = o.mode == "all"
    local star4 = opts_mod.as_bool(o.star4, true)
    local star5 = opts_mod.as_bool(o.star5, true)
    if kind == "fou" then
        -- 芙芙模式强制走「全部领取」（stack 模式的图标模板仅含狗粮）；筛选层已严格排除 4★/5★。
        all = true
        -- 安全硬锁：芙芙模式绝不允许勾选 4★/5★。
        star4 = false
        star5 = false
    end
    local default_label = "礼物盒"
    if kind == "fou" then default_label = "礼物盒(芙芙)" end
    return {
        kind = kind,
        all = all,
        max_stack = opts_mod.as_int(pick(o, "max_stack", "maxStack"), 10),
        max_select = opts_mod.as_int(pick(o, "max_select", "maxSelect"), 99),
        star1 = opts_mod.as_bool(o.star1, kind == "fou"),
        star2 = opts_mod.as_bool(o.star2, kind == "fou"),
        star3 = opts_mod.as_bool(o.star3, true),
        star4 = star4,
        star5 = star5,
        scrolls_per_batch = opts_mod.as_int(pick(o, "scrolls_per_batch", "scrollsPerBatch"), 10),
        max_batches = opts_mod.as_int(pick(o, "max_batches", "maxBatches"), 20),
        label = opts_mod.as_non_empty_str(o.label, default_label),
        dry_run = opts_mod.as_bool(pick(o, "dry_run", "dryRun"), false),
    }
end

local function parse_stack_count(s)
    local t = tostring(s or ""):gsub("%s+", "")
    local best_end = 0
    for _, ch in ipairs({ "×", "x", "X" }) do
        local idx = 1
        while true do
            local i = t:find(ch, idx, true)
            if not i then break end
            local e = i + #ch
            if e > best_end then best_end = e end
            idx = i + 1
        end
    end
    local start = 1
    if best_end > 0 then start = best_end end
    local digits = {}
    for i = start, #t do
        local c = t:sub(i, i)
        if c >= "0" and c <= "9" then
            digits[#digits + 1] = c
        elseif #digits > 0 then
            break
        end
    end
    if #digits > 0 then
        local n = tonumber(table.concat(digits))
        if n then return n end
    end
    local last = nil
    for run in t:gmatch("%d+") do last = run end
    if last then
        local n = tonumber(last)
        if n then return n end
    end
    return nil
end

local function is_holding_full_text(s)
    local t = tostring(s or ""):gsub("%s+", "")
    return t:find("已达上限", 1, true) ~= nil
        or t:find("上限に達", 1, true) ~= nil
        or t:find("所持上限", 1, true) ~= nil
end

local function button_selected(r, g, b)
    local mx = math.max(r, g, b)
    local mn = math.min(r, g, b)
    return mx - mn < 50
end

local function checkbox_chosen(r, _g, b)
    return r - b > 70 and r > 150
end

M.parse_stack_count = parse_stack_count
M.is_holding_full_text = is_holding_full_text
M.button_selected = button_selected
M.checkbox_chosen = checkbox_chosen

local function clamp_rect(r)
    local x0 = math.max(0, r.x)
    local y0 = math.max(0, r.y)
    local x1 = math.min(1280, r.x + r.w)
    local y1 = math.min(720, r.y + r.h)
    if x1 <= x0 or y1 <= y0 then return nil end
    return { x = x0, y = y0, w = x1 - x0, h = y1 - y0 }
end

local function row_check_box(row)
    return { x = row.cx + CHOSEN_DX, y = row.cy + CHOSEN_DY, w = CHOSEN_W, h = CHOSEN_H }
end

local function row_count_region(row)
    return { x = row.cx + NUM_DX, y = row.cy + NUM_DY, w = NUM_W, h = NUM_H }
end

function M.run_giftbox(opts_in)
    local opts = resolve_opts(opts_in)
    local res = { ok = false, claimed_stacks = 0, claimed_rounds = 0, stopped_full = false }
    local tag = "[" .. opts.label .. "] "
    local function log(level, msg)
        host.log(level, tag .. msg)
    end

    if opts.kind == "fou" then
        if not opts.star1 and not opts.star2 and not opts.star3 then
            log("error", "芙芙模式没有选择任何星级（star1/2/3 至少开一个）")
            return res
        end
    elseif not opts.star3 and not opts.star4 and not opts.star5 then
        log("error", "没有选择任何星级（star3/4/5 至少开一个）")
        return res
    end

    local function refresh()
        local ok = host.refresh()
        if not ok then
            log("warn", "截图失败")
            return false
        end
        return true
    end

    local function match(name, th, roi)
        local hit = host.match(name, th, roi)
        if hit and hit.found then return hit end
        return nil
    end

    local function tap_hit(hit)
        local rc = Act.tap_detected(hit.tok)
        if rc ~= 0 then
            log("warn", "tap_detected 失败 rc=" .. tostring(rc))
            return false
        end
        return true
    end

    local function tap_roi_tok(tok, roi, what)
        if not tok then
            log("error", "缺少同帧识别证据，拒绝点击 " .. tostring(what))
            return false
        end
        local ok, err = host.tap_roi(tok, roi)
        if not ok then
            log("warn", "tap_roi 失败(" .. tostring(what) .. "): " .. tostring(err))
            return false
        end
        return true
    end

    local function ocr_text(roi)
        local text = host.ocr_text(roi)
        if text == nil then return "" end
        return tostring(text)
    end

    local function ocr_has(roi, needle)
        return ocr_text(roi):find(needle, 1, true) ~= nil
    end

    local function avg_color_u8(roi)
        local c = host.avg_color(roi)
        if not c then return nil end
        return { r = math.floor(c.r), g = math.floor(c.g), b = math.floor(c.b) }
    end

    local function in_giftbox()
        return match("giftbox/礼物盒界面标志", TH_BUTTON, R.giftbox_mark) ~= nil
    end

    local function is_main_interface()
        return screen.is_main_interface()
    end

    local function main_evidence()
        return match("menu", screen.TH.menu, screen.ROI.main_menu)
            or match("menu_cn", screen.TH.menu, screen.ROI.main_menu)
    end

    local function navigate_giftbox()
        if not refresh() then return false end
        if in_giftbox() then
            log("info", "已在礼物盒界面")
            return true
        end
        if not is_main_interface() then
            if not screen.return_to_main({ max_steps = 4, step_sleep_ms = 1200, refresh = refresh }) then
                log("error", "当前既非主界面/礼物盒，也无可用返回入口，请手动进入礼物盒")
                return false
            end
        end
        for attempt = 1, 3 do
            if Svc.cancelled() ~= 0 then return false end
            local ev = main_evidence()
            if not ev then
                log("error", "主界面未找到菜单证据，无法点击礼物盒入口，停机")
                return false
            end
            if not tap_roi_tok(ev.tok, R.gift_icon_center, "礼物盒图标") then return false end
            Svc.sleep(1200)
            for _ = 1, 6 do
                if Svc.cancelled() ~= 0 then return false end
                if not refresh() then return false end
                if in_giftbox() then
                    log("info", "已进入礼物盒界面")
                    return true
                end
                Svc.sleep(500)
            end
            log("warn", "第 " .. tostring(attempt) .. " 次点击礼物盒图标未进入，重试")
            if not refresh() or not is_main_interface() then break end
        end
        log("error", "无法进入礼物盒，停机")
        return false
    end

    local function filter_panel_hit()
        return match("giftbox/筛选面板决定按钮", TH_BUTTON, R.filter_bottom_bar)
    end

    local function filter_panel_open()
        return filter_panel_hit() ~= nil
    end

    local function set_star(idx, want)
        local name = STAR_NAMES[idx]
        local c = STAR_CENTERS[idx]
        local roi = { x = c.x - 30, y = c.y - 30, w = 60, h = 60 }
        for _ = 1, 3 do
            if Svc.cancelled() ~= 0 then return false end
            if not refresh() then return false end
            local rgb = avg_color_u8(roi)
            if not rgb then
                log("error", "星级 " .. tostring(idx + 2) .. " 颜色读取失败")
                return false
            end
            local selected = button_selected(rgb.r, rgb.g, rgb.b)
            if selected == want then return true end
            -- 未选中态优先点模板命中中心（有识别证据），否则用筛选面板决定按钮作同帧证据点已确认按钮中心。
            local hit = match(name, TH_BUTTON, roi)
            if hit then
                if not tap_hit(hit) then return false end
            else
                local panel = filter_panel_hit()
                if not panel then
                    log("error", "星级 " .. tostring(idx + 2) .. " 点击缺少筛选面板证据，中止")
                    return false
                end
                if not tap_roi_tok(panel.tok, c, "星级 " .. tostring(idx + 2)) then return false end
            end
            Svc.sleep(400)
        end
        if not refresh() then return false end
        local rgb = avg_color_u8(roi)
        if rgb and button_selected(rgb.r, rgb.g, rgb.b) == want then return true end
        log("error", "星级 " .. tostring(idx + 2) .. " 筛选状态调整失败")
        return false
    end

    local function hit_rect(h)
        return {
            x = math.max(0, math.floor((h.x - h.w / 2) + 0.5)),
            y = math.max(0, math.floor((h.y - h.h / 2) + 0.5)),
            w = math.max(1, math.floor(h.w + 0.5)),
            h = math.max(1, math.floor(h.h + 0.5)),
        }
    end

    local function is_selected_btn(roi)
        local rgb = avg_color_u8(roi)
        if not rgb then return nil end
        return button_selected(rgb.r, rgb.g, rgb.b)
    end

    local function scroll_filter_panel(to_top)
        local diff_roi = { x = 180, y = 130, w = 920, h = 460 }
        local from
        local to
        if to_top then
            from = list_nav.point_in_rect(R.filter_panel, 0.988, 0.25)
            to = list_nav.point_in_rect(R.filter_panel, 0.988, 0.979)
        else
            from = list_nav.point_in_rect(R.filter_panel, 0.988, 0.81)
            to = list_nav.point_in_rect(R.filter_panel, 0.988, 0.15)
        end
        for _ = 1, 4 do
            if Svc.cancelled() ~= 0 then return false end
            local before = host.snapshot(diff_roi)
            if not before then
                log("error", "筛选面板滚动前快照失败")
                return false
            end
            list_nav.swipe_points(from, to, 400)
            Svc.sleep(650)
            if not refresh() then return false end
            if list_nav.is_region_still(before, diff_roi, 0.002) then break end
        end
        return true
    end

    local function apply_fou_filter()
        local fou_roi = { x = 600, y = 185, w = 300, h = 95 }
        local star_row_roi = { x = 180, y = 420, w = 920, h = 120 }
        for pass = 1, 2 do
            if not scroll_filter_panel(true) then return false end
            local fou_hit = match("archive/fou_btn", 0.015, fou_roi)
            if not fou_hit then
                local retried = false
                if pass == 1 then
                    local rh = match("enhance/filter_reset", 0.14, R.filter_reset_btn)
                        or match("giftbox/初始设定按钮", 0.25, R.filter_reset_btn)
                    if rh then
                        if not tap_hit(rh) then return false end
                        Svc.sleep(600)
                        if not refresh() then return false end
                        retried = true
                    end
                end
                if not retried then
                    log("error", "礼物盒筛选面板未找到未选中态「芙芙」按钮（拒绝在旧筛选上领取）")
                    return false
                end
            else
                local fou_btn_rect = hit_rect(fou_hit)
                local sel0 = is_selected_btn(fou_btn_rect)
                if sel0 == nil then
                    log("error", "礼物盒「芙芙」按钮选中态颜色读取失败，拒绝继续")
                    return false
                end
                if sel0 then
                    log("error", "礼物盒重置后「芙芙」按钮仍为选中态，拒绝继续")
                    return false
                end
                if not tap_hit(fou_hit) then return false end
                Svc.sleep(450)
                if not refresh() then return false end
                local sel1 = is_selected_btn(fou_btn_rect)
                if sel1 == nil then
                    log("error", "礼物盒「芙芙」按钮选中态颜色读取失败，拒绝继续")
                    return false
                end
                if not sel1 then
                    log("error", "礼物盒「芙芙」按钮点击后未切换为白底选中态，拒绝继续")
                    return false
                end
                break
            end
        end
        if not scroll_filter_panel(false) then return false end
        local star_specs = {
            { tpl = "archive/star5", star = 5, want = false },
            { tpl = "archive/star4", star = 4, want = false },
            { tpl = "archive/star3", star = 3, want = opts.star3 },
            { tpl = "archive/star2", star = 2, want = opts.star2 },
            { tpl = "archive/star1", star = 1, want = opts.star1 },
        }
        local rects = {}
        for _, s in ipairs(star_specs) do
            local h = match(s.tpl, 0.03, star_row_roi)
            if not h then
                log("error", "礼物盒筛选面板未找到星级按钮 " .. s.tpl .. "，拒绝继续")
                return false
            end
            local r = hit_rect(h)
            local sel = is_selected_btn(r)
            if sel == nil then
                log("error", "礼物盒 ★" .. tostring(s.star) .. " 选中态颜色读取失败，拒绝继续")
                return false
            end
            if sel then
                log("error", "礼物盒重置后 ★" .. tostring(s.star) .. " 仍为选中态，拒绝继续")
                return false
            end
            rects[#rects + 1] = { star = s.star, want = s.want, rect = r }
        end
        for _, item in ipairs(rects) do
            if item.want then
                if Svc.cancelled() ~= 0 then return false end
                local panel = filter_panel_hit()
                if not panel then
                    log("error", "礼物盒 ★" .. tostring(item.star) .. " 点击前未找到筛选面板决定按钮，拒绝继续")
                    return false
                end
                if not tap_roi_tok(panel.tok, item.rect, "星级" .. tostring(item.star)) then return false end
                Svc.sleep(320)
                if not refresh() then return false end
                local sel = is_selected_btn(item.rect)
                if sel == nil then
                    log("error", "礼物盒 ★" .. tostring(item.star) .. " 选中态颜色读取失败，拒绝继续")
                    return false
                end
                if not sel then
                    log("error", "礼物盒 ★" .. tostring(item.star) .. " 点击后未切换为白底选中态，拒绝继续")
                    return false
                end
            end
        end
        -- 终检：严禁 4★/5★ 被选中
        for _, item in ipairs(rects) do
            local sel = is_selected_btn(item.rect)
            if sel == nil then
                log("error", "礼物盒 ★" .. tostring(item.star) .. " 最终选中态颜色读取失败，立即中止")
                return false
            end
            if item.star >= 4 and sel then
                log("error", "安全拦截：检测到礼物盒 ★" .. tostring(item.star) .. " 处于选中态，立即中止")
                return false
            end
            if item.star <= 3 and sel ~= item.want then
                log("error", "礼物盒 ★" .. tostring(item.star) .. " 最终选中态校验失败，立即中止")
                return false
            end
        end
        log("info", "礼物盒已严格校验筛选：芙芙 + ★["
            .. (opts.star1 and "1" or "") .. (opts.star2 and "2" or "") .. (opts.star3 and "3" or "")
            .. "]（排除 4★/5★）")
        return true
    end

    local function tap_filter_button()
        local mark = match("giftbox/礼物盒界面标志", TH_BUTTON, R.giftbox_mark)
        if not mark then
            log("error", "未识别到礼物盒界面标志，无法打开筛选（fail-closed）")
            return false
        end
        return tap_roi_tok(mark.tok, R.filter_btn_center, "筛选按钮")
    end

    local function apply_filter()
        log("info", opts.kind == "fou" and "设置筛选：1~3★芙芙（排除 4★/5★）" or "设置筛选：从者经验值 + 星级")
        if not refresh() then return false end
        if not tap_filter_button() then return false end
        Svc.sleep(1200)
        local open = false
        for _ = 1, 2 do
            if Svc.cancelled() ~= 0 then return false end
            if not refresh() then return false end
            if filter_panel_open() then
                open = true
                break
            end
            if not tap_filter_button() then return false end
            Svc.sleep(1000)
        end
        if not open then
            log("error", "筛选面板打不开，终止整理")
            return false
        end
        -- 等待弹窗入场稳定，避免紧随其后的「回到初始设定」点击被动画吞掉。
        Svc.sleep(300)
        if not refresh() then return false end
        -- 先强制重置筛选（回到初始设定），再滚动到顶部开始查找要设置的项。
        local reset_done = false
        for _ = 1, 4 do
            if Svc.cancelled() ~= 0 then return false end
            local hit = match("enhance/filter_reset", 0.14, R.filter_reset_btn)
                or match("giftbox/初始设定按钮", 0.25, R.filter_reset_btn)
            if not hit then
                if reset_done then break end
                Svc.sleep(400)
                if not refresh() then return false end
            else
                if not tap_hit(hit) then return false end
                Svc.sleep(600)
                if not refresh() then return false end
                reset_done = true
                log("info", "筛选已重置（回到初始设定）")
                break
            end
        end
        if not reset_done then
            log("error", "筛选面板未找到「回到初始设定」按钮，拒绝在旧筛选上领取")
            return false
        end
        if opts.kind == "fou" then
            if not apply_fou_filter() then return false end
        else
            if not scroll_filter_panel(true) then return false end
            local panel = filter_panel_hit()
            if not panel then
                log("error", "筛选面板未找到决定按钮，无法点击经验值选项")
                return false
            end
            if not tap_roi_tok(panel.tok, R.filter_exp_center, "经验值筛选") then return false end
            Svc.sleep(500)
            if not refresh() then return false end
            local exp_rgb = avg_color_u8(R.filter_exp_roi)
            if not exp_rgb then
                log("error", "筛选-经验值颜色读取失败，终止")
                return false
            end
            local exp_ocr = ocr_text(R.filter_exp_roi)
            local exp_sel = button_selected(exp_rgb.r, exp_rgb.g, exp_rgb.b)
            log("debug", "筛选-经验值核对：ocr=[" .. exp_ocr .. "] rgb=("
                .. tostring(exp_rgb.r) .. "," .. tostring(exp_rgb.g) .. "," .. tostring(exp_rgb.b)
                .. ") selected=" .. tostring(exp_sel))
            -- OCR 单行偶尔漏字（实测读成「(经值）」），只要求命中任一关键字；选中态由颜色判定。
            local exp_text_ok = exp_ocr:find("经", 1, true) ~= nil
                or exp_ocr:find("验", 1, true) ~= nil
                or exp_ocr:find("值", 1, true) ~= nil
            if not exp_text_ok or not exp_sel then
                log("error", "筛选面板位置异常：未读到/未选中「经验值」，终止")
                return false
            end
            if not scroll_filter_panel(false) then return false end
            local want = { opts.star3, opts.star4, opts.star5 }
            for i = 1, 3 do
                if not set_star(i, want[i]) then return false end
            end
        end
        local decide = filter_panel_hit()
        if not decide then
            log("error", "未找到筛选决定按钮，停机")
            return false
        end
        if not tap_hit(decide) then return false end
        Svc.sleep(1000)
        if not refresh() then return false end
        if filter_panel_open() then
            log("error", "筛选面板仍未关闭，停机")
            return false
        end
        return true
    end

    local function find_all(name, region, thr, out)
        local reg = clamp_rect(region)
        if not reg then return end
        if #out >= MAX_ROWS_PER_PAGE or reg.h < MIN_ROW_HEIGHT or reg.w < 10 then return end
        local hit = match(name, thr, reg)
        if not hit then return end
        out[#out + 1] = { x = hit.x, y = hit.y }
        local top_h = hit.y - ROW_EXCLUDE - reg.y
        if top_h >= MIN_ROW_HEIGHT then
            find_all(name, { x = reg.x, y = reg.y, w = reg.w, h = top_h }, thr, out)
        end
        local bot_y = hit.y + ROW_EXCLUDE
        local bot_h = reg.y + reg.h - bot_y
        if bot_h >= MIN_ROW_HEIGHT then
            find_all(name, { x = reg.x, y = bot_y, w = reg.w, h = bot_h }, thr, out)
        end
    end

    local function row_candidates()
        local rows = {}
        local enabled = { opts.star3, opts.star4, opts.star5 }
        for star = 1, 3 do
            if enabled[star] then
                local hits = {}
                find_all(STAR_ICON_NAMES[star], R.df_icon_col, TH_ICON, hits)
                for _, p in ipairs(hits) do
                    local dup = false
                    for _, r in ipairs(rows) do
                        if math.abs(r.cy - p.y) < ROW_EXCLUDE then
                            dup = true
                            break
                        end
                    end
                    if not dup then
                        rows[#rows + 1] = { star = star, cx = p.x, cy = p.y }
                    end
                end
            end
        end
        table.sort(rows, function(a, b) return a.cy < b.cy end)
        return rows
    end

    local function is_chosen(row)
        local cb = clamp_rect(row_check_box(row))
        if not cb then return true end
        if match("giftbox/勾选框已选中", TH_CHECKBOX, cb) then return true end
        local rgb = avg_color_u8(cb)
        if not rgb then return true end
        return checkbox_chosen(rgb.r, rgb.g, rgb.b)
    end

    local function row_count(row)
        local roi = clamp_rect(row_count_region(row))
        if not roi then return nil end
        local text = ocr_text(roi)
        if text ~= "" then
            local cleaned = text:gsub(",", "")
            local digits = cleaned:match("%d+")
            if digits then
                local n = tonumber(digits)
                if n and n > 0 then return n end
            end
            local p = parse_stack_count(text)
            if p ~= nil then return p end
        end
        for i = 1, #STACK_MARKS do
            if match(STACK_MARKS[i], 0.05, roi) then return i end
        end
        return nil
    end

    local function holding_full()
        local hit = match("giftbox/礼物盒已满提示", TH_BUTTON, R.gift_full_roi)
        if hit then return true, hit.tok end
        local text = ocr_text(R.full_text_roi)
        if is_holding_full_text(text) then
            log("debug", "持有上限弹窗 OCR=" .. text)
            local lines = host.ocr_lines(R.full_text_roi)
            local tok = nil
            if lines then
                for _, ln in ipairs(lines) do
                    if ln.tok then
                        tok = ln.tok
                        if is_holding_full_text(ln.text) then break end
                    end
                end
            end
            return true, tok
        end
        return false, nil
    end

    local function find_confirm_dialog()
        return match("giftbox/领取确认按钮", TH_BUTTON, R.receive_ok_roi)
    end

    local function handle_claim()
        for _ = 1, 8 do
            if Svc.cancelled() ~= 0 then return "none" end
            if not refresh() then return "none" end
            -- 先判持有上限：上限弹窗的文案/按钮可能被 networkerror 模板误命中，必须先识别关掉。
            local full, full_tok = holding_full()
            if full then
                log("warn", "所持道具数量已达上限，关闭弹窗并停止")
                if full_tok then
                    if not tap_roi_tok(full_tok, R.gift_full_close_center, "关闭持有上限弹窗") then
                        log("error", "关闭持有上限弹窗失败，停止")
                    end
                else
                    log("error", "持有上限弹窗缺少同帧证据，无法关闭，停止")
                end
                Svc.sleep(800)
                res.stopped_full = true
                return "full"
            end
            if screen.handle_network_error({ ok_roi = R.network_ok_center, wait_ms = 2000 }) then
                log("warn", "网络错误，点击重连确认")
            else
                local confirm_hit = find_confirm_dialog()
                if confirm_hit then
                    if not tap_hit(confirm_hit) then
                        log("error", "点击领取确认按钮失败，停止")
                        return "none"
                    end
                    Svc.sleep(1200)
                    res.claimed_rounds = res.claimed_rounds + 1
                    -- 领取大量种火可能触发「所持数量已达上限」：已按上限领取一部分，按 MaaFgo 语义算部分成功。
                    for _ = 1, 4 do
                        if not refresh() then break end
                        local full2, full_tok2 = holding_full()
                        if full2 then
                            log("warn", "所持数量已达上限：已领取一部分，关闭提示并停止继续领")
                            if full_tok2 then
                                if not tap_roi_tok(full_tok2, R.gift_full_close_center, "关闭持有上限弹窗") then
                                    log("error", "关闭持有上限弹窗失败")
                                end
                            else
                                log("error", "持有上限弹窗缺少同帧证据，无法关闭")
                            end
                            Svc.sleep(700)
                            res.stopped_full = true
                            break
                        end
                        if not find_confirm_dialog() then break end
                        Svc.sleep(500)
                    end
                    return "claimed"
                end
                Svc.sleep(400)
            end
        end
        return "none"
    end

    local function scan_page(limit, dry)
        local rows = row_candidates()
        local picked = 0
        for _, row in ipairs(rows) do
            if picked >= limit then break end
            if not is_chosen(row) then
                local n = row_count(row)
                if n == nil then
                    log("warn", "第 " .. tostring(row.cy) .. " 行堆叠数识别失败，跳过")
                elseif n > opts.max_stack then
                    -- 超过堆叠上限，跳过
                else
                    local cb = row_check_box(row)
                    if cb.x < 0 or cb.y < 0 or cb.x + cb.w > 1280 or cb.y + cb.h > 720 then
                        log("debug", "第 " .. tostring(row.cy) .. " 行勾选框超出画面，跳过")
                    elseif dry then
                        picked = picked + 1
                        log("info", "[dry_run] 可领取第 " .. tostring(row.cy) .. " 行（×" .. tostring(n) .. "）")
                    else
                        local tapped = false
                        local hit = match("giftbox/勾选框未选中", TH_CHECKBOX, cb)
                        if hit then
                            tapped = tap_hit(hit)
                        else
                            local rgb = avg_color_u8(cb)
                            if not rgb then
                                log("warn", "第 " .. tostring(row.cy) .. " 行勾选框颜色读取失败，跳过")
                            elseif not button_selected(rgb.r, rgb.g, rgb.b) then
                                -- 无未选中模板命中时，用同行狗粮图标作同帧证据再点勾选框中心。
                                local ev = match(STAR_ICON_NAMES[row.star], TH_ICON, R.df_icon_col)
                                if not ev then
                                    log("warn", "第 " .. tostring(row.cy) .. " 行勾选缺少同帧识别证据，跳过")
                                else
                                    tapped = tap_roi_tok(ev.tok, cb, "第 " .. tostring(row.cy) .. " 行勾选框")
                                end
                            end
                        end
                        if tapped then
                            picked = picked + 1
                            log("info", "勾选第 " .. tostring(row.cy) .. " 行（×" .. tostring(n) .. "）")
                            Svc.sleep(150)
                        end
                    end
                end
            end
        end
        return picked
    end

    local function run_stack()
        local batches = math.max(1, opts.max_batches)
        local scrolls = math.max(0, opts.scrolls_per_batch)
        local select_limit = math.max(1, math.min(99, opts.max_select))
        for batch = 1, batches do
            if Svc.cancelled() ~= 0 then return false end
            local picked_total = 0
            local still = 0
            for page = 0, scrolls do
                if Svc.cancelled() ~= 0 then return false end
                if not refresh() then return false end
                local full, full_tok = holding_full()
                if full then
                    if full_tok then
                        if not tap_roi_tok(full_tok, R.gift_full_close_center, "关闭持有上限弹窗") then
                            log("error", "关闭持有上限弹窗失败")
                        end
                    else
                        log("error", "持有上限弹窗缺少同帧证据，无法关闭")
                    end
                    res.stopped_full = true
                    return true
                end
                if ocr_has(R.empty_text_roi, "没有符合") then
                    log("info", "筛选后没有符合条件的礼物，整理完成")
                    return true
                end
                picked_total = picked_total + scan_page(select_limit - picked_total, opts.dry_run)
                if picked_total >= select_limit or page == scrolls then break end
                local before = host.snapshot(R.list_region)
                if not before then
                    log("error", "礼物盒列表滚动前快照失败")
                    return false
                end
                list_nav.swipe_points(
                    list_nav.point_in_rect(R.list_region, 0.622, 0.711),
                    list_nav.point_in_rect(R.list_region, 0.622, 0.061),
                    400
                )
                Svc.sleep(900)
                if not refresh() then return false end
                if list_nav.is_region_still(before, R.list_region, 0.01) then
                    still = still + 1
                    if still >= 2 then break end
                else
                    still = 0
                end
            end
            if opts.dry_run then
                log("info", "[dry_run] 本批可领取 " .. tostring(picked_total) .. " 堆（未勾选/未领取）")
                return true
            end
            if picked_total == 0 then
                log("info", "第 " .. tostring(batch) .. " 批未找到堆叠 <= " .. tostring(opts.max_stack) .. " 的狗粮，整理完成")
                return true
            end
            log("info", "第 " .. tostring(batch) .. " 批勾选 " .. tostring(picked_total) .. " 堆，领取选中项目")
            local mark = match("giftbox/礼物盒界面标志", TH_BUTTON, R.giftbox_mark)
            if not mark then
                log("error", "礼物盒界面标志丢失，无法确认领取按钮（fail-closed）")
                return false
            end
            if not tap_roi_tok(mark.tok, R.selected_receive_center, "领取选中项目") then return false end
            Svc.sleep(1000)
            local claim = handle_claim()
            if claim == "full" then return true end
            if claim == "claimed" then
                res.claimed_stacks = res.claimed_stacks + picked_total
            else
                log("error", "点击领取后未见确认弹窗，停止以免重复点击")
                return false
            end
        end
        log("warn", "达到最大批次数 " .. tostring(batches) .. "，停止整理")
        return true
    end

    local function run_all()
        if opts.dry_run then
            if not refresh() then return false end
            local full = holding_full()
            if full then
                log("warn", "[dry_run] 礼物盒已满提示可见")
                return true
            end
            if match("giftbox/全部领取按钮可领取", TH_BUTTON, R.all_receive_btn) then
                log("info", "[dry_run] 全部领取按钮可领取（未点击）")
            elseif match("giftbox/全部领取按钮已领完", TH_BUTTON, R.all_receive_btn) then
                log("info", "[dry_run] 全部领取按钮已领完")
            else
                log("warn", "[dry_run] 未识别到全部领取按钮状态")
            end
            return true
        end
        local streak = 0
        for _ = 1, 200 do
            if Svc.cancelled() ~= 0 then return false end
            if not refresh() then return false end
            local full, full_tok = holding_full()
            if full then
                if full_tok then
                    if not tap_roi_tok(full_tok, R.gift_full_close_center, "关闭持有上限弹窗") then
                        log("error", "关闭持有上限弹窗失败")
                    end
                else
                    log("error", "持有上限弹窗缺少同帧证据，无法关闭")
                end
                res.stopped_full = true
                return true
            end
            local all_hit = match("giftbox/全部领取按钮可领取", TH_BUTTON, R.all_receive_btn)
            if all_hit then
                if not tap_hit(all_hit) then return false end
                Svc.sleep(2000)
                local claim = handle_claim()
                if claim == "full" then return true end
                if claim == "claimed" then
                    res.claimed_stacks = res.claimed_stacks + 1
                    streak = 0
                else
                    if match("giftbox/全部领取按钮已领完", TH_BUTTON, R.all_receive_btn) then
                        log("info", "「全部领取」已不可用，筛选范围内狗粮领完")
                        return true
                    end
                    streak = streak + 1
                    log("warn", "点击全部领取后未见弹窗（" .. tostring(streak) .. "/2）")
                    if streak >= 2 then return false end
                end
            else
                if match("giftbox/全部领取按钮已领完", TH_BUTTON, R.all_receive_btn) then
                    log("info", "「全部领取」已领完，整理完成")
                    return true
                end
                streak = streak + 1
                if streak >= 2 then return false end
            end
            Svc.sleep(500)
        end
        log("warn", "全部领取达到最大轮次，停止")
        return true
    end

    log("info", "开始整理礼物盒：模式=" .. (opts.all and "all" or "stack")
        .. " 堆叠上限=" .. tostring(opts.max_stack)
        .. " 每轮最多勾选=" .. tostring(opts.max_select))
    if not navigate_giftbox() then return res end
    -- 礼物盒列表同样有左下角图标大小切换：尽量切密排（状态无法确认时仅告警，同 Zig 语义）。
    if not list_scale.ensure_dense_list() then
        log("warn", "礼物盒列表未能确认密排（图标缩放按钮未识别），按当前布局继续（待真机校准）")
    end
    if not apply_filter() then return res end
    local completed
    if opts.all then
        completed = run_all()
    else
        completed = run_stack()
    end
    if not completed then
        log("warn", "整理礼物盒未正常完成，已领取 " .. tostring(res.claimed_stacks)
            .. " 堆（" .. tostring(res.claimed_rounds) .. " 轮）")
        res.ok = false
        return res
    end
    if res.stopped_full then
        log("warn", "整理礼物盒中止：所持数量已达上限，已领取 " .. tostring(res.claimed_stacks)
            .. " 堆（" .. tostring(res.claimed_rounds) .. " 轮）")
    else
        log("info", "整理礼物盒完成：领取 " .. tostring(res.claimed_stacks)
            .. " 堆（" .. tostring(res.claimed_rounds) .. " 轮领取）")
    end
    res.ok = true
    return res
end

return M
