import { Scroll, Text, View } from "nsh";
import {
  applyColorScheme,
  backendBaseUrl,
  backendMode,
  backendToken,
  colorSchemePref,
  reconnectBackend,
  resetAllCache,
  settingsOpen,
  wsConnectionState,
  wsLastError,
  type ColorSchemePref,
} from "../store";
import { NotifySettings } from "./NotifySettings";
import { SchedulerSettings } from "./SchedulerSettings";
import {
  ActionButton,
  CardPanel,
  CenteredDialog,
  FieldInput,
  StatusBadge,
} from "./ui";

export function SettingsDialog() {
  const schemes: readonly { id: ColorSchemePref; label: string; desc: string }[] = [
    { id: "light", label: "浅色模式（推荐）", desc: "柔纸白底 + 高对比深炭字，减轻散光光晕" },
    { id: "system", label: "跟随系统", desc: "随 Windows 主题自动切换" },
    { id: "dark", label: "深色模式", desc: "备用暗色主题" },
  ];

  return (
    <CenteredDialog
      testID="settings-dialog"
      panelTestID="settings-dialog-panel"
      backdropTestID="settings-backdrop"
      open={settingsOpen()}
      accessibilityLabel="工作台设置"
      onOpenChange={(e) => settingsOpen.set(e.open)}
    >
      <View class="px-4 py-2.5 border-b border-border flex-row items-center justify-between">
        <View class="flex-row items-center gap-2">
          <Text class="text-[15px] font-medium text-foreground">
            工作台设置
          </Text>
          <StatusBadge
            text={backendMode() === "real" ? "实时模式" : "Mock 模式"}
            tone={backendMode() === "real" ? "info" : "warn"}
          />
        </View>
        <ActionButton
          label="关闭"
          size="xs"
          variant="ghost"
          onPress={() => settingsOpen.set(false)}
        />
      </View>

      <Scroll scrollbar={false} class="max-h-[520px]" contentClass="p-3.5 gap-3">
        {/* 外观与散光护眼设置 */}
        <View class="gap-2">
          <Text class="text-[11.5px] font-normal text-muted-foreground">
            界面外观
          </Text>
          <View class="gap-1.5">
            <Each of={schemes} key={(s) => s.id}>
              {(s) => {
                const active = () => colorSchemePref() === s().id;
                return (
                  <ActionButton
                    testID={`theme-${s().id}-btn`}
                    label={`${active() ? "● " : "○ "}${s().label} — ${s().desc}`}
                    size="sm"
                    variant={active() ? "primary" : "outline"}
                    class="justify-start px-3"
                    onPress={() => applyColorScheme(s().id)}
                  />
                );
              }}
            </Each>
          </View>
        </View>

        {/* 后端地址预留配置 */}
        <CardPanel class="p-3 gap-2.5 bg-background">
          <View class="flex-row items-center justify-between">
            <Text class="text-[11.5px] font-normal text-muted-foreground">
              后端服务 / WebSocket 主通道
            </Text>
            <View class="flex-row items-center gap-1.5">
              <Text class="text-[11.5px] font-normal text-muted-foreground">
                {wsConnectionState()}
              </Text>
              <ActionButton
                testID="backend-reconnect-btn"
                label="重新连接"
                size="xs"
                variant="outline"
                onPress={() => reconnectBackend()}
              />
            </View>
          </View>

          <View class="gap-1">
            <Text class="text-[12.5px] font-normal text-foreground">
              服务地址（默认 60715，开发端口 60716）
            </Text>
            <FieldInput
              value={backendBaseUrl()}
              monospace
              placeholder="http://127.0.0.1:60715"
              onChange={(v) => backendBaseUrl.set(v)}
            />
          </View>

          <View class="gap-1">
            <Text class="text-[12.5px] font-normal text-foreground">
              鉴权令牌 X-Api-Token（可选）
            </Text>
            <FieldInput
              value={backendToken()}
              masked
              monospace
              placeholder="后端未传 -token 时留空"
              onChange={(v) => backendToken.set(v)}
            />
          </View>
          <Text class="text-[11px] font-normal text-muted-foreground">
            修改后点「重新连接」；WebSocket 不可用时命令回退 REST。
          </Text>
          <If when={Boolean(wsLastError())}>
            <Text class="text-[11px] font-normal text-destructive">
              {wsLastError()}
            </Text>
          </If>
        </CardPanel>

        {/* 飞书通知（可插拔渠道） */}
        <NotifySettings />

        {/* 引擎级定时排程 */}
        <SchedulerSettings />

        {/* 本地缓存管理 */}
        <View class="flex-row items-center justify-between pt-2 border-t border-border">
          <Text class="text-[12.5px] text-muted-foreground">
            重置面板宽度与各任务表单暂存
          </Text>
          <ActionButton
            testID="reset-all-cache-btn"
            label="重置全部缓存"
            size="xs"
            variant="outline"
            onPress={() => resetAllCache()}
          />
        </View>
      </Scroll>
    </CenteredDialog>
  );
}
