import { expect, open, test } from "nsh/test";

test("renders light desktop workbench with Home portal by default without monitor pane", async () => {
  const app = await open("./App.tsx");
  await app.setViewport(740, 615);

  const texts = app.texts();
  expect(texts).toContain("automation");
  expect(texts).toContain("Mock");
  expect(texts).toContain("首页");
  expect(texts).toContain("CHALDEA PORTAL");
  expect(texts).toContain("藤丸立香");
  expect(texts).toContain("Lv.162");
  expect(texts).toContain("当前体力 AP");
  expect(texts).toContain("快捷启动台");
  expect(texts).toContain("战斗相关");
  expect(texts).toContain("日常行为");
  expect(texts).toContain("基础流程");
  expect(texts).toContain("其他");
  expect(texts).toContain("设置");
  // 首页不展示右侧预览窗口和日志，需查看时切换至实时预览或任务页。
  expect(app.shows("id:home-overview")).toBe(true);
  expect(app.shows("id:monitor-pane")).toBe(false);
  expect(app.shows("id:nav-home-btn")).toBe(true);
  // 点击一级「常用」默认打开其中第一项（实时预览），直接进入独立监控视图。
  await app.press("id:nav-pinned-btn");
  expect(app.shows("id:monitor-pane")).toBe(true);
  expect(app.shows("id:task-workbench")).toBe(false);
  expect(app.texts()).toContain("实时预览");
  expect(app.texts()).toContain("采样间隔(ms)");
  await app.press("id:nav-home-btn");
  expect(app.shows("id:home-overview")).toBe(true);
  // 默认仅展开「常用」，其余分组默认折叠。
  expect(app.shows("id:pin-task-item-farm")).toBe(true);
  expect(app.shows("id:task-item-flow:mail")).toBe(false);
  expect(app.shows("id:task-item-close-game")).toBe(false);

  // UID 显示切换、编辑单账号御主资料弹窗居中及保存。
  expect(app.texts()).toContain("100 *** 100");
  await app.press("id:toggle-uid-mask-btn");
  expect(app.texts()).toContain("100,100,100,100");

  await app.press("id:edit-profile-btn");
  expect(app.texts()).toContain("编辑御主资料");
  const panel = app.layout("id:profile-dialog-panel");
  expect(panel).not.toBeNull();
  if (panel) {
    const rightGap = 740 - (panel.x + panel.width);
    const bottomGap = 615 - (panel.y + panel.height);
    expect(Math.abs(panel.x - rightGap)).toBeLessThanOrEqual(4);
    expect(Math.abs(panel.y - bottomGap)).toBeLessThanOrEqual(4);
  }
  await app.clear("id:profile-master-input");
  await app.type("id:profile-master-input", "玛修·基列莱特");
  await app.press("id:save-profile-btn");
  expect(app.texts()).toContain("玛修·基列莱特");

  // 点击快捷入口切到「实时预览」后直接展示完整画面与日志，切回首页后隐藏。
  await app.press("id:home-goto-preview-btn");
  expect(app.shows("id:monitor-pane")).toBe(true);
  expect(app.shows("id:task-workbench")).toBe(false);
  expect(app.texts()).toContain("游戏画面");
  expect(app.texts()).toContain("帧#1");
  await app.press("id:nav-home-btn");
  expect(app.shows("id:home-overview")).toBe(true);
  expect(app.shows("id:monitor-pane")).toBe(false);
});

test("filters tasks, switches task, and executes mock farm + preview + stop", async () => {
  const app = await open("./App.tsx");
  await app.setViewport(740, 615);

  // 展开「战斗相关」：native farm 与 TS flow:farm 均在任务目录中。
  await app.press("折叠或展开 战斗相关");
  expect(app.shows("id:task-item-farm")).toBe(true);
  expect(app.shows("id:task-item-flow:farm")).toBe(true);

  // 展开「日常行为」后打开 flow:mail，查看 flow.json 元数据生成的选项分组。
  await app.press("折叠或展开 日常行为");
  await app.press("id:task-item-flow:mail");
  expect(app.shows("id:task-workbench")).toBe(true);
  expect(app.shows("id:monitor-pane")).toBe(false);
  expect(app.shows("id:task-status-bar")).toBe(true);
  expect(app.texts()).toContain("整理礼物盒");
  expect(app.texts()).toContain("整理模式");
  expect(app.texts()).toContain("▶ 开始执行");

  // 点击底部状态条切到「画面与日志」，抓一帧验证预览 seq 递增与日志输出。
  await app.press("id:task-status-bar");
  expect(app.shows("id:monitor-pane")).toBe(true);
  await app.press("id:capture-frame-btn");
  expect(app.texts()).toContain("帧#2");
  expect(app.texts().join("\n")).toContain("已抓帧刷新预览（seq=2）");

  // 切回任务配置 Tab 后选择自动刷本，启动 mock 运行后自动切到「运行监控」并展示进度概览与场次。
  await app.press("id:tab-task-config");
  await app.press("id:task-item-farm");
  await app.press("id:start-task-btn");
  expect(app.shows("id:run-status-panel")).toBe(true);
  expect(app.texts()).toContain("进度 / 连续场次");
  expect(app.texts()).toContain("运行耗时");
  expect(app.texts().join("\n")).toContain("开始任务 自动刷本");
  expect(app.texts().join("\n")).toContain("farm 启动");
  await app.wait(950);
  expect(app.texts().join("\n")).toContain("助战筛选");
  await app.press("id:monitor-stop-task-btn");
  expect(app.texts().join("\n")).toContain("自动刷本 结束");
});

test("switches devices via popover and handles unauthorized device", async () => {
  const app = await open("./App.tsx");
  await app.setViewport(740, 615);

  await app.press("id:home-goto-preview-btn");
  await app.press("id:device-popover-trigger");
  expect(app.texts()).toContain("可用设备");
  await app.press("连接设备 emulator-5554");
  expect(app.texts().join("\n")).toContain("unauthorized");

  await app.press("连接设备 127.0.0.1:7555");
  expect(app.texts().join("\n")).toContain("已连接设备 127.0.0.1:7555");
});

test("prompts AlertDialog on destructive task and switches settings theme", async () => {
  const app = await open("./App.tsx");
  await app.setViewport(740, 615);

  // 展开「基础流程」后点 close-game 触发二次确认 AlertDialog，点取消不启动。
  app.onDialog(() => "取消");
  await app.press("折叠或展开 基础流程");
  await app.press("id:task-item-close-game");
  await app.press("id:start-task-btn");
  expect(app.dialogs().length).toBe(1);
  expect(app.texts().join("\n")).toContain("已取消启动「关闭游戏」");

  // 点击导航栏底部设置进入设置页（非弹框），校验外观选项与维护工具。
  await app.press("id:open-settings-btn");
  expect(app.shows("id:settings-page")).toBe(true);
  expect(app.texts()).toContain("工作台设置");
  expect(app.texts().join("\n")).toContain("浅色模式（推荐）");
  expect(app.shows("id:quick-screenshot-btn")).toBe(true);
  expect(app.shows("id:quick-reload-btn")).toBe(true);
  await app.press("id:theme-dark-btn");
  await app.press("id:theme-light-btn");
  await app.press("id:nav-home-btn");
  expect(app.shows("id:settings-page")).toBe(false);
  expect(app.shows("id:home-overview")).toBe(true);
});

test("collapses sidebar and stacks panes on narrow window", async () => {
  const app = await open("./App.tsx");
  await app.setViewport(540, 615);

  expect(app.shows("id:task-sidebar")).toBe(false);
  expect(app.shows("id:titlebar-task-select")).toBe(true);
  expect(app.shows("id:home-overview")).toBe(true);
  expect(app.texts()).not.toContain("运行监控");

  await app.press("id:home-goto-farm-btn");
  expect(app.texts()).toContain("任务配置");
  expect(app.texts()).toContain("运行监控");
  expect(app.shows("id:task-status-bar")).toBe(true);

  // 拉宽至 >= 960px 时自动展开三栏并排。
  await app.setViewport(1000, 615);
  expect(app.shows("id:task-sidebar")).toBe(true);
  expect(app.shows("id:task-workbench")).toBe(true);
  expect(app.shows("id:monitor-pane")).toBe(true);
  expect(app.shows("id:task-status-bar")).toBe(false);
});

test("renders flow task metadata/options and scheduler task picker from task catalog", async () => {
  const app = await open("./App.tsx");
  await app.setViewport(740, 615);

  // 骨架流程展示阶段徽标、说明、hint 与选项分组/说明 tooltip 数据。
  await app.press("折叠或展开 日常行为");
  await app.press("id:task-item-flow:prism_shop");
  expect(app.texts()).toContain("魔力棱镜商店白名单");
  expect(app.texts()).toContain("仅规划不购买");
  expect(app.texts()).toContain("兑换物品与数量");

  // 设置页中的排程改为任务目录下拉，并展示所选任务说明。
  await app.press("id:open-settings-btn");
  expect(app.shows("id:settings-page")).toBe(true);
  expect(app.texts()).toContain("选择任务");
  expect(app.texts()).toContain("任务选项");
  await app.press("id:nav-home-btn");
  expect(app.shows("id:settings-page")).toBe(false);
});
