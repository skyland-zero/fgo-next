# 功能矩阵：MaaFgo / BBChannel / 本项目对照

> **2026-12-23 迁移提示**：原 27 个 TS 流程已全部迁移为 `games/fgo/<task>/` LuaJIT 任务（无 `flow:` 前缀）；native 注册表仅保留 `preview`/`close-game`/`screenshot` 三项薄能力，战斗策略位于 `games/fgo/battle/strategies/`。下文为迁移前历史记录，任务入口与路径以 [flows.md](flows.md) 和 [lua-migration-plan.md](lua-migration-plan.md) 为准。

> 状态：**2026-12-22 更新**。当前工作树共 27 个 TS 流程（`games/fgo/flows/<id>`，含 `craft_essence` 等，以及新骨架 `ordeal_call` / `event_quest` / `prism_shop` / `free_clear` / `bond_cycle`、`servant_enhance` 的种火补给闭环、`farm` 的战后掉落统计/计数停）；native 注册表（`games/fgo/native/task_defs.zig`）仅保留 5 条：`preview`、`close-game`、`screenshot`、`farm`、`interlude`。引擎级定时排程（`framework/engine/scheduler.zig` + REST/MCP/UI）已落地，仅在 `automation-server` 启工作线程。UI 任务目录已全量接入 5 native + 27 flow：`/api/tasks` 合并输出、`ui/src/taskCatalog.generated.ts` 由 flow.json 生成，332 个 flow 选项均带 help/分组/枚举中文标题，流程说明/阶段/风险提示与排程任务下拉已在 UI 展示。当前测试结论与 TODO 汇总见 [todo.md](todo.md)；2026-12-22 搓丸子/日常守卫实机验证明细见 todo.md 第 1/2 节。
>
> 来源：MaaFgo `assets/tasks/*.json`（35 个任务文件）、BBChannel 公开功能说明。
>
> 状态图例：`✅ 已实机测试` / `🧪 部分实机验证` / `🛠 已实现待校准` / `🚧 第一步接真` / `⚪ 骨架`

## 1. MaaFgo 任务 → 本项目落点

MaaFgo 按用途分四组：基础流程 / 战斗相关 / 日常行为 / 其他。本项目沿用此分组（TaskDef.group）。

| MaaFgo 任务 | 组 | 本项目任务 id | 落点模块 | 状态 / 备注 |
|---|---|---|---|---|
| 登录 | 基础 | `flow:login` | flows/login + _shared/login.ts | 🧪 一键日常链路曾跑通；TS 版待实机复验 |
| 关闭游戏 | 基础 | `close-game` | native tasks.zig | 🛠 仅 ADB 通道可强停，待真机点验 |
| 地图导航 | 基础 | `flow:map_nav` | flows/map_nav + _shared/{map_nav,nav_data,special_nav}.ts | 🧪 旧 Zig `map-nav`/`navigate.zig` 已移除；2026-12-20 维护后实机冬木 1-0-0 到助战页通过，自由关卡列表默认选最上方完整可见行 `@y=220` 不滑动（run 21）；Atlas 分流待复验 |
| 构建个人从者礼装库 | 基础 | `flow:bag_scan` / `flow:bond_fill` 依赖 inventory JSON | flows/bag_scan + _shared/collection_*.ts；旧 native `inventory-scan`/`roster-scan` 已由全面盘点替代 | 🧪 旧版 139 从者 + 166 礼装曾跑通；v2 盘点维护后复验通过（2026-12-21 所持从者 156 种/395 副本全读全，见 todo.md；礼装 `9403990` 待查） |
| —（扩展）全面盘点（背包+保管室） | 基础 | `flow:bag_scan` | flows/bag_scan + _shared/{collection_nav,collection_filter,collection_count,collection_sort,servant_list_stats,stock_sidebar,archive_nav}.ts，识别走只读能力 `fgo.collection-page-scan`（按 kind 懒加载 + `labels=level\|bond\|np` 列表角标直读）与 `fgo.stock-sidebar-read` | 🛠 2026-12-20/21 改造：移除详情页扫描与技能/追加技能识别，改为切换 等级/牵绊/宝具 排序从卡片角标直读数值（三趟排序结束后恢复初始排序，检查点 v2，重复 id 各指标取 max）；相位探测仅全评估最佳/并列候选；空槽改亮度梯度门控。实机：所持栏位直读 395/232/263/159（和=1049，`held_tab_ok=true`）；所持从者 27 页/156 种/395 副本，`detail_read=156/156`、`detail_failures=[]`、三趟一致；0★ 安哥拉曼纽亦读全；真礼装 171 种/611 副本仍不完整，保管室/道具段为既有遗留项 |
| —（扩展）安全仓库整理（白名单，`bag_tidy`） | 基础 | `flow:bag_tidy` | flows/bag_tidy + _shared/{cleanup_policy,list_scale,scrollbar,screen}.ts；native `fgo.servant-locate`（含 `fixed_grid`） | ✅ 2026-12-21 实机验证：最密列表 + 滚动条回顶 + 慢拖翻页；NP 强化 44 名（含高等级基底优先）；灵基变还强制游戏筛选「★1/★2/★3 + 种类从者」，确认框 OCR 校验 QP/魔力棱镜（3★ 1000+3、2★ 500+0），「已强化」警告框 fail-closed；累计变还 68 份多余副本（4★/5★ 零触碰，保留份完整）；见 [cleanup-policy.md](cleanup-policy.md) |
| 启动bbc / 关闭bbc | 基础 | — | 非目标 | BBC 为闭源运行时，不集成；由原生战斗替代 |
| 日常战斗 | 战斗 | `flow:farm` + native `farm` 并存 | flows/farm + _shared/quest_prep.ts → Zig `fgo.battle-once` | 🧪 2026-12-20 维护后实机：TS 外层 2 场（3 AP 关、2 回合/场，run 25）与 native 1 场（run 26）均通过；起手/战后自由关卡列表默认选最上方完整可见行（`@y=220/@y=214`）不滑动；修复 quest_prep 滑动归一化、开战 ROI、确认页误判助战；新增 `teapot`/`bond_stop`/`record_stats` 骨架选项待模板 |
| 直接战斗 | 战斗 | `flow:farm` | 当前画面直接开始 | quest_title 仅用于策略匹配 |
| 大活动 / 小活动 | 战斗 | `flow:event_quest`（TS 骨架）+ `flow:farm` | flows/event_quest + _shared/event_quest.ts → quest_prep + `fgo.battle-once` | ⚪ 骨架：活动入口/任务页/选关适配与 `event_quest/` 模板待实机按活动校准；`event_preset` 支持 generic/hell_trial/raid；可选活动点数阶梯领取与白名单商店（默认关闭、默认 `shop_dry_run=true`，复用 `shop_plan.ts`） |
| 魔力棱镜商店（扩展） | 日常 | `flow:prism_shop`（TS 骨架） | flows/prism_shop + _shared/{prism_shop,shop_plan}.ts | ⚪ 骨架：风暴罐补货 + 呼符/兽足/梦火/传承结晶白名单；自然月账本 `prism_shop_ledger.json`，余额/库存/价格不明不买，默认 `dry_run=true`；`prism_shop/` 模板与报价/确认适配待实机校准 |
| 白纸化地球 / 风暴罐（扩展） | 战斗 | `flow:ordeal_call`（TS 骨架） | flows/ordeal_call + _shared/{ordeal_call,storm_pod}.ts → quest_prep + `fgo.battle-once` | ⚪ 骨架：`ORDEAL_SPOT_OVERRIDES` 为空、模板/风暴罐探针待实机校准，预检 fail-closed |
| 冠位戴冠战 | 战斗 | `flow:grand_duel` | flows/grand_duel + _shared/grand_duel.ts → quest_prep + `fgo.battle-once` | 🛠 2026-12-20 实机 `probe_only=true` 命中 100★★★；AP 不足确认框识别并取消、安全回主界面（run 28）；完整 40 AP 战斗待跑 |
| 迦勒底之门 | 战斗 | `flow:farm` / `flow:map_nav` | map_nav + quest_prep | 🛠 列表型入口需先停在关卡页，待校准；未指定 quest_name 时默认选自由关卡列表最上方完整可见行，不滑动列表 |
| 挑战强化本 | 战斗 | `flow:rankup_quest` | `games/fgo/flows/rankup_quest/` + `_shared/quest_prep.ts` → Zig `fgo.battle-once` | ✅ 已实机测试（2026-12-19 连刷 12 关通过；已改用 `scrollbar/thumb_{top,bottom}.png` 拖动回顶） |
| 地狱的试炼 | 战斗 | `flow:event_quest(event_preset=hell_trial)` | flows/event_quest | ⚪ 活动预设预留位（骨架待模板），日服 2026 活动参考 |
| 活动 RAID（扩展） | 战斗 | `flow:event_quest(event_preset=raid)` | flows/event_quest | ⚪ 活动预设位（骨架待模板/当期适配），复用活动选关/战斗/结算循环 |
| 芥雏子学姐连续代打 | 战斗 | `farm` | task_farm.zig | 指定次数连打预设；编队限制关处理待细化 |
| Chaldea一键战斗 | 战斗 | `farm` | task_farm.zig + plan.zig | Chaldea 数据经 plan 接入 |
| 自动幕间副本 | 战斗 | `interlude` | task_interlude.zig + detect_interlude.zig | ✅ 已实机测试（多轮 0 AP 幕间连刷、智能/受限编队、撤退跳关、结算推进）；遗留项见 [interlude-known-issues.md](interlude-known-issues.md) |
| 自动清free本 | 战斗 | `flow:free_clear`（0 AP 多章连清骨架） / `flow:story_push(mode=free_quest)` | flows/free_clear + _shared/{free_clear,free_clear_plan}.ts；flows/story_push + _shared/story_phase.ts | ⚪ `free_clear` 骨架：离线 22 章/261 关队列 + 首通台账 `first_clear_ledger.json` + 进本前 0 AP 硬门控/连续非 0 熔断；`free_clear/` 模板与 AP/奖励确认适配待实机校准。旧 story free_quest 仍待补 `story/{skip_yes,reward_continue}` 模板 |
| 自动推主线（beta） | 战斗 | `flow:story_push` | flows/story_push + _shared/story_phase.ts | 🚧 同上，缺 2 个 `story/` 实拍模板（skip_yes / reward_continue）待补齐 |
| 自动主线物语 | 战斗 | `flow:story_push` | flows/story_push + _shared/story_phase.ts | 🚧 同上（跨章自动重定位/首通台账未做） |
| 免费友情10连 | 日常 | `flow:daily_summon` | flows/daily_summon + _shared/daily_summon.ts | 🧪 旧版曾跑通；TS 版多池绕圈待实机复验 |
| 每日1石 | 日常 | `flow:daily_summon(mode=paid_story)` | _shared/daily_summon.ts | 🛠 旧 Zig `task_daily.zig` 已移除；显式 `paid_story: true` 硬门控，默认关闭 |
| 常驻每日1抽 | 日常 | `flow:daily_summon` | _shared/daily_summon.ts | 🧪 旧版曾跑通；TS 版多池绕圈待复验 |
| 自动抽护符 | 日常 | `flow:daily_summon(mode=talisman)` | _shared/daily_summon.ts | 🛠 已迁 TS（须 `confirm_tickets: true`），待维护后校准呼符按钮阈值 |
| 技能升级 | 日常 | `flow:servant_skill(kind=skill)` | flows/servant_skill | 🧪 旧版摩根 16 次跑通；2026-12-20 TS `check_only=true` 实机选中久远寺有珠并读出 1/1/1（run 41）；升级闭环待复验 |
| 被动升级 | 日常 | `flow:servant_skill(kind=append)` | flows/servant_skill | 🛠 已迁 TS（5 槽 + 解放分支 + `fgo.servant-verify` `mode=skill`）；2026-12-20 `check_only=true` 已导航到追加技能页但标题模板 `enhance/append_interface` 得分 0.148 > 0.02 未识别（run 43/44），待重标模板 |
| 强化从者 | 日常 | `flow:servant_enhance` | flows/servant_enhance + _shared/{archive_embers,giftbox,ember_farm,ember_refill_plan}.ts | 🛠 2026-12-20 `stop_after=enter` 实机自动进入从者强化页成功（run 39，无消耗）；全闭环与种火本/友情池补给待模板校准 |
| 搓丸子 | 日常 | `flow:craft_essence` | flows/craft_essence + _shared/{craft_essence,craft_essence_runner,equip_capacity}.ts | ✅ 2026-12-22 实机（MCP）：`fast`（1★/2★ 推荐自动填充直喂锁定满破丸子，QP 3,552，剩余经验 111,400→85,400）与 `qp_efficient`（1★ 同名突破至上限 20 经验包→推荐 2★/1★ 自动强化→同名锁定丸子转移，含已强化素材灵基确认滑块/确认框费用校验/剩余经验复核/多批与批数上限；3 批共 2,364 QP：转移 1,776 + 突破 60 + 自动强化 528，及单批 888 QP 转移验证）均跑通；日常 `daily_routine` 步骤 3 守卫（容量探针/触发/未触发/满包兜底）已接入。**旧矩阵误标为 `flow:lottery`，lottery 实际只做活动奖池抽奖** |
| 整理礼物盒 | 日常 | `flow:mail` + `flow:lottery(mode=infinity_pool)` | flows/mail + flows/lottery | 🛠 已迁 TS，待真机阈值/落点校准 |
| 种树 | 日常 | `flow:bronze_tree` | flows/bronze_tree + _shared/bronze_tree.ts | 🛠 剩余自然 AP 兑换青铜果实；`tree/` 8 张模板待维护后校准 |
| 茶壶开关 / 满羁绊停（扩展） | 战斗选项 | `flow:farm` 选项 `teapot` / `bond_stop` | _shared/{teapot,bond_stop}.ts + quest_prep/settle 钩子 | ⚪ 骨架：默认 skip/off 完全不影响现有行为；启用时缺 `teapot/`、`bond_stop/` 模板 fail-closed；slots 模式待编队槽位映射实机校准 |
| 打开编队与战斗编辑器 | 其他 | — | 非目标 | 桌面编辑器；先以 plan JSON 文件替代 |
| 截图 | 其他 | `screenshot` | task_misc.zig | 🛠 已实现（PNG 落盘 `<安装目录>\debug\screencap\`） |
| BBC配置转Chaldea本地队伍 | 其他 | — | 非目标 | 不解析 BBC 闭源配置格式 |
| Chaldea自动编队 | 其他 | `flow:farm` 子流程 | _shared/formation.ts（Zig 只读查询） | 🧪 智能/指定编队写入已在幕间验证，TS 版待开服验收 |
| 自动补齐从者礼装（羁绊最大化） | 其他 | `flow:bond_fill` | flows/bond_fill | 🛠 旧 Zig `task_bond_fill.zig` 已移除，依赖只读查询，待真机校准 |
| —（扩展）读取游戏编队 | 其他 | `flow:formation_import` | flows/formation_import | 🛠 旧 `formation_ui.importFromGame` 已移除，依赖 `fgo.formation-read-slots`，待真机复测 |

命名注意：`flow:lottery` 只负责活动奖池抽奖：`mode=single_pool` 为手动进池后单箱连抽，`mode=infinity_pool` 为自动进池 + 抽空重置 + 多箱循环；两者共用 `_shared/lottery.ts`。概念礼装强化（搓丸子）独立为 `flow:craft_essence`，两者不可混称。

## 2. BBChannel 功能 → 本项目落点

| BBC 功能 | 本项目落点 | 说明 |
|---|---|---|
| 操作序列 JSON（队伍配置） | `plan.zig` + farm 选项 `plan`（文件路径） | 多页面 = 多份 plan 文件由用户切换，先不做多页面 UI |
| 高级参数条件选卡（卡色/暴击/纹章/插入顺序） | `plan.zig` TurnPlan.cards | 表达式语法待细化 |
| 令咒技能编入序列 | `plan.zig` TurnPlan.master_skills 语义扩展 | 待细化 |
| 吃苹果续刷 | farm 选项 `apples`/`apple_kind` | 已接入 |
| 满羁绊停 / 掉落计数停 | 满羁绊停：`_shared/bond_stop.ts` + `settle.ts` beforeAdvance 钩子；掉落计数停：`_shared/{drop_tracker,settlement_report}.ts` + `flow:farm` 选项 `record_stats`/`drop_stop_rules` | 满羁绊停骨架已接入 `flow:farm`（`bond_stop=all`，默认 off，模板待采集；`slots` 号位映射待实机校准）；掉落统计/计数停（掉落页 OCR 一次、`settlement_stats.json`、规则按本次任务累计达标保留现场）已接入 farm，需采集 `drop_tracker/` 模板并校准 ROI |
| 搓丸子联动（卖纹章/自动喂从者/每 10 循环调度） | `flow:craft_essence` + `daily_routine` 步骤 3 | 日常礼装栏位守卫已接入（空闲 ≤ `craft_trigger_free_slots`=15 触发，目标 `craft_target_free_slots`=40，`craft_max_batches`=3，`craft_max_qp`=100000；`enable_craft_essence` 默认开启）；`eat3`/`eat4` 默认关闭且日常恒 false；`dry_run` 默认 `true`；跨任务联动（卖纹章/每 10 循环）暂不做 |
| 抽友情池 / 无限池 / 邮箱整理 | `flow:daily_summon` / `flow:lottery(mode=infinity_pool)` / `flow:mail` | 盒满识别停机共用礼物盒逻辑；友情池补给入口在 `servant_enhance` 的 `refill_*=fp`（需 `confirm_paid_fp=true`，骨架待校准） |
| 梦火续杯 / 羁绊轮换（扩展） | `flow:bond_cycle` | 复用 `bond_stop` 的 `onTargetMax` 每场仅回调一次；显式从者白名单/轮换候选、梦火库存与保留、每从者上限、羁绊礼装未领停止；账本 `bond_cycle_ledger.json`；`bond_cycle/` 模板与页面适配待实机校准 |
| 引擎级定时排程（扩展） | `framework/engine/scheduler.zig` + REST `/api/scheduler*` + MCP `scheduler_*` + 设置页 `SchedulerSettings` | `<安装目录>\scheduler.json`；interval/daily(HH:MM) 触发，仅任务空闲且设备就绪时启动，同一时刻只跑一个任务；仅 `automation-server` 启 1MB 栈工作线程（MCP 调试实例不抢设备） |
| 闪退重启 / 自动关机 | 非任务，引擎层后置 | 守护脚本当前仅覆盖监控层 |
| 从助战界面启动的入口约定 | farm/interlude/rankup 默认入口 | 自动导航进本由 map-nav / 各任务入口承接 |

## 3. 本项目任务状态总览（2026-12-20 实际工作树）

Native（`games/fgo/native/task_defs.zig`，5 条）：`preview`、`close-game`、`screenshot`、`farm`、`interlude`。
TS 流程（`games/fgo/flows/<id>/`，27 个）：如下表。

| 任务 id | 类别 | 状态 | 说明 |
|---|---|---|---|
| `interlude` | native | ✅ 已实机测试 | 自动幕间副本；遗留见 [interlude-known-issues.md](interlude-known-issues.md) |
| `flow:rankup_quest` | 战斗 | ✅ 已实机测试 | 强化任务关卡（12 关连刷 + 滚动条拖动回顶通过） |
| `farm` / `flow:farm` | 战斗 | 🧪 部分实机验证 | native/TS 2026-12-20 维护后实机各跑通（3 场共 9 AP），起手/战后回列表选最上方完整可见行不滑动；新增 `teapot` / `bond_stop` / `record_stats` / `drop_stop_rules` 骨架选项待模板 |
| `flow:grand_duel` | 战斗 | 🛠 已实现待校准 | 冠位戴冠战：选职阶/难度/风暴罐策略；`probe_only` 与 AP 不足安全取消已实机（run 28），完整战斗待跑 |
| `flow:story_push` | 战斗 | 🚧 第一步接真 | 主线/主线物语/0 AP Free 本；静态状态已改小 ROI 模板，缺 `story/{skip_yes,reward_continue}` 2 个模板，跨章队列/首通台账未做 |
| `flow:event_quest` | 战斗 | ⚪ 骨架 | 通用活动：选项/预检/战斗循环骨架（quest_prep → `fgo.battle-once` → settle）；`event_preset` 支持 generic/hell_trial/raid，新增点数阶梯领取钩子与活动白名单商店规划（默认关闭、`shop_dry_run=true`）；活动适配器与 `event_quest/` 模板待实机校准 |
| `flow:prism_shop` | 日常 | ⚪ 骨架 | 魔力棱镜商店白名单（风暴罐/呼符/兽足/梦火/传承结晶）；默认 `dry_run=true`，月账本幂等，缺 `prism_shop/` 模板 fail-closed，报价/确认适配待实机校准 |
| `flow:free_clear` | 战斗 | ⚪ 骨架 | 0 AP 自由本多章连清：离线 22 章/261 关 + 首通台账 + 0 AP 硬门控/连续非 0 熔断 + quest_prep/settle 循环；`free_clear/` 模板与适配待校准，`dry_run=true` 可离线校验 |
| `flow:bond_cycle` | 战斗 | ⚪ 骨架 | 梦火续杯/羁绊轮换：复用 `bond_stop` 观察 + 显式白名单/库存保留/每从者梦火上限/轮换候选 + `bond_cycle_ledger.json`；`bond_cycle/` 模板与页面适配待实机校准 |
| `flow:ordeal_call` | 战斗 | ⚪ 骨架 | 白纸化地球：Atlas 导航 + `_shared/storm_pod.ts` 预算 + 战斗循环骨架；`ORDEAL_SPOT_OVERRIDES` 为空、`ordeal_call/` / `storm_pod/` 模板待实机采集 |
| `flow:login` / `flow:daily_routine` | 基础/日常 | 🧪 已跑通待复验 | 登录 + 日常开关调度（登录、免费召唤含满包结构化返回与搓丸子应急重试、搓丸子礼装栏位守卫、冠位、周常、任务领取、补 AP、种树） |
| `flow:daily_summon` | 日常 | 🧪/🛠 | 免费友情/每日单抽/常驻1抽已迁 TS；`paid_story` 显式门控、`talisman` 待校准 |
| `flow:mission_claim` / `flow:weekly_missions` | 日常 | 🛠 | 2026-12-20 `mission_claim read_only` 修复每日页签竞态后读出每日 2 + 每周 8（run 14）；`weekly_missions dry_run` 通过（run 9）；领取/实刷待复验 |
| `flow:bronze_tree` | 日常 | 🛠 | 种树（AP→青铜果实）；`tree/` 模板待校准 |
| `flow:servant_enhance` / `flow:servant_skill` | 日常 | 🧪/🛠 | 2026-12-20 强化 `stop_after=enter` 与技能 `check_only`（skill）实机通过（run 39/41）；追加技能界面标题模板待重标（run 43/44）；完整强化/升级闭环待跑 |
| `flow:mail` / `flow:lottery` | 日常 | 🛠 | 礼物盒整理；活动奖池单箱/无限池连抽（**仅活动池，不含搓丸子**） |
| `flow:craft_essence` | 日常 | ✅ 已实机验证 | 搓丸子/概念礼装强化：fast + qp_efficient 完整实现（模板预检/导航/筛选/长按详情核验/推荐自动填充/费用 OCR/已强化素材灵基确认滑块/锁定保护/经验包制作与转移/批数与 QP 预算/安全回主界面）；默认 `dry_run=true`，`eat3`/`eat4` 默认关闭，绝不解锁或消耗有偿资源；日常守卫已接入 |
| `flow:bag_scan` / `flow:bag_tidy` | 基础 | 🧪/✅ | 2026-12-21 `bag_scan` 改为三排序列表直读等级/牵绊/宝具；`bag_tidy` 实机完成 NP 强化 + 灵基变还（从者 918→850 页签、369→196 副本，变还 68 份，保留 4★/5★ 95 副本完整）；最终审计校验和通过、dry_run 计划 BURN=0/FEED_NP=0；真礼装/保管室/道具段为既有遗留项 |
| `flow:equip_scan` | 基础 | 🧪 | 2026-12-21 只读礼装全量盘点：所持真礼装 **928 份 / 275 种**（按图鉴 ID 合并，卡面签名 307 组；5★112 / 4★540 / 3★226 / 2★24 / 1★26），逐卡满破/锁定/装备中状态；未收录低星卡面经卡面签名分组 + 详情页只读 OCR 名称（184 次），报告 `equip_checklist_enriched.md`；经验值礼装已扫 51 份，页签 987 表明仍有 8 张（疑为一整行 4★ 经验卡漏扫）；保管室段未扫。不强化/不变还/不解锁 |
| `flow:formation_import` / `flow:bond_fill` | 其他 | 🛠 | 游戏编队只读导入、空槽羁绊礼装补齐 |
| `flow:map_nav` | 基础 | 🧪 | 章节/地点/关卡导航；2026-12-20 冬木 1-0-0 实机通过（run 21）并验证最上方完整可见关卡 `@y=220` 不滑动；Atlas 分流与白纸化地球待复验 |
| `flow:spike_demo` | 其他 | 🧪 | Flow 运行时烟测示例 |
| `preview` / `close-game` / `screenshot` | native | 🛠 | 预览/关闭游戏（仅 ADB）/截图 |

## 4. 约定

- `games/fgo/native/task_defs.zig` 为 native 任务注册表；TS 流程通过 `games/fgo/flows/<id>/flow.json` 注册，启动 id 为 `flow:<id>`。
- 标记 ⚪ 骨架的新流程（`ordeal_call` / `event_quest` / `prism_shop` / `free_clear` / `bond_cycle`）只完成选项、纯逻辑/循环与 fail-closed 预检；模板采集和实机校准前不会执行有效点击。
- 引擎级定时排程与具体游戏流程解耦：只负责按时间/间隔启动已注册任务；仅任务空闲且设备连接就绪时执行，设备未就绪或已有任务运行会保持排队/重试，不会抢占调试实例。
- 移植与识别纪律见 `AGENTS.md`（静态 UI 一律带 alpha mask 模板、点击必须识别驱动、默认 ReleaseFast）。
