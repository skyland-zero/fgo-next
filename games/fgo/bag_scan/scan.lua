-- bag_scan 任务内扫描辅助（平移 flows/bag_scan/flow.ts 的扫描/直读部分）。
-- 只做只读查询与模板/OCR/native 调用；所有识别显式局部 ROI，点击仅在 flow 中使用同帧证据。

local json = require("shared.json")
local host = require("shared.host")
local scrollbar = require("shared.scrollbar")
local list_nav = require("shared.list_nav")
local collection_count = require("shared.collection_count")
local stock_sidebar = require("shared.stock_sidebar")

local M = {}

M.LIST_REGION = { x = 70, y = 165, w = 1160, h = 530 }
M.ARCHIVE_LIST_REGION = { x = 50, y = 160, w = 1000, h = 560 }
M.ARCHIVE_EMPTY_ROI = { x = 100, y = 380, w = 900, h = 140 }
M.ARCHIVE_COL_X = { 80, 212, 344, 476, 608, 744, 876 }
M.ARCHIVE_TAB_COUNT_ROIS = {
    servant = { x = 14, y = 126, w = 168, h = 32 },
    equip = { x = 202, y = 126, w = 168, h = 32 },
}
M.SCAN_SWIPE = { y1 = 575, y2 = 275, ms = 700, hold_ms = 220, sleep_ms = 650 }

M.EQUIP_EXP_SPECS = {
    { tpl = "equip_exp/dragon", id = "equip_exp_dragon", name = "礼装经验卡（紫龙）", rarity = 5, th = 0.08 },
    { tpl = "equip_exp/sun", id = "equip_exp_sun", name = "礼装经验卡（金阳）", rarity = 5, th = 0.08 },
    { tpl = "equip_exp/stairs", id = "equip_exp_stairs", name = "礼装经验卡（蓝阶）", rarity = 5, th = 0.08 },
    { tpl = "equip_exp/claw", id = "equip_exp_claw", name = "礼装经验卡（赤爪）", rarity = 5, th = 0.08 },
}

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
    if id == nil then
        error("snapshot 失败: " .. tostring(err))
    end
    return id
end

local function swipe_required(x1, y1, x2, y2, ms, hold_ms)
    local ok, err = host.swipe(x1, y1, x2, y2, ms, hold_ms or 0)
    if not ok then
        error("swipe 失败: " .. tostring(err))
    end
end

local function normalize_hits(raw_hits)
    local out = {}
    if not is_array(raw_hits) then return out end
    for _, h in ipairs(raw_hits) do
        if type(h) == "table" and h ~= json.null then
            local o = {}
            o.id = type(h.id) == "string" and h.id or ""
            if type(h.name) == "string" then o.name = h.name end
            local cls = h["class"]
            if type(cls) == "string" then
                o.className = cls
            elseif type(h.className) == "string" then
                o.className = h.className
            end
            if type(h.rarity) == "number" then o.rarity = h.rarity end
            if type(h.collection_no) == "number" then
                o.collectionNo = h.collection_no
            elseif type(h.collectionNo) == "number" then
                o.collectionNo = h.collectionNo
            end
            if type(h.score) == "number" then o.score = h.score end
            if type(h.template) == "string" then o.template = h.template end
            if type(h.cx) == "number" then o.cx = h.cx else o.cx = 0 end
            if type(h.cy) == "number" then o.cy = h.cy else o.cy = 0 end
            if type(h.col) == "number" then o.col = h.col else o.col = 0 end
            if type(h.row) == "number" then o.row = h.row else o.row = 0 end
            if type(h.hitId) == "number" then
                o.hitId = h.hitId
            elseif type(h.hit_id) == "number" then
                o.hitId = h.hit_id
            end
            if type(h.label_ok) == "boolean" then
                o.labelOk = h.label_ok
            elseif type(h.labelOk) == "boolean" then
                o.labelOk = h.labelOk
            end
            if type(h.level) == "number" then o.level = h.level end
            if type(h.level_cap) == "number" then
                o.levelCap = h.level_cap
            elseif type(h.levelCap) == "number" then
                o.levelCap = h.levelCap
            end
            if type(h.bond_level) == "number" then
                o.bondLevel = h.bond_level
            elseif type(h.bondLevel) == "number" then
                o.bondLevel = h.bondLevel
            end
            if type(h.np_level) == "number" then
                o.npLevel = h.np_level
            elseif type(h.npLevel) == "number" then
                o.npLevel = h.npLevel
            end
            if type(h.label_raw) == "string" then
                o.labelRaw = h.label_raw
            elseif type(h.labelRaw) == "string" then
                o.labelRaw = h.labelRaw
            end
            out[#out + 1] = o
        end
    end
    return out
end

local function call_page_scan(kind, layout, reuse_frame, labels)
    local args = { kind = kind }
    if type(layout) == "string" and #layout > 0 then args.layout = layout end
    if type(labels) == "string" and #labels > 0 then args.labels = labels end
    if reuse_frame then args.reuse_frame = true end
    local ok, raw, cerr = pcall(host.call_native, "fgo.collection-page-scan", args)
    if not ok then
        log("warn", "page-scan(" .. tostring(kind) .. ") 调用失败: " .. tostring(raw))
        return nil
    end
    if cerr then
        log("warn", "page-scan(" .. tostring(kind) .. ") 调用失败: " .. tostring(cerr))
        return nil
    end
    if type(raw) ~= "table" or raw == json.null then return nil end
    if type(raw.found) ~= "boolean" or not is_array(raw.hits) then return nil end
    local r = {
        found = raw.found,
        kind = raw.kind,
        error = raw.error,
        origins = is_array(raw.origins) and to_array(raw.origins) or json.array({}),
        hits = normalize_hits(raw.hits),
    }
    return r
end

--- 静止门控：用廉价 diffRatio 确认列表像素不再变化后再取帧识别。
local function wait_region_settled(region, max_tries)
    max_tries = max_tries or 4
    for _ = 1, max_tries do
        local snap = snapshot_required(region)
        Svc.sleep(200)
        if not refresh_ok() then return false end
        local ratio, derr = host.diff_ratio(snap, region)
        if ratio == nil then
            error("diff_ratio 失败: " .. tostring(derr))
        end
        if ratio < 0.015 then return true end
    end
    return false
end

local function origins_head(origins)
    local parts = {}
    local n = math.min(4, #(origins or {}))
    for i = 1, n do parts[#parts + 1] = tostring(origins[i]) end
    return table.concat(parts, ",")
end

local function settled_scan(kind, region, layout, labels)
    wait_region_settled(region)
    local res = call_page_scan(kind, layout, true, labels)
    local attempt = 0
    while attempt < 2 and res ~= nil and res.found == true and #res.hits <= 2 do
        Svc.sleep(240)
        if not refresh_ok() then break end
        wait_region_settled(region, 2)
        res = call_page_scan(kind, layout, true, labels)
        local hits_n = 0
        if res ~= nil and res.hits ~= nil then hits_n = #res.hits end
        log("debug", "scan " .. tostring(kind) .. " 低命中重试 " .. tostring(attempt + 1) .. ": hits=" .. tostring(hits_n))
        attempt = attempt + 1
    end
    if res == nil or not res.found then
        return { found = false, hits = {}, origins = json.array({}) }
    end
    local hits = res.hits or {}
    local origins = res.origins or json.array({})
    local layout_tag = (type(layout) == "string" and #layout > 0) and ("(" .. layout .. ")") or ""
    log("debug", "scan " .. tostring(kind) .. layout_tag .. ": hits=" .. tostring(#hits)
        .. " origins=" .. origins_head(origins))
    return { found = true, hits = hits, origins = origins }
end

local function swipe_scan_down(x)
    x = x or 1204
    local sw = M.SCAN_SWIPE
    swipe_required(x / 1280, sw.y1 / 720, x / 1280, sw.y2 / 720, sw.ms, sw.hold_ms)
end

local function thumb_near_bottom()
    for _, y in ipairs({ 668, 684, 698 }) do
        local c, err = host.avg_color({ x = 1238, y = y, w = 36, h = 12 })
        if not c then
            error("avg_color 失败: " .. tostring(err))
        end
        if c.r > 120 and c.g > 130 then return true end
    end
    return false
end

local function ensure_top_by_swipes(region, guard)
    local still = 0
    for _ = 1, 12 do
        if Svc.cancelled() ~= 0 then return false end
        local before = snapshot_required(region)
        swipe_required(640 / 1280, 200 / 720, 640 / 1280, 560 / 720, 380, 0)
        Svc.sleep(500)
        if not refresh_ok() then return false end
        if not guard() then return false end
        if list_nav.is_region_still(before, region, 0.01) then
            still = still + 1
            if still >= 2 then break end
        else
            still = 0
        end
    end
    return guard()
end

local function tab_selected_orange(roi)
    local c, err = host.avg_color(roi)
    if not c then error("avg_color 失败: " .. tostring(err)) end
    return c.r > 140 and c.r - c.b > 35
end

--- 列表逐页扫描（平移 scanListPages）：页面守卫 + 静止门控 + 跨页去重 + 触底确认。
local function scan_list_pages(opts)
    local pages = 0
    local first_page_hits = 0
    local still_streak = 0
    local null_streak = 0
    local zero_added_streak = 0
    local positive_zero_streak = 0
    while pages < opts.max_pages and Svc.cancelled() == 0 do
        if not refresh_ok() then
            return { complete = false, pages = pages, first_page_hits = first_page_hits, failed = true }
        end
        if not opts.guard() then
            log("warn", tostring(opts.label) .. " 页面守卫丢失（" .. tostring(opts.guard_label) .. "），停该段扫描")
            return { complete = false, pages = pages, first_page_hits = first_page_hits, failed = true }
        end
        local scan = settled_scan(opts.kind, opts.region, opts.layout, opts.labels)
        if not scan.found then
            null_streak = null_streak + 1
            if pages == 0 and null_streak >= 3 then
                log("warn", tostring(opts.label) .. " 未识别到网格相位（no_grid），停该段")
                return { complete = false, pages = pages, first_page_hits = first_page_hits, failed = true }
            end
            if null_streak >= 8 then
                log("error", tostring(opts.label) .. " 连续 8 次未识别到网格相位，停该段")
                return { complete = false, pages = pages, first_page_hits = first_page_hits, failed = true }
            end
            Svc.sleep(600)
        else
            null_streak = 0
            local hits = scan.hits
            local pseudo_hits = {}
            if opts.pseudo ~= nil then
                local col_x0 = opts.col_x0 or 80
                local col_pitch = opts.col_pitch or 132
                for _, spec in ipairs(opts.pseudo) do
                    local ok, mhits, merr = pcall(host.match_all, spec.tpl, spec.th, opts.region, 64)
                    if not ok then error(tostring(mhits)) end
                    if merr then error("match_all " .. tostring(spec.tpl) .. " 失败: " .. tostring(merr)) end
                    if mhits == nil then mhits = {} end
                    for _, h in ipairs(mhits) do
                        pseudo_hits[#pseudo_hits + 1] = {
                            id = spec.id,
                            name = spec.name,
                            rarity = spec.rarity,
                            collectionNo = 0,
                            score = h.score,
                            template = spec.tpl,
                            cx = h.x,
                            cy = h.y,
                            col = js_round((h.x - col_x0) / col_pitch),
                            row = 0,
                        }
                    end
                end
            end
            local combined = {}
            for _, h in ipairs(hits) do combined[#combined + 1] = h end
            for _, h in ipairs(pseudo_hits) do combined[#combined + 1] = h end
            local page_hits_n = #hits + #pseudo_hits
            local added = opts.counter.add_frame(combined, scan.origins)
            if added == 0 then zero_added_streak = zero_added_streak + 1 else zero_added_streak = 0 end
            if added == 0 and page_hits_n > 0 then
                positive_zero_streak = positive_zero_streak + 1
            elseif added > 0 or page_hits_n == 0 then
                positive_zero_streak = 0
            end
            if pages == 0 then
                first_page_hits = page_hits_n
                if first_page_hits == 0 and not opts.first_page_zero_ok then
                    log("error", tostring(opts.label) .. " 首屏零命中（筛选或布局异常），停该段")
                    return { complete = false, pages = pages, first_page_hits = first_page_hits, failed = true }
                end
            end
            if opts.on_page_hits ~= nil and not opts.on_page_hits(hits) then
                return { complete = false, pages = pages + 1, first_page_hits = first_page_hits, failed = true }
            end
            pages = pages + 1
            log("debug", tostring(opts.label) .. " page=" .. tostring(pages) .. " hits=" .. tostring(page_hits_n)
                .. " added=" .. tostring(added) .. " total=" .. tostring(opts.counter.total)
                .. " scrollY=" .. tostring(js_round(opts.counter.scroll_y))
                .. " origins=" .. origins_head(scan.origins))
            local before = snapshot_required(opts.region)
            swipe_scan_down(opts.swipe_x)
            Svc.sleep(M.SCAN_SWIPE.sleep_ms)
            if not refresh_ok() then
                return { complete = false, pages = pages, first_page_hits = first_page_hits, failed = true }
            end
            if list_nav.is_region_still(before, opts.region, 0.012) then
                still_streak = still_streak + 1
            else
                still_streak = 0
            end
            local at_bottom = scrollbar.is_scrollbar_at_bottom() or thumb_near_bottom()
            if still_streak >= 2 or positive_zero_streak >= 3 or (at_bottom and zero_added_streak >= 2) then
                return { complete = true, pages = pages, first_page_hits = first_page_hits, failed = false }
            end
            if zero_added_streak >= 4 and still_streak == 0 then
                log("warn", tostring(opts.label) .. " 连续 " .. tostring(zero_added_streak)
                    .. " 页零新增且画面仍在滚动（识别异常），该段不完整")
                return { complete = false, pages = pages, first_page_hits = first_page_hits, failed = true }
            end
        end
    end
    log("warn", tostring(opts.label) .. " 未在页数上限内确认到底，标记不完整")
    return { complete = false, pages = pages, first_page_hits = first_page_hits, failed = false }
end

--- 对已筛选「种类=芙芙」的保管室页面按可见卡片槽位计数（不调用人脸库）。
local function scan_archive_fou_count(max_pages, guard)
    if not refresh_ok() or not guard() then
        return { total = 0, exact = false, pages = 0, complete = false }
    end
    if match_required("archive/empty_text", 0.15, M.ARCHIVE_EMPTY_ROI) ~= nil then
        return { total = 0, exact = true, pages = 1, complete = true }
    end
    -- 保管室 7×4 网格（首行顶 y≈170, 行距 149, 卡高 136）。用「卡片亮色/星级带」与蓝底区分。
    local fou_counter = collection_count.instance_counter_new("archive_fou_slots")
    local pages = 0
    local still_streak = 0
    local zero_added = 0
    local single_screen = false
    while pages < max_pages and Svc.cancelled() == 0 do
        if not refresh_ok() or not guard() then
            return { total = fou_counter.total, exact = false, pages = pages, complete = false }
        end
        wait_region_settled(M.ARCHIVE_LIST_REGION, 3)
        local hits = {}
        -- 保管室 4 行满屏行心 y≈238,387,536,685；仅用图鉴占位统计非空槽，按色相粗分避免同图死撞。
        local row_y0s = { 170, 319, 468, 617 }
        for r = 1, #row_y0s do
            local y0 = row_y0s[r]
            for c = 1, #M.ARCHIVE_COL_X do
                local x0 = M.ARCHIVE_COL_X[c]
                local h = math.min(82, 708 - (y0 + 18))
                if h >= 30 then
                    local roi = { x = x0 + 18, y = y0 + 18, w = 86, h = h }
                    local st, serr = host.image_stats(roi)
                    if not st then error("image_stats 失败: " .. tostring(serr)) end
                    local avg, aerr = host.avg_color(roi)
                    if not avg then error("avg_color 失败: " .. tostring(aerr)) end
                    -- 空槽位为平滑浅蓝背景（avg.b - avg.r 高且亮度标准差低）；真实芙芙卡含金/白/橙/紫边框。
                    local is_empty = avg.b - avg.r > 40 and st.mean_sat < 0.45 and st.mean_luma > 100 and st.mean_luma < 175
                    if not is_empty then
                        local bucket = avg.r > avg.b + 15 and "atk" or "hp"
                        hits[#hits + 1] = {
                            id = "fou_" .. bucket,
                            cx = x0 + 61,
                            cy = y0 + 61,
                            col = c - 1,
                            row = r - 1,
                        }
                    end
                end
            end
        end
        if pages == 0 and #hits < 28 then single_screen = true end
        local added = fou_counter.add_frame(hits, {})
        if added == 0 then zero_added = zero_added + 1 else zero_added = 0 end
        pages = pages + 1
        if single_screen and #hits < 28 then
            return { total = #hits, exact = true, pages = 1, complete = true }
        end
        local before = snapshot_required(M.ARCHIVE_LIST_REGION)
        swipe_scan_down(550)
        Svc.sleep(M.SCAN_SWIPE.sleep_ms)
        if not refresh_ok() then
            return { total = fou_counter.total, exact = false, pages = pages, complete = false }
        end
        if list_nav.is_region_still(before, M.ARCHIVE_LIST_REGION, 0.012) then
            still_streak = still_streak + 1
        else
            still_streak = 0
        end
        if still_streak >= 2 or zero_added >= 3 then
            -- 多屏扫描已确认到底（连续页无新增）：累计占位数即精确值；单屏路径在首屏已提前返回。
            return { total = fou_counter.total, exact = true, pages = pages, complete = true }
        end
    end
    return { total = fou_counter.total, exact = false, pages = pages, complete = false }
end

local function read_tab_count(roi)
    for _ = 1, 3 do
        local ok, txt = pcall(host.ocr_text, roi)
        if ok and type(txt) == "string" then
            local pair = stock_sidebar.parse_fraction_pair(txt)
            if pair then return pair end
        end
        Svc.sleep(180)
        if not refresh_ok() then return nil end
    end
    return nil
end

M.refresh_ok = refresh_ok
M.match_required = match_required
M.snapshot_required = snapshot_required
M.swipe_required = swipe_required
M.normalize_hits = normalize_hits
M.call_page_scan = call_page_scan
M.wait_region_settled = wait_region_settled
M.settled_scan = settled_scan
M.swipe_scan_down = swipe_scan_down
M.thumb_near_bottom = thumb_near_bottom
M.ensure_top_by_swipes = ensure_top_by_swipes
M.tab_selected_orange = tab_selected_orange
M.scan_list_pages = scan_list_pages
M.scan_archive_fou_count = scan_archive_fou_count
M.read_tab_count = read_tab_count
M.js_round = js_round
M.js_truthy = js_truthy
M.is_array = is_array
M.to_array = to_array
M.log = log

return M
