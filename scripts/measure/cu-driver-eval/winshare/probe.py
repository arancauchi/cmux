"""Runs in the disposable macOS guest's login session. Drives WinShare, the instrumented targets and a "person" app, and
records what each target really received and what the person would have noticed. python3 -I probe.py BIN OUT [section,...]"""
import http.server, json, os, re, socket, subprocess, sys, threading, time, traceback
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
BIN, OUT = sys.argv[1:3]; ONLY = sys.argv[3].split(",") if len(sys.argv) > 3 and sys.argv[3] else None
SOCK = "/tmp/winshare.sock"; R = {}; EV = []; now = lambda: time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
def save(): json.dump(R, open(OUT + "/results.json", "w"), indent=1)
def say(*a): print("WINSHARE", *a, flush=True)
class Web(http.server.BaseHTTPRequestHandler):
    def do_GET(s): b = open(os.path.dirname(os.path.abspath(__file__)) + "/target.html", "rb").read(); s.send_response(200); s.send_header("content-type", "text/html"); s.end_headers(); s.wfile.write(b)
    def do_POST(s): t = now(); d = json.loads(s.rfile.read(int(s.headers["content-length"]))); d["t"] = t; d["app"] = s.path[1:]; EV.append(d); s.send_response(204); s.end_headers()
    def log_message(s, *a): pass
srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Web); PORT = srv.server_port; threading.Thread(target=srv.serve_forever, daemon=True).start()
class Host:
    def __init__(s): s.p = subprocess.Popen([BIN + "/WinShare", SOCK], stderr=open(OUT + "/host.err", "a")); s.k = None; s.connect()
    def connect(s):
        for _ in range(80):
            try: s.k = socket.socket(socket.AF_UNIX); s.k.connect(SOCK); s.f = s.k.makefile("rb"); return
            except OSError: time.sleep(.25)
        raise RuntimeError("host never listened")
    def __call__(s, cmd, **a):
        s.k.settimeout(90); s.k.sendall(json.dumps(dict(a, cmd=cmd)).encode() + b"\n"); l = s.f.readline()
        if not l: raise RuntimeError("host died on " + cmd)
        return json.loads(l)
class App:   # a target with a log
    def __init__(s, name, argv, web=None, logfile=None, proc=None):
        s.name, s.web, s.log = name, web, logfile; s.off = 0
        if logfile and os.path.exists(logfile): os.unlink(logfile)
        s.n0 = len(EV); s.p = subprocess.Popen(argv, stdout=subprocess.DEVNULL, stderr=open(OUT + "/%s.err" % name, "a")); s.proc = proc
        r = s.wait("ready", 40); s.pid = r.get("pid", s.p.pid); s.tb = r["titlebar"]; s.ctx = r.get("ctx"); s.win = r.get("window")
        if s.web: s.find()
    def find(s):
        for _ in range(40):
            for w in H("windows", onscreen=True)["windows"]:
                if w["layer"] == 0 and w["w"] > 500 and (w["pid"] == s.p.pid or (s.proc and s.proc in w["owner"])): s.pid, s.win = w["pid"], w["id"]; return
            time.sleep(.25)
        raise RuntimeError("no window for " + s.name)
    def all(s):
        if s.web: return [e for e in EV[s.n0:] if e["app"] == s.name]
        try: return [json.loads(l) for l in open(s.log) if l.endswith("\n")]
        except FileNotFoundError: return []
    def mark(s): s.off = len(s.all())
    def new(s): return s.all()[s.off:]
    def wait(s, e, t=5):
        end = time.time() + t
        while time.time() < end:
            for x in s.all()[s.off:]:
                if x["e"] == e: return x
            time.sleep(.05)
        raise RuntimeError("%s: no %s" % (s.name, e))
    def at(s, x, y): return {"pid": s.pid, "window": s.win, "x": x, "y": y + s.tb}
    def kill(s):
        s.p.terminate()
        if s.proc: subprocess.run(["pkill", "-x", s.proc])
        try: s.p.wait(5)
        except Exception: s.p.kill()
def kit(name="kit", *extra): return App(name, [BIN + "/TargetKit", "--log", "/tmp/%s.log" % name, "--title", name] + list(extra), logfile="/tmp/%s.log" % name)
def url(name, anim=False): return "http://127.0.0.1:%d/?/%s%s" % (PORT, name, "#anim" if anim else "")
def electron(anim=False): return App("electron", [BIN + "/Electron.app/Contents/MacOS/Electron", os.path.dirname(os.path.abspath(__file__)) + "/electron", url("electron", anim)], web=1)
def chrome(anim=False): return App("chrome", [BIN + "/Google Chrome.app/Contents/MacOS/Google Chrome", "--user-data-dir=/tmp/chromeprof", "--no-first-run", "--no-default-browser-check", "--window-size=640,520", "--window-position=60,60", "--app=" + url("chrome", anim)], web=1)
def safari(anim=False): return App("safari", ["open", "-g", "-a", "Safari", url("safari", anim)], web=1, proc="Safari")
def sui(): return App("sui", [BIN + "/TargetSUI", "--log", "/tmp/sui.log"], logfile="/tmp/sui.log")
MAKE = {"kit": kit, "sui": sui, "electron": electron, "safari": safari, "chrome": chrome}
def cover(): c = kit("cover", "--cover", "1", "--front", "1"); time.sleep(1); return c
def shot(name): subprocess.run(["screencapture", "-x", "-t", "jpg", OUT + "/" + name + ".jpg"], timeout=20)
def cpu():
    o = subprocess.run(["ps", "-axo", "pid=,time=,rss=,comm="], stdout=subprocess.PIPE, universal_newlines=True).stdout; r = {}
    for l in o.splitlines():
        p, t, m, c = l.split(None, 3); x = t.split(":"); sec = sum(float(v) * 60 ** i for i, v in enumerate(reversed(x))); k = os.path.basename(c)
        if k in ("WindowServer", "WinShare", "TargetKit", "replayd", "screensharingd", "ScreensharingAgent", "ScreenSharingSubscriber", "Electron"): a = r.setdefault(k, [0, 0]); a[0] += sec; a[1] += int(m)
    return r
def load(secs=8): a = cpu(); t = time.time(); time.sleep(secs); b = cpu(); d = time.time() - t; return {k: {"cpu%": round((b[k][0] - a.get(k, [0])[0]) / d * 100, 1), "rssMB": round(b[k][1] / 1024)} for k in b}

def permissions(): R["perm"] = H("perm"); R["mode"] = H("mode", w=1920, h=1080); time.sleep(2); R["displays"] = H("displays"); notice()
def notice():   # the first capture: what macOS asks, and the menu bar while capturing
    t = kit("notice"); time.sleep(1); box = {}
    th = threading.Thread(target=lambda: box.update(H("attach", pid=t.pid, window=t.win))); th.start(); time.sleep(4); shot("capture-notice-1"); th.join(60); R["first attach"] = box; time.sleep(2)
    R["notices"] = []
    for i in range(4):
        a = H("alert", press="Allow")["alerts"]; R["notices"].append(a); say("notice", json.dumps(a))
        if not a: break
        shot("capture-notice-%d" % (i + 2)); time.sleep(1.5)
    H("attach", pid=t.pid, window=t.win); time.sleep(1.5); shot("capturing-menubar"); R["after notice"] = H("stats"); say("after notice", json.dumps(R["after notice"])); H("detach"); t.kill()
# ---- 1 capture
def capture():
    out = R["capture"] = {}
    for name in ("kit", "electron"):
        t = kit("kit", "--animate", "1") if name == "kit" else electron(True); o = out[name] = {}; c = None
        def m(label, secs=3, **kw):
            try:
                a = H("attach", pid=t.pid, window=t.win, fps=60, **kw)
                if "error" in a: o[label] = a; say(name, label, a); return
                time.sleep(.6); t.mark(); H("reset"); time.sleep(secs); s = H("stats"); s["appTicks"] = 60 * sum(e["e"] == "tick" for e in t.new()) / secs; s["png"] = H("snap", path=OUT + "/cap-%s-%s.png" % (name, label))["ok"]; o[label] = s; say(name, label, "fps %.1f" % s["fps"], "app %.0f" % s["appTicks"], s["err"])
            except Exception as e: o[label] = {"error": repr(e)}; say(name, label, repr(e))
        m("visible"); m("visible-2x", scale=2); c = cover(); m("covered")
        c.kill(); H("ax", op="move", pid=t.pid, window=t.win, x2=-5000, y2=100); o["offscreen-bounds"] = [w for w in H("windows", pid=t.pid)["windows"] if w["id"] == t.win]; m("offscreen"); H("ax", op="move", pid=t.pid, window=t.win, x2=60, y2=100)
        a = H("attach", pid=t.pid, window=t.win, fps=60); time.sleep(.5)
        for lab, op in (("minimized", "minimize"), ("hidden", "hide")):
            try:
                H("ax", op=op, on=True, pid=t.pid, window=t.win); time.sleep(1.2); t.mark(); H("reset"); time.sleep(3); s = H("stats"); s["appTicks"] = 20 * sum(e["e"] == "tick" for e in t.new()); o[lab + "-while-streaming"] = s; say(name, lab, s["fps"], s["appTicks"], s["err"]); m(lab + "-new-stream", 2)
                H("ax", op=op, on=False, pid=t.pid, window=t.win); time.sleep(1); a = H("attach", pid=t.pid, window=t.win, fps=60)
            except Exception as e: o[lab] = {"error": repr(e)}
        try:
            c = kit("cover", "--cover", "1", "--front", "1"); time.sleep(1); H("ax", op="fullscreen", on=True, pid=c.pid, window=c.win); time.sleep(3); shot("otherspace-" + name); m("other-space"); H("ax", op="fullscreen", on=False, pid=c.pid, window=c.win); time.sleep(2)
        except Exception as e: o["other-space"] = {"error": repr(e)}
        if c: c.kill()
        if VD: H("ax", op="move", pid=t.pid, window=t.win, x2=VD[0] + 40, y2=VD[1] + 60); time.sleep(1); o["vd-bounds"] = [w for w in H("windows", pid=t.pid)["windows"] if w["id"] == t.win]; m("virtual-display"); m("virtual-display-2x", scale=2)
        H("detach"); t.kill(); save()
    for lab, ex in (("sharing-none", ["--sharing", "none"]), ("glass", ["--glass", "1"])):
        t = kit("k2", *ex); time.sleep(1); out[lab] = H("attach", pid=t.pid, window=t.win, scale=2); time.sleep(1); out[lab]["png"] = H("snap", path=OUT + "/cap-%s.png" % lab); shot("screen-" + lab); H("detach"); t.kill()
    t = kit("k3", "--sound", "1"); H("attach", pid=t.pid, window=t.win, audio=True); time.sleep(.5); H("ax", op="press", **t.at(80, 30)); time.sleep(1.5); s = H("stats"); out["audio"] = {"buffers": s["audio"], "peak": s["audioPeak"], "played": [e for e in t.all() if e["e"] == "sound"]}; H("detach"); t.kill()
VD = None
def vdisplay():
    global VD; v = H("vdisplay", w=1600, h=1000, hz=60, hidpi=True); time.sleep(2); R["vdisplay"] = v; R["displays-after"] = H("displays"); say("vdisplay", v)
    if v.get("id"): VD = v["bounds"]
# ---- 2 control
def gestures(t):
    e = lambda *k: (lambda ev: [x for x in ev if x["e"] in k]); last = lambda ev, k: ([x for x in ev if x["e"] == k] or [{}])[-1]
    return [("click button", dict(kind="click", **t.at(80, 30)), lambda ev: len(e("button.click")(ev)) == 1), ("press custom view", dict(kind="click", **t.at(100, 120)), lambda ev: len(e("flip.down")(ev)) == 1 and len(e("flip.up")(ev)) >= 1),
        ("double click", dict(kind="click", count=2, **t.at(100, 120)), lambda ev: len(e("flip.down")(ev)) == 2), ("drag slider", dict(kind="drag", x2=150, y2=200 + t.tb, **t.at(40, 200)), lambda ev: last(ev, "slider").get("v", 0) > 50),
        ("trackpad scroll + momentum", dict(kind="swipe", **t.at(420, 210)), lambda ev: last(ev, "scroll").get("y", 0) > 150), ("wheel scroll", dict(kind="wheel", lines=-5, **t.at(420, 210)), lambda ev: len(e("scroll")(ev)) > 0), ("pinch", dict(kind="pinch", **t.at(100, 120)), lambda ev: len(e("pinch")(ev)) > 2),
        ("hover", dict(kind="hover", **t.at(100, 120)), lambda ev: len(e("hover.enter", "hover.move")(ev)) > 0), ("click into text, type", dict(kind="click", **t.at(420, 60)), lambda ev: "hey" in last(ev, "text").get("v", "")), ("committed IME text", dict(kind="type", text="\u65e5\u672c\u8a9e\u00e9", **t.at(420, 60)), lambda ev: "\u65e5\u672c\u8a9e\u00e9" in last(ev, "text").get("v", "")),
        ("Cmd-K shortcut", dict(kind="key", code=40, flags=0x100000, text="k", **t.at(0, 0)), lambda ev: len(e("shortcut")(ev)) == 1), ("right-click menu", dict(kind="rclick", **t.at(100, 270)), None), ("pop-up button", dict(kind="click", **t.at(100, 330)), None), ("drag and drop in app", dict(kind="drag", x2=200, y2=390 + t.tb, **t.at(60, 390)), lambda ev: len(e("drop.done")(ev)) > 0)]
def menus(t): return [w for w in H("windows", onscreen=True)["windows"] if w["layer"] >= 20 and w["w"] > 20 and w["h"] > 20 and w["pid"] == t.pid]
def control():
    out = R.setdefault("control", {}); C = cover()
    for name in [x for x in ("kit", "kit-nofirst", "sui", "electron", "safari", "chrome") if not (x == "chrome" and not os.path.exists(BIN + "/Google Chrome.app"))]:
        try: t = kit("kit", "--firstmouse", "0") if name == "kit-nofirst" else MAKE[name]()
        except Exception as x: out[name] = {"error": repr(x)}; say(name, repr(x)); continue
        time.sleep(1.5); o = out[name] = {}
        for place in ["covered"] + (["parked"] if VD else []):
            if place == "parked": H("ax", op="move", pid=t.pid, window=t.win, x2=VD[0] + 40, y2=VD[1] + 60); time.sleep(1)
            subprocess.run([BIN + "/WinShareFront", str(C.pid)]); time.sleep(.6)
            if name == "kit-nofirst" : arms = [("stamped", False), ("stamped", True)]
            else: arms = [("under", False), ("stamped", False), ("stamped", True)] + ([("sl", False)] if place == "covered" and name in ("electron", "safari", "chrome") else [])
            for m, pr in arms:
                key = "%s/%s%s" % (place, m, "+primed" if pr else ""); row = o[key] = {}
                for g, a, ok in gestures(t):
                    if name == "kit-nofirst" and g not in ("click button", "press custom view", "drag slider"): continue
                    try:
                        t.mark(); C.mark(); H("watch", on=True, window=t.win, cover=C.win); a = dict(a, m=m, primed=pr); H("input", **a); time.sleep(.35)
                        if g == "click into text, type": H("input", kind="type", text="hey", pid=t.pid, window=t.win, x=0, y=0, m=m, primed=pr); time.sleep(.4)
                        mw = menus(t) if ok is None else []; w = H("watch", on=False); ev = t.new(); ce = [x["e"] for x in C.new() if x["e"] in ("win.notkey", "app.inactive", "text", "flip.down", "shortcut", "button.click", "hover.move", "scroll")]
                        r = {"ok": (len(mw) > 0) if ok is None else bool(ok(ev)), "ev": sorted(set(x["e"] for x in ev))[:12], "person": ce[:6], "raised": w["raisedSamples"], "front": w["frontChanges"], "cursor": round(w["cursorMoved"], 1)}; row[g] = r
                        r["clean"] = r["ok"] and not ce and not w["raisedSamples"] and not w["frontChanges"] and w["cursorMoved"] < 1
                        if mw: r["menu"] = [round(mw[0][k]) for k in ("x", "y", "w", "h")]
                        if ok is None:
                            if mw and m == "stamped": H("attach", pid=t.pid, window=t.win, mode="app"); time.sleep(.5); H("snap", path=OUT + "/menu-%s-%s-%s.png" % (name, place, g.split()[0])); H("detach")
                            for _ in range(3):
                                if not menus(t): break
                                H("input", kind="key", code=53, pid=t.pid, window=t.win, m="plain"); time.sleep(.3)
                            if menus(t): r["menuStuck"] = True; H("input", kind="click", m="under", **t.at(300, 400)); time.sleep(.3)
                        if ce or w["frontChanges"] or w["raisedSamples"]: subprocess.run([BIN + "/WinShareFront", str(C.pid)]); time.sleep(.35)
                    except Exception as x: row[g] = {"ok": False, "error": repr(x)}
                say(name, key, " ".join(("+" if v.get("clean") else "~" if v.get("ok") else "-") + k.split()[0] for k, v in row.items())); save()
            ax = o[place + "/ax"] = {}
            for g, op, p, chk in (("click button", "press", (80, 30), "button.click"), ("popover button", "press", (320, 330), "popover.open"), ("context menu", "menu", (100, 270), "menu.open"), ("set text", "settext", (420, 60), "text")):
                try:
                    t.mark(); C.mark(); r = H("ax", op=op, text="axtext", **t.at(*p)); time.sleep(.6); r["ok"] = any(x["e"] == chk for x in t.new()) or (op == "menu" and bool(menus(t))); r["person"] = [x["e"] for x in C.new() if x["e"] in ("win.notkey", "app.inactive")]; ax[g] = r
                    for _ in range(2): H("input", kind="key", code=53, pid=t.pid, window=t.win, m="plain"); time.sleep(.25)
                except Exception as x: ax[g] = {"error": repr(x)}
            say(name, place, "ax", {k: v.get("ok") for k, v in ax.items()})
        t.kill(); save(); subprocess.run([BIN + "/WinShareFront", str(C.pid)])
    # minimised and hidden: keys and clicks
    t = kit(); o = out["kit"]
    for lab, op in (("minimized", "minimize"), ("hidden", "hide")):
        H("ax", op=op, on=True, pid=t.pid, window=t.win); time.sleep(1.2); row = o[lab + "/stamped"] = {}
        for g, a, ok in gestures(t):
            if ok is None or "drop" in g: continue
            t.mark(); H("input", **dict(a, m="stamped")); time.sleep(.4)
            if "type" in g: H("input", kind="type", text="hey", pid=t.pid, window=t.win, x=0, y=0, m="stamped"); time.sleep(.3)
            row[g] = {"ok": bool(ok(t.new()))}
        t.mark(); r = H("ax", op="press", **t.at(80, 30)); time.sleep(.4); row["ax press"] = dict(r, ok=any(x["e"] == "button.click" for x in t.new())); H("ax", op=op, on=False, pid=t.pid, window=t.win); time.sleep(1); say(lab, {k: v["ok"] for k, v in row.items()})
    t.kill(); C.kill()
# ---- child windows: what the pane shows when a menu, popover or sheet opens
def children():
    out = R["children"] = {}; t = kit(); time.sleep(.5); base = {w["id"] for w in H("windows", pid=t.pid, onscreen=True)["windows"]}
    for lab, p, op in (("popover", (320, 330), "press"), ("sheet", (430, 330), "press"), ("context-menu", (100, 270), "menu")):
        H("ax", op=op, **t.at(*p)); time.sleep(.9); o = out[lab] = {"windows": [[w["layer"], w["w"], w["h"], w["x"], w["y"]] for w in H("windows", pid=t.pid, onscreen=True)["windows"] if w["id"] not in base]}; shot("screen-" + lab)
        for mode, kw in (("window", {}), ("window+children", {"children": True}), ("app", {"mode": "app"})):
            try: H("attach", pid=t.pid, window=t.win, **kw); time.sleep(.6); o[mode] = H("snap", path=OUT + "/child-%s-%s.png" % (lab, mode)); H("detach")
            except Exception as x: o[mode] = repr(x)
        H("input", kind="key", code=53, pid=t.pid, window=t.win, m="plain"); time.sleep(.4)
        if lab == "sheet": t.kill(); t = kit(); time.sleep(.6); base = {w["id"] for w in H("windows", pid=t.pid, onscreen=True)["windows"]}
        say("children", lab, o["windows"])
    t.kill()
# ---- 5 speed and cost
def speed():
    out = R["speed"] = {}; t = kit("kit", "--at", "60,420"); time.sleep(1); f = H("forward", on=False, back=True); px, py, pw, ph = f["pane"]; R["pane"] = f["pane"]
    H("ax", op="move", pid=t.pid, window=t.win, x2=60, y2=120); w = [x for x in H("windows", pid=t.pid)["windows"] if x["id"] == t.win][0]; fx, fy = 100, 120 + t.tb; own = (w["x"] + fx, w["y"] + fy); pane = (px + fx * pw / w["w"], py + fy * ph / w["h"])
    H("glass", fps=120); time.sleep(1); a = t.at(100, 120)
    def go(lab, **kw):
        try: r = H("latency", n=60, m="stamped", **dict(a, **kw)); P = r.pop("posts", []); out[lab] = r; say("latency", lab, json.dumps(r))
        except Exception as x: out[lab] = {"error": repr(x)}; say(lab, repr(x))
    go("own window", glass=True, gx=own[0], gy=own[1])
    for fps in (60, 120): H("attach", pid=t.pid, window=t.win, fps=fps); time.sleep(1); shot("speed-capture"); go("direct capture @%d" % fps, pane=True, glass=True, gx=pane[0], gy=pane[1])
    H("detach"); r = H("layer", ctx=t.ctx); time.sleep(1); shot("speed-layer"); out["layer attach"] = dict(r, ctx=t.ctx); go("layer host", glass=True, gx=pane[0], gy=pane[1]); H("glass", off=True); H("unlayer"); t.kill(); save()
    cost = out["cost"] = {}
    for anim in ("0", "1"):
        t = kit("kit", "--animate", anim); H("ax", op="move", pid=t.pid, window=t.win, x2=60, y2=120); time.sleep(1.5); k = "animating" if anim == "1" else "still"; cost[k + "/app alone"] = load(); H("attach", pid=t.pid, window=t.win, fps=60); time.sleep(1); H("reset"); cost[k + "/capture"] = load(); cost[k + "/capture stats"] = H("stats"); H("detach"); H("layer", ctx=t.ctx); time.sleep(1); cost[k + "/layer"] = load(); H("unlayer"); t.kill(); say("cost", k, json.dumps(cost[k + "/capture"]), json.dumps(cost[k + "/layer"])); save()
    # scroll smoothness: drive a long scroll at the display's rate and look at the pane's frame gaps
    for name in ("kit", "electron"):
        try:
            t = MAKE[name](); H("attach", pid=t.pid, window=t.win, fps=60); time.sleep(1); H("reset"); t0 = time.time()
            while time.time() - t0 < 5: H("input", kind="swipe", m="stamped", **t.at(420, 210))
            out["scroll/" + name] = H("stats"); say("scroll", name, json.dumps(out["scroll/" + name])); H("detach"); t.kill()
        except Exception as x: out["scroll/" + name] = {"error": repr(x)}
# ---- 3 window management
def manage():
    out = R["manage"] = {}
    for name in ("kit", "electron"):
        t = MAKE[name](); time.sleep(1); o = out[name] = {}; H("attach", pid=t.pid, window=t.win); time.sleep(.6)
        for sz in ((900, 600), (500, 350), (320, 200)): r = H("ax", op="size", pid=t.pid, window=t.win, x2=sz[0], y2=sz[1]); r["asked"] = sz; r["stream"] = H("stats")["px"]; r["reconf"] = H("reconf", window=t.win); o["%dx%d" % sz] = r
        a = time.time(); H("attach", pid=t.pid, window=t.win); o["restart_ms"] = (time.time() - a) * 1000; t.kill(); time.sleep(1); o["after quit"] = H("stats"); say("manage", name, json.dumps(o)); save()
# ---- the overlay itself: a real pointer and keyboard on the pane, cmux in front, the app behind it
def overlay():
    out = R["overlay"] = {}; rec = None
    for name in ("kit", "sui", "electron", "safari"):
        o = out[name] = {}
        try: t = MAKE[name]()
        except Exception as x: o["error"] = repr(x); continue
        time.sleep(1.2)
        for place in ["behind"] + (["parked"] if VD else []):
            H("ax", op="move", pid=t.pid, window=t.win, x2=(VD[0] + 40 if place == "parked" else 960), y2=(VD[1] + 60 if place == "parked" else 160)); time.sleep(.6); H("attach", pid=t.pid, window=t.win); f = H("forward", on=True, front=True, clear=True, m="stamped", primed=False); time.sleep(.8); f = H("forward", on=True, m="stamped"); px, py, pw, ph = f["pane"]; w = [x for x in H("windows", pid=t.pid)["windows"] if x["id"] == t.win][0]
            hw = f["win"]; S = lambda x, y: (px + x * pw / w["w"], py + (y + t.tb) * ph / w["h"]); hb = [x for x in H("windows")["windows"] if x["id"] == hw][0]; hid = lambda kind, x, y, **k: H("input", kind=kind, m="hid", pid=0, window=hw, x=S(x, y)[0] - hb["x"], y=S(x, y)[1] - hb["y"], **k)
            if name in ("kit", "electron"): rec = subprocess.Popen(["screencapture", "-v", "-V", "14", "-x", OUT + "/overlay-%s-%s.mov" % (name, place)]); time.sleep(1.5)
            row = o[place] = {}
            def step(g, ok, *acts):
                t.mark(); [x() or time.sleep(.25) for x in acts]; time.sleep(.45); k = H("forward", on=True, m="stamped"); row[g] = {"ok": bool(ok(t.new())), "hostStillKey": k["key"], "ev": sorted(set(x["e"] for x in t.new()))[:10]}
            has = lambda *k: (lambda ev: any(x["e"] in k for x in ev)); txt = lambda s: (lambda ev: s in ([x["v"] for x in ev if x["e"] == "text"] or [""])[-1])
            step("click button", has("button.click"), lambda: hid("click", 80, 30)); step("press custom view", has("flip.down"), lambda: hid("click", 100, 120)); step("hover", has("hover.enter", "hover.move"), lambda: hid("hover", 110, 125)); step("drag slider", lambda ev: any(x["e"] == "slider" and x["v"] > 50 for x in ev), lambda: hid("drag", 40, 200, x2=S(150, 200)[0] - hb["x"], y2=S(150, 200)[1] - hb["y"]))
            step("scroll", has("scroll"), lambda: hid("swipe", 420, 210)); step("click text and type", txt("hi"), lambda: hid("click", 420, 60), lambda: hid("key", 0, 0, code=4, text="h"), lambda: hid("key", 0, 0, code=34, text="i")); step("dead key (composition)", txt("\u00e9"), lambda: hid("key", 0, 0, code=14, flags=0x80000), lambda: hid("key", 0, 0, code=14)); step("Cmd-K", has("shortcut"), lambda: hid("key", 0, 0, code=40, flags=0x100000)); step("right-click", lambda ev: bool(menus(t)), lambda: H("input", kind="rclick", m="hid", pid=0, window=hw, x=S(100, 270)[0] - hb["x"], y=S(100, 270)[1] - hb["y"])); shot("overlay-menu-%s-%s" % (name, place)); hid("key", 0, 0, code=53); time.sleep(.4)
            say("overlay", name, place, {k: v["ok"] for k, v in row.items()}, {k: v["hostStillKey"] for k, v in row.items()}); shot("overlay-%s-%s" % (name, place)); rec and rec.wait(25); rec = None; H("forward", on=False, back=True); H("detach"); save()
        t.kill()
def real():
    out = R["real"] = {}; open("/tmp/note.txt", "w").write("start\n"); subprocess.run(["open", "-g", "-a", "TextEdit", "/tmp/note.txt"]); subprocess.run(["open", "-g", "-a", "Calculator"]); time.sleep(4); C = cover()
    for app in ("TextEdit", "Calculator"):
        ws = [w for w in H("windows")["windows"] if w["owner"] == app and w["layer"] == 0 and w["on"] and w["h"] > 150]
        if not ws: out[app] = "no window"; continue
        w = ws[0]; o = out[app] = {}; C.mark(); H("attach", pid=w["pid"], window=w["id"]); time.sleep(.8); H("watch", on=True, window=w["id"], cover=C.win)
        if app == "TextEdit": H("input", kind="click", pid=w["pid"], window=w["id"], x=60, y=80, m="stamped"); time.sleep(.3); H("input", kind="type", text="typed from the pane", pid=w["pid"], window=w["id"], x=0, y=0, m="stamped")
        else:
            for ch, cd in (("7", 26), ("+", 24), ("8", 28), ("=", 24)): H("input", kind="key", code=cd, text=ch, flags=(0x20000 if ch == "+" else 0), pid=w["pid"], window=w["id"], m="stamped"); time.sleep(.2)
        time.sleep(.6); o["watch"] = H("watch", on=False); o["person"] = [x["e"] for x in C.new()]; H("snap", path=OUT + "/real-%s.png" % app); H("detach"); say("real", app, json.dumps(o)); subprocess.run([BIN + "/WinShareFront", str(C.pid)]); time.sleep(.4)
    C.kill(); subprocess.run(["pkill", "-x", "TextEdit"]); subprocess.run(["pkill", "-x", "Calculator"])
# ---- b: another login session over loopback Screen Sharing
def session():
    import vnc_probe as V; out = R["session"] = {}; pw = "probe-%d" % os.getpid(); sh = lambda c, t=60: subprocess.run(["bash", "-c", c], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True, timeout=t).stdout[-1500:]
    out["setup"] = sh("bash %s/session_setup.sh %s" % (os.path.dirname(os.path.abspath(__file__)), pw), 240); say("session setup", out["setup"][-600:]); save()
    def tryit(lab, user, p, want):
        t0 = time.time()
        try: v = V.VNC(user, p, want); out[lab] = dict(v.info, connect_s=round(time.time() - t0, 2)); say("vnc", lab, json.dumps(out[lab])); return v
        except Exception as x: out[lab] = {"error": repr(x), "connect_s": round(time.time() - t0, 2)}; say("vnc", lab, repr(x))
    t = kit("kit", "--front", "1"); H("ax", op="move", pid=t.pid, window=t.win, x2=60, y2=120); time.sleep(1); w = [x for x in H("windows", pid=t.pid)["windows"] if x["id"] == t.win][0]
    v = tryit("same account, share the console", "lume", "lume", 1)
    if v:
        o = out["loopback, same session"] = {}
        try: V.png(v, OUT + "/vnc-console.png"); H("watch", on=True, window=t.win, cover=0); o["click to frame"] = V.latency(v, int(w["x"] + 100), int(w["y"] + 120 + t.tb)); o["cursorMoved"] = H("watch", on=False)["cursorMoved"]
        except Exception as x: o["error"] = repr(x)
        t.kill(); t = kit("kit", "--animate", "1", "--front", "1"); time.sleep(1)
        try: v.k.close(); v = V.VNC("lume", "lume", 1); v.ask(0); v.update(); c0 = cpu(); o["motion"] = V.motion(v); c1 = cpu(); o["cpu"] = {k: round((c1[k][0] - c0.get(k, [0])[0]) / 6 * 100, 1) for k in c1}
        except Exception as x: o["error2"] = repr(x)
        say("loopback", json.dumps(o)); v.k.close(); save()
    v = tryit("same account, its own session", "lume", "lume", 2)
    if v: out["who-same"] = sh("who; ps -axo user,comm | grep -c '[l]oginwindow'"); v.k.close()
    v = tryit("other account, its own session", "winshare2", pw, 2)
    if v:
        o = out["second session"] = {}; time.sleep(20); o["who"] = sh("who; ps -axo user,pid,comm | grep -E '[l]oginwindow|[D]ock.app|[F]inder.app|Setup Assistant'; stat -f 'console %Su' /dev/console")
        try:
            V.png(v, OUT + "/vnc-second.png"); o["app"] = sh("bash %s/session_app.sh %s" % (os.path.dirname(os.path.abspath(__file__)), BIN)); time.sleep(4); r = json.loads([l for l in open("/tmp/second.log") if '"ready"' in l][0]); v.k.close(); v = V.VNC("winshare2", pw, 2); V.png(v, OUT + "/vnc-second-app.png"); o["size"] = [v.w, v.h]
            H("watch", on=True, window=0, cover=0); fx, fy = 60 + 100, v.h - 300 - 440 + 120; o["click to frame"] = V.latency(v, fx, fy); o["person"] = H("watch", on=False); o["clicks seen"] = sum('"flip.down"' in l for l in open("/tmp/second.log")); o["files"] = sh("sudo -u winshare2 ls /Users/lume/Documents 2>&1; sudo -u winshare2 security list-keychains"); o["ax across sessions"] = H("ax", op="press", pid=r["pid"], window=r["window"], x=80, y=60); o["sck lists it"] = any(x["pid"] == r["pid"] for x in H("windows")["windows"]); o["ps"] = sh("ps -axo user,rss | awk '$1==\"winshare2\"{n++;m+=$2}END{print n\" processes, \"m/1024\" MB\"}'")
        except Exception as x: o["error"] = traceback.format_exc()[-600:]
        say("second session", json.dumps(o)); v.k.close()
    t.kill()
H = Host()
for f in (permissions, vdisplay, capture, children, manage, speed, control, overlay, real, session):
    if ONLY and f.__name__ not in ONLY and f.__name__ not in ("permissions", "vdisplay"): continue
    say("SECTION", f.__name__); t0 = time.time()
    try: f()
    except Exception as x:
        R.setdefault("errors", {})[f.__name__] = traceback.format_exc(); say("ERROR", f.__name__, traceback.format_exc()[-700:]); shot("error-" + f.__name__)
        subprocess.run(["pkill", "-x", "TargetKit"]); subprocess.run(["pkill", "-x", "TargetSUI"]); subprocess.run(["pkill", "-x", "Electron"])
        if H.p.poll() is not None: H.__init__()
    say("SECTION-END", f.__name__, "%.0f s" % (time.time() - t0)); save()
shot("final"); subprocess.run("ls -la ~/Library/Group\\ Containers/group.com.apple.replayd/; plutil -p ~/Library/Group\\ Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist", shell=True, stdout=open(OUT + "/approvals.txt", "w"), stderr=subprocess.STDOUT)
try: H("quit")
except Exception: pass
