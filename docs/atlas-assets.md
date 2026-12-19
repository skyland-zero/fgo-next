# Atlas Academy CN 图片资源

本项目所有自动化任务需要的图像资源，统一从 **Atlas Academy CN 区** 获取。
Atlas 的数据由游戏文件提取，区服选 `CN`（国服），避免混用 JP 美术。

## 数据源

| 用途 | 地址 |
|---|---|
| 文档（Swagger UI） | https://api.atlasacademy.io/docs |
| OpenAPI 规范 | https://api.atlasacademy.io/openapi.json |
| 从者批量导出 | https://api.atlasacademy.io/export/CN/nice_servant.json |
| 礼装批量导出 | https://api.atlasacademy.io/export/CN/nice_equip.json |
| 单从者（含 extraAssets） | `https://api.atlasacademy.io/nice/CN/servant/{svt_id}` |
| 图片本体 | `https://static.atlasacademy.io/CN/...`（`extraAssets` 给出的直链） |

网页浏览入口：https://apps.atlasacademy.io/db/CN/servant/{collection_no}/assets

## 图族清单（CN 区，来自 `nice_*.json` 的 `extraAssets`）

数量为本仓库 `games/fgo/assets/atlas_cn_manifest.tsv` 生成时的实测行数。

| 页面分组 | 字段 key | 尺寸（示例） | 数量 | 用途 | 本项目是否下载 |
|---|---|---|---|---|---|
| 缩略图 | `faces` | 128×128 | 1953 | 从者列表格子、战斗卡归属、助战/编队头像 | ✅ `servant_face_cn/` |
| 卡面 | `charaGraph` | 512×724 → 360×509 | 1953 | 从者详情/编队选人后展示的完整卡面 | ✅ `servant_card_cn/`，转 JPEG 360px/q85（原 PNG 1.04GB → 实测 108.9MB） |
| — | `equipFace` | 128×128 | 2546 | 概念礼装缩略图 | ✅ `equipfaces_cn/` |
| 编制 | `narrowFigure` | 148×375 | 1942 | 编队页窄身立绘 | ❌ 暂不下载（清单有 URL） |
| 指令卡 | `commands` | 256×256 | 1491 | 指令卡立绘 | ❌ 暂不下载 |
| 状态 | `status` | 256×256 | 1491 | 战斗结算/状态卡 | ❌ 暂不下载 |
| 立绘 | `charaFigure` | 1024×1792 | 1491 | 战斗角色全身立绘（含剧情变体，可能剧透） | ❌ 太大，暂不下载 |

每类都有 `ascension` 四个阶段（commands/status/charaFigure 只有 3 个），以及
`costume` 灵衣变体（key 为服装 id，文件名是 `f_{服装id}0.png`）。

## 抓取工具

`games/fgo/tools/game_assets.zig`，可执行文件 `automation-assets.exe`：

```powershell
pwsh -NoProfile -File dev/devbuild.ps1 -Target assets   # 编译 automation-assets（ReleaseFast）

zig-out\bin\automation-assets.exe manifest                    # 生成 URL 清单（不提交）
zig-out\bin\automation-assets.exe servant-face                # 抓 Faces → servant_face_cn/
zig-out\bin\automation-assets.exe servant-card                # 抓 CharaGraph → servant_card_cn/（下载即转 JPG）
zig-out\bin\automation-assets.exe compact-card                # 把已下载的卡面 PNG 批量转 JPG 并删原图
zig-out\bin\automation-assets.exe equip-face                  # 抓 EquipFaces → equipfaces_cn/
zig-out\bin\automation-assets.exe mystic-code                  # 抓御主礼装图标 → mystic_codes_cn/
zig-out\bin\automation-assets.exe servant-command              # 抓指令卡图 → servant_command_cn/
zig-out\bin\automation-assets.exe gen-servant-slices --force    # 从 CN Faces+Commands 生成 servant/<No>/ 切片
zig-out\bin\automation-assets.exe patch-missing               # 只补 games/fgo/assets/atlas_fallback.tsv 里的缺失项
zig-out\bin\automation-assets.exe all                         # 以上全部
```

可选参数：`--limit N`（只抓前 N 个 from者，按 id 计）、`--force`（覆盖已有文件）、`--out DIR`。

清单 `games/fgo/assets/atlas_cn_manifest.tsv` 列：
`kind / id / no(图鉴编号) / name / family / slot / url / out_name`，已加入 `.gitignore`。

缺失兜底表 `games/fgo/assets/atlas_fallback.tsv`（**提交进仓库**）列：
`family / out_name(落盘名) / fallback_url`。任一图族的 CN 源下载失败（如 404）时，
工具自动按落盘名查这张表换源下载；`patch-missing` 只处理表内条目，用于事后补缺。
新增缺失资源时只需往表里加一行，不用改代码。

## 自动化引用映射（已切换）

| 旧模板前缀 | 新模板前缀 | 说明 |
|---|---|---|
| `mystic_codes/masterequip*.png` | `mystic_codes_cn/masterequip*.png` | 御主礼装图标（Atlas CN，缩至 102×136） |
| `servant_face/` | `servant_face_cn/` | 列表/助战/选人的脸像匹配 |
| `EquipFaces/list/`、`EquipFaces/team/` | `equipfaces_cn/` | 概念礼装匹配 |
| `NarrowFigures/` | `servant_card_cn/` | 编队页特征识别（卡面 JPG 360px/q85） |
| `servant/<No>/portrait.png`、`card.png` | 同名，由 `automation-assets.exe gen-servant-slices` 从 CN Faces+Commands 重新生成（475 个从者） | 战斗卡牌归属 |

旧目录保留作历史兼容，但自动化不再引用。编队卡 ROI 与礼装 ROI 沿用旧几何，
模板尺寸已变，需要在真机上复核阈值/偏移。

## 源站 404 与 JP 兜底

- 3 个从者（1002100 芙萝拉 / 2501500 苍崎青子 / 600710 亨利·杰基尔＆海德，
  collectionNo 均为 0、不在 `servantlist.tsv`）卡面 CharaGraph 在 Atlas CN **和 JP 均 404**。
  已从 **Mooncell（fgo.wiki）** 的从者页分阶段卡面补入 12 张（每张按同样规格转 JPG 360px/q85），
  文件名 `f_{id}{0..3}.jpg`。这是卡面唯一的非 Atlas 来源。
- 礼装 `9408380`（我的小小龙，No.2173，不在 `equiplist.tsv`）CN 404，已从 **Atlas JP**
  同路径 `EquipFaces/f_94083800.png` 补入 `equipfaces_cn/`。这是全库唯一的 JP 兜底文件。

## 命名规则

- `faces` / `equipFace`：直接用源文件名，如 `f_7040000.png`、`f_93000100.png`，和
  `games/fgo/tables/servantlist.tsv` / `games/fgo/tables/equiplist.tsv` 的 `images` 列一致。
- `charaGraph`：按 `f_{从者id}{阶段序号}.jpg`（阶段 0..3 对应灵基 1..4，灵衣为 `f_{服装id}0.jpg`）。
  落盘前已等比缩到宽 360 并用 JPEG q85 编码，供编队 UI 展示；这样可以用 `servantlist.tsv` 的 id 直接定位。

## 新增任务的规矩

1. 先在本文件确认需要的图族是否已下载；没有就用 `automation-assets.exe manifest` + 对应命令补。
2. 不要从 Mooncell / MaaFgo / FGO-py 或账号截图另抓一套；已有 JP 源资源仅作历史兼容。
3. 图族混用前先确认页面分组：Atlas 的「卡面」是 `charaGraph`，「缩略图」才是 `faces`，
   仓库里的 `NarrowFigures/`（185×184）与 Atlas 的 `narrowFigure`（148×375）不是同一类图。
4. 新增图族时在 `families` 数组加一行，并在 `games/fgo/templates/SOURCES.md` 登记来源。

## 版权

Atlas Academy 提供的是游戏数据/资源索引，立绘与卡面版权归 TYPE-MOON / Delight Works 所有；
本项目仅作个人自动化工具使用，分发时按仓库 AGENTS.md 的许可证红线处理。