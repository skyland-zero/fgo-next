import { appInfo, Canvas, Scroll, Text, View, type CanvasRenderingContext2D } from "nsh";
import { Button, Collapsible, Input } from "nsh/base";
import { GROUP_ORDER, type MockTaskMeta } from "../mockData";
import {
  activePage,
  collapsedGroups,
  HIDDEN_MENU_TASK_IDS,
  searchQuery,
  selectFormation,
  selectGallery,
  selectHome,
  selectPerf,
  selectSettings,
  selectedTaskId,
  selectTask,
  sidebarWidth,
  status,
  tasks,
  toggleGroupCollapsed,
} from "../store";

function TaskNavRow(props: { task: MockTaskMeta; testPrefix?: string }) {
  // 已置顶任务在未搜索时仅在「常用」区高亮，避免两处同时出现蓝底选中态。
  const isSelected = () =>
    activePage() === "task" &&
    selectedTaskId() === props.task.id &&
    (props.testPrefix === "pin-task-item" || !props.task.pinned || searchQuery().trim() !== "");
  const isActiveRun = () => status().task_id === props.task.id;

  return (
    <Button
      testID={`${props.testPrefix ?? "task-item"}-${props.task.id}`}
      accessibilityLabel={props.task.name}
      selected={isSelected()}
      onPress={() => selectTask(props.task.id)}
      class={`w-full min-h-[28px] pr-1.5 pl-[28px] py-0.5 rounded-[7px] flex-row items-center justify-between gap-1.5 transition-all duration-150 ease-out active:scale-[0.985] ${
        isSelected()
          ? "bg-[#0067C0]/[0.12] dark:bg-[#3B82F6]/[0.2]"
          : "bg-transparent hover:bg-black/[0.04] dark:hover:bg-white/[0.05]"
      }`}
    >
      <Text
        class={`text-[14px] leading-[20px] flex-1 min-w-0 ${
          isSelected()
            ? "font-semibold text-[#005A9E] dark:text-[#93C5FD]"
            : "font-normal text-[#374151] dark:text-foreground/85"
        }`}
        style={{ numberOfLines: 1 }}
      >
        {props.task.name}
      </Text>

      <If when={isActiveRun()}>
        <View class="flex-row items-center gap-1 shrink-0">
          <View class="size-1.5 rounded-full bg-[#16A34A]" />
          <Text class="text-[12px] leading-[16px] font-normal text-primary">运行中</Text>
        </View>
      </If>
    </Button>
  );
}

type NavGlyphKind = "home" | "pinned" | "formation" | "gallery" | "perf" | "battle" | "daily" | "enhance" | "flow" | "other" | "settings";

const GROUP_GLYPH: Record<string, NavGlyphKind> = {
  战斗周回: "battle",
  日常任务: "daily",
  强化整备: "enhance",
  盘点工具: "flow",
};

/** 一级导航统一 14×14 矢量图标（首页 / 常用 / 四个分组共用同一图标列）。 */
function NavGlyph(props: { kind: NavGlyphKind; active?: boolean }) {
  return (
    <View class="w-[14px] h-[14px] items-center justify-center shrink-0">
      <Canvas
        style={{ width: 14, height: 14 }}
        draw={(cx: CanvasRenderingContext2D) => {
          const tint = props.active ? "#005A9E" : "#57606A";
          cx.strokeStyle = tint;
          cx.fillStyle = tint;
          cx.lineWidth = 1.2;
          cx.lineCap = "round";
          cx.lineJoin = "round";

          if (props.kind === "home") {
            cx.beginPath();
            cx.moveTo(1.8, 6.6);
            cx.lineTo(7, 2.2);
            cx.lineTo(12.2, 6.6);
            cx.moveTo(3.2, 6);
            cx.lineTo(3.2, 11.6);
            cx.lineTo(10.8, 11.6);
            cx.lineTo(10.8, 6);
            cx.stroke();
          } else if (props.kind === "pinned") {
            cx.beginPath();
            for (let i = 0; i < 10; i++) {
              const r = i % 2 === 0 ? 5.4 : 2.4;
              const a = -Math.PI / 2 + (i * Math.PI) / 5;
              const x = 7 + r * Math.cos(a);
              const y = 7.4 + r * Math.sin(a);
              if (i === 0) cx.moveTo(x, y);
              else cx.lineTo(x, y);
            }
            cx.closePath();
            cx.stroke();
          } else if (props.kind === "formation") {
            // 三张并排卡位 + 底栏（编队确认页意象）
            cx.beginPath();
            cx.roundRect(1.6, 2.2, 3.1, 6.4, 0.7);
            cx.roundRect(5.45, 2.2, 3.1, 6.4, 0.7);
            cx.roundRect(9.3, 2.2, 3.1, 6.4, 0.7);
            cx.stroke();
            cx.beginPath();
            cx.moveTo(2.6, 11.4);
            cx.lineTo(11.4, 11.4);
            cx.stroke();
          } else if (props.kind === "gallery") {
            // 相框 + 山峰 + 太阳（图鉴意象）
            cx.beginPath();
            cx.roundRect(1.6, 2.4, 10.8, 9.2, 1.4);
            cx.stroke();
            cx.beginPath();
            cx.moveTo(2.6, 10.2);
            cx.lineTo(5.5, 6.8);
            cx.lineTo(7.8, 9.0);
            cx.lineTo(9.4, 7.2);
            cx.lineTo(11.6, 10.2);
            cx.stroke();
            cx.beginPath();
            cx.arc(9.4, 4.9, 1.0, 0, Math.PI * 2);
            cx.fill();
          } else if (props.kind === "perf") {
            // 脉冲折线（性能监控意象）
            cx.beginPath();
            cx.moveTo(1.5, 8.2);
            cx.lineTo(4.0, 8.2);
            cx.lineTo(5.6, 3.2);
            cx.lineTo(7.8, 10.8);
            cx.lineTo(9.8, 6.2);
            cx.lineTo(12.5, 6.2);
            cx.stroke();
          } else if (props.kind === "battle") {
            cx.beginPath();
            cx.moveTo(2.6, 11.4);
            cx.lineTo(11, 3);
            cx.moveTo(11.4, 11.4);
            cx.lineTo(3, 3);
            cx.moveTo(3.8, 9.2);
            cx.lineTo(5.8, 11.2);
            cx.moveTo(10.2, 9.2);
            cx.lineTo(8.2, 11.2);
            cx.stroke();
          } else if (props.kind === "daily") {
            cx.beginPath();
            cx.roundRect(2, 3, 10, 9, 1.8);
            cx.moveTo(2, 6);
            cx.lineTo(12, 6);
            cx.moveTo(4.8, 1.8);
            cx.lineTo(4.8, 4);
            cx.moveTo(9.2, 1.8);
            cx.lineTo(9.2, 4);
            cx.stroke();
          } else if (props.kind === "enhance") {
            // 向上双折线箭头 + 底线（强化整备意象）
            cx.beginPath();
            cx.moveTo(3.2, 6.2);
            cx.lineTo(7, 2.4);
            cx.lineTo(10.8, 6.2);
            cx.moveTo(3.2, 10.0);
            cx.lineTo(7, 6.2);
            cx.lineTo(10.8, 10.0);
            cx.moveTo(3.2, 12.2);
            cx.lineTo(10.8, 12.2);
            cx.stroke();
          } else if (props.kind === "flow") {
            cx.beginPath();
            cx.moveTo(2, 4);
            cx.lineTo(12, 4);
            cx.moveTo(2, 7);
            cx.lineTo(12, 7);
            cx.moveTo(2, 10);
            cx.lineTo(12, 10);
            cx.stroke();
            cx.fillStyle = "#F4F6F9";
            for (const [x, y] of [
              [9, 4],
              [5, 7],
              [9, 10],
            ]) {
              cx.beginPath();
              cx.arc(x, y, 1.6, 0, Math.PI * 2);
              cx.fill();
              cx.stroke();
            }
          } else if (props.kind === "settings") {
            // 简洁齿轮轮廓
            cx.beginPath();
            cx.arc(7, 7, 2.2, 0, Math.PI * 2);
            cx.stroke();
            cx.beginPath();
            for (let i = 0; i < 8; i++) {
              const a0 = (i * Math.PI) / 4 - 0.16;
              const a1 = (i * Math.PI) / 4 + 0.16;
              const a2 = (i * Math.PI) / 4 + Math.PI / 4 - 0.16;
              const x0 = 7 + 5.2 * Math.cos(a0);
              const y0 = 7 + 5.2 * Math.sin(a0);
              const x1 = 7 + 5.2 * Math.cos(a1);
              const y1 = 7 + 5.2 * Math.sin(a1);
              const x2 = 7 + 3.9 * Math.cos((a1 + a2) / 2);
              const y2 = 7 + 3.9 * Math.sin((a1 + a2) / 2);
              if (i === 0) cx.moveTo(x0, y0);
              else cx.lineTo(x0, y0);
              cx.lineTo(x1, y1);
              cx.lineTo(x2, y2);
            }
            cx.closePath();
            cx.stroke();
          } else {
            for (const x of [3, 7, 11]) {
              cx.beginPath();
              cx.arc(x, 7, 1.2, 0, Math.PI * 2);
              cx.fill();
            }
          }
        }}
      />
    </View>
  );
}

/** 一级分组右侧折叠箭头（随展开旋转 90°）。 */
function NavChevron(props: { open: boolean }) {
  return (
    <Text
      class={`w-3 text-center text-[12px] leading-[16px] text-muted-foreground transition-transform duration-150 ease-out ${
        props.open ? "rotate-90" : "rotate-0"
      }`}
    >
      ▸
    </Text>
  );
}

export function TaskSidebar() {
  const filteredTasks = () => {
    const q = searchQuery().trim().toLowerCase();
    // 隐藏旧版兼容任务（如 native farm），保留在 store/后端供 MCP 与调试回退使用。
    return tasks().filter((t) => {
      if (HIDDEN_MENU_TASK_IDS.has(t.id)) return false;
      if (!q) return true;
      return (
        t.name.toLowerCase().includes(q) ||
        t.id.toLowerCase().includes(q) ||
        (t.group ?? "").toLowerCase().includes(q)
      );
    });
  };

  const pinnedTasks = () => {
    if (searchQuery().trim() !== "") return [];
    return tasks().filter((t) => t.pinned && !HIDDEN_MENU_TASK_IDS.has(t.id));
  };

  const isHomeSelected = () => activePage() === "home";
  const isFormationSelected = () => activePage() === "formation";
  const isGallerySelected = () => activePage() === "gallery";
  const isPerfSelected = () => activePage() === "perf";
  const isSettingsSelected = () => activePage() === "settings";
  const appVersion = appInfo().version;
  const showHomeNav = () => {
    const q = searchQuery().trim().toLowerCase();
    return !q || ["首页", "home", "账号", "御主", "概览"].some((k) => k.includes(q));
  };
  const showFormationNav = () => {
    const q = searchQuery().trim().toLowerCase();
    return !q || ["编队", "formation", "队伍", "阵容", "助战"].some((k) => k.includes(q));
  };
  const showGalleryNav = () => {
    const q = searchQuery().trim().toLowerCase();
    return (
      !q ||
      ["图鉴", "卡面", "欣赏", "从者", "礼装", "立绘", "equip", "ce", "gallery", "card"].some((k) =>
        k.includes(q),
      )
    );
  };
  const showPerfNav = () => {
    const q = searchQuery().trim().toLowerCase();
    return !q || ["性能", "监控", "perf", "cpu", "内存", "耗时", "帧率"].some((k) => k.includes(q));
  };

  return (
    <View
      testID="task-sidebar"
      class="h-full bg-transparent flex-col"
    >
      {/* 搜索框 */}
      <View class="px-1.5 pt-0.5 pb-1.5">
        <Input
          testID="task-search-input"
          accessibilityLabel="搜索任务"
          value={searchQuery()}
          placeholder="搜索任务…"
          onChange={(e) => searchQuery.set(e.value)}
          class="h-[32px] px-2.5 rounded-[6px] border border-black/[0.06] dark:border-white/[0.08] bg-white/55 dark:bg-white/[0.06] text-[14px] leading-[20px] text-foreground placeholder:text-muted-foreground transition-colors duration-150 ease-out focus:bg-white/85 dark:focus:bg-white/[0.1] focus:border-ring"
        />
      </View>

      {/* 首页置顶入口 + 任务分组列表（一级行统一 28px 高 + 4px 间距；二级任务统一 26px 高 + 2px 间距） */}
      <Scroll scrollbar={false} class="flex-1" contentClass="px-1.5 pb-3 gap-1">
        <If when={showHomeNav()}>
          <Button
            testID="nav-home-btn"
            accessibilityLabel="首页"
            selected={isHomeSelected()}
            onPress={() => selectHome()}
            class={`w-full min-h-[32px] pl-2 pr-1.5 py-0.5 rounded-[7px] flex-row items-center justify-between gap-1 transition-all duration-150 ease-out active:scale-[0.985] ${
              isHomeSelected()
                ? "bg-[#0067C0]/[0.12] dark:bg-[#3B82F6]/[0.2]"
                : "bg-transparent hover:bg-black/[0.04] dark:hover:bg-white/[0.05]"
            }`}
          >
            <View class="flex-1 flex-row items-center gap-1.5">
              <NavGlyph kind="home" active={isHomeSelected()} />
              <Text
                class={`text-[14px] leading-[20px] flex-1 ${
                  isHomeSelected()
                    ? "font-semibold text-[#005A9E] dark:text-[#93C5FD]"
                    : "font-normal text-[#374151] dark:text-foreground/85"
                }`}
                style={{ numberOfLines: 1 }}
              >
                首页
              </Text>
            </View>
          </Button>
        </If>

        <If when={showFormationNav()}>
          <Button
            testID="nav-formation-btn"
            accessibilityLabel="编队"
            selected={isFormationSelected()}
            onPress={() => selectFormation()}
            class={`w-full min-h-[32px] pl-2 pr-1.5 py-0.5 rounded-[7px] flex-row items-center justify-between gap-1 transition-all duration-150 ease-out active:scale-[0.985] ${
              isFormationSelected()
                ? "bg-[#0067C0]/[0.12] dark:bg-[#3B82F6]/[0.2]"
                : "bg-transparent hover:bg-black/[0.04] dark:hover:bg-white/[0.05]"
            }`}
          >
            <View class="flex-1 flex-row items-center gap-1.5">
              <NavGlyph kind="formation" active={isFormationSelected()} />
              <Text
                class={`text-[14px] leading-[20px] flex-1 ${
                  isFormationSelected()
                    ? "font-semibold text-[#005A9E] dark:text-[#93C5FD]"
                    : "font-normal text-[#374151] dark:text-foreground/85"
                }`}
                style={{ numberOfLines: 1 }}
              >
                编队
              </Text>
            </View>
          </Button>
        </If>

        <If when={pinnedTasks().length > 0}>
          <View class="gap-0.5">
            <Button
              testID="nav-pinned-btn"
              accessibilityLabel="常用（打开第一项）"
              onPress={() => {
                const first = pinnedTasks()[0];
                if (first) selectTask(first.id);
              }}
              class="w-full min-h-[32px] pl-2 pr-1 py-0.5 rounded-[6px] flex-row items-center justify-between hover:bg-black/[0.04] transition-colors duration-150 ease-out active:scale-[0.99]"
            >
              <View class="flex-row items-center gap-1.5">
                <NavGlyph kind="pinned" />
                <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
                  常用
                </Text>
              </View>
              <View class="flex-row items-center gap-1">
                <View class="px-1.5 rounded-full bg-black/[0.045] dark:bg-white/[0.08]">
                  <Text
                    class="text-[12px] leading-[16px] font-normal text-muted-foreground"
                    style={{ fontVariant: ["tabular-nums"] }}
                  >
                    {pinnedTasks().length}
                  </Text>
                </View>
                <View class="w-3" />
              </View>
            </Button>
            <View class="gap-0.5">
              <Each of={pinnedTasks()} key={(t) => `pin-${t.id}`}>
                {(t) => <TaskNavRow task={t()} testPrefix="pin-task-item" />}
              </Each>
            </View>
          </View>
        </If>

        <Each of={GROUP_ORDER} key={(g) => g}>
          {(groupName) => {
            const groupItems = () =>
              filteredTasks().filter((t) => (t.group ?? "盘点工具") === groupName());
            const isCollapsed = () =>
              searchQuery().trim() === "" && Boolean(collapsedGroups()[groupName()]);
            return (
              <If when={groupItems().length > 0}>
                <Collapsible
                  open={!isCollapsed()}
                  reveal
                  content={
                    <View class="pt-0.5 gap-0.5">
                      <Each of={groupItems()} key={(t) => t.id}>
                        {(t) => <TaskNavRow task={t()} />}
                      </Each>
                    </View>
                  }
                >
                  <Button
                    accessibilityLabel={`折叠或展开 ${groupName()}`}
                    accessibilityState={{ expanded: !isCollapsed() }}
                    onPress={() => toggleGroupCollapsed(groupName())}
                    class="w-full min-h-[32px] pl-2 pr-1 py-0.5 rounded-[6px] flex-row items-center justify-between hover:bg-black/[0.04] transition-colors duration-150 ease-out active:scale-[0.99]"
                  >
                    <View class="flex-row items-center gap-1.5">
                      <NavGlyph kind={GROUP_GLYPH[groupName()] ?? "other"} />
                      <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
                        {groupName()}
                      </Text>
                    </View>
                    <View class="flex-row items-center gap-1">
                      <View class="px-1.5 rounded-full bg-black/[0.045] dark:bg-white/[0.08]">
                        <Text
                          class="text-[12px] leading-[16px] font-normal text-muted-foreground"
                          style={{ fontVariant: ["tabular-nums"] }}
                        >
                          {groupItems().length}
                        </Text>
                      </View>
                      <NavChevron open={!isCollapsed()} />
                    </View>
                  </Button>
                </Collapsible>
              </If>
            );
          }}
        </Each>

        <If
          when={
            !showHomeNav() &&
            !showFormationNav() &&
            !showGalleryNav() &&
            !showPerfNav() &&
            filteredTasks().length === 0
          }
        >
          <View class="py-8 px-3 items-center justify-center">
            <Text class="text-[14px] leading-[20px] text-muted-foreground">
              没有匹配的任务
            </Text>
          </View>
        </If>
      </Scroll>

      {/* 固定在导航栏底部的页面入口（不随列表滚动）：图鉴 / 性能 / 设置 */}
      <View class="shrink-0 px-1.5 py-1.5 border-t border-black/[0.06] dark:border-white/[0.08] gap-0.5">
        <Button
          testID="nav-gallery-btn"
          accessibilityLabel="图鉴"
          selected={isGallerySelected()}
          onPress={() => selectGallery()}
          class={`w-full min-h-[32px] pl-2 pr-2 py-0.5 rounded-[7px] flex-row items-center gap-1.5 transition-all duration-150 ease-out active:scale-[0.985] ${
            isGallerySelected()
              ? "bg-[#0067C0]/[0.12] dark:bg-[#3B82F6]/[0.2]"
              : "bg-transparent hover:bg-black/[0.04] dark:hover:bg-white/[0.05]"
          }`}
        >
          <NavGlyph kind="gallery" active={isGallerySelected()} />
          <Text
            class={`text-[14px] leading-[20px] flex-1 ${
              isGallerySelected()
                ? "font-semibold text-[#005A9E] dark:text-[#93C5FD]"
                : "font-normal text-[#374151] dark:text-foreground/85"
            }`}
            style={{ numberOfLines: 1 }}
          >
            图鉴
          </Text>
        </Button>

        <Button
          testID="nav-perf-btn"
          accessibilityLabel="性能"
          selected={isPerfSelected()}
          onPress={() => selectPerf()}
          class={`w-full min-h-[32px] pl-2 pr-2 py-0.5 rounded-[7px] flex-row items-center gap-1.5 transition-all duration-150 ease-out active:scale-[0.985] ${
            isPerfSelected()
              ? "bg-[#0067C0]/[0.12] dark:bg-[#3B82F6]/[0.2]"
              : "bg-transparent hover:bg-black/[0.04] dark:hover:bg-white/[0.05]"
          }`}
        >
          <NavGlyph kind="perf" active={isPerfSelected()} />
          <Text
            class={`text-[14px] leading-[20px] flex-1 ${
              isPerfSelected()
                ? "font-semibold text-[#005A9E] dark:text-[#93C5FD]"
                : "font-normal text-[#374151] dark:text-foreground/85"
            }`}
            style={{ numberOfLines: 1 }}
          >
            性能
          </Text>
        </Button>

        <Button
          testID="open-settings-btn"
          accessibilityLabel="设置"
          selected={isSettingsSelected()}
          onPress={() => selectSettings()}
          class={`w-full min-h-[32px] pl-2 pr-2 py-0.5 rounded-[7px] flex-row items-center gap-1.5 transition-all duration-150 ease-out active:scale-[0.985] ${
            isSettingsSelected()
              ? "bg-[#0067C0]/[0.12] dark:bg-[#3B82F6]/[0.2]"
              : "bg-transparent hover:bg-black/[0.04] dark:hover:bg-white/[0.05]"
          }`}
        >
          <NavGlyph kind="settings" active={isSettingsSelected()} />
          <Text
            class={`text-[14px] leading-[20px] flex-1 ${
              isSettingsSelected()
                ? "font-semibold text-[#005A9E] dark:text-[#93C5FD]"
                : "font-normal text-[#374151] dark:text-foreground/85"
            }`}
            style={{ numberOfLines: 1 }}
          >
            设置
          </Text>
          <If when={Boolean(appVersion) && sidebarWidth() >= 144}>
            <Text
              testID="sidebar-app-version"
              class="text-[12px] leading-[16px] font-normal text-muted-foreground/70 shrink-0"
              style={{ fontVariant: ["tabular-nums"] }}
            >
              {`v${appVersion}`}
            </Text>
          </If>
        </Button>
      </View>
    </View>
  );
}
