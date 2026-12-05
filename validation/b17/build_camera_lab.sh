#!/usr/bin/env bash
set -euo pipefail
out="${1:?output directory required}"
mkdir -p "$out"
python3 validation/b14/check_pending_baseline.py
python3 validation/b15/check_restricted_readiness.py
python3 -m unittest discover -s validation/b17 -p 'test_*.py'
swiftc validation/b17/CameraLab.swift validation/b17/tests/main.swift -o "$out/policy-tests"
"$out/policy-tests"
bash validation/b17/prepare_opencv.sh
xcodebuild -project validation/b17/MicroAstraCameraLab.xcodeproj -scheme MicroAstraCameraLab -configuration Debug -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$out/derived" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
python3 validation/b17/camera_package.py "$out/derived/Build/Products/Debug-iphoneos/MicroAstraCameraLab.app" "$out/MicroAstraCameraLab.ipa"
