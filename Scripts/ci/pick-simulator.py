#!/usr/bin/env python3
"""Prints an xcodebuild destination for an available iPhone simulator on the
newest iOS runtime that has one, preferring Pro models."""
import json, subprocess
data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
def version(runtime):
    tail = runtime.rsplit("iOS-", 1)[-1]
    return tuple(int(p) for p in tail.split("-") if p.isdigit())
runtimes = sorted((r for r in data["devices"] if "iOS-" in r and data["devices"][r]), key=version)
for wanted in ("Pro", "iPhone"):
    for runtime in reversed(runtimes):
        phones = sorted(d["name"] for d in data["devices"][runtime]
                        if d["name"].startswith("iPhone") and wanted in d["name"])
        if phones:
            device = next(d for d in data["devices"][runtime] if d["name"] == phones[0])
            print(f"platform=iOS Simulator,id={device['udid']}")
            raise SystemExit
raise SystemExit("No iPhone simulator available")
