# 功能矩阵：MaaFgo / BBChannel / 旧 Go / 本项目骨架对照

> 状态：**骨架已定版（2026-12-13）**。全部任务条目已注册（`src/core/tasks.zig`）、
> core 模块落点已建占位（`src/core/task_*.zig` 等）、引擎可分发启动（桩告警后收尾）。
> 各任务实现按 PLAN.md 阶段推进，移植时以本表为对照索引。
>
> 来源：MaaFgo `assets/tasks/*.json`（35 个任务文件）、旧工程 `BBChannel功能调查.md`、
> 旧 Go 版 `internal/core/tasks.go` / `tasks_daily.go` / `mail.go` / `scan.go`。

## 1. MaaFgo 任务 → 本项目落点

MaaFgo 按用途分四组：基础流程 / 战斗相关 / 日常行为 / 其他。本项目沿用此分组（TaskDef.group）。

| MaaFgo 任务 | 组 | 本项目任务 id | 落点模块 | 备注 |
|---|---|---|---|---|
| 登录 | 基础 | `login` | task_login.zig | 旧 Go 已实现同名任务，Phase 4 移植 |
| 关闭游戏 | 基础 | `close-game` | task_login.zig | 仅 ADB 通道可强停 |
| 地图导航 | 基础 | `map-nav` | navigate.zig + nav_route/nav_atlas/places | 第二步接真：chapter/quest 数据驱动（entrance 模板 + atlas 相机 + places.tsv），有界滚动/停驻重试/fail-closed；Mictlan/Ordael 已接 FGO-py 固定点 |
| 构建个人从者礼装库 | 基础 | `inventory-scan` | task_scan.zig（已落地 2026-12-13） | MaaFgo 8 列小图标/星级相位/头像特征矩阵/滚动条到底；从者 + 礼装（四五星/仅羁绊），完整模板 CCOEFF 复核；图鉴表 `tables/servantlist.tsv` + `tables/equiplist.tsv` |
| 启动bbc / 关闭bbc | 基础 | — | 非目标 | BBC 为闭源运行时，不集成；由原生战斗替代 |
| 日常战斗 | 战斗 | `farm` | task_farm.zig | 入口预设之一（quest=日常本） |
| 直接战斗 | 战斗 | `farm` | task_farm.zig | quest 留空=当前界面直接开始，已有此语义 |
| 大活动 / 小活动 | 战斗 | `farm` | task_farm.zig | 活动关走 quest + 导航预设 |
| 冠位戴冠战 | 战斗 | `farm` | task_farm.zig | 职阶挑战本预设 |
| 迦勒底之门 | 战斗 | `farm` | task_farm.zig | 副本列表预设 |
| 挑战强化本 | 战斗 | `farm` | task_farm.zig | 强化任务预设 |
| 地狱的试炼 | 战斗 | `farm` | task_farm.zig | 活动特殊本预设（日服 2026 年活动，参考） |
| 芥雏子学姐连续代打 | 战斗 | `farm` | task_farm.zig | 指定次数连打预设；编队限制关处理待细化 |
| Chaldea一键战斗 | 战斗 | `farm` | task_farm.zig + plan.zig | Chaldea 数据经 plan 接入，Phase 3+ |
| 自动幕间副本 | 战斗 | `interlude` | task_interlude.zig + detect_interlude.zig | 已落地（2026-12-13）：逐行识别/专属地图/剧情跳过/限制编队，战斗复用 farm；不走通用 navigate |
| 自动清free本 | 战斗 | `free-quest` | task_story.zig | 第一步接真：与 story-push 共用骨架，按 CLEAR 标记过滤，待真机验证差异 |
| 自动推主线（beta） | 战斗 | `story-push` | task_story.zig | 第一步接真：当前 0 AP 列表起步，纯决策层移植自达芬奇工房（MIT） |
| 自动主线物语 | 战斗 | `story-push` | task_story.zig | 同上（物语地图入口变体；自动重定位未做） |
| 免费友情10连 | 日常 | `daily-fp` | task_daily.zig | 旧 Go 已实现 |
| 每日1石 | 日常 | `daily-story` | task_daily.zig | 旧 Go 已实现（剧情池） |
| 常驻每日1抽 | 日常 | `daily-permanent` | task_daily.zig | 新骨架条目（常驻池，与剧情池分开） |
| 自动抽护符 | 日常 | `talisman` | task_daily.zig | 新骨架条目 |
| 技能升级 | 日常 | `skill-up` | task_enhance.zig（已落地 2026-12-13） | 3 技能 OCR 等级 + ROI 派生点击；需手动进入技能强化界面；素材不足/满级停机 |
| 被动升级 | 日常 | `append-skill` | task_enhance.zig（已落地 2026-12-13） | 5 追加技能 + 解放分支（默认不解锁）+ 硬币不足停机 |
| 强化从者 | 日常 | `enhance` | task_enhance.zig（已落地 2026-12-13） | 自动导航 + 头像模板定位目标从者（可留空接管当前页）+ 自动填充狗粮/突破循环；对应 BBC 自动喂从者 |
| 搓丸子 | 日常 | `lottery` | task_lottery.zig（已落地 2026-12-13） | MaaFgo 无限池按钮/结果/满盒识别 + FGO-py 连续 5 轮无变化停机；旧 Go 写死键位不移植；强化联动仍属扩展 |
| 整理礼物盒 | 日常 | `mail` + `infinity-pool` | task_mail.zig / task_infinity_pool.zig（均已落地 2026-12-13） | `mail` 按 MaaFgo 筛选/领取/满盒判定 + FGO-py 逐行徽标；`infinity-pool` 自动进池/抽空重置/多箱循环，满盒停机后交给 mail 整理 |
| 种树 | 日常 | 待定 | — | MaaFgo 描述为空，立项前需先调研其确切行为 |
| 打开编队与战斗编辑器 | 其他 | — | 非目标 | 桌面编辑器；先以 plan JSON 文件替代（Phase 7 打包再议） |
| 截图 | 其他 | `screenshot` | task_misc.zig | trivial，Phase 4 首个可落地小任务 |
| BBC配置转Chaldea本地队伍 | 其他 | — | 非目标 | 不解析 BBC 闭源配置格式 |
| Chaldea自动编队 | 其他 | `farm` 子流程 | task_farm.zig | 编队模块 Phase 4 |
| 自动补齐从者礼装（羁绊最大化） | 其他 | `bond-fill` | task_bond_fill.zig（已落地 2026-12-13） | 当前编队版最小闭环：只填空位/可卸下重配礼装，本地库存白名单 + 羁绊礼装优先，COST 复核后提交；不做 NarrowFigures 全量识别与联合束搜索 |

命名注意：旧 Go 的 `lottery` 是"彩票箱界面写死键位连点"，已按识别驱动重写为
「手动进池后的单箱连抽」；`infinity-pool` 是「自动进池 + 抽空重置 + 多箱循环」
的完整版，两者共用 `task_lottery.drawLoop` 连抽核心。

## 2. BBChannel 功能 → 本项目落点

| BBC 功能 | 本项目落点 | 说明 |
|---|---|---|
| 操作序列 JSON（队伍配置） | `plan.zig` + farm 选项 `plan`（文件路径） | 多页面 = 多份 plan 文件由用户切换，先不做多页面 UI |
| 高级参数条件选卡（卡色/暴击/纹章/插入顺序） | `plan.zig` TurnPlan.cards | Phase 3 后置细化表达式语法 |
| 令咒技能编入序列 | `plan.zig` TurnPlan.master_skills 语义扩展 | Phase 3 |
| 吃苹果续刷 | farm 选项 `apples`/`apple_kind`（旧 Go 已有选项，逻辑 Phase 3 补） | |
| 满羁绊停 / 掉落计数停 | farm settle 扩展（羁绊 OCR 属 Phase 6，掉落计数靠 material 模板） | |
| 搓丸子联动（卖纹章/自动喂从者/每 10 循环调度） | `lottery` 子流程 + `enhance` | 破坏性消耗默认关，显式选项开启 |
| 抽友情池 / 无限池 / 邮箱整理 | `fp` / `infinity-pool` / `mail` | 盒满识别停机共用礼物盒逻辑 |
| 闪退重启 / 自动关机 | 非任务，引擎层后置 | 基础闭环稳定后再议 |
| 从助战界面启动的入口约定 | farm 默认入口（quest 留空） | 自动导航进本由 map-nav 任务承接 |

## 3. 旧 Go 九任务 → 本项目状态

| id | 本项目 | 状态 |
|---|---|---|
| preview | `preview` | ✅ 已实现（Phase 2） |
| farm | `farm` | ✅ 主链路（Phase 3：detect/turn/battle/farm + plan/预设/助战筛选） |
| mail | `mail` | 骨架（Phase 4） |
| login | `login` | 骨架（Phase 4） |
| daily-fp / daily-story / fp | 同 id | 骨架（Phase 4） |
| lottery | `lottery` | 骨架（Phase 4） |
| inventory-scan | `inventory-scan` | ✅ 已实现（Phase 4，从者部分；礼装待扩展） |

新骨架条目（旧 Go 无）：`close-game`、`map-nav`、`story-push`、
`free-quest`、`daily-permanent`、`talisman`、`infinity-pool`、`screenshot`，
来源见第 1 节；`interlude`、`enhance`、`skill-up`、`append-skill`、
`bond-fill` 已按 MaaFgo 流水线落地，待真机校准。

## 4. 骨架期行为与约定

- `/api/tasks` 返回注册表全量（22 条）；启动任一条目：preview 走真循环，
  其余桩线程告警"尚未实现（骨架占位，计划 Phase N）"后收尾，状态回到已停止。
- 骨架期新增条目的 options 为暂定稿，实现切片开工时按旧 Go/MaaFgo 细节收敛并登记变更。
- 移植纪律不变：阈值/点位逐字平移（`AGENTS.md` 编码纪律节）。
