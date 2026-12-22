-- 任务元数据（单一真源；构建期 → dist/login.json，字段兼容原 flow.json DTO）。

return {
    id = "login",
    name = "登录游戏（Lua）",
    description = "Lua 驱动的启动与登录流程：启动进程并轮询点击公告/指引/开始/点击屏幕/断网，直至抵达主界面。",
    group = "基础流程",
    phase = "Lua",
    hint = "自动拉起游戏仅 ADB 设备生效；MuMu 高速通道需先手动开启游戏。",
    templates = { "menu", "login/", "networkerror" },
    native_tasks = { "fgo.launch-app" },
    options = {
        {
            key = "pkg",
            label = "游戏包名",
            type = "text",
            default = "com.bilibili.fatego",
            help = "游戏包名；仅支持自动启动的 ADB 设备会使用。",
            section = "登录设置",
        },
        {
            key = "timeout_ms",
            label = "登录超时(ms)",
            type = "number",
            default = "150000",
            help = "单步/登录等待超时（毫秒）。",
            section = "登录设置",
        },
    },
}
