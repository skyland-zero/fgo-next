import { Clipboard, computed, setColorScheme, signal, Storage } from "nsh";
import { AlertDialog } from "nsh/base";
import { isAvailable as desktopAvailable } from "nsh/desktop";
import { spawn as spawnProcess, type ChildProcess, type ExitResult } from "process";
import {
  DEFAULT_BASE_URL,
  connectDevice as apiConnectDevice,
  fetchDevices as apiFetchDevices,
  fetchGameMeta,
  fetchNotifyConfig,
  fetchPerf as apiFetchPerf,
  fetchPerfHistory as apiFetchPerfHistory,
  fetchPerfRuns as apiFetchPerfRuns,
  fetchScreenshotInfo,
  fetchServantCatalog,
  fetchStatus as apiFetchStatus,
  fetchTasks as apiFetchTasks,
  fetchUiSettings,
  fetchVersion as apiFetchVersion,
  reloadTemplates as apiReloadTemplates,
  saveUiSettings,
  screenshotUrl,
  startTask as apiStartTask,
  stopTask as apiStopTask,
} from "./api";
import {
  buildMockScene,
  DEFAULT_ACCOUNT_PROFILE,
  formatChoiceTitle,
  formatOptionHelp,
  formatOptionLabel,
  formatTaskDescription,
  formatTaskDisplayName,
  formatTaskGroup,
  formatTaskHint,
  GROUP_ORDER,
  MOCK_DEVICES,
  MOCK_TASKS,
  sortTasksForNav,
  type AccountProfile,
  type MockScene,
  type MockTaskMeta,
} from "./mockData";
import type {
  DeviceInfo,
  GameMeta,
  ServerEvent,
  NotifyConfig,
  NotifyRegisterBegin,
  NotifyStatus,
  PerfHistory,
  PerfRunSummary,
  PerfSample,
  PerfSnapshot,
  PerfStats,
  Status,
  TaskDef,
  UiSettings,
  VersionInfo,
  WsEventMessage,
  WsServerMessage,
} from "./types";
import { UiSocket, UiSocketCommandError, type UiSocketState } from "./ws";
import { pushToast } from "./toast";

export interface LogEntry {
  id: number;
  /** 服务端日志事件 id（用于补发/实时去重与排序）；本地 UI 日志为 undefined。 */
  seq?: number;
  time: string;
  level: "info" | "warn" | "error";
  message: string;
}

export type NavPage = "home" | "task" | "formation" | "gallery" | "perf" | "settings";
export type ColorSchemePref = "light" | "dark" | "system";
export type TaskFilterMode = "all" | "ready";
export type GroupFilterMode = "all" | "战斗周回" | "日常任务" | "强化整备" | "盘点工具";

const LOG_LIMIT = 300;
const STORAGE_OPTS_KEY = "automation_mock_task_opts_v1";
const STORAGE_PREFS_KEY = "automation_ui_prefs_v9";
const STORAGE_PROFILE_KEY = "automation_account_profile_v1";
const STORAGE_NOTIFY_KEY = "automation_notify_draft_v1";
const RECENT_QUESTS_KEY = "automation.recent_quests.v1";
const MAX_RECENT_QUESTS = 6;
const LEGACY_STORAGE_KEYS: Record<string, string> = {
  [STORAGE_OPTS_KEY]: "fgo_next_mock_task_opts_v1",
  [STORAGE_PREFS_KEY]: "fgo_next_ui_prefs_v8",
  [STORAGE_PROFILE_KEY]: "fgo_next_account_profile_v1",
  [STORAGE_NOTIFY_KEY]: "fgo_next_notify_draft_v1",
};

function nowTimeStr(): string {
  const d = new Date();
  const p = (n: number) => String(n).padStart(2, "0");
  return `${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
}

function buildDefaultCollapsedGroups(): Record<string, boolean> {
  const out: Record<string, boolean> = {};
  for (const g of GROUP_ORDER) {
    out[g] = true;
  }
  return out;
}

function defaultsForTask(t: Pick<MockTaskMeta, "options">): Record<string, string> {
  const opts: Record<string, string> = {};
  for (const o of t.options ?? []) {
    opts[o.key] = o.default ?? "";
  }
  return opts;
}

function buildDefaultOptsMap(): Record<string, Record<string, string>> {
  const map: Record<string, Record<string, string>> = {};
  for (const t of MOCK_TASKS) {
    map[t.id] = defaultsForTask(t);
  }
  return map;
}

/** 用任务 schema 对齐选项缓存：新增选项补默认值、已删除选项清理，同时保留用户已有值。 */
function syncTaskOptsWithDefs(taskList: MockTaskMeta[]): void {
  const prev = taskOptsMap();
  const next: Record<string, Record<string, string>> = {};
  for (const t of taskList) {
    const defaults = defaultsForTask(t);
    const existing = prev[t.id] ?? {};
    const merged: Record<string, string> = {};
    for (const key of Object.keys(defaults)) {
      merged[key] = Object.prototype.hasOwnProperty.call(existing, key)
        ? existing[key]
        : defaults[key];
    }
    next[t.id] = merged;
  }
  if (JSON.stringify(prev) !== JSON.stringify(next)) {
    taskOptsMap.set(next);
    saveOptsNow();
  }
}

async function safeStorageGet(key: string): Promise<string | null> {
  try {
    return await Storage.getItem(key);
  } catch {
    return null;
  }
}

async function safeStorageSet(key: string, value: string): Promise<void> {
  try {
    await Storage.setItem(key, value);
  } catch {
    // 无持久化能力或测试环境静默忽略。
  }
}

export interface HomeFavoriteCard {
  /** "servant"（默认，兼容旧设置）| "equip" */
  kind?: "servant" | "equip";
  id: string;
  stage?: string;
  rarity?: number;
  name?: string;
  /** 礼装扩展包 local_size，用作 URL 缓存版本避免切换/升级扩展包后命中旧图缓存。 */
  v?: number;
}

export interface PersistedPrefs {
  baseUrl: string;
  token: string;
  colorScheme: ColorSchemePref;
  selectedTaskId: string;
  sidebarWidth: number;
  monitorWidth: number;
  previewHeight: number;
  autoConnectLastDevice: boolean;
  lastDeviceSerial: string;
  /** 仅用于编队/图鉴界面展示的从者卡面阶段偏好（servantId -> stageStem，不修改 formations.json）。 */
  servantCardStages?: Record<string, string>;
  /** 首页 Hero 渐变融边背景卡面（纯 UI 展示）。 */
  homeFavoriteCard?: HomeFavoriteCard | null;
}

export interface RecentQuestEntry {
  war_id: number;
  war_name: string;
  spot_id: number;
  spot_name: string;
  quest_id: number;
  quest_name: string;
  consume: number;
}

export const recentQuests = signal<RecentQuestEntry[]>([]);

/**
 * 仅在 UI 导航菜单 / 下拉列表中隐藏的旧版或调试任务 ID（Zig 后端与 tasks() 仍保留注册，
 * 供 MCP / 调试回退、运行中任务及历史排程/选项解析使用）：
 * - "farm": 原生 Zig 版自动刷本；已被新版 TS 外层编排 "flow:farm"（「常用 → 自动刷本」）取代。
 * - "flow:spike_demo": 流程调试示例；仅作自检演示，不放进默认侧边栏。
 */
export const HIDDEN_MENU_TASK_IDS = new Set<string>(["farm", "flow:spike_demo"]);

const DEFAULT_PREFS: PersistedPrefs = {
  baseUrl: DEFAULT_BASE_URL,
  token: "",
  colorScheme: "light",
  selectedTaskId: "flow:farm",
  sidebarWidth: 154,
  monitorWidth: 296,
  previewHeight: 194,
  autoConnectLastDevice: true,
  lastDeviceSerial: "",
  servantCardStages: {},
  homeFavoriteCard: null,
};

// ---------------------------------------------------------------------------
// 全局响应式状态（Mock 驱动，不连真实后端）
// ---------------------------------------------------------------------------

export const backendBaseUrl = signal<string>(DEFAULT_PREFS.baseUrl);
export const backendToken = signal<string>(DEFAULT_PREFS.token);
export const colorSchemePref = signal<ColorSchemePref>(DEFAULT_PREFS.colorScheme);
export const autoConnectLastDevice = signal<boolean>(DEFAULT_PREFS.autoConnectLastDevice);
export const lastDeviceSerial = signal<string>(DEFAULT_PREFS.lastDeviceSerial);
export const servantCardStages = signal<Record<string, string>>({});
export const homeFavoriteCard = signal<HomeFavoriteCard | null>(null);

/** 主通道模式：默认 Mock（无后端/测试环境），WebSocket 连接成功后切入 real。 */
export type BackendMode = "mock" | "real";
export const backendMode = signal<BackendMode>("mock");
export const wsConnectionState = signal<UiSocketState>("idle");
export const wsLastError = signal<string>("");
export const serverVersion = signal<VersionInfo | null>(null);

export const devices = signal<DeviceInfo[]>(MOCK_DEVICES.map((d) => ({ ...d })));
export const tasks = signal<MockTaskMeta[]>(MOCK_TASKS);
export const activePage = signal<NavPage>("home");
export const selectedTaskId = signal<string>(DEFAULT_PREFS.selectedTaskId);
export const accountProfile = signal<AccountProfile>({
  ...DEFAULT_ACCOUNT_PROFILE,
});
export const uidMasked = signal<boolean>(true);
export const todayRuns = signal<number>(12);

/** 真实模式下图鉴已拥有计数（接 /api/catalog/servants 的 owned 标记）；Mock 时为 null。 */
export const catalogOwned = signal<{ owned: number; total: number } | null>(null);
let catalogOwnedLoading = false;
export function refreshCatalogOwned(): void {
  if (catalogOwnedLoading) return;
  catalogOwnedLoading = true;
  fetchServantCatalog(backendBaseUrl(), backendToken() || undefined)
    .then((list) => {
      if (Array.isArray(list)) {
        catalogOwned.set({ owned: list.filter((s) => s.owned).length, total: list.length });
      }
    })
    .catch(() => {})
    .finally(() => { catalogOwnedLoading = false; });
}
export const lastTaskSummary = signal<string>("上次：自动刷本 · 已完成");
export const taskFilter = signal<TaskFilterMode>("all");
export const groupFilter = signal<GroupFilterMode>("all");
export const searchQuery = signal<string>("");
export const collapsedGroups = signal<Record<string, boolean>>(
  buildDefaultCollapsedGroups(),
);
export const sidebarCollapsed = signal<boolean>(false);

export const sidebarWidth = signal<number>(DEFAULT_PREFS.sidebarWidth);
export const monitorWidth = signal<number>(DEFAULT_PREFS.monitorWidth);
export const previewHeight = signal<number>(DEFAULT_PREFS.previewHeight);

export const taskOptsMap = signal<Record<string, Record<string, string>>>(
  buildDefaultOptsMap(),
);

export const status = signal<Status>({
  connected: true,
  device: "mumu:0",
  task_id: "",
  task_name: "",
  stage: "待命",
  turn: 0,
  progress: "",
  updated_at: nowTimeStr(),
  game: {
    id: "fgo",
    state: {
      ap_current: -1,
      ap_max: -1,
      master_level: -1,
      apples_gold: -1,
      apples_silver: -1,
      apples_copper: -1,
      apples_blue: -1,
    },
  },
});

/** 游戏包元数据（/api/game）：能力、事件标签等由后端 GameHost 注册。 */
export const gameMeta = signal<GameMeta | null>(null);
export const gameShortTag = computed(() => {
  const id = gameMeta()?.id?.trim();
  return id ? id.toUpperCase() : "FGO";
});

export const shotSeq = signal<number>(1);
/** 真实 JPEG 预览的 Blob URL（或 REST 兜底 URL）；Mock 模式保持 null。 */
export const frameUrl = signal<string | null>(null);
/** 实时画面开关（默认开启）；仅当前监控视图可见期间生效，切走停止取帧、切回自动恢复开启。 */
export const livePreviewEnabled = signal<boolean>(true);
/** 当前后端是否已订阅实时画面（供 UI 显示状态）。 */
export const livePreviewActive = signal<boolean>(false);
/** 用户手动开启的日志订阅开关（默认开启）；与窗口/页面可见性共同决定是否推送。 */
export const logSubscriptionEnabled = signal<boolean>(true);
/** 当前后端是否已订阅 UI 日志（供 UI 显示状态/过滤事件）。 */
export const logSubscriptionActive = signal<boolean>(false);

function readDocumentVisible(): boolean {
  try {
    const doc = (
      globalThis as unknown as {
        document?: { hidden?: boolean; visibilityState?: string };
      }
    ).document;
    if (!doc) return true;
    if (typeof doc.hidden === "boolean") return !doc.hidden;
    if (typeof doc.visibilityState === "string") {
      return doc.visibilityState === "visible";
    }
  } catch {
    // 非浏览器/测试环境静默回退为可见。
  }
  return true;
}

/** 窗口是否可见（最小化/隐藏时暂停实时画面订阅）。 */
export const windowVisible = signal<boolean>(readDocumentVisible());
try {
  const doc = (
    globalThis as unknown as {
      document?: {
        addEventListener?: (
          type: string,
          listener: () => void,
        ) => void;
      };
    }
  ).document;
  if (doc && typeof doc.addEventListener === "function") {
    doc.addEventListener("visibilitychange", () => {
      windowVisible.set(readDocumentVisible());
    });
  }
} catch {
  // 忽略可见性监听注册失败。
}
export const mockScene = signal<MockScene>(
  buildMockScene("idle", "已连接 MuMu 高速通道", 0, 1),
);

let nextLogId = 4;
export const logs = signal<LogEntry[]>([
  {
    id: 1,
    time: nowTimeStr(),
    level: "info",
    message: "UI 已进入 Mock 演示模式（未连接真实 automation-server）",
  },
  {
    id: 2,
    time: nowTimeStr(),
    level: "info",
    message: "已发现 4 个模拟设备，默认选定高速通道 mumu:0",
  },
  {
    id: 3,
    time: nowTimeStr(),
    level: "info",
    message: "已载入 24 项任务定义（24 项已接真）",
  },
]);

export const logAutoScroll = signal<boolean>(true);
export const settingsOpen = signal<boolean>(false);
export const devicePopoverOpen = signal<boolean>(false);
export const compactTab = signal<"config" | "monitor">("config");
export const taskProgressRatio = signal<number | null>(null);

export interface RunMetrics {
  startedAtMs: number | null;
  finishedAtMs: number | null;
  elapsedSec: number;
  currentRun: number;
  targetRuns: number;
  defeatedCount: number;
  taskName: string;
  lastStage: string;
  lastOutcome: string;
}

export const runMetrics = signal<RunMetrics>({
  startedAtMs: null,
  finishedAtMs: null,
  elapsedSec: 0,
  currentRun: 0,
  targetRuns: 0,
  defeatedCount: 0,
  taskName: "",
  lastStage: "",
  lastOutcome: "",
});

let runClockTimer: ReturnType<typeof setInterval> | undefined;

export function parseProgressPair(progress: string): { current: number; total: number } | null {
  const m = progress.match(/^\s*(\d+)\s*\/\s*(\d+)\s*$/);
  if (!m) return null;
  const current = Number(m[1]);
  const total = Number(m[2]);
  if (!Number.isFinite(current) || !Number.isFinite(total) || total <= 0) return null;
  return { current, total };
}

export function formatElapsed(sec: number): string {
  const s = Math.max(0, Math.floor(sec));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const r = s % 60;
  const p = (n: number) => String(n).padStart(2, "0");
  return h > 0 ? `${h}:${p(m)}:${p(r)}` : `${p(m)}:${p(r)}`;
}

function clearRunClock(): void {
  if (runClockTimer !== undefined) {
    clearInterval(runClockTimer);
    runClockTimer = undefined;
  }
}

function beginRunMetrics(taskName: string, targetRuns = 0): void {
  clearRunClock();
  const now = Date.now();
  runMetrics.set({
    startedAtMs: now,
    finishedAtMs: null,
    elapsedSec: 0,
    currentRun: 0,
    targetRuns,
    defeatedCount: 0,
    taskName,
    lastStage: "启动中",
    lastOutcome: "",
  });
  runClockTimer = setInterval(() => {
    const start = runMetrics().startedAtMs;
    if (start === null) return;
    const elapsedSec = Math.max(0, Math.floor((Date.now() - start) / 1000));
    runMetrics.update((prev) =>
      prev.elapsedSec === elapsedSec ? prev : { ...prev, elapsedSec },
    );
  }, 1000);
}

function stopRunClock(outcome: string): void {
  clearRunClock();
  const now = Date.now();
  runMetrics.update((prev) => ({
    ...prev,
    finishedAtMs: now,
    elapsedSec:
      prev.startedAtMs !== null
        ? Math.max(prev.elapsedSec, Math.floor((now - prev.startedAtMs) / 1000))
        : prev.elapsedSec,
    lastOutcome: outcome,
  }));
}

function ingestRunMetricsFromLog(message: string): void {
  const summaryMatch = message.match(/完成\s*(\d+)\s*场，败北\s*(\d+)\s*场/);
  if (summaryMatch) {
    const done = Number(summaryMatch[1]);
    const lost = Number(summaryMatch[2]);
    if (Number.isFinite(done) && Number.isFinite(lost)) {
      runMetrics.update((prev) => ({
        ...prev,
        currentRun: done,
        defeatedCount: lost,
      }));
    }
    return;
  }
  const pairMatch = message.match(/场次\s*(\d+)\s*\/\s*(\d+)/);
  if (pairMatch) {
    const cur = Number(pairMatch[1]);
    const tot = Number(pairMatch[2]);
    if (Number.isFinite(cur) && Number.isFinite(tot) && tot > 0) {
      runMetrics.update((prev) => ({
        ...prev,
        currentRun: cur,
        targetRuns: tot,
      }));
      taskProgressRatio.set(Math.min(1, cur / tot));
    }
    return;
  }
  const battleMatch = message.match(/第\s*(\d+)\s*场战斗/);
  if (battleMatch) {
    const n = Number(battleMatch[1]);
    if (Number.isFinite(n) && n > 0) {
      runMetrics.update((prev) => ({
        ...prev,
        currentRun: Math.max(prev.currentRun, n),
      }));
    }
    return;
  }
  if (message.includes("本场败北")) {
    runMetrics.update((prev) => ({
      ...prev,
      defeatedCount: prev.defeatedCount + 1,
    }));
  }
}

// ---------------------------------------------------------------------------
// WebSocket 主通道（真实模式；失败保留 Mock，命令失败回退 REST）
// ---------------------------------------------------------------------------

let uiSocket: UiSocket | null = null;
let backendInitStarted = false;
let lastBlobFrameUrl: string | null = null;
let wsEverConnected = false;

const LIVE_PREVIEW_INTERVAL_MS = 5000;
const LOG_BACKLOG_LIMIT = 200;
let logDesired = false;
let logSubscribed = false;
let logSubscribing = false;
/** 当前连接是否已把订阅状态同步给服务端（服务端默认开启，隐藏时必须显式发 false）。 */
let logSynced = false;
let logEnableTimer: ReturnType<typeof setTimeout> | undefined;
let serverLogSeen = new Set<number>();
let previewDesired = false;
/** 当前连接最近一次发给服务端的订阅状态；null 表示尚未同步/断线后未知。 */
let previewRequested: boolean | null = null;
let previewSyncSeq = 0;
let previewRetryTimer: ReturnType<typeof setTimeout> | undefined;
let lastPreviewVisible = false;
let manualCapturePending = false;
let manualCaptureTimer: ReturnType<typeof setTimeout> | undefined;

function clearPreviewFrame(): void {
  frameUrl.set(null);
  if (lastBlobFrameUrl) {
    try {
      URL.revokeObjectURL(lastBlobFrameUrl);
    } catch {
      // 已 revoke 或环境不支持时忽略。
    }
    lastBlobFrameUrl = null;
  }
}

function clearPreviewRetryTimer(): void {
  if (previewRetryTimer !== undefined) {
    clearTimeout(previewRetryTimer);
    previewRetryTimer = undefined;
  }
}

/** 让服务端订阅状态追赶 previewDesired；命令按发送顺序串行生效，旧结果按序号丢弃。 */
function syncPreviewSubscription(): void {
  const sock = uiSocket;
  if (!sock || sock.state() !== "connected") {
    livePreviewActive.set(false);
    return;
  }
  const want = previewDesired;
  if (previewRequested === want) return;
  clearPreviewRetryTimer();
  previewRequested = want;
  const seq = ++previewSyncSeq;
  if (want) sock.resetFrameSeq();
  void sock
    .sendCommand("set_preview", {
      enabled: want,
      interval_ms: LIVE_PREVIEW_INTERVAL_MS,
    })
    .then(() => {
      if (seq !== previewSyncSeq) return;
      livePreviewActive.set(want && previewDesired);
      if (!want) clearPreviewFrame();
    })
    .catch(() => {
      if (seq !== previewSyncSeq) return;
      previewRequested = null;
      livePreviewActive.set(false);
      if (previewDesired && uiSocket && uiSocket.state() === "connected") {
        clearPreviewRetryTimer();
        previewRetryTimer = setTimeout(() => {
          previewRetryTimer = undefined;
          if (previewDesired) syncPreviewSubscription();
        }, 500);
      }
    });
}

function resetLivePreviewOnDisconnect(): void {
  previewSyncSeq += 1;
  previewDesired = false;
  previewRequested = null;
  clearPreviewRetryTimer();
  livePreviewActive.set(false);
  clearPreviewFrame();
}

/** 监控视图可见性变化：从不可见变为可见时恢复默认开启；不可见则立即退订并清帧。 */
export function applyLivePreviewVisibility(visible: boolean, realReady: boolean): void {
  if (visible && !lastPreviewVisible) {
    livePreviewEnabled.set(true);
  }
  lastPreviewVisible = visible;
  applyLivePreviewWant(livePreviewEnabled() && realReady && visible);
}

/** 按“开关 && 界面可见 && WS 已连接”的和值，对齐服务端实时画面订阅。 */
export function applyLivePreviewWant(want: boolean): void {
  if (want !== previewDesired) {
    previewDesired = want;
    if (!want) clearPreviewFrame();
  }
  if (!want) livePreviewActive.set(false);
  syncPreviewSubscription();
}

export function setLivePreviewEnabled(next: boolean): void {
  livePreviewEnabled.set(next);
}

export function toggleLivePreview(): void {
  livePreviewEnabled.update((v) => !v);
}

function sendLogCommand(enabled: boolean): void {
  const sock = uiSocket;
  if (!sock || sock.state() !== "connected") return;
  void sock
    .sendCommand("set_log", {
      enabled,
      limit: LOG_BACKLOG_LIMIT,
    })
    .catch(() => {});
}

function resetLogSubscriptionOnDisconnect(): void {
  logDesired = false;
  logSubscribed = false;
  logSubscribing = false;
  logSynced = false;
  if (logEnableTimer !== undefined) {
    clearTimeout(logEnableTimer);
    logEnableTimer = undefined;
  }
  logSubscriptionActive.set(false);
}

async function doSubscribeLogs(): Promise<void> {
  if (logSubscribing || !logDesired) return;
  const sock = uiSocket;
  if (!sock || sock.state() !== "connected") {
    logSubscriptionActive.set(false);
    return;
  }
  logSubscribing = true;
  logSubscriptionActive.set(true);
  try {
    const res = await sock.sendCommand("set_log", {
      enabled: true,
      limit: LOG_BACKLOG_LIMIT,
    });
    logSubscribed = true;
    const data = res?.data as { logs?: unknown } | undefined;
    if (data && Array.isArray(data.logs)) {
      applyServerLogBatch(data.logs);
    }
  } catch {
    logSubscribed = false;
    logSubscriptionActive.set(false);
  } finally {
    logSubscribing = false;
  }
  if (!logDesired) {
    if (logSubscribed) {
      logSubscribed = false;
      sendLogCommand(false);
    }
    logSubscriptionActive.set(false);
  } else if (logSubscribed) {
    logSubscriptionActive.set(true);
  } else {
    logSubscriptionActive.set(false);
  }
}

/** 按“手动开关 && 窗口/面板可见 && WS 已连接”的和值，对齐服务端 UI 日志订阅。 */
export function applyLogWant(want: boolean): void {
  const sock = uiSocket;
  if (!logSynced) {
    if (!sock || sock.state() !== "connected") return;
    logSynced = true;
    if (!want) {
      // 服务端会话默认开启日志订阅；UI 隐藏/关闭时先显式关闭一次。
      logDesired = false;
      sendLogCommand(false);
      logSubscriptionActive.set(false);
      return;
    }
  }
  if (want === logDesired) {
    if (
      want &&
      !logSubscribed &&
      !logSubscribing &&
      logEnableTimer === undefined &&
      uiSocket &&
      uiSocket.state() === "connected"
    ) {
      logEnableTimer = setTimeout(() => {
        logEnableTimer = undefined;
        void doSubscribeLogs();
      }, 100);
    }
    return;
  }
  logDesired = want;
  if (!want) {
    if (logEnableTimer !== undefined) {
      clearTimeout(logEnableTimer);
      logEnableTimer = undefined;
    }
    logSubscribed = false;
    // 服务端会话默认开启：只要已连接同步过，关闭时总是显式发送 false（幂等）。
    if (logSynced) sendLogCommand(false);
    logSubscriptionActive.set(false);
    return;
  }
  if (logSubscribed) {
    logSubscriptionActive.set(true);
    return;
  }
  if (logSubscribing) return;
  if (logEnableTimer === undefined) {
    logEnableTimer = setTimeout(() => {
      logEnableTimer = undefined;
      if (!logDesired) return;
      void doSubscribeLogs();
    }, 100);
  }
}

export function setLogSubscriptionEnabled(next: boolean): void {
  logSubscriptionEnabled.set(next);
}

export function toggleLogSubscription(): void {
  logSubscriptionEnabled.update((v) => !v);
}

function errText(err: unknown): string {
  if (err instanceof Error) return err.message;
  return String(err);
}

function normalizeLogLevel(raw: unknown): LogEntry["level"] {
  const v = String(raw || "").toLowerCase();
  if (v === "warn" || v === "warning") return "warn";
  if (v === "error" || v === "err" || v === "fatal") return "error";
  return "info";
}

function extractLogTime(raw: unknown): string | undefined {
  if (typeof raw !== "string") return undefined;
  const m = raw.match(/(\d{2}:\d{2}:\d{2})/);
  return m ? m[1] : undefined;
}

let prevRealTaskId = "";
let prevRealTaskName = "";

function applyRealStatus(incoming: Status | undefined): void {
  if (!incoming || typeof incoming !== "object") return;
  // 真实任务起止沿：驱动运行计时、场次统计、今日挂机与上次任务小结。
  if (incoming.task_id) {
    const starting = !prevRealTaskId || prevRealTaskId !== incoming.task_id;
    prevRealTaskId = incoming.task_id;
    prevRealTaskName = incoming.task_name || incoming.task_id;
    if (starting) {
      const curMetrics = runMetrics();
      const alreadyStarted = curMetrics.startedAtMs !== null && curMetrics.finishedAtMs === null;
      if (!alreadyStarted) {
        beginRunMetrics(prevRealTaskName, 0);
      }
    }
    const parsed = parseProgressPair(incoming.progress || "");
    if (parsed) {
      taskProgressRatio.set(Math.min(1, parsed.current / parsed.total));
      runMetrics.update((prev) => ({
        ...prev,
        currentRun: parsed.current,
        targetRuns: parsed.total,
        lastStage: incoming.stage || prev.lastStage,
      }));
    } else if (incoming.stage) {
      runMetrics.update((prev) => ({
        ...prev,
        lastStage: incoming.stage,
      }));
    }
  } else if (prevRealTaskId) {
    const wasName = prevRealTaskName;
    prevRealTaskId = "";
    prevRealTaskName = "";
    todayRuns.update((n) => n + 1);
    const stopped = (incoming.stage || "").includes("停止");
    stopRunClock(stopped ? "已停止" : "已完成");
    lastTaskSummary.set(`上次：${wasName} · ${stopped ? "已停止" : "已完成"}`);
    refreshCatalogOwned();
  }
  status.update((prev) => ({ ...prev, ...incoming }));
  if (incoming.connected && incoming.device) {
    rememberLastDevice(incoming.device);
  }
  if (!incoming.task_id) taskProgressRatio.set(null);
}

function mergeRealTasks(remote: TaskDef[]): void {
  if (!Array.isArray(remote) || remote.length === 0) return;
  const localById = new Map(tasks().map((t) => [t.id, t]));
  const next: MockTaskMeta[] = sortTasksForNav(
    remote.map((r) => {
      const local = localById.get(r.id);
      return {
        ...(local ?? {}),
        ...r,
        name: formatTaskDisplayName(r.id, r.name || local?.name || r.id),
        group: formatTaskGroup(r.id, r.group || local?.group),
        description: formatTaskDescription(r.id, r.description ?? local?.description),
        options: (r.options ?? local?.options)?.map((o) => ({
          ...o,
          label: formatOptionLabel(o.key, o.label),
          help: formatOptionHelp(o.help),
          choice_titles: o.choice_titles?.map(formatChoiceTitle),
        })),
        implemented: local?.implemented ?? true,
        phase: r.phase || local?.phase || "done",
        pinned: local?.pinned,
        hint: formatTaskHint(r.id, r.hint || local?.hint) || undefined,
        confirmText: r.confirm_text || local?.confirmText,
      };
    }),
  );
  tasks.set(next);
  if (next.length > 0 && !next.some((t) => t.id === selectedTaskId())) {
    selectedTaskId.set(next[0].id);
    savePrefsNow();
  }
  syncTaskOptsWithDefs(next);
}

function appendServerLog(
  data: ServerEvent | undefined,
  fallbackLevel?: string,
  seq?: number,
): void {
  if (!data) return;
  const message = data.message ?? "";
  if (!message) return;
  if (typeof seq === "number" && seq > 0) {
    if (serverLogSeen.has(seq)) return;
    serverLogSeen.add(seq);
    if (serverLogSeen.size > 4096) {
      serverLogSeen = new Set([...serverLogSeen].slice(-1024));
    }
  }
  appendLog(
    normalizeLogLevel(data.level ?? fallbackLevel),
    message,
    extractLogTime(data.time),
    typeof seq === "number" && seq > 0 ? seq : undefined,
  );
}

function applyRealEvent(msg: WsEventMessage): void {
  const data = msg.data;
  const kind = msg.event || data?.kind || "";
  if (kind === "status" || data?.kind === "status") {
    let incoming = data?.status;
    if (!incoming && data && typeof data === "object") {
      const maybe = data as unknown as Partial<Status>;
      if (typeof maybe.connected === "boolean" || typeof maybe.task_id === "string") {
        incoming = maybe as Status;
      }
    }
    applyRealStatus(incoming);
    return;
  }
  if (kind === "log") {
    if (isRunning() && data?.message) ingestRunMetricsFromLog(data.message);
    appendServerLog(data, "info", msg.seq);
    return;
  }
  if (kind === "error") {
    appendServerLog(data, "error", msg.seq);
    return;
  }
  if (kind === "frame") {
    if (typeof data?.seq === "number" && data.seq > 0) {
      shotSeq.set(data.seq);
    }
  }
}

function applyServerMessage(msg: WsServerMessage): void {
  if (msg.type === "snapshot") {
    applyRealStatus(msg.status);
    if (Array.isArray(msg.tasks)) mergeRealTasks(msg.tasks);
  } else if (msg.type === "event") {
    // 隐藏/关闭时若仍有在途 log 事件，直接忽略；重新显示后由 set_log 拉取最新 200 条。
    if (msg.event === "log" && (!logSubscriptionActive() || !logDesired)) return;
    applyRealEvent(msg);
  }
}

function setBlobFrame(jpeg: Uint8Array, seq: number): void {
  let url: string;
  try {
    url = URL.createObjectURL(new Blob([jpeg], { type: "image/jpeg" }));
  } catch {
    return;
  }
  const prevBlob = lastBlobFrameUrl;
  lastBlobFrameUrl = url;
  frameUrl.set(url);
  shotSeq.set(seq);
  if (prevBlob && prevBlob !== url) {
    try {
      URL.revokeObjectURL(prevBlob);
    } catch {
      // 已 revoke 或环境不支持时忽略。
    }
  }
}

function setHttpFrame(url: string, seq: number): void {
  const prevBlob = lastBlobFrameUrl;
  lastBlobFrameUrl = null;
  frameUrl.set(url);
  shotSeq.set(seq);
  if (prevBlob) {
    try {
      URL.revokeObjectURL(prevBlob);
    } catch {
      // 忽略。
    }
  }
}

let realEnteredOnce = false;

function enterRealMode(reason: string): void {
  if (backendMode() === "real") return;
  backendMode.set("real");
  logs.set([]);
  if (!realEnteredOnce) {
    realEnteredOnce = true;
    // 进入真实模式后今日挂机/上次任务从真实事件起算，不沿用 Mock 初值。
    todayRuns.set(0);
    lastTaskSummary.set("暂无完成记录");
    refreshCatalogOwned();
    probeAp();
  }
  appendLog("info", reason);
  void syncUiSettingsFromBackend();
}

async function refreshRealData(): Promise<void> {
  const base = backendBaseUrl();
  const token = backendToken() || undefined;
  const [devRes, taskRes, statusRes, gameRes, verRes] = await Promise.allSettled([
    apiFetchDevices(base, token),
    apiFetchTasks(base, token),
    apiFetchStatus(base, token),
    fetchGameMeta(base, token),
    apiFetchVersion(base, token),
  ]);
  if (devRes.status === "fulfilled" && Array.isArray(devRes.value)) {
    devices.set(devRes.value);
  }
  if (taskRes.status === "fulfilled" && Array.isArray(taskRes.value)) {
    mergeRealTasks(taskRes.value);
  }
  if (gameRes.status === "fulfilled") {
    gameMeta.set(gameRes.value);
  }
  if (verRes.status === "fulfilled" && verRes.value) {
    serverVersion.set(verRes.value);
  }
  if (statusRes.status === "fulfilled") {
    applyRealStatus(statusRes.value);
    // REST 可达但 WebSocket 暂不可用时仍进入真实模式，命令回退 REST；
    // 无后端（测试环境）保持 Mock。
    enterRealMode("已连接后端 REST（WebSocket 连接中）");
  }
  if (
    !startupAutoConnectDone &&
    !FORCE_MOCK_MODE &&
    statusRes.status === "fulfilled" &&
    devRes.status === "fulfilled" &&
    Array.isArray(devRes.value)
  ) {
    startupAutoConnectDone = true;
    const targetSerial = lastDeviceSerial().trim();
    if (autoConnectLastDevice() && targetSerial && !statusRes.value.connected) {
      const matched = devRes.value.find((d) => d.serial === targetSerial);
      if (matched && matched.state === "device") {
        appendLog("info", `启动自动连接上次设备 ${targetSerial}`);
        void connectDeviceReal(targetSerial, { silent: true });
      } else if (matched) {
        appendLog("info", `上次设备 ${targetSerial} 当前状态为 ${matched.state}，跳过启动自动连接`);
      } else {
        appendLog("info", `未检测到上次设备 ${targetSerial}，跳过启动自动连接`);
      }
    }
  }
}

async function runRealCommand(
  cmd: string,
  args: Record<string, unknown> | undefined,
  restFallback: () => Promise<unknown>,
): Promise<unknown> {
  const sock = uiSocket;
  if (sock && sock.state() === "connected") {
    try {
      return await sock.sendCommand(cmd, args);
    } catch (err) {
      if (
        err instanceof UiSocketCommandError &&
        (err.code === "not_connected" ||
          err.code === "transport" ||
          err.code === "closed")
      ) {
        return await restFallback();
      }
      throw err;
    }
  }
  return await restFallback();
}

// ---------------------------------------------------------------------------
// 后端自动拉起（PLAN 3.3 spawn 模式）：先探测 /api/status，不可达且为桌面运行时才
// spawn 本机 automation-server.exe（-addr/-game 等参数），其 stdout 打印
// 实际监听端口后与 UI 配置对齐。探测可达则 attach 手动启动的后端；spawn 失败仅
// 告警并停留在 Mock/手动模式。EXE 路径为本机 zig build 产出（zig-out/bin），
// capabilities.process.execute 中有同路径授权。
// ---------------------------------------------------------------------------

function fileUrlToPath(url: URL): string | null {
  if (url.protocol !== "file:") return null;
  try {
    let p = decodeURIComponent(url.pathname);
    if (process.platform === "windows") {
      if (/^\/[A-Za-z]:/.test(p)) p = p.slice(1);
      p = p.replace(/\//g, "\\");
    }
    return p;
  } catch {
    return null;
  }
}

function resolveModuleRelative(rel: string): string | null {
  try {
    return fileUrlToPath(new URL(rel, import.meta.url));
  } catch {
    return null;
  }
}

/** 后端 exe 候选：环境变量优先；其次按 NSH 应用目录/开发仓库布局解析（无硬编码盘符路径）。 */
const BACKEND_EXE_CANDIDATES: string[] = (() => {
  const list: string[] = [];
  const add = (p: string | null) => {
    if (p && !list.includes(p)) list.push(p);
  };
  const envExe = (process.env.AUTOMATION_BACKEND_EXE || "").trim();
  if (envExe) add(envExe);
  // exact executable name：PATH/同目录布局下可直接拉起
  add("automation-server.exe");
  // 便携打包布局：automation-server.exe 与 UI 应用同在安装目录（或其 bin/）
  add(resolveModuleRelative("./automation-server.exe"));
  add(resolveModuleRelative("./bin/automation-server.exe"));
  add(resolveModuleRelative("../automation-server.exe"));
  add(resolveModuleRelative("../bin/automation-server.exe"));
  // 开发布局：ui/src/store.ts 或 ui/.nsh/out/bundle.js -> 仓库根 zig-out/bin
  add(resolveModuleRelative("../../zig-out/bin/automation-server.exe"));
  add(resolveModuleRelative("../../../zig-out/bin/automation-server.exe"));
  return list;
})();
const BACKEND_GAME_DIR = (process.env.AUTOMATION_GAME_DIR || "").trim();
const FORCE_MOCK_MODE = /^(1|true|yes)$/i.test((process.env.AUTOMATION_MOCK || "").trim());

let backendSpawnAttempted = false;
let backendChild: ChildProcess | null = null;

async function probeBackendReachable(): Promise<boolean> {
  const base = backendBaseUrl();
  const token = backendToken();
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 900);
  try {
    const res = await fetch(base + "/api/status", {
      headers: token ? { "X-Api-Token": token } : undefined,
      signal: controller.signal,
    });
    return res.ok;
  } catch {
    return false;
  } finally {
    clearTimeout(timer);
  }
}

function alignBackendPort(line: string): void {
  const m = /listening\s+(\S+):(\d+)/.exec(line);
  if (!m) return;
  const want = "http://" + m[1] + ":" + m[2];
  if (backendBaseUrl() !== want) {
    appendLog("info", "后端已启动，实际监听 " + want + "，UI 已对齐");
    backendBaseUrl.set(want);
    reconnectBackend();
  }
  // 端口不变时 WS 重连会自行接上；同时主动刷新 REST 数据，尽快切真实模式。
  void refreshRealData();
}

/** 探测后端不可达时拉起 automation-server（仅桌面运行时、仅尝试一次）。 */
export function ensureBackendSpawned(): void {
  if (!desktopAvailable || backendSpawnAttempted || FORCE_MOCK_MODE) return;
  backendSpawnAttempted = true;
  void (async () => {
    if (await probeBackendReachable()) {
      appendLog("info", "已连接手动启动的后端（attach 模式）");
      return;
    }
    const base = backendBaseUrl();
    let addr = "127.0.0.1:60715";
    try {
      addr = new URL(base).host;
    } catch {
      // 地址不可解析时沿用默认正式端口。
    }
    const args = ["-addr", addr];
    if (BACKEND_GAME_DIR) args.push("-game", BACKEND_GAME_DIR);
    let child: ChildProcess | null = null;
    let lastErr: unknown = null;
    for (const exe of BACKEND_EXE_CANDIDATES) {
      try {
        child = spawnProcess(exe, args, { lines: true });
        break;
      } catch (err) {
        lastErr = err;
      }
    }
    if (!child) {
      appendLog(
        "warn",
        "未能自动拉起后端（可手动启动 automation-server 或设置 AUTOMATION_BACKEND_EXE 后重连）：" +
          (lastErr instanceof Error ? lastErr.message : String(lastErr ?? "未找到 automation-server.exe")),
      );
      return;
    }
    backendChild = child;
    appendLog("info", "已由 UI 拉起后端 automation-server（pid " + child.pid + "）");
    child.on("stdout", (line: string) => alignBackendPort(line));
    child.on("stderr", (line: string) => {
      if (line.trim()) appendLog("warn", "[后端] " + line.trim());
    });
    child.on("exit", (result: ExitResult) => {
      appendLog("warn", "后端进程已退出（code " + String(result.code ?? "null") + "）");
      backendChild = null;
    });
  })();
}
/** 触发后端探测终端体力/御主等级（仅真实模式；无设备或不在终端画面时后端静默保持原值）。 */
export function probeAp(): void {
  if (backendMode() !== "real") return;
  void (async () => {
    try {
      const res = (await runRealCommand(
        "invoke",
        { capability: "probe_ap", args: {} },
        async () => null,
      )) as
        | {
            data?: {
              ok?: boolean;
              result?: {
                ap_current?: number;
                ap_max?: number;
                master_level?: number;
                apples_gold?: number;
                apples_silver?: number;
                apples_copper?: number;
                apples_blue?: number;
              };
            };
          }
        | null;
      const d = res?.data?.result;
      if (d) {
        const patch: Record<string, number> = {};
        const numericKeys = [
          "ap_current",
          "ap_max",
          "master_level",
          "apples_gold",
          "apples_silver",
          "apples_copper",
          "apples_blue",
        ] as const;
        for (const k of numericKeys) {
          const val = d[k];
          if (typeof val === "number" && val >= 0) {
            patch[k] = val;
          }
        }
        if (Object.keys(patch).length > 0) {
          status.update((s) => ({
            ...s,
            game: {
              ...s.game,
              state: {
                ...(s.game?.state ?? {}),
                ...patch,
              },
            },
          }));
        }
      }
    } catch {}
    void refreshRealData();
  })();
}

/** 启动后台 WebSocket 主通道（幂等；App 启动时调用一次）。 */
export function initBackendConnection(): void {
  if (backendInitStarted) return;
  backendInitStarted = true;
  if (FORCE_MOCK_MODE) {
    wsConnectionState.set("idle");
    wsLastError.set("");
    appendLog("info", "已以 Mock 模式启动（AUTOMATION_MOCK=1，不连接或拉起后端）");
    return;
  }
  ensureBackendSpawned();
  void refreshRealData();
  const sock = new UiSocket(backendBaseUrl(), backendToken());
  uiSocket = sock;
  sock.subscribe({
    onState: (state) => {
      if (state !== "connected") {
        resetLivePreviewOnDisconnect();
        resetLogSubscriptionOnDisconnect();
      }
      wsConnectionState.set(state);
      if (state === "connected") {
        wsLastError.set("");
        const reconnected = wsEverConnected;
        wsEverConnected = true;
        enterRealMode("已连接后端 WebSocket 实时通道");
        if (reconnected) appendLog("info", "WebSocket 已重新连接");
        void refreshRealData();
      }
    },
    onMessage: (msg) => applyServerMessage(msg),
    onFrame: (frame) => {
      const manual = manualCapturePending;
      if (manual) {
        manualCapturePending = false;
        if (manualCaptureTimer !== undefined) {
          clearTimeout(manualCaptureTimer);
          manualCaptureTimer = undefined;
        }
      }
      // 订阅握手完成前也可能先收到首帧（服务端结果与二进制帧走不同写序），不能按 active 丢弃。
      if (!previewDesired && !manual) return;
      setBlobFrame(frame.jpeg, frame.seq);
    },
  });
  sock.start();
}

/** 设置页修改地址/令牌后重连 UI 主通道（保留 Mock 直到新连接成功）。 */
export function reconnectBackend(): void {
  void (async () => {
    const old = uiSocket;
    uiSocket = null;
    if (old) {
      try {
        await old.close();
      } catch {
        // 旧连接关闭失败不阻塞新连接。
      }
    }
    backendInitStarted = false;
    wsEverConnected = false;
    uiSettingsSynced = false;
    if (uiSettingsPutTimer !== undefined) {
      clearTimeout(uiSettingsPutTimer);
      uiSettingsPutTimer = undefined;
    }
    wsLastError.set("");
    wsConnectionState.set("connecting");
    initBackendConnection();
  })();
}

// ---------------------------------------------------------------------------
// 通知渠道（后端为准；UI 只暂存待写入的 Secret，保存成功后清除）
// ---------------------------------------------------------------------------

export const notifyConfig = signal<NotifyConfig>({ version: 1, channels: [] });
export const notifyStatus = signal<NotifyStatus>({
  configured: false,
  channels: [],
  last_error: "",
});
export const notifyRegistration = signal<NotifyRegisterBegin | null>(null);
export const notifyBusy = signal<boolean>(false);
export const notifyMessage = signal<string>("");

export const notifyEventOptions = computed(() => {
  const events = gameMeta()?.events;
  if (events && events.length > 0) {
    return events.map((e) => ({ value: e.kind, label: e.label }));
  }
  return [
    { value: "start", label: "开始" },
    { value: "stop", label: "结束" },
    { value: "error", label: "异常" },
    { value: "ap", label: "AP/体力" },
    { value: "progress", label: "进度" },
  ];
});
const DEFAULT_NOTIFY_EVENTS = ["start", "stop", "error", "ap", "progress"];

export function blankNotifyConfig(cfg: NotifyConfig): NotifyConfig {
  return {
    version: cfg.version || 1,
    channels: cfg.channels.map((c) => ({
      ...c,
      app_secret: "",
      webhook_secret: "",
      has_app_secret: Boolean(c.has_app_secret),
      has_webhook_secret: Boolean(c.has_webhook_secret),
    })),
  };
}

export function setNotifyChannels(channels: NotifyConfig["channels"]): void {
  notifyConfig.set({ version: 1, channels });
  // 草稿只存非敏感字段；Secret 永不落入持久化配置。
  persistUiSettingsNow();
}

export async function hydrateNotify(): Promise<void> {
  try {
    const cfg = await fetchNotifyConfig(backendBaseUrl(), backendToken());
    notifyConfig.set(cfg);
  } catch {
    const raw = await readStorageWithLegacy(STORAGE_NOTIFY_KEY);
    if (raw) {
      try {
        const cfg = JSON.parse(raw) as NotifyConfig;
        if (cfg && Array.isArray(cfg.channels)) notifyConfig.set(blankNotifyConfig(cfg));
      } catch {
        // 损坏草稿忽略。
      }
    }
  }
  if (notifyConfig().channels.length === 0) {
    notifyConfig.set({
      version: 1,
      channels: [
        {
          id: "feishu-main",
          kind: "feishu",
          enabled: true,
          mode: "app",
          app_id: "",
          app_secret: "",
          domain: "feishu",
          receive_id_type: "open_id",
          receive_id: "",
          webhook_url: "",
          webhook_secret: "",
          allowed_users: [],
          realtime: true,
          notify_events: [...DEFAULT_NOTIFY_EVENTS],
          progress_cooldown_s: 60,
          log_push_interval_s: 60,
          log_push_max: 30,
          has_app_secret: false,
          has_webhook_secret: false,
          status: "",
          last_error: "",
        },
      ],
    });
  }
}

export const currentTask = computed<MockTaskMeta>(
  () => tasks().find((t) => t.id === selectedTaskId()) ?? tasks()[0],
);

export const currentDevice = computed<DeviceInfo | null>(
  () => devices().find((d) => d.current) ?? null,
);

export const isRunning = computed<boolean>(() => status().task_id !== "");

export const isPreviewRunning = computed<boolean>(
  () => status().task_id === "preview",
);

export const currentTaskOpts = computed<Record<string, string>>(() => {
  const tid = currentTask()?.id ?? selectedTaskId();
  return taskOptsMap()[tid] ?? {};
});

// ---------------------------------------------------------------------------
// 内部定时器与持久化
// ---------------------------------------------------------------------------

let runnerTimer: ReturnType<typeof setInterval> | undefined;
let prefsHydrated = false;
let startupAutoConnectDone = false;
let uiSettingsApplying = false;
let uiSettingsSynced = false;
let uiSettingsPutTimer: ReturnType<typeof setTimeout> | undefined;

interface UiSettingsPayload {
  version: number;
  prefs?: PersistedPrefs;
  task_opts?: Record<string, Record<string, string>>;
  profile?: AccountProfile;
  notify_draft?: NotifyConfig;
  recent_quests?: RecentQuestEntry[];
}

function buildPrefsPayload(): PersistedPrefs {
  return {
    baseUrl: backendBaseUrl(),
    token: backendToken(),
    colorScheme: colorSchemePref(),
    selectedTaskId: selectedTaskId(),
    sidebarWidth: sidebarWidth(),
    monitorWidth: monitorWidth(),
    previewHeight: previewHeight(),
    autoConnectLastDevice: autoConnectLastDevice(),
    lastDeviceSerial: lastDeviceSerial(),
    servantCardStages: servantCardStages(),
    homeFavoriteCard: homeFavoriteCard(),
  };
}

function collectUiSettings(): UiSettingsPayload {
  return {
    version: 1,
    prefs: buildPrefsPayload(),
    task_opts: taskOptsMap(),
    profile: accountProfile(),
    notify_draft: blankNotifyConfig(notifyConfig()),
    recent_quests: recentQuests(),
  };
}

function writeUiSettingsLocal(payload: UiSettingsPayload): void {
  if (payload.prefs) void safeStorageSet(STORAGE_PREFS_KEY, JSON.stringify(payload.prefs));
  if (payload.task_opts) void safeStorageSet(STORAGE_OPTS_KEY, JSON.stringify(payload.task_opts));
  if (payload.profile) void safeStorageSet(STORAGE_PROFILE_KEY, JSON.stringify(payload.profile));
  if (payload.notify_draft) void safeStorageSet(STORAGE_NOTIFY_KEY, JSON.stringify(payload.notify_draft));
  if (payload.recent_quests) void safeStorageSet(RECENT_QUESTS_KEY, JSON.stringify(payload.recent_quests));
}

function scheduleUiSettingsPut(): void {
  if (uiSettingsPutTimer !== undefined) clearTimeout(uiSettingsPutTimer);
  uiSettingsPutTimer = setTimeout(() => {
    uiSettingsPutTimer = undefined;
    const payload = collectUiSettings();
    void saveUiSettings(payload as unknown as UiSettings, backendBaseUrl(), backendToken() || undefined).catch((err) => {
      appendLog("warn", `写入 ui_settings.json 失败：${errText(err)}`);
    });
  }, 250) as unknown as ReturnType<typeof setTimeout>;
}

/** 持久化入口：真实模式写 <安装目录>\ui_settings.json，Mock/离线模式回退 NSH Storage。 */
function persistUiSettingsNow(): void {
  if (!prefsHydrated || uiSettingsApplying) return;
  const payload = collectUiSettings();
  if (backendMode() === "real") {
    scheduleUiSettingsPut();
  } else {
    writeUiSettingsLocal(payload);
  }
}

function savePrefsNow(): void {
  persistUiSettingsNow();
}

function rememberLastDevice(serial: string): void {
  const trimmed = serial.trim();
  if (!trimmed || lastDeviceSerial() === trimmed) return;
  lastDeviceSerial.set(trimmed);
  savePrefsNow();
}

export function setAutoConnectLastDevice(enabled: boolean): void {
  autoConnectLastDevice.set(enabled);
  savePrefsNow();
}

/** 更新某从者在编队与卡面欣赏页的默认展示阶段/灵衣（空串或首阶默认卡面则移除覆盖）。 */
export function setServantCardStage(servantId: string, stageStem: string): void {
  const id = servantId.trim();
  if (!id) return;
  const stem = stageStem.trim();
  const next = { ...servantCardStages() };
  if (!stem || stem === `f_${id}0`) {
    delete next[id];
  } else {
    next[id] = stem;
  }
  servantCardStages.set(next);
  savePrefsNow();
}

/** 设置或清除首页 Hero 渐变融边背景与右侧看板卡面（支持从者与礼装，纯 UI 展示偏好）。 */
export function setHomeFavoriteCard(card: HomeFavoriteCard | null): void {
  if (!card || !card.id.trim()) {
    homeFavoriteCard.set(null);
  } else {
    homeFavoriteCard.set({
      ...(card.kind === "equip" ? { kind: "equip" as const } : {}),
      id: card.id.trim(),
      ...(card.stage?.trim() ? { stage: card.stage.trim() } : {}),
      ...(typeof card.rarity === "number" && card.rarity > 0 ? { rarity: card.rarity } : {}),
      ...(card.name?.trim() ? { name: card.name.trim() } : {}),
      ...(typeof card.v === "number" && card.v > 0 ? { v: card.v } : {}),
    });
  }
  savePrefsNow();
}

function saveOptsNow(): void {
  persistUiSettingsNow();
}

function saveProfileNow(): void {
  persistUiSettingsNow();
}

async function readStorageWithLegacy(key: string): Promise<string | null> {
  const cur = await safeStorageGet(key);
  if (cur !== null) return cur;
  const legacy = LEGACY_STORAGE_KEYS[key];
  return legacy ? await safeStorageGet(legacy) : null;
}

function applyStoredPrefs(p: Partial<PersistedPrefs>): void {
  if (p.baseUrl) backendBaseUrl.set(p.baseUrl);
  if (typeof p.token === "string") backendToken.set(p.token);
  if (p.colorScheme === "light" || p.colorScheme === "dark" || p.colorScheme === "system") {
    applyColorScheme(p.colorScheme, false);
  }
  if (p.selectedTaskId && tasks().some((t) => t.id === p.selectedTaskId)) {
    selectedTaskId.set(p.selectedTaskId);
  }
  if (typeof p.sidebarWidth === "number" && p.sidebarWidth >= 132 && p.sidebarWidth <= 260) {
    sidebarWidth.set(p.sidebarWidth);
  }
  if (typeof p.monitorWidth === "number" && p.monitorWidth >= 240 && p.monitorWidth <= 440) {
    monitorWidth.set(p.monitorWidth);
  }
  if (typeof p.previewHeight === "number" && p.previewHeight >= 150 && p.previewHeight <= 420) {
    previewHeight.set(p.previewHeight);
  }
  if (typeof p.autoConnectLastDevice === "boolean") {
    autoConnectLastDevice.set(p.autoConnectLastDevice);
  }
  if (typeof p.lastDeviceSerial === "string") {
    lastDeviceSerial.set(p.lastDeviceSerial.trim());
  }
  if (p.servantCardStages && typeof p.servantCardStages === "object" && !Array.isArray(p.servantCardStages)) {
    const cleaned: Record<string, string> = {};
    for (const [k, v] of Object.entries(p.servantCardStages)) {
      if (typeof v === "string" && k.trim() && v.trim()) cleaned[k.trim()] = v.trim();
    }
    servantCardStages.set(cleaned);
  }
  if (p.homeFavoriteCard === null) {
    homeFavoriteCard.set(null);
  } else if (
    p.homeFavoriteCard &&
    typeof p.homeFavoriteCard === "object" &&
    !Array.isArray(p.homeFavoriteCard) &&
    typeof p.homeFavoriteCard.id === "string" &&
    p.homeFavoriteCard.id.trim()
  ) {
    homeFavoriteCard.set({
      ...(p.homeFavoriteCard.kind === "equip" ? { kind: "equip" as const } : {}),
      id: p.homeFavoriteCard.id.trim(),
      ...(typeof p.homeFavoriteCard.stage === "string" && p.homeFavoriteCard.stage.trim()
        ? { stage: p.homeFavoriteCard.stage.trim() }
        : {}),
      ...(typeof p.homeFavoriteCard.rarity === "number" && p.homeFavoriteCard.rarity > 0
        ? { rarity: p.homeFavoriteCard.rarity }
        : {}),
      ...(typeof p.homeFavoriteCard.name === "string" && p.homeFavoriteCard.name.trim()
        ? { name: p.homeFavoriteCard.name.trim() }
        : {}),
      ...(typeof p.homeFavoriteCard.v === "number" && p.homeFavoriteCard.v > 0
        ? { v: p.homeFavoriteCard.v }
        : {}),
    });
  }
}

function applyStoredOpts(saved: Record<string, Record<string, string>>): void {
  const merged = buildDefaultOptsMap();
  for (const tid of Object.keys(merged)) {
    const prev = saved[tid];
    if (!prev || typeof prev !== "object") continue;
    const next = { ...merged[tid] };
    for (const key of Object.keys(next)) {
      if (Object.prototype.hasOwnProperty.call(prev, key)) {
        next[key] = prev[key];
      }
    }
    merged[tid] = next;
  }
  taskOptsMap.set(merged);
}

function applyStoredProfile(savedProfile: Partial<AccountProfile>): void {
  if (savedProfile && typeof savedProfile === "object") {
    accountProfile.set({ ...DEFAULT_ACCOUNT_PROFILE, ...savedProfile });
  }
}

function normalizeRecentQuests(raw: unknown): RecentQuestEntry[] {
  if (!Array.isArray(raw)) return [];
  return raw
    .filter(
      (x): x is RecentQuestEntry =>
        !!x && typeof x === "object" && typeof (x as { quest_id?: unknown }).quest_id === "number",
    )
    .slice(0, MAX_RECENT_QUESTS);
}

export function addRecentQuest(entry: RecentQuestEntry): RecentQuestEntry[] {
  const next = [entry, ...recentQuests().filter((x) => x.quest_id !== entry.quest_id)].slice(
    0,
    MAX_RECENT_QUESTS,
  );
  recentQuests.set(next);
  persistUiSettingsNow();
  return next;
}

function applyUiSettingsPayload(raw: UiSettingsPayload): void {
  uiSettingsApplying = true;
  try {
    if (raw.prefs && typeof raw.prefs === "object") applyStoredPrefs(raw.prefs);
    if (raw.task_opts && typeof raw.task_opts === "object") applyStoredOpts(raw.task_opts);
    if (raw.profile && typeof raw.profile === "object") applyStoredProfile(raw.profile);
    if (raw.recent_quests !== undefined) recentQuests.set(normalizeRecentQuests(raw.recent_quests));
    if (raw.notify_draft && Array.isArray(raw.notify_draft.channels) && notifyConfig().channels.length === 0) {
      notifyConfig.set(blankNotifyConfig(raw.notify_draft));
    }
  } finally {
    uiSettingsApplying = false;
  }
}

function hasUiSettingsPayload(raw: UiSettings | null | undefined): boolean {
  return (
    !!raw &&
    typeof raw === "object" &&
    (raw.prefs !== undefined ||
      raw.task_opts !== undefined ||
      raw.profile !== undefined ||
      raw.notify_draft !== undefined ||
      raw.recent_quests !== undefined)
  );
}

/** 真实模式首次连上后端后同步 ui_settings.json：有内容则覆盖本地状态，空文件则把现有本地状态迁入后端。 */
async function syncUiSettingsFromBackend(): Promise<void> {
  if (uiSettingsSynced || backendMode() !== "real") return;
  uiSettingsSynced = true;
  try {
    const raw = await fetchUiSettings(backendBaseUrl(), backendToken() || undefined);
    if (hasUiSettingsPayload(raw)) {
      applyUiSettingsPayload(raw as unknown as UiSettingsPayload);
    } else {
      await saveUiSettings(
        collectUiSettings() as unknown as UiSettings,
        backendBaseUrl(),
        backendToken() || undefined,
      );
    }
  } catch (err) {
    uiSettingsSynced = false;
    appendLog("warn", `同步 ui_settings.json 失败：${errText(err)}`);
  }
}

export async function hydratePersistedState(): Promise<void> {
  const [rawPrefs, rawOpts, rawProfile, rawRecent] = await Promise.all([
    readStorageWithLegacy(STORAGE_PREFS_KEY),
    readStorageWithLegacy(STORAGE_OPTS_KEY),
    readStorageWithLegacy(STORAGE_PROFILE_KEY),
    safeStorageGet(RECENT_QUESTS_KEY),
  ]);
  if (rawPrefs) {
    try {
      applyStoredPrefs(JSON.parse(rawPrefs) as Partial<PersistedPrefs>);
    } catch {
      // 忽略损坏的持久化项。
    }
  }
  if (rawOpts) {
    try {
      applyStoredOpts(JSON.parse(rawOpts) as Record<string, Record<string, string>>);
    } catch {
      // 忽略损坏的选项缓存。
    }
  }
  if (rawProfile) {
    try {
      applyStoredProfile(JSON.parse(rawProfile) as Partial<AccountProfile>);
    } catch {
      // 忽略损坏的账号资料缓存。
    }
  }
  if (rawRecent) {
    try {
      recentQuests.set(normalizeRecentQuests(JSON.parse(rawRecent)));
    } catch {
      // 忽略损坏的最近关卡缓存。
    }
  }
  prefsHydrated = true;
}

export function appendLog(
  level: LogEntry["level"],
  message: string,
  time?: string,
  seq?: number,
): void {
  const entry: LogEntry = {
    id: nextLogId++,
    seq,
    time: time || nowTimeStr(),
    level,
    message,
  };
  logs.update((prev) => {
    const next = [...prev, entry];
    return next.length > LOG_LIMIT ? next.slice(next.length - LOG_LIMIT) : next;
  });
}

/** 合并 set_log 返回的最新 200 条 UI 日志：按服务端 id 去重排序，保留本地 UI 操作日志。 */
export function applyServerLogBatch(items: unknown[]): void {
  const incoming: LogEntry[] = [];
  for (const raw of items) {
    if (!raw || typeof raw !== "object") continue;
    const r = raw as Record<string, unknown>;
    const message = typeof r.message === "string" ? r.message : "";
    if (!message) continue;
    const seq = typeof r.id === "number" && r.id > 0 ? r.id : undefined;
    incoming.push({
      id: nextLogId++,
      seq,
      time: extractLogTime(r.time) ?? nowTimeStr(),
      level: normalizeLogLevel(r.level),
      message,
    });
  }
  logs.update((prev) => {
    const locals = prev.filter((e) => typeof e.seq !== "number");
    const bySeq = new Map<number, LogEntry>();
    for (const e of prev) {
      if (typeof e.seq === "number") bySeq.set(e.seq, e);
    }
    for (const e of incoming) {
      if (typeof e.seq === "number") bySeq.set(e.seq, e);
    }
    const serverEntries = [...bySeq.values()]
      .sort((a, b) => (a.seq ?? 0) - (b.seq ?? 0))
      .slice(-200);
    serverLogSeen = new Set(
      serverEntries
        .map((e) => e.seq)
        .filter((v): v is number => typeof v === "number"),
    );
    return [...locals, ...serverEntries].slice(-LOG_LIMIT);
  });
}

export function clearLogs(): void {
  logs.set([]);
  appendLog("info", "日志已清空");
  pushToast("日志已清空", "info", { id: "logs-clear" });
}

export async function copyLogsToClipboard(): Promise<void> {
  const list = logs();
  const text = list.map((l) => `${l.time} ${l.message}`).join("\n");
  try {
    await Clipboard.write({ text: text || "(空)" });
    appendLog("info", `已复制 ${list.length} 条日志到剪贴板`);
    pushToast(`已复制 ${list.length} 条日志`, "ok", { id: "clipboard" });
  } catch (e) {
    appendLog("warn", `剪贴板不可用（Mock 环境）: ${String(e)}`);
    pushToast("剪贴板不可用", "warn", { id: "clipboard" });
  }
}

export function applyColorScheme(pref: ColorSchemePref, persist = true): void {
  colorSchemePref.set(pref);
  try {
    setColorScheme(pref);
  } catch {
    // 忽略不支持环境的设置异常。
  }
  if (persist) savePrefsNow();
}

export function updatePanelSizes(
  nextSidebar?: number,
  nextMonitor?: number,
  nextPreview?: number,
): void {
  if (typeof nextSidebar === "number") sidebarWidth.set(Math.round(nextSidebar));
  if (typeof nextMonitor === "number") monitorWidth.set(Math.round(nextMonitor));
  if (typeof nextPreview === "number") previewHeight.set(Math.round(nextPreview));
  savePrefsNow();
}

export function selectPage(page: NavPage): void {
  activePage.set(page);
}

export function selectHome(): void {
  selectPage("home");
}

export function selectFormation(): void {
  selectPage("formation");
}

export function selectGallery(): void {
  selectPage("gallery");
}

export function selectSettings(): void {
  selectPage("settings");
}

export function selectPerf(): void {
  selectPage("perf");
}

// ---------------------------------------------------------------- 性能监控（WS 增量 + REST 历史 + Mock）

const PERF_SAMPLE_CAP = 300;
const PERF_POLL_MS = 1000;

function emptyPerfStats(): PerfStats {
  return {
    cores: 0,
    cpu_avg: 0,
    cpu_peak: 0,
    mem_avg: 0,
    mem_peak: 0,
    capture_avg: 0,
    capture_peak: 0,
    post_avg: 0,
    post_peak: 0,
    frame_avg: 0,
    frame_peak: 0,
    match_avg: 0,
    match_peak: 0,
    ocr_avg: 0,
    ocr_peak: 0,
    fps_avg: 0,
    fps_peak: 0,
    skip_rate: 0,
    match_hit_rate: 0,
    ocr_hit_rate: 0,
    ocr_batch_ratio: 0,
    prefilter_skip: 0,
    taps: 0,
    batch_parallel_rate: 0,
    ocr_batch_calls: 0,
    ocr_batch_rois: 0,
    proc_peak_ws_mb: 0,
    commit_mb: 0,
    cycle: {
      total_avg: 0,
      total_peak: 0,
      phase_avg: [0, 0, 0, 0, 0, 0, 0, 0],
      phase_peak: [0, 0, 0, 0, 0, 0, 0, 0],
      cycles: 0,
      counters: [0, 0, 0, 0],
    },
  };
}

function buildMockPerfSeries(
  count: number,
  seed: number,
  startMs: number,
): { samples: PerfSample[]; stats: PerfStats } {
  const samples: PerfSample[] = [];
  let cpuSum = 0;
  let cpuPeak = 0;
  let memSum = 0;
  let memPeak = 0;
  let capSum = 0;
  let capPeak = 0;
  let postSum = 0;
  let postPeak = 0;
  let frameSum = 0;
  let framePeak = 0;
  let matchSum = 0;
  let matchPeak = 0;
  let ocrSum = 0;
  let ocrPeak = 0;
  let ocrCount = 0;
  let fpsSum = 0;
  let fpsPeak = 0;

  for (let i = 0; i < count; i += 1) {
    const w = i * 0.55 + seed;
    const cpu = Number((7.5 + Math.sin(w) * 3.1 + Math.cos(w * 0.43) * 1.6 + (i % 7 === 0 ? 4.2 : 0)).toFixed(1));
    const mem = Number((142 + Math.min(28, i * 0.9) + Math.sin(w * 0.6) * 2.4).toFixed(1));
    const cap = Number((18.5 + Math.sin(w * 0.9) * 4.5 + (i % 5 === 0 ? 6.0 : 0)).toFixed(1));
    const post = Number((4.8 + Math.cos(w * 1.1) * 1.3).toFixed(1));
    const frame = cap + post;
    const match = Number((3.6 + Math.abs(Math.sin(w * 0.7)) * 2.4).toFixed(1));
    const hasOcr = i % 3 !== 1;
    const ocr = hasOcr ? Number((28 + Math.abs(Math.cos(w * 0.8)) * 18 + (i % 9 === 0 ? 12 : 0)).toFixed(1)) : null;
    const fps = Number((9.2 + Math.sin(w * 0.5) * 1.4).toFixed(1));
    const sample: PerfSample = {
      t_ms: startMs + i * 1000,
      elapsed_ms: (i + 1) * 1000,
      cpu_pct: Math.max(0.5, cpu),
      cpu_cores: Number((Math.max(0.5, cpu) * 0.16).toFixed(2)),
      mem_mb: mem,
      proc_peak_ws_mb: Math.max(memPeak, mem + 3.2),
      commit_mb: Number((mem + 56.4).toFixed(1)),
      capture_ms: cap,
      post_ms: post,
      match_ms: match,
      ocr_ms: ocr,
      fps: Math.max(1, fps),
      skip_rate: Number((0.28 + Math.sin(w * 0.35) * 0.12).toFixed(2)),
      batch_parallel_rate: 0.76,
      ocr_batch_rois: hasOcr ? 6 : 0,
      ocr_batch_calls: hasOcr ? 2 : 0,
      cycle: {
        total_avg: Number((4200 + Math.sin(w) * 650).toFixed(0)),
        phase_avg: [640, 820, 1480, 760, 500, 0, 0, 0],
      },
    };
    samples.push(sample);
    cpuSum += sample.cpu_pct;
    cpuPeak = Math.max(cpuPeak, sample.cpu_pct);
    memSum += mem;
    memPeak = Math.max(memPeak, mem);
    capSum += cap;
    capPeak = Math.max(capPeak, cap);
    postSum += post;
    postPeak = Math.max(postPeak, post);
    frameSum += frame;
    framePeak = Math.max(framePeak, frame);
    matchSum += match;
    matchPeak = Math.max(matchPeak, match);
    if (ocr !== null) {
      ocrSum += ocr;
      ocrPeak = Math.max(ocrPeak, ocr);
      ocrCount += 1;
    }
    fpsSum += sample.fps;
    fpsPeak = Math.max(fpsPeak, sample.fps);
  }
  const n = Math.max(1, samples.length);
  const stats: PerfStats = {
    cores: 16,
    cpu_avg: cpuSum / n,
    cpu_peak: cpuPeak,
    mem_avg: memSum / n,
    mem_peak: memPeak,
    capture_avg: capSum / n,
    capture_peak: capPeak,
    post_avg: postSum / n,
    post_peak: postPeak,
    frame_avg: frameSum / n,
    frame_peak: framePeak,
    match_avg: matchSum / n,
    match_peak: matchPeak,
    ocr_avg: ocrCount > 0 ? ocrSum / ocrCount : 0,
    ocr_peak: ocrPeak,
    fps_avg: fpsSum / n,
    fps_peak: fpsPeak,
    skip_rate: 0.31,
    match_hit_rate: 0.42,
    ocr_hit_rate: 0.68,
    ocr_batch_ratio: 0.84,
    prefilter_skip: 148,
    taps: 34,
    batch_parallel_rate: 0.76,
    ocr_batch_calls: ocrCount * 2,
    ocr_batch_rois: ocrCount * 6,
    proc_peak_ws_mb: memPeak + 3.2,
    commit_mb: memPeak + 56.4,
    cycle: {
      total_avg: 4200,
      total_peak: 5480,
      phase_avg: [640, 820, 1480, 760, 500, 0, 0, 0],
      phase_peak: [890, 1120, 1960, 980, 710, 0, 0, 0],
      cycles: 9,
      counters: [12, 27, 0, 0],
    },
  };
  return { samples, stats };
}

function buildMockPerfSeed(): {
  snapshot: PerfSnapshot;
  runs: PerfRunSummary[];
  histories: Record<number, PerfHistory>;
} {
  const now = Date.now();
  const r12 = buildMockPerfSeries(28, 0.3, now - 180_000);
  const r11 = buildMockPerfSeries(20, 1.9, now - 900_000);
  const r10 = buildMockPerfSeries(24, 3.4, now - 2_400_000);
  return {
    snapshot: {
      running: false,
      sampling: false,
      interval_ms: 1000,
      run_id: 12,
      sample_count: r12.samples.length,
      resync: true,
      samples: r12.samples,
      stats: r12.stats,
    },
    runs: [
      {
        run_id: 12,
        task_name: "自动刷本",
        started_ms: now - 180_000,
        ended_ms: now - 152_000,
        sample_count: r12.samples.length,
        cpu_avg: r12.stats.cpu_avg,
        cpu_peak: r12.stats.cpu_peak,
        mem_peak: r12.stats.mem_peak,
        frame_avg: r12.stats.frame_avg,
        match_avg: r12.stats.match_avg,
        ocr_avg: r12.stats.ocr_avg,
      },
      {
        run_id: 11,
        task_name: "一键日常",
        started_ms: now - 900_000,
        ended_ms: now - 880_000,
        sample_count: r11.samples.length,
        cpu_avg: r11.stats.cpu_avg,
        cpu_peak: r11.stats.cpu_peak,
        mem_peak: r11.stats.mem_peak,
        frame_avg: r11.stats.frame_avg,
        match_avg: r11.stats.match_avg,
        ocr_avg: r11.stats.ocr_avg,
      },
      {
        run_id: 10,
        task_name: "通用活动流程",
        started_ms: now - 2_400_000,
        ended_ms: now - 2_376_000,
        sample_count: r10.samples.length,
        cpu_avg: r10.stats.cpu_avg,
        cpu_peak: r10.stats.cpu_peak,
        mem_peak: r10.stats.mem_peak,
        frame_avg: r10.stats.frame_avg,
        match_avg: r10.stats.match_avg,
        ocr_avg: r10.stats.ocr_avg,
      },
    ],
    histories: {
      12: { run_id: 12, task_name: "自动刷本", sample_count: r12.samples.length, resync: true, ...r12 },
      11: { run_id: 11, task_name: "一键日常", sample_count: r11.samples.length, resync: true, ...r11 },
      10: { run_id: 10, task_name: "通用活动流程", sample_count: r10.samples.length, resync: true, ...r10 },
    },
  };
}

const initialMockPerf = FORCE_MOCK_MODE ? buildMockPerfSeed() : null;
export const perfSnapshot = signal<PerfSnapshot | null>(initialMockPerf?.snapshot ?? null);
export const perfSamples = signal<PerfSample[]>(initialMockPerf?.snapshot.samples ?? []);
export const perfRuns = signal<PerfRunSummary[]>(initialMockPerf?.runs ?? []);
export const perfHistory = signal<PerfHistory | null>(null);
export const perfLoading = signal(false);
export const perfError = signal("");

let perfWant = false;
let perfPollTimer: ReturnType<typeof setInterval> | undefined;
let perfFetching = false;
let perfRunId = initialMockPerf?.snapshot.run_id ?? 0;
let perfSampleCount = initialMockPerf?.snapshot.sample_count ?? 0;

function applyPerfSnapshot(snap: PerfSnapshot): void {
  const isNewRun = snap.run_id !== perfRunId;
  if (snap.resync || isNewRun || perfSamples().length === 0) {
    perfSamples.set(snap.samples.slice(-PERF_SAMPLE_CAP));
  } else if (snap.samples.length > 0) {
    const merged = [...perfSamples(), ...snap.samples];
    perfSamples.set(merged.slice(-PERF_SAMPLE_CAP));
  }
  perfRunId = snap.run_id;
  perfSampleCount = snap.sample_count;
  perfSnapshot.set(snap);
  perfError.set("");
}

export async function refreshPerfNow(forceFull = false): Promise<void> {
  if (backendMode() === "mock") {
    if (!perfSnapshot()) {
      const seed = buildMockPerfSeed();
      perfRunId = seed.snapshot.run_id;
      perfSampleCount = seed.snapshot.sample_count;
      perfSnapshot.set(seed.snapshot);
      perfSamples.set(seed.snapshot.samples);
      perfRuns.set(seed.runs);
    }
    return;
  }
  if (perfFetching) return;
  perfFetching = true;
  const since = forceFull ? 0 : perfSampleCount;
  const runId = forceFull ? 0 : perfRunId;
  try {
    let snap: PerfSnapshot;
    const sock = uiSocket;
    if (sock && sock.state() === "connected") {
      const res = await sock.sendCommand("perf", {
        since,
        run_id: runId,
        limit: PERF_SAMPLE_CAP,
      });
      snap = res.data as PerfSnapshot;
    } else {
      snap = await apiFetchPerf(
        backendBaseUrl(),
        { since, run_id: runId, limit: PERF_SAMPLE_CAP },
        backendToken() || undefined,
      );
    }
    if (snap && typeof snap === "object" && Array.isArray(snap.samples)) {
      applyPerfSnapshot(snap);
    }
  } catch (e) {
    perfError.set(e instanceof Error ? e.message : String(e));
  } finally {
    perfFetching = false;
  }
}

export async function loadPerfRuns(): Promise<void> {
  if (backendMode() === "mock") {
    if (perfRuns().length === 0) {
      perfRuns.set(buildMockPerfSeed().runs);
    }
    return;
  }
  perfLoading.set(true);
  try {
    const res = await apiFetchPerfRuns(backendBaseUrl(), backendToken() || undefined);
    perfRuns.set(Array.isArray(res.runs) ? res.runs : []);
    perfError.set("");
  } catch (e) {
    perfError.set(e instanceof Error ? e.message : String(e));
  } finally {
    perfLoading.set(false);
  }
}

export async function loadPerfHistory(runId: number): Promise<void> {
  if (backendMode() === "mock") {
    const seed = buildMockPerfSeed();
    const hit = seed.histories[runId];
    perfHistory.set(hit ?? null);
    return;
  }
  perfLoading.set(true);
  try {
    const res = await apiFetchPerfHistory(
      backendBaseUrl(),
      { run_id: runId, since: 0, limit: PERF_SAMPLE_CAP },
      backendToken() || undefined,
    );
    perfHistory.set(res);
    perfError.set("");
  } catch (e) {
    perfError.set(e instanceof Error ? e.message : String(e));
  } finally {
    perfLoading.set(false);
  }
}

export function applyPerfWant(want: boolean): void {
  if (want === perfWant) return;
  perfWant = want;
  if (!want) {
    if (perfPollTimer !== undefined) {
      clearInterval(perfPollTimer);
      perfPollTimer = undefined;
    }
    return;
  }
  void refreshPerfNow(true);
  if (backendMode() === "mock") return;
  perfPollTimer = setInterval(() => {
    void refreshPerfNow(false);
  }, PERF_POLL_MS);
}

export function getPerfStatsFallback(): PerfStats {
  return perfSnapshot()?.stats ?? emptyPerfStats();
}

export function selectTask(id: string): void {
  const list = tasks();
  const tid = list.some((t) => t.id === id) ? id : (list[0]?.id ?? id);
  selectedTaskId.set(tid);
  activePage.set("task");
  savePrefsNow();
}

export function updateAccountProfile(
  next: Partial<AccountProfile>,
  opts?: { silent?: boolean; toast?: string },
): void {
  accountProfile.update((prev) => ({
    ...prev,
    ...next,
  }));
  saveProfileNow();
  const cur = accountProfile();
  if (!opts?.silent) {
    appendLog("info", `已更新御主资料：${cur.masterName} (Lv.${cur.level})`);
    pushToast(opts?.toast ?? `已更新御主资料：${cur.masterName}`, "ok", { id: "profile" });
  } else if (opts.toast) {
    pushToast(opts.toast, "info", { id: "hero-banner" });
  }
}

export async function copyUidToClipboard(rawUid?: string): Promise<void> {
  const uid = (rawUid ?? (backendMode() === "real" ? "" : accountProfile().uid)).trim();
  if (!uid) {
    appendLog("warn", "当前未识别 UID");
    pushToast("当前未识别 UID", "warn", { id: "clipboard" });
    return;
  }
  try {
    await Clipboard.write({ text: uid });
    appendLog("info", `已复制 UID：${uid}`);
    pushToast(`已复制 UID：${uid}`, "ok", { id: "clipboard" });
  } catch (e) {
    appendLog("warn", `剪贴板不可用（Mock 环境）: ${String(e)}`);
    pushToast("剪贴板不可用", "warn", { id: "clipboard" });
  }
}

export function toggleGroupCollapsed(group: string): void {
  collapsedGroups.update((prev) => ({
    ...prev,
    [group]: !prev[group],
  }));
}

export function setTaskOption(taskId: string, key: string, value: string): void {
  taskOptsMap.update((prev) => ({
    ...prev,
    [taskId]: {
      ...(prev[taskId] ?? {}),
      [key]: value,
    },
  }));
  saveOptsNow();
}

export function resetTaskOptions(taskId: string): void {
  const def = tasks().find((t) => t.id === taskId);
  if (!def) return;
  const defaults: Record<string, string> = {};
  for (const o of def.options ?? []) {
    defaults[o.key] = o.default ?? "";
  }
  taskOptsMap.update((prev) => ({
    ...prev,
    [taskId]: defaults,
  }));
  saveOptsNow();
  appendLog("info", `已恢复「${def.name}」默认参数`);
  pushToast(`已恢复「${def.name}」默认参数`, "ok", { id: "task-opts" });
}

export function resetAllCache(): void {
  taskOptsMap.set(buildDefaultOptsMap());
  collapsedGroups.set(buildDefaultCollapsedGroups());
  accountProfile.set({ ...DEFAULT_ACCOUNT_PROFILE });
  activePage.set("home");
  sidebarWidth.set(DEFAULT_PREFS.sidebarWidth);
  monitorWidth.set(DEFAULT_PREFS.monitorWidth);
  previewHeight.set(DEFAULT_PREFS.previewHeight);
  backendBaseUrl.set(DEFAULT_PREFS.baseUrl);
  backendToken.set("");
  autoConnectLastDevice.set(DEFAULT_PREFS.autoConnectLastDevice);
  lastDeviceSerial.set("");
  applyColorScheme("light");
  persistUiSettingsNow();
  appendLog("info", "已重置所有本地缓存与窗口布局比例");
  pushToast("已重置本地缓存与布局比例", "ok", { id: "cache-reset" });
  reconnectBackend();
}

export function refreshDevices(): void {
  if (backendMode() === "real") {
    void (async () => {
      try {
        const list = await apiFetchDevices(backendBaseUrl(), backendToken() || undefined);
        devices.set(list);
        appendLog("info", `设备枚举完成：${list.length} 台`);
      } catch (err) {
        appendLog("error", `枚举设备失败：${errText(err)}`);
      }
    })();
    return;
  }
  appendLog("info", "Mock 枚举设备完成：mumu:0 (就绪), 127.0.0.1:7555 (就绪), 2 台异常");
}

async function connectDeviceReal(serial: string, opts?: { silent?: boolean }): Promise<void> {
  const silent = opts?.silent ?? false;
  try {
    await runRealCommand("connect", { serial }, () =>
      apiConnectDevice(serial, backendBaseUrl(), backendToken() || undefined),
    );
    wsLastError.set("");
    if (!silent) devicePopoverOpen.set(false);
    if (serial.trim()) rememberLastDevice(serial);
    if (!silent) {
      appendLog("info", `已请求连接设备 ${serial || "(自动选择)"}`);
      pushToast(`已请求连接 ${serial || "(自动选择)"}`, "info", { id: "device" });
    } else {
      pushToast(`已自动连接上次设备 ${serial}`, "ok", { id: "device" });
    }
    try {
      const list = await apiFetchDevices(backendBaseUrl(), backendToken() || undefined);
      if (Array.isArray(list) && list.length > 0) {
        devices.set(list);
        const cur = list.find((d) => d.current);
        if (cur?.serial) rememberLastDevice(cur.serial);
      }
    } catch {
      // 设备列表刷新失败不阻塞连接结果。
    }
  } catch (err) {
    wsLastError.set(errText(err));
    appendLog("error", `连接设备失败：${errText(err)}`);
    pushToast(`连接设备失败：${errText(err)}`, "error", { id: "device" });
  }
}

export function connectDevice(serial: string): void {
  if (backendMode() === "real") {
    void connectDeviceReal(serial);
    return;
  }
  const list = devices();
  const target =
    serial === ""
      ? list.find((d) => d.state === "device")
      : list.find((d) => d.serial === serial);

  if (!target) {
    appendLog("error", `连接失败：未找到设备 ${serial || "(自动选择)"}`);
    pushToast(`未找到设备 ${serial || "(自动选择)"}`, "error", { id: "device" });
    return;
  }
  if (target.state === "unauthorized") {
    appendLog(
      "error",
      `设备 ${target.serial} 未授权 (unauthorized)，请在手机屏幕点「允许 USB 调试」后重试`,
    );
    pushToast(`设备 ${target.serial} 未授权，请允许 USB 调试`, "warn", { id: "device" });
    return;
  }
  if (target.state === "offline") {
    appendLog("error", `设备 ${target.serial} 离线 (offline)，请检查数据线或无线调试`);
    pushToast(`设备 ${target.serial} 离线`, "error", { id: "device" });
    return;
  }

  devices.set(list.map((d) => ({ ...d, current: d.serial === target.serial })));
  rememberLastDevice(target.serial);
  status.update((s) => ({
    ...s,
    connected: true,
    device: target.serial,
    updated_at: nowTimeStr(),
  }));
  devicePopoverOpen.set(false);
  captureFrame(false);
  appendLog(
    "info",
    `已连接设备 ${target.serial}（${target.kind === "mumu" ? "MuMu 高速通道" : "ADB 通道"}）`,
  );
  pushToast(`已连接 ${target.serial}`, "ok", { id: "device" });
}

export function captureFrame(withLog = true): void {
  if (backendMode() === "real") {
    if (withLog) appendLog("info", "已请求抓帧刷新预览");
    manualCapturePending = true;
    if (manualCaptureTimer !== undefined) clearTimeout(manualCaptureTimer);
    manualCaptureTimer = setTimeout(() => {
      manualCapturePending = false;
      manualCaptureTimer = undefined;
    }, 3000);
    void (async () => {
      const sock = uiSocket;
      try {
        if (!sock || sock.state() !== "connected") {
          throw new UiSocketCommandError("WebSocket 未连接", "not_connected");
        }
        sock.resetFrameSeq();
        await sock.sendCommand("capture");
        wsLastError.set("");
      } catch (err) {
        if (
          err instanceof UiSocketCommandError &&
          (err.code === "not_connected" ||
            err.code === "transport" ||
            err.code === "closed")
        ) {
          try {
            const { seq } = await fetchScreenshotInfo(
              backendBaseUrl(),
              backendToken() || undefined,
            );
            if (seq > 0) {
              manualCapturePending = false;
              if (manualCaptureTimer !== undefined) {
                clearTimeout(manualCaptureTimer);
                manualCaptureTimer = undefined;
              }
              setHttpFrame(screenshotUrl(backendBaseUrl(), seq), seq);
            }
            wsLastError.set("");
            return;
          } catch (restErr) {
            wsLastError.set(errText(restErr));
            appendLog("warn", `抓帧失败：${errText(restErr)}`);
            pushToast(`抓帧失败：${errText(restErr)}`, "warn", { id: "capture" });
            return;
          }
        }
        wsLastError.set(errText(err));
        appendLog("warn", `抓帧失败：${errText(err)}`);
        pushToast(`抓帧失败：${errText(err)}`, "warn", { id: "capture" });
      }
    })();
    return;
  }
  const nextSeq = shotSeq() + 1;
  shotSeq.set(nextSeq);
  const st = status();
  mockScene.set(
    buildMockScene(st.task_id || "idle", st.stage, st.turn, nextSeq),
  );
  if (withLog) {
    appendLog("info", `已抓帧刷新预览（seq=${nextSeq}）`);
    pushToast(`已抓帧刷新预览（#${nextSeq}）`, "info", { id: "capture", timeout: 1600 });
  }
}

export function reloadTemplates(): void {
  if (backendMode() === "real") {
    void (async () => {
      try {
        const res = await runRealCommand("reload", undefined, () =>
          apiReloadTemplates(backendBaseUrl(), backendToken() || undefined),
        );
        wsLastError.set("");
        const obj = res as { data?: unknown; count?: unknown } | null;
        const data = (obj && obj.data !== undefined ? obj.data : res) as
          | { count?: unknown }
          | null;
        const count =
          typeof data?.count === "number"
            ? data.count
            : typeof obj?.count === "number"
              ? obj.count
              : null;
        const msg =
          count !== null
            ? `模板热重载完成：重数 ${count} 个模板文件`
            : "模板热重载完成";
        appendLog("info", msg);
        pushToast(msg, "ok", { id: "reload-templates" });
      } catch (err) {
        wsLastError.set(errText(err));
        appendLog("error", `模板热重载失败：${errText(err)}`);
        pushToast(`模板热重载失败：${errText(err)}`, "error", { id: "reload-templates" });
      }
    })();
    return;
  }
  appendLog("info", "模板热重载完成：清空缓存并重数 3813 个模板文件（Mock）");
  pushToast("模板热重载完成（3813 个）", "ok", { id: "reload-templates" });
}

function clearRunnerTimer(): void {
  if (runnerTimer !== undefined) {
    clearInterval(runnerTimer);
    runnerTimer = undefined;
  }
}

export function stopTask(reason = "已请求停止任务"): void {
  if (!isRunning() && runnerTimer === undefined) return;
  if (backendMode() === "real") {
    clearRunnerTimer();
    const prevName = status().task_name || "任务";
    status.update((s) => ({
      ...s,
      task_id: "",
      task_name: "",
      stage: "已停止",
      turn: 0,
      progress: "",
      updated_at: nowTimeStr(),
    }));
    taskProgressRatio.set(null);
    stopRunClock("已停止");
    mockScene.set(buildMockScene("idle", "已停止", 0, shotSeq()));
    lastTaskSummary.set(`上次：${prevName} · 已停止`);
    appendLog("info", `${reason}：${prevName} 结束`);
    void (async () => {
      try {
        await runRealCommand("stop", undefined, () =>
          apiStopTask(backendBaseUrl(), backendToken() || undefined),
        );
        wsLastError.set("");
      } catch (err) {
        wsLastError.set(errText(err));
        appendLog("error", `停止任务失败：${errText(err)}`);
      pushToast(`停止失败：${errText(err)}`, "error", { id: "task-error" });
      }
    })();
    return;
  }
  clearRunnerTimer();
  const prevName = status().task_name || "任务";
  status.update((s) => ({
    ...s,
    task_id: "",
    task_name: "",
    stage: "已停止",
    turn: 0,
    progress: "",
    updated_at: nowTimeStr(),
  }));
  taskProgressRatio.set(null);
  stopRunClock("已停止");
  mockScene.set(buildMockScene("idle", "已停止", 0, shotSeq()));
  lastTaskSummary.set(`上次：${prevName} · 已停止`);
  appendLog("info", `${reason}：${prevName} 结束`);
}

function finishTaskClean(taskName: string, detail: string): void {
  clearRunnerTimer();
  status.update((s) => ({
    ...s,
    task_id: "",
    task_name: "",
    stage: "已完成",
    turn: 0,
    progress: "",
    updated_at: nowTimeStr(),
  }));
  taskProgressRatio.set(null);
  stopRunClock("已完成");
  mockScene.set(buildMockScene("idle", "待命", 0, shotSeq()));
  if (taskName === "自动刷本") {
    todayRuns.update((n) => n + 1);
  }
  lastTaskSummary.set(`上次：${taskName} · 已完成`);
  appendLog("info", detail);
  appendLog("info", `任务 ${taskName} 结束`);
}

export async function startTask(taskIdOverride?: string): Promise<void> {
  const tid = taskIdOverride ?? selectedTaskId();
  if (tid === "preview") livePreviewEnabled.set(true);
  const def = tasks().find((t) => t.id === tid);
  if (!def) return;

  if (isRunning()) {
    const msg = `当前正在执行「${status().task_name}」，请先停止后再启动新任务`;
    appendLog("warn", msg);
    pushToast(msg, "warn", { id: "task-busy" });
    return;
  }

  const dev = currentDevice();
  if (!dev && backendMode() === "mock") {
    connectDevice("");
  }

  const stored = taskOptsMap()[tid] ?? {};
  const defaults = defaultsForTask(def);
  const opts: Record<string, string> = {};
  for (const key of Object.keys(defaults)) {
    opts[key] = stored[key] ?? defaults[key];
  }
  for (const key of Object.keys(stored)) {
    if (!(key in opts)) opts[key] = stored[key];
  }
  // 对高影响 / 消耗资源任务弹原生 AlertDialog 确认（任务级 + 选项动态风险）。
  const riskMsgs: string[] = [];
  const val = (k: string) => opts[k] ?? "";
  const dryOpt = def.options?.find((o) => o.key === "dry_run");
  if (dryOpt?.default === "true" && val("dry_run") === "false") {
    riskMsgs.push(`已关闭「${dryOpt.label}」：将实际执行资源/道具操作（骨架阶段仍可能因缺模板 fail-closed）。`);
  }
  if (val("paid_story") === "true") {
    riskMsgs.push("将消耗 1 个有偿圣晶石进行每日 1 石单抽。");
  }
  if (val("confirm_paid_fp") === "true") {
    riskMsgs.push("将允许消耗友情点进行付费友情召唤补给。");
  }
  if (val("confirm_tickets") === "true") {
    riskMsgs.push("将消耗呼符抽取当前卡池。");
  }
  if (val("confirm_burn") === "true") {
    riskMsgs.push("将允许执行灵基变还（白名单外与锁定资产仍硬性保留）。");
  }
  if (tid === "flow:prism_shop" && val("dry_run") === "false") {
    riskMsgs.push("魔力棱镜商店将按白名单实际购买（非 dry_run）：余额、库存、价格或预算不明时会停手。");
  }
  if (
    tid === "flow:event_quest" &&
    (val("claim_event_shop") === "true" || val("shop_dry_run") === "false")
  ) {
    riskMsgs.push("活动商店白名单兑换已启用/关闭 dry_run：将按预算与保留余额消耗活动货币。");
  }
  if (
    tid === "flow:bond_cycle" &&
    val("bond_action") === "dreamfire" &&
    val("bond_servants").trim() !== ""
  ) {
    riskMsgs.push("满羁绊时将对白名单从者消耗梦火续上限（资格/库存不明一律 fail-closed）。");
  }
  const confirmParts = [def.confirmText, ...riskMsgs].filter(
    (v): v is string => typeof v === "string" && v.trim() !== "",
  );
  const confirmMsg = confirmParts.length > 0 ? Array.from(new Set(confirmParts)).join("\n") : undefined;
  if (confirmMsg) {
    try {
      const res = await AlertDialog.show({
        title: `确认执行「${def.name}」`,
        description: confirmMsg,
        actions: [
          { id: "cancel", label: "取消", role: "cancel" },
          { id: "ok", label: "确认执行", role: "destructive" },
        ],
      });
      if (res.action !== "ok") {
        appendLog("info", `已取消启动「${def.name}」`);
        pushToast(`已取消启动「${def.name}」`, "info", { id: "task-cancel" });
        return;
      }
    } catch {
      // 无弹窗环境放行或取消。
    }
  }

  if (tid === "close-game" && currentDevice()?.kind === "mumu") {
    appendLog("warn", "当前使用 MuMu 高速通道，close-game 仅支持 ADB 设备（Mock 跳过强停）");
  }

  if (backendMode() === "real") {
    const targetRuns = tid === "farm" ? Math.max(0, Number(opts.times || "0") || 0) : 0;
    taskProgressRatio.set(null);
    beginRunMetrics(def.name, targetRuns);
    if (tid !== "preview") compactTab.set("monitor");
    status.update((s) => ({
      ...s,
      task_id: def.id,
      task_name: def.name,
      stage: "启动中",
      turn: 0,
      progress: "",
      updated_at: nowTimeStr(),
    }));
    appendLog("info", `开始任务 ${def.name}`);
    try {
      await runRealCommand("start", { task_id: tid, opts: { ...opts } }, () =>
        apiStartTask(tid, opts, backendBaseUrl(), backendToken() || undefined),
      );
      wsLastError.set("");
    } catch (err) {
      wsLastError.set(errText(err));
      appendLog("error", `启动任务失败：${errText(err)}`);
      pushToast(`启动失败：${errText(err)}`, "error", { id: "task-error" });
      stopRunClock("启动失败");
      status.update((s) =>
        s.task_id === def.id
          ? {
              ...s,
              task_id: "",
              task_name: "",
              stage: "待命",
              turn: 0,
              progress: "",
              updated_at: nowTimeStr(),
            }
          : s,
      );
    }
    return;
  }

  const targetRuns =
    tid === "farm" ? Math.max(1, Number(opts.times || "1") || 1) : 0;
  beginRunMetrics(def.name, targetRuns);
  if (tid !== "preview") compactTab.set("monitor");
  status.update((s) => ({
    ...s,
    task_id: def.id,
    task_name: def.name,
    stage: "启动中",
    turn: 0,
    progress: "",
    updated_at: nowTimeStr(),
  }));
  appendLog("info", `开始任务 ${def.name}`);

  // 骨架占位任务：对齐 engine.zig stubLoop 行为，告警后收尾。
  if (!def.implemented) {
    taskProgressRatio.set(null);
    appendLog("warn", `「${def.name}」尚未实现（骨架占位，计划 ${def.phase}）`);
    runnerTimer = setTimeout(() => {
      finishTaskClean(def.name, `骨架任务 ${def.id} 占位流程收尾`);
    }, 350) as unknown as ReturnType<typeof setInterval>;
    return;
  }

  // 实时预览任务：持续刷新 Mock seq。
  if (tid === "preview") {
    const rawInterval = Number(opts.interval || "300");
    const interval = Number.isFinite(rawInterval)
      ? Math.min(2000, Math.max(200, rawInterval))
      : 300;
    status.update((s) => ({ ...s, stage: `实时采样 (${interval}ms)` }));
    appendLog("info", `preview 已启动（采样间隔 ${interval}ms，按 seq 去重预览）`);
    runnerTimer = setInterval(() => {
      captureFrame(false);
      status.update((s) => ({ ...s, updated_at: nowTimeStr() }));
    }, interval);
    return;
  }

  // 单次截图任务。
  if (tid === "screenshot") {
    captureFrame(false);
    runnerTimer = setTimeout(() => {
      finishTaskClean(
        def.name,
        `Mock PNG 已生成：debug/screencap/screenshot-${Date.now()}.png`,
      );
    }, 280) as unknown as ReturnType<typeof setInterval>;
    return;
  }

  // 自动刷本：模拟 1..N 场 × 3 回合的真实战斗阶段推进。
  if (tid === "farm") {
    const totalTimes = Math.max(1, Number(opts.times || "1") || 1);
    const strat = opts.strategy || "auto";
    const prof = opts.battle_profile || "fast";
    const preset = opts.preset ? ` · 预设 ${opts.preset}` : "";
    let step = 0;
    const totalSteps = totalTimes * 4;
    appendLog(
      "info",
      `farm 启动：计划 ${totalTimes} 场，策略 ${strat}(${prof})${preset}，关卡 ${opts.quest || "手动当前关"}`,
    );

    runnerTimer = setInterval(() => {
      step += 1;
      const battleIdx = Math.min(totalTimes, Math.floor((step - 1) / 4) + 1);
      const phaseIdx = (step - 1) % 4;
      const turnNum = phaseIdx === 0 ? 0 : phaseIdx;
      const stageMap = [
        `第 ${battleIdx}/${totalTimes} 场 · 助战筛选`,
        `第 ${battleIdx}/${totalTimes} 场 · Wave 1/3 选卡`,
        `第 ${battleIdx}/${totalTimes} 场 · Wave 2/3 宝具链`,
        `第 ${battleIdx}/${totalTimes} 场 · Wave 3/3 结算`,
      ];
      const nextStage = stageMap[phaseIdx];
      const nextSeq = shotSeq() + 1;
      shotSeq.set(nextSeq);
      taskProgressRatio.set(Math.min(1, step / totalSteps));
      runMetrics.update((prev) => ({
        ...prev,
        currentRun: battleIdx,
        targetRuns: totalTimes,
        lastStage: nextStage,
      }));
      status.update((s) => ({
        ...s,
        stage: nextStage,
        turn: turnNum,
        progress: `${battleIdx}/${totalTimes}`,
        updated_at: nowTimeStr(),
      }));
      mockScene.set(buildMockScene("farm", nextStage, turnNum, nextSeq));

      if (phaseIdx === 0) {
        appendLog("info", `[场次 ${battleIdx}/${totalTimes}] 识别助战列表，旗标锚点命中并进入关卡`);
      } else if (phaseIdx === 1) {
        appendLog("info", `Turn 1：检测技能就绪，执行 ${strat} 选卡评分（60 排列最优）`);
      } else if (phaseIdx === 2) {
        appendLog("info", `Turn 2：NP 充能达标，释放宝具 + 同色红链`);
      } else {
        appendLog("info", `Turn 3：战斗胜利，推进结算界面（第 ${battleIdx}/${totalTimes} 场完成）`);
      }

      if (step >= totalSteps) {
        finishTaskClean(def.name, `farm 完成全部 ${totalTimes} 场模拟战斗`);
      }
    }, 850);
    return;
  }

  // 一键日常 / 登录 / 单项召唤 / 强停等已接真任务通用推进模拟。
  const steps =
    tid === "daily"
      ? ["登录与公告处理", "每日免费友情 10 连", "常驻每日 1 抽", "日常汇总完成"]
      : tid === "login"
        ? ["拉起游戏包名", "跳过公告弹窗", "确认进入迦勒底主界面"]
        : ["检测目标界面模板", "执行自动点击确认", "等待界面恢复稳定"];

  let idx = 0;
  runnerTimer = setInterval(() => {
    const stText = steps[idx];
    const nextSeq = shotSeq() + 1;
    shotSeq.set(nextSeq);
    taskProgressRatio.set((idx + 1) / steps.length);
    runMetrics.update((prev) => ({
      ...prev,
      currentRun: idx + 1,
      targetRuns: steps.length,
      lastStage: stText,
    }));
    status.update((s) => ({
      ...s,
      stage: stText,
      turn: idx + 1,
      progress: `${idx + 1}/${steps.length}`,
      updated_at: nowTimeStr(),
    }));
    mockScene.set(buildMockScene(tid, stText, idx + 1, nextSeq));
    appendLog("info", `[${def.name}] ${stText}`);
    idx += 1;
    if (idx >= steps.length) {
      finishTaskClean(def.name, `「${def.name}」模拟流程全部完成`);
    }
  }, 750);
}
