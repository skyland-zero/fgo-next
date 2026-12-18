# third_party/ Vendored 依赖清单

原则：零包管理器依赖。需要第三方代码时优先选单头文件 C 库直接拷进来，
在 `build.zig` 里以 C 源文件加入、用 `@cImport` 引用。

| 库 | 用途 | 状态 |
|---|---|---|
| `stb_image.h` | PNG/JPEG 解码（模板图） | ✅ 已放入 v2.34（2026-12-13，自 github.com/nothings/stb master）；实现 TU 为 `stb_image_impl.c`，声明经 `@cImport` 于 `framework/vision/templates.zig`（模板加载懒解密） |
| `stb_image_write.h` | 预览帧 JPEG 编码 | ✅ 已放入 v1.19（D1，2026-12-13，自 github.com/nothings/stb master）；实现 TU 为 `stb_image_write_impl.c`，声明经 `@cImport` 引用。注意该库无 jpg_to_mem，须用 `stbi_write_jpg_to_func` 回调收集 |
| `stb_image_resize2.h` | 画面 Fit 到 1280x720 的缩放 | 不需要：Fit 走裁剪 OpenCV shim 的 `INTER_CUBIC`（与 FGO-py `cv2.resize` 同口径），2026-12-13 定版 |
| `miniz.c` | gzip inflate（ADB screencap 协议） | 不需要：Zig 标准库 `std.compress.flate`（gzip 容器）已实测可用，D1 起直接用标准库 |
| `onnxruntime_c_api.h` | ONNX Runtime C API 头文件（`@cImport` 只取类型，运行时经 `OrtGetApiBase` 取函数表），与随包分发的 `onnxruntime.dll` 同版本 | ✅ 已放入 v1.17.1（2026-12-13，自 microsoft/onnxruntime tag v1.17.1 `include/onnxruntime/core/session/`）；`framework/vision/ort.zig` 动态加载，dll 缺失降级 NullOcr。基准见 `dev/bench_ocr.zig` |
| `websocket/` | 飞书实时机器人长连接客户端（RFC6455），vendored `karlseguin/websocket.zig` master（MIT，Karl Seguin，2026-12-14）；为 Zig 0.17.1 把 `client.zig` 的 `io.vtable.netRead` 改为 `Io.net.Stream.read`，Windows 握手跳过 `writeTimeout`（避免 WSANOTINITIALISED），其余未改 | ✅ 已放入（纯 Zig 零外部依赖；`framework/notify/feishu_ws.zig` 使用 Client） |
| `opencv-shim/prebuilt/automation_opencv_shim.dll` | 裁剪 OpenCV 5.1.0（仅 core+imgproc 静态链接）的模板匹配/缩放/裁剪 shim（生产唯一后端） | ✅ 已放入（5.42 MB，2026-12-13 裁剪构建，见 `opencv-shim/README.md`；重建脚本 `opencv-shim/build_opencv_shim.ps1`） |
| `quickjs/` | 进程内 TS/JS 任务流程运行时（quickjs-ng 0.18.0，MIT）；仅编引擎 C 库（dtoa/libregexp/libunicode/quickjs）+ `framework/flow/quickjs_bridge.c` 为独立 `flow_quickjs.dll`，不带 CLI/libc 工具 | ✅ 已放入（2026-12-18，自 github.com/quickjs-ng/quickjs commit `97251ae`；来源与版本见 `quickjs/SOURCE.txt`；`framework/flow/quickjs_lib.zig` 运行时 LoadLibraryExW 加载，流程 fail-closed 若 DLL 缺失） |

放入每个文件时在下面登记：版本号或抓取来源 URL、许可证。

- stb 系：Public Domain / MIT 双授权（Sean Barrett）。
- miniz：MIT / Public Domain 双授权（Rich Geldreich）。
- ONNX Runtime：MIT License（Microsoft）；dll 版本与头文件必须同版本。
- OpenCV：Apache-2.0；shim 分发须保留 `opencv-shim/prebuilt/LICENSE-OpenCV.txt`。
- websocket.zig：MIT；LICENSE 已随 `third_party/websocket/LICENSE` 放入，补丁处有行内注释。
- quickjs-ng：MIT；LICENSE 已随 `third_party/quickjs/LICENSE` 放入（Fabrice Bellard / Charlie Gordon / Ben Noordhuis / Saúl Ibarra Corretgé）。

## 不引入的东西（已定版）

- 全量 OpenCV：不引入（79.5 MB 全模块包）。例外是上表的裁剪 shim（仅
  core+imgproc 静态成单个 5.4 MB DLL、动态加载可选启用），决策与基准见 `PLAN.md` 进度记录。
- ncnn / TensorRT / DirectML：YOLO 不在路线内（见 PLAN.md）。
