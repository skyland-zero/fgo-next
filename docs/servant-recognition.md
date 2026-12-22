# 从者头像识别现状（2026-12-19 更新：统一引擎）

> **2026-12-23 迁移提示**：调用方流程已全部迁移为 LuaJIT 任务（`games/fgo/<task>/`），下文历史记录中的 `flow:<id>` / `games/fgo/flows/*.ts` 为迁移前路径；Zig 只读识别能力（`fgo.servant-locate`/`fgo.servant-verify`/`fgo.servant-info`）保留。

> 2026-12-19 起，从者选择列表的头像匹配统一走 `games/fgo/core/servant_engine.zig`
> （复用 `servant_face.zig` 的特征原语）。所有选人路径统一要求**最密 4x4 档**（左下角
> `inventory/icon_scale_small` 精确命中），不再混用 3x3 档的 6 列/128px 旧几何。

## 1. `servant_engine.zig` 统一引擎（当前实现）

- **三档密度实测几何**（1280x720，MuMu，2026-12-19）：
  - 大图 2x2 档（`bond_fill/icon_scale_large`）：格约 `158x158`（图2 实测拟合 159x157）；
  - 密排 3x3 档（`bond_fill/icon_scale_dense`）：格约 `128x128`（图3 实测拟合 131x129）；
  - 最密 4x4 档（`inventory/icon_scale_small`）：头像格约 `113x116`。技能强化/从者强化
    选择列表为 **7 列**：`x0≈75, pitch_x≈133.4, pitch_y≈142.5`（列起点 x=75+133.4*col）；
    编队/羁绊从者选择列表为 **8 列**：`x0≈100, pitch_x≈140, pitch_y≈149`。
- **主特征**：仍取头像格内眼部横带 `(38,24)-(104,48)/128`（相对比例），双线性缩到
  `48x38` 彩色 RGB（5472 维），减全局均值 + L2 归一化后算余弦。该横带避开中央
  「可以强化 / 4/4/4」、右下「10/10/10」与底部星级；实测对几像素偏移极敏感
  （Morgan 正确格 0.91~0.98，偏 4px 掉到 0.58~0.71）。
- **主排名 + 子区域救助**：主排名按眼带余弦取全格子最优；仅当主排名第一的模板分数落在
  `[0.80, 阈值)` 边界区（顶部等级/新！/锁标擦边）时，用窄带 `(44,26)-(98,46)` 与
  上眼带 `(38,22)-(104,42)` 对该模板复核，子区域 `>=0.90` 才抬分（不改变其它模板排名）。
- **行相位/列位置自动拟合**：
  - 行：列表宽度方向水平梯度低能量带 = 行间空白/下边框，带末尾即下一行格原点附近
    （实测误差 -1~+3px）；再用 `16x12` 粗特征在 ±4px 内挑每行与目标最匹配的 y 偏移；
    至少测到一行后按行距中位数向上下外推，覆盖被标题/底部裁切的半行；
  - 列：列间空白处竖向边缘能量应低于两侧卡片中心，在名义 `x0/pitch_x` 邻域自动微调；
  - 无行间空白可检测时退回 4px 步进扫描（正确性优先）。
- **局部对齐精化**：对粗候选（按主眼带分数保留 top5）先做 dx/dy 4→2→1px 坐标搜索；
  分数仍 `<0.93` 时再试缩放（0.88~1.16 覆盖旧 128 格/分辨率差异）并重新平移。
- **空槽门控**：眼带平均亮度梯度 `min_eye_gradient=3.0`（实测真实卡片 >=4.7、
  空背景 <=2.5），空背景/半透明空列在特征计算前直接跳过；实测空背景对兰斯洛特模板
  可产生 0.70~0.86 偶发余弦，必须靠门控拒绝。
- **判定参数**：
  - `task_enhance`（技能/追加/强化选人）：阈值 `0.88` + 与次优不同格 margin `0.12`；
  - `formation_ui` / `task_bond_fill` 选人：阈值 `0.86`、不要求 margin（目标可能有同名
    副本），点选后仍由编辑页槽位复核 / 编队提交前复核把关；
  - `rescue_min_score=0.80`、`rescue_alt_threshold=0.90`。
- **模板数量上限**：单从者最多 24 个 icon stem（玛修 800100 有 24 个），选人加载上限统一
  提升到 32（旧 8 个会漏掉正确灵基/服装模板，如玛修实测只有第 20 个 stem 命中 0.96+）。
- **行相位鲁棒性（2026-12-19 实机补充）**：页底/未解锁黑剪影卡片会干扰 `detectRows`，行原点可偏 20~30px；行相位精调由 ±4px 放宽到 ±40px（16x12 粗特征逐行选最优 dy），`shiftSearch` 锚点限制 ±24px。实机列表底部页对阿瓦隆女士（2800300，新!叠字）由 0.41 未命中恢复为 **0.983** 命中；服务端黑剪影页也正常。
- **全图鉴 identify（`identifyByFeature`）**：全局低特征库（`16x12` 眼带 RGB f16，约
  2.2MB，首次调用时从 `servant_face_cn/` 惰性构建并驻留进程）粗筛 top40，仅对 top40 解码
  模板精算主眼带，再对第一名做子区域救助；避免每次调用解码近 2000 张 PNG。
- **真机验证（2026-12-19，MuMu `mumu:0`，1280x720）**：
  - 技能强化选择列表最密档 25/25 命中，分数 **0.919~0.991**、与次优差 **0.182~0.556**，
    含「可以强化 / 10/10/10 / 新！」叠字、底部半行、滚动后偏移；不在屏目标 0.487 正确拒绝；
  - 编队从者选择列表最密档（8 列，含底部半行）全部命中，分数 0.936~0.980；
  - 旧 `servant_face` 6 列/156 列距/128 格常量只对应 3x3 档：在最密 4x4 档上模拟旧常量
    最好余弦仅 0.49~0.58（远低于 0.88），且 `ensureDenseList` 会在 3x3/4x4 间不确定停档。

## 2. 已接入统一引擎的位置

| 位置 | 用途 | 说明 |
|---|---|---|
| `games/fgo/core/task_enhance.zig` → `selectServant`（Zig 任务）与只读查询 `servantLocateQuery` / `servantVerifyQuery` / `servantInfoQuery` | `enhance` / `skill-up` / `append-skill` 选人；TS 流程识别查询 | Zig 任务内 `list_scale.ensureFinestList` 强制最密档 + `locateOnGrid(enhance_finest)`；TS 查询 `fgo.servant-locate`（单帧只读，返回 found/score/second/margin/stem/region/center/rect/rows_detected/hitId）、`fgo.servant-verify`（只读身份核验）、`fgo.servant-info`（rarity 等静态数据）；模板按 servant_id 进程内缓存；不再点击/不持有黑名单状态 |
| `games/fgo/flows/servant_enhance/flow.ts` | `flow:servant_enhance` 全 TS 编排 | 选人编排（列表缩放 `_shared/list_scale.ts`、首帧命中即停 + 多帧兜底采样、黑名单、翻页、tapHit(hitId)）全在 TS；Zig 仅保留上述三个只读识别/数据查询；2 倍经验活动期间单帧定位已验证（0.978~0.987），不识别活动倍率 |
| `games/fgo/core/formation_ui.zig` → `chooseServantFromList` | 编队写入选人 | `formation_finest`（8 列，阈值 0.86、不要求 margin），点后在编辑页复核槽位 |
| `games/fgo/core/task_bond_fill.zig` → `chooseCandidate`（从者） | 羁绊补全选人 | 由旧 96/158 SQDIFF 改接 `formation_finest`（阈值 0.86）；礼装仍走 `EquipFaces/list` 110x42 模板 |
| `games/fgo/core/list_scale.zig` | 列表缩放档位 | 新增 `detectScale/detectScaleHit`；选人统一 `ensureFinestList`（只认 4x4）；`ensureDenseList` 仅保留给礼物盒/素材页等只需密排的场景 |
| `games/fgo/native/mcp_tools.zig` → `identify_servant`（method=feature 默认） | 只读单格识别/校准 | 走 `servant_engine.identifyByFeature`（粗特征库+精匹配+子区域救助），返回 `best.region`；默认 `servant_face_cn/`，传单个完整头像格 ROI |
| `games/fgo/native/mcp_tools.zig` → `locate_servant`（新增调试工具） | 整页定位/校准 | 只读：在整帧从者选择列表按 `enhance`/`formation` 布局找目标，返回 found/score/base/second/region/rect/center/rows_detected/candidates；不点击不消耗材料 |
| `games/fgo/core/servant_face.zig` → `matchTemplates` | 旧 SQDIFF 模板路线 | 仅 `identify_servant method=sqdiff` 调试用，任务路径不再使用 |

## 3. 未接入（各自实现）的位置

| 位置 | 当前做法 | 不套用的原因 / 备注 |
|---|---|---|
| `games/fgo/core/formation_ui.zig` 编队卡读取/校验（`buildServantFeatures` / `bestFeatureMatch` / `importFromGame` / `applyLineup`） | 自有 `regionFeature`：整卡 48x48 灰度缩略减均值+L2，模板 `servant_card_cn/`，阈值 0.78、margin 0.10 | 输入是 185x184 编队卡面的完整立绘/礼装卡，不是列表头像格 |
| `games/fgo/core/task_scan.zig` 构建从者库（`inventory-scan`） | 自有特征库：多区域 48x38 彩色 + 12x12 灰粗筛，模板统一 118x118，区域 `(33,33)-(118,76)` / `(33,33)-(118,64)`，阈值 0.50、margin 0.06，空槽亮度 sd<30 拒绝 | 灵基一览 8 列 123px 卡片 + 星级锚行相位，与选择列表 113x116 最密格不同；保持既有校准避免回归 |
| `games/fgo/core/support.zig` → `chooseManualServant` | `detect.findFriend` 全屏 SQDIFF（阈值 0.04）匹 `servant_face_cn/f_<id>` 或 stem | 助战列表条目构图/尺寸与从者选择列表不同 |
| `games/fgo/core/detect.zig` 战斗内场上从者识别 | `servant/<id>/portrait.png` 63px 行切、`card.png` 47px 行切 SQDIFF | 战斗卡牌/头像分块构图，尺度完全不同 |

## 4. 调试/新增接入流程

1. `automation-mcp` `connect_device`（MuMu 用 `mumu:0`；ADB 端口在部分环境会报截图解码失败）
   → `screenshot` 看现场；`match`/`identify_servant(传单个头像格 ROI)` 量单格分数，
   `locate_servant(servant_id, layout="enhance"|"formation")` 量整页定位（只读，返回候选与 rect/center）；
   不要用整格 SQDIFF 做选人判定。
2. 换区域/换尺寸/改阈值必须用真机正负样本重新校准；空背景门控阈值/行检测参数改动也要回归
   底部半行与滚动偏移场景。
3. 点击落点取识别到的格中心（`locateOnGrid` 返回的 `center_x/center_y`）；
   点击后必须用独立证据复核身份（强化页等级+HP/ATK，技能页 HP/ATK 配对，编队编辑页槽位/提交前复核），
   核验失败记黑名单换格/翻页。
4. 新列表页面若也是最密 4x4 头像格：先量列数/x0/列距/格尺寸，必要时只新增一个
   `GridLayout` 常量并让 `locate_servant` 实测 20+ 个目标，通过后再接入任务。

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


## 6. `flow:bag_scan` 列表直读从者数值（2026-12-21，替换详情页扫描）

- **目标字段**：仅 等级/等级上限、牵绊等级、宝具等级；不再打开从者详情页、不读技能/追加技能（旧 `_shared/servant_detail.ts` / `servant_detail_capture.ts` 已移除）。
- **排序切换**（`_shared/collection_sort.ts`）：`inventory/sort_btn_{level,bond,np}` 识别当前排序并打开弹窗，`inventory/sort_opt_*` 蓝底未选中态模板点击目标（选中白底后蓝底模板消失），`sort_dialog_title/decide/cancel` 确认弹窗开闭；三趟结束恢复初始排序。全部为静态 UI 带 mask/整块模板（正负样本见 `games/fgo/templates/README.md`）。
- **列表角标直读**（`fgo.collection-page-scan labels=level|bond|np`）：对每页命中格在卡相对 ROI `(x+49,y+8,67,18)` 做近白字芯连通域隔离（`mn>=160`、色差 `<=95`、字芯相对卡顶 y=9..24、几何 8..12×2..9、紧邻 1px 黑描边环 `>=15%`、拒绝触边块、字芯最高 `mn>=225` 排除卡画浅色块）→ 与最右数字连成字形簇（间隙 `<=7px`），按簇内底边/顶边中位数过滤偏离的卡画杂块（容忍子像素滚动造成的 1px 字形变化；3 组件时避免众数落到斜杠上）→ 斜杠由簇内相对几何识别（最矮且像素数严格最少的组件，必须唯一）→ 68×18 白底黑字合成图 → 单次 `textBatch` 批量识别；解析时只提取数字（归一化全角数字与 `U/O→0` 误读，忽略斜杠/噪声字符），要求数字个数与簇内数字组件数一致，再按几何斜杠位置拼成 `N/N` 并按模式校验范围（等级 1..120、den 20..120 且为 5 的倍数或圣杯 +2 后的偶数（含 102/108，挡住 1/40→1/4 丢位）；牵绊 0..15、den 10..15；宝具 1..5、den==5），失败记 `label_ok=false`（附 `label_raw`）由流程 fail-closed 计入缺失。首次解析失败且已有字形组件时，仅对这些失败项用去斜杠紧凑数字图重试一次 OCR（斜杠位置已由几何确定），正常项不付额外开销。
- **相位探测与空槽门控**：每个候选相位只在一条完整可见行上探测，按命中数/得分排序，仅全页评估最佳及并列相位；探测不足阈值时回退评估 top2，避免每页全评估 6 个候选。空槽/背景拒绝由亮度标准差改为平均亮度梯度门控（`grad >= 2.2`，空槽背景约 0.7~1.7、暗色真实卡模板约 3.2+），并对低分候选要求更高唯一性余量（`score >= 0.55` 或 `score >= 0.50 且 margin >= 0.12`），避免空槽背景高分误命中。
- **三趟与检查点 v2**（`_shared/servant_list_stats.ts`）：`{version:2, modes:{level,bond,np}, entries:{...}}`；每趟用独立 `InstanceCounter` 校验 ID 集合与副本数一致，重复 id 每项取最大值；等级趟每次重扫当前库存，牵绊/宝具趟在检查点已完成且覆盖当前全部 id 时跳过；全部成功才清空检查点。
- **兼容**：审计 `collection_audit.json` 保持 `schema_version=1`，保留 `detail_read` / `np_level`（未读出为 null）/ `detail_failures`，移除 `skills` / `append_skills` / `skills_locked`；`detail_read` 仅在三项数值均有效时为 true，未读全时仍保留已读出的单项值；`min_rarity` 只控制是否计入 `detail_failures`。`bag_tidy` / `cleanup_policy.ts` 的 `detail_read === true && np_level 1..5` 判定不变。
- **实机验证（2026-12-21，MCP mumu:0，ReleaseFast）**：`scan_held=true, scan_archive=false, scan_items=false, resume=false` 完整扫描：所持栏位 395/232/263/159（和=1049，`held_tab_ok=true`）；所持从者 27 页/156 种/395 副本，三趟排序 ID 集合与副本数一致，`detail_read=156/156`、`detail_failures=[]`、`scan_complete.detail=true`；0★ 安哥拉曼纽亦读全（Lv25/25、牵绊0、宝具5）；抽查 4000100 Lv120/120 牵绊11 宝具3、901400 Lv108/108 牵绊11 宝具2、2300500 Lv102/102 牵绊12 宝具1、303200 Lv100/100 牵绊6 宝具1、501500 Lv1/20 牵绊4 宝具1、2800700 Lv1/40 牵绊0 宝具1。扫描结束恢复初始排序（等级顺序）并回到终端；`flow:bag_tidy dry_run=true` 规划通过（156 名全部 KEEP、0 动作、0 warnings）。性能 `logs/perf/perf-1-20261220-192240.meta.json`：wall 373.2s、CPU 均值 1.55%（峰值 8.20%）、内存均值 155.9 MB（峰值 172.3 MB）、OCR 均值 14.54s、taps 50（旧详情扫描基线 CPU 均值 7.46%、峰值 16.40%、内存均值 217.7 MB）。所持真礼装 171 种/611 副本仍为既有不完整段（`EquipFaces` 未覆盖卡面/识别异常），不影响从者数值审计。
