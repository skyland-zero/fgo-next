import json, subprocess, sys, time, os, threading, argparse, base64

def send(proc, obj):
    line = json.dumps(obj, ensure_ascii=False)
    proc.stdin.write(line + "\n")
    proc.stdin.flush()

def read_one(proc, timeout=30):
    # blocking readline with timeout via thread
    result = {}
    def _r():
        try:
            result['line'] = proc.stdout.readline()
        except Exception as e:
            result['err'] = str(e)
    t = threading.Thread(target=_r, daemon=True)
    t.start()
    t.join(timeout)
    if t.is_alive():
        return None
    if 'err' in result:
        return {'error': result['err']}
    line = result.get('line', '')
    if not line:
        return None
    line = line.strip()
    if not line:
        return None
    try:
        return json.loads(line)
    except Exception as e:
        return {'raw': line, 'parse_error': str(e)}

def rpc(proc, req_id, method, params=None, timeout=60):
    msg = {"jsonrpc":"2.0","id":req_id,"method":method}
    if params is not None:
        msg["params"] = params
    send(proc, msg)
    # read until we get matching id (skip notifications)
    deadline = time.time() + timeout
    while time.time() < deadline:
        resp = read_one(proc, timeout=max(1, min(30, deadline-time.time())))
        if resp is None:
            return {"error":"timeout/no response"}
        if isinstance(resp, dict) and resp.get('id') == req_id:
            return resp
        # else notification or other; print to stderr log
        print("[notify]", json.dumps(resp, ensure_ascii=False)[:500], flush=True)
    return {"error":"timeout waiting for response"}

def tool(proc, req_id, name, arguments=None, timeout=120):
    return rpc(proc, req_id, "tools/call", {"name":name, "arguments": arguments or {}}, timeout=timeout)

def tool_text(resp):
    try:
        return resp['result']['content'][0]['text']
    except Exception:
        return json.dumps(resp, ensure_ascii=False)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--exe', default=r'D:\Coding\fgo-next\zig-out\bin\fgo-mcp.exe')
    ap.add_argument('--templates', default=r'assets/templates')
    ap.add_argument('--templates-fallback', default=r'../fgo-go/assets/templates')
    ap.add_argument('--ocr', default=r'../fgo-go/assets/ocr')
    ap.add_argument('--device', default='127.0.0.1:16384')
    ap.add_argument('--task', default='interlude')
    ap.add_argument('--log', default=r'D:\Coding\fgo-next\debug\interlude_monitor.log')
    ap.add_argument('--screenshot-dir', default=r'D:\Coding\fgo-next\debug\mcp_shots')
    ap.add_argument('--interval', type=float, default=5.0)
    ap.add_argument('--max-minutes', type=float, default=120)
    ap.add_argument('--no-start', action='store_true')
    ap.add_argument('--stop-file', default=r'D:\Coding\fgo-next\debug\STOP_INTERLUDE')
    args = ap.parse_args()

    os.makedirs(os.path.dirname(args.log), exist_ok=True)
    os.makedirs(args.screenshot_dir, exist_ok=True)
    # clear stop file
    try:
        if os.path.exists(args.stop_file): os.remove(args.stop_file)
    except: pass

    cmd = [args.exe, '-templates', args.templates, '-templates-fallback', args.templates_fallback,
           '-ocr', args.ocr, '-screenshot-dir', args.screenshot_dir, '-device', args.device]
    print('[spawn]', ' '.join(cmd), flush=True)
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            text=True, encoding='utf-8', errors='replace', bufsize=1)

    def drain_stderr():
        for line in proc.stderr:
            print('[mcp-err]', line.rstrip(), flush=True)
    threading.Thread(target=drain_stderr, daemon=True).start()

    req = 1
    def next_id():
        nonlocal req
        req += 1
        return req

    try:
        r = rpc(proc, next_id(), 'initialize', {
            "protocolVersion": "2024-11-05",
            "capabilities": {},
            "clientInfo": {"name":"monitor","version":"1.0"}
        }, timeout=30)
        print('[init]', json.dumps(r, ensure_ascii=False)[:1000], flush=True)
        send(proc, {"jsonrpc":"2.0","method":"notifications/initialized","params":{}})

        # connect
        r = tool(proc, next_id(), 'connect_device', {"serial": args.device}, timeout=60)
        print('[connect]', tool_text(r), flush=True)

        # status
        r = tool(proc, next_id(), 'status', {}, timeout=30)
        print('[status]', tool_text(r), flush=True)

        # screenshot
        r = tool(proc, next_id(), 'screenshot', {"filename":"start.jpg"}, timeout=60)
        print('[screenshot]', tool_text(r)[:1000], flush=True)

        # basic match sanity: check if we see any known interlude/terminal markers
        for name in ["interlude/entrance", "quest/quest_node_mark", "battle/attack", "quest/next_btn"]:
            r = tool(proc, next_id(), 'match', {"name": name, "threshold": 0.08}, timeout=60)
            print(f'[match {name}]', tool_text(r)[:500], flush=True)

        if not args.no_start:
            r = tool(proc, next_id(), 'start_task', {"task_id": args.task}, timeout=60)
            print('[start_task]', tool_text(r), flush=True)
        else:
            print('[start_task] skipped (--no-start)', flush=True)

        last_event_id = 0
        shot_n = 0
        start = time.time()
        last_shot = 0
        while True:
            if os.path.exists(args.stop_file):
                print('[stop-file] detected, stopping task...', flush=True)
                r = tool(proc, next_id(), 'stop_task', {}, timeout=30)
                print('[stop_task]', tool_text(r), flush=True)
                break
            if time.time() - start > args.max_minutes * 60:
                print('[timeout] max minutes reached', flush=True)
                break
            # poll events
            r = tool(proc, next_id(), 'events', {"after_id": last_event_id, "limit": 50}, timeout=30)
            txt = tool_text(r)
            try:
                data = json.loads(txt)
                evs = data.get('events', [])
                for ev in evs:
                    eid = ev.get('id', last_event_id)
                    if eid > last_event_id: last_event_id = eid
                    kind = ev.get('kind','')
                    level = ev.get('level','')
                    msg = ev.get('message','')
                    # print compact
                    print(f"[event#{eid}] {kind}/{level} {msg}", flush=True)
                if not evs:
                    # print heartbeat status occasionally
                    pass
            except Exception:
                print('[events-raw]', txt[:1000], flush=True)

            # status
            r = tool(proc, next_id(), 'status', {}, timeout=30)
            print('[status]', tool_text(r), flush=True)

            # periodic screenshot
            now = time.time()
            if now - last_shot >= 30:
                shot_n += 1
                r = tool(proc, next_id(), 'screenshot', {"filename": f"mon_{shot_n:03d}.jpg"}, timeout=60)
                print(f'[shot#{shot_n}]', tool_text(r)[:500], flush=True)
                last_shot = now

            time.sleep(args.interval)
    except KeyboardInterrupt:
        print('[interrupt] stopping task...', flush=True)
        try:
            r = tool(proc, next_id(), 'stop_task', {}, timeout=15)
            print('[stop_task]', tool_text(r), flush=True)
        except: pass
    finally:
        try:
            proc.stdin.close()
        except: pass
        try:
            proc.terminate()
        except: pass
        print('[exit]', flush=True)

if __name__ == '__main__':
    main()
