// 前后端契约的 TS 镜像：与 Zig 端 src/api.zig 一一对应，
// 改一处必须改两处。字段名（snake_case）与旧 Go 工程 service.go 一致。

export interface VersionInfo {
  impl: string;
  protocol: number;
  version: string;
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
}

export interface TaskDef {
  id: string;
  name: string;
  description?: string;
  options?: OptionDef[];
  group?: string;
}

/** SSE 事件的 data 负荷（kind 未知时 UI 忽略）。 */
export interface FgoEvent {
  kind: "log" | "status" | "frame" | "error" | string;
  time?: string;
  level?: string;
  message?: string;
  /** frame 事件附带：帧序号。 */
  seq?: number;
  status?: Status;
}
