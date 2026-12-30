"""End-to-end check that adding rooms carries on the house's last walk. Run like fake-phone.py."""
import pathlib, sys, time
src = (pathlib.Path(__file__).parent / "fake-phone.py").read_text().split('run(pos, 1)\nsend("startTogether"')[0]
src = src.replace("__file__", repr(str(pathlib.Path(__file__).resolve()))).replace('"--together" in sys.argv', "True")
exec(src)
def walk(seconds): run(pos, 1); send("startTogether", {"house": house["id"], "session": str(uuid.uuid4()).upper()}); time.sleep(.6); first = state["samples"]; run([5.8, 1.2, 1.5], seconds); return first, state["samples"]
def end(): send("house", {"_0": house}); send("command", {"_0": "endWalk"}); time.sleep(1.5)
_, n1 = walk(5); end(); n2, n3 = walk(5); end()
print(f"first sitting {n1} readings, second began at {n2} and reached {n3}")
sys.exit(not (n1 > 8 and n2 >= n1 and n3 > n2 + 8))
