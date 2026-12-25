# 第三方组件与素材声明 / Third-Party Notices

本仓库公开分发时适用以下声明。项目源码与完整历史见
<https://github.com/skyland-zero/neo-fgo>，主许可证为 **AGPL-3.0**（根目录 `LICENSE`）。

## 为什么是 AGPL-3.0

`games/fgo/templates/` 与 `games/fgo/tables/` 中含有从 **MaaFgo**、**FGO-py**（均为 AGPL-3.0）
以及 Kazemai 的理想鄉（AGPL-3.0，FGO-py 同款图像源）取得或派生的模板图片与数据表；
其中 `games/fgo/templates/craft_essence/` 另含取自 **fgo-davinci-workshop**（MIT）的 4 张 CN 模板。
其中部分图片经过裁切、缩放、alpha mask 或格式转换。为在公开分发时满足这些素材的
copyleft 要求，整个仓库按 AGPL-3.0 提供，完整源码即本仓库本身。

逐文件来源、用途与阈值登记见 `games/fgo/templates/README.md` 和 `PLAN.md` 的进度记录；
上游参考克隆只作只读参考，不在本仓库内。

## FGO 游戏素材

`games/fgo/cards/` 的立绘/卡面、`games/fgo/templates/` 中与游戏 UI/角色相关的图片，
以及 `games/fgo/tables/` 的游戏数据，源头为《Fate/Grand Order》（Nintendo / Delight Works /
Aniplex 等权利人），部分经 Atlas Academy 等公开资源站抓取。本项目是非官方、非商业的
自动化工具研究用途，与上述权利人无关联；这些素材版权归原权利人所有，本仓库不主张任何授权。

前端 `ui/src/assets/` 中的装饰素材来源：
- `master_face_m.png`：取自 Atlas Academy CN `MasterFace/equip00001.png`（缩放至 `128×128`）。
- `hero_banner_{saber,castoria,mash,morgan,oberon}.png`：由仓库已有 `games/fgo/assets/portraits-src/`（Atlas Academy CN 从者满破立绘：`f_1001003.png` 阿尔托莉雅·潘德拉贡、`f_5045003.png` 阿尔托莉雅·卡斯特、`f_8001003.png` 玛修·基列莱特、`f_7040003.png` 摩根、`f_28001003.png` 奥伯龙）裁切并烘焙左侧渐隐 alpha 生成（`800×220`）。
- `hero_banner_{lostroom,arctic,anniv9,anniv8}.png`：取自 Fate/Grand Order Wiki（Fandom）`Category:My Room Backgrounds` 官方宽幅背景（`File:My Room MoonlightLostroom.png`、`File:My Room Arctic Summer World.png`、`File:My Room 9th Anniversary-5.png`、`File:My Room 8th Anniversary-1.png`），裁切缩放至 `800×220` 并烘焙左侧渐隐 alpha。
- `hero_banner_star_{castoria,eresh,mash,voyager,jalter,ishtar}.png` / `hero_banner_travel_{saber,hokusai}.png`：取自 Mooncell（`fgo.wiki`）10 周年「OVER THE SAME SKY / 英灵星行」（阿尔托莉雅·卡斯特、埃列什基伽勒、玛修·基列莱特、旅行者、贞德、伊什塔尔）及 5 周年「Under the Same Sky / 英灵纪行」（阿尔托莉雅·潘德拉贡、葛饰北斋）纪念礼装原图（其中 `hero_banner_star_ishtar.png` 原图取自 Atlas Academy CN `CharaGraph/9311540/9311540a.png`），裁切至 `800×220` 并烘焙左侧渐隐 alpha。
- `app_icon.png`：由上述「英灵星行：伊什塔尔」卡面裁切缩放为 `1024×1024` 全出血应用图标，并叠加金色圆角方形内描边、左上角金星纹章与星尘装饰（用于 `nsh.json` 图标与标题栏小标）。

## Vendored 第三方组件

| 组件 | 许可 | 位置 / 说明 |
|---|---|---|
| stb_image / stb_image_write | Public Domain / MIT（Sean Barrett） | `third_party/stb_*.h` |
| miniz | MIT / Public Domain（Rich Geldreich） | `third_party/miniz.c`（当前未编译使用） |
| ONNX Runtime C API | MIT（Microsoft） | `third_party/onnxruntime_c_api.h`；运行时 DLL 不随仓库分发 |
| OpenCV（裁剪 shim DLL） | Apache-2.0 | `third_party/opencv-shim/prebuilt/`，随附 `LICENSE-OpenCV.txt` |
| websocket.zig | MIT（Karl Seguin） | `third_party/websocket/`，LICENSE 见其目录 |
| LuaJIT 2.1（经 ziglua 0.1.0 构建） | MIT（Mike Pall / LuaJIT；ziglua © Nathan Craddock） | `build.zig.zon` 依赖 `zlua`（固定 commit `89b445c`，构建时从源码编译 LuaJIT，产物 `flow_lua.dll`）；上游许可证与源码见 ziglua/LuaJIT 仓库 |
| fgo-davinci-workshop | MIT | 个别静态文字/按钮模板（含 `grand/popup_enter.png`、`games/fgo/templates/craft_essence/` 下 `confirm_title_compact.png` / `filter_title.png` / `recommend_empty_alt.png` / `recommend_title_alt.png` 及 `support/`、`settle/`、`battle/` 等既有条目，见 `games/fgo/templates/README.md`），以及 `games/fgo/strategies/general/grand_duel.ts` 冠位出卡策略设计参考（`docs/grand-battle-auto-strategy.md`）、`games/fgo/flows/_shared/special_nav.ts` LB7 九层映射（`lb7_preferred_layer`）、`craft_essence` 的 fast/qp_efficient 语义参考（`docs/state-machines/craft-essence-enhancement-automation.md`），来源见 `games/fgo/templates/README.md` |
| MaaFgo / FGO-py / Kazemai | AGPL-3.0 | 模板与表数据，来源逐条登记于 `games/fgo/templates/README.md`；`games/fgo/flows/_shared/data/places_data.ts` 派生自 `places.tsv`（FGO-py `fgoReishift.py`）；`games/fgo/templates/craft_essence/` 中 30 余张模板取自 MaaFgo `assets/resource/{cn,base}/image/{搓丸子,强化从者,友情召唤,battle}`（含 `selected_frame.png` 的 mask 派生），`games/fgo/tables/equiplist_lowstar.tsv` 与 `_shared/craft_essence.ts` 低星目录取自 `agent/custom/expball_catalog.json`，`fast`/`qp_efficient` 规划语义参考 `agent/custom/expball_{policy,action}.py`；`games/fgo/templates/revive/leyline_confirm.png`、`decide.png` 派生自 MaaFgo `tests/fixtures/main_story/cn_spirit_confirmation_retreat_negative.png`（其余 3 张续关按钮模板为 2026-12-23 本仓库 MuMu 实机亮态截图自采；见 `games/fgo/templates/SOURCES.md`） |
| Chaldea Data / Atlas Academy CN API | 公开数据 / MIT（Chaldea）/ AGPL-3.0 兼容参考 | `games/fgo/tools/gen_mission_data.ts` 拉取 `data.chaldea.center/questPhases.*.json` 与 `api.atlasacademy.io`（`nice_master_mission.json` / `nice/CN/war/`），生成 `games/fgo/flows/_shared/data/mission_data.ts`；`games/fgo/tools/gen_world_nav.zig` 拉取 `api.atlasacademy.io/export/CN/nice_war.json`，离线生成 `games/fgo/tables/nav/world_nav.fnav`（FNAV v2，231 war / 5,209 spot / 15,353 quest）；`games/fgo/tools/laplace_check.zig` 参考 `chaldea-center/chaldea`（MIT）Laplace 伤害/NP 回收公式语义做离线 0.9× 稳杀校核（不引入 Dart/Flutter 运行时）；`games/fgo/tools/fga_import.zig` 兼容 `Fate-Grand-Automata/FGA` `AutoSkillCommand` 命令串语法语义（不引入 Kotlin/Android 运行时）；条件语义参考 MaaFgo `tools/update_quest_data.py` 与 Chaldea `MissionSolver` |

各 vendored 组件自带的 LICENSE/NOTICE 文件随源码一并保留，详见 `third_party/README.md`。