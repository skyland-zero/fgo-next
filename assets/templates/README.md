# assets/templates

本项目自有的模板资源目录（默认 `-templates assets/templates`）。开发期可用
`-templates-fallback ../fgo-go/assets/templates` 把旧工程模板目录作为回退层，
新模板放这里、旧模板不必复制。

## 来源登记（许可证红线，见 AGENTS.md）

`summon/` 下的国服召唤/登录流程模板取自 **MaaFgo**（github.com/xlxyvergil/MaaFgo，
AGPL-3.0）`assets/resource/cn/image/`，已按旧工程先例登记：

| 文件 | 来源文件 | 用途 |
|---|---|---|
| `summon/entry.png` | `cn/image/召唤.png` | 主界面 MENU 抽屉里的召唤入口 |
| `summon/decide.png` | `cn/image/决定.png` | 抽卡确认对话框 |
| `summon/free_fp10.png` | `cn/image/免费友情池.png` | 友情池「免费召唤10次」按钮 |
| `summon/free_1.png` | `cn/image/免费常驻池.png` | 剧情/常驻池「免费召唤1次」按钮 |
| `summon/free_1_alt.png` | `cn/image/免费常驻池2.png` | 同上（Lily 等活动池变体） |
| `summon/paid_1.png` | `cn/image/每日1石.png` | 每日 1 石（有偿石单抽）按钮 |
| `summon/result.png` | `cn/image/抽卡-强化.png` | 抽卡结果界面（强化页签） |
| `summon/daily_badge.png` | `cn/image/每日免费1抽有次数.png` | 每日免费 1 抽次数徽标（绿幕已转透明） |
| `summon/stone_shortage.png` | `cn/image/石头不足.png` | 石头不足提示 |
| `summon/fp1.png` | `cn/image/友情池1抽.png` | 友情池单抽按钮 |
| `summon/ticket1.png` | `cn/image/召唤1次(无护符).png` | 呼符单抽（无护符） |
| `summon/ticket2.png` | `cn/image/召唤2次.png` | 呼符两抽 |
| `summon/one_ticket.png` | `cn/image/召唤1次.png` | 召唤 1 次按钮（通用） |
| `summon/network_error.png` | `cn/image/断网重连.png` | 断网重连提示 |
| `summon/back.png` | `cn/image/后退按钮.png` | 返回按钮 |

其余模板仍在旧工程 `../fgo-go/assets/templates`（FGO-py 派生，AGPL-3.0，旧工程已登记）。
