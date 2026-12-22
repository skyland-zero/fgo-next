-- 编队确认页「道具自动使用设定」茶壶开关（Lua 版，平移 flows/_shared/teapot.ts）。
-- 默认 teapot=skip 完全不触碰现有路径；启用 use/avoid 时静态 UI 一律走 mask 模板，缺模板 fail-closed。
-- 使用方 meta.lua templates 需包含 "teapot/"。

local host = require("shared.host")
local opts_mod = require("shared.opts")

local M = {}

M.MODES = { "skip", "use", "avoid" }

function M.parse_mode(v)
    return opts_mod.as_enum(v, M.MODES, "skip")
end

M.TMPL = {
    bar_on = "teapot/bar_toggle_on",
    bar_off = "teapot/bar_toggle_off",
    empty_bar = "teapot/empty_auto_items",
    popup_title = "teapot/popup_title",
    switch_on = "teapot/switch_on",
    switch_off = "teapot/switch_off",
    popup_close = "teapot/popup_close",
}

M.ROI = {
    auto_items = { x = 750, y = 640, w = 185, h = 77 },
    popup = { x = 250, y = 100, w = 780, h = 520 },
}

M.TH = { ui = 0.08 }

local confirmed_target = nil

function M.reset_session()
    confirmed_target = nil
end

local function try_match(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then return { ok = false, hit = nil, err = err } end
    if not hit or not hit.found then return { ok = true, hit = nil } end
    return { ok = true, hit = hit }
end

function M.probe_templates()
    local checks = {
        { name = M.TMPL.bar_on, roi = M.ROI.auto_items },
        { name = M.TMPL.bar_off, roi = M.ROI.auto_items },
        { name = M.TMPL.empty_bar, roi = M.ROI.auto_items },
        { name = M.TMPL.popup_title, roi = M.ROI.popup },
        { name = M.TMPL.switch_on, roi = M.ROI.popup },
        { name = M.TMPL.switch_off, roi = M.ROI.popup },
        { name = M.TMPL.popup_close, roi = M.ROI.popup },
    }
    for _, c in ipairs(checks) do
        local p = try_match(c.name, M.TH.ui, c.roi)
        if not p.ok then return "templates_pending: " .. c.name end
    end
    return nil
end

function M.probe_teapot_templates()
    local ok, err = host.refresh()
    if not ok then return "refresh_failed: " .. tostring(err) end
    return M.probe_templates()
end

local function close_popup()
    local p = try_match(M.TMPL.popup_close, M.TH.ui, M.ROI.popup)
    if not p.ok or not p.hit then return false end
    Act.tap_detected(p.hit.tok)
    Svc.sleep(350)
    return true
end

--- ensure_teapot_for_battle(mode) -> { ok, outcome, reason? }
function M.ensure_teapot_for_battle(mode)
    if mode == "skip" then return { ok = true, outcome = "skipped" } end
    if confirmed_target == mode then return { ok = true, outcome = "already" } end

    local rok, rerr = host.refresh()
    if not rok then
        return { ok = false, outcome = "failed", reason = "refresh_failed: " .. tostring(rerr) }
    end
    local missing = M.probe_templates()
    if missing then
        return { ok = false, outcome = "failed", reason = missing }
    end

    local bar_on = try_match(M.TMPL.bar_on, M.TH.ui, M.ROI.auto_items).hit
    local bar_off = try_match(M.TMPL.bar_off, M.TH.ui, M.ROI.auto_items).hit
    if not bar_on and not bar_off then
        if try_match(M.TMPL.empty_bar, M.TH.ui, M.ROI.auto_items).hit then
            host.log("info", "teapot: 当前关卡无自动道具栏，跳过茶壶设置")
            return { ok = true, outcome = "empty_bar" }
        end
        return { ok = false, outcome = "failed", reason = "unknown_auto_item_bar" }
    end
    if bar_on and bar_off then
        return { ok = false, outcome = "failed", reason = "conflict_bar_on_off" }
    end

    local want_on = mode == "use"
    local first_on = bar_on ~= nil
    if first_on == want_on then
        confirmed_target = mode
        return { ok = true, outcome = "already" }
    end

    local bar_hit = first_on and bar_on or bar_off
    if not bar_hit then
        return { ok = false, outcome = "failed", reason = "bar_hit_missing" }
    end
    Act.tap_detected(bar_hit.tok)
    Svc.sleep(450)
    host.refresh()

    local popup_title = try_match(M.TMPL.popup_title, M.TH.ui, M.ROI.popup).hit
    if popup_title then
        local sw_on = try_match(M.TMPL.switch_on, M.TH.ui, M.ROI.popup)
        local sw_off = try_match(M.TMPL.switch_off, M.TH.ui, M.ROI.popup)
        if not sw_on.ok or not sw_off.ok then
            close_popup()
            return { ok = false, outcome = "failed", reason = "templates_pending: teapot/switch_*" }
        end
        if sw_on.hit and sw_off.hit then
            close_popup()
            return { ok = false, outcome = "failed", reason = "conflict_switch_on_off" }
        end
        if not sw_on.hit and not sw_off.hit then
            close_popup()
            return { ok = false, outcome = "failed", reason = "teapot_switch_missing" }
        end
        local sw_is_on = sw_on.hit ~= nil
        if sw_is_on ~= want_on then
            local sw_hit = sw_is_on and sw_on.hit or sw_off.hit
            if not sw_hit then
                close_popup()
                return { ok = false, outcome = "failed", reason = "switch_hit_missing" }
            end
            Act.tap_detected(sw_hit.tok)
            Svc.sleep(450)
            host.refresh()
            local re_on = try_match(M.TMPL.switch_on, M.TH.ui, M.ROI.popup).hit
            local re_off = try_match(M.TMPL.switch_off, M.TH.ui, M.ROI.popup).hit
            if ((re_on ~= nil) == (re_off ~= nil)) or ((re_on ~= nil) ~= want_on) then
                close_popup()
                return { ok = false, outcome = "failed", reason = "switch_verify_failed" }
            end
        end
        if not close_popup() then
            return { ok = false, outcome = "failed", reason = "popup_close_missing" }
        end
        Svc.sleep(350)
        host.refresh()
    end

    local verify_on = try_match(M.TMPL.bar_on, M.TH.ui, M.ROI.auto_items).hit
    local verify_off = try_match(M.TMPL.bar_off, M.TH.ui, M.ROI.auto_items).hit
    if (verify_on ~= nil) == (verify_off ~= nil) then
        return { ok = false, outcome = "failed", reason = "bar_verify_conflict" }
    end
    local final_on = verify_on ~= nil
    if final_on ~= want_on then
        return { ok = false, outcome = "failed", reason = "bar_verify_failed" }
    end
    confirmed_target = mode
    return { ok = true, outcome = "changed" }
end

return M
