// 战斗任务的共享「编队设置」块：编队方式 + 指定/回退编队 + 回退开关。
// 选项键：formation_mode（'' | specified | smart | auto | builtin）、
//         formation_id（1-9）、formation_fallback_auto、formation_fallback_builtin。

import { signal, Text, View } from "nsh";
import { Button, Collapsible } from "nsh/base";
import { fetchFormations } from "../api";
import { backendBaseUrl, backendToken, setTaskOption } from "../store";
import type { Formation, OptionDef } from "../types";
import { CompactNumberInput, GROUP_CARD_CLASS, MiniSwitch, SelectBox } from "./ui";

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
  const fallbackOpen = signal(false);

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

  const fallbackSummary = () => {
    const parts: string[] = [];
    if (showAutoFallback() && fallbackAuto()) parts.push("自动");
    if (showBuiltinFallback() && fallbackBuiltin()) parts.push("内置");
    return parts.length > 0 ? parts.join(" + ") : "无";
  };

  return (
    <View class={`${GROUP_CARD_CLASS} px-3.5 py-2.5 gap-2`}>
      <View class="flex-row items-center justify-between gap-2 flex-wrap">
        <Text class="text-[13px] leading-[18px] font-medium text-foreground shrink-0">
          编队方式
        </Text>
        <View class="flex-row items-center gap-1.5 flex-wrap justify-end">
          <SelectBox
            testID={`opt-${props.taskId}-formation_mode`}
            accessibilityLabel="编队方式"
            items={FORMATION_MODE_CHOICES}
            value={mode()}
            disabled={props.disabled()}
            triggerClass="w-[186px] h-[30px]"
            popupClass="w-[224px]"
            onChange={(v) => setTaskOption(props.taskId, "formation_mode", v)}
          />
          <If when={showFormationId() && mode() === "specified"}>
            <If
              when={hasList()}
              else={
                <View class="w-[96px]">
                  <CompactNumberInput
                    testID={`opt-${props.taskId}-formation_id`}
                    accessibilityLabel={idLabel()}
                    value={formationId()}
                    min={1}
                    max={9}
                    step={1}
                    placeholder="1-9"
                    disabled={props.disabled()}
                    onChange={(v) => setTaskOption(props.taskId, "formation_id", v)}
                  />
                </View>
              }
            >
              <SelectBox
                testID={`opt-${props.taskId}-formation_id`}
                accessibilityLabel={idLabel()}
                items={selectItems()}
                value={formationId()}
                placeholder="选择编队"
                disabled={props.disabled()}
                triggerClass="w-[208px] h-[30px]"
                popupClass="w-[260px]"
                onChange={(v) => setTaskOption(props.taskId, "formation_id", v)}
              />
            </If>
          </If>
        </View>
      </View>

      <If when={showFormationId() && mode() === "smart"}>
        <View
          tooltip="智能编队会优先按当前关卡匹配攻略阵容；找不到攻略或缺从者不可用时，才回退使用这里选中的编队"
          class="flex-row items-center justify-between gap-2 pl-2"
        >
          <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">
            攻略不可用时回退
          </Text>
          <If
            when={hasList()}
            else={
              <View class="w-[96px]">
                <CompactNumberInput
                  testID={`opt-${props.taskId}-formation_id`}
                  accessibilityLabel={idLabel()}
                  value={formationId()}
                  min={1}
                  max={9}
                  step={1}
                  placeholder="1-9"
                  disabled={props.disabled()}
                  onChange={(v) => setTaskOption(props.taskId, "formation_id", v)}
                />
              </View>
            }
          >
            <SelectBox
              testID={`opt-${props.taskId}-formation_id`}
              accessibilityLabel={idLabel()}
              items={selectItems()}
              value={formationId()}
              placeholder="选择回退编队"
              disabled={props.disabled()}
              triggerClass="w-[208px] h-[30px]"
              popupClass="w-[260px]"
              onChange={(v) => setTaskOption(props.taskId, "formation_id", v)}
            />
          </If>
        </View>
      </If>

      <If when={showAutoFallback() || showBuiltinFallback()}>
        <Collapsible
          open={fallbackOpen()}
          reveal
          class="pl-1"
          content={
            <View class="mt-1.5 px-3 py-2 rounded-[8px] bg-black/[0.02] dark:bg-white/[0.03] border border-black/[0.05] dark:border-white/[0.07] gap-2">
              <If when={showAutoFallback()}>
                <View class="flex-row items-center justify-between gap-2">
                  <Text class="text-[12px] leading-[16px] text-foreground">
                    回退自动编队（按库存组队）
                  </Text>
                  <MiniSwitch
                    testID={`opt-${props.taskId}-formation_fallback_auto`}
                    label="回退自动编队"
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
                </View>
              </If>
              <If when={showBuiltinFallback()}>
                <View class="flex-row items-center justify-between gap-2">
                  <Text class="text-[12px] leading-[16px] text-foreground">
                    回退游戏内置自动编队（第 10 栏）
                  </Text>
                  <MiniSwitch
                    testID={`opt-${props.taskId}-formation_fallback_builtin`}
                    label="回退游戏内置自动编队"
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
                </View>
              </If>
              <Text class="pt-1 border-t border-black/[0.05] dark:border-white/[0.07] text-[11px] leading-[15px] text-muted-foreground">
                {chainText()}
              </Text>
            </View>
          }
        >
          <Button
            accessibilityLabel="展开或收起编队回退设置"
            accessibilityState={{ expanded: fallbackOpen() }}
            onPress={() => fallbackOpen.update((v) => !v)}
            class="self-start flex-row items-center gap-1 px-1.5 py-0.5 rounded-[5px] hover:bg-black/[0.04] dark:hover:bg-white/[0.06] transition-colors"
          >
            <Text class="text-[12px] leading-[16px] text-muted-foreground">
              {mode() === "smart"
                ? `更多回退：${fallbackSummary()}`
                : `失败回退：${fallbackSummary()}`}
            </Text>
            <Text
              class={`text-[11px] leading-[14px] text-muted-foreground transition-transform duration-150 ${
                fallbackOpen() ? "rotate-90" : "rotate-0"
              }`}
            >
              ▸
            </Text>
          </Button>
        </Collapsible>
      </If>

      <If when={!hasList() && Boolean(loadError())}>
        <Text class="text-[11px] leading-[14px] text-muted-foreground">
          未能加载编队列表，已回退为编号输入。
        </Text>
      </If>
      <If when={!loaded()}>
        <Text class="text-[11px] leading-[14px] text-muted-foreground">
          正在加载编队列表…
        </Text>
      </If>
      <If when={Boolean(idSubtitle()) && mode() === "specified" && !hasList()}>
        <Text class="text-[11px] leading-[14px] text-muted-foreground">
          {idSubtitle()}
        </Text>
      </If>
    </View>
  );
}
