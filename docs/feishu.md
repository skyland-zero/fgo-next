# 飞书通知 / 实时机器人

`framework/notify/notify.zig` 是可插拔通知中枢：每种 `kind` 通过 `Hub.registerBuilder(kind, BuildFn)` 注册，
渠道实例实现 `ChannelVTable`，Hub 只按配置里的 `kind` 分发、路由与持久化。
配置多个渠道（含不同类型）时，**所有 enabled 渠道都会收到同一条通知**；任一渠道失败只记录
`last_error`，不影响其它渠道。飞书是第一个实现（`framework/notify/notify_feishu.zig`），后续可加钉钉、
Telegram 等，只需实现同一张虚函数表并在 builder 里按 `kind` 构造。

## 两种接入形态

| 形态 | 能力 | 配置 |
|---|---|---|
| 应用机器人（`mode: "app"`） | 实时长连接、私聊/群聊、可 @ 下命令 | 扫码创建或手填 `app_id` / `app_secret` |
| 群自定义机器人（`mode: "webhook"`） | 单向推送到固定群（降级/兼容） | 群设置里添加自定义机器人，复制 Webhook（可选签名密钥） |

### 扫码一键创建（推荐）

设置 → 工作台设置 → 飞书通知 → **生成二维码** → 手机飞书扫码 → 浏览器确认创建 →
**我已完成扫码**。底层是飞书公开的一键创建应用（OAuth2 Device Authorization Grant / RFC 8628）：

1. `POST https://accounts.feishu.cn/oauth/v1/app/registration`，`action=begin` → `device_code` / `user_code`（10 分钟、一次性）。
2. 前端把 `https://open.feishu.cn/page/launcher?user_code=...&addons=...` 渲染成二维码（内嵌 MIT `qrcode-generator`，不请求外部服务）。
3. `action=poll` 成功后自动回填 App ID/Secret、把扫码人的 `open_id` 加入白名单并设为私聊通知目标。

扫码只创建应用；要把机器人拉进群，仍需在群设置 → 群机器人里添加一次（Hermes 同样如此）。
若租户管理员禁止免审发布，请用手动方式填凭证。

### 手动使用已有机器人

- App：填 `app_id` / `app_secret` / `receive_id_type`(`open_id`|`chat_id`) / `receive_id`。
- Webhook：填 `webhook_url`，可填 `webhook_secret`（HMAC-SHA256 签名）。
- **允许的用户 open_id**（逗号分隔）必须非空，否则所有入站命令被忽略（fail-closed）。

## 推送事件

`notify_events` 可选：`start` / `stop` / `error` / `ap` / `progress`。
- 开始/结束/异常/AP 由 Engine 的任务与日志事件触发（不阻塞任务线程）。
- `progress` 默认按 `progress_cooldown_s`（默认 60 秒）合并，避免刷屏。
- 进度计数为 0 的纯阶段切换（如刚进战斗的「战斗中」）不推送；战斗中逐回合只刷新状态/SSE，不推渠道。战斗结算推送 `结算中 · 第 N 回合`，非回合任务推送 `阶段 · 计数`，避免 60 秒合并窗口被「第 0 回合」占掉。
- 发送队列由独立工作线程消费，失败退避由渠道自身处理；配置 POST 时持锁重建，绝不杀任务。

### 自动日志推送（每任务一张实时卡片）

飞书渠道默认每 60 秒检查一次引擎 UI 日志环；**每次任务执行只创建一张消息卡片，任务期间有新日志时原地刷新同一张卡片**（不重复发新卡片）。没有新日志不更新。

- 配置项：`log_push_interval_s`（秒，默认 60，设为 0 关闭）、`log_push_max`（卡片保留该任务最新多少条，默认 30，范围 1..50）。
- 任务边界：`startTask` 递增 `task_run_id` 并记入 UI 日志；任务内日志都带同一 `run_id` 和任务名。任务切换时旧卡片先刷完最后一批日志，新任务再新建一张卡片；任务结束收尾日志仍归属原任务卡片。
- 增量游标：渠道启动/重建时对齐到当前最新事件，不补推历史日志；每次拉取后游标推进到快照时的最新 id（失败只重试卡片刷新，不重复追加同一批日志）。
- 卡片刷新：App 模式首次以 `msg_type=interactive` 发卡并从响应取 `message_id`（卡片 `config.update_multi=true`），之后用 `PATCH /open-apis/im/v1/messages/{message_id}` 的 `content` 原地更新；仅保留当前任务最新 `log_push_max` 条，正文超出 12000 字节预算丢弃较旧行，单行按 UTF-8 边界截断。
- 失败重试：API/网络错误写入 `last_error`，下个周期重试刷新同一张卡片。
- 限制：群自定义机器人 Webhook 不支持更新已发送消息，只能退化为每次更新重新发送卡片；需要实时刷新请用 App 模式。

## 飞书实时命令

私聊直接发，群聊需 @机器人：

| 命令 | 说明 |
|---|---|
| `/status`、`状态` | 当前连接设备/任务/阶段/回合 |
| `/tasks`、`任务列表` | 全部任务 id |
| `/start <任务id>` | 启动任务（走 Engine，与 UI 启停互斥） |
| `/stop`、`停止` | 停止当前任务 |
| `/logs [n]`、`日志摘要` | 最近 n 条日志（最多 30） |
| `/bind` | 把当前会话的 `chat_id` 设为通知目标 |
| `/help`、`帮助` | 帮助 |

3 秒内 ACK；命令异步派发，不在 WebSocket 回调里跑自动化。只允许白名单用户的 `open_id`。

## 配置文件与密钥

默认 `%LOCALAPPDATA%\automation\notify.json`（可用 `-notify-config <path>` 覆盖）：

```json
{
  "version": 1,
  "channels": [
    {
      "id": "feishu-main", "kind": "feishu", "enabled": true,
      "mode": "app", "domain": "feishu",
      "app_id": "cli_xxx", "app_secret": "...",
      "receive_id_type": "open_id", "receive_id": "ou_xxx",
      "allowed_users": ["ou_xxx"], "realtime": true,
      "notify_events": ["start", "stop", "error", "ap", "progress"],
      "progress_cooldown_s": 60,
      "log_push_interval_s": 60,
      "log_push_max": 30
    }
  ]
}
```

Secret 只落后端文件、不入 git；`GET /api/notify/config` 返回时置空并以 `has_app_secret` /
`has_webhook_secret` 标记"已保存"。UI 保存成功后清掉本地暂存，留空表示沿用后端值。

## REST

| 方法 | 路由 | 说明 |
|---|---|---|
| GET / POST | `/api/notify/config` | 读取（脱敏）/ 保存并重建渠道 |
| GET | `/api/notify/status` | 渠道连接状态与最近错误 |
| POST | `/api/notify/test` | 向所有渠道发测试消息 |
| POST | `/api/notify/register/begin` | 扫码创建：生成二维码链接与 session |
| POST | `/api/notify/register/poll` | 轮询创建结果，成功后自动回填配置 |
| POST | `/api/notify/register/cancel` | 取消注册 |

全部走 `X-Api-Token`（后端启用 `-token` 时）。

## 代码结构

- `framework/notify/notify.zig`：Hub + ChannelVTable + 队列 + 配置持久化
- `framework/notify/notify_feishu.zig`：飞书渠道（App/Webhook 出站、设备码流程、builder）
- `framework/notify/feishu_ws.zig`：长连接（bootstrap → WebSocket → pbbp2 protobuf 帧 → 命令）
- `third_party/websocket/`：vendored `karlseguin/websocket.zig`（MIT，已为 Zig 0.17.1 打 `netRead` 补丁）
- `ui/src/components/NotifySettings.tsx`：设置页；`ui/src/lib/qrcode.js`：MIT QR 生成器

## 已知边界 / 排障

- 长连接只支持企业自建应用；bootstrap `/callback/ws/endpoint` 的 body 必须是 `{"AppID":..,"AppSecret":..}`（PascalCase）且不带 Bearer token。飞书要求 3 秒内 ACK，命令执行异步化。
- Zig 仅支持 TLS 1.3；如 `msg-frontier.feishu.cn` 握手失败，先看 `notify_status.last_error`。
- 扫码创建走 `archetype=PersonalAgent`；若长连接提示应用类型不支持，需在开放平台把应用订阅方式设为「使用长连接接收事件」并发布版本，或改手动创建企业自建应用。
- 扫码创建返回的 `expires_in` 可能为 3600（1 小时）；链接仍是一次性，过期请重新生成。
- 租户管理员可能拦截应用免审发布；此时用手动 App/Webhook。
- 每应用最多 50 条长连接；多实例部署时飞书只随机投递给其中一个客户端（集群模式）。
