"""Run the app and UI tests on one existing iPhone 17 Pro."""
import argparse
import os
from pathlib import Path

import ready


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", action="append", default=[], metavar="TEST")
    args = parser.parse_args()
    udid = ready.prepare(model="iPhone 17 Pro")
    derived = Path.cwd() / "ios/DerivedData"
    os.execlp("xcodebuild", "xcodebuild", "test", "-jobs", "4", "-project", "ios/Vervanging.xcodeproj",
              "-scheme", "Vervanging", "-destination", f"platform=iOS Simulator,id={udid}",
              "-parallel-testing-enabled", "NO", "-derivedDataPath", str(derived),
              "-packageCachePath", str(derived / "PackageCache"), "-quiet",
              *(f"-only-testing:{test}" for test in args.only))


if __name__ == "__main__":
    ready.run(main)
