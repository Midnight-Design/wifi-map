"""End-to-end check that a scan survives tracking dropouts, and that walking off still refuses it. Run like fake-phone.py."""
import pathlib, sys, time
src = (pathlib.Path(__file__).parent / "fake-phone.py").read_text().split('run(pos, 1)\nsend("startTogether"')[0]
src = src.replace("__file__", repr(str(pathlib.Path(__file__).resolve()))).replace('"--together" in sys.argv', "True")
exec(src)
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
    ok = (state["stops"] == before + 1) != away; print("ok  " if ok else "FAIL", name, "|", state.get("note", "").split(".")[0], flush=True); return ok
run(pos, 1); send("startTogether", {"house": house["id"], "session": str(uuid.uuid4()).upper()}); run(pos, 2)
r = [scan("steady", 0, 0), scan("lost at both ends", 1, 1), scan("walked away", 0, 0, True)]
send("house", {"_0": house}); send("command", {"_0": "endWalk"}); time.sleep(1); sys.exit(not all(r))
