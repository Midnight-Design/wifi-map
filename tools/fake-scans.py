"""End-to-end check that a scan survives tracking dropouts, and that a missed one is refused and says so for a few seconds. Run like fake-phone.py."""
import pathlib, sys, time
src = (pathlib.Path(__file__).parent / "fake-phone.py").read_text().split('run(pos, 1)\nsend("startTogether"')[0]
src = src.replace("__file__", repr(str(pathlib.Path(__file__).resolve()))).replace('"--together" in sys.argv', "True")
exec(src)
def check(name, good, said=""):
    print("ok  " if good else "FAIL", name, "|", said, flush=True); return bool(good)
def title(): return (state.get("trouble") or {}).get("title")
def missed(): return (title() or "").startswith("Scan missed")
def scan(name, lost_start, lost_end, away=False):
    before = state["stops"]
    while state.get("scanReadyIn", 0): run(pos, .3)
    send("command", {"_0": "scanHere"}); run(pos, 1.2, ok=not lost_start)
    if away: run([pos[0] + 3, pos[1], pos[2]], 3)
    # The Mac stays busy until the scan has a place, so tracking has to come back while it waits.
    while state.get("hold") and state["holdStill"] != "Saving this spot": run(pos, .3, ok=not lost_end)
    run(pos, 1.5, ok=not lost_end)
    while state.get("hold"): run(pos, .3)
    run(pos, 1.5)
    return check(name, (state["stops"] == before + 1) != away and (missed()) == away, (state["trouble"] or {}).get("help") or state.get("note", "").split(".")[0])
session = str(uuid.uuid4()).upper(); run(pos, 1); send("startTogether", {"house": house["id"], "session": session}); run(pos, 2)
r = [scan("steady", 0, 0), scan("walked away", 0, 0, True)]
run(pos, 6); r.append(check("the warning goes away by itself", title() is None))
r.append(scan("lost at both ends", 1, 1))
while state.get("scanReadyIn", 0): run(pos, .3)
def jump(lost): send("discard", {"since": clock() - 0.5, "session": session, "lost": lost}); run(pos, 1.5)
send("command", {"_0": "scanHere"}); run(pos, 2); jump(True); r.append(check("phone jumped during a scan", missed() and not state["hold"]))
run(pos, 2, ok=False); run(pos, 4, ok=False); send("command", {"_0": "scanHere"}); run(pos, 1.5, ok=False); r.append(check("lost before it began", missed() and not state["hold"]))
run(pos, 1); jump(False); r.append(check("room redone by choice", title() is None))
send("house", {"_0": house}); send("command", {"_0": "endWalk"}); time.sleep(1); sys.exit(not all(r))
