// 编队确认页：1..9 用户编队可编辑，10 为智能编队（只读）。
// 所有操作提示统一走 Toast；编辑先存草稿，点击「保存编队」后生效。

import {
  Clipboard,
  computed,
  createMotion,
  effect,
  Picker,
  Scroll,
  signal,
  Text,
  View,
  windowSize,
} from "nsh";
import { Button, Dialog, Input, Menu, MenuItem, MenuSeparator } from "nsh/base";
import { FileDialog } from "nsh/desktop";
import { writeFile } from "fs/promises";
import {
  catalogImageUrl,
  fetchEquipCatalog,
  fetchFormationPresets,
  fetchFormations,
  fetchMysticCodeCatalog,
  fetchServantCatalog,
  fetchStatus,
  saveFormations,
  startFormationImport,
} from "../api";
import {
  appendLog,
  backendBaseUrl,
  backendToken,
  sidebarCollapsed,
  sidebarWidth,
} from "../store";
import { pushToast } from "../toast";
import type {
  EquipCatalogItem,
  Formation,
  FormationInventoryStatus,
  FormationPreset,
  FormationSlot,
  FormationsResponse,
  MysticCodeCatalogItem,
  ServantCatalogItem,
} from "../types";
import { ActionButton, SafeImage, StatusBadge } from "./ui";
import { SlotCard } from "./FormationCard";
import { FormationPicker, type PickerMode, type PickerTarget } from "./FormationPicker";
import { FormationPresetModal, type ApplyPresetOptions } from "./FormationPresetModal";
import {
  FormationImportConfirmDialog,
  FormationPasteImportDialog,
  type PendingFormationImport,
} from "./FormationImportExportDialog";
import { MysticCodePicker } from "./MysticCodePicker";
import {
  EMPTY_SLOT,
  cloneFormation,
  cloneSlot,
  POSITION_LABELS,
  SMART_SLOT,
  defaultFormation,
  defaultFormations,
  errText,
  exportAllFormationsJson,
  exportSingleFormationJson,
  normalizeFormations,
  parseImportedFormations,
  sanitizeFileNamePart,
  sleep,
  validateFormations,
} from "./formationShared";

const FORMATION_TAB_NUMBERS = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
const FRONT_INDICES = [0, 1, 2];
const BACK_INDICES = [3, 4, 5];

export function FormationPage() {
  const loading = signal(true);
  const loadError = signal("");
  const saving = signal(false);
  const importing = signal(false);
  const importConfirmOpen = signal(false);
  const importStage = signal("");
  const version = signal(1);
  const formations = signal<Formation[]>(defaultFormations());
  const baseline = signal<string>(JSON.stringify(defaultFormations()));
  const inventory = signal<FormationInventoryStatus | null>(null);
  const selectedSlot = signal(1);
  const editingName = signal(false);
  const pickerTarget = signal<PickerTarget | null>(null);
  const servantCatalog = signal<ServantCatalogItem[]>([]);
  const equipCatalog = signal<EquipCatalogItem[]>([]);
  const mysticCodeCatalog = signal<MysticCodeCatalogItem[]>([]);
  const presets = signal<FormationPreset[]>([]);
  const presetsLoading = signal(false);
  const presetsError = signal("");
  const presetModalOpen = signal(false);
  const mcPickerOpen = signal(false);
  const ioMenuOpen = signal(false);
  const ioPasteOpen = signal(false);
  const ioPasteText = signal("");
  const ioPasteError = signal("");
  const ioPending = signal<PendingFormationImport | null>(null);
  const ioTargetSlot = signal(1);
  const ioSaveNow = signal(false);
  const catalogError = signal("");
  const catalogLoading = signal(false);

  const busy = () => saving() || importing();
  const dirty = () => JSON.stringify(formations()) !== baseline();
  const contentWidth = () => {
    const w = windowSize().width || 740;
    const compact = w < 660;
    const sb = !compact && !sidebarCollapsed() ? sidebarWidth() + 6 : 0;
    return w - sb;
  };
  const sixUp = () => contentWidth() >= 660;
  const inventoryReady = () => {
    const inv = inventory();
    return Boolean(inv && inv.servants_ready && inv.equips_ready);
  };
  const contentMotion = createMotion({ enter: "fadeIn", duration: 180 });

  const inventorySummary = () => {
    const inv = inventory();
    if (!inv) return "暂未获取到图鉴数量";
    return `从者 ${inv.servants_count}（${
      inv.servants_ready ? "已就绪" : "未同步"
    }） · 礼装 ${inv.equips_count}（${inv.equips_ready ? "已就绪" : "未同步"}）`;
  };
  const inventoryTooltip = () => {
    const inv = inventory();
    if (!inv) return "尚未读取到图鉴状态";
    return `从者图鉴：${inv.servants_count} 条\n礼装图鉴：${inv.equips_count} 条`;
  };

  const currentFormation = computed<Formation>(() => {
    const list = formations();
    const slot = selectedSlot();
    return list.find((f) => f.slot === slot) ?? list[0] ?? defaultFormation(slot);
  });
  const selectedFormationTitle = () => {
    if (selectedSlot() === SMART_SLOT) return "智能编队";
    const f = currentFormation();
    return f.name || `编队 ${f.slot}`;
  };
  const servantMap = computed(() => {
    const m = new Map<string, ServantCatalogItem>();
    for (const s of servantCatalog()) {
      if (s && s.id) m.set(String(s.id), s);
    }
    return m;
  });
  const equipMap = computed(() => {
    const m = new Map<string, EquipCatalogItem>();
    for (const e of equipCatalog()) {
      if (e && e.id) m.set(String(e.id), e);
    }
    return m;
  });
  const mysticCodeMap = computed(() => {
    const m = new Map<number, MysticCodeCatalogItem>();
    for (const mc of mysticCodeCatalog()) {
      if (mc && mc.id) m.set(Number(mc.id), mc);
    }
    return m;
  });
  const presetMap = computed(() => {
    const m = new Map<string, FormationPreset>();
    for (const p of presets()) {
      if (p && p.id) m.set(p.id, p);
    }
    return m;
  });
  const currentMysticCode = computed(() => {
    const id = Number(currentFormation().mystic_code_id ?? 0);
    if (!id) return undefined;
    return mysticCodeMap().get(id);
  });
  const currentPreset = computed(() => {
    const pid = String(currentFormation().preset_id ?? "").trim();
    if (!pid) return undefined;
    return presetMap().get(pid);
  });
  const currentPresetMatches = computed(() => {
    const p = currentPreset();
    if (!p) return false;
    const f = currentFormation();
    const have = new Set(
      f.slots.filter((s) => !s.support && s.servant_id).map((s) => s.servant_id),
    );
    const req = p.slots.filter((s) => !s.support && s.servant_id).map((s) => s.servant_id);
    if (req.length === 0) return false;
    return req.every((id) => have.has(id));
  });

  function applyLoaded(resp: FormationsResponse): void {
    const list = normalizeFormations(resp.formations);
    version.set(Number(resp.version) || 1);
    formations.set(list);
    baseline.set(JSON.stringify(list));
    inventory.set(resp.inventory ?? null);
  }

  async function loadPresets(): Promise<void> {
    presetsLoading.set(true);
    presetsError.set("");
    const base = backendBaseUrl();
    const token = backendToken() || undefined;
    try {
      const resp = await fetchFormationPresets(base, token);
      if (Array.isArray(resp.presets)) {
        presets.set(resp.presets);
      } else {
        presetsError.set("热门编队格式异常");
      }
    } catch (e) {
      presetsError.set(`读取热门编队失败：${errText(e)}`);
    } finally {
      presetsLoading.set(false);
    }
  }

  async function loadCatalogs(): Promise<void> {
    catalogLoading.set(true);
    catalogError.set("");
    const base = backendBaseUrl();
    const token = backendToken() || undefined;
    const [servantsRes, equipsRes, mcRes] = await Promise.allSettled([
      fetchServantCatalog(base, token),
      fetchEquipCatalog(base, token),
      fetchMysticCodeCatalog(base, token),
    ]);
    const errors: string[] = [];
    if (servantsRes.status === "fulfilled" && Array.isArray(servantsRes.value)) {
      servantCatalog.set(servantsRes.value);
    } else {
      errors.push(
        `从者目录：${
          servantsRes.status === "rejected"
            ? errText(servantsRes.reason)
            : "返回格式异常"
        }`,
      );
    }
    if (equipsRes.status === "fulfilled" && Array.isArray(equipsRes.value)) {
      equipCatalog.set(equipsRes.value);
    } else {
      errors.push(
        `礼装目录：${
          equipsRes.status === "rejected"
            ? errText(equipsRes.reason)
            : "返回格式异常"
        }`,
      );
    }
    if (mcRes.status === "fulfilled" && Array.isArray(mcRes.value)) {
      mysticCodeCatalog.set(mcRes.value);
    }
    catalogError.set(errors.join("；"));
    catalogLoading.set(false);
  }

  async function loadAll(): Promise<void> {
    loading.set(true);
    const base = backendBaseUrl();
    const token = backendToken() || undefined;
    void loadCatalogs();
    void loadPresets();
    try {
      const resp = await fetchFormations(base, token);
      applyLoaded(resp);
      loadError.set("");
    } catch (e) {
      loadError.set(`读取编队失败：${errText(e)}`);
    } finally {
      loading.set(false);
    }
  }

  void loadAll();

  let prevSlotForName = 1;
  effect(() => {
    const slotNo = selectedSlot();
    if (slotNo !== prevSlotForName) {
      prevSlotForName = slotNo;
      editingName.set(false);
    }
  });

  function updateFormationName(raw: string): void {
    const slotNo = selectedSlot();
    if (slotNo === SMART_SLOT || busy()) return;
    formations.update((list) =>
      list.map((f) => (f.slot === slotNo ? { ...f, name: raw } : f)),
    );
  }

  function finishEditingName(): void {
    const slotNo = selectedSlot();
    if (slotNo !== SMART_SLOT) {
      formations.update((list) =>
        list.map((f) => {
          if (f.slot !== slotNo) return f;
          const trimmed = f.name.trim();
          return { ...f, name: trimmed || `编队 ${slotNo}` };
        }),
      );
    }
    editingName.set(false);
  }

  function openPicker(index: number, mode: PickerMode): void {
    if (selectedSlot() === SMART_SLOT || busy()) return;
    pickerTarget.set({ index, mode });
  }

  function mutateSlot(index: number, fn: (slot: FormationSlot) => FormationSlot): void {
    if (selectedSlot() === SMART_SLOT || busy()) return;
    const slotNo = selectedSlot();
    formations.update((list) =>
      list.map((f) => {
        if (f.slot !== slotNo) return f;
        return {
          ...f,
          slots: f.slots.map((s, i) => (i === index ? fn(cloneSlot(s)) : s)),
        };
      }),
    );
  }

  function applyPickerSlot(servantId: string, equipId: string): void {
    const t = pickerTarget();
    if (!t) return;
    mutateSlot(t.index, (s) => ({
      ...s,
      servant_id: servantId,
      equip_id: equipId,
    }));
  }

  function setSupportSlot(): void {
    const t = pickerTarget();
    if (!t) return;
    const idx = t.index;
    if (selectedSlot() === SMART_SLOT || busy()) return;
    const slotNo = selectedSlot();
    formations.update((list) =>
      list.map((f) => {
        if (f.slot !== slotNo) return f;
        const prevSupport = f.slots.find((s) => s.support);
        const keepServant = prevSupport?.servant_id ?? "";
        const keepEquip = prevSupport?.equip_id ?? "";
        return {
          ...f,
          slots: f.slots.map((s, i) => {
            if (i === idx) {
              return { servant_id: keepServant, equip_id: keepEquip, support: true };
            }
            if (s.support) return { servant_id: "", equip_id: "", support: false };
            return s;
          }),
        };
      }),
    );
    pickerTarget.set(null);
    const tip = `已将「${selectedFormationTitle()}」${POSITION_LABELS[idx] ?? `第${idx + 1}`}设为助战位`;
    appendLog("info", tip);
    pushToast(tip, "ok", { id: "formation-support" });
  }

  async function importFromGame(): Promise<void> {
    if (busy()) return;
    importing.set(true);
    importStage.set("");
    pushToast("正在从游戏读取编队…", "info", {
      id: "formation-import",
      timeout: null,
    });
    const base = backendBaseUrl();
    const token = backendToken() || undefined;
    appendLog("info", "开始从游戏读取编队");
    try {
      await startFormationImport(base, token);
      await sleep(350);
      let finished = false;
      for (let i = 0; i < 240; i++) {
        const st = await fetchStatus(base, token);
        if (st.task_id === "") {
          finished = true;
          break;
        }
        if (st.task_id !== "flow:formation_import") {
          throw new Error(`当前正在运行其他任务：${st.task_name || st.task_id}`);
        }
        const stageParts: string[] = [];
        if (st.stage) stageParts.push(st.stage);
        if (st.progress) stageParts.push(st.progress);
        if (stageParts.length > 0) importStage.set(stageParts.join(" · "));
        await sleep(500);
      }
      if (!finished) throw new Error("等待游戏读取完成超时");
      const resp = await fetchFormations(base, token);
      applyLoaded(resp);
      loadError.set("");
      appendLog("info", "读取任务已结束并刷新编队");
      pushToast("已从游戏读取并刷新编队", "ok", { id: "formation-import" });
    } catch (e) {
      appendLog("error", `从游戏读取编队失败：${errText(e)}`);
      pushToast(`读取编队失败：${errText(e)}`, "error", { id: "formation-import" });
    } finally {
      importing.set(false);
      importStage.set("");
    }
  }

  async function handleSave(): Promise<void> {
    if (busy()) return;
    const draft = normalizeFormations(formations());
    const invalid = validateFormations(draft);
    if (invalid) {
      pushToast(invalid, "warn", { id: "formation-save" });
      return;
    }
    saving.set(true);
    pushToast("正在保存编队…", "info", {
      id: "formation-save",
      timeout: null,
    });
    const base = backendBaseUrl();
    const token = backendToken() || undefined;
    try {
      await saveFormations(version(), draft, base, token);
      formations.set(draft);
      baseline.set(JSON.stringify(draft));
      appendLog("info", "编队配置已保存");
      pushToast("编队已保存", "ok", { id: "formation-save" });
    } catch (e) {
      appendLog("error", `保存编队失败：${errText(e)}`);
      pushToast(`保存编队失败：${errText(e)}`, "error", { id: "formation-save" });
    } finally {
      saving.set(false);
    }
  }

  function setMysticCode(id: number): void {
    const slotNo = selectedSlot();
    if (slotNo === SMART_SLOT || busy()) return;
    formations.update((list) =>
      list.map((f) => (f.slot === slotNo ? { ...f, mystic_code_id: id } : f)),
    );
  }

  function applyPreset(preset: FormationPreset, options: ApplyPresetOptions): void {
    const slotNo = options.targetSlot;
    if (slotNo < 1 || slotNo >= SMART_SLOT || busy()) return;
    formations.update((list) =>
      list.map((f) => {
        if (f.slot !== slotNo) return f;
        const prevSup = f.slots.find((s) => s.support);
        const nextSlots = preset.slots.map((s) => {
          if (s.support && !options.includeSupport) {
            return {
              servant_id: prevSup?.servant_id ?? "",
              equip_id: prevSup?.equip_id ?? "",
              support: true,
            };
          }
          return cloneSlot(s);
        });
        return {
          ...f,
          name: options.overwriteName ? preset.name : f.name,
          preset_id: preset.id,
          mystic_code_id: options.includeMysticCode
            ? Number(preset.mystic_code_id || 0)
            : Number(f.mystic_code_id || 0),
          slots: nextSlots,
        };
      }),
    );
    selectedSlot.set(slotNo);
    presetModalOpen.set(false);
    const msg = `已将「${preset.name}」应用到编队 ${slotNo}${options.saveNow ? "，正在保存…" : "（草稿）"}`;
    appendLog("info", msg);
    pushToast(msg, options.saveNow ? "info" : "ok", { id: "formation-preset" });
    if (options.saveNow) void handleSave();
  }

  function buildExportPayload(scope: "current" | "all"): {
    json: string;
    fileName: string;
    label: string;
  } {
    if (scope === "current") {
      const f = currentFormation();
      const label = f.slot === SMART_SLOT ? "智能编队" : `编队 ${f.slot}（${selectedFormationTitle()}）`;
      const slug = sanitizeFileNamePart(f.name);
      const fileName =
        f.slot === SMART_SLOT
          ? "neo-fgo-formation-smart.json"
          : `neo-fgo-formation-${f.slot}${slug && slug !== `编队_${f.slot}` ? `-${slug}` : ""}.json`;
      return { json: exportSingleFormationJson(f), fileName, label };
    }
    return {
      json: exportAllFormationsJson(formations(), version()),
      fileName: "neo-fgo-formations.json",
      label: "全部编队",
    };
  }

  async function copyFormationJson(scope: "current" | "all"): Promise<void> {
    const { json, label } = buildExportPayload(scope);
    try {
      const res = await Clipboard.writeText(json);
      if (res === "failed") {
        pushToast("写入剪贴板失败，请重试", "error", { id: "formation-io" });
        return;
      }
      const suffix = dirty() ? "（含未保存草稿）" : "";
      appendLog("info", `已复制${label} JSON 到剪贴板${suffix}`);
      pushToast(`已复制${label} JSON${suffix}`, "ok", { id: "formation-io" });
    } catch (e) {
      pushToast(`复制失败：${errText(e)}`, "error", { id: "formation-io" });
    }
  }

  async function exportFormationToFile(scope: "current" | "all"): Promise<void> {
    const { json, fileName, label } = buildExportPayload(scope);
    try {
      const targetPath = await FileDialog.saveFile({
        title: `导出${label}`,
        fileName,
        filters: [{ name: "JSON 文件", extensions: ["json"] }],
      });
      if (!targetPath) return;
      await writeFile(targetPath, json);
      appendLog("info", `已导出${label}至 ${targetPath}`);
      pushToast(`已导出${label}：${fileName}`, "ok", { id: "formation-io" });
    } catch (e) {
      appendLog("error", `导出${label}失败：${errText(e)}`);
      pushToast(`导出文件失败：${errText(e)}（可先使用「复制 JSON」）`, "error", {
        id: "formation-io",
      });
    }
  }

  function openImportPreview(sourceLabel: string, raw: string): string | null {
    const res = parseImportedFormations(raw);
    if ("error" in res) return res.error;
    if (res.kind === "single") {
      const cur = selectedSlot();
      const hinted = res.formation.slot;
      const defaultTarget =
        cur >= 1 && cur < SMART_SLOT
          ? cur
          : hinted >= 1 && hinted < SMART_SLOT
            ? hinted
            : 1;
      ioTargetSlot.set(defaultTarget);
    } else if (res.includedSlots.length === 0) {
      return "JSON 中仅包含只读的第 10 栏（智能编队），没有可导入的编队栏位";
    }
    ioSaveNow.set(false);
    ioPending.set({ sourceLabel, parsed: res });
    return null;
  }

  async function importFromClipboard(): Promise<void> {
    if (busy() || loading()) return;
    try {
      const text = await Clipboard.readText();
      if (!text.trim()) {
        pushToast("剪贴板为空，请先复制编队 JSON", "warn", { id: "formation-io" });
        return;
      }
      const err = openImportPreview("剪贴板", text);
      if (err) {
        pushToast(`导入解析失败：${err}`, "error", { id: "formation-io" });
      }
    } catch (e) {
      pushToast(`读取剪贴板失败：${errText(e)}`, "error", { id: "formation-io" });
    }
  }

  async function importFromFile(): Promise<void> {
    if (busy() || loading()) return;
    try {
      const files = await Picker.pickFiles({
        multiple: false,
        maxSize: 2 * 1024 * 1024,
        filters: [{ name: "JSON 文件", extensions: ["json"] }],
      });
      if (files.length === 0) return;
      const picked = files[0];
      if (picked.status === "tooLarge" || !picked.file) {
        pushToast("所选文件过大或无法读取内容（上限 2 MB）", "error", { id: "formation-io" });
        return;
      }
      const text = await picked.file.text();
      const err = openImportPreview(picked.name || "JSON 文件", text);
      if (err) {
        pushToast(`导入「${picked.name}」失败：${err}`, "error", { id: "formation-io" });
      }
    } catch (e) {
      pushToast(`选择文件失败：${errText(e)}`, "error", { id: "formation-io" });
    }
  }

  async function fillPasteFromClipboard(): Promise<void> {
    try {
      const text = await Clipboard.readText();
      if (!text.trim()) {
        ioPasteError.set("剪贴板中没有文本内容");
        return;
      }
      ioPasteText.set(text);
      ioPasteError.set("");
    } catch (e) {
      ioPasteError.set(`读取剪贴板失败：${errText(e)}`);
    }
  }

  function parsePasteJson(): void {
    const err = openImportPreview("粘贴文本", ioPasteText());
    if (err) {
      ioPasteError.set(err);
      return;
    }
    ioPasteError.set("");
    ioPasteOpen.set(false);
  }

  function confirmImportedFormations(): void {
    const pending = ioPending();
    if (!pending || busy()) return;
    const saveAfter = ioSaveNow();
    let msg = "";
    if (pending.parsed.kind === "single") {
      const target = ioTargetSlot();
      if (target < 1 || target >= SMART_SLOT) return;
      const next = cloneFormation({ ...pending.parsed.formation, slot: target });
      formations.update((list) =>
        list.map((f) => (f.slot === target ? next : f)),
      );
      selectedSlot.set(target);
      msg = `已从「${pending.sourceLabel}」导入「${next.name}」到编队 ${target}`;
    } else {
      const replaceSet = new Set(pending.parsed.includedSlots);
      const bySlot = new Map<number, Formation>();
      for (const f of pending.parsed.formations) {
        if (replaceSet.has(f.slot) && f.slot >= 1 && f.slot < SMART_SLOT) {
          bySlot.set(f.slot, cloneFormation(f));
        }
      }
      formations.update((list) =>
        list.map((f) => {
          if (f.slot === SMART_SLOT) return f;
          return bySlot.get(f.slot) ?? f;
        }),
      );
      const firstSlot = pending.parsed.includedSlots[0];
      if (selectedSlot() === SMART_SLOT && firstSlot >= 1 && firstSlot < SMART_SLOT) {
        selectedSlot.set(firstSlot);
      }
      msg = `已从「${pending.sourceLabel}」导入 ${pending.parsed.includedSlots.length} 栏编队`;
    }
    ioPending.set(null);
    appendLog("info", `${msg}${saveAfter ? "，正在保存…" : "（草稿）"}`);
    pushToast(`${msg}${saveAfter ? "，正在保存…" : "（草稿）"}`, saveAfter ? "info" : "ok", {
      id: "formation-io",
    });
    if (saveAfter) void handleSave();
  }

  const renderSlot = (i: number) => (
    <SlotCard
      index={i}
      slot={() => currentFormation().slots[i] ?? EMPTY_SLOT}
      canEdit={() => selectedSlot() !== SMART_SLOT && !busy()}
      onPickServant={() => openPicker(i, "servant")}
      onPickEquip={() => openPicker(i, "equip")}
      baseUrl={() => backendBaseUrl()}
      servantOf={(id) => servantMap().get(id)}
      equipOf={(id) => equipMap().get(id)}
      inventoryReady={() => inventoryReady()}
      compact={() => true}
      layout={() => (sixUp() ? "vertical" : "horizontal")}
    />
  );

  return (
    <View
      testID="formation-page"
      class="flex-1 h-full bg-transparent flex-col overflow-hidden"
    >
      <View style={contentMotion.style} class="flex-1 flex-col min-h-0">
        {/* 顶部轻量抬头（支持直接点击编队名编辑）+ 从游戏读取 + 横向可滚动胶囊栏 */}
        <View class="px-4 pt-3.5 pb-2.5 border-b border-black/[0.06] dark:border-white/[0.08] gap-2 shrink-0">
          <View class="flex-row items-center justify-between gap-2 flex-wrap">
            <View class="flex-row items-center gap-2 min-w-0 flex-1">
              <Text class="text-[16px] leading-[22px] font-semibold text-foreground shrink-0">
                编队
              </Text>
              <If
                when={selectedSlot() !== SMART_SLOT && editingName()}
                else={
                  <If
                    when={selectedSlot() !== SMART_SLOT}
                    else={
                      <View class="flex-row items-center gap-1.5 min-w-0">
                        <Text
                          testID="formation-current-name"
                          class="text-[14px] leading-[20px] font-semibold text-primary dark:text-[#93C5FD]"
                          style={{ numberOfLines: 1 }}
                        >
                          {selectedFormationTitle()}
                        </Text>
                        <StatusBadge text="只读" tone="warn" class="px-1.5" />
                      </View>
                    }
                  >
                    <Button
                      testID="formation-name-edit-btn"
                      accessibilityLabel="点击编辑编队名称"
                      tooltip="点击修改编队名称"
                      disabled={busy()}
                      onPress={() => editingName.set(true)}
                      class="px-2 py-0.5 rounded-[5px] bg-transparent hover:bg-black/[0.045] dark:hover:bg-white/[0.08] border border-transparent hover:border-black/[0.08] transition-colors flex-row items-center gap-1 min-w-0 disabled:opacity-60"
                    >
                      <Text
                        testID="formation-current-name"
                        class="text-[14px] leading-[20px] font-semibold text-primary dark:text-[#93C5FD]"
                        style={{ numberOfLines: 1 }}
                      >
                        {selectedFormationTitle()}
                      </Text>
                      <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">
                        ✎
                      </Text>
                    </Button>
                    <If when={Boolean(currentFormation().preset_id)}>
                      <StatusBadge
                        text={
                          currentPreset()
                            ? currentPresetMatches()
                              ? "自动最优"
                              : "预设已调整"
                            : "已关联预设"
                        }
                        tone={currentPresetMatches() ? "ok" : "neutral"}
                        class="px-1.5 py-0 shrink-0"
                      />
                    </If>
                  </If>
                }
              >
                <View class="flex-row items-center gap-1 min-w-0">
                  <Input
                    testID="formation-name-input"
                    accessibilityLabel="编队名称"
                    value={currentFormation().name}
                    placeholder={`编队 ${selectedSlot()}`}
                    onChange={(e) => updateFormationName(e.value)}
                    onBlur={() => finishEditingName()}
                    class="w-[148px] h-[32px] px-2.5 rounded-[5px] border border-primary/40 bg-white dark:bg-card text-[14px] leading-[20px] text-foreground"
                  />
                  <ActionButton
                    testID="formation-name-done-btn"
                    label="完成"
                    size="xs"
                    variant="ghost"
                    onPress={finishEditingName}
                  />
                </View>
              </If>
            </View>
            <View class="flex-row items-center gap-1.5 shrink-0">
              <If when={dirty()}>
                <StatusBadge text="未保存" tone="warn" class="px-1.5" />
              </If>
              <If when={loading()}>
                <Text class="text-[12px] leading-[16px] text-muted-foreground">加载中…</Text>
              </If>
              <ActionButton
                testID="formation-preset-btn"
                label="热门编队"
                size="xs"
                variant="secondary"
                disabled={busy() || loading()}
                onPress={() => presetModalOpen.set(true)}
              />
              <ActionButton
                testID="formation-import-btn"
                label={importing() ? "读取中…" : "从游戏读取"}
                size="xs"
                variant="secondary"
                disabled={busy() || loading()}
                onPress={() => {
                  if (!busy() && !loading()) importConfirmOpen.set(true);
                }}
              />
              <Menu
                open={ioMenuOpen()}
                presentation="popover"
                placement="bottom"
                align="end"
                offset={4}
                onOpenChange={(e) => {
                  if (e.open && loading()) return;
                  ioMenuOpen.set(e.open);
                }}
                popupClass="bg-popover border border-border rounded-[8px] shadow-lg p-1 min-w-[188px] origin-top-right transition-all duration-100 ease-out"
                popupStartingClass="opacity-0 scale-95"
                popupEndingClass="opacity-0 scale-95 transition-all duration-100"
                trigger={
                  <View
                    testID="formation-io-menu-btn"
                    accessibilityLabel="编队导入与导出菜单"
                    class={`h-[24px] px-2 rounded-[6px] flex-row items-center gap-1 bg-white/85 border border-[#DCE1E8] hover:bg-white active:bg-[#F1F4F8] dark:bg-white/[0.08] dark:border-white/[0.12] dark:hover:bg-white/[0.14] transition-all duration-150 ease-out focus-visible:outline-2 focus-visible:outline-ring ${
                      loading() ? "opacity-40" : ""
                    }`}
                  >
                    <Text class="text-[12px] leading-[16px] font-normal text-foreground">
                      导入/导出
                    </Text>
                    <Text class="text-[10px] leading-[14px] text-muted-foreground">▾</Text>
                  </View>
                }
              >
                <MenuItem
                  testID="formation-export-current-copy"
                  class="px-2.5 py-1.5 rounded-[5px] transition-colors duration-100 hover:bg-secondary focus:bg-secondary"
                  onSelect={() => void copyFormationJson("current")}
                >
                  <Text class="text-[13px] leading-[18px] text-popover-foreground">
                    复制当前编队 JSON
                  </Text>
                </MenuItem>
                <MenuItem
                  testID="formation-export-all-copy"
                  class="px-2.5 py-1.5 rounded-[5px] transition-colors duration-100 hover:bg-secondary focus:bg-secondary"
                  onSelect={() => void copyFormationJson("all")}
                >
                  <Text class="text-[13px] leading-[18px] text-popover-foreground">
                    复制全部编队 JSON
                  </Text>
                </MenuItem>
                <MenuItem
                  testID="formation-export-current-file"
                  class="px-2.5 py-1.5 rounded-[5px] transition-colors duration-100 hover:bg-secondary focus:bg-secondary"
                  onSelect={() => void exportFormationToFile("current")}
                >
                  <Text class="text-[13px] leading-[18px] text-popover-foreground">
                    导出当前编队为文件…
                  </Text>
                </MenuItem>
                <MenuItem
                  testID="formation-export-all-file"
                  class="px-2.5 py-1.5 rounded-[5px] transition-colors duration-100 hover:bg-secondary focus:bg-secondary"
                  onSelect={() => void exportFormationToFile("all")}
                >
                  <Text class="text-[13px] leading-[18px] text-popover-foreground">
                    导出全部编队为文件…
                  </Text>
                </MenuItem>
                <MenuSeparator class="my-1 h-[1px] bg-border" />
                <MenuItem
                  testID="formation-import-clipboard"
                  disabled={busy() || loading()}
                  class="px-2.5 py-1.5 rounded-[5px] transition-colors duration-100 hover:bg-secondary focus:bg-secondary disabled:opacity-40"
                  onSelect={() => void importFromClipboard()}
                >
                  <Text class="text-[13px] leading-[18px] text-popover-foreground">
                    从剪贴板导入
                  </Text>
                </MenuItem>
                <MenuItem
                  testID="formation-import-file"
                  disabled={busy() || loading()}
                  class="px-2.5 py-1.5 rounded-[5px] transition-colors duration-100 hover:bg-secondary focus:bg-secondary disabled:opacity-40"
                  onSelect={() => void importFromFile()}
                >
                  <Text class="text-[13px] leading-[18px] text-popover-foreground">
                    从 JSON 文件导入…
                  </Text>
                </MenuItem>
                <MenuItem
                  testID="formation-import-paste"
                  disabled={busy() || loading()}
                  class="px-2.5 py-1.5 rounded-[5px] transition-colors duration-100 hover:bg-secondary focus:bg-secondary disabled:opacity-40"
                  onSelect={() => {
                    ioPasteError.set("");
                    ioPasteOpen.set(true);
                  }}
                >
                  <Text class="text-[13px] leading-[18px] text-popover-foreground">
                    粘贴 JSON 导入…
                  </Text>
                </MenuItem>
              </Menu>
            </View>
          </View>

          <Scroll
            horizontal
            scrollbar={false}
            class="w-full"
            contentClass="flex-row items-center gap-1.5 pr-2"
          >
            <View testID="formation-tabs" class="flex-row items-center gap-1.5">
              <Each of={FORMATION_TAB_NUMBERS} key={(n) => String(n)}>
                {(n) => {
                  const active = () => selectedSlot() === n();
                  const smart = () => n() === SMART_SLOT;
                  return (
                    <Button
                      testID={`formation-tab-${n()}`}
                      accessibilityLabel={smart() ? "智能编队" : `编队 ${n()}`}
                      selected={active()}
                      disabled={busy()}
                      onPress={() => selectedSlot.set(n())}
                      class={`h-[30px] px-3 rounded-full items-center justify-center shrink-0 border transition-all duration-150 ease-out active:scale-[0.97] disabled:opacity-50 ${
                        smart() ? "min-w-[56px]" : "min-w-[44px]"
                      } ${
                        active()
                          ? smart()
                            ? "bg-[#FEF3C7] border-[#D97706]/45 dark:bg-[#3A2B12] dark:border-[#F59E0B]/50"
                            : "bg-[#0067C0]/[0.12] border-[#0067C0]/30 dark:bg-[#3B82F6]/[0.2] dark:border-[#60A5FA]/40"
                          : smart()
                            ? "bg-white/55 border-[#D97706]/25 hover:bg-[#FEF3C7]/60 dark:bg-white/[0.04] dark:border-[#F59E0B]/25"
                            : "bg-white/55 border-black/[0.06] hover:bg-white/85 dark:bg-white/[0.05] dark:border-white/[0.08] dark:hover:bg-white/[0.1]"
                      }`}
                    >
                      <Text
                        class={`text-[14px] leading-[20px] ${
                          active()
                            ? smart()
                              ? "font-semibold text-[#9A5B13] dark:text-[#FCD34D]"
                              : "font-semibold text-[#005A9E] dark:text-[#93C5FD]"
                            : smart()
                              ? "font-normal text-[#9A5B13]/90 dark:text-[#FCD34D]/90"
                              : "font-normal text-foreground/85"
                        }`}
                        style={{ fontVariant: ["tabular-nums"], numberOfLines: 1 }}
                      >
                        {smart() ? "智能" : String(n())}
                      </Text>
                    </Button>
                  );
                }}
              </Each>
            </View>
          </Scroll>
        </View>

        <Scroll
          scrollbar={false}
          class="flex-1"
          contentClass={`${sixUp() ? "px-4 py-3 gap-3" : "px-3.5 py-2 gap-1.5"}`}
        >
          <If when={Boolean(loadError())}>
            <View class="px-3 py-2 rounded-[8px] bg-[#FDE8E8]/90 dark:bg-[#3F1919] border border-[#FCA5A5]/45 flex-row items-center justify-between gap-2">
              <Text class="flex-1 text-[12px] leading-[16px] text-[#B91C1C] dark:text-[#FCA5A5]">
                {loadError()}
              </Text>
              <ActionButton
                testID="formation-retry-btn"
                label="重试"
                size="xs"
                variant="secondary"
                disabled={loading()}
                onPress={() => void loadAll()}
              />
            </View>
          </If>

          <If when={selectedSlot() === SMART_SLOT}>
            <View
              testID="formation-smart-note"
              class="px-3 py-2 rounded-[8px] bg-[#FEF3C7]/85 dark:bg-[#3A2B12] border border-[#E8B34B]/35 flex-row items-center justify-between gap-2"
            >
              <View class="flex-row items-center gap-1.5">
                <Text class="text-[14px] leading-[20px] font-semibold text-[#7A4A0B] dark:text-[#FCD34D]">
                  智能编队
                </Text>
                <StatusBadge text="只读" tone="warn" class="px-1.5 py-0" />
              </View>
              <Text class="text-[12px] leading-[16px] font-normal text-[#9A5B13] dark:text-[#FDE68A]">
                由系统自动维护，暂不支持手动修改
              </Text>
            </View>
          </If>

          <If
            when={sixUp()}
            else={
              <View class="flex-row items-stretch gap-2">
                <View class="flex-1 min-w-0 gap-1.5">
                  <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground px-0.5">
                    前排（第一 ~ 第三）
                  </Text>
                  <View class="gap-1.5">
                    <Each of={FRONT_INDICES} key={(i) => String(i)}>
                      {(i) => renderSlot(i())}
                    </Each>
                  </View>
                </View>

                <View class="w-[1px] mt-5 mb-1 bg-black/[0.08] dark:bg-white/[0.1]" />

                <View class="flex-1 min-w-0 gap-1.5">
                  <View class="flex-row items-center justify-between px-0.5">
                    <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                      后排（第四 ~ 第六）
                    </Text>
                    <Text class="text-[11px] leading-[16px] text-muted-foreground/80">
                      {selectedSlot() === SMART_SLOT ? "只读预览" : "点击编辑"}
                    </Text>
                  </View>
                  <View class="gap-1.5">
                    <Each of={BACK_INDICES} key={(i) => String(i)}>
                      {(i) => renderSlot(i())}
                    </Each>
                  </View>
                </View>
              </View>
            }
          >
            <View class="gap-1.5">
              <View class="flex-row items-center justify-between gap-2 px-0.5">
                <View class="flex-row items-center gap-1.5 shrink-0">
                  <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                    前排（第一 ~ 第三）
                  </Text>
                  <Text class="text-[12px] leading-[16px] text-muted-foreground/60">·</Text>
                  <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                    后排（第四 ~ 第六）
                  </Text>
                </View>
                <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground shrink-0">
                  {selectedSlot() === SMART_SLOT ? "只读预览" : "点击卡位编辑"}
                </Text>
              </View>
              <View class="flex-row items-stretch gap-1.5">
                <Each of={FRONT_INDICES} key={(i) => String(i)}>
                  {(i) => renderSlot(i())}
                </Each>
                <View class="w-[1px] my-2 bg-black/[0.08] dark:bg-white/[0.1]" />
                <Each of={BACK_INDICES} key={(i) => String(i)}>
                  {(i) => renderSlot(i())}
                </Each>
              </View>
            </View>
          </If>

          <If when={selectedSlot() !== SMART_SLOT}>
            <View
              testID="formation-mystic-code-bar"
              class={`px-3 ${sixUp() ? "py-2" : "py-1.5"} rounded-[8px] border border-black/[0.06] dark:border-white/[0.08] bg-white/65 dark:bg-white/[0.04] flex-row items-center justify-between gap-2.5`}
            >
              <View class="flex-row items-center gap-2.5 min-w-0 flex-1">
                <View class="w-[34px] h-[34px] rounded-[6px] overflow-hidden border border-black/[0.08] dark:border-white/[0.1] shrink-0 bg-black/[0.04] items-center justify-center">
                  <If
                    when={Boolean(currentMysticCode()?.has_icon)}
                    else={
                      <Text class="text-[11px] leading-[14px] text-muted-foreground">
                        服
                      </Text>
                    }
                  >
                    <SafeImage
                      src={catalogImageUrl(
                        backendBaseUrl(),
                        "mystic_code",
                        String(currentMysticCode()!.id),
                      )}
                      label={currentMysticCode()!.name}
                      objectFit="cover"
                      class="w-full h-full"
                    />
                  </If>
                </View>
                <View class="min-w-0 flex-1 gap-0.5">
                  <View class="flex-row items-center gap-1.5 min-w-0">
                    <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">
                      御主服装
                    </Text>
                    <Text
                      testID="formation-mystic-code-name"
                      class="text-[13px] leading-[18px] font-semibold text-foreground"
                      style={{ numberOfLines: 1 }}
                    >
                      {currentMysticCode()?.name ??
                        (Number(currentFormation().mystic_code_id ?? 0) > 0
                          ? `礼装 #${currentFormation().mystic_code_id}`
                          : "不指定（沿用游戏当前）")}
                    </Text>
                    <If when={Boolean(currentMysticCode()?.order_change)}>
                      <StatusBadge text="换人" tone="warn" class="px-1.5 py-0 shrink-0" />
                    </If>
                  </View>
                  <Text
                    class="text-[11px] leading-[15px] text-muted-foreground"
                    style={{ numberOfLines: 1 }}
                  >
                    {currentPreset() && currentPresetMatches()
                      ? `已自动关联「${currentPreset()!.name}」最优战斗节奏 · 开战前自动核对服装`
                      : "智能战斗将根据当前阵容与实际穿戴服装自动选择最优节奏与换人时机"}
                  </Text>
                </View>
              </View>
              <ActionButton
                testID="formation-mystic-code-btn"
                label="更换服装"
                size="xs"
                variant="secondary"
                disabled={busy() || loading()}
                onPress={() => mcPickerOpen.set(true)}
              />
            </View>
          </If>

          <If when={Boolean(catalogError()) && !saving()}>
            <View class="px-3 py-2 rounded-[8px] bg-[#FEF3C7]/85 dark:bg-[#3A2B12] border border-[#E8B34B]/35 flex-row items-center justify-between gap-2">
              <Text class="flex-1 text-[12px] leading-[16px] text-[#9A5B13] dark:text-[#FCD34D]">
                图鉴未完全加载：{catalogError()}
              </Text>
              <ActionButton
                label="重试"
                size="xs"
                variant="secondary"
                disabled={catalogLoading()}
                onPress={() => void loadCatalogs()}
              />
            </View>
          </If>
        </Scroll>

        {/* 底部轻量毛玻璃操作栏 */}
        <View class="px-4 py-2.5 bg-white/45 dark:bg-white/[0.03] border-t border-black/[0.06] dark:border-white/[0.08] flex-row flex-wrap items-center justify-between gap-2 shrink-0">
          <View tooltip={inventoryTooltip()} class="flex-1 min-w-[180px] gap-0.5">
            <Text
              testID="formation-inventory-status"
              class="text-[12px] leading-[16px] font-normal text-foreground/85"
              style={{ fontVariant: ["tabular-nums"] }}
            >
              {inventorySummary()}
            </Text>
            <If when={importing() && importStage().length > 0}>
              <Text class="text-[12px] leading-[16px] text-primary dark:text-[#93C5FD]">
                {importStage()}
              </Text>
            </If>
            <If when={!importing() && !inventoryReady()}>
              <Text
                testID="formation-inventory-warning"
                class="text-[12px] leading-[16px] font-normal text-[#B45309] dark:text-[#FCD34D]"
              >
                图鉴未就绪，请先同步后查看完整头像与名称
              </Text>
            </If>
          </View>

          <View class="flex-row items-center gap-2 shrink-0">
            <ActionButton
              testID="formation-save-btn"
              label={saving() ? "保存中…" : "保存编队"}
              size="sm"
              variant="primary"
              disabled={busy() || loading()}
              onPress={() => void handleSave()}
            />
          </View>
        </View>
      </View>

      <FormationPicker
        target={() => pickerTarget()}
        formationTitle={() => selectedFormationTitle()}
        slot={() => {
          const t = pickerTarget();
          return !t
            ? EMPTY_SLOT
            : currentFormation().slots[t.index] ?? EMPTY_SLOT;
        }}
        slots={() => currentFormation().slots}
        canEdit={() => selectedSlot() !== SMART_SLOT && !busy()}
        baseUrl={() => backendBaseUrl()}
        servants={() => servantCatalog()}
        equips={() => equipCatalog()}
        catalogError={() => catalogError()}
        catalogLoading={() => catalogLoading()}
        onChangeMode={(m) => {
          const t = pickerTarget();
          if (t) pickerTarget.set({ index: t.index, mode: m });
        }}
        onReloadCatalog={() => void loadCatalogs()}
        onApplySlot={applyPickerSlot}
        onSetSupport={setSupportSlot}
        onClose={() => pickerTarget.set(null)}
      />

      <FormationPresetModal
        open={() => presetModalOpen()}
        defaultSlot={() => selectedSlot()}
        formations={() => formations()}
        presets={() => presets()}
        presetsLoading={() => presetsLoading()}
        presetsError={() => presetsError()}
        inventoryReady={() => inventoryReady()}
        baseUrl={() => backendBaseUrl()}
        servantMap={() => servantMap()}
        equipMap={() => equipMap()}
        mysticCodeMap={() => mysticCodeMap()}
        busy={() => busy()}
        onReload={() => void loadPresets()}
        onApply={applyPreset}
        onClose={() => presetModalOpen.set(false)}
      />

      <MysticCodePicker
        open={() => mcPickerOpen()}
        selectedId={() => Number(currentFormation().mystic_code_id ?? 0)}
        baseUrl={() => backendBaseUrl()}
        items={() => mysticCodeCatalog()}
        onSelect={setMysticCode}
        onClose={() => mcPickerOpen.set(false)}
      />

      <Dialog
        testID="formation-import-confirm-dialog"
        open={importConfirmOpen()}
        role="alertdialog"
        animation="fade"
        accessibilityLabel="确认从游戏读取编队"
        accessibilityDescription="读取完成后将覆盖本地当前的全部编队配置（第 1–10 栏）。"
        onOpenChange={(e) => importConfirmOpen.set(e.open)}
        backdropClass="bg-black/25 transition-opacity duration-150 ease-out"
        class="m-auto max-w-[92%] w-[400px] bg-card border border-border rounded-[10px] shadow-xl overflow-hidden"
      >
        <View class="p-4 gap-3">
          <View class="gap-1.5">
            <Text class="text-[16px] leading-[22px] font-semibold text-foreground">
              确认从游戏读取编队？
            </Text>
            <Text class="text-[14px] leading-[20px] text-muted-foreground">
              将依次读取游戏内第 1–10 栏编队（含从者、礼装、助战位与御主礼装）。读取完成后会覆盖当前的全部编队配置，且无法撤销。
            </Text>
          </View>

          <If when={dirty()}>
            <View class="px-3 py-2 rounded-[7px] bg-[#FEF3C7] dark:bg-[#3A2B12] border border-[#D97706]/30 dark:border-[#F59E0B]/35">
              <Text class="text-[12px] leading-[16px] text-[#92400E] dark:text-[#FCD34D]">
                检测到当前有未保存的本地修改，继续读取后这些修改也会被覆盖。
              </Text>
            </View>
          </If>

          <View class="flex-row items-center justify-end gap-2 pt-1">
            <Button
              testID="formation-import-cancel-btn"
              accessibilityLabel="取消读取"
              onPress={() => importConfirmOpen.set(false)}
              class="h-[32px] px-3.5 rounded-[6px] border border-border bg-white hover:bg-[#F7F9FC] active:bg-[#EFF2F6] dark:bg-white/[0.06] dark:hover:bg-white/[0.1] items-center justify-center transition-colors duration-150"
            >
              <Text class="text-[14px] leading-[20px] font-normal text-foreground">
                取消
              </Text>
            </Button>
            <Button
              testID="formation-import-confirm-btn"
              accessibilityLabel="确认读取并覆盖"
              onPress={() => {
                importConfirmOpen.set(false);
                void importFromGame();
              }}
              class="h-[32px] px-3.5 rounded-[6px] bg-destructive hover:bg-destructive/90 active:opacity-90 items-center justify-center transition-all duration-150"
            >
              <Text class="text-[14px] leading-[20px] font-semibold text-white">
                确认读取并覆盖
              </Text>
            </Button>
          </View>
        </View>
      </Dialog>

      <FormationPasteImportDialog
        open={() => ioPasteOpen()}
        text={() => ioPasteText()}
        error={() => ioPasteError()}
        onChangeText={(v) => {
          ioPasteText.set(v);
          if (ioPasteError()) ioPasteError.set("");
        }}
        onFillFromClipboard={() => void fillPasteFromClipboard()}
        onParse={parsePasteJson}
        onClose={() => ioPasteOpen.set(false)}
      />

      <FormationImportConfirmDialog
        pending={() => ioPending()}
        targetSlot={() => ioTargetSlot()}
        saveNow={() => ioSaveNow()}
        dirty={() => dirty()}
        formations={() => formations()}
        baseUrl={() => backendBaseUrl()}
        servantMap={() => servantMap()}
        equipMap={() => equipMap()}
        mysticCodeMap={() => mysticCodeMap()}
        onChangeTargetSlot={(s) => ioTargetSlot.set(s)}
        onChangeSaveNow={(v) => ioSaveNow.set(v)}
        onConfirm={confirmImportedFormations}
        onClose={() => ioPending.set(null)}
      />
    </View>
  );
}
