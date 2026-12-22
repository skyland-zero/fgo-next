-- 剧情右上「跳过 ▶」识别（Lua 版，平移 flows/_shared/story_skip.ts）。
-- 对齐 detect_interlude.zig:findSkip：模板命中后必须通过暗底+白字对比度门控与页面排除。

local host = require("shared.host")
local screen = require("shared.screen")

local M = {}

M.SEARCH_ROI = { x = 1148, y = 16, w = 118, h = 48 }
M.TH = 0.015
local SKIP_BOX_W = 94
local SKIP_BOX_H = 28
local SKIP_DISABLED_ROI = { x = 1162, y = 26, w = 86, h = 26 }

local function has_skip_contrast(hit)
    local box = {
        x = math.floor(hit.x - SKIP_BOX_W / 2),
        y = math.floor(hit.y - SKIP_BOX_H / 2),
        w = SKIP_BOX_W,
        h = SKIP_BOX_H,
    }
    local total = box.w * box.h
    local bright_count = host.count_pixels(box, 185, 185, 185)
    if bright_count == nil then return false end
    local bright = bright_count / total
    local stats = host.image_stats(box)
    if not stats then return false end
    return bright >= 0.08 and bright <= 0.65 and stats.mean_luma <= 175 and stats.median_luma <= 185
end

local function is_skip_disabled()
    local n = host.count_pixels(SKIP_DISABLED_ROI, 195, 195, 195)
    if n == nil then return true end
    return n < 12
end

--- check_story_skip(is_excluded?) -> { hit, transition, reason }
function M.check_story_skip(is_excluded)
    local hit = host.match("battle/跳过文字", M.TH, M.SEARCH_ROI)
    if not hit or not hit.found then
        return { hit = nil, transition = false, reason = "no_match" }
    end
    local close_help = host.match("lottery/draw100_help_close_cn", 0.08, { x = 0, y = 0, w = 230, h = 100 })
    if close_help and close_help.found then
        return { hit = nil, transition = true, reason = "close_help" }
    end
    local back_hit = screen.find_back()
    if back_hit ~= nil or screen.is_main_interface() then
        return { hit = nil, transition = true, reason = "back_or_main" }
    end
    if is_excluded and is_excluded() then
        return { hit = nil, transition = true, reason = "excluded_page" }
    end
    if not has_skip_contrast(hit) then
        return { hit = nil, transition = true, reason = "contrast_reject" }
    end
    if is_skip_disabled() then
        return { hit = nil, transition = true, reason = "skip_disabled" }
    end
    return { hit = hit, transition = false, reason = "ok" }
end

return M
