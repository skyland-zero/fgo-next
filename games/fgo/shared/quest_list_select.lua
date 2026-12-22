-- 自由关卡列表「默认选当前可视最上方完整行」共享选择器（平移 flows/_shared/quest_list_select.ts）。
-- 识别证据：静态模板 map/quest_enter.png；只用当前帧 matchAll，不滚动、不翻页、不猜坐标。
-- 视口内仅有裁切行 / 布局未稳定 / 模板缺失一律 fail-closed。

local host = require("shared.host")
local screen = require("shared.screen")

local M = {}

M.TEMPLATE = "map/quest_enter"
M.THRESHOLD = 0.04
M.ROI = { x = 600, y = 88, w = 640, h = 562 }
M.VIEWPORT = M.ROI

M.ROW = {
    top_offset = 99,
    bottom_offset = 42,
    dedupe_dy = 48,
    stable_px = 12,
}

local function is_cancelled()
    return Svc.cancelled() ~= 0
end

local function trunc_int(n)
    if n >= 0 then return math.floor(n) end
    return math.ceil(n)
end

function M.quest_row_bounds(center_y)
    return {
        top = center_y - M.ROW.top_offset,
        bottom = center_y + M.ROW.bottom_offset,
    }
end

function M.is_complete_visible_quest_row(hit, viewport)
    viewport = viewport or M.VIEWPORT
    local bounds = M.quest_row_bounds(hit.y)
    return bounds.top >= viewport.y
        and bounds.bottom <= viewport.y + viewport.h
        and hit.x >= viewport.x
        and hit.x <= viewport.x + viewport.w
end

--- 纯选择：先过滤完整可见行，按 y 从上到下排序并合并同一行重复命中，返回最上方一行。
function M.pick_topmost_complete_quest_row(hits, viewport)
    viewport = viewport or M.VIEWPORT
    local complete = {}
    for _, h in ipairs(hits or {}) do
        if M.is_complete_visible_quest_row(h, viewport) then
            complete[#complete + 1] = h
        end
    end
    if #complete == 0 then return nil end
    table.sort(complete, function(a, b)
        if a.y ~= b.y then return a.y < b.y end
        return a.score < b.score
    end)
    local rows = {}
    for _, h in ipairs(complete) do
        local last = rows[#rows]
        if last and math.abs(h.y - last.y) < M.ROW.dedupe_dy then
            if h.score < last.score then
                rows[#rows] = h
            end
        else
            rows[#rows + 1] = h
        end
    end
    return rows[1]
end

--- 扫描当前帧：none=不在关卡列表；ready=有可点最上方完整行；clipped=有命中但均被视口裁切。
function M.scan_quest_list()
    local ok, res = pcall(function()
        local hits, err = host.match_all(M.TEMPLATE, M.THRESHOLD, M.ROI, 16)
        if err then
            return { status = "error", hit = nil, total = 0, reason = tostring(err) }
        end
        if not hits or #hits == 0 then
            return { status = "none", hit = nil, total = 0 }
        end
        if screen.is_main_interface() then
            return { status = "none", hit = nil, total = 0 }
        end
        local top = M.pick_topmost_complete_quest_row(hits)
        if not top then
            return { status = "clipped", hit = nil, total = #hits }
        end
        return { status = "ready", hit = top, total = #hits }
    end)
    if not ok then
        return { status = "error", hit = nil, total = 0, reason = tostring(res) }
    end
    return res
end

--- 当前帧是否在自由关卡列表（含只有裁切行的状态）。
function M.is_on_quest_list()
    local scan = M.scan_quest_list()
    return scan.status == "ready" or scan.status == "clipped"
end

--- 连续多帧扫描并选当前可视最上方完整行；返回的 Hit 绑定最新帧，可直接 Act.tap_detected。
function M.select_topmost_visible_quest(opts)
    opts = opts or {}
    local attempts = opts.attempts
    if attempts == nil then attempts = 3 end
    attempts = math.max(1, trunc_int(attempts))
    local interval_ms = opts.interval_ms
    if interval_ms == nil then interval_ms = 120 end
    interval_ms = math.max(0, trunc_int(interval_ms))

    local last_ready = nil
    local last_status = "none"
    local last_total = 0
    local last_reason = nil

    for i = 0, attempts - 1 do
        if is_cancelled() then
            return { status = "cancelled", hit = nil, total = last_total }
        end
        local ok_refresh, refresh_err = host.refresh()
        if not ok_refresh then
            return { status = "error", hit = nil, total = 0, reason = tostring(refresh_err) }
        end
        local scan = M.scan_quest_list()
        last_status = scan.status
        last_total = scan.total
        last_reason = scan.reason
        if scan.status == "none" then
            return { status = "none", hit = nil, total = 0 }
        end
        if scan.status == "error" then
            return { status = "error", hit = nil, total = 0, reason = scan.reason }
        end
        if scan.status == "ready" and scan.hit then
            if last_ready
                and math.abs(scan.hit.y - last_ready.y) <= M.ROW.stable_px
                and math.abs(scan.hit.x - last_ready.x) <= M.ROW.stable_px then
                return { status = "selected", hit = scan.hit, total = scan.total }
            end
            last_ready = scan.hit
        else
            last_ready = nil
        end
        if i + 1 < attempts then Svc.sleep(interval_ms) end
    end

    if last_status == "clipped" then
        return { status = "clipped", hit = nil, total = last_total }
    end
    if last_status == "error" then
        return { status = "error", hit = nil, total = 0, reason = last_reason }
    end
    return { status = "unstable", hit = nil, total = last_total, reason = last_reason }
end

return M
