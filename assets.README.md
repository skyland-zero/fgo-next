# assets 说明

模板图与 OCR 模型均随本工程放在 `assets\` 目录内。

```powershell
zig build run -- -templates assets/templates -ocr assets/ocr
```

- `assets/templates/`：FGO 模板图（根目录与 cn/jp/na/tw 区服子目录）
- `assets/ocr/`：PP-OCRv4 的 det/rec ONNX 模型与字典

打包时把这两个目录拷进 `dist/assets/`，路径参数改为相对
`dist/` 的绝对路径由 UI spawn 时传入。