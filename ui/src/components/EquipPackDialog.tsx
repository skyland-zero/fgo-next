// 礼装卡面扩展包下载弹框：按 5★ / 4★ / 3★ 独立勾选下载（不含 1★ / 2★），默认勾选 5★ 与 4★。
// 复用后端 /api/catalog/equip-packs*（签名校验 + 断点续传 + SHA-256 校验 + 热生效无需重启）。

import { computed, effect, signal, Text, View } from "nsh";
import { Checkbox, Dialog, Progress } from "nsh/base";
import {
  cancelEquipPacksDownload,
  checkEquipPacks,
  fetchEquipPacksStatus,
  startEquipPacksDownload,
} from "../api";
import { backendBaseUrl, backendToken } from "../store";
import { pushToast } from "../toast";
import type { EquipPackItem, EquipPacksStatus } from "../types";
import { ActionButton, StatusBadge } from "./ui";

function fmtMb(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return "—";
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function errorText(e: unknown): string {
  const raw = e instanceof Error ? e.message : String(e);
  const m = raw.match(/^\d+\s+\S+:\s*(.*)$/);
  return m ? m[1] : raw;
}

const DEFAULT_FALLBACK_PACKS: EquipPackItem[] = [
  {
    id: "equip_cards_5",
    rarity: 5,
    label: "5 星礼装",
    file: "equip_cards_5.bin",
    default_selected: true,
    installed: false,
    source: "none",
    local_size: 0,
    local_count: 0,
    remote_available: false,
    remote_size: 0,
    remote_count: 0,
  },
  {
    id: "equip_cards_4",
    rarity: 4,
    label: "4 星礼装",
    file: "equip_cards_4.bin",
    default_selected: true,
    installed: false,
    source: "none",
    local_size: 0,
    local_count: 0,
    remote_available: false,
    remote_size: 0,
    remote_count: 0,
  },
  {
    id: "equip_cards_3",
    rarity: 3,
    label: "3 星礼装",
    file: "equip_cards_3.bin",
    default_selected: false,
    installed: false,
    source: "none",
    local_size: 0,
    local_count: 0,
    remote_available: false,
    remote_size: 0,
    remote_count: 0,
  },
];

export function EquipPackDialog(props: {
  open: () => boolean;
  status: () => EquipPacksStatus | null;
  onStatusChange: (next: EquipPacksStatus) => void;
  onInstalled: () => void;
  onClose: () => void;
}) {
  const selected = signal<Record<number, boolean>>({ 5: true, 4: true, 3: false });
  const checking = signal(false);
  const submitting = signal(false);
  const localErr = signal("");
  let pollTimer: ReturnType<typeof setTimeout> | undefined;
  let wasOpen = false;
  let wasDownloading = false;

  const stopPolling = () => {
    if (pollTimer !== undefined) {
      clearTimeout(pollTimer);
      pollTimer = undefined;
    }
  };

  const schedulePoll = () => {
    if (pollTimer !== undefined) return;
    pollTimer = setTimeout(async () => {
      pollTimer = undefined;
      try {
        const next = await fetchEquipPacksStatus(
          backendBaseUrl(),
          backendToken() || undefined,
        );
        props.onStatusChange(next);
        if (next.state === "downloading" || next.state === "checking") {
          wasDownloading = true;
          schedulePoll();
        } else if (wasDownloading) {
          wasDownloading = false;
          if (next.state === "done") {
            pushToast("礼装卡面扩展包已安装并立即生效", "ok", { id: "equip-packs" });
            props.onInstalled();
          } else if (next.state === "error" && next.error) {
            localErr.set(next.error);
          }
        }
      } catch {
        // 暂缓轮询，等用户重试。
      }
    }, 400);
  };

  const refreshAndCheck = async (remoteCheck: boolean) => {
    localErr.set("");
    checking.set(true);
    try {
      const next = remoteCheck
        ? await checkEquipPacks(backendBaseUrl(), backendToken() || undefined)
        : await fetchEquipPacksStatus(backendBaseUrl(), backendToken() || undefined);
      props.onStatusChange(next);
      if (next.state === "downloading" || next.state === "checking") {
        wasDownloading = true;
        schedulePoll();
      }
    } catch (e) {
      localErr.set(errorText(e));
    } finally {
      checking.set(false);
    }
  };

  effect(() => {
    const isOpen = props.open();
    if (isOpen && !wasOpen) {
      wasOpen = true;
      localErr.set("");
      const st = props.status();
      if (!st || !st.manifest_checked) {
        void refreshAndCheck(true);
      } else if (st.state === "downloading") {
        wasDownloading = true;
        schedulePoll();
      }
    } else if (!isOpen && wasOpen) {
      wasOpen = false;
      stopPolling();
    }
  });

  const packs = computed<EquipPackItem[]>(() => {
    const list = props.status()?.packs;
    return list && list.length > 0 ? list : DEFAULT_FALLBACK_PACKS;
  });

  const isDownloading = () => props.status()?.state === "downloading";
  const isBusy = () =>
    isDownloading() || checking() || submitting() || props.status()?.state === "checking";

  const selectedRarities = computed(() =>
    packs()
      .map((p) => p.rarity)
      .filter((r) => Boolean(selected()[r])),
  );

  const selectedRemoteSize = computed(() => {
    let sum = 0;
    for (const p of packs()) {
      if (selected()[p.rarity]) sum += p.remote_size > 0 ? p.remote_size : p.local_size;
    }
    return sum;
  });

  const progressPct = () => {
    const prog = props.status()?.progress;
    if (!prog || prog.total <= 0) return 0;
    return Math.min(100, Math.round((prog.received / prog.total) * 100));
  };

  const toggleRarity = (rarity: number, next: boolean) => {
    selected.set({ ...selected(), [rarity]: next });
  };

  const startDownload = async () => {
    const rarities = selectedRarities();
    if (rarities.length === 0) {
      localErr.set("请至少勾选一个星级");
      return;
    }
    localErr.set("");
    submitting.set(true);
    try {
      const next = await startEquipPacksDownload(
        rarities,
        backendBaseUrl(),
        backendToken() || undefined,
      );
      props.onStatusChange(next);
      wasDownloading = true;
      schedulePoll();
    } catch (e) {
      localErr.set(errorText(e));
    } finally {
      submitting.set(false);
    }
  };

  const cancelDownload = async () => {
    try {
      const next = await cancelEquipPacksDownload(
        backendBaseUrl(),
        backendToken() || undefined,
      );
      props.onStatusChange(next);
    } catch (e) {
      localErr.set(errorText(e));
    }
  };

  const statusError = () => localErr() || props.status()?.error || "";

  return (
    <Dialog
      testID="equip-pack-dialog"
      open={props.open()}
      role="dialog"
      animation="fade"
      accessibilityLabel="礼装卡面扩展包"
      accessibilityDescription="按 5 星、4 星、3 星选择下载礼装完整卡面扩展包，不包含 1 星与 2 星礼装。"
      onOpenChange={(e) => {
        if (!e.open) props.onClose();
      }}
      backdropClass="bg-black/45 transition-opacity duration-150 ease-out"
      class="m-auto w-[460px] max-w-[92%] bg-card border border-border rounded-[12px] shadow-2xl overflow-hidden"
    >
      <View class="p-4 gap-3">
        <View class="flex-row items-start justify-between gap-2">
          <View class="gap-0.5 flex-1 min-w-0">
            <Text class="text-[16px] leading-[22px] font-semibold text-foreground">
              礼装卡面扩展包
            </Text>
            <Text class="text-[12px] leading-[16px] text-muted-foreground">
              按星级独立下载（WebP 360×615），不包含 1 星与 2 星礼装；默认勾选 5 星和 4 星。
            </Text>
          </View>
          <ActionButton
            testID="equip-pack-close-btn"
            label="✕"
            size="xs"
            variant="ghost"
            onPress={props.onClose}
          />
        </View>

        <View class="gap-2">
          <Each of={packs()} key={(p) => String(p.rarity)}>
            {(p) => {
              const isChecked = () => Boolean(selected()[p().rarity]);
              const isActive = () =>
                isDownloading() && props.status()?.active_rarity === p().rarity;
              const badge = () => {
                if (isActive()) return { text: "下载中", tone: "info" as const };
                if (p().installed) {
                  return {
                    text: p().source === "builtin" ? "已内置" : "已安装",
                    tone: "ok" as const,
                  };
                }
                if (p().remote_available) {
                  return { text: "可下载", tone: "neutral" as const };
                }
                if (props.status()?.manifest_checked) {
                  return { text: "未发布", tone: "warn" as const };
                }
                return { text: "未安装", tone: "neutral" as const };
              };
              const count = () =>
                p().installed && p().local_count > 0
                  ? p().local_count
                  : p().remote_count;
              const size = () =>
                p().remote_size > 0 ? p().remote_size : p().local_size;
              return (
                <View
                  class={`px-3 py-2.5 rounded-[8px] border flex-row items-center justify-between gap-2 transition-colors ${
                    isChecked()
                      ? "bg-[#0067C0]/[0.06] border-[#0067C0]/35 dark:bg-[#3B82F6]/[0.12] dark:border-[#60A5FA]/35"
                      : "bg-white/60 border-black/[0.08] dark:bg-white/[0.04] dark:border-white/[0.09]"
                  }`}
                >
                  <Checkbox
                    testID={`equip-pack-check-${p().rarity}`}
                    checked={isChecked()}
                    disabled={isDownloading()}
                    accessibilityLabel={`选择${p().label}`}
                    onChange={(e) => toggleRarity(p().rarity, e.checked)}
                    class="flex-1 min-w-0 flex-row items-center gap-2.5 disabled:opacity-50"
                    indicatorClass="size-[16px] rounded-[4px] border border-black/25 dark:border-white/30 bg-white dark:bg-white/10 items-center justify-center checked:bg-primary checked:border-primary shrink-0"
                    indicator={
                      <If when={isChecked()}>
                        <Text class="text-[11px] leading-[12px] font-bold text-primary-foreground">
                          ✓
                        </Text>
                      </If>
                    }
                  >
                    <View class="flex-1 min-w-0 gap-0.5">
                      <View class="flex-row items-center gap-1.5 flex-wrap">
                        <Text class="text-[13px] leading-[18px] font-semibold text-foreground">
                          {p().label}
                        </Text>
                        <If when={p().rarity >= 4}>
                          <Text class="text-[11px] leading-[14px] text-muted-foreground">
                            推荐
                          </Text>
                        </If>
                        <If when={p().rarity === 3}>
                          <Text class="text-[11px] leading-[14px] text-muted-foreground">
                            含活动限定与龙脉等
                          </Text>
                        </If>
                      </View>
                      <Text
                        class="text-[11px] leading-[15px] text-muted-foreground"
                        style={{ fontVariant: ["tabular-nums"] }}
                      >
                        {count() > 0 ? `${count()} 张 · ${fmtMb(size())}` : p().file}
                      </Text>
                    </View>
                  </Checkbox>

                  <StatusBadge text={badge().text} tone={badge().tone} class="shrink-0 px-2" />
                </View>
              );
            }}
          </Each>
        </View>

        <If when={isDownloading()}>
          <View class="gap-1.5 px-3 py-2.5 rounded-[8px] bg-black/[0.03] dark:bg-white/[0.05] border border-black/[0.06] dark:border-white/[0.08]">
            <View class="flex-row items-center justify-between gap-2">
              <Text class="text-[12px] leading-[16px] font-medium text-foreground">
                {`正在下载 ${props.status()?.active_rarity || ""} 星礼装…（${(props.status()?.progress.completed ?? 0) + 1}/${props.status()?.progress.count ?? 1}）`}
              </Text>
              <Text
                class="text-[12px] leading-[16px] text-muted-foreground"
                style={{ fontVariant: ["tabular-nums"] }}
              >
                {`${progressPct()}%`}
              </Text>
            </View>
            <Progress
              value={progressPct()}
              class="w-full"
              trackClass="h-1.5 w-full rounded-full bg-black/[0.06] dark:bg-white/[0.1]"
              indicatorClass="h-full rounded-full bg-primary"
            />
            <Text
              class="text-[11px] leading-[14px] text-muted-foreground"
              style={{ fontVariant: ["tabular-nums"] }}
            >
              {`${fmtMb(props.status()?.progress.received ?? 0)} / ${fmtMb(props.status()?.progress.total ?? 0)}`}
            </Text>
          </View>
        </If>

        <If when={Boolean(statusError())}>
          <View class="px-3 py-2 rounded-[6px] bg-[#FEF3C7] dark:bg-[#3A2B12] border border-[#F59E0B]/30">
            <Text class="text-[12px] leading-[16px] text-[#9A5B13] dark:text-[#FCD34D]">
              {statusError()}
            </Text>
          </View>
        </If>

        <Text class="text-[11px] leading-[15px] text-muted-foreground">
          下载完成后保存至安装目录 features\ 并立即生效，后续应用更新与普通卸载会保留。
        </Text>

        <View class="flex-row items-center justify-between gap-2 pt-1 border-t border-black/[0.06] dark:border-white/[0.08]">
          <ActionButton
            testID="equip-pack-check-btn"
            label={checking() ? "检查中…" : "检查可用包"}
            size="sm"
            variant="ghost"
            disabled={isBusy()}
            onPress={() => void refreshAndCheck(true)}
          />
          <View class="flex-row items-center gap-2">
            <If when={isDownloading()}>
              <ActionButton
                testID="equip-pack-cancel-btn"
                label="取消下载"
                size="sm"
                variant="outline"
                onPress={() => void cancelDownload()}
              />
            </If>
            <If when={!isDownloading()}>
              <ActionButton
                testID="equip-pack-download-btn"
                label={
                  selectedRemoteSize() > 0
                    ? `下载所选（${fmtMb(selectedRemoteSize())}）`
                    : "下载所选"
                }
                size="sm"
                variant="primary"
                disabled={isBusy() || selectedRarities().length === 0}
                onPress={() => void startDownload()}
              />
            </If>
          </View>
        </View>
      </View>
    </Dialog>
  );
}
