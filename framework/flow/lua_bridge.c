// LuaJIT C ABI bridge (ABI v3) for framework/flow/lua_lib.zig.
//
// Shared generic runtime design (game-agnostic):
// - Zero-copy hot path: host writes numeric lanes directly into shared memory;
//   LuaJIT reads/writes them via pre-bound typed cdata pointers (FFI) passed
//   as lightuserdata (no 53-bit double pointer truncation). Game-specific
//   trusted bootstrap scripts may also bind FFI extern structs and direct
//   callconv(.c) functions before the sandbox strips `ffi` from globals.
// - Dynamic host.call buffer: per-VM reusable buffer starting at 4 KB, doubling
//   on FLOW_LUA_CALL_TOO_SMALL (-10) up to 64 MB, shrinking after > 8 MB spikes.
// - Native C JSON codec (zero external deps):
//     host.json_encode(v)           -> string (supports null/array_mt/object_mt)
//     host.json_decode(s)           -> val | nil, err (plain tables, null -> nil)
//     host.json_decode_typed(s)     -> val | nil, err (preserves null/array_mt/object_mt)
//     host.json_null / json_array_mt / json_object_mt
//     host.call(op, args)           -> raw_str | nil, rc (binary-safe, zero escaping)
//     host.call_json(op, args_str)  -> val, rc (raw args, plain-decoded response)
//     host.callv(op, tbl)           -> val, rc (C encodes tbl, plain-decodes response)
// - Same VM hot reload: atomic module swap on success; `STATE` persists.
// - Interrupts: event-driven watchdog thread (CreateEventW on Windows) +
//   atomic/locked cancel/interrupted flags + LUAJIT_ENABLE_CHECKHOOK=1.
// - Sandbox: scripts only see base/table/string/math/bit/coroutine plus `host`,
//   lane globals, `text_slice` and `STATE`.

#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>

#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#if defined(_WIN32)
#define FLOW_LUA_EXPORT __declspec(dllexport)
#include <windows.h>
#else
#define FLOW_LUA_EXPORT __attribute__((visibility("default")))
#include <time.h>
#include <unistd.h>
#endif

#define FLOW_LUA_ABI_VERSION 3u

#define FLOW_LUA_OK 0
#define FLOW_LUA_ERR (-1)
#define FLOW_LUA_ERR_TIMEOUT (-2)
#define FLOW_LUA_ERR_CANCELLED (-3)
#define FLOW_LUA_ERR_INVALID (-4)
#define FLOW_LUA_ERR_OOM (-5)

#define FLOW_LUA_MAX_ERR 2048
/* Returned by host.call_fn when `out_cap` is too small; bridge grows call_buf and retries. */
#define FLOW_LUA_CALL_TOO_SMALL (-10)

typedef struct FlowLuaHost {
    void *opaque;
    void (*log_fn)(void *opaque, int32_t level, const char *msg, size_t len);
    int32_t (*sleep_fn)(void *opaque, int32_t ms);
    double (*now_ms_fn)(void *opaque);
    int32_t (*cancelled_fn)(void *opaque);
    int32_t (*tap_hit_fn)(void *opaque, uint64_t hit_id);
    int32_t (*tap_roi_fn)(void *opaque, int32_t x, int32_t y, int32_t w, int32_t h);
    int32_t (*swipe_fn)(void *opaque, double x1, double y1, double x2, double y2,
                        int32_t ms, int32_t hold_ms);
    int32_t (*call_fn)(void *opaque, const char *op, size_t op_len,
                       const char *args, size_t args_len,
                       char *out, size_t out_cap, size_t *out_len);
} FlowLuaHost;

typedef struct FlowLuaLanesView {
    const int32_t *in_i;
    const double *in_f;
    const uint8_t *in_b;
    int32_t *out_i;
    double *out_f;
    int32_t *out_count;
    /* v2+: script integer return value of last call (0 if absent). */
    int32_t *out_ret;
    /* v2+: generic shared result area written by host callbacks, read by script. */
    int32_t *q_i;
    double *q_f;
    uint8_t *q_b;
    uint32_t in_i_cap;
    uint32_t in_f_cap;
    uint32_t in_b_cap;
    uint32_t out_i_cap;
    uint32_t out_f_cap;
    uint32_t q_i_cap;
    uint32_t q_f_cap;
    uint32_t q_b_cap;
} FlowLuaLanesView;

typedef struct FlowLuaVm FlowLuaVm;

struct FlowLuaVm {
    lua_State *L;
    FlowLuaHost host;
    FlowLuaLanesView lanes;
    int lanes_bound;

    uint64_t mem_limit;
    size_t mem_used;
    int limit_hit;

    uint64_t timeout_ms;
    uint64_t deadline_ms;
    volatile long interrupted;      // 0 none, 1 cancelled, 2 timeout
    volatile long cancel_requested;
    int in_call;

    int module_ref;
    int cache_ref;
    int bind_ref;
    int json_null_ref;
    int json_array_mt_ref;
    int json_object_mt_ref;
    int loaded_once;

    FlowLuaVm *active_next;
    int on_active;

    /* Reusable host.call output buffer (task-thread exclusive). */
    char *call_buf;
    size_t call_buf_cap;

    /* Reusable scratch buffer for JSON string unescaping. */
    char *json_tmp;
    size_t json_tmp_cap;

    char err[FLOW_LUA_MAX_ERR];
};

/* ------------------------------------------------------------------ */
/* Atomics + Global lock + event-driven watchdog.                      */
/* ------------------------------------------------------------------ */

static long atomic_load_l(const volatile long *p) {
#if defined(_WIN32)
    return InterlockedCompareExchange((volatile long *)p, 0, 0);
#else
    return __atomic_load_n(p, __ATOMIC_ACQUIRE);
#endif
}

static void atomic_store_l(volatile long *p, long v) {
#if defined(_WIN32)
    InterlockedExchange(p, v);
#else
    __atomic_store_n(p, v, __ATOMIC_RELEASE);
#endif
}

#if defined(_WIN32)

static CRITICAL_SECTION g_lock;
static FlowLuaVm *g_active = NULL;
static HANDLE g_wake = NULL;
static INIT_ONCE g_once = INIT_ONCE_STATIC_INIT;

static DWORD WINAPI watchdog_main(LPVOID arg);

static BOOL CALLBACK init_once_cb(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once;
    (void)param;
    (void)ctx;
    InitializeCriticalSection(&g_lock);
    g_wake = CreateEventW(NULL, FALSE, FALSE, NULL);
    HANDLE h = CreateThread(NULL, 1024 * 1024, watchdog_main, NULL, 0, NULL);
    if (h) CloseHandle(h);
    return TRUE;
}

static void ensure_globals(void) {
    InitOnceExecuteOnce(&g_once, init_once_cb, NULL, NULL);
}

static uint64_t now_ms(void) {
    return (uint64_t)GetTickCount64();
}

#else

static void ensure_globals(void) {}

static uint64_t now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u;
}

#endif

/* ------------------------------------------------------------------ */
/* Error helpers.                                                      */
/* ------------------------------------------------------------------ */

static void clear_err(FlowLuaVm *vm) {
    vm->err[0] = '\0';
}

static void set_err(FlowLuaVm *vm, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(vm->err, sizeof(vm->err), fmt, ap);
    va_end(ap);
    vm->err[sizeof(vm->err) - 1] = '\0';
}

static void set_err_from_lua(FlowLuaVm *vm, lua_State *L, int idx) {
    size_t len = 0;
    const char *msg = lua_tolstring(L, idx, &len);
    if (!msg) {
        set_err(vm, "(non-string Lua error)");
        return;
    }
    if (len >= sizeof(vm->err)) len = sizeof(vm->err) - 1;
    memcpy(vm->err, msg, len);
    vm->err[len] = '\0';
}

/* ------------------------------------------------------------------ */
/* Allocator with memory budget.                                       */
/* ------------------------------------------------------------------ */

static void *lua_alloc(void *ud, void *ptr, size_t osize, size_t nsize) {
    FlowLuaVm *vm = (FlowLuaVm *)ud;
    if (nsize == 0) {
        if (ptr) {
            if (osize <= vm->mem_used) vm->mem_used -= osize;
            else vm->mem_used = 0;
            free(ptr);
        }
        return NULL;
    }
    size_t old_size = ptr ? osize : 0;
    if (nsize > old_size) {
        size_t delta = nsize - old_size;
        if (vm->mem_limit > 0 && (vm->mem_used > vm->mem_limit ||
                                  delta > vm->mem_limit - vm->mem_used)) {
            vm->limit_hit = 1;
            return NULL;
        }
    }
    void *np = realloc(ptr, nsize);
    if (!np) {
        vm->limit_hit = 1;
        return NULL;
    }
    if (nsize > old_size) vm->mem_used += nsize - old_size;
    else vm->mem_used -= old_size - nsize;
    return np;
}

static FlowLuaVm *vm_of(lua_State *L) {
    void *ud = NULL;
    lua_getallocf(L, &ud);
    return (FlowLuaVm *)ud;
}

/* ------------------------------------------------------------------ */
/* Error handler with traceback.                                       */
/* ------------------------------------------------------------------ */

static int msgh(lua_State *L) {
    FlowLuaVm *vm = vm_of(L);
    if (vm && (vm->limit_hit ||
               (vm->mem_limit > 0 && vm->mem_used * 10 > vm->mem_limit * 9))) {
        if (lua_isstring(L, 1)) return 1;
        lua_pushliteral(L, "out of memory");
        return 1;
    }
    const char *msg = lua_tostring(L, 1);
    if (msg == NULL) {
        if (lua_isnoneornil(L, 1)) {
            lua_pushliteral(L, "(error object is nil)");
        } else {
            lua_pushliteral(L, "(error object is not a string: ");
            lua_pushvalue(L, 1);
            lua_pushliteral(L, ")");
            lua_concat(L, 3);
        }
    } else {
        luaL_traceback(L, L, msg, 1);
    }
    return 1;
}

/* ------------------------------------------------------------------ */
/* Watchdog / interruption.                                            */
/* ------------------------------------------------------------------ */

static void async_interrupt_hook(lua_State *L, lua_Debug *ar) {
    (void)ar;
    FlowLuaVm *vm = vm_of(L);
    if (!vm) return;
    lua_sethook(L, NULL, 0, 0);
    if (atomic_load_l(&vm->interrupted) == 1) {
        luaL_error(L, "flow lua: cancelled");
    } else {
        luaL_error(L, "flow lua: timeout");
    }
}

static void active_remove_locked(FlowLuaVm *vm) {
    if (!vm->on_active) return;
    FlowLuaVm **pp = &g_active;
    while (*pp) {
        if (*pp == vm) {
            *pp = vm->active_next;
            break;
        }
        pp = &(*pp)->active_next;
    }
    vm->on_active = 0;
    vm->active_next = NULL;
}

static void active_remove(FlowLuaVm *vm) {
#if defined(_WIN32)
    EnterCriticalSection(&g_lock);
    active_remove_locked(vm);
    LeaveCriticalSection(&g_lock);
#else
    (void)vm;
#endif
}

#if defined(_WIN32)
static DWORD WINAPI watchdog_main(LPVOID arg) {
    (void)arg;
    for (;;) {
        DWORD wait_ms = INFINITE;
        EnterCriticalSection(&g_lock);
        uint64_t now = now_ms();
        for (FlowLuaVm *vm = g_active; vm; vm = vm->active_next) {
            if (atomic_load_l(&vm->interrupted)) continue;
            long reason = 0;
            if (atomic_load_l(&vm->cancel_requested)) reason = 1;
            else if (vm->deadline_ms != 0 && now >= vm->deadline_ms) reason = 2;
            if (reason) {
                atomic_store_l(&vm->interrupted, reason);
                if (vm->L) {
                    lua_sethook(vm->L, async_interrupt_hook, LUA_MASKCOUNT, 1);
                }
            } else if (vm->deadline_ms != 0) {
                uint64_t delta = vm->deadline_ms > now ? vm->deadline_ms - now : 1;
                if (delta > 0xFFFFFFFEull) delta = 0xFFFFFFFEull;
                if (wait_ms == INFINITE || (DWORD)delta < wait_ms) wait_ms = (DWORD)delta;
            }
        }
        LeaveCriticalSection(&g_lock);
        WaitForSingleObject(g_wake, wait_ms);
    }
    return 0;
}
#endif

static int exec_begin(FlowLuaVm *vm) {
    if (vm->in_call) {
        set_err(vm, "reentrant call into flow lua vm");
        return -1;
    }
    clear_err(vm);
    vm->in_call = 1;
    vm->limit_hit = 0;
    uint64_t deadline = vm->timeout_ms ? (now_ms() + vm->timeout_ms) : 0;
    int pre_cancelled = (vm->host.cancelled_fn && vm->host.cancelled_fn(vm->host.opaque)) ? 1 : 0;
#if defined(_WIN32)
    EnterCriticalSection(&g_lock);
    vm->deadline_ms = deadline;
    atomic_store_l(&vm->interrupted, 0);
    if (atomic_load_l(&vm->cancel_requested) || pre_cancelled) {
        atomic_store_l(&vm->interrupted, 1);
        LeaveCriticalSection(&g_lock);
        return 0;
    }
    vm->active_next = g_active;
    g_active = vm;
    vm->on_active = 1;
    if (g_wake) SetEvent(g_wake);
    LeaveCriticalSection(&g_lock);
#else
    vm->deadline_ms = deadline;
    atomic_store_l(&vm->interrupted, (atomic_load_l(&vm->cancel_requested) || pre_cancelled) ? 1 : 0);
#endif
    return 0;
}

static void exec_end(FlowLuaVm *vm) {
#if defined(_WIN32)
    EnterCriticalSection(&g_lock);
    active_remove_locked(vm);
    if (vm->L) lua_sethook(vm->L, NULL, 0, 0);
    vm->deadline_ms = 0;
    atomic_store_l(&vm->cancel_requested, 0);
    if (g_wake) SetEvent(g_wake);
    LeaveCriticalSection(&g_lock);
#else
    if (vm->L) lua_sethook(vm->L, NULL, 0, 0);
    vm->deadline_ms = 0;
    atomic_store_l(&vm->cancel_requested, 0);
#endif
    vm->in_call = 0;
}

static void collect_after_error(FlowLuaVm *vm) {
    if (vm->L) lua_gc(vm->L, LUA_GCCOLLECT, 0);
}

static int status_from(FlowLuaVm *vm, int lua_rc) {
    long intr = atomic_load_l(&vm->interrupted);
    if (intr == 1) return FLOW_LUA_ERR_CANCELLED;
    if (intr == 2) return FLOW_LUA_ERR_TIMEOUT;
    if (vm->limit_hit) return FLOW_LUA_ERR_OOM;
    if (lua_rc != 0) return FLOW_LUA_ERR;
    return FLOW_LUA_OK;
}

static void set_interrupt_err(FlowLuaVm *vm, int status) {
    if (vm->err[0] != '\0') return;
    if (status == FLOW_LUA_ERR_TIMEOUT) set_err(vm, "flow lua: timeout");
    else if (status == FLOW_LUA_ERR_CANCELLED) set_err(vm, "flow lua: cancelled");
    else if (status == FLOW_LUA_ERR_OOM) set_err(vm, "flow lua: out of memory");
}

/* ------------------------------------------------------------------ */
/* Reusable byte buffer + native C JSON codec.                         */
/* ------------------------------------------------------------------ */

typedef struct FlowJsonBuf {
    char *data;
    size_t len;
    size_t cap;
    int heap;
} FlowJsonBuf;

static int flow_jbuf_reserve(FlowJsonBuf *b, size_t extra) {
    if (extra > SIZE_MAX - b->len - 1) return 0;
    size_t need = b->len + extra + 1;
    if (need <= b->cap) return 1;
    size_t nc = b->cap ? b->cap : 256;
    while (nc < need) {
        if (nc > SIZE_MAX / 2) { nc = need; break; }
        nc *= 2;
    }
    char *p;
    if (b->heap) {
        p = (char *)realloc(b->data, nc);
    } else {
        p = (char *)malloc(nc);
        if (p && b->len > 0) memcpy(p, b->data, b->len);
    }
    if (!p) return 0;
    b->data = p;
    b->cap = nc;
    b->heap = 1;
    b->data[b->len] = '\0';
    return 1;
}

static int flow_jbuf_append(FlowJsonBuf *b, const char *s, size_t n) {
    if (n == 0) return 1;
    if (!flow_jbuf_reserve(b, n)) return 0;
    memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
    return 1;
}

static int flow_jbuf_putc(FlowJsonBuf *b, char c) {
    if (!flow_jbuf_reserve(b, 1)) return 0;
    b->data[b->len++] = c;
    b->data[b->len] = '\0';
    return 1;
}

static void flow_jbuf_free(FlowJsonBuf *b) {
    if (b->heap && b->data) free(b->data);
    b->data = NULL;
    b->len = 0;
    b->cap = 0;
    b->heap = 0;
}

/* ---- JSON decode: recursive descent straight onto Lua stack. ---- */

typedef struct FlowJsonParser {
    FlowLuaVm *vm;
    const char *s;
    size_t len;
    size_t pos;
    int depth;
    int typed;
    int err;
    char err_msg[128];
} FlowJsonParser;

static void fj_fail(FlowJsonParser *p, const char *msg) {
    if (!p->err) {
        p->err = 1;
        snprintf(p->err_msg, sizeof(p->err_msg), "json: %s at byte %zu", msg, p->pos + 1);
    }
}

static void fj_skip_ws(FlowJsonParser *p) {
    const char *s = p->s;
    size_t pos = p->pos;
    size_t len = p->len;
    while (pos < len) {
        char c = s[pos];
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') pos++;
        else break;
    }
    p->pos = pos;
}

static int fj_hex4(const char *s, unsigned *out) {
    unsigned v = 0;
    for (int i = 0; i < 4; i++) {
        unsigned char c = (unsigned char)s[i];
        v <<= 4;
        if (c >= '0' && c <= '9') v |= (unsigned)(c - '0');
        else if (c >= 'a' && c <= 'f') v |= (unsigned)(c - 'a' + 10);
        else if (c >= 'A' && c <= 'F') v |= (unsigned)(c - 'A' + 10);
        else return 0;
    }
    *out = v;
    return 1;
}

static size_t fj_utf8_encode(unsigned cp, char *out) {
    if (cp < 0x80) {
        out[0] = (char)cp;
        return 1;
    } else if (cp < 0x800) {
        out[0] = (char)(0xC0 | (cp >> 6));
        out[1] = (char)(0x80 | (cp & 0x3F));
        return 2;
    } else if (cp < 0x10000) {
        out[0] = (char)(0xE0 | (cp >> 12));
        out[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    }
    out[0] = (char)(0xF0 | (cp >> 18));
    out[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    out[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
    out[3] = (char)(0x80 | (cp & 0x3F));
    return 4;
}

static char *fj_scratch(FlowLuaVm *vm, size_t need) {
    if (vm && need <= vm->json_tmp_cap) return vm->json_tmp;
    size_t nc = (vm && vm->json_tmp_cap) ? vm->json_tmp_cap : 256;
    while (nc < need) {
        if (nc > SIZE_MAX / 2) { nc = need; break; }
        nc *= 2;
    }
    if (!vm) return (char *)malloc(need);
    char *np = (char *)realloc(vm->json_tmp, nc);
    if (!np) return NULL;
    vm->json_tmp = np;
    vm->json_tmp_cap = nc;
    return np;
}

static int fj_parse_string(lua_State *L, FlowJsonParser *p) {
    if (p->pos >= p->len || p->s[p->pos] != '"') {
        fj_fail(p, "expected string");
        return 0;
    }
    size_t i = p->pos + 1;
    size_t start = i;
    int has_escape = 0;
    while (i < p->len) {
        unsigned char c = (unsigned char)p->s[i];
        if (c == '"') break;
        if (c == '\\') {
            has_escape = 1;
            if (i + 1 >= p->len) { p->pos = i; fj_fail(p, "unterminated escape"); return 0; }
            char e = p->s[i + 1];
            if (e == 'u') {
                if (i + 6 > p->len) { p->pos = i; fj_fail(p, "bad \\u escape"); return 0; }
                unsigned tmp;
                if (!fj_hex4(p->s + i + 2, &tmp)) { p->pos = i; fj_fail(p, "bad \\u escape"); return 0; }
                i += 6;
            } else if (e == '"' || e == '\\' || e == '/' || e == 'b' || e == 'f' ||
                       e == 'n' || e == 'r' || e == 't') {
                i += 2;
            } else {
                p->pos = i;
                fj_fail(p, "bad escape");
                return 0;
            }
        } else if (c < 0x20) {
            p->pos = i;
            fj_fail(p, "control char in string");
            return 0;
        } else {
            i++;
        }
    }
    if (i >= p->len || p->s[i] != '"') {
        p->pos = i;
        fj_fail(p, "unterminated string");
        return 0;
    }
    size_t slen = i - start;
    if (!has_escape) {
        lua_pushlstring(L, p->s + start, slen);
        p->pos = i + 1;
        return 1;
    }
    char *out = fj_scratch(p->vm, slen + 1);
    if (!out) { fj_fail(p, "out of memory"); return 0; }
    size_t olen = 0;
    size_t j = start;
    while (j < i) {
        unsigned char c = (unsigned char)p->s[j];
        if (c != '\\') {
            out[olen++] = (char)c;
            j++;
            continue;
        }
        char e = p->s[j + 1];
        j += 2;
        switch (e) {
            case '"': out[olen++] = '"'; break;
            case '\\': out[olen++] = '\\'; break;
            case '/': out[olen++] = '/'; break;
            case 'b': out[olen++] = '\b'; break;
            case 'f': out[olen++] = '\f'; break;
            case 'n': out[olen++] = '\n'; break;
            case 'r': out[olen++] = '\r'; break;
            case 't': out[olen++] = '\t'; break;
            case 'u': {
                unsigned cp = 0;
                if (j + 4 > i || !fj_hex4(p->s + j, &cp)) {
                    if (!p->vm) free(out);
                    p->pos = j;
                    fj_fail(p, "bad \\u escape");
                    return 0;
                }
                j += 4;
                if (cp >= 0xD800 && cp <= 0xDBFF) {
                    if (j + 6 <= i && p->s[j] == '\\' && p->s[j + 1] == 'u') {
                        unsigned lo = 0;
                        if (fj_hex4(p->s + j + 2, &lo) && lo >= 0xDC00 && lo <= 0xDFFF) {
                            cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                            j += 6;
                        }
                    }
                }
                if (cp >= 0xD800 && cp <= 0xDFFF) cp = 0xFFFD;
                olen += fj_utf8_encode(cp, out + olen);
                break;
            }
            default:
                if (!p->vm) free(out);
                p->pos = j;
                fj_fail(p, "bad escape");
                return 0;
        }
    }
    lua_pushlstring(L, out, olen);
    if (!p->vm) free(out);
    p->pos = i + 1;
    return 1;
}

static int fj_parse_number(lua_State *L, FlowJsonParser *p) {
    size_t start = p->pos;
    size_t i = start;
    const char *s = p->s;
    size_t len = p->len;
    if (i < len && s[i] == '-') i++;
    if (i >= len) { fj_fail(p, "bad number"); return 0; }
    if (s[i] == '0') {
        i++;
    } else if (s[i] >= '1' && s[i] <= '9') {
        i++;
        while (i < len && s[i] >= '0' && s[i] <= '9') i++;
    } else {
        fj_fail(p, "unexpected char");
        return 0;
    }
    if (i < len && s[i] == '.') {
        i++;
        if (i >= len || s[i] < '0' || s[i] > '9') { fj_fail(p, "bad number"); return 0; }
        while (i < len && s[i] >= '0' && s[i] <= '9') i++;
    }
    if (i < len && (s[i] == 'e' || s[i] == 'E')) {
        i++;
        if (i < len && (s[i] == '+' || s[i] == '-')) i++;
        if (i >= len || s[i] < '0' || s[i] > '9') { fj_fail(p, "bad number"); return 0; }
        while (i < len && s[i] >= '0' && s[i] <= '9') i++;
    }
    size_t n = i - start;
    if (n == 0 || n >= 64) { fj_fail(p, "number too long"); return 0; }
    char tmp[64];
    memcpy(tmp, s + start, n);
    tmp[n] = '\0';
    char *endp = NULL;
    double v = strtod(tmp, &endp);
    if (endp != tmp + n) { fj_fail(p, "bad number"); return 0; }
    lua_pushnumber(L, (lua_Number)v);
    p->pos = i;
    return 1;
}

static int fj_parse_value(lua_State *L, FlowJsonParser *p);

static int fj_parse_array(lua_State *L, FlowJsonParser *p) {
    if (p->depth >= 128) { fj_fail(p, "nesting too deep"); return 0; }
    p->depth++;
    p->pos++; /* '[' */
    lua_newtable(L);
    if (p->typed && p->vm && p->vm->json_array_mt_ref != LUA_NOREF) {
        lua_rawgeti(L, LUA_REGISTRYINDEX, p->vm->json_array_mt_ref);
        lua_setmetatable(L, -2);
    }
    fj_skip_ws(p);
    if (p->pos < p->len && p->s[p->pos] == ']') {
        p->pos++;
        p->depth--;
        return 1;
    }
    int idx = 1;
    for (;;) {
        if (!fj_parse_value(L, p)) { p->depth--; return 0; }
        lua_rawseti(L, -2, idx++);
        fj_skip_ws(p);
        if (p->pos >= p->len) { fj_fail(p, "unterminated array"); p->depth--; return 0; }
        char c = p->s[p->pos++];
        if (c == ']') break;
        if (c != ',') { fj_fail(p, "expected , or ] in array"); p->depth--; return 0; }
        fj_skip_ws(p);
        if (p->pos < p->len && p->s[p->pos] == ']') {
            fj_fail(p, "trailing comma in array");
            p->depth--;
            return 0;
        }
    }
    p->depth--;
    return 1;
}

static int fj_parse_object(lua_State *L, FlowJsonParser *p) {
    if (p->depth >= 128) { fj_fail(p, "nesting too deep"); return 0; }
    p->depth++;
    p->pos++; /* '{' */
    lua_newtable(L);
    if (p->typed && p->vm && p->vm->json_object_mt_ref != LUA_NOREF) {
        lua_rawgeti(L, LUA_REGISTRYINDEX, p->vm->json_object_mt_ref);
        lua_setmetatable(L, -2);
    }
    fj_skip_ws(p);
    if (p->pos < p->len && p->s[p->pos] == '}') {
        p->pos++;
        p->depth--;
        return 1;
    }
    for (;;) {
        fj_skip_ws(p);
        if (!fj_parse_string(L, p)) { p->depth--; return 0; }
        fj_skip_ws(p);
        if (p->pos >= p->len || p->s[p->pos] != ':') {
            fj_fail(p, "expected :");
            p->depth--;
            return 0;
        }
        p->pos++;
        if (!fj_parse_value(L, p)) { p->depth--; return 0; }
        lua_rawset(L, -3);
        fj_skip_ws(p);
        if (p->pos >= p->len) { fj_fail(p, "unterminated object"); p->depth--; return 0; }
        char c = p->s[p->pos++];
        if (c == '}') break;
        if (c != ',') { fj_fail(p, "expected , or } in object"); p->depth--; return 0; }
        fj_skip_ws(p);
        if (p->pos < p->len && p->s[p->pos] == '}') {
            fj_fail(p, "trailing comma in object");
            p->depth--;
            return 0;
        }
    }
    p->depth--;
    return 1;
}

static int fj_parse_value(lua_State *L, FlowJsonParser *p) {
    if (p->err) return 0;
    if (!lua_checkstack(L, 8)) { fj_fail(p, "lua stack overflow"); return 0; }
    fj_skip_ws(p);
    if (p->pos >= p->len) { fj_fail(p, "unexpected end"); return 0; }
    char c = p->s[p->pos];
    if (c == '{') return fj_parse_object(L, p);
    if (c == '[') return fj_parse_array(L, p);
    if (c == '"') return fj_parse_string(L, p);
    if (c == 't') {
        if (p->pos + 4 <= p->len && memcmp(p->s + p->pos, "true", 4) == 0) {
            p->pos += 4;
            lua_pushboolean(L, 1);
            return 1;
        }
        fj_fail(p, "invalid literal");
        return 0;
    }
    if (c == 'f') {
        if (p->pos + 5 <= p->len && memcmp(p->s + p->pos, "false", 5) == 0) {
            p->pos += 5;
            lua_pushboolean(L, 0);
            return 1;
        }
        fj_fail(p, "invalid literal");
        return 0;
    }
    if (c == 'n') {
        if (p->pos + 4 <= p->len && memcmp(p->s + p->pos, "null", 4) == 0) {
            p->pos += 4;
            if (p->typed && p->vm && p->vm->json_null_ref != LUA_NOREF) {
                lua_rawgeti(L, LUA_REGISTRYINDEX, p->vm->json_null_ref);
            } else {
                lua_pushnil(L);
            }
            return 1;
        }
        fj_fail(p, "invalid literal");
        return 0;
    }
    return fj_parse_number(L, p);
}

static int flow_lua_json_decode_impl(lua_State *L, FlowLuaVm *vm, const char *s, size_t len,
                                     int typed, char *err_out, size_t err_cap) {
    int base = lua_gettop(L);
    FlowJsonParser p;
    p.vm = vm;
    p.s = s;
    p.len = len;
    p.pos = 0;
    p.depth = 0;
    p.typed = typed;
    p.err = 0;
    p.err_msg[0] = '\0';
    fj_skip_ws(&p);
    if (p.pos >= len) {
        if (err_out && err_cap > 0) snprintf(err_out, err_cap, "json: unexpected end at byte 1");
        return 0;
    }
    if (!fj_parse_value(L, &p)) {
        lua_settop(L, base);
        if (err_out && err_cap > 0) {
            snprintf(err_out, err_cap, "%s", p.err_msg[0] ? p.err_msg : "json: decode error");
        }
        return 0;
    }
    fj_skip_ws(&p);
    if (p.err || p.pos != len) {
        lua_settop(L, base);
        if (err_out && err_cap > 0) {
            snprintf(err_out, err_cap, "json: trailing data at byte %zu", p.pos + 1);
        }
        return 0;
    }
    if (vm && vm->json_tmp_cap > 1024u * 1024u) {
        free(vm->json_tmp);
        vm->json_tmp = NULL;
        vm->json_tmp_cap = 0;
    }
    return 1;
}

/* ---- JSON encode: Lua values -> deterministic compact JSON. ---- */

typedef struct FlowJsonEntry {
    size_t key_off;
    size_t klen;
    size_t val_off;
    size_t vlen;
    /* 0 = string key, 1 = number key, 2 = pre-encoded value. */
    int kind;
    double num_key;
} FlowJsonEntry;

typedef struct FlowJsonEncodeCtx {
    FlowLuaVm *vm;
    FlowJsonBuf out;
    const void *tables[128];
    const char *sort_key_base;
    int depth;
    int err;
} FlowJsonEncodeCtx;

static int ej_write_string(FlowJsonBuf *b, const char *s, size_t n) {
    if (!flow_jbuf_putc(b, '"')) return 0;
    size_t chunk = 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        const char *esc = NULL;
        char ubuf[8];
        size_t elen = 0;
        switch (c) {
            case '"': esc = "\\\""; elen = 2; break;
            case '\\': esc = "\\\\"; elen = 2; break;
            case '\b': esc = "\\b"; elen = 2; break;
            case '\f': esc = "\\f"; elen = 2; break;
            case '\n': esc = "\\n"; elen = 2; break;
            case '\r': esc = "\\r"; elen = 2; break;
            case '\t': esc = "\\t"; elen = 2; break;
            default:
                if (c < 0x20) {
                    snprintf(ubuf, sizeof(ubuf), "\\u%04x", (unsigned)c);
                    esc = ubuf;
                    elen = 6;
                }
                break;
        }
        if (esc) {
            if (i > chunk && !flow_jbuf_append(b, s + chunk, i - chunk)) return 0;
            if (!flow_jbuf_append(b, esc, elen)) return 0;
            chunk = i + 1;
        }
    }
    if (n > chunk && !flow_jbuf_append(b, s + chunk, n - chunk)) return 0;
    return flow_jbuf_putc(b, '"');
}

static int ej_entry_lt(const FlowJsonEntry *ea, const FlowJsonEntry *eb, const char *base) {
    const char *ka = base + ea->key_off;
    const char *kb = base + eb->key_off;
    size_t min = ea->klen < eb->klen ? ea->klen : eb->klen;
    int c = min ? memcmp(ka, kb, min) : 0;
    if (c != 0) return c < 0;
    return ea->klen < eb->klen;
}

static void ej_sort_entries(FlowJsonEntry *arr, size_t n, const char *base) {
    if (n <= 1) return;
    if (n <= 16) {
        for (size_t i = 1; i < n; i++) {
            FlowJsonEntry key = arr[i];
            size_t j = i;
            while (j > 0 && ej_entry_lt(&key, &arr[j - 1], base)) {
                arr[j] = arr[j - 1];
                j--;
            }
            arr[j] = key;
        }
        return;
    }
    /* Median-of-three quicksort (thread-safe, zero global state). */
    size_t lo = 0, hi = n - 1;
    size_t mid = lo + (hi - lo) / 2;
    if (ej_entry_lt(&arr[mid], &arr[lo], base)) { FlowJsonEntry t = arr[lo]; arr[lo] = arr[mid]; arr[mid] = t; }
    if (ej_entry_lt(&arr[hi], &arr[lo], base)) { FlowJsonEntry t = arr[lo]; arr[lo] = arr[hi]; arr[hi] = t; }
    if (ej_entry_lt(&arr[hi], &arr[mid], base)) { FlowJsonEntry t = arr[mid]; arr[mid] = arr[hi]; arr[hi] = t; }
    FlowJsonEntry pivot = arr[mid];
    size_t i = lo, j = hi;
    for (;;) {
        while (ej_entry_lt(&arr[i], &pivot, base)) i++;
        while (ej_entry_lt(&pivot, &arr[j], base)) j--;
        if (i >= j) break;
        FlowJsonEntry t = arr[i]; arr[i] = arr[j]; arr[j] = t;
        i++;
        j--;
    }
    ej_sort_entries(arr, j + 1, base);
    ej_sort_entries(arr + j + 1, n - (j + 1), base);
}

/* Returns: 0 = plain table, 1 = array_mt, 2 = object_mt, 3 = json_null sentinel. */
static int ej_table_tag(lua_State *L, FlowLuaVm *vm, int idx) {
    if (!vm) return 0;
    if (vm->json_null_ref != LUA_NOREF) {
        lua_rawgeti(L, LUA_REGISTRYINDEX, vm->json_null_ref);
        int is_null = lua_rawequal(L, idx, -1);
        lua_pop(L, 1);
        if (is_null) return 3;
    }
    if (!lua_getmetatable(L, idx)) return 0;
    int tag = 0;
    if (vm->json_array_mt_ref != LUA_NOREF) {
        lua_rawgeti(L, LUA_REGISTRYINDEX, vm->json_array_mt_ref);
        if (lua_rawequal(L, -2, -1)) tag = 1;
        lua_pop(L, 1);
    }
    if (tag == 0 && vm->json_object_mt_ref != LUA_NOREF) {
        lua_rawgeti(L, LUA_REGISTRYINDEX, vm->json_object_mt_ref);
        if (lua_rawequal(L, -2, -1)) tag = 2;
        lua_pop(L, 1);
    }
    lua_pop(L, 1);
    return tag;
}

static int ej_value(lua_State *L, FlowJsonEncodeCtx *ctx, int idx);

static int ej_tostring_value(lua_State *L, FlowJsonEncodeCtx *ctx, int idx) {
    int abs_idx = idx > 0 ? idx : lua_gettop(L) + idx + 1;
    lua_getglobal(L, "tostring");
    lua_pushvalue(L, abs_idx);
    if (lua_pcall(L, 1, 1, 0) != 0) {
        lua_pop(L, 1);
        ctx->err = 1;
        return 0;
    }
    size_t n = 0;
    const char *s = lua_tolstring(L, -1, &n);
    int ok = s && ej_write_string(&ctx->out, s, n);
    lua_pop(L, 1);
    if (!ok) ctx->err = 1;
    return ok;
}

static int ej_value(lua_State *L, FlowJsonEncodeCtx *ctx, int idx) {
    if (ctx->err) return 0;
    if (!lua_checkstack(L, 8)) { ctx->err = 1; return 0; }
    int abs_idx = idx > 0 ? idx : lua_gettop(L) + idx + 1;
    int t = lua_type(L, abs_idx);
    switch (t) {
        case LUA_TNONE:
        case LUA_TNIL:
            return flow_jbuf_append(&ctx->out, "null", 4);
        case LUA_TBOOLEAN: {
            int bv = lua_toboolean(L, abs_idx);
            return flow_jbuf_append(&ctx->out, bv ? "true" : "false", bv ? 4 : 5);
        }
        case LUA_TNUMBER: {
            double v = (double)lua_tonumber(L, abs_idx);
            char tmp[64];
            if (!isfinite(v)) {
                return flow_jbuf_append(&ctx->out, "null", 4);
            }
            if (floor(v) == v && v >= -9007199254740992.0 && v <= 9007199254740992.0) {
                snprintf(tmp, sizeof(tmp), "%lld", (long long)v);
            } else {
                snprintf(tmp, sizeof(tmp), "%.17g", v);
            }
            return flow_jbuf_append(&ctx->out, tmp, strlen(tmp));
        }
        case LUA_TSTRING: {
            size_t n = 0;
            const char *s = lua_tolstring(L, abs_idx, &n);
            return ej_write_string(&ctx->out, s, n);
        }
        case LUA_TTABLE: {
            int tag = ej_table_tag(L, ctx->vm, abs_idx);
            if (tag == 3) {
                return flow_jbuf_append(&ctx->out, "null", 4);
            }
            if (ctx->depth >= 120) { ctx->err = 1; return 0; }
            const void *ptr = lua_topointer(L, abs_idx);
            for (int i = 0; i < ctx->depth; i++) {
                if (ctx->tables[i] == ptr) { ctx->err = 1; return 0; }
            }
            ctx->tables[ctx->depth++] = ptr;

            size_t arr_len = lua_objlen(L, abs_idx);
            int encode_as_array = 0;
            if (tag == 1) {
                encode_as_array = 1;
            } else if (tag == 0 && arr_len > 0) {
                size_t pair_count = 0;
                int all_seq = 1;
                lua_pushnil(L);
                while (lua_next(L, abs_idx) != 0) {
                    pair_count++;
                    if (lua_type(L, -2) != LUA_TNUMBER) {
                        all_seq = 0;
                    } else {
                        double kv = (double)lua_tonumber(L, -2);
                        if (!isfinite(kv) || kv < 1.0 || kv > (double)arr_len || floor(kv) != kv) {
                            all_seq = 0;
                        }
                    }
                    lua_pop(L, 1);
                }
                if (all_seq && pair_count == arr_len) {
                    encode_as_array = 1;
                }
            }

            if (encode_as_array) {
                if (!flow_jbuf_putc(&ctx->out, '[')) { ctx->depth--; ctx->err = 1; return 0; }
                for (size_t i = 1; i <= arr_len; i++) {
                    if (i > 1 && !flow_jbuf_putc(&ctx->out, ',')) { ctx->depth--; ctx->err = 1; return 0; }
                    lua_rawgeti(L, abs_idx, (int)i);
                    int top = lua_gettop(L);
                    if (!ej_value(L, ctx, top)) {
                        lua_pop(L, 1);
                        ctx->depth--;
                        return 0;
                    }
                    lua_pop(L, 1);
                }
                if (!flow_jbuf_putc(&ctx->out, ']')) { ctx->depth--; ctx->err = 1; return 0; }
                ctx->depth--;
                return 1;
            }

            /* Object encoding: stack array for <= 32 entries, single contiguous key/val buffers. */
            FlowJsonEntry stack_entries[32];
            FlowJsonEntry *entries = stack_entries;
            size_t cap = 32;
            size_t count = 0;
            int entries_heap = 0;

            char kstack[512];
            FlowJsonBuf kbuf = { kstack, 0, sizeof(kstack), 0 };
            char vstack[256];
            FlowJsonBuf vbuf = { vstack, 0, sizeof(vstack), 0 };

            int ok = 1;
            lua_pushnil(L);
            while (lua_next(L, abs_idx) != 0) {
                const int kt = lua_type(L, -2);
                double num_key = 0;
                if (kt == LUA_TNUMBER) num_key = (double)lua_tonumber(L, -2);
                /* Push a copy before lua_tolstring so number keys never mutate lua_next cursor. */
                lua_pushvalue(L, -2);
                size_t klen = 0;
                const char *ks = lua_tolstring(L, -1, &klen);
                char numbuf[64];
                if (!ks) {
                    if (kt == LUA_TBOOLEAN) {
                        ks = lua_toboolean(L, -2) ? "true" : "false";
                        klen = strlen(ks);
                    } else {
                        const char *tn = lua_typename(L, kt);
                        snprintf(numbuf, sizeof(numbuf), "%s: %p", tn ? tn : "?", lua_topointer(L, -2));
                        ks = numbuf;
                        klen = strlen(ks);
                    }
                }
                int kind = (kt == LUA_TSTRING) ? 0 : ((kt == LUA_TNUMBER) ? 1 : 2);
                size_t key_off = kbuf.len;
                if (!flow_jbuf_append(&kbuf, ks, klen) || !flow_jbuf_putc(&kbuf, '\0')) {
                    ok = 0;
                }
                size_t val_off = vbuf.len;
                size_t val_len = 0;
                if (ok && kind == 2) {
                    const int vidx = lua_gettop(L) - 1;
                    FlowJsonBuf saved_out = ctx->out;
                    ctx->out = vbuf;
                    int vok = ej_value(L, ctx, vidx);
                    vbuf = ctx->out;
                    ctx->out = saved_out;
                    if (!vok) ok = 0;
                    else val_len = vbuf.len - val_off;
                }
                if (ok) {
                    if (count == cap) {
                        size_t ncap = cap * 2;
                        FlowJsonEntry *ne;
                        if (entries_heap) {
                            ne = (FlowJsonEntry *)realloc(entries, ncap * sizeof(FlowJsonEntry));
                        } else {
                            ne = (FlowJsonEntry *)malloc(ncap * sizeof(FlowJsonEntry));
                            if (ne) memcpy(ne, entries, count * sizeof(FlowJsonEntry));
                        }
                        if (!ne) ok = 0;
                        else { entries = ne; cap = ncap; entries_heap = 1; }
                    }
                    if (ok) {
                        entries[count].key_off = key_off;
                        entries[count].klen = klen;
                        entries[count].val_off = val_off;
                        entries[count].vlen = val_len;
                        entries[count].kind = kind;
                        entries[count].num_key = num_key;
                        count++;
                    }
                }
                lua_pop(L, 1); /* key copy */
                lua_pop(L, 1); /* value */
                if (!ok) {
                    lua_pop(L, 1); /* remaining lua_next key */
                    break;
                }
            }
            if (ok && count > 1) {
                ej_sort_entries(entries, count, kbuf.data);
            }
            if (ok && !flow_jbuf_putc(&ctx->out, '{')) ok = 0;
            for (size_t i = 0; ok && i < count; i++) {
                if (i > 0 && !flow_jbuf_putc(&ctx->out, ',')) { ok = 0; break; }
                const char *kp = kbuf.data + entries[i].key_off;
                if (!ej_write_string(&ctx->out, kp, entries[i].klen)) { ok = 0; break; }
                if (!flow_jbuf_putc(&ctx->out, ':')) { ok = 0; break; }
                if (entries[i].kind == 2) {
                    if (entries[i].vlen > 0 &&
                        !flow_jbuf_append(&ctx->out, vbuf.data + entries[i].val_off, entries[i].vlen)) {
                        ok = 0;
                        break;
                    }
                } else {
                    if (entries[i].kind == 1) lua_pushnumber(L, (lua_Number)entries[i].num_key);
                    else lua_pushlstring(L, kp, entries[i].klen);
                    lua_rawget(L, abs_idx);
                    const int top = lua_gettop(L);
                    const int vok = ej_value(L, ctx, top);
                    lua_pop(L, 1);
                    if (!vok) { ok = 0; break; }
                }
            }
            if (ok && !flow_jbuf_putc(&ctx->out, '}')) ok = 0;

            flow_jbuf_free(&kbuf);
            flow_jbuf_free(&vbuf);
            if (entries_heap) free(entries);
            if (!ok) ctx->err = 1;
            ctx->depth--;
            return ok;
        }
        default:
            return ej_tostring_value(L, ctx, abs_idx);
    }
}

static int lua_json_decode_mode(lua_State *L, int typed) {
    FlowLuaVm *vm = (FlowLuaVm *)lua_touserdata(L, lua_upvalueindex(1));
    if (lua_type(L, 1) != LUA_TSTRING) {
        lua_pushnil(L);
        lua_pushliteral(L, "json: input must be string");
        return 2;
    }
    size_t len = 0;
    const char *s = lua_tolstring(L, 1, &len);
    char err_msg[128];
    if (flow_lua_json_decode_impl(L, vm, s, len, typed, err_msg, sizeof(err_msg))) return 1;
    lua_pushnil(L);
    lua_pushstring(L, err_msg);
    return 2;
}

static int lua_json_decode(lua_State *L) {
    return lua_json_decode_mode(L, 0);
}

static int lua_json_decode_typed(lua_State *L) {
    return lua_json_decode_mode(L, 1);
}

static int lua_json_encode(lua_State *L) {
    FlowLuaVm *vm = (FlowLuaVm *)lua_touserdata(L, lua_upvalueindex(1));
    FlowJsonEncodeCtx ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.vm = vm;
    char stackbuf[512];
    ctx.out.data = stackbuf;
    ctx.out.cap = sizeof(stackbuf);
    ctx.out.len = 0;
    ctx.out.heap = 0;
    if (lua_gettop(L) < 1) lua_pushnil(L);
    int ok = ej_value(L, &ctx, 1);
    if (!ok) {
        flow_jbuf_free(&ctx.out);
        luaL_error(L, "flow json encode failed");
        return 0;
    }
    lua_pushlstring(L, ctx.out.data ? ctx.out.data : "", ctx.out.len);
    flow_jbuf_free(&ctx.out);
    return 1;
}

/* ---- Dynamic host.call / host.call_json / host.callv (C closures). ---- */

static int flow_vm_callbuf_reserve(FlowLuaVm *vm, size_t need) {
    if (need <= vm->call_buf_cap) return 1;
    size_t nc = vm->call_buf_cap ? vm->call_buf_cap : 4096;
    while (nc < need) {
        if (nc > SIZE_MAX / 2) { nc = need; break; }
        nc *= 2;
    }
    char *p = (char *)realloc(vm->call_buf, nc);
    if (!p) return 0;
    vm->call_buf = p;
    vm->call_buf_cap = nc;
    return 1;
}

static void flow_vm_callbuf_maybe_shrink(FlowLuaVm *vm) {
    if (vm->call_buf_cap > 8u * 1024u * 1024u) {
        free(vm->call_buf);
        vm->call_buf = NULL;
        vm->call_buf_cap = 0;
    }
}

static int flow_lua_host_call_fill(FlowLuaVm *vm, const char *op, size_t op_len,
                                   const char *args, size_t args_len, size_t *out_len_out) {
    if (!vm || !vm->host.call_fn) return -1;
    if (!flow_vm_callbuf_reserve(vm, 4096)) return -6;
    for (int attempt = 0; attempt < 16; attempt++) {
        if (vm->call_buf_cap > 64u * 1024u * 1024u) return FLOW_LUA_CALL_TOO_SMALL;
        size_t cap = vm->call_buf_cap;
        size_t out_len = 0;
        int rc = vm->host.call_fn(vm->host.opaque, op, op_len, args, args_len,
                                  vm->call_buf, cap, &out_len);
        if (rc == 0) {
            if (out_len > cap) return -3;
            *out_len_out = out_len;
            return 0;
        }
        if (rc != FLOW_LUA_CALL_TOO_SMALL) return rc;
        size_t next = cap * 2;
        if (next <= cap) next = cap + 16384;
        if (!flow_vm_callbuf_reserve(vm, next)) return -6;
    }
    return FLOW_LUA_CALL_TOO_SMALL;
}

static int lua_host_call(lua_State *L) {
    FlowLuaVm *vm = (FlowLuaVm *)lua_touserdata(L, lua_upvalueindex(1));
    size_t op_len = 0, args_len = 0;
    const char *op = luaL_checklstring(L, 1, &op_len);
    const char *args = luaL_optlstring(L, 2, "", &args_len);
    size_t out_len = 0;
    int rc = flow_lua_host_call_fill(vm, op, op_len, args, args_len, &out_len);
    if (rc != 0) {
        lua_pushnil(L);
        lua_pushinteger(L, (lua_Integer)rc);
        return 2;
    }
    lua_pushlstring(L, vm->call_buf ? vm->call_buf : "", out_len);
    flow_vm_callbuf_maybe_shrink(vm);
    return 1;
}

static int lua_host_call_json(lua_State *L) {
    FlowLuaVm *vm = (FlowLuaVm *)lua_touserdata(L, lua_upvalueindex(1));
    size_t op_len = 0, args_len = 0;
    const char *op = luaL_checklstring(L, 1, &op_len);
    const char *args = luaL_optlstring(L, 2, "", &args_len);
    size_t out_len = 0;
    int rc = flow_lua_host_call_fill(vm, op, op_len, args, args_len, &out_len);
    if (rc != 0) {
        lua_pushnil(L);
        lua_pushinteger(L, (lua_Integer)rc);
        return 2;
    }
    int base = lua_gettop(L);
    if (out_len == 0) {
        lua_pushnil(L);
        lua_pushinteger(L, 0);
        return 2;
    }
    if (!flow_lua_json_decode_impl(L, vm, vm->call_buf, out_len, 0, NULL, 0)) {
        lua_settop(L, base);
        lua_pushnil(L);
        lua_pushinteger(L, -100);
        flow_vm_callbuf_maybe_shrink(vm);
        return 2;
    }
    lua_pushinteger(L, 0);
    flow_vm_callbuf_maybe_shrink(vm);
    return 2;
}

static int lua_host_callv(lua_State *L) {
    FlowLuaVm *vm = (FlowLuaVm *)lua_touserdata(L, lua_upvalueindex(1));
    size_t op_len = 0;
    const char *op = luaL_checklstring(L, 1, &op_len);
    FlowJsonEncodeCtx ectx;
    memset(&ectx, 0, sizeof(ectx));
    ectx.vm = vm;
    char stackbuf[512];
    ectx.out.data = stackbuf;
    ectx.out.cap = sizeof(stackbuf);
    ectx.out.len = 0;
    ectx.out.heap = 0;
    const int top = lua_gettop(L);
    int encoded = 1;
    if (top < 2 || lua_isnil(L, 2)) {
        encoded = flow_jbuf_append(&ectx.out, "{}", 2);
    } else {
        encoded = ej_value(L, &ectx, 2);
    }
    if (!encoded) {
        flow_jbuf_free(&ectx.out);
        lua_pushnil(L);
        lua_pushinteger(L, -101);
        return 2;
    }
    size_t out_len = 0;
    int rc = flow_lua_host_call_fill(vm, op, op_len,
                                     ectx.out.data ? ectx.out.data : "{}",
                                     ectx.out.len ? ectx.out.len : 2, &out_len);
    flow_jbuf_free(&ectx.out);
    if (rc != 0) {
        lua_pushnil(L);
        lua_pushinteger(L, (lua_Integer)rc);
        return 2;
    }
    const int base = lua_gettop(L);
    if (out_len == 0) {
        lua_pushnil(L);
        lua_pushinteger(L, 0);
        return 2;
    }
    if (!flow_lua_json_decode_impl(L, vm, vm->call_buf, out_len, 0, NULL, 0)) {
        lua_settop(L, base);
        lua_pushnil(L);
        lua_pushinteger(L, -100);
        flow_vm_callbuf_maybe_shrink(vm);
        return 2;
    }
    lua_pushinteger(L, 0);
    flow_vm_callbuf_maybe_shrink(vm);
    return 2;
}

/* ------------------------------------------------------------------ */
/* Prelude generation + sandbox.                                       */
/* ------------------------------------------------------------------ */

typedef struct LuaBuf {
    char *data;
    size_t cap;
    size_t len;
    int overflow;
} LuaBuf;

static void buf_appendf(LuaBuf *b, const char *fmt, ...) {
    if (b->overflow) return;
    if (b->len >= b->cap) {
        b->overflow = 1;
        return;
    }
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(b->data + b->len, b->cap - b->len, fmt, ap);
    va_end(ap);
    if (n < 0 || (size_t)n >= b->cap - b->len) {
        b->overflow = 1;
        return;
    }
    b->len += (size_t)n;
}

static unsigned long long addr_of(const void *p) {
    return (unsigned long long)(uintptr_t)p;
}

static void build_setup_lua(const FlowLuaHost *h, LuaBuf *b, int *ok) {
    buf_appendf(b,
        "local ffi = require('ffi')\n"
        "local HOST = ffi.cast('void*', 0x%llx)\n"
        "local host = {}\n",
        addr_of(h->opaque));

    if (h->log_fn) {
        buf_appendf(b,
            "do\n"
            "  local f = ffi.cast('void (*)(void *, int32_t, const char *, size_t)', 0x%llx)\n"
            "  host.log = function(level, msg)\n"
            "    if type(level) ~= 'number' then msg = level; level = 0 end\n"
            "    if type(msg) ~= 'string' then msg = tostring(msg) end\n"
            "    f(HOST, level, msg, #msg)\n"
            "  end\n"
            "end\n",
            addr_of((const void *)h->log_fn));
    }
    if (h->sleep_fn) {
        buf_appendf(b,
            "do\n"
            "  local f = ffi.cast('int32_t (*)(void *, int32_t)', 0x%llx)\n"
            "  host.sleep = function(ms) return f(HOST, ms) end\n"
            "end\n",
            addr_of((const void *)h->sleep_fn));
    }
    if (h->now_ms_fn) {
        buf_appendf(b,
            "do\n"
            "  local f = ffi.cast('double (*)(void *)', 0x%llx)\n"
            "  host.now_ms = function() return f(HOST) end\n"
            "end\n",
            addr_of((const void *)h->now_ms_fn));
    }
    if (h->cancelled_fn) {
        buf_appendf(b,
            "do\n"
            "  local f = ffi.cast('int32_t (*)(void *)', 0x%llx)\n"
            "  host.cancelled = function() return f(HOST) end\n"
            "end\n",
            addr_of((const void *)h->cancelled_fn));
    }
    if (h->tap_hit_fn) {
        buf_appendf(b,
            "do\n"
            "  local f = ffi.cast('int32_t (*)(void *, uint64_t)', 0x%llx)\n"
            "  host.tap_hit = function(tok) return f(HOST, ffi.cast('uint64_t', tok)) end\n"
            "end\n",
            addr_of((const void *)h->tap_hit_fn));
    }
    if (h->tap_roi_fn) {
        buf_appendf(b,
            "do\n"
            "  local f = ffi.cast('int32_t (*)(void *, int32_t, int32_t, int32_t, int32_t)', 0x%llx)\n"
            "  host.tap_roi = function(x, y, w, h) return f(HOST, x, y, w, h) end\n"
            "end\n",
            addr_of((const void *)h->tap_roi_fn));
    }
    if (h->swipe_fn) {
        buf_appendf(b,
            "do\n"
            "  local f = ffi.cast('int32_t (*)(void *, double, double, double, double, int32_t, int32_t)', 0x%llx)\n"
            "  host.swipe = function(x1, y1, x2, y2, ms, hold) return f(HOST, x1, y1, x2, y2, ms, hold or 0) end\n"
            "end\n",
            addr_of((const void *)h->swipe_fn));
    }

    /* Lane pointers arrive as lightuserdata (full 64-bit, no double truncation). */
    buf_appendf(b,
        "local function bind_lanes(ai, af, ab, oi, of, on, oret, qi, qf, qb, ci, cf, cb, coi, cof, cqi, cqf, cqb)\n"
        "  S_I = ai ~= nil and ffi.cast('const int32_t*', ai) or nil\n"
        "  S_F = af ~= nil and ffi.cast('const double*', af) or nil\n"
        "  S_B = ab ~= nil and ffi.cast('const uint8_t*', ab) or nil\n"
        "  A_I = oi ~= nil and ffi.cast('int32_t*', oi) or nil\n"
        "  A_F = of ~= nil and ffi.cast('double*', of) or nil\n"
        "  A_N = on ~= nil and ffi.cast('int32_t*', on) or nil\n"
        "  Q_I = qi ~= nil and ffi.cast('int32_t*', qi) or nil\n"
        "  Q_F = qf ~= nil and ffi.cast('double*', qf) or nil\n"
        "  Q_B = qb ~= nil and ffi.cast('uint8_t*', qb) or nil\n"
        "  LANES = { in_i = ci, in_f = cf, in_b = cb, out_i = coi, out_f = cof, out_ret = oret, q_i = cqi, q_f = cqf, q_b = cqb }\n"
        "end\n"
        "local function text_slice(off, len)\n"
        "  return ffi.string(S_B + off, len)\n"
        "end\n"
        "local json_null = setmetatable({}, { __tostring = function() return 'null' end })\n"
        "local json_array_mt = { __jsontype = 'array' }\n"
        "local json_object_mt = { __jsontype = 'object' }\n"
        "host.json_null = json_null\n"
        "host.json_array_mt = json_array_mt\n"
        "host.json_object_mt = json_object_mt\n"
        "return host, bind_lanes, text_slice\n");

    if (b->overflow) *ok = 0;
}

static void sandbox(lua_State *L) {
    static const char *names[] = {
        "require", "package", "debug", "io", "os",
        "dofile", "loadfile", "load", "loadstring", "module",
        "jit", "ffi", "newproxy", "getfenv", "setfenv", "arg",
    };
    size_t i;
    for (i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        lua_pushnil(L);
        lua_setglobal(L, names[i]);
    }
}

/* ------------------------------------------------------------------ */
/* VM lifecycle.                                                       */
/* ------------------------------------------------------------------ */

FLOW_LUA_EXPORT uint32_t flow_lua_abi_version(void) {
    return FLOW_LUA_ABI_VERSION;
}

FLOW_LUA_EXPORT FlowLuaVm *flow_lua_vm_new(const FlowLuaHost *host,
                                           uint64_t memory_limit,
                                           uint64_t run_timeout_ms,
                                           const char *options,
                                           size_t options_len) {
    if (!host) return NULL;

    ensure_globals();

    FlowLuaVm *vm = (FlowLuaVm *)calloc(1, sizeof(FlowLuaVm));
    if (!vm) return NULL;
    vm->host = *host;
    vm->mem_limit = memory_limit;
    vm->timeout_ms = run_timeout_ms;
    vm->module_ref = LUA_NOREF;
    vm->cache_ref = LUA_NOREF;
    vm->bind_ref = LUA_NOREF;
    vm->json_null_ref = LUA_NOREF;
    vm->json_array_mt_ref = LUA_NOREF;
    vm->json_object_mt_ref = LUA_NOREF;
    clear_err(vm);

    lua_State *L = lua_newstate(lua_alloc, vm);
    if (!L) {
        free(vm);
        return NULL;
    }
    vm->L = L;
    luaL_openlibs(L);

    char setup[8192];
    LuaBuf b = { setup, sizeof(setup), 0, 0 };
    int ok = 1;
    build_setup_lua(host, &b, &ok);
    if (!ok) {
        set_err(vm, "prelude generation overflow");
        lua_close(L);
        free(vm);
        return NULL;
    }

    int base = lua_gettop(L);
    lua_pushcfunction(L, msgh); /* base + 1 */
    int lrc = luaL_loadbuffer(L, setup, b.len, "=flow_lua_setup");
    if (lrc != 0) {
        set_err_from_lua(vm, L, -1);
        lua_settop(L, base);
        lua_close(L);
        free(vm);
        return NULL;
    }
    lrc = lua_pcall(L, 0, 3, base + 1);
    if (lrc != 0) {
        set_err_from_lua(vm, L, -1);
        lua_settop(L, base);
        lua_close(L);
        free(vm);
        return NULL;
    }

    /* Results: host (base+2), bind_lanes (base+3), text_slice (base+4). */
    lua_getfield(L, base + 2, "json_null");
    vm->json_null_ref = luaL_ref(L, LUA_REGISTRYINDEX);
    lua_getfield(L, base + 2, "json_array_mt");
    vm->json_array_mt_ref = luaL_ref(L, LUA_REGISTRYINDEX);
    lua_getfield(L, base + 2, "json_object_mt");
    vm->json_object_mt_ref = luaL_ref(L, LUA_REGISTRYINDEX);

    lua_pushlightuserdata(L, vm);
    lua_pushcclosure(L, lua_json_encode, 1);
    lua_setfield(L, base + 2, "json_encode");
    lua_pushlightuserdata(L, vm);
    lua_pushcclosure(L, lua_json_decode, 1);
    lua_setfield(L, base + 2, "json_decode");
    lua_pushlightuserdata(L, vm);
    lua_pushcclosure(L, lua_json_decode_typed, 1);
    lua_setfield(L, base + 2, "json_decode_typed");

    if (host->call_fn) {
        lua_pushlightuserdata(L, vm);
        lua_pushcclosure(L, lua_host_call, 1);
        lua_setfield(L, base + 2, "call");
        lua_pushlightuserdata(L, vm);
        lua_pushcclosure(L, lua_host_call_json, 1);
        lua_setfield(L, base + 2, "call_json");
        lua_pushlightuserdata(L, vm);
        lua_pushcclosure(L, lua_host_callv, 1);
        lua_setfield(L, base + 2, "callv");
    }

    if (options && options_len > 0) {
        lrc = luaL_loadbuffer(L, options, options_len, "=flow_lua_boot");
        if (lrc != 0) {
            set_err_from_lua(vm, L, -1);
            lua_settop(L, base);
            lua_close(L);
            free(vm);
            return NULL;
        }
        lua_pushvalue(L, base + 2);
        lua_pushvalue(L, base + 3);
        lua_pushvalue(L, base + 4);
        lua_pushlightuserdata(L, host->opaque);
        lrc = lua_pcall(L, 4, 0, base + 1);
        if (lrc != 0) {
            set_err_from_lua(vm, L, -1);
            lua_settop(L, base);
            lua_close(L);
            free(vm);
            return NULL;
        }
    }
    lua_pushvalue(L, base + 2);
    lua_setglobal(L, "host");
    lua_pushvalue(L, base + 3);
    vm->bind_ref = luaL_ref(L, LUA_REGISTRYINDEX);
    lua_pushvalue(L, base + 4);
    lua_setglobal(L, "text_slice");
    lua_settop(L, base);

    sandbox(L);

    lua_newtable(L);
    lua_setglobal(L, "STATE");

    lua_newtable(L);
    lua_setglobal(L, "LANES");
    lua_pushnil(L);
    lua_setglobal(L, "S_I");
    lua_pushnil(L);
    lua_setglobal(L, "S_F");
    lua_pushnil(L);
    lua_setglobal(L, "S_B");
    lua_pushnil(L);
    lua_setglobal(L, "A_I");
    lua_pushnil(L);
    lua_setglobal(L, "A_F");
    lua_pushnil(L);
    lua_setglobal(L, "A_N");
    lua_pushnil(L);
    lua_setglobal(L, "Q_I");
    lua_pushnil(L);
    lua_setglobal(L, "Q_F");
    lua_pushnil(L);
    lua_setglobal(L, "Q_B");

    return vm;
}

FLOW_LUA_EXPORT void flow_lua_vm_free(FlowLuaVm *vm) {
    if (!vm) return;
    active_remove(vm);
    if (vm->L) {
        lua_close(vm->L);
        vm->L = NULL;
    }
    free(vm->call_buf);
    vm->call_buf = NULL;
    vm->call_buf_cap = 0;
    free(vm->json_tmp);
    vm->json_tmp = NULL;
    vm->json_tmp_cap = 0;
    free(vm);
}

static void push_ptr_or_nil(lua_State *L, const void *p) {
    if (p) lua_pushlightuserdata(L, (void *)p);
    else lua_pushnil(L);
}

FLOW_LUA_EXPORT int flow_lua_vm_bind(FlowLuaVm *vm, const FlowLuaLanesView *lanes) {
    if (!vm || !lanes || !vm->L) return FLOW_LUA_ERR_INVALID;
    vm->lanes = *lanes;
    vm->lanes_bound = 1;
    if (vm->bind_ref == LUA_NOREF) {
        set_err(vm, "bind helper unavailable");
        return FLOW_LUA_ERR_INVALID;
    }
    if (vm->in_call) {
        set_err(vm, "cannot bind while vm is executing");
        return FLOW_LUA_ERR_INVALID;
    }
    lua_State *L = vm->L;
    clear_err(vm);
    int base = lua_gettop(L);
    lua_pushcfunction(L, msgh);
    lua_rawgeti(L, LUA_REGISTRYINDEX, vm->bind_ref);
    push_ptr_or_nil(L, lanes->in_i);
    push_ptr_or_nil(L, lanes->in_f);
    push_ptr_or_nil(L, lanes->in_b);
    push_ptr_or_nil(L, lanes->out_i);
    push_ptr_or_nil(L, lanes->out_f);
    push_ptr_or_nil(L, lanes->out_count);
    push_ptr_or_nil(L, lanes->out_ret);
    push_ptr_or_nil(L, lanes->q_i);
    push_ptr_or_nil(L, lanes->q_f);
    push_ptr_or_nil(L, lanes->q_b);
    lua_pushnumber(L, (lua_Number)lanes->in_i_cap);
    lua_pushnumber(L, (lua_Number)lanes->in_f_cap);
    lua_pushnumber(L, (lua_Number)lanes->in_b_cap);
    lua_pushnumber(L, (lua_Number)lanes->out_i_cap);
    lua_pushnumber(L, (lua_Number)lanes->out_f_cap);
    lua_pushnumber(L, (lua_Number)lanes->q_i_cap);
    lua_pushnumber(L, (lua_Number)lanes->q_f_cap);
    lua_pushnumber(L, (lua_Number)lanes->q_b_cap);
    int rc = lua_pcall(L, 18, 0, base + 1);
    if (rc != 0) {
        set_err_from_lua(vm, L, -1);
        lua_settop(L, base);
        vm->lanes_bound = 0;
        return FLOW_LUA_ERR;
    }
    lua_settop(L, base);
    return FLOW_LUA_OK;
}

/* ------------------------------------------------------------------ */
/* Module load / reload / call.                                        */
/* ------------------------------------------------------------------ */

static int load_module(FlowLuaVm *vm, const char *src, size_t len, const char *chunk_name) {
    if (!vm || !vm->L) return FLOW_LUA_ERR_INVALID;
    if (!src && len != 0) return FLOW_LUA_ERR_INVALID;
    if (exec_begin(vm) != 0) return FLOW_LUA_ERR_INVALID;
    lua_State *L = vm->L;
    const char *name = (chunk_name && chunk_name[0]) ? chunk_name : "=flow";

    if (atomic_load_l(&vm->interrupted)) {
        int st = status_from(vm, 0);
        set_interrupt_err(vm, st);
        exec_end(vm);
        return st;
    }

    int base = lua_gettop(L);
    lua_pushcfunction(L, msgh);
    int lrc = luaL_loadbuffer(L, src ? src : "", len, name);
    if (lrc != 0) {
        set_err_from_lua(vm, L, -1);
        lua_settop(L, base);
        int st = status_from(vm, lrc);
        if (st != FLOW_LUA_OK) set_interrupt_err(vm, st);
        collect_after_error(vm);
        exec_end(vm);
        return st;
    }
    lrc = lua_pcall(L, 0, 1, base + 1);
    if (lrc != 0) {
        set_err_from_lua(vm, L, -1);
        lua_settop(L, base);
        int st = status_from(vm, lrc);
        if (st != FLOW_LUA_OK) set_interrupt_err(vm, st);
        collect_after_error(vm);
        exec_end(vm);
        return st;
    }

    int vtype = lua_type(L, base + 2);
    if (vtype != LUA_TFUNCTION && vtype != LUA_TTABLE) {
        set_err(vm, "module must return a function or table, got %s", lua_typename(L, vtype));
        lua_settop(L, base);
        collect_after_error(vm);
        exec_end(vm);
        return FLOW_LUA_ERR;
    }

    lua_pushvalue(L, base + 2);
    int new_module = luaL_ref(L, LUA_REGISTRYINDEX);
    if (vm->module_ref != LUA_NOREF) {
        luaL_unref(L, LUA_REGISTRYINDEX, vm->module_ref);
    }
    vm->module_ref = new_module;

    lua_newtable(L);
    int new_cache = luaL_ref(L, LUA_REGISTRYINDEX);
    if (vm->cache_ref != LUA_NOREF) {
        luaL_unref(L, LUA_REGISTRYINDEX, vm->cache_ref);
    }
    vm->cache_ref = new_cache;
    vm->loaded_once = 1;

    lua_settop(L, base);
    exec_end(vm);
    return FLOW_LUA_OK;
}

FLOW_LUA_EXPORT int flow_lua_vm_eval(FlowLuaVm *vm, const char *src, size_t len,
                                     const char *chunk_name) {
    return load_module(vm, src, len, chunk_name);
}

FLOW_LUA_EXPORT int flow_lua_vm_reload(FlowLuaVm *vm, const char *src, size_t len,
                                       const char *chunk_name) {
    return load_module(vm, src, len, chunk_name);
}

static int call_entry(FlowLuaVm *vm, const char *entry, size_t entry_len,
                      const char *arg, size_t arg_len) {
    if (!vm || !vm->L) return FLOW_LUA_ERR_INVALID;
    if (vm->module_ref == LUA_NOREF) {
        set_err(vm, "no module loaded");
        return FLOW_LUA_ERR_INVALID;
    }
    if (!arg && arg_len != 0) {
        set_err(vm, "call arg pointer is null");
        return FLOW_LUA_ERR_INVALID;
    }
    if (exec_begin(vm) != 0) return FLOW_LUA_ERR_INVALID;
    lua_State *L = vm->L;

    if (vm->lanes_bound) {
        if (vm->lanes.out_count) *(vm->lanes.out_count) = 0;
        if (vm->lanes.out_ret) *(vm->lanes.out_ret) = 0;
    }

    if (atomic_load_l(&vm->interrupted)) {
        int st = status_from(vm, 0);
        set_interrupt_err(vm, st);
        exec_end(vm);
        return st;
    }

    const char *ename = (entry && entry_len > 0) ? entry : "decide";
    size_t enlen = (entry && entry_len > 0) ? entry_len : strlen("decide");
    char ename_buf[128];
    {
        size_t cp = enlen < sizeof(ename_buf) - 1 ? enlen : sizeof(ename_buf) - 1;
        memcpy(ename_buf, ename, cp);
        ename_buf[cp] = '\0';
    }

    int base = lua_gettop(L);
    lua_pushcfunction(L, msgh);
    lua_rawgeti(L, LUA_REGISTRYINDEX, vm->module_ref);

    const int nargs = (arg && arg_len > 0) ? 1 : 0;
    int lrc = 0;
    int mtype = lua_type(L, base + 2);
    if (mtype == LUA_TFUNCTION) {
        if (nargs) lua_pushlstring(L, arg, arg_len);
        lrc = lua_pcall(L, nargs, 1, base + 1);
    } else if (mtype == LUA_TTABLE) {
        if (vm->cache_ref != LUA_NOREF) {
            lua_rawgeti(L, LUA_REGISTRYINDEX, vm->cache_ref);
        } else {
            lua_newtable(L);
        }
        lua_pushlstring(L, ename, enlen);
        lua_rawget(L, base + 3);
        if (lua_type(L, base + 4) != LUA_TFUNCTION) {
            lua_pop(L, 1);
            lua_pushlstring(L, ename, enlen);
            lua_gettable(L, base + 2);
            if (lua_type(L, base + 4) != LUA_TFUNCTION) {
                set_err(vm, "module entry '%s' not found or not a function", ename_buf);
                lua_settop(L, base);
                collect_after_error(vm);
                exec_end(vm);
                return FLOW_LUA_ERR_INVALID;
            }
            lua_pushlstring(L, ename, enlen);
            lua_pushvalue(L, base + 4);
            lua_settable(L, base + 3);
        }
        if (nargs) lua_pushlstring(L, arg, arg_len);
        lrc = lua_pcall(L, nargs, 1, base + 1);
    } else {
        set_err(vm, "module is neither function nor table");
        lua_settop(L, base);
        exec_end(vm);
        return FLOW_LUA_ERR_INVALID;
    }

    int rc_lua = lrc;
    int32_t ret = 0;
    if (rc_lua == 0 && lua_isnumber(L, -1)) {
        ret = (int32_t)lua_tointeger(L, -1);
    }
    if (rc_lua != 0) {
        set_err_from_lua(vm, L, -1);
    }
    lua_settop(L, base);

    if (atomic_load_l(&vm->interrupted) == 0 && vm->host.cancelled_fn &&
        vm->host.cancelled_fn(vm->host.opaque)) {
        atomic_store_l(&vm->interrupted, 1);
    }

    int st = status_from(vm, rc_lua);
    if (st != FLOW_LUA_OK) {
        set_interrupt_err(vm, st);
        collect_after_error(vm);
        exec_end(vm);
        return st;
    }

    if (vm->lanes_bound && vm->lanes.out_count) {
        int32_t n = *(vm->lanes.out_count);
        if (n < 0 || (uint32_t)n > vm->lanes.out_i_cap) {
            set_err(vm, "action count %d out of range (cap %u)", (int)n,
                    (unsigned)vm->lanes.out_i_cap);
            exec_end(vm);
            return FLOW_LUA_ERR_INVALID;
        }
    }
    if (vm->lanes_bound && vm->lanes.out_ret) {
        *(vm->lanes.out_ret) = ret;
    }

    exec_end(vm);
    return FLOW_LUA_OK;
}

FLOW_LUA_EXPORT int flow_lua_vm_call(FlowLuaVm *vm, const char *entry, size_t entry_len) {
    return call_entry(vm, entry, entry_len, NULL, 0);
}

FLOW_LUA_EXPORT int flow_lua_vm_call_str(FlowLuaVm *vm, const char *entry, size_t entry_len,
                                         const char *arg, size_t arg_len) {
    return call_entry(vm, entry, entry_len, arg, arg_len);
}

FLOW_LUA_EXPORT void flow_lua_vm_reset_deadline(FlowLuaVm *vm) {
    if (!vm) return;
#if defined(_WIN32)
    EnterCriticalSection(&g_lock);
    vm->deadline_ms = vm->timeout_ms ? (now_ms() + vm->timeout_ms) : 0;
    if (g_wake) SetEvent(g_wake);
    LeaveCriticalSection(&g_lock);
#else
    vm->deadline_ms = vm->timeout_ms ? (now_ms() + vm->timeout_ms) : 0;
#endif
}

FLOW_LUA_EXPORT int flow_lua_vm_cancel(FlowLuaVm *vm) {
    if (!vm) return 0;
    ensure_globals();
#if defined(_WIN32)
    EnterCriticalSection(&g_lock);
    atomic_store_l(&vm->cancel_requested, 1);
    if (vm->on_active && !atomic_load_l(&vm->interrupted)) {
        atomic_store_l(&vm->interrupted, 1);
        if (vm->L) lua_sethook(vm->L, async_interrupt_hook, LUA_MASKCOUNT, 1);
    }
    if (g_wake) SetEvent(g_wake);
    LeaveCriticalSection(&g_lock);
#else
    atomic_store_l(&vm->cancel_requested, 1);
#endif
    return 0;
}

FLOW_LUA_EXPORT int flow_lua_vm_interrupted(FlowLuaVm *vm) {
    return vm ? (int)atomic_load_l(&vm->interrupted) : 0;
}

FLOW_LUA_EXPORT const char *flow_lua_vm_last_error(FlowLuaVm *vm) {
    return vm ? vm->err : "(null vm)";
}

FLOW_LUA_EXPORT uint64_t flow_lua_vm_memory_used(FlowLuaVm *vm) {
    return vm ? (uint64_t)vm->mem_used : 0;
}

/* ------------------------------------------------------------------ */
/* Compile-only validator (independent state, no libs).                */
/* ------------------------------------------------------------------ */

FLOW_LUA_EXPORT int flow_lua_validate(const char *src, size_t len,
                                      const char *chunk_name,
                                      char *err, size_t err_cap) {
    if (err && err_cap > 0) err[0] = '\0';
    if (!src && len != 0) return FLOW_LUA_ERR_INVALID;
    lua_State *L = luaL_newstate();
    if (!L) {
        if (err && err_cap > 0) snprintf(err, err_cap, "lua state creation failed");
        return FLOW_LUA_ERR_OOM;
    }
    const char *name = (chunk_name && chunk_name[0]) ? chunk_name : "=flow";
    int rc = luaL_loadbuffer(L, src ? src : "", len, name);
    if (rc != 0) {
        const char *msg = lua_tostring(L, -1);
        if (err && err_cap > 0) {
            snprintf(err, err_cap, "%s", msg ? msg : "compile error");
        }
        lua_close(L);
        return FLOW_LUA_ERR;
    }
    lua_close(L);
    return FLOW_LUA_OK;
}
