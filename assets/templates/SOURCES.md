# 模板资源来源与许可证登记

遵循 `AGENTS.md` 许可证红线，记录本目录外部引入模板的来源与许可证：

- `battle/speed_1.png`, `battle/speed_2.png`, `battle/dialog_skill_use.png`:
  来自 `fgo-davinci-workshop` (`servers/cn/templates/battle/{button_battle_speed_1,button_battle_speed_2,dialog_skill_use}.png`，按 `2/3` 从 `1920×1080` 缩放至 `1280×720`)，许可证 **MIT**。
- `class/`, `class75/`, `class95/`, `class125/`:
  来自 `FGO-py` (`fgoImage/class/` 共 51 个职阶图标，含 `10-3/13-3/14-3`，并分别以 `0.75` / `0.95` / `1.25` 缩放用于 6 敌小标 / 3 敌大标 / 我方底部职阶识别)，许可证 **AGPL-3.0**。
- `servant/<id>/` (40 个新增从者目录，`#426` 起，含 `#444` Ｕ－奥尔加玛丽等):
  来自 `FGO-py` (`fgoImage/servant/`)，补全 `../fgo-go/assets/templates/servant/` 之后的从者 `portrait.png` 与 `card.png`，许可证 **AGPL-3.0**。
- 根目录基础识别模板 (`attack.png`, `battlebegin.png`, `battlecontinue.png`, `arts.png`, `quick.png`, `buster.png`, `cardsealed*.png`, `charge0..2.png`, `critical0..9.png`, `cross.png`, `weak.png`, `resist.png`, `stage1..3.png`, `menu.png`, `skillerror.png`, `rainbow.png`, `apempty.png`, `addfriend.png`, `nofriend.png`, `choosefriend*.png`, `support.png`, `teamindex.png`, `networkerror.png`, `close.png`) 与 `cn/*.png`:
  来自旧工程 `../fgo-go/assets/templates/` 及 `FGO-py` (`fgoImage/cn/storysummon.png`)，许可证 **AGPL-3.0**（与旧工程先例一致，使 `assets/templates` 战斗与基础 UI 可脱离 fallback 自足运行）。
- `tables/skillmeta.tsv`:
  由 `dev/gen_skillmeta.ps1` 从 `MaaFgo` (`agent/battle_editor/data/catalog.json`, **AGPL-3.0**) 提取数值与效果位掩码生成。
- `support/ref.png`:
  来自旧工程 `../fgo-go/assets/templates/support/ref.png`（「助战编队确认」按钮参照模板，用于助战条目定位），许可证 **AGPL-3.0**。
