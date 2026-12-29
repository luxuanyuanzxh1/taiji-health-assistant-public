"""Explicitly destructive synthetic App-data test on one fixed QA simulator only.

The host verifies identity before invoking Flutter; Dart iOS does not expose the
simulator UDID. --check-only performs this read-only guard without running tests.
No arbitrary target or extra Flutter arguments are accepted.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

TARGET = "00000000-0000-4000-8000-000000000000"
NAME = "Taiji Daily Features QA"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--check-only", action="store_true")
args = parser.parse_args()
try:
    response = subprocess.run(
        ["xcrun", "simctl", "list", "devices", TARGET, "--json"],
        check=True, capture_output=True, text=True,
    )
    devices = [device for group in json.loads(response.stdout)["devices"].values() for device in group]
except (subprocess.CalledProcessError, OSError, ValueError, KeyError, TypeError):
    sys.exit("Dedicated simulator identity check failed; no tests or data operations started.")
if len(devices) != 1:
    sys.exit("Expected exactly one fixed QA simulator; no tests started.")
device = devices[0]
if (device.get("udid") != TARGET or device.get("name") != NAME
        or device.get("state") != "Booted" or device.get("isAvailable") is not True):
    sys.exit("Fixed QA simulator must match its expected name, be available and Booted; no tests started.")
print(f"Checked dedicated simulator: {NAME} ({TARGET}), available and Booted.", flush=True)
if args.check_only:
    sys.exit(0)
os.chdir(Path(__file__).resolve().parents[1])
os.execvp("flutter", [
    "flutter", "test", "integration_test/system_features_test.dart", "-d", TARGET,
    "--dart-define=CLEAR_SYNTHETIC_APP_DATA=true",
    f"--dart-define=SYNTHETIC_CLEAR_TARGET={TARGET}",
])
