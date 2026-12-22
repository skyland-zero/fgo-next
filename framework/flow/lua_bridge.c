// LuaJIT C ABI bridge for framework/flow/lua_lib.zig.
//
// Design goals:
// - Zero-copy hot path: host writes numeric lanes directly into shared memory;
//   LuaJIT reads them through pre-bound typed cdata pointers (FFI) and writes
//   actions back through mutable cdata pointer lanes. No JSON, no per-tick Lua
//   table construction.
// - Same VM hot reload: compile a new module chunk, execute it protected, swap
//   the module reference only after success; `STATE` persists across reloads.
// - Fail-closed: missing DLL/ABI, compile errors, runtime errors, OOM, timeout
//   and cancellation all return explicit status codes and keep the old module.
// - Sandbox: scripts only see base/table/string/math/bit/coroutine plus the
//   generated `host` table, lane globals and `STATE`. `ffi` is used internally
//   by the prelude and then removed from globals.
//
// Build note: LuaJIT must be compiled with LUAJIT_ENABLE_CHECKHOOK=1 so that
// compiled traces check the hook mask and can be interrupted by the watchdog
// thread for timeouts/cancellation.

#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>

#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#define FLOW_LUA_EXPORT __declspec(dllexport)
#include <windows.h>
#else
#define FLOW_LUA_EXPORT __attribute__((visibility("default")))
#include <time.h>
#include <unistd.h>
#endif

#define FLOW_LUA_ABI_VERSION 2u

#define FLOW_LUA_OK 0
#define FLOW_LUA_ERR (-1)
#define FLOW_LUA_ERR_TIMEOUT (-2)
#define FLOW_LUA_ERR_CANCELLED (-3)
#define FLOW_LUA_ERR_INVALID (-4)
#define FLOW_LUA_ERR_OOM (-5)

#define FLOW_LUA_MAX_ERR 2048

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
    /* v2: script return code (integer return value of last call; 0 if absent). */
    int32_t *out_ret;
    /* v2: generic shared result area written by host callbacks, read by script. */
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
    volatile int interrupted;       // 0 none, 1 cancelled, 2 timeout
    volatile int cancel_requested;
    int in_call;

    int module_ref;
    int cache_ref;
    int bind_ref;
    int traceback_ref;
    int loaded_once;

    FlowLuaVm *active_next;
    int on_active;

    char err[FLOW_LUA_MAX_ERR];
};

/* ------------------------------------------------------------------ */
/* Global lock + watchdog (Windows).                                   */
/* ------------------------------------------------------------------ */

#if defined(_WIN32)

static CRITICAL_SECTION g_lock;
static FlowLuaVm *g_active = NULL;
static INIT_ONCE g_once = INIT_ONCE_STATIC_INIT;

static DWORD WINAPI watchdog_main(LPVOID arg);

static BOOL CALLBACK init_once_cb(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once;
    (void)param;
    (void)ctx;
    InitializeCriticalSection(&g_lock);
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

static void sleep_ms(unsigned ms) {
    Sleep(ms);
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

/* ------------------------------------------------------------------ */
/* Error handler with traceback.                                       */
/* ------------------------------------------------------------------ */

static int msgh(lua_State *L) {
    void *ud = NULL;
    lua_getallocf(L, &ud);
    FlowLuaVm *vm = (FlowLuaVm *)ud;
    /* Running luaL_traceback while the allocator is exhausted can itself
     * raise an error inside the message handler; keep OOM reporting cheap. */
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
    void *ud = NULL;
    lua_getallocf(L, &ud);
    FlowLuaVm *vm = (FlowLuaVm *)ud;
    if (!vm) return;
    /* Remove the hook first so error unwinding is not slowed by count=1. */
    lua_sethook(L, NULL, 0, 0);
    if (vm->interrupted == 1) {
        luaL_error(L, "flow lua: cancelled");
    } else {
        luaL_error(L, "flow lua: timeout");
    }
}

static void active_add(FlowLuaVm *vm) {
    ensure_globals();
#if defined(_WIN32)
    EnterCriticalSection(&g_lock);
    vm->active_next = g_active;
    g_active = vm;
    vm->on_active = 1;
    LeaveCriticalSection(&g_lock);
#else
    (void)vm;
#endif
}

static void active_remove(FlowLuaVm *vm) {
#if defined(_WIN32)
    EnterCriticalSection(&g_lock);
    if (vm->on_active) {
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
    LeaveCriticalSection(&g_lock);
#else
    (void)vm;
#endif
}

static void active_remove_and_clear_hook(FlowLuaVm *vm) {
#if defined(_WIN32)
    EnterCriticalSection(&g_lock);
    if (vm->on_active) {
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
    if (vm->L) lua_sethook(vm->L, NULL, 0, 0);
    LeaveCriticalSection(&g_lock);
#else
    if (vm->L) lua_sethook(vm->L, NULL, 0, 0);
#endif
}

#if defined(_WIN32)
static DWORD WINAPI watchdog_main(LPVOID arg) {
    (void)arg;
    for (;;) {
        Sleep(4);
        uint64_t now = now_ms();
        EnterCriticalSection(&g_lock);
        for (FlowLuaVm *vm = g_active; vm; vm = vm->active_next) {
            if (vm->interrupted) continue;
            int reason = 0;
            if (vm->cancel_requested) reason = 1;
            else if (vm->deadline_ms != 0 && now >= vm->deadline_ms) reason = 2;
            if (reason) {
                vm->interrupted = reason;
                if (vm->L) {
                    lua_sethook(vm->L, async_interrupt_hook, LUA_MASKCOUNT, 1);
                }
            }
        }
        LeaveCriticalSection(&g_lock);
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
    vm->interrupted = 0;
    vm->limit_hit = 0;
    vm->deadline_ms = vm->timeout_ms ? (now_ms() + vm->timeout_ms) : 0;
    if (vm->cancel_requested) {
        vm->interrupted = 1;
        return 0;
    }
    if (vm->host.cancelled_fn && vm->host.cancelled_fn(vm->host.opaque)) {
        vm->interrupted = 1;
        return 0;
    }
    active_add(vm);
    return 0;
}

static void exec_end(FlowLuaVm *vm) {
    active_remove_and_clear_hook(vm);
    vm->in_call = 0;
    vm->deadline_ms = 0;
    vm->cancel_requested = 0;
}

/* Release temporaries left behind by a failed/aborted call (e.g. a large
 * table in an OOM-ed function) so the next reload/call has room to run. */
static void collect_after_error(FlowLuaVm *vm) {
    if (vm->L) lua_gc(vm->L, LUA_GCCOLLECT, 0);
}

static int status_from(FlowLuaVm *vm, int lua_rc) {
    if (vm->interrupted == 1) return FLOW_LUA_ERR_CANCELLED;
    if (vm->interrupted == 2) return FLOW_LUA_ERR_TIMEOUT;
    if (vm->limit_hit) return FLOW_LUA_ERR_OOM;
    if (lua_rc != 0) return FLOW_LUA_ERR;
    return FLOW_LUA_OK;
}

static void set_interrupt_err(FlowLuaVm *vm, int status) {
    if (vm->err[0] != '\0') return; /* keep traceback from the hook error */
    if (status == FLOW_LUA_ERR_TIMEOUT) set_err(vm, "flow lua: timeout");
    else if (status == FLOW_LUA_ERR_CANCELLED) set_err(vm, "flow lua: cancelled");
    else if (status == FLOW_LUA_ERR_OOM) set_err(vm, "flow lua: out of memory");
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
    if (h->call_fn) {
        buf_appendf(b,
            "do\n"
            "  local f = ffi.cast('int32_t (*)(void *, const char *, size_t, const char *, size_t, char *, size_t, size_t *)', 0x%llx)\n"
            "  local out = ffi.new('char[8192]')\n"
            "  local out_len = ffi.new('size_t[1]')\n"
            "  host.call = function(op, args)\n"
            "    args = args or ''\n"
            "    local rc = f(HOST, op, #op, args, #args, out, 8192, out_len)\n"
            "    if rc ~= 0 then return nil, rc, out_len[0] end\n"
            "    return ffi.string(out, out_len[0])\n"
            "  end\n"
            "end\n",
            addr_of((const void *)h->call_fn));
    }

    buf_appendf(b,
        "local function bind_lanes(ai, af, ab, oi, of, on, oret, qi, qf, qb, ci, cf, cb, coi, cof, cqi, cqf, cqb)\n"
        "  S_I = ffi.cast('const int32_t*', ai)\n"
        "  S_F = ffi.cast('const double*', af)\n"
        "  S_B = ffi.cast('const uint8_t*', ab)\n"
        "  A_I = ffi.cast('int32_t*', oi)\n"
        "  A_F = ffi.cast('double*', of)\n"
        "  A_N = ffi.cast('int32_t*', on)\n"
        "  Q_I = ffi.cast('int32_t*', qi)\n"
        "  Q_F = ffi.cast('double*', qf)\n"
        "  Q_B = ffi.cast('uint8_t*', qb)\n"
        "  LANES = { in_i = ci, in_f = cf, in_b = cb, out_i = coi, out_f = cof, out_ret = oret, q_i = cqi, q_f = cqf, q_b = cqb }\n"
        "end\n"
        "local function text_slice(off, len)\n"
        "  return ffi.string(S_B + off, len)\n"
        "end\n"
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
    (void)options;
    (void)options_len;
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
    vm->traceback_ref = LUA_NOREF;
    clear_err(vm);

    lua_State *L = lua_newstate(lua_alloc, vm);
    if (!L) {
        free(vm);
        return NULL;
    }
    vm->L = L;
    luaL_openlibs(L);

    /* Run generated prelude (needs ffi, debug, etc. still present). */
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
    if (options && options_len > 0) {
        /* Trusted bootstrap source: sees host table, bind_lanes/text_slice helpers
         * and the host opaque pointer (lightuserdata) before the sandbox is applied.
         * It may use ffi/require internally; sandbox() removes them from globals. */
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

    /* Persistent state table survives reloads. */
    lua_newtable(L);
    lua_setglobal(L, "STATE");

    /* Default lane capacities until vm_bind is called. */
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
    free(vm);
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
    lua_pushnumber(L, (lua_Number)(uintptr_t)lanes->in_i);
    lua_pushnumber(L, (lua_Number)(uintptr_t)lanes->in_f);
    lua_pushnumber(L, (lua_Number)(uintptr_t)lanes->in_b);
    lua_pushnumber(L, (lua_Number)(uintptr_t)lanes->out_i);
    lua_pushnumber(L, (lua_Number)(uintptr_t)lanes->out_f);
    lua_pushnumber(L, (lua_Number)(uintptr_t)lanes->out_count);
    lua_pushnumber(L, (lua_Number)(uintptr_t)lanes->out_ret);
    lua_pushnumber(L, (lua_Number)(uintptr_t)lanes->q_i);
    lua_pushnumber(L, (lua_Number)(uintptr_t)lanes->q_f);
    lua_pushnumber(L, (lua_Number)(uintptr_t)lanes->q_b);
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

    if (vm->interrupted) {
        int st = status_from(vm, 0);
        set_interrupt_err(vm, st);
        exec_end(vm);
        return st;
    }

    int base = lua_gettop(L);
    lua_pushcfunction(L, msgh); /* base + 1 */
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
    /* Compile-only validation is implicit in luaL_loadbuffer; a failed
     * compile or runtime error leaves the previous module reference intact. */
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

    if (vm->interrupted) {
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
    lua_pushcfunction(L, msgh); /* base + 1 */
    lua_rawgeti(L, LUA_REGISTRYINDEX, vm->module_ref); /* base + 2 */

    const int nargs = (arg && arg_len > 0) ? 1 : 0;
    int lrc = 0;
    int mtype = lua_type(L, base + 2);
    if (mtype == LUA_TFUNCTION) {
        if (nargs) lua_pushlstring(L, arg, arg_len);
        lrc = lua_pcall(L, nargs, 1, base + 1);
    } else if (mtype == LUA_TTABLE) {
        if (vm->cache_ref != LUA_NOREF) {
            lua_rawgeti(L, LUA_REGISTRYINDEX, vm->cache_ref); /* base + 3 */
        } else {
            lua_newtable(L); /* base + 3 */
        }
        lua_pushlstring(L, ename, enlen); /* base + 4 */
        lua_rawget(L, base + 3);          /* value at base + 4 */
        if (lua_type(L, base + 4) != LUA_TFUNCTION) {
            lua_pop(L, 1);
            lua_pushlstring(L, ename, enlen);
            lua_gettable(L, base + 2); /* module[entry] at base + 4 */
            if (lua_type(L, base + 4) != LUA_TFUNCTION) {
                set_err(vm, "module entry '%s' not found or not a function", ename_buf);
                lua_settop(L, base);
                collect_after_error(vm);
                exec_end(vm);
                return FLOW_LUA_ERR_INVALID;
            }
            lua_pushlstring(L, ename, enlen); /* base + 5 */
            lua_pushvalue(L, base + 4);       /* base + 6 */
            lua_settable(L, base + 3);        /* cache[entry] = fn */
        }
        /* Function is at base + 4 (top). */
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

    if (vm->interrupted == 0 && vm->host.cancelled_fn &&
        vm->host.cancelled_fn(vm->host.opaque)) {
        vm->interrupted = 1;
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
    vm->deadline_ms = vm->timeout_ms ? (now_ms() + vm->timeout_ms) : 0;
}

FLOW_LUA_EXPORT int flow_lua_vm_cancel(FlowLuaVm *vm) {
    if (!vm) return 0;
    vm->cancel_requested = 1;
    ensure_globals();
#if defined(_WIN32)
    EnterCriticalSection(&g_lock);
    if (vm->on_active && !vm->interrupted) {
        vm->interrupted = 1;
        if (vm->L) lua_sethook(vm->L, async_interrupt_hook, LUA_MASKCOUNT, 1);
    }
    LeaveCriticalSection(&g_lock);
#endif
    return 0;
}

FLOW_LUA_EXPORT int flow_lua_vm_interrupted(FlowLuaVm *vm) {
    return vm ? vm->interrupted : 0;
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
