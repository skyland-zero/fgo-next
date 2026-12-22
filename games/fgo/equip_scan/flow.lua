-- equip_scan 主流程（平移 flows/equip_scan/flow.ts）：只读概念礼装盘点，绝不强化/变还/解锁定。
-- 扫描核心在任务内 scan.lua；点击全部走同帧识别证据（Act.tap_detected / host.tap_roi）。

local json = require("shared.json")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local screen = require("shared.screen")
local archive_nav = require("shared.archive_nav")
local collection_nav = require("shared.collection_nav")
local collection_filter = require("shared.collection_filter")
local list_scale = require("shared.list_scale")
local stock_sidebar = require("shared.stock_sidebar")
local scan = require("scan")

local AUDIT_FILE = "equip_audit.json"
local CHECKLIST_FILE = "equip_checklist.md"
local ARCHIVE_TAB_COUNT_ROI = { x = 202, y = 126, w = 168, h = 32 }

local function log(level, msg)
    host.log(level, msg)
end

local function js_truthy(v)
    if v == nil or v == false or v == json.null then return false end
    if type(v) == "number" then return v ~= 0 and v == v end
    if type(v) == "string" then return #v > 0 end
    return true
end

local function trim_ws(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function wall_now_ms()
    local ms = host.now_ms()
    if type(ms) == "number" then return ms end
    return Svc.now_ms()
end

local function epoch_ms_to_iso(ms)
    ms = math.floor(ms or 0)
    local day_ms = 86400000
    local days = math.floor(ms / day_ms)
    local rem = ms - days * day_ms
    if rem < 0 then
        rem = rem + day_ms
        days = days - 1
    end
    local hh = math.floor(rem / 3600000)
    rem = rem - hh * 3600000
    local mm = math.floor(rem / 60000)
    rem = rem - mm * 60000
    local ss = math.floor(rem / 1000)
    local milli = rem - ss * 1000
    -- civil_from_days（Howard Hinnant）：纯算术 UTC 日期，沙箱无 os.date。
    local z = days + 719468
    local era_raw = z / 146097
    local era
    if era_raw >= 0 then era = math.floor(era_raw) else era = math.floor(era_raw) - 1 end
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524)
        - math.floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp + (mp < 10 and 3 or -9)
    if m <= 2 then y = y + 1 end
    return string.format("%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
        y, m, d, hh, mm, ss, math.floor(milli + 0.5))
end

local function output_array(src)
    local out = {}
    for i = 1, #(src or {}) do out[i] = src[i] end
    return json.array(out)
end

local function eget(t, ...)
    if type(t) ~= "table" or t == json.null then return nil end
    local n = select("#", ...)
    for i = 1, n do
        local k = select(i, ...)
        local v = t[k]
        if v ~= nil and v ~= json.null then return v end
    end
    return nil
end

-- 前向声明：run_equip_scan 在定义时引用，具体实现在文件后半部。
local summarize_category
local render_checklist

local function tap_archive_roi(roi, what)
    local ev, err = host.match("archive/title", archive_nav.TH.title, archive_nav.ROI.title)
    if err then
        log("warn", "礼装盘点：保管室页签点击证据匹配失败: " .. tostring(err))
        return false
    end
    if not ev or not ev.found then
        log("warn", "礼装盘点：保管室标题未命中，拒绝盲点 " .. tostring(what))
        return false
    end
    local ok, terr = host.tap_roi(ev.tok, roi)
    if not ok then
        log("warn", "礼装盘点：保管室页签点击失败(" .. tostring(what) .. "): " .. tostring(terr))
        return false
    end
    return true
end

local function run_equip_scan(cfg)
    if type(cfg) == "string" and #cfg > 0 then
        local v = json.decode(cfg)
        if type(v) == "table" and v ~= json.null then cfg = v end
    end
    if type(cfg) ~= "table" or cfg == json.null then cfg = {} end
    local o = cfg
    if type(cfg.opts) == "table" and cfg.opts ~= json.null then o = cfg.opts end

    local opts = {
        scanHeld = opts_mod.as_bool(o.scan_held, true),
        scanArchive = opts_mod.as_bool(o.scan_archive, true),
        resolveUnknown = opts_mod.as_bool(o.resolve_unknown, true),
        maxPages = math.max(1, opts_mod.as_int(o.max_pages, 400)),
        maxUnknownTaps = opts_mod.clamp(opts_mod.as_int(o.max_unknown_taps, 80), 0, 500),
    }
    local notes = {
        "只读盘点：未执行强化、变还、锁定/解除锁定或任何道具消耗。",
        "真礼装 = 种类筛选中除「经验值礼装」外的 7 类；星级/锁定/装备中/满破由卡面图标识别。",
    }
    local function note(msg) notes[#notes + 1] = msg end

    local unknown_names = {}
    local tap_budget = { used = 0, max = opts.maxUnknownTaps }
    local summaries = {}
    local held_tab = nil
    local archive_tab = nil
    local held_guard = function() return collection_nav.small_icons_visible() end
    local archive_guard = function() return archive_nav.archive_title_visible() end

    local function refresh_ok()
        return scan.refresh_ok()
    end

    local function dismiss_filter_modal()
        if not refresh_ok() then return false end
        if not collection_filter.filter_modal_open() then return true end
        for _ = 1, 3 do
            if collection_filter.cancel_filter_modal() then break end
            Svc.sleep(400)
            if not refresh_ok() then return false end
        end
        Svc.sleep(300)
        if not refresh_ok() then return false end
        return not collection_filter.filter_modal_open()
    end

    local function read_tab_count(roi)
        for _ = 1, 4 do
            local ok, txt = pcall(host.ocr_text, roi)
            if ok and type(txt) == "string" then
                local pair = stock_sidebar.parse_fraction_pair(txt)
                log("info", "页签 OCR 原文: " .. json.encode(txt) .. " => "
                    .. (pair and (tostring(pair.count) .. "/" .. tostring(pair.cap)) or "未解析"))
                if pair then return pair end
            end
            Svc.sleep(180)
            if not refresh_ok() then return nil end
        end
        return nil
    end

    local ok_flow, flow_err = pcall(function()
        if not dismiss_filter_modal() then
            note("残留筛选面板关闭失败，本次不扫描（fail-closed）")
            log("error", "残留筛选面板关闭失败，本次不扫描")
            opts.scanHeld = false
            opts.scanArchive = false
        end
        if opts.scanHeld then
            if not collection_nav.enter_servant_list() then
                note("进入灵基一览失败，所持礼装段未扫")
                log("error", "进入灵基一览失败，所持礼装未扫")
            elseif not collection_nav.ensure_finest_icons() then
                note("所持礼装最密布局未确认")
                log("error", "所持礼装最密布局未确认")
            elseif not collection_nav.switch_to_equip_page() then
                note("切到概念礼装页签失败，所持礼装段未扫")
                log("error", "切到概念礼装页签失败，所持礼装未扫")
            else
                held_guard = function()
                    return collection_nav.small_icons_visible() and not collection_filter.filter_modal_open()
                end
                held_tab = read_tab_count(collection_nav.INV_TAB_COUNT_ROIS.equip)
                log("info", "所持礼装页签: "
                    .. (held_tab and (tostring(held_tab.count) .. "/" .. tostring(held_tab.cap)) or "未读出"))

                local rf = collection_filter.apply_equip_kind_filter("real", "礼装盘点·所持真礼装")
                if not rf.ok then
                    note("所持真礼装筛选失败: " .. tostring(rf.reason))
                    log("error", "所持真礼装筛选失败: " .. tostring(rf.reason))
                    if not dismiss_filter_modal() then note("所持真礼装筛选后残留面板关闭失败") end
                else
                    local top = scan.ensure_top_custom(scan.HELD_SCROLL_OPTS, scan.LIST_REGION, held_guard)
                    if not top then
                        note("所持真礼装列表回顶失败")
                        log("warn", "所持真礼装列表回顶失败，继续尝试扫描")
                    end
                    local rr = scan.scan_category({
                        location = "held",
                        category = "real",
                        layout = "inventory8",
                        region = scan.LIST_REGION,
                        max_pages = opts.maxPages,
                        resolve_unknown = opts.resolveUnknown,
                        unknown_names = unknown_names,
                        tap_budget = tap_budget,
                    })
                    summaries[#summaries + 1] = summarize_category(rr, unknown_names)
                    log("info", "所持真礼装扫描: 份数=" .. tostring(#rr.entries) .. " 页=" .. tostring(rr.pages)
                        .. " 完整=" .. tostring(rr.complete) .. " 指纹缺失=" .. tostring(rr.fingerprint_miss)
                        .. " 裁切跳过=" .. tostring(rr.partial_skipped)
                        .. " native未匹配=" .. tostring(rr.unmatched_native))
                    for _, w in ipairs(rr.warnings) do note("所持真礼装: " .. tostring(w)) end
                end

                local ef = collection_filter.apply_equip_kind_filter("exp", "礼装盘点·所持经验值礼装")
                if not ef.ok then
                    note("所持经验值礼装筛选失败: " .. tostring(ef.reason))
                    log("error", "所持经验值礼装筛选失败: " .. tostring(ef.reason))
                    if not dismiss_filter_modal() then note("所持经验值礼装筛选后残留面板关闭失败") end
                else
                    local top = scan.ensure_top_custom(scan.HELD_SCROLL_OPTS, scan.LIST_REGION, held_guard)
                    if not top then
                        note("所持经验值礼装列表回顶失败")
                        log("warn", "所持经验值礼装列表回顶失败，继续尝试扫描")
                    end
                    local er = scan.scan_category({
                        location = "held",
                        category = "exp",
                        layout = "inventory8",
                        region = scan.LIST_REGION,
                        max_pages = opts.maxPages,
                        resolve_unknown = false,
                        unknown_names = unknown_names,
                        tap_budget = tap_budget,
                    })
                    summaries[#summaries + 1] = summarize_category(er, unknown_names)
                    log("info", "所持经验值礼装扫描: 份数=" .. tostring(#er.entries) .. " 页=" .. tostring(er.pages)
                        .. " 完整=" .. tostring(er.complete) .. " 裁切跳过=" .. tostring(er.partial_skipped))
                    for _, w in ipairs(er.warnings) do note("所持经验值礼装: " .. tostring(w)) end
                end
                -- 复位筛选，避免把经验值礼装筛选留给其他流程。
                local ok_af, af_err = pcall(function()
                    local af = collection_filter.apply_equip_kind_filter("all", "礼装盘点·复位筛选")
                    if not af.ok then
                        note("所持礼装筛选复位失败: " .. tostring(af.reason))
                        if not dismiss_filter_modal() then note("所持礼装复位后残留面板关闭失败") end
                    end
                end)
                if not ok_af then
                    note("所持礼装筛选复位异常: " .. tostring(af_err))
                    dismiss_filter_modal()
                end
            end
        end

        if opts.scanArchive then
            local nav = archive_nav.open_archive({ direction = "toHeld", label = "礼装盘点·保管室" })
            if not nav.ok then
                note("保管室进入失败: " .. tostring(nav.reason))
                log("warn", "保管室进入失败: " .. tostring(nav.reason))
            else
                archive_guard = function()
                    return archive_nav.archive_title_visible() and not collection_filter.filter_modal_open()
                end
                tap_archive_roi({ x = 269, y = 118, w = 46, h = 21 }, "保管室礼装页签")
                Svc.sleep(1000)
                if not refresh_ok() then
                    note("保管室礼装页切换后截图失败")
                else
                    local equip_tab_color = host.avg_color({ x = 202, y = 98, w = 168, h = 61 })
                    local tab_ok = equip_tab_color ~= nil and equip_tab_color.r > 140
                        and (equip_tab_color.r - equip_tab_color.b) > 35
                    if not tab_ok then note("保管室礼装页签未确认选中") end
                    log("info", "保管室礼装页签选中=" .. tostring(tab_ok))
                    if not list_scale.ensure_finest_list() then note("保管室礼装最密布局未确认") end
                    archive_tab = read_tab_count(ARCHIVE_TAB_COUNT_ROI)
                    log("info", "保管室礼装页签: "
                        .. (archive_tab and (tostring(archive_tab.count) .. "/" .. tostring(archive_tab.cap)) or "未读出"))
                    local rf = collection_filter.apply_equip_kind_filter("real", "礼装盘点·保管室真礼装")
                    if not rf.ok then
                        note("保管室真礼装筛选失败: " .. tostring(rf.reason))
                        log("error", "保管室真礼装筛选失败: " .. tostring(rf.reason))
                        if not dismiss_filter_modal() then note("保管室真礼装筛选后残留面板关闭失败") end
                    else
                        local top = scan.ensure_top_custom(scan.ARCHIVE_SCROLL_OPTS, scan.ARCHIVE_LIST_REGION, archive_guard)
                        if not top then note("保管室真礼装列表回顶失败") end
                        local rr = scan.scan_category({
                            location = "archive",
                            category = "real",
                            layout = "archive7",
                            region = scan.ARCHIVE_LIST_REGION,
                            max_pages = opts.maxPages,
                            resolve_unknown = opts.resolveUnknown,
                            unknown_names = unknown_names,
                            tap_budget = tap_budget,
                        })
                        summaries[#summaries + 1] = summarize_category(rr, unknown_names)
                        log("info", "保管室真礼装扫描: 份数=" .. tostring(#rr.entries) .. " 页=" .. tostring(rr.pages)
                            .. " 完整=" .. tostring(rr.complete) .. " 指纹缺失=" .. tostring(rr.fingerprint_miss)
                            .. " 裁切跳过=" .. tostring(rr.partial_skipped)
                            .. " native未匹配=" .. tostring(rr.unmatched_native))
                        for _, w in ipairs(rr.warnings) do note("保管室真礼装: " .. tostring(w)) end
                    end
                    local ef = collection_filter.apply_equip_kind_filter("exp", "礼装盘点·保管室经验值礼装")
                    if not ef.ok then
                        note("保管室经验值礼装筛选失败: " .. tostring(ef.reason))
                        log("error", "保管室经验值礼装筛选失败: " .. tostring(ef.reason))
                        if not dismiss_filter_modal() then note("保管室经验值礼装筛选后残留面板关闭失败") end
                    else
                        local top = scan.ensure_top_custom(scan.ARCHIVE_SCROLL_OPTS, scan.ARCHIVE_LIST_REGION, archive_guard)
                        if not top then note("保管室经验值礼装列表回顶失败") end
                        local er = scan.scan_category({
                            location = "archive",
                            category = "exp",
                            layout = "archive7",
                            region = scan.ARCHIVE_LIST_REGION,
                            max_pages = opts.maxPages,
                            resolve_unknown = false,
                            unknown_names = unknown_names,
                            tap_budget = tap_budget,
                        })
                        summaries[#summaries + 1] = summarize_category(er, unknown_names)
                        log("info", "保管室经验值礼装扫描: 份数=" .. tostring(#er.entries) .. " 页=" .. tostring(er.pages)
                            .. " 完整=" .. tostring(er.complete))
                        for _, w in ipairs(er.warnings) do note("保管室经验值礼装: " .. tostring(w)) end
                    end
                    local ok_af, af_err = pcall(function()
                        local af = collection_filter.apply_equip_kind_filter("all", "礼装盘点·保管室复位筛选")
                        if not af.ok then
                            note("保管室筛选复位失败: " .. tostring(af.reason))
                            if not dismiss_filter_modal() then note("保管室复位后残留面板关闭失败") end
                        end
                    end)
                    if not ok_af then
                        note("保管室筛选复位异常: " .. tostring(af_err))
                        dismiss_filter_modal()
                    end
                end
            end
        end
    end)
    if not ok_flow then
        log("error", "礼装盘点流程异常: " .. tostring(flow_err))
        note("流程异常: " .. tostring(flow_err))
    end

    -- 校验、输出。
    local function find_summary(loc, cat)
        for _, x in ipairs(summaries) do
            if x.location == loc and x.category == cat then return x end
        end
        return nil
    end
    local held_real_sum = find_summary("held", "real")
    local held_exp_sum = find_summary("held", "exp")
    local arch_real_sum = find_summary("archive", "real")
    local arch_exp_sum = find_summary("archive", "exp")
    local held_sum = (held_real_sum and held_real_sum.copies or 0)
        + (held_exp_sum and held_exp_sum.copies or 0)
    local arch_sum = (arch_real_sum and arch_real_sum.copies or 0)
        + (arch_exp_sum and arch_exp_sum.copies or 0)
    local held_ok = false
    if held_tab then held_ok = held_sum == held_tab.count end
    local archive_ok = false
    if archive_tab then archive_ok = arch_sum == archive_tab.count end
    if held_tab and not held_ok then
        note("所持礼装校验和不一致: 扫描 " .. tostring(held_sum) .. " vs 页签 " .. tostring(held_tab.count))
    end
    if archive_tab and not archive_ok then
        note("保管室礼装校验和不一致: 扫描 " .. tostring(arch_sum) .. " vs 页签 " .. tostring(archive_tab.count))
    end
    local unknown_resolved = 0
    local unknown_total = 0
    for _, v in pairs(unknown_names) do
        unknown_total = unknown_total + 1
        if type(v) == "string" and #v > 0 then unknown_resolved = unknown_resolved + 1 end
    end

    local audit = {
        schema_version = 1,
        kind = "equip_scan",
        generated_at_epoch = math.floor(wall_now_ms() / 1000),
        options = {
            scanHeld = opts.scanHeld,
            scanArchive = opts.scanArchive,
            resolveUnknown = opts.resolveUnknown,
            maxPages = opts.maxPages,
            maxUnknownTaps = opts.maxUnknownTaps,
        },
        scan_complete = {
            held_real = (held_real_sum ~= nil and held_real_sum.complete == true),
            held_exp = (held_exp_sum ~= nil and held_exp_sum.complete == true),
            archive_real = (arch_real_sum ~= nil and arch_real_sum.complete == true),
            archive_exp = (arch_exp_sum ~= nil and arch_exp_sum.complete == true),
            held_sum_ok = held_ok,
            archive_sum_ok = archive_ok,
        },
        checksums = {
            held_tab = (held_tab ~= nil) and held_tab.count or json.null,
            held_cap = (held_tab ~= nil) and held_tab.cap or json.null,
            held_real_copies = held_real_sum ~= nil and held_real_sum.copies or 0,
            held_exp_copies = held_exp_sum ~= nil and held_exp_sum.copies or 0,
            held_sum = held_sum,
            held_sum_ok = held_ok,
            archive_tab = (archive_tab ~= nil) and archive_tab.count or json.null,
            archive_cap = (archive_tab ~= nil) and archive_tab.cap or json.null,
            archive_real_copies = arch_real_sum ~= nil and arch_real_sum.copies or 0,
            archive_exp_copies = arch_exp_sum ~= nil and arch_exp_sum.copies or 0,
            archive_sum = arch_sum,
            archive_sum_ok = archive_ok,
            unknown_name_resolved = unknown_resolved,
            unknown_taps_used = tap_budget.used,
        },
        held_real = held_real_sum ~= nil and held_real_sum or json.null,
        held_exp = held_exp_sum ~= nil and held_exp_sum or json.null,
        archive_real = arch_real_sum ~= nil and arch_real_sum or json.null,
        archive_exp = arch_exp_sum ~= nil and arch_exp_sum or json.null,
        notes = output_array(notes),
    }
    local wrote_audit = false
    local ok_audit, audit_err = pcall(function()
        local encoded = json.encode(audit)
        local wok, werr = host.write_data(AUDIT_FILE, encoded)
        if not wok then error(tostring(werr or "write failed")) end
    end)
    if ok_audit then
        wrote_audit = true
    else
        log("error", "equip_audit 写入失败: " .. tostring(audit_err))
        note("equip_audit 写入失败: " .. tostring(audit_err))
    end
    local wrote_checklist = false
    local ok_list, list_err = pcall(function()
        local md = render_checklist(opts, held_tab, archive_tab, summaries, notes)
        local wok, werr = host.write_data(CHECKLIST_FILE, md)
        if not wok then error(tostring(werr or "write failed")) end
    end)
    if ok_list then
        wrote_checklist = true
    else
        log("error", "equip_checklist 写入失败: " .. tostring(list_err))
    end
    log("info", "礼装盘点结束: 所持[页签="
        .. (held_tab and tostring(held_tab.count) or "?")
        .. " 真礼装=" .. tostring(held_real_sum and held_real_sum.copies or 0)
        .. " 经验值=" .. tostring(held_exp_sum and held_exp_sum.copies or 0)
        .. " 合计=" .. tostring(held_sum) .. " 校验=" .. tostring(held_ok)
        .. " 未收录种=" .. tostring((held_real_sum and held_real_sum.unknownKinds or 0)
            + (arch_real_sum and arch_real_sum.unknownKinds or 0)) .. "] "
        .. "保管室[页签=" .. (archive_tab and tostring(archive_tab.count) or "?")
        .. " 真礼装=" .. tostring(arch_real_sum and arch_real_sum.copies or 0)
        .. " 经验值=" .. tostring(arch_exp_sum and arch_exp_sum.copies or 0)
        .. " 合计=" .. tostring(arch_sum) .. " 校验=" .. tostring(archive_ok) .. "] "
        .. "未收录名称识别=" .. tostring(unknown_resolved) .. "/" .. tostring(unknown_total)
        .. " taps=" .. tostring(tap_budget.used)
        .. " wrote=" .. tostring(wrote_audit) .. "/" .. tostring(wrote_checklist))
    log("info", "礼装盘点产物: " .. AUDIT_FILE .. (wrote_audit and " ✓" or " ✗")
        .. " / " .. CHECKLIST_FILE .. (wrote_checklist and " ✓" or " ✗"))

    -- 回主界面，保留可用现场。
    pcall(function()
        if collection_nav.small_icons_visible() then collection_nav.close_servant_list() end
        for _ = 1, 3 do
            if not refresh_ok() then break end
            local close_hit = scan.match_required("stock/select_close", 0.01, { x = 0, y = 0, w = 220, h = 90 })
            if not close_hit then break end
            local rc = Act.tap_detected(close_hit.tok)
            if rc ~= 0 then error("tap_detected 失败 rc=" .. tostring(rc)) end
            Svc.sleep(800)
        end
        screen.return_to_main({ max_steps = 6, step_sleep_ms = 900, refresh = refresh_ok })
    end)
    return true, "done"
end

local function kind_name(e, unknown_names)
    local nm = eget(e, "name")
    if type(nm) == "string" and #nm > 0 then return nm end
    local unknown = js_truthy(eget(e, "unknownArt", "unknown_art"))
    if unknown then
        local id = eget(e, "id")
        local v = unknown_names[id]
        if type(v) == "string" then return v end
        return ""
    end
    if type(nm) == "string" then return nm end
    return ""
end

summarize_category = function(result, unknown_names)
    local by_id = {}
    local order = {}
    for _, e in ipairs(result.entries) do
        local id = eget(e, "id") or ""
        if id ~= "" then
            local row = by_id[id]
            if row == nil then
                row = {
                    id = id,
                    name = kind_name(e, unknown_names),
                    rarity = eget(e, "rarity") or 0,
                    copies = 0,
                    unknownArt = false,
                    matchedTemplate = eget(e, "template") or "",
                    score = eget(e, "score") or 0,
                    locked = 0,
                    unlocked = 0,
                    lockUnknown = 0,
                    equipped = 0,
                    unequipped = 0,
                    equipUnknown = 0,
                    mlb = 0,
                    notMlb = 0,
                    mlbUnknown = 0,
                    conflicts = 0,
                }
                by_id[id] = row
                order[#order + 1] = row
            end
            row.copies = row.copies + 1
            if js_truthy(eget(e, "unknownArt", "unknown_art")) then row.unknownArt = true end
            if #row.name == 0 then row.name = kind_name(e, unknown_names) end
            local r = eget(e, "rarity")
            if js_truthy(r) and r > row.rarity then row.rarity = r end
            local sc = eget(e, "score")
            if js_truthy(sc) and sc > row.score then row.score = sc end
            if js_truthy(eget(e, "statusConflict", "status_conflict")) then
                row.conflicts = row.conflicts + 1
            end
            if js_truthy(eget(e, "lockedKnown", "locked_known")) then
                if js_truthy(eget(e, "locked")) then row.locked = row.locked + 1
                else row.unlocked = row.unlocked + 1 end
            else
                row.lockUnknown = row.lockUnknown + 1
            end
            if js_truthy(eget(e, "equippedKnown", "equipped_known")) then
                if js_truthy(eget(e, "equipped")) then row.equipped = row.equipped + 1
                else row.unequipped = row.unequipped + 1 end
            else
                row.equipUnknown = row.equipUnknown + 1
            end
            if js_truthy(eget(e, "mlbKnown", "mlb_known")) then
                if js_truthy(eget(e, "mlb")) then row.mlb = row.mlb + 1
                else row.notMlb = row.notMlb + 1 end
            else
                row.mlbUnknown = row.mlbUnknown + 1
            end
        end
    end
    table.sort(order, function(a, b)
        if a.rarity ~= b.rarity then return a.rarity > b.rarity end
        if a.copies ~= b.copies then return a.copies > b.copies end
        if a.name ~= b.name then return a.name < b.name end
        if a.id ~= b.id then return a.id < b.id end
        return false
    end)
    local sum = {
        locked = 0, unlocked = 0, lockUnknown = 0,
        equipped = 0, unequipped = 0, equipUnknown = 0,
        mlb = 0, notMlb = 0, mlbUnknown = 0, conflicts = 0,
        unknownKinds = 0,
    }
    for _, k in ipairs(order) do
        sum.locked = sum.locked + k.locked
        sum.unlocked = sum.unlocked + k.unlocked
        sum.lockUnknown = sum.lockUnknown + k.lockUnknown
        sum.equipped = sum.equipped + k.equipped
        sum.unequipped = sum.unequipped + k.unequipped
        sum.equipUnknown = sum.equipUnknown + k.equipUnknown
        sum.mlb = sum.mlb + k.mlb
        sum.notMlb = sum.notMlb + k.notMlb
        sum.mlbUnknown = sum.mlbUnknown + k.mlbUnknown
        sum.conflicts = sum.conflicts + k.conflicts
        if k.unknownArt then sum.unknownKinds = sum.unknownKinds + 1 end
    end
    local warnings = {}
    for i = 1, #(result.warnings or {}) do warnings[i] = result.warnings[i] end
    -- 审计 instances 保持原 TS PageHitInfo 字段名：兼容 shared collection_count 可能写入的 snake_case 别名。
    local alias_map = {
        global_y = "globalY",
        status_conflict = "statusConflict",
        unknown_art = "unknownArt",
        locked_known = "lockedKnown",
        equipped_known = "equippedKnown",
        mlb_known = "mlbKnown",
        row_hint = "rowHint",
        collection_no = "collectionNo",
        class_name = "className",
    }
    local instances = {}
    for i = 1, #(result.entries or {}) do
        local e = result.entries[i]
        local copy = {}
        for k, v in pairs(e) do
            local mapped = alias_map[k] or k
            copy[mapped] = v
        end
        instances[i] = copy
    end
    return {
        location = result.location,
        category = result.category,
        complete = result.complete,
        pages = result.pages,
        copies = #result.entries,
        kinds = #order,
        locked = sum.locked,
        unlocked = sum.unlocked,
        lockUnknown = sum.lockUnknown,
        equipped = sum.equipped,
        unequipped = sum.unequipped,
        equipUnknown = sum.equipUnknown,
        mlb = sum.mlb,
        notMlb = sum.notMlb,
        mlbUnknown = sum.mlbUnknown,
        conflicts = sum.conflicts,
        unknownKinds = sum.unknownKinds,
        fingerprintMiss = result.fingerprint_miss,
        partialSkipped = result.partial_skipped,
        unmatchedNative = result.unmatched_native,
        warnings = json.array(warnings),
        kindsList = json.array(order),
        instances = json.array(instances),
    }
end

local function clamp_for_md(s)
    return (tostring(s or ""):gsub("|", "/"))
end

local function name_for_row(k, category)
    local n = trim_ws(k.name)
    if #n > 0 then return clamp_for_md(n) end
    if category == "exp" then return "礼装经验卡（未辨种类）" end
    return "未识别名称"
end

local function id_for_row(k, category)
    if category == "exp" then return "exp-" .. tostring(k.rarity) .. "★" end
    if k.unknownArt then
        local fp = k.id:gsub("^unk_%d+_", "")
        if #fp > 16 then fp = fp:sub(1, 16) end
        return "未收录:" .. fp
    end
    return k.id
end

render_checklist = function(opts, held_tab, archive_tab, summaries, notes)
    local lines = {}
    local function push(line) lines[#lines + 1] = line end
    local function find_sum(loc, cat)
        for _, x in ipairs(summaries) do
            if x.location == loc and x.category == cat then return x end
        end
        return nil
    end
    push("# 概念礼装盘点清单")
    push("")
    local now = epoch_ms_to_iso(wall_now_ms())
    push("- 生成时间: " .. now)
    push("- 选项: scan_held=" .. tostring(opts.scanHeld) .. " scan_archive=" .. tostring(opts.scanArchive)
        .. " resolve_unknown=" .. tostring(opts.resolveUnknown) .. " max_pages=" .. tostring(opts.maxPages)
        .. " max_unknown_taps=" .. tostring(opts.maxUnknownTaps))
    local held_r = find_sum("held", "real")
    local held_e = find_sum("held", "exp")
    local arch_r = find_sum("archive", "real")
    local arch_e = find_sum("archive", "exp")
    local held_sum = (held_r and held_r.copies or 0) + (held_e and held_e.copies or 0)
    local arch_sum = (arch_r and arch_r.copies or 0) + (arch_e and arch_e.copies or 0)
    if held_tab then
        push("- 所持页签校验: " .. tostring(held_sum) .. " / " .. tostring(held_tab.count)
            .. "（真礼装 " .. tostring(held_r and held_r.copies or 0)
            .. " + 经验值礼装 " .. tostring(held_e and held_e.copies or 0) .. "）"
            .. (held_sum == held_tab.count and " ✅" or " ⚠️"))
    end
    if archive_tab then
        push("- 保管室页签校验: " .. tostring(arch_sum) .. " / " .. tostring(archive_tab.count)
            .. "（真礼装 " .. tostring(arch_r and arch_r.copies or 0)
            .. " + 经验值礼装 " .. tostring(arch_e and arch_e.copies or 0) .. "）"
            .. (arch_sum == archive_tab.count and " ✅" or " ⚠️"))
    end
    push("")
    push("## 汇总")
    push("")
    push("| 区域 | 类别 | 份数 | 种数 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 | 装备中 | 未装备 | 装备未知 |")
    push("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    for _, x in ipairs(summaries) do
        local loc_label = x.location == "held" and "所持" or "保管室"
        local cat_label = x.category == "real" and "真礼装" or "礼装经验卡"
        local equipped = x.location == "held" and tostring(x.equipped) or "—"
        local unequipped = x.location == "held" and tostring(x.unequipped) or "—"
        local equip_unknown = x.location == "held" and tostring(x.equipUnknown) or "—"
        push("| " .. loc_label .. " | " .. cat_label .. " | " .. tostring(x.copies) .. " | "
            .. tostring(x.kinds) .. " | " .. tostring(x.mlb) .. " | " .. tostring(x.notMlb) .. " | "
            .. tostring(x.mlbUnknown) .. " | " .. tostring(x.locked) .. " | " .. tostring(x.unlocked) .. " | "
            .. tostring(x.lockUnknown) .. " | " .. equipped .. " | " .. unequipped .. " | "
            .. equip_unknown .. " |")
    end
    push("")
    push("> 状态列格式为「是/否/?未知」；「满破」按卡面 4 个满破菱形图标命中判定。")
    push("")

    local real_held = held_r and held_r.kindsList or {}
    if #real_held > 0 then
        push("## 所持真礼装（按星级/份数）")
        push("")
        push("| 图鉴ID | 名称 | 星级 | 份数 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 | 装备中 | 未装备 | 装备未知 |")
        push("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
        for _, k in ipairs(real_held) do
            push("| " .. id_for_row(k, "real") .. " | " .. name_for_row(k, "real") .. " | " .. tostring(k.rarity)
                .. " | " .. tostring(k.copies) .. " | " .. tostring(k.mlb) .. " | " .. tostring(k.notMlb)
                .. " | " .. tostring(k.mlbUnknown) .. " | " .. tostring(k.locked) .. " | "
                .. tostring(k.unlocked) .. " | " .. tostring(k.lockUnknown) .. " | " .. tostring(k.equipped)
                .. " | " .. tostring(k.unequipped) .. " | " .. tostring(k.equipUnknown) .. " |")
        end
        push("")
    end

    local exp_held = held_e and held_e.kindsList or {}
    if #exp_held > 0 then
        push("## 所持礼装经验卡（按星级）")
        push("")
        push("| 星级 | 份数 | 种数/卡面组 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 | 装备中 | 未装备 | 装备未知 |")
        push("|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
        local by_r = {}
        local rarities = {}
        for _, k in ipairs(exp_held) do
            local r = by_r[k.rarity]
            if r == nil then
                r = {
                    copies = 0, kinds = 0, mlb = 0, not_mlb = 0, mu = 0,
                    l = 0, u = 0, lu = 0, e = 0, ue = 0, eu = 0,
                }
                by_r[k.rarity] = r
                rarities[#rarities + 1] = k.rarity
            end
            r.copies = r.copies + k.copies
            r.kinds = r.kinds + 1
            r.mlb = r.mlb + k.mlb
            r.not_mlb = r.not_mlb + k.notMlb
            r.mu = r.mu + k.mlbUnknown
            r.l = r.l + k.locked
            r.u = r.u + k.unlocked
            r.lu = r.lu + k.lockUnknown
            r.e = r.e + k.equipped
            r.ue = r.ue + k.unequipped
            r.eu = r.eu + k.equipUnknown
        end
        table.sort(rarities, function(a, b) return a > b end)
        for _, rarity in ipairs(rarities) do
            local r = by_r[rarity]
            push("| " .. tostring(rarity) .. "★ | " .. tostring(r.copies) .. " | " .. tostring(r.kinds)
                .. " | " .. tostring(r.mlb) .. " | " .. tostring(r.not_mlb) .. " | " .. tostring(r.mu)
                .. " | " .. tostring(r.l) .. " | " .. tostring(r.u) .. " | " .. tostring(r.lu)
                .. " | " .. tostring(r.e) .. " | " .. tostring(r.ue) .. " | " .. tostring(r.eu) .. " |")
        end
        push("")
    end

    local real_arch = arch_r and arch_r.kindsList or {}
    if #real_arch > 0 then
        push("## 保管室真礼装")
        push("")
        push("| 图鉴ID | 名称 | 星级 | 份数 | 满破 | 未满破 | 满破未知 | 锁定 | 未锁定 | 锁定未知 |")
        push("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|")
        for _, k in ipairs(real_arch) do
            push("| " .. id_for_row(k, "real") .. " | " .. name_for_row(k, "real") .. " | " .. tostring(k.rarity)
                .. " | " .. tostring(k.copies) .. " | " .. tostring(k.mlb) .. " | " .. tostring(k.notMlb)
                .. " | " .. tostring(k.mlbUnknown) .. " | " .. tostring(k.locked) .. " | "
                .. tostring(k.unlocked) .. " | " .. tostring(k.lockUnknown) .. " |")
        end
        push("")
    end
    if arch_e and arch_e.copies > 0 then
        push("## 保管室礼装经验卡")
        push("")
        push("- 份数: " .. tostring(arch_e.copies) .. "；锁定/未锁定/未知: " .. tostring(arch_e.locked)
            .. "/" .. tostring(arch_e.unlocked) .. "/" .. tostring(arch_e.lockUnknown)
            .. "；满破/未满破/未知: " .. tostring(arch_e.mlb) .. "/" .. tostring(arch_e.notMlb)
            .. "/" .. tostring(arch_e.mlbUnknown))
        push("")
    end

    push("## 备注")
    push("")
    for _, n in ipairs(notes) do push("- " .. tostring(n)) end
    push("- 保管室礼装不显示「装备中」：在保管室内不可装备，清单按不适用处理。")
    push("- 未收录在 EquipFaces 图鉴的礼装按卡面指纹分组；若详情页 OCR 名称为空，请在游戏中手动核对名称。")
    push("")
    return table.concat(lines, "\n")
end

return { run = run_equip_scan }
