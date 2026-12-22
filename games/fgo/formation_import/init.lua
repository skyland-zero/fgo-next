-- 读取游戏内 10 个编队栏（Lua 版，平移 flows/formation_import/flow.ts）。
-- 切换栏、助战位判定、去重、校验与落盘 formations.json 全部在 Lua；识别走只读 native 查询 fgo.formation-read-slots。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")

local CONFIRM_BTN_ROI = { x = 160, y = 640, w = 125, h = 75 }
local DECIDE_BTN_ROI = { x = 1070, y = 620, w = 200, h = 95 }
local TEAM_INDEX_ROI = { x = 452, y = 34, w = 376, h = 28 }
local TH = 0.06
local FORMATION_COUNT = 10
local SLOT_COUNT = 6

local SERVANT_SLOTS = {
    { x = 41, y = 160, w = 187, h = 276 },
    { x = 241, y = 160, w = 187, h = 276 },
    { x = 440, y = 160, w = 187, h = 276 },
    { x = 654, y = 160, w = 187, h = 276 },
    { x = 854, y = 160, w = 187, h = 276 },
    { x = 1055, y = 160, w = 188, h = 276 },
}

local M = {}

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then return nil, err end
    if not hit or not hit.found then return nil end
    return hit
end

local function on_confirm_page()
    return match_hit("bond_fill/config_change", TH, CONFIRM_BTN_ROI) ~= nil
end

local function on_edit_page()
    if on_confirm_page() then return false end
    return match_hit("bond_fill/formation_confirm", TH, DECIDE_BTN_ROI) ~= nil
end

local function get_team_index()
    local hit = match_hit("teamindex", 0.05, TEAM_INDEX_ROI)
    if not hit then return nil, nil end
    return math.floor((hit.x - 452) / 25), hit
end

local function team_tab_rect(index)
    local cx = 465 + 25 * math.min(14, math.max(0, index))
    return { x = cx - 6, y = 40, w = 12, h = 20 }
end

local function switch_tab_verified(slot)
    local cur, cur_hit = get_team_index()
    if cur ~= nil and cur + 1 == slot then return true end
    local evidence_tok = cur_hit and cur_hit.tok or nil
    if cur == nil then
        if not on_confirm_page() and not on_edit_page() then
            host.log("error", "formation_import: 不在编队页，拒绝切换编队栏 " .. tostring(slot))
            return false
        end
        local tok_hit = match_hit("bond_fill/config_change", TH, CONFIRM_BTN_ROI)
            or match_hit("bond_fill/formation_confirm", TH, DECIDE_BTN_ROI)
        evidence_tok = tok_hit and tok_hit.tok or nil
    end
    if not evidence_tok then
        host.log("error", "formation_import: 缺少同帧界面证据，拒绝切换编队栏 " .. tostring(slot))
        return false
    end
    local ok = host.tap_roi(evidence_tok, team_tab_rect(slot - 1))
    if not ok then
        host.log("error", "formation_import: 切换编队栏点击失败 " .. tostring(slot))
        return false
    end
    for _ = 1, 8 do
        if Svc.cancelled() ~= 0 then return false end
        Svc.sleep(220)
        host.refresh()
        local now = get_team_index()
        if now ~= nil and now + 1 == slot then
            Svc.sleep(950)
            host.refresh()
            local confirmed = get_team_index()
            if confirmed ~= nil and confirmed + 1 == slot then return true end
        end
    end
    host.log("error", "formation_import: 切换游戏编队栏 " .. tostring(slot) .. " 失败")
    return false
end

local function detect_support_slot()
    local best_idx = nil
    local best_score = 1.0
    for i = 1, #SERVANT_SLOTS do
        local hit = match_hit("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i])
        if hit and hit.score < best_score then
            best_score = hit.score
            best_idx = i - 1
        end
    end
    if best_idx ~= nil and best_score <= 0.05 then return best_idx end
    for i = 1, #SERVANT_SLOTS do
        local s = SERVANT_SLOTS[i]
        local roi = { x = s.x, y = s.y + 110, w = s.w, h = 70 }
        if match_hit("formation/support_slot_text", 0.10, roi) ~= nil
            or match_hit("battle/slot_select_text", 0.08, roi) ~= nil then
            return i - 1
        end
    end
    return nil
end

local function default_config()
    local formations = {}
    for s = 1, FORMATION_COUNT do
        local slots = {}
        for i = 1, SLOT_COUNT do
            slots[i] = { servant_id = "", equip_id = "", support = false }
        end
        formations[s] = { slot = s, name = "", slots = slots }
    end
    return { version = 1, formations = formations }
end

local function load_existing(cfg)
    local preserved = {}
    for i = 1, FORMATION_COUNT do preserved[i] = nil end
    local existing = host.read_data("formations.json")
    if type(existing) ~= "string" or existing == "" then return preserved end
    local parsed = json.decode(existing)
    if type(parsed) ~= "table" or type(parsed.formations) ~= "table" then return preserved end
    for _, f in ipairs(parsed.formations) do
        local slot = tonumber(f.slot)
        if slot and slot >= 1 and slot <= FORMATION_COUNT then
            if type(f.name) == "string" then cfg.formations[slot].name = f.name end
            if type(f.slots) == "table" then
                for _, sp in ipairs(f.slots) do
                    if type(sp) == "table" and sp.support == true
                        and ((type(sp.servant_id) == "string" and #sp.servant_id > 0)
                            or (type(sp.equip_id) == "string" and #sp.equip_id > 0)) then
                        preserved[slot] = {
                            servant_id = type(sp.servant_id) == "string" and sp.servant_id or "",
                            equip_id = type(sp.equip_id) == "string" and sp.equip_id or "",
                        }
                        break
                    end
                end
            end
        end
    end
    return preserved
end

local function run_import()
    host.refresh()
    if not on_confirm_page() and not on_edit_page() then
        host.log("error", "读取编队需要停在游戏「队伍确认」或「编队编辑」页面（未识别到当前界面）")
        return false
    end

    local cfg = default_config()
    local preserved_support = load_existing(cfg)

    local total_servants, total_equips = 0, 0
    for slot = 1, FORMATION_COUNT do
        if Svc.cancelled() ~= 0 then return false end
        host.refresh()
        if not switch_tab_verified(slot) then
            if Svc.cancelled() ~= 0 then return false end
            host.log("error", "formation_import: 切换游戏编队栏 " .. tostring(slot) .. " 失败，未覆盖本地配置")
            return false
        end
        host.refresh()
        local resp, nerr = host.call_native("fgo.formation-read-slots", {
            reuse_frame = true,
            include_equips = true,
        })
        if not resp or resp.ok ~= true or type(resp.slots) ~= "table" or #resp.slots ~= SLOT_COUNT then
            local why = resp and resp.error or (nerr or "invalid_response")
            host.log("error", string.format("formation_import: 读取编队栏 %d 槽位失败: %s", slot, tostring(why)))
            return false
        end
        if slot == 1 then
            host.log("info", string.format(
                "formation_import: 候选特征从者 %s 组 / 礼装 %s 组 (equips_ready=%s)",
                tostring(resp.serv_groups or 0), tostring(resp.equip_groups or 0), tostring(resp.equips_ready)))
        end

        local support_idx = detect_support_slot()
        local entry = cfg.formations[slot]
        local seen = {}
        local tab_servants, tab_equips = 0, 0
        for i = 1, SLOT_COUNT do
            local rs = resp.slots[i]
            if support_idx == i - 1 then
                local keep = preserved_support[slot]
                entry.slots[i] = {
                    servant_id = keep and keep.servant_id or "",
                    equip_id = keep and keep.equip_id or "",
                    support = true,
                }
            else
                local sid = type(rs.servant_id) == "string" and rs.servant_id or ""
                if #sid > 0 and seen[sid] then
                    sid = ""
                elseif #sid > 0 then
                    seen[sid] = true
                    tab_servants = tab_servants + 1
                elseif rs.servant_empty ~= true then
                    host.log("warn", string.format("formation_import: 栏 %d 槽 %d 从者低置信未识别，留空", slot, i))
                end
                local eid = type(rs.equip_id) == "string" and rs.equip_id or ""
                if #eid > 0 then tab_equips = tab_equips + 1 end
                entry.slots[i] = { servant_id = sid, equip_id = eid, support = false }
            end
        end
        if support_idx == nil then
            host.log("warn", string.format("formation_import: 编队栏 %d 未识别到助战位，保留第 3 格原识别结果", slot))
        end
        total_servants = total_servants + tab_servants
        total_equips = total_equips + tab_equips
        host.log("info", string.format("读取游戏编队栏 %d：从者 %d、礼装 %d", slot, tab_servants, tab_equips))
    end

    local ok, werr = host.write_data("formations.json", json.encode(cfg))
    if not ok then
        host.log("error", "formation_import: 写入 formations.json 失败: " .. tostring(werr))
        return false
    end
    host.log("info", string.format(
        "游戏编队读取完成：%d 栏，共识别从者 %d、礼装 %d，已写入 formations.json",
        FORMATION_COUNT, total_servants, total_equips))
    return true
end

function M.start(cfg)
    STATE.done = false
    STATE.ok = false
    local _ = cfg
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.done then
        if STATE.ok then return result.DONE end
        return result.FAILED
    end
    STATE.done = true
    STATE.ok = run_import()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.ok then return result.DONE end
    return result.FAILED
end

return M
