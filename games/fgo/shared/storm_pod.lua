-- 风暴罐统一预算（Lua 版，平移 flows/_shared/storm_pod.ts）。
-- 纯规划函数用于所有消耗风暴罐的流程；罐数/消耗 0/1 不明确时 fail-closed。

local host = require("shared.host")
local opts_mod = require("shared.opts")

local M = {}

M.CAP = 9
M.DAILY_GAIN = 3

M.POLICIES = { "any", "free_only", "min_pods" }
M.COSTS = { "zero", "one", "unknown" }

function M.parse_policy(v, def)
    return opts_mod.as_enum(v, M.POLICIES, def or "any")
end

local function fullwidth_to_ascii(s)
    local out = {}
    local i = 1
    local n = #s
    while i <= n do
        local b0, b1, b2 = string.byte(s, i, i + 2)
        -- 全角数字 ０..９: EF BC 90 .. EF BC 99
        if b0 == 0xEF and b1 == 0xBC and b2 and b2 >= 0x90 and b2 <= 0x99 then
            out[#out + 1] = string.char(48 + (b2 - 0x90))
            i = i + 3
        else
            out[#out + 1] = string.sub(s, i, i)
            i = i + 1
        end
    end
    return table.concat(out)
end

--- 从 OCR 文本解析风暴罐数量（0~9），兼容全角数字与斜杠误读。
function M.parse_pod_count(text)
    local s = tostring(text or ""):gsub("%s+", "")
    s = fullwidth_to_ascii(s)
    local slash_n = s:match("(%d+)%s*/%s*9")
    if slash_n then
        local n = tonumber(slash_n)
        if n and n >= 0 and n <= M.CAP then return n end
    end
    local fuzzy = s:match("^(%d)[/\\|lI1]9$")
    if fuzzy then
        local n = tonumber(fuzzy)
        if n and n >= 0 and n <= M.CAP then return n end
    end
    local plain = s:match("^(%d)$")
    if plain then
        local n = tonumber(plain)
        if n and n >= 0 and n <= M.CAP then return n end
    end
    return nil
end

--- 纯函数：根据持有罐数、消耗 0/1、策略与保留底线计算可执行场次。
function M.plan_budget(input)
    local requested = math.max(0, math.floor(tonumber(input.requested_runs) or 0))
    local reserve = opts_mod.clamp(math.floor(tonumber(input.reserve_pods) or 0), 0, M.CAP)
    local min_pods = math.max(0, math.floor(tonumber(input.min_pods) or 0))
    local held = input.held
    if held ~= nil and type(held) ~= "number" then held = nil end

    local function fail(reason, remaining)
        return {
            allowed_runs = 0,
            spend_pods = 0,
            free_runs = 0,
            remaining_pods = remaining,
            skip = true,
            reason = reason,
        }
    end

    if input.cost == "unknown" then return fail("pod_cost_unknown", held) end

    if input.cost == "zero" then
        return {
            allowed_runs = requested,
            spend_pods = 0,
            free_runs = requested,
            remaining_pods = held,
            skip = false,
            reason = "free_period",
        }
    end

    if input.policy == "free_only" then return fail("not_free_period", held) end
    if held == nil or held ~= held or held == math.huge or held == -math.huge then
        return fail("pod_count_unknown", held)
    end
    local count = math.floor(held)
    if count < 0 or count > M.CAP then
        return fail("pod_count_out_of_range:" .. tostring(count), held)
    end
    if input.policy == "min_pods" and count < min_pods then
        return fail("below_min_pods", count)
    end
    local usable = math.max(0, count - reserve)
    if usable <= 0 then return fail("reserve_kept", count) end
    local allowed = requested == 0 and usable or math.min(requested, usable)
    if allowed <= 0 then return fail("no_budget", count) end
    return {
        allowed_runs = allowed,
        spend_pods = allowed,
        free_runs = 0,
        remaining_pods = count - allowed,
        skip = false,
        reason = "allowed",
    }
end

M.TMPL = { hud_icon = "storm_pod/hud_icon" }
M.ROI = { hud = { x = 300, y = 640, w = 100, h = 65 } }
M.TH = { icon = 0.05 }

--- 读取当前帧风暴罐持有数（只读，无点击）；模板缺失/图标或数字无法识别返回 ok=false。
function M.read_count()
    local rok, rerr = host.refresh()
    if not rok then
        return { ok = false, count = nil, reason = "templates_pending_or_error:" .. tostring(rerr) }
    end
    local icon, err = host.match(M.TMPL.hud_icon, M.TH.icon, M.ROI.hud)
    if err then
        return { ok = false, count = nil, reason = "templates_pending_or_error:" .. tostring(err) }
    end
    if not icon or not icon.found then
        return { ok = false, count = nil, reason = "hud_icon_not_found" }
    end
    local roi = {
        x = math.min(1260, math.max(0, icon.x + math.floor(icon.w / 2) - 1)),
        y = math.max(0, icon.y - math.floor(icon.h / 2)),
        w = 48,
        h = 28,
    }
    if roi.x + roi.w > 1280 then roi.w = 1280 - roi.x end
    if roi.w <= 10 then return { ok = false, count = nil, reason = "hud_text_roi_invalid" } end
    local txt, oerr = host.ocr_text(roi)
    if txt == nil then
        return { ok = false, count = nil, reason = "templates_pending_or_error:" .. tostring(oerr) }
    end
    local n = M.parse_pod_count(txt)
    if n == nil then
        return { ok = false, count = nil, reason = "pod_count_unreadable:" .. tostring(txt) }
    end
    return { ok = true, count = n }
end

return M
