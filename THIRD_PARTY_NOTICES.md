# 第三方组件与素材声明 / Third-Party Notices

本仓库公开分发时适用以下声明。项目源码与完整历史见
<https://github.com/skyland-zero/fgo-next>，主许可证为 **AGPL-3.0**（根目录 `LICENSE`）。

## 为什么是 AGPL-3.0

`games/fgo/templates/` 与 `games/fgo/tables/` 中含有从 **MaaFgo**、**FGO-py**（均为 AGPL-3.0）
以及 Kazemai 的理想鄉（AGPL-3.0，FGO-py 同款图像源）取得或派生的模板图片与数据表；
其中部分图片经过裁切、缩放、alpha mask 或格式转换。为在公开分发时满足这些素材的
copyleft 要求，整个仓库按 AGPL-3.0 提供，完整源码即本仓库本身。

逐文件来源、用途与阈值登记见 `games/fgo/templates/README.md` 和 `PLAN.md` 的进度记录；
上游参考克隆只作只读参考，不在本仓库内。

## FGO 游戏素材

`games/fgo/cards/` 的立绘/卡面、`games/fgo/templates/` 中与游戏 UI/角色相关的图片，
以及 `games/fgo/tables/` 的游戏数据，源头为《Fate/Grand Order》（Nintendo / Delight Works /
Aniplex 等权利人），部分经 Atlas Academy 等公开资源站抓取。本项目是非官方、非商业的
自动化工具研究用途，与上述权利人无关联；这些素材版权归原权利人所有，本仓库不主张任何授权。

## Vendored 第三方组件

| 组件 | 许可 | 位置 / 说明 |
|---|---|---|
| stb_image / stb_image_write | Public Domain / MIT（Sean Barrett） | `third_party/stb_*.h` |
| miniz | MIT / Public Domain（Rich Geldreich） | `third_party/miniz.c`（当前未编译使用） |
| ONNX Runtime C API | MIT（Microsoft） | `third_party/onnxruntime_c_api.h`；运行时 DLL 不随仓库分发 |
| OpenCV（裁剪 shim DLL） | Apache-2.0 | `third_party/opencv-shim/prebuilt/`，随附 `LICENSE-OpenCV.txt` |
| websocket.zig | MIT（Karl Seguin） | `third_party/websocket/`，LICENSE 见其目录 |
| quickjs-ng 0.18.0 | MIT（Fabrice Bellard 等） | `third_party/quickjs/`，LICENSE 与 SOURCE.txt 见其目录 |
| fgo-davinci-workshop | MIT | 个别静态文字/按钮模板（含 `grand/popup_enter.png`），以及 `games/fgo/strategies/general/grand_duel.ts` 冠位出卡策略设计参考（`docs/grand-battle-auto-strategy.md`）、`games/fgo/flows/_shared/special_nav.ts` LB7 九层映射（`lb7_preferred_layer`），来源见 `games/fgo/templates/README.md` |
| MaaFgo / FGO-py / Kazemai | AGPL-3.0 | 模板与表数据，来源逐条登记于 `games/fgo/templates/README.md`；`games/fgo/flows/_shared/data/places_data.ts` 派生自 `places.tsv`（FGO-py `fgoReishift.py`） |
| Chaldea Data / Atlas Academy CN API | 公开数据 / AGPL-3.0 兼容参考 | `games/fgo/tools/gen_mission_data.ts` 拉取 `data.chaldea.center/questPhases.*.json` 与 `api.atlasacademy.io`（`nice_master_mission.json` / `nice/CN/war/`），生成 `games/fgo/flows/_shared/data/mission_data.ts`；`games/fgo/tools/gen_world_nav.mjs` 拉取 `api.atlasacademy.io/export/CN/nice_war.json`，离线生成 `games/fgo/tables/nav/world_nav.fnav`（FNAV v2，231 war / 5,209 spot / 15,353 quest）；条件语义参考 MaaFgo `tools/update_quest_data.py` 与 Chaldea `MissionSolver` |

各 vendored 组件自带的 LICENSE/NOTICE 文件随源码一并保留，详见 `third_party/README.md`。