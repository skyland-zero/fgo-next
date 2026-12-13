# tables/ 生成表（计划）

这个目录放生成的数据表：`places.tsv`（章节/地图跳转坐标）、
`servantdata.tsv`（从者技能效果数据）、`servantlist.tsv`（从者名单）。

## 为什么用 TSV 而不是生成 Zig 常量数组

- 生成表是上游 FGO-py / MaaFgo 变更时才动的低频数据，几千行常量数组
  每次变动都吃编译器的 codegen 时间；
- TSV 用 `@embedFile` 嵌进二进制，启动时解析成结构体喂给 core，
  解析几千行只花几毫秒，编译期零负担。

## 生成方式（Phase 3 落地）

`tools/gen_*.ps1` 改为输出 TSV（过渡期双写：旧 Go 常量文件供对拍、
新 TSV 供 Zig，数值比对通过后再删旧的）。

表结构与解析器随 Phase 3 的 core 移植一起设计，当前目录为空占位。
