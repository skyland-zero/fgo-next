# FGO TS 编排共享库（`games/fgo/flows/_shared/`）

新建或重构 FGO TS 流程前，**先查本表**：能复用的编排逻辑一律放在这里、用 TS 编写；仅热点/密集计算保留在 Zig（经 `runNative` / `callNative` 调用）。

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
| [screen.ts](screen.ts) | `isMainInterface`、`findBack`、`returnToMain`、`isNetworkError`、`handleNetworkError` | `templates`: `["menu", "后退按钮", "enhance/", "networkerror"]`（用 `summon/network_error` 时另加 `"summon/"`） | 严格主界面判定（排除左上返回按钮）、逐级回主界面、断网检测与重连；`findBack` 若开 `includeSupportBack` 需额外声明 `"support/"` | `rankup_quest`、`servant_enhance`、`giftbox` | 已接入（`networkerror` 与 `summon/network_error` 待实机对拍统一） |
| [popup.ts](popup.ts) | `findTopRightClose`、`findCenterClose`、`tapConfirmYes`、`dismissSafePopups`、`classifyDangerText` | `templates`: `["enhance/", "settle/", "popup/", "battle/是", "cross", "lottery/draw100_help_close_cn"]` | 安全弹窗关闭 + 危险词表分级（对齐 `core/nav_guard.zig`，AP 恢复/续关/圣晶石永不降级为关闭）。禁止加入静态 UI OCR | `rankup_quest`、`settle` | 已接入（待热重载复验） |
| [settle.ts](settle.ts) | `hasSettleTitle`、`hasSettleTapHint`、`isSettleLike`、`advanceSettlement` | `templates`: `["settle/", "popup/", "enhance/", "battle/是"]`（传递依赖 `popup` 另含 `cross`、`lottery/draw100_help_close_cn`） | 通用战后结算推进，通过 `isDonePage` / `isNonSettlePage` / `detectUnexpectedScreen` 回调适配强化、幕间、自由本、活动等流程 | `rankup_quest` | 逻辑迁自已实机通过的 `rankup_quest`（待复验） |
| [giftbox.ts](giftbox.ts) | `runGiftbox`、`parseStackCount`、`isHoldingFullText`、`buttonSelected`、`checkboxChosen` | `templates`: `["giftbox/", "mail/", "menu", "networkerror", "后退按钮", "enhance/", "inventory/", "bond_fill/"]`、`ocr`: `true` | 完整礼物盒整理流程（`stack`/`all`、`dryRun`、上限/断网 fail-closed）；依赖 `opts`、`list_nav`、`list_scale`、`screen` | `mail`、`servant_enhance` | 已重构复用共享模块（待真机复验） |

> 新增共享模块时，请同步更新本表与 [capabilities.json](capabilities.json)；并在修改后运行 `bun dev/build_flows.ts` 重新生成受影响的 `flow.js`。

---

## 2. Zig Native 热点清单（`games/fgo/native/module.zig`）

仅保留必须留在 Zig 的高频/密集计算能力，调用方须在 `flow.json` 的 `capabilities.native_tasks` 声明对应 id：

| Native ID | 调用方式 | 作用 |
|---|---|---|
| `fgo.battle-once` | `runNative` | 单场战斗（`fightOnceFull`），每回合触发 `hooks.onTurn` |
| `fgo.quest-battle` | `runNative` | AP/苹果 + 助战 + 编队 + 自动战斗，抵达结算画面立即返回（不结算） |
| `fgo.servant-locate` | `callNative`（只读） | 4×4 网格从者头像眼部特征定位，返回 JSON（含帧绑定 `hitId` 供 `tapHit`） |
| `fgo.servant-verify` | `callNative`（只读） | 核验强化页当前已选从者（无 `+` 框、等级可读、HP/ATK 符合数值表） |
| `fgo.servant-info` | `callNative`（只读） | 按图鉴 id 返回名称、职阶、稀有度 |
| `fgo.login` | `runNative` | 启动游戏并推进公告/更新至主界面 |
| `fgo.daily-fp` | `runNative` | 每日免费友情池抽卡 |

---

## 3. 暂未迁入 / 按需再抽

- 后续出现第二个调用方时再抽：`filter_panel.ts`（筛选面板）、`servant_select.ts`（TS 选人编排）、`story_skip.ts`（剧情跳过）、`fgo.equip-locate`（礼装卡面余弦只读查询）。
- Zig 旧版 `core/{scrollbar,list_scale}.zig` 与 `core/task_mail.zig` 仍服务未迁 TS 的旧任务，**新任务一律只用本目录 TS 版本**。
