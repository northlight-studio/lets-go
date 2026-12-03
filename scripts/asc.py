#!/usr/bin/env python3
"""Small App Store Connect API client for Let's Go.

Reads the team API key from ~/.appstoreconnect/letsgo_asc_api_key.json (never the repo).

  scripts/asc.py app                       # the app record, if it exists yet
  scripts/asc.py setup-testers EMAIL...    # Internal group with every build, testers added
  scripts/asc.py wait-build BUILD          # wait for a build to finish processing
  scripts/asc.py what-to-test BUILD FILE   # set the build's TestFlight "What to Test" from a text file
  scripts/asc.py next-build                # one more than the highest build Apple has
  scripts/asc.py next-version              # <year>.<month>.<n> for the next build (app_version.py)
"""
import base64, json, os, sys, time

import jwt
import requests

import app_version

KEY_FILE = os.path.expanduser("~/.appstoreconnect/letsgo_asc_api_key.json")
BUNDLE_ID = "com.yasser100ali.letsgo"
BASE = "https://api.appstoreconnect.apple.com"
GROUP = "Internal"


def _key():
    with open(KEY_FILE) as f:
        d = json.load(f)
    key = base64.b64decode(d["key"]).decode() if d.get("is_key_content_base64") else d["key"]
    return d, key


def _token():
    d, key = _key()
    now = int(time.time())
    return jwt.encode(
        {"iss": d["issuer_id"], "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        key, algorithm="ES256", headers={"kid": d["key_id"], "typ": "JWT"},
    )


def call(method, path, body=None, params=None, ok=(200, 201, 204)):
    r = requests.request(
        method, BASE + path, json=body, params=params, timeout=60,
        headers={"Authorization": "Bearer " + _token(), "Content-Type": "application/json"},
    )
    if r.status_code not in ok:
        raise SystemExit(f"{method} {path} -> {r.status_code}: {r.text[:800]}")
    return r.json() if r.text else {}


def app():
    data = call("GET", "/v1/apps", params={"filter[bundleId]": BUNDLE_ID})["data"]
    return data[0] if data else None


def setup_testers(emails):
    a = app()
    if not a:
        raise SystemExit(f"No App Store Connect app for {BUNDLE_ID} yet.")
    groups = call("GET", f"/v1/apps/{a['id']}/betaGroups")["data"]
    group = next((g for g in groups if g["attributes"]["isInternalGroup"]), None)
    if not group:
        group = call("POST", "/v1/betaGroups", {
            "data": {
                "type": "betaGroups",
                "attributes": {"name": GROUP, "isInternalGroup": True, "hasAccessToAllBuilds": True},
                "relationships": {"app": {"data": {"type": "apps", "id": a["id"]}}},
            }
        })["data"]
        print(f"Created internal group {group['id']}")
    for email in emails:
        existing = call("GET", "/v1/betaTesters", params={"filter[email]": email, "filter[apps]": a["id"]})["data"]
        if existing:
            call("POST", f"/v1/betaGroups/{group['id']}/relationships/betaTesters",
                 {"data": [{"type": "betaTesters", "id": existing[0]["id"]}]})
        else:
            call("POST", "/v1/betaTesters", {
                "data": {
                    "type": "betaTesters",
                    "attributes": {"email": email},
                    "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group["id"]}]}},
                }
            })
        print(f"{email} is in {group['attributes']['name']}")


def _all(path, params):
    """Every item of a paged App Store Connect list."""
    items = []
    while path:
        page = call("GET", path, params=params)
        items += page["data"]
        nxt = page.get("links", {}).get("next")
        path, params = (nxt.replace(BASE, ""), None) if nxt else (None, None)
    return items


def next_build():
    """Highest build number App Store Connect has for the app, plus one."""
    a = app()
    if not a:
        raise SystemExit("No app record.")
    builds = _all("/v1/builds", {"filter[app]": a["id"], "limit": 200, "fields[builds]": "version"})
    numbers = [int(b["attributes"]["version"]) for b in builds if b["attributes"]["version"].isdigit()]
    return max(numbers, default=0) + 1


def next_version():
    """The version for the next build, <year>.<month>.<n>, from the app's App Store versions and
    TestFlight trains. app_version.py has the rule; this only looks them up. What it read goes to
    stderr, so the build log says why it picked what it did."""
    a = app()
    if not a:
        raise SystemExit("No app record.")
    fields = "versionString,appStoreState,appVersionState"
    versions = _all(f"/v1/apps/{a['id']}/appStoreVersions",
                    {"filter[platform]": "IOS", "limit": 200, "fields[appStoreVersions]": fields})
    app_store = [(v["attributes"]["versionString"],
                  v["attributes"].get("appVersionState") or v["attributes"].get("appStoreState"))
                 for v in versions]
    trains = _all("/v1/preReleaseVersions", {"filter[app]": a["id"], "filter[platform]": "IOS", "limit": 200,
                                              "fields[preReleaseVersions]": "version"})
    testflight = [t["attributes"]["version"] for t in trains]
    version = app_version.choose(app_store, testflight, app_version.today_pacific())
    print("App Store versions: " + (", ".join(f"{s} {state}" for s, state in app_store) or "none"), file=sys.stderr)
    print("TestFlight versions: " + (", ".join(testflight) or "none"), file=sys.stderr)
    print(f"This build is version {version}", file=sys.stderr)
    return version


def wait_build(number, timeout=3600):
    a = app()
    if not a:
        raise SystemExit("No app record.")
    start = time.time()
    while time.time() - start < timeout:
        builds = call("GET", "/v1/builds", params={"filter[app]": a["id"], "filter[version]": str(number)})["data"]
        if builds:
            state = builds[0]["attributes"]["processingState"]
            print(f"build {number}: {state}", flush=True)
            if state == "VALID":
                return builds[0]
            if state in ("FAILED", "INVALID"):
                raise SystemExit(f"Build {number} is {state}")
        else:
            print(f"build {number}: not visible yet", flush=True)
        time.sleep(60)
    raise SystemExit("Timed out waiting for processing")


def what_to_test(number, path):
    """Set TestFlight's "What to Test" for a build from a text file (build_notes.py writes it).
    The build has to have finished processing: Apple makes its notes entry then, in the app's own
    language, and this fills in every entry there is, or makes an English one if there's none."""
    with open(path, encoding="utf-8") as f:
        text = f.read().strip()[:4000]
    if not text:
        print("No notes to set.")
        return
    a = app()
    if not a:
        raise SystemExit("No app record.")
    builds = call("GET", "/v1/builds", params={"filter[app]": a["id"], "filter[version]": str(number)})["data"]
    if not builds:
        raise SystemExit(f"Build {number} isn't in App Store Connect yet.")
    build = builds[0]["id"]
    notes = call("GET", f"/v1/builds/{build}/betaBuildLocalizations")["data"]
    for note in notes:
        call("PATCH", f"/v1/betaBuildLocalizations/{note['id']}", {
            "data": {"type": "betaBuildLocalizations", "id": note["id"], "attributes": {"whatsNew": text}}
        })
    if not notes:
        call("POST", "/v1/betaBuildLocalizations", {
            "data": {
                "type": "betaBuildLocalizations",
                "attributes": {"locale": "en-US", "whatsNew": text},
                "relationships": {"build": {"data": {"type": "builds", "id": build}}},
            }
        })
    print(f"Build {number}: What to Test set ({len(text)} characters).")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "app"
    if cmd == "app":
        a = app()
        print(json.dumps(a["attributes"], indent=1) if a else "none")
        sys.exit(0 if a else 1)
    elif cmd == "setup-testers":
        setup_testers(sys.argv[2:])
    elif cmd == "wait-build":
        wait_build(sys.argv[2])
    elif cmd == "what-to-test":
        what_to_test(sys.argv[2], sys.argv[3])
    elif cmd == "next-build":
        print(next_build())
    elif cmd == "next-version":
        print(next_version())
    else:
        raise SystemExit(__doc__)
