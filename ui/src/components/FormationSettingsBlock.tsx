// 战斗任务的共享「编队设置」块：编队方式 + 指定/回退编队 + 回退开关。
// 选项键：formation_mode（'' | specified | smart | auto | builtin）、
//         formation_id（1-9）、formation_fallback_auto、formation_fallback_builtin。

import { signal, Text, View } from "nsh";
import { fetchFormations } from "../api";
import { backendBaseUrl, backendToken, setTaskOption } from "../store";
import type { Formation, OptionDef } from "../types";
import { FieldInput, SelectBox, SettingRow, SwitchRow } from "./ui";

/** 判断任务是否声明了通用编队选项（以选项 schema 为准，不再维护任务 ID 白名单）。 */
export function hasFormationOptions(task: { options?: OptionDef[] }): boolean {
  const opts = task.options ?? [];
  return opts.some((o) => o.key === "formation_mode") && opts.some((o) => o.key === "formation_id");
}

export function isFormationTask(taskId: string): boolean {
  return [
    "farm",
    "flow:farm",
    "interlude",
    "flow:story_push",
    "flow:event_quest",
    "flow:free_clear",
    "flow:grand_duel",
    "flow:ordeal_call",
    "flow:rankup_quest",
    "flow:bond_cycle",
    "flow:weekly_missions",
  ].includes(taskId);
}

export const FORMATION_MODE_CHOICES = [
  { value: "", title: "沿用旧设置" },
  { value: "smart", title: "智能编队（攻略优先）" },
  { value: "specified", title: "直接指定编队" },
  { value: "auto", title: "自动编队" },
  { value: "builtin", title: "游戏内置自动编队" },
];

export function FormationSettingsBlock(props: {
  taskId: string;
  options?: OptionDef[];
  opts: () => Record<string, string>;
  disabled: () => boolean;
}) {
  const formations = signal<Formation[]>([]);
  const loaded = signal(false);
  const loadError = signal("");

  const byKey = (k: string) => props.options?.find((o) => o.key === k);
  const hasOpt = (k: string) => !props.options || Boolean(byKey(k));
  const mode = () => props.opts().formation_mode ?? byKey("formation_mode")?.default ?? "smart";
  const formationId = () => props.opts().formation_id ?? byKey("formation_id")?.default ?? "1";
  const fallbackAuto = () =>
    (props.opts().formation_fallback_auto ?? "false") === "true";
  const fallbackBuiltin = () =>
    (props.opts().formation_fallback_builtin ?? "false") === "true";
  const showFormationId = () => hasOpt("formation_id") && (mode() === "specified" || mode() === "smart");
  const showAutoFallback = () => hasOpt("formation_fallback_auto") && mode() === "smart";
  const showBuiltinFallback = () =>
    hasOpt("formation_fallback_builtin") && (mode() === "smart" || mode() === "auto");
  const hasList = () => formations().length > 0;
  const selectItems = () =>
    formations().map((f) => ({
      value: String(f.slot),
      title: `${f.slot} · ${f.name || `编队 ${f.slot}`}`,
    }));

  void (async () => {
    try {
      const resp = await fetchFormations(
        backendBaseUrl(),
        backendToken() || undefined,
      );
      const list = Array.isArray(resp.formations) ? resp.formations : [];
      const sorted = list
        .filter((f) => Number(f.slot) >= 1 && Number(f.slot) <= 9)
        .sort((a, b) => Number(a.slot) - Number(b.slot));
      formations.set(sorted);
      loadError.set("");
    } catch (e) {
      formations.set([]);
      loadError.set(e instanceof Error ? e.message : String(e));
    } finally {
      loaded.set(true);
    }
  })();

  const idLabel = () =>
    mode() === "specified" ? "指定编队" : "回退指定编队";
  const idSubtitle = () => {
    if (mode() === "specified") {
      return hasList() ? "固定使用该编队（缺从者停机）" : "填写固定编队编号 1-9";
    }
    if (hasList()) return "攻略编队不可用时回退到该编队";
    if (loadError()) return "编队列表不可用，已回退为编号输入";
    return loaded() ? "暂无可用编队列表，可填写编号" : undefined;
  };

  const chainText = () => {
    const m = mode();
    const id = formationId().trim();
    if (m === "") {
      return "沿用旧设置：使用旧「编队编号」或游戏当前编队，不主动改写编队。";
    }
    const parts: string[] = [];
    if (m === "specified") {
      parts.push(id ? `指定编队 ${id}` : "指定编队（未选择）");
    } else if (m === "smart") {
      parts.push("攻略编队");
      if (id) parts.push(`回退编队 ${id}`);
      if (fallbackAuto()) parts.push("自动编队");
      if (fallbackBuiltin()) parts.push("游戏内置自动编队");
    } else if (m === "auto") {
      parts.push("自动编队");
      if (fallbackBuiltin()) parts.push("游戏内置自动编队");
    } else if (m === "builtin") {
      parts.push("游戏内置自动编队（第 10 栏）");
    }
    parts.push("停机告警");
    return `当前有效顺序：${parts.join(" → ")}`;
  };

  return (
    <View class="gap-1.5">
      <SettingRow
        label="编队方式"
        subtitle="按关卡自动准备编队；不再沿用旧「编队编号」"
        tooltip="空=沿用旧逻辑；specified=直接指定编队；smart=攻略编队优先并按开关回退；auto=按库存+攻略自动组队；builtin=第10栏游戏内置自动编队"
        controlWidth="w-[214px]"
      >
        <SelectBox
          testID={`opt-${props.taskId}-formation_mode`}
          accessibilityLabel="编队方式"
          items={FORMATION_MODE_CHOICES}
          value={mode()}
          disabled={props.disabled()}
          onChange={(v) => setTaskOption(props.taskId, "formation_mode", v)}
        />
      </SettingRow>

      <If when={showFormationId()}>
        <SettingRow
          label={idLabel()}
          subtitle={idSubtitle()}
          tooltip="编队槽位号 1-9；指定编队直接使用，智能编队作为攻略编队失败时的回退指定编队"
          controlWidth="w-[214px]"
        >
          <If
            when={hasList()}
            else={
              <FieldInput
                testID={`opt-${props.taskId}-formation_id`}
                accessibilityLabel={idLabel()}
                value={formationId()}
                placeholder="编队编号 1-9"
                numeric
                disabled={props.disabled()}
                onChange={(v) =>
                  setTaskOption(props.taskId, "formation_id", v)
                }
              />
            }
          >
            <SelectBox
              testID={`opt-${props.taskId}-formation_id`}
              accessibilityLabel={idLabel()}
              items={selectItems()}
              value={formationId()}
              placeholder="请选择编队 1-9"
              disabled={props.disabled()}
              onChange={(v) => setTaskOption(props.taskId, "formation_id", v)}
              popupClass="w-[300px]"
            />
          </If>
        </SettingRow>
      </If>

      <If when={showAutoFallback()}>
        <SwitchRow
          testID={`opt-${props.taskId}-formation_fallback_auto`}
          label="回退自动编队"
          subtitle="攻略编队与回退指定编队失败后，尝试按库存自动组队"
          checked={fallbackAuto()}
          disabled={props.disabled()}
          onChange={(checked) =>
            setTaskOption(
              props.taskId,
              "formation_fallback_auto",
              checked ? "true" : "false",
            )
          }
        />
      </If>

      <If when={showBuiltinFallback()}>
        <SwitchRow
          testID={`opt-${props.taskId}-formation_fallback_builtin`}
          label="回退游戏内置自动编队"
          subtitle="前序编队失败后切到第 10 栏执行游戏内自动编成"
          checked={fallbackBuiltin()}
          disabled={props.disabled()}
          onChange={(checked) =>
            setTaskOption(
              props.taskId,
              "formation_fallback_builtin",
              checked ? "true" : "false",
            )
          }
        />
      </If>

      <View class="px-3 py-1.5 rounded-[7px] bg-white/80 dark:bg-white/[0.04] border border-black/[0.04] dark:border-white/[0.06] gap-0.5">
        <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
          编队方式不是「沿用旧设置」时，旧「编队编号」将被忽略。
        </Text>
        <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
          {chainText()}
        </Text>
        <If when={!hasList() && Boolean(loadError())}>
          <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
            未能加载编队列表，已使用编号输入。
          </Text>
        </If>
      </View>
    </View>
  );
}
