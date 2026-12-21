import type { FlowContext } from "../../types/fgo";

// Phase 0/1 冒烟流程：日志 -> 抓帧 -> 匹配（读模板 meta.json 阈值）-> 命中才点击。
export default {
  async run(ctx: FlowContext) {
    ctx.log("info", "flow spike: start (runId=" + ctx.runId + ")");
    const frame = await ctx.refresh();
    ctx.log("info", "flow spike: frame seq=" + frame.seq + " " + frame.width + "x" + frame.height);
    const hit = await ctx.match("summon/free_1", 0, { x: 400, y: 200, w: 480, h: 320 });
    if (hit) {
      ctx.log("info", "flow spike: match " + hit.name + " score=" + hit.score + " center=" + hit.x + "," + hit.y);
      await ctx.tapHit(hit);
      ctx.log("info", "flow spike: tapped");
    } else {
      ctx.log("info", "flow spike: match null");
    }
    await ctx.sleep(100);
    ctx.log("info", "flow spike: done");
  },
};
