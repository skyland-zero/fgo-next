-- FGO 选关导航（Lua 版，平移 flows/_shared/map_nav.ts）。
-- 主界面 → 部入口(map/entrance/<part>) → 章节列表(map/entrance/<ch>) →
-- 章节地图(只读 fgo.atlas-locate 反查相机 + places_data 平移点击) →
-- 地点关卡列表(map/<part> / map/quest_enter + AP 上限校验) → 助战选择。
-- 点击全部走 Act.tap_detected 或 host.tap_roi(同帧证据 token, 局部 ROI)；无证据 fail-closed。

local host = require("shared.host")
local json = require("shared.json")
local util = require("shared.util")
local screen = require("shared.screen")
local popup = require("shared.popup")
local scrollbar = require("shared.scrollbar")
local nav_data = require("shared.nav_data")
local special_nav = require("shared.special_nav")
local quest_list_select = require("shared.quest_list_select")
local places_data = require("shared.data.places_data")

local M = {}

local NAV_ROI = {
    chapterSearch = { x = 640, y = 90, w = 590, h = 510 },
    chapterFallback = { x = 1000, y = 100, w = 280, h = 360 },
    manageRoom = { x = 0, y = 0, w = 200, h = 90 },
    nodeSearch = { x = 0, y = 80, w = 1000, h = 620 },
    enterBtn = { x = 850, y = 120, w = 420, h = 180 },
    questFreeCol = { x = 1075, y = 115, w = 36, h = 460 },
    supportHeader = { x = 900, y = 0, w = 380, h = 95 },
    questListAp = { x = 720, y = 100, w = 380, h = 540 },
    mapBody = { x = 32, y = 82, w = 1216, h = 600 },
    listSwipeFrom = { x = 950, y = 520 },
    listSwipeTo = { x = 950, y = 200 },
    mictlanBar = { x = 1088, y = 80, w = 192, h = 520 },
    chapterHeader = { x = 640, y = 0, w = 640, h = 85 },
}

local NAV_TH = {
    chapterEntrance = 0.05,
    atlas = 0.50,
    freeIcon = 0.05,
    nodeMark = 0.08,
    questEnter = 0.04,
    manageRoom = 0.10,
    supportHeader = 0.05,
}

-- FGO-py Map.poly（1280×720 屏幕可点击区域，避开左下御主栏与右下菜单）。
local MAP_POLY = {
    { x = 230, y = 40 },
    { x = 230, y = 200 },
    { x = 40, y = 200 },
    { x = 40, y = 450 },
    { x = 150, y = 450 },
    { x = 220, y = 520 },
    { x = 630, y = 520 },
    { x = 630, y = 680 },
    { x = 980, y = 680 },
    { x = 980, y = 570 },
    { x = 1240, y = 570 },
    { x = 1240, y = 40 },
}

M.ROI = NAV_ROI
M.TH = NAV_TH

local TERMINAL_SCROLL_CACHE_FILE = "terminal_scrollbar_cache.json"

M.DEFAULT_TERMINAL_SCROLL_RATIOS = {
    ["map/entrance/0"] = 0.205,
    ["chaldea_gate/主界面页签-迦勒底之门"] = 0.2035,
    ["grand/entry"] = 0.2328,
    ["map/entrance/5"] = 0.4088,
    ["map/entrance/3-7"] = 0.4414,
    ["map/entrance/3-6"] = 0.476,
    ["map/entrance/3-5"] = 0.5106,
    ["map/entrance/3-4"] = 0.5452,
    ["map/entrance/3-3"] = 0.5792,
    ["map/entrance/3-2"] = 0.614,
    ["map/entrance/3-1"] = 0.6484,
    ["map/entrance/3-0"] = 0.683,
    ["map/entrance/2"] = 0.7539,
    ["map/entrance/1"] = 0.7878,
    ["map/entrance/4"] = 0.8214,
    ["map/entrance/1-0"] = 0.6904,
}

local function is_cancelled()
    return Svc.cancelled() ~= 0
end

local function is_finite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function is_table(v)
    return type(v) == "table" and v ~= json.null
end

local function js_round(v)
    return math.floor(v + 0.5)
end

local function trim_str(s)
    if type(s) ~= "string" then return "" end
    return util.trim(s)
end

local function strip_ws(s)
    local out = tostring(s or ""):gsub("%s+", "")
    out = out:gsub("\227\128\128", "") -- U+3000
    return out
end

local function match(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "map_nav: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function refresh()
    local ok, err = host.refresh()
    if not ok then
        host.log("warn", "map_nav: refresh 失败: " .. tostring(err))
        return false
    end
    return true
end

local function tap_hit(hit, what)
    if not hit or hit.tok == nil then
        host.log("warn", "map_nav: 点击缺少命中证据 token" .. (what and (" (" .. tostring(what) .. ")") or ""))
        return false
    end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "map_nav: tap_detected 失败 rc=" .. tostring(rc)
            .. (what and (" (" .. tostring(what) .. ")") or ""))
        return false
    end
    return true
end

--- 为几何推导点击获取同帧局部证据 token（管理室/后退按钮匹配或地图 OCR 行），无证据返回 nil。
local function acquire_evidence_token()
    local h = match("popup/manage_room_text", NAV_TH.manageRoom, NAV_ROI.manageRoom)
    if h and h.tok ~= nil then return h.tok end
    h = match("后退按钮", screen.TH.back, screen.ROI.back_btn)
    if h and h.tok ~= nil then return h.tok end
    local lines, err = host.ocr_lines(NAV_ROI.mapBody)
    if err then
        host.log("warn", "map_nav: 获取同帧证据 OCR 失败: " .. tostring(err))
        return nil
    end
    if type(lines) == "table" then
        for _, ln in ipairs(lines) do
            if ln.tok ~= nil then return ln.tok end
        end
    end
    return nil
end

local function has_mictlan_bar_text(text)
    if type(text) ~= "string" then return false end
    return string.find(text, "第九层", 1, true) ~= nil
        or string.find(text, "第八层", 1, true) ~= nil
        or string.find(text, "第一层", 1, true) ~= nil
end

local function in_map_polygon(px, py)
    local inside = false
    local j = #MAP_POLY
    for i = 1, #MAP_POLY do
        local pi = MAP_POLY[i]
        local pj = MAP_POLY[j]
        if (pi.y > py) ~= (pj.y > py) then
            local x_cross = ((pj.x - pi.x) * (py - pi.y)) / (pj.y - pi.y) + pi.x
            if px < x_cross then inside = not inside end
        end
        j = i
    end
    return inside
end

local function compute_pan_drag(cam_x, cam_y, tgt_x, tgt_y)
    local vx = tgt_x - cam_x
    local vy = tgt_y - cam_y
    local scale = 0.5
    if vx ~= 0 then scale = math.min(scale, 590.0 / math.abs(vx)) end
    if vy ~= 0 then scale = math.min(scale, 310.0 / math.abs(vy)) end
    vx = vx * scale
    vy = vy * scale
    return {
        from_x = 640 + vx,
        from_y = 360 + vy,
        to_x = 640 - vx,
        to_y = 360 - vy,
        boosted = false,
    }
end

local function boost_pan_drag(drag)
    local function clamp(v, lo, hi)
        return math.max(lo, math.min(hi, v))
    end
    local half_x = clamp((drag.from_x - drag.to_x) * 0.675, -0.3 * 1280, 0.3 * 1280)
    local half_y = clamp((drag.from_y - drag.to_y) * 0.675, -0.34 * 720, 0.34 * 720)
    return {
        from_x = 640 + half_x,
        from_y = 360 + half_y,
        to_x = 640 - half_x,
        to_y = 360 - half_y,
        boosted = true,
    }
end

local function is_at_support()
    return match("support/header_select", NAV_TH.supportHeader, NAV_ROI.supportHeader) ~= nil
end

local function locate_atlas(atlas_key)
    local ok, raw, err = pcall(host.call_native, "fgo.atlas-locate", {
        atlas = atlas_key,
        threshold = NAV_TH.atlas,
    })
    if not ok then
        host.log("warn", "map_nav: fgo.atlas-locate 调用失败: " .. tostring(raw))
        return nil
    end
    if err then
        host.log("warn", "map_nav: fgo.atlas-locate 调用失败: " .. tostring(err))
        return nil
    end
    if not is_table(raw) then return nil end
    return {
        found = raw.found == true,
        score = type(raw.score) == "number" and raw.score or 1.0,
        x = type(raw.x) == "number" and raw.x or nil,
        y = type(raw.y) == "number" and raw.y or nil,
        coord_w = type(raw.coord_w) == "number" and raw.coord_w or nil,
        coord_h = type(raw.coord_h) == "number" and raw.coord_h or nil,
        error = type(raw.error) == "string" and raw.error or nil,
    }
end

local function fullwidth_digits_to_ascii(s)
    return (s:gsub("\239\188(.)", function(c)
        local b = string.byte(c)
        if b >= 0x90 and b <= 0x99 then
            return string.char(48 + b - 0x90)
        end
        return "\239\188" .. c
    end))
end

--- 从 ocrLines 读取目标行或首行显示的 AP 数值；读不清或冲突返回 null。
local function parse_displayed_ap(lines, target_y)
    local candidates = {}
    for _, ln in ipairs(lines or {}) do
        if target_y ~= nil and (ln.y < target_y - 15 or ln.y > target_y + 125) then
            -- skip unrelated row
        else
            local norm = fullwidth_digits_to_ascii(strip_ws(ln.text))
            local digits = norm:match("^[Aa][Pp]:?(%d+)$") or norm:match("^消耗[Aa][Pp]:?(%d+)$")
            if digits then
                candidates[#candidates + 1] = tonumber(digits)
            elseif norm:match("^[Aa][Pp][OoQqDd]?$") or norm:match("^消耗[Aa][Pp][OoQqDd]?$") then
                -- 黄字 AP 0 常被误读为 APO/APQ/APD，严禁猜 0。
                return nil
            end
        end
    end
    if #candidates == 1 then return candidates[1] end
    return nil
end

local function find_entrance_on_screen(template_name)
    return match(template_name, NAV_TH.chapterEntrance, NAV_ROI.chapterSearch)
        or match(template_name, NAV_TH.chapterEntrance, NAV_ROI.chapterFallback)
end

local function wait_chapter_area_settled(initial_ms)
    if initial_ms == nil then initial_ms = 350 end
    if initial_ms > 0 then Svc.sleep(initial_ms) end
    local deadline = Svc.now_ms() + 1800
    refresh()
    local prev = host.snapshot(NAV_ROI.chapterSearch)
    while not is_cancelled() and Svc.now_ms() < deadline do
        Svc.sleep(200)
        refresh()
        if prev ~= nil then
            local ratio = host.diff_ratio(prev, NAV_ROI.chapterSearch)
            if ratio ~= nil and ratio < 0.008 then return end
        end
        prev = host.snapshot(NAV_ROI.chapterSearch)
    end
end

--- 确认点击入口后原入口已消失且目标列表动画落定（防滑动惯性吞点击）。
local function tap_entrance_confirmed(template_name, initial_hit)
    local hit = initial_hit
    for attempt = 0, 2 do
        if is_cancelled() then break end
        wait_chapter_area_settled(attempt == 0 and 350 or 150)
        refresh()
        local cur = find_entrance_on_screen(template_name)
        if not cur and attempt > 0 then return true end
        if cur then hit = cur end
        if not hit then return true end
        if cur then
            if not tap_hit(hit, "入口 " .. template_name) then return false end
        else
            -- 刷新后旧命中 token 已过期；仅用同帧证据 token 点击原命中坐标，无证据 fail-closed。
            local tok = acquire_evidence_token()
            if not tok then
                host.log("warn", "map_nav: 点击入口 " .. template_name .. " 缺少同帧证据，fail-closed")
                return false
            end
            local ok, terr = host.tap_roi(tok, { x = hit.x, y = hit.y, w = 1, h = 1 })
            if not ok then
                host.log("warn", "map_nav: 点击入口 " .. template_name .. " 失败: " .. tostring(terr))
                return false
            end
        end
        local deadline = Svc.now_ms() + 2600
        while not is_cancelled() and Svc.now_ms() < deadline do
            Svc.sleep(260)
            refresh()
            if screen.handle_network_error() then
                -- network popup handled; keep polling
            elseif not find_entrance_on_screen(template_name) then
                wait_chapter_area_settled(500)
                return true
            end
        end
    end
    return find_entrance_on_screen(template_name) == nil
end

local function read_scroll_cache()
    local ok, res = pcall(function()
        local raw = host.read_data(TERMINAL_SCROLL_CACHE_FILE)
        if raw == false or raw == nil or type(raw) ~= "string" or raw == "" then
            return { version = 1, entries = {} }
        end
        local parsed = json.decode(raw)
        if not is_table(parsed) or not is_table(parsed.entries) then
            return { version = 1, entries = {} }
        end
        local entries = {}
        for k, v in pairs(parsed.entries) do
            if type(k) == "string" then entries[k] = v end
        end
        return { version = 1, entries = entries }
    end)
    if not ok then return { version = 1, entries = {} } end
    return res
end

local function save_scroll_cache_entry(template_name, hit)
    local pos = scrollbar.get_scrollbar_thumb_pos()
    if not pos or not is_finite(pos.ratio) then return end
    local store = read_scroll_cache()
    local prev = store.entries[template_name]
    if not is_table(prev) then prev = nil end
    local center_dist = math.abs(hit.y - 360)
    local prev_dist = math.huge
    if prev and is_finite(prev.hitY) then
        prev_dist = math.abs(prev.hitY - 360)
    end
    local shifted = true
    if prev then
        if is_finite(prev.ratio) then
            shifted = math.abs(pos.ratio - prev.ratio) > 0.08
        else
            shifted = false
        end
    end
    if (not prev) or shifted or center_dist < prev_dist - 12 then
        local ratio_rounded = tonumber(string.format("%.4f", pos.ratio)) or pos.ratio
        local hit_y_rounded = js_round(hit.y)
        local now_ms = Svc.now_ms()
        store.entries[template_name] = {
            ratio = ratio_rounded,
            hitY = hit_y_rounded,
            updatedAt = math.floor(now_ms or 0),
        }
        local enc_ok, encoded = pcall(json.encode, store)
        if enc_ok then
            local wr_ok, wr = pcall(host.write_data, TERMINAL_SCROLL_CACHE_FILE, encoded)
            if wr_ok and wr then
                host.log("info", string.format(
                    "map_nav: 记录入口 %s 滚动条位置 ratio=%.3f (hitY=%d)",
                    tostring(template_name), pos.ratio, hit_y_rounded))
            end
        end
    end
end

local function try_tap_chapter(template_name, max_scrolls)
    wait_chapter_area_settled(200)
    local poll_end = Svc.now_ms() + 1000
    while not is_cancelled() do
        refresh()
        local net = screen.handle_network_error()
        if not net then
            local immediate = find_entrance_on_screen(template_name)
            if immediate then
                save_scroll_cache_entry(template_name, immediate)
                if tap_entrance_confirmed(template_name, immediate) then return "tapped" end
                host.log("warn", "map_nav: 点击入口 " .. template_name .. " 后未确认进入，继续重试")
                return "missing"
            end
            if Svc.now_ms() >= poll_end then break end
            Svc.sleep(250)
        end
    end

    local cached = read_scroll_cache().entries[template_name]
    local valid_cached = nil
    if is_table(cached) and is_finite(cached.ratio) and cached.ratio >= 0 and cached.ratio <= 1 then
        valid_cached = cached.ratio
    end
    local target_ratio = valid_cached
    if target_ratio == nil then target_ratio = M.DEFAULT_TERMINAL_SCROLL_RATIOS[template_name] end
    if target_ratio ~= nil and is_finite(target_ratio) and target_ratio >= 0 and target_ratio <= 1 then
        local src_label = valid_cached ~= nil and "缓存" or "默认"
        host.log("info", string.format(
            "map_nav: 尝试跳转到 %s %s滚动条位置 ratio=%.3f",
            tostring(template_name), src_label, target_ratio))
        local jok, jump_res = pcall(scrollbar.jump_scrollbar_to_ratio, target_ratio, {
            swipe_ms = 320,
            hold_ms = 120,
            settle_ms = 400,
        })
        if not jok then
            if is_cancelled() then return "cancelled" end
            host.log("warn", "map_nav: 滚动条跳转失败: " .. tostring(jump_res))
        elseif jump_res then
            wait_chapter_area_settled(200)
            local jumped = find_entrance_on_screen(template_name)
            if jumped then
                save_scroll_cache_entry(template_name, jumped)
                if tap_entrance_confirmed(template_name, jumped) then return "tapped" end
                host.log("warn", "map_nav: 跳转后点击入口 " .. template_name .. " 未确认进入，继续回顶扫描")
            else
                host.log("info", "map_nav: " .. src_label .. "位置未见 " .. template_name .. "，回退回顶往下扫描")
            end
        end
    end

    local st_ok, st_err = pcall(scrollbar.scroll_to_top)
    if not st_ok then
        if is_cancelled() then return "cancelled" end
        host.log("warn", "map_nav: scrollToTop 失败: " .. tostring(st_err))
    end
    local last_fp = ""
    local same_fp = 0
    local i = 0
    while i <= max_scrolls do
        if is_cancelled() then return "cancelled" end
        refresh()
        local net = screen.handle_network_error()
        if not net then
            local hit = find_entrance_on_screen(template_name)
            if hit then
                save_scroll_cache_entry(template_name, hit)
                if tap_entrance_confirmed(template_name, hit) then return "tapped" end
                host.log("warn", "map_nav: 点击入口 " .. template_name .. " 后原入口仍在屏幕上")
                return "missing"
            end
            if scrollbar.is_scrollbar_at_bottom() then return "missing" end
            local fp, fp_err = host.image_fingerprint(NAV_ROI.chapterSearch)
            if fp == nil then
                host.log("warn", "map_nav: image_fingerprint 失败: " .. tostring(fp_err))
                return "missing"
            end
            if fp == last_fp then
                same_fp = same_fp + 1
                if same_fp >= 2 then return "missing" end
            else
                same_fp = 0
                last_fp = fp
            end
            if i < max_scrolls then
                host.swipe(
                    NAV_ROI.listSwipeFrom.x / 1280,
                    NAV_ROI.listSwipeFrom.y / 720,
                    NAV_ROI.listSwipeTo.x / 1280,
                    NAV_ROI.listSwipeTo.y / 720,
                    260,
                    150)
                Svc.sleep(550)
            end
            i = i + 1
        end
    end
    return "missing"
end

local function pan_and_tap_place(atlas_key, target_x, target_y, place_key, allow_anchor_fallback)
    if allow_anchor_fallback == nil then allow_anchor_fallback = false end
    local max_pans = 16
    local pans = 0
    local locate_failures = 0
    local last_cam_x = nil
    local last_cam_y = nil
    local last_drag = nil
    local boosted = false

    for step = 0, 35 do
        if is_cancelled() then return "cancelled" end
        repeat
            refresh()
            if screen.handle_network_error() then break end

            local loc = locate_atlas(atlas_key)
            if not loc or not loc.found or loc.x == nil or loc.y == nil then
                if loc and loc.error == "AtlasMissing" then
                    host.log("warn", "map_nav: 缺少地图模板 map/atlas/" .. atlas_key .. ".png，标记 unavailable")
                    return "unavailable"
                end
                locate_failures = locate_failures + 1
                if locate_failures >= 6 then
                    local level = allow_anchor_fallback and "warn" or "error"
                    local score_s = (loc and type(loc.score) == "number") and string.format("%.3f", loc.score) or "err"
                    host.log(level, "map_nav: atlas(" .. atlas_key .. ") 连续定位失败（score=" .. score_s .. "）"
                        .. (allow_anchor_fallback and "，尝试地名锚点回退" or "，fail-closed"))
                    return "failed"
                end
                Svc.sleep(400)
                break
            end
            locate_failures = 0
            if step == 0 and loc.coord_w and loc.coord_h
                and loc.coord_w ~= 0 and loc.coord_h ~= 0 then
                local max_dim = math.max(loc.coord_w, loc.coord_h)
                max_pans = math.min(math.max(math.floor(max_dim / 110), 16), 30)
                host.log("info", string.format(
                    "map_nav: atlas(%s) 定位成功 score=%.3f cam=(%d,%d)",
                    atlas_key, loc.score, js_round(loc.x), js_round(loc.y)))
            end

            local screen_x = 640 + (target_x - loc.x)
            local screen_y = 360 + (target_y - loc.y)
            if in_map_polygon(screen_x, screen_y) then
                local tx = js_round(screen_x)
                local ty = js_round(screen_y)
                host.log("info", string.format("map_nav: 地点 %s 在可点区域内，点击 (%d,%d)", tostring(place_key), tx, ty))
                local tok = acquire_evidence_token()
                if not tok then
                    host.log("error", "map_nav: 地点点击缺少同帧证据 token，fail-closed")
                    return "failed"
                end
                local ok, terr = host.tap_roi(tok, { x = tx - 20, y = ty - 20, w = 40, h = 40 })
                if not ok then
                    host.log("error", "map_nav: 地点点击失败: " .. tostring(terr))
                    return "failed"
                end
                Svc.sleep(1300)
                return "tapped"
            end

            if last_cam_x ~= nil and last_cam_y ~= nil then
                local moved = math.sqrt((loc.x - last_cam_x) ^ 2 + (loc.y - last_cam_y) ^ 2)
                if moved < 4.0 then
                    if not boosted then
                        boosted = true
                        pans = pans + 1
                        local d = boost_pan_drag(last_drag or compute_pan_drag(loc.x, loc.y, target_x, target_y))
                        last_drag = d
                        last_cam_x = loc.x
                        last_cam_y = loc.y
                        host.swipe(
                            d.from_x / 1280, d.from_y / 720,
                            d.to_x / 1280, d.to_y / 720,
                            260, 140)
                        Svc.sleep(400)
                        break
                    end
                    host.log("error", "map_nav: 地图平移停滞，无法把 " .. tostring(place_key) .. " 移入可点区域")
                    return "failed"
                end
            end
            boosted = false
            if pans >= max_pans then
                host.log("error", "map_nav: 地图平移达到上限 (" .. tostring(max_pans) .. ")，无法抵达 " .. tostring(place_key))
                return "failed"
            end
            pans = pans + 1
            local d = compute_pan_drag(loc.x, loc.y, target_x, target_y)
            last_drag = d
            last_cam_x = loc.x
            last_cam_y = loc.y
            host.swipe(
                d.from_x / 1280, d.from_y / 720,
                d.to_x / 1280, d.to_y / 720,
                260, 140)
            Svc.sleep(400)
        until true
    end
    host.log("error", "map_nav: 地图平移步数超限，无法抵达 " .. tostring(place_key))
    return "failed"
end

local function is_quest_list_visible(part)
    if screen.is_main_interface() then return false end
    local icon_part = part
    if icon_part == nil or icon_part == "" or icon_part == "4" then icon_part = "3" end
    if match("map/" .. icon_part, NAV_TH.freeIcon, NAV_ROI.questFreeCol) ~= nil then return true end
    return match("map/quest_enter", NAV_TH.questEnter, quest_list_select.ROI) ~= nil
end

local function median(values)
    local sorted = {}
    for i = 1, #values do sorted[i] = values[i] end
    table.sort(sorted, function(a, b) return a < b end)
    local mid = math.floor(#sorted / 2)
    if #sorted % 2 == 1 then
        return sorted[mid + 1]
    end
    return (sorted[mid] + sorted[mid + 1]) / 2
end

local function find_matching_ocr_lines(lines, target_names, exclude_right_bar_x)
    local norms = {}
    for _, name in ipairs(target_names or {}) do
        local n = nav_data.normalize_spot_label(name)
        if n ~= "" then norms[#norms + 1] = n end
    end
    if #norms == 0 then return {} end
    local hits = {}
    for _, ln in ipairs(lines or {}) do
        if exclude_right_bar_x ~= nil and ln.x >= exclude_right_bar_x then
            -- excluded right elevator bar column
        else
            local txt = nav_data.normalize_spot_label(ln.text)
            if txt ~= "" then
                local matched = false
                for _, n in ipairs(norms) do
                    if txt == n then
                        matched = true
                        break
                    end
                end
                if matched then hits[#hits + 1] = ln end
            end
        end
    end
    return hits
end

--- 无 map/atlas/*.png 的通用 2D 地图导航（用可见地点名反推平移向量）。
local function pan_with_label_anchors(war_id, target, max_pans)
    if max_pans == nil then max_pans = 18 end
    local bundle = nav_data.get_all_war_spots(war_id, target.map_id)
    if not bundle or #bundle.spots == 0 then
        host.log("warn", string.format(
            "map_nav: Atlas war=%s map=%s 无地点几何数据",
            tostring(war_id), tostring(target.map_id)))
        return "unavailable"
    end

    local name_to_spots = {}
    for _, sp in ipairs(bundle.spots) do
        for _, nm in ipairs(nav_data.get_spot_display_names(sp)) do
            local k = nav_data.normalize_spot_label(nm)
            if k ~= "" then
                local arr = name_to_spots[k]
                if not arr then
                    arr = {}
                    name_to_spots[k] = arr
                end
                arr[#arr + 1] = sp
            end
        end
    end

    local target_names = nav_data.get_spot_display_names(target)
    local scale = special_nav.DEFAULT_ATLAS_TO_SCREEN_SCALE
    local last_sig = ""
    local stagnant = 0
    local pan = 0
    while pan <= max_pans do
        if is_cancelled() then return "cancelled" end
        refresh()
        if screen.handle_network_error() then
            -- keep same pan counter on network retry
        else
            local lines, oerr = host.ocr_lines(NAV_ROI.mapBody)
            if not lines then
                host.log("warn", "map_nav: 锚点导航 OCR 失败: " .. tostring(oerr))
                return "failed"
            end
            local sig_parts = {}
            for _, l in ipairs(lines) do
                sig_parts[#sig_parts + 1] = nav_data.normalize_spot_label(l.text)
                    .. "@" .. tostring(js_round(l.x / 20)) .. ":" .. tostring(js_round(l.y / 20))
            end
            local sig = table.concat(sig_parts, "|")

            local off_x = {}
            local off_y = {}
            for _, ln in ipairs(lines) do
                local key = nav_data.normalize_spot_label(ln.text)
                local cands = name_to_spots[key]
                if cands and #cands == 1 then
                    local a = cands[1]
                    if not (a.id == target.id and target.dupName) then
                        off_x[#off_x + 1] = ln.x + ln.w / 2 - a.x * scale
                        off_y[#off_y + 1] = ln.y + ln.h / 2 - a.y * scale
                    end
                end
            end

            local direct_hits = find_matching_ocr_lines(lines, target_names)
            if #direct_hits > 0 then
                local chosen = nil
                if not target.dupName and #direct_hits == 1 then
                    chosen = direct_hits[1]
                elseif #off_x > 0 then
                    local pred_x = target.x * scale + median(off_x)
                    local pred_y = target.y * scale + median(off_y)
                    local best_dist = math.huge
                    for _, h in ipairs(direct_hits) do
                        local cx = h.x + h.w / 2
                        local cy = h.y + h.h / 2
                        local d = math.sqrt((cx - pred_x) ^ 2 + (cy - pred_y) ^ 2)
                        if d < 140 and d < best_dist then
                            best_dist = d
                            chosen = h
                        end
                    end
                end
                if chosen then
                    local cx = chosen.x + chosen.w / 2
                    local cy = chosen.y + chosen.h / 2
                    if in_map_polygon(cx, cy) then
                        host.log("info", string.format(
                            "map_nav: 锚点导航命中「%s」(spot=%s, dup=%s) (%d,%d)",
                            tostring(chosen.text), tostring(target.id), tostring(target.dupName),
                            js_round(cx), js_round(cy)))
                        local ok, terr = host.tap_roi(chosen.tok, {
                            x = chosen.x,
                            y = chosen.y,
                            w = math.max(20, chosen.w),
                            h = math.max(20, chosen.h),
                        })
                        if not ok then
                            host.log("error", "map_nav: 锚点点击失败: " .. tostring(terr))
                            return "failed"
                        end
                        Svc.sleep(1300)
                        return "tapped"
                    end
                elseif target.dupName then
                    host.log("warn", string.format(
                        "map_nav: 重名地点「%s」缺乏唯一邻近锚点，暂不盲点", tostring(target.name)))
                end
            end

            if pan >= max_pans then break end
            if sig ~= "" and sig == last_sig then
                stagnant = stagnant + 1
                if stagnant >= 2 then
                    host.log("error", string.format(
                        "map_nav: 锚点拖图连续停滞，未能定位 spot=%s（%s）",
                        tostring(target.id), tostring(target.name)))
                    return "failed"
                end
            else
                stagnant = 0
                last_sig = sig
            end

            if #off_x == 0 then
                host.log("warn", string.format(
                    "map_nav: 当前屏未找到唯一锚点（war=%s map=%s），暂不盲拖",
                    tostring(war_id), tostring(target.map_id)))
                return "unavailable"
            end
            local pred_x = target.x * scale + median(off_x)
            local pred_y = target.y * scale + median(off_y)
            local d = compute_pan_drag(640, 360, pred_x, pred_y)
            host.swipe(
                d.from_x / 1280, d.from_y / 720,
                d.to_x / 1280, d.to_y / 720,
                260, 140)
            Svc.sleep(450)
            pan = pan + 1
        end
    end
    host.log("error", "map_nav: 锚点拖图超上限 (" .. tostring(max_pans) .. ")，未能定位 spot=" .. tostring(target.id))
    return "failed"
end

--- LB7 纳维·米克特兰（war 311）9 层电梯直跳 + 屏蔽右侧层栏后按地名点击。
local function navigate_mictlan_spot(spot)
    local ov = special_nav.MICTLAN_SPOT_LAYERS[spot.id]
    if not ov then
        host.log("warn", string.format(
            "map_nav: LB7 spot=%s（%s）未登记所在层，标记 unavailable",
            tostring(spot.id), tostring(spot.name)))
        return "unavailable"
    end
    if is_cancelled() then return "cancelled" end

    local bar_ready = false
    local bar_tok = nil
    for _ = 0, 11 do
        if is_cancelled() then break end
        refresh()
        local lines, oerr = host.ocr_lines(NAV_ROI.mictlanBar)
        if not lines then
            host.log("warn", "map_nav: LB7 电梯栏 OCR 失败: " .. tostring(oerr))
            return "failed"
        end
        local parts = {}
        local tok = nil
        for _, l in ipairs(lines) do
            parts[#parts + 1] = l.text or ""
            if tok == nil and has_mictlan_bar_text(l.text) then tok = l.tok end
        end
        local bar_txt = table.concat(parts, " ")
        if has_mictlan_bar_text(bar_txt) then
            bar_ready = true
            if tok == nil then
                for _, l in ipairs(lines) do
                    if l.tok ~= nil then tok = l.tok; break end
                end
            end
            bar_tok = tok
            break
        end
        Svc.sleep(500)
    end
    if not bar_ready then
        host.log("warn", "map_nav: LB7 右侧电梯栏未在超时内出现，fail-closed")
        return "unavailable"
    end
    if bar_tok == nil then
        host.log("error", "map_nav: LB7 电梯栏点击缺少同帧证据 token，fail-closed")
        return "failed"
    end
    local ty = special_nav.MICTLAN_ELEVATOR.tap_y(ov.layer)
    host.log("info", string.format(
        "map_nav: LB7 切换至第 %s 层（spot=%s %s）",
        tostring(ov.layer), tostring(spot.id), tostring(spot.name)))
    local tok_ok, tok_err = host.tap_roi(bar_tok, {
        x = special_nav.MICTLAN_ELEVATOR.tap_x - 18,
        y = ty - 16,
        w = 36,
        h = 32,
    })
    if not tok_ok then
        host.log("error", "map_nav: LB7 电梯层按钮点击失败: " .. tostring(tok_err))
        return "failed"
    end
    Svc.sleep(2600)
    if is_cancelled() then return "cancelled" end
    refresh()
    local names = nav_data.get_spot_display_names(spot)
    local lines, oerr = host.ocr_lines({
        x = 32,
        y = 82,
        w = special_nav.MICTLAN_ELEVATOR.right_bar_min_x - 32,
        h = 600,
    })
    if not lines then
        host.log("warn", "map_nav: LB7 地点 OCR 失败: " .. tostring(oerr))
        return "failed"
    end
    local hits = find_matching_ocr_lines(lines, names, special_nav.MICTLAN_ELEVATOR.right_bar_min_x)
    if #hits == 1 then
        local h = hits[1]
        local ok, terr = host.tap_roi(h.tok, {
            x = h.x,
            y = h.y,
            w = math.max(20, h.w),
            h = math.max(20, h.h),
        })
        if not ok then
            host.log("error", "map_nav: LB7 地点点击失败: " .. tostring(terr))
            return "failed"
        end
        Svc.sleep(1300)
        return "tapped"
    end
    if ov.x ~= nil and ov.y ~= nil then
        local tok = nil
        for _, l in ipairs(lines) do
            if l.tok ~= nil then tok = l.tok; break end
        end
        if tok == nil then
            host.log("error", "map_nav: LB7 落点点击缺少同帧证据 token，fail-closed")
            return "failed"
        end
        local ok, terr = host.tap_roi(tok, { x = ov.x - 20, y = ov.y - 20, w = 40, h = 40 })
        if not ok then
            host.log("error", "map_nav: LB7 落点点击失败: " .. tostring(terr))
            return "failed"
        end
        Svc.sleep(1300)
        return "tapped"
    end
    if #hits == 0 then
        local dump_parts = {}
        for _, l in ipairs(lines) do
            dump_parts[#dump_parts + 1] = string.format(
                "%s@(%s,%s,%sx%s)", tostring(l.text), tostring(l.x), tostring(l.y), tostring(l.w), tostring(l.h))
        end
        local dump = table.concat(dump_parts, " | ")
        host.log("warn", string.format(
            "map_nav: LB7 第 %s 层未唯一识别到「%s」（hits=0）lines=[%s]",
            tostring(ov.layer), tostring(spot.name), dump))
    else
        host.log("warn", string.format(
            "map_nav: LB7 第 %s 层「%s」命中歧义（hits=%d），fail-closed",
            tostring(ov.layer), tostring(spot.name), #hits))
    end
    return "unavailable"
end

--- 尝试导航进入目标章节 + 地点 + 关卡，停在助战选择界面。
function M.navigate_to_quest(opts)
    opts = opts or {}
    local war_id = opts.war_id
    local quest_name = trim_str(opts.quest_name)
    local expected_max_ap = opts.expected_max_ap
    local atlas_spot = nil

    -- 1) 若传入 questId，从 world_nav.fnav 反查归属 war / spot / 关卡名 / AP。
    if opts.quest_id ~= nil then
        local ql = nav_data.get_nav_quest(opts.quest_id)
        if not ql or ql.found ~= true or not ql.quest or not ql.spot or ql.warId == nil then
            host.log("warn", string.format(
                "map_nav: world_nav 未找到 questId=%s，标记 unavailable", tostring(opts.quest_id)))
            return "unavailable"
        end
        if war_id == nil then war_id = ql.warId end
        atlas_spot = ql.spot
        if quest_name == "" then quest_name = tostring(ql.quest.name or "") end
        if expected_max_ap == nil and type(ql.quest.consume) == "number" and ql.quest.consume >= 0 then
            expected_max_ap = ql.quest.consume
        end
    end

    local ch = trim_str(opts.chapter)
    if war_id == nil and ch ~= "" then
        war_id = special_nav.ATLAS_KEY_TO_WAR_ID[ch]
    end
    local binding = nil
    if war_id ~= nil then binding = special_nav.ATLAS_MAP_BINDINGS[war_id] end
    if ch == "" and binding then ch = binding.atlas_key end
    if ch == "" and war_id ~= nil and special_nav.CHAPTER_ENTRANCE_KEYS[war_id] ~= nil then
        ch = special_nav.CHAPTER_ENTRANCE_KEYS[war_id]
    end
    if ch == "" and war_id == nil then
        host.log("error", "map_nav: chapter 与 warId/questId 不能同时为空")
        return "failed"
    end

    -- 2) 查询 Atlas war 元信息与特例路由模式。
    local war_res = nil
    if war_id ~= nil then
        war_res = nav_data.get_nav_war(war_id, { include_quests = false, limit = 1 })
    end
    local war_meta = nil
    if war_res and war_res.found then war_meta = war_res.war end
    if war_meta and war_meta.unreleasedCn then
        host.log("warn", string.format(
            "map_nav: war=%s（%s）在国服数据中尚未开放，跳过",
            tostring(war_id), tostring(war_meta.name)))
        return "unavailable"
    end
    local nav_mode = "map"
    if war_id ~= nil then
        nav_mode = special_nav.resolve_war_nav_mode(
            war_id,
            war_meta and war_meta.parentWarId,
            war_meta and war_meta.has2dMap)
    end
    if nav_mode == "list" then
        host.log("warn", string.format(
            "map_nav: war=%s 属于列表型 UI（如冠位/圣诞/迦勒底之门），不走章节地图", tostring(war_id)))
        return "unavailable"
    end

    -- 若未由 questId 拿到 spot，尝试按 spotId / spotName 从 Atlas 解析。
    if not atlas_spot and war_id ~= nil then
        if opts.spot_id ~= nil then
            local all = nav_data.get_all_war_spots(war_id)
            if all then
                for _, s in ipairs(all.spots) do
                    if s.id == opts.spot_id then
                        atlas_spot = s
                        break
                    end
                end
            end
        elseif opts.spot_name ~= nil and opts.spot_name ~= "" then
            local matches = nav_data.find_nav_spots_by_name(war_id, opts.spot_name, nil, false)
            if #matches == 1 then
                atlas_spot = matches[1]
            elseif #matches > 1 then
                host.log("warn", string.format(
                    "map_nav: war=%s 地点名「%s」重名（%d 处），请传 spotId/questId 消歧",
                    tostring(war_id), tostring(opts.spot_name), #matches))
                return "unavailable"
            end
        end
    end

    local part = ""
    if ch ~= "" then part = ch:match("^([^-]*)") or "" end
    local place_key = trim_str(opts.place)
    local place_entry = nil
    if place_key ~= "" then
        place_entry = places_data.find_place("map", place_key)
            or places_data.find_place("mictlan", place_key)
            or places_data.find_place("ordael", place_key)
    end

    local war_label = war_id ~= nil and tostring(war_id) or "-"
    local ch_label = ch ~= "" and ch or "-"
    local place_label = place_key ~= "" and place_key or "-"
    local spot_label = atlas_spot and tostring(atlas_spot.id) or "-"
    host.log("info", string.format(
        "map_nav: 导航目标 war=%s mode=%s ch=%s place=%s spot=%s quest=%s",
        war_label, tostring(nav_mode), ch_label, place_label, spot_label, tostring(quest_name)))

    refresh()
    if is_at_support() then return "arrived" end

    -- list_only（大奥/虚数海沟/SE.RA.PH）：不自动跨层寻路；仅在已停留在列表页时直接选关。
    if nav_mode == "list_only" and not is_quest_list_visible(part) then
        host.log("warn", string.format(
            "map_nav: war=%s 为迷宫/机关常驻物语（list_only），请先手动停在目标房间/列表", tostring(war_id)))
        return "unavailable"
    end

    -- 若已在目标关卡列表或目标地图内，直接跳过前置导航。
    local already_on_quest_list = (not opts._skip_existing_quest_list) and is_quest_list_visible(part)
    local manage_room_hit = nil
    if not already_on_quest_list then
        manage_room_hit = match("popup/manage_room_text", NAV_TH.manageRoom, NAV_ROI.manageRoom)
    end
    local on_map_header = manage_room_hit ~= nil
    local already_on_target_map = false
    if on_map_header and nav_mode == "mictlan" then
        local lines = host.ocr_lines(NAV_ROI.mictlanBar)
        local bar_parts = {}
        if type(lines) == "table" then
            for _, l in ipairs(lines) do bar_parts[#bar_parts + 1] = l.text or "" end
        end
        local bar_text = table.concat(bar_parts, " ")
        already_on_target_map = has_mictlan_bar_text(bar_text)
        if already_on_target_map then
            host.log("info", "map_nav: 已确认当前位于 LB7（纳维·米克特兰）地图")
        end
    elseif on_map_header and ch ~= "" and binding then
        local loc = locate_atlas(ch)
        local found_s = (loc and tostring(loc.found)) or "false"
        local score_s = (loc and type(loc.score) == "number") and string.format("%.3f", loc.score) or "null"
        local x_s = (loc and loc.x ~= nil) and tostring(loc.x) or "?"
        local y_s = (loc and loc.y ~= nil) and tostring(loc.y) or "?"
        local err_s = (loc and loc.error ~= nil) and tostring(loc.error) or ""
        host.log("info", string.format(
            "map_nav: 检测到地图「管理室」，atlas(%s) found=%s score=%s pos=(%s,%s) err=%s",
            ch, found_s, score_s, x_s, y_s, err_s))
        already_on_target_map = loc ~= nil and loc.found == true
    elseif (not already_on_quest_list) and (not screen.is_main_interface())
        and nav_mode == "map" and ch == "" and war_meta then
        local lines = host.ocr_lines(NAV_ROI.chapterHeader)
        local header_parts = {}
        if type(lines) == "table" then
            for _, l in ipairs(lines) do header_parts[#header_parts + 1] = l.text or "" end
        end
        local header_txt = nav_data.normalize_spot_label(table.concat(header_parts, ""))
        local title_key = nav_data.normalize_spot_label(tostring(war_meta.name or ""))
        if title_key ~= "" and string.find(header_txt, title_key, 1, true) then
            already_on_target_map = true
            host.log("info", string.format(
                "map_nav: 标题核验已位于 %s（war=%s）地图，直接走锚点平移",
                tostring(war_meta.name), tostring(war_id)))
        end
    end

    if not already_on_quest_list and not already_on_target_map then
        if ch == "" then
            host.log("warn", string.format(
                "map_nav: war=%s 无章节入口模板（chapter），请先手动进入该章节地图", tostring(war_id)))
            return "unavailable"
        end
        local direct_ch = find_entrance_on_screen("map/entrance/" .. ch)
        if direct_ch then
            if not tap_hit(direct_ch, "章节入口 map/entrance/" .. ch) then
                host.log("error", "map_nav: 点击章节入口失败，fail-closed")
                return "failed"
            end
            Svc.sleep(1800)
        else
            if not screen.is_main_interface() or on_map_header then
                popup.dismiss_safe_popups({ max_steps = 3, allow_confirm_yes = false })
                if not screen.return_to_main({ max_steps = 4, include_manage_room = true }) then
                    host.log("error", "map_nav: 未回到主界面，中止导航")
                    return "failed"
                end
            end
            local max_scrolls = opts.max_chapter_scrolls
            if max_scrolls == nil then max_scrolls = 16 end
            if part ~= "" and part ~= ch then
                local part_res = try_tap_chapter("map/entrance/" .. part, 16)
                if part_res == "cancelled" then return "cancelled" end
                if part_res == "missing" then
                    host.log("warn", string.format(
                        "map_nav: 主界面未找到部入口 map/entrance/%s，继续直接检索 %s", part, ch))
                else
                    host.log("info", string.format("map_nav: 已进入部入口 map/entrance/%s", part))
                end
            end
            local ch_res = try_tap_chapter("map/entrance/" .. ch, max_scrolls)
            if ch_res == "cancelled" then return "cancelled" end
            if ch_res == "missing" then
                host.log("warn", string.format(
                    "map_nav: 未找到章节入口 map/entrance/%s（可能主线未开放），标记 unavailable", ch))
                return "unavailable"
            end
        end
    end

    -- 3) 章节地图阶段：按模式分流。
    if not already_on_quest_list then
        refresh()
        if is_at_support() then return "arrived" end

        if nav_mode == "ordeal" then
            if not atlas_spot or not special_nav.ORDEAL_SPOT_OVERRIDES[atlas_spot.id] then
                local spot_text = atlas_spot and tostring(atlas_spot.id) or place_key
                host.log("warn", string.format(
                    "map_nav: 白纸化地球 spot=%s 尚未登记实机地标覆写，标记 unavailable", tostring(spot_text)))
                return "unavailable"
            end
            local ov = special_nav.ORDEAL_SPOT_OVERRIDES[atlas_spot.id]
            local lx = 1142
            local landmark_y = { 230, 175, 120 }
            local ly = landmark_y[ov.landmark + 1]
            if ly == nil then
                host.log("warn", string.format(
                    "map_nav: 白纸化地球 spot=%s 地标索引非法，标记 unavailable", tostring(atlas_spot.id)))
                return "unavailable"
            end
            local tok1 = acquire_evidence_token()
            if not tok1 then
                host.log("error", "map_nav: 白纸化地球地标点击缺少同帧证据 token，fail-closed")
                return "failed"
            end
            local ok1, terr1 = host.tap_roi(tok1, { x = lx - 20, y = ly - 18, w = 40, h = 36 })
            if not ok1 then
                host.log("error", "map_nav: 白纸化地球地标点击失败: " .. tostring(terr1))
                return "failed"
            end
            Svc.sleep(1600)
            if ov.x == nil or ov.y == nil then
                host.log("warn", string.format(
                    "map_nav: 白纸化地球 spot=%s 缺少落点坐标", tostring(atlas_spot.id)))
                return "unavailable"
            end
            local tok2 = acquire_evidence_token()
            if not tok2 then
                host.log("error", "map_nav: 白纸化地球落点点击缺少同帧证据 token，fail-closed")
                return "failed"
            end
            local ok2, terr2 = host.tap_roi(tok2, { x = ov.x - 20, y = ov.y - 20, w = 40, h = 40 })
            if not ok2 then
                host.log("error", "map_nav: 白纸化地球落点点击失败: " .. tostring(terr2))
                return "failed"
            end
            Svc.sleep(1300)
        elseif nav_mode == "mictlan" then
            if not atlas_spot then
                host.log("warn", "map_nav: LB7 未提供 Atlas spot（请传 questId/spotId/spotName），标记 unavailable")
                return "unavailable"
            end
            local mic_res = navigate_mictlan_spot(atlas_spot)
            if mic_res ~= "tapped" then return mic_res end
        elseif binding and ch ~= "" and atlas_spot and atlas_spot.mapId == binding.map_id then
            local pt = special_nav.atlas_to_place_coord(binding, atlas_spot.x, atlas_spot.y)
            local pan_res = pan_and_tap_place(
                ch, pt.x, pt.y,
                tostring(atlas_spot.id) .. ":" .. tostring(atlas_spot.name),
                war_id ~= nil)
            if pan_res == "failed" and war_id ~= nil then
                local anchor_res = pan_with_label_anchors(war_id, atlas_spot)
                if anchor_res ~= "tapped" then return anchor_res end
            elseif pan_res ~= "tapped" then
                return pan_res
            end
        elseif place_entry and place_entry.k == "map"
            and place_entry.x ~= nil and place_entry.y ~= nil and ch ~= "" then
            local pan_res = pan_and_tap_place(ch, place_entry.x, place_entry.y, place_key)
            if pan_res ~= "tapped" then return pan_res end
        elseif war_id ~= nil and atlas_spot then
            local pan_res = pan_with_label_anchors(war_id, atlas_spot)
            if pan_res ~= "tapped" then return pan_res end
        else
            local node_hit = match("map/quest_node_mark", NAV_TH.nodeMark, NAV_ROI.nodeSearch)
                or match("map/quest_node", NAV_TH.nodeMark, NAV_ROI.nodeSearch)
            if not node_hit then
                local target_label = place_key
                if target_label == "" then
                    target_label = ch ~= "" and ch or (war_id ~= nil and tostring(war_id) or "undefined")
                end
                host.log("warn", string.format(
                    "map_nav: 未在地图识别到可点击地点/atlas（%s），标记 unavailable", tostring(target_label)))
                return "unavailable"
            end
            if not tap_hit(node_hit, "地图节点") then
                host.log("error", "map_nav: 点击地图节点失败，fail-closed")
                return "failed"
            end
            Svc.sleep(1200)
        end
    end

    -- 4) 关卡列表阶段：先确认进入自由关卡列表（含 map/quest_enter 或 map/<part>）。
    local saw_list = false
    for _ = 0, 7 do
        if is_cancelled() then break end
        refresh()
        if is_at_support() then return "arrived" end
        if is_quest_list_visible(part) then
            saw_list = true
            break
        end
        Svc.sleep(400)
    end
    if not saw_list then
        local spot_label2 = place_key
        if spot_label2 == "" then
            if atlas_spot and atlas_spot.name and atlas_spot.name ~= "" then
                spot_label2 = tostring(atlas_spot.name)
            else
                spot_label2 = ch
            end
        end
        host.log("warn", string.format(
            "map_nav: 点击地点 %s 后未识别到自由关卡列表，标记 unavailable", tostring(spot_label2)))
        return "unavailable"
    end

    if quest_name ~= "" then
        local lines, oerr = host.ocr_lines(NAV_ROI.questListAp)
        if not lines then
            host.log("error", "map_nav: 关卡列表 OCR 失败，fail-closed: " .. tostring(oerr))
            return "failed"
        end
        local target_norm = strip_ws(quest_name)
        local match_line = nil
        for _, ln in ipairs(lines) do
            local txt = strip_ws(ln.text)
            if string.find(txt, target_norm, 1, true) then
                match_line = ln
                break
            end
        end
        if not match_line then
            if already_on_quest_list and not opts._skip_existing_quest_list then
                host.log("info", string.format(
                    "map_nav: 当前关卡列表未识别到「%s」，退出残留列表后重新导航", quest_name))
                screen.return_to_main({ max_steps = 4, include_manage_room = true, include_support_back = true })
                local next_opts = {}
                for k, v in pairs(opts) do next_opts[k] = v end
                next_opts._skip_existing_quest_list = true
                return M.navigate_to_quest(next_opts)
            end
            host.log("warn", string.format(
                "map_nav: 关卡列表未识别到「%s」（可能未开放），标记 unavailable", quest_name))
            return "unavailable"
        end
        if expected_max_ap ~= nil then
            local ap = parse_displayed_ap(lines, match_line.y)
            if ap == nil or ap > expected_max_ap then
                local dump_parts = {}
                for _, l in ipairs(lines) do
                    dump_parts[#dump_parts + 1] = tostring(l.text) .. "@y" .. tostring(l.y)
                end
                local dump = table.concat(dump_parts, " | ")
                host.log("error", string.format(
                    "map_nav: 「%s」(@y%s) AP=%s 不满足 <= %s，fail-closed [%s]",
                    quest_name, tostring(match_line.y), ap ~= nil and tostring(ap) or "未知",
                    tostring(expected_max_ap), dump))
                return "failed"
            end
            host.log("info", string.format(
                "map_nav: 核验「%s」AP=%s <= %s，点击进入",
                quest_name, tostring(ap), tostring(expected_max_ap)))
        end
        local ok_click, terr = host.tap_roi(match_line.tok, {
            x = match_line.x,
            y = match_line.y,
            w = math.max(20, match_line.w),
            h = math.max(20, match_line.h),
        })
        if not ok_click then
            host.log("error", "map_nav: 关卡行点击失败（无同帧证据或点击失败）: " .. tostring(terr))
            return "failed"
        end
        Svc.sleep(1500)
    else
        local picked = quest_list_select.select_topmost_visible_quest()
        if picked.status == "cancelled" then return "cancelled" end
        if picked.status == "error" then
            host.log("error", string.format(
                "map_nav: 关卡列表选关识别失败: %s，fail-closed", tostring(picked.reason or "unknown")))
            return "failed"
        end
        if picked.status == "none" then
            host.log("warn", "map_nav: 未识别到自由关卡进入按钮，标记 unavailable")
            return "unavailable"
        end
        if picked.status ~= "selected" then
            host.log("error", string.format(
                "map_nav: 关卡列表无完整可见行或布局未稳定 (status=%s, hits=%s)，fail-closed（不滑动列表）",
                tostring(picked.status), tostring(picked.total)))
            return "failed"
        end
        if expected_max_ap ~= nil then
            local lines, oerr = host.ocr_lines(NAV_ROI.questListAp)
            if not lines then
                host.log("error", "map_nav: 读取所选关卡 AP 的 OCR 失败，fail-closed: " .. tostring(oerr))
                return "failed"
            end
            local row = quest_list_select.quest_row_bounds(picked.hit.y)
            local ap = parse_displayed_ap(lines, row.top)
            if ap == nil then
                host.log("error", "map_nav: 启用了 expectedMaxAp 但未能可靠读取所选关卡 AP，fail-closed")
                return "failed"
            end
            if ap > expected_max_ap then
                host.log("error", string.format(
                    "map_nav: 所选关卡显示 AP=%s 超过上限 %s，拒绝进本",
                    tostring(ap), tostring(expected_max_ap)))
                return "failed"
            end
            host.log("info", string.format(
                "map_nav: 最上方完整可见关卡 AP=%s <= %s，点击进入",
                tostring(ap), tostring(expected_max_ap)))
        end
        host.log("info", string.format(
            "map_nav: 关卡列表默认选择最上方完整可见关卡 @y=%s（不滑动列表）", tostring(picked.hit.y)))
        local rc = Act.tap_detected(picked.hit.tok)
        if rc ~= 0 then
            host.log("error", "map_nav: 点击最上方关卡失败 rc=" .. tostring(rc))
            return "failed"
        end
        Svc.sleep(1500)
    end

    -- 5) 确认抵达助战选择界面（必要时复核重试一次）。
    local deadline = Svc.now_ms() + 8000
    local retried = false
    while not is_cancelled() and Svc.now_ms() < deadline do
        refresh()
        if is_at_support() then return "arrived" end
        if screen.handle_network_error() then
            -- network popup handled; continue polling
        else
            if not retried and Svc.now_ms() > deadline - 5500 and is_quest_list_visible(part) then
                if quest_name == "" then
                    local again = quest_list_select.select_topmost_visible_quest({
                        attempts = 2,
                        interval_ms = 120,
                    })
                    if again.status == "selected" and again.hit then
                        host.log("info", string.format(
                            "map_nav: 复核点击最上方完整可见关卡 @y=%s", tostring(again.hit.y)))
                        local rc = Act.tap_detected(again.hit.tok)
                        if rc ~= 0 then
                            host.log("warn", "map_nav: 复核点击关卡失败 rc=" .. tostring(rc))
                        end
                    elseif again.status == "error" then
                        host.log("warn", string.format(
                            "map_nav: 复核选关识别失败: %s", tostring(again.reason or "unknown")))
                    end
                    retried = true
                else
                    retried = true
                end
            end
            Svc.sleep(350)
        end
    end
    host.log("warn", "map_nav: 点选关卡后未确认进入助战页（可能 AP 不足或弹窗拦截）")
    return "failed"
end

return M
