-- FGO 右侧列表滚动条操作（平移 flows/_shared/scrollbar.ts）。
-- 使用方 meta.lua 的 templates 必须包含 "scrollbar/"。

local host = require("shared.host")

local M = {}

M.TOP_TEMPLATE = "scrollbar/thumb_top"
M.BOTTOM_TEMPLATE = "scrollbar/thumb_bottom"
M.THRESHOLD = 0.02

M.ROI = {
    track = { x = 1235, y = 84, w = 44, h = 520 },
    top_tip = { x = 1235, y = 84, w = 44, h = 34 },
    bottom_tip = { x = 1235, y = 550, w = 44, h = 54 },
}

local function resolve(opts)
    opts = opts or {}
    return {
        track_roi = opts.track_roi or M.ROI.track,
        top_tip_roi = opts.top_tip_roi or M.ROI.top_tip,
        bottom_tip_roi = opts.bottom_tip_roi or M.ROI.bottom_tip,
        threshold = opts.threshold or M.THRESHOLD,
        max_drags = opts.max_drags or 4,
        swipe_ms = opts.swipe_ms or 500,
        hold_ms = opts.hold_ms or 120,
        settle_ms = opts.settle_ms or 500,
        should_continue = opts.should_continue,
    }
end

local function match_hit(name, th, roi)
    local hit = host.match(name, th, roi)
    if hit and hit.found then return hit end
    return nil
end

function M.is_scrollbar_at_top(opts)
    local o = resolve(opts)
    return match_hit(M.TOP_TEMPLATE, o.threshold, o.top_tip_roi) ~= nil
end

function M.is_scrollbar_at_bottom(opts)
    local o = resolve(opts)
    return match_hit(M.BOTTOM_TEMPLATE, o.threshold, o.bottom_tip_roi) ~= nil
end

function M.find_scrollbar_thumb(opts, prefer_bottom)
    local o = resolve(opts)
    local first = prefer_bottom and M.BOTTOM_TEMPLATE or M.TOP_TEMPLATE
    local second = prefer_bottom and M.TOP_TEMPLATE or M.BOTTOM_TEMPLATE
    local hit = match_hit(first, o.threshold, o.track_roi)
    if hit then
        hit.name = first
        return hit
    end
    hit = match_hit(second, o.threshold, o.track_roi)
    if hit then hit.name = second end
    return hit
end

function M.get_scrollbar_thumb_pos(opts)
    local o = resolve(opts)
    local top = match_hit(M.TOP_TEMPLATE, o.threshold, o.track_roi)
    local bottom = match_hit(M.BOTTOM_TEMPLATE, o.threshold, o.track_roi)
    if not top and not bottom then return nil end
    local x = top and top.x or bottom.x
    local center_y
    if top and bottom and bottom.y >= top.y then
        center_y = (top.y + bottom.y) / 2
    else
        center_y = top and top.y or bottom.y
    end
    local track_top = o.top_tip_roi.y
    local track_bottom = o.bottom_tip_roi.y + o.bottom_tip_roi.h
    local span = math.max(1, track_bottom - track_top)
    local ratio = math.max(0, math.min(1, (center_y - track_top) / span))
    return { x = x, center_y = center_y, ratio = ratio }
end

function M.jump_scrollbar_to_ratio(ratio, opts)
    local o = resolve(opts)
    local track_top = o.top_tip_roi.y
    local track_bottom = o.bottom_tip_roi.y + o.bottom_tip_roi.h
    local clamped = math.max(0, math.min(1, ratio))
    local raw_y = track_top + clamped * math.max(1, track_bottom - track_top)
    local target_y = math.floor(math.max(track_top + 10, math.min(track_bottom - 10, raw_y)) + 0.5)
    local moved = false
    for _ = 1, 2 do
        if Svc.cancelled() ~= 0 then error("flow cancelled") end
        host.refresh()
        if o.should_continue and not o.should_continue() then return false end
        local cur = M.get_scrollbar_thumb_pos(o)
        if not cur then return moved end
        if math.abs(cur.center_y - target_y) <= 28 then return true end
        host.swipe(cur.x / 1280, cur.center_y / 720, cur.x / 1280, target_y / 720, o.swipe_ms, o.hold_ms)
        moved = true
        Svc.sleep(o.settle_ms)
    end
    host.refresh()
    return moved
end

function M.scroll_to_top(opts)
    local o = resolve(opts)
    host.refresh()
    if o.should_continue and not o.should_continue() then return "left_page" end
    if M.is_scrollbar_at_top(o) then return "reached" end
    local target_y = o.top_tip_roi.y / 720
    local fallback_swipes = 0
    for _ = 1, o.max_drags do
        if Svc.cancelled() ~= 0 then error("flow cancelled") end
        local thumb = M.find_scrollbar_thumb(o, false)
        if not thumb then
            host.log("info", "未识别到 FGO 右侧滚动条滑块，回退内容滑动回顶")
            local max_fb = math.min(4, math.max(1, o.max_drags))
            for _ = 1, max_fb do
                if Svc.cancelled() ~= 0 then error("flow cancelled") end
                host.swipe(640 / 1280, 230 / 720, 640 / 1280, 620 / 720, 320, 110)
                Svc.sleep(450)
                host.refresh()
                if o.should_continue and not o.should_continue() then return "left_page" end
            end
            return "fallback"
        end
        fallback_swipes = fallback_swipes + 1
        host.log("info", string.format("识别到滚动条滑块 %s=(%d,%d) score=%.4f，拖动回顶", tostring(thumb.name), thumb.x, thumb.y, thumb.score))
        host.swipe(thumb.x / 1280, thumb.y / 720, thumb.x / 1280, target_y, o.swipe_ms, o.hold_ms)
        Svc.sleep(o.settle_ms)
        host.refresh()
        if o.should_continue and not o.should_continue() then return "left_page" end
        if M.is_scrollbar_at_top(o) then return "reached" end
    end
    if M.is_scrollbar_at_top(o) then return "reached" end
    return "fallback"
end

function M.scroll_to_bottom(opts)
    local o = resolve(opts)
    host.refresh()
    if o.should_continue and not o.should_continue() then return "left_page" end
    if M.is_scrollbar_at_bottom(o) then return "reached" end
    local target_y = (o.bottom_tip_roi.y + o.bottom_tip_roi.h - 10) / 720
    for _ = 1, o.max_drags do
        if Svc.cancelled() ~= 0 then error("flow cancelled") end
        local thumb = M.find_scrollbar_thumb(o, true)
        if not thumb then
            host.log("info", "未识别到 FGO 右侧滚动条滑块，回退内容滑动到底部")
            local max_fb = math.min(4, math.max(1, o.max_drags))
            for _ = 1, max_fb do
                if Svc.cancelled() ~= 0 then error("flow cancelled") end
                host.swipe(640 / 1280, 620 / 720, 640 / 1280, 230 / 720, 320, 110)
                Svc.sleep(450)
                host.refresh()
                if o.should_continue and not o.should_continue() then return "left_page" end
            end
            return "fallback"
        end
        host.log("info", string.format("识别到滚动条滑块 %s=(%d,%d) score=%.4f，拖动到底部", tostring(thumb.name), thumb.x, thumb.y, thumb.score))
        host.swipe(thumb.x / 1280, thumb.y / 720, thumb.x / 1280, target_y, o.swipe_ms, o.hold_ms)
        Svc.sleep(o.settle_ms)
        host.refresh()
        if o.should_continue and not o.should_continue() then return "left_page" end
        if M.is_scrollbar_at_bottom(o) then return "reached" end
    end
    if M.is_scrollbar_at_bottom(o) then return "reached" end
    return "fallback"
end

return M
