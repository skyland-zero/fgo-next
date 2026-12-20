# FGO TS 编排共享库（`games/fgo/flows/_shared/`）

新建或重构 FGO TS 流程前，**先查本表**：能复用的编排逻辑一律放在这里、用 TS 编写；仅热点/密集计算保留在 Zig（经 `runNative` / `callNative` 调用）。涉及选关、跨章跳转或查关卡前置依赖时另见 [docs/map-navigation.md](../../../../docs/map-navigation.md)。

- **打包方式**：`dev/build_flows.ts` 会自动跳过 `_shared/`，通过 `Bun.build` 将实际 import 的模块零依赖内联进各自 `flow.js`。
- **白名单自动校验**：本目录的 [capabilities.json](capabilities.json) 记录每个共享模块依赖的 `templates` / `native_tasks` / `ocr`；`bun dev/build_flows.ts` 会**递归追踪传递依赖**并校验每个调用方 `flow.json` 的 `capabilities` 是否已声明对应项。
- **架构红线**：本目录全部为 FGO 专属（1280×720 坐标系与 FGO 模板），**禁止移入 `framework/`**。

---

## 1. TS 共享模块总表

| 模块 | 主要导出 | `flow.json` 需声明的白名单 | 用途与注意点 | 现有调用方 | 状态 |
|---|---|---|---|---|---|
| [opts.ts](opts.ts) | `asInt`、`asBool`、`asStr`、`asNonEmptyStr`、`asEnum`、`clamp` | 无 | 选项读取与校验。`asStr` 保留显式 `""`；`asNonEmptyStr` 将 `""` 视为未填写回退默认值 | `mail`、`rankup_quest`、`servant_enhance`、`giftbox` | 已接入（待热重载复验） |
| [list_nav.ts](list_nav.ts) | `intersectRect`、`pointInRect`、`swipePoints`、`swipeRect`、`isRegionStill`、`sameLayout`、`dedupeByY`、`scanListUntilBottom` | 无 | 区域裁剪、滑动、`snapshot+diffRatio` 触底判定、锚点 Y 去重与翻页扫描骨架 | `rankup_quest`、`servant_enhance`、`giftbox` | 已接入（待热重载复验） |
| [scrollbar.ts](scrollbar.ts) | `isScrollbarAtTop/Bottom`、`findScrollbarThumb`、`scrollToTop/Bottom` | `templates`: `["scrollbar/"]` | 右侧金白六边形滚动条（上下尖端模板，支持可变长度滑块与 `shouldContinue` 守卫） | `rankup_quest`、`servant_enhance` | 实机已验证（`rankup_quest`） |
| [list_scale.ts](list_scale.ts) | `detectScaleHit`、`ensureFinestList`、`ensureDenseList` | `templates`: `["inventory/", "bond_fill/"]` | 左下角图标缩放三档切换（`finest` 4×4 / `dense` 3×3 / `large` 2×2，未知 fail-closed） | `servant_enhance`、`giftbox` | 随强化/礼物盒使用 |
| [screen.ts](screen.ts) | `isMainInterface`、`findBack`、`returnToMain`、`isNetworkError`、`handleNetworkError` | `templates`: `["menu", "后退按钮", "enhance/", "networkerror"]`（用 `summon/network_error` 时另加 `"summon/"`） | 严格主界面判定（排除左上返回按钮）、逐级回主界面、断网检测与重连；`findBack` / `returnToMain` 开 `includeSupportBack` 需声明 `"support/"`，开 `includeManageRoom`（地图「管理室」并排除误判为主界面）需声明 `"popup/"` | `rankup_quest`、`servant_enhance`、`giftbox` | 已接入（`networkerror` 与 `summon/network_error` 待实机对拍统一） |
| [popup.ts](popup.ts) | `findTopRightClose`、`findCenterClose`、`tapConfirmYes`、`dismissSafePopups`、`classifyDangerText` | `templates`: `["enhance/", "settle/", "popup/", "battle/是", "cross", "lottery/draw100_help_close_cn"]` | 安全弹窗关闭 + 危险词表分级（对齐 `core/nav_guard.zig`，AP 恢复/续关/圣晶石永不降级为关闭）。禁止加入静态 UI OCR | `rankup_quest`、`settle` | 已接入（待热重载复验） |
| [settle.ts](settle.ts) | `hasSettleTitle`、`hasSettleTapHint`、`isSettleLike`、`advanceSettlement` | `templates`: `["settle/", "popup/", "enhance/", "battle/是"]`（传递依赖 `popup` 另含 `cross`、`lottery/draw100_help_close_cn`） | 通用战后结算推进，通过 `isDonePage` / `isNonSettlePage` / `detectUnexpectedScreen` 回调适配强化、幕间、自由本、活动等流程 | `rankup_quest` | 逻辑迁自已实机通过的 `rankup_quest`（待复验） |
| [giftbox.ts](giftbox.ts) | `runGiftbox`、`parseStackCount`、`isHoldingFullText`、`buttonSelected`、`checkboxChosen` | `templates`: `["giftbox/", "mail/", "menu", "networkerror", "后退按钮", "enhance/", "inventory/", "bond_fill/"]`、`ocr`: `true` | 完整礼物盒整理流程（`stack`/`all`、`dryRun`、上限/断网 fail-closed）；依赖 `opts`、`list_nav`、`list_scale`、`screen` | `mail`、`servant_enhance` | 已重构复用共享模块（待真机复验） |
| [archive_nav.ts](archive_nav.ts) | `openArchive`、`resetArchiveFilter` | `templates`: `["archive/", "menu", "menu_cn", "inventory/", "networkerror", "后退按钮", "enhance/", "giftbox/"]` | 灵基保管室导航与方向切换、筛选重置（自 `archive_embers` 抽出共用） | `bag_scan`、`servant_enhance`（经 archive_embers） | 已抽出，待真机复验 |
| [collection_nav.ts](collection_nav.ts) | `enterServantList`、`prepareServantList`、`prepareEquipList`、`switchToEquipPage`、`ensureListTop` | `templates`: `["inventory/", "menu", "menu_cn", "scrollbar/", "enhance/", "networkerror", "后退按钮"]` | 灵基一览小图标页进池、筛选重置回顶部、礼装页签切换（移植 task_scan 已验证常量） | `bag_scan` | 待真机验证 |
| [collection_count.ts](collection_count.ts) | `InstanceCounter`、`stableIntersect`、`parseCountText` | 无 | 页面扫描实例跨帧去重与副本计数（纯逻辑） | `bag_scan` | 纯函数已验算 |
| [servant_detail.ts](servant_detail.ts) | `extractLines`、`fallbackLevel`、`firstFraction`、`normalizeLevel` | 无 | 从者详情 OCR 文本解析（自 servant_detail.zig 移植） | `bag_scan`（经 servant_detail_capture） | 纯函数已验算 |
| [servant_detail_capture.ts](servant_detail_capture.ts) | `captureServantDetail`、`detailRecordValid` | `templates`: `["inventory/", "enhance/", "后退按钮", "menu", "menu_cn", "networkerror"]`、`ocr`: `true` | 点开详情逐屏 OCR 读等级/宝具/技能/羁绊（自 task_scan scanDetailPage 移植） | `bag_scan` | 待真机验证 |
| [stock_sidebar.ts](stock_sidebar.ts) | `enterEnhanceServantSelect`、`readEnhanceStock`、`readHeldServantsHeader`、`parseFractionPair`、`exitEnhanceToMain` | `templates`: `["stock/", "enhance/", "menu", "menu_cn", "后退按钮", "networkerror", "close"]`、`native_tasks`: `["fgo.stock-sidebar-read"]`、`ocr`: `true` | 读取国服从者强化选择页左上「持有从者 X/Y」及右侧「所持栏位」三页签 8×5 数量矩阵 | `bag_scan` | 实机验证 `exp=228`/`atk=263`/`expected=351` 精确；`hp` 单格 `6`/`8` 尾缀 `-` 已改紧包双线性放大，待 16:00 维护后复验 |
| [collection_filter.ts](collection_filter.ts) | `applyServantKindFilter`、`applyEquipKindFilter`、`openFilterModal`、`filterModalOpen`、`cancelFilterModal` | `templates`: `["archive/", "ce_filter/", "inventory/", "enhance/", "giftbox/"]` | 灵基一览/保管室共用筛选面板前置隔离（从者/经验值/芙芙；礼装排除/单选经验值礼装） | `bag_scan` | 灵基一览从者/礼装 `real`/`exp` 均实机跑通；保管室段待 16:00 维护后复验 |
| [cleanup_policy.ts](cleanup_policy.ts) | `createDefaultPolicy`、`normalizePolicy`、`planCleanup` | 无 | 严格白名单制仓库安全整理规划器（硬锁 4★/5★从者、800100玛修、5★种火、芙芙、4★/5★礼装与未识别ID；支持低星/0★显式授权升宝具与 `keep_counts` 留底；不在白名单一律 `KEEP`） | `bag_tidy` | 纯逻辑已本地验证（待维护后对接实机变还） |
| [lottery.ts](lottery.ts) | `drawPoolLoop`、`runLottery`、`parseTicketDigits`、`isPrizeRemainingZeroText` | `templates`: `["lottery/", "menu", "后退按钮", "enhance/", "networkerror"]`、`native_tasks`: `["fgo.bright-count"]`、`ocr`: `true` | 搓丸子 / 无限池连抽与自动进池/重置状态机（自 `task_lottery.zig` + `task_infinity_pool.zig` 迁出；静态 OCR 待补 mask 模板） | `lottery` | 已迁 TS 待活动期/实机校准 |
| [login.ts](login.ts) | `runLogin` | `templates`: `["menu", "login/", "networkerror"]`、`native_tasks`: `["fgo.launch-app"]` | 启动与登录轮询（自 `task_login.zig` 迁出） | `login`、`daily_routine` | 已迁 TS（待维护后补/核实 `login/` 模板） |
| [formation.ts](formation.ts) | `prepareFormation`、`applyLineup`、`useBuiltinAutoFormation`、`switchGameTeamTab`、`cacheCurrentFormationProfile` | `templates`: `["bond_fill/", "formation/", "battle/slot_select_text", "teamindex", "inventory/", "scrollbar/", "summon/back"]`、`native_tasks`: `["fgo.formation-read-slots", "fgo.servant-locate", "fgo.equip-locate", "fgo.formation-cache"]`、`ocr`: `true` | 统一 TS 编队引擎（选队策略/回退链/切栏/写入/内置自动编队/COST 复核）；`formations.json` 仍与 `/api/formations`/MCP 共用 | `quest_prep` | 已迁 TS 待开服实机验收 |
| [quest_prep.ts](quest_prep.ts) | `runQuestBattleTS` | 含 `formation` + `support/`、`battlebegin`、`attack`、`apempty`、`nofriend`、`settle/`、`popup/`、`enhance/`、`battle/是`、`cross`、`lottery/draw100_help_close_cn`、`fgo.support-locate`、`fgo.battle-once` | 战前准备（AP/苹果 + 助战定位 + 编队 + 开战确认）→ 调用纯战斗 `fgo.battle-once`（取代已移除的 `fgo.quest-battle`） | `farm`、`rankup_quest`、`grand_duel`、`weekly_missions`、`story_push`、`daily_routine` | 已解耦重构待开服实机验收 |
| [story_phase.ts](story_phase.ts) | `selectNextStoryRow`、`phaseNext`、`verifyStoryProgressAdvanced`、`storyTitlesFuzzySame` | 无 | 剧情/自由关推进纯决策层（自 `story_phase.zig` 迁出，零设备依赖） | `story_push` | 纯逻辑已迁移 |
| [mission_planner.ts](mission_planner.ts) | `normalizeMissionText`、`parseProgressText`、`classifyMission`、`countMissionContribution`、`planWeeklyMissions` | 无 | 每周/每日御主任务文本解析与最小 AP Free 本规划器（剪枝 + 贪心 + 有界分支限界，支持 `excludedQuestIds` 黑名单重规划）；依赖离线生成表 [data/mission_data.ts](data/mission_data.ts) | `mission_claim`、`weekly_missions`、`daily_routine` | 阶段 1 已实现并本地冒烟（待真机联调） |
| [daily_summon.ts](daily_summon.ts) | `openSummonPage`、`returnFromSummonToMain`、`runAllDailyFreeSummons`、`runDailyFreeFp`、`runDailyFreePermanent` | `templates`: `["menu", "menu_cn", "后退按钮", "enhance/", "networkerror", "giftbox/", "summon/", "fpsummon", "storysummon", "fpcontinue", "summonfinish"]` | 纯 TS 每日免费召唤（绕圈全扫所有卡池，支持多友情池、同池多次免费 10 连与多免费单抽；阈值锁死 `0.05`，绝不碰有偿 1 石，仓库满停机） | `daily_summon`、`daily_routine` | 阶段 1 已实现（待真机复验） |
| [nav_data.ts](nav_data.ts) | `getNavStats`、`listNavWars`、`getNavWar`、`getAllWarSpots`、`getNavSpot`、`findNavSpotsByName`、`getNavQuest`、`getSpotDisplayNames`、`normalizeSpotLabel` | `native_tasks`: `["fgo.nav-query"]` | Atlas CN `world_nav.fnav`（FNAV v2）只读查询与流程内缓存封装（自动分页避开 64 KB 上限） | `map_nav` | 已实现（待真机复验） |
| [special_nav.ts](special_nav.ts) | `ATLAS_MAP_BINDINGS`、`ATLAS_KEY_TO_WAR_ID`、`MICTLAN_ELEVATOR`、`MICTLAN_SPOT_LAYERS`、`ORDEAL_SPOT_OVERRIDES`、`SPECIAL_WAR_MODES`、`WAR_ENTRY_OVERRIDES`、`resolveWarNavMode`、`resolveWarEntryPath`、`atlasToPlaceCoord` | 无 | 22 章已拟合仿射绑定 + 6 类导航特例覆写表（LB7 9 层电梯、白纸化地球、迷宫 `list_only`、列表型 `list`、终端归属例外、未开放标记） | `map_nav` | 已实现 |
| [map_nav.ts](map_nav.ts) | `navigateToQuest`、`NAV_ROI`、`NAV_TH` | `templates`: `["map/", "scrollbar/", "support/", "menu", "menu_cn", "后退按钮", "enhance/", "settle/", "popup/", "battle/是", "cross", "lottery/draw100_help_close_cn", "networkerror"]`、`native_tasks`: `["fgo.atlas-locate", "fgo.nav-query"]`、`ocr`: `true` | 纯 TS 选关导航（兼容旧 `chapter/place` 与新 `warId/questId/spotId/spotName`；普通图走 `atlas-locate` 或锚点平移+重名消歧，特例按 `special_nav.ts` 分流） | `weekly_missions`、`daily_routine` | 冬木已实机验证，已接入 Atlas 分流（待复验） |
| [mission_claim.ts](mission_claim.ts) | `isMissionPage`、`openMissionPage`、`groupMissionLines`、`scanCurrentTabMissions`、`readDailyAndWeeklyMissions`、`claimAllMissions` | `templates`: `["mission/", "scrollbar/", "menu", "menu_cn", "后退按钮", "enhance/", "settle/", "popup/", "battle/是", "cross", "lottery/draw100_help_close_cn", "networkerror"]`、`ocr`: `true` | 御主任务栏动态进度读取（`ocrLines`）与默认全部领取（`daily`/`weekly`/`limited`/`extra`）；静态模板集中声明在 `MISSION_TMPL` | `mission_claim`、`weekly_missions`、`daily_routine` | 已有 `mission/` 14 张模板，待维护后实机校准 |
| [bronze_tree.ts](bronze_tree.ts) | `runBronzeTree`、`TREE_TMPL`、`TREE_ROI`、`TREE_TH` | `templates`: `["tree/", "menu", "menu_cn", "后退按钮", "enhance/", "settle/", "popup/", "battle/是", "cross", "lottery/draw100_help_close_cn", "networkerror"]` | 种树存体力（剩余自然 AP → 青铜果实，0 个跳过；确认弹窗强核验青铜果实专属标题）；模板集中声明在 `TREE_TMPL` | `bronze_tree`、`daily_routine` | 已有 `tree/` 8 张模板，待维护后实机校准 |
| [grand_duel.ts](grand_duel.ts) | `probeGrandDuel`、`runGrandDuel`、`GRAND_CLASSES`、`GRAND_DIFFICULTIES`、`GRAND_TMPL` | `templates`: `["grand/", "support/", "menu", "menu_cn", "后退按钮", "enhance/", "settle/", "popup/", "battle/是", "cross", "lottery/draw100_help_close_cn", "networkerror"]`、`native_tasks`: `["fgo.quest-battle"]`、`ocr`: `true` | 通用冠位戴冠战（选职阶/难度/项目编队、风暴罐持有数与消耗 `0`/`1` 模板判定、免罐/防溢出/保留底线、战败熔断、可选 `preProbed`） | `grand_duel`、`daily_routine` | 已有 `grand/` 24 张模板，待维护后实机校准 |
| [weekly_missions.ts](weekly_missions.ts) | `runWeeklyMissions` | `templates`: `["mission/", "scrollbar/", "map/", "support/", "menu", "menu_cn", "后退按钮", "enhance/", "settle/", "popup/", "battle/是", "cross", "lottery/draw100_help_close_cn", "networkerror"]`、`native_tasks`: `["fgo.quest-battle"]`、`ocr`: `true` | 独立周常任务自动识别→最小 AP 规划→导航刷本（未开放跳过重规划）→战后复核 | `weekly_missions`、`daily_routine` | 已具备模板，待维护后实机联调 |

> 新增共享模块时，请同步更新本表与 [capabilities.json](capabilities.json)；并在修改后运行 `bun dev/build_flows.ts` 重新生成受影响的 `flow.js`。

---

## 2. Zig Native 热点清单（`games/fgo/native/module.zig`）

仅保留必须留在 Zig 的高频/密集计算能力，调用方须在 `flow.json` 的 `capabilities.native_tasks` 声明对应 id：

| Native ID | 调用方式 | 作用 |
|---|---|---|
| `fgo.launch-app` | `callNative` | 通过设备通道拉起指定包名（仅 ADB 支持） |
| `fgo.battle-once` | `runNative` | 纯单场战斗热循环（支持 `quest_title`/`config`/`plan`/`preset`/`skills`/`profile`/`forced_npc`），每回合触发 `hooks.onTurn` |
| `fgo.support-locate` | `callNative`（只读） | 单帧只读定位助战目标（NPC/模板/从者ID/智能打分最优卡/旗标），返回 `hitId` 与 `preferred_tabs` |
| `fgo.formation-cache` | `callNative`（只读） | 队伍确认页读取己方阵容、NP/技能等级与御主礼装 ID 写入 Zig 战斗上下文缓存 |
| `fgo.servant-locate` | `callNative`（只读） | 4×4 网格从者头像眼部特征定位，返回 JSON（含帧绑定 `hitId` 供 `tapHit`） |
| `fgo.servant-verify` | `callNative`（只读） | 核验强化页当前已选从者（无 `+` 框、等级可读、HP/ATK 符合数值表） |
| `fgo.servant-info` | `callNative`（只读） | 按图鉴 id 返回名称、职阶、稀有度 |
| `fgo.login` | `runNative` | 启动游戏并推进公告/更新至主界面 |
| `fgo.atlas-locate` | `callNative`（只读） | 章节地图相机反查（`map/atlas/<part>-<sub>.png`），返回 `{found,score,x?,y?,coord_w,coord_h}` |
| `fgo.nav-query` | `callNative`（只读） | 查询 Atlas CN 离线表 `tables/nav/world_nav.fnav`（懒加载 + 热更新），支持 `stats/list_wars/war/spot/find_spots/quest` |
| `fgo.bright-count` | `callNative`（只读） | 统计 ROI 内满足 `RGB >= min` 的亮像素数（供 `lottery` 按钮亮态门控） |
| `fgo.equip-locate` | `callNative`（只读） | 在 8 列礼装选择列表中按 `EquipFaces/list` 彩色余弦定位礼装，返回 `hitId` |
| `fgo.formation-read-slots` | `callNative`（只读） | 读取当前帧编队 6 槽位的空槽状态与库存过滤后的从者/礼装 ID（带进程内特征缓存） |
| `fgo.collection-page-scan` | `callNative`（只读） | 灵基一览/保管室 8/7 列页面扫描（按 `kind` 懒加载）或单格 `verify` |
| `fgo.stock-sidebar-read` | `callNative`（只读） | 从者强化选择页右侧「所持栏位」8×5 数量矩阵读数 |

---

## 3. 暂未迁入 / 按需再抽

- 后续出现第二个调用方时再抽：`filter_panel.ts`（筛选面板）、`servant_select.ts`（TS 选人编排）、`story_skip.ts`（剧情跳过）、`fgo.equip-locate`（礼装卡面余弦只读查询）。
- Zig 旧版 `core/{scrollbar,list_scale}.zig` 与 `core/task_mail.zig` 仍服务未迁 TS 的旧任务，**新任务一律只用本目录 TS 版本**。
