"""Makes the signal shortcut that the phone app offers to add. Called by `make phone`.
It names this build's own app ID, so it is made here and never shared. Apple signs it through
the `shortcuts` tool, which needs a Mac signed in to iCloud. Without it the app shows how to
make the shortcut by hand."""
import pathlib, plistlib, re, subprocess, sys
root = pathlib.Path(__file__).resolve().parent.parent
conf = dict(re.findall(r"^[ \t]*(\w+)[ \t]*=[ \t]*(\S.*?)[ \t]*$", (root / "Local.xcconfig").read_text(), re.M))
out = root / "build/Shortcut/WiFi Map signal.shortcut"; plain = root / "build/signal-unsigned.shortcut"
app, uid = conf["BUNDLE_PREFIX"] + ".phone", "5B0C7F1E-0000-4000-8000-00000000000{}".format

def action(name, **p): return {"WFWorkflowActionIdentifier": name, "WFWorkflowActionParameters": p}
def detail(n, what): return action("is.workflow.actions.getwifi", UUID=uid(n), WFNetworkDetailsNetwork="Wi-Fi", WFWiFiDetail=what)
def result(n): return {"WFSerializationType": "WFTextTokenString", "Value": {"string": "\ufffc", "attachmentsByRange": {
    "{0, 1}": {"Type": "ActionOutput", "OutputName": "Network Details", "OutputUUID": uid(n)}}}}
def when(mode, **p): return action("is.workflow.actions.conditional", GroupingIdentifier=uid(7), WFControlFlowMode=mode, **p)
def repeat(mode, **p): return action("is.workflow.actions.repeat.count", GroupingIdentifier=uid(9), WFControlFlowMode=mode, **p)
data = plistlib.dumps({
    "WFWorkflowActions": [
        # The app starts this from its own screen, so the first step goes straight back there.
        action("is.workflow.actions.openapp", WFAppIdentifier=app, WFSelectedApp={"BundleIdentifier": app, "Name": "WiFi Map", "TeamIdentifier": conf["DEVELOPMENT_TEAM"]}),
        repeat(0, WFRepeatCount=100000), detail(1, "RSSI"), detail(2, "Channel Number"), detail(3, "BSSID"),
        action(app + ".RecordReading", UUID=uid(4), rssi=result(1), channel=result(2), bssid=result(3), AppIntentDescriptor={
            "AppIntentIdentifier": "RecordReading", "BundleIdentifier": app, "Name": "WiFi Map", "TeamIdentifier": conf["DEVELOPMENT_TEAM"]}),
        when(0, WFCondition=4, WFConditionalActionString="stop", WFInput={"Type": "Variable", "Variable": {
            "WFSerializationType": "WFTextTokenAttachment", "Value": {"Type": "ActionOutput", "OutputName": "Record Wi-Fi Reading", "OutputUUID": uid(4)}}}),
        action("is.workflow.actions.exit"), when(2, UUID=uid(6)),
        repeat(2, UUID=uid(8))],
    "WFWorkflowClientVersion": "2605.0.5", "WFWorkflowMinimumClientVersion": 900, "WFWorkflowMinimumClientVersionString": "900",
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 463140863, "WFWorkflowIconGlyphNumber": 59511},
    "WFWorkflowTypes": [], "WFWorkflowInputContentItemClasses": [], "WFWorkflowImportQuestions": [], "WFQuickActionSurfaces": [],
    "WFWorkflowHasShortcutInputVariables": False, "WFWorkflowOutputContentItemClasses": []}, fmt=plistlib.FMT_BINARY)
if out.exists() and plain.exists() and plain.read_bytes() == data: sys.exit()
out.parent.mkdir(parents=True, exist_ok=True); [f.unlink() for f in out.parent.glob("*.shortcut")]; plain.write_bytes(data)
# Xcode copies this folder into the app but never removes what is gone from it.
for old in root.glob("build/dd-ios/Build/Products/*/*.app/Shortcut/*.shortcut"): old.unlink()
new = root / "build/signal-signed.shortcut"; new.unlink(missing_ok=True)
try:
    r = subprocess.run(["shortcuts", "sign", "--mode", "anyone", "--input", str(plain), "--output", str(new)], capture_output=True, text=True, timeout=60)
    good, why = r.returncode == 0 and new.exists() and new.stat().st_size > 0, r.stderr.strip()
except (OSError, subprocess.TimeoutExpired) as e: good, why = False, str(e)
# Only a finished file goes into the app. Anything else means the manual steps.
if good: new.chmod(0o644); new.replace(out)
else:
    new.unlink(missing_ok=True)
    print("Note: the signal shortcut could not be signed, so the app will show how to make it by hand. "
          "Sign in to iCloud on this Mac and run make phone again to include it.\n  " + why)
