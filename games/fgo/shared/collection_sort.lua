-- 灵基一览「排序」切换（平移 flows/_shared/collection_sort.ts）：
-- 右上角排序按钮文字模板识别当前排序并打开弹窗；弹窗内未选中蓝底按钮模板点选目标排序
-- （选中后蓝底模板消失），决定/取消按钮与标题模板确认弹窗开闭。全部静态 UI 走模板。

local host = require("shared.host")

local M = {}

M.SORT_MODES = { "level", "bond", "np" }

M.SORT_LABELS = {
    level = "等级顺序",
    bond = "牵绊等级顺序",
    np = "宝具等级顺序",
}

local R = {
    sort_btn = { x = 1030, y = 95, w = 210, h = 80 },
    dialog_title = { x = 480, y = 40, w = 320, h = 100 },
    dialog_options = { x = 230, y = 145, w = 620, h = 80 },
    dialog_decide = { x = 715, y = 600, w = 290, h = 90 },
    dialog_cancel = { x = 290, y = 600, w = 280, h = 90 },
}

local TH = {
    sort_btn = 0.03,
    dialog_title = 0.05,
    opt_blue = 0.03,
    decide = 0.03,
    cancel = 0.03,
}

local BTN_TPL = {
    level = "inventory/sort_btn_level",
    bond = "inventory/sort_btn_bond",
    np = "inventory/sort_btn_np",
}

local OPT_TPL = {
    level = "inventory/sort_opt_level",
    bond = "inventory/sort_opt_bond",
    np = "inventory/sort_opt_np",
}

M.ROI = R
M.TH = TH
M.BTN_TPL = BTN_TPL
M.OPT_TPL = OPT_TPL

local function refresh_ok()
    local ok = host.refresh()
    return ok == true
end

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "collection_sort: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil, err
    end
    if hit and hit.found then return hit, nil end
    return nil, nil
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then return false end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "collection_sort: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

local function find_sort_mode_hit()
    local best = nil
    for _, mode in ipairs(M.SORT_MODES) do
        local hit, err = match_hit(BTN_TPL[mode], TH.sort_btn, R.sort_btn)
        if err then return nil end
        if hit and (best == nil or hit.score < best.hit.score) then
            best = { mode = mode, hit = hit }
        end
    end
    return best
end

function M.detect_sort_mode()
    local best = find_sort_mode_hit()
    if best == nil then return nil end
    return best.mode
end

function M.sort_dialog_open()
    return match_hit("inventory/sort_dialog_title", TH.dialog_title, R.dialog_title) ~= nil
end

function M.open_sort_dialog()
    if M.sort_dialog_open() then return true end
    for _ = 1, 4 do
        if not refresh_ok() then return false end
        if M.sort_dialog_open() then return true end
        local cur = find_sort_mode_hit()
        if cur == nil then
            Svc.sleep(300)
        else
            if not tap_hit(cur.hit) then return false end
            for _ = 1, 8 do
                Svc.sleep(200)
                if not refresh_ok() then return false end
                if M.sort_dialog_open() then return true end
            end
        end
    end
    return false
end

--- 弹窗内点选目标排序（蓝底未选中态模板命中 → 点击 → 等待蓝底模板消失）。
--- 目标已选中（白底，蓝底模板不在）时要求至少能看到一个其他排序的蓝底模板，避免弹窗异常时误判。
function M.select_sort_option(mode)
    if not refresh_ok() then return false end
    if not M.sort_dialog_open() then return false end
    local tpl = OPT_TPL[mode]
    if tpl == nil then
        host.log("error", "[排序] 未知排序模式: " .. tostring(mode))
        return false
    end
    local hit = match_hit(tpl, TH.opt_blue, R.dialog_options)
    if hit then
        if not tap_hit(hit) then return false end
        for _ = 1, 8 do
            Svc.sleep(160)
            if not refresh_ok() then return false end
            local again, aerr = match_hit(tpl, TH.opt_blue, R.dialog_options)
            if aerr then return false end
            if again == nil then return true end
        end
        host.log("error", "[排序] 点击后仍为蓝底未选中态: " .. (M.SORT_LABELS[mode] or tostring(mode)))
        return false
    end
    for _, other in ipairs(M.SORT_MODES) do
        if other ~= mode then
            local other_hit, oerr = match_hit(OPT_TPL[other], TH.opt_blue, R.dialog_options)
            if oerr then return false end
            if other_hit ~= nil then return true end
        end
    end
    host.log("error", "[排序] 弹窗内未找到排序选项模板: " .. tpl)
    return false
end

function M.confirm_sort_dialog()
    if not refresh_ok() then return false end
    local hit = match_hit("inventory/sort_decide", TH.decide, R.dialog_decide)
    if not hit then
        host.log("error", "[排序] 未找到「决定」按钮")
        return false
    end
    if not tap_hit(hit) then return false end
    for _ = 1, 12 do
        Svc.sleep(200)
        if not refresh_ok() then return false end
        if not M.sort_dialog_open() then return true end
    end
    host.log("error", "[排序] 点击决定后弹窗未关闭")
    return false
end

function M.cancel_sort_dialog()
    if not refresh_ok() then return false end
    local hit = match_hit("inventory/sort_cancel", TH.cancel, R.dialog_cancel)
    if not hit then return false end
    if not tap_hit(hit) then return false end
    for _ = 1, 10 do
        Svc.sleep(180)
        if not refresh_ok() then return false end
        if not M.sort_dialog_open() then return true end
    end
    return false
end

function M.switch_sort_mode(target)
    if not refresh_ok() then return { ok = false, reason = "截图失败" } end
    local cur = M.detect_sort_mode()
    if cur == nil then
        return { ok = false, reason = "未识别到当前排序按钮（等级/牵绊等级/宝具等级顺序模板均未命中）" }
    end
    if cur == target then return { ok = true, reason = "" } end
    if not M.open_sort_dialog() then return { ok = false, reason = "排序弹窗未打开" } end
    if not M.select_sort_option(target) then
        M.cancel_sort_dialog()
        return { ok = false, reason = "选中「" .. (M.SORT_LABELS[target] or tostring(target)) .. "」失败" }
    end
    if not M.confirm_sort_dialog() then
        M.cancel_sort_dialog()
        return { ok = false, reason = "排序弹窗决定关闭失败" }
    end
    for _ = 1, 12 do
        if not refresh_ok() then return { ok = false, reason = "决定后截图失败" } end
        if M.detect_sort_mode() == target then
            host.log("info", "[排序] 已切换到 " .. (M.SORT_LABELS[target] or tostring(target)))
            return { ok = true, reason = "" }
        end
        Svc.sleep(180)
    end
    return { ok = false, reason = "决定后排序按钮未切换为「" .. (M.SORT_LABELS[target] or tostring(target)) .. "」" }
end

return M
