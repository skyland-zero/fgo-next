# 设备连接方案（MuMu 模拟器 + 真机）

> 状态：**D1 ADB、D2 MuMu 均已实施并实机验证（2026-12-13）**，D3 真机加固待做。
> D1 落点：`src/device_adb.zig`（枚举/截图/输入全套）、`src/engine.zig`（连接状态机）、
> `src/http_server.zig`（devices/connect/screenshot 真路由）、`src/jpeg.zig`（stb 编码）。
> D2 落点：`src/device_mumu.zig`（Paths/实例/版本门槛/nemu 加载与注册表/键码映射）、
> `src/device_mumu_win.zig`（Toolhelp 进程发现）；引擎 devices 合并 MuMu 条目在前、
> connect 按 `mumu:<index>` 分发、空 serial 优先运行中 MuMu 实例。
> 事实基线：旧工程 `fgo-go/internal/device/` 双通道已在 MuMu 与真机实测过；
> 本方案在此基础上按 MaaFramework 的控制器设计补强，逐项对标见第 2 节。

## 1. 目标与范围

- 覆盖两类设备：**MuMu 模拟器**（专用高速通道 + ADB 通道双入口）、
  **真机/通用模拟器**（ADB，含 USB 与 WiFi 调试序列号）。
- 能力面固定为现有契约：列设备、连接、截图、点/滑/按键/文本、可选启停 App。
- 不做（已定版非目标）：Minitouch/Maatouch 输入加速、Minicap 有损截图、
  无线配对自动化（Android 11+ 配对码流程由用户在系统里完成，后端只认已配对的 `ip:port`）。

## 2. 参考来源映射

| Maa / MaaFramework 设计 | 出处 | 本项目取舍 |
|---|---|---|
| 截图方法分级：EncodeToFileAndPull（慢/高兼容）< Encode < RawWithGzip（中/高兼容）< RawByNetcat < Minicap（有损，不推荐）< EmulatorExtras（最快/仅模拟器）；框架在连接时逐个探测取最快可用 | `MaaFramework/include/MaaFramework/MaaDef.h:307-342` | 借"按方法探测取最快"的结构，**首发只实现两档**：EmulatorExtras（MuMu）与 RawWithGzip（ADB），与旧工程实测组合一致；其余方法列为后续可选档 |
| 输入方法优先级：EmulatorExtras > Maatouch > MinitouchAndAdbKey > AdbShell；默认档排除 EmulatorExtras，需配置开启 | `MaaDef.h:344-370` | 同上取两档：MuMu 走 nemu 输入、ADB 走 AdbShell。AdbShell 慢但兼容性最高，游戏点击场景足够 |
| 设备发现（Toolkit）：按进程关键字识别模拟器家族（MuMu v3/v4/v5+）、解析其管理器输出拿到实例与 ADB 端口、生成设备配置（含 extras 的实例索引） | `MaaFramework/source/MaaToolkit/AdbDevice/AdbDeviceWin32Finder.cpp` | 借版本探测：`MuMuNxDevice.exe`→v5+、`MuMuPlayer.exe`→v4；并借其门槛判断——**MuMuManager 版本 ≥ 6.3.2.0 才支持 extras 输入**，低于门槛该实例只走 ADB |
| MuMu extras：动态加载 `external_renderer_ipc.dll`，静态连接表 + 连接互斥（同实例句柄引用计数）、display_id 按应用启停清缓存、分辨率变化时断开重连、触摸 `contact+1`、touch_move 与 touch_down 同函数、Android→Linux 键码映射表 | `MaaFramework/source/MaaAdbControlUnit/EmulatorExtras/MuMuPlayerExtras.{h,cpp}` | 全盘借鉴（见第 4 节），其中键码映射是旧工程没有的一课：旧 Go 版把 Android keycode 直接传给了 nemu，按键在 MuMu 上实际是错的，新版必须做映射 |
| 截图行序翻转（`cv::flip` 垂直翻转）、RGBA 处理 | `MuMuPlayerExtras.cpp:93-99` | 借语义：逐行逆序 memcpy 到自有缓冲，不依赖 OpenCV |
| 旧工程已验证实现（基线，不重复论证） | `fgo-go/internal/device/{adb,open,mumu,mumu_win}.go` | ADB 的 screencap\|gzip 协议与"以截图实际尺寸为坐标基准"教训、MuMu 的实例枚举与 warmup、设备列表合并规则（MuMu 条目优先）全部平移 |

## 3. 模块与接口（对应现有骨架）

```
src/device.zig          Device 接口（ptr+vtable，已有骨架）+ 统一错误                               CallError
src/device_adb.zig      ADB 实现：devices 枚举、RawWithGzip 截图、AdbShell 输入、启停 App
src/device_mumu.zig     MuMu 实现：DynLib 加载 nemu、实例句柄注册表、截图/触摸/按键（含键码映射表）
src/device_mumu_win.zig 仅 Windows：进程快照定位 MuMuNxDevice.exe 根目录（Toolhelp）
src/device_replay.zig   已有：回放/桩设备（保持接口一致，供无设备联调）
src/engine.zig          设备状态机：当前设备、连接/断开、warmup 帧、frame_seq
src/http_server.zig     /api/devices、/api/device/connect 路由接真
```

接口语义冻结：坐标归一化 0..1；`screenshot` 返回原始分辨率 RGBA（上层 core 再 Fit 到 1280×720）；
`launch_app/stop_app` 为可选能力（仅 ADB 实现，其余返回 `NotImplemented`，与旧版可选接口一致）。

## 4. MuMu 通道（D2）

### 4.1 发现与实例枚举

1. 定位安装根目录，顺位：环境变量 `FGO_MUMU_PATH` → 进程快照找 `MuMuNxDevice.exe`
   （v5+；v4 为 `MuMuPlayer.exe`，见 Maa Win32Finder）取其 exe 路径上溯四层
   （`shell → 版本号 → nx_device → MuMu`）→ 常见安装路径表（旧版 `commonMuMuRoots`）。
2. 候选 DLL 路径：`nx_main\sdk\external_renderer_ipc.dll`（现行），
   `shell\sdk\external_renderer_ipc.dll`（MuMu 12 旧版）。
3. 实例枚举：`MuMuManager.exe info --vmindex all`，解析 JSON
   （`index/name/adb_port/is_process_started`），只把 `running` 的实例放进设备列表；
   MuMuManager 版本 < 6.3.2.0 时按 Maa 门槛标记该实例 extras 不可用（列表里仍显示，走 ADB）。

### 4.2 连接与句柄

- `std.DynLib` 打开 DLL，取 9 个 `nemu_*` 函数指针（签名照旧版 `nemuAPI` 与
  `MuMuPlayerExtras.h` 的函数名常量表）。
- `nemu_connect(根目录 UTF-16, 实例序号)` 得句柄（0=失败，报错回显路径与实例号）。
- 借 Maa 的静态注册表：进程级 `index → (handle, refcount)`，由一把 `std.Io.Mutex` 守，
  引擎切换设备时先 disconnect 旧的，避免泄漏与重复 connect。
- 连接成功立刻 warmup 取一帧定尺寸（失败即关句柄报错），并把该帧送进引擎预览缓存。

### 4.3 截图

- `nemu_get_display_id(handle, 包名或 "default", 0)`：指定包名时缓存 display_id；
  `"default"` **不缓存**（随应用启停变化）；App 启动/停止、分辨率变化时清缓存
  （借 Maa `on_app_started/on_app_stopped/on_image_resolution_changed`）。
- 先以空缓冲探测尺寸 → 分配 `w*h*4` 复用缓冲 → `nemu_capture_display` 填帧；
  返回尺寸与缓冲不一致时重分配并内部重试一次（对上层透明，记 warn 日志），不像旧版那样把错误抛给任务循环。
- 帧行序自下而上：逐行逆序拷贝进调用方持有的 `RgbaImage`（核心层不感知翻转）。

### 4.4 输入

- 点击/滑动：`touch_down(contact+1, x, y)`，滑动时以 16ms 步进用同一函数做 move 插值，
  最后 `touch_up(contact+1)`。整段手势在一把设备互斥锁内完成，中途取消也要补 `touch_up`。
- 按键：`nemu_input_event_key_down/up`，**必须先做 Android→Linux 键码映射**
  （表见 `MuMuPlayerExtras.cpp:222-338`，如 BACK 4→158、ENTER 66→28、ESCAPE 111→1、HOME 3→102），
  未知键码回退原值并记 warn——这是对旧 Go 实现的纠正，单测要覆盖这几个常用键。
- 文本：`nemu_input_text(handle, 字节长度, c_str)`（与 Maa 一致按字节计长，含中文）。

## 5. ADB 通道：模拟器与真机（D1 先行，D3 加固）

### 5.1 发现与状态

- `adb devices` 解析：`序列号 + 状态`（`device`/`offline`/`unauthorized`），
  状态原样透出给 UI（真机未点授权时 UI 必须能看到 `unauthorized` 并提示去手机上确认）。
- `is_emulator` 判定：序列号以 `emulator-`、`127.0.0.1:`、`localhost:` 开头，
  或命中 MuMu 管理器给出的 adb 端口映射。
- 设备列表合并规则（与旧版一致）：MuMu 实例条目在前（`kind="mumu"`，高速通道），
  其后是 ADB 条目（`kind="adb"`）——同一台 MuMu 会出现两个入口，这是故意的：
  用户可选高速 nemu 通道或 ADB 通道排障。MuMu 在场时 ADB 枚举失败不让整个列表失败。

### 5.2 连接语义（/api/device/connect）

- `serial="mumu:<index>"` → MuMu 通道；其余字符串一律当 ADB 序列号。
- `serial=""` 自动选：优先第一个运行中的 MuMu 实例，其次第一个 `state=device` 的 ADB 设备；
  都没有则报错"没有可用设备（adb devices 为空或未授权）"。
- ADB 连接本身是懒的（无长连接）：连上 = warmup 截图一帧成功才算数。
  `unauthorized`/`offline` 设备截图必然失败，把底层错误翻译成给用户看的中文原因
  （未授权→"请在手机上确认 USB 调试授权弹窗"；offline→"设备离线，检查 USB/WiFi 后重连"）。
- 任务运行中**拒绝切换设备**（旧版直接替换指针有竞态，新版显式返回"已有任务在运行"）；
  切换/断开时先停任务线程再关设备，最后把新设备 warmup 帧写进预览缓存并递增 `frame_seq`。

### 5.3 截图（RawWithGzip）

- 命令：`adb -s <serial> exec-out "screencap | gzip -1"`，主机端解压后解析：
  头 12 字节（w、h、`format`），像素偏移 = 总长 − 4·w·h（对头部格式变化不敏感，与旧版一致）。
- 宽高上限校验（≤20000）、长度校验，与旧版 `decodeScreencap` 逐项对齐；单测用合成样本回环。
- **坐标基准只认截图实际尺寸**（旧版实测教训：`wm size` 报面板方向 1440×2560，
  横屏游戏截图是转置的 2560×1440，用 wm size 换算点击会整体错位）。
  warmup 截图后尺寸即锁定；仅在从未截过图时才用 `wm size` 兜底（与旧版一致）。
- 解压实现：**已探针定版——直接用 Zig 标准库 `std.compress.flate` 的 gzip 容器解码**
  （2026-12-13 实测 1280×720 帧正确，零 vendored 依赖，miniz 不再需要）。

### 5.4 输入与应用启停（AdbShell）

- `input tap x y` / `swipe x1 y1 x2 y2 ms`（ms≤0 用 300）/ `keyevent` / `input text`
  （空格转义为 `%s`，与旧版一致）。像素坐标 = 归一化值 × 截图实际宽高。
- 启停 App（仅 ADB）：启动用 `monkey -p <pkg> -c android.intent.category.LAUNCHER 1`，
  停止用 `am force-stop <pkg>`；MuMu 通道返回 `NotImplemented`（与旧版可选接口语义一致）。
- 超时档位沿用旧版任务层：截图/点击/按键 5s，滑动/文本 10s，启停 15s，枚举 10s；
  在 Zig 0.16 用 `Io` 的超时/取消能力实现对应语义（Phase D1 探针确认 API 后落）。

### 5.5 真机注意事项（连接指南要写进 README 的用户操作部分）

- USB：手机开 USB 调试，首次连接在手机上点"允许"（状态 `unauthorized` 即缺这一步）。
- WiFi：用户在系统设置走无线调试配对，或电脑上 `adb tcpip 5555` 后用 `ip:port` 出现；
  后端只枚举已出现的序列号，不做配对自动化。
- 分辨率/方向：以截图实际像素为准，横屏游戏按横屏尺寸换算点击，竖屏 App 同理。
- 保活：ADB 无长连接，每次操作独立起 adb 进程，天然抗断线；
  截图失败向上抛给任务循环既有重试逻辑（Phase 3 core 的 Refresh 重试语义）。

## 6. 并发与所有权

- 任务线程串行使用设备（读帧→判定→点击）；HTTP 面只读引擎缓存帧，不直接碰设备，
  唯一例外是 connect 的 warmup（当时无任务在跑，见 5.2 的守卫）。
- MuMu 设备对象内部一把互斥锁守句柄/display 缓存/复用缓冲与整段手势；
  ADB 设备无状态（仅缓存宽高），每次操作起一个 adb 子进程，锁只守宽高缓存。
- 截图缓冲复用：MuMu 复用成员缓冲再拷出行翻转副本；ADB 侧解压目标缓冲跨帧复用，
  返回仍是调用方拥有的独立 `RgbaImage`（与旧版"不能引用复用缓冲"约束一致）。

## 7. 测试计划

- 纯逻辑单测（无设备）：`adb devices` 输出解析（含 unauthorized/offline/模拟器序列号样本）、
  MuMuManager JSON 解析样本、screencap gzip 合成回环、坐标换算基准、Android→Linux 键码表关键项。
- 真机集成（环境门控，默认跳过）：`FGO_MUMU_TEST=1` 对应旧版 `TestMuMuCapture`，
  连真 MuMu 截图 20 帧测 fps 并落盘 PNG 肉眼验方向；ADB 用连接过的设备冒烟
  （`/api/devices` 看到真机序列号 → connect → `/api/screenshot` 出帧）。

## 8. 里程碑

| 步 | 内容 | 验收 |
|---|---|---|
| D1 | ADB 枚举/解析、RawWithGzip 截图、AdbShell 输入、connect 路由接真、截图端点出帧（JPEG 编码走 vendored stb_image_write） | 模拟器或真机上 `nsh run ui` 能选设备、连接、看到实时预览帧 |
| D2 | MuMu 发现/枚举/nemu 全套（截图+触摸+映射后按键+文本）、句柄注册表 | MuMu 模式下截图与点击可用，按键（BACK）行为正确，帧率显著优于 ADB 并有记录 |
| D3 | 真机加固：unauthorized/offline 错误翻译、分辨率变化自适应、启停 App、连接指南入 README | 拔插 USB、切 WiFi 序列号、旋转屏幕等边界场景有明确行为 |

## 9. 风险与探针（实施前先验）

1. Zig 0.16 的子进程 API（spawn + capture stdout + 超时取消）选型：先写最小探针验证一条截图命令。
2. `std.DynLib` 加载 MuMu DLL 与 Toolhelp 进程快照在 0.16 的可用形态（老 `std.os.windows` 已大改）。
3. ~~标准库 gzip 解码是否够用~~ **已解决（2026-12-13）**：`std.compress.flate.Decompress` + `.gzip` 容器直接可用（配 64KB 窗口缓冲 + `allocRemaining`），miniz 已从依赖清单移除。
4. MuMuManager 版本门槛（extras 输入需 ≥ 6.3.2.0，借 MaaToolkit 的判断）：低于门槛时该实例
   在列表中标注并引导走 ADB，D2 时按本机实际版本确认。
