#!/usr/bin/env bash
set -euo pipefail
out="${1:?output directory required}"
mkdir -p "$out"
source="$out/opencv"
commit=fe38fc608f6acb8b68953438a62305d8318f4fcd
git init "$source"
git -C "$source" remote add origin https://github.com/opencv/opencv.git
git -C "$source" fetch --depth 1 origin "$commit"
git -C "$source" checkout --detach FETCH_HEAD
test "$(git -C "$source" rev-parse HEAD)" = "$commit"
# Confirm the recorded OpenCV licence is the exact pinned source licence.
cmp "$source/LICENSE" core/imaging/OPENCV-LICENSE.txt
# Only registration modules are required. Disable optional DNN/protobuf and G-API/ADE explicitly:
# otherwise OpenCV can export uninstalled static targets even when BUILD_LIST omits their modules.
cmake -S "$source" -B "$out/cvbuild" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$out/install" -DBUILD_LIST=core,imgproc,features2d,calib3d,video -DBUILD_opencv_dnn=OFF -DBUILD_opencv_gapi=OFF -DWITH_ADE=OFF -DWITH_PROTOBUF=OFF -DBUILD_PROTOBUF=OFF -DCMAKE_INSTALL_LIBDIR=lib -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTS=OFF -DBUILD_PERF_TESTS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_opencv_apps=OFF -DBUILD_JAVA=OFF -DBUILD_opencv_python3=OFF -DWITH_IPP=OFF -DWITH_OPENCL=OFF -DWITH_ITT=OFF -DWITH_TBB=OFF -DWITH_FFMPEG=OFF -DWITH_GSTREAMER=OFF -DWITH_JPEG=OFF -DWITH_PNG=OFF -DWITH_TIFF=OFF -DWITH_WEBP=OFF -DWITH_OPENEXR=OFF -DWITH_GTK=OFF -DWITH_QUIRC=OFF
cmake --build "$out/cvbuild" --target install --parallel 2
config="$out/install/lib/cmake/opencv4/OpenCVConfig.cmake"
test -f "$config"
cmake -S core/imaging -B "$out/engine" -DCMAKE_BUILD_TYPE=Release -DOpenCV_DIR="$(dirname "$config")"
cmake --build "$out/engine" --parallel 2
ctest --test-dir "$out/engine" --output-on-failure
"$out/engine/imaging_controls"
