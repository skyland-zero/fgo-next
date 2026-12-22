-- FGO 国服导航离线表 Lua 查询封装（平移 flows/_shared/nav_data.ts）。
-- 仅依赖只读 native 查询 `fgo.nav-query`；运行期在流程内做轻量缓存避免重复 IPC。

local host = require("shared.host")
local json = require("shared.json")
local util = require("shared.util")

local M = {}

M.WF_UNRELEASED_CN = 1
M.WF_HAS_2D_MAP = 2
M.WF_BLANK_EARTH = 4
M.WF_HAS_FREE_QUEST = 8
M.WF_IS_EVENT = 16
M.WF_MAIN_SCENARIO = 32

M.SF_BLANK_EARTH = 1
M.SF_GEO_DEG1000 = 2
M.SF_DUP_NAME_ON_MAP = 4

M.QF_RAID = 1
M.QF_NO_CONTINUE = 2
M.QF_HIGH_DIFF = 4
M.QF_GRAND = 8

local war_cache = {}
local quest_cache = {}

local function is_null(v)
    return v == nil or v == json.null
end

local function is_table(v)
    return type(v) == "table" and v ~= json.null
end

local function call_nav_query(args)
    local ok, res, err = pcall(host.call_native, "fgo.nav-query", args)
    if not ok then
        host.log("warn", "nav_data: fgo.nav-query 失败: " .. tostring(res))
        return nil
    end
    if err then
        host.log("warn", "nav_data: fgo.nav-query 失败: " .. tostring(err))
        return nil
    end
    if not is_table(res) then return nil end
    return res
end

function M.clear_nav_cache()
    war_cache = {}
    quest_cache = {}
end

function M.get_nav_stats()
    local res = call_nav_query({ op = "stats" })
    if not res then return { loaded = false, error = "CallFailed" } end
    return {
        loaded = res.loaded == true,
        path = type(res.path) == "string" and res.path or nil,
        fileSize = type(res.fileSize) == "number" and res.fileSize or nil,
        wars = type(res.wars) == "number" and res.wars or nil,
        maps = type(res.maps) == "number" and res.maps or nil,
        spots = type(res.spots) == "number" and res.spots or nil,
        quests = type(res.quests) == "number" and res.quests or nil,
        roads = type(res.roads) == "number" and res.roads or nil,
        strings = type(res.strings) == "number" and res.strings or nil,
        error = type(res.error) == "string" and res.error or nil,
    }
end

function M.list_nav_wars(opts)
    opts = opts or {}
    local offset = opts.offset ~= nil and opts.offset or 0
    local limit = opts.limit ~= nil and opts.limit or 120
    local res = call_nav_query({
        op = "list_wars",
        onlyFree = opts.only_free == true,
        onlyMain = opts.only_main == true,
        offset = offset,
        limit = limit,
    })
    if not res or res.found ~= true or not is_table(res.wars) then
        return { total = 0, wars = {}, truncated = false }
    end
    return {
        total = type(res.total) == "number" and res.total or #res.wars,
        wars = res.wars,
        truncated = res.truncated == true,
    }
end

--- 查询单个 war（自动支持 mapId 过滤和按 offset/limit 规避 64KB 响应上限）。
function M.get_nav_war(war_id, opts)
    opts = opts or {}
    local map_id = opts.map_id
    local include_quests = opts.include_quests == true
    local include_roads = opts.include_roads == true
    local offset = opts.offset ~= nil and opts.offset or 0
    local limit = opts.limit ~= nil and opts.limit or 160
    local key = tostring(war_id)
        .. ":" .. (map_id ~= nil and tostring(map_id) or "")
        .. ":" .. (include_quests and "1" or "0")
        .. ":" .. (include_roads and "1" or "0")
        .. ":" .. tostring(offset)
        .. ":" .. tostring(limit)
    local cached = war_cache[key]
    if cached then return cached end
    local res = call_nav_query({
        op = "war",
        warId = war_id,
        mapId = map_id,
        includeQuests = include_quests,
        includeRoads = include_roads,
        offset = offset,
        limit = limit,
    })
    if not res then return nil end
    if res.found == true then war_cache[key] = res end
    return res
end

--- 拉取某个 war（可限 mapId）的全部 spots（自动翻页）。
function M.get_all_war_spots(war_id, map_id)
    local spots = {}
    local war = nil
    local maps = {}
    local offset = 0
    for _ = 0, 15 do
        local res = M.get_nav_war(war_id, {
            map_id = map_id,
            include_quests = false,
            offset = offset,
            limit = 160,
        })
        if not res or res.found ~= true or not res.war then return nil end
        war = res.war
        maps = is_table(res.maps) and res.maps or {}
        local batch = is_table(res.spots) and res.spots or {}
        if #batch == 0 then break end
        for _, s in ipairs(batch) do
            spots[#spots + 1] = s
        end
        if res.truncated ~= true then break end
        offset = offset + #batch
    end
    if not war then return nil end
    return { war = war, maps = maps, spots = spots }
end

function M.get_nav_spot(war_id, spot_id)
    local res = call_nav_query({ op = "spot", warId = war_id, spotId = spot_id })
    if not res or res.found ~= true or not res.spot then return nil end
    return res.spot
end

function M.find_nav_spots_by_name(war_id, name, map_id, include_quests)
    if include_quests == nil then include_quests = true end
    local res = call_nav_query({
        op = "find_spots",
        warId = war_id,
        name = util.trim(tostring(name or "")),
        mapId = map_id,
        includeQuests = include_quests,
    })
    if not res or res.found ~= true or not is_table(res.spots) then return {} end
    return res.spots
end

function M.get_nav_quest(quest_id)
    local cached = quest_cache[quest_id]
    if cached then return cached end
    local res = call_nav_query({ op = "quest", questId = quest_id })
    if not res then return nil end
    if res.found == true then quest_cache[quest_id] = res end
    return res
end

--- 获取地点用于界面匹配的所有名称（主名 + spotAdds 改名别名）。
function M.get_spot_display_names(spot)
    local out = {}
    if not is_table(spot) then return out end
    if type(spot.name) == "string" and spot.name ~= "" then
        out[#out + 1] = spot.name
    end
    local aliases = spot.aliases
    if is_table(aliases) then
        for _, al in ipairs(aliases) do
            if type(al) == "string" and al ~= "" then
                local exists = false
                for _, v in ipairs(out) do
                    if v == al then
                        exists = true
                        break
                    end
                end
                if not exists then out[#out + 1] = al end
            end
        end
    end
    return out
end

local function decode_utf8(s, i)
    local len = #s
    local b1 = string.byte(s, i)
    if b1 < 0x80 then return b1, 1 end
    if b1 >= 0xC2 and b1 <= 0xDF and i + 1 <= len then
        local b2 = string.byte(s, i + 1)
        return (b1 - 0xC0) * 0x40 + (b2 - 0x80), 2
    end
    if b1 >= 0xE0 and b1 <= 0xEF and i + 2 <= len then
        local b2, b3 = string.byte(s, i + 1, i + 2)
        return (b1 - 0xE0) * 0x1000 + (b2 - 0x80) * 0x40 + (b3 - 0x80), 3
    end
    if b1 >= 0xF0 and b1 <= 0xF7 and i + 3 <= len then
        local b2, b3, b4 = string.byte(s, i + 1, i + 3)
        return (b1 - 0xF0) * 0x40000 + (b2 - 0x80) * 0x1000 + (b3 - 0x80) * 0x40 + (b4 - 0x80), 4
    end
    return b1, 1
end

local function is_js_space(cp)
    if cp >= 0x09 and cp <= 0x0D then return true end
    if cp == 0x20 or cp == 0xA0 or cp == 0x1680 or cp == 0xFEFF then return true end
    if cp >= 0x2000 and cp <= 0x200A then return true end
    if cp == 0x2028 or cp == 0x2029 or cp == 0x202F or cp == 0x205F or cp == 0x3000 then return true end
    return false
end

local function is_dash_cp(cp)
    return cp == 0xFF0D or cp == 0x2014 or cp == 0x2013 or cp == 0x2010 or cp == 0x2011
end

local function ascii_upper(s)
    local out = {}
    for i = 1, #s do
        local b = string.byte(s, i)
        if b >= 97 and b <= 122 then
            out[#out + 1] = string.char(b - 32)
        else
            out[#out + 1] = string.char(b)
        end
    end
    return table.concat(out)
end

--- 归一地点文本（全角字母数字与连字符统一为 ASCII，去空白，ASCII 转大写）。
function M.normalize_spot_label(raw)
    local s = tostring(raw or "")
    local parts = {}
    local i = 1
    local n = #s
    while i <= n do
        local cp, blen = decode_utf8(s, i)
        if is_js_space(cp) then
            -- drop whitespace
        elseif cp >= 0xFF01 and cp <= 0xFF5E then
            parts[#parts + 1] = string.char(cp - 0xFEE0)
        elseif is_dash_cp(cp) then
            parts[#parts + 1] = "-"
        else
            parts[#parts + 1] = string.sub(s, i, i + blen - 1)
        end
        i = i + blen
    end
    return ascii_upper(table.concat(parts))
end

return M
