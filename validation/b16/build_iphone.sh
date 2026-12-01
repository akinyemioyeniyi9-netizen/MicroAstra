#!/usr/bin/env bash
set -euo pipefail
out="${1:?output directory required}"
mkdir -p "$out"
python3 validation/b14/check_pending_baseline.py
python3 validation/b15/check_restricted_readiness.py
python3 -m unittest discover -s validation/b16 -p 'test_*.py'
python3 design/generate_icons.py
xcodebuild -project ios/MicroAstra.xcodeproj -scheme MicroAstra -configuration Debug -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$out/derived" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
python3 validation/b16/iphone_package.py "$out/derived/Build/Products/Debug-iphoneos/MicroAstra.app" "$out/MicroAstra.ipa"
