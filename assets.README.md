# assets 说明（开发期）

模板图与 OCR 模型不复制进本工程，开发期直接引用旧工程
`D:\Coding\fgo-go\assets\`：

```powershell
zig build run -- -templates ../fgo-go/assets/templates -ocr ../fgo-go/assets/ocr
```

- `assets/templates/`：FGO 模板图（根目录与 cn/jp/na/tw 区服子目录）
- `assets/ocr/`：PP-OCRv4 的 det/rec ONNX 模型与字典

Phase 7 打包切换时，把这两个目录拷进 `dist/assets/`，路径参数改为相对
`dist/` 的绝对路径由 UI spawn 时传入。旧工程在全部对拍通过前不删除。
