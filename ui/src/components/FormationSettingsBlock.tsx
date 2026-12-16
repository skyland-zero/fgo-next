// 战斗任务的共享「编队设置」块：编队方式 + 指定/回退编队（1-9）。
// 选项键：formation_mode（'' | specified | auto | smart）与 formation_id（String(slot)）。

import { signal, Text, View } from "nsh";
import { fetchFormations } from "../api";
import { backendBaseUrl, backendToken, setTaskOption } from "../store";
import type { Formation } from "../types";
import { FieldInput, SelectBox, SettingRow } from "./ui";

const FORMATION_TASK_IDS = [
  "farm",
  "interlude",
  "story-push",
  "free-quest",
  "daily",
];

export function isFormationTask(taskId: string): boolean {
  return FORMATION_TASK_IDS.includes(taskId);
}

export const FORMATION_MODE_CHOICES = [
  { value: "", title: "沿用旧设置" },
  { value: "specified", title: "指定编队" },
  { value: "auto", title: "自动编队" },
  { value: "smart", title: "智能编队（攻略编队优先）" },
];

export function FormationSettingsBlock(props: {
  taskId: string;
  opts: () => Record<string, string>;
  disabled: () => boolean;
}) {
  const formations = signal<Formation[]>([]);
  const loaded = signal(false);
  const loadError = signal("");

  const mode = () => props.opts().formation_mode ?? "";
  const formationId = () => props.opts().formation_id ?? "";
  const showFormationId = () => mode() === "specified" || mode() === "smart";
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

  const idSubtitle = () => {
    if (hasList()) return "选择 1-9 号编队";
    if (loadError()) return "编队列表不可用，已回退为编号输入";
    return loaded() ? "暂无可用编队列表，可填写编号" : undefined;
  };

  return (
    <View class="gap-1.5">
      <SettingRow
        label="编队方式"
        subtitle="覆盖旧「编队编号」的编队选择方式"
        tooltip="沿用旧设置时使用旧编队编号；选择指定/自动/智能编队后旧编队编号被忽略"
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
          label="指定编队/回退编队"
          subtitle={idSubtitle()}
          tooltip="指定编队直接使用该编队；智能编队优先使用攻略编队，缺失对应从者时回退到该指定编队"
          controlWidth="w-[214px]"
        >
          <If
            when={hasList()}
            else={
              <FieldInput
                testID={`opt-${props.taskId}-formation_id`}
                accessibilityLabel="指定编队/回退编队"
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
              accessibilityLabel="指定编队/回退编队"
              items={selectItems()}
              value={formationId()}
              placeholder="请选择编队 1-9"
              disabled={props.disabled()}
              onChange={(v) => setTaskOption(props.taskId, "formation_id", v)}
            />
          </If>
        </SettingRow>
      </If>

      <View class="px-3 py-1.5 rounded-[7px] bg-white/80 dark:bg-white/[0.04] border border-black/[0.04] dark:border-white/[0.06] gap-0.5">
        <Text class="text-[11px] font-normal text-muted-foreground leading-[1.5]">
          编队方式不是「沿用旧设置」时，旧「编队编号」将被忽略。
        </Text>
        <Text class="text-[11px] font-normal text-muted-foreground leading-[1.5]">
          智能编队回退顺序：攻略编队 → 指定编队 → 自动编队 → 停告警。
        </Text>
        <If when={!hasList() && Boolean(loadError())}>
          <Text class="text-[10.5px] font-normal text-muted-foreground">
            未能加载编队列表，已使用编号输入。
          </Text>
        </If>
      </View>
    </View>
  );
}
