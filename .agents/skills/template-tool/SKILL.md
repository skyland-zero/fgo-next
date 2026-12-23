---
name: template-tool
description: Create and calibrate automation image templates in one Zig command - crop stable-background UI blocks directly, apply glyph-core alpha mask only when backgrounds are unstable, measure positive and negative SQDIFF scores, avoid slow manual ffmpeg/PowerShell masking.
---

# Zig 模板制作工具使用指南

新增/重裁/复核自动化静态 UI 模板时使用。工具是 `tools/template_tool.zig`，
包装器 `tools/template_tool.ps1`；它复用项目自带的 `automation_stb.dll`（解码/写 PNG）
和 `automation_opencv_shim.dll`（模板匹配量分），不依赖 Python。

## 何时用

- 要做静态 UI 模板（标题、按钮、标签、提示横幅）：背景稳定时直接整块裁剪（规则 `none`）；背景不稳定/多外观时才做字芯 alpha mask。
- 要快速量某模板在正样本帧与负样本帧上的 SQDIFF 分数，决定阈值。
- 旧模板漏匹配/误匹配，需要换裁剪范围或 mask 规则重做。

## 前置条件

- 从仓库根目录运行（`D:\Coding\neo-fgo`）。
- `zig-out/bin` 里有 `automation_stb.dll` 与 `automation_opencv_shim.dll`
  （正常 `zig build` 已安装）。没有也可以先跑 `zig build`。
- 正样本优先用 MCP `screenshot(inline=true)` 抓的实机帧，或任务产物里的
  `debug/mcp/runs/<id>/last.jpg`；临时裁剪图不要当运行时资源。

## 命令

```powershell
# 背景稳定的静态 UI：直接整块裁剪 + 在源帧上量分（推荐默认）
pwsh -File tools/template_tool.ps1 make <截图> <输出.png> <x> <y> <w> <h> none --score

# 背景不稳定/多外观：裁剪 + mask + 在源帧上量分
pwsh -File tools/template_tool.ps1 make <截图> <输出.png> <x> <y> <w> <h> [规则] [--score]

# 在任意帧上量分（不给 ROI 则全屏搜索）
pwsh -File tools/template_tool.ps1 score <帧图> <模板.png> [rx ry rw rh]
```

**默认整块裁剪**：背景稳定（按钮底色、固定面板、独立弹窗等）的静态 UI 直接含稳定背景裁剪一块，高度可贴边、宽度左右留余量；不需要 mask，稳定背景还能提高负样本区分度。只有背景不稳定（透出底图/滚动/动画/半透明叠加/多外观）时才用下面的 mask 规则。

参数说明：

| 参数 | 含义 |
|---|---|
| `<x> <y> <w> <h>` | 裁剪矩形，1280×720 基准坐标系；源图任意尺寸会自动缩放到 1280×720 再裁 |
| 规则 | 预设名或 `rmin,gmin,bmax,rbmin`；默认 `none`（稳定背景整块裁剪），只有不稳定背景才显式用 mask |
| `--score` | 生成后立即用源帧量正样本分数，必须放在规则之后 |
| `score` 的 ROI | 可选，限制搜索范围，避免别处相似图案污染分数 |

首次运行包装器会自动用 ReleaseFast 编译 exe 到 `zig-out/bin/template_tool.exe`（约 1s）。

## 像素保留规则预设（仅背景不稳定时使用）

| 预设 | 像素保留条件 | 适用 |
|---|---|---|
| `none` | 全部不透明 | **默认**：背景稳定的静态 UI 整块裁剪（按钮/独立弹窗/固定面板） |
| `yellow` | R≥215, G≥165, B≤150, R−B≥70 | 金色/黄色标题字芯（如「技能 获得强化」） |
| `yellow-soft` | R≥190, G≥150, B≥175, R−B≥55 | 偏暗/渐变的黄色字芯 |
| `white` | R,G,B≥200 | 白字字芯（如「强化任务」标题） |
| `cyan` | B>R+20, G>R+10, 亮度>140 | 青色描边白字（如「请点击游戏界面」提示） |
| `gray` | 通道差<20，亮度 80~190 | 中性灰字芯（如锁定行标题） |
| `dark` | R,G,B≤16 | 压暗截图里的黑色字芯（仅作无法取得亮态实拍时的例外） |
| `bright-rim` | 白/金亮芯（R≥150,G≥140,B≥110,亮度≥145）+ 1px 暗描边过渡 | 带深色描边的亮色小图标（如滚动条上下尖端） |
| 自定义 | `215,165,150,70` | 实机取样后写具体阈值 |

背景稳定时不要做 mask。确需 mask 时颜色阈值要在实机截图上取字芯像素样本再定，别照抄；
mask 太松会吃进背景导致分数漂移，太紧会把字芯打碎导致漏匹配。输出 PNG 的 alpha>127 即参与匹配。

## 标准流程（必须做负样本）

1. 用 MCP 在目标页面 `screenshot(inline=true)` 抓正样本；保存或从任务产物取。
2. 先判断背景是否稳定：稳定则按完整 UI 块整块裁剪（`none`），高度可贴边、宽度左右留少量余量，别把无关相邻按钮裁进去；背景不稳定才裁字芯并选 mask。
3. `make ... none --score` 或 `make ... <规则> --score` 看正样本分数；分数应稳定远低于计划阈值。
4. 再取至少 2 张负样本帧（相邻页面、普通战斗帧、相似按钮），用 `score` 量分。
   负样本分数必须远离阈值。
5. 阈值取「正样本最高分 + 余量」与「负样本最低分 − 余量」之间；
   SQDIFF 分数**越低越像**，`score <= threshold` 才命中。
6. 把模板放进 `games/fgo/templates/<area>/`，在 `games/fgo/templates/SOURCES.md`
   登记来源/裁剪/是否 mask 与正负样本分数，在代码里写清 ROI 来源与阈值。
7. MCP `reload_templates`，再跑一次任务级验证。

## 实例（2026-12-18 强化任务卡点）

```powershell
pwsh -File tools/template_tool.ps1 make \
  debug/mcp/observations/mcp-1797607491762-2.jpg \
  games/fgo/templates/settle/skill_power_up_title.png \
  568 178 502 42 yellow --score
# saved ... 502x42 opaque=2642/21084
# score=0.000000 x=568 y=178
pwsh -File tools/template_tool.ps1 score <战斗负样本.jpg> games/fgo/templates/settle/skill_power_up_title.png 540 120 540 120
# score=0.1249
```
阈值取 0.02：正样本 0.0004（跨帧），负样本 ≥0.087。

## 坑

- 裁剪矩形过大（包含大片背景）会显著变差：上面这个标题最初裁 510×50 时分数 0.0786，
  收紧到字芯 bbox 502×42 后降到 0.0004。
- 别把 `--score` 写在规则前面，否则会被当成规则解析。
- `score=1` 或很大通常是 mask 后无有效像素（规则过严）或模板尺寸大于 ROI。
- `BadRoi`：矩形必须满足 x≥0、y≥0、w>0、h>0、x+w≤1280、y+h≤720。
- `StbDllNotFound`/`OpencvDllNotFound`：检查 `zig-out/bin` 下两个 DLL 是否在。
- 静态 UI 禁止用 OCR 兜底；动态数值/名字才允许 OCR。
- 量分只是校准；最终仍要 MCP `match` 在实机当前帧复核并做任务级验证。
