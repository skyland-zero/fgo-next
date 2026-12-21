import { createMotion, Easing, effect, Image, Scroll, signal, Text, View, type ScrollRef } from "nsh";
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
  currentTask,
  formatElapsed,
  frameUrl,
  isRunning,
  lastTaskSummary,
  livePreviewActive,
  livePreviewEnabled,
  logAutoScroll,
  logSubscriptionEnabled,
  logs,
  previewHeight,
  runMetrics,
  setTaskOption,
  shotSeq,
  startTask,
  status,
  stopTask,
  taskOptsMap,
  taskProgressRatio,
  tasks,
  todayRuns,
  toggleLivePreview,
  toggleLogSubscription,
  updatePanelSizes,
} from "../store";
import { ActionButton, FieldInput, StatusBadge } from "./ui";
import { Progress } from "nsh/base";

function GamePreview(props: { compact?: boolean }) {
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
      class="w-full aspect-video rounded-[8px] overflow-hidden bg-[#EEF1F5] dark:bg-white/[0.06] border border-black/[0.05] dark:border-white/[0.08] items-center justify-center gap-1"
    >
      <If
        when={Boolean(frameUrl())}
        else={
          <View class="items-center justify-center gap-1 px-2">
            <Text
              class={`font-normal text-[#6E7781] dark:text-[#9CA3AF] text-center ${
                props.compact ? "text-[12px] leading-[16px]" : "text-[14px] leading-[20px]"
              }`}
            >
              游戏画面占位
            </Text>
            <Text
              class={`font-normal text-[#949CA6] dark:text-[#7D8590] text-center text-[12px] leading-[16px]`}
              style={{ fontVariant: ["tabular-nums"] }}
            >
              {livePreviewEnabled()
                ? livePreviewActive()
                  ? props.compact
                    ? "已开启 · 等待帧"
                    : "实时画面已开启 · 等待画面（约 5 秒/帧）"
                  : props.compact
                    ? "画面准备中…"
                    : "实时画面准备中（约 5 秒/帧）"
                : props.compact
                  ? "画面已关闭 · 约 5s/帧"
                  : "实时画面已关闭（约 5 秒/帧）"}
            </Text>
            <Text
              class={`font-normal text-[#949CA6] dark:text-[#7D8590] text-center text-[12px] leading-[16px]`}
              style={{ fontVariant: ["tabular-nums"] }}
            >
              #{shotSeq()}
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

function PreviewTaskBar() {
  const previewTask = () => tasks().find((t) => t.id === "preview");
  const intervalVal = () => taskOptsMap()["preview"]?.["interval"] ?? "300";
  const isThisRunning = () => status().task_id === "preview";

  return (
    <View class="px-4 py-2.5 bg-white/25 dark:bg-white/[0.02] border-b border-black/[0.06] dark:border-white/[0.08] flex-row flex-wrap items-center justify-between gap-2 shrink-0">
      <View class="flex-row items-center gap-1.5 min-w-0 flex-1">
        <View
          class={`size-2 rounded-full shrink-0 ${
            !status().connected
              ? "bg-[#DC2626]"
              : isThisRunning()
                ? "bg-[#16A34A]"
                : "bg-[#94A3B8]"
          }`}
        />
        <Text class="text-[14px] leading-[20px] font-semibold text-foreground shrink-0">
          {previewTask()?.name ?? "实时预览"}
        </Text>
        <If
          when={isThisRunning()}
          else={<StatusBadge text="已就绪" tone="info" class="px-1.5" />}
        >
          <StatusBadge text={status().stage || "采样中"} tone="ok" class="px-1.5" />
        </If>
      </View>

      <View class="flex-row items-center gap-1.5 shrink-0">
        <View class="flex-row items-center gap-1.5 mr-0.5">
          <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground shrink-0">
            采样间隔(ms)
          </Text>
          <View class="w-[62px]">
            <FieldInput
              testID="opt-preview-interval"
              accessibilityLabel="采样间隔(ms)"
              value={intervalVal()}
              numeric
              placeholder="300"
              disabled={isRunning()}
              onChange={(v) => setTaskOption("preview", "interval", v)}
            />
          </View>
        </View>
        <ActionButton
          testID="stop-task-btn"
          label="停止任务"
          size="xs"
          variant={isRunning() ? "destructive" : "outline"}
          disabled={!isRunning()}
          onPress={() => stopTask()}
        />
        <ActionButton
          testID="start-task-btn"
          label={isThisRunning() ? "执行中…" : "▶ 开始执行"}
          size="xs"
          variant="primary"
          disabled={isRunning()}
          onPress={() => void startTask("preview")}
        />
      </View>
    </View>
  );
}

function MetricTile(props: {
  label: string;
  value: string;
  sub: string;
  accent?: boolean;
}) {
  return (
    <View class="flex-1 min-w-0 rounded-[8px] bg-white/68 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08] px-2.5 py-2 justify-center gap-0.5">
      <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground" style={{ numberOfLines: 1 }}>
        {props.label}
      </Text>
      <Text
        class={`text-[16px] leading-[22px] font-semibold ${
          props.accent ? "text-primary" : "text-foreground"
        }`}
        style={{ fontVariant: ["tabular-nums"], numberOfLines: 1 }}
      >
        {props.value}
      </Text>
      <Text
        class="text-[12px] leading-[16px] font-normal text-[#949CA6] dark:text-[#7D8590]"
        style={{ fontVariant: ["tabular-nums"], numberOfLines: 1 }}
      >
        {props.sub}
      </Text>
    </View>
  );
}

function PreviewToolbar(props: { dense?: boolean; meta?: string }) {
  const dense = () => Boolean(props.dense);
  const btnCls = () => (dense() ? "h-[24px] px-1.5" : "h-[24px] px-2");
  const txtCls = () => "text-[12px] leading-[16px]";

  return (
    <View class="flex-row items-center justify-between gap-1.5 shrink-0">
      <View class="flex-row items-center gap-1.5 min-w-0">
        <Text
          class={`font-semibold text-foreground shrink-0 ${
            dense() ? "text-[12px] leading-[16px]" : "text-[14px] leading-[20px]"
          }`}
        >
          游戏画面
        </Text>
        <StatusBadge
          text={`帧#${shotSeq()}`}
          tone={livePreviewActive() ? "info" : "neutral"}
          class="px-1.5"
        />
        <If when={Boolean(props.meta)}>
          <Text
            class="text-[12px] leading-[16px] font-normal text-[#949CA6] dark:text-[#7D8590] shrink-0"
            style={{ fontVariant: ["tabular-nums"] }}
          >
            {props.meta}
          </Text>
        </If>
      </View>

      <View class="flex-row items-center gap-1 shrink-0">
        <ActionButton
          testID="live-preview-toggle-btn"
          label={livePreviewEnabled() ? "画面 开" : "画面 关"}
          size="xs"
          variant={livePreviewEnabled() ? "secondary" : "ghost"}
          class={btnCls()}
          textClass={txtCls()}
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
          class={btnCls()}
          textClass={txtCls()}
          tooltip="立即抓取一帧"
          onPress={() => captureFrame(true)}
        />
      </View>
    </View>
  );
}

function LogsSection(props: {
  compact?: boolean;
  setScrollRef: (r: ScrollRef | undefined) => void;
}) {
  const padClass = () => (props.compact ? "px-2.5" : "px-4");
  const btnClass = () => (props.compact ? "h-[24px] px-1.5" : "h-[24px] px-2");
  const btnTextClass = () => "text-[12px] leading-[16px]";

  return (
    <View class="flex-1 min-h-0 bg-transparent flex-col">
      <View class={`${padClass()} pt-2 pb-1 flex-row items-center justify-between gap-2 shrink-0`}>
        <Text
          class={`font-semibold text-foreground shrink-0 ${
            props.compact ? "text-[12px] leading-[16px]" : "text-[14px] leading-[20px]"
          }`}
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
            class={btnClass()}
            textClass={btnTextClass()}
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
            class={btnClass()}
            textClass={btnTextClass()}
            tooltip="切换日志自动滚底"
            onPress={() => logAutoScroll.update((v) => !v)}
          />
          <ActionButton
            testID="copy-logs-btn"
            label="复制"
            size="xs"
            variant="ghost"
            class={btnClass()}
            textClass={btnTextClass()}
            onPress={() => void copyLogsToClipboard()}
          />
          <ActionButton
            testID="clear-logs-btn"
            label="清空"
            size="xs"
            variant="ghost"
            class={btnClass()}
            textClass={btnTextClass()}
            onPress={() => clearLogs()}
          />
        </View>
      </View>

      <ContextMenu
        popupClass="bg-popover border border-border rounded-[8px] shadow-md p-1 min-w-[140px] origin-top-left transition-all duration-100 ease-out"
        popupStartingClass="opacity-0 scale-95"
        popupEndingClass="opacity-0 scale-95 transition-all duration-100"
        trigger={
          <View class="flex-1 min-h-0 bg-transparent">
            <Scroll
              ref={(r) => {
                props.setScrollRef(r);
              }}
              scrollbar={false}
              class="flex-1"
              contentClass={`${padClass()} py-1.5 gap-1`}
            >
              <Each of={logs()} key={(l) => l.id}>
                {(entry) => (
                  <View
                    class={`group px-1.5 -mx-1.5 py-0.5 rounded-[5px] hover:bg-black/[0.03] dark:hover:bg-white/[0.04] transition-colors duration-100 ease-out ${
                      props.compact ? "gap-0.5" : "flex-row items-start gap-2.5"
                    }`}
                  >
                    <Text
                      class={`font-normal text-[#949CA6] dark:text-[#7D8590] shrink-0 text-[12px] ${
                        props.compact ? "" : "w-[60px]"
                      }`}
                      style={{
                        lineHeight: 16,
                        fontVariant: ["tabular-nums"],
                      }}
                    >
                      {entry().time}
                    </Text>
                    <Text
                      class={`font-normal text-[#4B5563] dark:text-[#B4BAC3] group-hover:text-foreground transition-colors duration-100 text-[12px] ${
                        props.compact ? "" : "flex-1 min-w-0"
                      }`}
                      style={{ lineHeight: 16 }}
                    >
                      {entry().message}
                    </Text>
                  </View>
                )}
              </Each>

              <If when={logs().length === 0}>
                <View class="py-8 items-center justify-center">
                  <Text class="text-[12px] leading-[16px] text-muted-foreground">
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
          <Text class="text-[14px] leading-[20px] text-popover-foreground">
            复制当前日志
          </Text>
        </MenuItem>
        <MenuSeparator class="my-1 h-[1px] bg-border" />
        <MenuItem
          destructive
          class="px-2.5 py-1.5 rounded-[5px] transition-colors duration-100 hover:bg-[#FEE2E2] focus:bg-[#FEE2E2]"
          onSelect={() => clearLogs()}
        >
          <Text class="text-[14px] leading-[20px] text-destructive">清空日志</Text>
        </MenuItem>
      </ContextMenu>
    </View>
  );
}

function RunStatusBar(props: { compact?: boolean; hideActions?: boolean }) {
  const m = () => runMetrics();
  const s = () => status();
  const curTask = () => currentTask();

  const ratio = () => {
    const r = taskProgressRatio();
    if (r !== null) return Math.max(0, Math.min(1, r));
    const cur = m();
    if (cur.targetRuns > 0 && cur.currentRun > 0) {
      return Math.max(0, Math.min(1, cur.currentRun / cur.targetRuns));
    }
    if (!isRunning() && cur.lastOutcome === "已完成" && cur.currentRun > 0) {
      return 1;
    }
    return null;
  };

  const headline = () => {
    if (isRunning()) return s().task_name || curTask()?.name || "任务执行中";
    if (m().taskName) return m().taskName;
    return curTask()?.name ?? "待命";
  };

  const badgeText = () => {
    if (isRunning()) return s().stage || "执行中";
    if (m().lastOutcome) return m().lastOutcome;
    return s().stage || "待命";
  };

  const badgeTone = (): "ok" | "info" | "warn" | "neutral" | "error" => {
    if (!s().connected) return "error";
    if (isRunning()) return "info";
    if (m().lastOutcome === "已完成") return "ok";
    if (m().lastOutcome === "已停止") return "warn";
    return "neutral";
  };

  return (
    <View
      testID="run-status-bar"
      class={`h-[24px] shrink-0 bg-white/40 dark:bg-white/[0.03] border-t border-black/[0.06] dark:border-white/[0.08] flex-row items-center justify-end gap-2 ${
        props.compact ? "px-2.5" : "px-3"
      }`}
    >
      <If when={ratio() !== null}>
        <View class="flex-1 min-w-0 flex-row items-center gap-1.5 mr-1">
          <Progress
            value={(ratio() ?? 0) * 100}
            class="flex-1"
            trackClass="h-[3px] w-full rounded-full bg-[#DCE8F6] dark:bg-white/[0.1]"
            indicatorClass={`h-full rounded-full transition-all duration-300 ease-out ${
              !isRunning() && m().lastOutcome === "已完成"
                ? "bg-[#16A34A]"
                : "bg-primary"
            }`}
          />
          <Text
            class="text-[10px] leading-[12px] font-normal text-muted-foreground shrink-0 w-[28px] text-right"
            style={{ fontVariant: ["tabular-nums"] }}
          >
            {Math.round((ratio() ?? 0) * 100)}%
          </Text>
        </View>
      </If>

      <View class="flex-row items-center gap-1.5 shrink-0">
        <View
          class={`size-1.5 rounded-full shrink-0 ${
            !s().connected
              ? "bg-[#DC2626]"
              : isRunning()
                ? "bg-[#16A34A]"
                : "bg-[#94A3B8]"
          }`}
        />
        <Text
          class="text-[11px] leading-[14px] font-medium text-foreground shrink-0"
          style={{ numberOfLines: 1 }}
        >
          {headline()}
        </Text>
        <StatusBadge
          text={badgeText()}
          tone={badgeTone()}
          class="px-1.5 py-0"
          textClass="text-[10px] leading-[12px]"
        />

        <If when={!props.compact && !props.hideActions}>
          <View class="flex-row items-center gap-1 pl-1 shrink-0">
            <ActionButton
              testID="monitor-stop-task-btn"
              label="停止任务"
              size="xs"
              variant={isRunning() ? "destructive" : "outline"}
              class="h-[18px] px-1.5 rounded-[4px]"
              textClass="text-[10px] leading-[12px]"
              disabled={!isRunning()}
              onPress={() => stopTask()}
            />
            <ActionButton
              testID="monitor-start-task-btn"
              label={isRunning() ? "执行中…" : "▶ 开始执行"}
              size="xs"
              variant="primary"
              class="h-[18px] px-1.5 rounded-[4px]"
              textClass="text-[10px] leading-[12px]"
              disabled={isRunning() || !curTask()}
              onPress={() => {
                const t = curTask();
                if (t) void startTask(t.id);
              }}
            />
          </View>
        </If>
      </View>
    </View>
  );
}

function RunStatusPanel(props: { compact?: boolean; withPreview?: boolean }) {
  const m = () => runMetrics();
  const s = () => status();

  const ratio = () => {
    const r = taskProgressRatio();
    if (r !== null) return Math.max(0, Math.min(1, r));
    const cur = m();
    if (cur.targetRuns > 0 && cur.currentRun > 0) {
      return Math.max(0, Math.min(1, cur.currentRun / cur.targetRuns));
    }
    if (!isRunning() && cur.lastOutcome === "已完成" && cur.currentRun > 0) {
      return 1;
    }
    return null;
  };

  const runValue = () => {
    const cur = m();
    if (cur.targetRuns > 0) return `${cur.currentRun} / ${cur.targetRuns}`;
    if (cur.currentRun > 0) return `第 ${cur.currentRun} 场`;
    if (s().progress) return s().progress;
    return "—";
  };

  const runSub = () => {
    const cur = m();
    const r = ratio();
    if (cur.defeatedCount > 0) return `败北 ${cur.defeatedCount} 场`;
    if (cur.targetRuns > 0 && r !== null) return `完成 ${Math.round(r * 100)}%`;
    if (isRunning()) return "执行中";
    if (cur.lastOutcome) return `上次${cur.lastOutcome}`;
    return "尚未开始";
  };

  const turnValue = () => (s().turn > 0 ? `Turn ${s().turn}` : "—");
  const turnSub = () => s().stage || (isRunning() ? "推进中" : "待命");

  const elapsedValue = () =>
    m().startedAtMs !== null ? formatElapsed(m().elapsedSec) : "—";
  const elapsedSub = () => {
    const cur = m();
    if (cur.currentRun > 0 && cur.elapsedSec > 0 && cur.taskName.includes("刷本")) {
      return `约 ${formatElapsed(Math.round(cur.elapsedSec / cur.currentRun))}/场`;
    }
    if (isRunning()) return "实时计时";
    if (cur.lastOutcome) return "上次耗时";
    return "未计时";
  };

  const gameState = () => s().game?.state ?? {};
  const realAp = () => {
    const c = Number(gameState().ap_current);
    const mx = Number(gameState().ap_max);
    return Number.isFinite(c) && Number.isFinite(mx) && c >= 0 && mx > 0
      ? { cur: c, max: mx }
      : null;
  };
  const fourthLabel = () => (realAp() ? "当前体力 AP" : "今日完成");
  const fourthValue = () => {
    const ap = realAp();
    return ap ? `${ap.cur} / ${ap.max}` : `${todayRuns()} 次`;
  };
  const fourthSub = () =>
    realAp() ? `今日已完成 ${todayRuns()} 次` : lastTaskSummary();

  const metricGrid = () => (
    <View class="flex-1 min-w-0 gap-2 justify-between">
      <View class="flex-1 flex-row items-stretch gap-2">
        <MetricTile
          label="进度 / 连续场次"
          value={runValue()}
          sub={runSub()}
          accent={isRunning() && m().targetRuns > 0}
        />
        <MetricTile label="当前回合" value={turnValue()} sub={turnSub()} />
      </View>
      <View class="flex-1 flex-row items-stretch gap-2">
        <MetricTile label="运行耗时" value={elapsedValue()} sub={elapsedSub()} />
        <MetricTile label={fourthLabel()} value={fourthValue()} sub={fourthSub()} />
      </View>
    </View>
  );

  return (
    <View
      testID="run-status-panel"
      class={
        props.withPreview
          ? "shrink-0 px-4 py-2.5 bg-transparent border-b border-black/[0.06] dark:border-white/[0.08] flex-row items-stretch gap-3"
          : "shrink-0 px-2.5 py-2 bg-white/25 dark:bg-white/[0.02] border-b border-black/[0.06] dark:border-white/[0.08]"
      }
    >
      {metricGrid()}
      <If when={Boolean(props.withPreview)}>
        <View class="w-[228px] shrink-0 gap-1.5 justify-between">
          <PreviewToolbar dense />
          <GamePreview compact />
        </View>
      </If>
    </View>
  );
}

export function MonitorPane(props: {
  compact?: () => boolean;
  isPreviewTask?: () => boolean;
  hideActions?: () => boolean;
}) {
  let scrollRef: ScrollRef | undefined;
  const fullOnlyPreviewHeight = signal<number>(308);
  const compact = () => Boolean(props.compact?.());
  const isPreviewTask = () => Boolean(props.isPreviewTask?.());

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
      {/* 方案 1 默认运行监控：上排「左 2×2 指标 ｜ 右小预览」+ 中排全宽日志 + 底部紧凑状态栏（靠右） */}
      <If when={!isPreviewTask() && !compact()}>
        <View class="flex-1 min-h-0 flex-col">
          <RunStatusPanel withPreview />
          <LogsSection
            setScrollRef={(r) => {
              scrollRef = r;
            }}
          />
          <RunStatusBar hideActions={Boolean(props.hideActions?.())} />
        </View>
      </If>

      {/* 实时预览独立页：统一顶栏 + 完整不裁剪 16:9 画面舞台（下附等宽轻控制条）+ 全宽日志 */}
      <If when={isPreviewTask()}>
        <PreviewTaskBar />
        <ResizablePanelGroup
          axis="vertical"
          handleClass="h-[5px] bg-transparent group-hover:bg-primary/25 transition-colors"
          onResize={(e) => {
            if (e.sizes.length >= 1) {
              fullOnlyPreviewHeight.set(Math.round(e.sizes[0]));
            }
          }}
        >
          <ResizablePanel
            size={fullOnlyPreviewHeight()}
            minSize={180}
            maxSize={420}
            class="bg-transparent flex-col"
          >
            <Scroll scrollbar={false} class="flex-1" contentClass="px-4 py-2.5 items-center justify-center">
              <View class="w-full max-w-[448px] gap-2">
                <GamePreview />
                <PreviewToolbar />
              </View>
            </Scroll>
          </ResizablePanel>

          <ResizablePanel minSize={132} class="bg-transparent flex-col border-t border-border/75">
            <LogsSection
              setScrollRef={(r) => {
                scrollRef = r;
              }}
            />
          </ResizablePanel>
        </ResizablePanelGroup>
      </If>

      {/* 宽屏三栏右栏（compact）：纵向紧凑 2×2 指标 + 预览 + 日志 + 底部紧凑状态栏（靠右） */}
      <If when={!isPreviewTask() && compact()}>
        <View class="flex-1 min-h-0 flex-col">
          <RunStatusPanel compact />
          <ResizablePanelGroup
            axis="vertical"
            class="flex-1 min-h-0"
            handleClass="h-[5px] bg-transparent group-hover:bg-primary/25 transition-colors"
            onResize={(e) => {
              if (e.sizes.length >= 1) {
                updatePanelSizes(undefined, undefined, e.sizes[0]);
              }
            }}
          >
            <ResizablePanel
              size={previewHeight()}
              minSize={132}
              maxSize={300}
              class="bg-transparent flex-col"
            >
              <View class="px-2.5 pt-2.5 pb-1.5">
                <PreviewToolbar dense />
              </View>
              <Scroll scrollbar={false} class="flex-1" contentClass="px-2.5 pb-1.5 items-center">
                <View class="w-full">
                  <GamePreview compact />
                </View>
              </Scroll>
            </ResizablePanel>

            <ResizablePanel minSize={132} class="bg-transparent flex-col border-t border-border/60">
              <LogsSection
                compact
                setScrollRef={(r) => {
                  scrollRef = r;
                }}
              />
            </ResizablePanel>
          </ResizablePanelGroup>
          <RunStatusBar compact />
        </View>
      </If>
    </View>
  );
}
