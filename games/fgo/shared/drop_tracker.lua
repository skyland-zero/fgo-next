-- 战后掉落统计 + 掉落计数停（Lua 版，平移 flows/_shared/drop_tracker.ts）。
-- 使用方 meta.lua templates 需包含 "settle/" 与 "drop_tracker/"，data 含 "settlement_stats.json"，ocr=true。

local host = require("shared.host")
local json = require("shared.json")
local report = require("shared.settlement_report")

local M = {}

M.STATS_FILE = "settlement_stats.json"

M.TMPL = {
    loot_title = "settle/loot_title",
    grid_anchor = "drop_tracker/grid_anchor",
}

M.ROI = {
    loot_title = { x = 0, y = 20, w = 900, h = 100 },
    loot_grid = { x = 80, y = 120, w = 1120, h = 470 },
}

M.TH = { ui = 0.15, anchor = 0.08 }

function M.probe_templates()
    local ok, err = host.refresh()
    if not ok then return tostring(err) end
    local h1, e1 = host.match(M.TMPL.loot_title, M.TH.ui, M.ROI.loot_title)
    if e1 then return tostring(e1) end
    local h2, e2 = host.match(M.TMPL.grid_anchor, M.TH.anchor, M.ROI.loot_grid)
    if e2 then return tostring(e2) end
    return nil
end

local function load_stats(ctx, file)
    local raw = host.read_data(file)
    if not raw then return report.create_empty_stats() end
    local parsed = json.decode(raw)
    if parsed == nil then return report.create_empty_stats() end
    return report.normalize_stats(parsed)
end

local function iso_time()
    -- 简化 ISO 时间：仅用于记录，不依赖 os 库；宿主机有 now_ms 墙钟接口。
    local ms = host.now_ms()
    if not ms then return nil end
    local total_s = math.floor(ms / 1000)
    local days = math.floor(total_s / 86400)
    local sec = total_s % 86400
    local hh = math.floor(sec / 3600)
    local mm = math.floor((sec % 3600) / 60)
    local ss = sec % 60
    -- civil_from_days (Howard Hinnant)
    local z = days + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp + (mp < 10 and 3 or -9)
    if m <= 2 then y = y + 1 end
    return string.format("%04d-%02d-%02dT%02d:%02d:%02d.000Z", y, m, d, hh, mm, ss)
end

--- create_drop_tracker_guard(opts): opts.record_stats, opts.rules, opts.battle_key() -> number,
-- opts.stats_file?; 返回 { guard = fn | nil, get_state = fn }
function M.create_guard(opts)
    local enabled = opts.record_stats or ((opts.rules and #opts.rules > 0) or false)
    local stats_file = opts.stats_file or M.STATS_FILE
    local last_recorded_key = -1
    local stop_reason = nil
    local last_items = {}
    local last_stats = nil
    local local_totals = {}

    local function get_state()
        return { stop_reason = stop_reason, last_items = last_items, last_stats = last_stats }
    end

    if not enabled then
        return { guard = nil, get_state = get_state }
    end

    local function guard()
        if stop_reason then return "stop" end
        local title_hit, terr = host.match(M.TMPL.loot_title, M.TH.ui, M.ROI.loot_title)
        if terr or not title_hit or not title_hit.found then return "continue" end
        local key = opts.battle_key()
        if last_recorded_key == key then return "continue" end

        -- 强制校验锚点模板（预检已通过；防漏配）
        local anchor_hit, aerr = host.match(M.TMPL.grid_anchor, M.TH.anchor, M.ROI.loot_grid)
        if aerr then
            host.log("warn", "drop_tracker: 掉落网格锚点模板不可用: " .. tostring(aerr))
            return "continue"
        end
        if anchor_hit == nil then return "continue" end

        local raw_lines = {}
        local items = {}
        local title_gone = false
        for attempt = 0, 3 do
            local lines, lerr = host.ocr_lines(M.ROI.loot_grid)
            raw_lines = {}
            if lines then
                for _, ln in ipairs(lines) do raw_lines[#raw_lines + 1] = ln.text end
            elseif lerr then
                host.log("warn", "drop_tracker: 掉落 OCR 失败: " .. tostring(lerr))
            end
            items = report.parse_drop_lines(raw_lines)
            if #items > 0 or attempt >= 3 then break end
            if Svc.cancelled() ~= 0 then return "continue" end
            Svc.sleep(250)
            local rok = host.refresh()
            if not rok then break end
            local th = host.match(M.TMPL.loot_title, M.TH.ui, M.ROI.loot_title)
            if not th or not th.found then
                title_gone = true
                break
            end
        end
        if #items == 0 and title_gone then
            host.log("warn", "drop_tracker: 战利品页在 OCR 完成前已离开，本场跳过统计")
            return "continue"
        end
        if #items == 0 then
            host.log("warn", string.format("drop_tracker: 战利品页 OCR 未解析出掉落条目（raw=%d），本场按空掉落记录", #raw_lines))
        end
        last_items = items
        last_recorded_key = key

        local stats = load_stats(nil, stats_file)
        if opts.record_stats then
            stats = report.merge_report(stats, items, iso_time())
            host.write_data(stats_file, json.encode(report.to_json_table(stats)))
            last_stats = stats
        end
        for _, it in ipairs(items) do
            local_totals[it.name] = (local_totals[it.name] or 0) + it.count
        end
        local ev = report.evaluate_drop_stop(local_totals, opts.rules or {})
        if ev.stop then
            stop_reason = table.concat(ev.matched, ", ")
            host.log("info", string.format("drop_tracker: 达到掉落停止规则: %s（本场 %d 条掉落，保留现场）", stop_reason, #items))
            return "stop"
        end
        return "continue"
    end

    return { guard = guard, get_state = get_state }
end

return M
