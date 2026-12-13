import { Scroll, Text, View } from "nsh";
import { Button, Collapsible, Input } from "nsh/base";
import { GROUP_ORDER, type MockTaskMeta } from "../mockData";
import {
  activePage,
  collapsedGroups,
  searchQuery,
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
  const showHomeNav = () => {
    const q = searchQuery().trim().toLowerCase();
    return !q || ["首页", "home", "账号", "御主", "概览"].some((k) => k.includes(q));
  };

  return (
    <View
      testID="task-sidebar"
      class="h-full bg-transparent flex-col"
    >
      {/* 搜索与模式过滤 */}
      <View class="px-1 pt-0.5 pb-1.5 gap-1.5">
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

      {/* 首页置顶入口 + 任务分组列表（一级标题加粗顶格 + 数量胶囊；二级任务整体右缩进 10px） */}
      <Scroll scrollbar={false} class="flex-1" contentClass="px-1.5 pb-2 gap-3">
        <If when={showHomeNav()}>
          <View class="pt-0.5">
            <Button
              testID="nav-home-btn"
              accessibilityLabel="首页"
              selected={isHomeSelected()}
              onPress={() => selectHome()}
              class={`w-full min-h-[29px] pr-1.5 pl-1 py-0.5 rounded-[6px] flex-row items-center justify-between gap-1 transition-all duration-150 ease-out active:scale-[0.985] ${
                isHomeSelected()
                  ? "bg-white/95 dark:bg-white/12 border border-black/[0.05]"
                  : "bg-transparent hover:bg-white/55 dark:hover:bg-white/[0.06]"
              }`}
            >
              <View class="flex-1 flex-row items-center gap-1.5">
                <View
                  class={`w-[3px] h-[12px] rounded-full transition-all duration-150 ease-out ${
                    isHomeSelected()
                      ? "bg-primary scale-y-100 opacity-100"
                      : "bg-transparent scale-y-50 opacity-0"
                  }`}
                />
                <Text
                  class={`text-[12.5px] flex-1 ${
                    isHomeSelected()
                      ? "font-medium text-foreground"
                      : "font-normal text-[#4B5563] dark:text-foreground/80"
                  }`}
                  style={{ numberOfLines: 1 }}
                >
                  首页
                </Text>
              </View>
            </Button>
          </View>
        </If>

        <If when={pinnedTasks().length > 0}>
          <View class="gap-1">
            <View class="w-full px-1 py-0.5 flex-row items-center justify-between">
              <View class="flex-row items-center gap-1">
                <Text class="w-3 text-center text-[10px] text-primary">
                  •
                </Text>
                <Text class="text-[12.5px] font-medium text-foreground">
                  常用
                </Text>
              </View>
              <View class="px-1.5 rounded-full bg-black/[0.045] dark:bg-white/[0.08]">
                <Text
                  class="text-[10.5px] font-normal text-muted-foreground"
                  style={{ fontVariant: ["tabular-nums"] }}
                >
                  {pinnedTasks().length}
                </Text>
              </View>
            </View>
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
                    class="w-full px-1 py-0.5 rounded-[6px] flex-row items-center justify-between hover:bg-black/[0.04] transition-colors duration-150 ease-out active:scale-[0.99]"
                  >
                    <View class="flex-row items-center gap-1">
                      <Text
                        class={`w-3 text-center text-[11px] text-muted-foreground transition-transform duration-150 ease-out ${
                          isCollapsed() ? "rotate-0" : "rotate-90"
                        }`}
                      >
                        ▸
                      </Text>
                      <Text class="text-[12.5px] font-medium text-foreground">
                        {groupName()}
                      </Text>
                    </View>
                    <View class="px-1.5 rounded-full bg-black/[0.045] dark:bg-white/[0.08]">
                      <Text
                        class="text-[10.5px] font-normal text-muted-foreground"
                        style={{ fontVariant: ["tabular-nums"] }}
                      >
                        {groupItems().length}
                      </Text>
                    </View>
                  </Button>
                </Collapsible>
              </If>
            );
          }}
        </Each>

        <If when={!showHomeNav() && filteredTasks().length === 0}>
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
