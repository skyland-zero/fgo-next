// 引擎级定时排程设置：按间隔或每日时刻在设备空闲时启动任务（automation-server 内工作线程）。
import { signal, Text, View } from "nsh";
import {
  deleteSchedulerJob,
  fetchScheduler,
  runSchedulerNow,
  setSchedulerEnabled,
  upsertSchedulerJob,
} from "../api";
import { backendBaseUrl, backendToken } from "../store";
import type { SchedulerJob, SchedulerState } from "../types";
import {
  ActionButton,
  CardPanel,
  FieldInput,
  SectionBlock,
  SegmentedRow,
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
  const draftEnabled = signal(true);

  const jobs = () => state()?.jobs ?? [];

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
    draftEnabled.set(job.enabled);
    message.set("已载入计划任务 " + job.id);
  }

  function resetDraft(): void {
    draftId.set("");
    draftTask.set("flow:farm");
    draftName.set("");
    draftKind.set("interval");
    draftEvery.set("60");
    draftTimes.set("04:00");
    draftOpts.set("{}");
    draftEnabled.set(true);
  }

  async function saveDraft(): Promise<void> {
    const taskId = draftTask().trim();
    if (!taskId) {
      message.set("task_id 不能为空");
      return;
    }
    let opts: Record<string, unknown> = {};
    try {
      const parsed = JSON.parse(draftOpts().trim() || "{}");
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        throw new Error("opts 必须是 JSON 对象");
      }
      opts = parsed as Record<string, unknown>;
    } catch (e) {
      message.set("选项 JSON 无效: " + errText(e));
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

  return (
    <SectionBlock class="pt-2 border-t border-border">
      <View class="flex-row items-center justify-between">
        <Text class="text-[11.5px] font-normal text-muted-foreground">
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
          <Text class="text-[12.5px] font-medium text-foreground">
            {draftId() ? "编辑计划任务 " + draftId() : "新建计划任务"}
          </Text>
          <View class="flex-row gap-1">
            <ActionButton label="清空" size="xs" variant="ghost" disabled={busy()} onPress={resetDraft} />
            <ActionButton label="保存任务" size="xs" variant="primary" disabled={busy()} onPress={() => void saveDraft()} />
          </View>
        </View>
        <View class="gap-1">
          <Text class="text-[11.5px] text-muted-foreground">任务 ID（如 flow:farm / flow:prism_shop）</Text>
          <FieldInput value={draftTask()} monospace placeholder="flow:farm" onChange={(v) => draftTask.set(v)} />
        </View>
        <View class="gap-1">
          <Text class="text-[11.5px] text-muted-foreground">名称（可选）</Text>
          <FieldInput value={draftName()} placeholder={draftTask() || "计划任务"} onChange={(v) => draftName.set(v)} />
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
            <Text class="text-[11.5px] text-muted-foreground">每日本地时刻（HH:MM，逗号分隔多个）</Text>
            <FieldInput value={draftTimes()} monospace placeholder="04:00,12:30" onChange={(v) => draftTimes.set(v)} />
          </View>
        </If>
        <If when={draftKind() !== "daily"}>
          <View class="gap-1">
            <Text class="text-[11.5px] text-muted-foreground">间隔分钟（最小 1）</Text>
            <FieldInput value={draftEvery()} numeric onChange={(v) => draftEvery.set(v)} />
          </View>
        </If>
        <View class="gap-1">
          <Text class="text-[11.5px] text-muted-foreground">任务选项 JSON 对象</Text>
          <FieldInput value={draftOpts()} monospace onChange={(v) => draftOpts.set(v)} />
        </View>
        <SwitchRow label="启用该计划" checked={draftEnabled()} onChange={(v) => draftEnabled.set(v)} />
      </CardPanel>

      <Each of={jobs()} key={(j) => j.id}>
        {(job) => (
          <CardPanel class="p-2.5 gap-1.5">
            <View class="flex-row items-center justify-between">
              <View class="flex-1 min-w-0 gap-0.5">
                <Text class="text-[12.5px] font-medium text-foreground">
                  {job().name || job().id} · {job().enabled ? "已启用" : "已停用"}
                </Text>
                <Text class="text-[11px] font-mono text-muted-foreground">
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
            <Text class="text-[11px] text-muted-foreground">
              下次：{fmtMs(job().next_due_ms)} · 上次：{fmtMs(job().last_run_ms)}
              {job().last_run_id > 0 ? " (run #" + String(job().last_run_id) + ")" : ""}
            </Text>
            <If when={job().last_error.length > 0}>
              <Text class="text-[11px] text-[#B91C1C]">最近错误：{job().last_error}</Text>
            </If>
          </CardPanel>
        )}
      </Each>

      <If when={jobs().length === 0}>
        <Text class="text-[11.5px] text-muted-foreground">
          暂无计划任务（Mock 模式下显示为空；连接后端后点「刷新」）。
        </Text>
      </If>
      <If when={message().length > 0}>
        <Text class="text-[11.5px] text-muted-foreground">{message()}</Text>
      </If>
    </SectionBlock>
  );
}
