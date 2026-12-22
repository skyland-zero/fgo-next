-- 种树存体力（task-local，平移 flows/_shared/bronze_tree.ts；供 daily_routine 调度器调用）。
-- 安全红线：确认弹窗必须命中青铜果实专属标题；禁点未经验证的圣晶石/苹果回复按钮。

local host = require("shared.host")
local screen = require("shared.screen")
local popup = require("shared.popup")

local TREE_TMPL = {
    ap_plus = "tree/ap_plus",
    sapling_icon = "tree/sapling_btn",
    qty_plus = "tree/qty_plus",
    qty_max = "tree/qty_max",
    exchange_title = "tree/exchange_title",
    exchange_confirm = "tree/exchange_confirm",
    exchange_cancel = "tree/exchange_cancel",
    panel_close = "tree/panel_close",
}

local TREE_ROI = {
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

local TREE_TH = { ui = 0.06, confirm = 0.06 }

local M = {}

local function match(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "bronze_tree: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then
        host.log("warn", "bronze_tree: 点击缺少识别证据 token")
        return false
    end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "bronze_tree: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

--- 关闭体力回复面板并尽量回到主界面，避免任务结束时停留在兑换界面。
local function close_panel_and_return_main(stage)
    for _ = 1, 3 do
        if Svc.cancelled() ~= 0 then break end
        host.refresh()
        if screen.is_main_interface() then return true end
        local close_hit = match(TREE_TMPL.panel_close, TREE_TH.ui, TREE_ROI.panel_close)
        if not close_hit then break end
        tap_hit(close_hit)
        Svc.sleep(800)
    end
    host.refresh()
    if screen.is_main_interface() then return true end
    if screen.return_to_main({ max_steps = 3 }) then return true end
    host.log("warn", "bronze_tree: " .. tostring(stage) .. "后未能关闭体力面板回到主界面")
    return false
end

local function parse_exchange_ap()
    local lines = host.ocr_lines(TREE_ROI.ap_cost_row)
    if not lines then return nil end
    local parts = {}
    for _, l in ipairs(lines) do parts[#parts + 1] = tostring(l.text or "") end
    local text = string.gsub(table.concat(parts, " "), "%s+", "")
    local need_s, have_s = text:match("(%d+)行动力/所持(%d+)")
    if not need_s then return nil end
    local need = tonumber(need_s)
    local have = tonumber(have_s)
    if not need or not have then return nil end
    return { need = need, have = have }
end

local function cancel_dialog_and_close(stage)
    local cancel_hit = match(TREE_TMPL.exchange_cancel, TREE_TH.ui, TREE_ROI.exchange_cancel)
    if cancel_hit then
        tap_hit(cancel_hit)
        Svc.sleep(600)
        host.refresh()
    end
    close_panel_and_return_main(stage)
end

--- 将当前剩余自然 AP 尽量全部兑换为青铜果实。
function M.run_bronze_tree(dry_run)
    dry_run = dry_run == true
    host.log("info", "bronze_tree: 开始种树存体力 (dry_run=" .. tostring(dry_run) .. ")")
    host.refresh()
    if not screen.is_main_interface() then
        popup.dismiss_safe_popups({ max_steps = 3, allow_confirm_yes = false })
        if not screen.return_to_main({ max_steps = 4 }) then
            host.log("error", "bronze_tree: 未能回到主界面（fail-closed）")
            return { ok = false, outcome = "failed", reason = "not_on_main" }
        end
    end

    local plus_hit = match(TREE_TMPL.ap_plus, TREE_TH.ui, TREE_ROI.ap_plus)
    if not plus_hit then
        host.log("error", "bronze_tree: 未识别到主界面体力「+」按钮（待阶段2实拍模板 tree/ap_plus）")
        return { ok = false, outcome = "failed", reason = "missing_ap_plus_template" }
    end
    tap_hit(plus_hit)
    Svc.sleep(900)
    host.refresh()
    if screen.handle_network_error() then host.refresh() end

    local sapling_hit = match(TREE_TMPL.sapling_icon, TREE_TH.ui, TREE_ROI.sapling)
    if not sapling_hit then
        host.log("error", "bronze_tree: 体力界面未识别到「兑换青铜树苗」按钮（fail-closed）")
        return { ok = false, outcome = "failed", reason = "missing_sapling_template" }
    end

    -- 点击右下「兑换青铜树苗」打开交换确认弹窗；若当前 AP 不足以兑换（0个）弹窗不会出现。
    tap_hit(sapling_hit)
    Svc.sleep(900)
    host.refresh()

    -- 安全闸门：确认弹窗必须命中「青铜果实」专属标题，绝不盲点圣晶石/苹果回复确认！
    local title_hit = match(TREE_TMPL.exchange_title, TREE_TH.confirm, TREE_ROI.exchange_title)
    if not title_hit then
        host.log("info", "bronze_tree: 未打开「青铜果实」兑换弹窗（可能当前无可兑换青铜果实），安全关闭")
        close_panel_and_return_main("无可兑换青铜果实")
        return { ok = true, outcome = "none_available" }
    end

    if dry_run then
        host.log("info", "bronze_tree: dry_run=true，已确认打开「青铜果实」兑换弹窗，安全取消")
        cancel_dialog_and_close("dry_run 取消兑换")
        return { ok = true, outcome = "exchanged" }
    end

    -- 动态核验自然 AP 是否够兑换 1 个（不足 40 时「交换」按钮置灰，直接取消并正常结束）。
    local ap_info = parse_exchange_ap()
    if ap_info and ap_info.have < ap_info.need then
        host.log("info", string.format(
            "bronze_tree: 当前自然体力不足以兑换青铜果实 (%d/%d)，取消并跳过",
            ap_info.have, ap_info.need))
        cancel_dialog_and_close("体力不足无需兑换")
        return { ok = true, outcome = "none_available" }
    end

    -- 多个可兑换时：优先点「最大」，其次连续点蓝色「+」到界面不再变化（上限 10 次）
    local max_btn = match(TREE_TMPL.qty_max, TREE_TH.ui, TREE_ROI.qty_panel)
    if max_btn then
        tap_hit(max_btn)
        Svc.sleep(350)
    end
    for _ = 1, 10 do
        if Svc.cancelled() ~= 0 then break end
        host.refresh()
        local plus = match(TREE_TMPL.qty_plus, TREE_TH.ui, TREE_ROI.qty_panel)
        if not plus then break end
        local before = host.image_fingerprint(TREE_ROI.qty_panel)
        tap_hit(plus)
        Svc.sleep(250)
        host.refresh()
        local after = host.image_fingerprint(TREE_ROI.qty_panel)
        if before ~= nil and before == after then break end
    end

    -- 再次复核标题后点击「交换」
    if not match(TREE_TMPL.exchange_title, TREE_TH.confirm, TREE_ROI.exchange_title) then
        host.log("error", "bronze_tree: 兑换前标题复核失败，fail-closed")
        return { ok = false, outcome = "failed", reason = "exchange_title_unverified" }
    end
    local confirm_hit = match(TREE_TMPL.exchange_confirm, TREE_TH.confirm, TREE_ROI.exchange_confirm)
    if not confirm_hit then
        host.log("error", "bronze_tree: 未识别到青铜果实「交换」按钮，fail-closed")
        return { ok = false, outcome = "failed", reason = "missing_exchange_confirm" }
    end
    tap_hit(confirm_hit)
    Svc.sleep(1000)
    host.refresh()
    popup.dismiss_safe_popups({ max_steps = 4, allow_confirm_yes = false })
    close_panel_and_return_main("青铜果实兑换完成")
    host.log("info", "bronze_tree: 青铜果实兑换完成")
    return { ok = true, outcome = "exchanged" }
end

return M
