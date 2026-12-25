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
local quest_specs = require("shared.quest_specs")
local team_solver = require("shared.team_solver")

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

-- 关卡标题/攻略 key 归一化：忽略空白、大小写、全角/半角与常见分隔标点，
-- 避免地图节点 OCR 成「未确认坐标 X - G」时匹配不到「未确认坐标X-G」。
local GUIDE_FULLWIDTH_MAP = {
    ["Ａ"] = "a", ["Ｂ"] = "b", ["Ｃ"] = "c", ["Ｄ"] = "d", ["Ｅ"] = "e",
    ["Ｆ"] = "f", ["Ｇ"] = "g", ["Ｈ"] = "h", ["Ｉ"] = "i", ["Ｊ"] = "j",
    ["Ｋ"] = "k", ["Ｌ"] = "l", ["Ｍ"] = "m", ["Ｎ"] = "n", ["Ｏ"] = "o",
    ["Ｐ"] = "p", ["Ｑ"] = "q", ["Ｒ"] = "r", ["Ｓ"] = "s", ["Ｔ"] = "t",
    ["Ｕ"] = "u", ["Ｖ"] = "v", ["Ｗ"] = "w", ["Ｘ"] = "x", ["Ｙ"] = "y",
    ["Ｚ"] = "z",
    ["０"] = "0", ["１"] = "1", ["２"] = "2", ["３"] = "3", ["４"] = "4",
    ["５"] = "5", ["６"] = "6", ["７"] = "7", ["８"] = "8", ["９"] = "9",
    ["－"] = "-", ["‐"] = "-", ["‑"] = "-", ["—"] = "-", ["–"] = "-",
    ["　"] = " ",
}
local function normalize_guide_text(s)
    if type(s) ~= "string" then return "" end
    s = string.lower(s)
    for k, v in pairs(GUIDE_FULLWIDTH_MAP) do
        s = s:gsub(k, v)
    end
    s = s:gsub("%s+", "")
    s = s:gsub("[%-_/\\:：·・·•,，.。%(%)%[%]【】<>《》「」『』]", "")
    return s
end
M.normalize_title = normalize_guide_text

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
    -- 两种标题变体：「编成限制」（旧版）与「编制限制」（2026-12-23 实机）。
    local title = match_hit("bond_fill/编成限制", 0.10, RESTRICTION_TITLE_ROI)
    if title == nil then
        title = match_hit("formation/restriction_limit_title", 0.05, RESTRICTION_TITLE_ROI)
    end
    if title == nil then return nil end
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

--- 点「决定」后轮询等待进入队伍确认页（过渡动画可能超过固定 900ms）。
--- 只有确认页上才能可靠读取编队/御主礼装，提前 cache 会误清 mystic_code_id。
local function wait_formation_confirm_page(timeout_ms)
    local deadline = Svc.now_ms() + (timeout_ms or 4000)
    while Svc.cancelled() == 0 do
        host.refresh()
        if M.on_formation_confirm_page() then return true end
        if Svc.now_ms() >= deadline then break end
        Svc.sleep(250)
    end
    host.refresh()
    return M.on_formation_confirm_page()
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

local function load_owned_collection_map()
    local ok, raw = pcall(host.read_data, "servant_inventory.json")
    if not ok or type(raw) ~= "string" or raw == "" then return nil end
    local obj = json.decode(raw)
    if type(obj) ~= "table" or obj == json.null or obj.scan_complete ~= true then return nil end
    local arr = obj.servants
    if not is_array_table(arr) then return nil end
    local map = {}
    for _, item in ipairs(arr) do
        if type(item) == "table" and item ~= json.null
            and type(item.id) == "string" and type(item.collection_no) == "number" then
            map[item.id] = math.floor(item.collection_no)
        end
    end
    return map
end

local function load_servant_details_map()
    local ok, raw = pcall(host.read_data, "servant_details.json")
    if not ok or type(raw) ~= "string" or raw == "" then return nil end
    local obj = json.decode(raw)
    if type(obj) ~= "table" or obj == json.null or obj.scan_complete ~= true then return nil end
    local arr = obj.servants
    if not is_array_table(arr) then return nil end
    local map = {}
    for _, item in ipairs(arr) do
        if type(item) == "table" and item ~= json.null and type(item.id) == "string" then
            map[item.id] = item
        end
    end
    return map
end

--- 读取 4/5★ 从者练度（servant_details.json）；用于攻略编队拒绝 1 级仓管。
local function load_servant_level_map()
    local details = load_servant_details_map()
    if not details then return nil end
    local map = {}
    for id, item in pairs(details) do
        map[id] = tonumber(item.level) or 0
    end
    return map
end

--- 攻略编队可用性：必须持有；已知练度时禁止 1 级从者；玛修等未收录低星仅白名单放行。
--- servant_details.json 只收录 4/5★ 练度：低星若已持有但不在练度表内按可用处理，
--- 仅对练度表中明确 level=1 的仓管拒绝，保证通用低星降级档真实可选中。
local function servant_usable(id, owned, levels)
    if type(id) ~= "string" or id == "" then return false end
    if owned and not owned[id] then return false end
    if id == "800100" then return true end
    if levels then
        local lv = levels[id]
        if type(lv) == "number" and lv < 2 then return false end
    end
    return true
end

local function all_servants_usable(list, owned, levels)
    if type(list) ~= "table" or list == json.null then return false end
    for _, id in ipairs(list) do
        if not servant_usable(id, owned, levels) then return false end
    end
    return true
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

-- 同名节点进度台账（如 2-7/2-8 都叫「变动坐标点0号」）：
-- 通关后记录已完成的攻略 id，下次同名匹配优先未通关的分支；缺失/损坏时按攻略表顺序 fail-safe。
M.GUIDE_PROGRESS_FILE = "story_guide_progress.json"

local function load_guide_progress()
    local ok, raw = pcall(host.read_data, M.GUIDE_PROGRESS_FILE)
    if not ok or type(raw) ~= "string" or raw == "" then return { cleared = {} } end
    local okd, obj = pcall(json.decode, raw)
    if not okd or type(obj) ~= "table" or obj == json.null then return { cleared = {} } end
    local cleared = {}
    if type(obj.cleared) == "table" and obj.cleared ~= json.null then
        for k, v in pairs(obj.cleared) do
            if v == true then cleared[tostring(k)] = true end
        end
    end
    return { cleared = cleared }
end

function M.mark_guide_cleared(guide_id)
    if type(guide_id) ~= "string" or guide_id == "" then return false end
    local ledger = load_guide_progress()
    if ledger.cleared[guide_id] then return true end
    ledger.cleared[guide_id] = true
    local ok, written, werr = pcall(host.write_data, M.GUIDE_PROGRESS_FILE, json.encode(ledger))
    if not ok or written ~= true then
        host.log("debug", "formation: 写入同名攻略进度台账失败: " .. tostring(werr or written))
        return false
    end
    host.log("info", "formation: 记录已通关攻略 " .. guide_id .. "（同名节点下次优先未通关分支）")
    return true
end

--- 按最长 keys 匹配内置攻略，并在库存内从高到低选择第一档完全满足的编队梯度。
--- 多个攻略共享同一最长 key（同名节点）时，用通关进度台账选择首个未通关的攻略。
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
    local norm_titles = {}
    for _, title in ipairs(titles) do
        local nt = normalize_guide_text(title)
        if nt ~= "" then norm_titles[#norm_titles + 1] = nt end
    end
    local ledger = load_guide_progress()
    local matched_spec = quest_specs.match_spec(norm_titles, ledger.cleared)
    local guide = nil
    if matched_spec then
        for _, g in ipairs(guide_data.GUIDES) do
            if g.id == matched_spec.id then
                guide = g
                break
            end
        end
        if guide then
            host.log("info", "formation: QuestSpec 命中攻略 " .. tostring(matched_spec.id))
        end
    end
    if not guide then
        local best_len = 0
        local candidates = {}
        local seen_guide = {}
        for _, g in ipairs(guide_data.GUIDES) do
            local context_keys = type(g.context_keys) == "table" and g.context_keys or nil
            local context_ok = true
            if context_keys and #context_keys > 0 then
                context_ok = false
                for _, key in ipairs(context_keys) do
                    if type(key) == "string" and key ~= "" then
                        local nk = normalize_guide_text(key)
                        if nk ~= "" then
                            for _, title in ipairs(norm_titles) do
                                if string.find(title, nk, 1, true) then
                                    context_ok = true
                                    break
                                end
                            end
                        end
                    end
                    if context_ok then break end
                end
            end
            if context_ok then
                local keys = type(g.keys) == "table" and g.keys or {}
                local guide_len = 0
                for _, key in ipairs(keys) do
                    if type(key) == "string" and key ~= "" then
                        local nk = normalize_guide_text(key)
                        if nk ~= "" then
                            for _, title in ipairs(norm_titles) do
                                if string.find(title, nk, 1, true) then
                                    local kl = utf8_len(nk)
                                    if kl > guide_len then guide_len = kl end
                                end
                            end
                        end
                    end
                end
                if guide_len > 0 then
                    if guide_len > best_len then
                        best_len = guide_len
                        candidates = { g }
                        seen_guide = { [g] = true }
                    elseif guide_len == best_len and not seen_guide[g] then
                        candidates[#candidates + 1] = g
                        seen_guide[g] = true
                    end
                end
            end
        end
        if #candidates == 0 then return nil end
        guide = candidates[1]
        if #candidates > 1 then
            local picked = nil
            for _, cand in ipairs(candidates) do
                if not ledger.cleared[tostring(cand.id or "")] then
                    picked = cand
                    break
                end
            end
            guide = picked or candidates[1]
            local ids = {}
            for _, cand in ipairs(candidates) do ids[#ids + 1] = tostring(cand.id or "-") end
            host.log("info", string.format("formation: 同名节点候选 %s -> 选择 %s", table.concat(ids, "/"), tostring(guide.id)))
        end
        matched_spec = matched_spec or quest_specs.get(tostring(guide.id or ""))
    end
    local owned_s = load_owned_ids("servant_inventory.json", "servants")
    if not owned_s then
        host.log("warn", "formation: 从者库存未就绪，跳过攻略梯度编队")
        return nil
    end
    local details = load_servant_details_map()
    local levels = nil
    if details then
        levels = {}
        for id, item in pairs(details) do levels[id] = tonumber(item.level) or 0 end
    else
        host.log("warn", "formation: 从者练度数据未就绪，攻略梯度仍会排除已知 1 级并优先 T1")
    end
    local tiers = type(guide.tiers) == "table" and guide.tiers or {}
    for _, tier in ipairs(tiers) do
        if type(tier) == "table" and is_array_table(tier.servants) and #tier.servants > 0 then
            if all_servants_usable(tier.servants, owned_s, levels) then
                return { guide = guide, tier = tier, spec = matched_spec }
            end
        end
    end
    -- 所有手工档位都缺人时，调用多账号通用 TeamSolver 动态求解。
    if matched_spec then
        local plan, serr = team_solver.solve(matched_spec, {
            owned_servants = owned_s,
            servant_details = details,
        })
        if plan and #plan.servants > 0 then
            host.log("info", string.format("formation: 攻略「%s」固定档位缺人，TeamSolver 动态生成 %s (%d 骑, 礼装=%d)",
                tostring(guide.name), tostring(plan.route_id), #plan.servants, plan.mystic_code_id or 0))
            return {
                guide = guide,
                spec = matched_spec,
                team_plan = plan,
                tier = {
                    id = "solver_" .. tostring(plan.route_id),
                    label = plan.route_label,
                    servants = plan.servants,
                    support_servant_ids = plan.support_servant_ids,
                    mystic_code_id = plan.mystic_code_id,
                    no_support = plan.no_support,
                    no_revive = plan.no_revive,
                    formation_skip = matched_spec.formation_skip == true,
                },
            }
        elseif serr then
            host.log("warn", "formation: TeamSolver 求解失败: " .. tostring(serr))
        end
    end
    host.log("warn", string.format("formation: 攻略「%s」所有档位均缺可用从者（未持有或 1 级），回退常规编队", tostring(guide.name)))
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
        local ids = meta.servant_collection_ids
        if is_array_table(ids) then
            local arr = {}
            for i = 1, 6 do
                local v = tonumber(ids[i]) or 0
                arr[i] = v >= 0 and math.floor(v) or 0
            end
            payload.servant_ids = arr
        end
        if type(meta.support_slot) == "number" and meta.support_slot >= 0 and meta.support_slot <= 5 then
            payload.support_slot = math.floor(meta.support_slot)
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
    local text = ""
    local ok, lines = pcall(host.ocr_lines, M.FORMATION_ROI.cost)
    if ok and type(lines) == "table" and lines ~= json.null then
        local parts = {}
        for _, ln in ipairs(lines) do
            if type(ln) == "table" and ln ~= json.null and type(ln.text) == "string" then
                local t = trim(ln.text)
                if t ~= "" then parts[#parts + 1] = t end
            end
        end
        text = table.concat(parts, " ")
    end
    if text == "" then
        local raw = host.ocr_text(M.FORMATION_ROI.cost)
        if type(raw) == "string" then text = raw end
    end
    if type(text) ~= "string" or text == "" then
        host.log("warn", "formation: COST 区域 OCR 为空")
        return nil
    end
    local cleaned = text:gsub(",", "")
    local used_s, max_s = string.match(cleaned, "(%d+)%s*[/／|]%s*(%d+)")
    if not used_s then
        -- OCR 偶尔把斜杠识别成 7/1 或漏掉（如 124/112 -> 1247112 / 124112）：按数字串前后拆分。
        local digits = cleaned:gsub("%D", "")
        local n = #digits
        if n >= 4 then
            local half = math.floor(n / 2)
            if n % 2 == 0 then
                used_s = string.sub(digits, 1, half)
                max_s = string.sub(digits, half + 1)
            else
                used_s = string.sub(digits, 1, half)
                max_s = string.sub(digits, half + 2)
            end
        end
    end
    if not used_s or not max_s then
        host.log("warn", "formation: COST OCR 原文无法解析: [" .. tostring(text) .. "]")
        return nil
    end
    local used = tonumber(used_s)
    local max = tonumber(max_s)
    if not used or not max or max < 10 or max > 999 or used <= 0 or used > 999 then
        host.log("warn", string.format("formation: COST OCR 数值异常: [%s] -> %s/%s", tostring(text), tostring(used_s), tostring(max_s)))
        return nil
    end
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
    local nudges = 0
    local attempts = 0
    while attempts <= max_swipes do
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
            local cy = 720
            if type(loc.center) == "table" and type(loc.center.y) == "number" then
                cy = loc.center.y
            end
            if cy > 684 and nudges < 2 then
                -- 命中行贴近列表底部边缘（卡片被裁切，点击可能落到边缘无效区）：
                -- 轻轻上滑把目标行移入完整可见区域，再重新定位拿新帧 hitId。
                nudges = nudges + 1
                host.swipe(600 / 1280, 520 / 720, 600 / 1280, 420 / 720, 260)
                Svc.sleep(420)
                host.refresh()
            else
                local rc = Act.tap_detected(loc.hitId)
                if rc ~= 0 then
                    host.log("warn", "formation: 从者定位 tap_detected 失败 rc=" .. tostring(rc))
                    return false
                end
                Svc.sleep(900)
                return true
            end
        else
            attempts = attempts + 1
            if attempts > max_swipes then break end
            host.swipe(600 / 1280, 560 / 720, 600 / 1280, 240 / 720, 400, 120)
            Svc.sleep(500)
        end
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

--- 把 lineup 中已知的己方从者 ID 映射为游戏图鉴 collection_no，并把已选助战 collection_no 填入助战位。
--- 仅用于战斗身份缓存校准；未知 ID 留 0，战斗识别会继续按模板兜底。
local function build_lineup_collection_ids(lineup, support_collection_no)
    local map = load_owned_collection_map() or {}
    local ids = { 0, 0, 0, 0, 0, 0 }
    if type(lineup) ~= "table" or not is_array_table(lineup.slots) then return ids end
    for i = 1, math.min(6, #lineup.slots) do
        local s = lineup.slots[i]
        if type(s) == "table" then
            if s.support == true then
                if type(support_collection_no) == "number" and support_collection_no > 0 then
                    ids[i] = math.floor(support_collection_no)
                end
            elseif type(s.servant_id) == "string" and s.servant_id ~= "" then
                local c = map[s.servant_id]
                if type(c) == "number" and c > 0 then ids[i] = c end
            end
        end
    end
    return ids
end

local function settle_back_to_edit()
    for _ = 1, 4 do
        host.refresh()
        if M.on_formation_edit_page() then return true end
        Svc.sleep(300)
    end
    host.log("warn", "formation: 选人/礼装后未自动回到编队编辑页，尝试返回")
    tap_hit_named("summon/back", BTN_TH, M.FORMATION_ROI.back)
    Svc.sleep(700)
    host.refresh()
    return M.on_formation_edit_page()
end

local function load_equip_name_map()
    local ok, raw = pcall(host.read_data, "servant_inventory_equips.json")
    if not ok or type(raw) ~= "string" or raw == "" then return {} end
    local obj = json.decode(raw)
    if type(obj) ~= "table" or obj == json.null then return {} end
    local arr = obj.equips
    local map = {}
    if is_array_table(arr) then
        for _, item in ipairs(arr) do
            if type(item) == "table" and type(item.id) == "string" and type(item.name) == "string" then
                map[item.id] = item.name
            end
        end
    end
    return map
end

-- 通用礼装回退策略：COST 超限时优先卸下常见周回/QP/羁绊等非战斗礼装，其次从后援槽往前卸。
-- 不依赖攻略写死礼装 ID，任何账号只靠“已装备礼装 + 库存名称”就能回退到可提交状态。
local CE_DROP_FIRST_KEYWORDS = { "蒙娜丽莎", "芙尔摩斯", "午餐", "午茶", "豆沙公主", "学者" }
local function ce_drop_rank(name)
    local n = type(name) == "string" and name or ""
    for _, kw in ipairs(CE_DROP_FIRST_KEYWORDS) do
        if string.find(n, kw, 1, true) then return 0 end
    end
    return 1
end

local function sort_equip_drop_candidates(cands)
    for i = 2, #cands do
        local key = cands[i]
        local j = i - 1
        while j >= 1 and (cands[j].rank > key.rank
            or (cands[j].rank == key.rank and cands[j].slot < key.slot)) do
            cands[j + 1] = cands[j]
            j = j - 1
        end
        cands[j + 1] = key
    end
end

--- 将指定 lineup 写入游戏对应编队栏（仅在编辑页有识别证据时提交，失败回滚）。
--- 成功返回 true, collection_ids（6 槽位，0=未知）。
function M.apply_lineup(game_slot, lineup, support_collection_no)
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
    local cur_equips = {}
    if type(cur) == "table" and cur.ok == true and is_array_table(cur.slots) then
        for si = 1, 6 do
            local cs = cur.slots[si]
            if type(cs) == "table" and type(cs.equip_id) == "string" then
                cur_equips[si] = cs.equip_id
            else
                cur_equips[si] = ""
            end
        end
    end
    local support_idx = detect_support_slot_index()
    local owned_slots = {}
    local template_support_idx = nil
    for i = 1, #lineup_slots do
        local s = lineup_slots[i]
        if type(s) == "table" and s.support == true then
            if template_support_idx == nil then template_support_idx = i - 1 end
        elseif type(s) == "table" then
            owned_slots[#owned_slots + 1] = s
        end
    end
    if support_idx == nil then support_idx = template_support_idx end
    -- 按实际助战/固定 NPC 槽位动态铺开己方从者：支持位保留原样，其余 5 槽按顺序写入。
    local effective_slots = {}
    local oi = 1
    for i = 0, 5 do
        if support_idx ~= nil and i == support_idx then
            effective_slots[#effective_slots + 1] = { servant_id = "", equip_id = "", support = true }
        else
            local s = owned_slots[oi]
            if type(s) == "table" then
                effective_slots[#effective_slots + 1] = s
            else
                effective_slots[#effective_slots + 1] = { servant_id = "", equip_id = "", support = false }
            end
            oi = oi + 1
        end
    end

    local i = 0
    while i < #SERVANT_SLOTS and i < #effective_slots do
        if Svc.cancelled() ~= 0 then break end
        local want = effective_slots[i + 1]
        if type(want) == "table" and not want.support then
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
                if not settle_back_to_edit() then
                    host.log("error", "formation: 选人后未回到编队编辑页，放弃提交")
                    abort_edit_safely()
                    return false
                end
            end
            local want_equip = type(want.equip_id) == "string" and want.equip_id or ""
            if want.equip_clear == true then
                if not have_equip_empty and have_equip ~= "" then
                    host.log("info", string.format("formation: 槽位 %d 按攻略显式清空礼装", i + 1))
                    if clear_equip_slot(EQUIP_SLOTS[i + 1]) then
                        cur_equips[i + 1] = ""
                    else
                        host.log("warn", string.format("formation: 槽位 %d 礼装清空失败，继续", i + 1))
                    end
                    if not settle_back_to_edit() then
                        host.log("error", "formation: 清空礼装后未回到编队编辑页，放弃提交")
                        abort_edit_safely()
                        return false
                    end
                end
            elseif want_equip ~= "" and want_equip ~= have_equip then
                if not have_equip_empty and have_equip ~= "" then
                    if clear_equip_slot(EQUIP_SLOTS[i + 1]) then cur_equips[i + 1] = "" end
                end
                if not tap_page_roi(EQUIP_SLOTS[i + 1], "礼装槽位 " .. tostring(i + 1)) then
                    abort_edit_safely()
                    return false
                end
                Svc.sleep(900)
                if not choose_equip_in_list(want_equip) then
                    host.log("warn", string.format("formation: 槽位 %d 礼装 %s 未找到，回退为空槽", i + 1, tostring(want_equip)))
                    cur_equips[i + 1] = ""
                else
                    cur_equips[i + 1] = want_equip
                end
                if not settle_back_to_edit() then
                    host.log("error", "formation: 选礼装后未回到编队编辑页，放弃提交")
                    abort_edit_safely()
                    return false
                end
            end
        end
        i = i + 1
    end

    if not settle_back_to_edit() then
        host.log("error", "formation: 最终提交前未处于编队编辑页，放弃提交")
        abort_edit_safely()
        return false
    end
    local function reload_cost()
        for attempt = 1, 3 do
            local c = read_cost()
            if c then return c end
            if attempt < 3 then
                Svc.sleep(300)
                host.refresh()
            end
        end
        return nil
    end
    local cost = reload_cost()
    if not cost then
        host.log("error", "formation: 最终 COST 读取失败，放弃提交")
        abort_edit_safely()
        return false
    end
    if cost.used > cost.max then
        local name_map = load_equip_name_map()
        local cands = {}
        for si = 1, 6 do
            local is_support_slot = support_idx ~= nil and (si - 1) == support_idx
            local eid = cur_equips[si] or ""
            if not is_support_slot and eid ~= "" then
                local nm = name_map[eid]
                cands[#cands + 1] = {
                    slot = si,
                    eid = eid,
                    name = nm or "",
                    rank = ce_drop_rank(nm),
                }
            end
        end
        sort_equip_drop_candidates(cands)
        for _, cand in ipairs(cands) do
            if Svc.cancelled() ~= 0 then break end
            if cost.used <= cost.max then break end
            host.log("info", string.format(
                "formation: COST 超限(%d/%d)，回退卸下槽位 %d 礼装「%s」(%s) 以适配 COST",
                cost.used, cost.max, cand.slot, cand.name ~= "" and cand.name or "未知", tostring(cand.eid)))
            if clear_equip_slot(EQUIP_SLOTS[cand.slot]) then
                cur_equips[cand.slot] = ""
                if not settle_back_to_edit() then
                    host.log("error", "formation: 卸礼装后未回到编队编辑页，放弃提交")
                    abort_edit_safely()
                    return false
                end
                cost = reload_cost()
                if not cost then
                    host.log("error", "formation: 卸礼装后 COST 读取失败，放弃提交")
                    abort_edit_safely()
                    return false
                end
                if cost.used <= cost.max then
                    host.log("info", string.format("formation: 礼装回退完成，当前 COST %d/%d", cost.used, cost.max))
                end
            else
                host.log("warn", string.format("formation: 槽位 %d 礼装卸下失败，跳过", cand.slot))
            end
        end
    end
    if not cost or cost.used > cost.max then
        host.log("error", string.format("formation: 最终 COST 仍超限或无法读取（%s），放弃提交",
            cost and string.format("%d/%d", cost.used, cost.max) or "OCR失败"))
        abort_edit_safely()
        return false
    end
    if not tap_hit_named("bond_fill/formation_confirm", BTN_TH, M.FORMATION_ROI.decide_btn) then
        abort_edit_safely()
        return false
    end
    if not wait_formation_confirm_page(4000) then
        host.log("warn", "formation: 确认编队后等待队伍确认页超时（按当前画面处理）")
    end
    local ids = build_lineup_collection_ids({ slots = effective_slots }, support_collection_no)
    return true, ids, (support_idx ~= nil and support_idx or 2)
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
    if not wait_formation_confirm_page(4000) then
        host.log("warn", "formation: 自动编成后等待队伍确认页超时（按当前画面处理）")
    end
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

local function apply_guide_tier(tier, support_collection_no)
    local owned_e = load_owned_ids("servant_inventory_equips.json", "equips")
    local servants = is_array_table(tier.servants) and tier.servants or {}
    local has_equips = is_array_table(tier.equips)
    local equips = has_equips and tier.equips or {}
    local slots = {}
    local ri = 0
    for i = 0, 5 do
        if i == 2 then
            slots[#slots + 1] = { servant_id = "", equip_id = "", support = true }
        else
            local sid_v = servants[ri + 1]
            local sid = type(sid_v) == "string" and sid_v or ""
            local entry = { servant_id = sid, equip_id = "", support = false }
            if has_equips then
                local raw_v = equips[ri + 1]
                local resolved = ""
                local explicitly_empty = false
                if type(raw_v) == "string" then
                    if raw_v == "" then
                        explicitly_empty = true
                    elseif owned_e == nil or owned_e[raw_v] then
                        resolved = raw_v
                    else
                        -- 攻略指定礼装但账号未持有：通用回退为保留当前礼装（不阻断战斗编队）。
                        host.log("info", string.format(
                            "formation: 攻略槽位 %d 指定礼装 %s 未持有，回退保留当前礼装", i + 1, tostring(raw_v)))
                    end
                elseif is_array_table(raw_v) then
                    for _, cand in ipairs(raw_v) do
                        if type(cand) == "string" and cand ~= "" and (owned_e == nil or owned_e[cand]) then
                            resolved = cand
                            break
                        end
                    end
                    if resolved == "" then explicitly_empty = true end
                else
                    explicitly_empty = true
                end
                if explicitly_empty then entry.equip_clear = true end
                entry.equip_id = resolved
            end
            slots[#slots + 1] = entry
            ri = ri + 1
        end
    end
    local ok, collection_ids, support_idx = M.apply_lineup(M.SMART_SLOT, { slot = M.SMART_SLOT, name = "guide:" .. tostring(tier.id), slots = slots }, support_collection_no)
    if not ok then
        return false
    end
    try_ensure_mystic_code(tier.mystic_code_id)
    M.cache_current_formation_profile(false, {
        formation_slot = M.SMART_SLOT,
        expected_mystic_code_id = expected_mystic_code_of(tier),
        servant_collection_ids = collection_ids,
        support_slot = type(support_idx) == "number" and support_idx or 2,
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
        local ok, collection_ids, support_idx
        if entry and has_configured_servant(entry) then
            ok, collection_ids, support_idx = M.apply_lineup(slot, entry, opts.support_collection_no)
        else
            ok = M.switch_game_team_tab(slot)
        end
        if not ok then return false end
        try_ensure_mystic_code(entry and entry.mystic_code_id or nil)
        M.cache_current_formation_profile(false, {
            formation_slot = slot,
            expected_mystic_code_id = expected_mystic_code_of(entry),
            servant_collection_ids = collection_ids,
            support_slot = collection_ids and (type(support_idx) == "number" and support_idx or 2) or nil,
        })
        return true
    end

    -- smart / auto：优先攻略梯度编队（按库存逐级降级）→ 攻略平铺推荐 → 回退指定槽 → 可选自动编成
    local levels = load_servant_level_map()
    if mode == "smart" then
        local tiers = coalesce(opts.formation_tiers, nil)
        if type(tiers) == "table" and #tiers > 0 then
            local owned_s = load_owned_ids("servant_inventory.json", "servants")
            if owned_s then
                for _, tier in ipairs(tiers) do
                    if type(tier) == "table" and type(tier.servants) == "table"
                        and all_servants_usable(tier.servants, owned_s, levels) then
                        local label = tier.label
                        if label == nil or label == json.null then label = tier.id end
                        host.log("info", string.format(
                            "formation: 按内置攻略梯度 %s 组队（%s）", tostring(tier.id), tostring(label)))
                        if apply_guide_tier(tier, opts.support_collection_no) then return true end
                        host.log("error", "formation: 攻略梯度编队写入失败，停机保留现场（不回退旧编队）")
                        return false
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
                    if id ~= nil and id ~= "" and id ~= json.null and not servant_usable(id, owned_s, levels) then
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
                local smart_ok, smart_ids, smart_support_idx = M.apply_lineup(M.SMART_SLOT, { slot = M.SMART_SLOT, name = "smart", slots = slots }, opts.support_collection_no)
                if smart_ok then
                    M.cache_current_formation_profile(false, {
                        formation_slot = M.SMART_SLOT,
                        servant_collection_ids = smart_ids,
                        support_slot = type(smart_support_idx) == "number" and smart_support_idx or 2,
                    })
                    return true
                end
            end
        end
    end

    if mode == "smart" or mode == "auto" then
        -- 智能编队默认统一使用队伍 10（M.SMART_SLOT），不静默回落到指定编队 1。
        if M.switch_game_team_tab(M.SMART_SLOT) then
            local smart_entry = find_formation_entry(cfg, M.SMART_SLOT)
            host.log("info", "formation: 智能编队未命中关卡梯度，切换至队伍 10 继续（不回落编队 1）")
            try_ensure_mystic_code(smart_entry and smart_entry.mystic_code_id or nil)
            M.cache_current_formation_profile(false, {
                formation_slot = M.SMART_SLOT,
                expected_mystic_code_id = expected_mystic_code_of(smart_entry),
            })
            return true
        end
    end
    if cfg and mode ~= "smart" then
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
