import type { FlowContext, FlowModule } from "../../types/fgo";
import { runLogin } from "../_shared/login";
import { asInt, asStr } from "../_shared/opts";

const flow: FlowModule = {
  run(ctx: FlowContext): void {
    const ok = runLogin(ctx, {
      pkg: asStr(ctx.options.pkg, "com.bilibili.fatego"),
      timeoutMs: asInt(ctx.options.timeout_ms, 150_000),
    });
    if (!ok) {
      ctx.fail("登录超时或未抵达主界面");
    }
  },
};

export default flow;
