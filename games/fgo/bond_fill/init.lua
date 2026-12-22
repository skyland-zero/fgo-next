-- 自动补齐从者/礼装（Lua 版，平移 flows/bond_fill/flow.ts，移植自 games/fgo/core/task_bond_fill.zig）。
-- 仅依赖只读 native 查询 fgo.formation-read-slots / fgo.servant-locate / fgo.equip-locate。
-- 任意一步缺识别证据即安全放弃变更（不提交半成品）。
-- 所有点击走同帧识别证据（Act.tap_detected / host.tap_roi 同帧 token），缺证据 fail-closed。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local list_scale = require("shared.list_scale")
local scrollbar = require("shared.scrollbar")

local FILTER_PANEL_ROI = { x = 150, y = 130, w = 980, h = 480 }
local FILTER_BOTTOM_ROI = { x = 0, y = 580, w = 1280, h = 130 }
local UNEQUIP_ROI = { x = 30, y = 350, w = 1220, h = 365 }
local TH = 0.14
local FILTER_TH = 0.14
local CONFIRM_BTN_ROI = { x = 160, y = 640, w = 125, h = 75 }
local DECIDE_BTN_ROI = { x = 1070, y = 620, w = 200, h = 95 }
local CANCEL_RESTORE_ROI = { x = 680, y = 580, w = 340, h = 120 }
local EQUIP_CONFIRM_ROI = { x = 1020, y = 250, w = 230, h = 110 }
local COST_ROI = { x = 915, y = 671, w = 154, h = 43 }
local FILTER_TOGGLE = { x = 972, y = 122, w = 19, h = 10 }
local FILTER_PANEL_TOP = { x = 1135, y = 99, w = 1, h = 1 }
local ACTIVITY_CHIP = { x = 753, y = 118, w = 44, h = 17 }
local FILTER_ALL_ROI = { x = 624, y = 80, w = 276, h = 85 }
local CATEGORY_ROI = { x = 108, y = 28, w = 433, h = 617 }
local BACK_ROI = { x = 0, y = 0, w = 300, h = 140 }
local LIST_SCALE_ROI = { x = 2, y = 598, w = 110, h = 122 }

local SERVANT_SLOTS = {
    { x = 41, y = 160, w = 187, h = 276 },
    { x = 241, y = 160, w = 187, h = 276 },
    { x = 440, y = 160, w = 187, h = 276 },
    { x = 654, y = 160, w = 187, h = 276 },
    { x = 854, y = 160, w = 187, h = 276 },
    { x = 1055, y = 160, w = 188, h = 276 },
}
local EQUIP_SLOTS = {
    { x = 41, y = 436, w = 187, h = 120 },
    { x = 241, y = 436, w = 187, h = 120 },
    { x = 440, y = 436, w = 187, h = 120 },
    { x = 654, y = 436, w = 187, h = 120 },
    { x = 854, y = 436, w = 187, h = 120 },
    { x = 1055, y = 436, w = 188, h = 120 },
}

local M = {}

local warned = {}

local function warn_once(key, msg)
    if warned[key] then return end
    warned[key] = true
    host.log("warn", msg)
end

local function trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function trunc(n)
    if n >= 0 then return math.floor(n) end
    return math.ceil(n)
end

local function match_hit(name, threshold, roi)
    local hit, err = host.match(name, threshold, roi)
    if err then
        warn_once("match|" .. tostring(name) .. "|" .. tostring(err),
            "bond_fill: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or hit.found ~= true then return nil end
    return hit
end

local function ocr_text(roi)
    local text, err = host.ocr_text(roi)
    if text == nil then
        if err then
            warn_once("ocr|" .. tostring(err), "bond_fill: ocr 失败: " .. tostring(err))
        end
        return ""
    end
    return tostring(text)
end

local function call_native(task_id, args)
    local ok, res, err = pcall(host.call_native, task_id, args)
    if not ok then return nil, tostring(res) end
    if err then return nil, err end
    return res, nil
end

local function tap_hit(hit, what)
    if not hit or hit.tok == nil then return false end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "bond_fill: tap_detected 失败 rc=" .. tostring(rc)
            .. (what and ("（" .. tostring(what) .. "）") or ""))
        return false
    end
    return true
end

local function tap_hit_named(name, roi, threshold)
    local hit = match_hit(name, threshold or TH, roi)
    if not hit then return false end
    return tap_hit(hit, name)
end

local function tap_native_hit(hit_id, what)
    local rc = Act.tap_detected(hit_id)
    if rc ~= 0 then
        host.log("warn", "bond_fill: 原生命中 tap_detected 失败 rc=" .. tostring(rc)
            .. (what and ("（" .. tostring(what) .. "）") or ""))
        return false
    end
    return true
end

local function tap_roi_evidence(tok, roi, what)
    if tok == nil then
        host.log("warn", "bond_fill: 点击缺少同帧识别证据（" .. tostring(what) .. "）")
        return false
    end
    local ok, err = host.tap_roi(tok, roi)
    if not ok then
        host.log("warn", "bond_fill: tap_roi 失败（" .. tostring(what) .. "）: " .. tostring(err))
        return false
    end
    return true
end

-- 列表页同帧证据：仅取静态缩放/筛选模板命中 token，缺模板 fail-closed（不把 OCR 作为静态 UI 兜底）。
local function list_page_token()
    local hit = match_hit("inventory/icon_scale_small", 0.14, LIST_SCALE_ROI)
    if hit and hit.tok ~= nil then return hit.tok end
    hit = match_hit("bond_fill/icon_scale_dense", 0.14, LIST_SCALE_ROI)
    if hit and hit.tok ~= nil then return hit.tok end
    hit = match_hit("bond_fill/icon_scale_large", 0.14, LIST_SCALE_ROI)
    if hit and hit.tok ~= nil then return hit.tok end
    hit = match_hit("inventory/filter_all", TH, FILTER_ALL_ROI)
    if hit and hit.tok ~= nil then return hit.tok end
    hit = match_hit("inventory/filter_all_inventory", TH, FILTER_ALL_ROI)
    if hit and hit.tok ~= nil then return hit.tok end
    return nil
end

local function panel_token()
    local hit = match_hit("inventory/filter_reset", FILTER_TH, FILTER_BOTTOM_ROI)
    if hit and hit.tok ~= nil then return hit.tok end
    hit = match_hit("giftbox/筛选面板决定按钮", FILTER_TH, FILTER_BOTTOM_ROI)
    if hit and hit.tok ~= nil then return hit.tok end
    hit = match_hit("inventory/filter_confirm", FILTER_TH, FILTER_BOTTOM_ROI)
    if hit and hit.tok ~= nil then return hit.tok end
    return list_page_token()
end

-- 编队编辑页同帧证据：底部「编队决定」或助战标记。
local function edit_page_token()
    local hit = match_hit("bond_fill/formation_confirm", 0.06, DECIDE_BTN_ROI)
    if hit and hit.tok ~= nil then return hit.tok end
    for i = 1, #SERVANT_SLOTS do
        hit = match_hit("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i])
        if hit and hit.tok ~= nil then return hit.tok end
    end
    return nil
end

local function on_confirm_page()
    return match_hit("bond_fill/config_change", 0.06, CONFIRM_BTN_ROI) ~= nil
end

local function on_edit_page()
    if on_confirm_page() then return false end
    return match_hit("bond_fill/formation_confirm", 0.06, DECIDE_BTN_ROI) ~= nil
end

local function abort_safely()
    host.log("warn", "bond_fill: 放弃本次变更（现场未提交）")
    for _ = 1, 4 do
        if Svc.cancelled() ~= 0 then break end
        host.refresh()
        if on_confirm_page() then return end
        if tap_hit_named("bond_fill/cancel_restore_confirm", CANCEL_RESTORE_ROI, 0.06) then
            Svc.sleep(1000)
        elseif tap_hit_named("summon/back", BACK_ROI, 0.06) then
            Svc.sleep(800)
        else
            Svc.sleep(500)
        end
    end
end

local function parse_cost_text(text)
    if type(text) ~= "string" then return nil end
    local clean = text:gsub(",", "")
    local used_s, max_s = clean:match("(%d+)%s*/%s*(%d+)")
    if not used_s then return nil end
    local used = tonumber(used_s)
    local max = tonumber(max_s)
    if not used or not max or used ~= used or max ~= max
        or used == math.huge or max == math.huge or used == -math.huge or max == -math.huge then
        return nil
    end
    if max <= 0 or used > max then return nil end
    return { used = used, max = max }
end

M.parse_cost_text = parse_cost_text

local function read_cost()
    return parse_cost_text(ocr_text(COST_ROI))
end

local function load_inventory_candidates(file_name, kind)
    local ok_call, raw = pcall(host.read_data, file_name)
    if not ok_call then return {} end
    if raw == false or type(raw) ~= "string" or raw == "" then return {} end
    local obj = json.decode(raw)
    if obj == nil then return {} end
    if type(obj) ~= "table" or obj == json.null or obj.scan_complete ~= true then
        host.log("warn", "bond_fill: " .. tostring(file_name) .. " scan_complete!=true，忽略")
        return {}
    end
    local arr = kind == "servants" and obj.servants or obj.equips
    if type(arr) ~= "table" or arr == json.null then return {} end
    local out = {}
    for _, item in ipairs(arr) do
        if type(item) == "table" and item ~= json.null then
            local id = type(item.id) == "string" and item.id or ""
            if id ~= "" then
                out[#out + 1] = {
                    id = id,
                    rarity = type(item.rarity) == "number" and trunc(item.rarity) or 0,
                    collection_no = type(item.collection_no) == "number" and trunc(item.collection_no) or 999999,
                    filter_tag = type(item.filter_tag) == "string" and item.filter_tag or "",
                }
            end
        end
    end
    table.sort(out, function(a, b)
        if kind == "equips" then
            local ab = a.filter_tag == "羁绊礼装" and 0 or 1
            local bb = b.filter_tag == "羁绊礼装" and 0 or 1
            if ab ~= bb then return ab < bb end
        end
        if a.rarity ~= b.rarity then return a.rarity > b.rarity end
        return a.id < b.id
    end)
    return out
end

local function is_all_filter_ready()
    return match_hit("inventory/filter_all", TH, FILTER_ALL_ROI) ~= nil
        or match_hit("inventory/filter_all_inventory", TH, FILTER_ALL_ROI) ~= nil
end

local function ensure_list_ready(category_needed)
    if not list_scale.ensure_finest_list() then return false end
    host.refresh()
    local all_ready = is_all_filter_ready()
    if not all_ready then
        for _ = 1, 5 do
            if Svc.cancelled() ~= 0 then break end
            local tok = list_page_token()
            if not tap_roi_evidence(tok, ACTIVITY_CHIP, "活动加成筛选切换") then
                return false
            end
            Svc.sleep(800)
            host.refresh()
            all_ready = is_all_filter_ready()
            if all_ready then break end
        end
    end
    if category_needed and match_hit("inventory/filter_servant_unselected", TH, CATEGORY_ROI) == nil then
        local tok = list_page_token()
        if not tap_roi_evidence(tok, FILTER_TOGGLE, "筛选开关") then return false end
        Svc.sleep(1000)
        host.refresh()
        local ptok = panel_token()
        if not tap_roi_evidence(ptok, FILTER_PANEL_TOP, "筛选面板顶部") then return false end
        Svc.sleep(500)
        host.refresh()
        tap_hit_named("inventory/filter_confirm", FILTER_BOTTOM_ROI, TH)
        Svc.sleep(800)
    end
    Svc.sleep(300)
    host.refresh()
    return true
end

local function apply_equip_filter(rarity, filter_tag)
    local tag = trim(filter_tag)
    local star_tpl = ""
    if rarity == 3 then
        star_tpl = "giftbox/3星未选中"
    elseif rarity == 4 then
        star_tpl = "giftbox/4星未选中"
    elseif rarity == 5 then
        star_tpl = "giftbox/5星未选中"
    end
    if tag == "" or star_tpl == "" then return false end
    local opened = false
    local opened_hit = nil
    for _ = 1, 2 do
        host.refresh()
        opened_hit = match_hit("inventory/filter_reset", FILTER_TH, FILTER_BOTTOM_ROI)
        if opened_hit then
            opened = true
            break
        end
        local tok = list_page_token()
        if not tap_roi_evidence(tok, FILTER_TOGGLE, "打开筛选面板") then return false end
        Svc.sleep(1000)
    end
    if not opened then return false end
    local ok_top, terr = host.tap_roi(opened_hit.tok, FILTER_PANEL_TOP)
    if not ok_top then
        host.log("warn", "bond_fill: tap_roi 失败（筛选面板顶部）: " .. tostring(terr))
        return false
    end
    Svc.sleep(500)
    host.refresh()
    if not tap_hit_named("inventory/filter_reset", FILTER_BOTTOM_ROI, FILTER_TH) then return false end
    Svc.sleep(700)
    host.refresh()
    if not tap_hit_named(star_tpl, FILTER_PANEL_ROI, FILTER_TH) then return false end
    Svc.sleep(500)
    host.refresh()
    if not tap_hit_named("EquipFaces/礼装类别筛选项/" .. tag, FILTER_PANEL_ROI, FILTER_TH) then
        return false
    end
    Svc.sleep(500)
    host.refresh()
    if not tap_hit_named("inventory/filter_confirm", FILTER_BOTTOM_ROI, FILTER_TH)
        and not tap_hit_named("giftbox/筛选面板决定按钮", FILTER_BOTTOM_ROI, FILTER_TH) then
        return false
    end
    Svc.sleep(1000)
    return true
end

local function choose_servant(candidates, max_swipes)
    if not list_scale.ensure_finest_list() then return false end
    for _, c in ipairs(candidates) do
        if Svc.cancelled() ~= 0 then return false end
        scrollbar.scroll_to_top({ max_drags = 4 })
        for _ = 0, max_swipes do
            if Svc.cancelled() ~= 0 then break end
            local loc, lerr = call_native("fgo.servant-locate", {
                servant_id = c.id,
                layout = "formation",
            })
            if lerr then
                host.log("warn", "bond_fill: fgo.servant-locate 调用失败: " .. tostring(lerr))
            end
            if loc and loc.found == true and type(loc.hitId) == "number" then
                if not tap_native_hit(loc.hitId, "从者 " .. tostring(c.id)) then return false end
                Svc.sleep(1000)
                return true
            end
            host.swipe(600 / 1280, 560 / 720, 600 / 1280, (560 - 324) / 720, 400, 120)
            Svc.sleep(500)
        end
    end
    return false
end

local function choose_equip(candidates, max_swipes)
    if not list_scale.ensure_finest_list() then return false end
    local last_key = ""
    for _, c in ipairs(candidates) do
        if Svc.cancelled() ~= 0 then return false end
        local filter_ok = true
        if c.filter_tag ~= "" then
            local key = tostring(c.rarity) .. ":" .. c.filter_tag
            if key ~= last_key then
                if apply_equip_filter(c.rarity, c.filter_tag) then
                    last_key = key
                else
                    -- 与 TS 一致：筛选失败跳过该候选（不更新 last_key）
                    filter_ok = false
                end
            end
        end
        if filter_ok then
            scrollbar.scroll_to_top({ max_drags = 4 })
            for _ = 0, max_swipes do
                if Svc.cancelled() ~= 0 then break end
                local loc, lerr = call_native("fgo.equip-locate", {
                    equip_id = c.id,
                    threshold = 0.82,
                })
                if lerr then
                    host.log("warn", "bond_fill: fgo.equip-locate 调用失败: " .. tostring(lerr))
                end
                if loc and loc.found == true and type(loc.hitId) == "number" then
                    if not tap_native_hit(loc.hitId, "礼装 " .. tostring(c.id)) then return false end
                    Svc.sleep(1000)
                    return true
                end
                host.swipe(600 / 1280, 560 / 720, 600 / 1280, (560 - 156) / 720, 400, 120)
                Svc.sleep(500)
            end
        end
    end
    return false
end

local function read_empty()
    local resp, err = call_native("fgo.formation-read-slots", {
        reuse_frame = true,
        slot_empty_only = true,
    })
    if err then
        warn_once("formation-read-slots|" .. tostring(err),
            "bond_fill: fgo.formation-read-slots 调用失败: " .. tostring(err))
        return nil
    end
    return resp
end

local function click_slot_with_evidence(roi, what)
    local tok = edit_page_token()
    return tap_roi_evidence(tok, roi, what)
end

local function parse_cfg(cfg)
    local options = {}
    if type(cfg) == "string" and #cfg > 0 then
        local v = json.decode(cfg)
        if type(v) == "table" and v ~= json.null then options = v end
    elseif type(cfg) == "table" and cfg ~= json.null then
        options = cfg
    end
    return options
end

local function run_flow()
    local options = STATE.options or {}
    local inv_file = opts_mod.as_str(options.inventory_file, "servant_inventory.json")
    local equip_file
    if #inv_file >= 5 and inv_file:sub(-5) == ".json" then
        equip_file = inv_file:sub(1, #inv_file - 5) .. "_equips.json"
    else
        equip_file = inv_file .. "_equips.json"
    end
    local allow_replace = opts_mod.as_bool(options.replace_existing, false)
    local max_fills = math.max(1, opts_mod.as_int(options.max_fills, 5))

    host.refresh()
    if not on_confirm_page() then
        error("当前不在编队确认页；本任务不自行从主界面导航")
    end
    if not tap_hit_named("bond_fill/config_change", CONFIRM_BTN_ROI, 0.06) then
        error("未命中「配置变更」按钮")
    end
    Svc.sleep(1000)
    host.refresh()
    if not on_edit_page() then
        error("未能进入编队编辑页")
    end

    local servant_cands = load_inventory_candidates(inv_file, "servants")
    local equip_cands = load_inventory_candidates(equip_file, "equips")
    local init_cost = read_cost()
    if not init_cost then
        abort_safely()
        error("COST 读取失败，已放弃补齐")
    end
    host.log("info", string.format(
        "bond_fill: 当前 COST %s/%s，从者候选 %d，礼装候选 %d",
        tostring(init_cost.used), tostring(init_cost.max), #servant_cands, #equip_cands))

    local fills = 0

    -- 1. 仅填真正空的从者槽
    for i = 1, #SERVANT_SLOTS do
        if fills >= max_fills or Svc.cancelled() ~= 0 then break end
        host.refresh()
        if match_hit("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i]) == nil then
            local emp = read_empty()
            local slot = nil
            if emp and emp.ok == true and type(emp.slots) == "table" then slot = emp.slots[i] end
            if slot ~= nil and slot.servant_empty == true then
                if not click_slot_with_evidence(SERVANT_SLOTS[i], "从者槽位 " .. tostring(i)) then
                    abort_safely()
                    error("点击从者槽位缺少同帧识别证据")
                end
                Svc.sleep(1000)
                if not ensure_list_ready(true) then
                    abort_safely()
                    error("从者选择列表未就绪")
                end
                local chosen = choose_servant(servant_cands, 15)
                host.refresh()
                if not on_edit_page() then
                    tap_hit_named("summon/back", BACK_ROI, 0.06)
                end
                Svc.sleep(1000)
                if not chosen then
                    host.log("warn", string.format("bond_fill: 槽 %d 未找到可用从者候选，跳过", i))
                else
                    host.refresh()
                    local cost_now = read_cost()
                    if not cost_now or cost_now.used > cost_now.max then
                        abort_safely()
                        error("COST 超限或读取失败，已放弃补齐")
                    end
                    fills = fills + 1
                end
            end
        end
    end

    -- 2. 填空礼装槽（allowReplace=true 时可先卸下再重配）
    for i = 1, #EQUIP_SLOTS do
        if fills >= max_fills or Svc.cancelled() ~= 0 then break end
        host.refresh()
        if match_hit("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i]) == nil then
            local emp = read_empty()
            local slot = nil
            if emp and emp.ok == true and type(emp.slots) == "table" then slot = emp.slots[i] end
            local is_empty = slot ~= nil and slot.equip_empty == true
            if not is_empty and allow_replace then
                if not click_slot_with_evidence(EQUIP_SLOTS[i], "礼装槽位 " .. tostring(i)) then
                    abort_safely()
                    error("点击礼装槽位缺少同帧识别证据")
                end
                Svc.sleep(900)
                if tap_hit_named("bond_fill/unequip", UNEQUIP_ROI, 0.22) then
                    Svc.sleep(400)
                    host.refresh()
                    tap_hit_named("bond_fill/equip_confirm", EQUIP_CONFIRM_ROI, 0.06)
                    Svc.sleep(900)
                    host.refresh()
                    local emp2 = read_empty()
                    local slot2 = nil
                    if emp2 and emp2.ok == true and type(emp2.slots) == "table" then slot2 = emp2.slots[i] end
                    is_empty = slot2 ~= nil and slot2.equip_empty == true
                end
            end
            if is_empty then
                if not click_slot_with_evidence(EQUIP_SLOTS[i], "礼装槽位 " .. tostring(i)) then
                    abort_safely()
                    error("点击礼装槽位缺少同帧识别证据")
                end
                Svc.sleep(1000)
                if not ensure_list_ready(false) then
                    abort_safely()
                    error("礼装选择列表未就绪")
                end
                local chosen = choose_equip(equip_cands, 20)
                host.refresh()
                if not on_edit_page() then
                    tap_hit_named("summon/back", BACK_ROI, 0.06)
                end
                Svc.sleep(1000)
                if not chosen then
                    host.log("warn", string.format("bond_fill: 礼装槽 %d 未找到可用礼装候选，跳过", i))
                else
                    host.refresh()
                    local cost_now = read_cost()
                    if not cost_now or cost_now.used > cost_now.max then
                        abort_safely()
                        error("COST 超限或读取失败，已放弃补齐")
                    end
                    fills = fills + 1
                end
            end
        end
    end

    host.refresh()
    if not on_edit_page() then
        abort_safely()
        error("最终提交前不在编队编辑页")
    end
    local final_cost = read_cost()
    if not final_cost or final_cost.used > final_cost.max or final_cost.used < init_cost.used then
        abort_safely()
        error("最终 COST 复核异常，已放弃提交")
    end
    if not tap_hit_named("bond_fill/formation_confirm", DECIDE_BTN_ROI, 0.06) then
        abort_safely()
        error("未命中「编队决定」按钮")
    end
    Svc.sleep(1200)
    host.log("info", string.format(
        "bond_fill 完成：填入 %d 个空位，COST %s/%s",
        fills, tostring(final_cost.used), tostring(final_cost.max)))
end

function M.start(cfg)
    STATE.options = parse_cfg(cfg)
    STATE.ran = false
    STATE.ok = false
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.ran then
        if STATE.ok then return result.DONE end
        return result.FAILED
    end
    STATE.ran = true
    local ok, err = pcall(run_flow)
    if not ok then
        if Svc.cancelled() ~= 0 then
            host.log("info", "bond_fill 已取消: " .. tostring(err))
            return result.CANCELLED
        end
        host.log("error", "bond_fill 失败: " .. tostring(err))
        STATE.ok = false
        return result.FAILED
    end
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    STATE.ok = true
    return result.DONE
end

return M
