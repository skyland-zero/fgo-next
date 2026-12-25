// 前后端契约的 TS 镜像：与 Zig 端 framework/protocol/api.zig 一一对应，
// 改一处必须改两处。字段名统一 snake_case。

export interface VersionInfo {
  impl: string;
  protocol: number;
  version: string;
  /** 安装目录 version.json 中的构建号（0 表示未知/开发态）。 */
  build?: number;
}

export interface UpdateProgress {
  received: number;
  total: number;
}

export interface UpdateStatus {
  installed: boolean;
  can_update: boolean;
  current_version: string;
  current_build: number;
  /** idle | checking | up_to_date | available | downloading | ready | applying | error */
  state: string;
  version: string;
  notes: string;
  is_delta: boolean;
  progress: UpdateProgress;
  error: string;
  last_update_ok: boolean;
  last_update_version: string;
  last_update_error: string;
}

export interface GameState {
  /** 当前游戏扩展状态（字段由游戏包定义，通用 UI 只按可选键消费）。 */
  ap_current?: number;
  ap_max?: number;
  master_level?: number;
  apples_gold?: number;
  apples_silver?: number;
  apples_copper?: number;
  apples_blue?: number;
  [key: string]: unknown;
}

export interface GameInfo {
  id?: string;
  state?: GameState;
}

export interface Status {
  connected: boolean;
  device: string;
  task_id: string;
  task_name: string;
  stage: string;
  turn: number;
  progress: string;
  updated_at: string;
  game?: GameInfo;
}

export interface GameCapabilityDef {
  id: string;
  title?: string;
  description?: string;
  schema?: unknown;
  emits_events?: boolean;
}

export interface GameEventDef {
  kind: string;
  label: string;
  default_enabled?: boolean;
}

export interface GameMeta {
  id: string;
  displayName: string;
  capabilities: GameCapabilityDef[];
  events: GameEventDef[];
}

export interface DeviceInfo {
  serial: string;
  name?: string;
  state?: string;
  kind?: string;
  is_emulator?: boolean;
  current?: boolean;
}

export interface OptionDef {
  key: string;
  label: string;
  /** "text" | "number" | "bool" | "select" | "textarea" */
  type: string;
  default?: string;
  choices?: string[];
  help?: string;
  /** 可选 UI 元数据：表单分组标题。 */
  section?: string;
  /** 可选 UI 元数据：归入可折叠的高级配置。 */
  advanced?: boolean;
  /** 与 choices 一一对应的中文标题；缺省时回退原始值。 */
  choice_titles?: string[];
}

export interface TaskDef {
  id: string;
  name: string;
  description?: string;
  options?: OptionDef[];
  group?: string;
  /** 可选任务成熟度/阶段（如 骨架/待校准/已实机）。 */
  phase?: string;
  hint?: string;
  confirm_text?: string;
}

/** SSE 事件的 data 负荷（kind 未知时 UI 忽略）。 */
/** 编队卡位（与 games/fgo/core/formations.zig 镜像；助战位 servant_id/equip_id 为空）。 */
export interface FormationSlot {
  servant_id: string;
  equip_id: string;
  support: boolean;
}

/** 单个编队（slot 1..9 用户编队，slot 10 智能编队保留）。 */
export interface Formation {
  slot: number;
  name: string;
  preset_id?: string;
  mystic_code_id?: number;
  slots: FormationSlot[];
}

/** GET /api/catalog/mystic_codes 中的单技能元数据。 */
export interface MysticCodeSkillMeta {
  tags: number;
  charge_np: number;
  cd: number;
  target_kind: number;
}

/** GET /api/catalog/mystic_codes 条目。 */
export interface MysticCodeCatalogItem {
  id: number;
  name: string;
  order_change: boolean;
  has_icon: boolean;
  skills: MysticCodeSkillMeta[];
}

/** 内置热门编队条目（GET /api/formations/presets）。 */
export interface FormationPreset {
  id: string;
  name: string;
  category: "farm" | "event" | "daily" | "challenge" | "f2p" | string;
  color: "buster" | "arts" | "quick" | string;
  source: string;
  tags: string[];
  summary: string;
  requirements: string;
  guide: string;
  cost_hint: number;
  swap_required: boolean;
  no_support: boolean;
  mystic_code_id: number;
  slots: FormationSlot[];
}

/** GET /api/formations/presets 响应。 */
export interface FormationPresetsResponse {
  version: number;
  presets: FormationPreset[];
}

/** GET /api/catalog/nav/wars 条目。 */
export interface NavWarCatalogItem {
  id: number;
  parent_war_id: number;
  has_free_quest: boolean;
  is_event: boolean;
  main_scenario: boolean;
  blank_earth: boolean;
  name: string;
  long_name: string;
}

/** GET /api/catalog/nav/quests 条目。 */
export interface NavQuestCatalogItem {
  quest_id: number;
  spot_id: number;
  war_id: number;
  consume: number;
  recommend_lv: number;
  type: string;
  spot_name: string;
  quest_name: string;
}

/** 个人从者/礼装库存状态。 */
export interface FormationInventoryStatus {
  servants_ready: boolean;
  equips_ready: boolean;
  servants_complete: boolean;
  equips_complete: boolean;
  servants_count: number;
  equips_count: number;
  servants_path: string;
  equips_path: string;
}

/** GET /api/formations 响应。 */
export interface FormationsResponse {
  ok: boolean;
  version: number;
  formations: Formation[];
  inventory: FormationInventoryStatus;
}

/** POST /api/formations 请求体。 */
export interface SaveFormationsRequest {
  version: number;
  formations: Formation[];
}

/** GET /api/catalog/servants 条目。 */
export interface ServantCatalogItem {
  id: string;
  name: string;
  class: string;
  rarity: number;
  collection_no: number;
  image: string;
  owned: boolean;
  /** 可用的阶段/灵衣卡面 stem 列表（如 f_1001000..f_1001003, f_1001300）。 */
  cards?: string[];
  /** 灵衣 stem -> 官方中文简称（来自 Atlas Academy CN nice_servant_lore.json）。 */
  costume_names?: Record<string, string>;
}

/** GET /api/catalog/equips 条目。 */
export interface EquipCatalogItem {
  id: string;
  name: string;
  rarity: number;
  collection_no: number;
  filter_tag: string;
  image: string;
  owned: boolean;
  /** 是否已在本地安装的高清礼装卡面扩展包中存在完整竖卡。 */
  has_card?: boolean;
}

/** GET /api/catalog/equip-packs 单个星级扩展包条目。 */
export interface EquipPackItem {
  id: string;
  rarity: number;
  label: string;
  file: string;
  default_selected: boolean;
  installed: boolean;
  source: "builtin" | "override" | "none" | string;
  local_size: number;
  local_count: number;
  remote_available: boolean;
  remote_size: number;
  remote_count: number;
}

export interface EquipPackProgress {
  file_received: number;
  file_total: number;
  received: number;
  total: number;
  completed: number;
  count: number;
}

/** GET /api/catalog/equip-packs 响应。 */
export interface EquipPacksStatus {
  state: "idle" | "checking" | "downloading" | "done" | "error" | string;
  error: string;
  manifest_checked: boolean;
  manifest_version: string;
  active_rarity: number;
  progress: EquipPackProgress;
  packs: EquipPackItem[];
}

/** 通知渠道配置（与 framework/protocol/api.zig 镜像；Secret 在 GET 时置空，has_* 表示已保存）。 */
export interface NotifyChannelConfig {
  id: string;
  kind: string;
  enabled: boolean;
  /** "app" | "webhook" */
  mode: string;
  app_id: string;
  app_secret: string;
  /** "feishu" | "lark" */
  domain: string;
  receive_id_type: string;
  receive_id: string;
  webhook_url: string;
  webhook_secret: string;
  allowed_users: string[];
  realtime: boolean;
  notify_events: string[];
  progress_cooldown_s: number;
  /** 自动日志推送间隔（秒，0=关闭） */
  log_push_interval_s: number;
  /** 每次最多推送最新日志条数（1-50） */
  log_push_max: number;
  has_app_secret: boolean;
  has_webhook_secret: boolean;
  status: string;
  last_error: string;
}

export interface NotifyConfig {
  version: number;
  channels: NotifyChannelConfig[];
}

export interface NotifyStatus {
  configured: boolean;
  channels: NotifyChannelConfig[];
  last_error: string;
}

/** 便携式 UI 设置（GET/PUT /api/ui-settings，落盘 <安装目录>\ui_settings.json）。 */
export interface UiSettings {
  version: number;
  prefs?: Record<string, unknown>;
  task_opts?: Record<string, Record<string, string>>;
  profile?: Record<string, unknown>;
  notify_draft?: NotifyConfig;
  recent_quests?: unknown[];
  [key: string]: unknown;
}

export interface NotifyRegisterBegin {
  session: string;
  url: string;
  user_code: string;
  expires_in: number;
  interval_s: number;
}

/** state: pending | success | denied | expired | error */
export interface NotifyRegisterPoll {
  state: string;
  app_id: string;
  app_secret: string;
  open_id: string;
  message: string;
}

/** 定时排程任务（与 framework/protocol/api.zig SchedulerJob 镜像）。 */
export interface SchedulerJob {
  id: string;
  name: string;
  task_id: string;
  opts_json: string;
  enabled: boolean;
  kind: "interval" | "daily" | string;
  every_minutes: number;
  times: string;
  utc_offset_minutes: number;
  next_due_ms: number;
  last_run_ms: number;
  last_run_id: number;
  last_error: string;
}

/** GET /api/scheduler 响应。 */
export interface SchedulerState {
  version: number;
  running: boolean;
  jobs: SchedulerJob[];
}

/** POST /api/scheduler/job 请求体（opts 对象优先；opts_json 兼容直接传字符串）。 */
export interface SchedulerJobUpsert {
  id?: string;
  name?: string;
  task_id: string;
  opts?: Record<string, unknown>;
  opts_json?: string;
  enabled?: boolean;
  kind?: "interval" | "daily";
  every_minutes?: number;
  times?: string;
  utc_offset_minutes?: number;
}

export interface ServerEvent {
  kind: "log" | "status" | "frame" | "error" | string;
  time?: string;
  level?: string;
  message?: string;
  /** frame 事件附带：帧序号。 */
  seq?: number;
  status?: Status;
}

/** WebSocket 主通道协议（docs/ui-websocket-plan.md，v1）。 */
export interface WsHelloMessage {
  v?: number;
  type: "hello";
  protocol: number;
  server: string;
  seq: number;
}

export interface WsSnapshotMessage {
  v?: number;
  type: "snapshot";
  status?: Status;
  tasks?: TaskDef[];
  seq?: number;
}

export interface WsEventMessage {
  v?: number;
  type: "event";
  seq?: number;
  event: string;
  data?: ServerEvent;
}

export interface WsResultMessage {
  v?: number;
  type: "result";
  id: number;
  ok: boolean;
  data?: unknown;
  error?: string;
}

export interface WsPingMessage {
  v?: number;
  type: "ping";
}

export type WsServerMessage =
  | WsHelloMessage
  | WsSnapshotMessage
  | WsEventMessage
  | WsResultMessage
  | WsPingMessage;

/** 二进制 JPEG 帧：byte0=1，byte1..9 大端 u64 frame_seq，之后 JPEG 字节。 */
export interface WsFrame {
  seq: number;
  jpeg: Uint8Array;
}

// ---------------------------------------------------------------- 性能监控（协议 v3）

/** 单秒通用周期/阶段平均耗时（ms）。各槽位语义由游戏包约定。 */
export interface PhaseSample {
  total_avg: number;
  phase_avg: number[];
}

/** 全程通用周期/阶段统计（avg/peak 覆盖整次任务运行）。 */
export interface CyclePerf {
  total_avg: number;
  total_peak: number;
  phase_avg: number[];
  phase_peak: number[];
  cycles: number;
  counters: number[];
}

export interface PerfSample {
  t_ms: number;
  elapsed_ms: number;
  cpu_pct: number;
  cpu_cores: number;
  mem_mb: number;
  proc_peak_ws_mb: number;
  commit_mb: number;
  capture_ms: number | null;
  post_ms: number | null;
  match_ms: number | null;
  ocr_ms: number | null;
  fps: number;
  skip_rate: number;
  batch_parallel_rate: number;
  ocr_batch_rois: number | null;
  ocr_batch_calls: number | null;
  cycle: PhaseSample | null;
}

export interface PerfStats {
  cores: number;
  cpu_avg: number;
  cpu_peak: number;
  mem_avg: number;
  mem_peak: number;
  capture_avg: number;
  capture_peak: number;
  post_avg: number;
  post_peak: number;
  frame_avg: number;
  frame_peak: number;
  match_avg: number;
  match_peak: number;
  ocr_avg: number;
  ocr_peak: number;
  fps_avg: number;
  fps_peak: number;
  skip_rate: number;
  match_hit_rate: number;
  ocr_hit_rate: number;
  ocr_batch_ratio: number;
  prefilter_skip: number;
  taps: number;
  batch_parallel_rate: number;
  ocr_batch_calls: number;
  ocr_batch_rois: number;
  proc_peak_ws_mb: number;
  commit_mb: number;
  cycle: CyclePerf;
}

export interface PerfSnapshot {
  running: boolean;
  sampling: boolean;
  interval_ms: number;
  run_id: number;
  sample_count: number;
  resync: boolean;
  samples: PerfSample[];
  stats: PerfStats;
}

export interface PerfRunSummary {
  run_id: number;
  task_name: string;
  started_ms: number;
  ended_ms: number;
  sample_count: number;
  cpu_avg: number;
  cpu_peak: number;
  mem_peak: number;
  frame_avg: number;
  match_avg: number;
  ocr_avg: number;
}

export interface PerfRunList {
  runs: PerfRunSummary[];
  dir: string;
}

export interface PerfHistory {
  run_id: number;
  task_name: string;
  sample_count: number;
  resync: boolean;
  samples: PerfSample[];
  stats: PerfStats;
}

/** 周回编队级自动调速档案（GET /api/farm-profiles）。 */
export interface FarmProfileEntry {
  lineup_key: string;
  quest_title: string;
  servants: number[];
  equips: number[];
  support_servant_id: number;
  mystic_code_id: number;
  strategy: string;
  battle_profile: string;
  battles: number;
  wins: number;
  avg_elapsed_ms: number;
  p95_elapsed_ms: number;
  p95_wait_cards_ms: number;
  clean_streak: number;
  backoff_count: number;
  tighten_count: number;
  anomaly_count: number;
  mc_used_total: number;
  auto_plan_enabled: boolean;
  auto_plan_turns: number;
  auto_plan_rollbacks: number;
  pruned_skills: string[];
  prune_blacklist: string[];
  prune_source: string;
  prune_saved_ms: number;
  timing: Record<string, number>;
  last_used_at?: number;
}

export interface FarmProfilesResponse {
  version: number;
  updated_at: number;
  profiles: Record<string, FarmProfileEntry>;
}

