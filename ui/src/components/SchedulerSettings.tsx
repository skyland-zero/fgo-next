// 引擎级定时排程设置：按间隔或每日时刻在设备空闲时启动任务（automation-server 内工作线程）。
import { effect, Scroll, signal, Text, View } from "nsh";
import {
  deleteSchedulerJob,
  fetchScheduler,
  runSchedulerNow,
  setSchedulerEnabled,
  upsertSchedulerJob,
} from "../api";
import {
  activePage,
  backendBaseUrl,
  backendToken,
  HIDDEN_MENU_TASK_IDS,
  tasks,
} from "../store";
import type { OptionDef, SchedulerJob, SchedulerState } from "../types";
import { OptionField } from "./OptionField";
import {
  ActionButton,
  CardPanel,
  FieldInput,
  SectionBlock,
  SegmentedRow,
  SelectBox,
  StatusBadge,
  SwitchRow,
} from "./ui";

function errText(e: unknown): string {
  return e instanceof Error ? e.message : String(e);
}

function fmtMs(ms: number): string {
  if (!ms || ms <= 0) return "—";
  try {
    return new Date(ms).toLocaleString();
  } catch {
    return String(ms);
  }
}

export function SchedulerSettings() {
  const state = signal<SchedulerState | null>(null);
  const busy = signal(false);
  const message = signal("");
  const draftId = signal("");
  const draftTask = signal("flow:farm");
  const draftName = signal("");
  const draftKind = signal("interval");
  const draftEvery = signal("60");
  const draftTimes = signal("04:00");
  const draftOpts = signal("{}");
  const draftOptsMode = signal<"form" | "json">("form");
  const draftEnabled = signal(true);

  const jobs = () => state()?.jobs ?? [];
  const taskDefs = () => tasks();
  const defaultTaskId = () => {
    const list = taskDefs();
    return (
      list.find((t) => t.id === "flow:farm")?.id ??
      list.find((t) => t.id === "farm")?.id ??
      list[0]?.id ??
      "flow:farm"
    );
  };
  const selectedDef = () => taskDefs().find((t) => t.id === draftTask());
  const selectedDescription = () => selectedDef()?.description ?? "";
  const selectedHint = () => selectedDef()?.hint ?? "";
  const selectedOptions = (): OptionDef[] => selectedDef()?.options ?? [];
  const taskItems = () => {
    // 新增排程时隐藏已由 flow:* 替代的旧版原生任务（如 farm）；下方仍保留已有任务的回显项。
    const list = taskDefs()
      .filter((t) => !HIDDEN_MENU_TASK_IDS.has(t.id))
      .map((t) => ({
        value: t.id,
        title: `${t.name} · ${t.id}`,
      }));
    if (draftTask() && !taskDefs().some((t) => t.id === draftTask())) {
      list.unshift({
        value: draftTask(),
        title: `${draftTask()}（当前任务目录未找到）`,
      });
    }
    return list;
  };
  const taskNameOf = (id: string) =>
    taskDefs().find((t) => t.id === id)?.name ?? id;

  const parseOpts = (): Record<string, unknown> | null => {
    try {
      const parsed = JSON.parse(draftOpts().trim() || "{}");
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return null;
      return parsed as Record<string, unknown>;
    } catch {
      return null;
    }
  };
  const optsValue = (key: string, def?: string): string => {
    const obj = parseOpts();
    if (!obj || !Object.prototype.hasOwnProperty.call(obj, key)) return def ?? "";
    const v = obj[key];
    if (v === undefined || v === null) return "";
    if (typeof v === "boolean") return v ? "true" : "false";
    return String(v);
  };
  const updateDraftOpt = (key: string, value: string) => {
    const obj = parseOpts() ?? {};
    draftOpts.set(JSON.stringify({ ...obj, [key]: value }));
  };
  const fillDefaultOpts = () => {
    const obj: Record<string, string> = {};
    for (const o of selectedOptions()) obj[o.key] = o.default ?? "";
    draftOpts.set(JSON.stringify(obj));
    message.set("已填入当前任务默认选项");
  };

  async function reload(): Promise<void> {
    busy.set(true);
    try {
      state.set(await fetchScheduler(backendBaseUrl(), backendToken() || undefined));
      message.set("已刷新");
    } catch (e) {
      message.set("读取失败（Mock 模式或后端未连接）: " + errText(e));
    } finally {
      busy.set(false);
    }
  }

  function editJob(job: SchedulerJob): void {
    draftId.set(job.id);
    draftTask.set(job.task_id);
    draftName.set(job.name);
    draftKind.set(job.kind === "daily" ? "daily" : "interval");
    draftEvery.set(String(job.every_minutes || 60));
    draftTimes.set(job.times || "04:00");
    draftOpts.set(job.opts_json || "{}");
    draftOptsMode.set("form");
    draftEnabled.set(job.enabled);
    message.set("已载入计划任务 " + job.id);
  }

  function resetDraft(): void {
    draftId.set("");
    draftTask.set(defaultTaskId());
    draftName.set("");
    draftKind.set("interval");
    draftEvery.set("60");
    draftTimes.set("04:00");
    draftOpts.set("{}");
    draftOptsMode.set("form");
    draftEnabled.set(true);
  }

  async function saveDraft(): Promise<void> {
    const taskId = draftTask().trim();
    if (!taskId) {
      message.set("task_id 不能为空");
      return;
    }
    const opts = parseOpts();
    if (!opts) {
      message.set("选项 JSON 无效：必须是 JSON 对象");
      return;
    }
    busy.set(true);
    message.set("保存中…");
    const wasNew = !draftId().trim();
    try {
      const next = await upsertSchedulerJob(
        {
          id: draftId().trim() || undefined,
          name: draftName().trim() || undefined,
          task_id: taskId,
          opts,
          enabled: draftEnabled(),
          kind: draftKind() === "daily" ? "daily" : "interval",
          every_minutes: Math.max(1, Number(draftEvery()) || 60),
          times: draftTimes().trim(),
          utc_offset_minutes: -new Date().getTimezoneOffset(),
        },
        backendBaseUrl(),
        backendToken() || undefined,
      );
      state.set(next);
      if (wasNew) resetDraft();
      message.set("已保存");
    } catch (e) {
      message.set("保存失败: " + errText(e));
    } finally {
      busy.set(false);
    }
  }

  async function toggleJob(job: SchedulerJob): Promise<void> {
    busy.set(true);
    try {
      await setSchedulerEnabled(job.id, !job.enabled, backendBaseUrl(), backendToken() || undefined);
      state.set(await fetchScheduler(backendBaseUrl(), backendToken() || undefined));
      message.set(!job.enabled ? "已启用 " + job.id : "已停用 " + job.id);
    } catch (e) {
      message.set("切换失败: " + errText(e));
    } finally {
      busy.set(false);
    }
  }

  async function removeJob(job: SchedulerJob): Promise<void> {
    busy.set(true);
    try {
      await deleteSchedulerJob(job.id, backendBaseUrl(), backendToken() || undefined);
      state.set(await fetchScheduler(backendBaseUrl(), backendToken() || undefined));
      if (draftId() === job.id) resetDraft();
      message.set("已删除 " + job.id);
    } catch (e) {
      message.set("删除失败: " + errText(e));
    } finally {
      busy.set(false);
    }
  }

  async function runNow(job: SchedulerJob): Promise<void> {
    busy.set(true);
    try {
      await runSchedulerNow(job.id, backendBaseUrl(), backendToken() || undefined);
      state.set(await fetchScheduler(backendBaseUrl(), backendToken() || undefined));
      message.set("已请求立即运行（设备空闲时启动）: " + job.id);
    } catch (e) {
      message.set("运行请求失败: " + errText(e));
    } finally {
      busy.set(false);
    }
  }

  // 每次进入设置页自动刷新排程状态。
  let wasOpen = false;
  effect(() => {
    const open = activePage() === "settings";
    if (open && !wasOpen) void reload();
    wasOpen = open;
  });

  return (
    <SectionBlock class="pt-2 border-t border-border">
      <View class="flex-row items-center justify-between">
        <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
          定时排程（引擎级 · 间隔/每日时刻 · 设备空闲时启动）
        </Text>
        <View class="flex-row items-center gap-1.5">
          <StatusBadge
            text={state()?.running ? "任务运行中" : "引擎空闲"}
            tone={state()?.running ? "info" : "neutral"}
          />
          <ActionButton label="刷新" size="xs" disabled={busy()} onPress={() => void reload()} />
        </View>
      </View>

      <CardPanel class="p-3 gap-2">
        <View class="flex-row items-center justify-between">
          <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
            {draftId() ? "编辑计划任务 " + draftId() : "新建计划任务"}
          </Text>
          <View class="flex-row gap-1">
            <ActionButton label="清空" size="xs" variant="ghost" disabled={busy()} onPress={resetDraft} />
            <ActionButton label="保存任务" size="xs" variant="primary" disabled={busy()} onPress={() => void saveDraft()} />
          </View>
        </View>
        <View class="gap-1">
          <Text class="text-[12px] leading-[16px] text-muted-foreground">选择任务</Text>
          <SelectBox
            testID="scheduler-task-select"
            accessibilityLabel="选择排程任务"
            items={taskItems()}
            value={draftTask()}
            onChange={(v) => draftTask.set(v)}
          />
          <Text class="text-[12px] leading-[16px] text-muted-foreground" style={{ numberOfLines: 2 }}>
            {selectedDescription()}
          </Text>
          <If when={selectedHint().length > 0}>
            <Text class="text-[12px] leading-[16px] text-[#9A5B13]" style={{ numberOfLines: 3 }}>
              {selectedHint()}
            </Text>
          </If>
        </View>
        <View class="gap-1">
          <Text class="text-[12px] leading-[16px] text-muted-foreground">名称（可选）</Text>
          <FieldInput value={draftName()} placeholder={taskNameOf(draftTask()) || "计划任务"} onChange={(v) => draftName.set(v)} />
        </View>
        <SegmentedRow
          label="触发方式"
          items={[
            { value: "interval", label: "间隔分钟" },
            { value: "daily", label: "每日时刻" },
          ]}
          value={draftKind()}
          onChange={(v) => draftKind.set(v)}
        />
        <If when={draftKind() === "daily"}>
          <View class="gap-1">
            <Text class="text-[12px] leading-[16px] text-muted-foreground">每日本地时刻（HH:MM，逗号分隔多个）</Text>
            <FieldInput value={draftTimes()} monospace placeholder="04:00,12:30" onChange={(v) => draftTimes.set(v)} />
          </View>
        </If>
        <If when={draftKind() !== "daily"}>
          <View class="gap-1">
            <Text class="text-[12px] leading-[16px] text-muted-foreground">间隔分钟（最小 1）</Text>
            <FieldInput value={draftEvery()} numeric onChange={(v) => draftEvery.set(v)} />
          </View>
        </If>
        <View class="flex-row items-center justify-between">
          <Text class="text-[12px] leading-[16px] text-muted-foreground">任务选项</Text>
          <View class="flex-row items-center gap-1">
            <ActionButton
              label="填入默认选项"
              size="xs"
              variant="ghost"
              disabled={busy() || selectedOptions().length === 0}
              onPress={fillDefaultOpts}
            />
            <ActionButton
              label={draftOptsMode() === "form" ? "● 表单" : "○ 表单"}
              size="xs"
              variant={draftOptsMode() === "form" ? "primary" : "outline"}
              onPress={() => draftOptsMode.set("form")}
            />
            <ActionButton
              label={draftOptsMode() === "json" ? "● JSON" : "○ JSON"}
              size="xs"
              variant={draftOptsMode() === "json" ? "primary" : "outline"}
              onPress={() => draftOptsMode.set("json")}
            />
          </View>
        </View>
        <If when={draftOptsMode() === "form"}>
          <If
            when={parseOpts() === null}
            else={
              <Scroll scrollbar={false} class="max-h-[260px]" contentClass="gap-1.5">
                <Each of={selectedOptions()} key={(o) => o.key}>
                  {(opt) => (
                    <OptionField
                      taskId="scheduler"
                      opt={opt()}
                      value={optsValue(opt().key, opt().default)}
                      disabled={busy()}
                      onChange={(v) => updateDraftOpt(opt().key, v)}
                    />
                  )}
                </Each>
              </Scroll>
            }
          >
            <Text class="text-[12px] leading-[16px] text-[#B91C1C]">
              当前选项 JSON 无效，请切换到 JSON 模式修正后再使用表单。
            </Text>
          </If>
          <If when={selectedOptions().length === 0 && parseOpts() !== null}>
            <Text class="text-[12px] leading-[16px] text-muted-foreground">该任务没有可配置选项。</Text>
          </If>
        </If>
        <If when={draftOptsMode() === "json"}>
          <FieldInput value={draftOpts()} monospace placeholder="{}" onChange={(v) => draftOpts.set(v)} />
        </If>
        <SwitchRow label="启用该计划" checked={draftEnabled()} onChange={(v) => draftEnabled.set(v)} />
      </CardPanel>

      <Each of={jobs()} key={(j) => j.id}>
        {(job) => (
          <CardPanel class="p-2.5 gap-1.5">
            <View class="flex-row items-center justify-between">
              <View class="flex-1 min-w-0 gap-0.5">
                <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
                  {job().name || taskNameOf(job().task_id) || job().id} · {job().enabled ? "已启用" : "已停用"}
                </Text>
                <Text class="text-[12px] leading-[16px] font-mono text-muted-foreground">
                  {job().task_id} · {job().kind === "daily" ? "每日 " + job().times : "每 " + job().every_minutes + " 分钟"}
                </Text>
              </View>
              <View class="flex-row gap-1">
                <ActionButton label="编辑" size="xs" onPress={() => editJob(job())} />
                <ActionButton label={job().enabled ? "停用" : "启用"} size="xs" disabled={busy()} onPress={() => void toggleJob(job())} />
                <ActionButton label="立即运行" size="xs" variant="secondary" disabled={busy()} onPress={() => void runNow(job())} />
                <ActionButton label="删除" size="xs" variant="ghost" disabled={busy()} onPress={() => void removeJob(job())} />
              </View>
            </View>
            <Text class="text-[12px] leading-[16px] text-muted-foreground">
              下次：{fmtMs(job().next_due_ms)} · 上次：{fmtMs(job().last_run_ms)}
              {job().last_run_id > 0 ? " (run #" + String(job().last_run_id) + ")" : ""}
            </Text>
            <If when={job().last_error.length > 0}>
              <Text class="text-[12px] leading-[16px] text-[#B91C1C]">最近错误：{job().last_error}</Text>
            </If>
          </CardPanel>
        )}
      </Each>

      <If when={jobs().length === 0}>
        <Text class="text-[12px] leading-[16px] text-muted-foreground">
          暂无计划任务（Mock 模式下显示为空；连接后端后会自动刷新）。
        </Text>
      </If>
      <If when={message().length > 0}>
        <Text class="text-[12px] leading-[16px] text-muted-foreground">{message()}</Text>
      </If>
    </SectionBlock>
  );
}
