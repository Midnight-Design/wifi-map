"""End-to-end check of the live view, pause, and redoing a room. Run like fake-phone.py."""
import json, pathlib, re, sys, time
src = (pathlib.Path(__file__).parent / "fake-phone.py").read_text().split('run(pos, 1)\nsend("startTogether"')[0]
src = src.replace("__file__", repr(str(pathlib.Path(__file__).resolve()))).replace('"--together" in sys.argv', "True")
exec(src)
def check(name, ok): print(("ok   " if ok else "FAIL ") + name, flush=True); failed.append(name) if not ok else None
failed = []
mine = str(uuid.uuid4()).upper(); run(pos, 1); send("startTogether", {"house": house["id"], "session": mine}); time.sleep(.5)
down = dict(house, surfaces=[s for s in house["surfaces"] if s["m"][13] < 2.6], floors=house["floors"][:1], rooms=house["rooms"][:4], furniture=house["furniture"][:3])
send("draft", {"_0": down}); run([5.8, 1.2, 1.5], 5)
kept = state["samples"]; check("room 1 recorded", kept > 10)
room2 = clock(); run([5.8, 1.2, 4.5], 3); send("command", {"_0": "scanHere"}); run(pos, 1); check("hold-still countdown", state.get("holdLeft", 0) > 3)
while state.get("hold"): run(pos, .5)
run(pos, 1); check("room 2 has a scan", state["stops"] == 1); check("signal is reported", state.get("rssi", 0) < 0)
print("note:", re.sub(r"GHz: -?\d+", "GHz: n", state.get("note", ""))); print("SHOT", flush=True); run([3, 1.2, 4.5], 4)
before = state["samples"]; send("discard", {"since": room2, "session": str(uuid.uuid4()).upper()}); time.sleep(.6)
check("a redo from another recording is ignored", state["stops"] == 1 and state["samples"] >= before)
send("discard", {"since": room2, "session": mine}); time.sleep(.6)
check("redo throws away room 2 only", state["stops"] == 0 and abs(state["samples"] - kept) < 8)
send("command", {"_0": "pause"}); time.sleep(.3); a, s = state["samples"], state["seconds"]; run([4, 1.2, 4.5], 3)
check("pause stops readings and the clock", state["samples"] - a <= 2 and state["seconds"] - s <= 1 and state["paused"])
send("command", {"_0": "resume"}); run([6, 1.2, 4.5], 3); check("resume records again", state["samples"] > a + 6)
send("house", {"_0": house}); send("command", {"_0": "endWalk"}); time.sleep(1); check("saved", state.get("note", "").startswith("Saved"))
sys.exit(bool(failed))
