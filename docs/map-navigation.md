# FGO 选关与地图导航指南（Lua + Atlas CN `world_nav.fnav`）

> **2026-12-23 迁移提示**：导航实现已迁至 Lua `games/fgo/shared/{map_nav,nav_data,special_nav}.lua`；Zig 查询层 `fgo.nav-query`/`fgo.atlas-locate` 保留。下表 TS 文件列为历史记录。

> 给新增/维护 FGO 自动化任务的 Agent 与开发者看。新建涉及选关、跨章跳转、推主线或周常刷本的流程时，**先读本文**，直接复用共享库，不要手写新一套拖图/坐标表。

---

## 1. 组件总览

| 层级 | 文件 | 职责 |
|---|---|---|
| 离线数据表 | [world_nav.fnav](file:///D:/Coding/neo-fgo/games/fgo/tables/nav/world_nav.fnav)（~228 KB，FNAV v2） | Atlas Academy CN `export/CN/nice_war.json` 离线产物：231 war / 326 map / 5,209 spot（含 `spotAdds` 改名别名与同图重名位）/ 15,353 quest（含 `releaseConditions` 前置）/ 1,134 road |
| 离线生成脚本 | [gen_world_nav.ts](file:///D:/Coding/neo-fgo/games/fgo/tools/gen_world_nav.ts) | 拉取（或 `--input` 离线读）Atlas CN JSON 生成 `.fnav` 并自动全量解码回读校验 |
| Zig 查询层 | [nav_world.zig](file:///D:/Coding/neo-fgo/games/fgo/core/nav_world.zig) + `fgo.nav-query` | 懒加载单例 + 文件 `mtime`/`size` 自动热更新 + O(log N) 二分查询，单次 JSON 返回严格 `< 60 KB`（对齐 QuickJS 64 KB 缓冲） |
| Zig 相机定位 | [nav_atlas.zig](file:///D:/Coding/neo-fgo/games/fgo/core/nav_atlas.zig) + `fgo.atlas-locate` | 裁剪当前帧中心 `880×320` 缩放到 `0.3×`，在 `map/atlas/<part>-<sub>.png` 内反查相机坐标 |
| TS 查询封装 | [nav_data.ts](file:///D:/Coding/neo-fgo/games/fgo/flows/_shared/nav_data.ts) | `fgo.nav-query` 类型封装 + 流程内缓存 + `getAllWarSpots` 自动分页 + 地名归一化 |
| TS 特例覆写 | [special_nav.ts](file:///D:/Coding/neo-fgo/games/fgo/flows/_shared/special_nav.ts) | 22 章仿射绑定 + LB7 九层映射 + 白纸化地球槽位 + 迷宫/列表模式 + 终端归属路径例外 |
| TS 导航入口 | [map_nav.ts](file:///D:/Coding/neo-fgo/games/fgo/flows/_shared/map_nav.ts) | 唯一对外入口 `navigateToQuest(ctx, opts)`（支持兼容旧 `chapter/place` 与新 `warId/questId/spotId/spotName`） |

> 遗留文件：[places.tsv](file:///D:/Coding/neo-fgo/games/fgo/tables/places.tsv) / [places_data.ts](file:///D:/Coding/neo-fgo/games/fgo/flows/_shared/data/places_data.ts) 仅作旧调用兼容兜底，**新任务不要依赖它们**。

---

## 2. 新增任务接入步骤

### 2.1 在 `flow.json` 声明白名单

调用 `navigateToQuest` 的 flow 必须在 `capabilities` 中声明（`bun dev/build_flows.ts` 会自动递归校验 [capabilities.json](file:///D:/Coding/neo-fgo/games/fgo/flows/_shared/capabilities.json)）：

```json
"capabilities": {
  "templates": [
    "map/",
    "scrollbar/",
    "support/",
    "menu",
    "menu_cn",
    "后退按钮",
    "enhance/",
    "settle/",
    "popup/",
    "battle/是",
    "cross",
    "lottery/draw100_help_close_cn",
    "networkerror"
  ],
  "native_tasks": [
    "fgo.atlas-locate",
    "fgo.nav-query"
  ],
  "ocr": true
}
```

仅查询数据（不调用 `navigateToQuest`）时，只需 `native_tasks: ["fgo.nav-query"]`。

### 2.2 推荐调用方式

**首选传 `questId`**（自动反查 `warId`、`spot`、`spotAdds` 别名、同图重名位、LB7 层号以及名义 AP 上限）：

```ts
import { navigateToQuest } from "../_shared/map_nav";

const res = navigateToQuest(ctx, {
  questId: 93000001,        // 推荐：唯一主键，避免重名和旧坐标表漂移
  chapter: "1-0",           // 可选：已有 map/entrance/<ch>.png 的 22 章可省略（会由 ATLAS_MAP_BINDINGS 反推）
  expectedMaxAp: 3,         // 可选：比 Atlas 名义 AP 更严时传入（实读 AP 超过或读不清一律 fail-closed）
});
```

也支持按地点进入（如推主线按 `warId` + `spotId`）：

```ts
const res = navigateToQuest(ctx, {
  warId: 405,               // 奏章Ⅳ
  spotId: 40505,            // 暴食区（重名章节务必传 spotId，不要只传 spotName）
  questName: "禁果之园",     // 同一地点多个关卡时用于定位卡片
});
```

> 参考现有调用：[daily_routine/flow.ts](file:///D:/Coding/neo-fgo/games/fgo/flows/daily_routine/flow.ts#L36-L42)、[weekly_missions.ts](file:///D:/Coding/neo-fgo/games/fgo/flows/_shared/weekly_missions.ts#L124-L129)。

### 2.3 返回值契约（必须区分处理）

| 返回值 | 含义 | 调用方应当怎么做 |
|---|---|---|
| `"arrived"` | 已停在助战选择界面（命中 `support/header_select`） | 进入 `fgo.quest-battle` 或助战选择流程 |
| `"unavailable"` | 未开放（含 `unreleasedCn`）、列表未找到入口、特例未校准、迷宫不在列表页、重名缺乏唯一锚点、或纯列表型 UI | **跳过本关 / 拉黑重规划 / 提示用户**，不要反复死磕 |
| `"cancelled"` | 用户取消任务 | 立即中止并清理返回 |
| `"failed"` | AP 超上限或读不清、相机连续定位失败、拖图停滞超限、弹窗拦截 | **fail-closed 停机告警**，禁止盲点继续 |

---

## 3. 只读查询 API（`nav_data.ts` / `fgo.nav-query`）

用于规划关卡顺序、解析 `releaseConditions` 前置依赖、查章节类型或检索地点（不依赖设备帧）：

| 函数（`nav_data.ts`） | 底层 `op` | 用途 |
|---|---|---|
| `getNavStats(ctx)` | `stats` | 查看已加载 `.fnav` 路径、大小、war/map/spot/quest 计数 |
| `listNavWars(ctx, { onlyFree?, onlyMain?, offset?, limit? })` | `list_wars` | 分页枚举轻量章节目录 |
| `getNavWar(ctx, warId, { mapId?, includeQuests?, includeRoads?, offset?, limit? })` | `war` | 查询章节元信息、`maps[]`、分页 `spots[]`、可选 `roads[]` |
| `getAllWarSpots(ctx, warId, mapId?)` | `war`（自动翻页） | 拉取某章/某图全部地点（规避 64 KB 上限） |
| `getNavSpot(ctx, warId, spotId)` | `spot` | 查单个地点及其挂载的全部 `quests[]` |
| `findNavSpotsByName(ctx, warId, name, mapId?, includeQuests?)` | `find_spots` | 按主名或 `spotAdds` 别名检索地点（返回 `dupName` 位） |
| `getNavQuest(ctx, questId)` | `quest` | O(log N) 反查关卡归属 `war`、`spot`、`consume`、`recommendLv`、`pre[]`（`questClear` 前置关卡 ID） |

---

## 4. 路由分流与 6 类特例规则

**自由关卡列表选关（阶段 4）**：未指定 `questName` 时，若当前画面已是自由关卡列表，默认调用 `_shared/quest_list_select.ts` 的 `selectTopmostVisibleQuest`，按 `map/quest_enter` 的 `matchAll` 结果选**当前可视区最上方完整可见行**；不滚动、不翻页、不滑动列表，只有裁切行/布局不稳/模板缺失时 fail-closed。指定 `questName` 时保持只对当前可视列表做 OCR 匹配，不在列表内滚动查找；`expectedMaxAp` 核验改为按所选行起的 `parseDisplayedAp` 窗口读取。

`map_nav.ts` 按以下顺序自动分流（配置在 [special_nav.ts](file:///D:/Coding/neo-fgo/games/fgo/flows/_shared/special_nav.ts)）：

1. **未开放章节（`war.unreleasedCn`）**：当前为终章_序 `406`、终章 `407`（CN `spots=0`），直接返回 `"unavailable"`。等国服开放后重跑 `gen_world_nav.ts` 即可自动转正，TS 无需改动。
2. **普通 2D 地图（默认 `mode: "map"`）**：
   - **有 `map/atlas/*.png`（22 章：`100–107`、`201–204`、`301–308`、`310`、`402`）**：用 `fgo.atlas-locate` 反查相机，经 `ATLAS_MAP_BINDINGS` 线性拟合仿射参数（`s ≈ 1.25`）把 Atlas `(x, y)` 转为画面位移平移并点击。注意平安京 `307` 绑定的实际 `mapId` 是 **`30702`**。
   - **无 `map/atlas/*.png`（奏章Ⅱ–Ⅳ、87 张活动图等）**：用 `panWithLabelAnchors` 读 `MAP_BODY_AREA` 内可见地名（匹配主名与 `spotAdds` 别名），取**同屏唯一锚点**反推视角偏移 `offset = median(screen - 1.25 * atlas)` 定向拖动。
   - **重名消歧**：`spot.dupName === true`（如奏章Ⅳ `大法庭` / `格拉纳托` / 迷宫同名房间）时，**强制要求同屏存在唯一邻近锚点且投影误差 `< 140 px`**；没有锚点则宁可不点也不盲点。
3. **LB7 纳维·米克特兰（`war 311`, `mode: "mictlan"`）**：
   - 入口：`CHAPTER_ENTRANCE_KEYS[311] = "3-7"`（`map/entrance/3-7.png` 实测 `0.0045`），进图后先等右侧电梯栏出现（最长 6s）。
   - 切层：通过 `MICTLAN_SPOT_LAYERS[spotId]`（1..9 层）点击右侧电梯栏（`x=1215, y=560-54*(layer-1)`，实机核验像素精确）并等 `2600 ms` 落稳；OCR 扫描强制排除 `x >= 1088` 的右侧层栏。
   - **重要实机坑**：LB7 地图上地点文字仅 `~9px` 高，OCR 会稳定误读（如 `奇琴伊察` → `开年伊费` / `奇号伊察`）。已实机确认坐标的地点直接登记在 `MICTLAN_SPOT_LAYERS`（当前已登记 `31109` 奇琴伊察 `(638,360)`、`31115` 卡恩的废墟 `(923,376)`），点入后仍用大字关卡列表 + `AP` 双重校核。
4. **白纸化地球（`war 401`, `mode: "ordeal"`）**：
   - 入口：`CHAPTER_ENTRANCE_KEYS[401] = "5"`（`map/entrance/5.png` 实测 `0.000073`）。
   - **2026-12-19 实机核验**：国服当前右侧快捷按钮已从旧版 3 枚改为 **4 枚**（`奏章Ⅳ~Ⅰ`，`y≈120/175/230/285`，点第 1 下旋转地球定位区域、点第 2 下进入章内），右下角另有十字方向键用于转球。
   - Atlas 给的是经纬度且无 2D 底图；未在 `ORDEAL_SPOT_OVERRIDES[spotId]` 登记实机地标/坐标前一律返回 `"unavailable"`（禁止猜坐标）。
5. **奏章Ⅰ–Ⅳ（`war 402–405`）实机说明**：
   - 当前国服终端已**直挂 `奏章Ⅰ–Ⅳ`**（`WAR_ENTRY_OVERRIDES` 已改为 `["terminal"]`）。
   - `402` 平面之月有 `atlas` 底图（`5-1`）；`403–405` 无 `atlas` 底图，且 `405`（奏章Ⅳ）章内左上角为「**返回**」而非「管理室」，`map_nav.ts` 已改为右上标题核验后直接走 `panWithLabelAnchors` 锚点平移。
6. **多层/迷宫常驻主线物语（`mode: "list_only"`）**：SE.RA.PH `9088`、大奥 `9136`、虚数海沟 `9145`。数据可查，但仅当用户已手动停在目标房间/关卡列表时才允许直接选关，不自动跨层寻路。
7. **纯列表型 UI（`mode: "list"`）**：冠位戴冠战 `8395–8407`（走 `grand_duel.ts`）、圣诞2018 `8354`、迦勒底之门 `9999`（走 `list_nav.ts` + `scrollbar.ts`）。`navigateToQuest` 遇到直接返回 `"unavailable"`。

---

## 5. 硬约束与常见坑

- **禁止硬编码坐标点击**：所有点击必须经模板命中、`atlas` 反查或已核验的 `ocrLines` / 覆写表。
- **防惯性滑动**：列表与地图拖动统一带 `holdMs`（当前列表 `260ms, holdMs=150ms`；地图平移 `260ms, holdMs=140ms`），松手前停驻消除惯性。
- **HUD 禁区与误匹配**：地图点击必须过 `inMapPolygon` 避开左下御主栏和右下菜单；列表判定须先排除主界面（`!isMainInterface(ctx)`），防止 `map/quest_enter` 误匹配「主线物语」卡片。自由关卡列表默认选最上方完整可见行且**禁止滑动列表**（列表判定区域 `{x:600,y:88,w:640,h:562}`，完整行几何来自实拍 `map/quest_enter` 中心距卡片顶 99px/底 42px）。
- **AP 安全校核**：`parseDisplayedAp` 对黄字 `AP 0` 误读的 `APO/APQ/APD` 一律返回 `null`（fail-closed），禁止猜 0；`expectedMaxAp` 未通过即返回 `"failed"`。
- **64 KB 响应上限**：QuickJS `call_native_fn` 缓冲为 `65536` 字节，查询全量 `spots` 请用 `getAllWarSpots` 自动分页，不要单次拉取超大章节（如大奥 623 格）。
- **静态 UI 与动态文本**：章节入口（`map/entrance/*`）、`map/quest_enter`、`popup/manage_room_text`、`scrollbar/` 等固定外观一律走模板；无底图章节/关卡列表中的动态标题与 AP 走 `ocrLines`。
- **从助战页/地图退回主界面**：直接调用 `returnToMain(ctx, { maxSteps: 6, includeSupportBack: true, includeManageRoom: true })`（分别走 `support/back_text` 和 `popup/manage_room_text`，且 `includeManageRoom` 会排除地图误判为主界面；需在 `flow.json` 声明 `"support/"` 与 `"popup/"`）。

---

## 6. 更新数据与补充特例

### 更新国服 Atlas 数据（无需重编 exe）

```powershell
# 在线拉取最新 Atlas Academy CN nice_war.json 并重新生成 world_nav.fnav
bun games/fgo/tools/gen_world_nav.ts

# 或指定本地缓存文件离线生成
bun games/fgo/tools/gen_world_nav.ts --input nice_war.json
```

`nav_world.zig` 会自动比对 `world_nav.fnav` 的 `mtime` 与文件大小，下次调用 `fgo.nav-query` 时自动热加载，无需重启 `automation-server` / `automation-mcp`。

### 补充白纸化地球（`war 401`）或新章节入口

- **白纸化地球自由本**：在实机上确认目标 `spotId`（用 `getNavWar(ctx, 401)` 查）对应的右侧地标 `landmark: 0 | 1 | 2` 与落点 `(x, y)`，登记进 [special_nav.ts](file:///D:/Coding/neo-fgo/games/fgo/flows/_shared/special_nav.ts) 的 `ORDEAL_SPOT_OVERRIDES`。
- **无入口模板的新章节（如奏章Ⅱ–Ⅳ / 新活动）**：若需从主界面全自动点进，补采对应 `map/entrance/<key>.png` 模板（经 `automation-mcp` 实拍正/负样本对拍），并在 `WAR_ENTRY_OVERRIDES` 声明国服终端归属路径（`record1` / `record1_5` / `interlude` / `ordeal_call` / `terminal`）。
