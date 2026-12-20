// 飞书通知渠道设置：扫码一键创建 / 已有机器人（App 或 Webhook）/ 多渠道路由。
// 支持"后端为准"的凭证语义：GET 回来的 Secret 为空，留空保存=沿用后端已存值。

import { Text, View, Image } from "nsh";
import {
  beginNotifyRegister,
  fetchNotifyConfig,
  fetchNotifyStatus,
  pollNotifyRegister,
  saveNotifyConfig,
  sendNotifyTest,
} from "../api";
import {
  backendBaseUrl,
  backendToken,
  blankNotifyConfig,
  notifyBusy,
  notifyConfig,
  notifyEventOptions,
  notifyMessage,
  notifyRegistration,
  notifyStatus,
  setNotifyChannels,
} from "../store";
import type { NotifyChannelConfig } from "../types";
import {
  ActionButton,
  CardPanel,
  FieldInput,
  SectionBlock,
  SegmentedRow,
  SelectBox,
  StatusBadge,
  SwitchRow,
} from "./ui";

// qrcode-generator（MIT, Kazuhiko Arase）：纯前端 QR，无外部服务。
// @ts-ignore
import qrcodeLib from "../lib/qrcode.js";
const qrcode = qrcodeLib as (
  type: number,
  level: string,
) => {
  addData(data: string): void;
  make(): void;
  getModuleCount(): number;
  isDark(row: number, col: number): boolean;
};

function errText(e: unknown): string {
  return e instanceof Error ? e.message : String(e);
}

function qrDataUrl(url: string): string {
  if (!url) return "";
  const qr = qrcode(0, "M");
  qr.addData(url);
  qr.make();
  const n = qr.getModuleCount();
  const cell = 6;
  const pad = 2;
  let rects = "";
  for (let r = 0; r < n; r++) {
    for (let c = 0; c < n; c++) {
      if (qr.isDark(r, c)) {
        rects += `<rect x="${c * cell + pad}" y="${r * cell + pad}" width="${cell}" height="${cell}"/>`;
      }
    }
  }
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${n * cell + pad * 2}" height="${n * cell + pad * 2}" viewBox="0 0 ${n * cell + pad * 2} ${n * cell + pad * 2}"><rect width="100%" height="100%" fill="#fff"/><g fill="#000">${rects}</g></svg>`;
  return "data:image/svg+xml;charset=utf-8," + encodeURIComponent(svg);
}

function defaultChannel(): NotifyChannelConfig {
  return {
    id: `feishu-${Date.now()}`,
    kind: "feishu",
    enabled: true,
    mode: "app",
    app_id: "",
    app_secret: "",
    domain: "feishu",
    receive_id_type: "open_id",
    receive_id: "",
    webhook_url: "",
    webhook_secret: "",
    allowed_users: [],
    realtime: true,
    notify_events: notifyEventOptions().map((o) => o.value),
    progress_cooldown_s: 60,
    log_push_interval_s: 60,
    log_push_max: 30,
    has_app_secret: false,
    has_webhook_secret: false,
    status: "",
    last_error: "",
  };
}

export function NotifySettings() {
  const channels = () => notifyConfig().channels;
  const busy = () => notifyBusy();
  const reg = () => notifyRegistration();

  function update(index: number, patch: Partial<NotifyChannelConfig>): void {
    const list = [...channels()];
    list[index] = { ...list[index], ...patch };
    setNotifyChannels(list);
  }

  function addChannel(): void {
    setNotifyChannels([...channels(), defaultChannel()]);
  }

  function removeChannel(index: number): void {
    setNotifyChannels(channels().filter((_, i) => i !== index));
  }

  function toggleEvent(index: number, key: string): void {
    const cur = channels()[index].notify_events;
    const set = new Set(cur);
    if (set.has(key)) set.delete(key);
    else set.add(key);
    update(index, { notify_events: [...set] });
  }

  function parseUsers(text: string): string[] {
    return text
      .split(/[,，\s]+/)
      .map((s) => s.trim())
      .filter((s) => s.length > 0);
  }

  async function loadStatus(): Promise<void> {
    try {
      notifyStatus.set(await fetchNotifyStatus(backendBaseUrl(), backendToken()));
    } catch {
      notifyStatus.set({ configured: false, channels: [], last_error: "后端未连接（Mock 模式）" });
    }
  }

  async function save(): Promise<boolean> {
    notifyBusy.set(true);
    notifyMessage.set("保存中…");
    try {
      await saveNotifyConfig(notifyConfig(), backendBaseUrl(), backendToken());
      // 后端为准：保存成功后清掉 UI 暂存 Secret。
      setNotifyChannels(blankNotifyConfig(notifyConfig()).channels);
      notifyMessage.set("已保存（Secret 已由后端加密保存，留空表示不修改）");
      await loadStatus();
      return true;
    } catch (e) {
      notifyMessage.set("保存失败: " + errText(e));
      return false;
    } finally {
      notifyBusy.set(false);
    }
  }

  async function test(): Promise<void> {
    if (!(await save())) return;
    notifyBusy.set(true);
    try {
      await sendNotifyTest("automation 飞书通知连通测试 ✅", backendBaseUrl(), backendToken());
      notifyMessage.set("测试消息已入队，请到飞书确认（渠道无效时状态页会显示 last_error）");
    } catch (e) {
      notifyMessage.set("测试失败: " + errText(e));
    } finally {
      notifyBusy.set(false);
    }
  }

  async function startScan(): Promise<void> {
    notifyBusy.set(true);
    notifyMessage.set("正在生成飞书授权二维码…");
    try {
      const r = await beginNotifyRegister(backendBaseUrl(), backendToken());
      notifyRegistration.set(r);
      notifyMessage.set("请用手机飞书扫码并在浏览器确认创建；完成后点「我已完成扫码」");
    } catch (e) {
      notifyMessage.set("二维码生成失败: " + errText(e));
    } finally {
      notifyBusy.set(false);
    }
  }

  async function checkScan(): Promise<void> {
    const r = reg();
    if (!r) return;
    notifyBusy.set(true);
    try {
      const result = await pollNotifyRegister(r.session, backendBaseUrl(), backendToken());
      if (result.state === "success") {
        const cfg = await fetchNotifyConfig(backendBaseUrl(), backendToken());
        notifyConfig.set(cfg);
        notifyRegistration.set(null);
        notifyMessage.set(
          `创建成功：${result.app_id}${result.open_id ? " · 已把你加入白名单并设为私聊目标" : ""}`,
        );
        await loadStatus();
      } else if (result.state === "pending") {
        notifyMessage.set("等待你在飞书里确认创建…（再点一次重试）");
      } else if (result.state === "expired") {
        notifyRegistration.set(null);
        notifyMessage.set("二维码已过期，请重新生成");
      } else {
        notifyMessage.set(`扫码状态：${result.state} ${result.message}`);
      }
    } catch (e) {
      notifyMessage.set("轮询失败: " + errText(e));
    } finally {
      notifyBusy.set(false);
    }
  }

  return (
    <SectionBlock class="pt-2 border-t border-border">
      <View class="flex-row items-center justify-between">
        <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
          飞书通知（可插拔渠道 · 多类型全部推送）
        </Text>
        <View class="flex-row items-center gap-1.5">
          <StatusBadge
            text={notifyStatus().configured ? "已配置" : "未配置"}
            tone={notifyStatus().configured ? "ok" : "neutral"}
          />
          <ActionButton label="刷新状态" size="xs" disabled={busy()} onPress={() => void loadStatus()} />
        </View>
      </View>

      {/* 扫码一键创建 */}
      <CardPanel class="p-3 gap-2">
        <View class="flex-row items-center justify-between">
          <Text class="text-[14px] leading-[20px] font-semibold text-foreground">扫码创建机器人</Text>
          <View class="flex-row gap-1">
            <ActionButton label="生成二维码" size="xs" variant="primary" disabled={busy()} onPress={() => void startScan()} />
            <If when={reg() !== null}>
              <ActionButton label="我已完成扫码" size="xs" variant="secondary" disabled={busy()} onPress={() => void checkScan()} />
            </If>
          </View>
        </View>
        <If when={reg() !== null}>
          <View class="flex-row items-start gap-3">
            <Image
              src={qrDataUrl(reg()?.url ?? "")}
              style={{ width: 168, height: 168 }}
            />
            <View class="flex-1 gap-1">
              <Text class="text-[12px] leading-[16px] text-muted-foreground">手机飞书扫一扫，确认创建应用</Text>
              <Text class="text-[12px] leading-[16px] font-mono text-foreground">授权码：{reg()?.user_code}</Text>
              <Text class="text-[12px] leading-[16px] text-muted-foreground">
                二维码 10 分钟有效且只能用一次；创建后自动回填 App ID/Secret 并把你加入白名单。
              </Text>
            </View>
          </View>
        </If>
      </CardPanel>

      {/* 渠道列表 */}
      <Each of={channels()} key={(c) => c.id}>
        {(channel, index) => (
          <CardPanel class="p-3 gap-2">
            <View class="flex-row items-center justify-between">
              <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
                渠道 {index() + 1} · {channel().kind}
              </Text>
              <View class="flex-row gap-1">
                <SwitchRow
                  label="启用"
                  checked={channel().enabled}
                  onChange={(v) => update(index(), { enabled: v })}
                />
                <ActionButton label="删除" size="xs" variant="ghost" onPress={() => removeChannel(index())} />
              </View>
            </View>

            <SegmentedRow
              label="接入方式"
              subtitle="应用机器人（实时双向）或群自定义机器人 Webhook"
              items={[
                { value: "app", label: "应用机器人" },
                { value: "webhook", label: "Webhook" },
              ]}
              value={channel().mode}
              onChange={(v) => update(index(), { mode: v })}
            />

            <If when={channel().mode === "app"}>
              <View class="gap-1">
                <Text class="text-[12px] leading-[16px] text-muted-foreground">App ID</Text>
                <FieldInput value={channel().app_id} monospace placeholder="cli_xxx" onChange={(v) => update(index(), { app_id: v })} />
                <Text class="text-[12px] leading-[16px] text-muted-foreground">
                  App Secret {channel().has_app_secret ? "（已保存，留空不修改）" : ""}
                </Text>
                <FieldInput value={channel().app_secret} monospace masked placeholder="留空=沿用已保存值" onChange={(v) => update(index(), { app_secret: v })} />
                <View class="flex-row gap-2">
                  <View class="flex-1 gap-1">
                    <Text class="text-[12px] leading-[16px] text-muted-foreground">版本</Text>
                    <SelectBox
                      items={[
                        { value: "feishu", title: "飞书（国内）" },
                        { value: "lark", title: "Lark（国际）" },
                      ]}
                      value={channel().domain}
                      onChange={(v) => update(index(), { domain: v })}
                    />
                  </View>
                  <View class="flex-1 gap-1">
                    <Text class="text-[12px] leading-[16px] text-muted-foreground">接收者类型</Text>
                    <SelectBox
                      items={[
                        { value: "open_id", title: "open_id（私聊）" },
                        { value: "chat_id", title: "chat_id（群）" },
                      ]}
                      value={channel().receive_id_type}
                      onChange={(v) => update(index(), { receive_id_type: v })}
                    />
                  </View>
                </View>
                <Text class="text-[12px] leading-[16px] text-muted-foreground">接收者 ID（扫码后自动写入；群里 @机器人 /bind 可改）</Text>
                <FieldInput value={channel().receive_id} monospace placeholder="ou_xxx 或 oc_xxx" onChange={(v) => update(index(), { receive_id: v })} />
                <Text class="text-[12px] leading-[16px] text-muted-foreground">允许的用户 open_id（逗号分隔；留空=拒绝所有命令）</Text>
                <FieldInput
                  value={channel().allowed_users.join(", ")}
                  monospace
                  placeholder="ou_xxx, ou_yyy"
                  onChange={(v) => update(index(), { allowed_users: parseUsers(v) })}
                />
                <SwitchRow label="实时长连接" subtitle="在飞书里私聊/@机器人下命令" checked={channel().realtime} onChange={(v) => update(index(), { realtime: v })} />
              </View>
            </If>

            <If when={channel().mode === "webhook"}>
              <View class="gap-1">
                <Text class="text-[12px] leading-[16px] text-muted-foreground">群自定义机器人 Webhook</Text>
                <FieldInput value={channel().webhook_url} monospace placeholder="https://open.feishu.cn/open-apis/bot/v2/hook/..." onChange={(v) => update(index(), { webhook_url: v })} />
                <Text class="text-[12px] leading-[16px] text-muted-foreground">
                  签名密钥 {channel().has_webhook_secret ? "（已保存，留空不修改）" : "（可选）"}
                </Text>
                <FieldInput value={channel().webhook_secret} monospace masked placeholder="留空=沿用已保存值" onChange={(v) => update(index(), { webhook_secret: v })} />
              </View>
            </If>

            <View class="gap-1">
              <Text class="text-[12px] leading-[16px] text-muted-foreground">推送事件</Text>
              <View class="flex-row flex-wrap gap-1">
                <Each of={notifyEventOptions()} key={(o) => o.value}>
                  {(o) => (
                    <ActionButton
                      label={`${channel().notify_events.includes(o().value) ? "●" : "○"} ${o().label}`}
                      size="xs"
                      variant={channel().notify_events.includes(o().value) ? "primary" : "outline"}
                      onPress={() => toggleEvent(index(), o().value)}
                    />
                  )}
                </Each>
              </View>
              <Text class="text-[12px] leading-[16px] text-muted-foreground">进度合并冷却（秒）</Text>
              <FieldInput
                value={String(channel().progress_cooldown_s)}
                numeric
                onChange={(v) => update(index(), { progress_cooldown_s: Number(v) || 60 })}
              />
              <Text class="text-[12px] leading-[16px] text-muted-foreground">
                自动日志推送间隔（秒，0=关闭）；每任务一张卡片，有新日志时原地刷新
              </Text>
              <FieldInput
                value={String(channel().log_push_interval_s)}
                numeric
                onChange={(v) => update(index(), { log_push_interval_s: Number(v) || 0 })}
              />
              <Text class="text-[12px] leading-[16px] text-muted-foreground">每次最多推送最新日志条数（1-50）</Text>
              <FieldInput
                value={String(channel().log_push_max)}
                numeric
                onChange={(v) => update(index(), { log_push_max: Number(v) || 30 })}
              />
            </View>
          </CardPanel>
        )}
      </Each>

      <View class="flex-row items-center justify-between pt-1">
        <ActionButton label="+ 添加渠道" size="xs" variant="outline" onPress={addChannel} />
        <View class="flex-row gap-1">
          <ActionButton label="保存" size="xs" variant="primary" disabled={busy()} onPress={() => void save()} />
          <ActionButton label="发送测试" size="xs" variant="secondary" disabled={busy()} onPress={() => void test()} />
        </View>
      </View>
      <If when={notifyMessage().length > 0}>
        <Text class="text-[12px] leading-[16px] text-muted-foreground">{notifyMessage()}</Text>
      </If>
      <If when={notifyStatus().last_error.length > 0}>
        <Text class="text-[12px] leading-[16px] text-[#B91C1C]">最近错误：{notifyStatus().last_error}</Text>
      </If>
    </SectionBlock>
  );
}
