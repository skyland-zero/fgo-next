# OpenCV 裁剪与集成方案

> 状态：**已实施（2026-12-13，2026-12-17 清理）**。裁剪静态 shim DLL（5.42 MB）+ Zig 动态加载集成
> 落地，默认构建（`-Dopencv=true`）随 exe 分发，是模板匹配/缩放/裁剪的唯一运行时实现；
> DLL 缺失时 fail-closed（已移除纯 Zig 匹配实现与回退路径）。
> 落点：`third_party/opencv-shim/`（shim.cpp、构建脚本、预编译产物）、
> `framework/vision/opencv_shim.zig`（动态加载与 `Matcher`）、`build.zig` 的 `-Dopencv` 开关。
> 本文档是本方案的完整记录（背景基准、选型、构建配置、体积/性能数据、踩坑、验证），
> 操作细节见 `third_party/opencv-shim/README.md`，日常引用以本文为准。

## 1. 背景与目标

- 项目后端为 Zig（`PLAN.md` 定版）：早期曾评测纯 Zig 模板匹配实现，
  但 2026-12-13 基准显示全屏/大模板场景与 OpenCV 差距过大（见第 6 节），
  判定为不可直接接受，启动本方案。
- 2026-12-17 清理：生产路径只保留 OpenCV shim，纯 Zig 模板匹配实现与配套基准已移除；
  DLL 缺失时识别/缩放/裁剪 fail-closed。
- 目标（用户定版）：**保性能，同时控制打包体积**。官方全量
  `opencv_world510.dll` 为 79.5 MB，明显过大；需要裁剪后直接使用，
  且不能要求终端用户安装任何 OpenCV/VS 运行时。

## 2. 方案对比与选型

| 方案 | 额外体积 | 性能 | 结论 |
|---|---|---|---|
| 官方全量 DLL | 79.5 MB（`opencv_world510.dll`，含 dnn/video/calib/gapi 等全模块） | 基准上限 | 否决：体积过大，90% 模块用不到 |
| 裁剪共享库 | 19.7 MB（core+imgproc+geometry+flann 四个 DLL） | 与官方全量基本一致 | 可行，但四文件分发、且仍拆成多 DLL |
| **裁剪静态 shim DLL** | **5.42 MB，单文件** | 与官方全量基本一致（第 6 节） | **选定**：链接器只保留 `matchTemplate` 依赖闭包，体积最小、分发最简，且为唯一匹配路径 |

选定形态：**OpenCV 静态链进单个 shim DLL，Zig 侧动态加载**。
不用静态 `.obj` 链进 Zig exe 的原因：MSVC 编出的 shim.obj 需要
`operator new`、`__GSHandlerCheck`、`__security_cookie` 等 MSVC 运行时符号，
Zig 的 lld 目标链接缺这些库（需手工拼 MSVC/Kits 库路径，脆弱）；
DLL 路线下这些符号由 shim 自己的静态 CRT 提供，Zig exe 完全不耦合。

## 3. 裁剪构建配置

源码：OpenCV **5.1.0**（与本机 scoop 官方包同版本，对比基准一致）；
构建机依赖仅构建期需要：CMake 4.3、VS2022 BuildTools（vcvars64/cl）。

CMake 配置（`third_party/opencv-shim/build_opencv_shim.ps1` 已固化）：

| 配置 | 取值 | 原因 |
|---|---|---|
| `BUILD_LIST` | `core;imgproc` | 实际只需要模板匹配（imgproc）与矩阵/并发基座（core）；其依赖 geometry、flann 自动带上，dnn/video/calib/gapi/highgui 等全部排除 |
| `BUILD_SHARED_LIBS` | `OFF` | 静态归档，供链接器死代码剥离 |
| `CMAKE_MSVC_RUNTIME_LIBRARY` | `MultiThreaded`（/MT） | shim DLL 静态 CRT，终端无需 VS 运行时 |
| `WITH_IPP` | `OFF` | IPPICV 自带数十 MB 且需额外下载；`matchTemplate` 不依赖它（个别掩膜路径慢约三成，见第 6 节） |
| `WITH_OPENCL / WITH_FFMPEG / WITH_VTK` | `OFF` | 无 GPU/视频/GUI 需求，纯瘦身 |
| `CPU_BASELINE` | `SSE4_2` | 基线派发 |
| `CPU_DISPATCH` | `AVX2` | 只编 AVX2 一档内核（本机 Ryzen 5 5600 的最高档；省掉 AVX512 各档的体积与编译时间） |
| `OPENCV_PYTHON_SKIP_DETECTION` | `ON`（**必需**） | 不加时静态构建在 OpenCV 5.1 的 Python 检测宏上以 `find_package` 参数 "OFF" 报错（CMake 4.x 下实测） |
| `BUILD_TESTS/PERF_TESTS/EXAMPLES/DOCS`、`ENABLE_PRECOMPILED_HEADERS` | `OFF` | 不需要的产物与加速项 |

链接 shim 时的库序（静态归档须按依赖顺序）：

```
opencv_imgproc510.lib opencv_imgproc_AVX2.lib
opencv_core510.lib    opencv_core_AVX2.lib
opencv_geometry510.lib opencv_flann510.lib
libclapack.lib ittnotify.lib
ws2_32.lib comctl32.lib advapi32.lib user32.lib ole32.lib oleaut32.lib
```

并须用 `/EXPORT:ocv_create /EXPORT:ocv_match /EXPORT:ocv_destroy` 显式导出——
MSVC 的 DLL 默认不导出全部符号，不写 `/EXPORT` 时产物是空导出表（实测踩过）。

## 4. shim ABI 与两个关键正确性问题

`third_party/opencv-shim/shim.cpp` 初始 ABI 暴露三个 extern "C" 函数（后续 ABI v2/v3/v4/v5 扩展了 resize/crop、模板预处理、整区连通域计数、倒置源帧缩放翻转，完整清单见 `third_party/opencv-shim/README.md`，全文以 shim.cpp 为准）：

```c
void* ocv_create(const unsigned char* rgba, int w, int h, int threads);
int   ocv_match(void* handle, const unsigned char* templRgba, int tw, int th,
                int rx, int ry, int rw, int rh,
                double* outScore, int* outX, int* outY);
void  ocv_destroy(void* handle);
```

- `ocv_create` 把帧 RGBA→RGB 转存持有副本；`threads=0` 用 OpenCV 默认线程数
  （注意 `cv::setNumThreads` 是全局量，多 handle 并存时以最后一次 create 为准）。
- 模板以 RGBA 传入，alpha>127 为掩膜（二值权重 1）；全掩膜时内部走无掩膜
  路径（结果一致），省一次掩膜矩阵分配。
- 返回 0 成功、非 0 失败；分数为 TM_SQDIFF_NORMED（越小越像），坐标为全图。

**手写扫描替代 `cv::minMaxLoc`（必需）**：结果矩阵在窗口能量为 0 处含 NaN
（0/0），`minMaxLoc` 含 NaN 时会漏掉真实最小值——2026-12-13 用诊断程序实测：
两版 OpenCV 在 (60,60) 处分数均为 0，但 minMaxLoc 在裁剪版返回 0.258698、
在官方版返回坐标越界的 (1262,60)。shim 内改为逐行手写扫描并跳过
NaN/Inf（处理方式同 MaaFramework 的 TemplateMatcher.cpp），两版均恢复正确。

## 5. Zig 集成形态

```
third_party/opencv-shim/
  shim.cpp                  shim 源码（ABI 见第 4 节）
  build_opencv_shim.ps1     裁剪构建脚本（下载/配置/构建/链接一键完成）
  README.md                 操作手册（重建命令、开关、产物清单）
  prebuilt/
    automation_opencv_shim.dll     5,684,736 字节（5.42 MiB）
    automation_opencv_shim.lib     导入库（动态加载路线下链接期不需要，留作备用）
    LICENSE-OpenCV.txt      Apache-2.0，分发须保留
framework/vision/opencv_shim.zig         动态加载 + Matcher（ABI v3 模板预处理 / v4 整区连通域）
build.zig                   -Dopencv 开关：装 DLL 进 zig-out/bin + build_options.opencv
```

- **动态加载**：`opencv_shim.load(io, alloc, dll_path?)` 经自声明的
  `LoadLibraryExW/GetProcAddress`（同 `device_mumu.zig` 模式 —— Zig 0.16
  的 `std.DynLib` 在 Windows 是 compileError）。搜索顺序：
  显式路径 → exe 同目录 → cwd 下 `third_party/opencv-shim/prebuilt/` → 裸文件名；
  进程内只加载一次、永不卸载。测试也走这条路径（在仓库根跑 `zig build test` 可直接命中）。
- **失败语义**：加载失败返回 `DllNotFound`，生产识别/缩放/裁剪 fail-closed
  （记 error + 未命中/报错），不存在纯 Zig 回退；exe 不链接该 DLL（缺文件仍可启动，
  但识别不可用）。
- **开关语义**：默认构建（`-Dopencv=true`）把 DLL 装进 `zig-out/bin`；
  `-Dopencv=false` 仅用于无识别构建，动态加载代码恒编入。
- `Matcher` 创建时把帧交给 shim 转存，之后反复 `match` 任意模板；
  模板 RGB+mask 转 RGBA 在内部 scratch 缓冲中复用，不逐帧分配。

## 6. 性能与效果数据

### 6.1 裁剪版 vs 官方全量（最终形态验证）

方法：1280×720 底图（真实游戏截图拉伸）上植入 7 个真实模板
（19×14～334×78，含部分掩膜与不存在模板），全屏与植入点周边 ROI 两组搜索，
每项自校准重复次数（目标约 1–1.5 s）取中位数；Zig 侧 ReleaseFast + shim 动态加载。
机器：Ryzen 5 5600（12 逻辑核），OpenCV 5.1.0。

| 用例 | 裁剪静态 1线程 | 官方全量 1线程 | 差值 | 裁剪静态 默认线程 | 官方全量 默认线程 |
|---|---|---|---|---|---|
| attack ROI | 0.89 | 0.72 | +23% | 0.77 | 0.53 |
| face158 ROI | 3.01 | 2.39 | +26% | 3.04 | 2.59 |
| battlebegin ROI | 3.25 | 2.92 | +11% | 3.24 | 2.41 |
| attack 全屏 | 61.9 | 63.1 | −2% | 31.1 | 28.9 |
| face158 全屏 | 57.3 | 57.1 | 持平 | 42.7 | 47.2 |
| battlebegin 全屏 | 95.5 | 116.0 | −18% | 49.0 | 54.2 |
| apempty 全屏（不存在、掩膜） | 119.1 | 85.2 | +40% | 59.0 | 57.5 |

结论：裁剪后性能与官方全量同量级；唯一可辨差距是掩膜路径单线程约 +40%
（无 IPP 所致），默认多线程下被摊平到 +3%。分数与定位逐项一致
（含第 4 节 NaN 用例在手写扫描后两版均正确）。

### 6.2 体积

| 形态 | 体积 |
|---|---|
| `opencv_world510.dll`（官方全量） | 79.5 MiB |
| 裁剪共享库四件套（core 7.85 + imgproc 8.06 + geometry 3.09 + flann 0.67） | 19.7 MiB |
| **静态 shim（本方案）** | **5.42 MiB，单文件** |

静态归档原始 `.lib` 合计约 112 MB（含全部模块对象），链接到 shim 后
由 `/OPT:REF` 死代码剥离只保留依赖闭包——这是体积骤降的主因。

## 7. 踩坑清单（重建/升级时直接查）

1. **Python 检测宏报错**：静态构建不加 `-DOPENCV_PYTHON_SKIP_DETECTION=ON`
   时在 CMake 阶段以 `find_package` 参数 "OFF" 整体失败（脚本已固化该参数）。
2. **MSVC DLL 空导出**：链接 shim DLL 必须显式 `/EXPORT:ocv_*`，
   否则 DLL 无导出（导入库也不生成），Zig 侧链接期以 undefined symbol 报错。
3. **静态 `.obj` 链不进 Zig exe**：缺 `operator new`、`__GSHandlerCheck`、
   `__security_cookie` 等 MSVC 运行时符号；走 DLL + 动态加载路线绕开（第 2 节）。
4. **`minMaxLoc` 与 NaN**：见第 4 节。新增任何取最优值的 OpenCV 调用都要
   复查结果是否会含 NaN/Inf。
5. **静态链接依赖清单**：除模块库外还有 `libclapack`（lapack 符号）、
   `ittnotify`、`ole32/oleaut32`（CoCreateGuid）、AVX2 派发库
   （`opencv_*_AVX2.lib`）需要手工列进链接行，顺序在前者之后（脚本已固化）。
6. **`cv::setNumThreads` 是全局量**：多 Matcher 并存时线程数以最后一次
   create 为准；当前集成在 load 时传 0（OpenCV 默认）不主动改全局状态。

## 8. 验证证据（2026-12-13）

- `zig build test`：62/62 全绿（含 shim 匹配植入模板用例，
  经 cwd 预编译路径真实加载 DLL 并完成两次搜索断言）。
- `zig build -Dopencv=true`：`zig-out/bin/` 同时产出 `automation-server.exe` 与
  `automation_opencv_shim.dll`；实机启动后 `/api/version`、`/api/status` 正常。
- 独立运行验证：把官方 OpenCV 从 PATH 摘除、目录内仅放 exe + shim DLL，
  基准程序照常运行且分数/定位与官方版逐项一致（静态 CRT 零运行时依赖）。
- 诊断验证：第 4 节 minMaxLoc 用例在手写扫描后两版均正确（0 @ 60,60）。

## 9. 分发与后续扩展

**分发物**（Phase 7 打包时）：`automation-server.exe` + `automation_opencv_shim.dll` +
`LICENSE-OpenCV.txt`（置于 DLL 同目录或 dist 根目录均可，须保留）。
不需要 `OPENCV_DIR` 等任何环境变量，用户机不需要装 OpenCV 或 VS 运行时。

**新增 OpenCV 功能时**（如 resize/找色/连通域）：在 `shim.cpp` 扩 ABI、
同步 `framework/vision/opencv_shim.zig` 的 Fn 类型与测试，重新跑构建脚本并复测
DLL 体积增量与基准（预期仍为个位数 MB 区间，超 15 MB 须重新论证）。

**版本升级时**：改脚本的 `$Version` 与链接行中的库文件名版本段
（510→新版本），重跑第 8 节验证全套；CMake 配置项如有更名以新版文档为准。

**接线现状**：`Context`/`Detect`/MCP 已全部走 OpenCV shim `Matcher`（一帧多问复用；
缩放/裁剪/连通域计数同走 shim）；DLL 缺失 fail-closed。纯 Zig 模板匹配实现与基准
已移除，不再保留双路径。
