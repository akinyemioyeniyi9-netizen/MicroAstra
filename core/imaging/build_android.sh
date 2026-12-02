#!/usr/bin/env bash
set -euo pipefail
out="${1:?output directory required}"
version=4.13.0
digest=edfda20fdf65d0bd45391d168ec5261dd30b600b00279c4d910d7f1c3e020f0f
mkdir -p "$out"
archive="$out/opencv-android.zip"
curl --fail --location --silent --show-error --retry 3 --proto '=https' "https://github.com/opencv/opencv/releases/download/$version/opencv-$version-android-sdk.zip" -o "$archive"
echo "$digest  $archive" | sha256sum -c -
unzip -q "$archive" -d "$out/sdk"
config="$(find "$out/sdk" -name OpenCVConfig.cmake -path '*/sdk/native/jni/*' -print -quit)"
test -n "$config"
ndk="${ANDROID_HOME:?Android SDK required}/ndk/27.0.12077973"
for abi in arm64-v8a x86_64; do
  cmake -S core/imaging -B "$out/$abi" -DCMAKE_BUILD_TYPE=Release -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake" -DANDROID_ABI="$abi" -DANDROID_PLATFORM=android-26 -DANDROID_STL=c++_shared -DOpenCV_STATIC=ON -DOpenCV_DIR="$(dirname "$config")"
  cmake --build "$out/$abi" --parallel 2
done
