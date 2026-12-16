import { Canvas, Scroll, Text, View, type CanvasRenderingContext2D } from "nsh";
import { Button, Collapsible, Input } from "nsh/base";
import { GROUP_ORDER, type MockTaskMeta } from "../mockData";
import {
  activePage,
  collapsedGroups,
  searchQuery,
  selectFormation,
  selectHome,
  selectedTaskId,
  selectTask,
  status,
  taskFilter,
  tasks,
  toggleGroupCollapsed,
} from "../store";

function TaskNavRow(props: { task: MockTaskMeta; testPrefix?: string }) {
  const isSelected = () =>
    activePage() === "task" && selectedTaskId() === props.task.id;
  const isActiveRun = () => status().task_id === props.task.id;

  return (
    <Button
      testID={`${props.testPrefix ?? "task-item"}-${props.task.id}`}
      accessibilityLabel={`${props.task.name} ${props.task.implemented ? "已就绪" : "骨架"}`}
      selected={isSelected()}
      onPress={() => selectTask(props.task.id)}
      class={`w-full min-h-[27px] pr-1.5 pl-1 py-0.5 rounded-[6px] flex-row items-center justify-between gap-1 transition-all duration-150 ease-out active:scale-[0.985] ${
        isSelected()
          ? "bg-white/95 dark:bg-white/12 border border-black/[0.05]"
          : "bg-transparent hover:bg-white/55 dark:hover:bg-white/[0.06]"
      }`}
    >
      <View class="flex-1 flex-row items-center gap-1.5">
        <View
          class={`w-[3px] h-[12px] rounded-full transition-all duration-150 ease-out ${
            isSelected()
              ? "bg-primary scale-y-100 opacity-100"
              : "bg-transparent scale-y-50 opacity-0"
          }`}
        />
        <View
          class={`size-1.5 rounded-full ${
            isActiveRun()
              ? "bg-[#16A34A]"
              : props.task.implemented
                ? "bg-[#16A34A]/85"
                : "border border-[#94A3B8] bg-transparent"
          }`}
        />
        <Text
          class={`text-[12px] font-normal flex-1 ${
            isSelected()
              ? "text-foreground"
              : "text-[#4B5563] dark:text-foreground/80"
          }`}
          style={{ numberOfLines: 1 }}
        >
          {props.task.name}
        </Text>
      </View>

      <If when={isActiveRun()}>
        <Text class="text-[11.5px] font-normal text-primary">运行中</Text>
      </If>
    </Button>
  );
}

type NavGlyphKind = "home" | "pinned" | "formation" | "battle" | "daily" | "flow" | "other";

const GROUP_GLYPH: Record<string, NavGlyphKind> = {
  战斗相关: "battle",
  日常行为: "daily",
  基础流程: "flow",
  其他: "other",
};

/** 一级导航统一 14×14 矢量图标（首页 / 常用 / 四个分组共用同一图标列）。 */
function NavGlyph(props: { kind: NavGlyphKind; active?: boolean }) {
  return (
    <View class="w-[14px] h-[14px] items-center justify-center shrink-0">
      <Canvas
        style={{ width: 14, height: 14 }}
        draw={(cx: CanvasRenderingContext2D) => {
          const tint = props.active ? "#0067C0" : "#57606A";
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
      class={`w-3 text-center text-[11px] text-muted-foreground transition-transform duration-150 ease-out ${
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
    const mode = taskFilter();
    return tasks().filter((t) => {
      if (mode === "ready" && !t.implemented) return false;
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
    const mode = taskFilter();
    return tasks().filter(
      (t) => t.pinned && (mode === "all" || t.implemented),
    );
  };

  const readyCount = () => tasks().filter((t) => t.implemented).length;
  const isHomeSelected = () => activePage() === "home";
  const isFormationSelected = () => activePage() === "formation";
  const showHomeNav = () => {
    const q = searchQuery().trim().toLowerCase();
    return !q || ["首页", "home", "账号", "御主", "概览"].some((k) => k.includes(q));
  };
  const showFormationNav = () => {
    const q = searchQuery().trim().toLowerCase();
    return !q || ["编队", "formation", "队伍", "阵容", "助战"].some((k) => k.includes(q));
  };

  return (
    <View
      testID="task-sidebar"
      class="h-full bg-transparent flex-col"
    >
      {/* 搜索与模式过滤 */}
      <View class="px-1.5 pt-0.5 pb-1.5 gap-1.5">
        <Input
          testID="task-search-input"
          accessibilityLabel="搜索任务"
          value={searchQuery()}
          placeholder="搜索任务…"
          onChange={(e) => searchQuery.set(e.value)}
          class="h-[28px] px-2 rounded-[6px] border border-black/[0.07] bg-white/80 dark:bg-white/10 text-[12px] text-foreground placeholder:text-muted-foreground transition-colors duration-150 ease-out focus:bg-card focus:border-ring"
        />

        <View class="flex-row gap-0.5 bg-black/[0.045] dark:bg-white/[0.08] p-0.5 rounded-[6px]">
          <Button
            testID="filter-all-btn"
            onPress={() => taskFilter.set("all")}
            class={`flex-1 h-[24px] rounded-[5px] items-center justify-center transition-all duration-150 ease-out active:scale-[0.98] ${
              taskFilter() === "all"
                ? "bg-white/95 dark:bg-white/15"
                : "bg-transparent hover:bg-white/40"
            }`}
          >
            <Text
              class={`text-[11.5px] font-normal ${
                taskFilter() === "all"
                  ? "text-foreground"
                  : "text-muted-foreground"
              }`}
              style={{ fontVariant: ["tabular-nums"] }}
            >
              全部 ({tasks().length})
            </Text>
          </Button>
          <Button
            testID="filter-ready-btn"
            onPress={() => taskFilter.set("ready")}
            class={`flex-1 h-[24px] rounded-[5px] items-center justify-center transition-all duration-150 ease-out active:scale-[0.98] ${
              taskFilter() === "ready"
                ? "bg-white/95 dark:bg-white/15"
                : "bg-transparent hover:bg-white/40"
            }`}
          >
            <Text
              class={`text-[11.5px] font-normal ${
                taskFilter() === "ready"
                  ? "text-foreground"
                  : "text-muted-foreground"
              }`}
              style={{ fontVariant: ["tabular-nums"] }}
            >
              已就绪 ({readyCount()})
            </Text>
          </Button>
        </View>
      </View>

      {/* 首页置顶入口 + 任务分组列表（一级标题统一左齐 + 数量胶囊；二级任务整体右缩进 10px） */}
      <Scroll scrollbar={false} class="flex-1" contentClass="px-1.5 pb-2 gap-3">
        <If when={showHomeNav()}>
          <Button
            testID="nav-home-btn"
            accessibilityLabel="首页"
            selected={isHomeSelected()}
            onPress={() => selectHome()}
            class={`relative w-full min-h-[29px] pl-[7px] pr-1.5 py-0.5 rounded-[6px] border flex-row items-center justify-between gap-1 transition-all duration-150 ease-out active:scale-[0.985] ${
              isHomeSelected()
                ? "bg-white/95 dark:bg-white/12 border-black/[0.05]"
                : "bg-transparent border-transparent hover:bg-white/55 dark:hover:bg-white/[0.06]"
            }`}
          >
            <View
              class={`absolute left-[2px] top-[8px] w-[3px] h-[12px] rounded-full transition-all duration-150 ease-out ${
                isHomeSelected()
                  ? "bg-primary scale-y-100 opacity-100"
                  : "bg-transparent scale-y-50 opacity-0"
              }`}
            />
            <View class="flex-1 flex-row items-center gap-1.5">
              <NavGlyph kind="home" active={isHomeSelected()} />
              <Text
                class={`text-[12.5px] font-medium flex-1 ${
                  isHomeSelected()
                    ? "text-foreground"
                    : "text-[#4B5563] dark:text-foreground/85"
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
            class={`relative w-full min-h-[29px] pl-[7px] pr-1.5 py-0.5 rounded-[6px] border flex-row items-center justify-between gap-1 transition-all duration-150 ease-out active:scale-[0.985] ${
              isFormationSelected()
                ? "bg-white/95 dark:bg-white/12 border-black/[0.05]"
                : "bg-transparent border-transparent hover:bg-white/55 dark:hover:bg-white/[0.06]"
            }`}
          >
            <View
              class={`absolute left-[2px] top-[8px] w-[3px] h-[12px] rounded-full transition-all duration-150 ease-out ${
                isFormationSelected()
                  ? "bg-primary scale-y-100 opacity-100"
                  : "bg-transparent scale-y-50 opacity-0"
              }`}
            />
            <View class="flex-1 flex-row items-center gap-1.5">
              <NavGlyph kind="formation" active={isFormationSelected()} />
              <Text
                class={`text-[12.5px] font-medium flex-1 ${
                  isFormationSelected()
                    ? "text-foreground"
                    : "text-[#4B5563] dark:text-foreground/85"
                }`}
                style={{ numberOfLines: 1 }}
              >
                编队
              </Text>
            </View>
          </Button>
        </If>

        <If when={pinnedTasks().length > 0}>
          <View class="gap-1">
            <Button
              testID="nav-pinned-btn"
              accessibilityLabel="常用（打开第一项）"
              onPress={() => {
                const first = pinnedTasks()[0];
                if (first) selectTask(first.id);
              }}
              class="w-full pl-2 pr-1 py-0.5 rounded-[6px] flex-row items-center justify-between hover:bg-black/[0.04] transition-colors duration-150 ease-out active:scale-[0.99]"
            >
              <View class="flex-row items-center gap-1.5">
                <NavGlyph kind="pinned" />
                <Text class="text-[12.5px] font-medium text-foreground">
                  常用
                </Text>
              </View>
              <View class="flex-row items-center gap-1">
                <View class="px-1.5 rounded-full bg-black/[0.045] dark:bg-white/[0.08]">
                  <Text
                    class="text-[10.5px] font-normal text-muted-foreground"
                    style={{ fontVariant: ["tabular-nums"] }}
                  >
                    {pinnedTasks().length}
                  </Text>
                </View>
                <View class="w-3" />
              </View>
            </Button>
            <View class="pl-2.5 gap-0.5">
              <Each of={pinnedTasks()} key={(t) => `pin-${t.id}`}>
                {(t) => <TaskNavRow task={t()} testPrefix="pin-task-item" />}
              </Each>
            </View>
          </View>
        </If>

        <Each of={GROUP_ORDER} key={(g) => g}>
          {(groupName) => {
            const groupItems = () =>
              filteredTasks().filter((t) => (t.group ?? "其他") === groupName());
            const isCollapsed = () =>
              searchQuery().trim() === "" && Boolean(collapsedGroups()[groupName()]);
            return (
              <If when={groupItems().length > 0}>
                <Collapsible
                  open={!isCollapsed()}
                  reveal
                  content={
                    <View class="pl-2.5 pt-1 gap-0.5">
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
                    class="w-full pl-2 pr-1 py-0.5 rounded-[6px] flex-row items-center justify-between hover:bg-black/[0.04] transition-colors duration-150 ease-out active:scale-[0.99]"
                  >
                    <View class="flex-row items-center gap-1.5">
                      <NavGlyph kind={GROUP_GLYPH[groupName()] ?? "other"} />
                      <Text class="text-[12.5px] font-medium text-foreground">
                        {groupName()}
                      </Text>
                    </View>
                    <View class="flex-row items-center gap-1">
                      <View class="px-1.5 rounded-full bg-black/[0.045] dark:bg-white/[0.08]">
                        <Text
                          class="text-[10.5px] font-normal text-muted-foreground"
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

        <If when={!showHomeNav() && !showFormationNav() && filteredTasks().length === 0}>
          <View class="py-8 px-3 items-center justify-center">
            <Text class="text-[13px] text-muted-foreground">
              没有匹配的任务
            </Text>
          </View>
        </If>
      </Scroll>
    </View>
  );
}
