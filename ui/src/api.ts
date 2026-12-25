// HTTP 客户端：命令面 fetch + 事件面 SSE 流式订阅。
//
// HTTPClient 与事件循环，语义不变：
//   - 命令走 fetch，错误体读 {"error": "..."}；
//   - 事件走 SSE（GET /api/events），带 Last-Event-ID 断线补发；
//   - 截图由调用方在收到 frame 事件后按序号拉取并节流（见 App，Phase 1 落地）。

import type {
  DeviceInfo,
  EquipCatalogItem,
  EquipPacksStatus,
  ServerEvent,
  GameMeta,
  Formation,
  FormationPresetsResponse,
  FormationsResponse,
  MysticCodeCatalogItem,
  NavQuestCatalogItem,
  NavWarCatalogItem,
  NotifyConfig,
  NotifyRegisterBegin,
  NotifyRegisterPoll,
  NotifyStatus,
  PerfHistory,
  PerfRunList,
  PerfSnapshot,
  SchedulerJobUpsert,
  SchedulerState,
  ServantCatalogItem,
  Status,
  TaskDef,
  UiSettings,
  UpdateStatus,
  VersionInfo,
} from "./types";

export const DEFAULT_BASE_URL = "http://127.0.0.1:60715";
export const DEV_BASE_URL = "http://127.0.0.1:60716";

export interface SseMessage {
  id: number;
  event: string;
  data: string;
}

async function getJson<T>(
  baseUrl: string,
  path: string,
  token?: string,
): Promise<T> {
  const res = await fetch(baseUrl + path, {
    headers: token ? { "X-Api-Token": token } : undefined,
  });
  if (!res.ok) {
    let detail = res.statusText;
    try {
      const body = (await res.json()) as { error?: string };
      if (body.error) detail = body.error;
    } catch {
      // 错误体不是 JSON 时保留状态文本。
    }
    throw new Error(`${res.status} ${path}: ${detail}`);
  }
  return (await res.json()) as T;
}

export function fetchVersion(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<VersionInfo> {
  return getJson<VersionInfo>(baseUrl, "/api/version", token);
}

export function fetchStatus(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<Status> {
  return getJson<Status>(baseUrl, "/api/status", token);
}

export function fetchGameMeta(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<GameMeta> {
  return getJson<GameMeta>(baseUrl, "/api/game", token);
}

/** 性能监控快照（REST fallback；实时主通道走 WS `perf` 命令）。 */
export function fetchPerf(
  baseUrl: string = DEFAULT_BASE_URL,
  opts?: { since?: number; run_id?: number; limit?: number },
  token?: string,
): Promise<PerfSnapshot> {
  const params: string[] = [];
  if (opts?.since && opts.since > 0) params.push(`since=${Math.trunc(opts.since)}`);
  if (opts?.run_id && opts.run_id > 0) params.push(`run_id=${Math.trunc(opts.run_id)}`);
  if (opts?.limit && opts.limit > 0) params.push(`limit=${Math.trunc(opts.limit)}`);
  const qs = params.length > 0 ? `?${params.join("&")}` : "";
  return getJson<PerfSnapshot>(baseUrl, `/api/perf${qs}`, token);
}

/** 列出已落盘的性能监控历史运行记录（logs/perf）。 */
export function fetchPerfRuns(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<PerfRunList> {
  return getJson<PerfRunList>(baseUrl, "/api/perf/runs", token);
}

/** 读取指定历史运行的采样序列与统计摘要。 */
export function fetchPerfHistory(
  baseUrl: string = DEFAULT_BASE_URL,
  opts: { run_id: number; since?: number; limit?: number },
  token?: string,
): Promise<PerfHistory> {
  const params = [`run_id=${Math.trunc(opts.run_id)}`];
  if (opts.since && opts.since > 0) params.push(`since=${Math.trunc(opts.since)}`);
  if (opts.limit && opts.limit > 0) params.push(`limit=${Math.trunc(opts.limit)}`);
  return getJson<PerfHistory>(baseUrl, `/api/perf/history?${params.join("&")}`, token);
}

async function sendJson<T>(
  method: "POST" | "PUT",
  baseUrl: string,
  path: string,
  body: unknown,
  token?: string,
): Promise<T> {
  const res = await fetch(baseUrl + path, {
    method,
    headers: {
      "Content-Type": "application/json",
      ...(token ? { "X-Api-Token": token } : {}),
    },
    body: JSON.stringify(body),
  });
  if (!res.ok) {
    let detail = res.statusText;
    try {
      const errBody = (await res.json()) as { error?: string };
      if (errBody.error) detail = errBody.error;
    } catch {
      // 错误体不是 JSON 时保留状态文本。
    }
    throw new Error(`${res.status} ${path}: ${detail}`);
  }
  return (await res.json()) as T;
}

async function postJson<T>(
  baseUrl: string,
  path: string,
  body: unknown,
  token?: string,
): Promise<T> {
  return sendJson<T>("POST", baseUrl, path, body, token);
}

/** 设备列表（真机/模拟器 ADB 入口；MuMu 高速通道 D2 起合并在前）。 */
export function fetchDevices(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<DeviceInfo[]> {
  return getJson<DeviceInfo[]>(baseUrl, "/api/devices", token);
}

/** 任务定义列表（UI 动态表单数据源；骨架阶段多数为占位任务）。 */
export function fetchTasks(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<TaskDef[]> {
  return getJson<TaskDef[]>(baseUrl, "/api/tasks", token);
}

/** 连接设备：serial 为空时后端自动选第一个就绪设备。 */
export function connectDevice(
  serial: string,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return postJson<{ ok: boolean }>(baseUrl, "/api/device/connect", { serial }, token);
}

/**
 * 触发一次预览抓帧并取回帧序号：后端在无任务运行时现抓一帧刷新缓存，
 * 本调用只读响应头 X-Frame-Seq（正文立即取消，不拉整图）。
 * 拿到 seq 后把 screenshotUrl(seq) 交给 <Image src> 显示（query 仅作缓存键）。
 */
export async function fetchScreenshotInfo(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ seq: number }> {
  const res = await fetch(`${baseUrl}/api/screenshot`, {
    headers: token ? { "X-Api-Token": token } : undefined,
  });
  if (!res.ok) {
    let detail = res.statusText;
    try {
      const errBody = (await res.json()) as { error?: string };
      if (errBody.error) detail = errBody.error;
    } catch {
      // 错误体不是 JSON 时保留状态文本。
    }
    throw new Error(`${res.status} /api/screenshot: ${detail}`);
  }
  const seq = Number(res.headers.get("x-frame-seq") || 0);
  try {
    await res.body?.cancel();
  } catch {
    // 取消失败无碍（连接关闭即止）。
  }
  return { seq };
}

export function screenshotUrl(baseUrl: string, seq: number): string {
  return `${baseUrl}/api/screenshot?seq=${seq}`;
}

/** 启动任务（当前仅 preview 实时预览；interval 为采样间隔毫秒）。 */
export function startTask(
  taskId: string,
  opts: Record<string, string> = {},
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return postJson<{ ok: boolean }>(baseUrl, "/api/tasks/start", { task_id: taskId, opts }, token);
}

/** 停止当前任务（无任务时亦成功）。 */
export function stopTask(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return postJson<{ ok: boolean }>(baseUrl, "/api/tasks/stop", {}, token);
}

/** 模板与 TS 策略包热重载：清空模板缓存并重数目录/校验策略包。 */
export function reloadTemplates(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{
  ok: boolean;
  templates: boolean;
  count: number;
  interlude_strategies?: number;
  quest_strategies?: number;
  strategies?: number;
}> {
  return postJson<{
    ok: boolean;
    templates: boolean;
    count: number;
    interlude_strategies?: number;
    quest_strategies?: number;
    strategies?: number;
  }>(
    baseUrl,
    "/api/admin/reload",
    { templates: true },
    token,
  );
}

// ---------------------------------------------------------------- 定时排程

/** 读取引擎级定时排程列表（scheduler.json）。 */
export function fetchScheduler(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<SchedulerState> {
  return getJson<SchedulerState>(baseUrl, "/api/scheduler", token);
}

/** 新增/更新计划任务；返回最新状态。 */
export function upsertSchedulerJob(
  job: SchedulerJobUpsert,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<SchedulerState> {
  return postJson<SchedulerState>(baseUrl, "/api/scheduler/job", job, token);
}

export function deleteSchedulerJob(
  id: string,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return postJson<{ ok: boolean }>(baseUrl, "/api/scheduler/delete", { id }, token);
}

export function setSchedulerEnabled(
  id: string,
  enabled: boolean,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return postJson<{ ok: boolean }>(baseUrl, "/api/scheduler/enable", { id, enabled }, token);
}

export function runSchedulerNow(
  id: string,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return postJson<{ ok: boolean }>(baseUrl, "/api/scheduler/run", { id }, token);
}

// ---------------------------------------------------------------- 编队 / 目录

/** 读取编队配置与个人从者/礼装库存状态。 */
export function fetchFormations(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<FormationsResponse> {
  return getJson<FormationsResponse>(baseUrl, "/api/formations", token);
}

/** 保存编队配置（全量提交 10 个编队）。 */
export function saveFormations(
  version: number,
  formations: Formation[],
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return postJson<{ ok: boolean }>(
    baseUrl,
    "/api/formations",
    { version, formations },
    token,
  );
}

/** 从者图鉴目录（含个人库存 owned 标记）。 */
export function fetchServantCatalog(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<ServantCatalogItem[]> {
  return getJson<ServantCatalogItem[]>(baseUrl, "/api/catalog/servants", token);
}

/** 礼装图鉴目录（含个人库存 owned 标记；full=true 时合并已安装礼装卡面扩展包内的全量 CN 礼装）。 */
export function fetchEquipCatalog(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
  full: boolean = false,
): Promise<EquipCatalogItem[]> {
  const qs = full ? "?full=1" : "";
  return getJson<EquipCatalogItem[]>(baseUrl, `/api/catalog/equips${qs}`, token);
}

/** 礼装卡面扩展包本地安装状态与下载进度。 */
export function fetchEquipPacksStatus(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<EquipPacksStatus> {
  return getJson<EquipPacksStatus>(baseUrl, "/api/catalog/equip-packs", token);
}

/** 检查签名发布清单中的礼装卡面扩展包信息。 */
export function checkEquipPacks(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<EquipPacksStatus> {
  return postJson<EquipPacksStatus>(baseUrl, "/api/catalog/equip-packs/check", {}, token);
}

/** 按星级（3/4/5）开始顺序下载礼装卡面扩展包。 */
export function startEquipPacksDownload(
  rarities: number[],
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<EquipPacksStatus> {
  return postJson<EquipPacksStatus>(
    baseUrl,
    "/api/catalog/equip-packs/download",
    { rarities },
    token,
  );
}

/** 取消当前礼装卡面扩展包下载（保留 .part 供续传）。 */
export function cancelEquipPacksDownload(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<EquipPacksStatus> {
  return postJson<EquipPacksStatus>(baseUrl, "/api/catalog/equip-packs/cancel", {}, token);
}

/** 御主服装目录（含换人与技能标签）。 */
export function fetchMysticCodeCatalog(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<MysticCodeCatalogItem[]> {
  return getJson<MysticCodeCatalogItem[]>(baseUrl, "/api/catalog/mystic_codes", token);
}

/** 内置热门编队库。 */
export function fetchFormationPresets(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<FormationPresetsResponse> {
  return getJson<FormationPresetsResponse>(baseUrl, "/api/formations/presets", token);
}

/** 已国服实装章节目录（供刷本关卡选择）。 */
export function fetchNavWars(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
  freeOnly: boolean = true,
): Promise<NavWarCatalogItem[]> {
  const qs = freeOnly ? "" : "?all=1";
  return getJson<NavWarCatalogItem[]>(baseUrl, `/api/catalog/nav/wars${qs}`, token);
}

/** 指定章节内的地点与关卡目录。 */
export function fetchNavQuests(
  warId: number,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
  freeOnly: boolean = true,
): Promise<NavQuestCatalogItem[]> {
  const qs = freeOnly ? "" : "&all=1";
  return getJson<NavQuestCatalogItem[]>(
    baseUrl,
    `/api/catalog/nav/quests?war_id=${encodeURIComponent(String(warId))}${qs}`,
    token,
  );
}

/** 目录头像/图标/卡面 URL（PNG/JPEG/WebP 字节；供 <Image src> 直接使用）。 */
export function catalogImageUrl(
  baseUrl: string,
  kind: "servant" | "equip" | "servant_card" | "equip_card" | "mystic_code",
  id: string,
  stage?: string,
  rarity?: number,
  version?: string | number,
): string {
  let url = `${baseUrl}/api/catalog/image?kind=${kind}&id=${encodeURIComponent(id)}`;
  if (kind === "servant_card" && stage) {
    url += `&stage=${encodeURIComponent(stage)}`;
  }
  if (kind === "equip_card" && rarity && rarity > 0) {
    url += `&rarity=${encodeURIComponent(String(rarity))}`;
  }
  if (version !== undefined && version !== "" && version !== 0) {
    url += `&v=${encodeURIComponent(String(version))}`;
  }
  return url;
}

/** 启动「从游戏读取编队」任务（task_id = formation_import）。 */
export function startFormationImport(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return startTask("formation_import", {}, baseUrl, token);
}

// ---------------------------------------------------------------- 便携式 UI 设置

/** 读取后端 <安装目录>\ui_settings.json（缺失/损坏时后端返回 {"version":1}）。 */
export function fetchUiSettings(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<UiSettings> {
  return getJson<UiSettings>(baseUrl, "/api/ui-settings", token);
}

/** 原子保存完整 UI 设置对象到 <安装目录>\ui_settings.json。 */
export function saveUiSettings(
  settings: UiSettings,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return sendJson<{ ok: boolean }>("PUT", baseUrl, "/api/ui-settings", settings, token);
}

// ---------------------------------------------------------------- 通知渠道

export function fetchNotifyConfig(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<NotifyConfig> {
  return getJson<NotifyConfig>(baseUrl, "/api/notify/config", token);
}

export function saveNotifyConfig(
  config: NotifyConfig,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return postJson<{ ok: boolean }>(baseUrl, "/api/notify/config", config, token);
}

export function fetchNotifyStatus(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<NotifyStatus> {
  return getJson<NotifyStatus>(baseUrl, "/api/notify/status", token);
}

export function sendNotifyTest(
  text: string,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return postJson<{ ok: boolean }>(baseUrl, "/api/notify/test", { text }, token);
}

export function beginNotifyRegister(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<NotifyRegisterBegin> {
  return postJson<NotifyRegisterBegin>(baseUrl, "/api/notify/register/begin", {}, token);
}

export function pollNotifyRegister(
  session: string,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<NotifyRegisterPoll> {
  return postJson<NotifyRegisterPoll>(baseUrl, "/api/notify/register/poll", { session }, token);
}

export function cancelNotifyRegister(
  session: string,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return postJson<{ ok: boolean }>(baseUrl, "/api/notify/register/cancel", { session }, token);
}

/** 解析一个 SSE 事件块（以空行分隔的一组行）。 */
export function parseSseBlock(block: string): SseMessage | null {
  let id = 0;
  let event = "message";
  const dataLines: string[] = [];
  for (const line of block.split("\n")) {
    if (line.startsWith(":")) continue; // 心跳注释
    const colon = line.indexOf(":");
    const field = colon >= 0 ? line.slice(0, colon) : line;
    const value = colon >= 0 ? line.slice(colon + 1).replace(/^ /, "") : "";
    if (field === "id") id = Number(value) || 0;
    else if (field === "event") event = value;
    else if (field === "data") dataLines.push(value);
  }
  if (dataLines.length === 0) return null;
  return { id, event, data: dataLines.join("\n") };
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

export interface SubscribeOptions {
  baseUrl?: string;
  token?: string;
  signal?: AbortSignal;
}

/**
 * 订阅 SSE 事件流：内部重连退避并携带 Last-Event-ID 补发。
 * onEvent 收到的是解析后的消息；data 的 JSON 解析由调用方做
 * （frame 事件只需要 seq，log 事件只需要 message，分开处理）。
 */
export function subscribeEvents(
  onEvent: (msg: SseMessage) => void,
  options: SubscribeOptions = {},
): AbortController {
  const controller = new AbortController();
  const signal = options.signal ?? controller.signal;
  const baseUrl = options.baseUrl ?? DEFAULT_BASE_URL;

  void (async () => {
    let lastId = 0;
    while (!signal.aborted) {
      try {
        const headers: Record<string, string> = {
          Accept: "text/event-stream",
        };
        if (options.token) headers["X-Api-Token"] = options.token;
        if (lastId > 0) headers["Last-Event-ID"] = String(lastId);

        const res = await fetch(`${baseUrl}/api/events`, { headers, signal });
        if (!res.ok || !res.body) {
          throw new Error(`events: HTTP ${res.status}`);
        }
        const reader = res.body
          .pipeThrough(new TextDecoderStream())
          .getReader();
        let buf = "";
        for (;;) {
          const { done, value } = await reader.read();
          if (done) break;
          buf += value;
          let idx = buf.indexOf("\n\n");
          while (idx >= 0) {
            const block = buf.slice(0, idx);
            buf = buf.slice(idx + 2);
            const msg = parseSseBlock(block);
            if (msg) {
              if (msg.id > lastId) lastId = msg.id;
              onEvent(msg);
            }
            idx = buf.indexOf("\n\n");
          }
          if (signal.aborted) break;
        }
      } catch {
        if (signal.aborted) break;
        await sleep(1000);
      }
    }
  })();

  return controller;
}

/** 把 SSE 的 data 字符串解析为强类型事件，失败返回 null。 */
export function parseEventData(data: string): ServerEvent | null {
  try {
    return JSON.parse(data) as ServerEvent;
  } catch {
    return null;
  }
}

/** 应用内更新状态（GET /api/update/status）。 */
export function fetchUpdateStatus(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<UpdateStatus> {
  return getJson<UpdateStatus>(baseUrl, "/api/update/status", token);
}

/** 检查更新：后端拉取签名清单并验签，返回最新 UpdateStatus。 */
export function checkUpdate(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<UpdateStatus> {
  return postJson<UpdateStatus>(baseUrl, "/api/update/check", {}, token);
}

/** 开始异步下载更新包（支持断点续传）。 */
export function startUpdateDownload(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<UpdateStatus> {
  return postJson<UpdateStatus>(baseUrl, "/api/update/download", {}, token);
}

/** 取消正在进行的更新下载。 */
export function cancelUpdateDownload(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<UpdateStatus> {
  return postJson<UpdateStatus>(baseUrl, "/api/update/cancel", {}, token);
}

/** 应用已就绪的更新：启动外部更新助手替换文件并重启应用。 */
export function applyUpdate(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<UpdateStatus> {
  return postJson<UpdateStatus>(baseUrl, "/api/update/apply", {}, token);
}

// ---------------------------------------------------------------- 周回自动调速档案

/** 读取编队级自动调速档案（GET /api/farm-profiles）。 */
export function fetchFarmProfiles(
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<import("./types").FarmProfilesResponse> {
  return getJson<import("./types").FarmProfilesResponse>(baseUrl, "/api/farm-profiles", token);
}

/** 重置指定编队指纹的调速档案（lineup_key 为空则全部清空）。 */
export function resetFarmProfile(
  lineupKey: string,
  baseUrl: string = DEFAULT_BASE_URL,
  token?: string,
): Promise<{ ok: boolean }> {
  return postJson<{ ok: boolean }>(
    baseUrl,
    "/api/farm-profiles/reset",
    { lineup_key: lineupKey },
    token,
  );
}
