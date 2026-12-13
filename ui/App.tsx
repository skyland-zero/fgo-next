import { Image, mount, signal, Text, View } from "nsh";
import {
  connectDevice,
  DEFAULT_BASE_URL,
  fetchDevices,
  fetchScreenshotInfo,
  fetchStatus,
  fetchTasks,
  fetchVersion,
  reloadTemplates,
  screenshotUrl,
  startTask,
  stopTask,
} from "./src/api";
import type { DeviceInfo } from "./src/types";

// D1 界面：后端状态 + 设备列表（点选连接）+ 预览截图。
// 业务界面（任务表单/日志）按 PLAN.md Phase 1+ 在此基础上长出来。

function App() {
  const backend = signal("未连接后端 · 127.0.0.1:60715");
  const detail = signal("点「刷新状态」或等待自动连接");
  const devices = signal<DeviceInfo[]>([]);
  const taskInfo = signal("");
  const shotSeq = signal(0);

  async function refresh() {
    try {
      const v = await fetchVersion();
      const s = await fetchStatus();
      backend.set(`已连接后端 · ${v.impl} p${v.protocol} v${v.version}`);
      detail.set(
        s.connected
          ? `已连接设备 ${s.device} · ${s.stage}`
          : `未连接设备 · ${s.stage}`,
      );
      try {
        const tasks = await fetchTasks();
        taskInfo.set(`任务清单 ${tasks.length} 个（preview 已接，其余骨架占位）`);
      } catch {
        taskInfo.set("任务清单获取失败");
      }
    } catch (e) {
      backend.set("连不上后端 · 127.0.0.1:60715");
      detail.set(String(e));
    }
  }

  async function refreshDevices() {
    try {
      const list = await fetchDevices();
      devices.set(list);
      detail.set(list.length > 0 ? `发现 ${list.length} 个设备，点选连接` : "没有发现设备（adb devices 为空或未授权）");
    } catch (e) {
      detail.set(`枚举设备失败: ${String(e)}`);
    }
  }

  async function refreshScreenshot() {
    try {
      const info = await fetchScreenshotInfo();
      shotSeq.set(info.seq);
      detail.set(`预览帧 seq=${info.seq}`);
    } catch (e) {
      detail.set(`抓取截图失败: ${String(e)}`);
    }
  }

  async function runPreview() {
    try {
      detail.set("启动实时预览（未连接时后端会自动选设备）…");
      await startTask("preview", { interval: "300" });
      await refresh();
      await refreshScreenshot();
    } catch (e) {
      detail.set(`启动预览失败: ${String(e)}`);
    }
  }

  async function haltTask() {
    try {
      await stopTask();
      detail.set("任务已停止");
      await refresh();
    } catch (e) {
      detail.set(`停止失败: ${String(e)}`);
    }
  }

  async function doReload() {
    try {
      const r = await reloadTemplates();
      detail.set(`模板已重载（${r.count} 个文件）`);
    } catch (e) {
      detail.set(`模板重载失败: ${String(e)}`);
    }
  }

  async function connect(serial: string) {
    try {
      detail.set(serial ? `连接 ${serial}…` : "自动选择设备连接…");
      await connectDevice(serial);
      await refresh();
      await refreshDevices();
      await refreshScreenshot();
    } catch (e) {
      detail.set(`连接失败: ${String(e)}`);
    }
  }

  function deviceLine(d: DeviceInfo): string {
    const tags: string[] = [];
    if (d.state) tags.push(d.state);
    if (d.kind) tags.push(d.kind);
    if (d.is_emulator) tags.push("模拟器");
    if (d.current) tags.push("当前");
    const head = d.name ? `${d.name} · ` : "";
    return tags.length > 0 ? `${head}${d.serial} · ${tags.join(" · ")}` : `${head}${d.serial}`;
  }

  void refresh();
  void refreshDevices();

  const buttonClass =
    "rounded-(--radius) bg-primary px-5 py-3 active:bg-primary/90";
  const buttonTextClass = "text-lg text-primary-foreground";

  return (
    <View class="flex-1 pt-[env(safe-area-inset-top)] pr-[env(safe-area-inset-right)] pb-[env(safe-area-inset-bottom)] pl-[env(safe-area-inset-left)] p-6 gap-4 bg-background items-start justify-center">
      <Text class="text-2xl font-semibold text-foreground">
        FGO 自动化 · fgo-next
      </Text>
      <Text class="text-base text-foreground">{backend()}</Text>
      <Text class="text-base text-foreground">{detail()}</Text>
      <Text class="text-base text-foreground">{taskInfo()}</Text>
      {devices().map((d) => (
        <View
          role="button"
          class="rounded-(--radius) bg-secondary px-5 py-3 active:bg-secondary/80"
          onPress={() => {
            void connect(d.serial);
          }}
        >
          <Text class="text-base text-secondary-foreground">{deviceLine(d)}</Text>
        </View>
      ))}
      {shotSeq() > 0 ? (
        <Image
          src={screenshotUrl(DEFAULT_BASE_URL, shotSeq())}
          style={{ width: 360, height: 203 }}
        />
      ) : null}
      <View
        onPress={() => {
          void refresh();
          void refreshDevices();
        }}
        role="button"
        class={buttonClass}
      >
        <Text class={buttonTextClass}>刷新状态与设备</Text>
      </View>
      <View
        onPress={() => {
          void connect("");
        }}
        role="button"
        class={buttonClass}
      >
        <Text class={buttonTextClass}>自动连接首选设备</Text>
      </View>
      <View
        onPress={() => {
          void refreshScreenshot();
        }}
        role="button"
        class={buttonClass}
      >
        <Text class={buttonTextClass}>抓取预览截图</Text>
      </View>
      <View
        onPress={() => {
          void runPreview();
        }}
        role="button"
        class={buttonClass}
      >
        <Text class={buttonTextClass}>开始实时预览</Text>
      </View>
      <View
        onPress={() => {
          void haltTask();
        }}
        role="button"
        class={buttonClass}
      >
        <Text class={buttonTextClass}>停止任务</Text>
      </View>
      <View
        onPress={() => {
          void doReload();
        }}
        role="button"
        class={buttonClass}
      >
        <Text class={buttonTextClass}>重载模板缓存</Text>
      </View>
    </View>
  );
}

mount(App);
