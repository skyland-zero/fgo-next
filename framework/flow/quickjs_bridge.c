// QuickJS C ABI bridge for framework/flow/vm.zig.
// Keeps all QuickJS types/JSValue ownership rules in C; Zig talks scalar types only.

#include "quickjs.h"

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#define FLOW_BRIDGE_EXPORT __declspec(dllexport)
#else
#define FLOW_BRIDGE_EXPORT __attribute__((visibility("default")))
#endif

FLOW_BRIDGE_EXPORT uint32_t flow_bridge_abi_version(void) { return 4; }

typedef struct FlowBridgeHost {
    void *opaque;
    void (*log_fn)(void *opaque, const char *level, size_t level_len,
                   const char *msg, size_t msg_len);
    int (*sleep_fn)(void *opaque, uint64_t ms);
    int (*refresh_fn)(void *opaque, uint64_t *seq, uint32_t *w, uint32_t *h);
    int (*match_fn)(void *opaque, const char *name, size_t name_len, double threshold,
                    uint64_t *hit_id, double *score, int32_t *x, int32_t *y);
    int (*tap_hit_fn)(void *opaque, uint64_t hit_id);
    int (*cancelled_fn)(void *opaque);
    uint64_t (*now_ms_fn)(void *opaque);
    int (*run_native_fn)(void *opaque, const char *task_id, size_t task_id_len,
                         const char *args, size_t args_len);
    int (*checkpoint_fn)(void *opaque, const char *state_json, size_t state_len);
} FlowBridgeHost;

typedef struct FlowBridgeVm {
    JSRuntime *rt;
    JSContext *js;
    FlowBridgeHost host;
    uint64_t run_id;
    size_t mem_limit;
    size_t stack_limit;
    uint64_t timeout_ms;
    uint64_t start_ms;
    int interrupt_reason;
    size_t checkpoint_bytes;
    int reload_requested;
    int hook_depth;
    char err[2048];
} FlowBridgeVm;

static void set_err(FlowBridgeVm *vm, const char *msg, size_t len) {
    if (!vm) return;
    if (!msg) {
        msg = "unknown flow error";
        len = strlen(msg);
    }
    size_t n = len < sizeof(vm->err) - 1 ? len : sizeof(vm->err) - 1;
    if (n > 0) memcpy(vm->err, msg, n);
    vm->err[n] = '\0';
}

static JSValue throw_text(JSContext *ctx, const char *msg) {
    JSValue s = JS_NewStringLen(ctx, msg, strlen(msg));
    if (JS_IsException(s)) return JS_EXCEPTION;
    return JS_Throw(ctx, s);
}

static void append_err(FlowBridgeVm *vm, const char *text, size_t len) {
    size_t cur = strlen(vm->err);
    if (cur >= sizeof(vm->err) - 1 || len == 0) return;
    if (cur > 0) vm->err[cur++] = '\n';
    size_t room = sizeof(vm->err) - 1 - cur;
    size_t n = len < room ? len : room;
    if (n > 0) memcpy(vm->err + cur, text, n);
    vm->err[cur + n] = '\0';
}

static void capture_value(FlowBridgeVm *vm, JSValue exc) {
    JSContext *ctx = vm->js;
    size_t mlen = 0;
    const char *msg = JS_ToCStringLen2(ctx, &mlen, exc, false);
    if (msg) {
        set_err(vm, msg, mlen);
        JS_FreeCString(ctx, msg);
    } else {
        set_err(vm, "JS exception (unprintable)", 28);
    }
    if (JS_IsObject(exc)) {
        JSValue stack = JS_GetPropertyStr(ctx, exc, "stack");
        if (JS_IsException(stack)) {
            stack = JS_UNDEFINED;
            JSValue pending = JS_GetException(ctx);
            JS_FreeValue(ctx, pending);
        } else if (JS_IsString(stack)) {
            size_t slen = 0;
            const char *s = JS_ToCStringLen2(ctx, &slen, stack, false);
            if (s) {
                // 仅当 stack 不是重复消息时追加（QuickJS 的 stack 有时仅含帧）。
                if (slen > 0) append_err(vm, s, slen);
                JS_FreeCString(ctx, s);
            }
        }
        if (!JS_IsUndefined(stack)) JS_FreeValue(ctx, stack);
    }
    JS_FreeValue(ctx, exc);
}

static void capture_exception(FlowBridgeVm *vm) {
    JSValue exc = JS_GetException(vm->js);
    capture_value(vm, exc);
}

static int drain_jobs(FlowBridgeVm *vm) {
    FlowBridgeVm *v = vm;
    while (JS_IsJobPending(v->rt)) {
        if (v->host.cancelled_fn && v->host.cancelled_fn(v->host.opaque)) {
            if (v->interrupt_reason == 0) v->interrupt_reason = 1;
            return -1;
        }
        if (v->timeout_ms > 0 && v->host.now_ms_fn) {
            uint64_t now = v->host.now_ms_fn(v->host.opaque);
            if (now >= v->start_ms && now - v->start_ms >= v->timeout_ms) {
                if (v->interrupt_reason == 0) v->interrupt_reason = 2;
                return -1;
            }
        }
        JSContext *jctx = NULL;
        int rc = JS_ExecutePendingJob(v->rt, &jctx);
        if (rc < 0) {
            capture_exception(v);
            return -1;
        }
        if (rc == 0) break;
        if (v->reload_requested) return 1;
    }
    return 0;
}

static int interrupt_handler(JSContext *ctx, void *opaque) {
    (void)ctx;
    FlowBridgeVm *vm = (FlowBridgeVm *)opaque;
    if (!vm) return 0;
    if (vm->host.cancelled_fn && vm->host.cancelled_fn(vm->host.opaque)) {
        if (vm->interrupt_reason == 0) vm->interrupt_reason = 1;
        return 1;
    }
    if (vm->timeout_ms > 0 && vm->host.now_ms_fn) {
        uint64_t now = vm->host.now_ms_fn(vm->host.opaque);
        if (now >= vm->start_ms && now - vm->start_ms >= vm->timeout_ms) {
            if (vm->interrupt_reason == 0) vm->interrupt_reason = 2;
            return 1;
        }
    }
    return 0;
}

static bool set_prop_number(JSContext *ctx, JSValue obj, const char *name, double value) {
    return JS_SetPropertyStr(ctx, obj, name, JS_NewNumber(ctx, value)) >= 0;
}

static bool set_prop_string(JSContext *ctx, JSValue obj, const char *name,
                            const char *s, size_t len) {
    JSValue v = JS_NewStringLen(ctx, s, len);
    if (JS_IsException(v)) return false;
    return JS_SetPropertyStr(ctx, obj, name, v) >= 0;
}

static JSValue js_log(JSContext *ctx, JSValueConst this_val, int argc,
                      JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 2 || !argv) return throw_text(ctx, "ctx.log(level, message) needs two arguments");
    size_t llen = 0, mlen = 0;
    const char *lv = JS_ToCStringLen2(ctx, &llen, argv[0], false);
    if (!lv) return JS_EXCEPTION;
    const char *msg = JS_ToCStringLen2(ctx, &mlen, argv[1], false);
    if (!msg) {
        JS_FreeCString(ctx, lv);
        return JS_EXCEPTION;
    }
    if (vm->host.log_fn) vm->host.log_fn(vm->host.opaque, lv, llen, msg, mlen);
    JS_FreeCString(ctx, lv);
    JS_FreeCString(ctx, msg);
    return JS_UNDEFINED;
}

static JSValue js_sleep(JSContext *ctx, JSValueConst this_val, int argc,
                        JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.sleep(ms) needs milliseconds");
    double ms = 0;
    if (JS_ToFloat64(ctx, &ms, argv[0]) != 0) return JS_EXCEPTION;
    if (!(ms >= 0)) ms = 0;
    if (ms > 3600000.0) ms = 3600000.0;
    int ok = vm->host.sleep_fn ? vm->host.sleep_fn(vm->host.opaque, (uint64_t)ms) : 0;
    if (!ok) return throw_text(ctx, "flow cancelled");
    return JS_UNDEFINED;
}

static JSValue js_refresh(JSContext *ctx, JSValueConst this_val, int argc,
                          JSValueConst *argv, int magic) {
    (void)this_val;
    (void)argc;
    (void)argv;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    uint64_t seq = 0;
    uint32_t w = 0, h = 0;
    int rc = vm->host.refresh_fn ? vm->host.refresh_fn(vm->host.opaque, &seq, &w, &h) : -1;
    if (rc != 0) return throw_text(ctx, "refresh failed (device unavailable)");
    JSValue obj = JS_NewObject(ctx);
    if (JS_IsException(obj)) return JS_EXCEPTION;
    if (!set_prop_number(ctx, obj, "seq", (double)seq) ||
        !set_prop_number(ctx, obj, "width", (double)w) ||
        !set_prop_number(ctx, obj, "height", (double)h)) {
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    return obj;
}

static JSValue js_match(JSContext *ctx, JSValueConst this_val, int argc,
                        JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.match(name, threshold?) needs template name");
    size_t nlen = 0;
    const char *name = JS_ToCStringLen2(ctx, &nlen, argv[0], false);
    if (!name) return JS_EXCEPTION;
    double threshold = 0.0;
    if (argc >= 2 && !JS_IsUndefined(argv[1]) && !JS_IsNull(argv[1])) {
        if (JS_ToFloat64(ctx, &threshold, argv[1]) != 0) {
            JS_FreeCString(ctx, name);
            return JS_EXCEPTION;
        }
        if (!(threshold >= 0.0 && threshold <= 1.0)) {
            JS_FreeCString(ctx, name);
            return throw_text(ctx, "ctx.match threshold must be in 0..1");
        }
    }
    uint64_t hit_id = 0;
    double score = 2.0;
    int32_t x = 0, y = 0;
    int rc = vm->host.match_fn
                 ? vm->host.match_fn(vm->host.opaque, name, nlen, threshold,
                                     &hit_id, &score, &x, &y)
                 : -1;
    if (rc < 0) {
        JS_FreeCString(ctx, name);
        switch (rc) {
        case -1: return throw_text(ctx, "invalid template name");
        case -2: return throw_text(ctx, "template threshold missing or invalid; pass threshold or add .meta.json");
        case -3: return throw_text(ctx, "template unavailable or failed to load");
        case -4: return throw_text(ctx, "template store unavailable");
        case -5: return throw_text(ctx, "out of memory");
        case -6: return throw_text(ctx, "template not allowed by flow capabilities");
        default: return throw_text(ctx, "match failed");
        }
    }
    if (rc == 0) {
        JS_FreeCString(ctx, name);
        return JS_NULL;
    }
    JSValue obj = JS_NewObject(ctx);
    if (JS_IsException(obj)) {
        JS_FreeCString(ctx, name);
        return JS_EXCEPTION;
    }
    if (!set_prop_number(ctx, obj, "id", (double)hit_id) ||
        !set_prop_string(ctx, obj, "name", name, nlen) ||
        !set_prop_number(ctx, obj, "score", score) ||
        !set_prop_number(ctx, obj, "x", (double)x) ||
        !set_prop_number(ctx, obj, "y", (double)y)) {
        JS_FreeCString(ctx, name);
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    JS_FreeCString(ctx, name);
    return obj;
}

static JSValue js_tap_hit(JSContext *ctx, JSValueConst this_val, int argc,
                          JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.tapHit(hit) needs a match result object");
    JSValue id_val = JS_GetPropertyStr(ctx, argv[0], "id");
    if (JS_IsException(id_val)) return JS_EXCEPTION;
    if (JS_IsUndefined(id_val) || JS_IsNull(id_val)) {
        JS_FreeValue(ctx, id_val);
        return throw_text(ctx, "tapHit requires a hit object returned by match");
    }
    int64_t id = 0;
    int conv = JS_ToInt64(ctx, &id, id_val);
    JS_FreeValue(ctx, id_val);
    if (conv != 0) return JS_EXCEPTION;
    if (id <= 0) return throw_text(ctx, "invalid hit token");
    int rc = vm->host.tap_hit_fn ? vm->host.tap_hit_fn(vm->host.opaque, (uint64_t)id) : -2;
    if (rc == -1) return throw_text(ctx, "hit token is invalid or expired; match again before tapping");
    if (rc != 0) return throw_text(ctx, "tap failed (device unavailable)");
    return JS_UNDEFINED;
}

static JSValue js_run_native(JSContext *ctx, JSValueConst this_val, int argc,
                             JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.runNative(taskId, argsJson?) needs task id");
    size_t id_len = 0;
    const char *task_id = JS_ToCStringLen2(ctx, &id_len, argv[0], false);
    if (!task_id) return JS_EXCEPTION;
    const char *args = "{}";
    size_t args_len = 2;
    const char *allocated_args = NULL;
    if (argc >= 2 && !JS_IsUndefined(argv[1]) && !JS_IsNull(argv[1])) {
        allocated_args = JS_ToCStringLen2(ctx, &args_len, argv[1], false);
        if (!allocated_args) {
            JS_FreeCString(ctx, task_id);
            return JS_EXCEPTION;
        }
        args = allocated_args;
    }
    int rc = vm->host.run_native_fn
                 ? vm->host.run_native_fn(vm->host.opaque, task_id, id_len, args, args_len)
                 : -2;
    JS_FreeCString(ctx, task_id);
    if (allocated_args) JS_FreeCString(ctx, allocated_args);
    switch (rc) {
    case 0: return JS_UNDEFINED;
    case -1: return throw_text(ctx, "native task/op not allowed by flow capabilities");
    case -2: return throw_text(ctx, "native task unavailable");
    default: return throw_text(ctx, "native task failed");
    }
}

static JSValue js_checkpoint(JSContext *ctx, JSValueConst this_val, int argc,
                             JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.checkpoint(state) needs a JSON-serializable state");
    JSValue json = JS_JSONStringify(ctx, argv[0], JS_UNDEFINED, JS_UNDEFINED);
    if (JS_IsException(json)) return JS_EXCEPTION;
    size_t len = 0;
    const char *s = JS_ToCStringLen2(ctx, &len, json, false);
    JS_FreeValue(ctx, json);
    if (!s) return JS_EXCEPTION;
    if (len > vm->checkpoint_bytes) {
        JS_FreeCString(ctx, s);
        return throw_text(ctx, "checkpoint state too large (exceeds checkpoint_bytes)");
    }
    int rc = vm->host.checkpoint_fn ? vm->host.checkpoint_fn(vm->host.opaque, s, len) : 0;
    JS_FreeCString(ctx, s);
    if (rc == 1) {
        vm->reload_requested = 1;
        return throw_text(ctx, "flow reload requested at checkpoint");
    }
    if (rc < 0) return throw_text(ctx, "checkpoint failed");
    return JS_UNDEFINED;
}

static JSValue js_cancelled(JSContext *ctx, JSValueConst this_val, int argc,
                            JSValueConst *argv, int magic) {
    (void)this_val;
    (void)argc;
    (void)argv;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return JS_FALSE;
    int c = vm->host.cancelled_fn ? vm->host.cancelled_fn(vm->host.opaque) : 0;
    return JS_NewBool(ctx, c != 0);
}

static const char *FLOW_HELPERS_SRC =
    "(function (c) {"
    "  c.fail = function (msg) { throw new Error(String(msg)); };"
    "  c.matchAny = function (names, threshold) {"
    "    for (var i = 0; i < names.length; i++) {"
    "      var h = c.match(names[i], threshold);"
    "      if (h) return h;"
    "    }"
    "    return null;"
    "  };"
    "  c.waitFor = function (names, opts) {"
    "    opts = opts || {};"
    "    var timeout = (opts.timeout === undefined || opts.timeout === null) ? 10000 : opts.timeout;"
    "    var interval = opts.interval === undefined ? 200 : opts.interval;"
    "    var deadline = Date.now() + timeout;"
    "    for (;;) {"
    "      c.refresh();"
    "      var hit = c.matchAny(names, opts.threshold);"
    "      if (hit) return hit;"
    "      if (c.cancelled()) throw new Error('flow cancelled');"
    "      if (Date.now() >= deadline) return null;"
    "      c.sleep(interval);"
    "    }"
    "  };"
    "});";

static bool install_helpers(FlowBridgeVm *vm, JSValue obj) {
    JSContext *ctx = vm->js;
    JSValue fn = JS_Eval(ctx, FLOW_HELPERS_SRC, strlen(FLOW_HELPERS_SRC), "<flow-helpers>", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(fn)) {
        JSValue pending = JS_GetException(ctx);
        JS_FreeValue(ctx, pending);
        return false;
    }
    JSValueConst fn_args[1] = {obj};
    JSValue res = JS_Call(ctx, fn, JS_UNDEFINED, 1, fn_args);
    JS_FreeValue(ctx, fn);
    if (JS_IsException(res)) {
        JSValue pending = JS_GetException(ctx);
        JS_FreeValue(ctx, pending);
        return false;
    }
    JS_FreeValue(ctx, res);
    return true;
}

static JSValue create_ctx_object(FlowBridgeVm *vm) {
    JSContext *ctx = vm->js;
    JSValue obj = JS_NewObject(ctx);
    if (JS_IsException(obj)) return JS_EXCEPTION;
    bool ok = set_prop_number(ctx, obj, "runId", (double)vm->run_id);
#define ADD_METHOD(name, fn, len, magic)                                          \
    do {                                                                          \
        if (ok) {                                                                 \
            JSValue f = JS_NewCFunctionMagic(ctx, fn, name, len,                  \
                                             JS_CFUNC_generic_magic, magic);      \
            if (JS_IsException(f) || JS_SetPropertyStr(ctx, obj, name, f) < 0) {  \
                if (JS_IsException(f)) JS_FreeValue(ctx, f);                       \
                ok = false;                                                       \
            }                                                                     \
        }                                                                         \
    } while (0)
    ADD_METHOD("log", js_log, 2, 1);
    ADD_METHOD("sleep", js_sleep, 1, 2);
    ADD_METHOD("refresh", js_refresh, 0, 3);
    ADD_METHOD("match", js_match, 2, 4);
    ADD_METHOD("tapHit", js_tap_hit, 1, 5);
    ADD_METHOD("cancelled", js_cancelled, 0, 6);
    ADD_METHOD("runNative", js_run_native, 2, 7);
    ADD_METHOD("checkpoint", js_checkpoint, 1, 8);
#undef ADD_METHOD
    if (!ok) {
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    if (!install_helpers(vm, obj)) {
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    return obj;
}

FLOW_BRIDGE_EXPORT FlowBridgeVm *flow_bridge_vm_new(const FlowBridgeHost *host, uint64_t run_id,
                           size_t mem_limit, size_t stack_limit,
                           uint64_t timeout_ms, size_t checkpoint_bytes) {
    if (!host) return NULL;
    FlowBridgeVm *vm = (FlowBridgeVm *)calloc(1, sizeof(FlowBridgeVm));
    if (!vm) return NULL;
    vm->host = *host;
    vm->run_id = run_id;
    vm->mem_limit = mem_limit;
    vm->stack_limit = stack_limit;
    vm->timeout_ms = timeout_ms;
    vm->checkpoint_bytes = checkpoint_bytes;
    set_err(vm, "", 0);

    vm->rt = JS_NewRuntime();
    if (!vm->rt) {
        free(vm);
        return NULL;
    }
    JS_SetMemoryLimit(vm->rt, mem_limit);
    JS_SetMaxStackSize(vm->rt, stack_limit);
    JS_SetInterruptHandler(vm->rt, interrupt_handler, vm);
    vm->js = JS_NewContext(vm->rt);
    if (!vm->js) {
        JS_FreeRuntime(vm->rt);
        free(vm);
        return NULL;
    }
    JS_SetContextOpaque(vm->js, vm);
    return vm;
}

FLOW_BRIDGE_EXPORT void flow_bridge_vm_free(FlowBridgeVm *vm) {
    if (!vm) return;
    if (vm->rt) JS_SetInterruptHandler(vm->rt, NULL, NULL);
    if (vm->js) {
        JS_SetContextOpaque(vm->js, NULL);
        JS_FreeContext(vm->js);
    }
    if (vm->rt) JS_FreeRuntime(vm->rt);
    free(vm);
}

FLOW_BRIDGE_EXPORT int flow_bridge_vm_eval(FlowBridgeVm *vm, const char *source, size_t len, const char *filename) {
    if (!vm || !source) return -1;
    char *buf = (char *)malloc(len + 1);
    if (!buf) {
        set_err(vm, "out of memory", 13);
        return -1;
    }
    memcpy(buf, source, len);
    buf[len] = '\0';
    if (vm->host.now_ms_fn) vm->start_ms = vm->host.now_ms_fn(vm->host.opaque);
    vm->interrupt_reason = 0;
    JSValue v = JS_Eval(vm->js, buf, len, filename ? filename : "<flow>", JS_EVAL_TYPE_GLOBAL);
    free(buf);
    if (JS_IsException(v)) {
        capture_exception(vm);
        return -1;
    }
    JS_FreeValue(vm->js, v);
    return 0;
}

static int call_entry(FlowBridgeVm *vm, const char *entry, const char *state_json, size_t state_len) {
    JSContext *ctx = vm->js;
    vm->reload_requested = 0;
    JSValue global = JS_GetGlobalObject(ctx);
    JSValue fn = JS_GetPropertyStr(ctx, global, entry);
    if (JS_IsException(fn)) {
        JS_FreeValue(ctx, global);
        capture_exception(vm);
        return -1;
    }
    if (JS_IsUndefined(fn) || JS_IsNull(fn) || !JS_IsFunction(ctx, fn)) {
        char buf[128];
        snprintf(buf, sizeof(buf), "flow script must define function %s(ctx%s)", entry, state_json ? ", state" : "");
        set_err(vm, buf, strlen(buf));
        JS_FreeValue(ctx, fn);
        JS_FreeValue(ctx, global);
        return -2;
    }
    JSValue ctx_obj = create_ctx_object(vm);
    if (JS_IsException(ctx_obj)) {
        JS_FreeValue(ctx, fn);
        JS_FreeValue(ctx, global);
        capture_exception(vm);
        return -1;
    }
    JSValue state_val = JS_UNDEFINED;
    JSValueConst argv[2];
    int argc = 1;
    argv[0] = ctx_obj;
    if (state_json) {
        // JS_ParseJSON 要求输入以 NUL 结尾；Zig 传入的切片不保证尾部为 0。
        char *sbuf = (char *)malloc(state_len + 1);
        if (!sbuf) {
            JS_FreeValue(ctx, ctx_obj);
            JS_FreeValue(ctx, fn);
            JS_FreeValue(ctx, global);
            set_err(vm, "out of memory", 13);
            return -1;
        }
        memcpy(sbuf, state_json, state_len);
        sbuf[state_len] = '\0';
        state_val = JS_ParseJSON(ctx, sbuf, state_len, "<checkpoint>");
        free(sbuf);
        if (JS_IsException(state_val)) {
            JS_FreeValue(ctx, ctx_obj);
            JS_FreeValue(ctx, fn);
            JS_FreeValue(ctx, global);
            capture_exception(vm);
            return -1;
        }
        argv[1] = state_val;
        argc = 2;
    }
    JSValue res = JS_Call(ctx, fn, global, argc, argv);
    if (!JS_IsUndefined(state_val)) JS_FreeValue(ctx, state_val);
    JS_FreeValue(ctx, ctx_obj);
    JS_FreeValue(ctx, fn);
    JS_FreeValue(ctx, global);
    if (vm->reload_requested) {
        if (!JS_IsException(res)) JS_FreeValue(ctx, res);
        return -3;
    }
    if (JS_IsException(res)) {
        capture_exception(vm);
        return -1;
    }
    // 运行 Promise 微任务队列：async flow 的 await 续体在 job queue 中，必须显式抽干。
    int jobs_rc = drain_jobs(vm);
    if (vm->reload_requested) {
        if (!JS_IsException(res)) JS_FreeValue(ctx, res);
        return -3;
    }
    if (jobs_rc < 0) {
        if (!JS_IsException(res)) JS_FreeValue(ctx, res);
        return -1;
    }
    if (JS_IsPromise(res)) {
        JSPromiseStateEnum pstate = JS_PromiseState(ctx, res);
        if (pstate == JS_PROMISE_REJECTED) {
            JSValue reason = JS_PromiseResult(ctx, res);
            capture_value(vm, reason);
            JS_FreeValue(ctx, res);
            return -1;
        }
        if (pstate == JS_PROMISE_PENDING) {
            const char *msg = "flow async entry did not settle (unresolved promise)";
            set_err(vm, msg, strlen(msg));
            JS_FreeValue(ctx, res);
            return -1;
        }
    }
    JS_FreeValue(ctx, res);
    return 0;
}

FLOW_BRIDGE_EXPORT int flow_bridge_vm_call_run(FlowBridgeVm *vm) {
    if (!vm) return -1;
    return call_entry(vm, "run", NULL, 0);
}

FLOW_BRIDGE_EXPORT int flow_bridge_vm_call_resume(FlowBridgeVm *vm, const char *state_json, size_t state_len) {
    if (!vm || !state_json) return -1;
    return call_entry(vm, "resume", state_json, state_len);
}

FLOW_BRIDGE_EXPORT int flow_bridge_validate_script(const char *source, size_t len, const char *filename, char *err_out, size_t err_cap) {
    if (err_out && err_cap > 0) err_out[0] = '\0';
    if (!source) return -1;
    JSRuntime *rt = JS_NewRuntime();
    if (!rt) return -1;
    JS_SetMemoryLimit(rt, 16 * 1024 * 1024);
    JS_SetMaxStackSize(rt, 256 * 1024);
    JSContext *ctx = JS_NewContext(rt);
    if (!ctx) {
        JS_FreeRuntime(rt);
        return -1;
    }
    char *buf = (char *)malloc(len + 1);
    if (!buf) {
        JS_FreeContext(ctx);
        JS_FreeRuntime(rt);
        return -1;
    }
    memcpy(buf, source, len);
    buf[len] = '\0';
    int rc = 0;
    // COMPILE_ONLY：只解析/编译语法，不执行顶层代码（校验阶段无副作用）。
    JSValue v = JS_Eval(ctx, buf, len, filename ? filename : "<flow>", JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_COMPILE_ONLY);
    if (JS_IsException(v)) {
        rc = -1;
        if (err_out && err_cap > 0) {
            JSValue exc = JS_GetException(ctx);
            size_t elen = 0;
            const char *s = JS_ToCStringLen2(ctx, &elen, exc, false);
            if (s) {
                size_t n = elen < err_cap - 1 ? elen : err_cap - 1;
                memcpy(err_out, s, n);
                err_out[n] = '\0';
                JS_FreeCString(ctx, s);
            }
            JS_FreeValue(ctx, exc);
        }
    } else {
        JS_FreeValue(ctx, v);
    }
    free(buf);
    JS_FreeContext(ctx);
    JS_FreeRuntime(rt);
    return rc;
}

FLOW_BRIDGE_EXPORT int flow_bridge_vm_call_hook(FlowBridgeVm *vm, const char *name, size_t name_len,
                                      const char *args_json, size_t args_len,
                                      char *out_buf, size_t out_cap) {
    if (out_buf && out_cap > 0) out_buf[0] = '\0';
    if (!vm || !name || name_len == 0 || name_len >= 128) return -1;
    if (vm->hook_depth > 0) {
        const char *msg = "flow hook re-entry is not allowed";
        set_err(vm, msg, strlen(msg));
        return -1;
    }
    char name_z[128];
    memcpy(name_z, name, name_len);
    name_z[name_len] = '\0';
    JSContext *ctx = vm->js;
    JSValue global = JS_GetGlobalObject(ctx);
    JSValue hooks = JS_GetPropertyStr(ctx, global, "__flowHooks");
    if (JS_IsException(hooks)) {
        JS_FreeValue(ctx, global);
        capture_exception(vm);
        return -1;
    }
    JSValue fn = JS_UNDEFINED;
    if (!JS_IsUndefined(hooks) && !JS_IsNull(hooks)) {
        fn = JS_GetPropertyStr(ctx, hooks, name_z);
        if (JS_IsException(fn)) {
            JS_FreeValue(ctx, hooks);
            JS_FreeValue(ctx, global);
            capture_exception(vm);
            return -1;
        }
    }
    if (!JS_IsFunction(ctx, fn)) {
        JS_FreeValue(ctx, fn);
        JS_FreeValue(ctx, hooks);
        JS_FreeValue(ctx, global);
        return -2;
    }
    JSValue state = JS_UNDEFINED;
    if (args_json && args_len > 0) {
        char *abuf = (char *)malloc(args_len + 1);
        if (!abuf) {
            JS_FreeValue(ctx, fn);
            JS_FreeValue(ctx, hooks);
            JS_FreeValue(ctx, global);
            set_err(vm, "out of memory", 13);
            return -1;
        }
        memcpy(abuf, args_json, args_len);
        abuf[args_len] = '\0';
        state = JS_ParseJSON(ctx, abuf, args_len, "<hook-state>");
        free(abuf);
        if (JS_IsException(state)) {
            JS_FreeValue(ctx, fn);
            JS_FreeValue(ctx, hooks);
            JS_FreeValue(ctx, global);
            capture_exception(vm);
            return -1;
        }
    }
    JSValue ctx_obj = create_ctx_object(vm);
    if (JS_IsException(ctx_obj)) {
        if (!JS_IsUndefined(state)) JS_FreeValue(ctx, state);
        JS_FreeValue(ctx, fn);
        JS_FreeValue(ctx, hooks);
        JS_FreeValue(ctx, global);
        capture_exception(vm);
        return -1;
    }
    JSValueConst argv[2] = {ctx_obj, state};
    vm->hook_depth = 1;
    JSValue res = JS_Call(ctx, fn, hooks, 2, argv);
    JS_FreeValue(ctx, ctx_obj);
    if (!JS_IsUndefined(state)) JS_FreeValue(ctx, state);
    JS_FreeValue(ctx, fn);
    JS_FreeValue(ctx, hooks);
    JS_FreeValue(ctx, global);
    if (JS_IsException(res)) {
        vm->hook_depth = 0;
        capture_exception(vm);
        return -1;
    }
    int jobs_rc = drain_jobs(vm);
    vm->hook_depth = 0;
    if (vm->reload_requested) {
        JS_FreeValue(ctx, res);
        const char *msg = "checkpoint is not allowed inside flow hooks";
        set_err(vm, msg, strlen(msg));
        return -4;
    }
    if (jobs_rc < 0) {
        JS_FreeValue(ctx, res);
        return -1;
    }
    if (JS_IsPromise(res)) {
        JSPromiseStateEnum pstate = JS_PromiseState(ctx, res);
        if (pstate == JS_PROMISE_REJECTED) {
            JSValue reason = JS_PromiseResult(ctx, res);
            capture_value(vm, reason);
            JS_FreeValue(ctx, res);
            return -1;
        }
        if (pstate == JS_PROMISE_PENDING) {
            const char *msg = "flow hook promise did not settle";
            set_err(vm, msg, strlen(msg));
            JS_FreeValue(ctx, res);
            return -1;
        }
        if (pstate == JS_PROMISE_FULFILLED) {
            JSValue outcome = JS_PromiseResult(ctx, res);
            JS_FreeValue(ctx, res);
            res = outcome;
        }
    }
    JSValue json = JS_JSONStringify(ctx, res, JS_UNDEFINED, JS_UNDEFINED);
    JS_FreeValue(ctx, res);
    if (JS_IsException(json)) {
        capture_exception(vm);
        return -1;
    }
    const char *s = "null";
    size_t slen = 4;
    bool owned = false;
    if (!JS_IsUndefined(json)) {
        s = JS_ToCStringLen2(ctx, &slen, json, false);
        if (!s) {
            JS_FreeValue(ctx, json);
            capture_exception(vm);
            return -1;
        }
        owned = true;
    }
    int rc = 0;
    if (out_buf && out_cap > 0) {
        if (slen >= out_cap) {
            rc = -3;
        } else {
            memcpy(out_buf, s, slen);
            out_buf[slen] = '\0';
        }
    }
    if (owned) JS_FreeCString(ctx, s);
    JS_FreeValue(ctx, json);
    return rc;
}

FLOW_BRIDGE_EXPORT int flow_bridge_vm_interrupted(FlowBridgeVm *vm) {
    return vm ? vm->interrupt_reason : 0;
}

FLOW_BRIDGE_EXPORT const char *flow_bridge_vm_last_error(FlowBridgeVm *vm) {
    return vm ? vm->err : "flow vm is null";
}
