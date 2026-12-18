"""幕间物语自动化长期监控（automation-mcp stdio）。

- 启动 interlude 任务（max_challenges=0 无限刷）
- 每 ~5s 拉事件/状态，写 UTF-8 日志
- 每 30s 截图一张
- 卡住检测：>75s 无新日志 / 连续重复日志 / 任务意外结束 -> 写 ALERT
- 停止：创建 debug/STOP_INTERLUDE 文件
"""
import json, subprocess, sys, time, os, threading, argparse

EXE = r'D:\Coding\fgo-next\zig-out\bin\automation-mcp.exe'
TEMPLATES = 'games/fgo/templates'
FALLBACK = 'games/fgo/templates'
OCR = 'assets/ocr'
SHOTS = r'D:\Coding\fgo-next\debug\mcp_shots'
DEVICE = os.environ.get('AUTOMATION_DEVICE', 'mumu:0')
FALLBACK_DEVICE = '127.0.0.1:16384'
LOG = r'D:\Coding\fgo-next\debug\interlude_watch.log'
STATE = r'D:\Coding\fgo-next\debug\interlude_watch_state.json'
STOP = r'D:\Coding\fgo-next\debug\STOP_INTERLUDE'

os.makedirs(SHOTS, exist_ok=True)
os.makedirs(os.path.dirname(LOG), exist_ok=True)

logf = open(LOG, 'w', encoding='utf-8', buffering=1)
recent = []
state = {}
alert_cooldown = {}


def log(line):
    ts = time.strftime('%Y-%m-%dT%H:%M:%S')
    full = f'{ts} {line}'
    logf.write(full + '\n')
    recent.append((time.time(), full))
    if len(recent) > 400:
        recent.pop(0)


def save_state(**kw):
    state.update(kw)
    state['updated'] = time.strftime('%Y-%m-%dT%H:%M:%S')
    with open(STATE, 'w', encoding='utf-8') as f:
        json.dump(state, f, ensure_ascii=False, indent=2)


def alert(key, msg, cooldown=90):
    now = time.time()
    if now - alert_cooldown.get(key, -1e9) < cooldown:
        return
    alert_cooldown[key] = now
    log(f'### ALERT [{key}] {msg}')
    log('--- 最近日志上下文 ---')
    for _, l in recent[-18:]:
        log('  ' + l)
    log('--- 上下文结束 ---')
    save_state(alert=msg, alert_time=time.strftime('%Y-%m-%dT%H:%M:%S'))


def send(proc, obj):
    proc.stdin.write(json.dumps(obj, ensure_ascii=False) + '\n')
    proc.stdin.flush()


def read_one(proc, timeout=30):
    box = {}
    def _r():
        try:
            box['line'] = proc.stdout.readline()
        except Exception as e:
            box['err'] = str(e)
    t = threading.Thread(target=_r, daemon=True)
    t.start()
    t.join(timeout)
    if t.is_alive():
        return None
    if 'err' in box:
        return {'error': box['err']}
    line = (box.get('line') or '').strip()
    if not line:
        return None
    try:
        return json.loads(line)
    except Exception as e:
        return {'raw': line, 'parse_error': str(e)}


def rpc(proc, rid, method, params=None, timeout=60):
    send(proc, {'jsonrpc': '2.0', 'id': rid, 'method': method, 'params': params or {}})
    deadline = time.time() + timeout
    while time.time() < deadline:
        r = read_one(proc, max(1, min(30, deadline - time.time())))
        if r is None:
            return {'error': 'timeout/no response'}
        if isinstance(r, dict) and r.get('id') == rid:
            return r
    return {'error': 'timeout waiting response'}


def tool(proc, rid, name, args=None, timeout=120):
    return rpc(proc, rid, 'tools/call', {'name': name, 'arguments': args or {}}, timeout)


def ttext(r):
    try:
        return r['result']['content'][0]['text']
    except Exception:
        return json.dumps(r, ensure_ascii=False)


def tobj(r):
    txt = ttext(r)
    try:
        return json.loads(txt)
    except Exception:
        return {'_raw': txt}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--max-minutes', type=float, default=720)
    ap.add_argument('--interval', type=float, default=5.0)
    ap.add_argument('--screenshot-every', type=float, default=30.0)
    ap.add_argument('--stall-seconds', type=float, default=75.0)
    a = ap.parse_args()

    try:
        if os.path.exists(STOP):
            os.remove(STOP)
    except Exception:
        pass

    cmd = [EXE, '-templates', TEMPLATES, '-templates-fallback', FALLBACK,
           '-ocr', OCR, '-screenshot-dir', SHOTS, '-device', DEVICE]
    log(f'[spawn] {" ".join(cmd)}')
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, text=True,
                            encoding='utf-8', errors='replace', bufsize=1)

    def drain_err():
        for line in proc.stderr:
            if line.strip():
                log('[mcp-err] ' + line.rstrip())
    threading.Thread(target=drain_err, daemon=True).start()

    rid = 0
    def nid():
        nonlocal rid
        rid += 1
        return rid

    try:
        r = rpc(proc, nid(), 'initialize', {
            'protocolVersion': '2024-11-05', 'capabilities': {},
            'clientInfo': {'name': 'interlude-watch', 'version': '1.0'}}, 30)
        log('[init] ' + json.dumps(r, ensure_ascii=False)[:300])
        send(proc, {'jsonrpc': '2.0', 'method': 'notifications/initialized', 'params': {}})

        for serial in dict.fromkeys([DEVICE, FALLBACK_DEVICE]):
            r = tool(proc, nid(), 'connect_device', {'serial': serial}, 60)
            log('[connect] ' + serial + ' ' + ttext(r)[:400])
            o = tobj(r)
            if o.get('connected') or o.get('ok'):
                if serial != DEVICE:
                    save_state(device=serial)
                break

        r = tool(proc, nid(), 'screenshot', {'filename': 'watch_preflight.jpg'}, 60)
        log('[preflight-shot] ' + ttext(r)[:300])

        st = tobj(tool(proc, nid(), 'status', {}, 30))
        log('[status-before] ' + json.dumps(st, ensure_ascii=False)[:600])

        opts = {'task_id': 'interlude', 'max_challenges': 0,
                'skip_story': True, 'auto_handle_restrictions': True,
                'battle_profile': 'fast'}
        r = tool(proc, nid(), 'start_task', opts, 60)
        log('[start_task] ' + ttext(r)[:500])
        save_state(task_started=True, running=True, last_event_id=0, last_log_time=time.time())

        last_id = 0
        last_log_time = time.time()
        last_shot = 0
        start = time.time()
        total_logs = 0
        recent_msgs = []
        seen_running = True
        tick = 0

        while True:
            if os.path.exists(STOP):
                log('[stop-file] 请求 stop_task')
                log('[stop_task] ' + ttext(tool(proc, nid(), 'stop_task', {}, 30))[:300])
                save_state(running=False, stop_reason='stop-file')
                break
            if time.time() - start > a.max_minutes * 60:
                log('[timeout] 达到最长监控时间')
                save_state(running=False, stop_reason='timeout')
                break

            evs = tobj(tool(proc, nid(), 'events', {'after_id': last_id, 'limit': 80}, 30))
            for ev in evs.get('events', []):
                eid = ev.get('id', last_id)
                if eid > last_id:
                    last_id = eid
                kind = ev.get('event', '')
                d = ev.get('data', {}) or {}
                if isinstance(d, str):
                    d = {'message': d}
                if kind == 'log':
                    lvl = d.get('level', '')
                    msg = d.get('message', '')
                    total_logs += 1
                    last_log_time = time.time()
                    line = f'[log#{eid}] {lvl} {msg}'
                    log(line)
                    if any(k in msg for k in ['失败', '败北', '卡住', '超时', '错误', 'error', '不确定', '停机', '结束（完成']):
                        log(f'[FLAG#{eid}] {msg}')
                    recent_msgs.append(msg)
                    if len(recent_msgs) > 12:
                        recent_msgs.pop(0)
                    if len(recent_msgs) >= 8 and len(set(recent_msgs[-8:])) == 1:
                        alert('repeat', f'连续 8 条相同日志：{recent_msgs[-1][:100]}')
                elif kind == 'status':
                    log(f'[status#{eid}] {json.dumps(d, ensure_ascii=False)[:300]}')
                elif kind == 'frame':
                    pass
                else:
                    log(f'[event#{eid}] {kind} {json.dumps(d, ensure_ascii=False)[:200]}')

            st = tobj(tool(proc, nid(), 'status', {}, 30))
            status = st.get('status', st) if isinstance(st, dict) else {}
            stage = status.get('stage', '')
            turn = status.get('turn', 0)
            running = bool(status.get('task_id'))
            tick += 1
            log(f'[tick#{tick}] running={running} stage={stage} turn={turn} '
                f'logs={total_logs} last_event=#{last_id} '
                f'idle={time.time() - last_log_time:.0f}s')
            save_state(running=running, stage=stage, turn=turn,
                       last_event_id=last_id, total_logs=total_logs,
                       idle_seconds=round(time.time() - last_log_time, 1),
                       alert=None)

            if seen_running and not running:
                log('[task-ended] 任务进程报告已结束（task_id 为空）')
                alert('task-ended', '任务意外结束，当前 status=' + json.dumps(status, ensure_ascii=False)[:300], cooldown=0)
            seen_running = running

            if running and (time.time() - last_log_time) > a.stall_seconds:
                alert('stall', f'超过 {a.stall_seconds:.0f}s 无新日志，stage={stage} turn={turn}')

            if time.time() - last_shot >= a.screenshot_every:
                last_shot = time.time()
                r = tool(proc, nid(), 'screenshot', {'filename': f'watch_{int(last_shot)}.jpg'}, 60)
                log(f'[shot] ' + ttext(r)[:250])

            time.sleep(a.interval)
    except KeyboardInterrupt:
        log('[interrupt] 请求 stop_task')
        try:
            log('[stop_task] ' + ttext(tool(proc, nid(), 'stop_task', {}, 30))[:300])
        except Exception:
            pass
    except Exception as e:
        log(f'[fatal] {type(e).__name__}: {e}')
        save_state(running=False, fatal=str(e))
    finally:
        log('[exit] 监控进程退出')
        logf.close()
        try:
            proc.stdin.close()
        except Exception:
            pass
        try:
            proc.terminate()
        except Exception:
            pass


if __name__ == '__main__':
    main()
