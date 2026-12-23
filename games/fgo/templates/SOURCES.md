# 模板资源来源与许可证登记

遵循 `AGENTS.md` 许可证红线，记录本目录外部引入模板的来源与许可证：

- `battle/menu_btn.png`:
  从本仓库实机 MuMu 国服战斗画面截图自采裁剪（`(1162, 174, 60, 50)`「战斗菜单」入口按钮），无第三方资产版权负担。
- `battle/speed_1.png`, `battle/speed_2.png`, `battle/dialog_skill_use.png`:
  来自 `fgo-davinci-workshop` (`servers/cn/templates/battle/{button_battle_speed_1,button_battle_speed_2,dialog_skill_use}.png`，按 `2/3` 从 `1920×1080` 缩放至 `1280×720`)，许可证 **MIT**。
- `class/`, `class75/`, `class95/`, `class125/`:
  来自 `FGO-py` (`fgoImage/class/` 共 51 个职阶图标，含 `10-3/13-3/14-3`，并分别以 `0.75` / `0.95` / `1.25` 缩放用于 6 敌小标 / 3 敌大标 / 我方底部职阶识别)，许可证 **AGPL-3.0**。
- `servant/<id>/` (40 个新增从者目录，`#426` 起，含 `#444` Ｕ－奥尔加玛丽等):
  来自 `FGO-py` (`fgoImage/servant/`)，补全 `games/fgo/templates/servant/` 之后的从者 `portrait.png` 与 `card.png`，许可证 **AGPL-3.0**。
- `servant_face_cn/f_*.png`、`servant_card_cn/f_*.jpg`、`equipfaces_cn/f_*.png`（Atlas Academy **CN** 区，游戏内提取数据）:
  由 `games/fgo/tools/game_assets.zig`（`automation-assets.exe`）从 `https://api.atlasacademy.io/export/CN/nice_{servant,equip}.json`
  的 `extraAssets` 取直链，再从 `https://static.atlasacademy.io/CN/` 下载。
  `servant_face_cn` 是缩略图 Faces（4 灵基阶段 + 灵衣），`servant_card_cn` 是卡面 CharaGraph，
  `equipfaces_cn` 是概念礼装脸像。`servant_card_cn` 的卡面下载后等比缩到宽 360、
  用 vendored stb 以 JPEG q85 编码（原 PNG 1.04GB 压到实测 108.9MB），只供编队 UI 展示。
  所有兜底来源集中登记在 `games/fgo/assets/atlas_fallback.tsv`，下载失败时由工具自动换源。
  卡面例外：`servant_card_cn/f_1002100*.jpg`、`f_2501500*.jpg`、`f_600710*.jpg` 共 12 张，
  Atlas CN/JP 的 CharaGraph 均 404，从 **Mooncell（fgo.wiki）** 从者页分阶段卡面补入，
  按同规格转 JPEG 360px/q85；立绘版权归 TYPE-MOON / Delight Works。
  礼装例外：`equipfaces_cn/f_94083800.png`（礼装「我的小小龙」No.2173）在 Atlas CN 静态站 404，
  从 **Atlas JP** 同路径补入（150×68，20547 字节），已在 `docs/atlas-assets.md` 标注。
  图族清单与用法见 `docs/atlas-assets.md`。
  原始美术版权归 TYPE-MOON / Delight Works；本项目仅作个人自动化工具使用。
- `servant_face/f_*.png`（2572 张，158×158 战斗/助战/编队头像）:
  来自 **MaaFgo**（AGPL-3.0）`assets/resource/base/image/servant_face/`，已登记的资源**逐字节复制**进主目录（与 MaaFgo 2572 张完全一致）。
  此前主目录无此目录、仅靠 `-templates-fallback` 复用 fallback；现改为自足，打包分发需保留 AGPL-3.0 声明。
- `servant/478/`–`servant/487/`（10 个从者目录）：
  图像来自 **茹西教王的理想鄉**（`kazemai.github.io/fgo-vz`，FGO-py 同款图像源，按其 AGPL-3.0 登记）的 Face（128×128）与 Servants/Commands（256×256）图，
  按 FGO-py 同款裁剪参数自行拼接：`portrait.png` 取 `Asset/JP/Faces/f_<id>{0,1,2}.png` 各裁 81×63 @ (21,12) 竖叠，
  `card.png` 取 `Asset/JP/Servants/Commands/<id>/card_servant_{1,2,3}.png` 各裁 98×47 @ (77,62) 竖叠。
  裁剪参数由已有 435/450/465/477 模板与 Kazemai 原图逐像素对拍反推，复现脚本 `games/fgo/tools/gen_servant_templates.zig`（只补缺漏、不覆盖已有）。
  上游 FGO-py 元数据含 478–487 但 `fgoImage/servant/` 只到 477（Kazemai 页面注明「新Servant的圖片尚無法取得」），故本项目自行补齐。
- 根目录基础识别模板 (`attack.png`, `battlebegin.png`, `battlecontinue.png`, `arts.png`, `quick.png`, `buster.png`, `cardsealed*.png`, `charge0..2.png`, `critical0..9.png`, `cross.png`, `weak.png`, `resist.png`, `stage1..3.png`, `menu.png`, `skillerror.png`, `rainbow.png`, `apempty.png`, `addfriend.png`, `nofriend.png`, `choosefriend*.png`, `support.png`, `teamindex.png`, `networkerror.png`, `close.png`) 与 `cn/*.png`:
  来自 `FGO-py` (`fgoImage/cn/storysummon.png`)，许可证 **AGPL-3.0**（使 `games/fgo/templates` 战斗与基础 UI 可脱离 fallback 自足运行）。
- `games/fgo/tables/skillmeta.tsv`:
  由 `games/fgo/tools/gen_skillmeta.ps1` 从 `MaaFgo` (`agent/battle_editor/data/catalog.json`, **AGPL-3.0**) 提取数值与效果位掩码生成。
- `support/ref.png`:
  来自 `games/fgo/templates/support/ref.png`（「助战编队确认」按钮参照模板，用于助战条目定位），许可证 **AGPL-3.0**。

- `mystic_codes_cn/`（52 个 PNG，`masterequip*.png`，Atlas Academy CN 区）:
  由 `games/fgo/tools/game_assets.zig` 的 `mystic-code` 子命令从 `export/CN/nice_mystic_code.json` 的
  `extraAssets.item.male/female` 取直链下载（150×150），等比缩放到 102×136，
  与旧 MaaFgo 模板同源。`mystic_codes/选择界面.png` 是 UI 标记，Atlas 没有，仍保留旧目录。
- `mystic_codes/`（53 个 PNG，含 `masterequip*.png` 与 `选择界面.png`）:
  来自 **MaaFgo**（AGPL-3.0）`assets/resource/cn/image/MysticCodes/`，逐字节复制。用于编队确认页左下角御主礼装图标识别（ROI `(10,640,85,80)`，三档缩放约 0.370/0.375/0.380）与御主礼装选择界面标记。打包分发需保留 AGPL-3.0 声明。
- `battle/digits/0.png`–`9.png`（10 个 PNG）:
  来自 **MaaFgo**（AGPL-3.0）`assets/resource/cn/image/battle/digits/`，逐字节复制。图标为纯绿 `#00FF00` 背景（无 alpha），匹配时须按 MaaFramework `green_mask` 语义排除纯绿像素；用于战斗御主技能 1..3 的 CD 数字识别。打包分发需保留 AGPL-3.0 声明。
- `battle/master_skill_open.png`:
  来自 **MaaFgo**（AGPL-3.0）`assets/resource/cn/image/御主技能开启.png`，逐字节复制。纯绿背景，匹配时排除纯绿像素；用于战斗御主技能菜单展开态（御主技能按钮蓝色高亮轮廓）探测。打包分发需保留 AGPL-3.0 声明。
- `inventory/detail_tab_ability.png`:
  从本仓库实机 MuMu 国服从者详情页截图（1280×720，`saber1_detail.jpg`）自采裁剪 `(500, 99, 164, 66)` 的「能力」页签，用于判定当前停留在从者详情页；无第三方资产许可证负担（游戏 UI 版权归 TYPE-MOON / Delight Works，仅作个人自动化工具使用）。
- `NarrowFigures/`（2070 个 PNG，`f_*.png`，185×184）与 `EquipFaces/team/`（1248 个 PNG，`f_*.png`，152×86）:
  来自 **MaaFgo**（AGPL-3.0）`assets/resource/base/image/NarrowFigures/` 与 `assets/resource/base/image/EquipFaces/team/`，逐字节复制。
  用于编队界面从者槽位（NarrowFigures，配合 `games/fgo/tables/servantlist.tsv` 的 `images` stem 做库存候选收窄）与概念礼装槽位（EquipFaces/team，配合 `games/fgo/tables/equiplist.tsv`）识别/导入与写入后复核；打包分发需保留 AGPL-3.0 声明。


- `formation/restriction_limit_title.png`:
  2026-12-23 从 MuMu 国服实机队伍确认页弹窗截图（`debug/mcp/observations/formation_limit_popup.png`）裁剪「编制限制」标题（`yellow` 字芯 mask，蓝底半透明）；正样本 0.000，助战/战斗/自动编成确认/关卡确认负样本 ≥0.133，阈值 0.05。
- `story/next_badge.png`:
  2026-12-23 从 MuMu 国服实机地图截图（`debug/mcp/observations/fuyuki_map_now.png`）重裁「下一个」黄色字芯（`yellow` mask，`none` 整块裁剪会因冬木暗红地图/白蓝卡片背景变化而漂移）；正样本 ≤0.004（冬木地图/Ordeal Call 关卡卡/章节卡/终端），普通负样本 ≥0.068，战斗结果黄字「牵绊等级提升」误命中 0.0155，阈值收紧到 0.01。
- `story/next_badge_alt.png`:
  2026-12-23 从 MuMu 国服冬木地图实机截图（`debug/mcp/observations/map_after_timeout.png`）自采裁剪 `(566,340,88,36)` 的「下一个」白黄字芯（`yellow-soft` mask，多种外观第二模板）；正样本 0.000，地图卡片/终端/助战/战斗/结果页负样本 ≥0.039，阈值 0.01。
- `story/next_badge_gold.png`:
  2026-12-23 从 MuMu 国服冬木地图战斗返回后实机截图（`debug/mcp/observations/map_now_after_stop.png`）自采裁剪 `(484,336,84,44)` 的金色「下一个」+ 下箭头字芯（`yellow-soft` mask，节点版式第三外观）；浮动动画下正样本 0.010~0.071，地图中段负样本 ≥0.212，阈值 0.12。
- `story/start_quest_btn.png`:
  从本项目 2026-12-23 MuMu 国服实机截图（`debug/mcp/observations/map_start_dialog.png`）自采裁剪「任务开始」按钮整块稳定白底（`none`，无 mask），用于识别地图关卡确认弹窗（如「南极 / 该任务没有战斗 / 是否开始任务？」）；正样本 0.000，取消按钮/地图页/助战/终端负样本 ≥0.165。无第三方来源；游戏 UI 版权归 TYPE-MOON / Delight Works，仅作个人自动化工具使用。
- `story/mash_defeat_warning.png`:
  2026-12-23 从 MuMu 国服 2-7 战前警告弹窗实机截图（`debug/mcp/observations/mash_warning_pos.jpg` / `runs/1/last.jpg`）自采裁剪 `(425,330,430,100)` 的「玛修一旦被击败，将被视为败北。」白字字芯（`white` mask，蓝底半透明/地图透出不稳定），与 `battle/开始` 按钮双证据识别后再点「开始」；正样本 0.000，地图/冬木地图/战斗/助战等负样本 ≥0.0147，阈值 0.05。无第三方来源；游戏 UI 版权归 TYPE-MOON / Delight Works，仅作个人自动化工具使用。
- `inventory/sort_*.png`（`sort_btn_{level,bond,np}`、`sort_opt_{level,bond,np}`、`sort_dialog_title`、`sort_cancel`、`sort_decide`，共 9 张）:
  从本项目 2026-12-20 MuMu 国服实机截图（`debug/mcp/observations/bag_list_*.jpg`、`bag_sort_dialog_*.jpg`）自采裁剪/字芯 mask，无第三方来源；游戏 UI 版权归 TYPE-MOON / Delight Works，仅作个人自动化工具使用。
- `revive/`（`command_spell_btn.png`、`leyline_btn.png`、`quartz_btn.png`、`leyline_confirm.png`、`decide.png`，共 5 张）:
  - `command_spell_btn.png` / `leyline_btn.png` / `quartz_btn.png`：2026-12-23 从 MuMu 国服实机亮态续关页截图（`debug/mcp/observations/revive_bright_offer.png`）自采裁剪「使用令咒」/「使用灵脉石」/「使用圣晶石」按钮内部稳定白底整块（`none`，无 mask）；正样本 0.000，同类页面/地图/助战/战斗结果负样本 ≥0.113，阈值 0.06；`quartz_btn.png` 仅作诊断，绝不点击。无第三方来源。
  - `leyline_confirm.png` / `decide.png`：来自 **MaaFgo**（AGPL-3.0）测试夹具 `tests/fixtures/main_story/cn_spirit_confirmation_retreat_negative.png` 裁剪（`leyline_confirm` 整块稳定弹窗背景直接裁剪 `none`；`decide` 整块稳定按钮背景直接裁剪 `none`），用于灵脉石二次确认标题与「决定」按钮；`leyline_confirm` 正样本 0.000/负样本 1.000，`decide` 正样本 0.000/同款按钮负样本 0.005，实机亮态确认框复测 0.0043 / 0.0005。打包分发需保留 MaaFgo AGPL-3.0 来源声明。
  仅用于国服续关页识别与安全续关；日服或其他服务器布局未验证，缺失/不匹配时 fail-closed。
