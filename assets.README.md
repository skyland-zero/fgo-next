# assets 说明

FGO 模板图已迁至 `games/fgo/templates/`；`assets/` 保留 OCR 模型、立绘图源等共享资源。

```powershell
zig build run -- -templates games/fgo/templates -ocr assets/ocr
```

- `games/fgo/templates/`：FGO 模板图（根目录与 cn/jp/na/tw 区服子目录）
- `assets/ocr/`：PP-OCRv4 的 det/rec ONNX 模型与字典

打包时把模板与 OCR 目录拷进分发目录对应位置，路径参数由 UI spawn 时传入。