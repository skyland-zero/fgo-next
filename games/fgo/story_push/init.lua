-- 自动推主线 / 自由关（Lua 版，平移 flows/story_push/flow.ts）。
-- 战斗委托 shared.quest_prep.run_quest_battle，结算复用 shared/settle.lua。
-- 静态 UI 状态已模板化：败北/续关/撤退危险画面、AP 恢复、剧情跳过、开始确认、通关标题均走小 ROI 模板；
-- 终章 / Ordeal Call 地图：识别任务卡片左上「下一个」入口并点击，支持概要版「跳过」与编队「开始」两类确认弹窗。
-- 助战/编队/战斗完全复用 shared/quest_prep + shared/formation，不在本流程另写编队判定。
-- 所有点击均绑定同帧识别证据（Act.tap_detected / host.tap_roi 同帧 token），缺证据 fail-closed。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local settle = require("shared.settle")
local formation = require("shared.formation")
local quest_prep = require("shared.quest_prep")
local story_phase = require("shared.story_phase")
local story_skip = require("shared.story_skip")

local M = {}

local STORY_TMPL = {
    defeated = "defeated",
    battle_continue = "battlecontinue",
    ap_empty = "apempty",
    skip_notice = "story/skip_notice",
    skip_yes = "story/skip_yes",
    start_confirm = "battle/开始",
    reward_continue = "story/reward_continue",
    quest_done_title = "settle/quest_done_title",
    reward_got_title = "settle/reward_got_title",
}

local STORY_ROI = {
    defeated = { x = 603, y = 100, w = 87, h = 76 },
    battle_continue = { x = 704, y = 530, w = 272, h = 88 },
    ap_empty = { x = 522, y = 582, w = 236, h = 70 },
    skip_notice = { x = 400, y = 260, w = 480, h = 120 },
    skip_yes = { x = 740, y = 500, w = 200, h = 100 },
    start_confirm = { x = 680, y = 500, w = 300, h = 120 },
    completion_title_left = { x = 150, y = 40, w = 450, h = 150 },
    completion_title_right = { x = 680, y = 40, w = 470, h = 150 },
    reward_continue = { x = 400, y = 500, w = 500, h = 180 },
}

-- 终章 / Ordeal Call 地图「下一个」入口与确认弹窗（2026-12-22 国服实机自采紧凑无 mask 模板）。
-- 弹窗蓝色背景固定，直接按「开始/跳过」同样式裁紧凑模板；SQDIFF_NORMED 分数越低越像。
local MAP_TMPL = {
    next_badge = "story/next_badge",
    summary_line = "story/summary_line",
    summary_alt = "story/summary_alt",
    start_notice = "story/start_notice",
    skip_btn = "story/skip_btn",
    start_btn = "battle/开始",
}

local MAP_ROI = {
    next_badge = { x = 630, y = 80, w = 145, h = 65 },
    summary_line = { x = 500, y = 105, w = 280, h = 70 },
    summary_alt = { x = 280, y = 250, w = 720, h = 220 },
    start_notice = { x = 400, y = 210, w = 480, h = 210 },
    skip_btn = { x = 560, y = 490, w = 250, h = 90 },
    start_btn = { x = 680, y = 500, w = 310, h = 180 },
    card_title = { x = 780, y = 115, w = 440, h = 75 },
}

local MAP_TH = {
    -- 橙色/蓝色两种「下一个」变体正样本 0.000 / 0.062；负样本 ≥0.309，取 0.10 留足余量。
    next_badge = 0.10,
    summary_line = 0.05,
    summary_alt = 0.05,
    start_notice = 0.05,
    skip_btn = 0.05,
    start_btn = 0.095,
}

local LIST_HEADER_ROI = { x = 0, y = 0, w = 400, h = 110 }
local LIST_BODY = { x = 600, y = 95, w = 640, h = 470 }
local LIST_BOTTOM_ROI = { x = 0, y = 600, w = 1280, h = 120 }
local ROW_STEP = 62
local ROW_TOP_MIN = 105
local ROW_TOP_MAX = 555
local TITLE_ROI_W = 560
local TITLE_ROI_H = 58
local AP_ROI_X = 742
local AP_ROI_W = 170
local PROGRESS_ROI_W = 120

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

local function has_any(text, needles)
    if type(text) ~= "string" then return false end
    for _, n in ipairs(needles) do
        if string.find(text, n, 1, true) ~= nil then return true end
    end
    return false
end

local function parse_digits(text)
    if type(text) ~= "string" then return nil end
    local digits = text:match("%d+")
    if not digits then return nil end
    local v = tonumber(digits)
    if not v or v ~= v or v == math.huge or v == -math.huge then return nil end
    return v
end

local function parse_progress(text)
    if type(text) ~= "string" then return nil, nil end
    local p, t = text:match("(%d+)%s*/%s*(%d+)")
    if not p then return nil, nil end
    return tonumber(p), tonumber(t)
end

local function match_hit(name, threshold, roi)
    local hit, err = host.match(name, threshold, roi)
    if err then
        warn_once("match|" .. tostring(name) .. "|" .. tostring(err),
            "story_push: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or hit.found ~= true then return nil end
    return hit
end

local function ocr_text(roi)
    local text, err = host.ocr_text(roi)
    if text == nil then
        if err then
            warn_once("ocr|" .. tostring(err), "story_push: ocr 失败: " .. tostring(err))
        end
        return ""
    end
    return tostring(text)
end

local function ocr_lines(roi)
    local lines, err = host.ocr_lines(roi)
    if type(lines) ~= "table" then
        if err then
            warn_once("ocr_lines|" .. tostring(err), "story_push: ocr_lines 失败: " .. tostring(err))
        end
        return {}
    end
    return lines
end

local function hit_point(h)
    return {
        x = h.x - math.floor(h.w / 2),
        y = h.y - math.floor(h.h / 2),
        w = h.w,
        h = h.h,
        tok = h.tok,
    }
end

local function tap_point(point, what)
    if not point or point.tok == nil then
        error("story_push: 点击缺少同帧识别证据 token（" .. tostring(what) .. "）")
    end
    local rc = Act.tap_detected(point.tok)
    if rc ~= 0 then
        error("story_push: tap_detected 失败 rc=" .. tostring(rc) .. "（" .. tostring(what) .. "）")
    end
end

local function scan_map_next()
    return match_hit(MAP_TMPL.next_badge, MAP_TH.next_badge, MAP_ROI.next_badge)
end

--- 读地图关卡卡片标题（如「终章_序 概要」）。单行 ocr() 对多行 ROI 常返回空，优先用 ocr_lines 取标题行。
local function read_map_card_title()
    local lines = ocr_lines(MAP_ROI.card_title)
    local texts = {}
    for _, l in ipairs(lines) do
        local t = trim(type(l.text) == "string" and l.text or "")
        if #t > 0 then texts[#texts + 1] = t end
    end
    if #texts > 0 then
        for _, t in ipairs(texts) do
            if string.find(t, "_", 1, true) or string.find(t, "终章", 1, true)
                or string.find(t, "序", 1, true) then
                return t
            end
        end
        local best = texts[1]
        for i = 2, #texts do
            if #texts[i] > #best then best = texts[i] end
        end
        return best
    end
    return trim(ocr_text(MAP_ROI.card_title))
end

local function is_map_phase()
    return scan_map_next() ~= nil
        or match_hit(MAP_TMPL.summary_line, MAP_TH.summary_line, MAP_ROI.summary_line) ~= nil
        or match_hit(MAP_TMPL.summary_alt, MAP_TH.summary_alt, MAP_ROI.summary_alt) ~= nil
        or match_hit(MAP_TMPL.start_notice, MAP_TH.start_notice, MAP_ROI.start_notice) ~= nil
end

--- 助战/编队/战斗页判定完全复用 shared（quest_prep + formation），不各自写 ROI。
local function is_in_battle_prep()
    return quest_prep.is_support_page()
        or formation.on_formation_confirm_page()
        or formation.on_formation_edit_page()
        or formation.has_formation_dialog()
        or quest_prep.is_battle_page()
end

local function scan_story_list()
    local header = ocr_text(LIST_HEADER_ROI)
    local body = ocr_text(LIST_BODY)
    if not has_any(header, { "主线物语", "剧情", "物语" })
        and not has_any(body, { "AP", "行动力", "报酬" }) then
        return nil
    end
    local rows = {}
    local max_rows = math.floor((ROW_TOP_MAX - ROW_TOP_MIN) / ROW_STEP) + 1
    for i = 0, max_rows - 1 do
        local top = ROW_TOP_MIN + i * ROW_STEP
        local title_rect = { x = LIST_BODY.x, y = top, w = TITLE_ROI_W, h = TITLE_ROI_H }
        local title = trim(ocr_text(title_rect))
        if #title > 0 then
            local ap_text = ocr_text({ x = AP_ROI_X, y = top, w = AP_ROI_W, h = 46 })
            local prog_text = ocr_text({
                x = LIST_BODY.x + TITLE_ROI_W - PROGRESS_ROI_W,
                y = top,
                w = PROGRESS_ROI_W,
                h = TITLE_ROI_H,
            })
            local clear_hit = match_hit("free_quest/clear", 0.1, title_rect) ~= nil
            local done_word = has_any(title, { "完成", "CLEAR", "已获取" })
            local locked = has_any(title, { "未开放", "条件未达成", "未解锁" })
            local is_free = has_any(title, { "自由关卡", "Free Quest", "FREE" })
            local ap = parse_digits(ap_text)
            local p, t = parse_progress(prog_text)
            local cleared
            if clear_hit or done_word then
                cleared = true
            elseif p ~= nil and t ~= nil and p < t then
                cleared = false
            else
                cleared = nil
            end
            rows[#rows + 1] = {
                title = title,
                ap = ap,
                progress = p,
                total = t,
                cleared = cleared,
                is_free_quest = is_free,
                locked = locked,
                tap_x = title_rect.x,
                tap_y = title_rect.y,
                row_top = top,
                evidence = "row " .. tostring(top),
            }
        end
    end
    if #rows == 0 then return nil end
    local bottom = ocr_text(LIST_BOTTOM_ROI)
    return {
        rows = rows,
        at_bottom = has_any(bottom, { "没有", "无任务", "已到底" }),
    }
end

local function observe(route)
    local obs = {
        screen = "unknown",
        defeat_prompt = false,
        start_confirm = nil,
        story_skip = nil,
        story_skip_yes = nil,
        completion_tap = nil,
        reward_continue_only = nil,
        list_visible = false,
        map_next_entry = nil,
        summary_skip = nil,
        map_start_confirm = nil,
        transition = false,
    }
    -- 终章 / Ordeal Call 地图优先：确认弹窗背景稳定，紧凑无 mask 模板作存在证据，再点已识别按钮。
    -- 必须先于败北门控：battle/continue 对白色「开始」按钮会误命中（实机 0.0111 < 0.05）。
    if match_hit(MAP_TMPL.summary_line, MAP_TH.summary_line, MAP_ROI.summary_line) then
        local skip_btn = match_hit(MAP_TMPL.skip_btn, MAP_TH.skip_btn, MAP_ROI.skip_btn)
        if skip_btn then
            obs.screen = "map_dialog"
            obs.summary_skip = hit_point(skip_btn)
            return obs
        end
    end
    -- 概要版第二版式（「已通关的情况下可以跳过」，跳过按钮灰掉）与普通编队确认弹窗均点「开始」。
    if match_hit(MAP_TMPL.summary_alt, MAP_TH.summary_alt, MAP_ROI.summary_alt)
        or match_hit(MAP_TMPL.start_notice, MAP_TH.start_notice, MAP_ROI.start_notice) then
        local start_btn = match_hit(MAP_TMPL.start_btn, MAP_TH.start_btn, MAP_ROI.start_btn)
        if start_btn then
            obs.screen = "map_dialog"
            obs.map_start_confirm = hit_point(start_btn)
            return obs
        end
    end
    local next_badge = scan_map_next()
    if next_badge then
        obs.screen = "map_next"
        obs.list_visible = true
        obs.map_next_entry = hit_point(next_badge)
        return obs
    end
    if match_hit(STORY_TMPL.defeated, 0.05, STORY_ROI.defeated) ~= nil
        or match_hit(STORY_TMPL.battle_continue, 0.05, STORY_ROI.battle_continue) ~= nil then
        -- 注：battle/retreated_title 与 battle/retreat_decide 均为白字 mask，
        -- 在剧情白屏过场帧（0.0129）与助战选择页（0.0395）会误命中；story_push 不发起撤退，
        -- 故不把它们作为独立败北门控（task_interlude 会叠加关闭按钮双证据）。
        obs.defeat_prompt = true
        return obs
    end
    if match_hit(STORY_TMPL.ap_empty, 0.08, STORY_ROI.ap_empty) ~= nil then
        obs.screen = "ap_recovery"
        return obs
    end
    if is_in_battle_prep() then
        obs.screen = quest_prep.is_battle_page() and "attack" or "support_select"
        return obs
    end
    if route.skip_confirm_sent or route.story_skip_taps_without_confirm > 0 then
        if match_hit(STORY_TMPL.skip_notice, 0.05, STORY_ROI.skip_notice) then
            local yes = match_hit(STORY_TMPL.skip_yes, 0.05, STORY_ROI.skip_yes)
            if yes then
                obs.screen = "interlude_story"
                obs.story_skip_yes = hit_point(yes)
                return obs
            end
        end
    end
    -- 战斗/过场帧的跳过由 fgo.battle-once（Lua 战斗引擎 battle.lua:step_story_dialogue）处理；
    -- Lua 仅识别非战斗剧情画面的跳过，且与战斗宿主 find_skip 共用对比度/排除页门控，避免过场帧误触。
    local skip_check = story_skip.check_story_skip(is_map_phase)
    obs.transition = skip_check.transition
    if skip_check.hit then
        obs.screen = "interlude_story"
        obs.story_skip = hit_point(skip_check.hit)
        return obs
    end
    local start = match_hit(STORY_TMPL.start_confirm, 0.08, STORY_ROI.start_confirm)
    if start then
        obs.start_confirm = hit_point(start)
    end
    local done_title = match_hit(STORY_TMPL.quest_done_title, 0.02, STORY_ROI.completion_title_left)
        or match_hit(STORY_TMPL.reward_got_title, 0.02, STORY_ROI.completion_title_right)
    if done_title then
        obs.screen = "interlude_completion"
        local cont = match_hit(STORY_TMPL.reward_continue, 0.05, STORY_ROI.reward_continue)
        if cont then
            obs.completion_tap = {
                point = hit_point(cont),
                message = "按通关提示继续",
            }
        end
    end
    local header = ocr_text(LIST_HEADER_ROI)
    if has_any(header, { "主线物语", "剧情", "物语" }) then
        obs.list_visible = true
        obs.screen = "interlude_list"
    end
    return obs
end

-- 终章 / Ordeal Call 地图单个「下一个」关卡入口的完整推进：
-- 点入口 → 概要版跳过或编队确认开始 → 战斗（如有）→ 结算 → 回到地图。
-- 返回本次入口触发的战斗场数；所有点击均来自识别命中中心，无写死坐标。
local function run_map_entry_phase(args, route)
    local battles = 0
    local entry_title = ""
    for _ = 1, 120 do
        if Svc.cancelled() ~= 0 then break end
        host.refresh()
        local obs = observe(route)
        -- 关卡卡片标题只在「地图/确认弹窗」阶段可读；等到 hand_off_battle 时画面已在助战选择页，
        -- 同一 ROI 会 OCR 出「登录顺序」等列表字样，所以进入助战页之前就缓存标题。
        if entry_title == "" and (obs.screen == "map_next" or obs.screen == "map_dialog") then
            local t = read_map_card_title()
            if t ~= "" then
                entry_title = t
                host.log("info", "地图关卡标题: " .. t)
            end
        end
        local act = story_phase.phase_next(route, obs)
        if act.kind == "pause" then
            error("地图「下一个」推进暂停: " .. tostring(act.reason))
        end
        if act.kind == "tap" then
            if act.is_branch_choice or not act.point then error(tostring(act.message)) end
            host.log("info", tostring(act.message))
            tap_point(act.point, "地图推进: " .. tostring(act.message))
            Svc.sleep(700)
        elseif act.kind == "wait" then
            Svc.sleep(300)
        elseif act.kind == "hand_off_battle" then
            local br = quest_prep.run_quest_battle({
                quest_title = entry_title ~= "" and entry_title or "地图主线关卡",
                strategy = args.strategy,
                battle_profile = args.battle_profile,
                max_turn = args.max_turn,
                apples = 0,
                config = args.config,
                -- 内置攻略编队（逐槽选人/礼装写入）耗时可达 1~2 分钟，战前准备超时放宽到 240s。
                timeout_ms = 240000,
                formation_mode = args.formation_mode,
                formation_id = args.formation_id,
                formation_fallback_auto = args.formation_fallback_auto,
                formation_fallback_builtin = args.formation_fallback_builtin,
            })
            if br.outcome ~= "won" then
                error("地图关卡战前准备或战斗未完成: " .. tostring(br.outcome))
            end
            battles = battles + 1
            story_phase.mark_battle_completed(route)
            local function is_map_or_list()
                return scan_map_next() ~= nil
                    or has_any(ocr_text(LIST_HEADER_ROI), { "主线物语", "剧情", "物语" })
            end
            settle.advance_settlement({
                timeout_ms = 60000,
                is_done_page = is_map_or_list,
                is_non_settle_page = function()
                    return is_map_or_list() or is_in_battle_prep()
                end,
            })
        elseif act.kind == "settled" then
            return battles
        end
    end
    error("地图「下一个」单阶段步数超限，停机保留现场")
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

local function tap_story_row(row)
    local rect = { x = row.tap_x, y = row.tap_y, w = TITLE_ROI_W, h = TITLE_ROI_H }
    local lines = ocr_lines(rect)
    local tok = nil
    for _, ln in ipairs(lines) do
        if ln.tok ~= nil and trim(type(ln.text) == "string" and ln.text or "") == row.title then
            tok = ln.tok
            break
        end
    end
    if tok == nil then
        for _, ln in ipairs(lines) do
            if ln.tok ~= nil then
                tok = ln.tok
                break
            end
        end
    end
    if tok == nil then
        error("story_push: 点击剧情关卡行缺少同帧 OCR 证据 token")
    end
    local ok, err = host.tap_roi(tok, rect)
    if not ok then
        error("story_push: 点击剧情关卡行失败: " .. tostring(err))
    end
end

local function run_flow()
    local raw = STATE.options or {}
    local o = raw
    if type(raw.opts) == "table" and raw.opts ~= json.null then o = raw.opts end

    local mode = opts_mod.as_enum(o.mode, { "story_push", "free_quest" }, "story_push")
    local limit = math.max(0, opts_mod.as_int(o.max_battles, 10))
    local battle_args_base = {
        times = 1,
        max_turn = math.max(1, opts_mod.as_int(o.max_turn, 40)),
        apples = 0, -- 0 AP 剧情/自由关严禁吃苹果
        strategy = opts_mod.as_str(o.strategy, "auto"),
        battle_profile = opts_mod.as_str(o.battle_profile, "fast"),
        config = opts_mod.as_str(o.config, ""),
        formation_mode = opts_mod.as_str(o.formation_mode, "smart"),
        formation_id = opts_mod.as_str(o.formation_id, "1"),
        formation_fallback_auto = opts_mod.as_bool(o.formation_fallback_auto, false),
        formation_fallback_builtin = opts_mod.as_bool(o.formation_fallback_builtin, false),
    }

    local visited = {}
    local map_route = story_phase.create_route()
    local active_title = nil
    local consecutive_title = nil
    local consecutive_count = 0
    local completed = 0
    local battles = 0
    local start_waits = 0

    host.log("info", string.format("story_push 启动（mode=%s, max_battles=%d）", tostring(mode), limit))

    while Svc.cancelled() == 0 and (limit == 0 or completed < limit) do
        host.refresh()
        -- 终章 / Ordeal Call 地图优先：任务卡片左上「下一个」入口驱动推进；
        -- 也允许从确认弹窗、剧情跳过、助战/战斗起步（便于中途续跑），统一走同一个阶段状态机。
        -- 战斗帧/战斗过场优先交 Lua 战斗引擎处理；Lua 任务仅在非战斗剧情画面识别跳过。
        local in_battle_prep = is_in_battle_prep()
        local in_story = (not in_battle_prep) and story_skip.check_story_skip(is_map_phase).hit ~= nil
        if is_map_phase() or in_story or in_battle_prep then
            start_waits = 0
            story_phase.reset_phase_route(map_route)
            battles = battles + run_map_entry_phase(battle_args_base, map_route)
            completed = completed + 1
        else
            if match_hit(STORY_TMPL.defeated, 0.05, STORY_ROI.defeated) ~= nil
                or match_hit(STORY_TMPL.battle_continue, 0.05, STORY_ROI.battle_continue) ~= nil then
                error("败北/续关，绝不消耗圣晶石或令咒，停机保留现场")
            end
            local raw_view = scan_story_list()
            if not raw_view then
                -- 过场/连接中可能短暂无特征，容忍若干帧再 fail-closed，避免刚点完确认就误停机。
                start_waits = start_waits + 1
                if start_waits > 20 then
                    error("未识别到剧情/自由关列表或地图「下一个」入口，停机保留现场")
                end
                Svc.sleep(300)
            else
                start_waits = 0
                local view = raw_view
                if mode == "free_quest" then
                    local rows = {}
                    for _, r in ipairs(raw_view.rows) do
                        if r.is_free_quest then
                            local copy = {}
                            for k, v in pairs(r) do copy[k] = v end
                            copy.is_free_quest = false
                            rows[#rows + 1] = copy
                        end
                    end
                    view = { rows = rows, at_bottom = raw_view.at_bottom }
                end

                local dec = story_phase.select_next_story_row(view, active_title, visited)
                if dec.kind == "pause" then
                    error("剧情推进暂停: " .. tostring(dec.reason))
                elseif dec.kind == "done" then
                    host.log("info", "列表已扫完/到底，剧情推进结束")
                    break
                elseif dec.kind == "scroll_down" then
                    visited[#visited + 1] = story_phase.scroll_signature(view)
                    host.swipe(920 / 1280, 500 / 720, 920 / 1280, 170 / 720, 450)
                    Svc.sleep(750)
                else
                    local row = dec.row
                    if consecutive_title == row.title then
                        consecutive_count = consecutive_count + 1
                        if consecutive_count > story_phase.MAX_CONSECUTIVE_SAME_QUEST_PHASES then
                            error("同一关卡连续进入超限，停机")
                        end
                    else
                        consecutive_title = row.title
                        consecutive_count = 0
                    end
                    active_title = row.title
                    host.log("info", "进入剧情关卡: " .. tostring(row.title))
                    tap_story_row(row)
                    Svc.sleep(600)

                    local route = story_phase.create_route()
                    local settled = false
                    for _ = 1, 200 do
                        if Svc.cancelled() ~= 0 or settled then break end
                        host.refresh()
                        local obs = observe(route)
                        local act = story_phase.phase_next(route, obs)
                        if act.kind == "pause" then
                            error("剧情推进暂停: " .. tostring(act.reason))
                        end
                        if act.kind == "tap" then
                            if act.is_branch_choice or not act.point then
                                error(tostring(act.message))
                            end
                            host.log("info", tostring(act.message))
                            tap_point(act.point, "剧情推进: " .. tostring(act.message))
                            Svc.sleep(600)
                        elseif act.kind == "wait" then
                            Svc.sleep(300)
                        elseif act.kind == "hand_off_battle" then
                            local br = quest_prep.run_quest_battle({
                                quest_title = active_title or "",
                                strategy = battle_args_base.strategy,
                                battle_profile = battle_args_base.battle_profile,
                                max_turn = battle_args_base.max_turn,
                                apples = 0,
                                config = battle_args_base.config,
                                formation_mode = battle_args_base.formation_mode,
                                formation_id = battle_args_base.formation_id,
                                formation_fallback_auto = battle_args_base.formation_fallback_auto,
                                formation_fallback_builtin = battle_args_base.formation_fallback_builtin,
                            })
                            if br.outcome ~= "won" then
                                error("剧情/自由关战前准备或战斗未完成: " .. tostring(br.outcome))
                            end
                            battles = battles + 1
                            story_phase.mark_battle_completed(route)
                            local function is_story_list()
                                return has_any(ocr_text(LIST_HEADER_ROI), { "主线物语", "剧情", "物语" })
                            end
                            settle.advance_settlement({
                                timeout_ms = 60000,
                                is_done_page = is_story_list,
                                is_non_settle_page = function()
                                    return is_story_list() or is_in_battle_prep()
                                end,
                            })
                        elseif act.kind == "settled" then
                            host.refresh()
                            local after = scan_story_list()
                            local outcome = after and story_phase.verify_story_progress_advanced(row, after)
                                or { kind = "completed" }
                            if outcome.kind == "pause" then
                                error("进度核对暂停: " .. tostring(outcome.reason))
                            end
                            if outcome.kind == "completed" then
                                completed = completed + 1
                                active_title = nil
                            else
                                host.log("info", "本阶段已推进，继续下一阶段")
                            end
                            settled = true
                        end
                    end
                    if not settled then
                        error("单阶段步数超限，停机保留现场")
                    end
                end
            end
        end
    end
    host.log("info", string.format("story_push 结束（完成 %d 个，战斗 %d 场）", completed, battles))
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
            host.log("info", "story_push 已取消: " .. tostring(err))
            return result.CANCELLED
        end
        host.log("error", "story_push 失败: " .. tostring(err))
        STATE.ok = false
        return result.FAILED
    end
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    STATE.ok = true
    return result.DONE
end

return M
