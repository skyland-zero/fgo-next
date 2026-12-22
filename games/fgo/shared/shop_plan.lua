-- 通用商店白名单购买规划器（逐字平移 flows/_shared/shop_plan.ts）。
-- 纯逻辑：不依赖模板/OCR/native；只购买调用方明确列出的商品，余额/库存/价格不明或超预算一律不买；
-- 账本按自然月幂等累计。供 prism_shop 等商店任务复用。

local M = {}

local function is_finite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- 全角数字/标点转 ASCII（与 TS 正则预处理一致）。
local function to_ascii_punct(s)
    for d = 0, 9 do
        s = s:gsub("\239\188" .. string.char(144 + d), tostring(d))
    end
    s = s:gsub("\239\188\140", ",") -- ，
    s = s:gsub("\239\188\155", ";") -- ；
    s = s:gsub("\239\188\154", ":") -- ：
    s = s:gsub("\239\188\157", "=") -- ＝
    return s
end

--- 解析 "key:数量, key2:数量" 白名单；支持中文/Unicode 商品名与全角冒号/数字。
function M.parse_purchase_rules(text)
    local rules = {}
    local errors = {}
    local seen = {}
    local index = {}
    if type(text) ~= "string" then text = tostring(text or "") end
    local normalized = to_ascii_punct(text)
    -- split on [\s,;]+
    local parts = {}
    for part in normalized:gmatch("[^%s,;]+") do
        parts[#parts + 1] = part
    end
    for _, part in ipairs(parts) do
        local key, qty_s
        local bare = part:match("^([^%s,;:=]+)$")
        if bare then
            key = bare
            qty_s = nil
        else
            local k, rest = part:match("^([^%s,;:=]+)[:=](.*)$")
            if k and rest:match("^%d+$") then
                key = k
                qty_s = rest
            end
        end
        if not key then
            errors[#errors + 1] = "非法条目: " .. part
        else
            key = key:lower()
            local qty = 1
            if qty_s then qty = tonumber(qty_s) end
            if not is_finite(qty) or qty <= 0 then
                errors[#errors + 1] = "数量必须为正整数: " .. part
            elseif seen[key] ~= nil then
                -- 同一商品重复配置取较大上限，避免误把多次条目叠加成超量购买。
                local merged = math.max(seen[key], qty)
                seen[key] = merged
                local idx = index[key]
                if idx then rules[idx] = { key = key, max_quantity = merged } end
            else
                seen[key] = qty
                rules[#rules + 1] = { key = key, max_quantity = qty }
                index[key] = #rules
            end
        end
    end
    return { rules = rules, errors = errors }
end

--- 合并同 key 规则（取较大上限，保留首次出现顺序）。
function M.merge_purchase_rules(rules)
    local order = {}
    local max_by_key = {}
    for _, rule in ipairs(rules or {}) do
        local key = type(rule.key) == "string" and trim(rule.key):lower() or ""
        if key ~= "" then
            local raw = rule.max_quantity
            local qty = 0
            if is_finite(raw) then
                qty = math.max(0, math.floor(raw))
            end
            if max_by_key[key] == nil then
                order[#order + 1] = key
                max_by_key[key] = qty
            elseif qty > max_by_key[key] then
                max_by_key[key] = qty
            end
        end
    end
    local out = {}
    for _, key in ipairs(order) do
        out[#out + 1] = { key = key, max_quantity = max_by_key[key] }
    end
    return out
end

local function non_neg_int(n, def)
    if n == nil or not is_finite(n) then return def end
    return math.max(0, math.floor(n))
end

--- 纯函数：根据商店报价、白名单与预算生成购买计划。
function M.plan_whitelist_purchases(quote, rules, opts)
    opts = opts or {}
    if type(quote) ~= "table" or quote.balance == nil or not is_finite(quote.balance) or quote.balance < 0 then
        return { ok = false, items = {}, total_cost = 0, error = "balance_unknown" }
    end
    local reserve = non_neg_int(opts.reserve_balance, 0)
    local max_total = non_neg_int(opts.max_total_cost, 0)
    local spendable_by_balance = math.max(0, math.floor(quote.balance) - reserve)
    local spendable_by_total = max_total > 0 and max_total or math.huge
    local items = {}
    local total_cost = 0
    local products = quote.products or {}

    local function find_product(key)
        for _, p in ipairs(products) do
            if p.key == key then return p end
        end
        return nil
    end

    -- 同 key 多条规则必须合并，否则每条都会按同一 alreadyPurchased 独立计算额度而突破月限。
    for _, rule in ipairs(M.merge_purchase_rules(rules or {})) do
        local max_qty = math.max(0, math.floor(rule.max_quantity))
        local already_raw = opts.already_purchased and opts.already_purchased[rule.key] or nil
        local already = non_neg_int(already_raw, 0)
        local product = find_product(rule.key)
        if not product then
            items[#items + 1] = {
                key = rule.key,
                label = rule.key,
                quantity = 0,
                unit_price = 0,
                total_cost = 0,
                reason = "product_not_found",
            }
        else
            local label = (type(product.label) == "string" and product.label ~= "") and product.label or rule.key
            local price = product.unit_price
            if price == nil or not is_finite(price) or price <= 0 then
                items[#items + 1] = {
                    key = rule.key,
                    label = label,
                    quantity = 0,
                    unit_price = 0,
                    total_cost = 0,
                    reason = "price_unknown",
                }
            else
                local unit_price = math.floor(price)
                local remaining = product.remaining
                if remaining == nil or not is_finite(remaining) or remaining < 0 then
                    items[#items + 1] = {
                        key = rule.key,
                        label = label,
                        quantity = 0,
                        unit_price = unit_price,
                        total_cost = 0,
                        reason = "stock_unknown",
                    }
                elseif product.sold_out or math.floor(remaining) <= 0 then
                    items[#items + 1] = {
                        key = rule.key,
                        label = label,
                        quantity = 0,
                        unit_price = unit_price,
                        total_cost = 0,
                        reason = "sold_out",
                    }
                else
                    local monthly_left = math.max(0, max_qty - already)
                    if monthly_left <= 0 then
                        items[#items + 1] = {
                            key = rule.key,
                            label = label,
                            quantity = 0,
                            unit_price = unit_price,
                            total_cost = 0,
                            reason = "month_limit",
                        }
                    else
                        local qty = math.min(monthly_left, math.floor(remaining))
                        qty = math.min(qty, math.floor(spendable_by_balance / unit_price))
                        if spendable_by_total ~= math.huge then
                            qty = math.min(qty, math.floor(spendable_by_total / unit_price))
                        end
                        if qty <= 0 then
                            items[#items + 1] = {
                                key = rule.key,
                                label = label,
                                quantity = 0,
                                unit_price = unit_price,
                                total_cost = 0,
                                reason = "budget_or_balance",
                            }
                        else
                            local cost = qty * unit_price
                            spendable_by_balance = spendable_by_balance - cost
                            if spendable_by_total ~= math.huge then
                                spendable_by_total = spendable_by_total - cost
                            end
                            total_cost = total_cost + cost
                            items[#items + 1] = {
                                key = rule.key,
                                label = label,
                                quantity = qty,
                                unit_price = unit_price,
                                total_cost = cost,
                                reason = "planned",
                            }
                        end
                    end
                end
            end
        end
    end
    return { ok = true, items = items, total_cost = total_cost }
end

--- 本地自然月键 YYYY-MM；epoch 毫秒 + UTC 偏移分钟（默认东八区 +480）。
function M.month_key_from_epoch_ms(ms, offset_minutes)
    offset_minutes = offset_minutes or 480
    local days = math.floor((ms + offset_minutes * 60000) / 86400000)
    local z = days + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local m = mp + (mp < 10 and 3 or -9)
    if m <= 2 then y = y + 1 end
    return string.format("%04d-%02d", y, m)
end

function M.create_empty_shop_ledger()
    return { version = 1, months = {} }
end

local function safe_int(v)
    if type(v) == "number" and is_finite(v) and v > 0 then return math.floor(v) end
    return 0
end

--- 宽容解析磁盘账本，只保留合法结构，避免坏文件导致异常购买。
function M.normalize_shop_ledger(raw)
    if type(raw) ~= "table" then return M.create_empty_shop_ledger() end
    local months_raw = raw.months
    if type(months_raw) ~= "table" then return M.create_empty_shop_ledger() end
    local months = {}
    for month, m in pairs(months_raw) do
        if type(month) == "string" and month:match("^%d%d%d%d%-%d%d$") and type(m) == "table" then
            local purchased = {}
            local p = m.purchased
            if type(p) == "table" then
                for k, v in pairs(p) do
                    if type(k) == "string" then
                        local n = safe_int(v)
                        if n > 0 then purchased[k] = n end
                    end
                end
            end
            months[month] = { purchased = purchased, spent = safe_int(m.spent) }
        end
    end
    return { version = 1, months = months }
end

function M.get_month_ledger(ledger, month)
    local m = ledger and ledger.months and ledger.months[month]
    if m then return m end
    return { purchased = {}, spent = 0 }
end

--- 记录一笔已由游戏画面确认成功的购买，返回新账本。
function M.record_shop_purchase(ledger, month, key, quantity, cost)
    local qty = safe_int(quantity)
    local c = safe_int(cost)
    if qty <= 0 then return ledger end
    local cur = M.get_month_ledger(ledger, month)
    local purchased = {}
    for k, v in pairs(cur.purchased or {}) do purchased[k] = v end
    purchased[key] = safe_int(purchased[key]) + qty
    local months = {}
    for k, v in pairs(ledger.months or {}) do months[k] = v end
    months[month] = { purchased = purchased, spent = (cur.spent or 0) + c }
    return { version = 1, months = months }
end

return M
