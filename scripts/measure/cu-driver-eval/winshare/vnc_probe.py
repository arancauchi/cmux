"""Minimal RFB client for macOS Screen Sharing over loopback: can this account get its own session, and how fast is a click?"""
import hashlib, json, os, socket, struct, subprocess, sys, time, zlib
now = lambda: time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
class VNC:
    def __init__(s, user, pw, want, host="127.0.0.1"):   # want: 1 console, 2 virtual display
        s.k = socket.create_connection((host, 5900), 10); s.k.settimeout(40); s.k.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1); s.info = {"banner": s.rd(12).decode().strip()}; s.bytes = 0
        s.k.sendall(b"RFB 003.889\n"); types = list(s.rd(s.rd(1)[0])); s.info["types"] = types; assert 30 in types, types; s.k.sendall(b"\x1e")
        g, kl = struct.unpack(">HH", s.rd(4)); p = int.from_bytes(s.rd(kl), "big"); pub = int.from_bytes(s.rd(kl), "big"); x = int.from_bytes(os.urandom(kl), "big")
        key = hashlib.md5(pow(pub, x, p).to_bytes(kl, "big")).hexdigest(); cred = b"".join((v.encode() + b"\0").ljust(64, b"\0") for v in (user, pw))
        enc = subprocess.run(["openssl", "enc", "-aes-128-ecb", "-nopad", "-K", key], input=cred, stdout=subprocess.PIPE, check=True).stdout
        s.k.sendall(enc + pow(g, x, p).to_bytes(kl, "big")); r = struct.unpack(">I", s.rd(4))[0]; s.info["auth"] = r; assert r == 0, "auth refused"
        s.k.sendall(b"\xc1"); s.w, s.h = struct.unpack(">HH", s.rd(4)); s.rd(16); name = s.rd(struct.unpack(">I", s.rd(4))[0]); s.info["size"] = [s.w, s.h]; fl = struct.unpack(">I", name[2:6])[0] if name[:1] == b"\0" and len(name) >= 22 else 0; s.info["flags"] = fl
        if fl & 4:
            b = s.rd(struct.unpack(">H", s.rd(2))[0]); s.info["allowed"] = struct.unpack(">I", b[2:6])[0]; s.info["consoleUser"] = b[10:].split(b"\0")[0].decode(); s.k.sendall(struct.pack(">HHIBB", 72, 1, 0, want, 0) + s.info["consoleUser"].encode().ljust(64, b"\0")); s.info["status"] = []
            while True:
                b = s.rd(struct.unpack(">H", s.rd(2))[0]); st = struct.unpack(">I", b[2:6])[0]; s.info["status"].append(st)
                if st in (0, 4): break
                assert st in (2, 3), "session refused, status %d" % st
        ver = struct.pack(">HI3I3I", 1, 2, 6, 1, 0, 15, 0, 0) + b"\xff" * 32; s.k.sendall(b"\x21\0" + struct.pack(">H", len(ver)) + ver); s.k.sendall(b"\x0a\0\0\x01")
        s.k.sendall(struct.pack(">BxxxBBBBHHHBBBxxx", 0, 32, 24, 0, 1, 255, 255, 255, 16, 8, 0)); s.k.sendall(struct.pack(">BxH3i", 2, 3, 6, 0, -223)); s.z = zlib.decompressobj(); s.fb = {}; s.probe = None
    def rd(s, n):
        b = bytearray()
        while len(b) < n:
            c = s.k.recv(min(1 << 20, n - len(b)))
            if not c: raise EOFError("closed after %d of %d" % (len(b), n))
            b += c
        if hasattr(s, "bytes"): s.bytes += n
        return bytes(b)
    def ask(s, inc=1): s.k.sendall(struct.pack(">BBHHHH", 3, inc, 0, 0, s.w, s.h))
    def update(s):   # one FramebufferUpdate; returns [(x, y, w, h, bytes)]
        while True:
            t = s.rd(1)[0]
            if t == 0: break
            if t == 2: continue
            if t == 3: s.rd(3); s.rd(struct.unpack(">I", s.rd(4))[0]); continue
            if t == 0x14: s.rd(7) if False else s.rd(struct.unpack(">xH", s.rd(3))[0]); continue
            raise ValueError("server message 0x%x" % t)
        s.rd(1); out = []
        for _ in range(struct.unpack(">H", s.rd(2))[0]):
            x, y, w, h, e = struct.unpack(">HHHHi", s.rd(12))
            if e == 0: out.append((x, y, w, h, s.rd(w * h * 4)))
            elif e == 6: out.append((x, y, w, h, s.z.decompress(s.rd(struct.unpack(">I", s.rd(4))[0]))))
            elif e == -223: s.w, s.h = w, h
            else: raise ValueError("encoding %d" % e)
        return out
    def mouse(s, x, y, b): s.k.sendall(struct.pack(">BBHH", 5, b, x, y))
    def lum(s, rects, px, py):
        v = None
        for x, y, w, h, d in rects:
            if x <= px < x + w and y <= py < y + h: o = ((py - y) * w + (px - x)) * 4; v = sum(d[o:o + 3]) // 3
        return v
def pct(a): a = sorted(a); return {"n": len(a), "p50": a[len(a) // 2] if a else None, "p95": a[min(len(a) - 1, int(len(a) * .95))] if a else None}
def png(v, path):
    v.ask(0); rows = [bytearray(v.w * 3) for _ in range(v.h)]; end = time.time() + 6; seen = 0
    v.k.settimeout(3)
    try:
        while time.time() < end and seen < v.w * v.h:
            for x, y, w, h, d in v.update():
                seen += w * h
                for r in range(h):
                    q = d[r * w * 4:(r + 1) * w * 4]; o = bytearray(w * 3); o[0::3] = q[2::4]; o[1::3] = q[1::4]; o[2::3] = q[0::4]
                    if y + r < len(rows): rows[y + r][x * 3:(x + w) * 3] = o
            v.ask(1)
    except socket.timeout: pass
    v.k.settimeout(40); ch = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d)); open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", v.w, v.h, 8, 2, 0, 0, 0)) + ch(b"IDAT", zlib.compress(b"".join(b"\0" + bytes(r) for r in rows), 6)) + ch(b"IEND", b""))
def latency(v, x, y, n=60):
    v.ask(0); cur = None; end = time.time() + 5
    while cur is None and time.time() < end: cur = v.lum(v.update(), x, y); v.ask(1)
    r = []; miss = 0
    for _ in range(n):
        want = not (cur or 0) > 128; t = now(); v.mouse(x, y, 0); v.mouse(x, y, 1); ok = False; v.k.settimeout(1.0)
        try:
            while now() - t < 9e8:
                l = v.lum(v.update(), x, y); v.ask(1)
                if l is not None and (l > 128) == want: r.append((now() - t) / 1e6); cur = l; ok = True; break
        except socket.timeout: pass
        miss += not ok; v.mouse(x, y, 0); time.sleep(.09)
    v.k.settimeout(40); return dict(pct(r), miss=miss)
def motion(v, secs=6):
    b0 = v.bytes; t0 = time.time(); ts = []; v.ask(1)
    while time.time() - t0 < secs:
        try: v.k.settimeout(1); v.update(); ts.append(now()); v.ask(1)
        except socket.timeout: v.ask(1)
    v.k.settimeout(40); g = [(b - a) / 1e6 for a, b in zip(ts, ts[1:])]; return dict(pct(g), fps=len(ts) / secs, mbps=(v.bytes - b0) * 8 / secs / 1e6)
