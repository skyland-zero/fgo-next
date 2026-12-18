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
  fetchScreenshotInfo,
  fetchServantCatalog,
  fetchStatus as apiFetchStatus,
  fetchTasks as apiFetchTasks,
  reloadTemplates as apiReloadTemplates,
  screenshotUrl,
  startTask as apiStartTask,
  stopTask as apiStopTask,
} from "./api";
import {
  buildMockScene,
  DEFAULT_ACCOUNT_PROFILE,
  GROUP_ORDER,
  MOCK_DEVICES,
  MOCK_TASKS,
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
  Status,
  TaskDef,
  WsEventMessage,
  WsServerMessage,
} from "./types";
import { UiSocket, UiSocketCommandError, type UiSocketState } from "./ws";

export interface LogEntry {
  id: number;
  /** 服务端日志事件 id（用于补发/实时去重与排序）；本地 UI 日志为 undefined。 */
  seq?: number;
  time: string;
  level: "info" | "warn" | "error";
  message: string;
}

export type NavPage = "home" | "task" | "formation";
export type ColorSchemePref = "light" | "dark" | "system";
export type TaskFilterMode = "all" | "ready";
export type GroupFilterMode = "all" | "战斗相关" | "日常行为" | "基础流程" | "其他";

const LOG_LIMIT = 300;
const STORAGE_OPTS_KEY = "automation_mock_task_opts_v1";
const STORAGE_PREFS_KEY = "automation_ui_prefs_v9";
const STORAGE_PROFILE_KEY = "automation_account_profile_v1";
const STORAGE_NOTIFY_KEY = "automation_notify_draft_v1";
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

function buildDefaultOptsMap(): Record<string, Record<string, string>> {
  const map: Record<string, Record<string, string>> = {};
  for (const t of MOCK_TASKS) {
    const opts: Record<string, string> = {};
    for (const o of t.options ?? []) {
      opts[o.key] = o.default ?? "";
    }
    map[t.id] = opts;
  }
  return map;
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

export interface PersistedPrefs {
  baseUrl: string;
  token: string;
  colorScheme: ColorSchemePref;
  selectedTaskId: string;
  sidebarWidth: number;
  monitorWidth: number;
  previewHeight: number;
}

const DEFAULT_PREFS: PersistedPrefs = {
  baseUrl: DEFAULT_BASE_URL,
  token: "",
  colorScheme: "light",
  selectedTaskId: "farm",
  sidebarWidth: 154,
  monitorWidth: 176,
  previewHeight: 134,
};

// ---------------------------------------------------------------------------
// 全局响应式状态（Mock 驱动，不连真实后端）
// ---------------------------------------------------------------------------

export const backendBaseUrl = signal<string>(DEFAULT_PREFS.baseUrl);
export const backendToken = signal<string>(DEFAULT_PREFS.token);
export const colorSchemePref = signal<ColorSchemePref>(DEFAULT_PREFS.colorScheme);

/** 主通道模式：默认 Mock（无后端/测试环境），WebSocket 连接成功后切入 real。 */
export type BackendMode = "mock" | "real";
export const backendMode = signal<BackendMode>("mock");
export const wsConnectionState = signal<UiSocketState>("idle");
export const wsLastError = signal<string>("");

export const devices = signal<DeviceInfo[]>(MOCK_DEVICES.map((d) => ({ ...d })));
export const tasks = signal<MockTaskMeta[]>(MOCK_TASKS);
export const activePage = signal<NavPage>("home");
export const selectedTaskId = signal<string>(DEFAULT_PREFS.selectedTaskId);
export const accountProfile = signal<AccountProfile>({
  ...DEFAULT_ACCOUNT_PROFILE,
});
export const profileDialogOpen = signal<boolean>(false);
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

export const shotSeq = signal<number>(1);
/** 真实 JPEG 预览的 Blob URL（或 REST 兜底 URL）；Mock 模式保持 null。 */
export const frameUrl = signal<string | null>(null);
/** 用户手动开启的实时画面开关（默认关闭）；需同时满足界面可见/WS 已连接才订阅。 */
export const livePreviewEnabled = signal<boolean>(false);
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
let previewSubscribed = false;
let previewSubscribing = false;
let previewEnableTimer: ReturnType<typeof setTimeout> | undefined;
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

function sendPreviewCommand(enabled: boolean): void {
  const sock = uiSocket;
  if (!sock || sock.state() !== "connected") return;
  void sock
    .sendCommand("set_preview", {
      enabled,
      interval_ms: LIVE_PREVIEW_INTERVAL_MS,
    })
    .catch(() => {});
}

function resetLivePreviewOnDisconnect(): void {
  previewDesired = false;
  previewSubscribed = false;
  previewSubscribing = false;
  if (previewEnableTimer !== undefined) {
    clearTimeout(previewEnableTimer);
    previewEnableTimer = undefined;
  }
  livePreviewActive.set(false);
  clearPreviewFrame();
}

async function doSubscribeLivePreview(): Promise<void> {
  if (previewSubscribing || !previewDesired) return;
  const sock = uiSocket;
  if (!sock || sock.state() !== "connected") {
    livePreviewActive.set(false);
    return;
  }
  previewSubscribing = true;
  try {
    sock.resetFrameSeq();
    await sock.sendCommand("set_preview", {
      enabled: true,
      interval_ms: LIVE_PREVIEW_INTERVAL_MS,
    });
    previewSubscribed = true;
  } catch {
    previewSubscribed = false;
  } finally {
    previewSubscribing = false;
  }
  if (!previewDesired) {
    if (previewSubscribed) {
      previewSubscribed = false;
      sendPreviewCommand(false);
    }
    livePreviewActive.set(false);
    clearPreviewFrame();
  } else if (previewSubscribed) {
    livePreviewActive.set(true);
  } else {
    livePreviewActive.set(false);
  }
}

/** 按“手动开关 && 界面可见 && WS 已连接”的和值，对齐服务端实时画面订阅。 */
export function applyLivePreviewWant(want: boolean): void {
  if (want === previewDesired) {
    if (
      want &&
      !previewSubscribed &&
      !previewSubscribing &&
      previewEnableTimer === undefined &&
      uiSocket &&
      uiSocket.state() === "connected"
    ) {
      previewEnableTimer = setTimeout(() => {
        previewEnableTimer = undefined;
        void doSubscribeLivePreview();
      }, 200);
    }
    return;
  }
  previewDesired = want;
  if (!want) {
    if (previewEnableTimer !== undefined) {
      clearTimeout(previewEnableTimer);
      previewEnableTimer = undefined;
    }
    if (previewSubscribed) {
      previewSubscribed = false;
      sendPreviewCommand(false);
    }
    livePreviewActive.set(false);
    clearPreviewFrame();
    return;
  }
  if (previewSubscribed) {
    livePreviewActive.set(true);
    return;
  }
  if (previewSubscribing) return;
  if (previewEnableTimer === undefined) {
    previewEnableTimer = setTimeout(() => {
      previewEnableTimer = undefined;
      if (!previewDesired) return;
      void doSubscribeLivePreview();
    }, 200);
  }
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
  // 真实任务结束沿（task_id 由有到无）计入今日挂机与上次任务小结。
  if (incoming.task_id) {
    prevRealTaskId = incoming.task_id;
    prevRealTaskName = incoming.task_name || incoming.task_id;
  } else if (prevRealTaskId) {
    const wasName = prevRealTaskName;
    prevRealTaskId = "";
    prevRealTaskName = "";
    todayRuns.update((n) => n + 1);
    const stopped = (incoming.stage || "").includes("停止");
    lastTaskSummary.set(`上次：${wasName} · ${stopped ? "已停止" : "已完成"}`);
    refreshCatalogOwned();
  }
  status.update((prev) => ({ ...prev, ...incoming }));
  if (!incoming.task_id) taskProgressRatio.set(null);
}

function mergeRealTasks(remote: TaskDef[]): void {
  if (!Array.isArray(remote) || remote.length === 0) return;
  const localById = new Map(tasks().map((t) => [t.id, t]));
  const next: MockTaskMeta[] = remote.map((r) => {
    const local = localById.get(r.id);
    return {
      ...(local ?? {}),
      ...r,
      options: r.options ?? local?.options,
      implemented: local?.implemented ?? true,
      phase: local?.phase ?? "服务端",
      pinned: local?.pinned,
      hint: local?.hint,
      confirmText: local?.confirmText,
    };
  });
  tasks.set(next);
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
}

async function refreshRealData(): Promise<void> {
  const base = backendBaseUrl();
  const token = backendToken() || undefined;
  const [devRes, taskRes, statusRes, gameRes] = await Promise.allSettled([
    apiFetchDevices(base, token),
    apiFetchTasks(base, token),
    apiFetchStatus(base, token),
    fetchGameMeta(base, token),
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
  if (statusRes.status === "fulfilled") {
    applyRealStatus(statusRes.value);
    // REST 可达但 WebSocket 暂不可用时仍进入真实模式，命令回退 REST；
    // 无后端（测试环境）保持 Mock。
    enterRealMode("已连接后端 REST（WebSocket 连接中）");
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

const BACKEND_EXE =
  process.env.AUTOMATION_BACKEND_EXE || "D:\\Coding\\fgo-next\\zig-out\\bin\\automation-server.exe";
const BACKEND_REPO_ROOT = process.env.AUTOMATION_REPO_ROOT || "D:\\Coding\\fgo-next";
const BACKEND_GAME_DIR = process.env.AUTOMATION_GAME_DIR || "games/fgo";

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
  if (!desktopAvailable || backendSpawnAttempted) return;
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
    const args = ["-addr", addr, "-game", BACKEND_GAME_DIR];
    let child: ChildProcess;
    try {
      const spawnOpts = BACKEND_REPO_ROOT
        ? { cwd: BACKEND_REPO_ROOT, lines: true }
        : { lines: true };
      child = spawnProcess(BACKEND_EXE, args, spawnOpts);
    } catch (err) {
      appendLog("warn", "未能自动拉起后端（可手动启动 automation-server 后重连）：" + (err instanceof Error ? err.message : String(err)));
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
              result?: { ap_current?: number; ap_max?: number; master_level?: number };
            };
          }
        | null;
      const d = res?.data?.result;
      if (d && typeof d.ap_current === "number" && d.ap_current >= 0) {
        status.update((s) => {
          const prevState = s.game?.state ?? {};
          return {
            ...s,
            game: {
              ...s.game,
              state: {
                ...prevState,
                ap_current: d.ap_current as number,
                ap_max: typeof d.ap_max === "number" ? d.ap_max : prevState.ap_max,
                master_level:
                  typeof d.master_level === "number" && d.master_level >= 0
                    ? d.master_level
                    : prevState.master_level,
              },
            },
          };
        });
      }
    } catch {}
    void refreshRealData();
  })();
}

/** 启动后台 WebSocket 主通道（幂等；App 启动时调用一次）。 */
export function initBackendConnection(): void {
  if (backendInitStarted) return;
  backendInitStarted = true;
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
      if (!livePreviewActive()) {
        if (manualCapturePending) {
          manualCapturePending = false;
          if (manualCaptureTimer !== undefined) {
            clearTimeout(manualCaptureTimer);
            manualCaptureTimer = undefined;
          }
          setBlobFrame(frame.jpeg, frame.seq);
        }
        return;
      }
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
  // 草稿只存非敏感字段；Secret 永不落入 localStorage。
  void safeStorageSet(STORAGE_NOTIFY_KEY, JSON.stringify(blankNotifyConfig(notifyConfig())));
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

export const currentTaskOpts = computed<Record<string, string>>(
  () => taskOptsMap()[selectedTaskId()] ?? {},
);

// ---------------------------------------------------------------------------
// 内部定时器与持久化
// ---------------------------------------------------------------------------

let runnerTimer: ReturnType<typeof setInterval> | undefined;
let prefsHydrated = false;

function savePrefsNow(): void {
  if (!prefsHydrated) return;
  const payload: PersistedPrefs = {
    baseUrl: backendBaseUrl(),
    token: backendToken(),
    colorScheme: colorSchemePref(),
    selectedTaskId: selectedTaskId(),
    sidebarWidth: sidebarWidth(),
    monitorWidth: monitorWidth(),
    previewHeight: previewHeight(),
  };
  void safeStorageSet(STORAGE_PREFS_KEY, JSON.stringify(payload));
}

function saveOptsNow(): void {
  if (!prefsHydrated) return;
  void safeStorageSet(STORAGE_OPTS_KEY, JSON.stringify(taskOptsMap()));
}

function saveProfileNow(): void {
  if (!prefsHydrated) return;
  void safeStorageSet(STORAGE_PROFILE_KEY, JSON.stringify(accountProfile()));
}

async function readStorageWithLegacy(key: string): Promise<string | null> {
  const cur = await safeStorageGet(key);
  if (cur !== null) return cur;
  const legacy = LEGACY_STORAGE_KEYS[key];
  return legacy ? await safeStorageGet(legacy) : null;
}

export async function hydratePersistedState(): Promise<void> {
  const [rawPrefs, rawOpts, rawProfile] = await Promise.all([
    readStorageWithLegacy(STORAGE_PREFS_KEY),
    readStorageWithLegacy(STORAGE_OPTS_KEY),
    readStorageWithLegacy(STORAGE_PROFILE_KEY),
  ]);
  if (rawPrefs) {
    try {
      const p = JSON.parse(rawPrefs) as Partial<PersistedPrefs>;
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
      if (typeof p.monitorWidth === "number" && p.monitorWidth >= 160 && p.monitorWidth <= 420) {
        monitorWidth.set(p.monitorWidth);
      }
      if (typeof p.previewHeight === "number" && p.previewHeight >= 116 && p.previewHeight <= 320) {
        previewHeight.set(p.previewHeight);
      }
    } catch {
      // 忽略损坏的持久化项。
    }
  }
  if (rawOpts) {
    try {
      const saved = JSON.parse(rawOpts) as Record<string, Record<string, string>>;
      const merged = buildDefaultOptsMap();
      for (const tid of Object.keys(merged)) {
        if (saved[tid] && typeof saved[tid] === "object") {
          merged[tid] = { ...merged[tid], ...saved[tid] };
        }
      }
      taskOptsMap.set(merged);
    } catch {
      // 忽略损坏的选项缓存。
    }
  }
  if (rawProfile) {
    try {
      const savedProfile = JSON.parse(rawProfile) as Partial<AccountProfile>;
      if (savedProfile && typeof savedProfile === "object") {
        accountProfile.set({ ...DEFAULT_ACCOUNT_PROFILE, ...savedProfile });
      }
    } catch {
      // 忽略损坏的账号资料缓存。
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
}

export async function copyLogsToClipboard(): Promise<void> {
  const list = logs();
  const text = list.map((l) => `${l.time} ${l.message}`).join("\n");
  try {
    await Clipboard.write({ text: text || "(空)" });
    appendLog("info", `已复制 ${list.length} 条日志到剪贴板`);
  } catch (e) {
    appendLog("warn", `剪贴板不可用（Mock 环境）: ${String(e)}`);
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

export function selectTask(id: string): void {
  selectedTaskId.set(id);
  activePage.set("task");
  savePrefsNow();
}

export function updateAccountProfile(next: Partial<AccountProfile>): void {
  accountProfile.update((prev) => ({
    ...prev,
    ...next,
  }));
  saveProfileNow();
  const cur = accountProfile();
  appendLog("info", `已更新御主资料：${cur.masterName} (Lv.${cur.level})`);
}

export async function copyUidToClipboard(): Promise<void> {
  const uid = accountProfile().uid.trim();
  if (!uid) {
    appendLog("warn", "当前未填写 UID");
    return;
  }
  try {
    await Clipboard.write({ text: uid });
    appendLog("info", `已复制 UID：${uid}`);
  } catch (e) {
    appendLog("warn", `剪贴板不可用（Mock 环境）: ${String(e)}`);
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
  applyColorScheme("light");
  void safeStorageSet(STORAGE_OPTS_KEY, JSON.stringify(taskOptsMap()));
  saveProfileNow();
  savePrefsNow();
  appendLog("info", "已重置所有本地缓存与窗口布局比例");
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

async function connectDeviceReal(serial: string): Promise<void> {
  try {
    await runRealCommand("connect", { serial }, () =>
      apiConnectDevice(serial, backendBaseUrl(), backendToken() || undefined),
    );
    wsLastError.set("");
    devicePopoverOpen.set(false);
    appendLog("info", `已请求连接设备 ${serial || "(自动选择)"}`);
    try {
      const list = await apiFetchDevices(backendBaseUrl(), backendToken() || undefined);
      if (Array.isArray(list) && list.length > 0) devices.set(list);
    } catch {
      // 设备列表刷新失败不阻塞连接结果。
    }
  } catch (err) {
    wsLastError.set(errText(err));
    appendLog("error", `连接设备失败：${errText(err)}`);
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
    return;
  }
  if (target.state === "unauthorized") {
    appendLog(
      "error",
      `设备 ${target.serial} 未授权 (unauthorized)，请在手机屏幕点「允许 USB 调试」后重试`,
    );
    return;
  }
  if (target.state === "offline") {
    appendLog("error", `设备 ${target.serial} 离线 (offline)，请检查数据线或无线调试`);
    return;
  }

  devices.set(list.map((d) => ({ ...d, current: d.serial === target.serial })));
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
            return;
          }
        }
        wsLastError.set(errText(err));
        appendLog("warn", `抓帧失败：${errText(err)}`);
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
        appendLog(
          "info",
          count !== null
            ? `模板热重载完成：重数 ${count} 个模板文件`
            : "模板热重载完成",
        );
      } catch (err) {
        wsLastError.set(errText(err));
        appendLog("error", `模板热重载失败：${errText(err)}`);
      }
    })();
    return;
  }
  appendLog("info", "模板热重载完成：清空缓存并重数 3813 个模板文件（Mock）");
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
    stage: "已停止",
    turn: 0,
    progress: "",
    updated_at: nowTimeStr(),
  }));
  taskProgressRatio.set(null);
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
    appendLog("warn", `当前正在执行「${status().task_name}」，请先停止后再启动新任务`);
    return;
  }

  const dev = currentDevice();
  if (!dev && backendMode() === "mock") {
    connectDevice("");
  }

  const opts = taskOptsMap()[tid] ?? {};
  // 对高影响 / 消耗有偿资源任务弹原生 AlertDialog 确认。
  let confirmMsg = def.confirmText;
  if (tid === "daily" && opts.paid === "true") {
    confirmMsg = "「一键日常」已开启「每日1石」，将会消耗 1 个有偿圣晶石，确认执行？";
  }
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
    taskProgressRatio.set(null);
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
