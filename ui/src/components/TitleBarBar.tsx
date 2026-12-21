import { Image, LayoutAnimation, Text, View, type JSX } from "nsh";
import { Button, Popover, Switch, TitleBar } from "nsh/base";
import { isAvailable as desktopAvailable } from "nsh/desktop";
import {
  activePage,
  autoConnectLastDevice,
  backendMode,
  connectDevice,
  currentDevice,
  devicePopoverOpen,
  devices,
  gameShortTag,
  HIDDEN_MENU_TASK_IDS,
  refreshDevices,
  selectFormation,
  selectHome,
  selectSettings,
  selectedTaskId,
  selectTask,
  setAutoConnectLastDevice,
  sidebarCollapsed,
  status,
  tasks,
} from "../store";
import appIcon from "../assets/app_icon_small.png";
import { ActionButton, SelectBox, StatusBadge } from "./ui";

function deviceStateLabel(state?: string): { text: string; tone: "ok" | "warn" | "error" | "neutral" } {
  if (state === "device") return { text: "就绪", tone: "ok" };
  if (state === "unauthorized") return { text: "未授权", tone: "warn" };
  if (state === "offline") return { text: "离线", tone: "error" };
  return { text: state || "未知", tone: "neutral" };
}

function SidebarToggleGlyph(props: { collapsed: boolean }) {
  return (
    <View class="w-[15px] h-[12px] rounded-[2.5px] border border-[#374151] dark:border-[#CBD5E1] flex-row overflow-hidden">
      <View
        class={`w-[5px] h-full border-r border-[#374151] dark:border-[#CBD5E1] transition-colors duration-150 ${
          props.collapsed ? "bg-transparent" : "bg-[#374151]/25 dark:bg-[#CBD5E1]/30"
        }`}
      />
    </View>
  );
}

export function TitleBarBar(props: {
  compactSidebar: () => boolean;
  narrowBar?: () => boolean;
}) {
  const BarContainer = (p: { children?: JSX.Element }) => {
    if (desktopAvailable) {
      return (
        <TitleBar class="h-[36px] bg-transparent items-center">
          <View class="flex-1 flex-row items-center justify-between gap-1.5 pl-3 pr-1.5">
            {p.children}
          </View>
        </TitleBar>
      );
    }
    return (
      <View class="h-[36px] pl-3 pr-2.5 bg-transparent flex-row items-center justify-between gap-1.5">
        {p.children}
      </View>
    );
  };

  const taskSelectItems = () => [
    { value: "__home__", title: "首页 · 账号概览", group: "概览" },
    { value: "__formation__", title: "编队", group: "概览" },
    { value: "__settings__", title: "设置", group: "概览" },
    // 与侧栏一致：隐藏已由 flow:* 替代的旧版原生任务（如 farm）。
    ...tasks()
      .filter((t) => !HIDDEN_MENU_TASK_IDS.has(t.id))
      .map((t) => ({
        value: t.id,
        title: t.name,
        group: t.group ?? "其他",
      })),
  ];

  return (
    <BarContainer>
      {/* 左簇：品牌标识 + Mock 轻标签 | 侧栏开关 + 窄窗下拉 + 轻盈设备胶囊 */}
      <View class="flex-row items-center gap-1.5">
        <View class="flex-row items-center gap-1.5 pr-0.5">
          <Image
            src={appIcon}
            class="w-[20px] h-[20px] shrink-0"
            style={{ objectFit: "cover" }}
            fadeDuration={0}
            accessibilityLabel={`NEO · ${gameShortTag()} 应用图标`}
          />
          <View class="flex-row items-center gap-1">
            <Text class="text-[14px] leading-[20px] font-semibold tracking-[0.03em] text-foreground">
              NEO
            </Text>
            <Text class="text-[14px] leading-[20px] font-normal text-muted-foreground/60">
              ·
            </Text>
            <Text class="text-[14px] leading-[20px] font-medium tracking-[0.03em] text-muted-foreground">
              {gameShortTag()}
            </Text>
          </View>
          <StatusBadge text={backendMode() === "real" ? "实时" : "Mock"} tone={backendMode() === "real" ? "ok" : "neutral"} />
        </View>

        <If when={!props.compactSidebar()}>
          <View class="w-px h-3.5 bg-black/[0.1] dark:bg-white/[0.14] mx-0.5 shrink-0" />
          <Button
            testID="toggle-sidebar-btn"
            accessibilityLabel={sidebarCollapsed() ? "展开任务侧边栏" : "收起任务侧边栏"}
            tooltip={sidebarCollapsed() ? "展开左侧任务栏" : "收起左侧任务栏"}
            onPress={() => {
              LayoutAnimation.configureNext({
                duration: 180,
                create: { type: "easeOut", property: "opacity", duration: 150 },
                update: { type: "spring", springDamping: 0.88 },
                delete: { type: "easeOut", property: "opacity", duration: 120 },
              });
              sidebarCollapsed.update((v) => !v);
            }}
            class="h-[26px] w-[26px] rounded-[6px] bg-transparent hover:bg-black/[0.05] dark:hover:bg-white/[0.08] transition-all duration-150 ease-out active:scale-95 flex-row items-center justify-center"
          >
            <SidebarToggleGlyph collapsed={sidebarCollapsed()} />
          </Button>
        </If>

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
                  : activePage() === "settings"
                    ? "__settings__"
                    : selectedTaskId()
            }
            onChange={(id) =>
              id === "__home__"
                ? selectHome()
                : id === "__formation__"
                  ? selectFormation()
                  : id === "__settings__"
                    ? selectSettings()
                    : selectTask(id)
            }
            triggerClass="w-[152px] h-[28px]"
          />
        </If>
      </View>

      {/* 右簇：轻盈设备胶囊（紧邻窗口按钮左侧，展开/收起侧栏时不跳动） */}
      <Popover
        open={devicePopoverOpen()}
        onOpenChange={(e) => devicePopoverOpen.set(e.open)}
        placement="bottom"
        align="end"
        offset={6}
        popupClass="w-[340px] bg-popover border border-border rounded-[8px] shadow-lg p-3 gap-2.5 origin-top transition-all duration-150 ease-out"
        popupStartingClass="opacity-0 scale-95 -translate-y-1"
        popupEndingClass="opacity-0 scale-95 -translate-y-1 transition-all duration-100"
        trigger={
          <View
            testID="device-popover-trigger"
            role="button"
            accessibilityLabel="选择连接设备"
            class="h-[26px] px-2 rounded-full bg-white/55 hover:bg-white/75 border border-black/[0.06] dark:bg-white/[0.06] dark:hover:bg-white/[0.1] dark:border-white/[0.08] transition-all duration-150 ease-out active:scale-[0.98] flex-row items-center gap-1.5"
          >
            <View
              class={`size-2 rounded-full ${
                status().connected ? "bg-[#16A34A]" : "bg-[#DC2626]"
              }`}
            />
            <Text
              class="text-[12px] leading-[16px] font-normal text-foreground"
              style={{ fontVariant: ["tabular-nums"], numberOfLines: 1 }}
            >
              {currentDevice()?.serial ?? "未连接设备"}
            </Text>
            <If when={currentDevice()?.kind === "mumu"}>
              <Text class="text-[12px] leading-[16px] font-normal text-primary">
                高速
              </Text>
            </If>
            <Text class="text-[12px] leading-[16px] text-muted-foreground">▾</Text>
          </View>
        }
      >
        <View class="flex-row items-center justify-between pb-1.5 border-b border-border">
          <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
            可用设备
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
                      <Text class="text-[14px] leading-[20px] font-normal text-foreground">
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
                      class="text-[12px] leading-[16px] text-muted-foreground"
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

        <View class="pt-2 border-t border-border flex-row items-center justify-between gap-2">
          <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
            启动时自动连接上次设备
          </Text>
          <Switch
            testID="popover-auto-connect-switch"
            accessibilityLabel="启动时自动连接上次设备"
            checked={autoConnectLastDevice()}
            onChange={(e) => setAutoConnectLastDevice(e.checked)}
            trackClass="w-9 h-5 rounded-full p-0.5 bg-[#CBD5E1] checked:bg-primary dark:bg-[#3E4654] transition-colors duration-150 ease-out"
            thumbClass="size-4 rounded-full bg-white border border-black/10 checked:translate-x-4 origin-left active:scale-x-125 checked:origin-right transition-transform duration-150 ease-out"
          />
        </View>
      </Popover>
    </BarContainer>
  );
}
