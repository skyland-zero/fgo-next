// 通用任务选项控件：文本/数字/开关/下拉/多行文本；供任务工作台与定时排程复用。
import { Text, View } from "nsh";
import {
  BATTLE_PROFILE_LABELS,
  PRESET_LABELS,
  STRATEGY_LABELS,
} from "../mockData";
import { setTaskOption } from "../store";
import type { OptionDef } from "../types";
import {
  FieldInput,
  SelectBox,
  SETTING_CARD_CLASS,
  SettingRow,
  SwitchRow,
} from "./ui";

const CHOICE_TITLES_BY_VALUE: Record<string, Record<string, string>> = {
  strategy: STRATEGY_LABELS,
  battle_profile: BATTLE_PROFILE_LABELS,
  preset: PRESET_LABELS,
};

export function OptionField(props: {
  taskId: string;
  opt: OptionDef;
  value: string;
  disabled?: boolean;
  label?: string;
  subtitle?: string;
  placeholder?: string;
  controlWidth?: string;
  onChange?: (value: string) => void;
}) {
  const { taskId, opt } = props;
  const displayLabel = props.label ?? opt.label;
  const tip = opt.help || undefined;
  const emit = (v: string) => {
    if (props.onChange) props.onChange(v);
    else setTaskOption(taskId, opt.key, v);
  };

  if (opt.type === "bool") {
    return (
      <SwitchRow
        testID={`opt-${taskId}-${opt.key}`}
        label={displayLabel}
        subtitle={props.subtitle ?? tip}
        tooltip={tip}
        checked={props.value === "true" || props.value === "1"}
        disabled={props.disabled}
        onChange={(checked) => emit(checked ? "true" : "false")}
      />
    );
  }

  if (opt.type === "select" && opt.choices && opt.choices.length > 0) {
    const items = opt.choices.map((c, i) => {
      let title = opt.choice_titles?.[i] ?? (c === "" ? "(默认 / 空)" : c);
      if (!opt.choice_titles || opt.choice_titles.length === 0) {
        const byKey = CHOICE_TITLES_BY_VALUE[opt.key]?.[c];
        if (byKey) title = byKey;
        else if (taskId === "flow:mail" && opt.key === "mode") {
          title = c === "stack" ? "按堆叠上限领取" : "一键全部领取";
        }
      }
      return { value: c, title };
    });

    return (
      <SettingRow
        label={displayLabel}
        subtitle={props.subtitle ?? tip}
        tooltip={tip}
        controlWidth={props.controlWidth ?? "w-[192px]"}
      >
        <SelectBox
          testID={`opt-${taskId}-${opt.key}`}
          accessibilityLabel={displayLabel}
          items={items}
          value={props.value}
          disabled={props.disabled}
          onChange={(v) => emit(v)}
        />
      </SettingRow>
    );
  }

  if (opt.type === "textarea") {
    return (
      <View tooltip={tip} class={`gap-1.5 ${SETTING_CARD_CLASS} py-2`}>
        <View class="flex-row items-baseline justify-between gap-2">
          <Text class="text-[14px] leading-[20px] font-normal text-foreground">
            {displayLabel}
          </Text>
          <If when={Boolean(props.subtitle)}>
            <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
              {props.subtitle}
            </Text>
          </If>
        </View>
        <FieldInput
          testID={`opt-${taskId}-${opt.key}`}
          accessibilityLabel={displayLabel}
          value={props.value}
          multiline
          monospace
          placeholder={props.placeholder ?? (opt.default ? `默认 ${opt.default}` : "留空使用默认")}
          disabled={props.disabled}
          onChange={(v) => emit(v)}
        />
        <If when={Boolean(opt.help)}>
          <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
            {opt.help}
          </Text>
        </If>
      </View>
    );
  }

  return (
    <SettingRow
      label={displayLabel}
      subtitle={props.subtitle ?? tip}
      tooltip={tip}
      controlWidth={
        props.controlWidth ?? (opt.type === "number" ? "w-[96px]" : "w-[172px]")
      }
    >
      <FieldInput
        testID={`opt-${taskId}-${opt.key}`}
        accessibilityLabel={displayLabel}
        value={props.value}
        numeric={opt.type === "number"}
        monospace={
          opt.key === "support" ||
          opt.key === "plan" ||
          opt.key === "config"
        }
        placeholder={props.placeholder ?? (opt.default ? `默认 ${opt.default}` : "留空使用默认")}
        disabled={props.disabled}
        onChange={(v) => emit(v)}
      />
    </SettingRow>
  );
}
