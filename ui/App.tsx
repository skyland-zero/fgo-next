import { createMotion, Easing, effect, mount, Text, View, windowSize } from "nsh";
import { ResizablePanel, ResizablePanelGroup, Tab, Tabs } from "nsh/base";
import { isAvailable as desktopAvailable, Window } from "nsh/desktop";
import { FormationPage } from "./src/components/FormationPage";
import { HomeOverview } from "./src/components/HomeOverview";
import { MonitorPane } from "./src/components/MonitorPane";
import { SettingsDialog } from "./src/components/SettingsDialog";
import { TaskSidebar } from "./src/components/TaskSidebar";
import { TaskWorkbench } from "./src/components/TaskWorkbench";
import { TitleBarBar } from "./src/components/TitleBarBar";
import {
  activePage,
  applyLivePreviewWant,
  applyLogWant,
  backendMode,
  compactTab,
  hydrateNotify,
  hydratePersistedState,
  initBackendConnection,
  isRunning,
  livePreviewEnabled,
  logSubscriptionEnabled,
  monitorWidth,
  sidebarCollapsed,
  sidebarWidth,
  taskProgressRatio,
  updatePanelSizes,
  windowVisible,
  wsConnectionState,
} from "./src/store";

function WorkbenchShell() {
  const width = () => windowSize().width || 740;
  const compactSidebar = () => width() < 660;
  const stackedMode = () => width() < 580;
  const showSidebar = () => !compactSidebar() && !sidebarCollapsed();

  const tabMotion = createMotion();
  let prevTab = compactTab();
  effect(() => {
    const cur = compactTab();
    if (cur !== prevTab) {
      const toRight = cur === "monitor";
      prevTab = cur;
      void tabMotion.play({
        keyframes: { opacity: [0.4, 1], translateX: [toRight ? 10 : -10, 0] },
        duration: 160,
        easing: Easing.out(Easing.cubic),
      });
    }
  });

  return (
    <View
      class={`flex-1 flex-col ${desktopAvailable ? "bg-[#F4F6F9]/55 dark:bg-background/85" : "bg-background"}`}
    >
      <TitleBarBar compactSidebar={compactSidebar} narrowBar={stackedMode} />

      <If when={stackedMode()}>
        <View class="flex-1 px-1.5 pb-1.5 flex-col">
          <View class="flex-1 bg-card/88 dark:bg-card rounded-[10px] border border-border overflow-hidden flex-col">
            <If
              when={activePage() === "home"}
              else={
                <If when={activePage() === "formation"} else={
                  <View class="flex-1 flex-col">
                    {/* 窄窗任务页：单张纯白画布内 Tab 切换任务配置与实时监控 */}
                    <View class="px-4 pt-2.5">
                      <Tabs
                        orientation="horizontal"
                        class="flex-row gap-5"
                        indicatorClass="bottom-0 h-[2px] bg-primary rounded-full"
                        accessibilityLabel="工作区视图切换"
                      >
                        <Tab
                          selected={compactTab() === "config"}
                          onPress={() => compactTab.set("config")}
                          class="pb-2 px-0.5 transition-opacity duration-150"
                        >
                          <Text
                            class={`text-[13px] transition-colors duration-150 ${
                              compactTab() === "config"
                                ? "font-semibold text-foreground"
                                : "font-medium text-muted-foreground"
                            }`}
                          >
                            任务配置
                          </Text>
                        </Tab>
                        <Tab
                          selected={compactTab() === "monitor"}
                          onPress={() => compactTab.set("monitor")}
                          class="pb-2 px-0.5 transition-opacity duration-150"
                        >
                          <Text
                            class={`text-[13px] transition-colors duration-150 ${
                              compactTab() === "monitor"
                                ? "font-semibold text-foreground"
                                : "font-medium text-muted-foreground"
                            }`}
                          >
                            画面与日志
                          </Text>
                        </Tab>
                      </Tabs>
                    </View>

                    <View style={tabMotion.style} class="flex-1">
                      <If when={compactTab() === "config"} else={<MonitorPane />}>
                        <TaskWorkbench />
                      </If>
                    </View>
                  </View>
                }>
                  <FormationPage />
                </If>
              }
            >
              <HomeOverview />
            </If>
          </View>
        </View>
      </If>

      <If when={!stackedMode()}>
        {/* 1+1 结构：左栏直落浅亮 Mica 基底，右侧为唯一微透纯白圆角工作画布；首页独占全画布，任务页拆分配置与监控 */}
        <View class="flex-1 px-1.5 pb-1.5 flex-row gap-1">
          <If when={showSidebar()}>
            <View style={{ width: sidebarWidth() }} class="h-full">
              <TaskSidebar />
            </View>
          </If>

          <View class="flex-1 h-full bg-card/88 dark:bg-card rounded-[10px] border border-border overflow-hidden">
            <If
              when={activePage() === "home"}
              else={
                <If when={activePage() === "formation"} else={
                  <ResizablePanelGroup
                    axis="horizontal"
                    handleClass="w-[4px] bg-transparent group-hover:bg-primary/25 transition-colors"
                    onResize={(e) => {
                      if (e.sizes.length >= 2) {
                        updatePanelSizes(undefined, e.sizes[1], undefined);
                      }
                    }}
                  >
                    <ResizablePanel minSize={270}>
                      <TaskWorkbench />
                    </ResizablePanel>

                    <ResizablePanel
                      size={monitorWidth()}
                      minSize={164}
                      maxSize={340}
                    >
                      <MonitorPane />
                    </ResizablePanel>
                  </ResizablePanelGroup>
                }>
                  <FormationPage />
                </If>
              }
            >
              <HomeOverview />
            </If>
          </View>
        </View>
      </If>

      <SettingsDialog />
    </View>
  );
}

function App() {
  void hydratePersistedState().then(() => initBackendConnection());
  void hydrateNotify();

  // 实时画面订阅门控：手动开启 && 窗口可见 && 处于任务页且监控面板已渲染 && WS 已连接。
  effect(() => {
    const width = windowSize().width || 740;
    const stacked = width < 580;
    const monitorRendered =
      activePage() === "task" && (!stacked || compactTab() === "monitor");
    const want =
      livePreviewEnabled() &&
      backendMode() === "real" &&
      wsConnectionState() === "connected" &&
      windowVisible() &&
      monitorRendered;
    applyLivePreviewWant(want);
    const logWant =
      logSubscriptionEnabled() &&
      backendMode() === "real" &&
      wsConnectionState() === "connected" &&
      windowVisible() &&
      monitorRendered;
    applyLogWant(logWant);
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
        backdrop="window"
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
