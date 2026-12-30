"""Prints the plugged-in iPhone's ID, or installs the app given as an argument on it. Called by `make phone`.
With several iPhones connected, choose one: PHONE="its name" make phone"""
import json, os, pathlib, subprocess, sys, tempfile

with tempfile.TemporaryDirectory() as d:
    out = pathlib.Path(d) / "devices.json"
    subprocess.run(["xcrun", "devicectl", "list", "devices", "--json-output", str(out)], check=True, stdout=subprocess.DEVNULL)
    devices = json.loads(out.read_text())["result"]["devices"]
phones = [x for x in devices if x["hardwareProperties"].get("reality") == "physical" and x["hardwareProperties"].get("deviceType") == "iPhone"
          and x["connectionProperties"].get("tunnelState") != "unavailable"]
name = lambda x: x["deviceProperties"].get("name", "")
if want := os.environ.get("PHONE"):
    phones = [x for x in phones if want in (name(x), x["identifier"], x["hardwareProperties"].get("udid"))]
# The cable wins, because that is the phone the Mac app will talk to. Without one, Wi-Fi works for installing.
phones = [x for x in phones if x["connectionProperties"].get("transportType") == "wired"] or phones
if not phones:
    sys.exit("No iPhone found. Plug it in, unlock it, tap Trust if asked, then run make phone again.")
if len(phones) > 1:
    sys.exit(f'Several iPhones are connected: {", ".join(map(name, phones))}. Unplug the others, or run PHONE="name" make phone.')
if len(sys.argv) == 1:
    print(phones[0]["hardwareProperties"]["udid"])
else:
    sys.exit(subprocess.run(["xcrun", "devicectl", "device", "install", "app", "--device", phones[0]["identifier"], sys.argv[1]]).returncode)
