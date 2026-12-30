"""Offline regression check for course startup and presentation isolation."""

from pathlib import Path
import subprocess
import sys


def main():
    app = Path(__file__).resolve().parents[1] / "apps" / "taiji_app"
    suites = ["test/record_history_test.dart", "test/presentation_report_test.dart",
              "test/fitness_store_test.dart"]
    for label, flags in (("regular", []),
                         ("presentation", ["--dart-define=TAIJI_PRESENTATION=true"])):
        print(f"Checking {label} history", flush=True)
        command = ["flutter", "--no-version-check", "--suppress-analytics",
                   "test", "--no-pub", "--reporter=expanded", *flags, *suites]
        try:
            result = subprocess.run(command, cwd=app, timeout=240)
        except (OSError, subprocess.TimeoutExpired) as error:
            print(f"{label} check unavailable ({type(error).__name__})", file=sys.stderr)
            return 2
        if result.returncode:
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
