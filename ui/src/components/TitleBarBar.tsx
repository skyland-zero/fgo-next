import { LayoutAnimation, Text, View, type JSX } from "nsh";
import { Button, Popover, TitleBar } from "nsh/base";
import { isAvailable as desktopAvailable } from "nsh/desktop";
import {
  activePage,
  backendMode,
  captureFrame,
  connectDevice,
  currentDevice,
  devicePopoverOpen,
  devices,
  isRunning,
  refreshDevices,
  reloadTemplates,
  selectFormation,
  selectHome,
  selectedTaskId,
  selectTask,
  settingsOpen,
  sidebarCollapsed,
  startTask,
  status,
  tasks,
} from "../store";
import { ActionButton, SelectBox, StatusBadge } from "./ui";

function deviceStateLabel(state?: string): { text: string; tone: "ok" | "warn" | "error" | "neutral" } {
  if (state === "device") return { text: "就绪", tone: "ok" };
  if (state === "unauthorized") return { text: "未授权", tone: "warn" };
  if (state === "offline") return { text: "离线", tone: "error" };
  return { text: state || "未知", tone: "neutral" };
}

export function TitleBarBar(props: {
  compactSidebar: () => boolean;
  narrowBar?: () => boolean;
}) {
  const BarContainer = (p: { children?: JSX.Element }) => {
    if (desktopAvailable) {
      return (
        <TitleBar class="h-[36px] bg-transparent items-center">
          <View class="flex-1 flex-row items-center justify-between gap-1.5 pl-2.5 pr-1.5">
            {p.children}
          </View>
        </TitleBar>
      );
    }
    return (
      <View class="h-[36px] px-2.5 bg-transparent flex-row items-center justify-between gap-1.5">
        {p.children}
      </View>
    );
  };

  const taskSelectItems = () => [
    { value: "__home__", title: "首页 · 账号概览", group: "概览" },
    { value: "__formation__", title: "编队", group: "概览" },
    ...tasks().map((t) => ({
      value: t.id,
      title: `${t.name} (${t.implemented ? "已就绪" : "骨架"})`,
      group: t.group ?? "其他",
    })),
  ];

  return (
    <BarContainer>
      {/* 左簇：侧栏开关 + 品牌名 + Mock 轻标签 + 窄窗下拉 + 轻盈设备胶囊 */}
      <View class="flex-row items-center gap-1.5">
        <If when={!props.compactSidebar()}>
          <Button
            testID="toggle-sidebar-btn"
            accessibilityLabel="切换任务侧边栏"
            tooltip="展开 / 收起左侧任务栏"
            onPress={() => {
              LayoutAnimation.configureNext({
                duration: 180,
                create: { type: "easeOut", property: "opacity", duration: 150 },
                update: { type: "spring", springDamping: 0.88 },
                delete: { type: "easeOut", property: "opacity", duration: 120 },
              });
              sidebarCollapsed.update((v) => !v);
            }}
            class="h-[26px] w-[26px] rounded-[6px] bg-transparent hover:bg-black/[0.05] transition-all duration-150 ease-out active:scale-95 flex-row items-center justify-center"
          >
            <Text class="text-[13px] font-medium text-foreground">
              {sidebarCollapsed() ? "»" : "«"}
            </Text>
          </Button>
        </If>

        <View class="flex-row items-center gap-1.5 pr-0.5">
          <Text class="text-[13.5px] font-medium text-foreground">
            automation
          </Text>
          <StatusBadge text={backendMode() === "real" ? "实时" : "Mock"} tone={backendMode() === "real" ? "ok" : "neutral"} />
        </View>

        <If when={props.compactSidebar() || sidebarCollapsed()}>
          <SelectBox
            testID="titlebar-task-select"
            accessibilityLabel="切换当前页面或任务"
            items={taskSelectItems()}
            value={
              activePage() === "home"
                ? "__home__"
                : activePage() === "formation"
                  ? "__formation__"
                  : selectedTaskId()
            }
            onChange={(id) =>
              id === "__home__"
                ? selectHome()
                : id === "__formation__"
                  ? selectFormation()
                  : selectTask(id)
            }
            triggerClass="w-[136px] h-[24px]"
          />
        </If>

        <Popover
          open={devicePopoverOpen()}
          onOpenChange={(e) => devicePopoverOpen.set(e.open)}
          placement="bottom"
          align="start"
          offset={6}
          popupClass="w-[340px] bg-popover border border-border rounded-[8px] shadow-lg p-3 gap-2.5 origin-top transition-all duration-150 ease-out"
          popupStartingClass="opacity-0 scale-95 -translate-y-1"
          popupEndingClass="opacity-0 scale-95 -translate-y-1 transition-all duration-100"
          trigger={
            <View
              testID="device-popover-trigger"
              role="button"
              accessibilityLabel="选择连接设备"
              class="h-[26px] px-2 rounded-full bg-white/75 hover:bg-white dark:bg-white/10 dark:hover:bg-white/15 transition-all duration-150 ease-out active:scale-[0.98] flex-row items-center gap-1.5"
            >
              <View
                class={`size-2 rounded-full ${
                  status().connected ? "bg-[#16A34A]" : "bg-[#DC2626]"
                }`}
              />
              <Text
                class="text-[12px] font-normal text-foreground"
                style={{ fontVariant: ["tabular-nums"], numberOfLines: 1 }}
              >
                {currentDevice()?.serial ?? "未连接设备"}
              </Text>
              <If when={currentDevice()?.kind === "mumu"}>
                <Text class="text-[12px] font-normal text-primary">
                  高速
                </Text>
              </If>
              <Text class="text-[12px] text-muted-foreground">▾</Text>
            </View>
          }
        >
          <View class="flex-row items-center justify-between pb-1.5 border-b border-border">
            <Text class="text-[12.5px] font-medium text-foreground">
              可用设备（Mock 列表）
            </Text>
            <View class="flex-row items-center gap-1.5">
              <ActionButton
                label="刷新"
                size="xs"
                variant="ghost"
                onPress={() => refreshDevices()}
              />
              <ActionButton
                label="自动连接"
                size="xs"
                variant="secondary"
                onPress={() => connectDevice("")}
              />
            </View>
          </View>

          <View class="gap-1.5">
            <Each of={devices()} key={(d) => d.serial}>
              {(d) => {
                const st = () => deviceStateLabel(d().state);
                return (
                  <Button
                    accessibilityLabel={`连接设备 ${d().serial}`}
                    onPress={() => connectDevice(d().serial)}
                    class={`w-full px-2.5 py-2 rounded-[7px] flex-row items-center justify-between gap-2 transition-all duration-150 ease-out active:scale-[0.99] ${
                      d().current
                        ? "bg-accent"
                        : "bg-transparent hover:bg-black/[0.04]"
                    }`}
                  >
                    <View class="flex-1 gap-0.5">
                      <View class="flex-row items-center gap-1.5">
                        <Text class="text-[12.5px] font-normal text-foreground">
                          {d().name || d().serial}
                        </Text>
                        <If when={d().kind === "mumu"}>
                          <StatusBadge text="MuMu 高速" tone="info" />
                        </If>
                        <If when={d().kind === "adb"}>
                          <StatusBadge text="ADB" tone="neutral" />
                        </If>
                      </View>
                      <Text
                        class="text-[12px] text-muted-foreground"
                        style={{ fontVariant: ["tabular-nums"] }}
                      >
                        {d().serial}
                        {d().current ? " · 当前使用" : ""}
                      </Text>
                    </View>
                    <StatusBadge text={st().text} tone={st().tone} />
                  </Button>
                );
              }}
            </Each>
          </View>
        </Popover>
      </View>

      {/* 右簇：轻盈工具操作 */}
      <View class="flex-row items-center gap-1">
        <If when={!props.narrowBar?.()}>
          <ActionButton
            testID="quick-screenshot-btn"
            label="截图"
            size="xs"
            variant="ghost"
            tooltip="立即保存一帧 PNG（Mock）"
            disabled={isRunning()}
            onPress={() => {
              captureFrame(true);
              void startTask("screenshot");
            }}
          />
          <ActionButton
            testID="quick-reload-btn"
            label="重载模板"
            size="xs"
            variant="ghost"
            tooltip="清空并重新计数模板缓存"
            disabled={isRunning()}
            onPress={() => reloadTemplates()}
          />
        </If>
        <ActionButton
          testID="open-settings-btn"
          label="设置"
          size="xs"
          variant="ghost"
          onPress={() => settingsOpen.set(true)}
        />
      </View>
    </BarContainer>
  );
}
