-- FGO 列表左下角图标缩放按钮三档（平移 flows/_shared/list_scale.ts）。

local host = require("shared.host")

local M = {}

local ZOOM_ROI = { x = 2, y = 598, w = 110, h = 122 }
local TH = 0.14

local SCALES = {
    { "finest", "inventory/icon_scale_small" },
    { "dense", "bond_fill/icon_scale_dense" },
    { "large", "bond_fill/icon_scale_large" },
}

function M.detect_scale_hit()
    local best = nil
    local scale = "unknown"
    for _, pair in ipairs(SCALES) do
        local hit = host.match(pair[2], TH, ZOOM_ROI)
        if hit and hit.found and (best == nil or hit.score < best.score) then
            best = hit
            best.name = pair[2]
            scale = pair[1]
        end
    end
    return { scale = scale, hit = best }
end

function M.ensure_finest_list()
    local unknown = 0
    for _ = 1, 6 do
        if Svc.cancelled() ~= 0 then return false end
        host.refresh()
        local d = M.detect_scale_hit()
        if d.scale == "finest" then return true end
        if d.scale ~= "unknown" and d.hit then
            unknown = 0
            host.log("debug", "列表缩放按钮命中 " .. d.scale .. "，切换最大密度")
            Act.tap_detected(d.hit.tok)
            Svc.sleep(900)
        else
            unknown = unknown + 1
            if unknown >= 2 then
                host.log("warn", "列表图标缩放按钮三档模板均未命中，保持当前布局（fail-closed）")
                return false
            end
            Svc.sleep(500)
        end
    end
    host.refresh()
    return M.detect_scale_hit().scale == "finest"
end

function M.ensure_dense_list()
    local unknown = 0
    for _ = 1, 8 do
        if Svc.cancelled() ~= 0 then return false end
        host.refresh()
        local d = M.detect_scale_hit()
        if d.scale == "dense" or d.scale == "finest" then return true end
        if d.scale == "unknown" then
            unknown = unknown + 1
            if unknown >= 2 then
                host.log("warn", "列表图标大小按钮状态无法确认（密排/大图模板均未命中），按非密排继续")
                return false
            end
            Svc.sleep(500)
        else
            unknown = 0
            if d.hit then Act.tap_detected(d.hit.tok) end
            Svc.sleep(900)
        end
    end
    host.refresh()
    local last = M.detect_scale_hit().scale
    return last == "dense" or last == "finest"
end

return M
