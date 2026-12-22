import {
  Canvas,
  createMotion,
  Easing,
  effect,
  Image,
  Scroll,
  signal,
  Text,
  View,
  windowSize,
  type CanvasRenderingContext2D,
} from "nsh";
import { Button, Dialog } from "nsh/base";
import heroBannerAnniv8 from "../assets/hero_banner_anniv8.webp";
import heroBannerAnniv9 from "../assets/hero_banner_anniv9.webp";
import heroBannerArctic from "../assets/hero_banner_arctic.webp";
import heroBannerCastoria from "../assets/hero_banner_castoria.webp";
import heroBannerLostroom from "../assets/hero_banner_lostroom.webp";
import heroBannerMash from "../assets/hero_banner_mash.webp";
import heroBannerMorgan from "../assets/hero_banner_morgan.webp";
import heroBannerOberon from "../assets/hero_banner_oberon.webp";
import heroBannerSaber from "../assets/hero_banner_saber.webp";
import heroBannerStarCastoria from "../assets/hero_banner_star_castoria.webp";
import heroBannerStarEresh from "../assets/hero_banner_star_eresh.webp";
import heroBannerStarIshtar from "../assets/hero_banner_star_ishtar.webp";
import heroBannerStarJalter from "../assets/hero_banner_star_jalter.webp";
import heroBannerStarMash from "../assets/hero_banner_star_mash.webp";
import heroBannerStarVoyager from "../assets/hero_banner_star_voyager.webp";
import heroBannerTravelHokusai from "../assets/hero_banner_travel_hokusai.webp";
import heroBannerTravelSaber from "../assets/hero_banner_travel_saber.webp";
import masterFaceM from "../assets/master_face_m.png";

const HERO_BANNERS = [
  { id: "star_castoria", label: "英灵星行 · 阿尔托莉雅·卡斯特", src: heroBannerStarCastoria },
  { id: "star_eresh", label: "英灵星行 · 埃列什基伽勒", src: heroBannerStarEresh },
  { id: "star_ishtar", label: "英灵星行 · 伊什塔尔", src: heroBannerStarIshtar },
  { id: "star_mash", label: "英灵星行 · 玛修·基列莱特", src: heroBannerStarMash },
  { id: "star_voyager", label: "英灵星行 · 旅行者", src: heroBannerStarVoyager },
  { id: "star_jalter", label: "英灵星行 · 贞德〔Alter〕", src: heroBannerStarJalter },
  { id: "travel_saber", label: "英灵纪行 · 阿尔托莉雅·潘德拉贡", src: heroBannerTravelSaber },
  { id: "travel_hokusai", label: "英灵纪行 · 葛饰北斋", src: heroBannerTravelHokusai },
  { id: "lostroom", label: "失落之室", src: heroBannerLostroom },
  { id: "arctic", label: "极地夏日邮轮", src: heroBannerArctic },
  { id: "anniv9", label: "都市夜景（9周年）", src: heroBannerAnniv9 },
  { id: "anniv8", label: "夏夜祭典（8周年）", src: heroBannerAnniv8 },
  { id: "saber", label: "阿尔托莉雅·潘德拉贡", src: heroBannerSaber },
  { id: "castoria", label: "阿尔托莉雅·卡斯特", src: heroBannerCastoria },
  { id: "mash", label: "玛修·基列莱特", src: heroBannerMash },
  { id: "morgan", label: "摩根", src: heroBannerMorgan },
  { id: "oberon", label: "奥伯龙", src: heroBannerOberon },
] as const;

import { catalogImageUrl } from "../api";
import {
  accountProfile,
  backendBaseUrl,
  backendMode,
  catalogOwned,
  copyUidToClipboard,
  currentDevice,
  devicePopoverOpen,
  type HomeFavoriteCard,
  homeFavoriteCard,
  isRunning,
  lastTaskSummary,
  probeAp,
  selectTask,
  setHomeFavoriteCard,
  status,
  stopTask,
  taskOptsMap,
  todayRuns,
  updateAccountProfile,
} from "../store";
import { ActionButton, StatusBadge } from "./ui";

function deviceBadge(devState?: string): {
  text: string;
  tone: "ok" | "warn" | "error" | "neutral";
} {
  if (devState === "device") return { text: "就绪", tone: "ok" };
  if (devState === "unauthorized") return { text: "未授权", tone: "warn" };
  if (devState === "offline") return { text: "离线", tone: "error" };
  return { text: devState || "未连接", tone: "neutral" };
}

function formatApEta(curAp: number, maxAp: number): string {
  const diff = maxAp - curAp;
  if (diff <= 0) return "体力已满";
  const totalMin = diff * 5;
  const h = Math.floor(totalMin / 60);
  const m = totalMin % 60;
  if (h <= 0) return `距回满约 ${m} 分钟`;
  if (m === 0) return `距回满约 ${h} 小时`;
  return `距回满约 ${h}h ${m}m`;
}

/** 顶部御主头像（Atlas Academy CN 迦勒底制服）。 */
function MasterAvatar() {
  return (
    <View class="w-[42px] h-[42px] rounded-full overflow-hidden border border-black/[0.08] dark:border-white/[0.14] bg-white/80 dark:bg-white/[0.06] shrink-0">
      <Image
        src={masterFaceM}
        class="w-full h-full"
        style={{ objectFit: "cover" }}
        fadeDuration={0}
        accessibilityLabel="御主头像"
      />
    </View>
  );
}

function BannerSlide(props: { src: typeof heroBannerSaber }) {
  const fade = createMotion({
    enter: {
      keyframes: { opacity: [0, 1] },
      duration: 240,
      easing: Easing.out(Easing.cubic),
    },
  });
  return (
    <View style={fade.style} class="w-full h-full">
      <Image
        src={props.src}
        class="w-full h-full"
        style={{ objectFit: "cover" }}
        fadeDuration={0}
      />
    </View>
  );
}

/** Hero 卡片右侧宽幅横幅（左侧 alpha 渐变自然融入 Mica 底板，铺满卡片全高）。 */
function HeroBanner(props: { bannerId: string }) {
  return (
    <View
      class="absolute right-0 top-0 bottom-0 w-[420px] opacity-[0.88] dark:opacity-[0.68]"
      style={{ pointerEvents: "none" }}
    >
      <If when={props.bannerId === "star_castoria"}>
        <BannerSlide src={heroBannerStarCastoria} />
      </If>
      <If when={props.bannerId === "star_eresh"}>
        <BannerSlide src={heroBannerStarEresh} />
      </If>
      <If when={props.bannerId === "star_ishtar"}>
        <BannerSlide src={heroBannerStarIshtar} />
      </If>
      <If when={props.bannerId === "star_mash"}>
        <BannerSlide src={heroBannerStarMash} />
      </If>
      <If when={props.bannerId === "star_voyager"}>
        <BannerSlide src={heroBannerStarVoyager} />
      </If>
      <If when={props.bannerId === "star_jalter"}>
        <BannerSlide src={heroBannerStarJalter} />
      </If>
      <If when={props.bannerId === "travel_saber"}>
        <BannerSlide src={heroBannerTravelSaber} />
      </If>
      <If when={props.bannerId === "travel_hokusai"}>
        <BannerSlide src={heroBannerTravelHokusai} />
      </If>
      <If when={props.bannerId === "lostroom"}>
        <BannerSlide src={heroBannerLostroom} />
      </If>
      <If when={props.bannerId === "arctic"}>
        <BannerSlide src={heroBannerArctic} />
      </If>
      <If when={props.bannerId === "anniv9"}>
        <BannerSlide src={heroBannerAnniv9} />
      </If>
      <If when={props.bannerId === "anniv8"}>
        <BannerSlide src={heroBannerAnniv8} />
      </If>
      <If when={props.bannerId === "saber"}>
        <BannerSlide src={heroBannerSaber} />
      </If>
      <If when={props.bannerId === "castoria"}>
        <BannerSlide src={heroBannerCastoria} />
      </If>
      <If when={props.bannerId === "mash"}>
        <BannerSlide src={heroBannerMash} />
      </If>
      <If when={props.bannerId === "morgan"}>
        <BannerSlide src={heroBannerMorgan} />
      </If>
      <If when={props.bannerId === "oberon"}>
        <BannerSlide src={heroBannerOberon} />
      </If>
    </View>
  );
}

/** AP 环形仪表盘。 */
function ApRingGauge(props: { ratio: number; label: string }) {
  const pct = () => Math.max(0, Math.min(100, props.ratio));
  return (
    <View class="relative w-[64px] h-[64px] items-center justify-center shrink-0">
      <Canvas
        style={{ width: 64, height: 64 }}
        draw={(cx: CanvasRenderingContext2D) => {
          const r = 25;
          const c = 32;
          cx.lineCap = "round";

          cx.strokeStyle = "rgba(148, 163, 184, 0.24)";
          cx.lineWidth = 5.5;
          cx.beginPath();
          cx.arc(c, c, r, 0, Math.PI * 2);
          cx.stroke();

          if (pct() > 0) {
            const g = cx.createLinearGradient(8, 8, 56, 56);
            g.addColorStop(0, "#0067C0");
            g.addColorStop(1, "#38BDF8");
            cx.strokeStyle = g;
            cx.lineWidth = 5.5;
            const start = -Math.PI / 2;
            const end = start + (Math.PI * 2 * pct()) / 100;
            cx.beginPath();
            cx.arc(c, c, r, start, end);
            cx.stroke();
          }
        }}
      />
      <View class="absolute inset-0 items-center justify-center">
        <Text
          class="text-[12px] leading-[16px] font-semibold text-foreground"
          style={{ fontVariant: ["tabular-nums"] }}
        >
          {props.label}
        </Text>
      </View>
    </View>
  );
}

type GlyphKind = "farm" | "daily" | "preview" | "scan";

function PortalGlyph(props: { kind: GlyphKind; tint: string }) {
  return (
    <Canvas
      style={{ width: 16, height: 16 }}
      draw={(cx: CanvasRenderingContext2D) => {
        cx.strokeStyle = props.tint;
        cx.fillStyle = props.tint;
        cx.lineWidth = 1.5;
        cx.lineCap = "round";
        cx.lineJoin = "round";

        if (props.kind === "farm") {
          cx.beginPath();
          cx.moveTo(3, 13);
          cx.lineTo(13, 3);
          cx.moveTo(9.5, 3);
          cx.lineTo(13, 3);
          cx.lineTo(13, 6.5);
          cx.moveTo(4.5, 8.5);
          cx.lineTo(7.5, 11.5);
          cx.stroke();
        } else if (props.kind === "daily") {
          cx.beginPath();
          cx.moveTo(8, 2.2);
          cx.lineTo(9.6, 6.4);
          cx.lineTo(13.8, 8);
          cx.lineTo(9.6, 9.6);
          cx.lineTo(8, 13.8);
          cx.lineTo(6.4, 9.6);
          cx.lineTo(2.2, 8);
          cx.lineTo(6.4, 6.4);
          cx.closePath();
          cx.stroke();
        } else if (props.kind === "preview") {
          cx.beginPath();
          cx.roundRect(2, 3, 12, 9, 1.8);
          cx.moveTo(6.5, 14);
          cx.lineTo(9.5, 14);
          cx.stroke();
          cx.beginPath();
          cx.moveTo(6.8, 5.8);
          cx.lineTo(10.2, 7.5);
          cx.lineTo(6.8, 9.2);
          cx.closePath();
          cx.fill();
        } else {
          cx.beginPath();
          cx.roundRect(3, 2.5, 10, 11, 1.5);
          cx.moveTo(5.5, 6.2);
          cx.lineTo(10.5, 6.2);
          cx.moveTo(5.5, 9.2);
          cx.lineTo(9.5, 9.2);
          cx.stroke();
        }
      }}
    />
  );
}

export function HomeOverview() {
  const profile = () => accountProfile();
  const isReal = () => backendMode() === "real";
  const narrow = () => (windowSize().width || 740) < 560;

  const contentMotion = createMotion({ enter: "fadeIn", duration: 180 });
  const favPreviewOpen = signal(false);

  effect(() => {
    if (homeFavoriteCard() === null && favPreviewOpen()) {
      favPreviewOpen.set(false);
    }
  });

  const favIsEquip = () => homeFavoriteCard()?.kind === "equip";
  const favAspectRatio = () => (favIsEquip() ? 512 / 875 : 360 / 509);
  const favThumbWidth = () => (favIsEquip() ? 96 : 116);
  const favThumbHeight = 164;
  const favCardUrl = (fav: HomeFavoriteCard): string =>
    fav.kind === "equip"
      ? catalogImageUrl(
          backendBaseUrl(),
          "equip_card",
          fav.id,
          undefined,
          fav.rarity,
          fav.v,
        )
      : catalogImageUrl(backendBaseUrl(), "servant_card", fav.id, fav.stage);

  const favPreviewVisible = () =>
    favPreviewOpen() && homeFavoriteCard() !== null;
  const favPreviewHeight = () => {
    const win = windowSize();
    const ratio = favAspectRatio();
    const byH = Math.max(280, Math.min(580, (win.height || 720) - 140));
    const byW = Math.round(Math.max(240, (win.width || 960) - 80) / ratio);
    return Math.max(240, Math.min(byH, byW));
  };
  const favPreviewWidth = () => Math.round(favPreviewHeight() * favAspectRatio());

  const curBanner = () =>
    HERO_BANNERS.find((b) => b.id === profile().heroBanner) ?? HERO_BANNERS[0];

  const cycleBanner = () => {
    if (homeFavoriteCard() !== null) {
      setHomeFavoriteCard(null);
      updateAccountProfile(
        { heroBanner: curBanner().id },
        { silent: true, toast: `已切回内置背景：${curBanner().label}` },
      );
      return;
    }
    const idx = HERO_BANNERS.findIndex((b) => b.id === curBanner().id);
    const next = HERO_BANNERS[(idx + 1) % HERO_BANNERS.length];
    updateAccountProfile(
      { heroBanner: next.id },
      { silent: true, toast: `背景已切换：${next.label}` },
    );
  };

  const gameState = () => status().game?.state ?? {};
  const gameStateStr = (key: string): string => {
    const v = gameState()[key];
    return typeof v === "string" ? v.trim() : "";
  };
  const serverText = () =>
    isReal() ? gameStateStr("server") || "-" : profile().server;
  const masterName = () =>
    isReal() ? gameStateStr("master_name") || "-" : profile().masterName;
  const masterLevel = () => {
    const lvl = gameState().master_level ?? -1;
    if (lvl >= 0) return String(lvl);
    return isReal() ? "-" : profile().level;
  };
  const uidValue = () => (isReal() ? gameStateStr("uid") : profile().uid);
  const realAp = () => {
    const s = gameState();
    const c = s.ap_current ?? -1;
    return c >= 0 ? { cur: c, max: s.ap_max ?? -1 } : null;
  };
  const curApVal = (): number | null => {
    const r = realAp();
    if (r) return r.cur;
    return isReal() ? null : Math.max(0, Number(profile().apCurrent) || 0);
  };
  const maxApVal = (): number | null => {
    const r = realAp();
    if (r) return r.max > 0 ? r.max : null;
    return isReal() ? null : Math.max(1, Number(profile().apMax) || 144);
  };
  const ownedInfo = () => (isReal() ? catalogOwned() : null);
  const servantDisplay = () => {
    const o = ownedInfo();
    if (o) return String(o.owned);
    return isReal() ? "-" : profile().servantCount;
  };
  const fruitDisplay = (realVal: number | undefined, manual: string) => {
    const v = realVal ?? -1;
    if (v >= 0) return String(v);
    return isReal() ? "-" : manual;
  };
  const apRatio = () => {
    const c = curApVal();
    const m = maxApVal();
    if (c === null || m === null || m <= 0) return 0;
    return Math.min(100, Math.round((c / m) * 100));
  };
  const apRingLabel = () =>
    curApVal() !== null && maxApVal() !== null ? `${apRatio()}%` : "-";
  const apEtaText = () => {
    const c = curApVal();
    const m = maxApVal();
    return c !== null && m !== null ? formatApEta(c, m) : "-";
  };

  const farmSummary = () => {
    const map = taskOptsMap();
    // 优先读新版 TS 外层 flow:farm 参数，兼容旧缓存回退读 farm。
    const opts = map["flow:farm"] ?? map.farm ?? {};
    const times = opts.times || "1";
    const strat = opts.strategy || "auto";
    const prof = opts.battle_profile === "safe" ? "稳健高难" : "极限速刷";
    return `${times} 场 · ${strat} · ${prof}`;
  };

  const devBadge = () => deviceBadge(currentDevice()?.state);

  return (
    <View
      testID="home-overview"
      class="flex-1 h-full bg-transparent flex-col overflow-hidden"
    >
      <Scroll
        scrollbar={false}
        class="flex-1"
        contentClass="p-3.5 gap-2.5"
        style={{ zIndex: 0 }}
      >
        <View style={contentMotion.style} class="gap-2.5">
          {/* 后台若正在运行任务，顶部保留一条轻量运行条以便跳转或急停 */}
          <If when={isRunning()}>
            <View class="px-3 py-2 rounded-[9px] bg-[#EBF3FC] border border-[#CFE4F9] flex-row items-center justify-between gap-2">
              <Text
                class="text-[14px] leading-[20px] font-semibold text-[#005A9E] flex-1"
                style={{ numberOfLines: 1 }}
              >
                后台运行中：{status().task_name} · {status().stage}
              </Text>
              <View class="flex-row items-center gap-1.5 shrink-0">
                <ActionButton
                  label="查看画面"
                  size="xs"
                  variant="secondary"
                  onPress={() => selectTask(status().task_id)}
                />
                <ActionButton
                  label="停止"
                  size="xs"
                  variant="destructive"
                  onPress={() => stopTask()}
                />
              </View>
            </View>
          </If>

          {/* 1. 门户 Hero 主视觉名片（设为看板卡面时：内层铺同图虚化渐变底，右侧完整竖卡上下破框悬浮） */}
          <View
            class={`relative rounded-[8px] px-3.5 py-3.5 bg-white/62 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08] ${
              homeFavoriteCard() !== null ? "mt-2.5 mb-2" : ""
            }`}
            style={{ zIndex: 1 }}
          >
            <View
              class="absolute inset-0 rounded-[8px] overflow-hidden"
              style={{ pointerEvents: "none" }}
            >
              <If
                when={homeFavoriteCard() !== null}
                else={<HeroBanner bannerId={curBanner().id} />}
              >
                {(() => {
                  const fav = () => homeFavoriteCard()!;
                  return (
                    <View
                      class="absolute opacity-[0.78] dark:opacity-[0.58]"
                      style={{
                        left: -24,
                        right: -24,
                        top: -28,
                        bottom: -28,
                        maskImage:
                          "linear-gradient(to right, rgba(0,0,0,0.04) 0%, rgba(0,0,0,0.28) 30%, rgba(0,0,0,0.88) 62%, rgba(0,0,0,1) 100%)",
                      }}
                    >
                      <Image
                        src={favCardUrl(fav())}
                        class="w-full h-full"
                        style={{ objectFit: "cover", objectPosition: "50% 35%" }}
                        blurRadius={26}
                        fadeDuration={0}
                      />
                    </View>
                  );
                })()}
              </If>
            </View>

            <View
              class={`relative gap-2 ${
                homeFavoriteCard() !== null
                  ? favIsEquip()
                    ? "pr-[116px]"
                    : "pr-[132px]"
                  : ""
              }`}
            >
              <View class="flex-row flex-wrap items-center gap-1.5">
                <StatusBadge
                  text={serverText()}
                  tone={serverText() === "-" ? "neutral" : "info"}
                />
              </View>

              <View class="flex-row items-center gap-2.5">
                <MasterAvatar />
                <View class="flex-1 min-w-0 gap-0.5">
                  <View class="flex-row items-center gap-2">
                    <Text
                      testID="home-master-name"
                      class="text-[20px] leading-[26px] font-semibold text-foreground"
                      style={{ numberOfLines: 1 }}
                    >
                      {masterName()}
                    </Text>
                    <View class="px-2 py-0.5 rounded-full bg-black/[0.05] dark:bg-white/[0.1]">
                      <Text
                        class="text-[12px] leading-[16px] font-normal text-foreground/80 dark:text-[#93C5FD]"
                        style={{ fontVariant: ["tabular-nums"] }}
                      >
                        Lv.{masterLevel()}
                      </Text>
                    </View>
                  </View>
                </View>
              </View>

              <View class="flex-row flex-wrap items-center gap-x-1.5 gap-y-1 pt-0.5">
                <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                  UID
                </Text>
                <Text
                  testID="home-uid-value"
                  class="text-[12px] leading-[16px] font-normal text-foreground"
                  style={{ fontVariant: ["tabular-nums"] }}
                >
                  {uidValue() || "-"}
                </Text>
                <ActionButton
                  testID="copy-uid-btn"
                  label="复制"
                  size="xs"
                  variant="ghost"
                  disabled={!uidValue()}
                  onPress={() => void copyUidToClipboard(uidValue())}
                />
                <If when={isReal()}>
                  <ActionButton
                    testID="refresh-profile-btn"
                    label="刷新"
                    tooltip="从游戏主界面识别体力与等级"
                    size="xs"
                    variant="ghost"
                    disabled={!status().connected || isRunning()}
                    onPress={() => probeAp()}
                  />
                </If>
                <ActionButton
                  testID="switch-hero-banner-btn"
                  label="换背景"
                  tooltip={
                    homeFavoriteCard() !== null
                      ? `当前：${homeFavoriteCard()!.name ?? homeFavoriteCard()!.id}（点击切回内置背景）`
                      : `当前：${curBanner().label}（点击切换）`
                  }
                  size="xs"
                  variant="ghost"
                  onPress={cycleBanner}
                />
              </View>
            </View>

            <If when={homeFavoriteCard() !== null}>
              {(() => {
                const fav = () => homeFavoriteCard()!;
                return (
                  <View
                    class="absolute right-[14px] items-center justify-center"
                    style={{ top: -18, bottom: -18 }}
                  >
                    <Button
                      testID="home-favorite-card-btn"
                      accessibilityLabel={`放大查看 ${fav().name || fav().id}`}
                      tooltip={`${fav().name || fav().id}（点击放大查看）`}
                      onPress={() => favPreviewOpen.set(true)}
                      class="rounded-[9px] overflow-hidden border border-black/[0.1] dark:border-white/[0.18] transition-transform duration-150 ease-out hover:scale-[1.03] active:scale-[0.98]"
                      style={{ width: favThumbWidth(), height: favThumbHeight }}
                    >
                      <Image
                        src={favCardUrl(fav())}
                        class="w-full h-full"
                        style={{ objectFit: "cover", objectPosition: "50% 50%" }}
                        fadeDuration={0}
                      />
                    </Button>
                  </View>
                );
              })()}
            </If>
          </View>

          {/* 2. Bento 核心双卡：AP 环形仪表 + 运行环境 */}
          <View class={`${narrow() ? "flex-col" : "flex-row"} gap-2.5`}>
            {/* AP 体力环形仪表卡 */}
            <View class="flex-[1.2] rounded-[8px] bg-white/68 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08] p-3 flex-row items-center gap-3">
              <ApRingGauge ratio={apRatio()} label={apRingLabel()} />
              <View class="flex-1 min-w-0 gap-1">
                <View class="flex-row items-center justify-between">
                  <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                    当前体力 AP
                  </Text>
                </View>
                <View class="flex-row items-baseline gap-1">
                  <Text
                    class="text-[22px] leading-[28px] font-semibold text-foreground"
                    style={{ fontVariant: ["tabular-nums"], letterSpacing: -0.3 }}
                  >
                    {curApVal() ?? "-"}
                  </Text>
                  <Text
                    class="text-[12px] leading-[16px] font-normal text-muted-foreground"
                    style={{ fontVariant: ["tabular-nums"] }}
                  >
                    / {maxApVal() ?? "-"}
                  </Text>
                </View>
                <Text class="text-[12px] leading-[16px] font-normal text-primary dark:text-[#93C5FD]">
                  {apEtaText()}
                </Text>
              </View>
            </View>

            {/* 连接设备与后端状态卡 */}
            <View class="flex-1 rounded-[8px] bg-white/68 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08] p-3 justify-between gap-2">
              <View class="flex-row items-center justify-between gap-2">
                <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                  设备通道
                </Text>
                <StatusBadge text={devBadge().text} tone={devBadge().tone} />
              </View>

              <View class="gap-0.5">
                <Text
                  class="text-[14px] leading-[20px] font-semibold text-foreground"
                  style={{ numberOfLines: 1 }}
                >
                  {currentDevice()?.name || "未连接设备"}
                </Text>
                <Text
                  class="text-[12px] leading-[16px] font-normal text-muted-foreground"
                  style={{ numberOfLines: 1 }}
                >
                  {currentDevice()?.serial ?? "-"} ·{" "}
                  {currentDevice()?.kind === "mumu" ? "MuMu 高速" : "ADB"}
                </Text>
              </View>

              <View class="flex-row items-center justify-between gap-1 pt-0.5">
                <Text
                  class="text-[12px] leading-[16px] font-normal text-muted-foreground flex-1"
                  style={{ numberOfLines: 1, fontVariant: ["tabular-nums"] }}
                >
                  {backendBaseUrl().replace(/^https?:\/\//, "")}
                </Text>
                <Button
                  accessibilityLabel="切换设备"
                  onPress={() => devicePopoverOpen.set(true)}
                  class="px-1.5 py-0.5 rounded-[5px] hover:bg-black/[0.04] transition-colors"
                >
                  <Text class="text-[12px] leading-[16px] font-normal text-primary">
                    切换 ›
                  </Text>
                </Button>
              </View>
            </View>
          </View>

          {/* 3. Bento 三联轻量数据砖：果实 / 从者灵基 / 今日挂机 */}
          <View class={`${narrow() ? "flex-col" : "flex-row"} gap-2.5`}>
            {/* 果实库存 */}
            <View class="flex-[1.3] rounded-[8px] bg-white/68 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08] p-3 justify-between gap-2">
              <View class="flex-row items-center justify-between gap-1">
                <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                  果实库存
                </Text>
              </View>
              <View class="gap-1.5">
                <View class="flex-row items-center justify-between gap-2">
                  <View class="flex-1 flex-row items-center gap-1.5">
                    <View class="size-2 rounded-full bg-[#D97706]" />
                    <Text
                      class="text-[12px] font-normal text-foreground"
                      style={{ fontVariant: ["tabular-nums"] }}
                    >
                      金 {fruitDisplay(gameState().apples_gold, profile().applesGold)}
                    </Text>
                  </View>
                  <View class="flex-1 flex-row items-center gap-1.5">
                    <View class="size-2 rounded-full bg-[#94A3B8]" />
                    <Text
                      class="text-[12px] font-normal text-foreground"
                      style={{ fontVariant: ["tabular-nums"] }}
                    >
                      银 {fruitDisplay(gameState().apples_silver, profile().applesSilver)}
                    </Text>
                  </View>
                </View>
                <View class="flex-row items-center justify-between gap-2">
                  <View class="flex-1 flex-row items-center gap-1.5">
                    <View class="size-2 rounded-full bg-[#B45309]" />
                    <Text
                      class="text-[12px] font-normal text-foreground"
                      style={{ fontVariant: ["tabular-nums"] }}
                    >
                      铜 {fruitDisplay(gameState().apples_copper, profile().applesBronze)}
                    </Text>
                  </View>
                  <View class="flex-1 flex-row items-center gap-1.5">
                    <View class="size-2 rounded-full bg-[#0EA5E9]" />
                    <Text
                      class="text-[12px] font-normal text-foreground"
                      style={{ fontVariant: ["tabular-nums"] }}
                    >
                      青 {fruitDisplay(gameState().apples_blue, profile().applesBlue)}
                    </Text>
                  </View>
                </View>
              </View>
            </View>

            {/* 个人从者库 */}
            <View class="flex-1 rounded-[8px] bg-white/68 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08] p-3 justify-between gap-1.5">
              <View class="flex-row items-center justify-between gap-1">
                <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                  从者灵基
                </Text>
                <Button
                  testID="home-goto-scan-btn"
                  accessibilityLabel="前往全面盘点"
                  onPress={() => selectTask("flow:bag_scan")}
                  class="px-1 py-0.5 rounded-[4px] hover:bg-black/[0.04] transition-colors"
                >
                  <Text class="text-[12px] leading-[16px] font-normal text-primary">
                    扫描 ›
                  </Text>
                </Button>
              </View>
              <View class="flex-row items-baseline gap-1">
                <Text
                  class="text-[22px] leading-[28px] font-semibold text-foreground"
                  style={{ fontVariant: ["tabular-nums"], letterSpacing: -0.3 }}
                >
                  {servantDisplay()}
                </Text>
                <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                  骑
                </Text>
              </View>
              <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                {ownedInfo() ? `共 ${ownedInfo()?.total} 骑` : "-"}
              </Text>
            </View>

            {/* 今日运行 */}
            <View class="flex-1 rounded-[8px] bg-white/68 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08] p-3 justify-between gap-1.5">
              <View class="flex-row items-center justify-between gap-1">
                <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                  今日挂机
                </Text>
              </View>
              <View class="flex-row items-baseline gap-1">
                <Text
                  class="text-[22px] leading-[28px] font-semibold text-foreground"
                  style={{ fontVariant: ["tabular-nums"], letterSpacing: -0.3 }}
                >
                  {todayRuns()}
                </Text>
                <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                  场
                </Text>
              </View>
              <Text
                class="text-[12px] leading-[16px] font-normal text-muted-foreground"
                style={{ numberOfLines: 1 }}
              >
                {lastTaskSummary()}
              </Text>
            </View>
          </View>

          {/* 4. 门户快捷启动台（统一 Fluent 2 中性半透卡片，仅图标徽章轻点缀） */}
          <View class="gap-2 pt-0.5">
            <View class="flex-row items-center justify-between px-0.5">
              <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
                快捷启动台
              </Text>
            </View>

            <View class={`${narrow() ? "flex-col" : "flex-row"} gap-2.5`}>
              <Button
                testID="home-goto-farm-btn"
                accessibilityLabel="前往自动刷本"
                onPress={() => selectTask("flow:farm")}
                class="flex-1 rounded-[8px] p-3 bg-white/68 hover:bg-white/90 dark:bg-white/[0.055] dark:hover:bg-white/[0.09] border border-black/[0.06] hover:border-black/[0.1] dark:border-white/[0.08] transition-all duration-150 ease-out active:scale-[0.985] gap-2"
              >
                <View class="flex-row items-center justify-between">
                  <View class="w-7 h-7 rounded-[6px] bg-[#0067C0]/[0.1] dark:bg-[#1E3A5F] items-center justify-center">
                    <PortalGlyph kind="farm" tint="#0067C0" />
                  </View>
                  <Text class="text-[14px] leading-[20px] font-normal text-muted-foreground">
                    →
                  </Text>
                </View>
                <View class="gap-0.5">
                  <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
                    自动刷本
                  </Text>
                  <Text
                    class="text-[12px] leading-[16px] font-normal text-muted-foreground"
                    style={{ fontVariant: ["tabular-nums"], numberOfLines: 1 }}
                  >
                    {farmSummary()}
                  </Text>
                </View>
              </Button>

              <Button
                testID="home-goto-daily-btn"
                accessibilityLabel="前往一键日常"
                onPress={() => selectTask("flow:daily_routine")}
                class="flex-1 rounded-[8px] p-3 bg-white/68 hover:bg-white/90 dark:bg-white/[0.055] dark:hover:bg-white/[0.09] border border-black/[0.06] hover:border-black/[0.1] dark:border-white/[0.08] transition-all duration-150 ease-out active:scale-[0.985] gap-2"
              >
                <View class="flex-row items-center justify-between">
                  <View class="w-7 h-7 rounded-[6px] bg-[#15803D]/[0.1] dark:bg-[#143523] items-center justify-center">
                    <PortalGlyph kind="daily" tint="#15803D" />
                  </View>
                  <Text class="text-[14px] leading-[20px] font-normal text-muted-foreground">
                    →
                  </Text>
                </View>
                <View class="gap-0.5">
                  <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
                    一键日常
                  </Text>
                  <Text
                    class="text-[12px] leading-[16px] font-normal text-muted-foreground"
                    style={{ numberOfLines: 1 }}
                  >
                    友情十连 · 礼物盒
                  </Text>
                </View>
              </Button>

              <Button
                testID="home-goto-preview-btn"
                accessibilityLabel="前往实时预览"
                onPress={() => selectTask("preview")}
                class="flex-1 rounded-[8px] p-3 bg-white/68 hover:bg-white/90 dark:bg-white/[0.055] dark:hover:bg-white/[0.09] border border-black/[0.06] hover:border-black/[0.1] dark:border-white/[0.08] transition-all duration-150 ease-out active:scale-[0.985] gap-2"
              >
                <View class="flex-row items-center justify-between">
                  <View class="w-7 h-7 rounded-[6px] bg-[#4338CA]/[0.1] dark:bg-[#232A4A] items-center justify-center">
                    <PortalGlyph kind="preview" tint="#4338CA" />
                  </View>
                  <Text class="text-[14px] leading-[20px] font-normal text-muted-foreground">
                    →
                  </Text>
                </View>
                <View class="gap-0.5">
                  <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
                    实时预览
                  </Text>
                  <Text
                    class="text-[12px] leading-[16px] font-normal text-muted-foreground"
                    style={{ numberOfLines: 1 }}
                  >
                    画面监控与运行日志
                  </Text>
                </View>
              </Button>
            </View>
          </View>
        </View>
      </Scroll>

      {/* 首页右侧看板卡面点击放大预览（就地弹出，点遮罩或关闭即返回） */}
      <Dialog
        testID="home-favorite-preview-dialog"
        open={favPreviewVisible()}
        role="dialog"
        animation="fade"
        accessibilityLabel="看板卡面大图"
        accessibilityDescription="放大查看首页右侧的看板卡面。"
        onOpenChange={(e) => {
          if (!e.open) favPreviewOpen.set(false);
        }}
        backdropClass="bg-black/45 transition-opacity duration-150 ease-out"
        class="m-auto max-w-[92%] max-h-[92%] bg-card border border-border rounded-[12px] shadow-2xl overflow-hidden"
      >
        <If when={favPreviewVisible()}>
          {(() => {
            const fav = () => homeFavoriteCard()!;
            const src = () => favCardUrl(fav());
            return (
              <View class="relative overflow-hidden">
                <View
                  class="absolute opacity-60 dark:opacity-50"
                  style={{
                    left: -28,
                    right: -28,
                    top: -28,
                    bottom: -28,
                    pointerEvents: "none",
                  }}
                >
                  <Image
                    src={src()}
                    class="w-full h-full"
                    style={{ objectFit: "cover", objectPosition: "50% 45%" }}
                    blurRadius={28}
                    fadeDuration={0}
                  />
                </View>
                <View
                  class="absolute inset-0 bg-white/70 dark:bg-[#14171D]/72"
                  style={{ pointerEvents: "none" }}
                />

                <View class="relative p-3 gap-2.5 items-center">
                  <View
                    class="rounded-[10px] overflow-hidden border border-white/60 dark:border-white/20 shadow-lg bg-black/[0.04]"
                    style={{ width: favPreviewWidth(), height: favPreviewHeight() }}
                  >
                    <Image
                      src={src()}
                      class="w-full h-full"
                      style={{ objectFit: "contain", objectPosition: "50% 50%" }}
                      fadeDuration={0}
                    />
                  </View>

                  <View
                    class="flex-row items-center justify-between gap-2 px-0.5"
                    style={{ width: favPreviewWidth() }}
                  >
                    <Text
                      class="text-[13px] leading-[18px] font-semibold text-foreground flex-1 min-w-0"
                      style={{ numberOfLines: 1 }}
                    >
                      {fav().name || fav().id}
                    </Text>
                    <ActionButton
                      testID="home-favorite-preview-close-btn"
                      label="✕"
                      size="xs"
                      variant="ghost"
                      onPress={() => favPreviewOpen.set(false)}
                    />
                  </View>
                </View>
              </View>
            );
          })()}
        </If>
      </Dialog>
    </View>
  );
}
