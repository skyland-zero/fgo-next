-- 灵基保管室取对应职阶种火（平移 flows/_shared/archive_embers.ts）。
-- 入口：主界面 → 菜单 → 编队 → 灵基保管室；切成「灵基保管室 → 所持栏位」方向，
-- 先重置筛选，再只筛「经验值 + 目标职阶 + 配置星级」，逐张勾选可见种火并「决定」取出。
-- 安全约束：筛选未确认/选中计数为 0/未识别到经验值标签时绝不点击决定；绝不贩卖、不改动从者/礼装。

local host = require("shared.host")
local json = require("shared.json")
local archive_nav = require("shared.archive_nav")

local M = {}

local R = {
    dialog_confirm = { x = 650, y = 520, w = 500, h = 170 },
    giftbox_full = { x = 300, y = 180, w = 680, h = 360 },
    main_menu = { x = 1104, y = 613, w = 163, h = 63 },
    formation_entry = { x = 185, y = 521, w = 235, h = 178 },
    entry = { x = 600, y = 300, w = 680, h = 400 },
    dir_top = { x = 1050, y = 175, w = 200, h = 120 },
    filter_btn = { x = 800, y = 80, w = 300, h = 110 },
    filter_reset = { x = 100, y = 590, w = 320, h = 90 },
    empty_text = { x = 100, y = 380, w = 900, h = 140 },
    list_labels = { x = 50, y = 160, w = 1000, h = 560 },
    selected_count = { x = 370, y = 105, w = 280, h = 45 },
    panel_region = { x = 200, y = 150, w = 900, h = 470 },
    filter_panel = { x = 150, y = 130, w = 980, h = 480 },
    star_row = { x = 180, y = 130, w = 940, h = 200 },
    filter_decide = { x = 900, y = 580, w = 350, h = 120 },
    main_decide = { x = 1010, y = 615, w = 250, h = 95 },
}

local TH = {
    title = 0.08,
    dir_active = 0.03,
    entry = 0.10,
    menu = 0.05,
    button = 0.14,
    reset = 0.25,
    decide = 0.02,
    star = 0.02,
    kind = 0.015,
    empty = 0.15,
    exp_label = 0.12,
}

local CLASS_TEMPLATE = {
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

M.ROI = R
M.TH = TH
M.CLASS_TEMPLATE = CLASS_TEMPLATE

local function pick(o, snake, camel)
    local v = o[snake]
    if v == nil or v == json.null then v = o[camel] end
    if v == json.null then v = nil end
    return v
end

local function trunc(n)
    if n >= 0 then return math.floor(n) end
    return math.ceil(n)
end

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "archive_embers: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil, err
    end
    if hit and hit.found then return hit, nil end
    return nil, nil
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then return false end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "archive_embers: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

local function run_archive_embers(opts_in)
    if type(opts_in) ~= "table" or opts_in == json.null then opts_in = {} end
    local kind = opts_in.kind == "fou" and "fou" or "exp"
    local sc_raw = pick(opts_in, "servant_class", "servantClass")
    local servant_class = ""
    if type(sc_raw) == "string" then servant_class = sc_raw:lower() end
    local star1 = (kind == "fou") and (pick(opts_in, "star1", "star1") ~= false) or false
    local star2 = (kind == "fou") and (pick(opts_in, "star2", "star2") ~= false) or false
    local star3 = pick(opts_in, "star3", "star3") ~= false
    -- 安全硬锁：芙芙模式严禁勾选 4★/5★。
    local star4 = (kind == "fou") and false or (pick(opts_in, "star4", "star4") ~= false)
    local star5 = (kind == "fou") and false or (pick(opts_in, "star5", "star5") ~= false)
    local max_raw = pick(opts_in, "max_select", "maxSelect")
    if max_raw == nil then max_raw = 15 end
    if type(max_raw) == "string" then max_raw = tonumber(max_raw) end
    if type(max_raw) ~= "number" or max_raw ~= max_raw
        or max_raw == math.huge or max_raw == -math.huge then
        max_raw = 15
    end
    local max_select = math.max(1, math.min(15, trunc(max_raw)))
    local label_raw = opts_in.label
    local label = label_raw
    if type(label) ~= "string" or label == "" then
        label = (kind == "fou") and "保管室(芙芙)" or "保管室"
    end
    local opts = {
        kind = kind,
        servant_class = servant_class,
        star1 = star1,
        star2 = star2,
        star3 = star3,
        star4 = star4,
        star5 = star5,
        max_select = max_select,
        label = label,
    }
    local tag = "[" .. opts.label .. "] "
    local function log(level, msg)
        host.log(level, tag .. msg)
    end
    local result = { ok = false, moved = 0, empty = false, reason = "" }

    if opts.kind == "fou" then
        if not opts.star1 and not opts.star2 and not opts.star3 then
            result.reason = "未选择任何芙芙星级（1/2/3）"
            log("error", result.reason)
            return result
        end
        -- 保管室芙芙列表卡片几何与勾选确认尚未实机标定，暂 fail-closed 不盲点。
        result.reason = "灵基保管室 1~3★ 芙芙取出尚未实机标定（已跳过，避免误选）"
        log("warn", result.reason)
        return result
    end
    if not opts.star3 and not opts.star4 and not opts.star5 then
        result.reason = "未选择任何星级"
        log("error", result.reason)
        return result
    end
    local class_tpl = CLASS_TEMPLATE[opts.servant_class]
    if not class_tpl then
        result.reason = "未知职阶: " .. (opts.servant_class ~= "" and opts.servant_class or "(空)")
        log("error", result.reason)
        return result
    end

    local function refresh()
        local okr = host.refresh()
        if not okr then
            log("warn", "截图失败")
            return false
        end
        return true
    end

    local nav = archive_nav.open_archive({ direction = "toHeld", label = opts.label })
    if not nav.ok then
        result.reason = nav.reason
        log("error", result.reason)
        return result
    end
    log("info", "已切到「灵基保管室 → 所持栏位」方向")

    -- ---- 打开筛选 ----
    local panel_open = false
    for _ = 1, 3 do
        if panel_open then break end
        local fb = match_hit("enhance/filter_btn_active", 0.01, R.filter_btn)
        if not fb then fb = match_hit("enhance/filter_btn", TH.button, R.filter_btn) end
        if not fb then
            Svc.sleep(300)
            if not refresh() then return result end
        else
            if not tap_hit(fb) then return result end
            Svc.sleep(1000)
            if not refresh() then return result end
            panel_open = match_hit("archive/decide_btn", TH.decide, R.filter_decide) ~= nil
        end
    end
    if not panel_open then
        result.reason = "保管室筛选面板未打开"
        log("error", result.reason)
        return result
    end

    -- ---- 先重置筛选（回到初始设定），再按经验值 + 目标职阶 + 星级应用筛选 ----
    local reset_done = false
    for _ = 1, 4 do
        local rh = match_hit("giftbox/初始设定按钮", TH.reset, R.filter_reset)
        if not rh then
            if reset_done then break end
            Svc.sleep(350)
            if not refresh() then return result end
        else
            if not tap_hit(rh) then return result end
            Svc.sleep(500)
            if not refresh() then return result end
            reset_done = true
            log("info", "筛选已重置（回到初始设定）")
            break
        end
    end
    if not reset_done then
        result.reason = "筛选面板未找到「回到初始设定」按钮"
        log("error", result.reason)
        return result
    end

    -- 回到筛选面板顶部（稀有度 / 职阶）
    local prev = host.snapshot(R.panel_region)
    if prev == nil then
        log("warn", "筛选面板滚动前快照失败")
        return result
    end
    for _ = 1, 8 do
        local sw_ok = host.swipe(700 / 1280, 180 / 720, 700 / 1280, 520 / 720, 500)
        if not sw_ok then return result end
        Svc.sleep(450)
        if not refresh() then return result end
        local now = host.snapshot(R.panel_region)
        if now == nil then return result end
        local ratio = host.diff_ratio(prev, R.panel_region)
        if ratio ~= nil and ratio < 0.01 then break end
        prev = now
    end

    -- 选星级（重置后均为蓝底未选中，点一次变为选中）
    local stars = {
        { opts.star5, "archive/star5" },
        { opts.star4, "archive/star4" },
        { opts.star3, "archive/star3" },
    }
    for _, spec in ipairs(stars) do
        local want = spec[1]
        local tpl = spec[2]
        if want then
            local hit = match_hit(tpl, TH.star, R.star_row)
            if not hit then
                -- 极少数布局下顶部少露一行：小幅上滑再找一次
                host.swipe(700 / 1280, 480 / 720, 700 / 1280, 380 / 720, 300)
                Svc.sleep(300)
                if not refresh() then return result end
                hit = match_hit(tpl, TH.star, R.star_row)
            end
            if not hit then
                result.reason = "筛选面板未找到星级按钮 " .. tpl
                log("error", result.reason)
                return result
            end
            if not tap_hit(hit) then return result end
            Svc.sleep(220)
            if not refresh() then return result end
            local still, serr = match_hit(tpl, TH.star, R.star_row)
            if serr or still ~= nil then
                result.reason = "星级按钮点击后仍为未选中态 " .. tpl
                log("error", result.reason)
                return result
            end
        end
    end

    -- 选目标职阶
    local class_hit = nil
    for _ = 1, 5 do
        if class_hit then break end
        if not refresh() then return result end
        class_hit = match_hit(class_tpl, TH.kind, R.filter_panel)
        if not class_hit then
            host.swipe(700 / 1280, 480 / 720, 700 / 1280, 360 / 720, 300)
            Svc.sleep(300)
        end
    end
    if not class_hit then
        result.reason = "筛选面板未找到职阶按钮 " .. opts.servant_class
        log("error", result.reason)
        return result
    end
    if not tap_hit(class_hit) then return result end
    Svc.sleep(220)
    if not refresh() then return result end
    local class_still, class_err = match_hit(class_tpl, TH.kind, R.filter_panel)
    if class_err or class_still ~= nil then
        result.reason = "职阶按钮点击后仍为未选中态 " .. opts.servant_class
        log("error", result.reason)
        return result
    end

    -- 向下找「经验值」种类按钮
    local exp_hit = nil
    for _ = 1, 18 do
        if exp_hit then break end
        if not refresh() then return result end
        exp_hit = match_hit("archive/exp_btn", TH.kind, R.filter_panel)
        if not exp_hit then
            host.swipe(700 / 1280, 480 / 720, 700 / 1280, 240 / 720, 300)
            Svc.sleep(280)
        end
    end
    if not exp_hit then
        result.reason = "筛选面板未找到「经验值」种类按钮"
        log("error", result.reason)
        return result
    end
    if not tap_hit(exp_hit) then return result end
    Svc.sleep(250)
    if not refresh() then return result end
    local exp_still, exp_err = match_hit("archive/exp_btn", TH.kind, R.filter_panel)
    if exp_err or exp_still ~= nil then
        result.reason = "「经验值」种类按钮点击后仍为未选中态"
        log("error", result.reason)
        return result
    end

    local decide_hit = nil
    if refresh() then
        decide_hit = match_hit("archive/decide_btn", TH.decide, R.filter_decide)
    end
    if not decide_hit then
        result.reason = "筛选面板未找到「决定」按钮"
        log("error", result.reason)
        return result
    end
    if not tap_hit(decide_hit) then return result end
    Svc.sleep(1000)
    if not refresh() then return result end
    local decide_still, decide_err = match_hit("archive/decide_btn", TH.decide, R.filter_decide)
    if decide_err or decide_still ~= nil then
        result.reason = "筛选面板关闭失败"
        log("error", result.reason)
        return result
    end
    log("info", "已应用筛选：经验值 + " .. opts.servant_class .. " + 星级["
        .. (opts.star5 and "5" or "") .. (opts.star4 and "4" or "") .. (opts.star3 and "3" or "") .. "]")

    local empty_hit, empty_err = match_hit("archive/empty_text", TH.empty, R.empty_text)
    if empty_err then
        log("error", "archive_embers: 空列表提示检测失败: " .. tostring(empty_err))
        return result
    end
    if empty_hit then
        result.ok = true
        result.empty = true
        result.reason = "保管室没有符合条件的种火"
        log("info", result.reason)
        return result
    end

    -- ---- 勾选可见的经验值种火 ----
    local labels, lerr = host.match_all("archive/exp_label", TH.exp_label, R.list_labels, opts.max_select)
    if lerr then
        log("warn", "经验值种火标签识别失败: " .. tostring(lerr))
    end
    if not labels then labels = {} end
    if #labels == 0 then
        result.reason = "筛选结果中未识别到经验值种火标签"
        log("warn", result.reason)
        return result
    end
    local tapped = 0
    local limit = math.min(#labels, opts.max_select)
    for i = 1, limit do
        local lb = labels[i]
        if Svc.cancelled() ~= 0 then return result end
        -- 标签命中中心到整卡中心偏移（1280×720）：卡片中心在「经验」标签上方约 82px。
        local cx = lb.x
        local cy = lb.y - 82
        if not (cy < 180 or cy > 620) then
            if lb.tok == nil then
                log("warn", "经验值种火标签缺少同帧证据 token，拒绝盲点")
                return result
            end
            local ok, terr = host.tap_roi(lb.tok, { x = cx, y = cy, w = 1, h = 1 })
            if not ok then
                log("warn", "经验值种火勾选点击失败: " .. tostring(terr))
                return result
            end
            Svc.sleep(160)
            tapped = tapped + 1
        end
    end
    if tapped == 0 then
        result.reason = "没有可勾选的经验值种火"
        log("warn", result.reason)
        return result
    end
    if not refresh() then return result end
    local selected = -1
    local txt, oerr = host.ocr_text(R.selected_count)
    if oerr or txt == nil then
        log("warn", "已选中计数 OCR 失败")
    else
        txt = tostring(txt)
        local compact = txt:gsub("%s", ""):gsub("\227\128\128", "")
        local m1 = compact:match("(%d+)/(%d+)")
        if m1 then selected = tonumber(m1) end
        log("info", "已勾选计数 OCR=[" .. txt .. "] selected=" .. tostring(selected)
            .. " tapped=" .. tostring(tapped))
    end
    if selected <= 0 then
        result.reason = "勾选后已选中计数未确认（OCR=" .. tostring(selected) .. "），拒绝点决定"
        log("error", result.reason)
        return result
    end

    local main_decide, mderr = match_hit("archive/main_decide_active", TH.decide, R.main_decide)
    if mderr or not main_decide then
        result.reason = "保管室主界面未找到已激活的「决定」按钮"
        log("error", result.reason)
        return result
    end
    if not tap_hit(main_decide) then return result end
    Svc.sleep(1200)
    if not refresh() then return result end

    -- 取出确认弹窗（若存在）：只点确认模板，不盲点。
    for _ = 1, 3 do
        local ok_hit = match_hit("enhance/confirm_btn", TH.button, R.dialog_confirm)
        if not ok_hit then
            ok_hit = match_hit("giftbox/领取确认按钮", TH.button, { x = 700, y = 518, w = 271, h = 79 })
        end
        if ok_hit then
            if not tap_hit(ok_hit) then return result end
            Svc.sleep(1200)
            if not refresh() then return result end
            break
        end
        local still, serr = match_hit("archive/main_decide_active", TH.decide, R.main_decide)
        if serr or still == nil then break end
        Svc.sleep(400)
    end
    if not refresh() then return result end

    -- 持有栏位已满提示
    local full_hit, ferr = match_hit("giftbox/礼物盒已满提示", TH.button, R.giftbox_full)
    if ferr then
        result.reason = "所持栏位上限提示检测失败: " .. tostring(ferr)
        log("error", result.reason)
        return result
    end
    if full_hit then
        result.reason = "所持栏位已达上限，无法继续取出"
        log("warn", result.reason)
        local ok, terr = host.tap_roi(full_hit.tok, { x = 640, y = 560, w = 1, h = 1 })
        if not ok then
            log("warn", "关闭所持栏位上限提示失败: " .. tostring(terr))
        end
        Svc.sleep(600)
        return result
    end

    result.ok = true
    result.moved = selected
    result.reason = "已取出 " .. tostring(selected) .. " 张"
    log("info", result.reason)
    return result
end

M.run_archive_embers = run_archive_embers

return M
