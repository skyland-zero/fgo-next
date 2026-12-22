import { createMotion, effect, mount, signal, Text, View, windowSize, type JSX } from "nsh";
import { Button, Progress, ResizablePanel, ResizablePanelGroup } from "nsh/base";
import { isAvailable as desktopAvailable, Window } from "nsh/desktop";
import { FormationPage } from "./src/components/FormationPage";
import { HomeOverview } from "./src/components/HomeOverview";
import { MonitorPane } from "./src/components/MonitorPane";
import { PerfPage } from "./src/components/PerfPage";
import { ServantGalleryPage } from "./src/components/ServantGalleryPage";
import { SettingsPage } from "./src/components/SettingsPage";
import { TaskSidebar } from "./src/components/TaskSidebar";
import { TaskHeader, TaskWorkbench } from "./src/components/TaskWorkbench";
import { TitleBarBar } from "./src/components/TitleBarBar";
import { ToastHost } from "./src/components/ToastHost";
import { initAppUpdater } from "./src/updater";
import {
  activePage,
  applyLivePreviewVisibility,
  applyLogWant,
  applyPerfWant,
  backendMode,
  compactTab,
  formatElapsed,
  gameShortTag,
  hydrateNotify,
  hydratePersistedState,
  initBackendConnection,
  isRunning,
  logSubscriptionEnabled,
  logs,
  monitorWidth,
  runMetrics,
  selectedTaskId,
  selectTask,
  sidebarCollapsed,
  sidebarWidth,
  status,
  stopTask,
  taskProgressRatio,
  updatePanelSizes,
  windowVisible,
  wsConnectionState,
} from "./src/store";

const WIDE_SPLIT_WIDTH = 960;
const runBarExpanded = signal(false);

function TaskStatusBar() {
  const latestLog = () => {
    const list = logs();
    return list.length > 0 ? list[list.length - 1] : null;
  };
  const recentLogs = () => logs().slice(-4);
  const m = () => runMetrics();
  const s = () => status();
  const ratio = () => {
    const r = taskProgressRatio();
    if (r !== null) return Math.max(0, Math.min(1, r));
    const cur = m();
    if (cur.targetRuns > 0 && cur.currentRun > 0) {
      return Math.max(0, Math.min(1, cur.currentRun / cur.targetRuns));
    }
    return null;
  };
  const progressBadge = () => {
    if (m().targetRuns > 0) return `第 ${m().currentRun}/${m().targetRuns} 场`;
    if (m().currentRun > 0) return `第 ${m().currentRun} 场`;
    if (s().progress) return s().progress;
    return "";
  };
  const openMonitor = () => {
    const runningId = s().task_id;
    if (runningId) selectTask(runningId);
    else activePage.set("task");
    compactTab.set("monitor");
  };

  return (
    <View
      testID="task-status-bar"
      class="border-t border-black/[0.06] dark:border-white/[0.08] bg-white/75 dark:bg-white/[0.045] shrink-0 overflow-hidden"
    >
      <If when={ratio() !== null}>
        <Progress
          value={(ratio() ?? 0) * 100}
          class="w-full"
          trackClass="h-[2px] w-full bg-black/[0.05] dark:bg-white/[0.08]"
          indicatorClass="h-full bg-primary transition-all duration-300 ease-out"
        />
      </If>

      <View class="min-h-[34px] px-3.5 py-1 flex-row items-center justify-between gap-2">
        <Button
          testID="task-status-bar-toggle"
          accessibilityLabel={runBarExpanded() ? "收起运行进度" : "展开运行进度"}
          tooltip={runBarExpanded() ? "收起进度详情与近期日志" : "展开进度详情与近期日志"}
          onPress={() => runBarExpanded.update((v) => !v)}
          class="flex-1 min-w-0 flex-row items-center gap-1.5 hover:opacity-85 transition-opacity"
        >
          <View class="size-1.5 rounded-full bg-[#16A34A] shrink-0" />
          <Text
            class="text-[12px] leading-[16px] font-semibold text-foreground shrink-0"
            style={{ numberOfLines: 1 }}
          >
            {s().task_name || "任务执行中"}
          </Text>
          <If when={Boolean(progressBadge())}>
            <Text
              class="text-[12px] leading-[16px] font-semibold text-primary shrink-0"
              style={{ fontVariant: ["tabular-nums"] }}
            >
              {progressBadge()}
            </Text>
          </If>
          <If when={s().turn > 0}>
            <Text
              class="text-[12px] leading-[16px] font-normal text-muted-foreground shrink-0"
              style={{ fontVariant: ["tabular-nums"] }}
            >
              T{s().turn}
            </Text>
          </If>
          <If when={m().startedAtMs !== null}>
            <Text
              class="text-[12px] leading-[16px] font-normal text-muted-foreground shrink-0"
              style={{ fontVariant: ["tabular-nums"] }}
            >
              {formatElapsed(m().elapsedSec)}
            </Text>
          </If>
          <If when={!runBarExpanded() && Boolean(latestLog()?.message)}>
            <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">·</Text>
            <Text
              class="text-[12px] leading-[16px] font-normal text-muted-foreground flex-1 min-w-0"
              style={{ numberOfLines: 1 }}
            >
              {latestLog()?.message ?? ""}
            </Text>
          </If>
          <Text class="text-[11px] leading-[14px] text-muted-foreground shrink-0 pl-0.5">
            {runBarExpanded() ? "▾" : "▴"}
          </Text>
        </Button>

        <View class="flex-row items-center gap-2 shrink-0">
          <Button
            testID="runbar-stop-btn"
            accessibilityLabel="停止当前任务"
            onPress={() => stopTask()}
            class="h-[22px] px-2 rounded-[5px] border border-[#DC2626]/30 bg-[#FEF2F2] hover:bg-[#FEE2E2] dark:bg-[#DC2626]/15 dark:hover:bg-[#DC2626]/25 items-center justify-center transition-colors"
          >
            <Text class="text-[11px] leading-[14px] font-medium text-[#DC2626]">停止</Text>
          </Button>
          <Button
            testID="runbar-monitor-btn"
            accessibilityLabel="打开运行监控"
            onPress={openMonitor}
            class="h-[22px] px-1 items-center justify-center hover:opacity-80 transition-opacity"
          >
            <Text class="text-[12px] leading-[16px] font-medium text-primary">运行监控 ›</Text>
          </Button>
        </View>
      </View>

      <If when={runBarExpanded()}>
        <View
          testID="task-status-bar-details"
          class="border-t border-black/[0.05] dark:border-white/[0.07] px-3.5 py-2 gap-1.5 bg-white/45 dark:bg-white/[0.02]"
        >
          <View class="flex-row items-center justify-between gap-2">
            <Text class="text-[12px] leading-[16px] text-foreground">
              当前阶段：{s().stage || "执行中"}
            </Text>
            <Text
              class="text-[12px] leading-[16px] text-muted-foreground"
              style={{ fontVariant: ["tabular-nums"] }}
            >
              {ratio() !== null ? `${Math.round((ratio() ?? 0) * 100)}% · ` : ""}
              {logs().length} 条日志
            </Text>
          </View>
          <View class="gap-0.5">
            <Each of={recentLogs()} key={(l) => l.id}>
              {(entry) => (
                <View class="flex-row items-center gap-2">
                  <Text
                    class="text-[11px] leading-[15px] text-[#949CA6] dark:text-[#7D8590] shrink-0 w-[56px]"
                    style={{ fontVariant: ["tabular-nums"] }}
                  >
                    {entry().time}
                  </Text>
                  <Text
                    class={`text-[11px] leading-[15px] flex-1 min-w-0 ${
                      entry().level === "error"
                        ? "text-[#DC2626]"
                        : entry().level === "warn"
                          ? "text-[#B45309]"
                          : "text-muted-foreground"
                    }`}
                    style={{ numberOfLines: 1 }}
                  >
                    {entry().message}
                  </Text>
                </View>
              )}
            </Each>
          </View>
        </View>
      </If>
    </View>
  );
}

function TabScene(props: { from: "left" | "right"; children?: JSX.Element }) {
  const motion = createMotion({
    enter: props.from === "right" ? "fadeInRight" : "fadeInLeft",
    duration: 180,
  });
  return (
    <View style={motion.style} class="flex-1 min-h-0 flex-col">
      {props.children}
    </View>
  );
}

function WorkbenchShell() {
  const width = () => windowSize().width || 740;
  const compactSidebar = () => width() < 660;
  const narrowBar = () => width() < 580;
  const wideSplit = () => width() >= WIDE_SPLIT_WIDTH;
  const showSidebar = () => !compactSidebar() && !sidebarCollapsed();
  const isPreviewTask = () => selectedTaskId() === "preview";
  const showGlobalRunBar = () => {
    if (!isRunning()) return false;
    if (activePage() === "task") {
      if (isPreviewTask()) return false;
      if (wideSplit() || compactTab() === "monitor") return false;
    }
    return true;
  };

  return (
    <View
      class={`flex-1 flex-col ${desktopAvailable ? "bg-transparent" : "bg-background"}`}
    >
      <TitleBarBar compactSidebar={compactSidebar} narrowBar={narrowBar} />

      {/* 左栏直落 Mica Alt 基底，右侧遵循 Win11 LayerFillColorDefault（50% 透白 + 1px 6% 深描边，贴右底边） */}
      <View class={`flex-1 flex-row ${showSidebar() ? "pl-1.5 gap-1.5" : ""}`}>
        <If when={showSidebar()}>
          <View style={{ width: sidebarWidth() }} class="h-full">
            <TaskSidebar />
          </View>
        </If>

        <View
          class={`flex-1 h-full bg-white/50 dark:bg-white/[0.035] border-t border-black/[0.06] dark:border-white/[0.08] overflow-hidden flex-col ${
            showSidebar() ? "rounded-tl-[10px] border-l" : ""
          }`}
        >
          <If
            when={activePage() === "home"}
            else={
              <If
                when={activePage() === "formation"}
                else={
                  <If
                    when={activePage() === "gallery"}
                    else={
                  <If
                    when={activePage() === "perf"}
                    else={
                      <If
                        when={activePage() === "settings"}
                        else={
                      <If
                        when={isPreviewTask()}
                        else={
                          <If
                            when={wideSplit()}
                            else={
                          /* 默认两栏模式（< 960px）：单行一体化顶栏（标题 + Tab + 启停操作）+ 下方视图 */
                          <View class="flex-1 flex-col">
                            <TaskHeader
                              showTabs={() => true}
                              activeTab={compactTab}
                              onSelectTab={(t) => compactTab.set(t)}
                            />

                            <View class="flex-1 min-h-0 overflow-hidden">
                              <If
                                when={compactTab() === "config"}
                                else={
                                  <TabScene from="right">
                                    <MonitorPane hideActions={() => true} />
                                  </TabScene>
                                }
                              >
                                <TabScene from="left">
                                  <TaskWorkbench hideHeader={() => true} />
                                </TabScene>
                              </If>
                            </View>
                          </View>
                        }
                      >
                        {/* 宽屏三栏模式（≥ 960px）：左任务配置 + 右可调监控栏 */}
                        <ResizablePanelGroup
                          axis="horizontal"
                          handleClass="w-[5px] bg-transparent group-hover:bg-primary/25 transition-colors"
                          onResize={(e) => {
                            if (e.sizes.length >= 2) {
                              updatePanelSizes(undefined, e.sizes[1], undefined);
                            }
                          }}
                        >
                          <ResizablePanel minSize={400}>
                            <TaskWorkbench />
                          </ResizablePanel>

                          <ResizablePanel
                            size={monitorWidth()}
                            minSize={240}
                            maxSize={420}
                            class="border-l border-border/70"
                          >
                            <MonitorPane compact={() => true} />
                          </ResizablePanel>
                        </ResizablePanelGroup>
                      </If>
                    }
                  >
                    <MonitorPane isPreviewTask={() => true} />
                  </If>
                    }
                  >
                    <SettingsPage />
                  </If>
                    }
                  >
                    <PerfPage />
                  </If>
                    }
                  >
                    <ServantGalleryPage />
                  </If>
                }
              >
                <FormationPage />
              </If>
            }
          >
            <HomeOverview />
          </If>

          <If when={showGlobalRunBar()}>
            <TaskStatusBar />
          </If>
        </View>
      </View>

      <ToastHost />
    </View>
  );
}

function App() {
  void hydratePersistedState().then(() => initBackendConnection());
  void hydrateNotify();
  initAppUpdater();

  // 订阅门控：实时画面仅在监控视图可见时订阅，切走即退订停帧、切回自动恢复开启；
  // 日志在任一任务页持续订阅以驱动底部状态条。
  effect(() => {
    const width = windowSize().width || 740;
    const wide = width >= WIDE_SPLIT_WIDTH;
    const onTask = activePage() === "task";
    const isPreview = selectedTaskId() === "preview";
    const monitorRendered =
      onTask && (isPreview || wide || compactTab() === "monitor");
    const realReady =
      backendMode() === "real" &&
      wsConnectionState() === "connected" &&
      windowVisible();
    applyLivePreviewVisibility(monitorRendered && windowVisible(), realReady);
    applyLogWant(logSubscriptionEnabled() && realReady && (onTask || isRunning()));
    applyPerfWant(activePage() === "perf" && windowVisible());
    if (!isRunning()) runBarExpanded.set(false);
  });

  const windowProgress = () => {
    const r = taskProgressRatio();
    if (!isRunning()) return null;
    if (r === null) return { state: "indeterminate" as const };
    return { value: r, state: "normal" as const };
  };

  if (desktopAvailable) {
    return (
      <Window
        id="automation-workbench-v1"
        title={`NEO · ${gameShortTag()}`}
        titleBar={{ style: "hidden", height: 36 }}
        backdrop="sidebar"
        defaultSize={{ width: 740, height: 615 }}
        defaultPosition="center"
        minSize={{ width: 520, height: 460 }}
        restoreBounds={true}
        progress={windowProgress()}
      >
        <WorkbenchShell />
      </Window>
    );
  }

  return (
    <View class="flex-1 pt-[env(safe-area-inset-top)] pr-[env(safe-area-inset-right)] pb-[env(safe-area-inset-bottom)] pl-[env(safe-area-inset-left)] bg-background">
      <WorkbenchShell />
    </View>
  );
}

mount(App);
