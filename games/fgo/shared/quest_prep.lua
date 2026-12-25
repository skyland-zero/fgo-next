-- FGO 通用战前准备 + 战斗交接（Lua 版，平移 flows/_shared/quest_prep.ts）。
-- 职责：AP/苹果弹窗 → 助战选择（fgo.support-locate）→ 编队准备（shared.formation）→
--       点开战确认 → 调用纯净的 Zig 热循环 fgo.battle-once，抵达结算页立即返回（不结算）。
-- 点击纪律：全部点击基于同帧识别证据（Act.tap_detected / host.tap_roi(同帧 tok, 局部 ROI)），缺证据 fail-closed。

local host = require("shared.host")
local json = require("shared.json")
local bh = require("shared.battle_host")
local formation = require("shared.formation")
local popup = require("shared.popup")
local screen = require("shared.screen")
local settle = require("shared.settle")
local quest_specs = require("shared.quest_specs")

local M = {}

-- 与 Zig detect.isApEmpty/isNoFriend 同款小 ROI：避免对全屏跑 SQDIFF 产生大块 OpenCV 临时缓冲。
local AP_EMPTY_ROI = { x = 522, y = 582, w = 236, h = 70 }
local NO_FRIEND_ROI = { x = 245, y = 362, w = 29, h = 30 }
local SUPPORT_HEADER_ROI = { x = 900, y = 0, w = 380, h = 95 }
local SUPPORT_HEADER_ALT_ROI = { x = 0, y = 0, w = 450, h = 120 }
local SUPPORT_REFRESH_ROI = { x = 897, y = 111, w = 60, h = 40 }
local START_RECT = { x = 1000, y = 580, w = 280, h = 140 }
local ATTACK_ROI = { x = 1155, y = 635, w = 55, h = 47 }
local APPLE_CONFIRM_ROI = { x = 851, y = 548, w = 80, h = 50 }
local APPLE_BLUE_ROI = { x = 979, y = 478, w = 70, h = 44 }
local APPLE_NONE_ROI = { x = 595, y = 604, w = 90, h = 50 }
local APPLE_PTS = {
    { x = 867, y = 292, w = 80, h = 50 }, -- 金苹果 0
    { x = 835, y = 415, w = 80, h = 50 }, -- 银苹果 1
    { x = 761, y = 548, w = 80, h = 50 }, -- 铜苹果 2
    { x = 835, y = 415, w = 80, h = 50 }, -- 蓝苹果 3
    { x = 867, y = 292, w = 80, h = 50 }, -- 彩苹果 4（仅显式 apple_kind=4）
}
local TAB_X = { 150, 211, 272, 332, 393, 454, 515, 575, 636, 698 }
local TAB_Y = 130
local CASTER_RESTRICTION_ROI = { x = 150, y = 0, w = 330, h = 95 }

local warned_match = {}

local function warn_match(name, err)
    local key = tostring(name) .. "|" .. tostring(err)
    if warned_match[key] then return end
    warned_match[key] = true
    host.log("warn", "quest_prep: match " .. tostring(name) .. " 失败: " .. tostring(err))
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
        host.log("warn", "quest_prep: tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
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

local function to_number(v, def)
    if type(v) == "number" then
        if v == v and v ~= math.huge and v ~= -math.huge then return v end
        return def
    end
    if type(v) == "string" then
        local n = tonumber(v)
        if n and n == n and n ~= math.huge and n ~= -math.huge then return n end
    end
    return def
end

--- 调用 native 只读查询；返回 result 或 nil, err（不抛出）。
local function call_native(task_id, args)
    local ok, res, err = pcall(host.call_native, task_id, args)
    if not ok then return nil, tostring(res) end
    if err then return nil, err end
    return res, nil
end

local function battle_result(outcome, apples_left, forced_npc, guide_id, no_revive, telemetry, support_collection_no)
    return {
        outcome = outcome,
        apples_left = apples_left,
        forced_npc = forced_npc,
        guide_id = guide_id,
        no_revive = no_revive == true,
        telemetry = telemetry,
        support_collection_no = tonumber(support_collection_no) or 0,
    }
end

-- ---------------------------------------------------------------- 页面判定

local function find_support_evidence()
    local hit = match_hit("support/header_select", 0.05, SUPPORT_HEADER_ROI)
    if hit then return hit end
    return match_hit("support/header_select", 0.05, SUPPORT_HEADER_ALT_ROI)
end

--- 助战选择页判定（供其他流程复用，避免各自写不同 ROI/阈值误判）。
function M.is_support_page()
    -- 主界面「终端」与队伍确认页顶部「队伍确认」会被 support/header_select 误命中（实机 0.054~0.074 < 0.08）；
    -- 收紧到 0.05 并先排除主界面/编队确认页。
    if screen.is_main_interface() or formation.on_formation_confirm_page() then return false end
    return find_support_evidence() ~= nil
end

--- 战斗页判定（供其他流程复用）。
function M.is_battle_page()
    return match_hit("attack", 0.05, ATTACK_ROI) ~= nil
end

--- 已进入战斗运行态：主战斗页或选卡/回合开始帧（中断续跑时可直接交战斗引擎接管）。
local function is_battle_live()
    return M.is_battle_page() or bh.are_command_cards_visible() or bh.is_turn_begin()
end

local function find_ap_empty()
    return match_hit("apempty", 0.08, AP_EMPTY_ROI)
end

local function is_ap_empty_popup()
    return find_ap_empty() ~= nil
end

local function find_no_friend()
    return match_hit("nofriend", 0.08, NO_FRIEND_ROI)
end

-- ---------------------------------------------------------------- 证据绑定点击

--- AP 弹窗内点击：以同帧 apempty 命中 token 绑定证据。
local function tap_ap_roi(roi, what)
    local ev = find_ap_empty()
    if not ev or ev.tok == nil then
        host.log("warn", "quest_prep: 缺少 AP 弹窗同帧证据，拒绝点击" .. tostring(what))
        return false
    end
    local ok, err = host.tap_roi(ev.tok, roi)
    if not ok then
        host.log("warn", "quest_prep: tap_roi 失败(" .. tostring(what) .. "): " .. tostring(err))
        return false
    end
    return true
end

--- 无好友提示页刷新助战：以同帧 nofriend 命中 token 绑定证据（点击区域为右上刷新按钮）。
local function tap_no_friend_refresh()
    local ev = find_no_friend()
    if not ev or ev.tok == nil then
        host.log("warn", "quest_prep: 缺少无好友提示同帧证据，拒绝刷新助战")
        return false
    end
    local ok, err = host.tap_roi(ev.tok, SUPPORT_REFRESH_ROI)
    if not ok then
        host.log("warn", "quest_prep: 刷新助战 tap_roi 失败: " .. tostring(err))
        return false
    end
    return true
end

--- 助战页刷新列表：以同帧 support/header_select 命中 token 绑定点击区域。
local function tap_support_refresh()
    local ev = find_support_evidence()
    if not ev or ev.tok == nil then
        host.log("warn", "quest_prep: 缺少助战页同帧证据，拒绝刷新列表")
        return false
    end
    local ok, err = host.tap_roi(ev.tok, SUPPORT_REFRESH_ROI)
    if not ok then
        host.log("warn", "quest_prep: 刷新列表 tap_roi 失败: " .. tostring(err))
        return false
    end
    return true
end

local SUPPORT_REFRESH_TITLE_ROI = { x = 520, y = 105, w = 260, h = 60 }
local SUPPORT_REFRESH_BODY_ROI = { x = 340, y = 280, w = 600, h = 120 }
local SUPPORT_REFRESH_CONFIRM_ROI = { x = 756, y = 535, w = 144, h = 49 }
local SUPPORT_REFRESH_CLOSE_ROI = { x = 500, y = 515, w = 290, h = 70 }

local function ocr_lines_joined(roi)
    local parts = {}
    local ok, lines = pcall(host.ocr_lines, roi)
    if ok and type(lines) == "table" and lines ~= json.null then
        for _, ln in ipairs(lines) do
            if type(ln) == "table" and ln ~= json.null and type(ln.text) == "string" then
                local t = trim(ln.text)
                if t ~= "" then parts[#parts + 1] = t end
            end
        end
    end
    if #parts > 0 then return table.concat(parts, " ") end
    local ok2, raw = pcall(host.ocr_text, roi)
    if ok2 and type(raw) == "string" then return raw end
    return ""
end

--- 刷新助战列表会弹出「列表更新 / 将更新…成员列表 / 是否确认执行？」确认框，需点「是」才会真正刷新。
--- 仅用弹窗专属标题+正文窄 ROI 双证据，避免把页面右上「列表更新」按钮/助战卡片文案误判成弹窗。
local function find_support_refresh_confirm()
    local title = ocr_lines_joined(SUPPORT_REFRESH_TITLE_ROI)
    if string.find(title, "列表更新", 1, true) == nil then return nil end
    local body = ocr_lines_joined(SUPPORT_REFRESH_BODY_ROI)
    local body_hit = string.find(body, "是否确认", 1, true) ~= nil
        or string.find(body, "成员列表", 1, true) ~= nil
        or string.find(body, "确认执行", 1, true) ~= nil
    if not body_hit then return nil end
    return match_hit("battle/是", 0.08, SUPPORT_REFRESH_CONFIRM_ROI)
end

--- 刷新过于频繁时游戏弹出「列表更新无法连续进行操作，请稍后再次尝试」提示（非确认框）。
local function is_support_refresh_cooldown_dialog()
    local title = ocr_lines_joined(SUPPORT_REFRESH_TITLE_ROI)
    if string.find(title, "列表更新", 1, true) == nil then return false end
    local body = ocr_lines_joined(SUPPORT_REFRESH_BODY_ROI)
    return string.find(body, "无法连续", 1, true) ~= nil
        or string.find(body, "请稍后", 1, true) ~= nil
        or string.find(body, "再度进行", 1, true) ~= nil
end

local function eat_apple(apple_kind)
    local n = to_number(apple_kind, 0)
    local k = math.max(0, math.min(4, trunc(n)))
    if k == 3 then
        if not tap_ap_roi(APPLE_BLUE_ROI, "蓝苹果") then return false end
        Svc.sleep(200)
    end
    if not tap_ap_roi(APPLE_PTS[k + 1], "苹果选项 " .. tostring(k)) then return false end
    Svc.sleep(200)
    if not tap_ap_roi(APPLE_CONFIRM_ROI, "苹果确认") then return false end
    Svc.sleep(450)
    host.log("warn", "quest_prep: 已按配置消耗苹果 (kind=" .. tostring(k) .. ")")
    return true
end

--- 切换助战栏：以同帧 support/header_select 命中 token 绑定证据。
local function switch_support_tab(tab_idx)
    if type(tab_idx) ~= "number" then return true end
    if tab_idx < 0 or tab_idx >= #TAB_X then return true end
    local x = TAB_X[tab_idx + 1]
    local roi = { x = x - 24, y = TAB_Y - 14, w = 48, h = 28 }
    local ev = find_support_evidence()
    if not ev or ev.tok == nil then
        host.log("warn", "quest_prep: 缺少助战页同帧证据，拒绝切换助战栏 " .. tostring(tab_idx))
        return false
    end
    local ok, err = host.tap_roi(ev.tok, roi)
    if not ok then
        host.log("warn", "quest_prep: 切换助战栏 tap_roi 失败: " .. tostring(err))
        return false
    end
    Svc.sleep(450)
    host.refresh()
    return true
end

local function tap_native_hit(hit_id)
    local rc = Act.tap_detected(hit_id)
    if rc ~= 0 then
        host.log("warn", "quest_prep: 助战 tap_detected 失败 rc=" .. tostring(rc))
        return false
    end
    return true
end

-- ---------------------------------------------------------------- 助战选择

local function is_exact_support_match(resp, want_servant, want_equip, force_npc)
    if not resp or resp.found ~= true or type(resp.hitId) ~= "number" then return false end
    local kind = resp.kind
    if force_npc then
        return kind == "npc" or kind == "guest_npc" or kind == "template"
    end
    -- 指定助战目标时绝不接受剧情客将/NPC 兜底，否则会静默借错人导致主线机制失败。
    if want_servant or want_equip then
        if kind == "servant_equip" then return true end
        if want_servant and not want_equip and kind == "servant_id" then return true end
        if not want_servant and want_equip and kind == "equip_id" then return true end
        return false
    end
    if kind == "npc" or kind == "guest_npc" or kind == "template" then return true end
    return false
end

local function support_locate_payload(opts, effective_servant_id, effective_equip_id, force_npc)
    local tpl = opts.support_template
    if tpl == nil or tpl == json.null then tpl = "" end
    if type(tpl) ~= "string" then tpl = tostring(tpl) end
    return {
        template = tpl,
        servant_id = effective_servant_id,
        equip_id = effective_equip_id,
        force_npc = force_npc == true,
        reuse_frame = true,
    }
end

local function manual_fallback_rank(resp)
    if resp.kind == "servant_equip" then return 3 end
    if resp.servant_match == true or resp.kind == "servant_id" then return 2 end
    if resp.equip_match == true or resp.kind == "equip_id" then return 1 end
    return 0
end

local function pick_support_once(opts, effective_servant_id, effective_equip_id, force_npc)
    local want_servant = effective_servant_id > 0
    local want_equip = type(effective_equip_id) == "string" and #effective_equip_id > 0
    local want_manual = want_servant or want_equip
    local payload = support_locate_payload(opts, effective_servant_id, effective_equip_id, force_npc)

    local first, first_err = call_native("fgo.support-locate", payload)
    if first_err then
        host.log("error", "quest_prep: fgo.support-locate 调用失败: " .. tostring(first_err))
        return { picked = false, forced_npc = false, failed = true }
    end
    if type(first) ~= "table" or first == json.null then
        return { picked = false, forced_npc = false }
    end
    if is_exact_support_match(first, want_servant, want_equip, force_npc) then
        local suffix = ""
        if type(first.name) == "string" and first.name ~= "" then
            suffix = suffix .. " (" .. first.name .. ")"
        end
        if type(first.ce_name) == "string" and first.ce_name ~= "" then
            suffix = suffix .. " + " .. first.ce_name
        end
        host.log("info", "quest_prep: 助战命中 " .. tostring(first.kind) .. suffix)
        if not tap_native_hit(first.hitId) then
            return { picked = false, forced_npc = false, failed = true }
        end
        Svc.sleep(300)
        return {
            picked = true,
            forced_npc = first.kind == "npc" or first.kind == "guest_npc",
            collection_no = tonumber(first.collection_no) or 0,
            name = type(first.name) == "string" and first.name or "",
        }
    end
    -- 指定目标时即使当前帧 has_ref=false 也继续切换职阶栏搜索；刷新由外层有界控制。
    if not want_manual and first.has_ref ~= true then return { picked = false, forced_npc = false } end

    local active_tab = first.active_tab
    if active_tab == json.null then active_tab = nil end
    local tabs = {}
    if type(first.preferred_tabs) == "table" and first.preferred_tabs ~= json.null
        and #first.preferred_tabs > 0 then
        tabs = first.preferred_tabs
    else
        tabs = { active_tab == nil and 0 or active_tab }
    end
    local best_rank = -1
    local best_score = -1
    local best_tab = nil
    local best_hit = nil
    if first.found == true then
        best_rank = manual_fallback_rank(first)
        best_score = type(first.score) == "number" and first.score or -1
        best_tab = active_tab
        best_hit = first.hitId
    end

    for ti = 0, #tabs - 1 do
        if Svc.cancelled() ~= 0 then break end
        local tab = tabs[ti + 1]
        if tab == json.null then tab = 0 end
        if ti > 0 or tab ~= active_tab then
            if not switch_support_tab(tab) then
                return { picked = false, forced_npc = false, failed = true }
            end
        end
        -- 目标职阶栏优先多翻几页（好友列表按登录顺序，含多名 EXTRA 好友时目标可能在第二页之后）；
        -- 其余栏位只做有限扫描，避免助战页停留过久。
        local max_swipes = 0
        if ti == 0 then
            max_swipes = 5
        elseif ti == 1 then
            max_swipes = 2
        end
        for sw = 0, max_swipes do
            if Svc.cancelled() ~= 0 then break end
            local resp, rerr = call_native("fgo.support-locate", payload)
            if rerr then
                host.log("error", "quest_prep: fgo.support-locate 调用失败: " .. tostring(rerr))
                return { picked = false, forced_npc = false, failed = true }
            end
            if type(resp) == "table" and resp ~= json.null
                and resp.found == true and type(resp.hitId) == "number" then
                if is_exact_support_match(resp, want_servant, want_equip, force_npc) then
                    local suffix = ""
                    if type(resp.name) == "string" and resp.name ~= "" then
                        suffix = suffix .. " (" .. resp.name .. ")"
                    end
                    if type(resp.ce_name) == "string" and resp.ce_name ~= "" then
                        suffix = suffix .. " + " .. resp.ce_name
                    end
                    host.log("info", "quest_prep: 助战定向命中 " .. tostring(resp.kind) .. suffix)
                    if not tap_native_hit(resp.hitId) then
                        return { picked = false, forced_npc = false, failed = true }
                    end
                    Svc.sleep(300)
                    return {
                        picked = true,
                        forced_npc = resp.kind == "npc" or resp.kind == "guest_npc",
                        collection_no = tonumber(resp.collection_no) or 0,
                        name = type(resp.name) == "string" and resp.name or "",
                    }
                end
                if not want_manual and type(resp.score) == "number" and resp.score >= 165 then
                    local nm = resp.name
                    if nm == nil or nm == json.null then nm = resp.kind end
                    host.log("info", "quest_prep: 智能助战命中「" .. tostring(nm) .. "」分=" .. tostring(resp.score))
                    if not tap_native_hit(resp.hitId) then
                        return { picked = false, forced_npc = false, failed = true }
                    end
                    Svc.sleep(300)
                    return {
                        picked = true,
                        forced_npc = false,
                        collection_no = tonumber(resp.collection_no) or 0,
                        name = type(resp.name) == "string" and resp.name or "",
                    }
                end
                local rank = manual_fallback_rank(resp)
                local rscore = type(resp.score) == "number" and resp.score or 0
                if rank > best_rank or (rank == best_rank and rscore > best_score) then
                    best_rank = rank
                    best_score = rscore
                    best_tab = tab
                    best_hit = resp.hitId
                end
            end
            if sw < max_swipes then
                host.swipe(640 / 1280, 560 / 720, 640 / 1280, 216 / 720, 280)
                Svc.sleep(520)
                host.refresh()
            end
        end
    end

    -- 切回最佳 tab 重扫当前帧并点击新鲜 hitId（绝不点击过期坐标）
    if best_tab ~= nil then
        if not switch_support_tab(best_tab) then
            return { picked = false, forced_npc = false, failed = true }
        end
        local live, lerr = call_native("fgo.support-locate", payload)
        if lerr then
            host.log("error", "quest_prep: fgo.support-locate 调用失败: " .. tostring(lerr))
            return { picked = false, forced_npc = false, failed = true }
        end
        if type(live) == "table" and live ~= json.null
            and live.found == true and type(live.hitId) == "number" then
            local nm = live.name
            if nm == nil or nm == json.null then nm = live.kind end
            local ce = ""
            if type(live.ce_name) == "string" and live.ce_name ~= "" then
                ce = " + " .. live.ce_name
            end
            host.log("info", "quest_prep: " .. (want_manual and "助战降级择优" or "择优助战")
                .. "「" .. tostring(nm) .. "」" .. ce .. " 分=" .. tostring(live.score))
            if not tap_native_hit(live.hitId) then
                return { picked = false, forced_npc = false, failed = true }
            end
            Svc.sleep(300)
            return {
                picked = true,
                forced_npc = live.kind == "npc" or live.kind == "guest_npc",
                collection_no = tonumber(live.collection_no) or 0,
                name = type(live.name) == "string" and live.name or "",
            }
        end
    end
    if type(best_hit) == "number" then
        local fallback, ferr = call_native("fgo.support-locate", payload)
        if ferr then
            host.log("error", "quest_prep: fgo.support-locate 调用失败: " .. tostring(ferr))
            return { picked = false, forced_npc = false, failed = true }
        end
        if type(fallback) == "table" and fallback ~= json.null
            and fallback.found == true and type(fallback.hitId) == "number" then
            if not tap_native_hit(fallback.hitId) then
                return { picked = false, forced_npc = false, failed = true }
            end
            Svc.sleep(300)
            return {
                picked = true,
                forced_npc = fallback.kind == "npc" or fallback.kind == "guest_npc",
                collection_no = tonumber(fallback.collection_no) or 0,
                name = type(fallback.name) == "string" and fallback.name or "",
            }
        end
    end
    return { picked = false, forced_npc = false }
end

-- ---------------------------------------------------------------- 主循环

--- 仅执行当前战斗画面的一场 `fgo.battle-once` 热循环（不包含助战/编队/开战确认）。
--- opts 与 run_quest_battle 同名字段（snake_case）；forced_npc 可由调用方显式覆盖。
--- 返回 "won" | "failed" | "cancelled"。
function M.run_battle_only(opts, forced_npc_override)
    opts = opts or {}
    local battle_args = {
        strategy = js_truthy(opts.strategy) and opts.strategy or "auto",
        max_turns = math.max(0, to_number(opts.max_turn, 0)),
        profile = js_truthy(opts.battle_profile) and opts.battle_profile or "fast",
        skip_story = opts.skip_story ~= false,
        forced_npc = forced_npc_override == true or opts.forced_npc == true,
    }
    if js_truthy(opts.quest_title) then battle_args.quest_title = opts.quest_title end
    if js_truthy(opts._active_guide_id) then
        local sp = quest_specs.get(opts._active_guide_id)
        battle_args.guide_id = (sp and sp.strategy_id) or opts._active_guide_id
    elseif js_truthy(opts.guide_id) then
        local sp = quest_specs.get(opts.guide_id)
        battle_args.guide_id = (sp and sp.strategy_id) or opts.guide_id
    end
    if js_truthy(opts.config) then battle_args.config = opts.config end
    if js_truthy(opts.plan) then battle_args.plan = opts.plan end
    if js_truthy(opts.preset) then battle_args.preset = opts.preset end
    if js_truthy(opts.skills) then battle_args.skills = opts.skills end
    if type(opts.timing) == "table" and opts.timing ~= json.null then
        battle_args.timing = opts.timing
    end
    if opts.skip_mc_probe == true then battle_args.skip_mc_probe = true end
    if type(opts.skip_mc_turns) == "table" and opts.skip_mc_turns ~= json.null then
        battle_args.skip_mc_turns = opts.skip_mc_turns
    end
    if type(opts.pruned_skills) == "table" and opts.pruned_skills ~= json.null then
        battle_args.pruned_skills = opts.pruned_skills
    end
    if type(opts.plan_data) == "table" and opts.plan_data ~= json.null then
        battle_args.plan_data = opts.plan_data
    end

    opts._last_telemetry = nil
    if opts.collect_telemetry == true then
        local res, cerr = call_native("fgo.battle-once-telemetry", battle_args)
        if cerr or type(res) ~= "table" then
            host.log("warn", "quest_prep: fgo.battle-once-telemetry 调用失败: " .. tostring(cerr or "bad_resp"))
            if Svc.cancelled() ~= 0 then return "cancelled" end
            return "failed"
        end
        if type(res.telemetry) == "table" and res.telemetry ~= json.null then
            opts._last_telemetry = res.telemetry
        end
        if res.won ~= true then
            if res.outcome == "cancelled" or Svc.cancelled() ~= 0 then return "cancelled" end
            return "failed"
        end
    else
        local args_json = json.encode(battle_args)
        local pok, run_ok, run_err = pcall(host.run_native, "fgo.battle-once", args_json)
        if not pok or run_ok ~= true then
            local why = pok and run_err or run_ok
            host.log("error", "quest_prep: fgo.battle-once 失败: " .. tostring(why))
            if Svc.cancelled() ~= 0 then return "cancelled" end
            return "failed"
        end
    end
    if type(opts._active_guide_id) == "string" and opts._active_guide_id ~= "" then
        local okm, merr = pcall(formation.mark_guide_cleared, opts._active_guide_id)
        if not okm then
            host.log("debug", "quest_prep: 记录通关攻略进度异常: " .. tostring(merr))
        end
    end
    return "won"
end

--- 执行完整「战前准备 → 纯战斗热循环 fgo.battle-once」：
--- 到达结算页立即返回，交由调用方走 settle.advance_settlement。
--- opts（snake_case）：quest_title, strategy, battle_profile, max_turn, skip_story, config, plan,
---   preset, skills, apples, apple_kind, support_template, support_servant_id, support_equip_id,
---   force_npc, max_refresh, timeout_ms, formation_mode, formation_id, formation_fallback_auto,
---   formation_fallback_builtin, recommended_servants, recommended_equips, formation_tiers,
---   formation_skip, before_battle_start（Lua 函数，返回 bool；返回 false 停机保留现场）。
--- 返回 { outcome = "won"|"ap_empty"|"failed"|"cancelled", apples_left = number, forced_npc = bool }。
function M.run_quest_battle(opts)
    opts = opts or {}
    local timeout_raw = opts.timeout_ms
    local timeout_ms = 90000
    if type(timeout_raw) == "number" then
        if timeout_raw > 0 and timeout_raw == timeout_raw and timeout_raw ~= math.huge then
            timeout_ms = timeout_raw
        end
    elseif type(timeout_raw) == "string" then
        local n = tonumber(timeout_raw)
        if n and n > 0 and n == n and n ~= math.huge then timeout_ms = n end
    end
    local apples_left = math.max(0, to_number(opts.apples, 0))
    -- 助战列表刷新统一上限：默认最多 5 次（含无好友提示页刷新），达到上限仍无合适助战即停机保留现场。
    local max_refresh = math.max(0, to_number(opts.max_refresh, 5))
    local refreshes = 0
    local forced_npc = opts.force_npc == true
    local force_npc_enabled = forced_npc
    local selected_support_collection_no = 0
    local formation_applied = false
    local before_battle_done = false
    local begin_taps = 0
    local support_refresh_until = 0
    local support_cooldown_until = 0
    local deadline = Svc.now_ms() + timeout_ms

    local support_override = js_truthy(opts.support_servant_id)
    local effective_support_servant_id = to_number(opts.support_servant_id, 0)
    local support_target_ids = {}
    local function add_support_target(raw)
        local n = tonumber(raw) or 0
        if n <= 0 then return end
        n = math.floor(n)
        for _, x in ipairs(support_target_ids) do
            if x == n then return end
        end
        support_target_ids[#support_target_ids + 1] = n
    end
    if effective_support_servant_id > 0 then add_support_target(effective_support_servant_id) end
    local es_raw = opts.support_equip_id
    if es_raw == json.null then es_raw = nil end
    local effective_support_equip_id = type(es_raw) == "string" and trim(es_raw) or ""
    -- 编制限制提示仅显示在助战选择页顶部，进入队伍确认页后会消失；在助战页缓存为战前攻略证据。
    local caster_restriction_seen = false
    local guide_force_npc = false
    local guide_no_support = false
    local guide_formation_skip = false
    local guide_no_revive = false
    local function apply_guide_support(tier)
        if support_override or js_truthy(opts.support_equip_id) or js_truthy(opts.support_template) then return end
        support_target_ids = {}
        local ids = type(tier) == "table" and tier.support_servant_ids or nil
        if type(ids) == "table" and ids ~= json.null then
            for _, v in ipairs(ids) do add_support_target(v) end
        end
        if type(tier) == "table" then add_support_target(tier.support_servant_id) end
        if #support_target_ids > 0 then
            effective_support_servant_id = support_target_ids[1]
            local shown = {}
            for _, v in ipairs(support_target_ids) do shown[#shown + 1] = tostring(v) end
            host.log("info", "quest_prep: 按内置攻略借指定助战主DPS servant_id=" .. table.concat(shown, "/"))
        end
    end
    -- 内置攻略编队（必须早于助战选择）：助战选择页在队伍确认页之前，先按关卡标题选定攻略档位，
    -- 才能按档位 support_servant_ids 定向借满配好友主 DPS（优先官方推荐，主 DPS 不要求自持）。
    local guide_tiers = opts.formation_tiers
    if guide_tiers == json.null then guide_tiers = nil end
    local active_guide_id = nil
    local opts_formation_mode = opts.formation_mode
    if opts_formation_mode == json.null then opts_formation_mode = nil end
    local formation_mode = opts_formation_mode
    if formation_mode == nil then formation_mode = "smart" end
    if guide_tiers == nil and formation_mode == "smart" then
        local pre = formation.select_guide_formation({ coalesce(opts.quest_title, "") })
        if pre then
            guide_tiers = pre.guide.tiers
            active_guide_id = pre.guide.id
            guide_force_npc = pre.guide.force_npc == true or pre.tier.force_npc == true
            guide_no_support = pre.guide.no_support == true or pre.tier.no_support == true
            guide_formation_skip = pre.guide.formation_skip == true or pre.tier.formation_skip == true
            guide_no_revive = pre.guide.no_revive == true or pre.tier.no_revive == true
                or (pre.spec ~= nil and pre.spec.no_revive == true)
                or quest_specs.is_no_revive(active_guide_id)
            if guide_force_npc then
                force_npc_enabled = true
                forced_npc = true
                host.log("info", "quest_prep: 攻略要求固定NPC/客将助战，跳过好友主DPS定向")
            elseif guide_no_support then
                host.log("info", "quest_prep: 攻略要求不可编入助战，跳过好友主DPS定向")
            else
                apply_guide_support(pre.tier)
            end
            host.log("info", "quest_prep: 命中内置攻略「" .. tostring(pre.guide.name) .. "」档位 "
                .. tostring(pre.tier.id) .. "，按攻略编队")
        end
    end
    if #support_target_ids == 0
        and effective_support_equip_id == ""
        and not js_truthy(opts.support_template)
        and not js_truthy(opts.force_npc)
        and not guide_force_npc
        and not guide_no_support
        and js_truthy(opts_formation_mode)
        and opts_formation_mode ~= "builtin" then
        local spec = formation.resolve_formation_support({
            mode = opts_formation_mode,
            formation_id = opts.formation_id,
        })
        if spec then
            effective_support_servant_id = tonumber(spec.servant_id) or 0
            effective_support_equip_id = type(spec.equip_id) == "string" and spec.equip_id or ""
            if effective_support_servant_id > 0 then add_support_target(effective_support_servant_id) end
            host.log("info", "quest_prep: 从编队读取助战配置 servant_id=" .. tostring(effective_support_servant_id)
                .. " equip_id=" .. (effective_support_equip_id ~= "" and effective_support_equip_id or "-"))
        end
    end

    local function is_non_settle()
        return M.is_support_page()
            or formation.on_formation_confirm_page()
            or formation.on_formation_edit_page()
            or formation.has_formation_dialog()
            or is_battle_live()
    end

    while Svc.cancelled() == 0 and Svc.now_ms() < deadline do
        host.refresh()
        local handled = false
        if is_battle_live() then
            break
        end
        if settle.is_settle_like(is_non_settle) then
            return battle_result("won", apples_left, forced_npc)
        end
        if is_ap_empty_popup() then
            if apples_left <= 0 then
                tap_ap_roi(APPLE_NONE_ROI, "关闭 AP 不足弹窗")
                Svc.sleep(350)
                return battle_result("ap_empty", apples_left, forced_npc)
            end
            local apple_kind = opts.apple_kind
            if apple_kind == nil or apple_kind == json.null then apple_kind = 0 end
            if not eat_apple(apple_kind) then
                return battle_result("failed", apples_left, forced_npc)
            end
            apples_left = apples_left - 1
            handled = true
        elseif find_no_friend() ~= nil then
            if refreshes >= max_refresh then
                host.log("error", "quest_prep: 助战刷新达到上限仍无好友，停机")
                return battle_result("failed", apples_left, forced_npc)
            end
            if not tap_no_friend_refresh() then
                return battle_result("failed", apples_left, forced_npc)
            end
            refreshes = refreshes + 1
            Svc.sleep(400)
            handled = true
        elseif M.is_support_page() then
            if guide_no_support and not force_npc_enabled then
                host.log("error", "quest_prep: 攻略要求不可编入助战但出现助战选择页，停机保留现场")
                return battle_result("failed", apples_left, forced_npc)
            end
            if not caster_restriction_seen
                and match_hit("story/formation_restriction_caster", 0.05, CASTER_RESTRICTION_ROI) ~= nil then
                caster_restriction_seen = true
                host.log("info", "quest_prep: 识别到「编制限制：只可编入魔术师」")
            end
            if Svc.now_ms() < support_refresh_until then
                -- 刚确认刷新列表：等待刷新动画/列表重载完成，期间不重复点确认也不点刷新。
                Svc.sleep(300)
                handled = true
            elseif Svc.now_ms() < support_cooldown_until then
                -- 触发列表刷新冷却：关闭提示后等待冷却结束再继续扫描/刷新。
                Svc.sleep(400)
                handled = true
            elseif is_support_refresh_cooldown_dialog() then
                host.log("warn", "quest_prep: 助战列表刷新冷却中（无法连续操作），关闭提示并等待")
                pcall(host.tap_ocr, SUPPORT_REFRESH_CLOSE_ROI, { "关闭" })
                support_refresh_until = Svc.now_ms() + 1200
                support_cooldown_until = Svc.now_ms() + 15000
                Svc.sleep(600)
                host.refresh()
                handled = true
            else
                local refresh_yes = find_support_refresh_confirm()
                if refresh_yes then
                    host.log("info", "quest_prep: 确认刷新助战列表")
                    if not tap_hit(refresh_yes) then
                        return battle_result("failed", apples_left, forced_npc)
                    end
                    -- 防抖：确认点击后等待列表刷新完成，避免同一帧/残留画面被再次确认而误点助战卡片。
                    support_refresh_until = Svc.now_ms() + 3200
                    Svc.sleep(1400)
                    host.refresh()
                    handled = true
                else
                    local sid = 0
                    if #support_target_ids > 0 then
                        local idx = (refreshes % #support_target_ids) + 1
                        sid = support_target_ids[idx]
                    end
                    local sp = pick_support_once(opts, sid, effective_support_equip_id, force_npc_enabled)
                    if sp.failed then
                        return battle_result("failed", apples_left, forced_npc)
                    end
                    if sp.picked then
                        if sp.forced_npc then forced_npc = true end
                        if sid > 0 and type(sp.collection_no) == "number" and sp.collection_no > 0 then
                            selected_support_collection_no = sp.collection_no
                        end
                        Svc.sleep(500)
                    elseif force_npc_enabled then
                        Svc.sleep(300)
                    elseif refreshes < max_refresh then
                        if not tap_support_refresh() then
                            host.log("warn", "quest_prep: 助战页刷新入口不可用，停机保留现场")
                            return battle_result("failed", apples_left, forced_npc)
                        end
                        refreshes = refreshes + 1
                        host.log("info", string.format(
                            "quest_prep: 未找到合适助战，刷新助战列表（%d/%d）", refreshes, max_refresh))
                        Svc.sleep(900)
                        host.refresh()
                    else
                        local want = #support_target_ids > 0 and table.concat(support_target_ids, "/") or "智能择优"
                        host.log("error", string.format(
                            "quest_prep: 助战刷新达到上限(%d)仍无合适助战(%s)，停机保留现场", max_refresh, tostring(want)))
                        return battle_result("failed", apples_left, forced_npc)
                    end
                    handled = true
                end
            end
        elseif formation.clear_formation_dialogs() then
            Svc.sleep(350)
            handled = true
        elseif formation.on_formation_edit_page() then
            local decide = match_hit("bond_fill/formation_confirm", 0.06, formation.FORMATION_ROI.decide_btn)
            if decide then
                host.log("info", "quest_prep: 确认队伍编制（决定）")
                if not tap_hit(decide) then
                    return battle_result("failed", apples_left, forced_npc)
                end
                Svc.sleep(700)
            else
                Svc.sleep(300)
            end
            handled = true
        elseif formation.on_formation_confirm_page() then
            if not formation_applied then
                -- 编队阶段复核：地图标题 OCR 为空/未命中时，用队伍确认页顶部标题与限制提示再补一次匹配。
                if guide_tiers == nil and formation_mode == "smart" then
                    local title_roi = { x = 350, y = 10, w = 580, h = 90 }
                    local lines = host.ocr_lines(title_roi)
                    local parts = {}
                    if type(lines) == "table" and lines ~= json.null then
                        for _, ln in ipairs(lines) do
                            if type(ln) == "table" and ln ~= json.null then
                                local txt = type(ln.text) == "string" and trim(ln.text) or ""
                                if txt ~= "" then parts[#parts + 1] = txt end
                            end
                        end
                    end
                    local page_title = trim(table.concat(parts, " "))
                    local alt_title = page_title
                    if alt_title == "" then
                        local ocr_val = host.ocr_text(title_roi)
                        if type(ocr_val) == "string" then alt_title = ocr_val end
                    end
                    local titles = { coalesce(opts.quest_title, ""), alt_title }
                    if caster_restriction_seen then titles[#titles + 1] = "编入魔术师" end
                    local guide = formation.select_guide_formation(titles)
                    if guide then
                        host.log("info", "quest_prep: 命中内置攻略「" .. tostring(guide.guide.name) .. "」档位 "
                            .. tostring(guide.tier.id) .. "，按攻略编队")
                        guide_tiers = guide.guide.tiers
                        active_guide_id = guide.guide.id
                        guide_formation_skip = guide.guide.formation_skip == true or guide.tier.formation_skip == true
                        guide_no_revive = guide.guide.no_revive == true or guide.tier.no_revive == true
                            or (guide.spec ~= nil and guide.spec.no_revive == true)
                            or quest_specs.is_no_revive(active_guide_id)
                        local guide_sup = tonumber(guide.tier.support_servant_id) or 0
                        if guide_sup > 0 and effective_support_servant_id <= 0 then
                            host.log("warn", "quest_prep: 攻略档位期望助战 servant_id=" .. tostring(guide_sup)
                                .. "，但已过助战页，按当前助战继续")
                        end
                    end
                end
                local f_opts = {
                    mode = opts.formation_mode,
                    formation_id = opts.formation_id,
                    fallback_auto = opts.formation_fallback_auto,
                    fallback_builtin = opts.formation_fallback_builtin,
                    recommended_servants = opts.recommended_servants,
                    recommended_equips = opts.recommended_equips,
                    formation_tiers = guide_tiers,
                    support_collection_no = selected_support_collection_no,
                    skip_write = js_truthy(opts.formation_skip) or guide_formation_skip,
                }
                if not formation.prepare_formation(f_opts) then
                    return battle_result("failed", apples_left, forced_npc)
                end
                formation_applied = true
                host.refresh()
            end
            if not before_battle_done then
                local hook = opts.before_battle_start
                if hook ~= nil and hook ~= json.null then
                    if type(hook) ~= "function" then
                        host.log("error", "quest_prep: 战前钩子无效，停机保留现场")
                        return battle_result("failed", apples_left, forced_npc)
                    end
                    local pok, hook_res = pcall(hook)
                    if not pok then
                        host.log("error", "quest_prep: 战前钩子异常，停机保留现场: " .. tostring(hook_res))
                        return battle_result("failed", apples_left, forced_npc)
                    end
                    if not hook_res then
                        host.log("error", "quest_prep: 战前钩子失败，停机保留现场")
                        return battle_result("failed", apples_left, forced_npc)
                    end
                    host.refresh()
                end
                before_battle_done = true
            end
            local begin_hit = match_hit("battlebegin", 0.05, START_RECT)
            if begin_hit then
                if not tap_hit(begin_hit) then
                    return battle_result("failed", apples_left, forced_npc)
                end
                begin_taps = begin_taps + 1
                if begin_taps >= 15 then
                    return battle_result("failed", apples_left, forced_npc)
                end
                Svc.sleep(600)
            else
                Svc.sleep(300)
            end
            handled = true
        end
        if not handled then
            if popup.dismiss_safe_popups() then
                Svc.sleep(350)
            else
                Svc.sleep(300)
            end
        end
    end

    if Svc.cancelled() ~= 0 then
        return battle_result("cancelled", apples_left, forced_npc)
    end
    if not is_battle_live() then
        host.log("error", "quest_prep: 等待进入战斗超时，停机保留现场")
        return battle_result("failed", apples_left, forced_npc)
    end

    opts._active_guide_id = active_guide_id
    local outcome = M.run_battle_only(opts, forced_npc)
    return battle_result(outcome, apples_left, forced_npc, active_guide_id, guide_no_revive, opts._last_telemetry, selected_support_collection_no)
end

return M
