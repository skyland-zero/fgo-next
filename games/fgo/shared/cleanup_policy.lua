-- 仓库安全整理规划器（纯逻辑，平移 flows/_shared/cleanup_policy.ts）。
-- 硬性安全原则（Allowlist-only + Fail-closed）：
--   1. 不在任何白名单内的一律 KEEP，绝不触碰。
--   2. 代码层硬锁：4★/5★从者与 800100 玛修、剧情/活动限定低星 BURN、5★种火与全部芙芙、
--      4★/5★礼装、礼装经验卡、带保护标签礼装、未识别 ID 或低置信匹配。
--   3. 白名单低星从者默认要求已确认 NP=5 留底，FEED_NP 严守 reserve。
--   4. 礼装 3★ 白名单默认要求够留底，避免误卖唯一未满破份。
-- 输入 JSON 经 shared.json 解码后 null 为 json.null 哨兵，本模块统一按缺失处理。

local json = require("shared.json")
local host = require("shared.host")

local M = {}

M.CLEANUP_POLICY_FILE = "cleanup_policy.json"
M.CLEANUP_PLAN_FILE = "cleanup_plan.json"
M.COLLECTION_AUDIT_FILE = "collection_audit.json"

--- 绝对禁动从者（既禁 FEED_NP 也禁 BURN）。
M.HARD_LOCKED_NEVER_TOUCH_SERVANT_IDS = {
    "800100", -- 玛修·基列莱特
}

--- 默认禁 BURN 从者（含剧情/活动限定低星；可显式写入 np_upgrade_allow_ids 升满宝，但始终禁变还）。
M.HARD_LOCKED_SERVANT_IDS = {
    "800100", -- 玛修·基列莱特
    "702800", -- 保罗·班扬 (活动限定 1★)
    "204100", -- 织田信胜 (期间限定 1★)
    "304900", -- 玛丽·安宁 (期间限定 1★)
    "101200", -- 贝德维尔 (剧情限定 3★)
    "502100", -- 库·丘林〔Caster〕 (剧情限定 3★)
    "500200", -- 吉尔·德·雷〔Caster〕 (剧情限定 3★)
    "402500", -- 克里斯托弗·哥伦布 (剧情限定 3★)
    "1100600", -- 安东尼奥·萨列里 (剧情限定 3★)
    "504300", -- 阿斯克勒庇俄斯 (剧情限定 3★)
    "603300", -- 冈田以藏 (期间限定 3★)
    "703500", -- 森长可 (期间限定 3★)
}

M.DEFAULT_KEEP_LV1_IDS = {
    "400600", -- 乔尔乔斯 (2★ 1级嘲讽)
    "300900", -- 列奥尼达一世 (2★ 1级嘲讽)
    "504400", -- 陈宫 (2★ 1级卖拐)
    "501500", -- 莫扎特 (1★ 1级出星)
    "204100", -- 织田信胜 (1★ 1级献祭)
}

M.DEFAULT_PROTECTED_CE_IDS = {
    "9400180", -- 龙脉 (3★ 4 Cost 50% NP)
}

M.DEFAULT_PROTECTED_CE_NAMES = {
    "龙脉",
    "卡姆兰之战",
    "宝石剑泽尔里奇",
    "柳洞寺",
}

M.HARD_NEVER_BURN_CE_TAGS = {
    "活动",
    "羁绊",
    "牵绊",
    "纪念",
    "配布",
    "经验值",
    "巧克力",
    "回礼",
}

M.EMBER_CLASS_NAMES = {
    "saber",
    "archer",
    "lancer",
    "rider",
    "caster",
    "assassin",
    "berserker",
    "all",
}

local function is_nullish(v)
    return v == nil or v == json.null
end

local function is_finite_number(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function trunc(n)
    if n >= 0 then return math.floor(n) end
    return math.ceil(n)
end

local function js_truthy(v)
    if v == nil or v == false or v == json.null then return false end
    if type(v) == "number" then return v ~= 0 and v == v end
    if type(v) == "string" then return #v > 0 end
    return true
end

local function trim(s)
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    local ws = "\227\128\128"
    while s:sub(1, #ws) == ws do s = s:sub(#ws + 1) end
    while #s >= #ws and s:sub(#s - #ws + 1) == ws do s = s:sub(1, #s - #ws) end
    return s
end

local function to_js_string(v)
    if v == json.null then return "null" end
    if type(v) == "string" then return v end
    if type(v) == "boolean" then return v and "true" or "false" end
    if type(v) == "number" then
        if v == math.huge then return "Infinity" end
        if v == -math.huge then return "-Infinity" end
        if v ~= v then return "NaN" end
        if v == math.floor(v) and math.abs(v) < 1e21 then
            return string.format("%.0f", v)
        end
        return tostring(v)
    end
    if type(v) == "table" then return "[object Object]" end
    return tostring(v)
end

local function fixed3(n)
    if type(n) ~= "number" or n ~= n then return tostring(n) end
    if n == math.huge then return "Infinity" end
    if n == -math.huge then return "-Infinity" end
    return string.format("%.3f", n)
end

local function copy_array(arr)
    local out = {}
    for i = 1, #(arr or {}) do out[i] = arr[i] end
    return out
end

local function is_array(v)
    if type(v) ~= "table" or v == json.null then return false end
    local mt = getmetatable(v)
    if mt == json.array_mt then return true end
    if mt == json.object_mt then return false end
    local count = 0
    for k in pairs(v) do
        if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then return false end
        count = count + 1
    end
    return count > 0 or next(v) == nil
end

local function array_value(v)
    if type(v) ~= "table" or v == json.null then return {} end
    if getmetatable(v) == json.object_mt then return {} end
    return v
end

local function new_set()
    return { map = {}, list = {} }
end

local function set_add(s, v)
    if not s.map[v] then
        s.map[v] = true
        s.list[#s.list + 1] = v
    end
end

local function set_has(s, v)
    return s.map[v] == true
end

local function set_from_array(arr)
    local s = new_set()
    for _, v in ipairs(arr or {}) do set_add(s, v) end
    return s
end

local function set_to_array(s)
    local out = {}
    for i = 1, #s.list do out[i] = s.list[i] end
    return out
end

local function as_str_array(v, fallback)
    if not is_array(v) then return copy_array(fallback) end
    local out = {}
    local seen = {}
    for _, item in ipairs(v) do
        if type(item) == "string" then
            local s = trim(item)
            if #s > 0 and not seen[s] then
                seen[s] = true
                out[#out + 1] = s
            end
        end
    end
    return out
end

local function as_num_array(v)
    if not is_array(v) then return {} end
    local out = {}
    local seen = {}
    for _, item in ipairs(v) do
        if is_finite_number(item) then
            local n = trunc(item)
            if not seen[n] then
                seen[n] = true
                out[#out + 1] = n
            end
        end
    end
    return out
end

local function as_bool(v, fallback)
    if type(v) == "boolean" then return v end
    return fallback
end

local function as_int(v, fallback, min_v, max_v)
    if not is_finite_number(v) then return fallback end
    local n = trunc(v)
    if n < min_v then return min_v end
    if n > max_v then return max_v end
    return n
end

local function as_float(v, fallback, min_v, max_v)
    if not is_finite_number(v) then return fallback end
    if v < min_v then return min_v end
    if v > max_v then return max_v end
    return v
end

local function as_keep_counts(v)
    local out = {}
    if type(v) ~= "table" or v == json.null then return out end
    if getmetatable(v) == json.array_mt then return out end
    for k, raw_val in pairs(v) do
        if type(k) == "string" then
            local id = trim(k)
            if #id > 0 and is_finite_number(raw_val) then
                local n = trunc(raw_val)
                if n < 1 then n = 1 elseif n > 50 then n = 50 end
                out[id] = n
            end
        end
    end
    return out
end

--- 最保守默认策略：全部白名单为空 -> 不碰任何资产。
function M.create_default_policy()
    return {
        schema_version = 1,
        servants = {
            mode = "allowlist",
            np_upgrade_allow_ids = {},
            allow_ids = {},
            protected_ids = copy_array(M.HARD_LOCKED_SERVANT_IDS),
            keep_lv1_ids = copy_array(M.DEFAULT_KEEP_LV1_IDS),
            keep_counts = {},
            require_locked_np5 = true,
            allow_burn_star0 = false,
            allow_burn_star12 = false,
            allow_burn_star3 = true,
            min_match_score = 0.78,
            max_np_per_run = 20,
            max_per_run = 50,
        },
        embers = {
            mode = "allowlist",
            allow_burn_rarities = {},
            allow_burn_star4_classes = {},
            max_per_run = 100,
        },
        equips = {
            mode = "allowlist",
            allow_burn_star3_ids = {},
            allow_bomb_star12_ids = {},
            protected_ids = copy_array(M.DEFAULT_PROTECTED_CE_IDS),
            protected_names = copy_array(M.DEFAULT_PROTECTED_CE_NAMES),
            never_burn_tags = copy_array(M.HARD_NEVER_BURN_CE_TAGS),
            require_locked_mlb = true,
            reserve_mlb_copies = 1,
            min_match_score = 0.88,
            max_per_run = 50,
        },
    }
end

--- 解析并归一化用户策略 JSON：
--- - 强行保持 mode="allowlist"（拒绝任何黑名单模式降级）；
--- - 强行合并代码硬锁 ID / 礼装保护标签，用户删除也无法绕过；
--- - 强行从 allow_burn_rarities 剔除 5★（种火硬锁）。
function M.normalize_policy(raw)
    local base = M.create_default_policy()
    local warnings = {}
    if raw == nil or raw == json.null or type(raw) ~= "table" then
        warnings[#warnings + 1] = "策略文件为空或非对象，使用全空白名单默认策略（不碰任何资产）"
        return { policy = base, warnings = warnings }
    end
    local obj = raw
    local s_obj = (type(obj.servants) == "table" and obj.servants ~= json.null) and obj.servants or {}
    local e_obj = (type(obj.embers) == "table" and obj.embers ~= json.null) and obj.embers or {}
    local c_obj = (type(obj.equips) == "table" and obj.equips ~= json.null) and obj.equips or {}

    if s_obj.mode ~= nil and s_obj.mode ~= "allowlist" then
        warnings[#warnings + 1] = "servants.mode 强制锁定为 allowlist，忽略 " .. to_js_string(s_obj.mode)
    end
    if e_obj.mode ~= nil and e_obj.mode ~= "allowlist" then
        warnings[#warnings + 1] = "embers.mode 强制锁定为 allowlist，忽略 " .. to_js_string(e_obj.mode)
    end
    if c_obj.mode ~= nil and c_obj.mode ~= "allowlist" then
        warnings[#warnings + 1] = "equips.mode 强制锁定为 allowlist，忽略 " .. to_js_string(c_obj.mode)
    end

    local protected_servants = set_from_array(M.HARD_LOCKED_SERVANT_IDS)
    for _, v in ipairs(as_str_array(s_obj.protected_ids, {})) do set_add(protected_servants, v) end
    local keep_lv1 = as_str_array(s_obj.keep_lv1_ids, M.DEFAULT_KEEP_LV1_IDS)
    local keep_counts = as_keep_counts(s_obj.keep_counts)
    local np_upgrade_allow = as_str_array(s_obj.np_upgrade_allow_ids, {})
    local allow_ids = as_str_array(s_obj.allow_ids, {})
    local np_upgrade_set = set_from_array(np_upgrade_allow)
    local allow_set = set_from_array(allow_ids)
    for _, locked_id in ipairs(M.HARD_LOCKED_NEVER_TOUCH_SERVANT_IDS) do
        if set_has(np_upgrade_set, locked_id) or set_has(allow_set, locked_id) then
            warnings[#warnings + 1] = "servants 白名单含绝对禁动ID " .. locked_id .. "，已由代码硬锁拦截"
        end
    end

    local raw_rarities = as_num_array(e_obj.allow_burn_rarities)
    local filtered_rarities = {}
    for _, r in ipairs(raw_rarities) do
        if r >= 1 and r <= 4 then
            filtered_rarities[#filtered_rarities + 1] = r
        elseif r == 5 then
            warnings[#warnings + 1] = "embers.allow_burn_rarities 含 5★，已被代码硬锁强制剔除"
        end
    end
    local star4_classes = {}
    for _, s in ipairs(as_str_array(e_obj.allow_burn_star4_classes, {})) do
        star4_classes[#star4_classes + 1] = s:lower()
    end

    local protected_ce_ids = set_from_array(M.DEFAULT_PROTECTED_CE_IDS)
    for _, v in ipairs(as_str_array(c_obj.protected_ids, {})) do set_add(protected_ce_ids, v) end
    local protected_ce_names = set_from_array(M.DEFAULT_PROTECTED_CE_NAMES)
    for _, v in ipairs(as_str_array(c_obj.protected_names, {})) do set_add(protected_ce_names, v) end
    local never_burn_tags = set_from_array(M.HARD_NEVER_BURN_CE_TAGS)
    for _, v in ipairs(as_str_array(c_obj.never_burn_tags, {})) do set_add(never_burn_tags, v) end

    local policy = {
        schema_version = 1,
        servants = {
            mode = "allowlist",
            np_upgrade_allow_ids = np_upgrade_allow,
            allow_ids = allow_ids,
            protected_ids = set_to_array(protected_servants),
            keep_lv1_ids = keep_lv1,
            keep_counts = keep_counts,
            require_locked_np5 = as_bool(s_obj.require_locked_np5, true),
            allow_burn_star0 = as_bool(s_obj.allow_burn_star0, false),
            allow_burn_star12 = as_bool(s_obj.allow_burn_star12, false),
            allow_burn_star3 = as_bool(s_obj.allow_burn_star3, true),
            min_match_score = as_float(s_obj.min_match_score, 0.78, 0.5, 0.99),
            max_np_per_run = as_int(s_obj.max_np_per_run, 20, 0, 200),
            max_per_run = as_int(s_obj.max_per_run, 50, 0, 500),
        },
        embers = {
            mode = "allowlist",
            allow_burn_rarities = filtered_rarities,
            allow_burn_star4_classes = star4_classes,
            max_per_run = as_int(e_obj.max_per_run, 100, 0, 500),
        },
        equips = {
            mode = "allowlist",
            allow_burn_star3_ids = as_str_array(c_obj.allow_burn_star3_ids, {}),
            allow_bomb_star12_ids = as_str_array(c_obj.allow_bomb_star12_ids, {}),
            protected_ids = set_to_array(protected_ce_ids),
            protected_names = set_to_array(protected_ce_names),
            never_burn_tags = set_to_array(never_burn_tags),
            require_locked_mlb = as_bool(c_obj.require_locked_mlb, true),
            reserve_mlb_copies = as_int(c_obj.reserve_mlb_copies, 1, 1, 5),
            min_match_score = as_float(c_obj.min_match_score, 0.88, 0.5, 0.99),
            max_per_run = as_int(c_obj.max_per_run, 50, 0, 500),
        },
    }
    return { policy = policy, warnings = warnings }
end

local function has_protected_tag(tag, forbidden)
    if not js_truthy(tag) then return nil end
    if type(tag) ~= "string" then tag = tostring(tag) end
    for _, kw in ipairs(forbidden or {}) do
        if type(kw) == "string" and #kw > 0 and tag:find(kw, 1, true) ~= nil then
            return kw
        end
    end
    return nil
end

local function nested_get(t, k)
    if type(t) ~= "table" or t == json.null then return nil end
    local v = t[k]
    if v == json.null then return nil end
    return v
end

local function num_or(v, d)
    if type(v) == "number" then return v end
    if v == nil or v == json.null then return d end
    return d
end

local function trunc_default(v, d)
    if v == nil or v == json.null then return d end
    if is_finite_number(v) then return trunc(v) end
    if type(v) == "string" then
        local n = tonumber(v)
        if is_finite_number(n) then return trunc(n) end
    end
    return d
end

local function opts_get(opts, snake, camel)
    if type(opts) ~= "table" or opts == json.null then return nil end
    local v = opts[snake]
    if v == nil then v = opts[camel] end
    return v
end

local function cap_override(v, fallback)
    if v == nil then return fallback end
    if v == json.null then return 0 end
    local n = v
    if type(v) == "string" then n = tonumber(v) end
    if is_finite_number(n) then
        local t = trunc(n)
        if t < 0 then t = 0 end
        return t
    end
    return fallback
end

local function wall_now_sec()
    local ms = nil
    if host and host.now_ms then
        local ok, v = pcall(host.now_ms)
        if ok and type(v) == "number" then ms = v end
    end
    if ms == nil then
        local ok2, v2 = pcall(function() return Svc.now_ms() end)
        if ok2 and type(v2) == "number" then ms = v2 end
    end
    if ms == nil then ms = 0 end
    return math.floor(ms / 1000)
end

local function is_array_value(v)
    if type(v) ~= "table" or v == json.null then return false end
    local mt = getmetatable(v)
    if mt == json.array_mt then return true end
    if mt == json.object_mt then return false end
    local count = 0
    for k in pairs(v) do
        if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then return false end
        count = count + 1
    end
    return count > 0
end

--- 纯逻辑生成安全整理计划（绝不触碰白名单之外或硬锁内的任何对象）。
function M.plan_cleanup(audit, policy, opts)
    if type(audit) ~= "table" or audit == json.null then audit = {} end
    local warnings = {}
    local notes = {
        "默认全空白名单：不在任何名单内的从者/种火/礼装一律 KEEP，绝不触碰。",
        "硬锁规则在代码层写死（4★/5★从者、800100玛修、5★种火、全部芙芙、4★/5★礼装、礼装经验卡、未识别ID）；0★安哥拉曼纽仅在显式授权后升满宝并在NP=5后按allow_burn_star0处理。",
        "实机执行变还/宝具强化时，必须在目标卡片上二次复核：高置信ID命中、未锁定、未编队/未装备、Lv.1 且保留份不动。",
    }

    local max_override = opts_get(opts, "max_per_run_override", "maxPerRunOverride")
    local np_override = opts_get(opts, "max_np_per_run_override", "maxNpPerRunOverride")
    local servant_cap = cap_override(max_override, policy.servants.max_per_run)
    local np_cap = cap_override(np_override, policy.servants.max_np_per_run)
    local ember_cap = cap_override(max_override, policy.embers.max_per_run)
    local equip_cap = cap_override(max_override, policy.equips.max_per_run)

    local scan_complete = nested_get(audit, "scan_complete")
    local checksums = nested_get(audit, "checksums")
    local held_ok = nested_get(scan_complete, "held_servants") == true
    if held_ok and type(checksums) == "table" and checksums.held_servants_copies_ok == false then
        held_ok = false
    end
    local held_stock = nested_get(audit, "held_stock")
    local exp_stock = nested_get(held_stock, "exp")
    local stock_ok = nested_get(exp_stock, "ok") == true
    if not held_ok then
        warnings[#warnings + 1] = "审计中所持从者段未完成或未通过校验和，禁止实机执行变还（仅允许 dry_run 审阅）"
    end
    if not stock_ok then
        warnings[#warnings + 1] = "审计中所持栏位种火矩阵未完成或不可用，所持种火计划仅覆盖已确认项"
    end

    -- ---------- 1. 从者 ----------
    local np_upgrade_allow = set_from_array(array_value(policy.servants.np_upgrade_allow_ids))
    local servant_allow = set_from_array(array_value(policy.servants.allow_ids))
    local never_touch_servants = set_from_array(M.HARD_LOCKED_NEVER_TOUCH_SERVANT_IDS)
    local servant_protected = set_from_array(M.HARD_LOCKED_SERVANT_IDS)
    for _, v in ipairs(array_value(policy.servants.protected_ids)) do set_add(servant_protected, v) end
    local keep_lv1_set = set_from_array(array_value(policy.servants.keep_lv1_ids))
    local servant_runtime_checks = {
        "match_id_high_conf", "unlocked", "not_in_party", "level_eq_1", "locked_np5_exists",
    }
    local np_runtime_checks = {
        "match_id_high_conf", "unlocked", "not_in_party", "level_eq_1", "np_target_le_5",
    }
    local keep_counts = type(policy.servants.keep_counts) == "table" and policy.servants.keep_counts or {}

    local servant_items = {}
    local serv_burn = 0
    local serv_feed_np = 0
    local serv_burn_after_np5_est = 0
    local serv_deferred = 0
    local serv_keep_entries = 0
    local total_prisms = 0

    for _, s in ipairs(array_value(audit.held_servants)) do
        if type(s) == "table" and s ~= json.null then
            local id = type(s.id) == "string" and s.id or ""
            local name = type(s.name) == "string" and s.name or ""
            local cls = type(s.class) == "string" and s.class or ""
            local rarity = -1
            if type(s.rarity) == "number" and is_finite_number(s.rarity) then
                rarity = trunc(s.rarity)
            end
            local copies = math.max(0, trunc_default(s.copies, 0))
            local score = type(s.match_score) == "number" and s.match_score or 0
            local has_custom_keep = keep_counts[id] ~= nil
            local reserve
            if has_custom_keep then
                reserve = math.max(1, trunc_default(keep_counts[id], 1))
            else
                reserve = 1 + (set_has(keep_lv1_set, id) and 1 or 0)
            end
            local np_known = s.detail_read == true and is_finite_number(s.np_level)
                and s.np_level >= 1 and s.np_level <= 5
            local np_val = nil
            if np_known then np_val = trunc(s.np_level) end

            local function push_keep(reason)
                serv_keep_entries = serv_keep_entries + 1
                servant_items[#servant_items + 1] = {
                    id = id,
                    name = name,
                    ["class"] = cls,
                    rarity = rarity,
                    copies = copies,
                    np_level = np_val,
                    reserve = reserve,
                    action = "KEEP",
                    count = 0,
                    estimated_burn_after_np5 = 0,
                    estimated_mana_prisms = 0,
                    reason = reason,
                    require_runtime_checks = {},
                }
            end

            if id == "" then
                push_keep("missing_id")
            elseif rarity < 0 or rarity >= 4 or (rarity == 0 and id ~= "1100100") then
                push_keep("hard_locked_rarity")
            elseif set_has(never_touch_servants, id) then
                push_keep("hard_locked_servant")
            else
                local can_feed_np = set_has(np_upgrade_allow, id)
                local can_burn_id = set_has(servant_allow, id)
                if not can_feed_np and not can_burn_id then
                    push_keep("not_in_allowlist")
                elseif score < policy.servants.min_match_score then
                    push_keep("low_confidence(" .. fixed3(score) .. ")")
                elseif copies <= 0 then
                    push_keep("zero_copies_in_scan")
                else
                    local is_protected_no_burn = set_has(servant_protected, id)
                    local burn_rarity_enabled
                    if rarity == 0 then
                        burn_rarity_enabled = policy.servants.allow_burn_star0
                    elseif rarity == 1 or rarity == 2 then
                        burn_rarity_enabled = policy.servants.allow_burn_star12
                    else
                        burn_rarity_enabled = policy.servants.allow_burn_star3
                    end
                    local burn_disabled_reason
                    if rarity == 0 then
                        burn_disabled_reason = "star0_burn_disabled"
                    elseif rarity == 1 or rarity == 2 then
                        burn_disabled_reason = "star12_burn_disabled"
                    else
                        burn_disabled_reason = "star3_burn_disabled"
                    end
                    local eligible_to_burn = can_burn_id and not is_protected_no_burn
                        and js_truthy(burn_rarity_enabled)

                    local handled = false
                    if can_feed_np then
                        if np_val == nil then
                            push_keep("np_unknown_need_detail")
                            handled = true
                        elseif np_val < 5 then
                            if copies <= reserve then
                                push_keep("reserve_copy(keep=" .. tostring(reserve) .. ")")
                            else
                                local feedable = copies - reserve
                                local wanted = math.min(feedable, 5 - np_val)
                                local np_remaining = math.max(0, np_cap - serv_feed_np)
                                local take_np = math.min(wanted, np_remaining)
                                local deferred_np = wanted - take_np
                                local est_burn_after_np5 = 0
                                if eligible_to_burn then
                                    est_burn_after_np5 = math.max(0, copies - reserve - wanted)
                                end
                                serv_burn_after_np5_est = serv_burn_after_np5_est + est_burn_after_np5
                                if take_np > 0 then
                                    serv_feed_np = serv_feed_np + take_np
                                    servant_items[#servant_items + 1] = {
                                        id = id,
                                        name = name,
                                        ["class"] = cls,
                                        rarity = rarity,
                                        copies = copies,
                                        np_level = np_val,
                                        reserve = reserve,
                                        action = "FEED_NP",
                                        count = take_np,
                                        estimated_burn_after_np5 = est_burn_after_np5,
                                        estimated_mana_prisms = 0,
                                        reason = "未满5宝(当前NP" .. tostring(np_val)
                                            .. ")，先升满宝（预留" .. tostring(reserve) .. "份不动）",
                                        require_runtime_checks = copy_array(np_runtime_checks),
                                    }
                                end
                                if deferred_np > 0 then
                                    serv_deferred = serv_deferred + deferred_np
                                    local deferred_est = 0
                                    if take_np == 0 then deferred_est = est_burn_after_np5 end
                                    servant_items[#servant_items + 1] = {
                                        id = id,
                                        name = name,
                                        ["class"] = cls,
                                        rarity = rarity,
                                        copies = copies,
                                        np_level = np_val,
                                        reserve = reserve,
                                        action = "DEFERRED_CAP",
                                        count = deferred_np,
                                        estimated_burn_after_np5 = deferred_est,
                                        estimated_mana_prisms = 0,
                                        reason = "超出单批宝具强化上限 max_np_per_run=" .. tostring(np_cap)
                                            .. "，留待下次",
                                        require_runtime_checks = copy_array(np_runtime_checks),
                                    }
                                end
                            end
                            handled = true
                        else
                            -- 已满 5 宝：仅当同时在 allow_ids 且满足变还条件才继续走 BURN
                            if not can_burn_id then
                                push_keep("already_np5_not_in_burn_allowlist")
                                handled = true
                            elseif is_protected_no_burn then
                                push_keep("protected_id_no_burn")
                                handled = true
                            elseif not js_truthy(burn_rarity_enabled) then
                                push_keep(burn_disabled_reason)
                                handled = true
                            end
                        end
                    else
                        -- 仅在 allow_ids（未授权自动升宝）
                        if is_protected_no_burn then
                            push_keep("protected_id_no_burn")
                            handled = true
                        elseif not js_truthy(burn_rarity_enabled) then
                            push_keep(burn_disabled_reason)
                            handled = true
                        elseif rarity == 0 or js_truthy(policy.servants.require_locked_np5) then
                            if np_val == nil then
                                push_keep("np_unknown_need_detail")
                                handled = true
                            elseif np_val < 5 then
                                if rarity == 0 then
                                    push_keep("star0_require_np5")
                                else
                                    push_keep("np_lt5_not_in_np_upgrade_allowlist")
                                end
                                handled = true
                            end
                        end
                    end

                    if not handled then
                        if copies <= reserve then
                            push_keep("reserve_copy(keep=" .. tostring(reserve) .. ")")
                        else
                            local excess = copies - reserve
                            local remaining = math.max(0, servant_cap - serv_burn)
                            local take = math.min(excess, remaining)
                            local deferred = excess - take
                            local prism_each = rarity == 3 and 3 or 0
                            local burn_reason
                            if rarity == 0 then
                                burn_reason = "白名单 0★ 满宝多余副本（保留" .. tostring(reserve) .. "份）"
                            elseif has_custom_keep then
                                burn_reason = "白名单多余副本（保留" .. tostring(reserve) .. "份）"
                            elseif set_has(keep_lv1_set, id) then
                                burn_reason = "白名单多余副本（保留1个NP5+1个Lv1）"
                            else
                                burn_reason = "白名单多余副本（保留1个NP5图鉴）"
                            end
                            if take > 0 then
                                serv_burn = serv_burn + take
                                total_prisms = total_prisms + take * prism_each
                                servant_items[#servant_items + 1] = {
                                    id = id,
                                    name = name,
                                    ["class"] = cls,
                                    rarity = rarity,
                                    copies = copies,
                                    np_level = np_val,
                                    reserve = reserve,
                                    action = "BURN",
                                    count = take,
                                    estimated_burn_after_np5 = 0,
                                    estimated_mana_prisms = take * prism_each,
                                    reason = burn_reason,
                                    require_runtime_checks = copy_array(servant_runtime_checks),
                                }
                            end
                            if deferred > 0 then
                                serv_deferred = serv_deferred + deferred
                                servant_items[#servant_items + 1] = {
                                    id = id,
                                    name = name,
                                    ["class"] = cls,
                                    rarity = rarity,
                                    copies = copies,
                                    np_level = np_val,
                                    reserve = reserve,
                                    action = "DEFERRED_CAP",
                                    count = deferred,
                                    estimated_burn_after_np5 = 0,
                                    estimated_mana_prisms = 0,
                                    reason = "超出单批上限 max_per_run=" .. tostring(servant_cap)
                                        .. "，留待下次",
                                    require_runtime_checks = copy_array(servant_runtime_checks),
                                }
                            end
                        end
                    end
                end
            end
        end
    end

    -- ---------- 2. 狗粮/种火 & 芙芙 ----------
    local ember_allow_rarities = {}
    for _, r in ipairs(array_value(policy.embers.allow_burn_rarities)) do
        if type(r) == "number" and r >= 1 and r <= 4 then ember_allow_rarities[r] = true end
    end
    local star4_class_allow = set_from_array(array_value(policy.embers.allow_burn_star4_classes))
    local ember_items = {}
    local emb_burn = 0
    local emb_deferred = 0

    local exp_rows = nested_get(exp_stock, "rows")
    if is_array_value(exp_rows) and #exp_rows == 8 then
        -- 矩阵列序：col 0=5★, 1=4★, 2=3★, 3=2★, 4=1★
        for r_idx = 1, 8 do
            local row = exp_rows[r_idx]
            if is_array_value(row) and #row == 5 then
                local cls_name = M.EMBER_CLASS_NAMES[r_idx]
                for c_idx = 1, 5 do
                    local count = math.max(0, trunc_default(row[c_idx], 0))
                    if count ~= 0 then
                        local rarity = 6 - c_idx
                        if rarity == 5 then
                            ember_items[#ember_items + 1] = {
                                location = "held",
                                class_name = cls_name,
                                rarity = rarity,
                                count_available = count,
                                action = "KEEP",
                                count = 0,
                                estimated_mana_prisms = 0,
                                reason = "hard_locked_star5_ember",
                            }
                        elseif not ember_allow_rarities[rarity] then
                            ember_items[#ember_items + 1] = {
                                location = "held",
                                class_name = cls_name,
                                rarity = rarity,
                                count_available = count,
                                action = "KEEP",
                                count = 0,
                                estimated_mana_prisms = 0,
                                reason = "not_in_allowlist",
                            }
                        elseif rarity == 4 and not set_has(star4_class_allow, cls_name) then
                            ember_items[#ember_items + 1] = {
                                location = "held",
                                class_name = cls_name,
                                rarity = rarity,
                                count_available = count,
                                action = "KEEP",
                                count = 0,
                                estimated_mana_prisms = 0,
                                reason = "star4_class_not_in_allowlist",
                            }
                        else
                            local remaining = math.max(0, ember_cap - emb_burn)
                            local take = math.min(count, remaining)
                            local deferred = count - take
                            local prism_each = rarity >= 3 and 1 or 0
                            if take > 0 then
                                emb_burn = emb_burn + take
                                total_prisms = total_prisms + take * prism_each
                                ember_items[#ember_items + 1] = {
                                    location = "held",
                                    class_name = cls_name,
                                    rarity = rarity,
                                    count_available = count,
                                    action = "BURN",
                                    count = take,
                                    estimated_mana_prisms = take * prism_each,
                                    reason = "白名单允许星级" .. (rarity == 4 and "与职阶" or "") .. "种火",
                                }
                            end
                            if deferred > 0 then
                                emb_deferred = emb_deferred + deferred
                                ember_items[#ember_items + 1] = {
                                    location = "held",
                                    class_name = cls_name,
                                    rarity = rarity,
                                    count_available = count,
                                    action = "DEFERRED_CAP",
                                    count = deferred,
                                    estimated_mana_prisms = 0,
                                    reason = "超出单批上限 max_per_run=" .. tostring(ember_cap) .. "，留待下次",
                                }
                            end
                        end
                    end
                end
            end
        end
    end
    local archive_embers_total = nested_get(audit, "archive_embers_total")
    if num_or(archive_embers_total, 0) > 0 then
        ember_items[#ember_items + 1] = {
            location = "archive",
            class_name = "all",
            rarity = 0,
            count_available = trunc_default(archive_embers_total, 0),
            action = "REVIEW_ARCHIVE",
            count = 0,
            estimated_mana_prisms = 0,
            reason = "保管室种火未按星级拆分，禁卖；需实机按星级筛选核实后再处理",
        }
    end
    local atk_fou_total = num_or(nested_get(nested_get(held_stock, "atk_fou"), "total"), 0)
    local hp_fou_total = num_or(nested_get(nested_get(held_stock, "hp_fou"), "total"), 0)
    if atk_fou_total + hp_fou_total > 0 then
        notes[#notes + 1] = "所持芙芙（ATK=" .. tostring(atk_fou_total) .. " / HP=" .. tostring(hp_fou_total)
            .. "）全部硬锁禁卖；建议优先喂给未满1000/1000主力腾出所持格"
    end

    -- ---------- 3. 概念礼装 ----------
    local ce_burn_allow = set_from_array(array_value(policy.equips.allow_burn_star3_ids))
    local ce_bomb_allow = set_from_array(array_value(policy.equips.allow_bomb_star12_ids))
    local ce_protected_ids = set_from_array(M.DEFAULT_PROTECTED_CE_IDS)
    for _, v in ipairs(array_value(policy.equips.protected_ids)) do set_add(ce_protected_ids, v) end
    local ce_protected_names = set_from_array(M.DEFAULT_PROTECTED_CE_NAMES)
    for _, v in ipairs(array_value(policy.equips.protected_names)) do set_add(ce_protected_names, v) end
    local ce_never_set = set_from_array(M.HARD_NEVER_BURN_CE_TAGS)
    for _, v in ipairs(array_value(policy.equips.never_burn_tags)) do set_add(ce_never_set, v) end
    local ce_never_tags = set_to_array(ce_never_set)
    local ce_runtime_checks = {
        "match_id_high_conf", "unlocked", "unequipped", "level_eq_1", "locked_mlb_exists",
    }
    local bomb_runtime_checks = {
        "match_id_high_conf", "unlocked", "unequipped", "level_eq_1",
    }

    local equip_items = {}
    local eq_burn = 0
    local eq_bomb = 0
    local eq_review_mlb = 0
    local eq_deferred = 0

    for _, c in ipairs(array_value(audit.held_equips)) do
        if type(c) == "table" and c ~= json.null then
            local id = type(c.id) == "string" and c.id or ""
            local name = type(c.name) == "string" and c.name or ""
            local rarity = 0
            if type(c.rarity) == "number" and is_finite_number(c.rarity) then
                rarity = trunc(c.rarity)
            elseif type(c.rarity) == "number" and c.rarity ~= c.rarity then
                rarity = c.rarity
            end
            local copies = math.max(0, trunc_default(c.copies, 0))
            local score = type(c.match_score) == "number" and c.match_score or 0
            local reserve = policy.equips.reserve_mlb_copies

            local function push_keep(reason)
                equip_items[#equip_items + 1] = {
                    id = id,
                    name = name,
                    rarity = rarity,
                    copies = copies,
                    reserve = reserve,
                    action = "KEEP",
                    count = 0,
                    estimated_mana_prisms = 0,
                    reason = reason,
                    require_runtime_checks = {},
                }
            end

            if id == "" then
                push_keep("missing_id")
            elseif id:sub(1, 10) == "equip_exp_" then
                push_keep("hard_locked_equip_exp")
            elseif rarity <= 0 or rarity >= 4 then
                push_keep("hard_locked_rarity")
            elseif set_has(ce_protected_ids, id) or (name ~= "" and set_has(ce_protected_names, name)) then
                push_keep("protected_ce")
            elseif has_protected_tag(c.filter_tag, ce_never_tags) ~= nil then
                push_keep("protected_tag(" .. tostring(has_protected_tag(c.filter_tag, ce_never_tags)) .. ")")
            elseif score < policy.equips.min_match_score then
                push_keep("low_confidence(" .. fixed3(score) .. ")")
            elseif copies <= 0 then
                push_keep("zero_copies_in_scan")
            elseif rarity == 1 or rarity == 2 then
                if not set_has(ce_bomb_allow, id) then
                    push_keep("not_in_allowlist")
                elseif copies <= reserve then
                    push_keep("reserve_copy(keep=" .. tostring(reserve) .. ")")
                else
                    local take = copies - reserve
                    eq_bomb = eq_bomb + take
                    equip_items[#equip_items + 1] = {
                        id = id,
                        name = name,
                        rarity = rarity,
                        copies = copies,
                        reserve = reserve,
                        action = "BOMB",
                        count = take,
                        estimated_mana_prisms = 0,
                        reason = "白名单 1~2★ 礼装：留底后其余建议搓丸子（不卖）",
                        require_runtime_checks = copy_array(bomb_runtime_checks),
                    }
                end
            elseif not set_has(ce_burn_allow, id) then
                -- 3★ 礼装：必须在 allow_burn_star3_ids 白名单内才允许变还
                push_keep("not_in_allowlist")
            elseif copies <= reserve then
                push_keep("reserve_copy(keep=" .. tostring(reserve) .. ")")
            elseif js_truthy(policy.equips.require_locked_mlb) and copies < reserve * 5 + 1 then
                -- 审计暂不含满破信息：若 require_locked_mlb=true，至少需 5*reserve+1 张才可确定能凑满破留底
                eq_review_mlb = eq_review_mlb + 1
                equip_items[#equip_items + 1] = {
                    id = id,
                    name = name,
                    rarity = rarity,
                    copies = copies,
                    reserve = reserve,
                    action = "REVIEW_MLB",
                    count = 0,
                    estimated_mana_prisms = 0,
                    reason = "审计未读满破状态且副本数(" .. tostring(copies)
                        .. ")不足以保证留满破；需实机确认已锁满破后再变还",
                    require_runtime_checks = copy_array(ce_runtime_checks),
                }
            else
                local excess
                if js_truthy(policy.equips.require_locked_mlb) then
                    excess = copies - reserve * 5
                else
                    excess = copies - reserve
                end
                local remaining = math.max(0, equip_cap - eq_burn)
                local take = math.min(excess, remaining)
                local deferred = excess - take
                if take > 0 then
                    eq_burn = eq_burn + take
                    total_prisms = total_prisms + take
                    equip_items[#equip_items + 1] = {
                        id = id,
                        name = name,
                        rarity = rarity,
                        copies = copies,
                        reserve = reserve,
                        action = "BURN",
                        count = take,
                        estimated_mana_prisms = take,
                        reason = "白名单多余常驻 3★ 礼装",
                        require_runtime_checks = copy_array(ce_runtime_checks),
                    }
                end
                if deferred > 0 then
                    eq_deferred = eq_deferred + deferred
                    equip_items[#equip_items + 1] = {
                        id = id,
                        name = name,
                        rarity = rarity,
                        copies = copies,
                        reserve = reserve,
                        action = "DEFERRED_CAP",
                        count = deferred,
                        estimated_mana_prisms = 0,
                        reason = "超出单批上限 max_per_run=" .. tostring(equip_cap) .. "，留待下次",
                        require_runtime_checks = copy_array(ce_runtime_checks),
                    }
                end
            end
        end
    end

    local now_epoch = opts_get(opts, "now_epoch", "nowEpoch")
    local generated_at_epoch
    if now_epoch == nil or now_epoch == json.null then
        generated_at_epoch = wall_now_sec()
    else
        generated_at_epoch = now_epoch
    end
    local audit_gen = audit.generated_at_epoch
    local audit_generated_at_epoch = nil
    if type(audit_gen) == "number" then audit_generated_at_epoch = audit_gen end

    return {
        schema_version = 1,
        kind = "cleanup_plan",
        mode = "dry_run",
        executable = held_ok and stock_ok and (#warnings == 0),
        generated_at_epoch = generated_at_epoch,
        audit_generated_at_epoch = audit_generated_at_epoch,
        warnings = warnings,
        summary = {
            servants_burn = serv_burn,
            servants_feed_np = serv_feed_np,
            servants_burn_after_np5_est = serv_burn_after_np5_est,
            servants_deferred_cap = serv_deferred,
            servants_keep_entries = serv_keep_entries,
            embers_burn = emb_burn,
            embers_deferred_cap = emb_deferred,
            equips_burn = eq_burn,
            equips_bomb = eq_bomb,
            equips_review_mlb = eq_review_mlb,
            equips_deferred_cap = eq_deferred,
            estimated_slots_freed_held_servant_tab = serv_burn + serv_feed_np + emb_burn,
            estimated_slots_freed_held_equip_tab = eq_burn + eq_bomb,
            estimated_mana_prisms = total_prisms,
        },
        servants = servant_items,
        embers = ember_items,
        equips = equip_items,
        notes = notes,
    }
end

return M
