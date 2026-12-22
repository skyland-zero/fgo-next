-- FGO 选关导航特例覆写表与 Atlas <-> 既有 atlas 底图绑定（平移 flows/_shared/special_nav.ts）。
-- 全部以 Atlas warId / spotId 为主键；静态数据按原表逐项保留。

local M = {}

M.ATLAS_MAP_BINDINGS = {
    [100] = { atlas_key = "1-0", map_id = 100, sx = 1.2504, ox = -77.7, sy = 1.2378, oy = -81.8 },
    [101] = { atlas_key = "1-1", map_id = 101, sx = 1.2452, ox = -75.1, sy = 1.2375, oy = -84.0 },
    [102] = { atlas_key = "1-2", map_id = 102, sx = 1.2471, ox = -77.1, sy = 1.2421, oy = -82.9 },
    [103] = { atlas_key = "1-3", map_id = 103, sx = 1.2515, ox = -83.8, sy = 1.2443, oy = -87.6 },
    [104] = { atlas_key = "1-4", map_id = 104, sx = 1.2491, ox = -77.9, sy = 1.2477, oy = -105.1 },
    [105] = { atlas_key = "1-5", map_id = 105, sx = 1.2525, ox = -82.1, sy = 1.2566, oy = -95.8 },
    [106] = { atlas_key = "1-6", map_id = 106, sx = 1.2491, ox = -79.0, sy = 1.2438, oy = -84.6 },
    [107] = { atlas_key = "1-7", map_id = 107, sx = 1.2519, ox = -80.3, sy = 1.2569, oy = -92.1 },
    [201] = { atlas_key = "2-0", map_id = 201, sx = 1.2525, ox = -82.2, sy = 1.2726, oy = -115.4 },
    [202] = { atlas_key = "2-1", map_id = 20201, sx = 1.2493, ox = -78.8, sy = 1.2518, oy = -90.3 },
    [203] = { atlas_key = "2-2", map_id = 20301, sx = 1.2495, ox = -78.3, sy = 1.2423, oy = -81.3 },
    [204] = { atlas_key = "2-3", map_id = 20401, sx = 1.2506, ox = -79.0, sy = 1.2496, oy = -84.9 },
    [301] = { atlas_key = "3-0", map_id = 301, sx = 1.2498, ox = -79.1, sy = 1.2569, oy = -89.0 },
    [302] = { atlas_key = "3-1", map_id = 30201, sx = 1.2520, ox = -81.7, sy = 1.2675, oy = -100.1 },
    [303] = { atlas_key = "3-2", map_id = 30301, sx = 1.2471, ox = -75.9, sy = 1.2601, oy = -90.1 },
    [304] = { atlas_key = "3-3", map_id = 30401, sx = 1.2525, ox = -82.5, sy = 1.2447, oy = -78.4 },
    [305] = { atlas_key = "3-4", map_id = 30501, sx = 1.2528, ox = -82.1, sy = 1.2596, oy = -109.2 },
    [306] = { atlas_key = "3-5", map_id = 30601, sx = 1.2497, ox = -79.0, sy = 1.2435, oy = -85.7 },
    [307] = { atlas_key = "4-0", map_id = 30702, sx = 1.2512, ox = -81.1, sy = 1.2564, oy = -87.0 },
    [308] = { atlas_key = "3-6", map_id = 30801, sx = 1.2505, ox = -80.8, sy = 1.2532, oy = -86.5 },
    [310] = { atlas_key = "4-1", map_id = 31001, sx = 1.2523, ox = -81.6, sy = 1.2556, oy = -90.9 },
    [402] = { atlas_key = "5-1", map_id = 402, sx = 1.2482, ox = -77.3, sy = 1.2622, oy = -148.0 },
}

-- 反向索引：atlasKey（如 "1-0"）→ Atlas warId（如 100）。
local atlas_key_to_war_id = {}
for war_id, binding in pairs(M.ATLAS_MAP_BINDINGS) do
    atlas_key_to_war_id[binding.atlas_key] = tonumber(war_id) or war_id
end
atlas_key_to_war_id["3-7"] = 311
atlas_key_to_war_id["5"] = 401
M.ATLAS_KEY_TO_WAR_ID = atlas_key_to_war_id

-- 无 atlas/*.png 底图但已有 map/entrance/<key>.png 入口模板的章节。
M.CHAPTER_ENTRANCE_KEYS = {
    [311] = "3-7",
    [401] = "5",
}

-- 无 atlas 底图但需要按常规像素比例拖图时的默认倍率。
M.DEFAULT_ATLAS_TO_SCREEN_SCALE = 1.25

-- LB7（war 311）右侧 9 层电梯按钮几何。
M.MICTLAN_ELEVATOR = {
    right_bar_min_x = 1088,
    tap_x = 1215,
    tap_y = function(layer)
        return 560 - 54 * (layer - 1)
    end,
}

-- LB7（war 311）Free 本所在层映射（主键 = Atlas spotId）。
M.MICTLAN_SPOT_LAYERS = {
    [31102] = { layer = 1 },
    [31104] = { layer = 1 },
    [31105] = { layer = 1 },
    [31106] = { layer = 2 },
    [31108] = { layer = 3 },
    [31109] = { layer = 3, x = 638, y = 360 },
    [31111] = { layer = 3 },
    [31115] = { layer = 3, x = 923, y = 376 },
    [31112] = { layer = 4 },
    [31116] = { layer = 5 },
    [31114] = { layer = 5 },
    [31169] = { layer = 5 },
    [31117] = { layer = 6 },
    [31119] = { layer = 7 },
    [31124] = { layer = 8 },
    [31125] = { layer = 9 },
}

-- 白纸化地球（war 401）地标与落点覆写（主键 = Atlas spotId）；未实机确认前不猜测填入。
M.ORDEAL_SPOT_OVERRIDES = {}

-- 特殊章节路由模式覆盖（未列出且非 401/311 的默认走 "map"）。
M.SPECIAL_WAR_MODES = {
    [311] = "mictlan",
    [401] = "ordeal",
    [9088] = "list_only",
    [9136] = "list_only",
    [9145] = "list_only",
    [8354] = "list",
    [9999] = "list",
    [8395] = "list",
    [8396] = "list",
    [8398] = "list",
    [8399] = "list",
    [8401] = "list",
    [8402] = "list",
    [8403] = "list",
    [8404] = "list",
    [8405] = "list",
    [8406] = "list",
    [8407] = "list",
}

-- 国服终端菜单归属例外。
M.WAR_ENTRY_OVERRIDES = {
    [100] = { "record1" },
    [101] = { "record1" },
    [102] = { "record1" },
    [103] = { "record1" },
    [104] = { "record1" },
    [105] = { "record1" },
    [106] = { "record1" },
    [107] = { "record1" },
    [108] = { "record1" },
    [201] = { "record1_5" },
    [202] = { "record1_5" },
    [203] = { "record1_5" },
    [204] = { "record1_5" },
    [307] = { "interlude" },
    [310] = { "interlude" },
    [301] = { "terminal" },
    [302] = { "terminal" },
    [303] = { "terminal" },
    [304] = { "terminal" },
    [305] = { "terminal" },
    [306] = { "terminal" },
    [308] = { "terminal" },
    [311] = { "terminal" },
    [402] = { "terminal" },
    [403] = { "terminal" },
    [404] = { "terminal" },
    [405] = { "terminal" },
    [406] = { "ordeal_call" },
    [407] = { "ordeal_call" },
}

function M.resolve_war_nav_mode(war_id, parent_war_id, has_2d_map)
    local override = M.SPECIAL_WAR_MODES[war_id]
    if override then return override end
    if war_id >= 8395 and war_id <= 8407 then return "list" end
    if has_2d_map == false and parent_war_id == 0 then return "list" end
    return "map"
end

function M.resolve_war_entry_path(war_id, parent_war_id)
    if parent_war_id == nil then parent_war_id = 0 end
    local override = M.WAR_ENTRY_OVERRIDES[war_id]
    if override then return override end
    if parent_war_id == 401 then return { "ordeal_call" } end
    return { "terminal" }
end

--- 将 Atlas (x, y) 转换为既有 FGO-py atlas 像素坐标系。
function M.atlas_to_place_coord(binding, atlas_x, atlas_y)
    return {
        x = binding.sx * atlas_x + binding.ox,
        y = binding.sy * atlas_y + binding.oy,
    }
end

return M
