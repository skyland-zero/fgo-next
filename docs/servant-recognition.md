# 从者头像识别现状（2026-12-17）

> 结论（用户定版 2026-12-17）：**不强行统一**。适用眼部特征的位置就用 `games/fgo/core/servant_face.zig`，
> 构图/尺度不同的识别点保留各自已校准实现；新接入前先确认格子几何并单独校准。

## 1. `servant_face.zig` 眼部特征（当前实现）

- **特征区**：相对单个头像格（归一化比例）`x0=38/128, y0=24/128, x1=104/128, y1=48/128`，
  即 128px 密集格上的 `(38,24)-(104,48)` 眼部横带；避开顶部等级/锁、底部星级、
  技能强化选人列表中央的「可以强化 / 1/1/1」叠字。原 MaaFgo 较宽区域
  `(44,44,158,101)/158` 在技能强化选人列表被叠字污染（实测真身仅 0.537）。
- **特征向量**：裁剪后双线性缩到 `48×38` 彩色（RGB 三通道拼平，`len=5472`），
  减全局均值 + L2 归一化，余弦相似度（越接近 1 越像）。
- **判定参数**：阈值 `0.88`、与次优格 margin `0.12`（对齐 MaaFgo formation/bond）。
- **真机校准**（MuMu 16384，1280×720）：
  - 密集 128px 格（6 列，格原点 `x=80+156*col`，行 y 滑扫）：摩根
    `servant_face_cn/f_7040003` 余弦 **0.9679** @ cell `(236,197)`；其余灵基/其他从者 ≤ 0.49；
  - 大图 158px 格（5 列）：同模板 **0.9864** @ cell `(266,200)`；
  - 技能强化选人列表（带叠字）：眼部横带 **0.9676**；`skill-up` 实跑选人命中 **0.980**，
    同屏其他从者卡 ~0.18；
  - 整格 SQDIFF 不可靠：被等级/星级/锁/背景污染，真身分数 ~0.1~0.3 且背景有 0.10~0.17 假候选。
- **换区域/换尺寸须知**：`servant_face.zig` 的常量被 `task_enhance.selectServant` 的密集格滑扫与
  `automation-mcp identify_servant` 共用；改动前须用真机帧重新校准两者。

## 2. 已接入 `servant_face.zig` 的位置

| 位置 | 用途 | 说明 |
|---|---|---|
| `games/fgo/core/task_enhance.zig` → `selectServant` | `enhance` / `skill-up` / `append-skill` 三任务选人 | 密集列表 6 列眼部特征滑扫（y 步进 2 后逐像素精化）+ 黑名单；选中后用选中页 HP/ATK 数值指纹（或强化页等级+数值）复核；技能页用 12193+12440 等配对通过 |
| `framework/protocol/mcp.zig` → `identify_servant`（`method=feature` 默认） | 只读调试/校准 | 默认 prefix `servant_face_cn/`；`x/y/w/h` 须传**单个完整头像格** ROI；返回 best/second 余弦、margin、accepted |
| `games/fgo/core/servant_face.zig` → `matchTemplates` | 旧 SQDIFF 模板路线 | 仅 `identify_servant method=sqdiff` 调试用，任务路径不再使用 |

## 3. 未接入（各自实现）的位置

| 位置 | 当前做法 | 不套用的原因 / 备注 |
|---|---|---|
| `games/fgo/core/formation_ui.zig` 编队卡读取/校验（`buildServantFeatures` / `bestFeatureMatch` / `importFromGame` / `applyLineup`） | 自有 `regionFeature`：整卡 48×48 **灰度**缩略减均值+L2，模板 `servant_card_cn/`，阈值 0.78、margin 0.10 | 输入是 185×184 编队卡面的完整立绘/礼装卡，不是 128/158 列表头像格 |
| `games/fgo/core/formation_ui.zig` 写入编队选人（`chooseServantFromList` / `selectServantForSlot`） | `matchResizedInfo` 96×96 / 158×158 SQDIFF，模板 `servant_face_cn/` | 同样走列表头像格，后续若需可改接眼部特征（当前未改） |
| `games/fgo/core/task_bond_fill.zig` → `chooseCandidate` | `matchResized` 96×96 / 158×158 SQDIFF（`face_th=0.20`），模板 `servant_face_cn/` | 同上；另有库存白名单前置约束 |
| `games/fgo/core/support.zig` → `chooseManualServant` | `detect.findFriend` 全屏 SQDIFF（阈值 0.04）匹配 `servant_face_cn/f_<id>` 或 stem | 助战列表条目构图/尺寸与从者选择列表不同 |
| `games/fgo/core/task_scan.zig` 构建从者库（`inventory-scan`） | 自有特征库：多区域 48×38 彩色 + 12×12 粗筛，模板统一 118×118，区域 `(33,33)-(118,76)` / `(33,33)-(118,64)`，阈值 0.50、margin 0.06 | 6 列 123px 卡片 + 小图标网格，与强化选人 128px 格及眼部带不同；且需覆盖全部 476 骑图鉴 |
| `games/fgo/core/detect.zig` 战斗内场上从者识别（`servantChunks` 等） | `servant/<id>/portrait.png` 按 63px 行切、`card.png` 按 47px 行切做 SQDIFF（FGO-py `readSplit` 路线） | 战斗卡牌/头像分块构图，尺度完全不同 |

## 4. 调试/新增接入流程

1. 先 `automation-mcp` `connect_device` → `screenshot` 看现场，用 `match` 量模板分数、`identify_servant`（传单个完整头像格 ROI）
   确认眼部特征分数与次优 margin；不要用整格 SQDIFF 做选人判定。
2. 选人点击点取识别到的格中心（`(origin_x+64, origin_y+64)` 密集格），点击后必须用独立证据复核身份
   （强化页等级 + HP/ATK，技能页左下 HP/ATK 数值配对），核验失败记黑名单换格/翻页。
3. 新场景若也是 128/158 列表头像格，可复用 `task_enhance.selectServant` 的眼部特征滑扫思路；
   若是其他几何，先记录 ROI 比例并单独校准阈值/margin，再写入本文件第 2/3 节。

## 5. roster-scan（整理从者详情）识别要点

任务 id `roster-scan`：输出 4★/5★ 持有从者的等级、宝具等级、持有技能/追加技能与羁绊等级，默认 `servant_details.json`。

### 5.1 进池与筛选（识别驱动，严格阈值防假命中）

- 进池顺序 `enterInventory`：小图标 → 编队菜单 `inventory/formation`（真≈0.002 / 假≈0.15，阈值 0.05）
  → `inventory/filter_servant_unselected/servant_list_entry`（编成菜单真≈0.003 / 主界面假≈0.07，阈值 0.03）
  → 主界面 `inventory/menu`（真≈0.002 / 抽屉「关闭」假≈0.057，ROI 限右下，阈值 0.03）。
- 筛选面板判定 `filterPanelVisible`：在底部按钮条 ROI `(0,590,1280,100)` 以阈值 0.05 同时命中
  `inventory/filter_reset`（≈0.024）+ `inventory/filter_confirm`（≈0.005）；列表页「返回」等
  宽松阈值会假命中（≈0.06），旧实现曾在列表页误触返回。
- `prepareRosterList`：打开筛选 → 回顶 →「回到初始设定」→ 勾选 ★5/★4（颜色 + OCR 标签复核）
  → 向下慢滑（120px/步）找「种类」小节三按钮行 → 单按钮 OCR「从者」定位 → 决定 → 列表顶部。
  结果排除经验值/芙芙等强化素材，仅剩 4/5★ 真实从者。

### 5.2 列表定位与续扫

- 每个视口只跑一次 `rowOrigins + stableHits`（小图标 8 列 123px、行距 149px），按 `(cy,cx)`
  行优先缓存待读目标；详情返回后 `verifyAnchor` 用单卡头像特征核对下一个目标（id 一致且中心
  偏移 ≤5px），不一致则 `refreshRosterTargets` 重识别当前视口并按已读 id 去重续扫。
- **空槽位拒绝**：底部部分可见行的空列只是平滑渐变背景，归一化特征会偶然高余弦（实测空列亮度
  sd≈11~25，真实卡 sd≥39）；`finerHit` 先算特征区亮度标准差，`<30` 直接判无卡片。修复前
  空列曾被误判为兰斯洛特（700200）导致停机。
- **重复副本去重**：灵基一览按副本展示重复从者（同一 id 可多张卡，如两张赫费斯提翁）；输出按
  唯一从者 id 一条，`pageHits` 同 id 命中取 `(cy,cx)` 行优先靠前那张（列表按等级降序，即更高
  等级副本），跨页由 `records` 跳过已读 id。
- **到底判定**：滑动前后都先 `refresh` 取新帧再算 `pageSignature`，连续两次 diff≤0.012 才判到
  底并置 `scan_complete=true`（`ctx.frame()` 是缓存帧，滑动后不刷新会拿到旧帧提前结束；旧滚动条
  底阈值 705 也偏高，实测到底时滑块底仅 ≈690）。
- 每读完一名原子写 `<output>.checkpoint.json`（`kind=servant_details_checkpoint`，含 `skills_locked`）；
  重启时加载已完成 id 并跳过，全部写出成功后删除。实测（test16→test18）恢复 20 名后仅补扫余下
  4 名，24 名结果逐字段一致；全量 81 名断点续跑补出 2 名后续页面从者（尼托克丽丝/超人俄里翁）。

### 5.3 详情页扫描与解析

- 详情面板 ROI `(530,165,690,545)`；面板 OCR 用 `AreaFilter{skip_wide_short=true}` 在 det 框阶段
  跳过 `minx>=150` 且 rec 输入宽 `W=48*bw/bh >= 900` 的宽正文行（技能描述长行 W 约 950~1100），
  保留技能标题（h≥22 / W≈500~820）、左侧标签小框与数值行，不加 det 降采样。
- 右侧面板滑动 `swipeHold(1000,620)->(1000,140)`，260ms + 终点按住 110ms（消除惯性跳行），
  步进 480px（小于视口 545px，重叠 65px），等 90ms 取帧；读到宝具等级即停（跳过宝具演出等无关文本），
  否则最多 24 步 + 面板签名相同兜底。
- 等级：详情元信息 3 个 ROI + 全帧 OCR + `servant_detail.fallbackLevel`（容错前导 1 丢失
  `00/100`→100、上限 100..120 偶数）；宝具等级标签误读（如「玉具寺级」）时按「能量条/最大值100%」
  前 16 行窗口找独立 `N/5` 兜底；触达宝具区块标记仍无 NP 时对当前帧做一次 2x 放大 OCR 重试。
- 未解放持有技能：解析「开放条件：灵基再临突破第N阶段」标记 `skills_locked[i]=true`（保留
  当前持有技能段，不误切追加技能段）；输出 JSON 的 `skills` 写 null、`skills_locked` 标记未解放。
- 完整性判定 `rosterRecordValid`（level>0、np_level>0、**已解放**持有技能槽均>0）；未解放槽位的
  null 合法，不再误判并重复重扫；已解放槽位缺口才自动重开详情补扫一次，仍不完整告警并计入统计。

### 5.4 实测与调试（2026-12-17，ReleaseFast，MuMu 1280×720）

- 单名 `roster perf` 约 4.1~5.8s（4~7 步，OCR 约 0.4~0.5s/步；det≈0.07~0.1s，rec≈0.2~0.3s/步，
  滑动+等待≈0.46s/步）；24 名测试集约 124s ≈ 5.2s/名，Lv/宝具/技能 24/24 完整。
- **全量结果**（`servant_details.json`）：`count=83`（★5 24 / ★4 59，按唯一 id），`pages=8`，
  `scan_complete=true`；`with_level=83`、`with_np_level=83`、`with_skills=83`；45 名低练度从者有
  未解放技能槽（null + `skills_locked=true`）。另有 2 名（尼托克丽丝/超人俄里翁）是断点续跑补出。
- **二次校验**：以全部 83 名为检查点重跑全量遍历（8 页），未发现新从者，输出 `servants` 与正式
  结果逐字段一致；`AUTOMATION_RECOG_LOG=1` 记录 392 个格位匹配（83 个不同 id，5 次重复副本/低 margin
  格被拒，无漏读格）。
- 排障可设 `AUTOMATION_OCR_BOX_DEBUG=1` 输出 `[ocrbox]`（各框坐标/文本）与 `[ocrtime] total=.. det=.. rec=..`；
  `AUTOMATION_RECOG_LOG=1` 输出每格 `roster cell oy=.. x=.. best=.. score=.. margin=.. accepted=..`；
  或用 automation-mcp `ocr_area` 看多行框。
