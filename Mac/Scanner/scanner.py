"""Runs inside the Linux machine and listens through the USB adapter. The Mac app starts it and reads one
JSON object per line. It stops when the app goes away, which closes its input.

  python3 scanner.py COUNTRY [YOUR NETWORK NAME]...

Every reading carries its age in seconds, because Linux and the Mac do not share a clock.
"""
import json, os, re, select, socket, struct, subprocess, sys, threading, time

OUT = threading.Lock()
def say(**m):
    with OUT: print(json.dumps(m, ensure_ascii=False), flush=True)

def channel(freq):
    """(band, channel) of a frequency in MHz."""
    if freq == 2484: return "2.4", 14
    if 2400 < freq < 2500: return "2.4", (freq - 2407) // 5
    if 5150 <= freq < 5925: return "5", (freq - 5000) // 5
    if 5925 < freq <= 7125: return "6", (freq - 5950) // 5
    return None, 0

def text(s):
    """iw writes anything beyond plain letters as \\xNN."""
    raw = re.sub(rb"\\x([0-9a-fA-F]{2})", lambda m: bytes([int(m[1], 16)]), s.encode("utf-8", "surrogateescape"))
    return raw.decode("utf-8", "replace").strip("\0")

def networks(report):
    """Networks in the output of `iw dev X scan`."""
    out = []
    for part in re.split(r"^BSS (?=[0-9a-f]{2}:)", report, flags=re.M)[1:]:
        def find(pattern, kind=str):
            m = re.search(pattern, part, re.M); return kind(m[1]) if m else None
        freq, rssi = find(r"^\tfreq: (\d+)", int), find(r"^\tsignal: (-?[\d.]+) dBm", float)
        band, ch = channel(freq or 0)
        if not band or rssi is None: continue
        n = {"bssid": part[:17].lower(), "band": band, "ch": ch, "freq": freq, "rssi": round(rssi), "width": width(part), "age": (find(r"^\tlast seen: (\d+) ms ago", int) or 0) / 1000}
        name = find(r"^\tSSID: ?(.*)$")
        if name and (name := text(name)): n["ssid"] = name
        busy, joined = find(r"channel utili[sz]ation: (\d+)/255", int), find(r"station count: (\d+)", int)
        if busy is not None: n["busy"] = round(busy / 2.55)
        if joined is not None: n["joined"] = joined
        out.append(n)
    return out

def width(part):
    """Channel width in MHz. Newer standards repeat it, so the widest one said is the real one."""
    # The first pattern is the older standard's own field, whose "80" also covers 160 when a second segment is given.
    wide = [int(w) for w in re.findall(r"(?<!Supported )[Cc]hannel [Ww]idth: (?:\d+ \()?(\d+)(?:\+\d+)? MHz", part)]
    a, b = (re.search(rf"center freq segment {i}: (\d+)", part) for i in (1, 2))
    if a and b and int(b[1]) and abs(int(a[1]) - int(b[1])) == 8: wide.append(160)
    if re.search(r"secondary channel offset: (above|below)", part): wide.append(40)
    return max(wide, default=20)

# Radiotap fields up to the signal, as (size, alignment).
FIELDS = [(8, 8), (1, 1), (1, 1), (4, 2), (2, 2), (1, 1)]
def heard(packet):
    """(frequency, signal, frame) of a captured packet."""
    if len(packet) < 8 or packet[0]: return None
    size, present = struct.unpack_from("<HI", packet, 2); at = 8; more = present
    while more >> 31:
        if at + 4 > len(packet): return None
        more, = struct.unpack_from("<I", packet, at); at += 4
    freq = rssi = None
    for bit, (n, align) in enumerate(FIELDS):
        if not present >> bit & 1: continue
        at = (at + align - 1) // align * align
        if at + n > len(packet): return None
        if bit == 1 and packet[at] & 0x40: return None   # damaged on the way
        if bit == 3: freq, = struct.unpack_from("<H", packet, at)
        if bit == 5: rssi, = struct.unpack_from("<b", packet, at)
        at += n
    return (freq, rssi, packet[size:]) if freq and rssi else None

def sender(frame):
    """(device, access point) when a device on this access point's network sent this frame. Only addresses are looked at.
    Management frames are left out: any passing phone sends those to an access point it never joins."""
    if len(frame) < 16: return None
    kind, sub, to, by = frame[0] >> 2 & 3, frame[0] >> 4, frame[1] & 1, frame[1] >> 1 & 1
    one, two = frame[4:10], frame[10:16]
    if kind == 2 and to and not by: device, ap = two, one
    elif kind == 1 and sub in (10, 11): device, ap = two, one   # asking for saved-up data, or for quiet
    else: return None
    if ap[0] & 1: return None
    device = bytes([device[0] & 0xFE]) + device[1:]
    return tuple(":".join(f"{b:02x}" for b in a) for a in (device, ap)) if device != ap else None

def run(*a, wait=15):
    r = subprocess.run(a, capture_output=True, text=True, errors="surrogateescape", timeout=wait); return r.returncode, r.stdout, r.stderr.strip()

def adapter():
    for n in sorted(os.listdir("/sys/class/net")):
        if n != "ears" and os.path.exists(f"/sys/class/net/{n}/phy80211"): return n

def usable(phy_report):
    """Frequencies this adapter may listen on. On 6 GHz only the channels where networks announce themselves."""
    out = []
    for f, rest in re.findall(r"\* (\d+)(?:\.\d+)? MHz \[\d+\](.*)", phy_report):
        f = int(f); band, ch = channel(f)
        if band and "disabled" not in rest and (band != "6" or ch % 16 == 5) and f != 2484: out.append(f)
    return sorted(set(out))

class Ears(threading.Thread):
    """Hears devices talking to the user's own access points. Everyone else's are dropped here, unread."""
    def __init__(self, own):
        super().__init__(daemon=True); self.own = own; self.seen = {}; self.lock = threading.Lock(); self.working = False
        self.sock = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.htons(3)); self.sock.bind(("ears", 0))
    def run(self):
        last = time.monotonic()
        while True:
            try:
                if select.select([self.sock], [], [], 0.2)[0]: self.take(self.sock.recv(512))
            except OSError: return   # unplugged
            if time.monotonic() - last > 0.5: last = time.monotonic(); self.flush()
    def take(self, packet):
        h = heard(packet)
        if not h: return
        self.working = True; s = sender(h[2])
        if s and s[1] in self.own: self.seen.setdefault((s[0], s[1], h[0]), []).append((h[1], time.monotonic()))
    def flush(self):
        now = time.monotonic(); seen, self.seen = self.seen, {}
        for (device, ap, freq), l in seen.items():
            band, ch = channel(freq); l.sort(); rssi = l[len(l) // 2][0]
            say(device=device, bssid=ap, band=band, ch=ch, rssi=rssi, age=round(now - sum(t for _, t in l) / len(l), 3))

def main(country, names):
    for _ in range(40):   # loading firmware takes a few seconds
        if (dev := adapter()): break
        time.sleep(0.5)
    else: return say(error="no adapter")
    if re.fullmatch("[A-Z]{2}", country): run("iw", "reg", "set", country)
    phy = "phy" + open(f"/sys/class/net/{dev}/phy80211/index").read().strip()
    run("iw", "dev", "ears", "del")
    code, _, err = run("ip", "link", "set", dev, "up")
    if code: return say(error=err or "the adapter did not start")
    all_, own, active = usable(run("iw", "phy", phy, "info")[1]), {}, {}
    say(ready=dev, bands=sorted({channel(f)[0] for f in all_}, key=float), channels=len(all_))
    if not all_: return say(error="the adapter has no usable channels")
    ears = None
    if run("iw", "dev", dev, "interface", "add", "ears", "type", "monitor")[0] == 0 and run("ip", "link", "set", "ears", "up")[0] == 0:
        ears = Ears(own); ears.start()
    turn, fails, round_ = 0, 0, 0
    while True:
        # Channels known to be in use every time, and a few others in turn, so new networks still turn up.
        now = time.monotonic(); known = [f for f, t in active.items() if now - t < 90]; rest = [f for f in all_ if f not in known]
        # The first sweep covers everything.
        some = [rest[(turn + i) % len(rest)] for i in range(min(3, len(rest)))] if turn or active else rest; turn += 3
        began = time.monotonic()
        try: code, report, err = run("iw", "dev", dev, "scan", "freq", *map(str, sorted(known + some)), "flush")
        except subprocess.TimeoutExpired: return say(error="a scan never finished")
        if code:
            fails += 1
            if not os.path.exists(f"/sys/class/net/{dev}"): return say(error="unplugged")
            if fails > 8: return say(error=err or "scans fail")
            time.sleep(0.4); continue
        fails = 0; nets = networks(report)
        for n in nets:
            active[n["freq"]] = time.monotonic()
            if n.get("ssid") in names: own[n["bssid"]] = n["freq"]
            elif "ssid" in n: own.pop(n["bssid"], None)   # renamed
            del n["freq"]
        say(nets=nets, took=round(time.monotonic() - began, 2), devices=bool(ears and ears.working))
        # A sweep passes each channel too quickly to hear many devices, so it stays on one of the user's own for a while.
        # Asked for this way, the adapter needs no slow change of mode. On an A6210 this tripled the device readings.
        mine = sorted(set(own.values()))
        if ears and mine:
            stay = 1.2; round_ += 1
            try:
                if run("iw", "dev", dev, "offchannel", str(mine[round_ % len(mine)]), str(int(stay * 1000)))[0] == 0: time.sleep(stay)
            except subprocess.TimeoutExpired: return say(error="the adapter stopped answering")

def leave_with_app():
    while os.read(0, 1024): pass
    os._exit(0)

if __name__ == "__main__":
    threading.Thread(target=leave_with_app, daemon=True).start()
    main(sys.argv[1], set(sys.argv[2:]))
