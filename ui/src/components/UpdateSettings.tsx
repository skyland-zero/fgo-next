import { appInfo, createMotion, effect, Text, View } from "nsh";
import { Progress } from "nsh/base";
import {
  activePage,
  gameShortTag,
  serverVersion,
} from "../store";
import {
  applyAppUpdate,
  cancelAppUpdateDownload,
  checkAppUpdate,
  refreshUpdateStatus,
  updateApplying,
  updateChecking,
  updateStatus,
} from "../updater";
import { ActionButton, SectionBlock, SETTING_CARD_CLASS, SettingRow, StatusBadge } from "./ui";
import type { BadgeTone } from "./ui";

function fmtMb(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return "0 MB";
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

export function UpdateSettings() {
  const _motion = createMotion({ enter: "fadeIn", duration: 180 });
  const info = appInfo();
  const appVersionLabel = info.version ? `v${info.version}` : "未知版本";
  const appBuildMeta = [
    info.build !== null ? `Build ${info.build}` : "",
    info.development ? "开发构建" : "正式构建",
  ]
    .filter(Boolean)
    .join(" · ");

  let wasOpen = false;
  effect(() => {
    const open = activePage() === "settings";
    if (open && !wasOpen) void refreshUpdateStatus();
    wasOpen = open;
  });

  const st = () => updateStatus();
  const installedVersion = () => {
    const s = st();
    if (s?.current_version) return s.current_version;
    return serverVersion()?.version || info.version || "未知";
  };
  const installedBuild = () => {
    const s = st();
    if (s && s.current_build > 0) return s.current_build;
    return serverVersion()?.build ?? 0;
  };
  const stateLabel = () => {
    const s = st();
    if (!s) return "尚未检查更新";
    switch (s.state) {
      case "checking":
        return "正在检查更新…";
      case "up_to_date":
        return `已是最新版本（v${s.current_version}）`;
      case "available":
        return `发现新版本 v${s.version}${s.is_delta ? "（增量包）" : "（完整包）"}`;
      case "downloading": {
        const pct =
          s.progress.total > 0
            ? Math.min(100, Math.round((s.progress.received / s.progress.total) * 100))
            : 0;
        return `正在下载 v${s.version}：${pct}%（${fmtMb(s.progress.received)} / ${fmtMb(s.progress.total)}）`;
      }
      case "ready":
        return `v${s.version} 已下载并校验完成，可以安装并重启`;
      case "applying":
        return `正在应用 v${s.version} 并重启应用…`;
      case "error":
        return s.error ? `更新失败：${s.error}` : "更新失败";
      default:
        return s.installed
          ? `当前版本 v${s.current_version}，可检查更新`
          : "当前为开发/非安装版，应用内更新不可用";
    }
  };
  const stateBadge = (): { text: string; tone: BadgeTone } => {
    const s = st();
    if (!s) return { text: "未知", tone: "neutral" };
    switch (s.state) {
      case "checking":
        return { text: "检查中", tone: "info" };
      case "up_to_date":
        return { text: "最新", tone: "ok" };
      case "available":
        return { text: "可更新", tone: "warn" };
      case "downloading":
        return { text: "下载中", tone: "info" };
      case "ready":
        return { text: "待安装", tone: "warn" };
      case "applying":
        return { text: "应用中", tone: "info" };
      case "error":
        return { text: "失败", tone: "error" };
      default:
        return s.installed
          ? { text: "待检查", tone: "neutral" }
          : { text: "开发态", tone: "neutral" };
    }
  };
  const progressPct = () => {
    const s = st();
    if (!s || s.progress.total <= 0) return 0;
    return Math.min(100, (s.progress.received / s.progress.total) * 100);
  };
  const notesText = () => {
    const s = st();
    if (!s || !s.version || !s.notes) return "";
    if (
      s.state !== "available" &&
      s.state !== "downloading" &&
      s.state !== "ready" &&
      s.state !== "error"
    ) {
      return "";
    }
    return s.notes.trim().replace(/\s*\r?\n+\s*/g, " · ");
  };
  const canCheck = () =>
    !updateChecking() &&
    !updateApplying() &&
    st()?.state !== "downloading" &&
    st()?.state !== "applying";
  const canDownload = () => {
    const s = st();
    return !!s && s.installed && s.can_update && s.state === "available" && !updateApplying();
  };
  const canRetry = () => {
    const s = st();
    return (
      !!s &&
      s.installed &&
      s.can_update &&
      s.state === "error" &&
      !!s.version &&
      !updateApplying()
    );
  };
  const canInstall = () => {
    const s = st();
    return !!s && s.can_update && s.state === "ready" && !updateApplying();
  };
  const downloading = () => st()?.state === "downloading";

  const hintText = () => {
    const s = st();
    if (!s) return "点击“检查更新”获取签名清单并校验最新版本。";
    if (!s.installed) {
      return "未在安装目录找到 version.json：开发环境不支持应用内更新，请通过正式安装包运行。";
    }
    if (!s.can_update) {
      return "缺少 bin/automation-updater.exe 更新助手，无法应用内更新；请重新运行安装包修复。";
    }
    if (s.last_update_ok === false && s.last_update_error) {
      return `上次更新未完成：${s.last_update_error}`;
    }
    if (s.state === "downloading") {
      return "下载支持断点续传，取消后保留已下载部分，下次继续。";
    }
    if (s.state === "ready") {
      return "点击“安装并重启”后应用会退出，更新助手会备份旧文件、原子替换并自动重启。";
    }
    if (s.state === "available") {
      return "下载完成后会自动校验 SHA-256 与包内文件哈希，再交由更新助手应用。";
    }
    return "更新包使用 Ed25519 签名清单校验来源，替换失败会自动回滚。";
  };

  return (
    <SectionBlock>
      <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">关于与更新</Text>
      <SettingRow
        label={`NEO · ${gameShortTag()} ${appVersionLabel}`}
        subtitle={appBuildMeta}
      >
        <ActionButton
          testID="check-update-btn"
          label={updateChecking() ? "检查中…" : "检查更新"}
          size="xs"
          variant="secondary"
          disabled={!canCheck()}
          onPress={() => void checkAppUpdate({ silent: false })}
        />
      </SettingRow>
      <SettingRow
        label="后端引擎"
        subtitle={
          serverVersion()
            ? `${serverVersion()!.impl || "automation-server"} · 协议 v${serverVersion()!.protocol}`
            : installedVersion() !== "未知"
              ? `已安装版本 v${installedVersion()}`
              : "尚未获取到引擎版本信息"
        }
      >
        <Text
          testID="engine-version-text"
          class="text-[12px] leading-[16px] font-normal text-muted-foreground shrink-0"
          style={{ fontVariant: ["tabular-nums"] }}
        >
          {installedVersion() !== "未知"
            ? `v${installedVersion()}${installedBuild() > 0 ? ` (${installedBuild()})` : ""}`
            : "未连接"}
        </Text>
      </SettingRow>

      <View class={`${SETTING_CARD_CLASS} py-3 gap-2.5`}>
        <View class="flex-row items-center justify-between gap-2">
          <View class="flex-1 min-w-0 gap-0.5">
            <Text class="text-[13px] leading-[18px] font-medium text-foreground">应用内更新</Text>
            <Text
              testID="update-state-text"
              class="text-[12px] leading-[16px] font-normal text-muted-foreground"
            >
              {stateLabel()}
            </Text>
          </View>
          <StatusBadge text={stateBadge().text} tone={stateBadge().tone} />
        </View>

        <If when={downloading()}>
          <Progress
            value={progressPct()}
            class="w-full"
            trackClass="h-1.5 w-full rounded-full bg-black/[0.06] dark:bg-white/[0.1]"
            indicatorClass="h-full rounded-full bg-primary"
          />
        </If>

        <If when={Boolean(notesText())}>
          <View class="rounded-[6px] bg-black/[0.03] dark:bg-white/[0.04] px-2.5 py-2">
            <Text class="text-[12px] leading-[18px] font-normal text-muted-foreground">
              {notesText()}
            </Text>
          </View>
        </If>

        <View class="flex-row items-center gap-2 flex-wrap">
          <If when={canDownload()}>
            <ActionButton
              testID="update-download-btn"
              label="下载并安装"
              size="xs"
              variant="primary"
              disabled={updateApplying()}
              onPress={() => void applyAppUpdate()}
            />
          </If>
          <If when={canInstall()}>
            <ActionButton
              testID="update-install-btn"
              label="安装并重启"
              size="xs"
              variant="primary"
              disabled={updateApplying()}
              onPress={() => void applyAppUpdate()}
            />
          </If>
          <If when={canRetry()}>
            <ActionButton
              testID="update-retry-btn"
              label="重试下载"
              size="xs"
              variant="primary"
              disabled={updateApplying()}
              onPress={() => void applyAppUpdate()}
            />
          </If>
          <If when={downloading()}>
            <ActionButton
              testID="update-cancel-btn"
              label="取消下载"
              size="xs"
              variant="outline"
              onPress={() => void cancelAppUpdateDownload()}
            />
          </If>
        </View>

        <Text class="text-[11px] leading-[16px] font-normal text-muted-foreground">
          {hintText()}
        </Text>
      </View>
    </SectionBlock>
  );
}
