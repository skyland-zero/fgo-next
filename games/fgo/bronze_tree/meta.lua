-- 任务元数据（构建期 → dist/bronze_tree.json，字段兼容原 flow.json DTO）。

return {
    id = "bronze_tree",
    name = "种树存体力（Lua）",
    description = "从主界面打开体力回复页，将剩余自然 AP 全部兑换为青铜果实。0 个可换幂等跳过；确认弹窗严格核验青铜果实专属标题，防误耗圣晶石/苹果。",
    group = "日常行为",
    phase = "Lua",
    hint = "只把剩余自然 AP 兑换为青铜果实，0 个可换幂等跳过；确认弹窗严格校验青铜果实标题，防误耗圣晶石/苹果。",
    templates = { "tree/", "menu", "menu_cn", "后退按钮", "enhance/", "settle/", "popup/", "battle/是", "cross", "lottery/draw100_help_close_cn", "networkerror" },
    ocr = true,
    options = {
        {
            key = "dry_run",
            label = "仅探测不兑换",
            type = "bool",
            default = "false",
            help = "仅探测可兑换的剩余自然 AP/青铜果实数量并输出计划，不实际兑换。",
            section = "兑换设置",
        },
    },
}
