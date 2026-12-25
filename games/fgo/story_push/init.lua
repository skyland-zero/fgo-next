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
local bh = require("shared.battle_host")
local revive = require("shared.revive")
local story_phase = require("shared.story_phase")
local story_skip = require("shared.story_skip")
local quest_guides = require("shared.quest_guides_data")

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
    next_badge_alt = "story/next_badge_alt",
    next_badge_gold = "story/next_badge_gold",
    summary_line = "story/summary_line",
    summary_alt = "story/summary_alt",
    start_notice = "story/start_notice",
    skip_btn = "story/skip_btn",
    start_btn = "battle/开始",
    start_quest_btn = "story/start_quest_btn",
    -- 战前警告弹窗（如 2-7「玛修一旦被击败，将被视为败北」）：白字 mask 文本 + 开始按钮双证据。
    mash_defeat_warning = "story/mash_defeat_warning",
}



local MAP_ROI = {
    next_badge = { x = 630, y = 80, w = 145, h = 65 },
    -- 地图节点版式：「下一个」会随当前节点移动，取地图中段局部区域（非全屏，避开顶部标题与底部 HUD）。
    map_node_field = { x = 0, y = 90, w = 1280, h = 470 },
    -- 地图右上区域标题（卡片版式与节点版式都有，如「起源特异点冬木」），用于补全攻略上下文。
    header_title = { x = 900, y = 10, w = 370, h = 85 },
    summary_line = { x = 500, y = 105, w = 280, h = 70 },
    summary_alt = { x = 280, y = 250, w = 720, h = 220 },
    start_notice = { x = 400, y = 210, w = 480, h = 210 },
    skip_btn = { x = 560, y = 490, w = 250, h = 90 },
    start_btn = { x = 680, y = 500, w = 310, h = 180 },
    mash_defeat_warning = { x = 380, y = 300, w = 520, h = 170 },
    card_title = { x = 780, y = 115, w = 440, h = 75 },
    card_section = { x = 620, y = 185, w = 190, h = 65 },
}

local MAP_TH = {
    -- 黄色/金色字芯、背景不稳定（实测含白/蓝/暗红地图底），两套外观模板；
    -- 正样本 ≤0.004，普通负样本 ≥0.039，战斗结果黄字「牵绊等级提升」误命中 0.0155 也须拒绝。
    next_badge = 0.01,
    -- 冬木地图节点版式第三外观（金色浮动「下一个」+ 下箭头）：实机动画位移导致正样本 0.01~0.07，
    -- 地图中段负样本 ≥0.21；底部 HUD 有 0.13 误命中但不在 map_node_field 范围内。
    next_badge_gold = 0.12,
    summary_line = 0.05,
    summary_alt = 0.05,
    start_notice = 0.05,
    skip_btn = 0.05,
    start_btn = 0.095,
    mash_defeat_warning = 0.05,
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

--- 助战/编队/战斗页判定完全复用 shared（quest_prep + formation），不各自写 ROI。
local function is_in_battle_prep()
    return quest_prep.is_support_page()
        or formation.on_formation_confirm_page()
        or formation.on_formation_edit_page()
        or formation.has_formation_dialog()
        or quest_prep.is_battle_page()
        or bh.are_command_cards_visible()
        or bh.is_turn_begin()
end

--- 战后结算/战斗结果页会含大片金色文字与角色立绘，可能误命中地图金色的「下一个」模板；
--- 地图识别前先排除结算页，避免 is_done_page 在战斗结果页提前为真而跳过结算推进。
local function is_settle_overlay()
    if settle.has_settle_title() then return true end
    if settle.has_settle_tap_hint(function() return false end) then return true end
    return false
end

local function scan_map_next()
    if is_settle_overlay() or is_in_battle_prep() then return nil end
    local hit = match_hit(MAP_TMPL.next_badge, MAP_TH.next_badge, MAP_ROI.next_badge)
    if hit then return hit, "card" end
    hit = match_hit(MAP_TMPL.next_badge, MAP_TH.next_badge, MAP_ROI.map_node_field)
    if hit then return hit, "map_node" end
    -- 地图节点高亮/不同底色下「下一个」会从纯黄字芯变为白黄带橙描边，使用第二外观模板。
    hit = match_hit(MAP_TMPL.next_badge_alt, MAP_TH.next_badge, MAP_ROI.map_node_field)
    if hit then return hit, "map_node" end
    -- 冬木战场返回后节点版式变为金色「下一个」+ 下箭头（地图发光/浮动动画），使用第三外观模板。
    hit = match_hit(MAP_TMPL.next_badge_gold, MAP_TH.next_badge_gold, MAP_ROI.map_node_field)
    if hit then return hit, "map_node" end
    return nil
end

--- 地图节点版式（如冬木地图）：上方「下一个」提示条不可点击，真正入口是下方节点及其名称标签。
--- 标签是动态关卡名，在「下一个」命中点正下方推导局部 OCR ROI，用 OCR 行 token 的中心作为点击点；
--- 读不到标签则 fail-closed（不按写死坐标点击）。
local function scan_map_next_node_entry(badge)
    local bx = badge and badge.x or 0
    local by = badge and badge.y or 0
    -- 「下一个」浮动在节点上方，节点名标签在下方（不同节点版式间距 110~185 px）；
    -- 取 +70..+220 的局部 ROI，避开更下方常驻 HUD（如周常任务浮标），按离提示最近的 OCR 行取 token。
    local w, h = 360, 150
    local rx = math.max(0, math.min(1280 - w, bx - math.floor(w / 2)))
    local ry = math.max(0, math.min(720 - h, by + 70))
    local roi = { x = rx, y = ry, w = w, h = h }
    local lines = ocr_lines(roi)
    local best = nil
    local best_dist = nil
    local best_text = ""
    for _, ln in ipairs(lines) do
        local text = trim(type(ln.text) == "string" and ln.text or "")
        if #text > 0 and ln.tok ~= nil and not string.find(text, "下一个", 1, true) then
            local cx = ln.x + math.floor(ln.w / 2)
            local cy = ln.y + math.floor(ln.h / 2)
            -- 横向偏差权重更高；同时优先离提示更近的标签行，防止误点底部 HUD 任务入口。
            local dist = math.abs(cx - bx) * 2 + math.abs(cy - by)
            if best == nil or dist < best_dist then
                best = ln
                best_dist = dist
                best_text = text
            end
        end
    end
    if best == nil then return nil end
    return {
        x = best.x + math.floor(best.w / 2),
        y = best.y + math.floor(best.h / 2),
        w = best.w,
        h = best.h,
        tok = best.tok,
        label = best_text,
    }
end

local function line_text(ln)
    if type(ln) ~= "table" then return "" end
    return trim(type(ln.text) == "string" and ln.text or "")
end

--- 读地图区域标题（右上，卡片/节点版式都有，如「起源特异点冬木」）。
local function read_map_header_title()
    local lines = ocr_lines(MAP_ROI.header_title)
    local best = ""
    for _, ln in ipairs(lines) do
        local text = line_text(ln)
        if #text >= 2 and not string.find(text, "分歧", 1, true)
            and not string.find(text, "A.D", 1, true) then
            if #text > #best then best = text end
        end
    end
    return best
end

--- 读当前关卡信息卡片：标题、推荐等级、「第N节」。
local function read_map_quest_card()
    local info = { title = "", level = nil, section = "", section_line = nil, title_line = nil }
    local lines = ocr_lines(MAP_ROI.card_title)
    local title_cands = {}
    for _, ln in ipairs(lines) do
        local text = line_text(ln)
        if #text > 0 then
            local lv = string.match(text, "等级%s*(%d+)")
            if lv then info.level = tonumber(lv) end
            if not string.find(text, "等级", 1, true)
                and not string.find(text, "推荐", 1, true)
                and not string.find(text, "职阶", 1, true)
                and not string.find(text, "倾向", 1, true)
                and not string.find(text, "Main", 1, true) then
                title_cands[#title_cands + 1] = ln
            end
        end
    end
    if #title_cands > 0 then
        local chosen = nil
        for _, ln in ipairs(title_cands) do
            local text = line_text(ln)
            if string.find(text, "_", 1, true) or string.find(text, "终章", 1, true)
                or string.find(text, "特异点", 1, true) or string.find(text, "异闻带", 1, true) then
                chosen = ln
                break
            end
        end
        if chosen == nil then
            chosen = title_cands[1]
            for i = 2, #title_cands do
                if #line_text(title_cands[i]) > #line_text(chosen) then chosen = title_cands[i] end
            end
        end
        info.title_line = chosen
        info.title = line_text(chosen)
    end
    local slines = ocr_lines(MAP_ROI.card_section)
    for _, ln in ipairs(slines) do
        local text = line_text(ln)
        local sec = string.match(text, "第%s*(%d+)%s*节")
        if sec then
            info.section = "第" .. sec .. "节"
            info.section_line = ln
            break
        end
    end
    return info
end

--- 读地图关卡卡片标题（如「终章_序 概要」）。单行 ocr() 对多行 ROI 常返回空，优先用 ocr_lines 取标题行。
local function read_map_card_title()
    local card = read_map_quest_card()
    if card.title ~= "" then return card.title end
    return trim(ocr_text(MAP_ROI.card_title))
end

local function guide_context_ok(guide, norm_titles)
    local ctx = type(guide.context_keys) == "table" and guide.context_keys or nil
    if not ctx or #ctx == 0 then return true end
    for _, key in ipairs(ctx) do
        if type(key) == "string" and key ~= "" then
            local nk = formation.normalize_title(key)
            if nk ~= "" then
                for _, t in ipairs(norm_titles) do
                    if string.find(t, nk, 1, true) then return true end
                end
            end
        end
    end
    return false
end

local function match_guide_key_on_text(nt, guide)
    local best_len = 0
    local best_key = ""
    local keys = type(guide.keys) == "table" and guide.keys or {}
    for _, key in ipairs(keys) do
        if type(key) == "string" and key ~= "" then
            local nk = formation.normalize_title(key)
            if nk ~= "" and string.find(nt, nk, 1, true) and #nk > best_len then
                best_len = #nk
                best_key = nk
            end
        end
    end
    return best_len, best_key
end

local function norm_titles_of(...)
    local out = {}
    for i = 1, select("#", ...) do
        local t = select(i, ...)
        if type(t) == "string" and t ~= "" then
            local nt = formation.normalize_title(t)
            if nt ~= "" then out[#out + 1] = nt end
        end
    end
    return out
end

local function line_bright_score(ln)
    local ok, n = pcall(host.count_pixels, { x = ln.x, y = ln.y, w = ln.w, h = ln.h }, 150, 150, 150)
    if ok and type(n) == "number" then return n end
    return 0
end

--- 卡片版式下锁定当前关卡节点名：按卡片推荐等级 + 攻略 key + 上下文筛选，
--- 多个候选（已通关节点标签较暗）时取亮像素最多（当前高亮节点）的标签。
local function find_node_label_for_card(card, header_title)
    local titles = norm_titles_of(header_title, card.title, card.section)
    local lines = ocr_lines(MAP_ROI.map_node_field)
    local best = nil
    for _, ln in ipairs(lines) do
        local text = line_text(ln)
        if #text >= 2 and not string.find(text, "下一个", 1, true)
            and not (ln.x >= 600 and ln.y <= 290) then
            local nt = formation.normalize_title(text)
            if nt ~= "" then
                for _, guide in ipairs(quest_guides.GUIDES or {}) do
                    if (card.level == nil or guide.map_level == card.level)
                        and guide_context_ok(guide, titles) then
                        local klen, key = match_guide_key_on_text(nt, guide)
                        if klen > 0 then
                            local cand = {
                                line = ln, text = text, key_len = klen, key = key,
                                bright = line_bright_score(ln),
                                conf = type(ln.conf) == "number" and ln.conf or 0,
                            }
                            if best == nil
                                or cand.bright > best.bright
                                or (cand.bright == best.bright and cand.key_len > best.key_len)
                                or (cand.bright == best.bright and cand.key_len == best.key_len and cand.conf > best.conf) then
                                best = cand
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end

--- 节点版式（未选中卡片）下锁定当前节点名：取离「下一个」提示最近的攻略节点标签。
local function find_node_label_near_badge(badge, header_title)
    local titles = norm_titles_of(header_title)
    local lines = ocr_lines(MAP_ROI.map_node_field)
    local bx = badge and badge.x or 0
    local by = badge and badge.y or 0
    local best = nil
    local best_dist = nil
    for _, ln in ipairs(lines) do
        local text = line_text(ln)
        if #text >= 2 and not string.find(text, "下一个", 1, true) then
            local nt = formation.normalize_title(text)
            if nt ~= "" then
                for _, guide in ipairs(quest_guides.GUIDES or {}) do
                    if guide_context_ok(guide, titles) then
                        local klen, key = match_guide_key_on_text(nt, guide)
                        if klen > 0 then
                            local cx = ln.x + math.floor(ln.w / 2)
                            local cy = ln.y + math.floor(ln.h / 2)
                            local dist = math.abs(cx - bx) * 3 + math.abs(cy - by)
                            if best_dist == nil or dist < best_dist then
                                best_dist = dist
                                best = { line = ln, text = text, key_len = klen, key = key }
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end

local function title_matches_any_guide(title)
    local nt = formation.normalize_title(title or "")
    if nt == "" then return false end
    local titles = { nt }
    for _, guide in ipairs(quest_guides.GUIDES or {}) do
        if guide_context_ok(guide, titles) then
            local klen = match_guide_key_on_text(nt, guide)
            if klen > 0 then return true end
        end
    end
    return false
end

--- 地图统一解析：返回 ready/kind/entry/entry_title（含节点名，供内置攻略命中）。
--- 不依赖单一动画模板：卡片版式可用 OCR 标题+等级+第N节直接识别，模板仅作辅助。
local function resolve_map_state()
    local st = {
        ready = false, pending = false, kind = nil, entry = nil,
        map_title = "", section = "", node_label = "", entry_title = "",
    }
    local card = read_map_quest_card()
    local badge, bkind = scan_map_next()
    local has_card = card.section_line ~= nil and card.title ~= "" and card.level ~= nil
    if has_card then
        local node = find_node_label_for_card(card, card.title)
        local anchor = card.section_line or card.title_line
        st.map_title = card.title
        st.section = card.section
        st.node_label = node and node.text or ""
        if anchor and (node ~= nil or badge ~= nil) then
            st.ready = true
            st.kind = "card"
            st.entry = {
                x = anchor.x + math.floor(anchor.w / 2),
                y = anchor.y + math.floor(anchor.h / 2),
                w = anchor.w,
                h = anchor.h,
                tok = anchor.tok,
            }
        else
            st.kind = "card"
            st.pending = badge ~= nil
        end
    elseif badge and bkind == "map_node" then
        local header_title = read_map_header_title()
        local node = find_node_label_near_badge(badge, header_title)
        if node then
            local ln = node.line
            local tap_roi = {
                x = ln.x,
                y = math.max(0, ln.y - 140),
                w = math.max(1, ln.w),
                h = 140,
            }
            st.ready = true
            st.kind = "map_node"
            st.map_title = header_title
            st.node_label = node.text
            st.entry = {
                x = ln.x + math.floor(ln.w / 2),
                y = ln.y + math.floor(ln.h / 2),
                w = ln.w,
                h = ln.h,
                tok = ln.tok,
                tap_roi = tap_roi,
            }
        else
            st.kind = "map_node"
            st.pending = true
        end
    elseif badge and bkind == "card" then
        -- 旧卡片版式（无等级/第N节，如终章_序概要、Ordeal Call）：保留模板命中 + 标题 OCR 兜底。
        local title = read_map_card_title()
        local legacy_ok = title ~= "" and title ~= "?"
            and (card.level == nil or title_matches_any_guide(title))
            and card.section_line == nil
        if legacy_ok then
            st.ready = true
            st.kind = "card"
            st.entry = hit_point(badge)
            st.map_title = title
        else
            st.kind = "card"
            st.pending = true
        end
    elseif badge then
        st.kind = bkind
        st.pending = true
    end
    local parts = {}
    for _, p in ipairs({ st.map_title, st.section, st.node_label }) do
        if type(p) == "string" and p ~= "" then parts[#parts + 1] = p end
    end
    st.entry_title = trim(table.concat(parts, " "))
    return st
end

--- 地图画面稳定就绪判定：不仅要求模板命中；卡片版式按 OCR 标题/等级/第N节 + 节点标签，
--- 节点版式按「下一个」模板 + 攻略节点标签。过场/加载帧识别不全会返回 pending 继续等待。
local function map_ready_entry()
    local st = resolve_map_state()
    if not st.ready then return nil, st.kind, st end
    return st.entry, st.kind, st
end

local function is_map_phase()
    if is_settle_overlay() or is_in_battle_prep() then return false end
    if map_ready_entry() ~= nil then return true end
    return match_hit(MAP_TMPL.summary_line, MAP_TH.summary_line, MAP_ROI.summary_line) ~= nil
        or match_hit(MAP_TMPL.summary_alt, MAP_TH.summary_alt, MAP_ROI.summary_alt) ~= nil
        or match_hit(MAP_TMPL.start_notice, MAP_TH.start_notice, MAP_ROI.start_notice) ~= nil
        or match_hit(MAP_TMPL.start_quest_btn, 0.06, MAP_ROI.start_btn) ~= nil
        or match_hit(MAP_TMPL.mash_defeat_warning, MAP_TH.mash_defeat_warning, MAP_ROI.mash_defeat_warning) ~= nil
end

local function is_story_list_page()
    return has_any(ocr_text(LIST_HEADER_ROI), { "主线物语", "剧情", "物语" })
end

local function is_map_or_story_list_page()
    if is_settle_overlay() or is_in_battle_prep() then return false end
    return map_ready_entry() ~= nil or is_story_list_page()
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
    -- 助战/编队/战斗页优先：这些界面也含金色按钮/角色立绘，若不先排除会误命中地图「下一个」模板。
    if is_in_battle_prep() then
        obs.screen = quest_prep.is_battle_page() and "attack" or "support_select"
        return obs
    end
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
    -- 下一步关卡确认弹窗（如「南极 / 该任务没有战斗 / 是否开始任务？」）的「任务开始」按钮。
    -- 必须在败北门控之前：battlecontinue 会误命中同款白色按钮（实机 0.0128 < 0.05）。
    local start_quest = match_hit(MAP_TMPL.start_quest_btn, 0.06, MAP_ROI.start_btn)
    if start_quest then
        obs.screen = "map_dialog"
        obs.map_start_confirm = hit_point(start_quest)
        return obs
    end
    -- 战前警告弹窗（2-7「玛修一旦被击败，将被视为败北」）：文本 mask + 「开始」按钮双证据，
    -- 必须先于败北门控，否则白色「开始」按钮会被 battlecontinue 模板误判为败北续关画面。
    if match_hit(MAP_TMPL.mash_defeat_warning, MAP_TH.mash_defeat_warning, MAP_ROI.mash_defeat_warning) ~= nil then
        local start_btn = match_hit(MAP_TMPL.start_btn, MAP_TH.start_btn, MAP_ROI.start_btn)
        if start_btn then
            obs.screen = "map_dialog"
            obs.map_start_confirm = hit_point(start_btn)
            return obs
        end
    end
    local next_entry, next_kind, next_st = map_ready_entry()
    if next_entry then
        obs.screen = "map_next"
        obs.list_visible = true
        obs.map_next_kind = next_kind
        obs.map_next_entry = next_entry
        obs.map_next_title = next_st and next_st.entry_title or ""
        obs.map_next_label = next_st and next_st.node_label or ""
        return obs
    elseif next_st and next_st.pending then
        -- 模板命中但节点标签/卡片标题尚未 OCR 到：通常是加载/淡入过渡帧，等待画面稳定。
        obs.transition = true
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

--- 战后结算期间可能穿插剧情对话/跳过确认（例如冬木决战胜利后的剧情）。
--- 用统一 story_skip 判定在结算循环里推进：先点「跳过」，再在确认框点「确认」。
local function make_settlement_story_tick()
    local skip_taps = 0
    local confirm_taps = 0
    return function()
        local yes = match_hit(STORY_TMPL.skip_yes, 0.05, STORY_ROI.skip_yes)
        local notice = match_hit(STORY_TMPL.skip_notice, 0.05, STORY_ROI.skip_notice)
        if yes and notice then
            confirm_taps = confirm_taps + 1
            if confirm_taps > 40 then
                error("战后剧情跳过确认次数超限，停机保留现场")
            end
            host.log("info", "确认跳过剧情")
            tap_point(hit_point(yes), "战后剧情: 确认跳过")
            Svc.sleep(600)
            return "handled"
        end
        local skip_check = story_skip.check_story_skip(is_map_phase)
        if skip_check.hit then
            skip_taps = skip_taps + 1
            if skip_taps > 80 then
                error("战后剧情跳过次数超限，停机保留现场")
            end
            host.log("info", "跳过剧情")
            tap_point(hit_point(skip_check.hit), "战后剧情: 跳过")
            Svc.sleep(500)
            return "handled"
        end
        return nil
    end
end

--- 执行本关首场战斗；若败北且启用了令咒/灵脉石续关，则按令咒优先处理，
--- 续关成功后仅复用当前战斗热循环（不重新助战/编队/开战），直到胜利或停止。
--- 返回 (outcome, revive_count)。
local function run_battle_with_revive(args, policy, state)
    local br = quest_prep.run_quest_battle(args)
    if br.outcome == "won" or br.outcome == "cancelled" then
        return br.outcome, 0
    end
    if br.no_revive == true then
        host.log("warn", string.format("攻略 %s 标记为禁续关（如 5-3 存活通关关），拒绝消耗令咒/灵脉石",
            tostring(br.guide_id or "-")))
        return br.outcome, 0
    end
    if not revive.any_enabled(policy) then
        return br.outcome, 0
    end
    if type(br.guide_id) == "string" and br.guide_id ~= "" then
        args._active_guide_id = br.guide_id
    end
    local revives = 0
    local outcome = br.outcome
    local forced_npc = br.forced_npc == true
    while true do
        if revives > 12 then
            error("续关循环超出安全上限，停机保留现场")
        end
        local dec = revive.attempt(policy, state)
        if dec.kind == "not_defeat" then
            if dec.reason then host.log("warn", "续关停止检查: " .. tostring(dec.reason)) end
            return outcome, revives
        end
        if dec.kind ~= "revived" then
            error("续关停止: " .. tostring(dec.reason or "未知原因"))
        end
        revives = revives + 1
        host.log("info", string.format("续关成功（令咒 %d/%d，灵脉石 %d/%d），继续当前战斗",
            state.command_spell_used or 0, policy.command_spell_max or 0,
            state.leyline_stone_used or 0, policy.leyline_stone_max or 0))
        local next_outcome = quest_prep.run_battle_only(args, forced_npc)
        if next_outcome == "won" or next_outcome == "cancelled" then
            return next_outcome, revives
        end
        outcome = next_outcome
    end
end

-- 终章 / Ordeal Call 地图单个「下一个」关卡入口的完整推进：
-- 点入口 → 概要版跳过或编队确认开始 → 战斗（如有）→ 结算 → 回到地图。
-- 返回本次入口触发的战斗场数；所有点击均来自识别命中中心，无写死坐标。
local function run_map_entry_phase(args, route, revive_policy)
    local battles = 0
    local revive_state = revive.new_state()
    local entry_title = ""
    local last_logged_entry_title = ""
    for _ = 1, 120 do
        if Svc.cancelled() ~= 0 then break end
        host.refresh()
        local obs = observe(route)
        -- 关卡卡片标题/节点标签只在「地图/确认弹窗」阶段可读；等到 hand_off_battle 时画面已在助战选择页，
        -- 同一 ROI 会 OCR 出「登录顺序」等列表字样，所以进入助战页之前就缓存标题。
        if obs.screen == "map_next" or obs.screen == "map_dialog" then
            if obs.screen == "map_next" and type(obs.map_next_title) == "string"
                and obs.map_next_title ~= "" then
                entry_title = obs.map_next_title
            elseif entry_title == "" then
                local t = read_map_card_title()
                if t ~= "" then entry_title = t end
            end
            if entry_title ~= "" and entry_title ~= last_logged_entry_title then
                last_logged_entry_title = entry_title
                host.log("info", "地图关卡标题: " .. entry_title)
            end
        end
        local act = story_phase.phase_next(route, obs)
        if act.kind == "pause" then
            error("地图「下一个」推进暂停: " .. tostring(act.reason))
        end
        if act.kind == "tap" then
            if act.is_branch_choice or not act.point then error(tostring(act.message)) end
            -- 标题/节点标签 OCR 会注册大量临时证据 token（环形缓冲 48 格），点击前重新取当前帧证据，
            -- 避免早期 token 被 OCR 行挤出导致 tap_detected 失败。
            if obs.screen == "map_next" and obs.map_next_kind == "card" then
                host.log("info", tostring(act.message))
                local slines = ocr_lines(MAP_ROI.card_section)
                local anchor = nil
                for _, ln in ipairs(slines) do
                    local t = line_text(ln)
                    if string.match(t, "第%s*(%d+)%s*节") then anchor = ln; break end
                end
                if anchor ~= nil and anchor.tok ~= nil then
                    tap_point({
                        x = anchor.x + math.floor(anchor.w / 2),
                        y = anchor.y + math.floor(anchor.h / 2),
                        w = anchor.w, h = anchor.h, tok = anchor.tok,
                    }, "地图推进: " .. tostring(act.message))
                else
                    tap_point(act.point, "地图推进: " .. tostring(act.message))
                end
                Svc.sleep(700)
            elseif obs.screen == "map_next" and obs.map_next_kind == "map_node" then
                local st = resolve_map_state()
                local e = (st and st.ready and st.kind == "map_node") and st.entry or nil
                if e and e.tap_roi and e.tok then
                    host.log("info", tostring(act.message) .. "「" .. tostring(st.node_label) .. "」")
                    local ok, err = host.tap_roi(e.tok, e.tap_roi)
                    if not ok then
                        error("story_push: 地图节点 tap_roi 失败: " .. tostring(err))
                    end
                else
                    host.log("info", tostring(act.message))
                    tap_point(act.point, "地图推进: " .. tostring(act.message))
                end
                Svc.sleep(700)
            else
                host.log("info", tostring(act.message))
                tap_point(act.point, "地图推进: " .. tostring(act.message))
                Svc.sleep(700)
            end
        elseif act.kind == "wait" then
            Svc.sleep(300)
        elseif act.kind == "hand_off_battle" then
            local outcome = run_battle_with_revive({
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
                max_refresh = args.max_refresh,
            }, revive_policy, revive_state)
            if outcome ~= "won" then
                error("地图关卡战前准备或战斗未完成: " .. tostring(outcome))
            end
            battles = battles + 1
            story_phase.mark_battle_completed(route)
            local function is_map_or_list()
                return is_map_or_story_list_page()
            end
            settle.advance_settlement({
                timeout_ms = 60000,
                is_done_page = is_map_or_list,
                is_non_settle_page = function()
                    return is_map_or_list() or is_in_battle_prep()
                end,
                extra_tick = make_settlement_story_tick(),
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
    local revive_policy = {
        command_spell_max = opts_mod.clamp(opts_mod.as_int(o.revive_command_spell, 1), 0, 5),
        leyline_stone_max = opts_mod.clamp(opts_mod.as_int(o.revive_leyline_stone, 2), 0, 5),
    }
    local battle_args_base = {
        times = 1,
        max_turn = math.max(1, opts_mod.as_int(o.max_turn, 40)),
        apples = 0, -- 0 AP 剧情/自由关严禁吃苹果
        strategy = opts_mod.as_str(o.strategy, "auto"),
        battle_profile = opts_mod.as_str(o.battle_profile, "fast"),
        config = opts_mod.as_str(o.config, ""),
        formation_mode = opts_mod.as_str(o.formation_mode, "smart"),
        formation_id = opts_mod.as_str(o.formation_id, ""),
        formation_fallback_auto = opts_mod.as_bool(o.formation_fallback_auto, false),
        formation_fallback_builtin = opts_mod.as_bool(o.formation_fallback_builtin, false),
        max_refresh = opts_mod.clamp(opts_mod.as_int(o.max_refresh, 5), 0, 5),
    }

    local visited = {}
    local map_route = story_phase.create_route()
    local active_title = nil
    local consecutive_title = nil
    local consecutive_count = 0
    local completed = 0
    local battles = 0
    local start_waits = 0

    host.log("info", string.format("story_push 启动（mode=%s, max_battles=%d, 令咒续关=%d, 灵脉石续关=%d）",
        tostring(mode), limit, revive_policy.command_spell_max, revive_policy.leyline_stone_max))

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
            battles = battles + run_map_entry_phase(battle_args_base, map_route, revive_policy)
            completed = completed + 1
        else
            if match_hit(STORY_TMPL.defeated, 0.05, STORY_ROI.defeated) ~= nil
                or match_hit(STORY_TMPL.battle_continue, 0.05, STORY_ROI.battle_continue) ~= nil then
                error("败北/续关画面不在当前受控战斗阶段内，停机保留现场（未消耗资源）")
            end
            -- 中断后从战斗结果/羁绊升级/结算页续跑：先按通用结算推进回到地图或列表。
            local settle_like = settle.is_settle_like(function()
                return is_map_or_story_list_page() or is_in_battle_prep()
            end)
            if settle_like then
                host.log("info", "检测到战斗结果/结算画面，继续推进结算")
                settle.advance_settlement({
                    timeout_ms = 60000,
                    is_done_page = is_map_or_story_list_page,
                    is_non_settle_page = function()
                        return is_map_or_story_list_page() or is_in_battle_prep()
                    end,
                    extra_tick = make_settlement_story_tick(),
                })
            else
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
                    local revive_state = revive.new_state()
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
                            local outcome = run_battle_with_revive({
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
                            }, revive_policy, revive_state)
                            if outcome ~= "won" then
                                error("剧情/自由关战前准备或战斗未完成: " .. tostring(outcome))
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
                                extra_tick = make_settlement_story_tick(),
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
