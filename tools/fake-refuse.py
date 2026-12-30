"""End-to-end check that asking for a new scan during a walk is refused and leaves the walk alone. Run like fake-phone.py."""
import pathlib, sys, time
src = (pathlib.Path(__file__).parent / "fake-phone.py").read_text().split('run(pos, 1)\nsend("startTogether"')[0]
src = src.replace("__file__", repr(str(pathlib.Path(__file__).resolve()))).replace('"--together" in sys.argv', "False")
exec(src)
run(pos, 1); send("command", {"_0": "startWalk"}); run([3, 1.2, 3], 4)
other = str(uuid.uuid4()).upper(); send("startTogether", {"house": house["id"], "session": other}); run(pos, 1.5)
refused = state.get("answering") == other and state.get("session") != other
send("finish", {"session": other, "cancel": True}); run([4, 1.2, 3], 3)
alive = state["walking"] and state["samples"] > 15
send("command", {"_0": "endWalk"}); run(pos, 1.5)
print("ok  " if refused else "FAIL", "refused"); print("ok  " if alive else "FAIL", "walk untouched", state["samples"]); sys.exit(not (refused and alive))
