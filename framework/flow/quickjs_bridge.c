// QuickJS C ABI bridge for framework/flow/vm.zig.
// Keeps all QuickJS types/JSValue ownership rules in C; Zig talks scalar types only.

#include "quickjs.h"

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#if defined(_WIN32)
#define FLOW_BRIDGE_EXPORT __declspec(dllexport)
#else
#define FLOW_BRIDGE_EXPORT __attribute__((visibility("default")))
#endif

FLOW_BRIDGE_EXPORT uint32_t flow_bridge_abi_version(void) { return 9; }

typedef struct FlowBridgeHost {
    void *opaque;
    void (*log_fn)(void *opaque, const char *level, size_t level_len,
                   const char *msg, size_t msg_len);
    int (*sleep_fn)(void *opaque, uint64_t ms);
    int (*refresh_fn)(void *opaque, uint64_t *seq, uint32_t *w, uint32_t *h);
    int (*match_fn)(void *opaque, const char *name, size_t name_len, double threshold,
                    int32_t rx, int32_t ry, int32_t rw, int32_t rh,
                    uint64_t *hit_id, double *score, int32_t *x, int32_t *y,
                    int32_t *w, int32_t *h);
    int (*tap_hit_fn)(void *opaque, uint64_t hit_id);
    int (*cancelled_fn)(void *opaque);
    uint64_t (*now_ms_fn)(void *opaque);
    int (*run_native_fn)(void *opaque, const char *task_id, size_t task_id_len,
                         const char *args, size_t args_len);
    int (*checkpoint_fn)(void *opaque, const char *state_json, size_t state_len);
    int (*match_all_fn)(void *opaque, const char *name, size_t name_len, double threshold,
                        int32_t rx, int32_t ry, int32_t rw, int32_t rh, int32_t max_count,
                        uint64_t *out_ids, double *out_scores, int32_t *out_x, int32_t *out_y,
                        int32_t *out_w, int32_t *out_h, int32_t *out_count);
    int (*ocr_fn)(void *opaque, int32_t rx, int32_t ry, int32_t rw, int32_t rh,
                  char *out_buf, size_t out_cap, size_t *out_len);
    int (*image_stats_fn)(void *opaque, int32_t rx, int32_t ry, int32_t rw, int32_t rh,
                          double *mean_luma, double *median_luma, double *mean_sat,
                          double *median_sat, double *mean_val, double *median_val);
    int (*image_fingerprint_fn)(void *opaque, int32_t rx, int32_t ry, int32_t rw, int32_t rh,
                                uint64_t *out_hash);
    int (*swipe_fn)(void *opaque, double x1, double y1, double x2, double y2,
                    int32_t ms, int32_t hold_ms);
    int (*drag_hold_fn)(void *opaque, double x1, double y1, double x2, double y2,
                        int32_t hold_ms, int32_t ms);
    int (*touch_down_fn)(void *opaque, double x, double y);
    int (*touch_move_fn)(void *opaque, double x, double y);
    int (*touch_up_fn)(void *opaque);
    int (*call_native_fn)(void *opaque, const char *task_id, size_t task_id_len,
                          const char *args, size_t args_len,
                          char *out_buf, size_t out_cap, size_t *out_len);
    int (*tap_roi_fn)(void *opaque, int32_t rx, int32_t ry, int32_t rw, int32_t rh);
    int (*avg_color_fn)(void *opaque, int32_t rx, int32_t ry, int32_t rw, int32_t rh,
                        double *r, double *g, double *b);
    int (*snapshot_fn)(void *opaque, int32_t rx, int32_t ry, int32_t rw, int32_t rh,
                       uint64_t *out_id);
    int (*diff_ratio_fn)(void *opaque, uint64_t snap_id, int32_t rx, int32_t ry,
                         int32_t rw, int32_t rh, double *out_ratio);
    int (*read_data_fn)(void *opaque, const char *name, size_t name_len,
                        char *out_buf, size_t out_cap, size_t *out_len);
    int (*write_data_fn)(void *opaque, const char *name, size_t name_len,
                         const char *content, size_t content_len);
    int (*ocr_lines_fn)(void *opaque, int32_t rx, int32_t ry, int32_t rw, int32_t rh,
                        char *out_buf, size_t out_cap, size_t *out_len);
    int (*count_pixels_fn)(void *opaque, int32_t rx, int32_t ry, int32_t rw, int32_t rh,
                           int32_t min_r, int32_t min_g, int32_t min_b, uint64_t *out_count);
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
    int hook_checkpoint_denied;
    int has_unhandled_rejection;
    char *options_json;
    size_t options_len;
    char *io_buf;
    size_t io_buf_cap;
    int io_buf_busy;
    JSValue cached_ctx;
    JSAtom atom_id;
    JSAtom atom_name;
    JSAtom atom_score;
    JSAtom atom_x;
    JSAtom atom_y;
    JSAtom atom_w;
    JSAtom atom_h;
    JSAtom atom_hooks;
    char err[2048];
} FlowBridgeVm;

static char *acquire_io_buf(FlowBridgeVm *vm, size_t need, bool *owned) {
    *owned = false;
    if (!vm->io_buf_busy) {
        if (need > vm->io_buf_cap) {
            char *nb = (char *)realloc(vm->io_buf, need);
            if (!nb) return NULL;
            vm->io_buf = nb;
            vm->io_buf_cap = need;
        }
        vm->io_buf_busy = 1;
        return vm->io_buf;
    }
    char *nb = (char *)malloc(need);
    if (nb) *owned = true;
    return nb;
}

static void release_io_buf(FlowBridgeVm *vm, char *buf, bool owned) {
    if (owned) {
        free(buf);
    } else {
        vm->io_buf_busy = 0;
        // 大读取（如 ocrLines 128KB / readData 1MB）后立即缩回 64KB 以下，避免每个 Flow VM 钉死 1MB。
        if (vm->io_buf_cap > 65536) {
            free(vm->io_buf);
            vm->io_buf = NULL;
            vm->io_buf_cap = 0;
        }
    }
}

static void reset_deadline(FlowBridgeVm *vm) {
    if (!vm) return;
    if (vm->host.now_ms_fn) vm->start_ms = vm->host.now_ms_fn(vm->host.opaque);
    vm->interrupt_reason = 0;
    vm->reload_requested = 0;
    vm->hook_checkpoint_denied = 0;
    vm->has_unhandled_rejection = 0;
}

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

static JSValue throw_uncatchable(JSContext *ctx, const char *msg) {
    JSValue err = JS_NewError(ctx);
    if (JS_IsException(err)) return JS_EXCEPTION;
    JSValue s = JS_NewStringLen(ctx, msg, strlen(msg));
    if (!JS_IsException(s)) (void)JS_SetPropertyStr(ctx, err, "message", s);
    JS_SetUncatchableError(ctx, err);
    return JS_Throw(ctx, err);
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

static void promise_rejection_tracker(JSContext *ctx, JSValueConst promise,
                                      JSValueConst reason, bool is_handled, void *opaque) {
    (void)promise;
    FlowBridgeVm *vm = (FlowBridgeVm *)opaque;
    if (!vm || !ctx) return;
    if (is_handled) {
        vm->has_unhandled_rejection = 0;
        return;
    }
    vm->has_unhandled_rejection = 1;
    capture_value(vm, JS_DupValue(ctx, reason));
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
    if (vm->timeout_ms > 0 && vm->host.now_ms_fn) {
        uint64_t now = vm->host.now_ms_fn(vm->host.opaque);
        if (now >= vm->start_ms) {
            uint64_t elapsed = now - vm->start_ms;
            if (elapsed >= vm->timeout_ms) {
                if (vm->interrupt_reason == 0) vm->interrupt_reason = 2;
                return throw_uncatchable(ctx, "flow timed out");
            }
            uint64_t remain = vm->timeout_ms - elapsed;
            if (ms > (double)remain) ms = (double)remain;
        }
    }
    int ok = vm->host.sleep_fn ? vm->host.sleep_fn(vm->host.opaque, (uint64_t)ms) : 0;
    if (!ok) {
        if (vm->interrupt_reason == 0) vm->interrupt_reason = 1;
        return throw_uncatchable(ctx, "flow cancelled");
    }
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

static int parse_roi(JSContext *ctx, JSValueConst v, int32_t *rx, int32_t *ry,
                     int32_t *rw, int32_t *rh) {
    *rx = 0;
    *ry = 0;
    *rw = 0;
    *rh = 0;
    if (JS_IsUndefined(v) || JS_IsNull(v)) return 0;
    if (!JS_IsObject(v)) return -1;
    const char *names[4] = {"x", "y", "w", "h"};
    int32_t *outs[4] = {rx, ry, rw, rh};
    for (int i = 0; i < 4; i++) {
        JSValue p = JS_GetPropertyStr(ctx, v, names[i]);
        if (JS_IsException(p)) return -2;
        double d = 0;
        if (JS_ToFloat64(ctx, &d, p) != 0) {
            JS_FreeValue(ctx, p);
            return -1;
        }
        JS_FreeValue(ctx, p);
        if (!isfinite(d) || d < -100000.0 || d > 100000.0) return -1;
        *outs[i] = (int32_t)llround(d);
    }
    if (*rx < 0 || *ry < 0 || *rw <= 0 || *rh <= 0) return -1;
    return 0;
}

static JSValue make_hit_obj_val(JSContext *ctx, FlowBridgeVm *vm, JSValueConst name_val,
                                uint64_t hit_id, double score,
                                int32_t x, int32_t y, int32_t w, int32_t h) {
    JSValue obj = JS_NewObject(ctx);
    if (JS_IsException(obj)) return JS_EXCEPTION;
    if (JS_SetProperty(ctx, obj, vm->atom_id, JS_NewFloat64(ctx, (double)hit_id)) < 0 ||
        JS_SetProperty(ctx, obj, vm->atom_name, JS_DupValue(ctx, name_val)) < 0 ||
        JS_SetProperty(ctx, obj, vm->atom_score, JS_NewFloat64(ctx, score)) < 0 ||
        JS_SetProperty(ctx, obj, vm->atom_x, JS_NewInt32(ctx, x)) < 0 ||
        JS_SetProperty(ctx, obj, vm->atom_y, JS_NewInt32(ctx, y)) < 0 ||
        JS_SetProperty(ctx, obj, vm->atom_w, JS_NewInt32(ctx, w)) < 0 ||
        JS_SetProperty(ctx, obj, vm->atom_h, JS_NewInt32(ctx, h)) < 0) {
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    return obj;
}

static JSValue throw_match_rc(JSContext *ctx, int rc) {
    switch (rc) {
    case -1: return throw_text(ctx, "invalid template name or roi");
    case -2: return throw_text(ctx, "template threshold missing or invalid; pass threshold or add .meta.json");
    case -3: return throw_text(ctx, "template unavailable or failed to load");
    case -4: return throw_text(ctx, "template store unavailable");
    case -5: return throw_text(ctx, "out of memory");
    case -6: return throw_text(ctx, "template not allowed by flow capabilities");
    case -7: return throw_text(ctx, "matchAll unavailable (opencv shim ABI v7 required)");
    case -8: return throw_text(ctx, "invalid roi for current frame");
    default: return throw_text(ctx, "match failed");
    }
}

static JSValue js_match(JSContext *ctx, JSValueConst this_val, int argc,
                        JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.match(name, threshold?, roi?) needs template name");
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
    int32_t rx = 0, ry = 0, rw = 0, rh = 0;
    if (argc >= 3) {
        int pr = parse_roi(ctx, argv[2], &rx, &ry, &rw, &rh);
        if (pr == -2) {
            JS_FreeCString(ctx, name);
            return JS_EXCEPTION;
        }
        if (pr != 0) {
            JS_FreeCString(ctx, name);
            return throw_text(ctx, "ctx.match roi must be {x, y, w, h}");
        }
    }
    uint64_t hit_id = 0;
    double score = 2.0;
    int32_t x = 0, y = 0, w = 0, h = 0;
    int rc = vm->host.match_fn
                 ? vm->host.match_fn(vm->host.opaque, name, nlen, threshold,
                                     rx, ry, rw, rh, &hit_id, &score, &x, &y, &w, &h)
                 : -1;
    if (rc < 0) {
        JS_FreeCString(ctx, name);
        return throw_match_rc(ctx, rc);
    }
    if (rc == 0) {
        JS_FreeCString(ctx, name);
        return JS_NULL;
    }
    JSValue obj = make_hit_obj_val(ctx, vm, argv[0], hit_id, score, x, y, w, h);
    JS_FreeCString(ctx, name);
    return obj;
}

static JSValue js_match_all(JSContext *ctx, JSValueConst this_val, int argc,
                            JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.matchAll(name, threshold?, roi?, limit?) needs template name");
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
            return throw_text(ctx, "ctx.matchAll threshold must be in 0..1");
        }
    }
    int32_t rx = 0, ry = 0, rw = 0, rh = 0;
    if (argc >= 3) {
        int pr = parse_roi(ctx, argv[2], &rx, &ry, &rw, &rh);
        if (pr == -2) {
            JS_FreeCString(ctx, name);
            return JS_EXCEPTION;
        }
        if (pr != 0) {
            JS_FreeCString(ctx, name);
            return throw_text(ctx, "ctx.matchAll roi must be {x, y, w, h}");
        }
    }
    int32_t limit = 16;
    if (argc >= 4 && !JS_IsUndefined(argv[3]) && !JS_IsNull(argv[3])) {
        double lim = 0;
        if (JS_ToFloat64(ctx, &lim, argv[3]) != 0) {
            JS_FreeCString(ctx, name);
            return JS_EXCEPTION;
        }
        if (!(lim >= 1 && lim <= 64)) {
            JS_FreeCString(ctx, name);
            return throw_text(ctx, "ctx.matchAll limit must be 1..64");
        }
        limit = (int32_t)lim;
    }
    uint64_t ids[64];
    double scores[64];
    int32_t xs[64], ys[64], ws[64], hs[64];
    int32_t count = 0;
    int rc = vm->host.match_all_fn
                 ? vm->host.match_all_fn(vm->host.opaque, name, nlen, threshold,
                                         rx, ry, rw, rh, limit,
                                         ids, scores, xs, ys, ws, hs, &count)
                 : -7;
    if (rc < 0) {
        JS_FreeCString(ctx, name);
        return throw_match_rc(ctx, rc);
    }
    if (count < 0) count = 0;
    if (count > limit) count = limit;
    JSValue arr = JS_NewArray(ctx);
    if (JS_IsException(arr)) {
        JS_FreeCString(ctx, name);
        return JS_EXCEPTION;
    }
    for (int32_t i = 0; i < count; i++) {
        JSValue obj = make_hit_obj_val(ctx, vm, argv[0], ids[i], scores[i], xs[i], ys[i], ws[i], hs[i]);
        if (JS_IsException(obj)) {
            JS_FreeCString(ctx, name);
            JS_FreeValue(ctx, arr);
            return JS_EXCEPTION;
        }
        if (JS_SetPropertyUint32(ctx, arr, (uint32_t)i, obj) < 0) {
            JS_FreeCString(ctx, name);
            JS_FreeValue(ctx, arr);
            return JS_EXCEPTION;
        }
    }
    JS_FreeCString(ctx, name);
    return arr;
}

static JSValue js_ocr(JSContext *ctx, JSValueConst this_val, int argc,
                      JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.ocr(roi) needs roi {x,y,w,h}");
    int32_t rx = 0, ry = 0, rw = 0, rh = 0;
    int pr = parse_roi(ctx, argv[0], &rx, &ry, &rw, &rh);
    if (pr == -2) return JS_EXCEPTION;
    if (pr != 0 || rw <= 0 || rh <= 0) return throw_text(ctx, "ctx.ocr roi must be {x, y, w, h}");
    char buf[4096];
    size_t out_len = 0;
    buf[0] = '\0';
    int rc = vm->host.ocr_fn
                 ? vm->host.ocr_fn(vm->host.opaque, rx, ry, rw, rh, buf, sizeof(buf), &out_len)
                 : -3;
    switch (rc) {
    case 0: break;
    case -1: return throw_text(ctx, "invalid roi for current frame");
    case -2: return throw_text(ctx, "no frame available (refresh first)");
    case -3: return throw_text(ctx, "ocr unavailable");
    case -4: return throw_text(ctx, "ocr not allowed by flow capabilities");
    case -5: return throw_text(ctx, "ocr result too large");
    default: return throw_text(ctx, "ocr failed");
    }
    if (out_len > sizeof(buf)) out_len = sizeof(buf);
    return JS_NewStringLen(ctx, buf, out_len);
}

static JSValue js_ocr_lines(JSContext *ctx, JSValueConst this_val, int argc,
                            JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.ocrLines(roi) needs roi {x,y,w,h}");
    int32_t rx = 0, ry = 0, rw = 0, rh = 0;
    int pr = parse_roi(ctx, argv[0], &rx, &ry, &rw, &rh);
    if (pr == -2) return JS_EXCEPTION;
    if (pr != 0 || rw <= 0 || rh <= 0) return throw_text(ctx, "ctx.ocrLines roi must be {x, y, w, h}");
    const size_t cap = 131072;
    bool buf_owned = false;
    char *buf = acquire_io_buf(vm, cap, &buf_owned);
    if (!buf) return throw_text(ctx, "out of memory");
    size_t out_len = 0;
    int rc = vm->host.ocr_lines_fn
                 ? vm->host.ocr_lines_fn(vm->host.opaque, rx, ry, rw, rh, buf, cap, &out_len)
                 : -3;
    if (rc != 0) {
        release_io_buf(vm, buf, buf_owned);
        switch (rc) {
        case -1: return throw_text(ctx, "invalid roi for current frame");
        case -2: return throw_text(ctx, "no frame available (refresh first)");
        case -3: return throw_text(ctx, "ocr unavailable");
        case -4: return throw_text(ctx, "ocr not allowed by flow capabilities");
        case -5: return throw_text(ctx, "ocr result too large");
        default: return throw_text(ctx, "ocrLines failed");
        }
    }
    if (out_len >= cap) out_len = cap - 1;
    buf[out_len] = '\0';
    JSValue parsed = JS_ParseJSON(ctx, buf, out_len, "<ocr-lines>");
    release_io_buf(vm, buf, buf_owned);
    return parsed;
}

static JSValue js_image_stats(JSContext *ctx, JSValueConst this_val, int argc,
                              JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.imageStats(roi) needs roi {x,y,w,h}");
    int32_t rx = 0, ry = 0, rw = 0, rh = 0;
    int pr = parse_roi(ctx, argv[0], &rx, &ry, &rw, &rh);
    if (pr == -2) return JS_EXCEPTION;
    if (pr != 0 || rw <= 0 || rh <= 0) return throw_text(ctx, "ctx.imageStats roi must be {x, y, w, h}");
    double mean_luma = 0, median_luma = 0, mean_sat = 0, median_sat = 0, mean_val = 0, median_val = 0;
    int rc = vm->host.image_stats_fn
                 ? vm->host.image_stats_fn(vm->host.opaque, rx, ry, rw, rh,
                                           &mean_luma, &median_luma, &mean_sat,
                                           &median_sat, &mean_val, &median_val)
                 : -2;
    switch (rc) {
    case 0: break;
    case -1: return throw_text(ctx, "invalid roi for current frame");
    case -2: return throw_text(ctx, "no frame available (refresh first)");
    default: return throw_text(ctx, "imageStats failed");
    }
    JSValue obj = JS_NewObject(ctx);
    if (JS_IsException(obj)) return JS_EXCEPTION;
    if (!set_prop_number(ctx, obj, "meanLuma", mean_luma) ||
        !set_prop_number(ctx, obj, "medianLuma", median_luma) ||
        !set_prop_number(ctx, obj, "meanSat", mean_sat) ||
        !set_prop_number(ctx, obj, "medianSat", median_sat) ||
        !set_prop_number(ctx, obj, "meanVal", mean_val) ||
        !set_prop_number(ctx, obj, "medianVal", median_val)) {
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    return obj;
}

static JSValue js_image_fingerprint(JSContext *ctx, JSValueConst this_val, int argc,
                                    JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.imageFingerprint(roi) needs roi {x,y,w,h}");
    int32_t rx = 0, ry = 0, rw = 0, rh = 0;
    int pr = parse_roi(ctx, argv[0], &rx, &ry, &rw, &rh);
    if (pr == -2) return JS_EXCEPTION;
    if (pr != 0 || rw <= 0 || rh <= 0) return throw_text(ctx, "ctx.imageFingerprint roi must be {x, y, w, h}");
    uint64_t hash = 0;
    int rc = vm->host.image_fingerprint_fn
                 ? vm->host.image_fingerprint_fn(vm->host.opaque, rx, ry, rw, rh, &hash)
                 : -2;
    if (rc == -1) return throw_text(ctx, "invalid roi for current frame");
    if (rc != 0) return throw_text(ctx, "no frame available (refresh first)");
    char buf[32];
    snprintf(buf, sizeof(buf), "%016llx", (unsigned long long)hash);
    return JS_NewString(ctx, buf);
}

static JSValue js_swipe(JSContext *ctx, JSValueConst this_val, int argc,
                        JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 5 || !argv) return throw_text(ctx, "ctx.swipe(x1, y1, x2, y2, ms, holdMs?) needs 5 arguments");
    double vals[4] = {0, 0, 0, 0};
    for (int i = 0; i < 4; i++) {
        if (JS_ToFloat64(ctx, &vals[i], argv[i]) != 0) return JS_EXCEPTION;
        if (!isfinite(vals[i]) || vals[i] < 0.0 || vals[i] > 1.0) {
            return throw_text(ctx, "ctx.swipe coordinates must be normalized 0..1");
        }
    }
    double ms_d = 0;
    if (JS_ToFloat64(ctx, &ms_d, argv[4]) != 0) return JS_EXCEPTION;
    if (!isfinite(ms_d) || ms_d < 1.0 || ms_d > 60000.0) return throw_text(ctx, "ctx.swipe ms must be 1..60000");
    double hold_d = 0;
    if (argc >= 6 && !JS_IsUndefined(argv[5]) && !JS_IsNull(argv[5])) {
        if (JS_ToFloat64(ctx, &hold_d, argv[5]) != 0) return JS_EXCEPTION;
        if (!isfinite(hold_d) || hold_d < 0.0 || hold_d > 60000.0) return throw_text(ctx, "ctx.swipe holdMs must be 0..60000");
    }
    int rc = vm->host.swipe_fn
                 ? vm->host.swipe_fn(vm->host.opaque, vals[0], vals[1], vals[2], vals[3],
                                     (int32_t)llround(ms_d), (int32_t)llround(hold_d))
                 : -2;
    if (rc == -1) return throw_text(ctx, "invalid swipe arguments");
    if (rc != 0) return throw_text(ctx, "swipe failed (device unavailable)");
    return JS_UNDEFINED;
}

static JSValue js_drag_hold(JSContext *ctx, JSValueConst this_val, int argc,
                            JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 5 || !argv) return throw_text(ctx, "ctx.dragHold(x1, y1, x2, y2, holdMs, ms?) needs 5 arguments");
    double vals[4] = {0, 0, 0, 0};
    for (int i = 0; i < 4; i++) {
        if (JS_ToFloat64(ctx, &vals[i], argv[i]) != 0) return JS_EXCEPTION;
        if (!isfinite(vals[i]) || vals[i] < 0.0 || vals[i] > 1.0) {
            return throw_text(ctx, "ctx.dragHold coordinates must be normalized 0..1");
        }
    }
    double hold_d = 0;
    if (JS_ToFloat64(ctx, &hold_d, argv[4]) != 0) return JS_EXCEPTION;
    if (!isfinite(hold_d) || hold_d < 0.0 || hold_d > 60000.0) return throw_text(ctx, "ctx.dragHold holdMs must be 0..60000");
    double ms_d = 600;
    if (argc >= 6 && !JS_IsUndefined(argv[5]) && !JS_IsNull(argv[5])) {
        if (JS_ToFloat64(ctx, &ms_d, argv[5]) != 0) return JS_EXCEPTION;
    }
    if (!isfinite(ms_d) || ms_d < 1.0 || ms_d > 60000.0) return throw_text(ctx, "ctx.dragHold ms must be 1..60000");
    int rc = vm->host.drag_hold_fn
                 ? vm->host.drag_hold_fn(vm->host.opaque, vals[0], vals[1], vals[2], vals[3],
                                          (int32_t)llround(hold_d), (int32_t)llround(ms_d))
                 : -2;
    if (rc == -1) return throw_text(ctx, "invalid dragHold arguments");
    if (rc != 0) return throw_text(ctx, "dragHold failed (device unavailable)");
    return JS_UNDEFINED;
}

static JSValue js_touch_down(JSContext *ctx, JSValueConst this_val, int argc,
                            JSValueConst *argv, int magic) {
    (void)this_val; (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 2 || !argv) return throw_text(ctx, "ctx.touchDown(x, y) needs 2 arguments");
    double x = 0, y = 0;
    if (JS_ToFloat64(ctx, &x, argv[0]) != 0) return JS_EXCEPTION;
    if (JS_ToFloat64(ctx, &y, argv[1]) != 0) return JS_EXCEPTION;
    if (!isfinite(x) || !isfinite(y) || x < 0.0 || x > 1.0 || y < 0.0 || y > 1.0) return throw_text(ctx, "ctx.touchDown coordinates must be normalized 0..1");
    int rc = vm->host.touch_down_fn ? vm->host.touch_down_fn(vm->host.opaque, x, y) : -2;
    if (rc == -1) return throw_text(ctx, "invalid touchDown arguments");
    if (rc != 0) return throw_text(ctx, "touchDown failed (device unavailable)");
    return JS_UNDEFINED;
}
static JSValue js_touch_move(JSContext *ctx, JSValueConst this_val, int argc,
                            JSValueConst *argv, int magic) {
    (void)this_val; (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 2 || !argv) return throw_text(ctx, "ctx.touchMove(x, y) needs 2 arguments");
    double x = 0, y = 0;
    if (JS_ToFloat64(ctx, &x, argv[0]) != 0) return JS_EXCEPTION;
    if (JS_ToFloat64(ctx, &y, argv[1]) != 0) return JS_EXCEPTION;
    if (!isfinite(x) || !isfinite(y) || x < 0.0 || x > 1.0 || y < 0.0 || y > 1.0) return throw_text(ctx, "ctx.touchMove coordinates must be normalized 0..1");
    int rc = vm->host.touch_move_fn ? vm->host.touch_move_fn(vm->host.opaque, x, y) : -2;
    if (rc == -1) return throw_text(ctx, "invalid touchMove arguments");
    if (rc != 0) return throw_text(ctx, "touchMove failed (device unavailable)");
    return JS_UNDEFINED;
}
static JSValue js_touch_up(JSContext *ctx, JSValueConst this_val, int argc,
                          JSValueConst *argv, int magic) {
    (void)this_val; (void)magic; (void)argc; (void)argv;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    int rc = vm->host.touch_up_fn ? vm->host.touch_up_fn(vm->host.opaque) : -2;
    if (rc != 0) return throw_text(ctx, "touchUp failed (device unavailable)");
    return JS_UNDEFINED;
}

static JSValue js_call_native(JSContext *ctx, JSValueConst this_val, int argc,
                               JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.callNative(taskId, argsJson?) needs task id");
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
    const size_t cap = 262144;
    bool buf_owned = false;
    char *buf = acquire_io_buf(vm, cap, &buf_owned);
    if (!buf) {
        JS_FreeCString(ctx, task_id);
        if (allocated_args) JS_FreeCString(ctx, allocated_args);
        return throw_text(ctx, "out of memory");
    }
    size_t out_len = 0;
    int rc = vm->host.call_native_fn
                 ? vm->host.call_native_fn(vm->host.opaque, task_id, id_len, args, args_len,
                                           buf, cap, &out_len)
                 : -2;
    JS_FreeCString(ctx, task_id);
    if (allocated_args) JS_FreeCString(ctx, allocated_args);
    if (rc != 0) {
        release_io_buf(vm, buf, buf_owned);
        switch (rc) {
        case -1: return throw_text(ctx, "native task/op not allowed by flow capabilities");
        case -2: return throw_text(ctx, "native query unavailable");
        case -4: return throw_text(ctx, "native query result too large");
        default: return throw_text(ctx, "native query failed");
        }
    }
    if (out_len >= cap) out_len = cap - 1;
    buf[out_len] = '\0';
    JSValue parsed = JS_ParseJSON(ctx, buf, out_len, "<native-result>");
    release_io_buf(vm, buf, buf_owned);
    return parsed;
}

static JSValue js_tap_roi(JSContext *ctx, JSValueConst this_val, int argc,
                          JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.tapRoi(roi) needs roi {x,y,w,h}");
    int32_t rx = 0, ry = 0, rw = 0, rh = 0;
    int pr = parse_roi(ctx, argv[0], &rx, &ry, &rw, &rh);
    if (pr == -2) return JS_EXCEPTION;
    if (pr != 0 || rw <= 0 || rh <= 0) return throw_text(ctx, "ctx.tapRoi roi must be {x, y, w, h}");
    int rc = vm->host.tap_roi_fn ? vm->host.tap_roi_fn(vm->host.opaque, rx, ry, rw, rh) : -2;
    if (rc == -1) return throw_text(ctx, "invalid roi for current frame");
    if (rc != 0) return throw_text(ctx, "tap failed (device unavailable)");
    return JS_UNDEFINED;
}

static JSValue js_avg_color(JSContext *ctx, JSValueConst this_val, int argc,
                            JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.avgColor(roi) needs roi {x,y,w,h}");
    int32_t rx = 0, ry = 0, rw = 0, rh = 0;
    int pr = parse_roi(ctx, argv[0], &rx, &ry, &rw, &rh);
    if (pr == -2) return JS_EXCEPTION;
    if (pr != 0 || rw <= 0 || rh <= 0) return throw_text(ctx, "ctx.avgColor roi must be {x, y, w, h}");
    double r = 0, g = 0, b = 0;
    int rc = vm->host.avg_color_fn
                 ? vm->host.avg_color_fn(vm->host.opaque, rx, ry, rw, rh, &r, &g, &b)
                 : -2;
    switch (rc) {
    case 0: break;
    case -1: return throw_text(ctx, "invalid roi for current frame");
    case -2: return throw_text(ctx, "no frame available (refresh first)");
    default: return throw_text(ctx, "avgColor failed");
    }
    JSValue obj = JS_NewObject(ctx);
    if (JS_IsException(obj)) return JS_EXCEPTION;
    if (!set_prop_number(ctx, obj, "r", r) ||
        !set_prop_number(ctx, obj, "g", g) ||
        !set_prop_number(ctx, obj, "b", b)) {
        JS_FreeValue(ctx, obj);
        return JS_EXCEPTION;
    }
    return obj;
}

static JSValue js_count_pixels(JSContext *ctx, JSValueConst this_val, int argc,
                               JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) {
        return throw_text(ctx, "ctx.countPixels(roi, minR?, minG?, minB?) needs roi {x,y,w,h}");
    }
    int32_t rx = 0, ry = 0, rw = 0, rh = 0;
    int pr = parse_roi(ctx, argv[0], &rx, &ry, &rw, &rh);
    if (pr == -2) return JS_EXCEPTION;
    if (pr != 0 || rw <= 0 || rh <= 0) {
        return throw_text(ctx, "ctx.countPixels roi must be {x, y, w, h}");
    }
    int32_t mins[3] = {0, 0, 0};
    for (int i = 0; i < 3; i++) {
        if (argc > i + 1 && !JS_IsUndefined(argv[i + 1]) && !JS_IsNull(argv[i + 1])) {
            double d = 0;
            if (JS_ToFloat64(ctx, &d, argv[i + 1]) != 0) return JS_EXCEPTION;
            if (!isfinite(d) || d < 0.0 || d > 255.0) {
                return throw_text(ctx, "ctx.countPixels thresholds must be in 0..255");
            }
            mins[i] = (int32_t)llround(d);
        }
    }
    uint64_t count = 0;
    int rc = vm->host.count_pixels_fn
                 ? vm->host.count_pixels_fn(vm->host.opaque, rx, ry, rw, rh,
                                            mins[0], mins[1], mins[2], &count)
                 : -2;
    switch (rc) {
    case 0: break;
    case -1: return throw_text(ctx, "invalid roi for current frame");
    case -2: return throw_text(ctx, "no frame available (refresh first)");
    case -3: return throw_text(ctx, "invalid color threshold (0..255)");
    default: return throw_text(ctx, "countPixels failed");
    }
    return JS_NewNumber(ctx, (double)count);
}

static JSValue js_snapshot(JSContext *ctx, JSValueConst this_val, int argc,
                           JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.snapshot(roi) needs roi {x,y,w,h}");
    int32_t rx = 0, ry = 0, rw = 0, rh = 0;
    int pr = parse_roi(ctx, argv[0], &rx, &ry, &rw, &rh);
    if (pr == -2) return JS_EXCEPTION;
    if (pr != 0 || rw <= 0 || rh <= 0) return throw_text(ctx, "ctx.snapshot roi must be {x, y, w, h}");
    uint64_t id = 0;
    int rc = vm->host.snapshot_fn ? vm->host.snapshot_fn(vm->host.opaque, rx, ry, rw, rh, &id) : -2;
    switch (rc) {
    case 0: break;
    case -1: return throw_text(ctx, "invalid roi for current frame");
    case -2: return throw_text(ctx, "no frame available (refresh first)");
    case -3: return throw_text(ctx, "out of memory");
    default: return throw_text(ctx, "snapshot failed");
    }
    return JS_NewNumber(ctx, (double)id);
}

static JSValue js_diff_ratio(JSContext *ctx, JSValueConst this_val, int argc,
                             JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 2 || !argv) return throw_text(ctx, "ctx.diffRatio(snapshot, roi) needs snapshot token and roi");
    double sid = 0;
    if (JS_ToFloat64(ctx, &sid, argv[0]) != 0) return JS_EXCEPTION;
    if (!isfinite(sid) || sid < 1.0 || sid > 9007199254740991.0) {
        return throw_text(ctx, "invalid snapshot token");
    }
    int32_t rx = 0, ry = 0, rw = 0, rh = 0;
    int pr = parse_roi(ctx, argv[1], &rx, &ry, &rw, &rh);
    if (pr == -2) return JS_EXCEPTION;
    if (pr != 0 || rw <= 0 || rh <= 0) return throw_text(ctx, "ctx.diffRatio roi must be {x, y, w, h}");
    double ratio = 0;
    int rc = vm->host.diff_ratio_fn
                 ? vm->host.diff_ratio_fn(vm->host.opaque, (uint64_t)sid, rx, ry, rw, rh, &ratio)
                 : -2;
    switch (rc) {
    case 0: break;
    case -1: return throw_text(ctx, "invalid snapshot token or roi mismatch");
    case -2: return throw_text(ctx, "no frame available (refresh first)");
    default: return throw_text(ctx, "diffRatio failed");
    }
    return JS_NewNumber(ctx, ratio);
}

static JSValue js_read_data(JSContext *ctx, JSValueConst this_val, int argc,
                            JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.readData(name) needs a data file name");
    size_t nlen = 0;
    const char *name = JS_ToCStringLen2(ctx, &nlen, argv[0], false);
    if (!name) return JS_EXCEPTION;
    const size_t cap = 1048576;
    bool buf_owned = false;
    char *buf = acquire_io_buf(vm, cap, &buf_owned);
    if (!buf) {
        JS_FreeCString(ctx, name);
        return throw_text(ctx, "out of memory");
    }
    size_t out_len = 0;
    int rc = vm->host.read_data_fn
                 ? vm->host.read_data_fn(vm->host.opaque, name, nlen, buf, cap, &out_len)
                 : -2;
    JS_FreeCString(ctx, name);
    if (rc == 1) {
        release_io_buf(vm, buf, buf_owned);
        return JS_NULL;
    }
    if (rc != 0) {
        release_io_buf(vm, buf, buf_owned);
        switch (rc) {
        case -1: return throw_text(ctx, "data file not allowed by flow capabilities");
        case -3: return throw_text(ctx, "data file too large");
        default: return throw_text(ctx, "readData failed");
        }
    }
    if (out_len > cap) out_len = cap;
    JSValue s = JS_NewStringLen(ctx, buf, out_len);
    release_io_buf(vm, buf, buf_owned);
    return s;
}

static JSValue js_write_data(JSContext *ctx, JSValueConst this_val, int argc,
                             JSValueConst *argv, int magic) {
    (void)this_val;
    (void)magic;
    FlowBridgeVm *vm = JS_GetContextOpaque(ctx);
    if (!vm) return throw_text(ctx, "flow vm is not attached");
    if (argc < 2 || !argv) return throw_text(ctx, "ctx.writeData(name, content) needs name and content");
    size_t nlen = 0, clen = 0;
    const char *name = JS_ToCStringLen2(ctx, &nlen, argv[0], false);
    if (!name) return JS_EXCEPTION;
    const char *content = JS_ToCStringLen2(ctx, &clen, argv[1], false);
    if (!content) {
        JS_FreeCString(ctx, name);
        return JS_EXCEPTION;
    }
    int rc = vm->host.write_data_fn
                 ? vm->host.write_data_fn(vm->host.opaque, name, nlen, content, clen)
                 : -2;
    JS_FreeCString(ctx, name);
    JS_FreeCString(ctx, content);
    if (rc == -1) return throw_text(ctx, "data file not allowed by flow capabilities");
    if (rc != 0) return throw_text(ctx, "writeData failed");
    return JS_UNDEFINED;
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
    if (vm->hook_depth > 0) {
        vm->hook_checkpoint_denied = 1;
        return throw_uncatchable(ctx, "checkpoint is not allowed inside flow hooks");
    }
    if (argc < 1 || !argv) return throw_text(ctx, "ctx.checkpoint(state) needs a JSON-serializable state");
    JSValue json = JS_JSONStringify(ctx, argv[0], JS_UNDEFINED, JS_UNDEFINED);
    if (JS_IsException(json)) return JS_EXCEPTION;
    if (JS_IsUndefined(json)) {
        JS_FreeValue(ctx, json);
        return throw_text(ctx, "ctx.checkpoint(state) value must be JSON-serializable");
    }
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
        return throw_uncatchable(ctx, "flow reload requested at checkpoint");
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
    "  c.matchAny = function (names, threshold, roi) {"
    "    for (var i = 0; i < names.length; i++) {"
    "      var h = c.match(names[i], threshold, roi);"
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
    "      var hit = c.matchAny(names, opts.threshold, opts.roi);"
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
    if (ok) {
        JSValue opts = JS_UNDEFINED;
        if (vm->options_json && vm->options_len > 0) {
            opts = JS_ParseJSON(ctx, vm->options_json, vm->options_len, "<options>");
        } else {
            opts = JS_NewObject(ctx);
        }
        if (JS_IsException(opts)) {
            JS_FreeValue(ctx, obj);
            return JS_EXCEPTION;
        }
        if (!JS_IsObject(opts)) {
            JS_FreeValue(ctx, opts);
            opts = JS_NewObject(ctx);
            if (JS_IsException(opts)) {
                JS_FreeValue(ctx, obj);
                return JS_EXCEPTION;
            }
        }
        if (JS_SetPropertyStr(ctx, obj, "options", opts) < 0) ok = false;
    }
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
    ADD_METHOD("matchAll", js_match_all, 4, 9);
    ADD_METHOD("ocr", js_ocr, 1, 10);
    ADD_METHOD("imageStats", js_image_stats, 1, 11);
    ADD_METHOD("imageFingerprint", js_image_fingerprint, 1, 12);
    ADD_METHOD("swipe", js_swipe, 6, 13);
    ADD_METHOD("dragHold", js_drag_hold, 6, 14);
    ADD_METHOD("touchDown", js_touch_down, 2, 15);
    ADD_METHOD("touchMove", js_touch_move, 2, 16);
    ADD_METHOD("touchUp", js_touch_up, 0, 17);
    ADD_METHOD("callNative", js_call_native, 2, 14);
    ADD_METHOD("tapRoi", js_tap_roi, 1, 15);
    ADD_METHOD("avgColor", js_avg_color, 1, 16);
    ADD_METHOD("snapshot", js_snapshot, 1, 17);
    ADD_METHOD("diffRatio", js_diff_ratio,2, 18);
    ADD_METHOD("readData", js_read_data, 1, 19);
    ADD_METHOD("writeData", js_write_data,2, 20);
    ADD_METHOD("ocrLines", js_ocr_lines, 1, 21);
    ADD_METHOD("countPixels", js_count_pixels, 4, 22);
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
                           uint64_t timeout_ms, size_t checkpoint_bytes,
                           const char *options_json, size_t options_len) {
    if (!host) return NULL;
    FlowBridgeVm *vm = (FlowBridgeVm *)calloc(1, sizeof(FlowBridgeVm));
    if (!vm) return NULL;
    vm->host = *host;
    vm->run_id = run_id;
    vm->mem_limit = mem_limit;
    vm->stack_limit = stack_limit;
    vm->timeout_ms = timeout_ms;
    vm->checkpoint_bytes = checkpoint_bytes;
    vm->cached_ctx = JS_UNDEFINED;
    if (options_json && options_len > 0) {
        vm->options_json = (char *)malloc(options_len + 1);
        if (!vm->options_json) {
            free(vm);
            return NULL;
        }
        memcpy(vm->options_json, options_json, options_len);
        vm->options_json[options_len] = '\0';
        vm->options_len = options_len;
    }
    set_err(vm, "", 0);

    vm->rt = JS_NewRuntime();
    if (!vm->rt) {
        free(vm);
        return NULL;
    }
    JS_SetMemoryLimit(vm->rt, mem_limit);
    JS_SetMaxStackSize(vm->rt, stack_limit);
    JS_SetInterruptHandler(vm->rt, interrupt_handler, vm);
    JS_SetHostPromiseRejectionTracker(vm->rt, promise_rejection_tracker, vm);
    vm->js = JS_NewContext(vm->rt);
    if (!vm->js) {
        JS_FreeRuntime(vm->rt);
        free(vm);
        return NULL;
    }
    JS_SetContextOpaque(vm->js, vm);
    vm->atom_id = JS_NewAtom(vm->js, "id");
    vm->atom_name = JS_NewAtom(vm->js, "name");
    vm->atom_score = JS_NewAtom(vm->js, "score");
    vm->atom_x = JS_NewAtom(vm->js, "x");
    vm->atom_y = JS_NewAtom(vm->js, "y");
    vm->atom_w = JS_NewAtom(vm->js, "w");
    vm->atom_h = JS_NewAtom(vm->js, "h");
    vm->atom_hooks = JS_NewAtom(vm->js, "__flowHooks");
    return vm;
}

FLOW_BRIDGE_EXPORT void flow_bridge_vm_free(FlowBridgeVm *vm) {
    if (!vm) return;
    if (vm->rt) {
        JS_SetHostPromiseRejectionTracker(vm->rt, NULL, NULL);
        JS_SetInterruptHandler(vm->rt, NULL, NULL);
    }
    if (vm->js) {
        if (!JS_IsUndefined(vm->cached_ctx)) {
            JS_FreeValue(vm->js, vm->cached_ctx);
            vm->cached_ctx = JS_UNDEFINED;
        }
        JS_FreeAtom(vm->js, vm->atom_id);
        JS_FreeAtom(vm->js, vm->atom_name);
        JS_FreeAtom(vm->js, vm->atom_score);
        JS_FreeAtom(vm->js, vm->atom_x);
        JS_FreeAtom(vm->js, vm->atom_y);
        JS_FreeAtom(vm->js, vm->atom_w);
        JS_FreeAtom(vm->js, vm->atom_h);
        JS_FreeAtom(vm->js, vm->atom_hooks);
        JS_SetContextOpaque(vm->js, NULL);
        JS_FreeContext(vm->js);
    }
    if (vm->rt) JS_FreeRuntime(vm->rt);
    if (vm->io_buf) free(vm->io_buf);
    if (vm->options_json) free(vm->options_json);
    free(vm);
}

FLOW_BRIDGE_EXPORT void flow_bridge_vm_run_gc(FlowBridgeVm *vm) {
    if (vm && vm->rt) JS_RunGC(vm->rt);
}

static JSValue get_or_create_ctx(FlowBridgeVm *vm) {
    if (!JS_IsUndefined(vm->cached_ctx)) return JS_DupValue(vm->js, vm->cached_ctx);
    JSValue obj = create_ctx_object(vm);
    if (JS_IsException(obj)) return JS_EXCEPTION;
    vm->cached_ctx = obj;
    return JS_DupValue(vm->js, obj);
}

FLOW_BRIDGE_EXPORT void flow_bridge_vm_reset_deadline(FlowBridgeVm *vm) {
    reset_deadline(vm);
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
    reset_deadline(vm);
    JSValue v = JS_Eval(vm->js, buf, len, filename ? filename : "<flow>", JS_EVAL_TYPE_GLOBAL);
    free(buf);
    if (JS_IsException(v)) {
        capture_exception(vm);
        return -1;
    }
    JS_FreeValue(vm->js, v);
    return 0;
}

FLOW_BRIDGE_EXPORT int flow_bridge_vm_eval_bytecode(FlowBridgeVm *vm, const uint8_t *buf, size_t len) {
    if (!vm || !buf || len == 0) {
        if (vm) set_err(vm, "empty bytecode buffer", 21);
        return -1;
    }
    reset_deadline(vm);
    JSValue obj = JS_ReadObject(vm->js, buf, len, JS_READ_OBJ_BYTECODE);
    if (JS_IsException(obj)) {
        capture_exception(vm);
        return -1;
    }
    JSValue v = JS_EvalFunction(vm->js, obj);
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
    vm->has_unhandled_rejection = 0;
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
    JSValue ctx_obj = get_or_create_ctx(vm);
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
        if (JS_IsException(res)) {
            JS_FreeValue(ctx, JS_GetException(ctx));
        } else {
            JS_FreeValue(ctx, res);
        }
        return -3;
    }
    if (JS_IsException(res)) {
        capture_exception(vm);
        return -1;
    }
    // 运行 Promise 微任务队列：async flow 的 await 续体在 job queue 中，必须显式抽干。
    int jobs_rc = drain_jobs(vm);
    if (vm->reload_requested) {
        if (JS_IsException(res)) {
            JS_FreeValue(ctx, JS_GetException(ctx));
        } else {
            JS_FreeValue(ctx, res);
        }
        return -3;
    }
    if (jobs_rc < 0 || vm->has_unhandled_rejection) {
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

typedef struct FlowBridgeValidator {
    JSRuntime *rt;
    JSContext *js;
    char *buf;
    size_t buf_cap;
} FlowBridgeValidator;

static int validator_eval_compile(JSContext *ctx, const char *source, size_t len, const char *filename,
                                  char *buf, char *err_out, size_t err_cap) {
    memcpy(buf, source, len);
    buf[len] = '\0';
    int rc = 0;
    JSValue v = JS_Eval(ctx, buf, len, filename ? filename : "<flow>", JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_COMPILE_ONLY);
    if (JS_IsException(v)) {
        rc = -1;
        JSValue exc = JS_GetException(ctx);
        if (err_out && err_cap > 0) {
            size_t elen = 0;
            const char *s = JS_ToCStringLen2(ctx, &elen, exc, false);
            if (s) {
                size_t n = elen < err_cap - 1 ? elen : err_cap - 1;
                memcpy(err_out, s, n);
                err_out[n] = '\0';
                JS_FreeCString(ctx, s);
            }
        }
        JS_FreeValue(ctx, exc);
    } else {
        JS_FreeValue(ctx, v);
    }
    return rc;
}

FLOW_BRIDGE_EXPORT FlowBridgeValidator *flow_bridge_validator_new(void) {
    FlowBridgeValidator *val = (FlowBridgeValidator *)calloc(1, sizeof(FlowBridgeValidator));
    if (!val) return NULL;
    val->rt = JS_NewRuntime();
    if (!val->rt) {
        free(val);
        return NULL;
    }
    JS_SetMemoryLimit(val->rt, 16 * 1024 * 1024);
    JS_SetMaxStackSize(val->rt, 256 * 1024);
    val->js = JS_NewContext(val->rt);
    if (!val->js) {
        JS_FreeRuntime(val->rt);
        free(val);
        return NULL;
    }
    return val;
}

FLOW_BRIDGE_EXPORT int flow_bridge_validator_check(FlowBridgeValidator *val, const char *source, size_t len,
                                                   const char *filename, char *err_out, size_t err_cap) {
    if (err_out && err_cap > 0) err_out[0] = '\0';
    if (!val || !val->js || !source) return -1;
    if (len + 1 > val->buf_cap) {
        char *nb = (char *)realloc(val->buf, len + 1);
        if (!nb) return -1;
        val->buf = nb;
        val->buf_cap = len + 1;
    }
    return validator_eval_compile(val->js, source, len, filename, val->buf, err_out, err_cap);
}

static void write_err_msg(char *err_out, size_t err_cap, const char *msg) {
    if (!err_out || err_cap == 0 || !msg) return;
    size_t n = strlen(msg);
    if (n >= err_cap) n = err_cap - 1;
    memcpy(err_out, msg, n);
    err_out[n] = '\0';
}

FLOW_BRIDGE_EXPORT int flow_bridge_validator_compile(FlowBridgeValidator *val, const char *source, size_t len,
                                                     const char *filename, uint8_t **out_buf, size_t *out_len,
                                                     char *err_out, size_t err_cap) {
    if (out_buf) *out_buf = NULL;
    if (out_len) *out_len = 0;
    if (err_out && err_cap > 0) err_out[0] = '\0';
    if (!val || !val->js || !source || !out_buf || !out_len) {
        write_err_msg(err_out, err_cap, "invalid validator_compile arguments");
        return -1;
    }
    if (len + 1 > val->buf_cap) {
        char *nb = (char *)realloc(val->buf, len + 1);
        if (!nb) {
            write_err_msg(err_out, err_cap, "out of memory");
            return -1;
        }
        val->buf = nb;
        val->buf_cap = len + 1;
    }
    memcpy(val->buf, source, len);
    val->buf[len] = '\0';
    JSValue v = JS_Eval(val->js, val->buf, len, filename ? filename : "<flow>",
                        JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_COMPILE_ONLY);
    if (JS_IsException(v)) {
        JSValue exc = JS_GetException(val->js);
        if (err_out && err_cap > 0) {
            size_t elen = 0;
            const char *s = JS_ToCStringLen2(val->js, &elen, exc, false);
            if (s) {
                size_t n = elen < err_cap - 1 ? elen : err_cap - 1;
                memcpy(err_out, s, n);
                err_out[n] = '\0';
                JS_FreeCString(val->js, s);
            }
        }
        JS_FreeValue(val->js, exc);
        return -1;
    }
    size_t sz = 0;
    uint8_t *raw = JS_WriteObject(val->js, &sz, v, JS_WRITE_OBJ_BYTECODE);
    JS_FreeValue(val->js, v);
    if (!raw || sz == 0) {
        if (raw) js_free(val->js, raw);
        write_err_msg(err_out, err_cap, "bytecode serialization failed");
        return -1;
    }
    uint8_t *copy = (uint8_t *)malloc(sz);
    if (!copy) {
        js_free(val->js, raw);
        write_err_msg(err_out, err_cap, "out of memory");
        return -1;
    }
    memcpy(copy, raw, sz);
    js_free(val->js, raw);
    *out_buf = copy;
    *out_len = sz;
    return 0;
}

FLOW_BRIDGE_EXPORT void flow_bridge_bytes_free(uint8_t *ptr) {
    if (ptr) free(ptr);
}

FLOW_BRIDGE_EXPORT void flow_bridge_validator_free(FlowBridgeValidator *val) {
    if (!val) return;
    if (val->js) JS_FreeContext(val->js);
    if (val->rt) JS_FreeRuntime(val->rt);
    if (val->buf) free(val->buf);
    free(val);
}

FLOW_BRIDGE_EXPORT int flow_bridge_validate_script(const char *source, size_t len, const char *filename, char *err_out, size_t err_cap) {
    if (err_out && err_cap > 0) err_out[0] = '\0';
    if (!source) return -1;
    FlowBridgeValidator *val = flow_bridge_validator_new();
    if (!val) return -1;
    int rc = flow_bridge_validator_check(val, source, len, filename, err_out, err_cap);
    flow_bridge_validator_free(val);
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
    reset_deadline(vm);
    char name_z[128];
    memcpy(name_z, name, name_len);
    name_z[name_len] = '\0';
    JSContext *ctx = vm->js;
    JSValue global = JS_GetGlobalObject(ctx);
    JSValue hooks = JS_GetProperty(ctx, global, vm->atom_hooks);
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
        char stack_buf[4096];
        char *abuf = stack_buf;
        bool using_io = false;
        bool io_owned = false;
        if (args_len >= sizeof(stack_buf)) {
            abuf = acquire_io_buf(vm, args_len + 1, &io_owned);
            if (!abuf) {
                JS_FreeValue(ctx, fn);
                JS_FreeValue(ctx, hooks);
                JS_FreeValue(ctx, global);
                set_err(vm, "out of memory", 13);
                return -1;
            }
            using_io = true;
        }
        memcpy(abuf, args_json, args_len);
        abuf[args_len] = '\0';
        state = JS_ParseJSON(ctx, abuf, args_len, "<hook-state>");
        if (using_io) release_io_buf(vm, abuf, io_owned);
        if (JS_IsException(state)) {
            JS_FreeValue(ctx, fn);
            JS_FreeValue(ctx, hooks);
            JS_FreeValue(ctx, global);
            capture_exception(vm);
            return -1;
        }
    }
    JSValue ctx_obj = get_or_create_ctx(vm);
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
    if (vm->hook_checkpoint_denied) {
        vm->hook_depth = 0;
        vm->hook_checkpoint_denied = 0;
        vm->reload_requested = 0;
        if (JS_IsException(res)) {
            JS_FreeValue(ctx, JS_GetException(ctx));
        } else {
            JS_FreeValue(ctx, res);
        }
        const char *msg = "checkpoint is not allowed inside flow hooks";
        set_err(vm, msg, strlen(msg));
        return -4;
    }
    if (JS_IsException(res)) {
        vm->hook_depth = 0;
        capture_exception(vm);
        return -1;
    }
    int jobs_rc = drain_jobs(vm);
    vm->hook_depth = 0;
    if (vm->hook_checkpoint_denied || vm->reload_requested) {
        vm->hook_checkpoint_denied = 0;
        vm->reload_requested = 0;
        JS_FreeValue(ctx, res);
        const char *msg = "checkpoint is not allowed inside flow hooks";
        set_err(vm, msg, strlen(msg));
        return -4;
    }
    if (jobs_rc < 0 || vm->has_unhandled_rejection) {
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
