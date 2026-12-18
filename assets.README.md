# assets 说明

顶层 `assets/` 仅保留游戏无关的共享运行时资源（OCR）；FGO 模板、卡图与资源抓取产物已归入 `games/fgo/`。

```powershell
zig build run -- -templates games/fgo/templates -ocr assets/ocr
```

- `assets/ocr/`：PP-OCRv4 的 det/rec ONNX 模型、词典与 `onnxruntime.dll`（通用 OCR，游戏包共享）
- `games/fgo/templates/`：FGO 模板图（根目录与 cn/jp/na/tw 区服子目录）
- `games/fgo/cards/`：FGO 立绘卡图（`/api/catalog/image` 运行时使用，与 `templates/` 同级）
- `games/fgo/assets/`：下载源图 `cards-src/` / `portraits-src/`（gitignore）与 Atlas 清单/缺失表

打包时把模板、FGO 卡图与 OCR 目录拷进分发目录对应位置，路径参数由 UI spawn 时传入。