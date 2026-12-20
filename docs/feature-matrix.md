# 功能矩阵：MaaFgo / BBChannel / 本项目对照

> 状态：**2026-12-20 更新**。已将非热点任务全部迁至 TS 流程（共 18 个 `flow:<id>`）并移除对应旧 Zig 实现；native 注册表（`games/fgo/native/task_defs.zig`）现仅保留 6 条任务：`preview`、`login`、`close-game`、`farm`、`interlude`、`screenshot`。当前测试结论与 TODO 汇总见 [todo.md](todo.md)。
>
> 来源：MaaFgo `assets/tasks/*.json`（35 个任务文件）、BBChannel 公开功能说明。
>
> 状态图例：`✅ 已实机测试` / `🧪 部分实机验证` / `🛠 已实现待校准` / `🚧 第一步接真` / `⚪ 骨架`

## 1. MaaFgo 任务 → 本项目落点

MaaFgo 按用途分四组：基础流程 / 战斗相关 / 日常行为 / 其他。本项目沿用此分组（TaskDef.group）。

| MaaFgo 任务 | 组 | 本项目任务 id | 落点模块 | 状态 / 备注 |
|---|---|---|---|---|
| 登录 | 基础 | `login` | task_login.zig | 🧪 已实机跑通（一键日常 3/3 步） |
| 关闭游戏 | 基础 | `close-game` | task_login.zig | 🛠 仅 ADB 通道可强停，待真机点验 |
| 地图导航 | 基础 | `flow:map_nav` | flows/map_nav + _shared/{map_nav,nav_data,special_nav}.ts | 🛠 旧 Zig `map-nav`/`navigate.zig` 已移除；冬木已实机验，Atlas 分流待复验 |
| 构建个人从者礼装库 | 基础 | `inventory-scan` | task_scan.zig | 🧪 已实机跑通（139 从者 + 166 礼装，`scan_complete=true`；礼装 `9403990` 待查） |
| —（扩展）整理从者详情 | 基础 | `roster-scan` | task_scan.zig | 🧪 已实机跑通（`servant_details.json` 83 名 4/5★ `scan_complete=true`） |
| —（扩展）全面盘点（背包+保管室） | 基础 | `flow:bag_scan` | flows/bag_scan + _shared/{collection_nav,collection_filter,collection_count,stock_sidebar,archive_nav,servant_detail_capture}.ts，识别走只读能力 `fgo.collection-page-scan`（含按 kind 懒加载 + 单格 `verify`）与 `fgo.stock-sidebar-read` | 🛠 v2 重构已编译打包并完成前半段实机验证（2026-12-20）：所持栏位直读 `exp=228`/`atk=263`/`expected=351` 精确（`hp` 尾缀 `-` 已改紧包双线性放大待复验）；灵基一览顶部总数 `999/1000`、`916/1000` 与前置筛选均已跑通（所持从者 17 页/33s、礼装 real 32 页/67s/487 副本、经验卡 2 页/4s）；已修零惯性 300px 滑动步长与 `stock/select_close` 退出。因 FGO 国服 11:11 维护至 16:00，待维护结束后复验 `hp` 矩阵、所持从者=351 校验和、单格 `verify` 详情与保管室段（顶部 `1100/1100`、`132/1100`） |
| —（扩展）安全仓库整理规划（白名单） | 基础 | `flow:bag_tidy` | flows/bag_tidy + _shared/cleanup_policy.ts | 🛠 `dry_run` 规划器已完成并本地验证（严格白名单制 + 硬锁代码化，见 [cleanup-policy.md](cleanup-policy.md)）；实机变还 `execute` 待维护后标定弹窗/锁态模板 |
| 启动bbc / 关闭bbc | 基础 | — | 非目标 | BBC 为闭源运行时，不集成；由原生战斗替代 |
| 日常战斗 | 战斗 | `farm` | task_farm.zig | 🧪 战斗核心已随幕间/强化任务大量验证；独立 preset 待验收 |
| 直接战斗 | 战斗 | `farm` | task_farm.zig | quest 留空=当前界面直接开始 |
| 大活动 / 小活动 | 战斗 | `farm` | task_farm.zig | 活动关走 quest + 导航预设，待验收 |
| 冠位戴冠战 | 战斗 | `farm` | task_farm.zig | 职阶挑战本预设，待验收 |
| 迦勒底之门 | 战斗 | `farm` | task_farm.zig | 副本列表预设，待验收 |
| 挑战强化本 | 战斗 | `flow:rankup_quest` | `games/fgo/flows/rankup_quest/` + `fgo.quest-battle` | ✅ 已实机测试（2026-12-19 连刷 12 关通过；已改用 `scrollbar/thumb_{top,bottom}.png` 拖动回顶） |
| 地狱的试炼 | 战斗 | `farm` | task_farm.zig | 活动特殊本预设（日服 2026 年活动，参考） |
| 芥雏子学姐连续代打 | 战斗 | `farm` | task_farm.zig | 指定次数连打预设；编队限制关处理待细化 |
| Chaldea一键战斗 | 战斗 | `farm` | task_farm.zig + plan.zig | Chaldea 数据经 plan 接入 |
| 自动幕间副本 | 战斗 | `interlude` | task_interlude.zig + detect_interlude.zig | ✅ 已实机测试（多轮 0 AP 幕间连刷、智能/受限编队、撤退跳关、结算推进）；遗留项见 [interlude-known-issues.md](interlude-known-issues.md) |
| 自动清free本 | 战斗 | `flow:story_push(mode=free_quest)` | flows/story_push + _shared/story_phase.ts | 🚧 旧 Zig `task_story.zig`/`story_observe.zig`/`story_phase.zig` 已移除；待补 `story/` 模板与真机验收 |
| 自动推主线（beta） | 战斗 | `flow:story_push` | flows/story_push + _shared/story_phase.ts | 🚧 同上，缺 4 个 `story/` 实拍模板待维护后补齐 |
| 自动主线物语 | 战斗 | `story-push` | task_story.zig | 🚧 同上（自动重定位未做） |
| 免费友情10连 | 日常 | `daily-fp` | task_daily.zig | 🧪 已实机跑通（一键日常 3/3 步） |
| 每日1石 | 日常 | `flow:daily_summon(mode=paid_story)` | _shared/daily_summon.ts | 🛠 旧 Zig `task_daily.zig` 已移除；显式 `paid_story: true` 硬门控，默认关闭 |
| 常驻每日1抽 | 日常 | `flow:daily_summon` | _shared/daily_summon.ts | 🧪 旧版曾跑通；TS 版多池绕圈待复验 |
| 自动抽护符 | 日常 | `flow:daily_summon(mode=talisman)` | _shared/daily_summon.ts | 🛠 已迁 TS（须 `confirm_tickets: true`），待维护后校准呼符按钮阈值 |
| 技能升级 | 日常 | `flow:servant_skill(kind=skill)` | flows/servant_skill | 🧪 旧版摩根 16 次跑通；TS 版待 9→10 与满闭环复验（`task_enhance.zig` 仅留只读查询） |
| 被动升级 | 日常 | `flow:servant_skill(kind=append)` | flows/servant_skill | 🛠 已迁 TS（5 槽 + 解放分支 + `fgo.servant-verify` `mode=skill`），待真机校准 |
| 强化从者 | 日常 | `flow:servant_enhance` | flows/servant_enhance + _shared/{archive_embers,giftbox}.ts | 🛠 已迁 TS，待全闭环复验 |
| 搓丸子 | 日常 | `flow:lottery(mode=single_pool)` | flows/lottery + _shared/lottery.ts | 🛠 旧 Zig `task_lottery.zig` 已移除（亮像素走 `fgo.bright-count`），待活动期校准 |
| 整理礼物盒 | 日常 | `flow:mail` + `flow:lottery(mode=infinity_pool)` | flows/mail + flows/lottery | 🛠 旧 Zig `task_mail.zig`/`task_infinity_pool.zig` 已移除，待真机阈值/落点校准 |
| 种树 | 日常 | 待定 | — | MaaFgo 描述为空，立项前需先调研其确切行为 |
| 打开编队与战斗编辑器 | 其他 | — | 非目标 | 桌面编辑器；先以 plan JSON 文件替代 |
| 截图 | 其他 | `screenshot` | task_misc.zig | 🛠 已实现（PNG 落盘 `debug/screencap/`） |
| BBC配置转Chaldea本地队伍 | 其他 | — | 非目标 | 不解析 BBC 闭源配置格式 |
| Chaldea自动编队 | 其他 | `farm` 子流程 | task_farm.zig + formation_ui.zig | 🧪 智能/指定编队写入已在幕间验证 |
| 自动补齐从者礼装（羁绊最大化） | 其他 | `flow:bond_fill` | flows/bond_fill | 🛠 旧 Zig `task_bond_fill.zig` 已移除，依赖只读查询，待真机校准 |
| —（扩展）读取游戏编队 | 其他 | `flow:formation_import` | flows/formation_import | 🛠 旧 `formation_ui.importFromGame` 已移除，依赖 `fgo.formation-read-slots`，待真机复测 |

命名注意：`lottery` 为「手动进池后的单箱连抽」；`infinity-pool` 是「自动进池 + 抽空重置 + 多箱循环」
的完整版，两者共用 `task_lottery.drawLoop` 连抽核心。

## 2. BBChannel 功能 → 本项目落点

| BBC 功能 | 本项目落点 | 说明 |
|---|---|---|
| 操作序列 JSON（队伍配置） | `plan.zig` + farm 选项 `plan`（文件路径） | 多页面 = 多份 plan 文件由用户切换，先不做多页面 UI |
| 高级参数条件选卡（卡色/暴击/纹章/插入顺序） | `plan.zig` TurnPlan.cards | 表达式语法待细化 |
| 令咒技能编入序列 | `plan.zig` TurnPlan.master_skills 语义扩展 | 待细化 |
| 吃苹果续刷 | farm 选项 `apples`/`apple_kind` | 已接入 |
| 满羁绊停 / 掉落计数停 | farm settle 扩展 | 待扩展 |
| 搓丸子联动（卖纹章/自动喂从者/每 10 循环调度） | `lottery` 子流程 + `enhance` | 破坏性消耗默认关，显式选项开启 |
| 抽友情池 / 无限池 / 邮箱整理 | `fp` / `infinity-pool` / `mail` | 盒满识别停机共用礼物盒逻辑 |
| 闪退重启 / 自动关机 | 非任务，引擎层后置 | 守护脚本当前仅覆盖监控层 |
| 从助战界面启动的入口约定 | farm/interlude/rankup 默认入口 | 自动导航进本由 map-nav / 各任务入口承接 |

## 3. 本项目任务状态总览

| 任务 id | 类别 | 状态 | 说明 |
|---|---|---|---|
| `preview` | native | ✅ 已实现 | 实时预览与帧采样（Phase 2） |
| `interlude` | native | ✅ 已实机测试 | 自动幕间副本；遗留见 [interlude-known-issues.md](interlude-known-issues.md) |
| `flow:rankup_quest` | TS flow | ✅ 已实机测试 | 强化任务关卡（12 关连刷 + 滚动条拖动回顶通过） |
| `farm` | native | 🧪 部分实机验证 | 主链路与战斗核心大量实机跑通；独立 preset/高难待验收 |
| `login` / `daily-fp` / `daily-permanent` / `daily` | native | 🧪 已实机跑通 | 一键日常 3/3 步通过 |
| `inventory-scan` / `roster-scan` | native | 🧪 已实机跑通 | 从者/礼装库存与 83 名 4/5★ 详情已生成 |
| `skill-up` | native | 🧪 部分实机验证 | 摩根 704000 实机强化 16 次（素材不足停）；满级待复测 |
| `enhance` / `append-skill` | native | 🛠 已实现待校准 | 对齐 MaaFgo 设置，待真机闭环校准 |
| `mail` / `lottery` / `infinity-pool` / `fp` | native | 🛠 已实现待校准 | 逻辑已落地，待真机阈值/落点校准 |
| `bond-fill` / `formation-import` | native | 🛠 已实现待校准 | 编队相关读写，待真机复测 |
| `daily-story` | native | 🛠 已实现待实测 | 有偿 1 石显式门控，未实抽 |
| `map-nav` / `screenshot` / `close-game` | native | 🛠 已实现待校准 | `close-game` 仅 ADB |
| `story-push` / `free-quest` | native | 🚧 第一步接真 | 缺 4 个实拍模板，差异待真机验证 |
| `talisman` | native | ⚪ 骨架 | 待实现 |
| `flow:spike_demo` | TS flow | 🧪 烟测通过 | Flow 运行时示例流程 |

## 4. 约定

- `games/fgo/native/task_defs.zig` 为 native 任务注册表；TS 流程通过 `games/fgo/flows/<id>/flow.json` 注册，启动 id 为 `flow:<id>`。
- 除 `talisman` 外，其余任务均已脱离纯桩阶段（部分 `task_defs.zig` 描述里残留的「骨架」字样仅作历史文案待顺手清理）。
- 移植与识别纪律见 `AGENTS.md`（静态 UI 一律带 alpha mask 模板、点击必须识别驱动、默认 ReleaseFast）。
