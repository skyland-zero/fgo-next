# third_party/ Vendored 依赖清单

原则：零包管理器依赖。需要第三方代码时优先选单头文件 C 库直接拷进来，
在 `build.zig` 里以 C 源文件加入、用 `@cImport` 引用。

| 库 | 用途 | 状态 |
|---|---|---|
| `stb_image.h` | PNG/JPEG 解码（模板图、截图帧） | 待放入（Phase 0 探针） |
| `stb_image_write.h` | 预览帧 JPEG 编码 | ✅ 已放入 v1.19（D1，2026-12-13，自 github.com/nothings/stb master）；实现 TU 为 `stb_image_write_impl.c`，声明经 `@cImport` 引用。注意该库无 jpg_to_mem，须用 `stbi_write_jpg_to_func` 回调收集 |
| `stb_image_resize2.h` | 画面 Fit 到 1280x720 的缩放 | 待放入（Phase 2，需与旧版双线性行为对拍） |
| `miniz.c` | gzip inflate（ADB screencap 协议） | 不需要：Zig 标准库 `std.compress.flate`（gzip 容器）已实测可用，D1 起直接用标准库 |
| `onnxruntime_c_api.h` | ONNX Runtime C API 头文件，与随包分发的 `onnxruntime.dll` 同版本 | 待放入（Phase 0 探针确认 `@cImport` 可用性） |

放入每个文件时在下面登记：版本号或抓取来源 URL、许可证。

- stb 系：Public Domain / MIT 双授权（Sean Barrett）。
- miniz：MIT / Public Domain 双授权（Rich Geldreich）。
- ONNX Runtime：MIT License（Microsoft）；dll 版本与头文件必须同版本。

## 不引入的东西（已定版）

- OpenCV：C++ API 无法从 Zig 直连（需 shim），且模板匹配自写足够。
- ncnn / TensorRT / DirectML：YOLO 不在路线内（见 PLAN.md）。
