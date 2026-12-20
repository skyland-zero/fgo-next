import { createMotion, effect, mount, Text, View, windowSize, type JSX } from "nsh";
import { Button, ResizablePanel, ResizablePanelGroup, Tab, Tabs } from "nsh/base";
import { isAvailable as desktopAvailable, Window } from "nsh/desktop";
import { FormationPage } from "./src/components/FormationPage";
import { HomeOverview } from "./src/components/HomeOverview";
import { MonitorPane } from "./src/components/MonitorPane";
import { SettingsPage } from "./src/components/SettingsPage";
import { TaskSidebar } from "./src/components/TaskSidebar";
import { TaskWorkbench } from "./src/components/TaskWorkbench";
import { TitleBarBar } from "./src/components/TitleBarBar";
import { ToastHost } from "./src/components/ToastHost";
import { initAppUpdater } from "./src/updater";
import {
  activePage,
  applyLivePreviewWant,
  applyLogWant,
  backendMode,
  compactTab,
  formatElapsed,
  hydrateNotify,
  hydratePersistedState,
  initBackendConnection,
  isRunning,
  livePreviewEnabled,
  logSubscriptionEnabled,
  logs,
  monitorWidth,
  runMetrics,
  selectedTaskId,
  sidebarCollapsed,
  sidebarWidth,
  status,
  taskProgressRatio,
  updatePanelSizes,
  windowVisible,
  wsConnectionState,
} from "./src/store";

const WIDE_SPLIT_WIDTH = 960;

function TaskStatusBar() {
  const latestLog = () => {
    const list = logs();
    return list.length > 0 ? list[list.length - 1] : null;
  };
  const m = () => runMetrics();
  const s = () => status();
  const progressBadge = () => {
    if (m().targetRuns > 0) return `第 ${m().currentRun}/${m().targetRuns} 场`;
    if (m().currentRun > 0) return `第 ${m().currentRun} 场`;
    if (s().progress) return s().progress;
    return "";
  };
  const stageText = () => {
    if (isRunning()) return s().stage || "运行中";
    if (m().lastOutcome) return m().lastOutcome;
    return s().stage || "待命";
  };

  return (
    <Button
      testID="task-status-bar"
      accessibilityLabel="打开运行监控"
      tooltip="点击切换到「运行监控」视图"
      onPress={() => compactTab.set("monitor")}
      class="min-h-[34px] px-3.5 py-1 border-t border-black/[0.06] dark:border-white/[0.08] bg-white/40 dark:bg-white/[0.025] hover:bg-white/65 dark:hover:bg-white/[0.06] transition-colors duration-150 flex-row items-center justify-between gap-2 shrink-0"
    >
      <View class="flex-1 min-w-0 flex-row items-center gap-1.5">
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
          class="text-[12px] leading-[16px] font-semibold text-foreground shrink-0"
          style={{ fontVariant: ["tabular-nums"] }}
        >
          {stageText()}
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
        <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">·</Text>
        <Text
          class="text-[12px] leading-[16px] font-normal text-muted-foreground flex-1 min-w-0"
          style={{ numberOfLines: 1 }}
        >
          {latestLog()?.message ?? "暂无日志"}
        </Text>
      </View>

      <View class="flex-row items-center gap-1.5 shrink-0">
        <Text
          class="text-[12px] leading-[16px] font-normal text-[#949CA6] dark:text-[#7D8590]"
          style={{ fontVariant: ["tabular-nums"] }}
        >
          {logs().length}条
        </Text>
        <Text class="text-[12px] leading-[16px] font-normal text-primary">运行监控 ›</Text>
      </View>
    </Button>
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
                    when={activePage() === "settings"}
                    else={
                      <If
                        when={isPreviewTask()}
                        else={
                          <If
                            when={wideSplit()}
                            else={
                          /* 默认两栏模式（< 960px）：单画布内 Tab 切换「任务配置 / 画面与日志」+ 底部状态条 */
                          <View class="flex-1 flex-col">
                            <View class="px-4 pt-2 border-b border-black/[0.06] dark:border-white/[0.08] flex-row items-center justify-between gap-2 shrink-0">
                              <Tabs
                                orientation="horizontal"
                                class="flex-row gap-5"
                                indicatorClass="bottom-0 h-[2px] bg-primary rounded-full"
                                accessibilityLabel="工作区视图切换"
                              >
                                <Tab
                                  testID="tab-task-config"
                                  selected={compactTab() === "config"}
                                  onPress={() => compactTab.set("config")}
                                  class="pb-2 px-0.5"
                                >
                                  <Text
                                    class={`text-[14px] leading-[20px] transition-colors duration-150 ${
                                      compactTab() === "config"
                                        ? "font-semibold text-foreground"
                                        : "font-normal text-muted-foreground"
                                    }`}
                                  >
                                    任务配置
                                  </Text>
                                </Tab>
                                <Tab
                                  testID="tab-task-monitor"
                                  selected={compactTab() === "monitor"}
                                  onPress={() => compactTab.set("monitor")}
                                  class="pb-2 px-0.5 flex-row items-center gap-1.5"
                                >
                                  <Text
                                    class={`text-[14px] leading-[20px] transition-colors duration-150 ${
                                      compactTab() === "monitor"
                                        ? "font-semibold text-foreground"
                                        : "font-normal text-muted-foreground"
                                    }`}
                                  >
                                    运行监控
                                  </Text>
                                  <If when={isRunning()}>
                                    <View class="size-1.5 rounded-full bg-[#16A34A]" />
                                  </If>
                                </Tab>
                              </Tabs>

                              <If when={!compactSidebar()}>
                                <Text
                                  class="pb-1.5 text-[12px] leading-[16px] font-normal text-muted-foreground"
                                  style={{ fontVariant: ["tabular-nums"] }}
                                >
                                  拉宽窗口可同屏并排
                                </Text>
                              </If>
                            </View>

                            <View class="flex-1 min-h-0 overflow-hidden">
                              <If
                                when={compactTab() === "config"}
                                else={
                                  <TabScene from="right">
                                    <MonitorPane />
                                  </TabScene>
                                }
                              >
                                <TabScene from="left">
                                  <TaskWorkbench />
                                  <TaskStatusBar />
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
                <FormationPage />
              </If>
            }
          >
            <HomeOverview />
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

  // 订阅门控：实时画面仅在监控视图可见时订阅；日志在任一任务页持续订阅以驱动底部状态条。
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
    applyLivePreviewWant(livePreviewEnabled() && realReady && monitorRendered);
    applyLogWant(logSubscriptionEnabled() && realReady && onTask);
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
        title="automation"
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
