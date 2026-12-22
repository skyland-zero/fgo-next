-- 通用列表翻页、区域几何与触底/去重辅助（平移 flows/_shared/list_nav.ts）。

local host = require("shared.host")

local M = {}

function M.intersect_rect(a, b)
    local x0 = math.max(a.x, b.x)
    local y0 = math.max(a.y, b.y)
    local x1 = math.min(a.x + a.w, b.x + b.w)
    local y1 = math.min(a.y + a.h, b.y + b.h)
    if x1 <= x0 or y1 <= y0 then return nil end
    return { x = x0, y = y0, w = x1 - x0, h = y1 - y0 }
end

function M.point_in_rect(r, fx, fy)
    return { x = r.x + math.floor(r.w * fx), y = r.y + math.floor(r.h * fy) }
end

function M.swipe_points(a, b, ms, hold_ms)
    if hold_ms ~= nil then
        host.swipe(a.x / 1280, a.y / 720, b.x / 1280, b.y / 720, ms, hold_ms)
    else
        host.swipe(a.x / 1280, a.y / 720, b.x / 1280, b.y / 720, ms)
    end
end

function M.swipe_rect(roi, from_ratio, to_ratio, ms, hold_ms)
    local x = (roi.x + roi.w / 2) / 1280
    local y1 = (roi.y + roi.h * from_ratio) / 720
    local y2 = (roi.y + roi.h * to_ratio) / 720
    if hold_ms and hold_ms > 0 then
        host.swipe(x, y1, x, y2, ms, hold_ms)
    else
        host.swipe(x, y1, x, y2, ms)
    end
end

function M.is_region_still(snapshot_id, roi, max_diff_ratio)
    if max_diff_ratio == nil then max_diff_ratio = 0.01 end
    local ratio = host.diff_ratio(snapshot_id, roi)
    return ratio ~= nil and ratio < max_diff_ratio
end

function M.same_layout(a, b, tolerance_px)
    if tolerance_px == nil then tolerance_px = 2 end
    if #a ~= #b then return false end
    for i = 1, #a do
        if math.abs(a[i] - b[i]) > tolerance_px then return false end
    end
    return true
end

function M.dedupe_by_y(items, get_y, min_delta)
    local out = {}
    for _, item in ipairs(items) do
        local y = get_y(item)
        local dup = false
        for _, kept in ipairs(out) do
            if math.abs(get_y(kept) - y) < min_delta then
                dup = true
                break
            end
        end
        if not dup then out[#out + 1] = item end
    end
    return out
end

--- scan_list_until_bottom(opts): opts.region, opts.on_page(page_index) -> "continue"|"stop",
-- opts.swipe_down?, max_scrolls?, still_limit?, max_diff_ratio?, settle_ms?, refresh?
function M.scan_list_until_bottom(opts)
    local max_scrolls = opts.max_scrolls or 10
    local still_limit = opts.still_limit or 2
    local max_diff_ratio = opts.max_diff_ratio or 0.01
    local settle_ms = opts.settle_ms or 900
    local swipe_down = opts.swipe_down or function()
        M.swipe_rect(opts.region, 0.80, 0.16, 400)
    end
    local do_refresh = opts.refresh or function()
        return host.refresh()
    end
    local still = 0
    for page = 0, max_scrolls do
        if Svc.cancelled() ~= 0 then error("flow cancelled") end
        if opts.on_page(page) == "stop" then return "stopped" end
        if page == max_scrolls then return "max_scrolls" end
        local before = host.snapshot(opts.region)
        swipe_down()
        Svc.sleep(settle_ms)
        if not do_refresh() then return "refresh_failed" end
        if before ~= nil and M.is_region_still(before, opts.region, max_diff_ratio) then
            still = still + 1
            if still >= still_limit then return "bottom" end
        else
            still = 0
        end
    end
    return "max_scrolls"
end

return M
