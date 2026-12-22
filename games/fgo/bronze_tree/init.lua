-- 种树存体力（Lua 版，对应原 flows/_shared/bronze_tree.ts）。
-- 安全红线：确认弹窗必须命中青铜果实专属标题；禁点未经验证的圣晶石/苹果回复按钮。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local screen = require("shared.screen")
local popup = require("shared.popup")

local TMPL = {
    ap_plus = "tree/ap_plus",
    sapling = "tree/sapling_btn",
    qty_plus = "tree/qty_plus",
    qty_max = "tree/qty_max",
    exchange_title = "tree/exchange_title",
    exchange_confirm = "tree/exchange_confirm",
    exchange_cancel = "tree/exchange_cancel",
    panel_close = "tree/panel_close",
}

local ROI = {
    ap_plus = { x = 120, y = 650, w = 80, h = 65 },
    sapling = { x = 780, y = 570, w = 210, h = 100 },
    qty_state = { x = 850, y = 615, w = 100, h = 42 },
    qty_panel = { x = 850, y = 220, w = 195, h = 115 },
    exchange_title = { x = 440, y = 60, w = 240, h = 70 },
    exchange_confirm = { x = 720, y = 560, w = 200, h = 90 },
    exchange_cancel = { x = 350, y = 560, w = 220, h = 90 },
    exchange_done_close = { x = 480, y = 510, w = 320, h = 90 },
    panel_close = { x = 520, y = 580, w = 240, h = 80 },
    ap_cost_row = { x = 280, y = 395, w = 720, h = 55 },
}

local TH = { ui = 0.06, confirm = 0.06 }

local M = {}

local function parse_options(cfg)
    local opts = {}
    if type(cfg) == "string" and #cfg > 0 then
        local v = json.decode(cfg)
        if type(v) == "table" then opts = v end
    elseif type(cfg) == "table" then
        opts = cfg
    end
    return opts
end

local function match(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "bronze_tree: match " .. name .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function tap(hit)
    local rc = Act.tap_detected(hit.tok)
    return rc == 0
end

local function close_panel_and_return_main(stage)
    for _ = 1, 3 do
        if Svc.cancelled() ~= 0 then break end
        local ok = host.refresh()
        if ok and screen.is_main_interface() then return true end
        local close_hit = match(TMPL.panel_close, TH.ui, ROI.panel_close)
        if not close_hit then break end
        tap(close_hit)
        Svc.sleep(800)
    end
    host.refresh()
    if screen.is_main_interface() then return true end
    if screen.return_to_main({ max_steps = 3 }) then return true end
    host.log("warn", "bronze_tree: " .. tostring(stage) .. "后未能关闭体力面板回到主界面")
    return false
end

local function parse_exchange_ap()
    local lines, err = host.ocr_lines(ROI.ap_cost_row)
    if not lines then return nil end
    local parts = {}
    for _, l in ipairs(lines) do parts[#parts + 1] = l.text end
    local text = table.concat(parts, " "):gsub("%s+", "")
    local need_s, have_s = text:match("(%d+)行动力/所持(%d+)")
    if not need_s then return nil end
    local need = tonumber(need_s)
    local have = tonumber(have_s)
    if not need or not have then return nil end
    return { need = need, have = have }
end

local function cancel_dialog_and_close(stage)
    local cancel_hit = match(TMPL.exchange_cancel, TH.ui, ROI.exchange_cancel)
    if cancel_hit then
        tap(cancel_hit)
        Svc.sleep(600)
        host.refresh()
    end
    close_panel_and_return_main(stage)
end

function M.run_task(dry_run)
    host.log("info", "bronze_tree: 开始种树存体力 (dry_run=" .. tostring(dry_run) .. ")")
    host.refresh()
    if not screen.is_main_interface() then
        popup.dismiss_safe_popups({ max_steps = 3, allow_confirm_yes = false })
        if not screen.return_to_main({ max_steps = 4 }) then
            host.log("error", "bronze_tree: 未能回到主界面（fail-closed）")
            return false, "not_on_main"
        end
    end

    local plus_hit = match(TMPL.ap_plus, TH.ui, ROI.ap_plus)
    if not plus_hit then
        host.log("error", "bronze_tree: 未识别到主界面体力「+」按钮（待阶段2实拍模板 tree/ap_plus）")
        return false, "missing_ap_plus_template"
    end
    tap(plus_hit)
    Svc.sleep(900)
    host.refresh()
    if screen.handle_network_error() then host.refresh() end

    local sapling_hit = match(TMPL.sapling, TH.ui, ROI.sapling)
    if not sapling_hit then
        host.log("error", "bronze_tree: 体力界面未识别到「兑换青铜树苗」按钮（fail-closed）")
        return false, "missing_sapling_template"
    end
    tap(sapling_hit)
    Svc.sleep(900)
    host.refresh()

    local title_hit = match(TMPL.exchange_title, TH.confirm, ROI.exchange_title)
    if not title_hit then
        host.log("info", "bronze_tree: 未打开「青铜果实」兑换弹窗（可能当前无可兑换青铜果实），安全关闭")
        close_panel_and_return_main("无可兑换青铜果实")
        return true, "none_available"
    end

    if dry_run then
        host.log("info", "bronze_tree: dry_run=true，已确认打开「青铜果实」兑换弹窗，安全取消")
        cancel_dialog_and_close("dry_run 取消兑换")
        return true, "exchanged"
    end

    local ap_info = parse_exchange_ap()
    if ap_info and ap_info.have < ap_info.need then
        host.log("info", "bronze_tree: 当前自然体力不足以兑换青铜果实 (" .. tostring(ap_info.have) .. "/" .. tostring(ap_info.need) .. ")，取消并跳过")
        cancel_dialog_and_close("体力不足无需兑换")
        return true, "none_available"
    end

    local max_btn = match(TMPL.qty_max, TH.ui, ROI.qty_panel)
    if max_btn then
        tap(max_btn)
        Svc.sleep(350)
    end
    for _ = 1, 10 do
        if Svc.cancelled() ~= 0 then break end
        host.refresh()
        local plus = match(TMPL.qty_plus, TH.ui, ROI.qty_panel)
        if not plus then break end
        local before = host.image_fingerprint(ROI.qty_panel)
        tap(plus)
        Svc.sleep(250)
        host.refresh()
        local after = host.image_fingerprint(ROI.qty_panel)
        if before ~= nil and before == after then break end
    end

    if not match(TMPL.exchange_title, TH.confirm, ROI.exchange_title) then
        host.log("error", "bronze_tree: 兑换前标题复核失败，fail-closed")
        return false, "exchange_title_unverified"
    end
    local confirm_hit = match(TMPL.exchange_confirm, TH.confirm, ROI.exchange_confirm)
    if not confirm_hit then
        host.log("error", "bronze_tree: 未识别到青铜果实「交换」按钮，fail-closed")
        return false, "missing_exchange_confirm"
    end
    tap(confirm_hit)
    Svc.sleep(1000)
    host.refresh()
    popup.dismiss_safe_popups({ max_steps = 4, allow_confirm_yes = false })
    close_panel_and_return_main("青铜果实兑换完成")
    host.log("info", "bronze_tree: 青铜果实兑换完成")
    return true, "exchanged"
end

function M.start(cfg)
    local opts = parse_options(cfg)
    STATE.dry_run = opts_mod.as_bool(opts.dry_run, false)
    STATE.ran = false
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.ran then
        if STATE.ok then return result.DONE end
        return result.FAILED
    end
    STATE.ran = true
    local ok, outcome = M.run_task(STATE.dry_run)
    STATE.ok = ok and outcome ~= "failed"
    if not STATE.ok then
        host.log("error", "种树失败: " .. tostring(outcome))
        return result.FAILED
    end
    host.log("info", "种树完成: " .. tostring(outcome))
    screen.return_to_main({ max_steps = 3 })
    return result.DONE
end

return M
