# OpenCV 裁剪 shim（可选加速路径）

> 完整记录（背景基准、选型对比、体积/性能数据、踩坑与验证证据）见
> [`docs/opencv-trim-integration.md`](../../docs/opencv-trim-integration.md)；
> 本文件只留操作手册。

模板匹配的规范实现仍是纯 Zig 的 `src/vision.zig`（SQDIFF_NORMED + mask，
与旧 Go 版金样对拍）。本目录是 2026-12-13 基准对比后引入的可选加速：
OpenCV 只编 **core + imgproc** 两个模块、静态链接进一个 shim DLL，
运行时由 `src/opencv_shim.zig` 经 `LoadLibraryExW` 动态加载，加载失败
自动回退纯 Zig 实现。

## 产物（prebuilt/）

| 文件 | 说明 |
|---|---|
| `fgo_opencv_shim.dll` | 5.42 MB。静态 CRT + 裁剪静态 OpenCV，运行时零 OpenCV 依赖（不需要 `OPENCV_DIR`、不需要任何其它 OpenCV DLL） |
| `fgo_opencv_shim.lib` | 导入库（当前 Zig 侧走动态加载，链接期不需要它，留作备用） |
| `LICENSE-OpenCV.txt` | OpenCV Apache-2.0 许可证（分发时须保留） |

对比：官方全量 `opencv_world510.dll` 为 79.5 MB；裁剪共享库形态
（core+imgproc+geometry+flann 四个 DLL）为 19.7 MB。静态 shim 靠链接器
死代码剥离只留下 `matchTemplate` 的依赖闭包，故最小。

## 重建

```powershell
pwsh -File third_party/opencv-shim/build_opencv_shim.ps1
```

脚本流程：下载 OpenCV 5.1.0 源码 → CMake 配置裁剪静态构建 → 编译
`opencv_imgproc` → 用 `shim.cpp` 链接出 `prebuilt/fgo_opencv_shim.dll`。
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

## ABI（shim.cpp ↔ src/opencv_shim.zig）

```c
int   ocv_abi_version();                    // 4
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
int   ocv_resize(const unsigned char* rgba, int w, int h,
                 int nw, int nh, unsigned char* out);
int   ocv_crop(const unsigned char* rgba, int w, int h,
               int x, int y, int cw, int ch, unsigned char* out);
void  ocv_destroy(void* handle);
```

- `ocv_create` 内部把帧转 RGB 并持有副本；`threads=0` 用 OpenCV 默认线程数；
- **ABI v3**：`ocv_update` 复用 Hay 的 RGB 缓冲写入新帧；`ocv_tmpl_create` 把模板
  RGB + mask 预处理一次（RGB Mat 拷贝 + mask 仅部分透明时创建），`ocv_match_tmpl`
  直接用它匹配，避免每次重复 RGBA→RGB 与 mask 构造；`ocv_match` 保留为旧兼容入口；
- **ABI v4**：`ocv_count_components` 一次 `cv::matchTemplate` 求整区结果矩阵，统计
  `isfinite(score) && score < threshold` 的 4-连通域数，供 `detect.countComponents`
  替代逐格 `ocv_match_tmpl` 调用；旧 DLL 缺该符号时调用方回退逐点路径；
- 模板 alpha>127 为掩膜（全掩膜走无掩膜路径，结果一致）；
- `ocv_match` / `ocv_match_tmpl` 内部**手写扫描结果矩阵并跳过 NaN/Inf**，不用 `cv::minMaxLoc`：
  结果矩阵在窗口能量为 0 处含 NaN（0/0），minMaxLoc 含 NaN 时会漏掉真实
  最小值（2026-12-13 在官方版与裁剪版双双复现，处理方式同 MaaFramework）；
- `ocv_resize` 是 4 通道 RGBA `INTER_CUBIC`（与 FGO-py `cv2.resize` 同口径）；
- `ocv_crop` 是 4 通道 RGBA 矩形裁剪（调用方保证区域在界内）；
- `src/opencv_shim.zig` 对 v2/v3/v4 符号做**可选绑定**，旧 DLL 缺符号时回退旧路径/纯 Zig。

## 构建开关

```powershell
zig build -Dopencv=true   # 把 fgo_opencv_shim.dll 装进 zig-out/bin
```

不开时 exe 照常构建运行（无 DLL），`opencv_shim.load` 返回 `DllNotFound`，
`vision.matchTemplate` 纯 Zig 路径不受影响。
