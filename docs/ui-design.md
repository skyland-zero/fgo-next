# UI 设计方案（跨端架构与亮色工作台规范）

> 状态：**方案定版（2026-12-13）**，供后续 `ui/` 正式界面开发对照实施。
> 现状基线：`ui/App.tsx` 为 D1/Phase 2 占位（设备列表 + 预览截图 + 启停/重载按钮）；
> 命令面 HTTP 与事件面 SSE 客户端已落地 `ui/src/api.ts`，DTO 镜像在 `ui/src/types.ts`。
> 目标运行端：**Windows 桌面**（主挂机场景）、**Web**（远程控制台）、**Android**（移动端控台），
> 由 NSH 0.9.0 TSX 单代码库构建。

---

## 1. 核心定版决策

| 决策项 | 定版结论 | 理由 |
|---|---|---|
| 主设计语言 | **NSH 原生 `shadcn/ui` 风格**（`nsh.json` `"theme"` CSS 变量 + `nsh/base` 无头组件） | NSH 0.9.0 的 `Tokens`/`token()`/`setTheme()` 内建语义即 shadcn/ui `cssVars`，`nsh/base` 组件均为无样式行为原语；顺框架开发零映射损耗，且符合工具型控制台的信息密度要求 |
| 不采用路线 | 不全端手写 Flutter Material Design 3（MD3）外观；不做二次元拟物重皮肤 | MD3 的大色块容器与强留白在 Windows 桌面显松散且增加跨端样板；Android 端原生感可直接借 NSH 系统壳层实现，无需强行覆盖桌面与 Web |
| 默认色彩模式 | **亮色优先（Light-first）**，可选切换跟随系统 / 暗色 | 针对**散光视疲劳**需求：深底亮字易产生光晕（halation），亮色柔纸底配深炭字可显著降低长时间盯屏负担 |
| 跨端组合策略 | **shadcn 工作台内核 + 平台原生壳层** | 业务组件、表单、日志与监控区三端统一；窗口外壳与导航骨架按桌面 / Web / Android 原生习惯自适应 |

---

## 2. 亮色优先与散光友好规范

亮色界面若直接全屏纯白或使用过淡浅灰文字，依然容易眩光或发虚。所有界面与自定义组件遵循以下视觉底线：

### 2.1 色彩与对比度梯度（基于 `nsh.json` `"theme"`）

默认在 `ui/nsh.json` 设置 `"appearance": "light"`（设置页保留 `setColorScheme("light" | "dark" | "system")`）。Token 建议取值如下（对应 `ui/.nsh/types/nsh/tokens.d.ts`）：

| Token | 建议方向（Light） | 示例参考值 | 散光友好考量 |
|---|---|---|---|
| `background` / `sidebar` | 柔和微灰 / 纸白底 | `#F5F6F8` | 避开整屏 `#FFFFFF` 强反光，与 Win11 浅色 Mica 自然衔接 |
| `card` / `popover` | 纯净浅面板底 | `#FFFFFF` / `#FCFCFD` | 通过明度差衬托表单与工作区，不靠重阴影 |
| `border` / `input` | 清晰中性细线 | `#DFE3EA` / `#D1D5DB` | 用 `1px` 细边框明确划界，提升区块辨识度 |
| `foreground` / `card-foreground` | 高可读深炭灰 | `#181A1F` | 避免纯黑贴纯白刺眼，同时保证笔画边缘锐利 |
| `muted` | 淡中性底 | `#ECEFF3` | 用于次级标签底、预览图外垫底框 |
| `muted-foreground` | 中深灰（禁止浅灰） | `#4B5563` / `#52525B` | **禁止使用 `#9CA3AF` 这类过淡灰字**，确保说明文字、单位、占位符不发糊 |
| `primary` / `primary-foreground` | 沉稳迦勒底深蓝 + 白字 | `#1D4ED8` / `#FFFFFF` | 主操作突出但不荧光刺眼 |
| `destructive` | 沉稳深红 | `#B91C1C` / `#DC2626` | 停止任务、强停游戏等危险操作专用 |
| `radius` | 紧凑圆角 | `6px`–`8px` | 工具属性明确，不显臃肿 |

### 2.2 语义状态与日志着色（浅底深字原则）

浅色底面上**禁止使用亮黄、荧光绿等低对比字色**；状态胶囊与 SSE 日志级别统一采用**「深色文字 + 极浅同色底纹/细描边」**：

- **运行中 / 成功（`ok`）**：文字 `#15803D`，浅底 `#DCFCE7`
- **警告（`warn`）**：文字 `#B45309`（深琥珀棕），浅底 `#FEF3C7`
- **错误（`error`）**：文字 `#B91C1C`，浅底 `#FEE2E2`
- **常规信息 / 空闲（`info`）**：文字 `#181A1F` 或 `#334155`，浅底 `#ECEFF3`

### 2.3 字体、字重与排版纪律

1. **字重与字号底线**：Windows 下禁用 `font-light`（300）细体；常规正文与标签用 `13px–14px`（`400`/`500`），标题与关键状态用 `600`；辅助元信息不低于 `12px`。
2. **等宽区域可读性**：SSE 日志流与 JSON 编辑器使用高辨识等宽字体（Windows 优先 `Cascadia Mono` / `Consolas`），行高设为 `1.5`–`1.6`，避免密集字符粘连重影。
3. **等宽数字对齐**：回合数（`turn`）、帧序号（`seq`）、采样间隔、次数与耗时启用等宽数字（`tabular-nums`），刷新时不晃眼。
4. **游戏画面嵌框**：FGO 实时截图偏暗且色彩饱和，嵌入浅色界面时外包 `bg-muted` + `1px` `border` 容器，缓冲边界明暗反差。

---

## 3. Windows 桌面端设计（主挂机场景）

Windows 上采用 **“Win11 原生外壳 + 现代工程工作台（shadcn / Linear / Zed 风格）内核”**，兼顾并排贴靠 MuMu 模拟器的实用性与轻量原生感。

### 3.1 Win11 原生外壳能力（基于 `nsh/desktop`，参考 Argus Fluent 2 + Mica 结构）

1. **一体化标题栏 + 全窗标准 Mica 基底**：
   - `<Window>` 启用 `titleBar: { style: "hidden" }` 搭配 `nsh/base` 的 `<TitleBar>`（自动避让系统窗口控制按钮并兼容 Win11 Snap Layouts），设置 `backdrop: "window"`（映射 Windows 11 标准 **Mica** 材质，避免 Mica Alt 浅色模式下发暗偏灰），外层壳叠加轻雾白半透层 `bg-[#F4F6F9]/55`。
   - 窗口采用 **「1+1」材质分层**（默认紧凑尺寸 `740×615`，最小 `520×460`）：顶栏 `TitleBar` 与左侧任务导航均保持透明直落浅亮 Mica 底板；右侧工作区为**唯一一张微透纯白圆角主画布**（`rounded-[10px] bg-card/88`，主行底部保留 `pb-1.5` 对称 Mica 留白），去掉多余底部状态栏并避免块与块之间堆砌交叉分割线。
2. **默认居中与记忆位置**：启用 `defaultPosition: "center"` 搭配 `restoreBounds: true`，首次启动居中展示并记忆贴靠模拟器旁边的惯用尺寸与坐标。
3. **任务栏进度与托盘挂机**：
   - 利用 `Window` 的 `progress` 字段把任务进度（如 `farm` 场次进度、异常停机切 `error` 红态）直接反映到 Windows 任务栏图标；
   - 利用 `Tray`（后续打包阶段补充）支持最小化进系统托盘持续挂机。

### 3.2 工作台布局（左侧透明导航 + 单张纯白工作画布）

1. **左栏 · 透明任务导航（约 154px，可折叠）**：
   - 顶部：搜索框与 `全部 (23) / 已就绪 (11)` 胶囊切换；
   - 第一项（默认进入）：置顶独立「首页」入口（不计入 23 任务统计），紧随其后为置顶「常用」（默认展开）与按 `TaskDef.group`（「战斗相关」「日常行为」「基础流程」「其他」，默认折叠、搜索时自动展开）组织的 23 个任务；**一级分组标题加粗深色顶格并带轻量数量胶囊，二级任务项统一右缩进 10px 并弱化未选中字重**以拉出清晰层级；选中项采用 WinUI 3 / Argus 同款样式：**纯白圆角卡片底 + 左侧短竖条蓝色指示器**。
2. **右侧唯一纯白主画布（随页面自适应：首页独占全画布；任务页拆分为表单与监控双区）**：
   - **首页门户（`HomeOverview`，启动默认进入，不显示右侧预览窗口与日志）**：采用现代轻量门户 Bento 排版——顶部 `CHALDEA PORTAL` 冰蓝渐层 Hero 名片（`Canvas` 御主徽章与星环装饰、御主名/等级/区服/UID 显隐复制/包名 + 居中「编辑资料」弹窗）；中段非对称 Bento 卡片矩阵（左侧 `Canvas` AP 环形进度仪表盘 + 预计回满耗时，右侧设备通道与后端状态，以及果实库存、从者灵基库、今日挂机三联数据砖）；底部 3 张带微渐变色与矢量图标的快捷启动卡（`自动刷本` / `一键日常` / `实时预览`，需要查看画面或日志时一键切至实时预览或任意任务）；
   - **任务页 · 控制与动态表单（`TaskWorkbench`） + 实时监控区（`MonitorPane`）**：切至「实时预览」或任一任务时拆出左表单与右监控双区；左区延续微雾底 `bg-[#F6F8FB]/75` 承托单列紧凑纯白设置卡片（`SETTING_CARD_CLASS`，高约 `38–40px`），右区默认宽约 `176px`，包含 16:9 浅灰占位背景框（`bg-[#EEF1F5]`，待接实拍截图流）与弱对比度、不分级别的「时间 `10px #949CA6` / 正文 `10.5px #6E7781`」双行日志流。

### 3.3 桌面交互与微动效

- 控件保持紧凑桌面密度（输入与下拉高 `28px`，`xs` 按钮 `24px`），所有可交互元素具备明确的 `hover:` 与键盘 `focus-visible:` 焦点框；
- **参考 Argus / GPUI 的原生微动效**：按钮与胶囊微按压回弹（`transition-all duration-150 ease-out active:scale-[0.97]`）、`Switch` 滑块长按横向拉伸与切换滑动、左侧分组 `Collapsible` 弹性展开（`reveal`）与箭头旋转、选中指示条纵向渐显、折叠侧栏的 `LayoutAnimation` 布局过渡、`Select`/`Popover`/`ContextMenu` 缩放淡入退场、任务与窄屏标签切换的轻位移淡入、截帧刷新微闪与血条/进度条平滑过渡（均走原生动画线程且自动遵循系统减少动态效果）；
- 所有自定义弹框复用 `CenteredDialog`（`m-auto` 视口正中对齐 + `fade` / 微缩放弹出 + 点击遮罩关闭），破坏性或强影响操作（任务运行中急停、`close-game`、后续消耗类任务开关）统一走居中原生 `AlertDialog` 二次确认。

---

## 4. 三端（Windows / Web / Android）自适应策略

同一套 `ui/` 代码通过 NSH 的 `horizontalSizeClass()`（`< 600pt` 为 `"compact"`，`>= 600pt` 为 `"regular"`）和 `platform`（`platform.desktop`、`mobile.isAvailable`）自动切换壳层与密度，不维护多份页面逻辑：

| 维度 | Windows 桌面（`regular` + `desktop`） | Web（宽屏 `regular` / 窄屏 `compact`） | Android（`compact`） |
|---|---|---|---|
| **窗口与顶部导航** | 自绘 `<TitleBar>` + Win11 Mica + `Tray` | 浏览器页内顶栏（`<Head>` 设标题）；无系统标题栏 | `NavStack` + `NavPage`（系统 Toolbar + `BackHandler` 预测性返回） |
| **主骨架布局** | 三栏 `ResizablePanelGroup` | 宽屏走双/三栏工作台；窄屏折叠为单栏标签页 | 底部导航切 3–4 个顶层页面（控制台/任务/设备/日志与设置） |
| **底部 TabBar** | 不使用 | 窄屏用 `nsh/base` 的 `Tabs` 置于底部（`mobile.TabBar` 在 Web 不渲染） | 使用 `nsh/mobile` 的 `TabBar`（Android 原生 MD3 导航栏） |
| **选择器与弹窗** | 桌面弹出浮层 + `AlertDialog` | 弹出浮层 + `AlertDialog` | `Select` 自动呈底部 `Sheet`；确认用原生 `AlertDialog` |
| **触控与反馈** | 紧凑 `32–36px`，重 `hover:` / `focus-visible:` | 按宽/窄自适应尺寸 | 放大触控高度与 `hitSlop`，附加 `android={{ ripple }}` 与 `Haptics` |

### 跨端连接与生命周期解耦（实施前置项）

当前 [App.tsx](file:///d:/Coding/fgo-next/ui/App.tsx) 与 `PLAN.md` §3.3 假设运行在本机桌面（默认连 `127.0.0.1:60715` 且可选 `process.spawn` 拉起 `automation-server.exe`）。扩展到 Web 远程控台与 Android 时须同步解耦：

1. **后端地址与鉴权持久化**：将 `baseUrl` 与 `X-Api-Token` 抽成配置状态，使用 NSH `Storage` 持久化；Web 同源托管时默认使用当前 `origin`（或相对路径）。
2. **进程拉起隔离**：`process.spawn` 自动启动与退出连带关闭后端的能力仅在桌面原生客户端路径开启，Web 与 Android 仅走网络连接模式，连不通时提供清晰的地址/Token 设置引导。

---

## 5. `ui/` 目录演进与契约纪律

1. **建议目录分层**：
   - `ui/nsh.json`：亮色默认主题 `"theme"`、`"appearance": "light"` 与网络/桌面能力配置；
   - `ui/src/types.ts`、`ui/src/api.ts`：冻结契约层与 NSH/HTTP/SSE 隔离层（参考 `PLAN.md` §6 对 NSH 0.9.0 churn 的风险隔离要求，DTO 只许附加字段）；
   - `ui/src/store/`：后端连接配置（`baseUrl`/`token`）、SSE 状态与日志环（限制 300 行）、帧节流与资源释放；
   - `ui/src/components/`：基于 `nsh/base` 封装的统一亮色 shadcn 基础组件（`Card`、`Button`、`Badge`、`Field`、`SelectField`、`LogPanel`、自适应导航壳）；
   - `ui/src/pages/`：设备、任务表单、监控与设置视图；
   - `ui/App.tsx`：组合壳层与窗口/状态生命周期。
2. **性能与资源纪律**：
   - 截图刷新遵循 `PLAN.md` 契约：按 `frame` 事件 `seq` 去重、~4fps 节流，切换或释放旧帧时及时回收资源；
   - SSE 日志队列定长裁剪（最多保留 300 行），避免长时间挂机后前端内存与重绘开销增长。
