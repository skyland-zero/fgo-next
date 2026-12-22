-- 任务元数据（单一真源；构建期 → dist/lottery.json，字段兼容原 flow.json DTO）。

return {
    id = "lottery",
    name = "无限池 / 活动奖池（Lua）",
    description = "Lua 驱动的活动奖池连抽流程（替代 native lottery / infinity-pool）：mode=single_pool 为手动进池后单箱连抽，mode=infinity_pool 为自动进池 + 抽空重置 + 多箱循环。仅活动池抽奖，不含概念礼装强化（搓丸子见 craft_essence 骨架）。亮像素门控走宿主 count_pixels；满盒安全停机（不自动领/卖）。",
    group = "日常行为",
    phase = "Lua",
    hint = "仅负责活动奖池抽奖（不含概念礼装强化）；需先按 mode 停在活动奖池或活动报酬界面，满盒安全停机。",
    templates = { "lottery/", "menu", "menu_cn", "后退按钮", "enhance/", "networkerror" },
    ocr = true,
    options = {
        {
            key = "mode",
            label = "模式",
            type = "select",
            default = "single_pool",
            choices = { "single_pool", "infinity_pool" },
            help = "抽奖模式：single_pool=手动进入奖池后单箱连抽；infinity_pool=自动进池+抽空重置+多箱循环。",
            section = "抽奖设置",
            choice_titles = { "single_pool · 手动进池单箱连抽", "infinity_pool · 自动进池多箱循环" },
        },
        {
            key = "max_taps",
            label = "单箱最多点击次数",
            type = "number",
            default = "20000",
            help = "单箱最多点击次数上限；达到后安全停止。",
            section = "抽奖设置",
            advanced = true,
        },
        {
            key = "max_rounds",
            label = "最多重置箱数(0=抽空为止)",
            type = "number",
            default = "0",
            help = "无限池模式下最多重置/抽空的箱数。",
            section = "抽奖设置",
        },
        {
            key = "timeout_ms",
            label = "单步超时(ms)",
            type = "number",
            default = "90000",
            help = "单步/登录等待超时（毫秒）。",
            section = "抽奖设置",
        },
    },
}
