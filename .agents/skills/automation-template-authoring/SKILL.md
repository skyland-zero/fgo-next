---
name: automation-template-authoring
description: Author or recalibrate automation image templates safely - choose source screenshots, crop whole stable-background UI blocks first, use alpha masks only for unstable backgrounds/multi-appearance, bench positive and negative scores through automation-mcp, register license sources and update thresholds.
---

# automation 模板制作与阈值校准

在新增/重裁模板、修复误匹配/漏匹配、调整阈值或迁移参考项目模板时使用。开始前读取 `get_skill("mcp-debug")` 与 `get_skill("best-practices")`。

## 快速制模板（Zig 一条命令）

详细参数、预设与完整流程见独立 skill：`get_skill("template-tool")`（`.agents/skills/template-tool/SKILL.md`）。

不用再手工 ffmpeg + PowerShell 逐像素。工具 `tools/template_tool.zig`（用项目自带的
automation_stb.dll / automation_opencv_shim.dll 解码、写 PNG、量分）：

```powershell
# 背景稳定的静态 UI：直接整块裁剪（none），并立即在源帧上量正样本分数
pwsh -File tools/template_tool.ps1 make <截图> <输出.png> <x> <y> <w> <h> none --score
# 背景不稳定/多外观时：裁剪 + 字芯 mask + 量分
pwsh -File tools/template_tool.ps1 make <截图> <输出.png> <x> <y> <w> <h> yellow --score
# 在任意帧上量负样本分数（可给 ROI）
pwsh -File tools/template_tool.ps1 score <帧图> <模板.png> [rx ry rw rh]
```

- 截图任意尺寸，工具自动缩放到 1280×720 再裁剪（与 MaaFgo/MaaFramework 坐标系一致）。
- 默认先整块裁剪（规则 `none`）；只有背景不稳定/多外观时才选 mask preset：`yellow`（R≥215/G≥165/B≤150/R−B≥70）、`yellow-soft`、`white`、
  `cyan`（青描边白字提示）、`gray`、`dark`；也可直接给 `rmin,gmin,bmax,rbmin`。
- 首次运行自动编译 ReleaseFast exe 到 `zig-out/bin/template_tool.exe`（约 1s）；
  DLL 必须在 `zig-out/bin`（常规 `zig build` 已安装）。
- 正样本分数要稳定低于阈值、负样本远离阈值再启用；来源、裁剪方式（整块/是否 mask）与分数登记到 `games/fgo/templates/SOURCES.md`。

## 来源与许可

- 实拍来源优先从 MuMu 用 `screenshot` 抓取 1280×720 归一化帧；临时裁剪图只作检查，不作为运行时资源。
- 引用 FGO-py / MaaFgo（AGPL-3.0）、fgo-davinci-workshop（MIT）或其它上游资源前，按 `AGENTS.md` 许可证红线确认来源并在 `games/fgo/templates/SOURCES.md` / `THIRD_PARTY_NOTICES.md` 中写明；禁止无来源拷贝。
- 需要缩放/裁剪时保持与参考坐标、像素对齐；RGBA alpha>127 即掩膜。

## 模板设计规则

1. 静态 UI 固定外观用模板：按钮、标题、弹窗文案、标签、提示横幅等；不要对静态 UI 用 OCR 或“模板+OCR 兜底”双路径。
2. **静态 UI 模板默认直接整块裁剪**：背景稳定（按钮底色、固定面板、独立弹窗等）、无滚动/动画/大范围透出/明显明暗变化时，直接裁剪含稳定背景的一块（`none`），不需要 mask；高度可贴边，宽度左右留少量余量避免误识别。内置的稳定背景本身就是正向证据，负样本更容易拉开。
3. 只有背景不稳定（底图/战场透出、半透明叠加、滚动、动画/扫光、多外观/多服）导致整块裁剪分数漂移时，才做 mask（只保留字芯/描边或稳定前景，其余透明）；若来源截图背景与实际亮态不一致（例如压暗遮罩图），不得直接整块裁剪冒充实拍模板，应补实拍或明确保留 mask 例外并实机校准。
4. 多种外观/状态（高亮/常态/不同底色）用多模板分别匹配，不靠放宽阈值或单一模板硬吃。
5. ROI 来自实际布局矩形；常量与语义逐字对齐参考项目或实机校准，绑定到明确矩形来源。
6. 模板缺失/加载异常必须 fail-closed，禁止静默跳过或猜分支。

## 实机对拍流程

1. `screenshot(inline=true)` 取正样本帧；再取不同背景/动画帧/同类错误按钮作负样本。
2. 写入/更新 `games/fgo/templates/<area>/<name>.png` 后调用 `reload_templates`。
3. 用 `match` / `match_any` 记录：正样本分数（跨帧稳定低于阈值）、负样本分数（远离阈值）、命中中心与 ROI。
4. 阈值取“正样本最高分 + 余量”与“负样本最低分 - 余量”之间；登记到两组分数与阈值，再更新任务判定常量。
5. 运行 `zig build -Doptimize=ReleaseFast`（或 `dev/devbuild.ps1 -Target mcp`）编译确认，按 MCP 流程做一次任务级验证。

## 常见反模式

- 只看单帧分数就定阈值；不测背景/动画/相邻按钮负样本。
- 对动态数值/名字做模板，或对静态标题做 OCR。
- 为过测试放宽阈值、增加 OCR 兜底、改点击坐标或吞掉异常。
- 把参考项目代码/资源直接拷进仓库而不登记来源与许可。
- 背景稳定的静态按钮/弹窗也习惯性做 mask，丢掉稳定背景提供的正向区分度。
