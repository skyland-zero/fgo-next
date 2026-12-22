// 卡面欣赏页：支持「从者」（servant_cards_extra.bin + catalog_images.bin）与
// 「礼装」（可选扩展包 equip_cards_{5,4,3}.bin，不含 1/2 星，缺包时提示按星级下载）。

import {
  computed,
  createMotion,
  effect,
  Image,
  List,
  Scroll,
  signal,
  Text,
  View,
  windowSize,
  type ListRef,
} from "nsh";
import { Button, Dialog, Input } from "nsh/base";
import {
  catalogImageUrl,
  fetchEquipCatalog,
  fetchEquipPacksStatus,
  fetchServantCatalog,
} from "../api";
import {
  backendBaseUrl,
  backendToken,
  homeFavoriteCard,
  servantCardStages,
  setHomeFavoriteCard,
  setServantCardStage,
  sidebarCollapsed,
  sidebarWidth,
} from "../store";
import { pushToast } from "../toast";
import type {
  EquipCatalogItem,
  EquipPacksStatus,
  ServantCatalogItem,
} from "../types";
import { EquipPackDialog } from "./EquipPackDialog";
import {
  SERVANT_CLASS_LABELS,
  SERVANT_CLASS_SHORT,
  resolveServantCardStage,
  servantCardOptions,
  servantCardStageLabel,
  starText,
} from "./formationShared";
import {
  ActionButton,
  SafeImage,
  SegmentedPills,
  SelectBox,
  StatusBadge,
} from "./ui";

const PAGE_SIZE = 48;

const OWNED_OPTIONS = [
  { value: "all", label: "全部" },
  { value: "owned", label: "已拥有" },
  { value: "not", label: "未拥有" },
] as const;

const GLOBAL_STAGE_OPTIONS = [
  { value: "saved", label: "按编队" },
  { value: "0", label: "1阶" },
  { value: "1", label: "2阶" },
  { value: "2", label: "3阶" },
  { value: "3", label: "满破" },
] as const;

const GALLERY_MODE_OPTIONS = [
  { value: "servant", label: "从者" },
  { value: "equip", label: "礼装" },
] as const;

const EQUIP_RARITY_ITEMS = [
  { value: "all", title: "全部星级" },
  { value: "5", title: "5 星" },
  { value: "4", title: "4 星" },
  { value: "3", title: "3 星" },
];

const RARITY_ITEMS = [
  { value: "all", title: "全部星级" },
  { value: "5", title: "5 星" },
  { value: "4", title: "4 星" },
  { value: "3", title: "3 星" },
  { value: "2", title: "2 星" },
  { value: "1", title: "1 星" },
  { value: "0", title: "0 星" },
];

function classLabel(cls: string): string {
  return SERVANT_CLASS_LABELS[cls] ?? cls;
}

function classShort(cls: string): string {
  return SERVANT_CLASS_SHORT[cls] ?? cls;
}

function chunkRows<T>(items: T[], cols: number): T[][] {
  if (cols <= 0) return [items];
  const rows: T[][] = [];
  for (let i = 0; i < items.length; i += cols) {
    rows.push(items.slice(i, i + cols));
  }
  return rows;
}

function cardDisplayStem(
  s: ServantCatalogItem,
  globalMode: string,
  savedMap: Record<string, string>,
): string {
  const list = servantCardOptions(s, s.id);
  const defaultStem = `f_${s.id}0`;
  if (globalMode === "saved") {
    return resolveServantCardStage(s.id, list, savedMap[s.id]);
  }
  const wanted = `f_${s.id}${globalMode}`;
  if (wanted === defaultStem) return "";
  return list.includes(wanted) ? wanted : "";
}

/** 双缓冲大图预览：按 URL keyed 挂载，新图在透明层 onLoad 完成后才无缝接替并卸载旧图，避免闪烁与竞态。 */
function ViewerCardImage(props: {
  src: () => string;
  fallbackSrc: () => string;
  label?: () => string;
  objectFit?: "cover" | "contain";
  blurRadius?: number;
  transparentBg?: boolean;
}) {
  const shownUrl = signal("");
  const pendingUrl = signal("");
  const fbTried = signal(false);
  let lastTarget = "";

  effect(() => {
    const target = props.src();
    if (target === lastTarget) return;
    lastTarget = target;
    fbTried.set(false);
    if (!target) {
      shownUrl.set("");
      pendingUrl.set("");
      return;
    }
    if (!shownUrl() || target === shownUrl()) {
      shownUrl.set(target);
      pendingUrl.set("");
    } else {
      pendingUrl.set(target);
    }
  });

  const layers = computed(() => {
    const s = shownUrl();
    const p = pendingUrl();
    if (!s && !p) return [];
    if (s && p && s !== p) return [s, p];
    return [s || p];
  });

  return (
    <View
      class={`relative w-full h-full items-center justify-center overflow-hidden ${
        props.transparentBg ? "bg-transparent" : "bg-[#1C1F26]/[0.06] dark:bg-black/30"
      }`}
    >
      <If when={!props.transparentBg && layers().length === 0}>
        <Text class="text-[14px] leading-[20px] font-semibold text-muted-foreground">
          {(props.label?.() ?? "").slice(0, 2) || "?"}
        </Text>
      </If>
      <Each of={layers()} key={(u) => u}>
        {(u) => {
          const isVisible = () => u() === shownUrl();
          return (
            <View class={`absolute inset-0 ${isVisible() ? "opacity-100" : "opacity-0"}`}>
              <Image
                src={u()}
                class="w-full h-full"
                style={{ objectFit: props.objectFit ?? "contain" }}
                blurRadius={props.blurRadius}
                fadeDuration={0}
                onLoad={() => {
                  const url = u();
                  if (url === pendingUrl()) {
                    shownUrl.set(url);
                    pendingUrl.set("");
                  }
                }}
                onError={() => {
                  const url = u();
                  const fb = props.fallbackSrc();
                  if (!fbTried() && fb && url !== fb) {
                    fbTried.set(true);
                    if (url === pendingUrl()) {
                      if (fb === shownUrl()) pendingUrl.set("");
                      else pendingUrl.set(fb);
                    } else if (url === shownUrl()) {
                      shownUrl.set(fb);
                    }
                    return;
                  }
                  if (url === pendingUrl()) pendingUrl.set("");
                  else if (url === shownUrl()) shownUrl.set("");
                }}
              />
            </View>
          );
        }}
      </Each>
    </View>
  );
}

export function ServantGalleryPage() {
  const mode = signal<"servant" | "equip">("servant");
  const catalog = signal<ServantCatalogItem[]>([]);
  const loading = signal(true);
  const loadError = signal("");
  const query = signal("");
  const ownedFilter = signal("all");
  const classFilter = signal("all");
  const rarityFilter = signal("all");
  const globalStage = signal("saved");
  const pageIndex = signal(0);
  const viewerState = signal<{ id: string; stage: string } | null>(null);
  let servantListRef: ListRef | undefined;

  const equipCatalog = signal<EquipCatalogItem[]>([]);
  const equipLoading = signal(false);
  const equipLoadError = signal("");
  const equipLoaded = signal(false);
  const equipPacksStatus = signal<EquipPacksStatus | null>(null);
  const equipPackDialogOpen = signal(false);
  const equipQuery = signal("");
  const equipOwnedFilter = signal("all");
  const equipRarityFilter = signal("all");
  const equipTagFilter = signal("all");
  const equipPageIndex = signal(0);
  const equipViewerId = signal<string | null>(null);
  let equipListRef: ListRef | undefined;

  const contentMotion = createMotion({ enter: "fadeIn", duration: 180 });

  function compareCatalogNewestFirst(
    a: { rarity: number; collection_no: number; id: string },
    b: { rarity: number; collection_no: number; id: string },
  ): number {
    if (b.rarity !== a.rarity) return b.rarity - a.rarity;
    if (b.collection_no !== a.collection_no) return b.collection_no - a.collection_no;
    return b.id.localeCompare(a.id);
  }

  async function loadEquipsAndPacks(): Promise<void> {
    equipLoading.set(true);
    equipLoadError.set("");
    try {
      const [list, packs] = await Promise.all([
        fetchEquipCatalog(backendBaseUrl(), backendToken() || undefined, true),
        fetchEquipPacksStatus(backendBaseUrl(), backendToken() || undefined),
      ]);
      equipCatalog.set([...list].sort(compareCatalogNewestFirst));
      equipPacksStatus.set(packs);
      equipLoaded.set(true);
    } catch (e) {
      equipLoadError.set(e instanceof Error ? e.message : String(e));
    } finally {
      equipLoading.set(false);
    }
  }

  effect(() => {
    if (mode() === "equip" && !equipLoaded() && !equipLoading()) {
      void loadEquipsAndPacks();
    }
  });

  const installedEquipRarities = computed(() => {
    const set = new Set<number>();
    for (const p of equipPacksStatus()?.packs ?? []) {
      if (p.installed) set.add(p.rarity);
    }
    return set;
  });
  const equipPackVersion = (rarity: number): number => {
    const p = equipPacksStatus()?.packs?.find((x) => x.rarity === rarity);
    return p?.local_size ?? 0;
  };
  const installedEquipPackCount = () => installedEquipRarities().size;

  const equipTagItems = computed(() => {
    const seen = new Set<string>();
    for (const e of equipCatalog()) {
      if (e.rarity < 3) continue;
      if (e.filter_tag && e.filter_tag !== "-") seen.add(e.filter_tag);
    }
    const ordered = [
      "通常",
      "活动",
      "活动召唤",
      "活动报酬",
      "羁绊礼装",
      "情人节",
      "纪念配布",
      "达芬奇工坊",
      "礼装强化",
    ].filter((k) => seen.has(k));
    const extras = [...seen].filter((k) => !ordered.includes(k)).sort();
    return [
      { value: "all", title: "全部分类" },
      ...[...ordered, ...extras].map((t) => ({ value: t, title: t })),
    ];
  });

  const equipFiltered = computed(() => {
    const q = equipQuery().trim().toLowerCase();
    const owned = equipOwnedFilter();
    const rar = equipRarityFilter();
    const tag = equipTagFilter();
    const installed = installedEquipRarities();
    return equipCatalog().filter((e) => {
      if (e.rarity < 3) return false;
      if (rar !== "all" && String(e.rarity) !== rar) return false;
      if (rar === "all" && installed.size > 0 && !e.has_card) return false;
      if (owned === "owned" && !e.owned) return false;
      if (owned === "not" && e.owned) return false;
      if (tag !== "all" && e.filter_tag !== tag) return false;
      if (!q) return true;
      return (
        e.name.toLowerCase().includes(q) ||
        e.id.toLowerCase().includes(q) ||
        e.filter_tag.toLowerCase().includes(q) ||
        String(e.collection_no).includes(q)
      );
    });
  });

  effect(() => {
    void equipQuery();
    void equipOwnedFilter();
    void equipRarityFilter();
    void equipTagFilter();
    equipPageIndex.set(0);
    equipListRef?.scrollToOffset({ offset: 0, animated: false });
  });

  const equipPageCount = () => Math.max(1, Math.ceil(equipFiltered().length / PAGE_SIZE));
  const equipClampedPage = () => Math.min(equipPageIndex(), equipPageCount() - 1);
  const equipPageItems = computed(() => {
    const start = equipClampedPage() * PAGE_SIZE;
    return equipFiltered().slice(start, start + PAGE_SIZE);
  });

  const equipViewerOpen = computed(() => equipViewerId() !== null);
  const equipViewerIndex = computed(() => {
    const id = equipViewerId();
    if (!id) return -1;
    return equipFiltered().findIndex((e) => e.id === id);
  });
  const equipViewerItem = computed<EquipCatalogItem | null>(() => {
    const id = equipViewerId();
    if (!id) return null;
    return equipCatalog().find((e) => e.id === id) ?? null;
  });

  function stepEquipViewer(delta: number): void {
    const list = equipFiltered();
    if (list.length === 0) return;
    const cur = equipViewerIndex();
    const base = cur >= 0 ? cur : 0;
    const nextIdx = (base + delta + list.length) % list.length;
    equipViewerId.set(list[nextIdx].id);
  }

  const missingFilteredEquipRarity = () => {
    const r = equipRarityFilter();
    if (r === "5" || r === "4" || r === "3") {
      const rn = Number(r);
      return installedEquipRarities().has(rn) ? 0 : rn;
    }
    return 0;
  };

  async function loadCatalog(): Promise<void> {
    loading.set(true);
    loadError.set("");
    try {
      const list = await fetchServantCatalog(
        backendBaseUrl(),
        backendToken() || undefined,
      );
      const sorted = [...list].sort(compareCatalogNewestFirst);
      catalog.set(sorted);
    } catch (e) {
      loadError.set(e instanceof Error ? e.message : String(e));
    } finally {
      loading.set(false);
    }
  }

  void loadCatalog();

  const classItems = computed(() => {
    const seen = new Set<string>();
    for (const s of catalog()) {
      if (s.class) seen.add(s.class);
    }
    const ordered = Object.keys(SERVANT_CLASS_LABELS).filter((k) => seen.has(k));
    const extras = [...seen].filter((k) => !SERVANT_CLASS_LABELS[k]).sort();
    return [
      { value: "all", title: "全部职阶" },
      ...[...ordered, ...extras].map((c) => ({
        value: c,
        title: classLabel(c),
      })),
    ];
  });

  const filtered = computed(() => {
    const q = query().trim().toLowerCase();
    const owned = ownedFilter();
    const cls = classFilter();
    const rar = rarityFilter();
    return catalog().filter((s) => {
      if (owned === "owned" && !s.owned) return false;
      if (owned === "not" && s.owned) return false;
      if (cls !== "all" && s.class !== cls) return false;
      if (rar !== "all" && String(s.rarity) !== rar) return false;
      if (!q) return true;
      return (
        s.name.toLowerCase().includes(q) ||
        s.id.toLowerCase().includes(q) ||
        s.class.toLowerCase().includes(q) ||
        classShort(s.class).toLowerCase().includes(q) ||
        String(s.collection_no).includes(q)
      );
    });
  });

  // 筛选条件变化时回到第一页顶部
  effect(() => {
    void query();
    void ownedFilter();
    void classFilter();
    void rarityFilter();
    pageIndex.set(0);
    servantListRef?.scrollToOffset({ offset: 0, animated: false });
  });

  const pageCount = () => Math.max(1, Math.ceil(filtered().length / PAGE_SIZE));
  const clampedPage = () => Math.min(pageIndex(), pageCount() - 1);
  const pageItems = computed(() => {
    const start = clampedPage() * PAGE_SIZE;
    return filtered().slice(start, start + PAGE_SIZE);
  });

  const contentWidth = () => {
    const w = windowSize().width || 800;
    const compact = w < 660;
    const sb = !compact && !sidebarCollapsed() ? sidebarWidth() + 6 : 0;
    return Math.max(320, w - sb);
  };
  const cols = () => {
    const cw = contentWidth();
    if (cw >= 1120) return 6;
    if (cw >= 900) return 5;
    if (cw >= 680) return 4;
    if (cw >= 460) return 3;
    return 2;
  };
  const cardWidthEstimate = () => {
    const c = cols();
    return Math.max(100, (contentWidth() - 32 - (c - 1) * 10) / c);
  };
  const servantRowEstimate = () => Math.round(cardWidthEstimate() * (509 / 360) + 46);
  const equipRowEstimate = () => Math.round(cardWidthEstimate() * (875 / 512) + 46);
  const equipRows = computed(() => chunkRows(equipPageItems(), cols()));
  const rows = computed(() => chunkRows(pageItems(), cols()));

  const viewerOpen = computed(() => viewerState() !== null);
  const viewerIndex = computed(() => {
    const st = viewerState();
    if (!st) return -1;
    return filtered().findIndex((s) => s.id === st.id);
  });
  const viewerServant = computed<ServantCatalogItem | null>(() => {
    const st = viewerState();
    if (!st) return null;
    return catalog().find((s) => s.id === st.id) ?? null;
  });

  function openViewer(s: ServantCatalogItem): void {
    const initial = cardDisplayStem(s, globalStage(), servantCardStages());
    viewerState.set({ id: s.id, stage: initial || `f_${s.id}0` });
  }

  function stepViewer(delta: number): void {
    const list = filtered();
    if (list.length === 0) return;
    const cur = viewerIndex();
    const base = cur >= 0 ? cur : 0;
    const nextIdx = (base + delta + list.length) % list.length;
    const next = list[nextIdx];
    const initial = cardDisplayStem(next, globalStage(), servantCardStages());
    // 原子更新 id 与 stage，避免旧从者先套用新 stage 触发一次错误闪图。
    viewerState.set({ id: next.id, stage: initial || `f_${next.id}0` });
  }

  const viewerHeight = () => {
    const h = windowSize().height || 720;
    return Math.max(250, Math.min(540, h - 180));
  };
  const viewerWidth = () => Math.round((viewerHeight() * 360) / 509);
  const equipViewerHeight = () => {
    const h = windowSize().height || 720;
    return Math.max(280, Math.min(580, h - 160));
  };
  const equipViewerWidth = () => Math.round((equipViewerHeight() * 512) / 875);
  const viewerWide = () => (windowSize().width || 800) >= 680;

  return (
    <View
      testID="gallery-page"
      class="flex-1 h-full bg-transparent flex-col overflow-hidden"
    >
      <View style={contentMotion.style} class="flex-1 flex-col min-h-0">
        {/* 顶部标题 + 从者/礼装切换 + 快捷操作 */}
        <View class="px-4 pt-3.5 pb-2.5 border-b border-black/[0.06] dark:border-white/[0.08] gap-2 shrink-0">
          <View class="flex-row items-center justify-between gap-2 flex-wrap">
            <View class="flex-row items-center gap-2 min-w-0">
              <Text class="text-[16px] leading-[22px] font-semibold text-foreground">
                图鉴
              </Text>
              <SegmentedPills
                testID="gallery-mode-switch"
                items={GALLERY_MODE_OPTIONS}
                value={mode()}
                onChange={(v) => mode.set(v === "equip" ? "equip" : "servant")}
              />
              <If when={mode() === "servant"}>
                <StatusBadge
                  text={loading() ? "加载中…" : `${filtered().length} / ${catalog().length}`}
                  tone="neutral"
                  class="px-2"
                />
              </If>
              <If when={mode() === "equip"}>
                <StatusBadge
                  text={
                    equipLoading()
                      ? "加载中…"
                      : `${equipFiltered().length} 张 · 已装 ${installedEquipPackCount()}/3 包`
                  }
                  tone={installedEquipPackCount() > 0 ? "neutral" : "warn"}
                  class="px-2"
                />
              </If>
            </View>

            <If when={mode() === "servant"}>
              <View class="flex-row items-center gap-2 flex-wrap">
                <SegmentedPills
                  testID="gallery-global-stage"
                  items={GLOBAL_STAGE_OPTIONS}
                  value={globalStage()}
                  onChange={(v) => globalStage.set(v)}
                />
                <ActionButton
                  testID="gallery-refresh-btn"
                  label="刷新"
                  size="xs"
                  variant="secondary"
                  disabled={loading()}
                  onPress={() => void loadCatalog()}
                />
              </View>
            </If>
            <If when={mode() === "equip"}>
              <View class="flex-row items-center gap-2 flex-wrap">
                <ActionButton
                  testID="gallery-equip-packs-btn"
                  label={installedEquipPackCount() < 3 ? "下载扩展包…" : "扩展包管理"}
                  size="xs"
                  variant="secondary"
                  onPress={() => equipPackDialogOpen.set(true)}
                />
                <ActionButton
                  testID="gallery-equip-refresh-btn"
                  label="刷新"
                  size="xs"
                  variant="secondary"
                  disabled={equipLoading()}
                  onPress={() => void loadEquipsAndPacks()}
                />
              </View>
            </If>
          </View>

          {/* 筛选栏：从者 */}
          <If when={mode() === "servant"}>
            <View class="flex-row items-center gap-2 flex-wrap">
              <Input
                testID="gallery-search-input"
                accessibilityLabel="搜索从者"
                value={query()}
                placeholder="搜索从者名 / ID / 图鉴号…"
                onChange={(e) => query.set(e.value)}
                class="flex-1 min-w-[160px] max-w-[260px] h-[30px] px-2.5 rounded-[6px] border border-black/[0.08] dark:border-white/[0.1] bg-white/75 dark:bg-white/[0.06] text-[13px] leading-[18px] text-foreground placeholder:text-muted-foreground"
              />
              <SegmentedPills
                testID="gallery-owned-filter"
                items={OWNED_OPTIONS}
                value={ownedFilter()}
                onChange={(v) => ownedFilter.set(v)}
              />
              <View class="w-[126px]">
                <SelectBox
                  testID="gallery-class-filter"
                  accessibilityLabel="按职阶筛选"
                  items={classItems()}
                  value={classFilter()}
                  onChange={(v) => classFilter.set(v)}
                />
              </View>
              <View class="w-[104px]">
                <SelectBox
                  testID="gallery-rarity-filter"
                  accessibilityLabel="按星级筛选"
                  items={RARITY_ITEMS}
                  value={rarityFilter()}
                  onChange={(v) => rarityFilter.set(v)}
                />
              </View>
            </View>
          </If>

          {/* 筛选栏：礼装 */}
          <If when={mode() === "equip"}>
            <View class="flex-row items-center gap-2 flex-wrap">
              <Input
                testID="gallery-equip-search-input"
                accessibilityLabel="搜索礼装"
                value={equipQuery()}
                placeholder="搜索礼装名 / ID / 图鉴号…"
                onChange={(e) => equipQuery.set(e.value)}
                class="flex-1 min-w-[160px] max-w-[260px] h-[30px] px-2.5 rounded-[6px] border border-black/[0.08] dark:border-white/[0.1] bg-white/75 dark:bg-white/[0.06] text-[13px] leading-[18px] text-foreground placeholder:text-muted-foreground"
              />
              <SegmentedPills
                testID="gallery-equip-owned-filter"
                items={OWNED_OPTIONS}
                value={equipOwnedFilter()}
                onChange={(v) => equipOwnedFilter.set(v)}
              />
              <View class="w-[126px]">
                <SelectBox
                  testID="gallery-equip-tag-filter"
                  accessibilityLabel="按礼装分类筛选"
                  items={equipTagItems()}
                  value={equipTagFilter()}
                  onChange={(v) => equipTagFilter.set(v)}
                />
              </View>
              <View class="w-[104px]">
                <SelectBox
                  testID="gallery-equip-rarity-filter"
                  accessibilityLabel="按礼装星级筛选"
                  items={EQUIP_RARITY_ITEMS}
                  value={equipRarityFilter()}
                  onChange={(v) => equipRarityFilter.set(v)}
                />
              </View>
            </View>
          </If>
        </View>

        {/* 主内容网格：从者（原生虚拟化 List，只渲染视口附近行） */}
        <If when={mode() === "servant"}>
          <List
            ref={(node) => {
              servantListRef = node;
            }}
            testID="gallery-servant-list"
            scrollbar
            class="flex-1 min-h-0"
            contentClass="px-4 py-3 gap-2.5"
            each={rows()}
            estimatedItemSize={servantRowEstimate()}
            keyExtractor={(row, idx) => `${clampedPage()}-${cols()}-${row[0]?.id ?? idx}`}
            header={
              <If when={Boolean(loadError())}>
                <View class="px-3 py-2.5 rounded-[8px] border border-[#DC2626]/30 bg-[#FEF2F2] dark:bg-[#3F1919] flex-row items-center justify-between gap-2">
                  <Text class="text-[13px] leading-[18px] text-[#B91C1C] dark:text-[#FCA5A5] flex-1">
                    {`加载从者目录失败：${loadError()}`}
                  </Text>
                  <ActionButton
                    label="重试"
                    size="xs"
                    variant="secondary"
                    onPress={() => void loadCatalog()}
                  />
                </View>
              </If>
            }
            empty={
              <If when={!loading() && !loadError()}>
                <View class="py-16 items-center justify-center gap-1.5">
                  <Text class="text-[14px] leading-[20px] font-medium text-foreground">
                    未找到匹配的从者
                  </Text>
                  <Text class="text-[12px] leading-[16px] text-muted-foreground">
                    试试调整搜索关键字或筛选条件
                  </Text>
                </View>
              </If>
            }
          >
            {(row) => {
              const blanks = () => Math.max(0, cols() - row().length);
              return (
                <View class="flex-row items-stretch gap-2.5">
                  <Each of={row()} key={(s) => s.id}>
                    {(s) => {
                      const stems = () => servantCardOptions(s(), s().id);
                      const stage = () =>
                        cardDisplayStem(s(), globalStage(), servantCardStages());
                      const hasCustom = () =>
                        Boolean(
                          resolveServantCardStage(
                            s().id,
                            stems(),
                            servantCardStages()[s().id],
                          ),
                        );
                      const hasCostume = () =>
                        stems().some(
                          (st) => servantCardStageLabel(s().id, st, stems()).isCostume,
                        );
                      return (
                        <Button
                          testID={`gallery-card-${s().id}`}
                          accessibilityLabel={`欣赏 ${s().name} 卡面`}
                          onPress={() => openViewer(s())}
                          class="flex-1 min-w-0 flex-col rounded-[8px] border border-black/[0.08] dark:border-white/[0.1] bg-white/80 hover:bg-white dark:bg-white/[0.05] dark:hover:bg-white/[0.09] overflow-hidden transition-all duration-150 ease-out active:scale-[0.985]"
                        >
                          <View
                            class="relative w-full overflow-hidden"
                            style={{ aspectRatio: 360 / 509 }}
                          >
                            <View class="absolute inset-0">
                              <SafeImage
                                src={catalogImageUrl(
                                  backendBaseUrl(),
                                  "servant_card",
                                  s().id,
                                  stage(),
                                )}
                                fallbackSrc={
                                  s().image
                                    ? catalogImageUrl(
                                        backendBaseUrl(),
                                        "servant",
                                        s().id,
                                      )
                                    : ""
                                }
                                label={s().name}
                                objectFit="cover"
                                objectPosition="50% 50%"
                                class="w-full h-full"
                              />
                            </View>
                            <If when={hasCustom()}>
                              <View class="absolute left-1.5 top-1.5 px-1.5 py-0.5 rounded-[4px] bg-[#0067C0]/85">
                                <Text class="text-[10px] leading-[12px] font-medium text-white">
                                  编队
                                </Text>
                              </View>
                            </If>
                            <If when={stems().length > 1}>
                              <View class="absolute right-1.5 top-1.5 px-1.5 py-0.5 rounded-[4px] bg-black/55">
                                <Text class="text-[10px] leading-[12px] font-medium text-white">
                                  {hasCostume()
                                    ? `${stems().length}张·衣`
                                    : `${stems().length}张`}
                                </Text>
                              </View>
                            </If>
                          </View>

                          <View class="px-2 py-1.5 w-full border-t border-black/[0.05] dark:border-white/[0.07] gap-0.5">
                            <Text
                              class="text-[12px] leading-[16px] font-semibold text-foreground text-left"
                              style={{ numberOfLines: 1 }}
                            >
                              {s().name}
                            </Text>
                            <View class="flex-row items-center justify-between gap-1">
                              <Text
                                class="text-[10px] leading-[14px] text-[#B45309] dark:text-[#FCD34D] shrink-0"
                                style={{ numberOfLines: 1 }}
                              >
                                {s().rarity > 0 ? starText(s().rarity) : "—"}
                              </Text>
                              <Text
                                class="text-[10px] leading-[14px] text-muted-foreground shrink-0"
                                style={{ numberOfLines: 1 }}
                              >
                                {classShort(s().class)}
                              </Text>
                            </View>
                          </View>
                        </Button>
                      );
                    }}
                  </Each>
                  <Each of={Array.from({ length: blanks() }, (_, i) => i)} key={(i) => String(i)}>
                    {() => <View class="flex-1 min-w-0" />}
                  </Each>
                </View>
              );
            }}
          </List>

          {/* 底部分页条：从者 */}
          <If when={filtered().length > PAGE_SIZE}>
            <View class="px-4 py-2 border-t border-black/[0.06] dark:border-white/[0.08] flex-row items-center justify-between gap-2 shrink-0 bg-white/40 dark:bg-white/[0.02]">
              <Text
                class="text-[12px] leading-[16px] text-muted-foreground"
                style={{ fontVariant: ["tabular-nums"] }}
              >
                {`第 ${clampedPage() + 1} / ${pageCount()} 页 · 共 ${filtered().length} 名`}
              </Text>
              <View class="flex-row items-center gap-1.5">
                <ActionButton
                  testID="gallery-prev-page-btn"
                  label="上一页"
                  size="xs"
                  variant="outline"
                  disabled={clampedPage() <= 0}
                  onPress={() => {
                    pageIndex.set(Math.max(0, clampedPage() - 1));
                    servantListRef?.scrollToOffset({ offset: 0, animated: false });
                  }}
                />
                <ActionButton
                  testID="gallery-next-page-btn"
                  label="下一页"
                  size="xs"
                  variant="outline"
                  disabled={clampedPage() >= pageCount() - 1}
                  onPress={() => {
                    pageIndex.set(Math.min(pageCount() - 1, clampedPage() + 1));
                    servantListRef?.scrollToOffset({ offset: 0, animated: false });
                  }}
                />
              </View>
            </View>
          </If>
        </If>

        {/* 主内容网格：礼装（原生虚拟化 List，只渲染视口附近行） */}
        <If when={mode() === "equip"}>
          <List
            ref={(node) => {
              equipListRef = node;
            }}
            testID="gallery-equip-list"
            scrollbar
            class="flex-1 min-h-0"
            contentClass="px-4 py-3 gap-2.5"
            each={installedEquipPackCount() > 0 ? equipRows() : []}
            estimatedItemSize={equipRowEstimate()}
            keyExtractor={(row, idx) => `eq-${equipClampedPage()}-${cols()}-${row[0]?.id ?? idx}`}
            header={
              <If
                when={
                  Boolean(equipLoadError()) ||
                  (!equipLoading() && installedEquipPackCount() === 0) ||
                  (installedEquipPackCount() > 0 && missingFilteredEquipRarity() > 0)
                }
              >
                <View class="gap-2.5">
                  <If when={Boolean(equipLoadError())}>
                    <View class="px-3 py-2.5 rounded-[8px] border border-[#DC2626]/30 bg-[#FEF2F2] dark:bg-[#3F1919] flex-row items-center justify-between gap-2">
                      <Text class="text-[13px] leading-[18px] text-[#B91C1C] dark:text-[#FCA5A5] flex-1">
                        {`加载礼装目录失败：${equipLoadError()}`}
                      </Text>
                      <ActionButton
                        label="重试"
                        size="xs"
                        variant="secondary"
                        onPress={() => void loadEquipsAndPacks()}
                      />
                    </View>
                  </If>

                  {/* 未安装任何礼装卡面扩展包时的引导提示 */}
                  <If when={!equipLoading() && installedEquipPackCount() === 0}>
                    <View class="px-4 py-4 rounded-[10px] border border-[#0067C0]/25 bg-[#EBF3FC]/70 dark:bg-[#1E3A5F]/35 dark:border-[#60A5FA]/30 flex-row items-center justify-between gap-4 flex-wrap">
                      <View class="gap-1 flex-1 min-w-[220px]">
                        <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
                          礼装完整卡面为可选扩展资源包
                        </Text>
                        <Text class="text-[12px] leading-[18px] text-muted-foreground">
                          可按 5 星 / 4 星 / 3 星分开选择下载（默认勾选 5 星和 4 星，不含 1/2 星）。下载后立即生效，后续更新会保留。
                        </Text>
                      </View>
                      <ActionButton
                        testID="gallery-equip-empty-download-btn"
                        label="选择并下载"
                        size="sm"
                        variant="primary"
                        onPress={() => equipPackDialogOpen.set(true)}
                      />
                    </View>
                  </If>

                  {/* 已装部分星级时，筛选到未装星级给出补下载条 */}
                  <If when={installedEquipPackCount() > 0 && missingFilteredEquipRarity() > 0}>
                    <View class="px-3.5 py-2.5 rounded-[8px] border border-[#F59E0B]/30 bg-[#FEF3C7]/75 dark:bg-[#3A2B12]/60 flex-row items-center justify-between gap-3 flex-wrap">
                      <Text class="text-[12px] leading-[16px] text-[#9A5B13] dark:text-[#FCD34D] flex-1">
                        {`尚未安装 ${missingFilteredEquipRarity()} 星礼装卡面扩展包（当前仅显示已收录缩略图）。`}
                      </Text>
                      <ActionButton
                        testID="gallery-equip-missing-rarity-btn"
                        label={`下载 ${missingFilteredEquipRarity()} 星包`}
                        size="xs"
                        variant="secondary"
                        onPress={() => equipPackDialogOpen.set(true)}
                      />
                    </View>
                  </If>
                </View>
              </If>
            }
            empty={
              <If when={!equipLoading() && !equipLoadError() && installedEquipPackCount() > 0}>
                <View class="py-16 items-center justify-center gap-1.5">
                  <Text class="text-[14px] leading-[20px] font-medium text-foreground">
                    未找到匹配的礼装
                  </Text>
                  <Text class="text-[12px] leading-[16px] text-muted-foreground">
                    试试调整搜索关键字或筛选条件
                  </Text>
                </View>
              </If>
            }
          >
            {(row) => {
              const blanks = () => Math.max(0, cols() - row().length);
              return (
                <View class="flex-row items-stretch gap-2.5">
                  <Each of={row()} key={(e) => e.id}>
                    {(e) => {
                      const primarySrc = () =>
                        e().has_card
                          ? catalogImageUrl(
                              backendBaseUrl(),
                              "equip_card",
                              e().id,
                              undefined,
                              e().rarity,
                              equipPackVersion(e().rarity),
                            )
                          : e().image
                            ? catalogImageUrl(backendBaseUrl(), "equip", e().id)
                            : "";
                      const fallbackSrc = () =>
                        e().image
                          ? catalogImageUrl(backendBaseUrl(), "equip", e().id)
                          : "";
                      return (
                        <Button
                          testID={`gallery-equip-card-${e().id}`}
                          accessibilityLabel={`欣赏 ${e().name} 礼装卡面`}
                          onPress={() => equipViewerId.set(e().id)}
                          class="flex-1 min-w-0 flex-col rounded-[8px] border border-black/[0.08] dark:border-white/[0.1] bg-white/80 hover:bg-white dark:bg-white/[0.05] dark:hover:bg-white/[0.09] overflow-hidden transition-all duration-150 ease-out active:scale-[0.985]"
                        >
                          <View
                            class="relative w-full overflow-hidden bg-black/[0.04]"
                            style={{ aspectRatio: 512 / 875 }}
                          >
                            <View class="absolute inset-0">
                              <SafeImage
                                src={primarySrc()}
                                fallbackSrc={fallbackSrc()}
                                label={e().name}
                                objectFit={e().has_card ? "cover" : "contain"}
                                objectPosition="50% 50%"
                                class="w-full h-full"
                              />
                            </View>
                          </View>
                          <View class="px-2 py-1.5 w-full border-t border-black/[0.05] dark:border-white/[0.07] gap-0.5">
                            <Text
                              class="text-[12px] leading-[16px] font-semibold text-foreground text-left"
                              style={{ numberOfLines: 1 }}
                            >
                              {e().name}
                            </Text>
                            <View class="flex-row items-center justify-between gap-1">
                              <Text
                                class="text-[10px] leading-[14px] text-[#B45309] dark:text-[#FCD34D] shrink-0"
                                style={{ numberOfLines: 1 }}
                              >
                                {starText(e().rarity)}
                              </Text>
                              <Text
                                class="text-[10px] leading-[14px] text-muted-foreground shrink-0"
                                style={{ numberOfLines: 1 }}
                              >
                                {e().filter_tag && e().filter_tag !== "-" ? e().filter_tag : ""}
                              </Text>
                            </View>
                          </View>
                        </Button>
                      );
                    }}
                  </Each>
                  <Each of={Array.from({ length: blanks() }, (_, i) => i)} key={(i) => String(i)}>
                    {() => <View class="flex-1 min-w-0" />}
                  </Each>
                </View>
              );
            }}
          </List>

          {/* 底部分页条：礼装 */}
          <If when={installedEquipPackCount() > 0 && equipFiltered().length > PAGE_SIZE}>
            <View class="px-4 py-2 border-t border-black/[0.06] dark:border-white/[0.08] flex-row items-center justify-between gap-2 shrink-0 bg-white/40 dark:bg-white/[0.02]">
              <Text
                class="text-[12px] leading-[16px] text-muted-foreground"
                style={{ fontVariant: ["tabular-nums"] }}
              >
                {`第 ${equipClampedPage() + 1} / ${equipPageCount()} 页 · 共 ${equipFiltered().length} 张`}
              </Text>
              <View class="flex-row items-center gap-1.5">
                <ActionButton
                  testID="gallery-equip-prev-page-btn"
                  label="上一页"
                  size="xs"
                  variant="outline"
                  disabled={equipClampedPage() <= 0}
                  onPress={() => {
                    equipPageIndex.set(Math.max(0, equipClampedPage() - 1));
                    equipListRef?.scrollToOffset({ offset: 0, animated: false });
                  }}
                />
                <ActionButton
                  testID="gallery-equip-next-page-btn"
                  label="下一页"
                  size="xs"
                  variant="outline"
                  disabled={equipClampedPage() >= equipPageCount() - 1}
                  onPress={() => {
                    equipPageIndex.set(Math.min(equipPageCount() - 1, equipClampedPage() + 1));
                    equipListRef?.scrollToOffset({ offset: 0, animated: false });
                  }}
                />
              </View>
            </View>
          </If>
        </If>
      </View>

      {/* 大图卡面欣赏弹框 */}
      <Dialog
        testID="gallery-viewer-dialog"
        open={viewerOpen()}
        role="dialog"
        animation="fade"
        accessibilityLabel="从者卡面大图欣赏"
        accessibilityDescription="切换阶段与灵衣卡面，并可设为编队展示卡面。"
        onOpenChange={(e) => {
          if (!e.open) viewerState.set(null);
        }}
        backdropClass="bg-black/40 transition-opacity duration-150 ease-out"
        class="m-auto max-w-[94%] max-h-[92%] bg-card border border-border rounded-[12px] shadow-2xl overflow-hidden"
      >
        <If when={viewerOpen()}>
          {(() => {
            const s = () => viewerServant();
            const curId = () => s()?.id ?? "";
            const stems = () => {
              const item = s();
              return item ? servantCardOptions(item, item.id) : [];
            };
            const activeStem = () => {
              const list = stems();
              const cur = viewerState()?.stage ?? "";
              return list.includes(cur) ? cur : list[0] ?? (curId() ? `f_${curId()}0` : "");
            };
            const reqStage = () =>
              activeStem() === `f_${curId()}0` ? "" : activeStem();
            const savedStem = () => {
              const id = curId();
              if (!id) return "";
              return (
                resolveServantCardStage(id, stems(), servantCardStages()[id]) ||
                `f_${id}0`
              );
            };
            const isSavedCurrent = () => Boolean(curId()) && activeStem() === savedStem();
            const curLabel = () =>
              servantCardStageLabel(curId(), activeStem(), stems(), s()?.costume_names);

            const cardSrc = () =>
              curId()
                ? catalogImageUrl(
                    backendBaseUrl(),
                    "servant_card",
                    curId(),
                    reqStage(),
                  )
                : "";
            const cardFallback = () =>
              s()?.image
                ? catalogImageUrl(backendBaseUrl(), "servant", curId())
                : "";

            return (
              <View class="relative overflow-hidden">
                {/* 氛围虚化底图（外扩 32px 防边缘发白）+ 主题半透蒙版保证文字对比度 */}
                <View
                  class="absolute opacity-60 dark:opacity-50"
                  style={{ left: -32, right: -32, top: -32, bottom: -32 }}
                >
                  <ViewerCardImage
                    src={cardSrc}
                    fallbackSrc={cardFallback}
                    objectFit="cover"
                    blurRadius={28}
                    transparentBg
                  />
                </View>
                <View class="absolute inset-0 bg-white/72 dark:bg-[#14171D]/74" />

                <View
                  class={`relative p-4 gap-4 ${viewerWide() ? "flex-row items-stretch" : "flex-col items-center"}`}
                >
                  <View
                    class="rounded-[10px] overflow-hidden border border-white/60 dark:border-white/20 shadow-lg bg-black/[0.04] shrink-0"
                    style={{ width: viewerWidth(), height: viewerHeight() }}
                  >
                    <ViewerCardImage
                      src={cardSrc}
                      fallbackSrc={cardFallback}
                      label={() => s()?.name ?? ""}
                    />
                  </View>

                <View
                  class="w-[268px] max-w-full flex-col justify-between gap-3 shrink-0"
                  style={viewerWide() ? { height: viewerHeight() } : { height: 260 }}
                >
                  <View class="flex-1 min-h-0 flex-col gap-3">
                    <View class="gap-1 shrink-0">
                      <View class="flex-row items-start justify-between gap-2 min-h-[46px]">
                        <Text
                          class="text-[17px] leading-[23px] font-semibold text-foreground flex-1 min-w-0"
                          style={{ numberOfLines: 2 }}
                        >
                          {s()?.name ?? ""}
                        </Text>
                        <ActionButton
                          testID="gallery-viewer-close-btn"
                          label="✕"
                          size="xs"
                          variant="ghost"
                          onPress={() => viewerState.set(null)}
                        />
                      </View>
                      <View class="flex-row items-center gap-1.5 flex-wrap min-h-[20px]">
                        <Text class="text-[12px] leading-[16px] text-[#B45309] dark:text-[#FCD34D]">
                          {(s()?.rarity ?? 0) > 0 ? starText(s()!.rarity) : "0★"}
                        </Text>
                        <StatusBadge
                          text={classLabel(s()?.class ?? "")}
                          tone="neutral"
                          class="px-1.5"
                        />
                        <If when={Boolean(s()?.owned)}>
                          <StatusBadge text="已拥有" tone="ok" class="px-1.5" />
                        </If>
                      </View>
                      <Text
                        class="text-[12px] leading-[16px] text-muted-foreground"
                        style={{ fontVariant: ["tabular-nums"], numberOfLines: 1 }}
                      >
                        {`No.${s()?.collection_no ?? 0} · ID ${curId()} · 当前：${curLabel().full}`}
                      </Text>
                    </View>

                    <View class="flex-1 min-h-0 gap-1.5">
                      <Text class="text-[12px] leading-[16px] font-medium text-foreground shrink-0">
                        {`阶段 / 灵衣（${stems().length}）`}
                      </Text>
                      <Scroll scrollbar={false} class="flex-1 min-h-0">
                        <View class="flex-row flex-wrap gap-1.5 pb-1">
                          <Each of={stems()} key={(st) => st}>
                            {(st) => {
                              const meta = () =>
                                servantCardStageLabel(curId(), st(), stems(), s()?.costume_names);
                              const selected = () => activeStem() === st();
                              const saved = () => savedStem() === st();
                              return (
                                <Button
                                  testID={`gallery-stage-${st()}`}
                                  accessibilityLabel={`预览${meta().full}`}
                                  tooltip={meta().full}
                                  selected={selected()}
                                  onPress={() => {
                                    const cur = viewerState();
                                    if (cur) viewerState.set({ ...cur, stage: st() });
                                  }}
                                  class={`min-h-[28px] max-w-full px-2.5 py-1 rounded-[6px] border flex-row items-center gap-1 transition-colors duration-150 ${
                                    selected()
                                      ? "bg-[#0067C0]/[0.14] border-[#0067C0]/55 dark:bg-[#3B82F6]/25 dark:border-[#60A5FA]/50"
                                      : "bg-white/75 border-black/[0.08] hover:bg-white dark:bg-white/[0.05] dark:border-white/[0.1] dark:hover:bg-white/[0.1]"
                                  }`}
                                >
                                  <Text
                                    class={`text-[12px] leading-[16px] shrink min-w-0 ${
                                      selected()
                                        ? "font-semibold text-[#005A9E] dark:text-[#93C5FD]"
                                        : "text-foreground"
                                    }`}
                                    style={{ numberOfLines: 1 }}
                                  >
                                    {meta().full}
                                  </Text>
                                  <If when={saved()}>
                                    <View class="size-1.5 rounded-full bg-[#16A34A]" />
                                  </If>
                                </Button>
                              );
                            }}
                          </Each>
                        </View>
                      </Scroll>
                    </View>
                  </View>

                  <View class="gap-2 shrink-0">
                    <ActionButton
                      testID="gallery-set-formation-stage-btn"
                      label={isSavedCurrent() ? "✓ 当前编队展示" : "设为编队展示"}
                      size="sm"
                      variant={isSavedCurrent() ? "secondary" : "primary"}
                      disabled={isSavedCurrent()}
                      onPress={() => {
                        const item = s();
                        if (!item) return;
                        setServantCardStage(item.id, reqStage());
                        pushToast(
                          `已将「${item.name}」编队展示设为${curLabel().full}`,
                          "ok",
                          { id: "gallery-stage" },
                        );
                      }}
                    />

                    {(() => {
                      const isHomeBg = () => {
                        const fav = homeFavoriteCard();
                        return Boolean(
                          fav &&
                            (fav.kind ?? "servant") === "servant" &&
                            fav.id === curId() &&
                            (fav.stage ?? "") === reqStage(),
                        );
                      };
                      return (
                        <ActionButton
                          testID="gallery-set-home-fav-btn"
                          label={isHomeBg() ? "取消首页背景" : "设为首页背景"}
                          size="sm"
                          variant="outline"
                          onPress={() => {
                            const item = s();
                            if (!item) return;
                            if (isHomeBg()) {
                              setHomeFavoriteCard(null);
                              pushToast("已恢复首页内置背景", "ok", {
                                id: "gallery-home-fav",
                              });
                            } else {
                              setHomeFavoriteCard({
                                id: item.id,
                                stage: reqStage(),
                                name: item.name,
                              });
                              pushToast(
                                `已将「${item.name}」（${curLabel().full}）设为首页背景`,
                                "ok",
                                { id: "gallery-home-fav" },
                              );
                            }
                          }}
                        />
                      );
                    })()}

                    <Text class="text-[11px] leading-[15px] text-muted-foreground">
                      切换仅影响编队页与本页展示，不修改游戏内编队数据。
                    </Text>

                    <View class="flex-row items-center justify-between gap-2 pt-1 border-t border-black/[0.06] dark:border-white/[0.08]">
                      <ActionButton
                        testID="gallery-viewer-prev-btn"
                        label="← 上一位"
                        size="xs"
                        variant="outline"
                        disabled={filtered().length <= 1}
                        onPress={() => stepViewer(-1)}
                      />
                      <Text
                        class="text-[11px] leading-[14px] text-muted-foreground"
                        style={{ fontVariant: ["tabular-nums"] }}
                      >
                        {`${viewerIndex() + 1} / ${filtered().length}`}
                      </Text>
                      <ActionButton
                        testID="gallery-viewer-next-btn"
                        label="下一位 →"
                        size="xs"
                        variant="outline"
                        disabled={filtered().length <= 1}
                        onPress={() => stepViewer(1)}
                      />
                    </View>
                  </View>
                </View>
              </View>
              </View>
            );
          })()}
        </If>
      </Dialog>

      {/* 礼装大图欣赏弹框 */}
      <Dialog
        testID="gallery-equip-viewer-dialog"
        open={equipViewerOpen()}
        role="dialog"
        animation="fade"
        accessibilityLabel="礼装卡面大图欣赏"
        accessibilityDescription="放大查看礼装卡面并前后切换。"
        onOpenChange={(e) => {
          if (!e.open) equipViewerId.set(null);
        }}
        backdropClass="bg-black/45 transition-opacity duration-150 ease-out"
        class="m-auto max-w-[94%] max-h-[92%] bg-card border border-border rounded-[12px] shadow-2xl overflow-hidden"
      >
        <If when={equipViewerOpen()}>
          {(() => {
            const e = () => equipViewerItem();
            const cardSrc = () => {
              const item = e();
              if (!item) return "";
              return item.has_card
                ? catalogImageUrl(
                    backendBaseUrl(),
                    "equip_card",
                    item.id,
                    undefined,
                    item.rarity,
                    equipPackVersion(item.rarity),
                  )
                : item.image
                  ? catalogImageUrl(backendBaseUrl(), "equip", item.id)
                  : "";
            };
            const fbSrc = () => {
              const item = e();
              return item?.image
                ? catalogImageUrl(backendBaseUrl(), "equip", item.id)
                : "";
            };
            return (
              <View class="relative overflow-hidden">
                <View
                  class="absolute opacity-60 dark:opacity-50"
                  style={{ left: -32, right: -32, top: -32, bottom: -32, pointerEvents: "none" }}
                >
                  <ViewerCardImage
                    src={cardSrc}
                    fallbackSrc={fbSrc}
                    objectFit="cover"
                    blurRadius={28}
                    transparentBg
                  />
                </View>
                <View class="absolute inset-0 bg-white/72 dark:bg-[#14171D]/74" style={{ pointerEvents: "none" }} />

                <View class={`relative p-4 gap-4 ${viewerWide() ? "flex-row items-stretch" : "flex-col items-center"}`}>
                  <View
                    class="rounded-[10px] overflow-hidden border border-white/60 dark:border-white/20 shadow-lg bg-black/[0.04] shrink-0"
                    style={{ width: equipViewerWidth(), height: equipViewerHeight() }}
                  >
                    <ViewerCardImage
                      src={cardSrc}
                      fallbackSrc={fbSrc}
                      label={() => e()?.name ?? ""}
                    />
                  </View>

                  <View
                    class="w-[248px] max-w-full flex-col justify-between gap-3 shrink-0"
                    style={viewerWide() ? { height: equipViewerHeight() } : { height: 180 }}
                  >
                    <View class="gap-1.5">
                      <View class="flex-row items-start justify-between gap-2 min-h-[44px]">
                        <Text
                          class="text-[17px] leading-[23px] font-semibold text-foreground flex-1 min-w-0"
                          style={{ numberOfLines: 2 }}
                        >
                          {e()?.name ?? ""}
                        </Text>
                        <ActionButton
                          testID="gallery-equip-viewer-close-btn"
                          label="✕"
                          size="xs"
                          variant="ghost"
                          onPress={() => equipViewerId.set(null)}
                        />
                      </View>
                      <View class="flex-row items-center gap-1.5 flex-wrap">
                        <Text class="text-[12px] leading-[16px] text-[#B45309] dark:text-[#FCD34D]">
                          {starText(e()?.rarity ?? 0)}
                        </Text>
                        <If when={Boolean(e()?.filter_tag && e()!.filter_tag !== "-")}>
                          <StatusBadge text={e()!.filter_tag} tone="neutral" class="px-1.5" />
                        </If>
                        <If when={Boolean(e()?.owned)}>
                          <StatusBadge text="已拥有" tone="ok" class="px-1.5" />
                        </If>
                      </View>
                      <Text
                        class="text-[12px] leading-[16px] text-muted-foreground"
                        style={{ fontVariant: ["tabular-nums"] }}
                      >
                        {`No.${e()?.collection_no ?? 0} · ID ${e()?.id ?? ""}`}
                      </Text>
                    </View>

                    <View class="gap-2 shrink-0">
                      {(() => {
                        const isHomeBg = () => {
                          const fav = homeFavoriteCard();
                          const item = e();
                          return Boolean(
                            item &&
                              fav &&
                              fav.kind === "equip" &&
                              fav.id === item.id,
                          );
                        };
                        return (
                          <ActionButton
                            testID="gallery-equip-set-home-fav-btn"
                            label={isHomeBg() ? "取消首页背景" : "设为首页背景"}
                            size="sm"
                            variant="outline"
                            disabled={!e()?.has_card}
                            onPress={() => {
                              const item = e();
                              if (!item) return;
                              if (isHomeBg()) {
                                setHomeFavoriteCard(null);
                                pushToast("已恢复首页内置背景", "ok", {
                                  id: "gallery-home-fav",
                                });
                              } else {
                                setHomeFavoriteCard({
                                  kind: "equip",
                                  id: item.id,
                                  rarity: item.rarity,
                                  name: item.name,
                                  v: equipPackVersion(item.rarity),
                                });
                                pushToast(
                                  `已将礼装「${item.name}」设为首页背景`,
                                  "ok",
                                  { id: "gallery-home-fav" },
                                );
                              }
                            }}
                          />
                        );
                      })()}

                      <View class="flex-row items-center justify-between gap-2 pt-2 border-t border-black/[0.06] dark:border-white/[0.08]">
                        <ActionButton
                          testID="gallery-equip-viewer-prev-btn"
                          label="← 上一张"
                          size="xs"
                          variant="outline"
                          disabled={equipFiltered().length <= 1}
                          onPress={() => stepEquipViewer(-1)}
                        />
                        <Text
                          class="text-[11px] leading-[14px] text-muted-foreground"
                          style={{ fontVariant: ["tabular-nums"] }}
                        >
                          {`${equipViewerIndex() + 1} / ${equipFiltered().length}`}
                        </Text>
                        <ActionButton
                          testID="gallery-equip-viewer-next-btn"
                          label="下一张 →"
                          size="xs"
                          variant="outline"
                          disabled={equipFiltered().length <= 1}
                          onPress={() => stepEquipViewer(1)}
                        />
                      </View>
                    </View>
                  </View>
                </View>
              </View>
            );
          })()}
        </If>
      </Dialog>

      {/* 礼装扩展包下载弹框 */}
      <EquipPackDialog
        open={() => equipPackDialogOpen()}
        status={() => equipPacksStatus()}
        onStatusChange={(next) => equipPacksStatus.set(next)}
        onInstalled={() => void loadEquipsAndPacks()}
        onClose={() => equipPackDialogOpen.set(false)}
      />
    </View>
  );
}
