import { createMotion, Easing, effect, Image, Scroll, Text, View, type ScrollRef } from "nsh";
import {
  ContextMenu,
  MenuItem,
  MenuSeparator,
  ResizablePanel,
  ResizablePanelGroup,
} from "nsh/base";
import {
  captureFrame,
  clearLogs,
  copyLogsToClipboard,
  frameUrl,
  livePreviewActive,
  livePreviewEnabled,
  logAutoScroll,
  logSubscriptionEnabled,
  logs,
  previewHeight,
  shotSeq,
  toggleLivePreview,
  toggleLogSubscription,
  updatePanelSizes,
} from "../store";
import { ActionButton, StatusBadge } from "./ui";

function GamePreview() {
  const previewMotion = createMotion();
  let prevSeq = shotSeq();
  effect(() => {
    const seq = shotSeq();
    if (seq !== prevSeq) {
      prevSeq = seq;
      void previewMotion.play({
        keyframes: { opacity: [0.68, 1], scale: [0.992, 1] },
        duration: 170,
        easing: Easing.out(Easing.cubic),
      });
    }
  });

  return (
    /* 16:9 实时画面框：有 WebSocket 二进制 JPEG 帧时显示真图，否则保留占位。 */
    <View
      testID="mock-preview-canvas"
      style={previewMotion.style}
      class="w-full aspect-video rounded-[7px] overflow-hidden bg-[#EEF1F5] dark:bg-white/[0.06] border border-black/[0.04] dark:border-white/[0.08] items-center justify-center gap-0.5"
    >
      <If
        when={Boolean(frameUrl())}
        else={
          <View class="items-center justify-center gap-0.5">
            <Text class="text-[11px] font-normal text-[#6E7781] dark:text-[#9CA3AF]">
              游戏画面占位
            </Text>
            <Text
              class="text-[10px] font-normal text-[#949CA6] dark:text-[#7D8590]"
              style={{ fontVariant: ["tabular-nums"] }}
            >
              {livePreviewEnabled()
                ? livePreviewActive()
                  ? "实时画面已开启 · 等待画面（约 5 秒/帧）"
                  : "实时画面准备中（约 5 秒/帧）"
                : "实时画面已关闭（约 5 秒/帧）"}
            </Text>
            <Text
              class="text-[10px] font-normal text-[#949CA6] dark:text-[#7D8590]"
              style={{ fontVariant: ["tabular-nums"] }}
            >
              1280×720 · #{shotSeq()}
            </Text>
          </View>
        }
      >
        <Image
          testID="live-preview-image"
          src={frameUrl() ?? ""}
          class="w-full h-full"
          style={{ objectFit: "contain" }}
          fadeDuration={0}
        />
      </If>
    </View>
  );
}

export function MonitorPane() {
  let scrollRef: ScrollRef | undefined;

  effect(() => {
    const count = logs().length;
    if (count > 0 && logAutoScroll() && scrollRef) {
      try {
        scrollRef.scrollTo({ y: 999999, animated: false });
      } catch {
        // 测试或未挂载时忽略。
      }
    }
  });

  return (
    <View testID="monitor-pane" class="h-full bg-transparent flex-col">
      <ResizablePanelGroup
        axis="vertical"
        handleClass="h-[4px] bg-transparent group-hover:bg-primary/25 transition-colors"
        onResize={(e) => {
          if (e.sizes.length >= 1) {
            updatePanelSizes(undefined, undefined, e.sizes[0]);
          }
        }}
      >
        {/* 上半区：实时游戏画面预览 */}
        <ResizablePanel
          size={previewHeight()}
          minSize={116}
          maxSize={260}
          class="bg-transparent flex-col"
        >
          <View class="px-1.5 pt-2 pb-1 flex-row items-center justify-between gap-1">
            <View class="flex-row items-center gap-1 min-w-0">
              <Text class="text-[12px] font-medium text-foreground shrink-0">
                游戏画面
              </Text>
              <StatusBadge
                text={`帧#${shotSeq()}`}
                tone={livePreviewActive() ? "info" : "neutral"}
                class="px-1"
              />
            </View>

            <View class="flex-row items-center gap-0.5 shrink-0">
              <ActionButton
                testID="live-preview-toggle-btn"
                label={livePreviewEnabled() ? "画面 开" : "画面 关"}
                size="xs"
                variant={livePreviewEnabled() ? "secondary" : "ghost"}
                class="h-[22px] px-1"
                textClass="text-[11px]"
                tooltip={
                  livePreviewEnabled()
                    ? "关闭实时画面（约 5 秒/帧）"
                    : "开启实时画面（约 5 秒/帧）"
                }
                onPress={() => toggleLivePreview()}
              />
              <ActionButton
                testID="capture-frame-btn"
                label="抓帧"
                size="xs"
                variant="secondary"
                class="h-[22px] px-1"
                textClass="text-[11px]"
                tooltip="立即抓取一帧"
                onPress={() => captureFrame(true)}
              />
            </View>
          </View>

          <Scroll scrollbar={false} class="flex-1" contentClass="px-1.5 pb-1">
            <GamePreview />
          </Scroll>
        </ResizablePanel>

        {/* 下半区：SSE 实时日志流 */}
        <ResizablePanel minSize={140} class="bg-transparent flex-col">
          <View class="px-1.5 pt-1 pb-0.5 flex-row items-center justify-between gap-1">
            <Text
              class="text-[11.5px] font-medium text-foreground"
              style={{ fontVariant: ["tabular-nums"] }}
            >
              日志 ({logs().length}/300)
            </Text>

            <View class="flex-row items-center gap-0.5 shrink-0">
              <ActionButton
                testID="log-subscription-btn"
                label={logSubscriptionEnabled() ? "日志 开" : "日志 关"}
                size="xs"
                variant={logSubscriptionEnabled() ? "secondary" : "ghost"}
                class="h-[22px] px-1"
                textClass="text-[11px]"
                tooltip={
                  logSubscriptionEnabled()
                    ? "关闭日志推送（关闭后重新打开会拉取最新 200 条）"
                    : "开启日志推送（拉取最新 200 条）"
                }
                onPress={() => toggleLogSubscription()}
              />
              <ActionButton
                label={logAutoScroll() ? "滚底" : "手动"}
                size="xs"
                variant="ghost"
                class="h-[22px] px-1"
                textClass="text-[11px]"
                tooltip="切换日志自动滚底"
                onPress={() => logAutoScroll.update((v) => !v)}
              />
              <ActionButton
                testID="copy-logs-btn"
                label="复制"
                size="xs"
                variant="ghost"
                class="h-[22px] px-1"
                textClass="text-[11px]"
                onPress={() => void copyLogsToClipboard()}
              />
              <ActionButton
                testID="clear-logs-btn"
                label="清空"
                size="xs"
                variant="ghost"
                class="h-[22px] px-1"
                textClass="text-[11px]"
                onPress={() => clearLogs()}
              />
            </View>
          </View>

          <ContextMenu
            popupClass="bg-popover border border-border rounded-[8px] shadow-md p-1 min-w-[140px] origin-top-left transition-all duration-100 ease-out"
            popupStartingClass="opacity-0 scale-95"
            popupEndingClass="opacity-0 scale-95 transition-all duration-100"
            trigger={
              <View class="flex-1 bg-transparent">
                <Scroll
                  ref={(r) => {
                    scrollRef = r;
                  }}
                  scrollbar={false}
                  class="flex-1"
                  contentClass="px-2 py-1 gap-1"
                >
                  <Each of={logs()} key={(l) => l.id}>
                    {(entry) => (
                      <View class="group px-1 -mx-1 py-0.5 rounded-[5px] hover:bg-black/[0.03] dark:hover:bg-white/[0.04] transition-colors duration-100 ease-out gap-0.5">
                        <Text
                          class="text-[10px] font-normal text-[#949CA6] dark:text-[#7D8590]"
                          style={{
                            lineHeight: 13,
                            fontVariant: ["tabular-nums"],
                          }}
                        >
                          {entry().time}
                        </Text>
                        <Text
                          class="text-[10.5px] font-normal text-[#6E7781] dark:text-[#9CA3AF] group-hover:text-foreground transition-colors duration-100"
                          style={{ lineHeight: 14.5 }}
                        >
                          {entry().message}
                        </Text>
                      </View>
                    )}
                  </Each>

                  <If when={logs().length === 0}>
                    <View class="py-8 items-center justify-center">
                      <Text class="text-[12px] text-muted-foreground">
                        暂无日志
                      </Text>
                    </View>
                  </If>
                </Scroll>
              </View>
            }
          >
            <MenuItem
              class="px-2.5 py-1.5 rounded-[5px] transition-colors duration-100 hover:bg-secondary focus:bg-secondary"
              onSelect={() => void copyLogsToClipboard()}
            >
              <Text class="text-[13px] text-popover-foreground">
                复制当前日志
              </Text>
            </MenuItem>
            <MenuSeparator class="my-1 h-[1px] bg-border" />
            <MenuItem
              destructive
              class="px-2.5 py-1.5 rounded-[5px] transition-colors duration-100 hover:bg-[#FEE2E2] focus:bg-[#FEE2E2]"
              onSelect={() => clearLogs()}
            >
              <Text class="text-[13px] text-destructive">清空日志</Text>
            </MenuItem>
          </ContextMenu>
        </ResizablePanel>
      </ResizablePanelGroup>
    </View>
  );
}
