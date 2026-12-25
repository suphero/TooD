"""Usage: signing.py APP_ID OUT_DIR [DEVICE_NAME]

Picks the iPhone, a provisioning profile and a certificate already on this Mac, and writes
OUT_DIR/signing.env and entitlements.plist. It never contacts Apple.
"""
import datetime, hashlib, json, pathlib, plistlib, re, shlex, subprocess, sys

app_id, out, wanted = sys.argv[1], pathlib.Path(sys.argv[2]), (sys.argv[3:] or [""])[0]

listing = out / "devices.json"
subprocess.run(["xcrun", "devicectl", "list", "devices", "--json-output", listing], check=True, capture_output=True)
phones = []
for d in json.loads(listing.read_text())["result"]["devices"]:
    hardware, link = d["hardwareProperties"], d["connectionProperties"]
    name = d["deviceProperties"].get("name", "")
    if hardware.get("reality") != "physical" or hardware.get("platform") != "iOS":
        continue
    if name == wanted if wanted else link.get("transportType") == "wired":
        phones.append((name, hardware["udid"]))
if len(phones) != 1:
    sys.exit(f"Expected one matching iPhone, found {[p[0] for p in phones]}. Name it: ios/run.sh --device NAME")
name, udid = phones[0]

keys = set(re.findall(r"\b[0-9A-F]{40}\b", subprocess.run(
    ["security", "find-identity", "-v", "-p", "codesigning"], check=True, capture_output=True, text=True).stdout))
found = []
home = pathlib.Path.home() / "Library"
for folder in ("Developer/Xcode/UserData/Provisioning Profiles", "MobileDevice/Provisioning Profiles"):
    for path in (home / folder).glob("*.mobileprovision"):
        p = plistlib.loads(subprocess.run(["security", "cms", "-D", "-i", path], check=True, capture_output=True).stdout)
        rights = p["Entitlements"]
        team, pattern = rights["application-identifier"].split(".", 1)
        mine = keys & {hashlib.sha1(c).hexdigest().upper() for c in p["DeveloperCertificates"]}
        fits = pattern == app_id or (pattern.endswith("*") and app_id.startswith(pattern[:-1]))
        fresh = p["ExpirationDate"] > datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
        if fits and fresh and mine and rights.get("get-task-allow") and udid in p.get("ProvisionedDevices", []):
            found.append((len(pattern), str(path), team, sorted(mine)[0]))
if not found:
    sys.exit(f"No development profile on this Mac covers {app_id} on {name}. Create one in Xcode.")
_, profile, team, identity = max(found)

(out / "entitlements.plist").write_bytes(plistlib.dumps({
    "application-identifier": f"{team}.{app_id}",
    "com.apple.developer.team-identifier": team,
    "get-task-allow": True,
}))
(out / "signing.env").write_text(
    f"udid={shlex.quote(udid)}\nprofile={shlex.quote(profile)}\nidentity={identity}\n")
print(f"signing for {name}")
