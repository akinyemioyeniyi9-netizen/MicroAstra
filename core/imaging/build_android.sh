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
# Use the SDK root config, never the first recursive match (which can be x86).
# OpenCV 4.13.0's root Android config honours OpenCV_CONFIG_SUBDIR.
jni="$out/sdk/OpenCV-android-sdk/sdk/native/jni"
test -f "$jni/OpenCVConfig.cmake"
ndk="${ANDROID_HOME:?Android SDK required}/ndk/27.0.12077973"
for abi in arm64-v8a x86_64; do
  test -f "$jni/abi-$abi/OpenCVConfig.cmake"
  test -f "$jni/../staticlibs/$abi/libopencv_video.a"
  cmake -S core/imaging -B "$out/$abi" -DCMAKE_BUILD_TYPE=Release -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake" -DANDROID_ABI="$abi" -DANDROID_PLATFORM=android-26 -DANDROID_STL=c++_shared -DOpenCV_STATIC=ON -DOpenCV_DIR="$jni" -DOpenCV_CONFIG_SUBDIR="/abi-$abi"
  cmake --build "$out/$abi" --parallel 2
  # Assert the actual linked executable architecture, not just the requested ABI.
  case "$abi" in
    arm64-v8a) machine=AArch64 ;;
    x86_64) machine="Advanced Micro Devices X86-64" ;;
  esac
  "$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf" -h "$out/$abi/imaging_controls" | grep -F "$machine"
done
