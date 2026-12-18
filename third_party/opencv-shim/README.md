# OpenCV 裁剪 shim（生产模板匹配后端）

> 完整记录（背景、选型对比、体积/性能数据、踩坑与验证证据）见
> [`docs/opencv-trim-integration.md`](../../docs/opencv-trim-integration.md)；
> 本文件只留操作手册。

模板匹配/缩放/裁剪的运行时唯一实现：OpenCV 只编 **core + imgproc** 两个模块、
静态链接进一个 shim DLL，运行时由 `framework/vision/opencv_shim.zig` 经 `LoadLibraryExW`
动态加载。DLL 缺失时识别/缩放/裁剪 fail-closed，不再回退纯 Zig 实现
（`framework/vision/vision.zig` 只保留图像/模板数据结构与调用辅助）。

## 产物（prebuilt/）

| 文件 | 说明 |
|---|---|
| `automation_opencv_shim.dll` | 5.42 MB。静态 CRT + 裁剪静态 OpenCV，运行时零 OpenCV 依赖（不需要 `OPENCV_DIR`、不需要任何其它 OpenCV DLL） |
| `automation_opencv_shim.lib` | 导入库（当前 Zig 侧走动态加载，链接期不需要它，留作备用） |
| `LICENSE-OpenCV.txt` | OpenCV Apache-2.0 许可证（分发时须保留） |

对比：官方全量 `opencv_world510.dll` 为 79.5 MB；裁剪共享库形态
（core+imgproc+geometry+flann 四个 DLL）为 19.7 MB。静态 shim 靠链接器
死代码剥离只留下 `matchTemplate` 的依赖闭包，故最小。

## 重建

```powershell
pwsh -File third_party/opencv-shim/build_opencv_shim.ps1
```

脚本流程：下载 OpenCV 5.1.0 源码 → CMake 配置裁剪静态构建 → 编译
`opencv_imgproc` → 用 `shim.cpp` 链接出 `prebuilt/automation_opencv_shim.dll`。
依赖：CMake、VS2022 BuildTools（vcvars64.bat）。已有源码/构建目录时可用
`-SourceDir` / `-BuildDir` 复用（静态库存在即跳过配置与构建）。
中间产物在 `work/`（已被 `.gitignore` 忽略）。

裁剪配置要点：

- `-DBUILD_LIST=core;imgproc`（依赖 geometry/flann 自动带上）；
- 关 `WITH_IPP / WITH_OPENCL / WITH_FFMPEG / WITH_VTK`；
- `-DCPU_BASELINE=SSE4_2 -DCPU_DISPATCH=AVX2`（只要 AVX2 派发类别）；
- `-DBUILD_SHARED_LIBS=OFF -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded`；
- **`-DOPENCV_PYTHON_SKIP_DETECTION=ON` 必需**：不加时 OpenCV 5.1 的
  Python 检测宏在静态构建下会以 `find_package` 参数 "OFF" 报错
  （CMake 4.x 下触发，2026-12-13 实测）。

## ABI（shim.cpp ↔ framework/vision/opencv_shim.zig）

```c
int   ocv_abi_version();                    // 7
int   ocv_set_threads(int threads);         // load 后立刻调 setNumThreads(1)
void* ocv_create(const unsigned char* rgba, int w, int h, int threads);
int   ocv_update(void* handle, const unsigned char* rgba, int w, int h);
int   ocv_match(void* handle, const unsigned char* templRgba, int tw, int th,
                int rx, int ry, int rw, int rh,
                double* outScore, int* outX, int* outY);
void* ocv_tmpl_create(const unsigned char* rgb, const unsigned char* mask,
                      int tw, int th);
void  ocv_tmpl_destroy(void* tmpl);
int   ocv_match_tmpl(void* handle, void* tmpl,
                     int rx, int ry, int rw, int rh,
                     double* outScore, int* outX, int* outY);
int   ocv_count_components(void* handle, void* tmpl,
                           int rx, int ry, int rw, int rh,
                           double threshold, int* outCount);
int   ocv_match_all(void* handle, void* tmpl,
                    int rx, int ry, int rw, int rh,
                    double threshold, int max_count,
                    double* outScores, int* outX, int* outY, int* outCount);
int   ocv_resize(const unsigned char* rgba, int w, int h,
                 int nw, int nh, unsigned char* out);
int   ocv_resize_flipped(const unsigned char* rgba, int w, int h,
                         int nw, int nh, unsigned char* out);
int   ocv_crop(const unsigned char* rgba, int w, int h,
               int x, int y, int cw, int ch, unsigned char* out);
void  ocv_destroy(void* handle);
```

- `ocv_create` 内部把帧转 RGB 并持有副本；`threads=0` 用 OpenCV 默认线程数；
- **ABI v7**：`ocv_match_all` 一次 `cv::matchTemplate` 扫描结果矩阵，收集 `isfinite && < threshold` 的候选，按分数稳定排序后以模板尺寸做 NMS（同模板范围不重叠），再按 y/x 排序输出最多 `max_count`（≤256）项；供 `Context.matchAll` / Flow `ctx.matchAll` 多目标识别使用（如列表锚点）；旧 DLL 缺该符号时调用方返回 `MatchAllUnavailable` fail-closed；
- **ABI v6**：`ocv_set_threads(threads)` 暴露 `cv::setNumThreads`；Zig 侧 `tryLoad`
  加载成功后立即设 1，避免首次 `ocv_resize(_flipped)`（发生在 Matcher 创建前）按默认
  逻辑核数建出 12 线程 OpenCV 池（空闲 0 CPU 但占 12 个线程）；旧 DLL 缺该符号时跳过；
- **ABI v3**：`ocv_update` 复用 Hay 的 RGB 缓冲写入新帧；`ocv_tmpl_create` 把模板
  RGB + mask 预处理一次（RGB Mat 拷贝 + mask 仅部分透明时创建），`ocv_match_tmpl`
  直接用它匹配，避免每次重复 RGBA→RGB 与 mask 构造；`ocv_match` 保留为旧兼容入口；
- **ABI v5**：`ocv_resize_flipped` 对倒置源帧缩放后原地翻转目标行（只翻 1280×720
  输出，省掉 MuMu 全分辨率 flip 拷贝），输出与先 `flipRows` 再 `ocv_resize` 逐像素一致；
  旧 DLL 缺符号时回退 `screenshot_into` 得正面帧再 `ocv_resize`；
- **ABI v4**：`ocv_count_components` 一次 `cv::matchTemplate` 求整区结果矩阵，统计
  `isfinite(score) && score < threshold` 的 4-连通域数，供 `detect.countComponents`
  替代逐格 `ocv_match_tmpl` 调用；旧 DLL 缺该符号时调用方回退逐点路径；
- 模板 alpha>127 为掩膜（全掩膜走无掩膜路径，结果一致）；
- `ocv_match` / `ocv_match_tmpl` 内部**手写扫描结果矩阵并跳过 NaN/Inf**，不用 `cv::minMaxLoc`：
  结果矩阵在窗口能量为 0 处含 NaN（0/0），minMaxLoc 含 NaN 时会漏掉真实
  最小值（2026-12-13 在官方版与裁剪版双双复现，处理方式同 MaaFramework）；
- `ocv_resize` 是 4 通道 RGBA `INTER_CUBIC`（与 FGO-py `cv2.resize` 同口径）；
- `ocv_crop` 是 4 通道 RGBA 矩形裁剪（调用方保证区域在界内）；
- `framework/vision/opencv_shim.zig` 对 v2/v3/v4/v5/v7 符号做**可选绑定**，旧 DLL 缺符号时调用方走旧 shim 入口或返回不可用（缺缩放/裁剪 API 即失败，不回到纯 Zig）。

## 构建开关

```powershell
zig build                 # 默认（-Dopencv=true）把 automation_opencv_shim.dll 装进 zig-out/bin
zig build -Dopencv=false  # 仅用于无识别构建：不装 DLL
```

默认构建随 exe 安装 DLL；无 DLL 时 `opencv_shim.load` 返回 `DllNotFound`，
识别/缩放/裁剪 fail-closed（记 error + 未命中），无纯 Zig 回退路径。
