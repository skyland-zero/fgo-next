# games/fgo/tables 生成表（计划）

这个目录放生成的数据表：`places.tsv`（章节/地图跳转坐标）、
`servantdata.tsv`（从者技能效果数据）、`servantlist.tsv`（从者名单）。

## 为什么用 TSV 而不是生成 Zig 常量数组

- 生成表是上游 FGO-py / MaaFgo 变更时才动的低频数据，几千行常量数组
  每次变动都吃编译器的 codegen 时间；
- TSV 用 `@embedFile` 嵌进二进制，启动时解析成结构体喂给 core，
  解析几千行只花几毫秒，编译期零负担。

## 生成方式（Phase 3 落地）

`tools/gen_*.ps1` 改为输出 TSV（
新 TSV 供 Zig，数值比对通过后再删旧的）。

表结构与解析器随 Phase 3 的 core 移植一起设计。

## 已生成的表

| 文件 | 生成脚本 | 来源 / 用途 |
|---|---|---|
| `servantdata.tsv` | `games/fgo/tools/gen_servantdata.ps1` | FGO-py `fgoMetadata.servantData`，Turn 技能评分 |
| `servantlist.tsv` | `games/fgo/tools/gen_servantlist.ps1` | MaaFgo `agent/custom/servant_list.json`（AGPL-3.0），构建从者库：图鉴号/名称/职阶/稀有度/头像模板清单；列 `id, collection_no, name, class, rarity, images`（images 为逗号分隔的模板 stem，无 `.png`），排除 2 个无正式图鉴号的内部变体 |
| `class_cn.tsv` | 手工维护（见下「职阶中文名」节） | 英文 class → 国服 UI 中文职阶名；className 以 Atlas Academy CN 为准，中文名按国服筛选面板实拍登记。注意 `pretender`=身披角色者、`foreigner`=降临者 |
| `equiplist.tsv` | `games/fgo/tools/gen_equiplist.ps1` | MaaFgo `agent/custom/equip_list.json`（AGPL-3.0），构建礼装库：列 `id, collection_no, name, rarity, images, filter_tag`；1176 条 |
| `equiplist_lowstar.tsv` | 与 `games/fgo/flows/_shared/craft_essence.ts` 的 `LOW_STAR_EQUIPS` 同步 | MaaFgo `agent/custom/expball_catalog.json`（AGPL-3.0）的 20 条 1★/2★ 概念礼装目录（不属于 3★+ 的 `equiplist.tsv`），列 `id, name, rarity`；`flow:craft_essence` 用于核验详情页 OCR 名称与星级 |
| （已迁移）`../strategies/` | `bun games/fgo/tools/build_strategies.ts` + `bun games/fgo/tools/validate_strategies.ts` | 关卡战斗策略已迁为 TS 源码 + `dist/manifest.json`/`dist/<category>.js`，原 `quest_strategies.json` 已删除；见 `../strategies/README.md` |
| `battlemeta.tsv` | `games/fgo/tools/gen_battlemeta.zig` | MaaFgo `agent/battle_editor/data/catalog.json`（AGPL-3.0），结构化战斗元数据：从者 ATK / 宝具类型·颜色·倍率·标记 + 3 技能 tags/充能/CD/目标/选项/回合；477 条 |
| `mysticcode.tsv` | `games/fgo/tools/gen_battlemeta.zig` | MaaFgo `agent/battle_editor/data/catalog.json`（AGPL-3.0）与 `agent/custom/mystic_code_data.json`（AGPL-3.0），御主礼装 28 套：名称/男女图标/order_change/回合 |
| `nav/world_nav.fnav` | `games/fgo/tools/gen_world_nav.zig` | Atlas Academy CN `export/CN/nice_war.json`；FNAV v2 单文件二进制表（头部 12B + gzip-9 全局字符串池 + 差分 zigzag varint，约 228 KB），覆盖 231 war / 326 map / 5,209 spot（含 `spotAdds` 别名与同图重名位）/ 15,353 quest（含 `releaseConditions` 前置）/ 1,134 road；由 `core/nav_world.zig` 懒加载并按 mtime/size 热更新，经只读 `fgo.nav-query` 供 TS 查询 |

## 职阶中文名（`class_cn.tsv`）

英文 `class` 与国服 UI 中文职阶名的对应，单独成表，不改 `servantlist.tsv` 的列结构。

- `className` 以 **Atlas Academy CN** 为准：`nice_servant.json` / `/nice/CN/servant/{id}`
  的 `className` 字段。2026-12-19 实测阿瓦隆女士 `2800300`（collectionNo 353）返回
  `pretender`、`rarity=5`，与项目表一致。
- 中文名按国服「从者强化 → 筛选 → 职阶」面板实拍登记，**不用** MaaFgo
  `servant_list.json` 的简写（那里 `pretender` 写作「伪」、`foreigner` 写作「降」）。
- 易错点：`pretender` = **身披角色者**，`foreigner` = **降临者**，不要互换。
- 以后更新：className 从 Atlas 数据同步；中文名随国服 UI 核对后改本表。
