#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
version=4.13.0
digest=7ac1a77d21aa9556422e08d8b7ffcc30dfa9ebc0351a0ff32216395e8b14bede
mkdir -p .opencv
archive=".opencv/opencv-$version-ios-framework.zip"
if [ ! -f "$archive" ]; then
  curl --fail --location --silent --show-error --retry 3 --proto '=https' "https://github.com/opencv/opencv/releases/download/$version/opencv-$version-ios-framework.zip" -o "$archive.tmp"
  mv "$archive.tmp" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 -c -
rm -rf .opencv/unpack .opencv/opencv2.framework
mkdir -p .opencv/unpack
ditto -x -k "$archive" .opencv/unpack
framework="$(find .opencv/unpack -type d -name opencv2.framework -print -quit)"
test -n "$framework"
mv "$framework" .opencv/opencv2.framework
rm -rf .opencv/unpack
test -f .opencv/opencv2.framework/Headers/core.hpp
archs="$(xcrun lipo -archs .opencv/opencv2.framework/opencv2)"
echo "Pinned OpenCV $version iOS framework slices: $archs"
case " $archs " in *" arm64 "*) ;; *) echo "Missing physical arm64 slice"; exit 1;; esac
case " $archs " in *" x86_64 "*) ;; *) echo "Missing Intel simulator slice"; exit 1;; esac
