# games/fgo/templates

本项目自有的模板资源目录（默认 `-templates games/fgo/templates`）。开发期可用
`-templates-fallback` 指定模板回退层，
新模板放这里、旧模板不必复制。

## 来源登记（许可证红线，见 AGENTS.md）

公开分发时以根目录 `LICENSE`（AGPL-3.0）与 `THIRD_PARTY_NOTICES.md` 为准；下表逐条登记第三方素材来源。

`summon/` 下的国服召唤/登录流程模板取自 **MaaFgo**（github.com/xlxyvergil/MaaFgo，
AGPL-3.0）`assets/resource/cn/image/`，已登记：

| 文件 | 来源文件 | 用途 |
|---|---|---|
| `summon/entry.png` | `cn/image/召唤.png` | 主界面 MENU 抽屉里的召唤入口 |
| `summon/decide.png` | `cn/image/决定.png` | 抽卡确认对话框 |
| `summon/free_fp10.png` | `cn/image/免费友情池.png` | 友情池「免费召唤10次」按钮 |
| `summon/free_1.png` | `cn/image/免费常驻池.png` | 剧情/常驻池「免费召唤1次」按钮 |
| `summon/free_1_alt.png` | `cn/image/免费常驻池2.png` | 同上（Lily 等活动池变体） |
| `summon/paid_1.png` | `cn/image/每日1石.png` | 每日 1 石（有偿石单抽）按钮 |
| `summon/result.png` | `cn/image/抽卡-强化.png` | 抽卡结果界面（强化页签） |
| `summon/daily_badge.png` | `cn/image/每日免费1抽有次数.png` | 每日免费 1 抽次数徽标（绿幕已转透明） |
| `summon/stone_shortage.png` | `cn/image/石头不足.png` | 石头不足提示 |
| `summon/fp1.png` | `cn/image/友情池1抽.png` | 友情池单抽按钮 |
| `summon/ticket1.png` | `cn/image/召唤1次(无护符).png` | 呼符单抽（无护符） |
| `summon/ticket2.png` | `cn/image/召唤2次.png` | 呼符两抽 |
| `summon/one_ticket.png` | `cn/image/召唤1次.png` | 召唤 1 次按钮（通用） |
| `summon/network_error.png` | `cn/image/断网重连.png` | 断网重连提示 |
| `summon/back.png` | `cn/image/后退按钮.png` | 返回按钮 |

`chaldea_gate/`、`后退按钮.png`、`battle/是.png`、`battle/开始.png`、`free_quest/clear.png`
同样取自 **MaaFgo**（AGPL-3.0，自动幕间副本/主线限制编队/Free 完成角标链路，见
`docs/interlude-plan.md`）。注意本项目匹配用 SQDIFF_NORMED（**分数越低越像**），
故下列阈值已从 MaaFgo 的 CCOEFF 语义（0.8）换算为 0.08：

| 文件 | 来源文件 | 用途 |
|---|---|---|
| `chaldea_gate/主界面页签-迦勒底之门.png` | `cn/image/chaldea_gate/主界面页签-迦勒底之门.png`（210×45；base 版 211×49，CN 优先） | 主界面迦勒底之门页签，thr 0.08 |
| `chaldea_gate/标题-迦勒底之门.png` | 本项目 MuMu 国服实机截图（2026-12-17，2560×1440 归一化 1280×720 裁图，280×58；透明 mask 仅含白字核心+深色描边） | 迦勒底之门页标题，替换原「迦勒底之门」OCR，ROI `(940,0,340,90)`，thr 0.08 |
| `chaldea_gate/标题-幕间物语.png` | 本项目 MuMu 国服实机截图（2026-12-17，2560×1440 归一化 1280×720 裁图，224×58；透明 mask 仅含白字核心+深色描边） | 幕间物语总列表标题，替换原「幕间物语」OCR，ROI `(1000,0,280,90)`，thr 0.08 |
| `chaldea_gate/幕间物语.png` | `cn/image/chaldea_gate/幕间物语.png`（200×68） | 迦门页的幕间物语页签，thr 0.08；**已是预裁图**（源 pipeline crop `[776,210,200,68]`），不要再裁 |
| `chaldea_gate/前往幕间物语.png` | 本项目 MuMu 国服实机截图（`debug/mcp/diag-map.jpg`，1280×720，裁图 160×66；透明 mask 仅含深蓝文字/图标与按钮暗描边，排除亮底避免白屏误匹配） | 专属地图左上「前往幕间物语」按钮；地图判定 `isOnMap` 与返回列表点击的唯一证据，ROI `(0,90,195,95)`，thr 0.08 |
| `后退按钮.png` | `cn/image/后退按钮.png`（129×31） | 幕间列表/专属地图返回，thr 0.08 |
| `battle/是.png` | `cn/image/battle/是.png` | 跳过剧情确认弹窗，thr 0.08 |
| `battle/开始.png` | `cn/image/开始.png`（MaaFgo `进本-编队提示-点击开始`） | 幕间点击条目后的「是否开始关卡」确认框，thr 0.08 |
| `free_quest/clear.png` | `base/image/free_quest/clear.png`（116×23） | 专属地图行完成角标（总列表模式不用），thr 0.1 |

`giftbox/` 取自 **MaaFgo**（AGPL-3.0）`assets/resource/{cn,base}/image/整理礼物盒/`；
`mail/` 取自 **FGO-py**（AGPL-3.0）`fgoImage/mail/`。
两者对应 `docs/interlude-plan.md` 之外的「整理礼物盒」任务，来源逐条登记：

| 文件 | 来源文件 | 用途 |
|---|---|---|
| `giftbox/礼物盒界面标志.png` | MaaFgo `cn/image/整理礼物盒/礼物盒界面标志.png` | 礼物盒界面标志，ROI `(189,5,328,145)` |
| `giftbox/全部领取按钮可领取.png` | MaaFgo `cn/image/整理礼物盒/全部领取按钮可领取.png` | 「全部领取」可点，ROI `(1047,193,120,53)` |
| `giftbox/全部领取按钮已领完.png` | MaaFgo `cn/image/整理礼物盒/全部领取按钮已领完.png` | 「全部领取」已灰，停机证据 |
| `giftbox/礼物盒已满提示.png` | MaaFgo `cn/image/整理礼物盒/礼物盒已满提示.png` | 持有上限弹窗，ROI `(785,389,287,130)` |
| `giftbox/领取确认按钮.png` | MaaFgo `cn/image/整理礼物盒/领取确认按钮.png` | 确认弹窗右侧「领取」，ROI `(700,518,271,79)`（左侧「取消」必须排除） |
| `giftbox/筛选面板决定按钮.png` | MaaFgo `cn/image/整理礼物盒/筛选面板决定按钮.png` | 筛选「决定」 |
| `giftbox/初始设定按钮.png` | MaaFgo `cn/image/整理礼物盒/初始设定按钮.png` | 筛选重置 |
| `giftbox/3星未选中.png`、`4星未选中.png`、`5星未选中.png` | MaaFgo `cn/image/整理礼物盒/<同名>.png` | 筛选星级选中态 |
| `giftbox/勾选框未选中.png`、`勾选框已选中.png` | MaaFgo `base/image/整理礼物盒/<同名>.png` | 狗粮行勾选框状态 |
| `giftbox/三星狗粮图标.png`、`四星狗粮图标.png`、`五星狗粮图标.png` | MaaFgo `base/image/整理礼物盒/<同名>.png` | 按星级定位左列狗粮行 |
| `mail/1.png`–`mail/6.png`、`mail/unused/7.png`–`9.png` | FGO-py `fgoImage/mail/<同名>.png` | 堆叠数 ×N 徽标兜底（`findMail` ROI `(73,166,920,720)`） |

**文字模板规范（2026-12-18 用户定版）**：静态 UI 文本（标题/按钮/弹窗文案/标签/提示）
一律做带 alpha mask 的模板——PNG 只保留字芯（或字芯+深色描边）不透明，其余全透明
（`TemplateStore.load` 以 alpha>127 作 mask，SQDIFF_NORMED 忽略透明区）；禁止整块矩形
截图直接匹配文字。多外观（扫光/渐变/不同文案变体）用多个同 ROI 模板，不靠放宽阈值。
新增文字模板须登记来源截图/裁剪与正负样本分数后再删除对应 OCR。

注意：MaaFgo pipeline 的阈值是 CCOEFF_NORMED（**越高越像**，0.65~0.9）；
本工程 `ctx.match` 是 SQDIFF_NORMED（**越低越像**），移植时阈值换算为 0.05~0.15，
不能照抄数值（见 `games/fgo/core/task_mail.zig` 注释）。

`lottery/` 取自 **MaaFgo**（AGPL-3.0）`assets/resource/base/image/无限池/`（国服按钮模板在 base 层）：

| 文件 | 来源文件 | 用途 |
|---|---|---|
| `lottery/lottery_details_cn.png` | `base/image/无限池/lottery_details_cn.png` | 奖池页「抽奖详情」标志，ROI `(234,607,365,113)` |
| `lottery/draw_one_cn.png` | `base/image/无限池/draw_one_cn.png` | 单抽按钮/数量，ROI `(63,397,211,130)` |
| `lottery/draw_ten_cn.png` | `base/image/无限池/draw_ten_cn.png` | 十抽按钮/数量，ROI `(322,394,224,126)` |
| `lottery/draw100_ch.png` | `base/image/无限池/draw100_ch.png` | 百抽按钮/数量，ROI `(299,386,258,134)` |
| `lottery/result_return_cn.png` | `base/image/无限池/result_return_cn.png` | 抽取结果页「返回」，ROI `(12,4,165,80)` |

| `lottery/final_supply_banner.png`、`lottery/final_supply_banner_top.png` | MaaFgo `base/image/无限池/<同名>.png` | 最终物资补给作战横幅，ROI `(356,101,580,473)` |
| `lottery/draw100_help_close_cn.png` | MaaFgo `base/image/无限池/draw100_help_close_cn.png` | 百抽教学关闭叉号，ROI `(1204,0,76,79)` |

阈值同为 CCOEFF→SQDIFF 换算（见上节注记）。

`inventory/` 取自 **MaaFgo**（AGPL-3.0）`assets/resource/{cn,base}/image/`，
用于「构建从者库」的进池导航、小图标布局与行相位检测：

| 文件 | 来源文件 | 用途 |
|---|---|---|
| `inventory/menu.png` | MaaFgo `cn/image/菜单.png` | 主界面 MENU 抽屉，ROI `(1089,599,191,86)` |
| `inventory/formation.png` | MaaFgo `base/image/team/编队.png` | 编队菜单入口，ROI `(185,521,235,178)` |
| `inventory/servant_list_entry.png` | MaaFgo `cn/image/强化从者/英灵一览模块.png` | 「灵基一览」入口，ROI `(640,67,598,526)` |
| `inventory/filter_all.png`、`inventory/filter_all_inventory.png` | MaaFgo `cn/image/强化从者/无活动筛选.png`、`无活动筛选-英灵一览仓库用.png` | 筛选「全部/ALL」状态，ROI `(624,80,276,85)` |
| `inventory/filter_servant_unselected.png` | MaaFgo `cn/image/整理礼物盒/变还_从者未选中.png` | 筛选面板「从者」分类，ROI `(108,28,433,617)` |
| `inventory/filter_reset.png` | MaaFgo `cn/image/整理礼物盒/初始设定按钮.png` | 回到初始设定（全量列表） |
| `inventory/filter_confirm.png` | MaaFgo `cn/image/整理礼物盒/贩卖-筛选决定按钮.png` | 筛选「决定」 |
| `inventory/icon_scale_small.png` | MaaFgo `base/image/整理礼物盒/图标缩放按钮小.png` | 小图标布局确认（每行 8 张），ROI `(2,598,110,122)` |
| `inventory/rarity1_0.png` | MaaFgo `base/image/个人库存/稀有度/rarity1_0.png` | 星级锚点求 8 列行相位（绿幕须在运行时转 mask） |
| `inventory/rarity4_0.png` | MaaFgo `base/image/个人库存/稀有度/rarity4_0.png` | 羁绊礼装短列表行相位（同绿幕 mask） |
| `inventory/equip_bond_checkbox.png` | MaaFgo `cn/image/EquipFaces/羁绊效果礼装勾选项.png`（base 版 138×27） | 礼装筛选「羁绊效果」勾选项，ROI `(160,90,900,500)` |
| `礼装星标` 复用 `giftbox/5星未选中.png`、`giftbox/4星未选中.png` | 见 `giftbox/` 表 | 礼装「全部四五星」筛选 |

`EquipFaces/礼装类别筛选项/`（8 张，通常/羁绊礼装/活动报酬/活动召唤/纪念配布/达芬奇工坊/经验值礼装/巧克力）取自 **MaaFgo**（AGPL-3.0）`assets/resource/cn/image/EquipFaces/礼装类别筛选项/`，用于概念礼装选择页的类别筛选。

`EquipFaces/list/`（1248 张，`f_*.png`，147×56）取自 **MaaFgo**（AGPL-3.0）
`assets/resource/base/image/EquipFaces/list/`，供礼装扫描与羁绊补齐的礼装定位使用；
本工程不复制其 `EquipFaces/team/`（编队复核用，本次最小闭环只填空位不识别已有礼装）。
`bond_fill/` 取自 **MaaFgo**（AGPL-3.0）`battle/{配置变更,编队决定,助战标记}.png`、
`从者技能强化/卸下.png`、`EquipFaces/{礼装决定,满破判断}.png`、
`整理礼物盒/图标缩放按钮大.png`，用于编队页定界/提交与礼装操作。
`bond_fill/编成限制.png`（140×35，遮罩金色标题文字）与 `bond_fill/编队限制.png`（112×30，遮罩卡片徽标黄色文字）为本项目 MuMu 国服实机截图裁剪的透明 mask 模板，用于在 OCR 读空的受限编队说明/队伍确认页识别 `hasRestrictedFormationBanner`（实机命中 ≤0.001，普通编队/战斗/列表 ≥0.22），thr 0.08。

`enhance/` 取自 **MaaFgo**（AGPL-3.0）`assets/resource/{cn,base}/image/`
下的 `强化从者/` 与 `从者技能强化/`（以及根目录 `决定.png`/`实行按钮.png`），
用于「强化从者 / 技能升级 / 被动升级」三任务：导航标志、自动填充、强化/确认/
完成/素材不足按钮、技能与追加技能界面识别。阈值 CCOEFF 0.8→SQDIFF 约 0.14。

`enhance/recommend_btn_on.png`（82×19，青白字字芯 `cyan` mask）为本项目 MuMu 国服实机截图 `debug/mcp/observations/mcp-1797663512908-2.jpg` 归一化裁剪 `(1048,159,82,19)`（「推荐选择」按钮启用态 + 自动配置ON；原 MaaFgo `recommend_btn.png` 为自动配置OFF 状态，启用态实测分数 0.098 接近阈值）；自采，不来自参考项目。正：启用态 0.0000；负：满级置灰态 0.2298；`auto` 推荐选择填充用，thr 0.08。

`enhance/filter_btn_active.png`（80×34，白字字芯 mask）为本项目 MuMu 国服实机截图 `debug/mcp/observations/mcp-1797662191483-2.jpg` 归一化裁剪 `(938,112,80,34)`（从者选择列表「筛选」按钮激活态橙底白字；原 MaaFgo `filter_btn.png` 为蓝底未激活态，筛选生效时橙底不再命中）；自采，不来自参考项目。正：从者选择列表激活态 0.0000、灵基一览激活态 0.0024；负：编制菜单全屏 0.0083、筛选面板打开全屏 0.0154；`resetFilter` 打开筛选面板用，thr 0.006。

`enhance/recommend_close.png`（88×52，灰字字芯 `gray` mask）为本项目 MuMu 国服实机截图 `debug/mcp/observations/mcp-1797673055073-2.jpg` 归一化裁剪 `(392,606,88,52)`（推荐素材选择对话框左下「关闭」按钮）；自采，不来自参考项目。正：对话框 0.0000；负：同对话框其它按钮 0.147~0.252、合成页 0.0667、已选强化页 0.0909、活动提示弹窗同位置「关闭」0.0257（同为关闭按钮可用）；`auto` 推荐无狗粮提示关闭后清掉底层对话框用，ROI `(300,590,320,90)`，thr 0.04。

`enhance/card_cap_unselectable.png`（92×38，`125,125,255,0` 白灰字芯 mask，opaque 275/3496）为本项目 MuMu 国服实机截图 `debug/mcp/observations/mcp-1797694753260-2.jpg` 裁剪 `(86,235,92,38)`（素材选择页首格「已达上限 / 不可选对象」遮罩文案）；自采。正：原帧 0.0000、滚动帧 col1 0.0085、col2 0.0100；负：强化页 0.0783、主界面 0.1608、非选择对象 0.2198、筛选面板 0.2675；ROI `(70,185,130,140)`，thr 0.03。

`enhance/card_unselectable.png`（88×19，`125,125,255,0` 白灰字芯 mask，opaque 279/1672）为本项目 MuMu 国服实机截图 `debug/mcp/observations/mcp-1797694773303-2.jpg` 裁剪 `(88,321,88,19)`（素材选择页「非选择对象」遮罩文案）；自采。正：原帧 0.0000；负：强化页 0.0637、主界面 0.1517、已达上限不可选 0.1753~0.2161、筛选面板 0.2691；ROI `(70,185,130,140)`，thr 0.03。

从者头像模板 `servant_face/f_*.png`（2572 张，158×158）与图鉴 `servant_list.json`
同样源自 **MaaFgo**（AGPL-3.0）：本仓库内嵌格式转换后的
`games/fgo/tables/servantlist.tsv`（见 `games/fgo/tools/gen_servantlist.ps1`）；头像模板已逐字节复制进主目录（与 MaaFgo 一致），
不再依赖 `-templates-fallback` 即可自足运行；打包阶段需按许可证要求一并分发。

其余模板已在本目录（FGO-py 派生，AGPL-3.0，已登记）。

## 地图导航 / 结算模板（2026-12-13 追加）

| 目录 | 文件 | 来源 | 许可证 / 说明 |
|---|---|---|---|
| `map/` | `entrance/*.png`（28）、`atlas/*.png`（22）、`0.png`/`1.png`/`2.png`/`3.png`/`5.png` | FGO-py 派生 | AGPL-3.0，已登记 |
| `map/` | `chapter_entry.png`、`quest_node_mark.png`、`quest_node.png`、`quest_enter.png` | MuMu 国服实机截图裁剪 | 自采，无第三方来源 |
| `main_story/` | `next.png`、`next_mask.png`（cn 版）、`next_cn.png`、`next_1280.png` | MaaFgo `assets/resource/{cn,base}/image/main_story/` | AGPL-3.0；`next_cn/next_1280` 为 mask 合并/缩放后的派生 |
| `support/` | `npcflag.png`、`npc.png` | MaaFgo `assets/resource/base/image/support/助战编入确认.png` / `助战NPC.png` | AGPL-3.0；`npcflag` 另有一版从国服截图裁剪以匹配当前布局 |
| `class/` | 48 个职阶模板（`0-0.png` 等） | FGO-py 派生 | AGPL-3.0；必须放主目录，因 `TemplateStore.names()` 不扫 fallback，否则从者身份识别失败导致技能/宝具全跳过 |
| `class125/`、`class75/` | 各 48 张（`0-0.png` 等） | 由 `class/` 经 OpenCV 5.1.0 `cv::resize(INTER_CUBIC)` 预生成 | AGPL-3.0 派生；运行时直接加载，避免自写插值器与 FGO-py `cv2.resize` 口径不一致（实测 1.25 倍职阶匹配分数会从 ~0.19 恶化到 ~0.85） |
| `servant/` | 435–477 号从者的 `portrait.png` / `card.png` | FGO-py `fgoImage/servant/<id>/`（AGPL-3.0） | 场上身份识别用 63px portrait 切片、指令卡归属用 47px card 切片；新从者缺失会被判 0 而跳过技能/宝具，故补入主目录 |
| `servant/` | 478–487 号从者的 `portrait.png` / `card.png` | 茹西教王的理想鄉 Kazemai（AGPL-3.0，FGO-py 同款图像源）；参数对拍反推后自生成 | 上游 FGO-py 元数据含这些从者但模板只到 477，故按同款裁剪参数从 Kazemai Face/Commands 图补齐；脚本 `games/fgo/tools/gen_servant_templates.zig`（只补缺漏），来源见 `SOURCES.md` |
| 根目录 | `listbar.png`、`dropitem.png` | FGO-py 派生（`dropitem` 取自 `cn/` 区服覆盖） | AGPL-3.0 |
| `settle/` | `result_title.png`、`tap_hint.png`、`loot_title.png`、`next_step.png`、`dialog_close.png`、`continue_title.png`、`continue_close.png` | MuMu 国服实机截图裁剪（战斗结果/牵绊/战利品/连续对话框） | 自采，无第三方来源 |
| `battle/跳过文字.png` | 剧情页右上「跳过 ▶」按钮（94×28，2026-12-19 重裁 `1160,26,94,28` + `230,230,255,0` 严格纯白字芯 mask，opaque 474/2632） | MuMu 国服黑底剧情实机帧 `debug/mcp/battle_now.jpg` | 自采，无第三方来源；旧 54×26 版截掉 `跳` 左笔划且 `thr=0.3` 在战斗闪光误触，新模板黑底正样本 0.0000、亮云正样本 0.0011、非白屏负样本 ≥0.0397（白屏由 `hasSkipContrast` 拒绝），`skip_search=(1148,16,118,48)`、`thr=0.015` |
| `menu_cn.png` | 主界面右下「菜单」按钮（163×63） | MuMu 国服实机截图裁剪 | 自采，无第三方来源；旧 `menu` 模板与国服 UI 分数 1.36，主界面判定改用本模板 |

> 直接拷贝的第三方资源仅用于本项目内部识别比对，来源与许可证如上；参考克隆保持只读。


## 文字 mask 模板（2026-12-18 静态 OCR 替换）

以下模板均按「文字模板规范」生成：仅保留字芯/描边或深色文字像素为不透明，其余全透明；
匹配阈值均为 SQDIFF_NORMED（越低越像），并已做正/负样本对拍后才替换对应 OCR。

| 文件 | 来源/裁剪 | 正样本 / 负样本对拍（score）与用途 |
|---|---|---|
| `support/header_select.png`（220×58） | fgo-davinci-workshop（MIT）`support_extra_class_filter_closed_cn.png` 归一化 1280×720 裁剪 | 正：该页 0.0000、实机 `back_int1.jpg` 0.0024；负：幕间列表 0.0816、编制/队伍编制页 0.071~0.079、战斗帧 ≥0.81；`isChooseFriend`/导航 atSupport，thr 0.05 |
| `support/back_text.png`（130×48） | 同上，左上「返回」深色字 mask | 正：0.0084 / 实机 0.0135；负：地图/关闭/编队页 ≥0.20，`findBack`，thr 0.10 |
| `battle/menu_title.png`（164×44） | MuMu 国服实机截图（2026-12-18 战斗菜单帧，1280×720 归一化）紧贴标题裁剪 `(556,90,164,44)`，仅保留亮度≥100 的字芯/蓝描边 | 正：实机菜单 0.0066；负：R 帧关闭菜单后 ROI 内 1.408~1.449（旧 210×62 版把标题上方亮背景裁入 mask，暗背景战斗里误匹配「撤退」白按钮导致菜单无法确认）；`findBattleMenuClose` 标题确认 + 叉号定位，thr 0.12 |
| `battle/setting_skill.png`、`setting_np.png`、`setting_shorten.png` | 同上（战斗菜单三行设置标签） | 正：各 0.0000；负：动画/技能页 ≥0.22；`turn.ensureBattleSettingsOptimal`，thr 0.10 |
| `battle/toggle_on.png`（52×48） | 同上（「缩短敌人消失时间」开态圆钮） | 正：0.0000；关态 0.17；`isBattleToggleOn` 辅助，thr 0.10 |
| `battle/card_sealed_text.png`（152×42） | fgo-davinci-workshop（MIT）CN 实拍 `battle_command_cn_seal.png` 归一化 1280×720 裁剪 `(336,484,152,42)`（「指令卡封印」白芯+暗描边 mask） | 正：封印卡 0.0000，另一张封印卡 0.010；负：未封印卡 0.307~0.471、受限确认页 ≥0.159、菜单/战斗动画 ≥0.39；`isCardSealed` 全卡色通用判定，thr 0.10 |
| `battle/retreat_decide.png`（125×48） | MuMu 国服截图 `battle_retreat_confirm_1280.jpg`；另用 MaaFgo fixture `interlude/cn_retreat_confirmation.png`（AGPL-3.0）交叉对拍 | 正：0.0000 / 0.0170；负：动画帧 ≥0.42；`task_interlude.retreatAfterDefeat` 确认按钮，thr 0.10 |
| `battle/retreated_title.png`（300×55） | MuMu 国服截图 `after_retreat_1280.jpg`（已从任务中撤退） | 正：0.0000；用于撤退成功页判定，thr 0.10 |
| `popup/close_text.png`（150×62） | 同上（「关闭」深色字 mask） | 正：after_retreat 0.0000；负：好友上限/战利品/列表/弹窗 ≥0.10（常用 thr 0.15）；`findCenterClose` |
| `battle/restriction_members.png`（228×42） | 国服实机弹窗帧（2026-12-18 受限队伍确认页，2560×1440 归一化）裁剪 `(526,76,228,42)`：白芯（luma>=190）＋暗描边（luma<=100 邻接）mask | 正：0.0000；负：无弹窗受限确认页 0.1365、队伍编制页 0.1551、菜单/战斗 ≥0.37（旧 290×62 仅白芯版在亮底确认页 0.012 误命中）；`hasRestriction`，thr 0.08 |
| `popup/cancel_text2.png`、`confirm_text2.png`（150×60） | 同上（弹窗双按钮「取消/确定」字芯 mask） | 正：各 0.0000；负：其他帧 ≥0.23；`findRestrictionClose` 定位点击中心 |
| `battle/fixed_badge_members.png`（175×35） | MuMu 国服截图 `after_watch_alert2_1280.jpg`（双人战「出击成员固定」徽标） | 正：双人战 0.0000；负：普通确认页 0.089、单骑 0.180、受限页 0.304；`isFixedSupportFormationPage`，thr 0.06 |
| `battle/slot_select_text.png`（62×36） | 同上（`watch_end_1280.jpg` 背景空槽「选择」） | 正：0.0000；负：助战已选确认页 0.169、编队页 ≥1.2；`hasThirdSlotSelect`/formation_ui 空助战位兜底，thr 0.08 |
| `battle/loading_text.png`（105×42） | MuMu 国服截图 `tabfailed_now_1280.jpg`（右下「加载中..」） | 正：0.0000；负：战斗动画 ≥0.78；`isLoading`，thr 0.10 |
| `formation/support_slot_text.png`（100×45） | MuMu 国服截图 `interlude_test4_end_1280.jpg`（空助战位「支援」） | 正：0.0000；负：助战已选确认页 0.178、编队/受限页 ≥0.76；`hasThirdSlotSelect`/formation_ui，thr 0.10 |
| `battle/skill_use_title.png`（190×52） | fgo-davinci-workshop（MIT）`battle_skill_use_dialog_cn_confirm.png` | 正：0.0064；负：战斗动画 0.147；`checkSkillConfirmDialog` 标题确认，thr 0.10 |
| `popup/friend_end_text.png`（247×55） | MaaFgo（AGPL-3.0）`cn/image/好友结束.png` 深色「结束」字 mask | 正：合成好友按钮 0.0000；负：同弹窗右侧 0.797、好友上限页（无匹配）极大值；`findFriendRequestDecline`/`isSettling`/`settleBattle`，thr 0.10 |
| `popup/exit_text.png`（116×49） | MaaFgo（AGPL-3.0）`cn/image/退出.png` 深色「退出」字 mask | 仅用于 `findCenterClose` 的兜底（正样本未在实机遇到，负样本 ≥0.70）；thr 0.10 |
| `popup/manage_room_text.png`（104×42） | MuMu 官方地图截图 `shot_main2.png`（2560×1440 归一化 1280×720，左上「管理室」深蓝字） | 正：0.0000；负：关闭/编队/列表页 ≥0.73、动画帧 0.18；`findManageRoom`，thr 0.10 |
| `settle/result_title_text.png`（270×60） | fgo-davinci-workshop（MIT）`battle_result_bond_level_up_cn.jpg`（「战斗结果」白蓝字芯+深蓝描边） | 正：dv_bond 0.0054、dv_exp 0.0061；负：幕间列表 0.163、报酬/战利品/动画页 ≥0.21；`isBattleResult`/`isSettling`/`navigate.atSettle`，thr 0.10 |
| `settle/quest_done_title.png`、`reward_got_title.png` | MaaFgo fixture（AGPL-3.0）`main_story/cn_quest_complete_reward.png`（任务完成/获得报酬） | 正：0.0000；负：动画帧 ≥0.19、列表 0.067（`hasTapHint` 另要求非列表/无返回）；thr 0.10 |
| `settle/bond_level_up_title.png`、`level_up_title.png` | fgo-davinci-workshop（MIT）`battle_result_bond_level_up_cn.jpg` / `battle_result_exp_level_up_cn.png` | 正：0.0000 / 0.0671；负：动画帧 ≥0.72 / ≥0.25、列表 ≥0.21；`settleBattle`，thr 0.10 |
| `settle/tap_hint_core.png`（295×48） | 国服战斗结果/牵绊/报酬正样本字芯 mask（dv_bond/dv_exp/quest_reward 与 MaaFgo cn_quest_complete_reward 同源对拍） | 正：0.0000 / 0.0303 / 0.0140；负：动画帧 ≥0.2267、战利品/技能页 ≥0.45；`hasTapHintBottom`/settleBattle/findScreenAdvanceHint，thr 0.10 |
| `settle/next_step_text.png`（230×80）、`next_step_text2.png`（122×62） | fgo-davinci-workshop（MIT）战利品结算截图（右下「下一步」） | 正：dv_loot 0.0000 / 0.0447；负：动画帧 ≥0.281/0.255；`settleBattle`，thr 0.10 |
| `settle/quest_abort_yes_text.png`（270×70） | 由既有 `settle/quest_abort_yes.png` 深色「是」字生成的 mask | 正：合成按钮帧 0.0000；负：战利品/列表/动画/弹窗帧 ≥0.266；`hasQuestAbortConfirm`，thr 0.10（替代整块白胶囊模板，避免胜利结算白按钮误命中） |
| `tutorial_advance_text.png`（250×52） | MaaFgo fixture（AGPL-3.0）`main_story/cn_battle_tutorial_forward.png`（「前进」字芯 mask） | 正：0.0128（完整按钮模板 tutorial_advance 0.0005）；负：战斗动画 ≥0.66；`findTutorialAdvance`，thr 0.10 |


## 强化任务（`rankup/`）自采模板（2026-12-18）

`games/fgo/flows/rankup_quest/` 使用；全部来自本项目 MuMu 国服实机截图（2560×1440 归一化
1280×720），不复制任何参考项目图片资源：

| 文件 | 来源/裁剪与 mask | 正样本 / 负样本对拍（score）与用途 |
|---|---|---|
| `rankup/page_title.png`（224×62） | MuMu 实机截图 `rankup_list_top.jpg` 归一化裁剪 `(1052,2,224,62)`；白字字芯（luma≥222、min≥200、chroma≤38）+ 2px 内深色描边（luma≤155），避免纯白底误命中 | 正：强化任务列表 0.00025~0.00124；负：助战选择页 0.122；`isListPage`，thr 0.08 |
| `rankup/gate_entry.png`（196×52） | `initial.jpg` 归一化裁剪 `(910,198,196,52)`（迦勒底之门页「强化任务」入口）；白字字芯 + 红底暗描边 | 正：迦勒底之门页 0.00383；负：强化任务列表 0.206；`enterRankupFromGate` 点击入口 |
| `rankup/row_anchor.png`（76×21） | `rankup_list_top.jpg` 裁剪 `(780,132,76,21)`（卡片「强化关卡」标签）；白字字芯 + 2px 邻接橙底暗边，避免纯白/浅色背景误命中 | 正：可进入行 0.0025~0.0155；负：整卡置灰的锁定行文字为「达到灵基再临第4阶段 开放」且被整卡亮度过滤（`ROW_CARD_BODY` ROI `meanLuma≥120`/`medianVal≥150`，实测亮卡 156~159/198~200，灰卡 80/93~100）；`scanList` `matchAll`，thr 0.08 |
| `rankup/locked_anchor.png`（244×36） | `rankup_scroll_12.jpg` 归一化裁剪 `(772,265,244,36)`（整卡置灰的锁定行标题「达到灵基再临第4阶段 开放」）；中性灰字芯 + 2px 暖暗底色轮廓 | 正：锁定行 0.0051（阈值 0.05 下当前屏只命中真实锁定行）；仅用于 `scanList`/`getLayout` 滚动签名定位；锁定行不参与选关——整片发灰由整卡信息区亮度直接排除（与标题无关） |
| `settle/skill_power_up_title.png`（502×42） | 卡点现场 `debug/mcp/runs/1/last.jpg`（MuMu 实机 2560×1440）归一化后裁剪 `(568,178,502,42)`（「技能 获得强化」字芯 mask：R≥215/G≥165/B≤150/R−B≥70）；自采，不来自参考项目 | 正：卡点插页 0.0004；负：强化任务列表 0.131、普通战斗 0.128、活动公告 0.116；`hasSettleTitle`/`settleUntilList` 奖励插页优先推进，thr 0.02 |
| `scrollbar/thumb_top.png`（25×20） | 自采 `debug/mcp/observations/farm_start.jpg` 归一化裁剪 `(1245,94,25,20)`，`bright-rim` mask（406/500 不透明）；**只取上尖端**，兼容不同长度滑块 | 正：强化任务顶部短滑块 0.0000、底部短滑块 0.0005、迦勒底之门 185px 长滑块 0.0023；负：菜单按钮边沿 0.0430、`after_bridge_death` 0.0583、其他非列表页 ≥0.2908；公共滚动条定位/回顶确认，thr 0.02 |
| `scrollbar/thumb_bottom.png`（25×20） | 自采 `debug/mcp/observations/farm_start.jpg` 归一化裁剪 `(1245,129,25,20)`，`bright-rim` mask（391/500 不透明）；**只取下尖端**，兼容不同长度滑块 | 正：强化任务顶部短滑块 0.0000、底部短滑块 0.0036、迦勒底之门 185px 长滑块 0.0019；负：菜单按钮边沿 0.0482、`after_bridge_death` 0.0663、其他非列表页 ≥0.2654；公共滚动条兜底拖动/判底，thr 0.02 |

**整卡发灰与任务进行度判定（`imageStats`）**：整片发灰的卡片（不论标题）不能进入——对行矩形派生的整卡信息区 ROI `(row.x+164, row.y+9, 290, 115)` 取 `imageStats`，实测亮色可进入卡 `meanLuma≈156~159 / medianVal≈198~200`，整片发灰卡 `≈80 / 93~100`，阈值取 `meanLuma≥120 && medianVal≥150`。卡片「任务进行度」有 3 个箭头（左到右填充），
蓝色为已打进度、灰色为未打进度。流程按行矩形派生最右侧箭头 ROI
`(row.x+330, row.y+72, 34, 38)`，实测中位饱和度：灰色（未完成仍有进度可打）42.4~43.3，
蓝色（进度打满应跳过）约 101，阈值取 68；只用最右箭头颜色判定是否已全部打完。列表回顶/到底改用 `row_anchor` + `locked_anchor` 的纵坐标集合签名（卡片闪光动画会让整帧像素指纹在静止帧也变化）。

## 每日任务 / 种树 / 召唤补充 / 冠位戴冠战模板（2026-12-19 追加）

除 `grand/popup_enter.png` 取自 **fgo-davinci-workshop**（MIT）外，以下全部为本项目 MuMu 国服实机截图（归一化 1280×720）自采，无其他第三方来源。实底有色按钮/铭牌/弹窗标题使用 `none`（实测仅保留白字芯时在亮底或主界面易误匹配至 0.004~0.044，改用实底+文字后负样本均 ≥0.15~0.85）；纯白前景箭头/文字/图标使用 `white`（`r,g,b>=200`）；灰态按钮使用 `gray`；黄字使用 `yellow-soft`。

### `summon/` 补充
| 文件 | 裁剪 `(x,y,w,h)` / 规则 | 正 / 负 SQDIFF 与用途 |
|---|---|---|
| `summon/prev_arrow.png` | `(14,316,54,78)` `white` | 正：0.0000 / 实机 0.0011~0.0437；负：结果/动画 ≥2.76；左侧切卡池箭头，thr 0.08 |
| `summon/story_badge.png` | `(696,278,200,44)` `none` | 正：0.0000；负：福袋/U-Olga/友情/Draco/英灵极点/任务/主界面 0.6096~0.8500；剧情召唤蓝底「剧情」铭牌，扫到即停止左切，thr 0.08 |

### `mission/` 御主任务栏
| 文件 | 裁剪 `(x,y,w,h)` / 规则 | 正 / 负 SQDIFF 与用途 |
|---|---|---|
| `mission/entry.png` | `(488,646,58,52)` `none` | 正：0.0000；负：0.2655；主界面右下御主任务入口，thr 0.05 |
| `mission/page_title.png` | `(1062,8,202,52)` `white` | 正：0.0000；负：0.1256；任务页右上标题，thr 0.05 |
| `mission/claim_all_ready.png` | `(1126,196,106,28)` `white` | 正：0.0000；负：灰态 0.4915；亮绿「统一领取」，thr 0.05 |
| `mission/claim_all_disabled.png` | `(1126,196,106,28)` `gray` | 正：0.0000 / 实机 0.00024；负：0.1109；暗绿不可领取态，thr 0.05 |
| `mission/claim_confirm_title.png` | `(432,28,136,42)` `none` | 正：0.0000；负：0.2059 / 0.5239；「领取确认」弹窗标题，thr 0.05 |
| `mission/claim_confirm_btn.png` | `(794,604,94,44)` `none` | 正：0.0000；负：0.2397 / 0.2523；确认弹窗右侧「领取」，thr 0.05 |
| `mission/tab_{daily,weekly,special,limited}_{on,off}.png` | `y=122,w=68,h=34`（`x=598/732/866/1002`）`none` | 正：0.0000~0.00045；负（专属窄 ROI）：0.1325~0.1722；4 页签选中/未选中态，thr 0.05 |

### `tree/` 种树存体力
| 文件 | 裁剪 `(x,y,w,h)` / 规则 | 正 / 负 SQDIFF 与用途 |
|---|---|---|
| `tree/ap_plus.png` | `(148,674,28,28)` `white` | 正：0.0000；负：0.3642；主界面左下体力 `+`，thr 0.06 |
| `tree/sapling_btn.png` | `(814,590,148,28)` `none` | 正：0.0000；负：0.2140；体力界面右下「兑换青铜树苗」，thr 0.06 |
| `tree/panel_close.png` | `(586,604,108,38)` `none` | 正：0.0000；负：0.1667；体力界面关闭，thr 0.06 |
| `tree/exchange_title.png` | `(482,76,124,36)` `none` | 正：0.0000；负：0.1971 / 0.1992；「青铜果实」交换弹窗专属标题，thr 0.06 |
| `tree/qty_plus.png` | `(884,260,50,50)` `none` | 正：0.0000；负：0.2471；交换弹窗蓝色 `+`，thr 0.06 |
| `tree/qty_max.png` | `(968,238,56,32)` `none` | 正：0.0000；负：0.4871；交换弹窗「最大」，thr 0.06 |
| `tree/exchange_confirm.png` | `(774,588,80,38)` `none` | 正：0.0000；负：0.1571；交换弹窗「交换」，thr 0.06 |
| `tree/exchange_cancel.png` | `(424,588,80,38)` `none` | 正：0.0000；负：0.2617 / 0.2944；交换弹窗「取消」，thr 0.06 |

### `grand/` 冠位戴冠战
| 文件 | 来源 / 裁剪 `(x,y,w,h)` / 规则 | 正 / 负 SQDIFF 与用途 |
|---|---|---|
| `grand/entry.png` | `(768,364,248,66)` `yellow-soft` | 正：0.0000 / 实机 0.0017~0.0020；负：0.0588；主界面右侧入口，thr 0.03 |
| `grand/page_title.png` | `(986,6,264,48)` `white` | 正：0.0000；负：0.0965 / 0.1137；冠位页右上标题，thr 0.06 |
| `grand/challenge_btn.png` | `(962,544,114,48)` `none` | 正：0.0000 / 实机 0.0012；负：0.5214~0.5990；红色「挑战」按钮，thr 0.06 |
| `grand/locked_btn.png` | `(972,552,94,34)` `none` | 正：0.0000；负：挑战态 0.6418 / 主界面 1.0000；暗灰「未开放」按钮，thr 0.06 |
| `grand/class_up.png` / `class_down.png` | `(184,212/456,84,46)` `white` | 正：0.0000；负：0.0440 / 0.0714；职阶轮播上下箭头，thr 0.03 |
| `grand/class_{saber,archer,lancer,rider,assassin,berserker,ex1,ex2}.png` | `(58,316,78,78)` `white` | 正：各 0.0000；9×9 跨职阶最差负样本 0.0669~0.3223；thr 0.03 |
| `grand/class_caster.png` | `(58,316,78,78)` `none` | 正：0.0000；负：0.4386~0.5101（当前账号术冠未开放置灰）；thr 0.03 |
| `grand/pod_zero_banner.png` | `(934,594,80,26)` `yellow-soft` | 正：0.0000；负：0.0630 / 0.0796；挑战按钮下方「无消耗」，thr 0.05 |
| `grand/pod_cost_zero.png` | `(889,207,49,28)` `none` | 正：0.0000 / 0.0062；负：0.1540；钻研战卡片内 `[罐] 0`，thr 0.05 |
| `grand/pod_hud_icon.png` | `(323,660,26,26)` `white` | 正：0.0000 / 实机 0.00023 / 冠位页 0.0083；负：0.1144~0.8565（战斗胜利页白字处会误匹配 0.0070，故仅限已确认 `grand/page_title` 或主界面时读数，绝不能单独用于结算判毕）；左下风暴罐图标（右侧紧跟 X/9 OCR），thr 0.05 |
| `grand/diff_100_3.png` | `(1138,316,44,22)` `none` | 正：0.0000 / 实机 0.0160；负：`100★★` 0.2338、认定战 `100★` 0.5570、`100/100+/++` ≥0.2646；首选 `100★★★`，thr 0.08 |
| `grand/diff_100_2.png` | `(1138,124,44,22)` `none` | 正：0.0000 / 实机 0.0278；负：`100★★★` 0.2281、认定战 `100★` 0.5161、`100/100+/++` ≥0.2025；次选 `100★★`，thr 0.08 |
| `grand/ce_full_title.png` | `(476,148,328,38)` `none` | 正：0.0000；负：0.3726~0.4012；「概念礼装数已超上限。」弹窗标题，thr 0.06 |
| `grand/popup_enter.png` | **fgo-davinci-workshop**（MIT）`grand-cost-dialog.png` `(768,545,144,40)` `none` | 正：0.0000 / 实机 0.00017 / zero-cost 0.0036；负：0.1903~0.3091；出击确认「任务开始」按钮，thr 0.06 |
| `grand/popup_cancel.png` | `(368,545,144,40)` `none` | 正：0.0000；负：0.1580~0.1984；出击确认「取消」按钮，thr 0.06 |
| `grand/back_btn.png` | `(22,20,120,42)` `none` | 正：0.0000 / 轮播页 0.0021；负：主界面「通知」0.0813、任务/召唤「关闭」0.0745~0.0759；冠位页专属左上「返回」（通用后退按钮在该页 0.105），thr 0.03 |

### `equip_exp/` 礼装经验卡图带（bag_scan 盘点计数）
| 文件 | 裁剪 `(x,y,w,h)` / 规则 | 正 / 负 SQDIFF 与用途 |
|---|---|---|
| `equip_exp/dragon.png` | `(93,208,106,52)` `none`（2026-12-20 保管室礼装页实机帧裁剪） | 正：0.0000 / 跨页 0.0218；负（保管室从者页）：0.4438；紫龙经验卡图带，thr 0.08 |
| `equip_exp/sun.png` | `(93,402,106,40)` `none` | 正：0.0000 / 跨页 0.0001；负（芙芙页）：0.1591；金阳经验卡图带，thr 0.08 |
| `equip_exp/stairs.png` | `(225,402,106,40)` `none` | 正：0.0000 / 跨页 0.0001；负同上量级；蓝阶经验卡图带，thr 0.08 |
| `equip_exp/claw.png` | `(93,325,106,50)` `none`（2026-12-20 保管室礼装页赤爪经验卡帧） | 正：0.0000（源帧）；负（紫龙页）：0.4692；赤爪经验卡图带，thr 0.08 |
| `archive/fou_art.png` | `(93,338,106,44)` `none`（2026-12-20 保管室从者页底部芙芙卡帧） | 正：0.0000（源帧）；负（种火页）：0.2387；芙芙卡图带，thr 0.05 |

### `equip_ui/` 概念礼装列表卡面 UI（equip_scan 盘点）
全部采自 2026-12-21 国服实机帧（1280×720 归一化）：\`mcp-1797840115008-2.jpg\`（所持 4/5★ 列表）、\`mcp-1797839385025-2.jpg\`（1★ 50/50 区）、\`mcp-1797837302509-2.jpg\` / \`mcp-1797837368558-2.jpg\`（经验值礼装筛选）、\`mcp-1797838731469-2.jpg\`（礼装详情页）。模板均为本项目自采，不来自第三方。
| 文件 | 裁剪 `(x,y,w,h)` / 规则 | 正 / 负 SQDIFF 与用途 |
|---|---|---|
| `equip_ui/lock.png` | `(70,406,26,30)` `yellow`（所持 4★ 卡片左缘锁定图标） | 正：0.0013~0.0270；解锁卡同位置不命中；卡面左下角「锁定」，thr 0.04，仅在卡片几何左中位置匹配 |
| `equip_ui/equipped.png` | `(123,459,44,18)` `none`（「装备中」白色缎带徽标，含深色字） | 正：0.0008；负（无装备横幅）：0.12；thr 0.03；非纯文字模板，按静态徽标整体匹配 |
| `equip_ui/mlb_row.png` | `(140,586,58,16)` `yellow`（1★ 卡片满破 4 菱形行） | 正：0.000~0.004；负（未满破卡）：≥0.048（保管室偶见 0.019）；thr 0.03 |
| `equip_ui/mlb_low.png` | `(140,586,58,16)` `yellow`（同源 1★ 满破菱形，备用外观） | 正：0.000~0.004；负同 `mlb_row`；thr 0.025；与 `mlb_row` 取并集 |
| `equip_ui/stars1.png` | `(109,286,20,19)` `yellow`（1★ 单星） | 正：0.003~0.007；4★ 行内子匹配会被 `stars4` 覆盖；thr 0.025；必须叠加右侧对齐 + 行星带过滤，禁止全卡面裸匹配 |
| `equip_ui/stars2.png` | `(170,650,30,20)` `yellow`（2★ 连锁行） | 正：0.000（源帧 2★ 行）；未在更多 2★ 外观上复核；thr 0.03 |
| `equip_ui/stars3.png` | `(158,451,42,20)` `yellow`（3★ 星行） | 正：0.000~0.004；4★ 行内子匹配 0.009~0.018（会被更宽 `stars4` 覆盖）；负 ≥0.05；thr 0.025 |
| `equip_ui/stars4.png` | `(148,300,54,20)` `yellow`（4★ 星行，含新卡闪光外观） | 正：0.008~0.020（闪光行）/ 0.0077（普通行）；负 ≥0.05；thr 0.025 |
| `equip_ui/stars5.png` | 5★ 星行（源帧 `mcp-1797840115008-2.jpg`，实测命中 top-left x=388,y=680）`yellow` | 正：0.004（普通行）/ 0.021（闪光行）；5★ 行内取最宽模板；thr 0.025 |
| `equip_ui/detail_ability.png` | `(528,122,126,42)` `none`（礼装详情页「能力」标签） | 正：0.0000（详情页源帧）；负（列表页）：0.1429；仅作详情页打开/关闭守卫，thr 0.03 |

使用约束：星级行必须同时满足「右缘距卡面内容右缘 ±6px」和「y 在 native 行原点 +259 的星行带 ±10px」；满破菱形行可能被星行模板误配，同列 22px 内优先保留更靠下的命中。`equip_ui/lock`、`equipped` 只按卡片几何（`cardLeft/starY`）局部匹配，禁止全屏单独判定。

### `ce_filter/` 概念礼装筛选面板「种类」按钮（未选中蓝底，bag_scan 前置筛选）
全部采自 2026-12-20 国服实机帧 `inv_ce_filter.jpg`（1280×720 归一化，规约同 `archive/*_btn.png` 采用 `none` 同步区分未选中蓝底与选中白底）：
| 文件 | 裁剪 `(x,y,w,h)` / 规则 | 正 / 负 SQDIFF 与阈值 |
|---|---|---|
| `ce_filter/normal.png` | `(282,370,155,42)` `none` | 正：0.0000；负（从者筛选面板）：0.0191 / 0.0300；「通常」，thr 0.010 |
| `ce_filter/bond.png` | `(470,370,154,42)` `none` | 正：0.0000；负：0.0640 / 0.0726；「牵绊礼装」，thr 0.015 |
| `ce_filter/prism_adv.png` | `(657,370,155,42)` `none` | 正：0.0000；负：0.2621 / 0.2729；「魔力棱镜兑换·进阶关卡礼装」，thr 0.015 |
| `ce_filter/event.png` | `(845,370,155,42)` `none` | 正：0.0000；负：0.0475 / 0.0645；「活动礼装」，thr 0.015 |
| `ce_filter/event_summon.png` | `(282,451,155,42)` `none` | 正：0.0000；负：0.0974 / 0.1135；「活动召唤礼装」，thr 0.015 |
| `ce_filter/event_reward.png` | `(470,451,154,42)` `none` | 正：0.0000；负：0.0975 / 0.1147；「活动报酬礼装」，thr 0.015 |
| `ce_filter/exp.png` | `(657,451,155,42)` `none` | 正：0.0000；负：0.0900 / 0.0929；「经验值礼装」，thr 0.015 |
| `ce_filter/choco.png` | `(845,451,155,42)` `none` | 正：0.0000；负：0.1015 / 0.1019；「巧克力·回礼」，thr 0.015 |
| `inventory/filter_btn_blue.png` | `(928,111,102,38)` `none`（实机 `inv_ce_list.jpg`） | 正：0.0000 / 保管室跨页 0.0009；负（橙色激活筛选按钮）：0.4776；未激活蓝底「筛选」按钮，thr 0.03 |

### `stock/` 从者强化选择页右侧「所持栏位」矩阵锚点与页签（bag_scan 零扫卡直读）
全部采自 2026-12-20 国服实机帧 `enhance_servant_select_live.jpg` / `stock_tab2_real.jpg` / `stock_now.jpg`（1280×720 归一化）：
| 文件 | 裁剪 `(x,y,w,h)` / 规则 | 正 / 负 SQDIFF 与阈值 |
|---|---|---|
| `stock/header.png` | `(1044,182,106,24)` `none` | 正：0.0000；负（灵基一览礼装页）：0.2435；「所持栏位」标题锚点，thr 0.05 |
| `stock/tab_exp_active.png` | `(1045,210,70,42)` `none` | 正：0.0000；负（ATK/HP 激活帧）：0.0302 / 0.0417；「从者（经验值）」选中态，thr 0.015 |
| `stock/tab_atk_active.png` | `(1124,210,67,42)` `none` | 正：0.0000；负（EXP/HP 激活帧）：0.0264 / 0.0389；「芙芙（攻击力）」选中态，thr 0.015 |
| `stock/tab_hp_active.png` | `(1200,210,67,42)` `none` | 正：0.0000；负（EXP/ATK 激活帧）：0.0266 / 0.0301；「芙芙（生命值）」选中态，thr 0.015 |
| `stock/tab_{exp,atk,hp}_inactive.png` | 同上三组坐标 `none` | 未选中态点击锚点（与激活态互为负样本） |
| `stock/select_close.png` | `(12,12,152,54)` `none`（实机 `final_check.jpg`） | 正：0.0000 / 灵基一览 0.000001~0.000002 / 保管室 0.000003 / 强化主页 0.000001；负（主界面「通知」）：0.0327；通用蓝箭头「关闭」按钮，thr 0.01 |

### `enhance/append_interface.png` 追加技能强化标题重标（2026-12-20）
旧模板为 346×65 全不透明旧蓝底裁剪，新 UI 浅色底实机得分 0.148（>0.02 漏识别）。改用 2026-12-20 MuMu 国服实机帧 `after_append_checkonly2.jpg`（2560×1440，工具自动归一到 1280×720）裁剪 `(936,7,331,51)` + `white` 字芯 mask（331×51，透明底，opaque 6896/16881）：正样本 0.0000；负样本：强化菜单 0.0304、技能强化页/技能选人列表 0.0351、主界面 0.1004、冠位页 0.1219、礼物盒 0.1304；`servant_skill` 标题 ROI `(900,0,380,120)` thr 0.02 保持不变。


### `inventory/sort_*` 灵基一览排序切换模板（bag_scan 列表直读数值，2026-12-21 追加）
全部采自 2026-12-20 国服实机 MuMu 1280×720 帧（`debug/mcp/observations/bag_list_level.jpg` / `bag_list_bond.jpg` / `bag_list_initial.jpg` / `bag_sort_dialog_{np,level_selected,bond_selected}.jpg`，源文件 2560×1440，经 OpenCV shim 归一到 1280×720 后裁剪）；自采，无第三方来源。`bag_scan` 用右上角排序按钮模板识别当前排序并打开弹窗，弹窗内蓝底选项模板点击目标排序（选中白底后蓝底模板消失），标题/决定/取消模板确认弹窗开闭；卡片角标数值（等级/牵绊等级/宝具等级）为动态内容，由 `fgo.collection-page-scan labels=level|bond|np` 白字隔离后批量 rec-only OCR 解析，不另做数字模板。

| 模板 | 裁剪/规则（1280×720） | 正负样本与阈值 |
|---|---|---|
| `inventory/sort_btn_level.png` | `(1068,114,116,28)` `white` | 正：0.0000；负（牵绊排序帧）0.3144 /（宝具排序帧）0.3146 /（排序弹窗遮挡帧）0.7486；「等级顺序」排序按钮文字，thr 0.03 |
| `inventory/sort_btn_bond.png` | `(1050,114,142,28)` `white` | 正：0.0000；负（等级帧）0.4319 /（宝具帧）0.0763；「牵绊等级顺序」，thr 0.03 |
| `inventory/sort_btn_np.png` | `(1048,114,144,28)` `white` | 正：0.0000；负（等级帧）0.4307 /（牵绊帧）0.1005；「宝具等级顺序」，thr 0.03 |
| `inventory/sort_opt_level.png` | `(249,163,148,46)` `none` | 正：0.0000；蓝底跨帧 0.000005~0.000019，白底选中态 0.5063；弹窗「等级顺序」未选中按钮，thr 0.03 |
| `inventory/sort_opt_bond.png` | `(460,163,156,46)` `none` | 正：0.0000；蓝底跨帧 0.000019，白底选中态 0.5269；「牵绊等级顺序」未选中按钮，thr 0.03 |
| `inventory/sort_opt_np.png` | `(675,163,152,46)` `none` | 正：0.0000；蓝底跨帧 0.000019，白底选中态 0.5286；「宝具等级顺序」未选中按钮，thr 0.03 |
| `inventory/sort_dialog_title.png` | `(552,94,182,32)` `cyan` | 正：0.0000 / 0.000045；负（列表页）0.2247 /（筛选弹窗）0.2710；「可切换排列条件」排序弹窗副标题，thr 0.05 |
| `inventory/sort_cancel.png` | `(315,615,225,56)` `none` | 正：0.0000 / 0.000011；负（列表页）0.3995；排序弹窗「取消」，thr 0.03 |
| `inventory/sort_decide.png` | `(740,615,230,56)` `none` | 正：0.0000 / 0.000020；负（列表页）0.3202；排序弹窗「决定」，thr 0.03 |

### `enhance/np_*` 从者宝具强化流程模板（bag_tidy，2026-12-21 追加）
采自 2026-12-21 国服实机 MuMu 帧（2560×1440 经 OpenCV shim 归一到 1280×720 后裁剪，自采）；静态 UI 用模板，NP 等级/已选中数/持有卡牌/确认框数值为动态内容走 OCR。

| 模板 | 用途 / ROI | 正负样本与阈值 |
|---|---|---|
| `enhance/np_entry_text.png` | 强化菜单「从者宝具强化」文字（mask `0,0,140,0`），ROI `(620,120,620,580)` | 正：0.0000；负（强化菜单顶部）0.1404 /（变还列表）0.1708；thr 0.05 |
| `enhance/np_title.png` | 宝具强化页右上标题，FULL | 正：0.0000；负（强化主页）0.0608；thr 0.02 |
| `enhance/np_pick_servant.png` | 宝具强化空页「选择对象」入口，ROI `(20,430,360,220)` | 正：0.0000；负（变还列表）0.5489；thr 0.05 |
| `enhance/np_base_hint.png` | 选基座页顶部提示「请选择想要强化宝具的从者」，ROI `(100,0,500,80)` | 正：0.0000；thr 0.012 |
| `enhance/np_material_hint.png` | 选素材页顶部提示「请选择想在强化时使用的卡牌」，ROI `(100,0,500,80)` | 正：0.0000；thr 0.01 |
| `enhance/np_material_slot.png` | 已选基座页强化素材槽，ROI `(370,420,760,200)` | 正：0.0094（x=780,y=455）；thr 0.03 |
| `enhance/np_decide.png` | 素材页「决定」按钮，ROI `(1000,600,280,120)` | 正：0.0001（x=1045,y=625）；thr 0.04 |
| `enhance/np_confirm_cancel.png` | 宝具强化二次确认框「取消」按钮，FULL | 正：0.0000（x=315,y=578）；thr 0.03 |

### `shop/` 灵基变还流程模板（bag_tidy，2026-12-21 追加）
采自 2026-12-21 国服实机 MuMu 帧（自采）；灵基变还列表为 7 列最密档（滚动条 x≈1009，顶部 thumb_top tl≈(1009,169)）。

| 模板 | 用途 / ROI | 正负样本与阈值 |
|---|---|---|
| `shop/menu_shop_icon.png` | 主菜单抽屉「商店」图标，ROI `(700,500,220,180)` | 正：0.0253（x=735,y=550）；负（主界面）0.5769；thr 0.05 |
| `shop/menu_close.png` | 主菜单抽屉「关闭」按钮，ROI `(1050,400,230,130)` | 正：0.0000（x=1110,y=435）；负（主界面）0.1664；thr 0.04 |
| `shop/burn_entry.png` | 商店页「灵基变还」入口，ROI `(640,250,220,170)` | 正：0.0000（x=675,y=290）；负（主界面）0.1606；thr 0.03 |
| `shop/burn_title.png` | 灵基变还页右上标题，ROI `(990,0,290,100)` | 正：0.0034（x=1030,y=15）；负（所持从者列表）0.3371；thr 0.03 |
| `shop/burn_decide.png` | 变还「决定」按钮（激活态），ROI `(1000,600,280,120)` | 激活：0.0010（x=1045,y=625）；禁用（未选中）0.4680；thr 0.04 |
| `shop/burn_clear_all.png` | 「清除全部选择」按钮（激活态），ROI `(1000,170,260,100)` | 激活：0.0128（x=1050,y=198）；禁用 0.4560；thr 0.04 |
| `shop/burn_confirm_cancel.png` | 变还二次确认框「取消」按钮，FULL | 正：0.0019（x=315,y=585）；负（变还列表）0.1527；thr 0.04 |
| `shop/burn_confirm_exec.png` | 变还二次确认框「变还」执行按钮，FULL | 正：0.0018（x=710,y=585）；负（变还列表）0.1682；「已强化」警告框的锁定灰色「决定」按钮得分 0.0617（>0.04，不命中，用于 fail-closed 区分）；thr 0.04 |

### `login/` 启动与登录流程模板（2026-12-21 追加）
全部采自 2026-12-21 国服实机 MuMu 冷启动帧（`debug/mcp/observations/{boot_40s,login_step_8s,login_step_12s,after_start_16s,after_start_20s,after_notice_6s}.jpg`，源文件经 `tools/template_tool.ps1` 归一到 1280×720 后裁剪并加 alpha mask）；自采，无第三方来源。

| 模板 | 裁剪/规则（1280×720） | 正负样本与阈值 |
|---|---|---|
| `login/start.png` | `(540,584,200,58)` `cyan`（opaque 3567/11600） | 正：`0.0000`（`login_step_8s`）/ `0.0014`（`login_step_12s`）/ 实机 `0.0032`；负：`0.0417`（周常页）/ `0.0627`（终端）/ `0.4070`（冬木）/ `1.2763`（SDK 横幅）；「点击屏幕」按钮，thr 0.02 |
| `login/tap_hint.png` | `(490,645,300,58)` `cyan`（opaque 4226/17400） | 正：`0.0000`（`boot_40s`）；负：`0.0875`（游玩指引）/ `0.1939`（终端）/ `0.1970`（标题屏）；「请点击游戏界面」提示，thr 0.04 |
| `login/notice.png` | `(540,16,200,44)` `yellow-soft`（opaque 1370/8800） | 正：`0.0000`（`after_start_16s` / `after_start_20s`）/ 实机 `0.0007`；负：`0.1196`（终端 / 周常页）；「游戏公告」顶栏标题，thr 0.04 |
| `login/notice_close.png` | `(1212,4,64,60)` `bright-rim`（opaque 782/3840） | 正：`0.0000` / 实机 `0.0004`；负：`0.0757`（游玩指引弹窗）/ `0.2655`（终端）/ `0.2891`（周常页）；公告右上角关闭按钮，thr 0.05 |
| `login/guide_close.png` | `(1205,6,70,68)` `bright-rim`（opaque 1531/4760） | 正：`0.0000` / 实机 `0.0002`；负：`0.1839`（公告）/ `0.2177`（终端）/ `0.3014`（周常页）；游玩指引弹窗右上角关闭按钮，thr 0.05 |

### `mission/claim_result_*` 领取结果弹窗模板（2026-12-21 追加）
采自 2026-12-21 国服实机 MuMu 帧 `debug/mcp/runs/1/last.jpg`（自采）；用于解决左下角玛修对话气泡遮挡「关闭」左侧「关」字导致 `dismissSafePopups` 提前退出问题。

| 模板 | 裁剪/规则（1280×720） | 正负样本与阈值 |
|---|---|---|
| `mission/claim_result_title.png` | `(552,84,176,48)` `bright-rim`（opaque 3469/8448） | 正：`0.0000`（`last.jpg`）/ `0.0050`（带气泡实拍）；负：`0.1477`（终端）/ `0.1585`（导航）/ `0.1822`（公告）/ `0.1952`（周常页）；「领取结果」顶栏标题，thr 0.05 |
| `mission/claim_result_close_r.png` | `(640,538,130,52)` `none` | 正：`0.0000`（`last.jpg`）/ `0.0015`（带气泡实拍）；负：`0.0914`（公告）/ `0.1658`（导航）/ `0.1683`（周常页）/ `0.2119`（终端）；仅在 `claim_result_title` 命中且完整「关闭」未命中时使用右半「闭」按钮，thr 0.03 |

### `craft_essence/` 搓丸子 / 概念礼装强化模板（2026-12-22 追加）

`flow:craft_essence`（`fast` / `qp_efficient`）与 `daily_routine` 步骤 3 礼装栏位守卫使用；`craft_essence/` 模板与两处参考项目语义（MaaFgo `expball_*`、fgo-davinci-workshop `craft-essence-enhancement`）对应，但下表逐文件登记实际来源。

**取自 MaaFgo（AGPL-3.0，`assets/resource/`）的模板（原字节复制或加 alpha mask 派生）：**

| 文件 | 来源文件 | 用途 |
|---|---|---|
| `craft_essence/auto_config_off.png`、`auto_config_on.png` | `cn/image/强化从者/自动配置关闭.png` / `自动配置打开.png` | 推荐选择弹窗「自动配置」开关状态（ON/OFF），`avgColor` 亮度复核 |
| `craft_essence/card_empty_a.png`、`card_empty_b.png` | `cn/image/搓丸子/卡片空位.png`、`base/image/搓丸子/卡片空位另一种.png` | 卡片网格空位判定 |
| `craft_essence/card_marked.png` | `base/image/搓丸子/卡片已标记.png` | 详情页已标记角标（素材白名单排除） |
| `craft_essence/ce_up_bar.png` | `cn/image/搓丸子/礼装强化菜单入口.png` | 合成页「概念礼装强化」入口 |
| `craft_essence/decide_alt.png`、`decide_btn.png` | `cn/image/决定.png`、`cn/image/battle/编队决定.png` | 素材页/确认框「决定」备用模板 |
| `craft_essence/detail_close.png` | `cn/image/友情召唤/详情关闭按钮.png` | 卡片详情页关闭 |
| `craft_essence/high_star_confirm.png` | `cn/image/搓丸子/高星素材确认决定.png` | 高星素材警告（默认拒绝确认） |
| `craft_essence/lock_off.png`、`lock_on.png` | `cn/image/友情召唤/详情未锁定.png` / `详情已锁定.png` | 详情页锁图标（未锁→锁 保护核验） |
| `craft_essence/list_mark.png` | `cn/image/搓丸子/统一锁定列表标志.png` | 概念礼装选择/素材列表页标识 |
| `craft_essence/list_no_scrollbar.png`、`list_row3_empty.png`、`list_row4_empty.png`、`scroll_bottom.png` | `base/image/搓丸子/国服素材列表无滚动栏.png`、`国服素材列表第三/四行空位.png`、`列表滚动到底标志.png` | 无滚动条短列表不翻页、3/4 行空位与列表触底 |
| `craft_essence/mark_mode_off.png`、`mark_mode_on.png` | `cn/image/搓丸子/统一标记模式关闭.png` / `开启.png` | 列表统一标记模式开关 |
| `craft_essence/no_material.png` | `cn/image/强化从者/无素材提示.png` | 素材耗尽提示 |
| `craft_essence/recommend_btn.png` | `base/image/搓丸子/推荐选择国服.png` | 已选强化页「推荐选择」开启态 |
| `craft_essence/selected_frame.png` | `base/image/搓丸子/素材选中绿框.png`（117×127 加透明字芯/边框 mask 派生，opaque 1428） | 素材已选中绿框（点击前/计数复核） |
| `craft_essence/sort_count_off.png`、`sort_count_on.png`、`sort_level_off.png`、`sort_level_on.png` | `cn/image/搓丸子/持有数排序未选中/已选中.png`、`等级排序未选中/已选中.png` | 排序切换 |
| `craft_essence/star1_selected.png`–`star4_selected.png` | `cn/image/搓丸子/1星已选中.png`–`4星已选中.png` | 筛选面板星级选中态 |
| `craft_essence/type_selected.png`、`type_unselected.png` | `cn/image/搓丸子/概念礼装类型已选.png` / `未选.png` | 筛选面板礼装类型 |

**取自 fgo-davinci-workshop（MIT，`src-tauri/resources/servers/cn/templates/enhancement_ce/`）的模板：**

| 文件 | 来源文件 | 用途 |
|---|---|---|
| `craft_essence/confirm_title_compact.png` | `dialog_enhancement_ce_confirm_compact.png` | 强化确认框标题备用 |
| `craft_essence/filter_title.png` | `dialog_enhancement_ce_filter.png` | 筛选面板标题 |
| `craft_essence/recommend_empty_alt.png` | `dialog_enhancement_ce_recommend_empty.png` | 推荐无匹配提示备用 |
| `craft_essence/recommend_title_alt.png` | `dialog_enhancement_ce_recommend_material.png` | 推荐素材选择标题备用 |

**本项目 MuMu 国服实机自采/校准模板（不来自第三方；文字模板均为 alpha 字芯 mask，阈值 SQDIFF_NORMED 越低越像）：**

| 文件 | 来源 / 尺寸 | 正/负样本对拍（分数）与阈值 |
|---|---|---|
| `craft_essence/page_title.png` | 国服实机帧，页标题「概念礼装强化&进化」（500×56） | thr 0.02 |
| `craft_essence/material_title.png` | 国服实机帧，素材选择页标题「请选择作为强化素材的概念礼装」（420×30） | thr 0.006 |
| `craft_essence/clear_btn.png` | 国服实机帧，激活态「清除」亮字 mask（46×26） | 正 0.000 / live 0.001；负 ≥0.12；thr 0.05 |
| `craft_essence/upgrade_btn.png` | 国服实机帧，已选强化页激活态「强化」深蓝字芯 mask（88×42） | 正 0.000；live 0.006~0.094（按钮动效）；负：素材页 0.365、禁用/弹窗态 0.24~0.41；thr 0.15 |
| `craft_essence/confirm_title.png` | 国服实机帧，确认框「概念礼装强化」白字字芯 mask（175×38） | 正 0.000；负：已选页 0.211、素材页；主界面终端亮底偶发 0.023 → 须与取消/决定按钮组合判定（`confirmDialogParts`），不单模板成立；thr 0.05 |
| `craft_essence/confirm_cancel.png` | 国服实机帧，确认框「取消」深字 mask（90×38） | 正 0.000；负：已选页 0.673、主界面 0.790；thr 0.05 |
| `craft_essence/tap_hint.png` | 国服实机帧，强化结果页「请点击游戏界面」（330×55） | 正 0.000；负 >1.1；thr 0.05 |
| `craft_essence/recommend_title.png`、`recommend_close.png`、`recommend_empty.png` | 国服实机帧，推荐选择弹窗标题/关闭/无匹配提示（190×40、120×44、430×44） | 正 0.000；`recommend_empty` 收紧到 0.003 修复在已选页误命中 0.10；`recommend_title` 0.004 / `recommend_close` 0.06 |
| `craft_essence/upgraded_warning.png` | 国服实机帧 `warn_live2.png`（攻击力素材灵基确认弹窗红色标题「强化用素材的灵基确认」）裁剪 `(462,28,370,44)` 字芯 mask | 正：锁定态 0.000034 / 解锁态 0.000014；负：已选强化页 1.193、确认框 1.184；thr 0.05 |
| `craft_essence/warn_slider_locked.png`、`warn_slider_unlocked.png` | 同上，滑块右端锁/解锁图标（56×58，`warn_live2.png` 裁剪 `(340,494)`、`warn_unlocked.png` 裁剪 `(888,496)`） | 各自正 0.000；对侧 0.080 / 0.084；thr 0.03（拖滑块后必须命中 unlocked 才允许点「决定」） |
| `craft_essence/warn_decide.png`、`warn_cancel.png` | 同上，`warn_unlocked.png` 裁剪 `(750,596,105,46)` / `(388,602,100,44)` 深字字芯 mask | 正 0.000；负：锁定态「决定」变灰 0.532（不可点）、确认框 0.834；取消按钮确认框 0.277；thr 0.05 |

`equiplist_lowstar.tsv`（20 条 1★/2★ 概念礼装目录，`id/name/rarity`）由 `_shared/craft_essence.ts` 的 `LOW_STAR_EQUIPS` 同步，数据来源 **MaaFgo** `agent/custom/expball_catalog.json`（AGPL-3.0）；动态内容（名称/等级/剩余经验/QP/费用/计数器）只走 OCR。

### 终章 / Ordeal Call 地图「下一个」入口与确认弹窗（`story/`）

2026-12-22 国服「第2部 终章」实机自采，背景简单稳定的紧凑整块小模板（**无 mask**，不靠放宽阈值）；静态 UI 一律模板、不做 OCR 兜底。SQDIFF_NORMED 分数越低越像。

| 文件 | 来源 / 裁剪 | 正/负样本对拍（分数）与阈值 |
|---|---|---|
| `story/next_badge.png` | 终章地图卡片左上「下一个」徽标（120×38） | 正 0.000（蓝底）、0.062（橙底）；负：概要弹窗 0.358、终端 0.309；thr 0.10 |
| `story/summary_line.png` | 概要版弹窗黄色提示「本关卡可以跳过」行（230×40） | 正 0.000；负：编队确认 0.181、地图 0.317；thr 0.05 |
| `story/skip_btn.png` | 概要版弹窗「跳过」按钮（110×50） | 正 0.000；负：编队确认 0.239、地图 0.137；thr 0.05 |
| `story/summary_alt.png` | 概要版第二版式（「跳过」置灰）黄色提示块（640×160） | 正 0.000（裁剪帧）；负：编队确认 0.265、概要版弹窗 0.290、地图 0.448；thr 0.05 |
| `story/start_notice.png` | 编队确认弹窗「该关卡将在战斗前进行编队。是否开始关卡？」（400×170） | 正 0.000；负：概要弹窗 0.221、地图 0.198；thr 0.05 |
| `story/skip_notice.png` | 剧情中「是否跳过该段剧情？」提示（380×60） | 正 0.000（裁剪帧）；负 ≥0.120；thr 0.05 |
| `story/skip_yes.png` | 剧情跳过确认框「是」按钮（80×52） | 正 0.000（裁剪帧）；负 ≥0.160；thr 0.05 |
| `settle/auto_formation_text.png` | 受限编队「自动编成执行确认」弹窗「自动编成」字芯（130×36，无 mask） | 正 0.0001；负：助战选择页 0.209；thr 0.05 |
