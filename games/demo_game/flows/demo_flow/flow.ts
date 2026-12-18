import type { FlowContext } from "../../types/fgo";

// 最小第二游戏包示例（TSX-only，不写 Zig）：验证 Core 热载其他游戏包流程/模板。
export default {
  async run(ctx: FlowContext) {
    ctx.log("info", "demo_game flow start (runId=" + ctx.runId + ")");
    const f = await ctx.refresh();
    ctx.log("info", "demo_game frame " + f.width + "x" + f.height);
    const hit = await ctx.match("demo/marker");
    ctx.log("info", "demo_game marker=" + (hit ? hit.name : "null"));
    ctx.log("info", "demo_game flow done");
  },
};