import {
  Canvas,
  createMotion,
  Scroll,
  signal,
  Text,
  View,
  windowSize,
  type CanvasRenderingContext2D,
} from "nsh";
import { Button } from "nsh/base";
import { SERVER_CHOICES, type AccountProfile } from "../mockData";
import {
  accountProfile,
  backendBaseUrl,
  backendMode,
  catalogOwned,
  copyUidToClipboard,
  currentDevice,
  devicePopoverOpen,
  isRunning,
  lastTaskSummary,
  probeAp,
  profileDialogOpen,
  selectTask,
  status,
  stopTask,
  taskOptsMap,
  todayRuns,
  uidMasked,
  updateAccountProfile,
} from "../store";
import {
  ActionButton,
  CenteredDialog,
  FieldInput,
  SelectBox,
  StatusBadge,
} from "./ui";

function maskUid(uid: string): string {
  const s = uid.trim();
  if (!s) return "未填写";
  if (s.length <= 6) return "***";
  return `${s.slice(0, 3)} *** ${s.slice(-3)}`;
}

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
  if (diff <= 0) return "体力已满 · 建议清本";
  const totalMin = diff * 5;
  const h = Math.floor(totalMin / 60);
  const m = totalMin % 60;
  if (h <= 0) return `距回满约 ${m} 分钟`;
  if (m === 0) return `距回满约 ${h} 小时`;
  return `距回满约 ${h}h ${m}m`;
}

/** 顶部御主徽章（硬件矢量绘制，高 DPI 锐利）。 */
function ChaldeaEmblem() {
  return (
    <Canvas
      style={{ width: 38, height: 38 }}
      draw={(cx: CanvasRenderingContext2D) => {
        const g = cx.createLinearGradient(0, 0, 38, 38);
        g.addColorStop(0, "#0067C0");
        g.addColorStop(1, "#38BDF8");
        cx.fillStyle = g;
        cx.beginPath();
        cx.arc(19, 19, 18, 0, Math.PI * 2);
        cx.fill();

        cx.strokeStyle = "rgba(255,255,255,0.45)";
        cx.lineWidth = 1.1;
        cx.beginPath();
        cx.arc(19, 19, 13.5, 0, Math.PI * 2);
        cx.stroke();

        cx.strokeStyle = "#FFFFFF";
        cx.lineWidth = 1.5;
        cx.lineJoin = "round";
        cx.beginPath();
        cx.moveTo(19, 8.5);
        cx.lineTo(24.5, 19);
        cx.lineTo(19, 29.5);
        cx.lineTo(13.5, 19);
        cx.closePath();
        cx.stroke();

        cx.fillStyle = "#FFFFFF";
        cx.beginPath();
        cx.arc(19, 19, 2.2, 0, Math.PI * 2);
        cx.fill();
      }}
    />
  );
}

/** Hero 卡片右侧轻天体星环纹样。 */
function HeroAstrolabe() {
  return (
    <Canvas
      style={{ width: 92, height: 58 }}
      draw={(cx: CanvasRenderingContext2D) => {
        cx.strokeStyle = "rgba(0, 103, 192, 0.16)";
        cx.lineWidth = 1.2;
        cx.beginPath();
        cx.ellipse(54, 29, 34, 15, -0.28, 0, Math.PI * 2);
        cx.stroke();

        cx.strokeStyle = "rgba(14, 165, 233, 0.22)";
        cx.lineWidth = 1.0;
        cx.beginPath();
        cx.arc(54, 29, 22, 0, Math.PI * 2);
        cx.stroke();

        cx.strokeStyle = "rgba(0, 103, 192, 0.12)";
        cx.setLineDash([3, 3]);
        cx.beginPath();
        cx.arc(54, 29, 28, -0.4, 2.7);
        cx.stroke();
        cx.setLineDash([]);

        cx.fillStyle = "#0EA5E9";
        cx.beginPath();
        cx.arc(23, 39, 2.2, 0, Math.PI * 2);
        cx.fill();

        cx.fillStyle = "#0067C0";
        cx.beginPath();
        cx.arc(82, 18, 2.0, 0, Math.PI * 2);
        cx.fill();
      }}
    />
  );
}

/** AP 环形仪表盘。 */
function ApRingGauge(props: { ratio: number }) {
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
          class="text-[12.5px] font-medium text-foreground"
          style={{ fontVariant: ["tabular-nums"] }}
        >
          {pct()}%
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

function ProfileEditDialog(props: {
  draft: () => AccountProfile;
  setField: <K extends keyof AccountProfile>(key: K, val: AccountProfile[K]) => void;
  onSave: () => void;
}) {
  return (
    <CenteredDialog
      testID="profile-dialog"
      panelTestID="profile-dialog-panel"
      backdropTestID="profile-backdrop"
      open={profileDialogOpen()}
      accessibilityLabel="编辑账号资料"
      onOpenChange={(e) => profileDialogOpen.set(e.open)}
    >
      <View class="px-4 py-2.5 border-b border-border flex-row items-center justify-between">
        <View class="flex-row items-center gap-2">
          <Text class="text-[15px] font-medium text-foreground">
            编辑御主资料
          </Text>
          <StatusBadge text="本地保存" tone="neutral" />
        </View>
        <ActionButton
          label="关闭"
          size="xs"
          variant="ghost"
          onPress={() => profileDialogOpen.set(false)}
        />
      </View>

      <View class="p-3.5 gap-2.5">
        <View class="flex-row gap-2">
          <View class="flex-1 gap-1">
            <Text class="text-[12px] font-normal text-foreground">御主名称</Text>
            <FieldInput
              testID="profile-master-input"
              accessibilityLabel="御主名称"
              value={props.draft().masterName}
              placeholder="藤丸立香"
              onChange={(v) => props.setField("masterName", v)}
            />
          </View>
          <View class="w-[88px] gap-1">
            <Text class="text-[12px] font-normal text-foreground">等级</Text>
            <FieldInput
              testID="profile-level-input"
              accessibilityLabel="御主等级"
              numeric
              value={props.draft().level}
              placeholder="162"
              onChange={(v) => props.setField("level", v)}
            />
          </View>
        </View>

        <View class="flex-row gap-2">
          <View class="w-[152px] gap-1">
            <Text class="text-[12px] font-normal text-foreground">区服</Text>
            <SelectBox
              testID="profile-server-select"
              accessibilityLabel="区服"
              items={SERVER_CHOICES}
              value={props.draft().server}
              onChange={(v) => props.setField("server", v)}
            />
          </View>
          <View class="flex-1 gap-1">
            <Text class="text-[12px] font-normal text-foreground">UID / 好友码</Text>
            <FieldInput
              testID="profile-uid-input"
              accessibilityLabel="UID 好友码"
              value={props.draft().uid}
              placeholder="100,100,100,100"
              onChange={(v) => props.setField("uid", v)}
            />
          </View>
        </View>

        <View class="gap-1">
          <Text class="text-[12px] font-normal text-foreground">游戏包名（登录 / 关闭游戏使用）</Text>
          <FieldInput
            testID="profile-pkg-input"
            accessibilityLabel="游戏包名"
            value={props.draft().pkg}
            placeholder="com.bilibili.fatego"
            onChange={(v) => props.setField("pkg", v)}
          />
        </View>

        <View class="flex-row gap-2">
          <View class="flex-1 gap-1">
            <Text class="text-[12px] font-normal text-foreground">当前体力 AP</Text>
            <FieldInput
              numeric
              value={props.draft().apCurrent}
              placeholder="134"
              onChange={(v) => props.setField("apCurrent", v)}
            />
          </View>
          <View class="flex-1 gap-1">
            <Text class="text-[12px] font-normal text-foreground">体力上限</Text>
            <FieldInput
              numeric
              value={props.draft().apMax}
              placeholder="144"
              onChange={(v) => props.setField("apMax", v)}
            />
          </View>
          <View class="flex-1 gap-1">
            <Text class="text-[12px] font-normal text-foreground">从者库数</Text>
            <FieldInput
              numeric
              value={props.draft().servantCount}
              placeholder="148"
              onChange={(v) => props.setField("servantCount", v)}
            />
          </View>
        </View>

        <View class="flex-row gap-2">
          <View class="flex-1 gap-1">
            <Text class="text-[12px] font-normal text-foreground">金苹果</Text>
            <FieldInput
              numeric
              value={props.draft().applesGold}
              onChange={(v) => props.setField("applesGold", v)}
            />
          </View>
          <View class="flex-1 gap-1">
            <Text class="text-[12px] font-normal text-foreground">银苹果</Text>
            <FieldInput
              numeric
              value={props.draft().applesSilver}
              onChange={(v) => props.setField("applesSilver", v)}
            />
          </View>
          <View class="flex-1 gap-1">
            <Text class="text-[12px] font-normal text-foreground">铜苹果</Text>
            <FieldInput
              numeric
              value={props.draft().applesBronze}
              onChange={(v) => props.setField("applesBronze", v)}
            />
          </View>
          <View class="flex-1 gap-1">
            <Text class="text-[12px] font-normal text-foreground">青苹果</Text>
            <FieldInput
              numeric
              value={props.draft().applesBlue}
              onChange={(v) => props.setField("applesBlue", v)}
            />
          </View>
        </View>

        <View class="gap-1">
          <Text class="text-[12px] font-normal text-foreground">账号备注</Text>
          <FieldInput
            value={props.draft().note}
            placeholder="例如：周回 / 活动自用"
            onChange={(v) => props.setField("note", v)}
          />
        </View>

        <View class="flex-row items-center justify-end gap-2 pt-2 border-t border-border">
          <ActionButton
            label="取消"
            size="sm"
            variant="ghost"
            onPress={() => profileDialogOpen.set(false)}
          />
          <ActionButton
            testID="save-profile-btn"
            label="保存资料"
            size="sm"
            variant="primary"
            onPress={props.onSave}
          />
        </View>
      </View>
    </CenteredDialog>
  );
}

export function HomeOverview() {
  const profile = () => accountProfile();
  const draft = signal<AccountProfile>({ ...accountProfile() });
  const narrow = () => (windowSize().width || 740) < 560;

  const contentMotion = createMotion({ enter: "fadeIn", duration: 180 });

  const openEdit = () => {
    draft.set({ ...accountProfile() });
    profileDialogOpen.set(true);
  };

  const setDraftField = <K extends keyof AccountProfile>(key: K, val: AccountProfile[K]) => {
    draft.update((prev) => ({ ...prev, [key]: val }));
  };

  const saveEdit = () => {
    const d = draft();
    updateAccountProfile({
      ...d,
      masterName: d.masterName.trim() || "藤丸立香",
      level: d.level.trim() || "1",
      uid: d.uid.trim(),
      pkg: d.pkg.trim() || "com.bilibili.fatego",
    });
    profileDialogOpen.set(false);
  };

  const gameState = () => status().game?.state ?? {};
  const realAp = () => {
    const s = gameState();
    const c = s.ap_current ?? -1;
    return c >= 0 ? { cur: c, max: s.ap_max ?? -1 } : null;
  };
  const curAp = () => realAp()?.cur ?? Math.max(0, Number(profile().apCurrent) || 0);
  const ownedInfo = () => (backendMode() === "real" ? catalogOwned() : null);
  const servantDisplay = () => {
    const o = ownedInfo();
    return o ? String(o.owned) : profile().servantCount;
  };
  const fruitDisplay = (realVal: number | undefined, manual: string) => {
    const v = realVal ?? -1;
    return v >= 0 ? String(v) : manual;
  };
  const maxAp = () => {
    const r = realAp();
    return r && r.max > 0 ? r.max : Math.max(1, Number(profile().apMax) || 144);
  };
  const apRatio = () => Math.min(100, Math.round((curAp() / maxAp()) * 100));

  const farmSummary = () => {
    const map = taskOptsMap();
    const opts = map.farm ?? map["flow:farm"] ?? {};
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
      <Scroll scrollbar={false} class="flex-1" contentClass="p-3.5 gap-2.5">
        <View style={contentMotion.style} class="gap-2.5">
          {/* 后台若正在运行任务，顶部保留一条轻量运行条以便跳转或急停 */}
          <If when={isRunning()}>
            <View class="px-3 py-2 rounded-[9px] bg-[#EBF3FC] border border-[#CFE4F9] flex-row items-center justify-between gap-2">
              <Text
                class="text-[12px] font-medium text-[#005A9E] flex-1"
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

          {/* 1. 门户 Hero 主视觉名片 */}
          <View class="rounded-[8px] p-3.5 bg-white/62 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08] gap-3">
            <View class="flex-row items-start justify-between gap-2">
              <View class="flex-1 min-w-0 gap-1.5">
                <View class="flex-row flex-wrap items-center gap-1.5">
                  <View class="px-1.5 py-0.5 rounded-[4px] bg-[#0067C0]/[0.1] dark:bg-[#1E3A5F]">
                    <Text class="text-[10px] font-medium text-[#005A9E] dark:text-[#93C5FD]">
                      CHALDEA PORTAL
                    </Text>
                  </View>
                  <StatusBadge text={profile().server} tone="info" />
                  <StatusBadge text="单账号" tone="neutral" />
                </View>

                <View class="flex-row items-center gap-2.5 pt-0.5">
                  <ChaldeaEmblem />
                  <View class="flex-1 min-w-0 gap-0.5">
                    <View class="flex-row items-center gap-2">
                      <Text
                        testID="home-master-name"
                        class="text-[19px] font-medium text-foreground leading-[1.2]"
                        style={{ numberOfLines: 1 }}
                      >
                        {profile().masterName}
                      </Text>
                      <View class="px-2 py-0.5 rounded-full bg-black/[0.05] dark:bg-white/[0.1]">
                        <Text
                          class="text-[11px] font-normal text-foreground/80 dark:text-[#93C5FD]"
                          style={{ fontVariant: ["tabular-nums"] }}
                        >
                          Lv.{(gameState().master_level ?? -1) >= 0 ? gameState().master_level : profile().level}
                        </Text>
                      </View>
                    </View>
                    <If when={Boolean(profile().note.trim())}>
                      <Text
                        class="text-[11.5px] font-normal text-muted-foreground"
                        style={{ numberOfLines: 1 }}
                      >
                        {profile().note}
                      </Text>
                    </If>
                  </View>
                </View>
              </View>

              <View class="items-end gap-1.5 shrink-0">
                <HeroAstrolabe />
                <ActionButton
                  testID="edit-profile-btn"
                  label="编辑资料"
                  size="xs"
                  variant="secondary"
                  onPress={openEdit}
                />
              </View>
            </View>

            {/* 底部轻量元信息条 */}
            <View class="pt-2 border-t border-black/[0.06] dark:border-white/[0.08] flex-row flex-wrap items-center justify-between gap-2">
              <View class="flex-row items-center gap-1.5">
                <Text class="text-[11.5px] font-normal text-muted-foreground">
                  UID
                </Text>
                <Text
                  testID="home-uid-value"
                  class="text-[12px] font-normal text-foreground"
                  style={{ fontVariant: ["tabular-nums"] }}
                >
                  {uidMasked() ? maskUid(profile().uid) : profile().uid || "未填写"}
                </Text>
                <ActionButton
                  testID="toggle-uid-mask-btn"
                  label={uidMasked() ? "显示" : "隐藏"}
                  size="xs"
                  variant="ghost"
                  onPress={() => uidMasked.update((v) => !v)}
                />
                <ActionButton
                  testID="copy-uid-btn"
                  label="复制"
                  size="xs"
                  variant="ghost"
                  onPress={() => void copyUidToClipboard()}
                />
              </View>

              <Text
                class="text-[11.5px] font-normal text-muted-foreground"
                style={{ numberOfLines: 1 }}
              >
                包名 {profile().pkg}
              </Text>
            </View>
          </View>

          {/* 2. Bento 核心双卡：AP 环形仪表 + 运行环境 */}
          <View class={`${narrow() ? "flex-col" : "flex-row"} gap-2.5`}>
            {/* AP 体力环形仪表卡 */}
            <View class="flex-[1.2] rounded-[8px] bg-white/68 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08] p-3 flex-row items-center gap-3">
              <ApRingGauge ratio={apRatio()} />
              <View class="flex-1 min-w-0 gap-1">
                <View class="flex-row items-center justify-between">
                  <Text class="text-[11.5px] font-normal text-muted-foreground">
                    当前体力 AP
                  </Text>
                  <View class="flex-row items-center gap-1">
                    <If when={realAp()}>
                      <Text class="text-[10.5px] font-normal text-muted-foreground">
                        实时
                      </Text>
                    </If>
                    <If when={!realAp() && backendMode() === "real"}>
                      <Text class="text-[10.5px] font-normal text-muted-foreground">
                        手动资料
                      </Text>
                    </If>
                    <If when={backendMode() === "real"}>
                      <Button
                        accessibilityLabel="刷新体力与等级"
                        onPress={() => probeAp()}
                        class="px-1 py-0.5 rounded-[4px] hover:bg-black/[0.04] transition-colors"
                      >
                        <Text class="text-[10.5px] font-normal text-primary">刷新</Text>
                      </Button>
                    </If>
                  </View>
                </View>
                <View class="flex-row items-baseline gap-1">
                  <Text
                    class="text-[22px] font-medium text-foreground leading-[1.1]"
                    style={{ fontVariant: ["tabular-nums"] }}
                  >
                    {curAp()}
                  </Text>
                  <Text
                    class="text-[12px] font-normal text-muted-foreground"
                    style={{ fontVariant: ["tabular-nums"] }}
                  >
                    / {maxAp()}
                  </Text>
                </View>
                <Text class="text-[11px] font-normal text-primary dark:text-[#93C5FD]">
                  {formatApEta(curAp(), maxAp())}
                </Text>
              </View>
            </View>

            {/* 连接设备与后端状态卡 */}
            <View class="flex-1 rounded-[8px] bg-white/68 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08] p-3 justify-between gap-2">
              <View class="flex-row items-center justify-between gap-2">
                <Text class="text-[11.5px] font-normal text-muted-foreground">
                  设备通道
                </Text>
                <StatusBadge text={devBadge().text} tone={devBadge().tone} />
              </View>

              <View class="gap-0.5">
                <Text
                  class="text-[14px] font-medium text-foreground"
                  style={{ numberOfLines: 1 }}
                >
                  {currentDevice()?.name || "未连接设备"}
                </Text>
                <Text
                  class="text-[11.5px] font-normal text-muted-foreground"
                  style={{ numberOfLines: 1 }}
                >
                  {currentDevice()?.serial ?? "-"} ·{" "}
                  {currentDevice()?.kind === "mumu" ? "MuMu 高速" : "ADB"}
                </Text>
              </View>

              <View class="flex-row items-center justify-between gap-1 pt-0.5">
                <Text
                  class="text-[11px] font-normal text-muted-foreground flex-1"
                  style={{ numberOfLines: 1, fontVariant: ["tabular-nums"] }}
                >
                  {backendBaseUrl().replace(/^https?:\/\//, "")}
                </Text>
                <Button
                  accessibilityLabel="切换设备"
                  onPress={() => devicePopoverOpen.set(true)}
                  class="px-1.5 py-0.5 rounded-[5px] hover:bg-black/[0.04] transition-colors"
                >
                  <Text class="text-[11.5px] font-normal text-primary">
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
                <Text class="text-[11.5px] font-normal text-muted-foreground">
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
                <Text class="text-[11.5px] font-normal text-muted-foreground">
                  从者灵基
                </Text>
                <Button
                  testID="home-goto-scan-btn"
                  accessibilityLabel="前往全面盘点"
                  onPress={() => selectTask("flow:bag_scan")}
                  class="px-1 py-0.5 rounded-[4px] hover:bg-black/[0.04] transition-colors"
                >
                  <Text class="text-[11px] font-normal text-primary">
                    扫描 ›
                  </Text>
                </Button>
              </View>
              <View class="flex-row items-baseline gap-1">
                <Text
                  class="text-[21px] font-medium text-foreground leading-[1.1]"
                  style={{ fontVariant: ["tabular-nums"] }}
                >
                  {servantDisplay()}
                </Text>
                <Text class="text-[11.5px] font-normal text-muted-foreground">
                  骑
                </Text>
              </View>
              <Text class="text-[11px] font-normal text-muted-foreground">
                {ownedInfo() ? `图鉴已拥有 · 共 ${ownedInfo()?.total} 骑` : "已收录图鉴档案"}
              </Text>
            </View>

            {/* 今日运行 */}
            <View class="flex-1 rounded-[8px] bg-white/68 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08] p-3 justify-between gap-1.5">
              <View class="flex-row items-center justify-between gap-1">
                <Text class="text-[11.5px] font-normal text-muted-foreground">
                  今日挂机
                </Text>
              </View>
              <View class="flex-row items-baseline gap-1">
                <Text
                  class="text-[21px] font-medium text-foreground leading-[1.1]"
                  style={{ fontVariant: ["tabular-nums"] }}
                >
                  {todayRuns()}
                </Text>
                <Text class="text-[11.5px] font-normal text-muted-foreground">
                  场
                </Text>
              </View>
              <Text
                class="text-[11px] font-normal text-muted-foreground"
                style={{ numberOfLines: 1 }}
              >
                {lastTaskSummary()}
              </Text>
            </View>
          </View>

          {/* 4. 门户快捷启动台（统一 Fluent 2 中性半透卡片，仅图标徽章轻点缀） */}
          <View class="gap-2 pt-0.5">
            <View class="flex-row items-center justify-between px-0.5">
              <Text class="text-[12px] font-medium text-foreground">
                快捷启动台
              </Text>
              <Text class="text-[11px] font-normal text-muted-foreground">
                点击直达
              </Text>
            </View>

            <View class={`${narrow() ? "flex-col" : "flex-row"} gap-2.5`}>
              <Button
                testID="home-goto-farm-btn"
                accessibilityLabel="前往自动刷本"
                onPress={() => selectTask("farm")}
                class="flex-1 rounded-[8px] p-3 bg-white/68 hover:bg-white/90 dark:bg-white/[0.055] dark:hover:bg-white/[0.09] border border-black/[0.06] hover:border-black/[0.1] dark:border-white/[0.08] transition-all duration-150 ease-out active:scale-[0.985] gap-2"
              >
                <View class="flex-row items-center justify-between">
                  <View class="w-7 h-7 rounded-[6px] bg-[#0067C0]/[0.1] dark:bg-[#1E3A5F] items-center justify-center">
                    <PortalGlyph kind="farm" tint="#0067C0" />
                  </View>
                  <Text class="text-[12px] font-normal text-muted-foreground">
                    →
                  </Text>
                </View>
                <View class="gap-0.5">
                  <Text class="text-[13px] font-medium text-foreground">
                    自动刷本
                  </Text>
                  <Text
                    class="text-[11px] font-normal text-muted-foreground"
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
                  <Text class="text-[12px] font-normal text-muted-foreground">
                    →
                  </Text>
                </View>
                <View class="gap-0.5">
                  <Text class="text-[13px] font-medium text-foreground">
                    一键日常
                  </Text>
                  <Text
                    class="text-[11px] font-normal text-muted-foreground"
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
                  <Text class="text-[12px] font-normal text-muted-foreground">
                    →
                  </Text>
                </View>
                <View class="gap-0.5">
                  <Text class="text-[13px] font-medium text-foreground">
                    实时预览
                  </Text>
                  <Text
                    class="text-[11px] font-normal text-muted-foreground"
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

      <ProfileEditDialog
        draft={draft}
        setField={setDraftField}
        onSave={saveEdit}
      />
    </View>
  );
}
