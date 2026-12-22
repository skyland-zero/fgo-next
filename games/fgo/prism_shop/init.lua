-- 达·芬奇工房 魔力棱镜商店白名单购买（Lua 版，平移 flows/_shared/prism_shop.ts）。
-- - 余额/库存/价格不明不买；默认 dry_run=true，关闭前必须显式传 dry_run=false；
-- - 账本 prism_shop_ledger.json 按自然月幂等累计，只在购买确认成功后写入；
-- - 缺 prism_shop/ 模板时非 dry_run 预检 fail-closed，不点击。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local shop = require("shared.shop_plan")

local LEDGER_FILE = "prism_shop_ledger.json"

local PRODUCTS = {
    { key = "storm_pod", label = "风暴罐", aliases = { "风暴罐", "storm pod", "storm_pod" } },
    { key = "ticket", label = "呼符", aliases = { "呼符", "ticket" } },
    { key = "footprint", label = "兽之足迹", aliases = { "兽之足迹", "兽足", "footprint" } },
    { key = "dreamfire", label = "迦勒底梦火", aliases = { "迦勒底梦火", "梦火", "dreamfire" } },
    { key = "lore", label = "传承结晶", aliases = { "传承结晶", "lore" } },
}

local TMPL = {
    entry = "prism_shop/entry",
    page_title = "prism_shop/page_title",
    product_card = "prism_shop/product_card",
    quantity_dialog_title = "prism_shop/quantity_dialog_title",
    confirm_button = "prism_shop/confirm_button",
    cancel_button = "prism_shop/cancel_button",
    success_close = "prism_shop/success_close",
    sold_out_badge = "prism_shop/sold_out_badge",
    balance_label = "prism_shop/balance_label",
}

local ROI = {
    probe = { x = 80, y = 60, w = 1120, h = 600 },
    list = { x = 560, y = 80, w = 680, h = 560 },
    balance = { x = 260, y = 640, w = 160, h = 50 },
}

local TH = { ui = 0.08 }

local M = {}

local function trim_lower(raw)
    local t = tostring(raw or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
    return t
end

local function resolve_product_key(raw)
    local t = trim_lower(raw)
    for _, p in ipairs(PRODUCTS) do
        if p.key == t then return p.key end
        for _, a in ipairs(p.aliases) do
            if trim_lower(a) == t then return p.key end
        end
    end
    return nil
end

local function parse_options(raw)
    raw = type(raw) == "table" and raw or {}
    local items_text = opts_mod.as_str(raw.items, "storm_pod:1")
    local parsed = shop.parse_purchase_rules(items_text)
    local rules = {}
    local errors = {}
    for _, e in ipairs(parsed.errors) do errors[#errors + 1] = e end
    for _, rule in ipairs(parsed.rules) do
        local canonical = resolve_product_key(rule.key)
        if not canonical then
            errors[#errors + 1] = "未登记的商品白名单: " .. tostring(rule.key)
        else
            rules[#rules + 1] = { key = canonical, max_quantity = rule.max_quantity }
        end
    end
    return {
        items_text = items_text,
        rules = shop.merge_purchase_rules(rules),
        rule_errors = errors,
        max_total_prism = math.max(0, opts_mod.as_int(raw.max_total_prism, 0)),
        reserve_prism = math.max(0, opts_mod.as_int(raw.reserve_prism, 0)),
        dry_run = opts_mod.as_bool(raw.dry_run, true),
        max_scrolls = math.max(0, opts_mod.as_int(raw.max_scrolls, 24)),
    }
end

local function load_ledger()
    local raw, err = host.read_data(LEDGER_FILE)
    if raw == false then
        host.log("warn", "prism_shop: 读取账本失败，按空账本继续（fail-closed 仅影响预算）: " .. tostring(err))
        return shop.create_empty_shop_ledger()
    end
    if type(raw) ~= "string" or raw == "" then return shop.create_empty_shop_ledger() end
    local v, jerr = json.decode(raw)
    if v == nil then
        host.log("warn", "prism_shop: 账本 JSON 解析失败，按空账本继续: " .. tostring(jerr))
        return shop.create_empty_shop_ledger()
    end
    return shop.normalize_shop_ledger(v)
end

local function probe_templates()
    host.refresh()
    local ok = host.template_available(TMPL.entry)
    if not ok then return "template unavailable: " .. TMPL.entry end
    return nil
end

-- 骨架阶段页面适配占位：未完成前返回 nil，由上层 fail-closed 停止，绝不点击。
local function read_prism_shop_quote(_keys)
    return nil
end

local function run_prism_shop(opts)
    local now_ms, nerr = host.now_ms()
    if now_ms == nil then
        host.log("error", "prism_shop: 无法获取本地时间（fail-closed）: " .. tostring(nerr))
        return { ok = false, outcome = "failed", reason = "clock_unavailable" }
    end
    local month = shop.month_key_from_epoch_ms(now_ms)
    local ledger = load_ledger()
    local month_ledger = shop.get_month_ledger(ledger, month)

    local rule_texts = {}
    for _, r in ipairs(opts.rules) do
        rule_texts[#rule_texts + 1] = tostring(r.key) .. ":" .. tostring(r.max_quantity)
    end
    local rules_desc = #rule_texts > 0 and table.concat(rule_texts, ",") or "(none)"
    host.log("info", string.format(
        "prism_shop: month=%s items=%q rules=%s max_total_prism=%d reserve_prism=%d dry_run=%s",
        month, opts.items_text, rules_desc, opts.max_total_prism, opts.reserve_prism, tostring(opts.dry_run)))
    local purchased_count = 0
    for _ in pairs(month_ledger.purchased or {}) do purchased_count = purchased_count + 1 end
    host.log("info", string.format("prism_shop: 本月已购 %d 项，已花费魔力棱镜 %d", purchased_count, month_ledger.spent or 0))

    if #opts.rule_errors > 0 then
        local reason = table.concat(opts.rule_errors, "; ")
        host.log("error", "prism_shop: 配置错误: " .. reason)
        return { ok = false, outcome = "invalid_config", reason = reason }
    end
    if #opts.rules == 0 then
        return { ok = false, outcome = "invalid_config", reason = "白名单为空（items 未配置任何商品）" }
    end

    local missing = probe_templates()
    if missing then
        if opts.dry_run then
            host.log("info", "prism_shop: dry_run（prism_shop/ 模板待实机采集，仅验证配置与账本，不读取商店报价、不点击）: " .. missing)
            return { ok = true, outcome = "dry_run", reason = "templates_pending_quote_unavailable" }
        end
        host.log("warn", "prism_shop: 模板预检未通过（prism_shop/* 待实机采集，fail-closed，不点击）：" .. missing)
        return { ok = false, outcome = "pending_templates", reason = missing }
    end

    local keys = {}
    for i, r in ipairs(opts.rules) do keys[i] = r.key end
    local quote = read_prism_shop_quote(keys)
    if not quote then
        host.log("warn", "prism_shop: 商店报价读取适配器尚未实机校准，骨架阶段停止且不点击")
        return { ok = false, outcome = "pending_calibration", reason = "prism_shop 报价/购买适配层待实机校准" }
    end
    local plan = shop.plan_whitelist_purchases(quote, opts.rules, {
        max_total_cost = opts.max_total_prism,
        reserve_balance = opts.reserve_prism,
        already_purchased = month_ledger.purchased,
    })
    if not plan.ok then
        host.log("warn", "prism_shop: 购买规划失败（fail-closed）: " .. tostring(plan.error or "unknown"))
        return { ok = false, outcome = "failed", reason = plan.error }
    end
    for _, item in ipairs(plan.items) do
        host.log("info", string.format("prism_shop: %s(%s) 计划 %d 个 × %d = %d（%s）",
            item.label, item.key, item.quantity, item.unit_price, item.total_cost, item.reason))
    end
    if opts.dry_run then
        return { ok = true, outcome = "dry_run", planned_cost = plan.total_cost }
    end
    local buyable = false
    for _, item in ipairs(plan.items) do
        if item.quantity > 0 then buyable = true end
    end
    if not buyable then
        host.log("info", "prism_shop: 没有满足预算/库存/月限度的可购买项，幂等结束")
        return { ok = true, outcome = "skipped", planned_cost = 0 }
    end
    host.log("warn", "prism_shop: 购买执行适配层尚未实机校准，骨架阶段不执行确认点击、不写账本")
    return { ok = false, outcome = "pending_calibration", planned_cost = plan.total_cost, reason = "purchase_adapter_pending" }
end

local function parse_cfg(cfg)
    if type(cfg) == "string" and #cfg > 0 then
        local v = json.decode(cfg)
        if type(v) == "table" then return v end
    elseif type(cfg) == "table" then
        return cfg
    end
    return {}
end

function M.start(cfg)
    STATE.opts = parse_options(parse_cfg(cfg))
    STATE.ran = false
    STATE.ok = false
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.ran then
        if STATE.ok then return result.DONE end
        return result.FAILED
    end
    STATE.ran = true
    local res = run_prism_shop(STATE.opts)
    STATE.outcome = res.outcome
    STATE.ok = res.ok and res.outcome ~= "failed"
    if not STATE.ok then
        host.log("error", "prism_shop: 结束（未完成） outcome=" .. tostring(res.outcome) .. " reason=" .. tostring(res.reason))
        return result.FAILED
    end
    host.log("info", "prism_shop: 结束 outcome=" .. tostring(res.outcome))
    return result.DONE
end

return M
