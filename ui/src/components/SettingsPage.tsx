import { appInfo, createMotion, Scroll, signal, Text, View } from "nsh";
import {
  applyColorScheme,
  autoConnectLastDevice,
  backendBaseUrl,
  backendMode,
  backendToken,
  captureFrame,
  colorSchemePref,
  gameShortTag,
  isRunning,
  lastDeviceSerial,
  reconnectBackend,
  reloadTemplates,
  resetAllCache,
  serverVersion,
  setAutoConnectLastDevice,
  startTask,
  wsConnectionState,
  wsLastError,
  type ColorSchemePref,
} from "../store";
import { checkAppUpdate } from "../updater";
import { NotifySettings } from "./NotifySettings";
import { SchedulerSettings } from "./SchedulerSettings";
import {
  ActionButton,
  FieldInput,
  SectionBlock,
  SETTING_CARD_CLASS,
  SettingRow,
  StatusBadge,
  SwitchRow,
} from "./ui";

export function SettingsPage() {
  const contentMotion = createMotion({ enter: "fadeIn", duration: 180 });
  const checkingUpdate = signal(false);
  const info = appInfo();
  const appVersionLabel = info.version ? `v${info.version}` : "未知版本";
  const appBuildMeta = [
    info.build !== null ? `Build ${info.build}` : "",
    info.development ? "开发构建" : "正式构建",
  ]
    .filter(Boolean)
    .join(" · ");
  const handleCheckUpdate = async () => {
    if (checkingUpdate()) return;
    checkingUpdate.set(true);
    try {
      await checkAppUpdate({ silent: false });
    } finally {
      checkingUpdate.set(false);
    }
  };
  const schemes: readonly { id: ColorSchemePref; label: string; desc: string }[] = [
    { id: "light", label: "浅色模式（推荐）", desc: "柔纸白底 + 高对比深炭字，减轻散光光晕" },
    { id: "system", label: "跟随系统", desc: "随 Windows 主题自动切换" },
    { id: "dark", label: "深色模式", desc: "备用暗色主题" },
  ];

  return (
    <View
      testID="settings-page"
      class="flex-1 h-full bg-transparent flex-col overflow-hidden"
    >
      <View style={contentMotion.style} class="flex-1 min-h-0 flex-col">
        <View class="px-4 pt-3.5 pb-2.5 border-b border-black/[0.06] dark:border-white/[0.08] gap-1 shrink-0">
          <View class="flex-row items-center gap-2">
            <Text class="text-[16px] leading-[22px] font-semibold text-foreground shrink-0">
              工作台设置
            </Text>
            <StatusBadge
              text={backendMode() === "real" ? "已连接" : "Mock"}
              tone={backendMode() === "real" ? "info" : "warn"}
            />
          </View>
          <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
            界面外观、设备连接、维护工具、通知提醒与定时任务
          </Text>
        </View>

        <Scroll scrollbar={false} class="flex-1" contentClass="px-4 py-3.5 gap-4">
          {/* 外观与护眼设置 */}
          <SectionBlock>
            <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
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
                      class={`justify-start px-3 min-h-[34px] ${
                        active()
                          ? ""
                          : "bg-white/68 dark:bg-white/[0.055] border-black/[0.06] dark:border-white/[0.08]"
                      }`}
                      onPress={() => applyColorScheme(s().id)}
                    />
                  );
                }}
              </Each>
            </View>
          </SectionBlock>

          {/* 调试与维护（原标题栏工具统一收纳） */}
          <SectionBlock>
            <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
              调试与维护
            </Text>
            <SettingRow
              label="保存截图"
              subtitle="立即保存一张当前游戏画面"
            >
              <ActionButton
                testID="quick-screenshot-btn"
                label="截图"
                size="xs"
                variant="secondary"
                disabled={isRunning()}
                onPress={() => {
                  captureFrame(true);
                  void startTask("screenshot");
                }}
              />
            </SettingRow>
            <SettingRow
              label="重载模板"
              subtitle="重新加载识别资源缓存"
            >
              <ActionButton
                testID="quick-reload-btn"
                label="重载模板"
                size="xs"
                variant="secondary"
                disabled={isRunning()}
                onPress={() => reloadTemplates()}
              />
            </SettingRow>
            <SettingRow
              label="本地缓存"
              subtitle="重置面板宽度与各任务表单暂存"
            >
              <ActionButton
                testID="reset-all-cache-btn"
                label="重置全部缓存"
                size="xs"
                variant="outline"
                onPress={() => resetAllCache()}
              />
            </SettingRow>
          </SectionBlock>

          {/* 连接设置 */}
          <SectionBlock>
            <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
              连接设置
            </Text>
            <SwitchRow
              testID="auto-connect-last-device-switch"
              label="启动时自动连接上次设备"
              subtitle={
                lastDeviceSerial()
                  ? `上次设备：${lastDeviceSerial()}（仅在该设备就绪且当前未连接时触发）`
                  : "尚未记录上次连接设备；首次连接成功后自动记住"
              }
              checked={autoConnectLastDevice()}
              onChange={(v) => setAutoConnectLastDevice(v)}
            />
            <View class={`${SETTING_CARD_CLASS} py-3 gap-2.5 rounded-[8px]`}>
              <View class="flex-row items-center justify-between gap-2">
                <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                  当前状态：{wsConnectionState() === "connected" ? "已连接" : wsConnectionState() === "connecting" ? "连接中" : "未连接"}
                </Text>
                <ActionButton
                  testID="backend-reconnect-btn"
                  label="重新连接"
                  size="xs"
                  variant="secondary"
                  onPress={() => reconnectBackend()}
                />
              </View>

              <View class="gap-1">
                <Text class="text-[14px] leading-[20px] font-normal text-foreground">
                  服务地址
                </Text>
                <FieldInput
                  value={backendBaseUrl()}
                  monospace
                  placeholder="http://127.0.0.1:60715"
                  onChange={(v) => backendBaseUrl.set(v)}
                />
              </View>

              <View class="gap-1">
                <Text class="text-[14px] leading-[20px] font-normal text-foreground">
                  访问令牌（可选）
                </Text>
                <FieldInput
                  value={backendToken()}
                  masked
                  monospace
                  placeholder="无密码时留空"
                  onChange={(v) => backendToken.set(v)}
                />
              </View>
              <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                修改地址或令牌后点击「重新连接」生效。
              </Text>
              <If when={Boolean(wsLastError())}>
                <Text class="text-[12px] leading-[16px] font-normal text-destructive">
                  {wsLastError()}
                </Text>
              </If>
            </View>
          </SectionBlock>

          {/* 飞书通知（可插拔渠道） */}
          <NotifySettings />

          {/* 引擎级定时排程 */}
          <SchedulerSettings />

          {/* 关于与更新 */}
          <SectionBlock>
            <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
              关于与更新
            </Text>
            <SettingRow
              label={`NEO · ${gameShortTag()} ${appVersionLabel}`}
              subtitle={appBuildMeta}
            >
              <ActionButton
                testID="check-update-btn"
                label={checkingUpdate() ? "检查中…" : "检查更新"}
                size="xs"
                variant="secondary"
                disabled={checkingUpdate()}
                onPress={() => void handleCheckUpdate()}
              />
            </SettingRow>
            <SettingRow
              label="后端引擎"
              subtitle={
                serverVersion()
                  ? `${serverVersion()!.impl || "automation-server"} · 协议 v${serverVersion()!.protocol}`
                  : backendMode() === "real"
                    ? "尚未获取到引擎版本信息"
                    : "Mock 模式（未连接后端）"
              }
            >
              <Text
                testID="engine-version-text"
                class="text-[12px] leading-[16px] font-normal text-muted-foreground shrink-0"
                style={{ fontVariant: ["tabular-nums"] }}
              >
                {serverVersion()?.version ? `v${serverVersion()!.version}` : "未连接"}
              </Text>
            </SettingRow>
          </SectionBlock>
        </Scroll>
      </View>
    </View>
  );
}
