// 编队（Formation）确认页：1..9 用户编队可编辑，10 为智能编队保留只读。
// 数据契约见 src/types.ts / games/fgo/core/formations.zig；所有编辑先写本地草稿，点击「保存编队」才落盘。

import { computed, createMotion, Scroll, signal, Text, View } from "nsh";
import { Button } from "nsh/base";
import {
  fetchEquipCatalog,
  fetchFormations,
  fetchServantCatalog,
  fetchStatus,
  saveFormations,
  startFormationImport,
} from "../api";
import { appendLog, backendBaseUrl, backendToken } from "../store";
import { pushToast } from "../toast";
import type {
  EquipCatalogItem,
  Formation,
  FormationInventoryStatus,
  FormationSlot,
  FormationsResponse,
  ServantCatalogItem,
} from "../types";
import { ActionButton, StatusBadge } from "./ui";
import { SlotCard } from "./FormationCard";
import { FormationPicker } from "./FormationPicker";
import {
  CARD_INDICES,
  EMPTY_SLOT,
  cloneSlot,
  POSITION_LABELS,
  SMART_SLOT,
  defaultFormation,
  defaultFormations,
  errText,
  normalizeFormations,
  sleep,
  validateFormations,
} from "./formationShared";

const FORMATION_TAB_NUMBERS = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];

export function FormationPage() {
  const loading = signal(true);
  const loadError = signal("");
  const saving = signal(false);
  const importing = signal(false);
  const importStage = signal("");
  const version = signal(1);
  const formations = signal<Formation[]>(defaultFormations());
  const baseline = signal<string>(JSON.stringify(defaultFormations()));
  const inventory = signal<FormationInventoryStatus | null>(null);
  const selectedSlot = signal(1);
  const pickerIndex = signal<number | null>(null);
  const servantCatalog = signal<ServantCatalogItem[]>([]);
  const equipCatalog = signal<EquipCatalogItem[]>([]);
  const catalogError = signal("");
  const catalogLoading = signal(false);
  const message = signal("");
  const messageTone = signal<"info" | "ok" | "error">("info");

  const busy = () => saving() || importing();
  const dirty = () => JSON.stringify(formations()) !== baseline();
  const inventoryReady = () => {
    const inv = inventory();
    return Boolean(inv && inv.servants_ready && inv.equips_ready);
  };
  const contentMotion = createMotion({ enter: "fadeIn", duration: 180 });

  const inventorySummary = () => {
    const inv = inventory();
    if (!inv) return "库存状态未知";
    return `库存：从者 ${inv.servants_count}（${
      inv.servants_ready ? "就绪" : "未就绪"
    }） · 礼装 ${inv.equips_count}（${inv.equips_ready ? "就绪" : "未就绪"}）`;
  };
  const inventoryTooltip = () => {
    const inv = inventory();
    if (!inv) return "尚未读取到库存状态";
    return `从者库存：${inv.servants_path}\n礼装库存：${inv.equips_path}`;
  };

  const currentFormation = computed<Formation>(() => {
    const list = formations();
    const slot = selectedSlot();
    return list.find((f) => f.slot === slot) ?? list[0] ?? defaultFormation(slot);
  });
  const selectedFormationTitle = () => {
    if (selectedSlot() === SMART_SLOT) return "智能编队（保留）";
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

  function setMessage(text: string, tone: "info" | "ok" | "error"): void {
    message.set(text);
    messageTone.set(tone);
  }

  function applyLoaded(resp: FormationsResponse): void {
    const list = normalizeFormations(resp.formations);
    version.set(Number(resp.version) || 1);
    formations.set(list);
    baseline.set(JSON.stringify(list));
    inventory.set(resp.inventory ?? null);
  }

  async function loadCatalogs(): Promise<void> {
    catalogLoading.set(true);
    catalogError.set("");
    const base = backendBaseUrl();
    const token = backendToken() || undefined;
    const [servantsRes, equipsRes] = await Promise.allSettled([
      fetchServantCatalog(base, token),
      fetchEquipCatalog(base, token),
    ]);
    const errors: string[] = [];
    if (servantsRes.status === "fulfilled" && Array.isArray(servantsRes.value)) {
      servantCatalog.set(servantsRes.value);
    } else {
      errors.push(
        `从者目录: ${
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
        `礼装目录: ${
          equipsRes.status === "rejected"
            ? errText(equipsRes.reason)
            : "返回格式异常"
        }`,
      );
    }
    catalogError.set(errors.join("；"));
    catalogLoading.set(false);
  }

  async function loadAll(): Promise<void> {
    loading.set(true);
    const base = backendBaseUrl();
    const token = backendToken() || undefined;
    void loadCatalogs();
    try {
      const resp = await fetchFormations(base, token);
      applyLoaded(resp);
      loadError.set("");
      setMessage("", "info");
    } catch (e) {
      loadError.set(`读取编队失败: ${errText(e)}`);
    } finally {
      loading.set(false);
    }
  }

  void loadAll();

  function openPicker(index: number): void {
    if (selectedSlot() === SMART_SLOT || busy()) return;
    pickerIndex.set(index);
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

  function pickServant(id: string): void {
    const idx = pickerIndex();
    if (idx === null) return;
    mutateSlot(idx, (s) => (s.support ? s : { ...s, servant_id: id }));
  }

  function pickEquip(id: string): void {
    const idx = pickerIndex();
    if (idx === null) return;
    mutateSlot(idx, (s) => (s.support ? s : { ...s, equip_id: id }));
  }

  function clearEquip(): void {
    const idx = pickerIndex();
    if (idx === null) return;
    mutateSlot(idx, (s) => (s.support ? s : { ...s, equip_id: "" }));
  }

  function clearSlot(): void {
    const idx = pickerIndex();
    if (idx === null) return;
    mutateSlot(idx, (s) => ({ servant_id: "", equip_id: "", support: s.support }));
  }

  function setSupportSlot(): void {
    const idx = pickerIndex();
    if (idx === null) return;
    if (selectedSlot() === SMART_SLOT || busy()) return;
    const slotNo = selectedSlot();
    formations.update((list) =>
      list.map((f) => {
        if (f.slot !== slotNo) return f;
        return {
          ...f,
          slots: f.slots.map((s, i) => {
            if (i === idx) return { servant_id: "", equip_id: "", support: true };
            if (s.support) return { servant_id: "", equip_id: "", support: false };
            return s;
          }),
        };
      }),
    );
    pickerIndex.set(null);
    const tip = `已将「${selectedFormationTitle()}」${POSITION_LABELS[idx] ?? `第${idx + 1}`}卡位设为助战位`;
    appendLog("info", tip);
    pushToast(tip, "ok", { id: "formation-support" });
  }

  async function importFromGame(): Promise<void> {
    if (busy()) return;
    importing.set(true);
    importStage.set("");
    setMessage("正在从游戏读取编队…", "info");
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
      setMessage("读取任务已结束并刷新编队（若识别失败请查看日志）", "ok");
      appendLog("info", "读取任务已结束并刷新编队");
      pushToast("编队读取完成并已刷新", "ok", { id: "formation-import" });
    } catch (e) {
      setMessage(`读取失败: ${errText(e)}`, "error");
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
      setMessage(invalid, "error");
      pushToast(invalid, "warn", { id: "formation-save" });
      return;
    }
    saving.set(true);
    setMessage("正在保存编队…", "info");
    const base = backendBaseUrl();
    const token = backendToken() || undefined;
    try {
      await saveFormations(version(), draft, base, token);
      formations.set(draft);
      baseline.set(JSON.stringify(draft));
      setMessage("编队已保存", "ok");
      appendLog("info", "编队配置已保存");
      pushToast("编队已保存", "ok", { id: "formation-save" });
    } catch (e) {
      setMessage(`保存失败: ${errText(e)}`, "error");
      appendLog("error", `保存编队失败：${errText(e)}`);
      pushToast(`保存编队失败：${errText(e)}`, "error", { id: "formation-save" });
    } finally {
      saving.set(false);
    }
  }

  const messageBoxClass = () => {
    const tone = messageTone();
    if (tone === "ok") return "bg-[#E6F4EA] dark:bg-[#143523] border-[#86EFAC]/40";
    if (tone === "error") return "bg-[#FDE8E8] dark:bg-[#3F1919] border-[#FCA5A5]/40";
    return "bg-[#EBF3FC] dark:bg-[#1E3A5F] border-[#93C5FD]/40";
  };
  const messageTextClass = () => {
    const tone = messageTone();
    if (tone === "ok") return "text-[#15803D] dark:text-[#86EFAC]";
    if (tone === "error") return "text-[#B91C1C] dark:text-[#FCA5A5]";
    return "text-[#005A9E] dark:text-[#93C5FD]";
  };

  return (
    <View
      testID="formation-page"
      class="flex-1 h-full bg-transparent flex-col overflow-hidden"
    >
      <View style={contentMotion.style} class="flex-1 flex-col min-h-0">
      {/* 顶部蓝色标题栏 + 1..10 圆形编队页签 */}
      <View class="px-4 pt-3 pb-2.5 bg-[#0B4C8C] dark:bg-[#123A63] gap-2">
        <View class="flex-row items-center justify-between gap-2 flex-wrap">
          <View class="flex-row items-center gap-2 min-w-0">
            <Text class="text-[17px] font-medium text-white">编队</Text>
            <Text
              testID="formation-current-name"
              class="text-[12.5px] font-medium text-[#FFE08A]"
              style={{ numberOfLines: 1 }}
            >
              {selectedFormationTitle()}
            </Text>
            <If when={selectedSlot() === SMART_SLOT}>
              <View
                testID="formation-smart-readonly-badge"
                class="px-1.5 py-0.5 rounded-full bg-white/15"
              >
                <Text class="text-[10px] font-normal text-white">只读</Text>
              </View>
            </If>
          </View>
          <View class="flex-row items-center gap-1.5">
            <If when={dirty()}>
              <StatusBadge text="有未保存修改" tone="warn" class="px-1.5" />
            </If>
            <If when={loading()}>
              <Text class="text-[10.5px] text-white/80">加载中…</Text>
            </If>
          </View>
        </View>
        <View
          testID="formation-tabs"
          class="flex-row flex-wrap items-center gap-1.5"
        >
          <Each of={FORMATION_TAB_NUMBERS} key={(n) => String(n)}>
            {(n) => {
              const active = () => selectedSlot() === n();
              const smart = () => n() === SMART_SLOT;
              return (
                <Button
                  testID={`formation-tab-${n()}`}
                  accessibilityLabel={
                    smart() ? "智能编队（保留）" : `编队 ${n()}`
                  }
                  selected={active()}
                  disabled={busy()}
                  onPress={() => selectedSlot.set(n())}
                  class={`w-[28px] h-[28px] rounded-full items-center justify-center border transition-all duration-150 ease-out active:scale-95 disabled:opacity-50 ${
                    active()
                      ? "bg-white border-white"
                      : smart()
                        ? "bg-transparent border-[#FFE08A]/70 hover:bg-white/15"
                        : "bg-white/10 border-white/30 hover:bg-white/20"
                  }`}
                >
                  <Text
                    class={`text-[11.5px] font-medium ${
                      active()
                        ? "text-[#0B4C8C]"
                        : smart()
                          ? "text-[#FFE08A]"
                          : "text-white"
                    }`}
                    style={{ fontVariant: ["tabular-nums"] }}
                  >
                    {n()}
                  </Text>
                </Button>
              );
            }}
          </Each>
        </View>
        <View class="flex-row items-center gap-1 flex-wrap">
          <Text class="text-[10.5px] font-normal text-white/70">1-9 用户编队可编辑</Text>
          <Text class="text-[10.5px] font-normal text-white/50">·</Text>
          <Text class="text-[10.5px] font-normal text-[#FFE08A]">10</Text>
          <Text class="text-[10.5px] font-normal text-[#FFE08A]">智能编队（保留）</Text>
          <Text class="text-[10.5px] font-normal text-white/70">只读</Text>
        </View>
      </View>

      <Scroll
        scrollbar={false}
        class="flex-1"
        contentClass="px-4 py-3 gap-2.5"
      >
        <If when={Boolean(loadError())}>
          <View class="px-3 py-2 rounded-[8px] bg-[#FDE8E8] dark:bg-[#3F1919] border border-[#FCA5A5]/40 flex-row items-center justify-between gap-2">
            <Text class="flex-1 text-[11.5px] text-[#B91C1C] dark:text-[#FCA5A5]">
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

        <If when={message().length > 0}>
          <View
            testID="formation-message"
            class={`px-3 py-2 rounded-[8px] border flex-row items-center justify-between gap-2 ${messageBoxClass()}`}
          >
            <Text class={`flex-1 text-[11.5px] ${messageTextClass()}`}>
              {message()}
            </Text>
            <If when={importing() && importStage().length > 0}>
              <Text class="text-[10.5px] text-muted-foreground">
                {importStage()}
              </Text>
            </If>
          </View>
        </If>

        <If when={selectedSlot() === SMART_SLOT}>
          <View
            testID="formation-smart-note"
            class="px-3 py-2 rounded-[8px] bg-[#FEF3C7] dark:bg-[#3A2B12] border border-[#E8B34B]/40 gap-0.5"
          >
            <View class="flex-row items-center gap-1.5">
              <Text class="text-[12px] font-medium text-[#7A4A0B] dark:text-[#FCD34D]">
                智能编队（保留）
              </Text>
              <StatusBadge text="只读" tone="warn" class="px-1 py-0" />
            </View>
            <Text class="text-[11px] font-normal text-[#9A5B13] dark:text-[#FDE68A]">
              由攻略 / 自动编队运行时写入
            </Text>
          </View>
        </If>

        <View class="p-2.5 rounded-[10px] bg-[#E9F1FA]/80 dark:bg-white/[0.03] border border-[#C9D7E8] dark:border-white/10 gap-2">
          <View class="flex-row items-center justify-between gap-2 flex-wrap">
            <View class="flex-row items-center gap-2 flex-wrap">
              <Text class="text-[11.5px] font-medium text-[#0B4C8C] dark:text-[#93C5FD]">
                编队 {selectedSlot()}
              </Text>
              <Text class="text-[11px] font-normal text-muted-foreground">先发成员</Text>
              <Text class="text-[10.5px] text-muted-foreground">第一 ~ 第三</Text>
              <Text class="text-[11px] font-normal text-muted-foreground">支援成员</Text>
              <Text class="text-[10.5px] text-muted-foreground">第四 ~ 第六</Text>
            </View>
            <Text class="text-[10.5px] text-muted-foreground">
              {selectedSlot() === SMART_SLOT
                ? "只读预览"
                : "点击卡位编辑从者 / 礼装 / 助战位（草稿，保存后生效）"}
            </Text>
          </View>

          <View class="flex-row flex-wrap items-stretch justify-between gap-2">
            <Each of={CARD_INDICES} key={(i) => String(i)}>
              {(i) => (
                <SlotCard
                  index={i()}
                  slot={() => currentFormation().slots[i()] ?? EMPTY_SLOT}
                  canEdit={() => selectedSlot() !== SMART_SLOT && !busy()}
                  onPress={() => openPicker(i())}
                  baseUrl={() => backendBaseUrl()}
                  servantOf={(id) => servantMap().get(id)}
                  equipOf={(id) => equipMap().get(id)}
                />
              )}
            </Each>
          </View>
        </View>

        <If when={Boolean(catalogError()) && !saving()}>
          <View class="px-3 py-2 rounded-[8px] bg-[#FEF3C7] dark:bg-[#3A2B12] border border-[#E8B34B]/40 flex-row items-center justify-between gap-2">
            <Text class="flex-1 text-[11px] text-[#9A5B13] dark:text-[#FCD34D]">
              图鉴目录未完全加载：{catalogError()}
            </Text>
            <ActionButton
              label="重载目录"
              size="xs"
              variant="secondary"
              disabled={catalogLoading()}
              onPress={() => void loadCatalogs()}
            />
          </View>
        </If>
      </Scroll>

      {/* 底部蓝色操作栏（游戏确认页按钮栏意象） */}
      <View class="px-4 py-2.5 bg-[#0B4C8C] dark:bg-[#123A63] border-t border-white/15 flex-row flex-wrap items-center justify-between gap-2">
        <View
          tooltip={inventoryTooltip()}
          class="flex-1 min-w-[190px] gap-0.5"
        >
          <Text
            testID="formation-inventory-status"
            class="text-[11px] font-medium text-white/95"
            style={{ fontVariant: ["tabular-nums"] }}
          >
            {inventorySummary()}
          </Text>
          <If when={!inventoryReady()}>
            <Text
              testID="formation-inventory-warning"
              class="text-[10.5px] font-normal text-[#FFE08A]"
            >
              库存未就绪，请先运行构建从者礼装库
            </Text>
          </If>
          <Text class="text-[10px] font-normal text-white/65">
            COST 以游戏为准
          </Text>
        </View>

        <View class="flex-row items-center gap-1.5 flex-wrap">
          <Button
            testID="formation-import-btn"
            accessibilityLabel="从游戏读取"
            disabled={busy() || loading()}
            onPress={() => void importFromGame()}
            class={`h-[30px] px-3 rounded-[6px] border border-white/30 bg-white/95 hover:bg-white active:scale-[0.97] flex-row items-center justify-center transition-all duration-150 ease-out disabled:opacity-45 ${
              importing() ? "bg-white/70" : ""
            }`}
          >
            <Text class="text-[12px] font-medium text-[#0B4C8C]">
              {importing() ? "读取中…" : "从游戏读取"}
            </Text>
          </Button>
          <Button
            testID="formation-save-btn"
            accessibilityLabel="保存编队"
            disabled={busy() || loading()}
            onPress={() => void handleSave()}
            class="h-[30px] px-4 rounded-[6px] bg-[#E8B34B] hover:bg-[#F0BF5C] active:scale-[0.97] flex-row items-center justify-center transition-all duration-150 ease-out disabled:opacity-45"
          >
            <Text class="text-[12px] font-medium text-[#332208]">
              {saving() ? "保存中…" : "保存编队"}
            </Text>
          </Button>
        </View>
      </View>

      </View>

      <FormationPicker
        index={() => pickerIndex()}
        formationTitle={() => selectedFormationTitle()}
        slot={() => {
          const idx = pickerIndex();
          return idx === null
            ? EMPTY_SLOT
            : currentFormation().slots[idx] ?? EMPTY_SLOT;
        }}
        slots={() => currentFormation().slots}
        canEdit={() => selectedSlot() !== SMART_SLOT && !busy()}
        baseUrl={() => backendBaseUrl()}
        servants={() => servantCatalog()}
        equips={() => equipCatalog()}
        catalogError={() => catalogError()}
        catalogLoading={() => catalogLoading()}
        onReloadCatalog={() => void loadCatalogs()}
        onPickServant={pickServant}
        onPickEquip={pickEquip}
        onClearEquip={clearEquip}
        onSetSupport={setSupportSlot}
        onClearSlot={clearSlot}
        onClose={() => pickerIndex.set(null)}
      />
    </View>
  );
}

