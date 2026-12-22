-- equip_scan 任务内扫描核心（平移 flows/equip_scan/flow.ts 的星行/卡面指纹/状态/扫描段）。
-- 只读：逐卡模板识别 + native 礼装页扫描 + 未收录卡面详情页只读 OCR；点击全部走同帧识别证据。

local json = require("shared.json")
local host = require("shared.host")
local collection_count = require("shared.collection_count")
local scrollbar = require("shared.scrollbar")
local list_nav = require("shared.list_nav")
local collection_nav = require("shared.collection_nav")
local collection_filter = require("shared.collection_filter")
local archive_nav = require("shared.archive_nav")

local M = {}

local DETAIL_ABILITY_ROI = { x = 470, y = 90, w = 250, h = 120 }
local LIST_REGION = { x = 70, y = 165, w = 1160, h = 530 }
local ARCHIVE_LIST_REGION = { x = 50, y = 160, w = 1000, h = 560 }
local HELD_COLS = { 83, 223, 362, 502, 642, 781, 921, 1061 }
local ARCHIVE_COLS = { 80, 212, 344, 476, 608, 744, 876 }
local HELD_PITCH = 149
local ARCHIVE_PITCH = 142
-- 星级行右缘相对卡面内容左缘的偏移（实测 4★ 行 stars4 右缘 = card_x+119）。
local HELD_STAR_RIGHT = 119
local ARCHIVE_STAR_RIGHT = 112
local HELD_MLB_DX = 86
local ARCHIVE_MLB_DX = 83
local STAR_Y_TO_LOCK = -39
local STAR_Y_TO_EQUIP = 22
local STAR_Y_TO_MLB = -16

local SCAN_SWIPE = { y1 = 575, y2 = 275, ms = 700, hold_ms = 220, sleep_ms = 650 }

-- 灵基一览列表滚动条：x≈1240，顶到 173（与强化任务等 y≈94 的滚动条不同位）。
local HELD_SCROLL_OPTS = {
    -- 灵基一览礼装页实测：滑块上下尖端 top-left y≈184/209（页顶）；短列表（仅 7 行）滑块更长，
    -- 尖端可能上探到 y≈170，轨道统一覆盖 150..710。
    track_roi = { x = 1216, y = 150, w = 64, h = 560 },
    top_tip_roi = { x = 1216, y = 150, w = 64, h = 90 },
    bottom_tip_roi = { x = 1216, y = 675, w = 64, h = 35 },
    threshold = 0.03,
    max_drags = 4,
    swipe_ms = 420,
    settle_ms = 450,
}
-- 保管室列表滚动条：x≈1003，顶到 166（列表右边界 1050 前）。
local ARCHIVE_SCROLL_OPTS = {
    track_roi = { x = 970, y = 150, w = 80, h = 480 },
    top_tip_roi = { x = 970, y = 155, w = 80, h = 40 },
    threshold = 0.03,
    max_drags = 4,
    swipe_ms = 420,
    settle_ms = 450,
}

local STAR_TH = {
    star1 = 0.025,
    star2 = 0.03,
    star3 = 0.025,
    star4 = 0.025,
    star5 = 0.025,
}
local LOCK_TH = 0.04
local EQUIP_TH = 0.03
local MLB_TH = 0.03
local DETAIL_TH = 0.03

local SIG_MATCH_L1 = 8

local ZOOM_ROI = { x = 2, y = 598, w = 110, h = 122 }
local ZOOM_TH = 0.14
local ARCHIVE_TITLE_TH = 0.05

M.LIST_REGION = LIST_REGION
M.ARCHIVE_LIST_REGION = ARCHIVE_LIST_REGION
M.HELD_SCROLL_OPTS = HELD_SCROLL_OPTS
M.ARCHIVE_SCROLL_OPTS = ARCHIVE_SCROLL_OPTS
M.HELD_PITCH = HELD_PITCH
M.ARCHIVE_PITCH = ARCHIVE_PITCH
M.DETAIL_ABILITY_ROI = DETAIL_ABILITY_ROI
M.DETAIL_TH = DETAIL_TH

local function log(level, msg)
    host.log(level, msg)
end

local function js_round(v)
    return math.floor(v + 0.5)
end

local function js_truthy(v)
    if v == nil or v == false or v == json.null then return false end
    if type(v) == "number" then return v ~= 0 and v == v end
    if type(v) == "string" then return #v > 0 end
    return true
end

local function is_array(v)
    if type(v) ~= "table" or v == json.null then return false end
    local mt = getmetatable(v)
    if mt == json.array_mt then return true end
    if mt == json.object_mt then return false end
    local n = #v
    local cnt = 0
    for k in pairs(v) do
        if type(k) ~= "number" or k < 1 or k > n or math.floor(k) ~= k then return false end
        cnt = cnt + 1
    end
    return cnt == n
end

local function to_array(src)
    local out = {}
    if type(src) == "table" and src ~= json.null then
        for i = 1, #src do out[i] = src[i] end
    end
    return json.array(out)
end

local function refresh_ok()
    local ok, res = pcall(host.refresh)
    return ok and res == true
end

local function match_required(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        error("match " .. tostring(name) .. " 失败: " .. tostring(err))
    end
    if hit and hit.found then return hit end
    return nil
end

local function snapshot_required(roi)
    local id, err = host.snapshot(roi)
    if id == nil then error("snapshot 失败: " .. tostring(err)) end
    return id
end

local function swipe_required(x1, y1, x2, y2, ms, hold_ms)
    local ok, err = host.swipe(x1, y1, x2, y2, ms, hold_ms or 0)
    if not ok then error("swipe 失败: " .. tostring(err)) end
end

local function trim_ws(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- 未收录礼装卡面签名聚类：同一卡面在不同页/不同列的 4-bit 签名会有 1~2 桶抖动，
--- 按 24 个分量的 L1 距离与「组质心」比较，<=8 归为同一组。阈值 10 会把外观相近的
--- 不同纪念礼装（如简中 7/8 周年）合并成一组，导致清单少算种类；拆分后的同 ID 行
--- 由报告脚本按图鉴 ID 合并。
local function sig_bank_new()
    local groups = {}

    local function vec(sig)
        if type(sig) ~= "string" or #sig ~= 24 then return nil end
        local v = {}
        for i = 1, 24 do
            local ch = sig:sub(i, i)
            local n = tonumber(ch, 16)
            if n == nil then return nil end
            v[i] = n
        end
        return v
    end

    local function match(rarity, sig)
        local v = vec(sig)
        if not v then return "unk_" .. tostring(rarity) .. "_bad" end
        local best_g = nil
        local best_d = nil
        for _, g in ipairs(groups) do
            if g.rarity == rarity then
                local d = 0
                for i = 1, #v do d = d + math.abs(v[i] - g.centroid[i]) end
                if d <= SIG_MATCH_L1 and (best_g == nil or d < best_d) then
                    best_g = g
                    best_d = d
                end
            end
        end
        if best_g ~= nil then
            local g = best_g
            for i = 1, #v do
                g.centroid[i] = (g.centroid[i] * g.count + v[i]) / (g.count + 1)
            end
            g.count = g.count + 1
            return g.id
        end
        local id = "unk_" .. tostring(rarity) .. "_g" .. tostring(#groups + 1)
        groups[#groups + 1] = { rarity = rarity, id = id, centroid = v, count = 1 }
        return id
    end

    return { match = match }
end

local function wait_region_settled(region, max_tries)
    max_tries = max_tries or 4
    for _ = 1, max_tries do
        local snap = snapshot_required(region)
        Svc.sleep(200)
        if not refresh_ok() then return false end
        local ratio, derr = host.diff_ratio(snap, region)
        if ratio == nil then error("diff_ratio 失败: " .. tostring(derr)) end
        if ratio < 0.015 then return true end
    end
    return false
end

local function star_right_for(location)
    if location == "held" then return HELD_STAR_RIGHT end
    return ARCHIVE_STAR_RIGHT
end

local function cols_for(location)
    if location == "held" then return HELD_COLS end
    return ARCHIVE_COLS
end

local function mlb_dx_for(location)
    if location == "held" then return HELD_MLB_DX end
    return ARCHIVE_MLB_DX
end

local function nearest_col(card_left_est, cols, tolerance)
    if tolerance == nil then tolerance = 28 end
    local best = -1
    local best_d = 1e9
    for i = 1, #cols do
        local d = math.abs(cols[i] - card_left_est)
        if d < best_d then
            best_d = d
            best = i - 1
        end
    end
    if best >= 0 and best_d <= tolerance then return best end
    return nil
end

local function star_template_for_rarity(rarity)
    if rarity == 1 then return { name = "equip_ui/stars1", th = STAR_TH.star1 } end
    if rarity == 2 then return { name = "equip_ui/stars2", th = STAR_TH.star2 } end
    if rarity == 3 then return { name = "equip_ui/stars3", th = STAR_TH.star3 } end
    if rarity == 4 then return { name = "equip_ui/stars4", th = STAR_TH.star4 } end
    if rarity == 5 then return { name = "equip_ui/stars5", th = STAR_TH.star5 } end
    return nil
end

local function to_hex4(n)
    if n < 0 then n = 0 end
    if n > 15 then n = 15 end
    return string.format("%x", math.floor(n + 0.5))
end

--- 未收录礼装卡面的感知签名：4×2 区域均色 → 色度+相对亮度量化。
local function art_signature(card_left, star_y)
    -- 采样卡面立绘中段（避开左下「新」角标与底部金色礼装名条）。
    local x0 = card_left + 46
    local y0 = star_y - 105
    local cw = 17
    local ch = 22
    local cells = {}
    local lum_mean = 0
    for gy = 0, 1 do
        for gx = 0, 3 do
            local ok, c = pcall(host.avg_color, { x = x0 + gx * cw, y = y0 + gy * ch, w = cw, h = ch })
            if (not ok) or c == nil then
                cells[#cells + 1] = { 0, 0, 0, 0 }
            else
                local lum = (c.r + c.g + c.b) / 3
                cells[#cells + 1] = { c.r, c.g, c.b, lum }
                lum_mean = lum_mean + lum
            end
        end
    end
    lum_mean = lum_mean / (#cells > 0 and #cells or 1)
    local parts = {}
    for _, cell in ipairs(cells) do
        local r, g, b, lum = cell[1], cell[2], cell[3], cell[4]
        local sum = r + g + b + 1
        local rf = math.max(0, math.min(15, js_round((r / sum) * 15)))
        local gf = math.max(0, math.min(15, js_round((g / sum) * 15)))
        local rel = lum_mean > 0 and (lum / lum_mean) or 1
        local lf = math.max(0, math.min(15, js_round(rel * 8)))
        parts[#parts + 1] = to_hex4(rf) .. to_hex4(gf) .. to_hex4(lf)
    end
    return table.concat(parts)
end

local function overlap_ratio(a, b)
    local al = a.hit.x - a.hit.w / 2
    local ar = a.hit.x + a.hit.w / 2
    local bl = b.hit.x - b.hit.w / 2
    local br = b.hit.x + b.hit.w / 2
    local inter = math.max(0, math.min(ar, br) - math.max(al, bl))
    local min_w = math.min(a.hit.w, b.hit.w)
    if min_w > 0 then return inter / min_w end
    return 0
end

local function detect_star_slots(location, region, native_origins)
    if native_origins == nil then native_origins = {} end
    local cols = cols_for(location)
    local star_right = star_right_for(location)
    -- native 行原点 → 星级行 y；只在所持页已实测（origin + 259）。保管室待校准，暂不用。
    local band_ys = {}
    if location == "held" then
        for _, oy in ipairs(native_origins) do
            local y = oy + 259
            if y >= region.y - 6 and y <= region.y + region.h + 6 then
                band_ys[#band_ys + 1] = y
            end
        end
    end
    local function in_band(y)
        if #band_ys == 0 then return true end
        for _, by in ipairs(band_ys) do
            if math.abs(y - by) <= 10 then return true end
        end
        return false
    end
    local raw = {}

    -- 3~5★：整行模板直接给出星级；按宽度降序后，较小模板在更大行内的子匹配会被吞掉。
    for _, rarity in ipairs({ 5, 4, 3, 2 }) do
        local tpl = star_template_for_rarity(rarity)
        if tpl ~= nil then
            local hits = {}
            local ok, res, merr = pcall(host.match_all, tpl.name, tpl.th, region, 64)
            if not ok then
                log("warn", "星级行模板失败 " .. tpl.name .. ": " .. tostring(res))
            elseif merr then
                log("warn", "星级行模板失败 " .. tpl.name .. ": " .. tostring(merr))
            elseif type(res) == "table" then
                hits = res
            end
            for _, hit in ipairs(hits) do
                raw[#raw + 1] = { hit = hit, rarity = rarity, template = tpl.name }
            end
        end
    end

    -- 1★：单星模板会命中所有星级行，必须按列分 ROI 取（限 64 且避免跨列误配）。
    local single = star_template_for_rarity(1)
    for c = 1, #cols do
        local roi = { x = cols[c] + 36, y = region.y, w = 96, h = region.h }
        local ok, hits = pcall(host.match_all, single.name, single.th, roi, 64)
        if ok and type(hits) == "table" then
            for _, hit in ipairs(hits) do
                if in_band(hit.y) then
                    raw[#raw + 1] = { hit = hit, rarity = 1, template = single.name }
                end
            end
        end
    end

    -- 去掉不贴近任何已知列右缘的命中（收藏星标/卡面金饰等）。
    local aligned = {}
    for _, r in ipairs(raw) do
        -- 星级行始终右对齐到卡面右缘；放宽到 28px 会收进卡面内部的装饰星/满破菱形。
        local left_est = r.hit.x + r.hit.w / 2 - star_right
        local col = nearest_col(left_est, cols, 6)
        if col ~= nil then aligned[#aligned + 1] = r end
    end

    -- 宽模板优先；同 y 行内重叠/中心过近的更窄模板丢弃。
    table.sort(aligned, function(a, b)
        if a.hit.w ~= b.hit.w then return a.hit.w > b.hit.w end
        if a.hit.y ~= b.hit.y then return a.hit.y > b.hit.y end
        return false
    end)
    local accepted = {}
    for _, r in ipairs(aligned) do
        if r.rarity ~= 1 then
            local covered = false
            for _, a in ipairs(accepted) do
                if math.abs(r.hit.y - a.hit.y) <= 7 then
                    local ov = overlap_ratio(a, r)
                    if ov >= 0.35 or math.abs(r.hit.x - a.hit.x) <= math.min(a.hit.w, r.hit.w) * 0.6 then
                        covered = true
                        break
                    end
                end
            end
            if not covered then accepted[#accepted + 1] = r end
        end
    end

    -- 1★ 单星剩余：被 2~5★ 行覆盖的丢弃；剩下的相邻两星若同列同高则合并为 2★。
    local singles = {}
    for _, r in ipairs(aligned) do
        if r.rarity == 1 then
            local covered = false
            for _, a in ipairs(accepted) do
                local al = a.hit.x - a.hit.w / 2 - 8
                local ar = a.hit.x + a.hit.w / 2 + 8
                if math.abs(r.hit.y - a.hit.y) <= 7 and r.hit.x >= al and r.hit.x <= ar then
                    covered = true
                    break
                end
            end
            if not covered then singles[#singles + 1] = r end
        end
    end

    table.sort(singles, function(a, b)
        local ca = nearest_col(a.hit.x + a.hit.w / 2 - star_right, cols, 28)
        local cb = nearest_col(b.hit.x + b.hit.w / 2 - star_right, cols, 28)
        if ca == nil then ca = -1 end
        if cb == nil then cb = -1 end
        if ca ~= cb then return ca < cb end
        if a.hit.y ~= b.hit.y then return a.hit.y < b.hit.y end
        if a.hit.x ~= b.hit.x then return a.hit.x < b.hit.x end
        return false
    end)
    local used = {}
    for i = 1, #singles do
        if not used[i] then
            local a = singles[i]
            local col_a = nearest_col(a.hit.x + a.hit.w / 2 - star_right, cols, 28)
            if col_a ~= nil then
                local group = { a }
                used[i] = true
                for j = i + 1, #singles do
                    if not used[j] then
                        local b = singles[j]
                        local col_b = nearest_col(b.hit.x + b.hit.w / 2 - star_right, cols, 28)
                        if col_b ~= col_a then break end
                        if math.abs(a.hit.y - b.hit.y) <= 6 and math.abs(a.hit.x - b.hit.x) <= 22 then
                            group[#group + 1] = b
                            used[j] = true
                            break
                        end
                    end
                end
                local rarity = math.min(5, math.max(1, #group))
                local sx, sy, score = 0, 0, 1
                local max_w, max_h = 0, 0
                for _, g in ipairs(group) do
                    sx = sx + g.hit.x
                    sy = sy + g.hit.y
                    if g.hit.score < score then score = g.hit.score end
                    if g.hit.w > max_w then max_w = g.hit.w end
                    if g.hit.h > max_h then max_h = g.hit.h end
                end
                local tpl = star_template_for_rarity(rarity)
                local tpl_name = tpl and tpl.name or ""
                accepted[#accepted + 1] = {
                    hit = { x = sx / #group, y = sy / #group, w = max_w, h = max_h, score = score },
                    rarity = rarity,
                    template = tpl_name,
                }
            end
        end
    end

    -- 转成 StarSlot：列号、卡片左缘与卡面中心 y。
    local slots = {}
    for _, r in ipairs(accepted) do
        local left_est = r.hit.x + r.hit.w / 2 - star_right
        local col = nearest_col(left_est, cols, 6)
        if col ~= nil then
            slots[#slots + 1] = {
                card_left = cols[col + 1],
                col = col,
                star_y = r.hit.y,
                star_x = r.hit.x,
                rarity = r.rarity,
                score = r.hit.score or 0,
                template = r.template,
            }
        end
    end
    -- 同一列 + 同一行只保留一个；满破菱形行可能被星行模板误配（在真星行上方约 16px），
    -- 因此同列纵向 22px 内优先保留更靠下的命中（真星级行在卡面底部）。
    local dedup = {}
    for _, s in ipairs(slots) do
        local cov = nil
        for i = 1, #dedup do
            local d = dedup[i]
            if d.col == s.col and math.abs(d.star_y - s.star_y) <= 22 then
                cov = i
                break
            end
        end
        if cov ~= nil then
            if s.star_y > dedup[cov].star_y then dedup[cov] = s end
        else
            dedup[#dedup + 1] = s
        end
    end
    return dedup
end

local function in_rect(center_x, center_y, half_w, half_h, rect)
    return center_x - half_w >= rect.x
        and center_x + half_w <= rect.x + rect.w
        and center_y - half_h >= rect.y
        and center_y + half_h <= rect.y + rect.h
end

local function in_screen(center_x, center_y, half_w, half_h)
    return center_x - half_w >= 0
        and center_x + half_w <= 1280
        and center_y - half_h >= 0
        and center_y + half_h <= 720
end

local function near_hit(hits, cx, cy, tol_x, tol_y)
    local best = nil
    local best_d = 1e9
    for _, h in ipairs(hits) do
        local dx = math.abs(h.x - cx)
        local dy = math.abs(h.y - cy)
        if dx <= tol_x and dy <= tol_y then
            local d = dx + dy
            if d < best_d then
                best = h
                best_d = d
            end
        end
    end
    return best
end

local function safe_match_all(name, th, roi)
    local ok, hits = pcall(host.match_all, name, th, roi, 64)
    if not ok or type(hits) ~= "table" then return {} end
    return hits
end

local function frame_status_matches(region, with_equipped)
    local lock = safe_match_all("equip_ui/lock", LOCK_TH, region)
    local equ = {}
    if with_equipped then equ = safe_match_all("equip_ui/equipped", EQUIP_TH, region) end
    local mlb = {}
    for _, h in ipairs(safe_match_all("equip_ui/mlb_row", MLB_TH, region)) do mlb[#mlb + 1] = h end
    for _, h in ipairs(safe_match_all("equip_ui/mlb_low", MLB_TH, region)) do mlb[#mlb + 1] = h end
    return { lock = lock, equ = equ, mlb = mlb }
end

local function status_for_slot(s, location, region, m)
    local mlb_dx = mlb_dx_for(location)
    local lock_c = { x = s.card_left, y = s.star_y + STAR_Y_TO_LOCK }
    local equip_c = { x = s.card_left + 62, y = s.star_y + STAR_Y_TO_EQUIP }
    local mlb_c = { x = s.card_left + mlb_dx, y = s.star_y + STAR_Y_TO_MLB }
    -- 卡面左缘距 LIST_REGION 左边仅 13px：半宽取 11 避免首列锁标被判出界。
    local lock_known = in_rect(lock_c.x, lock_c.y, 11, 16, region)
    local locked = nil
    if lock_known then locked = near_hit(m.lock, lock_c.x, lock_c.y, 9, 12) ~= nil end
    local equip_region = { x = region.x, y = region.y, w = region.w, h = math.min(region.h, 720 - region.y) }
    local equip_known = location == "held" and in_rect(equip_c.x, equip_c.y, 32, 14, equip_region)
    local equipped = nil
    if equip_known then equipped = near_hit(m.equ, equip_c.x, equip_c.y, 14, 10) ~= nil end
    local mlb_known = in_rect(mlb_c.x, mlb_c.y, 30, 9, region)
    local mlb = nil
    if mlb_known then mlb = near_hit(m.mlb, mlb_c.x, mlb_c.y, 9, 9) ~= nil end
    return {
        locked = locked,
        lockedKnown = lock_known,
        equipped = equipped,
        equippedKnown = equip_known,
        mlb = mlb,
        mlbKnown = mlb_known,
    }
end

local function build_frame_hits(slots, native_hits, opts)
    local location = opts.location
    local category = opts.category
    local status_matches = frame_status_matches(opts.region, location == "held")
    local out = {}
    local row_pitch = location == "held" and HELD_PITCH or ARCHIVE_PITCH
    local min_star_y = 0
    if #slots > 0 then
        min_star_y = slots[1].star_y
        for i = 2, #slots do
            if slots[i].star_y < min_star_y then min_star_y = slots[i].star_y end
        end
    end
    local unmatched_native = 0
    local fingerprint_miss = 0
    local partial_skipped = 0
    local matched_native = {}
    local native_to_star_dy = 58

    for _, s in ipairs(slots) do
        local native = nil
        local best_d = 1e9
        if opts.has_native then
            for _, h in ipairs(native_hits) do
                -- 一个 native 命中只能对应一个卡槽：低星礼装命中少时，绝不把同列其它行的卡
                -- 全都继承成同一个图鉴 ID。
                if h.col == s.col and not matched_native[h] then
                    local d = math.abs(h.cy + native_to_star_dy - s.star_y)
                    if d <= 22 and d < best_d then
                        best_d = d
                        native = h
                    end
                end
            end
        end
        local status = status_for_slot(s, location, opts.region, status_matches)
        local row_hint = math.max(0, math.min(3, js_round((s.star_y - min_star_y) / row_pitch)))
        local id = nil
        local name = ""
        local rarity = s.rarity
        local collection_no = 0
        local score = s.score
        local template = s.template
        local unknown_art = false
        local fingerprint = ""
        local skip_card = false

        if native ~= nil then
            matched_native[native] = true
            id = native.id
            name = native.name or ""
            if js_truthy(native.rarity) and native.rarity ~= s.rarity then
                log("debug", "礼装星级行与图鉴不一致: id=" .. tostring(native.id) .. " 图鉴="
                    .. tostring(native.rarity) .. " 星级行=" .. tostring(s.rarity))
            end
            if js_truthy(native.rarity) then rarity = native.rarity end
            if type(native.row) == "number" and native.row >= 0 then row_hint = native.row end
            if native.collectionNo ~= nil then collection_no = native.collectionNo end
            if native.score ~= nil then score = native.score end
            if native.template ~= nil then template = native.template end
        elseif category == "exp" then
            -- 经验值礼装不按图鉴身份，按星级计数；指纹只用于同一实例跨帧去重。
            id = "exp_r" .. tostring(s.rarity)
            unknown_art = true
        else
            local art_roi = { x = s.card_left + 20, y = s.star_y - 64, w = 96, h = 34 }
            if not in_screen(art_roi.x + art_roi.w / 2, art_roi.y + art_roi.h / 2, art_roi.w / 2, art_roi.h / 2) then
                partial_skipped = partial_skipped + 1
                skip_card = true
            else
                fingerprint = art_signature(s.card_left, s.star_y)
                if #fingerprint == 0 then
                    fingerprint_miss = fingerprint_miss + 1
                    skip_card = true
                else
                    id = opts.sig_bank.match(s.rarity, fingerprint)
                    unknown_art = true
                    local uname = opts.unknown_names[id]
                    if uname ~= nil then name = uname else name = "" end
                end
            end
        end

        if not skip_card then
            local hit = {
                id = id,
                name = name,
                rarity = rarity,
                collectionNo = collection_no,
                score = score,
                template = template,
                cx = s.card_left + 62,
                cy = s.star_y,
                col = s.col,
                row = row_hint,
                rowHint = row_hint,
                unknownArt = unknown_art,
                fingerprint = fingerprint,
                lockedKnown = status.lockedKnown,
                equippedKnown = status.equippedKnown,
                mlbKnown = status.mlbKnown,
            }
            if status.locked ~= nil then hit.locked = status.locked end
            if status.equipped ~= nil then hit.equipped = status.equipped end
            if status.mlb ~= nil then hit.mlb = status.mlb end
            out[#out + 1] = hit
        end
    end

    -- native 命中未配到星级行（通常是视图边缘裁切）：按几何估算加入，稍后跨帧合并状态。
    if opts.has_native then
        local cols = cols_for(location)
        for _, h in ipairs(native_hits) do
            if not matched_native[h] then
                if h.col < 0 or h.col >= #cols then
                    unmatched_native = unmatched_native + 1
                else
                    local col = h.col
                    local star_y = h.cy + native_to_star_dy
                    local dup = false
                    for _, o in ipairs(out) do
                        if o.col == col and math.abs(o.cy - star_y) <= 60 then
                            dup = true
                            break
                        end
                    end
                    if not dup then
                        out[#out + 1] = {
                            id = h.id,
                            name = h.name or "",
                            rarity = h.rarity or 0,
                            collectionNo = h.collectionNo or 0,
                            score = h.score or 0,
                            template = h.template or "",
                            cx = cols[col + 1] + 62,
                            cy = star_y,
                            col = col,
                            row = h.row or 0,
                            rowHint = h.row or 0,
                            unknownArt = false,
                            lockedKnown = false,
                            equippedKnown = false,
                            mlbKnown = false,
                        }
                        unmatched_native = unmatched_native + 1
                    end
                end
            end
        end
    end
    return {
        hits = out,
        unmatched_native = unmatched_native,
        fingerprint_miss = fingerprint_miss,
        partial_skipped = partial_skipped,
    }
end

local function read_detail_name()
    local function clean(s)
        local t = tostring(s or "")
        t = t:gsub("概念礼装", "")
        return trim_ws(t)
    end
    -- 详情页标题区：右上大号白字；ocrLines 可排除左侧浅色横线的误读。
    local line_rois = {
        -- 部分长标题从 x≈420 起排，x=590 会截掉开头（"Fate/…"、"「FGO…"），左移到 340。
        { x = 340, y = 4, w = 920, h = 72 },
        { x = 590, y = 4, w = 680, h = 72 },
        { x = 820, y = 4, w = 450, h = 66 },
    }
    for _, roi in ipairs(line_rois) do
        local ok, lines = pcall(host.ocr_lines, roi)
        if ok and type(lines) == "table" then
            local txt = ""
            for _, l in ipairs(lines) do
                if type(l.text) == "string" and #l.text > 0 then
                    if type(l.y) == "number" and type(l.h) == "number" and l.y < 62 and l.h >= 10 then
                        txt = txt .. trim_ws(l.text)
                    end
                end
            end
            txt = clean(txt)
            if #txt > 0 then return txt end
        end
    end
    local text_rois = {
        { x = 980, y = 4, w = 290, h = 60 },
        { x = 1050, y = 4, w = 220, h = 60 },
    }
    for _, roi in ipairs(text_rois) do
        local ok, txt = pcall(host.ocr_text, roi)
        if ok and type(txt) == "string" then
            local cleaned = clean(txt)
            if #cleaned > 0 then return cleaned end
        end
    end
    return ""
end

local function close_detail(guard)
    local close_roi = { x = 0, y = 0, w = 220, h = 90 }
    for _ = 1, 4 do
        if not refresh_ok() then return false end
        local close_hit = match_required("close", 0.03, close_roi)
        if close_hit ~= nil then
            local rc = Act.tap_detected(close_hit.tok)
            if rc ~= 0 then error("tap_detected 失败 rc=" .. tostring(rc)) end
        else
            -- TS 兜底点左上关闭区；Lua 无裸 ROI 点击，要求同帧详情页能力标记证据。
            local det = match_required("equip_ui/detail_ability", DETAIL_TH, DETAIL_ABILITY_ROI)
            if det ~= nil then
                local ok, terr = host.tap_roi(det.tok, { x = 0, y = 8, w = 100, h = 64 })
                if not ok then error("tap_roi 失败: " .. tostring(terr)) end
            end
        end
        Svc.sleep(650)
        if not refresh_ok() then return false end
        if guard() and match_required("equip_ui/detail_ability", DETAIL_TH, DETAIL_ABILITY_ROI) == nil then
            return true
        end
    end
    return false
end

local function page_evidence_tok(location)
    if location == "held" then
        local hit, err = host.match("inventory/icon_scale_small", ZOOM_TH, ZOOM_ROI)
        if err then return nil end
        if hit and hit.found then return hit.tok end
    else
        local hit, err = host.match("archive/title", ARCHIVE_TITLE_TH, archive_nav.ROI.title)
        if err then return nil end
        if hit and hit.found then return hit.tok end
    end
    return nil
end

local function try_resolve_unknown(u, opts, guard)
    if opts.tap_budget.used >= opts.tap_budget.max then return false end
    local tap_x = u.cx
    local tap_y = u.cy - 55
    if tap_y < opts.region.y + 20 or tap_y > 720 - 20 or tap_x < 20 or tap_x > 1260 then
        return false
    end
    -- 点击目标为已识别星行推导出的卡面中心；锁定图标在卡面左缘（水平相距 62px），不会误触。
    local tok = page_evidence_tok(opts.location)
    if tok == nil then
        log("warn", "未收录礼装点击缺少同帧页面证据，跳过: " .. tostring(u.id))
        return false
    end
    local ok, terr = host.tap_roi(tok, { x = tap_x - 18, y = tap_y - 18, w = 36, h = 36 })
    if not ok then error("tap_roi 失败: " .. tostring(terr)) end
    local detail_open = false
    for attempt = 1, 2 do
        if attempt > 1 then
            -- 底部半行卡第一次点偏时，改点卡面上半部再试一次。
            local retry_y = math.max(opts.region.y + 20, tap_y - 30)
            local tok2 = page_evidence_tok(opts.location)
            if tok2 == nil then
                log("warn", "未收录礼装重试点击缺少同帧页面证据: " .. tostring(u.id))
                break
            end
            local ok2, terr2 = host.tap_roi(tok2, { x = tap_x - 18, y = retry_y - 18, w = 36, h = 36 })
            if not ok2 then error("tap_roi 失败: " .. tostring(terr2)) end
        end
        if not detail_open then
            for _ = 1, 4 do
                Svc.sleep(260)
                if not refresh_ok() then return false end
                if match_required("equip_ui/detail_ability", DETAIL_TH, DETAIL_ABILITY_ROI) ~= nil then
                    detail_open = true
                    break
                end
            end
        end
        if detail_open then break end
    end
    if not detail_open then
        log("warn", "未收录礼装详情页未打开，跳过名称识别: " .. tostring(u.id))
        return false
    end
    opts.tap_budget.used = opts.tap_budget.used + 1
    local name = read_detail_name()
    if #name > 0 then
        opts.unknown_names[u.id] = name
        log("info", "未收录礼装名称识别: " .. tostring(u.id) .. " => " .. name
            .. "（" .. tostring(u.rarity or 0) .. "★）")
    else
        -- 空串作为「已尝试」哨兵：避免同一未知卡面每帧重复开详情耗预算。
        opts.unknown_names[u.id] = ""
        log("warn", "未收录礼装详情页 OCR 名称为空: " .. tostring(u.id))
    end
    if not close_detail(guard) then
        error("未收录礼装详情页关闭失败")
    end
    return #name > 0
end

local function ensure_top_custom(opts, region, guard)
    if not refresh_ok() then return false end
    if scrollbar.is_scrollbar_at_top(opts) then return guard() end
    for _ = 1, 3 do
        local o = {}
        for k, v in pairs(opts) do o[k] = v end
        o.should_continue = guard
        local r = scrollbar.scroll_to_top(o)
        if r == "left_page" then return false end
        if r == "reached" then return guard() end
        Svc.sleep(250)
        if not refresh_ok() then return false end
        if scrollbar.is_scrollbar_at_top(opts) then return guard() end
    end
    log("warn", "列表滚动条回顶未确认，回退有限内容滑动")
    local still = 0
    for _ = 1, 30 do
        if Svc.cancelled() ~= 0 then return false end
        if not refresh_ok() or not guard() then return false end
        if scrollbar.is_scrollbar_at_top(opts) then return true end
        local before = snapshot_required(region)
        list_nav.swipe_rect(region, 0.18, 0.82, 400)
        Svc.sleep(550)
        if not refresh_ok() then return false end
        if list_nav.is_region_still(before, region, 0.01) then
            still = still + 1
            if still >= 2 then break end
        else
            still = 0
        end
    end
    return guard()
end

local function swipe_down(swipe_x)
    swipe_required(swipe_x / 1280, SCAN_SWIPE.y1 / 720, swipe_x / 1280, SCAN_SWIPE.y2 / 720,
        SCAN_SWIPE.ms, SCAN_SWIPE.hold_ms)
end

local function thumb_near_bottom(location)
    if location == "held" then
        return scrollbar.is_scrollbar_at_bottom(HELD_SCROLL_OPTS)
    end
    return scrollbar.is_scrollbar_at_bottom(ARCHIVE_SCROLL_OPTS)
end

local function normalize_equip_hits(raw_hits)
    local out = {}
    if not is_array(raw_hits) then return out end
    for _, o in ipairs(raw_hits) do
        if type(o) == "table" and o ~= json.null then
            local h = {}
            h.id = type(o.id) == "string" and o.id or ""
            if type(o.name) == "string" then h.name = o.name end
            local cls = o["class"]
            if type(cls) == "string" then
                h.className = cls
            elseif type(o.className) == "string" then
                h.className = o.className
            end
            if type(o.rarity) == "number" then h.rarity = o.rarity end
            if type(o.collection_no) == "number" then
                h.collectionNo = o.collection_no
            elseif type(o.collectionNo) == "number" then
                h.collectionNo = o.collectionNo
            end
            if type(o.score) == "number" then h.score = o.score end
            if type(o.template) == "string" then h.template = o.template end
            if type(o.cx) == "number" then h.cx = o.cx else h.cx = 0 end
            if type(o.cy) == "number" then h.cy = o.cy else h.cy = 0 end
            if type(o.col) == "number" then h.col = o.col else h.col = 0 end
            if type(o.row) == "number" then h.row = o.row else h.row = 0 end
            if type(o.hitId) == "number" then
                h.hitId = o.hitId
            elseif type(o.hit_id) == "number" then
                h.hitId = o.hit_id
            end
            out[#out + 1] = h
        end
    end
    return out
end

local function call_equip_page_scan(layout)
    local args = { kind = "equips", reuse_frame = true }
    if layout == "archive7" then args.layout = "archive7" end
    local ok, raw, cerr = pcall(host.call_native, "fgo.collection-page-scan", args)
    if not ok then
        log("warn", "礼装页面扫描调用失败: " .. tostring(raw))
        return nil
    end
    if cerr then
        log("warn", "礼装页面扫描调用失败: " .. tostring(cerr))
        return nil
    end
    if type(raw) ~= "table" or raw == json.null then return nil end
    if type(raw.found) ~= "boolean" then return nil end
    return {
        found = raw.found,
        kind = type(raw.kind) == "string" and raw.kind or nil,
        error = type(raw.error) == "string" and raw.error or nil,
        origins = is_array(raw.origins) and to_array(raw.origins) or json.array({}),
        hits = normalize_equip_hits(raw.hits),
    }
end

local function scan_category(o)
    local counter = collection_count.instance_counter_new(
        o.location .. "_" .. o.category,
        o.location == "held" and HELD_PITCH or ARCHIVE_PITCH,
        true)
    local sig_bank = sig_bank_new()
    local label = "[" .. o.location .. "/" .. o.category .. "] "
    local guard
    if o.location == "held" then
        guard = function()
            return collection_nav.small_icons_visible() and not collection_filter.filter_modal_open()
        end
    else
        guard = function()
            return archive_nav.archive_title_visible() and not collection_filter.filter_modal_open()
        end
    end
    local warnings = {}
    local pages = 0
    local still_streak = 0
    local null_streak = 0
    local zero_added_streak = 0
    local positive_zero_streak = 0
    local first_page_hits = 0
    local fingerprint_miss = 0
    local partial_skipped = 0
    local unmatched_native = 0
    local duplicate_shifts = 0
    local failed = false
    local use_native = o.category == "real"
    local first_page_zero_ok = o.location == "archive"

    local function result(complete)
        return {
            location = o.location,
            category = o.category,
            complete = complete,
            pages = pages,
            entries = counter.all_entries(),
            fingerprint_miss = fingerprint_miss,
            partial_skipped = partial_skipped,
            unmatched_native = unmatched_native,
            duplicate_shifts = duplicate_shifts,
            warnings = warnings,
        }
    end

    while pages < o.max_pages and Svc.cancelled() == 0 do
        if not refresh_ok() then
            failed = true
            break
        end
        if not guard() then
            log("warn", label .. "页面守卫丢失，停止该段")
            warnings[#warnings + 1] = "页面守卫丢失（" .. o.location .. "/" .. o.category .. "）"
            failed = true
            break
        end
        wait_region_settled(o.region, 4)
        local page = call_equip_page_scan(o.layout)
        local native_hits = {}
        if page ~= nil and page.found == true and use_native and page.hits ~= nil then
            native_hits = page.hits
        end
        if use_native and page == nil then
            log("warn", label .. "native 礼装页扫描失败，当前页只做卡面指纹与状态")
        end
        local origins = {}
        if page ~= nil and page.origins ~= nil then origins = page.origins end
        local slots = detect_star_slots(o.location, o.region, origins)
        if #slots == 0 then
            null_streak = null_streak + 1
            if pages == 0 and null_streak >= 3 then
                if first_page_zero_ok then
                    log("info", label .. "首屏零卡（筛选段为空）")
                    pages = 0
                    return result(true)
                end
                log("warn", label .. "首屏零命中（筛选或布局异常），停该段")
                warnings[#warnings + 1] = "首屏零命中"
                failed = true
                break
            end
            if null_streak >= 6 then
                warnings[#warnings + 1] = "连续 6 帧未识别到礼装星行"
                failed = true
                break
            end
            Svc.sleep(600)
        else
            null_streak = 0
            local built = build_frame_hits(slots, native_hits, {
                location = o.location,
                category = o.category,
                has_native = use_native,
                region = o.region,
                unknown_names = o.unknown_names,
                sig_bank = sig_bank,
            })
            fingerprint_miss = fingerprint_miss + built.fingerprint_miss
            partial_skipped = partial_skipped + built.partial_skipped
            if built.unmatched_native > 0 then
                unmatched_native = unmatched_native + built.unmatched_native
            end
            if pages == 0 then
                first_page_hits = #built.hits
                if first_page_hits == 0 and not first_page_zero_ok then
                    warnings[#warnings + 1] = "首屏零卡"
                    failed = true
                    break
                end
            end
            local added = counter.add_frame(built.hits, origins)
            if added == 0 then zero_added_streak = zero_added_streak + 1 else zero_added_streak = 0 end
            if added == 0 and #built.hits > 0 then
                positive_zero_streak = positive_zero_streak + 1
            elseif added > 0 or #built.hits == 0 then
                positive_zero_streak = 0
            end
            pages = pages + 1
            local thumb_top_y = -1
            local thumb_bot_y = -1
            if o.location == "held" then
                pcall(function()
                    local tt = host.match("scrollbar/thumb_top", 0.03, HELD_SCROLL_OPTS.track_roi)
                    local tb = host.match("scrollbar/thumb_bottom", 0.03, HELD_SCROLL_OPTS.track_roi)
                    if tt and tt.found then thumb_top_y = js_round(tt.y) end
                    if tb and tb.found then thumb_bot_y = js_round(tb.y) end
                end)
            end
            log("info", label .. "page=" .. tostring(pages) .. " slots=" .. tostring(#slots)
                .. " hits=" .. tostring(#built.hits) .. " native=" .. tostring(#native_hits)
                .. " origins=" .. json.encode(origins)
                .. " thumb=" .. tostring(thumb_top_y) .. "/" .. tostring(thumb_bot_y)
                .. " added=" .. tostring(added) .. " total=" .. tostring(counter.total)
                .. " scrollY=" .. tostring(js_round(counter.scroll_y)))

            -- 当前帧的未收录卡：同 id 每帧最多只点一次；首现位于裁切行时下一帧会换到完整卡再重试。
            local tried_ids = {}
            for _, u in ipairs(built.hits) do
                if o.category == "real" and js_truthy(u.unknownArt) then
                    if o.tap_budget.used >= o.tap_budget.max then break end
                    if o.unknown_names[u.id] == nil and not tried_ids[u.id] then
                        local tap_y = u.cy - 55
                        if not (tap_y < o.region.y + 20 or tap_y > 700 or u.cx < 20 or u.cx > 1260) then
                            tried_ids[u.id] = true
                            local ok_call, call_err = pcall(try_resolve_unknown, u, {
                                region = o.region,
                                unknown_names = o.unknown_names,
                                tap_budget = o.tap_budget,
                                location = o.location,
                            }, guard)
                            if not ok_call then
                                log("warn", label .. "未收录礼装识别异常: " .. tostring(call_err))
                                warnings[#warnings + 1] = "未收录礼装详情识别异常: " .. tostring(call_err)
                                close_detail(guard)
                            end
                        end
                    end
                end
            end

            if not refresh_ok() then
                failed = true
                break
            end
            local before = snapshot_required(o.region)
            swipe_down(o.location == "held" and 640 or 550)
            Svc.sleep(SCAN_SWIPE.sleep_ms)
            if not refresh_ok() then
                failed = true
                break
            end
            if list_nav.is_region_still(before, o.region, 0.012) then
                still_streak = still_streak + 1
            else
                still_streak = 0
            end
            local at_bottom = thumb_near_bottom(o.location)
            if still_streak >= 2 or positive_zero_streak >= 3 or (at_bottom and zero_added_streak >= 2) then
                return result(true)
            end
            if zero_added_streak >= 4 and still_streak == 0 then
                log("warn", label .. "连续 4 页零新增且画面仍在滚动（识别异常）")
                warnings[#warnings + 1] = "连续 4 页零新增且画面仍在滚动"
                failed = true
                break
            end
            if pages >= o.max_pages then break end
        end
    end
    if (not failed) and pages >= o.max_pages then
        warnings[#warnings + 1] = "达到 max_pages 上限"
        failed = true
    end
    return result(not failed)
end

M.refresh_ok = refresh_ok
M.match_required = match_required
M.snapshot_required = snapshot_required
M.swipe_required = swipe_required
M.wait_region_settled = wait_region_settled
M.detect_star_slots = detect_star_slots
M.build_frame_hits = build_frame_hits
M.read_detail_name = read_detail_name
M.close_detail = close_detail
M.try_resolve_unknown = try_resolve_unknown
M.ensure_top_custom = ensure_top_custom
M.swipe_down = swipe_down
M.thumb_near_bottom = thumb_near_bottom
M.call_equip_page_scan = call_equip_page_scan
M.scan_category = scan_category
M.sig_bank_new = sig_bank_new
M.js_round = js_round
M.js_truthy = js_truthy
M.is_array = is_array
M.log = log

return M
