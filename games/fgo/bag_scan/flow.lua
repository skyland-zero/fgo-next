-- bag_scan 主流程（平移 flows/bag_scan/flow.ts）：只读全面盘点，绝不点击取出/贩卖，不消耗道具。
-- 扫描循环/去重/计数在任务内 scan.lua；点击全部走同帧识别证据（Act.tap_detected / host.tap_roi）。

local json = require("shared.json")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local screen = require("shared.screen")
local archive_nav = require("shared.archive_nav")
local collection_nav = require("shared.collection_nav")
local collection_filter = require("shared.collection_filter")
local collection_sort = require("shared.collection_sort")
local list_scale = require("shared.list_scale")
local stock_sidebar = require("shared.stock_sidebar")
local collection_count = require("shared.collection_count")
local servant_stats = require("shared.servant_list_stats")
local scan = require("scan")

local AUDIT_FILE = "collection_audit.json"
local CHECKPOINT_FILE = "collection_checkpoint.json"

local function log(level, msg)
    host.log(level, msg)
end

local function count_keys(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function hit_collection_no(h)
    local v = h.collectionNo
    if v == nil then v = h.collection_no end
    return v
end

local function ordered_ids(counter)
    local seen = {}
    local out = {}
    for _, h in ipairs(counter.all_entries()) do
        local id = h.id
        if id ~= nil and not seen[id] then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    return out
end

local function id_set_from_counter(counter)
    local ids = ordered_ids(counter)
    local map = {}
    for _, id in ipairs(ids) do map[id] = true end
    return ids, map
end

local function wall_now_ms()
    local ms = host.now_ms()
    if type(ms) == "number" then return ms end
    return Svc.now_ms()
end

local function empty_checkpoint()
    return servant_stats.empty_stat_checkpoint()
end

local function load_stats_checkpoint(enabled)
    if not enabled then return empty_checkpoint() end
    local raw, rerr = host.read_data(CHECKPOINT_FILE)
    if raw == false then
        log("warn", "检查点读取失败，忽略: " .. tostring(rerr))
        return empty_checkpoint()
    end
    if type(raw) ~= "string" then raw = nil end
    local ok, r = pcall(servant_stats.load_stat_checkpoint, raw)
    if not ok then
        log("warn", "检查点读取失败，忽略: " .. tostring(r))
        return empty_checkpoint()
    end
    if r.legacy_ignored then
        log("info", "检查点 v1（旧详情格式）已忽略，将重新列表直读")
    elseif r.entries > 0 then
        local done = {}
        for _, m in ipairs(servant_stats.STAT_MODES) do
            if r.cp.modes[m] then done[#done + 1] = m end
        end
        local done_str = table.concat(done, ",")
        log("info", "从检查点恢复 " .. tostring(r.entries) .. " 名从者数值（已完成排序: "
            .. (done_str ~= "" and done_str or "无") .. "）")
    end
    return r.cp
end

local function write_stats_checkpoint(cp)
    local ok, err = pcall(function()
        local encoded = json.encode(cp)
        local wok, werr = host.write_data(CHECKPOINT_FILE, encoded)
        if not wok then error(tostring(werr or "write failed")) end
    end)
    if not ok then
        log("warn", "检查点写入失败: " .. tostring(err))
    end
end

local function stock_field(stock, key)
    if type(stock) ~= "table" or stock == json.null then return nil end
    local v = stock[key]
    if v == nil or v == json.null then return nil end
    return v
end

local function stock_total(stock, key)
    local sub = stock_field(stock, key)
    if type(sub) == "table" and sub ~= json.null and type(sub.total) == "number" then
        return sub.total
    end
    return 0
end

local function output_array(src)
    local out = {}
    for i = 1, #(src or {}) do out[i] = src[i] end
    return json.array(out)
end

local function or_null(v)
    if v == nil then return json.null end
    return v
end

local function display_or_q(v)
    if v == nil then return "?" end
    return tostring(v)
end

local function tap_archive_roi(roi, what)
    -- 同帧证据：保管室标题模板命中 token 仅用于本帧点击页签 ROI。
    local ev, err = host.match("archive/title", archive_nav.TH.title, archive_nav.ROI.title)
    if err then
        log("warn", "盘点：保管室页签点击证据匹配失败: " .. tostring(err))
        return false
    end
    if not ev or not ev.found then
        log("warn", "盘点：保管室标题未命中，拒绝盲点 " .. tostring(what))
        return false
    end
    local ok, terr = host.tap_roi(ev.tok, roi)
    if not ok then
        log("warn", "盘点：保管室页签点击失败(" .. tostring(what) .. "): " .. tostring(terr))
        return false
    end
    return true
end

local function run_bag_scan(cfg)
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
        scanItems = opts_mod.as_bool(o.scan_items, true),
        readServantStats = opts_mod.as_bool(o.read_servant_stats, opts_mod.as_bool(o.include_detail, true)),
        minRarity = opts_mod.clamp(opts_mod.as_int(o.min_rarity, 1), 1, 5),
        maxPages = math.max(1, opts_mod.as_int(o.max_pages, 400)),
        resume = opts_mod.as_bool(o.resume, true),
    }

    local notes = {
        "筛选口径：前置按种类隔离（从者页签筛「从者/芙芙」；礼装页签排除「经验值礼装」）；所持种火/芙芙直读从者强化选择页右侧「所持栏位」三页签 8×5 矩阵",
    }
    local function note(msg) notes[#notes + 1] = msg end

    local stat_cp = load_stats_checkpoint(opts.resume)
    local stat_entries = stat_cp.entries
    local stat_aborted = false
    local stats_consistent = true
    local failed_stats_ids = {}
    local stats_passes_run = 0
    local stats_skipped_passes = {}

    local held_stock = nil
    local held_servants_tab = nil
    local held_equips_tab = nil
    local held_equip_exp_empty = false
    local archive_servants_tab = nil
    local archive_equips_tab = nil
    local archive_fou_total = 0
    local archive_fou_exact = false
    local archive_embers_total = 0
    local archive_materials_total = 0
    local archive_equip_exp_total = 0

    local held_counter = collection_count.instance_counter_new("held_servants")
    local held_equip_counter = collection_count.instance_counter_new("held_equips")
    local held_equip_exp_counter = collection_count.instance_counter_new("held_equip_exp", 142)
    local archive_counter = collection_count.instance_counter_new("archive_servants")
    local archive_equip_counter = collection_count.instance_counter_new("archive_equips", 142)

    local sections = {
        held_stock = false,
        held_servants = false,
        held_equips = false,
        detail = false,
        archive_servants = false,
        archive_equips = false,
        archive_embers = false,
        items = false,
    }

    local function write_cp()
        write_stats_checkpoint({ version = 2, modes = stat_cp.modes, entries = stat_entries })
    end

    -- 单趟排序扫描：切换排序 → 回顶 → 列表逐页身份+角标直读（失败 fail-closed 记入缺失）。
    local function run_stat_pass(mode, counter, label)
        local sw = collection_sort.switch_sort_mode(mode)
        if not sw.ok then
            log("error", "[" .. label .. "] 切换排序 " .. collection_sort.SORT_LABELS[mode]
                .. " 失败: " .. tostring(sw.reason))
            note(label .. " 切换排序 " .. collection_sort.SORT_LABELS[mode] .. " 失败: " .. tostring(sw.reason))
            stat_aborted = true
            return { complete = false, pages = 0, first_page_hits = 0, failed = true }
        end
        if not collection_nav.ensure_list_top() then
            log("error", "[" .. label .. "] 回顶失败")
            note(label .. " 回顶失败")
            stat_aborted = true
            return { complete = false, pages = 0, first_page_hits = 0, failed = true }
        end
        local pass_ok = 0
        local pass_fail = 0
        local r = scan.scan_list_pages({
            kind = "servants",
            labels = mode,
            col_x0 = 83,
            col_pitch = 140,
            counter = counter,
            guard = function()
                return collection_nav.small_icons_visible()
                    and not collection_filter.filter_modal_open()
                    and collection_sort.detect_sort_mode() == mode
            end,
            guard_label = "小图标列表/" .. collection_sort.SORT_LABELS[mode],
            max_pages = opts.maxPages,
            first_page_zero_ok = false,
            region = scan.LIST_REGION,
            label = label,
            on_page_hits = function(hits)
                for _, h in ipairs(hits) do
                    if servant_stats.merge_labeled_hit(stat_entries, h, mode) then
                        pass_ok = pass_ok + 1
                    else
                        pass_fail = pass_fail + 1
                    end
                end
                write_cp()
                return true
            end,
        })
        if r.complete and not r.failed then stat_cp.modes[mode] = true end
        if r.failed then stat_aborted = true end
        write_cp()
        log("debug", "[" .. label .. "] 趟完成: pages=" .. tostring(r.pages) .. " hits="
            .. tostring(r.first_page_hits) .. " complete=" .. tostring(r.complete) .. " failed="
            .. tostring(r.failed) .. " 角标ok=" .. tostring(pass_ok) .. " 角标失败=" .. tostring(pass_fail))
        return r
    end

    local ok_flow, flow_err = pcall(function()
        -- ---------- Phase 1: 从者强化选择页「所持栏位」三页签 ----------
        if opts.scanHeld then
            if stock_sidebar.enter_enhance_servant_select() then
                held_stock = stock_sidebar.read_enhance_stock()
                sections.held_stock = held_stock.ok == true
                if held_stock.ok == true then
                    log("info", "所持栏位读取完成: 持有从者=" .. tostring(stock_field(held_stock, "held_servants_total"))
                        .. " 种火=" .. tostring(stock_total(held_stock, "exp"))
                        .. " ATK芙芙=" .. tostring(stock_total(held_stock, "atk_fou"))
                        .. " HP芙芙=" .. tostring(stock_total(held_stock, "hp_fou")))
                else
                    log("warn", "所持栏位读取不完整: " .. tostring(held_stock.reason))
                    note("所持栏位读取失败/不完整: " .. tostring(held_stock.reason))
                end
                local exited = stock_sidebar.exit_enhance_to_main()
                if not exited then
                    log("warn", "未能从强化选择页退回主界面")
                    note("强化选择页退出失败")
                end
            else
                log("warn", "未能进入从者强化选择页，跳过所持栏位直读")
                note("未能进入从者强化选择页，未读取所持栏位矩阵")
            end

            -- ---------- Phase 2: 灵基一览（前置筛选「种类=从者」+ 三趟排序列表直读数值） ----------
            if scan.refresh_ok() and stock_sidebar.stock_sidebar_visible() then
                log("error", "仍停留在从者强化选择页，拒绝误进灵基一览段")
                note("仍停留在从者强化选择页，跳过灵基一览")
            elseif (not collection_nav.enter_servant_list()) or stock_sidebar.stock_sidebar_visible()
                or archive_nav.archive_title_visible() then
                log("error", "未能进入灵基一览小图标页，所持段跳过")
                note("未能进入灵基一览，所持从者/礼装/数值未扫")
            else
                if scan.refresh_ok() then
                    held_servants_tab = scan.read_tab_count(collection_nav.INV_TAB_COUNT_ROIS.servant)
                    held_equips_tab = scan.read_tab_count(collection_nav.INV_TAB_COUNT_ROIS.equip)
                    log("info", "灵基一览顶部总数: 从者="
                        .. (held_servants_tab and (tostring(held_servants_tab.count) .. "/" .. tostring(held_servants_tab.cap)) or "未读出")
                        .. " 礼装="
                        .. (held_equips_tab and (tostring(held_equips_tab.count) .. "/" .. tostring(held_equips_tab.cap)) or "未读出"))
                end
                local f_res = collection_filter.apply_servant_kind_filter("servant", "盘点·所持从者")
                if not f_res.ok then
                    log("error", "所持从者筛选失败: " .. tostring(f_res.reason))
                    note("所持从者前置筛选失败: " .. tostring(f_res.reason))
                elseif not collection_nav.ensure_list_top() then
                    log("error", "所持从者页回顶失败")
                    note("所持从者页回顶失败")
                else
                    local expected_serv = nil
                    if held_stock ~= nil and type(held_stock.held_servants_total) == "number" then
                        expected_serv = held_stock.held_servants_total
                    end
                    local copies_ok = true
                    if not opts.readServantStats then
                        local r = scan.scan_list_pages({
                            kind = "servants",
                            col_x0 = 83,
                            col_pitch = 140,
                            counter = held_counter,
                            guard = function()
                                return collection_nav.small_icons_visible()
                                    and not collection_filter.filter_modal_open()
                            end,
                            guard_label = "小图标列表",
                            max_pages = opts.maxPages,
                            first_page_zero_ok = false,
                            region = scan.LIST_REGION,
                            label = "[盘点·所持从者]",
                        })
                        copies_ok = expected_serv == nil or held_counter.total == expected_serv
                        if not copies_ok then
                            log("warn", "校验差异：所持从者实扫副本=" .. tostring(held_counter.total)
                                .. " vs 持有从者=" .. tostring(expected_serv)
                                .. "（差 " .. tostring((expected_serv or 0) - held_counter.total) .. "）")
                            note("所持从者副本校验差异：实扫 " .. tostring(held_counter.total)
                                .. " vs 持有从者 " .. tostring(expected_serv)
                                .. "（差异可能含图鉴缺头像模板的新从者，保持 fail-closed 不猜 ID）")
                        end
                        sections.held_servants = r.complete and copies_ok
                        note("read_servant_stats=false，未读从者数值")
                        log("info", "所持从者扫描完成: 页=" .. tostring(r.pages) .. " 种类="
                            .. tostring(count_keys(held_counter.counts_by_id())) .. " 副本="
                            .. tostring(held_counter.total) .. " 完整=" .. tostring(sections.held_servants))
                    else
                        local initial_sort = collection_sort.detect_sort_mode()
                        if not initial_sort then note("未识别到初始排序按钮（切换排序时复核）") end
                        local r_level = run_stat_pass("level", held_counter, "[盘点·所持从者·等级]")
                        stats_passes_run = stats_passes_run + 1
                        copies_ok = expected_serv == nil or held_counter.total == expected_serv
                        if not copies_ok then
                            log("warn", "校验差异：所持从者实扫副本=" .. tostring(held_counter.total)
                                .. " vs 持有从者=" .. tostring(expected_serv)
                                .. "（差 " .. tostring((expected_serv or 0) - held_counter.total) .. "）")
                            note("所持从者副本校验差异：实扫 " .. tostring(held_counter.total)
                                .. " vs 持有从者 " .. tostring(expected_serv)
                                .. "（差异可能含图鉴缺头像模板的新从者，保持 fail-closed 不猜 ID）")
                        end
                        sections.held_servants = r_level.complete and (not r_level.failed) and copies_ok
                        local passes_ok = r_level.complete and (not r_level.failed)
                        local current_ids = ordered_ids(held_counter)
                        local function sync_entry_meta()
                            local counts = held_counter.counts_by_id()
                            local first_hits = held_counter.first_hit_by_id()
                            for _, id in ipairs(ordered_ids(held_counter)) do
                                local c = counts[id]
                                local e = stat_entries[id]
                                local fh = first_hits[id]
                                if e == nil then
                                    e = {
                                        id = id,
                                        collection_no = (fh and hit_collection_no(fh)) or 0,
                                        name = (fh and fh.name) or "",
                                        ["class"] = (fh and fh.className) or "",
                                        rarity = (fh and fh.rarity) or 0,
                                        copies = c,
                                        score = (fh and fh.score) or 0,
                                        template = (fh and fh.template) or "",
                                    }
                                    stat_entries[id] = e
                                else
                                    e.copies = c
                                    if fh ~= nil then
                                        local cno = hit_collection_no(fh)
                                        if cno ~= nil then e.collection_no = cno end
                                        if fh.name ~= nil then e.name = fh.name end
                                        if fh.className ~= nil then e["class"] = fh.className end
                                        if fh.rarity ~= nil then e.rarity = fh.rarity end
                                        if fh.score ~= nil then e.score = fh.score end
                                        if fh.template ~= nil then e.template = fh.template end
                                    end
                                end
                            end
                        end
                        sync_entry_meta()
                        for _, mode in ipairs({ "bond", "np" }) do
                            if not passes_ok then break end
                            local have_all = #current_ids > 0
                            if have_all then
                                for _, id in ipairs(current_ids) do
                                    if not servant_stats.has_mode_value(stat_entries[id], mode) then
                                        have_all = false
                                        break
                                    end
                                end
                            end
                            if opts.resume and stat_cp.modes[mode] and have_all then
                                stats_skipped_passes[#stats_skipped_passes + 1] = mode
                                log("info", "[盘点·所持从者·" .. collection_sort.SORT_LABELS[mode]
                                    .. "] 检查点已覆盖全部当前从者，跳过该排序趟")
                            else
                                local pass_counter = collection_count.instance_counter_new("held_servants_" .. mode)
                                local r_mode = run_stat_pass(mode, pass_counter,
                                    "[盘点·所持从者·" .. collection_sort.SORT_LABELS[mode] .. "]")
                                stats_passes_run = stats_passes_run + 1
                                if (not r_mode.complete) or r_mode.failed then
                                    passes_ok = false
                                    note("所持从者 " .. collection_sort.SORT_LABELS[mode] .. " 排序趟未完成/失败")
                                else
                                    local pass_ids, pass_map = id_set_from_counter(pass_counter)
                                    local same_set = #pass_ids == #current_ids
                                    if same_set then
                                        for _, id in ipairs(current_ids) do
                                            if not pass_map[id] then
                                                same_set = false
                                                break
                                            end
                                        end
                                    end
                                    if (not same_set) or pass_counter.total ~= held_counter.total then
                                        stats_consistent = false
                                        local msg = "所持从者 " .. collection_sort.SORT_LABELS[mode]
                                            .. " 趟与等级趟不一致: 副本 " .. tostring(pass_counter.total)
                                            .. " vs " .. tostring(held_counter.total) .. " 种类 "
                                            .. tostring(#pass_ids) .. " vs " .. tostring(#current_ids)
                                        log("warn", msg)
                                        note(msg)
                                    end
                                    sync_entry_meta()
                                    write_cp()
                                end
                            end
                        end
                        sync_entry_meta()
                        local required_ids = {}
                        for _, id in ipairs(current_ids) do
                            local e = stat_entries[id]
                            if e ~= nil and type(e.rarity) == "number" and e.rarity >= opts.minRarity then
                                required_ids[#required_ids + 1] = id
                            end
                        end
                        failed_stats_ids = {}
                        for _, id in ipairs(required_ids) do
                            if not servant_stats.entry_complete(stat_entries[id]) then
                                failed_stats_ids[#failed_stats_ids + 1] = id
                            end
                        end
                        if initial_sort then
                            local restore = collection_sort.switch_sort_mode(initial_sort)
                            if not restore.ok then
                                log("warn", "恢复初始排序 " .. collection_sort.SORT_LABELS[initial_sort]
                                    .. " 失败: " .. tostring(restore.reason))
                                note("恢复初始排序失败: " .. tostring(restore.reason))
                            end
                        end
                        local all_modes_done = true
                        for _, m in ipairs(servant_stats.STAT_MODES) do
                            if not stat_cp.modes[m] then all_modes_done = false break end
                        end
                        sections.detail = (not stat_aborted) and passes_ok and stats_consistent
                            and r_level.complete and (not r_level.failed) and all_modes_done
                            and #failed_stats_ids == 0
                        if #failed_stats_ids > 0 then
                            note("列表直读数值缺失 " .. tostring(#failed_stats_ids) .. " 名（见 detail_failures）")
                        end
                        local done_modes = {}
                        for _, m in ipairs(servant_stats.STAT_MODES) do
                            if stat_cp.modes[m] then done_modes[#done_modes + 1] = m end
                        end
                        local skipped_str = table.concat(stats_skipped_passes, ",")
                        log("info", "所持从者数值直读完成: 页(等级)=" .. tostring(r_level.pages)
                            .. " 种类=" .. tostring(#current_ids) .. " 副本=" .. tostring(held_counter.total)
                            .. " 完成排序=" .. table.concat(done_modes, ",")
                            .. " 跳过=" .. (skipped_str ~= "" and skipped_str or "无")
                            .. " 趟数=" .. tostring(stats_passes_run)
                            .. " 缺失=" .. tostring(#failed_stats_ids)
                            .. " 一致=" .. tostring(stats_consistent)
                            .. " 完整=" .. tostring(sections.detail))
                        write_cp()
                    end

                    -- ---------- Phase 3: 灵基一览礼装（排除「经验值礼装」） ----------
                    if collection_nav.small_icons_visible() and collection_nav.switch_to_equip_page() then
                        local ef = collection_filter.apply_equip_kind_filter("real", "盘点·所持礼装")
                        if not ef.ok then
                            log("warn", "所持礼装筛选失败: " .. tostring(ef.reason))
                            note("所持礼装筛选失败: " .. tostring(ef.reason))
                        elseif not collection_nav.ensure_list_top() then
                            log("warn", "所持礼装页回顶失败")
                            note("所持礼装页回顶失败")
                        else
                            local er = scan.scan_list_pages({
                                kind = "equips",
                                col_x0 = 83,
                                col_pitch = 140,
                                counter = held_equip_counter,
                                guard = function()
                                    return collection_nav.small_icons_visible()
                                        and not collection_filter.filter_modal_open()
                                end,
                                guard_label = "小图标列表",
                                max_pages = opts.maxPages,
                                first_page_zero_ok = true,
                                region = scan.LIST_REGION,
                                label = "[盘点·所持礼装]",
                            })
                            sections.held_equips = er.complete == true
                            log(er.complete and "info" or "warn",
                                "所持真礼装扫描完成: 页=" .. tostring(er.pages) .. " 种类="
                                .. tostring(count_keys(held_equip_counter.counts_by_id())) .. " 副本="
                                .. tostring(held_equip_counter.total) .. " 完整=" .. tostring(er.complete))
                            if not er.complete then
                                note("所持真礼装扫描不完整（EquipFaces 未覆盖的 3★ 等卡面或识别异常），实扫副本="
                                    .. tostring(held_equip_counter.total))
                            end
                        end
                        -- 快速检查「仅经验值礼装」是否为空（1 帧判空）。
                        local exf = collection_filter.apply_equip_kind_filter("exp", "盘点·所持礼装经验卡")
                        if exf.ok then
                            Svc.sleep(250)
                            scan.refresh_ok()
                            if scan.match_required("archive/empty_text", 0.15, scan.ARCHIVE_EMPTY_ROI) ~= nil then
                                held_equip_exp_empty = true
                            else
                                local exr = scan.scan_list_pages({
                                    kind = "equips",
                                    pseudo = scan.EQUIP_EXP_SPECS,
                                    col_x0 = 83,
                                    col_pitch = 140,
                                    counter = held_equip_exp_counter,
                                    guard = function()
                                        return collection_nav.small_icons_visible()
                                            and not collection_filter.filter_modal_open()
                                    end,
                                    guard_label = "小图标列表",
                                    max_pages = 12,
                                    first_page_zero_ok = true,
                                    region = scan.LIST_REGION,
                                    label = "[盘点·所持礼装经验卡]",
                                })
                                log("info", "所持礼装经验卡扫描: 页=" .. tostring(exr.pages)
                                    .. " 命中=" .. tostring(held_equip_exp_counter.total))
                                if held_equip_exp_counter.total == 0 and not held_equip_exp_empty then
                                    note("所持经验值礼装未命中任何模板（equip_exp 模板采自保管室卡面，未适配所持页卡面），经验卡数量未计入")
                                end
                            end
                        elseif not held_equip_exp_empty then
                            note("所持经验值礼装筛选未成功，经验卡数量未计入")
                        end
                    else
                        log("warn", "未能切到礼装页，所持礼装段跳过")
                        note("礼装页切换失败，所持礼装未扫")
                    end
                end
            end
        end

        -- ---------- Phase 4: 灵基保管室（前置筛选 + 互补减法） ----------
        if opts.scanArchive then
            local nav = archive_nav.open_archive({ direction = "toHeld", label = "盘点·保管室" })
            if not nav.ok then
                log("warn", "保管室导航失败: " .. tostring(nav.reason))
                note("保管室未进入：" .. tostring(nav.reason))
            else
                local function guard()
                    return archive_nav.archive_title_visible() and not collection_filter.filter_modal_open()
                end
                if not scan.tab_selected_orange({ x = 14, y = 98, w = 168, h = 61 }) then
                    tap_archive_roi({ x = 81, y = 118, w = 46, h = 21 }, "保管室从者页签")
                    Svc.sleep(900)
                    scan.refresh_ok()
                end
                archive_servants_tab = scan.read_tab_count(scan.ARCHIVE_TAB_COUNT_ROIS.servant)
                archive_equips_tab = scan.read_tab_count(scan.ARCHIVE_TAB_COUNT_ROIS.equip)
                log("info", "保管室顶部总数: 从者页="
                    .. (archive_servants_tab and (tostring(archive_servants_tab.count) .. "/" .. tostring(archive_servants_tab.cap)) or "未读出")
                    .. " 礼装页="
                    .. (archive_equips_tab and (tostring(archive_equips_tab.count) .. "/" .. tostring(archive_equips_tab.cap)) or "未读出"))
                if (not list_scale.ensure_finest_list()) and (not collection_nav.small_icons_visible()) then
                    log("warn", "保管室未能确认最密布局")
                    note("保管室最密布局未确认")
                end

                -- 4a. 保管室真从者（通常极少，仅 1 屏）
                local sf = collection_filter.apply_servant_kind_filter("servant", "盘点·保管室从者")
                if not sf.ok then
                    note("保管室从者筛选失败：" .. tostring(sf.reason))
                else
                    Svc.sleep(250)
                    scan.refresh_ok()
                    if scan.match_required("archive/empty_text", 0.15, scan.ARCHIVE_EMPTY_ROI) ~= nil then
                        sections.archive_servants = true
                    else
                        scan.ensure_top_by_swipes(scan.ARCHIVE_LIST_REGION, guard)
                        local sr = scan.scan_list_pages({
                            kind = "servants",
                            layout = "archive7",
                            swipe_x = 550,
                            col_x0 = 80,
                            col_pitch = 132,
                            counter = archive_counter,
                            guard = guard,
                            guard_label = "保管室标题",
                            max_pages = opts.maxPages,
                            first_page_zero_ok = true,
                            region = scan.ARCHIVE_LIST_REGION,
                            label = "[盘点·保管室从者]",
                        })
                        sections.archive_servants = sr.complete == true
                    end
                end
                log("info", "保管室真从者扫描完成: 种类="
                    .. tostring(count_keys(archive_counter.counts_by_id())) .. " 副本="
                    .. tostring(archive_counter.total))

                -- 4b. 保管室芙芙（前置筛选「种类=芙芙」，槽位占用计数，不调人脸库）
                local ff = collection_filter.apply_servant_kind_filter("fou", "盘点·保管室芙芙")
                local fou_ok = false
                if not ff.ok then
                    note("保管室芙芙筛选失败：" .. tostring(ff.reason))
                else
                    Svc.sleep(250)
                    scan.refresh_ok()
                    scan.ensure_top_by_swipes(scan.ARCHIVE_LIST_REGION, guard)
                    local fr = scan.scan_archive_fou_count(40, guard)
                    archive_fou_total = fr.total
                    archive_fou_exact = fr.exact
                    fou_ok = fr.complete
                    log("info", "保管室芙芙计数完成: total=" .. tostring(archive_fou_total)
                        .. " exact=" .. tostring(archive_fou_exact) .. " pages=" .. tostring(fr.pages))
                end

                -- 4c. 保管室种火（互补减法：总数 - 真从者 - 芙芙，零扫 600+ 张种火）
                if archive_servants_tab ~= nil and sections.archive_servants then
                    archive_materials_total = math.max(0, archive_servants_tab.count - archive_counter.total)
                    if fou_ok then
                        archive_embers_total = math.max(0, archive_materials_total - archive_fou_total)
                        sections.archive_embers = true
                        if not archive_fou_exact then
                            note("保管室芙芙超过单屏，种火=顶部总数(" .. tostring(archive_servants_tab.count)
                                .. ")-真从者(" .. tostring(archive_counter.total) .. ")-芙芙估计("
                                .. tostring(archive_fou_total) .. ")=" .. tostring(archive_embers_total)
                                .. "；种火+芙芙合计(" .. tostring(archive_materials_total) .. ")精确")
                        end
                    else
                        note("保管室芙芙未完成，仅确认种火+芙芙合计=" .. tostring(archive_materials_total))
                    end
                end

                -- 4d. 保管室礼装（切页签 → 排除「经验值礼装」扫描真礼装）
                tap_archive_roi({ x = 269, y = 118, w = 46, h = 21 }, "保管室礼装页签")
                Svc.sleep(1000)
                scan.refresh_ok()
                if not scan.tab_selected_orange({ x = 202, y = 98, w = 168, h = 61 }) then
                    log("warn", "保管室礼装页签未确认选中")
                    note("保管室礼装页签未能切换")
                else
                    if not list_scale.ensure_finest_list() then log("warn", "保管室礼装页未能确认最密布局") end
                    local ef = collection_filter.apply_equip_kind_filter("real", "盘点·保管室礼装")
                    if not ef.ok then
                        note("保管室礼装筛选失败：" .. tostring(ef.reason))
                    else
                        Svc.sleep(250)
                        scan.refresh_ok()
                        if scan.match_required("archive/empty_text", 0.15, scan.ARCHIVE_EMPTY_ROI) ~= nil then
                            sections.archive_equips = true
                        else
                            scan.ensure_top_by_swipes(scan.ARCHIVE_LIST_REGION, guard)
                            local er = scan.scan_list_pages({
                                kind = "equips",
                                layout = "archive7",
                                swipe_x = 550,
                                col_x0 = 80,
                                col_pitch = 132,
                                counter = archive_equip_counter,
                                guard = guard,
                                guard_label = "保管室标题",
                                max_pages = opts.maxPages,
                                first_page_zero_ok = true,
                                region = scan.ARCHIVE_LIST_REGION,
                                label = "[盘点·保管室礼装]",
                            })
                            sections.archive_equips = er.complete == true
                            if not er.complete then
                                note("保管室真礼装扫描不完整（EquipFaces 未覆盖卡面或识别异常），实扫副本="
                                    .. tostring(archive_equip_counter.total) .. "，经验卡未推算")
                            end
                        end
                        if archive_equips_tab ~= nil and sections.archive_equips then
                            archive_equip_exp_total = math.max(0, archive_equips_tab.count - archive_equip_counter.total)
                        end
                        log("info", "保管室真礼装扫描完成: 种类="
                            .. tostring(count_keys(archive_equip_counter.counts_by_id())) .. " 副本="
                            .. tostring(archive_equip_counter.total) .. " 推算经验卡="
                            .. tostring(archive_equip_exp_total))
                    end
                end
            end
        end

        if opts.scanItems then
            sections.items = false
            note("道具一览（背包素材页）入口与网格尚未实机标定，本轮未扫，items_complete=false")
            log("warn", "道具一览未标定，跳过道具段")
        end
    end)
    if not ok_flow then
        log("error", "盘点流程异常（已写部分审计）: " .. tostring(flow_err))
        note("流程异常: " .. tostring(flow_err))
    end

    -- ---------- 汇总输出 ----------
    local held_embers_total = stock_total(held_stock, "exp")
    local held_atk_fou_total = stock_total(held_stock, "atk_fou")
    local held_hp_fou_total = stock_total(held_stock, "hp_fou")
    local held_fou_total = held_atk_fou_total + held_hp_fou_total
    local held_servants_expected = nil
    if held_stock ~= nil and type(held_stock.held_servants_total) == "number" then
        held_servants_expected = held_stock.held_servants_total
    end
    local held_sum = nil
    if held_servants_expected ~= nil then
        held_sum = held_servants_expected + held_embers_total + held_fou_total
    end
    local held_tab_ok = held_sum ~= nil and held_servants_tab ~= nil
        and held_sum == held_servants_tab.count
    local held_copies_ok = held_servants_expected ~= nil
        and held_counter.total == held_servants_expected

    if held_sum ~= nil and held_servants_tab ~= nil and not held_tab_ok then
        note("所持总数校验未过: 持有从者(" .. tostring(held_servants_expected) .. ")+种火("
            .. tostring(held_embers_total) .. ")+ATK芙芙(" .. tostring(held_atk_fou_total)
            .. ")+HP芙芙(" .. tostring(held_hp_fou_total) .. ")=" .. tostring(held_sum)
            .. " vs 灵基一览=" .. tostring(held_servants_tab.count))
    end

    local function first_hits_sorted(counter)
        local first = counter.first_hit_by_id()
        local arr = {}
        for _, h in pairs(first) do arr[#arr + 1] = h end
        table.sort(arr, function(a, b)
            local ca = hit_collection_no(a) or 0
            local cb = hit_collection_no(b) or 0
            if ca ~= cb then return ca < cb end
            return tostring(a.id) < tostring(b.id)
        end)
        return arr, counter.counts_by_id()
    end

    local function build_servants(counter, with_stats)
        local arr, counts = first_hits_sorted(counter)
        local out = {}
        for i = 1, #arr do
            local h = arr[i]
            local e = with_stats and stat_entries[h.id] or nil
            local ok_entry = with_stats and servant_stats.entry_complete(e) or false
            local np_level = json.null
            if e ~= nil and type(e.np_level) == "number" then np_level = e.np_level end
            out[i] = {
                id = h.id,
                collection_no = hit_collection_no(h) or 0,
                name = h.name or "",
                ["class"] = h.className or "",
                rarity = h.rarity or 0,
                copies = counts[h.id] or 0,
                level = (e and type(e.level) == "number") and e.level or 0,
                level_cap = (e and type(e.level_cap) == "number") and e.level_cap or 0,
                np_level = np_level,
                bond_level = (e and type(e.bond_level) == "number") and e.bond_level or 0,
                detail_read = ok_entry,
                matched_template = h.template or "",
                match_score = h.score or 0,
            }
        end
        return json.array(out)
    end

    local function build_equips(counter)
        local arr, counts = first_hits_sorted(counter)
        local out = {}
        for i = 1, #arr do
            local h = arr[i]
            out[i] = {
                id = h.id,
                collection_no = hit_collection_no(h) or 0,
                name = h.name or "",
                rarity = h.rarity or 0,
                copies = counts[h.id] or 0,
                matched_template = h.template or "",
                match_score = h.score or 0,
            }
        end
        return json.array(out)
    end

    local held_stock_out = json.null
    if held_stock ~= nil then
        held_stock_out = {}
        if held_stock.held_servants_total ~= nil then
            held_stock_out.held_servants_expected = held_stock.held_servants_total
        end
        if held_stock.held_servants_cap ~= nil then
            held_stock_out.held_servants_cap = held_stock.held_servants_cap
        end
        if held_stock.exp ~= nil then held_stock_out.exp = held_stock.exp end
        if held_stock.atk_fou ~= nil then held_stock_out.atk_fou = held_stock.atk_fou end
        if held_stock.hp_fou ~= nil then held_stock_out.hp_fou = held_stock.hp_fou end
    end

    local held_servants_tab_count = held_servants_tab and held_servants_tab.count or nil
    local held_equips_tab_count = held_equips_tab and held_equips_tab.count or nil
    local archive_servants_tab_count = archive_servants_tab and archive_servants_tab.count or nil
    local archive_equips_tab_count = archive_equips_tab and archive_equips_tab.count or nil

    local audit = {
        schema_version = 1,
        kind = "bag_scan",
        generated_at_epoch = math.floor(wall_now_ms() / 1000),
        filter_policy = "category_prefiltered_with_sidebar",
        scan_complete = sections,
        held_stock = held_stock_out,
        checksums = {
            held_servants_tab = or_null(held_servants_tab_count),
            held_servants_expected = or_null(held_servants_expected),
            held_sum = or_null(held_sum),
            held_tab_ok = held_tab_ok,
            held_servants_copies_ok = held_copies_ok,
            held_equips_tab = or_null(held_equips_tab_count),
            held_equip_exp_empty = held_equip_exp_empty,
            held_equip_exp_scanned = held_equip_exp_counter.total,
            archive_servants_tab = or_null(archive_servants_tab_count),
            archive_equips_tab = or_null(archive_equips_tab_count),
            archive_materials_total = archive_materials_total,
            archive_fou_exact = archive_fou_exact,
            archive_equip_exp_total = archive_equip_exp_total,
        },
        held_servants = build_servants(held_counter, opts.readServantStats),
        held_equips = build_equips(held_equip_counter),
        archive_servants = build_servants(archive_counter, false),
        archive_equips = build_equips(archive_equip_counter),
        archive_embers_total = archive_embers_total,
        archive_fou_total = archive_fou_total,
        held_embers_total = held_embers_total,
        held_fou_total = held_fou_total,
        items = json.array({}),
        detail_failures = output_array(failed_stats_ids),
        notes = output_array(notes),
        totals = {
            held_servants_tab = or_null(held_servants_tab_count),
            held_servants_expected = or_null(held_servants_expected),
            held_servant_copies = held_counter.total,
            held_servant_kinds = count_keys(held_counter.counts_by_id()),
            held_equips_tab = or_null(held_equips_tab_count),
            held_equip_copies = held_equip_counter.total,
            held_equip_kinds = count_keys(held_equip_counter.counts_by_id()),
            held_equip_exp_scanned = held_equip_exp_counter.total,
            archive_servants_tab = or_null(archive_servants_tab_count),
            archive_servant_copies = archive_counter.total,
            archive_equips_tab = or_null(archive_equips_tab_count),
            archive_equip_copies = archive_equip_counter.total,
            archive_equip_exp_total = archive_equip_exp_total,
            held_embers = held_embers_total,
            held_atk_fou = held_atk_fou_total,
            held_hp_fou = held_hp_fou_total,
            held_fou = held_fou_total,
            archive_materials_total = archive_materials_total,
            archive_embers = archive_embers_total,
            archive_fou = archive_fou_total,
        },
    }

    local wrote = false
    local ok_write, werr = pcall(function()
        local encoded = json.encode(audit)
        local wok, e = host.write_data(AUDIT_FILE, encoded)
        if not wok then error(tostring(e or "write failed")) end
    end)
    if ok_write then
        wrote = true
    else
        log("error", "审计文件写入失败: " .. tostring(werr))
    end
    if opts.readServantStats and sections.detail and sections.held_servants then
        pcall(function()
            write_stats_checkpoint(empty_checkpoint())
        end)
    end

    log("info", "盘点结束: 所持[tab=" .. display_or_q(held_servants_tab_count)
        .. " expected=" .. display_or_q(held_servants_expected)
        .. " 实扫=" .. tostring(held_counter.total) .. "/"
        .. tostring(count_keys(held_counter.counts_by_id())) .. "种 种火=" .. tostring(held_embers_total)
        .. " 芙芙=" .. tostring(held_atk_fou_total) .. "+" .. tostring(held_hp_fou_total)
        .. " 校验=" .. tostring(held_tab_ok) .. "] "
        .. "所持礼装[tab=" .. display_or_q(held_equips_tab_count)
        .. " 实扫=" .. tostring(held_equip_counter.total) .. "] "
        .. "保管室[tab=" .. display_or_q(archive_servants_tab_count)
        .. " 从者=" .. tostring(archive_counter.total)
        .. " 芙芙=" .. tostring(archive_fou_total)
        .. " 种火=" .. tostring(archive_embers_total)
        .. " 礼装tab=" .. display_or_q(archive_equips_tab_count)
        .. " 真礼装=" .. tostring(archive_equip_counter.total)
        .. " 推算经验卡=" .. tostring(archive_equip_exp_total)
        .. "] wrote=" .. tostring(wrote))

    pcall(function()
        collection_nav.close_servant_list()
        for _ = 1, 3 do
            if not scan.refresh_ok() then break end
            local close_hit = scan.match_required("stock/select_close", 0.01, { x = 0, y = 0, w = 220, h = 90 })
            if not close_hit then break end
            local rc = Act.tap_detected(close_hit.tok)
            if rc ~= 0 then error("tap_detected 失败 rc=" .. tostring(rc)) end
            Svc.sleep(800)
        end
        screen.return_to_main({ max_steps = 6, step_sleep_ms = 900, refresh = scan.refresh_ok })
    end)

    if not wrote then
        log("error", "审计文件写入失败")
        return false, "audit_write_failed"
    end
    local any_data = (held_stock ~= nil and held_stock.ok == true)
        or (held_counter.total + held_equip_counter.total + archive_counter.total + archive_equip_counter.total > 0)
    if (not any_data) and (opts.scanHeld or opts.scanArchive) then
        log("error", "盘点无有效结果（见日志）")
        return false, "no_valid_result"
    end
    return true, "done"
end

return { run = run_bag_scan }
