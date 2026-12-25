// 周回编队级自动调速档案面板：展示 P95/AIMD 统计、自动固化剧本与离线技能剪枝状态，并支持一键重置。

import { signal, Text, View } from "nsh";
import { fetchFarmProfiles, resetFarmProfile } from "../api";
import { appendLog, backendBaseUrl, backendToken } from "../store";
import { pushToast } from "../toast";
import type { FarmProfileEntry } from "../types";
import { ActionButton, MiniSwitch, ROW_DIVIDER_CLASS, StatusBadge } from "./ui";

function fmtSec(ms: number): string {
  if (!ms || ms <= 0) return "-";
  return `${(ms / 1000).toFixed(1)}s`;
}

export function FarmOptimizerPanel(props: {
  enabled: () => boolean;
  disabled: () => boolean;
  onToggle: (next: boolean) => void;
}) {
  const entries = signal<FarmProfileEntry[]>([]);
  const loading = signal(false);
  const errorMsg = signal("");

  async function refresh() {
    loading.set(true);
    errorMsg.set("");
    try {
      const resp = await fetchFarmProfiles(backendBaseUrl(), backendToken() || undefined);
      const list = Object.values(resp.profiles ?? {});
      list.sort((a, b) => (b.last_used_at ?? 0) - (a.last_used_at ?? 0));
      entries.set(list);
    } catch (e) {
      const msg = e instanceof Error ? e.message : "读取失败";
      errorMsg.set(msg);
      entries.set([]);
    } finally {
      loading.set(false);
    }
  }

  async function handleReset(lineupKey: string, label: string) {
    try {
      await resetFarmProfile(lineupKey, backendBaseUrl(), backendToken() || undefined);
      appendLog("info", `已重置调速档案：${label}`);
      pushToast(`已重置：${label}`, "ok", { id: "farm-opt-reset" });
      await refresh();
    } catch (e) {
      const msg = e instanceof Error ? e.message : "重置失败";
      pushToast(`重置失败：${msg}`, "warn", { id: "farm-opt-reset" });
    }
  }

  void refresh();

  return (
    <View class={ROW_DIVIDER_CLASS}>
      <View class="px-3.5 py-2.5 flex-row items-center justify-between gap-2">
        <View class="flex-1 min-w-0 gap-0.5">
          <Text class="text-[13px] leading-[18px] text-foreground">按编队自动调速</Text>
          <Text class="text-[11px] leading-[15px] text-muted-foreground">
            P95 + AIMD 时序收敛 · 无效御主探测跳过 · 稳态 3T 自动固化
          </Text>
        </View>
        <MiniSwitch
          testID="opt-farm-auto_optimize"
          label="按编队自动调速"
          checked={props.enabled()}
          disabled={props.disabled()}
          onChange={props.onToggle}
        />
      </View>

      <View class={`px-3.5 py-2 ${ROW_DIVIDER_CLASS} flex-row items-center justify-between gap-2`}>
        <Text class="text-[12px] leading-[16px] text-muted-foreground">
          {loading()
            ? "正在读取编队档案…"
            : errorMsg()
              ? `读取失败：${errorMsg()}`
              : `已记录编队桶：${entries().length}`}
        </Text>
        <View class="flex-row items-center gap-1.5">
          <ActionButton
            label="刷新"
            size="xs"
            variant="secondary"
            disabled={loading()}
            onPress={() => void refresh()}
          />
          <If when={entries().length > 0}>
            <ActionButton
              label="全部重置"
              size="xs"
              variant="secondary"
              disabled={loading() || props.disabled()}
              onPress={() => void handleReset("", "全部编队")}
            />
          </If>
        </View>
      </View>

      <If when={entries().length === 0 && !loading() && !errorMsg()}>
        <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS}`}>
          <Text class="text-[11px] leading-[16px] text-muted-foreground">
            暂无记录；开启后刷完一场即按编队指纹自动建桶。
          </Text>
        </View>
      </If>

      <Each of={entries()} key={(p) => p.lineup_key}>
        {(p) => (
          <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} gap-1.5`}>
            <View class="flex-row items-center justify-between gap-2">
              <View class="flex-1 min-w-0 flex-row items-center gap-1.5 flex-wrap">
                <Text
                  class="text-[12px] leading-[16px] font-medium text-foreground"
                  style={{ numberOfLines: 1 }}
                >
                  {p().quest_title || p().lineup_key}
                </Text>
                <StatusBadge
                  text={`${p().wins}/${p().battles} 胜`}
                  tone="ok"
                  class="px-1.5 py-0"
                />
                <If when={p().auto_plan_enabled}>
                  <StatusBadge
                    text={`固化 ${p().auto_plan_turns}T`}
                    tone="info"
                    class="px-1.5 py-0"
                  />
                </If>
                <If when={p().pruned_skills.length > 0}>
                  <StatusBadge
                    text={`剪枝 ${p().pruned_skills.length}`}
                    tone="info"
                    class="px-1.5 py-0"
                  />
                </If>
                <If when={p().backoff_count > 0}>
                  <StatusBadge
                    text={`回退 ${p().backoff_count}`}
                    tone="warn"
                    class="px-1.5 py-0"
                  />
                </If>
              </View>
              <ActionButton
                label="重置"
                size="xs"
                variant="secondary"
                disabled={props.disabled()}
                onPress={() => void handleReset(p().lineup_key, p().quest_title || p().lineup_key)}
              />
            </View>
            <Text class="text-[11px] leading-[15px] text-muted-foreground">
              {`指纹 ${p().lineup_key} · 均 ${fmtSec(p().avg_elapsed_ms)} · P95等卡 ${p().p95_wait_cards_ms || 0}ms · 连稳 ${p().clean_streak} · 异常 ${p().anomaly_count}`}
            </Text>
            <If when={p().pruned_skills.length > 0 || p().prune_blacklist.length > 0}>
              <Text class="text-[11px] leading-[15px] text-muted-foreground">
                {`已剪枝: ${p().pruned_skills.join(", ") || "无"} · 拉黑: ${p().prune_blacklist.join(", ") || "无"}`}
              </Text>
            </If>
          </View>
        )}
      </Each>
    </View>
  );
}
