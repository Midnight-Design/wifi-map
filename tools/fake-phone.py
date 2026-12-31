"""Stands in for the iPhone so the Mac app can be tested end to end.
Walks the example house while the Mac takes real Wi-Fi readings.
  python3 tools/fake-phone.py &  then run the Mac app with WIFIMAP_LOCAL=1 WIFIMAP_DATA=/some/folder
Add WIFIMAP_NAMES='Your network' to hear your own devices through a USB adapter.
"""
import json, socket, subprocess, sys, threading, time, uuid, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
house = json.loads(subprocess.check_output(["node", "--input-type=module", "-e",
    f"import {{demoHouse}} from '{root}/Viewer/demo.js'; console.log(JSON.stringify(demoHouse))"]))
house.update(id=str(uuid.uuid4()).upper(), scanned=800000000)
clock = lambda: time.clock_gettime(time.CLOCK_UPTIME_RAW) + 5000   # a phone's clock differs from the Mac's
srv = socket.create_server(("127.0.0.1", 47801)); c, _ = srv.accept(); lock = threading.Lock(); state = {}
def send(k, v):
    with lock: c.sendall(json.dumps({k: v}).encode() + b"\n")
def reader():
    for line in c.makefile():
        m = json.loads(line)
        if "ping" in m: send("pong", {"id": m["ping"]["id"], "phone": clock()})
        elif "state" in m: state.update(m["state"]["_0"]); state.setdefault("holdStill", None); state["hold"] = "holdStill" in m["state"]["_0"]; state["trouble"] = m["state"]["_0"].get("trouble")
        elif "orb" in m: state["orbs"] = state.get("orbs", 0) + 1
threading.Thread(target=reader, daemon=True).start()
together = "--together" in sys.argv   # the house arrives only at the end, as in a one-pass scan
send("hello", {"device": "fake"})
if not together: send("house", {"_0": house})
time.sleep(3)
seq = 0; pos = [1.0, 1.2, 3.0]; batch = []
def run(to, secs, ok=True):
    global seq, pos
    a, n = pos[:], int(secs * 10)
    for i in range(1, n + 1):
        pos = [a[k] + (to[k] - a[k]) * i / n for k in range(3)]; seq += 1
        batch.append({"seq": seq, "t": clock(), "p": pos, "ok": ok}); time.sleep(0.1)
        if len(batch) == 3: send("poses", {"_0": batch[:]}); batch.clear()   # the real phone sends three at a time
run(pos, 1)
send("startTogether", {"house": house["id"], "session": str(uuid.uuid4()).upper()}) if together else send("command", {"_0": "startWalk"})
run([5.8, 1.2, 1.5], 7)
send("accessPoint", {"_0": {"name": "Hall", "p": [1.2, 1.4, 1]}}); send("command", {"_0": "scanHere"}); run(pos, 1)
while state.get("hold"): run(pos, 0.5)
run([5.8, 1.2, 4.5], 5); run([6.4, 4.0, 4.7], 6); run([7, 4.0, 4.7], 3, ok=False); run([10, 4.0, 4.7], 6)
if together: send("house", {"_0": house})
send("command", {"_0": "endWalk"}); run(pos, 2)
print(json.dumps(state)); sys.exit(0 if state.get("samples", 0) > 15 else 1)
