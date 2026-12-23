-- 任务元数据（构建期 → dist/bond_fill.json，字段兼容原 flow.json DTO）。

return {
    id = "bond_fill",
    name = "自动补齐礼装（Lua）",
    description = "Lua 驱动的当前编队羁绊/礼装补齐（替代 native bond-fill）：在编队确认页进入编辑页，调用只读查询 fgo.formation-read-slots(slot_empty_only) / fgo.servant-locate / fgo.equip-locate 仅填充真正空槽，复核 COST 后提交，失败时安全放弃不提交。",
    group = "其他",
    phase = "Lua",
    hint = "只填空从者/礼装位，已有人选不替换（除非显式 replace_existing）；依赖本地从者礼装库。",
    data = {
        "servant_inventory.json",
        "servant_details.json",
        "servant_inventory_equips.json",
    },
    templates = {
        "bond_fill/",
        "inventory/",
        "giftbox/",
        "EquipFaces/礼装类别筛选项/",
        "scrollbar/",
        "summon/back",
    },
    native_tasks = {
        "fgo.formation-read-slots",
        "fgo.servant-locate",
        "fgo.equip-locate",
    },
    ocr = true,
    options = {
        {
            key = "replace_existing",
            label = "允许卸下并重配已有礼装",
            type = "bool",
            default = "false",
            help = "是否允许卸下并重新配置已装备的礼装；默认关闭只填空位。",
            section = "补齐设置",
        },
        {
            key = "max_fills",
            label = "最多补入空位数",
            type = "number",
            default = "5",
            help = "最多补入的空从者/礼装位数量。",
            section = "补齐设置",
        },
        {
            key = "inventory_file",
            label = "本地从者库存文件",
            type = "text",
            default = "servant_inventory.json",
            help = "本地从者/礼装库存 JSON 文件名（默认 servant_inventory.json）。",
            section = "补齐设置",
        },
    },
}
