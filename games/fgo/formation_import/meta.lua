-- 任务元数据（构建期 → dist/formation_import.json，字段兼容原 flow.json DTO）。

return {
    id = "formation_import",
    name = "读取游戏编队（Lua）",
    description = "Lua 驱动的只读编队导入：在编队确认/编辑页逐栏切换 1..10 栏、识别助战位并调用只读查询 fgo.formation-read-slots 识别从者与礼装，校验去重后原子写入 formations.json；不修改游戏内编队、不消耗 AP。",
    group = "其他",
    phase = "Lua",
    hint = "只读读取游戏内 1..10 编队并写入 formations.json；不修改游戏编队、不消耗 AP。",
    data = { "formations.json" },
    templates = { "bond_fill/", "formation/", "battle/slot_select_text", "teamindex" },
    native_tasks = { "fgo.formation-read-slots" },
    options = {},
}
