// JNI binding for B23 star alignment, stacking and angular separation in the shared C++ engine. Thin: copies
// the Java pixels, calls the C API and returns plain numbers. No logic lives here.
#include <jni.h>

#include <cstdint>
#include <vector>

#include "microastra.h"

// Returns {status, width, height, referenceFrame, alignedMask, starsReference, minCoverage, then per frame
// (angleDeg, dx, dy, matched, residualPx)}; null on a JNI failure.
extern "C" JNIEXPORT jdoubleArray JNICALL Java_com_microastra_foundation_StarStackBridge_nativeStarStack(
    JNIEnv *env, jobject, jobjectArray frames, jint width, jint height, jbyteArray output) {
    const jsize count = frames ? env->GetArrayLength(frames) : 0;
    std::vector<jdouble> result(7, 0.0);
    result[0] = MA_INVALID_ARGUMENT;
    const int64_t size = static_cast<int64_t>(width) * height;
    if (count >= 2 && count <= static_cast<jsize>(MA_STAR_MAX_FRAMES) && width > 0 && height > 0 && output &&
        env->GetArrayLength(output) == size) {
        std::vector<std::vector<uint8_t>> pixels(static_cast<size_t>(count));
        std::vector<ma_frame_v1> views(static_cast<size_t>(count));
        std::vector<const ma_frame_v1 *> pointers(static_cast<size_t>(count));
        bool ok = true;
        for (jsize i = 0; i < count && ok; ++i) {
            auto array = static_cast<jbyteArray>(env->GetObjectArrayElement(frames, i));
            if (!array || env->GetArrayLength(array) != size) {
                ok = false;
            } else {
                auto &px = pixels[static_cast<size_t>(i)];
                px.resize(static_cast<size_t>(size));
                env->GetByteArrayRegion(array, 0, static_cast<jsize>(size),
                                        reinterpret_cast<jbyte *>(px.data()));
                views[static_cast<size_t>(i)] = {sizeof(ma_frame_v1),
                                                 MA_ABI_VERSION,
                                                 static_cast<uint32_t>(width),
                                                 static_cast<uint32_t>(height),
                                                 MA_FORMAT_GRAY8,
                                                 MA_COLOUR_LINEAR_GRAY,
                                                 static_cast<size_t>(width),
                                                 px.size(),
                                                 px.data(),
                                                 MA_TIMESTAMP_UNKNOWN,
                                                 0};
                pointers[static_cast<size_t>(i)] = &views[static_cast<size_t>(i)];
            }
            if (array) env->DeleteLocalRef(array);
            if (env->ExceptionCheck()) return nullptr;
        }
        if (ok) {
            std::vector<uint8_t> out(static_cast<size_t>(size));
            ma_star_stack_v1 info{};
            info.struct_size = sizeof info;
            info.abi_version = MA_ABI_VERSION;
            ma_context *ctx = nullptr;
            if (ma_context_create(&ctx) == MA_OK) {
                result[0] = ma_star_stack_gray8(ctx, pointers.data(), static_cast<uint32_t>(count),
                                                out.data(), out.size(), &info);
                ma_context_destroy(ctx);
            } else {
                result[0] = MA_OUT_OF_MEMORY;
            }
            result[1] = info.width;
            result[2] = info.height;
            result[3] = info.reference_frame;
            result[4] = info.aligned_mask;
            result[5] = info.stars_reference;
            result[6] = info.min_coverage;
            for (jsize i = 0; i < count; ++i) {
                result.push_back(info.angle_deg[i]);
                result.push_back(info.dx[i]);
                result.push_back(info.dy[i]);
                result.push_back(info.matched[i]);
                result.push_back(info.residual_px[i]);
            }
            if (result[0] == MA_OK)
                env->SetByteArrayRegion(output, 0, static_cast<jsize>(size),
                                        reinterpret_cast<const jbyte *>(out.data()));
        }
    }
    if (env->ExceptionCheck()) return nullptr;
    jdoubleArray array = env->NewDoubleArray(static_cast<jsize>(result.size()));
    if (array) env->SetDoubleArrayRegion(array, 0, static_cast<jsize>(result.size()), result.data());
    return array;
}

// Returns {status, angleDeg, angleUDeg}.
extern "C" JNIEXPORT jdoubleArray JNICALL Java_com_microastra_foundation_StarStackBridge_nativeAngle(
    JNIEnv *env, jobject, jdouble fx, jdouble fy, jdouble cx, jdouble cy, jdouble focalURel, jdouble x0,
    jdouble y0, jdouble x1, jdouble y1, jdouble pointU) {
    const ma_intrinsics_v1 k{sizeof(ma_intrinsics_v1), MA_ABI_VERSION, fx, fy, cx, cy, focalURel};
    ma_angle_v1 out{};
    out.struct_size = sizeof out;
    out.abi_version = MA_ABI_VERSION;
    const jdouble result[3] = {static_cast<jdouble>(ma_angular_separation(&k, x0, y0, x1, y1, pointU, &out)),
                               out.angle_deg, out.angle_u_deg};
    jdoubleArray array = env->NewDoubleArray(3);
    if (array) env->SetDoubleArrayRegion(array, 0, 3, result);
    return array;
}
