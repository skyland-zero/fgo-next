-- FGO 统一编队模块（Lua 版，平移 flows/_shared/formation.ts）。
-- 策略规划 + 切栏 + 槽位读写 + 内置自动编成 + COST 复核。
-- 存储真源为 <安装目录>\formations.json（与 /api/formations、MCP 共用）。
-- 密集头像/礼装匹配走只读 native 查询 fgo.formation-read-slots / fgo.servant-locate / fgo.equip-locate；
-- 选定编队后调用 fgo.formation-cache 把御主礼装/NP/技能等级写入 Zig 战斗上下文缓存。
-- 点击纪律：全部点击基于同帧识别证据（Act.tap_detected / host.tap_roi(同帧 tok, 局部 ROI)），缺证据 fail-closed。

local host = require("shared.host")
local json = require("shared.json")
local list_scale = require("shared.list_scale")
local scrollbar = require("shared.scrollbar")
local guide_data = require("shared.quest_guides_data")

local M = {}

M.FORMATION_ROI = {
    confirm_btn = { x = 160, y = 640, w = 125, h = 75 },
    decide_btn = { x = 1070, y = 620, w = 200, h = 95 },
    team_index = { x = 452, y = 34, w = 376, h = 28 },
    cancel_restore = { x = 680, y = 580, w = 340, h = 120 },
    equip_confirm = { x = 1020, y = 250, w = 230, h = 110 },
    unequip = { x = 30, y = 350, w = 1220, h = 365 },
    cost = { x = 915, y = 671, w = 154, h = 43 },
    filter_toggle = { x = 972, y = 122, w = 19, h = 10 },
    filter_panel_top = { x = 1135, y = 99, w = 1, h = 1 },
    back = { x = 0, y = 0, w = 300, h = 140 },
    auto_formation = { x = 0, y = 400, w = 720, h = 320 },
}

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

local BTN_TH = 0.06
local FILTER_TH = 0.14
M.SMART_SLOT = 10

-- 队伍确认页的「编制限制」与「自动编成执行确认」弹窗（静态模板优先，不做 OCR 兜底）。
local RESTRICTION_TITLE_ROI = { x = 540, y = 70, w = 250, h = 55 }
local RESTRICTION_CLOSE_ROI = { x = 500, y = 530, w = 290, h = 140 }
local AUTO_FORMATION_CONFIRM_ROI = { x = 780, y = 510, w = 300, h = 140 }

local warned_match = {}

local function warn_match(name, err)
    local key = tostring(name) .. "|" .. tostring(err)
    if warned_match[key] then return end
    warned_match[key] = true
    host.log("warn", "formation: match " .. tostring(name) .. " 失败: " .. tostring(err))
end

local function match_hit(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        warn_match(name, err)
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function tap_hit(hit)
    if not hit or hit.tok == nil then return false end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "formation: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

local function tap_hit_named(name, th, roi)
    local hit = match_hit(name, th, roi)
    if not hit then return false end
    return tap_hit(hit)
end

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function coalesce(v, def)
    if v == nil or v == json.null then return def end
    return v
end

local function js_truthy(v)
    if v == nil or v == false or v == json.null then return false end
    if type(v) == "number" then return v ~= 0 and v == v end
    if type(v) == "string" then return v ~= "" end
    return true
end

local function trunc(n)
    if n >= 0 then return math.floor(n) end
    return math.ceil(n)
end

local function utf8_len(s)
    local n = 0
    for i = 1, #s do
        local b = string.byte(s, i)
        if b < 128 or b >= 192 then n = n + 1 end
    end
    return n
end

local function is_array_table(t)
    if type(t) ~= "table" or t == json.null then return false end
    if json.object_mt and getmetatable(t) == json.object_mt then return false end
    return true
end

--- 调用 native 只读查询；返回 result 或 nil, err（不抛出）。
local function call_native(task_id, args)
    local ok, res, err = pcall(host.call_native, task_id, args)
    if not ok then return nil, tostring(res) end
    if err then return nil, err end
    return res, nil
end

--- 取当前编队页（编辑页或确认页）同帧识别证据 token；仅用于 host.tap_roi 证据绑定点击。
local function find_page_evidence()
    local edit = match_hit("bond_fill/formation_confirm", BTN_TH, M.FORMATION_ROI.decide_btn)
    if edit then return edit end
    return match_hit("bond_fill/config_change", BTN_TH, M.FORMATION_ROI.confirm_btn)
end

local function tap_page_roi(roi, what)
    local ev = find_page_evidence()
    if not ev or ev.tok == nil then
        host.log("error", "formation: 缺少编队页同帧识别证据，拒绝点击" .. tostring(what))
        return false
    end
    local ok, err = host.tap_roi(ev.tok, roi)
    if not ok then
        host.log("warn", "formation: tap_roi 失败(" .. tostring(what) .. "): " .. tostring(err))
        return false
    end
    return true
end

-- ---------------------------------------------------------------- 页面判定

function M.on_formation_confirm_page()
    return match_hit("bond_fill/config_change", BTN_TH, M.FORMATION_ROI.confirm_btn) ~= nil
end

local function find_auto_formation_confirm_btn()
    -- 紧凑「自动编成」字芯模板（无 mask，背景简单稳定）：正样本 0.000，助战页负样本 0.209；
    -- 命中中心落在文字中部，等同按钮中心，可覆盖两按钮/三按钮两种弹窗版式。
    return match_hit("settle/auto_formation_text", 0.05, AUTO_FORMATION_CONFIRM_ROI)
end

local function find_formation_restriction_close()
    if match_hit("bond_fill/编成限制", 0.10, RESTRICTION_TITLE_ROI) == nil then return nil end
    local candidates = {
        { name = "popup/close_text", th = 0.15 },
        { name = "enhance/close_btn", th = 0.08 },
        { name = "settle/continue_close", th = 0.08 },
    }
    for _, c in ipairs(candidates) do
        local h = match_hit(c.name, c.th, RESTRICTION_CLOSE_ROI)
        if h and h.x >= 565 and h.x <= 725 and h.y >= 545 and h.y <= 640 then return h end
    end
    return nil
end

--- 队伍确认页是否存在受限编队弹窗（供流程判定是否处于战前准备阶段）。
function M.has_formation_dialog()
    return find_auto_formation_confirm_btn() ~= nil or find_formation_restriction_close() ~= nil
end

--- 清理队伍确认页的受限编队弹窗：优先「自动编成执行确认」点「自动编成」，
--- 其次「编制限制」点「关闭」。返回是否发生了点击（由调用方决定刷新与续等）。
function M.clear_formation_dialogs()
    local auto = find_auto_formation_confirm_btn()
    if auto then
        host.log("info", "formation: 确认「自动编成执行确认」，点击自动编成")
        if not tap_hit(auto) then return false end
        Svc.sleep(700)
        return true
    end
    local close = find_formation_restriction_close()
    if close then
        host.log("info", "formation: 关闭「编制限制」弹窗")
        if not tap_hit(close) then return false end
        Svc.sleep(450)
        return true
    end
    return false
end

function M.on_formation_edit_page()
    if M.on_formation_confirm_page() then return false end
    return match_hit("bond_fill/formation_confirm", BTN_TH, M.FORMATION_ROI.decide_btn) ~= nil
end

local function find_team_index_hit()
    local hit = match_hit("teamindex", 0.05, M.FORMATION_ROI.team_index)
    if not hit then return nil, nil end
    return trunc((hit.x - 452) / 25), hit
end

function M.get_game_team_index()
    local idx = find_team_index_hit()
    return idx
end

local function team_tab_rect(index)
    local cx = 465 + 25 * math.min(14, math.max(0, index))
    return { x = cx - 6, y = 40, w = 12, h = 20 }
end

function M.switch_game_team_tab(slot)
    local cur, cur_hit = find_team_index_hit()
    if cur ~= nil and cur + 1 == slot then return true end
    local evidence_tok = cur_hit and cur_hit.tok or nil
    if cur == nil then
        if not M.on_formation_confirm_page() and not M.on_formation_edit_page() then
            return false
        end
        if not evidence_tok then
            local ev = find_page_evidence()
            evidence_tok = ev and ev.tok or nil
        end
    end
    if not evidence_tok then
        host.log("error", "formation: 缺少同帧界面证据，拒绝切换游戏编队栏 " .. tostring(slot))
        return false
    end
    local ok, terr = host.tap_roi(evidence_tok, team_tab_rect(slot - 1))
    if not ok then
        host.log("warn", "formation: 切换游戏编队栏 tap_roi 失败: " .. tostring(terr))
        return false
    end
    for _ = 1, 8 do
        if Svc.cancelled() ~= 0 then break end
        Svc.sleep(220)
        host.refresh()
        local now = M.get_game_team_index()
        if now ~= nil and now + 1 == slot then
            Svc.sleep(900)
            host.refresh()
            local confirmed = M.get_game_team_index()
            if confirmed ~= nil and confirmed + 1 == slot then return true end
        end
    end
    host.log("warn", "formation: 切换游戏编队栏 " .. tostring(slot) .. " 失败")
    return false
end

-- ---------------------------------------------------------------- 配置解析

local function js_parse_int_prefix(s)
    local m = string.match(s, "^[+-]?%d+")
    if not m then return nil end
    local n = tonumber(m)
    if not n or n ~= n then return nil end
    return n
end

local function to_trimmed_string(v)
    if type(v) == "string" then return trim(v) end
    if type(v) == "number" then return tostring(v) end
    if v == nil or v == json.null then return "" end
    return tostring(v)
end

function M.parse_formation_slot_id(cfg, raw)
    local t = to_trimmed_string(raw)
    if t == "" then return nil end
    local n = js_parse_int_prefix(t)
    if n ~= nil and tostring(n) == t and n >= 1 and n < M.SMART_SLOT then return n end
    if type(cfg) == "table" and cfg ~= json.null and is_array_table(cfg.formations) then
        for _, f in ipairs(cfg.formations) do
            if type(f) == "table" and type(f.slot) == "number" and f.slot >= 1 and f.slot < M.SMART_SLOT
                and type(f.name) == "string" and f.name ~= "" and f.name == t then
                return f.slot
            end
        end
    end
    return nil
end

--- 将图鉴/配置 ID 解析为正整数助战从者 ID（与 core/support.zig resolveManualServant 一致）。
local function parse_support_servant_id(raw)
    if type(raw) ~= "string" then return 0 end
    local t = trim(raw)
    if t == "" then return 0 end
    local n = js_parse_int_prefix(t)
    if n == nil or n <= 0 then return 0 end
    return math.floor(n)
end

local function load_formations_config()
    local ok, raw = pcall(host.read_data, "formations.json")
    if not ok or type(raw) ~= "string" or raw == "" then return nil end
    local obj = json.decode(raw)
    if type(obj) ~= "table" or obj == json.null then return nil end
    if not is_array_table(obj.formations) then return nil end
    return obj
end

local function load_owned_ids(file, field)
    local ok, raw = pcall(host.read_data, file)
    if not ok or type(raw) ~= "string" or raw == "" then return nil end
    local obj = json.decode(raw)
    if type(obj) ~= "table" or obj == json.null then return nil end
    if obj.scan_complete ~= true then return nil end
    local arr = obj[field]
    if not is_array_table(arr) then return nil end
    local set = {}
    for _, item in ipairs(arr) do
        if type(item) == "table" and item ~= json.null and type(item.id) == "string" then
            set[item.id] = true
        end
    end
    return set
end

local function find_formation_entry(cfg, slot_no)
    if type(cfg) ~= "table" or cfg == json.null or not is_array_table(cfg.formations) then return nil end
    for _, f in ipairs(cfg.formations) do
        if type(f) == "table" and f.slot == slot_no then return f end
    end
    return nil
end

local function extract_support_spec(cfg, slot_no)
    local entry = find_formation_entry(cfg, slot_no)
    if not entry or not is_array_table(entry.slots) then return nil end
    local sp = nil
    for _, s in ipairs(entry.slots) do
        if type(s) == "table" and s ~= json.null and s.support == true then
            sp = s
            break
        end
    end
    if not sp then return nil end
    local sid_raw = sp.servant_id
    if sid_raw == nil then sid_raw = "" end
    local servant_id = parse_support_servant_id(sid_raw)
    local eid_raw = sp.equip_id
    local equip_id = type(eid_raw) == "string" and trim(eid_raw) or ""
    if servant_id <= 0 and equip_id == "" then return nil end
    return { servant_id = servant_id, equip_id = equip_id }
end

--- 从 formations.json 读取指定编队（或智能编队）的助战位预期从者/礼装。
--- 若 mode 为空/builtin，或助战位两者都留空，返回 nil（沿用自动助战筛选）。
function M.resolve_formation_support(opts)
    opts = opts or {}
    local mode_raw = coalesce(opts.mode, "")
    local mode = type(mode_raw) == "string" and trim(mode_raw) or ""
    if mode == "" or mode == "builtin" then return nil end
    local cfg = load_formations_config()
    if not cfg then return nil end
    if mode == "smart" or mode == "auto" then
        local smart_spec = extract_support_spec(cfg, M.SMART_SLOT)
        if smart_spec then return smart_spec end
    end
    local target_slot = M.parse_formation_slot_id(cfg, coalesce(opts.formation_id, "1"))
    if target_slot == nil then return nil end
    return extract_support_spec(cfg, target_slot)
end

--- 按最长 keys 匹配内置攻略，并在库存内从高到低选择第一档完全满足的编队梯度。
function M.select_guide_formation(quest_titles)
    local titles = {}
    if type(quest_titles) == "table" and quest_titles ~= json.null then
        for _, t in ipairs(quest_titles) do
            if type(t) == "string" or type(t) == "number" then
                local tt = trim(tostring(t))
                if tt ~= "" then titles[#titles + 1] = tt end
            end
        end
    end
    if #titles == 0 then return nil end
    local best = nil
    for _, guide in ipairs(guide_data.GUIDES) do
        local keys = type(guide.keys) == "table" and guide.keys or {}
        for _, key in ipairs(keys) do
            if type(key) == "string" and key ~= "" then
                for _, title in ipairs(titles) do
                    if string.find(title, key, 1, true) and (best == nil or utf8_len(key) > best.key_len) then
                        best = { guide = guide, key_len = utf8_len(key) }
                    end
                end
            end
        end
    end
    if not best then return nil end
    local owned_s = load_owned_ids("servant_inventory.json", "servants")
    if not owned_s then
        host.log("warn", "formation: 从者库存未就绪，跳过攻略梯度编队")
        return nil
    end
    local tiers = type(best.guide.tiers) == "table" and best.guide.tiers or {}
    for _, tier in ipairs(tiers) do
        if type(tier) == "table" and is_array_table(tier.servants) and #tier.servants > 0 then
            local all_owned = true
            for _, id in ipairs(tier.servants) do
                if not owned_s[id] then
                    all_owned = false
                    break
                end
            end
            if all_owned then return { guide = best.guide, tier = tier } end
        end
    end
    host.log("warn", string.format("formation: 攻略「%s」所有档位均缺从者，回退常规编队", tostring(best.guide.name)))
    return nil
end

-- ---------------------------------------------------------------- 缓存与服装

--- 缓存当前编队画像（非关键告警，不阻断战斗）。
function M.cache_current_formation_profile(reuse_frame, meta)
    local reuse = reuse_frame ~= false
    local payload = { reuse_frame = reuse }
    if type(meta) == "table" then
        local slot = meta.formation_slot
        if type(slot) == "number" and slot > 0 then payload.formation_slot = slot end
        local mc = meta.expected_mystic_code_id
        if type(mc) == "number" and mc == mc and mc ~= 0 and mc >= 0 then
            payload.expected_mystic_code_id = mc
        end
    end
    local ok, res, err = pcall(host.call_native, "fgo.formation-cache", payload)
    if not ok then
        host.log("debug", "formation: fgo.formation-cache 异常: " .. tostring(res))
    elseif err then
        host.log("debug", "formation: fgo.formation-cache 失败: " .. tostring(err))
    end
end

local function try_ensure_mystic_code(mystic_code_id)
    local id = 0
    if type(mystic_code_id) == "number" then
        id = mystic_code_id
    elseif type(mystic_code_id) == "string" then
        id = tonumber(mystic_code_id) or 0
    end
    if id ~= id or id == math.huge or id == -math.huge or id <= 0 then return end
    local ok, res, err = pcall(host.call_native, "fgo.mystic-code-ensure", { id = trunc(id) })
    if not ok or err then
        host.log("warn", "formation: 调用御主服装自动切换失败(" .. tostring(id) .. ")，继续执行")
        return
    end
    if type(res) == "table" and res.ok == false then
        host.log("warn", "formation: 御主服装(" .. tostring(id) .. ")未能自动切换，将按实际穿戴自适应战斗")
    end
end

-- ---------------------------------------------------------------- 编辑流程

local function read_cost()
    local text = host.ocr_text(M.FORMATION_ROI.cost)
    if type(text) ~= "string" then return nil end
    local cleaned = text:gsub(",", "")
    local used_s, max_s = string.match(cleaned, "(%d+)%s*/%s*(%d+)")
    if not used_s then return nil end
    local used = tonumber(used_s)
    local max = tonumber(max_s)
    if not used or not max or max <= 0 or used > max then return nil end
    return { used = used, max = max }
end

local function abort_edit_safely()
    host.log("warn", "formation: 放弃编队变更（未提交）")
    for _ = 1, 4 do
        if Svc.cancelled() ~= 0 then break end
        host.refresh()
        if M.on_formation_confirm_page() then return end
        if tap_hit_named("bond_fill/cancel_restore_confirm", BTN_TH, M.FORMATION_ROI.cancel_restore) then
            Svc.sleep(1000)
        elseif tap_hit_named("summon/back", BTN_TH, M.FORMATION_ROI.back) then
            Svc.sleep(800)
        else
            Svc.sleep(500)
        end
    end
end

local function detect_support_slot_index()
    local best_idx = nil
    local best_score = 1.0
    for i = 1, #SERVANT_SLOTS do
        local h = match_hit("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i])
        if h and h.score < best_score then
            best_score = h.score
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

local function choose_servant_in_list(servant_id, max_swipes)
    if max_swipes == nil then max_swipes = 18 end
    if not list_scale.ensure_finest_list() then return false end
    scrollbar.scroll_to_top({ max_drags = 4 })
    for _ = 0, max_swipes do
        if Svc.cancelled() ~= 0 then break end
        local loc, err = call_native("fgo.servant-locate", {
            servant_id = servant_id,
            layout = "formation",
        })
        if err then
            host.log("error", "formation: fgo.servant-locate 调用失败: " .. tostring(err))
            return false
        end
        if type(loc) == "table" and loc ~= json.null and loc.found == true and type(loc.hitId) == "number" then
            local rc = Act.tap_detected(loc.hitId)
            if rc ~= 0 then
                host.log("warn", "formation: 从者定位 tap_detected 失败 rc=" .. tostring(rc))
                return false
            end
            Svc.sleep(900)
            return true
        end
        host.swipe(600 / 1280, 560 / 720, 600 / 1280, 240 / 720, 400, 120)
        Svc.sleep(500)
    end
    return false
end

local function choose_equip_in_list(equip_id, max_swipes)
    if max_swipes == nil then max_swipes = 20 end
    if not list_scale.ensure_finest_list() then return false end
    scrollbar.scroll_to_top({ max_drags = 4 })
    for _ = 0, max_swipes do
        if Svc.cancelled() ~= 0 then break end
        local loc, err = call_native("fgo.equip-locate", {
            equip_id = equip_id,
            threshold = 0.82,
        })
        if err then
            host.log("error", "formation: fgo.equip-locate 调用失败: " .. tostring(err))
            return false
        end
        if type(loc) == "table" and loc ~= json.null and loc.found == true and type(loc.hitId) == "number" then
            local rc = Act.tap_detected(loc.hitId)
            if rc ~= 0 then
                host.log("warn", "formation: 礼装定位 tap_detected 失败 rc=" .. tostring(rc))
                return false
            end
            Svc.sleep(800)
            return true
        end
        host.swipe(600 / 1280, 640 / 720, 600 / 1280, 400 / 720, 300, 120)
        Svc.sleep(500)
    end
    return false
end

local function clear_equip_slot(slot)
    if not tap_page_roi(slot, "清空礼装槽位") then return false end
    Svc.sleep(900)
    host.refresh()
    if M.on_formation_edit_page() then return true end
    if not tap_hit_named("bond_fill/unequip", 0.22, M.FORMATION_ROI.unequip) then
        tap_hit_named("summon/back", BTN_TH, M.FORMATION_ROI.back)
        return false
    end
    Svc.sleep(500)
    host.refresh()
    if M.on_formation_edit_page() then return true end
    tap_hit_named("bond_fill/equip_confirm", BTN_TH, M.FORMATION_ROI.equip_confirm)
    for _ = 1, 8 do
        if Svc.cancelled() ~= 0 then break end
        Svc.sleep(300)
        host.refresh()
        if M.on_formation_edit_page() then return true end
    end
    return false
end

--- 将指定 lineup 写入游戏对应编队栏（仅在编辑页有识别证据时提交，失败回滚）。
function M.apply_lineup(game_slot, lineup)
    host.refresh()
    local confirm_page = M.on_formation_confirm_page()
    if not confirm_page and not M.on_formation_edit_page() then return false end
    -- 受限编队页（冠位解放战等「有限」编队）：没有 1~10 队伍栏，切栏必然失败；
    -- 此页可直接点从者卡片逐槽换人（从者选择 → 队伍编制页 → 决定），无需切栏与「变更配置」。
    local team_idx = M.get_game_team_index()
    local limited = team_idx == nil and confirm_page
    if limited then
        host.log("info", "formation: 识别到受限编队页（无队伍栏），直接点卡逐槽换人")
    else
        if not M.switch_game_team_tab(game_slot) then return false end
        if M.on_formation_confirm_page() then
            if not tap_hit_named("bond_fill/config_change", BTN_TH, M.FORMATION_ROI.confirm_btn) then
                return false
            end
            Svc.sleep(900)
            host.refresh()
        end
        if not M.on_formation_edit_page() then return false end
    end

    if type(lineup) ~= "table" then return false end
    local lineup_slots = lineup.slots
    if not is_array_table(lineup_slots) then return false end

    local cur, cur_err = call_native("fgo.formation-read-slots", {
        reuse_frame = true,
        include_equips = true,
    })
    if cur_err then
        host.log("error", "formation: fgo.formation-read-slots 调用失败: " .. tostring(cur_err))
        abort_edit_safely()
        return false
    end
    local support_idx = detect_support_slot_index()

    local i = 0
    while i < #SERVANT_SLOTS and i < #lineup_slots do
        if Svc.cancelled() ~= 0 then break end
        local want = lineup_slots[i + 1]
        if type(want) == "table" and not want.support and support_idx ~= i then
            local have_servant = ""
            local have_equip = ""
            local have_equip_empty = false
            if type(cur) == "table" and cur.ok == true then
                local cslot = is_array_table(cur.slots) and cur.slots[i + 1] or nil
                if type(cslot) == "table" then
                    if type(cslot.servant_id) == "string" then have_servant = cslot.servant_id end
                    if type(cslot.equip_id) == "string" then have_equip = cslot.equip_id end
                    have_equip_empty = cslot.equip_empty == true
                end
            end
            if type(want.servant_id) == "string" and want.servant_id ~= "" and want.servant_id ~= have_servant then
                if not tap_page_roi(SERVANT_SLOTS[i + 1], "从者槽位 " .. tostring(i + 1)) then
                    abort_edit_safely()
                    return false
                end
                Svc.sleep(900)
                if not choose_servant_in_list(want.servant_id) then
                    abort_edit_safely()
                    return false
                end
                host.refresh()
                if not M.on_formation_edit_page() then
                    tap_hit_named("summon/back", BTN_TH, M.FORMATION_ROI.back)
                end
                Svc.sleep(700)
            end
            if type(want.equip_id) == "string" and want.equip_id ~= "" and want.equip_id ~= have_equip then
                if not have_equip_empty and have_equip ~= "" then
                    clear_equip_slot(EQUIP_SLOTS[i + 1])
                end
                if not tap_page_roi(EQUIP_SLOTS[i + 1], "礼装槽位 " .. tostring(i + 1)) then
                    abort_edit_safely()
                    return false
                end
                Svc.sleep(900)
                if not choose_equip_in_list(want.equip_id) then
                    host.log("warn", string.format("formation: 槽位 %d 礼装 %s 未找到，保留原状", i + 1, tostring(want.equip_id)))
                end
                host.refresh()
                if not M.on_formation_edit_page() then
                    tap_hit_named("summon/back", BTN_TH, M.FORMATION_ROI.back)
                end
                Svc.sleep(700)
            end
        end
        i = i + 1
    end

    host.refresh()
    local cost = read_cost()
    if not cost or cost.used > cost.max then
        host.log("error", "formation: 最终 COST 读取失败或超限，放弃提交")
        abort_edit_safely()
        return false
    end
    if not tap_hit_named("bond_fill/formation_confirm", BTN_TH, M.FORMATION_ROI.decide_btn) then
        abort_edit_safely()
        return false
    end
    Svc.sleep(900)
    return true
end

--- 切换到第 10 栏并触发游戏内置自动编成（仅识别到确认按钮时点击）。
function M.use_builtin_auto_formation()
    if not M.switch_game_team_tab(M.SMART_SLOT) then return false end
    host.refresh()
    if M.on_formation_confirm_page() then
        if not tap_hit_named("bond_fill/config_change", BTN_TH, M.FORMATION_ROI.confirm_btn) then
            return false
        end
        Svc.sleep(900)
        host.refresh()
    end
    if not M.on_formation_edit_page() then return false end
    if not tap_hit_named("formation/auto_formation", FILTER_TH, M.FORMATION_ROI.auto_formation) then
        abort_edit_safely()
        return false
    end
    Svc.sleep(700)
    host.refresh()
    tap_hit_named("bond_fill/equip_confirm", BTN_TH, M.FORMATION_ROI.equip_confirm)
    Svc.sleep(900)
    host.refresh()
    if not tap_hit_named("bond_fill/formation_confirm", BTN_TH, M.FORMATION_ROI.decide_btn) then
        abort_edit_safely()
        return false
    end
    Svc.sleep(900)
    return true
end

local function expected_mystic_code_of(entry)
    if type(entry) ~= "table" then return 0 end
    local raw = entry.mystic_code_id
    local n = nil
    if type(raw) == "number" then
        n = raw
    elseif type(raw) == "string" then
        n = tonumber(raw)
    end
    if n == nil or n ~= n then return 0 end
    return n
end

local function apply_guide_tier(tier)
    local owned_e = load_owned_ids("servant_inventory_equips.json", "equips")
    local servants = is_array_table(tier.servants) and tier.servants or {}
    local equips = is_array_table(tier.equips) and tier.equips or {}
    local slots = {}
    local ri = 0
    for i = 0, 5 do
        if i == 2 then
            slots[#slots + 1] = { servant_id = "", equip_id = "", support = true }
        else
            local sid_v = servants[ri + 1]
            local sid = type(sid_v) == "string" and sid_v or ""
            local eid_raw_v = equips[ri + 1]
            local eid_raw = type(eid_raw_v) == "string" and eid_raw_v or ""
            local eid = ""
            if eid_raw ~= "" and (owned_e == nil or owned_e[eid_raw]) then eid = eid_raw end
            slots[#slots + 1] = { servant_id = sid, equip_id = eid, support = false }
            ri = ri + 1
        end
    end
    if not M.apply_lineup(M.SMART_SLOT, { slot = M.SMART_SLOT, name = "guide:" .. tostring(tier.id), slots = slots }) then
        return false
    end
    try_ensure_mystic_code(tier.mystic_code_id)
    M.cache_current_formation_profile(false, {
        formation_slot = M.SMART_SLOT,
        expected_mystic_code_id = expected_mystic_code_of(tier),
    })
    return true
end

local function all_owned_ids(list, owned)
    if type(list) ~= "table" or list == json.null then return false end
    for _, id in ipairs(list) do
        if not owned[id] then return false end
    end
    return true
end

local function has_configured_servant(entry)
    if type(entry) ~= "table" or not is_array_table(entry.slots) then return false end
    for _, s in ipairs(entry.slots) do
        if type(s) == "table" and s ~= json.null and not s.support then
            local sid = s.servant_id
            if type(sid) == "string" and trim(sid) ~= "" then return true end
        end
    end
    return false
end

--- 统一编队准备入口（对齐 core/formation.zig prepareAtFormationPage）。
--- 返回 true = 已确认并准备好可点开战；false = fail-closed 停机。
--- opts: mode, formation_id, fallback_auto, fallback_builtin,
---       recommended_servants, recommended_equips, formation_tiers, skip_write
function M.prepare_formation(opts)
    opts = opts or {}
    local mode_raw = coalesce(opts.mode, "")
    local mode = type(mode_raw) == "string" and trim(mode_raw) or ""
    if js_truthy(opts.skip_write) or mode == "" then
        M.cache_current_formation_profile(true)
        return true
    end
    local cfg = load_formations_config()
    if mode == "builtin" then
        local ok = M.use_builtin_auto_formation()
        if ok then M.cache_current_formation_profile(false) end
        return ok
    end
    if mode == "specified" then
        if not cfg then
            host.log("error", "formation: 未找到 formations.json，无法应用指定编队")
            return false
        end
        local fid = coalesce(opts.formation_id, "1")
        local slot = M.parse_formation_slot_id(cfg, fid)
        if slot == nil then
            local shown = opts.formation_id
            if shown == nil or shown == json.null then shown = "" end
            host.log("error", "formation: 无效的指定编队 " .. tostring(shown))
            return false
        end
        local entry = find_formation_entry(cfg, slot)
        local ok
        if entry and has_configured_servant(entry) then
            ok = M.apply_lineup(slot, entry)
        else
            ok = M.switch_game_team_tab(slot)
        end
        if not ok then return false end
        try_ensure_mystic_code(entry and entry.mystic_code_id or nil)
        M.cache_current_formation_profile(false, {
            formation_slot = slot,
            expected_mystic_code_id = expected_mystic_code_of(entry),
        })
        return true
    end

    -- smart / auto：优先攻略梯度编队（按库存逐级降级）→ 攻略平铺推荐 → 回退指定槽 → 可选自动编成
    if mode == "smart" then
        local tiers = coalesce(opts.formation_tiers, nil)
        if type(tiers) == "table" and #tiers > 0 then
            local owned_s = load_owned_ids("servant_inventory.json", "servants")
            if owned_s then
                for _, tier in ipairs(tiers) do
                    if type(tier) == "table" and type(tier.servants) == "table"
                        and all_owned_ids(tier.servants, owned_s) then
                        local label = tier.label
                        if label == nil or label == json.null then label = tier.id end
                        host.log("info", string.format(
                            "formation: 按内置攻略梯度 %s 组队（%s）", tostring(tier.id), tostring(label)))
                        if apply_guide_tier(tier) then return true end
                        break
                    end
                end
            else
                host.log("warn", "formation: 从者库存未就绪，跳过攻略梯度编队")
            end
        end
    end
    if mode == "smart" then
        local rec_s = coalesce(opts.recommended_servants, nil)
        if type(rec_s) == "table" and #rec_s > 0 then
            local owned_s = load_owned_ids("servant_inventory.json", "servants")
            local owned_e = load_owned_ids("servant_inventory_equips.json", "equips")
            local all_owned = false
            if owned_s then
                all_owned = true
                for _, id in ipairs(rec_s) do
                    if id ~= nil and id ~= "" and id ~= json.null and not owned_s[id] then
                        all_owned = false
                        break
                    end
                end
            end
            if all_owned then
                local rec_e = coalesce(opts.recommended_equips, nil)
                local slots = {}
                local ri = 0
                for i = 0, 5 do
                    if i == 2 then
                        slots[#slots + 1] = { servant_id = "", equip_id = "", support = true }
                    else
                        local sid_v = rec_s[ri + 1]
                        local sid = type(sid_v) == "string" and sid_v or ""
                        local eid_raw_v = type(rec_e) == "table" and rec_e[ri + 1] or nil
                        local eid_raw = type(eid_raw_v) == "string" and eid_raw_v or ""
                        local eid = ""
                        if eid_raw ~= "" and (owned_e == nil or owned_e[eid_raw]) then eid = eid_raw end
                        slots[#slots + 1] = { servant_id = sid, equip_id = eid, support = false }
                        ri = ri + 1
                    end
                end
                if M.apply_lineup(M.SMART_SLOT, { slot = M.SMART_SLOT, name = "smart", slots = slots }) then
                    M.cache_current_formation_profile(false, { formation_slot = M.SMART_SLOT })
                    return true
                end
            end
        end
    end

    if cfg then
        local fallback_slot = M.parse_formation_slot_id(cfg, coalesce(opts.formation_id, "1"))
        if fallback_slot ~= nil and M.switch_game_team_tab(fallback_slot) then
            local entry = find_formation_entry(cfg, fallback_slot)
            try_ensure_mystic_code(entry and entry.mystic_code_id or nil)
            M.cache_current_formation_profile(false, {
                formation_slot = fallback_slot,
                expected_mystic_code_id = expected_mystic_code_of(entry),
            })
            return true
        end
    end
    if js_truthy(opts.fallback_builtin) and M.use_builtin_auto_formation() then
        M.cache_current_formation_profile(false)
        return true
    end
    if js_truthy(opts.fallback_auto) then
        host.log("warn", "formation: 当前无可用程序自动编队候选，回退至当前编队")
    end
    M.cache_current_formation_profile(false)
    return true
end

return M
