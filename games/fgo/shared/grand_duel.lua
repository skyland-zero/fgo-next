-- FGO 通用冠位戴冠战（Lua 版，平移 flows/_shared/grand_duel.ts）。
-- 进本流程参考 MaaFgo 冠位戴冠战（AGPL-3.0）与 fgo-davinci-workshop 攻略（MIT）：
--   主界面左下读罐数 X/9 → 右侧滚动找冠位入口 → 切换目标职阶 → 检出「未开放」即安全跳过 →
--   点「挑战」→ 精确匹配首选(100★★★ / Ⅶ)或次选(100★★ / Ⅵ)钻研战蓝卡（严禁盲点底部冠位认定战红卡！）→
--   检出概念礼装超上限即停机 → 核验风暴罐消耗(0/1)与策略准入 → 交 shared.quest_prep → 结算。
--
-- 安全红线：
--   - 消耗 0 vs 1 一律走静态模板 + 弹窗 OCR 核验；读不清返回 "unknown"，保守视为消耗 1（绝不误判为免罐期）。
--   - 绝不盲点列表最底部（实机底部是 5 AP 红色「冠位认定战」，不是钻研战）。
--   - 默认 apples=0（不吃苹果、绝不碰圣晶石）；默认 stop_on_defeat=true（单次失败即熔断）。
--   - 点击全部来自同帧识别证据 token（Act.tap_detected / host.tap_roi），缺证据 fail-closed。

local host = require("shared.host")
local screen = require("shared.screen")
local popup = require("shared.popup")
local settle = require("shared.settle")
local scrollbar = require("shared.scrollbar")
local list_nav = require("shared.list_nav")
local storm_pod = require("shared.storm_pod")
local quest_prep = require("shared.quest_prep")

local M = {}

M.GRAND_CLASSES = {
    "saber",
    "archer",
    "lancer",
    "rider",
    "caster",
    "assassin",
    "berserker",
    "ex1",
    "ex2",
}

--- 刷取档位：primary=首选(100★★★/Ⅶ)，secondary=次选(100★★/Ⅵ)；保留旧别名 100*** / 100**。
M.GRAND_DIFFICULTIES = { "primary", "secondary", "100***", "100**", "last" }

M.GRAND_VARIANTS = { "auto", "water", "wind", "fire", "earth" }

--- 战斗节奏开关：speed=全程速刷，balanced=T1爆发T2+稳健（默认），safe=全程稳过保命。
M.GRAND_TEMPOS = { "balanced", "speed", "safe" }

M.GRAND_POD_POLICIES = { "any", "zero_only", "min_pods" }

--- 首选/次选档位收益与说明（UI 选项文案与运行日志共用单一事实源）。
M.GRAND_DIFFICULTY_PROFILES = {
    primary = {
        tier = "primary",
        label = "首选 · 100★★★（Ⅶ）",
        level_tag = "100★★★",
        roman_tag = "Ⅶ",
        ap = 40,
        estimated_bond_base = "~4,748（8加成上限更高）",
        estimated_qp_range = "~340~430 万",
        drops_summary = "星冠结晶最多（约 44 个/局量级）、金银铜素材与遗灵箱掉率最高",
        when_to_pick = "默认首选；只要编队或高配冠位助战能稳定 1~3T 通关就刷这一档",
    },
    secondary = {
        tier = "secondary",
        label = "次选 · 100★★（Ⅵ）",
        level_tag = "100★★",
        roman_tag = "Ⅵ",
        ap = 40,
        estimated_bond_base = "略低于 100★★★（仍享冠位 3 礼装位）",
        estimated_qp_range = "略低于 100★★★",
        drops_summary = "同样掉落星冠结晶与素材，但敌方血量与机制压力显著更低",
        when_to_pick = "100★★★ 翻车率偏高，或想用更宽松配置稳定 1~2T 提速时选择",
    },
}

function M.normalize_grand_difficulty(diff)
    if diff == "secondary" or diff == "100**" then return "secondary" end
    return "primary"
end

-- 2026-12-19 MuMu 国服实机采模与 MIT 参考 fixture（见 games/fgo/templates/README.md）。
M.GRAND_TMPL = {
    --- 主界面右侧「冠位戴冠战」入口卡片。
    entry = "grand/entry",
    --- 冠位戴冠战主页标题。
    page_title = "grand/page_title",
    --- 冠位职阶页上下切换箭头。
    class_up = "grand/class_up",
    class_down = "grand/class_down",
    --- 9 职阶标识模板：grand/class_<class>（已全齐）。
    class_icon = function(cls) return "grand/class_" .. tostring(cls) end,
    --- 「挑战」按钮（红）与「未开放」按钮（暗灰）。
    challenge_btn = "grand/challenge_btn",
    locked_btn = "grand/locked_btn",
    --- 「无消耗」免风暴罐标识（出现在挑战按钮与职阶卡片下方）。
    pod_zero_banner = "grand/pod_zero_banner",
    --- 钻研战卡片右上难度标：100★★★（首选） / 100★★（次选）。
    diff_100_3 = "grand/diff_100_3",
    diff_100_2 = "grand/diff_100_2",
    --- 钻研战卡片上「风暴罐 0」图标数字。
    pod_cost_zero = "grand/pod_cost_zero",
    --- 确认出击弹窗内左侧「取消」与右侧「任务开始」按钮。
    popup_cancel = "grand/popup_cancel",
    popup_enter = "grand/popup_enter",
    --- 「概念礼装数已超上限。」弹窗标题。
    ce_full_title = "grand/ce_full_title",
    --- 风暴罐持有量 HUD 图标（主界面与钻研战列表左下角均显示 X/9）。
    pod_hud_icon = "grand/pod_hud_icon",
    --- 冠位戴冠战左上「返回」按钮（与通用后退按钮不同，实机得分差异 0.105）。
    back_btn = "grand/back_btn",
    --- 体力不足弹窗（「行动力恢复」：复用 tree/ 模板，实测正样本 <=0.00002 / 负样本 0.975）。
    ap_sapling_btn = "tree/sapling_btn",
    ap_panel_close = "tree/panel_close",
    --- 通用取消/关闭按钮。
    popup_cancel_text = "popup/cancel_text2",
    close_btn = "enhance/close_btn",
}

-- 2026-12-19 MuMu 国服实机校准 ROI（1280x720 坐标）。
M.GRAND_ROI = {
    main_right_list = { x = 700, y = 80, w = 560, h = 580 },
    back_btn = { x = 0, y = 0, w = 200, h = 90 },
    page_title = { x = 940, y = 0, w = 340, h = 80 },
    class_icon = { x = 30, y = 290, w = 150, h = 140 },
    class_arrows = { x = 140, y = 180, w = 160, h = 360 },
    challenge_btn = { x = 900, y = 520, w = 230, h = 100 },
    pod_zero_banner = { x = 890, y = 580, w = 240, h = 55 },
    diff_col = { x = 1110, y = 80, w = 100, h = 590 },
    quest_list = { x = 700, y = 90, w = 560, h = 560 },
    popup = { x = 260, y = 100, w = 760, h = 540 },
    popup_title = { x = 400, y = 120, w = 480, h = 100 },
    popup_enter = { x = 680, y = 510, w = 320, h = 120 },
    popup_cancel = { x = 280, y = 500, w = 340, h = 140 },
    ce_close = { x = 450, y = 480, w = 380, h = 200 },
    ap_sapling_btn = { x = 780, y = 570, w = 210, h = 100 },
    ap_panel_close = { x = 520, y = 580, w = 240, h = 80 },
    --- 风暴罐持有量 HUD 图标（实机中心约 336,673，紧邻右侧 X/9）。
    pod_hud = { x = 300, y = 640, w = 100, h = 65 },
    support_header = { x = 900, y = 0, w = 380, h = 95 },
    swipe_main_down_from = { x = 930, y = 500 },
    swipe_main_down_to = { x = 930, y = 140 },
    swipe_quest_down_from = { x = 960, y = 520 },
    swipe_quest_down_to = { x = 960, y = 200 },
    swipe_quest_up_from = { x = 960, y = 200 },
    swipe_quest_up_to = { x = 960, y = 520 },
}

M.GRAND_TH = {
    entry = 0.03,
    back = 0.03,
    ui = 0.06,
    diff = 0.08,
    class_icon = 0.03,
    arrow = 0.03,
    pod_cost = 0.05,
}

local VARIANT_CN = {
    water = "水",
    wind = "风",
    fire = "火",
    earth = "土",
}

-- ---------------------------------------------------------------- helpers

local function cancelled()
    return Svc.cancelled() ~= 0
end

local function refresh()
    local ok, err = host.refresh()
    if not ok then
        host.log("warn", "grand_duel: 刷新帧失败: " .. tostring(err))
        return false
    end
    return true
end

--- 模板匹配封装：模板缺失/未授权等错误一律 fail-closed 返回 nil。
local function match(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        host.log("warn", "grand_duel: match " .. tostring(name) .. " 失败（模板不可用/异常，fail-closed）: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function tap_hit(hit, what)
    if not hit or hit.tok == nil then
        host.log("warn", "grand_duel: 缺少识别证据 token，拒绝点击" .. (what and (" (" .. tostring(what) .. ")") or ""))
        return false
    end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then
        host.log("warn", "grand_duel: tap_detected 失败 rc=" .. tostring(rc)
            .. (what and (" (" .. tostring(what) .. ")") or ""))
        return false
    end
    return true
end

local function contains(text, needle)
    return string.find(tostring(text or ""), needle, 1, true) ~= nil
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

local function is_at_support()
    return match("support/header_select", 0.05, M.GRAND_ROI.support_header) ~= nil
end

local function read_pod_count()
    local icon = match(M.GRAND_TMPL.pod_hud_icon, M.GRAND_TH.pod_cost, M.GRAND_ROI.pod_hud)
    if not icon then return nil end
    local roi = {
        x = math.min(1260, math.max(0, icon.x + math.floor(icon.w / 2) - 1)),
        y = math.max(0, icon.y - math.floor(icon.h / 2)),
        w = 48,
        h = 28,
    }
    if roi.x + roi.w > 1280 then roi.w = 1280 - roi.x end
    if roi.w <= 10 then return nil end
    local txt, oerr = host.ocr_text(roi)
    if txt == nil then
        host.log("warn", "grand_duel: 风暴罐数 OCR 失败: " .. tostring(oerr))
        return nil
    end
    return storm_pod.parse_pod_count(txt)
end

local function parse_popup_pod_cost()
    local lines, oerr = host.ocr_lines(M.GRAND_ROI.popup)
    if not lines then
        host.log("warn", "grand_duel: 弹窗风暴罐消耗 OCR 失败（fail-closed 按 unknown）: " .. tostring(oerr))
        return "unknown"
    end
    for _, ln in ipairs(lines) do
        local s = (tostring(ln.text or ""):gsub("%s+", ""))
        s = fullwidth_to_ascii(s)
        local _, e = string.find(s, "风暴罐消耗", 1, true)
        if e then
            local rest = string.sub(s, e + 1)
            if string.sub(rest, 1, 1) == ":" then
                rest = string.sub(rest, 2)
            elseif string.sub(rest, 1, 3) == "：" then
                rest = string.sub(rest, 4)
            end
            local d = string.match(rest, "^(%d)")
            if d == "0" then return "zero" end
            if d == "1" then return "one" end
        end
    end
    return "unknown"
end

local function is_ce_storage_full()
    return match(M.GRAND_TMPL.ce_full_title, M.GRAND_TH.ui, M.GRAND_ROI.popup_title) ~= nil
end

local function close_ce_full_popup()
    local close = match(M.GRAND_TMPL.close_btn, M.GRAND_TH.ui, M.GRAND_ROI.ce_close)
    if close then
        tap_hit(close, "关闭礼装满弹窗")
        Svc.sleep(600)
    end
end

local function is_ap_recovery_open()
    return match(M.GRAND_TMPL.ap_sapling_btn, M.GRAND_TH.ui, M.GRAND_ROI.ap_sapling_btn) ~= nil
        and match(M.GRAND_TMPL.ap_panel_close, M.GRAND_TH.ui, M.GRAND_ROI.ap_panel_close) ~= nil
end

local function close_ap_recovery_popup()
    local close = match(M.GRAND_TMPL.ap_panel_close, M.GRAND_TH.ui, M.GRAND_ROI.ap_panel_close)
    if close then
        tap_hit(close, "关闭行动力恢复弹窗")
        Svc.sleep(600)
    end
end

local function close_quest_popup()
    local cancel = match(M.GRAND_TMPL.popup_cancel, M.GRAND_TH.ui, M.GRAND_ROI.popup_cancel)
        or match(M.GRAND_TMPL.popup_cancel_text, 0.12, M.GRAND_ROI.popup_cancel)
        or match(M.GRAND_TMPL.close_btn, M.GRAND_TH.ui, M.GRAND_ROI.ce_close)
    if cancel then
        tap_hit(cancel, "关闭副本弹窗")
        Svc.sleep(500)
    end
end

--- 实机：AP 不足时点卡片会弹出「当前AP不足，无法开始该关卡」确认框（取消 / 回复AP），
--  不是正常的「取消 / 任务开始」弹窗，也不带树苗兑换面板模板；须识别后点取消，避免留弹窗或误点回复AP。
local function is_ap_insufficient_confirm()
    if match(M.GRAND_TMPL.popup_enter, M.GRAND_TH.ui, M.GRAND_ROI.popup_enter) ~= nil then return false end
    local cancel = match(M.GRAND_TMPL.popup_cancel, M.GRAND_TH.ui, M.GRAND_ROI.popup_cancel)
        or match(M.GRAND_TMPL.popup_cancel_text, 0.12, M.GRAND_ROI.popup_cancel)
    if not cancel then return false end
    -- ocr(大 ROI) 可能只返回单段；AP 不足文案跨行，必须用 ocr_lines 汇总。
    local lines, oerr = host.ocr_lines(M.GRAND_ROI.popup)
    if not lines then
        host.log("warn", "grand_duel: AP 不足弹窗 OCR 失败（fail-closed）: " .. tostring(oerr))
        return false
    end
    local parts = {}
    for _, ln in ipairs(lines) do parts[#parts + 1] = tostring(ln.text or "") end
    local text = (table.concat(parts, ""):gsub("%s+", ""))
    return contains(text, "AP不足")
        or contains(text, "无法开始")
        or contains(text, "行动力不足")
        or contains(text, "回复AP")
end

--- 从冠位页面（含体力不足/礼装满/出击确认弹窗）安全退回主界面。
function M.return_from_grand_to_main(max_steps)
    max_steps = max_steps or 5
    for _ = 1, max_steps do
        if cancelled() then break end
        refresh()
        if is_ap_recovery_open() then
            close_ap_recovery_popup()
        elseif is_ap_insufficient_confirm() then
            close_quest_popup()
        elseif is_ce_storage_full() then
            close_ce_full_popup()
        elseif match(M.GRAND_TMPL.popup_enter, M.GRAND_TH.ui, M.GRAND_ROI.popup_enter) ~= nil then
            close_quest_popup()
        else
            local on_grand = match(M.GRAND_TMPL.page_title, M.GRAND_TH.ui, M.GRAND_ROI.page_title) ~= nil
            if not on_grand and screen.is_main_interface() then return true end
            local back = match(M.GRAND_TMPL.back_btn, M.GRAND_TH.back, M.GRAND_ROI.back_btn)
            if back then
                tap_hit(back, "冠位返回")
                Svc.sleep(1100)
            else
                return screen.return_to_main({ max_steps = 2 })
            end
        end
    end
    refresh()
    return match(M.GRAND_TMPL.page_title, M.GRAND_TH.ui, M.GRAND_ROI.page_title) == nil
        and screen.is_main_interface()
end

local function is_grand_selector_ready()
    if match(M.GRAND_TMPL.page_title, M.GRAND_TH.ui, M.GRAND_ROI.page_title) == nil then return false end
    return match(M.GRAND_TMPL.challenge_btn, M.GRAND_TH.ui, M.GRAND_ROI.challenge_btn) ~= nil
        or match(M.GRAND_TMPL.locked_btn, M.GRAND_TH.ui, M.GRAND_ROI.challenge_btn) ~= nil
        or match(M.GRAND_TMPL.class_up, M.GRAND_TH.arrow, M.GRAND_ROI.class_arrows) ~= nil
        or match(M.GRAND_TMPL.class_down, M.GRAND_TH.arrow, M.GRAND_ROI.class_arrows) ~= nil
end

local function is_quest_list_ready()
    if match(M.GRAND_TMPL.page_title, M.GRAND_TH.ui, M.GRAND_ROI.page_title) == nil then return false end
    if match(M.GRAND_TMPL.challenge_btn, M.GRAND_TH.ui, M.GRAND_ROI.challenge_btn) ~= nil then return false end
    if match(M.GRAND_TMPL.locked_btn, M.GRAND_TH.ui, M.GRAND_ROI.challenge_btn) ~= nil then return false end
    if match(M.GRAND_TMPL.class_up, M.GRAND_TH.arrow, M.GRAND_ROI.class_arrows) ~= nil then return false end
    if match(M.GRAND_TMPL.class_down, M.GRAND_TH.arrow, M.GRAND_ROI.class_arrows) ~= nil then return false end
    return match(M.GRAND_TMPL.pod_hud_icon, M.GRAND_TH.pod_cost, M.GRAND_ROI.pod_hud) ~= nil
        or scrollbar.find_scrollbar_thumb() ~= nil
end

-- 确保返回带 entered / pod_count 两字段的表。
local function entry_result(entered, pod_count)
    return { entered = entered, pod_count = pod_count }
end

local function find_grand_entry_from_main()
    refresh()
    if is_ce_storage_full() then
        close_ce_full_popup()
        refresh()
    end
    local on_grand_page = match(M.GRAND_TMPL.page_title, M.GRAND_TH.ui, M.GRAND_ROI.page_title) ~= nil
    if on_grand_page and is_grand_selector_ready() then
        return entry_result(true, read_pod_count())
    end
    if on_grand_page then
        -- 已在某个职阶的钻研战列表内：点冠位专属「返回」回到职阶轮播页。
        local back = match(M.GRAND_TMPL.back_btn, M.GRAND_TH.back, M.GRAND_ROI.back_btn)
        if back then
            tap_hit(back, "冠位返回")
            Svc.sleep(1200)
            refresh()
            if is_grand_selector_ready() then
                return entry_result(true, read_pod_count())
            end
        end
        host.log("error", "grand_duel: 在冠位页但未回到职阶选择页（fail-closed）")
        return entry_result(false, read_pod_count())
    end
    if not screen.is_main_interface() then
        popup.dismiss_safe_popups({ max_steps = 3, allow_confirm_yes = false })
        if not screen.return_to_main({ max_steps = 4 }) then
            host.log("error", "grand_duel: 未能回到主界面（fail-closed）")
            return entry_result(false, nil)
        end
    end
    -- 实机：先将主界面右侧滚动条拖回顶部，再逐屏下滑识别冠位入口。
    local pod_count = read_pod_count()
    scrollbar.scroll_to_top({
        should_continue = function()
            return match(M.GRAND_TMPL.page_title, M.GRAND_TH.ui, M.GRAND_ROI.page_title) == nil
        end,
    })
    for _ = 1, 10 do
        if cancelled() then break end
        refresh()
        if not screen.handle_network_error() then
            local entry = match(M.GRAND_TMPL.entry, M.GRAND_TH.entry, M.GRAND_ROI.main_right_list)
            if entry then
                tap_hit(entry, "冠位入口")
                Svc.sleep(1200)
                -- 冠位入口有入场动画；等待主页标题与职阶页/列表页元素就绪后再多留出动画收尾时间。
                for _ = 1, 12 do
                    if cancelled() then break end
                    refresh()
                    if not screen.handle_network_error() then
                        if is_ce_storage_full() then
                            close_ce_full_popup()
                        elseif is_grand_selector_ready() or is_quest_list_ready() then
                            Svc.sleep(1500)
                            return entry_result(true, pod_count)
                        else
                            Svc.sleep(500)
                        end
                    end
                end
                host.log("warn", "grand_duel: 点击入口后未等到冠位页面就绪（fail-closed）")
                return entry_result(false, pod_count)
            end
            if scrollbar.is_scrollbar_at_bottom() then break end
            list_nav.swipe_points(M.GRAND_ROI.swipe_main_down_from, M.GRAND_ROI.swipe_main_down_to, 260, 150)
            Svc.sleep(500)
        end
    end
    host.log("warn", "grand_duel: 主界面右侧未识别到冠位戴冠战入口（主线未开放或入口被遮挡）")
    return entry_result(false, pod_count)
end

local function select_grand_class(target)
    local tmpl = M.GRAND_TMPL.class_icon(target)
    refresh()
    if match(tmpl, M.GRAND_TH.class_icon, M.GRAND_ROI.class_icon) ~= nil then return true end

    -- 实机：职阶切换过渡动画较长，1100ms 容易吞掉点击，改为 2200ms。
    local dirs = {
        { "down", M.GRAND_TMPL.class_down },
        { "up", M.GRAND_TMPL.class_up },
    }
    for _, dir in ipairs(dirs) do
        local arrow_tmpl = dir[2]
        for _ = 1, 10 do
            if cancelled() then break end
            refresh()
            if match(tmpl, M.GRAND_TH.class_icon, M.GRAND_ROI.class_icon) ~= nil then return true end
            local arrow = match(arrow_tmpl, M.GRAND_TH.arrow, M.GRAND_ROI.class_arrows)
            if not arrow then break end
            tap_hit(arrow, "职阶切换箭头")
            Svc.sleep(2200)
        end
    end
    host.log("warn", string.format("grand_duel: 未找到职阶 %s（%s）", tostring(target), tmpl))
    return false
end

--- 校验并读取命中难度星标所在钻研战卡片的标题/AP/免罐信息。
local function inspect_card_row(diff_hit, variant)
    local card_top = math.max(0, diff_hit.y - 42)
    local card_roi = {
        x = 750,
        y = card_top,
        w = 365,
        h = math.min(115, 720 - card_top),
    }
    local lines, oerr = host.ocr_lines(card_roi)
    if not lines then
        host.log("warn", "grand_duel: 钻研战卡片 OCR 失败（fail-closed）: " .. tostring(oerr))
        return { ok = false, text = "", zero_pod_card = false }
    end
    local parts = {}
    for _, ln in ipairs(lines) do
        local t = (tostring(ln.text or ""):gsub("^%s+", ""))
        t = (t:gsub("%s+$", ""))
        parts[#parts + 1] = t
    end
    local joined = table.concat(parts, " ")
    local compact = (joined:gsub("%s+", ""))

    -- 硬护栏：严禁误入 5 AP 的冠位认定战 / 冠位解放战。
    if contains(compact, "认定战") or contains(compact, "解放战") then
        return { ok = false, text = joined, zero_pod_card = false }
    end
    if variant ~= "auto" then
        local token = VARIANT_CN[variant]
        if not token or not contains(compact, token) then
            return { ok = false, text = joined, zero_pod_card = false }
        end
    end
    local zero_y = math.max(0, diff_hit.y)
    local zero_roi = {
        x = 840,
        y = zero_y,
        w = 145,
        h = math.min(100, 720 - zero_y),
    }
    local zero_pod_card = match(M.GRAND_TMPL.pod_cost_zero, M.GRAND_TH.pod_cost, zero_roi) ~= nil
        or contains(compact, "不消耗风暴罐")
    return { ok = true, text = joined, zero_pod_card = zero_pod_card }
end

local function open_quest_popup(difficulty, variant)
    variant = variant or "auto"
    -- 点击「挑战」后须确认已真正切入钻研战列表（避免入场动画吞点击导致在职阶页空扫）。
    local tapped_challenge = false
    local enter_status = "not_entered"
    for attempt = 1, 6 do
        if cancelled() then break end
        refresh()
        if not screen.handle_network_error() then
            if is_ce_storage_full() then
                close_ce_full_popup()
                enter_status = "ce_storage_full"
                break
            end
            if is_quest_list_ready() then
                enter_status = "ready"
                break
            end
            if match(M.GRAND_TMPL.locked_btn, M.GRAND_TH.ui, M.GRAND_ROI.challenge_btn) ~= nil then
                host.log("warn", "grand_duel: 当前职阶显示「未开放」，安全跳过")
                enter_status = "class_locked"
                break
            end
            local challenge = match(M.GRAND_TMPL.challenge_btn, M.GRAND_TH.ui, M.GRAND_ROI.challenge_btn)
            if challenge then
                if tapped_challenge then
                    host.log("info", string.format(
                        "grand_duel: 「挑战」尚未进入钻研战列表（可能仍在入场动画），第 %d 次重试", attempt))
                end
                tapped_challenge = true
                tap_hit(challenge, "挑战按钮")
                for _ = 1, 5 do
                    if cancelled() then break end
                    Svc.sleep(500)
                    refresh()
                    if is_ce_storage_full() then
                        close_ce_full_popup()
                        enter_status = "ce_storage_full"
                        break
                    end
                    if is_quest_list_ready() then
                        enter_status = "ready"
                        break
                    end
                end
                if enter_status == "ready" or enter_status == "ce_storage_full" then break end
            else
                Svc.sleep(500)
            end
        end
    end
    if enter_status ~= "ready" then
        if enter_status == "not_entered" then
            host.log("warn", "grand_duel: 未能进入钻研战列表（可能仍在入场动画或未识别到「挑战」按钮）")
            return { ok = false, reason = "challenge_btn_missing" }
        end
        return { ok = false, reason = enter_status }
    end
    if tapped_challenge then
        Svc.sleep(400)
    end

    local tier = M.normalize_grand_difficulty(difficulty)
    local profile = M.GRAND_DIFFICULTY_PROFILES[tier]
    local target_tmpl = (tier == "primary") and M.GRAND_TMPL.diff_100_3 or M.GRAND_TMPL.diff_100_2
    host.log("info", string.format(
        "grand_duel: 目标档位=%s (AP %s, 羁绊%s, QP%s)",
        profile.label, tostring(profile.ap), profile.estimated_bond_base, profile.estimated_qp_range))

    local function try_open_visible()
        refresh()
        if is_ce_storage_full() then
            close_ce_full_popup()
            return { ok = false, reason = "ce_storage_full" }
        end
        local hits, merr = host.match_all(target_tmpl, M.GRAND_TH.diff, M.GRAND_ROI.diff_col, 8)
        if not hits then
            host.log("warn", "grand_duel: match_all " .. tostring(target_tmpl)
                .. " 失败（模板不可用/异常，fail-closed）: " .. tostring(merr))
            hits = {}
        end
        for _, h in ipairs(hits) do
            local check = inspect_card_row(h, variant)
            if check.ok then
                host.log("info", string.format("grand_duel: 命中目标钻研战 (%s) 「%s」", profile.level_tag, check.text))
                -- 基于已识别星标中心向左偏移点击钻研战卡片主体（同帧星标 token 作为证据）。
                local tap_x = math.max(760, h.x - 210)
                local tap_y = math.max(80, math.min(680, h.y + 8))
                local rect = { x = tap_x - 60, y = tap_y - 18, w = 120, h = 36 }
                if h.tok == nil then
                    host.log("error", "grand_duel: 缺少同帧识别证据 token，拒绝点击钻研战卡片（fail-closed）")
                    return {
                        ok = false,
                        reason = "tap_evidence_missing",
                        card_text = check.text,
                        zero_pod_card = check.zero_pod_card,
                    }
                end
                local tapped, terr = host.tap_roi(h.tok, rect)
                if not tapped then
                    host.log("error", "grand_duel: 点击钻研战卡片失败（同帧证据/点击失败，fail-closed）: " .. tostring(terr))
                    return {
                        ok = false,
                        reason = "tap_failed",
                        card_text = check.text,
                        zero_pod_card = check.zero_pod_card,
                    }
                end
                Svc.sleep(1100)
                refresh()
                if is_ap_recovery_open() then
                    close_ap_recovery_popup()
                    host.log("info", "grand_duel: AP 不足弹出「行动力恢复」，已安全关闭（不吃苹果/石头）")
                    return {
                        ok = false,
                        reason = "insufficient_ap",
                        card_text = check.text,
                        zero_pod_card = check.zero_pod_card,
                    }
                end
                if is_ap_insufficient_confirm() then
                    close_quest_popup()
                    host.log("info", "grand_duel: 当前AP不足，已取消出击确认（不吃苹果/石头）")
                    return {
                        ok = false,
                        reason = "insufficient_ap",
                        card_text = check.text,
                        zero_pod_card = check.zero_pod_card,
                    }
                end
                if is_ce_storage_full() then
                    close_ce_full_popup()
                    return {
                        ok = false,
                        reason = "ce_storage_full",
                        card_text = check.text,
                        zero_pod_card = check.zero_pod_card,
                    }
                end
                if match(M.GRAND_TMPL.popup_enter, M.GRAND_TH.ui, M.GRAND_ROI.popup_enter) ~= nil
                    or is_at_support() then
                    return { ok = true, card_text = check.text, zero_pod_card = check.zero_pod_card }
                end
                return {
                    ok = false,
                    reason = "popup_not_opened",
                    card_text = check.text,
                    zero_pod_card = check.zero_pod_card,
                }
            end
        end
        return nil
    end

    -- 优化：进来先识别一次当前屏（游戏会记忆上次执行滚动位置），命中直接进入；未命中再拖回顶部按原逻辑逐屏扫描。
    local immediate = try_open_visible()
    if immediate then return immediate end

    scrollbar.scroll_to_top({
        should_continue = function() return is_quest_list_ready() end,
    })
    local last_fp = ""
    local same_fp = 0
    for _ = 1, 12 do
        if cancelled() then break end
        local found = try_open_visible()
        if found then return found end
        if not is_quest_list_ready() then
            host.log("warn", "grand_duel: 扫描期间离开钻研战列表，停止下滑")
            break
        end
        if scrollbar.is_scrollbar_at_bottom() then
            host.log("info", "grand_duel: 滚动条已到底部，停止下滑")
            break
        end
        local fp, ferr = host.image_fingerprint(M.GRAND_ROI.quest_list)
        if fp == nil then
            host.log("warn", "grand_duel: 获取钻研战列表指纹失败: " .. tostring(ferr))
            fp = ""
        end
        if fp == last_fp then
            same_fp = same_fp + 1
            if same_fp >= 2 then break end
        else
            same_fp = 0
            last_fp = fp
        end
        list_nav.swipe_points(M.GRAND_ROI.swipe_quest_down_from, M.GRAND_ROI.swipe_quest_down_to, 280, 150)
        Svc.sleep(450)
    end
    local variant_extra = ""
    if variant ~= "auto" and VARIANT_CN[variant] then
        variant_extra = "(" .. VARIANT_CN[variant] .. ")"
    end
    host.log("warn", string.format("grand_duel: 钻研战列表中未找到 %s%s", profile.level_tag, variant_extra))
    return { ok = false, reason = "difficulty_not_found" }
end

local function resolve_strategy_quest_title(grand_class, difficulty, card_text, variant, tempo)
    tempo = tempo or "balanced"
    local tier = M.normalize_grand_difficulty(difficulty)
    local var_tag = ""
    if variant and variant ~= "auto" then
        var_tag = "-" .. variant
    elseif card_text and card_text ~= "" then
        if contains(card_text, "水") then
            var_tag = "-water"
        elseif contains(card_text, "风") then
            var_tag = "-wind"
        elseif contains(card_text, "火") then
            var_tag = "-fire"
        elseif contains(card_text, "土") or contains(card_text, "地") then
            var_tag = "-earth"
        end
    end
    return string.format("冠位戴冠战-%s%s-%s-%s", tostring(grand_class), var_tag, tier, tempo)
end

local function non_empty_or(value, default_value)
    if type(value) == "string" and value ~= "" then return value end
    return default_value
end

--- 独立探测当前职阶的风暴罐持有数与消耗 0/1 状态。
function M.probe_grand_duel(grand_class, difficulty, variant)
    variant = variant or "auto"
    local entry = find_grand_entry_from_main()
    local entered = entry.entered
    local main_pods = entry.pod_count
    if not entered then
        return {
            ok = false,
            pod_cost = "unknown",
            pod_count = main_pods,
            reason = "entry_missing",
        }
    end
    if not select_grand_class(grand_class) then
        return {
            ok = false,
            pod_cost = "unknown",
            pod_count = main_pods,
            reason = "class_unavailable",
        }
    end
    if match(M.GRAND_TMPL.locked_btn, M.GRAND_TH.ui, M.GRAND_ROI.challenge_btn) ~= nil then
        return {
            ok = false,
            pod_cost = "unknown",
            pod_count = main_pods,
            reason = "class_locked",
        }
    end
    -- 免罐横幅就在「挑战」按钮正下方，优先读一次。
    local page_zero = match(M.GRAND_TMPL.pod_zero_banner, M.GRAND_TH.pod_cost, M.GRAND_ROI.pod_zero_banner) ~= nil
    local open_res = open_quest_popup(difficulty, variant)
    refresh()
    local list_pods = read_pod_count()
    local pod_count = list_pods
    if pod_count == nil then pod_count = main_pods end
    if not open_res.ok then
        local pod_cost = "unknown"
        if page_zero or open_res.zero_pod_card then pod_cost = "zero" end
        return {
            ok = false,
            pod_cost = pod_cost,
            pod_count = pod_count,
            selected_card_text = open_res.card_text,
            reason = open_res.reason or "quest_popup_missing",
        }
    end
    local popup_cost = parse_popup_pod_cost()
    local pod_cost = popup_cost
    if pod_cost == "unknown" then
        if page_zero or open_res.zero_pod_card then
            pod_cost = "zero"
        else
            pod_cost = "unknown"
        end
    end
    return {
        ok = true,
        pod_cost = pod_cost,
        pod_count = pod_count,
        selected_card_text = open_res.card_text,
    }
end

--- 通用冠位戴冠战执行入口：
--   - 独立 grand_duel 任务直接透传用户选项；
--   - daily_routine 根据罐数/免罐策略决定 pod_policy/runs/apples=0 后调用（可传 pre_probed）。
function M.run_grand_duel(opts)
    opts = opts or {}
    local variant = opts.variant or "auto"
    local tempo = opts.tempo or "balanced"
    local tier = M.normalize_grand_difficulty(opts.difficulty)
    local profile = M.GRAND_DIFFICULTY_PROFILES[tier]
    local ap_per_run = math.max(1, opts.estimated_ap_per_run or profile.ap)
    local max_ap_budget = math.max(0, opts.max_ap_budget or 0)
    local stop_on_defeat = opts.stop_on_defeat
    if stop_on_defeat == nil then stop_on_defeat = true end

    local formation_mode = opts.formation_mode or ""
    local formation_id = opts.formation_id or ""
    host.log("info", string.format(
        "grand_duel: class=%s tier=%s(%s) variant=%s tempo=%s runs=%s policy=%s formation=%s%s",
        tostring(opts.grand_class), tier, profile.level_tag, variant, tempo,
        tostring(opts.runs), tostring(opts.pod_policy),
        (formation_mode ~= "" and formation_mode or "(keep)"),
        (formation_id ~= "" and (":" .. formation_id) or "")))

    local probe = opts.pre_probed
    if probe == nil then
        probe = M.probe_grand_duel(opts.grand_class, opts.difficulty, variant)
    end
    if not probe.ok then
        local is_hard_block = probe.reason == "ce_storage_full"
        host.log(is_hard_block and "error" or "warn",
            string.format("grand_duel: 探测中止 (%s)", tostring(probe.reason or "unknown")))
        return {
            ok = not is_hard_block,
            outcome = is_hard_block and "failed" or "unavailable",
            battles_done = 0,
            estimated_ap_spent = 0,
            pod_cost = probe.pod_cost,
            pod_count = probe.pod_count,
            reason = probe.reason,
        }
    end
    local quest_title = resolve_strategy_quest_title(
        opts.grand_class, opts.difficulty, probe.selected_card_text, variant, tempo)
    host.log("info", string.format(
        "grand_duel: 探测完成 strategyKey=%s podCount=%s podCost=%s",
        quest_title,
        probe.pod_count == nil and "未知" or tostring(probe.pod_count),
        tostring(probe.pod_cost)))

    if opts.probe_only then
        close_quest_popup()
        return {
            ok = true,
            outcome = "probed",
            battles_done = 0,
            estimated_ap_spent = 0,
            pod_cost = probe.pod_cost,
            pod_count = probe.pod_count,
        }
    end

    -- 策略准入检查
    if opts.pod_policy == "zero_only" and probe.pod_cost ~= "zero" then
        host.log("info", string.format(
            "grand_duel: 仅免罐期执行，但当前消耗=%s，安全跳过", tostring(probe.pod_cost)))
        close_quest_popup()
        return {
            ok = true,
            outcome = "skipped_low_pod",
            battles_done = 0,
            estimated_ap_spent = 0,
            pod_cost = probe.pod_cost,
            pod_count = probe.pod_count,
            reason = "not_zero_pod",
        }
    end
    if opts.pod_policy == "min_pods" and probe.pod_cost ~= "zero" then
        local min_pods = opts.min_pods or 0
        if probe.pod_count == nil or probe.pod_count < min_pods then
            host.log("info", string.format(
                "grand_duel: 当前罐数=%s < 阈值 %s，跳过本次清罐",
                probe.pod_count == nil and "未知" or tostring(probe.pod_count),
                tostring(min_pods)))
            close_quest_popup()
            return {
                ok = true,
                outcome = "skipped_low_pod",
                battles_done = 0,
                estimated_ap_spent = 0,
                pod_cost = probe.pod_cost,
                pod_count = probe.pod_count,
                reason = "pod_below_threshold",
            }
        end
    end

    if max_ap_budget > 0 and ap_per_run > max_ap_budget then
        host.log("info", string.format(
            "grand_duel: 剩余 AP 预算 %s < 单场 %s，跳过",
            tostring(max_ap_budget), tostring(ap_per_run)))
        close_quest_popup()
        return {
            ok = true,
            outcome = "skipped_budget",
            battles_done = 0,
            estimated_ap_spent = 0,
            pod_cost = probe.pod_cost,
            pod_count = probe.pod_count,
            reason = "ap_budget_exceeded",
        }
    end

    local max_runs = 50
    if (opts.runs or 0) > 0 then max_runs = opts.runs end
    local reserve_pods = opts.reserve_pods or 0
    local battles_done = 0
    local estimated_ap_spent = 0
    local remaining_pods = probe.pod_count

    for i = 0, max_runs - 1 do
        if cancelled() then break end
        if max_ap_budget > 0 and estimated_ap_spent + ap_per_run > max_ap_budget then
            host.log("info", string.format(
                "grand_duel: 达到 AP 预算上限 (%d/%d)，停止", estimated_ap_spent, max_ap_budget))
            break
        end
        if probe.pod_cost ~= "zero"
            and remaining_pods ~= nil
            and remaining_pods - 1 < reserve_pods then
            host.log("info", string.format(
                "grand_duel: 达到风暴罐保留底线 (%d/%d)，停止", remaining_pods, reserve_pods))
            break
        end

        if i > 0 then
            local next_open = open_quest_popup(opts.difficulty, variant)
            if not next_open.ok then
                if next_open.reason == "ce_storage_full" then
                    host.log("error", "grand_duel: 概念礼装已满，停止连刷")
                    return {
                        ok = false,
                        outcome = "failed",
                        battles_done = battles_done,
                        estimated_ap_spent = estimated_ap_spent,
                        pod_cost = probe.pod_cost,
                        pod_count = remaining_pods,
                        reason = "ce_storage_full",
                    }
                end
                host.log("warn", string.format(
                    "grand_duel: 再次打开副本弹窗失败 (%s)，结束连刷",
                    tostring(next_open.reason or "unknown")))
                break
            end
            refresh()
            local cur_cost = parse_popup_pod_cost()
            if opts.pod_policy == "zero_only" and cur_cost ~= "zero" and not next_open.zero_pod_card then
                host.log("info", string.format("grand_duel: 消耗状态变为 %s，结束免罐连刷", cur_cost))
                close_quest_popup()
                break
            end
        end

        local enter = match(M.GRAND_TMPL.popup_enter, M.GRAND_TH.ui, M.GRAND_ROI.popup_enter)
        if not enter and not is_at_support() then
            host.log("error", "grand_duel: 未识别到「任务开始」按钮或助战界面，fail-closed")
            return {
                ok = false,
                outcome = "failed",
                battles_done = battles_done,
                estimated_ap_spent = estimated_ap_spent,
                pod_cost = probe.pod_cost,
                pod_count = remaining_pods,
                reason = "enter_btn_missing",
            }
        end
        if enter then
            tap_hit(enter, "任务开始")
            Svc.sleep(1500)
            refresh()
            if is_ce_storage_full() then
                close_ce_full_popup()
                host.log("error", "grand_duel: 点击任务开始后弹出「概念礼装数已超上限」，停机")
                return {
                    ok = false,
                    outcome = "failed",
                    battles_done = battles_done,
                    estimated_ap_spent = estimated_ap_spent,
                    pod_cost = probe.pod_cost,
                    pod_count = remaining_pods,
                    reason = "ce_storage_full",
                }
            end
        end

        local battle_won = false
        local battle_err = nil
        local call_ok, br = pcall(quest_prep.run_quest_battle, {
            quest_title = quest_title,
            strategy = non_empty_or(opts.strategy, "smart"),
            battle_profile = (tempo == "safe") and "safe" or "fast",
            max_turn = (opts.max_turn == nil) and 40 or opts.max_turn,
            apples = math.max(0, opts.apples or 0),
            apple_kind = (opts.apple_kind == nil) and 0 or opts.apple_kind,
            formation_mode = opts.formation_mode,
            formation_id = opts.formation_id,
            plan = opts.plan,
            support_template = opts.support_template,
        })
        if call_ok and type(br) == "table" and br.outcome == "won" then
            battle_won = true
        elseif call_ok then
            local br_outcome = (type(br) == "table") and br.outcome or nil
            battle_err = "quest_battle_" .. tostring(br_outcome)
        else
            battle_err = tostring(br)
        end
        if not battle_won then
            host.log("warn", string.format(
                "grand_duel: 第 %d 场战斗异常/未通过: %s", i + 1, tostring(battle_err)))
            if stop_on_defeat then
                return {
                    ok = true,
                    outcome = "failed_battle",
                    battles_done = battles_done,
                    estimated_ap_spent = estimated_ap_spent,
                    pod_cost = probe.pod_cost,
                    pod_count = remaining_pods,
                    reason = battle_err,
                }
            end
        else
            settle.advance_settlement({
                is_done_page = function()
                    return screen.is_main_interface()
                        or match(M.GRAND_TMPL.page_title, M.GRAND_TH.ui, M.GRAND_ROI.page_title) ~= nil
                end,
                is_non_settle_page = function()
                    return screen.is_main_interface()
                        or is_at_support()
                        or match(M.GRAND_TMPL.page_title, M.GRAND_TH.ui, M.GRAND_ROI.page_title) ~= nil
                end,
                done_label = "冠位戴冠战界面",
                timeout_ms = 90000,
            })

            battles_done = battles_done + 1
            estimated_ap_spent = estimated_ap_spent + ap_per_run
            if probe.pod_cost ~= "zero" and remaining_pods ~= nil and remaining_pods > 0 then
                remaining_pods = remaining_pods - 1
            end
            host.log("info", string.format(
                "grand_duel: 已完成第 %d/%d 场（估算已用 %d AP）",
                battles_done, max_runs, estimated_ap_spent))
        end
    end

    return {
        ok = true,
        outcome = "completed",
        battles_done = battles_done,
        estimated_ap_spent = estimated_ap_spent,
        pod_cost = probe.pod_cost,
        pod_count = remaining_pods,
    }
end

return M
