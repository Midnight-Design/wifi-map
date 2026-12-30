"""Writes Local.xcconfig, the only file that differs between machines. Called by `make`."""
import pathlib, re, subprocess, sys, uuid
f = pathlib.Path(__file__).resolve().parent.parent / "Local.xcconfig"
old = dict(re.findall(r"^[ \t]*(\w+)[ \t]*=[ \t]*(\S.*?)[ \t]*$", f.read_text(), re.M)) if f.exists() else {}
run = lambda *a, **k: subprocess.run(a, capture_output=True, text=True, **k).stdout
# Apple puts the team ID in the certificate Xcode makes once you sign in. Only one that is
# still valid and has its private key on this Mac can sign.
usable = set(re.findall(r"\b([0-9A-F]{40})\b", run("security", "find-identity", "-v", "-p", "codesigning")))
found = re.findall(r"SHA-1 hash: ([0-9A-F]{40}).*?(-----BEGIN.*?END CERTIFICATE-----)", run("security", "find-certificate", "-a", "-c", "Apple Development", "-Z", "-p"), re.S)
certs = [(m[1], h) for h, pem in found if h in usable and (m := re.search(r"OU\s*=\s*(\w{10})", run("openssl", "x509", "-noout", "-subject", input=pem)))]
team = old.get("DEVELOPMENT_TEAM") or (certs[0][0] if certs else "")
if not old.get("DEVELOPMENT_TEAM") and len({t for t, _ in certs}) > 1:
    print(f"Signing with team {team}. To use another, set DEVELOPMENT_TEAM in Local.xcconfig. Found: {', '.join(sorted({t for t, _ in certs}))}")
new = {**old, "DEVELOPMENT_TEAM": team,
       # App IDs are unique across all of Apple, so every person needs their own.
       "BUNDLE_PREFIX": old.get("BUNDLE_PREFIX") or f"wifimap.u{uuid.uuid4().hex[:8]}",
       # By fingerprint, because two certificates can share a name. Without one the Mac app
       # still runs, signed for this machine only.
       "MAC_SIGN_IDENTITY": next((h for t, h in certs if t == team), "-")}
if new != old or not f.exists(): f.write_text("".join(f"{k} = {v}\n" for k, v in new.items()))
if "--phone" in sys.argv and not team:
    sys.exit("No Apple signing certificate found. A free Apple Account is enough:\n"
             "1. Open Xcode, Settings, Accounts, and add your Apple Account.\n"
             "2. Select it, click Manage Certificates, then +, Apple Development.\n"
             "3. Run make phone again.")
